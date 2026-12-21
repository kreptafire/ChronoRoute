-- All-12-Profession Planner: skill/cap trainer milestones, cross-zone profession/specialization
-- quests, opportunistic vendor recipes & skill books, and leveling gear/skill coaching tips.
local _, CR = ...
CR = CR or _G.ChronoRoute

local ProfessionPlanner = {}
CR.Solver = CR.Solver or {}
CR.Solver.ProfessionPlanner = ProfessionPlanner

local MAP_PCT_TO_YARDS = 40

ProfessionPlanner.PROFESSIONS = {
    [129] = { id = 129, name = "First Aid",      secondary = true,  bookExpert = true,  questArtisan = true },
    [164] = { id = 164, name = "Blacksmithing",  secondary = false },
    [165] = { id = 165, name = "Leatherworking", secondary = false },
    [171] = { id = 171, name = "Alchemy",        secondary = false },
    [182] = { id = 182, name = "Herbalism",      secondary = false },
    [185] = { id = 185, name = "Cooking",        secondary = true,  bookExpert = true,  questArtisan = true },
    [186] = { id = 186, name = "Mining",         secondary = false },
    [197] = { id = 197, name = "Tailoring",      secondary = false },
    [202] = { id = 202, name = "Engineering",    secondary = false },
    [333] = { id = 333, name = "Enchanting",     secondary = false },
    [356] = { id = 356, name = "Fishing",        secondary = true,  bookExpert = true,  questArtisan = true },
    [393] = { id = 393, name = "Skinning",       secondary = false },
}

local PROF_QUEST_GROUPS = {
    -- ===================== MAJOR (Artisan unlocks, specs & signature chains) =====================
    -- First Aid Artisan (Triage / Trauma)
    {
        tier = "major", skillID = 129, minSkill = 225, idealMin = 35, idealMax = 55,
        tip = "Artisan First Aid (225->300): complete Triage quickly — focus Critical, then Badly Injured, then Injured soldiers.",
        ids = { 6622, 6623, 6624, 6625 },
    },
    -- Cooking Artisan (Clamlette Surprise)
    {
        tier = "major", skillID = 185, minSkill = 225, idealMin = 35, idealMax = 55,
        tip = "Artisan Cooking (225->300): bring 12 Giant Eggs (Feralas), 10 Zesty Clam Meat, and 20 Alterac Swiss to Gadgetzan.",
        ids = { 6610, 6611, 6612 },
    },
    -- Fishing Artisan (Nat Pagle)
    {
        tier = "major", skillID = 356, minSkill = 225, idealMin = 35, idealMax = 55,
        tip = "Artisan Fishing (225->300): Nat Pagle in Dustwallow Marsh sends you for 4 fish (Feralas, Swamp of Sorrows, STV, Desolace).",
        ids = { 6607, 6608, 6609 },
    },
    -- Leatherworking: Wild Leather & Specializations (Dragonscale / Tribal / Elemental)
    {
        tier = "major", skillID = 165, minSkill = 200, idealMin = 35, idealMax = 50,
        tip = "Wild Leather (Feralas): unlocks high-value Turtle/Wild Leather patterns to push LW efficiently toward 250+.",
        ids = { 2848, 2849, 2850, 2851, 2852, 2853, 2855, 2856, 2857, 2858, 2859, 2860 },
    },
    {
        tier = "major", skillID = 165, minSkill = 225, idealMin = 40, idealMax = 58,
        tip = "Leatherworking Specialization (Dragonscale=Mail, Tribal=Devilsaur/Feral/Caster, Elemental=Agi/Resist) — pick ONE permanently.",
        ids = { 5141, 5143, 5144, 5145, 5146, 5148 },
    },
    {
        tier = "major", skillID = 165, minSkill = 225, idealMin = 54, idealMax = 60,
        tip = "Forever Leatherworking (Hyjal): Leather for Inclement Weather — high-value endgame/leveling upgrade chain.",
        ids = { 90854 },
    },
    -- Blacksmithing: Armorsmith / Weaponsmith / Mithril Order
    {
        tier = "major", skillID = 164, minSkill = 200, idealMin = 40, idealMax = 55,
        tip = "Blacksmithing Specialization (Armorsmith vs Weaponsmith) — unlocks epic crafting paths at Lvl 40+.",
        ids = { 5283, 5284, 5301, 5302 },
    },
    {
        tier = "major", skillID = 164, minSkill = 210, idealMin = 40, idealMax = 52,
        tip = "Mithril Order (STV/Badlands): unlocks Ornate Mithril gear & pushes BS cleanly from 210 to ~245.",
        ids = { 2756, 2757, 2758, 2759, 2760, 2761, 2762, 2763, 2764, 2765, 2771, 2772, 2773, 3321 },
    },
    {
        tier = "major", skillID = 164, minSkill = 225, idealMin = 54, idealMax = 60,
        tip = "Forever Blacksmithing (Hyjal): Back to the Grind.",
        ids = { 92189 },
    },
    -- Tailoring: Shadoweave & Sacred Cloth
    {
        tier = "major", skillID = 197, minSkill = 225, idealMin = 43, idealMax = 56,
        tip = "Shadoweave Tailoring (Searing Gorge): unlocks strong Shadow-damage caster gear (Mask/Robe/Boots).",
        ids = { 3379, 3385, 3402 },
    },
    {
        tier = "major", skillID = 197, minSkill = 280, idealMin = 50, idealMax = 60,
        tip = "Mooncloth / Felcloth quest (Felwood): Sacred Cloth.",
        ids = { 6032 },
    },
    {
        tier = "major", skillID = 197, minSkill = 225, idealMin = 54, idealMax = 60,
        tip = "Forever Tailoring (Hyjal): Threading a Solution.",
        ids = { 95769 },
    },
    -- Engineering: Flash Bomb & Gnomish/Goblin Specialization
    {
        tier = "major", skillID = 202, minSkill = 1, idealMin = 30, idealMax = 45,
        tip = "Flash Bomb Recipe (Badlands): craft Flash Bomb using Blue Pearl from Pearl Divers or AH.",
        ids = { 1559 },
    },
    {
        tier = "major", skillID = 202, minSkill = 200, idealMin = 30, idealMax = 55,
        tip = "Engineering Specialization (Gnomish=Battle Chicken/Death Ray/Ripper-Everlook, Goblin=Sapper/Rocket Helm/Transporter-Gadgetzan).",
        ids = { 3526, 3629, 3630, 3632, 3633, 3634, 3635, 3637, 3639, 3640, 3641, 3642, 3643 },
    },
    -- Alchemy
    {
        tier = "major", skillID = 171, minSkill = 210, idealMin = 40, idealMax = 52,
        tip = "Badlands Reagent Run II: unlocks Philosopher's Stone / Transmutes prep and solid XP.",
        ids = { 2203, 2501 },
    },
    -- Cooking Cenarion Hold
    {
        tier = "major", skillID = 185, minSkill = 285, idealMin = 54, idealMax = 60,
        tip = "Silithus Cooking: Desert Recipe unlocks Smoked Desert Dumplings (+20 Str food).",
        ids = { 8307, 8313, 8317 },
    },
    -- Felwood Timbermaw / Salve gathering quests (Mining/Herb/Skinning/Enchanting 200)
    {
        tier = "major", minSkill = 200, idealMin = 48, idealMax = 60,
        tip = "Felwood Salve profession unlock: gather Salve from Felwood nodes/mobs to cleanse Songflower & Whipper Root.",
        ids = { 5883, 5884, 5885, 5886, 5888, 5889, 5890, 5891 },
    },
}

local PROF_QUEST_RULES = {}
for _, grp in ipairs(PROF_QUEST_GROUPS) do
    local rule = {
        tier = grp.tier,
        skillID = grp.skillID,
        minSkill = grp.minSkill or 1,
        idealMin = grp.idealMin or 1,
        idealMax = grp.idealMax or 60,
        tip = grp.tip,
    }
    for _, qID in ipairs(grp.ids) do
        PROF_QUEST_RULES[qID] = rule
    end
end
ProfessionPlanner.PROF_QUEST_RULES = PROF_QUEST_RULES

-- Trainers per profession & tier ("journeyman" cap 75->150, "expert" cap 150->225, "artisan" cap 225->300).
-- faction: "A" | "H" | "B"
ProfessionPlanner.TRAINERS = {
    -- Leatherworking (165)
    { skillID = 165, tier = "journeyman", maxCap = 75,  npcID = 5564,  name = "Simon Tanner",       faction = "A", mapID = 1453, x = 71.8, y = 62.9 },
    { skillID = 165, tier = "journeyman", maxCap = 75,  npcID = 5127,  name = "Fimble Finespindle", faction = "A", mapID = 1455, x = 39.8, y = 34.2 },
    { skillID = 165, tier = "journeyman", maxCap = 75,  npcID = 4212,  name = "Telonis",            faction = "A", mapID = 1457, x = 64.5, y = 21.6 },
    { skillID = 165, tier = "journeyman", maxCap = 75,  npcID = 3365,  name = "Karolek",            faction = "H", mapID = 1454, x = 62.8, y = 44.5 },
    { skillID = 165, tier = "journeyman", maxCap = 75,  npcID = 3007,  name = "Una",                faction = "H", mapID = 1456, x = 41.8, y = 42.6 },
    { skillID = 165, tier = "expert",     maxCap = 150, npcID = 5564,  name = "Simon Tanner",       faction = "A", mapID = 1453, x = 71.8, y = 62.9 },
    { skillID = 165, tier = "expert",     maxCap = 150, npcID = 5127,  name = "Fimble Finespindle", faction = "A", mapID = 1455, x = 39.8, y = 34.2 },
    { skillID = 165, tier = "expert",     maxCap = 150, npcID = 4212,  name = "Telonis",            faction = "A", mapID = 1457, x = 64.5, y = 21.6 },
    { skillID = 165, tier = "expert",     maxCap = 150, npcID = 3365,  name = "Karolek",            faction = "H", mapID = 1454, x = 62.8, y = 44.5 },
    { skillID = 165, tier = "expert",     maxCap = 150, npcID = 3007,  name = "Una",                faction = "H", mapID = 1456, x = 41.8, y = 42.6 },
    { skillID = 165, tier = "artisan",    maxCap = 225, npcID = 11097, name = "Drakk Stonehand",    faction = "A", mapID = 1425, x = 13.4, y = 43.4 },
    { skillID = 165, tier = "artisan",    maxCap = 225, npcID = 11098, name = "Hahrana Ironhide",   faction = "H", mapID = 1444, x = 74.4, y = 43.1 },
    -- Skinning (393)
    { skillID = 393, tier = "artisan",    maxCap = 225, npcID = 1292,  name = "Maris Granger",      faction = "A", mapID = 1453, x = 72.2, y = 61.5 },
    { skillID = 393, tier = "artisan",    maxCap = 225, npcID = 6291,  name = "Balthus Stoneflayer",faction = "A", mapID = 1455, x = 40.0, y = 32.6 },
    { skillID = 393, tier = "artisan",    maxCap = 225, npcID = 6292,  name = "Eladriel",           faction = "A", mapID = 1457, x = 64.3, y = 21.0 },
    { skillID = 393, tier = "artisan",    maxCap = 225, npcID = 7088,  name = "Thuwd",              faction = "H", mapID = 1454, x = 63.2, y = 45.2 },
    { skillID = 393, tier = "artisan",    maxCap = 225, npcID = 7089,  name = "Mooranta",           faction = "H", mapID = 1456, x = 44.4, y = 43.2 },
    -- Blacksmithing (164)
    { skillID = 164, tier = "artisan",    maxCap = 225, npcID = 5164,  name = "Grumnus Steelshaper",faction = "A", mapID = 1455, x = 50.2, y = 42.8 },
    { skillID = 164, tier = "artisan",    maxCap = 225, npcID = 11146, name = "Ironus Coldsteel",   faction = "A", mapID = 1455, x = 50.5, y = 43.2 },
    { skillID = 164, tier = "artisan",    maxCap = 225, npcID = 3355,  name = "Saru Steelfury",     faction = "H", mapID = 1454, x = 82.0, y = 23.1 },
    { skillID = 164, tier = "artisan",    maxCap = 225, npcID = 2836,  name = "Brikk Keencraft",    faction = "B", mapID = 1434, x = 29.0, y = 75.5 },
    -- Alchemy (171)
    { skillID = 171, tier = "artisan",    maxCap = 225, npcID = 11042, name = "Kylanna Windwhisper",faction = "A", mapID = 1444, x = 32.6, y = 43.8 },
    { skillID = 171, tier = "artisan",    maxCap = 225, npcID = 1386,  name = "Rogvar",             faction = "H", mapID = 1435, x = 48.4, y = 55.9 },
    -- Tailoring (197)
    { skillID = 197, tier = "artisan",    maxCap = 225, npcID = 11052, name = "Timothy Worthington",faction = "A", mapID = 1445, x = 66.2, y = 51.7 },
    { skillID = 197, tier = "artisan",    maxCap = 225, npcID = 11050, name = "Daryl Stack",        faction = "H", mapID = 1424, x = 63.7, y = 20.8 },
    { skillID = 197, tier = "artisan",    maxCap = 225, npcID = 11048, name = "Victor Ward",        faction = "H", mapID = 1458, x = 70.3, y = 29.8 },
    -- Engineering (202)
    { skillID = 202, tier = "artisan",    maxCap = 225, npcID = 8736,  name = "Buzzek Bracketswing",faction = "B", mapID = 1446, x = 52.3, y = 27.7 },
    { skillID = 202, tier = "artisan",    maxCap = 225, npcID = 5174,  name = "Springspindle Fizzlegear", faction = "A", mapID = 1455, x = 68.4, y = 44.0 },
    { skillID = 202, tier = "artisan",    maxCap = 225, npcID = 11017, name = "Roxxik",             faction = "H", mapID = 1454, x = 76.0, y = 25.1 },
    -- Enchanting (333)
    { skillID = 333, tier = "artisan",    maxCap = 225, npcID = 11072, name = "Kitta Firewind",     faction = "A", mapID = 1433, x = 87.6, y = 74.6 },
    { skillID = 333, tier = "artisan",    maxCap = 225, npcID = 11073, name = "Annora",             faction = "B", mapID = 1418, x = 42.5, y = 13.0 },
    { skillID = 333, tier = "artisan",    maxCap = 225, npcID = 11074, name = "Hgarth",             faction = "H", mapID = 1442, x = 49.2, y = 57.3 },
    -- Mining (186) & Herbalism (182)
    { skillID = 186, tier = "artisan",    maxCap = 225, npcID = 4254,  name = "Geofram Bouldertoe", faction = "A", mapID = 1455, x = 50.3, y = 26.0 },
    { skillID = 186, tier = "artisan",    maxCap = 225, npcID = 3357,  name = "Makaru",             faction = "H", mapID = 1454, x = 73.1, y = 26.5 },
    { skillID = 182, tier = "artisan",    maxCap = 225, npcID = 5566,  name = "Tannysa",            faction = "A", mapID = 1453, x = 54.4, y = 49.6 },
    { skillID = 182, tier = "artisan",    maxCap = 225, npcID = 3404,  name = "Jandi",              faction = "H", mapID = 1454, x = 55.6, y = 39.6 },
    -- First Aid (129), Cooking (185), Fishing (356): Journeyman up to cap 75
    { skillID = 129, tier = "journeyman", maxCap = 75,  npcID = 2327,  name = "Shaina Fuller",      faction = "A", mapID = 1453, x = 52.8, y = 45.4 },
    { skillID = 129, tier = "journeyman", maxCap = 75,  npcID = 3373,  name = "Arnok",              faction = "H", mapID = 1454, x = 34.1, y = 84.4 },
    { skillID = 185, tier = "journeyman", maxCap = 75,  npcID = 5482,  name = "Stephen Ryback",     faction = "A", mapID = 1453, x = 77.6, y = 53.0 },
    { skillID = 185, tier = "journeyman", maxCap = 75,  npcID = 3399,  name = "Zamja",              faction = "H", mapID = 1454, x = 57.5, y = 53.7 },
    { skillID = 356, tier = "journeyman", maxCap = 75,  npcID = 5493,  name = "Arnold Leland",      faction = "A", mapID = 1453, x = 55.0, y = 69.7 },
    { skillID = 356, tier = "journeyman", maxCap = 75,  npcID = 3332,  name = "Lumak",              faction = "H", mapID = 1454, x = 69.9, y = 29.6 },
}

-- Opportunistic vendor recipes & skill books (low-detour pickup when passing nearby).
ProfessionPlanner.VENDOR_RECIPES = {
    -- Leatherworking
    { itemID = 4294,  name = "Pattern: Hillman's Shoulders",        skillID = 165, minSkill = 130, maxSkill = 185, faction = "A", mapID = 1424, x = 48.94, y = 55.03, npcID = 2381, vendorName = "Micha Yance",         note = "Strong Agility leveling shoulders + skillup" },
    { itemID = 18949, name = "Pattern: Barbaric Bracers",           skillID = 165, minSkill = 155, maxSkill = 205, faction = "H", mapID = 1442, x = 45.6, y = 59.4, npcID = 11874, vendorName = "Masat T'andr",       note = "Limited-supply Agility bracer pattern" },
    { itemID = 8409,  name = "Pattern: Nightscape Shoulders",       skillID = 165, minSkill = 200, maxSkill = 245, faction = "A", mapID = 1444, x = 30.6, y = 42.8, npcID = 7854, vendorName = "Jangdor Swiftstrider", note = "Key Thick Leather leveling craft + Agi upgrade" },
    { itemID = 8409,  name = "Pattern: Nightscape Shoulders",       skillID = 165, minSkill = 200, maxSkill = 245, faction = "H", mapID = 1444, x = 74.5, y = 42.9, npcID = 8160, vendorName = "Nioma",                note = "Key Thick Leather leveling craft + Agi upgrade" },
    { itemID = 15725, name = "Pattern: Wicked Leather Gauntlets",   skillID = 165, minSkill = 260, maxSkill = 300, faction = "H", mapID = 1448, x = 34.4, y = 53.6, npcID = 11557, vendorName = "Meilosh",             note = "Timbermaw Friendly pattern (push LW 260->280)" },
    { itemID = 15734, name = "Pattern: Living Shoulders",           skillID = 165, minSkill = 270, maxSkill = 300, faction = "B", mapID = 1452, x = 60.8, y = 38.6, npcID = 11189, vendorName = "Qia",                 note = "Limited Winterspring Elemental LW craft" },
    { itemID = 15740, name = "Pattern: Frostsaber Boots",           skillID = 165, minSkill = 275, maxSkill = 300, faction = "B", mapID = 1452, x = 60.8, y = 38.6, npcID = 11189, vendorName = "Qia",                 note = "Great Agility Frostsaber boots pattern" },
    { itemID = 15724, name = "Pattern: Heavy Scorpid Bracers",      skillID = 165, minSkill = 245, maxSkill = 290, faction = "B", mapID = 1435, x = 47.6, y = 55.2, npcID = 12033, vendorName = "Werg Thickblade",     note = "Easy Rugged Leather skillups to 285" },
    -- Tailoring
    { itemID = 10311, name = "Pattern: Orange Martial Shirt",       skillID = 197, minSkill = 215, maxSkill = 270, faction = "A", mapID = 1439, x = 37.5, y = 44.1, npcID = 4226,  vendorName = "Ulthir",              note = "Cheap Mageweave leveling craft" },
    { itemID = 14468, name = "Pattern: Runecloth Bag",              skillID = 197, minSkill = 260, maxSkill = 300, faction = "B", mapID = 1452, x = 60.8, y = 38.6, npcID = 11189, vendorName = "Qia",                 note = "Essential 16-slot bag pattern (260-290)" },
    -- Blacksmithing
    { itemID = 7995,  name = "Plans: Mithril Scale Bracers",        skillID = 164, minSkill = 215, maxSkill = 265, faction = "B", mapID = 1434, x = 28.0, y = 74.6, npcID = 2843,  vendorName = "Jutak",               note = "Steady Mithril skillup plan" },
    { itemID = 12682, name = "Plans: Thorium Armor",                skillID = 164, minSkill = 250, maxSkill = 295, faction = "B", mapID = 1446, x = 51.0, y = 29.0, npcID = 8139,  vendorName = "Jabbey",              note = "Core Thorium skillup craft" },
    -- Engineering
    { itemID = 7561,  name = "Schematic: Goblin Jumper Cables",     skillID = 202, minSkill = 165, maxSkill = 240, faction = "B", mapID = 1446, x = 51.2, y = 29.5, npcID = 8131,  vendorName = "Blizrik Buckshot",    note = "Out-of-combat utility rez schematic" },
    { itemID = 10609, name = "Schematic: Mithril Mechanical Dragonling", skillID = 202, minSkill = 250, maxSkill = 300, faction = "B", mapID = 1452, x = 60.9, y = 37.7, npcID = 11185, vendorName = "Xizzer Fizzbolt", note = "High-value Engineering trinket" },
    -- Alchemy
    { itemID = 5642,  name = "Recipe: Free Action Potion",          skillID = 171, minSkill = 150, maxSkill = 225, faction = "A", mapID = 1437, x = 10.6, y = 60.5, npcID = 1471,  vendorName = "Xandar Goodbeard",    note = "High-value PvP/PvE leveling potion" },
    { itemID = 13478, name = "Recipe: Superior Mana Potion",        skillID = 171, minSkill = 260, maxSkill = 300, faction = "B", mapID = 1452, x = 60.2, y = 38.4, npcID = 11188, vendorName = "Evie Whirlbrew",      note = "Key mana potion recipe for 260->295" },
    -- Enchanting
    { itemID = 16221, name = "Formula: Enchant Chest - Major Health", skillID = 333, minSkill = 275, maxSkill = 300, faction = "B", mapID = 1443, x = 50.8, y = 39.2, npcID = 12043, vendorName = "Kulwia",            note = "+100 HP chest enchant & skillups" },
    -- First Aid Expert Book & Bandage Manuals (129)
    { itemID = 16084, name = "Expert First Aid - Under Wraps",      skillID = 129, minSkill = 125, maxSkill = 225, exactCap = 150, faction = "A", mapID = 1417, x = 27.0, y = 58.8, npcID = 2805, vendorName = "Deneb Walker",   note = "Unlocks First Aid 150->225 (Stromgarde)" },
    { itemID = 16084, name = "Expert First Aid - Under Wraps",      skillID = 129, minSkill = 125, maxSkill = 225, exactCap = 150, faction = "H", mapID = 1445, x = 36.5, y = 30.4, npcID = 4897, vendorName = "Balai Lok'Wein",  note = "Unlocks First Aid 150->225 (Brackenwall)" },
    { itemID = 16112, name = "Manual: Heavy Silk Bandage",          skillID = 129, minSkill = 180, maxSkill = 230, faction = "A", mapID = 1417, x = 27.0, y = 58.8, npcID = 2805, vendorName = "Deneb Walker",   note = "Key bandage upgrade & skillups" },
    { itemID = 16112, name = "Manual: Heavy Silk Bandage",          skillID = 129, minSkill = 180, maxSkill = 230, faction = "H", mapID = 1445, x = 36.5, y = 30.4, npcID = 4897, vendorName = "Balai Lok'Wein",  note = "Key bandage upgrade & skillups" },
    { itemID = 16113, name = "Manual: Mageweave Bandage",           skillID = 129, minSkill = 210, maxSkill = 260, faction = "A", mapID = 1417, x = 27.0, y = 58.8, npcID = 2805, vendorName = "Deneb Walker",   note = "Key bandage upgrade & skillups" },
    { itemID = 16113, name = "Manual: Mageweave Bandage",           skillID = 129, minSkill = 210, maxSkill = 260, faction = "H", mapID = 1445, x = 36.5, y = 30.4, npcID = 4897, vendorName = "Balai Lok'Wein",  note = "Key bandage upgrade & skillups" },
    -- Cooking Expert Book & High-Value Recipe (185)
    { itemID = 16072, name = "Expert Cookbook",                      skillID = 185, minSkill = 125, maxSkill = 225, exactCap = 150, faction = "A", mapID = 1440, x = 49.6, y = 67.1, npcID = 3955, vendorName = "Shandrina",      note = "Unlocks Cooking 150->225 (Silverwind Refuge)" },
    { itemID = 16072, name = "Expert Cookbook",                      skillID = 185, minSkill = 125, maxSkill = 225, exactCap = 150, faction = "H", mapID = 1443, x = 26.2, y = 76.6, npcID = 12033, vendorName = "Wulan",         note = "Unlocks Cooking 150->225 (Shadowprey Village)" },
    { itemID = 16111, name = "Recipe: Spiced Chili Crab",           skillID = 185, minSkill = 225, maxSkill = 275, faction = "B", mapID = 1446, x = 52.6, y = 28.0, npcID = 8137,  vendorName = "Gikkix",         note = "Easy Cooking 225->275 leveling food" },
    -- Fishing Expert Book (356)
    { itemID = 16083, name = "Expert Fishing - The Bass and You",   skillID = 356, minSkill = 125, maxSkill = 225, exactCap = 150, faction = "B", mapID = 1434, x = 27.5, y = 77.0, npcID = 2626,  vendorName = "Old Man Heming", note = "Unlocks Fishing 150->225 (Booty Bay)" },
}

-- Skill-bracket targets & gear/utility craft coaching milestones for all 12 professions.
ProfessionPlanner.COACHING_MILESTONES = {
    [165] = { -- Leatherworking (deep leveling + gear path)
        { maxRank = 65,  target = 75,  msg = "Craft Light Armor Kit / Embossed Leather Boots/Gloves to hit 75, then learn Journeyman LW." },
        { maxRank = 135, target = 150, msg = "Craft Cured Light Hide -> Toughened Leather Armor (or Hillman's Cloak) toward 150 + visit Expert trainer." },
        { maxRank = 195, target = 205, msg = "Craft Hillside/Barbaric/Dusky gear (Thick Armor Kits at 200) — check for Hillman's Shoulders & Barbaric Bracers upgrades." },
        { maxRank = 225, target = 225, msg = "Pick up Wild Leather chain in Feralas (35+ / 200 LW) & visit Artisan trainer (Drakk Stonehand / Hahrana Ironhide) by 225!" },
        { maxRank = 260, target = 265, msg = "Craft Nightscape Headband/Tunic/Boots (Thick Leather) -> choose Tribal/Elemental/Dragonscale spec at 225 / Lvl 40." },
        { maxRank = 300, target = 300, msg = "Craft Wicked Leather / Runic Leather / Devilsaur (Tribal) using Rugged Leather to cap at 300." },
    },
    [393] = { -- Skinning
        { maxRank = 75,  target = 75,  msg = "Skin every beast up to Lvl 15; train Journeyman at 65+ so Barrens/Westfall beasts don't lock you out." },
        { maxRank = 150, target = 150, msg = "Formula: (MobLevel * 5) <= Skinning Skill. Keep rank >= (PlayerLevel * 5) — train Expert before 150." },
        { maxRank = 225, target = 225, msg = "Train Artisan Skinning before Un'Goro/Winterspring (need 250-300 to skin Lvl 50-60 elites & Devilsaur)." },
        { maxRank = 300, target = 300, msg = "Skin Winterspring/Un'Goro/EPL beasts toward 300 (+10 Finkle's Skinner / +5 glove enchant helps reach 315)." },
    },
    [164] = { -- Blacksmithing
        { maxRank = 75,  target = 75,  msg = "Smelt Copper -> Rough Sharpening Stones & Runed Copper Belt/Bracers; train Journeyman at 65+." },
        { maxRank = 150, target = 150, msg = "Craft Silvered Bronze Boots/Gauntlets for plate/mail upgrades & Bronze Weightstones -> train Expert." },
        { maxRank = 225, target = 225, msg = "Craft Mithril Spurs (mount speed!) & Heavy Mithril Gauntlets -> start Mithril Order + Armorsmith/Weaponsmith at Lvl 40 / 200+." },
        { maxRank = 300, target = 300, msg = "Push Thorium Bracers/Boots/Helm toward 300; Mithril & Dense Sharpening/Weightstones stay useful." },
    },
    [197] = { -- Tailoring
        { maxRank = 75,  target = 75,  msg = "Craft Linen Bags & Heavy Linen Gloves (DE greens if Enchanting) -> train Journeyman." },
        { maxRank = 150, target = 150, msg = "Craft Woolen Bags -> Silk Bolts -> Azure Silk Hood/Pants for caster upgrades -> train Expert." },
        { maxRank = 225, target = 225, msg = "Craft Crimson Silk Vest / Black Mageweave Gloves (10-12 slot bags) -> train Artisan & start Shadoweave in Searing Gorge." },
        { maxRank = 300, target = 300, msg = "Craft Runecloth Bag (pattern in Winterspring) & Mooncloth cooldown every 4 days." },
    },
    [202] = { -- Engineering
        { maxRank = 75,  target = 75,  msg = "Craft Rough Blasting Powder & Rough Copper Bombs (free stun!) + Flying Tiger Goggles." },
        { maxRank = 150, target = 150, msg = "Craft Target Dummies, Heavy Dynamite & Bronze Tube (Duskwood quest) -> train Expert." },
        { maxRank = 225, target = 225, msg = "Craft Solid Blasting Powder & Mithril Frag Bombs -> unlock Gnomish/Goblin spec at 200 (Lvl 30+) for Everlook/Gadgetzan transporter!" },
        { maxRank = 300, target = 300, msg = "Craft Dense Dynamite & Thorium Shells/Widgits -> unlock Dimensional Ripper / Jumper Cables XL." },
    },
    [171] = { -- Alchemy
        { maxRank = 75,  target = 75,  msg = "Craft Minor Healing -> Swiftness / Minor Troll's Blood while saving Silverleaf & Peacebloom." },
        { maxRank = 150, target = 150, msg = "Craft Healing Potions & Elixir of Defense/Agility -> buy Free Action Potion in Menethil & train Expert." },
        { maxRank = 225, target = 225, msg = "Craft Greater Healing / Elixir of Greater Agility -> do Badlands Reagent Run II at Lvl 40 / 210." },
        { maxRank = 300, target = 300, msg = "Craft Superior Healing/Mana & Mongoose/Major Healing; transmute Arcanite cooldown on CD." },
    },
    [333] = { -- Enchanting
        { maxRank = 75,  target = 75,  msg = "Craft Runed Copper Rod + Minor Stamina/HP bracers/chest using DE'd quest greens." },
        { maxRank = 150, target = 150, msg = "Craft Lesser Magic/Mystic Wands (huge caster/priest DPS upgrade at 10-20!) & train Expert." },
        { maxRank = 225, target = 225, msg = "Train Artisan Enchanting from Annora in Uldaman (need 200+); keep Minor Speed on boots (+8% run!)." },
        { maxRank = 300, target = 300, msg = "Use Lesser/Greater Eternal Essences on Chest/Bracer/Weapon enchants toward 300." },
    },
    [186] = { -- Mining
        { maxRank = 75,  target = 75,  msg = "Smelt Copper to 65-75 before leaving starter zones -> train Journeyman so Tin veins aren't locked." },
        { maxRank = 150, target = 150, msg = "Mine Tin/Silver -> smelt Bronze & Iron (125+) -> train Expert before Desolace/Arathi." },
        { maxRank = 225, target = 225, msg = "Mine Mithril (175) & Truesilver (230) in Badlands/Tanaris/Hinterlands; train Artisan at 210+." },
        { maxRank = 300, target = 300, msg = "Mine Small Thorium (245) & Rich Thorium (275) in Un'Goro / Winterspring / EPL." },
    },
    [182] = { -- Herbalism
        { maxRank = 75,  target = 75,  msg = "Gather Peacebloom/Silverleaf/Earthroot to 75 -> train Journeyman before Mageroyal/Briarthorn (100+)." },
        { maxRank = 150, target = 150, msg = "Gather Wild Steelbloom/Grave Moss/Kingsblood (115-125) -> train Expert before Hillsbrad/STV." },
        { maxRank = 225, target = 225, msg = "Gather Fadeleaf/Khadgar's Whisker/Goldthorn (160-175) -> train Artisan at 210+." },
        { maxRank = 300, target = 300, msg = "Gather Sungrass/Gromsblood/Mountain Silversage/Black Lotus (230-300) in Felwood/Winterspring/Un'Goro." },
    },
    [129] = { -- First Aid
        { maxRank = 75,  target = 75,  msg = "Turn spare Linen Cloth into Heavy Linen Bandages -> train Journeyman (cuts solo downtime sharply)." },
        { maxRank = 150, target = 150, msg = "Craft Heavy Wool Bandages -> buy Expert First Aid book in Stromgarde (A) / Brackenwall (H) at 125+." },
        { maxRank = 225, target = 225, msg = "Craft Heavy Silk -> Mageweave Bandages (manuals at Expert vendor) -> do Triage quest at Lvl 35 / 225." },
        { maxRank = 300, target = 300, msg = "Train Heavy Runecloth Bandage from Trauma doctor at 290 — near-full heal between pulls." },
    },
    [185] = { -- Cooking
        { maxRank = 75,  target = 75,  msg = "Cook Spice Bread / Boar Meat / Bear Meat toward 75 for free Stamina/Spirit well-fed buffs." },
        { maxRank = 150, target = 150, msg = "Buy Expert Cookbook in Ashenvale (A) / Desolace (H) at 125+ to unlock 150->225." },
        { maxRank = 225, target = 225, msg = "Complete Clamlette Surprise in Gadgetzan at Lvl 35 / 225 for Artisan Cooking." },
        { maxRank = 300, target = 300, msg = "Cook Tender Wolf Steak / Spotted Yellowtail / Nightfin Soup toward 300." },
    },
    [356] = { -- Fishing
        { maxRank = 150, target = 150, msg = "Fish safe hubs to 125+, then buy Expert Fishing book from Old Man Heming in Booty Bay." },
        { maxRank = 225, target = 225, msg = "At Lvl 35 / 225 Fishing, complete Nat Pagle, Angler Extreme in Dustwallow Marsh." },
        { maxRank = 300, target = 300, msg = "Use Shiny Baubles / Aquadynamic Fish Attracter in Azshara / Tanaris / EPL to avoid get-aways." },
    },
}

local IsFactionCompatible = CR.IsFactionCompatible

local function PlanarDistYards(a, b)
    if not a or not b then return math.huge end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.ToWorldPos then
        local wa = net:ToWorldPos(a)
        local wb = net:ToWorldPos(b)
        if wa and wb and wa.instanceID == wb.instanceID and (math.abs(wa.x or 0) > 100 or math.abs(wa.y or 0) > 100) then
            local dx = (wa.x or 0) - (wb.x or 0)
            local dy = (wa.y or 0) - (wb.y or 0)
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x) or a.x
        local ay = a.mapY or (a.coordSpace == "map" and a.y) or a.y
        local bx = b.mapX or (b.coordSpace == "map" and b.x) or b.x
        local by = b.mapY or (b.coordSpace == "map" and b.y) or b.y
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
        end
    end
    return math.huge
end

local function GetItemCountInBags(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return 0 end
    local getCount = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
    if type(getCount) == "function" then
        local ok, cnt = pcall(getCount, itemID)
        if ok and type(cnt) == "number" then return cnt end
    end
    return 0
end

local function GetSkillRankAndCap(snapshot, skillID)
    local pInfo = ProfessionPlanner.PROFESSIONS[skillID]
    local skills = snapshot and snapshot.skills
    if type(skills) ~= "table" then return 0, 0 end
    local rank = skills[skillID]
    if rank == nil and pInfo and pInfo.name then
        rank = skills[pInfo.name]
    end
    local caps = snapshot and snapshot.skillCaps
    local cap = type(caps) == "table" and (caps[skillID] or (pInfo and pInfo.name and caps[pInfo.name])) or nil
    return tonumber(rank) or 0, tonumber(cap) or 0
end

local function InferCapFromRank(rank)
    if rank <= 75 then return 75 end
    if rank <= 150 then return 150 end
    if rank <= 225 then return 225 end
    return 300
end

local IsQuestDone = CR.IsQuestCompleted

function ProfessionPlanner:IsEnabled(config)
    if type(config) == "table" and config.includeProfessions ~= nil then
        return config.includeProfessions ~= false
    end
    if CR.Config and CR.Config.Get then
        return CR.Config:Get("includeProfessions") ~= false
    end
    return true
end

local STARTER_NO_SKILL_QUEST_IDS = {
    95998, 96101, 96604, 96605, 96606, 96607, 96608,
    96626, 96627, 96628, 96629, 96630, 96634, 96638,
    96646, 96652, 96655, 96656, 96658, 96659, 96661,
}
ProfessionPlanner.STARTER_NO_SKILL_QUEST_IDS = STARTER_NO_SKILL_QUEST_IDS

local STARTER_NAME_TO_SKILL_ID = {
    ["alchemy"] = 171,
    ["blacksmithing"] = 164,
    ["cooking"] = 185,
    ["enchanting"] = 333,
    ["engineering"] = 202,
    ["first aid"] = 129,
    ["fishing"] = 356,
    ["herbalism"] = 182,
    ["leatherworking"] = 165,
    ["mining"] = 186,
    ["skinning"] = 393,
    ["tailoring"] = 197,
}

function ProfessionPlanner:ClassifyQuest(rawOrRec, qID)
    if type(rawOrRec) ~= "table" then return nil end
    local id = qID or rawOrRec.questID
    local ml = rawOrRec.minLevel or rawOrRec.ml or 1
    local sk = rawOrRec.reqSkill or (type(rawOrRec.sk) == "table" and { skillID = rawOrRec.sk[1], rank = rawOrRec.sk[2] })
    if not sk and ml > 10 then
        return nil
    end

    local isDungeon = (rawOrRec.isDungeon == true) or (rawOrRec.d == true)
    local isRep = (rawOrRec.isRepeatable == true) or (rawOrRec.rp == true)
    local isEv = (rawOrRec.isSeasonalEvent == true) or (rawOrRec.ev == true)
    local name = rawOrRec.name or rawOrRec.n or ""

    if not isDungeon and not isRep and not isEv and type(name) == "string" and name ~= "" then
        if name == "The Adventurer" and ml <= 10 then
            return {
                tier = "starter",
                skillID = nil,
                hasExplicitReqSkill = false,
                minSkill = 0,
                idealMin = 1,
                idealMax = 25,
                tip = "Unlocks the Adventurer's Camp & Camping 101 profession starters.",
                tag = "Prof",
            }
        elseif name == "The Great Outdoors" then
            return {
                tier = "starter",
                skillID = nil,
                hasExplicitReqSkill = false,
                minSkill = 0,
                idealMin = 1,
                idealMax = 25,
                tip = "Unlocks Camping and all Camping 101 profession starter quests.",
                tag = "Prof",
            }
        elseif name:find("101", 1, true) and not name:find("<NYI>", 1, true) then
            local c101 = name:match("^Camping 101:%s*(.+)$")
            local p101 = c101 or name:match("^101:%s*(.+)$") or name:match("^(.+)%s+101$")
            if p101 then
                local inferredSID = STARTER_NAME_TO_SKILL_ID[p101:gsub("^%s+", ""):gsub("%s+$", ""):lower()]
                if c101 or inferredSID then
                    return {
                        tier = "starter",
                        skillID = (sk and sk.skillID) or inferredSID,
                        hasExplicitReqSkill = (sk and sk.skillID ~= nil) or false,
                        minSkill = (sk and sk.rank) or 0,
                        idealMin = 1,
                        idealMax = 25,
                        tip = "Starter 101 profession quest — train the profession and raise skill to 20 to complete.",
                        tag = "Prof",
                    }
                end
            end
        end
    end

    if not sk or not sk.skillID then return nil end

    if isDungeon or isRep or isEv or name:find("<NYI>", 1, true) then
        return { tier = "optional", skillID = sk.skillID, minSkill = sk.rank or 1, idealMin = 1, idealMax = 60, tag = "Prof (Optional)" }
    end

    local curated = id and PROF_QUEST_RULES[id]
    if curated then
        return {
            tier = curated.tier,
            skillID = curated.skillID or sk.skillID,
            minSkill = math.max(curated.minSkill or 1, sk.rank or 1),
            idealMin = curated.idealMin,
            idealMax = curated.idealMax,
            tip = curated.tip,
            tag = "Prof",
        }
    end

    local ql = rawOrRec.questLevel or rawOrRec.ql or ml
    return {
        tier = "recommended",
        skillID = sk.skillID,
        minSkill = sk.rank or 1,
        idealMin = ml,
        idealMax = math.max(ml, ql) + 8,
        tag = "Prof",
    }
end

function ProfessionPlanner:EvaluateTiming(rawOrRec, snapshot, isActive, qID)
    local meta = self:ClassifyQuest(rawOrRec, qID)
    if not meta then return nil, nil end
    if meta.tier == "optional" then return "optional", meta end

    if meta.tier == "starter" then
        if not isActive and meta.hasExplicitReqSkill and meta.skillID and (meta.minSkill or 0) > 0 then
            local rank = GetSkillRankAndCap(snapshot, meta.skillID)
            if rank < meta.minSkill then
                return "locked_skill", meta
            end
        end
        if isActive then
            return "active_starter", meta
        end
        local pLvl = (snapshot and snapshot.level) or 1
        if pLvl < (meta.idealMin or 1) then
            return "deferred", meta
        elseif pLvl <= (meta.idealMax or 25) then
            return "active_starter", meta
        end
        return "active_recommended", meta
    end

    local rank = GetSkillRankAndCap(snapshot, meta.skillID)
    if rank <= 0 or rank < (meta.minSkill or 1) then
        return "locked_skill", meta
    end
    if isActive then
        return (meta.tier == "major") and "active_major" or "active_recommended", meta
    end

    local pLvl = (snapshot and snapshot.level) or 1
    if pLvl < (meta.idealMin or 1) then
        return "deferred", meta
    elseif pLvl <= (meta.idealMax or 60) then
        return (meta.tier == "major") and "active_major" or "active_recommended", meta
    end
    return "expired", meta
end

local function GetQuestContinent(rawOrRec)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or type(net.GetInstanceForMap) ~= "function" then return nil end
    local st = rawOrRec and (rawOrRec.starters or rawOrRec.st)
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

function ProfessionPlanner:ShouldIncludeInGraph(rawOrRec, snapshot, config, qID)
    if not self:IsEnabled(config) then return false end
    if type(rawOrRec) ~= "table" then return false end
    local id = qID or rawOrRec.questID
    if type(id) ~= "number" or id <= 0 then return false end

    if IsQuestDone(id, snapshot) then return false end
    local isDungeon = (rawOrRec.isDungeon == true) or (rawOrRec.d == true)
    local isRep = (rawOrRec.isRepeatable == true) or (rawOrRec.rp == true)
    local isEv = (rawOrRec.isSeasonalEvent == true) or (rawOrRec.ev == true)
    if isDungeon or isRep or isEv then return false end

    local starters = rawOrRec.starters or rawOrRec.st
    if type(starters) ~= "table" or #starters == 0 then return false end

    local reqFaction = rawOrRec.reqFaction or rawOrRec.fc
    if reqFaction and snapshot and snapshot.faction and reqFaction ~= snapshot.faction then
        return false
    end

    local reqRace = rawOrRec.reqRaceMask or rawOrRec.rm
    local qdb = CR.Providers and CR.Providers.QuestieDB
    if reqRace and qdb and snapshot then
        local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
        if playerRace and not qdb.MasksOverlap(reqRace, playerRace) then
            return false
        end
    end

    local reqClass = rawOrRec.reqClassMask or rawOrRec.cm
    if reqClass and qdb and snapshot then
        local playerClass = qdb:GetClassMask(snapshot.classFile)
        if playerClass and not qdb.MasksOverlap(reqClass, playerClass) then
            return false
        end
    end

    local pLvl = (snapshot and snapshot.level) or 1
    local ml = rawOrRec.minLevel or rawOrRec.ml or 1
    if pLvl < ml then return false end
    local maxLvl = rawOrRec.maxLevel or rawOrRec.xl
    if maxLvl and pLvl > maxLvl then return false end

    local activeQuests = (snapshot and snapshot.activeQuests) or {}
    for _, exID in ipairs(rawOrRec.exclusiveWith or rawOrRec.ex or {}) do
        if activeQuests[exID] or IsQuestDone(exID, snapshot) then return false end
    end
    for _, blkID in ipairs(rawOrRec.blockedAfter or rawOrRec.ba or {}) do
        if activeQuests[blkID] or IsQuestDone(blkID, snapshot) then return false end
    end

    local isActive = (activeQuests[id] ~= nil)
    local status, meta = self:EvaluateTiming(rawOrRec, snapshot, isActive, id)
    if status ~= "active_starter" and status ~= "active_major" and status ~= "active_recommended" then
        return false
    end
    if not isActive and meta and meta.tier ~= "major" and not IsSameContinentOrUnknown(rawOrRec, snapshot) then
        return false
    end
    return true
end

function ProfessionPlanner:ListRecommendations(snapshot, graph)
    snapshot = snapshot or CR.lastSnapshot or {}
    local out = {}
    local seen = {}
    local activeQuests = snapshot.activeQuests or {}
    local flavor = snapshot.flavor or "forever"
    local pgp = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pgp and pgp.GetDataset and pgp:GetDataset(flavor)
    local questsSrc = (ds and ds.quests) or (graph and graph.quests) or {}
    local pLvl = snapshot.level or 1
    local pPos = snapshot.position
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local pInst = pPos and (pPos.instanceID or (pPos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pPos.uiMapID)))

    local function consider(qID, rawOrRec)
        if type(qID) ~= "number" or qID <= 0 or seen[qID] or type(rawOrRec) ~= "table" then return end
        seen[qID] = true
        if IsQuestDone(qID, snapshot) then return end
        local isDungeon = (rawOrRec.isDungeon == true) or (rawOrRec.d == true)
        local isRep = (rawOrRec.isRepeatable == true) or (rawOrRec.rp == true)
        local isEv = (rawOrRec.isSeasonalEvent == true) or (rawOrRec.ev == true)
        if isDungeon or isRep or isEv then return end
        local starters = rawOrRec.starters or rawOrRec.st
        if type(starters) ~= "table" or #starters == 0 then return end
        local reqFaction = rawOrRec.reqFaction or rawOrRec.fc
        if reqFaction and snapshot.faction and reqFaction ~= snapshot.faction then return end
        local ml = rawOrRec.minLevel or rawOrRec.ml or 1
        if pLvl < ml then return end
        local maxLvl = rawOrRec.maxLevel or rawOrRec.xl
        if maxLvl and pLvl > maxLvl then return end
        local activeQuest = activeQuests[qID]
        local isActive = (activeQuest ~= nil)
        local status, meta = self:EvaluateTiming(rawOrRec, snapshot, isActive, qID)
        if status ~= "active_starter" and status ~= "active_major" and status ~= "active_recommended" then
            return
        end
        local function pickClosestLoc(locs)
            if type(locs) ~= "table" or #locs == 0 then return nil, math.huge end
            local bestLoc, bestDist = nil, math.huge
            for _, rawLoc in ipairs(locs) do
                if type(rawLoc) == "table" then
                    local lm = rawLoc.uiMapID or rawLoc.m
                    local normLoc = rawLoc.uiMapID and rawLoc or (lm and { uiMapID = lm, x = rawLoc.x, y = rawLoc.y, coordSpace = "map" }) or rawLoc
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
        local finishers = rawOrRec.finishers or rawOrRec.fn
        local stepLoc, stepDist
        if not isActive then
            stepLoc, stepDist = pickClosestLoc(starters)
        elseif activeQuest.isComplete == true then
            stepLoc, stepDist = pickClosestLoc(finishers)
            if not stepLoc then stepLoc, stepDist = pickClosestLoc(starters) end
        else
            local objs = rawOrRec.objectives or rawOrRec.ob
            local candLocs = {}
            if type(objs) == "table" then
                local liveObjs = activeQuest.objectives
                for idx, ob in ipairs(objs) do
                    local st = liveObjs and liveObjs[idx]
                    if not (st and st.finished == true) then
                        for _, l in ipairs((ob and (ob.locations or ob.l)) or {}) do
                            candLocs[#candLocs + 1] = l
                        end
                    end
                end
            end
            if #candLocs > 0 then
                stepLoc, stepDist = pickClosestLoc(candLocs)
            else
                stepLoc, stepDist = pickClosestLoc(finishers)
                if not stepLoc then stepLoc, stepDist = pickClosestLoc(starters) end
            end
        end
        local mapID = stepLoc and (stepLoc.uiMapID or stepLoc.m)
        local qInst = (mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(mapID)) or GetQuestContinent(rawOrRec)
        local sameCont = (pInst == nil or qInst == nil or pInst == qInst)
        local mapName = (mapID and net and net.GetZoneName and net:GetZoneName(mapID)) or (stepLoc and stepLoc.zoneName)
        local distYards = (sameCont and type(stepDist) == "number") and stepDist or math.huge
        local rank = isActive and 1 or ((meta and meta.tier == "major") and 2 or ((meta and meta.tier == "starter") and 3 or 4))
        out[#out + 1] = {
            questID = qID,
            name = rawOrRec.name or rawOrRec.n or ("Quest " .. tostring(qID)),
            skillID = meta and meta.skillID or nil,
            profName = (meta and meta.skillID and self.PROFESSIONS[meta.skillID] and self.PROFESSIONS[meta.skillID].name) or "Profession",
            tier = meta and meta.tier or "recommended",
            status = status,
            tip = meta and meta.tip or nil,
            isActive = isActive,
            sameContinent = sameCont,
            mapID = mapID,
            mapName = mapName,
            distanceYards = (distYards < math.huge) and distYards or nil,
            rank = rank,
        }
    end

    local bySkill = pgp and pgp.GetSkillIndex and pgp:GetSkillIndex(flavor)
    if bySkill then
        if type(snapshot.skills) == "table" then
            for sid, pInfo in pairs(self.PROFESSIONS or {}) do
                local r = snapshot.skills[sid] or snapshot.skills[pInfo.name]
                if type(r) == "number" and r > 0 then
                    for _, qID in ipairs(bySkill[sid] or {}) do
                        consider(qID, questsSrc[qID])
                    end
                end
            end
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
    if pLvl <= 25 and type(self.STARTER_NO_SKILL_QUEST_IDS) == "table" then
        for _, qID in ipairs(self.STARTER_NO_SKILL_QUEST_IDS) do
            consider(qID, questsSrc[qID])
        end
    end
    for qID in pairs(activeQuests) do
        if questsSrc[qID] then
            consider(qID, questsSrc[qID])
        end
    end

    table.sort(out, function(a, b)
        if a.sameContinent ~= b.sameContinent then return a.sameContinent end
        if a.rank ~= b.rank then return a.rank < b.rank end
        local da = a.distanceYards or math.huge
        local db = b.distanceYards or math.huge
        if math.abs(da - db) > 1 then return da < db end
        return a.questID < b.questID
    end)
    return out
end

function ProfessionPlanner:GetQuestTip(rawOrRec, qID)
    local meta = self:ClassifyQuest(rawOrRec, qID)
    return meta and meta.tip or nil
end

function ProfessionPlanner:EvaluateTrainerStep(snapshot, skippedNodes)
    if not self:IsEnabled() or not snapshot or not snapshot.position or type(snapshot.skills) ~= "table" then
        return nil
    end
    local pos = snapshot.position
    local pLvl = snapshot.level or 1
    local faction = snapshot.faction or "Alliance"
    local net = CR.Navigation and CR.Navigation.TravelNetwork

    local bestNode, bestDist = nil, math.huge
    for _, tr in ipairs(self.TRAINERS) do
        local pInfo = self.PROFESSIONS[tr.skillID]
        if pInfo and IsFactionCompatible(tr.faction, faction) then
            local rank, rawCap = GetSkillRankAndCap(snapshot, tr.skillID)
            if rank > 0 then
                local cap = (rawCap > 0) and rawCap or InferCapFromRank(rank)
                local tierMinRank = (tr.maxCap == 75 and 60) or (tr.maxCap == 150 and 135) or 210
                local tierMinLevel = (tr.maxCap == 75 and 10) or (tr.maxCap == 150 and 20) or 35
                local maxDist = (tr.maxCap == 225) and 650 or 320
                local secondaryLocked = pInfo.secondary and tr.maxCap >= 150
                if (not secondaryLocked) and cap <= tr.maxCap and rank >= tierMinRank and pLvl >= tierMinLevel then
                    local nid = "prof_trainer:" .. tostring(tr.skillID) .. ":" .. tostring(tr.npcID)
                    if not (skippedNodes and skippedNodes[nid]) then
                        local tPos = { uiMapID = tr.mapID, x = tr.x, y = tr.y, mapX = tr.x, mapY = tr.y, coordSpace = "map" }
                        local d = PlanarDistYards(pos, tPos)
                        if d <= maxDist and d < bestDist then
                            bestDist = d
                            local instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(tr.mapID)) or pos.instanceID or 1
                            local nextCap = (tr.maxCap == 75 and 150) or (tr.maxCap == 150 and 225) or 300
                            bestNode = {
                                id = nid,
                                kind = "prof_trainer",
                                skillID = tr.skillID,
                                profName = pInfo.name,
                                rank = rank,
                                cap = cap,
                                nextCap = nextCap,
                                trainerName = tr.name,
                                npcID = tr.npcID,
                                distanceYards = d,
                                estimatedWorkSeconds = 10,
                                locations = {
                                    {
                                        uiMapID = tr.mapID,
                                        instanceID = instID,
                                        x = tr.x,
                                        y = tr.y,
                                        mapX = tr.x,
                                        mapY = tr.y,
                                        coordSpace = "map",
                                        npcID = tr.npcID,
                                    },
                                },
                            }
                        end
                    end
                end
            end
        end
    end
    return bestNode
end

function ProfessionPlanner:EvaluateRecipeStep(snapshot, skippedNodes)
    if not self:IsEnabled() or not snapshot or not snapshot.position or type(snapshot.skills) ~= "table" then
        return nil
    end
    local pos = snapshot.position
    local faction = snapshot.faction or "Alliance"
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local bought = (CR.Config and CR.Config.charDb and CR.Config.charDb.boughtRecipes) or {}

    local bestNode, bestDist = nil, math.huge
    for _, rec in ipairs(self.VENDOR_RECIPES) do
        local pInfo = self.PROFESSIONS[rec.skillID]
        if pInfo and IsFactionCompatible(rec.faction, faction) and not bought[rec.itemID] then
            local rank, rawCap = GetSkillRankAndCap(snapshot, rec.skillID)
            local cap = (rawCap > 0) and rawCap or InferCapFromRank(rank)
            local capOk = (not rec.exactCap) or (cap <= rec.exactCap)
            local reqMin = math.max(1, (rec.minSkill or 1) - 25)
            if rank > 0 and rank >= reqMin and rank <= (rec.maxSkill or 300) and capOk then
                local nid = "prof_recipe:" .. tostring(rec.itemID)
                if not (skippedNodes and skippedNodes[nid]) and GetItemCountInBags(rec.itemID) == 0 then
                    local vPos = { uiMapID = rec.mapID, x = rec.x, y = rec.y, mapX = rec.x, mapY = rec.y, coordSpace = "map" }
                    local d = PlanarDistYards(pos, vPos)
                    if d <= 280 and d < bestDist then
                        bestDist = d
                        local instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID)) or pos.instanceID or 1
                        bestNode = {
                            id = nid,
                            kind = "prof_recipe",
                            skillID = rec.skillID,
                            profName = pInfo.name,
                            itemID = rec.itemID,
                            recipeName = rec.name,
                            vendorName = rec.vendorName,
                            npcID = rec.npcID,
                            note = rec.note,
                            distanceYards = d,
                            estimatedWorkSeconds = 10,
                            locations = {
                                {
                                    uiMapID = rec.mapID,
                                    instanceID = instID,
                                    x = rec.x,
                                    y = rec.y,
                                    mapX = rec.x,
                                    mapY = rec.y,
                                    coordSpace = "map",
                                    npcID = rec.npcID,
                                },
                            },
                        }
                    end
                end
            end
        end
    end
    return bestNode
end

function ProfessionPlanner:InjectOpportunisticStep(plan, snapshot, skippedNodes)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    local cleaned = {}
    for _, existing in ipairs(plan.orderedNodes) do
        if existing and existing.kind ~= "prof_trainer" and existing.kind ~= "prof_recipe" then
            cleaned[#cleaned + 1] = existing
        end
    end
    plan.orderedNodes = cleaned

    if not self:IsEnabled() or not snapshot or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
    then
        return plan
    end
    if plan.mode == "auto" and plan.preset == "turnins" then
        return plan
    end
    local head = cleaned[1]
    if head and (head.kind == "vendor" or head.kind == "bind_hearth" or head.kind == "dead_release"
        or head.kind == "corpse_run" or head.kind == "spirit_healer")
    then
        return plan
    end

    local step = self:EvaluateTrainerStep(snapshot, skippedNodes) or self:EvaluateRecipeStep(snapshot, skippedNodes)
    if step then
        table.insert(cleaned, 1, step)
    end
    return plan
end

function ProfessionPlanner:GetCoachingTips(snapshot)
    local out = {}
    if type(snapshot) ~= "table" or type(snapshot.skills) ~= "table" then
        return out
    end
    local orderedIDs = { 165, 393, 164, 197, 202, 171, 333, 186, 182, 129, 185, 356 }
    for _, sid in ipairs(orderedIDs) do
        local pInfo = self.PROFESSIONS[sid]
        local rank, rawCap = GetSkillRankAndCap(snapshot, sid)
        if pInfo and rank > 0 then
            local cap = (rawCap > 0) and rawCap or InferCapFromRank(rank)
            local milestones = self.COACHING_MILESTONES[sid] or {}
            local chosen = milestones[#milestones]
            for _, m in ipairs(milestones) do
                if rank <= m.maxRank then
                    chosen = m
                    break
                end
            end
            if chosen then
                out[#out + 1] = {
                    skillID = sid,
                    name = pInfo.name,
                    rank = rank,
                    cap = cap,
                    targetRank = chosen.target,
                    advice = chosen.msg,
                }
            end
        end
    end
    return out
end

function ProfessionPlanner:GetPlanSummaryLines(snapshot)
    local tips = self:GetCoachingTips(snapshot)
    if #tips == 0 then
        return { "ProfessionPlanner: No trained professions detected yet." }
    end
    local lines = {}
    for _, t in ipairs(tips) do
        lines[#lines + 1] = string.format("%s (%d/%d -> target %d): %s",
            t.name, t.rank, t.cap, t.targetRank, t.advice)
    end
    local tr = self:EvaluateTrainerStep(snapshot)
    if tr then
        lines[#lines + 1] = string.format("Nearby Trainer: %s for %s (%d/%d -> %d)",
            tr.trainerName, tr.profName, tr.rank, tr.cap, tr.nextCap)
    end
    local rx = self:EvaluateRecipeStep(snapshot)
    if rx then
        lines[#lines + 1] = string.format("Nearby Recipe: %s from %s (%s)",
            rx.recipeName, rx.vendorName, rx.note or rx.profName)
    end
    return lines
end
