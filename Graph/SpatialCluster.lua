-- Groups co-located ActionNodes into SpatialClusters (Hub, Area, and Dungeon).
local _, CR = ...
CR = CR or _G.ChronoRoute

local SpatialCluster = {}
CR.Graph.SpatialCluster = SpatialCluster

SpatialCluster.HUB_RADIUS_YARDS = 80
SpatialCluster.AREA_RADIUS_YARDS = 150
SpatialCluster.CORRIDOR_RADIUS_YARDS = 950
SpatialCluster.MAX_CORRIDOR_NEIGHBORS = 6
SpatialCluster.HUB_LOOP_RADIUS_YARDS = 750

local MAP_PCT_TO_YARDS = 40

local function ResolveInstanceID(loc, quest)
    local uiMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID)
    if loc and loc.coordSpace == "map" and uiMapID then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        if net and net.GetInstanceForMap then
            local inferred = net:GetInstanceForMap(uiMapID)
            if inferred ~= nil then return inferred end
        end
    end
    return (loc and loc.instanceID) or (quest and quest.instanceID) or 1
end

local function MapCoordX(p)
    return (p.coordSpace == "map") and (p.x or p.mapX or 0) or (p.mapX or p.x or 0)
end

local function MapCoordY(p)
    return (p.coordSpace == "map") and (p.y or p.mapY or 0) or (p.mapY or p.y or 0)
end

local function PlanarDistYards(a, b)
    if not a or not b then return math.huge end
    if ((a.x or 0) == 0 and (a.y or 0) == 0) or ((b.x or 0) == 0 and (b.y or 0) == 0) then
        return math.huge
    end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        if a.coordSpace == "map" or b.coordSpace == "map" then
            local dx = (MapCoordX(a) - MapCoordX(b)) * MAP_PCT_TO_YARDS
            local dy = (MapCoordY(a) - MapCoordY(b)) * MAP_PCT_TO_YARDS
            return math.sqrt(dx * dx + dy * dy)
        elseif (a.instanceID or 1) == (b.instanceID or 1) then
            local dx = (a.x or 0) - (b.x or 0)
            local dy = (a.y or 0) - (b.y or 0)
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.ToWorldPos then
        local wa = net:ToWorldPos(a)
        local wb = net:ToWorldPos(b)
        local waOk = wa and (wa._isWorld == true or math.abs(wa.x or 0) > 100 or math.abs(wa.y or 0) > 100)
        local wbOk = wb and (wb._isWorld == true or math.abs(wb.x or 0) > 100 or math.abs(wb.y or 0) > 100)
        if waOk and wbOk and wa.instanceID == wb.instanceID then
            local dx = (wa.x or 0) - (wb.x or 0)
            local dy = (wa.y or 0) - (wb.y or 0)
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    return math.huge
end

local function PrimaryLocation(node, playerPos)
    local locs = node and node.locations
    if type(locs) ~= "table" or #locs == 0 then
        return nil
    end
    if playerPos then
        local best, bestDist = locs[1], math.huge
        for _, loc in ipairs(locs) do
            if (loc.x or 0) ~= 0 or (loc.y or 0) ~= 0 then
                local d = PlanarDistYards(loc, playerPos)
                if d < bestDist then
                    best, bestDist = loc, d
                end
            end
        end
        return best
    end
    return locs[1]
end

local function ClusterKindForNode(node, quest)
    if quest and quest.isDungeon then
        return "dungeon"
    elseif node.kind == "objective" then
        return "area"
    end
    return "hub"
end

function SpatialCluster:Build(collapsed, includeAllEligible)
    local clusters = {}
    local nodeToCluster = {}
    local pos = collapsed.snapshot and collapsed.snapshot.position

    local candidateNodes = {}
    if includeAllEligible then
        for _, state in pairs(collapsed.nodeStates) do
            if state.status ~= "done" and state.status ~= "skipped" then
                candidateNodes[#candidateNodes + 1] = state.node
            end
        end
    else
        for _, node in ipairs(collapsed.readyNodes) do
            local st = collapsed.nodeStates[node.id]
            if st and not st.suppressed then
                candidateNodes[#candidateNodes + 1] = node
            end
        end
    end

    table.sort(candidateNodes, function(a, b) return a.id < b.id end)

    local dungeonBuckets = {}
    local clustersByBucket = {}

    for _, node in ipairs(candidateNodes) do
        local quest = collapsed.graph.quests[node.questID]
        local cKind = ClusterKindForNode(node, quest)
        local loc = PrimaryLocation(node, pos)
        if not includeAllEligible and node.kind == "pickup" and not loc and not (quest and quest.starterItemID) then
            -- Skip unlocatable auto pickups so we never route the player with zero coordinates
            loc = nil
        else
        local resolvedInst = ResolveInstanceID(loc, quest)

        local assigned
        if cKind == "dungeon" then
            local key = "dungeon:" .. tostring((quest and (quest.instanceID or quest.zoneMapID)) or node.questID)
            assigned = dungeonBuckets[key]
            if not assigned then
                local wInit = nil
                local netC = CR.Navigation and CR.Navigation.TravelNetwork
                if loc and netC and netC.ToWorldPos then
                    local w = netC:ToWorldPos(loc)
                    if w and type(w.x) == "number" and type(w.y) == "number"
                        and (w._isWorld == true or math.abs(w.x) > 100 or math.abs(w.y) > 100)
                    then
                        wInit = w
                    end
                end
                assigned = {
                    id = key,
                    kind = "dungeon",
                    zoneMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID),
                    uiMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID),
                    instanceID = resolvedInst,
                    x = (loc and loc.x) or 0,
                    y = (loc and loc.y) or 0,
                    wx = wInit and wInit.x or nil,
                    wy = wInit and wInit.y or nil,
                    _wCount = wInit and 1 or 0,
                    coordSpace = loc and loc.coordSpace or nil,
                    nodes = {},
                    quests = {},
                    estimatedWorkSeconds = 0,
                }
                assigned.centroid = assigned
                dungeonBuckets[key] = assigned
                clusters[#clusters + 1] = assigned
            end
        else
            local radius = (cKind == "hub") and self.HUB_RADIUS_YARDS or self.AREA_RADIUS_YARDS
            local nodeMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID)
            local bucketKey = cKind .. ":" .. tostring(resolvedInst)
            local bucket = clustersByBucket[bucketKey]
            if loc and bucket then
                for _, existing in ipairs(bucket) do
                    if PlanarDistYards(existing, loc) <= radius then
                        assigned = existing
                        break
                    end
                end
            end
            if not assigned then
                local wInit = nil
                local netC = CR.Navigation and CR.Navigation.TravelNetwork
                if loc and netC and netC.ToWorldPos then
                    local w = netC:ToWorldPos(loc)
                    if w and type(w.x) == "number" and type(w.y) == "number"
                        and (w._isWorld == true or math.abs(w.x) > 100 or math.abs(w.y) > 100)
                    then
                        wInit = w
                    end
                end
                assigned = {
                    id = cKind .. ":" .. (#clusters + 1),
                    kind = cKind,
                    uiMapID = nodeMapID,
                    instanceID = resolvedInst,
                    x = (loc and loc.x) or 0,
                    y = (loc and loc.y) or 0,
                    wx = wInit and wInit.x or nil,
                    wy = wInit and wInit.y or nil,
                    _wCount = wInit and 1 or 0,
                    coordSpace = loc and loc.coordSpace or nil,
                    nodes = {},
                    quests = {},
                    estimatedWorkSeconds = 0,
                }
                assigned.centroid = assigned
                clusters[#clusters + 1] = assigned
                if not bucket then
                    bucket = {}
                    clustersByBucket[bucketKey] = bucket
                end
                bucket[#bucket + 1] = assigned
            else
                -- Incremental centroid update in map space (same map/space) and world space (same instance)
                local n = #assigned.nodes
                if loc and (loc.x ~= 0 or loc.y ~= 0)
                    and assigned.uiMapID == nodeMapID
                    and assigned.coordSpace == loc.coordSpace
                then
                    assigned.x = (assigned.x * n + loc.x) / (n + 1)
                    assigned.y = (assigned.y * n + loc.y) / (n + 1)
                end
                local netC = CR.Navigation and CR.Navigation.TravelNetwork
                if loc and netC and netC.ToWorldPos then
                    local w = netC:ToWorldPos(loc)
                    if w and type(w.x) == "number" and type(w.y) == "number"
                        and (w._isWorld == true or math.abs(w.x) > 100 or math.abs(w.y) > 100)
                        and (w.instanceID or resolvedInst) == (assigned.instanceID or resolvedInst)
                    then
                        local wc = assigned._wCount or 0
                        if assigned.wx and assigned.wy and wc > 0 then
                            assigned.wx = (assigned.wx * wc + w.x) / (wc + 1)
                            assigned.wy = (assigned.wy * wc + w.y) / (wc + 1)
                            assigned._wCount = wc + 1
                        else
                            assigned.wx = w.x
                            assigned.wy = w.y
                            assigned._wCount = 1
                        end
                    end
                end
            end
        end

        assigned.nodes[#assigned.nodes + 1] = node
        assigned.quests[node.questID] = quest
        assigned.progressApplied = true
        local st = collapsed and collapsed.nodeStates and node.id and collapsed.nodeStates[node.id]
        local nodeWork = (st and type(st.remainingWorkSeconds) == "number") and st.remainingWorkSeconds
            or (node.estimatedWorkSeconds or (cKind == "area" and 45 or 6))
        -- Overlapping objectives in the same camp amortize kill/loot time (max instead of naive sum for area camps)
        if cKind == "area" then
            assigned.estimatedWorkSeconds = math.max(assigned.estimatedWorkSeconds, nodeWork)
        else
            assigned.estimatedWorkSeconds = assigned.estimatedWorkSeconds + nodeWork
        end
        nodeToCluster[node.id] = assigned
        end
    end

    self:BuildClusterGraph(clusters, collapsed)
    return clusters, nodeToCluster
end

function SpatialCluster:BuildClusterGraph(clusters, collapsed)
    for _, c in ipairs(clusters) do
        c.neighbors = {}
        c.localLoopCount = 0
    end

    local nClusters = #clusters
    for i = 1, nClusters do
        local ci = clusters[i]
        if ci.kind ~= "dungeon" then
            for j = i + 1, nClusters do
                local cj = clusters[j]
                if cj.kind ~= "dungeon" and (ci.instanceID or 1) == (cj.instanceID or 1) then
                    local d = PlanarDistYards(ci, cj)
                    if d <= self.CORRIDOR_RADIUS_YARDS then
                        ci.neighbors[#ci.neighbors + 1] = { cluster = cj, distYards = d }
                        cj.neighbors[#cj.neighbors + 1] = { cluster = ci, distYards = d }
                    end
                end
            end
        end
    end

    for _, c in ipairs(clusters) do
        if #c.neighbors > 1 then
            table.sort(c.neighbors, function(a, b)
                if math.abs(a.distYards - b.distYards) > 1e-6 then
                    return a.distYards < b.distYards
                end
                return tostring(a.cluster.id) < tostring(b.cluster.id)
            end)
        end
        while #c.neighbors > self.MAX_CORRIDOR_NEIGHBORS do
            c.neighbors[#c.neighbors] = nil
        end

        if c.kind == "hub" and collapsed and collapsed.graph then
            local graph = collapsed.graph
            local turninMaxDist = self.HUB_RADIUS_YARDS * 1.5
            for _, node in ipairs(c.nodes or {}) do
                if node.kind == "pickup" and node.questID then
                    local q = graph.quests and graph.quests[node.questID]
                    local turninNode = graph.nodes and graph.nodes["turnin:" .. tostring(node.questID)]
                    if q and turninNode then
                        local turninNear = false
                        for _, tLoc in ipairs(turninNode.locations or {}) do
                            if PlanarDistYards(c, tLoc) <= turninMaxDist then
                                turninNear = true
                                break
                            end
                        end
                        if turninNear then
                            local allObjsNear = true
                            for _, obj in ipairs(q.objectives or {}) do
                                local locs = obj.locations or {}
                                if #locs > 0 then
                                    local objNear = false
                                    for _, oLoc in ipairs(locs) do
                                        if PlanarDistYards(c, oLoc) <= self.HUB_LOOP_RADIUS_YARDS then
                                            objNear = true
                                            break
                                        end
                                    end
                                    if not objNear then
                                        allObjsNear = false
                                        break
                                    end
                                end
                            end
                            if allObjsNear then
                                c.localLoopCount = c.localLoopCount + 1
                            end
                        end
                    end
                end
            end
        end
    end
end
