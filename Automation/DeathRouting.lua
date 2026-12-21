-- Dead & Ghost routing optimizer: Release Spirit prompt, Corpse Run vs Spirit Healer evaluation.
local _, CR = ...
CR = CR or _G.ChronoRoute

local DeathRouting = {}
CR.Automation.DeathRouting = DeathRouting

DeathRouting.GHOST_SPEED_CLASSIC_YPS = 8.75
DeathRouting.GHOST_SPEED_RETAIL_YPS = 12.5
DeathRouting.WISP_SPEED_MULT = 1.50
DeathRouting.SICKNESS_PENALTY_CLASSIC_SEC = 630 -- 10 min debuff (-75% stats) + repair cost penalty
DeathRouting.SICKNESS_PENALTY_RETAIL_SEC = 85   -- 1 min debuff + repair cost penalty
DeathRouting.SPIRIT_HEALER_WIN_MARGIN_SEC = 10
DeathRouting.AT_CORPSE_RADIUS_YARDS = 40
DeathRouting.GHOST_QUEST_MAX_DIST_YARDS = 1000

-- NPCs & quest steps that can only be interacted with while in Ghost form (e.g. Tanaris Gaeriyan, BRD Franclorn)
DeathRouting.GHOST_ONLY_NPCS = {
    [9299] = true, -- Gaeriyan (Meet at the Grave / A Grave Situation)
    [8888] = true, -- Franclorn Forgewright (Dark Iron Legacy)
}

DeathRouting.GHOST_REQUIRED_STEPS = {
    [3912] = { turnin = true },                 -- Meet at the Grave -> turn in to Gaeriyan
    [3913] = { pickup = true },                 -- A Grave Situation -> accept from Gaeriyan while still ghost
    [3801] = { pickup = true, turnin = true },  -- Dark Iron Legacy -> accept & turn in to Franclorn
    [3802] = { pickup = true },                 -- Dark Iron Legacy -> accept from Franclorn
}

local MAP_PCT_TO_YARDS = 40

local function ExtractMapCoords(p)
    if type(p) ~= "table" then return nil, nil end
    if type(p.mapX) == "number" and type(p.mapY) == "number" and (p.mapX ~= 0 or p.mapY ~= 0) then
        return p.mapX, p.mapY
    end
    if type(p.x) == "number" and type(p.y) == "number" and (p.x ~= 0 or p.y ~= 0)
        and (p.coordSpace == "map" or (math.abs(p.x) <= 100 and math.abs(p.y) <= 100))
    then
        return p.x, p.y
    end
    return nil, nil
end

local function PlanarDistYards(a, b)
    if not a or not b then return math.huge end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax, ay = ExtractMapCoords(a)
        local bx, by = ExtractMapCoords(b)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
        end
    end
    local aWorld = a.coordSpace ~= "map" and type(a.x) == "number" and type(a.y) == "number"
        and (math.abs(a.x) > 100 or math.abs(a.y) > 100)
    local bWorld = b.coordSpace ~= "map" and type(b.x) == "number" and type(b.y) == "number"
        and (math.abs(b.x) > 100 or math.abs(b.y) > 100)
    if aWorld and bWorld and (a.instanceID or 1) == (b.instanceID or 1) then
        return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        return net:PlanarDistance(a, b)
    end
    return math.huge
end

function DeathRouting:GetGhostSpeedYPS(snapshot)
    local isRetail = snapshot and snapshot.flavor == "retail"
    local base = isRetail and self.GHOST_SPEED_RETAIL_YPS or self.GHOST_SPEED_CLASSIC_YPS
    if snapshot and snapshot.raceFile == "NightElf" then
        base = base * self.WISP_SPEED_MULT
    end
    return base
end

function DeathRouting:GetSpiritHealerPos(snapshot)
    if snapshot and snapshot.graveyardPos then
        return snapshot.graveyardPos
    end
    local pos = snapshot and snapshot.position
    local uiMapID = pos and pos.uiMapID
    local di = _G.C_DeathInfo
    if uiMapID and di and type(di.GetGraveyardsForMap) == "function" then
        local ok, gys = pcall(di.GetGraveyardsForMap, uiMapID)
        if ok and type(gys) == "table" and #gys > 0 then
            local bestPos, bestD = nil, math.huge
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            local instID = (pos and pos.instanceID) or (net and net.GetInstanceForMap and net:GetInstanceForMap(uiMapID)) or 1
            for _, gy in ipairs(gys) do
                if type(gy) == "table" and type(gy.x) == "number" and type(gy.y) == "number" then
                    local mult = (gy.x <= 1 and gy.y <= 1) and 100 or 1
                    local cand = {
                        uiMapID = uiMapID,
                        instanceID = instID,
                        x = gy.x * mult,
                        y = gy.y * mult,
                        mapX = gy.x * mult,
                        mapY = gy.y * mult,
                        coordSpace = "map",
                    }
                    local d = PlanarDistYards(pos, cand)
                    if d < bestD then
                        bestPos, bestD = cand, d
                    end
                end
            end
            if bestPos then
                return bestPos
            end
        end
    end
    return pos
end

local function FirstQuestLocation(plan)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return nil
    end
    for _, node in ipairs(plan.orderedNodes) do
        if node and node.kind ~= "vendor" and node.kind ~= "bind_hearth"
            and node.kind ~= "dead_release" and node.kind ~= "corpse_run" and node.kind ~= "spirit_healer"
        then
            local loc = node.locations and node.locations[1]
            if loc then return loc end
        end
    end
    return nil
end

local function IsCompletedQuest(qID, snapshot)
    if type(qID) ~= "number" or qID <= 0 then return false end
    if snapshot and snapshot.completedQuests and snapshot.completedQuests[qID] ~= nil then
        return snapshot.completedQuests[qID] == true
    end
    if CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.IsQuestCompleted then
        return CR.Compat.QuestAPI:IsQuestCompleted(qID) == true
    end
    return false
end

function DeathRouting:IsGhostRequiredNode(node)
    if type(node) ~= "table" then return false end
    local qSteps = node.questID and self.GHOST_REQUIRED_STEPS[node.questID]
    if qSteps and node.kind and qSteps[node.kind] then
        return true
    end
    for _, loc in ipairs(node.locations or {}) do
        if loc and loc.npcID and self.GHOST_ONLY_NPCS[loc.npcID] then
            return true
        end
    end
    return false
end

function DeathRouting:FindPendingGhostStep(plan, snapshot)
    if type(plan) ~= "table" then return nil end
    local pos = snapshot and snapshot.position
    local activeQuests = (snapshot and snapshot.activeQuests) or {}

    local function isNodeNearby(node)
        local locs = node and node.locations
        if type(locs) ~= "table" or #locs == 0 then return true end
        if not pos then return true end
        for _, loc in ipairs(locs) do
            if (pos.uiMapID and loc.uiMapID and pos.uiMapID == loc.uiMapID)
                or PlanarDistYards(pos, loc) <= self.GHOST_QUEST_MAX_DIST_YARDS
            then
                return true
            end
        end
        return false
    end

    for _, node in ipairs(plan.orderedNodes or {}) do
        if self:IsGhostRequiredNode(node) and isNodeNearby(node) then
            return node
        end
    end

    local graph = plan.graph
    if graph and type(graph.nodes) == "table" then
        local function arePrereqsDone(rec)
            if not rec then return false end
            for _, preID in ipairs(rec.prereqAll or {}) do
                if not IsCompletedQuest(preID, snapshot) then return false end
            end
            local anyList = rec.prereqAny or {}
            if #anyList > 0 then
                local anyOk = false
                for _, preID in ipairs(anyList) do
                    if IsCompletedQuest(preID, snapshot) then
                        anyOk = true
                        break
                    end
                end
                if not anyOk then return false end
            end
            return true
        end

        local keys = {}
        for nid, node in pairs(graph.nodes) do
            if self:IsGhostRequiredNode(node) then
                keys[#keys + 1] = nid
            end
        end
        table.sort(keys)
        for _, nid in ipairs(keys) do
            local node = graph.nodes[nid]
            local qID = node.questID
            if qID and isNodeNearby(node) and not IsCompletedQuest(qID, snapshot) then
                local isActive = activeQuests[qID] ~= nil
                if node.kind == "turnin" and isActive then
                    return node
                elseif node.kind == "pickup" and not isActive then
                    local rec = graph.quests and graph.quests[qID]
                    if arePrereqsDone(rec) then
                        return node
                    end
                end
            end
        end
    end
    return nil
end

function DeathRouting:IsPlayerDeadOrGhost(snapshot)
    if type(snapshot) == "table" and (snapshot.isDeadOrGhost == true or snapshot.isDead == true or snapshot.isGhost == true) then
        return true
    end
    if (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
        or (_G.UnitIsGhost and _G.UnitIsGhost("player") == true)
        or (_G.UnitIsDead and _G.UnitIsDead("player") == true)
    then
        return true
    end
    return false
end

function DeathRouting:IsDeathNode(node)
    local k = type(node) == "table" and node.kind or nil
    return k == "dead_release" or k == "corpse_run" or k == "spirit_healer"
end

function DeathRouting:IsGhostRecoveryLocked(plan, snapshot)
    local head = plan and plan.orderedNodes and plan.orderedNodes[1]
    local isDead = self:IsPlayerDeadOrGhost(snapshot)
    if not isDead and not self:IsDeathNode(head) then
        return false
    end
    if plan and plan.ghostQuestActive == true and self:IsGhostRequiredNode(head) then
        return false
    end
    if plan and self:FindPendingGhostStep(plan, snapshot) ~= nil then
        return false
    end
    return true
end

function DeathRouting:EvaluateDeath(snapshot, plan, oracle)
    if not snapshot or not self:IsPlayerDeadOrGhost(snapshot) then
        return nil, nil
    end
    if not (snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost) then
        local liveGhost = (_G.UnitIsGhost and _G.UnitIsGhost("player") == true) == true
        local liveDead = (_G.UnitIsDead and _G.UnitIsDead("player") == true) == true
        local copy = {}
        for k, v in pairs(snapshot) do copy[k] = v end
        copy.isDeadOrGhost = true
        copy.isGhost = liveGhost
        copy.isDead = liveDead and not liveGhost
        if not copy.corpsePos and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI._lastDeathPos then
            copy.corpsePos = CR.Compat.CharacterAPI._lastDeathPos
        end
        snapshot = copy
    end

    if snapshot.isDead and not snapshot.isGhost then
        local ghostStep = self:FindPendingGhostStep(plan, snapshot)
        return {
            id = "death:release",
            kind = "dead_release",
            label = "Release Spirit",
            detail = ghostStep
                and "Release Spirit to complete ghost quest"
                or "Click Release Spirit to evaluate Corpse Run vs Spirit Healer",
            estimatedWorkSeconds = 2,
            locations = snapshot.position and { snapshot.position } or {},
        }, nil
    end

    local pendingGhost = self:FindPendingGhostStep(plan, snapshot)
    if pendingGhost then
        return nil, pendingGhost
    end

    local pos = snapshot.position
    local corpsePos = snapshot.corpsePos
    local gyPos = self:GetSpiritHealerPos(snapshot)
    local nextLoc = FirstQuestLocation(plan)
    local level = snapshot.level or 1
    local isRetail = snapshot.flavor == "retail"
    local ghostSpeed = self:GetGhostSpeedYPS(snapshot)
    local sicknessDisplaySec = (level <= 10) and 0 or (isRetail and 60 or 600)
    local sicknessPenalty = (level <= 10) and 0 or (isRetail and self.SICKNESS_PENALTY_RETAIL_SEC or self.SICKNESS_PENALTY_CLASSIC_SEC)

    local atCorpsePopup = (snapshot.corpseInRange == true)
        or (_G.StaticPopup_Visible and _G.StaticPopup_Visible("RECOVER_CORPSE") ~= nil)
    local posInst = pos and pos.instanceID
    local corpseInst = corpsePos and corpsePos.instanceID
    local sameMap = (pos and corpsePos and pos.uiMapID and corpsePos.uiMapID and pos.uiMapID == corpsePos.uiMapID) == true
    local corpseSameInst = corpsePos and (sameMap or not posInst or not corpseInst or posInst == corpseInst)
    local corpseDist = (pos and corpseSameInst) and PlanarDistYards(pos, corpsePos) or math.huge

    local corpseVertSep = false
    if not atCorpsePopup and corpseDist <= self.AT_CORPSE_RADIUS_YARDS and pos and corpsePos and type(corpsePos.z) == "number" then
        local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
        local pZ = (type(pos.z) == "number" and pos.z) or nil
        if pZ == nil and tp and tp.GetTrackedPlayerZ then
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
            pZ = tp:GetTrackedPlayerZ(wPos, (wPos and wPos.instanceID) or pos.instanceID or 1)
        end
        if type(pZ) == "number" and math.abs(pZ - corpsePos.z) >= 12.0 then
            corpseVertSep = true
        end
    end

    if atCorpsePopup or (corpseDist <= self.AT_CORPSE_RADIUS_YARDS and not corpseVertSep) then
        local targetPos = corpsePos or pos
        return {
            id = "death:corpse_run",
            kind = "corpse_run",
            reason = "at_corpse",
            corpseRunSeconds = 0,
            sicknessSeconds = sicknessDisplaySec,
            distanceYards = (corpseDist < math.huge) and corpseDist or 0,
            estimatedWorkSeconds = 2,
            locations = targetPos and { targetPos } or {},
        }, nil
    end

    if not corpseSameInst or corpseDist == math.huge then
        return {
            id = "death:spirit_healer",
            kind = "spirit_healer",
            reason = "corpse_unreachable",
            sicknessSeconds = sicknessDisplaySec,
            corpseRunSeconds = nil,
            estimatedWorkSeconds = 4,
            locations = gyPos and { gyPos } or {},
        }, nil
    end

    local corpseRunSec = corpseDist / ghostSpeed
    local walkToGySec = (pos and gyPos and PlanarDistYards(pos, gyPos) < math.huge) and (PlanarDistYards(pos, gyPos) / ghostSpeed) or 0
    local groundSpeed = (snapshot and snapshot.travelSpeedYPS) or 11.2
    local corpseToNextDist = nextLoc and PlanarDistYards(corpsePos, nextLoc) or math.huge
    local corpseToNextSec = (corpseToNextDist < math.huge) and (corpseToNextDist / groundSpeed) or 0
    local gyToNextDist = (nextLoc and gyPos) and PlanarDistYards(gyPos, nextLoc) or math.huge
    local gyToNextSec = (gyToNextDist < math.huge) and (gyToNextDist / groundSpeed) or 0

    local costCorpse = corpseRunSec + corpseToNextSec
    local costSpirit = walkToGySec + sicknessPenalty + gyToNextSec

    if costSpirit < (costCorpse - self.SPIRIT_HEALER_WIN_MARGIN_SEC) then
        return {
            id = "death:spirit_healer",
            kind = "spirit_healer",
            reason = (level <= 10) and "no_sickness_faster" or "faster_than_corpse_run",
            savedSeconds = math.floor((costCorpse - costSpirit) + 0.5),
            corpseRunSeconds = math.floor(corpseRunSec + 0.5),
            sicknessSeconds = sicknessDisplaySec,
            estimatedWorkSeconds = 4,
            locations = gyPos and { gyPos } or {},
        }, nil
    end

    return {
        id = "death:corpse_run",
        kind = "corpse_run",
        reason = (level <= 10) and "corpse_closer" or "avoid_sickness",
        corpseRunSeconds = math.floor(corpseRunSec + 0.5),
        sicknessSeconds = sicknessDisplaySec,
        distanceYards = corpseDist,
        estimatedWorkSeconds = 4,
        locations = { corpsePos },
    }, nil
end

function DeathRouting:InjectDeathStep(plan, snapshot, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    local deathNode, ghostNode = self:EvaluateDeath(snapshot, plan, oracle)
    local suppressAutomation = (deathNode ~= nil) or (ghostNode ~= nil)
    local cleaned = {}
    for _, existing in ipairs(plan.orderedNodes) do
        local k = existing and existing.kind
        local isDeathKind = (k == "dead_release" or k == "corpse_run" or k == "spirit_healer")
        local suppressLiveAutomation = suppressAutomation
            and (k == "vendor" or k == "auction" or k == "bind_hearth" or k == "prof_trainer" or k == "prof_recipe" or k == "class_trainer")
        local isSameGhost = ghostNode and existing.id and existing.id == ghostNode.id
        if existing and not isDeathKind and not suppressLiveAutomation and not isSameGhost then
            cleaned[#cleaned + 1] = existing
        end
    end

    if ghostNode then
        table.insert(cleaned, 1, ghostNode)
        plan.ghostQuestActive = true
        plan.deathStepActive = nil
        plan.vendorStepActive = nil
        plan.hearthBindRecommended = nil
    elseif deathNode then
        table.insert(cleaned, 1, deathNode)
        plan.deathStepActive = true
        plan.ghostQuestActive = nil
        plan.vendorStepActive = nil
        plan.hearthBindRecommended = nil
    else
        plan.deathStepActive = nil
        plan.ghostQuestActive = nil
    end
    plan.orderedNodes = cleaned
    return plan
end
