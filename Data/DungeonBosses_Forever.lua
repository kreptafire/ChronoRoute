-- Auto-generated from Leatrix_Maps dungeon pins + BigWigs_Forever encounter IDs.
-- Rare spawns (style == 2) are excluded. Keyed by WoW instanceID from GetInstanceInfo().
local _, CR = ...
CR = CR or _G.ChronoRoute

local function NormalizeName(s)
    if type(s) ~= "string" or s == "" then return "" end
    local norm = s:lower()
    norm = norm:gsub("%s*<[^>]+>%s*$", "")
    norm = norm:gsub("'", ""):gsub("[%p]", " ")
    norm = norm:gsub("^%s*the%s+", "")
    norm = norm:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return norm
end

local D = {}

D[389] = { name = "Ragefire Chasm", catalogID = 2437, bosses = {
    { key = "389:oggleflint", name = "Oggleflint", npcIDs = { 11517 } },
    { key = "389:taragaman_the_hungerer", name = "Taragaman the Hungerer", npcIDs = { 11520 } },
    { key = "389:jergosh_the_invoker", name = "Jergosh the Invoker", npcIDs = { 11518 } },
    { key = "389:bazzalan", name = "Bazzalan", npcIDs = { 11519 } },
} }
D[36] = { name = "The Deadmines", catalogID = 1581, bosses = {
    { key = "36:rhahkzor", name = "Rhahk'Zor", npcIDs = { 644 } },
    { key = "36:sneed", name = "Sneed", npcIDs = { 643 }, aliases = { "sneed", "sneeds shredder" } },
    { key = "36:mr_smite", name = "Mr. Smite", npcIDs = { 646 } },
    { key = "36:captain_greenskin", name = "Captain Greenskin", npcIDs = { 647 } },
    { key = "36:edwin_vancleef", name = "Edwin VanCleef", npcIDs = { 639 } },
    { key = "36:cookie", name = "Cookie", npcIDs = { 645 } },
    { key = "36:gilnid", name = "Gilnid", npcIDs = { 1763 } },
} }
D[43] = { name = "Wailing Caverns", catalogID = 718, bosses = {
    { key = "43:lady_anacondra", name = "Lady Anacondra", npcIDs = { 3671 } },
    { key = "43:lord_cobrahn", name = "Lord Cobrahn", npcIDs = { 3669 } },
    { key = "43:kresh", name = "Kresh", npcIDs = { 3653 } },
    { key = "43:lord_pythas", name = "Lord Pythas", npcIDs = { 3670 } },
    { key = "43:skum", name = "Skum", npcIDs = { 3674 } },
    { key = "43:lord_serpentis", name = "Lord Serpentis", npcIDs = { 3673 } },
    { key = "43:verdan_the_everliving", name = "Verdan the Everliving", npcIDs = { 5775 } },
    { key = "43:mutanus_the_devourer", name = "Mutanus the Devourer", npcIDs = { 3654 } },
} }
D[33] = { name = "Shadowfang Keep", catalogID = 209, bosses = {
    { key = "33:rethilgore", name = "Rethilgore", npcIDs = { 3914 } },
    { key = "33:commander_springvale", name = "Commander Springvale", npcIDs = { 4278 } },
    { key = "33:razorclaw_the_butcher", name = "Razorclaw the Butcher", npcIDs = { 3886 } },
    { key = "33:baron_silverlaine", name = "Baron Silverlaine", npcIDs = { 3887 } },
    { key = "33:fel_steed", name = "Fel Steed", npcIDs = { 3864, 3865 } },
    { key = "33:odo_the_blindwatcher", name = "Odo the Blindwatcher", npcIDs = { 4279 } },
    { key = "33:wolf_master_nandos", name = "Wolf Master Nandos", npcIDs = { 3927 } },
    { key = "33:archmage_arugal", name = "Archmage Arugal", npcIDs = { 4275 } },
    { key = "33:fenrus_the_devourer", name = "Fenrus the Devourer", npcIDs = { 4274 } },
    { key = "33:arugals_voidwalker", name = "Arugal's Voidwalker", npcIDs = { 4627 } },
} }
D[34] = { name = "The Stockade", catalogID = 717, bosses = {
    { key = "34:targorr_the_dread", name = "Targorr the Dread", npcIDs = { 1696 } },
    { key = "34:kam_deepfury", name = "Kam Deepfury", npcIDs = { 1666 } },
    { key = "34:hamhock", name = "Hamhock", npcIDs = { 1717 } },
    { key = "34:bazil_thredd", name = "Bazil Thredd", npcIDs = { 1716 } },
    { key = "34:dextren_ward", name = "Dextren Ward", npcIDs = { 1663 } },
} }
D[48] = { name = "Blackfathom Deeps", catalogID = 719, bosses = {
    { key = "48:ghamoo_ra", name = "Ghamoo-ra", npcIDs = { 4887 } },
    { key = "48:lady_sarevess", name = "Lady Sarevess", npcIDs = { 4831 } },
    { key = "48:gelihast", name = "Gelihast", npcIDs = { 6243 } },
    { key = "48:twilight_lord_kelris", name = "Twilight Lord Kelris", npcIDs = { 4832 } },
    { key = "48:akumai", name = "Aku'mai", npcIDs = { 4829 } },
    { key = "48:lorgus_jett", name = "Lorgus Jett", npcIDs = { 12902 } },
    { key = "48:baron_aquanis", name = "Baron Aquanis", npcIDs = { 12876 } },
    { key = "48:old_serrakis", name = "Old Serra'kis", npcIDs = { 4830 } },
} }
D[90] = { name = "Gnomeregan", catalogID = 721, bosses = {
    { key = "90:grubbis", name = "Grubbis", npcIDs = { 7361 } },
    { key = "90:viscous_fallout", name = "Viscous Fallout", npcIDs = { 7079 } },
    { key = "90:electrocutioner_6000", name = "Electrocutioner 6000", npcIDs = { 6235 } },
    { key = "90:crowd_pummeler_9_60", name = "Crowd Pummeler 9-60", npcIDs = { 6229 } },
    { key = "90:mekgineer_thermaplugg", name = "Mekgineer Thermaplugg", npcIDs = { 7800 } },
} }
D[47] = { name = "Razorfen Kraul", catalogID = 491, bosses = {
    { key = "47:roogug", name = "Roogug", npcIDs = { 6168 } },
    { key = "47:aggem_thorncurse", name = "Aggem Thorncurse", npcIDs = { 4424 } },
    { key = "47:death_speaker_jargba", name = "Death Speaker Jargba", npcIDs = { 4428 } },
    { key = "47:overlord_ramtusk", name = "Overlord Ramtusk", npcIDs = { 4420 } },
    { key = "47:agathelos_the_raging", name = "Agathelos the Raging", npcIDs = { 4422 } },
    { key = "47:charlga_razorflank", name = "Charlga Razorflank", npcIDs = { 4421 } },
} }
D[189] = { name = "Scarlet Monastery", catalogID = 796, bosses = {
    { key = "189:interrogator_vishas", name = "Interrogator Vishas", npcIDs = { 3983 }, mapIDs = { 302 } },
    { key = "189:bloodmage_thalnos", name = "Bloodmage Thalnos", npcIDs = { 4543 }, mapIDs = { 302 } },
    { key = "189:houndmaster_loksey", name = "Houndmaster Loksey", npcIDs = { 3974 }, mapIDs = { 303 } },
    { key = "189:arcanist_doan", name = "Arcanist Doan", npcIDs = { 6487 }, mapIDs = { 303 } },
    { key = "189:herod", name = "Herod", npcIDs = { 3975 }, mapIDs = { 304 } },
    { key = "189:scarlet_commander_mograine", name = "Scarlet Commander Mograine", npcIDs = { 3976 }, mapIDs = { 305 } },
    { key = "189:high_inquisitor_whitemane", name = "High Inquisitor Whitemane", npcIDs = { 3977 }, mapIDs = { 305 } },
    { key = "189:high_inquisitor_fairbanks", name = "High Inquisitor Fairbanks", npcIDs = { 4542 }, mapIDs = { 305 } },
} }
D[129] = { name = "Razorfen Downs", catalogID = 722, bosses = {
    { key = "129:plaguemaw_the_rotting", name = "Plaguemaw the Rotting", npcIDs = { 7356 } },
    { key = "129:mordresh_fire_eye", name = "Mordresh Fire Eye", npcIDs = { 7357 } },
    { key = "129:glutton", name = "Glutton", npcIDs = { 8567 } },
    { key = "129:ragglesnout", name = "Ragglesnout", npcIDs = { 7354 } },
    { key = "129:amnennar_the_coldbringer", name = "Amnennar the Coldbringer", npcIDs = { 7358 } },
    { key = "129:tutenkash", name = "Tuten'kash", npcIDs = { 7355 } },
} }
D[70] = { name = "Uldaman", catalogID = 1337, bosses = {
    { key = "70:revelosh", name = "Revelosh", npcIDs = { 6910 } },
    { key = "70:the_lost_dwarves", name = "The Lost Dwarves", npcIDs = { 6906, 6907, 6908 }, requireAll = true, aliases = { "baelog", "eric the swift", "olaf", "the lost dwarves" } },
    { key = "70:ancient_stone_keeper", name = "Ancient Stone Keeper", npcIDs = { 7206 } },
    { key = "70:galgann_firehammer", name = "Galgann Firehammer", npcIDs = { 7291 } },
    { key = "70:grimlok", name = "Grimlok", npcIDs = { 4854 } },
    { key = "70:ironaya", name = "Ironaya", npcIDs = { 7228 } },
    { key = "70:archaedas", name = "Archaedas", npcIDs = { 2748 } },
} }
D[209] = { name = "Zul'Farrak", catalogID = 1176, bosses = {
    { key = "209:antusul", name = "Antu'sul", npcIDs = { 8127 } },
    { key = "209:theka_the_martyr", name = "Theka the Martyr", npcIDs = { 7272 } },
    { key = "209:witch_doctor_zumrah", name = "Witch Doctor Zum'rah", npcIDs = { 7271 } },
    { key = "209:sergeant_bly", name = "Sergeant Bly", npcIDs = { 7604 } },
    { key = "209:hydromancer_velratha", name = "Hydromancer Velratha", npcIDs = { 7795 } },
    { key = "209:ruuzlu", name = "Ruuzlu", npcIDs = { 7797 } },
    { key = "209:chief_ukorz_sandscalp", name = "Chief Ukorz Sandscalp", npcIDs = { 7267 } },
    { key = "209:nekrum_gutchewer", name = "Nekrum Gutchewer", npcIDs = { 7796 } },
    { key = "209:shadowpriest_sezzziz", name = "Shadowpriest Sezz'ziz", npcIDs = { 7275 } },
    { key = "209:gahzrilla", name = "Gahz'rilla", npcIDs = { 7273 } },
} }
D[349] = { name = "Maraudon", catalogID = 2100, bosses = {
    { key = "349:noxxion", name = "Noxxion", npcIDs = { 13282 } },
    { key = "349:razorlash", name = "Razorlash", npcIDs = { 12258 } },
    { key = "349:lord_vyletongue", name = "Lord Vyletongue", npcIDs = { 12236 } },
    { key = "349:celebras_the_cursed", name = "Celebras the Cursed", npcIDs = { 12225 } },
    { key = "349:landslide", name = "Landslide", npcIDs = { 12203 } },
    { key = "349:tinkerer_gizlock", name = "Tinkerer Gizlock", npcIDs = { 13601 } },
    { key = "349:rotgrip", name = "Rotgrip", npcIDs = { 13596 } },
    { key = "349:princess_theradras", name = "Princess Theradras", npcIDs = { 12201 } },
} }
D[109] = { name = "Temple of Atal'Hakkar", catalogID = 1477, bosses = {
    { key = "109:dreamscythe", name = "Dreamscythe", npcIDs = { 5721 } },
    { key = "109:weaver", name = "Weaver", npcIDs = { 5720 } },
    { key = "109:gasher", name = "Gasher", npcIDs = { 5713 } },
    { key = "109:loro", name = "Loro", npcIDs = { 5714 } },
    { key = "109:hukku", name = "Hukku", npcIDs = { 5715 } },
    { key = "109:zolo", name = "Zolo", npcIDs = { 5712 } },
    { key = "109:mijan", name = "Mijan", npcIDs = { 5717 } },
    { key = "109:zullor", name = "Zul'Lor", npcIDs = { 5716 } },
    { key = "109:jammalan_the_prophet", name = "Jammal'an the Prophet", npcIDs = { 5710 } },
    { key = "109:ogom_the_wretched", name = "Ogom the Wretched", npcIDs = { 5711 } },
    { key = "109:morphaz", name = "Morphaz", npcIDs = { 5719 } },
    { key = "109:hazzas", name = "Hazzas", npcIDs = { 5722 } },
    { key = "109:shade_of_eranikus", name = "Shade of Eranikus", npcIDs = { 5709 } },
    { key = "109:atalalarion", name = "Atal'alarion", npcIDs = { 8580 } },
    { key = "109:avatar_of_hakkar", name = "Avatar of Hakkar", npcIDs = { 8443 } },
} }
D[230] = { name = "Blackrock Depths", catalogID = 1584, bosses = {
    { key = "230:lord_roccor", name = "Lord Roccor", npcIDs = { 9025 } },
    { key = "230:high_interrogator_gerstahn", name = "High Interrogator Gerstahn", npcIDs = { 9018 } },
    { key = "230:houndmaster_grebmar", name = "Houndmaster Grebmar", npcIDs = { 9319 } },
    { key = "230:baelgar", name = "Bael'Gar", npcIDs = { 9016 } },
    { key = "230:lord_incendius", name = "Lord Incendius", npcIDs = { 9017 } },
    { key = "230:fineous_darkvire", name = "Fineous Darkvire", npcIDs = { 9056 } },
    { key = "230:warder_stilgiss", name = "Warder Stilgiss", npcIDs = { 9041, 9042 } },
    { key = "230:golem_lord_argelmach", name = "Golem Lord Argelmach", npcIDs = { 8983 } },
    { key = "230:phalanx", name = "Phalanx", npcIDs = { 9502 } },
    { key = "230:ribbly_screwspigot", name = "Ribbly Screwspigot", npcIDs = { 9543 } },
    { key = "230:plugger_spazzring", name = "Plugger Spazzring", npcIDs = { 9499 } },
    { key = "230:ambassador_flamelash", name = "Ambassador Flamelash", npcIDs = { 9156 } },
    { key = "230:magmus", name = "Magmus", npcIDs = { 9938 } },
    { key = "230:the_seven", name = "The Seven", npcIDs = { 9039 }, aliases = { "doomrel", "the seven", "chest of the seven" } },
    { key = "230:emperor_dagran_thaurissan", name = "Emperor Dagran Thaurissan", npcIDs = { 9019 } },
    { key = "230:princess_moira_bronzebeard", name = "Princess Moira Bronzebeard", npcIDs = { 8929 } },
    { key = "230:hurley_blackbreath", name = "Hurley Blackbreath", npcIDs = { 9537 } },
    { key = "230:ring_of_law", name = "Ring of Law", npcIDs = { 9031, 9029, 9027, 9028, 9032, 9030 } },
    { key = "230:pyromancer_loregrain", name = "Pyromancer Loregrain", npcIDs = { 9024 } },
    { key = "230:general_angerforge", name = "General Angerforge", npcIDs = { 9033 } },
} }
D[229] = { name = "Blackrock Spire", catalogID = 1583, bosses = {
    { key = "229:war_master_voone", name = "War Master Voone", npcIDs = { 9237 } },
    { key = "229:shadow_hunter_voshgajin", name = "Shadow Hunter Vosh'gajin", npcIDs = { 9236 } },
    { key = "229:mother_smolderweb", name = "Mother Smolderweb", npcIDs = { 10596 } },
    { key = "229:highlord_omokk", name = "Highlord Omokk", npcIDs = { 9196 } },
    { key = "229:urok_doomhowl", name = "Urok Doomhowl", npcIDs = { 10584 } },
    { key = "229:halycon", name = "Halycon", npcIDs = { 10220 } },
    { key = "229:gizrul_the_slavener", name = "Gizrul the Slavener", npcIDs = { 10268 } },
    { key = "229:quartermaster_zigris", name = "Quartermaster Zigris", npcIDs = { 9736 } },
    { key = "229:overlord_wyrmthalak", name = "Overlord Wyrmthalak", npcIDs = { 9568 } },
} }
D[409] = { name = "Molten Core", catalogID = 2717, bosses = {
    { key = "409:lucifron", name = "Lucifron", npcIDs = { 12118 } },
    { key = "409:magmadar", name = "Magmadar", npcIDs = { 11982 } },
    { key = "409:gehennas", name = "Gehennas", npcIDs = { 12259 } },
    { key = "409:garr", name = "Garr", npcIDs = { 12057 } },
    { key = "409:shazzrah", name = "Shazzrah", npcIDs = { 12264 } },
    { key = "409:baron_geddon", name = "Baron Geddon", npcIDs = { 12056 } },
    { key = "409:sulfuron_harbinger", name = "Sulfuron Harbinger", npcIDs = { 12098 } },
    { key = "409:golemagg_the_incinerator", name = "Golemagg the Incinerator", npcIDs = { 11988 } },
    { key = "409:majordomo_executus", name = "Majordomo Executus", npcIDs = { 12018 } },
    { key = "409:ragnaros", name = "Ragnaros", npcIDs = { 11502 } },
} }
D[469] = { name = "Blackwing Lair", catalogID = 2677, bosses = {
    { key = "469:razorgore_the_untamed", name = "Razorgore the Untamed", npcIDs = { 12435 } },
    { key = "469:vaelastrasz_the_corrupt", name = "Vaelastrasz the Corrupt", npcIDs = { 13020 } },
    { key = "469:broodlord_lashlayer", name = "Broodlord Lashlayer", npcIDs = { 12017 } },
    { key = "469:firemaw", name = "Firemaw", npcIDs = { 11983 } },
    { key = "469:ebonroc", name = "Ebonroc", npcIDs = { 14601 } },
    { key = "469:flamegor", name = "Flamegor", npcIDs = { 11981 } },
    { key = "469:chromaggus", name = "Chromaggus", npcIDs = { 14020 } },
    { key = "469:nefarian", name = "Nefarian", npcIDs = { 11583 } },
} }
D[429] = { name = "Dire Maul", catalogID = 2557, bosses = {
    { key = "429:guard_moldar", name = "Guard Mol'dar", npcIDs = { 14326 }, mapIDs = { 235 } },
    { key = "429:stomper_kreeg", name = "Stomper Kreeg", npcIDs = { 14322 }, mapIDs = { 235 } },
    { key = "429:guard_fengus", name = "Guard Fengus", npcIDs = { 14321 }, mapIDs = { 235 } },
    { key = "429:guard_slipkik", name = "Guard Slip'kik", npcIDs = { 14323 }, mapIDs = { 235 } },
    { key = "429:captain_kromcrush", name = "Captain Kromcrush", npcIDs = { 14325 }, mapIDs = { 235 } },
    { key = "429:chorush_the_observer", name = "Cho'Rush the Observer", npcIDs = { 14324 }, mapIDs = { 235 } },
    { key = "429:king_gordok", name = "King Gordok", npcIDs = { 11501 }, mapIDs = { 235 } },
    { key = "429:tendris_warpwood", name = "Tendris Warpwood", npcIDs = { 11489 }, mapIDs = { 236, 237, 238 } },
    { key = "429:illyanna_ravenoak", name = "Illyanna Ravenoak", npcIDs = { 11488 }, mapIDs = { 236, 237, 238 } },
    { key = "429:magister_kalendris", name = "Magister Kalendris", npcIDs = { 11487 }, mapIDs = { 236, 237, 238 } },
    { key = "429:tsuzee", name = "Tsu'zee", npcIDs = { 11467 }, mapIDs = { 236, 237, 238 } },
    { key = "429:immolthar", name = "Immol'thar", npcIDs = { 11496 }, mapIDs = { 236, 237, 238 } },
    { key = "429:prince_tortheldrin", name = "Prince Tortheldrin", npcIDs = { 11486 }, mapIDs = { 236, 237, 238 } },
    { key = "429:pusillin", name = "Pusillin", npcIDs = { 14354 }, mapIDs = { 239, 240 } },
    { key = "429:lethtendris", name = "Lethtendris", npcIDs = { 14327 }, mapIDs = { 239, 240 } },
    { key = "429:alzzin_the_wildshaper", name = "Alzzin the Wildshaper", npcIDs = { 11492 }, mapIDs = { 239, 240 } },
    { key = "429:hydrospawn", name = "Hydrospawn", npcIDs = { 13280 }, mapIDs = { 239, 240 } },
    { key = "429:zevrim_thornhoof", name = "Zevrim Thornhoof", npcIDs = { 11490 }, mapIDs = { 239, 240 } },
} }
D[289] = { name = "Scholomance", catalogID = 2057, bosses = {
    { key = "289:kirtonos_the_herald", name = "Kirtonos the Herald", npcIDs = { 10506 } },
    { key = "289:jandice_barov", name = "Jandice Barov", npcIDs = { 10503 } },
    { key = "289:rattlegore", name = "Rattlegore", npcIDs = { 11622 } },
    { key = "289:marduk_blackpool", name = "Marduk Blackpool", npcIDs = { 10433 } },
    { key = "289:vectus", name = "Vectus", npcIDs = { 10432 } },
    { key = "289:lorekeeper_polkelt", name = "Lorekeeper Polkelt", npcIDs = { 10901 } },
    { key = "289:instructor_malicia", name = "Instructor Malicia", npcIDs = { 10505 } },
    { key = "289:doctor_theolen_krastinov", name = "Doctor Theolen Krastinov", npcIDs = { 11261 } },
    { key = "289:darkmaster_gandling", name = "Darkmaster Gandling", npcIDs = { 1853 } },
    { key = "289:ras_frostwhisper", name = "Ras Frostwhisper", npcIDs = { 10508 } },
    { key = "289:the_ravenian", name = "The Ravenian", npcIDs = { 10507 } },
    { key = "289:lord_alexei_barov", name = "Lord Alexei Barov", npcIDs = { 10504 } },
    { key = "289:lady_illucia_barov", name = "Lady Illucia Barov", npcIDs = { 10502 } },
} }
D[329] = { name = "Stratholme", catalogID = 2017, bosses = {
    { key = "329:the_unforgiven", name = "The Unforgiven", npcIDs = { 10516 } },
    { key = "329:malor_the_zealous", name = "Malor the Zealous", npcIDs = { 11032 } },
    { key = "329:cannon_master_willey", name = "Cannon Master Willey", npcIDs = { 10997 } },
    { key = "329:archivist_galford", name = "Archivist Galford", npcIDs = { 10811 } },
    { key = "329:balnazzar", name = "Balnazzar", npcIDs = { 10813 } },
    { key = "329:postmaster_malown", name = "Postmaster Malown", npcIDs = { 11143 } },
    { key = "329:baroness_anastari", name = "Baroness Anastari", npcIDs = { 10436 } },
    { key = "329:nerubenkan", name = "Nerub'enkan", npcIDs = { 10437 } },
    { key = "329:maleki_the_pallid", name = "Maleki the Pallid", npcIDs = { 10438 } },
    { key = "329:magistrate_barthilas", name = "Magistrate Barthilas", npcIDs = { 10435 } },
    { key = "329:baron_rivendare", name = "Baron Rivendare", npcIDs = { 10440 } },
    { key = "329:ramstein_the_gorger", name = "Ramstein the Gorger", npcIDs = { 10439 } },
} }
D[309] = { name = "Zul'Gurub", catalogID = 1977, bosses = {
    { key = "309:high_priestess_jeklik", name = "High Priestess Jeklik", npcIDs = { 14517 } },
    { key = "309:high_priest_venoxis", name = "High Priest Venoxis", npcIDs = { 14507 } },
    { key = "309:high_priestess_marli", name = "High Priestess Mar'li", npcIDs = { 14510 } },
    { key = "309:bloodlord_mandokir", name = "Bloodlord Mandokir", npcIDs = { 11382 } },
    { key = "309:edge_of_madness", name = "Edge of Madness", npcIDs = { 15082, 15083, 15084, 15085 } },
    { key = "309:gahzranka", name = "Gahz'ranka", npcIDs = { 15114 } },
    { key = "309:high_priest_thekal", name = "High Priest Thekal", npcIDs = { 14509 } },
    { key = "309:high_priestess_arlokk", name = "High Priestess Arlokk", npcIDs = { 14515 } },
    { key = "309:jindo_the_hexxer", name = "Jin'do the Hexxer", npcIDs = { 11380 } },
    { key = "309:hakkar", name = "Hakkar", npcIDs = { 14834 } },
} }
D[249] = { name = "Onyxia's Lair", catalogID = 2159, bosses = {
    { key = "249:onyxia", name = "Onyxia", npcIDs = { 10184 } },
} }
D[509] = { name = "Ruins of Ahn'Qiraj", catalogID = 3429, bosses = {
    { key = "509:kurinnaxx", name = "Kurinnaxx", npcIDs = { 15348 } },
    { key = "509:general_rajaxx", name = "General Rajaxx", npcIDs = { 15341 } },
    { key = "509:moam", name = "Moam", npcIDs = { 15340 } },
    { key = "509:buru_the_gorger", name = "Buru the Gorger", npcIDs = { 15370 } },
    { key = "509:ayamiss_the_hunter", name = "Ayamiss the Hunter", npcIDs = { 15369 } },
    { key = "509:ossirian_the_unscarred", name = "Ossirian the Unscarred", npcIDs = { 15339 } },
} }
D[531] = { name = "Temple of Ahn'Qiraj", catalogID = 3428, bosses = {
    { key = "531:the_prophet_skeram", name = "The Prophet Skeram", npcIDs = { 15263 } },
    { key = "531:bug_trio", name = "Bug Trio", npcIDs = { 15543 } },
    { key = "531:battleguard_sartura", name = "Battleguard Sartura", npcIDs = { 15516 } },
    { key = "531:fankriss_the_unyielding", name = "Fankriss the Unyielding", npcIDs = { 15510 } },
    { key = "531:viscidus", name = "Viscidus", npcIDs = { 15299 } },
    { key = "531:princess_huhuran", name = "Princess Huhuran", npcIDs = { 15509 } },
    { key = "531:ouro", name = "Ouro", npcIDs = { 15517 } },
    { key = "531:twin_emperors", name = "Twin Emperors", npcIDs = { 15275 } },
    { key = "531:cthun", name = "C'Thun", npcIDs = { 15727 } },
} }
D[533] = { name = "Naxxramas", catalogID = 3456, bosses = {
    { key = "533:patchwerk", name = "Patchwerk", npcIDs = { 16028 } },
    { key = "533:grobbulus", name = "Grobbulus", npcIDs = { 15931 } },
    { key = "533:gluth", name = "Gluth", npcIDs = { 15932 } },
    { key = "533:thaddius", name = "Thaddius", npcIDs = { 15928 } },
    { key = "533:anubrekhan", name = "Anub'Rekhan", npcIDs = { 15956 } },
    { key = "533:grand_widow_faerlina", name = "Grand Widow Faerlina", npcIDs = { 15953 } },
    { key = "533:maexxna", name = "Maexxna", npcIDs = { 15952 } },
    { key = "533:instructor_razuvious", name = "Instructor Razuvious", npcIDs = { 16061 } },
    { key = "533:gothik_the_harvester", name = "Gothik the Harvester", npcIDs = { 16060 } },
    { key = "533:the_four_horsemen", name = "The Four Horsemen", npcIDs = { 16064 } },
    { key = "533:noth_the_plaguebringer", name = "Noth the Plaguebringer", npcIDs = { 15954 } },
    { key = "533:heigan_the_unclean", name = "Heigan the Unclean", npcIDs = { 15936 } },
    { key = "533:loatheb", name = "Loatheb", npcIDs = { 16011 } },
    { key = "533:sapphiron", name = "Sapphiron", npcIDs = { 15989 } },
    { key = "533:kelthuzad", name = "Kel'Thuzad", npcIDs = { 15990 } },
} }
D[2959] = { name = "City of Dalaran", catalogID = 16544, bosses = {
    { key = "2959:arcane_anomaly", name = "Arcane Anomaly", npcIDs = { 245999 } },
    { key = "2959:shade_of_the_archmage", name = "Shade of the Archmage", npcIDs = { 246020 } },
    { key = "2959:fel_ancient", name = "Fel Ancient", npcIDs = { 246003 } },
    { key = "2959:unstable_sentinel", name = "Unstable Sentinel", npcIDs = { 246017 } },
    { key = "2959:arcanic_enigma", name = "Arcanic Enigma", npcIDs = { 246016 } },
    { key = "2959:mana_devourer", name = "Mana Devourer", npcIDs = { 246008 } },
    { key = "2959:atrexis_the_grave_knight", name = "Atrexis the Grave Knight", npcIDs = { 247126 } },
} }
D[2998] = { name = "Excavation Site: Wetlands", catalogID = 16732, bosses = {
    { key = "2998:saltspine", name = "Saltspine", npcIDs = { 260322 } },
    { key = "2998:relic_guardian", name = "Relic Guardian", npcIDs = { 260326 } },
    { key = "2998:shadetooth", name = "Shadetooth", npcIDs = { 260325 } },
    { key = "2998:highland_horror", name = "Highland Horror", npcIDs = { 260808 } },
} }
D[2999] = { name = "The Ruins of Lordaeron", catalogID = 16611, bosses = {
    { key = "2999:witherfang", name = "Witherfang", npcIDs = { 250483 } },
    { key = "2999:the_baron", name = "The Baron", npcIDs = { 250660 } },
    { key = "2999:viktor_the_vile", name = "Viktor the Vile", npcIDs = { 256035 } },
    { key = "2999:the_abandoned", name = "The Abandoned", npcIDs = { 250631 } },
    { key = "2999:bjork", name = "Bjork", npcIDs = { 256097 } },
    { key = "2999:rathmael", name = "Rath'mael", npcIDs = { 250657 } },
} }
D[3065] = { name = "The Hall of Thanes", catalogID = 16919, bosses = {
    { key = "3065:faldrim_anvilmar", name = "Faldrim Anvilmar", npcIDs = { 261306 } },
    { key = "3065:magmatus", name = "Magmatus", npcIDs = { 261316 } },
    { key = "3065:plunder", name = "Plunder", npcIDs = { 261311 } },
    { key = "3065:durgen_dirgehammer", name = "Durgen Dirgehammer", npcIDs = { 261319 } },
} }
D[2970] = { name = "The Drowned City", catalogID = 16550, bosses = {
    { key = "2970:zulalai", name = "Zul'Alai", npcIDs = { 258905 } },
    { key = "2970:vartaka", name = "Var'Taka", npcIDs = { 258924 } },
    { key = "2970:captain_dreadrise", name = "Captain Dreadrise", npcIDs = { 260042 } },
    { key = "2970:deathless_marrow", name = "Deathless Marrow", npcIDs = { 270885 } },
    { key = "2970:minloth_the_serpent", name = "Min'loth the Serpent", npcIDs = { 260274 } },
    { key = "2970:primeval_elemental", name = "Primeval Elemental", npcIDs = { 270887 } },
} }
D[3039] = { name = "Krol'dok Stronghold", catalogID = 16842, bosses = {
    { key = "3039:slavecrusher_grox", name = "Slavecrusher Grox", npcIDs = { 258966 } },
    { key = "3039:twilight_commander_zarmok", name = "Twilight Commander Zarmok", npcIDs = { 258972 } },
    { key = "3039:war_handler_ashka", name = "War Handler Ashka", npcIDs = { 259281 } },
    { key = "3039:nargurk", name = "Nar'gurk", npcIDs = { 258964 } },
    { key = "3039:bossman_toof", name = "Bossman Toof", npcIDs = { 264773 } },
    { key = "3039:overlord_mugg", name = "Overlord Mugg", npcIDs = { 258968 } },
} }
D[2994] = { name = "Alcaz Prison", catalogID = 16620, bosses = {
    { key = "2994:overseer_wrex", name = "Overseer Wrex", npcIDs = { 255391 } },
    { key = "2994:the_questioner", name = "The Questioner", npcIDs = { 256236 } },
    { key = "2994:tidemistress_cazass", name = "Tidemistress Ca'zass", npcIDs = { 255997 } },
    { key = "2994:katerina_the_cleaner", name = "Katerina the Cleaner", npcIDs = { 257016 } },
    { key = "2994:blazeroar", name = "Blazeroar", npcIDs = { 255702 } },
} }
D[3001] = { name = "The Shaper's Terrace", catalogID = 16667, bosses = {
    { key = "3001:titanosaur", name = "Titanosaur", npcIDs = { 253201 } },
    { key = "3001:cinder", name = "Cinder", npcIDs = { 261974 } },
    { key = "3001:vitrix", name = "Vitrix", npcIDs = { 272561 } },
    { key = "3001:izharel_and_torrel", name = "Izha'Rel and Tor'Rel", npcIDs = { 253218 } },
    { key = "3001:direhorn_matriarch", name = "Direhorn Matriarch", npcIDs = { 262127 } },
    { key = "3001:thunderhoof", name = "Thunderhoof", npcIDs = { 261812 } },
    { key = "3001:bolt", name = "Bolt", npcIDs = { 262081 } },
    { key = "3001:venomridge", name = "Venomridge", npcIDs = { 261813 } },
    { key = "3001:snowtalon", name = "Snowtalon", npcIDs = { 262297 } },
    { key = "3001:nanaya", name = "Nanaya", npcIDs = { 261809 } },
} }
D[2974] = { name = "Blackmaw Hold", catalogID = 16554, bosses = {
    { key = "2974:impaan_the_imprisoner", name = "Impaan the Imprisoner", npcIDs = { 247206 } },
    { key = "2974:bonesnout_the_unbroken", name = "Bonesnout the Unbroken", npcIDs = { 247198 } },
    { key = "2974:withermaw", name = "Withermaw", npcIDs = { 247195 } },
    { key = "2974:unbound_spirit", name = "Unbound Spirit", npcIDs = { 247231 } },
    { key = "2974:elder_shaman_bloodmane", name = "Elder Shaman Bloodmane", npcIDs = { 247209 } },
    { key = "2974:blackmaw_behemoth", name = "Blackmaw Behemoth", npcIDs = { 247207 } },
    { key = "2974:varrox_bleakhoof", name = "Varrox Bleakhoof", npcIDs = { 247234 } },
} }
D[2981] = { name = "Hyjal Summit", bosses = {
    { key = "2981:bandalar", name = "Bandalar", npcIDs = { 249790 }, encID = 3337, aliases = { "bandalar", "bandalar summit guardian" } },
    { key = "2981:ancient_of_decay", name = "Ancient of Decay", npcIDs = { 250076 }, encID = 3344 },
    { key = "2981:time_lost_battalion", name = "Time-Lost Battalion", npcIDs = { 250080 }, encID = 3339 },
    { key = "2981:sylvestris_dusksong", name = "Sylvestris Dusksong", npcIDs = { 257638 }, encID = 3340, aliases = { "sylvestris dusksong", "sylvestris and stormwraith" } },
    { key = "2981:old_gloomlurker", name = "Old Gloomlurker", npcIDs = { 250070 }, encID = 3338 },
    { key = "2981:anara_chillwind", name = "Anara Chillwind", npcIDs = { 249787 } },
    { key = "2981:elder_minderel", name = "Elder Minderel", npcIDs = { 253861 } },
    { key = "2981:tracker_stillwind", name = "Tracker Stillwind", npcIDs = { 250074 }, encID = 3343 },
    { key = "2981:gharalis_the_abyssal", name = "Gharalis the Abyssal", npcIDs = { 250075 }, encID = 3345 },
    { key = "2981:kathris_the_haunted", name = "Kathris the Haunted", npcIDs = { 250077 }, encID = 3346 },
    { key = "2981:council_of_thorns", name = "Council of Thorns", npcIDs = { 250082 }, encID = 3347 },
    { key = "2981:nythus_the_dreambound", name = "Nythus the Dreambound", npcIDs = { 250078 }, encID = 3348 },
    { key = "2981:the_wild_king", name = "The Wild King", npcIDs = { 256409 }, encID = 3349 },
    { key = "2981:priestess_of_the_eclipse", name = "Priestess of the Eclipse", npcIDs = {  }, encID = 3341 },
    { key = "2981:the_restoration_of_alaro", name = "The Restoration of Ala'ro", npcIDs = {  }, encID = 3342 },
} }
D[3052] = { name = "The Barrow Deeps", bosses = {
    { key = "3052:well_of_sorrow", name = "Well of Sorrow", npcIDs = { 259866 }, encID = 3483 },
    { key = "3052:amethrax", name = "Amethrax", npcIDs = { 259907 }, encID = 3484 },
    { key = "3052:ravus_and_darlissa", name = "Ravus and Darlissa", npcIDs = {  }, encID = 3485 },
    { key = "3052:elder_tangleclaw", name = "Elder Tangleclaw", npcIDs = { 259904 }, encID = 3486 },
    { key = "3052:dellynar_songwood", name = "Del'lynar Songwood", npcIDs = {  }, encID = 3487 },
    { key = "3052:umbrinoth", name = "Umbrinoth", npcIDs = {  }, encID = 3488 },
    { key = "3052:khalith_the_dreadspinner", name = "Khalith the Dreadspinner", npcIDs = { 259902 }, encID = 3489 },
    { key = "3052:sonya_darkhallow", name = "Sonya Darkhallow", npcIDs = {  }, encID = 3490 },
    { key = "3052:chillhowl", name = "Chillhowl", npcIDs = { 259867 }, encID = 3491 },
} }

local byName = {}
for instID, entry in pairs(D) do
    if entry and entry.name then
        byName[NormalizeName(entry.name)] = instID
    end
end

D.byName = byName
D.NormalizeName = NormalizeName

CR.DungeonBossesForever = D
