-- Coroutine-sliced Two-Level Route Solver (Macro cluster ranking + Micro precedence-valid beam search).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RouteSolver = {}
CR.Solver.RouteSolver = RouteSolver

RouteSolver.SAME_AREA_RADIUS_YARDS = 220
RouteSolver.INTERACT_AREA_RADIUS_YARDS = 45
RouteSolver.PROXIMITY_HEAD_FAR_YARDS = 200
RouteSolver.PROXIMITY_ON_TOP_NPC_YARDS = 45
RouteSolver.PROXIMITY_ON_TOP_AREA_YARDS = 105
RouteSolver.HARD_COMMIT_WINDOW = 4
RouteSolver.TWO_OPT_MIN_SAVINGS_SEC = 15

local function SortedNumericKeys(tbl)
    local keys = {}
    for k in pairs(tbl or {}) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    return keys
end

local function LocationPairDistance(la, lb)
    if not la or not lb then return math.huge end
    if la.uiMapID and lb.uiMapID and la.uiMapID == lb.uiMapID
        and la.coordSpace == "map" and lb.coordSpace == "map"
    then
        local dx = (la.x or 0) - (lb.x or 0)
        local dy = (la.y or 0) - (lb.y or 0)
        return math.sqrt(dx * dx + dy * dy) * 40
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        return net:PlanarDistance(la, lb)
    end
    if (la.instanceID or 1) ~= (lb.instanceID or 1) or la.uiMapID ~= lb.uiMapID then
        return math.huge
    end
    local dx = (la.x or 0) - (lb.x or 0)
    local dy = (la.y or 0) - (lb.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

local function ObjectivesInSameArea(a, b, maxYards)
    if not a or not b or a.kind ~= "objective" or b.kind ~= "objective" then
        return false
    end
    if a.questID ~= b.questID or not a.questID then
        return false
    end
    if a.objectiveKind == "explore" or b.objectiveKind == "explore" then
        return false
    end
    local aInteract = (a.objectiveKind == "interact" or a.objectiveKind == "object")
    local bInteract = (b.objectiveKind == "interact" or b.objectiveKind == "object")
    if aInteract ~= bInteract then
        return false
    end
    local limit = aInteract and RouteSolver.INTERACT_AREA_RADIUS_YARDS or (maxYards or RouteSolver.SAME_AREA_RADIUS_YARDS)
    local locsA = a.locations or {}
    local locsB = b.locations or {}
    if #locsA == 0 or #locsB == 0 then
        return true
    end
    for _, la in ipairs(locsA) do
        for _, lb in ipairs(locsB) do
            if LocationPairDistance(la, lb) <= limit then
                return true
            end
        end
    end
    return false
end

local function CloneObjectiveNode(node)
    local clone = {}
    for k, v in pairs(node) do
        if k == "locations" then
            local locs = {}
            for i, loc in ipairs(v) do locs[i] = loc end
            clone.locations = locs
        else
            clone[k] = v
        end
    end
    clone.locations = clone.locations or {}
    clone.objectiveIndices = node.objectiveIndex and { node.objectiveIndex } or {}
    clone.mergedCount = #clone.objectiveIndices
    return clone
end

local function LocKey(loc)
    return string.format("%s:%.2f:%.2f", tostring(loc.uiMapID or 0), tonumber(loc.x or 0) or 0, tonumber(loc.y or 0) or 0)
end

function RouteSolver:MergeColocatedObjectives(orderedNodes)
    if type(orderedNodes) ~= "table" or #orderedNodes <= 1 then
        return orderedNodes or {}
    end
    local merged = {}
    local openByQuest = {}
    local locSeenByEntry = {}

    for _, node in ipairs(orderedNodes) do
        if node.kind == "turnin" and node.questID then
            openByQuest[node.questID] = nil
            merged[#merged + 1] = node
        elseif node.kind == "objective" and node.questID then
            local bucket = openByQuest[node.questID]
            local matched = nil
            if bucket then
                for _, entry in ipairs(bucket) do
                    if ObjectivesInSameArea(entry, node, self.SAME_AREA_RADIUS_YARDS) then
                        matched = entry
                        break
                    end
                end
            end
            if matched then
                if node.objectiveIndex then
                    local idxSeen = false
                    for _, existingIdx in ipairs(matched.objectiveIndices) do
                        if existingIdx == node.objectiveIndex then
                            idxSeen = true
                            break
                        end
                    end
                    if not idxSeen then
                        matched.objectiveIndices[#matched.objectiveIndices + 1] = node.objectiveIndex
                    end
                end
                local seen = locSeenByEntry[matched]
                for _, loc in ipairs(node.locations or {}) do
                    local key = LocKey(loc)
                    if not seen[key] then
                        seen[key] = true
                        matched.locations[#matched.locations + 1] = loc
                    end
                end
                matched.estimatedWorkSeconds = math.max(matched.estimatedWorkSeconds or 45, node.estimatedWorkSeconds or 45)
                matched.mergedCount = #matched.objectiveIndices
            else
                local clone = CloneObjectiveNode(node)
                local seen = {}
                for _, loc in ipairs(clone.locations) do
                    seen[LocKey(loc)] = true
                end
                locSeenByEntry[clone] = seen
                if not bucket then
                    bucket = {}
                    openByQuest[node.questID] = bucket
                end
                bucket[#bucket + 1] = clone
                merged[#merged + 1] = clone
            end
        else
            merged[#merged + 1] = node
        end
    end
    return merged
end

local function BuildClusterOrder(clusters, fromPos, snapshot, config, oracle, collapsed)
    local mode = (config and config.mode) or "auto"
    if mode == "dungeon_prep" and CR.Solver.DungeonPrep then
        local dungeonID = config.selectedDungeonID or (CR.Config and CR.Config:Get("selectedDungeonID"))
        local spec = CR.Solver.DungeonPrep:BuildPlanSpec(collapsed.graph, collapsed, dungeonID, snapshot)
        local subMode = config.targetSubMode or "recommended"
        -- Restrict clusters in Focused mode, or weave low-detour active log turn-ins in Recommended mode
        local allowed = {}
        for _, c in ipairs(clusters) do
            local keep = false
            for qID, _ in pairs(c.quests or {}) do
                if spec.outsidePrereqSet[qID] or spec.dungeonPickupOnlySet[qID] then
                    keep = true
                    break
                elseif subMode == "recommended" and snapshot.activeQuests and snapshot.activeQuests[qID] then
                    keep = true
                    break
                end
            end
            if keep then allowed[#allowed + 1] = c end
        end
        local selected = CR.Solver.TargetSlicer:SelectClusters(allowed, spec.closure, subMode, fromPos, snapshot, config, oracle)
        return selected, spec.closure, spec
    end

    if mode == "target" then
        local targets = config.targetQuests or CR.Config:GetTargetQuests()
        local closure = CR.Solver.TargetSlicer:ComputePrerequisiteClosure(collapsed.graph, collapsed, targets, snapshot)
        local subMode = config.targetSubMode or "recommended"
        return CR.Solver.TargetSlicer:SelectClusters(clusters, closure, subMode, fromPos, snapshot, config, oracle), closure, nil
    end

    -- Auto Mode: greedy macro ranking over eligible SpatialClusters
    local scored = {}
    for _, cluster in ipairs(clusters) do
        local s, t = CR.Solver.Scoring:ScoreCluster(cluster, fromPos, snapshot, config, oracle, collapsed)
        if s >= 0 then
            scored[#scored + 1] = { cluster = cluster, score = s, travelSec = t }
        end
    end
    table.sort(scored, function(a, b)
        if math.abs(a.score - b.score) > 1e-6 then return a.score > b.score end
        if math.abs(a.travelSec - b.travelSec) > 1e-6 then return a.travelSec < b.travelSec end
        return tostring(a.cluster.id) < tostring(b.cluster.id)
    end)

    local ordered = {}
    for i = 1, math.min(#scored, 25) do
        ordered[#ordered + 1] = scored[i].cluster
    end
    return ordered, nil, nil
end

local function AreQuestPrereqsSatisfied(rec, doneNodes, snapshot, collapsed)
    for _, preID in ipairs(rec.prereqAll or {}) do
        local donePre = doneNodes["turnin:" .. preID]
            or (snapshot.completedQuests and snapshot.completedQuests[preID])
            or (CR.Compat.QuestAPI and CR.Compat.QuestAPI:IsQuestCompleted(preID))
        if not donePre then return false end
    end
    local anyList = rec.prereqAny or {}
    if #anyList > 0 then
        local anyOk = false
        for _, preID in ipairs(anyList) do
            if doneNodes["turnin:" .. preID]
                or (snapshot.completedQuests and snapshot.completedQuests[preID])
                or (CR.Compat.QuestAPI and CR.Compat.QuestAPI:IsQuestCompleted(preID))
            then
                anyOk = true
                break
            end
        end
        if not anyOk then return false end
    end
    if rec.minRep and rec.minRep.factionID then
        local standing = (snapshot.reputations and snapshot.reputations[rec.minRep.factionID]) or 0
        if standing < (rec.minRep.standing or 0) then
            local unlocked = false
            for _, uqID in ipairs((collapsed.unlockByFaction and collapsed.unlockByFaction[rec.minRep.factionID]) or {}) do
                if doneNodes["turnin:" .. uqID] then
                    unlocked = true
                    break
                end
            end
            if not unlocked then return false end
        end
    end
    return true
end

local function IsNodeSatisfied(node, doneNodes, graph, snapshot, collapsed)
    if doneNodes[node.id] then return false end
    if node.kind == "dungeon" then
        for qID in pairs(node.requiredPickups or {}) do
            local active = snapshot.activeQuests and snapshot.activeQuests[qID]
            local done = (doneNodes["pickup:" .. qID] == true)
                or (snapshot.completedQuests and snapshot.completedQuests[qID])
                or (CR.Compat.QuestAPI and CR.Compat.QuestAPI:IsQuestCompleted(qID))
            if not active and not done then
                return false
            end
        end
        return true
    end
    local rec = graph.quests[node.questID]
    if not rec then return false end

    if node.kind == "pickup" then
        return AreQuestPrereqsSatisfied(rec, doneNodes, snapshot, collapsed)
    elseif node.kind == "objective" then
        if rec.isDirectTurnin then
            return AreQuestPrereqsSatisfied(rec, doneNodes, snapshot, collapsed)
        end
        local active = snapshot.activeQuests and snapshot.activeQuests[node.questID]
        return active ~= nil or doneNodes["pickup:" .. node.questID] == true
    elseif node.kind == "turnin" then
        local active = snapshot.activeQuests and snapshot.activeQuests[node.questID]
        if active then
            if active.isComplete then return true end
            if active.objectives and #active.objectives > 0 then
                for idx, o in ipairs(active.objectives) do
                    local objNodeID = "obj:" .. node.questID .. ":" .. idx
                    if not o.finished and not doneNodes[objNodeID] then
                        return false
                    end
                end
                return true
            end
        end
        if not rec.isDirectTurnin and not doneNodes["pickup:" .. node.questID] then
            return false
        end
        for _, obj in ipairs(rec.objectives or {}) do
            local objID = "obj:" .. node.questID .. ":" .. (obj.index or 1)
            local objSt = collapsed and collapsed.nodeStates and collapsed.nodeStates[objID]
            if not doneNodes[objID] and not (objSt and objSt.status == "done") then
                return false
            end
        end
        return true
    end
    return true
end

local function NodeLocation(node)
    local locs = node and node.locations
    return locs and locs[1] or nil
end

function RouteSolver:ComputeModeSignature(config)
    config = config or {}
    local mode = config.mode or "auto"
    local tq = {}
    for i, qID in ipairs(config.targetQuests or {}) do
        tq[i] = tostring(qID)
    end
    local pinned = ""
    if mode == "target" and CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID then
        pinned = tostring(CR.Config.charDb.manualPinnedQuestID)
    end
    return table.concat({
        tostring(mode),
        tostring(config.autoPreset or "leveling"),
        tostring(config.targetSubMode or "recommended"),
        tostring(config.selectedDungeonID or ""),
        tostring(config.reputationFactionID or ""),
        table.concat(tq, ","),
        pinned,
    }, "|")
end

--- Computes minimum planar distance (yards) from pos to any location on node.
local function MinNodeDistanceYards(node, pos)
    if not node or not pos then return math.huge end
    local locs = node.locations
    if type(locs) ~= "table" or #locs == 0 then
        local single = NodeLocation(node)
        locs = single and { single } or {}
    end
    local best = math.huge
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    for _, loc in ipairs(locs) do
        local d = math.huge
        if net and net.PlanarDistance then
            d = net:PlanarDistance(pos, loc)
        else
            d = LocationPairDistance(pos, loc)
        end
        if d == math.huge and pos.uiMapID and loc.uiMapID and pos.uiMapID == loc.uiMapID then
            local ax = pos.mapX or ((pos.coordSpace == "map") and pos.x)
            local ay = pos.mapY or ((pos.coordSpace == "map") and pos.y)
            local bx = loc.mapX or ((loc.coordSpace == "map") and loc.x)
            local by = loc.mapY or ((loc.coordSpace == "map") and loc.y)
            if ax and ay and bx and by then
                d = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * 40
            end
        end
        if d < best then best = d end
    end
    return best
end

local function IsCandidateNodeReady(node, collapsed, snapshot)
    if not node or not node.id then return false end
    if node.kind == "dungeon" then return false end
    if collapsed and type(collapsed.nodeStates) == "table" then
        if node.kind == "objective" and type(node.objectiveIndices) == "table" and #node.objectiveIndices > 1 then
            for _, idx in ipairs(node.objectiveIndices) do
                local st = collapsed.nodeStates["obj:" .. tostring(node.questID) .. ":" .. tostring(idx)]
                if st and st.status == "ready" then return true end
            end
            return false
        end
        local st = collapsed.nodeStates[node.id]
        return st ~= nil and st.status == "ready"
    end
    local active = snapshot and snapshot.activeQuests
    if not active then return true end
    local qInfo = node.questID and active[node.questID]
    if node.kind == "pickup" then
        return qInfo == nil
    elseif node.kind == "objective" then
        if not qInfo or qInfo.isComplete then return false end
        local lc = CR.Graph and CR.Graph.LiveCollapse
        if lc and lc.IsQuestObjectiveFinished then
            return not lc:IsQuestObjectiveFinished(node, nil, qInfo)
        end
        return true
    elseif node.kind == "turnin" then
        if not qInfo then return false end
        if qInfo.isComplete then return true end
        local objs = qInfo.objectives or {}
        if #objs == 0 then return true end
        for _, o in ipairs(objs) do
            if not (o.finished or (type(o.numRequired) == "number" and o.numRequired > 0 and (o.numFulfilled or 0) >= o.numRequired)) then
                return false
            end
        end
        return true
    end
    return false
end

--- Finds an executable Step #2/#3 right under the player when Step #1 is far away.
function RouteSolver:FindProximityPromotedIndex(orderedNodes, collapsed, snapshot)
    if type(orderedNodes) ~= "table" or #orderedNodes < 2 or not snapshot or not snapshot.position or snapshot.onTaxi then
        return nil
    end
    local pos = snapshot.position
    local head = orderedNodes[1]
    local headDist = MinNodeDistanceYards(head, pos)
    if headDist <= self.PROXIMITY_HEAD_FAR_YARDS then
        return nil
    end

    local pinnedID = CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
    local maxScan = math.min(3, #orderedNodes)
    local bestIdx = nil
    local bestDist = math.huge

    for i = 2, maxScan do
        local cand = orderedNodes[i]
        if cand and IsCandidateNodeReady(cand, collapsed, snapshot) then
            local blockedByPin = pinnedID and head and head.questID == pinnedID and cand.questID ~= pinnedID
            if not blockedByPin then
                local limit = nil
                if cand.kind == "objective" then
                    limit = self.PROXIMITY_ON_TOP_AREA_YARDS
                elseif i == 2 and cand.kind == "turnin" then
                    limit = self.PROXIMITY_ON_TOP_NPC_YARDS
                end
                if limit then
                    local d = MinNodeDistanceYards(cand, pos)
                    if d <= limit and d < bestDist then
                        bestDist = d
                        bestIdx = i
                    end
                end
            end
        end
    end

    return bestIdx
end

function RouteSolver:ShouldTriggerProximityPromotion(plan, pos, snapshot)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes < 2 or not pos then
        return false
    end
    local evalSnap = {
        position = pos,
        onTaxi = snapshot and snapshot.onTaxi or false,
        activeQuests = snapshot and snapshot.activeQuests or nil,
    }
    return self:FindProximityPromotedIndex(plan.orderedNodes, nil, evalSnap) ~= nil
end

function RouteSolver:PolishOrderWith2Opt(orderedNodes, startPos, collapsed, snapshot, oracle, maybeYield)
    local limit = math.min(#orderedNodes, 18)
    if limit < 4 or not oracle then
        return orderedNodes
    end
    local graph = collapsed and collapsed.graph
    if not graph then
        return orderedNodes
    end

    local function isPrefixPrecedenceValid(seq)
        local simDone = {}
        for idx = 1, limit do
            local n = seq[idx]
            if not IsNodeSatisfied(n, simDone, graph, snapshot, collapsed) then
                return false
            end
            simDone[n.id] = true
        end
        return true
    end

    local function evaluatePrefixCost(seq)
        local total = 0
        local cPos = startPos
        for idx = 1, limit do
            local n = seq[idx]
            local loc = NodeLocation(n) or cPos
            local t = oracle:EstimateTravelSeconds(cPos, loc, snapshot)
            local kindWeight = (n.kind == "turnin" and -20) or (n.kind == "pickup" and -5) or 0
            total = total + t + (n.estimatedWorkSeconds or 6) + kindWeight
            if loc then cPos = loc end
            if maybeYield then maybeYield() end
        end
        return total
    end

    local bestCost = evaluatePrefixCost(orderedNodes)
    for _ = 1, 2 do
        local improved = false
        for i = 1, limit - 1 do
            for j = i + 1, limit do
                local cand = {}
                for k = 1, limit do
                    if k >= i and k <= j then
                        cand[k] = orderedNodes[j - (k - i)]
                    else
                        cand[k] = orderedNodes[k]
                    end
                end
                if isPrefixPrecedenceValid(cand) then
                    local candCost = evaluatePrefixCost(cand)
                    if candCost < (bestCost - self.TWO_OPT_MIN_SAVINGS_SEC) then
                        for k = 1, limit do
                            orderedNodes[k] = cand[k]
                        end
                        bestCost = candCost
                        improved = true
                    end
                end
                if maybeYield then maybeYield() end
            end
        end
        if not improved then
            break
        end
    end
    return orderedNodes
end

--- Preserves the committed step sequence across passive updates & inter-step travel so next steps do not reshuffle mid-route.
function RouteSolver:StabilizePlan(prevPlan, freshPlan, collapsed, snapshot, opts)
    if type(freshPlan) ~= "table" then return freshPlan end
    opts = opts or {}
    local modeSig = opts.modeSignature or self:ComputeModeSignature(freshPlan)
    local curInst = (snapshot and snapshot.position and snapshot.position.instanceID) or 1

    freshPlan.modeSignature = modeSig
    freshPlan.originInstanceID = curInst

    if opts.forceReplan == true
        or type(prevPlan) ~= "table"
        or prevPlan.modeSignature ~= modeSig
        or type(prevPlan.orderedNodes) ~= "table"
        or #prevPlan.orderedNodes == 0
        or not collapsed
        or type(collapsed.graph) ~= "table"
        or type(collapsed.nodeStates) ~= "table"
    then
        return freshPlan
    end

    local freshNodes = freshPlan.orderedNodes or {}
    local freshByID = {}
    for _, n in ipairs(freshNodes) do
        if n and n.id then
            freshByID[n.id] = n
        end
    end

    local skippedNodes = opts.skippedNodes or {}
    local skippedQuests = opts.skippedQuests or {}
    local graph = collapsed.graph
    local nodeStates = collapsed.nodeStates

    local kept = {}
    local presentIDs = {}

    local function isSkipped(id, qID)
        if id and skippedNodes[id] then return true end
        if qID and skippedQuests[qID] then return true end
        return false
    end

    for _, prevNode in ipairs(prevPlan.orderedNodes) do
        if prevNode and prevNode.id and prevNode.kind ~= "vendor" and not isSkipped(prevNode.id, prevNode.questID) then
            if prevNode.kind == "dungeon" then
                local fn = freshByID[prevNode.id]
                if fn then
                    kept[#kept + 1] = fn
                    presentIDs[fn.id] = true
                end
            elseif prevNode.kind == "objective" and type(prevNode.objectiveIndices) == "table" and #prevNode.objectiveIndices > 1 then
                local remIndices = {}
                local baseNode = nil
                local seenLocs = {}
                local mergedLocs = {}
                for _, idx in ipairs(prevNode.objectiveIndices) do
                    local nid = "obj:" .. tostring(prevNode.questID) .. ":" .. tostring(idx)
                    if not isSkipped(nid, prevNode.questID) then
                        local gNode = graph.nodes[nid]
                        local st = nodeStates[nid]
                        if gNode and st and st.status ~= "done" and st.status ~= "locked" then
                            remIndices[#remIndices + 1] = idx
                            presentIDs[nid] = true
                            if not baseNode then baseNode = gNode end
                            for _, loc in ipairs(gNode.locations or {}) do
                                local lk = LocKey(loc)
                                if not seenLocs[lk] then
                                    seenLocs[lk] = true
                                    mergedLocs[#mergedLocs + 1] = loc
                                end
                            end
                        end
                    end
                end
                if #remIndices >= 1 and baseNode then
                    local rebuilt = CloneObjectiveNode(baseNode)
                    rebuilt.objectiveIndices = remIndices
                    rebuilt.locations = mergedLocs
                    rebuilt.mergedCount = #remIndices
                    kept[#kept + 1] = rebuilt
                    presentIDs[rebuilt.id] = true
                end
            else
                local gNode = graph.nodes[prevNode.id]
                local st = nodeStates[prevNode.id]
                if gNode and st and st.status ~= "done" and st.status ~= "locked" then
                    kept[#kept + 1] = gNode
                    presentIDs[gNode.id] = true
                end
            end
        end
    end

    if #kept == 0 then
        return freshPlan
    end

    -- Verify head node is currently executable (ready)
    local head = kept[1]
    if head.kind ~= "dungeon" then
        local headReady = false
        if head.kind == "objective" and type(head.objectiveIndices) == "table" and #head.objectiveIndices > 1 then
            for _, idx in ipairs(head.objectiveIndices) do
                local st = nodeStates["obj:" .. tostring(head.questID) .. ":" .. tostring(idx)]
                if st and st.status == "ready" then
                    headReady = true
                    break
                end
            end
        else
            local st = nodeStates[head.id]
            headReady = (st ~= nil and st.status == "ready")
        end
        if not headReady then
            return freshPlan
        end
    end

    -- Continent-abandonment escape hatch: if player manually hearthed/teleported away from prev continent
    if not (snapshot and snapshot.onTaxi) and prevPlan.originInstanceID then
        local headLoc = NodeLocation(head)
        local headInst = headLoc and headLoc.instanceID
        local freshHead = freshNodes[1]
        local freshLoc = NodeLocation(freshHead)
        local freshInst = freshLoc and freshLoc.instanceID
        if headInst and prevPlan.originInstanceID == headInst and curInst ~= headInst and freshInst == curInst then
            return freshPlan
        end
    end

    -- Weave newly unlocked/discovered tail steps after the hard-committed window via cheapest valid insertion
    local oracle = opts.oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    for _, fNode in ipairs(freshNodes) do
        if fNode and fNode.id and not isSkipped(fNode.id, fNode.questID) then
            local alreadyPresent = presentIDs[fNode.id] == true
            if not alreadyPresent and fNode.kind == "objective" and type(fNode.objectiveIndices) == "table" then
                for _, idx in ipairs(fNode.objectiveIndices) do
                    if presentIDs["obj:" .. tostring(fNode.questID) .. ":" .. tostring(idx)] then
                        alreadyPresent = true
                        break
                    end
                end
            end
            if not alreadyPresent then
                local bestInsertPos = #kept + 1
                local fLoc = NodeLocation(fNode)
                if oracle and fLoc and #kept > self.HARD_COMMIT_WINDOW then
                    local bestDetour = math.huge
                    local minPos = self.HARD_COMMIT_WINDOW + 1
                    for pos = minPos, #kept + 1 do
                        local doneBefore = {}
                        for k = 1, pos - 1 do
                            local kn = kept[k]
                            if kn and kn.id then
                                doneBefore[kn.id] = true
                                if kn.kind == "objective" and type(kn.objectiveIndices) == "table" then
                                    for _, oi in ipairs(kn.objectiveIndices) do
                                        doneBefore["obj:" .. tostring(kn.questID) .. ":" .. tostring(oi)] = true
                                    end
                                end
                            end
                        end
                        local validPos = IsNodeSatisfied(fNode, doneBefore, graph, snapshot, collapsed)
                        if validPos and fNode.questID then
                            for k = pos, #kept do
                                local later = kept[k]
                                if later and later.questID == fNode.questID then
                                    if fNode.kind == "pickup" and (later.kind == "objective" or later.kind == "turnin") then
                                        validPos = false
                                        break
                                    elseif fNode.kind == "objective" and later.kind == "turnin" then
                                        validPos = false
                                        break
                                    end
                                end
                            end
                        end
                        if validPos then
                            local prevLoc = NodeLocation(kept[pos - 1])
                            local nextNode = kept[pos]
                            local nextLoc = nextNode and NodeLocation(nextNode)
                            local detour
                            if prevLoc and nextLoc then
                                detour = oracle:EstimateTravelSeconds(prevLoc, fLoc, snapshot)
                                    + oracle:EstimateTravelSeconds(fLoc, nextLoc, snapshot)
                                    - oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                            elseif prevLoc then
                                detour = oracle:EstimateTravelSeconds(prevLoc, fLoc, snapshot)
                            end
                            if detour and detour < bestDetour then
                                bestDetour = detour
                                bestInsertPos = pos
                            end
                        end
                    end
                end
                table.insert(kept, bestInsertPos, fNode)
                presentIDs[fNode.id] = true
                if fNode.kind == "objective" and type(fNode.objectiveIndices) == "table" then
                    for _, idx in ipairs(fNode.objectiveIndices) do
                        presentIDs["obj:" .. tostring(fNode.questID) .. ":" .. tostring(idx)] = true
                    end
                end
            end
        end
    end

    -- Promote immediate underfoot Step #2 (or #3 objective) when player is already standing on top of it and Step #1 is far away
    local promIdx = self:FindProximityPromotedIndex(kept, collapsed, snapshot)
    if promIdx and promIdx >= 2 then
        local promoted = table.remove(kept, promIdx)
        table.insert(kept, 1, promoted)
        freshPlan.proximityPromoted = true
    end

    freshPlan.orderedNodes = kept
    freshPlan.originInstanceID = prevPlan.originInstanceID or freshPlan.originInstanceID
    freshPlan.committedPreserved = true
    return freshPlan
end

function RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, config, oracle)
    oracle = oracle or CR.Navigation.TravelOracle
    if oracle and oracle.ClearCache then oracle:ClearCache() end
    local budgetMs = (config and config.solverBudgetMs) or 5
    local job = {
        status = "running",
        plan = nil,
    }

    local co = coroutine.create(function()
        local sliceStart = (_G.debugprofilestop and _G.debugprofilestop()) or 0
        local function maybeYield()
            if _G.debugprofilestop and (_G.debugprofilestop() - sliceStart) >= budgetMs then
                coroutine.yield()
                sliceStart = _G.debugprofilestop()
            end
        end

        local initialPos = (snapshot and snapshot.position) or { uiMapID = 1448, instanceID = 1, x = 0, y = 0 }
        local curPos = initialPos
        local orderedClusters, closureSet, dungeonSpec = BuildClusterOrder(clusters, curPos, snapshot, config, oracle, collapsed)
        maybeYield()

        -- Collect candidate nodes from ordered clusters (and closure dependencies in Target / Dungeon Prep modes)
        local candidateNodes = {}
        local seenNode = {}
        local function isForbiddenInsideDungeonNode(node)
            return dungeonSpec
                and node.questID
                and dungeonSpec.dungeonPickupOnlySet[node.questID]
                and node.kind ~= "pickup"
        end
        local curMode = (config and config.mode) or "auto"
        local curPreset = (config and config.autoPreset) or "leveling"
        local strictOutdoor = (curMode == "auto" and curPreset == "leveling")
        local focusedClosureOnly = (curMode == "target" and config and config.targetSubMode == "focused" and closureSet ~= nil)
        for _, c in ipairs(orderedClusters) do
            for _, node in ipairs(c.nodes or {}) do
                local qRec = node.questID and collapsed.graph.quests[node.questID]
                local skipOutdoor = strictOutdoor and (
                    (qRec and qRec.isDungeon and node.kind ~= "turnin")
                    or (node.kind == "objective" and #(node.locations or {}) == 0)
                )
                local skipNonClosure = focusedClosureOnly and node.questID and not closureSet[node.questID]
                if not skipOutdoor and not skipNonClosure and not seenNode[node.id] and not isForbiddenInsideDungeonNode(node) then
                    seenNode[node.id] = true
                    candidateNodes[#candidateNodes + 1] = node
                end
            end
        end

        if dungeonSpec then
            -- Pickup-only for missing dungeon quests
            for _, qID in ipairs(SortedNumericKeys(dungeonSpec.dungeonPickupOnlySet)) do
                local nid = "pickup:" .. qID
                local node = collapsed.graph.nodes[nid]
                local st = collapsed.nodeStates[nid]
                if node and (not st or st.status ~= "done") and not seenNode[nid] then
                    seenNode[nid] = true
                    candidateNodes[#candidateNodes + 1] = node
                end
            end
            -- Full chains for outside prerequisites / rep unlockers
            for _, qID in ipairs(SortedNumericKeys(dungeonSpec.outsidePrereqSet)) do
                for _, nid in ipairs({ "pickup:" .. qID, "turnin:" .. qID }) do
                    local node = collapsed.graph.nodes[nid]
                    local st = collapsed.nodeStates[nid]
                    if node and (not st or st.status ~= "done") and not seenNode[nid] then
                        seenNode[nid] = true
                        candidateNodes[#candidateNodes + 1] = node
                    end
                end
                local rec = collapsed.graph.quests[qID]
                if rec then
                    for idx, obj in ipairs(rec.objectives or {}) do
                        local nid = "obj:" .. qID .. ":" .. (obj.index or idx)
                        local node = collapsed.graph.nodes[nid]
                        local st = collapsed.nodeStates[nid]
                        if node and (not st or st.status ~= "done") and not seenNode[nid] then
                            seenNode[nid] = true
                            candidateNodes[#candidateNodes + 1] = node
                        end
                    end
                end
            end
            if dungeonSpec.entranceNode and not seenNode[dungeonSpec.entranceNode.id] then
                seenNode[dungeonSpec.entranceNode.id] = true
                candidateNodes[#candidateNodes + 1] = dungeonSpec.entranceNode
            end
        elseif closureSet then
            -- Ensure full pickup -> obj -> turnin chain exists for every quest in target closure
            for _, qID in ipairs(SortedNumericKeys(closureSet)) do
                for _, nid in ipairs({ "pickup:" .. qID, "turnin:" .. qID }) do
                    local node = collapsed.graph.nodes[nid]
                    local st = collapsed.nodeStates[nid]
                    if node and (not st or st.status ~= "done") and not seenNode[nid] then
                        seenNode[nid] = true
                        candidateNodes[#candidateNodes + 1] = node
                    end
                end
                local rec = collapsed.graph.quests[qID]
                if rec then
                    for idx, obj in ipairs(rec.objectives or {}) do
                        local nid = "obj:" .. qID .. ":" .. (obj.index or idx)
                        local node = collapsed.graph.nodes[nid]
                        local st = collapsed.nodeStates[nid]
                        if node and (not st or st.status ~= "done") and not seenNode[nid] then
                            seenNode[nid] = true
                            candidateNodes[#candidateNodes + 1] = node
                        end
                    end
                end
            end
        end

        local orderedNodes = {}
        local doneNodes = {}
        local totalSeconds = 0
        local remaining = {}
        for _, n in ipairs(candidateNodes) do remaining[#remaining + 1] = n end

        local safety = 0
        while #remaining > 0 and safety < 256 do
            safety = safety + 1
            local bestIdx, bestCost, bestTravel = nil, math.huge, 0

            for i, node in ipairs(remaining) do
                if IsNodeSatisfied(node, doneNodes, collapsed.graph, snapshot, collapsed) then
                    local loc = NodeLocation(node) or curPos
                    local t = oracle:EstimateTravelSeconds(curPos, loc, snapshot)
                    -- Prioritize turnins slightly, then pickups/unlockers, then shortest travel
                    local kindWeight = (node.kind == "turnin" and -20) or (node.kind == "pickup" and -5) or 0
                    local cost = t + (node.estimatedWorkSeconds or 6) + kindWeight
                    if cost < bestCost - 1e-6
                        or (math.abs(cost - bestCost) <= 1e-6 and bestIdx and tostring(node.id) < tostring(remaining[bestIdx].id))
                    then
                        bestIdx, bestCost, bestTravel = i, cost, t
                    end
                end
                maybeYield()
            end

            if not bestIdx then break end
            local chosen = table.remove(remaining, bestIdx)
            doneNodes[chosen.id] = true
            orderedNodes[#orderedNodes + 1] = chosen
            totalSeconds = totalSeconds + bestTravel + (chosen.estimatedWorkSeconds or 6)
            local chosenLoc = NodeLocation(chosen)
            if chosenLoc then curPos = chosenLoc end
        end

        orderedNodes = self:PolishOrderWith2Opt(orderedNodes, initialPos, collapsed, snapshot, oracle, maybeYield)
        orderedNodes = self:MergeColocatedObjectives(orderedNodes)

        return {
            mode = (config and config.mode) or "auto",
            preset = (config and config.autoPreset) or "leveling",
            subMode = (config and config.targetSubMode) or "recommended",
            dungeonID = dungeonSpec and dungeonSpec.dungeonID or nil,
            dungeonName = dungeonSpec and dungeonSpec.dungeonName or nil,
            logWarning = dungeonSpec and dungeonSpec.logWarning or nil,
            graph = collapsed.graph,
            clusters = orderedClusters,
            orderedNodes = orderedNodes,
            totalSeconds = totalSeconds,
        }
    end)

    function job:Step()
        if self.status ~= "running" then
            return self.status, self.plan
        end
        local ok, res = coroutine.resume(co)
        if not ok then
            self.status = "error"
            self.error = res
            return "error", nil, res
        end
        if coroutine.status(co) == "dead" then
            self.status = "ready"
            self.plan = res
            return "ready", res
        end
        return "running", nil
    end

    function job:RunToCompletion()
        while self.status == "running" do
            self:Step()
        end
        return self.plan, self.error
    end

    return job
end
