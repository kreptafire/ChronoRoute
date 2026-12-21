-- Unified formal optimization cost model for ChronoRoute:
-- travel time, XP/hr, optimal-level bell curve, XP-decay urgency, camp overlap,
-- solo elite difficulty, quest-cap shadow pricing, and Hearthstone opportunity cost.
local _, CR = ...
CR = CR or _G.ChronoRoute

local CostModel = {}
CR.Solver = CR.Solver or {}
CR.Solver.CostModel = CostModel

CostModel.GREY_BRIDGE_MIN_DOWNSTREAM_XP = 1500
CostModel.GREY_BRIDGE_MAX_DENOM_SEC = 180
CostModel.GREY_BRIDGE_MIN_XPS = 25

function CostModel:GetGreyDeltaThreshold(playerLevel)
    local lvl = tonumber(playerLevel) or 1
    if lvl <= 5 then
        return 5
    elseif lvl <= 39 then
        return math.floor(lvl / 10) + 5
    end
    return math.min(10, math.floor(lvl / 5) + 1)
end

CostModel.PROFILES = {
    leveling = {
        xpWeight = 1.0,
        chainFactor = 0.60,
        levelBellWeight = 1.0,
        decayUrgencyBonus = 1.28,
        overlapDiscount = 0.14,
        soloEliteWorkMult = 2.4,
        slotShadowMaxTurninMult = 1.6,
        slotShadowMaxPickupPenalty = 0.55,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
    gold = {
        xpWeight = 0.0,
        goldWeight = 1.0,
        chainFactor = 0.60,
        levelBellWeight = 0.0,
        decayUrgencyBonus = 1.0,
        overlapDiscount = 0.14,
        soloEliteWorkMult = 2.4,
        slotShadowMaxTurninMult = 1.6,
        slotShadowMaxPickupPenalty = 0.55,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
    dungeons = {
        xpWeight = 1.0,
        chainFactor = 0.60,
        levelBellWeight = 0.85,
        decayUrgencyBonus = 1.20,
        overlapDiscount = 0.14,
        soloEliteWorkMult = 1.35,
        slotShadowMaxTurninMult = 1.5,
        slotShadowMaxPickupPenalty = 0.45,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
    completionist = {
        xpWeight = 0.25,
        chainFactor = 0.30,
        levelBellWeight = 0.15,
        decayUrgencyBonus = 1.0,
        overlapDiscount = 0.12,
        soloEliteWorkMult = 1.4,
        slotShadowMaxTurninMult = 1.4,
        slotShadowMaxPickupPenalty = 0.40,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
    reputation = {
        xpWeight = 0.0,
        chainFactor = 0.60,
        levelBellWeight = 0.25,
        decayUrgencyBonus = 1.0,
        overlapDiscount = 0.12,
        soloEliteWorkMult = 1.8,
        slotShadowMaxTurninMult = 1.4,
        slotShadowMaxPickupPenalty = 0.40,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
    turnins = {
        xpWeight = 0.0,
        chainFactor = 0.0,
        levelBellWeight = 0.0,
        decayUrgencyBonus = 1.0,
        overlapDiscount = 0.0,
        soloEliteWorkMult = 1.0,
        slotShadowMaxTurninMult = 0.0,
        slotShadowMaxPickupPenalty = 0.0,
        hearthReserveMinGainSec = 120,
        hearthReserveRatio = 1.5,
        hearthReserveMaxElapsedSec = 900,
    },
}

local function IsEliteQuest(quest)
    if not quest then return false end
    local lc = CR.Graph and CR.Graph.LiveCollapse
    if lc and lc.IsEliteQuestRecord then
        return lc:IsEliteQuestRecord(quest.questID, quest, nil)
    end
    if quest.isElite == true then return true end
    if type(quest.suggestedGroup) == "number" and quest.suggestedGroup >= 2 then return true end
    local name = quest.name
    if type(name) == "string" then
        if name:find("%(Elite%)") or name:find("%[Elite%]") or name:find("%(Group%)") then
            return true
        end
    end
    return false
end

local function ResolveQuestLevel(quest, playerLevel)
    local qLevel = (quest and (quest.questLevel or quest.minLevel)) or playerLevel or 1
    if quest and quest.maxLevel and playerLevel then
        qLevel = math.max(qLevel, math.min(playerLevel, quest.maxLevel))
    end
    return qLevel
end

local function EstimateRawXP(quest, playerLevel)
    if not quest or quest.isRepeatable then return 0 end
    if (quest.rewardXP or 0) > 0 then
        return quest.rewardXP
    end
    local qLevel = ResolveQuestLevel(quest, playerLevel)
    local greyOff = CostModel:GetGreyDeltaThreshold(playerLevel or 1)
    if playerLevel and qLevel <= (playerLevel - greyOff) then
        return 0
    end
    return math.max(100, qLevel * 120)
end

function CostModel:GetProfile(preset)
    if type(preset) == "string" and self.PROFILES[preset] then
        return self.PROFILES[preset]
    end
    return self.PROFILES.leveling
end

function CostModel:ComputeEffectiveQuestXP(quest, playerLevel, snapshot, profile, isActiveOrTurnin)
    profile = profile or self.PROFILES.leveling
    local pLevel = playerLevel or (snapshot and snapshot.level) or 1
    local qLevel = ResolveQuestLevel(quest, pLevel)
    local delta = qLevel - pLevel
    local rawXP = EstimateRawXP(quest, pLevel)
    local greyThreshold = self:GetGreyDeltaThreshold(pLevel)
    local isGrey = (delta <= -greyThreshold)
    if rawXP <= 0 then
        return 0, {
            rawXP = 0,
            delta = delta,
            isGrey = isGrey,
            greyThreshold = greyThreshold,
            decayFactor = 0,
            levelEfficiency = 0,
            urgencyMult = 1.0,
        }
    end

    -- 1. Green/grey quest XP decay curve down to Classic 10% XP floor
    local decayFactor
    if delta >= -5 then
        decayFactor = 1.00
    elseif delta == -6 then
        decayFactor = 0.80
    elseif delta == -7 then
        decayFactor = 0.60
    elseif delta == -8 then
        decayFactor = 0.40
    elseif delta == -9 then
        decayFactor = 0.20
    else
        decayFactor = 0.10
    end

    -- 2. Optimal-level bell curve (sweet spot is qLevel - 2 .. qLevel + 1)
    local rawBell
    if isGrey then
        rawBell = 0.25
    elseif delta >= -2 and delta <= 1 then
        rawBell = 1.08
    elseif delta == -3 or delta == 2 then
        rawBell = 1.00
    elseif delta == -4 then
        rawBell = 0.94
    elseif delta == -5 then
        rawBell = 0.88
    elseif delta <= -6 then
        rawBell = 0.80
    elseif delta == 3 then
        rawBell = 0.78
    elseif delta == 4 then
        rawBell = 0.58
    else
        rawBell = 0.35
    end
    if snapshot and snapshot.inGroup == true and delta >= 3 then
        rawBell = rawBell + (1.0 - rawBell) * 0.5
    end
    local bellWeight = (profile and profile.levelBellWeight) or 1.0
    local levelEfficiency = 1.0 + (rawBell - 1.0) * bellWeight

    -- 3. XP-decay cliff urgency for active/ready quests on the brink of decaying
    local xpPct = (snapshot and snapshot.xpPct) or 0
    local urgencyMult = 1.0
    if isActiveOrTurnin then
        local bonus = (profile and profile.decayUrgencyBonus) or 1.28
        if delta == -5 then
            urgencyMult = bonus
        elseif delta == -4 and xpPct >= 0.75 then
            urgencyMult = 1.0 + (bonus - 1.0) * 0.65
        end
    end

    local effectiveXP = rawXP * decayFactor * levelEfficiency * urgencyMult
    return effectiveXP, {
        rawXP = rawXP,
        delta = delta,
        decayFactor = decayFactor,
        levelEfficiency = levelEfficiency,
        urgencyMult = urgencyMult,
        isGrey = isGrey,
        greyThreshold = greyThreshold,
    }
end

function CostModel:ComputeEffectiveDownstreamXP(quest, playerLevel, snapshot, profile, graph)
    if not quest or quest.isRepeatable or quest.isSeasonalEvent then
        return 0, 0
    end
    local qID = quest.questID
    local graphUnlocks = graph and graph.unlocks
    local provider = CR.Providers and CR.Providers.PrebuiltGraph
    local flavor = (snapshot and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    local preUnlocks, preQuests = nil, nil
    if provider and provider.GetUnlocksIndex and provider.IsAvailable and provider:IsAvailable(snapshot or { flavor = flavor }) then
        preUnlocks, preQuests = provider:GetUnlocksIndex(flavor)
    end

    local hasGraphChildren = qID and graphUnlocks and type(graphUnlocks[qID]) == "table" and #graphUnlocks[qID] > 0
    local hasPreChildren = qID and preUnlocks and type(preUnlocks[qID]) == "table" and #preUnlocks[qID] > 0

    if hasGraphChildren or hasPreChildren then
        local completed = (snapshot and snapshot.completedQuests) or {}
        local pFaction = snapshot and snapshot.faction
        local visited = { [qID] = true }
        local queue = { { id = qID, depth = 0 } }
        local head = 1
        local totalEff = 0
        local nonGreyEff = 0
        local maxNodes = 24
        local seenChildren = 0

        local function buildRec(cid)
            if graph and graph.quests and graph.quests[cid] then
                return graph.quests[cid]
            end
            local raw = preQuests and preQuests[cid]
            if type(raw) ~= "table" then return nil end
            return {
                questID = cid,
                minLevel = raw.ml or 1,
                questLevel = raw.ql or raw.ml or 1,
                rewardXP = raw.xp or 0,
                isRepeatable = raw.rp == true,
                isDungeon = raw.d == true,
                isSeasonalEvent = raw.ev == true,
                reqFaction = raw.fc,
            }
        end

        local function enqueueChildren(currID, nextDepth)
            if nextDepth > 6 or seenChildren >= maxNodes then return end
            local lists = {}
            if graphUnlocks and graphUnlocks[currID] then lists[#lists + 1] = graphUnlocks[currID] end
            if preUnlocks and preUnlocks[currID] then lists[#lists + 1] = preUnlocks[currID] end
            for _, list in ipairs(lists) do
                for _, cid in ipairs(list) do
                    if seenChildren >= maxNodes then break end
                    if type(cid) == "number" and not visited[cid] and not completed[cid] then
                        visited[cid] = true
                        local cRec = buildRec(cid)
                        if cRec and not cRec.isRepeatable and not cRec.isSeasonalEvent and not cRec.isDungeon
                            and (not cRec.reqFaction or not pFaction or cRec.reqFaction == pFaction)
                        then
                            seenChildren = seenChildren + 1
                            queue[#queue + 1] = { id = cid, depth = nextDepth, rec = cRec }
                        end
                    end
                end
            end
        end

        while head <= #queue do
            local item = queue[head]
            head = head + 1
            if item.rec then
                local childXP, childMeta = self:ComputeEffectiveQuestXP(item.rec, playerLevel, snapshot, profile, false)
                local hopMult = 0.85 ^ math.max(0, (item.depth or 1) - 1)
                local weighted = childXP * hopMult
                totalEff = totalEff + weighted
                if not (childMeta and childMeta.isGrey) and childXP > 0 then
                    nonGreyEff = nonGreyEff + weighted
                end
            end
            enqueueChildren(item.id, (item.depth or 0) + 1)
        end
        return totalEff, nonGreyEff
    end

    if type(quest.nonGreyDownstreamXP) == "number" then
        return quest.nonGreyDownstreamXP, quest.nonGreyDownstreamXP
    end
    local rawDown = quest.downstreamXP or 0
    if rawDown <= 0 then
        return 0, 0
    end
    local _, qMeta = self:ComputeEffectiveQuestXP(quest, playerLevel, snapshot, profile, false)
    if qMeta and qMeta.isGrey then
        return 0, 0
    end
    local scaled = rawDown * ((qMeta and qMeta.decayFactor) or 1.0)
    return scaled, scaled
end

local function ComputeClassicDecayFactor(delta)
    if delta >= -5 then
        return 1.00
    elseif delta == -6 then
        return 0.80
    elseif delta == -7 then
        return 0.60
    elseif delta == -8 then
        return 0.40
    elseif delta == -9 then
        return 0.20
    end
    return 0.10
end

function CostModel:ComputeEffectiveQuestCopper(quest, playerLevel, snapshot, profile, isActiveOrTurnin)
    if not quest then return 0 end
    if (quest.rewardCopper or 0) > 0 then
        return quest.rewardCopper
    end
    if quest.isRepeatable then
        return 0
    end
    local pLevel = playerLevel or (snapshot and snapshot.level) or 1
    local qLevel = ResolveQuestLevel(quest, pLevel)
    local delta = qLevel - pLevel
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (cap and type(cap.IsMaxLevel) == "function")
        and (cap:IsMaxLevel(snapshot) == true)
        or ((tonumber(pLevel) or 1) >= 60)
    local rawXP = EstimateRawXP(quest, pLevel)
    local decayedXP = (rawXP > 0) and (rawXP * ComputeClassicDecayFactor(delta)) or 0
    local ro = CR.Solver and CR.Solver.RouteOptions
    if ro and type(ro.EstimateQuestCopper) == "function" then
        return ro:EstimateQuestCopper(qLevel, isMax, decayedXP)
    end
    if isMax then
        return math.floor(decayedXP * 6 + 0.5)
    end
    return 0
end

function CostModel:ComputeEffectiveDownstreamCopper(quest, playerLevel, snapshot, profile, graph)
    if not quest or quest.isRepeatable or quest.isSeasonalEvent then
        return 0
    end
    local qID = quest.questID
    local graphUnlocks = graph and graph.unlocks
    local provider = CR.Providers and CR.Providers.PrebuiltGraph
    local flavor = (snapshot and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    local preUnlocks, preQuests = nil, nil
    if provider and provider.GetUnlocksIndex and provider.IsAvailable and provider:IsAvailable(snapshot or { flavor = flavor }) then
        preUnlocks, preQuests = provider:GetUnlocksIndex(flavor)
    end
    local hasGraphChildren = qID and graphUnlocks and type(graphUnlocks[qID]) == "table" and #graphUnlocks[qID] > 0
    local hasPreChildren = qID and preUnlocks and type(preUnlocks[qID]) == "table" and #preUnlocks[qID] > 0
    local pLevel = playerLevel or (snapshot and snapshot.level) or 1
    local greyThreshold = self:GetGreyDeltaThreshold(pLevel)

    if hasGraphChildren or hasPreChildren then
        local completed = (snapshot and snapshot.completedQuests) or {}
        local pFaction = snapshot and snapshot.faction
        local visited = { [qID] = true }
        local queue = { { id = qID, depth = 0 } }
        local head = 1
        local totalCopper = 0
        local maxNodes = 24
        local seenChildren = 0

        local function buildRec(cid)
            if graph and graph.quests and graph.quests[cid] then
                return graph.quests[cid]
            end
            local raw = preQuests and preQuests[cid]
            if type(raw) ~= "table" then return nil end
            return {
                questID = cid,
                minLevel = raw.ml or 1,
                questLevel = raw.ql or raw.ml or 1,
                rewardXP = raw.xp or 0,
                rewardCopper = raw.rc or 0,
                isRepeatable = raw.rp == true,
                isDungeon = raw.d == true,
                isSeasonalEvent = raw.ev == true,
                reqFaction = raw.fc,
            }
        end

        while head <= #queue do
            local item = queue[head]
            head = head + 1
            if item.rec then
                local childQL = ResolveQuestLevel(item.rec, pLevel)
                if (childQL - pLevel) > -greyThreshold then
                    local childCopper = self:ComputeEffectiveQuestCopper(item.rec, pLevel, snapshot, profile, false)
                    local hopMult = 0.85 ^ math.max(0, (item.depth or 1) - 1)
                    totalCopper = totalCopper + childCopper * hopMult
                end
            end
            local nextDepth = (item.depth or 0) + 1
            if nextDepth <= 6 and seenChildren < maxNodes then
                local lists = {}
                if graphUnlocks and graphUnlocks[item.id] then lists[#lists + 1] = graphUnlocks[item.id] end
                if preUnlocks and preUnlocks[item.id] then lists[#lists + 1] = preUnlocks[item.id] end
                for _, list in ipairs(lists) do
                    for _, cid in ipairs(list) do
                        if seenChildren >= maxNodes then break end
                        if type(cid) == "number" and not visited[cid] and not completed[cid] then
                            visited[cid] = true
                            local cRec = buildRec(cid)
                            if cRec and not cRec.isRepeatable and not cRec.isSeasonalEvent and not cRec.isDungeon
                                and (not cRec.reqFaction or not pFaction or cRec.reqFaction == pFaction)
                            then
                                seenChildren = seenChildren + 1
                                queue[#queue + 1] = { id = cid, depth = nextDepth, rec = cRec }
                            end
                        end
                    end
                end
            end
        end
        return math.floor(totalCopper + 0.5)
    end

    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (cap and type(cap.IsMaxLevel) == "function")
        and (cap:IsMaxLevel(snapshot) == true)
        or ((tonumber(pLevel) or 1) >= 60)
    local rawDown = quest.downstreamXP or 0
    if rawDown <= 0 then return 0 end
    local qLevel = ResolveQuestLevel(quest, pLevel)
    if (qLevel - pLevel) <= -greyThreshold then return 0 end
    return math.floor(rawDown * (isMax and 6 or 1) + 0.5)
end

function CostModel:IsWorthwhileGreyBridge(quest, playerLevel, snapshot, profile, graph, denomSec, nonGreyDownstreamXP, chainFactor, nonGreyDownstreamCopper)
    if not quest or quest.isRepeatable or quest.isSeasonalEvent or quest.isDungeon then
        return false
    end
    local _, qMeta = self:ComputeEffectiveQuestXP(quest, playerLevel, snapshot, profile, false)
    if not (qMeta and qMeta.isGrey) then
        return false
    end
    local dSec = tonumber(denomSec) or 60
    if dSec > (self.GREY_BRIDGE_MAX_DENOM_SEC or 180) then
        return false
    end
    local cf = chainFactor or (profile and profile.chainFactor) or 0.60
    local ngDown = nonGreyDownstreamXP
    if ngDown == nil then
        local _, computedNG = self:ComputeEffectiveDownstreamXP(quest, playerLevel, snapshot, profile, graph)
        ngDown = computedNG
    end
    if (ngDown or 0) >= (self.GREY_BRIDGE_MIN_DOWNSTREAM_XP or 1500) then
        local bridgeXps = (cf * ngDown) / math.max(15, dSec)
        if bridgeXps >= (self.GREY_BRIDGE_MIN_XPS or 25) then
            return true
        end
    end
    -- At max level / gold mode, preserve grey bridges that unlock lucrative non-grey chains
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (cap and type(cap.IsMaxLevel) == "function" and cap:IsMaxLevel(snapshot) == true) or ((tonumber(playerLevel) or 1) >= 60)
    local isGoldProfile = (profile == self.PROFILES.gold)
    if isMax or isGoldProfile then
        local ngCopper = nonGreyDownstreamCopper
        if ngCopper == nil then
            ngCopper = self:ComputeEffectiveDownstreamCopper(quest, playerLevel, snapshot, profile, graph)
        end
        if (ngCopper or 0) >= 9000 then
            local bridgeCps = (cf * ngCopper) / math.max(15, dSec)
            if bridgeCps >= 150 then
                return true
            end
        end
    end
    return false
end

function CostModel:ComputeNodeProgress(node, collapsed, snapshot)
    local baseWork = (node and node.estimatedWorkSeconds) or 45
    if not node or node.kind ~= "objective" then
        return 0, 0, (node and node.estimatedWorkSeconds) or 6, 0
    end
    local qID = node.questID
    local p = 0
    local remWork = baseWork
    local st = collapsed and collapsed.nodeStates and node.id and collapsed.nodeStates[node.id]
    local qAct = snapshot and snapshot.activeQuests and qID and snapshot.activeQuests[qID]

    local function objFrac(o)
        if type(o) ~= "table" then return 0 end
        if o.finished == true then return 1.0 end
        if type(o.numRequired) == "number" and o.numRequired > 0 and type(o.numFulfilled) == "number" then
            return math.min(1, math.max(0, o.numFulfilled / o.numRequired))
        end
        return 0
    end

    if st and type(st.progress) == "number" then
        p = math.min(1, math.max(0, st.progress))
        remWork = (type(st.remainingWorkSeconds) == "number") and st.remainingWorkSeconds
            or ((p >= 1) and 0 or math.max(4, baseWork * (1 - p)))
    elseif qAct and type(qAct) == "table" then
        if qAct.isComplete == true then
            p = 1.0
        elseif type(qAct.objectives) == "table" and #qAct.objectives > 0 then
            local objs = qAct.objectives
            if type(node.objectiveIndices) == "table" and #node.objectiveIndices > 0 then
                local sum, cnt = 0, 0
                for _, oi in ipairs(node.objectiveIndices) do
                    if objs[oi] then
                        sum = sum + objFrac(objs[oi])
                        cnt = cnt + 1
                    end
                end
                if cnt > 0 then
                    p = sum / cnt
                else
                    for _, ob in ipairs(objs) do sum = sum + objFrac(ob) end
                    p = sum / #objs
                end
            elseif node.objectiveIndex and objs[node.objectiveIndex] then
                p = objFrac(objs[node.objectiveIndex])
            else
                local sum = 0
                for _, ob in ipairs(objs) do sum = sum + objFrac(ob) end
                p = sum / #objs
            end
        end
        remWork = (p >= 1.0) and 0 or math.max(4, baseWork * (1 - p))
    end

    local qProg = p
    local cp = collapsed and collapsed.questProgress and qID and collapsed.questProgress[qID]
    if cp and type(cp.fraction) == "number" then
        qProg = cp.fraction
    elseif type(qAct) == "table" and type(qAct.objectives) == "table" and #qAct.objectives > 0 then
        if qAct.isComplete == true then
            qProg = 1.0
        else
            local sum = 0
            for _, ob in ipairs(qAct.objectives) do sum = sum + objFrac(ob) end
            qProg = sum / #qAct.objectives
        end
    end

    local savedWork = math.max(0, baseWork - remWork)
    return p, qProg, remWork, savedWork
end

function CostModel:EstimateClusterWorkSeconds(cluster, snapshot, profile)
    profile = profile or self.PROFILES.leveling
    local baseWork = math.max(5, (cluster and cluster.estimatedWorkSeconds) or 10)
    local hasObjWork = (cluster and cluster.kind == "area") == true
    local objQuestIDs = {}
    local seenNpcID = {}
    local sharedMobOverlap = false
    local maxRem = 0

    for _, node in ipairs((cluster and cluster.nodes) or {}) do
        if node.kind == "objective" then
            hasObjWork = true
            if cluster and cluster.progressApplied ~= true and snapshot and snapshot.activeQuests then
                local _, _, rem = self:ComputeNodeProgress(node, nil, snapshot)
                if rem > maxRem then
                    maxRem = rem
                end
            end
            if node.questID then
                objQuestIDs[node.questID] = true
                for _, loc in ipairs(node.locations or {}) do
                    local nid = loc.npcID
                    if nid then
                        local prevQ = seenNpcID[nid]
                        if prevQ and prevQ ~= node.questID then
                            sharedMobOverlap = true
                        else
                            seenNpcID[nid] = node.questID
                        end
                    end
                end
            end
        end
    end

    if not hasObjWork then
        return baseWork, {
            baseWork = baseWork,
            levelTimeMult = 1.0,
            eliteMult = 1.0,
            overlapMult = 1.0,
            distinctObjQuests = 0,
            sharedMobOverlap = false,
            hasElite = false,
        }
    end
    if cluster and cluster.progressApplied ~= true and maxRem > 0 then
        baseWork = math.max(4, math.min(baseWork, maxRem))
    end

    local pLevel = (snapshot and snapshot.level) or 1
    local inGroup = (snapshot and snapshot.inGroup == true) == true
    local sumDelta, countDelta, distinctObjQuests = 0, 0, 0
    local hasElite = false
    local allCount, allSum, allElite = 0, 0, false

    for qID, q in pairs((cluster and cluster.quests) or {}) do
        local qLvl = ResolveQuestLevel(q, pLevel)
        local delta = qLvl - pLevel
        local el = IsEliteQuest(q)
        allCount = allCount + 1
        allSum = allSum + delta
        if el then allElite = true end
        if objQuestIDs[qID] then
            distinctObjQuests = distinctObjQuests + 1
            sumDelta = sumDelta + delta
            countDelta = countDelta + 1
            if el then hasElite = true end
        end
    end
    if countDelta == 0 and allCount > 0 then
        distinctObjQuests = allCount
        sumDelta = allSum
        countDelta = allCount
        hasElite = allElite
    end

    local avgDelta = (countDelta > 0) and (sumDelta / countDelta) or 0
    local levelTimeMult
    if avgDelta <= -2 then
        levelTimeMult = 0.82
    elseif avgDelta <= 0.5 then
        levelTimeMult = 0.95
    elseif avgDelta <= 1.5 then
        levelTimeMult = 1.05
    elseif avgDelta <= 2.5 then
        levelTimeMult = 1.20
    elseif avgDelta <= 3.5 then
        levelTimeMult = 1.45
    elseif avgDelta <= 4.5 then
        levelTimeMult = 1.80
    else
        levelTimeMult = 2.35
    end
    if inGroup and levelTimeMult > 1.0 then
        levelTimeMult = 1.0 + (levelTimeMult - 1.0) * 0.5
    end

    local eliteMult = (hasElite and not inGroup) and ((profile and profile.soloEliteWorkMult) or 2.4) or 1.0

    local overlapMult = 1.0
    if distinctObjQuests >= 2 then
        local discount = math.min(0.32, ((profile and profile.overlapDiscount) or 0.14) * (distinctObjQuests - 1) + (sharedMobOverlap and 0.10 or 0))
        overlapMult = 1.0 - discount
    end

    local effWork = math.max(5, baseWork * levelTimeMult * eliteMult * overlapMult)
    return effWork, {
        baseWork = baseWork,
        levelTimeMult = levelTimeMult,
        eliteMult = eliteMult,
        overlapMult = overlapMult,
        distinctObjQuests = distinctObjQuests,
        sharedMobOverlap = sharedMobOverlap,
        hasElite = hasElite,
    }
end

function CostModel:ComputeSlotPressure(snapshot, freeSlotsOverride, profile)
    local freeSlots = freeSlotsOverride
    if freeSlots == nil then
        if snapshot and snapshot.freeLogSlots ~= nil then
            freeSlots = snapshot.freeLogSlots
        elseif snapshot and snapshot.questLogCap ~= nil then
            freeSlots = math.max(0, (snapshot.questLogCap or 40) - (snapshot.questLogCount or 0))
        else
            freeSlots = 20
        end
    end

    local p
    if freeSlots >= 6 then
        p = 0.00
    elseif freeSlots == 5 then
        p = 0.12
    elseif freeSlots == 4 then
        p = 0.25
    elseif freeSlots == 3 then
        p = 0.45
    elseif freeSlots == 2 then
        p = 0.72
    elseif freeSlots == 1 then
        p = 0.90
    else
        p = 1.00
    end

    local maxTurnMult = (profile and profile.slotShadowMaxTurninMult) or 1.6
    local maxPickPen = (profile and profile.slotShadowMaxPickupPenalty) or 0.55
    return {
        freeSlots = freeSlots,
        pressure = p,
        turninScoreMult = 1.0 + maxTurnMult * p,
        pickupScoreMult = 1.0 - maxPickPen * p,
        microTurninBonusSec = -math.floor(55 * p + 0.5),
        microPickupPenaltySec = math.floor(45 * p * p + 0.5),
    }
end

function CostModel:EvaluateMicroNode(node, travelSec, collapsed, snapshot, config, simFreeSlots, holdbackPenalty, contBonus, macroBonus)
    local mode = (config and config.mode) or "auto"
    local rawPreset = (config and config.autoPreset) or "leveling"
    local effectivePreset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (cap and type(cap.IsMaxLevel) == "function" and cap:IsMaxLevel(snapshot) == true) or false
    local profile = self:GetProfile(effectivePreset)
    local slot = self:ComputeSlotPressure(snapshot, simFreeSlots, profile)

    local kindWeight = 0
    if node.kind == "turnin" then
        kindWeight = -14 + slot.microTurninBonusSec
    elseif node.kind == "pickup" then
        local pickupBase = ((travelSec or 0) <= 12 or (contBonus or 0) < 0) and -4 or 0
        kindWeight = pickupBase + slot.microPickupPenaltySec
    end

    local decayBonus = 0
    local levelBias = 0
    local classBonus = 0
    local partialBonus = 0

    local graph = collapsed and collapsed.graph
    local qRec = node.questID and graph and graph.quests and graph.quests[node.questID]
    if qRec then
        local pLevel = (snapshot and snapshot.level) or 1
        local qLevel = ResolveQuestLevel(qRec, pLevel)
        local delta = qLevel - pLevel
        local isAct = snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID] ~= nil
        local xpPct = (snapshot and snapshot.xpPct) or 0
        local inGroup = (snapshot and snapshot.inGroup == true) == true

        if not isMax and effectivePreset ~= "gold"
            and (node.kind == "turnin" or (node.kind == "objective" and isAct))
            and (delta == -5 or (delta == -4 and xpPct >= 0.75))
        then
            decayBonus = -18
        end

        if node.kind == "objective" and isAct then
            local p, qProg = self:ComputeNodeProgress(node, collapsed, snapshot)
            local effProg = math.max(p or 0, (qProg or 0) * 0.85)
            if effProg > 0 then
                local baseWork = node.estimatedWorkSeconds or 45
                local savedWork = math.min(45, baseWork * effProg)
                local mult = 1.0
                if effProg >= 0.5 then
                    if slot and (slot.pressure or 0) > 0 then
                        mult = mult + 0.30
                    end
                    if (qRec.downstreamCount or 0) > 0 then
                        mult = mult + 0.20
                    end
                end
                partialBonus = -math.min(42, savedWork * mult)
            end
        end

        if mode == "auto" and (effectivePreset == "leveling" or effectivePreset == "gold") and (node.kind == "objective" or node.kind == "pickup") then
            if delta >= 4 then
                levelBias = levelBias + (inGroup and 17.5 or 35)
            end
            if IsEliteQuest(qRec) and not inGroup then
                levelBias = levelBias + 45
            end
        end

        local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
        if cqp and cqp:IsEnabled(config) then
            local cStatus = cqp:EvaluateTiming(qRec, pLevel, isAct, node.questID)
            if cStatus == "active_critical" then
                classBonus = -180
            elseif cStatus == "active_recommended" then
                classBonus = -25
            end
        end
        if classBonus == 0 and (qRec.reqSkill ~= nil or (qRec.minLevel or 1) <= 10) then
            local pp = CR.Solver and CR.Solver.ProfessionPlanner
            if pp and pp:IsEnabled(config) then
                local pStatus = pp:EvaluateTiming(qRec, snapshot, isAct, node.questID)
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

    return (travelSec or 0) + kindWeight + decayBonus + levelBias + classBonus + partialBonus
        + (holdbackPenalty or 0) + (contBonus or 0) + (macroBonus or 0)
end

function CostModel:SelectOptimalHearthStep(orderedNodes, startPos, snapshot, oracle, config)
    if not snapshot or not snapshot.hearthReady or not oracle or not startPos then
        return nil
    end
    if type(orderedNodes) ~= "table" or #orderedNodes < 2 then
        return nil
    end

    local profile = self:GetProfile(config and config.autoPreset)
    local maxElapsed = (profile and profile.hearthReserveMaxElapsedSec) or 900
    local minGain = (profile and profile.hearthReserveMinGainSec) or 120
    local minRatio = (profile and profile.hearthReserveRatio) or 1.5

    local snapWithHS, snapNoHS = {}, {}
    for k, v in pairs(snapshot) do
        snapWithHS[k] = v
        snapNoHS[k] = v
    end
    snapWithHS.hearthReady = true
    snapNoHS.hearthReady = false

    local limit = math.min(#orderedNodes, 12)
    local savings = {}
    local elapsedAt = {}
    local curPos = startPos
    local elapsedNoHS = 0

    local yieldFn = oracle._activeYieldFn
    for i = 1, limit do
        if yieldFn and coroutine.running() ~= nil then yieldFn() end
        local node = orderedNodes[i]
        local loc = node and node.locations and node.locations[1]
        if loc then
            local tNo = oracle:EstimateTravelSeconds(curPos, loc, snapNoHS) or 0
            local tYes, mYes = oracle:EstimateTravelSeconds(curPos, loc, snapWithHS)
            local save = (mYes == "hearth" and tYes) and math.max(0, tNo - tYes) or 0
            savings[i] = save
            elapsedAt[i] = elapsedNoHS
            elapsedNoHS = elapsedNoHS + tNo + (node.estimatedWorkSeconds or 6)
            curPos = loc
        else
            savings[i] = 0
            elapsedAt[i] = elapsedNoHS
        end
    end

    local s1 = savings[1] or 0
    local bestIdx, bestSave = nil, 0
    for i = 1, limit do
        if (elapsedAt[i] or math.huge) <= maxElapsed and (savings[i] or 0) > bestSave then
            bestSave = savings[i]
            bestIdx = i
        end
    end

    if bestIdx and bestIdx > 1 and s1 > 0
        and bestSave >= (s1 + minGain)
        and bestSave >= (s1 * minRatio)
    then
        return {
            conserveStep1 = true,
            targetStepIdx = bestIdx,
            targetNodeID = orderedNodes[bestIdx] and orderedNodes[bestIdx].id or nil,
            reservedSavingsSec = math.floor(bestSave + 0.5),
            deferredStep1SavingsSec = math.floor(s1 + 0.5),
        }
    elseif bestIdx == 1 and s1 > 0 then
        return {
            conserveStep1 = false,
            targetStepIdx = 1,
            targetNodeID = orderedNodes[1] and orderedNodes[1].id or nil,
            reservedSavingsSec = math.floor(s1 + 0.5),
        }
    end
    return nil
end

function CostModel:FormatPlanBreakdown(plan, snapshot, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes == 0 then
        return { "CostModel: No active plan steps." }
    end
    local rawPreset = plan.preset or (CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")) or "leveling"
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (cap and type(cap.IsMaxLevel) == "function" and cap:IsMaxLevel(snapshot) == true) or false
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local useGold = isMax or (preset == "gold")
    local profile = self:GetProfile(preset)
    local slot = self:ComputeSlotPressure(snapshot, nil, profile)
    local lines = {
        string.format("CostModel preset=%s | freeLogSlots=%s (pressure=%.2f, turninMult=%.2f, pickupMult=%.2f)",
            tostring(preset), tostring(slot.freeSlots), slot.pressure, slot.turninScoreMult, slot.pickupScoreMult),
    }
    if plan.hearthReservation then
        local hr = plan.hearthReservation
        if hr.conserveStep1 then
            lines[#lines + 1] = string.format("  Hearthstone RESERVED for Step #%d (%s, saves ~%ds vs Step 1's ~%ds)",
                hr.targetStepIdx, tostring(hr.targetNodeID), hr.reservedSavingsSec or 0, hr.deferredStep1SavingsSec or 0)
        else
            lines[#lines + 1] = string.format("  Hearthstone READY on Step #1 (saves ~%ds)", hr.reservedSavingsSec or 0)
        end
    end

    local pLevel = (snapshot and snapshot.level) or 1
    local pos = snapshot and snapshot.position
    local graph = plan.graph
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    local limit = math.min(#plan.orderedNodes, 5)
    for i = 1, limit do
        local n = plan.orderedNodes[i]
        local loc = n and n.locations and n.locations[1]
        local tSec, tMode = 0, "none"
        if oracle and pos and loc then
            tSec, tMode = oracle:EstimateTravelSeconds(pos, loc, snapshot)
        end
        local rec = n and n.questID and graph and graph.quests and graph.quests[n.questID]
        local effValStr, deltaStr, classStr = useGold and "effGold=0.00g" or "effXP=0", "-", ""
        if rec then
            local isAct = (n.kind == "turnin") or (snapshot and snapshot.activeQuests and snapshot.activeQuests[n.questID] ~= nil)
            if useGold then
                local effCopper = self:ComputeEffectiveQuestCopper(rec, pLevel, snapshot, profile, isAct)
                effValStr = string.format("effGold=%.2fg", (effCopper or 0) / 10000)
                local ql = ResolveQuestLevel(rec, pLevel)
                deltaStr = string.format("%+d", ql - pLevel)
            else
                local xpVal, xpMeta = self:ComputeEffectiveQuestXP(rec, pLevel, snapshot, profile, isAct)
                effValStr = string.format("effXP=%d", math.floor(xpVal + 0.5))
                deltaStr = string.format("%+d", xpMeta.delta or 0)
            end
            local cMeta = cqp and cqp:ClassifyQuest(rec, n.questID)
            if cMeta then classStr = " [" .. tostring(cMeta.tier) .. "]" end
        end
        lines[#lines + 1] = string.format("  %d. %s | travel=%.0fs (%s) | %s (dLvl=%s)%s",
            i, tostring(n and n.id), tSec or 0, tostring(tMode), effValStr, deltaStr, classStr)
        if loc then pos = loc end
    end
    return lines
end

function CostModel:PrintPlanBreakdown(plan, snapshot, oracle)
    for _, line in ipairs(self:FormatPlanBreakdown(plan, snapshot, oracle)) do
        CR:Print(line)
    end
end
