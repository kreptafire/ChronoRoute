-- Prunes and collapses the full Quest DAG against live character state.
local _, CR = ...
CR = CR or _G.ChronoRoute

local LiveCollapse = {}
CR.Graph.LiveCollapse = LiveCollapse

local PVP_OR_TRANSIT_INSTANCES = {
    [2257] = true, -- Deeprun Tram
    [2597] = true, -- Alterac Valley
    [3277] = true, -- Warsong Gulch
    [3358] = true, -- Arathi Basin
}

local function IsCompleted(qID, snapshot)
    if snapshot and snapshot.completedQuests and snapshot.completedQuests[qID] ~= nil then
        return snapshot.completedQuests[qID] == true
    end
    if CR.Compat.QuestAPI and CR.Compat.QuestAPI.IsQuestCompleted then
        return CR.Compat.QuestAPI:IsQuestCompleted(qID)
    end
    return false
end

LiveCollapse.DIRECT_TURNIN_COUNTS = {
    [21377] = 5,  -- Deadwood Headdress Feather (Feathers for Grazle / Nafien)
    [21383] = 5,  -- Winterfall Spirit Beads (Beads for Salfa)
    [20404] = 10, -- Encrypted Twilight Text
    [12840] = 20, -- Minion's Scourgestone
    [12841] = 10, -- Invader's Scourgestone
    [22525] = 30, -- Crypt Fiend Parts
    [22526] = 30, -- Bone Fragments
    [22527] = 30, -- Core of Elements
    [22528] = 30, -- Dark Iron Scraps
    [22529] = 30, -- Savage Frond
}

function LiveCollapse:GetBagItemCount(itemID, snapshot)
    if type(itemID) ~= "number" or itemID <= 0 then return 0 end
    if snapshot and snapshot.bagItems and snapshot.bagItems[itemID] ~= nil then
        local v = snapshot.bagItems[itemID]
        if type(v) == "number" then return v end
        return v == true and 1 or 0
    end
    local getCount = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
    if type(getCount) == "function" then
        local ok, cnt = pcall(getCount, itemID)
        if ok and type(cnt) == "number" then return cnt end
    end
    return 0
end

function LiveCollapse:GetRequiredItemCount(objOrNode)
    if type(objOrNode) == "table" then
        if type(objOrNode.itemCount) == "number" and objOrNode.itemCount > 0 then
            return objOrNode.itemCount
        end
        if type(objOrNode.itemID) == "number" then
            return self.DIRECT_TURNIN_COUNTS[objOrNode.itemID] or 5
        end
    elseif type(objOrNode) == "number" then
        return self.DIRECT_TURNIN_COUNTS[objOrNode] or 5
    end
    return 1
end

local function HasItemInBags(itemID, snapshot)
    return LiveCollapse:GetBagItemCount(itemID, snapshot) > 0
end

local function CheckQuestEligibility(rec, snapshot)
    if IsCompleted(rec.questID, snapshot) then
        return false, "completed"
    end
    if rec.reqFaction and snapshot.faction and rec.reqFaction ~= snapshot.faction then
        return false, "faction"
    end
    local qdb = CR.Providers.QuestieDB
    if rec.reqRaceMask and qdb then
        local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
        if playerRace and not qdb.MasksOverlap(rec.reqRaceMask, playerRace) then
            return false, "race"
        end
    end
    if rec.reqClassMask and qdb then
        local playerClass = qdb:GetClassMask(snapshot.classFile)
        if playerClass and not qdb.MasksOverlap(rec.reqClassMask, playerClass) then
            return false, "class"
        end
    end
    local pLevel = snapshot.level or 1
    if rec.minLevel and pLevel < rec.minLevel then
        return false, "min_level"
    end
    if rec.maxLevel and pLevel > rec.maxLevel then
        return false, "max_level"
    end
    if rec.reqSkill and rec.reqSkill.skillID then
        local have = (snapshot.skills and snapshot.skills[rec.reqSkill.skillID]) or 0
        if have < (rec.reqSkill.rank or 1) then
            return false, "skill"
        end
    end
    local reps = snapshot.reputations or {}
    if rec.maxRep and rec.maxRep.factionID then
        if (reps[rec.maxRep.factionID] or 0) >= (rec.maxRep.standing or 0) then
            return false, "max_rep"
        end
    end
    local activeQuests = snapshot.activeQuests or {}
    for _, exID in ipairs(rec.exclusiveWith or {}) do
        if activeQuests[exID] or IsCompleted(exID, snapshot) then
            return false, "exclusive"
        end
    end
    for _, blkID in ipairs(rec.blockedAfter or {}) do
        if activeQuests[blkID] or IsCompleted(blkID, snapshot) then
            return false, "superseded"
        end
    end
    return true, nil
end

local function IsRepMet(repReq, snapshot)
    if not repReq or not repReq.factionID then return true end
    local current = (snapshot.reputations and snapshot.reputations[repReq.factionID]) or 0
    return current >= (repReq.standing or 0)
end

local function ArePrereqsMet(rec, snapshot)
    local activeQuests = snapshot.activeQuests or {}
    for _, preID in ipairs(rec.prereqAll or {}) do
        if not IsCompleted(preID, snapshot) then
            return false, "prereq_all:" .. preID
        end
    end
    local anyList = rec.prereqAny or {}
    if #anyList > 0 then
        local anyMet = false
        for _, preID in ipairs(anyList) do
            if IsCompleted(preID, snapshot) then
                anyMet = true
                break
            end
        end
        if not anyMet then
            return false, "prereq_any"
        end
    end
    if rec.parentQuestID and not activeQuests[rec.parentQuestID] then
        return false, "parent_quest"
    end
    if not IsRepMet(rec.minRep, snapshot) then
        return false, "min_rep:" .. rec.minRep.factionID
    end
    return true, nil
end

function LiveCollapse:Collapse(graph, snapshot, options)
    snapshot = snapshot or {}
    options = options or {}

    local activeQuests = snapshot.activeQuests or {}
    local skippedQuests = options.skippedQuests
    local skippedNodes = options.skippedNodes

    local eligibleQuests = {}
    local prunedReasons = {}
    local unlockByFaction = {}
    local questRepGate = {}
    local gatedFactions = {}

    for qID, rec in pairs(graph.quests) do
        if skippedQuests and skippedQuests[qID] and not activeQuests[qID] then
            prunedReasons[qID] = "user_skipped"
        else
            local ok, reason = CheckQuestEligibility(rec, snapshot)
            if ok then
                eligibleQuests[qID] = rec
                for _, repEntry in ipairs(rec.rewardRep or {}) do
                    if type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 then
                        local bucket = unlockByFaction[repEntry.factionID]
                        if not bucket then
                            bucket = {}
                            unlockByFaction[repEntry.factionID] = bucket
                        end
                        bucket[#bucket + 1] = qID
                    end
                end
                local trackGate = not rec.isRepeatable and not (rec.dungeonID and PVP_OR_TRANSIT_INSTANCES[rec.dungeonID])
                if not IsRepMet(rec.minRep, snapshot) then
                    questRepGate[qID] = rec.minRep
                    if trackGate then gatedFactions[rec.minRep.factionID] = true end
                elseif not IsRepMet(rec.finisherMinRep, snapshot) then
                    questRepGate[qID] = rec.finisherMinRep
                    if trackGate then gatedFactions[rec.finisherMinRep.factionID] = true end
                end
            else
                prunedReasons[qID] = reason
            end
        end
    end

    local function UnlocksGatedFaction(rec)
        if not rec or type(rec.rewardRep) ~= "table" then return false end
        for _, repEntry in ipairs(rec.rewardRep) do
            if type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 and gatedFactions[repEntry.factionID] then
                return true
            end
        end
        return false
    end

    local freeSlots = snapshot.freeLogSlots
    if freeSlots == nil then
        local cap = snapshot.questLogCap or 25
        local count = snapshot.questLogCount or 0
        freeSlots = math.max(0, cap - count)
    end
    local logPressure = freeSlots <= 2

    local nodeStates = {}
    local readyNodes = {}
    local lockedNodes = {}

    for _, node in ipairs(graph.nodeList) do
        local qID = node.questID
        local rec = qID and eligibleQuests[qID]
        if rec and skippedNodes and skippedNodes[node.id] then
            nodeStates[node.id] = {
                node = node,
                quest = rec,
                status = "skipped",
                reason = "user_skipped",
                suppressed = false,
            }
        elseif rec then
            local activeInfo = activeQuests[qID]
            local state = {
                node = node,
                quest = rec,
                status = "locked",
                reason = nil,
                suppressed = false,
            }
            if activeInfo then
                if node.kind == "pickup" then
                    state.status = "done"
                elseif node.kind == "objective" then
                    local objs = activeInfo.objectives or {}
                    local objInfo = objs[node.objectiveIndex]
                    if activeInfo.isComplete or (objInfo and objInfo.finished) then
                        state.status = "done"
                    else
                        state.status = "ready"
                        if #(node.locations or {}) == 0 and not (options.targetSet and options.targetSet[qID]) then
                            state.unlocatable = true
                        end
                        readyNodes[#readyNodes + 1] = node
                    end
                elseif node.kind == "turnin" then
                    local allDone = activeInfo.isComplete == true
                    if not allDone and activeInfo.objectives and #activeInfo.objectives > 0 then
                        allDone = true
                        for _, o in ipairs(activeInfo.objectives) do
                            if not o.finished then
                                allDone = false
                                break
                            end
                        end
                    elseif not activeInfo.objectives or #activeInfo.objectives == 0 then
                        allDone = #(rec.objectives or {}) == 0
                    end

                    if not IsRepMet(rec.finisherMinRep, snapshot) then
                        state.status = "locked"
                        state.reason = "finisher_rep:" .. rec.finisherMinRep.factionID
                        lockedNodes[#lockedNodes + 1] = node
                    elseif allDone then
                        state.status = "ready"
                        readyNodes[#readyNodes + 1] = node
                    else
                        state.status = "pending"
                        state.reason = "objectives_incomplete"
                    end
                end
            else
                local isExplicitTarget = options.targetSet and options.targetSet[qID]
                if rec.isDirectTurnin then
                    local function checkGate()
                        if rec.isSeasonalEvent and not options.allowSeasonalEvents and not isExplicitTarget then
                            return false, "seasonal_event"
                        elseif rec.isRepeatable and not options.allowRepeatable and not isExplicitTarget and not UnlocksGatedFaction(rec) then
                            return false, "repeatable_skipped"
                        end
                        return ArePrereqsMet(rec, snapshot)
                    end
                    if node.kind == "pickup" then
                        state.status = "done"
                        state.reason = "direct_turnin_skipped"
                    elseif node.kind == "objective" then
                        local ok, gateReason = checkGate()
                        if not ok then
                            state.status = "locked"
                            state.reason = gateReason
                            lockedNodes[#lockedNodes + 1] = node
                        else
                            local need = self:GetRequiredItemCount(node)
                            local have = self:GetBagItemCount(node.itemID, snapshot)
                            if node.itemID and have >= need then
                                state.status = "done"
                                state.reason = "bag_items_ready"
                            else
                                state.status = "ready"
                                if rec.isRepeatable then state.isRepeatable = true end
                                if #(node.locations or {}) == 0 and not isExplicitTarget then
                                    state.unlocatable = true
                                end
                                readyNodes[#readyNodes + 1] = node
                            end
                        end
                    elseif node.kind == "turnin" then
                        local ok, gateReason = checkGate()
                        if not ok then
                            state.status = "locked"
                            state.reason = gateReason
                            lockedNodes[#lockedNodes + 1] = node
                        elseif not IsRepMet(rec.finisherMinRep, snapshot) then
                            state.status = "locked"
                            state.reason = "finisher_rep:" .. rec.finisherMinRep.factionID
                            lockedNodes[#lockedNodes + 1] = node
                        else
                            local allBagsReady = #(rec.objectives or {}) > 0
                            for _, o in ipairs(rec.objectives or {}) do
                                if not o.itemID or self:GetBagItemCount(o.itemID, snapshot) < self:GetRequiredItemCount(o) then
                                    allBagsReady = false
                                    break
                                end
                            end
                            if allBagsReady then
                                state.status = "ready"
                                if rec.isRepeatable then state.isRepeatable = true end
                                readyNodes[#readyNodes + 1] = node
                            else
                                state.status = "pending"
                                state.reason = "objectives_incomplete"
                                if rec.isRepeatable then state.isRepeatable = true end
                            end
                        end
                    end
                elseif node.kind == "pickup" then
                    if rec.starterItemID and not HasItemInBags(rec.starterItemID, snapshot) then
                        state.status = "locked"
                        state.reason = "missing_starter_item:" .. rec.starterItemID
                        lockedNodes[#lockedNodes + 1] = node
                    elseif #(node.locations or {}) == 0 and not rec.starterItemID and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "no_starter_location"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isSeasonalEvent and not options.allowSeasonalEvents and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "seasonal_event"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isRepeatable and not options.allowRepeatable and not isExplicitTarget and not UnlocksGatedFaction(rec) then
                        state.status = "locked"
                        state.reason = "repeatable_skipped"
                        lockedNodes[#lockedNodes + 1] = node
                    else
                        local prereqOk, prereqReason = ArePrereqsMet(rec, snapshot)
                        if prereqOk then
                            state.status = "ready"
                            if rec.isRepeatable then
                                state.isRepeatable = true
                            end
                            if logPressure and not isExplicitTarget then
                                state.suppressed = true
                                state.reason = "log_pressure"
                            end
                            readyNodes[#readyNodes + 1] = node
                        else
                            state.status = "locked"
                            state.reason = prereqReason
                            lockedNodes[#lockedNodes + 1] = node
                        end
                    end
                else
                    state.status = "pending"
                    state.reason = "not_picked_up"
                end
            end
            nodeStates[node.id] = state
        end
    end

    return {
        graph = graph,
        snapshot = snapshot,
        eligibleQuests = eligibleQuests,
        prunedReasons = prunedReasons,
        nodeStates = nodeStates,
        readyNodes = readyNodes,
        lockedNodes = lockedNodes,
        unlockByFaction = unlockByFaction,
        questRepGate = questRepGate,
        freeLogSlots = freeSlots,
        logPressure = logPressure,
    }
end
