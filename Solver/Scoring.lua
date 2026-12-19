-- Mode objective scoring functions (Leveling, Dungeons, Completionist, Reputation, Target).
local _, CR = ...
CR = CR or _G.ChronoRoute

local Scoring = {}
CR.Solver.Scoring = Scoring

Scoring.GREY_OFFSET = 7

local _macroCtx = {}
local _seenZoneQuests = {}

local function ClampVal(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function Scoring:EstimateQuestXP(quest, playerLevel)
    if not quest or quest.isRepeatable then return 0 end
    if (quest.rewardXP or 0) > 0 then
        return quest.rewardXP
    end
    local qLevel = quest.questLevel or quest.minLevel or playerLevel or 1
    if quest.maxLevel and playerLevel then
        qLevel = math.max(qLevel, math.min(playerLevel, quest.maxLevel))
    end
    if playerLevel and qLevel <= (playerLevel - self.GREY_OFFSET) then
        return 0
    end
    return math.max(100, qLevel * 120)
end

local EXCLUDED_DUNGEONS = {
    [2257] = true, -- Deeprun Tram
    [2597] = true, -- Alterac Valley
    [3277] = true, -- Warsong Gulch
    [3358] = true, -- Arathi Basin
}

function Scoring:IsLevelRelevantDungeon(quest, playerLevel)
    if not quest or not quest.isDungeon then return false end
    if quest.dungeonID and EXCLUDED_DUNGEONS[quest.dungeonID] then return false end
    local minL = quest.dungeonMinLevel or quest.minLevel or 1
    local maxL = quest.dungeonMaxLevel or (minL + 8)
    return playerLevel >= (minL - 2) and playerLevel <= (maxL + 3)
end

local function CompareClusterRate(a, b)
    if math.abs(a.corridorRate - b.corridorRate) > 1e-6 then
        return a.corridorRate > b.corridorRate
    end
    local ai, bi = a.cluster.id, b.cluster.id
    if type(ai) == type(bi) and (type(ai) == "string" or type(ai) == "number") then
        return ai < bi
    end
    return tostring(ai) < tostring(bi)
end

local function CompareClusterScore(a, b)
    if math.abs(a.score - b.score) > 1e-6 then return a.score > b.score end
    if math.abs(a.travelSec - b.travelSec) > 1e-6 then return a.travelSec < b.travelSec end
    local ai, bi = a.cluster.id, b.cluster.id
    if type(ai) == type(bi) and (type(ai) == "string" or type(ai) == "number") then
        return ai < bi
    end
    return tostring(ai) < tostring(bi)
end

local function ShouldExcludeDeferredOrGrey(cm, cqpEnabled, questCount, hasNonDeferredQuest, hasActiveWork, turninCount, hasGreyOnly, allowGreyExtra, unlocksGate, hasCriticalClass, nonGreyDownstreamSum, totalXP, denom)
    if cqpEnabled and questCount > 0 and not hasNonDeferredQuest and not hasActiveWork and turninCount == 0 then
        return true
    end
    if hasGreyOnly and turninCount == 0 and allowGreyExtra and not unlocksGate and not hasCriticalClass then
        local isBridge = cm
            and nonGreyDownstreamSum >= (cm.GREY_BRIDGE_MIN_DOWNSTREAM_XP or 1500)
            and denom <= (cm.GREY_BRIDGE_MAX_DENOM_SEC or 180)
            and ((totalXP / denom) >= (cm.GREY_BRIDGE_MIN_XPS or 25))
        if not isBridge then
            return true
        end
    end
    return false
end

function Scoring:ScoreCluster(cluster, fromPos, snapshot, config, oracle, collapsed, lockedRepReasonSet)
    local mode = (config and config.mode) or "auto"
    local rawPreset = (config and config.autoPreset) or "leveling"
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local isMaxLevel = (cap and type(cap.IsMaxLevel) == "function" and cap:IsMaxLevel(snapshot) == true) or false
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local playerLevel = (snapshot and snapshot.level) or 1

    local travelSec, travelMode = oracle:EstimateTravelSeconds(fromPos, cluster, snapshot)
    travelMode = travelMode or "walk"
    local cm = CR.Solver and CR.Solver.CostModel
    local profile = cm and cm:GetProfile(preset) or nil
    local effWorkSec = (cm and cm:EstimateClusterWorkSeconds(cluster, snapshot, profile))
        or (cluster.estimatedWorkSeconds or 10)
    local denom = math.max(5, travelSec + effWorkSec)

    local totalXP = 0
    local totalCopper = 0
    local downCopperSum = 0
    local totalRep = 0
    local questCount = 0
    local turninCount = 0
    local turninQuests = {}
    local dungeonNonTurninCount = 0
    local allUnlocatable = #(cluster.nodes or {}) > 0
    local hasDirectBagProgress = false
    for _, node in ipairs(cluster.nodes or {}) do
        local q = node.questID and cluster.quests and cluster.quests[node.questID]
        local isInteriorDungeonTurnin = (node.kind == "turnin") and (node.isInteriorFinisher == true or (q and q.hasInteriorFinisher == true))
        local isUnlocatableTurnin = (node.kind == "turnin") and (node.isMissingFinisher == true or (q and q.hasMissingFinisher == true)) and #(node.locations or {}) == 0
        if node.kind == "turnin" and not isInteriorDungeonTurnin and not isUnlocatableTurnin then
            turninCount = turninCount + 1
            if node.questID then turninQuests[node.questID] = true end
        end
        if q and q.isDungeon and (node.kind ~= "turnin" or isInteriorDungeonTurnin) then
            dungeonNonTurninCount = dungeonNonTurninCount + 1
        end
        if (node.kind == "turnin" and not isUnlocatableTurnin) or (node.locations and #node.locations > 0) then
            allUnlocatable = false
        end
        local nst = node.id and collapsed and collapsed.nodeStates and collapsed.nodeStates[node.id]
        if nst and nst.hasBagProgress == true then
            hasDirectBagProgress = true
        end
    end

    local hasGreyOnly = true
    local nonGreyDownstreamSum = 0
    local rawQuestXPSum = 0
    local sumQuestLevel = 0
    local maxDecayUrgency = 0
    local allRepeatable = true
    local hasActiveWork = hasDirectBagProgress
    local dungeonCount = 0
    local relevantDungeonCount = 0
    local unlocksGate = false

    local targetFaction = config and config.reputationFactionID
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    local cqpEnabled = cqp and cqp:IsEnabled(config)
    local hasCriticalClass = false
    local hasRecommendedClass = false
    local hasNonDeferredQuest = false
    local pp = CR.Solver and CR.Solver.ProfessionPlanner
    local ppEnabled = pp and pp:IsEnabled(config)
    local hasMajorProf = false
    local hasRecommendedProf = false

    for qID, quest in pairs(cluster.quests or {}) do
        questCount = questCount + 1
        if not quest.isRepeatable then allRepeatable = false end
        local isActive = snapshot and snapshot.activeQuests and snapshot.activeQuests[qID] ~= nil
        if isActive then
            hasActiveWork = true
        end
        local cStatus = cqpEnabled and cqp:EvaluateTiming(quest, playerLevel, isActive, qID) or nil
        if cStatus == "active_critical" then
            hasCriticalClass = true
            hasNonDeferredQuest = true
        elseif cStatus == "active_recommended" then
            hasRecommendedClass = true
            hasNonDeferredQuest = true
        elseif cStatus ~= "deferred" then
            hasNonDeferredQuest = true
        end
        if ppEnabled then
            local pStatus = pp:EvaluateTiming(quest, snapshot, isActive, qID)
            if pStatus == "active_major" then
                hasMajorProf = true
            elseif pStatus == "active_recommended" then
                hasRecommendedProf = true
            end
        end
        local xp, xpMeta
        local effDownstream, nonGreyDownstream
        if cm then
            xp, xpMeta = cm:ComputeEffectiveQuestXP(quest, playerLevel, snapshot, profile, isActive or turninQuests[qID] == true)
            effDownstream, nonGreyDownstream = cm:ComputeEffectiveDownstreamXP(quest, playerLevel, snapshot, profile, collapsed and collapsed.graph)
        else
            xp = self:EstimateQuestXP(quest, playerLevel)
            effDownstream = quest.downstreamXP or 0
            nonGreyDownstream = (xp > 0) and effDownstream or 0
        end
        local isGreyQuest = (xpMeta and xpMeta.isGrey == true) or (xp <= 0)
        nonGreyDownstreamSum = nonGreyDownstreamSum + (nonGreyDownstream or 0)
        rawQuestXPSum = rawQuestXPSum + math.max(0, xp or 0)
        local ql = quest.questLevel or quest.minLevel or playerLevel
        sumQuestLevel = sumQuestLevel + ql
        local dLvl = ql - playerLevel
        if dLvl == -6 or dLvl == -5 then
            if maxDecayUrgency < 1.0 then maxDecayUrgency = 1.0 end
        elseif dLvl == -4 and maxDecayUrgency < 0.5 then
            maxDecayUrgency = 0.5
        end
        if not isGreyQuest and xp > 0 then
            hasGreyOnly = false
        end
        if xp > 0 or (effDownstream or 0) > 0 then
            local chainMult = quest.isChainBottleneck and 1.12 or 1.0
            local chainFactor = (profile and profile.chainFactor) or 0.6
            totalXP = totalXP + (xp + chainFactor * (effDownstream or 0)) * chainMult
        else
            totalXP = totalXP + xp
        end

        local copper, downCopper = 0, 0
        if cm and cm.ComputeEffectiveQuestCopper then
            copper = cm:ComputeEffectiveQuestCopper(quest, playerLevel, snapshot, profile, isActive or turninQuests[qID] == true)
            if cm.ComputeEffectiveDownstreamCopper then
                downCopper = cm:ComputeEffectiveDownstreamCopper(quest, playerLevel, snapshot, profile, collapsed and collapsed.graph)
            end
        elseif (quest.rewardCopper or 0) > 0 then
            copper = quest.rewardCopper
        end
        if copper > 0 or downCopper > 0 then
            local chainMult = quest.isChainBottleneck and 1.12 or 1.0
            local chainFactor = (profile and profile.chainFactor) or 0.6
            downCopperSum = downCopperSum + downCopper
            totalCopper = totalCopper + (copper + chainFactor * downCopper) * chainMult
        end

        if quest.isDungeon then
            dungeonCount = dungeonCount + 1
            if self:IsLevelRelevantDungeon(quest, playerLevel) then
                relevantDungeonCount = relevantDungeonCount + 1
            end
        end

        for _, rep in ipairs(quest.rewardRep or {}) do
            if not targetFaction or rep.factionID == targetFaction then
                totalRep = totalRep + (rep.amount or 0)
            end
            if (not targetFaction or rep.factionID == targetFaction)
                and collapsed and collapsed.unlockByFaction and collapsed.unlockByFaction[rep.factionID]
            then
                if lockedRepReasonSet then
                    if lockedRepReasonSet[rep.factionID] then
                        unlocksGate = true
                    end
                else
                    local reasonKey = "min_rep:" .. tostring(rep.factionID)
                    for _, lockedNode in ipairs(collapsed.lockedNodes or {}) do
                        local st = collapsed.nodeStates[lockedNode.id]
                        if st and st.reason == reasonKey then
                            unlocksGate = true
                            break
                        end
                    end
                end
            end
        end
        if quest.downstreamRep then
            for fID, downAmt in pairs(quest.downstreamRep) do
                if (not targetFaction or fID == targetFaction) and (downAmt or 0) > 0 then
                    totalRep = totalRep + 0.6 * downAmt
                end
            end
        end
    end

    local ro = CR.Solver and CR.Solver.RouteOptions
    if questCount > 0 and ro and ro.EstimateLootCopperPerSec then
        local avgLvl = sumQuestLevel / questCount
        totalCopper = totalCopper + ro:EstimateLootCopperPerSec(avgLvl) * effWorkSec
    end

    local useCopperScoring = (preset == "gold") or (isMaxLevel and (preset == "dungeons" or preset == "turnins"))
    local score = 0
    if mode == "auto" then
        if preset == "leveling" then
            if dungeonNonTurninCount > 0 then return -1, travelSec end
            if allUnlocatable and turninCount == 0 then return -1, travelSec end
            if allRepeatable and not unlocksGate and not hasDirectBagProgress and turninCount == 0 then return -1, travelSec end
            if ShouldExcludeDeferredOrGrey(cm, cqpEnabled, questCount, hasNonDeferredQuest, hasActiveWork, turninCount, hasGreyOnly, true, unlocksGate, hasCriticalClass, nonGreyDownstreamSum, totalXP, denom) then
                return -1, travelSec
            end
            score = (totalXP + ((unlocksGate or hasDirectBagProgress) and 1500 or 0)) / denom
        elseif preset == "gold" then
            if dungeonNonTurninCount > 0 then return -1, travelSec end
            if allUnlocatable and turninCount == 0 then return -1, travelSec end
            if allRepeatable and not unlocksGate and not hasDirectBagProgress and turninCount == 0 then return -1, travelSec end
            if ShouldExcludeDeferredOrGrey(cm, cqpEnabled, questCount, hasNonDeferredQuest, hasActiveWork, turninCount, hasGreyOnly, true, unlocksGate, hasCriticalClass, nonGreyDownstreamSum, totalXP, denom) then
                return -1, travelSec
            end
            score = (totalCopper + ((unlocksGate or hasDirectBagProgress) and 15000 or 0)) / denom
        elseif preset == "dungeons" then
            if dungeonCount > 0 and relevantDungeonCount == 0 then
                -- Exclude irrelevant low-level dungeons (e.g. Deadmines at level 55)
                return -1, travelSec
            end
            if allRepeatable and not unlocksGate and not hasDirectBagProgress and turninCount == 0 then return -1, travelSec end
            if ShouldExcludeDeferredOrGrey(cm, cqpEnabled, questCount, hasNonDeferredQuest, hasActiveWork, turninCount, hasGreyOnly, relevantDungeonCount == 0, unlocksGate, hasCriticalClass, nonGreyDownstreamSum, totalXP, denom) then
                return -1, travelSec
            end
            local dungeonBonus = relevantDungeonCount > 0 and 1.35 or 1.0
            if isMaxLevel then
                score = ((totalCopper + (relevantDungeonCount * 20000)) * dungeonBonus) / denom
            else
                score = ((totalXP + (relevantDungeonCount * 1500)) * dungeonBonus) / denom
            end
        elseif preset == "completionist" then
            if allRepeatable and not hasDirectBagProgress and turninCount == 0 then return -1, travelSec end
            -- Completionist values ALL unfinished quests & lower-level dungeons
            local compWeight = questCount * 1000 + (dungeonCount * 1200)
            if isMaxLevel then
                score = (compWeight + totalCopper * 0.02) / denom
            else
                score = (compWeight + totalXP * 0.25) / denom
            end
        elseif preset == "reputation" then
            if dungeonNonTurninCount > 0 then return -1, travelSec end
            if allUnlocatable and turninCount == 0 then return -1, travelSec end
            if targetFaction then
                if totalRep <= 0 and not unlocksGate then
                    return -1, travelSec
                end
                score = ((totalRep * 50) + (unlocksGate and 1500 or 0)) / denom
            elseif totalRep <= 0 and not unlocksGate then
                score = 0.01 * questCount / denom
            else
                score = (totalRep * 10 + (unlocksGate and 500 or 0)) / denom
            end
        else
            score = (isMaxLevel and totalCopper or totalXP) / denom
        end
    else
        if isMaxLevel then
            score = (totalCopper + questCount * 5000) / denom
        else
            score = (totalXP + questCount * 500) / denom
        end
    end

    if cm and mode == "auto" and preset ~= "turnins" then
        local slot = cm:ComputeSlotPressure(snapshot, nil, profile)
        if turninCount > 0 then
            local mult = slot.turninScoreMult
            if collapsed and collapsed.logPressure and mult < 2.5 then
                mult = 2.5
            end
            score = score * mult
        elseif not hasActiveWork and slot.pressure > 0 then
            score = score * slot.pickupScoreMult
        end
    elseif collapsed and collapsed.logPressure and turninCount > 0 then
        score = score * 2.5
    end
    if turninCount > 0 then
        score = score * 1.85
        if travelSec <= 45 then
            score = score * 1.25
        end
    elseif hasActiveWork and not hasGreyOnly then
        score = score * 1.30
    end
    if (cluster.localLoopCount or 0) > 0 then
        score = score * (1 + math.min(0.24, 0.08 * cluster.localLoopCount))
    end
    if mode == "auto" and (preset == "leveling" or preset == "gold" or preset == "dungeons") then
        local scale = useCopperScoring and 10 or 1
        if hasCriticalClass then
            score = math.max(score, (25000 * scale) / denom) * 6.0
        elseif hasRecommendedClass then
            score = (score + ((4500 * scale) / denom)) * 1.65
        elseif hasMajorProf then
            score = (score + ((4000 * scale) / denom)) * 1.50
        elseif hasRecommendedProf then
            score = (score + ((1800 * scale) / denom)) * 1.25
        end
    end

    -- Zone-switching hysteresis when active zone still holds >= 2 outdoor quest clusters
    local curZoneClusterCount = collapsed and collapsed._activeZoneClusterCount or 0
    if curZoneClusterCount >= 2 and fromPos and fromPos.uiMapID and cluster.uiMapID
        and fromPos.uiMapID ~= cluster.uiMapID and turninCount == 0 and not hasCriticalClass
        and not hasMajorProf and (travelMode ~= "walk" or travelSec > 95)
    then
        local newDenom = denom + 130
        score = score * (denom / newDenom)
        denom = newDenom
    end

    -- Multi-segment / cross-continent initiation overhead (HorizonOrchestrator)
    local ho = CR.Solver and CR.Solver.HorizonOrchestrator
    if ho and ho.GetInitiationOverhead then
        local initOverhead = ho:GetInitiationOverhead(
            fromPos, cluster, travelMode, curZoneClusterCount,
            hasCriticalClass, hasMajorProf, collapsed and collapsed.logPressure,
            turninCount, mode, preset
        )
        if initOverhead and initOverhead > 0 then
            local newDenom = denom + initOverhead
            score = score * (denom / newDenom)
            denom = newDenom
        end
    end

    -- Whole-World Macro Cluster Neural modulation (multi-mode v4 authority vs legacy v3)
    local ns = CR.Solver and CR.Solver.NeuralScorer
    local multiModeOk = (preset == "leveling" or preset == "gold" or preset == "dungeons" or preset == "completionist" or preset == "reputation")
    if mode == "auto" and multiModeOk and not hasCriticalClass and ns and ns.IsMacroEnabled and ns:IsMacroEnabled(config) then
        local discNewFP = false
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        if snapshot and snapshot.knownFlightNodes and next(snapshot.knownFlightNodes) ~= nil and net and net.FLIGHT_NODES and cluster.centroid then
            for id, fn in pairs(net.FLIGHT_NODES) do
                if type(id) == "number" and not fn.druidOnly and not snapshot.knownFlightNodes[id]
                    and fn.uiMapID == cluster.uiMapID and CR.IsFactionCompatible(fn.faction, snapshot.faction)
                then
                    if net.PlanarDistance and net:PlanarDistance(cluster.centroid, fn) <= 420 then
                        discNewFP = true
                        break
                    end
                end
            end
        end
        local freeSlots = snapshot and snapshot.freeLogSlots
        if freeSlots == nil and snapshot and snapshot.questLogCap then
            freeSlots = math.max(0, (snapshot.questLogCap or 40) - (snapshot.questLogCount or 0))
        end
        _macroCtx.playerLevel = playerLevel
        _macroCtx.freeSlots = freeSlots or 20
        _macroCtx.travelSec = travelSec
        _macroCtx.travelMode = travelMode
        _macroCtx.workSec = effWorkSec
        if isMaxLevel or preset == "gold" then
            _macroCtx.rawXPS = totalCopper / (6 * denom)
            _macroCtx.downstreamXP = downCopperSum / 6
        else
            _macroCtx.rawXPS = (rawQuestXPSum + 0.55 * nonGreyDownstreamSum) / denom
            _macroCtx.downstreamXP = nonGreyDownstreamSum
        end
        _macroCtx.questCount = math.max(1, questCount)
        _macroCtx.turninCount = turninCount
        _macroCtx.hasActiveWork = hasActiveWork
        _macroCtx.localLoopCount = cluster.localLoopCount or 0
        _macroCtx.sameZone = (fromPos and cluster.uiMapID and fromPos.uiMapID == cluster.uiMapID) or false
        _macroCtx.discoversNewFP = discNewFP
        _macroCtx.bestNeighborXPS = 0
        _macroCtx.avgQuestLevel = questCount > 0 and (sumQuestLevel / questCount) or playerLevel
        _macroCtx.decayUrgency = isMaxLevel and 0 or maxDecayUrgency
        _macroCtx.classOrTrainerUrgency = hasCriticalClass and 1.0 or (hasRecommendedClass and 0.72 or 0)
        _macroCtx.profOrMountEcon = hasMajorProf and 0.90 or (hasRecommendedProf and 0.55 or 0)
        _macroCtx.repOrDungeonSynergy = unlocksGate and 0.85 or ((dungeonCount or 0) > 0 and 0.65 or ((totalRep or 0) > 0 and 0.35 or 0))
        _macroCtx.modeIsGoldOrProf = (preset == "gold")
        _macroCtx.modeIsDungeon = (preset == "dungeons")
        _macroCtx.modeIsCompletionistOrRep = (preset == "completionist" or preset == "reputation")
        local fromInst = (fromPos and fromPos.instanceID) or 1
        local clustInst = cluster.instanceID or fromInst
        local stabPrev = config and config.stabilize and config.stabilize.prevPlan
        local actCh = stabPrev and stabPrev.activeChapter
        local actChMap = (actCh and actCh.uiMapID) or (fromPos and fromPos.uiMapID)
        _macroCtx.isCrossContinent = (fromPos ~= nil and clustInst ~= fromInst)
        _macroCtx.inActiveChapter = (actChMap ~= nil and cluster.uiMapID == actChMap)
        _macroCtx.curZoneElig = (collapsed and collapsed._activeZoneQuestCount) or ((curZoneClusterCount or 0) * 2)
        _macroCtx.activeInCurZone = (collapsed and collapsed._activeInCurZoneCount) or 0
        local macroRegret = ns:ScoreMacroCluster(_macroCtx)
        local mwVer = (CR.ModelWeights and CR.ModelWeights.version) or 0
        local neuralMult
        if mwVer >= 4 then
            neuralMult = math.exp(ClampVal(-0.015 * macroRegret, -0.55, 0.55))
        else
            neuralMult = ClampVal(1.12 - 0.0045 * macroRegret, 0.88, 1.14)
        end
        score = score * neuralMult
    end

    return score, travelSec, denom
end

function Scoring:RankClusters(clusters, fromPos, snapshot, config, oracle, collapsed, maybeYield)
    local entries = {}
    local byCluster = {}
    local lockedRepReasonSet = nil
    if collapsed and collapsed._hasLockedRepCompiled then
        lockedRepReasonSet = collapsed.lockedRepFactions
    elseif collapsed and collapsed.lockedNodes and collapsed.nodeStates then
        for idx, lockedNode in ipairs(collapsed.lockedNodes) do
            if maybeYield and (idx % 256 == 0) then maybeYield() end
            local st = collapsed.nodeStates[lockedNode.id]
            local r = st and st.reason
            if type(r) == "string" and r:sub(1, 8) == "min_rep:" then
                local fid = tonumber(r:sub(9))
                if fid then
                    lockedRepReasonSet = lockedRepReasonSet or {}
                    lockedRepReasonSet[fid] = true
                end
            end
        end
    end

    local prevActiveZoneCount = collapsed and collapsed._activeZoneClusterCount or nil
    local prevActiveZoneQuestCount = collapsed and collapsed._activeZoneQuestCount or nil
    local prevActiveInCurZoneCount = collapsed and collapsed._activeInCurZoneCount or nil
    if collapsed and fromPos and fromPos.uiMapID then
        for k in pairs(_seenZoneQuests) do _seenZoneQuests[k] = nil end
        local zc, zqc, zAct = 0, 0, 0
        for _, c in ipairs(clusters or {}) do
            if c.uiMapID == fromPos.uiMapID then
                zc = zc + 1
                for qID in pairs(c.quests or {}) do
                    if not _seenZoneQuests[qID] then
                        _seenZoneQuests[qID] = true
                        zqc = zqc + 1
                    end
                end
            end
        end
        for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
            if _seenZoneQuests[qID]
                or (collapsed.graph and collapsed.graph.quests and collapsed.graph.quests[qID]
                    and collapsed.graph.quests[qID].zoneMapID == fromPos.uiMapID)
            then
                zAct = zAct + 1
            end
        end
        for k in pairs(_seenZoneQuests) do _seenZoneQuests[k] = nil end
        collapsed._activeZoneClusterCount = zc
        collapsed._activeZoneQuestCount = zqc
        collapsed._activeInCurZoneCount = zAct
    end

    for _, cluster in ipairs(clusters or {}) do
        if maybeYield then maybeYield() end
        local baseScore, travelSec, denom = self:ScoreCluster(cluster, fromPos, snapshot, config, oracle, collapsed, lockedRepReasonSet)
        if baseScore >= 0 then
            local entry = {
                cluster = cluster,
                baseScore = baseScore,
                travelSec = travelSec,
                denom = denom,
                intrinsicReward = baseScore * denom,
                workSec = math.max(5, denom - travelSec),
                corridorBonus = 0,
                corridorValue = baseScore * denom,
                corridorRate = baseScore,
                score = baseScore,
            }
            entries[#entries + 1] = entry
            byCluster[cluster] = entry
        end
    end
    if collapsed then
        collapsed._activeZoneClusterCount = prevActiveZoneCount
        collapsed._activeZoneQuestCount = prevActiveZoneQuestCount
        collapsed._activeInCurZoneCount = prevActiveInCurZoneCount
    end

    if #entries == 0 then
        return entries
    end

    -- 2-hop non-backtracking discounted Bellman spatial-corridor continuation
    local GAMMA_1 = 0.38
    local GAMMA_2 = 0.16
    local SPEED_YPS = 10.0

    for _, entry in ipairs(entries) do
        if maybeYield then maybeYield() end
        local c = entry.cluster
        local bestCont = 0
        for _, nb1 in ipairs(c.neighbors or {}) do
            local e1 = byCluster[nb1.cluster]
            if e1 then
                local t1 = (nb1.distYards or 0) / SPEED_YPS
                local v1 = GAMMA_1 * e1.intrinsicReward * (e1.workSec / (t1 + e1.workSec))
                local bestHop2 = 0
                for _, nb2 in ipairs(nb1.cluster.neighbors or {}) do
                    if nb2.cluster ~= c then
                        local e2 = byCluster[nb2.cluster]
                        if e2 then
                            local t2 = (nb2.distYards or 0) / SPEED_YPS
                            local v2 = GAMMA_2 * e2.intrinsicReward * (e2.workSec / (t1 + t2 + e2.workSec))
                            if v2 > bestHop2 then
                                bestHop2 = v2
                            end
                        end
                    end
                end
                local branch = v1 + bestHop2
                if branch > bestCont then
                    bestCont = branch
                end
            end
        end
        entry.corridorBonus = math.min(0.75 * entry.intrinsicReward, bestCont)
        entry.corridorValue = entry.intrinsicReward + entry.corridorBonus
        entry.corridorRate = entry.corridorValue / entry.denom
    end

    -- Dinkelbach parametric fractional efficiency lambda* over top K corridor rates
    local byRate = {}
    for i = 1, #entries do byRate[i] = entries[i] end
    table.sort(byRate, CompareClusterRate)

    local kWindow = math.min(5, #byRate)
    local sumTopV, sumTopDenom = 0, 0
    for i = 1, kWindow do
        sumTopV = sumTopV + byRate[i].corridorValue
        sumTopDenom = sumTopDenom + byRate[i].denom
    end
    local lambdaStar = sumTopV / math.max(1, sumTopDenom)
    local normScale = math.max(1, lambdaStar * 60)

    for _, entry in ipairs(entries) do
        local surplus = entry.corridorValue - lambdaStar * entry.denom
        local dinkelbachFactor = 1 + 0.15 * math.max(-0.4, math.min(1.0, surplus / normScale))
        entry.score = entry.corridorRate * dinkelbachFactor
    end

    table.sort(entries, CompareClusterScore)

    return entries
end
