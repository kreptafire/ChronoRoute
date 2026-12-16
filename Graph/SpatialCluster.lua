-- Groups co-located ActionNodes into SpatialClusters (Hub, Area, and Dungeon).
local _, CR = ...
CR = CR or _G.ChronoRoute

local SpatialCluster = {}
CR.Graph.SpatialCluster = SpatialCluster

SpatialCluster.HUB_RADIUS_YARDS = 80
SpatialCluster.AREA_RADIUS_YARDS = 150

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

local function PrimaryLocation(node, playerPos)
    local locs = node and node.locations
    if type(locs) ~= "table" or #locs == 0 then
        return nil
    end
    if playerPos then
        local best, bestDistSq = locs[1], math.huge
        for _, loc in ipairs(locs) do
            if loc.uiMapID == playerPos.uiMapID and (loc.x ~= 0 or loc.y ~= 0) then
                local px = loc.coordSpace == "map" and (playerPos.mapX or playerPos.x or 0) or (playerPos.x or 0)
                local py = loc.coordSpace == "map" and (playerPos.mapY or playerPos.y or 0) or (playerPos.y or 0)
                local scale = loc.coordSpace == "map" and MAP_PCT_TO_YARDS or 1
                local dx = ((loc.x or 0) - px) * scale
                local dy = ((loc.y or 0) - py) * scale
                local d2 = dx * dx + dy * dy
                if d2 < bestDistSq then
                    best, bestDistSq = loc, d2
                end
            end
        end
        return best
    end
    return locs[1]
end

local function DistSq(a, b)
    if not a or not b then return math.huge end
    if (a.instanceID or 1) ~= (b.instanceID or 1) or a.uiMapID ~= b.uiMapID then
        return math.huge
    end
    if (a.x == 0 and a.y == 0) or (b.x == 0 and b.y == 0) then
        return math.huge
    end
    local scale = (a.coordSpace == "map" or b.coordSpace == "map") and MAP_PCT_TO_YARDS or 1
    local dx = ((a.x or 0) - (b.x or 0)) * scale
    local dy = ((a.y or 0) - (b.y or 0)) * scale
    return dx * dx + dy * dy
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
            if state.status ~= "done" then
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
                assigned = {
                    id = key,
                    kind = "dungeon",
                    zoneMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID),
                    uiMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID),
                    instanceID = resolvedInst,
                    x = (loc and loc.x) or 0,
                    y = (loc and loc.y) or 0,
                    coordSpace = loc and loc.coordSpace or nil,
                    nodes = {},
                    quests = {},
                    estimatedWorkSeconds = 0,
                }
                dungeonBuckets[key] = assigned
                clusters[#clusters + 1] = assigned
            end
        else
            local radius = (cKind == "hub") and self.HUB_RADIUS_YARDS or self.AREA_RADIUS_YARDS
            local radiusSq = radius * radius
            local nodeMapID = (loc and loc.uiMapID) or (quest and quest.zoneMapID)
            local bucketKey = cKind .. ":" .. tostring(nodeMapID or 0)
            local bucket = clustersByBucket[bucketKey]
            if loc and bucket then
                for _, existing in ipairs(bucket) do
                    if DistSq(existing, loc) <= radiusSq then
                        assigned = existing
                        break
                    end
                end
            end
            if not assigned then
                assigned = {
                    id = cKind .. ":" .. (#clusters + 1),
                    kind = cKind,
                    uiMapID = nodeMapID,
                    instanceID = resolvedInst,
                    x = (loc and loc.x) or 0,
                    y = (loc and loc.y) or 0,
                    coordSpace = loc and loc.coordSpace or nil,
                    nodes = {},
                    quests = {},
                    estimatedWorkSeconds = 0,
                }
                clusters[#clusters + 1] = assigned
                if not bucket then
                    bucket = {}
                    clustersByBucket[bucketKey] = bucket
                end
                bucket[#bucket + 1] = assigned
            else
                -- Incremental centroid update
                local n = #assigned.nodes
                if loc and (loc.x ~= 0 or loc.y ~= 0) then
                    assigned.x = (assigned.x * n + loc.x) / (n + 1)
                    assigned.y = (assigned.y * n + loc.y) / (n + 1)
                end
            end
        end

        assigned.nodes[#assigned.nodes + 1] = node
        assigned.quests[node.questID] = quest
        -- Overlapping objectives in the same camp amortize kill/loot time (max instead of naive sum for area camps)
        if cKind == "area" then
            assigned.estimatedWorkSeconds = math.max(assigned.estimatedWorkSeconds, node.estimatedWorkSeconds or 45)
        else
            assigned.estimatedWorkSeconds = assigned.estimatedWorkSeconds + (node.estimatedWorkSeconds or 6)
        end
        nodeToCluster[node.id] = assigned
        end
    end

    return clusters, nodeToCluster
end
