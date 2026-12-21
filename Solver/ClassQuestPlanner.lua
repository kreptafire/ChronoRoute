-- Curated Class-Quest Timing & Priority Planner for ChronoRoute (Forever & Classic/Retail).
local _, CR = ...
CR = CR or _G.ChronoRoute

local ClassQuestPlanner = {}
CR.Solver = CR.Solver or {}
CR.Solver.ClassQuestPlanner = ClassQuestPlanner

-- Compact group definitions expanded at load time into RULES_BY_ID[qID].
local CLASS_QUEST_GROUPS = {
    -- ===================== CRITICAL (Do ASAP when eligible) =====================
    -- Shaman
    {
        tier = "critical", idealMin = 4, idealMax = 16, tag = "Class",
        tip = "Earth Totem unlock (Lvl 4) — essential low-level survival/control totem.",
        ids = { 1516, 1517, 1518, 1519, 1520, 1521, 94373, 94374, 94375, 96243 },
    },
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Fire Totem unlock (Lvl 10) — Searing Totem is a major leveling DPS spike.",
        ids = { 1522, 1523, 1524, 1525, 1526, 1527, 2983, 2984, 94449, 94465, 94466, 94467, 94468, 97243, 97244, 97245, 97257, 98517 },
    },
    {
        tier = "critical", idealMin = 30, idealMax = 42, tag = "Class",
        tip = "Air Totem unlock (Lvl 30) — fast turn-in for Grounding/Windfury totems.",
        ids = { 1531, 1532, 94789, 96136 },
    },
    -- Hunter
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Hunter Pet unlock (Lvl 10) — top-priority leveling power spike.",
        ids = {
            6061, 6062, 6063, 6064, 6065, 6066, 6067, 6068, 6069, 6070, 6071, 6072, 6073, 6074, 6075, 6076,
            6081, 6082, 6083, 6084, 6085, 6086, 6087, 6088, 6089, 6101, 6102, 6103, 6721, 6722,
            94007, 94013, 94050, 94792, 94793, 94863, 94864, 94978, 94979,
        },
    },
    -- Druid
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Bear Form unlock (Lvl 10) — use Teleport: Moonglade to cut travel.",
        ids = {
            5921, 5922, 5923, 5924, 5925, 5926, 5927, 5928, 5929, 5930, 5931, 5932, 6001, 6002,
            94006, 94638, 94911, 94912, 94913, 94914,
        },
    },
    {
        tier = "critical", idealMin = 20, idealMax = 32, tag = "Class",
        tip = "Cat Form unlock (Lvl 20) — major Druid leveling DPS spike.",
        ids = { 98340, 98341, 98342, 98362, 98393, 98394, 98396, 98397, 98404, 98405, 98731, 98738, 98739 },
    },
    -- Warrior
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Defensive Stance & Sunder/Taunt unlock (Lvl 10).",
        ids = {
            1498, 1502, 1503, 1505, 1638, 1639, 1640, 1665, 1666, 1667, 1678, 1679, 1680, 1681, 1682,
            1683, 1684, 1686, 1692, 1693, 1818, 1819, 1820, 1821, 1822, 94003,
        },
    },
    {
        tier = "critical", idealMin = 30, idealMax = 42, tag = "Class",
        tip = "Berserker Stance & Intercept unlock (Lvl 30) — complete The Islander / The Affray ASAP.",
        ids = { 1718, 1719 },
    },
    -- Warlock
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Voidwalker unlock (Lvl 10) — core solo leveling tank demon.",
        ids = { 1471, 1473, 1478, 1501, 1504, 1506, 1685, 1688, 1689, 1715 },
    },
    {
        tier = "critical", idealMin = 40, idealMax = 52, tag = "Class",
        tip = "Felsteed mount unlock (Lvl 40) — free 60% mount.",
        ids = { 3631, 4487, 4488, 4489, 4490 },
    },
    -- Paladin
    {
        tier = "critical", idealMin = 12, idealMax = 24, tag = "Class",
        tip = "Redemption unlock (Lvl 12) — essential resurrection spell.",
        ids = {
            1642, 1643, 1644, 1646, 1647, 1648, 1778, 1779, 1780, 1781, 1783, 1784, 1785, 1786, 1787, 1788,
            2997, 2998, 2999, 3000, 3681, 94427, 94434, 94435, 94436, 94438, 94440, 94441,
        },
    },
    {
        tier = "critical", idealMin = 40, idealMax = 52, tag = "Class",
        tip = "Warhorse mount unlock (Lvl 40) — free 60% mount.",
        ids = { 1661, 4485, 4486, 94971, 97022 },
    },
    -- Rogue
    {
        tier = "critical", idealMin = 20, idealMax = 32, tag = "Class",
        tip = "Poisons unlock (Lvl 20) — huge leveling DPS upgrade (bring Thistle Tea / vanish prep).",
        ids = { 2359, 2360, 2458, 2460, 2478, 2479, 2480, 2607, 2608, 2609 },
    },
    -- Priest
    {
        tier = "critical", idealMin = 10, idealMax = 22, tag = "Class",
        tip = "Priest racial spell unlock (Lvl 10) — fast trainer pickup.",
        ids = {
            5627, 5628, 5629, 5630, 5631, 5632, 5633, 5634, 5635, 5636, 5637, 5638, 5639, 5640,
            5652, 5654, 5655, 5656, 5657, 5658, 5660, 5661, 5662, 5663,
            94773, 94774, 94775, 94776, 94777, 94778, 94779, 94817, 94821, 94822, 94823, 94824, 94825, 94826,
        },
    },
    {
        tier = "critical", idealMin = 20, idealMax = 32, tag = "Class",
        tip = "Priest racial spell unlock (Lvl 20 — e.g. Fear Ward / Devouring Plague).",
        ids = {
            5641, 5642, 5643, 5644, 5645, 5646, 5647, 5672, 5673, 5674, 5675, 5676, 5677, 5678, 5679, 5680,
            94818, 94819, 94820,
        },
    },

    -- ===================== RECOMMENDED (Optimal leveling windows) =====================
    -- Shaman
    {
        tier = "recommended", idealMin = 22, idealMax = 28, tag = "Class",
        tip = "Water Totem (optimal Lvl 22-28) — deferred from 20 until flight paths & lvl 22+ combat.",
        ids = {
            63, 96, 100, 220, 1528, 1529, 1530, 1534, 1535, 1536, 2985, 2986,
            94494, 94495, 94497, 94499, 94500, 94501, 94502, 94503, 94505,
        },
    },
    {
        tier = "recommended", idealMin = 36, idealMax = 44, tag = "Class",
        tip = "Shaman class weapon chain (optimal Lvl 36-44).",
        ids = { 79358, 79361, 79364, 79365, 79366, 79442, 96016, 96135 },
    },
    -- Druid
    {
        tier = "recommended", idealMin = 14, idealMax = 20, tag = "Class",
        tip = "Cure Poison unlock (Lvl 14-20) — high-utility cleanse.",
        ids = { 6121, 6122, 6123, 6124, 6125, 6126, 6127, 6128, 6129, 6130 },
    },
    {
        tier = "recommended", idealMin = 16, idealMax = 24, tag = "Class",
        tip = "Aquatic Form unlock (Lvl 16-24) — speeds up water quests.",
        ids = { 26, 27, 28, 29, 30, 31, 272, 5061 },
    },
    -- Warrior
    {
        tier = "recommended", idealMin = 34, idealMax = 42, tag = "Class",
        tip = "Whirlwind Axe (optimal Lvl 34-40) — Cyclonian is lvl 40 elite; group recommended under 36.",
        ids = { 1791, 1712, 1713, 1792 },
    },
    {
        tier = "recommended", idealMin = 26, idealMax = 33, tag = "Class",
        tip = "Warrior class armor chain (optimal Lvl 26-32).",
        ids = {
            1698, 1699, 1700, 1701, 1702, 1703, 1704, 1705, 1706, 1708, 1709, 1710, 1711, 1782,
            1823, 1824, 1825, 1838, 1839, 1840, 1841, 1842, 1843, 1844, 1845, 1846, 1847, 1848,
        },
    },
    -- Paladin
    {
        tier = "recommended", idealMin = 22, idealMax = 28, tag = "Class",
        tip = "Verigan's Fist / class 2H weapon (optimal Lvl 22-28) — major melee upgrade.",
        ids = { 1649, 1650, 1651, 1652, 1653, 1654, 1806, 95111, 95125, 95126, 95140 },
    },
    {
        tier = "recommended", idealMin = 4, idealMax = 14, tag = "Class",
        tip = "Paladin class intro chain.",
        ids = { 91208, 91209, 91282, 91285, 91294, 91316, 91317, 95771, 95803 },
    },
    -- Warlock
    {
        tier = "recommended", idealMin = 22, idealMax = 28, tag = "Class",
        tip = "Succubus/Incubus unlock (optimal Lvl 22-28) — smoother travel after lvl 22.",
        ids = {
            1472, 1474, 1476, 1507, 1508, 1509, 1510, 1511, 1512, 1513, 1515, 1716, 1717, 1738, 1739,
            65593, 65597, 65601, 65602, 65603, 65604,
        },
    },
    {
        tier = "recommended", idealMin = 32, idealMax = 38, tag = "Class",
        tip = "Felhunter unlock (optimal Lvl 32-38) — anti-caster utility pet.",
        ids = { 1758, 1795, 1798, 1801, 1802, 1803, 1804, 1805, 2996, 3001 },
    },
    {
        tier = "recommended", idealMin = 35, idealMax = 42, tag = "Class",
        tip = "Warlock class gear upgrade (optimal Lvl 35-42).",
        ids = {
            1796, 1799, 4736, 4737, 4738, 4739, 4781, 4782, 4783, 4784, 4786,
            4961, 4962, 4963, 4964, 4965, 4967, 4968, 4969, 4975, 4976,
        },
    },
    -- Rogue
    {
        tier = "recommended", idealMin = 10, idealMax = 16, tag = "Class",
        tip = "Rogue class intro & dagger upgrade (Lvl 10-16).",
        ids = { 1858, 1859, 1885, 1886, 1898, 1899, 1963, 1978, 2205, 2206, 2218, 2238, 2239, 2241, 2242 },
    },
    {
        tier = "recommended", idealMin = 18, idealMax = 24, tag = "Class",
        tip = "Lockpicking & Thieves' Tools unlock (optimal Lvl 18-24).",
        ids = { 1998, 1999, 2259, 2260, 2281, 2282, 2298, 2299, 2300, 2358, 2378, 2379, 2380, 2381, 2382 },
    },
    -- Mage
    {
        tier = "recommended", idealMin = 10, idealMax = 16, tag = "Class",
        tip = "Mage class intro chain (Lvl 10-16).",
        ids = { 1860, 1861, 1879, 1880, 1881, 1882, 1883, 1884, 93791, 93797 },
    },
    {
        tier = "recommended", idealMin = 16, idealMax = 22, tag = "Class",
        tip = "Mage class robe upgrade (Lvl 16-22).",
        ids = { 1919, 1920, 1921, 1941, 1959, 1960, 1961, 1962 },
    },
    {
        tier = "recommended", idealMin = 26, idealMax = 33, tag = "Class",
        tip = "Mage class garment upgrade (Lvl 26-33).",
        ids = { 1938, 1939, 1940, 1942, 1943, 1944, 1945, 1946 },
    },
    {
        tier = "recommended", idealMin = 35, idealMax = 43, tag = "Class",
        tip = "Mage Wand / Celestial Power chain (optimal Lvl 35-42).",
        ids = { 1947, 1948, 1949, 1950, 1952, 1953, 1954, 1955, 1957, 1958 },
    },
    -- Priest
    {
        tier = "recommended", idealMin = 4, idealMax = 9, tag = "Class",
        tip = "Priest starter blessing quest (Lvl 4-9).",
        ids = { 5621, 5622, 5623, 5624, 5625, 5626, 5648, 5649, 5650, 5651 },
    },
}

local RULES_BY_ID = {}
for _, grp in ipairs(CLASS_QUEST_GROUPS) do
    local rule = {
        tier = grp.tier,
        idealMin = grp.idealMin,
        idealMax = grp.idealMax,
        tag = grp.tag,
        tip = grp.tip,
    }
    for _, qID in ipairs(grp.ids) do
        RULES_BY_ID[qID] = rule
    end
end
ClassQuestPlanner.RULES_BY_ID = RULES_BY_ID

-- Dual-format accessors for compact Graph_Forever raw entries and expanded QuestGraph records.
local function GetClassMask(r) return r and (r.reqClassMask or r.cm) end
local function GetRaceMask(r) return r and (r.reqRaceMask or r.rm) end
local function GetFaction(r) return r and (r.reqFaction or r.fc) end
local function GetMinLevel(r) return (r and (r.minLevel or r.ml)) or 1 end
local function GetMaxLevel(r) return r and (r.maxLevel or r.xl) end
local function GetQuestLevel(r, ml) return (r and (r.questLevel or r.ql)) or ml or 1 end
local function IsDungeon(r) return (r and (r.isDungeon == true or r.d == true)) == true end
local function IsRepeatable(r) return (r and (r.isRepeatable == true or r.rp == true)) == true end
local function IsSeasonal(r) return (r and (r.isSeasonalEvent == true or r.ev == true)) == true end
local function GetName(r) return (r and (r.name or r.n)) or "" end
local function GetStarters(r) return r and (r.starters or r.st) end
local function GetExclusive(r) return r and (r.exclusiveWith or r.ex) end
local function GetBlockedAfter(r) return r and (r.blockedAfter or r.ba) end

-- 64-bit safe single-bit test (true iff mask has exactly one set bit).
local function IsSingleClassMask(m)
    m = tonumber(m) or 0
    if m <= 0 then return false end
    local bits = 0
    while m > 0 do
        if (m % 2) == 1 then
            bits = bits + 1
            if bits > 1 then return false end
        end
        m = math.floor(m / 2)
    end
    return bits == 1
end

local IsQuestDone = CR.IsQuestCompleted

local function GetQuestContinent(rawOrRec)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or type(net.GetInstanceForMap) ~= "function" then return nil end
    local st = GetStarters(rawOrRec)
    local first = type(st) == "table" and st[1] or nil
    local mapID = (first and (first.uiMapID or first.m)) or (rawOrRec and (rawOrRec.zoneMapID or rawOrRec.z))
    if mapID then
        return net:GetInstanceForMap(mapID)
    end
    return nil
end

local function IsSameContinentOrUnknown(rawOrRec, snapshot)
    local pPos = snapshot and snapshot.position
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not pPos or not net or type(net.GetInstanceForMap) ~= "function" then return true end
    local pInst = pPos.instanceID or (pPos.uiMapID and net:GetInstanceForMap(pPos.uiMapID))
    local qInst = GetQuestContinent(rawOrRec)
    if pInst == nil or qInst == nil then return true end
    return pInst == qInst
end

function ClassQuestPlanner:GetRouteMode(config)
    if type(config) == "table" then
        if config.includeClassQuests == false then return "off" end
        if config.classQuestRouteMode == "off" or config.classQuestRouteMode == "interleave" or config.classQuestRouteMode == "focus" then
            return config.classQuestRouteMode
        end
        if config.includeClassQuests == true then return "interleave" end
    end
    if CR.Config and CR.Config.Get then
        if CR.Config:Get("includeClassQuests") == false then return "off" end
    end
    if CR.Config and CR.Config.charDb then
        local m = CR.Config.charDb.classQuestRouteMode
        if m == "off" or m == "interleave" or m == "focus" then
            return m
        end
    end
    return "interleave"
end

function ClassQuestPlanner:IsEnabled(config)
    if type(config) == "table" and config.includeClassQuests ~= nil then
        if config.includeClassQuests == false then return false end
        if config.classQuestRouteMode == "off" then return false end
        return true
    end
    if CR.Config and CR.Config.Get then
        if CR.Config:Get("includeClassQuests") == false then return false end
    end
    if CR.Config and CR.Config.charDb and CR.Config.charDb.classQuestRouteMode == "off" then
        return false
    end
    return true
end

function ClassQuestPlanner:ClassifyQuest(rawOrRec, qID)
    if type(rawOrRec) ~= "table" then return nil end
    local cm = GetClassMask(rawOrRec)
    if type(cm) ~= "number" or cm <= 0 then return nil end

    local ml = GetMinLevel(rawOrRec)
    local ql = GetQuestLevel(rawOrRec, ml)
    local name = GetName(rawOrRec)
    local id = qID or rawOrRec.questID

    if name:find("<NYI>", 1, true)
        or IsDungeon(rawOrRec)
        or IsRepeatable(rawOrRec)
        or IsSeasonal(rawOrRec)
        or ml >= 50
        or ql >= 55
    then
        return { tier = "optional", idealMin = ml, idealMax = 60, tag = "Class (Optional)" }
    end

    local curated = id and RULES_BY_ID[id]
    if curated then
        return curated
    end

    if not IsSingleClassMask(cm) then
        return nil
    end

    if ml <= 3 then
        return { tier = "starter", idealMin = 1, idealMax = 5, tag = "Class Intro" }
    end

    return {
        tier = "recommended",
        idealMin = math.max(ml, ql - 3),
        idealMax = math.max(ml, ql) + 6,
        tag = "Class Quest",
    }
end

function ClassQuestPlanner:EvaluateTiming(rawOrRec, playerLevel, isActive, qID)
    local meta = self:ClassifyQuest(rawOrRec, qID)
    if not meta then return nil, nil end

    if meta.tier == "optional" or meta.tier == "starter" then
        return meta.tier, meta
    end
    if isActive then
        return (meta.tier == "critical") and "active_critical" or "active_recommended", meta
    end

    local pLvl = playerLevel or 1
    if pLvl < meta.idealMin then
        return "deferred", meta
    elseif pLvl <= meta.idealMax then
        return (meta.tier == "critical") and "active_critical" or "active_recommended", meta
    end
    return "expired", meta
end

function ClassQuestPlanner:ShouldIncludeInGraph(rawOrRec, snapshot, config, qID)
    if not self:IsEnabled(config) then return false end
    if type(rawOrRec) ~= "table" then return false end

    local id = qID or rawOrRec.questID
    if type(id) ~= "number" or id <= 0 then return false end

    local cm = GetClassMask(rawOrRec)
    local qdb = CR.Providers and CR.Providers.QuestieDB
    local playerClass = snapshot and snapshot.classFile and qdb and qdb:GetClassMask(snapshot.classFile)
    if not cm or not playerClass or not qdb.MasksOverlap(cm, playerClass) then
        return false
    end

    if IsQuestDone(id, snapshot) then
        return false
    end
    if IsDungeon(rawOrRec) or IsRepeatable(rawOrRec) or IsSeasonal(rawOrRec) or GetName(rawOrRec):find("<NYI>", 1, true) then
        return false
    end

    local starters = GetStarters(rawOrRec)
    if type(starters) ~= "table" or #starters == 0 then
        return false
    end

    local reqFaction = GetFaction(rawOrRec)
    if reqFaction and snapshot and snapshot.faction and reqFaction ~= snapshot.faction then
        return false
    end

    local reqRace = GetRaceMask(rawOrRec)
    if reqRace and qdb and snapshot then
        local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
        if playerRace and not qdb.MasksOverlap(reqRace, playerRace) then
            return false
        end
    end

    local pLvl = (snapshot and snapshot.level) or 1
    if pLvl < GetMinLevel(rawOrRec) then
        return false
    end
    local maxLvl = GetMaxLevel(rawOrRec)
    if maxLvl and pLvl > maxLvl then
        return false
    end

    local activeQuests = (snapshot and snapshot.activeQuests) or {}
    for _, exID in ipairs(GetExclusive(rawOrRec) or {}) do
        if activeQuests[exID] or IsQuestDone(exID, snapshot) then
            return false
        end
    end
    for _, blkID in ipairs(GetBlockedAfter(rawOrRec) or {}) do
        if activeQuests[blkID] or IsQuestDone(blkID, snapshot) then
            return false
        end
    end

    local isActive = (activeQuests[id] ~= nil)
    local status = self:EvaluateTiming(rawOrRec, pLvl, isActive, id)
    if status ~= "active_critical" and status ~= "active_recommended" then
        return false
    end
    local routeMode = self:GetRouteMode(config)
    if routeMode == "interleave" and not isActive and snapshot and snapshot.classFile ~= "DRUID" then
        if not IsSameContinentOrUnknown(rawOrRec, snapshot) then
            return false
        end
    end
    return true
end

function ClassQuestPlanner:ListAvailableClassQuests(snapshot, graph)
    snapshot = snapshot or CR.lastSnapshot or {}
    local out = {}
    local classFile = snapshot.classFile
    local qdb = CR.Providers and CR.Providers.QuestieDB
    local playerClass = classFile and qdb and qdb:GetClassMask(classFile)
    if not playerClass then return out end

    local flavor = snapshot.flavor or "forever"
    local pgp = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pgp and pgp.GetDataset and pgp:GetDataset(flavor)
    local questsSrc = (ds and ds.quests) or (graph and graph.quests) or {}
    local activeQuests = snapshot.activeQuests or {}
    local pLvl = snapshot.level or 1
    local pPos = snapshot.position
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local pInst = pPos and (pPos.instanceID or (pPos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pPos.uiMapID)))

    local byClass = pgp and pgp.GetClassIndex and pgp:GetClassIndex(flavor)
    local candIDs = byClass and byClass[playerClass]
    local function pickClosestLoc(locs)
        if type(locs) ~= "table" or #locs == 0 then return nil, math.huge end
        local bestLoc, bestDist = nil, math.huge
        for _, rawLoc in ipairs(locs) do
            if type(rawLoc) == "table" then
                local mapID = rawLoc.uiMapID or rawLoc.m
                local normLoc = rawLoc.uiMapID and rawLoc or (mapID and { uiMapID = mapID, x = rawLoc.x, y = rawLoc.y, coordSpace = "map" }) or rawLoc
                local d = math.huge
                if pPos and net and net.PlanarDistance then
                    local pd = net:PlanarDistance(pPos, normLoc)
                    if type(pd) == "number" then d = pd end
                end
                if not bestLoc or d < bestDist then
                    bestLoc = rawLoc
                    bestDist = d
                end
            end
        end
        return bestLoc, bestDist
    end

    local function resolveStepLoc(rawOrRec, activeQuest)
        local starters = GetStarters(rawOrRec)
        local finishers = rawOrRec.finishers or rawOrRec.fn
        if not activeQuest then
            return pickClosestLoc(starters)
        end
        if activeQuest.isComplete == true then
            local fnLoc, fnDist = pickClosestLoc(finishers)
            if fnLoc then return fnLoc, fnDist end
            return pickClosestLoc(starters)
        end
        local objs = rawOrRec.objectives or rawOrRec.ob
        if type(objs) == "table" and #objs > 0 then
            local liveObjs = activeQuest.objectives
            local candLocs = {}
            for idx, ob in ipairs(objs) do
                local st = liveObjs and liveObjs[idx]
                if not (st and st.finished == true) then
                    for _, l in ipairs((ob and (ob.locations or ob.l)) or {}) do
                        candLocs[#candLocs + 1] = l
                    end
                end
            end
            if #candLocs > 0 then
                return pickClosestLoc(candLocs)
            end
        end
        local fnLoc, fnDist = pickClosestLoc(finishers)
        if fnLoc then return fnLoc, fnDist end
        return pickClosestLoc(starters)
    end

    local function consider(qID, rawOrRec)
        if type(qID) ~= "number" or qID <= 0 or type(rawOrRec) ~= "table" then return end
        local cm = GetClassMask(rawOrRec)
        if not cm or not qdb.MasksOverlap(cm, playerClass) then return end
        if IsQuestDone(qID, snapshot) then return end
        if IsDungeon(rawOrRec) or IsRepeatable(rawOrRec) or IsSeasonal(rawOrRec) or GetName(rawOrRec):find("<NYI>", 1, true) then return end
        local starters = GetStarters(rawOrRec)
        if type(starters) ~= "table" or #starters == 0 then return end
        local reqFaction = GetFaction(rawOrRec)
        if reqFaction and snapshot.faction and reqFaction ~= snapshot.faction then return end
        local reqRace = GetRaceMask(rawOrRec)
        if reqRace then
            local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
            if playerRace and not qdb.MasksOverlap(reqRace, playerRace) then return end
        end
        if pLvl < GetMinLevel(rawOrRec) then return end
        local maxLvl = GetMaxLevel(rawOrRec)
        if maxLvl and pLvl > maxLvl then return end
        for _, exID in ipairs(GetExclusive(rawOrRec) or {}) do
            if activeQuests[exID] or IsQuestDone(exID, snapshot) then return end
        end
        for _, blkID in ipairs(GetBlockedAfter(rawOrRec) or {}) do
            if activeQuests[blkID] or IsQuestDone(blkID, snapshot) then return end
        end
        local activeQuest = activeQuests[qID]
        local isActive = (activeQuest ~= nil)
        if not isActive then
            local pa = rawOrRec.prereqAll or rawOrRec.pa
            if type(pa) == "table" and #pa > 0 then
                for _, preID in ipairs(pa) do
                    if not IsQuestDone(preID, snapshot) then return end
                end
            end
            local po = rawOrRec.prereqAny or rawOrRec.po
            if type(po) == "table" and #po > 0 then
                local anyDone = false
                for _, preID in ipairs(po) do
                    if IsQuestDone(preID, snapshot) then anyDone = true; break end
                end
                if not anyDone then return end
            end
        end
        local status, meta = self:EvaluateTiming(rawOrRec, pLvl, isActive, qID)
        if status ~= "active_critical" and status ~= "active_recommended" then return end
        local stepLoc, stepDist = resolveStepLoc(rawOrRec, activeQuest)
        local mapID = stepLoc and (stepLoc.uiMapID or stepLoc.m)
        local qInst = (mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(mapID)) or GetQuestContinent(rawOrRec)
        local sameCont = (pInst == nil or qInst == nil or pInst == qInst)
        local mapName = (mapID and net and net.GetZoneName and net:GetZoneName(mapID)) or (stepLoc and stepLoc.zoneName)
        local distYards = (sameCont and type(stepDist) == "number") and stepDist or math.huge
        local tierRank = (meta and meta.tier == "critical") and 1 or 2
        out[#out + 1] = {
            questID = qID,
            name = GetName(rawOrRec) ~= "" and GetName(rawOrRec) or ("Quest " .. tostring(qID)),
            tier = meta and meta.tier or "recommended",
            tierRank = tierRank,
            status = status,
            tip = meta and meta.tip or nil,
            isActive = isActive,
            isComplete = (isActive and activeQuest.isComplete == true) or false,
            sameContinent = sameCont,
            mapID = mapID,
            mapName = mapName,
            distanceYards = (distYards < math.huge) and distYards or nil,
            minLevel = GetMinLevel(rawOrRec),
        }
    end

    if type(candIDs) == "table" then
        for _, qID in ipairs(candIDs) do
            consider(qID, questsSrc[qID])
        end
        if graph and type(graph.quests) == "table" then
            for qID, rec in pairs(graph.quests) do
                if not (ds and ds.quests and ds.quests[qID]) then
                    consider(qID, rec)
                end
            end
        end
    else
        for qID, rawOrRec in pairs(questsSrc) do
            consider(qID, rawOrRec)
        end
    end

    table.sort(out, function(a, b)
        if a.isActive ~= b.isActive then return a.isActive end
        if a.sameContinent ~= b.sameContinent then return a.sameContinent end
        if a.tierRank ~= b.tierRank then return a.tierRank < b.tierRank end
        local da = a.distanceYards or math.huge
        local db = b.distanceYards or math.huge
        if math.abs(da - db) > 1 then return da < db end
        return a.questID < b.questID
    end)
    return out
end

function ClassQuestPlanner:GetPrimaryRecommendation(snapshot, graph)
    local list = self:ListAvailableClassQuests(snapshot, graph)
    return list and list[1] or nil
end

function ClassQuestPlanner:GetQuestTip(rawOrRec, qID)
    local meta = self:ClassifyQuest(rawOrRec, qID)
    return meta and meta.tip or nil
end
