-- Class Skill Trainer routing for Classic/Forever even-level spell training.
-- Tracks per-character trained level, picks fastest trainer (including Teleport: Moonglade
-- and Mage teleports via TravelOracle), shows non-disruptive banner, and auto-resumes on TRAINER_CLOSED.
local _, CR = ...
CR = CR or _G.ChronoRoute

local ClassTrainerRouting = {}
CR.Automation = CR.Automation or {}
CR.Automation.ClassTrainerRouting = ClassTrainerRouting

local MAP_PCT_TO_YARDS = 40

ClassTrainerRouting.TRAINERS_BY_CLASS = {
    DRUID = {
        { npcID = 12042, name = "Loganaar",            zoneName = "Moonglade",     mapID = 1450, x = 52.5, y = 40.6, faction = "Neutral" },
        { npcID = 4217,  name = "Mathrengyl Bearwalker", zoneName = "Darnassus",   mapID = 1457, x = 35.4, y = 8.4,  faction = "Alliance" },
        { npcID = 3033,  name = "Turak Runetotem",     zoneName = "Thunder Bluff", mapID = 1456, x = 76.5, y = 27.2, faction = "Horde" },
        { npcID = 3602,  name = "Kal",                 zoneName = "Teldrassil",    mapID = 1438, x = 56.0, y = 61.6, faction = "Alliance" },
        { npcID = 3064,  name = "Gennia Runetotem",    zoneName = "Mulgore",       mapID = 1412, x = 48.5, y = 59.6, faction = "Horde" },
    },
    WARRIOR = {
        { npcID = 5479, name = "Wu Shen",              zoneName = "Stormwind",     mapID = 1453, x = 78.7, y = 45.8, faction = "Alliance" },
        { npcID = 5113, name = "Bilban Tosslespanner", zoneName = "Ironforge",     mapID = 1455, x = 65.9, y = 88.4, faction = "Alliance" },
        { npcID = 4087, name = "Arias'ta Bladesinger", zoneName = "Darnassus",     mapID = 1457, x = 58.7, y = 34.9, faction = "Alliance" },
        { npcID = 3354, name = "Sorek",                zoneName = "Orgrimmar",     mapID = 1454, x = 80.2, y = 32.5, faction = "Horde" },
        { npcID = 3042, name = "Torm Ragetotem",       zoneName = "Thunder Bluff", mapID = 1456, x = 57.5, y = 87.2, faction = "Horde" },
        { npcID = 4593, name = "Baltus Fowler",        zoneName = "Undercity",     mapID = 1458, x = 47.3, y = 17.1, faction = "Horde" },
        { npcID = 914,  name = "Lyria Du Lac",         zoneName = "Elwynn Forest", mapID = 1429, x = 41.1, y = 65.8, faction = "Alliance" },
        { npcID = 3169, name = "Tarshaw Jaggedscar",   zoneName = "Durotar",       mapID = 1411, x = 54.2, y = 42.5, faction = "Horde" },
    },
    HUNTER = {
        { npcID = 5515, name = "Einris Brightspear",   zoneName = "Stormwind",     mapID = 1453, x = 61.6, y = 15.2, faction = "Alliance" },
        { npcID = 5116, name = "Olmin Burningbeard",   zoneName = "Ironforge",     mapID = 1455, x = 70.9, y = 83.6, faction = "Alliance" },
        { npcID = 4138, name = "Jocaste",              zoneName = "Darnassus",     mapID = 1457, x = 40.4, y = 8.5,  faction = "Alliance" },
        { npcID = 3352, name = "Ormak Grimshot",       zoneName = "Orgrimmar",     mapID = 1454, x = 66.1, y = 18.5, faction = "Horde" },
        { npcID = 3039, name = "Holt Thunderhorn",     zoneName = "Thunder Bluff", mapID = 1456, x = 57.4, y = 89.2, faction = "Horde" },
        { npcID = 3601, name = "Dazalar",              zoneName = "Teldrassil",    mapID = 1438, x = 56.7, y = 59.5, faction = "Alliance" },
        { npcID = 3171, name = "Thotar",               zoneName = "Durotar",       mapID = 1411, x = 51.8, y = 43.5, faction = "Horde" },
    },
    MAGE = {
        { npcID = 331,  name = "Larimaine Purdue",     zoneName = "Stormwind",     mapID = 1453, x = 39.6, y = 79.4, faction = "Alliance" },
        { npcID = 5144, name = "Bink",                 zoneName = "Ironforge",     mapID = 1455, x = 27.2, y = 8.3,  faction = "Alliance" },
        { npcID = 5885, name = "Deino",                zoneName = "Orgrimmar",     mapID = 1454, x = 38.4, y = 86.1, faction = "Horde" },
        { npcID = 4568, name = "Anastasia Hartwell",   zoneName = "Undercity",     mapID = 1458, x = 85.1, y = 10.0, faction = "Horde" },
        { npcID = 328,  name = "Zaldimar Wefhellt",    zoneName = "Elwynn Forest", mapID = 1429, x = 43.2, y = 66.2, faction = "Alliance" },
        { npcID = 5880, name = "Un'Thuwa",             zoneName = "Durotar",       mapID = 1411, x = 56.3, y = 75.1, faction = "Horde" },
    },
    PALADIN = {
        { npcID = 928,  name = "Duthorian Rall",       zoneName = "Stormwind",     mapID = 1453, x = 39.8, y = 29.8, faction = "Alliance" },
        { npcID = 5149, name = "Beldruk Doombrow",     zoneName = "Ironforge",     mapID = 1455, x = 24.6, y = 4.5,  faction = "Alliance" },
        { npcID = 927,  name = "Brother Wilhelm",      zoneName = "Elwynn Forest", mapID = 1429, x = 41.1, y = 66.0, faction = "Alliance" },
    },
    PRIEST = {
        { npcID = 376,   name = "High Priestess Laurena", zoneName = "Stormwind",     mapID = 1453, x = 38.5, y = 26.8, faction = "Alliance" },
        { npcID = 5141,  name = "High Priest Rohan",      zoneName = "Ironforge",     mapID = 1455, x = 27.0, y = 7.3,  faction = "Alliance" },
        { npcID = 11401, name = "Priestess Alathea",      zoneName = "Darnassus",     mapID = 1457, x = 39.2, y = 81.1, faction = "Alliance" },
        { npcID = 6018,  name = "Ur'kyo",                 zoneName = "Orgrimmar",     mapID = 1454, x = 35.6, y = 87.7, faction = "Horde" },
        { npcID = 3045,  name = "Miles Welsh",            zoneName = "Thunder Bluff", mapID = 1456, x = 25.4, y = 20.9, faction = "Horde" },
        { npcID = 4606,  name = "Father Lankester",       zoneName = "Undercity",     mapID = 1458, x = 49.6, y = 15.6, faction = "Horde" },
        { npcID = 377,   name = "Priestess Josetta",      zoneName = "Elwynn Forest", mapID = 1429, x = 43.3, y = 65.7, faction = "Alliance" },
    },
    ROGUE = {
        { npcID = 918,  name = "Osborne the Night Man", zoneName = "Stormwind",    mapID = 1453, x = 74.6, y = 52.8, faction = "Alliance" },
        { npcID = 5165, name = "Fenthwick",             zoneName = "Ironforge",    mapID = 1455, x = 51.5, y = 15.3, faction = "Alliance" },
        { npcID = 4163, name = "Syurna",                zoneName = "Darnassus",    mapID = 1457, x = 37.0, y = 21.9, faction = "Alliance" },
        { npcID = 3401, name = "Shenthul",              zoneName = "Orgrimmar",    mapID = 1454, x = 43.1, y = 53.7, faction = "Horde" },
        { npcID = 4584, name = "Carolyn Ward",          zoneName = "Undercity",    mapID = 1458, x = 83.9, y = 72.1, faction = "Horde" },
        { npcID = 917,  name = "Keryn Sylvius",         zoneName = "Elwynn Forest", mapID = 1429, x = 43.9, y = 65.9, faction = "Alliance" },
        { npcID = 3170, name = "Kaplak",                zoneName = "Durotar",      mapID = 1411, x = 52.0, y = 43.7, faction = "Horde" },
    },
    SHAMAN = {
        { npcID = 3344, name = "Kardris Dreamseeker",  zoneName = "Orgrimmar",     mapID = 1454, x = 38.8, y = 36.4, faction = "Horde" },
        { npcID = 3032, name = "Beram Skychaser",      zoneName = "Thunder Bluff", mapID = 1456, x = 22.8, y = 19.5, faction = "Horde" },
        { npcID = 3173, name = "Swart",                zoneName = "Durotar",       mapID = 1411, x = 54.4, y = 42.6, faction = "Horde" },
    },
    WARLOCK = {
        { npcID = 461,  name = "Demisette Cloyce",     zoneName = "Stormwind",     mapID = 1453, x = 25.4, y = 78.2, faction = "Alliance" },
        { npcID = 5172, name = "Briarthorn",           zoneName = "Ironforge",     mapID = 1455, x = 50.4, y = 5.7,  faction = "Alliance" },
        { npcID = 3325, name = "Grol'dar",             zoneName = "Orgrimmar",     mapID = 1454, x = 48.0, y = 45.9, faction = "Horde" },
        { npcID = 4563, name = "Kaal Soulreaper",      zoneName = "Undercity",     mapID = 1458, x = 86.2, y = 15.9, faction = "Horde" },
        { npcID = 906,  name = "Maximillian Crowe",    zoneName = "Elwynn Forest", mapID = 1429, x = 44.4, y = 66.2, faction = "Alliance" },
    },
}

ClassTrainerRouting._userRequestedDetour = false
ClassTrainerRouting._visitedClassTrainer = false
ClassTrainerRouting._knownMaxLevel = 0

local function EnsureCharDB()
    if CR.Config and CR.Config.Init and not CR.Config.charDb then
        CR.Config:Init()
    end
    return CR.Config and CR.Config.charDb or _G.ChronoRouteCharDB
end

local function IsFactionCompatible(recFaction, playerFaction)
    if not recFaction or recFaction == "B" or recFaction == "Neutral" or not playerFaction then
        return true
    end
    if recFaction == "A" or recFaction == "Alliance" then
        return playerFaction == "Alliance"
    end
    if recFaction == "H" or recFaction == "Horde" then
        return playerFaction == "Horde"
    end
    return true
end

local function PlanarDistYards(fromPos, toPos, net)
    if not fromPos or not toPos then return math.huge end
    if net and net.ToWorldPos then
        local wA = net:ToWorldPos(fromPos)
        local wB = net:ToWorldPos(toPos)
        if wA and wB and wA.instanceID == wB.instanceID
            and type(wA.x) == "number" and type(wA.y) == "number"
            and type(wB.x) == "number" and type(wB.y) == "number"
            and (math.abs(wA.x) > 100 or math.abs(wA.y) > 100)
            and (math.abs(wB.x) > 100 or math.abs(wB.y) > 100)
        then
            local dx, dy = wA.x - wB.x, wA.y - wB.y
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    if fromPos.uiMapID and toPos.uiMapID and fromPos.uiMapID == toPos.uiMapID then
        local fx = fromPos.mapX or ((fromPos.coordSpace == "map") and fromPos.x) or fromPos.x
        local fy = fromPos.mapY or ((fromPos.coordSpace == "map") and fromPos.y) or fromPos.y
        local tx = toPos.mapX or ((toPos.coordSpace == "map") and toPos.x) or toPos.x
        local ty = toPos.mapY or ((toPos.coordSpace == "map") and toPos.y) or toPos.y
        if type(fx) == "number" and type(fy) == "number" and type(tx) == "number" and type(ty) == "number" then
            local dx, dy = (fx - tx) * MAP_PCT_TO_YARDS, (fy - ty) * MAP_PCT_TO_YARDS
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    return math.huge
end

local function ResolveSnapshot(snapshot)
    if type(snapshot) == "table" and snapshot.position then
        return snapshot
    end
    if type(CR.lastSnapshot) == "table" and CR.lastSnapshot.position then
        return CR.lastSnapshot
    end
    if CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetCharacterSnapshot then
        return CR.Compat.CharacterAPI:GetCharacterSnapshot()
    end
    return snapshot or {}
end

local function ResolveClassAndFaction(snapshot)
    local classFile = snapshot and snapshot.classFile
    if (not classFile or classFile == "") and type(_G.UnitClass) == "function" then
        local _, cf = _G.UnitClass("player")
        classFile = cf
    end
    local faction = snapshot and snapshot.faction
    if (not faction or faction == "") and type(_G.UnitFactionGroup) == "function" then
        local f = _G.UnitFactionGroup("player")
        faction = f
    end
    return classFile, faction or "Alliance"
end

function ClassTrainerRouting:IsEnabled(snapshot)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoTrainSkills") == false then
        return false
    end
    local flavor = (snapshot and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    if flavor == "retail" then
        return false
    end
    if (snapshot and (snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost))
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return false
    end
    return true
end

function ClassTrainerRouting:GetDueTrainingLevel(snapshot, opts)
    local rawLevel = (snapshot and tonumber(snapshot.level))
        or (_G.UnitLevel and tonumber(_G.UnitLevel("player")))
        or 0
    local level = math.max(rawLevel, self._knownMaxLevel or 0)
    if level < 2 then
        return nil
    end

    local dueLevel = math.floor(level / 2) * 2
    local charDb = EnsureCharDB()
    if charDb then
        if charDb.lastTrainedLevel == nil then
            if level % 2 == 1 then
                -- Initialize on odd levels so first load does not retroactively nag.
                charDb.lastTrainedLevel = dueLevel
                return nil
            end
        elseif type(charDb.lastTrainedLevel) == "number" and charDb.lastTrainedLevel >= dueLevel then
            return nil
        end
        local forceRoute = (self._userRequestedDetour == true) or (opts and opts.forceRoute == true)
        if not forceRoute and charDb.dismissedTrainLevel == dueLevel then
            return nil
        end
    end
    return dueLevel
end

function ClassTrainerRouting:FindBestTrainer(snapshot, oracle)
    if not snapshot or not snapshot.position then
        return nil
    end
    local classFile, faction = ResolveClassAndFaction(snapshot)
    local list = classFile and self.TRAINERS_BY_CLASS[classFile]
    if type(list) ~= "table" or #list == 0 then
        return nil
    end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local travelOracle = oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    local vicinityYards = (CR.Config and CR.Config.Get and CR.Config:Get("classTrainerVicinityYards")) or 350

    local bestTrainer, bestTPos, bestEstimate, bestDist, bestSeconds = nil, nil, nil, math.huge, math.huge
    for _, tr in ipairs(list) do
        if IsFactionCompatible(tr.faction, faction) then
            local instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(tr.mapID))
                or snapshot.position.instanceID
                or 1
            local tPos = {
                uiMapID = tr.mapID,
                instanceID = instID,
                x = tr.x,
                y = tr.y,
                mapX = tr.x,
                mapY = tr.y,
                coordSpace = "map",
                npcID = tr.npcID,
            }
            local sameMap = (snapshot.position.uiMapID == tr.mapID)
            local distYards = PlanarDistYards(snapshot.position, tPos, net)
            local seconds, mode
            if travelOracle and travelOracle.EstimateTravelSeconds then
                seconds, mode = travelOracle:EstimateTravelSeconds(snapshot.position, tPos, snapshot)
            elseif travelOracle and travelOracle.PlanJourney then
                local j = travelOracle:PlanJourney(snapshot.position, tPos, snapshot)
                seconds = j and j.seconds
                mode = j and j.mode
            elseif travelOracle and travelOracle.Estimate then
                local est = travelOracle:Estimate(snapshot.position, tPos, snapshot)
                seconds = est and est.seconds
                mode = est and est.mode
            end
            if type(seconds) ~= "number" then
                seconds = (distYards < math.huge) and (distYards / 10) or 1200
                mode = "walk"
            end
            if seconds < bestSeconds or (math.abs(seconds - bestSeconds) < 0.01 and distYards < bestDist) then
                bestTrainer = tr
                bestTPos = tPos
                bestEstimate = { seconds = seconds, mode = mode }
                bestDist = distYards
                bestSeconds = seconds
            end
        end
    end

    if not bestTrainer then
        return nil
    end

    if travelOracle and travelOracle.PlanJourney then
        local j = travelOracle:PlanJourney(snapshot.position, bestTPos, snapshot)
        if j then
            bestEstimate = j
        end
    end

    local sameMap = (snapshot.position.uiMapID == bestTrainer.mapID)
    local inVicinity = (sameMap and bestDist <= vicinityYards) == true
    local firstLeg = bestEstimate and bestEstimate.legs and bestEstimate.legs[1]
    local legLabel = nil
    if firstLeg and (firstLeg.kind == "spell" or firstLeg.kind == "item_teleport" or firstLeg.kind == "hearth") then
        legLabel = firstLeg.label
    end

    return {
        trainer = bestTrainer,
        classFile = classFile,
        tPos = bestTPos,
        travelSeconds = bestSeconds,
        travelMode = (bestEstimate and bestEstimate.mode) or "walk",
        travelLabel = legLabel,
        distanceYards = sameMap and bestDist or nil,
        inVicinity = inVicinity,
    }
end

function ClassTrainerRouting:EvaluateNeed(snapshot, currentPlan, skippedNodes, oracle, opts)
    snapshot = ResolveSnapshot(snapshot)
    if not self:IsEnabled(snapshot) then
        return nil
    end
    if not snapshot or not snapshot.position then
        return nil
    end
    local dueLevel = self:GetDueTrainingLevel(snapshot, opts)
    if not dueLevel then
        return nil
    end

    local pick = self:FindBestTrainer(snapshot, oracle)
    if not pick or not pick.trainer then
        return nil
    end
    local tr = pick.trainer
    local nid = "class_trainer:" .. tostring(pick.classFile) .. ":" .. tostring(tr.npcID) .. ":" .. tostring(dueLevel)
    local forceRoute = (self._userRequestedDetour == true) or (opts and opts.forceRoute == true)
    if not forceRoute and skippedNodes and skippedNodes[nid] then
        return nil
    end

    return {
        id = nid,
        kind = "class_trainer",
        classFile = pick.classFile,
        dueLevel = dueLevel,
        trainerName = tr.name,
        zoneName = tr.zoneName,
        npcID = tr.npcID,
        travelSeconds = pick.travelSeconds,
        travelMode = pick.travelMode,
        travelLabel = pick.travelLabel,
        distanceYards = pick.distanceYards,
        inVicinity = pick.inVicinity,
        estimatedWorkSeconds = 12,
        locations = { pick.tPos },
    }
end

function ClassTrainerRouting:IsDetourActive()
    return self._userRequestedDetour == true
end

function ClassTrainerRouting:ApplyDetourFastPath(reason)
    if type(CR.currentPlan) == "table"
        and type(CR.currentPlan.orderedNodes) == "table"
        and type(CR.lastSnapshot) == "table"
        and CR.lastSnapshot.position ~= nil
        and CR.EventBus
        and type(CR.EventBus.DispatchPlan) == "function"
    then
        local skippedNodes = nil
        if CR.Config and CR.Config.GetSkippedLookup then
            local _, sn = CR.Config:GetSkippedLookup(CR.lastSnapshot.activeQuests)
            skippedNodes = sn
        end
        local updated = self:InjectTrainerStep(CR.currentPlan, CR.lastSnapshot, skippedNodes, CR.Navigation and CR.Navigation.TravelOracle)
        CR.EventBus:DispatchPlan(updated, CR.lastSnapshot, { skipWatchSync = true })
        return true
    end
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(reason or "class_trainer_detour", true)
    end
    return false
end

function ClassTrainerRouting:RequestTrainerDetour()
    local vr = CR.Automation and CR.Automation.VendorRouting
    if vr then
        vr._userRequestedDetour = false
        vr._userRequestedAHDetour = false
    end
    local snapshot = ResolveSnapshot(CR.lastSnapshot)
    local charDb = EnsureCharDB()
    local dueLevel = self:GetDueTrainingLevel(snapshot, { forceRoute = true })
    if charDb and dueLevel and charDb.dismissedTrainLevel == dueLevel then
        charDb.dismissedTrainLevel = nil
    end
    self._userRequestedDetour = true
    self:ApplyDetourFastPath("class_trainer_banner_click")
    return true
end

function ClassTrainerRouting:CancelTrainerDetour()
    self._userRequestedDetour = false
    self:ApplyDetourFastPath("class_trainer_banner_cancel")
    return true
end

function ClassTrainerRouting:DismissLevel(dueLevel)
    local charDb = EnsureCharDB()
    local lvl = tonumber(dueLevel)
    if not lvl then
        lvl = self:GetDueTrainingLevel(ResolveSnapshot(CR.lastSnapshot), { forceRoute = true })
    end
    if charDb and lvl then
        charDb.dismissedTrainLevel = lvl
    end
    if CR.currentPlan and CR.currentPlan.classTrainerRecommendation
        and (not lvl or CR.currentPlan.classTrainerRecommendation.dueLevel == lvl)
    then
        CR.currentPlan.classTrainerRecommendation = nil
    end
end

function ClassTrainerRouting:MarkTrained(level)
    local snapshot = ResolveSnapshot(CR.lastSnapshot)
    local rawLevel = tonumber(level) or tonumber(snapshot and snapshot.level)
        or (_G.UnitLevel and tonumber(_G.UnitLevel("player")))
        or self._knownMaxLevel
        or 0
    local dueLevel = math.floor(math.max(rawLevel, self._knownMaxLevel or 0) / 2) * 2
    local charDb = EnsureCharDB()
    if charDb and dueLevel >= 2 then
        charDb.lastTrainedLevel = math.max(tonumber(charDb.lastTrainedLevel) or 0, dueLevel)
        if charDb.dismissedTrainLevel and charDb.dismissedTrainLevel <= dueLevel then
            charDb.dismissedTrainLevel = nil
        end
    end
    local wasDetour = (self._userRequestedDetour == true)
    self._userRequestedDetour = false
    if CR.currentPlan then
        CR.currentPlan.classTrainerRecommendation = nil
        CR.currentPlan.classTrainerStepActive = nil
    end
    if wasDetour then
        self:ApplyDetourFastPath("class_trainer_done")
    else
        self:ApplyDetourFastPath("class_trainer_done_quiet")
    end
    return dueLevel
end

function ClassTrainerRouting:GetBannerRecommendation(snapshot, currentPlan, skippedNodes, oracle)
    snapshot = ResolveSnapshot(snapshot)
    if self._userRequestedDetour == true then
        local head = currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
        local activeNode = (head and head.kind == "class_trainer" and head)
            or self:EvaluateNeed(snapshot, currentPlan, skippedNodes, oracle, { forceRoute = true })
        if activeNode then
            return activeNode, activeNode.id, true
        end
        return nil, nil, false
    end

    local mode = (CR.Config and CR.Config.Get and CR.Config:Get("classTrainerRoutingMode")) or "notify"
    if mode == "auto" and currentPlan and currentPlan.classTrainerStepActive == true then
        return nil, nil, false
    end

    local node = (currentPlan and currentPlan.classTrainerRecommendation)
        or self:EvaluateNeed(snapshot, currentPlan, skippedNodes, oracle)
    if not node then
        return nil, nil, false
    end
    local charDb = EnsureCharDB()
    if charDb and charDb.dismissedTrainLevel == node.dueLevel then
        return nil, node.id, false
    end
    return node, node.id, false
end

function ClassTrainerRouting:InjectTrainerStep(plan, snapshot, skippedNodes, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    local node = self:EvaluateNeed(snapshot, plan, skippedNodes, oracle)
    local cleaned = {}
    for _, existing in ipairs(plan.orderedNodes) do
        if existing and existing.kind ~= "class_trainer" then
            cleaned[#cleaned + 1] = existing
        end
    end

    plan.classTrainerRecommendation = node
    plan.classTrainerStepActive = nil

    local mode = (CR.Config and CR.Config.Get and CR.Config:Get("classTrainerRoutingMode")) or "notify"
    local canAutoInsert = (mode == "auto")
        and node ~= nil
        and node.inVicinity == true
        and not plan.vendorStepActive
        and not plan.ahStepActive

    if node and (self._userRequestedDetour == true or canAutoInsert) then
        -- Place after any urgent vendor/AH detour if user did not explicitly request trainer, otherwise at index 1.
        local insertIdx = 1
        if self._userRequestedDetour ~= true and cleaned[1] and (cleaned[1].kind == "vendor" or cleaned[1].kind == "auction") then
            insertIdx = 2
        end
        table.insert(cleaned, insertIdx, node)
        plan.classTrainerStepActive = true
    end

    plan.orderedNodes = cleaned
    return plan
end

function ClassTrainerRouting:OnLevelUp(newLevel)
    local lvl = tonumber(newLevel)
    if lvl and lvl > (self._knownMaxLevel or 0) then
        self._knownMaxLevel = lvl
    end
    if type(CR.lastSnapshot) == "table" and lvl and lvl > (tonumber(CR.lastSnapshot.level) or 0) then
        CR.lastSnapshot.level = lvl
    end
    local charDb = EnsureCharDB()
    if charDb and lvl then
        local due = math.floor(lvl / 2) * 2
        if charDb.dismissedTrainLevel and charDb.dismissedTrainLevel < due then
            charDb.dismissedTrainLevel = nil
        end
    end
    if type(CR.currentPlan) == "table" and CR.lastSnapshot then
        local skippedNodes = nil
        if CR.Config and CR.Config.GetSkippedLookup then
            local _, sn = CR.Config:GetSkippedLookup(CR.lastSnapshot.activeQuests)
            skippedNodes = sn
        end
        self:InjectTrainerStep(CR.currentPlan, CR.lastSnapshot, skippedNodes, CR.Navigation and CR.Navigation.TravelOracle)
    end
    if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.ScheduleRelayout then
        CR.UI.TrackerDock:ScheduleRelayout(0.05)
    elseif CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
end

function ClassTrainerRouting:CountAvailableClassServices()
    if type(_G.GetNumTrainerServices) ~= "function" or type(_G.GetTrainerServiceInfo) ~= "function" then
        return nil
    end
    local n = _G.GetNumTrainerServices() or 0
    local avail = 0
    for i = 1, n do
        local _, _, category = _G.GetTrainerServiceInfo(i)
        if category == "available" then
            avail = avail + 1
        end
    end
    return avail
end

function ClassTrainerRouting:OnTrainerShow()
    local isTradeskill = (_G.IsTradeskillTrainer and _G.IsTradeskillTrainer() == true) or false
    if isTradeskill then
        self._visitedClassTrainer = false
        return false
    end
    self._visitedClassTrainer = true
    self._lastAvailableServiceCount = self:CountAvailableClassServices()
    return true
end

function ClassTrainerRouting:OnTrainerUpdate()
    local isTradeskill = (_G.IsTradeskillTrainer and _G.IsTradeskillTrainer() == true) or false
    if isTradeskill then
        return false
    end
    self._visitedClassTrainer = true
    self._lastAvailableServiceCount = self:CountAvailableClassServices()
    return true
end

function ClassTrainerRouting:OnTrainerClosed()
    if self._visitedClassTrainer ~= true then
        return false
    end
    self._visitedClassTrainer = false

    local snapshot = ResolveSnapshot(CR.lastSnapshot)
    local dueLevel = self:GetDueTrainingLevel(snapshot, { forceRoute = true })
    local charDb = EnsureCharDB()
    if charDb and dueLevel then
        charDb.lastTrainedLevel = math.max(tonumber(charDb.lastTrainedLevel) or 0, dueLevel)
        if charDb.dismissedTrainLevel and charDb.dismissedTrainLevel <= dueLevel then
            charDb.dismissedTrainLevel = nil
        end
    end

    local wasDetour = (self._userRequestedDetour == true)
    self._userRequestedDetour = false
    if CR.currentPlan then
        CR.currentPlan.classTrainerRecommendation = nil
        CR.currentPlan.classTrainerStepActive = nil
    end

    if wasDetour then
        self:ApplyDetourFastPath("class_trainer_closed")
    else
        self:ApplyDetourFastPath("class_trainer_closed_quiet")
        if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end
    return true
end
