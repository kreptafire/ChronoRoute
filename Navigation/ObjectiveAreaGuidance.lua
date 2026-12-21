-- Suppresses main route line/arrow inside kill/loot quest areas and targets sub-objects or next camp.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Guidance = {}
CR.Navigation.ObjectiveAreaGuidance = Guidance

Guidance.AREA_SPAWN_RADIUS = 95
Guidance.FALLBACK_AREA_RADIUS = 120
Guidance.OBJECT_NEARBY_RADIUS = 200
Guidance.OBJECT_ARRIVAL_RADIUS = 12
Guidance.RETARGET_HYSTERESIS = 35
Guidance.AREA_CLUSTER_LINK_YARDS = 200
Guidance.CONTOUR_RADIUS_YARDS = 52
Guidance.SINGLE_POINT_RADIUS_YARDS = 62
Guidance.NATIVE_POI_SINGLE_RADIUS_YARDS = 36
Guidance.MIN_AREA_RADIUS_YARDS = 48
Guidance.MAX_OBJECTIVE_AREAS = 6
Guidance.ENTERED_AREA_RADIUS = 155

local MAP_PCT_TO_YARDS = 40

local function CompareByDistPlayer(a, b)
    return (a._distPlayer or 0) < (b._distPlayer or 0)
end

local function InferInstanceID(uiMapID)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if uiMapID and net and net.GetInstanceForMap then
        local inst = net:GetInstanceForMap(uiMapID)
        if inst ~= nil then return inst end
    end
    return 1
end

local function PlanarDist(a, b)
    if not a or not b then return math.huge end
    local net = CR.Navigation.TravelNetwork
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x)
        local ay = a.mapY or (a.coordSpace == "map" and a.y)
        local bx = b.mapX or (b.coordSpace == "map" and b.x)
        local by = b.mapY or (b.coordSpace == "map" and b.y)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
        end
    end
    if net and net.PlanarDistance then
        return net:PlanarDistance(a, b)
    end
    if (a.instanceID or 1) ~= (b.instanceID or 1) then return math.huge end
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

local function LocKey(loc)
    if not loc then return "" end
    return string.format("%s:%.2f:%.2f:%s", tostring(loc.uiMapID or 0), tonumber(loc.x or 0) or 0, tonumber(loc.y or 0) or 0, tostring(loc.npcID or 0))
end

function Guidance:InvalidateCache()
    self._lastTargetKey = nil
    self._lastQuestID = nil
    self._entitySpawnCache = {}
    self._entitySpawnCacheCount = 0
    self._questSpawnCache = {}
    self._questSpawnCacheCount = 0
    self._reqSourceCache = {}
    self._reqSourceCacheCount = 0
    self._itemSourceCache = {}
    self._itemSourceCacheCount = 0
end

local GUIDANCE_CACHE_MAX = 256
local function BoundedCachePut(tbl, countField, key, val)
    if tbl[key] == nil then
        local nextCount = (Guidance[countField] or 0) + 1
        if nextCount > GUIDANCE_CACHE_MAX then
            for k in pairs(tbl) do tbl[k] = nil end
            nextCount = 1
        end
        Guidance[countField] = nextCount
    end
    tbl[key] = val
end

local function ResolvePos2DForArea(pt, net)
    if not pt then return nil end
    local w = net and net.ToWorldPos and net:ToWorldPos(pt) or pt
    if w and type(w.x) == "number" and type(w.y) == "number" then
        return w
    end
    if type(pt.x) == "number" and type(pt.y) == "number" then
        return pt
    end
    return nil
end

local function IsPointInPoly2D(px, py, verts)
    local inside = false
    local n = #verts
    local j = n
    for i = 1, n do
        local xi, yi = verts[i].x, verts[i].y
        local xj, yj = verts[j].x, verts[j].y
        if ((yi > py) ~= (yj > py)) and (px < (xj - xi) * (py - yi) / ((yj - yi) ~= 0 and (yj - yi) or 1e-9) + xi) then
            inside = not inside
        end
        j = i
    end
    return inside
end

function Guidance:IsPointInArea(pos, area)
    if not pos or not area then return false end
    if type(area.outline) ~= "table" or #area.outline < 3 then
        if area.center then
            local cDist = PlanarDist(pos, area.center)
            local rThresh = math.max(area.radiusYards or self.AREA_SPAWN_RADIUS, self.AREA_SPAWN_RADIUS)
            return cDist <= rThresh
        end
        return false
    end

    local net = CR.Navigation.TravelNetwork
    local wp = ResolvePos2DForArea(pos, net)
    if not wp then return false end

    local verts = area._worldOutline
    if not verts then
        verts = {}
        for i, v in ipairs(area.outline) do
            local wv = ResolvePos2DForArea(v, net)
            if not wv then
                if area.center then
                    local cDist = PlanarDist(pos, area.center)
                    local rThresh = math.max(area.radiusYards or self.AREA_SPAWN_RADIUS, self.AREA_SPAWN_RADIUS)
                    return cDist <= rThresh
                end
                return false
            end
            verts[i] = wv
        end
        area._worldOutline = verts
    end

    -- Align to map-percent coordinates if outline vertices are in map space while pos wasn't
    local outlineMap = (area.outline[1].coordSpace == "map") and (math.abs(verts[1].x) <= 100 and math.abs(verts[1].y) <= 100)
    local px, py = wp.x, wp.y
    if outlineMap and (math.abs(px) > 100 or math.abs(py) > 100) and type(pos.mapX) == "number" and type(pos.mapY) == "number" then
        px, py = pos.mapX, pos.mapY
    elseif not outlineMap and (math.abs(px) <= 100 and math.abs(py) <= 100) and type(pos.x) == "number" and math.abs(pos.x) > 100 then
        px, py = pos.x, pos.y
    end

    if IsPointInPoly2D(px, py, verts) then
        return true
    end

    local grace = outlineMap and (25 / MAP_PCT_TO_YARDS) or 25
    local graceSq = grace * grace
    local n = #verts
    for i = 1, n do
        local va = verts[i]
        local vb = verts[(i % n) + 1]
        local dx, dy = vb.x - va.x, vb.y - va.y
        local len2 = dx * dx + dy * dy
        local t = len2 > 1e-9 and (((px - va.x) * dx + (py - va.y) * dy) / len2) or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local cx = va.x + t * dx
        local cy = va.y + t * dy
        local ox, oy = px - cx, py - cy
        if (ox * ox + oy * oy) <= graceSq then
            return true
        end
    end
    return false
end

local function ResolvePlayerIndoors(playerPos)
    if playerPos and type(playerPos.indoors) == "boolean" then
        return playerPos.indoors
    end
    if _G.IsIndoors then
        return _G.IsIndoors() == true
    end
    return false
end

local function InspectPointVerticality(pt)
    if not pt then return nil end
    local cn = CR.ChronoNav or _G.ChronoNav
    if not cn or type(cn.InspectVerticalLayers) ~= "function" then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local w = (net and net.ToWorldPos and net:ToWorldPos(pt)) or pt
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then return nil end
    local inst = w.instanceID or pt.instanceID or 0
    return cn.InspectVerticalLayers(inst, w.x, w.y, true)
end

local function ClassifyAreaVerticality(area)
    if type(area) ~= "table" then return nil end
    if area._vertClass ~= nil then
        return area._vertClass ~= false and area._vertClass or nil
    end
    local samples = {}
    local spawns = area.spawns
    if type(spawns) == "table" and #spawns > 0 then
        local n = #spawns
        local step = math.max(1, math.floor(n / 10))
        local count = 0
        for i = 1, n, step do
            samples[#samples + 1] = spawns[i]
            count = count + 1
            if count >= 10 then break end
        end
    elseif area.center then
        samples[1] = area.center
    end
    local outdoorCount, wmoCount = 0, 0
    local hasAnyWmoUnder = false
    local sampleWmoZ, sampleGroundZ = nil, nil
    local probedAny = false
    for _, sp in ipairs(samples) do
        local info = InspectPointVerticality(sp)
        if info then
            probedAny = true
            if info.pureOutdoor then
                outdoorCount = outdoorCount + 1
                if sampleGroundZ == nil and info.groundZ ~= nil then sampleGroundZ = info.groundZ end
            elseif info.hasWmoUnder then
                wmoCount = wmoCount + 1
                hasAnyWmoUnder = true
                if sampleWmoZ == nil then sampleWmoZ = info.highestWmoZ or info.lowestWmoZ end
                if sampleGroundZ == nil and info.groundZ ~= nil then sampleGroundZ = info.groundZ end
            elseif info.hasWmo then
                wmoCount = wmoCount + 1
                if sampleWmoZ == nil then sampleWmoZ = info.highestWmoZ or info.lowestWmoZ end
            elseif info.hasGround then
                outdoorCount = outdoorCount + 1
                if sampleGroundZ == nil and info.groundZ ~= nil then sampleGroundZ = info.groundZ end
            end
        elseif type(sp) == "table" and type(sp.indoors) == "boolean" then
            probedAny = true
            if sp.indoors == false then
                outdoorCount = outdoorCount + 1
                if sampleGroundZ == nil and type(sp.z) == "number" then sampleGroundZ = sp.z end
            else
                wmoCount = wmoCount + 1
                hasAnyWmoUnder = true
                if sampleWmoZ == nil and type(sp.z) == "number" then sampleWmoZ = sp.z end
            end
        end
    end
    if not probedAny or (outdoorCount + wmoCount) == 0 then
        return nil
    end
    local isOutdoorArea = (outdoorCount > 0 and outdoorCount >= wmoCount)
    local isCaveArea = (wmoCount > outdoorCount and hasAnyWmoUnder == true)
    local vc = {
        isOutdoorArea = isOutdoorArea,
        isCaveArea = isCaveArea,
        outdoorCount = outdoorCount,
        wmoCount = wmoCount,
        preferUnderground = isOutdoorArea and false or (isCaveArea and true or nil),
        targetZ = isCaveArea and sampleWmoZ or (isOutdoorArea and sampleGroundZ or nil),
    }
    area._vertClass = vc
    area.isOutdoorArea = isOutdoorArea
    area.isCaveArea = isCaveArea
    area.preferUnderground = vc.preferUnderground
    return vc
end

local function SelectOutdoorExitTarget(area, playerPos)
    if not area then return nil end
    local spawns = area.spawns
    local bestSp, bestInfo, bestDist = nil, nil, math.huge
    if type(spawns) == "table" and #spawns > 0 then
        for _, sp in ipairs(spawns) do
            local info = InspectPointVerticality(sp)
            local isPureOut = (info and info.pureOutdoor == true) or (not info and sp.indoors == false)
            if isPureOut then
                local d = playerPos and PlanarDist(playerPos, sp) or 0
                if d < bestDist then
                    bestDist = d
                    bestSp = sp
                    bestInfo = info
                end
            end
        end
    end
    if bestSp then
        return {
            instanceID = bestSp.instanceID,
            uiMapID = bestSp.uiMapID,
            x = bestSp.x,
            y = bestSp.y,
            mapX = bestSp.mapX,
            mapY = bestSp.mapY,
            coordSpace = bestSp.coordSpace,
            _isWorld = bestSp._isWorld,
            z = (bestInfo and bestInfo.groundZ) or bestSp.z,
            preferUnderground = false,
            npcID = bestSp.npcID,
        }
    end
    local fb = area.steerTarget or area.center
    if fb then
        local fbInfo = InspectPointVerticality(fb)
        return {
            instanceID = fb.instanceID,
            uiMapID = fb.uiMapID,
            x = fb.x,
            y = fb.y,
            mapX = fb.mapX,
            mapY = fb.mapY,
            coordSpace = fb.coordSpace,
            _isWorld = fb._isWorld,
            z = (fbInfo and fbInfo.groundZ) or fb.z,
            preferUnderground = false,
            npcID = fb.npcID,
        }
    end
    return nil
end

local function HasVerticalZSeparation(playerPos, targetPos, threshold, area)
    if not playerPos or not targetPos then return false end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    local wp = (net and net.ToWorldPos and net:ToWorldPos(playerPos)) or playerPos
    local wt = (net and net.ToWorldPos and net:ToWorldPos(targetPos)) or targetPos
    if not wp or not wt or type(wp.x) ~= "number" or type(wt.x) ~= "number" then return false end
    local inst = wp.instanceID or wt.instanceID or 1
    local pZ = (type(playerPos.z) == "number" and playerPos.z)
        or (type(wp.z) == "number" and wp.z)
        or (tp and tp.GetTrackedPlayerZ and tp:GetTrackedPlayerZ(wp, inst))
        or nil
    if type(pZ) ~= "number" then return false end
    local tZ = (type(targetPos.z) == "number" and targetPos.z)
        or (type(wt.z) == "number" and wt.z)
        or nil
    if tZ == nil and tp and type(tp.activePath) == "table" and #tp.activePath >= 2 then
        local lastPt = tp.activePath[#tp.activePath]
        if lastPt and type(lastPt.z) == "number" and type(lastPt.x) == "number" and type(lastPt.y) == "number" then
            local dx, dy = lastPt.x - wt.x, lastPt.y - wt.y
            if (dx * dx + dy * dy) <= (45 * 45) then
                tZ = lastPt.z
            end
        end
    end
    if tZ == nil and CR.Config and type(CR.Config.LookupObservedTargetZ) == "function" then
        local obsZ = CR.Config:LookupObservedTargetZ(inst, wt.x, wt.y, targetPos.npcID, targetPos.questID)
        if type(obsZ) == "number" then
            tZ = obsZ
        end
    end
    if tZ == nil and area then
        local vc = ClassifyAreaVerticality(area)
        if vc and type(vc.targetZ) == "number" then
            tZ = vc.targetZ
        end
    end
    if type(tZ) ~= "number" then return false end
    return math.abs(pZ - tZ) >= (threshold or 12.0)
end

function Guidance:Evaluate(activeNode, playerPos, graph, objectiveAreas, snapshot)
    if not activeNode or activeNode.kind ~= "objective" or not playerPos then
        self._lastTargetKey = nil
        return { mode = "normal", suppress = false }
    end

    local qID = activeNode.questID
    local rec = graph and graph.quests and qID and graph.quests[qID] or nil
    local qName = (rec and rec.name) or ("Quest " .. tostring(qID or ""))
    local snap = snapshot or CR.lastSnapshot
    local targetMap = (activeNode.locations and activeNode.locations[1] and activeNode.locations[1].uiMapID)
        or (playerPos and playerPos.uiMapID)
    local reqStep = qID and self:ResolveMissingSourceItemStep(qID, rec, snap, targetMap) or nil

    if reqStep and type(reqStep.spawns) == "table" and #reqStep.spawns > 0 then
        local itemLabel = reqStep.itemName or "required item"
        if type(objectiveAreas) == "table" and #objectiveAreas > 0 then
            for _, area in ipairs(objectiveAreas) do
                if area.isPrereqItemArea == true and self:IsPointInArea(playerPos, area) then
                    return {
                        mode = "in_area",
                        suppress = true,
                        target = area.center or reqStep.spawns[1],
                        questName = qName,
                        label = "In area — get " .. itemLabel,
                        isPrereqItemStep = true,
                        prereqItemID = reqStep.itemID,
                        prereqItemName = reqStep.itemName,
                    }
                end
            end
        end
        local nearestDist, nearestLoc = math.huge, nil
        local stickyDist, stickyLoc = math.huge, nil
        for _, loc in ipairs(reqStep.spawns) do
            local d = PlanarDist(playerPos, loc)
            if d < nearestDist then
                nearestDist = d
                nearestLoc = loc
            end
            if self._lastQuestID == qID and self._lastTargetKey == LocKey(loc) then
                stickyDist = d
                stickyLoc = loc
            end
        end
        local chosenLoc, chosenDist = nearestLoc, nearestDist
        if stickyLoc and stickyDist <= (nearestDist + self.RETARGET_HYSTERESIS) then
            chosenLoc, chosenDist = stickyLoc, stickyDist
        end
        self._lastQuestID = qID
        self._lastTargetKey = LocKey(chosenLoc)
        if chosenDist <= self.AREA_SPAWN_RADIUS and not (type(objectiveAreas) == "table" and #objectiveAreas > 0) then
            return {
                mode = "in_area",
                suppress = true,
                target = chosenLoc,
                questName = qName,
                label = "In area — get " .. itemLabel,
                isPrereqItemStep = true,
                prereqItemID = reqStep.itemID,
                prereqItemName = reqStep.itemName,
            }
        end
        return {
            mode = "move_to_area",
            suppress = false,
            target = chosenLoc,
            questName = qName,
            label = "First: Get " .. itemLabel,
            isPrereqItemStep = true,
            prereqItemID = reqStep.itemID,
            prereqItemName = reqStep.itemName,
        }
    end

    if objectiveAreas == nil and qID and CR.Navigation.MapLines and type(CR.Navigation.MapLines.objectiveAreas) == "table" then
        local liveAreas = CR.Navigation.MapLines.objectiveAreas
        if liveAreas[1] and liveAreas[1].questID == qID and not liveAreas[1].isPrereqItemArea then
            objectiveAreas = liveAreas
        end
    end

    local isInteract = (activeNode.objectiveKind == "interact" or activeNode.objectiveKind == "object")
    local playerIndoors = ResolvePlayerIndoors(playerPos)
    if type(objectiveAreas) == "table" and #objectiveAreas > 0 then
        for _, area in ipairs(objectiveAreas) do
            if self:IsPointInArea(playerPos, area) then
                local areaTarget = area.nativePOITarget or area.steerTarget or area.center or (activeNode.locations and activeNode.locations[1])
                local vc = ClassifyAreaVerticality(area)
                if playerIndoors == true and vc and vc.isOutdoorArea == true then
                    local exitTarget = SelectOutdoorExitTarget(area, playerPos) or areaTarget
                    return {
                        mode = "move_to_area",
                        suppress = false,
                        target = exitTarget,
                        questName = qName,
                        label = "Exit cave — " .. qName,
                        isOutdoorExit = true,
                    }
                end
                if not area.isFocalPOI and playerIndoors == false and vc and vc.isOutdoorArea == true then
                    -- Avoid false vertical-separation unsuppression on outdoor hillsides where the area center
                    -- sits 12+ yds higher/lower than the player's current slope.
                    local nearSp, nearD = nil, math.huge
                    if type(area.spawns) == "table" then
                        for _, sp in ipairs(area.spawns) do
                            local sd = PlanarDist(playerPos, sp)
                            if sd < nearD then
                                nearD = sd
                                nearSp = sp
                            end
                        end
                    end
                    local skipOutdoorHillZ = (nearSp ~= nil and nearD <= 55 and not HasVerticalZSeparation(playerPos, nearSp, 18.0, nil))
                    if not skipOutdoorHillZ and HasVerticalZSeparation(playerPos, areaTarget, 12.0, area) then
                        return {
                            mode = "move_to_area",
                            suppress = false,
                            target = areaTarget,
                            questName = qName,
                            label = "Go to: " .. qName,
                        }
                    end
                elseif HasVerticalZSeparation(playerPos, areaTarget, 12.0, area) then
                    local caveTgt = areaTarget
                    if vc and vc.isCaveArea and type(areaTarget) == "table" and areaTarget.preferUnderground == nil then
                        caveTgt = {}
                        for k, v in pairs(areaTarget) do caveTgt[k] = v end
                        caveTgt.preferUnderground = true
                    end
                    return {
                        mode = "move_to_area",
                        suppress = false,
                        target = caveTgt,
                        questName = qName,
                        label = "Enter cave / go to: " .. qName,
                        isFocalPOI = area.isFocalPOI == true or nil,
                    }
                end
                if area.isFocalPOI == true then
                    local focalTarget = area.nativePOITarget or area.center or (activeNode.locations and activeNode.locations[1])
                    local dFocal = focalTarget and PlanarDist(playerPos, focalTarget) or 0
                    local arrivalR = self.OBJECT_ARRIVAL_RADIUS or 18
                    if dFocal > arrivalR then
                        return {
                            mode = "direct_object",
                            suppress = false,
                            target = focalTarget,
                            questName = qName,
                            label = (isInteract and "Interact: " or "Go to: ") .. qName,
                            isFocalPOI = true,
                        }
                    end
                    return {
                        mode = "in_area",
                        suppress = true,
                        target = focalTarget,
                        questName = qName,
                        label = (isInteract and "Interact here: " or "At objective: ") .. qName,
                        isFocalPOI = true,
                    }
                end
                return {
                    mode = "in_area",
                    suppress = true,
                    target = area.center or (activeNode.locations and activeNode.locations[1]),
                    questName = qName,
                    label = "In quest area: " .. qName,
                }
            end
        end
        local tgt = objectiveAreas[1] and (objectiveAreas[1].steerTarget or objectiveAreas[1].center)
        if tgt and (objectiveAreas[1].fromNativePOI == true or not isInteract or not objectiveAreas[1].isFocalPOI) then
            local vc1 = ClassifyAreaVerticality(objectiveAreas[1])
            if playerIndoors == true and vc1 and vc1.isOutdoorArea == true then
                local exitTgt = SelectOutdoorExitTarget(objectiveAreas[1], playerPos) or tgt
                return {
                    mode = "move_to_area",
                    suppress = false,
                    target = exitTgt,
                    questName = qName,
                    label = "Exit cave — " .. qName,
                    isOutdoorExit = true,
                }
            end
            return {
                mode = "move_to_area",
                suppress = false,
                target = tgt,
                questName = qName,
                label = "Go to: " .. qName,
            }
        end
    end

    local locs = activeNode.locations or {}
    local needsLiveNativePOI = (#locs == 0)
    if not needsLiveNativePOI then
        needsLiveNativePOI = true
        for _, loc in ipairs(locs) do
            if not (loc and loc.isNativePOI == true) then
                needsLiveNativePOI = false
                break
            end
        end
    end
    if needsLiveNativePOI and qID and self.QueryNativeQuestPOI then
        local livePOIs = self:QueryNativeQuestPOI(qID, targetMap)
        if type(livePOIs) == "table" and #livePOIs > 0 then
            locs = livePOIs
        end
    end

    if #locs == 0 then
        return { mode = "normal", suppress = false }
    end

    local nearestDist = math.huge
    local nearestLoc = nil
    local stickyLoc = nil
    local stickyDist = math.huge

    for _, loc in ipairs(locs) do
        local d = PlanarDist(playerPos, loc)
        if d < nearestDist then
            nearestDist = d
            nearestLoc = loc
        end
        if self._lastQuestID == qID and self._lastTargetKey == LocKey(loc) then
            stickyLoc = loc
            stickyDist = d
        end
    end

    -- Apply hysteresis so spawns do not flicker back and forth on boundaries
    local chosenLoc = nearestLoc
    local chosenDist = nearestDist
    if stickyLoc and stickyDist <= (nearestDist + self.RETARGET_HYSTERESIS) then
        chosenLoc = stickyLoc
        chosenDist = stickyDist
    end

    self._lastQuestID = qID
    self._lastTargetKey = LocKey(chosenLoc)

    local locVertInfo = (playerIndoors == true and chosenLoc) and InspectPointVerticality(chosenLoc) or nil
    local locIsOutdoor = (playerIndoors == true and chosenLoc)
        and ((locVertInfo and locVertInfo.pureOutdoor == true) or (not locVertInfo and chosenLoc.indoors == false))
        or false

    local isMultiCountFallback = false
    do
        local aqFb = qID and snap and snap.activeQuests and snap.activeQuests[qID]
        if aqFb and type(aqFb.objectives) == "table" and #aqFb.objectives > 0 then
            local function objNeedsMulti(ob)
                if type(ob) ~= "table" then return false end
                local req = tonumber(ob.numRequired) or 0
                if req <= 1 and type(ob.text) == "string" then
                    local _, b = ob.text:match("(%d+)%s*/%s*(%d+)")
                    req = math.max(req, tonumber(b) or 0)
                end
                return req > 1
            end
            if type(activeNode.objectiveIndices) == "table" and #activeNode.objectiveIndices > 0 then
                for _, oi in ipairs(activeNode.objectiveIndices) do
                    if objNeedsMulti(aqFb.objectives[oi]) then isMultiCountFallback = true; break end
                end
            elseif activeNode.objectiveIndex and aqFb.objectives[activeNode.objectiveIndex] then
                isMultiCountFallback = objNeedsMulti(aqFb.objectives[activeNode.objectiveIndex])
            else
                for _, ob in ipairs(aqFb.objectives) do
                    if not ob.finished and objNeedsMulti(ob) then isMultiCountFallback = true; break end
                end
            end
        end
    end

    if isInteract and chosenLoc then
        local interactArrR = (isMultiCountFallback and #locs > 1) and self.AREA_SPAWN_RADIUS or self.OBJECT_ARRIVAL_RADIUS
        if chosenDist <= interactArrR and not locIsOutdoor and not HasVerticalZSeparation(playerPos, chosenLoc, 12.0) then
            return {
                mode = "in_area",
                suppress = true,
                target = chosenLoc,
                questName = qName,
                label = (isMultiCountFallback and #locs > 1) and ("In quest area: " .. qName) or ("Interact here: " .. qName),
            }
        elseif chosenDist <= self.OBJECT_NEARBY_RADIUS or #locs > 1 then
            local dtgt = chosenLoc
            if locIsOutdoor then
                dtgt = {}
                for k, v in pairs(chosenLoc) do dtgt[k] = v end
                dtgt.z = (locVertInfo and locVertInfo.groundZ) or dtgt.z
                dtgt.preferUnderground = false
            end
            return {
                mode = "direct_object",
                suppress = false,
                target = dtgt,
                questName = qName,
                label = locIsOutdoor and ("Exit cave — " .. qName) or ("Pick up / Interact: " .. qName),
                isOutdoorExit = locIsOutdoor or nil,
            }
        end
    end

    local areaRadius = (#locs == 1) and self.FALLBACK_AREA_RADIUS or self.AREA_SPAWN_RADIUS
    if chosenDist <= areaRadius and not locIsOutdoor and not HasVerticalZSeparation(playerPos, chosenLoc, 12.0) then
        return {
            mode = "in_area",
            suppress = true,
            target = chosenLoc,
            questName = qName,
            label = "In quest area: " .. qName,
        }
    end

    local outTgt = chosenLoc
    if locIsOutdoor then
        outTgt = {}
        for k, v in pairs(chosenLoc) do outTgt[k] = v end
        outTgt.z = (locVertInfo and locVertInfo.groundZ) or outTgt.z
        outTgt.preferUnderground = false
    end
    return {
        mode = "move_to_area",
        suppress = false,
        target = outTgt,
        questName = qName,
        label = locIsOutdoor and ("Exit cave — " .. qName) or ("Next Area: " .. qName),
        isOutdoorExit = locIsOutdoor or nil,
    }
end

Guidance._entitySpawnCache = {}
Guidance._questSpawnCache = {}
Guidance._reqSourceCache = {}
Guidance._itemSourceCache = {}

local function AcquireQuestieDBLibrary()
    local qdbProvider = CR.Providers and CR.Providers.QuestieDB
    if qdbProvider and qdbProvider.AcquireLibrary then
        local lib = qdbProvider:AcquireLibrary()
        if lib then return lib end
    end
    return _G.LibQuestieDB
end

local function ReadDBField(tbl, id, fieldName, methodName)
    if type(tbl) ~= "table" or type(id) ~= "number" or id <= 0 then return nil end
    if methodName and type(tbl[methodName]) == "function" then
        local ok, val = pcall(tbl[methodName], id)
        if ok and val ~= nil then return val end
    end
    if type(tbl.Get) == "function" then
        local ok, val = pcall(tbl.Get, id, fieldName)
        if ok and val ~= nil then return val end
    end
    return nil
end

function Guidance:GetQuestRequiredSourceItems(questID, rec)
    if type(questID) ~= "number" or questID <= 0 then
        return nil, nil
    end
    if type(self._requiredSourceItemsOverride) == "function" then
        local items, srcItem = self._requiredSourceItemsOverride(questID, rec)
        if type(items) == "table" and #items > 0 then
            return items, srcItem
        end
        return nil, srcItem
    end
    if rec and type(rec.requiredSourceItems) == "table" and #rec.requiredSourceItems > 0 then
        return rec.requiredSourceItems, rec.sourceItemId
    end
    self._reqSourceCache = self._reqSourceCache or {}
    local cached = self._reqSourceCache[questID]
    if cached ~= nil then
        if cached == false then return nil, nil end
        return cached.items, cached.sourceItemId
    end
    local lib = AcquireQuestieDBLibrary()
    local qdb = (lib and lib.Quest) or _G.QuestDB
    local items = ReadDBField(qdb, questID, "requiredSourceItems", "GetRequiredSourceItems")
    local srcItem = (rec and rec.sourceItemId) or ReadDBField(qdb, questID, "sourceItemId", "GetSourceItemId")
    if type(items) == "table" and #items > 0 then
        BoundedCachePut(self._reqSourceCache, "_reqSourceCacheCount", questID, { items = items, sourceItemId = srcItem })
        return items, srcItem
    end
    BoundedCachePut(self._reqSourceCache, "_reqSourceCacheCount", questID, false)
    return nil, srcItem
end

local function CollectEntityIdsSpawns(self, idList, kind, filterUiMapID, out)
    if type(idList) ~= "table" then return end
    for _, eid in ipairs(idList) do
        if type(eid) == "number" and eid > 0 then
            for _, sp in ipairs(self:QueryLiveEntitySpawns(eid, kind, filterUiMapID)) do
                out[#out + 1] = sp
            end
        end
    end
end

function Guidance:ResolveMissingSourceItemStep(questID, rec, snapshot, filterUiMapID)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    local reqItems, sourceItemId = self:GetQuestRequiredSourceItems(questID, rec)
    if type(reqItems) ~= "table" or #reqItems == 0 then
        return nil
    end
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local snap = snapshot or CR.lastSnapshot
    local lib = AcquireQuestieDBLibrary()
    local idb = (lib and lib.Item) or _G.ItemDB
    self._itemSourceCache = self._itemSourceCache or {}

    for _, itemID in ipairs(reqItems) do
        if type(itemID) == "number" and itemID > 0 and itemID ~= sourceItemId then
            local have = (lc and lc.GetBagItemCount and lc:GetBagItemCount(itemID, snap)) or 0
            if have <= 0 then
                local meta = nil
                if type(self._itemSourceOverride) == "function" then
                    meta = self._itemSourceOverride(itemID)
                elseif rec and rec.requiredSourceItemMeta and rec.requiredSourceItemMeta[itemID] then
                    meta = rec.requiredSourceItemMeta[itemID]
                else
                    meta = self._itemSourceCache[itemID]
                    if meta == nil then
                        local iName = ReadDBField(idb, itemID, "name", "GetName")
                        local npcDrops = ReadDBField(idb, itemID, "npcDrops", "GetNpcDrops")
                        local objDrops = ReadDBField(idb, itemID, "objectDrops", "GetObjectDrops")
                        local vendors = ReadDBField(idb, itemID, "vendors", "GetVendors")
                        if iName or npcDrops or objDrops or vendors then
                            meta = {
                                name = iName,
                                npcDrops = npcDrops,
                                objectDrops = objDrops,
                                vendors = vendors,
                            }
                            BoundedCachePut(self._itemSourceCache, "_itemSourceCacheCount", itemID, meta)
                        else
                            BoundedCachePut(self._itemSourceCache, "_itemSourceCacheCount", itemID, false)
                        end
                    elseif meta == false then
                        meta = nil
                    end
                end
                if type(meta) == "table" or (CR.Config and CR.Config.GetObservedItemDrops and CR.Config:GetObservedItemDrops(itemID)) then
                    local obsDrops = (CR.Config and CR.Config.GetObservedItemDrops) and CR.Config:GetObservedItemDrops(itemID) or nil
                    local mergedNpcDrops, mergedObjDrops = {}, {}
                    local seenNpc, seenObj = {}, {}
                    local function addUnique(list, seenTbl, id)
                        if type(id) == "number" and id > 0 and not seenTbl[id] then
                            seenTbl[id] = true
                            list[#list + 1] = id
                        end
                    end
                    if type(meta) == "table" then
                        for _, id in ipairs(meta.npcDrops or {}) do addUnique(mergedNpcDrops, seenNpc, id) end
                        for _, id in ipairs(meta.objectDrops or {}) do addUnique(mergedObjDrops, seenObj, id) end
                    end
                    if type(obsDrops) == "table" then
                        for id in pairs(obsDrops.npcs or {}) do addUnique(mergedNpcDrops, seenNpc, tonumber(id)) end
                        for id in pairs(obsDrops.objs or {}) do addUnique(mergedObjDrops, seenObj, tonumber(id)) end
                    end
                    local spawns = {}
                    CollectEntityIdsSpawns(self, mergedNpcDrops, "npc", filterUiMapID, spawns)
                    CollectEntityIdsSpawns(self, mergedObjDrops, "object", filterUiMapID, spawns)
                    CollectEntityIdsSpawns(self, meta and meta.vendors, "npc", filterUiMapID, spawns)
                    if #spawns == 0 and filterUiMapID ~= nil then
                        CollectEntityIdsSpawns(self, mergedNpcDrops, "npc", nil, spawns)
                        CollectEntityIdsSpawns(self, mergedObjDrops, "object", nil, spawns)
                        CollectEntityIdsSpawns(self, meta and meta.vendors, "npc", nil, spawns)
                    end
                    if #spawns > 0 then
                        return {
                            itemID = itemID,
                            itemName = (meta and meta.name) or (obsDrops and obsDrops.name) or nil,
                            spawns = spawns,
                        }
                    end
                end
            end
        end
    end
    return nil
end

local function ResolveAreaToUiMap(areaID)
    if type(areaID) ~= "number" then return nil end
    local qdbProvider = CR.Providers and CR.Providers.QuestieDB
    local lib = (qdbProvider and qdbProvider.AcquireLibrary and qdbProvider:AcquireLibrary()) or _G.LibQuestieDB
    if lib and lib.Support and type(lib.Support.Get) == "function" then
        local okZ, zdb = pcall(lib.Support.Get, "ZoneDB")
        local priv = okZ and zdb and zdb.private
        if priv then
            if priv.areaIdToUiMapIdOverride and priv.areaIdToUiMapIdOverride[areaID] then
                return priv.areaIdToUiMapIdOverride[areaID]
            end
            if priv.areaIdToUiMapId and priv.areaIdToUiMapId[areaID] then
                return priv.areaIdToUiMapId[areaID]
            end
        end
    end
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local okM, qz = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "ZoneDB")
        if okM and qz and type(qz.GetUiMapIdByAreaId) == "function" then
            local okId, uiMapID = pcall(qz.GetUiMapIdByAreaId, qz, areaID)
            if okId and type(uiMapID) == "number" then
                return uiMapID
            end
        end
    end
    return nil
end

local function ReadEntitySpawnsTable(tbl, entityID)
    if type(tbl) ~= "table" then return nil end
    if type(tbl.Get) == "function" then
        local ok, spawns = pcall(tbl.Get, entityID, "spawns")
        if ok and type(spawns) == "table" then return spawns end
    end
    if type(tbl.GetSpawns) == "function" then
        local ok, spawns = pcall(tbl.GetSpawns, entityID)
        if ok and type(spawns) == "table" then return spawns end
    end
    return nil
end

function Guidance:QueryLiveEntitySpawns(entityID, preferredKind, filterUiMapID)
    if type(entityID) ~= "number" or entityID <= 0 then return {} end

    local rawSpawns
    if type(self._spawnQueryOverride) == "function" then
        rawSpawns = self._spawnQueryOverride(entityID, preferredKind, filterUiMapID)
    else
        local cacheKey = tostring(entityID) .. ":" .. tostring(preferredKind or "npc")
        rawSpawns = self._entitySpawnCache[cacheKey]
        if rawSpawns == nil then
            local qdbProvider = CR.Providers and CR.Providers.QuestieDB
            local lib = (qdbProvider and qdbProvider.AcquireLibrary and qdbProvider:AcquireLibrary()) or _G.LibQuestieDB
            local npcTbl = (lib and (lib.Npc or lib.NPC)) or _G.NpcDB
            local objTbl = (lib and lib.Object) or _G.ObjectDB
            if preferredKind == "object" or preferredKind == "interact" then
                rawSpawns = ReadEntitySpawnsTable(objTbl, entityID) or ReadEntitySpawnsTable(npcTbl, entityID)
            else
                rawSpawns = ReadEntitySpawnsTable(npcTbl, entityID) or ReadEntitySpawnsTable(objTbl, entityID)
            end
            self._entitySpawnCache = self._entitySpawnCache or {}
            BoundedCachePut(self._entitySpawnCache, "_entitySpawnCacheCount", cacheKey, rawSpawns or false)
        elseif rawSpawns == false then
            rawSpawns = nil
        end
    end

    local out = {}
    if type(rawSpawns) == "table" then
        for areaOrMapID, coords in pairs(rawSpawns) do
            if type(coords) == "table" then
                local uiMapID = ResolveAreaToUiMap(areaOrMapID)
                if not uiMapID and type(areaOrMapID) == "number" then
                    if not filterUiMapID or areaOrMapID == filterUiMapID then
                        uiMapID = areaOrMapID
                    end
                end
                if uiMapID and (not filterUiMapID or uiMapID == filterUiMapID) then
                    for _, pt in ipairs(coords) do
                        if type(pt) == "table" and type(pt[1]) == "number" and type(pt[2]) == "number" then
                            out[#out + 1] = {
                                uiMapID = uiMapID,
                                instanceID = InferInstanceID(uiMapID),
                                x = pt[1],
                                y = pt[2],
                                mapX = pt[1],
                                mapY = pt[2],
                                coordSpace = "map",
                                npcID = (preferredKind ~= "object" and preferredKind ~= "interact") and entityID or nil,
                            }
                        end
                    end
                end
            end
        end
    end
    local obs = (CR.Config and CR.Config.GetObservedEntity)
        and CR.Config:GetObservedEntity(entityID, preferredKind == "object" or preferredKind == "interact")
        or nil
    if obs and type(obs.spawns) == "table" then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        for _, osp in ipairs(obs.spawns) do
            if type(osp) == "table" and (not filterUiMapID or not osp.m or osp.m == filterUiMapID) then
                local enriched = false
                for _, sp in ipairs(out) do
                    local wsp = (net and net.ToWorldPos and net:ToWorldPos(sp)) or sp
                    if wsp and (wsp.instanceID or sp.instanceID) == osp.inst and type(wsp.x) == "number" and type(osp.x) == "number" then
                        local dx, dy = wsp.x - osp.x, wsp.y - osp.y
                        if (dx * dx + dy * dy) <= (35 * 35) then
                            if osp.z ~= nil and sp.z == nil then sp.z = osp.z end
                            if osp.ind ~= nil and sp.indoors == nil then sp.indoors = osp.ind end
                            if (dx * dx + dy * dy) <= (25 * 25) then enriched = true end
                        end
                    end
                end
                if not enriched and osp.m and osp.mx and osp.my then
                    out[#out + 1] = {
                        uiMapID = osp.m,
                        instanceID = osp.inst or InferInstanceID(osp.m),
                        x = osp.mx,
                        y = osp.my,
                        mapX = osp.mx,
                        mapY = osp.my,
                        z = osp.z,
                        indoors = osp.ind,
                        coordSpace = "map",
                        npcID = (preferredKind ~= "object" and preferredKind ~= "interact") and entityID or nil,
                        _observed = true,
                    }
                elseif not enriched and osp.x and osp.y and osp.inst and not filterUiMapID then
                    out[#out + 1] = {
                        instanceID = osp.inst,
                        x = osp.x,
                        y = osp.y,
                        z = osp.z,
                        indoors = osp.ind,
                        _isWorld = true,
                        npcID = (preferredKind ~= "object" and preferredKind ~= "interact") and entityID or nil,
                        _observed = true,
                    }
                end
            end
        end
    end
    return out
end

function Guidance:GetQuestSpawnPoints(questID, nodes, graph, uiMapID, snapshot)
    if type(questID) ~= "number" or questID <= 0 then return {} end
    local allowCache = type(self._spawnQueryOverride) ~= "function" and type(self._questieMapOverride) ~= "function"
    local cacheKey = tostring(questID) .. ":" .. tostring(uiMapID or 0)
    self._questSpawnCache = self._questSpawnCache or {}
    if allowCache and self._questSpawnCache[cacheKey] ~= nil then
        return self._questSpawnCache[cacheKey]
    end

    local out = {}
    local seenCells = {}
    local function pushPt(pt)
        if type(pt) ~= "table" then return end
        local mx = pt.mapX or pt.x
        local my = pt.mapY or pt.y
        if type(mx) ~= "number" or type(my) ~= "number" then return end
        local m = pt.uiMapID or uiMapID or 0
        if uiMapID and m ~= 0 and m ~= uiMapID then return end
        local isMap = (pt.coordSpace == "map") or (math.abs(mx) <= 100 and math.abs(my) <= 100)
        local step = isMap and 1.5 or 60
        local cKey = tostring(m) .. ":" .. tostring(math.floor(mx / step)) .. ":" .. tostring(math.floor(my / step))
        if not seenCells[cKey] then
            seenCells[cKey] = true
            out[#out + 1] = pt
        end
    end

    local nativePOIs = (uiMapID and self.QueryNativeQuestPOI) and self:QueryNativeQuestPOI(questID, uiMapID) or {}
    local hasLiveNativePOI = #nativePOIs > 0
    if hasLiveNativePOI then
        for _, pt in ipairs(nativePOIs) do
            pushPt(pt)
        end
    end

    for _, pt in ipairs(self:QueryQuestieMapObjectiveDots(questID, uiMapID)) do
        pushPt(pt)
    end

    local seenEntities = {}
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local qState = snapshot and snapshot.activeQuests and snapshot.activeQuests[questID]

    local function collectLoc(loc, defaultKind)
        if not loc then return end
        if not (hasLiveNativePOI and loc.isNativePOI == true) then
            if not uiMapID or not loc.uiMapID or loc.uiMapID == uiMapID then
                pushPt(loc)
            end
        end
        local prefKind = (defaultKind == "interact" or defaultKind == "object") and "object" or "npc"
        if loc.objID and not seenEntities["obj:" .. tostring(loc.objID)] then
            seenEntities["obj:" .. tostring(loc.objID)] = true
            for _, sp in ipairs(self:QueryLiveEntitySpawns(loc.objID, "object", uiMapID)) do
                pushPt(sp)
            end
        end
        if loc.npcID and not seenEntities[prefKind .. ":" .. tostring(loc.npcID)] then
            seenEntities[prefKind .. ":" .. tostring(loc.npcID)] = true
            for _, sp in ipairs(self:QueryLiveEntitySpawns(loc.npcID, prefKind, uiMapID)) do
                pushPt(sp)
            end
        end
    end

    if type(nodes) == "table" then
        for _, n in ipairs(nodes) do
            if n and n.questID == questID and type(n.locations) == "table" then
                for _, loc in ipairs(n.locations) do
                    collectLoc(loc, n.objectiveKind)
                end
            end
        end
    end

    local rec = graph and graph.quests and graph.quests[questID]
    if rec and type(rec.objectives) == "table" then
        local obStates = qState and qState.objectives
        for idx, ob in ipairs(rec.objectives) do
            local st = obStates and obStates[idx]
            local done = (st and st.finished)
                or (qState and lc and lc.IsQuestObjectiveFinished and lc:IsQuestObjectiveFinished({
                    objectiveIndex = idx,
                    itemID = ob.itemID,
                    locations = ob.locations,
                    objectiveKind = ob.kind,
                    text = ob.text,
                }, ob, qState))
            if not done then
                for _, loc in ipairs(ob.locations or {}) do
                    collectLoc(loc, ob.kind)
                end
            end
        end
    end

    if #out == 0 and uiMapID and self.QueryNativeQuestPOI then
        for _, pt in ipairs(self:QueryNativeQuestPOI(questID, uiMapID)) do
            pushPt(pt)
        end
    end

    if allowCache then
        BoundedCachePut(self._questSpawnCache, "_questSpawnCacheCount", cacheKey, out)
    end
    return out
end

function Guidance:QueryNativeQuestPOI(questID, uiMapID)
    if type(questID) ~= "number" or questID <= 0 then
        return {}
    end
    local cql = _G.C_QuestLog
    local hasPoiFn = type(_G.QuestPOIGetIconInfo) == "function"
    if type(cql) ~= "table" and not hasPoiFn then
        return {}
    end
    local out = {}
    local seen = {}

    local function pushNorm(wx, wy, m, isNextWp)
        if type(wx) ~= "number" or type(wy) ~= "number" or type(m) ~= "number" or m <= 0 then
            return
        end
        if uiMapID and m ~= uiMapID then
            return
        end
        local sx = (wx >= 0 and wx <= 1 and wy >= 0 and wy <= 1) and (wx * 100) or wx
        local sy = (wx >= 0 and wx <= 1 and wy >= 0 and wy <= 1) and (wy * 100) or wy
        if sx < 0 or sx > 100 or sy < 0 or sy > 100 then
            return
        end
        local key = string.format("%d:%.2f:%.2f", m, sx, sy)
        if not seen[key] then
            seen[key] = true
            out[#out + 1] = {
                uiMapID = m,
                instanceID = InferInstanceID(m),
                x = sx,
                y = sy,
                mapX = sx,
                mapY = sy,
                coordSpace = "map",
                isNativePOI = true,
                isNextWaypoint = isNextWp or nil,
            }
        end
    end

    local knownOtherMap = false
    if type(cql) == "table" and type(cql.GetNextWaypoint) == "function" then
        local okW, r1, r2, r3 = pcall(cql.GetNextWaypoint, questID)
        if okW then
            if type(r3) == "number" then
                if type(r1) == "number" and r1 > 0 then
                    if uiMapID and r1 ~= uiMapID then
                        knownOtherMap = true
                    else
                        pushNorm(r2, r3, r1, true)
                    end
                end
            elseif uiMapID and type(r1) == "number" and type(r2) == "number" then
                pushNorm(r1, r2, uiMapID, true)
            end
        end
    end
    if knownOtherMap then
        return {}
    end
    if type(cql) == "table" and uiMapID and type(cql.GetNextWaypointForMap) == "function" then
        local okWM, wx, wy = pcall(cql.GetNextWaypointForMap, questID, uiMapID)
        if okWM then
            pushNorm(wx, wy, uiMapID, true)
        end
    end
    local effMap = uiMapID or (out[1] and out[1].uiMapID)
    if type(cql) == "table" and effMap and type(cql.GetQuestsOnMap) == "function" then
        local okM, mapQuests = pcall(cql.GetQuestsOnMap, effMap)
        if okM and type(mapQuests) == "table" then
            for _, info in ipairs(mapQuests) do
                if type(info) == "table" and info.questID == questID then
                    pushNorm(info.x, info.y, effMap, false)
                end
            end
        end
    end
    if hasPoiFn and effMap then
        local okP, _, px, py = pcall(_G.QuestPOIGetIconInfo, questID)
        if okP and type(px) == "number" and type(py) == "number" then
            pushNorm(px, py, effMap, false)
        end
    end
    return out
end

local function SmoothClosedPolygon(poly, passes)
    local curr = poly
    for _ = 1, (passes or 1) do
        local n = #curr
        if n < 3 then break end
        local nextPoly = {}
        for i = 1, n do
            local a = curr[i]
            local b = curr[(i % n) + 1]
            nextPoly[#nextPoly + 1] = { x = 0.75 * a.x + 0.25 * b.x, y = 0.75 * a.y + 0.25 * b.y }
            nextPoly[#nextPoly + 1] = { x = 0.25 * a.x + 0.75 * b.x, y = 0.25 * a.y + 0.75 * b.y }
        end
        curr = nextPoly
    end
    return curr
end

local function BuildCirclePolygon(cx, cy, radius, segments)
    segments = segments or 24
    local out = {}
    local step = (2 * math.pi) / segments
    for i = 0, segments - 1 do
        local a = i * step
        out[#out + 1] = { x = cx + math.cos(a) * radius, y = cy + math.sin(a) * radius }
    end
    return out
end

function Guidance:QueryQuestieMapObjectiveDots(questID, filterUiMapID)
    if type(questID) ~= "number" or questID <= 0 then return {} end
    if type(self._questieMapOverride) == "function" then
        local custom = self._questieMapOverride(questID, filterUiMapID)
        if type(custom) == "table" then
            local out = {}
            for _, pt in ipairs(custom) do
                if type(pt) == "table" and type(pt.x) == "number" and type(pt.y) == "number"
                    and (not filterUiMapID or not pt.uiMapID or pt.uiMapID == filterUiMapID)
                then
                    out[#out + 1] = {
                        uiMapID = pt.uiMapID or filterUiMapID,
                        instanceID = pt.instanceID or 1,
                        x = pt.x,
                        y = pt.y,
                        mapX = pt.mapX or pt.x,
                        mapY = pt.mapY or pt.y,
                        coordSpace = "map",
                    }
                end
            end
            return out
        end
        return {}
    end

    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return {}
    end
    local okM, qMap = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieMap")
    if not okM or type(qMap) ~= "table" or type(qMap.questIdFrames) ~= "table" then
        return {}
    end
    local frames = qMap.questIdFrames[questID]
    if type(frames) ~= "table" then
        return {}
    end

    local out = {}
    for _, frameRef in pairs(frames) do
        local icon = (type(frameRef) == "string" and _G[frameRef]) or frameRef
        if type(icon) == "table" and not icon.miniMapIcon and not icon.hidden
            and (not icon.IsShown or icon:IsShown())
            and type(icon.x) == "number" and type(icon.y) == "number"
            and type(icon.UiMapID) == "number"
            and (not filterUiMapID or icon.UiMapID == filterUiMapID)
        then
            local d = icon.data
            local isNonObjective = d and (
                d.IsObjectiveNote == false
                or d.Type == "available"
                or d.Type == "complete"
                or d.Type == "incomplete"
                or d.Type == "manual"
                or (d.ObjectiveData and d.ObjectiveData.Completed == true)
            )
            if not isNonObjective then
                out[#out + 1] = {
                    uiMapID = icon.UiMapID,
                    instanceID = InferInstanceID(icon.UiMapID),
                    x = icon.x,
                    y = icon.y,
                    mapX = icon.x,
                    mapY = icon.y,
                    coordSpace = "map",
                }
            end
        end
    end
    return out
end

local function BuildMarchingSquaresContour(cluster, radius)
    if type(cluster) ~= "table" or #cluster == 0 then return nil end
    if #cluster == 1 then
        return BuildCirclePolygon(cluster[1].x, cluster[1].y, radius, 24)
    end

    local minX, maxX = math.huge, -math.huge
    local minY, maxY = math.huge, -math.huge
    for _, p in ipairs(cluster) do
        if p.x < minX then minX = p.x end
        if p.x > maxX then maxX = p.x end
        if p.y < minY then minY = p.y end
        if p.y > maxY then maxY = p.y end
    end

    local pad = radius * 1.25
    local x0, x1 = minX - pad, maxX + pad
    local y0, y1 = minY - pad, maxY + pad
    local spanX = math.max(x1 - x0, 1e-4)
    local spanY = math.max(y1 - y0, 1e-4)
    local maxSpan = math.max(spanX, spanY)

    local nx = math.max(14, math.min(34, math.floor((spanX / maxSpan) * 28 + 0.5)))
    local ny = math.max(14, math.min(34, math.floor((spanY / maxSpan) * 28 + 0.5)))
    local dx = spanX / nx
    local dy = spanY / ny

    -- Build MST bridge segments so tight contour radius stays connected across sparse clusters
    -- without inflating dense areas or filling concave notches.
    local bridges = {}
    local nPts = #cluster
    if nPts >= 2 then
        local bridgeThreshSq = (1.5 * radius) ^ 2
        local inTree = { [1] = true }
        local minDistSq = {}
        local parent = {}
        local p1 = cluster[1]
        for i = 2, nPts do
            local pi = cluster[i]
            local ddx, ddy = pi.x - p1.x, pi.y - p1.y
            minDistSq[i] = ddx * ddx + ddy * ddy
            parent[i] = 1
        end
        for _ = 2, nPts do
            local bestIdx, bestD = nil, math.huge
            for i = 2, nPts do
                if not inTree[i] and minDistSq[i] < bestD then
                    bestD = minDistSq[i]
                    bestIdx = i
                end
            end
            if not bestIdx then break end
            inTree[bestIdx] = true
            local parIdx = parent[bestIdx]
            if bestD > bridgeThreshSq and parIdx then
                local a = cluster[parIdx]
                local b = cluster[bestIdx]
                bridges[#bridges + 1] = {
                    ax = a.x,
                    ay = a.y,
                    dx = b.x - a.x,
                    dy = b.y - a.y,
                    invLenSq = 1 / bestD,
                }
            end
            local bn = cluster[bestIdx]
            for i = 2, nPts do
                if not inTree[i] then
                    local pi = cluster[i]
                    local ddx, ddy = pi.x - bn.x, pi.y - bn.y
                    local dSq = ddx * ddx + ddy * ddy
                    if dSq < minDistSq[i] then
                        minDistSq[i] = dSq
                        parent[i] = bestIdx
                    end
                end
            end
        end
    end

    -- Sample scalar distance field on (nx+1) x (ny+1) grid (squared dist inner loop, sqrt once per cell corner)
    local val = {}
    local numBridges = #bridges
    for ix = 0, nx do
        local col = {}
        local gx = x0 + ix * dx
        for iy = 0, ny do
            local gy = y0 + iy * dy
            local bestDSq = math.huge
            for _, p in ipairs(cluster) do
                local ddx = gx - p.x
                local ddy = gy - p.y
                local dSq = ddx * ddx + ddy * ddy
                if dSq < bestDSq then bestDSq = dSq end
            end
            for bi = 1, numBridges do
                local br = bridges[bi]
                local t = ((gx - br.ax) * br.dx + (gy - br.ay) * br.dy) * br.invLenSq
                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                local px = br.ax + t * br.dx
                local py = br.ay + t * br.dy
                local ddx, ddy = gx - px, gy - py
                local dSq = ddx * ddx + ddy * ddy
                if dSq < bestDSq then bestDSq = dSq end
            end
            col[iy] = math.sqrt(bestDSq)
        end
        val[ix] = col
    end

    local function edgeKey(ix, iy, edge)
        if edge == 0 then
            return "H:" .. ix .. ":" .. iy
        elseif edge == 1 then
            return "V:" .. (ix + 1) .. ":" .. iy
        elseif edge == 2 then
            return "H:" .. ix .. ":" .. (iy + 1)
        else
            return "V:" .. ix .. ":" .. iy
        end
    end

    local function edgePt(ix, iy, edge)
        local gx0 = x0 + ix * dx
        local gy0 = y0 + iy * dy
        local va, vb, ax, ay, bx, by
        if edge == 0 then
            va, vb = val[ix][iy], val[ix + 1][iy]
            ax, ay, bx, by = gx0, gy0, gx0 + dx, gy0
        elseif edge == 1 then
            va, vb = val[ix + 1][iy], val[ix + 1][iy + 1]
            ax, ay, bx, by = gx0 + dx, gy0, gx0 + dx, gy0 + dy
        elseif edge == 2 then
            va, vb = val[ix][iy + 1], val[ix + 1][iy + 1]
            ax, ay, bx, by = gx0, gy0 + dy, gx0 + dx, gy0 + dy
        else
            va, vb = val[ix][iy], val[ix][iy + 1]
            ax, ay, bx, by = gx0, gy0, gx0, gy0 + dy
        end
        local denom = vb - va
        local t = math.abs(denom) > 1e-9 and ((radius - va) / denom) or 0.5
        if t < 0.02 then t = 0.02 elseif t > 0.98 then t = 0.98 end
        return { x = ax + t * (bx - ax), y = ay + t * (by - ay) }
    end

    -- Directed lookup keeping inside region on the LEFT side of (fromEdge -> toEdge)
    local CASE_PAIRS = {
        [1]  = { { 0, 3 } },
        [2]  = { { 1, 0 } },
        [3]  = { { 1, 3 } },
        [4]  = { { 2, 1 } },
        [6]  = { { 2, 0 } },
        [7]  = { { 2, 3 } },
        [8]  = { { 3, 2 } },
        [9]  = { { 0, 2 } },
        [11] = { { 1, 2 } },
        [12] = { { 3, 1 } },
        [13] = { { 0, 1 } },
        [14] = { { 3, 0 } },
    }

    local adj = {}
    local allEdges = {}
    local function addDirectedEdge(fromK, toK, pt)
        adj[fromK] = { to = toK, pt = pt }
        allEdges[#allEdges + 1] = fromK
    end

    for ix = 0, nx - 1 do
        for iy = 0, ny - 1 do
            local vbl = val[ix][iy]
            local vbr = val[ix + 1][iy]
            local vtr = val[ix + 1][iy + 1]
            local vtl = val[ix][iy + 1]
            local mask = (vbl <= radius and 1 or 0)
                + (vbr <= radius and 2 or 0)
                + (vtr <= radius and 4 or 0)
                + (vtl <= radius and 8 or 0)
            if mask ~= 0 and mask ~= 15 then
                local pairsList = CASE_PAIRS[mask]
                if not pairsList then
                    local centerVal = (vbl + vbr + vtr + vtl) * 0.25
                    if mask == 5 then
                        pairsList = (centerVal <= radius) and { { 2, 3 }, { 0, 1 } } or { { 0, 3 }, { 2, 1 } }
                    elseif mask == 10 then
                        pairsList = (centerVal <= radius) and { { 1, 2 }, { 3, 0 } } or { { 1, 0 }, { 3, 2 } }
                    end
                end
                if pairsList then
                    for _, pair in ipairs(pairsList) do
                        local fk = edgeKey(ix, iy, pair[1])
                        local tk = edgeKey(ix, iy, pair[2])
                        addDirectedEdge(fk, tk, edgePt(ix, iy, pair[1]))
                    end
                end
            end
        end
    end

    local usedKeys = {}
    local bestLoop = nil
    for _, startK in ipairs(allEdges) do
        if not usedKeys[startK] then
            local loop = {}
            local curK = startK
            local safety = 0
            local maxSteps = (nx + 2) * (ny + 2) * 4
            while curK and not usedKeys[curK] and safety < maxSteps do
                safety = safety + 1
                usedKeys[curK] = true
                local step = adj[curK]
                if not step then break end
                loop[#loop + 1] = step.pt
                curK = step.to
                if curK == startK then
                    break
                end
            end
            if curK == startK and #loop >= 6 and (not bestLoop or #loop > #bestLoop) then
                bestLoop = loop
            end
        end
    end

    if not bestLoop or #bestLoop < 6 then
        return nil
    end

    -- Decimate nearly-collinear tiny steps along cell corners while preserving silhouette shape
    local minStepSq = (0.85 * math.min(dx, dy)) ^ 2
    local simplified = { bestLoop[1] }
    for i = 2, #bestLoop do
        local prev = simplified[#simplified]
        local curr = bestLoop[i]
        local sdx, sdy = curr.x - prev.x, curr.y - prev.y
        if (sdx * sdx + sdy * sdy) >= minStepSq then
            simplified[#simplified + 1] = curr
        end
    end
    if #simplified >= 8 then
        local first = simplified[1]
        local last = simplified[#simplified]
        if ((first.x - last.x) ^ 2 + (first.y - last.y) ^ 2) < (minStepSq * 0.5) then
            simplified[#simplified] = nil
        end
        bestLoop = simplified
    end

    if #bestLoop <= 22 then
        bestLoop = SmoothClosedPolygon(bestLoop, 1)
    end
    return bestLoop
end

local function DeriveMapPctFromWorld(wx, wy, targetUiMapID, anchors)
    local anchor = anchors and targetUiMapID and anchors[targetUiMapID]
    if anchor and anchor.x and anchor.y and anchor.mapX and anchor.mapY then
        return anchor.mapX + (anchor.y - wy) / MAP_PCT_TO_YARDS, anchor.mapY + (anchor.x - wx) / MAP_PCT_TO_YARDS
    end
    return nil, nil
end

function Guidance:DistanceToArea(pos, area)
    if not pos or not area then
        return math.huge, area and area.center or nil
    end
    local pts = (type(area.spawns) == "table" and #area.spawns > 0 and area.spawns)
        or (type(area.outline) == "table" and #area.outline > 0 and area.outline)
        or nil
    if pts then
        local bestD = math.huge
        local bestPt = area.center
        for _, pt in ipairs(pts) do
            local d = PlanarDist(pos, pt)
            if d < bestD then
                bestD = d
                bestPt = pt
            end
        end
        return bestD, bestPt
    end
    if area.center then
        local d = PlanarDist(pos, area.center)
        if d == math.huge then return math.huge, area.center end
        return math.max(0, d - (area.radiusYards or 0)), area.center
    end
    return math.huge, nil
end

local function SelectInteriorSteerTarget(area)
    if not area then return nil end
    if area.nativePOITarget then
        return area.nativePOITarget
    end
    local spawns = area.spawns
    local center = area.center
    if type(spawns) == "table" and #spawns > 0 and center then
        local bestSp, bestD = nil, math.huge
        for _, sp in ipairs(spawns) do
            local d = PlanarDist(sp, center)
            if d < bestD then
                bestD = d
                bestSp = sp
            end
        end
        if bestSp then
            return bestSp
        end
    end
    return center
end

function Guidance:ReRankAreasForPlayer(areas, playerPos)
    if type(areas) ~= "table" or #areas < 2 or not playerPos then
        return false
    end
    if areas[1] and areas[1].nativePOILocked == true then
        areas[1].isPrimary = true
        areas[1].steerTarget = SelectInteriorSteerTarget(areas[1])
        return false
    end
    local dists = {}
    local closests = {}
    local bestIdx = 1
    local bestDist = math.huge
    for i, area in ipairs(areas) do
        local d, pt = self:DistanceToArea(playerPos, area)
        dists[i] = d
        closests[i] = pt
        if d < bestDist then
            bestDist = d
            bestIdx = i
        end
    end
    local curDist = dists[1] or math.huge
    if bestIdx ~= 1 and (bestDist + self.RETARGET_HYSTERESIS) < curDist then
        local newPrimary = areas[bestIdx]
        newPrimary.isPrimary = true
        newPrimary.steerTarget = SelectInteriorSteerTarget(newPrimary)
        local rest = {}
        for i, area in ipairs(areas) do
            if i ~= bestIdx then
                area.isPrimary = false
                area.steerTarget = nil
                area._rankDist = dists[i] or math.huge
                rest[#rest + 1] = area
            end
        end
        table.sort(rest, function(a, b) return (a._rankDist or 0) < (b._rankDist or 0) end)
        areas[1] = newPrimary
        for i, area in ipairs(rest) do
            area._rankDist = nil
            areas[i + 1] = area
        end
        return true
    end
    for i, area in ipairs(areas) do
        area.isPrimary = (i == 1)
        area.steerTarget = (i == 1) and SelectInteriorSteerTarget(area) or nil
    end
    return false
end

function Guidance:BuildObjectiveAreas(activeNode, plan, playerPos, snapshot, opts)
    local isStarterDropPickup = activeNode and activeNode.kind == "pickup"
        and activeNode.locations and activeNode.locations[1]
        and activeNode.locations[1].isStarterItemDrop == true
    if not activeNode or (activeNode.kind ~= "objective" and not isStarterDropPickup) then
        return nil
    end
    if activeNode.objectiveKind == "talk" then
        return nil
    end
    opts = opts or {}

    local collected = {}
    local function addLoc(loc, defaultKind)
        if loc and (loc.x ~= nil or loc.mapX ~= nil) then
            collected[#collected + 1] = {
                loc = loc,
                kind = defaultKind,
            }
        end
    end

    for _, loc in ipairs(activeNode.locations or {}) do
        addLoc(loc, activeNode.objectiveKind)
    end

    local qID = activeNode.questID
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local qState = qID and snapshot and snapshot.activeQuests and snapshot.activeQuests[qID]
    if qID and plan and plan.orderedNodes then
        for _, node in ipairs(plan.orderedNodes) do
            if node ~= activeNode and node.kind == "objective" and node.questID == qID then
                local done = qState and lc and lc.IsQuestObjectiveFinished and lc:IsQuestObjectiveFinished(node, nil, qState)
                if not done then
                    for _, loc in ipairs(node.locations or {}) do
                        addLoc(loc, node.objectiveKind)
                    end
                end
            end
        end
    end

    local rec = qID and plan and plan.graph and plan.graph.quests and plan.graph.quests[qID]
    local qAPI = CR.Compat and CR.Compat.QuestAPI
    local areaQuestName = (rec and rec.name)
        or (activeNode and activeNode.questName)
        or (qState and qState.title)
        or (qID and qAPI and qAPI.GetQuestName and qAPI:GetQuestName(qID))
        or nil
    local areaQuestLevel = (qState and qState.level)
        or (rec and rec.questLevel)
        or nil
    local areaObjectiveText = (reqStep and reqStep.itemName and ("Gather " .. tostring(reqStep.itemName)))
        or (activeNode and activeNode.label)
        or nil
    local finishedObjLocs = {}
    local finishedObjCount = 0
    local unfinishedObjCount = 0
    if rec and type(rec.objectives) == "table" then
        local obStates = qState and qState.objectives
        for idx, ob in ipairs(rec.objectives) do
            local st = obStates and obStates[idx]
            local done = (st and st.finished)
                or (qState and lc and lc.IsQuestObjectiveFinished and lc:IsQuestObjectiveFinished({
                    objectiveIndex = idx,
                    itemID = ob.itemID,
                    locations = ob.locations,
                    objectiveKind = ob.kind,
                    text = ob.text,
                }, ob, qState))
            if done then
                finishedObjCount = finishedObjCount + 1
                for _, loc in ipairs(ob.locations or {}) do
                    finishedObjLocs[#finishedObjLocs + 1] = loc
                end
            else
                unfinishedObjCount = unfinishedObjCount + 1
                for _, loc in ipairs(ob.locations or {}) do
                    addLoc(loc, ob.kind)
                end
            end
        end
    end
    if qState and type(qState.objectives) == "table" and (finishedObjCount + unfinishedObjCount) < #qState.objectives then
        local fCount, uCount = 0, 0
        for _, st in ipairs(qState.objectives) do
            if st and st.finished then
                fCount = fCount + 1
            else
                uCount = uCount + 1
            end
        end
        if fCount > finishedObjCount then finishedObjCount = fCount end
        if uCount > unfinishedObjCount then unfinishedObjCount = uCount end
    end

    local net = CR.Navigation.TravelNetwork
    local steerPos = opts.steerPos
    local targetUiMapID = (steerPos and steerPos.uiMapID) or (collected[1] and collected[1].loc.uiMapID)
        or (playerPos and playerPos.uiMapID)
    local inferredInst = targetUiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(targetUiMapID)
    local targetInstID = (inferredInst ~= nil and inferredInst)
        or (steerPos and steerPos.instanceID ~= nil and steerPos.instanceID)
        or (playerPos and playerPos.instanceID ~= nil and playerPos.instanceID)
        or 1

    local rawPoints = {}
    local fromQuestiePins = false
    local fromNativePOI = false
    local hasStaticNonNativeLocs = false
    local nativePOIs = (qID and self.QueryNativeQuestPOI) and self:QueryNativeQuestPOI(qID, targetUiMapID) or {}
    if not targetUiMapID and nativePOIs[1] and nativePOIs[1].uiMapID then
        targetUiMapID = nativePOIs[1].uiMapID
        targetInstID = nativePOIs[1].instanceID or InferInstanceID(targetUiMapID)
    end
    local reqStep = qID and self:ResolveMissingSourceItemStep(qID, rec, snapshot, targetUiMapID) or nil
    if reqStep and type(reqStep.spawns) == "table" and #reqStep.spawns > 0 then
        rawPoints = reqStep.spawns
        if reqStep.spawns[1].uiMapID then
            targetUiMapID = reqStep.spawns[1].uiMapID
            targetInstID = InferInstanceID(targetUiMapID)
        end
    else
        for _, item in ipairs(collected) do
            if not (item.loc and item.loc.isNativePOI == true) then
                hasStaticNonNativeLocs = true
                break
            end
        end
        local questieDots = qID and self:QueryQuestieMapObjectiveDots(qID, targetUiMapID) or {}
        if #questieDots > 0 then
            rawPoints = questieDots
            fromQuestiePins = true
        elseif not hasStaticNonNativeLocs and #nativePOIs > 0 then
            rawPoints = nativePOIs
            fromNativePOI = true
        else
            if #collected == 0 then
                return nil
            end
            -- Query live QuestieDB spawns for every entity ID tied to unfinished quest objectives
            local seenEntities = {}
            for _, item in ipairs(collected) do
                local loc = item.loc
                local prefKind = (item.kind == "interact" or item.kind == "object") and "object" or "npc"
                local hadLiveForItem = false
                if loc.objID then
                    local okKey = "obj:" .. tostring(loc.objID)
                    local liveList = seenEntities[okKey]
                    if liveList == nil then
                        liveList = self:QueryLiveEntitySpawns(loc.objID, "object", targetUiMapID) or {}
                        seenEntities[okKey] = liveList
                        for _, sp in ipairs(liveList) do
                            rawPoints[#rawPoints + 1] = sp
                        end
                    end
                    if #liveList > 0 then hadLiveForItem = true end
                end
                if loc.npcID then
                    local nkKey = prefKind .. ":" .. tostring(loc.npcID)
                    local liveList = seenEntities[nkKey]
                    if liveList == nil then
                        liveList = self:QueryLiveEntitySpawns(loc.npcID, prefKind, targetUiMapID) or {}
                        seenEntities[nkKey] = liveList
                        for _, sp in ipairs(liveList) do
                            rawPoints[#rawPoints + 1] = sp
                        end
                    end
                    if #liveList > 0 then hadLiveForItem = true end
                end
                if not hadLiveForItem and not (loc.isNativePOI == true and #nativePOIs > 0) then
                    if not targetUiMapID or not loc.uiMapID or loc.uiMapID == targetUiMapID then
                        rawPoints[#rawPoints + 1] = loc
                    end
                end
            end
            if #rawPoints == 0 and #nativePOIs > 0 then
                for _, pt in ipairs(nativePOIs) do
                    rawPoints[#rawPoints + 1] = pt
                end
                fromNativePOI = true
            end
        end
    end

    local isPartialMultiObj = (finishedObjCount >= 1 and unfinishedObjCount >= 1)
    local function isStaleMultiObjPOI(nPoi)
        if not nPoi then return false end
        if isPartialMultiObj and (fromQuestiePins or hasStaticNonNativeLocs) then
            return true
        end
        if #finishedObjLocs > 0 then
            local minFinD = math.huge
            for _, fLoc in ipairs(finishedObjLocs) do
                local fd = PlanarDist(nPoi, fLoc)
                if fd < minFinD then minFinD = fd end
            end
            if minFinD <= 75 then
                local minUnfinD = math.huge
                for _, rp in ipairs(rawPoints) do
                    local rd = PlanarDist(nPoi, rp)
                    if rd < minUnfinD then minUnfinD = rd end
                end
                if minFinD < minUnfinD then
                    return true
                end
            end
        end
        return false
    end

    -- Combine agreeing Blizzard POIs with Questie spawn clouds for maximum accuracy
    -- (respect [Test 119] discrepancy threshold for single/pair pins so Blizzard wins when disagreeing)
    if not (reqStep and type(reqStep.spawns) == "table" and #reqStep.spawns > 0)
        and not fromNativePOI and #rawPoints > 0 and #nativePOIs > 0
    then
        local isNewZoneCombine = (targetUiMapID or 0) >= 2000
        local combineAgreeRadius = (#rawPoints <= 2) and (isNewZoneCombine and 40 or 60) or 140
        for _, nPoi in ipairs(nativePOIs) do
            if not isStaleMultiObjPOI(nPoi) then
                local minD = math.huge
                for _, rp in ipairs(rawPoints) do
                    local d = PlanarDist(nPoi, rp)
                    if d < minD then minD = d end
                end
                if minD <= combineAgreeRadius then
                    rawPoints[#rawPoints + 1] = {
                        uiMapID = nPoi.uiMapID or targetUiMapID,
                        instanceID = (nPoi.instanceID ~= nil) and nPoi.instanceID or targetInstID,
                        x = nPoi.x,
                        y = nPoi.y,
                        mapX = nPoi.mapX or nPoi.x,
                        mapY = nPoi.mapY or nPoi.y,
                        coordSpace = nPoi.coordSpace or "map",
                        _isBlizzardPOI = true,
                    }
                end
            end
        end
    end

    local anchors = {}
    if net and type(net.FLIGHT_NODES) == "table" then
        for _, fn in pairs(net.FLIGHT_NODES) do
            if fn.uiMapID and not fn.druidOnly and not anchors[fn.uiMapID] then
                anchors[fn.uiMapID] = fn
            end
        end
    end

    local useWorld = (net and type(net.ToWorldPos) == "function")
    local normalized = {}
    for _, pt in ipairs(rawPoints) do
        if useWorld then
            local wp = net:ToWorldPos(pt)
            local wpInst = (wp and wp.instanceID ~= nil) and wp.instanceID or 1
            if wp and type(wp.x) == "number" and type(wp.y) == "number"
                and (math.abs(wp.x) > 100 or math.abs(wp.y) > 100)
                and wpInst == targetInstID
            then
                normalized[#normalized + 1] = {
                    x = wp.x,
                    y = wp.y,
                    mapX = wp.mapX or pt.mapX,
                    mapY = wp.mapY or pt.mapY,
                    uiMapID = pt.uiMapID or targetUiMapID,
                    instanceID = wpInst,
                    _isBlizzardPOI = pt._isBlizzardPOI or nil,
                }
            else
                useWorld = false
                break
            end
        end
    end

    local scaleToUnit = 1
    if not useWorld then
        normalized = {}
        scaleToUnit = 1 / MAP_PCT_TO_YARDS
        for _, pt in ipairs(rawPoints) do
            local mx = pt.mapX or ((pt.coordSpace == "map" or (pt.x >= 0 and pt.x <= 100)) and pt.x) or nil
            local my = pt.mapY or ((pt.coordSpace == "map" or (pt.y >= 0 and pt.y <= 100)) and pt.y) or nil
            if type(mx) == "number" and type(my) == "number" and (not targetUiMapID or not pt.uiMapID or pt.uiMapID == targetUiMapID) then
                normalized[#normalized + 1] = {
                    x = mx,
                    y = my,
                    mapX = mx,
                    mapY = my,
                    uiMapID = pt.uiMapID or targetUiMapID,
                    instanceID = (pt.instanceID ~= nil) and pt.instanceID or targetInstID,
                    coordSpace = "map",
                    _isBlizzardPOI = pt._isBlizzardPOI or nil,
                }
            end
        end
    end

    if #normalized == 0 then
        return nil
    end

    -- Deduplicate near-identical spawns so dense mob packs don't inflate contour cost
    local dedupSq = (10 * scaleToUnit) ^ 2
    local deduped = {}
    for _, p in ipairs(normalized) do
        local dup = nil
        for _, q in ipairs(deduped) do
            local dx, dy = p.x - q.x, p.y - q.y
            if (dx * dx + dy * dy) <= dedupSq then
                dup = q
                break
            end
        end
        if dup then
            if p._isBlizzardPOI then dup._isBlizzardPOI = true end
        else
            deduped[#deduped + 1] = p
        end
    end

    -- Prune isolated Questie cliff outliers from larger spawn clouds (never drop Blizzard POIs)
    if #deduped >= 8 and not fromNativePOI then
        local normNativePOIs = {}
        for _, np in ipairs(nativePOIs or {}) do
            if useWorld and net and type(net.ToWorldPos) == "function" then
                local wp = net:ToWorldPos(np)
                if wp and type(wp.x) == "number" and type(wp.y) == "number"
                    and ((wp.instanceID ~= nil) and wp.instanceID or 1) == targetInstID
                then
                    normNativePOIs[#normNativePOIs + 1] = wp
                end
            else
                local nmx = np.mapX or ((np.coordSpace == "map" or (np.x >= 0 and np.x <= 100)) and np.x) or nil
                local nmy = np.mapY or ((np.coordSpace == "map" or (np.y >= 0 and np.y <= 100)) and np.y) or nil
                if type(nmx) == "number" and type(nmy) == "number" then
                    normNativePOIs[#normNativePOIs + 1] = { x = nmx, y = nmy }
                end
            end
        end
        local neighborSq = (175 * scaleToUnit) ^ 2
        local poiKeepSq = (220 * scaleToUnit) ^ 2
        local kept = {}
        for i, p in ipairs(deduped) do
            local keep = p._isBlizzardPOI == true
            if not keep then
                for j, q in ipairs(deduped) do
                    if i ~= j then
                        local dx, dy = p.x - q.x, p.y - q.y
                        if (dx * dx + dy * dy) <= neighborSq then
                            keep = true
                            break
                        end
                    end
                end
            end
            if not keep and #normNativePOIs > 0 then
                for _, np in ipairs(normNativePOIs) do
                    local dx, dy = p.x - np.x, p.y - np.y
                    if (dx * dx + dy * dy) <= poiKeepSq then
                        keep = true
                        break
                    end
                end
            end
            if keep then
                kept[#kept + 1] = p
            end
        end
        if #kept >= 4 then
            deduped = kept
        end
    end

    local isInteract = (activeNode.objectiveKind == "interact" or activeNode.objectiveKind == "object")
    if isInteract and not reqStep and not fromNativePOI and #deduped <= 1 then
        local interactDisagreesNative = false
        if nativePOIs and nativePOIs[1] and deduped[1] then
            local interactAgree = ((targetUiMapID or 0) >= 2000) and 40 or 60
            interactDisagreesNative = (PlanarDist(nativePOIs[1], deduped[1]) > interactAgree)
        end
        if not interactDisagreesNative then
            return nil
        end
    end

    -- Cluster spawn points into distinct blue quest areas
    local linkSq = (self.AREA_CLUSTER_LINK_YARDS * scaleToUnit) ^ 2
    local visited = {}
    local clusters = {}
    for i = 1, #deduped do
        if not visited[i] then
            visited[i] = true
            local queue = { i }
            local cluster = {}
            local head = 1
            while head <= #queue do
                local idx = queue[head]
                head = head + 1
                local cp = deduped[idx]
                cluster[#cluster + 1] = cp
                for j = 1, #deduped do
                    if not visited[j] then
                        local np = deduped[j]
                        local dx, dy = cp.x - np.x, cp.y - np.y
                        if (dx * dx + dy * dy) <= linkSq then
                            visited[j] = true
                            queue[#queue + 1] = j
                        end
                    end
                end
            end
            clusters[#clusters + 1] = cluster
        end
    end

    local isMultiCountObjective = false
    do
        local snapForCount = snapshot or CR.lastSnapshot
        local aqForCount = qID and snapForCount and snapForCount.activeQuests and snapForCount.activeQuests[qID]
        if aqForCount and type(aqForCount.objectives) == "table" and #aqForCount.objectives > 0 then
            local function checkReqCount(ob)
                if type(ob) ~= "table" then return 0 end
                local req = tonumber(ob.numRequired) or 0
                if req <= 1 and type(ob.text) == "string" then
                    local _, b = ob.text:match("(%d+)%s*/%s*(%d+)")
                    req = math.max(req, tonumber(b) or 0)
                end
                return req
            end
            if type(activeNode.objectiveIndices) == "table" and #activeNode.objectiveIndices > 0 then
                for _, oi in ipairs(activeNode.objectiveIndices) do
                    if checkReqCount(aqForCount.objectives[oi]) > 1 then
                        isMultiCountObjective = true
                        break
                    end
                end
            elseif activeNode.objectiveIndex and aqForCount.objectives[activeNode.objectiveIndex] then
                isMultiCountObjective = (checkReqCount(aqForCount.objectives[activeNode.objectiveIndex]) > 1)
            else
                for _, ob in ipairs(aqForCount.objectives) do
                    if not ob.finished and checkReqCount(ob) > 1 then
                        isMultiCountObjective = true
                        break
                    end
                end
            end
        end
    end
    local hasMultipleSpawns = (#clusters > 1) or (#deduped > 1)

    local areas = {}
    for _, cluster in ipairs(clusters) do
        local sumX, sumY = 0, 0
        for _, p in ipairs(cluster) do
            sumX = sumX + p.x
            sumY = sumY + p.y
        end
        local cx, cy = sumX / #cluster, sumY / #cluster
        local maxR = 0
        for _, p in ipairs(cluster) do
            local d = math.sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2)
            if d > maxR then maxR = d end
        end

        local singleRadYards = fromNativePOI and self.NATIVE_POI_SINGLE_RADIUS_YARDS or self.SINGLE_POINT_RADIUS_YARDS
        local contourRadius = self.CONTOUR_RADIUS_YARDS * scaleToUnit
        local rawOutline
        if #cluster == 1 then
            rawOutline = BuildCirclePolygon(cx, cy, singleRadYards * scaleToUnit, 24)
        else
            rawOutline = BuildMarchingSquaresContour(cluster, contourRadius)
            if not rawOutline or #rawOutline < 6 then
                local rUnits = math.max(self.MIN_AREA_RADIUS_YARDS * scaleToUnit, maxR + contourRadius)
                rawOutline = BuildCirclePolygon(cx, cy, rUnits, 24)
            end
        end

        local outline = {}
        for _, v in ipairs(rawOutline) do
            if useWorld then
                local pmx, pmy = DeriveMapPctFromWorld(v.x, v.y, targetUiMapID, anchors)
                outline[#outline + 1] = {
                    x = v.x,
                    y = v.y,
                    mapX = pmx,
                    mapY = pmy,
                    uiMapID = targetUiMapID,
                    instanceID = targetInstID,
                }
            else
                outline[#outline + 1] = {
                    x = v.x,
                    y = v.y,
                    mapX = v.x,
                    mapY = v.y,
                    uiMapID = targetUiMapID,
                    instanceID = targetInstID,
                    coordSpace = "map",
                }
            end
        end

        local cMapX, cMapY = nil, nil
        if useWorld then
            local sumMX, sumMY, cntM = 0, 0, 0
            for _, p in ipairs(cluster) do
                if type(p.mapX) == "number" and type(p.mapY) == "number" then
                    sumMX = sumMX + p.mapX
                    sumMY = sumMY + p.mapY
                    cntM = cntM + 1
                end
            end
            if cntM > 0 then
                cMapX, cMapY = sumMX / cntM, sumMY / cntM
            else
                cMapX, cMapY = DeriveMapPctFromWorld(cx, cy, targetUiMapID, anchors)
            end
        else
            cMapX, cMapY = cx, cy
        end
        local centerPt = useWorld and {
            x = cx,
            y = cy,
            mapX = cMapX,
            mapY = cMapY,
            uiMapID = targetUiMapID,
            instanceID = targetInstID,
        } or {
            x = cx,
            y = cy,
            mapX = cx,
            mapY = cy,
            uiMapID = targetUiMapID,
            instanceID = targetInstID,
            coordSpace = "map",
        }

        local radiusYards = (#cluster == 1) and singleRadYards
            or math.max(self.MIN_AREA_RADIUS_YARDS, (maxR / scaleToUnit) + self.CONTOUR_RADIUS_YARDS)

        local nonPoiCount = 0
        for _, sp in ipairs(cluster) do
            if not sp._isBlizzardPOI then
                nonPoiCount = nonPoiCount + 1
            end
        end
        local displaySpawnCount = (nonPoiCount > 0) and nonPoiCount or #cluster
        local isTrueSingleFocal = (displaySpawnCount == 1)
            and (nonPoiCount == 1)
            and (not fromNativePOI)
            and (not isMultiCountObjective)
            and (not hasMultipleSpawns)
        areas[#areas + 1] = {
            center = centerPt,
            outline = outline,
            spawns = cluster,
            radiusYards = radiusYards,
            spawnCount = displaySpawnCount,
            fromQuestiePins = fromQuestiePins,
            fromNativePOI = fromNativePOI or nil,
            nativePOILocked = fromNativePOI or nil,
            questID = qID,
            questName = areaQuestName,
            questLevel = areaQuestLevel,
            objectiveText = areaObjectiveText,
            uiMapID = targetUiMapID,
            instanceID = targetInstID,
            isPrimary = false,
            isFocalPOI = isTrueSingleFocal or nil,
            isPrereqItemArea = reqStep ~= nil or nil,
            prereqItemID = reqStep and reqStep.itemID or nil,
            prereqItemName = reqStep and reqStep.itemName or nil,
        }
    end

    if #areas == 0 then
        return nil
    end

    local pInst = (playerPos and playerPos.instanceID ~= nil) and playerPos.instanceID or targetInstID
    local usePlayerPos = playerPos
        and (pInst == targetInstID)
        and opts.forceSteerPos ~= true
    local refTarget = usePlayerPos and playerPos or (steerPos or playerPos)
    local primaryIdx = 1
    local bestClosestPt = areas[1].center
    local dists = {}
    local closests = {}
    if refTarget then
        local bestD = math.huge
        for i, a in ipairs(areas) do
            local d, cpt = self:DistanceToArea(refTarget, a)
            dists[i] = d
            closests[i] = cpt
            if d < bestD then
                bestD = d
                primaryIdx = i
                bestClosestPt = cpt or a.center
            end
        end
        if opts.prevPrimaryCenter and primaryIdx >= 1 then
            for i, a in ipairs(areas) do
                if a.center and PlanarDist(a.center, opts.prevPrimaryCenter) <= 25 then
                    if (dists[i] or math.huge) <= (bestD + self.RETARGET_HYSTERESIS) then
                        primaryIdx = i
                        bestClosestPt = closests[i] or a.center
                    end
                    break
                end
            end
        end
    end

    -- Blizzard dynamic POI overrides naive player-distance / stale prevPrimaryCenter for hybrid quests
    local prependedPoiArea = nil
    local primaryNativePOI = (not fromNativePOI and not reqStep and opts.forceSteerPos ~= true) and nativePOIs and nativePOIs[1] or nil
    if primaryNativePOI and isStaleMultiObjPOI(primaryNativePOI) then
        primaryNativePOI = nil
    end
    if primaryNativePOI then
        local bestPoiIdx, bestPoiDist, bestPoiClosest = nil, math.huge, nil
        for i, a in ipairs(areas) do
            local d, cpt
            if (a.spawnCount or 1) <= 2 then
                d = math.huge
                cpt = a.center
                if type(a.spawns) == "table" and #a.spawns > 0 then
                    for _, sp in ipairs(a.spawns) do
                        local sd = PlanarDist(primaryNativePOI, sp)
                        if sd < d then
                            d = sd
                        end
                    end
                else
                    d = PlanarDist(primaryNativePOI, a.center)
                end
            else
                d, cpt = self:DistanceToArea(primaryNativePOI, a)
            end
            if d < bestPoiDist then
                bestPoiDist = d
                bestPoiIdx = i
                bestPoiClosest = cpt
            end
        end
        local bestArea = bestPoiIdx and areas[bestPoiIdx] or nil
        local isNewZone = (targetUiMapID or 0) >= 2000
        local agreeRadius
        if bestArea and (bestArea.spawnCount or 1) <= 2 then
            agreeRadius = isNewZone and 40 or 60
        else
            agreeRadius = 140
        end
        if bestPoiIdx and bestPoiDist <= agreeRadius then
            primaryIdx = bestPoiIdx
            bestClosestPt = closests[bestPoiIdx] or bestPoiClosest or areas[bestPoiIdx].center
            areas[bestPoiIdx].nativePOILocked = true
            areas[bestPoiIdx].nativePOITarget = primaryNativePOI
            areas[bestPoiIdx].fromBlizzardPOI = true
            areas[bestPoiIdx].combinedSources = (areas[bestPoiIdx].fromQuestiePins == true or (areas[bestPoiIdx].spawnCount or 0) > 1) or nil
        elseif bestPoiDist > agreeRadius then
            local poiCoord = primaryNativePOI
            if useWorld and net and type(net.ToWorldPos) == "function" then
                local wp = net:ToWorldPos(primaryNativePOI)
                if wp and type(wp.x) == "number" and type(wp.y) == "number" then
                    poiCoord = {
                        x = wp.x,
                        y = wp.y,
                        mapX = primaryNativePOI.mapX or primaryNativePOI.x,
                        mapY = primaryNativePOI.mapY or primaryNativePOI.y,
                        uiMapID = primaryNativePOI.uiMapID or targetUiMapID,
                        instanceID = (wp.instanceID ~= nil) and wp.instanceID or targetInstID,
                    }
                end
            end
            local poiRawOutline = BuildCirclePolygon(poiCoord.x, poiCoord.y, self.NATIVE_POI_SINGLE_RADIUS_YARDS * scaleToUnit, 24)
            local poiOutline = {}
            for _, v in ipairs(poiRawOutline) do
                if useWorld then
                    local pmx, pmy = DeriveMapPctFromWorld(v.x, v.y, targetUiMapID, anchors)
                    poiOutline[#poiOutline + 1] = {
                        x = v.x, y = v.y, mapX = pmx, mapY = pmy,
                        uiMapID = targetUiMapID, instanceID = targetInstID,
                    }
                else
                    poiOutline[#poiOutline + 1] = {
                        x = v.x, y = v.y, mapX = v.x, mapY = v.y,
                        uiMapID = targetUiMapID, instanceID = targetInstID, coordSpace = "map",
                    }
                end
            end
            prependedPoiArea = {
                center = poiCoord,
                outline = poiOutline,
                spawns = { poiCoord },
                radiusYards = self.NATIVE_POI_SINGLE_RADIUS_YARDS,
                spawnCount = 1,
                fromNativePOI = true,
                nativePOILocked = true,
                nativePOITarget = primaryNativePOI,
                questID = qID,
                questName = areaQuestName,
                questLevel = areaQuestLevel,
                objectiveText = areaObjectiveText,
                uiMapID = targetUiMapID,
                instanceID = targetInstID,
                isPrimary = true,
                isFocalPOI = (not isMultiCountObjective and isInteract and #nativePOIs == 1 and #deduped <= 1) or nil,
                steerTarget = poiCoord,
            }
        end
    end

    local ordered
    local rest = {}
    local rankTarget = usePlayerPos and playerPos or (playerPos or steerPos)
    if prependedPoiArea then
        ordered = { prependedPoiArea }
        for _, a in ipairs(areas) do
            a.isPrimary = false
            a.steerTarget = nil
            a._distPlayer = rankTarget and (self:DistanceToArea(rankTarget, a)) or 0
            rest[#rest + 1] = a
        end
    else
        ordered = { areas[primaryIdx] }
        ordered[1].isPrimary = true
        ordered[1].steerTarget = SelectInteriorSteerTarget(ordered[1])
        for i, a in ipairs(areas) do
            if i ~= primaryIdx then
                a.isPrimary = false
                a.steerTarget = nil
                a._distPlayer = rankTarget and (self:DistanceToArea(rankTarget, a)) or 0
                rest[#rest + 1] = a
            end
        end
    end
    table.sort(rest, CompareByDistPlayer)
    for _, a in ipairs(rest) do
        if #ordered >= self.MAX_OBJECTIVE_AREAS then break end
        a._distPlayer = nil
        ordered[#ordered + 1] = a
    end

    return ordered
end

function Guidance:MinDistanceToQuestSpawns(pos, questID, nodes, graph, uiMapID, snapshot)
    if not pos or type(questID) ~= "number" or questID <= 0 then
        return math.huge
    end
    local pts = self:GetQuestSpawnPoints(questID, nodes, graph, uiMapID or pos.uiMapID, snapshot)
    local best = math.huge
    for _, pt in ipairs(pts or {}) do
        local d = PlanarDist(pos, pt)
        if d < best then
            best = d
        end
    end
    return best
end

function Guidance:FindNearestLiveSpawn(pos, node, graph, snapshot)
    if not pos or not pos.uiMapID or not node or node.kind ~= "objective"
        or type(node.questID) ~= "number" or node.questID <= 0
    then
        return nil
    end
    local pts = self:GetQuestSpawnPoints(node.questID, { node }, graph, pos.uiMapID, snapshot)
    local bestPt, bestDist = nil, math.huge
    for _, pt in ipairs(pts or {}) do
        local d = PlanarDist(pos, pt)
        if d < bestDist then
            bestDist = d
            bestPt = pt
        end
    end
    if not bestPt or bestDist == math.huge then
        return nil
    end
    local mx = bestPt.mapX or bestPt.x
    local my = bestPt.mapY or bestPt.y
    if type(mx) ~= "number" or type(my) ~= "number" then
        return nil
    end
    local m = bestPt.uiMapID or pos.uiMapID
    local isMap = (bestPt.coordSpace == "map") or (math.abs(mx) <= 100 and math.abs(my) <= 100)
    local loc = {
        uiMapID = m,
        instanceID = bestPt.instanceID or InferInstanceID(m),
        x = mx,
        y = my,
        mapX = isMap and mx or bestPt.mapX,
        mapY = isMap and my or bestPt.mapY,
        coordSpace = bestPt.coordSpace or (isMap and "map" or "world"),
        npcID = bestPt.npcID,
        objectID = bestPt.objectID,
    }
    return loc, bestDist
end

function Guidance:FindActiveQuestAtPosition(pos, plan, snapshot, excludeQuestID)
    if not pos or not pos.uiMapID or not plan or not plan.graph or not snapshot or type(snapshot.activeQuests) ~= "table" then
        return nil
    end
    local graph = plan.graph
    local sq, sn, saq
    if CR.Config and CR.Config.GetSkippedLookup then
        sq, sn, saq = CR.Config:GetSkippedLookup(snapshot.activeQuests)
    end
    local nodeByQuest = {}
    for i, n in ipairs(plan.orderedNodes or {}) do
        if n and n.kind == "objective" and type(n.questID) == "number" and not nodeByQuest[n.questID]
            and not (sn and n.id and sn[n.id])
        then
            nodeByQuest[n.questID] = { node = n, idx = i }
        end
    end

    local pinnedID = (CR.Config and CR.Config.GetEffectivePinnedQuestID and CR.Config:GetEffectivePinnedQuestID(snapshot))
        or (CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID)
    local targetSet = {}
    if type(plan.targetSet) == "table" then
        for tq, v in pairs(plan.targetSet) do
            if v then targetSet[tq] = true end
        end
    end
    if CR.Config and type(CR.Config.GetTargetQuests) == "function" then
        for _, tq in ipairs(CR.Config:GetTargetQuests() or {}) do
            targetSet[tq] = true
        end
    end
    if pinnedID then
        targetSet[pinnedID] = true
    end
    local nodeStates = plan.collapsed and plan.collapsed.nodeStates
    local lc = CR.Graph and CR.Graph.LiveCollapse

    local radius = self.ENTERED_AREA_RADIUS or 115
    local bestQID, bestNode, bestIdx, bestDist = nil, nil, math.huge, math.huge

    for qID, qState in pairs(snapshot.activeQuests) do
        if type(qID) == "number" and qID > 0 and qID ~= excludeQuestID
            and qState and qState.isComplete ~= true
            and not (sq and sq[qID])
            and not (saq and saq[qID])
        then
            local qRec = graph.quests and graph.quests[qID]
            local skipDungeon = (plan.mode == "auto" and plan.preset == "leveling" and qRec and qRec.isDungeon == true)
            local isExplicitTarget = targetSet[qID] == true
            local skipSoloElite = (not isExplicitTarget) and lc and type(lc.ShouldAutoSkipSoloElite) == "function"
                and (lc:ShouldAutoSkipSoloElite(qID, qRec, qState, snapshot) == true)
            if not skipDungeon and not skipSoloElite then
                local entry = nodeByQuest[qID]
                local candNode = entry and entry.node or nil
                local candIdx = entry and entry.idx or math.huge
                if not candNode and type(graph.nodes) == "table" then
                    local liveObjs = type(qState.objectives) == "table" and qState.objectives or nil
                    local maxScanIdx = liveObjs and math.max(#liveObjs, 8) or 8
                    for idx = 1, maxScanIdx do
                        local nid = "obj:" .. tostring(qID) .. ":" .. tostring(idx)
                        local gNode = graph.nodes[nid]
                        if gNode and gNode.kind == "objective" and not (sn and sn[nid]) then
                            local obDone = liveObjs and liveObjs[idx] and (liveObjs[idx].finished == true
                                or (type(liveObjs[idx].numRequired) == "number" and liveObjs[idx].numRequired > 0
                                    and (liveObjs[idx].numFulfilled or 0) >= liveObjs[idx].numRequired))
                            if not obDone then
                                candNode = gNode
                                break
                            end
                        end
                    end
                end
                if candNode and nodeStates and candNode.id then
                    local st = nodeStates[candNode.id]
                    if st and ((st.reason == "elite_solo_skipped" and not isExplicitTarget) or (st.status == "skipped" and st.reason ~= "elite_solo_skipped")) then
                        candNode = nil
                    end
                end
                if candNode then
                    local skipOffZone = false
                    if qRec and type(qRec.zoneMapID) == "number" and qRec.zoneMapID > 0 and qRec.zoneMapID ~= pos.uiMapID
                        and type(candNode.locations) == "table" and #candNode.locations > 0
                    then
                        skipOffZone = true
                        for _, loc in ipairs(candNode.locations) do
                            if not loc.uiMapID or loc.uiMapID == pos.uiMapID then
                                skipOffZone = false
                                break
                            end
                        end
                    end
                    local d = skipOffZone and math.huge or self:MinDistanceToQuestSpawns(pos, qID, { candNode }, graph, pos.uiMapID, snapshot)
                    if d <= radius then
                        local better = (d < bestDist - 1e-6)
                            or (math.abs(d - bestDist) <= 1e-6 and (candIdx < bestIdx or (candIdx == bestIdx and qID < (bestQID or math.huge))))
                        if better then
                            bestQID = qID
                            bestNode = candNode
                            bestIdx = candIdx
                            bestDist = d
                        end
                    end
                end
            end
        end
    end

    if not bestQID or not bestNode then
        return nil
    end
    return {
        questID = bestQID,
        node = bestNode,
        planIndex = (bestIdx < math.huge) and bestIdx or nil,
        dist = bestDist,
    }
end
