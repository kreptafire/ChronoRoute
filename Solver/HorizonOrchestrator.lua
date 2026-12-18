-- Tier-1 Strategic Horizon Orchestrator: macro chapter continuity, initiation barriers,
-- and stateful multi-segment transit arc commitment across teleports, boats, and reloads.
local _, CR = ...
CR = CR or _G.ChronoRoute

local HorizonOrchestrator = {}
CR.Solver.HorizonOrchestrator = HorizonOrchestrator

HorizonOrchestrator.CROSS_CONTINENT_INITIATION_SEC = 180
HorizonOrchestrator.MULTI_SEGMENT_TRANSIT_INITIATION_SEC = 75
HorizonOrchestrator.CHAPTER_COMMIT_BONUS_MULT = 1.22
HorizonOrchestrator.CHAPTER_SWITCH_MARGIN_SAME_CONT = 1.35
HorizonOrchestrator.CHAPTER_SWITCH_MARGIN_CROSS_CONT = 1.65
HorizonOrchestrator.HEARTH_REVERSAL_SWITCH_PENALTY_SEC = 300
HorizonOrchestrator.EN_ROUTE_MAX_DETOUR_SEC = 30
HorizonOrchestrator.EN_ROUTE_MAX_LEG_SEC = 45

local LONG_TRANSPORT_MODES = {
    hearth = true,
    spell = true,
    teleport = true,
    teleport_moonglade = true,
    item_teleport = true,
    portal = true,
    boat = true,
    zeppelin = true,
    tram = true,
}

local LONG_JUMP_TOKEN_PREFIXES = {
    "spell:",
    "item_teleport:",
    "boat:",
    "zeppelin:",
    "tram:",
    "portal:",
}

--- Returns true when a travel leg or mode represents a discrete long-jump transport rather than ground/taxi.
function HorizonOrchestrator:IsLongTransportMode(mode)
    return LONG_TRANSPORT_MODES[mode] == true
end

local function HasLongJumpToken(tokens)
    if type(tokens) ~= "table" then return false end
    for _, tok in ipairs(tokens) do
        if type(tok) == "string" then
            for _, prefix in ipairs(LONG_JUMP_TOKEN_PREFIXES) do
                if tok:sub(1, #prefix) == prefix then
                    return true
                end
            end
        end
    end
    return false
end

local function CopyBoolSet(src)
    local out = {}
    if type(src) == "table" then
        for k, v in pairs(src) do
            if v then out[k] = true end
        end
    end
    return out
end

--- Deep-clones a multi-segment transit arc commitment for plan transfer and SavedVariables persistence.
function HorizonOrchestrator:CloneTransitArc(arc)
    if type(arc) ~= "table" or not arc.targetNodeID then
        return nil
    end
    local tokCopy = {}
    if type(arc.transportTokens) == "table" then
        for i, tok in ipairs(arc.transportTokens) do
            tokCopy[i] = tok
        end
    end
    return {
        targetNodeID = arc.targetNodeID,
        targetQuestID = arc.targetQuestID,
        targetMapID = arc.targetMapID,
        targetInstanceID = arc.targetInstanceID,
        originMapID = arc.originMapID,
        originInstanceID = arc.originInstanceID,
        initialTotalSec = arc.initialTotalSec or 0,
        initialLegCount = arc.initialLegCount or #tokCopy,
        transitEngaged = arc.transitEngaged == true,
        legsCompleted = arc.legsCompleted or 0,
        transportTokens = tokCopy,
        waypointMaps = CopyBoolSet(arc.waypointMaps),
        waypointInstances = CopyBoolSet(arc.waypointInstances),
    }
end

--- Clones a Tier-1 macro chapter summary for plan transfer and persistence.
function HorizonOrchestrator:CloneChapter(ch)
    if type(ch) ~= "table" or ch.uiMapID == nil then
        return nil
    end
    return {
        uiMapID = ch.uiMapID,
        instanceID = ch.instanceID,
        score = ch.score or ch.bestScore or 0,
        bestScore = ch.bestScore or ch.score or 0,
        clusterCount = ch.clusterCount or 0,
        hasTurnin = ch.hasTurnin == true,
        startedAt = ch.startedAt or 0,
    }
end

--- Computes startup overhead (seconds) added to denominator before initiating cross-continent or multi-leg arcs.
function HorizonOrchestrator:GetInitiationOverhead(fromPos, cluster, travelMode, curZoneClusterCount, hasCriticalClass, hasMajorProf, logPressure, turninCount, mode, preset)
    if mode ~= "auto" or preset == "turnins" or hasCriticalClass or hasMajorProf or not fromPos or not cluster then
        return 0
    end
    if logPressure and (turninCount or 0) > 0 then
        return 0
    end
    local fromInst = fromPos.instanceID or 1
    local clustInst = cluster.instanceID or 1
    if fromInst ~= clustInst and (curZoneClusterCount or 0) >= 1 then
        return self.CROSS_CONTINENT_INITIATION_SEC or 180
    end
    if (curZoneClusterCount or 0) >= 2
        and fromPos.uiMapID and cluster.uiMapID and fromPos.uiMapID ~= cluster.uiMapID
        and (travelMode == "boat" or travelMode == "zeppelin" or travelMode == "portal"
            or travelMode == "spell" or travelMode == "item_teleport" or travelMode == "tram")
    then
        return self.MULTI_SEGMENT_TRANSIT_INITIATION_SEC or 75
    end
    return 0
end

local function ClusterHasTurninOrCritical(c, collapsed, snapshot, cqp, cqpEnabled, pLevel)
    local hasTurnin = false
    local hasCritical = false
    for _, n in ipairs((c and c.nodes) or {}) do
        if n.kind == "turnin" and not n.isInteriorFinisher and not n.isMissingFinisher then
            hasTurnin = true
        end
        if cqpEnabled and n.questID and c.quests and c.quests[n.questID] then
            local isAct = snapshot and snapshot.activeQuests and snapshot.activeQuests[n.questID] ~= nil
            if cqp:EvaluateTiming(c.quests[n.questID], pLevel, isAct, n.questID) == "active_critical" then
                hasCritical = true
            end
        end
    end
    return hasTurnin, hasCritical
end

--- Groups ranked macro clusters into zone chapters and maintains chapter commitment across minor fluctuations.
function HorizonOrchestrator:BuildHorizonChapters(scoredEntries, prevPlan, fromPos, snapshot, config, collapsed, opts)
    if type(scoredEntries) ~= "table" or #scoredEntries == 0 then
        return nil, nil, false
    end
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    local cqpEnabled = cqp and cqp:IsEnabled(config) or false
    local pLevel = (snapshot and snapshot.level) or 1

    local byZone = {}
    local list = {}
    for _, entry in ipairs(scoredEntries) do
        local c = entry and entry.cluster
        local mapID = c and c.uiMapID
        if mapID ~= nil then
            local inst = c.instanceID or (fromPos and fromPos.instanceID) or 1
            local key = tostring(inst) .. ":" .. tostring(mapID)
            local ch = byZone[key]
            local hasT, hasCrit = ClusterHasTurninOrCritical(c, collapsed, snapshot, cqp, cqpEnabled, pLevel)
            if not ch then
                ch = {
                    uiMapID = mapID,
                    instanceID = inst,
                    score = entry.score or 0,
                    bestScore = entry.score or 0,
                    totalScore = entry.score or 0,
                    clusterCount = 1,
                    hasTurnin = hasT,
                    hasCritical = hasCrit,
                }
                byZone[key] = ch
                list[#list + 1] = ch
            else
                if (entry.score or 0) > ch.bestScore then
                    ch.bestScore = entry.score or 0
                    ch.score = ch.bestScore
                end
                ch.totalScore = ch.totalScore + (entry.score or 0)
                ch.clusterCount = ch.clusterCount + 1
                if hasT then ch.hasTurnin = true end
                if hasCrit then ch.hasCritical = true end
            end
        end
    end

    if #list == 0 then
        return nil, nil, false
    end

    table.sort(list, function(a, b)
        if math.abs(a.bestScore - b.bestScore) > 1e-6 then
            return a.bestScore > b.bestScore
        end
        if a.clusterCount ~= b.clusterCount then
            return a.clusterCount > b.clusterCount
        end
        return (a.uiMapID or 0) < (b.uiMapID or 0)
    end)

    local top = list[1]
    local prevCh = prevPlan and prevPlan.activeChapter
    local forceReplan = opts and opts.forceReplan == true
    local active = top
    local retained = false

    if not forceReplan and prevCh and prevCh.uiMapID ~= nil and top then
        local prevInst = prevCh.instanceID or (fromPos and fromPos.instanceID) or 1
        local prevCur = byZone[tostring(prevInst) .. ":" .. tostring(prevCh.uiMapID)]
        if prevCur then
            if top.uiMapID == prevCur.uiMapID and top.instanceID == prevCur.instanceID then
                active = prevCur
                retained = true
            elseif not top.hasCritical then
                local sameCont = (top.instanceID or 1) == (prevCur.instanceID or 1)
                local margin = sameCont
                    and (self.CHAPTER_SWITCH_MARGIN_SAME_CONT or 1.35)
                    or (self.CHAPTER_SWITCH_MARGIN_CROSS_CONT or 1.65)
                if prevCur.bestScore > 0 and top.bestScore < (prevCur.bestScore * margin) then
                    active = prevCur
                    retained = true
                end
            end
        end
    end

    local now = (_G.GetTime and _G.GetTime()) or (prevCh and prevCh.startedAt) or 0
    local activeOut = self:CloneChapter(active)
    if activeOut then
        activeOut.startedAt = (retained and prevCh and prevCh.startedAt) or now
    end

    local chapters = {}
    for i = 1, math.min(3, #list) do
        chapters[i] = self:CloneChapter(list[i])
    end

    return activeOut, chapters, retained
end

local function CollectWaypointTopology(journey, targetLoc, fallbackInst)
    local maps, insts = {}, {}
    local function addLoc(loc)
        if type(loc) ~= "table" then return end
        if loc.uiMapID ~= nil then
            maps[loc.uiMapID] = true
        end
        if loc.instanceID ~= nil then
            insts[loc.instanceID] = true
        elseif fallbackInst ~= nil then
            insts[fallbackInst] = true
        end
    end
    for _, lg in ipairs((journey and journey.legs) or {}) do
        if lg then
            addLoc(lg.from)
            addLoc(lg.to)
            addLoc(lg.originNode)
            addLoc(lg.destNode)
            addLoc(lg.flightNode)
        end
    end
    addLoc(targetLoc)
    return maps, insts
end

--- Tracks and updates multi-segment transit arc commitment on plan dispatch.
function HorizonOrchestrator:UpdateTransitArc(plan, first, targetLoc, snapshot, journey, oracle)
    if type(plan) ~= "table" or not first or not first.id then
        return nil
    end
    local prevArc = plan.activeJourneyCommitment
    local nodes = plan.orderedNodes or {}
    if prevArc and prevArc.targetNodeID and prevArc.targetNodeID ~= first.id then
        for i = 2, math.min(3, #nodes) do
            if nodes[i] and nodes[i].id == prevArc.targetNodeID then
                -- Keep committed arc intact while a strictly en-route stop runs ahead of it.
                return prevArc
            end
        end
    end

    local tokens = (oracle and oracle.GetJourneyTransportTokens and oracle:GetJourneyTransportTokens(journey)) or {}
    local curPos = snapshot and snapshot.position
    local curMapID = curPos and curPos.uiMapID
    local curInst = (curPos and curPos.instanceID) or 1
    local tMap = targetLoc and targetLoc.uiMapID
    local tInst = (targetLoc and targetLoc.instanceID) or curInst
    local waypointMaps, waypointInstances = CollectWaypointTopology(journey, targetLoc, curInst)
    local longJump = HasLongJumpToken(tokens)
    local jSec = (journey and journey.seconds) or 0
    local isMultiSegment = (tInst ~= curInst) or (#tokens >= 2) or (longJump and jSec >= 60)

    if prevArc and prevArc.targetNodeID == first.id then
        if #tokens == 0 and (not tMap or (curMapID == tMap and curInst == tInst)) then
            plan.activeJourneyCommitment = nil
            return nil
        end
        local tokenProgressed = false
        if type(prevArc.transportTokens) == "table" and #tokens < #prevArc.transportTokens
            and oracle and oracle.IsTokenSuffix
        then
            tokenProgressed = oracle:IsTokenSuffix(tokens, prevArc.transportTokens)
        end
        local zoneProgressed = (curMapID ~= nil and prevArc.originMapID ~= nil
            and curMapID ~= prevArc.originMapID
            and prevArc.waypointMaps and prevArc.waypointMaps[curMapID] == true)
        local instProgressed = (prevArc.originInstanceID ~= nil and curInst ~= prevArc.originInstanceID
            and prevArc.waypointInstances and prevArc.waypointInstances[curInst] == true)

        prevArc.waypointMaps = prevArc.waypointMaps or {}
        for m in pairs(waypointMaps) do prevArc.waypointMaps[m] = true end
        prevArc.waypointInstances = prevArc.waypointInstances or {}
        for inst in pairs(waypointInstances) do prevArc.waypointInstances[inst] = true end
        prevArc.transportTokens = tokens
        if tMap then prevArc.targetMapID = tMap end
        if tInst then prevArc.targetInstanceID = tInst end

        if tokenProgressed or zoneProgressed or instProgressed then
            prevArc.transitEngaged = true
            local deltaLegs = math.max(1, (prevArc.initialLegCount or #tokens) - #tokens)
            prevArc.legsCompleted = math.max(prevArc.legsCompleted or 0, deltaLegs)
        end
        return prevArc
    elseif isMultiSegment then
        local arc = {
            targetNodeID = first.id,
            targetQuestID = first.questID,
            targetMapID = tMap,
            targetInstanceID = tInst,
            originMapID = curMapID,
            originInstanceID = curInst,
            initialTotalSec = jSec,
            initialLegCount = #tokens,
            transportTokens = tokens,
            waypointMaps = waypointMaps,
            waypointInstances = waypointInstances,
            transitEngaged = false,
            legsCompleted = 0,
        }
        plan.activeJourneyCommitment = arc
        return arc
    end

    plan.activeJourneyCommitment = nil
    return nil
end

--- Evaluates whether prevPlan holds a valid active (and possibly engaged) multi-segment journey to head.
function HorizonOrchestrator:EvaluateCommittedArc(prevPlan, head, headLoc, headTravel, headMode, freshLoc, snapshot)
    local prevArc = prevPlan and prevPlan.activeJourneyCommitment
    if type(prevArc) ~= "table" or not head or not head.id or prevArc.targetNodeID ~= head.id then
        return false, false, 0, nil
    end
    local curPos = snapshot and snapshot.position
    if not curPos then
        return false, false, 0, nil
    end
    local curMapID = curPos.uiMapID
    local curInst = curPos.instanceID or 1
    local hMap = (headLoc and headLoc.uiMapID) or prevArc.targetMapID
    local hInst = (headLoc and headLoc.instanceID) or prevArc.targetInstanceID or curInst

    if hMap and curMapID == hMap and curInst == hInst
        and (headTravel or 0) < 45 and not self:IsLongTransportMode(headMode)
    then
        return false, false, 0, nil
    end

    if prevArc.originInstanceID and curInst ~= prevArc.originInstanceID and curInst ~= hInst
        and not (prevArc.waypointInstances and prevArc.waypointInstances[curInst])
        and freshLoc and (freshLoc.instanceID or 1) == curInst
    then
        return false, false, 0, nil
    end

    local enteredWaypointMap = (curMapID ~= nil and prevArc.originMapID ~= nil
        and curMapID ~= prevArc.originMapID
        and prevArc.waypointMaps and prevArc.waypointMaps[curMapID] == true)
    local enteredWaypointInst = (prevArc.originInstanceID ~= nil and curInst ~= prevArc.originInstanceID
        and prevArc.waypointInstances and prevArc.waypointInstances[curInst] == true)
    local isEngaged = (prevArc.transitEngaged == true)
        or enteredWaypointMap
        or enteredWaypointInst
        or (snapshot.onTaxi == true)

    local updatedArc = self:CloneTransitArc(prevArc)
    if updatedArc and isEngaged then
        updatedArc.transitEngaged = true
        updatedArc.legsCompleted = math.max(updatedArc.legsCompleted or 0, 1)
    end
    local completedLegs = (updatedArc and updatedArc.legsCompleted) or (isEngaged and 1 or 0)
    local elapsedSaving = math.max(0, (prevArc.initialTotalSec or 0) - (headTravel or 0))
    local sunkSec = math.max(90, completedLegs * 120, elapsedSaving)
    return true, isEngaged, sunkSec, updatedArc
end

--- Allows mid-journey interruption ONLY for strictly same-zone ground stops along the transit corridor.
function HorizonOrchestrator:CanInterruptWithEnRoute(insLoc, legASec, legAMode, detourSec, snapshot)
    local curPos = snapshot and snapshot.position
    if not insLoc or not curPos or insLoc.uiMapID == nil or curPos.uiMapID == nil then
        return false
    end
    if insLoc.uiMapID ~= curPos.uiMapID or (insLoc.instanceID or 1) ~= (curPos.instanceID or 1) then
        return false
    end
    if self:IsLongTransportMode(legAMode) or legAMode == "taxi" then
        return false
    end
    if (legASec or math.huge) > (self.EN_ROUTE_MAX_LEG_SEC or 45) then
        return false
    end
    if (detourSec or math.huge) > (self.EN_ROUTE_MAX_DETOUR_SEC or 30) then
        return false
    end
    return true
end

--- Explicitly clears any committed multi-segment transit arc (e.g., on user Skip).
function HorizonOrchestrator:ReleaseArc(plan, oracle)
    if type(plan) == "table" then
        plan.activeJourneyCommitment = nil
    end
    if type(oracle) == "table" then
        oracle._committedJourney = nil
    end
end
