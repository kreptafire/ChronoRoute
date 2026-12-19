-- Runtime zero-allocation Residual-Linear + MLP regret scorer & /cr why explainer.
local _, CR = ...
CR = CR or _G.ChronoRoute

local NeuralScorer = {}
CR.Solver.NeuralScorer = NeuralScorer

local _x = {}
local _h1 = {}
local _h2 = {}
local _abx = {}

for i = 1, 32 do _h1[i] = 0 end
for i = 1, 16 do _h2[i] = 0 end
for i = 1, 28 do _x[i] = 0; _abx[i] = 0 end

-- Preallocated scratch buffers for Macro Cluster Neural Scorer (26 -> 32 -> 16 -> 1)
local _mx = {}
local _mh1 = {}
local _mh2 = {}
local _mabx = {}
for i = 1, 32 do _mh1[i] = 0 end
for i = 1, 16 do _mh2[i] = 0 end
for i = 1, 26 do _mx[i] = 0; _mabx[i] = 0 end

local MACRO_HUMAN_LABELS = {
    "Cluster travel time",
    "Cluster work time",
    "XP/sec efficiency",
    "Downstream chain XP",
    "Cluster quest density",
    "Ready turn-ins",
    "Active work in cluster",
    "Local co-progress loops",
    "Same-zone continuity",
    "Flight / boat / transport",
    "Hearthstone shortcut",
    "Discovers new Flight Path",
    "Corridor follow-up XP/sec",
    "Level bracket delta",
    "XP decay urgency",
    "Quest log slot pressure",
    "Class quest / trainer urgency",
    "Profession / L40 mount economy",
    "Reputation / dungeon synergy",
    "Mode: Gold / Profession",
    "Mode: Dungeon",
    "Mode: Completionist / Rep",
    "Cross-continent transit",
    "Active horizon chapter",
    "Current-zone remaining quests",
    "Stranded active quests in zone",
}

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local HUMAN_FEATURE_LABELS = {
    "Travel time",
    "Ground walk distance",
    "Extra travel over closest step",
    "Quest pickup (!)",
    "Quest objective",
    "Quest turn-in (?)",
    "Hearthstone shortcut",
    "Flight / transport leg",
    "Remaining objective work",
    "Quest completion progress",
    "Underfoot (<65y)",
    "Local hub proximity (<195y)",
    "Local hub pickup sweep",
    "Remaining hub pickups",
    "Same-hub clustered NPCs (<85y)",
    "Shared-mob/item synergy save",
    "Double-farm risk (unpicked '!')",
    "Premature hub return penalty",
    "Chain quests unlocked",
    "Unlocked follow-up synergy",
    "In-area active objective focus",
    "Mid-range active objective",
    "Quest log slot pressure",
    "XP efficiency",
    "Green/grey XP decay urgency",
    "Intra-zone Hearthstone block",
    "Class/profession urgency",
    "Local active work nearby",
}

function NeuralScorer:IsEnabled(config)
    local mw = CR.ModelWeights
    if type(mw) ~= "table" or type(mw.wLin) ~= "table" or type(mw.W1) ~= "table" then
        return false
    end
    local policy = (config and config.solverPolicy)
        or (CR.Config and CR.Config.Get and CR.Config:Get("solverPolicy"))
        or "neural"
    return policy ~= "classic"
end

function NeuralScorer:ExtractFeatures(ctx, out)
    out = out or _x
    local travelSec = ctx.travelSec or 0
    local walkSec = ctx.walkSec or travelSec
    local minExecTravel = ctx.minExecTravelSec or travelSec
    local kind = ctx.kind
    local mode = ctx.mode or "walk"
    local dCur = ctx.distCurYards or math.huge
    local remWork = ctx.remWorkSec or 0
    local progress = ctx.questProgress or 0
    local hubSweepR = 195
    local remInitHub = ctx.remInitHubPickups or 0
    local dInit = ctx.distInitYards or math.huge
    local hasRemInitHub = remInitHub > 0
    local inInitHubSweep = (hasRemInitHub and kind == "pickup" and dInit <= hubSweepR and travelSec <= 24) and 1 or 0
    local hubProx = (dCur < math.huge) and clamp(1 - dCur / hubSweepR, 0, 1) or 0

    local freeSlots = ctx.freeSlots
    local slotP = 0
    if type(freeSlots) == "number" and freeSlots < 6 then
        slotP = clamp((6 - freeSlots) / 6, 0, 1)
    end

    out[1]  = clamp(travelSec / 60, 0, 5)
    out[2]  = clamp(walkSec / 60, 0, 5)
    out[3]  = clamp((travelSec - minExecTravel) / 60, 0, 5)
    out[4]  = (kind == "pickup") and 1 or 0
    out[5]  = (kind == "objective") and 1 or 0
    out[6]  = (kind == "turnin") and 1 or 0
    out[7]  = (mode == "hearth") and 1 or 0
    out[8]  = (mode ~= "walk" and mode ~= "hearth") and 1 or 0
    out[9]  = clamp(remWork / 60, 0, 2.5)
    out[10] = clamp(progress, 0, 1)
    out[11] = (dCur <= 65) and 1 or 0
    out[12] = hubProx
    out[13] = inInitHubSweep
    out[14] = hasRemInitHub and clamp(remInitHub / 5, 0, 1) or 0
    out[15] = clamp((ctx.sameHubNeighbors85y or 0) / 5, 0, 1)
    out[16] = clamp((ctx.pickupOverlapSaveSec or 0) / 60, 0, 1.5)
    out[17] = clamp((ctx.doubleFarmRiskSec or 0) / 60, 0, 1.5)
    out[18] = clamp((ctx.holdbackPenaltySec or 0) / 60, 0, 2.5)
    out[19] = clamp((ctx.newlyUnlockedCount or 0) / 4, 0, 1)
    out[20] = clamp((ctx.unlockSynergySec or 0) / 60, 0, 1.5)
    out[21] = ctx.activeNearFocus and 1 or 0
    out[22] = ctx.activeMidFocus and 1 or 0
    out[23] = slotP
    out[24] = clamp(ctx.xpEfficiencyRatio or 1.0, 0, 2)
    out[25] = clamp(ctx.decayUrgency or 0, 0, 1)
    out[26] = ctx.intraZoneHearthBlocked and 1 or 0
    out[27] = clamp(ctx.classUrgency or 0, 0, 1)
    out[28] = ctx.hasLocalActiveWork and 1 or 0
    return out
end

local function EnsureTransposedWeights(mw, nf, h1d, h2d)
    if mw._W1TRef == mw.W1 and mw._W2TRef == mw.W2 and mw._W1T and mw._W2T then
        return mw._W1T, mw._W2T
    end
    local W1, W2 = mw.W1, mw.W2
    local W1T, W2T = {}, {}
    for i = 1, nf do
        local base = (i - 1) * h1d
        for j = 1, h1d do
            W1T[base + j] = W1[(j - 1) * nf + i] or 0
        end
    end
    for j = 1, h1d do
        local base = (j - 1) * h2d
        for k = 1, h2d do
            W2T[base + k] = W2[(k - 1) * h1d + j] or 0
        end
    end
    mw._W1T = W1T
    mw._W2T = W2T
    mw._W1TRef = W1
    mw._W2TRef = W2
    return W1T, W2T
end

function NeuralScorer:Forward(feat)
    local mw = CR.ModelWeights
    if not mw then return 0 end
    local nf = mw.nFeatures or 28
    local h1d = mw.h1Dim or 32
    local h2d = mw.h2Dim or 16
    local wLin = mw.wLin
    local b1, b2 = mw.b1, mw.b2
    local W3, b3 = mw.W3, mw.b3 or 0
    local W1T, W2T = EnsureTransposedWeights(mw, nf, h1d, h2d)

    for j = 1, h1d do
        _h1[j] = b1[j] or 0
    end

    local lin = 0
    for i = 1, nf do
        local xi = feat[i]
        if xi and xi ~= 0 then
            lin = lin + (wLin[i] or 0) * xi
            local base = (i - 1) * h1d
            for j = 1, h1d do
                _h1[j] = _h1[j] + W1T[base + j] * xi
            end
        end
    end

    for k = 1, h2d do
        _h2[k] = b2[k] or 0
    end

    for j = 1, h1d do
        local hj = _h1[j]
        if hj > 0 then
            local base = (j - 1) * h2d
            for k = 1, h2d do
                _h2[k] = _h2[k] + W2T[base + k] * hj
            end
        end
    end

    local mlp = b3
    for k = 1, h2d do
        local hk = _h2[k]
        if hk > 0 then
            mlp = mlp + (W3[k] or 0) * hk
        end
    end
    return lin + mlp
end

function NeuralScorer:ScoreCandidate(ctx)
    self:ExtractFeatures(ctx, _x)
    return self:Forward(_x)
end

function NeuralScorer:IsMacroEnabled(config)
    if not self:IsEnabled(config) then return false end
    local mac = CR.ModelWeights and CR.ModelWeights.macro
    return type(mac) == "table" and type(mac.wLin) == "table" and type(mac.W1) == "table"
end

function NeuralScorer:ExtractMacroFeatures(ctx, out)
    out = out or _mx
    local pLevel = math.max(1, ctx.playerLevel or 1)
    local baselineXPS = math.max(15, pLevel * 1.4)
    local freeSlots = ctx.freeSlots
    local slotP = 0
    if type(freeSlots) == "number" and freeSlots < 6 then
        slotP = clamp((6 - freeSlots) / 6, 0, 1)
    end
    local travelMode = ctx.travelMode or "walk"
    out[1]  = clamp((ctx.travelSec or 0) / 180, 0, 4)
    out[2]  = clamp((ctx.workSec or 0) / 300, 0, 4)
    out[3]  = clamp((ctx.rawXPS or 0) / baselineXPS, 0, 3)
    out[4]  = clamp((ctx.downstreamXP or 0) / math.max(1000, pLevel * 400), 0, 3)
    out[5]  = clamp((ctx.questCount or 1) / 6, 0, 1.5)
    out[6]  = clamp((ctx.turninCount or 0) / 4, 0, 1.5)
    out[7]  = ctx.hasActiveWork and 1 or 0
    out[8]  = clamp((ctx.localLoopCount or 0) / 4, 0, 1)
    out[9]  = ctx.sameZone and 1 or 0
    out[10] = (travelMode ~= "walk" and travelMode ~= "hearth") and 1 or 0
    out[11] = (travelMode == "hearth") and 1 or 0
    out[12] = ctx.discoversNewFP and 1 or 0
    out[13] = clamp((ctx.bestNeighborXPS or 0) / baselineXPS, 0, 2.5)
    out[14] = clamp(((ctx.avgQuestLevel or pLevel) - pLevel) / 5, -1, 1)
    out[15] = clamp(ctx.decayUrgency or 0, 0, 1)
    out[16] = slotP
    out[17] = clamp(ctx.classOrTrainerUrgency or 0, 0, 1)
    out[18] = clamp(ctx.profOrMountEcon or 0, 0, 1)
    out[19] = clamp(ctx.repOrDungeonSynergy or 0, 0, 1)
    out[20] = ctx.modeIsGoldOrProf and 1 or 0
    out[21] = ctx.modeIsDungeon and 1 or 0
    out[22] = ctx.modeIsCompletionistOrRep and 1 or 0
    out[23] = ctx.isCrossContinent and 1 or 0
    out[24] = ctx.inActiveChapter and 1 or 0
    out[25] = clamp((ctx.curZoneElig or 0) / 8, 0, 1.5)
    out[26] = clamp((ctx.activeInCurZone or 0) / 4, 0, 1.5)
    return out
end

function NeuralScorer:ForwardMacro(feat)
    local mac = CR.ModelWeights and CR.ModelWeights.macro
    if not mac then return 0 end
    local nf = mac.nFeatures or 16
    local h1d = mac.h1Dim or 24
    local h2d = mac.h2Dim or 0
    local wLin = mac.wLin
    local W1, b1 = mac.W1, mac.b1
    local W2, b2 = mac.W2, mac.b2 or 0

    local lin = 0
    for i = 1, nf do
        lin = lin + (wLin[i] or 0) * (feat[i] or 0)
    end
    for j = 1, h1d do
        local s = b1[j] or 0
        local off = (j - 1) * nf
        for i = 1, nf do
            s = s + (W1[off + i] or 0) * (feat[i] or 0)
        end
        _mh1[j] = (s > 0) and s or 0
    end
    if h2d > 0 and type(mac.W3) == "table" and type(W2) == "table" and type(b2) == "table" then
        for k = 1, h2d do
            local s = b2[k] or 0
            local off = (k - 1) * h1d
            for j = 1, h1d do
                s = s + (W2[off + j] or 0) * _mh1[j]
            end
            _mh2[k] = (s > 0) and s or 0
        end
        local W3, b3 = mac.W3, mac.b3 or 0
        local mlp = b3
        for k = 1, h2d do
            mlp = mlp + (W3[k] or 0) * _mh2[k]
        end
        return lin + mlp
    end
    local mlp = b2
    for j = 1, h1d do
        mlp = mlp + (W2[j] or 0) * _mh1[j]
    end
    return lin + mlp
end

function NeuralScorer:ScoreMacroCluster(ctx)
    self:ExtractMacroFeatures(ctx, _mx)
    return self:ForwardMacro(_mx)
end

function NeuralScorer:ExplainMacroClusters(clusters, fromPos, snapshot, config, oracle, collapsed)
    if type(clusters) ~= "table" or #clusters == 0 or not self:IsMacroEnabled(config) then
        return {}
    end
    local pLevel = (snapshot and snapshot.level) or 1
    local freeSlots = snapshot and snapshot.freeLogSlots
    if freeSlots == nil and snapshot and snapshot.questLogCap then
        freeSlots = math.max(0, (snapshot.questLogCap or 40) - (snapshot.questLogCount or 0))
    end
    local scoring = CR.Solver and CR.Solver.Scoring
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local rawPreset = (config and config.autoPreset) or "leveling"
    local isMaxLevel = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(snapshot) == true) or false
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local useGoldLabels = isMaxLevel or (preset == "gold")
    local GOLD_MACRO_LABELS = {
        ["XP/sec efficiency"] = "Gold/sec efficiency",
        ["Downstream chain XP"] = "Downstream chain gold",
        ["Corridor follow-up XP/sec"] = "Corridor follow-up Gold/sec",
        ["XP decay urgency"] = "Level urgency",
    }
    local fromInst = (fromPos and fromPos.instanceID) or 1
    local actCh = (config and config.stabilize and config.stabilize.prevPlan and config.stabilize.prevPlan.activeChapter)
        or (CR.currentPlan and CR.currentPlan.activeChapter)
    local actChMap = (actCh and actCh.uiMapID) or (fromPos and fromPos.uiMapID)
    local curZoneElig, activeInCurZone = 0, 0
    if fromPos and fromPos.uiMapID then
        local seenZQ = {}
        for _, cl in ipairs(clusters) do
            if cl and cl.uiMapID == fromPos.uiMapID then
                for qID in pairs(cl.quests or {}) do
                    if not seenZQ[qID] then
                        seenZQ[qID] = true
                        curZoneElig = curZoneElig + 1
                    end
                end
            end
        end
        for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
            if seenZQ[qID]
                or (collapsed and collapsed.graph and collapsed.graph.quests and collapsed.graph.quests[qID]
                    and collapsed.graph.quests[qID].zoneMapID == fromPos.uiMapID)
            then
                activeInCurZone = activeInCurZone + 1
            end
        end
    end
    local out = {}
    local limit = math.min(6, #clusters)
    for idx = 1, limit do
        local c = clusters[idx]
        if c then
            local travelSec, travelMode = 0, "walk"
            if oracle and fromPos then
                travelSec, travelMode = oracle:EstimateTravelSeconds(fromPos, c, snapshot)
            end
            local qCount, tCount, rawXP, downXP, sumLvl = 0, 0, 0, 0, 0
            local hasAct = false
            local firstTitle = nil
            for qID, q in pairs(c.quests or {}) do
                qCount = qCount + 1
                firstTitle = firstTitle or q.name
                rawXP = rawXP + ((q.rewardXP and q.rewardXP > 0) and q.rewardXP or (pLevel * 120))
                downXP = downXP + (q.downstreamXP or 0)
                sumLvl = sumLvl + (q.questLevel or q.minLevel or pLevel)
                if snapshot and snapshot.activeQuests and snapshot.activeQuests[qID] then hasAct = true end
            end
            for _, node in ipairs(c.nodes or {}) do
                if node.kind == "turnin" then tCount = tCount + 1 end
            end
            local workSec = c.estimatedWorkSeconds or 45
            local denom = math.max(8, (travelSec or 0) + workSec)
            local baseScore = scoring and scoring:ScoreCluster(c, fromPos, snapshot, config, oracle, collapsed) or ((rawXP + 0.55 * downXP) / denom)
            if baseScore and baseScore >= 0 then
                local discFP = false
                if snapshot and snapshot.knownFlightNodes and net and net.FLIGHT_NODES and c.centroid then
                    for id, fn in pairs(net.FLIGHT_NODES) do
                        if type(id) == "number" and not fn.druidOnly and not snapshot.knownFlightNodes[id]
                            and fn.uiMapID == c.uiMapID and CR.IsFactionCompatible(fn.faction, snapshot.faction)
                        then
                            if net.PlanarDistance and net:PlanarDistance(c.centroid, fn) <= 450 then
                                discFP = true
                                break
                            end
                        end
                    end
                end
                local cInst = c.instanceID or fromInst
                local feat = {}
                self:ExtractMacroFeatures({
                    playerLevel = pLevel,
                    freeSlots = freeSlots or 20,
                    travelSec = travelSec or 0,
                    travelMode = travelMode or "walk",
                    workSec = workSec,
                    rawXPS = (rawXP + 0.55 * downXP) / denom,
                    downstreamXP = downXP,
                    questCount = math.max(1, qCount),
                    turninCount = tCount,
                    hasActiveWork = hasAct,
                    localLoopCount = c.localLoopCount or 0,
                    sameZone = (fromPos and c.uiMapID and fromPos.uiMapID == c.uiMapID) or false,
                    discoversNewFP = discFP,
                    bestNeighborXPS = 0,
                    avgQuestLevel = qCount > 0 and (sumLvl / qCount) or pLevel,
                    decayUrgency = 0,
                    modeIsGoldOrProf = (preset == "gold"),
                    modeIsDungeon = (preset == "dungeons"),
                    modeIsCompletionistOrRep = (preset == "completionist" or preset == "reputation"),
                    isCrossContinent = (fromPos ~= nil and cInst ~= fromInst),
                    inActiveChapter = (actChMap ~= nil and c.uiMapID == actChMap),
                    curZoneElig = curZoneElig,
                    activeInCurZone = activeInCurZone,
                }, feat)
                local macN = (CR.ModelWeights and CR.ModelWeights.macro and CR.ModelWeights.macro.nFeatures) or 16
                local reg = self:ForwardMacro(feat)
                local drivers = {}
                for k = 1, macN do
                    if feat[k] ~= 0 then
                        for j = 1, macN do _mabx[j] = feat[j] end
                        _mabx[k] = 0
                        local delta = reg - self:ForwardMacro(_mabx)
                        if math.abs(delta) >= 0.25 then
                            local rawLbl = MACRO_HUMAN_LABELS[k] or ("m" .. k)
                            drivers[#drivers + 1] = { idx = k, label = (useGoldLabels and GOLD_MACRO_LABELS[rawLbl]) or rawLbl, delta = delta }
                        end
                    end
                end
                table.sort(drivers, function(a, b) return math.abs(a.delta) > math.abs(b.delta) end)
                local zName = (net and net.ZONE_NAMES and c.uiMapID and net.ZONE_NAMES[c.uiMapID]) or ("Zone " .. tostring(c.uiMapID or "?"))
                out[#out + 1] = {
                    id = c.id,
                    label = firstTitle and (zName .. ": " .. firstTitle) or zName,
                    travelSec = travelSec or 0,
                    travelMode = travelMode or "walk",
                    score = baseScore,
                    macroRegret = reg,
                    drivers = drivers,
                }
            end
        end
    end
    table.sort(out, function(a, b) return a.score > b.score end)
    return out
end

local function BestLoc(node, curPos, oracle, snap, graph)
    if not node then return nil end
    if CR.Navigation and CR.Navigation.TravelNetwork and node.locations and node.locations[1] then
        local bestL, bestS = node.locations[1], math.huge
        if #node.locations > 1 and oracle and curPos then
            for _, l in ipairs(node.locations) do
                local s = oracle:EstimateTravelSeconds(curPos, l, snap)
                if s and s < bestS then
                    bestS = s
                    bestL = l
                end
            end
        end
        return bestL
    end
    return node.locations and node.locations[1]
end

local function PlanarYards(a, b)
    if not a or not b then return math.huge end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID and a.mapX and a.mapY and b.mapX and b.mapY then
        local dx = (a.mapX - b.mapX) * 40
        local dy = (a.mapY - b.mapY) * 40
        return math.sqrt(dx * dx + dy * dy)
    end
    if a.x and a.y and b.x and b.y then
        local dx = (a.x - b.x) * ((a.coordSpace == "map") and 40 or 1)
        local dy = (a.y - b.y) * ((a.coordSpace == "map") and 40 or 1)
        return math.sqrt(dx * dx + dy * dy)
    end
    return math.huge
end

function NeuralScorer:ExplainStep(plan, snapshot, oracle)
    if not plan or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes == 0 then
        return nil, "No active route steps."
    end
    local curPos = snapshot and snapshot.position
    local graph = plan.graph
    local collapsed = plan.collapsed
    local rs = CR.Solver and CR.Solver.RouteSolver
    local cm = CR.Solver and CR.Solver.CostModel
    local freeSlots = snapshot and snapshot.freeLogSlots
    if freeSlots == nil and snapshot and snapshot.questLogCap then
        freeSlots = math.max(0, (snapshot.questLogCap or 40) - (snapshot.questLogCount or 0))
    end
    local pLevel = (snapshot and snapshot.level) or 1
    local baseXP = math.max(1000, pLevel * 120)
    local isMaxLevel = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(snapshot) == true) or false
    local planPreset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, plan and plan.preset)) or (plan and plan.preset) or "leveling"
    local useGoldLabels = isMaxLevel or (planPreset == "gold")
    local GOLD_STEP_LABELS = {
        ["XP efficiency"] = "Gold efficiency",
        ["Green/grey XP decay urgency"] = "Level urgency",
    }

    local evals = {}
    local minTravel = math.huge
    local limit = math.min(#plan.orderedNodes, 8)
    for i = 1, limit do
        local n = plan.orderedNodes[i]
        if n and (i == 1 or not rs or not rs.IsNodeExecutableNow or rs:IsNodeExecutableNow(n, graph, snapshot, collapsed)) then
            local loc = BestLoc(n, curPos, oracle, snapshot, graph)
            local tSec, mode = 0, "walk"
            if oracle and curPos and loc then
                tSec, mode = oracle:EstimateTravelSeconds(curPos, loc, snapshot)
            end
            if tSec < minTravel then minTravel = tSec end
            evals[#evals + 1] = {
                node = n,
                loc = loc,
                travelSec = tSec or 0,
                mode = mode or "walk",
                distYds = PlanarYards(curPos, loc),
            }
        end
    end

    local scored = {}
    for _, ev in ipairs(evals) do
        local n = ev.node
        local rec = n.questID and graph and graph.quests and graph.quests[n.questID]
        local sameHub = 0
        for _, other in ipairs(evals) do
            if other ~= ev and (other.node.kind == "pickup" or other.node.kind == "turnin")
                and PlanarYards(ev.loc, other.loc) <= 85
            then
                sameHub = sameHub + 1
            end
        end
        local ovSave = 0
        if n.kind == "pickup" and rec and rs and rs.ComputePickupObjectiveOverlap then
            for _, other in ipairs(evals) do
                if other.node.kind == "objective" then
                    local okKind, save = rs:ComputePickupObjectiveOverlap(rec, other.node, graph)
                    if okKind and save and save > ovSave then ovSave = save end
                end
            end
        end
        local prog = 0
        if n.kind == "objective" and cm and cm.ComputeNodeProgress then
            local p = cm:ComputeNodeProgress(n, collapsed, snapshot)
            prog = p or 0
        end
        local qLvl = (rec and (rec.questLevel or rec.minLevel)) or pLevel
        local dLvl = qLvl - pLevel
        local feat = {}
        self:ExtractFeatures({
            travelSec = ev.travelSec,
            walkSec = ev.travelSec,
            minExecTravelSec = minTravel,
            kind = n.kind,
            mode = ev.mode,
            distCurYards = ev.distYds,
            remWorkSec = n.estimatedWorkSeconds or 0,
            questProgress = prog,
            remInitHubPickups = (ev.distYds <= 195 and n.kind == "pickup") and 1 or 0,
            distInitYards = ev.distYds,
            sameHubNeighbors85y = sameHub,
            pickupOverlapSaveSec = ovSave,
            newlyUnlockedCount = (n.kind == "turnin" and graph and graph.unlocks and n.questID and #(graph.unlocks[n.questID] or {})) or 0,
            activeNearFocus = (n.kind == "objective" and (ev.distYds <= 155 or ev.travelSec <= 18)),
            freeSlots = freeSlots or 20,
            xpEfficiencyRatio = rec and ((rec.rewardXP or (pLevel * 110)) / baseXP) or 1.0,
            decayUrgency = (dLvl == -5) and 1 or ((dLvl == -4) and 0.5 or 0),
        }, feat)
        local score = self:Forward(feat)

        local drivers = {}
        for k = 1, 28 do
            if feat[k] ~= 0 then
                for j = 1, 28 do _abx[j] = feat[j] end
                _abx[k] = 0
                local delta = score - self:Forward(_abx)
                if math.abs(delta) >= 0.35 then
                    local rawLbl = HUMAN_FEATURE_LABELS[k] or ("f" .. k)
                    drivers[#drivers + 1] = {
                        idx = k,
                        label = (useGoldLabels and GOLD_STEP_LABELS[rawLbl]) or rawLbl,
                        delta = delta,
                    }
                end
            end
        end
        table.sort(drivers, function(a, b) return math.abs(a.delta) > math.abs(b.delta) end)
        scored[#scored + 1] = {
            id = n.id,
            title = (rec and rec.name) or n.title or n.id,
            kind = n.kind,
            travelSec = ev.travelSec,
            score = score,
            drivers = drivers,
        }
    end
    table.sort(scored, function(a, b) return a.score < b.score end)
    return scored
end
