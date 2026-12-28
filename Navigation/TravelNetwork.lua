-- Standalone multi-modal travel network (flight points, Druid Moonglade FP, boats, zeppelins, teleports).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TravelNetwork = {}
CR.Navigation.TravelNetwork = TravelNetwork

local IsSafeNumber = CR.IsSafeNumber

local function Node(id, name, faction, uiMapID, instanceID, x, y, mxPct, myPct, extra)
    local t = {
        nodeID = id,
        name = name,
        faction = faction,
        uiMapID = uiMapID,
        instanceID = instanceID,
        x = x,
        y = y,
        mapX = mxPct,
        mapY = myPct,
    }
    if extra then
        for k, v in pairs(extra) do t[k] = v end
    end
    return t
end

-- World coords use WoW UnitPosition orientation: x = North-South (+N/-S), y = West-East (+W/-E).
TravelNetwork.FLIGHT_NODES = {
    -- Eastern Kingdoms (instanceID = 0)
    [2]    = Node(2,    "Stormwind, Elwynn",                "Alliance", 1453, 0, -8832.50,   484.20, 71.6, 72.3),
    [4]    = Node(4,    "Sentinel Hill, Westfall",          "Alliance", 1436, 0, -10628.50, 1037.42, 56.6, 52.7),
    [5]    = Node(5,    "Lakeshire, Redridge",              "Alliance", 1433, 0, -9435.06, -2234.89, 25.3, 59.0),
    [6]    = Node(6,    "Ironforge, Dun Morogh",            "Alliance", 1455, 0, -4821.13, -1152.40, 55.9, 47.9, { z = 502.4 }),
    [7]    = Node(7,    "Menethil Harbor, Wetlands",        "Alliance", 1437, 0, -3793.40,  -782.45,  9.5, 59.7),
    [8]    = Node(8,    "Thelsamar, Loch Modan",            "Alliance", 1432, 0, -5424.95, -2929.93, 33.9, 50.8),
    [10]   = Node(10,   "The Sepulcher, Silverpine Forest", "Horde",    1421, 0,   474.43,  1533.96, 45.6, 42.4),
    [11]   = Node(11,   "Undercity, Tirisfal",              "Horde",    1458, 0,  1567.11,   266.39, 63.1, 48.3, { z = -43.0 }),
    [12]   = Node(12,   "Darkshire, Duskwood",              "Alliance", 1431, 0, -10513.83, -1258.79, 77.6, 44.4),
    [13]   = Node(13,   "Tarren Mill, Hillsbrad",           "Horde",    1424, 0,    -1.07,  -859.73, 60.2, 18.8),
    [14]   = Node(14,   "Southshore, Hillsbrad",            "Alliance", 1424, 0,  -715.14,  -512.15, 49.4, 52.1),
    [16]   = Node(16,   "Refuge Pointe, Arathi",            "Alliance", 1417, 0, -1239.49, -2512.95, 45.8, 46.1),
    [17]   = Node(17,   "Hammerfall, Arathi",               "Horde",    1417, 0,  -915.73, -3498.27, 73.1, 32.6),
    [18]   = Node(18,   "Booty Bay, Stranglethorn",         "Horde",    1434, 0, -14444.46,  510.66, 26.8, 77.0),
    [19]   = Node(19,   "Booty Bay, Stranglethorn",         "Alliance", 1434, 0, -14474.24,  465.99, 27.5, 77.7),
    [20]   = Node(20,   "Grom'gol, Stranglethorn",          "Horde",    1434, 0, -12415.22,  146.93, 32.5, 29.3),
    [21]   = Node(21,   "Kargath, Badlands",                "Horde",    1418, 0, -6634.17, -2181.15,  4.1, 44.9),
    [43]   = Node(43,   "Aerie Peak, The Hinterlands",      "Alliance", 1425, 0,   282.07, -2001.23, 11.1, 46.1),
    [45]   = Node(45,   "Nethergarde Keep, Blasted Lands",  "Alliance", 1419, 0, -11110.19, -3437.09, 65.5, 24.4),
    [56]   = Node(56,   "Stonard, Swamp of Sorrows",        "Horde",    1435, 0, -10457.29, -3280.34, 46.1, 54.7),
    [66]   = Node(66,   "Chillwind Camp, Western Plaguelands", "Alliance", 1422, 0, 928.25, -1429.07, 42.9, 85.0),
    [67]   = Node(67,   "Light's Hope Chapel, Eastern Plaguelands", "Alliance", 1423, 0, 2269.80, -5340.84, 71.7, 49.6),
    [68]   = Node(68,   "Light's Hope Chapel, Eastern Plaguelands", "Horde",    1423, 0, 2327.13, -5284.92, 70.4, 47.6),
    -- Eastern Plaguelands World-PvP Towers (isolated one-way spectral flight: 84 -> 85/86/87 only when faction controls both)
    [84]   = Node(84,   "Plaguewood Tower, Eastern Plaguelands",  "Neutral",  1423, 0, 2998.71, -3050.10, 18.5, 24.2, { eplPvpTower = true, eplTowerOrigin = true }),
    [85]   = Node(85,   "Northpass Tower, Eastern Plaguelands",   "Neutral",  1423, 0, 3109.31, -4285.13, 47.2, 20.3, { eplPvpTower = true, eplTowerOrigin = false }),
    [86]   = Node(86,   "Eastwall Tower, Eastern Plaguelands",    "Neutral",  1423, 0, 2499.23, -4742.85, 57.8, 41.6, { eplPvpTower = true, eplTowerOrigin = false }),
    [87]   = Node(87,   "Crown Guard Tower, Eastern Plaguelands", "Neutral",  1423, 0, 1857.56, -3658.47, 32.6, 64.0, { eplPvpTower = true, eplTowerOrigin = false }),
    [70]   = Node(70,   "Flame Crest, Burning Steppes",     "Horde",    1428, 0, -7503.65, -2188.20, 65.6, 24.2),
    [71]   = Node(71,   "Morgan's Vigil, Burning Steppes",  "Alliance", 1428, 0, -8365.07, -2736.92, 84.4, 68.3),
    [74]   = Node(74,   "Thorium Point, Searing Gorge",     "Alliance", 1427, 0, -6559.06, -1169.32, 37.9, 30.4),
    [75]   = Node(75,   "Thorium Point, Searing Gorge",     "Horde",    1427, 0, -6555.18, -1099.39, 34.8, 30.6),
    [76]   = Node(76,   "Revantusk Village, The Hinterlands", "Horde",  1425, 0,  -635.43, -4720.45, 81.7, 81.9),
    [3203] = Node(3203, "Rog'mar, Riverglades",             "Horde",    2548, 0, -7925.40, -4782.70, 59.6, 45.1),
    [3276] = Node(3276, "Farholde Keep, Riverglades",       "Alliance", 2548, 0, -9101.60, -4833.90, 60.6, 81.6),

    -- Kalimdor (instanceID = 1)
    [22]   = Node(22,   "Thunder Bluff, Mulgore",           "Horde",    1456, 1, -1196.75,    26.07, 46.7, 49.9),
    [23]   = Node(23,   "Orgrimmar, Durotar",               "Horde",    1454, 1,  1676.25, -4313.46, 45.3, 63.7),
    [25]   = Node(25,   "Crossroads, The Barrens",          "Horde",    1413, 1,  -441.40, -2595.75, 51.5, 30.4),
    [26]   = Node(26,   "Auberdine, Darkshore",             "Alliance", 1439, 1,  6343.01,   561.40, 36.4, 45.6),
    [27]   = Node(27,   "Rut'theran Village, Teldrassil",   "Alliance", 1438, 1,  8640.58,   841.10, 58.4, 93.9),
    [28]   = Node(28,   "Astranaar, Ashenvale",             "Alliance", 1440, 1,  2827.92,  -283.73, 34.5, 48.0),
    [29]   = Node(29,   "Sun Rock Retreat, Stonetalon",     "Horde",    1442, 1,   968.13,  1042.47, 45.2, 59.9),
    [30]   = Node(30,   "Freewind Post, Thousand Needles",  "Horde",    1441, 1, -5406.93, -2413.33, 45.0, 49.1),
    [31]   = Node(31,   "Thalanaar, Feralas",               "Alliance", 1444, 1, -4491.19,  -778.37, 89.5, 45.9),
    [32]   = Node(32,   "Theramore, Dustwallow Marsh",      "Alliance", 1445, 1, -3828.83, -4517.49, 67.5, 51.2),
    [33]   = Node(33,   "Stonetalon Peak, Stonetalon",      "Alliance", 1442, 1,  2682.84,  1466.44, 36.5,  7.2),
    [37]   = Node(37,   "Nijel's Point, Desolace",          "Alliance", 1443, 1,   136.40,  1326.33, 64.7, 10.4),
    [38]   = Node(38,   "Shadowprey Village, Desolace",     "Horde",    1443, 1, -1766.37,  3262.23, 21.6, 74.0),
    [39]   = Node(39,   "Gadgetzan, Tanaris",               "Alliance", 1446, 1, -7224.87, -3738.16, 51.0, 29.3),
    [40]   = Node(40,   "Gadgetzan, Tanaris",               "Horde",    1446, 1, -7048.00, -3779.15, 51.6, 25.5),
    [41]   = Node(41,   "Feathermoon, Feralas",             "Alliance", 1444, 1, -4372.90,  3335.82, 30.3, 43.3),
    [42]   = Node(42,   "Camp Mojache, Feralas",            "Horde",    1444, 1, -4422.01,   197.89, 75.4, 44.3),
    [44]   = Node(44,   "Valormok, Azshara",                "Horde",    1447, 1,  3661.19, -4392.67, 22.0, 49.7),
    [48]   = Node(48,   "Bloodvenom Post, Felwood",         "Horde",    1448, 1,  5067.17,  -336.33, 34.4, 53.9),
    [49]   = Node(49,   "Moonglade",                        "Alliance", 1450, 1,  7454.82, -2491.60, 47.9, 67.1),
    [52]   = Node(52,   "Everlook, Winterspring",           "Alliance", 1452, 1,  6800.51, -4742.38, 62.3, 36.6),
    [53]   = Node(53,   "Everlook, Winterspring",           "Horde",    1452, 1,  6815.13, -4612.17, 60.5, 36.3),
    [55]   = Node(55,   "Brackenwall Village, Dustwallow",  "Horde",    1445, 1, -3146.33, -2844.00, 35.6, 31.8),
    [58]   = Node(58,   "Zoram'gar Outpost, Ashenvale",     "Horde",    1440, 1,  3373.73,   994.16, 12.2, 33.8),
    [61]   = Node(61,   "Splintertree Post, Ashenvale",     "Horde",    1440, 1,  2301.32, -2526.97, 73.3, 61.7),
    [64]   = Node(64,   "Talrendis Point, Azshara",         "Alliance", 1447, 1,  2721.20, -3880.51, 11.9, 77.5),
    [65]   = Node(65,   "Talonbranch Glade, Felwood",       "Alliance", 1448, 1,  6204.06, -1951.39, 62.5, 24.2),
    [69]   = Node(69,   "Moonglade",                        "Horde",    1450, 1,  7470.92, -2124.53, 32.2, 66.3),
    [72]   = Node(72,   "Cenarion Hold, Silithus",          "Alliance", 1451, 1, -6762.06,   771.45, 50.7, 34.6),
    [73]   = Node(73,   "Cenarion Hold, Silithus",          "Horde",    1451, 1, -6810.84,   837.63, 48.8, 36.7),
    [77]   = Node(77,   "Camp Taurajo, The Barrens",        "Horde",    1413, 1, -2387.20, -1886.42, 44.5, 59.1),
    [79]   = Node(79,   "Marshal's Refuge, Un'Goro Crater", "Neutral",  1449, 1, -6114.67, -1142.77, 45.3,  6.0),
    [80]   = Node(80,   "Ratchet, The Barrens",             "Neutral",  1413, 1,  -894.07, -3771.22, 63.1, 37.1),
    [559]  = Node(559,  "Summit of Eternity, Mount Hyjal",  "Neutral",  2482, 1,  5283.44, -3305.34, 68.6, 44.1),
    [3242] = Node(3242, "Tainted Foothills, Mount Hyjal",   "Neutral",  2482, 1,  4394.64, -2836.49, 55.1, 82.5),

    -- Special Druid-only Nighthaven flight master (only flies to Rut'theran [27] or Thunder Bluff [22])
    ["druid_moonglade_alliance"] = Node("druid_moonglade_alliance", "Nighthaven, Moonglade (Druid FP)", "Alliance", 1450, 1, 7795.8, -2399.2, 44.1, 45.2, {
        druidOnly = true,
        alwaysKnown = true,
        directTargets = { [27] = 140 },
    }),
    ["druid_moonglade_horde"] = Node("druid_moonglade_horde", "Nighthaven, Moonglade (Druid FP)", "Horde", 1450, 1, 7789.6, -2403.8, 44.3, 45.6, {
        druidOnly = true,
        alwaysKnown = true,
        directTargets = { [22] = 270 },
    }),
}

-- Blizzard numeric taxi node IDs for Nighthaven Druid-only FPs (never treat as general flight masters)
TravelNetwork.DRUID_ONLY_NODE_IDS = {
    [62] = true, -- Nighthaven, Moonglade (Alliance Druid)
    [63] = true, -- Nighthaven, Moonglade (Horde Druid)
}

local DEPRECATED_TAXI_NODE_IDS = {
    [3206] = true, -- zzOLDBolder'ok, Riverglades
    [3207] = true, -- zzOLDRiverglades, Farholde Keep (misplaced at Southshore)
    [3208] = true, -- zzOLDPowderfuse Port, Riverglades
}

local function IsDeprecatedOrDevTaxiNode(nodeID, name)
    if nodeID and DEPRECATED_TAXI_NODE_IDS[nodeID] then
        return true
    end
    if type(name) == "string" then
        local ln = name:lower()
        if ln:find("zzold", 1, true)
            or ln:find("[dnt]", 1, true)
            or ln:find("deprecated", 1, true)
            or ln:match("^dnt%s")
            or ln:match("^nyi%s")
        then
            return true
        end
    end
    return false
end

local function IsNighthavenDruidNode(nodeID, name)
    if nodeID and TravelNetwork.DRUID_ONLY_NODE_IDS[nodeID] then
        return true
    end
    if type(name) == "string" and name:lower():find("nighthaven", 1, true) ~= nil then
        return true
    end
    return false
end

TravelNetwork.EPL_PVP_TOWER_IDS = {
    [84] = true, -- Plaguewood Tower (only tower with Spectral Flight Master)
    [85] = true, -- Northpass Tower (landing-only)
    [86] = true, -- Eastwall Tower (landing-only)
    [87] = true, -- Crown Guard Tower (landing-only)
}

local EPL_TOWER_NAME_TOKENS = {
    { token = "plaguewood tower", id = 84 },
    { token = "northpass tower", id = 85 },
    { token = "eastwall tower", id = 86 },
    { token = "crown guard tower", id = 87 },
}

local function IsEplPvpTowerNode(nodeID, name)
    if nodeID and TravelNetwork.EPL_PVP_TOWER_IDS[nodeID] then
        return true
    end
    if type(name) == "string" then
        local ln = name:lower()
        for i = 1, #EPL_TOWER_NAME_TOKENS do
            if ln:find(EPL_TOWER_NAME_TOKENS[i].token, 1, true) ~= nil then
                return true
            end
        end
    end
    return false
end

function TravelNetwork:IsEplPvpTower(nodeOrID)
    if type(nodeOrID) == "table" then
        if nodeOrID.eplPvpTower == true then return true end
        return IsEplPvpTowerNode(nodeOrID.nodeID, nodeOrID.name)
    end
    return IsEplPvpTowerNode(nodeOrID, nil)
end

-- Map uiMapID -> continent instanceID (0 = EK, 1 = Kalimdor) for map-space coordinates
TravelNetwork.MAP_INSTANCE = {
    [1416] = 0, [1417] = 0, [1418] = 0, [1419] = 0, [1420] = 0, [1421] = 0, [1422] = 0,
    [1423] = 0, [1424] = 0, [1425] = 0, [1426] = 0, [1427] = 0, [1428] = 0, [1429] = 0,
    [1430] = 0, [1431] = 0, [1432] = 0, [1433] = 0, [1434] = 0, [1435] = 0, [1436] = 0,
    [1437] = 0, [1453] = 0, [1455] = 0, [1458] = 0, [2548] = 0,
    [1411] = 1, [1412] = 1, [1413] = 1, [1414] = 1, [1415] = 0, [1438] = 1, [1439] = 1,
    [1440] = 1, [1441] = 1, [1442] = 1, [1443] = 1, [1444] = 1, [1445] = 1, [1446] = 1,
    [1447] = 1, [1448] = 1, [1449] = 1, [1450] = 1, [1451] = 1, [1452] = 1, [1454] = 1,
    [1456] = 1, [1457] = 1, [2482] = 1, [2521] = 2521, [2652] = 1, [2257] = 369,
}

TravelNetwork.ZONE_NAMES = {
    [1411] = "Durotar", [1412] = "Mulgore", [1413] = "The Barrens", [1414] = "Kalimdor",
    [1415] = "Eastern Kingdoms", [1416] = "Alterac Mountains", [1417] = "Arathi Highlands",
    [1418] = "Badlands", [1419] = "Blasted Lands", [1420] = "Tirisfal Glades",
    [1421] = "Silverpine Forest", [1422] = "Western Plaguelands", [1423] = "Eastern Plaguelands",
    [1424] = "Hillsbrad Foothills", [1425] = "The Hinterlands", [1426] = "Dun Morogh",
    [1427] = "Searing Gorge", [1428] = "Burning Steppes", [1429] = "Elwynn Forest",
    [1430] = "Deadwind Pass", [1431] = "Duskwood", [1432] = "Loch Modan",
    [1433] = "Redridge Mountains", [1434] = "Stranglethorn Vale", [1435] = "Swamp of Sorrows",
    [1436] = "Westfall", [1437] = "Wetlands", [1438] = "Teldrassil", [1439] = "Darkshore",
    [1440] = "Ashenvale", [1441] = "Thousand Needles", [1442] = "Stonetalon Mountains",
    [1443] = "Desolace", [1444] = "Feralas", [1445] = "Dustwallow Marsh", [1446] = "Tanaris",
    [1447] = "Azshara", [1448] = "Felwood", [1449] = "Un'Goro Crater", [1450] = "Moonglade",
    [1451] = "Silithus", [1452] = "Winterspring", [1453] = "Stormwind City",
    [1454] = "Orgrimmar", [1455] = "Ironforge", [1456] = "Thunder Bluff",
    [1457] = "Darnassus", [1458] = "Undercity", [2257] = "Deeprun Tram",
    [2482] = "Mount Hyjal", [2521] = "Zephras Isle", [2548] = "Riverglades", [2652] = "Shen'dralas",
}

TravelNetwork._graphRevision = 0
TravelNetwork._flightRouteCache = {}
TravelNetwork._flightRouteCacheCount = 0
TravelNetwork._flightRouteCachePrev = {}
TravelNetwork.FLIGHT_ROUTE_CACHE_MAX = 256
TravelNetwork._hostileHubsCache = {}
TravelNetwork._eliteHazardsCache = {}
TravelNetwork._crossingGraphCache = {}

function TravelNetwork:BumpGraphRevision()
    self._graphRevision = (self._graphRevision or 0) + 1
    self._flightRouteCache = {}
    self._flightRouteCacheCount = 0
    self._flightRouteCachePrev = {}
    self._hostileHubsCache = {}
    self._eliteHazardsCache = {}
    self._crossingGraphCache = {}
end

TravelNetwork.EXTRA_FACTION_HUBS = {
    -- Capitals (larger perimeters so perimeter roads don't clip outer guards)
    { id = "stormwind",         name = "Stormwind City",       faction = "Alliance", instanceID = 0, x = -8860.0,  y =   620.0, radius = 340 },
    { id = "ironforge",         name = "Ironforge",            faction = "Alliance", instanceID = 0, x = -4920.0,  y =  -945.0, radius = 260 },
    { id = "darnassus",         name = "Darnassus",            faction = "Alliance", instanceID = 1, x =  9950.0,  y =  2280.0, radius = 300 },
    { id = "orgrimmar",         name = "Orgrimmar",            faction = "Horde",    instanceID = 1, x =  1600.0,  y = -4380.0, radius = 340 },
    { id = "undercity",         name = "Undercity",            faction = "Horde",    instanceID = 0, x =  1680.0,  y =   240.0, radius = 280 },
    { id = "thunder_bluff",     name = "Thunder Bluff",        faction = "Horde",    instanceID = 1, x = -1280.0,  y =   130.0, radius = 260 },
    -- Notable faction settlements without flight masters or with extended guard perimeters
    { id = "goldshire",         name = "Goldshire",            faction = "Alliance", instanceID = 0, x = -9464.0,  y =    62.0, radius = 140 },
    { id = "kharanos",          name = "Kharanos",             faction = "Alliance", instanceID = 0, x = -5605.0,  y =  -530.0, radius = 140 },
    { id = "dolanaar",          name = "Dolanaar",             faction = "Alliance", instanceID = 1, x =  9802.0,  y =   956.0, radius = 140 },
    { id = "rebel_camp",        name = "Rebel Camp",           faction = "Alliance", instanceID = 0, x = -11330.0, y =  -210.0, radius = 130 },
    { id = "forest_song",       name = "Forest Song",          faction = "Alliance", instanceID = 1, x =  2840.0,  y = -3040.0, radius = 130 },
    { id = "theramore",         name = "Theramore Isle",       faction = "Alliance", instanceID = 1, x = -3780.0,  y = -4520.0, radius = 200 },
    { id = "feathermoon",       name = "Feathermoon",          faction = "Alliance", instanceID = 1, x = -4373.0,  y =  3336.0, radius = 180 },
    { id = "brill",             name = "Brill",                faction = "Horde",    instanceID = 0, x =  2240.0,  y =   280.0, radius = 150 },
    { id = "razor_hill",        name = "Razor Hill",           faction = "Horde",    instanceID = 1, x =   315.0,  y = -4740.0, radius = 150 },
    { id = "senjin_village",    name = "Sen'jin Village",      faction = "Horde",    instanceID = 1, x =  -820.0,  y = -4920.0, radius = 120 },
    { id = "bloodhoof_village", name = "Bloodhoof Village",    faction = "Horde",    instanceID = 1, x = -2330.0,  y =  -350.0, radius = 140 },
    { id = "silverwind_refuge", name = "Silverwind Refuge",    faction = "Horde",    instanceID = 1, x =  2460.0,  y = -1100.0, radius = 130 },
    { id = "camp_mojache",      name = "Camp Mojache",         faction = "Horde",    instanceID = 1, x = -4422.0,  y =   198.0, radius = 160 },
    { id = "orgrimmar_zep",     name = "Orgrimmar Zeppelin",   faction = "Horde",    instanceID = 1, x =  1330.0,  y = -4650.0, radius = 120 },
    { id = "undercity_zep",     name = "Undercity Zeppelin",   faction = "Horde",    instanceID = 0, x =  2066.0,  y =   285.0, radius = 120 },
}

TravelNetwork.ZONE_MOB_LEVELS = {
    -- Eastern Kingdoms (instanceID = 0)
    [1429] = { min = 1,  max = 12, instanceID = 0 }, -- Elwynn Forest
    [1426] = { min = 1,  max = 12, instanceID = 0 }, -- Dun Morogh
    [1420] = { min = 1,  max = 12, instanceID = 0 }, -- Tirisfal Glades
    [1436] = { min = 10, max = 20, instanceID = 0 }, -- Westfall
    [1432] = { min = 10, max = 20, eliteLevel = 19, instanceID = 0 }, -- Loch Modan
    [1421] = { min = 10, max = 20, eliteLevel = 22, instanceID = 0 }, -- Silverpine Forest
    [1433] = { min = 15, max = 25, eliteLevel = 26, instanceID = 0 }, -- Redridge Mountains
    [1431] = { min = 18, max = 30, eliteLevel = 35, instanceID = 0 }, -- Duskwood
    [1424] = { min = 20, max = 30, eliteLevel = 32, instanceID = 0 }, -- Hillsbrad Foothills
    [1437] = { min = 20, max = 30, eliteLevel = 31, instanceID = 0 }, -- Wetlands
    [1416] = { min = 30, max = 40, eliteLevel = 39, instanceID = 0 }, -- Alterac Mountains
    [1417] = { min = 30, max = 40, eliteLevel = 40, instanceID = 0 }, -- Arathi Highlands
    [1434] = { min = 30, max = 45, eliteLevel = 45, instanceID = 0 }, -- Stranglethorn Vale
    [1418] = { min = 35, max = 45, eliteLevel = 45, instanceID = 0 }, -- Badlands
    [1435] = { min = 35, max = 45, eliteLevel = 51, instanceID = 0 }, -- Swamp of Sorrows
    [2548] = { min = 37, max = 45, instanceID = 0 }, -- Riverglades
    [1425] = { min = 40, max = 50, eliteLevel = 51, instanceID = 0 }, -- The Hinterlands
    [1427] = { min = 43, max = 50, eliteLevel = 50, instanceID = 0 }, -- Searing Gorge
    [1419] = { min = 45, max = 55, eliteLevel = 60, instanceID = 0 }, -- Blasted Lands
    [1428] = { min = 50, max = 59, eliteLevel = 59, instanceID = 0 }, -- Burning Steppes
    [1422] = { min = 51, max = 58, eliteLevel = 58, instanceID = 0 }, -- Western Plaguelands
    [1423] = { min = 53, max = 60, eliteLevel = 60, instanceID = 0 }, -- Eastern Plaguelands
    [1430] = { min = 55, max = 60, eliteLevel = 60, instanceID = 0 }, -- Deadwind Pass
    [1453] = { min = 1,  max = 1,  safe = true, instanceID = 0 }, -- Stormwind City
    [1455] = { min = 1,  max = 1,  safe = true, instanceID = 0 }, -- Ironforge
    [1458] = { min = 1,  max = 1,  safe = true, instanceID = 0 }, -- Undercity
    -- Kalimdor (instanceID = 1)
    [1411] = { min = 1,  max = 12, instanceID = 1 }, -- Durotar
    [1412] = { min = 1,  max = 12, instanceID = 1 }, -- Mulgore
    [1438] = { min = 1,  max = 12, instanceID = 1 }, -- Teldrassil
    [1439] = { min = 10, max = 20, instanceID = 1 }, -- Darkshore
    [1413] = { min = 10, max = 25, eliteLevel = 25, instanceID = 1 }, -- The Barrens
    [1442] = { min = 15, max = 27, instanceID = 1 }, -- Stonetalon Mountains
    [1440] = { min = 18, max = 30, eliteLevel = 30, instanceID = 1 }, -- Ashenvale
    [1441] = { min = 25, max = 35, eliteLevel = 35, instanceID = 1 }, -- Thousand Needles
    [1443] = { min = 30, max = 40, eliteLevel = 40, instanceID = 1 }, -- Desolace
    [1445] = { min = 35, max = 45, eliteLevel = 44, instanceID = 1 }, -- Dustwallow Marsh
    [1444] = { min = 40, max = 50, eliteLevel = 50, instanceID = 1 }, -- Feralas
    [1446] = { min = 40, max = 50, eliteLevel = 50, instanceID = 1 }, -- Tanaris
    [1447] = { min = 45, max = 55, eliteLevel = 56, instanceID = 1 }, -- Azshara
    [1448] = { min = 48, max = 55, eliteLevel = 55, instanceID = 1 }, -- Felwood
    [1449] = { min = 48, max = 55, eliteLevel = 55, instanceID = 1 }, -- Un'Goro Crater
    [1450] = { min = 1,  max = 1,  safe = true, instanceID = 1 }, -- Moonglade
    [1452] = { min = 53, max = 60, eliteLevel = 61, instanceID = 1 }, -- Winterspring
    [1451] = { min = 55, max = 60, eliteLevel = 60, instanceID = 1 }, -- Silithus
    [2482] = { min = 55, max = 60, eliteLevel = 60, instanceID = 1 }, -- Mount Hyjal
    [2652] = { min = 35, max = 45, instanceID = 1 }, -- Shen'dralas
    [1454] = { min = 1,  max = 1,  safe = true, instanceID = 1 }, -- Orgrimmar
    [1456] = { min = 1,  max = 1,  safe = true, instanceID = 1 }, -- Thunder Bluff
    [1457] = { min = 1,  max = 1,  safe = true, instanceID = 1 }, -- Darnassus
    -- Zephras Isle (instanceID = 2991)
    [2521] = { min = 1,  max = 60, instanceID = 2991 },
}

TravelNetwork.ELITE_HAZARDS = {
    { id = "hearthglen",        name = "Hearthglen",        uiMapID = 1422, instanceID = 0, x =   2893.7, y = -1539.8, radius = 200, level = 56, elite = true },
    { id = "andorhal",          name = "Andorhal",          uiMapID = 1422, instanceID = 0, x =   1388.7, y = -1432.3, radius = 175, level = 54, elite = true },
    { id = "tyrs_hand",         name = "Tyrs Hand",         uiMapID = 1423, instanceID = 0, x =   1398.3, y = -5827.0, radius = 240, level = 58, elite = true },
    { id = "stratholme_gate",   name = "Stratholme Gate",   uiMapID = 1423, instanceID = 0, x =   3247.3, y = -3589.9, radius = 170, level = 58, elite = true },
    { id = "jintha_alor",       name = "Jintha-Alor",       uiMapID = 1425, instanceID = 0, x =   -407.0, y = -4000.5, radius = 220, level = 49, elite = true },
    { id = "stromgarde",        name = "Stromgarde Keep",   uiMapID = 1417, instanceID = 0, x =  -1645.3, y = -1838.7, radius = 210, level = 38, elite = true },
    { id = "alterac_ruins",     name = "Ruins of Alterac",  uiMapID = 1416, instanceID = 0, x =    548.0, y =  -392.7, radius = 180, level = 37, elite = true },
    { id = "stonewatch",        name = "Stonewatch Keep",   uiMapID = 1433, instanceID = 0, x =  -9371.4, y = -3114.0, radius = 170, level = 24, elite = true },
    { id = "grim_batol",        name = "Grim Batol",        uiMapID = 1437, instanceID = 0, x =  -4022.2, y = -3491.1, radius = 180, level = 30, elite = true },
    { id = "sunken_temple_ext", name = "Pool of Tears",     uiMapID = 1435, instanceID = 0, x = -10446.6, y = -3828.5, radius = 190, level = 50, elite = true },
    { id = "tainted_scar",      name = "The Tainted Scar",  uiMapID = 1419, instanceID = 0, x = -11571.7, y = -2347.2, radius = 210, level = 59, elite = true },
    { id = "pillar_of_ash",     name = "Pillar of Ash",     uiMapID = 1428, instanceID = 0, x =  -8065.9, y = -1702.0, radius = 180, level = 55, elite = true },
    { id = "dreadmaul_rock",    name = "Dreadmaul Rock",    uiMapID = 1428, instanceID = 0, x =  -7851.1, y = -2580.7, radius = 180, level = 56, elite = true },
    { id = "jaedenar",          name = "Jaedenar",          uiMapID = 1448, instanceID = 1, x =   4871.7, y =  -485.8, radius = 190, level = 53, elite = true },
    { id = "darkwhisper_gorge", name = "Darkwhisper Gorge", uiMapID = 1452, instanceID = 1, x =   4936.0, y = -4434.7, radius = 210, level = 60, elite = true },
    { id = "mazthoril",         name = "Mazthoril",         uiMapID = 1452, instanceID = 1, x =   6119.3, y = -4363.7, radius = 170, level = 58, elite = true },
    { id = "hive_regal",        name = "Hive Regal",        uiMapID = 1451, instanceID = 1, x =  -7654.1, y =   552.0, radius = 190, level = 59, elite = true },
    { id = "hive_zora",         name = "Hive Zora",         uiMapID = 1451, instanceID = 1, x =  -7235.9, y =  1422.8, radius = 180, level = 58, elite = true },
    { id = "hive_ashi",         name = "Hive Ashi",         uiMapID = 1451, instanceID = 1, x =  -6469.4, y =   865.5, radius = 180, level = 58, elite = true },
    { id = "wyrmbog",           name = "Wyrmbog",           uiMapID = 1445, instanceID = 1, x =  -4623.3, y = -3705.0, radius = 200, level = 43, elite = true },
}

--- Returns level-range and elite metadata for a zone uiMapID (walking parent maps and C_Map.GetMapLevels fallback).
function TravelNetwork:GetZoneMobInfo(uiMapID)
    if not uiMapID then return nil end
    local info = self.ZONE_MOB_LEVELS[uiMapID]
    if info then return info end
    local cmap = _G.C_Map
    if cmap and type(cmap.GetMapInfo) == "function" then
        local curID = uiMapID
        for _ = 1, 3 do
            local ok, mi = pcall(cmap.GetMapInfo, curID)
            local parentID = ok and type(mi) == "table" and mi.parentMapID or nil
            if type(parentID) ~= "number" or parentID <= 0 or parentID == curID then
                break
            end
            info = self.ZONE_MOB_LEVELS[parentID]
            if info then return info end
            curID = parentID
        end
    end
    if cmap and type(cmap.GetMapLevels) == "function" then
        local ok, minL, maxL = pcall(cmap.GetMapLevels, uiMapID)
        if ok and type(minL) == "number" and type(maxL) == "number" and minL > 0 and maxL >= minL then
            self._retailZoneMobCache = self._retailZoneMobCache or {}
            local cached = self._retailZoneMobCache[uiMapID]
            if cached and cached.min == minL and cached.max == maxL then
                return cached
            end
            local tbl = { min = minL, max = maxL }
            self._retailZoneMobCache[uiMapID] = tbl
            return tbl
        end
    end
    return nil
end

--- Returns outdoor elite strongholds on an instance scaled by discrepancy against playerLevel.
function TravelNetwork:GetEliteHazards(instanceID, playerLevel)
    if type(playerLevel) ~= "number" or playerLevel <= 0 then
        return {}
    end
    local lvBucket = math.floor(playerLevel)
    self._eliteHazardsCache = self._eliteHazardsCache or {}
    local cacheKey = tostring(instanceID or "all") .. ":" .. tostring(lvBucket)
    if self._eliteHazardsCache[cacheKey] then
        return self._eliteHazardsCache[cacheKey]
    end
    local out = {}
    for _, h in ipairs(self.ELITE_HAZARDS or {}) do
        if instanceID == nil or h.instanceID == instanceID then
            local isElite = (h.elite ~= false)
            local outlevelCutoff = isElite and 10 or 6
            if lvBucket < (h.level + outlevelCutoff) then
                local diff = h.level - lvBucket
                local scale = (diff >= 4 and 1.35) or (diff >= 0 and 1.15) or 0.95
                out[#out + 1] = {
                    id = h.id,
                    name = h.name,
                    uiMapID = h.uiMapID,
                    instanceID = h.instanceID,
                    x = h.x,
                    y = h.y,
                    radius = math.floor((h.radius or 180) * scale + 0.5),
                    level = h.level,
                    elite = isElite,
                }
            end
        end
    end
    self._eliteHazardsCache[cacheKey] = out
    return out
end

--- Returns hostile major cities and settlements to route around on an instance for a player faction.
function TravelNetwork:GetHostileHubs(playerFaction, instanceID)
    if playerFaction ~= "Alliance" and playerFaction ~= "Horde" then
        return {}
    end
    self._hostileHubsCache = self._hostileHubsCache or {}
    local cacheKey = playerFaction .. ":" .. tostring(instanceID or "all")
    if self._hostileHubsCache[cacheKey] then
        return self._hostileHubsCache[cacheKey]
    end

    local enemyFaction = (playerFaction == "Alliance") and "Horde" or "Alliance"
    local hubs = {}
    local sharedLimitSq = 320 * 320
    local dupLimitSq = 220 * 220

    for _, h in ipairs(self.EXTRA_FACTION_HUBS or {}) do
        if h.faction == enemyFaction and (instanceID == nil or h.instanceID == instanceID) then
            hubs[#hubs + 1] = {
                id = h.id,
                name = h.name,
                faction = h.faction,
                instanceID = h.instanceID,
                x = h.x,
                y = h.y,
                radius = h.radius or 145,
            }
        end
    end

    local fpIDs = {}
    for nodeID in pairs(self.FLIGHT_NODES or {}) do
        fpIDs[#fpIDs + 1] = nodeID
    end
    table.sort(fpIDs, function(a, b) return tostring(a) < tostring(b) end)

    for _, nodeID in ipairs(fpIDs) do
        local node = self.FLIGHT_NODES[nodeID]
        if node and not node.druidOnly and node.faction == enemyFaction
            and (instanceID == nil or node.instanceID == instanceID)
            and type(node.x) == "number" and type(node.y) == "number"
        then
            local isSharedOrNeutral = false
            for _, other in pairs(self.FLIGHT_NODES or {}) do
                if other and other ~= node and not other.druidOnly
                    and other.instanceID == node.instanceID
                    and type(other.x) == "number" and type(other.y) == "number"
                    and (other.faction == "Neutral" or other.faction ~= enemyFaction)
                then
                    local dx = node.x - other.x
                    local dy = node.y - other.y
                    if (dx * dx + dy * dy) <= sharedLimitSq
                        or (other.uiMapID == node.uiMapID and other.name == node.name)
                    then
                        isSharedOrNeutral = true
                        break
                    end
                end
            end

            if not isSharedOrNeutral then
                local alreadyCovered = false
                for _, existing in ipairs(hubs) do
                    if existing.instanceID == node.instanceID then
                        local dx = node.x - existing.x
                        local dy = node.y - existing.y
                        if (dx * dx + dy * dy) <= dupLimitSq then
                            alreadyCovered = true
                            break
                        end
                    end
                end
                if not alreadyCovered then
                    hubs[#hubs + 1] = {
                        id = "fp_" .. tostring(nodeID),
                        name = node.name,
                        faction = node.faction,
                        instanceID = node.instanceID,
                        x = node.x,
                        y = node.y,
                        radius = 145,
                    }
                end
            end
        end
    end

    self._hostileHubsCache[cacheKey] = hubs
    return hubs
end

function TravelNetwork:IsTransitSubInstance(instanceID, uiMapID)
    if instanceID == 369 or uiMapID == 2257 then
        return true
    end
    for _, tr in ipairs(self.TRANSPORTS or {}) do
        if (instanceID ~= nil and tr.transitInstanceIDs and tr.transitInstanceIDs[instanceID])
            or (uiMapID ~= nil and tr.transitMapIDs and tr.transitMapIDs[uiMapID])
        then
            return true
        end
    end
    return false
end

function TravelNetwork:GetTransitSubInstanceTransport(instanceID, uiMapID)
    for _, tr in ipairs(self.TRANSPORTS or {}) do
        if (instanceID ~= nil and tr.transitInstanceIDs and tr.transitInstanceIDs[instanceID])
            or (uiMapID ~= nil and tr.transitMapIDs and tr.transitMapIDs[uiMapID])
        then
            return tr
        end
    end
    return nil
end

TravelNetwork.TRANSPORTS = {
    -- Alliance Boats (Auberdine <-> Stormwind; One-way 3-stop loop: Auberdine -> Menethil -> Southshore -> Auberdine; Menethil <-> Theramore)
    {
        id = "boat_stormwind_auberdine",
        kind = "boat",
        label = "Boat: Stormwind Harbor <-> Auberdine",
        forwardLabel = "Boat: Stormwind Harbor -> Auberdine",
        backwardLabel = "Boat: Auberdine -> Stormwind Harbor",
        forwardApproachLabel = "Go to Stormwind Harbor Pier (Auberdine Boat)",
        backwardApproachLabel = "Go to Auberdine West Pier (Stormwind Boat)",
        faction = "Alliance",
        bidirectional = true,
        from = { uiMapID = 1453, instanceID = 0, x = -8646.0, y = 1331.1, z = 6, mapX = 22.55, mapY = 56.13 },
        to   = { uiMapID = 1439, instanceID = 1, x = 6542.6,  y = 926.2,  z = 6, mapX = 30.77, mapY = 41.01 },
        seconds = 180,
    },
    {
        id = "boat_auberdine_menethil",
        kind = "boat",
        label = "Boat: Auberdine -> Menethil Harbor",
        forwardLabel = "Boat: Auberdine -> Menethil Harbor",
        forwardApproachLabel = "Go to Auberdine South Pier (Menethil/Southshore Boat)",
        faction = "Alliance",
        bidirectional = false,
        from = { uiMapID = 1439, instanceID = 1, x = 6420.3,  y = 821.4,  z = 6, mapX = 32.37, mapY = 43.81 },
        to   = { uiMapID = 1437, instanceID = 0, x = -3723.4, y = -581.5, z = 5, mapX = 4.64,  mapY = 57.16 },
        seconds = 290,
    },
    {
        id = "boat_menethil_southshore",
        kind = "boat",
        label = "Boat: Menethil Harbor -> Southshore",
        forwardLabel = "Boat: Menethil Harbor -> Southshore",
        forwardApproachLabel = "Go to Menethil North Pier (Southshore/Auberdine Boat)",
        faction = "Alliance",
        bidirectional = false,
        from = { uiMapID = 1437, instanceID = 0, x = -3723.4, y = -581.5, z = 5, mapX = 4.64,  mapY = 57.16 },
        to   = { uiMapID = 1424, instanceID = 0, x = -1088.0, y = -550.3, z = 6, mapX = 50.53, mapY = 69.75 },
        seconds = 160,
    },
    {
        id = "boat_southshore_auberdine",
        kind = "boat",
        label = "Boat: Southshore -> Auberdine",
        forwardLabel = "Boat: Southshore -> Auberdine",
        forwardApproachLabel = "Go to Southshore Pier (Auberdine Boat)",
        faction = "Alliance",
        bidirectional = false,
        from = { uiMapID = 1424, instanceID = 0, x = -1088.0, y = -550.3, z = 6, mapX = 50.53, mapY = 69.75 },
        to   = { uiMapID = 1439, instanceID = 1, x = 6420.3,  y = 821.4,  z = 6, mapX = 32.37, mapY = 43.81 },
        seconds = 300,
    },
    {
        id = "boat_auberdine_southshore",
        kind = "boat",
        label = "Boat: Auberdine -> Southshore (via Menethil)",
        forwardLabel = "Boat: Auberdine -> Southshore (via Menethil)",
        forwardApproachLabel = "Go to Auberdine South Pier (Menethil/Southshore Boat)",
        faction = "Alliance",
        bidirectional = false,
        from = { uiMapID = 1439, instanceID = 1, x = 6420.3,  y = 821.4,  z = 6, mapX = 32.37, mapY = 43.81 },
        to   = { uiMapID = 1424, instanceID = 0, x = -1088.0, y = -550.3, z = 6, mapX = 50.53, mapY = 69.75 },
        seconds = 450,
    },
    {
        id = "boat_menethil_auberdine_via_ss",
        kind = "boat",
        label = "Boat: Menethil Harbor -> Auberdine (via Southshore)",
        forwardLabel = "Boat: Menethil Harbor -> Auberdine (via Southshore)",
        forwardApproachLabel = "Go to Menethil North Pier (Southshore/Auberdine Boat)",
        faction = "Alliance",
        bidirectional = false,
        from = { uiMapID = 1437, instanceID = 0, x = -3723.4, y = -581.5, z = 5, mapX = 4.64,  mapY = 57.16 },
        to   = { uiMapID = 1439, instanceID = 1, x = 6420.3,  y = 821.4,  z = 6, mapX = 32.37, mapY = 43.81 },
        seconds = 460,
    },
    {
        id = "boat_menethil_theramore",
        kind = "boat",
        label = "Boat: Menethil Harbor <-> Theramore",
        forwardLabel = "Boat: Menethil Harbor -> Theramore",
        backwardLabel = "Boat: Theramore -> Menethil Harbor",
        forwardApproachLabel = "Go to Menethil South Pier (Theramore Boat)",
        backwardApproachLabel = "Go to Theramore Pier (Menethil Boat)",
        faction = "Alliance",
        bidirectional = true,
        from = { uiMapID = 1437, instanceID = 0, x = -3898.4, y = -600.1,  z = 5, mapX = 5.09,  mapY = 63.51 },
        to   = { uiMapID = 1445, instanceID = 1, x = -4005.6, y = -4728.8, z = 5, mapX = 71.50, mapY = 56.35 },
        seconds = 370,
    },
    {
        id = "boat_auberdine_ruttheran",
        kind = "boat",
        label = "Boat: Auberdine <-> Rut'theran Village",
        forwardLabel = "Boat: Auberdine -> Rut'theran Village",
        backwardLabel = "Boat: Rut'theran Village -> Auberdine",
        forwardApproachLabel = "Go to Auberdine North Pier (Rut'theran Boat)",
        backwardApproachLabel = "Go to Rut'theran Pier (Auberdine Boat)",
        faction = "Alliance",
        bidirectional = true,
        from = { uiMapID = 1439, instanceID = 1, x = 6581.0,  y = 768.4,  z = 6, mapX = 33.18, mapY = 40.13 },
        to   = { uiMapID = 1438, instanceID = 1, x = 8549.2,  y = 1020.3, z = 6, mapX = 54.88, mapY = 96.71 },
        seconds = 190,
    },
    -- Teldrassil Portal Tree (Rut'theran Village <-> Darnassus)
    {
        id = "portal_ruttheran_darnassus",
        kind = "portal",
        label = "Portal: Rut'theran Village <-> Darnassus",
        forwardLabel = "Take Portal to Darnassus",
        backwardLabel = "Take Portal to Rut'theran Village",
        forwardApproachLabel = "Go to Portal Tree (Rut'theran Village)",
        backwardApproachLabel = "Go to Portal Tree (Darnassus)",
        faction = nil,
        bidirectional = true,
        from = { uiMapID = 1438, instanceID = 1, x = 8799.4, y = 969.8,  z = 30.2,   mapX = 55.9, mapY = 89.8 },
        to   = { uiMapID = 1457, instanceID = 1, x = 9946.3, y = 2613.0, z = 1316.5, mapX = 30.5, mapY = 41.4 },
        seconds = 6,
    },
    {
        id = "portal_dalaran_stormwind",
        kind = "portal",
        label = "Portal: Dalaran -> Stormwind",
        forwardLabel = "Take Portal to Stormwind",
        forwardApproachLabel = "Go to Stormwind Portal (Dalaran)",
        faction = "Alliance",
        race = "Skyborne",
        bidirectional = false,
        from = { uiMapID = 1416, instanceID = 0, x = 450.8,   y = 446.2, mapX = 12.04, mapY = 56.21 },
        to   = { uiMapID = 1453, instanceID = 0, x = -9000.0, y = 856.4, mapX = 49.87, mapY = 86.67 },
        seconds = 10,
    },
    -- Neutral Boats & Forever Ferries / Skyships
    {
        id = "boat_bootybay_ratchet",
        kind = "boat",
        label = "Boat: Booty Bay <-> Ratchet",
        forwardLabel = "Boat: Booty Bay -> Ratchet",
        backwardLabel = "Boat: Ratchet -> Booty Bay",
        forwardApproachLabel = "Go to Booty Bay Pier (Ratchet Boat)",
        backwardApproachLabel = "Go to Ratchet Pier (Booty Bay Boat)",
        faction = nil,
        bidirectional = true,
        from = { uiMapID = 1434, instanceID = 0, x = -14281.1, y = 564.9,   z = 7, mapX = 25.95, mapY = 73.16 },
        to   = { uiMapID = 1413, instanceID = 1, x = -997.4,   y = -3823.9, z = 6, mapX = 63.62, mapY = 38.63 },
        seconds = 250,
    },
    {
        id = "boat_steamwheedle_powderfuse",
        kind = "boat",
        label = "Boat: Steamwheedle Port <-> Powderfuse Port",
        forwardLabel = "Boat: Steamwheedle Port -> Powderfuse Port",
        backwardLabel = "Boat: Powderfuse Port -> Steamwheedle Port",
        forwardApproachLabel = "Go to Steamwheedle Pier (Powderfuse Boat)",
        backwardApproachLabel = "Go to Powderfuse Pier (Steamwheedle Boat)",
        faction = nil,
        bidirectional = true,
        from = { uiMapID = 1446, instanceID = 1, x = -6932.5, y = -4950.8, mapX = 68.58, mapY = 22.99 },
        to   = { uiMapID = 2548, instanceID = 0, x = -8232.4, y = -5800.8, mapX = 80.60, mapY = 54.61 },
        seconds = 90,
    },
    {
        id = "ferry_feathermoon",
        kind = "boat",
        label = "Ferry: Feathermoon Isle <-> Feralas Mainland",
        forwardLabel = "Ferry: Feathermoon Isle -> Feralas Mainland",
        backwardLabel = "Ferry: Feralas Mainland -> Feathermoon Isle",
        forwardApproachLabel = "Go to Feathermoon Pier (Mainland Boat)",
        backwardApproachLabel = "Go to Feralas Pier (Feathermoon Boat)",
        faction = "Alliance",
        bidirectional = true,
        from = { uiMapID = 1444, instanceID = 1, x = -4197.3, y = 3286.5, mapX = 31.01, mapY = 39.51 },
        to   = { uiMapID = 1444, instanceID = 1, x = -4347.9, y = 2444.1, mapX = 43.13, mapY = 42.76 },
        seconds = 75,
    },
    {
        id = "skyship_valanaar_dalaran",
        kind = "zeppelin",
        label = "Skyship: Valanaar Skydocks <-> Dalaran",
        forwardLabel = "Skyship: Valanaar Skydocks -> Dalaran",
        backwardLabel = "Skyship: Dalaran -> Valanaar Skydocks",
        forwardApproachLabel = "Go to Zephras Dock (Alterac Boat)",
        backwardApproachLabel = "Go to Alterac Dock (Zephras Boat)",
        faction = "Alliance",
        bidirectional = true,
        from = { uiMapID = 2521, instanceID = 2521, x = 65.81, y = 83.41, z = 644, mapX = 65.81, mapY = 83.41, coordSpace = "map" },
        to   = { uiMapID = 1416, instanceID = 0, x = 528.8, y = 429.9, z = 110, mapX = 12.62, mapY = 52.03 },
        seconds = 180,
    },
    {
        id = "skyship_valanaar_skywatcher",
        kind = "zeppelin",
        label = "Skyship: Valanaar Skydocks <-> Skywatcher Plateau",
        forwardLabel = "Skyship: Valanaar Skydocks -> Skywatcher Plateau",
        backwardLabel = "Skyship: Skywatcher Plateau -> Valanaar Skydocks",
        forwardApproachLabel = "Go to Zephras Zeppelin Tower (Mulgore)",
        backwardApproachLabel = "Go to Mulgore Zeppelin Tower (Zephras)",
        faction = "Horde",
        bidirectional = true,
        from = { uiMapID = 2521, instanceID = 2521, x = 57.91, y = 80.78, z = 663, mapX = 57.91, mapY = 80.78, coordSpace = "map" },
        to   = { uiMapID = 1412, instanceID = 1, x = -790.0, y = 368.3, z = 190, mapX = 34.30, mapY = 25.76 },
        seconds = 180,
    },
    -- Horde Zeppelins
    {
        id = "zep_undercity_orgrimmar",
        kind = "zeppelin",
        label = "Zeppelin: Undercity <-> Orgrimmar",
        forwardLabel = "Zeppelin: Undercity -> Orgrimmar",
        backwardLabel = "Zeppelin: Orgrimmar -> Undercity",
        forwardApproachLabel = "Go to Undercity Zeppelin Tower (Orgrimmar)",
        backwardApproachLabel = "Go to Orgrimmar Zeppelin Tower (Undercity)",
        faction = "Horde",
        bidirectional = true,
        from = { uiMapID = 1420, instanceID = 0, x = 2089.6, y = 281.3,   z = 58, mapX = 60.6, mapY = 58.9 },
        to   = { uiMapID = 1411, instanceID = 1, x = 1333.0, y = -4624.0, z = 24, mapX = 51.0, mapY = 13.9 },
        seconds = 300,
    },
    {
        id = "zep_orgrimmar_gromgol",
        kind = "zeppelin",
        label = "Zeppelin: Orgrimmar <-> Grom'gol",
        forwardLabel = "Zeppelin: Orgrimmar -> Grom'gol",
        backwardLabel = "Zeppelin: Grom'gol -> Orgrimmar",
        forwardApproachLabel = "Go to Orgrimmar Zeppelin Tower (Grom'gol)",
        backwardApproachLabel = "Go to Grom'gol Zeppelin Tower (Orgrimmar)",
        faction = "Horde",
        bidirectional = true,
        from = { uiMapID = 1411, instanceID = 1, x = 1357.1,   y = -4643.3, z = 54, mapX = 50.7, mapY = 12.8 },
        to   = { uiMapID = 1434, instanceID = 0, x = -12449.3, y = 223.5,   z = 32, mapX = 31.3, mapY = 30.1 },
        seconds = 250,
    },
    {
        id = "zep_undercity_gromgol",
        kind = "zeppelin",
        label = "Zeppelin: Undercity <-> Grom'gol",
        forwardLabel = "Zeppelin: Undercity -> Grom'gol",
        backwardLabel = "Zeppelin: Grom'gol -> Undercity",
        forwardApproachLabel = "Go to Undercity Zeppelin Tower (Grom'gol)",
        backwardApproachLabel = "Go to Grom'gol Zeppelin Tower (Undercity)",
        faction = "Horde",
        bidirectional = true,
        from = { uiMapID = 1420, instanceID = 0, x = 2057.1,   y = 236.2, z = 52.1, mapX = 61.9, mapY = 59.1 },
        to   = { uiMapID = 1434, instanceID = 0, x = -12411.0, y = 204.4, z = 32,   mapX = 31.6, mapY = 29.2 },
        seconds = 240,
    },
    -- Deeprun Tram (Stormwind <-> Ironforge)
    {
        id = "tram_stormwind_ironforge",
        kind = "tram",
        label = "Deeprun Tram: Stormwind <-> Ironforge",
        forwardLabel = "Deeprun Tram: Stormwind -> Ironforge",
        backwardLabel = "Deeprun Tram: Ironforge -> Stormwind",
        forwardApproachLabel = "Go to Deeprun Tram Entrance (Dwarven District)",
        backwardApproachLabel = "Go to Deeprun Tram Entrance (Tinker Town)",
        faction = "Alliance",
        bidirectional = true,
        transitInstanceIDs = { [369] = true },
        transitMapIDs = { [2257] = true },
        from = { uiMapID = 1453, instanceID = 0, x = -8397.8, y = 565.7,   mapX = 66.6, mapY = 34.7 },
        to   = { uiMapID = 1455, instanceID = 0, x = -4834.1, y = -1290.7, z = 501.9, mapX = 73.0, mapY = 50.2 },
        seconds = 95,
    },
}

TravelNetwork.TELEPORTS = {
    { spellID = 18960, name = "Teleport: Moonglade", classFile = "DRUID", castSeconds = 12, to = { uiMapID = 1450, instanceID = 1, x = 7995.56, y = -2679.75, mapX = 56.2, mapY = 32.0 } },
    { spellID = 3561,  name = "Teleport: Stormwind", faction = "Alliance", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1453, instanceID = 0, x = -8998.14, y = 861.25, mapX = 40.0, mapY = 79.0 } },
    { spellID = 3562,  name = "Teleport: Ironforge", faction = "Alliance", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1455, instanceID = 0, x = -4613.71, y = -915.29, z = 502.0, mapX = 27.0, mapY = 7.0 } },
    { spellID = 3565,  name = "Teleport: Darnassus", faction = "Alliance", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1457, instanceID = 1, x = 9656.54,  y = 2518.26, mapX = 40.0, mapY = 82.0 } },
    { spellID = 49359, name = "Teleport: Theramore", faction = "Alliance", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1445, instanceID = 1, x = -3760.00, y = -4450.00, mapX = 65.8, mapY = 49.0 } },
    { spellID = 3567,  name = "Teleport: Orgrimmar", faction = "Horde", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1454, instanceID = 1, x = 1676.21,  y = -4315.29, mapX = 45.3, mapY = 63.7 } },
    { spellID = 3563,  name = "Teleport: Undercity", faction = "Horde", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1458, instanceID = 0, x = 1773.42,  y = 61.74,   z = -60.8, mapX = 85.0, mapY = 26.0 } },
    { spellID = 3566,  name = "Teleport: Thunder Bluff", faction = "Horde", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1456, instanceID = 1, x = -967.38,  y = 284.82,   mapX = 22.0, mapY = 14.0 } },
    { spellID = 49358, name = "Teleport: Stonard", faction = "Horde", classFile = "MAGE", castSeconds = 12, to = { uiMapID = 1435, instanceID = 0, x = -10457.29, y = -3280.34, mapX = 46.1, mapY = 54.7 } },
}

TravelNetwork.ITEM_TELEPORTS = {
    { itemID = 18984, name = "Dimensional Ripper - Everlook", castSeconds = 10, to = { uiMapID = 1452, instanceID = 1, x = 6725.0, y = -4670.0, mapX = 61.3, mapY = 38.8 } },
    { itemID = 18986, name = "Ultrasafe Transporter: Gadgetzan", castSeconds = 10, to = { uiMapID = 1446, instanceID = 1, x = -7160.0, y = -3760.0, mapX = 51.0, mapY = 29.0 } },
    { itemID = 65360, name = "Cloak of Coordination (Stormwind)", faction = "Alliance", castSeconds = 10, to = { uiMapID = 1453, instanceID = 0, x = -8840.0, y = 620.0, mapX = 63.0, mapY = 73.0 } },
    { itemID = 63206, name = "Wrap of Unity (Stormwind)", faction = "Alliance", castSeconds = 10, to = { uiMapID = 1453, instanceID = 0, x = -8840.0, y = 620.0, mapX = 63.0, mapY = 73.0 } },
    { itemID = 63352, name = "Shroud of Cooperation (Stormwind)", faction = "Alliance", castSeconds = 10, to = { uiMapID = 1453, instanceID = 0, x = -8840.0, y = 620.0, mapX = 63.0, mapY = 73.0 } },
    { itemID = 65274, name = "Cloak of Coordination (Orgrimmar)", faction = "Horde", castSeconds = 10, to = { uiMapID = 1454, instanceID = 1, x = 1610.0, y = -4400.0, mapX = 49.0, mapY = 70.0 } },
    { itemID = 63207, name = "Wrap of Unity (Orgrimmar)", faction = "Horde", castSeconds = 10, to = { uiMapID = 1454, instanceID = 1, x = 1610.0, y = -4400.0, mapX = 49.0, mapY = 70.0 } },
    { itemID = 63353, name = "Shroud of Cooperation (Orgrimmar)", faction = "Horde", castSeconds = 10, to = { uiMapID = 1454, instanceID = 1, x = 1610.0, y = -4400.0, mapX = 49.0, mapY = 70.0 } },
}

-- Build deterministic lookup of one primary non-Druid anchor flight node per uiMapID for offline cross-zone estimation
local ZONE_ANCHORS = {}
local sortedAnchorIDs = {}
for id in pairs(TravelNetwork.FLIGHT_NODES) do
    if type(id) == "number" then sortedAnchorIDs[#sortedAnchorIDs + 1] = id end
end
table.sort(sortedAnchorIDs)
local COMPACT_CAPITAL_MAPS = {
    [1453] = true, [1454] = true, [1455] = true,
    [1456] = true, [1457] = true, [1458] = true,
}
for _, id in ipairs(sortedAnchorIDs) do
    local node = TravelNetwork.FLIGHT_NODES[id]
    if node.uiMapID and node.uiMapID ~= 2482 and node.uiMapID ~= 2652
        and not COMPACT_CAPITAL_MAPS[node.uiMapID]
        and not ZONE_ANCHORS[node.uiMapID]
    then
        ZONE_ANCHORS[node.uiMapID] = node
    end
end
ZONE_ANCHORS[2521] = ZONE_ANCHORS[2521] or {
    uiMapID = 2521,
    instanceID = 2521,
    x = 0,
    y = 0,
    mapX = 50,
    mapY = 50,
    pctScale = 30,
}

-- Exact zone-to-world bounding rects (matches LibAPRNavigation Geography.lua) for accurate map->world projection offline and without C_Map jitter.
TravelNetwork.ZONE_BOUNDS = {
    [1411] = { c = 1, top = 1808.333, bottom = -1716.667, left = -1962.5, right = -7250 },
    [1412] = { c = 1, top = 266.666, bottom = -3835.416, left = 2479.167, right = -3675 },
    [1413] = { c = 1, top = 1612.5, bottom = -5143.75, left = 2622.917, right = -7510.417 },
    [1416] = { c = 0, top = 1500, bottom = -366.667, left = 783.333, right = -2016.667 },
    [1417] = { c = 0, top = -133.333, bottom = -2533.333, left = -866.667, right = -4466.667 },
    [1418] = { c = 0, top = -5889.583, bottom = -7547.917, left = -2079.167, right = -4566.667 },
    [1419] = { c = 0, top = -10566.666, bottom = -12800, left = -1241.667, right = -4591.667 },
    [1420] = { c = 0, top = 3837.5, bottom = 825, left = 3033.333, right = -1485.417 },
    [1421] = { c = 0, top = 1666.667, bottom = -1133.333, left = 3450, right = -750 },
    [1422] = { c = 0, top = 3366.667, bottom = 500, left = 416.667, right = -3883.333 },
    [1423] = { c = 0, top = 3691.667, bottom = 825, left = -2256.25, right = -6558.334 },
    [1424] = { c = 0, top = 400, bottom = -1733.333, left = 1066.667, right = -2133.333 },
    [1425] = { c = 0, top = 1466.667, bottom = -1100, left = -1575, right = -5425 },
    [1426] = { c = 0, top = -3877.083, bottom = -7160.417, left = 1802.083, right = -3122.917 },
    [1427] = { c = 0, top = -6100, bottom = -7587.5, left = -322.917, right = -2554.167 },
    [1428] = { c = 0, top = -7031.25, bottom = -8983.333, left = -266.667, right = -3195.833 },
    [1429] = { c = 0, top = -7939.583, bottom = -10254.166, left = 1535.417, right = -1935.417 },
    [1430] = { c = 0, top = -9866.666, bottom = -11533.333, left = -833.333, right = -3333.333 },
    [1431] = { c = 0, top = -9716.666, bottom = -11516.666, left = 833.333, right = -1866.667 },
    [1432] = { c = 0, top = -4487.5, bottom = -6327.083, left = -1993.75, right = -4752.083 },
    [1433] = { c = 0, top = -8575, bottom = -10022.916, left = -1681.25, right = -3852.084 },
    [1434] = { c = 0, top = -11168.75, bottom = -15422.916, left = 2220.833, right = -4160.417 },
    [1435] = { c = 0, top = -9620.833, bottom = -11150, left = -2222.917, right = -4516.667 },
    [1436] = { c = 0, top = -9400, bottom = -11733.333, left = 3016.667, right = -483.333 },
    [1437] = { c = 0, top = -2147.917, bottom = -4904.167, left = -389.583, right = -4525 },
    [1438] = { c = 1, top = 11831.25, bottom = 8437.5, left = 3814.583, right = -1277.083 },
    [1439] = { c = 1, top = 8333.333, bottom = 3966.667, left = 2941.667, right = -3608.333 },
    [1440] = { c = 1, top = 4672.917, bottom = 829.167, left = 1700, right = -4066.667 },
    [1441] = { c = 1, top = -3966.667, bottom = -6900, left = -433.333, right = -4833.333 },
    [1442] = { c = 1, top = 2916.667, bottom = -339.583, left = 3245.833, right = -1637.5 },
    [1443] = { c = 1, top = 452.083, bottom = -2545.833, left = 4233.333, right = -262.5 },
    [1444] = { c = 1, top = -2366.667, bottom = -7000, left = 5441.667, right = -1508.333 },
    [1445] = { c = 1, top = -2033.333, bottom = -5533.333, left = -975, right = -6225 },
    [1446] = { c = 1, top = -5875, bottom = -10475, left = -218.75, right = -7118.75 },
    [1447] = { c = 1, top = 5341.667, bottom = 1960.417, left = -3277.083, right = -8347.916 },
    [1448] = { c = 1, top = 7133.333, bottom = 3300, left = 1641.667, right = -4108.333 },
    [1449] = { c = 1, top = -5966.667, bottom = -8433.333, left = 533.333, right = -3166.667 },
    [1450] = { c = 1, top = 8491.666, bottom = 6952.083, left = -1381.25, right = -3689.583 },
    [1451] = { c = 1, top = -5958.334, bottom = -8281.25, left = 2537.5, right = -945.834 },
    [1452] = { c = 1, top = 8533.333, bottom = 3800, left = -316.667, right = -7416.667 },
    [1453] = { c = 0, top = -7995.83, bottom = -9154.17, left = 1722.92, right = -14.584 },
    [1454] = { c = 1, top = 2273.877, bottom = 1338.461, left = -3680.601, right = -5083.206 },
    [1455] = { c = 0, top = -4569.241, bottom = -5096.846, left = -713.591, right = -1504.216 },
    [1456] = { c = 1, top = -850, bottom = -1545.833, left = 516.667, right = -527.083 },
    [1457] = { c = 1, top = 10238.316, bottom = 9532.587, left = 2938.363, right = 1880.03 },
    [1458] = { c = 0, top = 1877.945, bottom = 1237.841, left = 873.193, right = -86.182 },
    [1414] = { c = 1, top = 12800, bottom = -11733.333, left = 17066.667, right = -19733.333 },
    [1415] = { c = 0, top = 7466.667, bottom = -16000, left = 16000, right = -19200 },
    [2482] = { c = 1, top = 6304.167, bottom = 3989.583, left = -922.917, right = -4395.833 },
    [2521] = { c = 2991, top = 4956.25, bottom = 1247.917, left = 4231.25, right = -1331.25 },
    [2548] = { c = 0, top = -6466.666, bottom = -9700, left = -1891.666, right = -6741.666 },
    [2652] = { c = 1, top = -1900, bottom = -3266.667, left = 2025, right = -25 },
}

function TravelNetwork:ExactMapToWorld(uiMapID, mx, my, instanceID)
    local bounds = self.ZONE_BOUNDS and uiMapID and self.ZONE_BOUNDS[uiMapID]
    if not bounds or not IsSafeNumber(mx) or not IsSafeNumber(my) then
        return nil
    end
    local wx = bounds.top + (bounds.bottom - bounds.top) * (my / 100)
    local wy = bounds.left + (bounds.right - bounds.left) * (mx / 100)
    local outInst = (uiMapID == 2521 and instanceID) or (uiMapID == 2521 and 2521) or bounds.c or instanceID or 1
    return { instanceID = outInst, uiMapID = uiMapID, x = wx, y = wy, mapX = mx, mapY = my, _isWorld = true }
end

function TravelNetwork:InferZoneForWorldPos(instanceID, wx, wy, maxRadius)
    if not IsSafeNumber(wx) or not IsSafeNumber(wy) then
        return nil
    end
    local targetInst = IsSafeNumber(instanceID) and instanceID or 1
    local boundsTbl = self.ZONE_BOUNDS
    local bestInsideMap, bestInsideArea = nil, math.huge
    local bestNearMap, bestNearDistSq = nil, math.huge
    local maxR = (type(maxRadius) == "number" and maxRadius > 0) and maxRadius or 450
    local maxRSq = maxR * maxR

    if boundsTbl then
        for mapID, b in pairs(boundsTbl) do
            if type(mapID) == "number" and mapID ~= 1414 and mapID ~= 1415 and b and b.c == targetInst then
                local minX = math.min(b.top, b.bottom)
                local maxX = math.max(b.top, b.bottom)
                local minY = math.min(b.left, b.right)
                local maxY = math.max(b.left, b.right)
                if wx >= minX and wx <= maxX and wy >= minY and wy <= maxY then
                    local area = (maxX - minX) * (maxY - minY)
                    if area < bestInsideArea then
                        bestInsideArea = area
                        bestInsideMap = mapID
                    end
                else
                    local cx = (wx < minX) and minX or ((wx > maxX) and maxX or wx)
                    local cy = (wy < minY) and minY or ((wy > maxY) and maxY or wy)
                    local dx, dy = wx - cx, wy - cy
                    local dSq = dx * dx + dy * dy
                    if dSq <= maxRSq and dSq < bestNearDistSq then
                        bestNearDistSq = dSq
                        bestNearMap = mapID
                    end
                end
            end
        end
    end
    if bestInsideMap then
        return bestInsideMap
    end
    if bestNearMap then
        return bestNearMap
    end
    -- Anchor fallback via FLIGHT_NODES
    local bestFpMap, bestFpSq = nil, maxRSq
    for _, fn in pairs(self.FLIGHT_NODES or {}) do
        if type(fn) == "table" and (fn.instanceID or 1) == targetInst and fn.uiMapID and IsSafeNumber(fn.x) and IsSafeNumber(fn.y) then
            local dx, dy = wx - fn.x, wy - fn.y
            local dSq = dx * dx + dy * dy
            if dSq < bestFpSq then
                bestFpSq = dSq
                bestFpMap = fn.uiMapID
            end
        end
    end
    return bestFpMap
end

function TravelNetwork:GetInstanceForMap(uiMapID)
    if not IsSafeNumber(uiMapID) then return nil end
    if self.MAP_INSTANCE[uiMapID] ~= nil then
        return self.MAP_INSTANCE[uiMapID]
    end
    if _G.C_Map and type(_G.C_Map.GetWorldPosFromMapPos) == "function" and _G.CreateVector2D then
        local ok, instID = pcall(_G.C_Map.GetWorldPosFromMapPos, uiMapID, _G.CreateVector2D(0.5, 0.5))
        if ok and IsSafeNumber(instID) then
            self.MAP_INSTANCE[uiMapID] = instID
            return instID
        end
    end
    return nil
end

local worldPosMemo = setmetatable({}, { __mode = "k" })
TravelNetwork._mapAffineCache = {}

local function StoreWorldPosMemo(pos, res, curMapFn)
    if type(pos) ~= "table" or not res or res == pos then return res end
    local m = worldPosMemo[pos]
    if not m then
        m = {}
        worldPosMemo[pos] = m
    end
    m.sx = pos.x
    m.sy = pos.y
    m.smx = pos.mapX
    m.smy = pos.mapY
    m.swx = pos.worldX
    m.swy = pos.worldY
    m.smap = pos.uiMapID
    m.sinst = pos.instanceID
    m.sz = pos.z
    m.scs = pos.coordSpace
    m.sind = pos.indoors
    m.sfn = curMapFn
    m.res = res
    return res
end

local function SampleMapWorldPoint(fn, createVec, uiMapID, u, v)
    local ok, cInst, vec = pcall(fn, uiMapID, createVec(u, v))
    if not ok or not IsSafeNumber(cInst) or not vec or not vec.GetXY then
        return nil, nil, nil, (ok and (cInst == nil or vec == nil))
    end
    local okXY, vx, vy = pcall(vec.GetXY, vec)
    if not okXY or not IsSafeNumber(vx) or not IsSafeNumber(vy) then
        return nil, nil, nil, false
    end
    return cInst, vx, vy, false
end

local function GetCalibratedMapWorld(self, uiMapID, mx, my)
    local cMap = _G.C_Map
    local fn = cMap and cMap.GetWorldPosFromMapPos
    local createVec = _G.CreateVector2D
    if type(fn) ~= "function" or type(createVec) ~= "function" then
        return nil, nil, nil
    end

    local cache = self._mapAffineCache
    if not cache then
        cache = {}
        self._mapAffineCache = cache
    end
    local cal = cache[uiMapID]
    if not cal or cal.fnRef ~= fn then
        local c0, x0, y0, hardFail0 = SampleMapWorldPoint(fn, createVec, uiMapID, 0.2, 0.2)
        if c0 then
            local c1, x1, y1, hardFail1 = SampleMapWorldPoint(fn, createVec, uiMapID, 0.8, 0.2)
            local c2, x2, y2, hardFail2 = SampleMapWorldPoint(fn, createVec, uiMapID, 0.2, 0.8)
            if c1 == c0 and c2 == c0 then
                cal = {
                    fnRef = fn,
                    valid = true,
                    cInst = c0,
                    x0 = x0,
                    y0 = y0,
                    dxu = x1 - x0,
                    dxv = x2 - x0,
                    dyu = y1 - y0,
                    dyv = y2 - y0,
                }
                cache[uiMapID] = cal
                if self.MAP_INSTANCE[uiMapID] == nil then
                    self.MAP_INSTANCE[uiMapID] = c0
                end
            elseif hardFail1 or hardFail2 or (c1 and c1 ~= c0) or (c2 and c2 ~= c0) then
                cal = { fnRef = fn, valid = false }
                cache[uiMapID] = cal
            end
        elseif hardFail0 then
            cal = { fnRef = fn, valid = false }
            cache[uiMapID] = cal
        end
    end

    if cal and cal.fnRef == fn and cal.valid == true then
        local du = (mx / 100 - 0.2) / 0.6
        local dv = (my / 100 - 0.2) / 0.6
        return cal.cInst, cal.x0 + cal.dxu * du + cal.dxv * dv, cal.y0 + cal.dyu * du + cal.dyv * dv
    end

    local ok, cInst, vec = pcall(fn, uiMapID, createVec(mx / 100, my / 100))
    if ok and IsSafeNumber(cInst) and vec and vec.GetXY then
        local okXY, wy, wx = pcall(vec.GetXY, vec)
        if okXY and IsSafeNumber(wy) and IsSafeNumber(wx) then
            return cInst, wy, wx
        end
    end
    return nil, nil, nil
end

--- Converts any position ({uiMapID, x, y, coordSpace} or {instanceID, x, y, mapX, mapY}) to continent world coords + instanceID.
function TravelNetwork:ToWorldPos(pos)
    if not pos then return nil end
    if pos._isWorld == true and IsSafeNumber(pos.x) and IsSafeNumber(pos.y) and IsSafeNumber(pos.instanceID) then
        local mID = pos.uiMapID
        if pos.instanceID ~= 1 or not IsSafeNumber(mID) or self.MAP_INSTANCE[mID] == nil or self.MAP_INSTANCE[mID] == 1 then
            return pos
        end
    end

    local curMapFn = _G.C_Map and _G.C_Map.GetWorldPosFromMapPos or nil
    if type(pos) == "table" then
        local m = worldPosMemo[pos]
        if m and m.sx == pos.x and m.sy == pos.y and m.smx == pos.mapX and m.smy == pos.mapY
            and m.swx == pos.worldX and m.swy == pos.worldY and m.smap == pos.uiMapID
            and m.sinst == pos.instanceID and m.sz == pos.z and m.scs == pos.coordSpace
            and m.sind == pos.indoors and m.sfn == curMapFn
        then
            return m.res
        end
    end

    local uiMapID = IsSafeNumber(pos.uiMapID) and pos.uiMapID or nil
    local instID = IsSafeNumber(pos.instanceID) and pos.instanceID or nil
    if not instID or instID == 1 then
        local inferred = self:GetInstanceForMap(uiMapID)
        if IsSafeNumber(inferred) then instID = inferred end
    end
    instID = instID or 1

    local px = IsSafeNumber(pos.x) and pos.x or nil
    local py = IsSafeNumber(pos.y) and pos.y or nil
    local pz = IsSafeNumber(pos.z) and pos.z or nil
    if pz == nil and uiMapID == 1455 then
        pz = 502.2
    end
    local pmx = IsSafeNumber(pos.mapX) and pos.mapX or nil
    local pmy = IsSafeNumber(pos.mapY) and pos.mapY or nil
    local pind = nil
    if type(pos.indoors) == "boolean" then pind = pos.indoors end

    if IsSafeNumber(pos.worldX) and IsSafeNumber(pos.worldY)
        and (math.abs(pos.worldX) > 100 or math.abs(pos.worldY) > 100)
    then
        return StoreWorldPosMemo(pos, {
            instanceID = instID,
            uiMapID = uiMapID,
            x = pos.worldX,
            y = pos.worldY,
            z = pz,
            indoors = pind,
            mapX = pmx or (pos.coordSpace == "map" and px or nil),
            mapY = pmy or (pos.coordSpace == "map" and py or nil),
            _isWorld = true,
        }, curMapFn)
    end

    local isMapSpace = (pos.coordSpace == "map")
        or (px and py and px >= 0 and px <= 100 and py >= 0 and py <= 100)
    if not isMapSpace and px and py and (math.abs(px) > 100 or math.abs(py) > 100) then
        if pos.instanceID == instID and (pos._isWorld == true or pos.uiMapID == uiMapID) then
            return pos
        end
        return StoreWorldPosMemo(pos, { instanceID = instID, uiMapID = uiMapID, x = px, y = py, z = pz, indoors = pind, mapX = pmx, mapY = pmy, _isWorld = true }, curMapFn)
    end

    local mx = isMapSpace and px or pmx
    local my = isMapSpace and py or pmy
    if uiMapID and mx and my then
        local cInst, wy, wx = GetCalibratedMapWorld(self, uiMapID, mx, my)
        if cInst and wy and wx then
            return StoreWorldPosMemo(pos, { instanceID = cInst, uiMapID = uiMapID, x = wy, y = wx, z = pz, indoors = pind, mapX = mx, mapY = my, _isWorld = true }, curMapFn)
        end
        local anchor = ZONE_ANCHORS[uiMapID]
        if anchor then
            -- Map X increases West->East (UnitPosition Y decreases), Map Y increases North->South (UnitPosition X decreases)
            local scale = anchor.pctScale or 40
            local awx = anchor.x - (my - anchor.mapY) * scale
            local awy = anchor.y - (mx - anchor.mapX) * scale
            return StoreWorldPosMemo(pos, { instanceID = anchor.instanceID, uiMapID = uiMapID, x = awx, y = awy, z = pz, indoors = pind, mapX = mx, mapY = my, _isWorld = true }, curMapFn)
        end
        local exact = self:ExactMapToWorld(uiMapID, mx, my, instID)
        if exact then
            exact.z = pz
            if pind ~= nil then exact.indoors = pind end
            return StoreWorldPosMemo(pos, exact, curMapFn)
        end
    end

    if px and py then
        return StoreWorldPosMemo(pos, {
            instanceID = instID,
            uiMapID = uiMapID,
            x = px,
            y = py,
            z = pz,
            indoors = pind,
            mapX = pmx,
            mapY = pmy,
        }, curMapFn)
    end
    return nil
end

function TravelNetwork:PlanarDistance(a, b)
    local wa = self:ToWorldPos(a)
    local wb = self:ToWorldPos(b)
    if not wa or not wb or wa.instanceID ~= wb.instanceID then
        return math.huge
    end
    local dx = wa.x - wb.x
    local dy = wa.y - wb.y
    return math.sqrt(dx * dx + dy * dy)
end

function TravelNetwork:IsFactionMatch(nodeFaction, playerFaction)
    if not nodeFaction or nodeFaction == "Neutral" then return true end
    if not playerFaction or playerFaction == "" then return true end
    return nodeFaction == playerFaction
end

TravelNetwork.CAPITAL_FLIGHT_NODES = {
    Alliance = { [2] = true, [6] = true, [27] = true },   -- Stormwind, Ironforge, Rut'theran Village
    Horde    = { [11] = true, [22] = true, [23] = true }, -- Undercity, Thunder Bluff, Orgrimmar
}

local function HasAnyKnownNodeOnContinent(self, instanceID, known, charDb)
    for nodeID, node in pairs(self.FLIGHT_NODES) do
        if node and not node.druidOnly and not node.eplPvpTower and node.instanceID == instanceID then
            if known then
                if known[nodeID] == true or (node.name and known[node.name] == true) then
                    return true
                end
            end
            if charDb then
                if charDb[nodeID] == true or (node.name and charDb[node.name] == true) then
                    return true
                end
            end
        end
    end
    return false
end

local function ParseTowerControlFaction(text)
    if type(text) ~= "string" or (_G.issecretvalue and _G.issecretvalue(text)) then
        return nil
    end
    local lt = text:lower()
    if lt:find("uncontrolled", 1, true) or lt:find("contested", 1, true) or lt:find("conflict", 1, true) then
        return "Uncontrolled"
    end
    local hasAlli = (lt:find("alliance", 1, true) ~= nil)
    local hasHorde = (lt:find("horde", 1, true) ~= nil)
    if hasAlli and not hasHorde then
        return "Alliance"
    elseif hasHorde and not hasAlli then
        return "Horde"
    end
    return nil
end

local function ExtractWidgetSetControlFaction(setID)
    if type(setID) ~= "number" or setID <= 0 then return nil end
    local wm = _G.C_UIWidgetManager
    if not wm or type(wm.GetAllWidgetsBySetID) ~= "function" then return nil end
    local okW, widgets = pcall(wm.GetAllWidgetsBySetID, setID)
    if not okW or type(widgets) ~= "table" then return nil end
    local found = nil
    for _, w in ipairs(widgets) do
        local wid = w and w.widgetID
        if type(wid) == "number" then
            local info = nil
            if type(wm.GetTextWithStateWidgetVisualizationInfo) == "function" then
                local okI, res = pcall(wm.GetTextWithStateWidgetVisualizationInfo, wid)
                if okI and type(res) == "table" then info = res end
            end
            if not info and type(wm.GetIconAndTextWidgetVisualizationInfo) == "function" then
                local okI, res = pcall(wm.GetIconAndTextWidgetVisualizationInfo, wid)
                if okI and type(res) == "table" then info = res end
            end
            if info then
                local f1 = ParseTowerControlFaction(info.text)
                local f2 = ParseTowerControlFaction(info.tooltip)
                if f1 == "Uncontrolled" or f2 == "Uncontrolled" then
                    return "Uncontrolled"
                end
                found = found or f1 or f2
            end
        end
    end
    return found
end

local EPL_TOWER_SHORT_NAMES = {
    { token = "plaguewood", id = 84 },
    { token = "northpass", id = 85 },
    { token = "eastwall", id = 86 },
    { token = "crown guard", id = 87 },
}

local function MatchEplTowerPoiID(self, mapID, info)
    if type(info) ~= "table" then return nil end
    if type(info.name) == "string" and not (_G.issecretvalue and _G.issecretvalue(info.name)) then
        local ln = info.name:lower()
        for i = 1, #EPL_TOWER_SHORT_NAMES do
            if ln:find(EPL_TOWER_SHORT_NAMES[i].token, 1, true) ~= nil then
                return EPL_TOWER_SHORT_NAMES[i].id
            end
        end
    end
    if info.position and type(info.position.GetXY) == "function" then
        local okXY, px, py = pcall(info.position.GetXY, info.position)
        if okXY and IsSafeNumber(px) and IsSafeNumber(py) then
            local wpos = self:ToWorldPos({ uiMapID = mapID, x = px * 100, y = py * 100, coordSpace = "map" })
            if wpos and IsSafeNumber(wpos.x) and IsSafeNumber(wpos.y) then
                local bestID, bestD = nil, 350
                for tid in pairs(self.EPL_PVP_TOWER_IDS) do
                    local tn = self.FLIGHT_NODES and self.FLIGHT_NODES[tid]
                    if tn and IsSafeNumber(tn.x) and IsSafeNumber(tn.y) then
                        local d = math.sqrt((wpos.x - tn.x) ^ 2 + (wpos.y - tn.y) ^ 2)
                        if d <= bestD then
                            bestD = d
                            bestID = tid
                        end
                    end
                end
                return bestID
            end
        end
    end
    return nil
end

function TravelNetwork:InvalidateEplTowerControlCache()
    self._eplControlCache = nil
    self._eplControlCacheAt = nil
end

local function QueryLiveEplTowerControlMap(self)
    local api = _G.C_AreaPoiInfo
    local now = (_G.GetTime and _G.GetTime()) or 0
    if self._eplLastAreaPoiApi ~= api then
        self._eplLastAreaPoiApi = api
        self._eplControlCache = nil
        self._eplControlCacheAt = nil
    end
    if self._eplControlCache and now > 0 and self._eplControlCacheAt and (now - self._eplControlCacheAt) < 5.0 then
        return self._eplControlCache
    end
    local result = {}
    if api and type(api.GetAreaPOIForMap) == "function" and type(api.GetAreaPOIInfo) == "function" then
        local mapsToTry = { 1423, 1415 }
        for mi = 1, #mapsToTry do
            local mapID = mapsToTry[mi]
            local matchedAny = false
            local okIds, poiIDs = pcall(api.GetAreaPOIForMap, mapID)
            if okIds and type(poiIDs) == "table" then
                for _, poiID in ipairs(poiIDs) do
                    local okInfo, info = pcall(api.GetAreaPOIInfo, mapID, poiID)
                    if okInfo and type(info) == "table" then
                        local tid = MatchEplTowerPoiID(self, mapID, info)
                        if tid then
                            matchedAny = true
                            local fDesc = ParseTowerControlFaction(info.description)
                            local fAtlas = ParseTowerControlFaction(info.atlasName)
                            local fName = ParseTowerControlFaction(info.name)
                            local owner = nil
                            if fDesc == "Uncontrolled" or fAtlas == "Uncontrolled" or fName == "Uncontrolled" then
                                owner = nil
                            else
                                owner = fDesc or fAtlas or fName
                                if not owner then
                                    local fWid = ExtractWidgetSetControlFaction(info.tooltipWidgetSet or info.widgetSetID)
                                    if fWid == "Alliance" or fWid == "Horde" then
                                        owner = fWid
                                    end
                                end
                            end
                            result[tid] = owner
                        end
                    end
                end
            end
            if matchedAny then break end
        end
    end
    self._eplControlCache = result
    self._eplControlCacheAt = (now > 0) and now or nil
    return result
end

function TravelNetwork:IsEplTowerControlledByFaction(nodeOrID, faction, snapshot)
    local nodeID = (type(nodeOrID) == "table") and nodeOrID.nodeID or nodeOrID
    if not nodeID or not self.EPL_PVP_TOWER_IDS[nodeID] then
        return false
    end
    local effFaction = faction
        or (snapshot and snapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"
    if snapshot and type(snapshot.controlledEplTowers) == "table" then
        local v = snapshot.controlledEplTowers[nodeID]
        if v == true then return true end
        if type(v) == "string" then return v:lower() == effFaction:lower() end
        return false
    end
    local map = QueryLiveEplTowerControlMap(self)
    return map[nodeID] == effFaction
end

function TravelNetwork:RefreshEplTowerControl(snapshot)
    self:InvalidateEplTowerControlCache()
    local effFaction = (snapshot and snapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"
    local map = QueryLiveEplTowerControlMap(self)
    local sig = string.format("%s|%s|%s|%s",
        tostring(map[84] or "-"),
        tostring(map[85] or "-"),
        tostring(map[86] or "-"),
        tostring(map[87] or "-")
    )
    local changed = (self._lastEplControlSig ~= nil and self._lastEplControlSig ~= sig)
    self._lastEplControlSig = sig
    if changed then
        self:BumpGraphRevision()
    end
    return changed, effFaction
end

function TravelNetwork:CanUseEplTowerFlight(fromNode, toNode, faction, snapshot)
    local fromID = fromNode and fromNode.nodeID
    local toID = toNode and toNode.nodeID
    if fromID ~= 84 or not (toID == 85 or toID == 86 or toID == 87) then
        return false
    end
    local effFaction = (faction and faction ~= "Neutral" and faction)
        or (snapshot and snapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"
    return self:IsEplTowerControlledByFaction(84, effFaction, snapshot)
        and self:IsEplTowerControlledByFaction(toID, effFaction, snapshot)
end

function TravelNetwork:IsEplTowerActiveInGraph(node, faction, snapshot)
    if not node or not node.eplPvpTower then return true end
    local effFaction = (faction and faction ~= "Neutral" and faction)
        or (snapshot and snapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"
    if not self:IsEplTowerControlledByFaction(84, effFaction, snapshot) then
        return false
    end
    local anyDest = self:IsEplTowerControlledByFaction(85, effFaction, snapshot)
        or self:IsEplTowerControlledByFaction(86, effFaction, snapshot)
        or self:IsEplTowerControlledByFaction(87, effFaction, snapshot)
    if not anyDest then
        return false
    end
    if node.nodeID == 84 then
        return true
    end
    return self:IsEplTowerControlledByFaction(node.nodeID, effFaction, snapshot)
end

function TravelNetwork:IsFlightNodeKnown(node, snapshot)
    if not node then return false end
    if node.druidOnly then
        return snapshot and snapshot.classFile == "DRUID" and ((snapshot.level or 1) >= 10)
    end
    if node.eplPvpTower then
        local effFaction = (snapshot and snapshot.faction)
            or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
            or "Alliance"
        return self:IsEplTowerActiveInGraph(node, effFaction, snapshot)
    end
    if node.alwaysKnown then return true end
    local known = snapshot and (snapshot.knownFlightNodes or snapshot.knownTaxiNodes)
    if known then
        if known[node.nodeID] ~= nil then return known[node.nodeID] == true end
        if node.name and known[node.name] ~= nil then return known[node.name] == true end
    end
    local charDb = CR.Config and CR.Config.charDb and CR.Config.charDb.knownFlightNodes
    if charDb then
        if charDb[node.nodeID] ~= nil then return charDb[node.nodeID] == true end
        if node.name and charDb[node.name] ~= nil then return charDb[node.name] == true end
    end
    -- Baseline capital FPs on continents not yet observed via a Flight Master (for level 15+ live snapshots)
    if snapshot and snapshot.allowCapitalFlightFallback == true then
        local caps = self.CAPITAL_FLIGHT_NODES[snapshot.faction or "Alliance"]
        if caps and caps[node.nodeID] == true then
            local obsCont = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightContinents
            if not (obsCont and obsCont[node.instanceID] == true)
                and not HasAnyKnownNodeOnContinent(self, node.instanceID, known, charDb)
            then
                return true
            end
        end
    end
    return false
end

function TravelNetwork:HasObservedFlightNetwork(instanceID, snapshot)
    if instanceID == nil then return false end
    local obsCont = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightContinents
    if obsCont and obsCont[instanceID] == true then
        return true
    end
    local known = snapshot and (snapshot.knownFlightNodes or snapshot.knownTaxiNodes)
    local charDb = CR.Config and CR.Config.charDb and CR.Config.charDb.knownFlightNodes
    if HasAnyKnownNodeOnContinent(self, instanceID, known, charDb) then
        return true
    end
    if type(known) == "table" then
        for nodeID, node in pairs(self.FLIGHT_NODES) do
            if node and not node.druidOnly and not node.eplPvpTower and node.instanceID == instanceID then
                if known[nodeID] == false or (node.name and known[node.name] == false) then
                    return true
                end
            end
        end
    end
    return false
end

function TravelNetwork:FindNearestFlightNode(pos, faction, maxYards)
    if not pos then return nil end
    local wPos = self:ToWorldPos(pos)
    if not wPos then return nil end
    local limit = maxYards or 90
    local bestNode, bestDist = nil, limit
    for _, node in pairs(self.FLIGHT_NODES) do
        local towerOk = (not node.eplPvpTower)
            or (node.eplTowerOrigin == true and self:IsEplTowerControlledByFaction(node, faction))
        if node and towerOk and node.instanceID == wPos.instanceID and self:IsFactionMatch(node.faction, faction) then
            local dx = (node.x or 0) - (wPos.x or 0)
            local dy = (node.y or 0) - (wPos.y or 0)
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= bestDist then
                bestDist = d
                bestNode = node
            end
        end
    end
    return bestNode, bestDist
end

local function PerpendicularDist2D(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    if len2 <= 1e-6 then
        return math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
    end
    return math.abs(dy * px - dx * py + bx * ay - by * ax) / math.sqrt(len2)
end

local function SimplifyWorldPoints(points, tolYards)
    local n = type(points) == "table" and #points or 0
    if n <= 2 then return points or {} end
    local tol = tolYards or 30
    local keep = { [1] = true, [n] = true }
    local stack = { { 1, n } }
    while #stack > 0 do
        local seg = table.remove(stack)
        local sIdx, eIdx = seg[1], seg[2]
        if eIdx - sIdx > 1 then
            local a, b = points[sIdx], points[eIdx]
            local maxD, maxI = -1, nil
            for i = sIdx + 1, eIdx - 1 do
                local pt = points[i]
                local d = PerpendicularDist2D(pt.x, pt.y, a.x, a.y, b.x, b.y)
                if d > maxD then
                    maxD = d
                    maxI = i
                end
            end
            if maxI and maxD > tol then
                keep[maxI] = true
                stack[#stack + 1] = { sIdx, maxI }
                stack[#stack + 1] = { maxI, eIdx }
            end
        end
    end
    local out = {}
    for i = 1, n do
        if keep[i] then out[#out + 1] = points[i] end
    end
    return out
end

function TravelNetwork:RecordObservedFlightDuration(fromNodeID, toNodeID, seconds)
    if (type(fromNodeID) ~= "number" and type(fromNodeID) ~= "string")
        or (type(toNodeID) ~= "number" and type(toNodeID) ~= "string")
        or type(seconds) ~= "number" or seconds < 10 or seconds > 900
    then
        return false
    end
    CR.Config:Init()
    local rounded = math.floor(seconds + 0.5)
    local key = tostring(fromNodeID) .. "->" .. tostring(toNodeID)
    if CR.Config.charDb then
        CR.Config.charDb.observedFlightDurations = CR.Config.charDb.observedFlightDurations or {}
        CR.Config.charDb.observedFlightDurations[key] = rounded
    end
    if CR.Config.db then
        CR.Config.db.observedFlightDurations = CR.Config.db.observedFlightDurations or {}
        CR.Config.db.observedFlightDurations[key] = rounded
    end
    self:BumpGraphRevision()
    return true
end

function TravelNetwork:RecordObservedFlightPath(fromNodeID, toNodeID, points, seconds)
    if (type(fromNodeID) ~= "number" and type(fromNodeID) ~= "string")
        or (type(toNodeID) ~= "number" and type(toNodeID) ~= "string")
        or type(points) ~= "table" or #points < 2
    then
        return false
    end
    local wPts = {}
    local instID = nil
    for _, pt in ipairs(points) do
        local wp = self:ToWorldPos(pt) or pt
        if wp and type(wp.x) == "number" and type(wp.y) == "number" then
            instID = instID or wp.instanceID or 1
            wPts[#wPts + 1] = { x = wp.x, y = wp.y, z = wp.z, instanceID = wp.instanceID or instID }
        end
    end
    if #wPts < 2 then return false end

    local totalLen = 0
    for i = 2, #wPts do
        local a, b = wPts[i - 1], wPts[i]
        local dz = (type(a.z) == "number" and type(b.z) == "number") and (b.z - a.z) or 0
        totalLen = totalLen + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + dz * dz)
    end
    local simp = SimplifyWorldPoints(wPts, 30)
    local flat = {}
    for _, pt in ipairs(simp) do
        flat[#flat + 1] = math.floor(pt.x + 0.5)
        flat[#flat + 1] = math.floor(pt.y + 0.5)
    end
    local dur = (type(seconds) == "number" and seconds >= 10 and seconds <= 900)
        and math.floor(seconds + 0.5)
        or math.max(15, math.floor(totalLen / 32 + 0.5))

    CR.Config:Init()
    local key = tostring(fromNodeID) .. "->" .. tostring(toNodeID)
    local rec = { s = dur, l = math.floor(totalLen + 0.5), i = instID or 1, p = flat }
    if CR.Config.charDb then
        CR.Config.charDb.observedFlightPaths = CR.Config.charDb.observedFlightPaths or {}
        CR.Config.charDb.observedFlightPaths[key] = rec
    end
    if CR.Config.db then
        CR.Config.db.observedFlightPaths = CR.Config.db.observedFlightPaths or {}
        CR.Config.db.observedFlightPaths[key] = rec
    end
    self:BumpGraphRevision()
    return true
end

function TravelNetwork:FindNearestBoatPiers(pos, faction, maxRadiusYards)
    if not pos then return {} end
    local wPos = (pos._isWorld and pos) or self:ToWorldPos(pos)
    if not wPos or not IsSafeNumber(wPos.x) or not IsSafeNumber(wPos.y) then
        return {}
    end
    local pInst = wPos.instanceID or 1
    local maxR = maxRadiusYards or 90
    local maxRSq = maxR * maxR
    local out = {}
    for _, tr in ipairs(self.TRANSPORTS or {}) do
        if tr and (tr.kind == "boat" or tr.kind == "zeppelin") and tr.id and tr.from and tr.to and self:IsFactionMatch(tr.faction, faction) then
            local wA = (tr.from._isWorld and tr.from) or self:ToWorldPos(tr.from) or tr.from
            local wB = (tr.to._isWorld and tr.to) or self:ToWorldPos(tr.to) or tr.to
            if wA and IsSafeNumber(wA.x) and IsSafeNumber(wA.y) and (wA.instanceID or 1) == pInst then
                local dx, dy = wPos.x - wA.x, wPos.y - wA.y
                local dSq = dx * dx + dy * dy
                if dSq <= maxRSq then
                    out[#out + 1] = {
                        transport = tr,
                        id = tr.id,
                        dir = "fw",
                        fromPos = wA,
                        toPos = wB,
                        dist = math.sqrt(dSq),
                    }
                end
            end
            if tr.bidirectional == true and wB and IsSafeNumber(wB.x) and IsSafeNumber(wB.y) and (wB.instanceID or 1) == pInst then
                local dx, dy = wPos.x - wB.x, wPos.y - wB.y
                local dSq = dx * dx + dy * dy
                if dSq <= maxRSq then
                    out[#out + 1] = {
                        transport = tr,
                        id = tr.id,
                        dir = "bw",
                        fromPos = wB,
                        toPos = wA,
                        dist = math.sqrt(dSq),
                    }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if math.abs(a.dist - b.dist) > 1e-4 then return a.dist < b.dist end
        return tostring(a.id) < tostring(b.id)
    end)
    return out
end

function TravelNetwork:RecordObservedBoatPath(transportID, dir, segments, rideSeconds)
    if type(transportID) ~= "string" or transportID == "" then return false end
    dir = (dir == "bw") and "bw" or "fw"
    if type(segments) ~= "table" or #segments == 0 then return false end
    if type(rideSeconds) ~= "number" or rideSeconds < 20 or rideSeconds > 900 then
        return false
    end

    -- Accept either array of { instanceID, points } segments or flat array of { x, y, instanceID } points
    local rawSegs = {}
    if type(segments[1]) == "table" and type(segments[1].points) == "table" then
        rawSegs = segments
    else
        local curSeg = nil
        for _, pt in ipairs(segments) do
            local wp = self:ToWorldPos(pt) or pt
            if wp and IsSafeNumber(wp.x) and IsSafeNumber(wp.y) then
                local inst = wp.instanceID or 1
                if not curSeg or curSeg.instanceID ~= inst then
                    curSeg = { instanceID = inst, points = {} }
                    rawSegs[#rawSegs + 1] = curSeg
                end
                curSeg.points[#curSeg.points + 1] = wp
            end
        end
    end

    local encodedSegs = {}
    local totalLen = 0
    for _, seg in ipairs(rawSegs) do
        if type(seg) == "table" and type(seg.points) == "table" and #seg.points >= 2 then
            local wPts = {}
            local inst = seg.instanceID or 1
            for _, pt in ipairs(seg.points) do
                local wp = self:ToWorldPos(pt) or pt
                if wp and IsSafeNumber(wp.x) and IsSafeNumber(wp.y) then
                    wPts[#wPts + 1] = { x = wp.x, y = wp.y, instanceID = wp.instanceID or inst }
                end
            end
            if #wPts >= 2 then
                for i = 2, #wPts do
                    local a, b = wPts[i - 1], wPts[i]
                    totalLen = totalLen + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
                end
                local simp = SimplifyWorldPoints(wPts, 30)
                local flat = {}
                for _, pt in ipairs(simp) do
                    flat[#flat + 1] = math.floor(pt.x + 0.5)
                    flat[#flat + 1] = math.floor(pt.y + 0.5)
                end
                encodedSegs[#encodedSegs + 1] = { i = inst, p = flat }
            end
        end
    end
    if #encodedSegs == 0 then return false end

    local s = math.floor(rideSeconds + 0.5)
    local w = math.min(900, math.max(30, s + math.min(60, math.floor(s * 0.35 + 0.5))))
    local key = tostring(transportID) .. ":" .. tostring(dir)
    local rec = { s = s, w = w, l = math.floor(totalLen + 0.5), segs = encodedSegs }

    CR.Config:Init()
    if CR.Config.charDb then
        CR.Config.charDb.observedBoatPaths = CR.Config.charDb.observedBoatPaths or {}
        CR.Config.charDb.observedBoatPaths[key] = rec
        CR.Config.charDb.observedBoatDurations = CR.Config.charDb.observedBoatDurations or {}
        CR.Config.charDb.observedBoatDurations[key] = w
    end
    if CR.Config.db then
        CR.Config.db.observedBoatPaths = CR.Config.db.observedBoatPaths or {}
        CR.Config.db.observedBoatPaths[key] = rec
        CR.Config.db.observedBoatDurations = CR.Config.db.observedBoatDurations or {}
        CR.Config.db.observedBoatDurations[key] = w
    end
    self:BumpGraphRevision()
    return true, rec
end

function TravelNetwork:GetObservedBoatEdge(transportID, dir)
    if type(transportID) ~= "string" or transportID == "" then return nil end
    dir = (dir == "bw") and "bw" or "fw"
    local key = tostring(transportID) .. ":" .. tostring(dir)
    local charPaths = CR.Config and CR.Config.charDb and CR.Config.charDb.observedBoatPaths
    if charPaths and charPaths[key] then
        return charPaths[key]
    end
    local acctPaths = CR.Config and CR.Config.db and CR.Config.db.observedBoatPaths
    if acctPaths and acctPaths[key] then
        return acctPaths[key]
    end
    local static = CR.Data and CR.Data.BoatPaths
    if static and static[transportID] and static[transportID][dir] then
        return static[transportID][dir]
    end
    return nil
end

function TravelNetwork:GetTransportSeconds(tr, dir)
    if tr and (tr.kind == "boat" or tr.kind == "zeppelin") and tr.id then
        local d = (dir == "bw") and "bw" or "fw"
        local rec = self:GetObservedBoatEdge(tr.id, d)
        if rec and type(rec.w) == "number" and rec.w > 0 then
            return rec.w
        end
        local key = tostring(tr.id) .. ":" .. d
        local charDur = CR.Config and CR.Config.charDb and CR.Config.charDb.observedBoatDurations
        if charDur and type(charDur[key]) == "number" and charDur[key] > 0 then
            return charDur[key]
        end
        local acctDur = CR.Config and CR.Config.db and CR.Config.db.observedBoatDurations
        if acctDur and type(acctDur[key]) == "number" and acctDur[key] > 0 then
            return acctDur[key]
        end
    end
    return (tr and tr.seconds) or ((tr and tr.kind == "portal") and 6 or 120)
end

function TravelNetwork:GetBoatPolyline(transportID, dir, instanceID)
    local rec = self:GetObservedBoatEdge(transportID, dir or "fw")
    if not rec or type(rec.segs) ~= "table" then
        return nil, false
    end
    local pts = {}
    for _, seg in ipairs(rec.segs) do
        if type(seg) == "table" and type(seg.p) == "table" and (instanceID == nil or seg.i == instanceID) then
            local p = seg.p
            for j = 1, #p - 1, 2 do
                pts[#pts + 1] = { x = p[j], y = p[j + 1], instanceID = seg.i }
            end
        end
    end
    if #pts >= 2 then
        return pts, true
    end
    return nil, false
end

function TravelNetwork:GetDirectFlightEdge(fromNodeID, toNodeID)
    if fromNodeID == nil or toNodeID == nil then return nil end
    local key = tostring(fromNodeID) .. "->" .. tostring(toNodeID)
    local charPaths = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightPaths
    if charPaths and charPaths[key] then
        return charPaths[key]
    end
    local acctPaths = CR.Config and CR.Config.db and CR.Config.db.observedFlightPaths
    if acctPaths and acctPaths[key] then
        return acctPaths[key]
    end
    local static = CR.Data and CR.Data.FlightPaths
    return static and static[fromNodeID] and static[fromNodeID][toNodeID] or nil
end

local function AppendFlatPolyline(out, flat, instID)
    if type(flat) ~= "table" or #flat < 2 then return end
    for i = 1, #flat, 2 do
        local px, py = flat[i], flat[i + 1]
        if type(px) == "number" and type(py) == "number" then
            local prev = out[#out]
            if not prev or ((px - prev.x) ^ 2 + (py - prev.y) ^ 2) >= 4 then
                out[#out + 1] = {
                    x = px,
                    y = py,
                    instanceID = instID or 1,
                    _isWorld = true,
                }
            end
        end
    end
end

local CUSTOM_FLIGHT_BRIDGE_SPECS = {
    -- Mount Hyjal (instanceID = 1)
    { a = 3242, b = 559,  s = 52, i = 1 },  -- Tainted Foothills <-> Summit of Eternity
    { a = 3242, b = 52,   s = 100, i = 1 }, -- Tainted Foothills <-> Everlook (Alliance)
    { a = 3242, b = 53,   s = 100, i = 1 }, -- Tainted Foothills <-> Everlook (Horde)
    -- Riverglades (instanceID = 0)
    { a = 3276, b = 5,    i = 0 }, -- Farholde Keep <-> Lakeshire
    { a = 3276, b = 45,   i = 0 }, -- Farholde Keep <-> Nethergarde Keep
    { a = 3276, b = 71,   i = 0 }, -- Farholde Keep <-> Morgan's Vigil
    { a = 3203, b = 56,   i = 0 }, -- Rog'mar <-> Stonard
    { a = 3203, b = 21,   i = 0 }, -- Rog'mar <-> Kargath
    { a = 3203, b = 70,   i = 0 }, -- Rog'mar <-> Flame Crest
}

TravelNetwork.CUSTOM_FLIGHT_BRIDGES = {}
do
    local bridges = TravelNetwork.CUSTOM_FLIGHT_BRIDGES
    for _, sp in ipairs(CUSTOM_FLIGHT_BRIDGE_SPECS) do
        local na = TravelNetwork.FLIGHT_NODES[sp.a]
        local nb = TravelNetwork.FLIGHT_NODES[sp.b]
        if na and nb then
            local dx = (na.x or 0) - (nb.x or 0)
            local dy = (na.y or 0) - (nb.y or 0)
            local dist = math.sqrt(dx * dx + dy * dy)
            local sec = sp.s or math.max(25, math.floor(dist / 24 + 0.5))
            local len = math.floor(dist + 0.5)
            local inst = sp.i or na.instanceID or 1
            bridges[sp.a] = bridges[sp.a] or {}
            bridges[sp.b] = bridges[sp.b] or {}
            bridges[sp.a][sp.b] = { s = sec, l = len, i = inst, isSynthetic = true }
            bridges[sp.b][sp.a] = { s = sec, l = len, i = inst, isSynthetic = true }
        end
    end
end

local function HasObservedTopologyForNode(fromID, instID)
    local topo = CR.Config and CR.Config.db and CR.Config.db.observedFlightTopology
    if type(topo) ~= "table" then return false end
    local prefix = tostring(fromID) .. "->"
    local plen = #prefix
    for k, edge in pairs(topo) do
        if type(k) == "string" and k:sub(1, plen) == prefix and type(edge) == "table" and (edge.i == nil or edge.i == instID) then
            return true
        end
    end
    return false
end

local function GatherObservedOutgoing(fromID, instID, outAdj)
    local seenTargets = {}
    local function scan(tbl, skipStaticDup)
        if type(tbl) ~= "table" then return end
        local static = skipStaticDup and CR.Data and CR.Data.FlightPaths and CR.Data.FlightPaths[fromID]
        local prefix = tostring(fromID) .. "->"
        local plen = #prefix
        for k, edge in pairs(tbl) do
            if type(k) == "string" and k:sub(1, plen) == prefix and type(edge) == "table" and (edge.i == nil or edge.i == instID) then
                local rest = k:sub(plen + 1)
                local toID = tonumber(rest) or rest
                if toID ~= fromID and not seenTargets[toID] and not (static and static[toID]) then
                    seenTargets[toID] = true
                    outAdj[#outAdj + 1] = { toID = toID, edge = edge }
                end
            end
        end
    end
    scan(CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightPaths, false)
    scan(CR.Config and CR.Config.db and CR.Config.db.observedFlightPaths, false)
    scan(CR.Config and CR.Config.db and CR.Config.db.observedFlightTopology, true)
    return seenTargets
end

local function HasAnyFlightEdges(self, nodeID)
    local static = CR.Data and CR.Data.FlightPaths
    if static and type(static[nodeID]) == "table" and next(static[nodeID]) ~= nil then
        return true
    end
    if self.CUSTOM_FLIGHT_BRIDGES and type(self.CUSTOM_FLIGHT_BRIDGES[nodeID]) == "table" and next(self.CUSTOM_FLIGHT_BRIDGES[nodeID]) ~= nil then
        return true
    end
    local prefix = tostring(nodeID) .. "->"
    local plen = #prefix
    local function hasPrefix(tbl)
        if type(tbl) ~= "table" then return false end
        for k in pairs(tbl) do
            if type(k) == "string" and k:sub(1, plen) == prefix then
                return true
            end
        end
        return false
    end
    if hasPrefix(CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightPaths) then return true end
    if hasPrefix(CR.Config and CR.Config.db and CR.Config.db.observedFlightPaths) then return true end
    if hasPrefix(CR.Config and CR.Config.db and CR.Config.db.observedFlightTopology) then return true end
    return false
end

local function BuildDynamicCustomBridges(self, endpointIDs, instID, effFaction)
    local static = CR.Data and CR.Data.FlightPaths
    if not static then return nil end
    local dyn = nil
    for _, nid in ipairs(endpointIDs) do
        local src = self.FLIGHT_NODES[nid]
        if src and not src.druidOnly and not src.eplPvpTower and (src.instanceID or 1) == instID and not HasAnyFlightEdges(self, nid) then
            local cands = {}
            for candID, cand in pairs(self.FLIGHT_NODES) do
                if candID ~= nid and cand and not cand.druidOnly and not cand.eplPvpTower
                    and (cand.instanceID or 1) == instID
                    and type(static[candID]) == "table" and next(static[candID]) ~= nil
                    and self:IsFactionMatch(cand.faction, effFaction)
                then
                    local dx = (src.x or 0) - (cand.x or 0)
                    local dy = (src.y or 0) - (cand.y or 0)
                    cands[#cands + 1] = { id = candID, dist = math.sqrt(dx * dx + dy * dy) }
                end
            end
            table.sort(cands, function(a, b) return a.dist < b.dist end)
            for ci = 1, math.min(2, #cands) do
                local tgt = cands[ci]
                local sec = math.max(25, math.floor(tgt.dist / 24 + 12.5))
                local len = math.floor(tgt.dist + 0.5)
                dyn = dyn or {}
                dyn[nid] = dyn[nid] or {}
                dyn[tgt.id] = dyn[tgt.id] or {}
                dyn[nid][tgt.id] = { s = sec, l = len, i = instID, isSynthetic = true }
                dyn[tgt.id][nid] = { s = sec, l = len, i = instID, isSynthetic = true }
            end
        end
    end
    return dyn
end

local function RunFlightDijkstra(self, fromID, toID, instID, effFaction, restrictKnown, knownLookup, dynBridges)
    local static = CR.Data and CR.Data.FlightPaths
    local dist = { [fromID] = 0 }
    local prev = {}
    local prevEdge = {}
    local visited = {}
    local queue = { fromID }

    local function isEligibleIntermediate(nid)
        if nid == toID then return true end
        local fNode = self.FLIGHT_NODES[nid]
        if fNode then
            if fNode.druidOnly or fNode.eplPvpTower then return false end
            if fNode.instanceID ~= instID then return false end
            if not self:IsFactionMatch(fNode.faction, effFaction) then return false end
        else
            if not (knownLookup and knownLookup[nid] == true) then
                return false
            end
        end
        if restrictKnown and knownLookup then
            return knownLookup[nid] == true
        end
        return true
    end

    while #queue > 0 do
        local bestIdx, bestNode, bestSec = nil, nil, math.huge
        for qi = 1, #queue do
            local candidate = queue[qi]
            if not visited[candidate] and dist[candidate] < bestSec then
                bestIdx = qi
                bestNode = candidate
                bestSec = dist[candidate]
            end
        end
        if not bestNode then break end
        table.remove(queue, bestIdx)
        if bestNode == toID then
            break
        end
        visited[bestNode] = true

        local adj = {}
        local seenObs = GatherObservedOutgoing(bestNode, instID, adj)
        local seenAdded = {}
        for tid in pairs(seenObs) do seenAdded[tid] = true end
        local staticOut = static and static[bestNode]
        if type(staticOut) == "table" then
            for nxtID, edge in pairs(staticOut) do
                if nxtID ~= bestNode and not seenAdded[nxtID] and type(edge) == "table" and (edge.i == nil or edge.i == instID) then
                    seenAdded[nxtID] = true
                    adj[#adj + 1] = { toID = nxtID, edge = edge }
                end
            end
        end
        if not HasObservedTopologyForNode(bestNode, instID) then
            local bridgeOut = self.CUSTOM_FLIGHT_BRIDGES and self.CUSTOM_FLIGHT_BRIDGES[bestNode]
            if type(bridgeOut) == "table" then
                for nxtID, edge in pairs(bridgeOut) do
                    if nxtID ~= bestNode and not seenAdded[nxtID] and type(edge) == "table" and (edge.i == nil or edge.i == instID) then
                        seenAdded[nxtID] = true
                        adj[#adj + 1] = { toID = nxtID, edge = edge }
                    end
                end
            end
        end
        local dynOut = dynBridges and dynBridges[bestNode]
        if type(dynOut) == "table" then
            for nxtID, edge in pairs(dynOut) do
                if nxtID ~= bestNode and not seenAdded[nxtID] and type(edge) == "table" and (edge.i == nil or edge.i == instID) then
                    seenAdded[nxtID] = true
                    adj[#adj + 1] = { toID = nxtID, edge = edge }
                end
            end
        end

        for _, item in ipairs(adj) do
            local nxt = item.toID
            local edge = item.edge
            if not visited[nxt] and edge.s and isEligibleIntermediate(nxt) then
                local candSec = bestSec + edge.s
                if candSec < (dist[nxt] or math.huge) then
                    local seenInQ = dist[nxt] ~= nil
                    dist[nxt] = candSec
                    prev[nxt] = bestNode
                    prevEdge[nxt] = edge
                    if not seenInQ then
                        queue[#queue + 1] = nxt
                    end
                end
            end
        end
    end

    if not dist[toID] then return nil end

    local revHops = { toID }
    local revEdges = {}
    local cur = toID
    while cur ~= fromID do
        local p = prev[cur]
        local pe = prevEdge[cur]
        if not p or not pe then return nil end
        revHops[#revHops + 1] = p
        revEdges[#revEdges + 1] = pe
        cur = p
    end

    local hops, pts, totalLen, totalSec, hasSpline, allReal = {}, {}, 0, 0, false, true
    for i = #revHops, 1, -1 do
        hops[#hops + 1] = revHops[i]
    end
    for i = #revEdges, 1, -1 do
        local edge = revEdges[i]
        totalSec = totalSec + (edge.s or 0)
        totalLen = totalLen + (edge.l or 0)
        if not edge.isSynthetic and not edge.isTopology and type(edge.p) == "table" and #edge.p >= 4 then
            AppendFlatPolyline(pts, edge.p, instID)
            hasSpline = true
        else
            allReal = false
            local uN = self.FLIGHT_NODES[hops[#revEdges - i + 1]]
            local vN = self.FLIGHT_NODES[hops[#revEdges - i + 2]]
            if uN and vN then
                AppendFlatPolyline(pts, { uN.x, uN.y, vN.x, vN.y }, instID)
            end
        end
    end

    local isReal = (allReal and hasSpline and #pts >= 2)
    return {
        seconds = totalSec,
        lengthYards = totalLen,
        hops = hops,
        points = isReal and pts or nil,
        isRealPath = isReal,
    }
end

function TravelNetwork:ComputeFlightRoute(fromNode, toNode, snapshot)
    if not fromNode or not toNode then return nil end
    if toNode.druidOnly then return nil end
    if fromNode.instanceID ~= toNode.instanceID then return nil end

    local fromID = fromNode.nodeID
    local toID = toNode.nodeID
    local instID = fromNode.instanceID or 1
    if fromNode.directTargets then
        local directSec = fromNode.directTargets[toID]
        if not directSec then return nil end
        local dEdge = self:GetDirectFlightEdge(fromID, toID)
        local pts = {}
        local isReal = false
        if dEdge and type(dEdge.p) == "table" and #dEdge.p >= 4 then
            AppendFlatPolyline(pts, dEdge.p, instID)
            isReal = (#pts >= 2)
        end
        return {
            seconds = directSec,
            lengthYards = (dEdge and dEdge.l) or math.floor(directSec * 32 + 0.5),
            hops = { fromID, toID },
            points = isReal and pts or nil,
            isRealPath = isReal,
        }
    end

    local effFaction = (fromNode.faction and fromNode.faction ~= "Neutral" and fromNode.faction)
        or (toNode.faction and toNode.faction ~= "Neutral" and toNode.faction)
        or (snapshot and snapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"

    if fromNode.eplPvpTower or toNode.eplPvpTower then
        if not self:CanUseEplTowerFlight(fromNode, toNode, effFaction, snapshot) then
            return nil
        end
        local dEdge = self:GetDirectFlightEdge(fromID, toID)
        local pts = {}
        local isReal = false
        if dEdge and type(dEdge.p) == "table" and #dEdge.p >= 4 then
            AppendFlatPolyline(pts, dEdge.p, instID)
            isReal = (#pts >= 2)
        end
        local dx = (fromNode.x or 0) - (toNode.x or 0)
        local dy = (fromNode.y or 0) - (toNode.y or 0)
        local dist = math.sqrt(dx * dx + dy * dy)
        return {
            seconds = (dEdge and dEdge.s) or math.max(20, math.floor(dist / 32 + 12.5)),
            lengthYards = (dEdge and dEdge.l) or math.floor(dist + 0.5),
            hops = { fromID, toID },
            points = isReal and pts or nil,
            isRealPath = isReal,
        }
    end

    -- Collect known nodes on this continent for Pass 1 intermediate hub filtering
    local knownLookup = {}
    local knownCount = 0
    local knownSigParts = {}
    for _, node in pairs(self.FLIGHT_NODES) do
        if node and not node.druidOnly and node.instanceID == instID
            and self:IsFactionMatch(node.faction, effFaction)
            and self:IsFlightNodeKnown(node, snapshot)
        then
            knownLookup[node.nodeID] = true
            knownCount = knownCount + 1
            knownSigParts[#knownSigParts + 1] = tostring(node.nodeID)
        end
    end
    table.sort(knownSigParts)

    self._flightRouteCache = self._flightRouteCache or {}
    self._flightRouteCachePrev = self._flightRouteCachePrev or {}
    local cacheKey = string.format("%s->%s|%s|%s", tostring(fromID), tostring(toID), tostring(effFaction), table.concat(knownSigParts, ","))
    local cached = self._flightRouteCache[cacheKey]
    if cached == nil then
        cached = self._flightRouteCachePrev[cacheKey]
        if cached ~= nil then
            self._flightRouteCache[cacheKey] = cached
            self._flightRouteCacheCount = (self._flightRouteCacheCount or 0) + 1
        end
    end
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local function putFlightCache(k, val)
        if self._flightRouteCache[k] == nil then
            self._flightRouteCacheCount = (self._flightRouteCacheCount or 0) + 1
            if self._flightRouteCacheCount > (self.FLIGHT_ROUTE_CACHE_MAX or 256) then
                self._flightRouteCachePrev = self._flightRouteCache
                self._flightRouteCache = {}
                self._flightRouteCacheCount = 1
            end
        end
        self._flightRouteCache[k] = val
    end

    -- Step 1: Direct observed/DB2 edge
    local directEdge = self:GetDirectFlightEdge(fromID, toID)
    if directEdge and type(directEdge.p) == "table" and #directEdge.p >= 4 then
        local pts = {}
        AppendFlatPolyline(pts, directEdge.p, instID)
        if #pts >= 2 then
            local route = {
                seconds = directEdge.s,
                lengthYards = directEdge.l,
                hops = { fromID, toID },
                points = pts,
                isRealPath = true,
            }
            putFlightCache(cacheKey, route)
            return route
        end
    end

    -- Step 2: Multi-hop Dijkstra across DB2 + observed + custom bridge flight edges
    local dynBridges = BuildDynamicCustomBridges(self, { fromID, toID }, instID, effFaction)
    local route = nil
    if knownCount > 0 then
        route = RunFlightDijkstra(self, fromID, toID, instID, effFaction, true, knownLookup, dynBridges)
    end
    if not route then
        route = RunFlightDijkstra(self, fromID, toID, instID, effFaction, false, knownLookup, dynBridges)
    end
    if route then
        putFlightCache(cacheKey, route)
        return route
    end

    -- Step 3: Realistic arc fallback for isolated custom continents lacking DB2 hubs
    local dx = (fromNode.x or 0) - (toNode.x or 0)
    local dy = (fromNode.y or 0) - (toNode.y or 0)
    local dist = math.sqrt(dx * dx + dy * dy)
    local fb = {
        seconds = math.max(20, math.floor(dist / 22 + 15.5)),
        lengthYards = dist,
        hops = { fromID, toID },
        points = nil,
        isRealPath = false,
    }
    putFlightCache(cacheKey, fb)
    return fb
end

function TravelNetwork:GetFlightPolyline(fromNode, toNode, snapshot)
    local route = self:ComputeFlightRoute(fromNode, toNode, snapshot)
    if not route then return nil, false, nil, nil end
    return route.points, route.isRealPath == true, route.seconds, route.hops
end

function TravelNetwork:GetFlightPolylineForHops(hops, instID)
    if type(hops) ~= "table" or #hops == 0 then
        return nil, false
    end
    local pts = {}
    local allReal = true
    local hasReal = false
    for _, hop in ipairs(hops) do
        local srcID = hop and hop.src
        local dstID = hop and hop.dst
        if srcID ~= nil and dstID ~= nil and srcID ~= dstID then
            local edge = self:GetDirectFlightEdge(srcID, dstID)
            local hopInst = (edge and edge.i) or instID or 1
            if edge and not edge.isSynthetic and not edge.isTopology and type(edge.p) == "table" and #edge.p >= 4 then
                AppendFlatPolyline(pts, edge.p, hopInst)
                hasReal = true
            else
                allReal = false
                local uN = self.FLIGHT_NODES and self.FLIGHT_NODES[srcID]
                local vN = self.FLIGHT_NODES and self.FLIGHT_NODES[dstID]
                if uN and vN and type(uN.x) == "number" and type(uN.y) == "number" and type(vN.x) == "number" and type(vN.y) == "number" then
                    local ax, ay = uN.x, uN.y
                    local bx, by = vN.x, vN.y
                    local dx, dy = bx - ax, by - ay
                    local dist = math.sqrt(dx * dx + dy * dy)
                    local nInst = uN.instanceID or hopInst
                    if dist >= 50 then
                        local bow = math.min(180, dist * 0.10)
                        local nx, ny = -dy / dist, dx / dist
                        local cx = (ax + bx) * 0.5 + nx * bow
                        local cy = (ay + by) * 0.5 + ny * bow
                        local flat = {}
                        local steps = 8
                        for s = 0, steps do
                            local t = s / steps
                            local omt = 1 - t
                            flat[#flat + 1] = (omt * omt * ax) + (2 * omt * t * cx) + (t * t * bx)
                            flat[#flat + 1] = (omt * omt * ay) + (2 * omt * t * cy) + (t * t * by)
                        end
                        AppendFlatPolyline(pts, flat, nInst)
                    else
                        AppendFlatPolyline(pts, { ax, ay, bx, by }, nInst)
                    end
                end
            end
        end
    end
    if #pts < 2 then
        return nil, false
    end
    return pts, (allReal and hasReal)
end

function TravelNetwork:EstimateFlightDuration(fromNode, toNode, snapshot)
    if not fromNode or not toNode then return nil end
    if fromNode.eplPvpTower or toNode.eplPvpTower then
        if not self:CanUseEplTowerFlight(fromNode, toNode, snapshot and snapshot.faction, snapshot) then
            return nil
        end
    end
    if fromNode.nodeID ~= nil and toNode.nodeID ~= nil then
        local key = tostring(fromNode.nodeID) .. "->" .. tostring(toNode.nodeID)
        local cDur = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightDurations
        local obs = cDur and cDur[key]
        if type(obs) ~= "number" then
            local aDur = CR.Config and CR.Config.db and CR.Config.db.observedFlightDurations
            obs = aDur and aDur[key]
        end
        if type(obs) == "number" and obs >= 10 and obs <= 900 then
            return obs
        end
    end
    if fromNode.directTargets then
        local direct = fromNode.directTargets[toNode.nodeID]
        if direct then return direct end
        return nil
    end
    if toNode.druidOnly then return nil end
    if fromNode.instanceID ~= toNode.instanceID then return nil end
    local route = self:ComputeFlightRoute(fromNode, toNode, snapshot)
    return route and route.seconds or nil
end

function TravelNetwork:ObserveTaxiMap()
    if type(_G.NumTaxiNodes) ~= "function" or type(_G.TaxiNodeName) ~= "function" then return 0, 0 end
    CR.Config:Init()
    local db = CR.Config.charDb.knownFlightNodes
    local obsCont = CR.Config.charDb.observedFlightContinents
    if not obsCont then
        obsCont = {}
        CR.Config.charDb.observedFlightContinents = obsCont
    end
    local count = _G.NumTaxiNodes() or 0
    local updated = 0
    local newlyLearned = 0
    local observedInstID = nil
    local currentNodeID = nil
    local slotNodeID = {}
    local slotTypes = {}
    local effFaction = (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or nil
    for i = 1, count do
        local tType = _G.TaxiNodeGetType and _G.TaxiNodeGetType(i)
        local name = _G.TaxiNodeName(i)
        slotTypes[i] = tType
        if name and not IsNighthavenDruidNode(nil, name) and not IsDeprecatedOrDevTaxiNode(nil, name) then
            local matchedSlotID = nil
            local isReachable = (tType == "CURRENT" or tType == "REACHABLE")
            local isEplTower = IsEplPvpTowerNode(nil, name)
            local nodeNew = isReachable and (not isEplTower) and (db[name] ~= true) or false
            if isReachable and not isEplTower then
                db[name] = true
                updated = updated + 1
            end
            for nodeID, node in pairs(self.FLIGHT_NODES) do
                if type(nodeID) == "number" and node.name == name then
                    if not matchedSlotID or (effFaction and self:IsFactionMatch(node.faction, effFaction)) then
                        matchedSlotID = nodeID
                    end
                    if isReachable and not isEplTower and not node.eplPvpTower then
                        if db[nodeID] ~= true then
                            nodeNew = true
                        end
                        db[nodeID] = true
                        if node.instanceID ~= nil then
                            obsCont[node.instanceID] = true
                            observedInstID = observedInstID or node.instanceID
                        end
                    end
                end
            end
            slotNodeID[i] = matchedSlotID
            if tType == "CURRENT" and matchedSlotID and not currentNodeID then
                currentNodeID = matchedSlotID
            end
            if nodeNew then
                newlyLearned = newlyLearned + 1
            end
        end
    end

    local topoAdded = false
    if type(_G.GetNumRoutes) == "function" and type(_G.TaxiGetNodeSlot) == "function" then
        local topoTbl = CR.Config.db.observedFlightTopology
        if not topoTbl then
            topoTbl = {}
            CR.Config.db.observedFlightTopology = topoTbl
        end
        local static = CR.Data and CR.Data.FlightPaths
        for i = 1, count do
            if slotTypes[i] == "REACHABLE" then
                local numRoutes = tonumber(_G.GetNumRoutes(i)) or 0
                for h = 1, numRoutes do
                    local srcSlot = _G.TaxiGetNodeSlot(i, h, true)
                    local dstSlot = _G.TaxiGetNodeSlot(i, h, false)
                    local srcID = srcSlot and slotNodeID[srcSlot]
                    local dstID = dstSlot and slotNodeID[dstSlot]
                    if srcID and dstID and srcID ~= dstID
                        and not (static and static[srcID] and static[srcID][dstID])
                    then
                        local srcN = self.FLIGHT_NODES[srcID]
                        local dstN = self.FLIGHT_NODES[dstID]
                        if srcN and dstN and (srcN.instanceID or 1) == (dstN.instanceID or 1) then
                            local key = tostring(srcID) .. "->" .. tostring(dstID)
                            if not topoTbl[key] then
                                local dx = (srcN.x or 0) - (dstN.x or 0)
                                local dy = (srcN.y or 0) - (dstN.y or 0)
                                local dist = math.sqrt(dx * dx + dy * dy)
                                local estSec = math.max(25, math.floor(dist / 24 + 0.5))
                                local estLen = math.floor(dist + 0.5)
                                topoTbl[key] = {
                                    i = srcN.instanceID or 1,
                                    s = estSec,
                                    l = estLen,
                                    isTopology = true,
                                }
                                topoAdded = true
                            end
                            local revKey = tostring(dstID) .. "->" .. tostring(srcID)
                            if not srcN.druidOnly and not dstN.druidOnly
                                and not srcN.eplPvpTower and not dstN.eplPvpTower
                                and not topoTbl[revKey]
                                and not (static and static[dstID] and static[dstID][srcID])
                            then
                                local fwd = topoTbl[key]
                                topoTbl[revKey] = {
                                    i = fwd.i,
                                    s = fwd.s,
                                    l = fwd.l,
                                    isTopology = true,
                                }
                                topoAdded = true
                            end
                        end
                    end
                end
            end
        end
    end

    if updated > 0 and observedInstID == nil and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition then
        local pos = CR.Compat.CharacterAPI:GetPosition()
        if pos and pos.instanceID ~= nil then
            obsCont[pos.instanceID] = true
        end
    end
    self._lastTaxiSlotNodeID = slotNodeID
    self._lastTaxiOriginNodeID = currentNodeID
    self._lastTaxiObservedAt = (_G.GetTime and _G.GetTime()) or 0
    if newlyLearned > 0 or topoAdded then
        self:BumpGraphRevision()
    end
    return updated, newlyLearned, currentNodeID
end

function TravelNetwork:HydrateFromClient(uiMapID)
    if not uiMapID or not _G.C_TaxiMap or type(_G.C_TaxiMap.GetTaxiNodesForMap) ~= "function" then
        return 0
    end
    local ok, nodes = pcall(_G.C_TaxiMap.GetTaxiNodesForMap, uiMapID)
    if not ok or type(nodes) ~= "table" then return 0 end
    local instID = self:GetInstanceForMap(uiMapID) or 1
    local faction = (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance"
    local added = 0
    for _, info in ipairs(nodes) do
        local nid = info.nodeID
        if type(nid) == "number" and info.position and info.position.GetXY then
            if IsNighthavenDruidNode(nid, info.name)
                or IsDeprecatedOrDevTaxiNode(nid, info.name)
                or IsEplPvpTowerNode(nid, info.name)
            then
                -- Nighthaven Druid FPs are modeled exclusively via druid_moonglade_* with restricted directTargets;
                -- zzOLD/dev/deprecated taxi nodes (e.g. misplaced Riverglades stubs) are never hydrated;
                -- EPL World-PvP towers (84-87) are modeled statically as Neutral and gated by live C_AreaPoiInfo control.
                nid = nil
            end
        end
        if type(nid) == "number" and info.position and info.position.GetXY then
            local mx, my = info.position:GetXY()
            local isDuplicateGeneralMoonglade = (info.name == "Moonglade" and nid ~= 49 and nid ~= 69)
            if type(mx) == "number" and type(my) == "number" and not self.FLIGHT_NODES[nid] and not isDuplicateGeneralMoonglade then
                local wpos = self:ToWorldPos({ uiMapID = uiMapID, x = mx * 100, y = my * 100, coordSpace = "map" })
                local nInst = (wpos and wpos.instanceID) or instID
                local nWx = (wpos and wpos.x) or 0
                local nWy = (wpos and wpos.y) or 0
                local nName = info.name or ("Flight Master " .. nid)
                self.FLIGHT_NODES[nid] = Node(
                    nid,
                    nName,
                    faction,
                    uiMapID,
                    nInst,
                    nWx,
                    nWy,
                    mx * 100,
                    my * 100
                )
                CR.Config:Init()
                local disc = CR.Config.charDb.discoveredFlightNodes
                if not disc then
                    disc = {}
                    CR.Config.charDb.discoveredFlightNodes = disc
                end
                disc[nid] = {
                    nodeID = nid,
                    name = nName,
                    faction = faction,
                    uiMapID = uiMapID,
                    instanceID = nInst,
                    x = nWx,
                    y = nWy,
                    mapX = mx * 100,
                    mapY = my * 100,
                }
                added = added + 1
            end
            if info.state == 0 or info.state == 1 then -- Current or Reachable in modern TaxiMap API
                CR.Config:Init()
                local targetID = isDuplicateGeneralMoonglade and (faction == "Horde" and 69 or 49) or nid
                CR.Config.charDb.knownFlightNodes[targetID] = true
                if info.name then CR.Config.charDb.knownFlightNodes[info.name] = true end
                local obsCont = CR.Config.charDb.observedFlightContinents
                if not obsCont then
                    obsCont = {}
                    CR.Config.charDb.observedFlightContinents = obsCont
                end
                local matched = self.FLIGHT_NODES[targetID]
                obsCont[(matched and matched.instanceID) or instID] = true
            end
        end
    end
    if added > 0 then
        self:BumpGraphRevision()
    end
    return added
end

function TravelNetwork:RestorePersistedNodes()
    CR.Config:Init()
    local disc = CR.Config.charDb and CR.Config.charDb.discoveredFlightNodes
    if type(disc) ~= "table" then return 0 end
    local restored = 0
    local scrubbed = false
    for nid, rec in pairs(disc) do
        local nodeID = (rec and rec.nodeID) or nid
        if IsDeprecatedOrDevTaxiNode(nodeID, rec and rec.name)
            or IsEplPvpTowerNode(nodeID, rec and rec.name)
        then
            disc[nid] = nil
            scrubbed = true
            if CR.Config.charDb and CR.Config.charDb.knownFlightNodes then
                CR.Config.charDb.knownFlightNodes[nodeID] = nil
                if rec and rec.name then CR.Config.charDb.knownFlightNodes[rec.name] = nil end
            end
        elseif type(nodeID) == "number" and type(rec) == "table"
            and not self.FLIGHT_NODES[nodeID]
            and not IsNighthavenDruidNode(nodeID, rec.name)
        then
            self.FLIGHT_NODES[nodeID] = Node(
                nodeID,
                rec.name or ("Flight Master " .. nodeID),
                rec.faction or "Neutral",
                rec.uiMapID,
                rec.instanceID or 1,
                rec.x or 0,
                rec.y or 0,
                rec.mapX,
                rec.mapY
            )
            restored = restored + 1
        end
    end
    local knownTbl = CR.Config.charDb and CR.Config.charDb.knownFlightNodes
    if type(knownTbl) == "table" then
        for k in pairs(knownTbl) do
            if IsEplPvpTowerNode(type(k) == "number" and k or nil, type(k) == "string" and k or nil) then
                knownTbl[k] = nil
                scrubbed = true
            end
        end
    end
    if restored > 0 or scrubbed then
        self:BumpGraphRevision()
    else
        local hasBoatData = (CR.Config.db and (
            (type(CR.Config.db.observedBoatPaths) == "table" and next(CR.Config.db.observedBoatPaths) ~= nil)
            or (type(CR.Config.db.observedBoatDurations) == "table" and next(CR.Config.db.observedBoatDurations) ~= nil)
        )) or (CR.Config.charDb and (
            (type(CR.Config.charDb.observedBoatPaths) == "table" and next(CR.Config.charDb.observedBoatPaths) ~= nil)
            or (type(CR.Config.charDb.observedBoatDurations) == "table" and next(CR.Config.charDb.observedBoatDurations) ~= nil)
        ))
        if hasBoatData then
            self:BumpGraphRevision()
        end
    end
    return restored
end

TravelNetwork.CONTINENT_MAPS = { 1414, 1415, 2482, 2548, 2521 }

TravelNetwork.ISOLATED_ZONES = {
    [1438] = true, [1457] = true, -- Teldrassil / Darnassus
    [1441] = true,                -- Thousand Needles
    [1450] = true,                -- Moonglade
    [1452] = true,                -- Winterspring
    [1425] = true,                -- The Hinterlands
    [2482] = true,                -- Mount Hyjal
    [2548] = true,                -- Riverglades
}

TravelNetwork.OPEN_BORDER_PAIRS = {
    ["1429:1431"] = true, ["1431:1429"] = true, -- Elwynn <-> Duskwood
    ["1431:1436"] = true, ["1436:1431"] = true, -- Duskwood <-> Westfall
    ["1429:1436"] = true, ["1436:1429"] = true, -- Elwynn <-> Westfall
    ["1411:1413"] = true, ["1413:1411"] = true, -- Durotar <-> Barrens
    ["1416:1424"] = true, ["1424:1416"] = true, -- Alterac <-> Hillsbrad
}

TravelNetwork.ZONE_CROSSINGS = {
    -- Eastern Kingdoms (c = 0)
    { c = 0, a = { map = 1417, x = -846.9,   y = -1598.9 }, b = { map = 1424, x = -814.1,   y = -1556.1 } }, -- Arathi <-> Hillsbrad
    { c = 0, a = { map = 1417, x = -2270.8,  y = -2502.9 }, b = { map = 1437, x = -2477.3,  y = -2501.1 } }, -- Arathi <-> Wetlands
    { c = 0, a = { map = 1434, x = -11347.0, y = -383.4 },  b = { map = 1431, x = -11291.8, y = -368.2 } },  -- STV <-> Duskwood
    { c = 0, a = { map = 1434, x = -11206.2, y = 256.0 },   b = { map = 1431, x = -11193.9, y = 269.0 } },   -- STV <-> Duskwood west
    { c = 0, a = { map = 1436, x = -11199.0, y = 462.0 },   b = { map = 1434, x = -11204.9, y = 430.3 } },   -- Westfall <-> STV river
    { c = 0, a = { map = 1431, x = -10865.1, y = 547.1 },   b = { map = 1436, x = -10870.0, y = 605.2 } },   -- Duskwood <-> Westfall
    { c = 0, a = { map = 1436, x = -9843.3,  y = 885.2 },   b = { map = 1429, x = -9749.6,  y = 761.4 } },   -- Westfall <-> Elwynn
    { c = 0, a = { map = 1429, x = -9093.6,  y = 413.3 },   b = { map = 1453, x = -9092.1,  y = 395.1 } },   -- Elwynn <-> Stormwind
    { c = 0, a = { map = 1429, x = -9612.3,  y = -1699.7 }, b = { map = 1433, x = -9616.1,  y = -1765.1 } }, -- Elwynn <-> Redridge
    { c = 0, a = { map = 1431, x = -9922.4,  y = -1697.9 }, b = { map = 1433, x = -9867.4,  y = -1725.0 } }, -- Duskwood <-> Redridge
    { c = 0, a = { map = 1431, x = -10459.2, y = -1593.4 }, b = { map = 1430, x = -10466.0, y = -1659.6 } }, -- Duskwood <-> Deadwind
    { c = 0, a = { map = 1430, x = -10557.3, y = -2290.6 }, b = { map = 1435, x = -10550.3, y = -2356.9 } }, -- Deadwind <-> SoS
    { c = 0, a = { map = 1419, x = -10691.7, y = -2984.7 }, b = { map = 1435, x = -10631.2, y = -2998.9 } }, -- Blasted Lands <-> SoS
    { c = 0, a = { map = 1433, x = -8698.9,  y = -2580.7 }, b = { map = 1428, x = -8641.7,  y = -2576.3 } }, -- Redridge <-> Burning Steppes
    { c = 0, a = { map = 1427, x = -7345.6,  y = -1099.6 }, b = { map = 1428, x = -8015.9,  y = -1199.0 } }, -- Searing Gorge <-> Burning Steppes via Blackrock
    { c = 0, a = { map = 1427, x = -6943.0,  y = -2032.7 }, b = { map = 1418, x = -6933.0,  y = -2106.3 } }, -- Searing Gorge <-> Badlands
    { c = 0, a = { map = 1432, x = -5974.3,  y = -3295.4 }, b = { map = 1418, x = -6021.8,  y = -3307.0 } }, -- Loch Modan <-> Badlands
    { c = 0, a = { map = 1432, x = -5642.9,  y = -2534.7 }, b = { map = 1426, x = -5556.8,  y = -2439.8 } }, -- Loch Modan <-> Dun Morogh south
    { c = 0, a = { map = 1432, x = -4804.1,  y = -2524.2 }, b = { map = 1426, x = -4897.9,  y = -2353.1 } }, -- Loch Modan <-> Dun Morogh north
    { c = 0, a = { map = 1455, x = -4979.7,  y = -884.5 },  b = { map = 1426, x = -5026.6,  y = -827.9 } },  -- Ironforge <-> Dun Morogh
    { c = 0, a = { map = 1432, x = -4680.1,  y = -2699.1 }, b = { map = 1437, x = -4086.4,  y = -2621.5 } }, -- Loch Modan <-> Wetlands
    { c = 0, a = { map = 1416, x = 275.5,    y = -650.3 },  b = { map = 1424, x = 45.9,     y = -709.3 } },  -- Alterac <-> Hillsbrad
    { c = 0, a = { map = 1416, x = 699.0,    y = -0.9 },    b = { map = 1421, x = 648.9,    y = 53.0 } },    -- Alterac <-> Silverpine
    { c = 0, a = { map = 1425, x = 35.2,     y = -1946.9 }, b = { map = 1424, x = -267.1,   y = -1655.3 } }, -- Hinterlands <-> Hillsbrad
    { c = 0, a = { map = 1425, x = 293.4,    y = -2535.2 }, b = { map = 1422, x = 825.7,    y = -2399.0 } }, -- Hinterlands <-> WPL
    { c = 0, a = { map = 1416, x = 820.2,    y = -1475.1 }, b = { map = 1422, x = 895.9,    y = -1477.5 } }, -- Alterac <-> WPL
    { c = 0, a = { map = 1420, x = 1714.0,   y = -766.5 },  b = { map = 1422, x = 1719.5,   y = -814.0 } },  -- Tirisfal <-> WPL
    { c = 0, a = { map = 1420, x = 1880.9,   y = 238.0 },   b = { map = 1458, x = 1849.1,   y = 236.6 } },   -- Tirisfal <-> Undercity
    { c = 0, a = { map = 1423, x = 2090.7,   y = -2526.8 }, b = { map = 1422, x = 1926.5,   y = -2579.1 } }, -- EPL <-> WPL south
    { c = 0, a = { map = 1422, x = 2879.9,   y = -2592.9 }, b = { map = 1423, x = 2906.9,   y = -2624.0 } }, -- WPL <-> EPL north
    { c = 0, a = { map = 1421, x = -567.7,   y = 662.9 },   b = { map = 1424, x = -585.6,   y = 607.5 } },   -- Silverpine <-> Hillsbrad
    { c = 0, a = { map = 1421, x = 1514.1,   y = 612.5 },   b = { map = 1420, x = 1554.9,   y = 586.9 } },   -- Silverpine <-> Tirisfal
    { c = 0, a = { map = 1433, x = -8789.6,  y = -2585.5 }, b = { map = 2548, x = -8722.9,  y = -2652.1 } }, -- Redridge <-> Riverglades
    { c = 0, a = { map = 2548, x = -7614.5,  y = -3369.0 }, b = { map = 1418, x = -7573.0,  y = -3364.7 } }, -- Riverglades <-> Badlands
    { c = 0, a = { map = 2548, x = -9385.4,  y = -4518.9 }, b = { map = 1435, x = -9435.3,  y = -4468.7 } }, -- Riverglades <-> SoS
    -- Kalimdor (c = 1)
    { c = 1, a = { map = 1439, x = 4198.1,   y = 80.0 },    b = { map = 1440, x = 4096.7,   y = 18.4 } },    -- Darkshore <-> Ashenvale
    { c = 1, a = { map = 1440, x = 1945.4,   y = -741.6 },  b = { map = 1442, x = 1518.4,   y = -573.4 } },  -- Ashenvale <-> Stonetalon
    { c = 1, a = { map = 1440, x = 3454.4,   y = -1520.7 }, b = { map = 1448, x = 3579.4,   y = -1515.7 } }, -- Ashenvale <-> Felwood
    { c = 1, a = { map = 1440, x = 2843.3,   y = -3753.0 }, b = { map = 1447, x = 2796.6,   y = -3820.7 } }, -- Ashenvale <-> Azshara
    { c = 1, a = { map = 1440, x = 1357.7,   y = -2257.7 }, b = { map = 1413, x = 847.0,    y = -2285.7 } }, -- Ashenvale <-> Barrens
    { c = 1, a = { map = 1454, x = 1998.0,   y = -3610.0 }, b = { map = 1440, x = 2126.8,   y = -3581.1 } }, -- Orgrimmar <-> Ashenvale west
    { c = 1, a = { map = 1448, x = 7091.2,   y = -2118.8 }, b = { map = 1450, x = 7380.1,   y = -2206.9 }, requiresTimbermaw = true, extraYards = 600 }, -- Felwood <-> Moonglade
    { c = 1, a = { map = 1448, x = 6953.2,   y = -2264.3 }, b = { map = 1452, x = 6897.5,   y = -2301.8 }, requiresTimbermaw = true }, -- Felwood <-> Winterspring
    { c = 1, a = { map = 1450, x = 7380.1,   y = -2206.9 }, b = { map = 1452, x = 6897.5,   y = -2301.8 }, requiresTimbermaw = true, extraYards = 2200 }, -- Moonglade <-> Winterspring
    { c = 1, a = { map = 1452, x = 4802.1,   y = -3967.8 }, b = { map = 2482, x = 4802.1,   y = -3965.5 }, extraYards = 2600 }, -- Winterspring <-> Mount Hyjal via Darkwhisper Gorge
    { c = 1, a = { map = 1411, x = 1375.5,   y = -4370.4 }, b = { map = 1454, x = 1484.4,   y = -4416.8 } }, -- Durotar <-> Orgrimmar
    { c = 1, a = { map = 1411, x = 292.6,    y = -3929.4 }, b = { map = 1413, x = 274.8,    y = -3538.2 } }, -- Durotar <-> Barrens
    { c = 1, a = { map = 1454, x = 1708.6,   y = -3933.1 }, b = { map = 1413, x = 1612.5,   y = -3850.3 } }, -- Orgrimmar <-> Barrens
    { c = 1, a = { map = 1413, x = -392.8,   y = -1371.6 }, b = { map = 1442, x = -239.9,   y = -796.6 } },  -- Barrens <-> Stonetalon
    { c = 1, a = { map = 1443, x = 286.6,    y = 1832.6 },  b = { map = 1442, x = 454.6,    y = 1770.6 } },  -- Desolace <-> Stonetalon
    { c = 1, a = { map = 1443, x = -1965.5,  y = 1352.1 },  b = { map = 2652, x = -1967.8,  y = 1352.1 } }, -- Desolace Valley of Bones N <-> Shen'dralas
    { c = 1, a = { map = 1443, x = -2165.5,  y = 1547.9 },  b = { map = 2652, x = -2167.8,  y = 1547.9 } }, -- Desolace Valley of Bones W <-> Shen'dralas
    { c = 1, a = { map = 1412, x = -2193.7,  y = 398.9 },   b = { map = 2652, x = -2193.7,  y = 401.1 } },  -- Mulgore Bristleback <-> Shen'dralas
    { c = 1, a = { map = 1443, x = -2267.6,  y = 2394.1 },  b = { map = 1444, x = -2497.3,  y = 2282.9 } },  -- Desolace <-> Feralas
    { c = 1, a = { map = 1444, x = -4272.8,  y = -750.8 },  b = { map = 1441, x = -4287.3,  y = -784.5 } },  -- Feralas <-> Thousand Needles
    { c = 1, a = { map = 1413, x = -4551.2,  y = -1850.9 }, b = { map = 1441, x = -4677.1,  y = -1837.8 } }, -- Barrens <-> Thousand Needles
    { c = 1, a = { map = 1446, x = -6992.3,  y = -3715.7 }, b = { map = 1441, x = -6712.9,  y = -3699.9 } }, -- Tanaris <-> Thousand Needles
    { c = 1, a = { map = 1446, x = -8506.2,  y = -2087.3 }, b = { map = 1449, x = -7871.7,  y = -2109.9 } }, -- Tanaris <-> Un'Goro
    { c = 1, a = { map = 1449, x = -6519.7,  y = -555.6 },  b = { map = 1451, x = -6289.6,  y = -377.4 } },  -- Un'Goro <-> Silithus
    { c = 1, a = { map = 1445, x = -3682.2,  y = -2551.0 }, b = { map = 1413, x = -3685.1,  y = -2396.1 } }, -- Dustwallow <-> Barrens south
    { c = 1, a = { map = 1445, x = -2205.9,  y = -3885.1 }, b = { map = 1413, x = -2398.7,  y = -3786.4 } }, -- Dustwallow <-> Barrens north
    { c = 1, a = { map = 1413, x = -2348.0,  y = -1619.9 }, b = { map = 1412, x = -2348.1,  y = -1475.9 } }, -- Barrens <-> Mulgore
    { c = 1, a = { map = 1412, x = -403.1,   y = -88.8 },   b = { map = 1442, x = -357.2,   y = -134.9 } },  -- Mulgore <-> Stonetalon north
    { c = 1, a = { map = 1438, x = 9985.7,   y = 1965.3 },  b = { map = 1457, x = 9984.7,   y = 2031.1 } },  -- Teldrassil <-> Darnassus
    { c = 1, a = { map = 1412, x = -1404.2,  y = 116.7 },   b = { map = 1456, x = -1288.9,  y = 144.2 } },   -- Mulgore <-> Thunder Bluff west
    { c = 1, a = { map = 1412, x = -926.7,   y = 45.8 },    b = { map = 1456, x = -1069.5,  y = -17.4 } },   -- Mulgore <-> Thunder Bluff east
}

function TravelNetwork:AreZonesDirectlyAdjacent(mapA, mapB)
    if type(mapA) ~= "number" or type(mapB) ~= "number" or mapA == mapB then
        return false
    end
    local adj = self._directZoneAdj
    if not adj then
        adj = {}
        for _, c in ipairs(self.ZONE_CROSSINGS or {}) do
            if c and c.a and c.b and not c.extraYards then
                local ma, mb = c.a.map, c.b.map
                if ma and mb then
                    adj[ma] = adj[ma] or {}
                    adj[mb] = adj[mb] or {}
                    adj[ma][mb] = true
                    adj[mb][ma] = true
                end
            end
        end
        self._directZoneAdj = adj
    end
    return (adj[mapA] and adj[mapA][mapB] == true) or false
end

local function CrossingEuclidean(ax, ay, bx, by)
    local dx = (ax or 0) - (bx or 0)
    local dy = (ay or 0) - (by or 0)
    return math.sqrt(dx * dx + dy * dy)
end

--- Builds (and caches) a Floyd-Warshall APSP graph over walkable zone-border crossings on an instance.
function TravelNetwork:BuildCrossingGraph(instanceID, timbermawBlocked)
    local inst = tonumber(instanceID) or 1
    local tKey = (timbermawBlocked == true) and "1" or "0"
    local cKey = tostring(inst) .. ":" .. tKey
    self._crossingGraphCache = self._crossingGraphCache or {}
    if self._crossingGraphCache[cKey] then
        return self._crossingGraphCache[cKey]
    end

    local verts = {}
    local byZone = {}
    local pairEdges = {}

    local function addVert(pt)
        local idx = #verts + 1
        verts[idx] = { map = pt.map, x = pt.x, y = pt.y }
        byZone[pt.map] = byZone[pt.map] or {}
        byZone[pt.map][#byZone[pt.map] + 1] = idx
        return idx
    end

    for _, cr in ipairs(self.ZONE_CROSSINGS or {}) do
        if cr and cr.c == inst and not (timbermawBlocked and cr.requiresTimbermaw) then
            local ia = addVert(cr.a)
            local ib = addVert(cr.b)
            local w = CrossingEuclidean(cr.a.x, cr.a.y, cr.b.x, cr.b.y) + (cr.extraYards or 0)
            pairEdges[#pairEdges + 1] = { ia, ib, w }
        end
    end

    local N = #verts
    local INF = math.huge
    local dist = {}
    for i = 1, N do
        local row = {}
        for j = 1, N do
            row[j] = (i == j) and 0 or INF
        end
        dist[i] = row
    end

    for _, pe in ipairs(pairEdges) do
        local ia, ib, w = pe[1], pe[2], pe[3]
        if w < dist[ia][ib] then
            dist[ia][ib] = w
            dist[ib][ia] = w
        end
    end

    for _, idxs in pairs(byZone) do
        for i = 1, #idxs - 1 do
            local vi = idxs[i]
            local va = verts[vi]
            for j = i + 1, #idxs do
                local vj = idxs[j]
                local vb = verts[vj]
                local w = CrossingEuclidean(va.x, va.y, vb.x, vb.y) * 1.08
                if w < dist[vi][vj] then
                    dist[vi][vj] = w
                    dist[vj][vi] = w
                end
            end
        end
    end

    for k = 1, N do
        local dk = dist[k]
        for i = 1, N do
            local di = dist[i]
            local dik = di[k]
            if dik < INF then
                for j = 1, N do
                    local dkj = dk[j]
                    if dkj < INF then
                        local cand = dik + dkj
                        if cand < di[j] then
                            di[j] = cand
                        end
                    end
                end
            end
        end
    end

    local built = { n = N, verts = verts, byZone = byZone, dist = dist }
    self._crossingGraphCache[cKey] = built
    return built
end

local TIMBERMAW_EXITS = {
    [1448] = { x = 7091.2, y = -2118.8 }, -- Felwood
    [1450] = { x = 7380.1, y = -2206.9 }, -- Moonglade
    [1452] = { x = 6897.5, y = -2301.8 }, -- Winterspring
}

local function IsInsideTimbermawTunnel(wPos)
    if not wPos or (wPos.instanceID or 1) ~= 1 then return false end
    local x, y = wPos.x, wPos.y
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    return (wPos.uiMapID == 1414 or wPos.uiMapID == nil)
        and x >= 6860 and x <= 7420 and y >= -2360 and y <= -2060
end

--- Estimates cross-zone walking distance (yards) through valid zone-border crossings.
-- Returns yards (number), false (disconnected on foot / blocked by rep/cliff), or nil (fall back to Euclidean).
function TravelNetwork:EstimateGeodesicWalkYards(fromPos, toPos, snapshot)
    if not fromPos or not toPos then return nil end
    local wFrom = (fromPos._isWorld and fromPos) or self:ToWorldPos(fromPos)
    local wTo = (toPos._isWorld and toPos) or self:ToWorldPos(toPos)
    if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
        return nil
    end
    local instA = wFrom.instanceID or 1
    local instB = wTo.instanceID or 1
    if instA ~= instB then return nil end
    local fromZone = wFrom.uiMapID or fromPos.uiMapID
    local toZone = wTo.uiMapID or toPos.uiMapID

    local rep = snapshot and snapshot.reputations and snapshot.reputations[576]
    local timbermawBlocked = (type(rep) == "number" and rep < 0) or false
    local graph = self:BuildCrossingGraph(instA, timbermawBlocked)

    local geo = CR.Navigation and CR.Navigation.GeodesicGraph
    if IsInsideTimbermawTunnel(wFrom) then
        if geo and type(geo.InferZoneForWorldPos) == "function" and (not toZone or not (graph and graph.byZone and graph.byZone[toZone])) then
            toZone = geo:InferZoneForWorldPos(instA, wTo.x, wTo.y, 450) or toZone
        end
        local directExit = toZone and TIMBERMAW_EXITS[toZone] or nil
        if directExit then
            return CrossingEuclidean(wFrom.x, wFrom.y, directExit.x, directExit.y) * 1.15
                + CrossingEuclidean(directExit.x, directExit.y, wTo.x, wTo.y) * 1.12
        end
        local toIdxsTm = toZone and graph and graph.byZone and graph.byZone[toZone] or nil
        if toIdxsTm and #toIdxsTm > 0 then
            local verts, distM = graph.verts, graph.dist
            local bestTm = math.huge
            for exitMap, ex in pairs(TIMBERMAW_EXITS) do
                local exIdxs = graph.byZone and graph.byZone[exitMap] or nil
                if exIdxs and #exIdxs > 0 then
                    local dToExit = CrossingEuclidean(wFrom.x, wFrom.y, ex.x, ex.y) * 1.15
                    for i = 1, #exIdxs do
                        local si = exIdxs[i]
                        local vs = verts[si]
                        local dStart = dToExit + CrossingEuclidean(ex.x, ex.y, vs.x, vs.y) * 1.08
                        if dStart < bestTm then
                            local row = distM[si]
                            for j = 1, #toIdxsTm do
                                local ei = toIdxsTm[j]
                                local mid = row[ei]
                                if mid < math.huge then
                                    local ve = verts[ei]
                                    local cand = dStart + mid + CrossingEuclidean(ve.x, ve.y, wTo.x, wTo.y) * 1.08
                                    if cand < bestTm then bestTm = cand end
                                end
                            end
                        end
                    end
                end
            end
            if bestTm < math.huge then
                return bestTm
            end
        end
    end
    if geo and type(geo.InferZoneForWorldPos) == "function" then
        if not fromZone or not (graph and graph.byZone and graph.byZone[fromZone]) then
            fromZone = geo:InferZoneForWorldPos(instA, wFrom.x, wFrom.y, 450) or fromZone
        end
        if not toZone or not (graph and graph.byZone and graph.byZone[toZone]) then
            toZone = geo:InferZoneForWorldPos(instA, wTo.x, wTo.y, 450) or toZone
        end
        if fromZone and toZone then
            local straightD = CrossingEuclidean(wFrom.x, wFrom.y, wTo.x, wTo.y)
            if straightD >= 600 then
                local overlapCustom = {
                    [2482] = true,
                    [2548] = true,
                    [2652] = true,
                }
                if not overlapCustom[fromZone] then
                    local infA = geo:InferZoneForWorldPos(instA, wFrom.x, wFrom.y, 80)
                    if infA and infA ~= fromZone and overlapCustom[infA] then
                        fromZone = infA
                    end
                end
                if not overlapCustom[toZone] then
                    local infB = geo:InferZoneForWorldPos(instA, wTo.x, wTo.y, 80)
                    if infB and infB ~= toZone and overlapCustom[infB] then
                        toZone = infB
                    end
                end
            end
        end
    end

    if not fromZone or not toZone or fromZone == toZone then
        return nil
    end

    local fromIdxs = graph and graph.byZone and graph.byZone[fromZone]
    local toIdxs = graph and graph.byZone and graph.byZone[toZone]
    if not fromIdxs or #fromIdxs == 0 or not toIdxs or #toIdxs == 0 then
        if timbermawBlocked then
            local openGraph = self:BuildCrossingGraph(instA, false)
            local openFrom = openGraph and openGraph.byZone and openGraph.byZone[fromZone]
            local openTo = openGraph and openGraph.byZone and openGraph.byZone[toZone]
            if openFrom and #openFrom > 0 and openTo and #openTo > 0 then
                return false
            end
        end
        return nil
    end

    local verts = graph.verts
    local distM = graph.dist
    local best = math.huge
    for i = 1, #fromIdxs do
        local si = fromIdxs[i]
        local vs = verts[si]
        local dStart = CrossingEuclidean(wFrom.x, wFrom.y, vs.x, vs.y) * 1.08
        if dStart < best then
            local row = distM[si]
            for j = 1, #toIdxs do
                local ei = toIdxs[j]
                local mid = row[ei]
                if mid < math.huge then
                    local ve = verts[ei]
                    local cand = dStart + mid + CrossingEuclidean(ve.x, ve.y, wTo.x, wTo.y) * 1.08
                    if cand < best then
                        best = cand
                    end
                end
            end
        end
    end

    if best == math.huge then
        return false
    end

    local pairKey = tostring(fromZone) .. ":" .. tostring(toZone)
    if self.OPEN_BORDER_PAIRS and self.OPEN_BORDER_PAIRS[pairKey] then
        local directDist = CrossingEuclidean(wFrom.x, wFrom.y, wTo.x, wTo.y)
        best = math.min(best, directDist * 1.25)
    end
    return best
end

function TravelNetwork:HydrateStaticCoords()
    if self._staticCoordsHydrated then return false end
    if not (_G.C_Map and type(_G.C_Map.GetWorldPosFromMapPos) == "function" and _G.CreateVector2D) then
        return false
    end
    self._staticCoordsHydrated = true
    local changed = false
    local function resolveFromMap(p)
        if not p or not IsSafeNumber(p.uiMapID) or not IsSafeNumber(p.mapX) or not IsSafeNumber(p.mapY) then
            return nil
        end
        local ok, cInst, vec = pcall(_G.C_Map.GetWorldPosFromMapPos, p.uiMapID, _G.CreateVector2D(p.mapX / 100, p.mapY / 100))
        if ok and IsSafeNumber(cInst) and vec and vec.GetXY then
            local okXY, wy, wx = pcall(vec.GetXY, vec)
            if okXY and IsSafeNumber(wy) and IsSafeNumber(wx) then
                return cInst, wy, wx
            end
        end
        return nil
    end
    for _, node in pairs(self.FLIGHT_NODES or {}) do
        if type(node) == "table" and node.uiMapID and not (self.ZONE_BOUNDS and self.ZONE_BOUNDS[node.uiMapID]) then
            local cInst, wx, wy = resolveFromMap(node)
            if wx and wy and (math.abs((node.x or 0) - wx) > 5 or math.abs((node.y or 0) - wy) > 5) then
                node.instanceID = cInst or node.instanceID
                node.x = wx
                node.y = wy
                changed = true
            end
        end
    end
    for _, tr in ipairs(self.TRANSPORTS or {}) do
        for _, key in ipairs({ "from", "to" }) do
            local p = tr and tr[key]
            if type(p) == "table" and p.coordSpace ~= "map" and p.uiMapID and p.mapX and p.mapY then
                local cInst, wx, wy = resolveFromMap(p)
                if wx and wy and (math.abs((p.x or 0) - wx) > 5 or math.abs((p.y or 0) - wy) > 5) then
                    p.instanceID = cInst or p.instanceID
                    p.x = wx
                    p.y = wy
                    changed = true
                end
            end
        end
    end
    if changed then
        self:BumpGraphRevision()
    end
    return changed
end

function TravelNetwork:HydrateContinents(currentMapID)
    self:HydrateStaticCoords()
    if not self._continentsHydrated then
        self._continentsHydrated = true
        for _, mID in ipairs(self.CONTINENT_MAPS) do
            self:HydrateFromClient(mID)
        end
    end
    if currentMapID then
        self:HydrateFromClient(currentMapID)
    end
end

