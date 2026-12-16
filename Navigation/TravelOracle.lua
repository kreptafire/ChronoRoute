-- Multi-modal travel planner and cost oracle (walk, FP discovery, taxi, boats, zeppelins, portals, hearth, Druid Moonglade).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TravelOracle = {}
CR.Navigation.TravelOracle = TravelOracle

TravelOracle.MOONGLADE_SPELL_ID = 18960
TravelOracle.GROUND_SPEED_YPS = 11.2
TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS = 180
TravelOracle.DISCOVER_FP_PREFERENCE_BONUS = 15 -- Slight bonus to incentivize discovering a nearby unlearned hub
TravelOracle.HEARTH_MIN_SAVINGS_SEC = 90
TravelOracle.HEARTH_MIN_SAVINGS_RETAIL_SEC = 60
TravelOracle.HEARTH_MIN_DIST_YARDS = 500

local MAP_PCT_TO_YARDS = 40

local function Net()
    return CR.Navigation.TravelNetwork
end

local function SpeedFor(snapshot)
    local sp = snapshot and snapshot.travelSpeedYPS
    if type(sp) == "number" and sp > 1 then
        return sp
    end
    return TravelOracle.GROUND_SPEED_YPS
end

local function DistYards(a, b)
    local net = Net()
    if net and net.PlanarDistance then
        -- When both points share the exact same uiMapID and carry local map percentages, keep tight 40y/pct planar scale
        if a and b and a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
            local ax = a.mapX or (a.coordSpace == "map" and a.x)
            local ay = a.mapY or (a.coordSpace == "map" and a.y)
            local bx = b.mapX or (b.coordSpace == "map" and b.x)
            local by = b.mapY or (b.coordSpace == "map" and b.y)
            if ax and ay and bx and by then
                return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
            end
        end
        return net:PlanarDistance(a, b)
    end
    return 1800
end

function TravelOracle:RegisterFlightNetwork(network)
    self._flightNetwork = network
end

function TravelOracle:ClearCache()
    self._estimateCache = {}
end

local function PosKey(p)
    if not p then return "nil" end
    return string.format("%s:%s:%.1f:%.1f",
        tostring(p.instanceID or 1),
        tostring(p.uiMapID or 0),
        tonumber(p.mapX or p.x or 0) or 0,
        tonumber(p.mapY or p.y or 0) or 0
    )
end

TravelOracle.CROSS_ZONE_WALK_FACTOR = 1.55 -- Roads and mountain passes add ~55% over straight-line Euclidean across zone borders

local TIMBERMAW_WEST = { [1448] = true, [1450] = true }
local TIMBERMAW_EAST = { [1452] = true }

local function IsBlockedByTimbermaw(wFrom, wTo, snapshot)
    local m1, m2 = wFrom and wFrom.uiMapID, wTo and wTo.uiMapID
    if not m1 or not m2 or m1 == m2 then return false end
    local crosses = (TIMBERMAW_WEST[m1] and TIMBERMAW_EAST[m2]) or (TIMBERMAW_EAST[m1] and TIMBERMAW_WEST[m2])
    if not crosses then return false end
    local rep = snapshot and snapshot.reputations and snapshot.reputations[576]
    return type(rep) == "number" and rep < 0
end

local function BuildDirectWalk(wFrom, wTo, speed, snapshot)
    if IsBlockedByTimbermaw(wFrom, wTo, snapshot) then
        return nil
    end
    local dist = DistYards(wFrom, wTo)
    if dist == math.huge then return nil end
    local crossZone = wFrom.uiMapID and wTo.uiMapID and wFrom.uiMapID ~= wTo.uiMapID
    local factor = crossZone and TravelOracle.CROSS_ZONE_WALK_FACTOR or 1.0
    local sec = (dist * factor) / speed
    return {
        seconds = sec,
        mode = "walk",
        legs = {
            {
                kind = "walk",
                label = "Travel to waypoint",
                from = wFrom,
                to = wTo,
                seconds = sec,
            },
        },
    }
end

local function PlanSameContinent(wFrom, wTo, snapshot, speed)
    local net = Net()
    local best = BuildDirectWalk(wFrom, wTo, speed, snapshot)
    if not net then return best end
    if wFrom.instanceID ~= wTo.instanceID then return nil end

    local faction = snapshot and snapshot.faction or "Alliance"
    local directDist = DistYards(wFrom, wTo)
    if directDist < 450 then
        -- Walking is already trivial (< 40s) unless an explicit short taxi beats it
        return best
    end

    -- Collect valid origin FPs (known OR close enough to discover) and known destination FPs
    local origins = {}
    local destinations = {}
    for _, node in pairs(net.FLIGHT_NODES) do
        if node.instanceID == wFrom.instanceID and net:IsFactionMatch(node.faction, faction) then
            local known = net:IsFlightNodeKnown(node, snapshot)
            if known and not node.druidOnly then
                destinations[#destinations + 1] = node
            end
            local walkToOrigin = DistYards(wFrom, node) / speed
            if known then
                origins[#origins + 1] = { node = node, walkSec = walkToOrigin, discover = false }
            elseif not node.druidOnly and walkToOrigin <= TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS then
                origins[#origins + 1] = { node = node, walkSec = walkToOrigin, discover = true }
            end
        end
    end

    -- Custom registered flight network test override support
    if TravelOracle._flightNetwork and type(TravelOracle._flightNetwork.EstimateFlightSeconds) == "function" then
        local ok, flightSec = pcall(TravelOracle._flightNetwork.EstimateFlightSeconds, TravelOracle._flightNetwork, wFrom, wTo, snapshot)
        if ok and type(flightSec) == "number" and (not best or flightSec < best.seconds) then
            best = {
                seconds = flightSec,
                mode = "taxi",
                legs = {
                    { kind = "taxi", label = "Fly to destination", from = wFrom, to = wTo, seconds = flightSec },
                },
            }
        end
    end

    for _, orig in ipairs(origins) do
        local onode = orig.node
        for _, dnode in ipairs(destinations) do
            if onode.nodeID ~= dnode.nodeID then
                local flySec = net:EstimateFlightDuration(onode, dnode)
                local viaHub = nil
                if not flySec and onode.druidOnly and onode.directTargets then
                    -- Druid FP (Nighthaven) can hop to Rut'theran [27] or Thunder Bluff [22], then connect onward
                    for hubID, hop1Sec in pairs(onode.directTargets) do
                        local hubNode = net.FLIGHT_NODES[hubID]
                        if hubNode then
                            local hop2Sec = (hubID == dnode.nodeID) and 0 or net:EstimateFlightDuration(hubNode, dnode)
                            if hop2Sec then
                                flySec = hop1Sec + hop2Sec + 8
                                viaHub = hubNode
                                break
                            end
                        end
                    end
                end

                if flySec then
                    local walkFromDest = DistYards(dnode, wTo) / speed
                    local effectiveBonus = orig.discover and TravelOracle.DISCOVER_FP_PREFERENCE_BONUS or 0
                    local totalSec = orig.walkSec + flySec + walkFromDest
                    if not best or (totalSec - effectiveBonus) < best.seconds then
                        local legs = {}
                        if orig.walkSec > 10 then
                            legs[#legs + 1] = {
                                kind = orig.discover and "discover_fp" or "walk",
                                label = (orig.discover and "Discover Flight Point: " or "Go to Flight Master: ") .. onode.name,
                                from = wFrom,
                                to = onode,
                                flightNode = onode,
                                seconds = orig.walkSec,
                            }
                        end
                        if viaHub and viaHub.nodeID ~= dnode.nodeID then
                            local hop1 = onode.directTargets[viaHub.nodeID] or 140
                            legs[#legs + 1] = {
                                kind = "taxi",
                                label = "Druid Flight to " .. viaHub.name,
                                from = onode,
                                to = viaHub,
                                originNode = onode,
                                destNode = viaHub,
                                seconds = hop1,
                            }
                            legs[#legs + 1] = {
                                kind = "taxi",
                                label = "Fly to " .. dnode.name,
                                from = viaHub,
                                to = dnode,
                                originNode = viaHub,
                                destNode = dnode,
                                seconds = flySec - hop1,
                            }
                        else
                            legs[#legs + 1] = {
                                kind = "taxi",
                                label = "Fly from " .. onode.name .. " to " .. dnode.name,
                                from = onode,
                                to = dnode,
                                originNode = onode,
                                destNode = dnode,
                                seconds = flySec,
                            }
                        end
                        if walkFromDest > 8 then
                            legs[#legs + 1] = {
                                kind = "walk",
                                label = "Travel to destination",
                                from = dnode,
                                to = wTo,
                                seconds = walkFromDest,
                            }
                        end
                        best = {
                            seconds = totalSec,
                            mode = orig.discover and "discover_fp" or "taxi",
                            legs = legs,
                        }
                    end
                end
            end
        end
    end

    return best
end

local function AppendLegs(dst, src)
    for _, leg in ipairs(src or {}) do
        dst[#dst + 1] = leg
    end
end

function TravelOracle:PlanJourney(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return { seconds = 300, mode = "unknown", legs = {} }
    end
    local net = Net()
    local speed = SpeedFor(snapshot)
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos

    -- Preserve locked taxi itinerary while airborne so routes do not thrash mid-flight
    local targetKey = PosKey(toPos)
    if snapshot and snapshot.onTaxi and self._lockedItinerary and self._lockedItinerary.targetKey == targetKey then
        return self._lockedItinerary.plan
    end

    local candidates = {}

    -- 1. Same-continent (walk / discover_fp / taxi)
    if wFrom.instanceID == wTo.instanceID then
        local same = PlanSameContinent(wFrom, wTo, snapshot, speed)
        if same then candidates[#candidates + 1] = same end
    end

    -- 2. Class Teleports (Druid Teleport: Moonglade, Mage portals/teleports)
    if net then
        local faction = snapshot and snapshot.faction or "Alliance"
        local classFile = snapshot and snapshot.classFile
        local spells = (snapshot and snapshot.knownSpells) or {}
        for _, tp in ipairs(net.TELEPORTS) do
            local knowsSpell = spells[tp.spellID] == true
                or (tp.spellID == TravelOracle.MOONGLADE_SPELL_ID and classFile == "DRUID" and ((snapshot and snapshot.level) or 0) >= 10)
            if knowsSpell and net:IsFactionMatch(tp.faction, faction) and tp.to.instanceID == wTo.instanceID then
                local wTp = net:ToWorldPos(tp.to)
                local sameZoneTeleport = wFrom.uiMapID and tp.to.uiMapID and wFrom.uiMapID == tp.to.uiMapID and DistYards(wFrom, wTp) < 1200
                local onward = not sameZoneTeleport and PlanSameContinent(wTp, wTo, snapshot, speed) or nil
                if onward then
                    local legs = {
                        {
                            kind = "spell",
                            spellID = tp.spellID,
                            label = "Cast " .. tp.name,
                            from = wFrom,
                            to = wTp,
                            seconds = tp.castSeconds,
                        },
                    }
                    AppendLegs(legs, onward.legs)
                    candidates[#candidates + 1] = {
                        seconds = tp.castSeconds + onward.seconds,
                        mode = tp.spellID == TravelOracle.MOONGLADE_SPELL_ID and "teleport_moonglade" or "teleport",
                        legs = legs,
                    }
                end
            end
        end
    end

    -- 3. Cross-continent Boats & Zeppelins
    if net and wFrom.instanceID ~= wTo.instanceID then
        local faction = snapshot and snapshot.faction or "Alliance"
        for _, tr in ipairs(net.TRANSPORTS) do
            if net:IsFactionMatch(tr.faction, faction) then
                local pairsToTry = {}
                if tr.from.instanceID == wFrom.instanceID and tr.to.instanceID == wTo.instanceID then
                    pairsToTry[#pairsToTry + 1] = { tr.from, tr.to }
                elseif tr.bidirectional and tr.to.instanceID == wFrom.instanceID and tr.from.instanceID == wTo.instanceID then
                    pairsToTry[#pairsToTry + 1] = { tr.to, tr.from }
                end
                for _, ends in ipairs(pairsToTry) do
                    local wA = net:ToWorldPos(ends[1])
                    local wB = net:ToWorldPos(ends[2])
                    local pre = PlanSameContinent(wFrom, wA, snapshot, speed)
                    local post = PlanSameContinent(wB, wTo, snapshot, speed)
                    if pre and post then
                        local legs = {}
                        AppendLegs(legs, pre.legs)
                        legs[#legs + 1] = {
                            kind = tr.kind,
                            label = tr.label,
                            from = wA,
                            to = wB,
                            seconds = tr.seconds,
                        }
                        AppendLegs(legs, post.legs)
                        candidates[#candidates + 1] = {
                            seconds = pre.seconds + tr.seconds + post.seconds,
                            mode = tr.kind,
                            legs = legs,
                        }
                    end
                end
            end
        end
    end

    -- 4. Strategic Hearthstone / Astral Recall (only burn cooldown when saving meaningful travel time vs non-hearth)
    local bestNonHearth = candidates[1]
    for i = 2, #candidates do
        if candidates[i].seconds < bestNonHearth.seconds then
            bestNonHearth = candidates[i]
        end
    end
    if snapshot and snapshot.hearthReady then
        local bindPos = snapshot.hearthBindPos
        if not bindPos and snapshot.hearthBindMapID and wTo.uiMapID and snapshot.hearthBindMapID == wTo.uiMapID then
            bindPos = { uiMapID = snapshot.hearthBindMapID, instanceID = wTo.instanceID, x = wTo.x, y = wTo.y }
        end
        if bindPos then
            local wBind = net and net:ToWorldPos(bindPos) or bindPos
            if wBind.instanceID == wTo.instanceID then
                local distFromBind = (wFrom.instanceID == wBind.instanceID) and DistYards(wFrom, wBind) or math.huge
                if distFromBind >= self.HEARTH_MIN_DIST_YARDS then
                    local onward = PlanSameContinent(wBind, wTo, snapshot, speed)
                    local bindToDestDist = DistYards(wBind, wTo)
                    if onward or bindToDestDist < 120 then
                        local hsSec = 10 + (onward and onward.seconds or (bindToDestDist / speed))
                        local minSavings = (snapshot.flavor == "retail")
                            and self.HEARTH_MIN_SAVINGS_RETAIL_SEC
                            or self.HEARTH_MIN_SAVINGS_SEC
                        local savedSec = bestNonHearth and (bestNonHearth.seconds - hsSec) or 600
                        if not bestNonHearth or savedSec >= minSavings then
                            local savedRounded = math.floor(math.max(0, savedSec) + 0.5)
                            local bindName = tostring(snapshot.hearthBindLocation or "Inn")
                            local saveTag
                            if savedRounded >= 60 then
                                saveTag = string.format("saves ~%dm", math.floor(savedRounded / 60 + 0.5))
                            else
                                saveTag = string.format("saves ~%ds", savedRounded)
                            end
                            local verb = (snapshot.hearthSourceKind == "spell") and "Cast Astral Recall" or "Use Hearthstone"
                            local legs = {
                                {
                                    kind = "hearth",
                                    itemID = snapshot.hearthSourceKind ~= "spell" and (snapshot.hearthSourceID or 6948) or nil,
                                    spellID = snapshot.hearthSourceKind == "spell" and (snapshot.hearthSourceID or 556) or nil,
                                    label = string.format("%s (%s — %s)", verb, bindName, saveTag),
                                    savedSeconds = savedRounded,
                                    from = wFrom,
                                    to = wBind,
                                    seconds = 10,
                                },
                            }
                            if onward then AppendLegs(legs, onward.legs) end
                            candidates[#candidates + 1] = {
                                seconds = hsSec,
                                mode = "hearth",
                                savedSeconds = savedRounded,
                                legs = legs,
                            }
                        end
                    end
                end
            end
        end
    end

    local bestPlan = candidates[1]
    for i = 2, #candidates do
        if candidates[i].seconds < bestPlan.seconds then
            bestPlan = candidates[i]
        end
    end

    if not bestPlan then
        bestPlan = {
            seconds = 1200,
            mode = "walk",
            legs = {
                { kind = "walk", label = "Travel to destination", from = wFrom, to = wTo, seconds = 1200 },
            },
        }
    end

    if snapshot and snapshot.onTaxi then
        self._lockedItinerary = { targetKey = targetKey, plan = bestPlan }
    else
        self._lockedItinerary = nil
    end

    return bestPlan
end

function TravelOracle:EstimateTravelSeconds(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local hsBindKey = (snapshot and snapshot.hearthReady and snapshot.hearthBindPos)
        and PosKey(snapshot.hearthBindPos)
        or tostring(snapshot and snapshot.hearthReady and snapshot.hearthBindMapID or "")
    local hsSrc = (snapshot and snapshot.hearthReady) and tostring(snapshot.hearthSourceKind or "") or ""
    local key = PosKey(fromPos) .. "->" .. PosKey(toPos) .. ":" .. tostring(snapshot and snapshot.hearthReady)
        .. ":" .. hsBindKey .. ":" .. hsSrc .. ":" .. tostring(snapshot and snapshot.classFile)
    self._estimateCache = self._estimateCache or {}
    local cached = self._estimateCache[key]
    if cached then
        return cached.seconds, cached.mode
    end
    local plan = self:PlanJourney(fromPos, toPos, snapshot)
    self._estimateCache[key] = { seconds = plan.seconds, mode = plan.mode }
    return plan.seconds, plan.mode
end

--- Selects which leg of a multi-leg journey the player should execute right now.
function TravelOracle:GetActiveLeg(journey, playerPos, snapshot)
    local legs = journey and journey.legs
    if type(legs) ~= "table" or #legs == 0 then
        return nil, 1
    end
    local idx = 1
    local leg = legs[1]
    if snapshot and snapshot.onTaxi then
        for i, cand in ipairs(legs) do
            if cand.kind == "taxi" then
                return cand, i
            end
        end
    end
    if #legs > 1 and (leg.kind == "walk" or leg.kind == "discover_fp") and leg.to and playerPos then
        local d = DistYards(playerPos, leg.to)
        if d <= 15 and legs[2] then
            idx = 2
            leg = legs[2]
        end
    end
    return leg, idx
end

--- Returns a curved aerial/sea transit arc between origin and destination for flight, boat, zeppelin, or teleport legs.
function TravelOracle:GetTransportArcPolyline(fromPos, toPos, kind)
    local net = Net()
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos
    if not wFrom or not wTo then return {} end

    local instFrom = wFrom.instanceID or 1
    local instTo = wTo.instanceID or 1
    if instFrom ~= instTo then
        return {
            { x = wFrom.x or 0, y = wFrom.y or 0, instanceID = instFrom, uiMapID = wFrom.uiMapID },
            { x = wTo.x or 0, y = wTo.y or 0, instanceID = instTo, uiMapID = wTo.uiMapID },
        }
    end

    local ax, ay = wFrom.x or 0, wFrom.y or 0
    local bx, by = wTo.x or 0, wTo.y or 0
    local dx, dy = bx - ax, by - ay
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = 10
    local bow = (dist >= 50) and math.min(180, dist * 0.10) or 0
    -- Perpendicular unit normal (-dy/dist, dx/dist) gives a gentle overhead flight/shipping arc
    local nx = (dist > 0) and (-dy / dist) or 0
    local ny = (dist > 0) and (dx / dist) or 0
    local cx = (ax + bx) * 0.5 + nx * bow
    local cy = (ay + by) * 0.5 + ny * bow

    local points = {}
    for i = 0, steps do
        local t = i / steps
        local omt = 1 - t
        points[#points + 1] = {
            x = (omt * omt * ax) + (2 * omt * t * cx) + (t * t * bx),
            y = (omt * omt * ay) + (2 * omt * t * cy) + (t * t * by),
            uiMapID = t < 0.5 and wFrom.uiMapID or wTo.uiMapID,
            instanceID = instFrom,
        }
    end
    return points
end

--- Returns a smooth polyline of points { x, y, instanceID, uiMapID, mapX, mapY } for MapLines & Arrow lookahead.
function TravelOracle:GetGroundPolyline(fromPos, toPos, snapshot)
    local net = Net()
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos
    if not wFrom or not wTo then return {} end

    -- Smooth fallback curve; live smart road/terrain paths arrive via TerrainPathfinder when available.
    local ax, ay = wFrom.x or 0, wFrom.y or 0
    local bx, by = wTo.x or 0, wTo.y or 0
    local dx, dy = bx - ax, by - ay
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = dist > 200 and 8 or 4
    local sameMap = wFrom.uiMapID and wTo.uiMapID and wFrom.uiMapID == wTo.uiMapID and wFrom.mapX and wTo.mapX and wFrom.mapY and wTo.mapY
    local points = {}
    for i = 0, steps do
        local t = i / steps
        local px = ax + dx * t
        local py = ay + dy * t
        local mx = sameMap and (wFrom.mapX + (wTo.mapX - wFrom.mapX) * t) or nil
        local my = sameMap and (wFrom.mapY + (wTo.mapY - wFrom.mapY) * t) or nil
        points[#points + 1] = {
            x = px,
            y = py,
            mapX = mx,
            mapY = my,
            uiMapID = t < 0.5 and wFrom.uiMapID or wTo.uiMapID,
            instanceID = wFrom.instanceID or 1,
        }
    end
    return points
end
