-- Target Mode backward DAG slicer (Focused) and low-detour objective weaver (Recommended).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TargetSlicer = {}
CR.Solver.TargetSlicer = TargetSlicer

local IsCompleted = CR.IsQuestCompleted

function TargetSlicer:ComputePrerequisiteClosure(graph, collapsed, targetQuestIDs, snapshot, options)
    options = options or {}
    local includeRepUnlockers = options.includeRepUnlockers ~= false
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local closure = {}
    local queue = {}
    local visited = {}

    local function isGateMet(gate)
        if not gate or not gate.factionID then return true end
        if lc and lc.IsRepMet then
            return lc:IsRepMet(gate, snapshot)
        end
        local standing = (snapshot.reputations and snapshot.reputations[gate.factionID]) or 0
        return standing >= (gate.standing or 0)
    end

    local function isRoutableUnlocker(uqID)
        local uRec = graph and graph.quests and graph.quests[uqID]
        if not uRec or uRec.isDungeon or uRec.hasInteriorFinisher or uRec.hasMissingFinisher then
            return false
        end
        if not isGateMet(uRec.minRep) or not isGateMet(uRec.finisherMinRep) then
            return false
        end
        local active = snapshot and snapshot.activeQuests and snapshot.activeQuests[uqID]
        if active then
            if active.isComplete == true then
                return #(uRec.finishers or {}) > 0
            end
            for idx, ob in ipairs(uRec.objectives or {}) do
                local objIdx = ob.index or idx
                local fin = active.objectives and active.objectives[objIdx] and active.objectives[objIdx].finished == true
                if not fin and #(ob.locations or {}) > 0 then
                    return true
                end
            end
            return false
        end
        if #(uRec.starters or {}) > 0 then return true end
        if uRec.starterItemID and lc and lc.GetBagItemCount and lc:GetBagItemCount(uRec.starterItemID, snapshot) >= 1 then
            return true
        end
        if uRec.isDirectTurnin and #(uRec.finishers or {}) > 0 then return true end
        return false
    end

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
                    local chosen = anyList[1]
                    for _, preID in ipairs(anyList) do
                        local pRec = graph.quests[preID]
                        if pRec and not pRec.isDungeon and not pRec.hasInteriorFinisher and not pRec.hasMissingFinisher then
                            local allObjsRoutable = true
                            for _, ob in ipairs(pRec.objectives or {}) do
                                if #(ob.locations or {}) == 0 then
                                    allObjsRoutable = false
                                    break
                                end
                            end
                            if allObjsRoutable and (#(pRec.starters or {}) > 0 or pRec.isDirectTurnin) then
                                chosen = preID
                                break
                            end
                        end
                    end
                    enqueueQuest(chosen)
                end
            end
            -- Smart reputation gate resolution (e.g. pull Timbermaw Hold rep quest before Winterspring turn-in)
            if includeRepUnlockers then
                for _, gate in ipairs({ rec.minRep, rec.finisherMinRep }) do
                    if gate and gate.factionID and not isGateMet(gate) then
                        local unlockers = (collapsed.unlockByFaction and collapsed.unlockByFaction[gate.factionID]) or {}
                        for _, uqID in ipairs(unlockers) do
                            if isRoutableUnlocker(uqID) then
                                enqueueQuest(uqID)
                            end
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
