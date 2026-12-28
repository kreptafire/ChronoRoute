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
        { npcID = 12042,  name = "Loganaar",              zoneName = "Moonglade",         mapID = 1450, x = 52.5, y = 40.6, faction = "Neutral" },
        { npcID = 4217,   name = "Mathrengyl Bearwalker", zoneName = "Darnassus",         mapID = 1457, x = 35.4, y = 8.4,  faction = "Alliance" },
        { npcID = 3033,   name = "Turak Runetotem",       zoneName = "Thunder Bluff",     mapID = 1456, x = 76.5, y = 27.2, faction = "Horde" },
        { npcID = 3602,   name = "Kal",                   zoneName = "Teldrassil",        mapID = 1438, x = 56.0, y = 61.6, faction = "Alliance" },
        { npcID = 3064,   name = "Gennia Runetotem",      zoneName = "Mulgore",           mapID = 1412, x = 48.5, y = 59.6, faction = "Horde" },
        { npcID = 3597,   name = "Mardant Strongoak",     zoneName = "Shadowglen",        mapID = 1438, x = 58.6, y = 40.3, faction = "Alliance", maxLevel = 6 },
        { npcID = 3060,   name = "Gart Mistrunner",       zoneName = "Camp Narache",      mapID = 1412, x = 44.6, y = 76.5, faction = "Horde",    maxLevel = 6 },
        { npcID = 251373, name = "Xyton Silverwind",      zoneName = "Zephras Isle",      mapID = 2521, x = 41.7, y = 23.3, faction = "Neutral",  maxLevel = 6 },
        { npcID = 254081, name = "Naeluna Swiftmend",     zoneName = "Zephras Isle",      mapID = 2521, x = 45.2, y = 44.2, faction = "Neutral" },
        { npcID = 5504,   name = "Sheldras Moontree",     zoneName = "Stormwind",         mapID = 1453, x = 35.8, y = 67.4, faction = "Alliance" },
        { npcID = 8142,   name = "Jannos Lighthoof",      zoneName = "Feralas",           mapID = 1444, x = 76.0, y = 42.3, faction = "Horde" },
        { npcID = 9465,   name = "Golhine the Hooded",    zoneName = "Felwood",           mapID = 1448, x = 61.9, y = 24.5, faction = "Alliance" },
    },
    WARRIOR = {
        { npcID = 5479,   name = "Wu Shen",               zoneName = "Stormwind",         mapID = 1453, x = 80.5, y = 59.9, faction = "Alliance" },
        { npcID = 5113,   name = "Bilban Tosslespanner",  zoneName = "Ironforge",         mapID = 1455, x = 65.9, y = 88.4, faction = "Alliance" },
        { npcID = 4087,   name = "Arias'ta Bladesinger",  zoneName = "Darnassus",         mapID = 1457, x = 58.7, y = 34.9, faction = "Alliance" },
        { npcID = 3354,   name = "Sorek",                 zoneName = "Orgrimmar",         mapID = 1454, x = 80.2, y = 32.5, faction = "Horde" },
        { npcID = 3042,   name = "Torm Ragetotem",        zoneName = "Thunder Bluff",     mapID = 1456, x = 57.5, y = 87.2, faction = "Horde" },
        { npcID = 4593,   name = "Baltus Fowler",         zoneName = "Undercity",         mapID = 1458, x = 47.3, y = 17.1, faction = "Horde" },
        { npcID = 913,    name = "Lyria Du Lac",          zoneName = "Elwynn Forest",     mapID = 1429, x = 41.1, y = 65.8, faction = "Alliance" },
        { npcID = 3169,   name = "Tarshaw Jaggedscar",    zoneName = "Durotar",           mapID = 1411, x = 54.2, y = 42.5, faction = "Horde" },
        { npcID = 911,    name = "Llane Beshere",         zoneName = "Northshire Valley", mapID = 1429, x = 50.2, y = 42.3, faction = "Alliance", maxLevel = 6 },
        { npcID = 912,    name = "Thran Khorman",         zoneName = "Coldridge Valley",  mapID = 1426, x = 28.8, y = 67.2, faction = "Alliance", maxLevel = 6 },
        { npcID = 3593,   name = "Alyissia",              zoneName = "Shadowglen",        mapID = 1438, x = 59.6, y = 38.4, faction = "Alliance", maxLevel = 6 },
        { npcID = 2119,   name = "Dannal Stern",          zoneName = "Deathknell",        mapID = 1420, x = 32.7, y = 65.6, faction = "Horde",    maxLevel = 6 },
        { npcID = 3153,   name = "Frang",                 zoneName = "Valley of Trials",  mapID = 1411, x = 42.9, y = 69.4, faction = "Horde",    maxLevel = 6 },
        { npcID = 251964, name = "Blademaster Ren",       zoneName = "Zephras Isle",      mapID = 2521, x = 43.6, y = 24.1, faction = "Neutral",  maxLevel = 6 },
        { npcID = 254088, name = "Corsan Earthrazer",     zoneName = "Zephras Isle",      mapID = 2521, x = 45.0, y = 45.1, faction = "Neutral" },
        { npcID = 1229,   name = "Granis Swiftaxe",       zoneName = "Dun Morogh",        mapID = 1426, x = 47.4, y = 52.6, faction = "Alliance" },
        { npcID = 3598,   name = "Kyra Windblade",        zoneName = "Teldrassil",        mapID = 1438, x = 56.2, y = 59.2, faction = "Alliance" },
        { npcID = 2131,   name = "Austil de Mon",         zoneName = "Tirisfal Glades",   mapID = 1420, x = 61.9, y = 52.5, faction = "Horde" },
        { npcID = 3063,   name = "Krang Stonehoof",       zoneName = "Mulgore",           mapID = 1412, x = 48.4, y = 63.7, faction = "Horde" },
        { npcID = 985,    name = "Malosh",                zoneName = "Swamp of Sorrows",  mapID = 1435, x = 44.9, y = 57.6, faction = "Horde" },
        { npcID = 8141,   name = "Captain Evencane",      zoneName = "Dustwallow Marsh",  mapID = 1445, x = 67.9, y = 48.4, faction = "Alliance" },
    },
    HUNTER = {
        { npcID = 5515,   name = "Einris Brightspear",    zoneName = "Stormwind",         mapID = 1453, x = 61.6, y = 15.2, faction = "Alliance" },
        { npcID = 5116,   name = "Olmin Burningbeard",    zoneName = "Ironforge",         mapID = 1455, x = 70.9, y = 83.6, faction = "Alliance" },
        { npcID = 4138,   name = "Jocaste",               zoneName = "Darnassus",         mapID = 1457, x = 40.4, y = 8.5,  faction = "Alliance" },
        { npcID = 3352,   name = "Ormak Grimshot",        zoneName = "Orgrimmar",         mapID = 1454, x = 66.1, y = 18.5, faction = "Horde" },
        { npcID = 3039,   name = "Holt Thunderhorn",      zoneName = "Thunder Bluff",     mapID = 1456, x = 57.4, y = 89.2, faction = "Horde" },
        { npcID = 3601,   name = "Dazalar",               zoneName = "Teldrassil",        mapID = 1438, x = 56.7, y = 59.5, faction = "Alliance" },
        { npcID = 3171,   name = "Thotar",                zoneName = "Durotar",           mapID = 1411, x = 51.8, y = 43.5, faction = "Horde" },
        { npcID = 248415, name = "Tordrin Sternblade",    zoneName = "Northshire Valley", mapID = 1429, x = 51.2, y = 40.8, faction = "Alliance", maxLevel = 6 },
        { npcID = 895,    name = "Thorgas Grimson",       zoneName = "Coldridge Valley",  mapID = 1426, x = 29.2, y = 67.5, faction = "Alliance", maxLevel = 6 },
        { npcID = 3596,   name = "Ayanna Everstride",     zoneName = "Shadowglen",        mapID = 1438, x = 58.7, y = 40.5, faction = "Alliance", maxLevel = 6 },
        { npcID = 3154,   name = "Jen'shan",              zoneName = "Valley of Trials",  mapID = 1411, x = 42.8, y = 69.3, faction = "Horde",    maxLevel = 6 },
        { npcID = 3061,   name = "Lanka Farshot",         zoneName = "Camp Narache",      mapID = 1412, x = 44.0, y = 76.3, faction = "Horde",    maxLevel = 6 },
        { npcID = 251376, name = "Tai'ree Farsight",      zoneName = "Zephras Isle",      mapID = 2521, x = 42.5, y = 23.8, faction = "Neutral",  maxLevel = 6 },
        { npcID = 254084, name = "Elayaa Easewind",       zoneName = "Zephras Isle",      mapID = 2521, x = 45.3, y = 44.2, faction = "Neutral" },
        { npcID = 251507, name = "Josephine Carson",      zoneName = "Elwynn Forest",     mapID = 1429, x = 41.1, y = 66.2, faction = "Alliance" },
        { npcID = 1231,   name = "Grif Wildheart",        zoneName = "Dun Morogh",        mapID = 1426, x = 45.8, y = 53.0, faction = "Alliance" },
        { npcID = 3065,   name = "Yaw Sharpmane",         zoneName = "Mulgore",           mapID = 1412, x = 46.9, y = 59.6, faction = "Horde" },
        { npcID = 10930,  name = "Dargh Trueaim",         zoneName = "Loch Modan",        mapID = 1432, x = 82.4, y = 62.4, faction = "Alliance" },
        { npcID = 1404,   name = "Kragg",                 zoneName = "Stranglethorn Vale",mapID = 1434, x = 31.2, y = 28.7, faction = "Horde" },
        { npcID = 987,    name = "Ogromm",                zoneName = "Swamp of Sorrows",  mapID = 1435, x = 47.3, y = 53.4, faction = "Horde" },
        { npcID = 3963,   name = "Danlaar Nightstride",   zoneName = "Ashenvale",         mapID = 1440, x = 50.1, y = 68.0, faction = "Alliance" },
        { npcID = 5501,   name = "Kaerbrus",              zoneName = "Felwood",           mapID = 1448, x = 61.9, y = 23.6, faction = "Alliance" },
    },
    MAGE = {
        { npcID = 331,    name = "Larimaine Purdue",      zoneName = "Stormwind",         mapID = 1453, x = 48.2, y = 87.2, faction = "Alliance" },
        { npcID = 5144,   name = "Bink",                  zoneName = "Ironforge",         mapID = 1455, x = 27.2, y = 8.3,  faction = "Alliance" },
        { npcID = 5885,   name = "Deino",                 zoneName = "Orgrimmar",         mapID = 1454, x = 38.4, y = 86.1, faction = "Horde" },
        { npcID = 4568,   name = "Anastasia Hartwell",    zoneName = "Undercity",         mapID = 1458, x = 85.1, y = 10.0, faction = "Horde" },
        { npcID = 328,    name = "Zaldimar Wefhellt",     zoneName = "Elwynn Forest",     mapID = 1429, x = 43.2, y = 66.2, faction = "Alliance" },
        { npcID = 5880,   name = "Un'Thuwa",              zoneName = "Durotar",           mapID = 1411, x = 56.3, y = 75.1, faction = "Horde" },
        { npcID = 198,    name = "Khelden Bremen",        zoneName = "Northshire Valley", mapID = 1429, x = 49.7, y = 39.4, faction = "Alliance", maxLevel = 6 },
        { npcID = 944,    name = "Marryk Nurribit",       zoneName = "Coldridge Valley",  mapID = 1426, x = 28.7, y = 66.4, faction = "Alliance", maxLevel = 6 },
        { npcID = 2124,   name = "Isabella",              zoneName = "Deathknell",        mapID = 1420, x = 30.9, y = 66.1, faction = "Horde",    maxLevel = 6 },
        { npcID = 5884,   name = "Mai'ah",                zoneName = "Valley of Trials",  mapID = 1411, x = 42.5, y = 69.0, faction = "Horde",    maxLevel = 6 },
        { npcID = 251379, name = "Dorii Brightwhisper",   zoneName = "Zephras Isle",      mapID = 2521, x = 41.5, y = 23.7, faction = "Alliance", maxLevel = 6 },
        { npcID = 254086, name = "Shenaan Spellwind",     zoneName = "Zephras Isle",      mapID = 2521, x = 45.1, y = 45.9, faction = "Neutral" },
        { npcID = 2128,   name = "Cain Firesong",         zoneName = "Tirisfal Glades",   mapID = 1420, x = 62.0, y = 52.5, faction = "Horde" },
        { npcID = 3047,   name = "Archmage Shymm",        zoneName = "Thunder Bluff",     mapID = 1456, x = 22.8, y = 14.5, faction = "Horde" },
    },
    PALADIN = {
        { npcID = 928,    name = "Lord Grayson Shadowbreaker", zoneName = "Stormwind",    mapID = 1453, x = 48.4, y = 50.2, faction = "Alliance" },
        { npcID = 5149,   name = "Beldruk Doombrow",      zoneName = "Ironforge",         mapID = 1455, x = 24.6, y = 4.5,  faction = "Alliance" },
        { npcID = 927,    name = "Brother Wilhelm",       zoneName = "Elwynn Forest",     mapID = 1429, x = 41.1, y = 66.0, faction = "Alliance" },
        { npcID = 925,    name = "Brother Sammuel",       zoneName = "Northshire Valley", mapID = 1429, x = 50.4, y = 42.1, faction = "Alliance", maxLevel = 6 },
        { npcID = 926,    name = "Bromos Grummner",       zoneName = "Coldridge Valley",  mapID = 1426, x = 28.8, y = 68.3, faction = "Alliance", maxLevel = 6 },
        { npcID = 244808, name = "Aramis Hammerhand",     zoneName = "Deathknell",        mapID = 1420, x = 31.1, y = 66.4, faction = "Horde",    maxLevel = 6 },
        { npcID = 1232,   name = "Azar Stronghammer",     zoneName = "Dun Morogh",        mapID = 1426, x = 47.6, y = 52.1, faction = "Alliance" },
        { npcID = 246152, name = "Shari Stilwell",        zoneName = "Tirisfal Glades",   mapID = 1420, x = 60.2, y = 52.7, faction = "Horde" },
        { npcID = 8140,   name = "Brother Karman",        zoneName = "Dustwallow Marsh",  mapID = 1445, x = 67.4, y = 47.4, faction = "Alliance" },
        { npcID = 246344, name = "Alodan the Hopeful",    zoneName = "Thunder Bluff",     mapID = 1456, x = 25.4, y = 14.6, faction = "Horde" },
        { npcID = 260093, name = "Garen Largo",           zoneName = "Undercity",         mapID = 1458, x = 47.5, y = 15.0, faction = "Horde" },
    },
    PRIEST = {
        { npcID = 376,    name = "High Priestess Laurena", zoneName = "Stormwind",        mapID = 1453, x = 49.5, y = 44.6, faction = "Alliance" },
        { npcID = 5141,   name = "High Priest Rohan",     zoneName = "Ironforge",         mapID = 1455, x = 27.0, y = 7.3,  faction = "Alliance" },
        { npcID = 11401,  name = "Priestess Alathea",     zoneName = "Darnassus",         mapID = 1457, x = 39.2, y = 81.1, faction = "Alliance" },
        { npcID = 6018,   name = "Ur'kyo",                zoneName = "Orgrimmar",         mapID = 1454, x = 35.6, y = 87.7, faction = "Horde" },
        { npcID = 3045,   name = "Miles Welsh",           zoneName = "Thunder Bluff",     mapID = 1456, x = 25.4, y = 20.9, faction = "Horde" },
        { npcID = 4606,   name = "Father Lankester",      zoneName = "Undercity",         mapID = 1458, x = 49.6, y = 15.6, faction = "Horde" },
        { npcID = 377,    name = "Priestess Josetta",     zoneName = "Elwynn Forest",     mapID = 1429, x = 43.3, y = 65.7, faction = "Alliance" },
        { npcID = 375,    name = "Priestess Anetta",      zoneName = "Northshire Valley", mapID = 1429, x = 49.8, y = 39.5, faction = "Alliance", maxLevel = 6 },
        { npcID = 837,    name = "Branstock Khalder",     zoneName = "Coldridge Valley",  mapID = 1426, x = 28.6, y = 66.4, faction = "Alliance", maxLevel = 6 },
        { npcID = 3595,   name = "Shanda",                zoneName = "Shadowglen",        mapID = 1438, x = 59.2, y = 40.4, faction = "Alliance", maxLevel = 6 },
        { npcID = 2123,   name = "Dark Cleric Duesten",   zoneName = "Deathknell",        mapID = 1420, x = 31.1, y = 66.0, faction = "Horde",    maxLevel = 6 },
        { npcID = 3707,   name = "Ken'jai",               zoneName = "Valley of Trials",  mapID = 1411, x = 42.4, y = 68.8, faction = "Horde",    maxLevel = 6 },
        { npcID = 1226,   name = "Maxan Anvol",           zoneName = "Dun Morogh",        mapID = 1426, x = 47.3, y = 52.2, faction = "Alliance" },
        { npcID = 2129,   name = "Dark Cleric Beryl",     zoneName = "Tirisfal Glades",   mapID = 1420, x = 61.6, y = 52.2, faction = "Horde" },
        { npcID = 3706,   name = "Tai'jin",               zoneName = "Durotar",           mapID = 1411, x = 54.3, y = 42.9, faction = "Horde" },
    },
    ROGUE = {
        { npcID = 918,    name = "Osborne the Night Man", zoneName = "Stormwind",         mapID = 1453, x = 77.4, y = 65.3, faction = "Alliance" },
        { npcID = 5165,   name = "Fenthwick",             zoneName = "Ironforge",         mapID = 1455, x = 51.5, y = 15.3, faction = "Alliance" },
        { npcID = 4163,   name = "Syurna",                zoneName = "Darnassus",         mapID = 1457, x = 37.0, y = 21.9, faction = "Alliance" },
        { npcID = 3401,   name = "Shenthul",              zoneName = "Orgrimmar",         mapID = 1454, x = 43.1, y = 53.7, faction = "Horde" },
        { npcID = 4584,   name = "Carolyn Ward",          zoneName = "Undercity",         mapID = 1458, x = 83.9, y = 72.1, faction = "Horde" },
        { npcID = 917,    name = "Keryn Sylvius",         zoneName = "Elwynn Forest",     mapID = 1429, x = 43.9, y = 65.9, faction = "Alliance" },
        { npcID = 3170,   name = "Kaplak",                zoneName = "Durotar",           mapID = 1411, x = 52.0, y = 43.7, faction = "Horde" },
        { npcID = 915,    name = "Jorik Kerridan",        zoneName = "Northshire Valley", mapID = 1429, x = 50.3, y = 39.9, faction = "Alliance", maxLevel = 6 },
        { npcID = 916,    name = "Solm Hargrin",          zoneName = "Coldridge Valley",  mapID = 1426, x = 28.4, y = 67.5, faction = "Alliance", maxLevel = 6 },
        { npcID = 3594,   name = "Frahun Shadewhisper",   zoneName = "Shadowglen",        mapID = 1438, x = 59.6, y = 38.7, faction = "Alliance", maxLevel = 6 },
        { npcID = 2122,   name = "David Trias",           zoneName = "Deathknell",        mapID = 1420, x = 32.5, y = 65.7, faction = "Horde",    maxLevel = 6 },
        { npcID = 3155,   name = "Rwag",                  zoneName = "Valley of Trials",  mapID = 1411, x = 41.3, y = 68.0, faction = "Horde",    maxLevel = 6 },
        { npcID = 251389, name = "Akeri Duskblade",       zoneName = "Zephras Isle",      mapID = 2521, x = 43.7, y = 24.4, faction = "Neutral",  maxLevel = 6 },
        { npcID = 254087, name = "Miriaan Mistblade",     zoneName = "Zephras Isle",      mapID = 2521, x = 43.1, y = 43.3, faction = "Neutral" },
        { npcID = 1234,   name = "Hogral Bakkan",         zoneName = "Dun Morogh",        mapID = 1426, x = 47.6, y = 52.6, faction = "Alliance" },
        { npcID = 3599,   name = "Jannok Breezesong",     zoneName = "Teldrassil",        mapID = 1438, x = 56.4, y = 60.1, faction = "Alliance" },
        { npcID = 1411,   name = "Ian Strom",             zoneName = "Stranglethorn Vale",mapID = 1434, x = 26.8, y = 77.2, faction = "Neutral" },
        { npcID = 205729, name = "Boarton Shadetotem",    zoneName = "Thunder Bluff",     mapID = 1456, x = 39.4, y = 65.8, faction = "Horde" },
    },
    SHAMAN = {
        { npcID = 3344,   name = "Kardris Dreamseeker",   zoneName = "Orgrimmar",         mapID = 1454, x = 38.8, y = 36.4, faction = "Horde" },
        { npcID = 3032,   name = "Beram Skychaser",       zoneName = "Thunder Bluff",     mapID = 1456, x = 22.8, y = 19.5, faction = "Horde" },
        { npcID = 3173,   name = "Swart",                 zoneName = "Durotar",           mapID = 1411, x = 54.4, y = 42.6, faction = "Horde" },
        { npcID = 3157,   name = "Shikrik",               zoneName = "Valley of Trials",  mapID = 1411, x = 42.4, y = 69.0, faction = "Horde",    maxLevel = 6 },
        { npcID = 3062,   name = "Meela Dawnstrider",     zoneName = "Camp Narache",      mapID = 1412, x = 44.6, y = 76.6, faction = "Horde",    maxLevel = 6 },
        { npcID = 257446, name = "Teo Hammerstorm",       zoneName = "Coldridge Valley",  mapID = 1426, x = 28.8, y = 66.2, faction = "Alliance", maxLevel = 6 },
        { npcID = 251374, name = "Windshaper Boro",       zoneName = "Zephras Isle",      mapID = 2521, x = 42.8, y = 23.6, faction = "Horde",    maxLevel = 6 },
        { npcID = 254082, name = "Aarnor Galestrike",     zoneName = "Zephras Isle",      mapID = 2521, x = 43.5, y = 44.9, faction = "Horde" },
        { npcID = 3066,   name = "Narm Skychaser",        zoneName = "Mulgore",           mapID = 1412, x = 47.4, y = 62.5, faction = "Horde" },
        { npcID = 258113, name = "Ingrid Dunwald",        zoneName = "Dun Morogh",        mapID = 1426, x = 47.6, y = 52.0, faction = "Alliance" },
        { npcID = 258098, name = "Eldrun Stormbreaker",   zoneName = "Ironforge",         mapID = 1455, x = 47.1, y = 13.8, faction = "Alliance" },
        { npcID = 986,    name = "Haromm",                zoneName = "Swamp of Sorrows",  mapID = 1435, x = 48.2, y = 57.9, faction = "Horde" },
    },
    WARLOCK = {
        { npcID = 461,    name = "Demisette Cloyce",      zoneName = "Stormwind",         mapID = 1453, x = 39.2, y = 85.0, faction = "Alliance" },
        { npcID = 5172,   name = "Briarthorn",            zoneName = "Ironforge",         mapID = 1455, x = 50.4, y = 5.7,  faction = "Alliance" },
        { npcID = 3325,   name = "Grol'dar",              zoneName = "Orgrimmar",         mapID = 1454, x = 48.0, y = 45.9, faction = "Horde" },
        { npcID = 4563,   name = "Kaal Soulreaper",       zoneName = "Undercity",         mapID = 1458, x = 86.2, y = 15.9, faction = "Horde" },
        { npcID = 906,    name = "Maximillian Crowe",     zoneName = "Elwynn Forest",     mapID = 1429, x = 44.4, y = 66.2, faction = "Alliance" },
        { npcID = 459,    name = "Drusilla La Salle",     zoneName = "Northshire Valley", mapID = 1429, x = 49.9, y = 42.6, faction = "Alliance", maxLevel = 6 },
        { npcID = 460,    name = "Alamar Grimm",          zoneName = "Coldridge Valley",  mapID = 1426, x = 28.6, y = 66.1, faction = "Alliance", maxLevel = 6 },
        { npcID = 2126,   name = "Maximillion",           zoneName = "Deathknell",        mapID = 1420, x = 30.9, y = 66.3, faction = "Horde",    maxLevel = 6 },
        { npcID = 3156,   name = "Nartok",                zoneName = "Valley of Trials",  mapID = 1411, x = 40.6, y = 68.5, faction = "Horde",    maxLevel = 6 },
        { npcID = 5612,   name = "Gimrizz Shadowcog",     zoneName = "Dun Morogh",        mapID = 1426, x = 47.3, y = 53.7, faction = "Alliance" },
        { npcID = 2127,   name = "Rupert Boch",           zoneName = "Tirisfal Glades",   mapID = 1420, x = 61.6, y = 52.4, faction = "Horde" },
        { npcID = 3172,   name = "Dhugru Gorelust",       zoneName = "Durotar",           mapID = 1411, x = 54.4, y = 41.2, faction = "Horde" },
        { npcID = 988,    name = "Kartosh",               zoneName = "Swamp of Sorrows",  mapID = 1435, x = 48.6, y = 55.6, faction = "Horde" },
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

local IsFactionCompatible = CR.IsFactionCompatible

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
    local rawLevel = (snapshot and tonumber(snapshot.level))
        or (_G.UnitLevel and tonumber(_G.UnitLevel("player")))
        or 0
    local playerLevel = math.max(rawLevel, self._knownMaxLevel or 0)
    local list = classFile and self.TRAINERS_BY_CLASS[classFile]
    if type(list) ~= "table" or #list == 0 then
        return nil
    end

    local pos = snapshot.position
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local cacheKey = nil
    if wPos and type(wPos.x) == "number" and type(wPos.y) == "number" then
        cacheKey = string.format("%s:%s:%s:%d:%d:%d:%s:%s",
            tostring(classFile), tostring(faction), tostring(pos.uiMapID),
            playerLevel, math.floor(wPos.x / 24), math.floor(wPos.y / 24),
            tostring(snapshot.hearthBindMapID or ""), tostring(snapshot.hearthReady == true))
        local c = self._bestTrainerCache and self._bestTrainerCache[cacheKey]
        if c then
            return c
        end
    end

    local travelOracle = oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    local vicinityYards = (CR.Config and CR.Config.Get and CR.Config:Get("classTrainerVicinityYards")) or 350

    local pInst = (wPos and wPos.instanceID) or pos.instanceID
        or (pos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pos.uiMapID))
        or 1
    local cands = {}
    local probePos = self._trainerProbeScratch
    if not probePos then
        probePos = { coordSpace = "map" }
        self._trainerProbeScratch = probePos
    end
    for _, tr in ipairs(list) do
        if IsFactionCompatible(tr.faction, faction) and (not tr.maxLevel or playerLevel <= tr.maxLevel) then
            local instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(tr.mapID))
                or pos.instanceID
                or 1
            probePos.uiMapID = tr.mapID
            probePos.instanceID = instID
            probePos.x = tr.x
            probePos.y = tr.y
            probePos.mapX = tr.x
            probePos.mapY = tr.y
            probePos.npcID = tr.npcID
            local distYards = PlanarDistYards(pos, probePos, net)
            cands[#cands + 1] = {
                tr = tr,
                instID = instID,
                distYards = distYards,
                sameCont = (instID == pInst),
                isHearthMap = (snapshot.hearthBindMapID ~= nil and tr.mapID == snapshot.hearthBindMapID),
            }
        end
    end
    table.sort(cands, function(a, b)
        if a.sameCont ~= b.sameCont then return a.sameCont end
        return a.distYards < b.distYards
    end)

    local evalList = {}
    local sameContAdded = 0
    local hearthAdded = false
    for i = 1, #cands do
        local item = cands[i]
        if item.sameCont and sameContAdded < 3 then
            evalList[#evalList + 1] = item
            sameContAdded = sameContAdded + 1
            if item.isHearthMap then hearthAdded = true end
        elseif item.isHearthMap and not hearthAdded then
            evalList[#evalList + 1] = item
            hearthAdded = true
        elseif #evalList == 0 then
            evalList[#evalList + 1] = item
        end
    end

    local bestTrainer, bestTPos, bestEstimate, bestDist, bestSeconds = nil, nil, nil, math.huge, math.huge
    for _, item in ipairs(evalList) do
        local tr = item.tr
        local instID = item.instID
        local distYards = item.distYards
        probePos.uiMapID = tr.mapID
        probePos.instanceID = instID
        probePos.x = tr.x
        probePos.y = tr.y
        probePos.mapX = tr.x
        probePos.mapY = tr.y
        probePos.npcID = tr.npcID
        local seconds, mode
        if travelOracle and travelOracle.EstimateTravelSeconds then
            seconds, mode = travelOracle:EstimateTravelSeconds(pos, probePos, snapshot)
        elseif travelOracle and travelOracle.PlanJourney then
            local j = travelOracle:PlanJourney(pos, probePos, snapshot)
            seconds = j and j.seconds
            mode = j and j.mode
        end
        if type(seconds) ~= "number" then
            seconds = (distYards < math.huge) and (distYards / 10) or 1200
            mode = "walk"
        end
        if seconds < bestSeconds or (math.abs(seconds - bestSeconds) < 0.01 and distYards < bestDist) then
            bestTrainer = tr
            bestTPos = {
                uiMapID = tr.mapID,
                instanceID = instID,
                x = tr.x,
                y = tr.y,
                mapX = tr.x,
                mapY = tr.y,
                coordSpace = "map",
                npcID = tr.npcID,
            }
            bestEstimate = bestEstimate or {}
            bestEstimate.seconds = seconds
            bestEstimate.mode = mode
            bestDist = distYards
            bestSeconds = seconds
        end
    end

    if not bestTrainer then
        return nil
    end

    if travelOracle and travelOracle.PlanJourney then
        local j = travelOracle:PlanJourney(pos, bestTPos, snapshot)
        if j then
            bestEstimate = j
        end
    end

    local sameMap = (pos.uiMapID == bestTrainer.mapID)
    local inVicinity = (sameMap and bestDist <= vicinityYards) == true
    local firstLeg = bestEstimate and bestEstimate.legs and bestEstimate.legs[1]
    local legLabel = nil
    if firstLeg and (firstLeg.kind == "spell" or firstLeg.kind == "item_teleport" or firstLeg.kind == "hearth") then
        legLabel = firstLeg.label
    end

    local res = {
        trainer = bestTrainer,
        classFile = classFile,
        tPos = bestTPos,
        travelSeconds = bestSeconds,
        travelMode = (bestEstimate and bestEstimate.mode) or "walk",
        travelLabel = legLabel,
        distanceYards = sameMap and bestDist or nil,
        inVicinity = inVicinity,
    }
    if cacheKey then
        self._bestTrainerCache = self._bestTrainerCache or {}
        self._bestTrainerCacheCount = self._bestTrainerCacheCount or 0
        if self._bestTrainerCacheCount >= 32 then
            self._bestTrainerCache = {}
            self._bestTrainerCacheCount = 0
        end
        self._bestTrainerCache[cacheKey] = res
        self._bestTrainerCacheCount = self._bestTrainerCacheCount + 1
    end
    return res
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
    self._bannerMemoKey = nil
    self._bannerMemoNode = nil
    self:ApplyDetourFastPath("class_trainer_banner_click")
    return true
end

function ClassTrainerRouting:CancelTrainerDetour()
    self._userRequestedDetour = false
    self._bannerMemoKey = nil
    self._bannerMemoNode = nil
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
    self._bannerMemoKey = nil
    self._bannerMemoNode = nil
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
    self._bannerMemoKey = nil
    self._bannerMemoNode = nil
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

    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local snapLevel = snapshot and snapshot.level
    local charDb = EnsureCharDB()
    local pos = snapshot and snapshot.position
    local posMap = pos and pos.uiMapID or 0
    local posInst = pos and pos.instanceID or 0
    local pxB = pos and type(pos.x) == "number" and math.floor(pos.x / 24 + 0.5) or 0
    local pyB = pos and type(pos.y) == "number" and math.floor(pos.y / 24 + 0.5) or 0
    local headId = (currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1] and currentPlan.orderedNodes[1].id) or ""
    local memoKey = table.concat({
        tostring(snapLevel or 0),
        tostring(snapshot and snapshot.classFile or ""),
        tostring(snapshot and snapshot.faction or ""),
        tostring(mode),
        tostring(skipRev),
        tostring(charDb and charDb.lastTrainedLevel or 0),
        tostring(charDb and charDb.dismissedTrainLevel or 0),
        (currentPlan and currentPlan.classTrainerStepActive == true) and "1" or "0",
        tostring(headId),
        tostring(posMap),
        tostring(posInst),
        tostring(pxB),
        tostring(pyB),
    }, "|")
    local node
    if type(currentPlan) == "table" and currentPlan.classTrainerRecommendation ~= nil then
        node = currentPlan.classTrainerRecommendation
    elseif self._bannerMemoKey == memoKey and self._bannerMemoOracle == oracle then
        node = self._bannerMemoNode or nil
        if type(currentPlan) == "table" then
            currentPlan.classTrainerRecommendation = node
            currentPlan._trainerEvalDone = true
            currentPlan._trainerEvalSnap = snapshot
            currentPlan._trainerEvalLevel = snapLevel
            currentPlan._trainerEvalSkipRev = skipRev
        end
    elseif type(currentPlan) == "table" and currentPlan._trainerEvalDone == true
        and currentPlan._trainerEvalSnap == snapshot
        and currentPlan._trainerEvalLevel == snapLevel
        and currentPlan._trainerEvalSkipRev == skipRev
    then
        node = nil
        self._bannerMemoKey = memoKey
        self._bannerMemoOracle = oracle
        self._bannerMemoNode = false
    else
        node = self:EvaluateNeed(snapshot, currentPlan, skippedNodes, oracle)
        self._bannerMemoKey = memoKey
        self._bannerMemoOracle = oracle
        self._bannerMemoNode = node or false
        if type(currentPlan) == "table" then
            currentPlan.classTrainerRecommendation = node
            currentPlan._trainerEvalDone = true
            currentPlan._trainerEvalSnap = snapshot
            currentPlan._trainerEvalLevel = snapLevel
            currentPlan._trainerEvalSkipRev = skipRev
        end
    end
    if not node then
        return nil, nil, false
    end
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
    plan.classTrainerRecommendation = node
    plan._trainerEvalDone = true
    plan._trainerEvalSnap = snapshot
    plan._trainerEvalLevel = snapshot and snapshot.level
    plan._trainerEvalSkipRev = (CR.Config and CR.Config._skipRevision) or 0
    plan.classTrainerStepActive = nil

    local mode = (CR.Config and CR.Config.Get and CR.Config:Get("classTrainerRoutingMode")) or "notify"
    local canAutoInsert = (mode == "auto")
        and node ~= nil
        and node.inVicinity == true
        and not plan.vendorStepActive
        and not plan.ahStepActive

    if node and (self._userRequestedDetour == true or canAutoInsert) then
        local insertStep = node
        local userDetour = (self._userRequestedDetour == true)
        CR.InjectPlanStep(plan, "class_trainer", insertStep, function(cleaned)
            if not userDetour and cleaned[1] and (cleaned[1].kind == "vendor" or cleaned[1].kind == "auction") then
                return 2
            end
            return 1
        end)
        plan.classTrainerStepActive = true
    else
        CR.InjectPlanStep(plan, "class_trainer", nil)
    end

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
    return true
end

function ClassTrainerRouting:OnTrainerUpdate()
    local isTradeskill = (_G.IsTradeskillTrainer and _G.IsTradeskillTrainer() == true) or false
    if isTradeskill then
        return false
    end
    self._visitedClassTrainer = true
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
