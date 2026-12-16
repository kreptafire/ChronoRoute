-- Target Mode backward DAG slicer (Focused) and low-detour objective weaver (Recommended).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TargetSlicer = {}
CR.Solver.TargetSlicer = TargetSlicer

local function IsCompleted(qID, snapshot)
    if snapshot and snapshot.completedQuests and snapshot.completedQuests[qID] ~= nil then
        return snapshot.completedQuests[qID] == true
    end
    if CR.Compat.QuestAPI and CR.Compat.QuestAPI.IsQuestCompleted then
        return CR.Compat.QuestAPI:IsQuestCompleted(qID)
    end
    return false
end

function TargetSlicer:ComputePrerequisiteClosure(graph, collapsed, targetQuestIDs, snapshot)
    local closure = {}
    local queue = {}
    local visited = {}

    local function enqueueQuest(qID)
        if type(qID) == "number" and qID > 0 and not visited[qID] and not IsCompleted(qID, snapshot) then
            visited[qID] = true
            closure[qID] = true
            queue[#queue + 1] = qID
        end
    end

    for _, qID in ipairs(targetQuestIDs or {}) do
        enqueueQuest(qID)
    end

    local head = 1
    while head <= #queue do
        local qID = queue[head]
        head = head + 1
        local rec = graph.quests[qID]
        if rec then
            for _, preID in ipairs(rec.prereqAll or {}) do
                enqueueQuest(preID)
            end
            if rec.parentQuestID then
                enqueueQuest(rec.parentQuestID)
            end
            local anyList = rec.prereqAny or {}
            if #anyList > 0 then
                local alreadyDoneOrActive = false
                for _, preID in ipairs(anyList) do
                    if IsCompleted(preID, snapshot) or (snapshot.activeQuests and snapshot.activeQuests[preID]) then
                        enqueueQuest(preID)
                        alreadyDoneOrActive = true
                        break
                    end
                end
                if not alreadyDoneOrActive then
                    enqueueQuest(anyList[1])
                end
            end
            -- Smart reputation gate resolution (e.g. pull Timbermaw Hold rep quest before Winterspring turn-in)
            for _, gate in ipairs({ rec.minRep, rec.finisherMinRep }) do
                if gate and gate.factionID then
                    local standing = (snapshot.reputations and snapshot.reputations[gate.factionID]) or 0
                    if standing < (gate.standing or 0) then
                        local unlockers = (collapsed.unlockByFaction and collapsed.unlockByFaction[gate.factionID]) or {}
                        for _, uqID in ipairs(unlockers) do
                            enqueueQuest(uqID)
                        end
                    end
                end
            end
        end
    end

    return closure
end

local function ClusterIntersectsSet(cluster, questSet)
    for qID in pairs(cluster.quests or {}) do
        if questSet[qID] then return true end
    end
    return false
end

function TargetSlicer:SelectClusters(clusters, closureSet, subMode, fromPos, snapshot, config, oracle)
    local backbone = {}
    local candidates = {}

    for _, cluster in ipairs(clusters) do
        if ClusterIntersectsSet(cluster, closureSet) then
            cluster.isTargetBackbone = true
            backbone[#backbone + 1] = cluster
        else
            cluster.isTargetBackbone = false
            candidates[#candidates + 1] = cluster
        end
    end

    if subMode == "focused" or #backbone == 0 then
        return backbone
    end

    -- Recommended mode: keep backbone ordered greedily, then weave in low-detour clusters along the path
    local ordered = {}
    local remaining = {}
    for _, b in ipairs(backbone) do remaining[#remaining + 1] = b end
    local cur = fromPos
    while #remaining > 0 do
        local bestIdx, bestT = 1, math.huge
        for i, b in ipairs(remaining) do
            local t = oracle:EstimateTravelSeconds(cur, b, snapshot)
            if t < bestT or (math.abs(t - bestT) < 1e-6 and tostring(b.id) < tostring(remaining[bestIdx].id)) then
                bestIdx, bestT = i, t
            end
        end
        local chosen = table.remove(remaining, bestIdx)
        ordered[#ordered + 1] = chosen
        cur = chosen
    end

    local detourRatio = (config and config.detourRatio) or 0.25
    local maxDetourSeconds = (config and config.maxDetourSeconds) or 180

    local finalList = {}
    local usedOptional = {}
    local prevPos = fromPos

    for _, anchor in ipairs(ordered) do
        local rawDirect = oracle:EstimateTravelSeconds(prevPos, anchor, snapshot)
        local directSec = math.max(30, rawDirect or 30)
        for _, opt in ipairs(candidates) do
            if not usedOptional[opt.id] and opt.kind ~= "dungeon" then
                -- Only weave quests in active quest log or co-located pickups/turn-ins near the leg
                local legA = oracle:EstimateTravelSeconds(prevPos, opt, snapshot)
                local legB = oracle:EstimateTravelSeconds(opt, anchor, snapshot)
                local extraTravel = (legA + legB) - directSec
                local marginalSec = extraTravel + (opt.estimatedWorkSeconds or 10)
                if legA <= maxDetourSeconds and (extraTravel / directSec) <= detourRatio and marginalSec <= maxDetourSeconds then
                    usedOptional[opt.id] = true
                    finalList[#finalList + 1] = opt
                end
            end
        end
        finalList[#finalList + 1] = anchor
        prevPos = anchor
    end

    return finalList
end
