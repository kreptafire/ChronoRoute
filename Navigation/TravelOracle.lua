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
TravelOracle.JOURNEY_SWITCH_HYSTERESIS_SEC = 90
TravelOracle.JOURNEY_SWITCH_MIN_GAIN_RATIO = 0.25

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

function TravelOracle:ClearCache(keepCommitted)
    self._estimateCache = {}
    self._flightCtxCache = {}
    if keepCommitted ~= true then
        self._committedJourney = nil
    end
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

-- Coarse spatial key (0.1 map pct or 10 world yards) for high hit-rate cost estimation cache
local function GridPosKey(p)
    if not p then return "nil" end
    local inst = tonumber(p.instanceID) or 1
    local mapID = tonumber(p.uiMapID) or 0
    local rawX = tonumber(p.mapX or p.x or 0) or 0
    local rawY = tonumber(p.mapY or p.y or 0) or 0
    if p.mapX or p.coordSpace == "map" or (mapID > 0 and rawX >= 0 and rawX <= 100 and rawY >= 0 and rawY <= 100) then
        local x = math.floor(rawX * 10 + 0.5)
        local y = math.floor(rawY * 10 + 0.5)
        return string.format("%d:%d:m:%d:%d", inst, mapID, x, y)
    end
    local x = math.floor(rawX / 10 + 0.5)
    local y = math.floor(rawY / 10 + 0.5)
    return string.format("%d:%d:w:%d:%d", inst, mapID, x, y)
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

local function IsInRuttheranVillage(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1438 then
        local my = p.mapY or (p.coordSpace == "map" and p.y)
        if type(my) == "number" then
            return my >= 85
        end
        return type(p.x) == "number" and p.x >= 8000 and p.x <= 9050
    elseif p.uiMapID == nil then
        return type(p.x) == "number" and type(p.y) == "number"
            and p.x >= 8000 and p.x <= 9050 and p.y >= 400 and p.y <= 1500
    end
    return false
end

local function IsOnUpperTeldrassil(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1457 then
        return true
    end
    if p.uiMapID == 1438 then
        return not IsInRuttheranVillage(p)
    end
    return false
end

local function IsBlockedByTeldrassilCliff(wFrom, wTo)
    if not wFrom or not wTo or (wFrom.instanceID or 1) ~= 1 or (wTo.instanceID or 1) ~= 1 then
        return false
    end
    return IsOnUpperTeldrassil(wFrom) ~= IsOnUpperTeldrassil(wTo)
end

local function IsOnFeathermoonIsle(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1444 then
        local mx = p.mapX or (p.coordSpace == "map" and p.x)
        if type(mx) == "number" then
            return mx <= 36.0
        end
        return type(p.y) == "number" and p.y >= 2950
    elseif p.uiMapID == nil then
        return type(p.x) == "number" and type(p.y) == "number"
            and p.x <= -4100 and p.x >= -4900 and p.y >= 2950 and p.y <= 3900
    end
    return false
end

local function DirectWalkSeconds(wFrom, wTo, speed, snapshot)
    if IsBlockedByTimbermaw(wFrom, wTo, snapshot) or IsBlockedByTeldrassilCliff(wFrom, wTo) then
        return nil
    end
    local dist = DistYards(wFrom, wTo)
    if dist == math.huge then return nil end
    local crossZone = wFrom.uiMapID and wTo.uiMapID and wFrom.uiMapID ~= wTo.uiMapID
    local factor = crossZone and TravelOracle.CROSS_ZONE_WALK_FACTOR or 1.0
    if IsOnFeathermoonIsle(wFrom) ~= IsOnFeathermoonIsle(wTo) then
        factor = math.max(factor, 2.4) -- Swimming across the Feathermoon strait is ~2.4x slower than mounted travel
    end
    return (dist * factor) / speed
end

local function BuildDirectWalk(wFrom, wTo, speed, snapshot)
    local sec = DirectWalkSeconds(wFrom, wTo, speed, snapshot)
    if not sec then return nil end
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

-- Cache static per-continent/faction node slices so PlanSameContinent/EstimateSameContinentSeconds
-- do not rescan unrelated continents or opposing-faction nodes on every distance lookup.
local function GetFlightNodesForContinent(net, instanceID, faction)
    if not net or not net.FLIGHT_NODES then return nil end
    TravelOracle._flightCtxCache = TravelOracle._flightCtxCache or {}
    local cacheKey = tostring(net.FLIGHT_NODES) .. ":" .. tostring(instanceID) .. ":" .. tostring(faction)
    local nodes = TravelOracle._flightCtxCache[cacheKey]
    if nodes then
        return nodes
    end
    nodes = {}
    for _, node in pairs(net.FLIGHT_NODES) do
        if node.instanceID == instanceID and net:IsFactionMatch(node.faction, faction) then
            nodes[#nodes + 1] = node
        end
    end
    TravelOracle._flightCtxCache[cacheKey] = nodes
    return nodes
end

-- Reusable scratch arrays for zero-allocation same-continent travel cost estimation
local _estOrigNode = {}
local _estOrigWalk = {}
local _estOrigDisc = {}
local _estDestNode = {}
local _estDestWalk = {}

local function EstimateSameContinentSeconds(wFrom, wTo, snapshot, speed, noPortal)
    local net = Net()
    local bestSec = DirectWalkSeconds(wFrom, wTo, speed, snapshot)
    local bestMode = bestSec and "walk" or nil
    if not net then return bestSec, bestMode end
    if wFrom.instanceID ~= wTo.instanceID then return nil, nil end

    local directDist = DistYards(wFrom, wTo)
    if directDist < 450 and bestSec then
        return bestSec, bestMode
    end

    if not IsBlockedByTeldrassilCliff(wFrom, wTo)
        and TravelOracle._flightNetwork and type(TravelOracle._flightNetwork.EstimateFlightSeconds) == "function"
    then
        local ok, flightSec = pcall(TravelOracle._flightNetwork.EstimateFlightSeconds, TravelOracle._flightNetwork, wFrom, wTo, snapshot)
        if ok and type(flightSec) == "number" and (not bestSec or flightSec < bestSec) then
            bestSec = flightSec
            bestMode = "taxi"
        end
    end

    local faction = snapshot and snapshot.faction or "Alliance"
    local nodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction)
    local origCount = 0
    local destCount = 0
    local maxWalkOrig = TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS
    local discBonus = TravelOracle.DISCOVER_FP_PREFERENCE_BONUS

    for i = 1, #nodes do
        local node = nodes[i]
        local known = net:IsFlightNodeKnown(node, snapshot)
        if known and not node.druidOnly and not IsBlockedByTeldrassilCliff(node, wTo) then
            local walkFromDest = DistYards(node, wTo) / speed
            if (not bestSec) or walkFromDest < bestSec then
                destCount = destCount + 1
                _estDestNode[destCount] = node
                _estDestWalk[destCount] = walkFromDest
            end
        end
        if not IsBlockedByTeldrassilCliff(wFrom, node) then
            local walkToOrigin = DistYards(wFrom, node) / speed
            if known then
                if (not bestSec) or walkToOrigin < bestSec then
                    origCount = origCount + 1
                    _estOrigNode[origCount] = node
                    _estOrigWalk[origCount] = walkToOrigin
                    _estOrigDisc[origCount] = false
                end
            elseif (not node.druidOnly) and walkToOrigin <= maxWalkOrig then
                if (not bestSec) or (walkToOrigin - discBonus) < bestSec then
                    origCount = origCount + 1
                    _estOrigNode[origCount] = node
                    _estOrigWalk[origCount] = walkToOrigin
                    _estOrigDisc[origCount] = true
                end
            end
        end
    end

    for i = 1, origCount do
        local onode = _estOrigNode[i]
        local origWalk = _estOrigWalk[i]
        local origDisc = _estOrigDisc[i]
        local effBonus = origDisc and discBonus or 0
        if (not bestSec) or (origWalk - effBonus) < bestSec then
            for j = 1, destCount do
                local dnode = _estDestNode[j]
                if onode.nodeID ~= dnode.nodeID then
                    local destWalk = _estDestWalk[j]
                    local lowerBound = origWalk + destWalk - effBonus
                    if (not bestSec) or lowerBound < bestSec then
                        local flySec = net:EstimateFlightDuration(onode, dnode)
                        if not flySec and onode.druidOnly and onode.directTargets then
                            for hubID, hop1Sec in pairs(onode.directTargets) do
                                local hubNode = net.FLIGHT_NODES[hubID]
                                if hubNode then
                                    local hop2Sec = (hubID == dnode.nodeID) and 0 or net:EstimateFlightDuration(hubNode, dnode)
                                    if hop2Sec then
                                        flySec = hop1Sec + hop2Sec + 8
                                        break
                                    end
                                end
                            end
                        end
                        if flySec then
                            local totalSec = origWalk + flySec + destWalk
                            if (not bestSec) or (totalSec - effBonus) < bestSec then
                                bestSec = totalSec
                                bestMode = origDisc and "discover_fp" or "taxi"
                            end
                        end
                    end
                end
            end
        end
    end

    if not noPortal and IsBlockedByTeldrassilCliff(wFrom, wTo) then
        local fromUpper = IsOnUpperTeldrassil(wFrom)
        local toUpper = IsOnUpperTeldrassil(wTo)
        for _, tr in ipairs(net.TRANSPORTS or {}) do
            if tr.kind == "portal" and net:IsFactionMatch(tr.faction, faction)
                and tr.from and tr.to
                and (tr.from.instanceID or 1) == wFrom.instanceID
                and (tr.to.instanceID or 1) == wTo.instanceID
            then
                local fw = (not fromUpper and toUpper)
                local bw = (fromUpper and not toUpper) and (tr.bidirectional == true)
                if fw or bw then
                    local wA = net:ToWorldPos(fw and tr.from or tr.to)
                    local wB = net:ToWorldPos(fw and tr.to or tr.from)
                    if wA and wB and not IsBlockedByTeldrassilCliff(wFrom, wA) and not IsBlockedByTeldrassilCliff(wB, wTo) then
                        local preSec = EstimateSameContinentSeconds(wFrom, wA, snapshot, speed, true)
                        local postSec = preSec and EstimateSameContinentSeconds(wB, wTo, snapshot, speed, true) or nil
                        if preSec and postSec then
                            local totalSec = preSec + (tr.seconds or 6) + postSec
                            if (not bestSec) or totalSec < bestSec then
                                bestSec = totalSec
                                bestMode = "portal"
                            end
                        end
                    end
                end
            end
        end
    end

    return bestSec, bestMode
end

local function PlanSameContinent(wFrom, wTo, snapshot, speed, noPortal, outCandidates, committedTokenSet)
    local net = Net()
    local best = BuildDirectWalk(wFrom, wTo, speed, snapshot)
    if outCandidates and best then
        outCandidates[#outCandidates + 1] = best
    end
    if not net then return best end
    if wFrom.instanceID ~= wTo.instanceID then return nil end

    local faction = snapshot and snapshot.faction or "Alliance"
    local directDist = DistYards(wFrom, wTo)
    if directDist < 450 and best then
        -- Walking is already trivial (< 40s) unless an explicit short taxi beats it
        return best
    end

    -- Collect valid origin FPs (known OR close enough to discover) and known destination FPs
    local origins = {}
    local destinations = {}
    local nodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction)
    for i = 1, #nodes do
        local node = nodes[i]
        local known = net:IsFlightNodeKnown(node, snapshot)
        if known and not node.druidOnly and not IsBlockedByTeldrassilCliff(node, wTo) then
            local distFromDest = DistYards(node, wTo)
            local walkFromDest = distFromDest / speed
            if not best or walkFromDest < best.seconds then
                destinations[#destinations + 1] = { node = node, walkSec = walkFromDest, distYards = distFromDest }
            end
        end
        if not IsBlockedByTeldrassilCliff(wFrom, node) then
            local distToOrigin = DistYards(wFrom, node)
            local walkToOrigin = distToOrigin / speed
            if known then
                if not best or walkToOrigin < best.seconds then
                    origins[#origins + 1] = { node = node, walkSec = walkToOrigin, distYards = distToOrigin, discover = false }
                end
            elseif not node.druidOnly and walkToOrigin <= TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS then
                if not best or (walkToOrigin - TravelOracle.DISCOVER_FP_PREFERENCE_BONUS) < best.seconds then
                    origins[#origins + 1] = { node = node, walkSec = walkToOrigin, distYards = distToOrigin, discover = true }
                end
            end
        end
    end

    -- Custom registered flight network test override support
    if not IsBlockedByTeldrassilCliff(wFrom, wTo)
        and TravelOracle._flightNetwork and type(TravelOracle._flightNetwork.EstimateFlightSeconds) == "function"
    then
        local ok, flightSec = pcall(TravelOracle._flightNetwork.EstimateFlightSeconds, TravelOracle._flightNetwork, wFrom, wTo, snapshot)
        if ok and type(flightSec) == "number" then
            local customCand = {
                seconds = flightSec,
                effectiveSeconds = flightSec,
                mode = "taxi",
                legs = {
                    { kind = "taxi", label = "Fly to destination", from = wFrom, to = wTo, seconds = flightSec },
                },
            }
            if outCandidates then
                outCandidates[#outCandidates + 1] = customCand
            end
            if not best or flightSec < (best.effectiveSeconds or best.seconds) then
                best = customCand
            end
        end
    end

    local function buildTaxiCandidate(orig, onode, dnode, flySec, totalSec, effectiveSec, walkFromDest, dest, viaHub)
        local legs = {}
        if orig.discover or (orig.distYards or (orig.walkSec * speed)) > 15 then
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
        if (dest.distYards or (walkFromDest * speed)) > 15 then
            legs[#legs + 1] = {
                kind = "walk",
                label = "Travel to destination",
                from = dnode,
                to = wTo,
                seconds = walkFromDest,
            }
        end
        return {
            seconds = totalSec,
            effectiveSeconds = effectiveSec,
            mode = orig.discover and "discover_fp" or "taxi",
            legs = legs,
        }
    end

    for _, orig in ipairs(origins) do
        local onode = orig.node
        local effectiveBonus = orig.discover and TravelOracle.DISCOVER_FP_PREFERENCE_BONUS or 0
        if outCandidates or not best or (orig.walkSec - effectiveBonus) < (best.effectiveSeconds or best.seconds) then
            local bestForOrig = nil
            local bestForOrigDestID = nil
            local committedCandsForOrig = nil
            for _, dest in ipairs(destinations) do
                local dnode = dest.node
                if onode.nodeID ~= dnode.nodeID then
                    local walkFromDest = dest.walkSec
                    local taxiTok = committedTokenSet and ("taxi:" .. tostring(onode.nodeID) .. "->" .. tostring(dnode.nodeID))
                    local isCommittedPair = taxiTok and committedTokenSet[taxiTok] == true
                    if outCandidates or not best or (orig.walkSec + walkFromDest - effectiveBonus) < (best.effectiveSeconds or best.seconds) then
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
                            local totalSec = orig.walkSec + flySec + walkFromDest
                            local effectiveSec = totalSec - effectiveBonus
                            local improvesBest = (not best or effectiveSec < (best.effectiveSeconds or best.seconds))
                            local improvesOrig = outCandidates and (not bestForOrig or effectiveSec < (bestForOrig.effectiveSeconds or bestForOrig.seconds))
                            if improvesBest or improvesOrig or isCommittedPair then
                                local cand = buildTaxiCandidate(orig, onode, dnode, flySec, totalSec, effectiveSec, walkFromDest, dest, viaHub)
                                if improvesOrig then
                                    bestForOrig = cand
                                    bestForOrigDestID = dnode.nodeID
                                end
                                if isCommittedPair and dnode.nodeID ~= bestForOrigDestID then
                                    committedCandsForOrig = committedCandsForOrig or {}
                                    committedCandsForOrig[#committedCandsForOrig + 1] = { cand = cand, destID = dnode.nodeID }
                                end
                                if improvesBest then
                                    best = cand
                                end
                            end
                        end
                    end
                end
            end
            if outCandidates then
                if bestForOrig then
                    outCandidates[#outCandidates + 1] = bestForOrig
                end
                if committedCandsForOrig then
                    for _, entry in ipairs(committedCandsForOrig) do
                        if entry.destID ~= bestForOrigDestID then
                            outCandidates[#outCandidates + 1] = entry.cand
                        end
                    end
                end
            end
        end
    end

    if not noPortal and IsBlockedByTeldrassilCliff(wFrom, wTo) then
        local fromUpper = IsOnUpperTeldrassil(wFrom)
        local toUpper = IsOnUpperTeldrassil(wTo)
        for _, tr in ipairs(net.TRANSPORTS or {}) do
            if tr.kind == "portal" and net:IsFactionMatch(tr.faction, faction)
                and tr.from and tr.to
                and (tr.from.instanceID or 1) == wFrom.instanceID
                and (tr.to.instanceID or 1) == wTo.instanceID
            then
                local fw = (not fromUpper and toUpper)
                local bw = (fromUpper and not toUpper) and (tr.bidirectional == true)
                if fw or bw then
                    local wA = net:ToWorldPos(fw and tr.from or tr.to)
                    local wB = net:ToWorldPos(fw and tr.to or tr.from)
                    if wA and wB and not IsBlockedByTeldrassilCliff(wFrom, wA) and not IsBlockedByTeldrassilCliff(wB, wTo) then
                        local pre = PlanSameContinent(wFrom, wA, snapshot, speed, true)
                        local post = pre and PlanSameContinent(wB, wTo, snapshot, speed, true) or nil
                        if pre and post then
                            local trSec = tr.seconds or 6
                            local totalSec = pre.seconds + trSec + post.seconds
                            if outCandidates or not best or totalSec < (best.effectiveSeconds or best.seconds) then
                                local legs = {}
                                local approachLabel = fw and tr.forwardApproachLabel or tr.backwardApproachLabel
                                local preLegs = pre.legs or {}
                                for li = 1, #preLegs do
                                    local leg = preLegs[li]
                                    if li == #preLegs and leg and leg.kind == "walk" and approachLabel then
                                        legs[#legs + 1] = {
                                            kind = leg.kind,
                                            label = approachLabel,
                                            from = leg.from,
                                            to = leg.to,
                                            seconds = leg.seconds,
                                        }
                                    else
                                        legs[#legs + 1] = leg
                                    end
                                end
                                legs[#legs + 1] = {
                                    kind = "portal",
                                    label = (fw and tr.forwardLabel or tr.backwardLabel) or tr.label,
                                    from = wA,
                                    to = wB,
                                    seconds = trSec,
                                }
                                for _, leg in ipairs(post.legs or {}) do
                                    legs[#legs + 1] = leg
                                end
                                local portalCand = {
                                    seconds = totalSec,
                                    effectiveSeconds = totalSec,
                                    mode = "portal",
                                    legs = legs,
                                }
                                if outCandidates then
                                    outCandidates[#outCandidates + 1] = portalCand
                                end
                                if not best or totalSec < (best.effectiveSeconds or best.seconds) then
                                    best = portalCand
                                end
                            end
                        end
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

local function CollectAvailableTeleports(net, snapshot)
    local out = {}
    if not net then return out end
    local faction = snapshot and snapshot.faction or "Alliance"
    local classFile = snapshot and snapshot.classFile
    local spells = (snapshot and snapshot.knownSpells) or {}
    local readyItems = (snapshot and snapshot.readyTeleportItems) or {}

    for _, tp in ipairs(net.TELEPORTS or {}) do
        local knowsSpell = spells[tp.spellID] == true
            or (tp.spellID == TravelOracle.MOONGLADE_SPELL_ID and classFile == "DRUID" and ((snapshot and snapshot.level) or 0) >= 10)
        if knowsSpell and net:IsFactionMatch(tp.faction, faction) then
            out[#out + 1] = {
                kind = "spell",
                spellID = tp.spellID,
                name = tp.name,
                castSeconds = tp.castSeconds or 12,
                to = tp.to,
                mode = (tp.spellID == TravelOracle.MOONGLADE_SPELL_ID) and "teleport_moonglade" or "teleport",
            }
        end
    end

    for _, tp in ipairs(net.ITEM_TELEPORTS or {}) do
        if tp.itemID and readyItems[tp.itemID] == true and net:IsFactionMatch(tp.faction, faction) then
            out[#out + 1] = {
                kind = "item_teleport",
                itemID = tp.itemID,
                name = tp.name,
                castSeconds = tp.castSeconds or 10,
                to = tp.to,
                mode = "item_teleport",
            }
        end
    end

    return out
end

local function JourneyTransportTokens(plan)
    local tokens = {}
    for _, leg in ipairs((plan and plan.legs) or {}) do
        if leg then
            local k = leg.kind
            if k == "taxi" then
                local oID = (leg.originNode and leg.originNode.nodeID) or GridPosKey(leg.from)
                local dID = (leg.destNode and leg.destNode.nodeID) or GridPosKey(leg.to)
                tokens[#tokens + 1] = "taxi:" .. tostring(oID) .. "->" .. tostring(dID)
            elseif k == "boat" or k == "zeppelin" or k == "tram" or k == "portal" then
                tokens[#tokens + 1] = k .. ":" .. tostring(leg.transportId or leg.label or "") .. ":" .. tostring(leg.direction or "")
            elseif k == "spell" or k == "item_teleport" then
                tokens[#tokens + 1] = k .. ":" .. tostring(leg.spellID or leg.itemID or leg.label or "")
            elseif k == "hearth" then
                tokens[#tokens + 1] = "hearth:" .. tostring((leg.to and leg.to.uiMapID) or GridPosKey(leg.to))
            end
        end
    end
    return tokens
end

local function IsTokenSuffix(candidateTokens, committedTokens)
    local nc = type(candidateTokens) == "table" and #candidateTokens or 0
    local nm = type(committedTokens) == "table" and #committedTokens or 0
    if nc == 0 or nm == 0 or nc > nm then
        return false
    end
    local offset = nm - nc
    for i = 1, nc do
        if candidateTokens[i] ~= committedTokens[offset + i] then
            return false
        end
    end
    return true
end

function TravelOracle:PlanJourney(fromPos, toPos, snapshot, opts)
    if not fromPos or not toPos then
        return { seconds = 300, mode = "unknown", legs = {} }
    end
    local dryRun = type(opts) == "table" and opts.dryRun == true
    local net = Net()
    local speed = SpeedFor(snapshot)
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos

    -- Preserve locked taxi itinerary while airborne so routes do not thrash mid-flight
    local targetKey = PosKey(toPos)
    if snapshot and snapshot.onTaxi and self._lockedItinerary and self._lockedItinerary.targetKey == targetKey then
        return self._lockedItinerary.plan
    end

    local committedTokenSet = nil
    if not (snapshot and snapshot.onTaxi)
        and self._committedJourney
        and self._committedJourney.targetKey == targetKey
        and self._committedJourney.instanceID == wFrom.instanceID
        and type(self._committedJourney.tokens) == "table"
        and #self._committedJourney.tokens > 0
    then
        committedTokenSet = {}
        for _, tok in ipairs(self._committedJourney.tokens) do
            committedTokenSet[tok] = true
        end
    end

    local candidates = {}

    -- 1. Same-continent (walk / discover_fp / taxi)
    if wFrom.instanceID == wTo.instanceID then
        local same = PlanSameContinent(wFrom, wTo, snapshot, speed, false, candidates, committedTokenSet)
        if same and #candidates == 0 then candidates[#candidates + 1] = same end
    end

    -- 2. Class Spell & Item Teleports (direct same-continent OR multi-hop Teleport -> Boat/Zeppelin/Tram)
    if net then
        local faction = snapshot and snapshot.faction or "Alliance"
        for _, tp in ipairs(CollectAvailableTeleports(net, snapshot)) do
            local wTp = net:ToWorldPos(tp.to)
            local sameZoneTeleport = wFrom.uiMapID and tp.to.uiMapID and wFrom.uiMapID == tp.to.uiMapID and DistYards(wFrom, wTp) < 1200
            if not sameZoneTeleport then
                local baseLeg = {
                    kind = tp.kind,
                    spellID = tp.spellID,
                    itemID = tp.itemID,
                    label = (tp.kind == "item_teleport" and "Use " or "Cast ") .. tp.name,
                    from = wFrom,
                    to = wTp,
                    seconds = tp.castSeconds,
                }
                if tp.to.instanceID == wTo.instanceID then
                    local onward = PlanSameContinent(wTp, wTo, snapshot, speed)
                    if onward then
                        local legs = { baseLeg }
                        AppendLegs(legs, onward.legs)
                        candidates[#candidates + 1] = {
                            seconds = tp.castSeconds + onward.seconds,
                            mode = tp.mode,
                            legs = legs,
                        }
                    end
                else
                    for _, tr in ipairs(net.TRANSPORTS or {}) do
                        if net:IsFactionMatch(tr.faction, faction) then
                            local fw = (tr.from.instanceID == tp.to.instanceID and tr.to.instanceID == wTo.instanceID)
                            local bw = (not fw) and tr.bidirectional and (tr.to.instanceID == tp.to.instanceID and tr.from.instanceID == wTo.instanceID)
                            if fw or bw then
                                local wA = net:ToWorldPos(fw and tr.from or tr.to)
                                local wB = net:ToWorldPos(fw and tr.to or tr.from)
                                local pre = PlanSameContinent(wTp, wA, snapshot, speed)
                                local post = PlanSameContinent(wB, wTo, snapshot, speed)
                                if pre and post then
                                    local legs = { baseLeg }
                                    AppendLegs(legs, pre.legs)
                                    legs[#legs + 1] = {
                                        kind = tr.kind,
                                        label = (fw and tr.forwardLabel or tr.backwardLabel) or tr.label,
                                        transportId = tr.id,
                                        direction = fw and "fw" or "bw",
                                        from = wA,
                                        to = wB,
                                        seconds = tr.seconds,
                                    }
                                    AppendLegs(legs, post.legs)
                                    candidates[#candidates + 1] = {
                                        seconds = tp.castSeconds + pre.seconds + tr.seconds + post.seconds,
                                        mode = tp.mode,
                                        legs = legs,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3. Boats, Zeppelins & Same-Continent Trams/Ferries
    if net and (wFrom.instanceID ~= wTo.instanceID or DistYards(wFrom, wTo) >= 450) then
        local faction = snapshot and snapshot.faction or "Alliance"
        for _, tr in ipairs(net.TRANSPORTS) do
            if tr.kind ~= "portal" and net:IsFactionMatch(tr.faction, faction) then
                local pairsToTry = {}
                if tr.from.instanceID == wFrom.instanceID and tr.to.instanceID == wTo.instanceID then
                    pairsToTry[#pairsToTry + 1] = { tr.from, tr.to, true }
                end
                if tr.bidirectional and tr.to.instanceID == wFrom.instanceID and tr.from.instanceID == wTo.instanceID then
                    pairsToTry[#pairsToTry + 1] = { tr.to, tr.from, false }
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
                            label = (ends[3] and tr.forwardLabel or tr.backwardLabel) or tr.label,
                            transportId = tr.id,
                            direction = ends[3] and "fw" or "bw",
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
        if (candidates[i].effectiveSeconds or candidates[i].seconds) < (bestNonHearth.effectiveSeconds or bestNonHearth.seconds) then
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
        if (candidates[i].effectiveSeconds or candidates[i].seconds) < (bestPlan.effectiveSeconds or bestPlan.seconds) then
            bestPlan = candidates[i]
        end
    end

    if bestPlan and not (snapshot and snapshot.onTaxi)
        and self._committedJourney
        and self._committedJourney.targetKey == targetKey
        and self._committedJourney.instanceID == wFrom.instanceID
        and type(self._committedJourney.tokens) == "table"
        and #self._committedJourney.tokens > 0
    then
        local committedCand = nil
        for _, cand in ipairs(candidates) do
            local candTokens = JourneyTransportTokens(cand)
            if IsTokenSuffix(candTokens, self._committedJourney.tokens) then
                if not committedCand or cand.seconds < committedCand.seconds then
                    committedCand = cand
                end
            end
        end
        if committedCand and bestPlan ~= committedCand then
            local switchForNewHearth = (bestPlan.mode == "hearth" and committedCand.mode ~= "hearth")
            local nearAltFlightMaster = false
            local bLeg1 = bestPlan.legs and bestPlan.legs[1]
            local cLeg1 = committedCand.legs and committedCand.legs[1]
            local bOrigin = bLeg1 and ((bLeg1.kind == "taxi" and bLeg1.originNode) or bLeg1.flightNode)
            local cOrigin = cLeg1 and ((cLeg1.kind == "taxi" and cLeg1.originNode) or cLeg1.flightNode)
            if bOrigin and cOrigin and bOrigin.nodeID ~= cOrigin.nodeID then
                local dBestOrig = DistYards(wFrom, bOrigin)
                local dCommOrig = DistYards(wFrom, cOrigin)
                if dBestOrig <= 180 and dCommOrig >= 450 and bestPlan.seconds < committedCand.seconds then
                    nearAltFlightMaster = true
                end
            end
            local gainSec = committedCand.seconds - bestPlan.seconds
            local minGain = math.max(self.JOURNEY_SWITCH_HYSTERESIS_SEC or 90, committedCand.seconds * (self.JOURNEY_SWITCH_MIN_GAIN_RATIO or 0.25))
            if not switchForNewHearth and not nearAltFlightMaster and gainSec < minGain then
                bestPlan = committedCand
            end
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

    if not dryRun then
        if snapshot and snapshot.onTaxi then
            self._lockedItinerary = { targetKey = targetKey, plan = bestPlan }
        else
            self._lockedItinerary = nil
            local bestTokens = JourneyTransportTokens(bestPlan)
            if #bestTokens > 0 then
                self._committedJourney = {
                    targetKey = targetKey,
                    instanceID = wFrom.instanceID,
                    tokens = bestTokens,
                }
            elseif self._committedJourney and self._committedJourney.targetKey ~= targetKey then
                self._committedJourney = nil
            end
        end
    end

    return bestPlan
end

function TravelOracle:EstimateJourneySeconds(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local net = Net()
    local speed = SpeedFor(snapshot)
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos

    if snapshot and snapshot.onTaxi and self._lockedItinerary and self._lockedItinerary.targetKey == PosKey(toPos) then
        local lockedPlan = self._lockedItinerary.plan
        if lockedPlan then
            return lockedPlan.seconds, lockedPlan.mode
        end
    end

    local bestSec, bestMode = nil, nil

    -- 1. Same-continent
    if wFrom.instanceID == wTo.instanceID then
        bestSec, bestMode = EstimateSameContinentSeconds(wFrom, wTo, snapshot, speed)
    end

    -- 2. Class Spell & Item Teleports (direct same-continent OR multi-hop Teleport -> Boat/Zeppelin/Tram)
    if net then
        local faction = snapshot and snapshot.faction or "Alliance"
        for _, tp in ipairs(CollectAvailableTeleports(net, snapshot)) do
            if not bestSec or tp.castSeconds < bestSec then
                local wTp = net:ToWorldPos(tp.to)
                local sameZoneTeleport = wFrom.uiMapID and tp.to.uiMapID and wFrom.uiMapID == tp.to.uiMapID and DistYards(wFrom, wTp) < 1200
                if not sameZoneTeleport then
                    if tp.to.instanceID == wTo.instanceID then
                        local onwardSec = EstimateSameContinentSeconds(wTp, wTo, snapshot, speed)
                        if onwardSec then
                            local totalSec = tp.castSeconds + onwardSec
                            if not bestSec or totalSec < bestSec then
                                bestSec = totalSec
                                bestMode = tp.mode
                            end
                        end
                    else
                        for _, tr in ipairs(net.TRANSPORTS or {}) do
                            if (not bestSec or (tp.castSeconds + tr.seconds) < bestSec) and net:IsFactionMatch(tr.faction, faction) then
                                local fw = (tr.from.instanceID == tp.to.instanceID and tr.to.instanceID == wTo.instanceID)
                                local bw = (not fw) and tr.bidirectional and (tr.to.instanceID == tp.to.instanceID and tr.from.instanceID == wTo.instanceID)
                                if fw or bw then
                                    local wA = net:ToWorldPos(fw and tr.from or tr.to)
                                    local preSec = EstimateSameContinentSeconds(wTp, wA, snapshot, speed)
                                    if preSec and (not bestSec or (tp.castSeconds + preSec + tr.seconds) < bestSec) then
                                        local wB = net:ToWorldPos(fw and tr.to or tr.from)
                                        local postSec = EstimateSameContinentSeconds(wB, wTo, snapshot, speed)
                                        if postSec then
                                            local totalSec = tp.castSeconds + preSec + tr.seconds + postSec
                                            if not bestSec or totalSec < bestSec then
                                                bestSec = totalSec
                                                bestMode = tp.mode
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3. Boats, Zeppelins & Same-Continent Trams/Ferries
    if net and (wFrom.instanceID ~= wTo.instanceID or DistYards(wFrom, wTo) >= 450) then
        local faction = snapshot and snapshot.faction or "Alliance"
        for _, tr in ipairs(net.TRANSPORTS) do
            if tr.kind ~= "portal" and (not bestSec or tr.seconds < bestSec) and net:IsFactionMatch(tr.faction, faction) then
                local dirIdx = 0
                local pairA, pairB
                if tr.from.instanceID == wFrom.instanceID and tr.to.instanceID == wTo.instanceID then
                    dirIdx = 1
                    pairA = tr.from
                    pairB = tr.to
                end
                for pass = 1, 2 do
                    local aPos, bPos = nil, nil
                    if pass == 1 and dirIdx == 1 then
                        aPos, bPos = pairA, pairB
                    elseif pass == 2 and tr.bidirectional and tr.to.instanceID == wFrom.instanceID and tr.from.instanceID == wTo.instanceID then
                        aPos, bPos = tr.to, tr.from
                    end
                    if aPos and bPos then
                        local wA = net:ToWorldPos(aPos)
                        local preSec = EstimateSameContinentSeconds(wFrom, wA, snapshot, speed)
                        if preSec and (not bestSec or (preSec + tr.seconds) < bestSec) then
                            local wB = net:ToWorldPos(bPos)
                            local postSec = EstimateSameContinentSeconds(wB, wTo, snapshot, speed)
                            if postSec then
                                local totalSec = preSec + tr.seconds + postSec
                                if not bestSec or totalSec < bestSec then
                                    bestSec = totalSec
                                    bestMode = tr.kind
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 4. Strategic Hearthstone / Astral Recall
    local bestNonHearthSec = bestSec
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
                    local minSavings = (snapshot.flavor == "retail")
                        and self.HEARTH_MIN_SAVINGS_RETAIL_SEC
                        or self.HEARTH_MIN_SAVINGS_SEC
                    if not bestNonHearthSec or 10 <= (bestNonHearthSec - minSavings) then
                        local onwardSec = EstimateSameContinentSeconds(wBind, wTo, snapshot, speed)
                        local bindToDestDist = DistYards(wBind, wTo)
                        if onwardSec or bindToDestDist < 120 then
                            local hsSec = 10 + (onwardSec or (bindToDestDist / speed))
                            local savedSec = bestNonHearthSec and (bestNonHearthSec - hsSec) or 600
                            if not bestNonHearthSec or savedSec >= minSavings then
                                if not bestNonHearthSec or hsSec < bestNonHearthSec then
                                    bestSec = hsSec
                                    bestMode = "hearth"
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if not bestSec then
        return 1200, "walk"
    end
    return bestSec, bestMode
end

function TravelOracle:EstimateTravelSeconds(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local hsBindKey = (snapshot and snapshot.hearthReady and snapshot.hearthBindPos)
        and GridPosKey(snapshot.hearthBindPos)
        or tostring(snapshot and snapshot.hearthReady and snapshot.hearthBindMapID or "")
    local hsSrc = (snapshot and snapshot.hearthReady) and tostring(snapshot.hearthSourceKind or "") or ""
    local tpItemKey = ""
    if snapshot and snapshot.readyTeleportItems and next(snapshot.readyTeleportItems) ~= nil then
        local tpIDs = {}
        for id, ok in pairs(snapshot.readyTeleportItems) do
            if ok then tpIDs[#tpIDs + 1] = tostring(id) end
        end
        table.sort(tpIDs)
        tpItemKey = table.concat(tpIDs, ",")
    end
    local key = GridPosKey(fromPos) .. "->" .. GridPosKey(toPos) .. ":" .. tostring(snapshot and snapshot.hearthReady)
        .. ":" .. hsBindKey .. ":" .. hsSrc .. ":" .. tostring(snapshot and snapshot.classFile) .. ":" .. tpItemKey
    self._estimateCache = self._estimateCache or {}
    local cached = self._estimateCache[key]
    if cached then
        return cached.seconds, cached.mode
    end
    local sec, mode = self:EstimateJourneySeconds(fromPos, toPos, snapshot)
    self._estimateCache[key] = { seconds = sec, mode = mode }
    return sec, mode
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
    if not (snapshot and snapshot.onTaxi) and leg.kind == "taxi" and leg.from and playerPos then
        local dOrig = DistYards(playerPos, leg.from)
        if dOrig > 25 then
            return {
                kind = "walk",
                label = "Go to Flight Master: " .. tostring((leg.originNode and leg.originNode.name) or "Flight Master"),
                from = playerPos,
                to = leg.from,
                flightNode = leg.originNode,
            }, 0
        end
    end
    return leg, idx
end

--- Checks whether the player has moved next to (or much closer to) a different Flight Master than the committed walk leg targets.
function TravelOracle:ShouldReplanJourney(journey, activeLegIdx, playerPos, snapshot)
    if not journey or not journey.legs or #journey.legs < 2 or not playerPos or (snapshot and snapshot.onTaxi) then
        return false
    end
    local idx = activeLegIdx or 1
    local leg = journey.legs[idx]
    local nextLeg = journey.legs[idx + 1]
    if not leg or (leg.kind ~= "walk" and leg.kind ~= "discover_fp") or not leg.to then
        return false
    end
    if not (leg.flightNode ~= nil or (nextLeg and nextLeg.kind == "taxi")) then
        return false
    end

    local net = Net()
    if not net then return false end
    local wFrom = net:ToWorldPos(playerPos) or playerPos
    if not wFrom or not wFrom.x or not wFrom.y then return false end

    local dCur = DistYards(wFrom, leg.to)
    if dCur <= 80 then
        return false
    end

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local speed = SpeedFor(snapshot)
    local curNodeID = leg.flightNode and leg.flightNode.nodeID or (nextLeg and nextLeg.originNode and nextLeg.originNode.nodeID)
    local nodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction) or {}
    local foundCloser = false
    for i = 1, #nodes do
        local alt = nodes[i]
        if alt and alt.nodeID ~= curNodeID and not alt.druidOnly then
            local known = net:IsFlightNodeKnown(alt, snapshot)
            local dAlt = DistYards(wFrom, alt)
            local discoverable = (not known) and ((dAlt / speed) <= self.MAX_DISCOVER_FP_WALK_SECONDS)
            if (known or discoverable) and (dAlt <= 250 or (dAlt + 350 < dCur)) then
                foundCloser = true
                break
            end
        end
    end
    if not foundCloser then
        return false
    end

    local destPos = journey.legs[#journey.legs] and journey.legs[#journey.legs].to
    if not destPos then return false end
    local probe = self:PlanJourney(playerPos, destPos, snapshot, { dryRun = true })
    if not probe then return false end

    local curToks = JourneyTransportTokens(journey)
    local probeToks = JourneyTransportTokens(probe)
    if #curToks ~= #probeToks then
        return true
    end
    for i = 1, #curToks do
        if curToks[i] ~= probeToks[i] then
            return true
        end
    end
    return false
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
