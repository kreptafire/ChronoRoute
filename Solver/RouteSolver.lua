-- Coroutine-sliced Two-Level Route Solver (Macro cluster ranking + Micro precedence-valid beam search).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RouteSolver = {}
CR.Solver.RouteSolver = RouteSolver

RouteSolver.SAME_AREA_RADIUS_YARDS = 220
RouteSolver.INTERACT_AREA_RADIUS_YARDS = 45
RouteSolver.PROXIMITY_HEAD_FAR_YARDS = 200
RouteSolver.PROXIMITY_ON_TOP_NPC_YARDS = 45
RouteSolver.PROXIMITY_ON_TOP_TURNIN_YARDS = 160
RouteSolver.PROXIMITY_ON_TOP_AREA_YARDS = 105
RouteSolver.HARD_COMMIT_WINDOW = 4
RouteSolver.TWO_OPT_MIN_SAVINGS_SEC = 15
RouteSolver.HUB_BATCH_RADIUS_YARDS = 85
RouteSolver.HUB_HOLDBACK_MAX_FIELD_SEC = 120
RouteSolver.SOP_WINDOW_LIMIT = 16
RouteSolver.HUB_SWEEP_RADIUS_YARDS = 195
RouteSolver.EN_ROUTE_PASSBY_PICKUP_DETOUR_SEC = 9
RouteSolver.EN_ROUTE_PASSBY_PICKUP_YARDS = 95
RouteSolver.LOOKAHEAD_MAX_PICKUPS = 8
RouteSolver.LOOKAHEAD_MAX_CHAIN_HOPS = 2
RouteSolver.LOOKAHEAD_MAX_EXTRA_NODES = 28
RouteSolver.LOOKAHEAD_RADIUS_YARDS = 1600
RouteSolver.MAX_CONSECUTIVE_PARTIAL_RECALCS = 8
RouteSolver.PARTIAL_RECALC_MAX_DELTA_NODES = 9
RouteSolver.EN_ROUTE_TURNIN_MAX_DETOUR_SEC = 30
RouteSolver.PRE_DEPARTURE_TURNIN_MAX_LEG_SEC = 45
RouteSolver.PRE_DEPARTURE_TURNIN_MAX_DETOUR_SEC = 90
RouteSolver.ZONE_DEPARTURE_TURNIN_MAX_LEG_SEC = 90
RouteSolver.ZONE_DEPARTURE_TURNIN_MAX_DETOUR_SEC = 135
RouteSolver.EN_ROUTE_FP_MAX_DETOUR_SEC = 35
RouteSolver.NEARBY_FP_MAX_WALK_SEC = 30
RouteSolver.EN_ROUTE_FP_HORIZON_STEPS = 8
RouteSolver.EN_ROUTE_FP_MAX_INSERT = 2
RouteSolver.EN_ROUTE_PICKUP_MAX_DETOUR_SEC = 18
RouteSolver.EN_ROUTE_PICKUP_MATCH_YARDS = 350
RouteSolver.EN_ROUTE_PICKUP_HORIZON_STEPS = 5
RouteSolver.EN_ROUTE_PICKUP_BETTER_MARGIN_SEC = 4
RouteSolver.EN_ROUTE_DUNGEON_PICKUP_MAX_DETOUR_SEC = 15
RouteSolver.EN_ROUTE_DUNGEON_PICKUP_MIN_FREE_SLOTS = 4
RouteSolver.SYNERGY_OVERLAP_YARDS = 260
RouteSolver.SYNERGY_SAME_MOB_MAX_DETOUR_SEC = 95
RouteSolver.SYNERGY_SAME_AREA_MAX_DETOUR_SEC = 70
RouteSolver.SYNERGY_MAX_PICKUP_TRAVEL_SEC = 120
RouteSolver.FIBER_HUB_RADIUS_SEC = 55
RouteSolver.GEODESIC_STOPOVER_MIN_LEG_SEC = 90
RouteSolver.GEODESIC_STOPOVER_MAX_DETOUR_SEC = 45
RouteSolver.SWITCH_COST_SAME_ZONE_SEC = 60
RouteSolver.SWITCH_COST_CROSS_ZONE_SEC = 150
RouteSolver.SWITCH_COST_CROSS_CONTINENT_SEC = 270
RouteSolver.SWITCH_COST_EDIT_WEIGHT_SEC = 90
RouteSolver.SWITCH_COST_PREFIX_HORIZON = 5
RouteSolver.HEARTH_REVERSAL_SWITCH_PENALTY_SEC = 300
RouteSolver.COMMITTED_JOURNEY_EN_ROUTE_MAX_DETOUR_SEC = 30
RouteSolver.COMMITTED_JOURNEY_EN_ROUTE_MAX_LEG_SEC = 45
RouteSolver.MAX_GEODESIC_HEAD_PROBES = 18
RouteSolver.MAX_GEODESIC_HEAD_CPU_MS = 85
RouteSolver.GEODESIC_PROBE_MIN_LOCAL = 6
RouteSolver.TIMED_MIN_BUFFER_SEC = 180
RouteSolver.TIMED_TRAVEL_BUFFER_RATIO = 0.35
RouteSolver.TIMED_FIXED_BUFFER_SEC = 90
RouteSolver.TIMED_MAX_BUFFER_SEC = 900
RouteSolver.GEODESIC_PROBE_MAX_YARDS = 3500

local function CompareIDs(a, b)
    if type(a) == type(b) and (type(a) == "string" or type(a) == "number") then
        return a < b
    end
    return tostring(a) < tostring(b)
end

local function CompareProbeByEstSec(a, b)
    return a.estSec < b.estSec
end

local function CompareProbeBySortSec(a, b)
    local sa = a.sortSec or a.estSec
    local sb = b.sortSec or b.estSec
    if math.abs(sa - sb) > 1e-6 then
        return sa < sb
    end
    return a.estSec < b.estSec
end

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
    if la._isWorld == true and lb._isWorld == true then
        if (la.instanceID or 1) ~= (lb.instanceID or 1) then return math.huge end
        local dx = (la.x or 0) - (lb.x or 0)
        local dy = (la.y or 0) - (lb.y or 0)
        return math.sqrt(dx * dx + dy * dy)
    end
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

local function BuildClusterOrder(clusters, fromPos, snapshot, config, oracle, collapsed, maybeYield)
    local mode = (config and config.mode) or "auto"
    if mode == "dungeon_prep" and CR.Solver.DungeonPrep then
        local dungeonID = config.selectedDungeonID or (CR.Config and CR.Config:Get("selectedDungeonID"))
        local spec = CR.Solver.DungeonPrep:BuildPlanSpec(collapsed.graph, collapsed, dungeonID, snapshot)
        if spec and (spec.postDungeonTurnin == true or spec.dungeonCompleted == true or spec.noDungeonSelected == true) then
            return {}, nil, spec
        end
        -- Stay strictly focused on dungeon pickups and outside prerequisites (ready on-route turn-ins weave in Pass A)
        local allowed = {}
        for _, c in ipairs(clusters) do
            local keep = false
            for qID, _ in pairs(c.quests or {}) do
                if spec.outsidePrereqSet[qID] or spec.dungeonPickupOnlySet[qID] then
                    keep = true
                    break
                end
            end
            if keep then allowed[#allowed + 1] = c end
        end
        local selected = CR.Solver.TargetSlicer:SelectClusters(allowed, spec.closure, "focused", fromPos, snapshot, config, oracle)
        return selected, spec.closure, spec
    end

    if mode == "target" then
        local targets = config.targetQuests or CR.Config:GetTargetQuests()
        local closure = CR.Solver.TargetSlicer:ComputePrerequisiteClosure(collapsed.graph, collapsed, targets, snapshot)
        local subMode = config.targetSubMode or "recommended"
        return CR.Solver.TargetSlicer:SelectClusters(clusters, closure, subMode, fromPos, snapshot, config, oracle), closure, nil
    end

    -- Auto Mode: connected-corridor Bellman + Dinkelbach ranking over eligible SpatialClusters
    local scored
    if CR.Solver.Scoring and CR.Solver.Scoring.RankClusters then
        scored = CR.Solver.Scoring:RankClusters(clusters, fromPos, snapshot, config, oracle, collapsed, maybeYield)
    else
        scored = {}
        for _, cluster in ipairs(clusters) do
            if maybeYield then maybeYield() end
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
    end

    local activeChapter, horizonChapters = nil, nil
    local ho = CR.Solver and CR.Solver.HorizonOrchestrator
    if ho and ho.BuildHorizonChapters then
        local stabOpts = config and config.stabilize
        local retainedCh = false
        activeChapter, horizonChapters, retainedCh = ho:BuildHorizonChapters(
            scored, stabOpts and stabOpts.prevPlan, fromPos, snapshot, config, collapsed, stabOpts
        )
        if retainedCh and activeChapter and activeChapter.uiMapID ~= nil then
            local cMult = ho.CHAPTER_COMMIT_BONUS_MULT or 1.22
            local actInst = activeChapter.instanceID or (fromPos and fromPos.instanceID) or 1
            for _, entry in ipairs(scored) do
                if entry.cluster and entry.cluster.uiMapID == activeChapter.uiMapID
                    and (entry.cluster.instanceID or actInst) == actInst
                then
                    entry.score = (entry.score or 0) * cMult
                end
            end
            table.sort(scored, function(a, b)
                if math.abs(a.score - b.score) > 1e-6 then return a.score > b.score end
                if math.abs(a.travelSec - b.travelSec) > 1e-6 then return a.travelSec < b.travelSec end
                return CompareIDs(a.cluster.id, b.cluster.id)
            end)
        end
    end

    local ordered = {}
    local macroBonus = {}
    local maxMacro = scored[1] and scored[1].score or 0
    local minMacro = scored[#scored] and scored[#scored].score or maxMacro
    local macroSpan = maxMacro - minMacro
    local prefZone = config and config.preferredStartZoneID
    local prefStatus = nil

    if type(prefZone) == "number" and prefZone > 0 then
        local prefScored = {}
        local otherScored = {}
        for _, entry in ipairs(scored) do
            if entry.cluster and entry.cluster.uiMapID == prefZone then
                prefScored[#prefScored + 1] = entry
            else
                otherScored[#otherScored + 1] = entry
            end
        end
        if #prefScored > 0 then
            prefStatus = "active"
            local hasActiveInPref = false
            local activeQuests = snapshot and snapshot.activeQuests or {}
            local prefEntryCluster = prefScored[1].cluster
            for _, entry in ipairs(prefScored) do
                for qID in pairs((entry.cluster and entry.cluster.quests) or {}) do
                    if activeQuests[qID] then
                        hasActiveInPref = true
                        break
                    end
                end
                if hasActiveInPref then break end
            end
            local playerMapID = fromPos and fromPos.uiMapID or nil
            local bestBC = nil
            if (not hasActiveInPref or playerMapID ~= prefZone) and fromPos and oracle and oracle.EstimateTravelSeconds then
                local tDirectToPref = oracle:EstimateTravelSeconds(fromPos, prefEntryCluster, snapshot) or 0
                local bestBCScore = math.huge
                for _, entry in ipairs(otherScored) do
                    local c = entry.cluster
                    local hasBreadcrumb = false
                    for _, node in ipairs((c and c.nodes) or {}) do
                        if node and node.kind == "pickup" and node.questID then
                            local qRec = (c.quests and c.quests[node.questID]) or (collapsed and collapsed.graph and collapsed.graph.quests and collapsed.graph.quests[node.questID])
                            local st = collapsed and collapsed.nodeStates and collapsed.nodeStates[node.id]
                            if qRec and not qRec.isDungeon and not qRec.isRepeatable and not qRec.isSeasonalEvent
                                and #(qRec.objectives or {}) == 0
                                and qRec.starters and qRec.starters[1] and qRec.starters[1].uiMapID ~= prefZone
                                and qRec.finishers and qRec.finishers[1] and qRec.finishers[1].uiMapID == prefZone
                                and (not st or st.status == "ready")
                                and not activeQuests[node.questID]
                                and not (CR.IsQuestCompleted and CR.IsQuestCompleted(node.questID, snapshot))
                            then
                                hasBreadcrumb = true
                                break
                            end
                        end
                    end
                    if hasBreadcrumb then
                        local tToBC = oracle:EstimateTravelSeconds(fromPos, c, snapshot) or math.huge
                        local tBCToPref = oracle:EstimateTravelSeconds(c, prefEntryCluster, snapshot) or math.huge
                        local totalBC = tToBC + tBCToPref
                        local sameZone = (c.uiMapID ~= nil and c.uiMapID == playerMapID)
                        if (totalBC <= (tDirectToPref + 240) or sameZone) and totalBC < bestBCScore then
                            bestBCScore = totalBC
                            bestBC = c
                        end
                    end
                end
                if bestBC then
                    ordered[#ordered + 1] = bestBC
                    macroBonus[bestBC] = -26000
                end
            end
            for _, entry in ipairs(prefScored) do
                if #ordered >= 25 then break end
                local c = entry.cluster
                ordered[#ordered + 1] = c
                local norm = (macroSpan > 1e-6) and ((entry.score - minMacro) / macroSpan) or 0
                macroBonus[c] = -25000 - 12 * norm
            end
            for _, entry in ipairs(otherScored) do
                if #ordered >= 25 then break end
                local c = entry.cluster
                if c ~= bestBC then
                    ordered[#ordered + 1] = c
                    macroBonus[c] = (macroSpan > 1e-6) and (-12 * ((entry.score - minMacro) / macroSpan)) or 0
                end
            end
            return ordered, nil, nil, macroBonus, prefStatus, activeChapter, horizonChapters
        else
            prefStatus = "exhausted"
        end
    end

    for i = 1, math.min(#scored, 25) do
        local c = scored[i].cluster
        ordered[#ordered + 1] = c
        if macroSpan > 1e-6 then
            macroBonus[c] = -12 * ((scored[i].score - minMacro) / macroSpan)
        else
            macroBonus[c] = 0
        end
    end
    return ordered, nil, nil, macroBonus, prefStatus, activeChapter, horizonChapters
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
            local skipped = collapsed and (
                (collapsed.prunedReasons and collapsed.prunedReasons[qID] == "user_skipped")
                or (collapsed.nodeStates and collapsed.nodeStates["pickup:" .. qID] and collapsed.nodeStates["pickup:" .. qID].status == "skipped")
            )
            if not active and not done and not skipped then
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
            local lc = CR.Graph and CR.Graph.LiveCollapse
            if lc and lc.IsFinisherSkillMet and not lc:IsFinisherSkillMet(rec, snapshot, active) then
                return false
            end
            if lc and lc.IsRepMet and rec.finisherMinRep and not lc:IsRepMet(rec.finisherMinRep, snapshot) then
                return false
            end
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

-- GTSP Dynamic Representative Selection: picks best location along fromPos -> nextPosHint trajectory
local function BestNodeLocation(node, fromPos, nextPosHint, oracle, snapshot, graph)
    local locs = node and node.locations
    if type(locs) ~= "table" or #locs == 0 then
        return nil
    end
    local bestLoc = locs[1]
    if #locs == 1 and node.kind ~= "objective" then
        return bestLoc
    end
    if #locs > 1 and fromPos then
        local n = #locs
        local step = (n > 16) and math.ceil(n / 16) or 1
        local bestScore = math.huge
        local function evalIdx(idx)
            local loc = locs[idx]
            if not loc then return end
            local dIn = LocationPairDistance(fromPos, loc)
            if dIn == math.huge and oracle then
                local tIn = oracle:EstimateTravelSeconds(fromPos, loc, snapshot)
                dIn = (tIn or 9999) * 10
            end
            local dOut = 0
            if nextPosHint then
                local d2 = LocationPairDistance(loc, nextPosHint)
                if d2 < math.huge then
                    dOut = 0.35 * d2
                elseif oracle then
                    local t2 = oracle:EstimateTravelSeconds(loc, nextPosHint, snapshot)
                    if t2 then dOut = 0.35 * t2 * 10 end
                end
            end
            local score = dIn + dOut
            if score < bestScore - 1e-6 then
                bestScore = score
                bestLoc = loc
            end
        end
        for idx = 1, n, step do
            evalIdx(idx)
        end
        if step > 1 and ((n - 1) % step) ~= 0 then
            evalIdx(n)
        end
    end
    if node.kind == "objective" and fromPos and fromPos.uiMapID
        and snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID] ~= nil
        and (not bestLoc or bestLoc.uiMapID == nil or bestLoc.uiMapID == fromPos.uiMapID)
    then
        local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
        if guid and guid.FindNearestLiveSpawn then
            local liveLoc, liveDist = guid:FindNearestLiveSpawn(fromPos, node, graph, snapshot)
            if liveLoc and type(liveDist) == "number" and liveDist < math.huge then
                local baseDist = bestLoc and LocationPairDistance(fromPos, bestLoc) or math.huge
                if liveDist + 15 < baseDist then
                    bestLoc = liveLoc
                end
            end
        end
    end
    return bestLoc
end

local function NodeLocation(node, fromPos, nextPosHint, oracle, snapshot, graph)
    return BestNodeLocation(node, fromPos, nextPosHint, oracle, snapshot, graph)
end

-- 1-PDTSP capacity delta for live quest-log constraint
local function QuestLogDelta(node, graph, snapshot)
    if not node or not node.questID then return 0 end
    local rec = graph and graph.quests and graph.quests[node.questID]
    if rec and rec.isDirectTurnin then return 0 end
    if node.kind == "pickup" then
        if snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID] then
            return 0
        end
        return 1
    elseif node.kind == "turnin" then
        return -1
    end
    return 0
end

local function ResolvePinnedQuestID(snapshot, config)
    if config and config.mode == "auto" and config.autoPriorityQuestID then
        return config.autoPriorityQuestID
    end
    if CR.Config and CR.Config.GetEffectivePinnedQuestID then
        return CR.Config:GetEffectivePinnedQuestID(snapshot)
    end
    return CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
end

local function IsAutoPriorityTargetNode(node, autoPrioID, autoPrioKind)
    if not autoPrioID or not node or node.questID ~= autoPrioID then
        return false
    end
    if autoPrioKind == "class_focus" then
        return true
    end
    if autoPrioKind == "turnin" then
        return node.kind == "turnin"
    end
    return node.kind == "objective"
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
    elseif mode == "auto" then
        local autoPrio = config.autoPriorityQuestID
            or (CR.Config and CR.Config.GetAutoPriorityQuestID and select(1, CR.Config:GetAutoPriorityQuestID()))
        if autoPrio then
            pinned = "auto:" .. tostring(autoPrio)
        end
    end
    return table.concat({
        tostring(mode),
        tostring((CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(CR.lastSnapshot, config.autoPreset)) or config.autoPreset or "leveling"),
        tostring(config.targetSubMode or "recommended"),
        tostring(config.selectedDungeonID or ""),
        tostring(config.reputationFactionID or ""),
        tostring(config.preferredStartZoneID or ""),
        table.concat(tq, ","),
        pinned,
        tostring((config.includeProfessions ~= nil) and (config.includeProfessions == true) or (CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions") == true)),
        tostring(config.classQuestRouteMode or (CR.Config and CR.Config.charDb and CR.Config.charDb.classQuestRouteMode) or "interleave"),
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
        if not qInfo or qInfo.isFailed == true or qInfo._transientEmptyObjs == true then return false end
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local rec = graph and graph.quests and graph.quests[node.questID]
        if lc and lc.IsQuestObjectiveFinished then
            if lc:IsQuestObjectiveFinished(node, nil, qInfo, rec) then
                return false
            end
            if lc.IsFinisherSkillMet and not lc:IsFinisherSkillMet(rec, snapshot) then
                return false
            end
            return true
        end
        if qInfo.isComplete then return false end
        return true
    elseif node.kind == "turnin" then
        if not qInfo then return false end
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local rec = graph and graph.quests and graph.quests[node.questID]
        if lc and lc.IsActiveQuestReadyForTurnIn then
            return lc:IsActiveQuestReadyForTurnIn(qInfo, rec, snapshot)
        end
        if qInfo.isFailed == true or qInfo._transientEmptyObjs == true then return false end
        local objs = qInfo.objectives or {}
        if #objs > 0 then
            local qapi = CR.Compat and CR.Compat.QuestAPI
            for _, o in ipairs(objs) do
                local done = (qapi and qapi.IsObjectiveDone and qapi:IsObjectiveDone(o))
                    or (not (qapi and qapi.IsObjectiveDone) and (o.finished or (type(o.numRequired) == "number" and o.numRequired > 0 and (o.numFulfilled or 0) >= o.numRequired)))
                if not done then
                    return false
                end
            end
            return true
        end
        return qInfo.isComplete == true
    end
    return false
end

local function IsTurninHeldBackForHeadObjective(solver, cand, candLoc, head, pos, graph, snapshot, oracle, travelSec, travelMode, collapsed)
    if not cand or cand.kind ~= "turnin" or not head or head.kind ~= "objective"
        or not head.questID or head.questID == cand.questID or not (graph and graph.nodes)
    then
        return false
    end
    local headTurnin = graph.nodes["turnin:" .. tostring(head.questID)]
    local headTurnLoc = headTurnin and (BestNodeLocation(headTurnin, candLoc or pos, nil, oracle, snapshot, graph) or NodeLocation(headTurnin))
    if not headTurnin or not headTurnLoc then
        return false
    end
    local sameHub = false
    local candNpc = candLoc and type(candLoc.npcID) == "number" and candLoc.npcID > 0 and candLoc.npcID
    local headNpc = type(headTurnLoc.npcID) == "number" and headTurnLoc.npcID > 0 and headTurnLoc.npcID
    if (candNpc and headNpc and candNpc == headNpc)
        or LocationPairDistance(candLoc, headTurnLoc) <= (solver.HUB_BATCH_RADIUS_YARDS or 85)
    then
        sameHub = true
    end
    if not sameHub then
        return false
    end
    local syn = solver.EvaluateTurninUnlockSynergy
        and solver:EvaluateTurninUnlockSynergy(cand, candLoc, { head }, pos, graph, nil, snapshot, collapsed, oracle, snapshot, nil, travelSec or 0, travelMode or "walk")
    return not (syn and syn.hasSynergy)
end

local function IsGhostRecoveryLocked(plan, orderedNodes, snapshot)
    local dr = CR.Automation and CR.Automation.DeathRouting
    if dr and dr.IsGhostRecoveryLocked then
        local evalPlan = plan
        if (not evalPlan or evalPlan.orderedNodes ~= orderedNodes) and orderedNodes then
            evalPlan = { orderedNodes = orderedNodes, graph = plan and plan.graph, ghostQuestActive = plan and plan.ghostQuestActive }
        end
        if dr:IsGhostRecoveryLocked(evalPlan, snapshot) then
            return true
        end
    end
    local head = orderedNodes and orderedNodes[1]
    if head and (head.kind == "dead_release" or head.kind == "corpse_run" or head.kind == "spirit_healer") then
        return true
    end
    return false
end

--- Finds an executable Step #2/#3 right under the player when Step #1 is far away.
function RouteSolver:FindProximityPromotedIndex(orderedNodes, collapsed, snapshot)
    if type(orderedNodes) ~= "table" or #orderedNodes < 2 or not snapshot or not snapshot.position or snapshot.onTaxi then
        return nil
    end
    if IsGhostRecoveryLocked(CR.currentPlan, orderedNodes, snapshot) then
        return nil
    end
    local pos = snapshot.position
    local graph = (collapsed and collapsed.graph) or (CR.currentPlan and CR.currentPlan.graph) or nil
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    local head = orderedNodes[1]
    local headDist = MinNodeDistanceYards(head, pos)
    if head and head.kind == "objective" and head.questID then
        if CR.lastAreaRes and CR.lastAreaRes.mode == "in_area"
            and CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1] == head
        then
            headDist = 0
        else
            local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
            local useGraph = graph or (CR.currentPlan and CR.currentPlan.graph)
            if guid and guid.MinDistanceToQuestSpawns and (headDist == nil or headDist <= 450) then
                local liveDist = guid:MinDistanceToQuestSpawns(pos, head.questID, { head }, useGraph, pos.uiMapID, snapshot)
                if type(liveDist) == "number" and liveDist <= (guid.ENTERED_AREA_RADIUS or 115) then
                    headDist = 0
                end
            end
        end
    end
    local headIsPickup = head and head.kind == "pickup"
    local headFarEnough = headDist > self.PROXIMITY_HEAD_FAR_YARDS
    if not headFarEnough and headIsPickup then
        if headDist > 60 then
            headFarEnough = true
        elseif oracle and oracle.EstimateTravelSeconds then
            local hLoc = NodeLocation(head)
            if hLoc and oracle:EstimateTravelSeconds(pos, hLoc, snapshot) > 35 then
                headFarEnough = true
            end
        end
    end
    local sameHubUnderfootOnly = false
    if not headFarEnough then
        if head and (head.kind == "pickup" or head.kind == "turnin") and headDist >= 25 then
            sameHubUnderfootOnly = true
            headFarEnough = true
        else
            return nil
        end
    end

    local pinnedID = ResolvePinnedQuestID(snapshot, nil)
    local maxScan = math.min(12, #orderedNodes)
    local bestIdx = nil
    local bestDist = math.huge
    local guidProm = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance

    for i = 2, maxScan do
        local cand = orderedNodes[i]
        if cand and IsCandidateNodeReady(cand, collapsed, snapshot) then
            local blockedByPin = pinnedID and head and head.questID == pinnedID and cand.questID ~= pinnedID
            local overlapProtected = false
            if cand.kind == "objective" and headIsPickup and graph and head.questID then
                local hRec = graph.quests and graph.quests[head.questID]
                if hRec and self:ComputePickupObjectiveOverlap(hRec, cand, graph) ~= nil then
                    local hLoc = NodeLocation(head)
                    local maxPickSec = self.SYNERGY_MAX_PICKUP_TRAVEL_SEC or 120
                    local pickSec = (hLoc and oracle and oracle.EstimateTravelSeconds)
                        and oracle:EstimateTravelSeconds(pos, hLoc, snapshot)
                        or (headDist / 11.2)
                    if pickSec <= maxPickSec then
                        overlapProtected = true
                    end
                end
            end
            if not blockedByPin and not overlapProtected then
                local limit = nil
                local isActCand = snapshot and snapshot.activeQuests and cand.questID and snapshot.activeQuests[cand.questID] ~= nil
                if sameHubUnderfootOnly then
                    if cand.kind == "turnin" and not cand.isInteriorFinisher and not cand.isMissingFinisher then
                        limit = 20
                    elseif cand.kind == "pickup" and not isActCand then
                        local hasExplicitCap = snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
                        if not hasExplicitCap or snapshot.questLogCount < snapshot.questLogCap then
                            limit = 20
                        end
                    end
                elseif cand.kind == "objective" then
                    if isActCand then
                        limit = math.max(self.PROXIMITY_ON_TOP_AREA_YARDS or 105, (guidProm and guidProm.ENTERED_AREA_RADIUS) or 155)
                    else
                        limit = self.PROXIMITY_ON_TOP_AREA_YARDS
                    end
                elseif cand.kind == "turnin" and not cand.isInteriorFinisher and not cand.isMissingFinisher then
                    limit = self.PROXIMITY_ON_TOP_TURNIN_YARDS or self.PROXIMITY_ON_TOP_NPC_YARDS or 160
                elseif cand.kind == "pickup" and not isActCand then
                    local hasExplicitCap = snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
                    if not hasExplicitCap or snapshot.questLogCount < snapshot.questLogCap then
                        limit = self.PROXIMITY_ON_TOP_NPC_YARDS or 45
                    end
                end
                if limit then
                    local d = MinNodeDistanceYards(cand, pos)
                    if d > limit and d <= (limit + 250) and cand.kind == "objective" and isActCand
                        and guidProm and guidProm.MinDistanceToQuestSpawns and pos.uiMapID
                    then
                        local liveDist = guidProm:MinDistanceToQuestSpawns(pos, cand.questID, { cand }, graph, pos.uiMapID, snapshot)
                        if type(liveDist) == "number" and liveDist < d then
                            d = liveDist
                        end
                    end
                    if d <= limit and d < bestDist then
                        local crossZoneBlocked = false
                        local candLoc = NodeLocation(cand)
                        local effDist = d
                        if candLoc and oracle and type(oracle.EstimateMacroWalkYards) == "function" then
                            local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
                            local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
                            local liveSyncMacro = (CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true)
                            local macroOpts = { minYards = 35, timbermawBlocked = tmBlocked }
                            if liveSyncMacro then
                                macroOpts.maxExpansions = 600
                            end
                            local geoD = oracle:EstimateMacroWalkYards(pos, candLoc, snapshot, macroOpts)
                            if geoD == false then
                                crossZoneBlocked = true
                            elseif type(geoD) == "number" and geoD > effDist then
                                effDist = geoD
                            end
                            if effDist > limit then
                                crossZoneBlocked = true
                            end
                        else
                            local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
                            if candLoc and geoGraph and type(geoGraph.QueryDistance) == "function" then
                                local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
                                local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
                                local geoD = geoGraph:QueryDistance(pos, candLoc, { minYards = 35, timbermawBlocked = tmBlocked })
                                if type(geoD) == "number" and geoD > effDist then
                                    effDist = geoD
                                end
                                if effDist > limit then
                                    crossZoneBlocked = true
                                end
                            end
                        end
                        local net = CR.Navigation and CR.Navigation.TravelNetwork
                        if not crossZoneBlocked and candLoc and pos.uiMapID and candLoc.uiMapID and pos.uiMapID ~= candLoc.uiMapID
                            and net and type(net.EstimateGeodesicWalkYards) == "function"
                        then
                            local geoYards = net:EstimateGeodesicWalkYards(pos, candLoc, snapshot)
                            if geoYards == false or (type(geoYards) == "number" and geoYards > limit * 2.5) then
                                crossZoneBlocked = true
                            end
                        end
                        if not crossZoneBlocked and effDist > 35
                            and IsTurninHeldBackForHeadObjective(self, cand, candLoc, head, pos, graph, snapshot, oracle, effDist / 11.2, "walk", collapsed)
                        then
                            crossZoneBlocked = true
                        end
                        if not crossZoneBlocked and effDist < bestDist then
                            bestDist = effDist
                            bestIdx = i
                        end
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
    if CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle._activeTaxiOriginNodeID ~= nil then
        return false
    end
    if plan.proximityPromoted == true then
        return false
    end
    if IsGhostRecoveryLocked(plan, plan.orderedNodes, snapshot) then
        return false
    end
    local pinnedID = ResolvePinnedQuestID(snapshot, nil)
    if pinnedID and plan.orderedNodes[1] and plan.orderedNodes[1].questID == pinnedID then
        return false
    end
    local evalSnap = {
        position = pos,
        onTaxi = snapshot and snapshot.onTaxi or false,
        activeQuests = snapshot and snapshot.activeQuests or nil,
        reputations = snapshot and snapshot.reputations or nil,
    }
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("RouteSolver:ShouldTriggerProximityPromotion")
    local idx = self:FindProximityPromotedIndex(plan.orderedNodes, nil, evalSnap)
    if prof and t0 then
        prof:End("RouteSolver:ShouldTriggerProximityPromotion", t0, m0)
    end
    return idx ~= nil
end

--- Checks whether moving away from a planned hub flipped two-step travel cost so Step #2+ now saves >= 60s ahead of Step #1.
function RouteSolver:ShouldTriggerPriorityFlipReplan(plan, pos, snapshot, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes < 2 or not pos or (snapshot and snapshot.onTaxi) then
        return false
    end
    local effOra = oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    if effOra and effOra._activeTaxiOriginNodeID ~= nil then
        return false
    end
    if IsGhostRecoveryLocked(plan, plan.orderedNodes, snapshot) then
        return false
    end
    local head = plan.orderedNodes[1]
    if not head then
        return false
    end
    local pinnedID = ResolvePinnedQuestID(snapshot, nil)
    if pinnedID and head.questID == pinnedID then
        return false
    end
    if CR.lastAreaRes and CR.lastAreaRes.mode == "in_area" and head.kind == "objective" then
        return false
    end

    oracle = oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    if not oracle or type(oracle.EstimateTravelSeconds) ~= "function" then
        return false
    end

    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("RouteSolver:ShouldTriggerPriorityFlipReplan")
    local function finishProf()
        if prof and t0 then
            prof:End("RouteSolver:ShouldTriggerPriorityFlipReplan", t0, m0)
        end
    end

    local evalSnap = {}
    if type(snapshot) == "table" then
        for k, v in pairs(snapshot) do
            evalSnap[k] = v
        end
    end
    evalSnap.position = pos

    local graph = plan.graph
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local posInst = (wPos and wPos.instanceID) or (pos.instanceID ~= nil and pos.instanceID or 1)

    local headLoc
    if type(head.locations) == "table" and #head.locations == 1 and head.locations[1] then
        headLoc = head.locations[1]
    else
        headLoc = BestNodeLocation(head, pos, nil, oracle, evalSnap, graph) or NodeLocation(head)
    end
    if not headLoc then
        finishProf()
        return false
    end
    local wHead = (net and net.ToWorldPos and net:ToWorldPos(headLoc)) or headLoc
    local headInst = (wHead and wHead.instanceID) or (headLoc.instanceID ~= nil and headLoc.instanceID or 1)
    if headInst ~= posInst then
        finishProf()
        return false
    end

    local tHead = oracle:EstimateTravelSeconds(pos, headLoc, evalSnap)
    if type(tHead) ~= "number" or tHead < 60 then
        finishProf()
        return false
    end

    local maxScan = math.min(5, #plan.orderedNodes)
    for i = 2, maxScan do
        local cand = plan.orderedNodes[i]
        if cand and IsCandidateNodeReady(cand, nil, evalSnap) then
            local earlierSameQuest = false
            if cand.questID then
                for j = 1, i - 1 do
                    if plan.orderedNodes[j] and plan.orderedNodes[j].questID == cand.questID then
                        earlierSameQuest = true
                        break
                    end
                end
            end
            local overlapBlocked = false
            if not earlierSameQuest and cand.kind == "objective" and head.kind == "pickup" and graph and head.questID then
                local hRec = graph.quests and graph.quests[head.questID]
                if hRec and self:ComputePickupObjectiveOverlap(hRec, cand, graph) ~= nil then
                    overlapBlocked = true
                end
            end
            if not earlierSameQuest and not overlapBlocked then
                local candLoc
                if type(cand.locations) == "table" and #cand.locations == 1 and cand.locations[1] then
                    candLoc = cand.locations[1]
                else
                    candLoc = BestNodeLocation(cand, pos, nil, oracle, evalSnap, graph) or NodeLocation(cand)
                end
                if candLoc then
                    local wCand = (net and net.ToWorldPos and net:ToWorldPos(candLoc)) or candLoc
                    local candInst = (wCand and wCand.instanceID) or (candLoc.instanceID ~= nil and candLoc.instanceID or 1)
                    if candInst == posInst then
                        local tCand = oracle:EstimateTravelSeconds(pos, candLoc, evalSnap)
                        if type(tCand) == "number" and tCand <= (tHead - 35)
                            and not IsTurninHeldBackForHeadObjective(self, cand, candLoc, head, pos, graph, evalSnap, oracle, tHead, "walk")
                        then
                            local tHeadToCand = oracle:EstimateTravelSeconds(headLoc, candLoc, evalSnap)
                            if type(tHeadToCand) == "number" and (tHead + tHeadToCand - tCand) >= 60 then
                                local tCandToHead = oracle:EstimateTravelSeconds(candLoc, headLoc, evalSnap)
                                if type(tCandToHead) == "number"
                                    and ((tHead + tHeadToCand) - (tCand + tCandToHead)) >= 60
                                then
                                    finishProf()
                                    return true, i, cand.id
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    finishProf()
    return false
end

--- Finds an earlier-along-path ready turn-in within a 220y corridor of an active ground polyline (>= 500y long).
function RouteSolver:FindGroundPathEnRouteIndex(orderedNodes, smartPoints, snapshot, plan)
    if type(orderedNodes) ~= "table" or #orderedNodes < 2 or type(smartPoints) ~= "table" or #smartPoints < 2
        or (snapshot and snapshot.onTaxi)
    then
        return nil
    end
    if IsGhostRecoveryLocked(plan, orderedNodes, snapshot) then
        return nil
    end
    local head = orderedNodes[1]
    if not head then
        return nil
    end
    local pinnedID = ResolvePinnedQuestID(snapshot, nil)
    if pinnedID and head.questID == pinnedID then
        return nil
    end

    local p1 = smartPoints[1]
    if not p1 or type(p1.x) ~= "number" or type(p1.y) ~= "number" then
        return nil
    end
    local pathInst = p1.instanceID or 1
    local cumLen = { 0 }
    for k = 2, #smartPoints do
        local pk = smartPoints[k]
        local pp = smartPoints[k - 1]
        if not pk or type(pk.x) ~= "number" or type(pk.y) ~= "number" or (pk.instanceID or pathInst) ~= pathInst then
            return nil
        end
        local segLen = math.sqrt((pk.x - pp.x) ^ 2 + (pk.y - pp.y) ^ 2)
        cumLen[k] = cumLen[k - 1] + segLen
    end
    local totalLen = cumLen[#smartPoints]
    if totalLen < 500 then
        return nil
    end
    local endPt = smartPoints[#smartPoints]
    local graph = plan and plan.graph
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local oracle = CR.Navigation and CR.Navigation.TravelOracle

    local bestIdx, bestArc, bestPerp = nil, math.huge, math.huge
    local maxScan = math.min(8, #orderedNodes)
    for i = 2, maxScan do
        local cand = orderedNodes[i]
        if cand and cand.kind == "turnin" and not cand.isInteriorFinisher and not cand.isMissingFinisher
            and IsCandidateNodeReady(cand, nil, snapshot)
        then
            local earlierSameQuest = false
            if cand.questID then
                for j = 1, i - 1 do
                    if orderedNodes[j] and orderedNodes[j].questID == cand.questID then
                        earlierSameQuest = true
                        break
                    end
                end
            end
            if not earlierSameQuest then
                local candLoc = NodeLocation(cand)
                local wCand = candLoc and ((net and net.ToWorldPos and net:ToWorldPos(candLoc)) or candLoc) or nil
                if wCand and type(wCand.x) == "number" and type(wCand.y) == "number"
                    and (wCand.instanceID or 1) == pathInst
                    and not IsTurninHeldBackForHeadObjective(self, cand, candLoc, head, smartPoints[1], graph, snapshot, oracle)
                then
                    local distToEnd = math.sqrt((wCand.x - endPt.x) ^ 2 + (wCand.y - endPt.y) ^ 2)
                    if distToEnd >= 250 then
                        local minDistSq = math.huge
                        local minArc = math.huge
                        for k = 1, #smartPoints - 1 do
                            local a = smartPoints[k]
                            local b = smartPoints[k + 1]
                            local vx = b.x - a.x
                            local vy = b.y - a.y
                            local segSq = vx * vx + vy * vy
                            if segSq > 1e-6 then
                                local t = ((wCand.x - a.x) * vx + (wCand.y - a.y) * vy) / segSq
                                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                                local px = a.x + t * vx
                                local py = a.y + t * vy
                                local dSq = (wCand.x - px) ^ 2 + (wCand.y - py) ^ 2
                                if dSq < minDistSq then
                                    minDistSq = dSq
                                    minArc = cumLen[k] + t * math.sqrt(segSq)
                                end
                            end
                        end
                        local minDist = math.sqrt(minDistSq)
                        if minDist <= 220 and minArc <= (totalLen - 350) then
                            if minArc < bestArc - 1e-6 or (math.abs(minArc - bestArc) <= 1e-6 and minDist < bestPerp) then
                                bestIdx = i
                                bestArc = minArc
                                bestPerp = minDist
                            end
                        end
                    end
                end
            end
        end
    end
    return bestIdx
end

-- Builds reusable one-shot Hearthstone cooldown simulation state (nil when unbound/untracked)
local function BuildHearthSimContext(snapshot)
    if not snapshot then return nil end
    if not (snapshot.hearthBindPos or snapshot.hearthBindMapID) then
        return nil
    end
    if snapshot.hearthReady ~= true and type(snapshot.hearthCooldownRemaining) ~= "number" then
        return nil
    end
    local stepSnap = {}
    for k, v in pairs(snapshot) do
        stepSnap[k] = v
    end
    return {
        stepSnap = stepSnap,
        initReadyAt = snapshot.hearthReady and 0 or math.max(0, snapshot.hearthCooldownRemaining or math.huge),
        cooldownDuration = snapshot.hearthCooldownDuration or ((snapshot.flavor == "retail") and 1800 or 3600),
    }
end

local function ExtractLocTargetID(loc)
    if type(loc) ~= "table" then return nil end
    local id = loc.npcID or loc.objectID or loc.id
    if type(id) == "number" and id > 0 then
        return id
    end
    return nil
end

function RouteSolver:ComputePickupObjectiveOverlap(pickupQuestRec, objNode, graph)
    if not pickupQuestRec or not objNode or objNode.kind ~= "objective" or not pickupQuestRec.questID or pickupQuestRec.questID == objNode.questID then
        return nil, 0
    end
    if graph and graph.synergyBuilt == true and graph.GetPickupObjectiveSynergy then
        local kind, save = graph:GetPickupObjectiveSynergy(pickupQuestRec.questID, objNode)
        return kind, save or 0
    end
    local pObjs = pickupQuestRec.objectives
    if type(pObjs) ~= "table" or #pObjs == 0 then
        return nil, 0
    end

    local oRec = graph and graph.quests and objNode.questID and graph.quests[objNode.questID]
    local oLocs = {}
    local oIDs = {}
    local oItemIDs = {}
    if objNode.itemID then oItemIDs[objNode.itemID] = true end
    local oWork = objNode.estimatedWorkSeconds or 55

    local function addObjLocsAndIDs(locs, destLocs, destIDs)
        for _, l in ipairs(locs or {}) do
            if type(l) == "table" then
                destLocs[#destLocs + 1] = l
                local tid = ExtractLocTargetID(l)
                if tid then destIDs[tid] = true end
            end
        end
    end

    addObjLocsAndIDs(objNode.locations, oLocs, oIDs)
    if oRec and type(oRec.objectives) == "table" then
        local idxSet = nil
        if type(objNode.objectiveIndices) == "table" and #objNode.objectiveIndices > 0 then
            idxSet = {}
            for _, oi in ipairs(objNode.objectiveIndices) do idxSet[oi] = true end
        elseif objNode.objectiveIndex then
            idxSet = { [objNode.objectiveIndex] = true }
        end
        for i, ob in ipairs(oRec.objectives) do
            local oi = ob and (ob.index or i)
            if ob and (not idxSet or idxSet[oi]) then
                if ob.itemID then oItemIDs[ob.itemID] = true end
                addObjLocsAndIDs(ob.locations, oLocs, oIDs)
            end
        end
    end

    if #oLocs == 0 and next(oIDs) == nil then
        return nil, 0
    end

    local overlapRad = self.SYNERGY_OVERLAP_YARDS or 260
    local bestKind = nil
    local bestWorkSave = 0
    for _, pOb in ipairs(pObjs) do
        if type(pOb) == "table" then
            local pLocs = {}
            local pIDs = {}
            addObjLocsAndIDs(pOb.locations, pLocs, pIDs)
            local pWork = pOb.estimatedWorkSeconds or 55
            local sameMob = false
            local sameArea = false

            if next(pIDs) ~= nil and next(oIDs) ~= nil then
                for pid in pairs(pIDs) do
                    if oIDs[pid] then
                        sameMob = true
                        break
                    end
                end
            end

            if not sameMob and pOb.itemID and oItemIDs[pOb.itemID] then
                for _, pl in ipairs(pLocs) do
                    for _, ol in ipairs(oLocs) do
                        if LocationPairDistance(pl, ol) <= 450 then
                            sameMob = true
                            break
                        end
                    end
                    if sameMob then break end
                end
            end

            if not sameMob and #pLocs > 0 and #oLocs > 0 then
                for _, pl in ipairs(pLocs) do
                    for _, ol in ipairs(oLocs) do
                        if LocationPairDistance(pl, ol) <= overlapRad then
                            sameArea = true
                            break
                        end
                    end
                    if sameArea then break end
                end
            end

            if sameMob then
                local save = math.max(30, math.min(90, math.min(oWork, pWork) * 0.85))
                if bestKind ~= "same_mob" or save > bestWorkSave then
                    bestKind = "same_mob"
                    bestWorkSave = save
                end
            elseif sameArea and bestKind ~= "same_mob" then
                local save = math.max(22, math.min(70, math.min(oWork, pWork) * 0.60))
                if save > bestWorkSave then
                    bestKind = "same_area"
                    bestWorkSave = save
                end
            end
        end
    end

    return bestKind, bestWorkSave
end

local function LocationsShareHubOrNPC(locA, locB, radius)
    if not locA or not locB then
        return false, false
    end
    local idA = type(locA.npcID) == "number" and locA.npcID > 0 and locA.npcID or nil
    local idB = type(locB.npcID) == "number" and locB.npcID > 0 and locB.npcID or nil
    local d = LocationPairDistance(locA, locB)
    local isSameNPC = (idA ~= nil and idB ~= nil and idA == idB) or (d <= 25)
    if isSameNPC then
        return true, true
    end
    local rad = radius or RouteSolver.HUB_BATCH_RADIUS_YARDS or 85
    return d <= rad, false
end

local function NodesShareHubOrNPC(nodeA, locA, nodeB, locB, radius)
    local matched, sameNPC = LocationsShareHubOrNPC(locA, locB, radius)
    if sameNPC then
        return true, true
    end
    if nodeA and nodeB and type(nodeA.locations) == "table" and type(nodeB.locations) == "table" then
        for _, la in ipairs(nodeA.locations) do
            if type(la) == "table" and type(la.npcID) == "number" and la.npcID > 0 then
                for _, lb in ipairs(nodeB.locations) do
                    if type(lb) == "table" and lb.npcID == la.npcID then
                        return true, true
                    end
                end
            end
        end
    end
    if matched then
        return true, false
    end
    return false, false
end

local function IsQuestCompletedForUnlock(qID, doneNodes, snapshot, extraDoneQID)
    if qID == extraDoneQID then
        return true
    end
    if snapshot and snapshot.completedQuests and snapshot.completedQuests[qID] == true then
        return true
    end
    if doneNodes and doneNodes["turnin:" .. tostring(qID)] == true then
        return true
    end
    if CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.IsQuestCompleted
        and CR.Compat.QuestAPI:IsQuestCompleted(qID)
    then
        return true
    end
    return false
end

local function IsQuestNewlyUnlockedByTurnin(uRec, turninQuestID, doneNodes, snapshot, extraDoneQID, tRec)
    if not uRec or not turninQuestID then
        return false
    end
    local hasAll = type(uRec.prereqAll) == "table" and #uRec.prereqAll > 0
    local inAll = false
    if hasAll then
        for _, pID in ipairs(uRec.prereqAll) do
            if pID == turninQuestID then
                inAll = true
            elseif not IsQuestCompletedForUnlock(pID, doneNodes, snapshot, extraDoneQID) then
                return false
            end
        end
    end
    if inAll then
        return true
    end
    if type(uRec.prereqAny) == "table" and #uRec.prereqAny > 0 then
        local inAny = false
        local otherDone = false
        for _, pID in ipairs(uRec.prereqAny) do
            if pID == turninQuestID then
                inAny = true
            elseif IsQuestCompletedForUnlock(pID, doneNodes, snapshot, extraDoneQID) then
                otherDone = true
            end
        end
        if inAny and not otherDone then
            return true
        end
    end
    if uRec.parentQuestID == turninQuestID then
        return true
    end
    if tRec and tRec.nextQuestID == uRec.questID and not inAll then
        return true
    end
    return false
end

function RouteSolver:GetImmediateTurninUnlocks(turninQuestID, turninLoc, graph, doneNodes, snapshot, collapsed)
    if not turninQuestID or not graph or not graph.quests then
        return {}
    end
    local hubRad = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 120)
    local visited = { [turninQuestID] = true }
    local results = {}
    local act = snapshot and snapshot.activeQuests
    local comp = snapshot and snapshot.completedQuests
    local sqLook, snLook, saqLook
    if CR.Config and CR.Config.GetSkippedLookup then
        sqLook, snLook, saqLook = CR.Config:GetSkippedLookup(act)
    end
    local reps = snapshot and snapshot.reputations

    local queue = { { qID = turninQuestID, loc = turninLoc, hops = 0 } }
    local head = 1
    while head <= #queue do
        local curr = queue[head]
        head = head + 1
        local currRec = graph.quests[curr.qID]
        local candidateIDs = {}
        local seenCand = {}

        for _, cid in ipairs((graph.unlocks and graph.unlocks[curr.qID]) or {}) do
            if not seenCand[cid] then
                seenCand[cid] = "edge"
                candidateIDs[#candidateIDs + 1] = cid
            end
        end
        if currRec and type(currRec.nextQuestID) == "number" and currRec.nextQuestID > 0 and not seenCand[currRec.nextQuestID] then
            seenCand[currRec.nextQuestID] = "edge"
            candidateIDs[#candidateIDs + 1] = currRec.nextQuestID
        end

        if curr.hops == 0 and collapsed and collapsed.unlockByFaction and currRec then
            local factionsEarned = {}
            for _, repEntry in ipairs(currRec.rewardRep or {}) do
                if type(repEntry) == "table" and type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 then
                    factionsEarned[repEntry.factionID] = true
                end
            end
            for fID, uqList in pairs(collapsed.unlockByFaction) do
                for _, uqID in ipairs(uqList or {}) do
                    if uqID == curr.qID then
                        factionsEarned[fID] = true
                        break
                    end
                end
            end
            if next(factionsEarned) ~= nil then
                local factionKeys = SortedNumericKeys(factionsEarned)
                for _, fID in ipairs(factionKeys) do
                    local alreadyRepUnlocked = false
                    for _, uqID in ipairs(collapsed.unlockByFaction[fID] or {}) do
                        if uqID ~= curr.qID and IsQuestCompletedForUnlock(uqID, doneNodes, snapshot, nil) then
                            alreadyRepUnlocked = true
                            break
                        end
                    end
                    if not alreadyRepUnlocked then
                        local sortedQIDs = graph._sortedQuestIDs
                        if not sortedQIDs then
                            sortedQIDs = SortedNumericKeys(graph.quests)
                            graph._sortedQuestIDs = sortedQIDs
                        end
                        for _, uqID in ipairs(sortedQIDs) do
                            local uRec = graph.quests[uqID]
                            if uRec and uRec.minRep and uRec.minRep.factionID == fID
                                and ((reps and reps[fID]) or 0) < (uRec.minRep.standing or 0)
                                and not seenCand[uqID]
                            then
                                seenCand[uqID] = "rep"
                                candidateIDs[#candidateIDs + 1] = uqID
                            end
                        end
                    end
                end
            end
        end

        local extraDone = (curr.hops > 0) and curr.qID or nil
        for _, childQID in ipairs(candidateIDs) do
            if not visited[childQID]
                and not (act and act[childQID] ~= nil)
                and not (comp and comp[childQID] == true)
                and not (doneNodes and (doneNodes["pickup:" .. tostring(childQID)] or doneNodes["turnin:" .. tostring(childQID)]))
                and not (sqLook and sqLook[childQID] == true)
                and not (saqLook and saqLook[childQID] == true)
                and not (snLook and snLook["pickup:" .. tostring(childQID)] == true)
            then
                local childRec = graph.quests[childQID]
                local stateOK = true
                if collapsed and collapsed.nodeStates then
                    local pSt = collapsed.nodeStates["pickup:" .. tostring(childQID)]
                    local tSt = collapsed.nodeStates["turnin:" .. tostring(childQID)]
                    if (pSt and pSt.suppressed) or (pSt == nil and tSt == nil) then
                        stateOK = false
                    end
                end
                local unlockOK = false
                if stateOK and childRec then
                    if seenCand[childQID] == "rep" then
                        unlockOK = true
                    else
                        unlockOK = IsQuestNewlyUnlockedByTurnin(childRec, curr.qID, doneNodes, snapshot, extraDone, currRec)
                    end
                end
                if unlockOK then
                    local pickNode = graph.nodes and graph.nodes["pickup:" .. tostring(childQID)]
                    local uStartLoc = (childRec.starters and childRec.starters[1])
                        or (pickNode and pickNode.locations and pickNode.locations[1])
                    local atHub = (curr.loc == nil and uStartLoc == nil)
                        or LocationsShareHubOrNPC(curr.loc, uStartLoc, hubRad)
                    if atHub then
                        visited[childQID] = true
                        local objs = childRec.objectives
                        local hasZeroObjs = (type(objs) ~= "table" or #objs == 0)
                        local uFinLoc = childRec.finishers and childRec.finishers[1]
                        local finAtHub = hasZeroObjs and uFinLoc and LocationsShareHubOrNPC(turninLoc or curr.loc, uFinLoc, hubRad)
                        if finAtHub and curr.hops == 0 then
                            queue[#queue + 1] = { qID = childQID, loc = uFinLoc, hops = 1 }
                        else
                            results[#results + 1] = {
                                questID = childQID,
                                rec = childRec,
                                startLoc = uStartLoc,
                                hops = curr.hops + 1,
                            }
                        end
                    end
                end
            end
        end
    end

    return results
end

function RouteSolver:EvaluateTurninUnlockSynergy(turninNode, turninLoc, fieldNodes, curPos, graph, doneNodes, snapshot, collapsed, oracle, evalSnap, noHearthSnap, travelSec, travelMode)
    if not turninNode or not turninNode.questID or not turninLoc or not graph or type(fieldNodes) ~= "table" or #fieldNodes == 0 then
        return nil
    end
    local unlocks = self:GetImmediateTurninUnlocks(turninNode.questID, turninLoc, graph, doneNodes, snapshot, collapsed)
    if #unlocks == 0 then
        return nil
    end

    local function est(a, b, s)
        if not a or not b then return math.huge end
        if oracle and oracle.EstimateTravelSeconds then
            return oracle:EstimateTravelSeconds(a, b, s) or (LocationPairDistance(a, b) / 11.2)
        end
        return LocationPairDistance(a, b) / 11.2
    end

    local tripSnap = evalSnap
    if travelMode == "hearth" then
        if noHearthSnap then
            tripSnap = noHearthSnap
        elseif type(evalSnap) == "table" then
            tripSnap = {}
            for k, v in pairs(evalSnap) do tripSnap[k] = v end
            tripSnap.hearthReady = false
        end
    end

    local hubRad = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 120)
    local totalWorkSave = 0
    local maxSavedTrip = 0
    local minEarlyDetour = math.huge
    local bestKind = nil
    local matchedCount = 0

    for _, u in ipairs(unlocks) do
        local uRec = u.rec
        local bestUOvKind, bestUWorkSave, bestUWLoc, bestUTW, bestUDetour = nil, 0, nil, nil, math.huge
        for _, w in ipairs(fieldNodes) do
            if w and w.kind == "objective" and w.questID ~= u.questID then
                local ovKind, wSave = self:ComputePickupObjectiveOverlap(uRec, w, graph)
                local wLoc = BestNodeLocation(w, curPos, turninLoc, oracle, evalSnap, graph) or NodeLocation(w)
                if not ovKind and wLoc and (type(uRec.objectives) ~= "table" or #uRec.objectives == 0) then
                    local uFin = uRec.finishers and uRec.finishers[1]
                    if uFin and LocationPairDistance(uFin, wLoc) <= (self.SYNERGY_OVERLAP_YARDS or 260) then
                        ovKind = "same_area"
                        wSave = 12
                    end
                end
                if ovKind and wLoc and (wLoc.uiMapID == nil or turninLoc.uiMapID == nil or wLoc.uiMapID == turninLoc.uiMapID) then
                    local tCurW = curPos and est(curPos, wLoc, evalSnap) or 0
                    local tTW = est(turninLoc, wLoc, tripSnap)
                    local tCurT = travelSec or (curPos and est(curPos, turninLoc, evalSnap) or 0)
                    local outbound = (travelMode == "hearth") and tTW or tCurT
                    local detour = math.max(0, (outbound + tTW) - tCurW) + (u.hops > 1 and 14 or 10)
                    if not bestUOvKind or wSave > bestUWorkSave or (wSave == bestUWorkSave and detour < bestUDetour) then
                        bestUOvKind = ovKind
                        bestUWorkSave = wSave
                        bestUWLoc = wLoc
                        bestUTW = tTW
                        bestUDetour = detour
                    end
                end
            end
        end

        if bestUOvKind and bestUWLoc then
            matchedCount = matchedCount + 1
            totalWorkSave = totalWorkSave + bestUWorkSave
            if bestUDetour < minEarlyDetour then
                minEarlyDetour = bestUDetour
            end
            if bestUOvKind == "same_mob" or not bestKind then
                bestKind = bestUOvKind
            end

            local uFinLoc = uRec.finishers and uRec.finishers[1]
            local uObjLoc = (uRec.objectives and uRec.objectives[1] and uRec.objectives[1].locations and uRec.objectives[1].locations[1])
                or uFinLoc
                or bestUWLoc
            local tHubU = est(turninLoc, uObjLoc, tripSnap)
            if tHubU == math.huge then tHubU = bestUTW end
            local uReturnsToHub = uFinLoc and LocationsShareHubOrNPC(turninLoc, uFinLoc, hubRad)
            local savedTrip = tHubU
            if uReturnsToHub then
                local tBack = est(uObjLoc, uFinLoc, tripSnap)
                if tBack < math.huge then
                    savedTrip = savedTrip + tBack
                end
            end
            if savedTrip > maxSavedTrip then
                maxSavedTrip = savedTrip
            end
        end
    end

    if matchedCount == 0 or minEarlyDetour == math.huge then
        return nil
    end
    local netSavings = (maxSavedTrip + totalWorkSave) - minEarlyDetour
    return {
        hasSynergy = netSavings > 12,
        netSavings = netSavings,
        bestKind = bestKind,
        unlockedCount = matchedCount,
    }
end

function RouteSolver:EvaluateSameHubTurninHoldback(turninNode, turninLoc, curPos, candidateNodes, remainingTurninByQuest, remainingNonTurninCount, graph, doneNodes, snapshot, collapsed, oracle, evalSnap, noHearthSnap, travelSec, travelMode, opts)
    if not turninNode or turninNode.kind ~= "turnin" or not turninLoc or not curPos or not graph then
        return 0, 0, false
    end
    if opts and (opts.isTurninAll == true or opts.capBlockedPickupNearby == true) then
        return 0, 0, false
    end
    if travelMode ~= "hearth" and ((travelSec and travelSec <= 2.5) or LocationPairDistance(curPos, turninLoc) <= 30) then
        return 0, 0, false
    end
    if type(candidateNodes) ~= "table" or #candidateNodes == 0 then
        return 0, 0, false
    end

    local function est(a, b, s)
        if not a or not b then return math.huge end
        if oracle and oracle.EstimateTravelSeconds then
            return oracle:EstimateTravelSeconds(a, b, s) or (LocationPairDistance(a, b) / 11.2)
        end
        return LocationPairDistance(a, b) / 11.2
    end

    local tripSnap = evalSnap
    if travelMode == "hearth" then
        if noHearthSnap then
            tripSnap = noHearthSnap
        elseif type(evalSnap) == "table" then
            tripSnap = {}
            for k, v in pairs(evalSnap) do tripSnap[k] = v end
            tripSnap.hearthReady = false
        end
    end

    local hubRadius = self.HUB_BATCH_RADIUS_YARDS or 85
    local cmProg = CR.Solver and CR.Solver.CostModel
    local act = snapshot and snapshot.activeQuests
    local hasExplicitCap = snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
    local canAcceptPickup = (not hasExplicitCap or snapshot.questLogCount < snapshot.questLogCap)
        and not (snapshot and type(snapshot.freeLogSlots) == "number" and snapshot.freeLogSlots <= 0)
    local localActiveFieldNodes = {}
    local sameHubSiblings = {}
    local multiObjScopeOk = {}

    for _, w in ipairs(candidateNodes) do
        if w and w ~= turninNode and w.kind == "objective" and w.questID and w.questID ~= turninNode.questID then
            local isActive = (act and act[w.questID] ~= nil) or (doneNodes and doneNodes["pickup:" .. tostring(w.questID)] == true)
            if isActive and IsNodeSatisfied(w, doneNodes, graph, snapshot, collapsed) then
                local wLoc = BestNodeLocation(w, curPos, turninLoc, oracle, evalSnap, graph) or NodeLocation(w)
                if wLoc and (turninLoc.uiMapID == nil or wLoc.uiMapID == nil or wLoc.uiMapID == turninLoc.uiMapID) then
                    local dCurW = LocationPairDistance(curPos, wLoc)
                    if dCurW <= 2600 then
                        localActiveFieldNodes[#localActiveFieldNodes + 1] = w
                    end
                    local wTurnin = (remainingTurninByQuest and remainingTurninByQuest[w.questID])
                        or (graph.nodes and graph.nodes["turnin:" .. tostring(w.questID)])
                    local wRemSteps = (remainingNonTurninCount and remainingNonTurninCount[w.questID]) or 1
                    local wTurnLoc = wTurnin and (BestNodeLocation(wTurnin, turninLoc, nil, oracle, evalSnap, graph) or NodeLocation(wTurnin))
                    local sameHub, sameNPC = false, false
                    if wTurnin and wTurnLoc and wRemSteps <= 6 then
                        sameHub, sameNPC = NodesShareHubOrNPC(turninNode, turninLoc, wTurnin, wTurnLoc, hubRadius)
                    end
                    if sameHub then
                        local scopeOK = multiObjScopeOk[w.questID]
                        if scopeOK == nil then
                            scopeOK = true
                            local wRec = graph.quests and graph.quests[w.questID]
                            local qInfo = act and act[w.questID]
                            if wRec and type(wRec.objectives) == "table" and #wRec.objectives >= 2 then
                                for oi, ob in ipairs(wRec.objectives) do
                                    local st = qInfo and qInfo.objectives and qInfo.objectives[oi]
                                    local objDone = (st and st.finished == true)
                                        or (doneNodes and doneNodes["obj:" .. tostring(w.questID) .. ":" .. tostring(ob.index or oi)] == true)
                                    if not objDone then
                                        local ol = ob.locations and ob.locations[1]
                                        if ol then
                                            if (turninLoc.uiMapID and ol.uiMapID and ol.uiMapID ~= turninLoc.uiMapID)
                                                or LocationPairDistance(turninLoc, ol) > 1400
                                            then
                                                scopeOK = false
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                            multiObjScopeOk[w.questID] = scopeOK
                        end
                        if scopeOK then
                            local effProg = 0
                            if cmProg and cmProg.ComputeNodeProgress then
                                local p, qProg = cmProg:ComputeNodeProgress(w, collapsed, snapshot)
                                effProg = math.max(p or 0, (qProg or 0) * 0.85)
                            end
                            local maxFieldYards = (travelMode == "hearth" and effProg >= 0.5)
                                and 2600
                                or ((self.HUB_HOLDBACK_MAX_FIELD_SEC or 120) * 14)
                            local maxFieldSec = (travelMode == "hearth" and effProg >= 0.5)
                                and 180
                                or (self.HUB_HOLDBACK_MAX_FIELD_SEC or 120)
                            if dCurW == math.huge or dCurW <= maxFieldYards then
                                local tCurW = est(curPos, wLoc, evalSnap)
                                if tCurW <= maxFieldSec then
                                    local tTW = est(turninLoc, wLoc, tripSnap)
                                    local outbound = (travelMode == "hearth") and tTW or (travelSec or est(curPos, turninLoc, evalSnap))
                                    local travelWaste = (outbound + tTW) - tCurW
                                    local minWaste = (travelMode == "hearth") and 12 or 5
                                    if travelWaste >= minWaste then
                                        sameHubSiblings[#sameHubSiblings + 1] = {
                                            node = w,
                                            loc = wLoc,
                                            sameNPC = sameNPC,
                                            tCurW = tCurW,
                                            tTW = tTW,
                                            travelWaste = travelWaste,
                                        }
                                    end
                                end
                            end
                        end
                    end
                end
            end
        elseif canAcceptPickup and w and w ~= turninNode and w.kind == "pickup" and w.questID and w.questID ~= turninNode.questID then
            if not (act and act[w.questID] ~= nil)
                and not (doneNodes and doneNodes[w.id] == true)
                and IsNodeSatisfied(w, doneNodes, graph, snapshot, collapsed)
            then
                local wLoc = NodeLocation(w)
                if wLoc and (turninLoc.uiMapID == nil or wLoc.uiMapID == nil or wLoc.uiMapID == turninLoc.uiMapID)
                    and not NodesShareHubOrNPC(turninNode, turninLoc, w, wLoc, hubRadius)
                then
                    local dCurW = LocationPairDistance(curPos, wLoc)
                    if dCurW <= 950 then
                        local wRec = graph.quests and graph.quests[w.questID]
                        local wTurnin = graph.nodes and graph.nodes["turnin:" .. tostring(w.questID)]
                        local wTurnLoc = wTurnin and NodeLocation(wTurnin)
                        local scopeOK = true
                        local hasLocalObj = false
                        if wRec and type(wRec.objectives) == "table" then
                            for _, ob in ipairs(wRec.objectives) do
                                local ol = ob and ob.locations and ob.locations[1]
                                if ol then
                                    if (turninLoc.uiMapID and ol.uiMapID and ol.uiMapID ~= turninLoc.uiMapID)
                                        or LocationPairDistance(turninLoc, ol) > 1400
                                        or LocationPairDistance(wLoc, ol) > 1200
                                    then
                                        scopeOK = false
                                        break
                                    end
                                    if LocationPairDistance(wLoc, ol) <= 900 then
                                        hasLocalObj = true
                                    end
                                end
                            end
                        end
                        local sameHubReturn = false
                        if scopeOK and wTurnin and wTurnLoc then
                            if NodesShareHubOrNPC(turninNode, turninLoc, wTurnin, wTurnLoc, hubRadius) then
                                sameHubReturn = true
                            elseif (turninLoc.uiMapID == nil or wTurnLoc.uiMapID == nil or wTurnLoc.uiMapID == turninLoc.uiMapID)
                                and LocationPairDistance(wLoc, wTurnLoc) <= 1200
                                and hasLocalObj
                            then
                                sameHubReturn = true
                            end
                        end
                        if scopeOK and sameHubReturn then
                            local tCurW = est(curPos, wLoc, evalSnap)
                            if tCurW <= 85 then
                                local tTW = est(turninLoc, wLoc, tripSnap)
                                local outbound = (travelMode == "hearth") and tTW or (travelSec or est(curPos, turninLoc, evalSnap))
                                local travelWaste = (outbound + tTW) - tCurW
                                local minWaste = (travelMode == "hearth") and 25 or 20
                                if tCurW < tTW and travelWaste >= minWaste then
                                    sameHubSiblings[#sameHubSiblings + 1] = {
                                        node = w,
                                        loc = wLoc,
                                        sameNPC = false,
                                        isFieldPickup = true,
                                        tCurW = tCurW,
                                        tTW = tTW,
                                        travelWaste = travelWaste,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if #sameHubSiblings == 0 then
        return 0, 0, false
    end

    local syn = self:EvaluateTurninUnlockSynergy(
        turninNode, turninLoc, localActiveFieldNodes, curPos,
        graph, doneNodes, snapshot, collapsed, oracle, evalSnap, noHearthSnap, travelSec, travelMode
    )
    if syn and syn.hasSynergy then
        return 0, -math.min(55, syn.netSavings), false
    end

    local bestPen = 0
    local maxPen = (travelMode == "hearth") and 145 or 115
    for _, sib in ipairs(sameHubSiblings) do
        local pen
        if sib.isFieldPickup then
            pen = math.min(maxPen, math.min(95, sib.travelWaste * 0.85 + 18))
        else
            local npcStopFriction = sib.sameNPC and 14 or 8
            pen = math.min(maxPen, sib.tTW + 16 + npcStopFriction)
        end
        if pen > bestPen then
            bestPen = pen
        end
    end
    return bestPen, 0, (bestPen > 0)
end

local function EffectiveNodeWorkSeconds(node, collapsed, snapshot)
    if not node then return 6 end
    local st = collapsed and collapsed.nodeStates and node.id and collapsed.nodeStates[node.id]
    if st and type(st.remainingWorkSeconds) == "number" then
        return st.remainingWorkSeconds
    end
    if node.kind == "objective" then
        local cm = CR.Solver and CR.Solver.CostModel
        if cm and cm.ComputeNodeProgress then
            local _, _, rem = cm:ComputeNodeProgress(node, collapsed, snapshot)
            if type(rem) == "number" then
                return rem
            end
        end
    end
    return node.estimatedWorkSeconds or 6
end

function RouteSolver:PolishOrderWithSOP(orderedNodes, startPos, collapsed, snapshot, oracle, maybeYield, opts)
    local limit = math.min(#orderedNodes, (opts and opts.windowLimit) or self.SOP_WINDOW_LIMIT or 14)
    if limit < 3 or not oracle then
        return orderedNodes
    end
    local graph = collapsed and collapsed.graph
    if not graph then
        return orderedNodes
    end

    local hasExplicitCap = (snapshot and (snapshot.questLogCap ~= nil or snapshot.questLogCount ~= nil)) or false
    local initLog = (snapshot and snapshot.questLogCount) or 0
    local logCap = (snapshot and snapshot.questLogCap) or 40

    local function checkSequenceValid(seq, checkCap)
        local simDone = {}
        local simLog = initLog
        for idx = 1, limit do
            if maybeYield and (idx % 4 == 0) then maybeYield() end
            local n = seq[idx]
            if not IsNodeSatisfied(n, simDone, graph, snapshot, collapsed) then
                return false
            end
            if checkCap then
                local delta = QuestLogDelta(n, graph, snapshot)
                if delta > 0 and (simLog + delta) > logCap then
                    return false
                end
                simLog = math.max(0, simLog + delta)
            end
            simDone[n.id] = true
        end
        return true
    end

    local enforceCap = hasExplicitCap and checkSequenceValid(orderedNodes, true)
    local function isPrefixPrecedenceValid(seq)
        return checkSequenceValid(seq, enforceCap)
    end

    local hsCtx = BuildHearthSimContext(snapshot)
    local noHearthSnapSOP = nil
    if hsCtx then
        noHearthSnapSOP = {}
        for sk, sv in pairs(snapshot) do noHearthSnapSOP[sk] = sv end
        noHearthSnapSOP.hearthReady = false
    end
    local hsHubGuard = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 260)
    local boundaryNext = orderedNodes[limit + 1]
    local workMemo = {}
    local travelMemo1, travelMemo2 = {}, {}
    local modeMemo1, modeMemo2 = {}, {}
    local hubShareMemo = {}
    local hubFarMemo = {}
    local overlapMemo = {}
    local hubSweepR = self.HUB_SWEEP_RADIUS_YARDS or 195
    local function getWorkSec(n)
        local v = workMemo[n]
        if v == nil then
            v = EffectiveNodeWorkSeconds(n, collapsed, snapshot)
            workMemo[n] = v
        end
        return v
    end
    local function estTravelFast(cPos, loc, evalSnap)
        local isHR = (evalSnap and evalSnap.hearthReady == true) or false
        local tm = isHR and travelMemo1 or travelMemo2
        local mm = isHR and modeMemo1 or modeMemo2
        local row = tm[cPos]
        if row then
            local tv = row[loc]
            if tv ~= nil then
                return tv, mm[cPos][loc]
            end
        else
            row = {}
            tm[cPos] = row
            mm[cPos] = {}
        end
        local t, mode = oracle:EstimateTravelSeconds(cPos, loc, evalSnap)
        row[loc] = t
        mm[cPos][loc] = mode
        return t, mode
    end
    local function shareHubFast(a, b)
        local row = hubShareMemo[a]
        if row then
            local v = row[b]
            if v ~= nil then return v end
        else
            row = {}
            hubShareMemo[a] = row
        end
        local v = LocationsShareHubOrNPC(a, b, 150)
        row[b] = v
        return v
    end
    local function farHubFast(a, b)
        local row = hubFarMemo[a]
        if row then
            local v = row[b]
            if v ~= nil then return v end
        else
            row = {}
            hubFarMemo[a] = row
        end
        local v = LocationPairDistance(a, b) > hubSweepR
        row[b] = v
        return v
    end
    local function overlapFast(pQID, n)
        local row = overlapMemo[pQID]
        if row then
            local v = row[n]
            if v ~= nil then return v end
        else
            row = {}
            overlapMemo[pQID] = row
        end
        local ovKind, wSave = self:ComputePickupObjectiveOverlap(graph.quests[pQID], n, graph)
        local v = (ovKind and wSave > 0) and wSave or 0
        row[n] = v
        return v
    end
    local nodeLocSimple = {}
    for k = 1, limit do
        local nk = orderedNodes[k]
        if nk then nodeLocSimple[nk] = NodeLocation(nk) or false end
    end
    if boundaryNext then nodeLocSimple[boundaryNext] = NodeLocation(boundaryNext) or false end
    local pickupPosScratch = {}
    local hubVisitsScratch = {}
    local visitedTurninScratch = {}

    local function evaluatePrefixCost(seq)
        for pk in pairs(pickupPosScratch) do pickupPosScratch[pk] = nil end
        local hasSeqPickups = false
        for idx = 1, limit do
            if maybeYield and (idx % 4 == 0) then maybeYield() end
            local n = seq[idx]
            if n and n.kind == "pickup" and n.questID then
                pickupPosScratch[n.questID] = idx
                hasSeqPickups = true
            end
        end

        local total = 0
        local doubleFarmPenalty = 0
        local hubRevisitPenalty = 0
        local cPos = startPos
        local simElapsed = 0
        local simHearthUsed = false
        local simReadyAt = hsCtx and hsCtx.initReadyAt or nil
        for h = #hubVisitsScratch, 1, -1 do hubVisitsScratch[h] = nil end
        if startPos then
            for k = 1, limit do
                local sk = seq[k]
                if sk and (sk.kind == "pickup" or sk.kind == "turnin") then
                    local sLoc = nodeLocSimple[sk]
                    if sLoc and LocationsShareHubOrNPC(startPos, sLoc, 110) then
                        hubVisitsScratch[1] = { idx = 0, node = { kind = "hub_origin" }, loc = startPos }
                        break
                    end
                end
            end
        end
        for vk in pairs(visitedTurninScratch) do visitedTurninScratch[vk] = nil end
        for idx = 1, limit do
            if maybeYield and (idx % 4 == 0) then maybeYield() end
            local n = seq[idx]
            local nextNode = (idx < limit) and seq[idx + 1] or boundaryNext
            local nextHint = nextNode and (nodeLocSimple[nextNode] or nil) or nil
            local loc = BestNodeLocation(n, cPos, nextHint, oracle, snapshot, graph) or cPos
            local evalSnap = snapshot
            if hsCtx then
                hsCtx.stepSnap.hearthReady = (not simHearthUsed) and (simElapsed >= simReadyAt)
                evalSnap = hsCtx.stepSnap
            end
            local t, mode = estTravelFast(cPos, loc, evalSnap)
            if hsCtx and mode == "hearth" then
                simHearthUsed = true
                simReadyAt = simElapsed + hsCtx.cooldownDuration
                if cPos and loc and cPos.uiMapID ~= nil then
                    local innPos = (snapshot and snapshot.hearthBindPos) or loc
                    if innPos and innPos.uiMapID == cPos.uiMapID then
                        local maxPen, maxOpp, sumOppLoss, blocked = 0, 0, 0, false
                        local tripSnap = noHearthSnapSOP or evalSnap
                        local activeQ = snapshot and snapshot.activeQuests
                        local lastLater = boundaryNext and (limit + 1) or limit
                        for lk = idx + 1, lastLater do
                            if maybeYield and (lk % 8 == 0) then maybeYield() end
                            local other = (lk <= limit) and seq[lk] or boundaryNext
                            if other and other.questID then
                                local isObj = (other.kind == "objective")
                                local isReadyT = (other.kind == "turnin" and activeQ and activeQ[other.questID] and activeQ[other.questID].isComplete == true)
                                if isObj or isReadyT then
                                    local oLocBefore = nodeLocSimple[other]
                                    if oLocBefore == false then oLocBefore = nil end
                                    if not oLocBefore then
                                        oLocBefore = BestNodeLocation(other, cPos, nil, oracle, tripSnap, graph)
                                    end
                                    local oLocAfter = BestNodeLocation(other, loc, nil, oracle, tripSnap, graph) or oLocBefore
                                    if oLocBefore and oLocAfter and oLocAfter.uiMapID == innPos.uiMapID and LocationPairDistance(oLocAfter, innPos) > hsHubGuard then
                                        local tOut = estTravelFast(innPos, oLocAfter, tripSnap) or 0
                                        local tBack = estTravelFast(oLocAfter, loc, tripSnap) or 0
                                        local tDirect = estTravelFast(cPos, oLocBefore, tripSnap) or 0
                                        local oppLoss = (tOut + tBack) - tDirect
                                        if oppLoss > 20 or isReadyT then
                                            blocked = true
                                            local baseP = isReadyT and ((snapshot and snapshot.flavor == "retail") and 55 or 95)
                                                or ((snapshot and snapshot.flavor == "retail") and 35 or 65)
                                            local proxBonus = (tDirect <= 55 and oppLoss >= 60) and math.min(260, tOut) or 0
                                            local rawPen = math.max(baseP, oppLoss + proxBonus)
                                            local posOpp = (oppLoss > 0) and oppLoss or 0
                                            sumOppLoss = sumOppLoss + posOpp
                                            if rawPen > maxPen then
                                                maxPen = rawPen
                                                maxOpp = posOpp
                                            end
                                        end
                                    end
                                end
                            end
                        end
                        if blocked then
                            local extraOppSum = math.max(0, sumOppLoss - maxOpp)
                            total = total + math.min(900, maxPen + math.min(240, 0.35 * extraOppSum))
                        end
                    end
                end
            end
            local workSec = getWorkSec(n)
            if hasSeqPickups and n.kind == "objective" and graph and graph.quests then
                local bestOv = 0
                for pQID, pIdx in pairs(pickupPosScratch) do
                    if pIdx > idx then
                        local wSave = overlapFast(pQID, n)
                        if wSave > bestOv then
                            bestOv = wSave
                        end
                    end
                end
                doubleFarmPenalty = doubleFarmPenalty + bestOv
            end
            if n and (n.kind == "turnin" or n.kind == "pickup") and loc then
                for hv = 1, #hubVisitsScratch do
                    local prevV = hubVisitsScratch[hv]
                    if shareHubFast(prevV.loc, loc) then
                        local leftHub = false
                        local hasUnlockedBetween = false
                        local nRec = n.questID and graph.quests and graph.quests[n.questID]
                        for m = prevV.idx + 1, idx - 1 do
                            local mid = seq[m]
                            if mid and (mid.kind == "objective" or mid.kind == "pickup") then
                                local mLoc = nodeLocSimple[mid]
                                if mLoc and farHubFast(prevV.loc, mLoc) then
                                    leftHub = true
                                end
                            elseif mid and mid.kind == "turnin" and mid.questID and nRec and n.kind == "pickup" then
                                if IsQuestNewlyUnlockedByTurnin(nRec, mid.questID, visitedTurninScratch, snapshot, nil, graph.quests[mid.questID]) then
                                    hasUnlockedBetween = true
                                end
                            end
                            if mid and mid.kind == "pickup" and mid.questID and prevV.node.kind == "turnin" then
                                local mRec = graph.quests and graph.quests[mid.questID]
                                if mRec and IsQuestNewlyUnlockedByTurnin(mRec, prevV.node.questID, visitedTurninScratch, snapshot, nil, graph.quests[prevV.node.questID]) then
                                    hasUnlockedBetween = true
                                end
                            end
                        end
                        if leftHub and not hasUnlockedBetween then
                            local isCollinearPassThrough = false
                            if prevV.node and prevV.node.kind == "turnin" and prevV.idx >= 1 and prevV.inMode ~= "hearth"
                                and prevV.prevPos and prevV.loc and not shareHubFast(prevV.prevPos, prevV.loc)
                            then
                                local nextAfterPrev = seq[prevV.idx + 1]
                                local nextAfterLoc = nextAfterPrev and nodeLocSimple[nextAfterPrev]
                                if nextAfterLoc and farHubFast(prevV.loc, nextAfterLoc) then
                                    local tVToNext = estTravelFast(prevV.loc, nextAfterLoc, noHearthSnapSOP or snapshot) or 0
                                    local tDirect = estTravelFast(prevV.prevPos, nextAfterLoc, noHearthSnapSOP or snapshot) or 0
                                    if ((prevV.inTravel or 0) + tVToNext - tDirect) < 5.0 then
                                        isCollinearPassThrough = true
                                    end
                                end
                            end
                            if not isCollinearPassThrough then
                                hubRevisitPenalty = hubRevisitPenalty + 18
                                break
                            end
                        end
                    end
                end
                hubVisitsScratch[#hubVisitsScratch + 1] = {
                    idx = idx,
                    node = n,
                    loc = loc,
                    prevPos = cPos,
                    inTravel = t,
                    inMode = mode,
                }
                if n.kind == "turnin" and n.id then
                    visitedTurninScratch[n.id] = true
                end
            end
            local tie = (n.kind == "turnin") and (-0.02 * (limit - idx)) or 0
            total = total + t + workSec + tie
            simElapsed = simElapsed + t + workSec
            if loc then cPos = loc end
        end
        if boundaryNext then
            local bLoc = BestNodeLocation(boundaryNext, cPos, nil, oracle, snapshot, graph)
            if bLoc then
                local evalSnap = snapshot
                if hsCtx then
                    hsCtx.stepSnap.hearthReady = (not simHearthUsed) and (simElapsed >= simReadyAt)
                    evalSnap = hsCtx.stepSnap
                end
                total = total + estTravelFast(cPos, bLoc, evalSnap)
            end
        end
        return total + doubleFarmPenalty + hubRevisitPenalty, doubleFarmPenalty
    end

    local minSave = (opts and opts.minSavingsSec) or self.TWO_OPT_MIN_SAVINGS_SEC or 15
    local pickupMinSave = math.min(minSave, 3.5)
    local function effectiveMinSave(cand)
        if minSave <= pickupMinSave then return minSave end
        local headChangedToPickup = (cand[1] ~= orderedNodes[1] and orderedNodes[1] and orderedNodes[1].kind ~= "pickup"
            and cand[1] and cand[1].kind == "pickup")
        if headChangedToPickup then
            local c1Loc = startPos and (BestNodeLocation(cand[1], startPos, nil, oracle, snapshot, graph) or NodeLocation(cand[1]))
            if not (c1Loc and LocationPairDistance(startPos, c1Loc) <= 65) then
                return minSave
            end
        end
        for k = 1, limit do
            if cand[k] ~= orderedNodes[k] and cand[k] and cand[k].kind == "pickup" then
                return pickupMinSave
            end
        end
        return minSave
    end
    local bestCost, bestDoubleFarm = evaluatePrefixCost(orderedNodes)
    local maxBlock = math.min((opts and opts.maxBlock) or 3, limit - 1)
    local maxPasses = (opts and opts.maxPasses) or 2
    local allowHeadDisp = opts and opts.allowHeadDisplacement == true

    local lockHeadQuestID = opts and opts.lockHeadQuestID or nil
    local function preservesLocalHead(cand, candCost, candDoubleFarm)
        if allowHeadDisp or not startPos or cand[1] == orderedNodes[1] then
            return true
        end
        if lockHeadQuestID and orderedNodes[1] and orderedNodes[1].questID == lockHeadQuestID
            and (not cand[1] or cand[1].questID ~= lockHeadQuestID)
        then
            return false
        end
        if (candDoubleFarm or 0) < (bestDoubleFarm or 0) then
            return true
        end
        local origLoc = BestNodeLocation(orderedNodes[1], startPos, nil, oracle, snapshot, graph) or NodeLocation(orderedNodes[1])
        local newLoc = BestNodeLocation(cand[1], startPos, nil, oracle, snapshot, graph) or NodeLocation(cand[1])
        if origLoc and startPos.uiMapID ~= nil and origLoc.uiMapID == startPos.uiMapID then
            local origHeadSec, origHeadMode = oracle:EstimateTravelSeconds(startPos, origLoc, snapshot)
            local newHeadSec = newLoc and oracle:EstimateTravelSeconds(startPos, newLoc, snapshot) or math.huge
            local headKind = orderedNodes[1] and orderedNodes[1].kind
            if (headKind == "pickup" or headKind == "turnin")
                and origHeadMode ~= "hearth" and origHeadSec <= 10
                and newHeadSec > (origHeadSec + 8)
                and candCost >= (bestCost - 25)
            then
                return false
            end
            if origHeadMode ~= "hearth" and origHeadSec <= 40 and newHeadSec >= 75 and newHeadSec >= (origHeadSec + 45) and candCost >= (bestCost - 120) then
                return false
            end
            if headKind == "turnin" and origHeadMode ~= "hearth" and origHeadSec <= 95
                and newHeadSec >= 140
                and (not newLoc or newLoc.uiMapID ~= startPos.uiMapID or newHeadSec >= (origHeadSec * 2.0))
                and candCost >= (bestCost - 180)
            then
                return false
            end
        end
        return true
    end

    local sopEvalCount, sopSkipCount = 0, 0
    local candScratch = {}
    for _ = 1, maxPasses do
        local improved = false

        -- Neighborhood A: Precedence-constrained Or-opt block relocation (L = 1..3, preserves internal order)
        for blockLen = 1, maxBlock do
            local remCount = limit - blockLen
            local restartBlock = false
            for i = 1, limit - blockLen + 1 do
                for ins = 1, remCount + 1 do
                    if ins ~= i then
                        local write = 1
                        local rIdx = 1
                        while rIdx <= limit or write <= limit do
                            if write == ins then
                                for b = 0, blockLen - 1 do
                                    candScratch[write] = orderedNodes[i + b]
                                    write = write + 1
                                end
                            elseif rIdx >= i and rIdx < i + blockLen then
                                rIdx = i + blockLen
                            elseif rIdx <= limit then
                                candScratch[write] = orderedNodes[rIdx]
                                write = write + 1
                                rIdx = rIdx + 1
                            else
                                break
                            end
                        end
                        for cc = limit + 1, #candScratch do candScratch[cc] = nil end
                        if write - 1 == limit and isPrefixPrecedenceValid(candScratch) then
                            local candCost, candDF = evaluatePrefixCost(candScratch)
                            sopEvalCount = sopEvalCount + 1
                            if maybeYield then maybeYield() end
                            if candCost < (bestCost - effectiveMinSave(candScratch)) and preservesLocalHead(candScratch, candCost, candDF) then
                                for k = 1, limit do
                                    orderedNodes[k] = candScratch[k]
                                end
                                bestCost = candCost
                                bestDoubleFarm = candDF
                                improved = true
                                restartBlock = true
                                break
                            end
                        else
                            sopSkipCount = sopSkipCount + 1
                            if maybeYield and (sopSkipCount % 128 == 0) then maybeYield() end
                        end
                    end
                end
                if restartBlock then break end
            end
        end

        -- Neighborhood B: Precedence-constrained 2-opt segment reversal
        if limit >= 4 then
            for i = 1, limit - 1 do
                for j = i + 1, limit do
                    for k = 1, limit do
                        if k >= i and k <= j then
                            candScratch[k] = orderedNodes[j - (k - i)]
                        else
                            candScratch[k] = orderedNodes[k]
                        end
                    end
                    for cc = limit + 1, #candScratch do candScratch[cc] = nil end
                    if isPrefixPrecedenceValid(candScratch) then
                        local candCost, candDF = evaluatePrefixCost(candScratch)
                        sopEvalCount = sopEvalCount + 1
                        if candCost < (bestCost - effectiveMinSave(candScratch)) and preservesLocalHead(candScratch, candCost, candDF) then
                            for k = 1, limit do
                                orderedNodes[k] = candScratch[k]
                            end
                            bestCost = candCost
                            bestDoubleFarm = candDF
                            improved = true
                        end
                        if maybeYield then maybeYield() end
                    else
                        sopSkipCount = sopSkipCount + 1
                        if maybeYield and (sopSkipCount % 128 == 0) then maybeYield() end
                    end
                end
            end
        end

        -- Neighborhood C: Whole-quest field excursion [pickup:Q, obj:Q...] pulled ahead of town turn-in batch
        if not improved and limit >= 3 then
            local firstTurninIdx = nil
            for idx = 1, limit do
                local n = orderedNodes[idx]
                if n and n.kind == "turnin" then
                    firstTurninIdx = idx
                    break
                end
            end
            if firstTurninIdx and firstTurninIdx < limit then
                for pIdx = firstTurninIdx + 1, limit do
                    local pn = orderedNodes[pIdx]
                    local pqID = pn and pn.kind == "pickup" and pn.questID
                    if pqID then
                        local excIndices = {}
                        local excSet = {}
                        for k = pIdx, limit do
                            local kn = orderedNodes[k]
                            if kn and kn.questID == pqID and (kn.kind == "pickup" or kn.kind == "objective") then
                                excIndices[#excIndices + 1] = k
                                excSet[k] = true
                            end
                        end
                        if #excIndices >= 1 then
                            local write = 1
                            for k = 1, firstTurninIdx - 1 do
                                candScratch[write] = orderedNodes[k]
                                write = write + 1
                            end
                            for e = 1, #excIndices do
                                candScratch[write] = orderedNodes[excIndices[e]]
                                write = write + 1
                            end
                            for k = firstTurninIdx, limit do
                                if not excSet[k] then
                                    candScratch[write] = orderedNodes[k]
                                    write = write + 1
                                end
                            end
                            for cc = limit + 1, #candScratch do candScratch[cc] = nil end
                            if write - 1 == limit and isPrefixPrecedenceValid(candScratch) then
                                local candCost, candDF = evaluatePrefixCost(candScratch)
                                sopEvalCount = sopEvalCount + 1
                                if maybeYield then maybeYield() end
                                if candCost < (bestCost - effectiveMinSave(candScratch)) and preservesLocalHead(candScratch, candCost, candDF) then
                                    for k = 1, limit do
                                        orderedNodes[k] = candScratch[k]
                                    end
                                    bestCost = candCost
                                    bestDoubleFarm = candDF
                                    improved = true
                                    break
                                end
                            else
                                sopSkipCount = sopSkipCount + 1
                                if maybeYield and (sopSkipCount % 128 == 0) then maybeYield() end
                            end
                        end
                    end
                end
            end
        end

        if not improved then
            break
        end
    end
    return orderedNodes
end

function RouteSolver:PolishOrderWith2Opt(orderedNodes, startPos, collapsed, snapshot, oracle, maybeYield, opts)
    return self:PolishOrderWithSOP(orderedNodes, startPos, collapsed, snapshot, oracle, maybeYield, opts)
end

local function ExtractActiveQuestIDs(snapshot)
    local list = {}
    local set = {}
    for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
        if type(qID) == "number" and qID > 0 then
            set[qID] = true
            list[#list + 1] = qID
        end
    end
    table.sort(list)
    return list, set
end

local function MarkNodeDone(doneTbl, node)
    if not node or not node.id then return end
    doneTbl[node.id] = true
    if node.kind == "objective" and type(node.objectiveIndices) == "table" then
        for _, oi in ipairs(node.objectiveIndices) do
            doneTbl["obj:" .. tostring(node.questID) .. ":" .. tostring(oi)] = true
        end
    end
end

-- Compacts dense-hub runs of turn-ins and pickups with:
--  1) Pre-departure same-hub pull-forward (zero premature hub bounces for already-ready pickups),
--  2) Per-NPC grouping (turn-ins first to free slots / unlock follow-ups, splitting only genuine
--     intra-hub unlock revisits), and
--  3) Exact Held-Karp subset DP (2..9 NPC groups) minimizing tour + exit-to-field distance.
function RouteSolver:CompactHubNPCVisits(orderedNodes, startPos, collapsed, snapshot, opts)
    if type(orderedNodes) ~= "table" or #orderedNodes < 2 or not (collapsed and collapsed.graph) then
        return orderedNodes
    end
    local graph = collapsed.graph
    local HUB_COMPACT_RADIUS = 175
    local HUB_MAX_DIAMETER = 240
    local SAME_NPC_DIST = 12
    local hasExplicitCap = snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
    local logCap = hasExplicitCap and snapshot.questLogCap or 40
    local simLogCount = hasExplicitCap and snapshot.questLogCount or 0
    local simDone = {}
    local lockHeadQuestID = opts and opts.lockHeadQuestID or nil
    local maybeYield = opts and opts.maybeYield or nil

    local function sameNPC(locA, locB)
        if not locA or not locB then return false end
        local idA = (type(locA.npcID) == "number" and locA.npcID > 0) and locA.npcID or nil
        local idB = (type(locB.npcID) == "number" and locB.npcID > 0) and locB.npcID or nil
        if idA and idB then
            return idA == idB
        end
        return LocationPairDistance(locA, locB) <= SAME_NPC_DIST
    end

    local function withinBatchDiameter(batchLocs, candLoc)
        for b = 1, #batchLocs do
            if LocationPairDistance(batchLocs[b], candLoc) > HUB_MAX_DIAMETER then
                return false
            end
        end
        return true
    end

    -- Work on a shallow copy so callers' input tables are never mutated
    local workNodes = {}
    for k = 1, #orderedNodes do
        workNodes[k] = orderedNodes[k]
    end

    -- Pre-departure underfoot pull-forward: grab satisfied pickups/turn-ins at startPos before leaving for a distant hub
    if startPos and #workNodes >= 2 then
        local firstLoc0 = workNodes[1] and NodeLocation(workNodes[1]) or nil
        local headDistFromStart = (firstLoc0 and LocationPairDistance(startPos, firstLoc0)) or math.huge
        local headLocked = (lockHeadQuestID ~= nil and workNodes[1] and workNodes[1].questID == lockHeadQuestID)
        if not headLocked and headDistFromStart >= 25 then
            local underfootRadius = (headDistFromStart > HUB_COMPACT_RADIUS)
                and (self.PROXIMITY_ON_TOP_NPC_YARDS or 45)
                or 20
            local sInst = startPos.instanceID or 1
            local sMap = startPos.uiMapID
            local pulledDone = {}
            local pulledLogDelta = 0
            local insertPos = 1
            local scanLim = math.min(#workNodes, 14)
            local k = 2
            while k <= scanLim do
                if maybeYield then maybeYield() end
                local cand = workNodes[k]
                local cLoc = cand and NodeLocation(cand) or nil
                if cand and (cand.kind == "pickup" or cand.kind == "turnin") and cLoc
                    and (cLoc.instanceID or 1) == sInst
                    and (not sMap or not cLoc.uiMapID or cLoc.uiMapID == sMap)
                    and LocationPairDistance(startPos, cLoc) <= underfootRadius
                then
                    local qd = QuestLogDelta(cand, graph, snapshot)
                    local capOk = (not hasExplicitCap) or qd <= 0 or (simLogCount + pulledLogDelta + qd) <= logCap
                    local satOk = IsNodeSatisfied(cand, pulledDone, graph, snapshot, collapsed)
                    if satOk and cand.kind == "turnin" and cand.questID then
                        for m = 1, k - 1 do
                            local mn = workNodes[m]
                            if mn and mn.questID == cand.questID then
                                satOk = false
                                break
                            end
                        end
                    end
                    if satOk and capOk then
                        table.remove(workNodes, k)
                        table.insert(workNodes, insertPos, cand)
                        insertPos = insertPos + 1
                        MarkNodeDone(pulledDone, cand)
                        pulledLogDelta = pulledLogDelta + qd
                    end
                end
                k = k + 1
            end
        end
    end

    local out = {}
    local curPos = startPos
    local i = 1
    while i <= #workNodes do
        if maybeYield and (i % 6 == 0) then maybeYield() end
        local first = workNodes[i]
        local firstLoc = first and NodeLocation(first) or nil
        if not first or (first.kind ~= "turnin" and first.kind ~= "pickup") or not firstLoc then
            out[#out + 1] = first
            if first then
                MarkNodeDone(simDone, first)
                simLogCount = simLogCount + QuestLogDelta(first, graph, snapshot)
                if firstLoc then curPos = firstLoc end
            end
            i = i + 1
        else
            local fInst = firstLoc.instanceID or 1
            local fMap = firstLoc.uiMapID
            local batchLocs = { firstLoc }
            local j = i
            while j + 1 <= #workNodes do
                local nxt = workNodes[j + 1]
                local nLoc = nxt and NodeLocation(nxt) or nil
                if nxt and (nxt.kind == "turnin" or nxt.kind == "pickup") and nLoc
                    and (nLoc.instanceID or 1) == fInst
                    and (not fMap or not nLoc.uiMapID or nLoc.uiMapID == fMap)
                    and LocationPairDistance(firstLoc, nLoc) <= HUB_COMPACT_RADIUS
                    and withinBatchDiameter(batchLocs, nLoc)
                then
                    j = j + 1
                    batchLocs[#batchLocs + 1] = nLoc
                else
                    break
                end
            end

            -- Pass 1: Pre-departure same-hub pull-forward for non-contiguous satisfied pickups/turnins
            local simBatchDone = {}
            for dk, dv in pairs(simDone) do simBatchDone[dk] = dv end
            local batchNetDelta = 0
            local batchQIDs = {}
            for k = i, j do
                local bn = workNodes[k]
                if bn then
                    MarkNodeDone(simBatchDone, bn)
                    batchNetDelta = batchNetDelta + QuestLogDelta(bn, graph, snapshot)
                    if bn.questID then batchQIDs[bn.questID] = true end
                end
            end
            local scanLimit = math.min(#workNodes, j + 14)
            local k = j + 1
            while k <= scanLimit do
                if maybeYield then maybeYield() end
                local cand = workNodes[k]
                local cLoc = cand and NodeLocation(cand) or nil
                if cand and (cand.kind == "pickup" or cand.kind == "turnin") and cLoc
                    and (cLoc.instanceID or 1) == fInst
                    and (not fMap or not cLoc.uiMapID or cLoc.uiMapID == fMap)
                    and LocationPairDistance(firstLoc, cLoc) <= HUB_COMPACT_RADIUS
                    and withinBatchDiameter(batchLocs, cLoc)
                then
                    local qd = QuestLogDelta(cand, graph, snapshot)
                    local capOk = (not hasExplicitCap) or qd <= 0 or (simLogCount + batchNetDelta + qd) <= logCap
                    local satOk = IsNodeSatisfied(cand, simBatchDone, graph, snapshot, collapsed)
                    -- Never pull a turnin ahead of an intervening objective/pickup of the same quest
                    if satOk and cand.kind == "turnin" and cand.questID then
                        for m = j + 1, k - 1 do
                            local mn = workNodes[m]
                            if mn and mn.questID == cand.questID then
                                satOk = false
                                break
                            end
                        end
                    end
                    if satOk and capOk then
                        table.remove(workNodes, k)
                        j = j + 1
                        table.insert(workNodes, j, cand)
                        batchLocs[#batchLocs + 1] = cLoc
                        MarkNodeDone(simBatchDone, cand)
                        batchNetDelta = batchNetDelta + qd
                        if cand.questID then batchQIDs[cand.questID] = true end
                    end
                end
                k = k + 1
            end

            if j == i then
                out[#out + 1] = first
                MarkNodeDone(simDone, first)
                simLogCount = simLogCount + QuestLogDelta(first, graph, snapshot)
                curPos = firstLoc
                i = i + 1
            else
                local pending = {}
                for pk = i, j do
                    pending[#pending + 1] = { node = workNodes[pk], loc = NodeLocation(workNodes[pk]), origIdx = pk }
                end
                -- Determine outbound exit location for exit-aware DP
                local exitLoc = nil
                local afterNode = workNodes[j + 1]
                if afterNode then
                    local aLoc = NodeLocation(afterNode)
                    if aLoc and (aLoc.instanceID or 1) == fInst and LocationPairDistance(firstLoc, aLoc) <= 2500 then
                        exitLoc = aLoc
                    end
                end

                local lockedFirst = nil
                if i == 1 and lockHeadQuestID and pending[1].node.questID == lockHeadQuestID then
                    lockedFirst = table.remove(pending, 1)
                    out[#out + 1] = lockedFirst.node
                    MarkNodeDone(simDone, lockedFirst.node)
                    simLogCount = simLogCount + QuestLogDelta(lockedFirst.node, graph, snapshot)
                    curPos = lockedFirst.loc or curPos
                end
                local lockedNpcLoc = lockedFirst and lockedFirst.loc or nil

                -- Pass 2: Build per-NPC groups (turn-ins before pickups), splitting only genuine unlock revisits
                local turninsByQID = {}
                local pickupsByQID = {}
                for p = 1, #pending do
                    local pn = pending[p].node
                    if pn.questID then
                        if pn.kind == "turnin" then turninsByQID[pn.questID] = p end
                        if pn.kind == "pickup" then pickupsByQID[pn.questID] = p end
                    end
                end

                -- Determine which pending entries are unlocked by another pending turnin in this batch
                local entryPrereqs = {}
                for p = 1, #pending do
                    entryPrereqs[p] = {}
                    local entry = pending[p]
                    local cand = entry.node
                    if cand.kind == "turnin" and cand.questID and pickupsByQID[cand.questID] then
                        entryPrereqs[p][#entryPrereqs[p] + 1] = pickupsByQID[cand.questID]
                    end
                    if cand.kind == "pickup" and cand.questID then
                        local pRec = graph.quests and graph.quests[cand.questID]
                        if pRec then
                            for tQID, tIdx in pairs(turninsByQID) do
                                if tQID ~= cand.questID and IsQuestNewlyUnlockedByTurnin(pRec, tQID, simDone, snapshot, nil, graph.quests and graph.quests[tQID]) then
                                    entryPrereqs[p][#entryPrereqs[p] + 1] = tIdx
                                end
                            end
                        end
                    end
                end

                local groups = {}
                local entryGroup = {}
                local function assignToGroup(entry, loc, isPost)
                    for gi = 1, #groups do
                        local g = groups[gi]
                        if g.isPost == isPost and sameNPC(g.loc, loc) then
                            g.items[#g.items + 1] = entry
                            return gi
                        end
                    end
                    local gi = #groups + 1
                    groups[gi] = { loc = loc, items = { entry }, isPost = isPost, delta = 0 }
                    return gi
                end
                for p = 1, #pending do
                    local entry = pending[p]
                    local isPost = (#entryPrereqs[p] > 0)
                    -- Only split into post group if a prereq belongs to a DIFFERENT NPC
                    if isPost then
                        local diffNPC = false
                        for _, pr in ipairs(entryPrereqs[p]) do
                            if not sameNPC(entry.loc, pending[pr].loc) then
                                diffNPC = true
                                break
                            end
                        end
                        if not diffNPC then isPost = false end
                    end
                    entryGroup[p] = assignToGroup(entry, entry.loc, isPost)
                end

                -- Sort items inside each group: same-quest pickup before turn-in; otherwise turn-ins before pickups, then original order
                for gi = 1, #groups do
                    local g = groups[gi]
                    local hasSameGroupPickup = {}
                    for _, it in ipairs(g.items) do
                        if it.node.kind == "pickup" and it.node.questID then
                            hasSameGroupPickup[it.node.questID] = true
                        end
                    end
                    table.sort(g.items, function(a, b)
                        local aq, bq = a.node.questID, b.node.questID
                        if aq and aq == bq then
                            local oa = (a.node.kind == "pickup") and 1 or ((a.node.kind == "objective") and 2 or 3)
                            local ob = (b.node.kind == "pickup") and 1 or ((b.node.kind == "objective") and 2 or 3)
                            if oa ~= ob then return oa < ob end
                        end
                        -- Defer a turnin whose pickup is in this same NPC group behind all slot-freeing turnins
                        local ka = (a.node.kind == "turnin") and (aq and hasSameGroupPickup[aq] and 3 or 1) or 2
                        local kb = (b.node.kind == "turnin") and (bq and hasSameGroupPickup[bq] and 3 or 1) or 2
                        if ka ~= kb then return ka < kb end
                        return a.origIdx < b.origIdx
                    end)
                    local dSum = 0
                    local dPeak = 0
                    for _, it in ipairs(g.items) do
                        dSum = dSum + QuestLogDelta(it.node, graph, snapshot)
                        if dSum > dPeak then dPeak = dSum end
                    end
                    g.delta = dSum
                    g.peakDelta = dPeak
                end

                local m = #groups
                local chosenOrder = nil
                if m >= 2 and m <= 9 then
                    -- Build integer bitmasks (pure Lua 5.1, no bitwise operators)
                    local pow2 = {}
                    for gi = 1, m do pow2[gi] = 2 ^ (gi - 1) end
                    local fullMask = (2 ^ m) - 1
                    local prereqMask = {}
                    for gi = 1, m do prereqMask[gi] = 0 end
                    for p = 1, #pending do
                        local gi = entryGroup[p]
                        for _, pr in ipairs(entryPrereqs[p]) do
                            local gp = entryGroup[pr]
                            if gp and gp ~= gi then
                                local bit = pow2[gp]
                                if math.floor(prereqMask[gi] / bit) % 2 == 0 then
                                    prereqMask[gi] = prereqMask[gi] + bit
                                end
                            end
                        end
                    end

                    local function isSubset(sub, set)
                        local rem = sub
                        for gi = 1, m do
                            local b = pow2[gi]
                            if math.floor(rem / b) % 2 == 1 then
                                if math.floor(set / b) % 2 == 0 then return false end
                            end
                        end
                        return true
                    end

                    local distMat = {}
                    local startDist = {}
                    local exitDist = {}
                    for a = 1, m do
                        startDist[a] = (curPos and groups[a].loc) and LocationPairDistance(curPos, groups[a].loc) or 0
                        -- Small preference to stay at locked head NPC when present, or the NPC player is standing right on
                        if lockedNpcLoc and sameNPC(lockedNpcLoc, groups[a].loc) then
                            startDist[a] = startDist[a] - 1000
                        elseif i == 1 and curPos and groups[a].loc and LocationPairDistance(curPos, groups[a].loc) <= 20 then
                            startDist[a] = startDist[a] - 120
                        end
                        exitDist[a] = (exitLoc and groups[a].loc) and (0.90 * LocationPairDistance(groups[a].loc, exitLoc)) or 0
                        distMat[a] = {}
                        for b = 1, m do
                            distMat[a][b] = (a == b) and 0 or LocationPairDistance(groups[a].loc, groups[b].loc)
                        end
                    end

                    local INF = 1e18
                    local dp = {}
                    local parent = {}
                    local logAtMask = { [0] = simLogCount }
                    for mask = 1, fullMask do
                        for gi = 1, m do
                            local b = pow2[gi]
                            if math.floor(mask / b) % 2 == 1 then
                                logAtMask[mask] = logAtMask[mask - b] + groups[gi].delta
                                break
                            end
                        end
                    end

                    for gi = 1, m do
                        if prereqMask[gi] == 0 then
                            local mask = pow2[gi]
                            local capOk = (not hasExplicitCap) or groups[gi].peakDelta <= 0 or (simLogCount + groups[gi].peakDelta) <= logCap
                            if capOk then
                                dp[mask * 16 + gi] = startDist[gi]
                            end
                        end
                    end

                    for mask = 1, fullMask do
                        if maybeYield and (mask % 64 == 0) then maybeYield() end
                        local baseLog = logAtMask[mask]
                        for last = 1, m do
                            local cVal = dp[mask * 16 + last]
                            if cVal and cVal < INF then
                                for nxt = 1, m do
                                    local b = pow2[nxt]
                                    if math.floor(mask / b) % 2 == 0 and isSubset(prereqMask[nxt], mask) then
                                        local nMask = mask + b
                                        local capOk = (not hasExplicitCap) or groups[nxt].peakDelta <= 0 or (baseLog + groups[nxt].peakDelta) <= logCap
                                        if capOk then
                                            local nVal = cVal + distMat[last][nxt]
                                            local keyN = nMask * 16 + nxt
                                            if not dp[keyN] or nVal < dp[keyN] then
                                                dp[keyN] = nVal
                                                parent[keyN] = last
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    local bestLast, bestTotal = nil, INF
                    for last = 1, m do
                        local v = dp[fullMask * 16 + last]
                        if v then
                            local tot = v + exitDist[last]
                            if tot < bestTotal then
                                bestTotal = tot
                                bestLast = last
                            end
                        end
                    end

                    if bestLast then
                        chosenOrder = {}
                        local curMask, curLast = fullMask, bestLast
                        while curLast do
                            chosenOrder[#chosenOrder + 1] = curLast
                            local prevLast = parent[curMask * 16 + curLast]
                            curMask = curMask - pow2[curLast]
                            curLast = prevLast
                        end
                        -- Reverse in place
                        local lo, hi = 1, #chosenOrder
                        while lo < hi do
                            chosenOrder[lo], chosenOrder[hi] = chosenOrder[hi], chosenOrder[lo]
                            lo = lo + 1
                            hi = hi - 1
                        end
                    end
                end

                if chosenOrder then
                    for _, gi in ipairs(chosenOrder) do
                        local g = groups[gi]
                        for _, entry in ipairs(g.items) do
                            out[#out + 1] = entry.node
                            MarkNodeDone(simDone, entry.node)
                            simLogCount = simLogCount + QuestLogDelta(entry.node, graph, snapshot)
                            curPos = entry.loc or curPos
                        end
                    end
                else
                    -- Greedy fallback for > 9 NPC groups or cyclic/tight-cap batches
                    local curNpcLoc = lockedNpcLoc
                    local function hasPendingSameQuestPickup(qID)
                        if not qID then return false end
                        for p = 1, #pending do
                            local pn = pending[p].node
                            if pn and pn.questID == qID and pn.kind == "pickup" then
                                return true
                            end
                        end
                        return false
                    end
                    while #pending > 0 do
                        if maybeYield then maybeYield() end
                        local eligible, satNoCap, allOrderOk = {}, {}, {}
                        for p = 1, #pending do
                            local entry = pending[p]
                            local cand = entry.node
                            local orderOk = not (cand.kind == "turnin" and hasPendingSameQuestPickup(cand.questID))
                            if orderOk then
                                allOrderOk[#allOrderOk + 1] = p
                                if IsNodeSatisfied(cand, simDone, graph, snapshot, collapsed) then
                                    satNoCap[#satNoCap + 1] = p
                                    local qd = QuestLogDelta(cand, graph, snapshot)
                                    if not (hasExplicitCap and qd > 0 and (simLogCount + qd) > logCap) then
                                        eligible[#eligible + 1] = p
                                    end
                                end
                            end
                        end
                        local pool = (#eligible > 0 and eligible) or (#satNoCap > 0 and satNoCap) or allOrderOk
                        if #pool == 0 then
                            pool = {}
                            for p = 1, #pending do pool[p] = p end
                        end
                        local bestPickIdx = nil
                        if curNpcLoc then
                            local bestKindRank, bestOrig = 99, 1e9
                            for _, p in ipairs(pool) do
                                local entry = pending[p]
                                if sameNPC(curNpcLoc, entry.loc) then
                                    local kRank = (entry.node.kind == "turnin") and 1 or 2
                                    if kRank < bestKindRank or (kRank == bestKindRank and entry.origIdx < bestOrig) then
                                        bestKindRank, bestOrig, bestPickIdx = kRank, entry.origIdx, p
                                    end
                                end
                            end
                        end
                        if not bestPickIdx then
                            local bestScore, bestOrig = math.huge, 1e9
                            for _, p in ipairs(pool) do
                                local entry = pending[p]
                                local d = (curPos and entry.loc) and LocationPairDistance(curPos, entry.loc) or 0
                                local tie = (entry.node.kind == "turnin") and -2 or 0
                                local sc = d + tie
                                if sc < bestScore - 1e-4 or (sc < math.huge and bestScore < math.huge and math.abs(sc - bestScore) <= 1e-4 and entry.origIdx < bestOrig) then
                                    bestScore, bestOrig, bestPickIdx = sc, entry.origIdx, p
                                end
                            end
                        end
                        local chosen = table.remove(pending, bestPickIdx)
                        out[#out + 1] = chosen.node
                        MarkNodeDone(simDone, chosen.node)
                        simLogCount = simLogCount + QuestLogDelta(chosen.node, graph, snapshot)
                        curPos = chosen.loc or curPos
                        curNpcLoc = chosen.loc
                    end
                end
                i = j + 1
            end
        end
    end
    return out
end

local function PolishInsertedFrontBlocks(kept, frontInsertedIDs, startPos, collapsed, snapshot, oracle, minFloor, maybeYield)
    local count = math.min(#kept, 16)
    if count < 2 or not oracle or not startPos then
        return kept
    end
    local graph = collapsed and collapsed.graph
    if not graph then
        return kept
    end

    local function isValidKept(seq)
        local simDone = {}
        local seenQuest = {}
        for idx = 1, count do
            local n = seq[idx]
            if not IsNodeSatisfied(n, simDone, graph, snapshot, collapsed) then
                return false
            end
            if n.questID then
                local qState = seenQuest[n.questID]
                if qState == "turnin" and (n.kind == "pickup" or n.kind == "objective") then
                    return false
                end
                if n.kind == "turnin" then
                    seenQuest[n.questID] = "turnin"
                elseif not qState then
                    seenQuest[n.questID] = n.kind
                end
            end
            MarkNodeDone(simDone, n)
        end
        return true
    end

    local function evalKeptCost(seq)
        local total = 0
        local cPos = startPos
        local prevNode = nil
        local prevLoc = nil
        for idx = 1, count do
            local n = seq[idx]
            local nextNode = seq[idx + 1]
            local nextHint = nextNode and NodeLocation(nextNode) or nil
            local loc = BestNodeLocation(n, cPos, nextHint, oracle, snapshot, graph) or cPos
            local t = oracle:EstimateTravelSeconds(cPos, loc, snapshot) or 0
            local batchBonus = 0
            if prevNode and prevNode.kind == "turnin" and n.kind == "turnin"
                and prevLoc and loc and LocationPairDistance(prevLoc, loc) <= RouteSolver.HUB_BATCH_RADIUS_YARDS
            then
                batchBonus = -2.0
            end
            local tie = -0.02 * (count - idx)
            total = total + t + EffectiveNodeWorkSeconds(n, collapsed, snapshot) + batchBonus + tie
            prevNode = n
            if loc then
                prevLoc = loc
                cPos = loc
            end
            if maybeYield and (idx % 4 == 0) then maybeYield() end
        end
        return total
    end

    local bestCost = evalKeptCost(kept)
    local maxBlock = math.min(3, count - 1)
    for _ = 1, 2 do
        local improved = false
        for blockLen = 1, maxBlock do
            local restarted = false
            for i = minFloor, count - blockLen + 1 do
                local allFront = true
                for b = 0, blockLen - 1 do
                    local bn = kept[i + b]
                    if not (bn and bn.id and frontInsertedIDs[bn.id]) then
                        allFront = false
                        break
                    end
                end
                if allFront then
                    local rem = {}
                    for k = 1, count do
                        if k < i or k >= i + blockLen then
                            rem[#rem + 1] = kept[k]
                        end
                    end
                    for ins = minFloor, #rem + 1 do
                        local cand = {}
                        for k = 1, ins - 1 do cand[#cand + 1] = rem[k] end
                        for b = 0, blockLen - 1 do cand[#cand + 1] = kept[i + b] end
                        for k = ins, #rem do cand[#cand + 1] = rem[k] end
                        local sameOrder = true
                        for k = 1, count do
                            if cand[k] ~= kept[k] then
                                sameOrder = false
                                break
                            end
                        end
                        if not sameOrder and isValidKept(cand) then
                            local candCost = evalKeptCost(cand)
                            if candCost < (bestCost - 3.0) then
                                for k = 1, count do
                                    kept[k] = cand[k]
                                end
                                bestCost = candCost
                                improved = true
                                restarted = true
                                break
                            end
                        end
                        if maybeYield then maybeYield() end
                    end
                end
                if restarted then break end
            end
        end
        if not improved then
            break
        end
    end
    return kept
end

function RouteSolver:BuildHubFiberIndex(nodes, snapshot, oracle)
    local fibersByHub = {}
    if type(nodes) ~= "table" or not oracle or not oracle.GetTransitGraph then
        return fibersByHub
    end
    local graph = oracle:GetTransitGraph(snapshot)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not graph or not graph.nodesByInst or not net or not net.ToWorldPos then
        return fibersByHub
    end
    local radiusSec = self.FIBER_HUB_RADIUS_SEC or 55
    local maxHubYards = (radiusSec + 10) * 16
    local speed = (snapshot and snapshot.travelSpeedYPS and snapshot.travelSpeedYPS > 1) and snapshot.travelSpeedYPS or 11.2

    for _, node in ipairs(nodes) do
        local loc = node and NodeLocation(node)
        if loc then
            local wLoc = net:ToWorldPos(loc) or loc
            local idxs = wLoc and graph.nodesByInst[wLoc.instanceID or 1]
            if idxs then
                for i = 1, #idxs do
                    local hub = graph.nodes[idxs[i]]
                    if hub and not hub.druidOnly and hub.pos then
                        local d = LocationPairDistance(wLoc, hub.pos)
                        if d <= maxHubYards then
                            local wSec = d / speed
                            if wLoc.uiMapID and hub.pos.uiMapID and wLoc.uiMapID ~= hub.pos.uiMapID then
                                wSec = wSec * 1.55
                            end
                            if wSec <= radiusSec then
                                local list = fibersByHub[hub.id]
                                if not list then
                                    list = {}
                                    fibersByHub[hub.id] = list
                                end
                                list[#list + 1] = { node = node, loc = loc, walkSec = wSec }
                            end
                        end
                    end
                end
            end
        end
    end
    return fibersByHub
end

function RouteSolver:FindGeodesicCorridorStopovers(fromPos, toPos, fibersByHub, snapshot, oracle, doneBefore, graph, collapsed, excludeIDs)
    local out = {}
    if not fromPos or not toPos or type(fibersByHub) ~= "table" or not oracle or not oracle.GetGeodesicHubs then
        return out
    end
    local hubs = oracle:GetGeodesicHubs(fromPos, toPos, snapshot)
    if type(hubs) ~= "table" or #hubs == 0 then
        return out
    end
    local directSec = oracle:EstimateTravelSeconds(fromPos, toPos, snapshot)
    if not directSec then return out end
    local maxDetour = self.GEODESIC_STOPOVER_MAX_DETOUR_SEC or 45
    local picked = {}

    for _, hub in ipairs(hubs) do
        local fiber = fibersByHub[hub.hubId]
        if fiber then
            for _, entry in ipairs(fiber) do
                local tNode = entry.node
                if tNode and tNode.id and not picked[tNode.id] and not (excludeIDs and excludeIDs[tNode.id]) then
                    if IsNodeSatisfied(tNode, doneBefore or {}, graph, snapshot, collapsed) then
                        local insLoc = BestNodeLocation(tNode, fromPos, toPos, oracle, snapshot) or entry.loc
                        local legA = oracle:EstimateTravelSeconds(fromPos, insLoc, snapshot)
                        local legB = oracle:EstimateTravelSeconds(insLoc, toPos, snapshot)
                        if legA and legB then
                            local detour = (legA + legB) - directSec
                            if detour <= maxDetour then
                                picked[tNode.id] = true
                                out[#out + 1] = { node = tNode, hubId = hub.hubId, detourSec = detour }
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

function RouteSolver:WeaveEnRouteTurninsAndPickups(orderedNodes, startPos, collapsed, snapshot, config, oracle, opts)
    if type(orderedNodes) ~= "table" or #orderedNodes == 0 or not startPos or not oracle then
        return orderedNodes
    end
    local graph = collapsed and collapsed.graph
    local nodeStates = collapsed and collapsed.nodeStates
    if not graph or not nodeStates then
        return orderedNodes
    end

    local deadKind = orderedNodes[1] and orderedNodes[1].kind
    if deadKind == "dead_release" or deadKind == "corpse_run" or deadKind == "spirit_healer" then
        return orderedNodes
    end

    opts = opts or {}
    local maybeYield = opts.maybeYield
    local skippedNodes = opts.skippedNodes or {}
    local skippedQuests = opts.skippedQuests or {}
    local skippedActiveQuests = opts.skippedActiveQuests or {}
    local mode = (config and config.mode) or "auto"
    local rawPreset = (config and config.autoPreset) or "leveling"
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    if mode == "auto" and preset == "turnins" then
        return orderedNodes
    end
    local subMode = (config and (config.targetSubMode or config.subMode)) or "recommended"
    local closureSet = opts.closureSet or (config and config.closureSet) or nil
    local focusedOnly = (mode == "target" or mode == "dungeon_prep") and subMode == "focused" and closureSet ~= nil
    local strictOutdoor = (mode == "auto" and (preset == "leveling" or preset == "gold"))
    local playerLevel = (snapshot and snapshot.level) or 1

    local pinnedID = ResolvePinnedQuestID(snapshot, config)
    local minFloor = (pinnedID and orderedNodes[1] and orderedNodes[1].questID == pinnedID) and 2 or 1
    local hoW = CR.Solver and CR.Solver.HorizonOrchestrator
    local committedJourneyActive = (opts.committedJourneyActive == true)

    local function isBlockedNode(node, allowNonClosure)
        if not node or not node.id then return true end
        if skippedNodes[node.id] then return true end
        if node.questID and (skippedQuests[node.questID] or skippedActiveQuests[node.questID]) then return true end
        if not allowNonClosure and focusedOnly and node.questID and not closureSet[node.questID] then return true end
        return false
    end

    local function findIndexByID(targetID)
        for idx, n in ipairs(orderedNodes) do
            if n and n.id == targetID then
                return idx
            end
        end
        return nil
    end

    local function buildDoneBefore(pos)
        local doneBefore = {}
        for k = 1, pos - 1 do
            MarkNodeDone(doneBefore, orderedNodes[k])
        end
        return doneBefore
    end

    local readyNodes = {}
    for _, rn in ipairs(collapsed.readyNodes or {}) do
        if rn and rn.id then
            readyNodes[#readyNodes + 1] = rn
        end
    end
    table.sort(readyNodes, function(a, b) return tostring(a.id) < tostring(b.id) end)

    -- Pass A: Always turn in ready quests that are genuinely on the way or nearby before departing
    local turninMaxScan = 12
    local baseExtraYards = ((self.EN_ROUTE_TURNIN_MAX_DETOUR_SEC or 30) + 25) * 16
    local departExtraYards = (math.max(self.PRE_DEPARTURE_TURNIN_MAX_DETOUR_SEC or 90, self.ZONE_DEPARTURE_TURNIN_MAX_DETOUR_SEC or 135) + 25) * 16
    for _, tNode in ipairs(readyNodes) do
        if maybeYield then maybeYield() end
        local tRec = tNode.questID and graph.quests and graph.quests[tNode.questID]
        local isSpecialTurnin = tNode.isInteriorFinisher or tNode.isMissingFinisher
            or (tRec and (tRec.hasInteriorFinisher or tRec.hasMissingFinisher))
        if tNode.kind == "turnin" and not isSpecialTurnin and not isBlockedNode(tNode, true) and NodeLocation(tNode) then
            local existingIdx = findIndexByID(tNode.id)
            local scanEnd = existingIdx and math.min(#orderedNodes, existingIdx - 1) or math.min(#orderedNodes, turninMaxScan)
            if scanEnd >= minFloor then
                local bestPos, bestDetour = nil, math.huge
                for pos = minFloor, scanEnd do
                    if maybeYield then maybeYield() end
                    local nextNode = orderedNodes[pos]
                    if not (nextNode and nextNode.questID == tNode.questID and (nextNode.kind == "pickup" or nextNode.kind == "objective")) then
                        local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                        local nextLoc = nextNode and NodeLocation(nextNode)
                        local insLoc = BestNodeLocation(tNode, prevLoc, nextLoc, oracle, snapshot) or NodeLocation(tNode)
                        local sameZoneIns = prevLoc and insLoc and prevLoc.uiMapID ~= nil and insLoc.uiMapID ~= nil and prevLoc.uiMapID == insLoc.uiMapID
                        local isZoneDeparture = sameZoneIns and nextLoc and (nextLoc.uiMapID == nil or nextLoc.uiMapID ~= prevLoc.uiMapID)
                        if prevLoc and nextLoc and insLoc
                            and (insLoc.instanceID or 1) == (prevLoc.instanceID or 1)
                            and ((prevLoc.instanceID or 1) == (nextLoc.instanceID or 1) or (pos == minFloor and sameZoneIns))
                        then
                            local dDirect = LocationPairDistance(prevLoc, nextLoc)
                            local dA = LocationPairDistance(prevLoc, insLoc)
                            local dB = LocationPairDistance(insLoc, nextLoc)
                            local maxExtra = isZoneDeparture and departExtraYards or baseExtraYards
                            if dDirect == math.huge or dA == math.huge or dB == math.huge or (dA + dB - dDirect) <= maxExtra then
                                local doneBefore = buildDoneBefore(pos)
                                if IsNodeSatisfied(tNode, doneBefore, graph, snapshot, collapsed) then
                                    local directSec = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                                    local legA, legAMode = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                    local legB = oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                    local detour = (legA + legB) - directSec
                                    local badLegMode = (hoW and hoW.IsLongTransportMode and hoW:IsLongTransportMode(legAMode))
                                        or (legAMode == "taxi")
                                    local weaveOK = false
                                    if not badLegMode then
                                        if committedJourneyActive and pos == minFloor then
                                            if hoW and hoW.CanInterruptWithEnRoute then
                                                weaveOK = hoW:CanInterruptWithEnRoute(insLoc, legA, legAMode, detour, snapshot)
                                            else
                                                weaveOK = sameZoneIns
                                                    and legA <= (self.COMMITTED_JOURNEY_EN_ROUTE_MAX_LEG_SEC or 45)
                                                    and detour <= (self.COMMITTED_JOURNEY_EN_ROUTE_MAX_DETOUR_SEC or 30)
                                            end
                                        else
                                            local standardOK = detour <= (self.EN_ROUTE_TURNIN_MAX_DETOUR_SEC or 30) and legA <= (directSec + 15)
                                            local immediateOK = (pos == minFloor) and legA <= 15 and directSec >= 35 and detour <= 45
                                            local preDepartOK = sameZoneIns
                                                and (isZoneDeparture or directSec >= 75)
                                                and legA <= (self.PRE_DEPARTURE_TURNIN_MAX_LEG_SEC or 45)
                                                and detour <= (self.PRE_DEPARTURE_TURNIN_MAX_DETOUR_SEC or 90)
                                                and legA <= (directSec * 0.65)
                                            local zoneDepartOK = sameZoneIns
                                                and isZoneDeparture
                                                and directSec >= 120
                                                and legA <= (self.ZONE_DEPARTURE_TURNIN_MAX_LEG_SEC or 90)
                                                and detour <= (self.ZONE_DEPARTURE_TURNIN_MAX_DETOUR_SEC or 135)
                                                and legA <= (directSec * 0.50)
                                            weaveOK = standardOK or immediateOK or preDepartOK or zoneDepartOK
                                        end
                                    end
                                    if weaveOK then
                                        local blockedBySibling = false
                                        if detour >= 5 and legA > 2.5 then
                                            local laterSlice = {}
                                            local sliceEnd = existingIdx and (existingIdx - 1) or math.min(#orderedNodes, pos + 6)
                                            for k = pos, sliceEnd do
                                                laterSlice[#laterSlice + 1] = orderedNodes[k]
                                            end
                                            if #laterSlice > 0 then
                                                local _, _, blocked = self:EvaluateSameHubTurninHoldback(
                                                    tNode, insLoc, prevLoc, laterSlice, nil, nil,
                                                    graph, doneBefore, snapshot, collapsed, oracle, snapshot, nil,
                                                    legA, "walk", { isTurninAll = false }
                                                )
                                                blockedBySibling = (blocked == true)
                                            end
                                        end
                                        if not blockedBySibling then
                                            local rankDetour = detour
                                            if pos == minFloor and sameZoneIns and legA <= 25 then
                                                rankDetour = rankDetour - 15
                                            end
                                            if rankDetour < bestDetour - 1e-6 then
                                                bestDetour = rankDetour
                                                bestPos = pos
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                if bestPos then
                    if existingIdx and existingIdx > bestPos then
                        table.remove(orderedNodes, existingIdx)
                        table.insert(orderedNodes, bestPos, tNode)
                    elseif not existingIdx then
                        table.insert(orderedNodes, bestPos, tNode)
                    end
                end
            end
        end
    end

    -- Pass B: Always pick up nearby quests done on the route soon, preferring a later zero/lower detour leg if better
    local freeSlots = snapshot and snapshot.freeLogSlots
    if freeSlots == nil and snapshot then
        freeSlots = (snapshot.questLogCap or 40) - (snapshot.questLogCount or 0)
    end
    local canAcceptMore = (freeSlots == nil) or (freeSlots > 0)

    if canAcceptMore and #orderedNodes >= 1 and mode ~= "dungeon_prep" then
        local betterMargin = self.EN_ROUTE_PICKUP_BETTER_MARGIN_SEC or 4
        local horizonLimit = math.min(#orderedNodes, (self.EN_ROUTE_PICKUP_HORIZON_STEPS or 5) + 1)
        for _, pNode in ipairs(readyNodes) do
            if maybeYield then maybeYield() end
            if pNode.kind == "pickup" and pNode.questID and not isBlockedNode(pNode, false) then
                local st = nodeStates[pNode.id]
                local rec = graph.quests and graph.quests[pNode.questID]
                local pLoc = NodeLocation(pNode)
                local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
                local isDeferredClass = cqp and cqp:IsEnabled(config) and rec
                    and cqp:EvaluateTiming(rec, playerLevel, false, pNode.questID) == "deferred"
                local scoring = CR.Solver and CR.Solver.Scoring
                local cm = CR.Solver and CR.Solver.CostModel
                local isRelevantDungeonPickup = strictOutdoor and rec and rec.isDungeon
                    and not rec.isRepeatable and not rec.isSeasonalEvent
                    and scoring and scoring:IsLevelRelevantDungeon(rec, playerLevel)
                    and (freeSlots == nil or freeSlots >= (self.EN_ROUTE_DUNGEON_PICKUP_MIN_FREE_SLOTS or 4))
                local isSkippedGrey = false
                if strictOutdoor and rec then
                    if cm then
                        local _, xpMeta = cm:ComputeEffectiveQuestXP(rec, playerLevel, snapshot, nil, false)
                        if xpMeta and xpMeta.isGrey then
                            isSkippedGrey = not cm:IsWorthwhileGreyBridge(rec, playerLevel, snapshot, nil, graph, 60)
                        end
                    elseif scoring and scoring:EstimateQuestXP(rec, playerLevel) <= 0 then
                        isSkippedGrey = true
                    end
                end
                local allowPvPCfg = (config and config.includePvPQuests == true)
                    or (CR.Config and CR.Config.Get and CR.Config:Get("includePvPQuests") == true)
                local lcRef = CR.Graph and CR.Graph.LiveCollapse
                local isBlockedPvP = strictOutdoor and (not allowPvPCfg) and lcRef and lcRef.IsPvPQuestRecord
                    and lcRef:IsPvPQuestRecord(pNode.questID, rec, nil)
                local isBlockedBagOnly = strictOutdoor and rec and lcRef and lcRef.IsBagOnlyTurninQuest
                    and lcRef:IsBagOnlyTurninQuest(pNode.questID, rec)
                local skipStrict = (strictOutdoor and rec and (
                    (rec.isDungeon and not isRelevantDungeonPickup)
                    or rec.isRepeatable
                    or isSkippedGrey
                    or isBlockedPvP
                    or isBlockedBagOnly
                )) or isDeferredClass
                if st and not st.suppressed and rec and pLoc and not skipStrict then
                    if isRelevantDungeonPickup then
                        local existingIdx = findIndexByID(pNode.id)
                        if not existingIdx then
                            local maxDetourSec = self.EN_ROUTE_DUNGEON_PICKUP_MAX_DETOUR_SEC or 15
                            local pickupMaxExtraYards = (maxDetourSec + 15) * 16
                            local scanEnd = math.min(#orderedNodes, horizonLimit)
                            local bestPos, bestDetour = nil, math.huge
                            for pos = minFloor, scanEnd do
                                local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                                local nextNode = orderedNodes[pos]
                                local nextLoc = nextNode and NodeLocation(nextNode)
                                local insLoc = BestNodeLocation(pNode, prevLoc, nextLoc, oracle, snapshot) or pLoc
                                if prevLoc and insLoc and (prevLoc.instanceID or 1) == (insLoc.instanceID or 1) then
                                    local doneBefore = buildDoneBefore(pos)
                                    if IsNodeSatisfied(pNode, doneBefore, graph, snapshot, collapsed) then
                                        local detour = nil
                                        local dA = LocationPairDistance(prevLoc, insLoc)
                                        if nextLoc and (nextLoc.instanceID or 1) == (prevLoc.instanceID or 1) then
                                            local dDirect = LocationPairDistance(prevLoc, nextLoc)
                                            local dB = LocationPairDistance(insLoc, nextLoc)
                                            if dDirect == math.huge or dA == math.huge or dB == math.huge or (dA + dB - dDirect) <= pickupMaxExtraYards then
                                                local directSec = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                                                local legA = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                                local legB = oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                                detour = (legA + legB) - directSec
                                            end
                                        elseif dA <= 150 then
                                            detour = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                        end
                                        if detour and detour <= maxDetourSec and (not bestPos or detour < (bestDetour - betterMargin)) then
                                            bestDetour = detour
                                            bestPos = pos
                                        end
                                    end
                                end
                            end
                            if bestPos then
                                table.insert(orderedNodes, bestPos, pNode)
                                if freeSlots ~= nil then
                                    freeSlots = freeSlots - 1
                                    canAcceptMore = freeSlots > 0
                                end
                            end
                        end
                    else
                    -- Gather future work locations (objectives, or distant finishers for non-self 0-obj quests)
                    local workLocs = {}
                    local hasObj = type(rec.objectives) == "table" and #rec.objectives > 0
                    if hasObj then
                        for _, obj in ipairs(rec.objectives) do
                            for _, ol in ipairs(obj.locations or {}) do
                                workLocs[#workLocs + 1] = ol
                            end
                        end
                    else
                        for _, fl in ipairs(rec.finishers or {}) do
                            if LocationPairDistance(pLoc, fl) > 60 then
                                workLocs[#workLocs + 1] = fl
                            end
                        end
                    end

                    if #workLocs > 0 then
                        local firstMatchIdx = nil
                        local matchedOverlapKind, matchedWorkSave = nil, 0
                        horizonLimit = math.min(#orderedNodes, (self.EN_ROUTE_PICKUP_HORIZON_STEPS or 5) + 1)
                        for k = 1, horizonLimit do
                            local kn = orderedNodes[k]
                            if kn and kn.locations and kn.questID ~= pNode.questID then
                                local ovKind, ovSave = self:ComputePickupObjectiveOverlap(rec, kn, graph)
                                local matched = (ovKind ~= nil)
                                if not matched then
                                    for _, kl in ipairs(kn.locations) do
                                        for _, wl in ipairs(workLocs) do
                                            if LocationPairDistance(kl, wl) <= self.EN_ROUTE_PICKUP_MATCH_YARDS then
                                                matched = true
                                                break
                                            end
                                        end
                                        if matched then break end
                                    end
                                end
                                if matched then
                                    firstMatchIdx = k
                                    matchedOverlapKind = ovKind
                                    matchedWorkSave = ovSave or 0
                                    break
                                end
                            end
                        end

                        if firstMatchIdx then
                            local existingIdx = findIndexByID(pNode.id)
                            if not existingIdx or existingIdx > firstMatchIdx then
                                local baseDetour = self.EN_ROUTE_PICKUP_MAX_DETOUR_SEC or 18
                                local maxDetourSec = baseDetour
                                if matchedOverlapKind == "same_mob" or matchedOverlapKind == "same_item" then
                                    maxDetourSec = math.min(self.SYNERGY_SAME_MOB_MAX_DETOUR_SEC or 95, math.max(baseDetour, matchedWorkSave + 25))
                                elseif matchedOverlapKind == "same_area" then
                                    maxDetourSec = math.min(self.SYNERGY_SAME_AREA_MAX_DETOUR_SEC or 70, math.max(baseDetour, matchedWorkSave + 18))
                                end
                                local maxLegSec = self.SYNERGY_MAX_PICKUP_TRAVEL_SEC or 120
                                local pickupMaxExtraYards = (maxDetourSec + 15) * 16
                                local bestPos, bestDetour = nil, math.huge
                                for pos = minFloor, firstMatchIdx do
                                    if maybeYield then maybeYield() end
                                    local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                                    local nextNode = orderedNodes[pos]
                                    local nextLoc = nextNode and NodeLocation(nextNode)
                                    local insLoc = BestNodeLocation(pNode, prevLoc, nextLoc, oracle, snapshot) or pLoc
                                    if prevLoc and nextLoc and insLoc
                                        and (prevLoc.instanceID or 1) == (nextLoc.instanceID or 1)
                                        and (insLoc.instanceID or 1) == (prevLoc.instanceID or 1)
                                    then
                                        local dDirect = LocationPairDistance(prevLoc, nextLoc)
                                        local dA = LocationPairDistance(prevLoc, insLoc)
                                        local dB = LocationPairDistance(insLoc, nextLoc)
                                        if dDirect == math.huge or dA == math.huge or dB == math.huge or (dA + dB - dDirect) <= pickupMaxExtraYards then
                                            local doneBefore = buildDoneBefore(pos)
                                            if IsNodeSatisfied(pNode, doneBefore, graph, snapshot, collapsed) then
                                                local directSec = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                                                local legA, legAMode = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                                local legB = oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                                local detour = (legA + legB) - directSec
                                                local badLegMode = (hoW and hoW.IsLongTransportMode and hoW:IsLongTransportMode(legAMode))
                                                    or (legAMode == "taxi")
                                                local committedOK = not (committedJourneyActive and pos == minFloor)
                                                    or (hoW and hoW.CanInterruptWithEnRoute and hoW:CanInterruptWithEnRoute(insLoc, legA, legAMode, detour, snapshot))
                                                if not badLegMode and committedOK and detour <= maxDetourSec and (detour <= baseDetour or legA <= maxLegSec) then
                                                    if not bestPos or detour < (bestDetour - betterMargin) then
                                                        bestDetour = detour
                                                        bestPos = pos
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                if bestPos then
                                    if existingIdx and existingIdx > bestPos then
                                        table.remove(orderedNodes, existingIdx)
                                        table.insert(orderedNodes, bestPos, pNode)
                                    elseif not existingIdx then
                                        table.insert(orderedNodes, bestPos, pNode)
                                        if freeSlots ~= nil then
                                            freeSlots = freeSlots - 1
                                            canAcceptMore = freeSlots > 0
                                        end
                                    end
                                end
                            end
                        end
                    end
                    end
                    -- Pass-by '!' weaving: if the player will ride right past an eligible level-appropriate pickup (already planned later or whose work lies in the upcoming <=1200y corridor), grab it on the way
                    local pLvlPass = (snapshot and snapshot.level) or 1
                    local qLvlPass = rec.questLevel or rec.minLevel or pLvlPass
                    local isOkPassLevel = (not isSkippedGrey) and (qLvlPass - pLvlPass) <= 3 and not (strictOutdoor and rec.isElite == true and not (snapshot and snapshot.inGroup))
                    local existingPassIdx = findIndexByID(pNode.id)
                    local withinCorridorWork = existingPassIdx ~= nil
                    if not withinCorridorWork and #orderedNodes >= 1 then
                        local wScanLim = math.min(#orderedNodes, 6)
                        if type(rec.objectives) == "table" and #rec.objectives > 0 then
                            for _, ob in ipairs(rec.objectives) do
                                for _, wl in ipairs(ob.locations or {}) do
                                    for wk = 1, wScanLim do
                                        local kn = orderedNodes[wk]
                                        if kn and kn.locations then
                                            for _, kl in ipairs(kn.locations) do
                                                if LocationPairDistance(wl, kl) <= 1200 then
                                                    withinCorridorWork = true
                                                    break
                                                end
                                            end
                                        end
                                        if withinCorridorWork then break end
                                    end
                                    if withinCorridorWork then break end
                                end
                                if withinCorridorWork then break end
                            end
                        end
                    end
                    local inLeadingHubPrefix = false
                    if existingPassIdx then
                        inLeadingHubPrefix = true
                        for pk = 1, existingPassIdx - 1 do
                            local pn = orderedNodes[pk]
                            if pn and pn.kind ~= "pickup" and pn.kind ~= "turnin" then
                                inLeadingHubPrefix = false
                                break
                            end
                        end
                    end
                    if canAcceptMore and (freeSlots == nil or freeSlots >= 4) and isOkPassLevel
                        and withinCorridorWork
                        and not inLeadingHubPrefix
                        and (not opts.isStabilize or existingPassIdx == nil)
                        and (existingPassIdx == nil or existingPassIdx > 1)
                        and #orderedNodes >= 1 and startPos
                    then
                        local passDetourMax = self.EN_ROUTE_PASSBY_PICKUP_DETOUR_SEC or 9
                        local passYardsMax = self.EN_ROUTE_PASSBY_PICKUP_YARDS or 95
                        local passHorizon = math.min(#orderedNodes, existingPassIdx and (existingPassIdx - 1) or 6, 6)
                        local bestPassPos, bestPassDetour = nil, math.huge
                        for pos = minFloor, passHorizon do
                            if maybeYield then maybeYield() end
                            local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                            local nextNode = orderedNodes[pos]
                            local nextLoc = nextNode and NodeLocation(nextNode)
                            local insLoc = BestNodeLocation(pNode, prevLoc, nextLoc, oracle, snapshot) or pLoc
                            if prevLoc and insLoc and (prevLoc.instanceID or 1) == (insLoc.instanceID or 1) then
                                local doneBefore = buildDoneBefore(pos)
                                if IsNodeSatisfied(pNode, doneBefore, graph, snapshot, collapsed) then
                                    local dA = LocationPairDistance(prevLoc, insLoc)
                                    local detour = nil
                                    if nextLoc and (nextLoc.instanceID or 1) == (prevLoc.instanceID or 1) then
                                        local dDirect = LocationPairDistance(prevLoc, nextLoc)
                                        local dB = LocationPairDistance(insLoc, nextLoc)
                                        if dDirect == math.huge or (dDirect >= 90 and (dA == math.huge or dB == math.huge or (dA + dB - dDirect) <= passYardsMax)) then
                                            local directSec = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                                            local legA, legAMode = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                            local legB = oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                            detour = (legA + legB) - directSec
                                            if (hoW and hoW.IsLongTransportMode and hoW:IsLongTransportMode(legAMode))
                                                or legAMode == "taxi"
                                                or (committedJourneyActive and pos == minFloor and hoW and not hoW:CanInterruptWithEnRoute(insLoc, legA, legAMode, detour, snapshot))
                                            then
                                                detour = nil
                                            end
                                        end
                                    elseif pos == 1 and dA <= 115 then
                                        local legA, legAMode = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                        if not ((hoW and hoW.IsLongTransportMode and hoW:IsLongTransportMode(legAMode)) or legAMode == "taxi")
                                            and (not committedJourneyActive or not hoW or hoW:CanInterruptWithEnRoute(insLoc, legA, legAMode, legA, snapshot))
                                        then
                                            detour = legA
                                        end
                                    end
                                    if detour and detour <= passDetourMax and (not bestPassPos or detour < (bestPassDetour - 1.5)) then
                                        bestPassDetour = detour
                                        bestPassPos = pos
                                    end
                                end
                            end
                        end
                        if bestPassPos then
                            if existingPassIdx and existingPassIdx > bestPassPos then
                                table.remove(orderedNodes, existingPassIdx)
                                table.insert(orderedNodes, bestPassPos, pNode)
                            elseif not existingPassIdx then
                                table.insert(orderedNodes, bestPassPos, pNode)
                                if freeSlots ~= nil then
                                    freeSlots = freeSlots - 1
                                    canAcceptMore = freeSlots > 0
                                end
                            end
                        end
                    end
                    if not canAcceptMore then break end
                end
            end
        end
    end

    -- Pass C: Geodesic hub-fiber stopover weaving (weaves ready turn-ins located in transfer hub fibers along multi-hop geodesics)
    if oracle and oracle.GetGeodesicHubs and oracle.GetTransitGraph then
        local readyTurnins = {}
        local readyByID = {}
        for _, tNode in ipairs(readyNodes) do
            local tRec = tNode.questID and graph.quests and graph.quests[tNode.questID]
            local isSpecialTurnin = tNode.isInteriorFinisher or tNode.isMissingFinisher
                or (tRec and (tRec.hasInteriorFinisher or tRec.hasMissingFinisher))
            if tNode.kind == "turnin" and not isSpecialTurnin and not isBlockedNode(tNode, true) and NodeLocation(tNode) then
                local existingIdx = findIndexByID(tNode.id)
                if not existingIdx or existingIdx > (minFloor + 1) then
                    readyTurnins[#readyTurnins + 1] = tNode
                    readyByID[tNode.id] = true
                end
            end
        end
        if #readyTurnins > 0 then
            local fibersByHub = self:BuildHubFiberIndex(readyTurnins, snapshot, oracle)
            if next(fibersByHub) ~= nil then
                local minLegSec = self.GEODESIC_STOPOVER_MIN_LEG_SEC or 90
                local pos = minFloor
                local legChecks = 0
                while pos <= #orderedNodes and legChecks < 4 do
                    if maybeYield then maybeYield() end
                    legChecks = legChecks + 1
                    local nextNode = orderedNodes[pos]
                    local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                    local nextLoc = nextNode and NodeLocation(nextNode)
                    if prevLoc and nextLoc then
                        local directSec = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                        if directSec and directSec >= minLegSec then
                            local doneBefore = buildDoneBefore(pos)
                            local exclude = {}
                            for k = 1, pos - 1 do
                                if orderedNodes[k] and orderedNodes[k].id then exclude[orderedNodes[k].id] = true end
                            end
                            local stopovers = self:FindGeodesicCorridorStopovers(prevLoc, nextLoc, fibersByHub, snapshot, oracle, doneBefore, graph, collapsed, exclude)
                            local inserted = 0
                            for _, stop in ipairs(stopovers) do
                                if maybeYield then maybeYield() end
                                local sNode = stop.node
                                local curIdx = findIndexByID(sNode.id)
                                if not curIdx or curIdx > (pos + inserted) then
                                    if not (nextNode and nextNode.questID == sNode.questID and (nextNode.kind == "pickup" or nextNode.kind == "objective")) then
                                        if curIdx then
                                            table.remove(orderedNodes, curIdx)
                                        end
                                        table.insert(orderedNodes, pos + inserted, sNode)
                                        inserted = inserted + 1
                                    end
                                end
                            end
                            pos = pos + inserted
                        end
                    end
                    pos = pos + 1
                end
            end
        end
    end

    return orderedNodes
end

local function BuildFlightNodePos(fpNode)
    local wx = fpNode.worldX or fpNode.x
    local wy = fpNode.worldY or fpNode.y
    local isWorld = (type(wx) == "number" and type(wy) == "number")
        and (fpNode.coordSpace == "world" or fpNode.mapX ~= nil or math.abs(wx) > 105 or math.abs(wy) > 105 or wx < 0 or wy < 0)
    return {
        uiMapID = fpNode.uiMapID,
        instanceID = fpNode.instanceID,
        x = fpNode.mapX or fpNode.x,
        y = fpNode.mapY or fpNode.y,
        mapX = fpNode.mapX,
        mapY = fpNode.mapY,
        worldX = isWorld and wx or nil,
        worldY = isWorld and wy or nil,
        coordSpace = isWorld and "world" or (fpNode.coordSpace or "map"),
    }
end

function RouteSolver:WeaveNearbyFlightDiscoveries(orderedNodes, startPos, snapshot, oracle, opts)
    if type(orderedNodes) ~= "table" or #orderedNodes == 0 or not startPos or not oracle or not snapshot then
        return orderedNodes
    end
    local deadKind = orderedNodes[1] and orderedNodes[1].kind
    if deadKind == "dead_release" or deadKind == "corpse_run" or deadKind == "spirit_healer" then
        return orderedNodes
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or type(net.FLIGHT_NODES) ~= "table" then
        return orderedNodes
    end

    opts = opts or {}
    local maybeYield = opts.maybeYield
    local skippedNodes = opts.skippedNodes or {}
    local faction = snapshot.faction or "Alliance"
    local maxDetourSec = self.EN_ROUTE_FP_MAX_DETOUR_SEC or 35
    local nearbyWalkSec = self.NEARBY_FP_MAX_WALK_SEC or 30
    local horizon = self.EN_ROUTE_FP_HORIZON_STEPS or 8
    local maxInsert = self.EN_ROUTE_FP_MAX_INSERT or 2

    local pinnedID = ResolvePinnedQuestID(snapshot, nil)
    local minFloor = (pinnedID and orderedNodes[1] and orderedNodes[1].questID == pinnedID) and 2 or 1
    local hoW = CR.Solver and CR.Solver.HorizonOrchestrator
    local committedJourneyActive = (opts.committedJourneyActive == true)

    local existing = {}
    for _, n in ipairs(orderedNodes) do
        if n and n.id then
            existing[n.id] = true
        end
    end

    local obsByInst = {}
    local candidates = {}
    for k in pairs(net.FLIGHT_NODES) do
        if type(k) == "number" then
            local fpNode = net.FLIGHT_NODES[k]
            local fpId = "discover_fp:" .. tostring(k)
            if fpNode and not existing[fpId] and not skippedNodes[fpId]
                and not fpNode.druidOnly and not fpNode.alwaysKnown
                and net:IsFactionMatch(fpNode.faction, faction)
            then
                local inst = fpNode.instanceID
                local obs = obsByInst[inst]
                if obs == nil then
                    obs = net:HasObservedFlightNetwork(inst, snapshot) == true
                    obsByInst[inst] = obs
                end
                if obs and not net:IsFlightNodeKnown(fpNode, snapshot) then
                    candidates[#candidates + 1] = fpNode
                end
            end
        end
    end
    if #candidates == 0 then
        return orderedNodes
    end
    table.sort(candidates, function(a, b) return a.nodeID < b.nodeID end)

    for _ = 1, maxInsert do
        if #orderedNodes < minFloor then break end
        local lastIsDungeon = orderedNodes[#orderedNodes] and orderedNodes[#orderedNodes].kind == "dungeon"
        local maxSlot = math.min(lastIsDungeon and #orderedNodes or (#orderedNodes + 1), horizon + 1)
        local bestFP, bestPos, bestRank = nil, nil, math.huge

        for _, fpNode in ipairs(candidates) do
            if maybeYield then maybeYield() end
            local nodeID = fpNode.nodeID
            local fpId = "discover_fp:" .. tostring(nodeID)
            if not existing[fpId] then
                local fpPos = BuildFlightNodePos(fpNode)
                for pos = minFloor, maxSlot do
                    local prevLoc = (pos == 1) and startPos or NodeLocation(orderedNodes[pos - 1])
                    local nextLoc = (pos <= #orderedNodes) and NodeLocation(orderedNodes[pos]) or nil
                    if prevLoc and (prevLoc.instanceID or 1) == (fpPos.instanceID or 1) then
                        local sameZonePrev = prevLoc.uiMapID ~= nil and fpPos.uiMapID ~= nil and prevLoc.uiMapID == fpPos.uiMapID
                        local dA = LocationPairDistance(prevLoc, fpPos)
                        if nextLoc then
                            local sameContNext = (nextLoc.instanceID or 1) == (fpPos.instanceID or 1)
                            local sameZoneNext = nextLoc.uiMapID ~= nil and fpPos.uiMapID ~= nil and nextLoc.uiMapID == fpPos.uiMapID
                            local dB = sameContNext and LocationPairDistance(fpPos, nextLoc) or math.huge
                            local localToEndpoints = sameZonePrev or sameZoneNext or (dA <= 450) or (dB <= 450)
                            if localToEndpoints and (sameContNext or (sameZonePrev and dA <= 450)) then
                                local passDist = true
                                if sameContNext then
                                    local dDirect = LocationPairDistance(prevLoc, nextLoc)
                                    if dA > 450 and dDirect ~= math.huge and (dA + dB - dDirect) > 950 then
                                        passDist = false
                                    end
                                end
                                if passDist then
                                    local directSec, directMode = oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                                    local legA = oracle:EstimateTravelSeconds(prevLoc, fpPos, snapshot)
                                    local legB = oracle:EstimateTravelSeconds(fpPos, nextLoc, snapshot)
                                    local detour = (legA + legB) - directSec
                                    if maybeYield then maybeYield() end
                                    local onTheWayOK = (directMode == "walk" and detour <= maxDetourSec and legA <= (directSec + 20))
                                    local nearbyOK = (sameZonePrev and legA <= nearbyWalkSec and detour <= 60)
                                    if onTheWayOK or nearbyOK then
                                        local rankScore = detour + (pos - 1) * 0.5
                                        if (rankScore < bestRank - 1e-6)
                                            or (math.abs(rankScore - bestRank) <= 1e-6 and bestFP and fpNode.nodeID < bestFP.nodeID)
                                        then
                                            bestRank = rankScore
                                            bestPos = pos
                                            bestFP = fpNode
                                        end
                                    end
                                end
                            end
                        elseif sameZonePrev and dA <= 400 then
                            local legA = oracle:EstimateTravelSeconds(prevLoc, fpPos, snapshot)
                            if legA <= nearbyWalkSec then
                                local rankScore = legA + (pos - 1) * 0.5
                                if (rankScore < bestRank - 1e-6)
                                    or (math.abs(rankScore - bestRank) <= 1e-6 and bestFP and fpNode.nodeID < bestFP.nodeID)
                                then
                                    bestRank = rankScore
                                    bestPos = pos
                                    bestFP = fpNode
                                end
                            end
                        end
                    end
                end
            end
        end

        if not bestFP or not bestPos then
            break
        end
        local fpPosBest = BuildFlightNodePos(bestFP)
        local discNode = {
            id = "discover_fp:" .. tostring(bestFP.nodeID),
            kind = "discover_fp",
            flightNode = bestFP,
            fpName = bestFP.name,
            uiMapID = bestFP.uiMapID,
            locations = { fpPosBest },
        }
        table.insert(orderedNodes, bestPos, discNode)
        existing[discNode.id] = true
    end

    return orderedNodes
end

local function IsHardLockedPickupState(st)
    if not st or st.status ~= "locked" then return false end
    local r = tostring(st.reason or "")
    if r == "" then return false end
    if r:sub(1, 11) == "prereq_all:" or r == "prereq_any" or r == "parent_quest" or r:sub(1, 8) == "min_rep:" then
        return false
    end
    return true
end

local _editDistA, _editDistB, _editDistDp = {}, {}, {}

function RouteSolver:ComputePrefixEditDistance(oldNodes, newNodes, horizon)
    local h = horizon or self.SWITCH_COST_PREFIX_HORIZON or 5
    local a, b = _editDistA, _editDistB
    local na = math.min(h, #(oldNodes or {}))
    for i = 1, na do
        local n = oldNodes[i]
        a[i] = (n and n.id) or ""
    end
    local nb = math.min(h, #(newNodes or {}))
    for i = 1, nb do
        local n = newNodes[i]
        b[i] = (n and n.id) or ""
    end
    if na == 0 and nb == 0 then return 0, 0 end
    local dp = _editDistDp
    for i = 0, na do
        local row = dp[i]
        if not row then row = {}; dp[i] = row end
        row[0] = i
    end
    local row0 = dp[0]
    for j = 1, nb do row0[j] = j end
    for i = 1, na do
        local rowI = dp[i]
        local rowPrev = dp[i - 1]
        local ai = a[i]
        for j = 1, nb do
            local cost = (ai == b[j]) and 0 or 1
            local del = rowPrev[j] + 1
            local ins = rowI[j - 1] + 1
            local sub = rowPrev[j - 1] + cost
            local m = (del < ins) and del or ins
            rowI[j] = (sub < m) and sub or m
        end
    end
    local raw = dp[na][nb]
    local maxLen = math.max(1, math.max(na, nb))
    return raw, raw / maxLen
end

function RouteSolver:EvaluatePlanSwitch(keptNodes, freshNodes, snapshot, oracle, opts)
    local oldHead = keptNodes and keptNodes[1]
    local newHead = freshNodes and freshNodes[1]
    if not oldHead or not newHead or not oracle or not snapshot or not snapshot.position then
        return { shouldSwitch = false, gainSec = 0, activationEnergy = math.huge, tier = 3, editDist = 0, editRatio = 0 }
    end

    local ho = CR.Solver and CR.Solver.HorizonOrchestrator
    if opts and opts.committedJourneyEngaged == true then
        local rawEdit, editRatio = self:ComputePrefixEditDistance(keptNodes, freshNodes, self.SWITCH_COST_PREFIX_HORIZON)
        return {
            shouldSwitch = false,
            gainSec = 0,
            activationEnergy = math.huge,
            tier = 3,
            editDist = rawEdit,
            editRatio = editRatio,
        }
    end

    local hCount = math.min(4, math.max(#keptNodes, #freshNodes))
    local function prefixTravel(seq)
        local total = 0
        local cur = snapshot.position
        for i = 1, math.min(hCount, #seq) do
            local loc = NodeLocation(seq[i])
            if loc then
                total = total + (oracle:EstimateTravelSeconds(cur, loc, snapshot) or 0)
                cur = loc
            end
        end
        return total
    end

    local oldSec = prefixTravel(keptNodes)
    local newSec = prefixTravel(freshNodes)

    local oldLoc = NodeLocation(oldHead)
    local newLoc = NodeLocation(newHead)
    local oldHeadTravel, oldHeadMode = 0, "walk"
    if oldLoc then
        oldHeadTravel, oldHeadMode = oracle:EstimateTravelSeconds(snapshot.position, oldLoc, snapshot)
    end
    local newHeadTravel, newHeadMode = 0, "walk"
    if newLoc then
        newHeadTravel, newHeadMode = oracle:EstimateTravelSeconds(snapshot.position, newLoc, snapshot)
    end

    local tier, baseEnergy = 3, self.SWITCH_COST_CROSS_CONTINENT_SEC or 270
    if oldLoc and newLoc then
        local oInst = oldLoc.instanceID or 1
        local nInst = newLoc.instanceID or 1
        if oInst == nInst and oldLoc.uiMapID ~= nil and newLoc.uiMapID ~= nil and oldLoc.uiMapID == newLoc.uiMapID then
            tier = 1
            baseEnergy = self.SWITCH_COST_SAME_ZONE_SEC or 60
        elseif oInst == nInst then
            tier = 2
            baseEnergy = self.SWITCH_COST_CROSS_ZONE_SEC or 150
        else
            tier = 3
            baseEnergy = self.SWITCH_COST_CROSS_CONTINENT_SEC or 270
        end
    end

    local rawEdit, editRatio = self:ComputePrefixEditDistance(keptNodes, freshNodes, self.SWITCH_COST_PREFIX_HORIZON)
    local activationEnergy = baseEnergy + (self.SWITCH_COST_EDIT_WEIGHT_SEC or 90) * editRatio
    local isLongOld = (ho and ho.IsLongTransportMode and ho:IsLongTransportMode(oldHeadMode)) == true
    local crossContHead = oldLoc and newLoc and ((oldLoc.instanceID or 1) ~= (newLoc.instanceID or 1))
    if newHeadMode == "hearth" and (crossContHead or isLongOld or (opts and opts.committedJourneyActive)) then
        local revPen = (ho and ho.HEARTH_REVERSAL_SWITCH_PENALTY_SEC) or self.HEARTH_REVERSAL_SWITCH_PENALTY_SEC or 300
        activationEnergy = activationEnergy + revPen + ((opts and opts.sunkSec) or 0)
        local oldInFreshPrefix = false
        for i = 1, math.min(hCount, #freshNodes) do
            if freshNodes[i] and freshNodes[i].id == oldHead.id then
                oldInFreshPrefix = true
                break
            end
        end
        if not oldInFreshPrefix then
            newSec = newSec + math.min(180, oldHeadTravel or 0)
        end
    end

    local gainSec = oldSec - newSec
    return {
        shouldSwitch = (gainSec > activationEnergy),
        gainSec = gainSec,
        activationEnergy = activationEnergy,
        tier = tier,
        editDist = rawEdit,
        editRatio = editRatio,
    }
end

--- Preserves the committed step sequence across passive updates & inter-step travel so next steps do not reshuffle mid-route.
local function IsNodeAllowedForPlanMode(planMode, planPreset, pinnedID, graph, nodeStates, snapshot, planMeta, node, qRec, cqpCfg)
    if not node then return false end
    if node.kind == "discover_fp" then
        return false
    end
    if node.kind == "pickup" and IsHardLockedPickupState(nodeStates and nodeStates[node.id]) then
        return false
    end
    local strictOutdoor = (planMode == "auto" and (planPreset == "leveling" or planPreset == "gold"))
    local isTurninAll = (planMode == "auto" and planPreset == "turnins")
        or (planMode == "dungeon_prep" and planMeta and planMeta.postDungeonTurnin == true)
    local isDungeonPrep = (planMode == "dungeon_prep")
    if strictOutdoor then
        if node.kind == "dungeon" then return false end
        if qRec and qRec.isDungeon then
            if node.kind == "objective" then return false end
            if node.kind == "turnin" and (node.isInteriorFinisher or qRec.hasInteriorFinisher) then return false end
        end
        if (node.kind == "objective" or node.kind == "turnin") and #(node.locations or {}) == 0 then
            return false
        end
        local stabLevel = (snapshot and snapshot.level) or 1
        local cmStab = CR.Solver and CR.Solver.CostModel
        local cqpStab = CR.Solver and CR.Solver.ClassQuestPlanner
        local cqpEnabledStab = cqpStab and cqpStab:IsEnabled(cqpCfg)
        if qRec and (node.kind == "objective" or node.kind == "pickup") and node.questID ~= pinnedID then
            if cmStab then
                local _, xpMeta = cmStab:ComputeEffectiveQuestXP(qRec, stabLevel, snapshot, nil, node.kind == "objective")
                if xpMeta and xpMeta.isGrey then
                    local isCritClass = cqpEnabledStab
                        and cqpStab:EvaluateTiming(qRec, stabLevel, node.kind == "objective", node.questID) == "active_critical"
                    local ppStab = CR.Solver and CR.Solver.ProfessionPlanner
                    local isStarterProf = ppStab and ppStab:IsEnabled(cqpCfg)
                        and ppStab:EvaluateTiming(qRec, snapshot, node.kind == "objective", node.questID) == "active_starter"
                    if not isCritClass and not isStarterProf and not cmStab:IsWorthwhileGreyBridge(qRec, stabLevel, snapshot, nil, graph, 120) then
                        return false
                    end
                end
            elseif CR.Solver and CR.Solver.Scoring and CR.Solver.Scoring:EstimateQuestXP(qRec, stabLevel) <= 0 then
                return false
            end
        end
    elseif isTurninAll then
        if node.kind ~= "turnin" then return false end
        if node.isInteriorFinisher or node.isMissingFinisher then return false end
        if qRec and (qRec.hasInteriorFinisher or qRec.hasMissingFinisher) then return false end
    elseif isDungeonPrep and planMeta then
        if qRec and qRec.isDungeon and node.kind ~= "pickup" then return false end
        if node.kind == "dungeon" and planMeta.dungeonID and node.dungeonID ~= planMeta.dungeonID then
            return false
        end
        if node.kind ~= "dungeon" then
            local qID = node.questID
            local inPrepClosure = qID and (
                (planMeta.dungeonPickupOnlySet and planMeta.dungeonPickupOnlySet[qID])
                or (planMeta.outsidePrereqSet and planMeta.outsidePrereqSet[qID])
                or (planMeta.closureSet and planMeta.closureSet[qID])
            )
            if not inPrepClosure then
                local isCompletedTurnin = (node.kind == "turnin")
                    and not node.isInteriorFinisher and not node.isMissingFinisher
                    and not (qRec and (qRec.hasInteriorFinisher or qRec.hasMissingFinisher))
                    and snapshot and snapshot.activeQuests and qID and snapshot.activeQuests[qID]
                    and snapshot.activeQuests[qID].isComplete == true
                if not isCompletedTurnin then
                    return false
                end
            end
        end
    end
    return true
end

local function IsChainLockedNodeValidInPrefix(gNode, st, presentIDs, graph, snapshot)
    if not gNode or not st or st.status ~= "locked" then return false end
    local r = tostring(st.reason or "")
    if r:sub(1, 11) ~= "prereq_all:" and r ~= "prereq_any" then
        return false
    end
    local rec = gNode.questID and graph and graph.quests and graph.quests[gNode.questID]
    if not rec then return false end
    return AreQuestPrereqsSatisfied(rec, presentIDs or {}, snapshot, { unlockByFaction = nil })
end

function RouteSolver:StabilizePlan(prevPlan, freshPlan, collapsed, snapshot, opts)
    if type(freshPlan) ~= "table" then return freshPlan end
    opts = opts or {}
    local maybeYield = opts.maybeYield
    local modeSig = opts.modeSignature or self:ComputeModeSignature(freshPlan)
    local curInst = (snapshot and snapshot.position and snapshot.position.instanceID) or 1
    local currActiveList, currActiveSet = ExtractActiveQuestIDs(snapshot)

    freshPlan.modeSignature = modeSig
    freshPlan.originInstanceID = curInst
    freshPlan.activeQuestIDs = freshPlan.activeQuestIDs or currActiveList

    if opts.forceReplan == true
        or type(prevPlan) ~= "table"
        or prevPlan.modeSignature ~= modeSig
        or freshPlan.dungeonCompleted == true
        or freshPlan.noDungeonSelected == true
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
    local skippedActiveQuests = opts.skippedActiveQuests or {}
    local stabYield = opts.maybeYield
    local graph = collapsed.graph
    local nodeStates = collapsed.nodeStates
    local oracle = opts.oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    local questAPI = CR.Compat and CR.Compat.QuestAPI

    local function isCompletedQuest(qID)
        if not qID then return false end
        if snapshot and snapshot.completedQuests and snapshot.completedQuests[qID] ~= nil then
            return snapshot.completedQuests[qID] == true
        end
        if questAPI and questAPI.IsQuestCompleted then
            return questAPI:IsQuestCompleted(qID) == true
        end
        return false
    end

    local prevActiveSet = nil
    if type(prevPlan.activeQuestIDs) == "table" then
        prevActiveSet = {}
        for _, qID in ipairs(prevPlan.activeQuestIDs) do
            if type(qID) == "number" and qID > 0 then
                prevActiveSet[qID] = true
            end
        end
    end

    local newlyAcceptedQuests = {}
    local newlyTurnedInQuests = {}
    for qID in pairs(opts.acceptedQuests or {}) do
        newlyAcceptedQuests[qID] = true
    end
    for qID in pairs(opts.turnedInQuests or {}) do
        newlyTurnedInQuests[qID] = true
    end
    if prevActiveSet then
        for qID in pairs(currActiveSet) do
            if not prevActiveSet[qID] then
                newlyAcceptedQuests[qID] = true
            end
        end
        for qID in pairs(prevActiveSet) do
            if not currActiveSet[qID] and isCompletedQuest(qID) then
                newlyTurnedInQuests[qID] = true
            end
        end
    end
    for _, prevNode in ipairs(prevPlan.orderedNodes) do
        if prevNode and prevNode.questID then
            if prevNode.kind == "pickup" and currActiveSet[prevNode.questID] then
                newlyAcceptedQuests[prevNode.questID] = true
            elseif prevNode.kind == "turnin" and not currActiveSet[prevNode.questID] and isCompletedQuest(prevNode.questID) then
                newlyTurnedInQuests[prevNode.questID] = true
            end
        end
    end

    local isTurninAll = (freshPlan.mode == "auto" and freshPlan.preset == "turnins")
        or (freshPlan.mode == "dungeon_prep" and freshPlan.postDungeonTurnin == true)
    local followUpQuests = {}
    if not isTurninAll and next(newlyTurnedInQuests) ~= nil and type(graph.quests) == "table" then
        local turnedInFactions = {}
        local turnedInLocs = {}
        for qID in pairs(newlyTurnedInQuests) do
            local rec = graph.quests[qID]
            if rec then
                for _, rep in ipairs(rec.rewardRep or {}) do
                    if type(rep.factionID) == "number" then
                        turnedInFactions[rep.factionID] = true
                    end
                end
                for _, loc in ipairs(rec.finishers or rec.starters or {}) do
                    turnedInLocs[#turnedInLocs + 1] = loc
                end
            end
        end

        local sortedQIDs = SortedNumericKeys(graph.quests)
        local hop1 = {}
        for _, qID in ipairs(sortedQIDs) do
            if maybeYield then maybeYield() end
            local rec = graph.quests[qID]
            if rec then
                local linked = false
                for _, preID in ipairs(rec.prereqAll or {}) do
                    if newlyTurnedInQuests[preID] then linked = true; break end
                end
                if not linked then
                    for _, preID in ipairs(rec.prereqAny or {}) do
                        if newlyTurnedInQuests[preID] then linked = true; break end
                    end
                end
                if not linked and rec.parentQuestID and newlyTurnedInQuests[rec.parentQuestID] then
                    linked = true
                end
                if not linked then
                    for _, gate in ipairs({ rec.minRep, rec.finisherMinRep }) do
                        if gate and gate.factionID and turnedInFactions[gate.factionID] then
                            linked = true
                            break
                        end
                    end
                end
                if not linked and not currActiveSet[qID] then
                    local pNode = graph.nodes and graph.nodes["pickup:" .. tostring(qID)]
                    for _, sLoc in ipairs((pNode and pNode.locations) or {}) do
                        if snapshot and snapshot.position and LocationPairDistance(snapshot.position, sLoc) <= 60 then
                            linked = true
                            break
                        end
                        for _, tLoc in ipairs(turnedInLocs) do
                            if LocationPairDistance(tLoc, sLoc) <= 60 then
                                linked = true
                                break
                            end
                        end
                        if linked then break end
                    end
                end
                if linked then
                    hop1[qID] = true
                    followUpQuests[qID] = true
                end
            end
        end

        if next(hop1) ~= nil then
            for _, qID in ipairs(sortedQIDs) do
                if not followUpQuests[qID] then
                    local rec = graph.quests[qID]
                    if rec then
                        local linked = false
                        for _, preID in ipairs(rec.prereqAll or {}) do
                            if hop1[preID] then linked = true; break end
                        end
                        if not linked then
                            for _, preID in ipairs(rec.prereqAny or {}) do
                                if hop1[preID] then linked = true; break end
                            end
                        end
                        if not linked and rec.parentQuestID and hop1[rec.parentQuestID] then
                            linked = true
                        end
                        if linked then
                            followUpQuests[qID] = true
                        end
                    end
                end
            end
        end
    end

    local pinnedID = ResolvePinnedQuestID(snapshot, opts and opts.config)
    local cqpCfg = (opts and opts.config) or (CR.Config and CR.Config.GetAll and CR.Config:GetAll())
    local function isAllowedInPlan(node, qRec)
        return IsNodeAllowedForPlanMode(freshPlan.mode, freshPlan.preset, pinnedID, graph, nodeStates, snapshot, freshPlan, node, qRec, cqpCfg)
    end

    local kept = {}
    local presentIDs = {}

    local function isSkipped(id, qID)
        if id and skippedNodes[id] then return true end
        if qID and (skippedQuests[qID] or skippedActiveQuests[qID]) then return true end
        return false
    end

    for pIdx, prevNode in ipairs(prevPlan.orderedNodes) do
        if stabYield and (pIdx % 6 == 0) then stabYield() end
        local k = prevNode and prevNode.kind
        local isEphemeral = (k == "vendor" or k == "auction" or k == "bind_hearth" or k == "dead_release" or k == "corpse_run" or k == "spirit_healer" or k == "prof_trainer" or k == "prof_recipe")
        local dropNewlyAccepted = prevNode and prevNode.questID
            and newlyAcceptedQuests[prevNode.questID] == true
            and prevNode.questID ~= pinnedID
        if prevNode and prevNode.id and not isEphemeral
            and (not isTurninAll or prevNode.kind == "turnin")
            and not isSkipped(prevNode.id, prevNode.questID)
            and not dropNewlyAccepted
        then
            if prevNode.kind == "dungeon" then
                local fn = freshByID[prevNode.id]
                if fn and isAllowedInPlan(fn, nil) then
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
                        if gNode and st and st.status ~= "done" and st.status ~= "locked" and st.status ~= "skipped" then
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
                local qRec = prevNode.questID and graph.quests and graph.quests[prevNode.questID]
                if #remIndices >= 1 and baseNode and isAllowedInPlan(baseNode, qRec) then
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
                local qRec = prevNode.questID and graph.quests and graph.quests[prevNode.questID]
                local chainOk = IsChainLockedNodeValidInPrefix(gNode, st, presentIDs, graph, snapshot)
                if gNode and st and st.status ~= "done" and st.status ~= "skipped" and (st.status ~= "locked" or chainOk) and isAllowedInPlan(gNode, qRec) then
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
    if head.kind == "dungeon" then
        if not IsNodeSatisfied(head, {}, graph, snapshot, collapsed) then
            return freshPlan
        end
    else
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

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local curMapID = snapshot and snapshot.position and snapshot.position.uiMapID
    local inTransitSub = net and net.IsTransitSubInstance and net:IsTransitSubInstance(curInst, curMapID) or false
    if inTransitSub and prevPlan and prevPlan.originInstanceID then
        freshPlan.originInstanceID = prevPlan.originInstanceID
    end

    local hoS = CR.Solver and CR.Solver.HorizonOrchestrator
    local headLocCached, freshHeadCached, freshLocCached = nil, freshNodes[1], nil
    local headTravelCached, headModeCached = nil, nil
    if oracle and snapshot and snapshot.position then
        headLocCached = BestNodeLocation(head, snapshot.position, nil, oracle, snapshot, graph) or NodeLocation(head)
        freshLocCached = freshHeadCached and (BestNodeLocation(freshHeadCached, snapshot.position, nil, oracle, snapshot, graph) or NodeLocation(freshHeadCached))
        if headLocCached then
            headTravelCached, headModeCached = oracle:EstimateTravelSeconds(snapshot.position, headLocCached, snapshot)
        end
    end
    local committedActive, committedEngaged, committedSunkSec, updatedArc = false, false, 0, nil
    if hoS and hoS.EvaluateCommittedArc and snapshot and snapshot.position then
        committedActive, committedEngaged, committedSunkSec, updatedArc = hoS:EvaluateCommittedArc(
            prevPlan, head, headLocCached, headTravelCached, headModeCached, freshLocCached, snapshot
        )
    end

    -- Continent-abandonment escape hatch: if player manually hearthed/teleported away from prev continent
    if not committedActive and not inTransitSub and not (snapshot and snapshot.onTaxi) and prevPlan.originInstanceID then
        local headLoc = headLocCached or NodeLocation(head)
        local headInst = headLoc and headLoc.instanceID
        local freshHead = freshHeadCached
        local freshLoc = freshLocCached or NodeLocation(freshHead)
        local freshInst = freshLoc and freshLoc.instanceID
        if headInst and prevPlan.originInstanceID == headInst and curInst ~= headInst and freshInst == curInst then
            return freshPlan
        end
    end

    -- Local-opportunity escape hatches: never keep a stale far-away head locked when much closer
    -- newly accepted / follow-up quests or local work exists in the current area.
    if not inTransitSub and not (snapshot and snapshot.onTaxi) and oracle and snapshot and snapshot.position and head.questID ~= pinnedID then
        local headLoc = headLocCached or BestNodeLocation(head, snapshot.position, nil, oracle, snapshot, graph) or NodeLocation(head)
        local freshHead = freshHeadCached
        local freshLoc = freshLocCached or (freshHead and (BestNodeLocation(freshHead, snapshot.position, nil, oracle, snapshot, graph) or NodeLocation(freshHead)))
        if headLoc and freshLoc and freshHead.id ~= head.id then
            local headTravel, headMode = headTravelCached, headModeCached
            if not headTravel then
                headTravel, headMode = oracle:EstimateTravelSeconds(snapshot.position, headLoc, snapshot)
            end
            local freshTravel, freshMode = oracle:EstimateTravelSeconds(snapshot.position, freshLoc, snapshot)
            if headTravel and freshTravel then
                if headMode == "hearth" and freshMode ~= "hearth"
                    and headLoc.uiMapID ~= nil and snapshot.position.uiMapID == headLoc.uiMapID
                    and freshLoc.uiMapID == snapshot.position.uiMapID
                then
                    return freshPlan
                end
                local isFreshLongTransport = (hoS and hoS.IsLongTransportMode and hoS:IsLongTransportMode(freshMode)) == true
                local freshSameZone = (freshLoc.uiMapID ~= nil and snapshot.position.uiMapID ~= nil
                    and freshLoc.uiMapID == snapshot.position.uiMapID
                    and (freshLoc.instanceID or 1) == (snapshot.position.instanceID or 1))
                local blockEscapeHatches = committedActive and (committedEngaged or isFreshLongTransport or not freshSameZone)
                local effHeadTravel = headTravel
                if headMode == "hearth" then
                    local noHsSnap = {}
                    for k, v in pairs(snapshot) do
                        noHsSnap[k] = v
                    end
                    noHsSnap.hearthReady = false
                    local headWalkTravel = oracle:EstimateTravelSeconds(snapshot.position, headLoc, noHsSnap)
                    if type(headWalkTravel) == "number" and headWalkTravel > effHeadTravel then
                        effHeadTravel = headWalkTravel
                    end
                end
                if not blockEscapeHatches then
                    if not isFreshLongTransport
                        and (next(newlyAcceptedQuests) ~= nil or next(followUpQuests) ~= nil)
                        and freshTravel <= 40 and effHeadTravel >= 50 and freshTravel <= (effHeadTravel - 25)
                    then
                        return freshPlan
                    end
                    if head.kind ~= "turnin" and freshHead.kind == "pickup" and freshSameZone then
                        local hubR = self.HUB_SWEEP_RADIUS_YARDS or 195
                        local dFreshHub = LocationPairDistance(snapshot.position, freshLoc)
                        local dHeadHub = LocationPairDistance(snapshot.position, headLoc)
                        if freshTravel <= 18 and dFreshHub <= hubR and effHeadTravel >= 32 and dHeadHub >= 240 then
                            return freshPlan
                        end
                    end
                    if head.kind == "pickup" and effHeadTravel >= 55
                        and freshSameZone
                        and freshTravel <= 35 and freshTravel <= (effHeadTravel - 35)
                    then
                        return freshPlan
                    end
                    if head.kind == "pickup" and freshHead.kind == "objective"
                        and freshSameZone
                        and freshTravel <= 35 and effHeadTravel > (freshTravel + 5)
                    then
                        local hRec = head.questID and graph.quests and graph.quests[head.questID]
                        local hasOverlap = (hRec ~= nil) and (self:ComputePickupObjectiveOverlap(hRec, freshHead, graph) ~= nil)
                        if not hasOverlap or effHeadTravel > (self.SYNERGY_MAX_PICKUP_TRAVEL_SEC or 120) then
                            return freshPlan
                        end
                    end
                    if freshHead.kind == "objective" and head.kind == "turnin"
                        and freshHead.questID and freshHead.questID ~= head.questID
                        and graph and graph.nodes and headTravel > 2.5
                    then
                        local headTurnin = graph.nodes["turnin:" .. tostring(freshHead.questID)]
                        local headTurnLoc = headTurnin and (BestNodeLocation(headTurnin, headLoc, nil, oracle, snapshot, graph) or NodeLocation(headTurnin))
                        if headTurnin and NodesShareHubOrNPC(head, headLoc, headTurnin, headTurnLoc, self.HUB_BATCH_RADIUS_YARDS or 85) then
                            local syn = self:EvaluateTurninUnlockSynergy(
                                head, headLoc, { freshHead }, snapshot.position, graph, nil,
                                snapshot, collapsed, oracle, snapshot, nil, headTravel, headMode
                            )
                            if not (syn and syn.hasSynergy) then
                                return freshPlan
                            end
                        end
                    end
                    if not isFreshLongTransport and freshSameZone and freshHead.kind == "turnin" and freshTravel <= 45 then
                        if head.kind ~= "turnin"
                            and ((head.kind == "pickup" and freshTravel <= 35 and effHeadTravel >= (freshTravel + 10))
                                or (effHeadTravel >= 60 and freshTravel <= (effHeadTravel - 30)))
                        then
                            return freshPlan
                        end
                        if head.kind == "turnin"
                            and (not headLoc.uiMapID or headLoc.uiMapID ~= snapshot.position.uiMapID or effHeadTravel >= 90)
                            and freshTravel <= (effHeadTravel - 35)
                        then
                            return freshPlan
                        end
                    end
                    if freshHead.kind == "turnin"
                        and freshSameZone
                        and (not headLoc.uiMapID or headLoc.uiMapID ~= snapshot.position.uiMapID)
                        and effHeadTravel >= 120
                        and freshTravel <= (self.ZONE_DEPARTURE_TURNIN_MAX_LEG_SEC or 90)
                        and freshTravel <= (effHeadTravel * 0.50)
                    then
                        return freshPlan
                    end
                    local headGeoMeasured = oracle.LookupGeodesicWalkYards and oracle:LookupGeodesicWalkYards(snapshot.position, headLoc)
                    if not isFreshLongTransport and type(headGeoMeasured) == "number" and headGeoMeasured > 0
                        and effHeadTravel >= 110
                        and freshTravel <= (effHeadTravel - 55)
                        and freshTravel <= (effHeadTravel * 0.65)
                    then
                        return freshPlan
                    end
                    if freshTravel <= (effHeadTravel - 35) then
                        local evalSwitch = self:EvaluatePlanSwitch(kept, freshNodes, snapshot, oracle, {
                            committedJourneyActive = committedActive,
                            committedJourneyEngaged = committedEngaged,
                            sunkSec = committedSunkSec,
                        })
                        if evalSwitch then
                            if evalSwitch.tier >= 2 and evalSwitch.shouldSwitch then
                                return freshPlan
                            end
                            -- Pure reorder of already-committed turn-ins (e.g. [Haze of Evil, A Better Ingredient] ->
                            -- [A Better Ingredient, Haze of Evil]) or abandoning a committed taxi leg for a faster local walk:
                            -- allow Tier-1 switch when total prefix savings >= 60s without breaking general Tier-1 stability (Test 28).
                            local bothTurnins = (head.kind == "turnin" and freshHead.kind == "turnin")
                            local abandonedTaxi = (headMode == "taxi" and freshMode ~= "taxi")
                            if (bothTurnins or abandonedTaxi) and not isFreshLongTransport then
                                local freshInKept = false
                                for k = 2, math.min(6, #kept) do
                                    if kept[k] and kept[k].id == freshHead.id then
                                        freshInKept = true
                                        break
                                    end
                                end
                                local headInFresh = false
                                if freshInKept then
                                    for k = 2, math.min(6, #freshNodes) do
                                        if freshNodes[k] and freshNodes[k].id == head.id then
                                            headInFresh = true
                                            break
                                        end
                                    end
                                end
                                local reorderThresh = self.SWITCH_COST_SAME_ZONE_SEC or 60
                                if freshInKept and headInFresh and (evalSwitch.gainSec or 0) >= reorderThresh then
                                    return freshPlan
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- Class & starter profession milestone escape hatch: newly unlocked critical class or starter 101 quests preempt a stale committed plan
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    local ppEsc = CR.Solver and CR.Solver.ProfessionPlanner
    if not (snapshot and snapshot.onTaxi) and head.questID ~= pinnedID and freshNodes[1] and freshNodes[1].questID then
        local pLvl = (snapshot and snapshot.level) or 1
        local activeMap = (snapshot and snapshot.activeQuests) or {}
        local fRec = graph.quests and graph.quests[freshNodes[1].questID]
        local hRec = head.questID and graph.quests and graph.quests[head.questID]
        if cqp and cqp:IsEnabled(freshPlan) then
            local fTiming = fRec and cqp:EvaluateTiming(fRec, pLvl, activeMap[freshNodes[1].questID] ~= nil, freshNodes[1].questID)
            local hTiming = hRec and cqp:EvaluateTiming(hRec, pLvl, activeMap[head.questID] ~= nil, head.questID)
            if fTiming == "active_critical" and hTiming ~= "active_critical" then
                return freshPlan
            end
        end
        if ppEsc and ppEsc:IsEnabled(freshPlan) then
            local fPTiming = fRec and ppEsc:EvaluateTiming(fRec, snapshot, activeMap[freshNodes[1].questID] ~= nil, freshNodes[1].questID)
            local hPTiming = hRec and ppEsc:EvaluateTiming(hRec, snapshot, activeMap[head.questID] ~= nil, head.questID)
            local hCTiming = (cqp and cqp:IsEnabled(freshPlan) and hRec) and cqp:EvaluateTiming(hRec, pLvl, activeMap[head.questID] ~= nil, head.questID) or nil
            if fPTiming == "active_starter" and hPTiming ~= "active_starter" and hCTiming ~= "active_critical" then
                return freshPlan
            end
        end
    end

    -- Weave newly accepted quests, follow-ups, or tail steps via cheapest valid insertion
    local frontInsertedIDs = {}
    local hasFrontInsert = false
    for _, fNode in ipairs(freshNodes) do
        if maybeYield then maybeYield() end
        if fNode and fNode.id and (not isTurninAll or fNode.kind == "turnin") and not isSkipped(fNode.id, fNode.questID) then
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
                local fSt = nodeStates[fNode.id]
                local isActiveReady = (fNode.questID ~= nil) and (currActiveSet[fNode.questID] == true) and (fSt ~= nil and fSt.status == "ready")
                local isFrontEligible = (fNode.questID ~= nil)
                    and (newlyAcceptedQuests[fNode.questID] == true
                        or followUpQuests[fNode.questID] == true
                        or isActiveReady
                        or (fNode.kind == "pickup" and snapshot and snapshot.position and fLoc and LocationPairDistance(snapshot.position, fLoc) <= 220))
                local canEvaluate = oracle and fLoc and ((isFrontEligible and #kept >= 1) or (#kept > self.HARD_COMMIT_WINDOW))
                if canEvaluate then
                    local bestDetour = math.huge
                    local minPos, maxPos
                    if isFrontEligible then
                        minPos = (pinnedID and kept[1] and kept[1].questID == pinnedID and fNode.questID ~= pinnedID) and 2 or 1
                        if inTransitSub or (snapshot and snapshot.onTaxi) then
                            minPos = math.max(minPos, math.min(#kept + 1, 2))
                        end
                        maxPos = #kept + 1
                    else
                        minPos = self.HARD_COMMIT_WINDOW + 1
                        maxPos = math.min(#kept + 1, self.HARD_COMMIT_WINDOW + 12)
                    end
                    for pos = minPos, maxPos do
                        if maybeYield and ((pos - minPos) % 8 == 0) then maybeYield() end
                        local doneBefore = {}
                        for k = 1, pos - 1 do
                            MarkNodeDone(doneBefore, kept[k])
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
                            local prevLoc
                            if pos == 1 then
                                prevLoc = snapshot and snapshot.position
                            else
                                local hintFrom = (pos == 2) and (snapshot and snapshot.position) or nil
                                prevLoc = BestNodeLocation(kept[pos - 1], hintFrom, nil, oracle, snapshot) or NodeLocation(kept[pos - 1])
                            end
                            local nextNode = kept[pos]
                            local nextLoc = nextNode and (BestNodeLocation(nextNode, prevLoc, nil, oracle, snapshot) or NodeLocation(nextNode))
                            local insLoc = BestNodeLocation(fNode, prevLoc, nextLoc, oracle, snapshot) or fLoc
                            local detour
                            local legASec, legAMode
                            if prevLoc and nextLoc then
                                local legA, mA = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                legASec, legAMode = legA, mA
                                detour = legA
                                    + oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                    - oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                            elseif prevLoc then
                                local legA, mA = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                legASec, legAMode = legA, mA
                                detour = legA
                            end
                            if detour and pos == 1 then
                                if hoS and hoS.IsLongTransportMode and hoS:IsLongTransportMode(legAMode) then
                                    detour = nil
                                elseif committedActive then
                                    if not (hoS and hoS.CanInterruptWithEnRoute and hoS:CanInterruptWithEnRoute(insLoc, legASec, legAMode, detour, snapshot)) then
                                        detour = nil
                                    end
                                end
                            end
                            if detour and isFrontEligible then
                                if pos == 1 and prevLoc and oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot) <= 6 then
                                    detour = detour - 3.0
                                end
                                if (newlyAcceptedQuests[fNode.questID] or followUpQuests[fNode.questID]) and fLoc and fLoc.uiMapID then
                                    for k = 1, pos - 1 do
                                        local kl = NodeLocation(kept[k])
                                        if kl and kl.uiMapID and kl.uiMapID ~= fLoc.uiMapID then
                                            detour = detour + 40
                                            break
                                        end
                                    end
                                end
                                detour = detour - 0.15 * ((#kept + 2 - pos) / (#kept + 2))
                            end
                            if detour and fNode.kind == "turnin" and pos <= #kept and detour >= 5 and prevLoc then
                                local insTravel = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot) or 0
                                if insTravel > 2.5 then
                                    local laterSlice = {}
                                    for k = pos, math.min(#kept, pos + 6) do
                                        laterSlice[#laterSlice + 1] = kept[k]
                                    end
                                    if #laterSlice > 0 then
                                        local _, _, blocked = self:EvaluateSameHubTurninHoldback(
                                            fNode, insLoc, prevLoc, laterSlice, nil, nil,
                                            graph, doneBefore, snapshot, collapsed, oracle, snapshot, nil,
                                            insTravel, "walk", { isTurninAll = isTurninAll }
                                        )
                                        if blocked then
                                            detour = nil
                                        end
                                    end
                                end
                            end
                            if detour and detour < bestDetour then
                                bestDetour = detour
                                bestInsertPos = pos
                            end
                        end
                    end
                end
                table.insert(kept, bestInsertPos, fNode)
                if isFrontEligible then
                    frontInsertedIDs[fNode.id] = true
                    hasFrontInsert = true
                end
                presentIDs[fNode.id] = true
                if fNode.kind == "objective" and type(fNode.objectiveIndices) == "table" then
                    for _, idx in ipairs(fNode.objectiveIndices) do
                        presentIDs["obj:" .. tostring(fNode.questID) .. ":" .. tostring(idx)] = true
                    end
                end
            end
        end
    end

    if hasFrontInsert and oracle and snapshot and snapshot.position and #kept >= 2 then
        local minFloor = (pinnedID and kept[1] and kept[1].questID == pinnedID) and 2 or 1
        kept = PolishInsertedFrontBlocks(kept, frontInsertedIDs, snapshot.position, collapsed, snapshot, oracle, minFloor, maybeYield)
    end

    if not isTurninAll and oracle and snapshot and snapshot.position and #kept >= 1 then
        kept = self:WeaveEnRouteTurninsAndPickups(kept, snapshot.position, collapsed, snapshot, freshPlan, oracle, {
            isStabilize = true,
            committedJourneyActive = committedActive,
            maybeYield = maybeYield,
            skippedNodes = skippedNodes,
            skippedQuests = skippedQuests,
            skippedActiveQuests = skippedActiveQuests,
            closureSet = freshPlan.closureSet,
        })
    end
    if oracle and snapshot and snapshot.position and #kept >= 1 then
        kept = self:WeaveNearbyFlightDiscoveries(kept, snapshot.position, snapshot, oracle, {
            maybeYield = maybeYield,
            skippedNodes = skippedNodes,
        })
    end

    -- Promote immediate underfoot Step #2 (or #3 objective) when player is already standing on top of it and Step #1 is far away
    local promIdx = self:FindProximityPromotedIndex(kept, collapsed, snapshot)
    if promIdx and promIdx >= 2 then
        local allowPromo = true
        local pNode = kept[promIdx]
        local pLoc = NodeLocation(pNode)
        local pDist = (snapshot and snapshot.position and pNode) and MinNodeDistanceYards(pNode, snapshot.position) or math.huge
        local isUnderfootNpc = pNode and (pNode.kind == "pickup" or pNode.kind == "turnin")
            and pDist <= (self.PROXIMITY_ON_TOP_NPC_YARDS or 45)
        if freshPlan.preferredStartZoneID then
            local inPrefZone = (pLoc and pLoc.uiMapID == freshPlan.preferredStartZoneID) == true
            allowPromo = inPrefZone or isUnderfootNpc
        end
        if allowPromo and committedActive and not isUnderfootNpc then
            local pTravel, pMode = nil, nil
            if oracle and pLoc and snapshot and snapshot.position then
                pTravel, pMode = oracle:EstimateTravelSeconds(snapshot.position, pLoc, snapshot)
            end
            allowPromo = (hoS and hoS.CanInterruptWithEnRoute and hoS:CanInterruptWithEnRoute(pLoc, pTravel, pMode, pTravel, snapshot)) == true
        end
        if allowPromo then
            local promoted = table.remove(kept, promIdx)
            table.insert(kept, 1, promoted)
            freshPlan.proximityPromoted = true
        end
    end

    freshPlan.orderedNodes = kept
    if self.EnforceTimedQuestDeadlines then
        local timedStab, timedAlert = self:EnforceTimedQuestDeadlines(
            freshPlan.orderedNodes,
            snapshot and snapshot.position,
            collapsed,
            snapshot,
            oracle,
            {
                skippedQuests = skippedQuests,
                skippedNodes = skippedNodes,
                skippedActiveQuests = skippedActiveQuests,
            }
        )
        freshPlan.orderedNodes = timedStab
        freshPlan.timedQuestAlert = timedAlert
    end
    freshPlan.originInstanceID = prevPlan.originInstanceID or freshPlan.originInstanceID
    freshPlan.committedPreserved = true
    if not freshPlan.activeChapter and prevPlan.activeChapter then
        freshPlan.activeChapter = (hoS and hoS.CloneChapter) and hoS:CloneChapter(prevPlan.activeChapter) or prevPlan.activeChapter
    end
    if committedActive and updatedArc then
        local targetInHeadWindow = false
        for i = 1, math.min(3, #kept) do
            if kept[i] and kept[i].id == updatedArc.targetNodeID then
                targetInHeadWindow = true
                break
            end
        end
        if targetInHeadWindow then
            freshPlan.activeJourneyCommitment = updatedArc
        end
    end
    return freshPlan
end

function RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, config, oracle)
    oracle = oracle or CR.Navigation.TravelOracle
    if oracle then
        if oracle.ResetEstimateCache then
            oracle:ResetEstimateCache()
        elseif oracle.ClearCache then
            oracle:ClearCache(true, true)
        end
    end
    local budgetMs = (config and config.solverBudgetMs) or 6.5
    local activeBudgetMs = budgetMs
    local sliceStart = (_G.debugprofilestop and _G.debugprofilestop()) or 0
    local function maybeYield()
        if _G.debugprofilestop and (_G.debugprofilestop() - sliceStart) >= activeBudgetMs then
            coroutine.yield()
            sliceStart = _G.debugprofilestop()
        end
    end
    local curYieldFn = maybeYield
    local job = {
        status = "running",
        progress = 0,
        stage = "macro",
        plan = nil,
        _oracleBatch = {},
    }

    local co = coroutine.create(function()
        sliceStart = (_G.debugprofilestop and _G.debugprofilestop()) or 0

        local initialPos = (snapshot and snapshot.position) or { uiMapID = 1448, instanceID = 1, x = 0, y = 0 }
        local curPos = initialPos
        local curMode = (config and config.mode) or "auto"
        local rawCurPreset = (config and config.autoPreset) or "leveling"
        local curPreset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawCurPreset)) or rawCurPreset
        local isTurninAll = (curMode == "auto" and curPreset == "turnins")
        local autoPrioID, autoPrioKind = nil, nil
        if curMode == "auto" then
            if config and config.autoPriorityQuestID then
                autoPrioID = config.autoPriorityQuestID
                autoPrioKind = config.autoPriorityKind or "objective"
            elseif CR.Config and CR.Config.GetAutoPriorityQuestID then
                autoPrioID, autoPrioKind = CR.Config:GetAutoPriorityQuestID(snapshot)
            end
            if autoPrioID and autoPrioKind ~= "class_focus" and snapshot and type(snapshot.activeQuests) == "table" then
                local aqPrio = snapshot.activeQuests[autoPrioID]
                if not aqPrio or (autoPrioKind == "objective" and aqPrio.isComplete == true) then
                    autoPrioID, autoPrioKind = nil, nil
                end
            end
        end
        local function setProgress(p)
            if p and p > (job.progress or 0) then
                job.progress = math.min(0.99, p)
            end
        end

        setProgress(0.03)
        job.stage = "macro"
        if not isTurninAll and CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource
            and oracle and oracle.IsUnifiedMetricActive
        then
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            local wInit = (net and net.ToWorldPos and net:ToWorldPos(initialPos)) or initialPos
            local initInst = (wInit and wInit.instanceID) or 1
            if wInit and type(wInit.x) == "number" and type(wInit.y) == "number"
                and oracle:IsUnifiedMetricActive(initInst)
            then
                local seenBucket = {}
                local nearTargets = {}
                local maxWaveY = 1850
                local maxWaveY2 = maxWaveY * maxWaveY
                local function addWavePos(p)
                    if not p then return end
                    local wp = (net and net.ToWorldPos and net:ToWorldPos(p)) or p
                    if not wp or (wp.instanceID or 1) ~= initInst or type(wp.x) ~= "number" or type(wp.y) ~= "number" then
                        return
                    end
                    local dx = wp.x - wInit.x
                    local dy = wp.y - wInit.y
                    if (dx * dx + dy * dy) > maxWaveY2 then return end
                    local bx = math.floor(wp.x / 48 + 0.5)
                    local by = math.floor(wp.y / 48 + 0.5)
                    local bk = bx * 65536 + by
                    if seenBucket[bk] then return end
                    seenBucket[bk] = true
                    nearTargets[#nearTargets + 1] = { id = bk, pos = wp }
                end
                for _, c in ipairs(clusters or {}) do
                    addWavePos(c)
                end
                for _, n in ipairs((collapsed and collapsed.readyNodes) or {}) do
                    addWavePos(NodeLocation(n))
                end
                if #nearTargets >= 4 then
                    local ps
                    if CR.Config and type(CR.Config.GetEffectivePathSafety) == "function" then
                        ps = CR.Config:GetEffectivePathSafety(snapshot, wInit.uiMapID, wInit.uiMapID)
                    else
                        ps = (CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))) or 0.5
                    end
                    local mOpts = {
                        pathSafety = ps,
                        waterWalking = (snapshot and snapshot.canWaterWalk == true) or false,
                        hasAquaticForm = (snapshot and snapshot.hasAquaticForm == true) or false,
                    }
                    CR.ChronoNav.EstimateDistancesFromSource(initInst, wInit, nearTargets, maxWaveY, mOpts, maybeYield)
                    maybeYield()
                end
            end
        end
        local orderedClusters, closureSet, dungeonSpec, macroClusterBonus, prefZoneStatus, activeChapter, horizonChapters
        local isPostDungeonTurnin = false
        local isDungeonDoneOrUnselected = false
        if not isTurninAll then
            orderedClusters, closureSet, dungeonSpec, macroClusterBonus, prefZoneStatus, activeChapter, horizonChapters = BuildClusterOrder(clusters, curPos, snapshot, config, oracle, collapsed, maybeYield)
            maybeYield()
            isPostDungeonTurnin = (dungeonSpec and dungeonSpec.postDungeonTurnin == true) == true
            isDungeonDoneOrUnselected = (dungeonSpec and (dungeonSpec.dungeonCompleted == true or dungeonSpec.noDungeonSelected == true)) == true
            if isPostDungeonTurnin then
                isTurninAll = true
            end
        else
            orderedClusters = {}
        end
        setProgress(0.12)
        job.stage = "candidates"

        -- Collect candidate nodes from ordered clusters (and closure dependencies in Target / Dungeon Prep modes)
        -- In "turnins" mode, gather ALL ready turn-in nodes for active/direct-turnin quests across every zone.
        local candidateNodes = {}
        local seenNode = {}
        local nodeMacroBonus = {}
        local function isForbiddenInsideDungeonNode(node)
            if not dungeonSpec or not node or not node.questID then return false end
            local qRec = collapsed.graph and collapsed.graph.quests and collapsed.graph.quests[node.questID]
            if qRec and qRec.isDungeon then
                if node.kind ~= "pickup" then return true end
                if not dungeonSpec.dungeonPickupOnlySet[node.questID] then return true end
            end
            return false
        end
        local strictOutdoor = (curMode == "auto" and (curPreset == "leveling" or curPreset == "gold"))
        local focusedClosureOnly = ((curMode == "target" and config and config.targetSubMode == "focused") or curMode == "dungeon_prep") and closureSet ~= nil
        if isDungeonDoneOrUnselected then
            -- Active dungeon is complete or no dungeon selected: leave candidateNodes empty to stop routing
        elseif isTurninAll then
            local activeQuests = snapshot and snapshot.activeQuests
            for _, n in ipairs(collapsed.readyNodes or {}) do
                if n and n.id and n.kind == "turnin" and not seenNode[n.id] and NodeLocation(n) ~= nil then
                    local rec = n.questID and collapsed.graph and collapsed.graph.quests and collapsed.graph.quests[n.questID]
                    local isInteriorOrMissing = n.isInteriorFinisher or n.isMissingFinisher
                        or (rec and (rec.hasInteriorFinisher or rec.hasMissingFinisher))
                    local isReadyActive = activeQuests and n.questID and activeQuests[n.questID] ~= nil
                    local isReadyDirect = rec and rec.isDirectTurnin == true
                    if not isInteriorOrMissing and (isReadyActive or isReadyDirect) then
                        seenNode[n.id] = true
                        candidateNodes[#candidateNodes + 1] = n
                    end
                end
            end
        else
            local activeQCand = snapshot and snapshot.activeQuests
            local cmCand = CR.Solver and CR.Solver.CostModel
            local cqpCand = CR.Solver and CR.Solver.ClassQuestPlanner
            local cqpOnCand = cqpCand and cqpCand:IsEnabled(config)
            local pLvlCand = (snapshot and snapshot.level) or 1
            for _, c in ipairs(orderedClusters) do
                for _, node in ipairs(c.nodes or {}) do
                    local qRec = node.questID and collapsed.graph.quests[node.questID]
                    local skipOutdoor = strictOutdoor and (
                        (qRec and qRec.isDungeon and (node.kind ~= "turnin" or node.isInteriorFinisher or qRec.hasInteriorFinisher))
                        or ((node.kind == "objective" or node.kind == "turnin") and #(node.locations or {}) == 0)
                    )
                    if not skipOutdoor and strictOutdoor and node.kind == "pickup" and qRec
                        and not (activeQCand and activeQCand[node.questID])
                        and node.questID ~= autoPrioID
                        and cmCand and cmCand.ComputeEffectiveQuestXP
                    then
                        local _, xpMeta = cmCand:ComputeEffectiveQuestXP(qRec, pLvlCand, snapshot, nil, false)
                        if xpMeta and xpMeta.isGrey then
                            local isCritClass = cqpOnCand
                                and cqpCand:EvaluateTiming(qRec, pLvlCand, false, node.questID) == "active_critical"
                            local ppCand = CR.Solver and CR.Solver.ProfessionPlanner
                            local isStarterProfCand = ppCand and ppCand:IsEnabled(config)
                                and ppCand:EvaluateTiming(qRec, snapshot, false, node.questID) == "active_starter"
                            local isBridge = cmCand.IsWorthwhileGreyBridge
                                and cmCand:IsWorthwhileGreyBridge(qRec, pLvlCand, snapshot, nil, collapsed.graph, 120)
                            if not isCritClass and not isStarterProfCand and not isBridge and not qRec.unlocksGate then
                                skipOutdoor = true
                            end
                        end
                    end
                    local skipNonClosure = focusedClosureOnly and node.questID and not closureSet[node.questID]
                    if not skipOutdoor and not skipNonClosure and not seenNode[node.id] and not isForbiddenInsideDungeonNode(node) then
                        seenNode[node.id] = true
                        candidateNodes[#candidateNodes + 1] = node
                        if macroClusterBonus and macroClusterBonus[c] then
                            nodeMacroBonus[node.id] = macroClusterBonus[c]
                        end
                    end
                end
            end
        end

        -- Tier 0: Guarantee local active quest objectives and same-zone ready turn-ins enter candidates even beyond top-25 clusters
        if not isTurninAll and not isDungeonDoneOrUnselected and not dungeonSpec and not focusedClosureOnly then
            local activeQ = snapshot and snapshot.activeQuests
            local sqLook, snLook, saqLook
            if CR.Config and CR.Config.GetSkippedLookup then
                sqLook, snLook, saqLook = CR.Config:GetSkippedLookup(activeQ)
            end
            local stabCfg = config and config.stabilize
            local skippedQuests = (stabCfg and stabCfg.skippedQuests) or sqLook
            local skippedNodes = (stabCfg and stabCfg.skippedNodes) or snLook
            local skippedActiveQuests = (stabCfg and stabCfg.skippedActiveQuests) or saqLook
            local function tryAddGuaranteedNode(node, allowPendingTurnin)
                if not node or not node.id or seenNode[node.id] then return end
                if skippedNodes and skippedNodes[node.id] then return end
                if node.questID and ((skippedQuests and skippedQuests[node.questID]) or (skippedActiveQuests and skippedActiveQuests[node.questID])) then return end
                local st = collapsed.nodeStates and collapsed.nodeStates[node.id]
                local stOk = st and not st.suppressed
                    and (st.status == "ready" or (allowPendingTurnin and node.kind == "turnin" and st.status == "pending" and st.reason == "objectives_incomplete"))
                if not stOk then return end
                local qRec = node.questID and collapsed.graph.quests and collapsed.graph.quests[node.questID]
                if strictOutdoor and qRec and qRec.isDungeon and (node.kind ~= "turnin" or node.isInteriorFinisher or qRec.hasInteriorFinisher) then
                    return
                end
                if node.kind == "turnin" then
                    if node.isInteriorFinisher or node.isMissingFinisher or (qRec and (qRec.hasInteriorFinisher or qRec.hasMissingFinisher)) then
                        return
                    end
                    if NodeLocation(node) == nil then return end
                elseif node.kind == "objective" then
                    local hasLoc = #(node.locations or {}) > 0
                    if not hasLoc and initialPos and initialPos.uiMapID and CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.QueryNativeQuestPOI then
                        local pois = CR.Navigation.ObjectiveAreaGuidance:QueryNativeQuestPOI(node.questID, initialPos.uiMapID)
                        hasLoc = (type(pois) == "table" and #pois > 0)
                    end
                    if not hasLoc then return end
                end
                seenNode[node.id] = true
                candidateNodes[#candidateNodes + 1] = node
            end
            if type(activeQ) == "table" then
                for _, qID in ipairs(SortedNumericKeys(activeQ)) do
                    local aq = activeQ[qID]
                    if type(aq) == "table" then
                        if aq.isComplete == true then
                            tryAddGuaranteedNode(collapsed.graph.nodes["turnin:" .. tostring(qID)], false)
                        else
                            local rec = collapsed.graph.quests[qID]
                            if rec and type(rec.objectives) == "table" then
                                for idx, ob in ipairs(rec.objectives) do
                                    tryAddGuaranteedNode(collapsed.graph.nodes["obj:" .. tostring(qID) .. ":" .. tostring(ob.index or idx)], false)
                                end
                            end
                            tryAddGuaranteedNode(collapsed.graph.nodes["turnin:" .. tostring(qID)], true)
                        end
                    end
                end
            end
            local initMapID = initialPos and initialPos.uiMapID
            if initMapID then
                for _, rn in ipairs(collapsed.readyNodes or {}) do
                    if rn and rn.kind == "turnin" then
                        local rl = NodeLocation(rn)
                        if rl and rl.uiMapID == initMapID then
                            tryAddGuaranteedNode(rn, false)
                        end
                    end
                end
            end
            if self.ExpandLookaheadHorizon then
                self:ExpandLookaheadHorizon(candidateNodes, seenNode, nodeMacroBonus, collapsed, snapshot, initialPos, strictOutdoor, skippedQuests, skippedNodes, config, maybeYield)
            end
        end

        -- Guarantee active timed quests enter candidates even in turninAll or outside top-25 macro window
        if not isDungeonDoneOrUnselected and not dungeonSpec and not focusedClosureOnly
            and snapshot and type(snapshot.activeQuests) == "table" and collapsed and collapsed.graph and collapsed.graph.nodes
        then
            local qapiT = CR.Compat and CR.Compat.QuestAPI
            local sqT, snT, saqT
            if CR.Config and CR.Config.GetSkippedLookup then
                sqT, snT, saqT = CR.Config:GetSkippedLookup(snapshot.activeQuests)
            end
            local stabT = config and config.stabilize
            local skQ = (stabT and stabT.skippedQuests) or sqT or {}
            local skN = (stabT and stabT.skippedNodes) or snT or {}
            local skAQ = (stabT and stabT.skippedActiveQuests) or saqT or {}
            for _, qID in ipairs(SortedNumericKeys(snapshot.activeQuests)) do
                local aq = snapshot.activeQuests[qID]
                local rem = aq and ((qapiT and qapiT.GetRemainingQuestTime and qapiT:GetRemainingQuestTime(aq)) or aq.timeLeft)
                if type(rem) == "number" and rem > 0 and not skQ[qID] and not skAQ[qID] then
                    local rec = collapsed.graph.quests and collapsed.graph.quests[qID]
                    if rec then
                        if aq.isComplete ~= true and type(rec.objectives) == "table" then
                            for idx, ob in ipairs(rec.objectives) do
                                local nid = "obj:" .. tostring(qID) .. ":" .. tostring(ob.index or idx)
                                local gn = collapsed.graph.nodes[nid]
                                local st = collapsed.nodeStates and collapsed.nodeStates[nid]
                                if gn and not seenNode[nid] and not skN[nid] and st and not st.suppressed and st.status ~= "done" and st.status ~= "skipped" then
                                    seenNode[nid] = true
                                    candidateNodes[#candidateNodes + 1] = gn
                                end
                            end
                        end
                        local tid = "turnin:" .. tostring(qID)
                        local tn = collapsed.graph.nodes[tid]
                        local tst = collapsed.nodeStates and collapsed.nodeStates[tid]
                        if tn and not seenNode[tid] and not skN[tid] and tst and not tst.suppressed and tst.status ~= "done" and tst.status ~= "skipped"
                            and not (tn.isInteriorFinisher or tn.isMissingFinisher or rec.hasInteriorFinisher or rec.hasMissingFinisher)
                            and NodeLocation(tn) ~= nil
                        then
                            seenNode[tid] = true
                            candidateNodes[#candidateNodes + 1] = tn
                        end
                    end
                end
            end
        end

        -- Ensure manually selected yellow quest nodes enter candidateNodes in Auto mode
        if autoPrioID and not isDungeonDoneOrUnselected and collapsed.graph and collapsed.graph.nodes then
            local aqPrio = snapshot and snapshot.activeQuests and snapshot.activeQuests[autoPrioID]
            local qRecPrio = collapsed.graph.quests and collapsed.graph.quests[autoPrioID]
            if aqPrio then
                local function addPrioNode(nid)
                    local pn = collapsed.graph.nodes[nid]
                    local pst = collapsed.nodeStates and collapsed.nodeStates[nid]
                    if pn and not seenNode[nid] and pst and pst.status ~= "done" and pst.status ~= "skipped"
                        and not pst.suppressed
                    then
                        if pn.kind == "turnin" and (pn.isInteriorFinisher or pn.isMissingFinisher or NodeLocation(pn) == nil) then
                            return
                        end
                        if pn.kind == "turnin" and pst.status == "locked" and type(pst.reason) == "string"
                            and (pst.reason:find("^finisher_skill:") or pst.reason:find("^finisher_rep:"))
                        then
                            return
                        end
                        if pn.kind == "objective" and #(pn.locations or {}) == 0 then
                            local hasNative = false
                            if initialPos and initialPos.uiMapID and CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
                                and CR.Navigation.ObjectiveAreaGuidance.QueryNativeQuestPOI
                            then
                                local pois = CR.Navigation.ObjectiveAreaGuidance:QueryNativeQuestPOI(autoPrioID, initialPos.uiMapID)
                                hasNative = (type(pois) == "table" and #pois > 0)
                            end
                            if not hasNative then return end
                        end
                        seenNode[nid] = true
                        candidateNodes[#candidateNodes + 1] = pn
                    end
                end
                local lcPrio = CR.Graph and CR.Graph.LiveCollapse
                local prioSkillOk = (not lcPrio or not lcPrio.IsFinisherSkillMet)
                    or (lcPrio:IsFinisherSkillMet(qRecPrio, snapshot, aqPrio) == true)
                local prioTurninReady = (aqPrio.isComplete == true) and (aqPrio.finisherSkillUnmet == nil) and prioSkillOk
                if prioTurninReady or (autoPrioKind == "turnin" and prioSkillOk) then
                    addPrioNode("turnin:" .. tostring(autoPrioID))
                elseif not isTurninAll and qRecPrio and type(qRecPrio.objectives) == "table" then
                    for idx, ob in ipairs(qRecPrio.objectives) do
                        addPrioNode("obj:" .. tostring(autoPrioID) .. ":" .. tostring(ob.index or idx))
                    end
                    if prioSkillOk then
                        addPrioNode("turnin:" .. tostring(autoPrioID))
                    end
                end
            end
        end

        local function IsNodeRoutableForClosure(node, st, rec, blockTargetDungeonID)
            if not node then return false end
            if st and (st.status == "done" or st.status == "skipped" or st.suppressed == true) then
                return false
            end
            if node.isInteriorFinisher or node.isMissingFinisher then
                return false
            end
            if node.kind == "turnin" and st and st.status == "locked" and type(st.reason) == "string"
                and (st.reason:find("^finisher_skill:") or st.reason:find("^finisher_rep:"))
            then
                return false
            end
            if blockTargetDungeonID and node.kind == "objective" and rec and rec.isDungeon == true and rec.dungeonID == blockTargetDungeonID then
                return false
            end
            if #(node.locations or {}) == 0 then
                if node.kind == "pickup" and rec and rec.starterItemID then
                    local lc = CR.Graph and CR.Graph.LiveCollapse
                    if lc and lc.GetBagItemCount and lc:GetBagItemCount(rec.starterItemID, snapshot) >= 1 then
                        return true
                    end
                elseif node.kind == "objective" and node.itemID ~= nil and rec and not rec.isDungeon then
                    local fb = (rec.finishers and rec.finishers[1]) or (rec.starters and rec.starters[1])
                    if fb then
                        node.locations = {
                            {
                                uiMapID = fb.uiMapID,
                                mapX = fb.mapX,
                                mapY = fb.mapY,
                                x = fb.x,
                                y = fb.y,
                                instanceID = fb.instanceID,
                                coordSpace = fb.coordSpace,
                                npcID = fb.npcID,
                                name = fb.name,
                                isCraftOrBuyFallback = true,
                            },
                        }
                        node.isCraftOrBuyItem = true
                        return true
                    end
                end
                return false
            end
            return true
        end

        if dungeonSpec and not isPostDungeonTurnin and not isDungeonDoneOrUnselected then
            -- Pickup-only for missing dungeon quests
            for _, qID in ipairs(SortedNumericKeys(dungeonSpec.dungeonPickupOnlySet)) do
                local nid = "pickup:" .. qID
                local node = collapsed.graph.nodes[nid]
                local st = collapsed.nodeStates[nid]
                local userSkipped = collapsed.prunedReasons and collapsed.prunedReasons[qID] == "user_skipped"
                if node and not userSkipped and (not st or (st.status ~= "done" and st.status ~= "skipped" and not IsHardLockedPickupState(st))) and not seenNode[nid] then
                    seenNode[nid] = true
                    candidateNodes[#candidateNodes + 1] = node
                end
            end
            -- Full chains for outside prerequisites / rep unlockers (skip target dungeon's own interior objectives)
            for _, qID in ipairs(SortedNumericKeys(dungeonSpec.outsidePrereqSet)) do
                local userSkipped = collapsed.prunedReasons and collapsed.prunedReasons[qID] == "user_skipped"
                local rec = collapsed.graph.quests[qID]
                if not userSkipped then
                    for _, nid in ipairs({ "pickup:" .. qID, "turnin:" .. qID }) do
                        local node = collapsed.graph.nodes[nid]
                        local st = collapsed.nodeStates[nid]
                        if IsNodeRoutableForClosure(node, st, rec, dungeonSpec.dungeonID) and not (st and IsHardLockedPickupState(st)) and not seenNode[nid] then
                            seenNode[nid] = true
                            candidateNodes[#candidateNodes + 1] = node
                        end
                    end
                    if rec then
                        for idx, obj in ipairs(rec.objectives or {}) do
                            local nid = "obj:" .. qID .. ":" .. (obj.index or idx)
                            local node = collapsed.graph.nodes[nid]
                            local st = collapsed.nodeStates[nid]
                            if IsNodeRoutableForClosure(node, st, rec, dungeonSpec.dungeonID) and not seenNode[nid] then
                                seenNode[nid] = true
                                candidateNodes[#candidateNodes + 1] = node
                            end
                        end
                    end
                end
            end
            if dungeonSpec.entranceNode and not seenNode[dungeonSpec.entranceNode.id] then
                local entSt = collapsed.nodeStates and collapsed.nodeStates[dungeonSpec.entranceNode.id]
                if not (entSt and entSt.status == "skipped") then
                    seenNode[dungeonSpec.entranceNode.id] = true
                    candidateNodes[#candidateNodes + 1] = dungeonSpec.entranceNode
                end
            end
        elseif closureSet then
            -- Ensure full pickup -> obj -> turnin chain exists for every quest in target closure
            for _, qID in ipairs(SortedNumericKeys(closureSet)) do
                local userSkipped = collapsed.prunedReasons and collapsed.prunedReasons[qID] == "user_skipped"
                local rec = collapsed.graph.quests[qID]
                if not userSkipped then
                    for _, nid in ipairs({ "pickup:" .. qID, "turnin:" .. qID }) do
                        local node = collapsed.graph.nodes[nid]
                        local st = collapsed.nodeStates[nid]
                        if IsNodeRoutableForClosure(node, st, rec, false) and not seenNode[nid] then
                            seenNode[nid] = true
                            candidateNodes[#candidateNodes + 1] = node
                        end
                    end
                    if rec then
                        for idx, obj in ipairs(rec.objectives or {}) do
                            local nid = "obj:" .. qID .. ":" .. (obj.index or idx)
                            local node = collapsed.graph.nodes[nid]
                            local st = collapsed.nodeStates[nid]
                            if IsNodeRoutableForClosure(node, st, rec, false) and not seenNode[nid] then
                                seenNode[nid] = true
                                candidateNodes[#candidateNodes + 1] = node
                            end
                        end
                    end
                end
            end
        end

        local simLogCountInit = (snapshot and snapshot.questLogCount) or 0
        local logCap = (snapshot and snapshot.questLogCap) or 40
        local hasExplicitCap = (snapshot and (snapshot.questLogCap ~= nil or snapshot.questLogCount ~= nil)) or false

        local rolloutHearthCtx = BuildHearthSimContext(snapshot)
        local noHearthSnap = snapshot
        if snapshot and snapshot.hearthReady then
            noHearthSnap = {}
            for k, v in pairs(snapshot) do
                noHearthSnap[k] = v
            end
            noHearthSnap.hearthReady = false
        end

        -- Layer 2 geodesic probe: before selecting the very first destination, measure true navmesh
        -- walk distances for top nearby same-continent candidates so intra-zone cliffs/switchbacks rank accurately.
        local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
        local wHeadPos = (net and net.ToWorldPos and net:ToWorldPos(initialPos)) or initialPos
        local curInst = (wHeadPos and wHeadPos.instanceID) or 1
        local isUnifiedNav = (oracle and oracle.IsUnifiedMetricActive and oracle:IsUnifiedMetricActive(curInst)) == true
        local hasPrebuiltGeo = (not isUnifiedNav) and geoGraph and geoGraph.IsAvailable and geoGraph:IsAvailable(curInst, initialPos and initialPos.uiMapID) or false
        local hasLiveGeo = tp and tp.MeasureGeodesicWalkYards and tp.IsAvailable and tp:IsAvailable(curInst)
        if not (snapshot and snapshot.onTaxi)
            and (hasPrebuiltGeo or hasLiveGeo)
            and oracle and oracle.RecordGeodesicWalkYards
        then
            job.stage = "geodesic"
            local probeCands = {}
            local bucketIdx = {}
            local emptyDone = {}
            local bestKnownGeoYards = math.huge
            local initSnap = rolloutHearthCtx and rolloutHearthCtx.stepSnap or snapshot
            local probeMaxYards = isUnifiedNav and 240 or self.GEODESIC_PROBE_MAX_YARDS
            local scanCount = 0
            for _, node in ipairs(candidateNodes) do
                scanCount = scanCount + 1
                if maybeYield and (scanCount % 24) == 0 then
                    maybeYield()
                end
                if IsNodeSatisfied(node, emptyDone, collapsed.graph, snapshot, collapsed) then
                    local loc = BestNodeLocation(node, initialPos, nil, oracle, initSnap, collapsed.graph)
                    if loc then
                        local wLoc = (net and net.ToWorldPos and net:ToWorldPos(loc)) or loc
                        local locInst = (wLoc and wLoc.instanceID) or curInst
                        local dYards = LocationPairDistance(initialPos, loc)
                        if locInst == curInst and dYards <= probeMaxYards then
                            local cachedGeo = oracle:LookupGeodesicWalkYards(wHeadPos, wLoc)
                            if type(cachedGeo) == "number" and cachedGeo > 0 then
                                if cachedGeo < bestKnownGeoYards then
                                    bestKnownGeoYards = cachedGeo
                                end
                            elseif cachedGeo == nil then
                                local estSec = oracle:EstimateTravelSeconds(initialPos, loc, initSnap) or math.huge
                                local isLocalPriority = (node.kind == "turnin")
                                    or (node.kind == "objective" and snapshot and snapshot.activeQuests and node.questID and snapshot.activeQuests[node.questID] ~= nil)
                                local sortSec = estSec - (isLocalPriority and 120 or 0)
                                local bKey = string.format("%d:%d:%d", locInst, math.floor((wLoc.x or 0) / 32 + 0.5), math.floor((wLoc.y or 0) / 32 + 0.5))
                                local prevIdx = bucketIdx[bKey]
                                if not prevIdx then
                                    local idx = #probeCands + 1
                                    bucketIdx[bKey] = idx
                                    probeCands[idx] = {
                                        loc = loc,
                                        wLoc = wLoc,
                                        dYards = dYards,
                                        isLocalPriority = isLocalPriority,
                                        estSec = estSec,
                                        sortSec = sortSec,
                                    }
                                elseif sortSec < probeCands[prevIdx].sortSec or (math.abs(sortSec - probeCands[prevIdx].sortSec) <= 1e-6 and estSec < probeCands[prevIdx].estSec) then
                                    probeCands[prevIdx] = {
                                        loc = loc,
                                        wLoc = wLoc,
                                        dYards = dYards,
                                        isLocalPriority = isLocalPriority,
                                        estSec = estSec,
                                        sortSec = sortSec,
                                    }
                                end
                            end
                        end
                    end
                end
            end
            if #probeCands > 1 then
                table.sort(probeCands, CompareProbeBySortSec)
            end
            local batchCache = {}
            local anyFreshProbe = false
            local profFn = _G.debugprofilestop
            local probeSliceAt = profFn and profFn() or 0
            local probeCpuMs = 0
            local probeLocalDone = 0
            local maxProbeCpuMs = self.MAX_GEODESIC_HEAD_CPU_MS or 85
            local minLocalProbes = self.GEODESIC_PROBE_MIN_LOCAL or 6
            local probePhase = "pre"
            local curProbeIdx = 0
            local curProbeLimit = 1
            local function probeYield()
                if profFn then
                    local nowMs = profFn()
                    probeCpuMs = probeCpuMs + math.max(0, nowMs - probeSliceAt)
                    if probePhase == "live" then
                        local idxFrac = (curProbeIdx - 1) / math.max(1, curProbeLimit)
                        local cpuFrac = probeCpuMs / math.max(1, maxProbeCpuMs)
                        setProgress(0.26 + 0.18 * math.min(1, math.max(idxFrac, cpuFrac)))
                    end
                    if (nowMs - sliceStart) >= activeBudgetMs then
                        coroutine.yield()
                        nowMs = profFn()
                        sliceStart = nowMs
                    end
                    probeSliceAt = nowMs
                end
            end
            local isTargetedRepMode = (config and config.autoPreset == "reputation" and config.reputationFactionID ~= nil)
            local nsHead = CR.Solver and CR.Solver.NeuralScorer
            local fastGeoOnly = (not isTurninAll) and (not isTargetedRepMode) and hasPrebuiltGeo
                and ((CR.ModelWeights and CR.ModelWeights.version or 0) >= 4)
                and nsHead and nsHead.IsEnabled and nsHead:IsEnabled(config)
            local preMap = nil
            if hasPrebuiltGeo and #probeCands > 0 then
                local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
                local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
                local anchorChecks = 0
                -- Skip live 3D A* anchor verification whenever prebuilt geodesic data covers this zone
                local verifyAnchorFn = nil
                preMap = geoGraph:ComputeSingleSource(wHeadPos, probeCands, self.GEODESIC_PROBE_MAX_YARDS, {
                    timbermawBlocked = tmBlocked,
                    verifyAnchorFn = verifyAnchorFn,
                    yieldFn = probeYield,
                    minYards = (geoGraph.MIN_QUERY_YARDS or 50),
                })
                for pi, gYards in pairs(preMap) do
                    local cand = probeCands[pi]
                    if cand and type(gYards) == "number" and gYards > 0 then
                        oracle:RecordGeodesicWalkYards(wHeadPos, cand.wLoc, gYards)
                        cand.preResolved = true
                        anyFreshProbe = true
                        if gYards < bestKnownGeoYards then
                            bestKnownGeoYards = gYards
                        end
                    end
                end
            end
            setProgress(0.26)
            probePhase = "live"
            local skipLiveHeadProbes = (hasPrebuiltGeo == true)
            local limit = math.min(#probeCands, isUnifiedNav and 8 or (self.MAX_GEODESIC_HEAD_PROBES or 18))
            curProbeLimit = math.max(1, limit)
            if not skipLiveHeadProbes then
                for pi = 1, limit do
                    curProbeIdx = pi
                    setProgress(0.26 + 0.18 * ((pi - 1) / math.max(1, limit)))
                    local cand = probeCands[pi]
                    if not cand.preResolved and hasLiveGeo then
                        if probeCpuMs >= maxProbeCpuMs and (not cand.isLocalPriority or probeLocalDone >= minLocalProbes) then
                            break
                        end
                        if not (bestKnownGeoYards < math.huge and cand.dYards > (bestKnownGeoYards + 300)) then
                            if profFn then probeSliceAt = profFn() end
                            local yards, fresh = tp:MeasureGeodesicWalkYards(wHeadPos, cand.wLoc, initSnap, probeYield, batchCache)
                            if profFn then
                                local nowMs = profFn()
                                probeCpuMs = probeCpuMs + math.max(0, nowMs - probeSliceAt)
                                probeSliceAt = nowMs
                            end
                            if fresh then
                                anyFreshProbe = true
                            end
                            if type(yards) == "number" and yards > 0 and yards < bestKnownGeoYards then
                                bestKnownGeoYards = yards
                            end
                            if cand.isLocalPriority then
                                probeLocalDone = probeLocalDone + 1
                            end
                            probeYield()
                        end
                    elseif cand.preResolved and cand.isLocalPriority then
                        probeLocalDone = probeLocalDone + 1
                    end
                end
                if anyFreshProbe then
                    if oracle.ResetEstimateCache then
                        oracle:ResetEstimateCache()
                    elseif oracle.ClearCache then
                        oracle:ClearCache(true, true)
                    end
                end
            end
        end
        setProgress(0.44)

        local totalRollout = math.max(1, #candidateNodes)
        local interStepProbes = 0
        local maxInterStepProbes = self.MAX_INTERSTEP_GEODESIC_PROBES or 6
        local interStepBatchCache = {}
        local isTargetedRepMode = (config and config.autoPreset == "reputation" and config.reputationFactionID ~= nil)
        local neuralScorer = CR.Solver and CR.Solver.NeuralScorer
        local useNeuralPolicy = (not isTurninAll) and (not isTargetedRepMode) and neuralScorer and neuralScorer.IsEnabled and neuralScorer:IsEnabled(config)
        local useNeuralFastPath = useNeuralPolicy and ((CR.ModelWeights and CR.ModelWeights.version or 0) >= 4)
        local beamRunnerUpId = nil
        local beamRunnerUpGap = math.huge
        local neuralCtx = useNeuralPolicy and {} or nil

        -- Precompute sparse static overlap & unlock adjacency tables across candidateNodes
        local EMPTY_LIST = {}
        local objOverlapPickups = {}
        local pickupOverlapObjs = {}
        local pickupOverlapQIDs = {}
        local turninUnlockCands = {}
        if not isTurninAll and collapsed.graph and collapsed.graph.quests then
            local gQuests = collapsed.graph.quests
            local cPickups, cObjs, cTurnins = {}, {}, {}
            for _, cn in ipairs(candidateNodes) do
                if cn and cn.questID then
                    if cn.kind == "pickup" then
                        cPickups[#cPickups + 1] = cn
                    elseif cn.kind == "objective" then
                        cObjs[#cObjs + 1] = cn
                    elseif cn.kind == "turnin" then
                        cTurnins[#cTurnins + 1] = cn
                    end
                end
            end
            local pairOps = 0
            for _, p in ipairs(cPickups) do
                local pRec = gQuests[p.questID]
                if pRec then
                    for _, o in ipairs(cObjs) do
                        if o.questID ~= p.questID then
                            local ovKind, wSave = self:ComputePickupObjectiveOverlap(pRec, o, collapsed.graph)
                            if ovKind then
                                local pList = pickupOverlapObjs[p]
                                if not pList then pList = {}; pickupOverlapObjs[p] = pList end
                                pList[#pList + 1] = { oNode = o, kind = ovKind, save = wSave }
                                local qSet = pickupOverlapQIDs[p]
                                if not qSet then qSet = {}; pickupOverlapQIDs[p] = qSet end
                                qSet[o.questID] = true
                                local oList = objOverlapPickups[o]
                                if not oList then oList = {}; objOverlapPickups[o] = oList end
                                oList[#oList + 1] = { pNode = p, pRec = pRec, kind = ovKind, save = wSave }
                            end
                        end
                        pairOps = pairOps + 1
                        if maybeYield and (pairOps % 64 == 0) then maybeYield() end
                    end
                end
            end
            if #cTurnins > 0 and #cPickups > 0 then
                local pickupsByPrereq = {}
                local function indexPrereq(preID, p, oRec)
                    if type(preID) ~= "number" or preID <= 0 then return end
                    local list = pickupsByPrereq[preID]
                    if not list then list = {}; pickupsByPrereq[preID] = list end
                    list[#list + 1] = { pNode = p, oRec = oRec }
                end
                local pickupByQID = {}
                for _, p in ipairs(cPickups) do
                    local oRec = gQuests[p.questID]
                    if oRec then
                        local seenPre = {}
                        for _, preID in ipairs(oRec.prereqAll or EMPTY_LIST) do
                            if not seenPre[preID] then seenPre[preID] = true; indexPrereq(preID, p, oRec) end
                        end
                        for _, preID in ipairs(oRec.prereqAny or EMPTY_LIST) do
                            if not seenPre[preID] then seenPre[preID] = true; indexPrereq(preID, p, oRec) end
                        end
                        if oRec.parentQuestID and not seenPre[oRec.parentQuestID] then
                            indexPrereq(oRec.parentQuestID, p, oRec)
                        end
                        pickupByQID[p.questID] = { pNode = p, oRec = oRec }
                    end
                end
                for _, tNode in ipairs(cTurnins) do
                    local tRec = gQuests[tNode.questID]
                    local direct = pickupsByPrereq[tNode.questID]
                    local nextP = tRec and tRec.nextQuestID and pickupByQID[tRec.nextQuestID] or nil
                    if direct or nextP then
                        local list = {}
                        local seenP = {}
                        if direct then
                            for _, ent in ipairs(direct) do
                                seenP[ent.pNode] = true
                                list[#list + 1] = ent
                            end
                        end
                        if nextP and not seenP[nextP.pNode] then
                            list[#list + 1] = nextP
                        end
                        turninUnlockCands[tNode] = list
                    end
                end
            end
        end

        local function runRollout(deferHearth, pStart, pEnd, forcedFirstId)
            pStart = pStart or 0.44
            pEnd = pEnd or 0.76
            local seq = {}
            local doneNodes = {}
            local remaining = {}
            local inRemaining = {}
            local remainingNonTurninCount = {}
            local remainingTurninByQuest = {}
            for _, n in ipairs(candidateNodes) do
                remaining[#remaining + 1] = n
                inRemaining[n] = true
                if n.questID then
                    if n.kind == "turnin" then
                        remainingTurninByQuest[n.questID] = n
                    elseif n.kind == "pickup" or n.kind == "objective" then
                        remainingNonTurninCount[n.questID] = (remainingNonTurninCount[n.questID] or 0) + 1
                    end
                end
            end

            local simLogCount = simLogCountInit
            local rCurPos = initialPos
            local lastProbedPos = initialPos
            local rolloutElapsed = 0
            local rolloutHearthUsed = (deferHearth == true)
            local rolloutReadyAt = rolloutHearthCtx and rolloutHearthCtx.initReadyAt or nil
            local firstHearthIdx = nil
            local safety = 0
            local rolloutEvalCount = 0
            local initNearHubPickup = false
            if not isTurninAll and initialPos then
                local initEmptyDone = {}
                local initEvalSnap = rolloutHearthCtx and rolloutHearthCtx.stepSnap or snapshot
                for _, cand in ipairs(remaining) do
                    if cand and cand.kind == "pickup" and IsNodeSatisfied(cand, initEmptyDone, collapsed.graph, snapshot, collapsed) then
                        local ploc = BestNodeLocation(cand, initialPos, nil, oracle, initEvalSnap, collapsed.graph)
                        if ploc and (not initialPos.uiMapID or not ploc.uiMapID or ploc.uiMapID == initialPos.uiMapID) then
                            if LocationPairDistance(initialPos, ploc) <= 110 then
                                local tPick = oracle:EstimateTravelSeconds(initialPos, ploc, initEvalSnap)
                                if tPick and tPick <= 12 then
                                    initNearHubPickup = true
                                    break
                                end
                            end
                        end
                    end
                end
            end

            local function findBestCandidate(enforceCapGate, evalSnap)
                local bestIdx, bestCost, bestLoc, bestTravel, bestMode = nil, math.huge, nil, 0, nil
                local secondIdx, secondCost = nil, math.huge
                local lowSlots = hasExplicitCap and ((logCap - simLogCount) <= 2)
                local hasLocalActiveWorkInZone = false
                local minLocalHubPickupDist = math.huge
                local hubSweepRadius = self.HUB_SWEEP_RADIUS_YARDS or 195
                local hasRemainingInitHubPickup = false
                local remInitHubCount = 0
                local minExecTravelSec = math.huge
                local nearInitHub = initNearHubPickup and initialPos and rCurPos
                    and (not initialPos.uiMapID or not rCurPos.uiMapID or initialPos.uiMapID == rCurPos.uiMapID)
                    and LocationPairDistance(initialPos, rCurPos) <= (hubSweepRadius + 65)
                local guidLive = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
                local stepEval = {}
                local satSet = (not isTurninAll and rCurPos) and {} or nil
                local satHubNodes = (not isTurninAll and rCurPos) and {} or nil
                local hsReadyEval = evalSnap and evalSnap.hearthReady == true
                local preScanCount = 0
                if not isTurninAll and rCurPos then
                    for _, cand in ipairs(remaining) do
                        if cand and IsNodeSatisfied(cand, doneNodes, collapsed.graph, snapshot, collapsed) then
                            satSet[cand] = true
                            if cand.questID then
                                preScanCount = preScanCount + 1
                                if satHubNodes and (cand.kind == "pickup" or cand.kind == "turnin") then
                                    local eloc = (#(cand.locations or EMPTY_LIST) == 1 and cand.locations[1]) or BestNodeLocation(cand, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                                    satHubNodes[#satHubNodes + 1] = {
                                        node = cand,
                                        loc = eloc,
                                        wLoc = (eloc and net and net.ToWorldPos and net:ToWorldPos(eloc)) or nil,
                                    }
                                end
                            local isActObj = cand.kind == "objective" and snapshot and snapshot.activeQuests and snapshot.activeQuests[cand.questID] ~= nil
                            if (not hasLocalActiveWorkInZone or useNeuralPolicy) and (isActObj or cand.kind == "turnin") then
                                local cloc = BestNodeLocation(cand, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                                if cloc and (not rCurPos.uiMapID or not cloc.uiMapID or cloc.uiMapID == rCurPos.uiMapID) then
                                    local dCand = LocationPairDistance(rCurPos, cloc)
                                    if dCand > 450 and isActObj and rCurPos == initialPos and rCurPos.uiMapID
                                        and guidLive and guidLive.MinDistanceToQuestSpawns
                                    then
                                        local ld = guidLive:MinDistanceToQuestSpawns(rCurPos, cand.questID, { cand }, collapsed.graph, rCurPos.uiMapID, snapshot)
                                        if type(ld) == "number" and ld <= 155 then
                                            dCand = ld
                                        end
                                    end
                                    local tCand, mCand = nil, nil
                                    local needEst = (dCand <= 450)
                                        or (useNeuralPolicy and (minExecTravelSec == math.huge or hsReadyEval or (dCand / 12.5) <= (minExecTravelSec + 25)))
                                    if needEst then
                                        tCand, mCand = oracle:EstimateTravelSeconds(rCurPos, cloc, evalSnap)
                                        stepEval[cand] = { loc = cloc, t = tCand, mode = mCand }
                                        if tCand and tCand < minExecTravelSec then
                                            minExecTravelSec = tCand
                                        end
                                    end
                                    if not hasLocalActiveWorkInZone and dCand <= 450 and tCand and tCand <= 45 then
                                        if cand.kind == "objective" then
                                            hasLocalActiveWorkInZone = true
                                        else
                                            local hPen = self:EvaluateSameHubTurninHoldback(
                                                cand, cloc, rCurPos, remaining, remainingTurninByQuest, remainingNonTurninCount,
                                                collapsed.graph, doneNodes, snapshot, collapsed, oracle, evalSnap, noHearthSnap,
                                                tCand, mCand, { isTurninAll = false }
                                            )
                                            if (hPen or 0) == 0 then
                                                hasLocalActiveWorkInZone = true
                                            end
                                        end
                                    end
                                end
                            elseif cand.kind == "pickup" and not lowSlots then
                                local pDelta = QuestLogDelta(cand, collapsed.graph, snapshot)
                                if not (enforceCapGate and pDelta > 0 and (simLogCount + pDelta) > logCap) then
                                    local ploc = BestNodeLocation(cand, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                                    if ploc and (not rCurPos.uiMapID or not ploc.uiMapID or ploc.uiMapID == rCurPos.uiMapID) then
                                        local dPick = LocationPairDistance(rCurPos, ploc)
                                        local tPick, mPick = nil, nil
                                        local needEst = (dPick <= hubSweepRadius and dPick < minLocalHubPickupDist)
                                            or (useNeuralPolicy and (minExecTravelSec == math.huge or hsReadyEval or (dPick / 12.5) <= (minExecTravelSec + 25)))
                                        if needEst then
                                            tPick, mPick = oracle:EstimateTravelSeconds(rCurPos, ploc, evalSnap)
                                            stepEval[cand] = { loc = ploc, t = tPick, mode = mPick }
                                            if tPick and tPick < minExecTravelSec then
                                                minExecTravelSec = tPick
                                            end
                                            if dPick <= hubSweepRadius and dPick < minLocalHubPickupDist and tPick and tPick <= 20 then
                                                minLocalHubPickupDist = dPick
                                            end
                                        end
                                        if nearInitHub and LocationPairDistance(initialPos, ploc) <= hubSweepRadius then
                                            if not tPick then
                                                tPick, mPick = oracle:EstimateTravelSeconds(rCurPos, ploc, evalSnap)
                                                stepEval[cand] = { loc = ploc, t = tPick, mode = mPick }
                                            end
                                            if tPick and tPick <= 24 then
                                                hasRemainingInitHubPickup = true
                                                remInitHubCount = remInitHubCount + 1
                                            end
                                        end
                                    end
                                end
                            elseif useNeuralPolicy and cand.kind == "objective" then
                                local oloc = BestNodeLocation(cand, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                                if oloc then
                                    local sameMapO = (not rCurPos.uiMapID or not oloc.uiMapID or oloc.uiMapID == rCurPos.uiMapID)
                                    local dObj = sameMapO and LocationPairDistance(rCurPos, oloc) or 0
                                    if minExecTravelSec == math.huge or hsReadyEval or not sameMapO or (dObj / 12.5) <= (minExecTravelSec + 25) then
                                        local tO, mO = oracle:EstimateTravelSeconds(rCurPos, oloc, evalSnap)
                                        stepEval[cand] = { loc = oloc, t = tO, mode = mO }
                                        if tO and tO < minExecTravelSec then minExecTravelSec = tO end
                                    end
                                end
                            end
                            if maybeYield then maybeYield() end
                        end
                        end
                    end
                end
                if minExecTravelSec == math.huge then minExecTravelSec = 0 end
                for i, node in ipairs(remaining) do
                    local qDelta = QuestLogDelta(node, collapsed.graph, snapshot)
                    local capBlocked = enforceCapGate and qDelta > 0 and (simLogCount + qDelta) > logCap
                    local isSat = (not capBlocked) and ((satSet and satSet[node] == true) or (satSet == nil and IsNodeSatisfied(node, doneNodes, collapsed.graph, snapshot, collapsed)))
                    if isSat then
                        local se = stepEval[node]
                        local loc = (se and se.loc) or BestNodeLocation(node, rCurPos, nil, oracle, evalSnap, collapsed.graph) or rCurPos
                        local wLoc = (loc and net and net.ToWorldPos and net:ToWorldPos(loc)) or nil
                        local t, mode
                        if se and se.t ~= nil then
                            t, mode = se.t, se.mode
                        else
                            t, mode = oracle:EstimateTravelSeconds(rCurPos, loc, evalSnap)
                        end
                        local cost
                        if isTurninAll then
                            local hubBonus = (loc and LocationPairDistance(rCurPos, loc) <= self.HUB_BATCH_RADIUS_YARDS) and -1.5 or 0
                            cost = t + hubBonus
                        else
                            local kindWeight = (node.kind == "turnin" and (lowSlots and -55 or -14))
                                or (node.kind == "pickup" and -4)
                                or 0

                            -- Co-finisher hub batching holdback & connected-graph unlock synergy
                            local holdbackPenalty = 0
                            local rolloutUnlockBonus = 0
                            local isTurninHoldback = (node.kind == "turnin")
                            local isPickupHoldback = (node.kind == "pickup")
                            if isTurninHoldback and loc then
                                local capBlockedPickupNearby = false
                                if hasExplicitCap and (logCap - simLogCount) <= 0 then
                                    for _, rp in ipairs(remaining) do
                                        if rp and rp.kind == "pickup" and rp.questID
                                            and IsNodeSatisfied(rp, doneNodes, collapsed.graph, snapshot, collapsed)
                                        then
                                            local rpLoc = BestNodeLocation(rp, rCurPos, nil, oracle, evalSnap, collapsed.graph) or NodeLocation(rp)
                                            if rpLoc and LocationPairDistance(rCurPos, rpLoc) <= 160 then
                                                capBlockedPickupNearby = true
                                                break
                                            end
                                        end
                                    end
                                end
                                holdbackPenalty, rolloutUnlockBonus = self:EvaluateSameHubTurninHoldback(
                                    node, loc, rCurPos, remaining, remainingTurninByQuest, remainingNonTurninCount,
                                    collapsed.graph, doneNodes, snapshot, collapsed, oracle, evalSnap, noHearthSnap,
                                    t, mode, { isTurninAll = false, capBlockedPickupNearby = capBlockedPickupNearby }
                                )
                            elseif isPickupHoldback and (t > 8 or mode == "hearth") and not lowSlots and loc then
                                local hubRadius = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 260)
                                local nodeRec = node.questID and collapsed.graph.quests and collapsed.graph.quests[node.questID] or nil
                                local cmProg = CR.Solver and CR.Solver.CostModel
                                for _, w in ipairs(remaining) do
                                    if w ~= node and w.kind ~= "turnin" and w.questID and w.questID ~= node.questID then
                                        local wTurnin = remainingTurninByQuest[w.questID]
                                            or (collapsed.graph.nodes and collapsed.graph.nodes["turnin:" .. tostring(w.questID)])
                                        local wRemSteps = remainingNonTurninCount[w.questID] or 0
                                        local wActive = snapshot and snapshot.activeQuests and snapshot.activeQuests[w.questID] ~= nil
                                        local allowW = wTurnin and wRemSteps <= 2 and IsNodeSatisfied(w, doneNodes, collapsed.graph, snapshot, collapsed)
                                            and (w.kind == "objective") and wActive
                                            and not (pickupOverlapQIDs[node] and pickupOverlapQIDs[node][w.questID])
                                        if allowW then
                                            local wTurnLoc = BestNodeLocation(wTurnin, loc, nil, oracle, evalSnap, collapsed.graph)
                                            if wTurnLoc and LocationPairDistance(loc, wTurnLoc) <= hubRadius then
                                                local effProg = 0
                                                if w.kind == "objective" and cmProg and cmProg.ComputeNodeProgress then
                                                    local p, qProg = cmProg:ComputeNodeProgress(w, collapsed, snapshot)
                                                    effProg = math.max(p or 0, (qProg or 0) * 0.85)
                                                end
                                                local wLoc = BestNodeLocation(w, rCurPos, loc, oracle, evalSnap, collapsed.graph)
                                                if wLoc then
                                                    local maxFieldYards = (mode == "hearth" and effProg >= 0.5)
                                                        and 2600
                                                        or (self.HUB_HOLDBACK_MAX_FIELD_SEC * 14)
                                                    local maxFieldSec = (mode == "hearth" and effProg >= 0.5)
                                                        and 180
                                                        or self.HUB_HOLDBACK_MAX_FIELD_SEC
                                                    local dCurW = LocationPairDistance(rCurPos, wLoc)
                                                    if dCurW == math.huge or dCurW <= maxFieldYards then
                                                        local tCurW = oracle:EstimateTravelSeconds(rCurPos, wLoc, evalSnap)
                                                        if tCurW <= maxFieldSec and (mode == "hearth" or effProg >= 0.35 or tCurW <= 85) then
                                                            local tripSnap = (mode == "hearth") and noHearthSnap or evalSnap
                                                            local tWHub = oracle:EstimateTravelSeconds(wLoc, loc, tripSnap)
                                                            local outbound = (mode == "hearth")
                                                                and oracle:EstimateTravelSeconds(loc, wLoc, tripSnap)
                                                                or t
                                                            local roundTripSavings = (outbound + tWHub) - tCurW
                                                            if roundTripSavings > 18 then
                                                                local maxPen = (mode == "hearth") and 135 or 95
                                                                local pen = math.min(maxPen, roundTripSavings + EffectiveNodeWorkSeconds(w, collapsed, snapshot))
                                                                if pen > holdbackPenalty then
                                                                    holdbackPenalty = pen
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

                            local allowSynergy = (not isTurninAll)
                                and (not (config and config.mode == "dungeon_prep"))
                                and (not (hasExplicitCap and simLogCount >= logCap))
                            if allowSynergy and node.kind == "objective" and node.questID ~= pinnedID and loc then
                                local bestPickPen = 0
                                local ovList = objOverlapPickups[node]
                                if ovList then
                                    for _, ov in ipairs(ovList) do
                                        local p = ov.pNode
                                        if inRemaining[p] and ((satSet and satSet[p] == true) or (satSet == nil and IsNodeSatisfied(p, doneNodes, collapsed.graph, snapshot, collapsed))) then
                                            local pDelta = QuestLogDelta(p, collapsed.graph, snapshot)
                                            if not (hasExplicitCap and pDelta > 0 and (simLogCount + pDelta) > logCap) then
                                                local ovKind, workSave = ov.kind, ov.save
                                                local pLoc = BestNodeLocation(p, rCurPos, loc, oracle, evalSnap, collapsed.graph)
                                                if pLoc and (pLoc.instanceID or 1) == (loc.instanceID or 1) then
                                                    local tCurP = oracle:EstimateTravelSeconds(rCurPos, pLoc, evalSnap)
                                                    local tPO = oracle:EstimateTravelSeconds(pLoc, loc, evalSnap)
                                                    local detour = (tCurP + tPO) - t
                                                    local maxDetour = (ovKind == "same_mob" or ovKind == "same_item")
                                                        and (self.SYNERGY_SAME_MOB_MAX_DETOUR_SEC or 95)
                                                        or (self.SYNERGY_SAME_AREA_MAX_DETOUR_SEC or 70)
                                                    if tCurP <= (self.SYNERGY_MAX_PICKUP_TRAVEL_SEC or 120)
                                                        and detour <= maxDetour and (workSave + 25) > detour
                                                    then
                                                        local pen = math.min(110, (workSave + 25) - detour)
                                                        if pen > bestPickPen then
                                                            bestPickPen = pen
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                holdbackPenalty = holdbackPenalty + bestPickPen
                            end

                            -- 1-step continuation lookahead: reward chaining immediate co-located unlock/work
                            local contBonus = 0
                            if allowSynergy and node.kind == "pickup" and node.questID and loc
                                and t <= (self.SYNERGY_MAX_PICKUP_TRAVEL_SEC or 120)
                            then
                                local ovObjs = pickupOverlapObjs[node]
                                if ovObjs then
                                    local bestPickBonus = 0
                                    for _, ov in ipairs(ovObjs) do
                                        local o = ov.oNode
                                        if inRemaining[o] and ((satSet and satSet[o] == true) or (satSet == nil and IsNodeSatisfied(o, doneNodes, collapsed.graph, snapshot, collapsed))) then
                                            local ovKind, workSave = ov.kind, ov.save
                                            local oLoc = BestNodeLocation(o, loc, nil, oracle, evalSnap, collapsed.graph)
                                            if oLoc and (oLoc.instanceID or 1) == (loc.instanceID or 1) then
                                                local tPO = oracle:EstimateTravelSeconds(loc, oLoc, evalSnap)
                                                local tCurO = oracle:EstimateTravelSeconds(rCurPos, oLoc, evalSnap)
                                                local detour = (t + tPO) - tCurO
                                                local maxDetour = (ovKind == "same_mob" or ovKind == "same_item")
                                                    and (self.SYNERGY_SAME_MOB_MAX_DETOUR_SEC or 95)
                                                    or (self.SYNERGY_SAME_AREA_MAX_DETOUR_SEC or 70)
                                                if detour <= maxDetour and (workSave + 25) > detour then
                                                    local b = -math.min(60, workSave)
                                                    if b < bestPickBonus then
                                                        bestPickBonus = b
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    if bestPickBonus < contBonus then
                                        contBonus = bestPickBonus
                                    end
                                end
                            end
                            if loc then
                                local tRec = node.questID and collapsed.graph.quests and collapsed.graph.quests[node.questID]
                                if node.kind == "turnin" then
                                    local uList = turninUnlockCands[node]
                                    if uList then
                                        for _, u in ipairs(uList) do
                                            local other = u.pNode
                                            if inRemaining[other] and u.oRec and IsQuestNewlyUnlockedByTurnin(u.oRec, node.questID, doneNodes, snapshot, nil, tRec) then
                                                local oLoc = BestNodeLocation(other, loc, nil, oracle, evalSnap, collapsed.graph)
                                                if oLoc and LocationPairDistance(loc, oLoc) <= 45 then
                                                    contBonus = -12
                                                    break
                                                end
                                            end
                                        end
                                    end
                                end
                                if contBonus == 0 and (node.kind ~= "pickup" or t <= 15) and satHubNodes then
                                    local batchRad = self.HUB_BATCH_RADIUS_YARDS or 85
                                    local batchRadSq = batchRad * batchRad
                                    local locIsMap = (loc.coordSpace == "map")
                                    for _, entry in ipairs(satHubNodes) do
                                        local other = entry.node
                                        if other ~= node and other.questID then
                                            local multiLoc = #(other.locations or EMPTY_LIST) > 1
                                            if not multiLoc and entry.loc then
                                                local oLoc = entry.loc
                                                local within
                                                if locIsMap and oLoc.coordSpace == "map" and loc.uiMapID and loc.uiMapID == oLoc.uiMapID then
                                                    local dx = ((loc.x or 0) - (oLoc.x or 0)) * 40
                                                    local dy = ((loc.y or 0) - (oLoc.y or 0)) * 40
                                                    within = (dx * dx + dy * dy) <= batchRadSq
                                                elseif wLoc and entry.wLoc and (wLoc.instanceID or 1) == (entry.wLoc.instanceID or 1) then
                                                    local dx = (wLoc.x or 0) - (entry.wLoc.x or 0)
                                                    local dy = (wLoc.y or 0) - (entry.wLoc.y or 0)
                                                    within = (dx * dx + dy * dy) <= batchRadSq
                                                else
                                                    within = LocationPairDistance(loc, oLoc) <= batchRad
                                                end
                                                if within then
                                                    contBonus = -6
                                                    break
                                                end
                                            else
                                                local oLoc = multiLoc and BestNodeLocation(other, loc, nil, oracle, evalSnap, collapsed.graph) or entry.loc
                                                if oLoc and LocationPairDistance(loc, oLoc) <= batchRad then
                                                    contBonus = -6
                                                    break
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            if rolloutUnlockBonus < 0 then
                                contBonus = math.min(contBonus, rolloutUnlockBonus)
                            end

                            local inLocalHubPickupSweep = false
                            if not isTurninAll and not lowSlots and node.kind == "pickup" and loc and rCurPos
                                and (not rCurPos.uiMapID or not loc.uiMapID or loc.uiMapID == rCurPos.uiMapID)
                            then
                                local dCurPick = LocationPairDistance(rCurPos, loc)
                                local dInitPick = (initialPos and LocationPairDistance(initialPos, loc)) or math.huge
                                if hasRemainingInitHubPickup and dInitPick <= hubSweepRadius and t <= 24 then
                                    contBonus = -24 + 0.05 * dCurPick
                                    inLocalHubPickupSweep = true
                                elseif hasRemainingInitHubPickup and dInitPick > hubSweepRadius then
                                    contBonus = math.max(contBonus, 0)
                                elseif dCurPick <= hubSweepRadius and t <= 20 then
                                    local hubSweepBonus = -20 + 0.05 * dCurPick
                                    contBonus = math.min(contBonus, hubSweepBonus)
                                    inLocalHubPickupSweep = true
                                elseif minLocalHubPickupDist <= hubSweepRadius and dCurPick > math.max(210, minLocalHubPickupDist + 85) then
                                    contBonus = math.max(contBonus, -6)
                                end
                            end

                            local areaFocusBonus = 0
                            if not isTurninAll and node.kind == "objective" and holdbackPenalty == 0 and loc then
                                local isActObj = (snapshot and snapshot.activeQuests and node.questID and snapshot.activeQuests[node.questID] ~= nil)
                                    or (doneNodes and node.questID and doneNodes["pickup:" .. tostring(node.questID)] == true)
                                local dCurObj = LocationPairDistance(rCurPos, loc)
                                if isActObj and rCurPos == initialPos and dCurObj > 155 and rCurPos.uiMapID
                                    and guidLive and guidLive.MinDistanceToQuestSpawns
                                then
                                    local liveDist = guidLive:MinDistanceToQuestSpawns(rCurPos, node.questID, { node }, collapsed.graph, rCurPos.uiMapID, snapshot)
                                    if type(liveDist) == "number" and liveDist < dCurObj then
                                        dCurObj = liveDist
                                    end
                                end
                                if (hasRemainingInitHubPickup or minLocalHubPickupDist <= 140) and dCurObj > 220 then
                                    areaFocusBonus = 0
                                elseif t <= 35 and (dCurObj <= 155 or t <= 18) then
                                    areaFocusBonus = isActObj and -28 or -18
                                elseif isActObj and t <= 60 and (dCurObj <= 400 or t <= 40) then
                                    areaFocusBonus = -14
                                end
                            end

                            local unrelatedPickupDefer = 0
                            if not inLocalHubPickupSweep and not isTurninAll and node.kind == "pickup" and contBonus == 0 and t > 12 and hasLocalActiveWorkInZone then
                                unrelatedPickupDefer = 10
                            end

                            local cmRoll = CR.Solver and CR.Solver.CostModel
                            if cmRoll and cmRoll.EvaluateMicroNode then
                                local simFreeSlots = hasExplicitCap and math.max(0, logCap - simLogCount) or nil
                                cost = cmRoll:EvaluateMicroNode(node, t, collapsed, snapshot, config, simFreeSlots, holdbackPenalty, contBonus, nodeMacroBonus[node.id])
                            else
                                local classBonus = 0
                                local cqpRoll = CR.Solver and CR.Solver.ClassQuestPlanner
                                if cqpRoll and cqpRoll:IsEnabled(config) and node.questID then
                                    local qRec = collapsed.graph.quests and collapsed.graph.quests[node.questID]
                                    if qRec then
                                        local pLvl = (snapshot and snapshot.level) or 1
                                        local isAct = snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID] ~= nil
                                        local cStatus = cqpRoll:EvaluateTiming(qRec, pLvl, isAct, node.questID)
                                        if cStatus == "active_critical" then
                                            classBonus = -180
                                        elseif cStatus == "active_recommended" then
                                            classBonus = -25
                                        end
                                    end
                                end
                                if classBonus == 0 and node.questID then
                                    local qRec = collapsed.graph.quests and collapsed.graph.quests[node.questID]
                                    if qRec and (qRec.reqSkill ~= nil or (qRec.minLevel or 1) <= 10) then
                                        local ppRoll = CR.Solver and CR.Solver.ProfessionPlanner
                                        if ppRoll and ppRoll:IsEnabled(config) then
                                            local isAct = snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID] ~= nil
                                            local pStatus = ppRoll:EvaluateTiming(qRec, snapshot, isAct, node.questID)
                                            if pStatus == "active_starter" then
                                                classBonus = -135
                                            elseif pStatus == "active_major" then
                                                classBonus = -30
                                            elseif pStatus == "active_recommended" then
                                                classBonus = -12
                                            end
                                        end
                                    end
                                end
                                local effKindWeight = kindWeight
                                if node.kind == "pickup" and t > 12 and contBonus >= 0 then
                                    effKindWeight = 0
                                end
                                cost = t + effKindWeight + holdbackPenalty + contBonus + classBonus + (nodeMacroBonus[node.id] or 0)
                            end
                            if areaFocusBonus ~= 0 then
                                cost = cost + areaFocusBonus
                            end
                            if unrelatedPickupDefer ~= 0 then
                                cost = cost + unrelatedPickupDefer
                            end

                            -- Intra-zone Hearthstone dynamic geodesic walkback opportunity cost while active non-hub field objectives or ready turn-ins remain
                            local hearthBlockedInZone = false
                            local hearthOppPen = 0
                            local innPos = (snapshot and snapshot.hearthBindPos) or loc
                            if mode == "hearth" and loc and rCurPos and rCurPos.uiMapID ~= nil and innPos and innPos.uiMapID == rCurPos.uiMapID then
                                local hubGuard = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 260)
                                local hasSameZoneReadyTurnin = false
                                local hasSameZoneActiveObj = false
                                local maxPen, maxOpp, sumOppLoss = 0, 0, 0
                                for _, other in ipairs(remaining) do
                                    if other ~= node and other.questID and IsNodeSatisfied(other, doneNodes, collapsed.graph, snapshot, collapsed) then
                                        local isReadyTurnin = false
                                        local isActiveObj = false
                                        if other.kind == "objective" then
                                            isActiveObj = (snapshot and snapshot.activeQuests and snapshot.activeQuests[other.questID] ~= nil)
                                                or (doneNodes and doneNodes["pickup:" .. tostring(other.questID)] == true)
                                        elseif other.kind == "turnin" then
                                            local aq = snapshot and snapshot.activeQuests and snapshot.activeQuests[other.questID]
                                            if aq ~= nil then
                                                isReadyTurnin = (aq.isComplete == true)
                                                    or IsNodeSatisfied(other, doneNodes, collapsed.graph, snapshot, collapsed)
                                                if not isReadyTurnin and type(aq.objectives) == "table" and #aq.objectives > 0 then
                                                    isReadyTurnin = true
                                                    for _, ob in ipairs(aq.objectives) do
                                                        local obDone = ob and (ob.finished == true or (type(ob.numRequired) == "number" and ob.numRequired > 0 and (ob.numFulfilled or 0) >= ob.numRequired))
                                                        if not obDone then
                                                            isReadyTurnin = false
                                                            break
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                        if isReadyTurnin or isActiveObj then
                                            local oLocBefore = BestNodeLocation(other, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                                            local oLocAfter = BestNodeLocation(other, loc, nil, oracle, evalSnap, collapsed.graph) or oLocBefore
                                            if oLocBefore and oLocAfter and oLocAfter.uiMapID == innPos.uiMapID and LocationPairDistance(oLocAfter, innPos) > hubGuard then
                                                local tripSnap = noHearthSnap or evalSnap
                                                local tOut = oracle:EstimateTravelSeconds(innPos, oLocAfter, tripSnap) or 0
                                                local tBack = oracle:EstimateTravelSeconds(oLocAfter, loc, tripSnap) or 0
                                                local tDirect = oracle:EstimateTravelSeconds(rCurPos, oLocBefore, tripSnap) or 0
                                                local oppLoss = (tOut + tBack) - tDirect
                                                if oppLoss > 20 or isReadyTurnin then
                                                    hearthBlockedInZone = true
                                                    local baseP = isReadyTurnin and ((snapshot and snapshot.flavor == "retail") and 55 or 95)
                                                        or ((snapshot and snapshot.flavor == "retail") and 35 or 65)
                                                    local proxBonus = (tDirect <= 55 and oppLoss >= 60) and math.min(260, tOut) or 0
                                                    local rawPen = math.max(baseP, oppLoss + proxBonus)
                                                    local posOpp = (oppLoss > 0) and oppLoss or 0
                                                    sumOppLoss = sumOppLoss + posOpp
                                                    if rawPen > maxPen then
                                                        maxPen = rawPen
                                                        maxOpp = posOpp
                                                    end
                                                    if isReadyTurnin then
                                                        hasSameZoneReadyTurnin = true
                                                    else
                                                        hasSameZoneActiveObj = true
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                if hearthBlockedInZone then
                                    local extraOppSum = math.max(0, sumOppLoss - maxOpp)
                                    hearthOppPen = math.min(900, maxPen + math.min(240, 0.35 * extraOppSum))
                                end
                            end

                            if useNeuralPolicy then
                                local qRec = node.questID and collapsed.graph.quests and collapsed.graph.quests[node.questID]
                                local sameHubN, newlyUnl, dfRisk = 0, 0, 0
                                local walkSec = (mode ~= "hearth" or not noHearthSnap) and t or (oracle:EstimateTravelSeconds(rCurPos, loc, noHearthSnap) or t)
                                if loc and satHubNodes then
                                    local locIsMap = (loc.coordSpace == "map")
                                    for _, entry in ipairs(satHubNodes) do
                                        local other = entry.node
                                        if other ~= node then
                                            local multiLoc = #(other.locations or EMPTY_LIST) > 1
                                            if not multiLoc and entry.loc then
                                                local oLoc = entry.loc
                                                local within
                                                if locIsMap and oLoc.coordSpace == "map" and loc.uiMapID and loc.uiMapID == oLoc.uiMapID then
                                                    local dx = ((loc.x or 0) - (oLoc.x or 0)) * 40
                                                    local dy = ((loc.y or 0) - (oLoc.y or 0)) * 40
                                                    within = (dx * dx + dy * dy) <= 7225
                                                elseif wLoc and entry.wLoc and (wLoc.instanceID or 1) == (entry.wLoc.instanceID or 1) then
                                                    local dx = (wLoc.x or 0) - (entry.wLoc.x or 0)
                                                    local dy = (wLoc.y or 0) - (entry.wLoc.y or 0)
                                                    within = (dx * dx + dy * dy) <= 7225
                                                else
                                                    within = LocationPairDistance(loc, oLoc) <= 85
                                                end
                                                if within then
                                                    sameHubN = sameHubN + 1
                                                end
                                            else
                                                local oLoc = multiLoc and BestNodeLocation(other, loc, nil, oracle, evalSnap, collapsed.graph) or entry.loc
                                                if oLoc and LocationPairDistance(loc, oLoc) <= 85 then
                                                    sameHubN = sameHubN + 1
                                                end
                                            end
                                        end
                                    end
                                end
                                if node.kind == "turnin" then
                                    local uList = turninUnlockCands[node]
                                    if uList then
                                        for _, u in ipairs(uList) do
                                            if inRemaining[u.pNode] and satSet and satSet[u.pNode] == true
                                                and u.oRec and IsQuestNewlyUnlockedByTurnin(u.oRec, node.questID, doneNodes, snapshot, nil, qRec)
                                            then
                                                newlyUnl = newlyUnl + 1
                                            end
                                        end
                                    end
                                elseif node.kind == "objective" then
                                    local ovList = objOverlapPickups[node]
                                    if ovList then
                                        for _, ov in ipairs(ovList) do
                                            if inRemaining[ov.pNode] and satSet and satSet[ov.pNode] == true and ov.save and ov.save > dfRisk then
                                                dfRisk = ov.save
                                            end
                                        end
                                    end
                                end
                                local pLvl = (snapshot and snapshot.level) or 1
                                local qLvl = (qRec and (qRec.questLevel or qRec.minLevel)) or pLvl
                                local dLvl = qLvl - pLvl
                                local qProg = 0
                                if node.kind == "objective" and cmRoll and cmRoll.ComputeNodeProgress then
                                    qProg = cmRoll:ComputeNodeProgress(node, collapsed, snapshot) or 0
                                end
                                local isActQ = (snapshot and snapshot.activeQuests and node.questID and snapshot.activeQuests[node.questID] ~= nil)
                                    or (doneNodes and node.questID and doneNodes["pickup:" .. tostring(node.questID)] == true)
                                local cUrg = 0
                                local cqpN = CR.Solver and CR.Solver.ClassQuestPlanner
                                if cqpN and qRec and cqpN:IsEnabled(config) then
                                    local cs = cqpN:EvaluateTiming(qRec, pLvl, isActQ, node.questID)
                                    cUrg = (cs == "active_critical") and 1.0 or ((cs == "active_recommended") and 0.25 or 0)
                                end
                                if cUrg == 0 and qRec and (qRec.reqSkill ~= nil or (qRec.minLevel or 1) <= 10) then
                                    local ppN = CR.Solver and CR.Solver.ProfessionPlanner
                                    if ppN and ppN:IsEnabled(config) then
                                        local ps = ppN:EvaluateTiming(qRec, snapshot, isActQ, node.questID)
                                        cUrg = (ps == "active_starter") and 0.85
                                            or ((ps == "active_major") and 0.35
                                            or ((ps == "active_recommended") and 0.15 or 0))
                                    end
                                end
                                local dCur = loc and rCurPos and LocationPairDistance(rCurPos, loc) or math.huge
                                if node.kind == "objective" and isActQ and rCurPos == initialPos and dCur > 155 and rCurPos.uiMapID
                                    and guidLive and guidLive.MinDistanceToQuestSpawns
                                then
                                    local ld = guidLive:MinDistanceToQuestSpawns(rCurPos, node.questID, { node }, collapsed.graph, rCurPos.uiMapID, snapshot)
                                    if type(ld) == "number" and ld < dCur then dCur = ld end
                                end
                                local suppressAreaN = (hasRemainingInitHubPickup or minLocalHubPickupDist <= 140) and dCur > 220
                                local heuristicBase = cost
                                local simFreeN = hasExplicitCap and math.max(0, logCap - simLogCount) or 20
                                neuralCtx.travelSec = t
                                neuralCtx.walkSec = walkSec
                                neuralCtx.minExecTravelSec = minExecTravelSec
                                neuralCtx.kind = node.kind
                                neuralCtx.mode = mode
                                neuralCtx.distCurYards = dCur
                                neuralCtx.distInitYards = (initialPos and loc) and LocationPairDistance(initialPos, loc) or math.huge
                                neuralCtx.remWorkSec = EffectiveNodeWorkSeconds(node, collapsed, evalSnap)
                                neuralCtx.questProgress = qProg
                                neuralCtx.remInitHubPickups = remInitHubCount
                                neuralCtx.sameHubNeighbors85y = sameHubN
                                neuralCtx.pickupOverlapSaveSec = (node.kind == "pickup" and contBonus < 0) and (-contBonus) or 0
                                neuralCtx.doubleFarmRiskSec = dfRisk
                                neuralCtx.holdbackPenaltySec = holdbackPenalty
                                neuralCtx.newlyUnlockedCount = newlyUnl
                                neuralCtx.unlockSynergySec = (rolloutUnlockBonus < 0) and (-rolloutUnlockBonus) or 0
                                neuralCtx.activeNearFocus = (not suppressAreaN and node.kind == "objective" and holdbackPenalty == 0 and t <= 35 and (dCur <= 155 or t <= 18))
                                neuralCtx.activeMidFocus = (not suppressAreaN and node.kind == "objective" and holdbackPenalty == 0 and isActQ and t <= 60 and (dCur <= 400 or t <= 40))
                                neuralCtx.freeSlots = simFreeN
                                local isGoldModeN = (config and (config.autoPreset == "gold" or (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(snapshot)))) == true
                                neuralCtx.xpEfficiencyRatio = isGoldModeN
                                    and (((qRec and cmRoll and cmRoll.ComputeEffectiveQuestCopper and cmRoll:ComputeEffectiveQuestCopper(qRec, pLvl, snapshot)) or (pLvl * 200)) / math.max(1000, pLvl * 250))
                                    or (((qRec and type(qRec.rewardXP) == "number" and qRec.rewardXP > 0) and qRec.rewardXP or (pLvl * 110)) / math.max(1000, pLvl * 120))
                                neuralCtx.decayUrgency = (dLvl == -5 or (dLvl == -4 and ((snapshot and snapshot.xpPct) or 0) >= 0.75)) and 1 or (dLvl == -4 and 0.5 or 0)
                                neuralCtx.intraZoneHearthBlocked = hearthBlockedInZone
                                neuralCtx.classUrgency = cUrg
                                neuralCtx.hasLocalActiveWork = hasLocalActiveWorkInZone
                                local neuralRegret = neuralScorer:ScoreCandidate(neuralCtx)
                                -- Keep WSPT partial completion, hearthstone block, class/elite/macro guardrails unattenuated;
                                -- combine ML regret with continuous routing baseline.
                                local wsptCredit = 0
                                if node.kind == "objective" and isActQ and qProg >= 0.45 then
                                    wsptCredit = -math.min(35, qProg * 36)
                                end
                                cost = 0.60 * neuralRegret + 0.40 * heuristicBase + wsptCredit + hearthOppPen
                            else
                                cost = cost + hearthOppPen
                            end
                            if #seq == 0 and forcedFirstId and node.id == forcedFirstId then
                                cost = cost - 100000
                            end
                        end
                        if IsAutoPriorityTargetNode(node, autoPrioID, autoPrioKind) then
                            cost = cost - 1000000
                        end
                        if cost < bestCost - 1e-6
                            or (math.abs(cost - bestCost) <= 1e-6 and bestIdx and CompareIDs(node.id, remaining[bestIdx].id))
                        then
                            secondIdx, secondCost = bestIdx, bestCost
                            bestIdx, bestCost, bestLoc, bestTravel, bestMode = i, cost, loc, t, mode
                        elseif cost < secondCost then
                            secondIdx, secondCost = i, cost
                        end
                        rolloutEvalCount = rolloutEvalCount + 1
                        if maybeYield then maybeYield() end
                    end
                end
                if #seq == 0 and not forcedFirstId and useNeuralPolicy and bestIdx and secondIdx
                    and (secondCost - bestCost) <= 5.0 and remaining[secondIdx]
                then
                    beamRunnerUpId = remaining[secondIdx].id
                    beamRunnerUpGap = secondCost - bestCost
                end
                return bestIdx, bestLoc, bestTravel, bestMode
            end

            while #remaining > 0 and safety < 256 do
                safety = safety + 1
                local remFrac = (#remaining / totalRollout)
                local workFrac = math.max(0, math.min(1, 1 - remFrac * remFrac))
                setProgress(pStart + (pEnd - pStart) * workFrac)
                local evalSnap = snapshot
                if rolloutHearthCtx then
                    rolloutHearthCtx.stepSnap.hearthReady = (not rolloutHearthUsed) and (rolloutElapsed >= rolloutReadyAt)
                    evalSnap = rolloutHearthCtx.stepSnap
                end

                local bestIdx, bestLoc, bestTravel, bestMode = findBestCandidate(hasExplicitCap, evalSnap)
                if not bestIdx and hasExplicitCap then
                    bestIdx, bestLoc, bestTravel, bestMode = findBestCandidate(false, evalSnap)
                end
                if not bestIdx then break end

                local chosen = table.remove(remaining, bestIdx)
                inRemaining[chosen] = nil
                doneNodes[chosen.id] = true
                seq[#seq + 1] = chosen
                if rolloutHearthCtx and bestMode == "hearth" then
                    if not firstHearthIdx then
                        firstHearthIdx = #seq
                    end
                    rolloutHearthUsed = true
                    rolloutReadyAt = rolloutElapsed + rolloutHearthCtx.cooldownDuration
                end
                rolloutElapsed = rolloutElapsed + (bestTravel or 0) + EffectiveNodeWorkSeconds(chosen, collapsed, snapshot)
                simLogCount = math.max(0, simLogCount + QuestLogDelta(chosen, collapsed.graph, snapshot))
                if chosen.questID then
                    if chosen.kind == "turnin" then
                        remainingTurninByQuest[chosen.questID] = nil
                    elseif (chosen.kind == "pickup" or chosen.kind == "objective") and remainingNonTurninCount[chosen.questID] then
                        remainingNonTurninCount[chosen.questID] = math.max(0, remainingNonTurninCount[chosen.questID] - 1)
                    end
                end
                local chosenLoc = bestLoc or BestNodeLocation(chosen, rCurPos, nil, oracle, evalSnap, collapsed.graph)
                if chosenLoc then rCurPos = chosenLoc end
                if (#seq % 3 == 0) then maybeYield() end
                local stepPrebuiltGeo = (not isUnifiedNav) and geoGraph and geoGraph.IsAvailable and geoGraph:IsAvailable(curInst, rCurPos and rCurPos.uiMapID) or false
                if not (snapshot and snapshot.onTaxi)
                    and (hasLiveGeo or stepPrebuiltGeo)
                    and oracle and oracle.RecordGeodesicWalkYards
                    and #seq <= 3 and interStepProbes < maxInterStepProbes and #remaining > 0
                    and rCurPos and initialPos and initialPos.uiMapID ~= nil and rCurPos.uiMapID == initialPos.uiMapID
                    and LocationPairDistance(lastProbedPos, rCurPos) >= 350
                then
                    lastProbedPos = rCurPos
                    local wFromStep = (net and net.ToWorldPos and net:ToWorldPos(rCurPos)) or rCurPos
                    local stepCands = {}
                    local stepBucket = {}
                    local stepMaxYards = isUnifiedNav and 240 or self.GEODESIC_PROBE_MAX_YARDS
                    for _, remNode in ipairs(remaining) do
                        if IsNodeSatisfied(remNode, doneNodes, collapsed.graph, snapshot, collapsed) then
                            local candLoc = BestNodeLocation(remNode, rCurPos, nil, oracle, noHearthSnap, collapsed.graph)
                            if candLoc then
                                local wCand = (net and net.ToWorldPos and net:ToWorldPos(candLoc)) or candLoc
                                local cInst = (wCand and wCand.instanceID) or curInst
                                local dCand = LocationPairDistance(rCurPos, candLoc)
                                if cInst == curInst and dCand <= stepMaxYards
                                    and oracle:LookupGeodesicWalkYards(wFromStep, wCand) == nil
                                then
                                    local estSec = oracle:EstimateTravelSeconds(rCurPos, candLoc, noHearthSnap) or math.huge
                                    local bKey = string.format("%d:%d:%d", cInst, math.floor((wCand.x or 0) / 40), math.floor((wCand.y or 0) / 40))
                                    local prevIdx = stepBucket[bKey]
                                    if not prevIdx then
                                        local idx = #stepCands + 1
                                        stepBucket[bKey] = idx
                                        stepCands[idx] = { wLoc = wCand, estSec = estSec }
                                    elseif estSec < stepCands[prevIdx].estSec then
                                        stepCands[prevIdx] = { wLoc = wCand, estSec = estSec }
                                    end
                                end
                            end
                        end
                    end
                    if #stepCands > 1 then
                        table.sort(stepCands, CompareProbeByEstSec)
                    end
                    local anyFreshStep = false
                    local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
                    local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
                    local stepBudget = math.min(3, maxInterStepProbes - interStepProbes)
                    local liveStepUsed = 0
                    for si = 1, #stepCands do
                        local preYards = stepPrebuiltGeo and geoGraph:QueryDistance(wFromStep, stepCands[si].wLoc, { timbermawBlocked = tmBlocked }) or nil
                        if type(preYards) == "number" and preYards > 0 then
                            oracle:RecordGeodesicWalkYards(wFromStep, stepCands[si].wLoc, preYards)
                            anyFreshStep = true
                            if maybeYield and (si % 2 == 0) then maybeYield() end
                        elseif hasLiveGeo and (not stepPrebuiltGeo) and liveStepUsed < stepBudget then
                            local _, fresh = tp:MeasureGeodesicWalkYards(wFromStep, stepCands[si].wLoc, noHearthSnap, maybeYield, interStepBatchCache)
                            if fresh then
                                anyFreshStep = true
                                interStepProbes = interStepProbes + 1
                            end
                            liveStepUsed = liveStepUsed + 1
                            maybeYield()
                        elseif maybeYield and (si % 2 == 0) then
                            maybeYield()
                        end
                    end
                    if anyFreshStep and (not useNeuralFastPath) then
                        if oracle.ResetEstimateCache then
                            oracle:ResetEstimateCache()
                        elseif oracle.ClearCache then
                            oracle:ClearCache(true, true)
                        end
                    end
                end
            end
            return seq, firstHearthIdx
        end

        job.stage = "rollout"
        local seq1, hearthIdx1 = runRollout(false, 0.44, 0.72)
        local orderedNodes = seq1

        -- 2-Beam Neural Connected-Graph Rollout: when top-2 initial candidates are close, compare full tour cost
        if useNeuralPolicy and beamRunnerUpId and #seq1 >= 4
            and ((not useNeuralFastPath and #candidateNodes <= 28) or (beamRunnerUpGap <= 1.2 and #candidateNodes <= 14))
        then
            local seqBeam, hBeam = runRollout(false, 0.72, 0.76, beamRunnerUpId)
            if #seqBeam == #seq1 and seqBeam[1] and seq1[1] and seqBeam[1].id ~= seq1[1].id then
                local function evalFastTour(seq)
                    local pos = initialPos
                    local sum = 0
                    local pickAt = {}
                    for k, sn in ipairs(seq) do
                        if sn.kind == "pickup" and sn.questID and not pickAt[sn.questID] then
                            pickAt[sn.questID] = k
                        end
                    end
                    for k, sn in ipairs(seq) do
                        local sl = BestNodeLocation(sn, pos, nil, oracle, snapshot, collapsed.graph) or pos
                        local t = oracle:EstimateTravelSeconds(pos, sl, snapshot) or 0
                        sum = sum + t
                        if sn.kind == "objective" and collapsed.graph and collapsed.graph.quests then
                            local bestOv = 0
                            for pqid, pIdx in pairs(pickAt) do
                                if pIdx > k then
                                    local ovK, wSave = self:ComputePickupObjectiveOverlap(collapsed.graph.quests[pqid], sn, collapsed.graph)
                                    if ovK and wSave and wSave > bestOv then bestOv = wSave end
                                end
                            end
                            sum = sum + bestOv
                        end
                        pos = sl
                    end
                    return sum
                end
                if evalFastTour(seqBeam) < evalFastTour(seq1) - 6.0 then
                    orderedNodes = seqBeam
                    seq1 = seqBeam
                    hearthIdx1 = hBeam
                end
            end
        end
        setProgress(0.76)

        -- Deferred-Hearth Candidate Rollout (Out-and-Back Spiral): when Pass 1 burned Hearthstone early while
        -- same-zone non-hub field work remained later, test an outward-first sweep that reserves Hearthstone for the return.
        local hsBindPos = snapshot and snapshot.hearthBindPos
        local sameMapBind = hsBindPos and initialPos and initialPos.uiMapID ~= nil
            and (hsBindPos.uiMapID == nil or hsBindPos.uiMapID == initialPos.uiMapID)
        if rolloutHearthCtx and snapshot and snapshot.hearthReady == true
            and hearthIdx1 ~= nil and hearthIdx1 <= 6 and sameMapBind
            and not isTurninAll and not (config and config.mode == "dungeon_prep")
            and #seq1 >= 3 and #candidateNodes <= 140
        then
            local bindHubLoc = seq1[hearthIdx1] and BestNodeLocation(seq1[hearthIdx1], initialPos, nil, oracle, snapshot, collapsed.graph) or hsBindPos
            local hubGuard = math.max(self.HUB_BATCH_RADIUS_YARDS or 85, 260)
            local hasLaterFieldWork = false
            for idx = hearthIdx1 + 1, #seq1 do
                local n = seq1[idx]
                if n and n.questID and (n.kind == "objective" or n.kind == "turnin") then
                    local nLoc = BestNodeLocation(n, initialPos, nil, oracle, snapshot, collapsed.graph)
                    if nLoc and nLoc.uiMapID == initialPos.uiMapID and bindHubLoc
                        and LocationPairDistance(nLoc, bindHubLoc) > hubGuard
                    then
                        hasLaterFieldWork = true
                        break
                    end
                end
            end
            if hasLaterFieldWork then
                local seq2 = runRollout(true, 0.76, 0.84)
                if #seq2 == #seq1 then
                    local evalCtx = BuildHearthSimContext(snapshot)
                    local function evalTourWithHearth(seq)
                        local pickupPosByQID = {}
                        for idx = 1, #seq do
                            local n = seq[idx]
                            if n and n.kind == "pickup" and n.questID and not pickupPosByQID[n.questID] then
                                pickupPosByQID[n.questID] = idx
                            end
                        end
                        local hasPickups = next(pickupPosByQID) ~= nil
                        local totalTravel = 0
                        local doubleFarm = 0
                        local cPos = initialPos
                        local simElapsed = 0
                        local simHearthUsed = false
                        local simReadyAt = evalCtx and evalCtx.initReadyAt or 0
                        for idx = 1, #seq do
                            local n = seq[idx]
                            local nextN = seq[idx + 1]
                            local nextHint = nextN and NodeLocation(nextN, cPos, nil, oracle, snapshot, collapsed.graph) or nil
                            local evalSnap = snapshot
                            if evalCtx then
                                evalCtx.stepSnap.hearthReady = (not simHearthUsed) and (simElapsed >= simReadyAt)
                                evalSnap = evalCtx.stepSnap
                            end
                            local loc = BestNodeLocation(n, cPos, nextHint, oracle, evalSnap, collapsed.graph) or cPos
                            local t, mode = oracle:EstimateTravelSeconds(cPos, loc, evalSnap)
                            if evalCtx and mode == "hearth" then
                                simHearthUsed = true
                                simReadyAt = simElapsed + evalCtx.cooldownDuration
                            end
                            if hasPickups and n.kind == "objective" and collapsed.graph and collapsed.graph.quests then
                                local bestOv = 0
                                for pQID, pIdx in pairs(pickupPosByQID) do
                                    if pIdx > idx then
                                        local ovKind, wSave = self:ComputePickupObjectiveOverlap(collapsed.graph.quests[pQID], n, collapsed.graph)
                                        if ovKind and wSave > bestOv then
                                            bestOv = wSave
                                        end
                                    end
                                end
                                doubleFarm = doubleFarm + bestOv
                            end
                            totalTravel = totalTravel + (t or 0)
                            simElapsed = simElapsed + (t or 0) + EffectiveNodeWorkSeconds(n, collapsed, evalSnap)
                            if loc then cPos = loc end
                            if maybeYield and (idx % 6 == 0) then maybeYield() end
                        end
                        return totalTravel + doubleFarm
                    end
                    local cost1 = evalTourWithHearth(seq1)
                    local cost2 = evalTourWithHearth(seq2)
                    if cost2 < cost1 - (self.TWO_OPT_MIN_SAVINGS_SEC or 15) then
                        orderedNodes = seq2
                    end
                end
            end
        end

        setProgress(0.84)
        job.stage = "polish"
        if isTurninAll then
            orderedNodes = self:PolishOrderWithSOP(orderedNodes, initialPos, collapsed, snapshot, oracle, maybeYield, {
                minSavingsSec = 2,
                windowLimit = 18,
                allowHeadDisplacement = (autoPrioID == nil),
                lockHeadQuestID = autoPrioID,
            })
            setProgress(0.88)
        elseif prefZoneStatus == "active" then
            local prefZone = config and config.preferredStartZoneID
            local prefNodes, otherNodes = {}, {}
            for _, node in ipairs(orderedNodes) do
                local loc = NodeLocation(node)
                local inPref = (loc and loc.uiMapID == prefZone) or ((nodeMacroBonus[node.id] or 0) < -10000)
                if inPref then
                    prefNodes[#prefNodes + 1] = node
                else
                    otherNodes[#otherNodes + 1] = node
                end
            end
            local polishOpts = { windowLimit = 14, maxBlock = 3, maxPasses = 2, lockHeadQuestID = autoPrioID }
            if #prefNodes > 1 then
                prefNodes = self:PolishOrderWith2Opt(prefNodes, initialPos, collapsed, snapshot, oracle, maybeYield, polishOpts)
            end
            local afterPrefPos = (#prefNodes > 0 and NodeLocation(prefNodes[#prefNodes])) or initialPos
            if #otherNodes > 1 then
                otherNodes = self:PolishOrderWith2Opt(otherNodes, afterPrefPos, collapsed, snapshot, oracle, maybeYield, polishOpts)
            end
            local combined = {}
            for _, n in ipairs(prefNodes) do combined[#combined + 1] = n end
            for _, n in ipairs(otherNodes) do combined[#combined + 1] = n end
            orderedNodes = combined
            setProgress(0.88)
        else
            orderedNodes = self:WeaveEnRouteTurninsAndPickups(orderedNodes, initialPos, collapsed, snapshot, config, oracle, {
                isStabilize = false,
                maybeYield = maybeYield,
                closureSet = closureSet,
            })
            if self.CompactHubNPCVisits and #orderedNodes >= 2 then
                orderedNodes = self:CompactHubNPCVisits(orderedNodes, initialPos, collapsed, snapshot, {
                    lockHeadQuestID = autoPrioID,
                    maybeYield = maybeYield,
                })
            end
            setProgress(0.88)
            local polishOpts = useNeuralFastPath
                and { windowLimit = 8, maxBlock = 2, maxPasses = 1, lockHeadQuestID = autoPrioID }
                or { windowLimit = 14, maxBlock = 3, maxPasses = 2, lockHeadQuestID = autoPrioID }
            orderedNodes = self:PolishOrderWith2Opt(orderedNodes, initialPos, collapsed, snapshot, oracle, maybeYield, polishOpts)
            setProgress(0.90)
        end
        if oracle and initialPos and #orderedNodes >= 1 then
            orderedNodes = self:WeaveNearbyFlightDiscoveries(orderedNodes, initialPos, snapshot, oracle, {
                maybeYield = maybeYield,
                skippedNodes = nil,
            })
        end
        if self.CompactHubNPCVisits and #orderedNodes >= 2 then
            orderedNodes = self:CompactHubNPCVisits(orderedNodes, initialPos, collapsed, snapshot, {
                lockHeadQuestID = autoPrioID,
                maybeYield = maybeYield,
            })
        end
        setProgress(0.92)
        job.stage = "finalize"
        if maybeYield then maybeYield() end

        orderedNodes = self:MergeColocatedObjectives(orderedNodes)

        local timedQuestAlert = nil
        if self.EnforceTimedQuestDeadlines then
            local stabCfgT = config and config.stabilize
            local sqLookT, snLookT, saqLookT = nil, nil, nil
            if CR.Config and CR.Config.GetSkippedLookup then
                sqLookT, snLookT, saqLookT = CR.Config:GetSkippedLookup(snapshot and snapshot.activeQuests)
            end
            orderedNodes, timedQuestAlert = self:EnforceTimedQuestDeadlines(
                orderedNodes,
                initialPos,
                collapsed,
                snapshot,
                oracle,
                {
                    skippedQuests = (stabCfgT and stabCfgT.skippedQuests) or sqLookT,
                    skippedNodes = (stabCfgT and stabCfgT.skippedNodes) or snLookT,
                    skippedActiveQuests = (stabCfgT and stabCfgT.skippedActiveQuests) or saqLookT,
                    maybeYield = maybeYield,
                }
            )
        end

        local totalSeconds = 0
        local evalPos = initialPos
        local finalHearthCtx = BuildHearthSimContext(snapshot)
        local finalHearthUsed = false
        local finalReadyAt = finalHearthCtx and finalHearthCtx.initReadyAt or nil
        for i, node in ipairs(orderedNodes) do
            setProgress(0.92 + 0.03 * (i / math.max(1, #orderedNodes)))
            if maybeYield and (i % 4 == 0) then maybeYield() end
            local nextHint = orderedNodes[i + 1] and NodeLocation(orderedNodes[i + 1]) or nil
            local evalSnap = snapshot
            if finalHearthCtx then
                finalHearthCtx.stepSnap.hearthReady = (not finalHearthUsed) and (totalSeconds >= finalReadyAt)
                evalSnap = finalHearthCtx.stepSnap
            end
            local loc = BestNodeLocation(node, evalPos, nextHint, oracle, evalSnap, collapsed.graph) or evalPos
            local t, mode = 0, nil
            if oracle then
                t, mode = oracle:EstimateTravelSeconds(evalPos, loc, evalSnap)
            end
            if finalHearthCtx and mode == "hearth" then
                finalHearthUsed = true
                finalReadyAt = totalSeconds + finalHearthCtx.cooldownDuration
            end
            totalSeconds = totalSeconds + (t or 0) + EffectiveNodeWorkSeconds(node, collapsed, evalSnap)
            if loc then evalPos = loc end
        end

        if maybeYield then maybeYield() end
        local hearthReservation = CR.Solver.CostModel and CR.Solver.CostModel.SelectOptimalHearthStep
            and CR.Solver.CostModel:SelectOptimalHearthStep(orderedNodes, initialPos, snapshot, oracle, config)
            or nil
        if maybeYield then maybeYield() end

        local activeQuestIDs = ExtractActiveQuestIDs(snapshot)

        local eliteWarning = nil
        local skipElites = collapsed and collapsed.skippedEliteQuests
        local tgtElites = collapsed and collapsed.targetedSoloEliteQuests
        if type(skipElites) == "table" and #skipElites > 0 then
            if #skipElites == 1 then
                local q = skipElites[1]
                local ql = tonumber(q.level) or 1
                eliteWarning = string.format("|cffffaa33Skipped Elite (solo):|r %s [%d+] \226\128\148 join group or Lvl %d+",
                    tostring(q.name or ("Quest " .. tostring(q.questID))), ql, ql + 2)
            else
                local parts = {}
                for i = 1, math.min(2, #skipElites) do
                    local q = skipElites[i]
                    parts[#parts + 1] = string.format("%s [%d+]",
                        tostring(q.name or ("Quest " .. tostring(q.questID))), tonumber(q.level) or 1)
                end
                if #skipElites > 2 then
                    parts[#parts + 1] = string.format("+%d more", #skipElites - 2)
                end
                eliteWarning = string.format("|cffffaa33Skipped Elite (%d):|r %s \226\128\148 join group or +2 lvls",
                    #skipElites, table.concat(parts, ", "))
            end
        elseif type(tgtElites) == "table" and #tgtElites > 0 then
            local q = tgtElites[1]
            local ql = tonumber(q.level) or 1
            eliteWarning = string.format("|cffffaa33Elite Warning:|r %s [%d+] \226\128\148 group or Lvl %d+ recommended",
                tostring(q.name or ("Quest " .. tostring(q.questID))), ql, ql + 2)
        end

        local plan = {
            mode = (config and config.mode) or "auto",
            preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, config and config.autoPreset)) or (config and config.autoPreset) or "leveling",
            subMode = (config and config.targetSubMode) or "recommended",
            closureSet = closureSet,
            preferredStartZoneID = (prefZoneStatus == "active") and (config and config.preferredStartZoneID) or nil,
            preferredStartZoneExhausted = (prefZoneStatus == "exhausted"),
            dungeonID = (dungeonSpec and not dungeonSpec.dungeonCompleted and not dungeonSpec.noDungeonSelected) and dungeonSpec.dungeonID or nil,
            dungeonName = (dungeonSpec and not dungeonSpec.dungeonCompleted and not dungeonSpec.noDungeonSelected) and dungeonSpec.dungeonName or nil,
            completedDungeonID = (dungeonSpec and dungeonSpec.dungeonCompleted == true) and dungeonSpec.dungeonID or nil,
            completedDungeonName = (dungeonSpec and dungeonSpec.dungeonCompleted == true) and dungeonSpec.dungeonName or nil,
            dungeonCompleted = (dungeonSpec and dungeonSpec.dungeonCompleted == true) or false,
            noDungeonSelected = (dungeonSpec and dungeonSpec.noDungeonSelected == true) or false,
            postDungeonTurnin = isPostDungeonTurnin,
            completedDungeonTurninSet = dungeonSpec and dungeonSpec.completedDungeonTurninSet or nil,
            dungeonPickupOnlySet = dungeonSpec and dungeonSpec.dungeonPickupOnlySet or nil,
            outsidePrereqSet = dungeonSpec and dungeonSpec.outsidePrereqSet or nil,
            logWarning = dungeonSpec and dungeonSpec.logWarning or nil,
            eliteWarning = eliteWarning,
            timedQuestAlert = timedQuestAlert,
            graph = collapsed.graph,
            collapsed = collapsed,
            clusters = orderedClusters,
            orderedNodes = orderedNodes,
            activeQuestIDs = activeQuestIDs,
            hearthReservation = hearthReservation,
            totalSeconds = totalSeconds,
            activeChapter = activeChapter,
            horizonChapters = horizonChapters,
        }

        local stab = config and config.stabilize
        if type(stab) == "table" then
            setProgress(0.95)
            job.stage = "stabilize"
            maybeYield()
            if type(stab.filterSkippedFn) == "function" then
                stab.filterSkippedFn(plan)
            end
            plan = self:StabilizePlan(stab.prevPlan, plan, collapsed, snapshot, {
                forceReplan = stab.forceReplan == true,
                modeSignature = stab.modeSignature,
                skippedNodes = stab.skippedNodes,
                skippedQuests = stab.skippedQuests,
                skippedActiveQuests = stab.skippedActiveQuests,
                acceptedQuests = stab.acceptedQuests,
                turnedInQuests = stab.turnedInQuests,
                oracle = oracle,
                maybeYield = maybeYield,
                config = config,
            })
            if type(plan) == "table" then
                plan._stabilizedByJob = true
            end
            setProgress(0.99)
            if _G.debugprofilestop then
                coroutine.yield()
                sliceStart = _G.debugprofilestop()
            end
        end

        return plan
    end)

    function job:Step(overrideBudgetMs)
        if self.status ~= "running" then
            return self.status, self.plan
        end
        activeBudgetMs = (type(overrideBudgetMs) == "number" and overrideBudgetMs > 0) and overrideBudgetMs or budgetMs
        local prof = CR.Profiler
        local stageName = self.stage or "step"
        local st0, sm0 = prof and prof:Begin("RouteSolver:Step")
        sliceStart = (_G.debugprofilestop and _G.debugprofilestop()) or 0
        if oracle then
            oracle._activeYieldFn = curYieldFn
            if oracle.BeginSolveBatch then oracle:BeginSolveBatch(snapshot, self._oracleBatch) end
        end
        local ok, res = coroutine.resume(co)
        if oracle then
            if oracle.EndSolveBatch then oracle:EndSolveBatch() end
            if oracle._activeYieldFn == curYieldFn then oracle._activeYieldFn = nil end
        end
        if not ok then
            local errDetail = "err:" .. stageName .. ":" .. tostring(res):sub(1, 80)
            if prof and st0 then prof:End("RouteSolver:Step", st0, sm0, errDetail) end
            if CR and CR.Debug then
                CR:Debug("RouteSolver coroutine error:", stageName, tostring(res))
            end
            self.status = "error"
            self.error = res
            return "error", nil, res
        end
        if prof and st0 then prof:End("RouteSolver:Step", st0, sm0, stageName) end
        if coroutine.status(co) == "dead" then
            self.status = "ready"
            self.progress = 1
            self.stage = "done"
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

function RouteSolver:Solve(collapsed, clusters, snapshot, config, oracle)
    local job = self:CreateSolveJob(collapsed, clusters, snapshot, config, oracle)
    local plan, err = job:RunToCompletion()
    if not plan and err then
        error(err, 0)
    end
    return plan
end

--- Bounded 2-hop Quest DAG lookahead: expands top local pickups and follow-up chains into solver candidates.
function RouteSolver:ExpandLookaheadHorizon(candidateNodes, seenNode, nodeMacroBonus, collapsed, snapshot, initialPos, strictOutdoor, skippedQuests, skippedNodes, config, maybeYield)
    local graph = collapsed and collapsed.graph
    local nodeStates = collapsed and collapsed.nodeStates
    if not graph or not graph.nodes or not graph.quests or not nodeStates then return 0 end

    local maxPickups = self.LOOKAHEAD_MAX_PICKUPS or 8
    local maxHops = self.LOOKAHEAD_MAX_CHAIN_HOPS or 2
    local maxExtra = self.LOOKAHEAD_MAX_EXTRA_NODES or 28
    local horizonRad = self.LOOKAHEAD_RADIUS_YARDS or 1600
    local initMapID = initialPos and initialPos.uiMapID
    local initInst = (initialPos and initialPos.instanceID) or 1
    local extraAdded = 0

    local function isEligibleLookaheadQuest(qID, rec)
        if not rec or not qID then return false end
        if skippedQuests and skippedQuests[qID] then return false end
        if strictOutdoor and (rec.isDungeon or rec.isRepeatable) then return false end
        local lcRef = CR.Graph and CR.Graph.LiveCollapse
        if strictOutdoor and lcRef then
            local allowPvPCfg = (config and config.includePvPQuests == true)
                or (CR.Config and CR.Config.Get and CR.Config:Get("includePvPQuests") == true)
            if not allowPvPCfg and lcRef.IsPvPQuestRecord and lcRef:IsPvPQuestRecord(qID, rec, nil) then
                return false
            end
            if lcRef.IsBagOnlyTurninQuest and lcRef:IsBagOnlyTurninQuest(qID, rec) then
                return false
            end
        end
        if rec.isInteriorFinisher or rec.hasInteriorFinisher or rec.hasMissingFinisher then return false end
        return IsNodeAllowedForPlanMode(
            (config and config.mode) or "auto",
            (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, config and config.autoPreset)) or (config and config.autoPreset) or "leveling",
            ResolvePinnedQuestID(snapshot, config),
            graph, nodeStates, snapshot, nil,
            { id = "pickup:" .. tostring(qID), kind = "pickup", questID = qID, locations = rec.starters or {} },
            rec, config
        )
    end

    local function pushPendingLifecycleForQuest(qID, rec, bonusTag)
        if extraAdded >= maxExtra or not rec then return 0 end
        local qExtra = 0
        for idx, ob in ipairs(rec.objectives or {}) do
            if extraAdded >= maxExtra then break end
            local oid = "obj:" .. tostring(qID) .. ":" .. tostring(ob.index or idx)
            local oNode = graph.nodes[oid]
            local oSt = nodeStates[oid]
            if oNode and not seenNode[oid] and not (skippedNodes and skippedNodes[oid])
                and oSt and oSt.status ~= "done" and oSt.status ~= "skipped"
                and #(oNode.locations or {}) > 0
            then
                local oLoc = NodeLocation(oNode)
                if not initInst or not oLoc or (oLoc.instanceID or 1) == initInst then
                    seenNode[oid] = true
                    candidateNodes[#candidateNodes + 1] = oNode
                    if bonusTag and nodeMacroBonus then nodeMacroBonus[oid] = bonusTag end
                    extraAdded = extraAdded + 1
                    qExtra = qExtra + 1
                end
            end
        end
        if extraAdded < maxExtra then
            local tid = "turnin:" .. tostring(qID)
            local tNode = graph.nodes[tid]
            local tSt = nodeStates[tid]
            if tNode and not seenNode[tid] and not (skippedNodes and skippedNodes[tid])
                and tSt and tSt.status ~= "done" and tSt.status ~= "skipped"
                and not (tNode.isInteriorFinisher or tNode.isMissingFinisher)
                and NodeLocation(tNode) ~= nil
            then
                seenNode[tid] = true
                candidateNodes[#candidateNodes + 1] = tNode
                if bonusTag and nodeMacroBonus then nodeMacroBonus[tid] = bonusTag end
                extraAdded = extraAdded + 1
                qExtra = qExtra + 1
            end
        end
        return qExtra
    end

    -- 1) Expand closest local pickup quests to full pickup -> objectives -> turnin lifecycle
    local localPickups = {}
    for _, n in ipairs(candidateNodes) do
        if n and n.kind == "pickup" and n.questID and not n.locations_empty then
            local loc = NodeLocation(n)
            if loc and (not initMapID or not loc.uiMapID or loc.uiMapID == initMapID) then
                local d = initialPos and LocationPairDistance(initialPos, loc) or 0
                if d <= horizonRad then
                    localPickups[#localPickups + 1] = { qID = n.questID, dist = d, nid = n.id }
                end
            end
        end
    end
    table.sort(localPickups, function(a, b)
        if math.abs(a.dist - b.dist) > 1e-3 then return a.dist < b.dist end
        return a.qID < b.qID
    end)
    for i = 1, math.min(#localPickups, maxPickups) do
        if maybeYield then maybeYield() end
        if extraAdded >= maxExtra then break end
        local lp = localPickups[i]
        local rec = graph.quests[lp.qID]
        if isEligibleLookaheadQuest(lp.qID, rec) then
            pushPendingLifecycleForQuest(lp.qID, rec, nodeMacroBonus and nodeMacroBonus[lp.nid])
        end
    end

    -- 2) Expand up to 2 hops of prereq-locked follow-up quests unlocked by turn-ins in candidateNodes
    local simulatedTurnins = {}
    local queue = {}
    local inQueue = {}
    for _, n in ipairs(candidateNodes) do
        if n and n.kind == "turnin" and n.questID then
            simulatedTurnins[n.id] = true
            local tLoc = NodeLocation(n)
            local inHoriz = tLoc and (tLoc.instanceID or 1) == initInst
                and ((not initMapID or tLoc.uiMapID == initMapID) or (initialPos and LocationPairDistance(initialPos, tLoc) <= horizonRad))
            if inHoriz and not inQueue[n.questID] then
                inQueue[n.questID] = true
                queue[#queue + 1] = { qID = n.questID, hops = 0, bonus = nodeMacroBonus and nodeMacroBonus[n.id] }
            end
        end
    end
    local qHead = 1
    while qHead <= #queue and extraAdded < maxExtra do
        local curr = queue[qHead]
        qHead = qHead + 1
        if curr.hops < maxHops then
            local pRec = graph.quests[curr.qID]
            local children = {}
            local seenC = {}
            for _, cid in ipairs((graph.unlocks and graph.unlocks[curr.qID]) or {}) do
                if not seenC[cid] then seenC[cid] = true; children[#children + 1] = cid end
            end
            if pRec and type(pRec.nextQuestID) == "number" and pRec.nextQuestID > 0 and not seenC[pRec.nextQuestID] then
                children[#children + 1] = pRec.nextQuestID
            end
            table.sort(children)
            for _, cid in ipairs(children) do
                if extraAdded >= maxExtra then break end
                local pNode = graph.nodes["pickup:" .. tostring(cid)]
                local pSt = pNode and nodeStates[pNode.id]
                local cRec = graph.quests[cid]
                if pNode and not seenNode[pNode.id] and not (skippedNodes and skippedNodes[pNode.id])
                    and pSt and not pSt.suppressed and pSt.status == "locked"
                    and (tostring(pSt.reason or ""):sub(1, 11) == "prereq_all:" or pSt.reason == "prereq_any")
                    and isEligibleLookaheadQuest(cid, cRec)
                    and AreQuestPrereqsSatisfied(cRec, simulatedTurnins, snapshot, collapsed)
                then
                    local pLoc = NodeLocation(pNode)
                    if pLoc and (pLoc.instanceID or 1) == initInst
                        and ((not initMapID or pLoc.uiMapID == initMapID) or (initialPos and LocationPairDistance(initialPos, pLoc) <= horizonRad))
                    then
                        seenNode[pNode.id] = true
                        candidateNodes[#candidateNodes + 1] = pNode
                        if curr.bonus and nodeMacroBonus then nodeMacroBonus[pNode.id] = curr.bonus end
                        extraAdded = extraAdded + 1
                        if extraAdded < maxExtra then
                            pushPendingLifecycleForQuest(cid, cRec, curr.bonus)
                        end
                        if graph.nodes["turnin:" .. tostring(cid)] then
                            simulatedTurnins["turnin:" .. tostring(cid)] = true
                            if not inQueue[cid] then
                                inQueue[cid] = true
                                queue[#queue + 1] = { qID = cid, hops = curr.hops + 1, bonus = curr.bonus }
                            end
                        end
                    end
                end
            end
        end
    end
    return extraAdded
end

--- Fast check whether a single ActionNode can be executed immediately given live snapshot state.
function RouteSolver:IsNodeExecutableNow(node, graph, snapshot, collapsed)
    if not node or not node.id then return false end
    local qID = node.questID
    if node.kind == "dungeon" then
        return IsNodeSatisfied(node, {}, graph or {}, snapshot or {}, collapsed)
    end
    if not graph or not graph.quests or not qID then return false end
    local rec = graph.quests[qID]
    if not rec then return false end
    local activeQ = snapshot and snapshot.activeQuests
    local compQ = snapshot and snapshot.completedQuests
    local isComp = (compQ and compQ[qID] == true)
        or (CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.IsQuestCompleted and CR.Compat.QuestAPI:IsQuestCompleted(qID) == true)
    if isComp then return false end
    local sqLook, snLook, saqLook
    if CR.Config and CR.Config.GetSkippedLookup then
        sqLook, snLook, saqLook = CR.Config:GetSkippedLookup(activeQ)
    end
    if (snLook and snLook[node.id]) or (sqLook and sqLook[qID]) or (saqLook and saqLook[qID]) then
        return false
    end

    if node.kind == "pickup" then
        if activeQ and activeQ[qID] ~= nil then return false end
        local st = collapsed and collapsed.nodeStates and collapsed.nodeStates[node.id]
        if st and (st.suppressed or IsHardLockedPickupState(st)) then return false end
        if snapshot and snapshot.questLogCap and snapshot.questLogCount and snapshot.questLogCount >= snapshot.questLogCap then
            return false
        end
        return AreQuestPrereqsSatisfied(rec, {}, snapshot or {}, collapsed or {})
    elseif node.kind == "objective" then
        local active = activeQ and activeQ[qID]
        if not active and not rec.isDirectTurnin then return false end
        if not active and rec.isDirectTurnin and not AreQuestPrereqsSatisfied(rec, {}, snapshot or {}, collapsed or {}) then
            return false
        end
        local lc = CR.Graph and CR.Graph.LiveCollapse
        if active and lc and lc.IsQuestObjectiveFinished and lc:IsQuestObjectiveFinished(node, nil, active, rec) then
            return false
        end
        if active and lc and lc.IsFinisherSkillMet and not lc:IsFinisherSkillMet(rec, snapshot) then
            return false
        end
        return true
    elseif node.kind == "turnin" then
        local active = activeQ and activeQ[qID]
        if active then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            if lc and lc.IsActiveQuestReadyForTurnIn then
                return lc:IsActiveQuestReadyForTurnIn(active, rec, snapshot)
            end
            if active.isFailed == true or active._transientEmptyObjs == true then return false end
            local objs = active.objectives
            if type(objs) == "table" and #objs > 0 then
                local qapi = CR.Compat and CR.Compat.QuestAPI
                for _, ob in ipairs(objs) do
                    local done = (qapi and qapi.IsObjectiveDone and qapi:IsObjectiveDone(ob))
                        or (not (qapi and qapi.IsObjectiveDone) and ob and (ob.finished == true or (type(ob.numRequired) == "number" and ob.numRequired > 0 and (ob.numFulfilled or 0) >= ob.numRequired)))
                    if not done then return false end
                end
                return true
            end
            if active.isComplete == true then return true end
            return #(rec.objectives or {}) == 0
        elseif rec.isDirectTurnin then
            if not AreQuestPrereqsSatisfied(rec, {}, snapshot or {}, collapsed or {}) then return false end
            local lc = CR.Graph and CR.Graph.LiveCollapse
            if type(rec.objectives) == "table" and #rec.objectives > 0 and lc and lc.GetBagItemCount then
                for _, ob in ipairs(rec.objectives) do
                    local need = (lc.GetRequiredItemCount and lc:GetRequiredItemCount(ob, rec)) or tonumber(ob.itemCount) or 1
                    if not ob.itemID or lc:GetBagItemCount(ob.itemID, snapshot) < need then
                        return false
                    end
                end
                return true
            end
        end
        return false
    end
    return true
end

--- Checks whether turning in `questID` newly unlocks any eligible follow-up not yet present in `presentQuestSet`.
function RouteSolver:HasUnmodeledTurninUnlocks(questID, presentQuestSet, graph, snapshot, collapsed)
    if not questID or not graph or not graph.quests then return false end
    local tRec = graph.quests[questID]
    local candSet = {}
    for _, cid in ipairs((graph.unlocks and graph.unlocks[questID]) or {}) do
        candSet[cid] = true
    end
    if tRec and type(tRec.nextQuestID) == "number" and tRec.nextQuestID > 0 then
        candSet[tRec.nextQuestID] = true
    end
    local activeQ = snapshot and snapshot.activeQuests
    local compQ = snapshot and snapshot.completedQuests
    local sqLook, snLook, saqLook
    if CR.Config and CR.Config.GetSkippedLookup then
        sqLook, snLook, saqLook = CR.Config:GetSkippedLookup(activeQ)
    end
    local charInelig = CR.Config and CR.Config.GetCharIneligibleQuests and CR.Config:GetCharIneligibleQuests() or nil
    for _, cid in ipairs(SortedNumericKeys(candSet)) do
        if not (presentQuestSet and presentQuestSet[cid])
            and not (activeQ and activeQ[cid] ~= nil)
            and not (compQ and compQ[cid] == true)
            and not (sqLook and sqLook[cid] == true)
            and not (saqLook and saqLook[cid] == true)
            and not (snLook and snLook["pickup:" .. tostring(cid)] == true)
        then
            local cRec = graph.quests[cid]
            if cRec and IsQuestNewlyUnlockedByTurnin(cRec, questID, {}, snapshot, questID, tRec) then
                local st = collapsed and collapsed.nodeStates and collapsed.nodeStates["pickup:" .. tostring(cid)]
                local staleVerified = st ~= nil
                    and type(st.reason) == "string"
                    and st.reason:find("verified_ineligible", 1, true) ~= nil
                    and not (charInelig and charInelig[cid])
                if not st or staleVerified or (not st.suppressed and not IsHardLockedPickupState(st)) then
                    return true
                end
            end
        end
    end
    return false
end

--- Computes a smart safety buffer (seconds) before a timed quest's deadline.
function RouteSolver:ComputeTimedQuestBuffer(directSec, totalTimeSec)
    local buf = math.max(
        self.TIMED_MIN_BUFFER_SEC or 180,
        (directSec or 0) * (self.TIMED_TRAVEL_BUFFER_RATIO or 0.35) + (self.TIMED_FIXED_BUFFER_SEC or 90)
    )
    buf = math.min(buf, self.TIMED_MAX_BUFFER_SEC or 900)
    if type(totalTimeSec) == "number" and totalTimeSec > 0 then
        buf = math.min(buf, math.max(60, totalTimeSec * 0.45))
    end
    return buf
end

local function FormatTimedAlertDuration(sec)
    local s = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
    if s >= 3600 then
        return string.format("%dh %dm", math.floor(s / 3600), math.floor((s % 3600) / 60))
    elseif s >= 60 then
        return string.format("%dm", math.floor(s / 60 + 0.5))
    end
    return string.format("%ds", s)
end

--- Ensures active timed quests are scheduled early enough to finish before expiry using EDF + safety buffer.
function RouteSolver:EnforceTimedQuestDeadlines(orderedNodes, startPos, collapsed, snapshot, oracle, opts)
    if type(orderedNodes) ~= "table" then return orderedNodes, nil end
    local activeQ = snapshot and snapshot.activeQuests
    if type(activeQ) ~= "table" or next(activeQ) == nil then
        return orderedNodes, nil
    end
    local graph = collapsed and collapsed.graph
    local nodeStates = collapsed and collapsed.nodeStates
    if not graph or type(graph.nodes) ~= "table" then
        return orderedNodes, nil
    end

    opts = opts or {}
    local sqLook, snLook, saqLook = nil, nil, nil
    if (not opts.skippedQuests or not opts.skippedNodes or not opts.skippedActiveQuests) and CR.Config and CR.Config.GetSkippedLookup then
        sqLook, snLook, saqLook = CR.Config:GetSkippedLookup(activeQ)
    end
    local skippedQuests = opts.skippedQuests or sqLook or {}
    local skippedNodes = opts.skippedNodes or snLook or {}
    local skippedActiveQuests = opts.skippedActiveQuests or saqLook or {}
    local maybeYield = opts and opts.maybeYield or nil
    local qapi = CR.Compat and CR.Compat.QuestAPI

    local function getRem(aq)
        if not aq then return nil end
        if qapi and type(qapi.GetRemainingQuestTime) == "function" then
            return qapi:GetRemainingQuestTime(aq)
        end
        return (type(aq.timeLeft) == "number") and math.max(0, aq.timeLeft) or nil
    end

    local function estTravel(a, b)
        if not oracle or not a or not b then return 0 end
        local t = oracle:EstimateTravelSeconds(a, b, snapshot)
        return (type(t) == "number" and t < math.huge) and t or 0
    end

    local function nodeWork(node)
        return EffectiveNodeWorkSeconds(node, collapsed, snapshot) or 0
    end

    local function simulateChainSeconds(fromP, nodesList, upToNodeID)
        local cur = fromP
        local total = 0
        for si, n in ipairs(nodesList or {}) do
            if maybeYield and (si % 4 == 0) then maybeYield() end
            if n then
                local loc = BestNodeLocation(n, cur, nil, oracle, snapshot, graph) or NodeLocation(n)
                total = total + estTravel(cur, loc) + nodeWork(n)
                if loc then cur = loc end
                if n.id == upToNodeID then
                    return total
                end
            end
        end
        return math.huge
    end

    local existingByID = {}
    local existingObjByQuest = {}
    for _, n in ipairs(orderedNodes) do
        if n and n.id then
            existingByID[n.id] = n
            if n.kind == "objective" and n.questID then
                existingObjByQuest[n.questID] = existingObjByQuest[n.questID] or {}
                existingObjByQuest[n.questID][#existingObjByQuest[n.questID] + 1] = n
            end
        end
    end

    local atRisk = {}
    for _, qID in ipairs(SortedNumericKeys(activeQ)) do
        if maybeYield then maybeYield() end
        local aq = activeQ[qID]
        local remSec = getRem(aq)
        if type(remSec) == "number" and remSec > 0 and not skippedQuests[qID] and not skippedActiveQuests[qID] then
            local rec = graph.quests and graph.quests[qID]
            local qChain = {}
            local seenChainID = {}
            if aq.isComplete ~= true then
                if existingObjByQuest[qID] then
                    for _, en in ipairs(existingObjByQuest[qID]) do
                        if en and en.id and not skippedNodes[en.id] and not seenChainID[en.id] then
                            seenChainID[en.id] = true
                            qChain[#qChain + 1] = en
                        end
                    end
                elseif rec and type(rec.objectives) == "table" then
                    for idx, ob in ipairs(rec.objectives) do
                        local nid = "obj:" .. tostring(qID) .. ":" .. tostring(ob.index or idx)
                        local gn = graph.nodes[nid]
                        local st = nodeStates and nodeStates[nid]
                        if gn and not skippedNodes[nid] and not seenChainID[nid]
                            and st and not st.suppressed and st.status ~= "done" and st.status ~= "skipped"
                        then
                            seenChainID[nid] = true
                            qChain[#qChain + 1] = gn
                        end
                    end
                end
            end
            local turninID = "turnin:" .. tostring(qID)
            local tn = existingByID[turninID] or graph.nodes[turninID]
            local tst = nodeStates and nodeStates[turninID]
            if tn and not skippedNodes[turninID] and not seenChainID[turninID]
                and (not tst or (not tst.suppressed and tst.status ~= "done" and tst.status ~= "skipped"))
                and not (tn.isInteriorFinisher or tn.isMissingFinisher or (rec and (rec.hasInteriorFinisher or rec.hasMissingFinisher)))
                and NodeLocation(tn) ~= nil
            then
                seenChainID[turninID] = true
                qChain[#qChain + 1] = tn
            end

            if #qChain > 0 then
                for _, cn in ipairs(qChain) do
                    cn.timeLeftSeconds = remSec
                end
                local targetNodeID = qChain[#qChain].id
                local directSec = simulateChainSeconds(startPos, qChain, targetNodeID)
                local bufSec = self:ComputeTimedQuestBuffer(directSec, aq.timeTotal)
                local plannedSec = simulateChainSeconds(startPos, orderedNodes, targetNodeID)
                if plannedSec + bufSec >= remSec then
                    atRisk[#atRisk + 1] = {
                        qID = qID,
                        qName = (rec and rec.name) or aq.title or ("Quest " .. tostring(qID)),
                        chain = qChain,
                        chainIDSet = seenChainID,
                        remSec = remSec,
                        directSec = directSec,
                        bufSec = bufSec,
                        directSlack = remSec - (directSec + bufSec),
                    }
                end
            end
        end
    end

    if #atRisk == 0 then
        return orderedNodes, nil
    end

    table.sort(atRisk, function(a, b)
        if math.abs(a.directSlack - b.directSlack) > 1e-6 then
            return a.directSlack < b.directSlack
        end
        if math.abs(a.remSec - b.remSec) > 1e-6 then
            return a.remSec < b.remSec
        end
        return a.qID < b.qID
    end)

    local dropIDs = {}
    for _, item in ipairs(atRisk) do
        for nid in pairs(item.chainIDSet) do
            dropIDs[nid] = true
        end
    end

    local result = {}
    for _, n in ipairs(orderedNodes) do
        if n and not dropIDs[n.id] then
            result[#result + 1] = n
        end
    end

    local minInsertIdx = 1
    while minInsertIdx <= #result do
        local k = result[minInsertIdx] and result[minInsertIdx].kind
        if k == "dead_release" or k == "corpse_run" or k == "spirit_healer" then
            minInsertIdx = minInsertIdx + 1
        else
            break
        end
    end

    for _, item in ipairs(atRisk) do
        local bestIdx = minInsertIdx
        if item.directSlack > 60 then
            local maxPrefixSec = math.max(0, item.remSec - item.directSec - item.bufSec)
            local prefixPos = startPos
            local prefixSec = 0
            local chainHeadLoc = BestNodeLocation(item.chain[1], startPos, nil, oracle, snapshot, graph) or NodeLocation(item.chain[1])
            local chainTailWork = 0
            local chainCursor = chainHeadLoc
            for ci, cn in ipairs(item.chain) do
                local cLoc = BestNodeLocation(cn, chainCursor, nil, oracle, snapshot, graph) or NodeLocation(cn)
                if ci > 1 then
                    chainTailWork = chainTailWork + estTravel(chainCursor, cLoc)
                end
                chainTailWork = chainTailWork + nodeWork(cn)
                if cLoc then chainCursor = cLoc end
            end
            for idx = minInsertIdx, #result + 1 do
                if maybeYield then maybeYield() end
                if idx > minInsertIdx then
                    local prevN = result[idx - 1]
                    local prevLoc = BestNodeLocation(prevN, prefixPos, nil, oracle, snapshot, graph) or NodeLocation(prevN)
                    prefixSec = prefixSec + estTravel(prefixPos, prevLoc) + nodeWork(prevN)
                    if prevLoc then prefixPos = prevLoc end
                end
                if prefixSec > maxPrefixSec then
                    break
                end
                local toChain = estTravel(prefixPos, chainHeadLoc)
                if (prefixSec + toChain + chainTailWork + item.bufSec) < item.remSec then
                    bestIdx = idx
                end
            end
        end
        for ci, cn in ipairs(item.chain) do
            cn.timedUrgent = true
            cn.timeLeftSeconds = item.remSec
            table.insert(result, bestIdx + ci - 1, cn)
        end
        if bestIdx == minInsertIdx then
            minInsertIdx = minInsertIdx + #item.chain
        end
    end

    local top = atRisk[1]
    local alert = string.format("|cffff8822Timed Quest Priority:|r %s (%s left — est. %s)",
        tostring(top.qName),
        FormatTimedAlertDuration(top.remSec),
        FormatTimedAlertDuration(top.directSec)
    )
    return result, alert
end

local function ShouldDeferIntraZoneHearth(seq, curPos, snapshot, oracle, graph, activeQ)
    if not (oracle and curPos and snapshot and snapshot.hearthReady == true and seq and seq[1] and curPos.uiMapID ~= nil) then
        return false
    end
    local hLoc = BestNodeLocation(seq[1], curPos, nil, oracle, snapshot, graph)
    local innPos = (snapshot and snapshot.hearthBindPos) or hLoc
    if not (hLoc and innPos and innPos.uiMapID == curPos.uiMapID) then
        return false
    end
    local _, hMode = oracle:EstimateTravelSeconds(curPos, hLoc, snapshot)
    if hMode ~= "hearth" then
        return false
    end
    local nhSnap = {}
    for sk, sv in pairs(snapshot) do nhSnap[sk] = sv end
    nhSnap.hearthReady = false
    for ki = 2, math.min(#seq, 30) do
        local other = seq[ki]
        local aq = other and other.questID and activeQ and activeQ[other.questID]
        if other and other.questID and aq and ((other.kind == "objective" and not aq.isComplete) or (other.kind == "turnin" and aq.isComplete == true)) then
            local oLocBefore = BestNodeLocation(other, curPos, nil, oracle, nhSnap, graph)
            local oLocAfter = BestNodeLocation(other, hLoc, nil, oracle, nhSnap, graph) or oLocBefore
            if oLocBefore and oLocAfter and oLocAfter.uiMapID == innPos.uiMapID and LocationPairDistance(oLocAfter, innPos) > 260 then
                local tOut = oracle:EstimateTravelSeconds(innPos, oLocAfter, nhSnap) or 0
                local tBack = oracle:EstimateTravelSeconds(oLocAfter, hLoc, nhSnap) or 0
                local tDirect = oracle:EstimateTravelSeconds(curPos, oLocBefore, nhSnap) or 0
                if (tOut + tBack - tDirect) > 25 and tDirect < tOut then
                    return true
                end
            end
        end
    end
    return false
end

--- Parsimonious O(1)-window partial recalculation over an existing plan without re-solving all world clusters.
function RouteSolver:TryPartialRecalculate(prevPlan, graph, snapshot, config, oracle, opts)
    opts = opts or {}
    local maybeYield = opts.yieldFn or nil
    if opts.forceReplan == true or type(prevPlan) ~= "table" or type(prevPlan.orderedNodes) ~= "table" or #prevPlan.orderedNodes == 0 then
        return nil, "no_prev_plan"
    end
    if not graph or type(graph.quests) ~= "table" or type(graph.nodes) ~= "table" then
        return nil, "no_graph"
    end
    if snapshot and snapshot.isDeadOrGhost then
        return nil, "dead_or_ghost"
    end
    local mode = (config and config.mode) or prevPlan.mode or "auto"
    local rawPreset = (config and config.autoPreset) or prevPlan.preset or "leveling"
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    if mode ~= "auto" or preset == "turnins" then
        return nil, "unsupported_mode"
    end
    local modeSig = self:ComputeModeSignature(config or prevPlan)
    if prevPlan.modeSignature and prevPlan.modeSignature ~= modeSig then
        return nil, "mode_changed"
    end
    local partialCount = prevPlan._partialChainCount or 0
    if partialCount >= (self.MAX_CONSECUTIVE_PARTIAL_RECALCS or 8) then
        return nil, "partial_chain_cap"
    end
    if prevPlan.originInstanceID and snapshot and snapshot.position and (snapshot.position.instanceID or 1) ~= prevPlan.originInstanceID then
        return nil, "instance_changed"
    end
    local vr = CR.Automation and CR.Automation.VendorRouting
    if vr and vr.ShouldTriggerLiveUpdate and snapshot and snapshot.position and vr:ShouldTriggerLiveUpdate(prevPlan, snapshot.position, snapshot, false) then
        return nil, "urgent_vendor"
    end

    local lc = CR.Graph and CR.Graph.LiveCollapse
    if not lc then return nil, "no_live_collapse" end
    local actQ = snapshot and snapshot.activeQuests
    local cfgSQ, cfgSN, cfgSAQ = nil, nil, nil
    if CR.Config and CR.Config.GetSkippedLookup then
        cfgSQ, cfgSN, cfgSAQ = CR.Config:GetSkippedLookup(actQ)
    end
    local skippedQuests = opts.skippedQuests or cfgSQ or {}
    local skippedNodes = opts.skippedNodes or cfgSN or {}
    local skippedActiveQuests = opts.skippedActiveQuests or cfgSAQ or {}
    local collapsed = lc:Collapse(graph, snapshot, {
        autoPriorityQuestID = (CR.Config and CR.Config.GetAutoPriorityQuestID and select(1, CR.Config:GetAutoPriorityQuestID(snapshot))) or nil,
        allowRepeatable = (preset == "reputation"),
        allowPvPQuests = (config and config.includePvPQuests == true)
            or (CR.Config and CR.Config.Get and CR.Config:Get("includePvPQuests") == true)
            or false,
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
        skippedActiveQuests = skippedActiveQuests,
        yieldFn = maybeYield,
    })
    if maybeYield then maybeYield() end
    local nodeStates = collapsed.nodeStates or {}
    local pinnedID = ResolvePinnedQuestID(snapshot, config)
    local activeQ = (snapshot and snapshot.activeQuests) or {}

    local function cloneNodeLoc(orig)
        return orig
    end

    local kept = {}
    local presentIDs = {}
    local presentQuestSet = {}
    local function isSkipped(id, qID)
        return (id and skippedNodes[id] == true) or (qID and (skippedQuests[qID] == true or skippedActiveQuests[qID] == true))
    end
    for _, prevNode in ipairs(prevPlan.orderedNodes) do
        local k = prevNode and prevNode.kind
        local isEphemeral = (k == "vendor" or k == "auction" or k == "bind_hearth" or k == "dead_release" or k == "corpse_run" or k == "spirit_healer" or k == "prof_trainer" or k == "prof_recipe")
        if prevNode and prevNode.id and not isEphemeral and not isSkipped(prevNode.id, prevNode.questID) then
            local qRec = prevNode.questID and graph.quests[prevNode.questID]
            if prevNode.kind == "objective" and type(prevNode.objectiveIndices) == "table" and #prevNode.objectiveIndices > 1 then
                local remIndices = {}
                local baseNode = nil
                local seenLocs, mergedLocs = {}, {}
                for _, idx in ipairs(prevNode.objectiveIndices) do
                    local nid = "obj:" .. tostring(prevNode.questID) .. ":" .. tostring(idx)
                    if not isSkipped(nid, prevNode.questID) then
                        local gNode = graph.nodes[nid]
                        local st = nodeStates[nid]
                        if gNode and st and st.status ~= "done" and st.status ~= "skipped" and (st.status ~= "locked" or IsChainLockedNodeValidInPrefix(gNode, st, presentIDs, graph, snapshot)) then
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
                if #remIndices >= 1 and baseNode and IsNodeAllowedForPlanMode(mode, preset, pinnedID, graph, nodeStates, snapshot, prevPlan, baseNode, qRec, config) then
                    local rebuilt = CloneObjectiveNode(baseNode)
                    rebuilt.objectiveIndices = remIndices
                    rebuilt.locations = mergedLocs
                    rebuilt.mergedCount = #remIndices
                    kept[#kept + 1] = rebuilt
                    presentIDs[rebuilt.id] = true
                    if prevNode.questID then presentQuestSet[prevNode.questID] = true end
                end
            else
                local gNode = graph.nodes[prevNode.id]
                local st = nodeStates[prevNode.id]
                local chainOk = IsChainLockedNodeValidInPrefix(gNode, st, presentIDs, graph, snapshot)
                if gNode and st and st.status ~= "done" and st.status ~= "skipped" and (st.status ~= "locked" or chainOk)
                    and IsNodeAllowedForPlanMode(mode, preset, pinnedID, graph, nodeStates, snapshot, prevPlan, gNode, qRec, config)
                then
                    kept[#kept + 1] = cloneNodeLoc(gNode)
                    presentIDs[gNode.id] = true
                    if prevNode.questID then presentQuestSet[prevNode.questID] = true end
                end
            end
        end
    end

    if #kept < 2 then
        return nil, "horizon_exhausted"
    end

    -- Collect incremental local delta nodes: newly accepted quests, newly unlocked chain follow-ups, and underfoot hub pickups
    local deltaNodes = {}
    local deltaSeen = {}
    local function pushDelta(node)
        if not node or not node.id or presentIDs[node.id] or deltaSeen[node.id] then return end
        if isSkipped(node.id, node.questID) then return end
        local qRec = node.questID and graph.quests[node.questID]
        if not IsNodeAllowedForPlanMode(mode, preset, pinnedID, graph, nodeStates, snapshot, prevPlan, node, qRec, config) then
            return
        end
        if node.kind ~= "turnin" and NodeLocation(node) == nil then return end
        if node.kind == "turnin" and NodeLocation(node) == nil then return end
        deltaSeen[node.id] = true
        deltaNodes[#deltaNodes + 1] = node
    end

    for _, qID in ipairs(SortedNumericKeys(activeQ)) do
        local rec = graph.quests[qID]
        if rec then
            for idx, ob in ipairs(rec.objectives or {}) do
                local nid = "obj:" .. tostring(qID) .. ":" .. tostring(ob.index or idx)
                local st = nodeStates[nid]
                if st and st.status == "ready" and not st.suppressed then
                    pushDelta(graph.nodes[nid])
                end
            end
            local tid = "turnin:" .. tostring(qID)
            local tSt = nodeStates[tid]
            if tSt and (tSt.status == "ready" or (tSt.status == "pending" and tSt.reason == "objectives_incomplete")) and not tSt.suppressed then
                pushDelta(graph.nodes[tid])
            end
        end
    end

    for _, tQID in ipairs(SortedNumericKeys(opts.turnedInQuests or {})) do
        local tRec = graph.quests[tQID]
        local childList = {}
        local seenC = {}
        for _, cid in ipairs((graph.unlocks and graph.unlocks[tQID]) or {}) do
            if not seenC[cid] then seenC[cid] = true; childList[#childList + 1] = cid end
        end
        if tRec and type(tRec.nextQuestID) == "number" and tRec.nextQuestID > 0 and not seenC[tRec.nextQuestID] then
            childList[#childList + 1] = tRec.nextQuestID
        end
        for _, cid in ipairs(childList) do
            local pSt = nodeStates["pickup:" .. tostring(cid)]
            if pSt and pSt.status == "ready" and not pSt.suppressed then
                pushDelta(graph.nodes["pickup:" .. tostring(cid)])
                local cRec = graph.quests[cid]
                if cRec then
                    for idx, ob in ipairs(cRec.objectives or {}) do
                        local nid = "obj:" .. tostring(cid) .. ":" .. tostring(ob.index or idx)
                        local st = nodeStates[nid]
                        if st and st.status ~= "done" and st.status ~= "skipped" then
                            pushDelta(graph.nodes[nid])
                        end
                    end
                    local tid = "turnin:" .. tostring(cid)
                    local tSt = nodeStates[tid]
                    if tSt and tSt.status ~= "done" and tSt.status ~= "skipped" then
                        pushDelta(graph.nodes[tid])
                    end
                end
            end
        end
    end

    local curPos = snapshot and snapshot.position
    if curPos and curPos.uiMapID then
        local sweepR = self.HUB_SWEEP_RADIUS_YARDS or 195
        for _, rn in ipairs(collapsed.readyNodes or {}) do
            if rn and rn.kind == "pickup" and not presentIDs[rn.id] and not deltaSeen[rn.id] then
                local rl = NodeLocation(rn)
                if rl and rl.uiMapID == curPos.uiMapID and LocationPairDistance(curPos, rl) <= sweepR then
                    pushDelta(rn)
                end
            end
        end
    end

    if #deltaNodes > (self.PARTIAL_RECALC_MAX_DELTA_NODES or 9) then
        return nil, "delta_too_large"
    end

    if #deltaNodes == 0 then
        if not self:IsNodeExecutableNow(kept[1], graph, snapshot, collapsed) then
            local promoted = nil
            for i = 2, math.min(#kept, 6) do
                if self:IsNodeExecutableNow(kept[i], graph, snapshot, collapsed) then
                    local cand = kept[i]
                    local candQ = cand.questID
                    local validOrder = true
                    if candQ then
                        for m = 1, i - 1 do
                            if kept[m] and kept[m].questID == candQ then
                                validOrder = false
                                break
                            end
                        end
                    end
                    if validOrder then
                        promoted = i
                        break
                    end
                end
            end
            if not promoted then
                return nil, "head_blocked"
            end
            local pNode = table.remove(kept, promoted)
            table.insert(kept, 1, pNode)
        end
        if oracle and curPos and #kept >= 3 then
            kept = self:PolishOrderWithSOP(kept, curPos, collapsed, snapshot, oracle, maybeYield, {
                windowLimit = math.min(8, #kept),
                minSavingsSec = self.TWO_OPT_MIN_SAVINGS_SEC or 15,
            })
        end
        if maybeYield then maybeYield() end
        if oracle and curPos and #kept >= 1 then
            kept = self:WeaveEnRouteTurninsAndPickups(kept, curPos, collapsed, snapshot, prevPlan, oracle, {
                isStabilize = true,
                committedJourneyActive = (prevPlan.activeJourneyCommitment ~= nil),
                skippedNodes = skippedNodes,
                skippedQuests = skippedQuests,
                skippedActiveQuests = skippedActiveQuests,
                closureSet = prevPlan.closureSet,
                maybeYield = maybeYield,
            })
        end
        if not self:IsNodeExecutableNow(kept[1], graph, snapshot, collapsed) then
            return nil, "head_not_ready"
        end
        local sameOrder = (#kept == #prevPlan.orderedNodes)
        if sameOrder then
            for i = 1, #kept do
                if kept[i].id ~= prevPlan.orderedNodes[i].id then
                    sameOrder = false
                    break
                end
            end
        end
        if sameOrder then
            if ShouldDeferIntraZoneHearth(kept, curPos, snapshot, oracle, graph, activeQ) then
                return nil, "intra_zone_hearth_defer"
            end
            prevPlan.collapsed = collapsed
            prevPlan.activeQuestIDs = ExtractActiveQuestIDs(snapshot)
            return prevPlan, "consistent_noop"
        end
    else
        local kindOrd = { pickup = 1, objective = 2, turnin = 3 }
        table.sort(deltaNodes, function(a, b)
            local ka, kb = kindOrd[a.kind] or 2, kindOrd[b.kind] or 2
            if ka ~= kb then return ka < kb end
            return tostring(a.id) < tostring(b.id)
        end)
        for _, dNode in ipairs(deltaNodes) do
            local bestPos = #kept + 1
            local bestCost = math.huge
            local maxScan = math.min(#kept + 1, 14)
            local dLoc = NodeLocation(dNode)
            if oracle and curPos and dLoc then
                for pos = 1, maxScan do
                    if maybeYield then maybeYield() end
                    local doneBefore = {}
                    for k = 1, pos - 1 do MarkNodeDone(doneBefore, kept[k]) end
                    local validPos = IsNodeSatisfied(dNode, doneBefore, graph, snapshot, collapsed)
                    if validPos and dNode.questID then
                        for k = pos, #kept do
                            local later = kept[k]
                            if later and later.questID == dNode.questID then
                                if dNode.kind == "pickup" and (later.kind == "objective" or later.kind == "turnin") then
                                    validPos = false; break
                                elseif dNode.kind == "objective" and later.kind == "turnin" then
                                    validPos = false; break
                                end
                            elseif later and later.kind == "pickup" and dNode.kind == "turnin" and later.questID then
                                local lRec = graph.quests[later.questID]
                                if lRec and IsQuestNewlyUnlockedByTurnin(lRec, dNode.questID, doneBefore, snapshot, nil, graph.quests[dNode.questID]) then
                                    validPos = false; break
                                end
                            end
                        end
                    end
                    if validPos then
                        local prevLoc = (pos == 1) and curPos or (BestNodeLocation(kept[pos - 1], curPos, nil, oracle, snapshot, graph) or NodeLocation(kept[pos - 1]))
                        local nextNode = kept[pos]
                        local nextLoc = nextNode and (BestNodeLocation(nextNode, prevLoc, nil, oracle, snapshot, graph) or NodeLocation(nextNode))
                        local insLoc = BestNodeLocation(dNode, prevLoc, nextLoc, oracle, snapshot, graph) or dLoc
                        local detour
                        if prevLoc and nextLoc then
                            detour = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                                + oracle:EstimateTravelSeconds(insLoc, nextLoc, snapshot)
                                - oracle:EstimateTravelSeconds(prevLoc, nextLoc, snapshot)
                        elseif prevLoc then
                            detour = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot)
                        end
                        if detour then
                            local score = detour
                            if prevLoc and LocationPairDistance(prevLoc, insLoc) <= (self.HUB_BATCH_RADIUS_YARDS or 85) then
                                score = score - 12
                            end
                            if dNode.kind == "pickup" and nextNode and nextNode.kind == "objective" then
                                local _, ovSave = self:ComputePickupObjectiveOverlap(graph.quests[dNode.questID], nextNode, graph)
                                if ovSave and ovSave > 0 then
                                    score = score - math.min(35, ovSave)
                                end
                            elseif dNode.kind == "objective" then
                                local prevNode = (pos > 1) and kept[pos - 1] or nil
                                local coCamp = false
                                if prevNode and prevNode.kind == "objective" then
                                    local pLoc = NodeLocation(prevNode)
                                    if ObjectivesInSameArea(dNode, prevNode, 160) or (pLoc and LocationPairDistance(pLoc, insLoc) <= 160) then
                                        coCamp = true
                                    end
                                end
                                if not coCamp and nextNode and nextNode.kind == "objective" then
                                    local nLoc = NodeLocation(nextNode)
                                    if ObjectivesInSameArea(dNode, nextNode, 160) or (nLoc and LocationPairDistance(nLoc, insLoc) <= 160) then
                                        coCamp = true
                                    end
                                end
                                if coCamp then
                                    score = score - 35
                                end
                            end
                            if dNode.kind == "turnin" and pos <= #kept and prevLoc then
                                local insTravel = oracle:EstimateTravelSeconds(prevLoc, insLoc, snapshot) or 0
                                local laterSlice = {}
                                for k = pos, math.min(#kept, pos + 6) do laterSlice[#laterSlice + 1] = kept[k] end
                                if #laterSlice > 0 and insTravel > 2.5 then
                                    local _, _, blocked = self:EvaluateSameHubTurninHoldback(
                                        dNode, insLoc, prevLoc, laterSlice, nil, nil,
                                        graph, doneBefore, snapshot, collapsed, oracle, snapshot, nil,
                                        insTravel, "walk", { isTurninAll = false }
                                    )
                                    if blocked then score = nil end
                                end
                            end
                            if score and score < bestCost then
                                bestCost = score
                                bestPos = pos
                            end
                        end
                    end
                end
            end
            table.insert(kept, bestPos, dNode)
            presentIDs[dNode.id] = true
        end
        kept = self:MergeColocatedObjectives(kept)
        if oracle and curPos and #kept >= 3 then
            kept = self:PolishOrderWithSOP(kept, curPos, collapsed, snapshot, oracle, maybeYield, {
                windowLimit = math.min(10, #kept),
                minSavingsSec = self.TWO_OPT_MIN_SAVINGS_SEC or 15,
            })
        end
        if not self:IsNodeExecutableNow(kept[1], graph, snapshot, collapsed) then
            return nil, "repaired_head_not_ready"
        end
    end

    if self.CompactHubNPCVisits and #kept >= 2 then
        kept = self:CompactHubNPCVisits(kept, curPos, collapsed, snapshot, {
            lockHeadQuestID = pinnedID,
            maybeYield = maybeYield,
        })
    end
    if maybeYield then maybeYield() end
    -- Guard against executing an intra-zone Hearthstone early while distant active same-zone work remains
    if ShouldDeferIntraZoneHearth(kept, curPos, snapshot, oracle, graph, activeQ) then
        return nil, "intra_zone_hearth_defer"
    end
    local timedAlert = nil
    if self.EnforceTimedQuestDeadlines then
        kept, timedAlert = self:EnforceTimedQuestDeadlines(kept, curPos, collapsed, snapshot, oracle, {
            skippedQuests = skippedQuests,
            skippedNodes = skippedNodes,
            skippedActiveQuests = skippedActiveQuests,
            maybeYield = maybeYield,
        })
    end

    local repaired = {}
    for k, v in pairs(prevPlan) do
        repaired[k] = v
    end
    repaired.graph = graph
    repaired.collapsed = collapsed
    repaired.orderedNodes = kept
    repaired.timedQuestAlert = timedAlert
    repaired.activeQuestIDs = ExtractActiveQuestIDs(snapshot)
    repaired.modeSignature = modeSig
    repaired._partialChainCount = partialCount + 1
    local hoP = CR.Solver and CR.Solver.HorizonOrchestrator
    if prevPlan.activeJourneyCommitment then
        local targetInHeadWindow = false
        for i = 1, math.min(3, #kept) do
            if kept[i] and kept[i].id == prevPlan.activeJourneyCommitment.targetNodeID then
                targetInHeadWindow = true
                break
            end
        end
        repaired.activeJourneyCommitment = targetInHeadWindow
            and ((hoP and hoP.CloneTransitArc) and hoP:CloneTransitArc(prevPlan.activeJourneyCommitment) or prevPlan.activeJourneyCommitment)
            or nil
    end
    return repaired, "partial_repaired"
end

do
    local rawTryPartial = RouteSolver.TryPartialRecalculate
    function RouteSolver:TryPartialRecalculate(prevPlan, graph, snapshot, config, oracle, opts)
        local startedBatch = false
        if oracle and oracle.BeginSolveBatch and oracle.EndSolveBatch and not oracle._batchGraphCache then
            oracle:BeginSolveBatch(snapshot)
            startedBatch = true
        end
        local ok, r1, r2 = pcall(rawTryPartial, self, prevPlan, graph, snapshot, config, oracle, opts)
        if startedBatch then
            oracle:EndSolveBatch()
        end
        if not ok then
            error(r1, 0)
        end
        return r1, r2
    end

    function RouteSolver:CreatePartialRecalcJob(prevPlan, graph, snapshot, config, oracle, opts)
        local budgetMs = (config and config.solverBudgetMs) or 2.5
        local activeBudgetMs = budgetMs
        local sliceStart = 0
        local job = {
            status = "running",
            progress = 0,
            stage = "partial",
            _oracleBatch = {},
        }
        local function curYieldFn()
            if _G.debugprofilestop and (_G.debugprofilestop() - sliceStart) >= activeBudgetMs then
                coroutine.yield()
                sliceStart = _G.debugprofilestop()
            end
        end
        local runOpts = {}
        for k, v in pairs(opts or {}) do
            runOpts[k] = v
        end
        runOpts.yieldFn = curYieldFn
        local co = coroutine.create(function()
            return rawTryPartial(self, prevPlan, graph, snapshot, config, oracle, runOpts)
        end)

        function job:Step(overrideBudgetMs)
            if self.status ~= "running" then
                return self.status, self.repaired, self.reason
            end
            activeBudgetMs = (type(overrideBudgetMs) == "number" and overrideBudgetMs > 0) and overrideBudgetMs or budgetMs
            sliceStart = (_G.debugprofilestop and _G.debugprofilestop()) or 0
            local startedBatch = false
            if oracle then
                oracle._activeYieldFn = curYieldFn
                if oracle.BeginSolveBatch and not oracle._batchGraphCache then
                    oracle:BeginSolveBatch(snapshot, self._oracleBatch)
                    startedBatch = true
                end
            end
            local ok, r1, r2 = coroutine.resume(co)
            if oracle then
                if startedBatch and oracle.EndSolveBatch then
                    oracle:EndSolveBatch()
                end
                if oracle._activeYieldFn == curYieldFn then
                    oracle._activeYieldFn = nil
                end
            end
            if not ok then
                if CR and CR.Debug then
                    CR:Debug("RouteSolver partial coroutine error:", tostring(r1))
                end
                self.status = "error"
                self.error = r1
                return "error", nil, r1
            end
            if coroutine.status(co) == "dead" then
                self.status = "ready"
                self.progress = 1
                self.stage = "done"
                self.repaired = r1
                self.reason = r2
                return "ready", r1, r2
            end
            return "running", nil, nil
        end

        function job:RunToCompletion()
            while self.status == "running" do
                self:Step()
            end
            return self.repaired, self.reason, self.error
        end

        return job
    end
end
