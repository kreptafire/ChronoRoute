-- GPS-style starting zone option evaluator with XP/hr, Gold/hr, travel time & quest counts.
local _, CR = ...
CR = CR or _G.ChronoRoute

local RouteOptions = {}
CR.Solver.RouteOptions = RouteOptions

local QUEST_COPPER_CURVE = {
    { lvl = 1,  c = 50 },
    { lvl = 10, c = 350 },
    { lvl = 20, c = 1100 },
    { lvl = 30, c = 2400 },
    { lvl = 40, c = 4200 },
    { lvl = 50, c = 6800 },
    { lvl = 60, c = 10500 },
    { lvl = 70, c = 28000 },
    { lvl = 80, c = 74000 },
    { lvl = 90, c = 114000 },
}

local function InterpolateQuestCopper(qLevel)
    local lv = tonumber(qLevel) or 1
    if lv <= QUEST_COPPER_CURVE[1].lvl then
        return QUEST_COPPER_CURVE[1].c
    end
    for i = 2, #QUEST_COPPER_CURVE do
        local prev = QUEST_COPPER_CURVE[i - 1]
        local curr = QUEST_COPPER_CURVE[i]
        if lv <= curr.lvl then
            local t = (lv - prev.lvl) / math.max(1, curr.lvl - prev.lvl)
            return math.floor(prev.c + (curr.c - prev.c) * t + 0.5)
        end
    end
    local top = QUEST_COPPER_CURVE[#QUEST_COPPER_CURVE]
    return math.floor(top.c * (1 + math.max(0, lv - top.lvl) * 0.08) + 0.5)
end

local function IsPlayerAtMaxLevel(snapshot)
    local capApi = CR.Compat and CR.Compat.CharacterAPI
    if capApi and type(capApi.IsMaxLevel) == "function" then
        return capApi:IsMaxLevel(snapshot) == true
    end
    local pLevel = (snapshot and snapshot.level) or 1
    local flavor = (snapshot and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    local cap = 60
    if flavor == "retail" then
        cap = (_G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel()) or 80
    elseif flavor == "classic" and _G.GetMaxPlayerLevel then
        local ok, m = pcall(_G.GetMaxPlayerLevel)
        if ok and type(m) == "number" and m > 0 then cap = m end
    end
    return pLevel >= cap
end

function RouteOptions:EstimateQuestCopper(questLevel, isMaxLevel, effectiveXP)
    local base = InterpolateQuestCopper(questLevel)
    if isMaxLevel and type(effectiveXP) == "number" and effectiveXP > 0 then
        -- At level cap, Classic converts quest XP into bonus coin (~6c/XP)
        base = base + math.floor(effectiveXP * 6 + 0.5)
    end
    return base
end

function RouteOptions:EstimateLootCopperPerSec(questLevel)
    local lv = math.max(1, tonumber(questLevel) or 1)
    return math.floor(0.40 * (lv ^ 1.45) + 0.5)
end

function RouteOptions:FormatXPPerHour(xph)
    local v = math.floor(math.max(0, tonumber(xph) or 0) + 0.5)
    if v >= 1000000 then
        return string.format("%.1fM XP/hr", v / 1000000)
    elseif v >= 10000 then
        return string.format("%.1fk XP/hr", v / 1000)
    elseif v >= 1000 then
        return string.format("%.2fk XP/hr", v / 1000)
    end
    return string.format("%d XP/hr", v)
end

function RouteOptions:FormatGoldPerHour(cph)
    local v = math.floor(math.max(0, tonumber(cph) or 0) + 0.5)
    local g = v / 10000
    if g >= 100 then
        return string.format("%dg/hr", math.floor(g + 0.5))
    elseif g >= 1 then
        return string.format("%.1fg/hr", g)
    elseif v >= 100 then
        return string.format("%ds/hr", math.floor(v / 100 + 0.5))
    end
    return string.format("%dc/hr", v)
end

function RouteOptions:FormatDuration(sec)
    local s = math.floor(math.max(0, tonumber(sec) or 0) + 0.5)
    if s < 60 then
        return string.format("%ds", s)
    end
    local m = math.floor(s / 60)
    local remS = s % 60
    if m >= 60 then
        local h = math.floor(m / 60)
        local remM = m % 60
        return remM > 0 and string.format("%dh %dm", h, remM) or string.format("%dh", h)
    elseif m < 10 and remS > 0 then
        return string.format("%dm %ds", m, remS)
    end
    return string.format("~%dm", m)
end

function RouteOptions:ResolveZoneName(uiMapID, snapshot)
    if type(uiMapID) ~= "number" or uiMapID <= 0 then
        return "Unknown Zone"
    end
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(_G.C_Map.GetMapInfo, uiMapID)
        if ok and info and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.ZONE_NAMES) == "table" and net.ZONE_NAMES[uiMapID] then
        return net.ZONE_NAMES[uiMapID]
    end
    local prebuilt = CR.Providers and CR.Providers.PrebuiltGraph
    if prebuilt and type(prebuilt.GetDataset) == "function" then
        local flavor = (snapshot and snapshot.flavor)
            or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
            or "forever"
        local ds = prebuilt:GetDataset(flavor)
        if ds and type(ds.zones) == "table" and ds.zones[uiMapID] then
            local z = ds.zones[uiMapID]
            if type(z) == "string" and z ~= "" then return z end
            if type(z) == "table" and type(z.n) == "string" and z.n ~= "" then return z.n end
        end
    end
    return "Zone " .. tostring(uiMapID)
end

local function QueryLiveQuestRewardCopper(questID)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestLogRewardMoney) == "function" then
        local ok, m = pcall(_G.C_QuestLog.GetQuestLogRewardMoney, questID)
        if ok and type(m) == "number" and m > 0 then return m end
    end
    if type(_G.GetQuestLogRewardMoney) == "function" then
        local ok, m = pcall(_G.GetQuestLogRewardMoney, questID)
        if ok and type(m) == "number" and m > 0 then return m end
    end
    return nil
end

function RouteOptions:GetOrBuildWorldContext(snapshot, skippedQuests, skippedNodes)
    local flavor = (snapshot and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    local activeIDs = {}
    for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
        if type(qID) == "number" then activeIDs[#activeIDs + 1] = qID end
    end
    table.sort(activeIDs)
    local compCount = 0
    for _, v in pairs((snapshot and snapshot.completedQuests) or {}) do
        if v then compCount = compCount + 1 end
    end
    local skipCount = 0
    for _, v in pairs(skippedQuests or {}) do if v then skipCount = skipCount + 1 end end
    for _, v in pairs(skippedNodes or {}) do if v then skipCount = skipCount + 1 end end
    local key = table.concat({
        tostring(flavor),
        tostring(snapshot and snapshot.level or 1),
        tostring(snapshot and snapshot.faction or ""),
        tostring(snapshot and snapshot.raceFile or ""),
        tostring(snapshot and snapshot.classFile or ""),
        table.concat(activeIDs, ","),
        tostring(compCount),
        tostring(skipCount),
    }, "|")

    local wc = self._worldCache
    if wc and wc.key == key and wc.graph and wc.collapsed and wc.clusters then
        return wc.graph, wc.collapsed, wc.clusters
    end
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local graph = nil
    if pbg and pbg.IsAvailable and pbg:IsAvailable(snapshot) then
        local records = pbg:CollectQuests(snapshot, { fullGraph = true })
        graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    elseif CR.EventBus and CR.EventBus.GetOrBuildGraph then
        graph = CR.EventBus:GetOrBuildGraph(snapshot, { fullGraph = true })
    end
    if not graph then return nil, nil, nil end
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {
        targetSet = {},
        allowRepeatable = false,
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
    })
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    self._worldCache = {
        key = key,
        graph = graph,
        collapsed = collapsed,
        clusters = clusters,
    }
    return graph, collapsed, clusters
end

function RouteOptions:BuildZoneOptions(snapshot, graph, collapsed, clusters, oracle, opts)
    opts = opts or {}
    if not snapshot and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetCharacterSnapshot then
        snapshot = CR.Compat.CharacterAPI:GetCharacterSnapshot()
    end
    snapshot = snapshot or {}
    oracle = oracle or (CR.Navigation and CR.Navigation.TravelOracle)

    local skippedQuests, skippedNodes = {}, {}
    if CR.Config and CR.Config.GetSkippedLookup then
        skippedQuests, skippedNodes = CR.Config:GetSkippedLookup(snapshot.activeQuests)
    end
    if not graph and not clusters then
        graph, collapsed, clusters = self:GetOrBuildWorldContext(snapshot, skippedQuests, skippedNodes)
    end
    if not graph and CR.EventBus and CR.EventBus.GetOrBuildGraph then
        graph = CR.EventBus:GetOrBuildGraph(snapshot, { fullGraph = true })
    end
    if not collapsed and graph and CR.Graph and CR.Graph.LiveCollapse then
        collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {
            targetSet = {},
            allowRepeatable = false,
            skippedQuests = skippedQuests,
            skippedNodes = skippedNodes,
        })
    end
    if not clusters and collapsed and CR.Graph and CR.Graph.SpatialCluster then
        clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    end
    if type(clusters) ~= "table" then
        return {}, { readyTurninCount = 0 }
    end

    local cm = CR.Solver and CR.Solver.CostModel
    local scoring = CR.Solver and CR.Solver.Scoring
    local pLevel = snapshot.level or 1
    local isMaxLevel = IsPlayerAtMaxLevel(snapshot)
    local rawPreset = (CR.Config and CR.Config:Get("autoPreset")) or "leveling"
    local effectivePreset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local profile = cm and cm.GetProfile and cm:GetProfile(effectivePreset) or nil
    local activeQuests = snapshot.activeQuests or {}
    local playerPos = snapshot.position
    local playerMapID = playerPos and playerPos.uiMapID or nil
    local prefZoneID = CR.Config and CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone() or nil

    local byZone = {}
    local readyTurninQuests = {}

    for _, c in ipairs(clusters) do
        if c and c.kind ~= "dungeon" then
            local zID = c.uiMapID
            if (not zID or zID <= 0) and c.nodes and c.nodes[1] and c.nodes[1].locations and c.nodes[1].locations[1] then
                zID = c.nodes[1].locations[1].uiMapID
            end
            if type(zID) == "number" and zID > 0 then
                local bucket = byZone[zID]
                if not bucket then
                    bucket = {
                        uiMapID = zID,
                        zoneName = self:ResolveZoneName(zID, snapshot),
                        clusters = {},
                        clusterSet = {},
                        questSeen = {},
                        quests = {},
                        activeCount = 0,
                        turninCount = 0,
                        pickupCount = 0,
                        totalXP = 0,
                        questCopper = 0,
                        downCopper = 0,
                        workSec = 0,
                        levelSum = 0,
                        levelCount = 0,
                        sampleList = {},
                    }
                    byZone[zID] = bucket
                end

                local addedClusterWork = false
                for _, node in ipairs(c.nodes or {}) do
                    local qID = node and node.questID
                    local qRec = qID and ((c.quests and c.quests[qID]) or (graph and graph.quests and graph.quests[qID])) or nil
                    if qID and qRec and not qRec.isDungeon and not qRec.isRepeatable and not qRec.isSeasonalEvent then
                        local aq = activeQuests[qID]
                        local isActive = (aq ~= nil)
                        local isReady = (isActive and aq.isComplete == true) or (node.kind == "turnin" and not isActive and qRec.isDirectTurnin == true)
                        if isReady then
                            readyTurninQuests[qID] = true
                        end
                        local effXP, xpMeta
                        if cm and cm.ComputeEffectiveQuestXP then
                            effXP, xpMeta = cm:ComputeEffectiveQuestXP(qRec, pLevel, snapshot, profile, isActive or node.kind == "turnin")
                        elseif scoring and scoring.EstimateQuestXP then
                            effXP = scoring:EstimateQuestXP(qRec, pLevel)
                            xpMeta = { isGrey = (effXP or 0) <= 0 }
                        else
                            effXP = qRec.rewardXP or 0
                            xpMeta = { isGrey = false }
                        end

                        local allowGrey = isActive
                        if not allowGrey and xpMeta and xpMeta.isGrey and cm and cm.IsWorthwhileGreyBridge then
                            local _, downNG = cm:ComputeEffectiveDownstreamXP(qRec, pLevel, snapshot, profile, graph)
                            allowGrey = cm:IsWorthwhileGreyBridge(qRec, pLevel, snapshot, profile, graph, (c.estimatedWorkSeconds or 40) + 45, downNG, 1.0)
                        end

                        if allowGrey or not (xpMeta and xpMeta.isGrey) then
                            if not addedClusterWork then
                                addedClusterWork = true
                                if not bucket.clusterSet[c] then
                                    bucket.clusterSet[c] = true
                                    bucket.clusters[#bucket.clusters + 1] = c
                                end
                                bucket.workSec = bucket.workSec + (c.estimatedWorkSeconds or 25)
                            end
                            if not bucket.questSeen[qID] then
                                bucket.questSeen[qID] = true
                                bucket.quests[#bucket.quests + 1] = qID
                                if isActive then
                                    bucket.activeCount = bucket.activeCount + 1
                                elseif node.kind == "pickup" then
                                    bucket.pickupCount = bucket.pickupCount + 1
                                end
                                if isReady then
                                    bucket.turninCount = bucket.turninCount + 1
                                end
                                local qXP = math.max(0, tonumber(effXP) or 0)
                                local downXP = 0
                                if cm and cm.ComputeEffectiveDownstreamXP then
                                    local _, ng = cm:ComputeEffectiveDownstreamXP(qRec, pLevel, snapshot, profile, graph)
                                    downXP = math.min(qXP * 1.5, 0.35 * (ng or 0))
                                end
                                bucket.totalXP = bucket.totalXP + qXP + downXP

                                local qLvl = qRec.questLevel or qRec.minLevel or pLevel
                                bucket.levelSum = bucket.levelSum + qLvl
                                bucket.levelCount = bucket.levelCount + 1

                                local liveCopper = isActive and QueryLiveQuestRewardCopper(qID) or nil
                                local estCopper = liveCopper or self:EstimateQuestCopper(qLvl, isMaxLevel, qXP)
                                bucket.questCopper = bucket.questCopper + estCopper
                                local dCopper = 0
                                if cm and cm.ComputeEffectiveDownstreamCopper then
                                    local dc = cm:ComputeEffectiveDownstreamCopper(qRec, pLevel, snapshot, profile, graph)
                                    dCopper = math.min(estCopper * 1.5, 0.35 * (dc or 0))
                                end
                                bucket.downCopper = bucket.downCopper + dCopper

                                bucket.sampleList[#bucket.sampleList + 1] = {
                                    questID = qID,
                                    name = qRec.name or ("Quest " .. tostring(qID)),
                                    isActive = isActive,
                                    isReady = isReady,
                                    xp = isMaxLevel and 0 or math.floor(qXP + 0.5),
                                    copper = math.floor(estCopper + 0.5),
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    local options = {}
    for zID, bucket in pairs(byZone) do
        if #bucket.quests > 0 and (bucket.totalXP > 0 or bucket.questCopper > 0) then
            local bestTravel = math.huge
            local bestMode = "walk"
            local bestCluster = bucket.clusters[1]
            for _, c in ipairs(bucket.clusters) do
                if playerPos and oracle and oracle.EstimateTravelSeconds then
                    local t, m = oracle:EstimateTravelSeconds(playerPos, c, snapshot)
                    if type(t) == "number" and t < bestTravel then
                        bestTravel = t
                        bestMode = m or "walk"
                        bestCluster = c
                    end
                elseif bestTravel == math.huge then
                    bestTravel = 0
                    bestCluster = c
                end
            end
            if bestTravel == math.huge then bestTravel = 0 end

            local intraSec = math.max(0, (#bucket.clusters - 1) * 32)
            local workSec = math.max(60, bucket.workSec)
            local totalSec = bestTravel + intraSec + workSec
            local avgLevel = (bucket.levelCount > 0) and (bucket.levelSum / bucket.levelCount) or pLevel
            local lootCopper = self:EstimateLootCopperPerSec(avgLevel) * workSec
            local totalCopper = math.floor(bucket.questCopper + lootCopper + 0.5)
            local hours = math.max(1 / 60, totalSec / 3600)
            local xpPerHour = isMaxLevel and 0 or math.floor((bucket.totalXP / hours) + 0.5)
            local copperPerHour = math.floor((totalCopper / hours) + 0.5)

            table.sort(bucket.sampleList, function(a, b)
                if a.isReady ~= b.isReady then return a.isReady end
                if a.isActive ~= b.isActive then return a.isActive end
                if isMaxLevel then
                    if (a.copper or 0) ~= (b.copper or 0) then return (a.copper or 0) > (b.copper or 0) end
                elseif a.xp ~= b.xp then
                    return a.xp > b.xp
                end
                return a.questID < b.questID
            end)
            local samples = {}
            for i = 1, math.min(5, #bucket.sampleList) do
                samples[i] = bucket.sampleList[i]
            end

            local recScore
            if isMaxLevel then
                recScore = (copperPerHour + math.floor(((bucket.downCopper or 0) / hours) * 0.25))
                    / (1 + bestTravel / 600)
            else
                recScore = (xpPerHour + (copperPerHour * 0.05))
                    / (1 + bestTravel / 600)
            end
            if bucket.activeCount > 0 then
                recScore = recScore * (1.12 + math.min(0.35, bucket.activeCount * 0.06))
            end

            local pbg = CR.Providers and CR.Providers.PrebuiltGraph
            local flavor = (snapshot and snapshot.flavor)
                or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
                or "forever"
            local bestBC, bestBCSec = nil, math.huge
            if pbg and pbg.GetBreadcrumbQuestsForZone and graph and graph.quests and collapsed and collapsed.nodeStates then
                local nodeStates = collapsed.nodeStates
                for _, bcID in ipairs(pbg:GetBreadcrumbQuestsForZone(zID, flavor)) do
                    local bcRec = graph.quests[bcID]
                    local st = nodeStates["pickup:" .. tostring(bcID)]
                    if bcRec and st and st.status == "ready"
                        and not (activeQuests and activeQuests[bcID])
                        and not (CR.IsQuestCompleted and CR.IsQuestCompleted(bcID, snapshot))
                        and bcRec.starters and bcRec.starters[1]
                    then
                        local bcLoc = bcRec.starters[1]
                        local bcT = 0
                        if playerPos and oracle and oracle.EstimateTravelSeconds then
                            local est = oracle:EstimateTravelSeconds(playerPos, bcLoc, snapshot)
                            if type(est) == "number" then bcT = est end
                        end
                        if bcT < bestBCSec then
                            bestBCSec = bcT
                            bestBC = {
                                questID = bcID,
                                name = bcRec.name or ("Quest " .. tostring(bcID)),
                                fromMapID = bcLoc.uiMapID,
                            }
                        end
                    end
                end
            end

            options[#options + 1] = {
                uiMapID = zID,
                zoneName = bucket.zoneName,
                entryCluster = bestCluster,
                questCount = #bucket.quests,
                activeCount = bucket.activeCount,
                turninCount = bucket.turninCount,
                pickupCount = bucket.pickupCount,
                clusterCount = #bucket.clusters,
                travelToStartSec = math.floor(bestTravel + 0.5),
                travelMode = bestMode,
                durationSec = math.floor(totalSec + 0.5),
                totalXP = isMaxLevel and 0 or math.floor(bucket.totalXP + 0.5),
                totalCopper = totalCopper,
                xpPerHour = xpPerHour,
                copperPerHour = copperPerHour,
                avgLevel = math.floor(avgLevel + 0.5),
                isCurrentZone = (playerMapID == zID),
                isUnvisited = (bucket.activeCount == 0 and playerMapID ~= zID),
                hasBreadcrumb = (bestBC ~= nil),
                breadcrumbQuestID = bestBC and bestBC.questID or nil,
                breadcrumbName = bestBC and bestBC.name or nil,
                breadcrumbFromZone = (bestBC and bestBC.fromMapID) and self:ResolveZoneName(bestBC.fromMapID, snapshot) or nil,
                isSelected = (prefZoneID == zID),
                sampleQuests = samples,
                recScore = recScore,
            }
        end
    end

    -- Identify standout metrics for GPS tags
    local bestXPIdx, bestXPH = nil, -1
    local bestGoldIdx, bestCPH = nil, -1
    local closestIdx, closestSec = nil, math.huge
    for idx, opt in ipairs(options) do
        if opt.xpPerHour > bestXPH then bestXPH = opt.xpPerHour; bestXPIdx = idx end
        if opt.copperPerHour > bestCPH then bestCPH = opt.copperPerHour; bestGoldIdx = idx end
        if opt.travelToStartSec < closestSec then closestSec = opt.travelToStartSec; closestIdx = idx end
    end
    for idx, opt in ipairs(options) do
        opt.isBestXP = (not isMaxLevel) and (idx == bestXPIdx)
        opt.isBestGold = (idx == bestGoldIdx)
        opt.isClosest = (idx == closestIdx)
        if opt.isSelected then
            opt.tag = "Active Route"
        elseif opt.isCurrentZone then
            opt.tag = "Current Zone"
        elseif not isMaxLevel and opt.isBestXP then
            opt.tag = "Best XP/hr"
        elseif opt.isBestGold then
            opt.tag = "Best Gold/hr"
        elseif opt.isClosest and opt.travelToStartSec <= 60 then
            opt.tag = "Closest"
        elseif opt.activeCount > 0 then
            opt.tag = "In Log"
        else
            opt.tag = nil
        end
    end

    local sortBy = opts.sortBy or "recommended"
    if isMaxLevel and sortBy == "xp" then
        sortBy = "gold"
    end
    table.sort(options, function(a, b)
        if a.isSelected ~= b.isSelected then return a.isSelected end
        if sortBy == "xp" then
            if a.xpPerHour ~= b.xpPerHour then return a.xpPerHour > b.xpPerHour end
        elseif sortBy == "gold" then
            if a.copperPerHour ~= b.copperPerHour then return a.copperPerHour > b.copperPerHour end
        elseif sortBy == "closest" then
            if a.travelToStartSec ~= b.travelToStartSec then return a.travelToStartSec < b.travelToStartSec end
        else
            if math.abs(a.recScore - b.recScore) > 1e-3 then return a.recScore > b.recScore end
        end
        return a.uiMapID < b.uiMapID
    end)

    local maxOpts = opts.maxOptions
    if type(maxOpts) == "number" and maxOpts > 0 and #options > maxOpts then
        for i = #options, maxOpts + 1, -1 do
            options[i] = nil
        end
    end

    local readyCount = 0
    for _ in pairs(readyTurninQuests) do readyCount = readyCount + 1 end
    return options, {
        readyTurninCount = readyCount,
        preferredStartZoneID = prefZoneID,
        isMaxLevel = isMaxLevel,
    }
end

function RouteOptions:BuildReputationOptions(snapshot, graph, collapsed, opts)
    opts = opts or {}
    snapshot = snapshot or CR.lastSnapshot or {}
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local playerFaction = snapshot.faction
    local completed = snapshot.completedQuests or {}
    local flavor = (snapshot.flavor) or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = CR.PrebuiltGraphs and CR.PrebuiltGraphs[flavor]
    local liveReps = (cap and cap.GetAllKnownFactions and cap:GetAllKnownFactions()) or {}
    local snapReps = snapshot.reputations or {}
    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode") or "auto"
    local curPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset") or "leveling"
    local selectedRepID = CR.Config and CR.Config.Get and CR.Config:Get("reputationFactionID") or nil
    local onlyWithQuests = (opts.onlyWithQuests == true)

    local function factionCompatible(side)
        if not side or not playerFaction then return true end
        if CR.IsFactionCompatible then
            return CR.IsFactionCompatible(side, playerFaction)
        end
        return side == playerFaction or side == "Both" or side == "Neutral"
    end

    local byID = {}
    local function ensureFaction(fid, nameHint)
        fid = tonumber(fid)
        if not fid or fid <= 0 then return nil end
        local e = byID[fid]
        if not e then
            local live = liveReps[fid]
            local side = cap and cap.FACTION_SIDES and cap.FACTION_SIDES[fid]
            if not live and side and not factionCompatible(side) then
                return nil
            end
            local standing = (live and live.standing) or snapReps[fid] or 0
            local hasLive = (live ~= nil or snapReps[fid] ~= nil)
            local name = (live and live.name) or nameHint or (cap and cap.GetFactionName and cap:GetFactionName(fid)) or ("Faction " .. tostring(fid))
            e = {
                factionID = fid,
                name = name,
                standing = standing,
                standingLabel = (cap and cap.GetStandingLabel and cap:GetStandingLabel(standing)) or "Neutral",
                hasLiveStanding = hasLive,
                questCount = 0,
                repeatableCount = 0,
                totalRep = 0,
                sampleQuests = {},
                isSelected = (curMode == "auto" and curPreset == "reputation" and selectedRepID == fid),
            }
            byID[fid] = e
        end
        return e
    end

    -- 1. Seed from live WoW reputations & snapshot.reputations
    for fid, info in pairs(liveReps) do
        ensureFaction(fid, info.name)
    end
    for fid in pairs(snapReps) do
        ensureFaction(fid)
    end

    -- 2. Seed from CharacterAPI.FACTION_NAMES (filtered by player side)
    if cap and type(cap.FACTION_NAMES) == "table" then
        for fid, fname in pairs(cap.FACTION_NAMES) do
            if (fid ~= 469 and fid ~= 67) or liveReps[fid] ~= nil then
                ensureFaction(fid, fname)
            end
        end
    end

    -- 3. Scan quests for rep rewards & rep gates
    local seenQuest = {}
    local function processQuest(qID, qName, qSide, isRep, rewardRepList, minRepID, finisherMinRepID)
        if not qID or seenQuest[qID] then return end
        seenQuest[qID] = true
        if qSide and not factionCompatible(qSide) then return end
        if minRepID then ensureFaction(minRepID) end
        if finisherMinRepID then ensureFaction(finisherMinRepID) end
        if completed[qID] and not isRep then return end
        if type(rewardRepList) ~= "table" then return end
        for _, pair in ipairs(rewardRepList) do
            local fid, amt
            if type(pair) == "table" then
                fid = pair.factionID or pair[1]
                amt = pair.amount or pair[2] or 0
            end
            if type(fid) == "number" and fid > 0 then
                local e = ensureFaction(fid)
                if e and amt > 0 then
                    e.questCount = e.questCount + 1
                    if isRep then e.repeatableCount = e.repeatableCount + 1 end
                    e.totalRep = e.totalRep + amt
                    e._samples = e._samples or {}
                    if #e._samples < 12 then
                        e._samples[#e._samples + 1] = {
                            questID = qID,
                            name = qName or ("Quest " .. tostring(qID)),
                            amount = amt,
                            isRepeatable = isRep == true,
                        }
                    end
                end
            end
        end
    end

    if graph and type(graph.quests) == "table" then
        for qID, q in pairs(graph.quests) do
            if type(q) == "table" then
                processQuest(
                    qID, q.name or q.n, q.reqFaction or q.fc, q.isRepeatable == true,
                    q.rewardRep or q.rr,
                    (q.minRep and q.minRep.factionID) or (type(q.mr) == "table" and q.mr[1]) or nil,
                    (q.finisherMinRep and q.finisherMinRep.factionID) or (type(q.fmr) == "table" and q.fmr[1]) or nil
                )
            end
        end
    end
    if ds and type(ds.quests) == "table" then
        for qID, raw in pairs(ds.quests) do
            if type(raw) == "table" and (raw.rr or raw.mr or raw.fmr) then
                processQuest(
                    qID, raw.n, raw.fc, raw.rp == true, raw.rr,
                    (type(raw.mr) == "table" and raw.mr[1]) or nil,
                    (type(raw.fmr) == "table" and raw.fmr[1]) or nil
                )
            end
        end
    end

    local options = {}
    for fid, e in pairs(byID) do
        local isMetaHeader = (fid == 469 or fid == 67)
        if not (isMetaHeader and e.questCount == 0 and not liveReps[fid]) then
            if e._samples then
                table.sort(e._samples, function(a, b)
                    if a.amount ~= b.amount then return a.amount > b.amount end
                    return a.questID < b.questID
                end)
                for i = 1, math.min(3, #e._samples) do
                    e.sampleQuests[i] = e._samples[i]
                end
                e._samples = nil
            end
            if (not onlyWithQuests) or e.questCount > 0 or e.isSelected then
                options[#options + 1] = e
            end
        end
    end

    table.sort(options, function(a, b)
        if a.isSelected ~= b.isSelected then return a.isSelected end
        local aHas = (a.questCount or 0) > 0
        local bHas = (b.questCount or 0) > 0
        if aHas ~= bHas then return aHas end
        if a.totalRep ~= b.totalRep then return a.totalRep > b.totalRep end
        if a.questCount ~= b.questCount then return a.questCount > b.questCount end
        local an, bn = tostring(a.name or ""), tostring(b.name or "")
        if an ~= bn then return an < bn end
        return a.factionID < b.factionID
    end)

    return options, {
        selectedFactionID = selectedRepID,
        totalCount = #options,
    }
end
