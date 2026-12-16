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
Guidance.AREA_CLUSTER_LINK_YARDS = 175
Guidance.HULL_PADDING_YARDS = 45
Guidance.SINGLE_POINT_RADIUS_YARDS = 95
Guidance.MIN_AREA_RADIUS_YARDS = 70
Guidance.MAX_OBJECTIVE_AREAS = 4

local MAP_PCT_TO_YARDS = 40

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
    if area.center then
        local cDist = PlanarDist(pos, area.center)
        local rThresh = math.max(area.radiusYards or self.AREA_SPAWN_RADIUS, self.AREA_SPAWN_RADIUS)
        if cDist <= rThresh then
            return true
        end
    end
    if type(area.outline) ~= "table" or #area.outline < 3 then
        return false
    end

    local net = CR.Navigation.TravelNetwork
    local wp = ResolvePos2DForArea(pos, net)
    if not wp then return false end

    local verts = {}
    for i, v in ipairs(area.outline) do
        local wv = ResolvePos2DForArea(v, net)
        if not wv then return false end
        verts[i] = wv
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

function Guidance:Evaluate(activeNode, playerPos, graph, objectiveAreas)
    if not activeNode or activeNode.kind ~= "objective" or not playerPos then
        self._lastTargetKey = nil
        return { mode = "normal", suppress = false }
    end

    local qID = activeNode.questID
    local rec = graph and graph.quests and qID and graph.quests[qID] or nil
    local qName = (rec and rec.name) or ("Quest " .. tostring(qID or ""))

    if objectiveAreas == nil and qID and CR.Navigation.MapLines and type(CR.Navigation.MapLines.objectiveAreas) == "table" then
        local liveAreas = CR.Navigation.MapLines.objectiveAreas
        if liveAreas[1] and liveAreas[1].questID == qID then
            objectiveAreas = liveAreas
        end
    end

    local isInteract = (activeNode.objectiveKind == "interact" or activeNode.objectiveKind == "object")
    if type(objectiveAreas) == "table" and #objectiveAreas > 0 then
        for _, area in ipairs(objectiveAreas) do
            if self:IsPointInArea(playerPos, area) then
                return {
                    mode = "in_area",
                    suppress = true,
                    target = area.center or (activeNode.locations and activeNode.locations[1]),
                    questName = qName,
                    label = "In quest area: " .. qName,
                }
            end
        end
    end

    local locs = activeNode.locations or {}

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

    if isInteract and chosenLoc then
        if chosenDist <= self.OBJECT_ARRIVAL_RADIUS then
            return {
                mode = "in_area",
                suppress = true,
                target = chosenLoc,
                questName = qName,
                label = "Interact here: " .. qName,
            }
        elseif chosenDist <= self.OBJECT_NEARBY_RADIUS or #locs > 1 then
            return {
                mode = "direct_object",
                suppress = false,
                target = chosenLoc,
                questName = qName,
                label = "Pick up / Interact: " .. qName,
            }
        end
    end

    local areaRadius = (#locs == 1) and self.FALLBACK_AREA_RADIUS or self.AREA_SPAWN_RADIUS
    if chosenDist <= areaRadius then
        return {
            mode = "in_area",
            suppress = true,
            target = chosenLoc,
            questName = qName,
            label = "In quest area: " .. qName,
        }
    end

    return {
        mode = "move_to_area",
        suppress = false,
        target = chosenLoc,
        questName = qName,
        label = "Next Area: " .. qName,
    }
end

Guidance._entitySpawnCache = {}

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
            self._entitySpawnCache[cacheKey] = rawSpawns or false
        elseif rawSpawns == false then
            rawSpawns = nil
        end
    end

    if type(rawSpawns) ~= "table" then return {} end
    local out = {}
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
                            instanceID = 1,
                            x = pt[1],
                            y = pt[2],
                            mapX = pt[1],
                            mapY = pt[2],
                            coordSpace = "map",
                        }
                    end
                end
            end
        end
    end
    return out
end

local function Cross2D(o, a, b)
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
end

local function ComputeConvexHull(pts)
    if #pts <= 2 then return pts end
    local sorted = {}
    for i = 1, #pts do sorted[i] = pts[i] end
    table.sort(sorted, function(a, b)
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)

    local lower = {}
    for _, p in ipairs(sorted) do
        while #lower >= 2 and Cross2D(lower[#lower - 1], lower[#lower], p) <= 0 do
            lower[#lower] = nil
        end
        lower[#lower + 1] = p
    end

    local upper = {}
    for i = #sorted, 1, -1 do
        local p = sorted[i]
        while #upper >= 2 and Cross2D(upper[#upper - 1], upper[#upper], p) <= 0 do
            upper[#upper] = nil
        end
        upper[#upper + 1] = p
    end

    lower[#lower] = nil
    upper[#upper] = nil
    local hull = {}
    for _, p in ipairs(lower) do hull[#hull + 1] = p end
    for _, p in ipairs(upper) do hull[#hull + 1] = p end
    return hull
end

local function ExpandHullOutward(hull, padding)
    local n = #hull
    if n < 3 or padding <= 0 then return hull end
    local out = {}
    for i = 1, n do
        local prev = hull[((i - 2) % n) + 1]
        local curr = hull[i]
        local nextPt = hull[(i % n) + 1]

        -- Outward unit normals for CCW polygon edges: (dy, -dx) / len
        local dx1, dy1 = curr.x - prev.x, curr.y - prev.y
        local l1 = math.sqrt(dx1 * dx1 + dy1 * dy1)
        local nx1, ny1 = l1 > 1e-6 and (dy1 / l1) or 0, l1 > 1e-6 and (-dx1 / l1) or 0

        local dx2, dy2 = nextPt.x - curr.x, nextPt.y - curr.y
        local l2 = math.sqrt(dx2 * dx2 + dy2 * dy2)
        local nx2, ny2 = l2 > 1e-6 and (dy2 / l2) or 0, l2 > 1e-6 and (-dx2 / l2) or 0

        local mx, my = nx1 + nx2, ny1 + ny2
        local ml = math.sqrt(mx * mx + my * my)
        if ml > 1e-6 then
            mx, my = mx / ml, my / ml
            local dot = math.max(0.45, nx1 * mx + ny1 * my)
            local offset = math.min(padding * 1.6, padding / dot)
            out[#out + 1] = { x = curr.x + mx * offset, y = curr.y + my * offset }
        else
            out[#out + 1] = { x = curr.x + nx1 * padding, y = curr.y + ny1 * padding }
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

local function BuildCapsulePolygon(ax, ay, bx, by, radius, arcSteps)
    arcSteps = arcSteps or 8
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-6 then
        return BuildCirclePolygon(ax, ay, radius, 24)
    end
    local baseAngle = math.atan2(dy, dx)
    local out = {}
    for i = 0, arcSteps do
        local a = baseAngle + math.pi * 0.5 + (math.pi * i / arcSteps)
        out[#out + 1] = { x = ax + math.cos(a) * radius, y = ay + math.sin(a) * radius }
    end
    for i = 0, arcSteps do
        local a = baseAngle - math.pi * 0.5 + (math.pi * i / arcSteps)
        out[#out + 1] = { x = bx + math.cos(a) * radius, y = by + math.sin(a) * radius }
    end
    return out
end

local function DeriveMapPctFromWorld(wx, wy, targetUiMapID, anchors)
    local anchor = anchors and targetUiMapID and anchors[targetUiMapID]
    if anchor and anchor.x and anchor.y and anchor.mapX and anchor.mapY then
        return anchor.mapX + (anchor.y - wy) / MAP_PCT_TO_YARDS, anchor.mapY + (anchor.x - wx) / MAP_PCT_TO_YARDS
    end
    return nil, nil
end

function Guidance:BuildObjectiveAreas(activeNode, plan, playerPos, snapshot, opts)
    if not activeNode or activeNode.kind ~= "objective" then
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
                    addLoc(loc, ob.kind)
                end
            end
        end
    end

    if #collected == 0 then
        return nil
    end

    local steerPos = opts.steerPos
    local targetUiMapID = (steerPos and steerPos.uiMapID) or (collected[1] and collected[1].loc.uiMapID)
        or (playerPos and playerPos.uiMapID)
    local targetInstID = (steerPos and steerPos.instanceID) or (playerPos and playerPos.instanceID) or 1

    -- Query live QuestieDB spawns for every entity ID tied to unfinished quest objectives
    local seenEntities = {}
    local rawPoints = {}
    for _, item in ipairs(collected) do
        local loc = item.loc
        if not targetUiMapID or not loc.uiMapID or loc.uiMapID == targetUiMapID then
            rawPoints[#rawPoints + 1] = loc
        end
        local prefKind = (item.kind == "interact" or item.kind == "object") and "object" or "npc"
        if loc.objID and not seenEntities["obj:" .. tostring(loc.objID)] then
            seenEntities["obj:" .. tostring(loc.objID)] = true
            for _, sp in ipairs(self:QueryLiveEntitySpawns(loc.objID, "object", targetUiMapID)) do
                rawPoints[#rawPoints + 1] = sp
            end
        end
        if loc.npcID and not seenEntities[prefKind .. ":" .. tostring(loc.npcID)] then
            seenEntities[prefKind .. ":" .. tostring(loc.npcID)] = true
            for _, sp in ipairs(self:QueryLiveEntitySpawns(loc.npcID, prefKind, targetUiMapID)) do
                rawPoints[#rawPoints + 1] = sp
            end
        end
    end

    local net = CR.Navigation.TravelNetwork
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
            if wp and type(wp.x) == "number" and type(wp.y) == "number"
                and (math.abs(wp.x) > 100 or math.abs(wp.y) > 100)
                and (wp.instanceID or 1) == (targetInstID or wp.instanceID or 1)
            then
                normalized[#normalized + 1] = {
                    x = wp.x,
                    y = wp.y,
                    mapX = wp.mapX or pt.mapX,
                    mapY = wp.mapY or pt.mapY,
                    uiMapID = pt.uiMapID or targetUiMapID,
                    instanceID = wp.instanceID or targetInstID,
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
                    instanceID = pt.instanceID or targetInstID,
                }
            end
        end
    end

    if #normalized == 0 then
        return nil
    end

    -- Deduplicate near-identical spawns so dense mob packs don't inflate hull cost
    local dedupSq = (8 * scaleToUnit) ^ 2
    local deduped = {}
    for _, p in ipairs(normalized) do
        local dup = false
        for _, q in ipairs(deduped) do
            local dx, dy = p.x - q.x, p.y - q.y
            if (dx * dx + dy * dy) <= dedupSq then
                dup = true
                break
            end
        end
        if not dup then
            deduped[#deduped + 1] = p
        end
    end

    local isInteract = (activeNode.objectiveKind == "interact" or activeNode.objectiveKind == "object")
    if isInteract and #deduped <= 1 then
        return nil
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

        local rawOutline
        if #cluster >= 3 and maxR >= (25 * scaleToUnit) then
            local hull = ComputeConvexHull(cluster)
            if #hull >= 3 then
                rawOutline = ExpandHullOutward(hull, self.HULL_PADDING_YARDS * scaleToUnit)
                if #rawOutline < 10 then
                    rawOutline = SmoothClosedPolygon(rawOutline, 1)
                end
            end
        elseif #cluster == 2 then
            local d12 = math.sqrt((cluster[1].x - cluster[2].x) ^ 2 + (cluster[1].y - cluster[2].y) ^ 2)
            if d12 >= (30 * scaleToUnit) then
                rawOutline = BuildCapsulePolygon(cluster[1].x, cluster[1].y, cluster[2].x, cluster[2].y, 65 * scaleToUnit, 8)
            end
        end
        if not rawOutline or #rawOutline < 3 then
            local rUnits = (#cluster == 1 and self.SINGLE_POINT_RADIUS_YARDS * scaleToUnit)
                or math.max(self.MIN_AREA_RADIUS_YARDS * scaleToUnit, math.min(130 * scaleToUnit, maxR + 55 * scaleToUnit))
            rawOutline = BuildCirclePolygon(cx, cy, rUnits, 24)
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
            cMapX, cMapY = DeriveMapPctFromWorld(cx, cy, targetUiMapID, anchors)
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

        local radiusYards = (#cluster == 1) and self.SINGLE_POINT_RADIUS_YARDS
            or math.max(self.MIN_AREA_RADIUS_YARDS, (maxR / scaleToUnit) + self.HULL_PADDING_YARDS)

        areas[#areas + 1] = {
            center = centerPt,
            outline = outline,
            radiusYards = radiusYards,
            spawnCount = #cluster,
            questID = qID,
            uiMapID = targetUiMapID,
            instanceID = targetInstID,
            isPrimary = false,
        }
    end

    if #areas == 0 then
        return nil
    end

    local refTarget = steerPos or playerPos
    local primaryIdx = 1
    if refTarget then
        local bestD = math.huge
        for i, a in ipairs(areas) do
            local d = PlanarDist(refTarget, a.center)
            if d < bestD then
                bestD = d
                primaryIdx = i
            end
        end
    end

    local ordered = { areas[primaryIdx] }
    ordered[1].isPrimary = true
    local rest = {}
    for i, a in ipairs(areas) do
        if i ~= primaryIdx then
            a._distPlayer = playerPos and PlanarDist(playerPos, a.center) or 0
            rest[#rest + 1] = a
        end
    end
    table.sort(rest, function(a, b) return (a._distPlayer or 0) < (b._distPlayer or 0) end)
    for _, a in ipairs(rest) do
        if #ordered >= self.MAX_OBJECTIVE_AREAS then break end
        a._distPlayer = nil
        ordered[#ordered + 1] = a
    end

    return ordered
end
