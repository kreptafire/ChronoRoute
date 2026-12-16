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

local MAP_PCT_TO_YARDS = 40

local function PlanarDistYards(a, b)
    if not a or not b then return math.huge end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x) or a.x
        local ay = a.mapY or (a.coordSpace == "map" and a.y) or a.y
        local bx = b.mapX or (b.coordSpace == "map" and b.x) or b.x
        local by = b.mapY or (b.coordSpace == "map" and b.y) or b.y
        if ax and ay and bx and by and (ax ~= 0 or ay ~= 0) and (bx ~= 0 or by ~= 0) then
            local scale = (a.coordSpace == "map" or b.coordSpace == "map"
                or (math.abs(ax) <= 100 and math.abs(ay) <= 100 and math.abs(bx) <= 100 and math.abs(by) <= 100))
                and MAP_PCT_TO_YARDS or 1
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * scale
        end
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

function DeathRouting:EvaluateDeath(snapshot, plan, oracle)
    if not snapshot or not (snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost) then
        return nil
    end

    if snapshot.isDead and not snapshot.isGhost then
        return {
            id = "death:release",
            kind = "dead_release",
            label = "Release Spirit",
            detail = "Click Release Spirit to evaluate Corpse Run vs Spirit Healer",
            estimatedWorkSeconds = 2,
            locations = snapshot.position and { snapshot.position } or {},
        }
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

    local posInst = pos and pos.instanceID
    local corpseInst = corpsePos and corpsePos.instanceID
    local corpseSameInst = corpsePos and (not posInst or not corpseInst or posInst == corpseInst)
    local corpseDist = (pos and corpseSameInst) and PlanarDistYards(pos, corpsePos) or math.huge

    if not corpseSameInst or corpseDist == math.huge then
        return {
            id = "death:spirit_healer",
            kind = "spirit_healer",
            reason = "corpse_unreachable",
            sicknessSeconds = sicknessDisplaySec,
            corpseRunSeconds = nil,
            estimatedWorkSeconds = 4,
            locations = gyPos and { gyPos } or {},
        }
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
        }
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
    }
end

function DeathRouting:InjectDeathStep(plan, snapshot, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    local deathNode = self:EvaluateDeath(snapshot, plan, oracle)
    local cleaned = {}
    for _, existing in ipairs(plan.orderedNodes) do
        local k = existing and existing.kind
        local isDeathKind = (k == "dead_release" or k == "corpse_run" or k == "spirit_healer")
        local suppressLiveAutomation = deathNode and (k == "vendor" or k == "bind_hearth")
        if existing and not isDeathKind and not suppressLiveAutomation then
            cleaned[#cleaned + 1] = existing
        end
    end

    if deathNode then
        table.insert(cleaned, 1, deathNode)
        plan.deathStepActive = true
        plan.vendorStepActive = nil
        plan.hearthBindRecommended = nil
    else
        plan.deathStepActive = nil
    end
    plan.orderedNodes = cleaned
    return plan
end
