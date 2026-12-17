-- Offline Lua 5.1 test suite for ChronoRoute (Multi-TOC, Compat, Providers, Graph, Collapse, Solver).
-- Run from ChronoRoute root: lua.exe tools/test_chronoroute.lua

local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assertEq", tostring(expected), tostring(actual)), 2)
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error(msg or "assertTrue failed", 2)
    end
end

local function assertContainsNode(nodes, nodeID, msg)
    for _, n in ipairs(nodes or {}) do
        if n.id == nodeID then return true end
    end
    error((msg or "Missing node") .. ": " .. tostring(nodeID), 2)
end

local function assertNotContainsNode(nodes, nodeID, msg)
    for _, n in ipairs(nodes or {}) do
        if n.id == nodeID then
            error((msg or "Unexpected node present") .. ": " .. tostring(nodeID), 2)
        end
    end
    return true
end

local function LoadFile(path)
    local fn, err = loadfile(path)
    if not fn then error("Failed to load " .. path .. ": " .. tostring(err), 2) end
    return fn("ChronoRoute", _G.ChronoRoute)
end

print("[Test 1] Multi-TOC validation and file loading order")
do
    local tocs = {
        { file = "ChronoRoute.toc", expect = "16001" },
        { file = "ChronoRoute_Camelot.toc", expect = "16001" },
        { file = "ChronoRoute_Vanilla.toc", expect = "11505" },
        { file = "ChronoRoute_Mists.toc", expect = "50500" },
        { file = "ChronoRoute_Mainline.toc", expect = "120105" },
    }
    local sharedBaseline = nil
    local camelotFiles = {}
    for _, entry in ipairs(tocs) do
        local f = assert(io.open(entry.file, "r"), "Missing TOC: " .. entry.file)
        local content = f:read("*a")
        f:close()
        assertTrue(content:find(entry.expect, 1, true) ~= nil, entry.file .. " must declare interface " .. entry.expect)
        local sharedList = {}
        local allFiles = {}
        local dataCount = 0
        for line in content:gmatch("[^\r\n]+") do
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" and trimmed:match("%.lua$") then
                local norm = trimmed:gsub("\\", "/")
                allFiles[#allFiles + 1] = norm
                if norm:match("^Data/Graph_") then
                    dataCount = dataCount + 1
                elseif not norm:match("^Data/QuestTips_") then
                    sharedList[#sharedList + 1] = norm
                end
                local check = io.open(norm, "r")
                assertTrue(check ~= nil, "TOC references missing file: " .. norm)
                check:close()
            end
        end
        assertEq(dataCount, 1, entry.file .. " must load exactly 1 flavor prebuilt graph")
        assertTrue(#sharedList >= 26, entry.file .. " must list all core, nav, automation, and UI modules")
        if not sharedBaseline then
            sharedBaseline = table.concat(sharedList, "\n")
            camelotFiles = allFiles
        else
            assertEq(table.concat(sharedList, "\n"), sharedBaseline, entry.file .. " shared module list must match ChronoRoute.toc")
        end
    end

    -- Load every module in Camelot TOC order
    _G.ChronoRoute = nil
    _G.SLASH_CHRONOROUTE1 = nil
    _G.SlashCmdList = {}
    for _, path in ipairs(camelotFiles) do
        LoadFile(path)
    end
    assertTrue(type(_G.ChronoRoute) == "table", "ChronoRoute namespace must initialize")
    assertTrue(type(_G.ChronoRoute.PrebuiltGraphs.forever) == "table", "Graph_Forever must register on ChronoRoute.PrebuiltGraphs")
    local arrowAsset = assert(io.open("Assets/Arrow.blp", "rb"), "Assets/Arrow.blp must exist")
    arrowAsset:close()
    local iconAsset = assert(io.open("Assets/Icon.tga", "rb"), "Assets/Icon.tga must exist")
    iconAsset:close()
    local capAsset = assert(io.open("Assets/route-line-cap.tga", "rb"), "Assets/route-line-cap.tga must exist")
    capAsset:close()
    -- Clear PrebuiltGraphs temporarily so Test 3 exercises runtime QuestieDB + BtWQuests providers
    _G.ChronoRoute._savedForeverPrebuilt = _G.ChronoRoute.PrebuiltGraphs.forever
    _G.ChronoRoute.PrebuiltGraphs.forever = nil
end

local CR = _G.ChronoRoute

print("[Test 2] Version-agnostic Compat layer & dynamic quest log cap (40 Forever / 35 Retail / 20 Era)")
do
    local tocVersion = 16001
    local mockCap = 40
    _G.GetBuildInfo = function() return "1.14.0", "1", "Jan 1", tocVersion end
    _G.C_QuestLog = {
        GetMaxNumQuestsCanAccept = function() return mockCap end,
        IsQuestFlaggedCompleted = function() return false end,
        GetNumQuestLogEntries = function() return 0 end,
    }
    assertEq(CR.Compat.Flavor:GetProfile(), "forever", "TOC 16001 must map to forever")
    assertEq(CR.Compat.QuestAPI:GetMaxQuestLogCap(), 40, "Forever quest log cap must read 40 dynamically")

    tocVersion, mockCap = 120105, 35
    assertEq(CR.Compat.Flavor:GetProfile(), "retail", "TOC 120105 must map to retail")
    assertEq(CR.Compat.QuestAPI:GetMaxQuestLogCap(), 35, "Retail quest log cap must read 35 dynamically")

    tocVersion, mockCap = 11507, 20
    assertEq(CR.Compat.Flavor:GetProfile(), "vanilla", "TOC 11507 must map to vanilla")
    assertEq(CR.Compat.QuestAPI:GetMaxQuestLogCap(), 20, "Era quest log cap must read 20 dynamically")
end

print("[Test 3] Pluggable providers: QuestieDB (64-bit race masks) + BtWQuests + NativeAPI")
do
    local mockQuests = {
        [1001] = {
            name = "Test Felwood Quest",
            startedBy = { { 9116 } },
            finishedBy = { { 9116 } },
            reqLevel = 52,
            questLevel = 54,
            reqRaces = 4294967296 + 8, -- Skyborne Alliance (bit 32) + NightElf (bit 3)
            reqClasses = 1024,        -- DRUID
            objectives = { { { 7112 } } },
        },
        [1002] = {
            name = "Horde Exclusive",
            startedBy = { { 9200 } },
            finishedBy = { { 9200 } },
            reqLevel = 52,
            questLevel = 54,
            reqRaces = 2, -- Orc
        },
    }
    local mockNPCs = {
        [9116] = { [1448] = { { 51.3, 81.5 } } },
        [7112] = { [1448] = { { 45.0, 60.0 } } },
        [9200] = { [1448] = { { 35.0, 40.0 } } },
    }
    CR.Providers.QuestieDB:SetProvider({
        Quest = {
            GetAllIds = function() return { 1001, 1002 } end,
            GetName = function(id) return mockQuests[id].name end,
            GetStartedBy = function(id) return mockQuests[id].startedBy end,
            GetFinishedBy = function(id) return mockQuests[id].finishedBy end,
            GetRequiredLevel = function(id) return mockQuests[id].reqLevel end,
            GetQuestLevel = function(id) return mockQuests[id].questLevel end,
            GetRequiredRaces = function(id) return mockQuests[id].reqRaces end,
            GetRequiredClasses = function(id) return mockQuests[id].reqClasses end,
            GetObjectives = function(id) return mockQuests[id].objectives end,
        },
        NPC = {
            GetSpawns = function(id) return mockNPCs[id] end,
        },
    })

    local btwDB = {
        GetQuestList = function() return { 1001, 1003 } end,
        GetQuestItem = function(_, id)
            if id == 1003 then
                return {
                    GetName = function() return "BtW Retail Chain" end,
                    GetRequiredLevel = function() return 70 end,
                    GetLevel = function() return 70 end,
                    GetPrerequisites = function() return { { type = "quest", id = 1001 } } end,
                    GetTargetMapID = function() return 2248 end,
                }
            end
        end,
    }
    CR.Providers.BtWQuests:SetProvider(btwDB, {})

    -- Classic/Forever collects QuestieDB + BtWQuests + NativeAPI
    local foreverRecords, foreverSources = CR.Providers.Registry:CollectQuests({ flavor = "forever", activeQuests = {} })
    assertTrue(foreverRecords[1001] ~= nil and foreverRecords[1003] ~= nil, "Registry must merge QuestieDB + BtWQuests")
    assertEq(foreverSources[1], "QuestieDB", "QuestieDB must be priority 1 on Forever")
    assertTrue(CR.Providers.QuestieDB.MasksOverlap(foreverRecords[1001].reqRaceMask, 4294967296),
        "64-bit Skyborne Alliance mask overlap must preserve bits >= 32")

    -- Retail disables QuestieDB cleanly and runs on BtWQuests + NativeAPI
    local retailRecords, retailSources = CR.Providers.Registry:CollectQuests({
        flavor = "retail",
        level = 70,
        position = { uiMapID = 2248, instanceID = 1, x = 0, y = 0 },
        activeQuests = {},
    })
    assertEq(retailSources[1], "BtWQuests", "Retail must use BtWQuests without QuestieDB")
    assertEq(retailRecords[1002], nil, "Retail must not pull QuestieDB records")
    assertTrue(retailRecords[1003] ~= nil, "Retail must still load BtWQuests records")

    CR.Providers.QuestieDB:SetProvider(nil)
    CR.Providers.BtWQuests:SetProvider(nil, nil)
end

print("[Test 4] LiveCollapse (Timbermaw rep gate unlock, race/completed pruning, 40-quest cap pressure)")
do
    local records = {
        [8460] = {
            questID = 8460,
            name = "Timbermaw Ally (Deadwood Rep)",
            minLevel = 52,
            questLevel = 55,
            zoneMapID = 1448,
            rewardRep = { { factionID = 576, amount = 500 } }, -- Timbermaw Hold
            starters = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1940 } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1940 } },
            objectives = {
                { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 6200, y = -1800 } }, estimatedWorkSeconds = 40 },
            },
        },
        [8464] = {
            questID = 8464,
            name = "Winterfall Activity (Winterspring)",
            minLevel = 54,
            questLevel = 56,
            zoneMapID = 1452,
            minRep = { factionID = 576, standing = 0 }, -- Requires Neutral Timbermaw Hold
            prereqAll = { 8460 },
            starters = { { uiMapID = 1452, instanceID = 1, x = 6800, y = -4740 } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 6800, y = -4740 } },
            objectives = {
                { index = 1, kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 6650, y = -4500 } }, estimatedWorkSeconds = 45 },
            },
        },
        [9991] = {
            questID = 9991,
            name = "Done Already",
            minLevel = 50,
            questLevel = 52,
            starters = { { uiMapID = 1448, instanceID = 1, x = 5000, y = -1500 } },
        },
        [9992] = {
            questID = 9992,
            name = "Active Ready Turnin",
            minLevel = 52,
            questLevel = 54,
            starters = { { uiMapID = 1448, instanceID = 1, x = 6420, y = -1940 } }, -- Within 20y of 8460!
            finishers = { { uiMapID = 1448, instanceID = 1, x = 6420, y = -1940 } },
        },
    }
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)

    -- 39/40 active quests -> freeLogSlots = 1 (logPressure = true)
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1448, instanceID = 1, x = 6350, y = -1900 },
        questLogCap = 40,
        questLogCount = 39,
        freeLogSlots = 1,
        completedQuests = { [9991] = true },
        activeQuests = {
            [9992] = { questID = 9992, title = "Active Ready Turnin", isComplete = true, objectives = {} },
        },
        reputations = { [576] = -1000 }, -- Unfriendly Timbermaw Hold
    }

    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, { targetSet = { [8464] = true } })
    assertEq(collapsed.prunedReasons[9991], "completed", "Completed quest must be pruned")
    assertEq(collapsed.logPressure, true, "39/40 quests must trigger logPressure at Forever 40 cap")
    assertEq(collapsed.nodeStates["pickup:8464"].status, "locked", "Winterspring quest 8464 must be locked by Timbermaw rep & prereq")
    assertTrue(collapsed.unlockByFaction[576] ~= nil and collapsed.unlockByFaction[576][1] == 8460,
        "LiveCollapse must index Timbermaw rep unlocker quest 8460")
    assertEq(collapsed.nodeStates["pickup:8460"].suppressed, true,
        "Non-target optional pickup 8460 must be marked suppressed under 39/40 log pressure")
    assertEq(collapsed.nodeStates["turnin:9992"].status, "ready", "Ready turn-in 9992 must stay ready under log pressure")

    -- SpatialCluster merges co-located 8460 & 9992 (< 80y apart) into one hub
    snapshot.freeLogSlots = 10
    local collapsedNormal = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsedNormal, false)
    local hubCount = 0
    for _, c in ipairs(clusters) do
        if c.kind == "hub" then
            hubCount = hubCount + 1
            assertTrue(#c.nodes >= 2, "Nearby pickup 8460 & turnin 9992 within 80y must merge into one hub cluster")
        end
    end
    assertEq(hubCount, 1, "Co-located hub nodes must collapse to 1 hub cluster")
end

print("[Test 5] Auto Mode Presets (Dungeons level-relevance, Completionist, Reputation)")
do
    local records = {
        [101] = {
            questID = 101,
            name = "Deadmines (Low Dungeon)",
            minLevel = 15,
            questLevel = 20,
            isDungeon = true,
            dungeonMinLevel = 17,
            dungeonMaxLevel = 26,
            instanceID = 36,
            zoneMapID = 1411,
            starters = { { uiMapID = 1436, instanceID = 0, x = -11000, y = 1500 } },
            finishers = { { uiMapID = 1436, instanceID = 0, x = -11000, y = 1500 } },
        },
        [102] = {
            questID = 102,
            name = "Sunken Temple (Relevant Dungeon)",
            minLevel = 50,
            questLevel = 54,
            isDungeon = true,
            dungeonMinLevel = 50,
            dungeonMaxLevel = 55,
            instanceID = 109,
            zoneMapID = 1435,
            rewardXP = 9000,
            starters = { { uiMapID = 1435, instanceID = 0, x = -10400, y = -3800 } },
            finishers = { { uiMapID = 1435, instanceID = 0, x = -10400, y = -3800 } },
        },
        [103] = {
            questID = 103,
            name = "Timbermaw Grind Quest",
            minLevel = 52,
            questLevel = 55,
            zoneMapID = 1448,
            rewardXP = 6000,
            rewardRep = { { factionID = 576, amount = 1000 } },
            starters = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1940 } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1940 } },
        },
    }
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 6350, y = -1900 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = {},
        reputations = { [576] = -500 },
    }
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)

    -- Preset: dungeons at lvl 55 keeps Sunken Temple (50-55) and drops Deadmines (17-26)
    local planDungeon = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "dungeons",
    }):RunToCompletion()
    assertContainsNode(planDungeon.orderedNodes, "pickup:102", "Level-relevant Sunken Temple must be included in Dungeons mode")
    assertNotContainsNode(planDungeon.orderedNodes, "pickup:101", "Low-level Deadmines must be excluded in Leveling+Dungeons mode")

    -- Preset: completionist at lvl 55 INCLUDES unfinished low-level Deadmines!
    local planComp = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "completionist",
    }):RunToCompletion()
    assertContainsNode(planComp.orderedNodes, "pickup:101", "Completionist mode must include unfinished low-level dungeons")
    assertContainsNode(planComp.orderedNodes, "pickup:102", "Completionist mode must include unfinished Sunken Temple")

    -- Preset: reputation picks Timbermaw faction cluster first
    local planRep = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "reputation",
        reputationFactionID = 576,
    }):RunToCompletion()
    assertEq(planRep.orderedNodes[1].questID, 103, "Reputation mode must prioritize selected faction quest")
end

print("[Test 6] Target Mode: Focused (prereq closure + Timbermaw gate) vs Recommended (low-detour weave)")
do
    local records = {
        [501] = {
            questID = 501,
            name = "Deadwood Ritual (Timbermaw Rep Unlocker)",
            minLevel = 52,
            questLevel = 55,
            zoneMapID = 1448,
            rewardRep = { { factionID = 576, amount = 500 } },
            starters = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1900 } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -1900 } },
            objectives = {
                { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 6350, y = -1950 } }, estimatedWorkSeconds = 20 },
            },
        },
        [502] = {
            questID = 502,
            name = "Winterspring Target Quest",
            minLevel = 54,
            questLevel = 56,
            zoneMapID = 1452,
            minRep = { factionID = 576, standing = 0 }, -- Gated on Timbermaw rep!
            prereqAll = { 501 },
            starters = { { uiMapID = 1452, instanceID = 1, x = 6800, y = -2000 } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 6800, y = -2000 } },
            objectives = {
                { index = 1, kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 6850, y = -2050 } }, estimatedWorkSeconds = 20 },
            },
        },
        [503] = {
            questID = 503,
            name = "Nearby Along-The-Way Side Quest",
            minLevel = 52,
            questLevel = 55,
            zoneMapID = 1448,
            starters = { { uiMapID = 1448, instanceID = 1, x = 6550, y = -1940 } }, -- Right along 6400->6800 road!
            finishers = { { uiMapID = 1448, instanceID = 1, x = 6550, y = -1940 } },
        },
        [504] = {
            questID = 504,
            name = "Far Southern Felwood Detour",
            minLevel = 52,
            questLevel = 54,
            zoneMapID = 1448,
            starters = { { uiMapID = 1448, instanceID = 1, x = 1500, y = -1500 } }, -- Thousands of yards away
            finishers = { { uiMapID = 1448, instanceID = 1, x = 1500, y = -1500 } },
        },
    }
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 6000, y = -1900 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = {},
        reputations = { [576] = -500 },
    }
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, { targetSet = { [502] = true } })
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, true)

    -- Focused mode: pulls ONLY 501 (Timbermaw rep prereq) -> 502 (Winterspring target), strictly in precedence order
    local focusedPlan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 502 },
    }):RunToCompletion()

    assertContainsNode(focusedPlan.orderedNodes, "pickup:501", "Focused target must pull in Timbermaw rep unlocker 501")
    assertContainsNode(focusedPlan.orderedNodes, "turnin:501", "Focused target must complete unlocker 501")
    assertContainsNode(focusedPlan.orderedNodes, "pickup:502", "Focused target must include targeted Winterspring quest 502")
    assertNotContainsNode(focusedPlan.orderedNodes, "pickup:503", "Focused target must exclude nearby non-target side quest 503")
    assertNotContainsNode(focusedPlan.orderedNodes, "pickup:504", "Focused target must exclude far side quest 504")

    local indexOf = {}
    for i, n in ipairs(focusedPlan.orderedNodes) do indexOf[n.id] = i end
    assertTrue(indexOf["pickup:501"] < indexOf["obj:501:1"], "501 pickup must precede objective")
    assertTrue(indexOf["obj:501:1"] < indexOf["turnin:501"], "501 objective must precede turnin")
    assertTrue(indexOf["turnin:501"] < indexOf["pickup:502"], "Timbermaw unlocker turnin 501 must precede 502 pickup")
    assertTrue(indexOf["pickup:502"] < indexOf["turnin:502"], "502 pickup must precede turnin")

    -- Recommended mode: keeps 501->502 backbone, weaves low-detour 503 along road, rejects far 504
    local recPlan, recErr = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "target",
        targetSubMode = "recommended",
        targetQuests = { 502 },
        detourRatio = 0.25,
    }):RunToCompletion()
    assertTrue(recPlan ~= nil, "Recommended plan failed: " .. tostring(recErr))

    assertContainsNode(recPlan.orderedNodes, "pickup:502", "Recommended mode keeps target backbone")
    assertContainsNode(recPlan.orderedNodes, "pickup:503", "Recommended mode must weave low-detour side quest 503")
    assertNotContainsNode(recPlan.orderedNodes, "pickup:504", "Recommended mode must reject far detour 504")

    -- Coroutine slicing check
    local yieldCount = 0
    local clock = 0
    _G.debugprofilestop = function()
        clock = clock + 3
        return clock
    end
    local slicedJob = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "target",
        targetSubMode = "recommended",
        targetQuests = { 502 },
        solverBudgetMs = 5,
    })
    while slicedJob.status == "running" do
        yieldCount = yieldCount + 1
        slicedJob:Step()
    end
    _G.debugprofilestop = nil
    assertEq(slicedJob.status, "ready", "Sliced solver job must reach ready status")
    assertTrue(yieldCount >= 2, "Coroutine solver must yield across 5ms slices")
end

print("[Test 7] Prebuilt Forever Graph (real QuestieDB Forever data end-to-end solve)")
do
    CR.PrebuiltGraphs.forever = CR._savedForeverPrebuilt
    local ds = CR.PrebuiltGraphs.forever
    assertTrue(type(ds) == "table" and ds.meta.questCount > 5000,
        "Prebuilt Forever graph must contain >5000 real QuestieDB quests, got " .. tostring(ds and ds.meta and ds.meta.questCount))
    assertTrue(ds.byZone[1448] ~= nil and #ds.byZone[1448] > 10, "Felwood (1448) must have real quests indexed")
    assertTrue(ds.repUnlockers[576] ~= nil and #ds.repUnlockers[576] >= 1,
        "Timbermaw Hold (faction 576) rep unlockers must be pre-indexed")

    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1448, instanceID = 1, x = 51.3, y = 81.5, mapX = 51.3, mapY = 81.5 },
        questLogCap = 40,
        questLogCount = 12,
        freeLogSlots = 28,
        activeQuests = {},
        completedQuests = {},
        reputations = { [576] = -1500 },
    }
    local records, sources = CR.Providers.Registry:CollectQuests(snapshot, { zones = { 1448 } })
    assertEq(sources[1], "PrebuiltGraph", "Forever solve must use PrebuiltGraph priority 1")
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    assertTrue(#clusters >= 2, "Real Felwood graph must yield multiple spatial clusters (got " .. #clusters .. ")")

    local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()
    assertTrue(plan and #plan.orderedNodes > 0, "Real Forever Felwood solve must produce ordered steps")
end

print("[Test 8] Prebuilt Retail Graph (real BtWQuests Retail data end-to-end solve)")
do
    LoadFile("Data/Graph_Retail.lua")
    local ds = CR.PrebuiltGraphs.retail
    assertTrue(type(ds) == "table" and ds.meta.questCount > 15000,
        "Prebuilt Retail graph must contain >15000 BtWQuests quests, got " .. tostring(ds and ds.meta and ds.meta.questCount))
    assertTrue(ds.meta.prereqEdges > 10000, "Prebuilt Retail graph must contain >10000 prereq edges")

    -- Use Isle of Dorn (2248, The War Within level 70 starter zone)
    local testZone = 2248
    assertTrue(ds.byZone[testZone] ~= nil and #ds.byZone[testZone] >= 50,
        "Retail Isle of Dorn (2248) must have >=50 quests in prebuilt graph")

    local snapshot = {
        flavor = "retail",
        level = 70,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = testZone, instanceID = 1, x = 42, y = 74, mapX = 42, mapY = 74 },
        questLogCap = 35,
        questLogCount = 5,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = {},
        reputations = {},
    }
    local records, sources = CR.Providers.Registry:CollectQuests(snapshot, { zones = { testZone } })
    assertEq(sources[1], "PrebuiltGraph", "Retail solve must use PrebuiltGraph priority 1")
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    assertTrue(#clusters >= 1, "Retail zone must yield >=1 spatial clusters")

    local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()
    assertTrue(plan and #plan.orderedNodes > 0, "Real Retail zone solve must produce ordered steps")

    -- Also verify Chromie-scaled Dragonflight Waking Shores (2022) at level 60 resolves non-empty XP steps
    local dfSnap = {
        flavor = "retail",
        level = 60,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 2022, instanceID = 1, x = 50, y = 50, mapX = 50, mapY = 50 },
        questLogCap = 35,
        questLogCount = 0,
        freeLogSlots = 35,
        activeQuests = {},
        completedQuests = {},
        reputations = {},
    }
    local dfRecords = CR.Providers.Registry:CollectQuests(dfSnap, { zones = { 2022 } })
    local dfGraph = CR.Graph.QuestGraph:New():BuildFromRecords(dfRecords)
    local dfCollapsed = CR.Graph.LiveCollapse:Collapse(dfGraph, dfSnap, {})
    local dfClusters = CR.Graph.SpatialCluster:Build(dfCollapsed, false)
    local dfPlan = CR.Solver.RouteSolver:CreateSolveJob(dfCollapsed, dfClusters, dfSnap, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()
    assertTrue(dfPlan and #dfPlan.orderedNodes > 0, "Dragonflight scaled zone at level 60 must produce ordered steps")
end

print("[Test 9] Dungeon Prep Mode (missing pickups + outside prereqs + entrance node)")
do
    local snapshot = {
        flavor = "forever",
        level = 53,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1453, instanceID = 0, x = 50, y = 50, mapX = 50, mapY = 50 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = {},
        reputations = {},
    }
    local relList = CR.Solver.DungeonPrep:ListDungeons(snapshot, nil, { includeAll = false })
    local foundST, foundDM = false, false
    for _, d in ipairs(relList) do
        if d.id == 1477 then foundST = true end
        if d.id == 1581 then foundDM = true end
    end
    assertTrue(foundST, "Sunken Temple (1477) must be level-relevant at lvl 53")
    assertTrue(not foundDM, "Deadmines (1581) must be excluded from level-relevant dungeon list at lvl 53")

    local ds = CR.PrebuiltGraphs.forever
    local stMeta = ds.dungeons[1477]
    assertTrue(stMeta ~= nil and #stMeta.q >= 4, "Graph_Forever must index Sunken Temple quests")

    -- Collect quests and pick 1 active + 1 completed outdoor-preppable Sunken Temple quest to verify filtering
    local records = CR.Providers.Registry:CollectQuests(snapshot, { dungeonID = 1477 })
    local eligibleIDs = {}
    for _, qID in ipairs(stMeta.q) do
        local rec = records[qID]
        if rec and (not rec.reqFaction or rec.reqFaction == "Alliance")
            and not rec.starterItemID and #(rec.starters or {}) > 0
            and not rec.isHidden and not rec.isRepeatable and not rec.isSeasonalEvent
        then
            local qdb = CR.Providers.QuestieDB
            local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
            if not rec.reqRaceMask or qdb.MasksOverlap(rec.reqRaceMask, playerRace) then
                eligibleIDs[#eligibleIDs + 1] = qID
            end
        end
    end
    assertTrue(#eligibleIDs >= 3, "Expected >=3 eligible Sunken Temple quests for lvl 53 Alliance")
    snapshot.activeQuests[eligibleIDs[1]] = { questID = eligibleIDs[1], title = "Active ST Quest", isComplete = false, objectives = {} }
    snapshot.completedQuests[eligibleIDs[2]] = true

    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, true)
    local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "dungeon_prep",
        targetSubMode = "focused",
        selectedDungeonID = 1477,
    }):RunToCompletion()

    assertTrue(plan and #plan.orderedNodes >= 2, "Dungeon Prep plan must include pickups + entrance")
    assertNotContainsNode(plan.orderedNodes, "pickup:" .. eligibleIDs[1], "Already-active dungeon quest pickup must be skipped")
    assertNotContainsNode(plan.orderedNodes, "pickup:" .. eligibleIDs[2], "Already-completed dungeon quest pickup must be skipped")
    assertContainsNode(plan.orderedNodes, "pickup:" .. eligibleIDs[3], "Missing dungeon quest must be in pickup plan")
    assertNotContainsNode(plan.orderedNodes, "turnin:" .. eligibleIDs[3], "Inside-dungeon turnin must NOT be queued by Dungeon Prep")
    local lastNode = plan.orderedNodes[#plan.orderedNodes]
    assertEq(lastNode.id, "dungeon:1477", "Final node in Dungeon Prep must be Enter Sunken Temple")

    -- Verify low quest log slot warning triggers when freeLogSlots is too small
    snapshot.freeLogSlots = 0
    local spec = CR.Solver.DungeonPrep:BuildPlanSpec(graph, collapsed, 1477, snapshot)
    assertTrue(spec.logWarning ~= nil and spec.logWarning:find("free quest log slots", 1, true) ~= nil,
        "Expected logWarning when freeLogSlots < missing dungeon quests")
end

print("[Test 10] Multi-Modal TravelOracle (Moonglade FP, FP Discovery, Mid-Flight Lock, Hearth)")
do
    local oracle = CR.Navigation.TravelOracle
    local net = CR.Navigation.TravelNetwork

    -- Case A: Druid at Nighthaven Moonglade going to Feralas with Regular Moonglade FP (49) & Feathermoon (41) known
    local druidAtNighthaven = { uiMapID = 1450, instanceID = 1, x = 7950, y = -2600, mapX = 44.1, mapY = 45.2 }
    local feralasTarget = { uiMapID = 1444, instanceID = 1, x = -4380, y = 3300, mapX = 31.0, mapY = 44.0 }
    local snapKnown49 = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 55,
        knownFlightNodes = { [49] = true, [41] = true, [26] = true, [27] = true },
        hearthReady = false,
    }
    local planKnown = oracle:PlanJourney(druidAtNighthaven, feralasTarget, snapKnown49)
    local foundTaxi = nil
    for _, leg in ipairs(planKnown.legs) do
        if leg.kind == "taxi" then foundTaxi = leg; break end
    end
    assertTrue(foundTaxi ~= nil, "Expected taxi leg from Moonglade to Feralas")
    assertEq(foundTaxi.originNode.nodeID, 49, "Must depart from Moonglade FP (49), never Auberdine (26)")

    -- Case B: Regular Moonglade FP (49) UNKNOWN, Astranaar (28) known -> must prioritize discover_fp (49) + direct fly
    local ashenvaleTarget = { uiMapID = 1440, instanceID = 1, x = 2850, y = -300, mapX = 35.0, mapY = 48.0 }
    local snapUnknown49 = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 55,
        knownFlightNodes = { [28] = true, [27] = true },
        hearthReady = false,
    }
    local planDisc = oracle:PlanJourney(druidAtNighthaven, ashenvaleTarget, snapUnknown49)
    assertEq(planDisc.legs[1].kind, "discover_fp", "Must emit discover_fp for Regular Moonglade FP when faster than Rut'theran hop")
    assertEq(planDisc.legs[1].flightNode.nodeID, 49, "Discovered FP must be Moonglade (49)")

    -- Case C: Mid-flight route lock preserves active itinerary while onTaxi = true
    snapKnown49.onTaxi = true
    oracle:PlanJourney(druidAtNighthaven, feralasTarget, snapKnown49)
    local lockedAgain = oracle:PlanJourney({ uiMapID = 1440, instanceID = 1, x = 2800, y = -280 }, feralasTarget, snapKnown49)
    assertEq(lockedAgain.legs[1].flightNode and lockedAgain.legs[1].flightNode.nodeID or lockedAgain.legs[2].originNode.nodeID, 49,
        "Mid-flight lock must keep original itinerary stable while airborne")
    snapKnown49.onTaxi = false
    oracle._lockedItinerary = nil

    -- Case D: Hearthstone shortcut wins when bound in destination zone and off cooldown
    local snapHearth = {
        faction = "Alliance",
        classFile = "WARRIOR",
        level = 55,
        knownFlightNodes = {},
        hearthReady = true,
        hearthBindLocation = "Gadgetzan",
        hearthBindMapID = 1446,
        hearthBindPos = { uiMapID = 1446, instanceID = 1, x = -7200, y = -3700 },
    }
    local tanarisTarget = { uiMapID = 1446, instanceID = 1, x = -7150, y = -3750 }
    local darkshorePos = { uiMapID = 1439, instanceID = 1, x = 6343, y = 561 }
    local planHS = oracle:PlanJourney(darkshorePos, tanarisTarget, snapHearth)
    assertEq(planHS.legs[1].kind, "hearth", "Ready Hearthstone bound to destination zone must win")
end

print("[Test 11] RouteQuestTracker (auto-watch, super-track, and route-ordered block sorting)")
do
    local savedQL = _G.C_QuestLog
    local savedST = _G.C_SuperTrack
    local savedQOT = _G.QuestObjectiveTracker

    local watchedList = { 901, 903, 902 }
    local addedWatches = {}
    local superTrackedID = nil
    local mockBlocks = {}
    local parentFrame = { name = "MockTrackerParent" }

    for _, qid in ipairs(watchedList) do
        mockBlocks[qid] = {
            qid = qid,
            cleared = false,
            points = {},
            GetParent = function() return parentFrame end,
            ClearAllPoints = function(self) self.cleared = true; self.points = {} end,
            SetPoint = function(self, pt, rel, relPt, x, y)
                self.points[#self.points + 1] = { pt = pt, rel = rel, relPt = relPt, x = x, y = y }
            end,
        }
    end

    _G.C_QuestLog = {
        AddQuestWatch = function(qID) addedWatches[#addedWatches + 1] = qID end,
        GetNumQuestWatches = function() return #watchedList end,
        GetQuestIDForQuestWatchIndex = function(i) return watchedList[i] end,
        GetLogIndexForQuestID = function(i) return i end,
        GetInfo = function(idx) return { level = idx == 903 and 10 or 50 } end,
    }
    _G.C_SuperTrack = {
        SetSuperTrackedQuestID = function(qID) superTrackedID = qID end,
    }
    _G.QuestObjectiveTracker = {
        GetExistingBlock = function(_, qID) return mockBlocks[qID] end,
    }

    local mockPlan = {
        orderedNodes = {
            { id = "pickup:902", kind = "pickup", questID = 902 },
            { id = "turnin:901", kind = "turnin", questID = 901 },
        },
    }
    local mockSnap = {
        activeQuests = {
            [901] = { questID = 901 },
            [902] = { questID = 902 },
            [903] = { questID = 903 },
        },
    }

    CR.Automation.RouteQuestTracker:SyncWatches(mockPlan, mockSnap)
    assertEq(addedWatches[1], 902, "Earliest routed quest 902 must be watched first")
    assertEq(addedWatches[2], 901, "Second routed quest 901 must be watched second")
    assertEq(superTrackedID, 902, "Earliest active routed quest 902 must be super-tracked")

    CR.Automation.RouteQuestTracker:SortQuestBlocks()
    assertTrue(mockBlocks[902].cleared and mockBlocks[901].cleared and mockBlocks[903].cleared,
        "SortQuestBlocks must clear all points before re-anchoring")
    -- Anchor chain must be parent -> 902 -> 901 -> 903
    assertEq(mockBlocks[902].points[3].rel, parentFrame, "First block 902 must anchor TOP to parentFrame")
    assertEq(mockBlocks[901].points[3].rel, mockBlocks[902], "Second block 901 must anchor TOP to 902 BOTTOM")
    assertEq(mockBlocks[903].points[3].rel, mockBlocks[901], "Unrouted block 903 must anchor after routed 901")

    _G.C_QuestLog = savedQL
    _G.C_SuperTrack = savedST
    _G.QuestObjectiveTracker = savedQOT

    -- Overflow test: 12 watched quests with height-budgeted ObjectiveTrackerFrame (h=360 => cap=6)
    -- promotes Step #1 turn-in (950) and Step #2 (951) to top of watch list and prevents echo re-solves.
    local rqt = CR.Automation.RouteQuestTracker
    local savedQL2 = _G.C_QuestLog
    local savedST2 = _G.C_SuperTrack
    local savedQOT2 = _G.QuestObjectiveTracker
    local savedOTF2 = _G.ObjectiveTrackerFrame
    local savedGT2 = _G.GetTime
    local savedSync = rqt._syncingWatches
    local savedIgnore = rqt._ignoreWatchUpdateUntil
    local savedAdapt = rqt._adaptiveMaxWatches
    local savedLastH = rqt._lastTrackerHeight
    local savedClip = rqt._clipTrimAttempts
    rqt._adaptiveMaxWatches = nil
    rqt._lastTrackerHeight = nil
    rqt._clipTrimAttempts = 0
    _G.GetTime = function() return 5000 end

    local watched = { 940, 941, 942, 943, 944, 945, 946, 947, 948, 949, 950, 951 }
    local addCalls, removeCalls, markDirtyCalls = 0, 0, 0
    local function findWatchIdx(qID)
        for idx, id in ipairs(watched) do
            if id == qID then return idx end
        end
        return nil
    end
    _G.ObjectiveTrackerFrame = {
        GetHeight = function() return 360 end,
    }
    _G.QuestObjectiveTracker = {
        MarkDirty = function() markDirtyCalls = markDirtyCalls + 1 end,
    }
    _G.C_QuestLog = {
        GetNumQuestWatches = function() return #watched end,
        GetQuestIDForQuestWatchIndex = function(i) return watched[i] end,
        AddQuestWatch = function(qID)
            addCalls = addCalls + 1
            if not findWatchIdx(qID) then
                watched[#watched + 1] = qID
            end
        end,
        RemoveQuestWatch = function(qID)
            removeCalls = removeCalls + 1
            local idx = findWatchIdx(qID)
            if idx then
                table.remove(watched, idx)
            end
        end,
    }
    _G.C_SuperTrack = {
        SetSuperTrackedQuestID = function() end,
    }

    local overflowActive = {}
    for qid = 940, 951 do
        overflowActive[qid] = { questID = qid, isComplete = (qid == 950) }
    end
    local overflowPlan = {
        orderedNodes = {
            { id = "turnin:950", kind = "turnin", questID = 950 },
            { id = "obj:951:1", kind = "objective", questID = 951 },
        },
    }
    local overflowSnap = { activeQuests = overflowActive }

    rqt:SyncWatches(overflowPlan, overflowSnap)
    assertTrue(#watched >= 3 and #watched < 12, "SyncWatches must cap watched quests to ObjectiveTracker height budget (" .. tostring(#watched) .. ")")
    assertTrue(findWatchIdx(950) ~= nil, "Current turn-in quest 950 must remain watched after overflow trim")
    assertTrue(findWatchIdx(951) ~= nil, "Next quest 951 must remain watched after overflow trim")
    assertEq(addCalls, 0, "Minimal-diff SyncWatches must not needlessly re-add kept quests")
    assertEq(removeCalls, 12 - #watched, "Minimal-diff SyncWatches must remove only trimmed overflow quests")
    assertEq(markDirtyCalls, 1, "Removing trimmed watches must MarkDirty QuestObjectiveTracker once")
    assertEq(rqt:IsSyncingWatches(), true, "SyncWatches reorder must guard QUEST_WATCH_UPDATE echo")

    local prevAdds, prevRemoves, prevDirty = addCalls, removeCalls, markDirtyCalls
    rqt:SyncWatches(overflowPlan, overflowSnap)
    assertEq(addCalls, prevAdds, "Repeated SyncWatches with identical watch order must not re-add")
    assertEq(removeCalls, prevRemoves, "Repeated SyncWatches with identical watch order must not remove")
    assertEq(markDirtyCalls, prevDirty, "Repeated SyncWatches with identical watch order must not MarkDirty")

    -- Self-healing clip guard: Step #1 (950) is watched yet clipped (GetExistingBlock(950) == nil)
    -- -> trims bottommost off-route quest (943), sets adaptiveMaxWatches=5, and MarkDirty triggers relayout.
    watched = { 950, 951, 940, 941, 942, 943 }
    rqt.firstActiveQuestID = 950
    rqt.routeOrder = { [950] = 1, [951] = 2 }
    rqt._adaptiveMaxWatches = nil
    rqt._clipTrimAttempts = 0
    local visParent = {}
    local function makeVisBlk()
        return {
            IsShown = function() return true end,
            GetParent = function() return visParent end,
            ClearAllPoints = function() end,
            SetPoint = function() end,
        }
    end
    _G.QuestObjectiveTracker.GetExistingBlock = function(_, qID)
        if qID == 950 then return nil end
        return makeVisBlk()
    end
    local dirtyBeforeTrim = markDirtyCalls
    rqt:SortQuestBlocks()
    assertEq(#watched, 5, "Self-healing clip guard must trim 1 excess watched quest")
    assertEq(findWatchIdx(950), 1, "Step #1 quest 950 must remain in watch list")
    assertEq(findWatchIdx(943), nil, "Bottommost off-route quest 943 must be trimmed first")
    assertEq(rqt._adaptiveMaxWatches, 5, "Self-healing clip guard must lower _adaptiveMaxWatches to 5")
    assertEq(markDirtyCalls, dirtyBeforeTrim + 1, "Self-healing clip guard must MarkDirty tracker for relayout")
    assertEq(rqt._isSorting, false, "SortQuestBlocks must clear _isSorting after clip trim")

    rqt._syncingWatches = savedSync
    rqt._ignoreWatchUpdateUntil = savedIgnore or 0
    rqt._adaptiveMaxWatches = savedAdapt
    rqt._lastTrackerHeight = savedLastH
    rqt._clipTrimAttempts = savedClip or 0
    _G.GetTime = savedGT2
    _G.ObjectiveTrackerFrame = savedOTF2
    _G.QuestObjectiveTracker = savedQOT2
    _G.C_SuperTrack = savedST2
    _G.C_QuestLog = savedQL2
end

print("[Test 12] ObjectiveAreaGuidance, Arrow Lookahead/ETA & XPBuffBar Cooldown Filter")
do
    local g = CR.Navigation.ObjectiveAreaGuidance
    local graph = { quests = { [777] = { questID = 777, name = "Jaedenar Purge" } } }
    local killNode = {
        id = "obj:777:1",
        kind = "objective",
        questID = 777,
        objectiveKind = "kill",
        locations = {
            { uiMapID = 1448, instanceID = 1, x = 5000, y = -300 },
            { uiMapID = 1448, instanceID = 1, x = 5300, y = -300 },
        },
    }
    local inArea = g:Evaluate(killNode, { uiMapID = 1448, instanceID = 1, x = 5020, y = -310 }, graph)
    assertEq(inArea.mode, "in_area", "Player within 95y of kill spawn must enter in_area")
    assertEq(inArea.suppress, true, "Kill quest inside area must suppress main line")

    local outArea = g:Evaluate(killNode, { uiMapID = 1448, instanceID = 1, x = 4500, y = -300 }, graph)
    assertEq(outArea.mode, "move_to_area", "Player outside kill area must get move_to_area")
    assertEq(outArea.suppress, false, "Moving to area must not suppress route line")

    local objNode = {
        id = "obj:777:2",
        kind = "objective",
        questID = 777,
        objectiveKind = "interact",
        locations = { { uiMapID = 1448, instanceID = 1, x = 5100, y = -300 } },
    }
    local directObj = g:Evaluate(objNode, { uiMapID = 1448, instanceID = 1, x = 5020, y = -300 }, graph)
    assertEq(directObj.mode, "direct_object", "Interact object within 200y must remain targeted directly")
    assertEq(directObj.suppress, false, "Nearby interact object must not suppress arrow")

    -- Arrow lookahead & ETA formatting
    local arrow = CR.Navigation.Arrow
    local poly = {
        { instanceID = 1, x = 0, y = 0 },
        { instanceID = 1, x = 100, y = 0 },
        { instanceID = 1, x = 100, y = 100 },
    }
    local aim = arrow:ResolveLookaheadTarget(poly, { instanceID = 1, x = 50, y = 0 }, 25)
    assertTrue(aim ~= nil and math.abs(aim.x - 75) < 1, "25y lookahead from x=50 must target x=75 along curve")
    local farAim = arrow:ResolveLookaheadTarget(poly, { instanceID = 1, x = 20, y = 60 }, 25)
    assertTrue(farAim ~= nil and math.abs(farAim.x - 20) < 1 and math.abs(farAim.y) < 1, "Off-path (>45y) must steer directly back onto nearest path point (20,0)")
    local etaText = arrow:FormatDistanceAndETA(224, "walk")
    assertTrue(etaText:find("224 yds", 1, true) ~= nil and etaText:find("(", 1, true) ~= nil,
        "ETA string must include yards and formatted time, got " .. tostring(etaText))

    -- XPBuffBar strict cooldown filter
    local savedUL, savedItem, savedCont, savedTime = _G.UnitLevel, _G.C_Item, _G.C_Container, _G.GetTime
    _G.UnitLevel = function() return 55 end
    _G.GetTime = function() return 1000 end
    _G.C_Item = {
        GetItemCount = function(id) return id == 211527 and 1 or 0 end,
        GetItemIconByID = function() return 134400 end,
    }
    _G.C_Container = {
        GetItemCooldown = function() return 950, 120 end, -- Still on cooldown (1070 > 1000)
    }
    local onCD = CR.UI.XPBuffBar:GetActionableBonuses()
    assertEq(#onCD, 0, "Cozy Sleeping Bag on cooldown must be excluded from XPBuffBar")

    _G.C_Container.GetItemCooldown = function() return 0, 0 end
    local readyBonuses = CR.UI.XPBuffBar:GetActionableBonuses()
    assertEq(#readyBonuses, 1, "Cozy Sleeping Bag off cooldown must appear in XPBuffBar")
    assertEq(readyBonuses[1].itemID, 211527, "Expected Cozy Sleeping Bag itemID 211527")

    _G.UnitLevel, _G.C_Item, _G.C_Container, _G.GetTime = savedUL, savedItem, savedCont, savedTime
end

print("[Test 13] TrackerDock respects Edit Mode screen position & restores cleanly")
do
    local savedUI = _G.UIParent
    local savedObjTracker = _G.ObjectiveTrackerFrame
    local savedDockFrame = CR.UI.TrackerDock.frame
    local savedHostState = CR.UI.TrackerDock._hostState

    local removedFromMgr, addedBackToMgr = false, false
    local mockUIParent = {
        GetWidth = function() return 1920 end,
        GetHeight = function() return 1080 end,
        GetEffectiveScale = function() return 1 end,
    }
    local mockMgr = {
        RemoveManagedFrame = function() removedFromMgr = true end,
        AddManagedFrame = function() addedBackToMgr = true end,
    }
    local hostState = {
        parent = mockMgr,
        scale = 1,
        width = 240,
        height = 500,
        centerX = 1780,
        top = 900,
        points = { { "TOPRIGHT", mockMgr, "TOPRIGHT", 0, 0 } },
    }
    local mockHost = {
        ignoreFramePositionManager = false,
        editModeHeight = 500,
        IsShown = function() return true end,
        IsInDefaultPosition = function() return true end,
        GetManagedFrameContainer = function() return mockMgr end,
        GetParent = function() return hostState.parent end,
        SetParent = function(_, p) hostState.parent = p end,
        GetScale = function() return hostState.scale end,
        SetScale = function(_, s) hostState.scale = s end,
        GetEffectiveScale = function() return hostState.scale end,
        GetWidth = function() return hostState.width end,
        GetHeight = function() return hostState.height end,
        SetHeight = function(_, h) hostState.height = h end,
        GetCenter = function() return hostState.centerX end,
        GetTop = function() return hostState.top end,
        IsClampedToScreen = function() return true end,
        SetClampedToScreen = function() end,
        GetNumPoints = function() return #hostState.points end,
        GetPoint = function(_, idx)
            local p = hostState.points[idx]
            return p[1], p[2], p[3], p[4], p[5]
        end,
        ClearAllPoints = function() hostState.points = {} end,
        SetPoint = function(_, p, rel, rp, x, y)
            hostState.points[#hostState.points + 1] = { p, rel, rp, x, y }
        end,
    }
    local dockPts = {}
    local dockWidth = 0
    local mockDock = {
        GetEffectiveScale = function() return 1 end,
        GetHeight = function() return 88 end,
        SetWidth = function(_, w) dockWidth = w end,
        ClearAllPoints = function() dockPts = {} end,
        SetPoint = function(_, p, rel, rp, x, y)
            dockPts[#dockPts + 1] = { p = p, rel = rel, rp = rp, x = x, y = y }
        end,
    }

    _G.UIParent = mockUIParent
    _G.ObjectiveTrackerFrame = mockHost
    CR.UI.TrackerDock.frame = mockDock
    CR.UI.TrackerDock._hostState = nil

    CR.UI.TrackerDock:Relayout()
    assertEq(dockWidth, 240, "Dock must match ObjectiveTrackerFrame width")
    assertEq(dockPts[1].rel, mockUIParent, "Dock must anchor directly to UIParent")
    assertEq(dockPts[1].rp, "TOPLEFT", "Dock must use absolute TOPLEFT screen coordinates")
    assertEq(dockPts[1].x, 1780, "Dock must sit at Edit Mode horizontal center (1780), never 0 top-left")
    assertEq(dockPts[1].y, -180, "Dock top must sit at Edit Mode top (900 - 1080 = -180)")
    assertEq(removedFromMgr, true, "Managed tracker must opt out cleanly while docked")
    assertEq(hostState.points[1][2], mockUIParent, "Docked tracker must anchor to UIParent")
    assertEq(hostState.points[1][4], 1780, "Docked tracker must keep Edit Mode horizontal center 1780")
    assertTrue(hostState.points[1][5] < -180, "Docked tracker must shift vertically downward beneath dock")
    assertTrue(hostState.height < 500, "Docked tracker height must be budgeted below original 500")

    CR.UI.TrackerDock:ReleaseHost(false)
    assertEq(addedBackToMgr, true, "ReleaseHost must return tracker to managed container on Edit Mode entry")
    assertEq(hostState.height, 500, "ReleaseHost must restore original tracker height")
    assertEq(mockHost.ignoreFramePositionManager, false, "ReleaseHost must restore ignoreFramePositionManager")

    _G.UIParent = savedUI
    _G.ObjectiveTrackerFrame = savedObjTracker
    CR.UI.TrackerDock.frame = savedDockFrame
    CR.UI.TrackerDock._hostState = savedHostState
end

print("[Test 14] Repeatable & item-started quests (Craftsman's Writ) pruning & NPC/zone directions")
do
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1452, instanceID = 1, x = 50, y = 50, mapX = 50, mapY = 50 }, -- Winterspring / mid-Kalimdor
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = {},
        reputations = {},
        bagItems = {},
    }

    -- Even across FULL graph, Auto Leveling / Dungeons / Completionist must NEVER pick repeatable writs or no-coord pickups
    local records = CR.Providers.Registry:CollectQuests(snapshot, { fullGraph = true })
    assertTrue(records[9178] ~= nil and records[9178].isRepeatable and records[9178].starterItemID == 22600,
        "Prebuilt Forever graph must load Craftsman's Writ 9178 with rp=true and si=22600")
    assertEq(CR.Solver.Scoring:EstimateQuestXP(records[9178], 55), 0,
        "Repeatable quest 9178 must yield 0 leveling XP")

    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    assertEq(collapsed.nodeStates["pickup:9178"].status, "locked",
        "Item-started quest 9178 must be locked when item 22600 is not in bags")
    assertEq(collapsed.nodeStates["pickup:9178"].reason, "missing_starter_item:22600")

    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    for _, preset in ipairs({ "leveling", "dungeons", "completionist" }) do
        local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
            mode = "auto",
            autoPreset = preset,
        }):RunToCompletion()
        assertTrue(plan and #plan.orderedNodes > 0, "Preset " .. preset .. " must produce steps")
        for _, node in ipairs(plan.orderedNodes) do
            local rec = graph.quests[node.questID]
            assertTrue(not (rec and rec.isRepeatable),
                "Auto preset " .. preset .. " must not recommend repeatable quest " .. tostring(node.questID) .. " (" .. tostring(rec and rec.name) .. ")")
        end
    end

    -- Verify Eastern Plaguelands (1423) cluster resolves instanceID = 0 (Eastern Kingdoms), not 1
    local eplCluster = nil
    for _, c in ipairs(clusters) do
        if c.uiMapID == 1423 then eplCluster = c; break end
    end
    assertTrue(eplCluster ~= nil, "Expected Eastern Plaguelands cluster in full graph")
    assertEq(eplCluster.instanceID, 0, "Eastern Plaguelands (1423) cluster must map to Eastern Kingdoms instanceID 0")

    -- When starter item 22600 IS in bags and targeted, pickup unlocks & ResolveLocationDetails instructs bag usage
    snapshot.bagItems[22600] = 1
    local collapsedBag = CR.Graph.LiveCollapse:Collapse(graph, snapshot, { targetSet = { [9178] = true } })
    assertEq(collapsedBag.nodeStates["pickup:9178"].status, "ready",
        "Item-started quest 9178 must unlock when starter item is in bags")

    -- Verify ResolveLocationDetails outputs NPC, Zone (omitting coordinates) & active objective text
    local savedQDB, savedCMap, savedCItem = _G.QuestieDB, _G.C_Map, _G.C_Item
    _G.QuestieDB = { QueryNPCSingle = function() return "Quartermaster Miranda Breechlock" end }
    _G.C_Map = { GetMapInfo = function() return { name = "Eastern Plaguelands" } end }
    _G.C_Item = { GetItemNameByID = function() return "Craftsman's Writ - Dense Weightstone" end }

    local itemDir = CR.UI.TrackerDock:ResolveLocationDetails(graph.nodes["pickup:9178"], graph, snapshot)
    assertTrue(itemDir and itemDir:find("Dense Weightstone", 1, true) and itemDir:find("bags", 1, true),
        "Item starter direction must tell user to use item in bags, got: " .. tostring(itemDir))

    local turninDir = CR.UI.TrackerDock:ResolveLocationDetails(graph.nodes["turnin:9178"], graph, snapshot)
    assertTrue(turninDir and turninDir:find("Miranda Breechlock", 1, true) and turninDir:find("Eastern Plaguelands", 1, true),
        "Turnin direction must include NPC and Zone, got: " .. tostring(turninDir))
    assertTrue(not turninDir:find("70.7", 1, true) and not turninDir:find("%(%d+%.%d, %d+%.%d%)"),
        "Turnin direction must omit (x, y) coordinates, got: " .. tostring(turninDir))

    local posPlace = CR.UI.TrackerDock:FormatPosPlace({ uiMapID = 1423, mapX = 70.7, mapY = 50.1 })
    assertEq(posPlace, "Eastern Plaguelands", "FormatPosPlace must return Zone name without coordinates")

    local objDir = CR.UI.TrackerDock:ResolveLocationDetails({
        kind = "objective",
        locations = { { uiMapID = 1423, x = 70.7, y = 50.1, coordSpace = "map" } },
    }, graph, snapshot)
    assertEq(objDir, "Area: Eastern Plaguelands", "Objective location details must omit coordinates")

    _G.QuestieDB, _G.C_Map, _G.C_Item = savedQDB, savedCMap, savedCItem
end

print("[Test 15] Seasonal pruning (Moonglade Rabine Saturna vs Elune's Candle), Live MapLines, QuestieLoader & XPBuff clicks")
do
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1450, instanceID = 1, x = 51.64, y = 37.07, mapX = 51.64, mapY = 37.07 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {
            [6762] = { questID = 6762, title = "Rabine Saturna", isComplete = true, objectives = {} },
        },
        completedQuests = {},
        reputations = {},
        bagItems = {},
    }

    local records = CR.Providers.Registry:CollectQuests(snapshot, { zones = { 1450 } })
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})

    assertEq(collapsed.nodeStates["pickup:8862"].status, "locked", "Elune's Candle (8862) seasonal quest must lock")
    assertEq(collapsed.nodeStates["pickup:8862"].reason, "seasonal_event")
    assertEq(collapsed.nodeStates["pickup:8868"].status, "locked", "Elune's Blessing (8868) seasonal quest must lock")
    assertEq(collapsed.nodeStates["pickup:8868"].reason, "seasonal_event")

    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()

    assertTrue(plan and #plan.orderedNodes > 0, "Moonglade solve must produce steps")
    assertNotContainsNode(plan.orderedNodes, "pickup:8862", "Elune's Candle must never appear in Auto Leveling")
    assertEq(plan.orderedNodes[1].id, "turnin:6762",
        "First step in Moonglade facing Rabine Saturna must be turnin:6762, got " .. tostring(plan.orderedNodes[1].id))

    -- Live MapLines anchoring: trims passed segments behind player and prepends live player coords
    local poly = {
        { instanceID = 1, x = 0, y = 0 },
        { instanceID = 1, x = 50, y = 0 },
        { instanceID = 1, x = 100, y = 0 },
    }
    local live = CR.Navigation.MapLines:BuildLivePoints(poly, { instanceID = 1, x = 60, y = 0 })
    assertEq(#live, 2, "Passed segment (0->50) must be trimmed when player is at x=60")
    assertEq(live[1].x, 60, "Live polyline must start at player's current x=60")
    assertEq(live[2].x, 100, "Live polyline must continue to end x=100")

    -- QuestieLoader NPC name resolution
    local savedQLoader, savedCMap2 = _G.QuestieLoader, _G.C_Map
    _G.QuestieLoader = {
        ImportModule = function(_, modName)
            if modName == "QuestieDB" then
                return { QueryNPCSingle = function(id) return id == 11801 and "Rabine Saturna" or nil end }
            end
        end,
    }
    _G.C_Map = { GetMapInfo = function(id) return id == 1450 and { name = "Moonglade" } or nil end }
    local rabineDir = CR.UI.TrackerDock:ResolveLocationDetails(graph.nodes["turnin:6762"], graph, snapshot)
    assertTrue(rabineDir and rabineDir:find("Rabine Saturna", 1, true) and rabineDir:find("Moonglade", 1, true),
        "QuestieLoader NPC lookup must resolve Rabine Saturna in Moonglade, got: " .. tostring(rabineDir))
    _G.QuestieLoader, _G.C_Map = savedQLoader, savedCMap2

    -- Clickable XPBuffBar row attributes & RegisterForClicks check
    local savedCF, savedUL, savedItem, savedCont, savedTime = _G.CreateFrame, _G.UnitLevel, _G.C_Item, _G.C_Container, _G.GetTime
    local savedXPFrame = CR.UI.XPBuffBar.frame
    local clicksReg = nil
    local attrs = {}
    local mockRow = {
        SetHeight = function() end,
        EnableMouse = function() end,
        RegisterForClicks = function(_, a, b) clicksReg = a .. "," .. b end,
        SetFrameLevel = function() end,
        SetHighlightTexture = function() end,
        CreateTexture = function() return { SetSize = function() end, SetPoint = function() end, SetTexCoord = function() end, SetTexture = function() end } end,
        CreateFontString = function() return { SetPoint = function() end, SetJustifyH = function() end, SetText = function() end } end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        SetScript = function() end,
        SetAttribute = function(_, k, v) attrs[k] = v end,
        Show = function() end,
        Hide = function() end,
    }
    local mockXPFrame = {
        rows = {},
        body = { GetFrameLevel = function() return 2 end },
        header = { SetWidth = function() end },
        ClearAllPoints = function() end,
        SetPoint = function() end,
        SetHeight = function() end,
        SetWidth = function() end,
        GetWidth = function() return 248 end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        Show = function() end,
        Hide = function() end,
    }
    _G.UnitLevel = function() return 55 end
    _G.GetTime = function() return 1000 end
    _G.C_Item = { GetItemCount = function(id) return id == 211527 and 1 or 0 end, GetItemIconByID = function() return 134400 end }
    _G.C_Container = { GetItemCooldown = function() return 0, 0 end }
    _G.CreateFrame = function() return mockRow end
    CR.UI.XPBuffBar.frame = mockXPFrame
    CR.UI.XPBuffBar:Refresh(nil)
    assertEq(clicksReg, "AnyUp,AnyDown", "XPBuffBar row must register AnyUp,AnyDown clicks")
    assertEq(attrs["type"], "item", "XPBuffBar row must set secure type=item")
    assertEq(attrs["item"], "item:211527", "XPBuffBar row must set item=item:211527")

    CR.UI.XPBuffBar.frame = savedXPFrame
    _G.CreateFrame, _G.UnitLevel, _G.C_Item, _G.C_Container, _G.GetTime = savedCF, savedUL, savedItem, savedCont, savedTime
end

print("[Test 16] Prebuilt objective coords (Strange Sources + Threat of the Winterfall), multi-leg travel steering & collapsed previews")
do
    local ds = CR.PrebuiltGraphs.forever
    local q4842 = ds.quests[4842] -- Strange Sources (triggerEnd)
    local q5082 = ds.quests[5082] -- Threat of the Winterfall (0-indexed CBOR array)
    local q8461 = ds.quests[8461] -- Deadwood of the North (0-indexed CBOR array)
    assertTrue(q4842 and q4842.ob and #q4842.ob >= 1 and q4842.ob[1].l and #q4842.ob[1].l >= 1,
        "Strange Sources (4842) must have triggerEnd explore objective coordinates")
    assertEq(q4842.ob[1].l[1].m, 1452, "Strange Sources must be mapped to Winterspring (1452)")
    assertTrue(q5082 and q5082.ob and #q5082.ob >= 3 and q5082.ob[1].l and #q5082.ob[1].l >= 1,
        "Threat of the Winterfall (5082) must have all 3 kill objective coordinates")
    assertTrue(q8461 and q8461.ob and #q8461.ob >= 3 and q8461.ob[1].l and #q8461.ob[1].l >= 1,
        "Deadwood of the North (8461) must have all 3 kill objective coordinates")

    -- Simulate player in Moonglade (51.68, 35.22) with Strange Sources (4842) & Threat of the Winterfall (5082) active
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1450, instanceID = 1, x = 51.68, y = 35.22, mapX = 51.68, mapY = 35.22 },
        questLogCap = 40,
        questLogCount = 12,
        freeLogSlots = 28,
        knownFlightNodes = { [49] = true, [52] = true }, -- Moonglade + Everlook known
        activeQuests = {
            [4842] = { questID = 4842, title = "Strange Sources", isComplete = false, objectives = { { text = "Discover Darkwhisper Gorge", finished = false } } },
            [5082] = {
                questID = 5082,
                title = "Threat of the Winterfall",
                isComplete = false,
                objectives = {
                    { text = "0/8 Winterfall Pathfinder slain", finished = false },
                    { text = "0/8 Winterfall Den Watcher slain", finished = false },
                    { text = "0/8 Winterfall Totemic slain", finished = false },
                },
            },
        },
        completedQuests = {},
        reputations = {},
    }

    local records = CR.Providers.Registry:CollectQuests(snapshot, { zones = { 1450, 1452 } })
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local obj1 = graph.nodes["obj:4842:1"]
    assertTrue(obj1 and obj1.locations and #obj1.locations >= 1, "obj:4842:1 must carry triggerEnd coordinates")

    local journey = CR.Navigation.TravelOracle:PlanJourney(snapshot.position, obj1.locations[1], snapshot)
    assertTrue(journey and #journey.legs >= 2, "Moonglade -> Winterspring must produce multi-leg travel")
    local leg1, idx1 = CR.Navigation.TravelOracle:GetActiveLeg(journey, snapshot.position, snapshot)
    assertEq(idx1, 1, "First active leg in Nighthaven must steer to Moonglade Flight Master")
    assertTrue(leg1.to and leg1.to.uiMapID == 1450, "Leg 1 target must be in Moonglade (1450)")
    assertEq(journey.legs[2].kind, "taxi", "Leg 2 must be taxi flight to Everlook, Winterspring")
    assertEq(journey.legs[2].destNode.nodeID, 52, "Taxi destination must be Everlook (52)")

    -- Once at Moonglade FP (47.9, 67.1), GetActiveLeg advances directly to taxi Leg 2
    local atFPPos = { uiMapID = 1450, instanceID = 1, x = 7454.82, y = -2491.60, mapX = 47.9, mapY = 67.1 }
    local leg2, idx2 = CR.Navigation.TravelOracle:GetActiveLeg(journey, atFPPos, snapshot)
    assertEq(idx2, 2, "Arrival at FP must advance active leg to taxi")
    assertEq(leg2.kind, "taxi")

    -- TrackerDock preview puts remaining flight leg next & collapses 5082's 3 objectives into 1 summary line
    local mockPlan = {
        graph = graph,
        orderedNodes = {
            obj1,
            graph.nodes["obj:5082:1"],
            graph.nodes["obj:5082:2"],
            graph.nodes["obj:5082:3"],
            graph.nodes["turnin:5082"],
        },
    }
    local preview = CR.UI.TrackerDock:BuildPreviewLines(mockPlan, journey, 1, 4)
    assertTrue(preview[1]:find("Fly from", 1, true) ~= nil, "Preview line 2 must be the flight leg, got: " .. tostring(preview[1]))
    assertTrue(preview[2]:find("Strange Sources", 1, true) ~= nil, "Preview line 3 must be Strange Sources, got: " .. tostring(preview[2]))
    assertTrue(preview[3]:find("Threat of the Winterfall", 1, true) ~= nil and preview[3]:find("(3 objectives)", 1, true) ~= nil,
        "Preview line 4 must collapse Threat of the Winterfall's 3 objectives into 1 line, got: " .. tostring(preview[3]))
    assertTrue(preview[4] and preview[4]:find("Turn in:", 1, true) ~= nil,
        "Preview line 5 must advance to Turn in instead of repeating Threat of the Winterfall, got: " .. tostring(preview[4]))
end

print("[Test 17] Interior dungeon detection (Haze of Evil), outdoor leveling, Recommended Dungeon banner, & click-to-route")
do
    local ds = CR.PrebuiltGraphs.forever
    assertEq(ds.quests[4143].d, true, "Haze of Evil (4143) must be classified as dungeon quest via ST interior spawns")
    assertEq(ds.quests[4143].di, 1477, "Haze of Evil (4143) must map to Sunken Temple (1477)")
    assertEq(ds.quests[9053].d, true, "A Better Ingredient (9053) must be classified as dungeon quest via ST interior spawns")
    assertEq(ds.quests[9053].di, 1477, "A Better Ingredient (9053) must map to Sunken Temple (1477)")

    local snapshot = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1440, instanceID = 1, x = 34.49, y = 48.02, mapX = 34.49, mapY = 48.02 },
        questLogCap = 40,
        questLogCount = 12,
        freeLogSlots = 28,
        knownFlightNodes = { [28] = true, [52] = true, [49] = true },
        activeQuests = {
            [4143] = { questID = 4143, title = "Haze of Evil", isComplete = false, objectives = { { text = "0/5 Atal'ai Haze", finished = false } } },
            [9053] = { questID = 9053, title = "A Better Ingredient", isComplete = false, objectives = { { text = "0/1 Putrid Vine", finished = false } } },
            [3909] = { questID = 3909, title = "The Videre Elixir", isComplete = true, objectives = {} },
            [5082] = { questID = 5082, title = "Threat of the Winterfall", isComplete = false, objectives = { { text = "0/8 Winterfall Pathfinder slain", finished = false } } },
            [4842] = { questID = 4842, title = "Strange Sources", isComplete = false, objectives = { { text = "Discover Darkwhisper Gorge", finished = false } } },
        },
        completedQuests = {},
        reputations = {},
    }

    local records = CR.Providers.Registry:CollectQuests(snapshot, { zones = { 1440, 1448, 1452 } })
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)

    -- Ensure Auto: Leveling keeps strictly to locatable outdoor quests/turnins (no Haze of Evil / Putrid Vine!)
    local plan = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()
    assertTrue(plan and #plan.orderedNodes > 0, "Auto Leveling must produce outdoor steps")
    assertNotContainsNode(plan.orderedNodes, "obj:4143:1", "Auto Leveling must exclude Haze of Evil dungeon objective")
    assertNotContainsNode(plan.orderedNodes, "obj:9053:1", "Auto Leveling must exclude A Better Ingredient dungeon objective")
    assertTrue(plan.orderedNodes[1].locations and #plan.orderedNodes[1].locations >= 1,
        "First Auto Leveling step must have coordinates so Arrow & MapLines stay visible")

    -- Recommended Dungeon banner surfaces Sunken Temple separately and switches into Dungeon Prep when clicked
    CR.Config:Init()
    CR.Config:Set("mode", "auto")
    CR.Config:Set("showDungeonBanner", true)
    CR.UI.DungeonRecommendBar._dismissed = false
    local rec = CR.UI.DungeonRecommendBar:GetRecommendedDungeon(snapshot, graph)
    assertTrue(rec ~= nil and rec.id == 1477, "Recommended Dungeon must highlight Sunken Temple (1477) with active ST quests")
    assertTrue((rec.activeCount or 0) >= 2, "Recommended Sunken Temple must report >=2 active quests")

    CR.UI.DungeonRecommendBar:ActivateRecommended(rec)
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Clicking Recommended Dungeon must enter dungeon_prep mode")
    assertEq(CR.Config:Get("selectedDungeonID"), 1477, "Clicking Recommended Dungeon must select Sunken Temple (1477)")

    -- Objective tracker click-to-route & Return to Auto toggle (suppress internal super-track echo)
    CR:ReturnToAutoMode()
    assertEq(CR.Config:Get("mode"), "auto", "ReturnToAutoMode must restore auto mode")
    local savedGT = _G.GetTime
    _G.GetTime = function() return 5000 end
    CR.Automation.RouteQuestTracker:SyncWatches(plan, snapshot) -- internal super-track sets echo guard until 5000.5
    local autoSuper = CR.Automation.RouteQuestTracker._lastAutoSuperTrackID
    if autoSuper then
        assertEq(CR.Automation.RouteQuestTracker:OnUserQuestClicked(autoSuper), false,
            "Internal super-track echo within 0.5s must not trigger manual Target Mode")
        assertEq(CR.Config:Get("mode"), "auto", "Mode must stay auto after internal SyncWatches super-track")
    end
    _G.GetTime = function() return 5005 end
    assertEq(CR.Automation.RouteQuestTracker:OnUserQuestClicked(5082), true,
        "Clicking quest 5082 in objective tracker must activate Target route")
    assertEq(CR.Config:Get("mode"), "target", "User click must switch mode to target")
    assertEq(CR.Config:GetTargetQuests()[1], 5082, "Target quest must be clicked quest 5082")

    CR:ReturnToAutoMode()
    assertEq(CR.Config:Get("mode"), "auto", "ReturnToAutoMode must restore auto mode after manual click")
    assertEq(#CR.Config:GetTargetQuests(), 0, "ReturnToAutoMode must clear manual targets")
    _G.GetTime = savedGT
end

print("[Test 18] Smart TerrainPathfinder, cross-zone Pickup clipping, APR green circle marker & Arrow road lookahead")
do
    local tp = CR.Navigation.TerrainPathfinder
    local ml = CR.Navigation.MapLines
    local arr = CR.Navigation.Arrow
    assertTrue(tp ~= nil, "TerrainPathfinder module must exist")

    -- Clean fallback when LibAPRNavigation-1.0 is absent
    local savedLibStub = _G.LibStub
    _G.LibStub = nil
    assertEq(tp:IsAvailable(1), false, "IsAvailable must be false when LibStub/LibAPRNavigation-1.0 is absent")
    local noNav = tp:RequestPath({ instanceID = 1, x = 5000, y = -1000 }, { instanceID = 1, x = 5300, y = -1000 }, {})
    assertEq(noNav, false, "RequestPath must return false gracefully without LibAPRNavigation-1.0")

    -- Mock LibAPRNavigation-1.0.ForeverNavigation with 2-slice coroutine yield + curved road path
    local routeCalls = 0
    local capturedOpts = nil
    local mockLib = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to, opts, work)
                routeCalls = routeCalls + 1
                capturedOpts = opts
                if opts and opts.preview then
                    opts.preview({
                        state = "partial",
                        path = {
                            { x = from.x, y = from.y, z = 10 },
                            { x = from.x + 120, y = from.y + 80, z = 12 },
                        },
                    })
                end
                coroutine.yield() -- simulate multi-frame step
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 10 },
                        { x = from.x + 120, y = from.y + 80, z = 12 },
                        { x = from.x + 240, y = from.y + 110, z = 15 },
                        { x = to.x, y = to.y, z = 14 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib end
        return nil
    end

    assertEq(tp:IsAvailable(1), true, "IsAvailable must report true when ForeverNavigation.HasMap(1) is true")
    tp:ClearCache()
    tp:Cancel()

    local previewPts, finalPts = nil, nil
    local snap = { faction = "Alliance", level = 54, onTaxi = false }
    local started = tp:RequestPath(
        { instanceID = 1, x = 6000, y = -2000 },
        { instanceID = 1, x = 6360, y = -2000 },
        snap,
        { inQuestArea = false },
        function(pts, isFinal)
            if isFinal then finalPts = pts else previewPts = pts end
        end
    )
    assertEq(started, true, "RequestPath must start async coroutine job")
    assertTrue(previewPts ~= nil and #previewPts >= 2, "Preview callback must receive initial smart road prefix on frame 0")
    assertEq(capturedOpts.style, "balanced", "Travel outside quest area must use balanced road/mob-avoidance style")
    assertEq(capturedOpts.profile, "Alliance", "Travel must pass player faction for hostile camp avoidance")

    -- Step second slice to finish coroutine
    local stillRunning = tp:StepActiveJob(5)
    assertEq(stillRunning, false, "Second StepActiveJob must finish yielded route coroutine")
    assertTrue(finalPts ~= nil and #finalPts >= 4, "Final callback must receive multi-point curved terrain path")
    assertEq(routeCalls, 1)

    -- Within 45y of path: must reuse activePath without calling Route again
    local callsBeforeReuse = routeCalls
    tp:RequestPath(
        { instanceID = 1, x = 6130, y = -1915 },
        { instanceID = 1, x = 6360, y = -2000 },
        snap,
        { inQuestArea = false },
        function() end
    )
    assertEq(routeCalls, callsBeforeReuse, "Player within 45y of active path must NOT trigger recompute")

    -- On taxi lock: must keep active path even if drifted
    tp:RequestPath(
        { instanceID = 1, x = 6000, y = -1700 },
        { instanceID = 1, x = 6360, y = -2000 },
        { faction = "Alliance", level = 54, onTaxi = true },
        { inQuestArea = false },
        function() end
    )
    assertEq(routeCalls, callsBeforeReuse, "Active taxi flight must never recompute path")

    -- Drifted > 45y off path on foot: CheckOffPath triggers replan
    local replanStarted = tp:CheckOffPath({ instanceID = 1, x = 6120, y = -1600 }, snap, function() end)
    assertEq(replanStarted, true, "Drifting > 45y off path must trigger CheckOffPath replan")
    tp:StepActiveJob(5)
    assertEq(routeCalls, callsBeforeReuse + 1, "Off-path replan must invoke engine.Route once")

    -- Liang-Barsky rect clipping for cross-zone pickup paths & minimap circle clipping
    local cax, cay, cbx, cby = ml:ClipSegmentRect(0.5, 0.5, 1.5, 0.5)
    assertEq(cax, 0.5)
    assertEq(cay, 0.5)
    assertEq(cbx, 1.0, "Cross-zone pickup segment exiting right edge must clip cleanly at x=1.0")
    assertEq(cby, 0.5)
    local outX = ml:ClipSegmentRect(1.2, 0.2, 1.8, 0.8)
    assertEq(outX, nil, "Segment wholly outside zone rect must cull")

    local max, may, mbx, mby = ml:ClipSegmentCircle(0, 0, 2, 0, 0.94)
    assertEq(max, 0)
    assertTrue(math.abs(mbx - 0.94) < 1e-6 and math.abs(mby) < 1e-6, "Minimap segment must clip at 0.94 rim")

    -- APR green circle marker state
    local targetLoc = { uiMapID = 1448, instanceID = 1, x = 50.93, y = 85.01, coordSpace = "map" }
    ml:SetTargetMarker({ pos = targetLoc, title = "Pick up: Test", subtitle = "NPC", badge = "1" })
    assertTrue(ml.targetMarker ~= nil and ml.targetMarker.badge == "1", "MapLines must store green circle marker state")
    assertTrue(ml.MARKER_TEXTURE:find("Icon.tga", 1, true) ~= nil, "Marker texture must point to Assets\\Icon.tga")

    -- Arrow UpdatePolyline steers along curved road instead of straight line
    arr:SetTarget({ pos = finalPts[#finalPts], polyline = { finalPts[1], finalPts[#finalPts] }, title = "Road Test" })
    arr:UpdatePolyline(finalPts)
    local aim = arr:ResolveLookaheadTarget(arr.target.polyline, finalPts[1], 25)
    assertTrue(aim ~= nil and aim.y > -2000, "Arrow UpdatePolyline must steer along curved road Y bend (> -2000), got y=" .. tostring(aim and aim.y))

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    _G.LibStub = savedLibStub
end

print("[Test 19] Direct-turnin quests (Feathers for Grazle 8466) gather items BEFORE visiting NPC")
do
    local ds = CR.PrebuiltGraphs.forever
    assertEq(ds.quests[8466].dt, true, "Feathers for Grazle (8466) must be tagged isDirectTurnin (dt=true)")
    assertEq(ds.quests[8466].ob[1].i, 21377, "Feathers for Grazle (8466) objective 1 must reference item 21377")

    local baseSnap = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1448, instanceID = 1, x = 50.0, y = 80.0, mapX = 50.0, mapY = 80.0 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {},
        completedQuests = { [8460] = true }, -- Timbermaw Ally prerequisite completed
        reputations = { [576] = -1000 }, -- Hostile with Timbermaw Hold -> unlocks 8466 rep turn-in
        bagItems = { [21377] = 0 },
    }
    -- Include 1150 (Timbermaw-gated quest) so rep gate 576 unlocks 8466 in LiveCollapse
    local records = CR.Providers.Registry:CollectQuests(baseSnap, { fullGraph = false, zones = { 1448, 1452 }, questIDs = { 8466 } })
    assertEq(records[8466].isDirectTurnin, true, "PrebuiltGraphProvider must preserve isDirectTurnin")
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)

    -- Scenario A: 0 feathers in bags -> pickup:8466 skipped ("done"), obj:8466:1 ready BEFORE turnin:8466
    local colEmpty = CR.Graph.LiveCollapse:Collapse(graph, baseSnap, { targetSet = { [8466] = true } })
    assertEq(colEmpty.nodeStates["pickup:8466"].status, "done", "Direct-turnin must skip pickup:8466")
    assertEq(colEmpty.nodeStates["obj:8466:1"].status, "ready", "With 0 feathers, obj:8466:1 must be ready")
    assertEq(colEmpty.nodeStates["turnin:8466"].status, "pending", "With 0 feathers, turnin:8466 must be pending")

    local clustersEmpty = CR.Graph.SpatialCluster:Build(colEmpty, true)
    local planEmpty = CR.Solver.RouteSolver:CreateSolveJob(colEmpty, clustersEmpty, baseSnap, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 8466 },
    }):RunToCompletion()
    assertNotContainsNode(planEmpty.orderedNodes, "pickup:8466", "Plan must never show Pick up: Feathers for Grazle")
    local idxMap = {}
    for idx, n in ipairs(planEmpty.orderedNodes) do idxMap[n.id] = idx end
    assertTrue(idxMap["obj:8466:1"] and idxMap["turnin:8466"] and idxMap["obj:8466:1"] < idxMap["turnin:8466"],
        "Direct-turnin must route to gather feathers BEFORE visiting Grazle")

    local lineEmpty = CR.UI.TrackerDock:FormatNodeLine(planEmpty.orderedNodes[1], graph, baseSnap)
    assertTrue(lineEmpty:find("0/5", 1, true) ~= nil and lineEmpty:find("Collect", 1, true) ~= nil,
        "Tracker line must instruct player to collect feathers (0/5), got: " .. tostring(lineEmpty))

    -- Scenario B: 5 feathers in bags -> obj:8466:1 done, turnin:8466 immediately first step!
    baseSnap.bagItems[21377] = 5
    local colFull = CR.Graph.LiveCollapse:Collapse(graph, baseSnap, { targetSet = { [8466] = true } })
    assertEq(colFull.nodeStates["obj:8466:1"].status, "done", "With 5/5 feathers, obj:8466:1 must be done")
    assertEq(colFull.nodeStates["turnin:8466"].status, "ready", "With 5/5 feathers, turnin:8466 must be ready")
    local clustersFull = CR.Graph.SpatialCluster:Build(colFull, false)
    local planFull = CR.Solver.RouteSolver:CreateSolveJob(colFull, clustersFull, baseSnap, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 8466 },
    }):RunToCompletion()
    assertEq(planFull.orderedNodes[1].id, "turnin:8466", "With 5/5 feathers in bags, Turn in: Feathers for Grazle must be first step")
end

print("[Test 20] Manual quest click stays pinned despite passive super-track changes or nearby quests")
do
    local savedGT = _G.GetTime
    local savedCSuper = _G.C_SuperTrack
    local currentSuper = 5082
    _G.GetTime = function() return 9000 end
    _G.C_SuperTrack = {
        GetSuperTrackedQuestID = function() return currentSuper end,
        SetSuperTrackedQuestID = function(qID) currentSuper = qID end,
    }
    -- Prevent real Solve from overwriting active test snapshot if C_Timer isn't present (it triggers via RunSolveNow)
    CR.Config:Init()
    CR.Config:Set("targetSubMode", "recommended")

    local snap = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1452, instanceID = 1, x = 67.0, y = 36.0, mapX = 67.0, mapY = 36.0 },
        questLogCap = 40,
        questLogCount = 10,
        freeLogSlots = 30,
        activeQuests = {
            [5082] = { questID = 5082, title = "Threat of the Winterfall", isComplete = false, objectives = { { text = "0/8 Winterfall", finished = false } } },
            [4842] = { questID = 4842, title = "Strange Sources", isComplete = false, objectives = { { text = "Discover Darkwhisper Gorge", finished = false } } },
        },
        completedQuests = {},
        reputations = {},
    }
    -- Temporarily mock QuestAPI:GetActiveQuests so RouteQuestTracker sees 5082 and 4842 as active
    local savedGetActive = CR.Compat.QuestAPI.GetActiveQuests
    CR.Compat.QuestAPI.GetActiveQuests = function() return snap.activeQuests, 2 end

    assertEq(CR.Automation.RouteQuestTracker:OnUserQuestClicked(5082), true, "Clicking quest 5082 must succeed")
    assertEq(CR.Config.charDb.manualPinnedQuestID, 5082, "manualPinnedQuestID must be set to 5082")

    local plan = CR:RunSolveNow({ zones = { 1452 } })
    -- Wait: RunSolveNow queries live CharacterAPI unless mocked or check SyncWatches + Solver directly:
    local recs = CR.Providers.Registry:CollectQuests(snap, { zones = { 1452 }, questIDs = { 5082 } })
    local gr = CR.Graph.QuestGraph:New():BuildFromRecords(recs)
    local col = CR.Graph.LiveCollapse:Collapse(gr, snap, { targetSet = { [5082] = true } })
    local clu = CR.Graph.SpatialCluster:Build(col, true)
    local pinnedPlan = CR.Solver.RouteSolver:CreateSolveJob(col, clu, snap, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 5082 },
    }):RunToCompletion()
    assertTrue(pinnedPlan and #pinnedPlan.orderedNodes > 0, "Pinned quest 5082 plan must have nodes")
    for _, n in ipairs(pinnedPlan.orderedNodes) do
        assertEq(n.questID, 5082, "Pinned target plan must not weave unrelated quest " .. tostring(n.questID))
    end

    -- SyncWatches must super-track 5082 (not 4842)
    currentSuper = 4842
    CR.Automation.RouteQuestTracker:SyncWatches(pinnedPlan, snap)
    assertEq(currentSuper, 5082, "SyncWatches must keep super-track pinned on 5082")

    -- Simulate passive SUPER_TRACKING_CHANGED to 4842 several seconds later
    _G.GetTime = function() return 9010 end
    currentSuper = 4842
    local switched = CR.Automation.RouteQuestTracker:OnSuperTrackingChanged()
    assertEq(switched, false, "Passive SUPER_TRACKING_CHANGED to 4842 must NOT unpin manually selected quest 5082")
    assertEq(CR.Config.charDb.manualPinnedQuestID, 5082, "manualPinnedQuestID must stay 5082")
    assertEq(CR.Config:GetTargetQuests()[1], 5082, "targetQuests must stay on 5082")

    -- Explicit click on 4842 switches pin to 4842; manual quests jump to top of objective tracker list
    local savedQL = _G.C_QuestLog
    local savedQOT = _G.QuestObjectiveTracker
    local trackerParent = { name = "MockTrackerTop" }
    local blocks = {}
    local watchOrder = { 901, 5082, 4842 }
    for _, qid in ipairs(watchOrder) do
        blocks[qid] = {
            points = {},
            GetParent = function() return trackerParent end,
            ClearAllPoints = function(self) self.points = {} end,
            SetPoint = function(self, pt, rel, relPt, x, y)
                self.points[#self.points + 1] = { pt = pt, rel = rel, relPt = relPt, x = x, y = y }
            end,
        }
    end
    _G.C_QuestLog = {
        AddQuestWatch = function() end,
        GetNumQuestWatches = function() return #watchOrder end,
        GetQuestIDForQuestWatchIndex = function(i) return watchOrder[i] end,
        GetLogIndexForQuestID = function(qid) return qid end,
        GetInfo = function() return { level = 55 } end,
    }
    _G.QuestObjectiveTracker = {
        GetExistingBlock = function(_, qid) return blocks[qid] end,
    }
    CR.Automation.RouteQuestTracker.routeOrder = { [901] = 1, [4842] = 2, [5082] = 99 }
    CR.Automation.RouteQuestTracker:SortQuestBlocks()
    assertEq(blocks[5082].points[3].rel, trackerParent,
        "Pinned quest 5082 must be brought to the top of the objective tracker above route rank #1 quest 901")

    assertEq(CR.Automation.RouteQuestTracker:OnUserQuestClicked(4842), true, "Explicit click on 4842 must switch pin")
    assertEq(CR.Config.charDb.manualPinnedQuestID, 4842, "manualPinnedQuestID must update to 4842 on explicit click")
    CR.Automation.RouteQuestTracker:SortQuestBlocks()
    assertEq(blocks[4842].points[3].rel, trackerParent,
        "Newly clicked manual quest 4842 must immediately become top block in objective tracker")

    CR:ReturnToAutoMode()
    assertEq(CR.Config.charDb.manualPinnedQuestID, nil, "ReturnToAutoMode must clear manualPinnedQuestID")

    _G.C_QuestLog = savedQL
    _G.QuestObjectiveTracker = savedQOT
    CR.Compat.QuestAPI.GetActiveQuests = savedGetActive
    _G.GetTime = savedGT
    _G.C_SuperTrack = savedCSuper
end

print("[Test 21] Merge co-located multi-kill quest objectives (Deadwood of the North vs Threat of the Winterfall)")
do
    -- 1. Deadwood of the North (8461): all 3 mob types in northern Felwood (~55y apart) merge into 1 objective step
    local snapFelwood = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1448, instanceID = 1, x = 60.0, y = 10.0, mapX = 60.0, mapY = 10.0 },
        questLogCap = 40,
        questLogCount = 5,
        freeLogSlots = 35,
        activeQuests = {
            [8461] = {
                questID = 8461,
                title = "Deadwood of the North",
                isComplete = false,
                objectives = {
                    { text = "0/6 Deadwood Den Watcher slain", finished = false },
                    { text = "0/6 Deadwood Avenger slain", finished = false },
                    { text = "0/6 Deadwood Shaman slain", finished = false },
                },
            },
        },
        completedQuests = {},
        reputations = {},
    }
    local recsF = CR.Providers.Registry:CollectQuests(snapFelwood, { zones = { 1448 }, questIDs = { 8461 } })
    local grF = CR.Graph.QuestGraph:New():BuildFromRecords(recsF)
    local colF = CR.Graph.LiveCollapse:Collapse(grF, snapFelwood, { targetSet = { [8461] = true } })
    local cluF = CR.Graph.SpatialCluster:Build(colF, true)
    local planF = CR.Solver.RouteSolver:CreateSolveJob(colF, cluF, snapFelwood, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 8461 },
    }):RunToCompletion()

    local objNodesF = {}
    for _, n in ipairs(planF.orderedNodes) do
        if n.questID == 8461 and n.kind == "objective" then
            objNodesF[#objNodesF + 1] = n
        end
    end
    assertEq(#objNodesF, 1, "Deadwood of the North (8461) must merge all 3 co-located kill types into 1 step")
    assertEq(#objNodesF[1].objectiveIndices, 3, "Merged Deadwood step must track all 3 objective indices")
    assertEq(#objNodesF[1].locations, 3, "Merged Deadwood step must combine all 3 camp spawn locations")

    local detailsF = CR.UI.TrackerDock:ResolveLocationDetails(objNodesF[1], grF, snapFelwood)
    assertTrue(detailsF ~= nil and detailsF:find("Area:", 1, true) ~= nil,
        "Merged Deadwood details must show Area location cleanly, got: " .. tostring(detailsF))
    assertTrue(detailsF:find("Den Watcher", 1, true) == nil and detailsF:find("Avenger", 1, true) == nil and detailsF:find("Shaman", 1, true) == nil,
        "TrackerDock details must omit duplicate objective progress counters, got: " .. tostring(detailsF))

    -- 2. Threat of the Winterfall (5082): west camp (Pathfinders+Totemics, 33y) merge; east camp (Den Watchers, ~860y) stays separate
    local snapWS = {
        flavor = "forever",
        level = 56,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1452, instanceID = 1, x = 35.0, y = 40.0, mapX = 35.0, mapY = 40.0 },
        questLogCap = 40,
        questLogCount = 5,
        freeLogSlots = 35,
        activeQuests = {
            [5082] = {
                questID = 5082,
                title = "Threat of the Winterfall",
                isComplete = false,
                objectives = {
                    { text = "0/8 Winterfall Pathfinder slain", finished = false },
                    { text = "0/8 Winterfall Den Watcher slain", finished = false },
                    { text = "0/8 Winterfall Totemic slain", finished = false },
                },
            },
        },
        completedQuests = {},
        reputations = {},
    }
    local recsW = CR.Providers.Registry:CollectQuests(snapWS, { zones = { 1452 }, questIDs = { 5082 } })
    local grW = CR.Graph.QuestGraph:New():BuildFromRecords(recsW)
    local colW = CR.Graph.LiveCollapse:Collapse(grW, snapWS, { targetSet = { [5082] = true } })
    local cluW = CR.Graph.SpatialCluster:Build(colW, true)
    local planW = CR.Solver.RouteSolver:CreateSolveJob(colW, cluW, snapWS, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 5082 },
    }):RunToCompletion()

    local objNodesW = {}
    for _, n in ipairs(planW.orderedNodes) do
        if n.questID == 5082 and n.kind == "objective" then
            objNodesW[#objNodesW + 1] = n
        end
    end
    assertEq(#objNodesW, 2, "Threat of the Winterfall (5082) must produce 2 steps (merged West camp + separate East camp)")
    local sizes = {}
    for i, n in ipairs(objNodesW) do sizes[i] = #n.objectiveIndices end
    table.sort(sizes)
    assertEq(sizes[1], 1, "East Winterfall camp (Den Watchers) must stay 1 objective")
    assertEq(sizes[2], 2, "West Winterfall camp (Pathfinders + Totemics) must merge into 2 objectives")
end

print("[Test 22] Secret-number safety in Arrow/CharacterAPI and WorldMap + Shift+M MapLines rendering")
do
    -- 1. Secret-number safety in Arrow:GetEffectiveSpeedYPS and CharacterAPI:GetPosition
    local savedIsSecret = _G.issecretvalue
    local savedGetUnitSpeed = _G.GetUnitSpeed
    local savedUnitPosition = _G.UnitPosition
    local savedCMap = _G.C_Map
    local savedLastSafe = CR.Compat.CharacterAPI._lastSafePos

    local SECRET_SENTINEL = 42.4242
    _G.issecretvalue = function(v) return v == SECRET_SENTINEL end
    _G.GetUnitSpeed = function() return SECRET_SENTINEL, SECRET_SENTINEL, SECRET_SENTINEL, SECRET_SENTINEL end
    local spd = CR.Navigation.Arrow:GetEffectiveSpeedYPS("walk")
    assertEq(spd, 11.2, "Arrow:GetEffectiveSpeedYPS must fall back to 11.2 when GetUnitSpeed returns secret numbers")

    CR.Compat.CharacterAPI._lastSafePos = nil
    _G.UnitPosition = function() return SECRET_SENTINEL, SECRET_SENTINEL, 0, SECRET_SENTINEL end
    _G.C_Map = {
        GetBestMapForUnit = function() return SECRET_SENTINEL end,
    }
    local secPos = CR.Compat.CharacterAPI:GetPosition()
    assertEq(secPos, nil, "CharacterAPI:GetPosition must return nil (not 0,0) when all coords are secret and no prior safe pos exists")

    _G.issecretvalue = savedIsSecret
    _G.GetUnitSpeed = savedGetUnitSpeed
    _G.UnitPosition = savedUnitPosition
    _G.C_Map = savedCMap
    CR.Compat.CharacterAPI._lastSafePos = savedLastSafe

    -- 2. WorldMapFrame & BattlefieldMapFrame (Shift+M) MapLines rendering + Clear
    local savedWM = _G.WorldMapFrame
    local savedBFM = _G.BattlefieldMapFrame
    local savedCF = _G.CreateFrame
    local savedUIParent = _G.UIParent
    local savedWorldLine = CR.Navigation.MapLines.worldLineFrame
    local savedWorldMarker = CR.Navigation.MapLines.worldMarker
    local savedWorldPool = CR.Navigation.MapLines.worldPool
    local savedBfmLine = CR.Navigation.MapLines.battlefieldLineFrame
    local savedBfmMarker = CR.Navigation.MapLines.battlefieldMarker
    local savedBfmPool = CR.Navigation.MapLines.battlefieldPool

    local function MakeMockRegion()
        local r = { shown = false }
        function r:Show() self.shown = true end
        function r:Hide() self.shown = false end
        function r:IsShown() return self.shown end
        function r:SetAllPoints() end
        function r:ClearAllPoints() end
        function r:SetPoint() end
        function r:SetSize() end
        function r:SetTexture() end
        function r:SetColorTexture() end
        function r:SetVertexColor() end
        function r:SetSnapToPixelGrid() end
        function r:SetTexelSnappingBias() end
        function r:SetThickness() end
        function r:SetStartPoint() end
        function r:SetEndPoint() end
        function r:SetTextColor() end
        function r:SetText() end
        return r
    end

    local function MakeMockFrame(kind, parent)
        local f = { kind = kind, parent = parent, level = 1, shown = false }
        function f:GetParent() return self.parent end
        function f:SetParent(p) self.parent = p end
        function f:SetAllPoints() end
        function f:ClearAllPoints() end
        function f:SetPoint() end
        function f:SetSize() end
        function f:EnableMouse() end
        function f:SetScript() end
        function f:SetFrameLevel(l) self.level = l end
        function f:GetFrameLevel() return self.level end
        function f:Show() self.shown = true end
        function f:Hide() self.shown = false end
        function f:IsShown() return self.shown end
        function f:CreateLine() return MakeMockRegion() end
        function f:CreateTexture() return MakeMockRegion() end
        function f:CreateFontString() return MakeMockRegion() end
        return f
    end

    local function MakeMockMap(w, h)
        local canvas = {
            GetWidth = function() return w end,
            GetHeight = function() return h end,
            GetFrameLevel = function() return 10 end,
            GetEffectiveScale = function() return 1 end,
        }
        return {
            IsShown = function() return true end,
            GetMapID = function() return 1448 end,
            GetCanvas = function() return canvas end,
            GetCanvasScale = function() return 1 end,
        }
    end

    _G.UIParent = { GetEffectiveScale = function() return 1 end }
    _G.CreateFrame = function(kind, _, parent) return MakeMockFrame(kind, parent) end
    _G.WorldMapFrame = MakeMockMap(1000, 668)
    _G.BattlefieldMapFrame = MakeMockMap(250, 250)

    local ML = CR.Navigation.MapLines
    ML.worldLineFrame, ML.worldMarker, ML.worldPool = nil, nil, {}
    ML.battlefieldLineFrame, ML.battlefieldMarker, ML.battlefieldPool = nil, nil, {}
    ML.minimapMarker = nil
    ML.minimapPool = {}

    _G.C_Map = { GetBestMapForUnit = function() return 1448 end }
    _G.UnitPosition = nil

    ML:SetRoute({
        { uiMapID = 1448, instanceID = 1, mapX = 40, mapY = 40, x = 40, y = 40, coordSpace = "map" },
        { uiMapID = 1448, instanceID = 1, mapX = 60, mapY = 55, x = 60, y = 55, coordSpace = "map" },
    }, false, true)
    ML:SetTargetMarker({
        pos = { uiMapID = 1448, instanceID = 1, mapX = 60, mapY = 55, x = 60, y = 55, coordSpace = "map" },
        title = "Go to Felwood",
        subtitle = "Objective",
        badge = "1",
    })

    assertTrue(#ML.worldPool >= 1 and ML.worldPool[1].line:IsShown(),
        "WorldMapFrame must render ChronoRoute route line segments")
    assertTrue(ML.worldMarker and ML.worldMarker:IsShown(),
        "WorldMapFrame must show ChronoRoute target marker")
    assertTrue(#ML.battlefieldPool >= 1 and ML.battlefieldPool[1].line:IsShown(),
        "BattlefieldMapFrame (Shift+M) must render ChronoRoute route line segments")
    assertTrue(ML.battlefieldMarker and ML.battlefieldMarker:IsShown(),
        "BattlefieldMapFrame (Shift+M) must show ChronoRoute target marker")
    assertTrue(ML.worldLineFrame and ML.worldLineFrame:GetFrameLevel() >= 2020,
        "WorldMap line frame must sit cleanly above base map tiles (>= 2020)")

    ML:Clear()
    assertTrue(not ML.worldPool[1].line:IsShown() and not ML.battlefieldPool[1].line:IsShown(),
        "MapLines:Clear must hide segments on both WorldMapFrame and BattlefieldMapFrame")
    assertTrue(not ML.worldMarker:IsShown() and not ML.battlefieldMarker:IsShown(),
        "MapLines:Clear must hide target markers on both WorldMapFrame and BattlefieldMapFrame")

    _G.WorldMapFrame = savedWM
    _G.BattlefieldMapFrame = savedBFM
    _G.CreateFrame = savedCF
    _G.UIParent = savedUIParent
    _G.C_Map = savedCMap
    _G.UnitPosition = savedUnitPosition
    ML.worldLineFrame, ML.worldMarker, ML.worldPool = savedWorldLine, savedWorldMarker, savedWorldPool
    ML.battlefieldLineFrame, ML.battlefieldMarker, ML.battlefieldPool = savedBfmLine, savedBfmMarker, savedBfmPool
end

print("[Test 23] Forward (skip) and Back (unskip) navigation, merged objective skips, auto-prune & TrackerDock buttons")
do
    CR.Config:ClearSkippedSteps()
    local snap = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1448, instanceID = 1, x = 61.5, y = 24.5, mapX = 61.5, mapY = 24.5 },
        questLogCap = 40,
        questLogCount = 6,
        freeLogSlots = 34,
        activeQuests = {
            [8461] = {
                questID = 8461,
                title = "Deadwood of the North",
                isComplete = false,
                objectives = {
                    { text = "0/6 Deadwood Den Watcher slain", finished = false },
                    { text = "0/6 Deadwood Avenger slain", finished = false },
                    { text = "0/6 Deadwood Shaman slain", finished = false },
                },
            },
        },
        completedQuests = {},
        reputations = {},
    }

    local recs = CR.Providers.Registry:CollectQuests(snap, { zones = { 1448, 1452 } })
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(recs)
    local col = CR.Graph.LiveCollapse:Collapse(graph, snap)
    local clu = CR.Graph.SpatialCluster:Build(col, false)
    local plan = CR.Solver.RouteSolver:CreateSolveJob(col, clu, snap, {
        mode = "auto",
        autoPreset = "leveling",
    }):RunToCompletion()

    assertTrue(plan and #plan.orderedNodes >= 2, "Felwood plan must have at least 2 steps")

    -- Find a pickup node to simulate missing quest-giver NPC (e.g. escort away)
    local pickupNode
    for _, n in ipairs(plan.orderedNodes) do
        if n.kind == "pickup" and n.questID then
            pickupNode = n
            break
        end
    end
    assertTrue(pickupNode ~= nil, "Felwood plan must contain an eligible pickup node")
    local skippedPickupQID = pickupNode.questID

    -- Make pickupNode step #1 and skip it via CR:SkipCurrentStep()
    local testNodes = { pickupNode }
    for _, n in ipairs(plan.orderedNodes) do
        if n ~= pickupNode then testNodes[#testNodes + 1] = n end
    end
    plan.orderedNodes = testNodes
    CR.currentPlan = plan
    CR.lastSnapshot = snap

    local skippedOk, skipEntry = CR:SkipCurrentStep()
    assertEq(skippedOk, true, "CR:SkipCurrentStep must succeed on active pickup step")
    assertEq(skipEntry.kind, "quest", "Skipping a pickup step must push a quest-level skip entry")
    assertEq(skipEntry.questID, skippedPickupQID, "Skip entry must record the pickup questID")
    assertTrue(#CR.Config:GetSkippedSteps() == 1, "Skip stack must contain 1 entry")
    assertTrue(not plan.orderedNodes[1] or plan.orderedNodes[1].questID ~= skippedPickupQID,
        "Immediate plan must remove skipped pickup quest")

    -- Re-collapse with skip lookup: skipped quest must stay pruned across live re-solves
    local sq, sn = CR.Config:GetSkippedLookup(snap.activeQuests)
    local colAfterSkip = CR.Graph.LiveCollapse:Collapse(graph, snap, { skippedQuests = sq, skippedNodes = sn })
    assertEq(colAfterSkip.prunedReasons[skippedPickupQID], "user_skipped",
        "Skipped pickup quest must be pruned by LiveCollapse with reason 'user_skipped'")

    -- If player accepts the skipped quest manually later, GetSkippedLookup ignores the skip & PruneResolvedSkips cleans it
    snap.activeQuests[skippedPickupQID] = { questID = skippedPickupQID, title = "Accepted Manually", isComplete = false, objectives = {} }
    local sqActive = CR.Config:GetSkippedLookup(snap.activeQuests)
    assertEq(sqActive[skippedPickupQID], nil, "Accepting a skipped quest must prevent GetSkippedLookup from suppressing it")
    CR.Config:PruneResolvedSkips(snap)
    assertEq(#CR.Config:GetSkippedSteps(), 0, "PruneResolvedSkips must drop quest skip once quest is active")
    snap.activeQuests[skippedPickupQID] = nil

    -- Restore via Back (UnskipLastStep): re-push then pop
    CR:SkipCurrentStep() -- skips next step, e.g. merged 8461 objective or pickup
    assertEq(#CR.Config:GetSkippedSteps(), 1, "Second skip must push onto stack")
    local unskipOk = CR:UnskipLastStep()
    assertEq(unskipOk, true, "CR:UnskipLastStep must restore last skipped step")
    assertEq(#CR.Config:GetSkippedSteps(), 0, "Stack must be empty after UnskipLastStep")

    -- Merged multi-objective skip test (8461 has 3 merged objectiveIndices)
    CR.currentPlan = {
        graph = graph,
        orderedNodes = {
            {
                id = "obj:8461:1",
                kind = "objective",
                questID = 8461,
                objectiveIndex = 1,
                objectiveIndices = { 1, 2, 3 },
                locations = {},
            },
            pickupNode,
        },
    }
    local okMerged, mergedEntry = CR:SkipCurrentStep()
    assertEq(okMerged, true, "Skipping merged objective step must succeed")
    assertEq(mergedEntry.kind, "node", "Skipping an objective step must push a node-level skip")
    assertEq(#mergedEntry.nodeIds, 3, "Merged objective skip must capture all 3 objective node IDs")
    local _, snMerged = CR.Config:GetSkippedLookup(snap.activeQuests)
    assertTrue(snMerged["obj:8461:1"] and snMerged["obj:8461:2"] and snMerged["obj:8461:3"],
        "All 3 merged objective IDs must be present in skippedNodes lookup")

    -- Re-collapse skips all 3 merged objective nodes of 8461 cleanly
    local colMerged = CR.Graph.LiveCollapse:Collapse(graph, snap, { skippedQuests = {}, skippedNodes = snMerged })
    assertEq(colMerged.nodeStates["obj:8461:1"].reason, "user_skipped")
    assertEq(colMerged.nodeStates["obj:8461:2"].reason, "user_skipped")
    assertEq(colMerged.nodeStates["obj:8461:3"].reason, "user_skipped")

    -- TrackerDock Refresh updates prevBtn & nextBtn enabled states
    local prevEnabled, nextEnabled = false, false
    local savedDockFrame = CR.UI.TrackerDock.frame
    CR.UI.TrackerDock.frame = {
        prevBtn = { SetEnabled = function(_, v) prevEnabled = v end },
        nextBtn = { SetEnabled = function(_, v) nextEnabled = v end },
        modeText = { SetText = function() end, GetStringHeight = function() return 12 end, ClearAllPoints = function() end, SetPoint = function() end },
        stepText = { SetText = function() end, Show = function() end, GetStringHeight = function() return 14 end },
        subText = { SetText = function() end, Show = function() end, GetStringHeight = function() return 14 end },
        warnText = { SetText = function() end, Hide = function() end },
        SetHeight = function() end,
        SetWidth = function() end,
        GetWidth = function() return 248 end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        Show = function() end,
    }
    local savedRelayout = CR.UI.TrackerDock.Relayout
    CR.UI.TrackerDock.Relayout = function() end
    CR.UI.TrackerDock:Refresh(CR.currentPlan)
    assertEq(prevEnabled, true, "Prev button must be enabled when skipped steps exist")
    assertEq(nextEnabled, true, "Next button must be enabled when at least 1 step exists")

    assertEq(CR:ClearSkippedSteps(), true, "ClearSkippedSteps must clear stack")
    CR.currentPlan.orderedNodes = {}
    CR.UI.TrackerDock:Refresh(CR.currentPlan)
    assertEq(prevEnabled, false, "Prev button must be disabled when skip stack is empty")
    assertEq(nextEnabled, false, "Next button must be disabled when no steps remain")

    CR.UI.TrackerDock.Relayout = savedRelayout
    CR.UI.TrackerDock.frame = savedDockFrame
    CR.Config:ClearSkippedSteps()
end

print("[Test 24] SkipCurrentStep immediately switches line/arrow/marker to next quest and rejects stale callbacks")
do
    local savedLibStub = _G.LibStub
    local ml = CR.Navigation.MapLines
    local arr = CR.Navigation.Arrow
    local tp = CR.Navigation.TerrainPathfinder

    local mockLib = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                -- Yield on Quest A (to.x < 6100), resolve immediately with road curve on Quest B (to.x >= 6100)
                if to.x < 6100 then
                    coroutine.yield()
                    return {
                        state = "ready",
                        path = {
                            { x = from.x, y = from.y, z = 10 },
                            { x = from.x + 40, y = from.y - 90, z = 10 },
                            { x = to.x, y = to.y, z = 10 },
                        },
                    }
                end
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 10 },
                        { x = from.x + 80, y = from.y + 120, z = 10 },
                        { x = to.x, y = to.y, z = 10 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib end
        return nil
    end

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    CR.Config:Init()
    CR.Config:ClearSkippedSteps()
    CR.EventBus._lastSteerKey = nil

    local graph = CR.Graph.QuestGraph:New()
    local qA = {
        questID = 99101,
        name = "Skipped First Quest",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 6020, y = -2000 } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 6020, y = -2000 } },
        objectives = {},
    }
    local qB = {
        questID = 99102,
        name = "Next Quest After Skip",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 6260, y = -1820 } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 6260, y = -1820 } },
        objectives = {},
    }
    graph:AddQuestRecord(qA)
    graph:AddQuestRecord(qB)

    local plan = {
        mode = "auto",
        preset = "leveling",
        graph = graph,
        orderedNodes = {
            graph.nodes["pickup:99101"],
            graph.nodes["pickup:99102"],
        },
    }
    local snap = {
        faction = "Alliance",
        level = 54,
        onTaxi = false,
        position = { uiMapID = 1448, instanceID = 1, x = 5900, y = -2000 },
        activeQuests = {},
    }

    CR.EventBus:DispatchPlan(plan, snap)
    assertTrue(tp.activeJob ~= nil, "Quest A must have an active yielded terrain job before skip")
    assertTrue(ml.targetMarker and ml.targetMarker.title:find("Skipped First Quest", 1, true) ~= nil,
        "Marker initially targets Quest A")

    -- Skip Quest A while its terrain job is still yielded
    local oldJob = tp.activeJob
    local okSkip = CR:SkipCurrentStep()
    assertEq(okSkip, true, "SkipCurrentStep must succeed")
    assertTrue(tp.activeJob == nil or tp.activeJob ~= oldJob, "Old Quest A terrain job must be cancelled on skip")
    assertTrue(ml.targetMarker and ml.targetMarker.title:find("Next Quest After Skip", 1, true) ~= nil,
        "After skip, green circle marker must point to Quest B, got: " .. tostring(ml.targetMarker and ml.targetMarker.title))
    assertTrue(arr.target and math.abs(arr.target.pos.x - 6260) < 1,
        "After skip, Arrow target must point to Quest B (x=6260), got x=" .. tostring(arr.target and arr.target.pos.x))
    assertEq(#ml.rawPoints, 3, "Quest B curved smart path must be active on MapLines immediately")
    assertTrue(ml.rawPoints[2].y > -2000, "Quest B curved path midpoint must reflect Quest B's road bend (+y)")

    -- Even if old Quest A callback is invoked stale, it must NOT overwrite Quest B
    if oldJob and oldJob.onReady then
        oldJob.onReady({ { instanceID = 1, x = 5900, y = -2000 }, { instanceID = 1, x = 6020, y = -2999 } }, true)
    end
    assertTrue(ml.rawPoints[#ml.rawPoints].x > 6200, "Stale Quest A callback must NEVER overwrite Quest B's MapLines")

    CR.Config:ClearSkippedSteps()
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    _G.LibStub = savedLibStub
end

print("[Test 25] Smart curved path persists across re-solves, 16y bucket drift, and retries after combat")
do
    local savedLibStub = _G.LibStub
    local ml = CR.Navigation.MapLines
    local arr = CR.Navigation.Arrow
    local tp = CR.Navigation.TerrainPathfinder

    local routeCalls = 0
    local combatLocked = false
    local mockLib = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                routeCalls = routeCalls + 1
                if combatLocked then
                    return { state = "unavailable", reason = "data" }
                end
                if to.x >= 6500 then
                    coroutine.yield() -- simulate multi-frame yield
                end
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 10 },
                        { x = from.x + 100, y = from.y + 150, z = 12 }, -- curved bend
                        { x = to.x, y = to.y, z = 12 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib end
        return nil
    end

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    CR.EventBus._lastSteerKey = nil

    local graph = CR.Graph.QuestGraph:New()
    graph:AddQuestRecord({
        questID = 99201,
        name = "Curved Road Persistence",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 6350, y = -2000 } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 6350, y = -2000 } },
        objectives = {},
    })
    graph:AddQuestRecord({
        questID = 99202,
        name = "Yielded Road Destination",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 6600, y = -2000 } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 6600, y = -2000 } },
        objectives = {},
    })

    local snap1 = {
        faction = "Alliance",
        level = 54,
        onTaxi = false,
        position = { uiMapID = 1448, instanceID = 1, x = 6000, y = -2000 },
        activeQuests = {},
    }
    local plan1 = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99201"] } }
    CR.EventBus:DispatchPlan(plan1, snap1)
    assertEq(#ml.rawPoints, 3, "Initial smart road path must have 3 curved vertices")
    assertEq(ml.rawPoints[2].y, -1850, "Curved road midpoint must reflect +150y bend")

    -- Re-dispatch a new plan table for SAME destination after moving 22y (> 16y bucket, < 45y off-path)
    local callsBefore = routeCalls
    local snapMoved = {
        faction = "Alliance",
        level = 54,
        onTaxi = false,
        position = { uiMapID = 1448, instanceID = 1, x = 6022, y = -1967 },
        activeQuests = {},
    }
    local plan2 = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99201"] } }
    CR.EventBus:DispatchPlan(plan2, snapMoved)
    assertEq(routeCalls, callsBefore, "Re-dispatch within 45y must reuse curved path without re-running A*")
    assertEq(#ml.rawPoints, 3, "Curved road path must NEVER revert to linear polyline on re-dispatch")
    assertEq(ml.rawPoints[2].y, -1850, "Curved midpoint must stay preserved after re-dispatch")

    -- Yielded A* job survives same-destination re-dispatch across 16y bucket move and updates new plan
    local planYield1 = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99202"] } }
    CR.EventBus:DispatchPlan(planYield1, snap1)
    local firstJob = tp.activeJob
    assertTrue(firstJob ~= nil, "Far destination must start yielded A* job")
    local planYield2 = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99202"] } }
    CR.EventBus:DispatchPlan(planYield2, snapMoved)
    assertEq(tp.activeJob, firstJob, "Same-destination re-dispatch across 16y bucket must reuse active A* job")
    tp:StepActiveJob(5)
    assertEq(#ml.rawPoints, 3, "Yielded A* completion must update MapLines even after CR.currentPlan changed to planYield2")
    assertEq(ml.rawPoints[2].y, -1850, "Yielded A* completion must apply curved bend to MapLines")

    -- Combat lockdown unavailable result automatically retries on OnCombatEnd
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    CR.EventBus._lastSteerKey = nil
    combatLocked = true
    local planCombat = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99201"] } }
    CR.EventBus:DispatchPlan(planCombat, snap1)
    assertTrue(tp._pendingCombatRetry ~= nil, "Unavailable result (combat lockdown) must queue pending combat retry")
    assertEq(#ml.rawPoints, 9, "While combat-blocked, smooth fallback placeholder renders")

    combatLocked = false
    CR.lastSnapshot = snap1
    local retried = tp:OnCombatEnd(snap1.position, snap1)
    assertEq(retried, true, "OnCombatEnd must trigger pending smart terrain retry")
    assertEq(#ml.rawPoints, 3, "OnCombatEnd must upgrade placeholder line back to smart curved road path")
    assertEq(ml.rawPoints[2].y, -1850)

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    CR.EventBus._lastSteerKey = nil
    _G.LibStub = savedLibStub
end

print("[Test 26] Moonglade Nighthaven Druid FP never hydrates as general FP or flies direct to Felwood")
do
    local net = CR.Navigation.TravelNetwork
    local oracle = CR.Navigation.TravelOracle
    local savedCTaxi = _G.C_TaxiMap
    local savedFaction = _G.UnitFactionGroup

    _G.UnitFactionGroup = function() return "Alliance" end
    _G.C_TaxiMap = {
        GetTaxiNodesForMap = function(mapID)
            local vec = function(x, y) return { GetXY = function() return x, y end } end
            return {
                { nodeID = 62, name = "Nighthaven, Moonglade", position = vec(0.441, 0.452), state = 1 },
                { nodeID = 49, name = "Moonglade", position = vec(0.479, 0.671), state = 1 },
                { nodeID = 65, name = "Talonbranch Glade, Felwood", position = vec(0.625, 0.242), state = 1 },
            }
        end,
    }

    CR.Config:Init()
    net:HydrateFromClient(1450)
    net:HydrateFromClient(1414)

    assertEq(net.FLIGHT_NODES[62], nil, "Nighthaven Druid FP (node 62) must NEVER be hydrated as a general flight node")

    local atNighthaven = { uiMapID = 1450, instanceID = 1, x = 7795.8, y = -2399.2, mapX = 44.1, mapY = 45.2 }
    local toFelwood = { uiMapID = 1448, instanceID = 1, x = 6204.06, y = -1951.39, mapX = 62.5, mapY = 24.2 }

    -- Case A: General Moonglade FP (49) & Talonbranch Glade (65) known -> must go to general Moonglade (49), then fly 49 -> 65
    local snapKnown = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 55,
        knownFlightNodes = { [49] = true, [65] = true },
    }
    local planKnown = oracle:PlanJourney(atNighthaven, toFelwood, snapKnown)
    local taxiLeg = nil
    for _, leg in ipairs(planKnown.legs or {}) do
        if leg.kind == "taxi" then
            taxiLeg = leg
            break
        end
    end
    assertTrue(taxiLeg ~= nil, "Must produce a taxi leg from Moonglade to Felwood")
    assertEq(taxiLeg.originNode.nodeID, 49, "Origin must be general Moonglade FP (49), never Nighthaven (62)")
    assertEq(taxiLeg.destNode.nodeID, 65, "Destination must be Talonbranch Glade (65)")

    -- Case B: General Moonglade FP (49) unknown -> must discover 49 and fly 49 -> 65 (never direct Nighthaven -> Felwood)
    local savedDBKnown = CR.Config.charDb.knownFlightNodes
    CR.Config.charDb.knownFlightNodes = {}
    local snapUnknown = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 55,
        knownFlightNodes = { [65] = true, [27] = true },
    }
    local planDisc = oracle:PlanJourney(atNighthaven, toFelwood, snapUnknown)
    assertEq(planDisc.legs[1].kind, "discover_fp", "Must prioritize discovering general Moonglade FP (49) when flying to Felwood")
    assertEq(planDisc.legs[1].flightNode.nodeID, 49)
    assertEq(planDisc.legs[2].originNode.nodeID, 49)
    assertEq(planDisc.legs[2].destNode.nodeID, 65)

    CR.Config.charDb.knownFlightNodes = savedDBKnown
    _G.C_TaxiMap = savedCTaxi
    _G.UnitFactionGroup = savedFaction
end

print("[Test 27] Flight/boat transport legs render distinct dashed lines/markers and skip ground terrain A*")
do
    local ml = CR.Navigation.MapLines
    local oracle = CR.Navigation.TravelOracle
    local tp = CR.Navigation.TerrainPathfinder

    local walkStyle = ml:GetRouteStyle("walk")
    local taxiStyle = ml:GetRouteStyle("taxi")
    local boatStyle = ml:GetRouteStyle("boat")
    assertEq(walkStyle.dashed, false, "Walking route must be solid")
    assertEq(walkStyle.badge, "1")
    assertEq(taxiStyle.dashed, true, "Flight route must be dashed")
    assertEq(taxiStyle.badge, "FP")
    assertTrue(taxiStyle.color[3] > taxiStyle.color[1], "Flight route must use distinct sky-blue color instead of ground green")
    assertEq(boatStyle.dashed, true, "Boat route must be dashed")
    assertEq(boatStyle.badge, "B")

    local fpA = CR.Navigation.TravelNetwork.FLIGHT_NODES[49]
    local fpB = CR.Navigation.TravelNetwork.FLIGHT_NODES[65]
    local arc = oracle:GetTransportArcPolyline(fpA, fpB, "taxi")
    assertEq(#arc, 11, "Same-continent transport arc must emit 11 points")

    -- Simulate EventBus:DispatchPlan while standing right at Moonglade FP (49) so active leg is taxi -> Felwood (65)
    local savedLibStub = _G.LibStub
    local savedWM = _G.WorldMapFrame
    local savedCM = _G.C_Map
    local savedVec = _G.CreateVector2D
    local routeCalled = 0
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return {
                ForeverNavigation = {
                    HasMap = function() return true end,
                    Route = function()
                        routeCalled = routeCalled + 1
                        return { state = "no_path" }
                    end,
                },
            }
        end
        return nil
    end

    local shownWorldLines = 0
    local worldColorApplied = nil
    local function MakeMockTex()
        return {
            _shown = false,
            SetTexture = function() end,
            SetVertexColor = function() end,
            SetColorTexture = function(_, r, g, b, a) worldColorApplied = { r, g, b, a } end,
            SetSize = function() end,
            SetThickness = function() end,
            SetStartPoint = function() end,
            SetEndPoint = function() end,
            ClearAllPoints = function() end,
            SetPoint = function() end,
            SetSnapToPixelGrid = function() end,
            SetTexelSnappingBias = function() end,
            Show = function(self) self._shown = true; shownWorldLines = shownWorldLines + 1 end,
            Hide = function(self) self._shown = false end,
            IsShown = function(self) return self._shown end,
        }
    end
    local mockCanvas = {
        GetWidth = function() return 1000 end,
        GetHeight = function() return 668 end,
        GetFrameLevel = function() return 10 end,
        CreateLine = function() return MakeMockTex() end,
        CreateTexture = function() return MakeMockTex() end,
    }
    _G.CreateVector2D = function(x, y) return { x = x, y = y, GetXY = function(s) return s.x, s.y end } end
    _G.C_Map = {
        GetWorldPosFromMapPos = function(mapID, v)
            if mapID == 1414 then
                if v.x == 0 and v.y == 0 then return 1, _G.CreateVector2D(10000, 0) end
                return 1, _G.CreateVector2D(10000 - v.y * 8000, -v.x * 8000)
            end
            return nil
        end,
    }
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1414 end,
        GetCanvas = function() return mockCanvas end,
        GetCanvasScale = function() return 1 end,
    }
    ml.worldLineFrame = mockCanvas
    ml.worldPool = {}
    ml.worldMarker = {
        icon = MakeMockTex(),
        text = { SetText = function(self, t) self._txt = t end },
        GetParent = function() return mockCanvas end,
        SetFrameLevel = function() end,
        SetSize = function() end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        Show = function() end,
        Hide = function() end,
    }

    local graph = CR.Graph.QuestGraph:New()
    graph:AddQuestRecord({
        questID = 99301,
        name = "Felwood Flight Test",
        minLevel = 48,
        questLevel = 52,
        starters = { { uiMapID = 1448, instanceID = 1, x = 62.5, y = 24.2, coordSpace = "map" } },
        objectives = {},
    })
    local plan = { mode = "auto", preset = "leveling", graph = graph, orderedNodes = { graph.nodes["pickup:99301"] } }
    local snapAtFP = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 54,
        onTaxi = false,
        knownFlightNodes = { [49] = true, [65] = true },
        position = { uiMapID = 1450, instanceID = 1, x = fpA.x, y = fpA.y, mapX = fpA.mapX, mapY = fpA.mapY },
        activeQuests = {},
    }

    CR.EventBus._lastSteerKey = nil
    tp:Cancel()
    CR.EventBus:DispatchPlan(plan, snapAtFP)

    assertEq(ml.routeKind, "taxi", "DispatchPlan on active flight leg must set MapLines routeKind to 'taxi'")
    assertEq(ml.targetMarker and ml.targetMarker.badge, "FP", "Taxi destination marker must carry 'FP' badge")
    assertEq(routeCalled, 0, "Flight leg must NOT invoke ground TerrainPathfinder.Route")
    assertTrue(shownWorldLines > 10, "Dashed flight line must emit >10 dash segments on mock WorldMapFrame, got " .. tostring(shownWorldLines))
    assertTrue(worldColorApplied ~= nil and worldColorApplied[3] == taxiStyle.color[3], "Flight dashes must use taxi sky-blue color")

    tp:Cancel()
    ml:Clear()
    CR.Navigation.Arrow:Clear()
    ml.worldLineFrame = nil
    ml.worldPool = {}
    ml.worldMarker = nil
    CR.EventBus._lastSteerKey = nil
    _G.LibStub = savedLibStub
    _G.WorldMapFrame = savedWM
    _G.C_Map = savedCM
    _G.CreateVector2D = savedVec
end

print("[Test 28] Committed plan stability prevents inter-step travel from reshuffling planned steps")
do
    local rs = CR.Solver.RouteSolver
    local graph = CR.Graph.QuestGraph:New()
    graph:AddQuestRecord({
        questID = 99401,
        name = "Step 1 Pickup",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 20, y = 20, coordSpace = "map" } },
        objectives = {},
    })
    graph:AddQuestRecord({
        questID = 99402,
        name = "Step 2 Turnin",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 80, y = 80, coordSpace = "map" } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 80, y = 80, coordSpace = "map" } },
        objectives = {},
    })
    graph:AddQuestRecord({
        questID = 99403,
        name = "Step 3 Objective",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 75, y = 75, coordSpace = "map" } },
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 75, y = 75, coordSpace = "map" } } },
        },
    })
    graph:AddQuestRecord({
        questID = 99404,
        name = "Step 4 Side Pickup",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 45, y = 45, coordSpace = "map" } },
        objectives = {},
    })

    local cfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local sig = rs:ComputeModeSignature(cfg)

    -- Initial committed 4-step plan: 99401 -> turnin 99402 -> obj 99403 -> pickup 99404
    local snapInitial = {
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 20, y = 20, mapX = 20, mapY = 20 },
        activeQuests = {
            [99402] = { questID = 99402, title = "Step 2 Turnin", isComplete = true, objectives = {} },
            [99403] = { questID = 99403, title = "Step 3 Objective", isComplete = false, objectives = { { text = "0/5 Mobs", finished = false } } },
        },
        completedQuests = {},
        reputations = {},
    }
    local committedPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = sig,
        originInstanceID = 1,
        graph = graph,
        orderedNodes = {
            graph.nodes["pickup:99401"],
            graph.nodes["turnin:99402"],
            graph.nodes["obj:99403:1"],
            graph.nodes["pickup:99404"],
        },
    }

    -- Player finishes Step 1 (99401 completed) and travels past Step 4 (45, 45) on the way to Step 2 (80, 80)
    local snapMoved = {
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 45, y = 45, mapX = 45, mapY = 45 },
        activeQuests = snapInitial.activeQuests,
        completedQuests = { [99401] = true },
        reputations = {},
    }
    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapMoved, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)
    local freshScratch = rs:CreateSolveJob(collapsed, clusters, snapMoved, cfg, CR.Navigation.TravelOracle):RunToCompletion()
    assertEq(freshScratch.orderedNodes[1].id, "pickup:99404", "Fresh solve from (45,45) picks nearby pickup:99404 first")

    -- StabilizePlan preserves the committed sequence: Step 2 (turnin:99402) MUST stay first!
    local stabilized = rs:StabilizePlan(committedPlan, freshScratch, collapsed, snapMoved, {
        forceReplan = false,
        modeSignature = sig,
    })
    assertEq(stabilized.committedPreserved, true, "StabilizePlan must preserve committed route when mode/player state unchanged")
    assertEq(stabilized.orderedNodes[1].id, "turnin:99402", "Step 2 must stay next instead of reshuffling to Step 4")
    assertEq(stabilized.orderedNodes[2].id, "obj:99403:1", "Step 3 must remain third in committed order")
    assertEq(stabilized.orderedNodes[3].id, "pickup:99404", "Step 4 must remain last in committed order")

    -- Explicit forceReplan or mode change adopts the fresh optimal order
    local forced = rs:StabilizePlan(committedPlan, rs:CreateSolveJob(collapsed, clusters, snapMoved, cfg, CR.Navigation.TravelOracle):RunToCompletion(), collapsed, snapMoved, {
        forceReplan = true,
        modeSignature = sig,
    })
    assertEq(forced.committedPreserved, nil, "forceReplan=true must recalculate cleanly from fresh solve")
    assertEq(forced.orderedNodes[1].id, "pickup:99404", "forceReplan=true adopts new nearest order")

    -- Skipping Step 1 + stabilizing preserves [turnin:99402, obj:99403:1, pickup:99404]
    local skippedResult = rs:StabilizePlan(committedPlan, freshScratch, collapsed, snapMoved, {
        forceReplan = false,
        modeSignature = sig,
        skippedNodes = { ["turnin:99402"] = true },
    })
    assertEq(skippedResult.orderedNodes[1].id, "obj:99403:1", "Skipping Step 2 advances strictly to committed Step 3")
    assertEq(skippedResult.orderedNodes[2].id, "pickup:99404", "Step 4 follows Step 3 after skip")
end

print("[Test 29] Fancy green-outlined quest objective areas, multi-area branches, and marker suppression")
do
    local CR = _G.ChronoRoute
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    -- 1) Multi-spawn convex hull outline across 2 clusters (West camp = 5 spawns, East camp = 3 spawns)
    local savedOverride = guid._spawnQueryOverride
    guid:InvalidateCache()
    guid._spawnQueryOverride = function(entityID, preferredKind, filterUiMapID)
        if entityID == 7442 then
            return {
                [1452] = {
                    { 28.0, 36.0 }, { 30.0, 35.0 }, { 32.0, 37.5 }, { 30.5, 40.0 }, { 28.2, 39.0 },
                    { 66.0, 48.0 }, { 69.0, 47.0 }, { 68.5, 51.0 },
                },
            }
        end
        return nil
    end

    local killNode = {
        id = "obj:5082:1",
        kind = "objective",
        questID = 5082,
        objectiveKind = "kill",
        locations = {
            { uiMapID = 1452, instanceID = 1, x = 30.0, y = 37.5, npcID = 7442, coordSpace = "map" },
        },
    }
    local fakePlan = {
        orderedNodes = { killNode },
        graph = { quests = { [5082] = { questID = 5082, name = "Threat of the Winterfall", objectives = {} } } },
    }
    local playerPos = { uiMapID = 1452, instanceID = 1, x = 20.0, y = 37.5, mapX = 20.0, mapY = 37.5, coordSpace = "map" }
    local areas = guid:BuildObjectiveAreas(killNode, fakePlan, playerPos, nil, { steerPos = killNode.locations[1] })
    assertTrue(type(areas) == "table" and #areas == 2, "2 distinct spawn clusters must yield 2 objective areas")
    assertEq(areas[1].isPrimary, true, "Primary area closest to steerPos must be first")
    assertEq(areas[2].isPrimary, false, "Secondary area must have isPrimary=false")
    assertTrue(#areas[1].outline >= 6, "Primary convex hull must produce smoothed padded polygon (>= 6 vertices)")
    assertTrue(#areas[2].outline >= 6, "Secondary convex hull must produce smoothed padded polygon (>= 6 vertices)")

    -- 1b) QuestieMap live objective dots: L-shaped concave cluster produces tight Marching Squares contour
    local savedQMOverride = guid._questieMapOverride
    guid._questieMapOverride = function(qID, mapID)
        if qID == 5082 then
            return {
                { uiMapID = 1452, x = 30.0, y = 30.0 },
                { uiMapID = 1452, x = 30.0, y = 34.0 },
                { uiMapID = 1452, x = 30.0, y = 38.0 },
                { uiMapID = 1452, x = 30.0, y = 42.0 },
                { uiMapID = 1452, x = 30.0, y = 46.0 },
                { uiMapID = 1452, x = 34.0, y = 46.0 },
                { uiMapID = 1452, x = 38.0, y = 46.0 },
                { uiMapID = 1452, x = 42.0, y = 46.0 },
                { uiMapID = 1452, x = 46.0, y = 46.0 },
            }
        end
        return {}
    end
    local lAreas = guid:BuildObjectiveAreas(killNode, fakePlan, playerPos, nil, { steerPos = killNode.locations[1] })
    assertTrue(type(lAreas) == "table" and #lAreas == 1, "Connected L-shaped Questie pin cloud must form 1 concave area contour")
    assertEq(lAreas[1].fromQuestiePins, true, "BuildObjectiveAreas must record fromQuestiePins=true when QuestieMap pins are used")
    assertTrue(#lAreas[1].outline >= 12, "Marching Squares contour must have smooth multi-segment perimeter (>= 12 vertices)")
    local onArmPt = { uiMapID = 1452, instanceID = 1, x = 30.0, y = 38.0, mapX = 30.0, mapY = 38.0, coordSpace = "map" }
    local insideConvexCutoutPt = { uiMapID = 1452, instanceID = 1, x = 38.0, y = 40.0, mapX = 38.0, mapY = 40.0, coordSpace = "map" }
    assertEq(guid:IsPointInArea(onArmPt, lAreas[1]), true, "Questie dot along L arm must be inside contour")
    assertEq(guid:IsPointInArea(insideConvexCutoutPt, lAreas[1]), false, "Concave L notch must remain outside contour (no convex bloat)")
    guid._questieMapOverride = savedQMOverride

    -- 2) Single-spawn fallback ring produces 24-vertex smooth circle
    guid._spawnQueryOverride = function() return nil end
    local singleKillNode = {
        id = "obj:99501:1",
        kind = "objective",
        questID = 99501,
        objectiveKind = "kill",
        locations = { { uiMapID = 1452, instanceID = 1, x = 40.0, y = 40.0, npcID = 99991, coordSpace = "map" } },
    }
    local singleAreas = guid:BuildObjectiveAreas(singleKillNode, nil, playerPos)
    assertTrue(type(singleAreas) == "table" and #singleAreas == 1, "Single-spawn kill objective must still get a green area ring")
    assertEq(#singleAreas[1].outline, 24, "Single-spawn fallback ring must have 24 vertices")

    -- 3) Non-area steps (pickup, turnin, talk, single-point interact) must return nil
    assertEq(guid:BuildObjectiveAreas({ id = "pickup:5082", kind = "pickup", questID = 5082, locations = killNode.locations }, fakePlan, playerPos), nil, "Pickup must not produce area outline")
    assertEq(guid:BuildObjectiveAreas({ id = "turnin:5082", kind = "turnin", questID = 5082, locations = killNode.locations }, fakePlan, playerPos), nil, "Turnin must not produce area outline")
    assertEq(guid:BuildObjectiveAreas({ id = "obj:99502:1", kind = "objective", questID = 99502, objectiveKind = "talk", locations = singleKillNode.locations }, nil, playerPos), nil, "Talk objective must not produce area outline")
    assertEq(guid:BuildObjectiveAreas({ id = "obj:99503:1", kind = "objective", questID = 99503, objectiveKind = "interact", locations = singleKillNode.locations }, nil, playerPos), nil, "Single-point interact objective must keep point marker")

    -- 4) Polyline trimming at primary area boundary & closest outline edge point for secondary branch
    local rawRoute = {
        { uiMapID = 1452, instanceID = 1, x = 20.0, y = 37.5, mapX = 20.0, mapY = 37.5, coordSpace = "map" },
        { uiMapID = 1452, instanceID = 1, x = 25.0, y = 37.5, mapX = 25.0, mapY = 37.5, coordSpace = "map" },
        areas[1].center,
    }
    local trimmed = ml:TrimPolylineAtArea(rawRoute, areas[1])
    assertTrue(#trimmed >= 2, "Trimmed route must still reach the boundary edge")
    local net = CR.Navigation.TravelNetwork
    local lastDistToCenter = net:PlanarDistance(trimmed[#trimmed], areas[1].center)
    assertTrue(lastDistToCenter > 15, "Trimmed route must stop at the outer green perimeter instead of center (" .. tostring(lastDistToCenter) .. ")")

    local edgePt = ml:FindClosestOutlinePoint(areas[2], playerPos)
    assertTrue(edgePt ~= nil and edgePt.x ~= nil, "FindClosestOutlinePoint must resolve boundary point on secondary area")

    -- 5) Mock WorldMapFrame renders green outlines + branch into worldAreaPool and suppresses plain (1) marker
    local savedCF = _G.CreateFrame
    local savedWM = _G.WorldMapFrame
    local savedAPI = CR.Compat.CharacterAPI

    local function MakeMockObj()
        local obj = { _shown = false }
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetColorTexture() end
        function obj:SetVertexColor() end
        function obj:SetTexture() end
        function obj:SetSnapToPixelGrid() end
        function obj:SetTexelSnappingBias() end
        function obj:SetThickness() end
        function obj:SetSize() end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetPoint() end
        function obj:SetStartPoint() end
        function obj:SetEndPoint() end
        function obj:SetParent() end
        function obj:EnableMouse() end
        function obj:SetFrameLevel(lvl) self._level = lvl end
        function obj:GetFrameLevel() return self._level or 2020 end
        function obj:SetScript() end
        function obj:SetText() end
        function obj:SetTextColor() end
        function obj:CreateTexture() return MakeMockObj() end
        function obj:CreateFontString() return MakeMockObj() end
        function obj:CreateLine() return MakeMockObj() end
        return obj
    end

    _G.CreateFrame = function() return MakeMockObj() end
    local mockCanvas = MakeMockObj()
    mockCanvas.GetWidth = function() return 1000 end
    mockCanvas.GetHeight = function() return 660 end
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1452 end,
        GetCanvas = function() return mockCanvas end,
        GetCanvasScale = function() return 1 end,
    }
    CR.Compat.CharacterAPI = {
        GetPosition = function() return playerPos end,
    }

    ml:Clear()
    ml:SetObjectiveAreas(areas, true)
    ml:SetTargetMarker({ pos = areas[1].center, title = "Winterfall", kind = "walk", badge = "1" })
    ml:SetRoute(rawRoute, false, false, "walk")

    local visibleAreaSegs = 0
    for _, seg in ipairs(ml.worldAreaPool) do
        if seg.line and seg.line:IsShown() then
            visibleAreaSegs = visibleAreaSegs + 1
        end
    end
    assertTrue(visibleAreaSegs >= 12, "worldAreaPool must draw green outlines and secondary branch (" .. tostring(visibleAreaSegs) .. ")")
    local visibleFillStrips = 0
    for _, tex in ipairs(ml.worldFillPool) do
        if tex.IsShown and tex:IsShown() then
            visibleFillStrips = visibleFillStrips + 1
        end
    end
    assertTrue(visibleFillStrips >= 4, "worldFillPool must render translucent light green interior strips (" .. tostring(visibleFillStrips) .. ")")
    assertEq(ml.worldMarker and ml.worldMarker:IsShown() or false, false, "Plain (1) marker must be hidden when green objective areas are shown")

    -- Switching back to point objective/pickup restores the crisp (1) marker and hides green areas & fill
    ml:SetObjectiveAreas(nil, true)
    ml:SetRoute(rawRoute, false, false, "walk")
    assertEq(ml.worldMarker and ml.worldMarker:IsShown(), true, "Marker must reappear for single-point pickups/turnins/flights")
    local visibleAfterClear = 0
    for _, seg in ipairs(ml.worldAreaPool) do
        if seg.line and seg.line:IsShown() then
            visibleAfterClear = visibleAfterClear + 1
        end
    end
    assertEq(visibleAfterClear, 0, "worldAreaPool must hide when objectiveAreas is cleared")
    local visibleFillAfterClear = 0
    for _, tex in ipairs(ml.worldFillPool) do
        if tex.IsShown and tex:IsShown() then
            visibleFillAfterClear = visibleFillAfterClear + 1
        end
    end
    assertEq(visibleFillAfterClear, 0, "worldFillPool must hide when objectiveAreas is cleared")

    ml:Clear()
    assertEq(ml.objectiveAreas, nil, "MapLines:Clear must clear objectiveAreas")

    -- Restore globals cleanly
    _G.CreateFrame = savedCF
    _G.WorldMapFrame = savedWM
    CR.Compat.CharacterAPI = savedAPI
    guid._spawnQueryOverride = savedOverride
    guid._questieMapOverride = savedQMOverride
    guid:InvalidateCache()
end

print("[Test 30] Proximity Step 2 promotion, finished-objective name matching, and polygon in_area suppression")
do
    local CR = _G.ChronoRoute
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local arrow = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    -- 1) Standing on top of Step #2 objective promotes Step #2 -> #1 when Step #1 is far (> 200y)
    local graph = CR.Graph.QuestGraph:New()
    graph:AddQuestRecord({
        questID = 99601,
        name = "Far Step One",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 80.0, y = 80.0, coordSpace = "map" } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 80.0, y = 80.0, coordSpace = "map" } },
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 80.0, y = 80.0, coordSpace = "map" } } },
        },
    })
    graph:AddQuestRecord({
        questID = 99602,
        name = "Underfoot Step Two",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 35.0, y = 35.0, coordSpace = "map" } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 35.0, y = 35.0, coordSpace = "map" } },
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 35.5, y = 35.0, coordSpace = "map" } } },
        },
    })
    graph:AddQuestRecord({
        questID = 99603,
        name = "Midway Step Three",
        minLevel = 50,
        questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 60.0, y = 60.0, coordSpace = "map" } },
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 60.0, y = 60.0, coordSpace = "map" } } },
        },
    })

    local cfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local sig = rs:ComputeModeSignature(cfg)
    local snapUnderfoot = {
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 35.2, y = 35.0, mapX = 35.2, mapY = 35.0, coordSpace = "map" },
        activeQuests = {
            [99601] = { questID = 99601, title = "Far Step One", isComplete = false, objectives = { { text = "0/5 Far", finished = false } } },
            [99602] = { questID = 99602, title = "Underfoot Step Two", isComplete = false, objectives = { { text = "0/5 Here", finished = false } } },
            [99603] = { questID = 99603, title = "Midway Step Three", isComplete = false, objectives = { { text = "0/5 Mid", finished = false } } },
        },
        completedQuests = {},
        reputations = {},
    }
    local prevPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = sig,
        originInstanceID = 1,
        graph = graph,
        orderedNodes = {
            graph.nodes["obj:99601:1"],
            graph.nodes["obj:99602:1"],
            graph.nodes["obj:99603:1"],
        },
    }
    local collapsedProm = lc:Collapse(graph, snapUnderfoot, {})
    local clustersProm = CR.Graph.SpatialCluster:Build(collapsedProm, false)
    local scratchProm = rs:CreateSolveJob(collapsedProm, clustersProm, snapUnderfoot, cfg, CR.Navigation.TravelOracle):RunToCompletion()

    assertEq(rs:ShouldTriggerProximityPromotion(prevPlan, snapUnderfoot.position, snapUnderfoot), true, "ShouldTriggerProximityPromotion must fire when standing on Step #2 while Step #1 is far")
    local snapNearHead = {
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 79.0, y = 80.0, mapX = 79.0, mapY = 80.0, coordSpace = "map" },
        activeQuests = snapUnderfoot.activeQuests,
    }
    assertEq(rs:ShouldTriggerProximityPromotion(prevPlan, snapNearHead.position, snapNearHead), false, "ShouldTriggerProximityPromotion must not fire when already near Step #1")

    local promotedPlan = rs:StabilizePlan(prevPlan, scratchProm, collapsedProm, snapUnderfoot, {
        forceReplan = false,
        modeSignature = sig,
    })
    assertEq(promotedPlan.proximityPromoted, true, "StabilizePlan must set proximityPromoted=true")
    assertEq(promotedPlan.orderedNodes[1].id, "obj:99602:1", "Underfoot Step #2 must promote to #1")
    assertEq(promotedPlan.orderedNodes[2].id, "obj:99601:1", "Original Step #1 moves cleanly to #2")
    assertEq(promotedPlan.orderedNodes[3].id, "obj:99603:1", "Original Step #3 remains cleanly at #3")

    -- 2) Finished objective detection: Blizzard objective order mismatch + numFulfilled>=numRequired
    local savedEntityNameOverride = lc._entityNameOverride
    lc._entityNameCache = {}
    lc._entityNameOverride = function(eid)
        if eid == 7442 then return "Winterfall Pathfinder" end
        if eid == 7440 then return "Winterfall Den Watcher" end
        return nil
    end
    local gMismatch = CR.Graph.QuestGraph:New()
    gMismatch:AddQuestRecord({
        questID = 5082,
        name = "Threat of the Winterfall",
        minLevel = 52,
        questLevel = 56,
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 36.5, y = 39.6, npcID = 7442, coordSpace = "map" } } },
            { kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 58.0, y = 35.8, npcID = 7440, coordSpace = "map" } } },
        },
    })
    gMismatch:AddQuestRecord({
        questID = 99604,
        name = "Count Done Lag",
        minLevel = 50,
        questLevel = 54,
        finishers = { { uiMapID = 1452, instanceID = 1, x = 31.2, y = 45.1, coordSpace = "map" } },
        objectives = {
            { kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 40.0, y = 40.0, npcID = 7442, coordSpace = "map" } } },
        },
    })
    local snapMismatch = {
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 36.5, y = 39.6, coordSpace = "map" },
        activeQuests = {
            [5082] = {
                questID = 5082,
                title = "Threat of the Winterfall",
                isComplete = false,
                -- Reversed order vs graph objectives: Blizzard index 1 = Den Watcher (finished), index 2 = Pathfinder (unfinished)
                objectives = {
                    { text = "Winterfall Den Watcher slain: 8/8", finished = true, numFulfilled = 8, numRequired = 8 },
                    { text = "Winterfall Pathfinder slain: 2/8", finished = false, numFulfilled = 2, numRequired = 8 },
                },
            },
            [99604] = {
                questID = 99604,
                title = "Count Done Lag",
                isComplete = false,
                objectives = {
                    { text = "8/8 Mobs slain", finished = false, numFulfilled = 8, numRequired = 8 },
                },
            },
        },
        completedQuests = {},
        reputations = {},
    }
    local cMismatch = lc:Collapse(gMismatch, snapMismatch, {})
    assertEq(cMismatch.nodeStates["obj:5082:2"].status, "done", "Name-matched finished objective (Den Watcher) must mark obj:5082:2 done")
    assertEq(cMismatch.nodeStates["obj:5082:1"].status, "ready", "Name-matched unfinished objective (Pathfinder) must keep obj:5082:1 ready")
    assertEq(cMismatch.nodeStates["obj:99604:1"].status, "done", "numFulfilled>=numRequired must mark objective done even when finished=false")
    assertEq(cMismatch.nodeStates["turnin:99604"].status, "ready", "All objectives numFulfilled>=numRequired must unlock turnin:99604")
    lc._entityNameOverride = savedEntityNameOverride
    lc._entityNameCache = {}

    -- 3) Polygon-aware in_area evaluation, dynamic Arrow suppression & quiet secondary branches
    local wideArea = {
        questID = 5082,
        isPrimary = true,
        uiMapID = 1452,
        instanceID = 1,
        radiusYards = 95,
        center = { uiMapID = 1452, instanceID = 1, x = 50.0, y = 50.0, mapX = 50.0, mapY = 50.0, coordSpace = "map" },
        outline = {
            { uiMapID = 1452, instanceID = 1, x = 46.0, y = 48.0, mapX = 46.0, mapY = 48.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 54.0, y = 48.0, mapX = 54.0, mapY = 48.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 54.0, y = 52.0, mapX = 54.0, mapY = 52.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 46.0, y = 52.0, mapX = 46.0, mapY = 52.0, coordSpace = "map" },
        },
    }
    local secArea = {
        questID = 5082,
        isPrimary = false,
        uiMapID = 1452,
        instanceID = 1,
        radiusYards = 95,
        center = { uiMapID = 1452, instanceID = 1, x = 75.0, y = 50.0, mapX = 75.0, mapY = 50.0, coordSpace = "map" },
        outline = {
            { uiMapID = 1452, instanceID = 1, x = 73.0, y = 48.0, mapX = 73.0, mapY = 48.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 77.0, y = 48.0, mapX = 77.0, mapY = 48.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 77.0, y = 52.0, mapX = 77.0, mapY = 52.0, coordSpace = "map" },
            { uiMapID = 1452, instanceID = 1, x = 73.0, y = 52.0, mapX = 73.0, mapY = 52.0, coordSpace = "map" },
        },
    }
    -- 130y from center (50.0 - 46.75 = 3.25 map% * 40 = 130y) yet still strictly inside polygon!
    local edgeInsidePos = { uiMapID = 1452, instanceID = 1, x = 46.75, y = 50.0, mapX = 46.75, mapY = 50.0, coordSpace = "map" }
    local evalRes = guid:Evaluate(gMismatch.nodes["obj:5082:1"], edgeInsidePos, gMismatch, { wideArea, secArea })
    assertEq(evalRes.mode, "in_area", "Polygon proximity must recognize point 130y from centroid inside hull")
    assertEq(evalRes.suppress, true, "Inside polygon area must suppress travel line and arrow")

    -- Dynamic Arrow suppression when player walks inside polygon while target.suppressed started false
    local savedCF = _G.CreateFrame
    local savedUI = _G.UIParent
    local savedWM = _G.WorldMapFrame
    local savedAPI = CR.Compat.CharacterAPI
    local savedPlan = CR.currentPlan
    local savedArrowFrame = arrow.frame

    local function MakeUIObj()
        local o = { _shown = false }
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:IsShown() return self._shown == true end
        function o:SetSize() end
        function o:SetClampedToScreen() end
        function o:SetMovable() end
        function o:EnableMouse() end
        function o:RegisterForDrag() end
        function o:SetScript() end
        function o:SetPoint() end
        function o:ClearAllPoints() end
        function o:SetAllPoints() end
        function o:SetParent() end
        function o:SetFrameLevel(l) self._level = l end
        function o:GetFrameLevel() return self._level or 2020 end
        function o:SetTexture() end
        function o:SetTexCoord() end
        function o:SetColorTexture() end
        function o:SetVertexColor() end
        function o:SetThickness() end
        function o:SetSnapToPixelGrid() end
        function o:SetTexelSnappingBias() end
        function o:SetStartPoint() end
        function o:SetEndPoint() end
        function o:SetWidth() end
        function o:SetJustifyH() end
        function o:SetText(t) self._text = t end
        function o:SetTextColor() end
        function o:CreateTexture() return MakeUIObj() end
        function o:CreateFontString() return MakeUIObj() end
        function o:CreateLine() return MakeUIObj() end
        return o
    end

    _G.CreateFrame = function() return MakeUIObj() end
    _G.UIParent = MakeUIObj()
    arrow.frame = nil
    local mockCanvas = MakeUIObj()
    mockCanvas.GetWidth = function() return 1000 end
    mockCanvas.GetHeight = function() return 660 end
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1452 end,
        GetCanvas = function() return mockCanvas end,
        GetCanvasScale = function() return 1 end,
    }
    CR.Compat.CharacterAPI = { GetPosition = function() return edgeInsidePos end }
    CR.currentPlan = { graph = gMismatch, orderedNodes = { gMismatch.nodes["obj:5082:1"] } }

    ml:Clear()
    ml:SetObjectiveAreas({ wideArea, secArea }, true)
    ml:SetRoute({ edgeInsidePos, wideArea.center }, false, false, "walk")
    arrow:SetTarget({ pos = wideArea.center, polyline = { edgeInsidePos, wideArea.center }, title = "Winterfall", suppressed = false })
    assertEq(arrow.frame.arrow:IsShown(), false, "Arrow texture must dynamically hide when standing inside objective polygon")

    -- When suppressed (in_area), green outline segments (8 glow + 8 core = 16 for 2 quads) stay visible while dashed secondary branch lines do NOT render
    local areaSegsInArea = 0
    for _, seg in ipairs(ml.worldAreaPool) do
        if seg.line and seg.line:IsShown() then areaSegsInArea = areaSegsInArea + 1 end
    end
    assertEq(areaSegsInArea, 16, "In-area MapLines must draw 16 outline segments (glow+core) without outbound branch dashes")

    ml:Clear()
    arrow:Clear()
    arrow.frame = savedArrowFrame
    CR.currentPlan = savedPlan
    CR.Compat.CharacterAPI = savedAPI
    _G.WorldMapFrame = savedWM
    _G.UIParent = savedUI
    _G.CreateFrame = savedCF
end

print("[Test 31] Sort Blizzard Quest Log (QuestScrollFrame) in ChronoRoute order without taint")
do
    local CR = _G.ChronoRoute
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local cfg = CR.Config
    cfg:Init()

    local savedCF = _G.CreateFrame
    local savedSearch = nil
    local savedManualPin = cfg.charDb and cfg.charDb.manualPinnedQuestID
    local savedTargetMode = cfg:Get("mode")

    local function MakePool(items)
        return {
            EnumerateActive = function()
                local i = 0
                return function()
                    i = i + 1
                    return items[i]
                end
            end,
        }
    end

    local function MakeQuestFrame(qID, isHeader)
        local f = {
            questID = qID,
            isHeader = isHeader == true,
            _shown = true,
            _points = {},
        }
        function f:Show() self._shown = true end
        function f:Hide() self._shown = false end
        function f:IsShown() return self._shown == true end
        function f:SetSize() end
        function f:SetWidth() end
        function f:SetHeight() end
        function f:SetParent(p) self._parent = p end
        function f:GetParent() return self._parent end
        function f:ClearAllPoints() self._points = {} end
        function f:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function f:GetWidth() return 260 end
        function f:CreateFontString()
            local fs = {}
            function fs:SetPoint() end
            function fs:SetJustifyH() end
            function fs:SetTextColor() end
            function fs:SetText(t) self._text = t end
            return fs
        end
        function f:CreateTexture()
            local tex = {}
            function tex:SetPoint() end
            function tex:SetHeight() end
            function tex:SetColorTexture() end
            return tex
        end
        return f
    end

    _G.CreateFrame = function() return MakeQuestFrame(nil, false) end

    local btnA = MakeQuestFrame(4842) -- route rank 3
    local btnB = MakeQuestFrame(5082) -- route rank 1
    local btnC = MakeQuestFrame(8461) -- route rank 2
    local btnOther = MakeQuestFrame(9991) -- off-route quest
    local hdrFelwood = MakeQuestFrame(nil, true)
    local hdrWinterspring = MakeQuestFrame(nil, true)

    local searchQuery = ""
    local layoutCalls = 0
    local scrollChildUpdates = 0

    local mockContents = MakeQuestFrame(nil, false)
    function mockContents:Layout()
        layoutCalls = layoutCalls + 1
    end
    local mockScrollFrame = {
        _shown = true,
        Contents = mockContents,
        titleFramePool = MakePool({ btnA, btnOther, btnC, btnB }),
        headerFramePool = MakePool({ hdrFelwood, hdrWinterspring }),
        SearchBox = {
            GetText = function() return searchQuery end,
        },
    }
    function mockScrollFrame:IsShown() return self._shown == true end
    function mockScrollFrame:UpdateScrollChildRect() scrollChildUpdates = scrollChildUpdates + 1 end

    -- Set route order: 5082 (1) -> 8461 (2) -> 4842 (3)
    if cfg.charDb then cfg.charDb.manualPinnedQuestID = nil end
    cfg:Set("mode", "auto")
    rqt:BuildRouteOrder({
        orderedNodes = {
            { id = "obj:5082:1", kind = "objective", questID = 5082 },
            { id = "obj:8461:1", kind = "objective", questID = 8461 },
            { id = "pickup:4842", kind = "pickup", questID = 4842 },
        },
    }, {
        [5082] = { questID = 5082 },
        [8461] = { questID = 8461 },
        [4842] = { questID = 4842 },
        [9991] = { questID = 9991 },
    })

    -- Clean previous headers if any
    rqt._questLogHeader = nil
    rqt._questLogOtherHeader = nil

    local routed, other = rqt:SortQuestLog(mockScrollFrame)
    assertEq(#routed, 3, "SortQuestLog must place all 3 on-route quests in routed section")
    assertEq(#other, 1, "SortQuestLog must place off-route quest in Other section")
    assertEq(hdrFelwood:IsShown(), false, "Blizzard Felwood zone header must be hidden while route-sorted")
    assertEq(hdrWinterspring:IsShown(), false, "Blizzard Winterspring zone header must be hidden while route-sorted")
    assertEq(hdrFelwood.layoutIndex, nil, "Hidden zone header must clear layoutIndex")
    assertEq(layoutCalls, 1, "Contents:Layout() must be called cleanly")
    assertEq(scrollChildUpdates, 1, "UpdateScrollChildRect must refresh scrollbar extent")
    assertEq(rqt._questLogHeader.layoutIndex, 1, "ChronoRoute Order header must be layoutIndex 1")
    assertEq(btnB.layoutIndex, 2, "Quest 5082 (step 1) must be layoutIndex 2")
    assertEq(btnC.layoutIndex, 3, "Quest 8461 (step 2) must be layoutIndex 3")
    assertEq(btnA.layoutIndex, 4, "Quest 4842 (step 3) must be layoutIndex 4")
    assertEq(rqt._questLogOtherHeader.layoutIndex, 5, "Other Quests header must be layoutIndex 5")
    assertEq(btnOther.layoutIndex, 6, "Off-route quest must be layoutIndex 6")

    -- Manual pin on 4842 moves 4842 to very top ahead of 5082
    if cfg.charDb then cfg.charDb.manualPinnedQuestID = 4842 end
    rqt:SortQuestLog(mockScrollFrame)
    assertEq(btnA.layoutIndex, 2, "Manually pinned quest 4842 must promote to top of Quest Log")
    assertEq(btnB.layoutIndex, 3, "Quest 5082 follows pinned quest")
    assertEq(btnC.layoutIndex, 4, "Quest 8461 follows 5082")

    -- Active search skips sorting and hides custom headers
    searchQuery = "winter"
    rqt:SortQuestLog(mockScrollFrame)
    assertEq(rqt._questLogHeader:IsShown(), false, "Search filter must hide ChronoRoute Order header")
    assertEq(rqt._questLogOtherHeader:IsShown(), false, "Search filter must hide Other Quests header")

    -- Anchor fallback when Contents.Layout is absent
    searchQuery = ""
    local savedLayoutFn = mockContents.Layout
    mockContents.Layout = nil
    rqt:SortQuestLog(mockScrollFrame)
    assertTrue(#rqt._questLogHeader._points == 1 and #btnA._points == 1, "Fallback anchor mode must position frames cleanly without Contents:Layout")
    mockContents.Layout = savedLayoutFn

    -- Restore
    rqt:HideQuestLogSectionHeaders()
    rqt._questLogHeader = nil
    rqt._questLogOtherHeader = nil
    if cfg.charDb then cfg.charDb.manualPinnedQuestID = savedManualPin end
    cfg:Set("mode", savedTargetMode)
    _G.CreateFrame = savedCF
end

print("[Test 32] Opportunistic vicinity & urgent full-bag / low-durability vendor/repair routing")
do
    local CR = _G.ChronoRoute
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local cfg = CR.Config
    cfg:Init()

    local savedServiceOverride = vr._serviceOverride
    local savedCooldown = vr._recentMerchantVisitUntil
    local savedVendorMode = cfg:Get("vendorRoutingMode")
    cfg:Set("vendorRoutingMode", "auto")
    vr._recentMerchantVisitUntil = 0
    vr._serviceOverride = {
        { faction = "A", mapID = 1448, mapName = "Felwood", name = "Trull", npcID = 11104, service = "repair", x = 62.5, y = 24.4 },
        { faction = "A", mapID = 1448, mapName = "Felwood", name = "Glenn", npcID = 11103, service = "vendor", x = 62.4, y = 24.3 },
        { faction = "H", mapID = 1448, mapName = "Felwood", name = "Worb Strongbranch", npcID = 11105, service = "repair", x = 34.8, y = 53.1 },
    }

    local questStep = {
        id = "obj:8461:1",
        kind = "objective",
        questID = 8461,
        locations = { { uiMapID = 1448, instanceID = 1, x = 50.0, y = 50.0, coordSpace = "map" } },
    }
    local function MakePlan()
        return { orderedNodes = { questStep }, graph = { quests = {} } }
    end

    -- 1) Opportunistic vicinity stop (~120y from Trull) with trash + damaged gear injects vendor Step #1
    local nearPos = { uiMapID = 1448, instanceID = 1, x = 60.0, y = 26.0, mapX = 60.0, mapY = 26.0, coordSpace = "map" }
    local snapNear = {
        flavor = "forever",
        faction = "Alliance",
        position = nearPos,
        freeBagSlots = 12,
        trashCount = 3,
        hasTrash = true,
        lowestDurability = 85,
        damagedSlots = 2,
        hasDamagedGear = true,
    }
    local pNear = vr:InjectVendorStep(MakePlan(), snapNear)
    assertEq(pNear.orderedNodes[1].kind, "vendor", "Entering repair vicinity with trash/damage must insert vendor Step #1")
    assertEq(pNear.orderedNodes[1].urgent, false, "Vicinity vendor stop must have urgent=false")
    assertEq(pNear.orderedNodes[1].npcID, 11104, "Friendly repair NPC Trull must be preferred over plain vendor")
    assertEq(pNear.orderedNodes[1].needsRepair, true, "Damaged gear must set needsRepair=true")
    assertEq(pNear.orderedNodes[1].hasTrash, true, "Trash in bags must set hasTrash=true")
    assertEq(pNear.orderedNodes[2].id, "obj:8461:1", "Underlying quest step must shift cleanly to Step #2")

    -- 2) Moving 500y away with room in bags does not nag
    local farPos = { uiMapID = 1448, instanceID = 1, x = 50.0, y = 24.4, mapX = 50.0, mapY = 24.4, coordSpace = "map" }
    local snapFar = {
        flavor = "forever",
        faction = "Alliance",
        position = farPos,
        freeBagSlots = 12,
        trashCount = 3,
        hasTrash = true,
        lowestDurability = 85,
        damagedSlots = 2,
        hasDamagedGear = true,
    }
    local pFar = vr:InjectVendorStep(MakePlan(), snapFar)
    assertEq(pFar.orderedNodes[1].id, "obj:8461:1", "Far away with ample bag space and decent gear must stay on quest step")

    -- 3) Hysteresis: active at 170y stays active at 210y (< 240y exit), clears at 280y (> 240y exit)
    local pos210 = { uiMapID = 1448, instanceID = 1, x = 57.25, y = 24.4, mapX = 57.25, mapY = 24.4, coordSpace = "map" } -- 5.25 * 40 = 210y
    local pos280 = { uiMapID = 1448, instanceID = 1, x = 55.5, y = 24.4, mapX = 55.5, mapY = 24.4, coordSpace = "map" }   -- 7.0 * 40 = 280y
    assertEq(vr:ShouldTriggerLiveUpdate(pNear, pos210, snapNear), false, "Hysteresis keeps active vendor stop at 210y (< 240y)")
    assertEq(vr:ShouldTriggerLiveUpdate(pNear, pos280, snapNear), true, "Leaving beyond 240y exit threshold clears opportunistic vendor stop")

    -- 4) Forceful bag-full and low-durability detours from 800y+ away (respecting faction!)
    local snapFull = {
        flavor = "forever",
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 35.0, y = 53.0, mapX = 35.0, mapY = 53.0, coordSpace = "map" }, -- right next to Horde Worb, must pick Alliance Trull!
        freeBagSlots = 2,
        trashCount = 4,
        hasTrash = true,
        lowestDurability = 90,
        damagedSlots = 1,
        hasDamagedGear = true,
    }
    local pFull = vr:InjectVendorStep(MakePlan(), snapFull)
    assertEq(pFull.orderedNodes[1].kind, "vendor", "Full bags must forcefully inject vendor detour from afar")
    assertEq(pFull.orderedNodes[1].urgent, true, "Full bags vendor detour must set urgent=true")
    assertEq(pFull.orderedNodes[1].reason, "bags_full", "Reason must be bags_full")
    assertEq(pFull.orderedNodes[1].npcID, 11104, "Alliance player next to Horde repair NPC must route to Alliance Trull")

    local snapBroken = {
        flavor = "forever",
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 40.0, y = 50.0, mapX = 40.0, mapY = 50.0, coordSpace = "map" },
        freeBagSlots = 15,
        trashCount = 0,
        hasTrash = false,
        lowestDurability = 20,
        damagedSlots = 4,
        hasDamagedGear = true,
    }
    local pBroken = vr:InjectVendorStep(MakePlan(), snapBroken)
    assertEq(pBroken.orderedNodes[1].kind, "vendor", "Critical durability (<= 25%) must forcefully inject repair detour")
    assertEq(pBroken.orderedNodes[1].urgent, true, "Critical durability detour must set urgent=true")
    assertEq(pBroken.orderedNodes[1].reason, "low_durability", "Reason must be low_durability")

    -- 5) Clean bags & gear next to repair NPC -> no vendor step; skipped node suppressed; formatting & badge '$'
    local snapClean = {
        flavor = "forever",
        faction = "Alliance",
        position = nearPos,
        freeBagSlots = 12,
        trashCount = 0,
        hasTrash = false,
        lowestDurability = 100,
        damagedSlots = 0,
        hasDamagedGear = false,
    }
    local pClean = vr:InjectVendorStep(MakePlan(), snapClean)
    assertEq(pClean.orderedNodes[1].id, "obj:8461:1", "Clean gear & zero trash must not inject vendor step")

    local pSkipped = vr:InjectVendorStep(MakePlan(), snapNear, { ["vendor:11104"] = true })
    assertEq(pSkipped.orderedNodes[1].id, "obj:8461:1", "Skipped vendor node must remain suppressed")

    local fmt = td:FormatNodeLine(pNear.orderedNodes[1], nil, snapNear)
    assertTrue(fmt:find("Sell Trash & Repair:", 1, true) ~= nil and fmt:find("Trull", 1, true) ~= nil, "TrackerDock must format Sell Trash & Repair: Trull")
    assertEq(ml:GetRouteStyle("vendor").badge, "$", "Vendor marker badge must be '$'")

    -- 6) Elevation preservation on duplicate service records + active vendor stability + behind-counter smart approach
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local savedLibStubV = _G.LibStub
    local savedIndexByFlavor = vr._indexByFlavor
    local savedPlanV = CR.currentPlan
    local savedLastSnapV = CR.lastSnapshot
    local savedSteerV = CR.EventBus._lastSteerKey

    vr._serviceOverride = nil
    vr._indexByFlavor = {}
    local wVendorPos = net:ToWorldPos({ uiMapID = 1452, instanceID = 1, x = 61.72, y = 38.03, coordSpace = "map" })
    local mockLibV = {
        serviceLocations = {
            forever = {
                { faction = "B", mapID = 1452, mapName = "Winterspring", name = "Wixxrak", npcID = 11184, service = "repair", x = 61.70, y = 38.00 },
                { faction = "B", mapID = 1452, mapName = "Winterspring", name = "Wixxrak", npcID = 11184, service = "repair", x = 61.72, y = 38.03, z = 721.5 },
            },
        },
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                local dToExact = math.sqrt(((to.x or 0) - wVendorPos.x) ^ 2 + ((to.y or 0) - wVendorPos.y) ^ 2)
                if dToExact < 1.0 then
                    return { state = "unavailable", reason = "surface" }
                end
                if dToExact >= 4.0 then
                    return {
                        state = "ready",
                        path = {
                            { x = from.x, y = from.y, z = 720.0 },
                            { x = (from.x + to.x) * 0.5 + 35, y = (from.y + to.y) * 0.5 + 45, z = 720.5 },
                            { x = to.x, y = to.y, z = 721.0 },
                        },
                    }
                end
                return { state = "no_path" }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLibV end
        return nil
    end

    local loadedList = vr:GetVendorsForFlavor("forever")
    local wixxRec = nil
    for _, rec in ipairs(loadedList) do
        if rec.npcID == 11184 and rec.mapID == 1452 then wixxRec = rec break end
    end
    assertTrue(wixxRec ~= nil and wixxRec.z == 721.5, "GetVendorsForFlavor must prefer duplicate service record that carries z")

    local evalWinSnap = {
        flavor = "forever",
        faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 58.0, y = 38.0, mapX = 58.0, mapY = 38.0, coordSpace = "map" },
        freeBagSlots = 2,
        trashCount = 5,
        hasTrash = true,
        lowestDurability = 80,
        damagedSlots = 2,
        hasDamagedGear = true,
    }
    local evalWixxNode = vr:EvaluateNeed(evalWinSnap, { orderedNodes = {} })
    assertTrue(evalWixxNode ~= nil and evalWixxNode.locations and evalWixxNode.locations[1], "EvaluateNeed must resolve Wixxrak node")
    assertEq(evalWixxNode.locations[1].z, 721.5, "Vendor node locations[1] must preserve vendor.z")
    local wConverted = net:ToWorldPos(evalWixxNode.locations[1])
    assertEq(wConverted.z, 721.5, "TravelNetwork:ToWorldPos must preserve z")

    -- Active vendor stability: two vendors 20y apart; moving slightly closer to B keeps active vendor A
    vr._serviceOverride = {
        { faction = "A", mapID = 1452, name = "VendorA", npcID = 90001, service = "repair", x = 60.0, y = 38.0, z = 721.0 },
        { faction = "A", mapID = 1452, name = "VendorB", npcID = 90002, service = "repair", x = 60.5, y = 38.0, z = 721.0 },
    }
    local snapAtA = {
        flavor = "forever", faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 59.9, y = 38.0, mapX = 59.9, mapY = 38.0, coordSpace = "map" },
        freeBagSlots = 2, trashCount = 5, hasTrash = true, lowestDurability = 70, damagedSlots = 2, hasDamagedGear = true,
    }
    local planWithA = { orderedNodes = { vr:EvaluateNeed(snapAtA, { orderedNodes = {} }) } }
    assertEq(planWithA.orderedNodes[1].npcID, 90001, "Initial closest vendor must be VendorA")
    local snapSlightlyCloserToB = {
        flavor = "forever", faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 60.3, y = 38.0, mapX = 60.3, mapY = 38.0, coordSpace = "map" },
        freeBagSlots = 2, trashCount = 5, hasTrash = true, lowestDurability = 70, damagedSlots = 2, hasDamagedGear = true,
    }
    local keptNode = vr:EvaluateNeed(snapSlightlyCloserToB, planWithA)
    assertEq(keptNode.npcID, 90001, "Slightly closer co-located VendorB (within 40y) must keep active VendorA without thrashing")

    -- Smart pathing to behind-counter vendor resolves approach point cleanly without combat retry
    vr._serviceOverride = nil
    vr._indexByFlavor = {}
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    CR.EventBus._lastSteerKey = nil
    local pBehind = vr:InjectVendorStep(MakePlan(), evalWinSnap)
    CR.EventBus:DispatchPlan(pBehind, evalWinSnap)
    assertTrue(#ml.rawPoints >= 3, "Vendor behind counter must receive curved smart approach path (" .. tostring(#ml.rawPoints) .. ")")
    assertTrue(math.abs((ml.rawPoints[2].y or 0) - (((wVendorPos.y or 0) + (net:ToWorldPos(evalWinSnap.position).y or 0)) * 0.5)) > 15,
        "Vendor rawPoints must reflect smart curved road bend rather than linear fallback")
    assertEq(tp.lastUsedApproach, true, "TerrainPathfinder must record lastUsedApproach=true after probing approach spot")
    assertEq(tp._pendingCombatRetry, nil, "Surface fallback resolution must not queue _pendingCombatRetry")
    assertTrue(arr.target and arr.target.polyline and #arr.target.polyline >= 3, "Arrow.target.polyline must update with curved smart path")

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    CR.EventBus._lastSteerKey = savedSteerV
    CR.currentPlan = savedPlanV
    CR.lastSnapshot = savedLastSnapV
    _G.LibStub = savedLibStubV
    vr._indexByFlavor = {}
    vr._serviceOverride = savedServiceOverride
    vr._recentMerchantVisitUntil = savedCooldown
    cfg:Set("vendorRoutingMode", savedVendorMode)
end

print("[Test 33] CPU & memory optimizations (zero-alloc ToWorldPos, graph caching, bag fast-path, dirty-skip)")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local prebuilt = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local reg = assert(CR.Providers.Registry, "Registry required")
    local eb = assert(CR.EventBus, "EventBus required")
    local xp = assert(CR.UI.XPBuffBar, "XPBuffBar required")
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    -- 1) ToWorldPos reuses resolved world tables in-place (zero allocation)
    local rawMapPt = { uiMapID = 1448, instanceID = 1, x = 62.5, y = 24.4, coordSpace = "map" }
    local wp1 = net:ToWorldPos(rawMapPt)
    local wp2 = net:ToWorldPos(wp1)
    assertEq(wp1, wp2, "ToWorldPos must return the exact same world table with zero allocation")

    -- 2) PrebuiltGraph memoization + Registry copy-on-write leaves cached record untouched
    local snap = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 60, y = 38, mapX = 60, mapY = 38, coordSpace = "map" },
        activeQuests = {},
        completedQuests = {},
        reputations = {},
    }
    local recsA = prebuilt:CollectQuests(snap)
    local recsB = prebuilt:CollectQuests(snap)
    assertTrue(recsA[5082] ~= nil and recsA[5082] == recsB[5082], "PrebuiltGraph must return memoized record instance across solves")
    assertEq(recsA[5082]._immutable, true, "Memoized prebuilt record must be flagged _immutable")

    local combined = reg:CollectQuests(snap)
    assertTrue(combined[5082] ~= nil, "Registry must still include memoized prebuilt quest")
    assertEq(recsA[5082]._immutable, true, "Memoized source record must remain immutable after Registry merge")

    -- 3) EventBus:GetOrBuildGraph reuses cached QuestGraph when key unchanged and rebuilds when zone/active changes
    eb:InvalidateGraphCache()
    local g1 = eb:GetOrBuildGraph(snap)
    assertEq(eb._lastGraphCacheHit, false, "First GetOrBuildGraph builds fresh graph")
    local g2 = eb:GetOrBuildGraph(snap)
    assertEq(eb._lastGraphCacheHit, true, "Second identical GetOrBuildGraph must hit cache")
    assertEq(g1, g2, "Cached QuestGraph object must be reused identically")
    local snapOtherZone = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 60, y = 38, mapX = 60, mapY = 38, coordSpace = "map" },
        activeQuests = {},
    }
    local g3 = eb:GetOrBuildGraph(snapOtherZone)
    assertEq(eb._lastGraphCacheHit, false, "Zone change must miss cache and build new graph")
    assertTrue(g1 ~= g3, "New zone graph must differ from prior cached graph")
    eb:InvalidateGraphCache()

    -- 4) XPBuffBar:RefreshIfChanged returns false when bonuses unchanged (prevents combat-exit/GCD relayout stutter)
    local savedXPGet = xp.GetActionableBonuses
    local savedXPFrame = xp.frame
    xp._lastSignature = nil
    xp.frame = { _shown = true, IsShown = function(s) return s._shown end, Hide = function(s) s._shown = false end, Show = function(s) s._shown = true end, SetHeight = function() end, ClearAllPoints = function() end, SetPoint = function() end, rows = {} }
    xp.GetActionableBonuses = function() return {}, nil end
    local r1 = xp:RefreshIfChanged(nil)
    assertEq(r1, true, "First RefreshIfChanged with new state updates once")
    local r2 = xp:RefreshIfChanged(nil)
    assertEq(r2, false, "Repeated unchanged RefreshIfChanged must return false (skip relayout)")
    xp.GetActionableBonuses = savedXPGet
    xp.frame = savedXPFrame
    xp._lastSignature = nil

    -- 5) Bag & durability fast-path skips full solve on irrelevant loot and fast-paths vendor injection in-place
    local savedPlan = CR.currentPlan
    local savedLastSnap = CR.lastSnapshot
    local savedDirty = eb.dirty
    local savedVRService = vr._serviceOverride
    local savedCap = CR.Compat.CharacterAPI
    local savedVendorMode33 = CR.Config:Get("vendorRoutingMode")
    CR.Config:Set("vendorRoutingMode", "auto")
    vr._serviceOverride = {
        { faction = "A", mapID = 1448, mapName = "Felwood", name = "Trull", npcID = 11104, service = "repair", x = 62.5, y = 24.4 },
    }
    local farSnap = {
        flavor = "forever",
        faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 40.0, y = 40.0, mapX = 40.0, mapY = 40.0, coordSpace = "map" },
        freeBagSlots = 14,
        trashCount = 1,
        hasTrash = true,
        lowestDurability = 95,
        damagedSlots = 1,
        hasDamagedGear = true,
    }
    CR.lastSnapshot = farSnap
    CR.Compat.CharacterAPI = { GetPosition = function() return farSnap.position end }
    CR.currentPlan = { orderedNodes = { { id = "obj:8461:1", kind = "objective", questID = 8461, locations = { farSnap.position } } }, graph = { quests = {} } }
    eb._lastQuestBagSig = ""
    eb.dirty = nil
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "noop", "Looting trash far from vendor with open bags must be zero-work noop")
    assertEq(eb.dirty, nil, "Bag noop must not queue a full solve")

    -- Cross bag-full threshold -> fast-paths vendor injection cleanly with zero full solve!
    farSnap.freeBagSlots = 2
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "vendor_fast", "Bag-full threshold must fast-path vendor injection")
    assertEq(CR.currentPlan.orderedNodes[1].kind, "vendor", "vendor_fast must inject vendor step at head without full solve")
    assertEq(eb.dirty, nil, "vendor_fast must not queue redundant full solve")

    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedLastSnap
    CR.Compat.CharacterAPI = savedCap
    vr._serviceOverride = savedVRService
    CR.Config:Set("vendorRoutingMode", savedVendorMode33)
    eb.dirty = savedDirty

    -- 6) Marching Squares 40-dot timing check + MapLines stationary dirty-skip
    local savedQM = guid._questieMapOverride
    local dots40 = {}
    for idx = 1, 40 do
        dots40[idx] = { uiMapID = 1452, x = 40 + (idx % 8) * 1.2, y = 40 + math.floor(idx / 8) * 1.2 }
    end
    guid._questieMapOverride = function() return dots40 end
    local t0 = os.clock()
    local benchAreas = guid:BuildObjectiveAreas({ id = "obj:5082:1", kind = "objective", questID = 5082, objectiveKind = "kill", locations = {} }, { orderedNodes = {} }, { uiMapID = 1452, instanceID = 1, x = 35, y = 35, mapX = 35, mapY = 35, coordSpace = "map" })
    local dt = os.clock() - t0
    assertTrue(type(benchAreas) == "table" and #benchAreas >= 1 and dt < 0.25, "40-dot Marching Squares contour must stay fast (" .. string.format("%.4fs", dt) .. ")")
    guid._questieMapOverride = savedQM

    local savedCap2 = CR.Compat.CharacterAPI
    local savedCF2 = _G.CreateFrame
    local savedWM2 = _G.WorldMapFrame
    local savedWorldHooked2 = ml._worldHooked
    local savedWorldLineFrame2 = ml.worldLineFrame
    local function MakeCacheMockObj()
        local obj = { _shown = false }
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetColorTexture() end
        function obj:SetVertexColor() end
        function obj:SetTexture() end
        function obj:SetSnapToPixelGrid() end
        function obj:SetTexelSnappingBias() end
        function obj:SetThickness() end
        function obj:SetSize() end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetPoint() end
        function obj:SetStartPoint() end
        function obj:SetEndPoint() end
        function obj:SetParent() end
        function obj:EnableMouse() end
        function obj:SetFrameLevel(lvl) self._level = lvl end
        function obj:GetFrameLevel() return self._level or 2020 end
        function obj:SetScript() end
        function obj:CreateTexture() return MakeCacheMockObj() end
        function obj:CreateLine() return MakeCacheMockObj() end
        return obj
    end
    local posX = 42
    CR.Compat.CharacterAPI = { GetPosition = function() return { uiMapID = 1452, instanceID = 1, x = posX, y = 42, mapX = posX, mapY = 42, coordSpace = "map" } end }
    _G.CreateFrame = function() return MakeCacheMockObj() end
    local mockCanvas2 = MakeCacheMockObj()
    mockCanvas2.GetWidth = function() return 1000 end
    mockCanvas2.GetHeight = function() return 660 end
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1452 end,
        GetCanvas = function() return mockCanvas2 end,
        GetCanvasScale = function() return 1 end,
    }
    ml.worldLineFrame = nil
    ml._worldHooked = true
    ml:Clear()
    ml:SetObjectiveAreas(benchAreas, true)
    ml:SetRoute({ { uiMapID = 1452, x = 40, y = 40, coordSpace = "map" }, { uiMapID = 1452, x = 45, y = 45, coordSpace = "map" } }, false, false, "walk")
    assertEq(ml._lastRefreshSkipped, false, "First RefreshNow after SetRoute runs draw pass")
    assertEq(ml._lastStaticAreaRedraw, true, "Initial RefreshNow renders static area fills and borders")
    ml:RefreshNow()
    assertEq(ml._lastRefreshSkipped, true, "Consecutive stationary RefreshNow skips redundant draw pass")
    posX = 52
    ml:RefreshNow()
    assertEq(ml._lastRefreshSkipped, false, "Moving +10 on same map runs live line refresh")
    assertEq(ml._lastStaticAreaRedraw, false, "Moving on same map and zoom reuses cached static area borders/fills")
    ml:Clear()
    ml._worldHooked = savedWorldHooked2
    ml.worldLineFrame = savedWorldLineFrame2
    _G.WorldMapFrame = savedWM2
    _G.CreateFrame = savedCF2
    CR.Compat.CharacterAPI = savedCap2
end

print("[Test 34] Live item-objective progress, persisted reload commitment, determinism & 2-opt route polish")
do
    local CR = _G.ChronoRoute
    local rs = CR.Solver.RouteSolver
    local eb = CR.EventBus
    local td = CR.UI.TrackerDock
    local arr = CR.Navigation.Arrow
    local cfg = CR.Config

    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedCap = CR.Compat.CharacterAPI
    local savedCQL = _G.C_QuestLog
    local savedArrTarget = arr.target
    local savedBagSig = eb._lastQuestBagSig
    local savedObjSig = eb._lastQuestObjSig
    local savedFinSig = eb._lastQuestObjFinSig
    local savedDirty = eb.dirty
    local savedCommitted = cfg.GetCommittedPlan and cfg:GetCommittedPlan()
    local savedDigest = cfg._lastCommittedDigest

    -- 1) Live item-objective progress updates TrackerDock & Arrow even without itemID
    local graphObj = CR.Graph.QuestGraph:New()
    graphObj:AddQuestRecord({
        questID = 8111,
        name = "Haze of Evil",
        minLevel = 50,
        questLevel = 52,
        starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 40, coordSpace = "map" } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 40, y = 40, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "item", text = "0/5 Atal'ai Haze", locations = { { uiMapID = 1448, instanceID = 1, x = 45, y = 45, coordSpace = "map" } } },
        },
    })

    local liveObjs = {
        { text = "0/5 Atal'ai Haze", type = "item", numFulfilled = 0, numRequired = 5, finished = false },
    }
    _G.C_QuestLog = {
        GetQuestObjectives = function(qID)
            if qID == 8111 then return liveObjs end
            return {}
        end,
    }
    local pPos = { uiMapID = 1448, instanceID = 1, x = 40, y = 40, mapX = 40, mapY = 40, coordSpace = "map" }
    CR.Compat.CharacterAPI = { GetPosition = function() return pPos end }

    CR.lastSnapshot = {
        level = 52,
        faction = "Alliance",
        position = pPos,
        activeQuests = {
            [8111] = {
                questID = 8111,
                title = "Haze of Evil",
                isComplete = false,
                objectives = { { text = "0/5 Atal'ai Haze", numFulfilled = 0, numRequired = 5, finished = false } },
            },
        },
    }
    CR.currentPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = "auto|leveling|recommended",
        originInstanceID = 1,
        graph = graphObj,
        orderedNodes = { graphObj.nodes["obj:8111:1"] },
    }
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    eb.dirty = nil

    -- Prime baseline objective signatures
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "noop", "Initial baseline check returns noop and seeds objective sigs")

    -- Loot 3/5 quest items without any itemID on the graph node
    liveObjs = {
        { text = "3/5 Atal'ai Haze", type = "item", numFulfilled = 3, numRequired = 5, finished = false },
    }
    local progRes = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(progRes, "objective_progress", "Looting item-objective progress must return objective_progress without full solve")
    local dockLine = td:FormatNodeLine(CR.currentPlan.orderedNodes[1], CR.currentPlan.graph, CR.lastSnapshot)
    assertTrue(dockLine:find("Objective:", 1, true) ~= nil and dockLine:find("3/5 Atal'ai Haze", 1, true) == nil,
        "TrackerDock header must keep clean quest title without live 3/5 counter, got: " .. tostring(dockLine))
    local dockDetails = td:BuildTrackerObjectiveDetails(CR.currentPlan.orderedNodes[1], CR.currentPlan, CR.lastSnapshot)
    assertTrue(type(dockDetails) == "string" and dockDetails:find("3/5 Atal'ai Haze", 1, true) ~= nil,
        "TrackerDock details must show live 3/5 item progress, got: " .. tostring(dockDetails))
    assertEq(arr.target and arr.target.subtitle, nil,
        "Arrow target subtitle must stay minimal (nil), got: " .. tostring(arr.target and arr.target.subtitle))

    -- Complete 5/5 quest items -> marks dirty for full solve to turn-in
    liveObjs = {
        { text = "5/5 Atal'ai Haze", type = "item", numFulfilled = 5, numRequired = 5, finished = true },
    }
    local finRes = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(finRes, "full_solve", "Completing item objective (finished=true) must trigger full_solve to advance to turn-in")
    assertEq(eb.dirty, true, "Completing item objective must mark EventBus dirty")

    -- 2) Reload persistence: committedPlan survives nil CR.currentPlan (/reload) cleanly
    local reloadGraph = CR.Graph.QuestGraph:New()
    reloadGraph:AddQuestRecord({
        questID = 99601, name = "Committed Turnin", minLevel = 50, questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 80, y = 80, coordSpace = "map" } },
        finishers = { { uiMapID = 1448, instanceID = 1, x = 80, y = 80, coordSpace = "map" } },
        objectives = {},
    })
    reloadGraph:AddQuestRecord({
        questID = 99602, name = "Committed Obj", minLevel = 50, questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 75, y = 75, coordSpace = "map" } },
        objectives = { { kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 75, y = 75, coordSpace = "map" } } } },
    })
    reloadGraph:AddQuestRecord({
        questID = 99603, name = "Later Nearby Pickup", minLevel = 50, questLevel = 54,
        starters = { { uiMapID = 1448, instanceID = 1, x = 45, y = 45, coordSpace = "map" } },
        objectives = {},
    })
    local rCfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local rSig = rs:ComputeModeSignature(rCfg)
    cfg:SaveCommittedPlan({
        modeSignature = rSig,
        originInstanceID = 1,
        orderedNodes = {
            reloadGraph.nodes["turnin:99601"],
            reloadGraph.nodes["obj:99602:1"],
            reloadGraph.nodes["pickup:99603"],
        },
    })
    -- Simulate /reload: clear in-memory currentPlan and SaveCommittedPlan digest
    CR.currentPlan = nil
    cfg._lastCommittedDigest = nil
    local restoredCommitted = cfg:GetCommittedPlan()
    assertTrue(restoredCommitted ~= nil and #restoredCommitted.orderedNodes == 3, "Committed plan must persist in SavedVariables across reload")
    local snapReload = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 45, y = 45, mapX = 45, mapY = 45 },
        activeQuests = {
            [99601] = { questID = 99601, isComplete = true, objectives = {} },
            [99602] = { questID = 99602, isComplete = false, objectives = { { text = "0/5", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colR = CR.Graph.LiveCollapse:Collapse(reloadGraph, snapReload, {})
    local cluR = CR.Graph.SpatialCluster:Build(colR, false)
    local freshR = rs:CreateSolveJob(colR, cluR, snapReload, rCfg, CR.Navigation.TravelOracle):RunToCompletion()
    local reloadedPlan = rs:StabilizePlan(restoredCommitted, freshR, colR, snapReload, {
        forceReplan = false,
        modeSignature = rSig,
        oracle = CR.Navigation.TravelOracle,
    })
    assertEq(reloadedPlan.committedPreserved, true, "Reload with persisted committedPlan must preserve route commitment")
    assertEq(reloadedPlan.orderedNodes[1].id, "turnin:99601", "Reloaded plan must keep Step 1 turnin:99601 at top")
    assertEq(reloadedPlan.orderedNodes[2].id, "obj:99602:1", "Reloaded plan must keep Step 2 obj:99602:1 second")
    assertEq(reloadedPlan.orderedNodes[3].id, "pickup:99603", "Reloaded plan must keep Step 3 pickup:99603 third")

    -- 3) 2-Opt zig-zag elimination + precedence preservation + deterministic output
    local optGraph = CR.Graph.QuestGraph:New()
    optGraph:AddQuestRecord({ questID = 99701, name = "A", minLevel = 50, questLevel = 54, starters = { { uiMapID = 1448, instanceID = 1, x = 10, y = 50, coordSpace = "map" } }, objectives = {} })
    optGraph:AddQuestRecord({ questID = 99702, name = "B", minLevel = 50, questLevel = 54, starters = { { uiMapID = 1448, instanceID = 1, x = 90, y = 50, coordSpace = "map" } }, objectives = {} })
    optGraph:AddQuestRecord({ questID = 99703, name = "C", minLevel = 50, questLevel = 54, starters = { { uiMapID = 1448, instanceID = 1, x = 20, y = 50, coordSpace = "map" } }, objectives = {} })
    optGraph:AddQuestRecord({ questID = 99704, name = "D", minLevel = 50, questLevel = 54, starters = { { uiMapID = 1448, instanceID = 1, x = 95, y = 50, coordSpace = "map" } }, objectives = {} })
    local optSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 5, y = 50, mapX = 5, mapY = 50 },
        activeQuests = {}, completedQuests = {}, reputations = {},
    }
    local optCol = CR.Graph.LiveCollapse:Collapse(optGraph, optSnap, {})
    local zigzag = {
        optGraph.nodes["pickup:99701"], -- x=10
        optGraph.nodes["pickup:99702"], -- x=90 (zig-zag!)
        optGraph.nodes["pickup:99703"], -- x=20 (zig-zag!)
        optGraph.nodes["pickup:99704"], -- x=95
    }
    local polished = rs:PolishOrderWith2Opt(zigzag, optSnap.position, optCol, optSnap, CR.Navigation.TravelOracle)
    assertEq(polished[1].id, "pickup:99701", "2-opt must start at nearest stop x=10")
    assertEq(polished[2].id, "pickup:99703", "2-opt must uncross zig-zag so x=20 follows x=10")
    assertEq(polished[3].id, "pickup:99702", "2-opt must visit x=90 third")
    assertEq(polished[4].id, "pickup:99704", "2-opt must end at x=95 fourth")

    -- Restore globals cleanly
    eb._lastQuestBagSig = savedBagSig
    eb._lastQuestObjSig = savedObjSig
    eb._lastQuestObjFinSig = savedFinSig
    eb.dirty = savedDirty
    arr.target = savedArrTarget
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.Compat.CharacterAPI = savedCap
    _G.C_QuestLog = savedCQL
    if cfg.charDb then cfg.charDb.committedPlan = savedCommitted end
    cfg._lastCommittedDigest = savedDigest
end

print("[Test 35] Smart paths up to primary and secondary green objective borders + stuck-linear recovery")
do
    local CR = _G.ChronoRoute
    local eb = CR.EventBus
    local ml = CR.Navigation.MapLines
    local tp = CR.Navigation.TerrainPathfinder
    local arr = CR.Navigation.Arrow
    local guid = CR.Navigation.ObjectiveAreaGuidance
    local net = CR.Navigation.TravelNetwork

    local savedLibStub = _G.LibStub
    local savedSpawnOvr = guid._spawnQueryOverride
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedSteerKey = eb._lastSteerKey
    local savedSteerNode = eb._lastSteerNodeID
    local savedAreasKey = eb._lastAreasKey
    local savedAreasRes = eb._lastAreasResult

    guid:InvalidateCache()
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    eb._lastSteerKey = nil
    eb._lastSteerNodeID = nil
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil

    -- 1) Primary green-border fallbackGoal: interior coords & radial 6-12y probes fail (no_path),
    --    while green perimeter fallbackGoal yields curved smart road path trimmed cleanly to border.
    local g1 = CR.Graph.QuestGraph:New()
    g1:AddQuestRecord({
        questID = 99801,
        name = "Enraged Wildkin",
        minLevel = 53,
        questLevel = 59,
        starters = { { uiMapID = 1452, instanceID = 1, x = 52, y = 30, coordSpace = "map" } },
        finishers = { { uiMapID = 1452, instanceID = 1, x = 52, y = 30, coordSpace = "map" } },
        objectives = {
            {
                index = 1,
                kind = "kill",
                npcID = 7450,
                text = "0/1 Enraged Wildkin",
                locations = { { uiMapID = 1452, instanceID = 1, x = 61.4, y = 60.7, npcID = 7450, coordSpace = "map" } },
            },
        },
    })
    guid._spawnQueryOverride = function() return nil end
    local wInterior = net:ToWorldPos({ uiMapID = 1452, instanceID = 1, x = 61.4, y = 60.7, coordSpace = "map" })

    local mockLib1 = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                local dInt = math.sqrt(((to.x or 0) - wInterior.x) ^ 2 + ((to.y or 0) - wInterior.y) ^ 2)
                if dInt <= 20 then
                    return { state = "no_path" }
                end
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 720 },
                        { x = (from.x + to.x) * 0.5 + 80, y = (from.y + to.y) * 0.5 + 95, z = 720 },
                        { x = to.x, y = to.y, z = 720 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib1 end
        return nil
    end

    local snap1 = {
        flavor = "forever",
        faction = "Alliance",
        level = 58,
        onTaxi = false,
        position = { uiMapID = 1452, instanceID = 1, x = 48.0, y = 50.0, mapX = 48.0, mapY = 50.0, coordSpace = "map" },
        activeQuests = {
            [99801] = {
                questID = 99801,
                title = "Enraged Wildkin",
                isComplete = false,
                objectives = { { text = "0/1 Jaron's Supplies", numFulfilled = 0, numRequired = 1, finished = false } },
            },
        },
    }
    local plan1 = { mode = "auto", preset = "leveling", graph = g1, orderedNodes = { g1.nodes["obj:99801:1"] } }
    eb:DispatchPlan(plan1, snap1)

    assertTrue(type(ml.objectiveAreas) == "table" and ml.objectiveAreas[1] ~= nil, "Primary green objective border must be present")
    assertEq(tp.lastUsedApproach, true, "TerrainPathfinder must fall back to green border fallbackGoal when interior point fails")
    assertTrue(tp.activePath ~= nil and #tp.activePath >= 3, "TerrainPathfinder activePath must store the smart border route")
    local wPlayer1 = net:ToWorldPos(snap1.position)
    local linearMidY = (wPlayer1.y + (ml.rawPoints[#ml.rawPoints].y or wInterior.y)) * 0.5
    assertTrue(#ml.rawPoints >= 3, "Primary border fallbackGoal must produce curved smart path (" .. tostring(#ml.rawPoints) .. ")")
    assertTrue(math.abs((ml.rawPoints[2].y or 0) - linearMidY) > 40,
        "Primary rawPoints must follow smart curved road bend up to green border instead of linear line")
    local trimmedPrimary = ml:TrimPolylineAtArea(ml.rawPoints, ml.objectiveAreas[1])
    assertTrue(#trimmedPrimary >= 3, "TrimPolylineAtArea must retain smart bend up to green perimeter")

    -- 2) Secondary objective area gets smart A* branch path without clobbering primary _livePtsScratch
    guid:InvalidateCache()
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    eb._lastSteerKey = nil
    eb._lastSteerNodeID = nil
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil

    guid._spawnQueryOverride = function(entityID)
        if entityID == 7452 then
            return {
                [1452] = {
                    { 55.0, 55.0 }, { 57.0, 55.0 }, { 56.5, 57.5 },
                    { 73.0, 73.0 }, { 75.5, 73.5 }, { 74.0, 75.5 },
                },
            }
        end
        return nil
    end
    local g2 = CR.Graph.QuestGraph:New()
    g2:AddQuestRecord({
        questID = 99802,
        name = "Multi-Area Wildkin",
        minLevel = 53,
        questLevel = 59,
        starters = { { uiMapID = 1452, instanceID = 1, x = 52, y = 30, coordSpace = "map" } },
        finishers = { { uiMapID = 1452, instanceID = 1, x = 52, y = 30, coordSpace = "map" } },
        objectives = {
            {
                index = 1,
                kind = "kill",
                npcID = 7452,
                text = "0/5 Owlbeast",
                locations = { { uiMapID = 1452, instanceID = 1, x = 56.0, y = 56.0, npcID = 7452, coordSpace = "map" } },
            },
        },
    })
    local mockLib2 = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 720 },
                        { x = (from.x + to.x) * 0.5 - 60, y = (from.y + to.y) * 0.5 + 110, z = 720 },
                        { x = to.x, y = to.y, z = 720 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib2 end
        return nil
    end
    local snap2 = {
        flavor = "forever",
        faction = "Alliance",
        level = 58,
        onTaxi = false,
        position = { uiMapID = 1452, instanceID = 1, x = 40.0, y = 40.0, mapX = 40.0, mapY = 40.0, coordSpace = "map" },
        activeQuests = {
            [99802] = {
                questID = 99802,
                title = "Multi-Area Wildkin",
                isComplete = false,
                objectives = { { text = "0/5 Owlbeast", numFulfilled = 0, numRequired = 5, finished = false } },
            },
        },
    }
    local plan2 = { mode = "auto", preset = "leveling", graph = g2, orderedNodes = { g2.nodes["obj:99802:1"] } }
    eb:DispatchPlan(plan2, snap2)
    while tp:StepBranchJob(5) do end

    assertTrue(type(ml.objectiveAreas) == "table" and #ml.objectiveAreas == 2, "2 clusters must yield primary + secondary green borders")
    local secArea = ml.objectiveAreas[2]
    assertTrue(type(secArea._smartBranchPath) == "table" and #secArea._smartBranchPath >= 3,
        "Secondary area must receive smart curved branch path from TerrainPathfinder")
    local primaryLive = ml:BuildLivePoints(ml.smoothPoints, snap2.position)
    local savedPrim2X = primaryLive[2] and primaryLive[2].x
    local secBranchLive = ml:GetSecondaryBranchPoints(secArea, snap2.position)
    assertTrue(#secBranchLive >= 3, "GetSecondaryBranchPoints must return smart curved segments")
    assertEq(ml._livePtsScratch[2].x, savedPrim2X, "GetSecondaryBranchPoints must NOT overwrite primary _livePtsScratch")

    -- 3) Stuck-linear recovery via CheckOffPath when initial spawn fails and player steps onto walkable road
    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    eb._lastSteerKey = nil
    eb._lastSteerNodeID = nil
    local blockedPos = { uiMapID = 1452, instanceID = 1, x = 40.0, y = 40.0, mapX = 40.0, mapY = 40.0, coordSpace = "map" }
    local wBlocked = net:ToWorldPos(blockedPos)
    local movedPos = { uiMapID = 1452, instanceID = 1, x = 41.0, y = 40.0, mapX = 41.0, mapY = 40.0, coordSpace = "map" } -- 40y away (> 12y)
    local mockLib3 = {
        ForeverNavigation = {
            HasMap = function(inst) return inst == 1 end,
            Route = function(inst, from, to)
                local dStart = math.sqrt(((from.x or 0) - wBlocked.x) ^ 2 + ((from.y or 0) - wBlocked.y) ^ 2)
                if dStart < 5 then
                    return { state = "no_path" }
                end
                return {
                    state = "ready",
                    path = {
                        { x = from.x, y = from.y, z = 720 },
                        { x = (from.x + to.x) * 0.5 + 75, y = (from.y + to.y) * 0.5 - 85, z = 720 },
                        { x = to.x, y = to.y, z = 720 },
                    },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockLib3 end
        return nil
    end
    local snap3 = {
        flavor = "forever", faction = "Alliance", level = 58, onTaxi = false,
        position = blockedPos, activeQuests = snap2.activeQuests,
    }
    eb:DispatchPlan(plan2, snap3)
    assertEq(tp.activePath, nil, "Blocked starting point initially leaves activePath nil")
    assertTrue(tp.lastRequestedTo ~= nil, "Failed initial RequestPath records lastRequestedTo for recovery")
    local snapMoved = {
        flavor = "forever", faction = "Alliance", level = 58, onTaxi = false,
        position = movedPos, activeQuests = snap2.activeQuests,
    }
    local recovered = tp:CheckOffPath(movedPos, snapMoved)
    assertEq(recovered, true, "Moving >= 12y onto walkable ground triggers stuck-linear CheckOffPath retry")
    assertTrue(tp.activePath ~= nil and #tp.activePath >= 3, "Recovered CheckOffPath populates activePath")
    assertTrue(#ml.rawPoints >= 3, "Recovered CheckOffPath upgrades MapLines to smart curved path")

    tp:Cancel()
    tp:ClearCache()
    ml:Clear()
    arr:Clear()
    guid:InvalidateCache()
    guid._spawnQueryOverride = savedSpawnOvr
    _G.LibStub = savedLibStub
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    eb._lastSteerKey = savedSteerKey
    eb._lastSteerNodeID = savedSteerNode
    eb._lastAreasKey = savedAreasKey
    eb._lastAreasResult = savedAreasRes
end

print("[Test 36] Performance profiler, indexed O(1)-zone vendor lookup, zero-solve quest progress & SetObjectiveAreas guard")
do
    local CR = _G.ChronoRoute
    local prof = assert(CR.Profiler, "CR.Profiler required")
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local eb = assert(CR.EventBus, "EventBus required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local qapi = CR.Compat.QuestAPI

    local savedDbgStop = _G.debugprofilestop
    local savedPerfCfg = CR.Config:Get("perfMonitor")
    local savedPerfLog = _G.ChronoRouteDB and _G.ChronoRouteDB.perfLog
    local savedVrOvr = vr._serviceOverride
    local savedVrIdx = vr._indexByFlavor
    local savedLibStub = _G.LibStub
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedDirty = eb.dirty
    local savedAreasKey = eb._lastAreasKey
    local savedAreasRes = eb._lastAreasResult
    local savedGetActive = qapi.GetActiveQuests
    local savedArrTarget = arr.target
    local savedTravelPhase = ml.isTravelPhase

    -- 1) Profiler records stats & spikes >= 2.5ms into ChronoRouteDB.perfLog and /cr perf reset clears it
    CR.Config:Set("perfMonitor", true)
    local mockNow = 1000
    _G.debugprofilestop = function() return mockNow end
    prof:Reset()
    local pt0, pm0 = prof:Begin("TestSpikePhase", true)
    mockNow = 1004.5
    prof:End("TestSpikePhase", pt0, pm0, "test_detail")
    assertEq(_G.ChronoRouteDB.perfLog.stats["TestSpikePhase"].calls, 1, "Profiler must record 1 call")
    assertTrue(_G.ChronoRouteDB.perfLog.stats["TestSpikePhase"].maxMs >= 4.0, "Profiler must record >= 4.0ms maxMs")
    assertEq(#_G.ChronoRouteDB.perfLog.recentSpikes, 1, "Profiler must log spike >= 2.5ms")
    assertEq(_G.ChronoRouteDB.perfLog.recentSpikes[1].detail, "test_detail", "Profiler must retain spike detail")
    CR:HandleSlashCommand("perf reset")
    assertEq(next(_G.ChronoRouteDB.perfLog.stats), nil, "/cr perf reset must clear stats")
    assertEq(#_G.ChronoRouteDB.perfLog.recentSpikes, 0, "/cr perf reset must clear spikes")

    -- 2) VendorRouting byMap index scans <= 25 entries even with 2,100 vendors in other zones
    local bigServices = {}
    for i = 1, 2100 do
        bigServices[i] = { faction = "B", mapID = 1440, mapName = "Ashenvale", name = "Other" .. i, npcID = 70000 + i, service = "repair", x = 35.0, y = 50.0 }
    end
    bigServices[2101] = { faction = "B", mapID = 1452, mapName = "Winterspring", name = "FastNixx", npcID = 88888, service = "repair", x = 60.0, y = 38.0 }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return { serviceLocations = { forever = bigServices } }
        end
        return nil
    end
    vr._serviceOverride = nil
    vr._indexByFlavor = {}
    local foundV = vr:FindNearestVendor({ uiMapID = 1452, instanceID = 1, x = 60.1, y = 38.1, mapX = 60.1, mapY = 38.1, coordSpace = "map" }, "Alliance", "forever", true, 180)
    assertTrue(foundV ~= nil and foundV.npcID == 88888, "Indexed vendor lookup must locate current-zone vendor")
    assertTrue((vr._lastScanCount or 9999) <= 25, "byMap index must scan <= 25 entries instead of all 2100+ (" .. tostring(vr._lastScanCount) .. ")")

    -- 3) HandleQuestProgressUpdate distinguishes noop, in-place progress (no full solve!), and finished structural solve
    local qGraph = CR.Graph.QuestGraph:New()
    qGraph:AddQuestRecord({
        questID = 8201,
        name = "Winterfall Activity",
        minLevel = 54,
        questLevel = 56,
        objectives = { { index = 1, kind = "kill", text = "2/8 Winterfall Shaman slain" } },
    })
    local mockObjs = { { text = "2/8 Winterfall Shaman slain", numFulfilled = 2, numRequired = 8, finished = false } }
    qapi.GetActiveQuests = function()
        return {
            [8201] = {
                questID = 8201,
                title = "Winterfall Activity",
                isComplete = false,
                objectives = mockObjs,
            },
        }
    end
    CR.lastSnapshot = {
        level = 56,
        faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 65, y = 45, mapX = 65, mapY = 45, coordSpace = "map" },
        activeQuests = qapi:GetActiveQuests(),
    }
    CR.currentPlan = { mode = "auto", preset = "leveling", graph = qGraph, orderedNodes = { qGraph.nodes["obj:8201:1"] } }
    ml.isTravelPhase = false
    arr.target = { pos = CR.lastSnapshot.position, title = "Objective: Winterfall Activity", travelMode = "walk" }
    eb._lastAreasKey = "keep_me"
    eb._lastAreasResult = false
    eb.dirty = nil

    assertEq(eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE"), "noop", "Unchanged QUEST_LOG_UPDATE must return noop")
    assertEq(eb.dirty, nil, "Unchanged QUEST_LOG_UPDATE must not mark dirty")
    assertEq(eb._lastAreasKey, "keep_me", "Unchanged QUEST_LOG_UPDATE must keep area cache key")

    mockObjs = { { text = "3/8 Winterfall Shaman slain", numFulfilled = 3, numRequired = 8, finished = false } }
    assertEq(eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE"), "objective_progress", "Partial progress 2/8 -> 3/8 must update details without full solve or TrackerDock relayout")
    assertEq(arr.target.title, "Objective: Winterfall Activity", "Arrow title must stay clean quest header")
    assertEq(arr.target.subtitle, nil, "Arrow subtitle must stay minimal (nil)")
    local det36 = CR.UI.TrackerDock:BuildTrackerObjectiveDetails(CR.currentPlan.orderedNodes[1], CR.currentPlan, CR.lastSnapshot)
    assertTrue(type(det36) == "string" and det36:find("3/8 Winterfall Shaman slain", 1, true) ~= nil,
        "TrackerDock details must reflect updated 3/8 progress, got: " .. tostring(det36))
    assertEq(CR.lastSnapshot.activeQuests[8201].objectives[1].numFulfilled, 3, "Snapshot activeQuests must reflect 3/8 progress")
    assertEq(eb.dirty, nil, "Partial progress must not queue full solve")
    assertEq(eb._lastAreasKey, "keep_me", "Partial progress must preserve green objective area cache")

    mockObjs = { { text = "8/8 Winterfall Shaman slain", numFulfilled = 8, numRequired = 8, finished = true } }
    assertEq(eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE"), "full_solve", "Finished objective must trigger full solve")
    assertEq(eb._lastAreasKey, nil, "Finished objective must invalidate area cache key")
    assertEq(eb.dirty, true, "Finished objective must mark EventBus dirty")

    -- 4) MapLines:SetObjectiveAreas with same table reference preserves revision and static area cache
    ml:Clear()
    local areasRef = { { questID = 8201, outline = { { x = 1, y = 1 }, { x = 2, y = 1 }, { x = 2, y = 2 } } } }
    ml:SetObjectiveAreas(areasRef, true)
    local revBefore = ml._revision
    ml._staticAreaKeys["worldLineFrame"] = "cached_key"
    ml:SetObjectiveAreas(areasRef, true)
    assertEq(ml._revision, revBefore, "SetObjectiveAreas with identical table must not bump _revision")
    assertEq(ml._staticAreaKeys["worldLineFrame"], "cached_key", "SetObjectiveAreas with identical table must not clear _staticAreaKeys")
    ml:Clear()

    -- Restore globals cleanly
    _G.debugprofilestop = savedDbgStop
    CR.Config:Set("perfMonitor", savedPerfCfg)
    if _G.ChronoRouteDB then _G.ChronoRouteDB.perfLog = savedPerfLog end
    vr._serviceOverride = savedVrOvr
    vr._indexByFlavor = savedVrIdx or {}
    _G.LibStub = savedLibStub
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    eb.dirty = savedDirty
    eb._lastAreasKey = savedAreasKey
    eb._lastAreasResult = savedAreasRes
    qapi.GetActiveQuests = savedGetActive
    arr.target = savedArrTarget
    ml.isTravelPhase = savedTravelPhase
end

print("[Test 37] Connected-graph theory: WCC/DAG closure, Bellman corridor, GTSP multi-loc, Hub batching, SOP Or-opt, 1-PDTSP cap")
do
    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local scoring = assert(CR.Solver.Scoring, "Scoring required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")

    -- 1) Weakly Connected Components + Diamond-DAG shortest-hop deduplication
    local diamond = qg:New():BuildFromRecords({
        [91001] = { questID = 91001, name = "Root Bottleneck", minLevel = 50, questLevel = 54, rewardXP = 1000, starters = { { uiMapID = 1448, instanceID = 1, x = 20, y = 20, coordSpace = "map" } } },
        [91002] = { questID = 91002, name = "Branch L", minLevel = 50, questLevel = 54, rewardXP = 1000, prereqAll = { 91001 }, starters = { { uiMapID = 1448, instanceID = 1, x = 25, y = 20, coordSpace = "map" } } },
        [91003] = { questID = 91003, name = "Branch R", minLevel = 50, questLevel = 54, rewardXP = 1000, prereqAll = { 91001 }, starters = { { uiMapID = 1448, instanceID = 1, x = 30, y = 20, coordSpace = "map" } } },
        [91004] = { questID = 91004, name = "Diamond Sink", minLevel = 50, questLevel = 54, rewardXP = 1000, prereqAll = { 91002, 91003 }, starters = { { uiMapID = 1448, instanceID = 1, x = 35, y = 20, coordSpace = "map" } } },
        [91005] = { questID = 91005, name = "Standalone Quest", minLevel = 50, questLevel = 54, rewardXP = 1000, starters = { { uiMapID = 1448, instanceID = 1, x = 60, y = 60, coordSpace = "map" } } },
    })
    assertEq(diamond.quests[91001].componentID, 91001, "Diamond root componentID must be canonical min ID 91001")
    assertEq(diamond.quests[91004].componentID, 91001, "Diamond sink must share componentID 91001")
    assertEq(diamond.quests[91001].componentSize, 4, "Diamond component size must be 4")
    assertEq(diamond.quests[91005].componentID, 91005, "Isolated quest must form its own component")
    assertEq(diamond.quests[91005].componentSize, 1, "Isolated quest component size must be 1")
    assertEq(diamond.quests[91001].downstreamCount, 3, "Diamond root must count 3 unique reachable descendants (no double count)")
    assertEq(diamond.quests[91001].chainDepth, 3, "Diamond root chain depth must be 3")
    assertEq(diamond.quests[91001].isChainBottleneck, true, "Diamond root with >= 2 descendants must be marked bottleneck")
    assertEq(diamond.quests[91001].downstreamXP, 2750, "Diamond downstreamXP must equal 1000 + 1000 + 0.75*1000 = 2750")

    -- 2) Cross-zone world-metric clustering + 2-hop Bellman connected corridor beats isolated dead-end
    local crossZoneG = qg:New():BuildFromRecords({
        [91011] = { questID = 91011, name = "Felwood Side Hub", minLevel = 50, questLevel = 54, zoneMapID = 1448, instanceID = 1, starters = { { uiMapID = 1448, instanceID = 1, x = 6400, y = -2000, _isWorld = true } } },
        [91012] = { questID = 91012, name = "Moonglade Side Hub", minLevel = 50, questLevel = 54, zoneMapID = 1450, instanceID = 1, starters = { { uiMapID = 1450, instanceID = 1, x = 6420, y = -2000, _isWorld = true } } },
    })
    local crossSnap = { level = 54, faction = "Alliance", position = { uiMapID = 1448, instanceID = 1, x = 6350, y = -2000, _isWorld = true }, activeQuests = {}, completedQuests = {}, reputations = {} }
    local crossCol = lc:Collapse(crossZoneG, crossSnap, {})
    local crossClusters = sc:Build(crossCol, false)
    assertEq(#crossClusters, 1, "Two border hubs 20y apart across uiMapID 1448/1450 must merge into 1 world-metric cluster")

    local corrG = qg:New():BuildFromRecords({
        [91101] = { questID = 91101, name = "Dead-End Pocket", minLevel = 50, questLevel = 54, rewardXP = 5200, starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 20, coordSpace = "map" } }, objectives = {} },
        [91102] = { questID = 91102, name = "Corridor Step 1", minLevel = 50, questLevel = 54, rewardXP = 4900, starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 60, coordSpace = "map" } }, objectives = {} },
        [91103] = { questID = 91103, name = "Corridor Step 2", minLevel = 50, questLevel = 54, rewardXP = 6000, starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 66, coordSpace = "map" } }, objectives = {} },
        [91104] = { questID = 91104, name = "Corridor Step 3", minLevel = 50, questLevel = 54, rewardXP = 6000, starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 72, coordSpace = "map" } }, objectives = {} },
    })
    local corrSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 40, y = 40, mapX = 40, mapY = 40, coordSpace = "map" },
        activeQuests = {}, completedQuests = {}, reputations = {},
    }
    local corrCol = lc:Collapse(corrG, corrSnap, {})
    local corrClusters = sc:Build(corrCol, false)
    local byQCluster = {}
    for _, clu in ipairs(corrClusters) do
        for qID in pairs(clu.quests or {}) do byQCluster[qID] = clu end
    end
    local cfgAuto = { mode = "auto", autoPreset = "leveling" }
    local deadScore = scoring:ScoreCluster(byQCluster[91101], corrSnap.position, corrSnap, cfgAuto, oracle, corrCol)
    local entryScore = scoring:ScoreCluster(byQCluster[91102], corrSnap.position, corrSnap, cfgAuto, oracle, corrCol)
    assertTrue(deadScore > entryScore, "Myopic 1-hop ScoreCluster sees isolated 5200 XP pocket above 4900 XP entry")
    local ranked = scoring:RankClusters(corrClusters, corrSnap.position, corrSnap, cfgAuto, oracle, corrCol)
    assertTrue(ranked[1].cluster ~= byQCluster[91101], "2-hop Bellman corridor RankClusters must rank connected corridor above isolated dead-end")
    -- Test equidistant horizon prioritization without reverse 1D TSP geometry:
    -- Corridor entry (40,60) + fillers occupy top 25 macro window while distant/weaker isolated pocket (10,20) drops behind corridor
    local horizonRecs = {}
    horizonRecs[91101] = { questID = 91101, name = "Isolated Dead-End Pocket", minLevel = 50, questLevel = 54, rewardXP = 4200, starters = { { uiMapID = 1448, instanceID = 1, x = 20, y = 20, coordSpace = "map" } }, objectives = {} }
    horizonRecs[91102] = { questID = 91102, name = "Corridor Entry", minLevel = 50, questLevel = 54, rewardXP = 4900, starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 58, coordSpace = "map" } }, objectives = {} }
    for idx = 1, 27 do
        local qid = 91110 + idx
        local row = math.floor((idx - 1) / 9)
        local col = (idx - 1) % 9
        horizonRecs[qid] = {
            questID = qid,
            name = "Dense Corridor Hub " .. idx,
            minLevel = 50,
            questLevel = 54,
            rewardXP = 6000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 40 + col * 2.5, y = 60 + row * 2.5, coordSpace = "map" } },
            objectives = {},
        }
    end
    local hGraph = qg:New():BuildFromRecords(horizonRecs)
    local hCol = lc:Collapse(hGraph, corrSnap, {})
    local hClu = sc:Build(hCol, false)
    local hPlan = rs:CreateSolveJob(hCol, hClu, corrSnap, cfgAuto, oracle):RunToCompletion()
    assertTrue(#hClu >= 26, "2.5-map-pct grid must form >= 26 separate clusters (" .. tostring(#hClu) .. ")")
    assertNotContainsNode(hPlan.orderedNodes, "pickup:91101", "Macro 25-cluster horizon with Bellman corridor ranking must omit low-value dead-end pocket 91101")
    assertTrue(hPlan.orderedNodes[1] and hPlan.orderedNodes[1].questID ~= 91101, "RouteSolver must route into the connected dense corridor")

    -- 3) GTSP Multi-Location Spawn Selection picks nearest spawn rather than hardcoded locs[1]
    local gtspG = qg:New():BuildFromRecords({
        [91201] = {
            questID = 91201, name = "Multi-Spawn Boars", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 22, y = 20, coordSpace = "map" } },
            objectives = {
                {
                    index = 1, kind = "kill", text = "0/5 Boars",
                    locations = {
                        { uiMapID = 1448, instanceID = 1, x = 88, y = 88, coordSpace = "map" }, -- Far decoy locs[1]!
                        { uiMapID = 1448, instanceID = 1, x = 22, y = 20, coordSpace = "map" }, -- Right beside player!
                    },
                },
            },
        },
        [91202] = {
            questID = 91202, name = "Medium Walk Wolves", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 45, y = 20, coordSpace = "map" } },
            objectives = {
                {
                    index = 1, kind = "kill", text = "0/5 Wolves",
                    locations = { { uiMapID = 1448, instanceID = 1, x = 45, y = 20, coordSpace = "map" } },
                },
            },
        },
    })
    local gtspSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 20, y = 20, mapX = 20, mapY = 20, coordSpace = "map" },
        activeQuests = {
            [91201] = { questID = 91201, title = "Multi-Spawn Boars", isComplete = false, objectives = { { text = "0/5 Boars", finished = false } } },
            [91202] = { questID = 91202, title = "Medium Walk Wolves", isComplete = false, objectives = { { text = "0/5 Wolves", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local gtspCol = lc:Collapse(gtspG, gtspSnap, {})
    local gtspClu = sc:Build(gtspCol, false)
    local gtspPlan = rs:CreateSolveJob(gtspCol, gtspClu, gtspSnap, cfgAuto, oracle):RunToCompletion()
    assertEq(gtspPlan.orderedNodes[1].id, "obj:91201:1", "GTSP selection must choose nearby spawn locs[2] and route obj:91201:1 first")

    -- 4) Hub-Spoke Co-Finisher Batching & SOP Or-opt block relocation (where 2-opt reversal is precedence-invalid)
    local hubG = qg:New():BuildFromRecords({
        [91301] = {
            questID = 91301, name = "Complete Hub Quest", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 55, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 50, y = 55, coordSpace = "map" } },
            objectives = {},
        },
        [91302] = {
            questID = 91302, name = "Field Objective To Same Hub", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 55, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 50, y = 55, coordSpace = "map" } },
            objectives = {
                { index = 1, kind = "kill", estimatedWorkSeconds = 20, locations = { { uiMapID = 1448, instanceID = 1, x = 52, y = 43, coordSpace = "map" } } },
            },
        },
        [91303] = {
            questID = 91303, name = "Field Chain Pickup+Obj", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 15, y = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 80, y = 50, coordSpace = "map" } },
            objectives = {
                { index = 1, kind = "kill", estimatedWorkSeconds = 15, locations = { { uiMapID = 1448, instanceID = 1, x = 18, y = 50, coordSpace = "map" } } },
            },
        },
    })
    local hubSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 50, y = 45, mapX = 50, mapY = 45, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [91301] = { questID = 91301, isComplete = true, objectives = {} },
            [91302] = { questID = 91302, isComplete = false, objectives = { { text = "0/3 Mobs", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local hubCol = lc:Collapse(hubG, hubSnap, { targetSet = { [91301] = true, [91302] = true } })
    local hubClu = sc:Build(hubCol, true)
    local hubPlan = rs:CreateSolveJob(hubCol, hubClu, hubSnap, { mode = "target", targetSubMode = "focused", targetQuests = { 91301, 91302 } }, oracle):RunToCompletion()
    assertEq(hubPlan.orderedNodes[1].id, "obj:91302:1", "Hub-spoke batching must finish nearby field obj:91302:1 before going to Hub (50,55) for both turnins")

    -- Scenario B: Direct PolishOrderWithSOP where [pickup:91303, obj:91303:1] cannot be reversed by 2-opt
    local sopG = qg:New():BuildFromRecords({
        [91301] = hubG.quests[91301],
        [91302] = hubG.quests[91302],
        [91303] = hubG.quests[91303],
    })
    -- Override 91301/91302 finishers to (80,50) to match 1D East Hub layout cleanly
    sopG.nodes["turnin:91301"].locations = { { uiMapID = 1448, instanceID = 1, x = 80, y = 50, coordSpace = "map" } }
    sopG.nodes["turnin:91302"].locations = { { uiMapID = 1448, instanceID = 1, x = 80, y = 50, coordSpace = "map" } }
    local sopSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 10, y = 50, mapX = 10, mapY = 50, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [91301] = { questID = 91301, isComplete = true, objectives = {} },
            [91302] = { questID = 91302, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {},
    }
    local sopCol = lc:Collapse(sopG, sopSnap, {})
    local badSeq = {
        sopG.nodes["turnin:91301"],   -- Hub x=80 (forced backtrack!)
        sopG.nodes["pickup:91303"],   -- Field x=15
        sopG.nodes["obj:91303:1"],    -- Field x=18
        sopG.nodes["turnin:91302"],   -- Hub x=80
    }
    local sopPolished = rs:PolishOrderWithSOP(badSeq, sopSnap.position, sopCol, sopSnap, oracle)
    assertEq(sopPolished[1].id, "pickup:91303", "SOP Or-opt must relocate West field block ahead of East turnin:91301 without reversing pickup->obj order")
    assertEq(sopPolished[2].id, "obj:91303:1", "SOP Or-opt must preserve pickup->obj precedence inside relocated block")

    -- 5) 1-PDTSP Quest-Log Capacity Feasibility at 40/40 Cap
    local capG = qg:New():BuildFromRecords({
        [91401] = { questID = 91401, name = "Underfoot Full-Cap Pickup", minLevel = 50, questLevel = 54, rewardXP = 4000, starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 50, coordSpace = "map" } }, objectives = {} },
        [91402] = { questID = 91402, name = "Free Slot Turnin", minLevel = 50, questLevel = 54, rewardXP = 4000, starters = { { uiMapID = 1448, instanceID = 1, x = 53, y = 50, coordSpace = "map" } }, finishers = { { uiMapID = 1448, instanceID = 1, x = 53, y = 50, coordSpace = "map" } }, objectives = {} },
    })
    local capSnap = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 50, y = 50, mapX = 50, mapY = 50, coordSpace = "map" },
        questLogCap = 40, questLogCount = 40, freeLogSlots = 0,
        activeQuests = {
            [91402] = { questID = 91402, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {},
    }
    local capCol = lc:Collapse(capG, capSnap, { targetSet = { [91401] = true, [91402] = true } })
    local capClu = sc:Build(capCol, true)
    local capPlan = rs:CreateSolveJob(capCol, capClu, capSnap, { mode = "target", targetSubMode = "recommended", targetQuests = { 91401, 91402 } }, oracle):RunToCompletion()
    assertEq(capPlan.orderedNodes[1].id, "turnin:91402", "At 40/40 cap, 1-PDTSP solver must schedule turnin:91402 before underfoot pickup:91401")
    assertEq(capPlan.orderedNodes[2].id, "pickup:91401", "After turn-in frees a slot (39/40), pickup:91401 becomes Step #2")
end

print("[Test 38] Recalculate route priority on newly accepted quests and post-turn-in follow-up quests")
do
    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local cfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local modeSig = rs:ComputeModeSignature(cfg)

    -- 1) Picking up a nearby new quest reprioritizes it ahead of committed route steps (even when #kept <= 4)
    local gNear = qg:New():BuildFromRecords({
        [91501] = {
            questID = 91501, name = "East Camp A", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 75, y = 48, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 75, y = 48, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 68, y = 42, coordSpace = "map" } } } },
        },
        [91502] = {
            questID = 91502, name = "East Camp B", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 75, y = 48, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 75, y = 48, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 72, y = 46, coordSpace = "map" } } } },
        },
        [91503] = {
            questID = 91503, name = "Underfoot New Quest", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 40, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 54, y = 41, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 52, y = 40, coordSpace = "map" } } } },
        },
    })
    local prevPlanNear = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gNear,
        activeQuestIDs = { 91501, 91502 },
        orderedNodes = {
            gNear.nodes["obj:91501:1"],
            gNear.nodes["obj:91502:1"],
            gNear.nodes["turnin:91501"],
            gNear.nodes["turnin:91502"],
        },
    }
    local snapAcceptNear = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 50, y = 40, mapX = 50, mapY = 40, coordSpace = "map" },
        activeQuests = {
            [91501] = { questID = 91501, isComplete = false, objectives = { { text = "0/5 A", finished = false } } },
            [91502] = { questID = 91502, isComplete = false, objectives = { { text = "0/5 B", finished = false } } },
            [91503] = { questID = 91503, isComplete = false, objectives = { { text = "0/5 Near", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colNear = lc:Collapse(gNear, snapAcceptNear, {})
    local cluNear = sc:Build(colNear, false)
    local freshNear = rs:CreateSolveJob(colNear, cluNear, snapAcceptNear, cfg, oracle):RunToCompletion()
    local stabNear = rs:StabilizePlan(prevPlanNear, freshNear, colNear, snapAcceptNear, {
        forceReplan = false, modeSignature = modeSig, oracle = oracle,
    })
    assertEq(stabNear.orderedNodes[1].id, "obj:91503:1", "Newly accepted nearby quest objective must promote to Step #1")
    local idxMap1 = {}
    for i, n in ipairs(stabNear.orderedNodes) do idxMap1[n.id] = i end
    assertTrue(idxMap1["obj:91501:1"] < idxMap1["obj:91502:1"], "Existing committed steps A and B must preserve relative order")

    -- Target Recommended mode includes pending turnin:91503 -> both obj:91503:1 and turnin:91503 promote ahead of East A & B
    local cfgTargetRec = { mode = "target", autoPreset = "leveling", targetSubMode = "recommended", targetQuests = { 91501, 91502 } }
    local targetSig = rs:ComputeModeSignature(cfgTargetRec)
    local prevTargetNear = {
        mode = "target", preset = "leveling", subMode = "recommended", modeSignature = targetSig, originInstanceID = 1,
        graph = gNear, activeQuestIDs = { 91501, 91502 },
        orderedNodes = { gNear.nodes["obj:91501:1"], gNear.nodes["obj:91502:1"], gNear.nodes["turnin:91501"], gNear.nodes["turnin:91502"] },
    }
    local colTargetNear = lc:Collapse(gNear, snapAcceptNear, { targetSet = { [91501] = true, [91502] = true } })
    local cluTargetNear = sc:Build(colTargetNear, true)
    local freshTargetNear = rs:CreateSolveJob(colTargetNear, cluTargetNear, snapAcceptNear, cfgTargetRec, oracle):RunToCompletion()
    local stabTargetNear = rs:StabilizePlan(prevTargetNear, freshTargetNear, colTargetNear, snapAcceptNear, {
        forceReplan = false, modeSignature = targetSig, oracle = oracle,
    })
    assertEq(stabTargetNear.orderedNodes[1].id, "obj:91503:1", "Target Recommended must promote newly accepted obj:91503:1 to Step #1")
    assertEq(stabTargetNear.orderedNodes[2].id, "turnin:91503", "Target Recommended must promote coupled turnin:91503 ahead of East steps")

    -- 2) Picking up a distant new quest weaves it after closer committed local steps
    local gFar = qg:New():BuildFromRecords({
        [91504] = {
            questID = 91504, name = "Local Committed", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 54, y = 41, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 54, y = 41, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 52, y = 40, coordSpace = "map" } } } },
        },
        [91505] = {
            questID = 91505, name = "Far Edge New Quest", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 40, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 50, y = 93, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 50, y = 92, coordSpace = "map" } } } },
        },
    })
    local prevPlanFar = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gFar,
        activeQuestIDs = { 91504 },
        orderedNodes = {
            gFar.nodes["obj:91504:1"],
            gFar.nodes["turnin:91504"],
        },
    }
    local snapAcceptFar = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 50, y = 40, mapX = 50, mapY = 40, coordSpace = "map" },
        activeQuests = {
            [91504] = { questID = 91504, isComplete = false, objectives = { { text = "0/5 Local", finished = false } } },
            [91505] = { questID = 91505, isComplete = false, objectives = { { text = "0/5 Far", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colFar = lc:Collapse(gFar, snapAcceptFar, {})
    local cluFar = sc:Build(colFar, false)
    local freshFar = rs:CreateSolveJob(colFar, cluFar, snapAcceptFar, cfg, oracle):RunToCompletion()
    local stabFar = rs:StabilizePlan(prevPlanFar, freshFar, colFar, snapAcceptFar, {
        forceReplan = false, modeSignature = modeSig, oracle = oracle,
    })
    assertEq(stabFar.orderedNodes[1].id, "obj:91504:1", "Local committed objective must remain Step #1 ahead of distant new quest")
    assertEq(stabFar.orderedNodes[2].id, "turnin:91504", "Local committed turnin must remain Step #2 ahead of distant new quest")

    -- 3) Turning in a quest immediately caches completion (bypassing IsQuestFlaggedCompleted lag),
    --    promotes its follow-up pickup to Step #1, and upon accept promotes follow-up obj -> turnin ahead of East route
    local savedCQL = _G.C_QuestLog
    _G.C_QuestLog = {
        IsQuestFlaggedCompleted = function() return false end, -- Simulate API flag lag after QUEST_TURNED_IN
    }
    qapi:ClearRecentlyCompleted()
    qapi:MarkQuestCompleted(91511)
    assertEq(qapi:IsQuestCompleted(91511), true, "QuestAPI:IsQuestCompleted must immediately recognize just-turned-in quest 91511")

    local gFollow = qg:New():BuildFromRecords({
        [91511] = {
            questID = 91511, name = "Turnin Anchor", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 31, y = 45, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 31, y = 45, coordSpace = "map" } },
            objectives = {},
        },
        [91512] = {
            questID = 91512, name = "Follow-Up Quest", minLevel = 50, questLevel = 54, rewardXP = 4500,
            prereqAll = { 91511 },
            starters = { { uiMapID = 1448, instanceID = 1, x = 31, y = 45, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 31, y = 45, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 34, y = 44, coordSpace = "map" } } } },
        },
        [91513] = {
            questID = 91513, name = "East Quest 1", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 62, y = 37, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 62, y = 37, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 65, y = 40, coordSpace = "map" } } } },
        },
        [91514] = {
            questID = 91514, name = "East Quest 2", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 62, y = 37, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 62, y = 37, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 68, y = 45, coordSpace = "map" } } } },
        },
    })
    local prevTurninPlan = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gFollow,
        activeQuestIDs = { 91511, 91513, 91514 },
        orderedNodes = {
            gFollow.nodes["turnin:91511"],
            gFollow.nodes["obj:91513:1"],
            gFollow.nodes["obj:91514:1"],
            gFollow.nodes["turnin:91513"],
        },
    }
    local snapAfterTurnin = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 31, y = 45, mapX = 31, mapY = 45, coordSpace = "map" },
        activeQuests = {
            [91513] = { questID = 91513, isComplete = false, objectives = { { text = "0/5 E1", finished = false } } },
            [91514] = { questID = 91514, isComplete = false, objectives = { { text = "0/5 E2", finished = false } } },
        },
        completedQuests = nil, -- Intentionally nil so LiveCollapse & StabilizePlan query QuestAPI:IsQuestCompleted
        reputations = {},
    }
    local colTurn = lc:Collapse(gFollow, snapAfterTurnin, {})
    local cluTurn = sc:Build(colTurn, false)
    local freshTurn = rs:CreateSolveJob(colTurn, cluTurn, snapAfterTurnin, cfg, oracle):RunToCompletion()
    local stabTurn = rs:StabilizePlan(prevTurninPlan, freshTurn, colTurn, snapAfterTurnin, {
        forceReplan = false, modeSignature = modeSig, oracle = oracle,
    })
    assertEq(stabTurn.orderedNodes[1].id, "pickup:91512", "Follow-up pickup:91512 right at turnin NPC must become Step #1 before East steps")

    -- Accept follow-up 91512 -> obj:91512:1 (34,44) -> turnin:91512 (31,45) schedule before East ride (65,40)
    local snapFollowAccept = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 31, y = 45, mapX = 31, mapY = 45, coordSpace = "map" },
        activeQuests = {
            [91512] = { questID = 91512, isComplete = false, objectives = { { text = "0/5 Follow", finished = false } } },
            [91513] = { questID = 91513, isComplete = false, objectives = { { text = "0/5 E1", finished = false } } },
            [91514] = { questID = 91514, isComplete = false, objectives = { { text = "0/5 E2", finished = false } } },
        },
        completedQuests = nil,
        reputations = {},
    }
    local colFA = lc:Collapse(gFollow, snapFollowAccept, {})
    local cluFA = sc:Build(colFA, false)
    local freshFA = rs:CreateSolveJob(colFA, cluFA, snapFollowAccept, cfg, oracle):RunToCompletion()
    local stabFA = rs:StabilizePlan(stabTurn, freshFA, colFA, snapFollowAccept, {
        forceReplan = false, modeSignature = modeSig, oracle = oracle,
    })
    assertEq(stabFA.orderedNodes[1].id, "obj:91512:1", "Accepted follow-up objective near hub must become Step #1 ahead of East steps")
    assertEq(stabFA.orderedNodes[2].id, "obj:91513:1", "East committed step follows accepted follow-up objective cleanly")

    -- Complete follow-up 91512 objective -> turnin:91512 becomes Step #1 ahead of East steps
    local snapFollowDone = {
        level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 34, y = 44, mapX = 34, mapY = 44, coordSpace = "map" },
        activeQuests = {
            [91512] = { questID = 91512, isComplete = true, objectives = { { text = "5/5 Follow", finished = true } } },
            [91513] = { questID = 91513, isComplete = false, objectives = { { text = "0/5 E1", finished = false } } },
            [91514] = { questID = 91514, isComplete = false, objectives = { { text = "0/5 E2", finished = false } } },
        },
        completedQuests = nil,
        reputations = {},
    }
    local colFD = lc:Collapse(gFollow, snapFollowDone, {})
    local cluFD = sc:Build(colFD, false)
    local freshFD = rs:CreateSolveJob(colFD, cluFD, snapFollowDone, cfg, oracle):RunToCompletion()
    local stabFD = rs:StabilizePlan(stabFA, freshFD, colFD, snapFollowDone, {
        forceReplan = false, modeSignature = modeSig, oracle = oracle,
    })
    assertEq(stabFD.orderedNodes[1].id, "turnin:91512", "Ready follow-up turnin at nearby hub must precede distant East steps")
    assertEq(stabFD.orderedNodes[2].id, "obj:91513:1", "East committed step follows follow-up turnin cleanly")

    qapi:ClearRecentlyCompleted()
    _G.C_QuestLog = savedCQL
end

print("[Test 39] Strategic Hearthstone binding, cooldown conservation, Astral Recall & one-shot SOP spiral")
do
    local CR = _G.ChronoRoute
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local hr = assert(CR.Automation.HearthstoneRouting, "HearthstoneRouting required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    local savedHrOvr = hr._serviceOverride
    local savedGetCD = _G.GetItemCooldown
    local savedSpellCD = _G.GetSpellCooldown
    local savedIsSpell = _G.IsPlayerSpell
    local savedGetTime = _G.GetTime

    hr._serviceOverride = nil
    hr._indexByFlavor = {}
    oracle:ClearCache()

    -- 1) Cooldown conservation: do NOT burn Hearthstone on short walk (< 500y / < 90s saved)
    local everlookPos = { uiMapID = 1452, instanceID = 1, x = 61.3, y = 38.8, mapX = 61.3, mapY = 38.8, coordSpace = "map" }
    local shortFrom = { uiMapID = 1452, instanceID = 1, x = 60.0, y = 41.0, mapX = 60.0, mapY = 41.0, coordSpace = "map" }
    local snapShort = {
        flavor = "forever", faction = "Alliance", level = 56,
        hearthReady = true, hearthBindLocation = "Everlook", hearthBindMapID = 1452, hearthBindPos = everlookPos,
        knownFlightNodes = {},
    }
    local jShort = oracle:PlanJourney(shortFrom, everlookPos, snapShort)
    assertEq(jShort.mode, "walk", "Hearthstone must be conserved on short walk < 500y")

    -- Long return from South Winterspring (55, 78) -> Everlook MUST use Hearthstone and save >= 90s
    local southField = { uiMapID = 1452, instanceID = 1, x = 55.0, y = 78.0, mapX = 55.0, mapY = 78.0, coordSpace = "map" }
    local jLong = oracle:PlanJourney(southField, everlookPos, snapShort)
    assertEq(jLong.mode, "hearth", "Hearthstone must be used for long return >= 90s savings")
    assertTrue((jLong.savedSeconds or 0) >= 90, "Long return must report savedSeconds >= 90")

    -- Shaman Astral Recall fallback when Hearthstone is on cooldown
    _G.GetTime = function() return 1000 end
    _G.GetItemCooldown = function(id)
        if id == 6948 then return 900, 3600 end
        return 0, 0
    end
    _G.IsPlayerSpell = function(id) return id == 556 end
    _G.GetSpellCooldown = function(id)
        if id == 556 then return 0, 0 end
        return 0, 0
    end
    local cdReady, cdRem, _, cdSrc, cdID = cap:GetHearthstoneCooldown()
    assertEq(cdReady, true, "Shaman Astral Recall ready must report hearth available when item 6948 is on CD")
    assertEq(cdRem, 0, "Ready Astral Recall remaining cooldown must be 0")
    assertEq(cdSrc, "spell", "Astral Recall sourceKind must be spell")
    assertEq(cdID, 556, "Astral Recall spell ID must be 556")
    snapShort.hearthSourceKind = cdSrc
    snapShort.hearthSourceID = cdID
    local jAR = oracle:PlanJourney(southField, everlookPos, snapShort)
    assertEq(jAR.mode, "hearth", "Ready Astral Recall must substitute for on-CD Hearthstone")
    assertTrue(jAR.legs[1].label:find("Astral Recall", 1, true) ~= nil, "Leg label must mention Astral Recall, got: " .. tostring(jAR.legs[1].label))
    snapShort.hearthSourceKind = nil
    snapShort.hearthSourceID = nil

    -- 2) HearthstoneRouting bind recommendation & guards
    local gBind = qg:New():BuildFromRecords({
        [92001] = {
            questID = 92001, name = "South Winterspring Loop", minLevel = 54, questLevel = 58, rewardXP = 5000,
            starters = { everlookPos }, finishers = { everlookPos },
            objectives = { { index = 1, kind = "kill", estimatedWorkSeconds = 120, locations = { southField } } },
        },
    })
    local bindPlan = {
        graph = gBind,
        orderedNodes = { gBind.nodes["obj:92001:1"], gBind.nodes["turnin:92001"] },
    }
    local snapUnbound = {
        flavor = "forever", faction = "Alliance", level = 58,
        position = { uiMapID = 1452, instanceID = 1, x = 60.8, y = 39.0, mapX = 60.8, mapY = 39.0, coordSpace = "map" },
        hearthReady = true, hearthCooldownRemaining = 0,
        activeQuests = { [92001] = { questID = 92001, isComplete = false, objectives = { { text = "0/10", finished = false } } } },
    }
    local pBind = hr:InjectBindStep({ graph = gBind, orderedNodes = { gBind.nodes["obj:92001:1"], gBind.nodes["turnin:92001"] } }, snapUnbound, nil, oracle)
    assertEq(pBind.orderedNodes[1].kind, "bind_hearth", "Unbound player at Everlook inn with South loop must get bind_hearth Step #1")
    assertTrue((pBind.orderedNodes[1].savedSeconds or 0) >= 90, "Bind recommendation must estimate >= 90s return savings")
    assertEq(ml:GetRouteStyle("bind_hearth").badge, "HS", "bind_hearth style badge must be HS")
    local bindTitle = td:FormatNodeLine(pBind.orderedNodes[1], gBind, snapUnbound)
    assertTrue(bindTitle:find("Bind Hearthstone", 1, true) ~= nil, "TrackerDock must format bind_hearth title, got: " .. tostring(bindTitle))

    -- Already bound -> suppressed
    snapUnbound.hearthBindPos = everlookPos
    snapUnbound.hearthBindLocation = "Everlook"
    local pBoundSkip = hr:InjectBindStep({ graph = gBind, orderedNodes = { gBind.nodes["obj:92001:1"], gBind.nodes["turnin:92001"] } }, snapUnbound, nil, oracle)
    assertEq(pBoundSkip.orderedNodes[1].id, "obj:92001:1", "Already-bound player must NOT receive duplicate bind prompt")

    -- Existing better bind protection -> do not overwrite if current bind saves >= new - 60s
    local southInn = { uiMapID = 1452, instanceID = 1, x = 55.2, y = 77.5, mapX = 55.2, mapY = 77.5, coordSpace = "map" }
    local gOverwrite = qg:New():BuildFromRecords({
        [92002] = {
            questID = 92002, name = "Two-Way Quest", minLevel = 54, questLevel = 58,
            starters = { southInn }, finishers = { southInn },
            objectives = { { index = 1, kind = "kill", estimatedWorkSeconds = 120, locations = { { uiMapID = 1452, instanceID = 1, x = 60.0, y = 10.0, coordSpace = "map" } } } },
        },
    })
    snapUnbound.hearthBindPos = southInn
    snapUnbound.hearthBindLocation = "Southern Camp"
    snapUnbound.activeQuests = { [92002] = { questID = 92002, isComplete = false, objectives = { { text = "0/10", finished = false } } } }
    local noOverwrite = hr:EvaluateBindNeed(snapUnbound, { graph = gOverwrite, orderedNodes = { gOverwrite.nodes["obj:92002:1"], gOverwrite.nodes["turnin:92002"] } }, nil, oracle)
    assertEq(noOverwrite, nil, "Must not overwrite current bind that already saves more return time")

    -- Long HS cooldown -> suppressed
    snapUnbound.hearthBindPos = nil
    snapUnbound.hearthBindLocation = nil
    snapUnbound.hearthReady = false
    snapUnbound.hearthCooldownRemaining = 3200
    snapUnbound.activeQuests = { [92001] = { questID = 92001, isComplete = false, objectives = { { text = "0/10", finished = false } } } }
    local longCdSkip = hr:EvaluateBindNeed(snapUnbound, bindPlan, nil, oracle)
    assertEq(longCdSkip, nil, "Must not prompt to bind when HS cooldown (3200s) outlasts loop")

    -- ResolveBindPosByName recovers Everlook coordinates when only GetBindLocation name is known
    local resolved = hr:ResolveBindPosByName("Everlook", "Alliance", "forever")
    assertTrue(resolved ~= nil and resolved.uiMapID == 1452, "ResolveBindPosByName('Everlook') must recover Winterspring map 1452")

    -- 3) One-shot cooldown-aware SOP outward spiral & short-CD soaking
    local gSpiral = qg:New():BuildFromRecords({
        [92011] = {
            questID = 92011, name = "Far Camp", minLevel = 54, questLevel = 58, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 50, y = 20, coordSpace = "map" } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 50, y = 20, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", estimatedWorkSeconds = 40, locations = { { uiMapID = 1452, instanceID = 1, x = 50, y = 75, coordSpace = "map" } } } },
        },
        [92012] = {
            questID = 92012, name = "Near Camp", minLevel = 54, questLevel = 58, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 50, y = 20, coordSpace = "map" } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 50, y = 20, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", estimatedWorkSeconds = 40, locations = { { uiMapID = 1452, instanceID = 1, x = 50, y = 42, coordSpace = "map" } } } },
        },
    })
    local homePos = { uiMapID = 1452, instanceID = 1, x = 50, y = 20, mapX = 50, mapY = 20, coordSpace = "map" }
    local startSpiral = { uiMapID = 1452, instanceID = 1, x = 50, y = 22, mapX = 50, mapY = 22, coordSpace = "map" }
    local snapSpiralReady = {
        flavor = "forever", level = 58, faction = "Alliance",
        position = startSpiral,
        hearthReady = true, hearthCooldownRemaining = 0, hearthCooldownDuration = 3600,
        hearthBindPos = homePos, hearthBindMapID = 1452, hearthBindLocation = "Home",
        activeQuests = {
            [92011] = { questID = 92011, isComplete = false, objectives = { { text = "0/5 Far", finished = false } } },
            [92012] = { questID = 92012, isComplete = false, objectives = { { text = "0/5 Near", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colSpiral = lc:Collapse(gSpiral, snapSpiralReady, {})
    local badSpiral = { gSpiral.nodes["obj:92011:1"], gSpiral.nodes["obj:92012:1"], gSpiral.nodes["turnin:92011"] }
    local optReady = rs:PolishOrderWithSOP(badSpiral, startSpiral, colSpiral, snapSpiralReady, oracle)
    assertEq(optReady[1].id, "obj:92012:1", "One-shot Hearthstone SOP must visit Near Camp first")
    assertEq(optReady[2].id, "obj:92011:1", "One-shot Hearthstone SOP must spiral outward to Far Camp right before hearthing home")
    assertEq(optReady[3].id, "turnin:92011", "Turn-in home happens after Far Camp via Hearthstone")

    -- Short remaining cooldown (120s) expires during Near->Far work so Far->Home STILL benefits from HS!
    snapSpiralReady.hearthReady = false
    snapSpiralReady.hearthCooldownRemaining = 120
    local badSpiralCD = { gSpiral.nodes["obj:92011:1"], gSpiral.nodes["obj:92012:1"], gSpiral.nodes["turnin:92011"] }
    local optCD = rs:PolishOrderWithSOP(badSpiralCD, startSpiral, colSpiral, snapSpiralReady, oracle)
    assertEq(optCD[1].id, "obj:92012:1", "Short-cooldown soaking SOP must visit Near Camp while HS finishes cooling down")
    assertEq(optCD[2].id, "obj:92011:1", "Once CD finishes at Far Camp, Hearthstone teleports home")

    _G.GetItemCooldown = savedGetCD
    _G.GetSpellCooldown = savedSpellCD
    _G.IsPlayerSpell = savedIsSpell
    _G.GetTime = savedGetTime
    hr._serviceOverride = savedHrOvr
    hr._indexByFlavor = {}
    oracle:ClearCache()
end

print("[Test 40] Dead & Ghost routing (suppress vendor/bind, Release Spirit, Corpse Run vs Spirit Healer)")
do
    local CR = _G.ChronoRoute
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local dr = assert(CR.Automation.DeathRouting, "DeathRouting required")
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local hr = assert(CR.Automation.HearthstoneRouting, "HearthstoneRouting required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    local savedDead = _G.UnitIsDead
    local savedGhost = _G.UnitIsGhost
    local savedDG = _G.UnitIsDeadOrGhost
    local savedDI = _G.C_DeathInfo
    local savedLastAlive = cap._lastAliveMapID
    local savedLastGY = cap._lastGraveyardPos

    local gyPos = { uiMapID = 1448, instanceID = 1, x = 50.0, y = 50.0, mapX = 50.0, mapY = 50.0, coordSpace = "map" }
    local corpseNear = { uiMapID = 1448, instanceID = 1, x = 58.0, y = 50.0, mapX = 58.0, mapY = 50.0, coordSpace = "map" } -- 320y
    local questStep = {
        id = "obj:8461:1", kind = "objective", questID = 8461,
        locations = { { uiMapID = 1448, instanceID = 1, x = 58.5, y = 50.0, coordSpace = "map" } },
    }
    local vendorOverlay = { id = "vendor:11104", kind = "vendor", vendorName = "Trull" }
    local bindOverlay = { id = "bind_hearth:11118", kind = "bind_hearth", innName = "Vizzie" }

    -- 1) Dead (not yet released): suppress vendor/bind and prompt Release Spirit
    local deadSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = true, isGhost = false, isDeadOrGhost = true,
        position = corpseNear, freeBagSlots = 0, trashCount = 5, lowestDurability = 10,
    }
    assertEq(vr:EvaluateNeed(deadSnap, { orderedNodes = { questStep } }), nil, "VendorRouting must NOT recommend repair while dead")
    assertEq(vr:ShouldTriggerLiveUpdate({ orderedNodes = { questStep } }, corpseNear, deadSnap), false, "Vendor live check must suppress while dead")
    assertEq(hr:EvaluateBindNeed(deadSnap, { orderedNodes = { questStep } }, nil, oracle), nil, "HearthstoneRouting must NOT recommend bind while dead")

    local deadPlan = dr:InjectDeathStep({ orderedNodes = { vendorOverlay, bindOverlay, questStep } }, deadSnap, oracle)
    assertEq(deadPlan.orderedNodes[1].kind, "dead_release", "Dead player must see Release Spirit as Step #1")
    assertEq(deadPlan.orderedNodes[2].id, "obj:8461:1", "Vendor and bind overlays must be stripped behind death step")
    assertTrue(td:FormatNodeLine(deadPlan.orderedNodes[1]):find("Release Spirit", 1, true) ~= nil, "TrackerDock formats dead_release")

    -- 2) Level 8 low-level ghost (no Rez Sickness <= 10) -> Spirit Healer wins immediately
    local corpseFar = { uiMapID = 1448, instanceID = 1, x = 85.0, y = 50.0, mapX = 85.0, mapY = 50.0, coordSpace = "map" } -- 1400y
    local lowGhostSnap = {
        flavor = "forever", level = 8, faction = "Alliance", raceFile = "Human",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = gyPos, graveyardPos = gyPos, corpsePos = corpseFar,
    }
    local lowRes = dr:EvaluateDeath(lowGhostSnap, { orderedNodes = { questStep } }, oracle)
    assertEq(lowRes.kind, "spirit_healer", "Level <= 10 has zero Rez Sickness so Spirit Healer wins over long corpse run")
    assertEq(lowRes.reason, "no_sickness_faster", "Low-level Spirit Healer reason must be no_sickness_faster")
    assertEq(lowRes.sicknessSeconds, 0, "Level <= 10 must report 0s sickness")
    assertEq(ml:GetRouteStyle("spirit_healer").badge, "GY", "Spirit Healer badge must be GY")

    -- 3) Level 55 Classic/Forever ghost with reachable corpse -> avoids 10m Rez Sickness via corpse_run
    local highClassicGhost = {
        flavor = "forever", level = 55, faction = "Alliance", raceFile = "NightElf",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = gyPos, graveyardPos = gyPos, corpsePos = corpseNear,
    }
    local clRes = dr:EvaluateDeath(highClassicGhost, { orderedNodes = { questStep } }, oracle)
    assertEq(clRes.kind, "corpse_run", "Level 55 Forever ghost must prefer corpse_run over 10m Rez Sickness")
    assertEq(clRes.reason, "avoid_sickness", "Classic corpse run reason must be avoid_sickness")
    assertEq(ml:GetRouteStyle("corpse_run").badge, "RIP", "Corpse run badge must be RIP")

    -- 4) Retail level 70 ghost (1m sickness penalty = 85s) with very far corpse (2500y = 200s) and next quest right beside GY -> Spirit Healer wins
    local gyStep = {
        id = "obj:99999:1", kind = "objective", questID = 99999,
        locations = { { uiMapID = 1448, instanceID = 1, x = 50.5, y = 50.0, coordSpace = "map" } },
    }
    local retailFarCorpse = { uiMapID = 1448, instanceID = 1, x = 95.0, y = 95.0, mapX = 95.0, mapY = 95.0, coordSpace = "map" } -- ~2545y
    local retailGhost = {
        flavor = "retail", level = 70, faction = "Alliance", raceFile = "Human",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = gyPos, graveyardPos = gyPos, corpsePos = retailFarCorpse,
    }
    local retRes = dr:EvaluateDeath(retailGhost, { orderedNodes = { gyStep } }, oracle)
    assertEq(retRes.kind, "spirit_healer", "Retail ghost with long corpse run vs 1m sickness must choose Spirit Healer")

    -- 5) Unreachable corpse (corpsePos = nil) -> Spirit Healer fallback
    local unreachRes = dr:EvaluateDeath({
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = gyPos, graveyardPos = gyPos, corpsePos = nil,
    }, { orderedNodes = { questStep } }, oracle)
    assertEq(unreachRes.kind, "spirit_healer", "Unreachable corpse must recommend Spirit Healer")
    assertEq(unreachRes.reason, "corpse_unreachable", "Reason must be corpse_unreachable")

    -- 6) CharacterAPI:GetCorpsePosition fallback to _lastAliveMapID & resurrect clears death step
    cap._lastAliveMapID = 1448
    _G.C_DeathInfo = {
        GetCorpseMapPosition = function(mapID)
            if mapID == 1448 then
                return { GetXY = function() return 0.58, 0.50 end }
            end
            return nil
        end,
    }
    local fetchedCorpse = cap:GetCorpsePosition(nil)
    assertTrue(fetchedCorpse ~= nil and fetchedCorpse.uiMapID == 1448 and math.abs(fetchedCorpse.x - 58.0) < 0.1,
        "CharacterAPI:GetCorpsePosition must convert 0..1 map coords using _lastAliveMapID fallback")

    local alivePlan = dr:InjectDeathStep(deadPlan, { isDead = false, isGhost = false, isDeadOrGhost = false }, oracle)
    assertEq(alivePlan.orderedNodes[1].id, "obj:8461:1", "Resurrecting must clear death step and resume route")

    _G.UnitIsDead = savedDead
    _G.UnitIsGhost = savedGhost
    _G.UnitIsDeadOrGhost = savedDG
    _G.C_DeathInfo = savedDI
    cap._lastAliveMapID = savedLastAlive
    cap._lastGraveyardPos = savedLastGY
end

print("[Test 41] Always turn in quests on the way & smart nearby pickups when no better time exists")
do
    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local cfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local modeSig = rs:ComputeModeSignature(cfg)

    -- 1) En-route Turn-In: player (20,50) -> obj:Main (60,50) passes right past ready turnin:OnWay (40,51)
    local gTurn = qg:New():BuildFromRecords({
        [93001] = {
            questID = 93001, name = "Main Route Obj", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } } } },
        },
        [93002] = {
            questID = 93002, name = "En-Route Turnin", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 40, y = 51, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 40, y = 51, coordSpace = "map" } },
            objectives = {},
        },
    })
    local snapTurn = {
        flavor = "forever", level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 20, y = 50, mapX = 20, mapY = 50, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [93001] = { questID = 93001, isComplete = false, objectives = { { text = "0/5 Main", finished = false } } },
            [93002] = { questID = 93002, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {},
    }
    local prevTurn = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gTurn, activeQuestIDs = { 93001, 93002 },
        orderedNodes = { gTurn.nodes["obj:93001:1"], gTurn.nodes["turnin:93002"] },
    }
    local colTurn = lc:Collapse(gTurn, snapTurn, {})
    local cluTurn = sc:Build(colTurn, false)
    local freshTurn = rs:CreateSolveJob(colTurn, cluTurn, snapTurn, cfg, oracle):RunToCompletion()
    local stabTurn = rs:StabilizePlan(prevTurn, freshTurn, colTurn, snapTurn, { forceReplan = false, modeSignature = modeSig, oracle = oracle })
    assertEq(freshTurn.orderedNodes[1].id, "turnin:93002", "Fresh solve must weave on-the-way turnin before Main obj")
    assertEq(stabTurn.orderedNodes[1].id, "turnin:93002", "Stabilized plan must weave on-the-way turnin before riding past it")

    -- 2) Smart Nearby Pickup: pickup:93012 right beside player (22,50) whose objectives share camp with obj:93011 (60,50),
    --    while unrelated pickup:93013 whose objectives are far off-route (95,95) is NOT pulled to #1
    local gPick = qg:New():BuildFromRecords({
        [93011] = {
            questID = 93011, name = "Main Camp Quest", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 20, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } } } },
        },
        [93012] = {
            questID = 93012, name = "Same-Camp Nearby Pickup", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 22, y = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 22, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 61, y = 50, coordSpace = "map" } } } },
        },
        [93013] = {
            questID = 93013, name = "Off-Route Side Pickup", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 22.5, y = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 95, y = 95, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 95, y = 95, coordSpace = "map" } } } },
        },
    })
    local snapPick = {
        flavor = "forever", level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 20, y = 50, mapX = 20, mapY = 50, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [93011] = { questID = 93011, isComplete = false, objectives = { { text = "0/5 Camp", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colPick = lc:Collapse(gPick, snapPick, {})
    local prevPick = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gPick, activeQuestIDs = { 93011 },
        orderedNodes = { gPick.nodes["obj:93011:1"] },
    }
    local wovenPick = rs:WeaveEnRouteTurninsAndPickups({ gPick.nodes["obj:93011:1"] }, snapPick.position, colPick, snapPick, cfg, oracle, {})
    assertEq(wovenPick[1].id, "pickup:93012", "Nearby pickup matching upcoming camp must be picked up before heading to camp")
    assertEq(wovenPick[2].id, "obj:93011:1", "Main camp objective immediately follows its matching pickup")
    assertNotContainsNode(wovenPick, "pickup:93013", "Off-route quest with objectives 2000y away must NOT be force-woven")

    -- 3) Deferred pickup ("no better time"): leg 1 (20,50)->Step1 (30,50) overshoots P (31.5,50) by ~10.7s,
    --    whereas leg 2 Step1 (30,50)->Camp (60,50) passes directly over P (0s detour) -> pickup waits for Step 2!
    local gBetter = qg:New():BuildFromRecords({
        [93021] = {
            questID = 93021, name = "Midway Stop", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 30, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 30, y = 50, coordSpace = "map" } } } },
        },
        [93022] = {
            questID = 93022, name = "Camp Stop", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 60, y = 50, coordSpace = "map" } } } },
        },
        [93023] = {
            questID = 93023, name = "Better-Time Pickup", minLevel = 50, questLevel = 54, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 31.5, y = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 60.5, y = 50, coordSpace = "map" } } } },
        },
    })
    local snapBetter = {
        flavor = "forever", level = 54, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 20, y = 50, mapX = 20, mapY = 50, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [93021] = { questID = 93021, isComplete = false, objectives = { { text = "0/5 Mid", finished = false } } },
            [93022] = { questID = 93022, isComplete = false, objectives = { { text = "0/5 Camp", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colBetter = lc:Collapse(gBetter, snapBetter, {})
    local wovenBetter = rs:WeaveEnRouteTurninsAndPickups(
        { gBetter.nodes["obj:93021:1"], gBetter.nodes["obj:93022:1"] },
        snapBetter.position, colBetter, snapBetter, cfg, oracle, {}
    )
    assertEq(wovenBetter[1].id, "obj:93021:1", "Step 1 Midway Stop stays first rather than overshooting to grab Better-Time Pickup")
    assertEq(wovenBetter[2].id, "pickup:93023", "Better-Time Pickup is picked up on the direct 0s-detour leg after Step 1")
    assertEq(wovenBetter[3].id, "obj:93022:1", "Camp Stop follows cleanly after picking up 93023")
end

-- Test 42: Post-loot zero full-solve, TravelOracle scalar parity & solver speed, World Map Quest Log opt-out, MarkDirty preemption & XPBuffBar combat guard
do
    print("[Test 42] Post-loot noop, TravelOracle scalar parity, solver benchmark, Quest Log isolation & timer preemption")
    local eb = CR.EventBus
    local rs = CR.Solver.RouteSolver
    local qg = CR.Graph.QuestGraph
    local lc = CR.Graph.LiveCollapse
    local oracle = CR.Navigation.TravelOracle
    local rqt = CR.Automation.RouteQuestTracker
    local xpBar = CR.UI.XPBuffBar

    -- 1) Partial loot on active quest with itemID must be objective_progress -> noop (NOT full_solve on BAG_UPDATE_DELAYED)
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedDirty = eb.dirty
    local savedCap = CR.Compat.CharacterAPI
    local savedBagFn = lc.GetBagItemCount
    local savedLiveObj = _G.C_QuestLog and _G.C_QuestLog.GetQuestObjectives
    local savedQuestObjCompat = CR.Compat.QuestAPI and CR.Compat.QuestAPI.GetQuestObjectives

    local lootGraph = qg:New():BuildFromRecords({
        [94001] = {
            questID = 94001, name = "Collect Droplets", minLevel = 50, questLevel = 55, rewardXP = 4000,
            objectives = { { index = 1, kind = "item", itemID = 55001, need = 3, locations = { { uiMapID = 1448, instanceID = 1, x = 50, y = 50, coordSpace = "map" } } } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 60, y = 60, coordSpace = "map" } },
        },
        [94002] = {
            questID = 94002, name = "Direct Feathers", minLevel = 50, questLevel = 55, rewardXP = 4000,
            isDirectTurnin = true,
            objectives = { { index = 1, kind = "item", itemID = 55002, need = 5, locations = { { uiMapID = 1448, instanceID = 1, x = 70, y = 70, coordSpace = "map" } } } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 60, y = 60, coordSpace = "map" } },
        },
    })
    local bagState = { [55001] = 0, [55002] = 0 }
    local liveObjs = { { text = "0/3 Toxic Droplet", numFulfilled = 0, numRequired = 3, finished = false } }
    local snapLoot = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 50, y = 50, mapX = 50, mapY = 50, coordSpace = "map" },
        bagItems = bagState,
        activeQuests = { [94001] = { questID = 94001, isComplete = false, objectives = { { text = "0/3 Toxic Droplet", numFulfilled = 0, numRequired = 3, finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local planLoot = {
        graph = lootGraph,
        orderedNodes = { lootGraph.nodes["obj:94001:1"], lootGraph.nodes["turnin:94002"] },
    }
    CR.currentPlan = planLoot
    CR.lastSnapshot = snapLoot
    CR.Compat.CharacterAPI = {
        GetPosition = function() return snapLoot.position end,
        GetActiveQuests = function() return { [94001] = { questID = 94001, isComplete = false, objectives = liveObjs } } end,
        GetTrashInfo = function() return 0 end,
        GetFreeBagSlots = function() return 14 end,
        GetDurabilityInfo = function() return 100, 0 end,
    }
    if _G.C_QuestLog then _G.C_QuestLog.GetQuestObjectives = function(qID) return qID == 94001 and liveObjs or {} end end
    if CR.Compat.QuestAPI then
        CR.Compat.QuestAPI.GetActiveQuests = function() return { [94001] = { questID = 94001, isComplete = false, objectives = liveObjs } } end
        CR.Compat.QuestAPI.GetQuestObjectives = function(_, qID) return qID == 94001 and liveObjs or {} end
    end
    eb._lastQuestSigPlan = nil
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    eb.dirty = nil

    -- Baseline seed
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "noop", "Baseline loot check returns noop")
    -- Partial loot: bag item 0->1 + quest progress 0/3 -> 1/3
    bagState[55001] = 1
    liveObjs = { { text = "1/3 Toxic Droplet", numFulfilled = 1, numRequired = 3, finished = false } }
    assertEq(eb:HandleQuestProgressUpdate("UNIT_QUEST_LOG_CHANGED"), "objective_progress", "Partial loot updates UI via objective_progress")
    assertEq(eb.dirty, nil, "Partial loot must NOT queue full solve during quest log event")
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "noop", "Follow-up BAG_UPDATE_DELAYED after partial loot must be noop (no full_solve)")
    assertEq(eb.dirty, nil, "Partial active quest item loot must never dirty EventBus")

    -- Inactive direct turn-in crossing 5/5 must still trigger full_solve via bag threshold
    bagState[55002] = 5
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "full_solve", "Inactive direct-turn-in crossing threshold must still trigger full_solve")

    -- Restore globals for remaining subtests
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    eb.dirty = savedDirty
    CR.Compat.CharacterAPI = savedCap
    lc.GetBagItemCount = savedBagFn
    if _G.C_QuestLog then _G.C_QuestLog.GetQuestObjectives = savedLiveObj end
    if CR.Compat.QuestAPI then CR.Compat.QuestAPI.GetQuestObjectives = savedQuestObjCompat end

    -- 2) Zero-alloc TravelOracle:EstimateTravelSeconds parity + 30-node/60-ready solve speed benchmark
    oracle:ClearCache()
    local parityPairs = {
        { { uiMapID = 1448, instanceID = 1, x = 40, y = 40, coordSpace = "map" }, { uiMapID = 1448, instanceID = 1, x = 55, y = 60, coordSpace = "map" }, { faction = "Alliance", level = 55, knownFlightNodes = {} } },
        { { uiMapID = 1448, instanceID = 1, x = 62, y = 24, coordSpace = "map" }, { uiMapID = 1447, instanceID = 1, x = 35, y = 50, coordSpace = "map" }, { faction = "Alliance", level = 55, knownFlightNodes = { [49] = true, [44] = true } } },
        { { uiMapID = 1450, instanceID = 1, x = 44, y = 45, coordSpace = "map" }, { uiMapID = 1452, instanceID = 1, x = 62, y = 38, coordSpace = "map" }, { faction = "Alliance", level = 55, classFile = "DRUID", reputations = { [576] = -3000 }, knownFlightNodes = { [69] = true, [27] = true, [49] = true, [52] = true } } },
        { { uiMapID = 1452, instanceID = 1, x = 60, y = 40, coordSpace = "map" }, { uiMapID = 1448, instanceID = 1, x = 62, y = 24, coordSpace = "map" }, { faction = "Alliance", level = 55, hearthReady = true, hearthSourceKind = "item", hearthSourceID = 6948, hearthBindPos = { uiMapID = 1448, instanceID = 1, x = 62, y = 24, coordSpace = "map" }, knownFlightNodes = {} } },
    }
    for i, c in ipairs(parityPairs) do
        oracle:ClearCache()
        local estSec, estMode = oracle:EstimateTravelSeconds(c[1], c[2], c[3])
        local planJ = oracle:PlanJourney(c[1], c[2], c[3])
        assertTrue(math.abs(estSec - planJ.seconds) < 0.01, "EstimateTravelSeconds parity mismatch #" .. i .. ": " .. tostring(estSec) .. " vs " .. tostring(planJ.seconds))
        assertEq(estMode, planJ.mode, "EstimateTravelSeconds mode parity mismatch #" .. i)
    end

    local benchRecs = {}
    for idx = 1, 30 do
        local qID = 95000 + idx
        benchRecs[qID] = {
            questID = qID, name = "Bench Q" .. idx, minLevel = 50, questLevel = 55, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 20 + (idx % 6) * 10, y = 20 + math.floor(idx / 6) * 10, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1452, instanceID = 1, x = 22 + (idx % 6) * 10, y = 22 + math.floor(idx / 6) * 10, coordSpace = "map" } } } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 61, y = 38, coordSpace = "map" } },
        }
    end
    local benchGraph = qg:New():BuildFromRecords(benchRecs)
    local benchSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = { uiMapID = 1452, instanceID = 1, x = 25, y = 25, mapX = 25, mapY = 25, coordSpace = "map" },
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = {}, reputations = {},
    }
    local benchCol = lc:Collapse(benchGraph, benchSnap, {})
    local benchClu = CR.Graph.SpatialCluster:Build(benchCol, false)
    local bt0 = os.clock()
    local bPlan = rs:CreateSolveJob(benchCol, benchClu, benchSnap, { mode = "auto", autoPreset = "leveling" }, oracle):RunToCompletion()
    local stabPlan = rs:StabilizePlan(bPlan, bPlan, benchCol, benchSnap, { oracle = oracle })
    local dtBench = os.clock() - bt0
    assertTrue(bPlan and stabPlan and #stabPlan.orderedNodes > 0, "30-quest benchmark solve must produce plan")
    assertTrue(dtBench < 0.25, "30-quest full solve + StabilizePlan + Weave must finish in <0.25s, took " .. string.format("%.4fs", dtBench))

    -- 3) World Map Quest Log reordering disabled by default & migrated, while Objective Tracker sort remains active
    local savedDB = _G.ChronoRouteDB
    _G.ChronoRouteDB = { routeSortQuestLog = true, routeSortTracker = true }
    CR.Config.db = nil
    CR.Config:Init()
    assertEq(CR.Config:Get("routeSortQuestLog"), false, "Config:Init must migrate legacy routeSortQuestLog=true to false")
    assertEq(CR.Config:Get("routeSortTracker"), true, "Objective Tracker reordering must stay enabled by default")

    local touchedQuestLog = false
    local savedQSF = _G.QuestScrollFrame
    _G.QuestScrollFrame = {
        Contents = {},
        IsShown = function() return true end,
        GetChildren = function() touchedQuestLog = true; return end,
    }
    rqt:SortQuestLog()
    assertEq(touchedQuestLog, false, "SortQuestLog without override must leave Blizzard QuestScrollFrame untouched when routeSortQuestLog=false")
    _G.QuestScrollFrame = savedQSF
    _G.ChronoRouteDB = savedDB
    CR.Config.db = nil
    CR.Config:Init()

    -- 4) MarkDirty faster-delay preemption (0.35s slow timer preempted by 0.05s QUEST_TURNED_IN) + XPBuffBar combat guard
    local savedTimer = _G.C_Timer
    local scheduledTimers = {}
    _G.C_Timer = {
        After = function(delay, fn)
            scheduledTimers[#scheduledTimers + 1] = { delay = delay, fn = fn }
        end,
    }
    eb.dirty = nil
    eb.timerPending = nil
    eb._pendingDelay = nil
    eb._timerSeq = 0
    eb:MarkDirty("UNIT_QUEST_LOG_CHANGED", false)
    assertEq(#scheduledTimers, 1, "Initial MarkDirty queues 0.35s timer")
    assertEq(scheduledTimers[1].delay, 0.35, "Slow MarkDirty uses 0.35s delay")
    eb:MarkDirty("QUEST_TURNED_IN", false, 0.05)
    assertEq(#scheduledTimers, 2, "Faster 0.05s MarkDirty must preempt pending 0.35s timer")
    assertEq(scheduledTimers[2].delay, 0.05, "Preempted timer uses 0.05s delay")
    -- Firing stale timer #1 must NOT clear timerPending / dirty for timer #2
    scheduledTimers[1].fn()
    assertEq(eb.dirty, true, "Stale 0.35s timer callback must be ignored once preempted")
    assertEq(eb.timerPending, true, "Pending state remains active until 0.05s timer fires")
    eb.dirty = nil
    eb.timerPending = nil
    eb._pendingDelay = nil
    _G.C_Timer = savedTimer

    local savedInCombat = _G.InCombatLockdown
    _G.InCombatLockdown = function() return true end
    local combatAnchor = { GetWidth = function() return 240 end }
    xpBar._pendingCombatRefresh = nil
    xpBar:AnchorBelow(combatAnchor)
    assertEq(xpBar._pendingCombatRefresh, combatAnchor, "XPBuffBar:AnchorBelow must defer re-anchoring during InCombatLockdown")
    _G.InCombatLockdown = savedInCombat
    xpBar._pendingCombatRefresh = nil
end

-- Test 43: Gold palette, solid minimap line & joint caps, local-vs-far priority, and Hyjal Horde vendor/inn faction fix
do
    print("[Test 43] Gold theme, unbroken minimap lines, local quest priority & Hyjal Horde vendor filtering")
    local ml = CR.Navigation.MapLines
    local arr = CR.Navigation.Arrow
    local rs = CR.Solver.RouteSolver
    local qg = CR.Graph.QuestGraph
    local lc = CR.Graph.LiveCollapse
    local sc = CR.Graph.SpatialCluster
    local oracle = CR.Navigation.TravelOracle
    local vr = CR.Automation.VendorRouting
    local hr = CR.Automation.HearthstoneRouting

    -- 1) Gold theme assertions (MapLines + Arrow)
    local function assertGold(c, label)
        assertTrue(type(c) == "table" and c[1] > 0.90 and c[2] > 0.70 and c[3] < 0.35 and c[1] >= c[2],
            label .. " must be gold, got {" .. tostring(c and c[1]) .. ", " .. tostring(c and c[2]) .. ", " .. tostring(c and c[3]) .. "}")
    end
    assertGold(ml.LINE_COLOR, "MapLines.LINE_COLOR")
    assertGold(ml.MARKER_COLOR, "MapLines.MARKER_COLOR")
    assertGold(ml.AREA_OUTLINE_PRIMARY_COLOR, "MapLines.AREA_OUTLINE_PRIMARY_COLOR")
    assertGold(ml.AREA_FILL_PRIMARY_COLOR, "MapLines.AREA_FILL_PRIMARY_COLOR")
    assertGold(ml.AREA_BRANCH_COLOR, "MapLines.AREA_BRANCH_COLOR")

    assertTrue(type(arr.ColorForAngle) == "function", "Arrow.ColorForAngle must be exposed")
    local gr, gg, gb = arr.ColorForAngle(0)
    assertTrue(gr >= 0.95 and gg >= 0.80 and gb <= 0.25, "On-target Arrow heading must be gleaming gold")
    local rr, rg, rb = arr.ColorForAngle(math.pi)
    assertTrue(rr > 0.85 and rg < 0.25 and rb < 0.20, "Opposite Arrow heading must blend to red")

    -- 2) Unbroken Minimap polyline + joint caps + micro-segment coalescing
    local savedMM = _G.Minimap
    local savedCF = _G.CreateFrame
    local savedMMLineFrame = ml.minimapLineFrame
    local savedMMPool = ml.minimapPool
    local savedMMAreaPool = ml.minimapAreaPool
    local savedMMFillPool = ml.minimapFillPool
    local savedMMBranchPool = ml.minimapBranchPool
    local savedMMMarker = ml.minimapMarker
    local savedAreas = ml.objectiveAreas
    local savedKind = ml.routeKind
    local savedTravelPhase = ml.isTravelPhase

    local function MakeMockDrawObj()
        local obj = { _shown = false }
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetColorTexture() end
        function obj:SetVertexColor() end
        function obj:SetTexture() end
        function obj:SetSnapToPixelGrid() end
        function obj:SetTexelSnappingBias() end
        function obj:SetThickness() end
        function obj:SetSize() end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetPoint() end
        function obj:SetStartPoint() end
        function obj:SetEndPoint() end
        function obj:SetFrameLevel() end
        function obj:GetFrameLevel() return 10 end
        function obj:SetParent() end
        function obj:EnableMouse(v) self._mouse = v end
        function obj:SetScript() end
        function obj:SetText() end
        function obj:SetTextColor() end
        function obj:CreateFontString() return MakeMockDrawObj() end
        function obj:CreateLine() return MakeMockDrawObj() end
        function obj:CreateTexture() return MakeMockDrawObj() end
        return obj
    end

    local mockMM = MakeMockDrawObj()
    mockMM:Show()
    mockMM.GetWidth = function() return 140 end
    mockMM.GetHeight = function() return 140 end
    mockMM.GetZoom = function() return 2 end
    _G.Minimap = mockMM
    _G.CreateFrame = function() return MakeMockDrawObj() end
    ml.minimapLineFrame = nil
    ml.minimapPool = {}
    ml.minimapAreaPool = {}
    ml.minimapFillPool = {}
    ml.minimapBranchPool = {}
    ml.minimapMarker = nil
    ml.objectiveAreas = nil
    ml.routeKind = "walk"
    ml.isTravelPhase = false

    local densePts = {}
    for i = 1, 20 do
        local t = (i - 1) / 19
        densePts[i] = { uiMapID = 2482, instanceID = 1, mapX = 50 + t * 2.0, mapY = 50 + math.sin(t * 2) * 0.6, x = 50 + t * 2.0, y = 50 + math.sin(t * 2) * 0.6, coordSpace = "map" }
    end
    ml:UpdateMinimap(densePts, densePts[1], false)
    assertTrue(ml.minimapLineFrame ~= nil and ml.minimapLineFrame._mouse == false, "Minimap must use non-mouse overlay frame")
    local shownMM = 0
    for _, seg in ipairs(ml.minimapPool) do
        if seg and seg.line and seg.line:IsShown() then
            shownMM = shownMM + 1
            assertTrue(seg.cap and seg.cap:IsShown(), "Every visible solid Minimap segment must display a round joint cap")
        end
    end
    assertTrue(shownMM >= 1 and shownMM < 18, "Micro-segment coalescing must simplify 20 dense points to <18 solid segments (got " .. tostring(shownMM) .. ")")

    _G.Minimap = savedMM
    _G.CreateFrame = savedCF
    ml.minimapLineFrame = savedMMLineFrame
    ml.minimapPool = savedMMPool
    ml.minimapAreaPool = savedMMAreaPool
    ml.minimapFillPool = savedMMFillPool
    ml.minimapBranchPool = savedMMBranchPool
    ml.minimapMarker = savedMMMarker
    ml.objectiveAreas = savedAreas
    ml.routeKind = savedKind
    ml.isTravelPhase = savedTravelPhase

    -- 3) Mount Hyjal: nearby active quest 91754 must beat 1.0km far pickup 92702 + turnin 92094 in BOTH fresh solve & StabilizePlan
    local hyjalG = qg:New():BuildFromRecords({
        [91754] = {
            questID = 91754, name = "Rub Some Dirt In It", minLevel = 54, questLevel = 56, rewardXP = 4000,
            starters = { { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, coordSpace = "map" } },
            objectives = { { index = 1, kind = "loot", locations = { { uiMapID = 2482, instanceID = 1, x = 61.1, y = 83.98, coordSpace = "map" } } } },
        },
        [92702] = {
            questID = 92702, name = "Branch Out", minLevel = 54, questLevel = 56, rewardXP = 4000,
            starters = { { uiMapID = 2482, instanceID = 1, x = 25.31, y = 75.87, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 25.31, y = 75.87, coordSpace = "map" } },
            objectives = { { index = 1, kind = "loot", locations = { { uiMapID = 2482, instanceID = 1, x = 24.75, y = 77.68, coordSpace = "map" } } } },
        },
        [92094] = {
            questID = 92094, name = "Rocket Gnomes", minLevel = 52, questLevel = 57, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 27.69, y = 44.06, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 25.31, y = 75.87, coordSpace = "map" } },
        },
        [5158] = {
            questID = 5158, name = "Seeking Spiritual Aid", minLevel = 50, questLevel = 52, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 51.0, y = 82.0, coordSpace = "map" } },
            finishers = { { uiMapID = 1413, instanceID = 1, x = 65.8, y = 43.8, coordSpace = "map" } },
        },
        [96601] = {
            questID = 96601, name = "Tail Hyjal Pickup", minLevel = 54, questLevel = 56, rewardXP = 4000,
            starters = { { uiMapID = 2482, instanceID = 1, x = 71.0, y = 51.0, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 2482, instanceID = 1, x = 72.0, y = 52.0, coordSpace = "map" } } } },
        },
    })
    local hyjalSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = { uiMapID = 2482, instanceID = 1, x = 53.95, y = 84.19, mapX = 53.95, mapY = 84.19, coordSpace = "map" },
        questLogCap = 40, questLogCount = 22, freeLogSlots = 18,
        activeQuests = {
            [91754] = { questID = 91754, isComplete = false, objectives = { { text = "0/1 Dirt", finished = false } } },
            [92094] = { questID = 92094, isComplete = true, objectives = {} },
            [5158] = { questID = 5158, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {}, knownFlightNodes = { [3242] = true },
    }
    local hyjalCfg = { mode = "auto", autoPreset = "leveling" }
    local hyjalSig = rs:ComputeModeSignature(hyjalCfg)
    local hyjalCol = lc:Collapse(hyjalG, hyjalSnap, {})
    local hyjalClu = sc:Build(hyjalCol, false)
    local hyjalFresh = rs:CreateSolveJob(hyjalCol, hyjalClu, hyjalSnap, hyjalCfg, oracle):RunToCompletion()
    assertEq(hyjalFresh.orderedNodes[1].id, "obj:91754:1", "Fresh Hyjal solve must do nearby obj:91754:1 before 1km Branch Out pickup")

    local staleHyjalPrev = {
        mode = "auto", preset = "leveling", modeSignature = hyjalSig, originInstanceID = 1,
        graph = hyjalG,
        activeQuestIDs = { [92094] = true, [5158] = true },
        orderedNodes = {
            hyjalG.nodes["pickup:92702"],
            hyjalG.nodes["turnin:92094"],
            hyjalG.nodes["turnin:5158"],
            hyjalG.nodes["pickup:96601"],
        },
    }
    local hyjalStab = rs:StabilizePlan(staleHyjalPrev, hyjalFresh, hyjalCol, hyjalSnap, {
        forceReplan = false, modeSignature = hyjalSig, oracle = oracle,
    })
    assertEq(hyjalStab.orderedNodes[1].id, "obj:91754:1", "StabilizePlan must escape stale far pickup:92702 head for nearby accepted Hyjal quest")

    -- 4) Duplicate-row Horde town vendor & inn faction merging in Mount Hyjal
    local savedVROver = vr._serviceOverride
    local savedHROver = hr._serviceOverride
    local hyjalServices = {
        { faction = "B", mapID = 2482, mapName = "Mount Hyjal", name = "Chagrak Hammerstrike", npcID = 265883, service = "repair", x = 13.4, y = 52.4 },
        { faction = "H", mapID = 2482, mapName = "Mount Hyjal", name = "Chagrak Hammerstrike", npcID = 265883, service = "repair", x = 13.73, y = 52.55 },
        { faction = "A", mapID = 2482, mapName = "Mount Hyjal", name = "Trigg Ironhand", npcID = 265866, service = "repair", x = 15.6, y = 50.6 },
        { faction = "B", mapID = 2482, mapName = "Mount Hyjal", name = "Ortak Lomgok", npcID = 244512, service = "inn", x = 12.8, y = 52.4 },
        { faction = "H", mapID = 2482, mapName = "Mount Hyjal", name = "Ortak Lomgok", npcID = 244512, service = "inn", x = 12.93, y = 52.85 },
        { faction = "A", mapID = 2482, mapName = "Mount Hyjal", name = "Caitir Flinthew", npcID = 258380, service = "inn", x = 15.6, y = 50.4 },
    }
    vr._serviceOverride = hyjalServices
    hr._serviceOverride = hyjalServices
    local hordeTownPlayerPos = { uiMapID = 2482, instanceID = 1, x = 13.5, y = 52.4, mapX = 13.5, mapY = 52.4, coordSpace = "map" }

    local allyRepair = vr:FindNearestVendor(hordeTownPlayerPos, "Alliance", "forever", true)
    assertEq(allyRepair and allyRepair.name, "Trigg Ironhand", "Alliance player next to Horde camp must route to Trigg Ironhand, NEVER Chagrak Hammerstrike")
    local hordeRepair = vr:FindNearestVendor(hordeTownPlayerPos, "Horde", "forever", true)
    assertEq(hordeRepair and hordeRepair.name, "Chagrak Hammerstrike", "Horde player next to Horde camp still resolves Chagrak Hammerstrike")

    local allyInn = hr:FindNearestInn(hordeTownPlayerPos, "Alliance", "forever")
    assertEq(allyInn and allyInn.name, "Caitir Flinthew", "Alliance player next to Horde camp must resolve Caitir Flinthew inn, NEVER Ortak Lomgok")
    local hordeInn = hr:FindNearestInn(hordeTownPlayerPos, "Horde", "forever")
    assertEq(hordeInn and hordeInn.name, "Ortak Lomgok", "Horde player next to Horde camp still resolves Ortak Lomgok inn")

    vr._serviceOverride = savedVROver
    hr._serviceOverride = savedHROver
end

-- Test 44: "Turn In All Completed Quests" mode (optimal multi-zone tour + Hearthstone + zero pickups + slash/UI integration)
do
    print("[Test 44] Turn In All Completed Quests mode & optimal multi-zone tour")
    local rs = CR.Solver.RouteSolver
    local qg = CR.Graph.QuestGraph
    local lc = CR.Graph.LiveCollapse
    local sc = CR.Graph.SpatialCluster
    local oracle = CR.Navigation.TravelOracle

    local gTurn = qg:New():BuildFromRecords({
        [96001] = {
            questID = 96001, name = "Local Turnin", minLevel = 50, questLevel = 55, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 62.2, y = 24.4, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 62.2, y = 24.4, coordSpace = "map" } },
        },
        [96002] = {
            questID = 96002, name = "Winterspring Turnin A", minLevel = 50, questLevel = 56, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 60, y = 38, coordSpace = "map" } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 60, y = 38, coordSpace = "map" } },
        },
        [96003] = {
            questID = 96003, name = "Winterspring Turnin B", minLevel = 50, questLevel = 56, rewardXP = 4000,
            starters = { { uiMapID = 1452, instanceID = 1, x = 61, y = 39, coordSpace = "map" } },
            finishers = { { uiMapID = 1452, instanceID = 1, x = 61, y = 39, coordSpace = "map" } },
        },
        [96004] = {
            questID = 96004, name = "Hearth Hub Turnin", minLevel = 50, questLevel = 55, rewardXP = 4000,
            starters = { { uiMapID = 1439, instanceID = 1, x = 37, y = 44, coordSpace = "map" } },
            finishers = { { uiMapID = 1439, instanceID = 1, x = 37, y = 44, coordSpace = "map" } },
        },
        [96005] = {
            questID = 96005, name = "Incomplete Active", minLevel = 50, questLevel = 55, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50, y = 80, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 50.5, y = 80.5, coordSpace = "map" } } } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 50, y = 80, coordSpace = "map" } },
        },
        [96006] = {
            questID = 96006, name = "Side Pickup Underfoot", minLevel = 50, questLevel = 55, rewardXP = 4000,
            starters = { { uiMapID = 1448, instanceID = 1, x = 50.2, y = 82, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 55, y = 82, coordSpace = "map" } } } },
        },
        [96007] = {
            questID = 96007, name = "Followup Chain Pickup", minLevel = 50, questLevel = 55, rewardXP = 4000,
            prereqAll = { 96001 },
            starters = { { uiMapID = 1448, instanceID = 1, x = 51, y = 82, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 56, y = 80, coordSpace = "map" } } } },
        },
    })
    local auberdineBind = { uiMapID = 1439, instanceID = 1, x = 37, y = 44, mapX = 37, mapY = 44, coordSpace = "map" }
    local turnSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 62.0, y = 24.0, mapX = 62.0, mapY = 24.0, coordSpace = "map" },
        questLogCap = 40, questLogCount = 15, freeLogSlots = 25,
        hearthReady = true, hearthCooldownRemaining = 0, hearthSourceKind = "item", hearthSourceID = 6948,
        hearthBindPos = auberdineBind, hearthBindLocation = "Auberdine",
        knownFlightNodes = { [49] = true, [52] = true, [26] = true },
        activeQuests = {
            [96001] = { questID = 96001, isComplete = true, objectives = {} },
            [96002] = { questID = 96002, isComplete = true, objectives = {} },
            [96003] = { questID = 96003, isComplete = true, objectives = {} },
            [96004] = { questID = 96004, isComplete = true, objectives = {} },
            [96005] = { questID = 96005, isComplete = false, objectives = { { text = "0/8 Incomplete", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local cfgTurn = { mode = "auto", autoPreset = "turnins" }
    local turnSig = rs:ComputeModeSignature(cfgTurn)
    local colTurn = lc:Collapse(gTurn, turnSnap, {})
    local cluTurn = sc:Build(colTurn, false)
    oracle:ClearCache()
    local turnPlan = rs:CreateSolveJob(colTurn, cluTurn, turnSnap, cfgTurn, oracle):RunToCompletion()

    assertEq(#turnPlan.orderedNodes, 4, "Turn In All mode must include all 4 completed turn-ins and NOTHING else")
    for _, n in ipairs(turnPlan.orderedNodes) do
        assertEq(n.kind, "turnin", "Every node in Turn In All mode must be a turnin, got " .. tostring(n.id))
    end
    assertEq(turnPlan.orderedNodes[1].id, "turnin:96001", "Local completed quest must turn in first")
    assertTrue((turnPlan.orderedNodes[2].id == "turnin:96002" and turnPlan.orderedNodes[3].id == "turnin:96003")
        or (turnPlan.orderedNodes[2].id == "turnin:96003" and turnPlan.orderedNodes[3].id == "turnin:96002"),
        "Distant Winterspring pair must be visited together before burning Hearthstone home")
    assertEq(turnPlan.orderedNodes[4].id, "turnin:96004", "SOP must save Hearthstone turnin at bound hub for last so Hearth jumps straight back")

    -- Verify turning in 96001 never weaves follow-up pickup 96007 while in Turn In All mode
    local afterSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 51, y = 82, mapX = 51, mapY = 82, coordSpace = "map" },
        questLogCap = 40, questLogCount = 14, freeLogSlots = 26,
        hearthReady = true, hearthCooldownRemaining = 0, hearthSourceKind = "item", hearthSourceID = 6948,
        hearthBindPos = auberdineBind, hearthBindLocation = "Auberdine",
        knownFlightNodes = turnSnap.knownFlightNodes,
        activeQuests = {
            [96002] = turnSnap.activeQuests[96002],
            [96003] = turnSnap.activeQuests[96003],
            [96004] = turnSnap.activeQuests[96004],
            [96005] = turnSnap.activeQuests[96005],
        },
        completedQuests = { [96001] = true }, reputations = {},
    }
    local colAfter = lc:Collapse(gTurn, afterSnap, {})
    local cluAfter = sc:Build(colAfter, false)
    local freshAfter = rs:CreateSolveJob(colAfter, cluAfter, afterSnap, cfgTurn, oracle):RunToCompletion()
    local stabAfter = rs:StabilizePlan(turnPlan, freshAfter, colAfter, afterSnap, {
        forceReplan = false, modeSignature = turnSig, oracle = oracle, turnedInQuests = { [96001] = true },
    })
    assertEq(#stabAfter.orderedNodes, 3, "Remaining Turn In All plan after 96001 turn-in must have exact 3 turnins")
    assertNotContainsNode(stabAfter.orderedNodes, "pickup:96007", "Turn In All mode must NEVER promote follow-up pickups after turnin")

    -- Verify slash command /cr turnins and ReturnToAutoMode recovery
    local savedMode = CR.Config:Get("mode")
    local savedPreset = CR.Config:Get("autoPreset")
    local savedEB = CR.EventBus.MarkDirty
    CR.EventBus.MarkDirty = function() end
    CR:HandleSlashCommand("turnins")
    assertEq(CR.Config:Get("mode"), "auto", "/cr turnins must set mode=auto")
    assertEq(CR.Config:Get("autoPreset"), "turnins", "/cr turnins must set autoPreset=turnins")
    CR:ReturnToAutoMode()
    assertEq(CR.Config:Get("mode"), "auto", "ReturnToAutoMode preserves mode=auto")
    assertEq(CR.Config:Get("autoPreset"), "leveling", "ReturnToAutoMode from turnins must switch back to leveling")
    CR.EventBus.MarkDirty = savedEB
    CR.Config:Set("mode", savedMode)
    CR.Config:Set("autoPreset", savedPreset)

    -- Stutter-regression checks:
    -- A) SyncWatches must do 0 Untrack/Track/MarkDirty/SuperTrack calls when same set is already synced even with different Blizzard watch index order
    local rqt = CR.Automation.RouteQuestTracker
    local vr = CR.Automation.VendorRouting
    local savedQL = _G.C_QuestLog
    local savedST = _G.C_SuperTrack
    local savedOT = _G.QuestObjectiveTracker
    local savedOTF = _G.ObjectiveTrackerFrame
    local savedChar = CR.Config.charDb
    local savedVR = vr._serviceOverride

    local watchedList = { 96001, 96002 }
    local addCalls, remCalls, dirtyCalls, stCalls = 0, 0, 0, 0
    local activeST = nil
    _G.ObjectiveTrackerFrame = { GetHeight = function() return 500 end }
    _G.QuestObjectiveTracker = { MarkDirty = function() dirtyCalls = dirtyCalls + 1 end }
    _G.C_QuestLog = {
        GetNumQuestWatches = function() return #watchedList end,
        GetQuestIDForQuestWatchIndex = function(i) return watchedList[i] end,
        AddQuestWatch = function(qID) addCalls = addCalls + 1; watchedList[#watchedList + 1] = qID end,
        RemoveQuestWatch = function(qID)
            remCalls = remCalls + 1
            for idx = #watchedList, 1, -1 do
                if watchedList[idx] == qID then table.remove(watchedList, idx) end
            end
        end,
    }
    _G.C_SuperTrack = {
        GetSuperTrackedQuestID = function() return activeST end,
        SetSuperTrackedQuestID = function(qID) stCalls = stCalls + 1; activeST = qID end,
    }
    local syncPlan = { orderedNodes = { gTurn.nodes["turnin:96001"], gTurn.nodes["turnin:96002"] } }
    local syncSnap = { activeQuests = { [96001] = turnSnap.activeQuests[96001], [96002] = turnSnap.activeQuests[96002] } }
    rqt._lastSyncedWatchSig = nil
    rqt:SyncWatches(syncPlan, syncSnap)
    assertEq(stCalls, 1, "Initial SyncWatches sets super-track once")

    -- Re-shuffle Blizzard watch indices internally to simulate Campaign/Blizzard watch index ordering mismatch
    watchedList = { 96002, 96001 }
    local pAdd, pRem, pDirty, pST = addCalls, remCalls, dirtyCalls, stCalls
    rqt:SyncWatches(syncPlan, syncSnap)
    assertEq(addCalls, pAdd, "Subsequent SyncWatches with same set & synced sig must do 0 AddQuestWatch calls")
    assertEq(remCalls, pRem, "Subsequent SyncWatches with same set & synced sig must do 0 RemoveQuestWatch calls")
    assertEq(dirtyCalls, pDirty, "Subsequent SyncWatches with same set & synced sig must do 0 MarkDirty calls")
    assertEq(stCalls, pST, "SyncWatches must not call SetSuperTrackedQuestID when already super-tracking Step #1")

    -- B) ShouldTriggerProximityPromotion returns false when manualPinnedQuestID is at Step #1
    CR.Config.charDb = CR.Config.charDb or {}
    local savedPin = CR.Config.charDb.manualPinnedQuestID
    CR.Config.charDb.manualPinnedQuestID = 96001
    local pinPlan = { orderedNodes = { gTurn.nodes["turnin:96001"], gTurn.nodes["turnin:96002"] } }
    assertEq(rs:ShouldTriggerProximityPromotion(pinPlan, turnSnap.position, turnSnap), false,
        "Manual pinned quest at Step #1 must suppress proximity step promotion")
    CR.Config.charDb.manualPinnedQuestID = savedPin

    -- C) ShouldTriggerLiveUpdate sees vendor at orderedNodes[2] behind bind_hearth at orderedNodes[1] (no 3s infinite loop)
    vr._serviceOverride = {
        { faction = "A", mapID = 1448, mapName = "Felwood", name = "Trull", npcID = 11104, service = "repair", x = 62.2, y = 24.2 },
    }
    local bhPlan = {
        orderedNodes = {
            { id = "bind_hearth:1", kind = "bind_hearth", locations = { turnSnap.position } },
            { id = "vendor:11104", kind = "vendor", npcID = 11104, locations = { turnSnap.position } },
        },
    }
    local vrSnap = {
        flavor = "forever", faction = "Alliance", position = turnSnap.position,
        trashCount = 3, hasTrash = true, freeBagSlots = 12, lowestDurability = 100, damagedSlots = 0,
    }
    assertEq(vr:ShouldTriggerLiveUpdate(bhPlan, turnSnap.position, vrSnap, true), false,
        "ShouldTriggerLiveUpdate must see vendor at slot #2 behind bind_hearth so it never loops every 3s")

    _G.C_QuestLog = savedQL
    _G.C_SuperTrack = savedST
    _G.QuestObjectiveTracker = savedOT
    _G.ObjectiveTrackerFrame = savedOTF
    CR.Config.charDb = savedChar
    vr._serviceOverride = savedVR
end

-- Test 45: Forever lvl 45-60 QuestTips compilation & UI display + XPBuffBar/DungeonRecommendBar independent stacking
do
    print("[Test 45] Forever lvl 45-60 QuestTips data/UI and XPBuffBar/DungeonRecommendBar stacking")
    local td = CR.UI.TrackerDock
    local xp = CR.UI.XPBuffBar
    local db = CR.UI.DungeonRecommendBar

    -- 1) CR.QuestTips.forever loaded from Data/QuestTips_Forever.lua
    assertTrue(type(CR.QuestTips) == "table" and type(CR.QuestTips.forever) == "table", "CR.QuestTips.forever must be loaded by TOC")
    local tipCount = 0
    for _ in pairs(CR.QuestTips.forever) do tipCount = tipCount + 1 end
    assertTrue(tipCount >= 500, "QuestTips.forever must contain >= 500 lvl 45-60 tips (got " .. tostring(tipCount) .. ")")
    assertTrue(type(CR.QuestTips.forever[5163]) == "string" and #CR.QuestTips.forever[5163] > 5, "Classic quest 5163 must have tip")
    assertTrue(type(CR.QuestTips.forever[91754]) == "string" and #CR.QuestTips.forever[91754] > 5, "Hyjal quest 91754 must have tip")
    assertTrue(type(CR.QuestTips.forever[92094]) == "string" and #CR.QuestTips.forever[92094] > 5, "Hyjal quest 92094 must have tip")
    assertTrue(type(CR.QuestTips.forever[92702]) == "string" and #CR.QuestTips.forever[92702] > 5, "Hyjal quest 92702 must have tip")

    local savedShowTips = CR.Config:Get("showQuestTips")
    CR.Config:Set("showQuestTips", true)
    assertEq(td:ResolveQuestTip({ questID = 92094 }), CR.QuestTips.forever[92094], "ResolveQuestTip must return Forever tip when enabled")
    CR.Config:Set("showQuestTips", false)
    assertEq(td:ResolveQuestTip({ questID = 92094 }), nil, "ResolveQuestTip must return nil when showQuestTips=false")
    CR.Config:Set("showQuestTips", savedShowTips)

    -- 2) Both XPBuffBar & DungeonRecommendBar stay visible simultaneously & stack cleanly with exact width parity
    local function MakeMockBarFrame(initW)
        local f = { _shown = false, _w = initW or 240, _h = 40, _points = {}, rows = {} }
        function f:Show() self._shown = true end
        function f:Hide() self._shown = false end
        function f:IsShown() return self._shown == true end
        function f:SetWidth(w) self._w = w end
        function f:GetWidth() return self._w end
        function f:SetHeight(h) self._h = h end
        function f:GetHeight() return self._h end
        function f:ClearAllPoints() self._points = {} end
        function f:SetPoint(p, rel, rp, x, y) self._points[#self._points + 1] = { p = p, rel = rel, rp = rp, x = x, y = y } end
        return f
    end

    local savedXPFrame = xp.frame
    local savedDBFrame = db.frame
    local savedXPGet = xp.GetActionableBonuses
    local savedDBGet = db.GetRecommendedDungeon
    local savedXPSig = xp._lastSignature

    local dockMock = MakeMockBarFrame(264)
    dockMock:Show()
    local xpMock = MakeMockBarFrame(240)
    xpMock.header = MakeMockBarFrame(240)
    xpMock.body = MakeMockBarFrame(240)
    local rowMock = MakeMockBarFrame(250)
    rowMock.icon = { SetTexture = function() end }
    rowMock.text = { SetText = function() end }
    function rowMock:SetFrameLevel() end
    function rowMock:RegisterForClicks() end
    function rowMock:SetScript() end
    function rowMock:SetAttribute() end
    xpMock.rows = { rowMock }

    local dbMock = MakeMockBarFrame(240)
    dbMock.header = MakeMockBarFrame(240)
    dbMock.button = {
        titleTxt = { SetText = function() end },
        infoTxt = { SetText = function() end },
    }

    xp.frame = xpMock
    db.frame = dbMock
    xp._lastSignature = nil
    local activeBonus = { { kind = "item", itemID = 208092, label = "Use Cozy Sleeping Bag", icon = 134400 } }
    xp.GetActionableBonuses = function() return activeBonus, nil end
    db.GetRecommendedDungeon = function()
        return { id = 1477, name = "The Temple of Atal'Hakkar", minLevel = 47, maxLevel = 60, activeCount = 4, missingCount = 3 }
    end

    local xpH = xp:Refresh(dockMock, nil, nil, 264)
    local dbH = db:Refresh(xpMock, {}, {}, 264)
    assertTrue(xpH > 0 and xpMock:IsShown(), "XPBuffBar must be shown when bonus item is ready")
    assertTrue(dbH > 0 and dbMock:IsShown(), "DungeonRecommendBar must remain shown alongside XPBuffBar")
    assertEq(xpMock:GetWidth(), 264, "XPBuffBar must match explicit TrackerDock width 264")
    assertEq(dbMock:GetWidth(), 264, "DungeonRecommendBar must match explicit TrackerDock width 264")
    assertEq(dbMock._points[1].rel, xpMock, "DungeonRecommendBar must anchor directly below XPBuffBar when both are shown")

    -- Now put XP item on cooldown / hide XPBuffBar -> DungeonRecommendBar stays shown & re-anchors below dockMock!
    activeBonus = {}
    local xpH2 = xp:Refresh(dockMock, nil, nil, 264)
    assertEq(xpH2, 0, "XPBuffBar height returns 0 when no actionable bonuses remain")
    assertEq(xpMock:IsShown(), false, "XPBuffBar hides cleanly when bonuses disappear")
    assertEq(dbMock:IsShown(), true, "DungeonRecommendBar must stay visible when XPBuffBar hides")
    assertEq(dbMock._points[1].rel, dockMock, "DungeonRecommendBar must re-anchor below TrackerDock when XPBuffBar hides")

    xp.frame = savedXPFrame
    db.frame = savedDBFrame
    xp.GetActionableBonuses = savedXPGet
    db.GetRecommendedDungeon = savedDBGet
    xp._lastSignature = savedXPSig
end

print("[Test 46] ClassQuestPlanner cross-zone inclusion, optimal timing windows, deferral, & UI badges")
do
    local cqp = assert(CR.Solver.ClassQuestPlanner, "ClassQuestPlanner must be loaded")
    local prebuilt = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph provider must exist")
    local ds = assert(CR.PrebuiltGraphs.forever, "PrebuiltGraphs.forever must be available")

    local savedMode = CR.Config:Get("mode")
    local savedPreset = CR.Config:Get("autoPreset")
    local savedClassOpt = CR.Config:Get("includeClassQuests")
    local savedTipsOpt = CR.Config:Get("showQuestTips")

    CR.Config:Set("mode", "auto")
    CR.Config:Set("autoPreset", "leveling")
    CR.Config:Set("includeClassQuests", true)
    CR.Config:Set("showQuestTips", true)

    -- 1. Cross-zone inclusion & critical priority for Level 10 Night Elf Druid in Teldrassil
    local druidSnap10 = {
        flavor = "forever",
        level = 10,
        faction = "Alliance",
        raceFile = "NightElf",
        raceID = 4,
        classFile = "DRUID",
        classID = 11,
        position = { uiMapID = 1438, instanceID = 1, x = 56.0, y = 52.0, coordSpace = "map" },
        activeQuests = {},
        completedQuests = {},
    }
    local records10 = prebuilt:CollectQuests(druidSnap10)
    assertTrue(records10[5921] ~= nil, "Lvl 10 Night Elf Druid in Teldrassil must pull cross-zone Bear Form quest 5921")
    local timing10, meta10 = cqp:EvaluateTiming(records10[5921], 10, false, 5921)
    assertEq(timing10, "active_critical", "Bear Form quest 5921 must evaluate as active_critical at lvl 10")
    assertTrue(meta10 and type(meta10.tip) == "string" and meta10.tip ~= "", "Bear Form must provide a timing tip")

    -- Verify Scoring ranks critical class cluster well above nearby standard kill quest
    local classCluster = {
        id = "c_bear",
        quests = { [5921] = records10[5921] },
        nodes = { { id = "pickup:5921", kind = "pickup", questID = 5921, locations = records10[5921].starters } },
        estimatedWorkSeconds = 120,
        locations = records10[5921].starters,
    }
    local localKillCluster = {
        id = "c_local",
        quests = {
            [999901] = { questID = 999901, name = "Boar Hunt", minLevel = 10, questLevel = 10, rewardXP = 850 },
        },
        nodes = {
            { id = "pickup:999901", kind = "pickup", questID = 999901, locations = { { uiMapID = 1438, instanceID = 1, x = 56.2, y = 52.2, coordSpace = "map" } } },
        },
        estimatedWorkSeconds = 60,
        locations = { { uiMapID = 1438, instanceID = 1, x = 56.2, y = 52.2, coordSpace = "map" } },
    }
    local sBear = CR.Solver.Scoring:ScoreCluster(classCluster, druidSnap10.position, druidSnap10, { mode = "auto", autoPreset = "leveling" }, CR.Navigation.TravelOracle, { lockedNodes = {} })
    local sLocal = CR.Solver.Scoring:ScoreCluster(localKillCluster, druidSnap10.position, druidSnap10, { mode = "auto", autoPreset = "leveling" }, CR.Navigation.TravelOracle, { lockedNodes = {} })
    assertTrue(sBear > sLocal, string.format("Critical Bear Form cluster (%s) must outrank nearby generic kill quest (%s)", tostring(sBear), tostring(sLocal)))

    -- 2. Forever-specific Level 20 Cat Form (98393) critical at 20; expired at Level 54
    local catRaw = assert(ds.quests[98393], "Forever Graph must contain Cat Form quest 98393")
    local catTiming20 = cqp:EvaluateTiming(catRaw, 20, false, 98393)
    assertEq(catTiming20, "active_critical", "Forever Cat Form 98393 must be active_critical at lvl 20")
    local druidSnap54 = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        raceFile = "NightElf",
        raceID = 4,
        classFile = "DRUID",
        classID = 11,
        position = { uiMapID = 1438, instanceID = 1, x = 56.0, y = 52.0, coordSpace = "map" },
        activeQuests = {},
        completedQuests = {},
    }
    local records54 = prebuilt:CollectQuests(druidSnap54)
    assertEq(records54[5921], nil, "Lvl 54 Druid must NOT pull expired lvl 10 Bear Form from cross-zone")

    -- 3. Optimal-window deferral: Shaman Call of Water (1528) deferred at 20, active at 22; Warrior Cyclonian (1712) deferred until 34
    local waterRaw = assert(ds.quests[1528], "Graph must contain Shaman Call of Water 1528")
    assertEq(cqp:EvaluateTiming(waterRaw, 20, false, 1528), "deferred", "Call of Water 1528 must defer at lvl 20")
    assertEq(cqp:EvaluateTiming(waterRaw, 22, false, 1528), "active_recommended", "Call of Water 1528 must become active_recommended at lvl 22")
    local shamanSnap20 = {
        flavor = "forever", level = 20, faction = "Horde", raceFile = "Tauren", raceID = 6, classFile = "SHAMAN",
        position = { uiMapID = 1413, instanceID = 1, x = 52.0, y = 30.0, coordSpace = "map" },
        activeQuests = {}, completedQuests = {},
    }
    local waterRec = {
        questID = 1528, name = waterRaw.n, minLevel = 20, questLevel = 20, reqClassMask = 64, rewardXP = 1150,
        starters = { { uiMapID = 1413, instanceID = 1, x = 52.0, y = 30.0, coordSpace = "map" } },
    }
    local waterCluster = {
        id = "c_water",
        quests = { [1528] = waterRec },
        nodes = { { id = "pickup:1528", kind = "pickup", questID = 1528, locations = waterRec.starters } },
        estimatedWorkSeconds = 30,
        locations = waterRec.starters,
    }
    local sWater20 = CR.Solver.Scoring:ScoreCluster(waterCluster, shamanSnap20.position, shamanSnap20, { mode = "auto", autoPreset = "leveling" }, CR.Navigation.TravelOracle, { lockedNodes = {} })
    assertEq(sWater20, -1, "Lvl 20 Shaman Auto:Leveling must defer Call of Water cluster (-1)")
    shamanSnap20.level = 22
    local sWater22 = CR.Solver.Scoring:ScoreCluster(waterCluster, shamanSnap20.position, shamanSnap20, { mode = "auto", autoPreset = "leveling" }, CR.Navigation.TravelOracle, { lockedNodes = {} })
    assertTrue(sWater22 > 0, "Lvl 22 Shaman Auto:Leveling must unlock & boost Call of Water cluster")

    local islanderRaw = assert(ds.quests[1718], "Graph must contain Warrior Berserker Stance 1718")
    local cyclonianRaw = assert(ds.quests[1712], "Graph must contain Warrior Cyclonian 1712")
    assertEq(cqp:EvaluateTiming(islanderRaw, 30, false, 1718), "active_critical", "The Islander 1718 must be active_critical at lvl 30")
    assertEq(cqp:EvaluateTiming(cyclonianRaw, 30, false, 1712), "deferred", "Cyclonian 1712 must defer at lvl 30")
    assertEq(cqp:EvaluateTiming(cyclonianRaw, 34, false, 1712), "active_recommended", "Cyclonian 1712 must open at lvl 34")

    -- 4. Endgame / Sunken Temple / <NYI> filtering
    assertEq(cqp:EvaluateTiming(ds.quests[9053], 52, false, 9053), "optional", "Sunken Temple class quest 9053 must be optional")
    assertEq(cqp:EvaluateTiming(ds.quests[5669], 15, false, 5669), "optional", "<NYI> Priest quest 5669 must be optional")

    -- 5. Class isolation & Config toggle
    local warriorSnap10 = {
        flavor = "forever", level = 10, faction = "Alliance", raceFile = "Human", raceID = 1, classFile = "WARRIOR",
        position = { uiMapID = 1438, instanceID = 1, x = 56.0, y = 52.0, coordSpace = "map" },
        activeQuests = {}, completedQuests = {},
    }
    local wRecords10 = prebuilt:CollectQuests(warriorSnap10)
    assertEq(wRecords10[5921], nil, "Warrior must never pull Druid Bear Form 5921")

    CR.Config:Set("includeClassQuests", false)
    local dRecordsOff = prebuilt:CollectQuests(druidSnap10)
    assertEq(dRecordsOff[5921], nil, "Disabling includeClassQuests must stop cross-zone class quest inclusion")
    CR.Config:Set("includeClassQuests", true)

    -- 6. UI [Class] badge & ClassQuestPlanner tip fallback
    local node5921 = { id = "pickup:5921", kind = "pickup", questID = 5921 }
    local line = CR.UI.TrackerDock:FormatNodeLine(node5921, { quests = { [5921] = records10[5921] } }, druidSnap10)
    assertTrue(line:find("[Class]", 1, true) ~= nil, "TrackerDock:FormatNodeLine must tag class quests with [Class]")
    local savedPlan = CR.currentPlan
    CR.currentPlan = { graph = { quests = { [5921] = records10[5921] } } }
    local tip5921 = CR.UI.TrackerDock:ResolveQuestTip(node5921)
    CR.currentPlan = savedPlan
    assertTrue(type(tip5921) == "string" and tip5921:find("Moonglade", 1, true) ~= nil, "TrackerDock:ResolveQuestTip must fall back to ClassQuestPlanner tip for Bear Form")

    CR.Config:Set("mode", savedMode)
    CR.Config:Set("autoPreset", savedPreset)
    CR.Config:Set("includeClassQuests", savedClassOpt)
    CR.Config:Set("showQuestTips", savedTipsOpt)
end

print("[Test 47] Unified CostModel: optimal-level bell curve, decay urgency, overlap synergy, slot pressure, hearth reservation & ports")
do
    local cm = assert(CR.Solver.CostModel, "CostModel must be loaded")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle must exist")
    local prof = cm:GetProfile("leveling")

    -- 1. Optimal-level bell curve, XP decay, and group softening
    local snapSolo = { level = 30, xpPct = 0.2, inGroup = false }
    local snapGrp  = { level = 30, xpPct = 0.2, inGroup = true }
    local qSweet   = { questID = 98001, name = "Sweet Spot", questLevel = 30, minLevel = 28, rewardXP = 2000 }
    local qOrange  = { questID = 98002, name = "Too High", questLevel = 34, minLevel = 30, rewardXP = 2000 }
    local qDecayed = { questID = 98003, name = "Green Decayed", questLevel = 24, minLevel = 20, rewardXP = 2000 }
    local xpSweet   = cm:ComputeEffectiveQuestXP(qSweet, 30, snapSolo, prof, false)
    local xpOrange  = cm:ComputeEffectiveQuestXP(qOrange, 30, snapSolo, prof, false)
    local xpDecayed = cm:ComputeEffectiveQuestXP(qDecayed, 30, snapSolo, prof, false)
    local xpGrpOrg  = cm:ComputeEffectiveQuestXP(qOrange, 30, snapGrp, prof, false)
    assertTrue(xpSweet > xpOrange, "Yellow quest at delta=0 must outscore deep-orange delta=+4 when solo")
    assertTrue(xpSweet > xpDecayed, "Yellow quest at delta=0 must outscore decayed delta=-6 green quest")
    assertTrue(xpGrpOrg > xpOrange, "Being in a group must soften high-level orange/red quest penalty")

    -- 2. XP-decay cliff urgency for active/ready quests about to decay
    local qBrink = { questID = 98004, name = "Turn In Soon", questLevel = 25, minLevel = 22, rewardXP = 2000 }
    local qMid   = { questID = 98005, name = "Safe Level", questLevel = 27, minLevel = 25, rewardXP = 2000 }
    local xpBrinkReady = cm:ComputeEffectiveQuestXP(qBrink, 30, snapSolo, prof, true)
    local xpMidReady   = cm:ComputeEffectiveQuestXP(qMid, 30, snapSolo, prof, true)
    assertTrue(xpBrinkReady > xpMidReady, "Active/turn-in quest at delta=-5 must gain decay-cliff urgency bonus")

    -- 3. Camp/mob overlap synergy & solo elite difficulty penalty
    local singleArea = {
        kind = "area",
        estimatedWorkSeconds = 120,
        quests = { [98010] = { questID = 98010, name = "Solo Camp", questLevel = 30 } },
        nodes = { { id = "obj:98010:1", kind = "objective", questID = 98010, locations = { { npcID = 5001 } } } },
    }
    local overlapArea = {
        kind = "area",
        estimatedWorkSeconds = 120,
        quests = {
            [98010] = { questID = 98010, name = "Shared Camp A", questLevel = 30 },
            [98011] = { questID = 98011, name = "Shared Camp B", questLevel = 30 },
        },
        nodes = {
            { id = "obj:98010:1", kind = "objective", questID = 98010, locations = { { npcID = 5001 } } },
            { id = "obj:98011:1", kind = "objective", questID = 98011, locations = { { npcID = 5001 } } },
        },
    }
    local eliteArea = {
        kind = "area",
        estimatedWorkSeconds = 120,
        quests = { [98012] = { questID = 98012, name = "Wanted: Hogger (Elite)", questLevel = 30, isElite = true } },
        nodes = { { id = "obj:98012:1", kind = "objective", questID = 98012, locations = { { npcID = 5002 } } } },
    }
    local wSingle = cm:EstimateClusterWorkSeconds(singleArea, snapSolo, prof)
    local wOverlap, ovMeta = cm:EstimateClusterWorkSeconds(overlapArea, snapSolo, prof)
    local wEliteSolo = cm:EstimateClusterWorkSeconds(eliteArea, snapSolo, prof)
    local wEliteGrp = cm:EstimateClusterWorkSeconds(eliteArea, snapGrp, prof)
    assertTrue(wOverlap < wSingle and ovMeta.sharedMobOverlap, "Shared-mob overlapping quests must reduce effective work time")
    assertTrue(wEliteSolo > wSingle * 1.8, "Solo elite area must incur substantial work multiplier")
    assertTrue(wEliteGrp < wEliteSolo, "Group state must remove solo elite work penalty")

    -- 4. Smooth quest-cap shadow price curve
    local s6 = cm:ComputeSlotPressure({ freeLogSlots = 6 }, nil, prof)
    local s4 = cm:ComputeSlotPressure({ freeLogSlots = 4 }, nil, prof)
    local s2 = cm:ComputeSlotPressure({ freeLogSlots = 2 }, nil, prof)
    local s0 = cm:ComputeSlotPressure({ freeLogSlots = 0 }, nil, prof)
    assertTrue(s6.pressure < s4.pressure and s4.pressure < s2.pressure and s2.pressure < s0.pressure, "Slot pressure must increase smoothly as free slots shrink")
    assertTrue(s6.turninScoreMult < s4.turninScoreMult and s4.turninScoreMult < s2.turninScoreMult, "Turn-in multiplier must increase smoothly under slot pressure")
    assertTrue(s6.pickupScoreMult > s4.pickupScoreMult and s4.pickupScoreMult > s2.pickupScoreMult, "Pickup multiplier must decrease smoothly under slot pressure")

    -- 5. Hearthstone opportunity-cost reservation (save hearth when step 3 saves far more than step 1)
    oracle:ClearCache()
    local hsSnap = {
        flavor = "forever",
        level = 25,
        faction = "Horde",
        hearthReady = true,
        hearthBindLocation = "Orgrimmar",
        hearthBindPos = { uiMapID = 1454, instanceID = 1, x = 54.1, y = 68.4, coordSpace = "map" },
        position = { uiMapID = 1454, instanceID = 1, x = 25.0, y = 68.4, coordSpace = "map" }, -- Saves ~94s vs Hearth
        knownFlightNodes = {},
    }
    local hsNodes = {
        { id = "turnin:98101", kind = "turnin", questID = 98101, estimatedWorkSeconds = 5,
          locations = { { uiMapID = 1454, instanceID = 1, x = 54.1, y = 68.4, coordSpace = "map" } } },
        { id = "obj:98102:1", kind = "objective", questID = 98102, estimatedWorkSeconds = 30,
          locations = { { uiMapID = 1413, instanceID = 1, x = 44.5, y = 80.0, coordSpace = "map" } } }, -- South Barrens
        { id = "turnin:98102", kind = "turnin", questID = 98102, estimatedWorkSeconds = 5,
          locations = { { uiMapID = 1454, instanceID = 1, x = 54.1, y = 68.4, coordSpace = "map" } } }, -- Back to Orgrimmar (~622s saved)
    }
    local res = cm:SelectOptimalHearthStep(hsNodes, hsSnap.position, hsSnap, oracle, { autoPreset = "leveling" })
    assertTrue(res ~= nil and res.conserveStep1 == true and res.targetStepIdx == 3,
        string.format("Must reserve Hearthstone on Step 1 for high-savings Step 3 (got conserve=%s idx=%s)", tostring(res and res.conserveStep1), tostring(res and res.targetStepIdx)))

    -- 6. Expanded transports & port chaining (Deeprun Tram, Engineering Item Teleport, Teleport -> Boat)
    oracle:ClearCache()
    local tramSnap = { flavor = "forever", faction = "Alliance", knownFlightNodes = {}, hearthReady = false }
    local swPos = { uiMapID = 1453, instanceID = 0, x = 60.0, y = 40.0, coordSpace = "map" }
    local ifPos = { uiMapID = 1455, instanceID = 0, x = 68.0, y = 50.0, coordSpace = "map" }
    local tramJourney = oracle:PlanJourney(swPos, ifPos, tramSnap)
    assertEq(tramJourney.mode, "tram", "Stormwind -> Ironforge with no FPs must route via Deeprun Tram")

    local ripperSnap = {
        flavor = "forever", faction = "Alliance", knownFlightNodes = {}, hearthReady = false,
        readyTeleportItems = { [18984] = true }, -- Dimensional Ripper - Everlook
    }
    local wsPos = { uiMapID = 1452, instanceID = 1, x = 61.3, y = 38.8, coordSpace = "map" }
    local itemJourney = oracle:PlanJourney(swPos, wsPos, ripperSnap)
    assertEq(itemJourney.mode, "item_teleport", "Ready Dimensional Ripper - Everlook must teleport directly to Winterspring")

    local druidPortBoatSnap = {
        flavor = "forever", faction = "Alliance", classFile = "DRUID", level = 35,
        knownSpells = { [18960] = true },
        knownFlightNodes = { [49] = true, [26] = true }, -- Moonglade + Auberdine
        hearthReady = false,
    }
    local silithusPos = { uiMapID = 1451, instanceID = 1, x = 50.0, y = 40.0, coordSpace = "map" }
    local comboJourney = oracle:PlanJourney(silithusPos, swPos, druidPortBoatSnap)
    assertEq(comboJourney.mode, "teleport_moonglade", "Silithus Druid heading to Stormwind must chain Teleport: Moonglade -> FP -> Auberdine Boat")
    assertTrue(#comboJourney.legs >= 3, "Teleport -> Boat combo must contain teleport, onward travel, and boat legs")

    -- 7. /cr cost diagnostic formatter
    local lines = cm:FormatPlanBreakdown({ preset = "leveling", orderedNodes = hsNodes, hearthReservation = res, graph = { quests = {} } }, hsSnap, oracle)
    assertTrue(#lines >= 4, "CostModel:FormatPlanBreakdown must produce header, reservation note, and step breakdown lines")
end

print("[Test 48] VendorAlertBar non-disruptive routing & All-Profession ProfessionPlanner")
do
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local vb = assert(CR.UI.VendorAlertBar, "VendorAlertBar required")
    local pp = assert(CR.Solver.ProfessionPlanner, "ProfessionPlanner required")
    local prebuilt = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local savedModeV = CR.Config:Get("vendorRoutingMode")
    local savedBannerV = CR.Config:Get("showVendorBanner")
    local savedIncludeP = CR.Config:Get("includeProfessions")
    local savedOVR = vr._serviceOverride
    local savedCD = vr._recentMerchantVisitUntil
    local savedReq = vr._userRequestedDetour
    local savedDis = vr._dismissedSig
    local savedVBFrame = vb.frame
    local savedMarkDirty = CR.EventBus.MarkDirty

    CR.Config:Set("vendorRoutingMode", "notify")
    CR.Config:Set("showVendorBanner", true)
    CR.Config:Set("includeProfessions", true)
    vr._recentMerchantVisitUntil = 0
    vr._userRequestedDetour = false
    vr._dismissedSig = nil
    vr._serviceOverride = {
        { faction = "A", mapID = 1448, mapName = "Felwood", name = "Trull", npcID = 11104, service = "repair", x = 62.5, y = 24.4 },
    }

    -- 1) Notify mode must NOT interrupt Step #1 quest when bags fill, and exposes vendorRecommendation for VendorAlertBar
    local qStep = { id = "obj:8461:1", kind = "objective", questID = 8461, locations = { { uiMapID = 1448, instanceID = 1, x = 50, y = 50, coordSpace = "map" } } }
    local fullSnap = {
        flavor = "forever", faction = "Alliance",
        position = { uiMapID = 1448, instanceID = 1, x = 40, y = 40, mapX = 40, mapY = 40, coordSpace = "map" },
        freeBagSlots = 2, trashCount = 5, hasTrash = true, lowestDurability = 72, damagedSlots = 3, hasDamagedGear = true,
    }
    local pNotify = vr:InjectVendorStep({ orderedNodes = { qStep }, graph = { quests = {} } }, fullSnap)
    assertEq(pNotify.orderedNodes[1].id, "obj:8461:1", "Default notify mode must keep quest Step #1 uninterrupted when bags fill")
    assertTrue(pNotify.vendorRecommendation ~= nil and pNotify.vendorRecommendation.npcID == 11104, "vendorRecommendation must be populated for banner UI")

    local vbMock = {
        _w = 240, _h = 56, _shown = false, _points = {},
        SetWidth = function(s, w) s._w = w end,
        GetWidth = function(s) return s._w end,
        SetHeight = function(s, h) s._h = h end,
        GetHeight = function(s) return s._h end,
        ClearAllPoints = function(s) s._points = {} end,
        SetPoint = function(s, p, rel, rp, x, y) s._points[#s._points + 1] = { p = p, rel = rel, rp = rp, x = x, y = y } end,
        Show = function(s) s._shown = true end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown == true end,
        header = { SetWidth = function(s, w) s._w = w end },
        button = { titleTxt = { SetText = function(s, t) s._text = t end }, infoTxt = { SetText = function(s, t) s._text = t end } },
    }
    local anchorMock = { GetWidth = function() return 264 end }
    vb.frame = vbMock
    local vbH = vb:Refresh(anchorMock, fullSnap, pNotify, 264)
    assertTrue(vbH > 0 and vbMock:IsShown(), "VendorAlertBar must appear when trash/low gear/bags-full detected")
    assertEq(vbMock:GetWidth(), 264, "VendorAlertBar must sync width with TrackerDock")
    assertTrue(vbMock.button.titleTxt._text:find("Trull", 1, true) ~= nil, "VendorAlertBar title must show repair vendor name")
    assertTrue(vbMock.button.infoTxt._text:find("Click for details", 1, true) ~= nil, "VendorAlertBar subtitle must prompt click for details")

    -- 2) Clicking banner requests detour -> Step #1 becomes Trull; OnMerchantClosed resets & resumes quest route
    CR.EventBus.MarkDirty = function() end
    vr:RequestVendorDetour()
    local pDetour = vr:InjectVendorStep({ orderedNodes = { qStep }, graph = { quests = {} } }, fullSnap)
    assertEq(pDetour.orderedNodes[1].kind, "vendor", "RequestVendorDetour must route Step #1 to vendor")
    assertEq(pDetour.orderedNodes[1].npcID, 11104, "User-requested detour must target Trull")
    vb:Refresh(anchorMock, fullSnap, pDetour, 264)
    assertTrue(vbMock.button.infoTxt._text:find("Routing", 1, true) ~= nil, "Active vendor detour must show Routing status")
    vr:OnMerchantClosed()
    assertEq(vr:IsDetourActive(), false, "Closing merchant must clear user vendor detour and resume questing")

    -- 3) Live GetSkills maps Classic GetSkillLineInfo profession names to numeric skillIDs + caps
    local savedNumSL, savedSLInfo = _G.GetNumSkillLines, _G.GetSkillLineInfo
    cap:InvalidateSkills()
    _G.GetNumSkillLines = function() return 5 end
    _G.GetSkillLineInfo = function(i)
        local rows = {
            { "Professions", true, true, 0, 0, 0, 0 },
            { "Leatherworking", false, false, 215, 0, 0, 225 },
            { "Skinning", false, false, 225, 0, 0, 300 },
            { "First Aid", false, false, 225, 0, 0, 225 },
            { "Cooking", false, false, 140, 0, 0, 150 },
        }
        local r = rows[i]
        return r[1], r[2], r[3], r[4], r[5], r[6], r[7]
    end
    local liveSkills, liveCaps = cap:GetSkills()
    assertEq(liveSkills[165], 215, "GetSkills must map 'Leatherworking' to skillID 165 = 215")
    assertEq(liveCaps[165], 225, "GetSkills must capture Leatherworking maxRank 225")
    assertEq(liveSkills[129], 225, "GetSkills must map 'First Aid' to skillID 129 = 225")
    assertEq(liveSkills[185], 140, "GetSkills must map 'Cooking' to skillID 185 = 140")
    cap:InvalidateSkills()
    _G.GetNumSkillLines, _G.GetSkillLineInfo = savedNumSL, savedSLInfo

    -- 4) Cross-zone profession quest inclusion (LW Wild Leather / Spec + First Aid Triage + isolation)
    local lwSnap42 = {
        flavor = "forever", level = 42, faction = "Alliance", raceFile = "NightElf", raceID = 4, classFile = "ROGUE",
        position = { uiMapID = 1446, instanceID = 1, x = 51, y = 29, coordSpace = "map" },
        skills = { [165] = 225, [129] = 225 },
        skillCaps = { [165] = 225, [129] = 225 },
        activeQuests = {}, completedQuests = {},
    }
    local lwRecs = prebuilt:CollectQuests(lwSnap42)
    assertTrue(lwRecs[2848] ~= nil, "LW 225 at Lvl 42 must pull cross-zone Wild Leather quest 2848")
    assertTrue(lwRecs[5141] ~= nil, "LW 225 at Lvl 42 must pull Leatherworking specialization quest 5141")
    assertTrue(lwRecs[6624] ~= nil, "First Aid 225 at Lvl 42 must pull Triage quest 6624")
    assertTrue(lwRecs[5283] == nil, "Non-Blacksmith must NEVER pull Blacksmithing quest 5283")

    -- 5) Trainer cap milestone (LW 215/225 near Drakk Stonehand in Hinterlands 1425) + recipe pickup
    local hinterPos = { uiMapID = 1425, instanceID = 0, x = 14.0, y = 44.0, mapX = 14.0, mapY = 44.0, coordSpace = "map" }
    local trNode = pp:EvaluateTrainerStep({
        level = 40, faction = "Alliance", position = hinterPos,
        skills = { [165] = 215 }, skillCaps = { [165] = 225 },
    })
    assertTrue(trNode ~= nil and trNode.kind == "prof_trainer" and trNode.npcID == 11097,
        "LW 215/225 near Drakk Stonehand must emit prof_trainer step to unlock 300")
    local noTrLow = pp:EvaluateTrainerStep({
        level = 40, faction = "Alliance", position = hinterPos,
        skills = { [165] = 100 }, skillCaps = { [165] = 225 },
    })
    assertEq(noTrLow, nil, "LW 100/225 must NOT trigger Artisan trainer milestone")

    local savedItemCount = _G.GetItemCount
    local mockBagHasRecipe = 0
    _G.GetItemCount = function(id) return id == 8409 and mockBagHasRecipe or 0 end
    local feralasPos = { uiMapID = 1444, instanceID = 1, x = 31.0, y = 43.0, mapX = 31.0, mapY = 43.0, coordSpace = "map" }
    local rxNode = pp:EvaluateRecipeStep({
        level = 40, faction = "Alliance", position = feralasPos,
        skills = { [165] = 205 }, skillCaps = { [165] = 225 },
    })
    assertTrue(rxNode ~= nil and rxNode.kind == "prof_recipe" and rxNode.itemID == 8409,
        "LW 205 passing Jangdor in Feralas must recommend Pattern: Nightscape Shoulders")
    mockBagHasRecipe = 1
    assertEq(pp:EvaluateRecipeStep({
        level = 40, faction = "Alliance", position = feralasPos,
        skills = { [165] = 205 }, skillCaps = { [165] = 225 },
    }), nil, "Once recipe item is in bags, EvaluateRecipeStep must clear it")
    _G.GetItemCount = savedItemCount

    -- 6) UI formatting & /cr prof summary
    assertTrue(td:FormatNodeLine(trNode):find("Train Leatherworking", 1, true) ~= nil, "TrackerDock must format prof_trainer")
    assertTrue(td:FormatNodeLine(rxNode):find("Buy Recipe", 1, true) ~= nil, "TrackerDock must format prof_recipe")
    assertTrue(td:FormatNodeLine({ id = "pickup:2848", kind = "pickup", questID = 2848 }, { quests = { [2848] = lwRecs[2848] } }):find("[Prof]", 1, true) ~= nil,
        "TrackerDock must add [Prof] badge on profession quests")
    local summary = pp:GetPlanSummaryLines(lwSnap42)
    assertTrue(#summary >= 2 and summary[1]:find("Leatherworking", 1, true) ~= nil, "GetPlanSummaryLines must list LW target & craft coaching")

    CR.EventBus.MarkDirty = savedMarkDirty
    vb.frame = savedVBFrame
    vr._serviceOverride = savedOVR
    vr._recentMerchantVisitUntil = savedCD
    vr._userRequestedDetour = savedReq
    vr._dismissedSig = savedDis
    CR.Config:Set("vendorRoutingMode", savedModeV)
    CR.Config:Set("showVendorBanner", savedBannerV)
    CR.Config:Set("includeProfessions", savedIncludeP)
end

print("[Test 49] Auctionator AH pricing, junk sell protection, dual-row VendorAlertBar & AH detour")
do
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local vb = assert(CR.UI.VendorAlertBar, "VendorAlertBar required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    local savedAuc = _G.Auctionator
    local savedContainer = _G.C_Container
    local savedItem = _G.C_Item
    local savedGetInfo = _G.GetItemInfo
    local savedNumSlots = _G.GetContainerNumSlots
    local savedUseItem = _G.UseContainerItem
    local savedPrint = CR.Print
    local savedOVR = vr._serviceOverride
    local savedCD = vr._recentMerchantVisitUntil
    local savedAHCD = vr._recentAHVisitUntil
    local savedReqV = vr._userRequestedDetour
    local savedReqA = vr._userRequestedAHDetour
    local savedVBFrame = vb.frame
    local savedMarkDirty = CR.EventBus.MarkDirty
    local savedModeV = CR.Config:Get("vendorRoutingMode")
    local savedBannerV = CR.Config:Get("showVendorBanner")

    CR.Config:Set("vendorRoutingMode", "notify")
    CR.Config:Set("showVendorBanner", true)
    vr._recentMerchantVisitUntil = 0
    vr._recentAHVisitUntil = 0
    vr._userRequestedDetour = false
    vr._userRequestedAHDetour = false
    vr._dismissedSig = nil
    vr._dismissedAHSig = nil
    CR.EventBus.MarkDirty = function() end
    CR.Print = function() end

    -- Mock Auctionator.API.v1:
    --   77001 = BoE Green Sword (vendor 40s, AH 8g)
    --   77002 = Rare Collector Grey (vendor 20s, AH 12g -> must NOT auto-sell!)
    --   77003 = Plain Grey Junk (vendor 10s, AH 5s -> safe to sell)
    --   77004 = Marginal Herb (vendor 50s, AH 58s -> net after cut+deposit <= vendor+minProfit -> not worth AH)
    local mockPrices = {
        [77001] = { ah = 80000,  vp = 4000, q = 2, cid = 2, scid = 7, bt = 2, name = "Green BoE Blade" },
        [77002] = { ah = 120000, vp = 2000, q = 0, cid = 4, scid = 0, bt = 0, name = "Collector Grey Item" },
        [77003] = { ah = 500,    vp = 1000, q = 0, cid = 0, scid = 0, bt = 0, name = "Worthless Grey Trash" },
        [77004] = { ah = 5800,   vp = 5000, q = 1, cid = 7, scid = 9, bt = 0, name = "Marginal Herb" },
    }
    _G.Auctionator = {
        API = {
            v1 = {
                GetAuctionPriceByItemID = function(caller, id)
                    assertTrue(type(caller) == "string" and caller ~= "", "Auctionator API requires callerID")
                    return mockPrices[id] and mockPrices[id].ah or nil
                end,
                GetVendorPriceByItemID = function(caller, id)
                    return mockPrices[id] and mockPrices[id].vp or nil
                end,
            },
        },
    }

    -- 1) Profit calculation accuracy & boundary rejections
    local pGreen = vr:EvaluateItemAuctionProfit(77001, nil, 1, 2, false, 2, 7)
    assertTrue(pGreen ~= nil and pGreen.isWorthAH == true and pGreen.netGain > 70000, "8g BoE vs 40s vendor must be AH-worthy")
    local pMarg = vr:EvaluateItemAuctionProfit(77004, nil, 1, 1, false, 7, 9)
    assertTrue(pMarg ~= nil and pMarg.isWorthAH == false, "Marginal item below profit threshold after cut+deposit must not route to AH")
    assertEq(vr:EvaluateItemAuctionProfit(77001, nil, 1, 2, true, 2, 7), nil, "Soulbound item must never be appraised for AH")
    assertEq(vr:EvaluateItemAuctionProfit(77001, nil, 1, 1, false, 12, 0), nil, "Quest item must never be appraised for AH")
    assertEq(vr:EvaluateItemAuctionProfit(77001, nil, 1, 1, false, 0, 5), nil, "Food/drink consumable must be excluded")

    -- 2) Bag scan & auto-sell protection on OnMerchantShow
    local bagSlots = {
        { itemID = 77001, quality = 2, stackCount = 1, isBound = false },
        { itemID = 77002, quality = 0, stackCount = 1, isBound = false },
        { itemID = 77003, quality = 0, stackCount = 1, isBound = false },
        { itemID = 77004, quality = 1, stackCount = 1, isBound = false },
    }
    local soldSlots = {}
    _G.C_Container = {
        GetContainerNumSlots = function(b) return (b == 0) and #bagSlots or 0 end,
        GetContainerItemInfo = function(b, s) return (b == 0) and bagSlots[s] or nil end,
        GetContainerItemQuestInfo = function() return { isQuestItem = false } end,
        UseContainerItem = function(b, s) soldSlots[#soldSlots + 1] = b .. ":" .. s end,
    }
    _G.C_Item = {
        GetItemInfo = function(id)
            local m = mockPrices[id]
            if m then return m.name, nil, m.q, 1, 1, "", "", 1, "", "", m.vp, m.cid, m.scid, m.bt end
        end,
    }
    _G.GetItemInfo = _G.C_Item.GetItemInfo
    _G.GetContainerNumSlots = _G.C_Container.GetContainerNumSlots
    _G.UseContainerItem = _G.C_Container.UseContainerItem

    local bagSummary = vr:ScanBagsForAuctionItems()
    assertEq(bagSummary.itemCount, 2, "ScanBagsForAuctionItems must find BoE green + valuable collector grey (2 items)")
    assertEq(bagSummary.heldGreyCount, 1, "Must count 1 AH-worthy grey item to protect")
    assertTrue(bagSummary.totalGainCopper > 180000, "Net gain over vendor must exceed 18g")

    vr:OnMerchantShow()
    assertEq(#soldSlots, 1, "OnMerchantShow must sell only 1 plain grey trash slot")
    assertEq(soldSlots[1], "0:3", "OnMerchantShow must sell slot 3 (Worthless Grey) and protect slot 2 (12g Grey)")
    assertEq(vr._lastProtectedGreyCount, 1, "VendorRouting must record 1 protected grey item")

    -- 3) Non-disruptive AH alert + Dual-row VendorAlertBar + RequestAHDetour / OnAuctionHouseClosed resume
    vr._recentMerchantVisitUntil = 0
    vr._serviceOverride = {
        { faction = "A", mapID = 1453, mapName = "Stormwind City", name = "Aldric Moore", npcID = 1285, service = "repair", x = 56.6, y = 61.5 },
    }
    local swSnap = {
        flavor = "forever", faction = "Alliance",
        position = { uiMapID = 1453, instanceID = 0, x = 57.0, y = 62.0, mapX = 57.0, mapY = 62.0, coordSpace = "map" },
        freeBagSlots = 8, trashCount = 1, hasTrash = true, lowestDurability = 80, damagedSlots = 2, hasDamagedGear = true,
        ahSummary = bagSummary,
    }
    local qStep = { id = "obj:101:1", kind = "objective", questID = 101, locations = { swSnap.position } }
    local pDual = vr:InjectVendorStep({ orderedNodes = { qStep }, graph = { quests = {} } }, swSnap)
    assertEq(pDual.orderedNodes[1].id, "obj:101:1", "Default notify mode keeps quest Step #1 active even with 18g AH loot")
    assertTrue(pDual.vendorRecommendation ~= nil and pDual.ahRecommendation ~= nil, "Both vendor & AH recommendations must populate")
    assertEq(pDual.ahRecommendation.npcID, 8719, "Alliance in Stormwind must pick Auctioneer Fitch (8719)")

    local function MakeMockRow()
        return {
            titleTxt = { SetText = function(s, t) s._t = t end },
            infoTxt = { SetText = function(s, t) s._t = t end },
            _shown = false,
            Show = function(s) s._shown = true end,
            Hide = function(s) s._shown = false end,
            IsShown = function(s) return s._shown end,
            ClearAllPoints = function() end,
            SetPoint = function() end,
        }
    end
    local vRow, aRow = MakeMockRow(), MakeMockRow()
    local dualMock = {
        _w = 240, _h = 56, _shown = false, _points = {},
        SetWidth = function(s, w) s._w = w end, GetWidth = function(s) return s._w end,
        SetHeight = function(s, h) s._h = h end, GetHeight = function(s) return s._h end,
        ClearAllPoints = function(s) s._points = {} end,
        SetPoint = function(s, p, rel, rp, x, y) s._points[#s._points + 1] = { p = p, rel = rel } end,
        Show = function(s) s._shown = true end, Hide = function(s) s._shown = false end, IsShown = function(s) return s._shown end,
        header = { SetWidth = function() end, Text = { SetText = function(s, t) s._t = t end } },
        body = {},
        vendorBtn = vRow, button = vRow, ahBtn = aRow,
    }
    vb.frame = dualMock
    local hDual = vb:Refresh({ GetWidth = function() return 264 end }, swSnap, pDual, 264)
    assertEq(hDual, 101, "Dual-row Vendor + AH alert bar must expand cleanly to 98+3=101px")
    assertTrue(vRow:IsShown() and aRow:IsShown(), "Both Vendor and AH rows must be visible")
    assertEq(dualMock.header.Text._t, "Repair & Auction", "Header must say 'Repair & Auction' when both rows shown")

    vr:RequestAHDetour()
    local pAH = vr:InjectVendorStep({ orderedNodes = { qStep }, graph = { quests = {} } }, swSnap)
    assertEq(pAH.orderedNodes[1].kind, "auction", "RequestAHDetour must promote auctioneer to Step #1")
    assertEq(ml:GetRouteStyle("auction").badge, "AH", "Auction marker badge must be 'AH'")
    assertTrue(td:FormatNodeLine(pAH.orderedNodes[1]):find("Auction House:", 1, true) ~= nil, "TrackerDock must format Auction House step")
    vr:OnAuctionHouseClosed()
    assertEq(vr:IsAHDetourActive(), false, "Closing Auction House must resume quest route automatically")

    CR.Print = savedPrint
    CR.EventBus.MarkDirty = savedMarkDirty
    vb.frame = savedVBFrame
    _G.Auctionator = savedAuc
    _G.C_Container = savedContainer
    _G.C_Item = savedItem
    _G.GetItemInfo = savedGetInfo
    _G.GetContainerNumSlots = savedNumSlots
    _G.UseContainerItem = savedUseItem
    vr._serviceOverride = savedOVR
    vr._recentMerchantVisitUntil = savedCD
    vr._recentAHVisitUntil = savedAHCD
    vr._userRequestedDetour = savedReqV
    vr._userRequestedAHDetour = savedReqA
    CR.Config:Set("vendorRoutingMode", savedModeV)
    CR.Config:Set("showVendorBanner", savedBannerV)
end

print("[Test 50] Classic Zero-Objective Interior-Finisher Dungeon Quests & Compact Auto Button")
do
    local prebuilt = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph provider must exist")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph must exist")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse must exist")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver must exist")
    local td = assert(CR.UI.TrackerDock, "TrackerDock must exist")
    local oracle = CR.Navigation.TravelOracle

    local savedMode = CR.Config:Get("mode")
    local savedPreset = CR.Config:Get("autoPreset")
    local savedSub = CR.Config:Get("targetSubMode")
    local savedTargets = CR.Config:GetTargetQuests()
    local savedRetailPrebuilt = CR.PrebuiltGraphs and CR.PrebuiltGraphs.retail
    local savedDockFrame = td.frame
    local savedRelayout = td.Relayout
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot

    -- 1. Real Graph_Forever records for [3447] Secret of the Circle and [3446] Into the Depths
    local tanarisSnap = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceFile = "NightElf",
        raceID = 4,
        classFile = "DRUID",
        classID = 11,
        position = { uiMapID = 1446, instanceID = 1, x = 52.7, y = 45.9, coordSpace = "map" },
        questLogCap = 40,
        questLogCount = 3,
        freeLogSlots = 37,
        completedQuests = {},
        activeQuests = {
            [3447] = { questID = 3447, title = "Secret of the Circle", level = 51, isComplete = true, isDungeon = true, objectives = {} },
            [3446] = { questID = 3446, title = "Into the Depths", level = 51, isComplete = true, isDungeon = true, objectives = {} },
            [993447] = { questID = 993447, title = "Tanaris Courier", level = 54, isComplete = true, isDungeon = false, objectives = {} },
        },
    }

    local recs = prebuilt:CollectQuests(tanarisSnap, { questIDs = { 3447, 3446, 179 } })
    local r3447 = assert(recs[3447], "Quest 3447 Secret of the Circle must load from Graph_Forever")
    local r3446 = assert(recs[3446], "Quest 3446 Into the Depths must load from Graph_Forever")
    assertEq(r3447.hasInteriorFinisher, true, "3447 must flag hasInteriorFinisher=true")
    assertEq(r3446.hasInteriorFinisher, true, "3446 must flag hasInteriorFinisher=true")
    assertTrue(#(r3447.finishers or {}) >= 1, "3447 must point finisher at Sunken Temple entrance")
    assertEq(r3447.finishers[1].uiMapID, 1435, "3447 finisher must be Sunken Temple entrance in Swamp of Sorrows (1435), not Tanaris (1446)")
    assertEq(r3447.finishers[1].isDungeonEntrance, true, "3447 finisher must be tagged isDungeonEntrance")
    assertTrue(r3447.finishers[1].npcID ~= 7771, "3447 must NOT point back to Marvon Rivetseeker (7771)")
    assertEq(r3446.finishers[1].uiMapID, 1435, "3446 finisher must be Sunken Temple entrance (1435)")

    -- Forever explicit-fn quest (179 Dwarven Outfitters has fn=nil + ob>0 -> wait, test a quest with explicit fn, e.g. 247 or 1653 check):
    -- Verify 1653 (non-dungeon ob=0 fn=nil) sets hasMissingFinisher=true instead of copying starter
    local recsMissing = prebuilt:CollectQuests(tanarisSnap, { questIDs = { 1653 } })
    if recsMissing[1653] then
        assertEq(recsMissing[1653].hasMissingFinisher, true, "Forever non-dungeon ob=0 fn=nil quest must set hasMissingFinisher=true")
        assertEq(#(recsMissing[1653].finishers or {}), 0, "Forever non-dungeon missing-finisher quest must not copy starter as finisher")
    end

    -- Verify Retail flavor retains starters fallback when raw.fn is absent
    CR.PrebuiltGraphs = CR.PrebuiltGraphs or {}
    CR.PrebuiltGraphs.retail = {
        quests = {
            [880001] = { n = "Retail Talk", ml = 10, ql = 10, z = 1453, st = { { m = 1453, x = 50, y = 50, id = 1234 } } },
        },
        byZone = { [1453] = { 880001 } },
    }
    local retailRecs = prebuilt:CollectQuests({ flavor = "retail", position = { uiMapID = 1453, instanceID = 0, x = 50, y = 50 } }, { questIDs = { 880001 } })
    assertTrue(retailRecs[880001] and retailRecs[880001].finishers and retailRecs[880001].finishers[1] and retailRecs[880001].finishers[1].npcID == 1234,
        "Retail non-dungeon quest without raw.fn must preserve starters fallback")
    CR.PrebuiltGraphs.retail = savedRetailPrebuilt

    -- 2. Build Graph with 3447, 3446, and a genuine outdoor ready quest in Tanaris (993447)
    local graph = qg:New()
    graph:AddQuestRecord(r3447)
    graph:AddQuestRecord(r3446)
    graph:AddQuestRecord({
        questID = 993447,
        name = "Tanaris Courier",
        source = "Mock",
        minLevel = 54,
        questLevel = 54,
        zoneMapID = 1446,
        isDungeon = false,
        rewardXP = 6000,
        prereqAll = {},
        prereqAny = {},
        exclusiveWith = {},
        blockedAfter = {},
        rewardRep = {},
        starters = { { uiMapID = 1446, instanceID = 1, x = 52.5, y = 45.8, npcID = 7724, coordSpace = "map" } },
        finishers = { { uiMapID = 1446, instanceID = 1, x = 51.0, y = 29.0, npcID = 5594, coordSpace = "map" } },
        objectives = {},
    })
    graph:AnalyzeConnectivity()
    local collapsed = lc:Collapse(graph, tanarisSnap, {})
    local clusters = CR.Graph.SpatialCluster:Build(collapsed, false)

    -- 3. Auto: Leveling must EXCLUDE turnin:3447 and turnin:3446 while routing the genuine outdoor turn-in
    CR.Config:Set("mode", "auto")
    CR.Config:Set("autoPreset", "leveling")
    local lvlPlan = rs:CreateSolveJob(collapsed, clusters, tanarisSnap, { mode = "auto", autoPreset = "leveling" }):RunToCompletion()
    assertNotContainsNode(lvlPlan.orderedNodes, "turnin:3447", "Auto Leveling must NOT emit interior-finisher turnin:3447")
    assertNotContainsNode(lvlPlan.orderedNodes, "turnin:3446", "Auto Leveling must NOT emit interior-finisher turnin:3446")
    assertContainsNode(lvlPlan.orderedNodes, "turnin:993447", "Auto Leveling must still emit genuine outdoor turnin:993447")

    -- 4. Auto: Turn In All must EXCLUDE turnin:3447 and turnin:3446 while keeping outdoor ready turn-in
    CR.Config:Set("autoPreset", "turnins")
    local turninPlan = rs:CreateSolveJob(collapsed, clusters, tanarisSnap, { mode = "auto", autoPreset = "turnins" }):RunToCompletion()
    assertNotContainsNode(turninPlan.orderedNodes, "turnin:3447", "Turn In All must NOT emit interior-finisher turnin:3447")
    assertNotContainsNode(turninPlan.orderedNodes, "turnin:3446", "Turn In All must NOT emit interior-finisher turnin:3446")
    assertContainsNode(turninPlan.orderedNodes, "turnin:993447", "Turn In All must keep outdoor ready turnin:993447")

    -- 5. Target mode on 3447 must route to Sunken Temple entrance (1435) and format cleanly in TrackerDock
    CR.Config:Set("mode", "target")
    CR.Config:Set("targetSubMode", "focused")
    CR.Config:ClearTargets()
    CR.Config:AddTargetQuest(3447)
    local targetCollapsed = lc:Collapse(graph, tanarisSnap, { targetSet = { [3447] = true } })
    local targetClusters = CR.Graph.SpatialCluster:Build(targetCollapsed, false)
    local targetPlan = rs:CreateSolveJob(targetCollapsed, targetClusters, tanarisSnap, {
        mode = "target",
        targetSubMode = "focused",
        targetQuestIDs = { 3447 },
    }):RunToCompletion()
    assertContainsNode(targetPlan.orderedNodes, "turnin:3447", "Target mode on 3447 must keep turnin:3447")
    local stNode = nil
    for _, n in ipairs(targetPlan.orderedNodes) do
        if n.id == "turnin:3447" then stNode = n break end
    end
    assertTrue(stNode and stNode.locations and stNode.locations[1] and stNode.locations[1].uiMapID == 1435,
        "Targeted turnin:3447 must point to Sunken Temple entrance (Swamp of Sorrows 1435)")
    local lineTxt = td:FormatNodeLine(stNode, graph, tanarisSnap)
    assertTrue(lineTxt:find("Dungeon:", 1, true) ~= nil and lineTxt:find("Turn in:", 1, true) == nil,
        "TrackerDock line for 3447 must show 'Dungeon: Secret of the Circle', not 'Turn in:' (got: " .. tostring(lineTxt) .. ")")
    local detailTxt = td:ResolveLocationDetails(stNode, graph, tanarisSnap) or ""
    assertTrue(detailTxt:find("Complete inside", 1, true) ~= nil and detailTxt:find("Entrance:", 1, true) ~= nil,
        "TrackerDock detail must explain 'Complete inside ... Entrance:' (got: " .. tostring(detailTxt) .. ")")

    -- 6. Compact 'Auto' button text & width <= 52 in Target and Turn In All modes
    local savedCreateFrame = _G.CreateFrame
    local savedUIParent = _G.UIParent
    _G.UIParent = _G.UIParent or {}
    _G.CreateFrame = function(fType, name, parent, template)
        local obj = {
            _w = 240, _h = 100, _shown = true, _text = "", _points = {},
            SetSize = function(s, w, h) s._w = w; s._h = h end,
            SetWidth = function(s, w) s._w = w end, GetWidth = function(s) return s._w end,
            SetHeight = function(s, h) s._h = h end, GetHeight = function(s) return s._h end,
            SetPoint = function(s, ...) s._points[#s._points + 1] = { ... } end,
            ClearAllPoints = function(s) s._points = {} end,
            SetScript = function() end, RegisterForClicks = function() end, SetClampedToScreen = function() end,
            SetText = function(s, t) s._text = t end, GetText = function(s) return s._text end,
            SetJustifyH = function() end, SetWordWrap = function() end, SetTextColor = function() end,
            SetColorTexture = function() end, SetBackdrop = function() end, SetBackdropColor = function() end,
            SetEnabled = function() end, SetShown = function(s, v) s._shown = v == true end,
            Show = function(s) s._shown = true end, Hide = function(s) s._shown = false end, IsShown = function(s) return s._shown end,
            SetNormalTexture = function() end, GetNormalTexture = function() return nil end,
            SetPushedTexture = function() end, GetPushedTexture = function() return nil end,
            SetDisabledTexture = function() end, GetDisabledTexture = function() return nil end,
            SetHighlightTexture = function() end, GetHighlightTexture = function() return nil end,
            SetFrameLevel = function() end, GetFrameLevel = function() return 5 end,
            CreateTexture = function()
                return {
                    SetPoint = function() end, ClearAllPoints = function() end, SetSize = function() end,
                    SetHeight = function() end, SetColorTexture = function() end, SetTexCoord = function() end,
                }
            end,
            CreateFontString = function()
                return {
                    _text = "", _shown = true, _points = {},
                    SetPoint = function(s, ...) s._points[#s._points + 1] = { ... } end, ClearAllPoints = function(s) s._points = {} end,
                    SetText = function(s, t) s._text = t or "" end, GetText = function(s) return s._text end,
                    SetJustifyH = function() end, SetWordWrap = function() end, SetTextColor = function() end,
                    Show = function(s) s._shown = true end, Hide = function(s) s._shown = false end,
                    GetStringHeight = function() return 14 end,
                }
            end,
        }
        return obj
    end
    td.frame = nil
    td.Relayout = function() end
    local fDock = td:EnsureFrame()
    assertTrue(fDock and fDock.returnBtn ~= nil, "TrackerDock must create returnBtn")
    assertEq(fDock.returnBtn:GetText(), "Auto", "returnBtn default label must be 'Auto'")
    assertTrue(fDock.returnBtn:GetWidth() <= 52, "returnBtn must use compact width <= 52 (got " .. tostring(fDock.returnBtn:GetWidth()) .. ")")

    CR.currentPlan = turninPlan
    CR.lastSnapshot = tanarisSnap
    CR.Config:Set("mode", "auto")
    CR.Config:Set("autoPreset", "turnins")
    td:Refresh(turninPlan, nil, 1)
    assertEq(fDock.returnBtn:GetText(), "Auto", "returnBtn label must also be 'Auto' in turnins preset")
    assertTrue(fDock.returnBtn:IsShown(), "returnBtn must be shown in turnins preset")

    CR.currentPlan = targetPlan
    CR.Config:Set("mode", "target")
    td:Refresh(targetPlan, nil, 1)
    assertEq(fDock.returnBtn:GetText(), "Auto", "returnBtn label must be 'Auto' in target mode")
    assertTrue(fDock.returnBtn:IsShown(), "returnBtn must be shown in target mode")

    _G.CreateFrame = savedCreateFrame
    _G.UIParent = savedUIParent
    td.frame = savedDockFrame
    td.Relayout = savedRelayout
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.Config:Set("mode", savedMode)
    CR.Config:Set("autoPreset", savedPreset)
    CR.Config:Set("targetSubMode", savedSub)
    CR.Config:ClearTargets()
    for _, tq in ipairs(savedTargets or {}) do
        CR.Config:AddTargetQuest(tq)
    end
end

print("[Test 51] Dungeon Separation, En-Route Dungeon Pickup Weaving, Prep Before Entry & Skippable Prep Steps")
do
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph must exist")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse must exist")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster must exist")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver must exist")
    local dp = assert(CR.Solver.DungeonPrep, "DungeonPrep must exist")
    local oracle = CR.Navigation.TravelOracle

    local savedMode = CR.Config:Get("mode")
    local savedPreset = CR.Config:Get("autoPreset")
    local savedSub = CR.Config:Get("targetSubMode")
    local savedDg = CR.Config:Get("selectedDungeonID")
    local savedTargets = CR.Config:GetTargetQuests()
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedMarkDirty = CR.EventBus.MarkDirty
    CR.EventBus.MarkDirty = function() end
    CR.Config:ClearSkippedSteps()
    CR.Config:ClearTargets()

    -- Build a focused graph in Swamp of Sorrows (1435) + Stormwind (1453) with Sunken Temple (1477) prep
    local g = qg:New()
    -- Outdoor leveling quest A (obj + turnin along road 30,50 -> 50,50 in Swamp of Sorrows 1435)
    g:AddQuestRecord({
        questID = 995101,
        name = "Swamp Beasts",
        minLevel = 52, questLevel = 54, zoneMapID = 1435,
        rewardXP = 5500,
        prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1435, instanceID = 0, x = 26.0, y = 50.0, npcID = 1101, coordSpace = "map" } },
        finishers = { { uiMapID = 1435, instanceID = 0, x = 52.0, y = 50.0, npcID = 1102, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "kill", locations = { { uiMapID = 1435, instanceID = 0, x = 40.0, y = 50.0, coordSpace = "map" } } },
        },
    })
    -- Active interior-finisher Sunken Temple quest 3447 (already accepted, complete flag true, no outdoor turnin)
    g:AddQuestRecord({
        questID = 3447,
        name = "Secret of the Circle",
        minLevel = 47, questLevel = 51, zoneMapID = 1435,
        isDungeon = true, dungeonID = 1477, dungeonName = "The Temple of Atal'Hakkar",
        dungeonMinLevel = 47, dungeonMaxLevel = 60,
        hasInteriorFinisher = true,
        rewardXP = 6800,
        prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1446, instanceID = 1, x = 52.7, y = 45.9, npcID = 7771, coordSpace = "map" } },
        finishers = { { uiMapID = 1435, instanceID = 0, x = 69.9, y = 53.5, coordSpace = "map", isDungeonEntrance = true, dungeonID = 1477, dungeonName = "The Temple of Atal'Hakkar" } },
        objectives = {},
    })
    -- Level-relevant Sunken Temple quest right on the leveling path (1435 at 41.0, 50.5)
    g:AddQuestRecord({
        questID = 995110,
        name = "Atal'Hakkar Relics",
        minLevel = 50, questLevel = 53, zoneMapID = 1435,
        isDungeon = true, dungeonID = 1477, dungeonName = "The Temple of Atal'Hakkar",
        dungeonMinLevel = 47, dungeonMaxLevel = 60,
        rewardXP = 7000,
        prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1435, instanceID = 0, x = 41.0, y = 50.5, npcID = 1110, coordSpace = "map" } },
        finishers = { { uiMapID = 1435, instanceID = 0, x = 41.0, y = 50.5, npcID = 1110, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "interact", locations = {} },
        },
    })
    -- Far-away Sunken Temple prep quest in Stormwind (1453) with an outside prerequisite 995120 -> 995121
    g:AddQuestRecord({
        questID = 995120,
        name = "Stormwind Decree",
        minLevel = 48, questLevel = 51, zoneMapID = 1453,
        isDungeon = false,
        rewardXP = 4200,
        prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1453, instanceID = 0, x = 62.0, y = 30.0, npcID = 1120, coordSpace = "map" } },
        finishers = { { uiMapID = 1453, instanceID = 0, x = 64.0, y = 32.0, npcID = 1121, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "kill", locations = { { uiMapID = 1453, instanceID = 0, x = 63.0, y = 31.0, coordSpace = "map" } } },
        },
    })
    g:AddQuestRecord({
        questID = 995121,
        name = "Into The Temple",
        minLevel = 48, questLevel = 52, zoneMapID = 1435,
        isDungeon = true, dungeonID = 1477, dungeonName = "The Temple of Atal'Hakkar",
        dungeonMinLevel = 47, dungeonMaxLevel = 60,
        rewardXP = 8000,
        prereqAll = { 995120 }, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1453, instanceID = 0, x = 64.0, y = 32.0, npcID = 1121, coordSpace = "map" } },
        finishers = { { uiMapID = 1453, instanceID = 0, x = 64.0, y = 32.0, npcID = 1121, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "kill", locations = {} },
        },
    })
    -- Completed outdoor-turnin dungeon quest for Target Mode comparison
    g:AddQuestRecord({
        questID = 995130,
        name = "Atal'ai Tablets",
        minLevel = 48, questLevel = 52, zoneMapID = 1435,
        isDungeon = true, dungeonID = 1477, dungeonName = "The Temple of Atal'Hakkar",
        dungeonMinLevel = 47, dungeonMaxLevel = 60,
        hasInteriorFinisher = false,
        rewardXP = 7500,
        prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1453, instanceID = 0, x = 50.0, y = 50.0, npcID = 1130, coordSpace = "map" } },
        finishers = { { uiMapID = 1453, instanceID = 0, x = 50.0, y = 50.0, npcID = 1130, coordSpace = "map" } },
        objectives = {
            { index = 1, kind = "interact", locations = {} },
        },
    })
    g:AnalyzeConnectivity()

    local snap = {
        flavor = "forever",
        level = 54,
        faction = "Alliance",
        position = { uiMapID = 1435, instanceID = 0, x = 35.0, y = 50.0, coordSpace = "map" },
        questLogCap = 40,
        questLogCount = 3,
        freeLogSlots = 37,
        completedQuests = {},
        activeQuests = {
            [995101] = { questID = 995101, title = "Swamp Beasts", level = 54, isComplete = false, isDungeon = false, objectives = { { finished = false } } },
            [3447]   = { questID = 3447,   title = "Secret of the Circle", level = 51, isComplete = true, isDungeon = true, objectives = {} },
            [995130] = { questID = 995130, title = "Atal'ai Tablets", level = 52, isComplete = true, isDungeon = true, objectives = { { finished = true } } },
        },
    }

    -- 1. Auto: Leveling weaves en-route dungeon pickup 995110 (right on path 40->52), excludes far-away 995121, never executes dungeon
    CR.Config:Set("mode", "auto")
    CR.Config:Set("autoPreset", "leveling")
    local colAuto = lc:Collapse(g, snap, {})
    local cluAuto = sc:Build(colAuto, false)
    local autoCfg = { mode = "auto", autoPreset = "leveling" }
    local autoPlan = rs:CreateSolveJob(colAuto, cluAuto, snap, autoCfg, oracle):RunToCompletion()
    assertContainsNode(autoPlan.orderedNodes, "pickup:995110", "Auto Leveling should naturally weave low-detour en-route dungeon pickup 995110")
    assertNotContainsNode(autoPlan.orderedNodes, "obj:995110:1", "Auto Leveling must NOT route into dungeon objectives")
    assertNotContainsNode(autoPlan.orderedNodes, "pickup:995121", "Auto Leveling must NOT pull far-away dungeon quest pickup 995121")
    assertNotContainsNode(autoPlan.orderedNodes, "turnin:3447", "Auto Leveling must NOT emit interior dungeon step turnin:3447")
    assertNotContainsNode(autoPlan.orderedNodes, "dungeon:1477", "Auto Leveling must NOT emit dungeon entrance")

    -- StabilizePlan must purge any stale dungeon/interior step carried over into Auto: Leveling
    local staleAuto = {
        mode = "auto", preset = "leveling",
        modeSignature = rs:ComputeModeSignature(autoCfg),
        originInstanceID = 0,
        orderedNodes = { g.nodes["turnin:3447"], g.nodes["obj:995101:1"], g.nodes["turnin:995101"] },
    }
    local cleanedAuto = rs:StabilizePlan(staleAuto, autoPlan, colAuto, snap, { modeSignature = staleAuto.modeSignature, oracle = oracle })
    assertNotContainsNode(cleanedAuto.orderedNodes, "turnin:3447", "StabilizePlan in Auto Leveling must purge stale turnin:3447")

    -- 2. Dungeon Prep (recommended & focused) prepares all missing quests + outside prereqs BEFORE Enter Dungeon, and never elevates active turnin:3447
    for _, sub in ipairs({ "recommended", "focused" }) do
        CR.Config:Set("mode", "dungeon_prep")
        CR.Config:Set("selectedDungeonID", 1477)
        CR.Config:Set("targetSubMode", sub)
        local prepCfg = { mode = "dungeon_prep", selectedDungeonID = 1477, targetSubMode = sub }
        local colPrep = lc:Collapse(g, snap, {})
        local cluPrep = sc:Build(colPrep, true)
        local prepPlan = rs:CreateSolveJob(colPrep, cluPrep, snap, prepCfg, oracle):RunToCompletion()
        assertNotContainsNode(prepPlan.orderedNodes, "turnin:3447", "Dungeon Prep (" .. sub .. ") must NOT jump to active turnin:3447 ahead of prep")
        assertContainsNode(prepPlan.orderedNodes, "pickup:995110", "Dungeon Prep (" .. sub .. ") must collect missing pickup:995110")
        assertContainsNode(prepPlan.orderedNodes, "pickup:995120", "Dungeon Prep (" .. sub .. ") must include outside prereq pickup:995120")
        assertContainsNode(prepPlan.orderedNodes, "pickup:995121", "Dungeon Prep (" .. sub .. ") must collect missing pickup:995121")
        assertContainsNode(prepPlan.orderedNodes, "dungeon:1477", "Dungeon Prep (" .. sub .. ") must end with Enter Dungeon node")
        assertEq(prepPlan.orderedNodes[#prepPlan.orderedNodes].id, "dungeon:1477",
            "Dungeon Prep (" .. sub .. ") must keep Enter Dungeon strictly last after all prep steps")
    end

    -- StabilizePlan must reject stale dungeon:1477 at head if unskipped prep quests remain
    local prepCfgFocus = { mode = "dungeon_prep", selectedDungeonID = 1477, targetSubMode = "focused" }
    local colPrepCheck = lc:Collapse(g, snap, {})
    local cluPrepCheck = sc:Build(colPrepCheck, true)
    local freshPrep = rs:CreateSolveJob(colPrepCheck, cluPrepCheck, snap, prepCfgFocus, oracle):RunToCompletion()
    local staleEntranceFirst = {
        mode = "dungeon_prep", dungeonID = 1477,
        modeSignature = rs:ComputeModeSignature(prepCfgFocus),
        originInstanceID = 0,
        orderedNodes = { freshPrep.orderedNodes[#freshPrep.orderedNodes] },
    }
    local repairedPrep = rs:StabilizePlan(staleEntranceFirst, freshPrep, colPrepCheck, snap, { modeSignature = staleEntranceFirst.modeSignature, oracle = oracle })
    assertTrue(repairedPrep.orderedNodes[1].id ~= "dungeon:1477", "StabilizePlan must never leave Enter Dungeon at Step 1 while prep quests remain")

    -- 3. Skipping any prep quest or outside prereq removes it + its dependents and unlocks Enter Dungeon cleanly
    -- Case A: Skip missing pickup 995110 AND skip outside prereq 995120 -> 995121 drops too, Enter Dungeon becomes ready!
    local skippedSnap = {
        flavor = "forever", level = 54, faction = "Alliance",
        position = snap.position, questLogCap = 40, questLogCount = 3, freeLogSlots = 37,
        completedQuests = {},
        activeQuests = {
            [3447] = snap.activeQuests[3447],
            [995130] = snap.activeQuests[995130],
        },
    }
    local colSkip = lc:Collapse(g, skippedSnap, {
        skippedQuests = { [995110] = true, [995120] = true },
        skippedNodes = { ["pickup:995110"] = true, ["pickup:995120"] = true },
    })
    local cluSkip = sc:Build(colSkip, true)
    local specSkip = dp:BuildPlanSpec(g, colSkip, 1477, skippedSnap)
    assertEq(#specSkip.missingDungeonQuests, 0, "Skipping 995110 and outside prereq 995120 must leave 0 required dungeon pickups")
    local planSkip = rs:CreateSolveJob(colSkip, cluSkip, skippedSnap, prepCfgFocus, oracle):RunToCompletion()
    assertNotContainsNode(planSkip.orderedNodes, "pickup:995110", "Skipped dungeon pickup 995110 must stay omitted")
    assertNotContainsNode(planSkip.orderedNodes, "pickup:995120", "Skipped prereq 995120 must stay omitted")
    assertNotContainsNode(planSkip.orderedNodes, "pickup:995121", "Dependent dungeon quest 995121 whose prereq was skipped must also omit")
    assertContainsNode(planSkip.orderedNodes, "dungeon:1477", "Once all unskipped prep steps are satisfied/skipped, Enter Dungeon must unlock cleanly")

    -- Case B: Real SkipCurrentStep flow on Dungeon Prep drops the skipped quest immediately and keeps working
    CR.Config:ClearSkippedSteps()
    CR.Config:Set("mode", "dungeon_prep")
    CR.Config:Set("selectedDungeonID", 1477)
    CR.Config:Set("targetSubMode", "focused")
    CR.lastSnapshot = snap
    local colLive = lc:Collapse(g, snap, {})
    local cluLive = sc:Build(colLive, true)
    local livePlan = rs:CreateSolveJob(colLive, cluLive, snap, prepCfgFocus, oracle):RunToCompletion()
    CR.currentPlan = livePlan
    local firstStepID = livePlan.orderedNodes[1].id
    assertTrue(CR:SkipCurrentStep() == true, "SkipCurrentStep must succeed in Dungeon Prep mode")
    local sqAfter, snAfter = CR.Config:GetSkippedLookup(snap.activeQuests)
    local colAfterSkip = lc:Collapse(g, snap, { skippedQuests = sqAfter, skippedNodes = snAfter })
    local cluAfterSkip = sc:Build(colAfterSkip, true)
    local planAfterSkip = rs:CreateSolveJob(colAfterSkip, cluAfterSkip, snap, prepCfgFocus, oracle):RunToCompletion()
    assertNotContainsNode(planAfterSkip.orderedNodes, firstStepID, "Skipped prep node must stay excluded after re-solve")
    assertContainsNode(planAfterSkip.orderedNodes, "dungeon:1477", "Enter Dungeon must remain valid after skipping a prep step")

    -- 4. Clicking an incomplete/interior dungeon quest redirects to Dungeon Prep; completed outdoor dungeon turn-in uses Target mode
    CR.Config:ClearSkippedSteps()
    CR.Config:ClearTargets()
    CR.currentPlan = { graph = g, orderedNodes = {} }
    CR.lastSnapshot = snap
    CR:SelectManualTargetQuest(3447)
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Clicking interior dungeon quest 3447 must switch to dungeon_prep")
    assertEq(CR.Config:Get("selectedDungeonID"), 1477, "Clicking 3447 must select Sunken Temple (1477)")

    CR:SelectManualTargetQuest(995130)
    assertEq(CR.Config:Get("mode"), "target", "Clicking already-completed outdoor dungeon turn-in 995130 must stay in target mode")
    assertEq(CR.Config:GetTargetQuests()[1], 995130, "Target quest must be 995130")

    CR.EventBus.MarkDirty = savedMarkDirty
    CR.Config:ClearSkippedSteps()
    CR.Config:Set("mode", savedMode)
    CR.Config:Set("autoPreset", savedPreset)
    CR.Config:Set("targetSubMode", savedSub)
    CR.Config:Set("selectedDungeonID", savedDg)
    CR.Config:ClearTargets()
    for _, tq in ipairs(savedTargets or {}) do
        CR.Config:AddTargetQuest(tq)
    end
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
end

print("[Test 52] Non-Repeatable Direct-Turnin Delivery Quests (The Super Egg-O-Matic 2741 & Field/Cloth Deliveries)")
do
    local ds = assert(CR.PrebuiltGraphs and CR.PrebuiltGraphs.forever, "Graph_Forever must be loaded")
    assertEq(ds.quests[2741] and ds.quests[2741].dt, true, "The Super Egg-O-Matic (2741) must be tagged dt=true")
    assertEq(ds.quests[4144] and ds.quests[4144].dt, true, "Bloodpetal Sprouts (4144) must be tagged dt=true")
    assertEq(ds.quests[5882] and ds.quests[5882].dt, true, "Salve via Hunting (5882) must be tagged dt=true")
    assertEq(ds.quests[7791] and ds.quests[7791].dt, true, "A Donation of Wool (7791) must be tagged dt=true")
    assertEq(ds.quests[4787] and ds.quests[4787].dt, nil, "Normal quest The Ancient Egg (4787) must NOT be dt=true")
    assertEq(ds.quests[815] and ds.quests[815].dt, nil, "Normal quest Break a Few Eggs (815) must NOT be dt=true")

    local function hasID(list, target)
        for _, id in ipairs(list or {}) do
            if id == target then return true end
        end
        return false
    end
    assertTrue(hasID(ds.byZone[1444], 2741), "Feralas (1444) byZone must index 2741 so collecting Hippogryph Egg is discoverable in Feralas")
    assertTrue(not hasID(ds.byZone[1413], 7791), "The Barrens (1413) must NOT index Stormwind bulk cloth donation 7791")

    local qg = assert(CR.Graph.QuestGraph, "QuestGraph must exist")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse must exist")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster must exist")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver must exist")
    local td = assert(CR.UI.TrackerDock, "TrackerDock must exist")
    local oracle = CR.Navigation.TravelOracle

    local savedMode = CR.Config:Get("mode")
    local savedPreset = CR.Config:Get("autoPreset")
    local savedSub = CR.Config:Get("targetSubMode")
    local savedTargets = CR.Config:GetTargetQuests()
    local savedSnap = CR.lastSnapshot

    local baseSnap = {
        flavor = "forever",
        level = 48,
        faction = "Alliance",
        raceFile = "NightElf",
        raceID = 4,
        classFile = "DRUID",
        classID = 11,
        position = { uiMapID = 1446, instanceID = 1, x = 52.4, y = 27.0, coordSpace = "map" },
        questLogCap = 40,
        questLogCount = 5,
        freeLogSlots = 35,
        activeQuests = {},
        completedQuests = {},
        reputations = {},
        bagItems = {},
        knownFlightNodes = { [39] = true },
    }

    local records = CR.Providers.Registry:CollectQuests(baseSnap, { fullGraph = false, zones = { 1446, 1444 }, questIDs = { 2741 } })
    assertEq(records[2741] and records[2741].isDirectTurnin, true, "PrebuiltGraph must mark 2741 isDirectTurnin=true")
    local graph = qg:New():BuildFromRecords(records)

    -- Case A: 0 Hippogryph Eggs in bags -> pickup skipped, Collect (0/1) ready, Deliver pending!
    CR.lastSnapshot = baseSnap
    local colEmpty = lc:Collapse(graph, baseSnap, { targetSet = { [2741] = true } })
    assertEq(colEmpty.nodeStates["pickup:2741"].status, "done", "Direct-turnin 2741 must skip pickup:2741")
    assertEq(colEmpty.nodeStates["obj:2741:1"].status, "ready", "With 0 eggs, obj:2741:1 must be ready")
    assertEq(colEmpty.nodeStates["turnin:2741"].status, "pending", "With 0 eggs, turnin:2741 must wait until egg is collected")
    assertEq(lc:GetRequiredItemCount(graph.nodes["obj:2741:1"], records[2741]), 1, "Super Egg-O-Matic must require 1 egg (not 5)")

    local colEmptyPlan = rs:CreateSolveJob(colEmpty, sc:Build(colEmpty, true), baseSnap, {
        mode = "target", targetSubMode = "focused", targetQuests = { 2741 },
    }, oracle):RunToCompletion()
    assertNotContainsNode(colEmptyPlan.orderedNodes, "pickup:2741", "Must never instruct Pick up: The Super Egg-O-Matic")
    assertEq(colEmptyPlan.orderedNodes[1].id, "obj:2741:1", "Step 1 with 0 eggs must collect Hippogryph Egg in Feralas")
    local collectLine = td:FormatNodeLine(colEmptyPlan.orderedNodes[1], graph, baseSnap)
    assertTrue(collectLine:find("Collect", 1, true) ~= nil and collectLine:find("(0/1)", 1, true) ~= nil,
        "Objective step must display Collect ... (0/1), got: " .. tostring(collectLine))

    -- Case B: 1 Hippogryph Egg in bags -> Collect done, Deliver ready at Gadgetzan!
    local fullSnap = {
        flavor = baseSnap.flavor, level = baseSnap.level, faction = baseSnap.faction,
        raceFile = baseSnap.raceFile, raceID = baseSnap.raceID, classFile = baseSnap.classFile, classID = baseSnap.classID,
        position = baseSnap.position, questLogCap = 40, questLogCount = 5, freeLogSlots = 35,
        activeQuests = {}, completedQuests = {}, reputations = {},
        bagItems = { [8564] = 1 },
        knownFlightNodes = { [39] = true },
    }
    CR.lastSnapshot = fullSnap
    local colFull = lc:Collapse(graph, fullSnap, { targetSet = { [2741] = true } })
    assertEq(colFull.nodeStates["obj:2741:1"].status, "done", "With 1 Hippogryph Egg, obj:2741:1 must be done")
    assertEq(colFull.nodeStates["turnin:2741"].status, "ready", "With 1 Hippogryph Egg, turnin:2741 must be ready")

    local colFullPlan = rs:CreateSolveJob(colFull, sc:Build(colFull, true), fullSnap, {
        mode = "target", targetSubMode = "focused", targetQuests = { 2741 },
    }, oracle):RunToCompletion()
    assertEq(colFullPlan.orderedNodes[1].id, "turnin:2741", "With egg in bags, Gadgetzan Egg-O-Matic step must be Step 1")
    local deliverLine = td:FormatNodeLine(colFullPlan.orderedNodes[1], graph, fullSnap)
    assertTrue(deliverLine:find("Deliver:", 1, true) ~= nil and deliverLine:find("Pick up:", 1, true) == nil,
        "Delivery step must display 'Deliver: The Super Egg-O-Matic', not 'Pick up:' (got: " .. tostring(deliverLine) .. ")")

    CR.Config:Set("mode", savedMode)
    CR.Config:Set("autoPreset", savedPreset)
    CR.Config:Set("targetSubMode", savedSub)
    CR.Config:ClearTargets()
    for _, tq in ipairs(savedTargets or {}) do
        CR.Config:AddTargetQuest(tq)
    end
    CR.lastSnapshot = savedSnap
end

print("[Test 53] Accurate Corpse Reachability (Standing on Corpse / Fallback) & Ghost-Required Quests (Meet at the Grave 3912)")
do
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local dr = assert(CR.Automation.DeathRouting, "DeathRouting required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local oracle = CR.Navigation.TravelOracle

    local savedDI = _G.C_DeathInfo
    local savedMap = _G.C_Map
    local savedPopup = _G.StaticPopup_Visible
    local savedLastDeath = cap._lastDeathPos
    local savedInRange = cap._corpseInRange
    local savedAliveMap = cap._lastAliveMapID
    local savedGYPos = cap._lastGraveyardPos

    -- 1. Standing on corpse with corpseInRange=true even when corpsePos is nil -> NOT corpse_unreachable!
    local tanarisPos = { uiMapID = 1446, instanceID = 1, x = 53.9, y = 29.0, mapX = 53.9, mapY = 29.0, coordSpace = "map" }
    local onCorpseNoPosSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = tanarisPos, corpsePos = nil, corpseInRange = true,
    }
    local dStanding = dr:EvaluateDeath(onCorpseNoPosSnap, { orderedNodes = {} }, oracle)
    assertTrue(dStanding ~= nil and dStanding.kind == "corpse_run" and dStanding.reason == "at_corpse",
        "Standing on corpse with corpseInRange=true must return corpse_run reason=at_corpse (never corpse_unreachable)")
    assertTrue(td:FormatNodeLine(dStanding):find("Click Accept at Corpse", 1, true) ~= nil,
        "TrackerDock must show Click Accept at Corpse when at corpse")

    -- Mismatched instanceID on same uiMapID + distance <= 40y must still evaluate as at_corpse
    local sameMapDiffInstSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = { uiMapID = 1428, instanceID = 0, x = -7100, y = -900, mapX = 45.0, mapY = 50.0 },
        corpsePos = { uiMapID = 1428, instanceID = 1, x = 45.2, y = 50.1, mapX = 45.2, mapY = 50.1, coordSpace = "map" },
    }
    local dDiffInst = dr:EvaluateDeath(sameMapDiffInstSnap, { orderedNodes = {} }, oracle)
    assertTrue(dDiffInst ~= nil and dDiffInst.kind == "corpse_run" and dDiffInst.reason == "at_corpse",
        "Mismatched instanceID on same uiMapID within 40y must NOT trigger false corpse_unreachable")

    -- Mixed world coords (pos without mapX/coordSpace) vs map corpse coords must not explode PlanarDistYards
    local dMixed = dr:EvaluateDeath({
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = { uiMapID = 1428, instanceID = 0, x = -7100, y = -900, mapX = 45.1, mapY = 50.0 },
        corpsePos = { uiMapID = 1428, instanceID = 0, x = 45.3, y = 50.0, coordSpace = "map" },
    }, { orderedNodes = {} }, oracle)
    assertTrue(dMixed ~= nil and dMixed.kind == "corpse_run" and dMixed.reason == "at_corpse",
        "Mixed world-coord position + map-coord corpsePos at ~8y must detect at_corpse instead of giant world distance")

    -- 2. CharacterAPI:GetCorpsePosition fallback to _lastDeathPos and instanceID inheritance on same uiMapID
    cap._lastAliveMapID = 1428
    cap._lastDeathPos = { uiMapID = 1428, instanceID = 0, x = -7100, y = -900, mapX = 45.0, mapY = 50.0 }
    cap._corpseInRange = false
    _G.C_DeathInfo = { GetCorpseMapPosition = function() return nil end }
    local playerEKPos = { uiMapID = 1428, instanceID = 0, x = -7080, y = -890, mapX = 45.5, mapY = 50.2 }
    local fbCorpse = cap:GetCorpsePosition(1428, playerEKPos)
    assertTrue(fbCorpse ~= nil and fbCorpse.uiMapID == 1428 and fbCorpse.instanceID == 0,
        "GetCorpsePosition must fall back to _lastDeathPos when GetCorpseMapPosition returns nil")

    _G.C_DeathInfo = {
        GetCorpseMapPosition = function(m)
            if m == 1428 then
                return { GetXY = function() return 0.45, 0.50 end }
            end
        end,
    }
    local ekCorpse = cap:GetCorpsePosition(1428, playerEKPos)
    assertTrue(ekCorpse ~= nil and ekCorpse.instanceID == 0 and ekCorpse.coordSpace == "map",
        "GetCorpsePosition on Eastern Kingdoms (inst=0) must inherit playerPos.instanceID=0 instead of hardcoded 1")

    -- 3. Ghost-required quest [3912] Meet at the Grave in Tanaris -> stay ghost, turnin:3912 Step 1, strip vendor/bind
    local recs = CR.Providers.PrebuiltGraph:CollectQuests({ flavor = "forever", position = tanarisPos }, { questIDs = { 3912, 3913 } })
    local qg = CR.Graph.QuestGraph:New():BuildFromRecords(recs)
    local turnin3912 = assert(qg.nodes["turnin:3912"], "Graph must include turnin:3912")
    local pickup3913 = assert(qg.nodes["pickup:3913"], "Graph must include pickup:3913")
    local turnin3913 = assert(qg.nodes["turnin:3913"], "Graph must include turnin:3913")

    local farCorpseTanaris = { uiMapID = 1446, instanceID = 1, x = 80.0, y = 20.0, mapX = 80.0, mapY = 20.0, coordSpace = "map" }
    local ghost3912Snap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = tanarisPos, corpsePos = farCorpseTanaris, graveyardPos = tanarisPos,
        completedQuests = {},
        activeQuests = { [3912] = { questID = 3912, title = "Meet at the Grave", isComplete = true, objectives = {} } },
    }
    local vendorStep = { id = "vendor:1", kind = "vendor", vendorName = "Vendor" }
    local regularStep = { id = "obj:100:1", kind = "objective", questID = 100, locations = { tanarisPos } }
    local plan3912 = dr:InjectDeathStep({ graph = qg, orderedNodes = { vendorStep, regularStep, turnin3912 } }, ghost3912Snap, oracle)
    assertEq(plan3912.ghostQuestActive, true, "Ghost player with Meet at the Grave in Tanaris must keep ghost form")
    assertEq(plan3912.deathStepActive, nil, "Must NOT inject corpse_run or spirit_healer while Meet at the Grave is pending")
    assertEq(plan3912.orderedNodes[1].id, "turnin:3912", "turnin:3912 (Gaeriyan) must be Step 1")
    assertNotContainsNode(plan3912.orderedNodes, "vendor:1", "Vendor step must still stay stripped while ghost")
    assertNotContainsNode(plan3912.orderedNodes, "death:corpse_run", "corpse_run must not appear during ghost quest")
    assertNotContainsNode(plan3912.orderedNodes, "death:spirit_healer", "spirit_healer must not appear during ghost quest")

    -- 4. Immediately after turning in 3912 -> pickup:3913 (from ghost NPC Gaeriyan 9299) keeps player in ghost form even before next solve
    local ghost3913PickupSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = tanarisPos, corpsePos = farCorpseTanaris, graveyardPos = tanarisPos,
        completedQuests = { [3912] = true },
        activeQuests = {},
    }
    local plan3913Pickup = dr:InjectDeathStep({ graph = qg, orderedNodes = { regularStep } }, ghost3913PickupSnap, oracle)
    assertEq(plan3913Pickup.ghostQuestActive, true, "Ghost player with completed 3912 must stay ghost to accept 3913 A Grave Situation")
    assertEq(plan3913Pickup.orderedNodes[1].id, "pickup:3913", "pickup:3913 from Gaeriyan must be promoted to Step 1")

    -- 5. Once 3913 is accepted, player needs to resurrect to examine gravestone (turnin:3913 is NOT ghost-required) -> resumes corpse_run
    local ghostAfterAcceptSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = tanarisPos, corpsePos = { uiMapID = 1446, instanceID = 1, x = 58.0, y = 29.0, mapX = 58.0, mapY = 29.0, coordSpace = "map" },
        graveyardPos = tanarisPos,
        completedQuests = { [3912] = true },
        activeQuests = { [3913] = { questID = 3913, title = "A Grave Situation", isComplete = true, objectives = {} } },
    }
    local planAfterAccept = dr:InjectDeathStep({ graph = qg, orderedNodes = { turnin3913 } }, ghostAfterAcceptSnap, oracle)
    assertEq(planAfterAccept.ghostQuestActive, nil, "Once 3913 is picked up, ghostQuestActive clears so player resurrects for gravestone turn-in")
    assertEq(planAfterAccept.deathStepActive, true, "Corpse run must resume after accepting 3913")
    assertEq(planAfterAccept.orderedNodes[1].kind, "corpse_run", "Step 1 resumes corpse_run to resurrect")

    -- 6. Dying in a distant zone (Winterspring 1452) while 3912 sits in log does NOT force a cross-continent ghost walk
    local wsPos = { uiMapID = 1452, instanceID = 1, x = 60.0, y = 50.0, mapX = 60.0, mapY = 50.0, coordSpace = "map" }
    local wsSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        isDead = false, isGhost = true, isDeadOrGhost = true,
        position = wsPos,
        corpsePos = { uiMapID = 1452, instanceID = 1, x = 62.0, y = 50.0, mapX = 62.0, mapY = 50.0, coordSpace = "map" },
        graveyardPos = wsPos,
        completedQuests = {},
        activeQuests = { [3912] = { questID = 3912, title = "Meet at the Grave", isComplete = true, objectives = {} } },
    }
    local planFarWS = dr:InjectDeathStep({ graph = qg, orderedNodes = { turnin3912 } }, wsSnap, oracle)
    assertEq(planFarWS.ghostQuestActive, nil, "Dying in distant Winterspring must NOT suppress local corpse_run for Tanaris 3912")
    assertEq(planFarWS.orderedNodes[1].kind, "corpse_run", "Distant Winterspring death resumes normal corpse_run")

    _G.C_DeathInfo = savedDI
    _G.C_Map = savedMap
    _G.StaticPopup_Visible = savedPopup
    cap._lastDeathPos = savedLastDeath
    cap._corpseInRange = savedInRange
    cap._lastAliveMapID = savedAliveMap
    cap._lastGraveyardPos = savedGYPos
end

print("[Test 54] Golden Minimap Edge Chevron & Smooth Speed/Angle-Aware Crazy Arrow Steering")
do
    local ml = assert(CR.Navigation.MapLines, "MapLines must exist")
    local arr = assert(CR.Navigation.Arrow, "Arrow must exist")

    -- 1. MinimapChevron.tga exists & valid 64x64 32-bit TGA header
    local f = assert(io.open("Assets/MinimapChevron.tga", "rb"), "Assets/MinimapChevron.tga must exist")
    local bytes = f:read(18)
    f:close()
    assertTrue(bytes and #bytes == 18 and bytes:byte(3) == 2 and bytes:byte(17) == 32,
        "MinimapChevron.tga must be 32-bit uncompressed TGA")
    assertEq(bytes:byte(13) + bytes:byte(14) * 256, 64, "MinimapChevron width must be 64")
    assertEq(bytes:byte(15) + bytes:byte(16) * 256, 64, "MinimapChevron height must be 64")

    -- 2. Edge chevron rotation angles (North=0, West=+pi/2, South=+-pi, East=-pi/2)
    assertTrue(math.abs(ml:ComputeEdgeChevronRotation(0, 1) - 0) < 1e-6, "North chevron rotation must be 0")
    assertTrue(math.abs(ml:ComputeEdgeChevronRotation(-1, 0) - (math.pi * 0.5)) < 1e-6, "West chevron rotation must be +pi/2")
    assertTrue(math.abs(ml:ComputeEdgeChevronRotation(1, 0) + (math.pi * 0.5)) < 1e-6, "East chevron rotation must be -pi/2")
    local sRot = ml:ComputeEdgeChevronRotation(0, -1)
    assertTrue(math.abs(math.abs(sRot) - math.pi) < 1e-6, "South chevron rotation magnitude must be pi")

    -- 3. UpdateMinimap switches to MinimapChevron.tga outside minimap & reverts to Icon.tga inside minimap
    local savedMM = _G.Minimap
    local savedCF = _G.CreateFrame
    local savedMMLineFrame = ml.minimapLineFrame
    local savedMMPool = ml.minimapPool
    local savedMMAreaPool = ml.minimapAreaPool
    local savedMMFillPool = ml.minimapFillPool
    local savedMMBranchPool = ml.minimapBranchPool
    local savedMMMarker = ml.minimapMarker
    local savedTargetMarker = ml.targetMarker
    local savedAreas = ml.objectiveAreas
    local savedKind = ml.routeKind
    local savedTravelPhase = ml.isTravelPhase
    local savedViewRadius = _G.C_Minimap and _G.C_Minimap.GetViewRadius

    local function MakeMockDrawObj()
        local obj = { _shown = false, _w = 14, _h = 14, _rot = 0 }
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetColorTexture() end
        function obj:SetVertexColor(r, g, b, a) self._color = { r, g, b, a } end
        function obj:SetTexture(p) self._tex = p end
        function obj:SetRotation(a) self._rot = a end
        function obj:SetSnapToPixelGrid() end
        function obj:SetTexelSnappingBias() end
        function obj:SetThickness() end
        function obj:SetSize(w, h) self._w = w; self._h = h end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetPoint() end
        function obj:SetStartPoint() end
        function obj:SetEndPoint() end
        function obj:SetFrameLevel() end
        function obj:GetFrameLevel() return 10 end
        function obj:SetParent() end
        function obj:EnableMouse() end
        function obj:SetScript() end
        function obj:SetText() end
        function obj:SetTextColor() end
        function obj:CreateFontString() return MakeMockDrawObj() end
        function obj:CreateLine() return MakeMockDrawObj() end
        function obj:CreateTexture() return MakeMockDrawObj() end
        return obj
    end

    local mockMM = MakeMockDrawObj()
    mockMM:Show()
    mockMM.GetWidth = function() return 140 end
    mockMM.GetHeight = function() return 140 end
    mockMM.GetZoom = function() return 2 end
    _G.Minimap = mockMM
    _G.CreateFrame = function() return MakeMockDrawObj() end
    _G.C_Minimap = _G.C_Minimap or {}
    _G.C_Minimap.GetViewRadius = function() return 100 end

    ml.minimapLineFrame = nil
    ml.minimapPool = {}
    ml.minimapAreaPool = {}
    ml.minimapFillPool = {}
    ml.minimapBranchPool = {}
    ml.minimapMarker = nil
    ml.objectiveAreas = nil
    ml.routeKind = "walk"
    ml.isTravelPhase = false

    local playerWorld = { instanceID = 1, x = 0, y = 0 }
    ml.targetMarker = { pos = { instanceID = 1, x = 400, y = 0 }, title = "Far North Objective" }
    ml:UpdateMinimap({ playerWorld, ml.targetMarker.pos }, playerWorld, false)
    assertTrue(ml.minimapMarker ~= nil and ml.minimapMarker._isEdgeChevron == true,
        "Objective outside minimap edge must switch marker to edge chevron")
    assertEq(ml.minimapMarker.icon._tex, ml.MINIMAP_CHEVRON_TEXTURE,
        "Edge marker must use MinimapChevron.tga")
    assertTrue(math.abs(ml.minimapMarker.icon._rot - 0) < 1e-5,
        "North edge chevron must point straight up (rot=0)")
    assertEq(ml.minimapMarker._w, 16, "Edge chevron marker size must be 16")

    -- Move objective inside minimap radius (30y east) -> reverts to circle marker with rotation 0
    ml.targetMarker = { pos = { instanceID = 1, x = 0, y = -30 }, title = "Nearby Objective" }
    ml:UpdateMinimap({ playerWorld, ml.targetMarker.pos }, playerWorld, false)
    assertEq(ml.minimapMarker._isEdgeChevron, false, "Inside-minimap objective must clear _isEdgeChevron")
    assertEq(ml.minimapMarker.icon._tex, ml.MARKER_TEXTURE, "Inside-minimap objective must revert to Icon.tga")
    assertEq(ml.minimapMarker.icon._rot, 0, "Inside-minimap marker rotation must reset to 0")
    assertEq(ml.minimapMarker._w, 14, "Inside-minimap marker size must revert to 14")

    _G.Minimap = savedMM
    _G.CreateFrame = savedCF
    if _G.C_Minimap then _G.C_Minimap.GetViewRadius = savedViewRadius end
    ml.minimapLineFrame = savedMMLineFrame
    ml.minimapPool = savedMMPool
    ml.minimapAreaPool = savedMMAreaPool
    ml.minimapFillPool = savedMMFillPool
    ml.minimapBranchPool = savedMMBranchPool
    ml.minimapMarker = savedMMMarker
    ml.targetMarker = savedTargetMarker
    ml.objectiveAreas = savedAreas
    ml.routeKind = savedKind
    ml.isTravelPhase = savedTravelPhase

    -- 4. ComputeSteeringTarget: speed-adaptive lookahead & gentle merge course when off-path
    local route = {
        { instanceID = 1, x = 0, y = 0, _isWorld = true },
        { instanceID = 1, x = 500, y = 0, _isWorld = true },
    }
    local offPathPlayer = { instanceID = 1, x = 50, y = 50 } -- 50y West of Northbound route

    local aimWalk = arr:ComputeSteeringTarget(route, offPathPlayer, 7, 0, "walk")
    local aimMount = arr:ComputeSteeringTarget(route, offPathPlayer, 14, 0, "walk")
    local aimFly = arr:ComputeSteeringTarget(route, offPathPlayer, 28, 0, "taxi")
    assertTrue(aimFly.lookAhead > aimMount.lookAhead and aimMount.lookAhead > aimWalk.lookAhead,
        "Steering lookahead must scale strictly with movement speed")

    -- Moving parallel to route (facing North = 0) 50y off-path should suggest a gentle merge (<35 deg off North, NOT 90 deg!)
    local interceptAngleDeg = math.deg(math.atan2(aimMount.y - offPathPlayer.y, aimMount.x - offPathPlayer.x))
    assertTrue(math.abs(interceptAngleDeg) < 35,
        string.format("Parallel off-path merge must gently angle toward route (<35 deg), got %.1f deg", interceptAngleDeg))

    -- Facing opposite to route (South = pi) should shrink lookAhead relative to moving along route (North = 0)
    local aimOpposite = arr:ComputeSteeringTarget(route, offPathPlayer, 14, math.pi, "walk")
    assertTrue(aimOpposite.lookAhead < aimMount.lookAhead,
        "Facing opposite to route must reduce lookAhead so player turns back smoothly")

    -- 5. SmoothRelativeAngle: gently damps small jitter while converging quickly on large turns
    arr._smoothedRelAngle = nil
    arr._lastCell = nil
    local initAngle = arr:SmoothRelativeAngle(0, 0.033)
    assertEq(initAngle, 0, "Initial SmoothRelativeAngle must snap cleanly to initial angle")
    local jitterStep = arr:SmoothRelativeAngle(math.rad(10), 0.033)
    assertTrue(jitterStep > 0 and jitterStep < math.rad(2.5),
        "Single 33ms tick for 10 deg perturbation must move <25% (got " .. tostring(math.deg(jitterStep)) .. " deg)")

    arr._smoothedRelAngle = 0
    local largeStep = arr:SmoothRelativeAngle(math.rad(150), 0.033)
    local fracSmall = jitterStep / math.rad(10)
    local fracLarge = largeStep / math.rad(150)
    assertTrue(fracLarge > fracSmall * 2,
        string.format("Large turn fraction (%.3f) must converge >2x faster than small jitter fraction (%.3f)", fracLarge, fracSmall))

    -- Hysteresis prevents sprite cell flicker across half-cell edge jitter
    arr._lastCell = 0
    local halfCell = (2 * math.pi / (arr.TEXTURE_COLUMNS * arr.TEXTURE_ROWS)) * 0.55
    assertEq(arr:SelectSpriteCell(halfCell), 0, "Small crossing just past 0.50 cell edge must hold cell 0 via hysteresis")
    assertTrue(arr:SelectSpriteCell(halfCell * 3) ~= 0, "Clear movement beyond hysteresis band must advance cell")

    arr:Clear()
    assertEq(arr._smoothedRelAngle, nil, "Arrow:Clear must reset _smoothedRelAngle")
end

print("[Test 55] XPBuffBar 5-Minute Pre-Expiration Refresh Reminder & Wakeup Scheduling")
do
    local xp = assert(CR.UI.XPBuffBar, "XPBuffBar must exist")
    assertEq(CR.Config:Get("xpBuffRefreshLeadSeconds"), 300, "Default xpBuffRefreshLeadSeconds must be 300 (5m)")

    local savedUL = _G.UnitLevel
    local savedMax = _G.GetMaxPlayerLevel
    local savedGT = _G.GetTime
    local savedItem = _G.C_Item
    local savedCont = _G.C_Container
    local savedAuras = _G.C_UnitAuras
    local savedTimer = _G.C_Timer
    local savedFrame = xp.frame
    local savedSig = xp._lastSignature
    local savedWakeAt = xp._nextWakeAt
    local savedWakeTok = xp._wakeToken
    local savedLead = CR.Config:Get("xpBuffRefreshLeadSeconds")

    local now = 1000
    local auraExp = 2200 -- 20 min left
    local cdStart, cdDur = 0, 0
    local timerDelays = {}

    _G.UnitLevel = function() return 45 end
    _G.GetMaxPlayerLevel = function() return 60 end
    _G.GetTime = function() return now end
    _G.C_Item = {
        GetItemCount = function(id) return (id == 211527) and 1 or 0 end,
        GetItemIconByID = function() return 134400 end,
    }
    _G.C_Container = {
        GetItemCooldown = function(id)
            if id == 211527 then return cdStart, cdDur end
            return 0, 0
        end,
    }
    _G.C_UnitAuras = {
        GetPlayerAuraBySpellID = function(spellID)
            if spellID == 429959 and auraExp ~= nil then
                return { spellId = 429959, expirationTime = auraExp }
            end
            return nil
        end,
    }
    _G.C_Timer = {
        After = function(delay, cb)
            timerDelays[#timerDelays + 1] = { delay = delay, cb = cb }
        end,
    }

    -- 1. Buff has 20 minutes (1200s) left -> hidden for now, wakeSec = 900s (15m until 5m threshold)
    xp._lastSignature = nil
    xp._nextWakeAt = nil
    local b20m, w20m = xp:GetActionableBonuses()
    assertEq(#b20m, 0, "With 20m remaining on XP buff, no immediate reminder should appear")
    assertEq(w20m, 900, "With 20m remaining and 300s lead, wakeup must schedule for 900s")

    -- Verify RefreshIfChanged arms C_Timer.After even when #bonuses == 0
    local mockFrame = {
        _shown = false, _h = 30, rows = {},
        Show = function(s) s._shown = true end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        SetHeight = function(s, h) s._h = h end,
        GetHeight = function(s) return s._h end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        SetWidth = function() end,
    }
    xp.frame = mockFrame
    xp._lastSignature = ""
    mockFrame._shown = false
    xp:RefreshIfChanged(nil)
    assertEq(#timerDelays, 1, "RefreshIfChanged must schedule 5-minute threshold wakeup even when buff is healthy")
    assertEq(timerDelays[1].delay, 900.5, "Scheduled wakeup delay must target the 5m pre-expiry mark (900 + 0.5s)")

    -- 2. Buff drops to 4 minutes (240s <= 300s) remaining, item off cooldown -> Refresh reminder appears!
    auraExp = now + 240
    cdStart, cdDur = 0, 0
    local b4m, w4m = xp:GetActionableBonuses()
    assertEq(#b4m, 1, "With 4m left (<= 5m threshold) and off cooldown, XPBuffBar must remind to refresh")
    assertEq(b4m[1].itemID, 211527, "Reminder must reference Cozy Sleeping Bag (211527)")
    assertEq(b4m[1].isExpiring, true, "Pre-expiry reminder must flag isExpiring=true")
    assertEq(b4m[1].label, "Refresh Cozy Sleeping Bag (4m left)", "Label must clearly show 'Refresh ... (4m left)'")
    assertEq(w4m, 60, "Minute tick wakeup should fire at next minute boundary")

    -- 3. Buff drops to 45 seconds remaining -> '<1m left' label
    auraExp = now + 45
    local b45s = xp:GetActionableBonuses()
    assertEq(#b45s, 1, "With 45s left, reminder must remain active")
    assertEq(b45s[1].label, "Refresh Cozy Sleeping Bag (<1m left)", "Under 1m remaining must show '<1m left'")

    -- 4. Buff has 4 minutes left BUT item itself still has 120s cooldown -> hold until CD ready
    auraExp = now + 240
    cdStart, cdDur = now, 120
    local bCD, wCD = xp:GetActionableBonuses()
    assertEq(#bCD, 0, "Expiring XP buff cannot be refreshed while item is on cooldown")
    assertEq(wCD, 120, "When item is on cooldown, wakeup delay must wait for item cooldown (120s)")

    -- 5. Buff expired completely (nil) and off cooldown -> standard 'Use Cozy Sleeping Bag'
    auraExp = nil
    cdStart, cdDur = 0, 0
    local bExpired = xp:GetActionableBonuses()
    assertEq(#bExpired, 1, "Expired XP buff off cooldown must appear")
    assertEq(bExpired[1].isExpiring, false, "Expired buff isExpiring must be false")
    assertEq(bExpired[1].label, "Use Cozy Sleeping Bag", "Expired buff label must say 'Use Cozy Sleeping Bag'")

    _G.UnitLevel = savedUL
    _G.GetMaxPlayerLevel = savedMax
    _G.GetTime = savedGT
    _G.C_Item = savedItem
    _G.C_Container = savedCont
    _G.C_UnitAuras = savedAuras
    _G.C_Timer = savedTimer
    xp.frame = savedFrame
    xp._lastSignature = savedSig
    xp._nextWakeAt = savedWakeAt
    xp._wakeToken = savedWakeTok
    CR.Config:Set("xpBuffRefreshLeadSeconds", savedLead)
end

print("[Test 56] Grey quests vs fast grey-prereq bridges and visible golden interior fill")
do
    local cm = assert(CR.Solver.CostModel, "CostModel must be loaded")
    local scoring = assert(CR.Solver.Scoring, "Scoring must be loaded")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver must be loaded")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph must be loaded")
    local pre = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph provider must be loaded")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle must be loaded")
    local ml = assert(CR.Navigation.MapLines, "MapLines must be loaded")
    local savedForever = CR.PrebuiltGraphs and CR.PrebuiltGraphs.forever
    CR.PrebuiltGraphs = CR.PrebuiltGraphs or {}
    if not CR.PrebuiltGraphs.forever then
        CR.PrebuiltGraphs.forever = CR._savedForeverPrebuilt
    end

    -- 1. Real Graph_Forever Shimmering Flats level 30 quests at playerLevel 55
    local snap55 = {
        flavor = "forever",
        level = 55,
        xpPct = 0.35,
        inGroup = false,
        faction = "Alliance",
        questLogCount = 24,
        questLogCap = 40,
        freeLogSlots = 16,
        position = { uiMapID = 1441, instanceID = 1, x = 78.0, y = 75.0, coordSpace = "map" },
        completedQuests = {},
        activeQuests = { [1104] = true, [1105] = true, [1110] = true, [1175] = true, [1176] = true, [3914] = true },
    }
    local prof = cm:GetProfile("leveling")
    for _, qID in ipairs({ 1104, 1105, 1110, 1175, 1176 }) do
        local rec = pre:GetQuestRecord(qID, "forever")
        assertTrue(rec ~= nil, "Must expand forever quest " .. tostring(qID))
        local effXP, meta = cm:ComputeEffectiveQuestXP(rec, 55, snap55, prof, true)
        assertEq(meta.isGrey, true, "Quest " .. tostring(qID) .. " must be grey at level 55")
        assertEq(meta.decayFactor, 0.10, "Quest " .. tostring(qID) .. " must decay to 10% floor at level 55")
        assertTrue(effXP < (rec.rewardXP or 2000) * 0.05, "Grey quest effective XP must reflect 10% * 0.25 bell")
        local _, ngDown = cm:ComputeEffectiveDownstreamXP(rec, 55, snap55, prof, nil)
        assertEq(ngDown, 0, "Quest " .. tostring(qID) .. " nonGreyDownstreamXP must be 0 at level 55")
    end

    -- Cluster of active Shimmering Flats grey quests at 0 travel must be rejected (-1) in Auto: Leveling
    local q1104 = pre:GetQuestRecord(1104, "forever")
    local q1105 = pre:GetQuestRecord(1105, "forever")
    local q3914 = pre:GetQuestRecord(3914, "forever")
    local greyCluster = {
        id = "c_shimmer_grey",
        kind = "area",
        estimatedWorkSeconds = 40,
        quests = { [1104] = q1104, [1105] = q1105 },
        nodes = {
            { id = "obj:1104:1", kind = "objective", questID = 1104, locations = { snap55.position } },
            { id = "obj:1105:1", kind = "objective", questID = 1105, locations = { snap55.position } },
        },
        uiMapID = snap55.position.uiMapID,
        instanceID = snap55.position.instanceID,
        x = snap55.position.x,
        y = snap55.position.y,
        coordSpace = snap55.position.coordSpace,
    }
    local greyScore = scoring:ScoreCluster(greyCluster, snap55.position, snap55, { mode = "auto", preset = "leveling" }, oracle, nil)
    assertEq(greyScore, -1, "Active Shimmering Flats grey quest cluster must score -1 at level 55")

    local linkensCluster = {
        id = "c_linken_52",
        kind = "point",
        estimatedWorkSeconds = 30,
        quests = { [3914] = q3914 },
        nodes = { { id = "turnin:3914", kind = "turnin", questID = 3914, locations = { { uiMapID = 1449, instanceID = 1, x = 44.0, y = 10.0, coordSpace = "map" } } } },
        uiMapID = 1449,
        instanceID = 1,
        x = 44.0,
        y = 10.0,
        coordSpace = "map",
    }
    local linkenScore = scoring:ScoreCluster(linkensCluster, snap55.position, snap55, { mode = "auto", preset = "leveling" }, oracle, nil)
    assertTrue(linkenScore > 0, "Level 52 active/turnin quest must score > 0 while Shimmering Flats grey quests score -1")

    -- 2. Synthetic fast grey prerequisite bridge vs slow grey prerequisite vs completed followup
    local bridgeGraph = qg:New()
    local posNear = { uiMapID = 1449, instanceID = 1, x = 45.0, y = 45.0, coordSpace = "map" }
    local posFar  = { uiMapID = 1449, instanceID = 1, x = 95.0, y = 95.0, coordSpace = "map" }
    local qBridgePre = {
        questID = 99801, name = "Fast Grey Breadcrumb", minLevel = 18, questLevel = 20, rewardXP = 800,
        prereqAll = {}, prereqAny = {},
        starters = { posNear }, finishers = { posNear },
        objectives = { { index = 1, kind = "talk", locations = { posNear } } },
    }
    local qBridgeNext = {
        questID = 99802, name = "Lvl 54 Followup", minLevel = 52, questLevel = 54, rewardXP = 6000,
        prereqAll = { 99801 }, prereqAny = {},
        starters = { posNear }, finishers = { posNear },
        objectives = { { index = 1, kind = "kill", locations = { posNear } } },
    }
    bridgeGraph:AddQuestRecord(qBridgePre)
    bridgeGraph:AddQuestRecord(qBridgeNext)
    bridgeGraph:AnalyzeConnectivity()
    local collapsedBridge = { graph = bridgeGraph, nodeStates = {} }

    local bridgeFastCluster = {
        id = "c_bridge_fast",
        kind = "point",
        estimatedWorkSeconds = 15,
        quests = { [99801] = qBridgePre },
        nodes = { { id = "pickup:99801", kind = "pickup", questID = 99801, locations = { posNear } } },
        uiMapID = posNear.uiMapID,
        instanceID = posNear.instanceID,
        x = posNear.x,
        y = posNear.y,
        coordSpace = posNear.coordSpace,
    }
    local fastBridgeScore = scoring:ScoreCluster(
        bridgeFastCluster,
        posNear,
        { level = 55, flavor = "forever", completedQuests = {}, activeQuests = {}, position = posNear },
        { mode = "auto", preset = "leveling" },
        oracle,
        collapsedBridge
    )
    assertTrue(fastBridgeScore > 0, "Fast grey prereq unlocking lvl 54 quest (6000 XP) must score > 0 (" .. tostring(fastBridgeScore) .. ")")

    local bridgeSlowCluster = {
        id = "c_bridge_slow",
        kind = "area",
        estimatedWorkSeconds = 260,
        quests = { [99801] = qBridgePre },
        nodes = { { id = "obj:99801:1", kind = "objective", questID = 99801, locations = { posFar } } },
        uiMapID = posFar.uiMapID,
        instanceID = posFar.instanceID,
        x = posFar.x,
        y = posFar.y,
        coordSpace = posFar.coordSpace,
    }
    local slowBridgeScore = scoring:ScoreCluster(
        bridgeSlowCluster,
        posNear,
        { level = 55, flavor = "forever", completedQuests = {}, activeQuests = {}, position = posNear },
        { mode = "auto", preset = "leveling" },
        oracle,
        collapsedBridge
    )
    assertEq(slowBridgeScore, -1, "Slow grey prereq (> 180s denom) must still be rejected (-1)")

    local doneFollowupScore = scoring:ScoreCluster(
        bridgeFastCluster,
        posNear,
        { level = 55, flavor = "forever", completedQuests = { [99802] = true }, activeQuests = {}, position = posNear },
        { mode = "auto", preset = "leveling" },
        oracle,
        collapsedBridge
    )
    assertEq(doneFollowupScore, -1, "Grey prereq whose non-grey followup is already completed must be rejected (-1)")

    -- 3. StabilizePlan purges stale grey objective/pickup nodes while keeping completed grey turnin
    local staleGraph = qg:New()
    staleGraph:AddQuestRecord(q1104)
    staleGraph:AddQuestRecord(q1105)
    local qDoneGrey = {
        questID = 99803, name = "Ready Grey Turnin", minLevel = 28, questLevel = 30, rewardXP = 1800,
        starters = { posNear }, finishers = { posNear }, objectives = {},
    }
    staleGraph:AddQuestRecord(qDoneGrey)
    staleGraph:AnalyzeConnectivity()
    local staleStates = {
        ["obj:1104:1"] = { status = "ready" },
        ["pickup:1105"] = { status = "ready" },
        ["turnin:99803"] = { status = "ready" },
    }
    local prevPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = rs:ComputeModeSignature({ mode = "auto", preset = "leveling" }),
        orderedNodes = {
            { id = "obj:1104:1", kind = "objective", questID = 1104, locations = { snap55.position } },
            { id = "pickup:1105", kind = "pickup", questID = 1105, locations = { snap55.position } },
            { id = "turnin:99803", kind = "turnin", questID = 99803, locations = { posNear } },
        },
    }
    local freshPlan = {
        mode = "auto",
        preset = "leveling",
        orderedNodes = {
            { id = "turnin:99803", kind = "turnin", questID = 99803, locations = { posNear } },
        },
    }
    local stabSnap = {
        flavor = "forever",
        level = 55,
        position = posNear,
        activeQuests = { [1104] = true, [99803] = { complete = true } },
        completedQuests = {},
    }
    local stabilized = rs:StabilizePlan(prevPlan, freshPlan, { graph = staleGraph, nodeStates = staleStates }, stabSnap, { config = { mode = "auto", preset = "leveling" } })
    assertNotContainsNode(stabilized.orderedNodes, "obj:1104:1", "StabilizePlan must purge stale non-bridge grey objective")
    assertNotContainsNode(stabilized.orderedNodes, "pickup:1105", "StabilizePlan must purge stale non-bridge grey pickup")
    assertContainsNode(stabilized.orderedNodes, "turnin:99803", "StabilizePlan must keep ready turnin node")

    -- 3b. En-route Pass B skips ordinary grey pickups and weaves fast grey-prereq bridge pickups
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse must be loaded")
    local passBGraph = qg:New():BuildFromRecords({
        [99810] = {
            questID = 99810, name = "Main Level 54 Objective", minLevel = 52, questLevel = 54, rewardXP = 4000,
            starters = { posNear }, finishers = { posNear },
            objectives = { { index = 1, kind = "kill", locations = { posNear } } },
        },
        [99811] = {
            questID = 99811, name = "Plain Grey Side Pickup", minLevel = 20, questLevel = 22, rewardXP = 900,
            starters = { posNear }, finishers = { posNear },
            objectives = { { index = 1, kind = "kill", locations = { posNear } } },
        },
        [99812] = {
            questID = 99812, name = "Fast Grey Bridge Pickup", minLevel = 18, questLevel = 20, rewardXP = 800,
            starters = { posNear }, finishers = { posNear },
            objectives = { { index = 1, kind = "kill", locations = { posNear } } },
        },
        [99813] = {
            questID = 99813, name = "Worthwhile Bridge Payoff", minLevel = 52, questLevel = 54, rewardXP = 6000,
            prereqAll = { 99812 },
            starters = { posNear }, finishers = { posNear },
            objectives = { { index = 1, kind = "kill", locations = { posNear } } },
        },
    })
    local passBSnap = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = posNear, questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = { [99810] = { questID = 99810, isComplete = false, objectives = { { text = "0/5", finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local passBCol = lc:Collapse(passBGraph, passBSnap, {})
    local wovenGrey = rs:WeaveEnRouteTurninsAndPickups({ passBGraph.nodes["obj:99810:1"] }, posNear, passBCol, passBSnap, { mode = "auto", preset = "leveling" }, oracle, {})
    assertNotContainsNode(wovenGrey, "pickup:99811", "En-route Pass B must skip ordinary grey pickup")
    assertContainsNode(wovenGrey, "pickup:99812", "En-route Pass B must allow fast grey-prereq bridge pickup")

    -- 4. Golden transparent interior shading inside objective borders
    assertTrue(ml.AREA_FILL_PRIMARY_COLOR[4] >= 0.24 and ml.AREA_FILL_PRIMARY_COLOR[4] <= 0.35,
        "AREA_FILL_PRIMARY_COLOR alpha must be clearly visible yet translucent (got " .. tostring(ml.AREA_FILL_PRIMARY_COLOR[4]) .. ")")
    assertTrue(ml.AREA_FILL_SECONDARY_COLOR[4] >= 0.14 and ml.AREA_FILL_SECONDARY_COLOR[4] < ml.AREA_FILL_PRIMARY_COLOR[4],
        "AREA_FILL_SECONDARY_COLOR alpha must be >= 0.14 and subtler than primary")
    assertTrue(ml.FILL_SCANLINES_WORLD >= 28 and ml.FILL_SCANLINES_MINIMAP >= 16, "Scanline density must prevent blocky fill gaps")

    local savedCF = _G.CreateFrame
    local savedWM = _G.WorldMapFrame
    local savedAPI = CR.Compat.CharacterAPI
    local savedWP = ml.worldPool
    local savedWAP = ml.worldAreaPool
    local savedWFP = ml.worldFillPool
    local savedWBP = ml.worldBranchPool
    local savedWLF = ml.worldLineFrame
    local maxFillAlpha = 0
    local function MakeGoldMock()
        local obj = { _shown = false }
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetColorTexture(r, g, b, a)
            if r > 0.90 and g >= 0.70 and b < 0.35 and (a or 0) > maxFillAlpha then
                maxFillAlpha = a
            end
        end
        function obj:SetVertexColor() end
        function obj:SetTexture() end
        function obj:SetSnapToPixelGrid() end
        function obj:SetTexelSnappingBias() end
        function obj:SetThickness() end
        function obj:SetSize() end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetPoint() end
        function obj:SetStartPoint() end
        function obj:SetEndPoint() end
        function obj:EnableMouse() end
        function obj:SetFrameLevel() end
        function obj:GetFrameLevel() return 2050 end
        function obj:CreateTexture() return MakeGoldMock() end
        function obj:CreateLine() return MakeGoldMock() end
        function obj:CreateFontString() return MakeGoldMock() end
        return obj
    end
    ml.worldPool, ml.worldAreaPool, ml.worldFillPool, ml.worldBranchPool = {}, {}, {}, {}
    ml.worldLineFrame = nil
    _G.CreateFrame = function() return MakeGoldMock() end
    local mockCanvas = MakeGoldMock()
    mockCanvas.GetWidth = function() return 1000 end
    mockCanvas.GetHeight = function() return 660 end
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1441 end,
        GetCanvas = function() return mockCanvas end,
        GetCanvasScale = function() return 1 end,
    }
    local pCenter = { uiMapID = 1441, instanceID = 1, x = 78.0, y = 75.0, coordSpace = "map" }
    CR.Compat.CharacterAPI = { GetPosition = function() return pCenter end }
    local goldOutline = {}
    for k = 1, 16 do
        local ang = (k - 1) * (2 * math.pi / 16)
        goldOutline[k] = { uiMapID = 1441, instanceID = 1, x = 78.0 + 3.0 * math.cos(ang), y = 75.0 + 3.0 * math.sin(ang), coordSpace = "map" }
    end
    ml:Clear()
    ml:SetObjectiveAreas({ { isPrimary = true, center = pCenter, radiusYards = 85, outline = goldOutline } }, true)
    ml:SetRoute({ pCenter, goldOutline[1] }, false, false, "walk")
    assertTrue(#ml.worldFillPool >= 4, "Golden objective fill pool must create scanline textures")
    assertTrue(maxFillAlpha >= 0.24, "Rendered fill scanlines must apply visible golden alpha >= 0.24")

    ml:Clear()
    _G.CreateFrame = savedCF
    _G.WorldMapFrame = savedWM
    CR.Compat.CharacterAPI = savedAPI
    ml.worldPool, ml.worldAreaPool, ml.worldFillPool, ml.worldBranchPool = savedWP, savedWAP, savedWFP, savedWBP
    ml.worldLineFrame = savedWLF
    CR.PrebuiltGraphs.forever = savedForever
end

print("[Test 57] Aggressive nearby & pre-departure turn-in preemption (Silithus vs nearby turn-in)")
do
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local cfg = { mode = "auto", autoPreset = "leveling", targetSubMode = "recommended" }
    local modeSig = rs:ComputeModeSignature(cfg)

    -- Tanaris (1446) Gadgetzan player position & Silithus (1451) turn-in target
    local posGadget = { uiMapID = 1446, instanceID = 1, x = 52.0, y = 27.0, mapX = 52.0, mapY = 27.0, coordSpace = "map" }
    local posNearTurn = { uiMapID = 1446, instanceID = 1, x = 51.0, y = 29.0, mapX = 51.0, mapY = 29.0, coordSpace = "map" }
    local posMidObj1 = { uiMapID = 1446, instanceID = 1, x = 60.0, y = 45.0, mapX = 60.0, mapY = 45.0, coordSpace = "map" }
    local posMidObj2 = { uiMapID = 1446, instanceID = 1, x = 65.0, y = 55.0, mapX = 65.0, mapY = 55.0, coordSpace = "map" }
    local posSilithus = { uiMapID = 1451, instanceID = 1, x = 50.0, y = 36.0, mapX = 50.0, mapY = 36.0, coordSpace = "map" }
    local posDepartSide = { uiMapID = 1446, instanceID = 1, x = 48.0, y = 29.0, mapX = 48.0, mapY = 29.0, coordSpace = "map" }

    local gTurnPrio = qg:New():BuildFromRecords({
        [99901] = {
            questID = 99901, name = "Wasteland Silithus", minLevel = 52, questLevel = 55, rewardXP = 5000,
            starters = { posSilithus }, finishers = { posSilithus }, objectives = {},
        },
        [99902] = {
            questID = 99902, name = "Gadgetzan Nearby Turnin", minLevel = 50, questLevel = 53, rewardXP = 3600,
            starters = { posNearTurn }, finishers = { posNearTurn }, objectives = {},
        },
        [99903] = {
            questID = 99903, name = "Tanaris Mid Obj A", minLevel = 50, questLevel = 53, rewardXP = 3500,
            starters = { posMidObj1 }, objectives = { { index = 1, kind = "kill", locations = { posMidObj1 } } },
        },
        [99904] = {
            questID = 99904, name = "Tanaris Mid Obj B", minLevel = 50, questLevel = 53, rewardXP = 3500,
            starters = { posMidObj2 }, objectives = { { index = 1, kind = "kill", locations = { posMidObj2 } } },
        },
    })
    local snapTanaris = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = posGadget,
        questLogCap = 40, questLogCount = 12, freeLogSlots = 28,
        activeQuests = {
            [99901] = { questID = 99901, isComplete = true, objectives = {} },
            [99902] = { questID = 99902, isComplete = true, objectives = {} },
            [99903] = { questID = 99903, isComplete = false, objectives = { { text = "0/5", finished = false } } },
            [99904] = { questID = 99904, isComplete = false, objectives = { { text = "0/5", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colTP = lc:Collapse(gTurnPrio, snapTanaris, {})
    local cluTP = sc:Build(colTP, false)
    local freshTP = rs:CreateSolveJob(colTP, cluTP, snapTanaris, cfg, oracle):RunToCompletion()
    assertEq(freshTP.orderedNodes[1].id, "turnin:99902", "Fresh solve must put nearby Gadgetzan turn-in before Silithus")

    -- 1a) prevPlan committed head is Silithus while nearby turnin is at index 4 -> StabilizePlan must preempt immediately
    local prevLater = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gTurnPrio, activeQuestIDs = { 99901, 99902, 99903, 99904 },
        orderedNodes = {
            gTurnPrio.nodes["turnin:99901"],
            gTurnPrio.nodes["obj:99903:1"],
            gTurnPrio.nodes["obj:99904:1"],
            gTurnPrio.nodes["turnin:99902"],
        },
    }
    local stabLater = rs:StabilizePlan(prevLater, freshTP, colTP, snapTanaris, { forceReplan = false, modeSignature = modeSig, oracle = oracle })
    assertEq(stabLater.orderedNodes[1].id, "turnin:99902", "StabilizePlan must turn in nearby Gadgetzan quest before traveling to Silithus (index 4 case)")

    -- 1b) prevPlan didn't have turnin:99902 yet (newly completed nearby turnin) -> StabilizePlan puts it first
    local prevAbsent = {
        mode = "auto", preset = "leveling", modeSignature = modeSig, originInstanceID = 1,
        graph = gTurnPrio, activeQuestIDs = { 99901, 99903, 99904 },
        orderedNodes = {
            gTurnPrio.nodes["turnin:99901"],
            gTurnPrio.nodes["obj:99903:1"],
            gTurnPrio.nodes["obj:99904:1"],
        },
    }
    local stabAbsent = rs:StabilizePlan(prevAbsent, freshTP, colTP, snapTanaris, { forceReplan = false, modeSignature = modeSig, oracle = oracle })
    assertEq(stabAbsent.orderedNodes[1].id, "turnin:99902", "StabilizePlan must preempt Silithus for newly ready nearby turn-in")

    -- 2) Pre-departure Pass A weaving: nearby same-zone turn-in (> 20s detour, <= 45s leg) weaves before departing to Silithus
    local gDepart = qg:New():BuildFromRecords({
        [99911] = {
            questID = 99911, name = "Depart To Silithus", minLevel = 52, questLevel = 55, rewardXP = 5000,
            starters = { posSilithus }, finishers = { posSilithus }, objectives = {},
        },
        [99912] = {
            questID = 99912, name = "Pre-Departure Side Turnin", minLevel = 50, questLevel = 53, rewardXP = 3600,
            starters = { posDepartSide }, finishers = { posDepartSide }, objectives = {},
        },
    })
    local snapDepart = {
        flavor = "forever", level = 55, faction = "Alliance",
        position = posGadget,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [99911] = { questID = 99911, isComplete = true, objectives = {} },
            [99912] = { questID = 99912, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {},
    }
    local colDepart = lc:Collapse(gDepart, snapDepart, {})
    local wovenDepart = rs:WeaveEnRouteTurninsAndPickups({ gDepart.nodes["turnin:99911"] }, posGadget, colDepart, snapDepart, cfg, oracle, {})
    assertEq(wovenDepart[1].id, "turnin:99912", "Pass A must weave pre-departure same-zone turn-in before leaving zone for Silithus")
    assertEq(wovenDepart[2].id, "turnin:99911", "Silithus turn-in must follow pre-departure turn-in")

    -- 3) FindProximityPromotedIndex scans ready turn-ins beyond index 2 (index 4 within 160y)
    local nearUnderfoot = { uiMapID = 1446, instanceID = 1, x = 52.05, y = 27.05, coordSpace = "map" }
    local promNodes = {
        { id = "turnin:99901", kind = "turnin", questID = 99901, locations = { posSilithus } },
        { id = "obj:99903:1", kind = "objective", questID = 99903, locations = { posMidObj1 } },
        { id = "obj:99904:1", kind = "objective", questID = 99904, locations = { posMidObj2 } },
        { id = "turnin:99902", kind = "turnin", questID = 99902, locations = { nearUnderfoot } },
    }
    local promIdx = rs:FindProximityPromotedIndex(promNodes, colTP, snapTanaris)
    assertEq(promIdx, 4, "FindProximityPromotedIndex must detect underfoot/nearby ready turn-in at index 4")
end

print("[Test 58] Overlapping area quest grouping (TrackerDock & Crazy Arrow) and Questie hidden/event quest filtering")
do
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local eb = assert(CR.EventBus, "EventBus required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local pre = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")

    local savedForever = CR.PrebuiltGraphs and CR.PrebuiltGraphs.forever
    CR.PrebuiltGraphs = CR.PrebuiltGraphs or {}
    if not CR.PrebuiltGraphs.forever then
        CR.PrebuiltGraphs.forever = CR._savedForeverPrebuilt
    end

    -- 1. Overlapping area quests grouped in TrackerDock + under Crazy Arrow + preview dedupe
    local posArea = { uiMapID = 1451, instanceID = 1, x = 42.5, y = 48.0, mapX = 42.5, mapY = 48.0, coordSpace = "map" }
    local posOverlap = { uiMapID = 1451, instanceID = 1, x = 43.2, y = 48.4, mapX = 43.2, mapY = 48.4, coordSpace = "map" }
    local posFarTurnin = { uiMapID = 1451, instanceID = 1, x = 60.0, y = 10.0, mapX = 60.0, mapY = 10.0, coordSpace = "map" }
    local posRemotePlayer = { uiMapID = 1451, instanceID = 1, x = 80.0, y = 80.0, mapX = 80.0, mapY = 80.0, coordSpace = "map" }

    local ovGraph = qg:New():BuildFromRecords({
        [99951] = {
            questID = 99951, name = "Securing the Supply Lines", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "kill", locations = { posArea } } },
        },
        [99952] = {
            questID = 99952, name = "Deadly Desert Venom", minLevel = 52, questLevel = 55,
            objectives = {
                { index = 1, kind = "loot", locations = { posOverlap } },
                { index = 2, kind = "loot", locations = { posOverlap } },
            },
        },
        [99953] = {
            questID = 99953, name = "Wasteland", minLevel = 52, questLevel = 55,
            finishers = { posFarTurnin }, objectives = {},
        },
    })
    local ovPlan = {
        mode = "auto",
        preset = "leveling",
        graph = ovGraph,
        orderedNodes = {
            ovGraph.nodes["obj:99951:1"],
            ovGraph.nodes["obj:99952:1"],
            ovGraph.nodes["obj:99952:2"],
            ovGraph.nodes["turnin:99953"],
        },
    }
    local ovSnap = {
        position = posArea,
        activeQuests = {
            [99951] = {
                questID = 99951, isComplete = false,
                objectives = { { text = "0/15 Dredge Striker slain", finished = false, numFulfilled = 0, numRequired = 15 } },
            },
            [99952] = {
                questID = 99952, isComplete = false,
                objectives = {
                    { text = "0/8 Stonelash Scorpid Stinger", finished = false, numFulfilled = 0, numRequired = 8 },
                    { text = "0/8 Sand Skimmer Fang", finished = false, numFulfilled = 0, numRequired = 8 },
                },
            },
            [99953] = { questID = 99953, isComplete = true, objectives = {} },
        },
    }

    -- Distant player should NOT collapse unrelated remote area quests
    assertEq(td:BuildAreaGroupDisplay(ovPlan, { position = posRemotePlayer, activeQuests = ovSnap.activeQuests }, nil), nil,
        "Distant player outside quest area must not collapse area steps")

    local grpDisp = td:BuildAreaGroupDisplay(ovPlan, ovSnap, { mode = "in_area", suppress = true })
    assertTrue(grpDisp ~= nil, "BuildAreaGroupDisplay must group overlapping Silithus quests when player is in area")
    assertEq(grpDisp.questCount, 2, "Must group both overlapping area quests")
    assertTrue(grpDisp.title:find("Area Objectives (2 quests)", 1, true) ~= nil, "Title must say Area Objectives (2 quests)")
    assertTrue(grpDisp.details:find("Securing the Supply Lines", 1, true) ~= nil and grpDisp.details:find("Deadly Desert Venom", 1, true) ~= nil,
        "TrackerDock details must include both quest names")
    assertTrue(grpDisp.details:find("0/15", 1, true) ~= nil
        and grpDisp.details:find("0/8", 1, true) ~= nil,
        "TrackerDock grouped details must include live progress counters")
    assertTrue(grpDisp.arrowSummary:find("Securing the Supply Lines", 1, true) ~= nil
        and grpDisp.arrowSummary:find("Deadly Desert Venom", 1, true) ~= nil
        and grpDisp.arrowSummary:find("0/15", 1, true) == nil,
        "Arrow summary must contain both grouped quest names without progress counters")

    -- Preview lines must NOT repeat the second collapsed area quest as '2.'
    local prevLines = td:BuildPreviewLines(ovPlan, nil, 1, 3, grpDisp.questSet)
    assertEq(#prevLines, 1, "Preview after grouped area block must only show non-collapsed steps")
    assertTrue(prevLines[1]:find("Wasteland", 1, true) ~= nil, "Next preview step must skip to Turn in: Wasteland")

    -- Crazy Arrow renders grouped objectives even when arrow sprite is suppressed inside area, and updates live
    local savedDescText = nil
    local savedArrFrame = arr.frame
    local savedTarget = arr.target
    local savedAPI = CR.Compat.CharacterAPI
    local savedLastPlan = CR.currentPlan
    local savedLastSnap = CR.lastSnapshot
    local savedLastArea = CR.lastAreaRes
    local savedSup = arr._lastAreaSuppressed
    local savedTDFrame = td.frame
    local savedTDStep, savedTDDir, savedTDSub

    arr.frame = {
        arrow = { Show = function() end, Hide = function() end },
        distText = { SetText = function() end },
        descText = { SetText = function(_, txt) savedDescText = txt end },
        Show = function() end,
        Hide = function() end,
    }
    td.frame = {
        stepText = { SetText = function(_, s) savedTDStep = s end, Show = function() end, Hide = function() end, GetStringHeight = function() return 16 end },
        dirText = { SetText = function(_, s) savedTDDir = s end, Show = function() end, Hide = function() end, GetStringHeight = function() return 40 end },
        subText = { SetText = function(_, s) savedTDSub = s end, Show = function() end, Hide = function() end, GetStringHeight = function() return 14 end, ClearAllPoints = function() end, SetPoint = function() end },
        modeText = { SetText = function() end, GetStringHeight = function() return 12 end, ClearAllPoints = function() end, SetPoint = function() end },
        warnText = { SetText = function() end, Show = function() end, Hide = function() end, GetStringHeight = function() return 14 end },
        tipText = { SetText = function() end, Show = function() end, Hide = function() end, GetStringHeight = function() return 12 end },
        SetHeight = function() end,
        SetWidth = function() end,
        GetWidth = function() return 248 end,
        ClearAllPoints = function() end,
        SetPoint = function() end,
        Show = function() end,
        body = { Show = function() end, Hide = function() end },
    }
    CR.Compat.CharacterAPI = { GetPosition = function() return posArea end }
    CR.currentPlan = ovPlan
    CR.lastSnapshot = ovSnap
    CR.lastAreaRes = { mode = "in_area", suppress = true }
    arr._lastAreaSuppressed = true

    arr:SetTarget({
        pos = posArea,
        polyline = { posArea },
        title = grpDisp.cleanTitle,
        subtitle = grpDisp.arrowSummary,
        inAreaText = grpDisp.cleanTitle .. "\n" .. grpDisp.arrowSummary,
        travelMode = "walk",
        suppressed = true,
    })
    assertTrue(type(savedDescText) == "string" and savedDescText:find("Securing the Supply Lines", 1, true) ~= nil
        and savedDescText:find("Deadly Desert Venom", 1, true) ~= nil,
        "Arrow descText inside area must show grouped quest progress lines (got " .. tostring(savedDescText) .. ")")

    -- Advance objective progress -> HandleQuestProgressUpdate tracks progress with zero UI redraws while Blizzard tracker shows counters
    ovSnap.activeQuests[99951].objectives[1].text = "3/15 Dredge Striker slain"
    ovSnap.activeQuests[99951].objectives[1].numFulfilled = 3
    td:Refresh(ovPlan, nil, 1)
    assertTrue(type(savedTDStep) == "string" and savedTDStep:find("Area Objectives (2 quests)", 1, true) ~= nil,
        "TrackerDock header must display Area Objectives (2 quests)")
    assertTrue(type(savedTDDir) == "string" and savedTDDir:find("Securing the Supply Lines", 1, true) ~= nil
        and savedTDDir:find("3/15", 1, true) ~= nil,
        "TrackerDock details must show grouped quest names and updated 3/15 counter")
    assertTrue(type(savedTDSub) == "string" and savedTDSub:find("Wasteland", 1, true) ~= nil,
        "TrackerDock preview after grouped block must advance directly to Wasteland")

    arr.frame = savedArrFrame
    arr.target = savedTarget
    arr._lastAreaSuppressed = savedSup
    td.frame = savedTDFrame
    CR.Compat.CharacterAPI = savedAPI
    CR.currentPlan = savedLastPlan
    CR.lastSnapshot = savedLastSnap
    CR.lastAreaRes = savedLastArea

    -- 2. Hidden / AQ War Effort / Questie-blacklisted quests ("Secrets of the Colossus - Regal", Ashi, Zora)
    for _, colID in ipairs({ 8857, 8858, 8859 }) do
        local rec = pre:GetQuestRecord(colID, "forever")
        assertTrue(rec ~= nil, "Must load Forever quest " .. tostring(colID))
        assertEq(rec.isHidden, true, "Colossus AQ event quest " .. tostring(colID) .. " must be marked isHidden in Graph_Forever")
    end

    local hGraph = qg:New():BuildFromRecords({
        [8858] = pre:GetQuestRecord(8858, "forever"),
        [8857] = pre:GetQuestRecord(8857, "forever"),
        [8859] = pre:GetQuestRecord(8859, "forever"),
    })
    local hSnap = { level = 55, flavor = "forever", faction = "Alliance", position = posArea, activeQuests = {}, completedQuests = {} }

    local savedQL = _G.QuestieLoader
    _G.QuestieLoader = nil
    local colOffline = lc:Collapse(hGraph, hSnap, {})
    assertEq(colOffline.nodeStates["pickup:8858"].status, "locked", "Secrets of the Colossus - Regal (8858) must lock via prebuilt isHidden flag")
    assertEq(colOffline.nodeStates["pickup:8858"].reason, "hidden_quest", "Offline lock reason must be hidden_quest")

    -- Mock live QuestieCorrections.hiddenQuests + QuestieEvent.activeQuests override
    local mockQC = { hiddenQuests = { [8858] = true }, questNPCBlacklist = {} }
    local mockQEvt = { activeQuests = {} }
    local mockQBL = { AQWarEffortQuests = {} }
    _G.QuestieLoader = {
        ImportModule = function(_, name)
            if name == "QuestieCorrections" then return mockQC end
            if name == "QuestieEvent" then return mockQEvt end
            if name == "QuestieQuestBlacklist" then return mockQBL end
            return {}
        end,
    }
    local colLive = lc:Collapse(hGraph, hSnap, {})
    assertEq(colLive.nodeStates["pickup:8858"].status, "locked", "Secrets of the Colossus - Regal (8858) must lock via live QuestieCorrections.hiddenQuests")
    assertEq(colLive.nodeStates["pickup:8858"].reason, "hidden_by_questie", "Live lock reason must be hidden_by_questie")

    mockQEvt.activeQuests[8858] = true
    local colEventOn = lc:Collapse(hGraph, hSnap, {})
    assertEq(colEventOn.nodeStates["pickup:8858"].status, "ready", "Active QuestieEvent.activeQuests must unlock hidden event quest if event is live")

    _G.QuestieLoader = savedQL
    CR.PrebuiltGraphs.forever = savedForever
end

print("[Test 59] Zero-stutter QUEST_WATCH_UPDATE/loot handling, progress-free ChronoRoute UI & Blizzard Objective Tracker gold highlight")
do
    local eb = assert(CR.EventBus, "EventBus required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local posArea = { uiMapID = 1451, instanceID = 1, x = 42.5, y = 48.0, mapX = 42.5, mapY = 48.0, coordSpace = "map" }
    local posOther = { uiMapID = 1451, instanceID = 1, x = 68.0, y = 72.0, mapX = 68.0, mapY = 72.0, coordSpace = "map" }
    local g59 = qg:New():BuildFromRecords({
        [99961] = {
            questID = 99961, name = "Gold Highlight Alpha", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "kill", locations = { posArea } } },
        },
        [99962] = {
            questID = 99962, name = "Gold Highlight Beta", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "loot", locations = { posArea } } },
        },
        [99963] = {
            questID = 99963, name = "Distant Side Quest", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "kill", locations = { posOther } } },
        },
        [99964] = {
            questID = 99964, name = "Direct Field Delivery", minLevel = 52, questLevel = 55, isDirectTurnin = true,
            objectives = { { index = 1, kind = "loot", itemID = 77964, itemCount = 5, locations = { posOther } } },
        },
    })
    local plan59 = {
        mode = "auto",
        preset = "leveling",
        graph = g59,
        orderedNodes = {
            g59.nodes["obj:99961:1"],
            g59.nodes["obj:99962:1"],
            g59.nodes["obj:99963:1"],
        },
    }
    local objs1 = { { text = "0/15 Mob slain", numFulfilled = 0, numRequired = 15, finished = false } }
    local snap59 = {
        position = posArea,
        activeQuests = {
            [99961] = { questID = 99961, isComplete = false, objectives = objs1 },
            [99962] = { questID = 99962, isComplete = false, objectives = { { text = "0/8 Venom", numFulfilled = 0, numRequired = 8, finished = false } } },
            [99963] = { questID = 99963, isComplete = false, objectives = { { text = "0/10 Other", numFulfilled = 0, numRequired = 10, finished = false } } },
        },
        bagItems = { [77964] = 2 },
    }

    -- 1) TrackerDock omits live progress counters for active quests but preserves Collect (have/need) for unaccepted direct turnins
    local activeLine = td:FormatNodeLine(g59.nodes["obj:99961:1"], g59, snap59)
    assertEq(activeLine, "|cffffd200Objective:|r Gold Highlight Alpha", "Active objective FormatNodeLine must omit counter text")
    local savedCItem = _G.C_Item
    _G.C_Item = { GetItemNameByID = function(id) return id == 77964 and "Silithid Husk" or nil end }
    local directLine = td:FormatNodeLine(g59.nodes["obj:99964:1"], g59, snap59)
    assertEq(directLine, "|cffffd200Collect:|r Silithid Husk (2/5)", "Unaccepted direct turnin must keep bag count display")
    _G.C_Item = savedCItem

    -- 2) QUEST_WATCH_UPDATE must route through HandleQuestProgressUpdate without marking dirty, and partial progress invokes 0 UI redraws
    local savedPlan, savedSnap, savedDirty = CR.currentPlan, CR.lastSnapshot, eb.dirty
    local savedGetActive = qapi.GetActiveQuests
    local savedTDRefresh, savedTDRelayout = td.Refresh, td.Relayout
    local savedArrUpdate = arr.UpdateLabels
    local savedWatchSync = rqt.IsSyncingWatches
    local savedAreaRes = CR.lastAreaRes
    local savedTimer = _G.C_Timer
    local savedGT = _G.GetTime
    local savedScan = CR.Automation.VendorRouting and CR.Automation.VendorRouting.ScanBagsForAuctionItems

    local dockRedrawCount = 0
    local arrowLabelUpdates = 0
    td.Refresh = function() dockRedrawCount = dockRedrawCount + 1 end
    td.Relayout = function() dockRedrawCount = dockRedrawCount + 1 end
    arr.UpdateLabels = function(_, t, s, ia)
        arrowLabelUpdates = arrowLabelUpdates + 1
        if arr.target then
            arr.target.title, arr.target.subtitle, arr.target.inAreaText = t, s, ia
        end
    end
    rqt.IsSyncingWatches = function() return false end
    _G.C_Timer = nil
    local ahScanCalls = 0
    local mockTime = 100
    _G.GetTime = function() return mockTime end
    if CR.Automation.VendorRouting then
        CR.Automation.VendorRouting.ScanBagsForAuctionItems = function()
            ahScanCalls = ahScanCalls + 1
            return { itemCount = 0, totalGainCopper = 0, heldGreyCount = 0 }
        end
    end
    local liveActive59 = {
        [99961] = { questID = 99961, isComplete = false, objectives = { { text = "0/15 Mob slain", numFulfilled = 0, numRequired = 15, finished = false } } },
        [99962] = snap59.activeQuests[99962],
        [99963] = snap59.activeQuests[99963],
    }
    qapi.GetActiveQuests = function() return liveActive59 end

    CR.currentPlan = plan59
    CR.lastSnapshot = snap59
    local ml = CR.Navigation.MapLines
    local savedTravel = ml.isTravelPhase
    ml.isTravelPhase = false
    local savedArrowTarget = arr.target
    arr.target = { pos = posArea, title = "Objective: Gold Highlight Alpha", travelMode = "walk" }
    eb.dirty = nil
    eb._lastAHBagScanAt = 0

    -- Advance partial kill progress -> trigger QUEST_WATCH_UPDATE via EventBus OnEvent handler
    liveActive59[99961].objectives = { { text = "1/15 Mob slain", numFulfilled = 1, numRequired = 15, finished = false } }
    local onEventFn = eb.frame and eb.frame.GetScript and eb.frame:GetScript("OnEvent")
    if onEventFn then
        onEventFn(eb.frame, "QUEST_WATCH_UPDATE", 99961)
    else
        eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE")
    end
    assertEq(eb.dirty, nil, "QUEST_WATCH_UPDATE on kill/loot must NEVER mark EventBus dirty for full solve")
    assertEq(dockRedrawCount, 0, "Partial quest progress must execute zero TrackerDock/Relayout redraws")
    assertEq(arrowLabelUpdates, 1, "Partial quest progress must update lightweight Arrow labels once")
    arr.target = savedArrowTarget
    ml.isTravelPhase = savedTravel

    -- Rapid BAG_UPDATE_DELAYED events within < 2s must throttle Auctionator bag scan to at most 1 call
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertTrue(ahScanCalls <= 1, "Rapid loot BAG_UPDATE_DELAYED must throttle Auctionator bag scan (" .. tostring(ahScanCalls) .. ")")

    -- 3) Blizzard Objective Tracker gold highlight: taint-free, supports overlapping multi-quest highlight & cleanup
    local function MakeMockTrackerBlock()
        local blk = { _shown = true, _points = {}, _textures = {} }
        function blk:IsShown() return self._shown == true end
        function blk:SetPoint() end
        function blk:ClearAllPoints() end
        function blk:CreateTexture()
            local t = { _shown = false }
            function t:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
            function t:SetVertexColor(r, g, b, a) self._color = { r, g, b, a } end
            function t:SetPoint() end
            function t:SetWidth() end
            function t:SetHeight() end
            function t:Show() self._shown = true end
            function t:Hide() self._shown = false end
            function t:IsShown() return self._shown == true end
            self._textures[#self._textures + 1] = t
            return t
        end
        return blk
    end
    local blkA = MakeMockTrackerBlock()
    local blkB = MakeMockTrackerBlock()
    local blkC = MakeMockTrackerBlock()
    local mockBlocks = { [99961] = blkA, [99962] = blkB, [99963] = blkC }
    local mockTracker = {
        GetExistingBlock = function(_, qID) return mockBlocks[qID] end,
    }

    -- Case A: Overlapping area quests (in_area): BOTH top blocks 99961 and 99962 highlight in gold; 99963 stays unhighlighted
    CR.lastAreaRes = { mode = "in_area", suppress = true }
    rqt:UpdateActiveHighlights(plan59, snap59, mockTracker)
    local stA = rqt:GetBlockHighlightState(blkA)
    local stB = rqt:GetBlockHighlightState(blkB)
    local stC = rqt:GetBlockHighlightState(blkC)
    assertTrue(stA ~= nil and stA.visible == true, "Top overlapping quest block 99961 must highlight in gold")
    assertTrue(stB ~= nil and stB.visible == true, "Overlapping area quest block 99962 must also highlight in gold")
    assertEq(stC and stC.visible or false, false, "Off-area quest block 99963 must NOT be highlighted")
    assertEq(blkA.crHighlight, nil, "Blizzard block table must remain completely unmodified (taint-free)")
    assertEq(stA.bg._color[1] > 0.90 and stA.bar._color[1] > 0.90, true, "Highlight backdrop & accent bar must use ChronoRoute gold colors")

    -- Case B: Switching to distant single quest 99963 highlights ONLY 99963 and hides 99961/99962
    CR.lastAreaRes = nil
    local planSingle = { mode = "auto", preset = "leveling", graph = g59, orderedNodes = { g59.nodes["obj:99963:1"] } }
    local snapRemote = { position = posArea, activeQuests = snap59.activeQuests }
    rqt:UpdateActiveHighlights(planSingle, snapRemote, mockTracker)
    assertEq(rqt:GetBlockHighlightState(blkA).visible, false, "Leaving previous quest must clear 99961 highlight")
    assertEq(rqt:GetBlockHighlightState(blkB).visible, false, "Leaving previous area must clear 99962 highlight")
    assertEq(rqt:GetBlockHighlightState(blkC).visible, true, "New active quest block 99963 must be highlighted")

    -- Restore mocks & clean highlights
    rqt:UpdateActiveHighlights({ orderedNodes = {} }, snapRemote, mockTracker)
    CR.currentPlan, CR.lastSnapshot, eb.dirty = savedPlan, savedSnap, savedDirty
    CR.lastAreaRes = savedAreaRes
    qapi.GetActiveQuests = savedGetActive
    td.Refresh, td.Relayout = savedTDRefresh, savedTDRelayout
    arr.UpdateLabels = savedArrUpdate
    rqt.IsSyncingWatches = savedWatchSync
    _G.C_Timer = savedTimer
    _G.GetTime = savedGT
    if CR.Automation.VendorRouting and savedScan then
        CR.Automation.VendorRouting.ScanBagsForAuctionItems = savedScan
    end
end

print("[Test 60] Live progress under Crazy Arrow only (zero TrackerDock relayout) & movable/lockable Arrow with right-click menu")
do
    local eb = assert(CR.EventBus, "EventBus required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    -- 1. BuildArrowObjectiveText returns live counters for single and overlapping quests while TrackerDock stays clean
    local posA = { uiMapID = 1451, instanceID = 1, x = 42.5, y = 48.0, mapX = 42.5, mapY = 48.0, coordSpace = "map" }
    local posB = { uiMapID = 1451, instanceID = 1, x = 43.0, y = 48.2, mapX = 43.0, mapY = 48.2, coordSpace = "map" }
    local posFar = { uiMapID = 1451, instanceID = 1, x = 80.0, y = 80.0, mapX = 80.0, mapY = 80.0, coordSpace = "map" }
    local g60 = qg:New():BuildFromRecords({
        [99971] = {
            questID = 99971, name = "Securing the Supply Lines", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "kill", locations = { posA } } },
        },
        [99972] = {
            questID = 99972, name = "Deadly Desert Venom", minLevel = 52, questLevel = 55,
            objectives = { { index = 1, kind = "loot", locations = { posB } } },
        },
    })
    local singlePlan = { mode = "auto", preset = "leveling", graph = g60, orderedNodes = { g60.nodes["obj:99971:1"] } }
    local overlapPlan = { mode = "auto", preset = "leveling", graph = g60, orderedNodes = { g60.nodes["obj:99971:1"], g60.nodes["obj:99972:1"] } }
    local snap60 = {
        position = posA,
        activeQuests = {
            [99971] = { questID = 99971, isComplete = false, objectives = { { text = "3/15 Dredge Striker slain", numFulfilled = 3, numRequired = 15, finished = false } } },
            [99972] = { questID = 99972, isComplete = false, objectives = { { text = "2/8 Scorpid Stinger", numFulfilled = 2, numRequired = 8, finished = false } } },
        },
    }

    local sTitle, sSub, sInArea = td:BuildArrowObjectiveText(singlePlan.orderedNodes[1], singlePlan, snap60, nil)
    assertEq(sTitle, "Objective: Securing the Supply Lines", "Single quest Arrow title must show quest objective header")
    assertEq(sSub, nil, "Single quest Arrow subtitle must stay minimal (nil)")
    assertEq(sInArea, sTitle, "Single quest Arrow in-area text must stay minimal 1 line")
    local sDockDetails = td:BuildTrackerObjectiveDetails(singlePlan.orderedNodes[1], singlePlan, snap60, nil)
    assertTrue(sDockDetails and sDockDetails:find("3/15 Dredge Striker slain", 1, true) ~= nil,
        "TrackerDock single-quest details must include live progress count")
    assertTrue(td:FormatNodeLine(singlePlan.orderedNodes[1], g60, snap60):find("3/15", 1, true) == nil,
        "TrackerDock FormatNodeLine header stays free of progress counters")

    local oTitle, oSub, oInArea = td:BuildArrowObjectiveText(overlapPlan.orderedNodes[1], overlapPlan, snap60, { mode = "in_area", suppress = true })
    assertEq(oTitle, "Area Objectives (2 quests)", "Overlapping quests Arrow title must show Area Objectives (2 quests)")
    assertEq(oSub, nil, "Overlapping quests Arrow subtitle must stay minimal (nil)")
    assertEq(oInArea, "Area Objectives (2 quests)", "Overlapping Arrow inAreaText must stay minimal")
    local grpDisp60 = td:BuildAreaGroupDisplay(overlapPlan, snap60, { mode = "in_area", suppress = true })
    assertTrue(grpDisp60 and grpDisp60.details:find("3/15 Dredge Striker slain", 1, true) ~= nil
        and grpDisp60.details:find("2/8 Scorpid Stinger", 1, true) ~= nil,
        "TrackerDock grouped details must include live counters for both quests")

    -- Distant position (>320y) falls back to single quest mode even with 2 quests in log
    local dTitle = td:BuildArrowObjectiveText(overlapPlan.orderedNodes[1], overlapPlan, { position = posFar, activeQuests = snap60.activeQuests }, nil)
    assertEq(dTitle, "Objective: Securing the Supply Lines", "Remote player must not group distant objective steps")

    -- Partial progress updates TrackerDock objective details in-place (0 TrackerDock full Refresh/Relayout when height unchanged)
    local savedPlan, savedSnap, savedTarget = CR.currentPlan, CR.lastSnapshot, arr.target
    local savedLastArea, savedArrFrame, savedDesc = CR.lastAreaRes, arr.frame, arr._lastDescText
    local savedTDFrame60, savedTDDockH60, savedTDObjStep60, savedTDObjDir60 = td.frame, td._lastDockHeight, td._lastObjStepText, td._lastObjDirText
    local savedGetAct = qapi.GetActiveQuests
    local savedTDRef, savedTDRel = td.Refresh, td.Relayout
    local dockCalls = 0
    td.Refresh = function() dockCalls = dockCalls + 1 end
    td.Relayout = function() dockCalls = dockCalls + 1 end
    local latestArrowTxt, latestDockDirTxt = nil, nil
    arr.frame = {
        descText = { SetText = function(_, t) latestArrowTxt = t end, GetStringHeight = function() return 24 end },
        distText = { GetStringHeight = function() return 12 end },
        SetSize = function() end,
    }
    td.frame = {
        IsShown = function() return true end,
        modeText = { GetStringHeight = function() return 12 end },
        stepText = { SetText = function() end, GetStringHeight = function() return 16 end },
        dirText = { SetText = function(_, t) latestDockDirTxt = t end, Show = function() end, Hide = function() end, GetStringHeight = function() return 40 end },
        tipText = { GetStringHeight = function() return 12 end },
        subText = { GetStringHeight = function() return 14 end },
        warnText = { GetStringHeight = function() return 14 end },
        SetHeight = function() end,
    }
    td._lastDockHeight = 138
    td._lastObjStepText = nil
    td._lastObjDirText = nil
    arr.target = { pos = posA, title = oTitle, subtitle = oSub, inAreaText = oInArea, suppressed = false }
    arr._lastAreaSuppressed = false
    arr._lastDescText = nil
    CR.currentPlan = overlapPlan
    CR.lastSnapshot = snap60
    CR.lastAreaRes = { mode = "in_area", suppress = true }
    local ml60 = CR.Navigation.MapLines
    local savedTravel60 = ml60.isTravelPhase
    ml60.isTravelPhase = false
    local liveActive60 = {
        [99971] = { questID = 99971, isComplete = false, objectives = { { text = "3/15 Dredge Striker slain", numFulfilled = 3, numRequired = 15, finished = false } } },
        [99972] = snap60.activeQuests[99972],
    }
    qapi.GetActiveQuests = function() return liveActive60 end

    liveActive60[99971].objectives = { { text = "4/15 Dredge Striker slain", numFulfilled = 4, numRequired = 15, finished = false } }
    assertEq(eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE"), "objective_progress", "Partial progress triggers objective_progress")
    ml60.isTravelPhase = savedTravel60
    assertEq(dockCalls, 0, "Live progress update must trigger ZERO full TrackerDock Refresh/Relayout calls when height unchanged")
    assertTrue(latestDockDirTxt and latestDockDirTxt:find("4/15 Dredge Striker slain", 1, true) ~= nil,
        "TrackerDock dirText must update immediately in-place to 4/15, got: " .. tostring(latestDockDirTxt))
    assertEq(latestArrowTxt, "Area Objectives (2 quests)",
        "Arrow descText must stay minimal 1-line title, got: " .. tostring(latestArrowTxt))

    -- 2. Movable / Lockable Crazy Arrow with right-click context menu & golden drag box
    arr.frame = savedArrFrame
    td.frame, td._lastDockHeight, td._lastObjStepText, td._lastObjDirText = savedTDFrame60, savedTDDockH60, savedTDObjStep60, savedTDObjDir60
    arr.target = savedTarget
    arr._lastDescText = savedDesc
    arr._lastAreaSuppressed = nil
    CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes = savedPlan, savedSnap, savedLastArea
    qapi.GetActiveQuests = savedGetAct
    td.Refresh, td.Relayout = savedTDRef, savedTDRel

    local savedCF, savedUI, savedMU = _G.CreateFrame, _G.UIParent, _G.MenuUtil
    local savedRealArrFrame, savedMenuFrame = arr.frame, arr.contextMenu
    local savedLocked = CR.Config:Get("arrowLocked")
    local savedPos = CR.Config:Get("arrowPos")
    arr.frame = nil
    arr.contextMenu = nil
    CR.Config:Set("arrowLocked", true)
    CR.Config:Set("arrowPos", nil)

    local dragStarted, dragStopped, currentPoint = 0, 0, nil
    local function MakeInteractiveMock(fType, name, parent)
        local obj = { _shown = true, _scripts = {}, _text = "", _w = 160, _h = 40 }
        function obj:SetSize(w, h) self._w, self._h = w, h end
        function obj:SetWidth(w) self._w = w end
        function obj:SetHeight(h) self._h = h end
        function obj:GetWidth() return self._w end
        function obj:GetHeight() return self._h end
        function obj:SetClampedToScreen() end
        function obj:SetMovable() end
        function obj:EnableMouse() end
        function obj:RegisterForDrag() end
        function obj:SetFrameStrata() end
        function obj:SetScript(ev, fn) self._scripts[ev] = fn end
        function obj:GetScript(ev) return self._scripts[ev] end
        function obj:StartMoving() dragStarted = dragStarted + 1 end
        function obj:StopMovingOrSizing() dragStopped = dragStopped + 1 end
        function obj:ClearAllPoints() currentPoint = nil end
        function obj:SetAllPoints() end
        function obj:SetPoint(p, rel, rp, x, y) currentPoint = { p, rp, x, y } end
        function obj:GetPoint()
            if currentPoint then return currentPoint[1], _G.UIParent, currentPoint[2], currentPoint[3], currentPoint[4] end
            return "TOP", _G.UIParent, "TOP", 0, -90
        end
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetTexture() end
        function obj:SetTexCoord() end
        function obj:SetColorTexture() end
        function obj:SetVertexColor() end
        function obj:SetText(t) self._text = t end
        function obj:GetText() return self._text end
        function obj:SetTextColor() end
        function obj:SetJustifyH() end
        function obj:GetStringHeight() return 16 end
        function obj:CreateTexture() return MakeInteractiveMock("Texture") end
        function obj:CreateFontString() return MakeInteractiveMock("FontString") end
        return obj
    end
    _G.UIParent = {}
    _G.CreateFrame = function(fType, name, parent) return MakeInteractiveMock(fType, name, parent) end

    local arrowF = arr:EnsureFrame()
    assertEq(arr:IsLocked(), true, "Arrow must be locked by default")
    assertEq(arrowF.dragOverlay.bg:IsShown(), false, "Locked arrow must hide golden drag background")
    assertEq(arrowF.dragOverlay.hint:IsShown(), false, "Locked arrow must hide unlock hint")

    -- Dragging while locked does NOT start moving
    arrowF:GetScript("OnDragStart")(arrowF)
    assertEq(dragStarted, 0, "Locked arrow must ignore OnDragStart")

    -- Right-click opens native MenuUtil menu when available
    local menuCreated = 0
    local menuButtons = {}
    _G.MenuUtil = {
        CreateContextMenu = function(_, builder)
            menuCreated = menuCreated + 1
            local desc = {
                CreateTitle = function() end,
                CreateButton = function(_, label, fn) menuButtons[label] = fn end,
            }
            builder(arrowF, desc)
        end,
    }
    arrowF:GetScript("OnMouseUp")(arrowF, "RightButton")
    assertEq(menuCreated, 1, "Right-clicking arrow frame must open MenuUtil context menu")
    assertTrue(type(menuButtons["Unlock Arrow"]) == "function" and type(menuButtons["Reset Position"]) == "function",
        "Context menu must expose Unlock Arrow and Reset Position actions")

    -- Unlocking via menu enables golden drag overlay & movement persistence
    menuButtons["Unlock Arrow"]()
    assertEq(arr:IsLocked(), false, "Clicking Unlock Arrow must unlock Arrow frame")
    assertEq(arrowF.dragOverlay.bg:IsShown(), true, "Unlocked arrow must show golden draggable background")
    assertEq(arrowF.dragOverlay.hint:IsShown(), true, "Unlocked arrow must show move/lock hint")
    assertEq(arrowF:IsShown(), true, "Unlocking must keep Arrow visible even without active route")

    arrowF:GetScript("OnDragStart")(arrowF)
    assertEq(dragStarted, 1, "Unlocked arrow must call StartMoving on OnDragStart")
    currentPoint = { "CENTER", "CENTER", 120, -45 }
    arrowF:GetScript("OnDragStop")(arrowF)
    assertEq(dragStopped, 1, "Unlocked arrow must call StopMovingOrSizing on OnDragStop")
    local persisted = CR.Config:Get("arrowPos")
    assertTrue(persisted and persisted.p == "CENTER" and persisted.x == 120 and persisted.y == -45,
        "OnDragStop must persist custom arrowPos to CR.Config")

    -- Built-in fallback context menu works when MenuUtil is absent (e.g. Era/Forever)
    _G.MenuUtil = nil
    arrowF:GetScript("OnMouseUp")(arrowF, "RightButton")
    assertTrue(arr.contextMenu and arr.contextMenu:IsShown() == true, "Fallback popup menu must open on right-click when MenuUtil is nil")
    assertEq(arr.contextMenu.lockBtn:GetText(), "Lock Arrow", "Fallback menu must show Lock Arrow while unlocked")
    arr.contextMenu.lockBtn:GetScript("OnClick")()
    assertEq(arr:IsLocked(), true, "Clicking fallback Lock Arrow must lock Arrow frame")
    assertEq(arrowF.dragOverlay.bg:IsShown(), false, "Locking must hide golden drag overlay")
    assertEq(arr.contextMenu:IsShown(), false, "Locking via fallback menu must auto-close menu")

    -- Reset Position clears saved position and re-anchors to default TOP (0, -90)
    arr:ResetPosition()
    assertEq(CR.Config:Get("arrowPos"), nil, "ResetPosition must clear saved arrowPos")
    assertTrue(currentPoint and currentPoint[1] == "TOP" and currentPoint[4] == -90,
        "ResetPosition must re-anchor arrow frame to TOP 0, -90")

    _G.CreateFrame, _G.UIParent, _G.MenuUtil = savedCF, savedUI, savedMU
    arr.frame = savedRealArrFrame
    arr.contextMenu = savedMenuFrame
    CR.Config:Set("arrowLocked", savedLocked)
    CR.Config:Set("arrowPos", savedPos)
end

print("[Test 61] AH bag markers (Baganator + Blizzard alpha + tooltip + merchant), zero-stutter detour fast-path, UI/pool prewarm & bold active quest text")
do
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local vb = assert(CR.UI.VendorAlertBar, "VendorAlertBar required")
    local dr = assert(CR.UI.DungeonRecommendBar, "DungeonRecommendBar required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local eb = assert(CR.EventBus, "EventBus required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")

    -- Save globals & state
    local savedAuc = _G.Auctionator
    local savedBag = _G.Baganator
    local savedContainer = _G.C_Container
    local savedItem = _G.C_Item
    local savedGetInfo = _G.GetItemInfo
    local savedNumSlots = _G.GetContainerNumSlots
    local savedCF = _G.CreateFrame
    local savedCombined = _G.ContainerFrameCombinedBags
    local savedCF1 = _G.ContainerFrame1
    local savedCF1Item1 = _G.ContainerFrame1Item1
    local savedCF1Item2 = _G.ContainerFrame1Item2
    local savedGT = _G.GameTooltip
    local savedTDP = _G.TooltipDataProcessor
    local savedEnum = _G.Enum
    local savedWM = _G.WorldMapFrame
    local savedMM = _G.Minimap
    local savedPrint = CR.Print
    local savedMarkDirty = eb.MarkDirty
    local savedDispatch = eb.DispatchPlan
    local savedRqtUpdate = rqt.OnPlanUpdated
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedVBFrame = vb.frame
    local savedDRFrame = dr.frame
    local savedShowBagMarkers = CR.Config:Get("showAHBagMarkers")
    local savedBaganatorReg = vr._baganatorRegistered
    local savedBaganatorCB = vr._baganatorCallbacks
    local savedTooltipHooked = vr._tooltipHooked
    local savedLastAHSum = vr._lastAHSummary
    local savedDetour, savedAHDetour = vr._userRequestedDetour, vr._userRequestedAHDetour
    local savedOVR = vr._serviceOverride

    CR.Config:Set("showAHBagMarkers", true)
    vr._baganatorRegistered = false
    vr._baganatorCallbacks = nil
    vr._tooltipHooked = false

    -- 1) Baganator + Blizzard default bag AH item markers + tooltip + merchant reminder
    local bagItems = {
        [0] = {
            [1] = { itemID = 77001, itemLink = "|cff1eff00|Hitem:77001::::::::60:::::::|h[Rich BoE]|h|r", stackCount = 1, quality = 2, isBound = false },
            [2] = { itemID = 77002, itemLink = "|cff9d9d9d|Hitem:77002::::::::60:::::::|h[Vendor Trash]|h|r", stackCount = 1, quality = 0, isBound = false },
        },
    }
    local itemDB = {
        [77001] = { name = "Rich BoE", q = 2, sell = 1000, cid = 4, scid = 1, bt = 2, ah = 80000 },
        [77002] = { name = "Vendor Trash", q = 0, sell = 500, cid = 15, scid = 0, bt = 0, ah = 100 },
    }
    _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerItemInfo = function(b, s) return bagItems[b] and bagItems[b][s] or nil end,
        GetContainerItemQuestInfo = function() return { isQuestItem = false } end,
    }
    _G.C_Item = {
        GetItemInfo = function(arg)
            local id = type(arg) == "number" and arg or tonumber(tostring(arg):match("item:(%d+)"))
            local row = itemDB[id]
            if not row then return nil end
            return row.name, nil, row.q, 60, 50, nil, nil, 1, nil, nil, row.sell, row.cid, row.scid, row.bt
        end,
    }
    _G.GetItemInfo = _G.C_Item.GetItemInfo
    _G.Auctionator = {
        API = {
            v1 = {
                GetAuctionPriceByItemLink = function(_, link)
                    local id = tonumber(tostring(link):match("item:(%d+)"))
                    return itemDB[id] and itemDB[id].ah or nil
                end,
                GetAuctionPriceByItemID = function(_, id)
                    return itemDB[id] and itemDB[id].ah or nil
                end,
                GetVendorPriceByItemID = function(_, id)
                    return itemDB[id] and itemDB[id].sell or nil
                end,
            },
        },
    }

    local registeredWidget = nil
    local baganatorRefreshes = 0
    _G.Baganator = {
        Constants = { RefreshReason = { ItemWidgets = "ItemWidgets" } },
        API = {
            RegisterCornerWidget = function(label, id, onUpdate, onInit, defaultPos, isFast)
                registeredWidget = { label = label, id = id, onUpdate = onUpdate, onInit = onInit, defaultPos = defaultPos, isFast = isFast }
            end,
            RequestItemButtonsRefresh = function()
                baganatorRefreshes = baganatorRefreshes + 1
            end,
        },
    }

    local function MakeMockFrame(kind, name, parent)
        local obj = { _kind = kind, _name = name, _parent = parent, _shown = true, _alpha = 1, _alphaCalls = 0, _points = {} }
        function obj:SetSize(w, h) self._w, self._h = w, h end
        function obj:EnableMouse(v) self._mouse = v end
        function obj:SetFrameLevel(l) self._level = l end
        function obj:GetFrameLevel() return self._level or 1 end
        function obj:SetAllPoints(p) self._allPoints = p end
        function obj:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function obj:ClearAllPoints() self._points = {} end
        function obj:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function obj:SetVertexColor(r, g, b, a) self._color = { r, g, b, a } end
        function obj:Show() self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown == true end
        function obj:SetAlpha(a) self._alpha = a; self._alphaCalls = self._alphaCalls + 1 end
        function obj:GetAlpha() return self._alpha end
        function obj:SetText(t) self._text = t end
        function obj:SetTextColor(r, g, b, a) self._tc = { r, g, b, a } end
        function obj:GetFont() return "Fonts\\FRIZQT__.TTF", 10, "" end
        function obj:SetFont(p, sz, fl) self._font = { p, sz, fl } end
        function obj:SetJustifyH() end
        function obj:SetJustifyV() end
        function obj:CreateTexture() return MakeMockFrame("Texture", nil, self) end
        function obj:CreateFontString() return MakeMockFrame("FontString", nil, self) end
        return obj
    end
    _G.CreateFrame = function(kind, name, parent)
        return MakeMockFrame(kind, name, parent)
    end

    -- Mock Blizzard combined bag buttons (bag 0 slot 1 & slot 2)
    local blizzBtn1 = MakeMockFrame("Button")
    blizzBtn1.GetBagID = function() return 0 end
    blizzBtn1.GetID = function() return 1 end
    local blizzBtn2 = MakeMockFrame("Button")
    blizzBtn2.GetBagID = function() return 0 end
    blizzBtn2.GetID = function() return 2 end
    _G.ContainerFrameCombinedBags = {
        IsShown = function() return true end,
        EnumerateValidItems = function()
            return ipairs({ blizzBtn1, blizzBtn2 })
        end,
    }
    _G.ContainerFrame1 = nil

    vr:RefreshBagMarkers(true)
    assertTrue(registeredWidget ~= nil and registeredWidget.id == "chronoroute_ah", "Must register Baganator corner widget 'chronoroute_ah'")
    assertEq(baganatorRefreshes, 1, "RefreshBagMarkers must request Baganator item buttons refresh")
    local wFrame = registeredWidget.onInit(blizzBtn1)
    assertTrue(wFrame ~= nil and wFrame.text._text == "AH", "Baganator widget init must create compact 'AH' badge")
    assertEq(registeredWidget.onUpdate(wFrame, {
        itemID = 77001, itemLink = bagItems[0][1].itemLink, stackCount = 1, quality = 2, isBound = false,
        itemLocation = { GetBagAndSlot = function() return 0, 1 end },
    }), true, "Baganator onUpdate must return true for AH-worthy bag slot 0:1")
    assertEq(registeredWidget.onUpdate(wFrame, {
        itemID = 77002, itemLink = bagItems[0][2].itemLink, stackCount = 1, quality = 0, isBound = false,
        itemLocation = { GetBagAndSlot = function() return 0, 2 end },
    }), false, "Baganator onUpdate must return false for cheap vendor trash slot 0:2")

    local badge1 = vr:GetBlizzBadgeForTest(blizzBtn1)
    local badge2 = vr:GetBlizzBadgeForTest(blizzBtn2)
    assertTrue(badge1 ~= nil and badge1._alpha == 1, "Blizzard slot 0:1 AH item must show alpha=1 badge")
    assertEq(badge2, nil, "Blizzard slot 0:2 non-AH item must not allocate unnecessary badge")
    assertEq(blizzBtn1.crBadge, nil, "Blizzard bag button must never be mutated (taint-free)")
    local prevAlphaCalls = badge1._alphaCalls
    vr:RefreshBlizzardBagMarkers()
    assertEq(badge1._alphaCalls, prevAlphaCalls, "Repeat Blizzard bag refresh with unchanged state must not churn SetAlpha")
    -- Moving AH item out fades existing badge cleanly with SetAlpha(0)
    bagItems[0][1] = bagItems[0][2]
    vr:RefreshBagMarkers(true)
    assertEq(badge1._alpha, 0, "Cleared AH slot must fade Blizzard badge via SetAlpha(0)")
    -- Restore slot 1 for tooltip & merchant tests
    bagItems[0][1] = { itemID = 77001, itemLink = "|cff1eff00|Hitem:77001::::::::60:::::::|h[Rich BoE]|h|r", stackCount = 1, quality = 2, isBound = false }
    vr:RefreshBagMarkers(true)

    -- Tooltip AH warning & Merchant-open chat reminder
    local ttLines = {}
    _G.TooltipDataProcessor = nil
    _G.GameTooltip = {
        HookScript = function(selfGT, ev, fn)
            if ev == "OnTooltipSetItem" then selfGT._onItem = fn end
        end,
        GetItem = function() return "Rich BoE", bagItems[0][1].itemLink end,
        AddLine = function(_, line) ttLines[#ttLines + 1] = line end,
    }
    vr._tooltipHooked = false
    vr:InstallTooltipHook()
    assertTrue(_G.GameTooltip._onItem ~= nil, "InstallTooltipHook must attach to GameTooltip OnTooltipSetItem")
    _G.GameTooltip:_onItem()
    assertTrue(#ttLines >= 1 and ttLines[1]:find("Save for AH", 1, true) ~= nil, "Tooltip must warn 'ChronoRoute: Save for AH' for profitable items")

    local prints = {}
    CR.Print = function(_, msg) prints[#prints + 1] = msg end
    _G.C_MerchantFrame = nil
    vr:OnMerchantShow()
    local sawReminder = false
    for _, p in ipairs(prints) do
        if p:find("AH Reminder:", 1, true) and p:find("marked [AH]", 1, true) then
            sawReminder = true
        end
    end
    assertTrue(sawReminder, "OnMerchantShow must remind user about [AH] marked items")

    -- 2) Zero-stutter detour click fast-path (0 MarkDirty solves & 0 Blizzard watch syncs)
    local dirtyCount, watchSyncCount, dispatchedSkipFlag = 0, 0, nil
    eb.MarkDirty = function() dirtyCount = dirtyCount + 1 end
    rqt.OnPlanUpdated = function() watchSyncCount = watchSyncCount + 1 end
    eb.DispatchPlan = function(_, p, s, opts)
        CR.currentPlan = p
        dispatchedSkipFlag = opts and opts.skipWatchSync or false
    end
    vr._serviceOverride = {
        { faction = "A", mapID = 1453, mapName = "Stormwind City", name = "Aldric Moore", npcID = 1285, service = "repair", x = 56.6, y = 61.5 },
    }
    CR.lastSnapshot = {
        flavor = "forever", faction = "Alliance",
        position = { uiMapID = 1453, instanceID = 0, x = 57.0, y = 62.0, mapX = 57.0, mapY = 62.0, coordSpace = "map" },
        freeBagSlots = 8, trashCount = 2, hasTrash = true, lowestDurability = 75, damagedSlots = 2, hasDamagedGear = true,
        ahSummary = vr._lastAHSummary,
    }
    CR.currentPlan = {
        orderedNodes = { { id = "obj:101:1", kind = "objective", questID = 101, locations = { CR.lastSnapshot.position } } },
        graph = { quests = {} },
    }
    vr:RequestVendorDetour()
    assertEq(dirtyCount, 0, "Clicking Repair & Sell must NOT trigger full MarkDirty route re-solve")
    assertEq(dispatchedSkipFlag, true, "Detour fast-path must pass skipWatchSync=true to avoid Blizzard watch thrash")
    assertEq(watchSyncCount, 0, "Detour fast-path DispatchPlan must skip RouteQuestTracker watch sync")
    assertEq(CR.currentPlan.orderedNodes[1].kind, "vendor", "Detour fast-path must immediately inject vendor Step #1")
    vr:CancelVendorDetour()
    assertEq(dirtyCount, 0, "Canceling vendor detour must NOT trigger full route re-solve")
    assertEq(CR.currentPlan.orderedNodes[1].id, "obj:101:1", "Canceling detour must immediately restore Step #1 quest")

    -- 3) VendorAlertBar & DungeonRecommendBar render-signature caching + MapLines PrewarmPools & _crHidden
    local function CountedMockText()
        local t = { _calls = 0 }
        function t:SetText(v) self._text = v; self._calls = self._calls + 1 end
        return t
    end
    local function CountedMockRow()
        local r = { titleTxt = CountedMockText(), infoTxt = CountedMockText(), _shown = false, _ptCalls = 0 }
        function r:Show() self._shown = true end
        function r:Hide() self._shown = false end
        function r:IsShown() return self._shown end
        function r:ClearAllPoints() self._ptCalls = self._ptCalls + 1 end
        function r:SetPoint() self._ptCalls = self._ptCalls + 1 end
        return r
    end
    local vRowC, aRowC = CountedMockRow(), CountedMockRow()
    local vbCacheMock = {
        _w = 240, _h = 56, _shown = false, _ptCalls = 0, _hideCalls = 0, _showCalls = 0,
        SetWidth = function(s, w) s._w = w end, GetWidth = function(s) return s._w end,
        SetHeight = function(s, h) s._h = h end, GetHeight = function(s) return s._h end,
        ClearAllPoints = function(s) s._ptCalls = s._ptCalls + 1 end,
        SetPoint = function(s) s._ptCalls = s._ptCalls + 1 end,
        Show = function(s) s._shown = true; s._showCalls = s._showCalls + 1 end,
        Hide = function(s) s._shown = false; s._hideCalls = s._hideCalls + 1 end,
        IsShown = function(s) return s._shown end,
        header = { SetWidth = function() end, Text = CountedMockText() },
        body = {}, vendorBtn = vRowC, button = vRowC, ahBtn = aRowC,
    }
    local anchorC = { GetWidth = function() return 264 end }
    vb.frame = vbCacheMock
    vb._lastFrame = nil
    vb:Refresh(anchorC, CR.lastSnapshot, CR.currentPlan, 264)
    local pt1, txt1 = vbCacheMock._ptCalls, vRowC.titleTxt._calls
    vb:Refresh(anchorC, CR.lastSnapshot, CR.currentPlan, 264)
    assertEq(vbCacheMock._ptCalls, pt1, "Identical VendorAlertBar refresh must skip ClearAllPoints/SetPoint")
    assertEq(vRowC.titleTxt._calls, txt1, "Identical VendorAlertBar refresh must skip redundant SetText")

    local drRow = CountedMockRow()
    local drCacheMock = {
        _w = 240, _h = 62, _shown = false, _ptCalls = 0,
        SetWidth = function(s, w) s._w = w end, GetWidth = function(s) return s._w end,
        SetHeight = function(s, h) s._h = h end, GetHeight = function(s) return s._h end,
        ClearAllPoints = function(s) s._ptCalls = s._ptCalls + 1 end,
        SetPoint = function(s) s._ptCalls = s._ptCalls + 1 end,
        Show = function(s) s._shown = true end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        header = { SetWidth = function() end },
        button = drRow,
    }
    dr.frame = drCacheMock
    dr._lastFrame = nil
    local savedGetRec = dr.GetRecommendedDungeon
    dr.GetRecommendedDungeon = function()
        return { name = "The Deadmines", minLevel = 17, maxLevel = 24, activeCount = 3, missingCount = 2 }
    end
    dr:Refresh(anchorC, CR.lastSnapshot, CR.currentPlan.graph, 264)
    local dPt1, dTxt1 = drCacheMock._ptCalls, drRow.titleTxt._calls
    dr:Refresh(anchorC, CR.lastSnapshot, CR.currentPlan.graph, 264)
    assertEq(drCacheMock._ptCalls, dPt1, "Identical DungeonRecommendBar refresh must skip ClearAllPoints/SetPoint")
    assertEq(drRow.titleTxt._calls, dTxt1, "Identical DungeonRecommendBar refresh must skip SetText")
    dr.GetRecommendedDungeon = savedGetRec

    -- MapLines PrewarmPools & _crHidden HidePool short-circuit
    local savedWP, savedWAP, savedWFP = ml.worldPool, ml.worldAreaPool, ml.worldFillPool
    local savedMP, savedMAP, savedMFP = ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool
    local savedPrewarmed = ml._poolsPrewarmed
    ml.worldPool, ml.worldAreaPool, ml.worldFillPool = {}, {}, {}
    ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool = {}, {}, {}
    ml._poolsPrewarmed = false
    local mockCanvas = MakeMockFrame("Frame", "MockWMCanvas")
    mockCanvas.CreateLine = function() return MakeMockFrame("Line", nil, mockCanvas) end
    local mockMM = MakeMockFrame("Frame", "MockMM")
    mockMM.CreateLine = function() return MakeMockFrame("Line", nil, mockMM) end
    _G.WorldMapFrame = { ScrollContainer = mockCanvas, GetCanvas = function() return mockCanvas end }
    _G.Minimap = mockMM
    ml:PrewarmPools({ worldLines = 4, worldAreas = 3, worldFills = 5, minimapLines = 4, minimapAreas = 2, minimapFills = 3 })
    assertEq(#ml.worldPool, 4, "PrewarmPools must pre-allocate world line pool")
    assertEq(#ml.worldFillPool, 5, "PrewarmPools must pre-allocate world fill pool")
    assertEq(#ml.minimapFillPool, 3, "PrewarmPools must pre-allocate minimap fill pool")
    assertEq(ml.worldFillPool[1]._crHidden, true, "Prewarmed pool textures must start marked hidden")
    local hideSpyCount = 0
    ml.worldFillPool[1].Hide = function(s) hideSpyCount = hideSpyCount + 1; s._shown = false end
    ml:HidePool(ml.worldFillPool)
    assertEq(hideSpyCount, 0, "HidePool must short-circuit already-hidden textures via _crHidden")

    ml.worldPool, ml.worldAreaPool, ml.worldFillPool = savedWP, savedWAP, savedWFP
    ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool = savedMP, savedMAP, savedMFP
    ml._poolsPrewarmed = savedPrewarmed

    -- 4) RouteQuestTracker bold text styling on highlighted active quests & clean restore
    local function MakeFontStringMock(path, size, flags, r, g, b)
        local fs = { _path = path, _size = size, _flags = flags, _r = r, _g = g, _b = b, _a = 1, _sx = 1, _sy = -1 }
        function fs:GetFont() return self._path, self._size, self._flags end
        function fs:SetFont(p, sz, fl) self._path, self._size, self._flags = p, sz, fl end
        function fs:GetTextColor() return self._r, self._g, self._b, self._a end
        function fs:SetTextColor(cr, cg, cb, ca) self._r, self._g, self._b, self._a = cr, cg, cb, ca end
        function fs:GetShadowOffset() return self._sx, self._sy end
        function fs:SetShadowOffset(x, y) self._sx, self._sy = x, y end
        function fs:GetShadowColor() return 0, 0, 0, 0.7 end
        function fs:SetShadowColor() end
        return fs
    end
    local hdrFS = MakeFontStringMock("Fonts\\FRIZQT__.TTF", 12, "", 0.85, 0.70, 0.0)
    local lineFS = MakeFontStringMock("Fonts\\FRIZQT__.TTF", 11, "", 0.80, 0.80, 0.80)
    local boldBlock = {
        _shown = true,
        HeaderText = hdrFS,
        lines = { { Text = lineFS } },
        IsShown = function(s) return s._shown end,
        CreateTexture = function() return MakeMockFrame("Texture") end,
    }
    local p61 = { orderedNodes = { { id = "obj:61001:1", kind = "objective", questID = 61001 } } }
    local s61 = { activeQuests = { [61001] = { questID = 61001, objectives = {} } } }
    local savedLastArea = CR.lastAreaRes
    CR.lastAreaRes = nil
    rqt:UpdateActiveHighlights(p61, s61, {
        GetExistingBlock = function(_, qID) return qID == 61001 and boldBlock or nil end,
    })
    assertEq(hdrFS._size, 13, "Highlighted quest header text must scale up (12 -> 13)")
    assertTrue(hdrFS._flags:find("OUTLINE", 1, true) ~= nil, "Highlighted quest header text must add OUTLINE bold weight")
    assertTrue(hdrFS._r >= 0.99 and hdrFS._g >= 0.88, "Highlighted quest header text must shift to bright gold")
    assertTrue(lineFS._flags:find("OUTLINE", 1, true) ~= nil, "Highlighted quest objective line text must add OUTLINE bold weight")
    assertEq(hdrFS.crFont, nil, "Blizzard FontString must remain completely unmodified (taint-free)")

    rqt:UpdateActiveHighlights({ orderedNodes = {} }, s61, {
        GetExistingBlock = function() return boldBlock end,
    })
    assertEq(hdrFS._size, 12, "Unhighlighting must restore exact original quest header font size")
    assertEq(hdrFS._flags, "", "Unhighlighting must restore exact original quest header font flags")
    assertEq(hdrFS._r, 0.85, "Unhighlighting must restore exact original header text color")
    assertEq(lineFS._flags, "", "Unhighlighting must restore exact original objective font flags")

    -- Restore all saved state
    CR.lastAreaRes = savedLastArea
    _G.Auctionator = savedAuc
    _G.Baganator = savedBag
    _G.C_Container = savedContainer
    _G.C_Item = savedItem
    _G.GetItemInfo = savedGetInfo
    _G.GetContainerNumSlots = savedNumSlots
    _G.CreateFrame = savedCF
    _G.ContainerFrameCombinedBags = savedCombined
    _G.ContainerFrame1 = savedCF1
    _G.ContainerFrame1Item1 = savedCF1Item1
    _G.ContainerFrame1Item2 = savedCF1Item2
    _G.GameTooltip = savedGT
    _G.TooltipDataProcessor = savedTDP
    _G.Enum = savedEnum
    _G.WorldMapFrame = savedWM
    _G.Minimap = savedMM
    CR.Print = savedPrint
    eb.MarkDirty = savedMarkDirty
    eb.DispatchPlan = savedDispatch
    rqt.OnPlanUpdated = savedRqtUpdate
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    vb.frame, vb._lastFrame = savedVBFrame, nil
    dr.frame, dr._lastFrame = savedDRFrame, nil
    CR.Config:Set("showAHBagMarkers", savedShowBagMarkers)
    vr._baganatorRegistered = savedBaganatorReg
    vr._baganatorCallbacks = savedBaganatorCB
    vr._tooltipHooked = savedTooltipHooked
    vr._lastAHSummary = savedLastAHSum
    vr._userRequestedDetour, vr._userRequestedAHDetour = savedDetour, savedAHDetour
    vr._serviceOverride = savedOVR
end

print("[Test 62] Live dynamic multi-spawn & co-progress overlapping-area grouping (Silithus Deadly Desert Venom + Stepping Up Security)")
do
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local guidance = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    local savedPlan, savedSnap = CR.currentPlan, CR.lastSnapshot
    local savedAreaRes = CR.lastAreaRes
    local savedSpawnOvr = guidance._spawnQueryOverride
    local savedQMapOvr = guidance._questieMapOverride
    local savedInTravel = ml.isTravelPhase
    local savedOverlapPlan, savedOverlapSig = eb._lastOverlapPlan, eb._lastOverlapGroupSig
    local savedRecentProg = eb._recentActiveProgress
    local savedTDRefresh = td.Refresh
    local savedRqtUpdate = rqt.UpdateActiveHighlights
    local savedArrUpdate = arr.UpdateLabels
    local savedGetPos = cap.GetPosition
    local savedGetActive = qapi.GetActiveQuests

    ml.isTravelPhase = false
    eb._recentActiveProgress = {}

    local eastPos = { uiMapID = 1451, instanceID = 1, x = 56.0, y = 28.5, mapX = 56.0, mapY = 28.5, coordSpace = "map" }
    local westPos = { uiMapID = 1451, instanceID = 1, x = 31.7, y = 34.8, mapX = 31.7, mapY = 34.8, coordSpace = "map" }

    -- Quests 8277 (Deadly Desert Venom) and 8281 (Stepping Up Security): far centroids (~1100y apart)
    -- but western spawns overlap at (31.7, 34.8) / (31.5, 35.0)
    local g62 = qg:New():BuildFromRecords({
        [8277] = {
            questID = 8277, name = "Deadly Desert Venom", questLevel = 55, minLevel = 54,
            objectives = {
                { index = 1, kind = "loot", text = "2/8 Stonelash Scorpid Stinger", itemID = 20373, itemCount = 8,
                  locations = { { uiMapID = 1451, instanceID = 1, x = 55.97, y = 28.67, mapX = 55.97, mapY = 28.67, coordSpace = "map", npcID = 11735 } } },
                { index = 2, kind = "loot", text = "5/8 Sand Skitterer Fang", itemID = 20376, itemCount = 8,
                  locations = { { uiMapID = 1451, instanceID = 1, x = 55.50, y = 28.07, mapX = 55.50, mapY = 28.07, coordSpace = "map", npcID = 11738 } } },
            },
        },
        [8281] = {
            questID = 8281, name = "Stepping Up Security", questLevel = 57, minLevel = 54,
            objectives = {
                { index = 1, kind = "kill", text = "1/20 Dredge Crusher slain",
                  locations = { { uiMapID = 1451, instanceID = 1, x = 39.14, y = 51.33, mapX = 39.14, mapY = 51.33, coordSpace = "map", npcID = 11741 } } },
            },
        },
    })
    local node8277 = {
        id = "obj:8277:1", kind = "objective", questID = 8277, objectiveIndices = { 1, 2 },
        locations = g62.quests[8277].objectives[1].locations,
    }
    local node8281 = g62.nodes["obj:8281:1"]
    local plan62 = { mode = "auto", preset = "leveling", graph = g62, orderedNodes = { node8277, node8281 } }
    local active62 = {
        [8277] = { questID = 8277, isComplete = false, objectives = {
            { text = "2/8 Stonelash Scorpid Stinger", numFulfilled = 2, numRequired = 8, finished = false },
            { text = "5/8 Sand Skitterer Fang", numFulfilled = 5, numRequired = 8, finished = false },
        } },
        [8281] = { questID = 8281, isComplete = false, objectives = {
            { text = "1/20 Dredge Crusher slain", numFulfilled = 1, numRequired = 20, finished = false },
        } },
    }
    local snap62 = { position = eastPos, activeQuests = active62 }

    guidance._questieMapOverride = function() return {} end
    guidance._spawnQueryOverride = function(entityID)
        if entityID == 11735 or entityID == 11738 then
            return { [1451] = { { 55.8, 28.4 }, { 31.7, 34.8 } } }
        elseif entityID == 11741 then
            return { [1451] = { { 39.1, 51.3 }, { 31.5, 35.0 } } }
        end
        return {}
    end

    -- 1) Standing at east Silithus (56.0, 28.5): only 8277 is local -> NOT grouped
    assertEq(td:CollectOverlappingAreaQuests(plan62, snap62, nil), nil, "East spawns alone must NOT group distant Stepping Up Security")

    -- Spy UI sync calls
    local tdRefreshCalls, rqtCalls, arrowTitle, hlSets = 0, 0, nil, nil
    td.Refresh = function() tdRefreshCalls = tdRefreshCalls + 1 end
    rqt.UpdateActiveHighlights = function(selfRqt, p, s)
        rqtCalls = rqtCalls + 1
        hlSets = selfRqt:ComputeActiveHighlightSet(p, s)
    end
    local savedArrTarget = arr.target
    arr.target = { pos = eastPos }
    arr.UpdateLabels = function(_, t) arrowTitle = t end

    -- Seed initial overlap state at east
    CR.currentPlan, CR.lastSnapshot = plan62, snap62
    eb._lastOverlapPlan = plan62
    eb._lastOverlapGroupSig = "8277"

    -- 2) Player rides west to (31.7, 34.8): live spawn overlap dynamically groups 8277 + 8281!
    local changedWest = eb:SyncLiveAreaOverlap(westPos)
    assertEq(changedWest, true, "Moving into western overlapping spawns must trigger live overlap group transition")
    assertEq(tdRefreshCalls, 1, "Dynamic group transition must refresh TrackerDock")
    assertEq(rqtCalls, 1, "Dynamic group transition must update Tracker highlight + bold")
    assertTrue(hlSets and hlSets[8277] and hlSets[8281], "Both 8277 and 8281 must highlight together in western overlap")
    assertEq(arrowTitle, "Area Objectives (2 quests)", "Arrow title must dynamically collapse into 2-quest Area Objectives")

    -- Repeat at west without changing set -> zero redundant refreshes
    assertEq(eb:SyncLiveAreaOverlap(westPos), false, "Steady overlap at west must not re-fire TrackerDock refresh")
    assertEq(tdRefreshCalls, 1, "Steady overlap must keep TrackerDock refresh count at 1")

    -- 3) Moving back east (56.0, 28.5) dynamically ungroups back to 8277 only
    local changedEast = eb:SyncLiveAreaOverlap(eastPos)
    assertEq(changedEast, true, "Moving away from overlap back east must ungroup dynamically")
    assertTrue(hlSets and hlSets[8277] and not hlSets[8281], "Returning east must unhighlight 8281")

    -- 4) Live co-progress proof: even if QuestieDB has ZERO spawns for 8281, killing a Dredge Crusher at (31.7, 34.8) groups 8281!
    guidance._spawnQueryOverride = function(entityID)
        if entityID == 11735 or entityID == 11738 then
            return { [1451] = { { 55.8, 28.4 }, { 31.7, 34.8 } } }
        end
        return {}
    end
    guidance:InvalidateCache()
    snap62.position = westPos
    eb._recentActiveProgress = {}
    eb._lastOverlapPlan = plan62
    eb._lastOverlapGroupSig = "8277"
    cap.GetPosition = function() return westPos end
    qapi.GetActiveQuests = function()
        return {
            [8277] = { questID = 8277, isComplete = false, objectives = {
                { text = "2/8 Stonelash Scorpid Stinger", numFulfilled = 2, numRequired = 8, finished = false },
                { text = "5/8 Sand Skitterer Fang", numFulfilled = 5, numRequired = 8, finished = false },
            } },
            [8281] = { questID = 8281, isComplete = false, objectives = {
                { text = "2/20 Dredge Crusher slain", numFulfilled = 2, numRequired = 20, finished = false },
            } },
        }
    end
    local prevRqtCalls = rqtCalls
    local resProg = eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE")
    assertEq(resProg, "objective_progress", "Killing secondary Dredge Crusher must stay on zero-solve objective_progress path")
    assertTrue(rqtCalls > prevRqtCalls, "Progressing 8281 nearby must dynamically promote 8281 into active highlight group")
    assertTrue(hlSets and hlSets[8277] and hlSets[8281], "Co-progress fallback must group & highlight 8281 alongside 8277")

    -- Restore
    arr.target = savedArrTarget
    CR.currentPlan, CR.lastSnapshot = savedPlan, savedSnap
    CR.lastAreaRes = savedAreaRes
    guidance._spawnQueryOverride = savedSpawnOvr
    guidance._questieMapOverride = savedQMapOvr
    guidance:InvalidateCache()
    ml.isTravelPhase = savedInTravel
    eb._lastOverlapPlan, eb._lastOverlapGroupSig = savedOverlapPlan, savedOverlapSig
    eb._recentActiveProgress = savedRecentProg
    td.Refresh = savedTDRefresh
    rqt.UpdateActiveHighlights = savedRqtUpdate
    arr.UpdateLabels = savedArrUpdate
    cap.GetPosition = savedGetPos
    qapi.GetActiveQuests = savedGetActive
end

print("[Test 63] Native-FPS Crazy Arrow animation, zero camera-turn lag & zero-churn frame caching")
do
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    assertEq(arr.UPDATE_INTERVAL, 0, "Arrow UPDATE_INTERVAL must be 0 for native client frame rate")
    assertTrue(arr.SMOOTH_TAU_SMALL < 0.20, "Small-angle smoothing tau must be snappy (<0.20s)")
    assertTrue(arr.CELL_HYSTERESIS_RATIO < 0.60, "Sprite cell hysteresis must be crisp (<0.60)")

    local savedFrame = arr.frame
    local savedTarget = arr.target
    local savedUnitPos = _G.UnitPosition
    local savedFacing = _G.GetPlayerFacing
    local savedGT = _G.GetTime

    local setTexCalls, setColorCalls, setDistCalls, showCalls = 0, 0, 0, 0
    local mockArrowTex = {
        _shown = false,
        Show = function(s) s._shown = true; showCalls = showCalls + 1 end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        SetVertexColor = function() setColorCalls = setColorCalls + 1 end,
        SetTexCoord = function() setTexCalls = setTexCalls + 1 end,
    }
    local mockFrame = {
        _shown = false,
        Show = function(s) s._shown = true; showCalls = showCalls + 1 end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        arrow = mockArrowTex,
        distText = { SetText = function() setDistCalls = setDistCalls + 1 end },
        descText = { SetText = function() end },
    }
    arr.frame = mockFrame

    local facingRad = 0
    local simNow = 100
    _G.UnitPosition = function() return 0, 0, 0, 1 end
    _G.GetPlayerFacing = function() return facingRad end
    _G.GetTime = function() return simNow end

    arr:SetTarget({
        pos = { x = 200, y = 0, instanceID = 1 },
        title = "Smooth Arrow Target",
    })
    assertEq(arr._lastCell, 0, "Initial head-on facing must select cell 0")

    -- 1) Spinning camera by 45 deg in a single 7ms frame (144 FPS) must rotate sprite IMMEDIATELY (zero facing lag)
    simNow = simNow + 0.007
    facingRad = math.pi * 0.25
    local prevTex = setTexCalls
    arr:RefreshNow(0.007, { fromTicker = true, updateDist = false, updateArea = false })
    assertTrue(setTexCalls > prevTex, "Turning camera in 7ms frame must immediately update arrow sprite cell")
    assertTrue(arr._lastCell ~= 0, "Arrow cell must immediately follow camera turn without exponential lag")

    -- 2) Repeat native-FPS frames with identical facing & distance skip redundant SetTexCoord / SetVertexColor / SetText / Show
    local c1, x1, d1, s1 = setColorCalls, setTexCalls, setDistCalls, showCalls
    simNow = simNow + 0.007
    arr:RefreshNow(0.007, { fromTicker = true, updateDist = false, updateArea = false })
    assertEq(setColorCalls, c1, "Steady 144Hz frame must skip redundant SetVertexColor")
    assertEq(setTexCalls, x1, "Steady 144Hz frame must skip redundant SetTexCoord")
    assertEq(setDistCalls, d1, "Unchanged distance frame must skip redundant distText SetText")
    assertEq(showCalls, s1, "Visible frame/texture must skip redundant Show() calls")

    -- 3) Steady world-bearing jitter remains smoothly damped on SmoothWorldBearing
    arr._smoothedBearing = 0
    local bStep = arr:SmoothWorldBearing(math.rad(10), 0.007)
    assertTrue(bStep > 0 and bStep < math.rad(1.0), "Single 7ms frame must smoothly damp world-bearing jitter")

    arr:Clear()
    arr.frame = savedFrame
    arr.target = savedTarget
    _G.UnitPosition = savedUnitPos
    _G.GetPlayerFacing = savedFacing
    _G.GetTime = savedGT
end

print("[Test 64] Gentle 1.5ms multi-frame route solving & TrackerDock circular calculating indicator")
do
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local eb = assert(CR.EventBus, "EventBus required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")

    -- 1) Gentle frame budgets & migration of legacy solverBudgetMs 5/1.5/2.0/4.0/6.5 -> 4.5
    assertEq(CR.Config.DEFAULTS.solverBudgetMs, 4.5, "Default solverBudgetMs must be 4.5ms for hiccup-free route calculation")
    assertEq(tp.BUDGET_MS, 2.75, "TerrainPathfinder BUDGET_MS must be 2.75ms")
    assertEq(tp.BRANCH_BUDGET_MS, 1.50, "TerrainPathfinder BRANCH_BUDGET_MS must be 1.50ms")
    local savedLegacyDB = _G.ChronoRouteDB
    _G.ChronoRouteDB = { solverBudgetMs = 5 }
    CR.Config:Init()
    assertEq(CR.Config:Get("solverBudgetMs"), 4.5, "Config:Init must migrate legacy solverBudgetMs=5 to 4.5ms")
    assertEq(_G.ChronoRouteDB._migratedSmoothSolverBudget, true, "Migration flag must be recorded")
    _G.ChronoRouteDB = { solverBudgetMs = 1.5, _migratedSmoothSolverBudget = true }
    CR.Config:Init()
    assertEq(CR.Config:Get("solverBudgetMs"), 4.5, "Config:Init must migrate solverBudgetMs=1.5 to 4.5ms")
    assertEq(_G.ChronoRouteDB._migratedSmartRouterBudgetV2, true, "V2 smart router budget migration flag must be recorded")
    _G.ChronoRouteDB = { solverBudgetMs = 2.0, _migratedSmoothSolverBudget = true, _migratedSmartRouterBudgetV2 = true }
    CR.Config:Init()
    assertEq(CR.Config:Get("solverBudgetMs"), 4.5, "Config:Init must migrate solverBudgetMs=2.0 to 4.5ms")
    assertEq(_G.ChronoRouteDB._migratedSolverBudgetV3, true, "V3 solver budget migration flag must be recorded")
    _G.ChronoRouteDB = { solverBudgetMs = 4.0, _migratedSmoothSolverBudget = true, _migratedSmartRouterBudgetV2 = true, _migratedSolverBudgetV3 = true }
    CR.Config:Init()
    assertEq(CR.Config:Get("solverBudgetMs"), 4.5, "Config:Init must migrate solverBudgetMs=4.0 to 4.5ms")
    assertEq(_G.ChronoRouteDB._migratedSolverBudgetV4, true, "V4 solver budget migration flag must be recorded")
    assertEq(_G.ChronoRouteDB._migratedSolverBudgetV5, true, "V5 solver budget migration flag must be recorded")
    _G.ChronoRouteDB = { solverBudgetMs = 6.5, _migratedSmoothSolverBudget = true, _migratedSmartRouterBudgetV2 = true, _migratedSolverBudgetV3 = true, _migratedSolverBudgetV4 = true }
    CR.Config:Init()
    assertEq(CR.Config:Get("solverBudgetMs"), 4.5, "Config:Init must migrate 6.5ms to 4.5ms under V5")
    _G.ChronoRouteDB = savedLegacyDB
    CR.Config:Init()

    -- 2) RouteSolver:CreateSolveJob reports monotonic progress (0 -> intermediate -> 1.0) across yields
    local p64 = { uiMapID = 1448, instanceID = 1, x = 50.0, y = 50.0, mapX = 50.0, mapY = 50.0, coordSpace = "map" }
    local g64 = qg:New():BuildFromRecords({
        [99641] = { questID = 99641, name = "Alpha Quest", minLevel = 50, questLevel = 52,
            starters = { { uiMapID = 1448, instanceID = 1, x = 51, y = 50, mapX = 51, mapY = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 51, y = 50, mapX = 51, mapY = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 52, y = 51, mapX = 52, mapY = 51, coordSpace = "map" } } } } },
        [99642] = { questID = 99642, name = "Beta Quest", minLevel = 50, questLevel = 52,
            starters = { { uiMapID = 1448, instanceID = 1, x = 53, y = 50, mapX = 53, mapY = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 53, y = 50, mapX = 53, mapY = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 54, y = 51, mapX = 54, mapY = 51, coordSpace = "map" } } } } },
        [99643] = { questID = 99643, name = "Gamma Quest", minLevel = 50, questLevel = 52,
            starters = { { uiMapID = 1448, instanceID = 1, x = 55, y = 50, mapX = 55, mapY = 50, coordSpace = "map" } },
            finishers = { { uiMapID = 1448, instanceID = 1, x = 55, y = 50, mapX = 55, mapY = 50, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1448, instanceID = 1, x = 56, y = 51, mapX = 56, mapY = 51, coordSpace = "map" } } } } },
    })
    local snap64 = { flavor = "forever", faction = "Alliance", level = 52, position = p64, activeQuests = {}, completedQuests = {} }
    local col64 = lc:Collapse(g64, snap64, { targetSet = {} })
    local clu64 = sc:Build(col64, false)

    local savedProfStop = _G.debugprofilestop
    local fakeProfMs = 0
    _G.debugprofilestop = function()
        fakeProfMs = fakeProfMs + 2.0
        return fakeProfMs
    end
    local job = rs:CreateSolveJob(col64, clu64, snap64, { mode = "auto", autoPreset = "leveling", solverBudgetMs = 1.5 }, oracle)
    assertEq(job.progress, 0, "Fresh solve job must start at progress=0")
    local progSteps, safety = {}, 0
    while job.status == "running" and safety < 40 do
        safety = safety + 1
        job:Step()
        progSteps[#progSteps + 1] = job.progress
    end
    _G.debugprofilestop = savedProfStop
    assertEq(job.status, "ready", "Yielded solve job must complete cleanly")
    assertEq(job.progress, 1, "Completed solve job must reach progress=1")
    assertEq(job.stage, "done", "Completed solve job stage must be 'done'")
    assertTrue(#progSteps >= 3, "Forced 2ms slices with 1.5ms budget must yield across >=3 frames (got " .. #progSteps .. ")")
    for i = 2, #progSteps do
        assertTrue(progSteps[i] >= progSteps[i - 1], "Solver progress must be monotonically non-decreasing")
    end

    -- 3) EventBus staged MarkDirty pipeline + 4) TrackerDock circular calculating indicator (zero Relayout)
    local savedTDFrame = td.frame
    local savedTDRelayout = td.Relayout
    local savedTDSetCalc = td.SetCalculatingState
    local savedGetSnap = cap.GetCharacterSnapshot
    local savedGetGraph = eb.GetOrBuildGraph
    local savedDispatch = eb.DispatchPlan
    local savedTimer = _G.C_Timer
    local savedCF = _G.CreateFrame
    local savedUI = _G.UIParent

    local relayoutCalls = 0
    td.Relayout = function() relayoutCalls = relayoutCalls + 1 end

    local function MakeUIMock(kind, name, parent)
        local o = { _kind = kind, _name = name, _parent = parent, _shown = false, _alpha = 1, _rot = 0, _scripts = {}, _pts = {} }
        function o:SetSize(w, h) self._w, self._h = w, h end
        function o:SetHeight(h) self._h = h end
        function o:SetWidth(w) self._w = w end
        function o:EnableMouse() end
        function o:SetClampedToScreen() end
        function o:SetPoint(...) self._pts[#self._pts + 1] = { ... } end
        function o:ClearAllPoints() self._pts = {} end
        function o:SetAllPoints() end
        function o:SetBackdrop() end
        function o:SetBackdropColor() end
        function o:SetTexture(t) self._tex = t end
        function o:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function o:SetVertexColor(r, g, b, a) self._vc = { r, g, b, a } end
        function o:SetBlendMode(m) self._bm = m end
        function o:SetAlpha(a) self._alpha = a end
        function o:GetAlpha() return self._alpha end
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:IsShown() return self._shown end
        function o:SetShown(v) self._shown = (v == true) end
        function o:SetText(t) self._text = t end
        function o:SetTextColor() end
        function o:SetJustifyH() end
        function o:SetWordWrap() end
        function o:GetStringHeight() return 14 end
        function o:SetRotation(r) self._rot = r end
        function o:SetHideCountdownNumbers() end
        function o:SetDrawBling() end
        function o:SetDrawEdge() end
        function o:SetDrawSwipe() end
        function o:SetReverse() end
        function o:SetSwipeTexture() end
        function o:SetSwipeColor() end
        function o:SetCooldown(start, dur) self._cdStart, self._cdDur = start, dur; self._cdCalls = (self._cdCalls or 0) + 1 end
        function o:Pause() self._paused = true end
        function o:SetScript(ev, fn) self._scripts[ev] = fn end
        function o:CreateTexture() return MakeUIMock("Texture", nil, self) end
        function o:CreateFontString() return MakeUIMock("FontString", nil, self) end
        function o:GetNormalTexture() return MakeUIMock("Texture", nil, self) end
        return o
    end
    _G.UIParent = MakeUIMock("Frame", "UIParent")
    _G.CreateFrame = function(kind, name, parent) return MakeUIMock(kind, name, parent) end
    td.frame = nil
    td._calcActive = false
    td._calcAnchorReturnShown = nil
    local dockF = td:EnsureFrame()
    assertTrue(dockF.calcFrame ~= nil and dockF.calcFrame.cooldown ~= nil and dockF.calcFrame.spinner ~= nil,
        "TrackerDock must pre-allocate calcFrame with cooldown ring and spinner")
    assertEq(dockF.calcFrame._alpha, 0, "calcFrame must start hidden with alpha=0")

    local calcEvents = {}
    local origSetCalc = td.SetCalculatingState
    td.SetCalculatingState = function(selfTD, active, progress, stage)
        calcEvents[#calcEvents + 1] = { active = active, progress = progress, stage = stage }
        origSetCalc(selfTD, active, progress, stage)
    end

    local scheduledQueue = {}
    _G.C_Timer = {
        After = function(_, fn) scheduledQueue[#scheduledQueue + 1] = fn end,
    }
    cap.GetCharacterSnapshot = function() return snap64 end
    eb.GetOrBuildGraph = function() return g64 end
    local dispatchedCount = 0
    eb.DispatchPlan = function(_, p) dispatchedCount = dispatchedCount + 1; CR.currentPlan = p end

    eb.dirty = nil
    eb.timerPending = nil
    eb.activeJob = nil
    eb:MarkDirty("test64_paced", true)

    local drainedFrames = 0
    local maxActiveFrac = 0
    local sawSpinnerOnUpdate = false
    while #scheduledQueue > 0 and drainedFrames < 30 do
        drainedFrames = drainedFrames + 1
        local fn = table.remove(scheduledQueue, 1)
        fn()
        if td._calcActive then
            if (td._calcProgress or 0) > maxActiveFrac then
                maxActiveFrac = td._calcProgress
            end
            assertEq(dockF.calcFrame._alpha, 1, "Active solve stage must show calcFrame at alpha=1")
            if dockF.calcFrame._scripts.OnUpdate then
                dockF.calcFrame._scripts.OnUpdate(dockF.calcFrame, 0.26)
                sawSpinnerOnUpdate = true
            end
        end
    end

    assertTrue(drainedFrames >= 4, "Multi-stage EventBus pipeline must spread solve work across >=4 frames (got " .. drainedFrames .. ")")
    assertEq(dispatchedCount, 1, "Paced EventBus pipeline must complete and dispatch final plan once")
    assertTrue(maxActiveFrac >= 0.34, "Progress ring must advance cleanly through solve stages")
    assertTrue(#calcEvents >= 4 and calcEvents[#calcEvents].active == false and calcEvents[#calcEvents].progress == 1.0,
        "Calculating indicator must finalize with active=false, progress=1.0")
    assertEq(dockF.calcFrame._alpha, 0, "calcFrame must fade back to alpha=0 on solve completion")
    assertEq(dockF.calcFrame._scripts.OnUpdate, nil, "calcFrame OnUpdate must detach completely when idle (zero idle CPU)")
    assertTrue(sawSpinnerOnUpdate and dockF.calcFrame.spinner._rot ~= 0, "calcFrame spinner must animate smoothly during calculation")
    assertTrue((dockF.calcFrame.cooldown._cdCalls or 0) >= 3, "Cooldown swipe ring must update progressively across stages")
    assertEq(relayoutCalls, 0, "Calculating ring animation must NEVER call TrackerDock:Relayout")

    -- Restore
    _G.debugprofilestop = savedProfStop
    _G.C_Timer = savedTimer
    _G.CreateFrame = savedCF
    _G.UIParent = savedUI
    td.frame = savedTDFrame
    td.Relayout = savedTDRelayout
    td.SetCalculatingState = savedTDSetCalc
    td._calcActive = false
    td._calcAnchorReturnShown = nil
    cap.GetCharacterSnapshot = savedGetSnap
    eb.GetOrBuildGraph = savedGetGraph
    eb.DispatchPlan = savedDispatch
    eb.dirty = nil
    eb.timerPending = nil
    eb.activeJob = nil
end

print("[Test 65] GPS-style Routes picker (by-zone XP/hr & Gold/hr), auto-resume full Auto & per-character login/reload persistence")
do
    local ro = assert(CR.Solver.RouteOptions, "RouteOptions required")
    local rp = assert(CR.UI.RoutePickerPanel, "RoutePickerPanel required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedPlan, savedSnap = CR.currentPlan, CR.lastSnapshot
    local savedTDFrame, savedRPFrame = td.frame, rp.frame
    local savedXPFrame = CR.UI.XPBuffBar and CR.UI.XPBuffBar.frame
    local savedDRFrame = CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.frame
    local savedVBFrame = CR.UI.VendorAlertBar and CR.UI.VendorAlertBar.frame
    local savedCF, savedUI = _G.CreateFrame, _G.UIParent
    local savedGetMapInfo = _G.C_Map and _G.C_Map.GetMapInfo
    local savedRewardMoney = _G.GetQuestLogRewardMoney
    local savedMarkDirty = eb.MarkDirty
    local savedGetGraph = eb.GetOrBuildGraph
    local savedGetSnap = cap.GetCharacterSnapshot
    local savedPrint = CR.Print

    _G.ChronoRouteDB = {}
    _G.ChronoRouteCharDB = {}
    CR.Config:Init()

    -- Mock C_Map zone names + live quest money reward
    if not _G.C_Map then _G.C_Map = {} end
    _G.C_Map.GetMapInfo = function(id)
        if id == 1449 then return { name = "Un'Goro Crater" } end
        if id == 1465 then return { name = "Mount Hyjal" } end
        return nil
    end
    _G.GetQuestLogRewardMoney = function(qID)
        if qID == 99651 then return 450000 end -- 45g live active quest reward in Un'Goro
        return 0
    end

    -- Player is currently standing in Mount Hyjal (1465), with closer Hyjal quests AND rich Un'Goro Crater (1449) cluster
    local hyjalPos = { uiMapID = 1465, instanceID = 1, x = 50.0, y = 50.0, mapX = 50.0, mapY = 50.0, coordSpace = "map" }
    local ungoroPos1 = { uiMapID = 1449, instanceID = 1, x = 44.0, y = 8.0, mapX = 44.0, mapY = 8.0, coordSpace = "map" }
    local ungoroPos2 = { uiMapID = 1449, instanceID = 1, x = 45.0, y = 11.0, mapX = 45.0, mapY = 11.0, coordSpace = "map" }

    local includeUngoro = true
    local function MakeTestGraph()
        local recs = {
            [99653] = {
                questID = 99653, name = "Hyjal Perimeter", minLevel = 54, questLevel = 56, rewardXP = 5600,
                starters = { { uiMapID = 1465, instanceID = 1, x = 50.5, y = 50.2, mapX = 50.5, mapY = 50.2, coordSpace = "map" } },
                finishers = { { uiMapID = 1465, instanceID = 1, x = 50.5, y = 50.2, mapX = 50.5, mapY = 50.2, coordSpace = "map" } },
                objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1465, instanceID = 1, x = 51.0, y = 51.0, mapX = 51.0, mapY = 51.0, coordSpace = "map" } } } },
            },
        }
        if includeUngoro then
            recs[99651] = {
                questID = 99651, name = "Un'Goro Dinosaur Hunt", minLevel = 50, questLevel = 54, rewardXP = 7500,
                starters = { ungoroPos1 }, finishers = { ungoroPos1 },
                objectives = { { index = 1, kind = "kill", locations = { ungoroPos2 } } },
            }
            recs[99652] = {
                questID = 99652, name = "Marshal's Refuse", minLevel = 50, questLevel = 54, rewardXP = 6800,
                starters = { ungoroPos1 }, finishers = { ungoroPos1 },
                objectives = { { index = 1, kind = "loot", itemID = 89652, itemCount = 5, locations = { ungoroPos2 } } },
            }
        end
        return qg:New():BuildFromRecords(recs)
    end

    local g65 = MakeTestGraph()
    local snap65 = {
        flavor = "forever", faction = "Alliance", level = 55, position = hyjalPos,
        activeQuests = {
            [99651] = { questID = 99651, isComplete = false, objectives = { { text = "0/10 Devilsaur slain", numFulfilled = 0, numRequired = 10, finished = false } } },
            [99653] = { questID = 99653, isComplete = false, objectives = { { text = "0/8 Cultist slain", numFulfilled = 0, numRequired = 8, finished = false } } },
        },
        completedQuests = {},
    }
    local col65 = lc:Collapse(g65, snap65, { targetSet = {} })
    local clu65 = sc:Build(col65, false)

    -- 1) RouteOptions builds by-zone choices with XP/hr, Gold/hr, travel, quest breakdown & GPS tags
    local options, meta = ro:BuildZoneOptions(snap65, g65, col65, clu65, oracle, { sortBy = "gold" })
    assertEq(#options, 2, "BuildZoneOptions must produce 1 option per questing zone (Un'Goro & Hyjal)")
    assertEq(options[1].uiMapID, 1449, "Sorting by gold must rank 45g Un'Goro Crater first")
    assertEq(options[1].zoneName, "Un'Goro Crater", "Must resolve zone name 'Un'Goro Crater'")
    assertEq(options[1].questCount, 2, "Un'Goro option must aggregate 2 zone quests")
    assertEq(options[1].activeCount, 1, "Un'Goro option must count 1 active quest")
    assertEq(options[1].pickupCount, 1, "Un'Goro option must count 1 pickup quest")
    assertTrue(options[1].xpPerHour > 0 and options[1].copperPerHour > options[2].copperPerHour,
        "Must compute positive XP/hr and higher Gold/hr for Un'Goro Crater")
    assertEq(options[1].isBestGold, true, "Un'Goro Crater must earn Best Gold/hr GPS flag")
    assertEq(options[2].uiMapID, 1465, "Second option must be Mount Hyjal")
    assertEq(options[2].isCurrentZone, true, "Mount Hyjal must be tagged as Current Zone")

    -- 2) SelectStartZone pins Un'Goro Crater (1449) first in RouteSolver even while player is in Hyjal (1465)
    local dirtyReasons = {}
    eb.MarkDirty = function(_, reason) dirtyReasons[#dirtyReasons + 1] = reason end
    CR:SelectStartZone(1449, "Un'Goro Crater")
    assertEq(dirtyReasons[#dirtyReasons], "route_picker_select", "SelectStartZone must trigger forced route_picker_select solve")
    local pzID, pzName = CR.Config:GetPreferredStartZone()
    assertEq(pzID, 1449, "preferredStartZoneID must persist as 1449")
    assertEq(pzName, "Un'Goro Crater", "preferredStartZoneName must persist as 'Un'Goro Crater'")

    eb.GetOrBuildGraph = function() return MakeTestGraph() end
    cap.GetCharacterSnapshot = function() return snap65 end
    CR.Print = function() end
    local pinnedPlan = CR:RunSolveNow({ preservePlan = false })
    assertTrue(pinnedPlan and pinnedPlan.orderedNodes and #pinnedPlan.orderedNodes > 0, "Solve with starting zone must produce plan")
    assertTrue(pinnedPlan.orderedNodes[1].questID == 99651 or pinnedPlan.orderedNodes[1].questID == 99652,
        "Starting route in Un'Goro must put an Un'Goro quest first despite standing in Hyjal")
    assertEq(pinnedPlan.preferredStartZoneID, 1449, "Plan must record active preferredStartZoneID")
    assertEq(pinnedPlan.preferredStartZoneExhausted, false, "Un'Goro must not be exhausted while quests remain")

    -- 3) Reload simulation preserves committedPlan, preferredStartZoneID, mode & autoPreset for this character
    local savedPersistedDB = _G.ChronoRouteDB
    local savedPersistedChar = _G.ChronoRouteCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.currentPlan = nil
    _G.ChronoRouteDB = savedPersistedDB
    _G.ChronoRouteCharDB = savedPersistedChar
    CR.Config:Init()
    local reloadZoneID, reloadZoneName = CR.Config:GetPreferredStartZone()
    assertEq(reloadZoneID, 1449, "Reloading UI must remember preferredStartZoneID in ChronoRouteCharDB")
    assertEq(reloadZoneName, "Un'Goro Crater", "Reloading UI must remember preferredStartZoneName in ChronoRouteCharDB")
    local restoredCommitted = CR.Config:GetCommittedPlan()
    assertTrue(restoredCommitted ~= nil and restoredCommitted.orderedNodes[1].questID == pinnedPlan.orderedNodes[1].questID,
        "Reloading UI must retain committed Un'Goro quest step across login/reload")
    local reloadPlan = CR:RunSolveNow({ preservePlan = true })
    assertEq(reloadPlan.orderedNodes[1].questID, pinnedPlan.orderedNodes[1].questID,
        "Reload solve with preservePlan=true must stay on exact committed Un'Goro step #1")

    -- 4) Per-character login isolation: Char B's login state stays completely separate from Char A
    local charADB = _G.ChronoRouteCharDB
    _G.ChronoRouteCharDB = {}
    CR.Config.charDb = nil
    CR.Config:Init()
    CR.Config:Set("mode", "dungeon_prep")
    CR.Config:Set("selectedDungeonID", 2557)
    assertEq(CR.Config:GetPreferredStartZone(), nil, "Fresh Character B must have independent empty preferredStartZoneID")
    -- Switch back to Char A
    _G.ChronoRouteCharDB = charADB
    CR.Config.charDb = nil
    CR.Config:Init()
    assertEq(CR.Config:Get("mode"), "auto", "Returning to Character A must remember 'auto' mode despite Char B using dungeon_prep")
    assertEq(CR.Config:GetPreferredStartZone(), 1449, "Returning to Character A must remember Un'Goro Crater route")

    -- 5) Exhausting all Un'Goro quests automatically resumes full Auto cleanly
    includeUngoro = false
    snap65.activeQuests[99651] = nil
    snap65.completedQuests[99651] = true
    snap65.completedQuests[99652] = true
    local exhaustedPlan = CR:RunSolveNow({ preservePlan = false })
    assertEq(exhaustedPlan.preferredStartZoneExhausted, true, "RouteSolver must flag preferredStartZoneExhausted when zone is done")
    assertEq(CR.Config:GetPreferredStartZone(), nil, "Exhausting chosen zone must auto-clear preferredStartZoneID & resume full Auto")
    assertEq(exhaustedPlan.orderedNodes[1].questID, 99653, "Full Auto resume must seamlessly advance to Mount Hyjal")

    -- 6) RoutePickerPanel & TrackerDock UI ('Routes' button, 'Route: <zone>' label, clickable cards)
    includeUngoro = true
    snap65.completedQuests[99651] = nil
    snap65.completedQuests[99652] = nil
    snap65.activeQuests[99651] = { questID = 99651, isComplete = false, objectives = { { text = "0/10 Devilsaur slain", numFulfilled = 0, numRequired = 10, finished = false } } }
    local function MakeMockUI(kind, name, parent)
        local o = { _kind = kind, _name = name, _parent = parent, _shown = false, _scripts = {}, _pts = {} }
        function o:SetSize(w, h) self._w, self._h = w, h end
        function o:SetHeight(h) self._h = h end
        function o:SetWidth(w) self._w = w end
        function o:SetPoint(...) self._pts[#self._pts + 1] = { ... } end
        function o:ClearAllPoints() self._pts = {} end
        function o:SetAllPoints() end
        function o:SetFrameStrata() end
        function o:SetClampedToScreen() end
        function o:SetMovable() end
        function o:EnableMouse() end
        function o:RegisterForDrag() end
        function o:RegisterForClicks() end
        function o:SetBackdrop() end
        function o:SetBackdropColor() end
        function o:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function o:SetTexture(t) self._tex = t end
        function o:SetTexCoord() end
        function o:SetVertexColor() end
        function o:SetBlendMode() end
        function o:SetFrameLevel(l) self._level = l end
        function o:GetFrameLevel() return self._level or 1 end
        function o:GetWidth() return self._w or 240 end
        function o:GetHeight() return self._h or 92 end
        function o:SetHighlightTexture() end
        function o:SetNormalTexture() end
        function o:SetPushedTexture() end
        function o:SetDisabledTexture() end
        function o:SetAlpha(a) self._alpha = a end
        function o:SetHideCountdownNumbers() end
        function o:SetDrawBling() end
        function o:SetDrawEdge() end
        function o:SetDrawSwipe() end
        function o:SetReverse() end
        function o:SetSwipeTexture() end
        function o:SetSwipeColor() end
        function o:SetText(t) self._text = t end
        function o:SetTextColor() end
        function o:SetJustifyH() end
        function o:SetWordWrap() end
        function o:GetStringHeight() return 14 end
        function o:SetEnabled(v) self._enabled = v end
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:IsShown() return self._shown end
        function o:SetShown(v) self._shown = (v == true) end
        function o:SetScript(ev, fn) self._scripts[ev] = fn end
        function o:CreateTexture() return MakeMockUI("Texture", nil, self) end
        function o:CreateFontString() return MakeMockUI("FontString", nil, self) end
        function o:GetNormalTexture() return MakeMockUI("Texture", nil, self) end
        return o
    end
    _G.UIParent = MakeMockUI("Frame", "UIParent")
    _G.CreateFrame = function(kind, name, parent, tmpl)
        local o = MakeMockUI(kind, name, parent)
        if tmpl == "ObjectiveTrackerContainerHeaderTemplate" then
            o.MinimizeButton = MakeMockUI("Button", nil, o)
            o.Text = MakeMockUI("FontString", nil, o)
        end
        return o
    end
    rp.frame = nil
    td.frame = nil

    local rFrame = rp:EnsureFrame()
    assertEq(#rFrame.rows, rp.MAX_ROWS, "RoutePickerPanel must pre-allocate reusable row pool")
    local gUI = MakeTestGraph()
    local colUI = lc:Collapse(gUI, snap65, { targetSet = {} })
    local cluUI = sc:Build(colUI, false)
    local uiOpts = rp:Refresh(snap65, gUI, colUI, cluUI)
    assertEq(#uiOpts, 2, "RoutePickerPanel:Refresh must display 2 zone options")
    assertEq(rFrame.rows[1]._shown, true, "Visible option row 1 must be shown")
    assertEq(rFrame.rows[3]._shown, false, "Unused option rows must stay hidden")

    -- Click the Un'Goro row in RoutePickerPanel -> sets starting zone & hides popup
    local clickIdx = (uiOpts[1].uiMapID == 1449) and 1 or 2
    rFrame:Show()
    rFrame.rows[clickIdx]._scripts.OnClick(rFrame.rows[clickIdx])
    assertEq(CR.Config:GetPreferredStartZone(), 1449, "Clicking RoutePicker row must select Un'Goro Crater (1449)")
    assertEq(rFrame:IsShown(), false, "Clicking RoutePicker row must close RoutePickerPanel")

    -- TrackerDock shows 'Routes' header button, 'Route: Un'Goro Crater' mode text & 'Auto' clear button
    local tdF = td:EnsureFrame()
    assertTrue(tdF.routesBtn ~= nil and tdF.routesBtn._text == "Routes", "TrackerDock header must expose 'Routes' button")
    td:Refresh({ mode = "auto", preset = "leveling", graph = gUI, orderedNodes = { gUI.nodes["obj:99651:1"] } })
    assertEq(tdF.modeText._text, "Route: Un'Goro Crater", "TrackerDock mode label must display chosen starting zone route")
    assertEq(tdF.returnBtn:IsShown(), true, "TrackerDock 'Auto' return button must show while a starting zone route is pinned")

    -- Restore globals & saved state
    _G.C_Map.GetMapInfo = savedGetMapInfo
    _G.GetQuestLogRewardMoney = savedRewardMoney
    _G.CreateFrame, _G.UIParent = savedCF, savedUI
    td.frame, rp.frame = savedTDFrame, savedRPFrame
    if CR.UI.XPBuffBar then CR.UI.XPBuffBar.frame = savedXPFrame end
    if CR.UI.DungeonRecommendBar then CR.UI.DungeonRecommendBar.frame = savedDRFrame end
    if CR.UI.VendorAlertBar then CR.UI.VendorAlertBar.frame = savedVBFrame end
    eb.MarkDirty = savedMarkDirty
    eb.GetOrBuildGraph = savedGetGraph
    cap.GetCharacterSnapshot = savedGetSnap
    CR.Print = savedPrint
    CR.currentPlan, CR.lastSnapshot = savedPlan, savedSnap
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 66] Class skill trainer routing, Moonglade teleport selection, trainer events & alert bar")
do
    local savedDB = _G.ChronoRouteDB
    local savedCharDB = _G.ChronoRouteCharDB
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedPrint = CR.Print
    local savedCF, savedUI = _G.CreateFrame, _G.UIParent
    local savedIsTradeskill = _G.IsTradeskillTrainer
    local savedGetNumServices = _G.GetNumTrainerServices
    local savedGetServiceInfo = _G.GetTrainerServiceInfo
    local savedUnitDead = _G.UnitIsDeadOrGhost
    local savedDispatch = CR.EventBus.DispatchPlan

    _G.ChronoRouteDB = {}
    _G.ChronoRouteCharDB = {}
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    CR.Print = function() end
    _G.UnitIsDeadOrGhost = function() return false end

    local ctr = assert(CR.Automation and CR.Automation.ClassTrainerRouting, "ClassTrainerRouting must load")
    local bar = assert(CR.UI and CR.UI.ClassTrainerAlertBar, "ClassTrainerAlertBar must load")
    local dr = assert(CR.Automation and CR.Automation.DeathRouting, "DeathRouting must load")
    local oracle = CR.Navigation and CR.Navigation.TravelOracle

    ctr._userRequestedDetour = false
    ctr._visitedClassTrainer = false
    ctr._knownMaxLevel = 0

    local questStep = {
        id = "obj:99661:1",
        kind = "objective",
        questID = 99661,
        locations = { { uiMapID = 1451, instanceID = 1, x = 42, y = 42, mapX = 42, mapY = 42, coordSpace = "map" } },
    }
    local snap66 = {
        flavor = "forever",
        level = 56,
        faction = "Alliance",
        classFile = "DRUID",
        position = { uiMapID = 1451, instanceID = 1, x = 49.0, y = 37.0, mapX = 49.0, mapY = 37.0, coordSpace = "map" },
        knownSpells = { [18960] = true }, -- Teleport: Moonglade
        knownFlightNodes = {},
        activeQuests = {},
        completedQuests = {},
        skills = {},
        isDeadOrGhost = false,
        isDead = false,
        isGhost = false,
    }
    local testPlan = {
        orderedNodes = { questStep },
        graph = { quests = { [99661] = { id = 99661, name = "Silithus Beetles" } } },
    }

    CR.lastSnapshot = snap66
    CR.currentPlan = testPlan

    -- 1) Lv 56 Alliance Druid in Silithus selects Loganaar in Moonglade via Teleport: Moonglade
    local node56 = ctr:EvaluateNeed(snap66, testPlan, nil, oracle)
    assertTrue(node56 ~= nil, "Lv 56 even level with nil lastTrainedLevel must recommend class trainer")
    assertEq(node56.dueLevel, 56, "Due training level must be 56")
    assertEq(node56.npcID, 12042, "Druid with Teleport: Moonglade must select Loganaar in Moonglade")
    assertEq(node56.zoneName, "Moonglade", "Trainer zone must be Moonglade")
    assertEq(node56.travelMode, "teleport_moonglade", "TravelOracle must route via Teleport: Moonglade")

    -- 2) Default 'notify' mode keeps questStep at index 1 while attaching recommendation
    ctr:InjectTrainerStep(testPlan, snap66, nil, oracle)
    assertEq(testPlan.orderedNodes[1].id, questStep.id, "Notify mode must not hijack orderedNodes[1]")
    assertTrue(testPlan.classTrainerRecommendation ~= nil and testPlan.classTrainerRecommendation.npcID == 12042,
        "Notify mode must expose classTrainerRecommendation on plan")
    assertEq(testPlan.classTrainerStepActive, nil, "Notify mode must not mark classTrainerStepActive")

    -- 3) RequestTrainerDetour uses fast-path DispatchPlan(skipWatchSync=true) and promotes trainer to index 1
    local dispatchCalls = {}
    CR.EventBus.DispatchPlan = function(_, p, s, opts)
        dispatchCalls[#dispatchCalls + 1] = { head = p.orderedNodes[1], skipWatchSync = opts and opts.skipWatchSync }
    end
    ctr:RequestTrainerDetour()
    assertEq(#dispatchCalls, 1, "RequestTrainerDetour must invoke DispatchPlan fast-path")
    assertEq(dispatchCalls[1].skipWatchSync, true, "Trainer detour fast-path must pass skipWatchSync = true")
    assertEq(testPlan.orderedNodes[1].kind, "class_trainer", "Detour must put class_trainer at orderedNodes[1]")
    assertEq(testPlan.orderedNodes[1].npcID, 12042, "Detour head must be Loganaar")
    assertEq(testPlan.classTrainerStepActive, true, "Plan must flag classTrainerStepActive")

    -- 4) Opening & closing a tradeskill trainer does NOT clear class training or detour
    _G.IsTradeskillTrainer = function() return true end
    ctr:OnTrainerShow()
    assertEq(ctr._visitedClassTrainer, false, "Tradeskill trainer must not set _visitedClassTrainer")
    ctr:OnTrainerClosed()
    assertEq(ctr:IsDetourActive(), true, "Closing tradeskill trainer must keep class trainer detour active")
    assertEq(_G.ChronoRouteCharDB.lastTrainedLevel, nil, "Tradeskill trainer must not update lastTrainedLevel")

    -- 5) Opening & closing a class trainer marks Lv 56 trained, clears detour, and restores questStep
    _G.IsTradeskillTrainer = function() return false end
    _G.GetNumTrainerServices = function() return 2 end
    _G.GetTrainerServiceInfo = function(i) return "Spell " .. i, "Rank 5", "available" end
    ctr:OnTrainerShow()
    assertEq(ctr._visitedClassTrainer, true, "Class trainer show must set _visitedClassTrainer")
    ctr:OnTrainerClosed()
    assertEq(_G.ChronoRouteCharDB.lastTrainedLevel, 56, "Closing class trainer must record lastTrainedLevel = 56")
    assertEq(ctr:IsDetourActive(), false, "Closing class trainer must clear detour flag")
    assertEq(testPlan.orderedNodes[1].id, questStep.id, "Closing class trainer must auto-resume questStep at index 1")
    assertEq(testPlan.classTrainerRecommendation, nil, "Closing class trainer must clear recommendation")

    -- 6) Odd level-up to 57 does NOT trigger; even level-up to 58 DOES trigger; DismissLevel(58) suppresses until Lv 60
    snap66.level = 57
    ctr:OnLevelUp(57)
    assertEq(ctr:EvaluateNeed(snap66, testPlan, nil, oracle), nil, "Level 57 (odd) after training Lv 56 must not trigger")
    snap66.level = 58
    ctr:OnLevelUp(58)
    local node58 = ctr:EvaluateNeed(snap66, testPlan, nil, oracle)
    assertTrue(node58 ~= nil and node58.dueLevel == 58, "Level 58 (even) must trigger dueLevel = 58")
    ctr:DismissLevel(58)
    assertEq(_G.ChronoRouteCharDB.dismissedTrainLevel, 58, "DismissLevel must record dismissedTrainLevel = 58")
    assertEq(ctr:EvaluateNeed(snap66, testPlan, nil, oracle), nil, "Dismissed Lv 58 must stay suppressed")
    snap66.level = 60
    ctr:OnLevelUp(60)
    local node60 = ctr:EvaluateNeed(snap66, testPlan, nil, oracle)
    assertTrue(node60 ~= nil and node60.dueLevel == 60, "Level 60 must override dismissed Lv 58")

    -- 7) Auto mode in vicinity (<=350y) auto-inserts; DeathRouting strips class_trainer while dead
    CR.Config:Set("classTrainerRoutingMode", "auto")
    snap66.position = { uiMapID = 1450, instanceID = 1, x = 52.0, y = 40.5, mapX = 52.0, mapY = 40.5, coordSpace = "map" }
    ctr:InjectTrainerStep(testPlan, snap66, nil, oracle)
    assertEq(testPlan.orderedNodes[1].kind, "class_trainer", "Auto mode within 350y in Moonglade must auto-insert class_trainer")
    assertEq(testPlan.orderedNodes[1].inVicinity, true, "Trainer must report inVicinity = true")
    snap66.isDeadOrGhost = true
    snap66.isDead = true
    dr:InjectDeathStep(testPlan, snap66, oracle)
    assertEq(testPlan.orderedNodes[1].kind, "dead_release", "DeathRouting must prioritize dead_release over class_trainer")
    assertNotContainsNode(testPlan.orderedNodes, node60.id, "DeathRouting must strip class_trainer while dead")
    snap66.isDeadOrGhost = false
    snap66.isDead = false

    -- 8) Retail flavor disables Classic class trainer routing
    snap66.flavor = "retail"
    assertEq(ctr:EvaluateNeed(snap66, testPlan, nil, oracle), nil, "Retail flavor must disable Classic class trainer routing")
    snap66.flavor = "forever"

    -- 9) ClassTrainerAlertBar renders, toggles detour on click, dismisses on X, and caches renderSig
    CR.Config:Set("classTrainerRoutingMode", "notify")
    _G.ChronoRouteCharDB.lastTrainedLevel = 54
    _G.ChronoRouteCharDB.dismissedTrainLevel = nil
    ctr._knownMaxLevel = 0
    snap66.level = 56
    snap66.position = { uiMapID = 1451, instanceID = 1, x = 49.0, y = 37.0, mapX = 49.0, mapY = 37.0, coordSpace = "map" }
    ctr:InjectTrainerStep(testPlan, snap66, nil, oracle)

    local function MakeBarMockUI(kind, name, parent)
        local o = { _kind = kind, _name = name, _parent = parent, _shown = false, _scripts = {}, _pts = {}, _textCalls = 0 }
        function o:SetSize(w, h) self._w, self._h = w, h end
        function o:SetHeight(h) self._h = h end
        function o:SetWidth(w) self._w = w end
        function o:SetPoint(...) self._pts[#self._pts + 1] = { ... } end
        function o:ClearAllPoints() self._pts = {} end
        function o:SetAllPoints() end
        function o:SetFrameStrata() end
        function o:SetClampedToScreen() end
        function o:SetMovable() end
        function o:EnableMouse() end
        function o:RegisterForDrag() end
        function o:RegisterForClicks() end
        function o:SetFrameLevel(l) self._level = l end
        function o:GetFrameLevel() return self._level or 1 end
        function o:GetWidth() return self._w or 240 end
        function o:GetHeight() return self._h or 62 end
        function o:SetBackdrop() end
        function o:SetBackdropColor() end
        function o:SetColorTexture() end
        function o:SetTexture() end
        function o:SetTexCoord() end
        function o:SetVertexColor() end
        function o:SetBlendMode() end
        function o:SetHighlightTexture() end
        function o:SetNormalTexture() end
        function o:SetPushedTexture() end
        function o:SetDisabledTexture() end
        function o:SetAlpha(a) self._alpha = a end
        function o:SetHideCountdownNumbers() end
        function o:SetDrawBling() end
        function o:SetDrawEdge() end
        function o:SetDrawSwipe() end
        function o:SetReverse() end
        function o:SetSwipeTexture() end
        function o:SetSwipeColor() end
        function o:SetText(t) self._text = t; self._textCalls = self._textCalls + 1 end
        function o:SetTextColor() end
        function o:SetJustifyH() end
        function o:SetWordWrap() end
        function o:GetStringHeight() return 14 end
        function o:SetEnabled(v) self._enabled = v end
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:IsShown() return self._shown end
        function o:SetShown(v) self._shown = (v == true) end
        function o:SetScript(ev, fn) self._scripts[ev] = fn end
        function o:CreateTexture() return MakeBarMockUI("Texture", nil, self) end
        function o:CreateFontString() return MakeBarMockUI("FontString", nil, self) end
        function o:GetNormalTexture() return MakeBarMockUI("Texture", nil, self) end
        return o
    end
    local savedBarFrame = bar.frame
    local savedTDFrame = CR.UI.TrackerDock and CR.UI.TrackerDock.frame
    bar.frame = nil
    if CR.UI.TrackerDock then CR.UI.TrackerDock.frame = nil end
    bar._lastFrame, bar._lastAnchor, bar._lastAnchorWidth, bar._lastVisible, bar._lastRenderSig = nil, nil, nil, nil, nil
    _G.UIParent = MakeBarMockUI("Frame", "UIParent")
    _G.CreateFrame = function(kind, name, parent, tmpl)
        local o = MakeBarMockUI(kind, name, parent)
        if tmpl == "ObjectiveTrackerContainerHeaderTemplate" then
            o.MinimizeButton = MakeBarMockUI("Button", nil, o)
            o.Text = MakeBarMockUI("FontString", nil, o)
        end
        return o
    end
    local anchor66 = MakeBarMockUI("Frame", "Anchor66", _G.UIParent)
    local h1 = bar:Refresh(anchor66, snap66, testPlan, 240)
    assertTrue(h1 > 0 and bar.frame:IsShown() == true, "ClassTrainerAlertBar must show when Lv 56 training is due")
    assertTrue(bar.frame.trainerBtn.titleTxt._text:find("Train Skills %(Lv 56%)"), "Banner title must show Lv 56 training prompt")
    local info1 = bar.frame.trainerBtn.infoTxt._text or ""
    assertTrue(info1:find("Moonglade", 1, true) ~= nil and info1:find("Teleport", 1, true) ~= nil and info1:find("Click to route", 1, true) ~= nil,
        "Banner subtitle must concisely include zone, Teleport, and Click to route")
    assertEq(info1:find("Cast Teleport: Moonglade", 1, true), nil,
        "Banner subtitle must not repeat 'Cast Teleport: Moonglade'")
    local textCallsBefore = bar.frame.trainerBtn.titleTxt._textCalls
    local h2 = bar:Refresh(anchor66, snap66, testPlan, 240)
    assertEq(h2, h1, "Repeated unchanged Refresh must return cached height")
    assertEq(bar.frame.trainerBtn.titleTxt._textCalls, textCallsBefore, "Cached renderSig must avoid redundant SetText")

    -- Click banner row -> activates detour & updates title to Routing: Loganaar
    bar.frame.trainerBtn._scripts.OnClick(bar.frame.trainerBtn)
    assertEq(ctr:IsDetourActive(), true, "Clicking ClassTrainerAlertBar must request trainer detour")
    bar:Refresh(anchor66, snap66, testPlan, 240)
    assertTrue(bar.frame.trainerBtn.titleTxt._text:find("Routing: Loganaar"), "Banner must update to Routing: Loganaar while detour active")

    -- Click close while detour active -> cancels detour
    bar.frame.closeBtn._scripts.OnClick(bar.frame.closeBtn)
    assertEq(ctr:IsDetourActive(), false, "Closing banner during detour must cancel detour")
    -- Refresh again and click close to dismiss Lv 56
    bar:Refresh(anchor66, snap66, testPlan, 240)
    bar.frame.closeBtn._scripts.OnClick(bar.frame.closeBtn)
    assertEq(_G.ChronoRouteCharDB.dismissedTrainLevel, 56, "Closing banner outside detour must dismiss Lv 56")
    assertEq(bar.frame:IsShown(), false, "Closing banner must hide frame")

    -- Restore globals & state
    bar.frame = savedBarFrame
    if CR.UI.TrackerDock then CR.UI.TrackerDock.frame = savedTDFrame end
    bar._lastFrame, bar._lastAnchor, bar._lastAnchorWidth, bar._lastVisible, bar._lastRenderSig = nil, nil, nil, nil, nil
    _G.CreateFrame, _G.UIParent = savedCF, savedUI
    _G.IsTradeskillTrainer = savedIsTradeskill
    _G.GetNumTrainerServices = savedGetNumServices
    _G.GetTrainerServiceInfo = savedGetServiceInfo
    _G.UnitIsDeadOrGhost = savedUnitDead
    CR.EventBus.DispatchPlan = savedDispatch
    CR.Print = savedPrint
    CR.currentPlan, CR.lastSnapshot = savedPlan, savedSnap
    ctr._userRequestedDetour = false
    ctr._visitedClassTrainer = false
    ctr._knownMaxLevel = 0
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 67] Sub-objective fast path, solve coalescing, coroutine stabilization & Rut'theran-Darnassus portal tree")
do
    local savedDB = _G.ChronoRouteDB
    local savedCharDB = _G.ChronoRouteCharDB
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedQL = _G.C_QuestLog
    local savedTimer = _G.C_Timer
    local savedMarkDirty = CR.EventBus.MarkDirty
    local savedGetPos = CR.Compat.CharacterAPI.GetPosition
    local savedArrowTarget = CR.Navigation.Arrow.target
    local savedArrowUpdateLabels = CR.Navigation.Arrow.UpdateLabels
    local savedSetObjAreas = CR.Navigation.MapLines.SetObjectiveAreas
    local savedProfBegin = _G.debugprofilestop

    _G.ChronoRouteDB = {}
    _G.ChronoRouteCharDB = {}
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()

    local eb = CR.EventBus
    local rs = CR.Solver.RouteSolver
    local oracle = CR.Navigation.TravelOracle
    local qapi = CR.Compat.QuestAPI
    local lc = CR.Graph.LiveCollapse
    local sc = CR.Graph.SpatialCluster

    -- 1) Sub-objective completion at Step #1 stays off full solve + updates arrow & coalesces duplicates
    local curActive = {
        [99671] = {
            questID = 99671,
            title = "Deadly Desert Venom",
            isComplete = false,
            objectives = {
                { text = "7/8 Stonelash Scorpid Stinger", numFulfilled = 7, numRequired = 8, finished = false },
                { text = "7/8 Sand Skitterer Fang", numFulfilled = 7, numRequired = 8, finished = false },
            },
        },
    }
    local savedGetActive = qapi.GetActiveQuests
    qapi.GetActiveQuests = function()
        local copy = {}
        for qID, q in pairs(curActive) do
            local objs = {}
            for i, o in ipairs(q.objectives or {}) do
                objs[i] = { text = o.text, numFulfilled = o.numFulfilled, numRequired = o.numRequired, finished = o.finished }
            end
            copy[qID] = { questID = q.questID, title = q.title, isComplete = q.isComplete, objectives = objs }
        end
        return copy
    end
    _G.C_QuestLog = {
        GetQuestObjectives = function(qID)
            local q = curActive[qID]
            return q and q.objectives or {}
        end,
    }
    CR.Compat.CharacterAPI.GetPosition = function()
        return { uiMapID = 1451, instanceID = 1, x = 56, y = 28, mapX = 56, mapY = 28, coordSpace = "map" }
    end

    local objNode = {
        id = "obj:99671:1",
        kind = "objective",
        questID = 99671,
        objectiveIndex = 1,
        objectiveIndices = { 1, 2 },
        locations = { { uiMapID = 1451, instanceID = 1, x = 56, y = 28, mapX = 56, mapY = 28, coordSpace = "map" } },
    }
    local graph67 = {
        quests = {
            [99671] = {
                id = 99671,
                name = "Deadly Desert Venom",
                objectives = {
                    { index = 1, text = "Stonelash Scorpid Stinger", itemCount = 8, locations = objNode.locations },
                    { index = 2, text = "Sand Skitterer Fang", itemCount = 8, locations = objNode.locations },
                },
            },
        },
        nodes = { ["obj:99671:1"] = objNode },
    }
    local plan67 = {
        orderedNodes = { objNode },
        graph = graph67,
        mode = "auto",
        preset = "leveling",
    }
    local snap67 = {
        level = 56,
        faction = "Alliance",
        position = { uiMapID = 1451, instanceID = 1, x = 56, y = 28, mapX = 56, mapY = 28, coordSpace = "map" },
        activeQuests = qapi:GetActiveQuests(),
        completedQuests = {},
        knownSpells = {},
        knownFlightNodes = {},
    }
    CR.currentPlan = plan67
    CR.lastSnapshot = snap67
    eb._lastQuestSigPlan = nil
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    eb._inFlightStructSig = nil
    eb.timerPending = nil
    eb.activeJob = nil

    local dirtyCalls = 0
    eb.MarkDirty = function(self)
        dirtyCalls = dirtyCalls + 1
        self.timerPending = true
    end
    local arrowUpdates = {}
    CR.Navigation.Arrow.target = { pos = objNode.locations[1] }
    CR.Navigation.Arrow.UpdateLabels = function(_, t, s, ia)
        arrowUpdates[#arrowUpdates + 1] = { title = t, sub = s, inArea = ia }
    end
    CR.Navigation.MapLines.SetObjectiveAreas = function() end
    _G.C_Timer = nil

    -- Sub-objective 1 finishes (7/8 -> 8/8) while sub-objective 2 remains 7/8 -> zero-solve fast path!
    curActive[99671].objectives[1] = { text = "8/8 Stonelash Scorpid Stinger", numFulfilled = 8, numRequired = 8, finished = true }
    local resSub = eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE")
    assertEq(resSub, "objective_progress", "Completing one sub-objective while sibling stays unfinished must avoid full solve")
    assertEq(dirtyCalls, 0, "Sub-objective completion must trigger 0 MarkDirty full solves")
    assertEq(#arrowUpdates, 1, "Sub-objective completion must refresh Arrow labels immediately")
    assertEq(arrowUpdates[1].sub, nil, "Arrow subtitle must stay minimal (nil)")
    local detSub = CR.UI.TrackerDock:BuildTrackerObjectiveDetails(objNode, CR.currentPlan, CR.lastSnapshot)
    assertEq(detSub:find("Stinger", 1, true), nil, "Completed sub-objective must vanish from TrackerDock details")
    assertTrue(detSub:find("Fang", 1, true) ~= nil, "Remaining sub-objective must stay visible in TrackerDock details")

    -- Immediate BAG_UPDATE_DELAYED after sub-objective completion must be a noop
    local resBag1 = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(resBag1, "noop", "Follow-up BAG_UPDATE_DELAYED after sub-objective fast path must be noop")
    assertEq(dirtyCalls, 0, "BAG_UPDATE_DELAYED must not trigger solve")

    -- Sub-objective 2 finishes -> whole quest complete -> triggers MarkDirty ONCE; duplicate updates coalesce
    curActive[99671].objectives[2] = { text = "8/8 Sand Skitterer Fang", numFulfilled = 8, numRequired = 8, finished = true }
    curActive[99671].isComplete = true
    local resFull = eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE")
    assertEq(resFull, "full_solve", "Completing final objective (quest complete) must schedule solve")
    assertEq(dirtyCalls, 1, "Quest completion must call MarkDirty exactly once")
    local resDupLog = eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE")
    assertEq(resDupLog, "noop", "Duplicate QUEST_LOG_UPDATE for same completed state must coalesce to noop")
    local resDupBag = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(resDupBag, "noop", "Follow-up BAG_UPDATE_DELAYED for same completed state must coalesce to noop")
    assertEq(dirtyCalls, 1, "Coalesced duplicate events must keep MarkDirty count at 1")

    -- 2) Coroutine stabilization inside CreateSolveJob yields across slices and sets _stabilizedByJob
    local fakeMs = 0
    _G.debugprofilestop = function()
        fakeMs = fakeMs + 0.45
        return fakeMs
    end
    local qg67 = CR.Graph.QuestGraph:New():BuildFromRecords({
        [99671] = {
            questID = 99671,
            name = "Deadly Desert Venom",
            minLevel = 54,
            questLevel = 55,
            reqFaction = "Alliance",
            starters = objNode.locations,
            finishers = { { uiMapID = 1451, instanceID = 1, x = 51, y = 38, mapX = 51, mapY = 38, coordSpace = "map" } },
            objectives = {
                { index = 1, text = "Stonelash Scorpid Stinger", itemCount = 8, locations = objNode.locations },
                { index = 2, text = "Sand Skitterer Fang", itemCount = 8, locations = objNode.locations },
            },
        },
        [99672] = {
            questID = 99672,
            name = "Follow-up Silithus Work",
            minLevel = 54,
            questLevel = 56,
            reqFaction = "Alliance",
            starters = { { uiMapID = 1451, instanceID = 1, x = 51, y = 38, mapX = 51, mapY = 38, coordSpace = "map" } },
            finishers = { { uiMapID = 1451, instanceID = 1, x = 51, y = 38, mapX = 51, mapY = 38, coordSpace = "map" } },
            objectives = {
                { index = 1, text = "Crystal Dust", itemCount = 5, locations = objNode.locations },
            },
        },
    })
    local modeSig67 = rs:ComputeModeSignature({ mode = "auto", autoPreset = "leveling" })
    plan67.modeSignature = modeSig67
    plan67.graph = qg67
    local col67 = lc:Collapse(qg67, snap67, { targetSet = {} })
    local clu67 = sc:Build(col67, false)
    local job67 = rs:CreateSolveJob(col67, clu67, snap67, {
        mode = "auto",
        autoPreset = "leveling",
        solverBudgetMs = 0.8,
        stabilize = {
            prevPlan = plan67,
            forceReplan = false,
            modeSignature = modeSig67,
            skippedNodes = {},
            skippedQuests = {},
        },
    }, oracle)
    local stepCount = 0
    while job67.status == "running" and stepCount < 100 do
        stepCount = stepCount + 1
        job67:Step()
    end
    assertEq(job67.status, "ready", "Budgeted CreateSolveJob with stabilize must complete")
    assertTrue(stepCount >= 2, "Budgeted CreateSolveJob with stabilize must yield across multiple frames")
    assertEq(job67.plan._stabilizedByJob, true, "Job-stabilized plan must set _stabilizedByJob = true")

    -- 3) Rut'theran Village <-> Darnassus Teleporter Tree routing
    oracle:ClearCache()
    local rutVillage = { uiMapID = 1438, instanceID = 1, x = 58.4, y = 93.9, mapX = 58.4, mapY = 93.9, coordSpace = "map" }
    local golothas = { uiMapID = 1457, instanceID = 1, x = 56.6, y = 52.8, mapX = 56.6, mapY = 52.8, coordSpace = "map" }
    local silithus = { uiMapID = 1451, instanceID = 1, x = 50.7, y = 34.6, mapX = 50.7, mapY = 34.6, coordSpace = "map" }
    local dolanaar = { uiMapID = 1438, instanceID = 1, x = 56.0, y = 52.0, mapX = 56.0, mapY = 52.0, coordSpace = "map" }
    local telSnap = {
        level = 56,
        faction = "Alliance",
        classFile = "WARRIOR",
        knownFlightNodes = { [27] = true, [72] = true },
        knownSpells = {},
    }

    local jIn = oracle:PlanJourney(rutVillage, golothas, telSnap)
    assertEq(jIn.mode, "portal", "Rut'theran -> Darnassus must use portal mode")
    assertEq(#jIn.legs, 3, "Rut'theran -> Darnassus must produce approach + portal + inside walk legs")
    assertEq(jIn.legs[1].kind, "walk", "Leg 1 must walk to Rut'theran Portal Tree")
    assertEq(jIn.legs[1].label, "Go to Portal Tree (Rut'theran Village)", "Leg 1 label must name Rut'theran Portal Tree")
    assertEq(jIn.legs[2].kind, "portal", "Leg 2 must use portal leg kind")
    assertEq(jIn.legs[2].label, "Take Portal to Darnassus", "Leg 2 must instruct taking portal to Darnassus")
    assertEq(jIn.legs[3].kind, "walk", "Leg 3 must walk inside Darnassus to destination")
    local estInSec, estInMode = oracle:EstimateTravelSeconds(rutVillage, golothas, telSnap)
    assertEq(estInMode, "portal", "EstimateTravelSeconds must agree on portal mode")
    assertTrue(math.abs(estInSec - jIn.seconds) < 0.01, "EstimateTravelSeconds and PlanJourney must agree on seconds")

    local jOut = oracle:PlanJourney(golothas, silithus, telSnap)
    assertEq(jOut.mode, "portal", "Darnassus -> Silithus must exit via portal tree first")
    assertEq(jOut.legs[1].label, "Go to Portal Tree (Darnassus)", "Exiting Darnassus must route to Darnassus Portal Tree first")
    assertEq(jOut.legs[2].kind, "portal", "Exiting Darnassus must take portal leg to Rut'theran Village")
    assertEq(jOut.legs[2].label, "Take Portal to Rut'theran Village", "Exit portal label must say Rut'theran Village")
    local hasFlightLeg = false
    for _, lg in ipairs(jOut.legs) do
        if lg.kind == "taxi" then hasFlightLeg = true end
    end
    assertTrue(hasFlightLeg, "Darnassus -> Silithus after exiting portal must fly from Rut'theran to Silithus")

    local druidSnap = { level = 56, faction = "Alliance", classFile = "DRUID", knownFlightNodes = { [27] = true }, knownSpells = { [18960] = true } }
    local jDruidOut = oracle:PlanJourney(golothas, rutVillage, druidSnap)
    assertEq(jDruidOut.mode, "portal", "Druid in Darnassus going to Rut'theran Village must exit via portal tree")
    assertEq(jDruidOut.legs[2].label, "Take Portal to Rut'theran Village", "Druid exit must use portal tree")

    local jUpper = oracle:PlanJourney(dolanaar, golothas, telSnap)
    assertEq(jUpper.mode, "walk", "Dolanaar -> Darnassus (both upper Teldrassil) must walk directly without portal")

    -- Restore globals & state
    _G.debugprofilestop = savedProfBegin
    _G.C_QuestLog = savedQL
    _G.C_Timer = savedTimer
    qapi.GetActiveQuests = savedGetActive
    eb.MarkDirty = savedMarkDirty
    eb._inFlightStructSig = nil
    eb.timerPending = nil
    eb.activeJob = nil
    CR.Compat.CharacterAPI.GetPosition = savedGetPos
    CR.Navigation.Arrow.target = savedArrowTarget
    CR.Navigation.Arrow.UpdateLabels = savedArrowUpdateLabels
    CR.Navigation.MapLines.SetObjectiveAreas = savedSetObjAreas
    CR.currentPlan, CR.lastSnapshot = savedPlan, savedSnap
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 68] Dungeon Prep step role tags ([Dungeon], [Prereq], [Optional])")
do
    local savedDB = _G.ChronoRouteDB
    local savedCharDB = _G.ChronoRouteCharDB
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot

    _G.ChronoRouteDB = {}
    _G.ChronoRouteCharDB = {}
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()

    local rs = CR.Solver.RouteSolver
    local td = CR.UI.TrackerDock
    local lc = CR.Graph.LiveCollapse
    local sc = CR.Graph.SpatialCluster
    local oracle = CR.Navigation.TravelOracle

    local locTanaris = { uiMapID = 1446, instanceID = 1, x = 51.0, y = 29.0, mapX = 51.0, mapY = 29.0, coordSpace = "map" }
    local locTanarisObj = { uiMapID = 1446, instanceID = 1, x = 54.0, y = 32.0, mapX = 54.0, mapY = 32.0, coordSpace = "map" }

    local qg68 = CR.Graph.QuestGraph:New():BuildFromRecords({
        [99681] = {
            questID = 99681,
            name = "Tanaris Prereq",
            minLevel = 50,
            questLevel = 52,
            reqFaction = "Alliance",
            starters = { locTanaris },
            finishers = { locTanaris },
            objectives = {
                { index = 1, text = "Prereq Claw", itemCount = 5, locations = { locTanarisObj } },
            },
        },
        [99682] = {
            questID = 99682,
            name = "Temple Expedition",
            minLevel = 50,
            questLevel = 53,
            reqFaction = "Alliance",
            isDungeon = true,
            dungeonID = 1477,
            prereqAll = { 99681 },
            starters = { locTanaris },
            finishers = { locTanaris },
            objectives = {},
        },
        [99683] = {
            questID = 99683,
            name = "Side Tanaris Errand",
            minLevel = 50,
            questLevel = 52,
            reqFaction = "Alliance",
            starters = { locTanaris },
            finishers = { locTanaris },
            objectives = {
                { index = 1, text = "Desert Beetle", itemCount = 4, locations = { locTanarisObj } },
            },
        },
    })

    local snap68 = {
        level = 54,
        faction = "Alliance",
        position = locTanaris,
        activeQuests = {
            [99683] = {
                questID = 99683,
                title = "Side Tanaris Errand",
                isComplete = false,
                objectives = {
                    { text = "1/4 Desert Beetle", numFulfilled = 1, numRequired = 4, finished = false },
                },
            },
        },
        completedQuests = {},
        knownSpells = {},
        knownFlightNodes = {},
    }

    local col68 = lc:Collapse(qg68, snap68, { targetSet = {} })
    local clu68 = sc:Build(col68, true)
    local job68 = rs:CreateSolveJob(col68, clu68, snap68, {
        mode = "dungeon_prep",
        selectedDungeonID = 1477,
        targetSubMode = "recommended",
    }, oracle)
    local plan68 = job68:RunToCompletion()

    assertTrue(plan68 and plan68.dungeonPickupOnlySet and plan68.dungeonPickupOnlySet[99682],
        "Dungeon prep plan must retain dungeonPickupOnlySet with 99682")
    assertTrue(plan68.outsidePrereqSet and plan68.outsidePrereqSet[99681],
        "Dungeon prep plan must retain outsidePrereqSet with 99681")

    CR.currentPlan = plan68
    CR.lastSnapshot = snap68

    local dPickupLine = td:FormatNodeLine(qg68.nodes["pickup:99682"], qg68, snap68, plan68)
    local pObjLine = td:FormatNodeLine(qg68.nodes["obj:99681:1"], qg68, snap68, plan68)
    local optObjNode = qg68.nodes["obj:99683:1"]
    local optObjLine = td:FormatNodeLine(optObjNode, qg68, snap68, plan68)

    assertTrue(dPickupLine:find("[Dungeon]", 1, true) ~= nil, "Direct dungeon quest step must be tagged [Dungeon]")
    assertTrue(pObjLine:find("[Prereq]", 1, true) ~= nil, "Prerequisite quest step must be tagged [Prereq]")
    assertTrue(optObjLine:find("[Optional]", 1, true) ~= nil, "Unrelated woven quest step must be tagged [Optional]")

    local previewPlan = {
        mode = "dungeon_prep",
        dungeonID = 1477,
        dungeonPickupOnlySet = plan68.dungeonPickupOnlySet,
        outsidePrereqSet = plan68.outsidePrereqSet,
        closureSet = plan68.closureSet,
        graph = qg68,
        orderedNodes = {
            qg68.nodes["pickup:99682"],
            optObjNode,
            qg68.nodes["obj:99681:1"],
        },
    }
    local previews = td:BuildPreviewLines(previewPlan, nil, 1, 3, nil)
    assertEq(#previews, 2, "Preview lines must show steps 2 and 3")
    assertTrue(previews[1]:find("[Optional]", 1, true) ~= nil, "Preview step 2 must show [Optional] tag")
    assertTrue(previews[2]:find("[Prereq]", 1, true) ~= nil, "Preview step 3 must show [Prereq] tag")

    local arrowTitle = td:BuildArrowObjectiveText(optObjNode, previewPlan, snap68, nil)
    assertTrue(arrowTitle and arrowTitle:find("[Optional]", 1, true) ~= nil,
        "Crazy Arrow objective title must carry [Optional] tag during dungeon_prep")

    local autoPlan = { mode = "auto", preset = "leveling", graph = qg68, orderedNodes = previewPlan.orderedNodes }
    local autoLine = td:FormatNodeLine(optObjNode, qg68, snap68, autoPlan)
    assertEq(autoLine:find("[Optional]", 1, true), nil, "Auto mode must not display [Optional] tag")
    assertEq(autoLine:find("[Dungeon]", 1, true), nil, "Auto mode must not display [Dungeon] tag")

    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 69] Minimal-diff Objective Tracker sync/sort guards & AH bag-fill marker/banner refresh")
do
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedGetTime = _G.GetTime
    local savedInCombat = _G.InCombatLockdown
    local savedCQL = _G.C_QuestLog
    local savedQOT = _G.QuestObjectiveTracker
    local savedCampQOT = _G.CampaignQuestObjectiveTracker
    local savedOTF = _G.ObjectiveTrackerFrame
    local savedCST = _G.C_SuperTrack
    local savedContainer = _G.C_Container
    local savedCItem = _G.C_Item
    local savedGetItemInfo = _G.GetItemInfo
    local savedAuc = _G.Auctionator
    local savedBag = _G.Baganator
    local savedCreateFrame = _G.CreateFrame
    local savedUIParent = _G.UIParent
    local savedTimer = _G.C_Timer

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = nil, nil
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()

    local now69 = 9000
    local combat69 = false
    _G.GetTime = function() return now69 end
    _G.InCombatLockdown = function() return combat69 end
    _G.C_Timer = nil

    -- Part 1: Minimal-diff SyncWatches + SortSingleTracker no-op + ApplyFontBold cache
    local rqt = CR.Automation.RouteQuestTracker
    local savedSync = rqt._syncingWatches
    local savedIgnore = rqt._ignoreWatchUpdateUntil
    local savedLastSig = rqt._lastSyncedWatchSig
    local savedAdapt = rqt._adaptiveMaxWatches
    local savedLastH = rqt._lastTrackerHeight
    local savedRouteOrder = rqt.routeOrder
    local savedFirstActive = rqt.firstActiveQuestID
    local savedHighlightSet = rqt.activeHighlightSet

    local watched69 = { 801, 802, 803, 804, 805, 806, 807, 808 }
    local add69, rem69, dirty69 = 0, 0, 0
    local function findW69(qID)
        for idx, id in ipairs(watched69) do
            if id == qID then return idx end
        end
        return nil
    end
    _G.ObjectiveTrackerFrame = { GetHeight = function() return 900 end }
    _G.CampaignQuestObjectiveTracker = nil
    _G.C_SuperTrack = {
        GetSuperTrackedQuestID = function() return 808 end,
        SetSuperTrackedQuestID = function() end,
    }
    _G.C_QuestLog = {
        GetNumQuestWatches = function() return #watched69 end,
        GetQuestIDForQuestWatchIndex = function(i) return watched69[i] end,
        AddQuestWatch = function(qID)
            add69 = add69 + 1
            if not findW69(qID) then watched69[#watched69 + 1] = qID end
        end,
        RemoveQuestWatch = function(qID)
            rem69 = rem69 + 1
            local idx = findW69(qID)
            if idx then table.remove(watched69, idx) end
        end,
        GetLogIndexForQuestID = function() return 1 end,
        GetInfo = function() return { level = 55 } end,
    }

    local active69 = {}
    for q = 801, 809 do
        active69[q] = { questID = q, isComplete = false }
    end
    local blocks69 = {}
    local parentFrame69 = { _name = "TrackerContent" }
    local function MakeTrackedBlock(qID)
        local blk = {
            _points = {},
            _textures = {},
            _clearCalls = 0,
            _shadowCalls = 0,
            _textColorCalls = 0,
            IsShown = function() return true end,
            GetParent = function() return parentFrame69 end,
            GetHeight = function() return 30 end,
            ClearAllPoints = function(self)
                self._clearCalls = self._clearCalls + 1
                self._points = {}
            end,
            SetPoint = function(self, pt, rel, relPt, ox, oy)
                self._points[#self._points + 1] = { pt, rel, relPt, ox or 0, oy or 0 }
            end,
            GetNumPoints = function(self) return #self._points end,
            GetPoint = function(self, idx)
                local p = self._points[idx]
                if not p then return nil end
                return p[1], p[2], p[3], p[4], p[5]
            end,
            CreateTexture = function(self)
                local t = { _shown = false }
                function t:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
                function t:SetVertexColor(r, g, b, a) self._color = { r, g, b, a } end
                function t:SetPoint() end
                function t:SetWidth() end
                function t:SetHeight() end
                function t:Show() self._shown = true end
                function t:Hide() self._shown = false end
                function t:IsShown() return self._shown == true end
                self._textures[#self._textures + 1] = t
                return t
            end,
        }
        blk.HeaderText = {
            _font = { "Fonts\\FRIZQT__.TTF", 12, "" },
            GetFont = function(self) return self._font[1], self._font[2], self._font[3] end,
            SetFont = function(self, p, sz, fl) self._font = { p, sz, fl } end,
            GetTextColor = function() return 1, 0.82, 0, 1 end,
            GetShadowOffset = function() return 1, -1 end,
            GetShadowColor = function() return 0, 0, 0, 1 end,
            SetShadowOffset = function() blk._shadowCalls = blk._shadowCalls + 1 end,
            SetShadowColor = function() end,
            SetTextColor = function() blk._textColorCalls = blk._textColorCalls + 1 end,
        }
        return blk
    end
    for q = 801, 809 do
        blocks69[q] = MakeTrackedBlock(q)
    end
    _G.QuestObjectiveTracker = {
        MarkDirty = function() dirty69 = dirty69 + 1 end,
        GetExistingBlock = function(_, qID) return blocks69[qID] end,
    }

    rqt._adaptiveMaxWatches = nil
    rqt._lastTrackerHeight = nil
    rqt._lastSyncedWatchSig = nil

    -- Reordering the SAME 8 watched quests (808 first instead of 801) must do 0 Removes, 0 Adds, 0 MarkDirty
    local reorderPlan69 = {
        orderedNodes = {
            { id = "obj:808:1", kind = "objective", questID = 808 },
            { id = "obj:807:1", kind = "objective", questID = 807 },
        },
    }
    rqt:SyncWatches(reorderPlan69, { activeQuests = active69 })
    assertEq(rem69, 0, "Minimal-diff SyncWatches must do 0 RemoveQuestWatch calls on same-set reorder")
    assertEq(add69, 0, "Minimal-diff SyncWatches must do 0 AddQuestWatch calls on same-set reorder")
    assertEq(dirty69, 0, "Minimal-diff SyncWatches must do 0 MarkDirty calls on same-set reorder")

    -- Swapping 1 quest (drop 807 when 809 takes precedence, capped to 8) does exactly 1 remove, 1 add, 1 MarkDirty
    rqt._adaptiveMaxWatches = 8
    watched69 = { 801, 802, 803, 804, 805, 806, 807, 808 }
    local swapPlan69 = {
        orderedNodes = {
            { id = "obj:808:1", kind = "objective", questID = 808 },
            { id = "obj:809:1", kind = "objective", questID = 809 },
            { id = "obj:801:1", kind = "objective", questID = 801 },
            { id = "obj:802:1", kind = "objective", questID = 802 },
            { id = "obj:803:1", kind = "objective", questID = 803 },
            { id = "obj:804:1", kind = "objective", questID = 804 },
            { id = "obj:805:1", kind = "objective", questID = 805 },
            { id = "obj:806:1", kind = "objective", questID = 806 },
        },
    }
    rqt:SyncWatches(swapPlan69, { activeQuests = active69 })
    assertEq(rem69, 1, "Swapping 1 quest in 8-quest set must call RemoveQuestWatch once")
    assertEq(add69, 1, "Swapping 1 quest in 8-quest set must call AddQuestWatch once")
    assertEq(dirty69, 1, "Swapping 1 quest in 8-quest set must call MarkDirty once")

    -- SortQuestBlocks + UpdateActiveHighlights no-op caching
    rqt:UpdateActiveHighlights(swapPlan69, { activeQuests = active69 })
    rqt:SortQuestBlocks()
    assertEq(blocks69[808]._clearCalls, 1, "First SortQuestBlocks arranges blocks once")
    assertEq(blocks69[808]._shadowCalls, 1, "First UpdateActiveHighlights styles header font once")
    assertEq(blocks69[808]._textColorCalls, 1, "First UpdateActiveHighlights sets header text color once")
    rqt:SortQuestBlocks()
    assertEq(blocks69[808]._clearCalls, 1, "Second SortQuestBlocks with identical anchors skips ClearAllPoints")
    assertEq(blocks69[808]._shadowCalls, 1, "Second UpdateActiveHighlights skips redundant SetShadowOffset")
    assertEq(blocks69[808]._textColorCalls, 1, "Second UpdateActiveHighlights skips redundant SetTextColor")

    -- Part 2: AH bag flags & low-bag banner refresh (combat deferral + filling bags)
    local vr = CR.Automation.VendorRouting
    local eb = CR.EventBus
    local vbar = CR.UI.VendorAlertBar
    local dock = CR.UI.TrackerDock

    local savedVRScan = vr.ScanBagsForAuctionItems
    local savedVROnLast = vr._lastAHSummary
    local savedVRDirty = vr._ahScanDirty
    local savedVRReg = vr._baganatorRegistered
    local savedVRDismissed = vr._dismissedAHSig
    local savedVRRecent = vr._recentAHVisitUntil
    local savedVRReqAH = vr._userRequestedAHDetour
    local savedEBDeferred = eb._ahBagScanDeferred
    local savedEBScanAt = eb._lastAHBagScanAt
    local savedEBPlanSig = eb._lastQuestSigPlan
    local savedEBBagSig = eb._lastQuestBagSig
    local savedEBObjSig = eb._lastQuestObjSig
    local savedEBObjFinSig = eb._lastQuestObjFinSig
    local savedDockSched = dock.ScheduleRelayout

    local freeSlots69 = 10
    local bagItems69 = {
        [0] = {
            [1] = { itemID = 77001, itemLink = "item:77001", stackCount = 1, quality = 2, isBound = false },
        },
    }
    local itemDB69 = {
        [77001] = { name = "Runecloth Bolt Crate", q = 2, sell = 1000, ah = 65000, cid = 7, scid = 0, bt = 0 },
    }
    _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
        GetContainerNumFreeSlots = function(b) return b == 0 and freeSlots69 or 0, 0 end,
        GetContainerItemInfo = function(b, s) return bagItems69[b] and bagItems69[b][s] or nil end,
        GetContainerItemQuestInfo = function() return { isQuestItem = false } end,
    }
    _G.C_Item = {
        GetItemInfo = function(arg)
            local id = type(arg) == "number" and arg or tonumber(tostring(arg):match("item:(%d+)"))
            local row = itemDB69[id]
            if not row then return nil end
            return row.name, nil, row.q, 60, 50, nil, nil, 1, nil, nil, row.sell, row.cid, row.scid, row.bt
        end,
    }
    _G.GetItemInfo = _G.C_Item.GetItemInfo
    _G.Auctionator = {
        API = {
            v1 = {
                GetAuctionPriceByItemID = function(_, id) return itemDB69[id] and itemDB69[id].ah or nil end,
                GetVendorPriceByItemID = function(_, id) return itemDB69[id] and itemDB69[id].sell or nil end,
            },
        },
    }
    local baganatorRefreshes69 = 0
    _G.Baganator = {
        Constants = { RefreshReason = { ItemWidgets = "ItemWidgets" } },
        API = {
            RegisterCornerWidget = function() end,
            RequestItemButtonsRefresh = function() baganatorRefreshes69 = baganatorRefreshes69 + 1 end,
        },
    }

    local relayoutCalls69 = 0
    dock.ScheduleRelayout = function() relayoutCalls69 = relayoutCalls69 + 1 end

    vr._lastAHSummary = nil
    vr._ahScanDirty = nil
    vr._baganatorRegistered = true
    vr._dismissedAHSig = nil
    vr._recentAHVisitUntil = 0
    vr._userRequestedAHDetour = false
    eb._ahBagScanDeferred = nil
    eb._lastAHBagScanAt = 0

    local snap69 = {
        flavor = "forever",
        faction = "Alliance",
        position = { uiMapID = 1436, instanceID = 0, x = 0.50, y = 0.50, mapX = 0.50, mapY = 0.50, coordSpace = "map" },
        freeBagSlots = 10,
        trashCount = 0,
        hasTrash = false,
        lowestDurability = 100,
        damagedSlots = 0,
        hasDamagedGear = false,
        activeQuests = {},
        completedQuests = {},
    }
    local plan69 = {
        orderedNodes = {
            { id = "obj:801:1", kind = "objective", questID = 801 },
        },
    }
    CR.lastSnapshot = snap69
    CR.currentPlan = plan69

    -- Initial non-combat bag update at 10 free slots -> scans 77001, near AH not urgent
    now69 = 9010
    eb._lastQuestSigPlan = plan69
    eb._lastQuestBagSig = ""
    eb._lastQuestObjSig = ""
    eb._lastQuestObjFinSig = ""
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertTrue(snap69.ahSummary and snap69.ahSummary.itemCount == 1, "Initial AH scan must find 1 AH item")

    -- User dismisses the non-urgent AH banner when bags had plenty of space
    local ahNode10, ahSig10 = vr:GetAHBannerRecommendation(snap69, plan69, nil)
    assertTrue(ahNode10 ~= nil and ahNode10.reason == nil and not ahNode10.urgent,
        "At 10 free slots near SW, AH banner starts non-urgent")
    vr:DismissCurrentAHBanner(ahSig10)
    local afterDismiss = vr:GetAHBannerRecommendation(snap69, plan69, nil)
    assertEq(afterDismiss, nil, "Dismissing AH banner at 10 free slots hides it while unchanged")

    -- In combat, player loots items and drops to 6 free slots (bags starting to fill)
    combat69 = true
    now69 = 9011
    freeSlots69 = 6
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(eb._ahBagScanDeferred, true, "Combat bag update must mark _ahBagScanDeferred = true")
    assertEq(vr._ahScanDirty, true, "Combat bag update must mark VendorRouting._ahScanDirty = true")

    -- Leaving combat -> PLAYER_REGEN_ENABLED / FlushDeferredAHBagScan rescans bags, refreshes Baganator & banner!
    combat69 = false
    now69 = 9012
    local flushed = eb:FlushDeferredAHBagScan()
    assertEq(flushed, true, "Leaving combat must flush deferred AH bag scan")
    assertEq(eb._ahBagScanDeferred, nil, "FlushDeferredAHBagScan clears _ahBagScanDeferred")
    assertEq(vr._ahScanDirty, nil, "FlushDeferredAHBagScan clears _ahScanDirty")
    assertTrue(baganatorRefreshes69 >= 1, "FlushDeferredAHBagScan must refresh Baganator item badges")
    assertTrue(relayoutCalls69 >= 1, "Crossing into low bag slots (<= 6) must schedule TrackerDock relayout")

    -- Previously dismissed AH banner MUST re-surface now that bags are starting to fill (6 free)
    local ahNode6, ahSig6 = vr:GetAHBannerRecommendation(snap69, plan69, nil)
    assertTrue(ahNode6 ~= nil and ahNode6.reason == "bags_full" and ahNode6.urgent ~= true,
        "Dismissed AH banner must re-surface with reason='bags_full' when bags hit <= 6 free slots")

    -- Even within the 2s throttle window, dropping from 6 -> 4 free slots bypasses throttle and marks urgent
    local prevBagRef = baganatorRefreshes69
    local prevRelayout = relayoutCalls69
    now69 = 9012.5
    freeSlots69 = 4
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertTrue(baganatorRefreshes69 > prevBagRef,
        "Bag fill change (6 -> 4 free) inside 2s cooldown must bypass throttle to refresh AH bag markers")
    assertTrue(relayoutCalls69 > prevRelayout,
        "Crossing to critical free slots (<= 4) must trigger AH banner relayout")
    local ahNode4 = vr:GetAHBannerRecommendation(snap69, plan69, nil)
    assertTrue(ahNode4 ~= nil and ahNode4.urgent == true and ahNode4.reason == "bags_full" and ahNode4.freeBagSlots == 4,
        "At 4 free slots, AH recommendation must escalate to urgent=true, reason='bags_full'")

    -- If _ahScanDirty is set directly (e.g. skipped scan) and player hovers/opens bags outside combat, GetCachedAHSummary rescans
    bagItems69[0][2] = { itemID = 77002, itemLink = "item:77002", stackCount = 1, quality = 2, isBound = false }
    itemDB69[77002] = { name = "Thorium Ore", q = 2, sell = 500, ah = 30000, cid = 7, scid = 0, bt = 0 }
    vr._ahScanDirty = true
    local autoRescan = vr:GetCachedAHSummary()
    assertTrue(autoRescan and autoRescan.itemCount == 2 and autoRescan.itemIDMap[77002] ~= nil,
        "GetCachedAHSummary must automatically rescan when _ahScanDirty is true outside combat")

    -- Restore globals & state
    vr.ScanBagsForAuctionItems = savedVRScan
    vr._lastAHSummary = savedVROnLast
    vr._ahScanDirty = savedVRDirty
    vr._baganatorRegistered = savedVRReg
    vr._dismissedAHSig = savedVRDismissed
    vr._recentAHVisitUntil = savedVRRecent
    vr._userRequestedAHDetour = savedVRReqAH
    eb._ahBagScanDeferred = savedEBDeferred
    eb._lastAHBagScanAt = savedEBScanAt
    eb._lastQuestSigPlan = savedEBPlanSig
    eb._lastQuestBagSig = savedEBBagSig
    eb._lastQuestObjSig = savedEBObjSig
    eb._lastQuestObjFinSig = savedEBObjFinSig
    dock.ScheduleRelayout = savedDockSched

    rqt._syncingWatches = savedSync
    rqt._ignoreWatchUpdateUntil = savedIgnore
    rqt._lastSyncedWatchSig = savedLastSig
    rqt._adaptiveMaxWatches = savedAdapt
    rqt._lastTrackerHeight = savedLastH
    rqt.routeOrder = savedRouteOrder
    rqt.firstActiveQuestID = savedFirstActive
    rqt.activeHighlightSet = savedHighlightSet

    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    _G.GetTime = savedGetTime
    _G.InCombatLockdown = savedInCombat
    _G.C_QuestLog = savedCQL
    _G.QuestObjectiveTracker = savedQOT
    _G.CampaignQuestObjectiveTracker = savedCampQOT
    _G.ObjectiveTrackerFrame = savedOTF
    _G.C_SuperTrack = savedCST
    _G.C_Container = savedContainer
    _G.C_Item = savedCItem
    _G.GetItemInfo = savedGetItemInfo
    _G.Auctionator = savedAuc
    _G.Baganator = savedBag
    _G.CreateFrame = savedCreateFrame
    _G.UIParent = savedUIParent
    _G.C_Timer = savedTimer
end

print("[Test 70] Nearby town Flight Master walk leg (Everlook town -> FP [52] before flying)")
do
    local oracle = CR.Navigation.TravelOracle
    local net = CR.Navigation.TravelNetwork
    oracle:ClearCache()

    local fpEverlook = net.FLIGHT_NODES[52]
    local fpGadgetzan = net.FLIGHT_NODES[39]
    assertTrue(fpEverlook ~= nil and fpGadgetzan ~= nil, "Everlook [52] and Gadgetzan [39] flight nodes must exist")

    -- Player inside Everlook inn/town (~90 yards from Alliance FP [52], walkSec < 10s on mount)
    local everlookInnPos = {
        uiMapID = 1452,
        instanceID = 1,
        x = 6735,
        y = -4675,
        mapX = 61.3,
        mapY = 38.5,
    }
    local tanarisDest = {
        uiMapID = 1446,
        instanceID = 1,
        x = -7150,
        y = -3750,
        mapX = 52.0,
        mapY = 28.0,
    }
    local snap70 = {
        flavor = "forever",
        faction = "Alliance",
        position = everlookInnPos,
        travelSpeedYPS = 11.2,
        knownFlightNodes = {
            [52] = true,
            [39] = true,
        },
        knownSpells = {},
        hearthReady = false,
    }

    local j70 = oracle:PlanJourney(everlookInnPos, tanarisDest, snap70)
    assertTrue(j70 and j70.legs and #j70.legs >= 2, "Everlook -> Tanaris must produce multi-leg journey")
    assertEq(j70.legs[1].kind, "walk", "Leg 1 must walk to Everlook Flight Master even when < 10s away")
    assertTrue(type(j70.legs[1].label) == "string" and j70.legs[1].label:find("Go to Flight Master: Everlook", 1, true) ~= nil,
        "Leg 1 label must instruct Go to Flight Master: Everlook (got: " .. tostring(j70.legs[1].label) .. ")")
    assertTrue(j70.legs[1].to and j70.legs[1].to.nodeID == 52, "Leg 1 target must be Everlook Flight Master [52]")
    assertEq(j70.legs[2].kind, "taxi", "Leg 2 must be the flight leg from Everlook")
    assertTrue(type(j70.legs[2].label) == "string" and j70.legs[2].label:find("Fly from Everlook", 1, true) ~= nil,
        "Leg 2 label must say Fly from Everlook (got: " .. tostring(j70.legs[2].label) .. ")")

    local legAtInn, idxAtInn = oracle:GetActiveLeg(j70, everlookInnPos, snap70)
    assertEq(idxAtInn, 1, "At Everlook inn (~90y away), active leg must be Leg 1 (Go to Flight Master)")
    assertEq(legAtInn.kind, "walk", "Active leg at Everlook inn must be walk")

    local atFPPos = {
        uiMapID = 1452,
        instanceID = 1,
        x = fpEverlook.x,
        y = fpEverlook.y,
        mapX = fpEverlook.mapX,
        mapY = fpEverlook.mapY,
    }
    local legAtFP, idxAtFP = oracle:GetActiveLeg(j70, atFPPos, snap70)
    assertEq(idxAtFP, 2, "Once within 15y of Everlook FP [52], active leg must advance to Leg 2 (Fly)")
    assertEq(legAtFP.kind, "taxi", "Active leg at Everlook FP must be taxi")

    -- Safety net: even a taxi-first journey with no walk leg redirects to Flight Master when > 25y away & not on taxi
    local taxiOnlyJourney = {
        mode = "taxi",
        legs = {
            {
                kind = "taxi",
                label = "Fly from Everlook, Winterspring to Gadgetzan, Tanaris",
                from = fpEverlook,
                to = fpGadgetzan,
                originNode = fpEverlook,
                destNode = fpGadgetzan,
                seconds = 240,
            },
        },
    }
    local safeLeg, safeIdx = oracle:GetActiveLeg(taxiOnlyJourney, everlookInnPos, snap70)
    assertEq(safeIdx, 0, "GetActiveLeg must synthesize approach leg index 0 when > 25y from taxi origin")
    assertEq(safeLeg.kind, "walk", "GetActiveLeg safety net must emit walk leg to Flight Master")
    assertEq(safeLeg.to, fpEverlook, "GetActiveLeg safety net must target taxi origin node")
end

print("[Test 71] Preserve dungeon_prep across reload & manual Dungeons tab in RoutePickerPanel")
do
    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedGetTime = _G.GetTime
    local savedCST = _G.C_SuperTrack
    local savedCQL = _G.C_QuestLog
    local savedCF, savedUI = _G.CreateFrame, _G.UIParent

    local rqt = CR.Automation.RouteQuestTracker
    local rp = CR.UI.RoutePickerPanel
    local savedRPFrame = rp.frame
    local savedRPView = rp._view
    local savedRPShowAll = rp._showAllDungeons
    local savedRPPage = rp._dungeonPage
    local savedHasInit = rqt._hasCompletedInitialPlan
    local savedLastAuto = rqt._lastAutoSuperTrackID
    local savedIntUntil = rqt._internalSuperTrackUntil
    local savedFirstActive = rqt.firstActiveQuestID
    local savedGetActive = CR.Compat.QuestAPI.GetActiveQuests

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = nil, nil
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()

    CR.Config:Set("selectedDungeonID", 1477)
    CR.Config:Set("mode", "dungeon_prep")
    CR.Config:SaveCommittedPlan({
        mode = "dungeon_prep",
        dungeonID = 1477,
        modeSignature = "dungeon_prep|leveling|recommended|1477||||",
        orderedNodes = {
            { id = "obj:4787:1", kind = "objective", questID = 4787 },
        },
        activeQuestIDs = { 4787 },
    })

    local active71 = { [4787] = { questID = 4787, title = "The Ancient Egg", isComplete = false } }
    CR.Compat.QuestAPI.GetActiveQuests = function() return active71 end
    local now71 = 5000
    _G.GetTime = function() return now71 end
    _G.C_SuperTrack = {
        GetSuperTrackedQuestID = function() return 4787 end,
        SetSuperTrackedQuestID = function() end,
    }
    _G.C_QuestLog = {
        GetNumQuestWatches = function() return 1 end,
        GetQuestIDForQuestWatchIndex = function() return 4787 end,
        AddQuestWatch = function() end,
        RemoveQuestWatch = function() end,
    }

    -- Fresh reload: currentPlan == nil, _hasCompletedInitialPlan == false
    CR.currentPlan = nil
    rqt._hasCompletedInitialPlan = false
    rqt._lastAutoSuperTrackID = nil
    rqt._internalSuperTrackUntil = 0
    rqt:OnEnteringWorld()

    local swPre = rqt:OnSuperTrackingChanged()
    assertEq(swPre, false, "Reload OnSuperTrackingChanged before initial solve must not hijack mode")
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Reload must preserve dungeon_prep mode")
    assertEq(CR.Config:Get("selectedDungeonID"), 1477, "Reload must preserve selectedDungeonID 1477")

    -- Even after SyncWatches finishes and >3s elapses, passive event for firstActiveQuestID (4787) must not hijack
    rqt:SyncWatches({ orderedNodes = { { id = "obj:4787:1", kind = "objective", questID = 4787 } } }, { activeQuests = active71 })
    assertEq(rqt._hasCompletedInitialPlan, true, "SyncWatches marks initial plan synced")
    now71 = 5010
    rqt._lastAutoSuperTrackID = nil -- simulate stale/expired internal ID while firstActiveQuestID == 4787
    local swSame = rqt:OnSuperTrackingChanged()
    assertEq(swSame, false, "Passive SUPER_TRACKING_CHANGED for ChronoRoute active step 4787 must not switch to target mode")
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Mode must stay dungeon_prep when active step matches super-tracked quest")

    -- Part 2: RoutePickerPanel [Dungeons] tab, Show All toggle, pagination, and SelectDungeonPrep click
    local function MakeMockUI71(kind, name, parent)
        local o = { _kind = kind, _name = name, _parent = parent, _shown = false, _scripts = {}, _pts = {}, _enabled = true }
        function o:SetSize(w, h) self._w, self._h = w, h end
        function o:SetWidth(w) self._w = w end
        function o:SetHeight(h) self._h = h end
        function o:GetWidth() return self._w or 240 end
        function o:GetHeight() return self._h or 42 end
        function o:SetPoint(...) self._pts[#self._pts + 1] = { ... } end
        function o:ClearAllPoints() self._pts = {} end
        function o:SetAllPoints() end
        function o:SetFrameStrata() end
        function o:SetClampedToScreen() end
        function o:SetMovable() end
        function o:EnableMouse() end
        function o:RegisterForDrag() end
        function o:RegisterForClicks() end
        function o:SetBackdrop() end
        function o:SetBackdropColor() end
        function o:SetColorTexture() end
        function o:SetHighlightTexture() end
        function o:SetText(t) self._text = t end
        function o:SetTextColor() end
        function o:SetJustifyH() end
        function o:SetWordWrap() end
        function o:SetEnabled(v) self._enabled = (v == true) end
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:IsShown() return self._shown == true end
        function o:SetShown(v) self._shown = (v == true) end
        function o:SetScript(ev, fn) self._scripts[ev] = fn end
        function o:CreateTexture() return MakeMockUI71("Texture", nil, self) end
        function o:CreateFontString() return MakeMockUI71("FontString", nil, self) end
        return o
    end
    _G.UIParent = MakeMockUI71("Frame", "UIParent")
    _G.CreateFrame = function(kind, name, parent, tmpl)
        local o = MakeMockUI71(kind, name, parent)
        if tmpl == "ObjectiveTrackerContainerHeaderTemplate" then
            o.MinimizeButton = MakeMockUI71("Button", nil, o)
            o.Text = MakeMockUI71("FontString", nil, o)
        end
        return o
    end

    rp.frame = nil
    rp._view = "zones"
    rp._showAllDungeons = false
    rp._dungeonPage = 1
    CR.Config:SetPreferredStartZone(1449, "Un'Goro Crater")
    CR.Config.charDb.targetQuests = { 999 }
    local snap71 = { flavor = "forever", level = 56, faction = "Alliance", activeQuests = {}, completedQuests = {} }
    CR.lastSnapshot = snap71

    local rFrame71 = rp:EnsureFrame()
    rFrame71:Show()
    rFrame71.dungeonsTabBtn._scripts.OnClick(rFrame71.dungeonsTabBtn)
    assertEq(rp._view, "dungeons", "Clicking Dungeons tab switches RoutePickerPanel._view to 'dungeons'")
    local relCount = rp._lastDungeons and #rp._lastDungeons or 0
    assertTrue(relCount >= 1, "Dungeons tab must list relevant dungeons at level 56")
    local hasST = false
    for _, d in ipairs(rp._lastDungeons or {}) do
        if d.id == 1477 then hasST = true break end
    end
    assertTrue(hasST, "Relevant dungeon list at level 56 must include Temple of Atal'Hakkar (1477)")

    -- Show All enables paging across all dungeons
    rFrame71.allDungeonsBtn._scripts.OnClick(rFrame71.allDungeonsBtn)
    assertEq(rp._showAllDungeons, true, "Show All button toggles _showAllDungeons")
    local allCount = rp._lastDungeons and #rp._lastDungeons or 0
    assertTrue(allCount > rp.MAX_ROWS and allCount >= relCount, "Show All must return >8 Classic dungeons across multiple pages")
    rFrame71.nextPageBtn._scripts.OnClick(rFrame71.nextPageBtn)
    assertEq(rp._dungeonPage, 2, "Next page button must advance to page 2")

    -- Click a dungeon row on page 2 -> switches into dungeon_prep for that dungeon, clears targets/start zone, hides panel
    local pickedDng = rFrame71.rows[1]._dungeon
    assertTrue(pickedDng ~= nil and type(pickedDng.id) == "number", "Row 1 on page 2 must hold a dungeon entry")
    rFrame71.rows[1]._scripts.OnClick(rFrame71.rows[1])
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Clicking dungeon row must set mode to dungeon_prep")
    assertEq(CR.Config:Get("selectedDungeonID"), pickedDng.id, "Clicking dungeon row must set selectedDungeonID")
    assertEq(#CR.Config:GetTargetQuests(), 0, "SelectDungeonPrep must clear targetQuests")
    assertEq(CR.Config:GetPreferredStartZone(), nil, "SelectDungeonPrep must clear preferredStartZoneID")
    assertEq(rFrame71:IsShown(), false, "Clicking dungeon row must close RoutePickerPanel")

    -- DungeonRecommendBar stays visible with live status while in dungeon_prep AND when clicking away to target mode
    local drb = CR.UI.DungeonRecommendBar
    local savedDRBDismissed = drb._dismissed
    drb._dismissed = false
    local recActive = drb:GetRecommendedDungeon(snap71, nil)
    assertTrue(recActive ~= nil and recActive.id == pickedDng.id and recActive.isActiveFocus == true,
        "DungeonRecommendBar must stay visible with isActiveFocus=true during dungeon_prep")
    CR.Config:Set("mode", "target")
    local recInTarget = drb:GetRecommendedDungeon(snap71, nil)
    assertTrue(recInTarget ~= nil and recInTarget.id == pickedDng.id and recInTarget.isActiveFocus == false,
        "DungeonRecommendBar must remain visible in target mode with 1-click return to focused dungeon")
    drb:ActivateRecommended(recInTarget)
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Clicking DungeonRecommendBar in target mode returns immediately to dungeon_prep")
    drb._dismissed = savedDRBDismissed

    rp.frame = savedRPFrame
    rp._view = savedRPView
    rp._showAllDungeons = savedRPShowAll
    rp._dungeonPage = savedRPPage
    rqt._hasCompletedInitialPlan = savedHasInit
    rqt._lastAutoSuperTrackID = savedLastAuto
    rqt._internalSuperTrackUntil = savedIntUntil
    rqt.firstActiveQuestID = savedFirstActive
    CR.Compat.QuestAPI.GetActiveQuests = savedGetActive
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    _G.GetTime = savedGetTime
    _G.C_SuperTrack = savedCST
    _G.C_QuestLog = savedCQL
    _G.CreateFrame, _G.UIParent = savedCF, savedUI
end

print("[Test 72] Directional Point A -> Point B boat/tram labels & multi-leg itinerary stability")
do
    local oracle = CR.Navigation.TravelOracle
    local net = CR.Navigation.TravelNetwork
    local eb = CR.EventBus
    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedNumTaxi = _G.NumTaxiNodes
    local savedTaxiName = _G.TaxiNodeName
    local savedTaxiType = _G.TaxiNodeGetType
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedJourney = CR.activeJourney
    local savedLegIdx = CR.activeLegIdx

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = nil, nil
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    oracle:ClearCache()

    local barrensRatchet = { uiMapID = 1413, instanceID = 1, x = -980, y = -3780, mapX = 63.3, mapY = 38.0 }
    local stvBootyBay = { uiMapID = 1434, instanceID = 0, x = -14250, y = 520, mapX = 26.5, mapY = 73.0 }
    local dustwallowTheramore = { uiMapID = 1445, instanceID = 1, x = -3960, y = -4650, mapX = 71.0, mapY = 55.5 }
    local wetlandsMenethil = { uiMapID = 1437, instanceID = 0, x = -3740, y = -630, mapX = 5.0, mapY = 57.5 }
    local darkshoreAuberdine = { uiMapID = 1439, instanceID = 1, x = 6445, y = 655, mapX = 30.8, mapY = 41.1 }
    local stormwindPos = { uiMapID = 1453, instanceID = 0, x = -8340, y = 1360, mapX = 23.0, mapY = 56.5 }
    local ironforgePos = { uiMapID = 1455, instanceID = 0, x = -4835, y = -1320, mapX = 76.0, mapY = 51.0 }
    local stormwindCity = { uiMapID = 1453, instanceID = 0, x = -8360, y = 520, mapX = 66.0, mapY = 34.0 }

    local snap72 = { flavor = "forever", faction = "Alliance", knownFlightNodes = {}, knownSpells = {}, hearthReady = false }
    local function FindTransportLabel(journey, kind)
        for _, l in ipairs((journey and journey.legs) or {}) do
            if l.kind == kind then return l.label end
        end
        return nil
    end

    local jRatBB = oracle:PlanJourney(barrensRatchet, stvBootyBay, snap72)
    assertEq(FindTransportLabel(jRatBB, "boat"), "Boat: Ratchet -> Booty Bay", "Ratchet -> Booty Bay must show Ratchet -> Booty Bay")
    oracle:ClearCache()
    local jBBRat = oracle:PlanJourney(stvBootyBay, barrensRatchet, snap72)
    assertEq(FindTransportLabel(jBBRat, "boat"), "Boat: Booty Bay -> Ratchet", "Booty Bay -> Ratchet must show Booty Bay -> Ratchet")
    oracle:ClearCache()
    local jThMen = oracle:PlanJourney(dustwallowTheramore, wetlandsMenethil, snap72)
    assertEq(FindTransportLabel(jThMen, "boat"), "Boat: Theramore -> Menethil Harbor", "Theramore -> Menethil must show Theramore -> Menethil Harbor")
    oracle:ClearCache()
    local jAubSW = oracle:PlanJourney(darkshoreAuberdine, stormwindPos, snap72)
    assertEq(FindTransportLabel(jAubSW, "boat"), "Boat: Auberdine -> Stormwind Harbor", "Auberdine -> Stormwind must show Auberdine -> Stormwind Harbor")
    oracle:ClearCache()
    local jIFSW = oracle:PlanJourney(ironforgePos, stormwindCity, snap72)
    assertEq(FindTransportLabel(jIFSW, "tram"), "Deeprun Tram: Ironforge -> Stormwind", "Ironforge -> Stormwind must show Ironforge -> Stormwind")

    -- Committed multi-leg itinerary stability: Ratchet -> Swamp of Sorrows [Swamp target] vs Theramore -> Menethil
    -- Start slightly closer to Ratchet boat so Ratchet->Booty Bay commits, then move slightly closer to Theramore (< 90s gain)
    oracle:ClearCache()
    local targetSTV = { uiMapID = 1434, instanceID = 0, x = -11500, y = -2200 } -- Swamp/Blasted/STV border (~equal from BB or Stormwind)
    local nearRatchet = { uiMapID = 1413, instanceID = 1, x = -1400, y = -3500 }
    local slightTheramoreShift = { uiMapID = 1413, instanceID = 1, x = -2700, y = -3800 } -- midway, rival route only ~30-50s faster
    local firstCommit = oracle:PlanJourney(nearRatchet, targetSTV, snap72)
    local firstBoat = FindTransportLabel(firstCommit, "boat")
    assertTrue(firstBoat ~= nil, "First multi-leg trip must select a boat route")
    local followUp = oracle:PlanJourney(slightTheramoreShift, targetSTV, snap72)
    assertEq(FindTransportLabel(followUp, "boat"), firstBoat,
        "Small travel-time shift (< 90s / < 25%) along active trip must keep committed boat route instead of flipping")

    -- TAXIMAP_OPENED on a non-discover_fp leg records new nodes and keeps EventBus clean (no MarkDirty)
    _G.NumTaxiNodes = function() return 1 end
    _G.TaxiNodeName = function() return "Gadgetzan, Tanaris" end
    _G.TaxiNodeGetType = function() return "REACHABLE" end
    CR.Config.charDb.knownFlightNodes = {}
    CR.activeJourney = firstCommit
    CR.activeLegIdx = 1
    eb.dirty = nil
    local onEventFn = eb.frame and eb.frame.GetScript and eb.frame:GetScript("OnEvent")
    if onEventFn then
        onEventFn(eb.frame, "TAXIMAP_OPENED")
        assertEq(CR.Config.charDb.knownFlightNodes[39], true, "TAXIMAP_OPENED must record Gadgetzan [39]")
        assertEq(eb.dirty, nil, "TAXIMAP_OPENED must not mark EventBus dirty for full replan while picking flight")
    end

    oracle:ClearCache()
    _G.NumTaxiNodes = savedNumTaxi
    _G.TaxiNodeName = savedTaxiName
    _G.TaxiNodeGetType = savedTaxiType
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.activeJourney = savedJourney
    CR.activeLegIdx = savedLegIdx
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 73] Focused Dungeon Prep (prereqs + pickups + on-route completed turn-ins only)")
do
    local rs = CR.Solver.RouteSolver
    local lc = CR.Graph.LiveCollapse
    local sc = CR.Graph.SpatialCluster
    local oracle = CR.Navigation.TravelOracle

    local locBase = { uiMapID = 1446, instanceID = 1, x = -7150, y = -3750, npcID = 7771 }
    local locObj = { uiMapID = 1446, instanceID = 1, x = -7300, y = -3900 }
    local locFarSide = { uiMapID = 1446, instanceID = 1, x = -8400, y = -4500, npcID = 7774 }

    local qg73 = CR.Graph.QuestGraph:New():BuildFromRecords({
        [99731] = {
            questID = 99731,
            name = "Temple Tablet Prereq",
            minLevel = 50,
            questLevel = 52,
            reqFaction = "Alliance",
            starters = { locBase },
            finishers = { locBase },
            objectives = { { index = 1, text = "Tablet Rubric", itemCount = 3, locations = { locObj } } },
        },
        [99732] = {
            questID = 99732,
            name = "Into Sunken Vault",
            minLevel = 50,
            questLevel = 53,
            reqFaction = "Alliance",
            isDungeon = true,
            dungeonID = 1477,
            prereqAll = { 99731 },
            starters = { locBase },
            finishers = { locBase },
            objectives = {},
        },
        [99733] = {
            questID = 99733,
            name = "Completed En-Route Dropoff",
            minLevel = 48,
            questLevel = 51,
            reqFaction = "Alliance",
            starters = { locBase },
            finishers = { locBase },
            objectives = {},
        },
        [99734] = {
            questID = 99734,
            name = "Unrelated Pickup Quest",
            minLevel = 49,
            questLevel = 52,
            reqFaction = "Alliance",
            starters = { locBase },
            finishers = { locBase },
            objectives = { { index = 1, text = "Unrelated Glands", itemCount = 6, locations = { locObj } } },
        },
        [99735] = {
            questID = 99735,
            name = "Unrelated Active Grind",
            minLevel = 50,
            questLevel = 52,
            reqFaction = "Alliance",
            starters = { locFarSide },
            finishers = { locFarSide },
            objectives = { { index = 1, text = "Far Beetles", itemCount = 10, locations = { locFarSide } } },
        },
    })

    local snap73 = {
        level = 54,
        faction = "Alliance",
        position = locBase,
        activeQuests = {
            [99733] = { questID = 99733, title = "Completed En-Route Dropoff", isComplete = true, objectives = {} },
            [99735] = { questID = 99735, title = "Unrelated Active Grind", isComplete = false, objectives = { { text = "0/10 Far Beetles", numFulfilled = 0, numRequired = 10, finished = false } } },
        },
        completedQuests = {},
        knownSpells = {},
        knownFlightNodes = {},
    }

    local col73 = lc:Collapse(qg73, snap73, { targetSet = {} })
    local clu73 = sc:Build(col73, true)
    local plan73 = rs:CreateSolveJob(col73, clu73, snap73, {
        mode = "dungeon_prep",
        selectedDungeonID = 1477,
        targetSubMode = "recommended",
    }, oracle):RunToCompletion()

    local seen73 = {}
    for _, n in ipairs(plan73.orderedNodes or {}) do
        seen73[n.id] = true
    end
    assertTrue(seen73["obj:99731:1"] == true, "Dungeon Prep must include outside prereq objective 99731")
    assertTrue(seen73["pickup:99732"] == true, "Dungeon Prep must include dungeon quest pickup 99732")
    assertTrue(seen73["turnin:99733"] == true, "Dungeon Prep must weave on-route completed quest turn-in 99733")
    assertEq(seen73["pickup:99734"], nil, "Dungeon Prep must NOT weave unrelated new pickup 99734")
    assertEq(seen73["obj:99735:1"], nil, "Dungeon Prep must NOT include unrelated incomplete active quest 99735")

    -- StabilizePlan must also purge stale unrelated pickup/objective nodes from an older committed plan
    local staleCommitted = {
        mode = "dungeon_prep",
        dungeonID = 1477,
        modeSignature = plan73.modeSignature,
        orderedNodes = {
            qg73.nodes["obj:99735:1"],
            qg73.nodes["pickup:99734"],
            qg73.nodes["pickup:99731"],
            qg73.nodes["obj:99731:1"],
        },
    }
    local stabilized73 = rs:StabilizePlan(staleCommitted, plan73, col73, snap73, {
        modeSignature = plan73.modeSignature,
        oracle = oracle,
    })
    local stabSeen = {}
    for _, n in ipairs(stabilized73.orderedNodes or {}) do
        stabSeen[n.id] = true
    end
    assertEq(stabSeen["obj:99735:1"], nil, "StabilizePlan in dungeon_prep must prune stale unrelated active objectives")
    assertEq(stabSeen["pickup:99734"], nil, "StabilizePlan in dungeon_prep must prune stale unrelated pickups")
end

print("[Test 74] Lock automatic routing changes during taxi/boat/tram transit and resume on arrival")
do
    local eb = CR.EventBus
    local cap = CR.Compat.CharacterAPI
    local oracle = CR.Navigation.TravelOracle

    local savedUnitOnTaxi = _G.UnitOnTaxi
    local savedTimer = _G.C_Timer
    local savedGetPos = cap.GetPosition
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedJourney = CR.activeJourney
    local savedLegIdx = CR.activeLegIdx
    local savedDirty = eb.dirty
    local savedWasTransit = eb._wasInTransit
    local savedDeferred = eb._deferredTransitReason
    local savedForce = eb._pendingForceReplan
    local savedTimerPending = eb.timerPending
    local savedLockedItin = oracle._lockedItinerary
    local savedDispatch = eb.DispatchPlan

    local dispatchCalls = 0
    eb.DispatchPlan = function() dispatchCalls = dispatchCalls + 1 end
    _G.C_Timer = nil

    local posKal = { uiMapID = 1413, instanceID = 1, x = -990, y = -3820, mapX = 63.6, mapY = 38.6 }
    local posEK = { uiMapID = 1434, instanceID = 0, x = -14280, y = 550, mapX = 25.9, mapY = 73.1 }
    local curPos = posKal
    local onTaxiFlag = false
    cap.GetPosition = function() return curPos end
    _G.UnitOnTaxi = function() return onTaxiFlag end

    CR.currentPlan = { orderedNodes = { { id = "pickup:9999", kind = "pickup", questID = 9999 } } }
    CR.lastSnapshot = { position = posKal, onTaxi = false, activeQuests = {} }
    CR.activeJourney = { mode = "walk", legs = { { kind = "walk", from = posKal, to = posKal } } }
    CR.activeLegIdx = 1
    eb.dirty = nil
    eb._wasInTransit = nil
    eb._deferredTransitReason = nil
    eb._pendingForceReplan = nil
    eb.timerPending = nil

    local onEventFn = eb.frame and eb.frame.GetScript and eb.frame:GetScript("OnEvent")

    -- 1. On Flight Path: automatic MarkDirty, ZONE_CHANGED_NEW_AREA, PLAYER_CONTROL_LOST are suppressed
    onTaxiFlag = true
    local inTr, trKind = eb:IsInTransit()
    assertEq(inTr, true, "IsInTransit must return true while on taxi")
    assertEq(trKind, "taxi", "IsInTransit kind must be 'taxi' while on taxi")

    eb:MarkDirty("proximity_step", true)
    assertEq(eb.dirty, nil, "Automatic MarkDirty during taxi flight must NOT set dirty")
    assertEq(eb._wasInTransit, true, "Suppressed automatic update must flag _wasInTransit = true")
    assertEq(eb._deferredTransitReason, "proximity_step", "Deferred reason must record proximity_step")

    if onEventFn then
        onEventFn(eb.frame, "PLAYER_CONTROL_LOST")
        assertEq(eb.dirty, nil, "PLAYER_CONTROL_LOST must not dirty route")
        onEventFn(eb.frame, "ZONE_CHANGED_NEW_AREA")
        assertEq(eb.dirty, nil, "ZONE_CHANGED_NEW_AREA mid-flight must defer rather than dirty route")
        assertEq(eb._deferredTransitReason, "ZONE_CHANGED_NEW_AREA", "Zone crossing mid-flight updates deferred reason")
    end

    -- 2. Deliberate user-initiated actions still bypass transit lock
    eb:MarkDirty("skip_step", true)
    assertEq(eb.dirty, true, "Explicit skip_step must still be allowed during flight")
    eb.dirty = nil
    eb:MarkDirty("return_to_auto", true)
    assertEq(eb.dirty, true, "Explicit return_to_auto must still be allowed during flight")
    eb.dirty = nil
    eb._pendingForceReplan = nil

    -- 3. Landing from Flight Path (PLAYER_CONTROL_GAINED) unlocks & flushes deferred route change
    onTaxiFlag = false
    oracle._lockedItinerary = { targetKey = "dummy", plan = CR.activeJourney }
    if onEventFn then
        onEventFn(eb.frame, "PLAYER_CONTROL_GAINED")
    else
        eb:OnTransitEnded(curPos)
    end
    assertEq(eb._wasInTransit, nil, "Landing must clear _wasInTransit")
    assertEq(eb._deferredTransitReason, nil, "Landing must clear _deferredTransitReason")
    assertEq(oracle._lockedItinerary, nil, "Landing must release TravelOracle._lockedItinerary")
    assertEq(eb.dirty, true, "Landing after deferred events must flush MarkDirty cleanly")

    -- 4. Cross-continent boat (Ratchet -> Booty Bay): locked until player arrives on Eastern Kingdoms (instanceID == 0)
    eb.dirty = nil
    CR.activeJourney = {
        mode = "boat",
        legs = {
            { kind = "boat", label = "Boat: Ratchet -> Booty Bay", from = posKal, to = posEK, seconds = 250 },
        },
    }
    CR.activeLegIdx = 1
    curPos = posKal
    local boatIn, boatKind = eb:IsInTransit(curPos)
    assertEq(boatIn, true, "Cross-continent boat leg on origin continent (instanceID=1) must be in transit")
    assertEq(boatKind, "boat", "Boat leg transit kind must be 'boat'")
    eb:MarkDirty("ZONE_CHANGED_NEW_AREA", false)
    assertEq(eb.dirty, nil, "Boat ride before continent arrival must suppress automatic MarkDirty")

    curPos = posEK
    local boatArrived, _ = eb:IsInTransit(curPos)
    assertEq(boatArrived, false, "Reaching destination continent (instanceID=0) must unlock boat transit")
    eb:OnTransitEnded(curPos)
    assertEq(eb.dirty, true, "Arriving on destination continent must flush deferred route change")

    -- 5. Same-continent tram (Ironforge -> Stormwind): locked mid-ride (> 60y), unlocks at <= 60y from Stormwind end
    eb.dirty = nil
    eb._wasInTransit = nil
    eb._deferredTransitReason = nil
    local tramIF = { uiMapID = 1455, instanceID = 0, x = -4835, y = -1320 }
    local tramSW = { uiMapID = 1453, instanceID = 0, x = -8360, y = 520 }
    local tramMid = { uiMapID = 1455, instanceID = 0, x = -6500, y = -400 }
    CR.activeJourney = {
        mode = "tram",
        legs = {
            { kind = "tram", label = "Deeprun Tram: Ironforge -> Stormwind", from = tramIF, to = tramSW, seconds = 95 },
        },
    }
    CR.activeLegIdx = 1
    local tramIn, tramKind = eb:IsInTransit(tramMid)
    assertEq(tramIn, true, "Same-continent tram mid-ride (>60y from end) must be in transit")
    assertEq(tramKind, "tram", "Tram transit kind must be 'tram'")
    local tramDone = eb:IsInTransit({ uiMapID = 1453, instanceID = 0, x = -8340, y = 515 })
    assertEq(tramDone, false, "Arriving within 60y of tram destination must unlock transit")

    -- Restore globals & state
    _G.UnitOnTaxi = savedUnitOnTaxi
    _G.C_Timer = savedTimer
    cap.GetPosition = savedGetPos
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.activeJourney = savedJourney
    CR.activeLegIdx = savedLegIdx
    eb.dirty = savedDirty
    eb._wasInTransit = savedWasTransit
    eb._deferredTransitReason = savedDeferred
    eb._pendingForceReplan = savedForce
    eb.timerPending = savedTimerPending
    oracle._lockedItinerary = savedLockedItin
    eb.DispatchPlan = savedDispatch
end

print("[Test 75] One-way Auberdine->Menethil->Southshore loop, Steamwheedle/Feathermoon/Skyships & char flight persistence")
do
    local oracle = CR.Navigation.TravelOracle
    local net = CR.Navigation.TravelNetwork
    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedCustomNode = net.FLIGHT_NODES[9876]

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = nil, nil
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    oracle:ClearCache()

    local function FindTransportLabel75(journey, kind)
        for _, l in ipairs((journey and journey.legs) or {}) do
            if l.kind == kind then return l.label end
        end
        return nil
    end

    local posAub = { uiMapID = 1439, instanceID = 1, x = 6400, y = 610, mapX = 32.4, mapY = 43.8 }
    local posMen = { uiMapID = 1437, instanceID = 0, x = -3720, y = -640, mapX = 4.6, mapY = 57.2 }
    local posSS  = { uiMapID = 1424, instanceID = 0, x = -1010, y = -615, mapX = 52.5, mapY = 64.0 }
    local posStm = { uiMapID = 1446, instanceID = 1, x = -6920, y = -4780, mapX = 68.5, mapY = 23.5 }
    local posPwf = { uiMapID = 2548, instanceID = 0, x = -8175, y = -5342, mapX = 77.1, mapY = 52.9 }
    local posFeaI = { uiMapID = 1444, instanceID = 1, x = -4390, y = 3290, mapX = 31.0, mapY = 43.5 }
    local posFeaM = { uiMapID = 1444, instanceID = 1, x = -4345, y = 2420, mapX = 43.3, mapY = 42.8 }
    local posVal = { uiMapID = 2521, instanceID = 2521, x = 66.63, y = 79.94, mapX = 66.63, mapY = 79.94, coordSpace = "map" }
    local posDal = { uiMapID = 1416, instanceID = 0, x = 510, y = 210, mapX = 12.3, mapY = 56.3 }
    local posSky = { uiMapID = 1412, instanceID = 1, x = -650, y = 680, mapX = 31.5, mapY = 32.5 }

    local snap75 = { flavor = "forever", faction = "Alliance", knownFlightNodes = {}, knownSpells = {}, hearthReady = false }
    local snap75H = { flavor = "forever", faction = "Horde", knownFlightNodes = {}, knownSpells = {}, hearthReady = false }

    -- 1) One-way 3-stop Alliance loop: Auberdine -> Menethil -> Southshore -> Auberdine
    assertEq(FindTransportLabel75(oracle:PlanJourney(posAub, posMen, snap75), "boat"),
        "Boat: Auberdine -> Menethil Harbor", "Auberdine -> Menethil must use forward loop boat")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posMen, posSS, snap75), "boat"),
        "Boat: Menethil Harbor -> Southshore", "Menethil -> Southshore must use forward loop boat")
    oracle:ClearCache()
    local jSSMen = oracle:PlanJourney(posSS, posMen, snap75)
    assertEq(FindTransportLabel75(jSSMen, "boat"), nil,
        "Southshore -> Menethil must NOT ride loop boat backwards")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posSS, posAub, snap75), "boat"),
        "Boat: Southshore -> Auberdine", "Southshore -> Auberdine must use return loop leg")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posAub, posSS, snap75), "boat"),
        "Boat: Auberdine -> Southshore (via Menethil)", "Auberdine -> Southshore must stay aboard through Menethil")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posMen, posAub, snap75), "boat"),
        "Boat: Menethil Harbor -> Auberdine (via Southshore)", "Menethil -> Auberdine must ride via Southshore (not backwards)")

    -- 2) Steamwheedle <-> Powderfuse Port, Feathermoon Ferry, Valanaar Skyships
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posStm, posPwf, snap75), "boat"),
        "Boat: Steamwheedle Port -> Powderfuse Port", "Steamwheedle -> Powderfuse must use boat")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posPwf, posStm, snap75), "boat"),
        "Boat: Powderfuse Port -> Steamwheedle Port", "Powderfuse -> Steamwheedle must use boat")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posFeaI, posFeaM, snap75), "boat"),
        "Ferry: Feathermoon Isle -> Feralas Mainland", "Feathermoon Isle -> Mainland must use ferry")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posFeaM, posFeaI, snap75), "boat"),
        "Ferry: Feralas Mainland -> Feathermoon Isle", "Feathermoon Mainland -> Isle must use ferry")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posVal, posDal, snap75), "zeppelin"),
        "Skyship: Valanaar Skydocks -> Dalaran", "Alliance Valanaar -> Dalaran must use skyship")
    oracle:ClearCache()
    assertEq(FindTransportLabel75(oracle:PlanJourney(posVal, posSky, snap75H), "zeppelin"),
        "Skyship: Valanaar Skydocks -> Skywatcher Plateau", "Horde Valanaar -> Skywatcher Plateau must use skyship")

    -- 3) Capital FP fallback on unobserved continent fixes Booty Bay -> Stormwind vs Moonglade Druid port
    oracle:ClearCache()
    local posBB = { uiMapID = 1434, instanceID = 0, x = -14474, y = 466, mapX = 27.5, mapY = 77.7 }
    local posSW = { uiMapID = 1453, instanceID = 0, x = -8840, y = 620, mapX = 63.0, mapY = 73.0 }
    local snapBB = {
        flavor = "forever",
        level = 56,
        faction = "Alliance",
        classFile = "DRUID",
        allowCapitalFlightFallback = true,
        knownSpells = { [18960] = true },
        knownFlightNodes = { [26] = true, [27] = true, [49] = true }, -- only Kalimdor observed so far
        hearthReady = false,
    }
    local jBBtoSW = oracle:PlanJourney(posBB, posSW, snapBB)
    assertTrue(jBBtoSW.mode == "taxi" or jBBtoSW.mode == "discover_fp",
        "Booty Bay -> Stormwind must fly direct via Stormwind capital fallback instead of Teleport: Moonglade (got mode=" .. tostring(jBBtoSW.mode) .. ")")
    assertTrue(FindTransportLabel75(jBBtoSW, "taxi") ~= nil and FindTransportLabel75(jBBtoSW, "taxi"):find("Stormwind", 1, true) ~= nil,
        "Booty Bay -> Stormwind flight leg must target Stormwind")

    -- Once EK is explicitly observed without Stormwind [2], capital fallback stops assuming [2]
    CR.Config.charDb.observedFlightContinents = { [0] = true }
    assertEq(net:IsFlightNodeKnown(net.FLIGHT_NODES[2], snapBB), false,
        "Observed EK without Stormwind must not fall back to Stormwind capital FP")

    -- 4) Observed flight duration & persisted custom Forever nodes
    assertEq(net:RecordObservedFlightDuration(19, 2, 168), true, "RecordObservedFlightDuration must accept valid duration")
    assertEq(net:EstimateFlightDuration(net.FLIGHT_NODES[19], net.FLIGHT_NODES[2]), 168,
        "EstimateFlightDuration must prefer persisted observed duration (168s)")

    CR.Config.charDb.discoveredFlightNodes = {
        [9876] = {
            nodeID = 9876, name = "Zephras Harbor", faction = "Neutral",
            uiMapID = 2521, instanceID = 2521, x = 200, y = 300, mapX = 45.0, mapY = 55.0,
        },
    }
    net.FLIGHT_NODES[9876] = nil
    local restoredCount = net:RestorePersistedNodes()
    assertTrue(restoredCount >= 1 and net.FLIGHT_NODES[9876] ~= nil and net.FLIGHT_NODES[9876].name == "Zephras Harbor",
        "RestorePersistedNodes must reload persisted Forever flight masters into TravelNetwork.FLIGHT_NODES")

    net.FLIGHT_NODES[9876] = savedCustomNode
    oracle:ClearCache()
    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
end

print("[Test 76] Dungeon Prep Excludes Missing-Item Drops & Interior-Only Pickups")
do
    local dp = CR.Solver.DungeonPrep
    local rs = CR.Solver.RouteSolver
    local snapshot = {
        flavor = "forever",
        level = 55,
        faction = "Alliance",
        raceID = 4,
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1435, instanceID = 0, x = -10450, y = -3820, mapX = 69.9, mapY = 53.5 },
        activeQuests = {},
        completedQuests = {},
        reputations = {},
        bagItems = {},
        questLogCap = 25,
        questLogCount = 0,
        freeLogSlots = 25,
    }

    -- Case A: Sunken Temple (1477) without Essence of Eranikus starter item (10454) in bags
    local records = CR.Providers.Registry:CollectQuests(snapshot, { dungeonID = 1477 })
    local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
    local collapsedNoItem = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    assertEq(collapsedNoItem.nodeStates["pickup:3373"].status, "locked",
        "pickup:3373 must be locked when starter item 10454 is not in bags")
    assertEq(collapsedNoItem.nodeStates["pickup:3373"].reason, "missing_starter_item:10454",
        "pickup:3373 lock reason must be missing_starter_item:10454")

    local specNoItem = dp:BuildPlanSpec(graph, collapsedNoItem, 1477, snapshot)
    assertEq(specNoItem.dungeonPickupOnlySet[3373], nil,
        "DungeonPrep:BuildPlanSpec must exclude Q[3373] when item 10454 is missing from bags")
    for _, qID in ipairs(specNoItem.missingDungeonQuests) do
        assertTrue(qID ~= 3373, "missingDungeonQuests must not contain Q[3373] without item 10454")
    end

    local clustersNoItem = CR.Graph.SpatialCluster:Build(collapsedNoItem, true)
    local planNoItem = rs:CreateSolveJob(collapsedNoItem, clustersNoItem, snapshot, {
        mode = "dungeon_prep",
        targetSubMode = "focused",
        selectedDungeonID = 1477,
    }):RunToCompletion()
    assertTrue(planNoItem and #planNoItem.orderedNodes >= 2, "Sunken Temple prep plan must still include outdoor pickups + entrance")
    assertNotContainsNode(planNoItem.orderedNodes, "pickup:3373",
        "Dungeon Prep route must NOT include pickup:3373 when Essence of Eranikus (10454) is not in bags")
    assertEq(planNoItem.orderedNodes[#planNoItem.orderedNodes].id, "dungeon:1477",
        "Sunken Temple prep plan must still end at dungeon:1477")

    -- StabilizePlan must purge stale pickup:3373 if it existed in a previously committed plan
    local stalePrev = {
        mode = "dungeon_prep",
        dungeonID = 1477,
        modeSignature = rs:ComputeModeSignature(planNoItem),
        originInstanceID = 0,
        orderedNodes = { graph.nodes["pickup:3373"], graph.nodes["pickup:1475"], specNoItem.entranceNode },
    }
    local stabilizedNoItem = rs:StabilizePlan(stalePrev, planNoItem, collapsedNoItem, snapshot, {
        modeSignature = stalePrev.modeSignature,
    })
    assertNotContainsNode(stabilizedNoItem.orderedNodes, "pickup:3373",
        "StabilizePlan must purge stale pickup:3373 when item 10454 is not in bags")

    -- ListDungeons missingCount without item 10454 vs with item 10454
    local listNoItem = dp:ListDungeons(snapshot, graph, { includeAll = true, collapsed = collapsedNoItem })
    local stEntryNoItem = nil
    for _, d in ipairs(listNoItem) do if d.id == 1477 then stEntryNoItem = d; break end end
    assertTrue(stEntryNoItem ~= nil, "Sunken Temple must appear in ListDungeons")

    -- Case B: Sunken Temple (1477) WITH Essence of Eranikus starter item (10454) in bags
    snapshot.bagItems = { [10454] = 1 }
    local collapsedWithItem = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {})
    assertEq(collapsedWithItem.nodeStates["pickup:3373"].status, "ready",
        "pickup:3373 must be ready when starter item 10454 is in bags")

    local specWithItem = dp:BuildPlanSpec(graph, collapsedWithItem, 1477, snapshot)
    assertEq(specWithItem.dungeonPickupOnlySet[3373], true,
        "DungeonPrep:BuildPlanSpec must include Q[3373] when item 10454 is in bags")

    local clustersWithItem = CR.Graph.SpatialCluster:Build(collapsedWithItem, true)
    local planWithItem = rs:CreateSolveJob(collapsedWithItem, clustersWithItem, snapshot, {
        mode = "dungeon_prep",
        targetSubMode = "focused",
        selectedDungeonID = 1477,
    }):RunToCompletion()
    assertContainsNode(planWithItem.orderedNodes, "pickup:3373",
        "Dungeon Prep route MUST include pickup:3373 when Essence of Eranikus (10454) is actually in bags")

    local listWithItem = dp:ListDungeons(snapshot, graph, { includeAll = true, collapsed = collapsedWithItem })
    local stEntryWithItem = nil
    for _, d in ipairs(listWithItem) do if d.id == 1477 then stEntryWithItem = d; break end end
    assertTrue(stEntryWithItem ~= nil, "Sunken Temple must appear in ListDungeons with item")
    assertEq(stEntryWithItem.missingCount, stEntryNoItem.missingCount + 1,
        "Sunken Temple missingCount must increase by 1 only once item 10454 is in bags")

    -- Case C: Interior-only dungeon quest without starter location or starter item (e.g. Gnomeregan Q[2904] A Fine Mess)
    local gnoSnap = {
        flavor = "forever",
        level = 30,
        faction = "Alliance",
        raceID = 4,
        raceFile = "NightElf",
        classFile = "DRUID",
        position = { uiMapID = 1426, instanceID = 0, x = -5160, y = 920, mapX = 24.9, mapY = 35.0 },
        activeQuests = {},
        completedQuests = {},
        reputations = {},
        bagItems = {},
        questLogCap = 25,
        questLogCount = 0,
        freeLogSlots = 25,
    }
    local gnoRecords = CR.Providers.Registry:CollectQuests(gnoSnap, { dungeonID = 721 })
    local gnoGraph = CR.Graph.QuestGraph:New():BuildFromRecords(gnoRecords)
    local gnoCol = CR.Graph.LiveCollapse:Collapse(gnoGraph, gnoSnap, {})
    assertEq(gnoCol.nodeStates["pickup:2904"].status, "locked", "Interior-only pickup:2904 must be locked")
    assertEq(gnoCol.nodeStates["pickup:2904"].reason, "no_starter_location", "pickup:2904 reason must be no_starter_location")

    local gnoSpec = dp:BuildPlanSpec(gnoGraph, gnoCol, 721, gnoSnap)
    assertEq(gnoSpec.dungeonPickupOnlySet[2904], nil,
        "DungeonPrep:BuildPlanSpec must exclude interior-only Q[2904] with no starter location")
    local gnoClusters = CR.Graph.SpatialCluster:Build(gnoCol, true)
    local gnoPlan = rs:CreateSolveJob(gnoCol, gnoClusters, gnoSnap, {
        mode = "dungeon_prep",
        targetSubMode = "focused",
        selectedDungeonID = 721,
    }):RunToCompletion()
    assertNotContainsNode(gnoPlan.orderedNodes, "pickup:2904",
        "Gnomeregan Dungeon Prep must NOT include interior-only pickup:2904")
end

print("[Test 77] Same-Continent Flight Hub Stability, Proximity Switch-Back & Curved Path-Length ETA")
do
    local net = CR.Navigation.TravelNetwork
    local oracle = CR.Navigation.TravelOracle
    local tp = CR.Navigation.TerrainPathfinder
    local arr = CR.Navigation.Arrow
    oracle:ClearCache()

    -- 1) Nethergarde Keep [45] vs Lakeshire [5] -> Stormwind [2] stability & proximity override
    local snap = {
        faction = "Alliance",
        level = 56,
        knownFlightNodes = { [2] = true, [5] = true, [45] = true, [4] = true },
        hearthReady = false,
    }
    local n2 = net.FLIGHT_NODES[2]
    local posST = { uiMapID = 1435, instanceID = 0, x = -10450, y = -3820, mapX = 69.9, mapY = 53.5 }
    local posSoSWest = { uiMapID = 1435, instanceID = 0, x = -10450, y = -2900, mapX = 35.0, mapY = 53.5 }
    local posNearNK = { uiMapID = 1419, instanceID = 0, x = -11080, y = -3400, mapX = 64.0, mapY = 23.0 }

    local j1 = oracle:PlanJourney(posST, n2, snap)
    local leg1Taxi = nil
    for _, lg in ipairs(j1.legs or {}) do
        if lg.kind == "taxi" then leg1Taxi = lg; break end
    end
    assertTrue(leg1Taxi ~= nil and leg1Taxi.originNode and leg1Taxi.originNode.nodeID == 45,
        "From Sunken Temple, must commit to Nethergarde Keep [45] -> Stormwind [2]")

    -- Moving onto SoS West road (where Lakeshire [5] is only ~15s faster) must preserve Nethergarde [45]
    local j2 = oracle:PlanJourney(posSoSWest, n2, snap)
    local leg2Taxi = nil
    for _, lg in ipairs(j2.legs or {}) do
        if lg.kind == "taxi" then leg2Taxi = lg; break end
    end
    assertTrue(leg2Taxi ~= nil and leg2Taxi.originNode and leg2Taxi.originNode.nodeID == 45,
        "Small (~15s) savings on SoS road must NOT flip committed Nethergarde Keep [45] route to Lakeshire [5]")

    -- Conversely, if committed to Lakeshire [5], walking right next to Nethergarde Keep [45] must trigger proximity replan & switch back
    oracle:ClearCache()
    local jLakeshire = oracle:PlanJourney(posSoSWest, n2, snap)
    local lkTaxi = nil
    for _, lg in ipairs(jLakeshire.legs or {}) do
        if lg.kind == "taxi" then lkTaxi = lg; break end
    end
    assertTrue(lkTaxi ~= nil and lkTaxi.originNode and lkTaxi.originNode.nodeID == 5,
        "Fresh plan from SoS West must choose Lakeshire [5] -> Stormwind [2]")
    assertEq(oracle:ShouldReplanJourney(jLakeshire, 1, posSoSWest, snap), false,
        "ShouldReplanJourney must stay false when Lakeshire [5] is still optimal")
    assertEq(oracle:ShouldReplanJourney(jLakeshire, 1, posNearNK, snap), true,
        "ShouldReplanJourney must return true when player moves next to Nethergarde Keep [45]")
    local jBackToNK = oracle:PlanJourney(posNearNK, n2, snap)
    local backTaxi = nil
    for _, lg in ipairs(jBackToNK.legs or {}) do
        if lg.kind == "taxi" then backTaxi = lg; break end
    end
    assertTrue(backTaxi ~= nil and backTaxi.originNode and backTaxi.originNode.nodeID == 45,
        "Standing next to Nethergarde Keep [45] must override hysteresis and switch back to Nethergarde Keep [45]")

    -- 2) Curved path-length distance & ETA in TerrainPathfinder + Arrow
    local curved = {
        { x = 0,   y = 0,   instanceID = 0, _isWorld = true },
        { x = 0,   y = 360, instanceID = 0, _isWorld = true },
        { x = 400, y = 360, instanceID = 0, _isWorld = true },
        { x = 400, y = 0,   instanceID = 0, _isWorld = true },
    }
    local straight = {
        { x = 0,   y = 0, instanceID = 0, _isWorld = true },
        { x = 400, y = 0, instanceID = 0, _isWorld = true },
    }
    assertTrue(math.abs(tp:ComputePolylineLength(curved) - 1120) < 0.1,
        "ComputePolylineLength must sum curved segments (1120y vs 400y straight-line)")
    local remStart = arr:ComputeRemainingPathDistance(curved, { x = 0, y = 0, instanceID = 0 }, curved[4])
    assertTrue(math.abs((remStart or 0) - 1120) < 0.1,
        "ComputeRemainingPathDistance from start must be 1120y")
    local remMid = arr:ComputeRemainingPathDistance(curved, { x = 200, y = 360, instanceID = 0 }, curved[4])
    assertTrue(math.abs((remMid or 0) - 560) < 0.1,
        "ComputeRemainingPathDistance from midpoint must be 560y")

    -- Arrow frame distText updates from straight 400y (0:36) to curved 1.1 km (1:40) on UpdatePolyline
    local savedFrame = arr.frame
    local savedTarget = arr.target
    local savedUnitPos = _G.UnitPosition
    local savedFacing = _G.GetPlayerFacing
    local savedUnitSpeed = _G.GetUnitSpeed
    local capturedDistText = nil
    local mockArrowTex = {
        _shown = true,
        Show = function(s) s._shown = true end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        SetVertexColor = function() end,
        SetTexCoord = function() end,
    }
    arr.frame = {
        _shown = true,
        Show = function(s) s._shown = true end,
        Hide = function(s) s._shown = false end,
        IsShown = function(s) return s._shown end,
        arrow = mockArrowTex,
        distText = { SetText = function(_, txt) capturedDistText = txt end },
        descText = { SetText = function() end },
    }
    _G.UnitPosition = function() return 0, 0, 0, 0 end
    _G.GetPlayerFacing = function() return 0 end
    _G.GetUnitSpeed = function() return 11.2, 11.2, 11.2, 11.2 end

    arr:SetTarget({
        pos = { x = 400, y = 0, instanceID = 0 },
        polyline = straight,
        title = "Curved Test",
        travelMode = "walk",
    })
    assertEq(capturedDistText, "400 yds (0:36)", "2-point fallback polyline must show direct 400 yds (0:36)")

    arr:UpdatePolyline(curved)
    assertEq(capturedDistText, "1.1 km (1:40)",
        "UpdatePolyline with curved smart path must immediately show remaining path length 1.1 km (1:40)")

    -- Decorative taxi Bezier arc must continue using direct flight distance rather than inflated arc length
    arr:SetTarget({
        pos = { x = 400, y = 0, instanceID = 0 },
        polyline = curved,
        title = "Taxi Arc Test",
        travelMode = "taxi",
    })
    assertEq(capturedDistText, "400 yds (0:13)",
        "Transport arc must still report direct distance rather than decorative Bezier arc length")

    arr.frame = savedFrame
    arr.target = savedTarget
    _G.UnitPosition = savedUnitPos
    _G.GetPlayerFacing = savedFacing
    _G.GetUnitSpeed = savedUnitSpeed
    oracle:ClearCache()
end

print("[Test 78] Connected Multi-Modal APSP Graph, Fiber Bundle Weaving, Deeprun Tram Lock & Tiered Switching Cost")
do
    local net = CR.Navigation.TravelNetwork
    local oracle = CR.Navigation.TravelOracle
    local eb = CR.EventBus
    local rs = CR.Solver.RouteSolver
    local qg = CR.Graph.QuestGraph
    local cap = CR.Compat.CharacterAPI
    local savedDB, savedCharDB = _G.ChronoRouteDB, _G.ChronoRouteCharDB
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedJourney = CR.activeJourney
    local savedLegIdx = CR.activeLegIdx
    local savedDirty = eb.dirty
    local savedWasTransit = eb._wasInTransit
    local savedDeferred = eb._deferredTransitReason
    local savedGetPos = cap.GetPosition

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = nil, nil
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    oracle:ClearCache()

    -- 1) Connected Multi-Modal Transit Graph (APSP) & multi-hop geodesics
    local snapAll = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        knownFlightNodes = { [2] = true, [6] = true, [7] = true, [14] = true, [19] = true, [26] = true, [27] = true, [45] = true, [66] = true },
        knownSpells = {},
        hearthReady = false,
    }
    local tg = oracle:GetTransitGraph(snapAll)
    assertTrue(tg ~= nil and tg.n >= 20 and #tg.edges >= 40,
        "GetTransitGraph must build connected vertex/edge graph over FPs and transports")
    assertTrue(tg.fpIndexByNodeID[2] ~= nil and tg.transportEndsById["tram_stormwind_ironforge"] ~= nil and tg.transportEndsById["portal_ruttheran_darnassus"] ~= nil,
        "Transit graph must index flight points, trams, boats, skyships, and portals")

    -- Multi-hop: Ironforge [6] -> Darnassus (Golothas) must chain across continents and exit through Rut'theran Portal Tree
    local posIF = { uiMapID = 1455, instanceID = 0, x = -4821.13, y = -1152.40, mapX = 55.9, mapY = 47.9 }
    local posDarn = { uiMapID = 1457, instanceID = 1, x = 9940.0, y = 2200.0, mapX = 56.6, mapY = 52.8 }
    local jIFDarn = oracle:PlanJourney(posIF, posDarn, snapAll)
    local hasPortalToDarn = false
    local hasEKtoKalBoat = false
    for _, lg in ipairs(jIFDarn.legs or {}) do
        if lg.kind == "portal" and lg.transportId == "portal_ruttheran_darnassus" then hasPortalToDarn = true end
        if lg.kind == "boat" then hasEKtoKalBoat = true end
    end
    assertTrue(hasEKtoKalBoat and hasPortalToDarn,
        "Ironforge -> Darnassus multi-hop APSP geodesic must chain EK->Kalimdor boat + Rut'theran Portal Tree")
    local estIFDarn, estIFDarnMode = oracle:EstimateTravelSeconds(posIF, posDarn, snapAll)
    assertTrue(math.abs(estIFDarn - jIFDarn.seconds) < 0.01 and estIFDarnMode == jIFDarn.mode,
        "EstimateTravelSeconds must match APSP PlanJourney seconds & mode on 3+ hop routes")

    -- Skyship multi-hop: Valanaar Skydocks (2521) -> Ironforge (1455) must chain Skyship -> Dalaran + EK travel
    oracle:ClearCache()
    local posValanaar = { uiMapID = 2521, instanceID = 2521, x = 58.0, y = 75.0, mapX = 58.0, mapY = 75.0, coordSpace = "map" }
    local jValIF = oracle:PlanJourney(posValanaar, posIF, snapAll)
    local hasSkyship = false
    for _, lg in ipairs(jValIF.legs or {}) do
        if lg.kind == "zeppelin" and lg.transportId == "skyship_valanaar_dalaran" then hasSkyship = true end
    end
    assertTrue(hasSkyship, "Valanaar Skydocks -> Ironforge must chain Skyship -> Dalaran into EK flight network")

    -- 2) Fiber Bundle projection (pi: Q -> M_travel) & Geodesic hub-fiber turn-in weaving
    local posSoS = { uiMapID = 1435, instanceID = 0, x = -10450, y = -3820, mapX = 69.9, mapY = 53.5 }
    local posIFCity = { uiMapID = 1455, instanceID = 0, x = -4835.0, y = -1320.0, mapX = 76.0, mapY = 51.0 }
    local posSWTurnin = { uiMapID = 1453, instanceID = 0, x = -8520.0, y = 620.0, mapX = 69.4, mapY = 40.4 }
    local snapTramCorridor = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        position = posSoS,
        knownFlightNodes = { [2] = true, [45] = true }, -- Fly Nethergarde->Stormwind, then Deeprun Tram -> Ironforge
        knownSpells = {},
        hearthReady = false,
        activeQuests = {
            [997801] = { questID = 997801, title = "Stormwind Report", isComplete = true, objectives = {} },
            [997802] = { questID = 997802, title = "Ironforge Delivery", isComplete = true, objectives = {} },
        },
        completedQuests = {},
        reputations = {},
    }
    oracle:ClearCache()
    local swHubProj = oracle:ProjectPointToHub(posSWTurnin, snapTramCorridor)
    assertTrue(swHubProj ~= nil and (swHubProj.hubId == "fp:2" or swHubProj.hubId == "tr:tram_stormwind_ironforge:from")
        and swHubProj.walkSec <= rs.FIBER_HUB_RADIUS_SEC,
        "Stormwind turn-in must project onto Stormwind transit hub fiber")

    local geoHubs = oracle:GetGeodesicHubs(posSoS, posIFCity, snapTramCorridor)
    local foundSWHalinGeo = false
    for _, h in ipairs(geoHubs) do
        if h.hubId == "fp:2" or h.hubId == "tr:tram_stormwind_ironforge:from" then foundSWHalinGeo = true end
    end
    assertTrue(foundSWHalinGeo, "SoS -> Ironforge geodesic (via Fly SW + Tram) must pass through Stormwind hub")

    local g78 = qg:New()
    g78:AddQuestRecord({
        questID = 997801,
        name = "Stormwind Report",
        minLevel = 50, questLevel = 55, zoneMapID = 1453,
        rewardXP = 3000, prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1435, instanceID = 0, x = -10450, y = -3820, coordSpace = "world", npcID = 1 } },
        finishers = { { uiMapID = 1453, instanceID = 0, x = posSWTurnin.x, y = posSWTurnin.y, mapX = posSWTurnin.mapX, mapY = posSWTurnin.mapY, coordSpace = "world", npcID = 2 } },
        objectives = {},
    })
    g78:AddQuestRecord({
        questID = 997802,
        name = "Ironforge Delivery",
        minLevel = 50, questLevel = 55, zoneMapID = 1455,
        rewardXP = 6000, prereqAll = {}, prereqAny = {}, exclusiveWith = {}, blockedAfter = {}, rewardRep = {},
        starters = { { uiMapID = 1435, instanceID = 0, x = -10450, y = -3820, coordSpace = "world", npcID = 1 } },
        finishers = { { uiMapID = 1455, instanceID = 0, x = posIFCity.x, y = posIFCity.y, mapX = posIFCity.mapX, mapY = posIFCity.mapY, coordSpace = "world", npcID = 3 } },
        objectives = {},
    })
    local col78 = CR.Graph.LiveCollapse:Collapse(g78, snapTramCorridor, {})
    local initialSeq = { g78.nodes["turnin:997802"] }
    local woven78 = rs:WeaveEnRouteTurninsAndPickups(initialSeq, posSoS, col78, snapTramCorridor, { mode = "auto", autoPreset = "leveling" }, oracle, {})
    assertEq(woven78[1].id, "turnin:997801",
        "Fiber bundle geodesic stopover must weave Stormwind turn-in onto SoS -> Stormwind -> Tram -> Ironforge route")
    assertEq(woven78[2].id, "turnin:997802",
        "Ironforge turn-in must remain Step 2 right after Stormwind hub stopover")

    -- 3) Deeprun Tram sub-instance (instanceID = 369, uiMapID = 2257) transit lock & plan stability
    assertEq(net:IsTransitSubInstance(369, 2257), true, "TravelNetwork must recognize Deeprun Tram sub-instance 369/2257")
    assertEq(net:IsTransitSubInstance(0, 1453), false, "Stormwind world map must not be flagged as transit sub-instance")

    local posInsideTram = { uiMapID = 2257, instanceID = 369, x = 50, y = 50, mapX = 50, mapY = 50 }
    CR.currentPlan = { orderedNodes = { g78.nodes["turnin:997802"] } }
    CR.lastSnapshot = snapTramCorridor
    -- Even on Leg 1 (walk to tram) entering instanceID 369 keeps transit locked
    CR.activeJourney = {
        mode = "tram",
        legs = {
            { kind = "walk", label = "Go to Deeprun Tram", from = posSWTurnin, to = posIFCity, seconds = 15 },
            { kind = "tram", transportId = "tram_stormwind_ironforge", label = "Deeprun Tram: Stormwind -> Ironforge", from = posSWTurnin, to = posIFCity, seconds = 95 },
        },
    }
    CR.activeLegIdx = 1
    eb.dirty = nil
    eb._wasInTransit = nil
    eb._deferredTransitReason = nil
    local tramLocked, tramKind = eb:IsInTransit(posInsideTram)
    assertEq(tramLocked, true, "Entering Deeprun Tram sub-instance (369) must lock IsInTransit")
    assertEq(tramKind, "tram", "Deeprun Tram sub-instance transit kind must be 'tram'")
    cap.GetPosition = function() return posInsideTram end
    eb:MarkDirty("ZONE_CHANGED_NEW_AREA", false)
    assertEq(eb.dirty, nil, "ZONE_CHANGED_NEW_AREA inside Deeprun Tram (369) must defer instead of replanning")

    -- StabilizePlan must NOT abandon EK committed plan while inside instanceID 369
    local prevEKPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = rs:ComputeModeSignature({ mode = "auto", autoPreset = "leveling" }),
        originInstanceID = 0,
        orderedNodes = { g78.nodes["turnin:997802"] },
    }
    local wrongFreshTramPlan = {
        mode = "auto",
        preset = "leveling",
        modeSignature = prevEKPlan.modeSignature,
        originInstanceID = 369,
        orderedNodes = { g78.nodes["turnin:997801"] },
    }
    local tramSnap = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        position = posInsideTram,
        knownFlightNodes = snapTramCorridor.knownFlightNodes,
        activeQuests = snapTramCorridor.activeQuests,
        completedQuests = {},
    }
    local stabTram = rs:StabilizePlan(prevEKPlan, wrongFreshTramPlan, col78, tramSnap, { modeSignature = prevEKPlan.modeSignature, oracle = oracle })
    assertEq(stabTram.orderedNodes[1].id, "turnin:997802",
        "StabilizePlan inside Deeprun Tram (369) must preserve committed EK destination plan")
    assertEq(eb:IsInTransit(posIFCity), false, "Exiting Deeprun Tram at Ironforge must release transit lock")

    -- 4) Principled Tiered Switching Cost ("Activation Energy") & Prefix Edit Distance
    local candTram = {
        seconds = 180,
        mode = "tram",
        legs = {
            { kind = "walk", from = posSWTurnin, to = { instanceID = 0, uiMapID = 1453, x = -8360, y = 520 }, seconds = 12 },
            { kind = "tram", transportId = "tram_stormwind_ironforge", direction = "fw", from = { instanceID = 0, uiMapID = 1453, x = -8360, y = 520 }, to = posIFCity, seconds = 95 },
        },
    }
    local candAltFP = {
        seconds = 140,
        mode = "taxi",
        legs = {
            { kind = "taxi", originNode = net.FLIGHT_NODES[2], destNode = net.FLIGHT_NODES[6], from = net.FLIGHT_NODES[2], to = net.FLIGHT_NODES[6], seconds = 140 },
        },
    }
    local posFarTram = { uiMapID = 1453, instanceID = 0, x = -8900, y = 520 } -- ~540y from SW Tram entrance
    local posNearTram = { uiMapID = 1453, instanceID = 0, x = -8400, y = 520 } -- ~40y (inside 150y final-approach lock!)
    local energyCrossFar, tierCrossFar = oracle:ComputeJourneySwitchingCost(candTram, candAltFP, posFarTram, { initialHubDist = 1000 })
    local energyCrossNear, _ = oracle:ComputeJourneySwitchingCost(candTram, candAltFP, posNearTram, { initialHubDist = 1000 })
    local energySameMode = oracle:ComputeJourneySwitchingCost(candAltFP, {
        seconds = 120,
        mode = "taxi",
        legs = { { kind = "taxi", originNode = net.FLIGHT_NODES[5], destNode = net.FLIGHT_NODES[6], from = net.FLIGHT_NODES[5], to = net.FLIGHT_NODES[6], seconds = 120 } },
    }, { uiMapID = 1433, instanceID = 0, x = -9800, y = -2235 }, { initialHubDist = 1000 })
    assertEq(tierCrossFar, 3, "Switching tram <-> taxi must be classified as Tier 3 cross-modality switch")
    assertTrue(energyCrossFar >= 210 and energyCrossFar > energySameMode,
        "Tier 3 cross-modality activation energy must exceed Tier 2 same-modality FP activation energy")
    assertTrue(energyCrossNear >= energyCrossFar + 150,
        "Final approach (<150y from committed tram/hub) must trigger strong commitment-horizon lock")

    local editSame, ratioSame = rs:ComputePrefixEditDistance({ g78.nodes["turnin:997801"], g78.nodes["turnin:997802"] }, { g78.nodes["turnin:997801"], g78.nodes["turnin:997802"] })
    local editDiff, ratioDiff = rs:ComputePrefixEditDistance({ g78.nodes["turnin:997801"], g78.nodes["turnin:997802"] }, { g78.nodes["turnin:997802"], g78.nodes["turnin:997801"] })
    assertEq(editSame, 0, "Identical route prefixes must have edit distance 0")
    assertTrue(editDiff == 2 and ratioDiff == 1.0, "Swapped 2-step prefix must report edit distance 2 (ratio 1.0)")

    -- EvaluatePlanSwitch rejects modest ~50s cross-zone switch (below Tier 2 + edit distance activation energy)
    local swLowGain = rs:EvaluatePlanSwitch({ g78.nodes["turnin:997802"] }, { g78.nodes["turnin:997801"] }, snapTramCorridor, oracle)
    assertEq(swLowGain.tier, 2, "Stormwind -> Ironforge switch must be classified as Tier 2 cross-zone")
    assertEq(swLowGain.shouldSwitch, false, "Modest cross-zone travel delta must not overcome Tier 2 + edit-distance activation energy")

    _G.ChronoRouteDB, _G.ChronoRouteCharDB = savedDB, savedCharDB
    CR.Config.db, CR.Config.charDb = nil, nil
    CR.Config:Init()
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.activeJourney = savedJourney
    CR.activeLegIdx = savedLegIdx
    eb.dirty = savedDirty
    eb._wasInTransit = savedWasTransit
    eb._deferredTransitReason = savedDeferred
    cap.GetPosition = savedGetPos
    oracle:ClearCache()
end

print("[Test 79] TerrainPathfinder Cave Approach (Ring 2, Ancient Egg Style) & Origin-Ledge Recovery")
do
    local tp = CR.Navigation.TerrainPathfinder
    local savedLibStub = _G.LibStub
    tp:ClearCache()

    -- Case 1: Deep cave goal (off-mesh within 20y of goal, walkable >= 22y toward player)
    local goalX, goalY = -300, -4000
    local playerX, playerY = -120, -4000
    local caveResult = nil
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return {
                ForeverNavigation = {
                    HasMap = function(inst) return inst == 0 end,
                    Height = function(inst, pt)
                        local dToGoal = math.sqrt((pt.x - goalX) ^ 2 + (pt.y - goalY) ^ 2)
                        if dToGoal <= 20 then return nil end
                        return 350
                    end,
                    Route = function(inst, from, to)
                        local dFrom = math.sqrt((from.x - goalX) ^ 2 + (from.y - goalY) ^ 2)
                        local dTo = math.sqrt((to.x - goalX) ^ 2 + (to.y - goalY) ^ 2)
                        if dFrom <= 20 or dTo <= 20 then
                            return { state = "no_path" }
                        end
                        return {
                            state = "ready",
                            path = {
                                { x = from.x, y = from.y, z = 350 },
                                { x = (from.x + to.x) * 0.5, y = from.y - 30, z = 350 },
                                { x = to.x, y = to.y, z = 350 },
                            },
                        }
                    end,
                },
            }
        end
    end

    local okCave = tp:RequestPath(
        { instanceID = 0, x = playerX, y = playerY },
        { instanceID = 0, x = goalX, y = goalY },
        { faction = "Alliance", level = 56 },
        {},
        function(norm) caveResult = norm end
    )
    assertEq(okCave, true, "Cave approach request must succeed")
    assertTrue(caveResult ~= nil and #caveResult >= 4, "Ring 2 cave approach must produce curved path + final cave goal vertex")
    assertEq(tp.lastUsedApproach, true, "Ring 2 cave approach must flag lastUsedApproach = true")
    assertTrue(math.abs(caveResult[#caveResult].x - goalX) < 0.1 and math.abs(caveResult[#caveResult].y - goalY) < 0.1,
        "Final normalized path vertex must reach the Ancient Egg cave objective position")

    -- Case 2: Player spawned/stepped onto off-mesh temple archway / ledge (off-mesh within 4y of origin)
    tp:ClearCache()
    local origX, origY = -120, -4000
    local destX, destY = -280, -4000
    local ledgeResult = nil
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return {
                ForeverNavigation = {
                    HasMap = function(inst) return inst == 0 end,
                    Height = function(inst, pt)
                        local dToOrig = math.sqrt((pt.x - origX) ^ 2 + (pt.y - origY) ^ 2)
                        if dToOrig <= 4 then return nil end
                        return 345
                    end,
                    Route = function(inst, from, to)
                        local dFromOrig = math.sqrt((from.x - origX) ^ 2 + (from.y - origY) ^ 2)
                        if dFromOrig <= 4 then
                            return { state = "unavailable", reason = "surface" }
                        end
                        return {
                            state = "ready",
                            path = {
                                { x = from.x, y = from.y, z = 345 },
                                { x = (from.x + to.x) * 0.5, y = from.y + 25, z = 345 },
                                { x = to.x, y = to.y, z = 345 },
                            },
                        }
                    end,
                },
            }
        end
    end

    local okLedge = tp:RequestPath(
        { instanceID = 0, x = origX, y = origY },
        { instanceID = 0, x = destX, y = destY },
        { faction = "Alliance", level = 56 },
        {},
        function(norm) ledgeResult = norm end
    )
    assertEq(okLedge, true, "Origin-ledge recovery request must succeed")
    assertTrue(ledgeResult ~= nil and #ledgeResult >= 4, "Origin-ledge recovery must snap off-mesh origin to walkable path")
    assertEq(tp.lastUsedApproach, true, "Origin-ledge recovery must flag lastUsedApproach = true")

    tp:ClearCache()
    _G.LibStub = savedLibStub
end

-- Test 80: Dead/Ghost smart terrain pathing & corpse world-coord resolution
do
    print("[Test 80] Dead/ghost walk-only journey, corpse worldX/worldY resolution, ghost waterWalking, joint off-mesh/Ring-3 recovery & combat-retry flush...")
    local oracle = CR.Navigation.TravelOracle
    local net = CR.Navigation.TravelNetwork
    local tp = CR.Navigation.TerrainPathfinder

    -- 1. Ghost Druid with Teleport: Moonglade, hearthReady, and known FPs must walk (no taxi/spell/hearth/discover_fp)
    local gyHinterlands = { uiMapID = 1425, instanceID = 0, x = 140, y = -3550 }
    local corpseJintha = { uiMapID = 1425, instanceID = 0, x = -280, y = -4100 }
    local ghostDruidSnap = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        classFile = "DRUID",
        isDead = false,
        isGhost = true,
        isDeadOrGhost = true,
        hearthReady = true,
        hearthBindLocation = "Theramore",
        hearthBindPos = { uiMapID = 1445, instanceID = 1, x = -3828, y = -4517 },
        knownSpells = { [18960] = true },
        knownFlightNodes = { [43] = true, [66] = true },
        allowCapitalFlightFallback = true,
    }
    oracle:ClearCache()
    local jGhost = oracle:PlanJourney(gyHinterlands, corpseJintha, ghostDruidSnap)
    assertEq(jGhost.mode, "walk", "Ghost PlanJourney must force walk mode (no taxi/spell/hearth)")
    assertEq(#jGhost.legs, 1, "Ghost PlanJourney must have a single ground walk leg")
    assertEq(jGhost.legs[1].kind, "walk", "Ghost leg kind must be 'walk' so EventBus runs TerrainPathfinder")

    -- 2. TravelNetwork:ToWorldPos honors corpsePos.worldX/worldY even when uiMapID is unmapped (e.g. cosmic map 947)
    local corpseWithWorld = {
        uiMapID = 947,
        instanceID = 0,
        x = 50,
        y = 50,
        mapX = 50,
        mapY = 50,
        coordSpace = "map",
        worldX = -285.5,
        worldY = -4120.25,
    }
    local resolvedCorpse = net:ToWorldPos(corpseWithWorld)
    assertTrue(resolvedCorpse ~= nil and resolvedCorpse._isWorld == true, "Corpse with worldX/worldY must resolve to _isWorld=true")
    assertEq(resolvedCorpse.instanceID, 0, "Corpse with worldX/worldY must preserve continent instanceID=0")
    assertTrue(math.abs(resolvedCorpse.x - (-285.5)) < 0.01 and math.abs(resolvedCorpse.y - (-4120.25)) < 0.01,
        "Corpse ToWorldPos must preserve exact worldX/worldY instead of 0..100 map coordinates")

    -- 3. TerrainPathfinder ghost options + joint off-mesh origin + Ring 3 cave recovery + data combat-retry flush
    local savedLibStub = _G.LibStub
    tp:Cancel()
    tp:ClearCache()

    local gyX, gyY = 200, -3500
    local caveCorpseX, caveCorpseY = 200, -4000
    local seenOpts = nil
    local dataUnavailableLeft = 1
    local combatRetryResult = nil

    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return {
                ForeverNavigation = {
                    HasMap = function(inst) return inst == 0 end,
                    Height = function(inst, pt)
                        local dGy = math.sqrt((pt.x - gyX) ^ 2 + (pt.y - gyY) ^ 2)
                        local dCave = math.sqrt((pt.x - caveCorpseX) ^ 2 + (pt.y - caveCorpseY) ^ 2)
                        if dGy <= 4 or dCave <= 80 then
                            return nil
                        end
                        return 350
                    end,
                    Route = function(inst, from, to, opts)
                        seenOpts = opts
                        if dataUnavailableLeft > 0 then
                            dataUnavailableLeft = dataUnavailableLeft - 1
                            return { state = "unavailable", reason = "data" }
                        end
                        local dGy = math.sqrt((from.x - gyX) ^ 2 + (from.y - gyY) ^ 2)
                        if dGy <= 4 then
                            return { state = "unavailable", reason = "surface" }
                        end
                        local dCave = math.sqrt((to.x - caveCorpseX) ^ 2 + (to.y - caveCorpseY) ^ 2)
                        if dCave <= 80 then
                            return { state = "no_path" }
                        end
                        return {
                            state = "ready",
                            path = {
                                { x = from.x, y = from.y, z = 350 },
                                { x = from.x - 40, y = (from.y + to.y) * 0.5, z = 350 },
                                { x = to.x, y = to.y, z = 350 },
                            },
                        }
                    end,
                },
            }
        end
    end

    -- Trigger initial request while map tiles still loading -> unavailable/data -> records _pendingCombatRetry
    local kGhost, _, _ = tp:ComputeDestKey({ instanceID = 0, x = caveCorpseX, y = caveCorpseY }, {}, { isGhost = true })
    local kLive, _, _ = tp:ComputeDestKey({ instanceID = 0, x = caveCorpseX, y = caveCorpseY }, {}, { isGhost = false })
    assertTrue(kGhost ~= kLive, "ComputeDestKey must separate ghost and live cache keys")

    tp:RequestPath(
        { instanceID = 0, x = gyX, y = gyY },
        { instanceID = 0, x = caveCorpseX, y = caveCorpseY },
        { faction = "Alliance", level = 56, isGhost = true, isDeadOrGhost = true },
        {},
        function(norm) combatRetryResult = norm end
    )
    assertTrue(tp._pendingCombatRetry ~= nil, "unavailable/data must schedule _pendingCombatRetry")
    assertEq(combatRetryResult, nil, "Initial blocked tile load must not fire callback yet")

    -- CheckOffPath standing still at graveyard must flush _pendingCombatRetry & recover joint off-mesh gy + 95y Ring 3 cave
    local flushed = tp:CheckOffPath(
        { instanceID = 0, x = gyX, y = gyY },
        { faction = "Alliance", level = 56, isGhost = true, isDeadOrGhost = true }
    )
    assertEq(flushed, true, "CheckOffPath must auto-flush _pendingCombatRetry even before moving 12y")
    assertTrue(seenOpts ~= nil and seenOpts.waterWalking == true and seenOpts.danger == false and seenOpts.profile == nil,
        "Ghost TerrainPathfinder must set waterWalking=true, danger=false, profile=nil")
    assertTrue(combatRetryResult ~= nil and #combatRetryResult >= 4,
        "Joint off-mesh graveyard + Ring 3 deep cave corpse must produce multi-vertex curved path")
    assertEq(tp.lastUsedApproach, true, "Joint graveyard/cave recovery must flag lastUsedApproach = true")

    tp:Cancel()
    tp:ClearCache()
    _G.LibStub = savedLibStub
end

-- Test 81: Official WoW flight path splines, multi-hop durations, live flight path recording & Steamwheedle <-> Powderfuse boat
do
    print("[Test 81] Official flight splines, multi-hop flight durations, live recording & Steamwheedle-Powderfuse boat...")
    local net = CR.Navigation.TravelNetwork
    local oracle = CR.Navigation.TravelOracle
    local arr = CR.Navigation.Arrow
    local eb = CR.EventBus

    CR.Config:Init()
    local savedCharDur = CR.Config.charDb.observedFlightDurations
    local savedCharPaths = CR.Config.charDb.observedFlightPaths
    local savedDbDur = CR.Config.db.observedFlightDurations
    local savedDbPaths = CR.Config.db.observedFlightPaths
    CR.Config.charDb.observedFlightDurations = {}
    CR.Config.charDb.observedFlightPaths = {}
    CR.Config.db.observedFlightDurations = {}
    CR.Config.db.observedFlightPaths = {}
    net:BumpGraphRevision()
    oracle:ClearCache()

    -- 1. CR.Data.FlightPaths loaded with EK (0) & Kalimdor (1) splines
    assertTrue(type(CR.Data and CR.Data.FlightPaths) == "table", "CR.Data.FlightPaths must be loaded")
    local swToIf = net:GetDirectFlightEdge(2, 6)
    assertTrue(swToIf ~= nil and type(swToIf.p) == "table" and #swToIf.p >= 8, "Stormwind -> Ironforge DB2 spline must exist with >= 4 vertices")
    assertTrue(net:GetDirectFlightEdge(19, 2) ~= nil, "Booty Bay -> Stormwind DB2 spline must exist")
    assertTrue(net:GetDirectFlightEdge(26, 27) ~= nil, "Auberdine -> Rut'theran DB2 spline must exist")

    -- 2. Stormwind [2] -> Ironforge [6] curved spline is longer than chord (~4352y -> 136s) and uses realistic spline time (~242s)
    local swNode = net.FLIGHT_NODES[2]
    local ifNode = net.FLIGHT_NODES[6]
    local swIfRoute = net:ComputeFlightRoute(swNode, ifNode, { faction = "Alliance" })
    assertTrue(swIfRoute ~= nil and swIfRoute.isRealPath == true, "Stormwind -> Ironforge must resolve as real spline route")
    assertTrue(type(swIfRoute.points) == "table" and #swIfRoute.points >= 4, "Stormwind -> Ironforge must have >= 4 spline vertices")
    assertTrue(swIfRoute.seconds >= 150 and swIfRoute.seconds <= 260,
        "Stormwind -> Ironforge flight duration must reflect real curved spline (got " .. tostring(swIfRoute.seconds) .. "s)")
    local chordDist = math.sqrt((swNode.x - ifNode.x) ^ 2 + (swNode.y - ifNode.y) ^ 2)
    assertTrue((swIfRoute.lengthYards or 0) > chordDist, "Real flight spline length must exceed straight-line chord")

    -- 3. Multi-hop flight (Booty Bay [19] -> Aerie Peak [43]) chains spline legs & sums real hop durations
    local bbNode = net.FLIGHT_NODES[19]
    local apNode = net.FLIGHT_NODES[43]
    local multiSnap = {
        faction = "Alliance",
        knownFlightNodes = { [19] = true, [2] = true, [6] = true, [7] = true, [14] = true, [16] = true, [43] = true },
    }
    local multiRoute = net:ComputeFlightRoute(bbNode, apNode, multiSnap)
    assertTrue(multiRoute ~= nil and multiRoute.isRealPath == true, "Booty Bay -> Aerie Peak must resolve multi-hop spline")
    assertTrue(type(multiRoute.hops) == "table" and #multiRoute.hops >= 3, "Booty Bay -> Aerie Peak must chain >= 3 nodes across hops")
    assertTrue(type(multiRoute.points) == "table" and #multiRoute.points >= 10, "Booty Bay -> Aerie Peak must concatenate >= 10 vertices")
    local rawEst = net:EstimateFlightDuration(bbNode, apNode, multiSnap)
    assertEq(rawEst, multiRoute.seconds, "EstimateFlightDuration must return multi-hop summed spline duration")

    -- 4. TravelOracle:GetFlightPathPolyline returns real spline + Arrow measures distance/ETA along spline
    local leg = { kind = "taxi", originNode = swNode, destNode = ifNode, from = swNode, to = ifNode, seconds = swIfRoute.seconds }
    local fPts, isReal = oracle:GetFlightPathPolyline(swNode, ifNode, leg, { faction = "Alliance" })
    assertEq(isReal, true, "GetFlightPathPolyline must return isReal=true for DB2 route")
    assertTrue(#fPts >= 4, "GetFlightPathPolyline must return real DB2 vertices")

    arr:SetTarget({
        pos = ifNode,
        polyline = fPts,
        title = "Fly from Stormwind to Ironforge",
        travelMode = "taxi",
        hasRealFlightPath = isReal,
    })
    local midIdx = math.max(2, math.floor(#fPts / 2))
    local midPt = fPts[midIdx]
    local aim = arr:ComputeSteeringTarget(arr.target.worldPolyline, midPt, 32, 0, "taxi", arr.target.polylineCumRem)
    assertTrue(aim ~= nil and type(aim.pathRemainingDist) == "number", "Arrow steering must compute remaining distance along flight spline")
    local chordRem = math.sqrt((ifNode.x - midPt.x) ^ 2 + (ifNode.y - midPt.y) ^ 2)
    assertTrue(aim.pathRemainingDist >= chordRem - 5, "Remaining flight spline distance must be >= chord distance to Ironforge")

    -- 5. Live flight path recording for custom Forever nodes (Summit of Eternity [559] -> Talonbranch Glade [65])
    local hyjalNode = net.FLIGHT_NODES[559]
    local talonNode = net.FLIGHT_NODES[65]
    local fbPts, fbReal = net:GetFlightPolyline(hyjalNode, talonNode, { faction = "Alliance" })
    assertEq(fbReal, false, "Custom Forever route 559->65 starts with isReal=false before flight observation")
    assertEq(fbPts, nil, "Unobserved custom route must return nil spline so GetFlightPathPolyline falls back to arc")

    local savedTime = _G.GetTime
    local nowT = 1000
    _G.GetTime = function() return nowT end
    local recSamples = {
        { instanceID = 1, x = 5620, y = -3250 },
        { instanceID = 1, x = 5780, y = -2800 },
        { instanceID = 1, x = 6020, y = -2380 },
        { instanceID = 1, x = 6204, y = -1951 },
    }
    eb._activeFlightStart = {
        at = 1000,
        lastSampleAt = 1000,
        originNodeID = 559,
        samples = { { instanceID = 1, x = 5620, y = -3250 } },
    }
    for si = 2, #recSamples do
        nowT = nowT + 10
        assertEq(eb:SampleActiveFlightPosition(recSamples[si]), true, "SampleActiveFlightPosition must capture airborne samples >= 60y")
    end
    nowT = 1094
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    CR.currentPlan = nil
    CR.lastSnapshot = { faction = "Alliance" }
    eb:OnTransitEnded({ uiMapID = 1448, instanceID = 1, x = 6204, y = -1951 })
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    _G.GetTime = savedTime

    local recPts, recReal, recSec = net:GetFlightPolyline(hyjalNode, talonNode, { faction = "Alliance" })
    assertEq(recReal, true, "Observed custom Forever flight must promote to real recorded spline")
    assertTrue(type(recPts) == "table" and #recPts >= 3, "Recorded flight spline must persist simplified waypoints")
    assertEq(recSec, 94, "Recorded flight spline must retain observed duration (94s)")
    assertEq(net:EstimateFlightDuration(hyjalNode, talonNode, { faction = "Alliance" }), 94,
        "EstimateFlightDuration must return observed duration for recorded custom route")

    -- 6. Steamwheedle Port <-> Powderfuse Port has NO flight points and uses 90s Forever boat coords
    local steamDock = { uiMapID = 1446, instanceID = 1, x = 68.58, y = 22.99, mapX = 68.58, mapY = 22.99, coordSpace = "map" }
    local powderDock = { uiMapID = 2548, instanceID = 0, x = 80.60, y = 54.61, mapX = 80.60, mapY = 54.61, coordSpace = "map" }
    assertEq(net:FindNearestFlightNode(steamDock, "Alliance", 250), nil, "Steamwheedle Port must have NO Alliance Flight Point")
    assertEq(net:FindNearestFlightNode(steamDock, "Horde", 250), nil, "Steamwheedle Port must have NO Horde Flight Point")
    assertEq(net:FindNearestFlightNode(powderDock, "Alliance", 250), nil, "Powderfuse Port must have NO Alliance Flight Point")
    assertEq(net:FindNearestFlightNode(powderDock, "Horde", 250), nil, "Powderfuse Port must have NO Horde Flight Point")

    local boatRec = nil
    for _, tr in ipairs(net.TRANSPORTS) do
        if tr.id == "boat_steamwheedle_powderfuse" then boatRec = tr break end
    end
    assertTrue(boatRec ~= nil and boatRec.seconds == 90, "boat_steamwheedle_powderfuse must exist with 90s crossing duration")
    local snapBoat = { flavor = "forever", faction = "Alliance", level = 55, knownFlightNodes = {} }
    local jSteamToPowder = oracle:PlanJourney(steamDock, powderDock, snapBoat)
    assertEq(jSteamToPowder.mode, "boat", "Steamwheedle -> Powderfuse must travel by boat")
    local foundBoatLeg = false
    for _, lg in ipairs(jSteamToPowder.legs or {}) do
        if lg.kind == "boat" and lg.label == "Boat: Steamwheedle Port -> Powderfuse Port" then
            foundBoatLeg = true
        end
        assertTrue(lg.kind ~= "taxi", "Steamwheedle -> Powderfuse right between docks must not invent non-existent flight point")
    end
    assertTrue(foundBoatLeg, "Steamwheedle -> Powderfuse journey must include Boat: Steamwheedle Port -> Powderfuse Port")

    CR.Config.charDb.observedFlightDurations = savedCharDur
    CR.Config.charDb.observedFlightPaths = savedCharPaths
    CR.Config.db.observedFlightDurations = savedDbDur
    CR.Config.db.observedFlightPaths = savedDbPaths
    net:BumpGraphRevision()
    oracle:ClearCache()
end

print("[Test 82] Explicit quest/bar Route buttons & InfoPopups (Dungeon Prep, Repair/AH, Route Overview)")
do
    local CR = _G.ChronoRoute
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local dp = assert(CR.Solver.DungeonPrep, "DungeonPrep required")
    local vr = assert(CR.Automation.VendorRouting, "VendorRouting required")
    local ip = assert(CR.UI.InfoPopups, "InfoPopups required")
    local dbBar = assert(CR.UI.DungeonRecommendBar, "DungeonRecommendBar required")
    local vaBar = assert(CR.UI.VendorAlertBar, "VendorAlertBar required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local savedCF = _G.CreateFrame
    local savedUIParent = _G.UIParent
    local savedSpecial = _G.UISpecialFrames
    local savedCQL = _G.C_QuestLog
    local savedCCont = _G.C_Container
    local savedGetItemInfo = _G.GetItemInfo
    local savedCItem = _G.C_Item
    local savedDur = _G.GetInventoryItemDurability
    local savedTooltip = _G.GameTooltip
    local savedHook = _G.hooksecurefunc
    local savedTracker = _G.QuestObjectiveTracker
    local savedCampTracker = _G.CampaignQuestObjectiveTracker
    local savedScroll = _G.QuestScrollFrame
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedMode = CR.Config:Get("mode")
    local savedPinned = CR.Config.charDb.manualPinnedQuestID
    local savedSelectManual = CR.SelectManualTargetQuest
    local savedReturnAuto = CR.ReturnToAutoMode
    local savedReqVendor = vr.RequestVendorDetour
    local savedCanVendor = vr.CancelVendorDetour
    local savedReqAH = vr.RequestAHDetour
    local savedCanAH = vr.CancelAHDetour
    local savedDungeonFrame = ip.dungeonFrame
    local savedVendorFrame = ip.vendorFrame
    local savedRouteFrame = ip.routeFrame
    local savedDbBarFrame = dbBar.frame
    local savedDbBarRec = dbBar._currentRec
    local savedVaBarFrame = vaBar.frame
    local savedTdFrame = td.frame
    local savedMarkDirty = CR.EventBus.MarkDirty

    local function MakeWidget()
        local w = { _shown = true, _scripts = {}, _text = "", _alpha = 1, _level = 1, _enabled = true }
        function w:SetSize(x, y) self._w, self._h = x, y end
        function w:SetWidth(x) self._w = x end
        function w:SetHeight(y) self._h = y end
        function w:GetWidth() return self._w or 264 end
        function w:GetHeight() return self._h or 200 end
        function w:SetPoint() end
        function w:ClearAllPoints() end
        function w:SetAllPoints() end
        function w:EnableMouse() end
        function w:RegisterForClicks() end
        function w:RegisterForDrag() end
        function w:SetFrameStrata() end
        function w:SetFrameLevel(l) self._level = l end
        function w:GetFrameLevel() return self._level or 1 end
        function w:SetClampedToScreen() end
        function w:SetMovable() end
        function w:StartMoving() end
        function w:StopMovingOrSizing() end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:IsShown() return self._shown == true end
        function w:SetBackdrop() end
        function w:SetBackdropColor() end
        function w:SetBackdropBorderColor() end
        function w:SetTexture(t) self._tex = t end
        function w:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function w:SetTexCoord() end
        function w:SetVertexColor(r, g, b, a) self._vcolor = { r, g, b, a } end
        function w:SetBlendMode() end
        function w:SetAlpha(a) self._alpha = a end
        function w:SetRotation() end
        function w:SetText(t) self._text = t end
        function w:GetText() return self._text end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:SetWordWrap() end
        function w:SetHideCountdownNumbers() end
        function w:SetDrawBling() end
        function w:SetDrawEdge() end
        function w:SetDrawSwipe() end
        function w:SetReverse() end
        function w:SetSwipeTexture() end
        function w:SetSwipeColor() end
        function w:SetEnabled(v) self._enabled = (v ~= false) end
        function w:Enable() self._enabled = true end
        function w:Disable() self._enabled = false end
        function w:IsEnabled() return self._enabled ~= false end
        function w:SetHighlightTexture() local tex = MakeWidget(); return tex end
        function w:CreateTexture() return MakeWidget() end
        function w:CreateFontString() return MakeWidget() end
        function w:SetScript(ev, fn) self._scripts[ev] = fn end
        function w:GetScript(ev) return self._scripts[ev] end
        function w:Click()
            if self._scripts.OnClick then self._scripts.OnClick(self) end
        end
        return w
    end

    _G.UIParent = MakeWidget()
    _G.UISpecialFrames = {}
    _G.GameTooltip = MakeWidget()
    function _G.GameTooltip:SetOwner() end
    function _G.GameTooltip:AddLine() end
    _G.CreateFrame = function(ftype, name, parent, template)
        local f = MakeWidget()
        if template == "BasicFrameTemplateWithInset" then
            f.TitleText = MakeWidget()
            f.CloseButton = MakeWidget()
        end
        return f
    end

    -- 1) RouteQuestTracker: no click/supertrack hijacking; explicit Route buttons attached & toggle pin
    local hookedNames = {}
    _G.hooksecurefunc = function(a, b)
        hookedNames[tostring(b or a)] = true
    end
    local dummyBlock = MakeWidget()
    dummyBlock.questID = 7001
    _G.QuestObjectiveTracker = {
        LayoutContents = function() end,
        OnBlockHeaderClick = function() end,
        GetExistingBlock = function(_, qID) return (qID == 7001) and dummyBlock or nil end,
    }
    _G.CampaignQuestObjectiveTracker = nil
    rqt._hooksInstalled = false
    rqt:InstallHooks()
    assertEq(hookedNames["OnBlockHeaderClick"], nil, "InstallHooks must NOT hook OnBlockHeaderClick")
    assertEq(hookedNames["ObjectiveTracker_OnBlockHeaderClick"], nil, "InstallHooks must NOT hook ObjectiveTracker_OnBlockHeaderClick")
    assertEq(rqt:OnSuperTrackingChanged(), false, "OnSuperTrackingChanged must return false (never hijack clicks)")

    _G.C_QuestLog = {
        GetNumQuestWatches = function() return 1 end,
        GetQuestIDForQuestWatchIndex = function() return 7001 end,
    }
    local qlRow = MakeWidget()
    qlRow.questID = 7001
    local mockScroll = {
        Contents = { GetChildren = function() return qlRow end },
    }
    rqt:UpdateTrackerRouteButtons({ orderedNodes = { { id = "obj:7001:1", kind = "objective", questID = 7001 } } }, {}, _G.QuestObjectiveTracker)
    rqt:UpdateQuestLogRouteButtons(mockScroll)
    local bBtn = rqt:GetBlockRouteButton(dummyBlock)
    local qBtn = rqt:GetQuestLogRouteButton(qlRow)
    assertTrue(bBtn ~= nil and bBtn:IsShown() and bBtn._crQuestID == 7001, "Objectives tracker block must get a visible Route button")
    assertTrue(qBtn ~= nil and qBtn:IsShown() and qBtn._crQuestID == 7001, "Quest log row must get a visible Route button")

    CR.SelectManualTargetQuest = function(_, qID)
        CR.Config:Set("mode", "target")
        CR.Config.charDb.manualPinnedQuestID = qID
        return true
    end
    CR.ReturnToAutoMode = function()
        CR.Config:Set("mode", "auto")
        CR.Config.charDb.manualPinnedQuestID = nil
    end
    assertEq(rqt:OnRouteButtonClicked(7001), "pinned", "Route button must pin target quest")
    assertEq(CR.Config.charDb.manualPinnedQuestID, 7001, "manualPinnedQuestID must be set to 7001")
    assertEq(rqt:OnRouteButtonClicked(7001), "unpinned", "Clicking same Route button again must unpin back to Auto")

    -- 2) DungeonPrep:GetDungeonBreakdown & InfoPopups + DungeonRecommendBar split
    local snapT82 = {
        faction = "Alliance",
        level = 55,
        position = { instanceID = 0, uiMapID = 1435, x = 50, y = 50, coordSpace = "map" },
        completedQuests = { [1475] = true },
        activeQuests = {
            [3446] = {
                questID = 3446,
                title = "Into the Depths",
                isComplete = false,
                objectives = { { finished = false } },
            },
        },
    }
    local bd = dp:GetDungeonBreakdown(1477, snapT82, { quests = {} })
    assertTrue(bd ~= nil and bd.totalEligible >= 2, "GetDungeonBreakdown(1477) must return eligible Sunken Temple quests")
    assertTrue(bd.activeCount >= 1 and bd.completedCount >= 1, "GetDungeonBreakdown must count active and completed quests")

    dbBar.frame = nil
    CR.EventBus.MarkDirty = function() end
    CR.lastSnapshot = snapT82
    ip.dungeonFrame = nil
    ip.vendorFrame = nil
    ip.routeFrame = nil

    dbBar:Refresh(MakeWidget(), snapT82, { orderedNodes = {}, graph = { quests = {} } }, 264)
    assertTrue(dbBar.frame ~= nil and dbBar.frame.button ~= nil and dbBar.frame.routeBtn ~= nil, "DungeonRecommendBar must build body button + routeBtn")
    CR.Config:Set("mode", "auto")
    dbBar.frame.button:Click()
    assertTrue(ip.dungeonFrame ~= nil and ip.dungeonFrame:IsShown(), "Clicking Dungeon bar body must open Dungeon Prep Status popup")
    assertEq(CR.Config:Get("mode"), "auto", "Clicking Dungeon bar body must NOT start dungeon prep routing")
    dbBar.frame.routeBtn:Click()
    assertEq(CR.Config:Get("mode"), "dungeon_prep", "Clicking Dungeon bar routeBtn must start dungeon prep mode")

    -- 3) VendorRouting:GetTrashAndDurabilityBreakdown & InfoPopups tabs + VendorAlertBar split
    _G.NUM_BAG_SLOTS = 0
    _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerItemInfo = function(_, s)
            if s == 1 then
                return { itemID = 49999, hyperlink = "|cff9d9d9d|Hitem:49999|h[Broken Fang]|h|r", stackCount = 3, quality = 0, hasNoValue = false, iconFileID = 134000 }
            elseif s == 2 then
                return { itemID = 50001, hyperlink = "|cff1eff00|Hitem:50001|h[Dreamscale]|h|r", stackCount = 2, quality = 2, hasNoValue = false, iconFileID = 134001 }
            end
            return nil
        end,
    }
    _G.C_Item = {
        GetItemInfo = function(id)
            if tostring(id):find("49999") then return "Broken Fang", nil, 0, nil, nil, nil, nil, nil, nil, 134000, 125 end
            if tostring(id):find("50001") then return "Dreamscale", nil, 2, nil, nil, nil, nil, nil, nil, 134001, 500 end
            return nil
        end,
    }
    _G.GetItemInfo = _G.C_Item.GetItemInfo
    _G.GetInventoryItemDurability = function(slot)
        if slot == 16 then return 25, 100 end
        return 100, 100
    end
    local vbd = vr:GetTrashAndDurabilityBreakdown()
    assertEq(#vbd.trashItems, 1, "GetTrashAndDurabilityBreakdown must detect grey trash item")
    assertEq(vbd.totalTrashCopper, 375, "Grey trash stack total must sum correctly")
    assertEq(vbd.durability.lowestPct, 25, "Damaged slot durability percentage must be captured")

    ip:ToggleVendorPopup("ah")
    assertTrue(ip.vendorFrame ~= nil and ip.vendorFrame:IsShown() and ip._vendorTab == "ah", "ToggleVendorPopup('ah') must open Auction House tab")
    ip.vendorFrame.vendorTabBtn:Click()
    assertEq(ip._vendorTab, "vendor", "Clicking Repair & Trash tab must switch _vendorTab to vendor")

    local vendorDetourCalls, ahDetourCalls = 0, 0
    vr.RequestVendorDetour = function() vendorDetourCalls = vendorDetourCalls + 1 end
    vr.CancelVendorDetour = function() end
    vr.RequestAHDetour = function() ahDetourCalls = ahDetourCalls + 1 end
    vr.CancelAHDetour = function() end
    vaBar.frame = nil
    local fVa = vaBar:EnsureFrame(MakeWidget())
    vaBar._currentNode = { kind = "vendor", vendorName = "Trull" }
    vaBar._currentAH = { vendorName = "Auctioneer" }
    ip:HideAll()
    fVa.vendorBtn:Click()
    assertTrue(ip.vendorFrame:IsShown() and ip._vendorTab == "vendor", "Clicking Vendor row must open Vendor breakdown tab")
    assertEq(vendorDetourCalls, 0, "Clicking Vendor row must NOT start vendor detour")
    fVa.vendorBtn.routeBtn:Click()
    assertEq(vendorDetourCalls, 1, "Clicking Vendor routeBtn must trigger vendor detour")
    fVa.ahBtn:Click()
    assertEq(ip._vendorTab, "ah", "Clicking AH row must switch to AH tab")
    assertEq(ahDetourCalls, 0, "Clicking AH row must NOT start AH detour")
    fVa.ahBtn.routeBtn:Click()
    assertEq(ahDetourCalls, 1, "Clicking AH routeBtn must trigger AH detour")

    -- 4) TrackerDock bodyClickBtn opens Full Route Overview
    CR.currentPlan = {
        orderedNodes = {
            { id = "pickup:7001", kind = "pickup", questID = 7001 },
            { id = "obj:7001:1", kind = "objective", questID = 7001 },
            { id = "turnin:7001", kind = "turnin", questID = 7001 },
        },
        graph = {
            quests = { [7001] = { questID = 7001, name = "Road Test Quest", questLevel = 55 } },
        },
    }
    td.frame = nil
    local fTd = td:EnsureFrame()
    assertTrue(fTd ~= nil and fTd.bodyClickBtn ~= nil, "TrackerDock must create bodyClickBtn")
    fTd.bodyClickBtn:Click()
    assertTrue(ip.routeFrame ~= nil and ip.routeFrame:IsShown(), "Clicking TrackerDock body must open Full Route Overview")
    assertTrue(ip.routeFrame.rows[1]:IsShown(), "Full Route Overview must render ordered step rows")

    -- Restore globals and state
    ip:HideAll()
    _G.CreateFrame = savedCF
    _G.UIParent = savedUIParent
    _G.UISpecialFrames = savedSpecial
    _G.C_QuestLog = savedCQL
    _G.C_Container = savedCCont
    _G.GetItemInfo = savedGetItemInfo
    _G.C_Item = savedCItem
    _G.GetInventoryItemDurability = savedDur
    _G.GameTooltip = savedTooltip
    _G.hooksecurefunc = savedHook
    _G.QuestObjectiveTracker = savedTracker
    _G.CampaignQuestObjectiveTracker = savedCampTracker
    _G.QuestScrollFrame = savedScroll
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    CR.Config:Set("mode", savedMode)
    CR.Config.charDb.manualPinnedQuestID = savedPinned
    CR.SelectManualTargetQuest = savedSelectManual
    CR.ReturnToAutoMode = savedReturnAuto
    vr.RequestVendorDetour = savedReqVendor
    vr.CancelVendorDetour = savedCanVendor
    vr.RequestAHDetour = savedReqAH
    vr.CancelAHDetour = savedCanAH
    CR.EventBus.MarkDirty = savedMarkDirty
    ip.dungeonFrame = savedDungeonFrame
    ip.vendorFrame = savedVendorFrame
    ip.routeFrame = savedRouteFrame
    dbBar.frame = savedDbBarFrame
    dbBar._currentRec = savedDbBarRec
    vaBar.frame = savedVaBarFrame
    td.frame = savedTdFrame
end

print("[Test 83] Opposite-faction city & establishment avoidance in TerrainPathfinder and TravelOracle")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")

    -- 1) GetHostileHubs classification
    local aKal = net:GetHostileHubs("Alliance", 1)
    local hEK = net:GetHostileHubs("Horde", 0)
    local function hasHub(list, pat)
        for _, h in ipairs(list) do
            if h.name and h.name:find(pat, 1, true) then return true end
        end
        return false
    end
    assertTrue(hasHub(aKal, "Orgrimmar"), "Alliance Kalimdor hostile hubs must include Orgrimmar")
    assertTrue(hasHub(aKal, "Camp Mojache"), "Alliance Kalimdor hostile hubs must include Camp Mojache")
    assertTrue(not hasHub(aKal, "Stormwind"), "Alliance hostile hubs must not include Stormwind")
    assertTrue(not hasHub(aKal, "Gadgetzan"), "Alliance hostile hubs must exclude neutral Gadgetzan")
    assertTrue(not hasHub(aKal, "Everlook"), "Alliance hostile hubs must exclude neutral Everlook")
    assertTrue(not hasHub(aKal, "Ratchet"), "Alliance hostile hubs must exclude neutral Ratchet")
    assertTrue(not hasHub(aKal, "Cenarion Hold"), "Alliance hostile hubs must exclude neutral Cenarion Hold")
    assertTrue(not hasHub(aKal, "Moonglade"), "Alliance hostile hubs must exclude neutral Moonglade")

    assertTrue(hasHub(hEK, "Stormwind"), "Horde EK hostile hubs must include Stormwind")
    assertTrue(hasHub(hEK, "Lakeshire"), "Horde EK hostile hubs must include Lakeshire")
    assertTrue(not hasHub(hEK, "Undercity"), "Horde hostile hubs must exclude Undercity")
    assertTrue(not hasHub(hEK, "Grom'gol"), "Horde hostile hubs must exclude Grom'gol")
    assertTrue(not hasHub(hEK, "Booty Bay"), "Horde hostile hubs must exclude neutral Booty Bay")
    assertTrue(not hasHub(hEK, "Light's Hope"), "Horde hostile hubs must exclude neutral Light's Hope Chapel")
    assertTrue(not hasHub(hEK, "Thorium Point"), "Horde hostile hubs must exclude neutral Thorium Point")

    -- 2) TerrainPathfinder avoids Camp Mojache (-4422, 198) for living Alliance, not Horde / Ghost / inside-hub
    local savedLibStub = _G.LibStub
    local mojache = { x = -4422.0, y = 198.0 }
    local westPt = { instanceID = 1, x = -4422.0, y = 520.0 }
    local eastPt = { instanceID = 1, x = -4422.0, y = -120.0 }
    local mockEngine = {
        HasMap = function(inst) return inst == 1 end,
        Route = function(inst, a, b)
            return {
                state = "ready",
                path = {
                    { instanceID = inst, x = a.x, y = a.y, z = 0 },
                    { instanceID = inst, x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5, z = 0 },
                    { instanceID = inst, x = b.x, y = b.y, z = 0 },
                },
            }
        end,
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return { ForeverNavigation = mockEngine }
        end
        return savedLibStub and savedLibStub(name)
    end
    tp:Cancel()
    tp:ClearCache()

    local gotAlliance = nil
    tp:RequestPath(westPt, eastPt, { faction = "Alliance", level = 50 }, {}, function(p, final)
        if final then gotAlliance = p end
    end)
    assertTrue(gotAlliance ~= nil and #gotAlliance >= 3, "Alliance RequestPath must compute detour path")
    local hitsA = tp:CountHostileIntersections(gotAlliance, aKal, westPt, eastPt)
    assertEq(hitsA, 0, "Living Alliance path must detour around Camp Mojache (0 hostile intersections)")

    tp:ClearCache()
    local gotHorde = nil
    tp:RequestPath(westPt, eastPt, { faction = "Horde", level = 50 }, {}, function(p, final)
        if final then gotHorde = p end
    end)
    assertTrue(gotHorde ~= nil, "Horde RequestPath must succeed through Camp Mojache")
    assertTrue(tp:CountHostileIntersections(gotHorde, aKal, westPt, eastPt) >= 1, "Horde path should go directly through Horde Camp Mojache")

    tp:ClearCache()
    local gotGhost = nil
    tp:RequestPath(westPt, eastPt, { faction = "Alliance", level = 50, isGhost = true }, {}, function(p, final)
        if final then gotGhost = p end
    end)
    assertTrue(gotGhost ~= nil and tp:CountHostileIntersections(gotGhost, aKal, westPt, eastPt) >= 1, "Ghost player ignores hostile hub guards and takes shortest path")

    local insideTo = { instanceID = 1, x = mojache.x + 20, y = mojache.y }
    assertEq(tp:CountHostileIntersections({ westPt, insideTo }, aKal, westPt, insideTo), 0, "Targeting inside a hub must not trigger avoidance block")

    -- 3) TravelOracle fallback polyline bends around Camp Mojache for Alliance living players
    local bendA = oracle:GetGroundPolyline(westPt, eastPt, { faction = "Alliance" })
    assertEq(tp:CountHostileIntersections(bendA, aKal, westPt, eastPt), 0, "TravelOracle fallback polyline must bend around Camp Mojache for Alliance")
    local bendH = oracle:GetGroundPolyline(westPt, eastPt, { faction = "Horde" })
    assertTrue(tp:CountHostileIntersections(bendH, aKal, westPt, eastPt) >= 1, "TravelOracle fallback polyline stays direct for Horde")

    tp:Cancel()
    tp:ClearCache()
    _G.LibStub = savedLibStub
end

print("[Test 84] Fragmented quest mob clusters: closest cluster primary route + dotted lines to the rest")
do
    local CR = _G.ChronoRoute
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local eb = assert(CR.EventBus, "EventBus required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")

    local savedSpawnOverride = guid._spawnQueryOverride
    local savedQMOverride = guid._questieMapOverride
    local savedReqPath = tp.RequestPath
    local savedReqBranch = tp.RequestSecondaryBranchPaths
    local savedReusable = tp.GetReusablePath
    local savedIsAvail = tp.IsAvailable
    local savedSetRoute = ml.SetRoute
    local savedSetAreas = ml.SetObjectiveAreas
    local savedSetMarker = ml.SetTargetMarker
    local savedArrowSet = CR.Navigation.Arrow and CR.Navigation.Arrow.SetTarget
    local savedOnPlanUpdated = CR.Automation.RouteQuestTracker.OnPlanUpdated
    local savedLastPlan = CR.currentPlan
    local savedLastSnap = CR.lastSnapshot

    guid:InvalidateCache()
    eb._lastSteerKey = nil
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil

    -- Feralas (1444) fragmented spawns across 4 clusters:
    -- Player is at (69.0, 48.8). Closest cluster is SE (~74, 52), while node.locations[1] points to far SW (~52, 65).
    guid._questieMapOverride = function(qID)
        if qID == 8801 then
            return {
                -- Far SW cluster (contains node.locations[1])
                { uiMapID = 1444, x = 51.0, y = 64.0 },
                { uiMapID = 1444, x = 52.5, y = 66.0 },
                { uiMapID = 1444, x = 53.5, y = 63.5 },
                -- Closest SE cluster (nearest to player at 69, 48.8)
                { uiMapID = 1444, x = 74.0, y = 51.5 },
                -- Distant ESE cluster
                { uiMapID = 1444, x = 86.0, y = 56.0 },
                -- Distant NW cluster
                { uiMapID = 1444, x = 54.0, y = 34.0 },
            }
        end
        return {}
    end

    local playerPos = { uiMapID = 1444, instanceID = 1, x = 69.0, y = 48.8, mapX = 69.0, mapY = 48.8, coordSpace = "map" }
    local farSwLoc = { uiMapID = 1444, instanceID = 1, x = 52.0, y = 65.0, mapX = 52.0, mapY = 65.0, npcID = 5357, coordSpace = "map" }
    local fragNode = {
        id = "obj:8801:1",
        kind = "objective",
        questID = 8801,
        objectiveKind = "kill",
        locations = { farSwLoc },
    }
    local fakePlan = {
        orderedNodes = { fragNode },
        graph = { quests = { [8801] = { questID = 8801, name = "Fragmented Hive Test", objectives = {} } } },
    }
    local fakeSnap = {
        faction = "Alliance",
        level = 48,
        position = playerPos,
        activeQuests = { [8801] = { questID = 8801, objectives = { { finished = false } } } },
    }

    local areas = guid:BuildObjectiveAreas(fragNode, fakePlan, playerPos, fakeSnap, { steerPos = farSwLoc })
    assertTrue(type(areas) == "table" and #areas == 4, "4 fragmented spawn clusters must produce 4 objective areas")
    assertEq(areas[1].isPrimary, true, "Closest fragmented cluster to player must be primary (isPrimary=true)")
    assertTrue((areas[1].center.mapX or 0) > 70 and (areas[1].center.mapY or 0) < 55,
        "Primary area must be the closest SE cluster (~74, 51.5) rather than far SW steerPos")
    assertEq(areas[2].isPrimary, false, "Secondary clusters must have isPrimary=false")
    assertEq(areas[3].isPrimary, false, "Third cluster must have isPrimary=false")
    assertEq(areas[4].isPrimary, false, "Fourth cluster must have isPrimary=false")

    -- Moving slightly closer does not immediately flip inside 35y hysteresis; moving across triggers ReRank
    assertEq(guid:ReRankAreasForPlayer(areas, playerPos), false, "Already-closest cluster must return false on ReRank")
    local movedNearSW = { uiMapID = 1444, instanceID = 1, x = 54.0, y = 62.0, mapX = 54.0, mapY = 62.0, coordSpace = "map" }
    assertEq(guid:ReRankAreasForPlayer(areas, movedNearSW), true, "Moving close to SW cluster must re-rank SW to primary")
    assertTrue((areas[1].center.mapX or 0) < 56 and (areas[1].center.mapY or 0) > 60, "SW cluster must become areas[1] after move")

    -- EventBus:DispatchPlan steers solid smartroute to closest cluster and requests dotted secondary branches
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil
    local requestedTo, requestedBranches = nil, nil
    tp.RequestPath = function(_, _, toPos)
        requestedTo = toPos
        return true
    end
    tp.RequestSecondaryBranchPaths = function(_, _, passedAreas)
        requestedBranches = passedAreas
        return true
    end
    tp.GetReusablePath = function() return nil end
    tp.IsAvailable = function() return false end
    CR.Automation.RouteQuestTracker.OnPlanUpdated = function() end
    local setAreasArg = nil
    ml.SetObjectiveAreas = function(_, a) setAreasArg = a end
    ml.SetRoute = function() end
    ml.SetTargetMarker = function() end
    if CR.Navigation.Arrow then CR.Navigation.Arrow.SetTarget = function() end end

    eb:DispatchPlan(fakePlan, fakeSnap, { skipWatchSync = true })
    assertTrue(requestedTo ~= nil and (requestedTo.mapX or 0) > 70,
        "EventBus:DispatchPlan must aim smartroute RequestPath to closest SE cluster, not far SW loc")
    assertTrue(type(requestedBranches) == "table" and #requestedBranches == 4,
        "EventBus:DispatchPlan must request dotted secondary branches for remaining clusters")
    assertTrue(type(setAreasArg) == "table" and #setAreasArg == 4, "SetObjectiveAreas must receive all 4 fragmented areas")

    -- MapLines renders dotted branch segments to every secondary cluster outside IsPointInArea
    guid._spawnQueryOverride = savedSpawnOverride
    guid._questieMapOverride = savedQMOverride
    tp.RequestPath = savedReqPath
    tp.RequestSecondaryBranchPaths = savedReqBranch
    tp.GetReusablePath = savedReusable
    tp.IsAvailable = savedIsAvail
    ml.SetRoute = savedSetRoute
    ml.SetObjectiveAreas = savedSetAreas
    ml.SetTargetMarker = savedSetMarker
    if CR.Navigation.Arrow and savedArrowSet then CR.Navigation.Arrow.SetTarget = savedArrowSet end
    CR.Automation.RouteQuestTracker.OnPlanUpdated = savedOnPlanUpdated
    CR.currentPlan = savedLastPlan
    CR.lastSnapshot = savedLastSnap
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil
    eb._lastSteerKey = nil
    guid:InvalidateCache()

    -- Verify MapLines:UpdateWorldMap renders branch segments even when secondary area has large radiusYards
    local savedCF = _G.CreateFrame
    local savedWM = _G.WorldMapFrame
    local savedWBP = ml.worldBranchPool
    local savedWAP = ml.worldAreaPool
    local savedWFP = ml.worldFillPool
    local savedWP = ml.worldPool
    local savedLF = ml.worldLineFrame
    local savedObjAreas = ml.objectiveAreas
    local function MakeMapWidget()
        local w = { _shown = false }
        function w:SetSize() end
        function w:SetWidth() end
        function w:SetHeight() end
        function w:GetWidth() return 800 end
        function w:GetHeight() return 533 end
        function w:GetScale() return 1 end
        function w:GetFrameLevel() return 10 end
        function w:SetFrameLevel() end
        function w:SetPoint() end
        function w:ClearAllPoints() end
        function w:SetAllPoints() end
        function w:EnableMouse() end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:IsShown() return self._shown end
        function w:CreateTexture() return MakeMapWidget() end
        function w:CreateLine()
            local ln = MakeMapWidget()
            function ln:SetThickness() end
            function ln:SetColorTexture() end
            function ln:SetVertexColor() end
            function ln:SetStartPoint() end
            function ln:SetEndPoint() end
            return ln
        end
        function w:SetTexture() end
        function w:SetColorTexture() end
        function w:SetVertexColor() end
        return w
    end
    _G.CreateFrame = function() return MakeMapWidget() end
    local canvas = MakeMapWidget()
    canvas._shown = true
    local scrollContainer = MakeMapWidget()
    scrollContainer.Child = canvas
    _G.WorldMapFrame = {
        IsShown = function() return true end,
        GetMapID = function() return 1444 end,
        GetCanvas = function() return canvas end,
        ScrollContainer = scrollContainer,
    }
    ml.worldPool, ml.worldAreaPool, ml.worldFillPool, ml.worldBranchPool = {}, {}, {}, {}
    ml.worldLineFrame = nil
    ml._lastRefreshKey = nil
    ml._staticAreaKeys = {}
    areas[2].radiusYards = 600 -- artificially large radius so old 0.90*r check would skip
    ml:SetObjectiveAreas(areas, true)
    ml:SetRoute({ playerPos, areas[1].center }, false, false, "walk")
    ml:UpdateWorldMap({ playerPos, areas[1].center }, false, playerPos)
    local shownBranchSegs = 0
    for _, seg in ipairs(ml.worldBranchPool) do
        if seg and seg.line and seg.line:IsShown() then
            shownBranchSegs = shownBranchSegs + 1
        end
    end
    assertTrue(shownBranchSegs > 0, "MapLines must draw dotted branch segments to fragmented secondary areas even with large radius")

    ml:HidePool(ml.worldPool)
    ml:HidePool(ml.worldAreaPool)
    ml:HidePool(ml.worldFillPool)
    ml:HidePool(ml.worldBranchPool)
    ml.worldPool, ml.worldAreaPool, ml.worldFillPool, ml.worldBranchPool = savedWP, savedWAP, savedWFP, savedWBP
    ml.worldLineFrame = savedLF
    ml.objectiveAreas = savedObjAreas
    ml._lastRefreshKey = nil
    ml._staticAreaKeys = {}
    _G.WorldMapFrame = savedWM
    _G.CreateFrame = savedCF
end

print("[Test 85] Suppress redundant At:/To: destination labels on Crazy Arrow and TrackerDock")
do
    local CR = _G.ChronoRoute
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local arrow = assert(CR.Navigation.Arrow, "Arrow required")

    -- 1) Suppress redundant standalone At:/To: lines
    assertEq(td:FilterRedundantDetail("Fly from Aerie Peak, The Hinterlands to Ironforge, Dun Morogh", "At: Ironforge"), nil,
        "Redundant 'At: Ironforge' must be suppressed")
    assertEq(td:FilterRedundantDetail("|cffffd200Travel:|r Fly from Aerie Peak, The Hinterlands to Ironforge, Dun Morogh", "To: Ironforge"), nil,
        "Redundant 'To: Ironforge' must be suppressed")
    assertEq(td:FilterRedundantDetail("|cffffd200Travel:|r Deeprun Tram: Ironforge -> Stormwind", "To: Stormwind City"), nil,
        "Redundant 'To: Stormwind City' must be suppressed")
    assertEq(td:FilterRedundantDetail("Repair at Ironforge", "3 trash · Gear 40%\nAt: Ironforge"), "3 trash · Gear 40%",
        "Multi-line detail must drop only the redundant At: line")

    -- 2) Preserve non-redundant destinations and NPC-specific lines
    assertEq(td:FilterRedundantDetail("|cffffd200Travel:|r Walk to flight master", "To: Everlook"), "To: Everlook",
        "Non-redundant 'To: Everlook' must be preserved")
    assertEq(td:FilterRedundantDetail("Turn in: Rhapsody's Tale", "To: Brohann Caskbelly — Stormwind City"),
        "To: Brohann Caskbelly — Stormwind City", "NPC Turn-in line must be preserved")
    assertEq(td:FilterRedundantDetail("Turn in: Ironforge Report", "To: King Magni — Ironforge"),
        "To: King Magni — Ironforge", "NPC Turn-in line sharing zone word must be preserved")

    -- 3) EventBus:DispatchPlan suppresses redundant Arrow subtitle on active taxi leg
    local savedPlanJourney = oracle.PlanJourney
    local savedGetActiveLeg = oracle.GetActiveLeg
    local savedArrowSetTarget = arrow.SetTarget
    local savedOnPlanUpdated = CR.Automation.RouteQuestTracker.OnPlanUpdated
    local savedSetRoute = CR.Navigation.MapLines.SetRoute
    local savedSetAreas = CR.Navigation.MapLines.SetObjectiveAreas
    local savedSetMarker = CR.Navigation.MapLines.SetTargetMarker
    local savedLastPlan = CR.currentPlan
    local savedLastSnap = CR.lastSnapshot

    local arrowArg = nil
    oracle.PlanJourney = function()
        return {
            seconds = 70,
            mode = "taxi",
            legs = {
                {
                    kind = "taxi",
                    label = "Fly from Aerie Peak, The Hinterlands to Ironforge, Dun Morogh",
                    from = { instanceID = 0, uiMapID = 1425, x = 282.07, y = -2001.23 },
                    to = { instanceID = 0, uiMapID = 1455, x = -4821.13, y = -1152.40 },
                    seconds = 70,
                },
            },
        }
    end
    oracle.GetActiveLeg = function(_, j) return j.legs[1], 1 end
    arrow.SetTarget = function(_, opts) arrowArg = opts end
    CR.Automation.RouteQuestTracker.OnPlanUpdated = function() end
    CR.Navigation.MapLines.SetRoute = function() end
    CR.Navigation.MapLines.SetObjectiveAreas = function() end
    CR.Navigation.MapLines.SetTargetMarker = function() end

    eb:DispatchPlan({
        orderedNodes = {
            {
                id = "turnin:9999",
                kind = "turnin",
                questID = 9999,
                locations = { { instanceID = 0, uiMapID = 1453, x = -8832, y = 484 } },
            },
        },
        graph = { quests = { [9999] = { questID = 9999, name = "Stormwind Arrival" } } },
    }, {
        faction = "Alliance",
        level = 55,
        position = { instanceID = 0, uiMapID = 1425, x = 282.07, y = -2001.23 },
    }, { skipWatchSync = true })

    assertTrue(arrowArg ~= nil, "Arrow:SetTarget must be called on DispatchPlan")
    assertEq(arrowArg.subtitle, nil, "Arrow subtitle 'At: Ironforge' must be suppressed when flight label already names Ironforge")

    oracle.PlanJourney = savedPlanJourney
    oracle.GetActiveLeg = savedGetActiveLeg
    arrow.SetTarget = savedArrowSetTarget
    CR.Automation.RouteQuestTracker.OnPlanUpdated = savedOnPlanUpdated
    CR.Navigation.MapLines.SetRoute = savedSetRoute
    CR.Navigation.MapLines.SetObjectiveAreas = savedSetAreas
    CR.Navigation.MapLines.SetTargetMarker = savedSetMarker
    CR.currentPlan = savedLastPlan
    CR.lastSnapshot = savedLastSnap
end

print("[Test 86] BackgroundScheduler throttling, APSP cache preservation, noisy event filtering & failure backoff")
do
    local CR = _G.ChronoRoute
    local eb = assert(CR.EventBus, "EventBus required")
    local sched = assert(CR.BackgroundScheduler, "BackgroundScheduler required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")

    -- 1) TravelOracle:ClearCache(true, true) preserves _apspCache; RouteSolver:CreateSolveJob preserves it across solves
    oracle:ClearCache()
    local snapT86 = {
        faction = "Alliance",
        level = 55,
        position = { instanceID = 0, uiMapID = 1433, x = 25, y = 59, coordSpace = "map" },
        knownFlightNodes = { [2] = true, [5] = true, [6] = true },
        activeQuests = {},
        completedQuests = {},
    }
    local g1 = oracle:GetTransitGraph(snapT86)
    assertTrue(g1 ~= nil and next(oracle._apspCache) ~= nil, "GetTransitGraph must populate _apspCache")
    oracle._estimateCache["dummy"] = { seconds = 10 }
    oracle:ClearCache(true, true)
    assertEq(oracle._estimateCache["dummy"], nil, "ClearCache(true, true) must clear per-pair _estimateCache")
    assertTrue(next(oracle._apspCache) ~= nil, "ClearCache(true, true) must preserve _apspCache")
    local g2 = oracle:GetTransitGraph(snapT86)
    assertEq(g2, g1, "Second GetTransitGraph must return exact cached APSP table")

    local fakeCollapsed = {
        graph = { quests = {} },
        eligibleQuests = {},
        nodes = {},
        edges = {},
        nodesById = {},
        outEdges = {},
        inEdges = {},
    }
    local j = rs:CreateSolveJob(fakeCollapsed, {}, snapT86, { mode = "auto", autoPreset = "leveling" }, oracle)
    assertTrue(j ~= nil and next(oracle._apspCache) ~= nil, "RouteSolver:CreateSolveJob must preserve _apspCache")

    -- 2) BackgroundScheduler mutual exclusion, heavy-frame yield (<=4 skips then capped), and combat throttle
    local savedInCombat = _G.InCombatLockdown
    local savedGetTime = _G.GetTime
    local fakeNow = 100.0
    _G.GetTime = function() return fakeNow end
    _G.InCombatLockdown = function() return false end
    sched:Reset()

    sched:OnFrame(0.016)
    local okS, bS = sched:AcquireSlice("solver", 1.5, fakeNow)
    local okT, _ = sched:AcquireSlice("terrain", 1.0, fakeNow)
    assertEq(okS, true, "First AcquireSlice on frame must succeed")
    assertTrue(bS <= sched.BUDGET_CAPS.solver, "Solver slice budget must be capped to background priority limit")
    assertEq(okT, false, "Second AcquireSlice on the exact same frameSeq must yield (mutual exclusion)")

    -- Heavy frames (> 24ms) skip up to MAX_CONSECUTIVE_SKIPS = 4 frames, then grant capped <= 0.30ms slice
    fakeNow = fakeNow + 0.1
    for i = 1, sched.MAX_CONSECUTIVE_SKIPS do
        fakeNow = fakeNow + 0.05
        sched:OnFrame(0.040)
        local okH = sched:AcquireSlice("solver", 1.5, fakeNow)
        assertEq(okH, false, "Heavy frame skip #" .. i .. " must yield to game rendering")
    end
    fakeNow = fakeNow + 0.05
    sched:OnFrame(0.040)
    local okForced, bForced = sched:AcquireSlice("solver", 1.5, fakeNow)
    assertEq(okForced, true, "Frame after MAX_CONSECUTIVE_SKIPS must grant anti-starvation slice")
    assertTrue(bForced <= 0.30 + 1e-6, "Anti-starvation heavy-frame slice must cap at <= 0.30ms")

    -- Combat lockdown throttle
    sched:Reset()
    _G.InCombatLockdown = function() return true end
    fakeNow = fakeNow + 1.0
    sched:OnFrame(0.016)
    local okC1, bC1 = sched:AcquireSlice("solver", 1.5, fakeNow)
    assertEq(okC1, true, "First combat slice must succeed")
    assertTrue(bC1 <= sched.COMBAT_BUDGET_CAPS.solver + 1e-6, "Combat solver budget must cap at <= 0.35ms")
    fakeNow = fakeNow + 0.040 -- < 0.080 COMBAT_MIN_INTERVAL
    sched:OnFrame(0.016)
    local okC2 = sched:AcquireSlice("solver", 1.5, fakeNow)
    assertEq(okC2, false, "Combat slice within 0.080s interval must wait")

    sched:Reset()
    _G.InCombatLockdown = savedInCombat

    -- 3) EventBus noisy event filtering (UPDATE_FACTION, SKILL_LINES_CHANGED, same-continent ZONE_CHANGED_NEW_AREA)
    local savedPlan = CR.currentPlan
    local savedSnap = CR.lastSnapshot
    local savedMarkDirty = eb.MarkDirty
    local savedDispatch = eb.DispatchPlan
    local savedDirty = eb.dirty
    local savedGetReps = cap.GetReputations
    local savedGetSkills = cap.GetSkills
    local savedGetPos = cap.GetPosition
    local savedCachedReps = cap._cachedReps
    local savedCachedSkills = cap._cachedSkills
    local savedCF = _G.CreateFrame
    local savedEbFrame = eb.frame

    _G.CreateFrame = function()
        local f = { _scripts = {} }
        function f:RegisterEvent() end
        function f:SetScript(ev, fn) self._scripts[ev] = fn end
        function f:GetScript(ev) return self._scripts[ev] end
        return f
    end
    if not eb.frame then eb:EnsureEventFrame() end

    local dirtyCalls = {}
    eb.MarkDirty = function(_, r) dirtyCalls[#dirtyCalls + 1] = r end
    local dispatchCalls = 0
    eb.DispatchPlan = function() dispatchCalls = dispatchCalls + 1 end
    CR.currentPlan = { orderedNodes = { { id = "pickup:1", kind = "pickup", questID = 1 } } }
    CR.lastSnapshot = { faction = "Alliance", position = { instanceID = 0, uiMapID = 1433, x = 25, y = 59 } }

    local onEventFn = eb.frame and eb.frame.GetScript and eb.frame:GetScript("OnEvent")
    assertTrue(type(onEventFn) == "function", "EventBus frame OnEvent handler must exist")

    cap._cachedReps = { [576] = 0, [72] = 5000 }
    cap.GetReputations = function(self) self._cachedReps = { [576] = 0, [72] = 5250 }; return self._cachedReps end
    onEventFn(eb.frame, "UPDATE_FACTION")
    assertEq(#dirtyCalls, 0, "UPDATE_FACTION with unchanged Timbermaw standing must not trigger solve")

    cap._cachedSkills = { ["Skinning"] = 210, ["Swords"] = 180 }
    cap.GetSkills = function(self) self._cachedSkills = { ["Skinning"] = 211, ["Swords"] = 185 }; return self._cachedSkills end
    onEventFn(eb.frame, "SKILL_LINES_CHANGED")
    assertEq(#dirtyCalls, 0, "SKILL_LINES_CHANGED within same 25-pt profession tier must not trigger solve")

    -- Same-continent zone transition dispatches lightweight UI update without MarkDirty
    cap.GetPosition = function() return { instanceID = 0, uiMapID = 1431, x = 77, y = 44 } end
    onEventFn(eb.frame, "ZONE_CHANGED_NEW_AREA")
    assertEq(#dirtyCalls, 0, "Same-continent ZONE_CHANGED_NEW_AREA must not trigger full solve")
    assertEq(dispatchCalls, 1, "Same-continent uiMapID change must dispatch plan UI refresh")

    -- Cross-continent transition triggers MarkDirty(ZONE_CHANGED_NEW_AREA)
    cap.GetPosition = function() return { instanceID = 1, uiMapID = 1446, x = 51, y = 29 } end
    onEventFn(eb.frame, "ZONE_CHANGED_NEW_AREA")
    assertEq(dirtyCalls[#dirtyCalls], "ZONE_CHANGED_NEW_AREA", "Cross-continent ZONE_CHANGED_NEW_AREA must trigger solve")

    -- 4) TerrainPathfinder failure backoff prevents spamming CheckOffPath on unreachable destination
    local savedLibStub = _G.LibStub
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return {
                ForeverNavigation = {
                    HasMap = function() return true end,
                    Route = function() return { state = "unavailable", reason = "unreachable" } end,
                },
            }
        end
        return savedLibStub and savedLibStub(name)
    end
    tp:Cancel()
    tp:ClearCache()
    local fromFail = { instanceID = 1, x = -4000, y = -4000 }
    local toFail = { instanceID = 1, x = -4500, y = -4500 }
    tp:RequestPath(fromFail, toFail, { faction = "Alliance", level = 50 }, {})
    assertEq(tp.activePath, nil, "Failed route leaves activePath nil")
    assertTrue(tp._failedDestKey ~= nil, "Failed route must record _failedDestKey for backoff")
    -- One 12y step off blocked start allows immediate recovery retry; a second failure engages 12s / 60y backoff
    tp:CheckOffPath({ instanceID = 1, x = -4020, y = -4000 }, { faction = "Alliance", level = 50 })
    fakeNow = fakeNow + 1.0
    local retriedTooSoon = tp:CheckOffPath({ instanceID = 1, x = -4040, y = -4000 }, { faction = "Alliance", level = 50 })
    assertEq(retriedTooSoon, false, "CheckOffPath within 12s / 60y backoff after repeated failure must not retry failed destination")

    tp:Cancel()
    tp:ClearCache()
    _G.LibStub = savedLibStub
    _G.GetTime = savedGetTime
    _G.CreateFrame = savedCF
    eb.frame = savedEbFrame
    CR.currentPlan = savedPlan
    CR.lastSnapshot = savedSnap
    eb.MarkDirty = savedMarkDirty
    eb.DispatchPlan = savedDispatch
    eb.dirty = savedDirty
    cap.GetReputations = savedGetReps
    cap.GetSkills = savedGetSkills
    cap.GetPosition = savedGetPos
    cap._cachedReps = savedCachedReps
    cap._cachedSkills = savedCachedSkills
end

print("[Test 87] Circular Route buttons (transparent background, gold icon tint only) & usable quest-item non-overlap")
do
    local CR = _G.ChronoRoute
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local dbBar = assert(CR.UI.DungeonRecommendBar, "DungeonRecommendBar required")
    local vaBar = assert(CR.UI.VendorAlertBar, "VendorAlertBar required")

    local savedCF = _G.CreateFrame
    local savedUIParent = _G.UIParent
    local savedCQL = _G.C_QuestLog
    local savedSpecialItem = _G.GetQuestLogSpecialItemInfo
    local savedTracker = _G.QuestObjectiveTracker
    local savedMode = CR.Config:Get("mode")
    local savedPinned = CR.Config.charDb.manualPinnedQuestID
    local savedDbFrame = dbBar.frame
    local savedVaFrame = vaBar.frame

    local function MakeMockFrame()
        local w = { _shown = true, _points = {}, _level = 1, _alpha = 1 }
        function w:SetSize(x, y) self._w, self._h = x, y end
        function w:SetWidth(x) self._w = x end
        function w:SetHeight(y) self._h = y end
        function w:GetWidth() return self._w or 240 end
        function w:GetHeight() return self._h or 40 end
        function w:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function w:ClearAllPoints() self._points = {} end
        function w:SetAllPoints() end
        function w:EnableMouse() end
        function w:RegisterForClicks() end
        function w:SetFrameLevel(l) self._level = l end
        function w:GetFrameLevel() return self._level or 1 end
        function w:SetBackdrop() end
        function w:SetBackdropColor() end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:IsShown() return self._shown == true end
        function w:SetAlpha(a) self._alpha = a end
        function w:SetTexture(t) self._tex = t end
        function w:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function w:SetVertexColor(r, g, b, a) self._vcolor = { r, g, b, a } end
        function w:SetTexCoord() end
        function w:SetText(t) self._text = t end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:SetHighlightTexture(t)
            local hl = MakeMockFrame()
            hl._tex = t
            self._hl = hl
            return hl
        end
        function w:CreateTexture() return MakeMockFrame() end
        function w:CreateFontString() return MakeMockFrame() end
        function w:SetScript() end
        return w
    end

    _G.UIParent = MakeMockFrame()
    _G.CreateFrame = function() return MakeMockFrame() end

    -- 1) Objectives Tracker Route button: compact 12x12 circle beneath POI pin, no opaque bg/glow, gold when pinned
    local blkPlain = MakeMockFrame()
    local blkWithItem = MakeMockFrame()
    local fakePoiBtn = MakeMockFrame()
    local fakeItemBtn = MakeMockFrame()
    blkWithItem.poiButton = fakePoiBtn
    blkWithItem.ItemButton = fakeItemBtn -- WoW 11.x capitalized ItemButton field

    _G.C_QuestLog = {
        GetNumQuestWatches = function() return 2 end,
        GetQuestIDForQuestWatchIndex = function(i) return (i == 1) and 9101 or 9102 end,
        GetLogIndexForQuestID = function() return nil end,
    }
    _G.GetQuestLogSpecialItemInfo = nil
    _G.QuestObjectiveTracker = {
        GetExistingBlock = function(_, qID)
            if qID == 9101 then return blkPlain end
            if qID == 9102 then return blkWithItem end
            return nil
        end,
    }

    CR.Config:Set("mode", "target")
    CR.Config.charDb.manualPinnedQuestID = 9101
    rqt:UpdateTrackerRouteButtons({
        orderedNodes = {
            { id = "obj:9101:1", kind = "objective", questID = 9101 },
            { id = "obj:9102:1", kind = "objective", questID = 9102 },
        },
    }, {}, _G.QuestObjectiveTracker)

    local bPlain = rqt:GetBlockRouteButton(blkPlain)
    local bItem = rqt:GetBlockRouteButton(blkWithItem)
    assertTrue(bPlain ~= nil and bPlain.icon ~= nil, "Plain tracker block must have Route button with icon")
    assertEq(bPlain._w, 12, "Tracker Route button width must be 12px")
    assertEq(bPlain._h, 12, "Tracker Route button height must be 12px")
    assertEq(bItem._w, 12, "POI-anchored Route button width must be 12px")
    assertEq(bItem._h, 12, "POI-anchored Route button height must be 12px")
    assertEq(bPlain.bg, nil, "Route button must NOT have an opaque background rectangle")
    assertEq(bPlain.glow, nil, "Route button must NOT have a square glow overlay")
    assertEq(bPlain.icon._color, nil, "Route icon must NOT replace Icon.tga with SetColorTexture")
    assertTrue(bPlain.icon._vcolor ~= nil and bPlain.icon._vcolor[1] == 1.00 and bPlain.icon._vcolor[3] < 0.25,
        "Active Route icon must tint circle gold via SetVertexColor")
    assertTrue(bItem ~= nil and bItem.icon ~= nil and bItem.icon._vcolor ~= nil and bItem.icon._vcolor[3] > 0.80,
        "Inactive Route icon must stay muted silver via SetVertexColor")

    assertTrue(#bItem._points >= 1 and bItem._points[1][1] == "TOP" and bItem._points[1][2] == fakePoiBtn and bItem._points[1][3] == "BOTTOM"
        and bItem._points[1][5] <= -2,
        "Route button must anchor TOP to BOTTOM of poiButton beneath the ? pin (y <= -2), clear of ItemButton")
    assertTrue(#bPlain._points >= 1 and bPlain._points[1][1] == "TOP" and bPlain._points[1][3] == "TOPLEFT"
        and bPlain._points[1][4] <= -12 and bPlain._points[1][5] <= -20,
        "Fallback Route button without poiButton must anchor in the left pin gutter beneath the pin")

    -- Verify usable item block without poiButton still stays safely in the left pin gutter (away from right edge)
    local blkNoRefItem = MakeMockFrame()
    _G.C_QuestLog.GetNumQuestWatches = function() return 1 end
    _G.C_QuestLog.GetQuestIDForQuestWatchIndex = function() return 9103 end
    _G.C_QuestLog.GetLogIndexForQuestID = function(qID) return (qID == 9103) and 5 or nil end
    _G.GetQuestLogSpecialItemInfo = function(idx) if idx == 5 then return "|Hitem:10467|h[Egg]|h", 132834 end end
    _G.QuestObjectiveTracker.GetExistingBlock = function(_, qID) return (qID == 9103) and blkNoRefItem or nil end
    rqt:UpdateTrackerRouteButtons({ orderedNodes = { { id = "obj:9103:1", kind = "objective", questID = 9103 } } }, {}, _G.QuestObjectiveTracker)
    local bFallback = rqt:GetBlockRouteButton(blkNoRefItem)
    assertTrue(bFallback ~= nil and bFallback._points[1][3] == "TOPLEFT" and bFallback._points[1][4] <= -12,
        "Route button in left pin gutter stays completely clear of right-edge usable quest item")

    -- 2) DungeonRecommendBar & VendorAlertBar routeBtns use circle icon tint only (no bg/glow squares)
    dbBar.frame = nil
    local fDb = dbBar:EnsureFrame()
    assertEq(fDb.routeBtn.bg, nil, "DungeonRecommendBar routeBtn must not have opaque bg square")
    assertEq(fDb.routeBtn.glow, nil, "DungeonRecommendBar routeBtn must not have yellow glow square")
    vaBar.frame = nil
    local fVa = vaBar:EnsureFrame()
    assertEq(fVa.vendorBtn.routeBtn.bg, nil, "Vendor routeBtn must not have opaque bg square")
    assertEq(fVa.vendorBtn.routeBtn.glow, nil, "Vendor routeBtn must not have yellow glow square")
    assertEq(fVa.ahBtn.routeBtn.bg, nil, "AH routeBtn must not have opaque bg square")
    assertEq(fVa.ahBtn.routeBtn.glow, nil, "AH routeBtn must not have yellow glow square")

    _G.CreateFrame = savedCF
    _G.UIParent = savedUIParent
    _G.C_QuestLog = savedCQL
    _G.GetQuestLogSpecialItemInfo = savedSpecialItem
    _G.QuestObjectiveTracker = savedTracker
    CR.Config:Set("mode", savedMode)
    CR.Config.charDb.manualPinnedQuestID = savedPinned
    dbBar.frame = savedDbFrame
    vaBar.frame = savedVaFrame
end

print("[Test 88] Feathered gradient active highlight, travel At/To suppression & tuned BackgroundScheduler")
do
    local CR = _G.ChronoRoute
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local sched = assert(CR.BackgroundScheduler, "BackgroundScheduler required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local arrow = assert(CR.Navigation.Arrow, "Arrow required")

    -- 1) Feathered horizontal gradient active quest highlight
    local savedCreateColor = _G.CreateColor
    _G.CreateColor = function(r, g, b, a)
        return { r = r, g = g, b = b, a = a }
    end

    local createTexCalls = 0
    local blk88 = { _shown = true }
    function blk88:IsShown() return self._shown == true end
    function blk88:CreateTexture()
        createTexCalls = createTexCalls + 1
        local t = { _shown = false, _points = {} }
        function t:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function t:SetVertexColor(r, g, b, a) self._vcolor = { r, g, b, a } end
        function t:SetGradient(orient, leftC, rightC)
            self._gradient = { orient = orient, left = leftC, right = rightC }
        end
        function t:SetBlendMode(m) self._blend = m end
        function t:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function t:SetWidth(w) self._w = w end
        function t:SetHeight(h) self._h = h end
        function t:Show() self._shown = true end
        function t:Hide() self._shown = false end
        return t
    end

    local mockTrk88 = { GetExistingBlock = function(_, qID) return (qID == 98801) and blk88 or nil end }
    local g88 = CR.Graph.QuestGraph:New():BuildFromRecords({
        [98801] = {
            questID = 98801, name = "Gradient Highlight Test", minLevel = 50, questLevel = 52,
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 1446, instanceID = 1, x = 50, y = 50, coordSpace = "map" } } } },
        },
    })
    local plan88 = { mode = "auto", preset = "leveling", graph = g88, orderedNodes = { g88.nodes["obj:98801:1"] } }
    local snap88 = { position = { uiMapID = 1446, instanceID = 1, x = 50, y = 50, coordSpace = "map" }, activeQuests = { [98801] = { questID = 98801, isComplete = false } } }
    local savedArea88 = CR.lastAreaRes
    CR.lastAreaRes = nil

    rqt:UpdateActiveHighlights(plan88, snap88, mockTrk88)
    local hl = rqt:GetBlockHighlightState(blk88)
    assertTrue(hl ~= nil and hl.visible == true, "Block 98801 must be highlighted")
    assertTrue(hl.scrim ~= nil and hl.bg ~= nil and hl.barGlow ~= nil and hl.bar ~= nil and hl.top ~= nil and hl.bottom ~= nil,
        "Highlight must allocate scrim, bg, barGlow, bar, top, and bottom layers")
    for _, key in ipairs({ "scrim", "bg", "barGlow", "top", "bottom" }) do
        local tex = hl[key]
        assertTrue(tex._gradient ~= nil and tex._gradient.orient == "HORIZONTAL", key .. " must use HORIZONTAL SetGradient")
        assertEq(tex._gradient.right.a, 0, key .. " gradient must fade to alpha=0 on the right")
        assertEq(tex._color[1], 1, key .. " gradient base texture must be white (1,1,1,1)")
    end
    assertEq(hl.bar._w, 2, "Accent bar width must be slim 2px")
    assertEq(createTexCalls, 6, "Initial highlight must pre-allocate exact 6 textures")
    for _, key in ipairs({ "scrim", "bg", "bar", "top", "bottom" }) do
        local pt = hl[key]._points[1]
        assertTrue(pt ~= nil and pt[4] <= -28, key .. " left edge must extend outside the POI pin (x <= -28)")
    end
    assertTrue(hl.top._points[1][5] >= 7, "Top highlight hairline must clear the top rim of the ? pin (y >= 7)")

    -- Toggle hide/show reuses existing textures cleanly without allocating new textures
    rqt:UpdateActiveHighlights({ orderedNodes = {} }, snap88, mockTrk88)
    assertEq(hl.visible, false, "Clearing highlight must hide state")
    assertEq(hl.scrim._shown, false, "Clearing highlight must hide scrim")
    assertEq(hl.barGlow._shown, false, "Clearing highlight must hide barGlow")
    rqt:UpdateActiveHighlights(plan88, snap88, mockTrk88)
    assertEq(createTexCalls, 6, "Re-showing highlight must reuse cached textures (zero frame/texture churn)")
    rqt:UpdateActiveHighlights({ orderedNodes = {} }, snap88, mockTrk88)
    CR.lastAreaRes = savedArea88
    _G.CreateColor = savedCreateColor

    -- 2) Travel At:/To: suppression for named travel legs & zone-stem matching
    assertEq(td:ShouldShowTravelPlace({ label = "Fly from Stormwind, Elwynn to Booty Bay, Stranglethorn" }), false, "Named flight must suppress duplicate At/To")
    assertEq(td:ShouldShowTravelPlace({ label = "Boat: Steamwheedle Port -> Powderfuse Port" }), false, "Named boat must suppress duplicate At/To")
    assertEq(td:ShouldShowTravelPlace({ label = "Go to Flight Master: Stormwind, Elwynn" }), false, "Named Flight Master approach must suppress duplicate At/To")
    assertEq(td:ShouldShowTravelPlace({ label = "Use Hearthstone (Stormwind — saves ~2m)" }), false, "Named hearthstone must suppress duplicate At/To")
    assertEq(td:ShouldShowTravelPlace({ label = "Travel to waypoint" }), true, "Generic Travel to waypoint may keep destination place")
    assertEq(td:ShouldShowTravelPlace({ label = "Use Hearthstone" }), true, "Bare Use Hearthstone may keep destination place")

    assertEq(td:FilterRedundantDetail("Fly from Stormwind, Elwynn to Booty Bay, Stranglethorn", "To: Stranglethorn Vale"), nil,
        "FilterRedundantDetail must drop Stranglethorn Vale when Stranglethorn appears in title")
    assertEq(td:FilterRedundantDetail("Go to Flight Master: Stormwind, Elwynn", "At: Elwynn Forest"), nil,
        "FilterRedundantDetail must drop Elwynn Forest when Elwynn appears in title")
    assertEq(td:FilterRedundantDetail("Fly from Stormwind, Elwynn to Lakeshire, Redridge", "To: Redridge Mountains"), nil,
        "FilterRedundantDetail must drop Redridge Mountains when Redridge appears in title")
    assertEq(td:FilterRedundantDetail("Walk to flight master", "To: Everlook"), "To: Everlook",
        "Non-redundant destination on generic walk must remain visible")
    assertEq(td:FilterRedundantDetail("Turn in: Ironforge Report", "To: King Magni — Ironforge"), "To: King Magni — Ironforge",
        "NPC turn-in line must remain visible")

    local savedPlanJ = oracle.PlanJourney
    local savedGetLeg = oracle.GetActiveLeg
    local savedArrSet = arrow.SetTarget
    local savedPlan88, savedSnap88 = CR.currentPlan, CR.lastSnapshot
    local capturedArrow88 = nil
    arrow.SetTarget = function(_, arg) capturedArrow88 = arg end

    local legScenario = nil
    oracle.PlanJourney = function() return { mode = legScenario.kind, seconds = 60, legs = { legScenario } } end
    oracle.GetActiveLeg = function() return legScenario, 1 end

    legScenario = { kind = "boat", label = "Boat: Steamwheedle Port -> Powderfuse Port", to = { uiMapID = 1447, x = 60, y = 40 } }
    eb:DispatchPlan(plan88, snap88)
    assertTrue(capturedArrow88 ~= nil, "DispatchPlan must pass boat leg to Arrow:SetTarget")
    assertEq(capturedArrow88.subtitle, nil, "Boat leg Arrow subtitle must not show redundant At: place")

    legScenario = { kind = "taxi", label = "Fly from Stormwind, Elwynn to Booty Bay, Stranglethorn", to = { uiMapID = 1434, x = 27, y = 77 } }
    eb:DispatchPlan(plan88, snap88)
    assertEq(capturedArrow88.subtitle, nil, "Flight leg Arrow subtitle must not show redundant At: place")

    legScenario = { kind = "portal", label = "Travel to waypoint", to = { uiMapID = 1453, x = 50, y = 50 } }
    eb:DispatchPlan(plan88, snap88)
    assertEq(capturedArrow88.subtitle, nil, "Arrow subtitle must stay minimal even on generic travel legs")
    assertEq(CR.UI.TrackerDock:ShouldShowTravelPlace(legScenario), true,
        "TrackerDock must still show destination place for generic Travel to waypoint leg")

    oracle.PlanJourney = savedPlanJ
    oracle.GetActiveLeg = savedGetLeg
    arrow.SetTarget = savedArrSet
    CR.currentPlan, CR.lastSnapshot = savedPlan88, savedSnap88

    -- 3) Tuned BackgroundScheduler priority (4.00ms OOC solver cap, 4ms interval, same-frame lock & combat cap intact)
    local savedInCombat88 = _G.InCombatLockdown
    _G.InCombatLockdown = function() return false end
    sched:Reset()
    sched:OnFrame(0.016)
    local ok88a, b88a = sched:AcquireSlice("solver", 4.0, 200.0)
    assertEq(ok88a, true, "First tuned solver slice must succeed")
    assertEq(b88a, 4.00, "Tuned out-of-combat solver cap must grant 4.00ms")
    local ok88same = sched:AcquireSlice("terrain", 2.5, 200.0)
    assertEq(ok88same, false, "Same-frame mutex must remain enforced")
    sched:OnFrame(0.016)
    local ok88b, b88b = sched:AcquireSlice("solver", 4.0, 200.005)
    assertEq(ok88b, true, "Next frame after 4ms interval must grant solver slice")
    assertEq(b88b, 4.00, "Follow-up tuned solver slice must grant 4.00ms")

    _G.InCombatLockdown = function() return true end
    sched:OnFrame(0.016)
    local ok88c, b88c = sched:AcquireSlice("solver", 4.0, 201.0)
    assertEq(ok88c, true, "Combat slice must still run after interval")
    assertTrue(b88c <= 0.35 + 1e-6, "Combat solver cap must stay strict <= 0.35ms")
    sched:Reset()
    _G.InCombatLockdown = savedInCombat88
end

print("[Test 89] Universal opportunistic turn-ins & nearby undiscovered FP discovery across all modes (including turnins)")
do
    local CR = _G.ChronoRoute
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    -- Isolate known flight nodes in charDb so observed EK network controls discovery deterministically
    CR.Config:Init()
    local savedKnown = CR.Config.charDb.knownFlightNodes
    local savedObs = CR.Config.charDb.observedFlightContinents
    CR.Config.charDb.knownFlightNodes = {}
    CR.Config.charDb.observedFlightContinents = {}
    oracle:ClearCache()

    -- Burning Steppes (uiMapID 1428, instanceID 0): Morgan's Vigil (nodeID 71) is at world (-8365.07, -2736.92)
    local function MkBS(wx, wy, mx, my)
        return {
            uiMapID = 1428, instanceID = 0,
            x = mx or 84.4, y = my or 68.3,
            mapX = mx or 84.4, mapY = my or 68.3,
            worldX = wx, worldY = wy,
            coordSpace = "world",
        }
    end
    local pStart = MkBS(-8465, -2637, 81.5, 65.5)
    local pSidePickup = MkBS(-8420, -2685, 82.8, 66.8)
    local pSideTurnin = MkBS(-8400, -2700, 83.4, 67.2)
    local pTurnin = MkBS(-8240, -2840, 87.5, 71.0)
    local pTargetObj = MkBS(-8250, -2830, 87.2, 70.7)
    local pDungeon = MkBS(-8220, -2860, 88.0, 71.5)

    -- 1) Unobserved continent safeguard: empty knownFlightNodes & observedFlightContinents -> no spurious discover_fp
    local gUnobs = qg:New():BuildFromRecords({
        [98901] = {
            questID = 98901, name = "Turnin Only Route", minLevel = 50, questLevel = 54,
            starters = { { npcID = 99000, uiMapID = 1428, instanceID = 0, x = pStart.x, y = pStart.y, worldX = pStart.worldX, worldY = pStart.worldY, coordSpace = "world" } },
            finishers = { { npcID = 99001, uiMapID = 1428, instanceID = 0, x = pTurnin.x, y = pTurnin.y, worldX = pTurnin.worldX, worldY = pTurnin.worldY, coordSpace = "world" } },
        },
    })
    local snapUnobs = {
        position = pStart, level = 55, faction = "Alliance",
        activeQuests = { [98901] = { questID = 98901, isComplete = true } },
        completedQuests = {}, knownFlightNodes = {},
    }
    local colUnobs = lc:Collapse(gUnobs, snapUnobs, {})
    local planUnobs = rs:CreateSolveJob(colUnobs, {}, snapUnobs, { mode = "auto", autoPreset = "turnins" }):RunToCompletion()
    assertContainsNode(planUnobs.orderedNodes, "turnin:98901", "Unobserved turnin route must still include turnin:98901")
    assertNotContainsNode(planUnobs.orderedNodes, "discover_fp:71",
        "Unobserved continent must not inject spurious discover_fp nodes")

    -- 2) Observed EK (Stormwind [2] known, Morgan's Vigil [71] unknown) in autoPreset="turnins": weaves discover_fp:71
    local snapTurnin = {
        position = pStart, level = 55, faction = "Alliance",
        activeQuests = { [98901] = { questID = 98901, isComplete = true } },
        completedQuests = {},
        knownFlightNodes = { [2] = true, [71] = false },
    }
    local colTurnin = lc:Collapse(gUnobs, snapTurnin, {})
    local planTurnin = rs:CreateSolveJob(colTurnin, {}, snapTurnin, { mode = "auto", autoPreset = "turnins" }):RunToCompletion()
    assertContainsNode(planTurnin.orderedNodes, "discover_fp:71",
        "auto:turnins mode must weave nearby undiscovered Morgan's Vigil FP (71)")
    assertContainsNode(planTurnin.orderedNodes, "turnin:98901",
        "auto:turnins mode must keep turnin:98901")

    -- UI formatting & redundant detail filter for discover_fp
    local fpNodeObj = nil
    for _, n in ipairs(planTurnin.orderedNodes) do
        if n.id == "discover_fp:71" then fpNodeObj = n; break end
    end
    assertTrue(fpNodeObj ~= nil, "discover_fp:71 node object must exist in orderedNodes")
    local fpTitle = td:FormatNodeLine(fpNodeObj, colTurnin.graph, snapTurnin, planTurnin)
    local fpPlain = tostring(fpTitle):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    assertTrue(fpPlain:find("Discover Flight Point: Morgan's Vigil", 1, true) ~= nil,
        "TrackerDock must format discover_fp title cleanly, got: " .. tostring(fpTitle))
    local fpDetail = td:ResolveLocationDetails(fpNodeObj, colTurnin.graph, snapTurnin)
    assertEq(td:FilterRedundantDetail(fpTitle, fpDetail), nil,
        "Redundant 'At: Burning Steppes' must be stripped when already named in FP title")

    -- Learning FP [71] and running StabilizePlan prunes discover_fp:71 immediately
    snapTurnin.knownFlightNodes[71] = true
    oracle:ClearCache(true)
    local freshAfter = rs:CreateSolveJob(colTurnin, {}, snapTurnin, { mode = "auto", autoPreset = "turnins" }):RunToCompletion()
    local stabTurnin = rs:StabilizePlan(planTurnin, freshAfter, colTurnin, snapTurnin, { oracle = oracle, config = { mode = "auto", autoPreset = "turnins" } })
    assertNotContainsNode(stabTurnin.orderedNodes, "discover_fp:71",
        "StabilizePlan must remove discover_fp:71 once Morgan's Vigil FP is known")

    -- 3) Target Focused AND Dungeon Prep Focused modes weave en-route ready turn-ins AND nearby undiscovered FPs while excluding non-closure pickups
    local gMix = qg:New():BuildFromRecords({
        [98902] = {
            questID = 98902, name = "Focused Main Objective", minLevel = 50, questLevel = 54,
            objectives = { { index = 1, kind = "kill", locations = { pTargetObj } } },
            finishers = { { npcID = 99002, uiMapID = 1428, instanceID = 0, x = pTurnin.x, y = pTurnin.y, worldX = pTurnin.worldX, worldY = pTurnin.worldY, coordSpace = "world" } },
        },
        [98903] = {
            questID = 98903, name = "On-Route Completed Side", minLevel = 50, questLevel = 54,
            starters = { { npcID = 99003, uiMapID = 1428, instanceID = 0, x = pSideTurnin.x, y = pSideTurnin.y, worldX = pSideTurnin.worldX, worldY = pSideTurnin.worldY, coordSpace = "world" } },
            finishers = { { npcID = 99003, uiMapID = 1428, instanceID = 0, x = pSideTurnin.x, y = pSideTurnin.y, worldX = pSideTurnin.worldX, worldY = pSideTurnin.worldY, coordSpace = "world" } },
        },
        [98904] = {
            questID = 98904, name = "On-Route Side Pickup", minLevel = 50, questLevel = 54,
            starters = { { npcID = 99004, uiMapID = 1428, instanceID = 0, x = pSidePickup.x, y = pSidePickup.y, worldX = pSidePickup.worldX, worldY = pSidePickup.worldY, coordSpace = "world" } },
            objectives = { { index = 1, kind = "kill", locations = { pTargetObj } } },
            finishers = { { npcID = 99004, uiMapID = 1428, instanceID = 0, x = pTurnin.x, y = pTurnin.y, worldX = pTurnin.worldX, worldY = pTurnin.worldY, coordSpace = "world" } },
        },
        [98905] = {
            questID = 98905, name = "Dungeon Prep Objective", minLevel = 50, questLevel = 55,
            isDungeon = true, dungeonID = 9999,
            starters = { { npcID = 99005, uiMapID = 1428, instanceID = 0, x = pTargetObj.x, y = pTargetObj.y, worldX = pTargetObj.worldX, worldY = pTargetObj.worldY, coordSpace = "world" } },
            objectives = { { index = 1, kind = "kill", locations = { pDungeon } } },
        },
    })
    local snapMix = {
        position = pStart, level = 55, faction = "Alliance",
        activeQuests = {
            [98902] = { questID = 98902, isComplete = false, objectives = { { text = "0/5", numFulfilled = 0, numRequired = 5, finished = false } } },
            [98903] = { questID = 98903, isComplete = true },
        },
        completedQuests = {},
        knownFlightNodes = { [2] = true, [71] = false },
    }
    local colMix = lc:Collapse(gMix, snapMix, { targetSet = { [98902] = true } })
    local clustersMix = sc:Build(colMix, false)
    local planFocused = rs:CreateSolveJob(colMix, clustersMix, snapMix, {
        mode = "target",
        targetSubMode = "focused",
        targetQuests = { 98902 },
    }):RunToCompletion()
    assertContainsNode(planFocused.orderedNodes, "obj:98902:1", "Target focused plan must keep primary objective")
    assertContainsNode(planFocused.orderedNodes, "turnin:98903", "Target focused plan must weave on-route ready quest turn-in 98903")
    assertContainsNode(planFocused.orderedNodes, "discover_fp:71", "Target focused plan must weave nearby undiscovered FP 71")
    assertNotContainsNode(planFocused.orderedNodes, "pickup:98904", "Target focused plan must still exclude unrelated side pickup 98904")

    -- Manually build dungeon_prep orderedNodes ending in dungeon:9999 to verify WeaveEnRoute + WeaveFP preserve dungeon tail
    local dOrdered = {
        colMix.graph.nodes["pickup:98905"],
        { id = "dungeon:9999", kind = "dungeon", dungeonID = 9999, label = "Enter Test Dungeon", locations = { pDungeon } },
    }
    local dpCfg = { mode = "dungeon_prep", targetSubMode = "focused", closureSet = { [98905] = true } }
    dOrdered = rs:WeaveEnRouteTurninsAndPickups(dOrdered, pStart, colMix, snapMix, dpCfg, oracle, {})
    dOrdered = rs:WeaveNearbyFlightDiscoveries(dOrdered, pStart, snapMix, oracle, {})
    assertContainsNode(dOrdered, "turnin:98903", "Dungeon Prep focused must weave on-route ready turn-in 98903")
    assertContainsNode(dOrdered, "discover_fp:71", "Dungeon Prep focused must weave nearby undiscovered FP 71")
    assertNotContainsNode(dOrdered, "pickup:98904", "Dungeon Prep focused must exclude unrelated side pickup 98904")
    assertEq(dOrdered[#dOrdered].id, "dungeon:9999", "Dungeon entrance node must remain final step after weaving turn-ins and FPs")

    CR.Config.charDb.knownFlightNodes = savedKnown
    CR.Config.charDb.observedFlightContinents = savedObs
    oracle:ClearCache()
end

print("[Test 90] Anti-oscillation (Chillwind <-> Aerie Peak for Sister Pamela), exit-walk triangle inequality & completed-leg hysteresis")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local eb = assert(CR.EventBus, "EventBus required")

    local savedCommitted = oracle._committedJourney
    local savedLocked = oracle._lockedItinerary
    oracle:ClearCache()

    local pCW = net.FLIGHT_NODES[66] -- Chillwind Camp, WPL
    local pAP = net.FLIGHT_NODES[43] -- Aerie Peak, Hinterlands
    local pIF = net.FLIGHT_NODES[6]  -- Ironforge, Dun Morogh
    local pam = { uiMapID = 1423, instanceID = 0, x = 36.5, y = 90.9, mapX = 36.5, mapY = 90.9, coordSpace = "map" }
    local snapEK = {
        faction = "Alliance",
        level = 56,
        knownFlightNodes = { [2] = true, [6] = true, [7] = true, [8] = true, [14] = true, [16] = true, [43] = true, [66] = true },
    }

    -- 1) Sister Pamela from Chillwind Camp must walk directly (never fly back to Aerie Peak)
    local jFromCW = oracle:PlanJourney(pCW, pam, snapEK)
    assertEq(jFromCW.mode, "walk", "From Chillwind Camp to Sister Pamela must walk directly, got: " .. tostring(jFromCW.mode))

    -- From Aerie Peak to Sister Pamela: must never create a 2-cycle back to Aerie Peak
    local jFromAP = oracle:PlanJourney(pAP, pam, snapEK)
    if jFromAP.mode == "taxi" and jFromAP.legs and jFromAP.legs[1] and jFromAP.legs[1].destNode then
        local firstDest = jFromAP.legs[1].destNode
        oracle:ClearCache()
        local jNext = oracle:PlanJourney(firstDest, pam, snapEK)
        assertTrue(jNext.mode == "walk" or (jNext.legs[1] and jNext.legs[1].destNode and jNext.legs[1].destNode.nodeID ~= 43),
            "After landing from Aerie Peak at node " .. tostring(firstDest.nodeID) .. ", router must NEVER fly back to Aerie Peak")
    end

    -- From Ironforge to Sister Pamela: Hinterlands mountain wall ensures Chillwind Camp (66) beats Aerie Peak (43)
    oracle:ClearCache()
    local jFromIF = oracle:PlanJourney(pIF, pam, snapEK)
    assertEq(jFromIF.mode, "taxi", "From Ironforge to Sister Pamela must fly north")
    local ifDestID = nil
    for _, lg in ipairs(jFromIF.legs or {}) do
        if lg.kind == "taxi" and lg.destNode then
            ifDestID = lg.destNode.nodeID
        end
    end
    assertEq(ifDestID, 66, "Ironforge -> Sister Pamela must land at Chillwind Camp (66), not Aerie Peak (43)")

    -- 2) Completed-leg hysteresis must never force backtracking to re-take a finished flight
    oracle:ClearCache()
    local _ = oracle:PlanJourney(pIF, pam, snapEK) -- commits taxi:6->66
    assertTrue(oracle._committedJourney ~= nil and #oracle._committedJourney.tokens >= 1,
        "PlanJourney from Ironforge must commit taxi:6->66")
    -- Landing at Chillwind Camp with stale commitment still present: PlanJourney must immediately choose walk and clear commitment
    local jLanded = oracle:PlanJourney(pCW, pam, snapEK)
    assertEq(jLanded.mode, "walk", "Landing at Chillwind Camp with stale Ironforge commitment must walk to Sister Pamela, not backtrack")
    assertEq(oracle._committedJourney, nil, "Reaching final walk leg must clear completed _committedJourney")

    -- OnTransitEnded pops completed taxi token cleanly
    local _ = oracle:PlanJourney(pIF, pam, snapEK)
    assertTrue(oracle._committedJourney ~= nil, "Flight commitment present before OnTransitEnded")
    oracle:OnTransitEnded(pCW)
    assertEq(oracle._committedJourney, nil, "OnTransitEnded must pop single-leg completed taxi token cleanly")

    -- 3) Global no-2-cycle check across nearby Eastern Kingdoms hub pairs to third-zone destinations
    local pairsToCheck = {
        { 66, 43, pam },
        { 14, 16, pam },
        { 12, 5,  { uiMapID = 1433, instanceID = 0, x = 80.0, y = 40.0, mapX = 80.0, mapY = 40.0, coordSpace = "map" } },
    }
    local snapAll = {
        faction = "Alliance", level = 56,
        knownFlightNodes = { [2]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true, [12]=true, [14]=true, [16]=true, [43]=true, [66]=true },
    }
    for _, spec in ipairs(pairsToCheck) do
        local aID, bID, dest = spec[1], spec[2], spec[3]
        local nA, nB = net.FLIGHT_NODES[aID], net.FLIGHT_NODES[bID]
        oracle:ClearCache()
        local jAB = oracle:PlanJourney(nA, dest, snapAll)
        oracle:ClearCache()
        local jBA = oracle:PlanJourney(nB, dest, snapAll)
        local abFirstDest = jAB.legs and jAB.legs[1] and jAB.legs[1].kind == "taxi" and jAB.legs[1].destNode and jAB.legs[1].destNode.nodeID or nil
        local baFirstDest = jBA.legs and jBA.legs[1] and jBA.legs[1].kind == "taxi" and jBA.legs[1].destNode and jBA.legs[1].destNode.nodeID or nil
        assertTrue(not (abFirstDest == bID and baFirstDest == aID),
            string.format("No-2-cycle violated between hubs %d and %d", aID, bID))
    end

    oracle:ClearCache()
    oracle._committedJourney = savedCommitted
    oracle._lockedItinerary = savedLocked
end

print("[Test 91] Prompt taxi->walk override on Pamela approach, symmetric FP entry penalty & smart router resource bump")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local sched = assert(CR.BackgroundScheduler, "BackgroundScheduler required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")

    local savedCommitted = oracle._committedJourney
    local savedLocked = oracle._lockedItinerary
    oracle:ClearCache()

    local pCW = assert(net.FLIGHT_NODES[66], "Chillwind Camp node 66 required")
    local pLH = assert(net.FLIGHT_NODES[67], "Light's Hope Chapel node 67 required")
    local pam = { uiMapID = 1423, instanceID = 0, x = 36.5, y = 90.9, mapX = 36.5, mapY = 90.9, coordSpace = "map" }
    local wPam = assert(net:ToWorldPos(pam), "ToWorldPos for Pamela required")
    local snapPL = {
        faction = "Alliance",
        level = 56,
        knownFlightNodes = { [2] = true, [6] = true, [14] = true, [16] = true, [43] = true, [66] = true, [67] = true },
    }

    -- 1) Riding east from Chillwind Camp toward Darrowshire switches promptly (~250y) instead of ~1,260y
    local jStart = oracle:PlanJourney(pCW, pam, snapPL)
    assertEq(jStart.mode, "taxi", "At Chillwind Camp FP, flying 66->67 starts faster than cross-zone walk")
    local posInsideLock = { instanceID = 0, uiMapID = 1422, x = pCW.x + (wPam.x - pCW.x) * 0.03, y = pCW.y + (wPam.y - pCW.y) * 0.03 }
    local jLock = oracle:PlanJourney(posInsideLock, pam, snapPL)
    assertEq(jLock.mode, "taxi", "Inside 150y hub approach lock, committed taxi stays locked against flicker")

    local posPrompt = { instanceID = 0, uiMapID = 1422, x = pCW.x + (wPam.x - pCW.x) * 0.20, y = pCW.y + (wPam.y - pCW.y) * 0.20 }
    local jPrompt = oracle:PlanJourney(posPrompt, pam, snapPL)
    assertEq(jPrompt.mode, "walk", "Riding east of Chillwind Camp toward EPL pass must switch promptly to direct walk")

    -- 2) Walk-override switching cost = 25s Tier 1 while transit<->transit stays Tier 3 (>= 210s)
    local candWalk = { seconds = 300, mode = "walk", legs = { { kind = "walk", from = posPrompt, to = wPam, seconds = 300 } } }
    local candTaxi67 = {
        seconds = 340,
        mode = "taxi",
        legs = { { kind = "taxi", originNode = pCW, destNode = pLH, from = pCW, to = pLH, seconds = 340 } },
    }
    local candTram = {
        seconds = 180,
        mode = "tram",
        legs = { { kind = "tram", transportId = "tram_stormwind_ironforge", direction = "fw", from = { instanceID = 0, uiMapID = 1453, x = -8360, y = 520 }, to = net.FLIGHT_NODES[6], seconds = 180 } },
    }
    local eWalk, tWalk = oracle:ComputeJourneySwitchingCost(candTaxi67, candWalk, posPrompt, { initialHubDist = 0 })
    assertEq(tWalk, 1, "Transit -> direct walk switch must use lightweight Tier 1 margin")
    assertEq(eWalk, oracle.SWITCH_COST_TO_WALK_SEC, "Transit -> walk activation energy outside approach lock must equal 25s")
    local eCross, tCross = oracle:ComputeJourneySwitchingCost(candTram, candTaxi67, posPrompt, { initialHubDist = 1000 })
    assertEq(tCross, 3, "Transit <-> transit switch must remain Tier 3")
    assertTrue(eCross >= 210, "Transit <-> transit Tier 3 activation energy must stay >= 210s")

    -- 3) Cross-zone geodesic walk pricing vs CITY_ADJACENT_ZONES (1.0x)
    oracle:ClearCache()
    local posInEPL = { instanceID = 0, uiMapID = 1423, x = wPam.x, y = wPam.y }
    local secEplToCW = oracle:EstimateJourneySeconds(posInEPL, pCW, { faction = "Alliance", level = 56, knownFlightNodes = {} })
    local expEplToCW = (net:PlanarDistance(posInEPL, pCW) * oracle.CROSS_ZONE_WALK_FACTOR) / oracle.GROUND_SPEED_YPS
    assertTrue(secEplToCW >= expEplToCW - 5.0, "Cross-zone geodesic walk from EPL to WPL must price the mountain pass detour (>= 1.55x)")

    local posSW = { instanceID = 0, uiMapID = 1453, x = -8833, y = 626 }
    local posGS = { instanceID = 0, uiMapID = 1429, x = -9449, y = 64 }
    local secCityAdj = oracle:EstimateJourneySeconds(posSW, posGS, { faction = "Alliance", level = 56, knownFlightNodes = {} })
    local expCityAdj = net:PlanarDistance(posSW, posGS) / oracle.GROUND_SPEED_YPS
    assertTrue(math.abs(secCityAdj - expCityAdj) < 1.0, "CITY_ADJACENT_ZONES walk (Stormwind <-> Elwynn) must keep 1.0x factor")

    -- 4) V5 hiccup-free OOC budget caps while preserving same-frame mutex and combat caps
    assertEq(tp.BUDGET_MS, 2.75, "TerrainPathfinder BUDGET_MS tuned to 2.75ms")
    assertEq(tp.BRANCH_BUDGET_MS, 1.50, "TerrainPathfinder BRANCH_BUDGET_MS tuned to 1.50ms")
    assertEq(sched.NORMAL_MIN_INTERVAL, 0.004, "BackgroundScheduler NORMAL_MIN_INTERVAL set to 0.004s")
    assertEq(sched.BUDGET_CAPS.terrain, 2.75, "BackgroundScheduler OOC terrain cap tuned to 2.75ms")
    assertEq(sched.BUDGET_CAPS.terrain_branch, 1.50, "BackgroundScheduler OOC branch cap tuned to 1.50ms")
    assertEq(sched.BUDGET_CAPS.solver, 4.50, "BackgroundScheduler OOC solver cap tuned to 4.50ms")

    local savedCombat91 = _G.InCombatLockdown
    sched:Reset()
    _G.InCombatLockdown = function() return false end
    sched:OnFrame(0.016)
    local okT91, bT91 = sched:AcquireSlice("terrain", tp.BUDGET_MS, 300.0)
    assertTrue(okT91 and math.abs(bT91 - 2.75) < 1e-6, "OOC terrain slice must grant 2.75ms")
    local okS91, _ = sched:AcquireSlice("solver", 4.5, 300.0)
    assertEq(okS91, false, "Same-frame mutex must still block second slice on same frame")
    sched:OnFrame(0.016)
    local okBr91, bBr91 = sched:AcquireSlice("terrain_branch", tp.BRANCH_BUDGET_MS, 300.005)
    assertTrue(okBr91 and math.abs(bBr91 - 1.50) < 1e-6, "OOC terrain_branch slice must grant 1.50ms after 5ms")

    _G.InCombatLockdown = function() return true end
    sched:OnFrame(0.016)
    local okCT91, bCT91 = sched:AcquireSlice("terrain", tp.BUDGET_MS, 301.0)
    assertTrue(okCT91 and bCT91 <= 0.30 + 1e-6, "Combat terrain budget must stay capped <= 0.30ms")
    sched:Reset()
    _G.InCombatLockdown = savedCombat91

    oracle:ClearCache()
    oracle._committedJourney = savedCommitted
    oracle._lockedItinerary = savedLocked
end

print("[Test 92] Level-aware mob avoidance, zone dangerOverrides & elite stronghold detouring")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")

    -- 1) ComputeMobAvoidanceProfile style escalation & ghost bypass
    local pElwynnA = { uiMapID = 1429, instanceID = 0, x = -9449, y = 64 }
    local pElwynnB = { uiMapID = 1429, instanceID = 0, x = -9600, y = 200 }
    local pWestfallA = { uiMapID = 1436, instanceID = 0, x = -10500, y = 1000 }
    local pWestfallB = { uiMapID = 1436, instanceID = 0, x = -10800, y = 1200 }
    local pEplA = { uiMapID = 1423, instanceID = 0, x = 1800, y = -4000 }
    local pEplB = { uiMapID = 1423, instanceID = 0, x = 2200, y = -4200 }

    local profTrivial = tp:ComputeMobAvoidanceProfile(0, pElwynnA, pElwynnB, { faction = "Alliance", level = 56 }, { inQuestArea = false }, nil)
    assertEq(profTrivial.style, "fastest", "Lv 56 in Elwynn (1-12) must use 'fastest' style")

    local profNormal = tp:ComputeMobAvoidanceProfile(0, pWestfallA, pWestfallB, { faction = "Alliance", level = 24 }, { inQuestArea = false }, nil)
    assertEq(profNormal.style, "balanced", "Lv 24 in Westfall (10-20, no elites) must use 'balanced' style")

    local profHigh = tp:ComputeMobAvoidanceProfile(0, pEplA, pEplB, { faction = "Alliance", level = 54 }, { inQuestArea = false }, nil)
    assertEq(profHigh.style, "roads", "Lv 54 in EPL (53-60, 60E) must escalate to 'roads' style")

    local profQuestExtreme = tp:ComputeMobAvoidanceProfile(0, pEplA, pEplB, { faction = "Alliance", level = 45 }, { inQuestArea = true }, nil)
    assertEq(profQuestExtreme.style, "roads", "Lv 45 in EPL even with inQuestArea=true must force 'roads' style")

    local profGhost = tp:ComputeMobAvoidanceProfile(0, pEplA, pEplB, { faction = "Alliance", level = 54, isGhost = true }, { inQuestArea = false }, nil)
    assertEq(profGhost.style, "fastest", "Ghost player must always use 'fastest' style")
    assertEq(profGhost.dangerOverrides, nil, "Ghost player must have nil dangerOverrides")

    -- 2) Zone dangerOverrides scaling by player level vs neighboring zones
    local ov30 = tp:ComputeMobAvoidanceProfile(0, pElwynnA, pElwynnB, { faction = "Alliance", level = 30 }, nil, nil)
    assertTrue(ov30.dangerOverrides ~= nil, "Lv 30 in EK must populate dangerOverrides")
    assertEq(ov30.dangerOverrides[1430], 25, "Lv 30 must apply 25x danger factor to Deadwind Pass (55-60)")
    assertEq(ov30.dangerOverrides[1423], 25, "Lv 30 must apply 25x danger factor to EPL (53-60)")
    assertTrue((ov30.dangerOverrides[1417] or 0) >= 4.5, "Lv 30 must apply >= 4.5x danger factor to Arathi Highlands (30-40, 40E)")
    assertEq(ov30.dangerOverrides[1429], nil, "dangerOverrides must exclude origin/destination Elwynn (1429)")

    local pWplA = { uiMapID = 1422, instanceID = 0, x = 2893.7, y = -1150.0 }
    local pWplB = { uiMapID = 1422, instanceID = 0, x = 2893.7, y = -1950.0 }
    local ov56 = tp:ComputeMobAvoidanceProfile(0, pWplA, pWplB, { faction = "Alliance", level = 56 }, nil, nil)
    assertTrue(ov56.dangerOverrides ~= nil, "Lv 56 in WPL still sees neighboring high/elite zones")
    assertEq(ov56.dangerOverrides[1429], nil, "Lv 56 must NOT penalize low-level Elwynn (1429)")
    assertEq(ov56.dangerOverrides[1431], nil, "Lv 56 must NOT penalize outleveled Duskwood (1431)")

    -- 3) GetEliteHazards level-discrepancy radius scaling & outleveling cutoff
    local haz45 = net:GetEliteHazards(0, 45)
    local haz49 = net:GetEliteHazards(0, 49)
    local haz60 = net:GetEliteHazards(0, 60)
    local function findHazard(list, id)
        for _, h in ipairs(list or {}) do
            if h.id == id then return h end
        end
        return nil
    end
    local j45 = assert(findHazard(haz45, "jintha_alor"), "Lv 45 must include Jintha-Alor elite hazard")
    local j49 = assert(findHazard(haz49, "jintha_alor"), "Lv 49 must include Jintha-Alor elite hazard")
    assertEq(j45.radius, 297, "Lv 45 (diff +4) Jintha-Alor radius must scale 1.35x -> 297y")
    assertEq(j49.radius, 253, "Lv 49 (diff 0) Jintha-Alor radius must scale 1.15x -> 253y")
    assertEq(findHazard(haz60, "jintha_alor"), nil, "Lv 60 outlevels Jintha-Alor (49+10) and must omit it")

    -- 4) End-to-end RequestPath elite stronghold detouring + native routeOpts wiring
    local savedLibStub = _G.LibStub
    local capturedOpts92 = nil
    local mockEngine = {
        HasMap = function(inst) return inst == 0 end,
        Route = function(inst, a, b, ro)
            capturedOpts92 = ro
            return {
                state = "ready",
                path = {
                    { instanceID = inst, x = a.x, y = a.y, z = 0 },
                    { instanceID = inst, x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5, z = 0 },
                    { instanceID = inst, x = b.x, y = b.y, z = 0 },
                },
            }
        end,
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return { ForeverNavigation = mockEngine }
        end
        return savedLibStub and savedLibStub(name)
    end

    tp:Cancel()
    tp:ClearCache()
    local haz55 = net:GetEliteHazards(0, 55)
    local hg55 = assert(findHazard(haz55, "hearthglen"), "Lv 55 must include Hearthglen hazard")
    local hgList = { hg55 }
    local pathLiving = nil
    tp:RequestPath(pWplA, pWplB, { faction = "Alliance", level = 55 }, {}, function(p, final)
        if final then pathLiving = p end
    end)
    assertTrue(pathLiving ~= nil and #pathLiving >= 3, "Lv 55 RequestPath across Hearthglen must return detour path")
    assertEq(capturedOpts92.style, "roads", "RequestPath in WPL at Lv 55 must pass style='roads' to engine")
    assertTrue(capturedOpts92.dangerOverrides ~= nil and (capturedOpts92.dangerOverrides[1423] or 0) >= 4.5,
        "RequestPath at Lv 55 must pass dangerOverrides into engine.Route")
    assertEq(tp:CountHostileIntersections(pathLiving, hgList, pWplA, pWplB), 0,
        "Living Lv 55 path must detour around Hearthglen elite stronghold (0 intersections)")

    -- Objective inside Hearthglen routes straight into the stronghold
    tp:ClearCache()
    local pInsideHG = { uiMapID = 1422, instanceID = 0, x = 2893.7, y = -1539.8 }
    local pathInside = nil
    tp:RequestPath(pWplA, pInsideHG, { faction = "Alliance", level = 55 }, {}, function(p, final)
        if final then pathInside = p end
    end)
    assertTrue(pathInside ~= nil and #pathInside >= 2, "Objective inside Hearthglen must still route directly into stronghold")

    -- Ghost bypasses elite hazards cleanly
    tp:ClearCache()
    local pathGhost = nil
    tp:RequestPath(pWplA, pWplB, { faction = "Alliance", level = 55, isGhost = true }, {}, function(p, final)
        if final then pathGhost = p end
    end)
    assertEq(capturedOpts92.style, "fastest", "Ghost RequestPath must pass style='fastest'")
    assertEq(capturedOpts92.dangerOverrides, nil, "Ghost RequestPath must not set dangerOverrides")
    assertTrue(tp:CountHostileIntersections(pathGhost, hgList, pWplA, pWplB) >= 1,
        "Ghost player must ignore Hearthglen elite hazard and take direct path")

    tp:Cancel()
    tp:ClearCache()
    _G.LibStub = savedLibStub
end

print("[Test 93] Geodesic distance planning: Mount Hyjal vs Southern Felwood, Timbermaw block, intra-zone probes & proximity guard")
do
    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")

    oracle:ClearCache()

    local pPlayerHyjal = { uiMapID = 2482, instanceID = 1, x = 25.0, y = 76.7, mapX = 25.0, mapY = 76.7, coordSpace = "map" }
    local pHyjalTurnin = { uiMapID = 2482, instanceID = 1, x = 90.0, y = 45.0, mapX = 90.0, mapY = 45.0, coordSpace = "map" }
    local pFelwoodSouth = { uiMapID = 1448, instanceID = 1, x = 51.4, y = 82.0, mapX = 51.4, mapY = 82.0, coordSpace = "map" }

    -- 1) Crossing graph prices Hyjal -> Southern Felwood via Darkwhisper Gorge + Winterspring + Timbermaw (> 7000y)
    local straightYards = net:PlanarDistance(pPlayerHyjal, pFelwoodSouth)
    assertTrue(straightYards < 800, "Sanity: Southern Felwood appears <800y away straight-line across the Hyjal cliff")
    local geoYards = net:EstimateGeodesicWalkYards(pPlayerHyjal, pFelwoodSouth, { faction = "Alliance", level = 56 })
    assertTrue(type(geoYards) == "number" and geoYards > 7000,
        "Geodesic walk from Mount Hyjal to Southern Felwood must route via Darkwhisper + Winterspring + Timbermaw (> 7000y), got: " .. tostring(geoYards))

    -- 2) Timbermaw-blocked snapshot disconnects Mount Hyjal from Felwood on foot
    local geoBlocked = net:EstimateGeodesicWalkYards(pPlayerHyjal, pFelwoodSouth, {
        faction = "Alliance", level = 56, reputations = { [576] = -3000 },
    })
    assertEq(geoBlocked, false, "Hostile Timbermaw reputation must report Hyjal <-> Felwood as unreachable (false)")

    -- 3) PlanJourney from Western Hyjal to Southern Felwood discovers Hyjal FP & flies instead of walking down the cliff
    local snapHyjal = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        position = pPlayerHyjal,
        knownFlightNodes = { [48] = true, [49] = true }, -- Emerald Sanctuary (48) in Felwood, Moonglade (49); Hyjal FPs undiscovered
        activeQuests = {
            [99931] = { questID = 99931, isComplete = true, level = 56 },
            [99932] = { questID = 99932, isComplete = true, level = 55 },
        },
        completedQuests = {},
        questLogCount = 2,
        questLogCap = 40,
    }
    oracle:ClearCache()
    local jFel = oracle:PlanJourney(pPlayerHyjal, pFelwoodSouth, snapHyjal)
    assertTrue(jFel.mode ~= "walk", "Hyjal -> Southern Felwood must NEVER pick cliff-crossing direct walk, got mode=" .. tostring(jFel.mode))
    if jFel.legs and jFel.legs[1] and jFel.legs[1].kind == "discover_fp" then
        assertEq(jFel.legs[1].flightNode and jFel.legs[1].flightNode.uiMapID, 2482,
            "Undiscovered FP woven from Hyjal must be in Mount Hyjal (2482), never across the cliff in Felwood")
    end

    -- 4) RouteSolver prioritizes Eastern Hyjal turn-in FIRST over Southern Felwood in both leveling & turnins modes
    local g93 = qg:New():BuildFromRecords({
        [99931] = {
            questID = 99931, name = "Hyjal Turnin Farther Straight-Line", minLevel = 54, questLevel = 56, xp = 5500, zone = 2482,
            finishers = { { uiMapID = 2482, instanceID = 1, x = 90.0, y = 45.0, mapX = 90.0, mapY = 45.0, coordSpace = "map", npcID = 999301 } },
        },
        [99932] = {
            questID = 99932, name = "Southern Felwood Turnin Behind Cliff", minLevel = 52, questLevel = 55, xp = 5500, zone = 1448,
            finishers = { { uiMapID = 1448, instanceID = 1, x = 51.4, y = 82.0, mapX = 51.4, mapY = 82.0, coordSpace = "map", npcID = 999302 } },
        },
    })
    local col93 = lc:Collapse(g93, snapHyjal, { mode = "auto", autoPreset = "turnins" })
    local clu93 = sc:Build(col93, false)
    local function solveSync(cfg)
        local job = rs:CreateSolveJob(col93, clu93, snapHyjal, cfg, oracle)
        return job:RunToCompletion()
    end
    local function firstTurninQuestID(plan)
        for _, n in ipairs((plan and plan.orderedNodes) or {}) do
            if n.kind == "discover_fp" and n.flightNode then
                assertEq(n.flightNode.uiMapID, 2482, "Any woven discover_fp step on Hyjal route must be inside Mount Hyjal (2482)")
            elseif n.kind == "turnin" and n.questID then
                return n.questID
            end
        end
        return nil
    end
    local planTurnins = solveSync({ mode = "auto", autoPreset = "turnins", solverBudgetMs = 50 })
    assertEq(firstTurninQuestID(planTurnins), 99931,
        "Turnins mode must pick Eastern Mount Hyjal (99931) BEFORE Southern Felwood (99932)")
    local planLevel = solveSync({ mode = "auto", autoPreset = "leveling", solverBudgetMs = 50 })
    assertEq(firstTurninQuestID(planLevel), 99931,
        "Leveling mode must pick Eastern Mount Hyjal (99931) BEFORE Southern Felwood (99932)")

    -- 5) Proximity promotion must NOT jump across the Hyjal <-> Felwood mountain wall
    local cliffOrder = { g93.nodes["turnin:99931"], g93.nodes["turnin:99932"] }
    local pCliffEdge = { uiMapID = 2482, instanceID = 1, x = 18.0, y = 84.0, mapX = 18.0, mapY = 84.0, coordSpace = "map" }
    local snapEdge = {
        flavor = "forever", faction = "Alliance", level = 56, position = pCliffEdge,
        activeQuests = snapHyjal.activeQuests, completedQuests = {},
    }
    assertEq(rs:FindProximityPromotedIndex(cliffOrder, col93, snapEdge), nil,
        "Proximity promotion must NOT promote a quest across an isolated zone / cliff border")

    -- 6) Intra-zone navmesh geodesic probe: switchback 2400y vs direct road 950y in same zone (1422)
    local savedLibStub = _G.LibStub
    local pStartWPL = { uiMapID = 1422, instanceID = 0, x = 2000, y = -1500, _isWorld = true }
    local pSwitchback = { uiMapID = 1422, instanceID = 0, x = 2500, y = -1500, _isWorld = true } -- 500y Euclidean, 2400y navmesh
    local pDirectRoad = { uiMapID = 1422, instanceID = 0, x = 1100, y = -1500, _isWorld = true } -- 900y Euclidean, 950y navmesh
    local probeCalls = 0
    local mockIntraEngine = {
        HasMap = function(inst) return inst == 0 end,
        Route = function(inst, a, b)
            probeCalls = probeCalls + 1
            local gx = b and b.x or 0
            if math.abs(gx - 2500) < 60 then
                return { state = "ready", yards = 2400, path = { { instanceID = inst, x = a.x, y = a.y }, { instanceID = inst, x = gx, y = b.y } } }
            elseif math.abs(gx - 1100) < 60 then
                return { state = "ready", yards = 950, path = { { instanceID = inst, x = a.x, y = a.y }, { instanceID = inst, x = gx, y = b.y } } }
            end
            return { state = "no_path" }
        end,
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then
            return { ForeverNavigation = mockIntraEngine }
        end
        return savedLibStub and savedLibStub(name)
    end

    oracle:ClearCache()
    tp:Cancel()
    tp:ClearCache()
    local gIntra = qg:New():BuildFromRecords({
        [99933] = {
            questID = 99933, name = "Close Euclidean Switchback", minLevel = 54, questLevel = 55, xp = 5000, zone = 1422,
            finishers = { { uiMapID = 1422, instanceID = 0, x = 2500, y = -1500, worldX = 2500, worldY = -1500, coordSpace = "world", npcID = 999303 } },
        },
        [99934] = {
            questID = 99934, name = "Direct Road Farther Euclidean", minLevel = 54, questLevel = 55, xp = 5000, zone = 1422,
            finishers = { { uiMapID = 1422, instanceID = 0, x = 1100, y = -1500, worldX = 1100, worldY = -1500, coordSpace = "world", npcID = 999304 } },
        },
    })
    -- Override ToWorldPos-friendly raw world coords on finisher nodes
    gIntra.nodes["turnin:99933"].locations = { pSwitchback }
    gIntra.nodes["turnin:99934"].locations = { pDirectRoad }
    local snapWPL = {
        flavor = "forever",
        faction = "Alliance",
        level = 56,
        position = pStartWPL,
        knownFlightNodes = {},
        activeQuests = {
            [99933] = { questID = 99933, isComplete = true, level = 55 },
            [99934] = { questID = 99934, isComplete = true, level = 55 },
        },
        completedQuests = {},
        questLogCount = 2,
        questLogCap = 40,
    }
    local colIntra = lc:Collapse(gIntra, snapWPL, { mode = "auto", autoPreset = "turnins" })
    local cluIntra = sc:Build(colIntra, false)
    local jobIntra = rs:CreateSolveJob(colIntra, cluIntra, snapWPL, { mode = "auto", autoPreset = "turnins", solverBudgetMs = 50 }, oracle)
    local planIntra = jobIntra:RunToCompletion()
    assertTrue(probeCalls >= 2, "RouteSolver must probe same-continent candidates via TerrainPathfinder navmesh")
    assertEq(firstTurninQuestID(planIntra), 99934,
        "Intra-zone geodesic probe must rank Direct Road (950y navmesh) BEFORE Switchback (2400y navmesh)")

    tp:Cancel()
    tp:ClearCache()
    oracle:ClearCache()
    _G.LibStub = savedLibStub
end

print("[Test 94] Custom Forever Hyjal bridges, anti same-continent taxi chaining & live taxi topology recording")
do
    local CR = _G.ChronoRoute
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")

    CR.Config:Init()
    local savedCommitted = oracle._committedJourney
    local savedLocked = oracle._lockedItinerary
    local savedObsDur = CR.Config.charDb and CR.Config.charDb.observedFlightDurations
    local savedObsTopo = CR.Config.db and CR.Config.db.observedFlightTopology
    local savedKnown = CR.Config.charDb and CR.Config.charDb.knownFlightNodes
    local savedObsCont = CR.Config.charDb and CR.Config.charDb.observedFlightContinents
    oracle:ClearCache()

    local n28 = assert(net.FLIGHT_NODES[28], "Astranaar node 28 required")
    local n3242 = assert(net.FLIGHT_NODES[3242], "Tainted Foothills node 3242 required")
    local n79 = assert(net.FLIGHT_NODES[79], "Marshal's Refuge node 79 required")

    local snapKal = {
        faction = "Alliance",
        level = 56,
        knownFlightNodes = {
            [26]=true, [27]=true, [28]=true, [33]=true, [37]=true, [39]=true, [41]=true,
            [49]=true, [52]=true, [64]=true, [65]=true, [72]=true, [79]=true, [559]=true, [3242]=true,
        },
    }

    -- 1) Custom Forever Hyjal hub routes through Everlook (52), never rocket shortcut
    local r28_3242 = assert(net:ComputeFlightRoute(n28, n3242, snapKal), "Route 28->3242 must succeed via custom bridges")
    assertTrue(r28_3242.seconds > 250, "Astranaar -> Tainted Foothills must include intermediate bridge hops (>250s), got " .. tostring(r28_3242.seconds))
    local saw52a = false
    for _, hid in ipairs(r28_3242.hops or {}) do
        if hid == 52 then saw52a = true end
    end
    assertTrue(saw52a, "Astranaar -> Tainted Foothills route must traverse Everlook (52)")

    local r3242_79 = assert(net:ComputeFlightRoute(n3242, n79, snapKal), "Route 3242->79 must succeed via 559 -> 52 + DB2")
    assertTrue(r3242_79.seconds > 700, "Tainted Foothills -> Marshal's Refuge must exceed 700s (no 336s teleport), got " .. tostring(r3242_79.seconds))

    local durDirect = net:EstimateFlightDuration(n28, n79, snapKal)
    assertTrue(durDirect < (r28_3242.seconds + r3242_79.seconds),
        "Flight duration must satisfy triangle inequality: direct 28->79 < 28->3242 + 3242->79")

    -- 2) PlanJourney from Astranaar to Un'Goro Crater picks a single direct flight leg (never via Mount Hyjal)
    local pUngoro = { uiMapID = 1449, instanceID = 1, x = 45.3, y = 8.0, mapX = 45.3, mapY = 8.0, coordSpace = "map" }
    oracle:ClearCache()
    local jUngoro = oracle:PlanJourney(n28, pUngoro, snapKal)
    assertEq(jUngoro.mode, "taxi", "Astranaar -> Un'Goro must choose taxi")
    local taxiLegs = {}
    for _, lg in ipairs(jUngoro.legs or {}) do
        if lg.kind == "taxi" then
            taxiLegs[#taxiLegs + 1] = lg
        end
    end
    assertEq(#taxiLegs, 1, "Astranaar -> Un'Goro must emit exactly 1 direct taxi leg (never 2-hop via Hyjal)")
    assertEq(taxiLegs[1].originNode.nodeID, 28, "Taxi origin must be Astranaar (28)")
    assertEq(taxiLegs[1].destNode.nodeID, 79, "Taxi destination must be Marshal's Refuge (79)")

    -- 3) Same-continent taxi->taxi anti-chaining holds even under noisy/low observed durations while multi-modal chains stay intact
    if CR.Config.charDb then
        CR.Config.charDb.observedFlightDurations = { ["28->3242"] = 20, ["3242->79"] = 20 }
    end
    net:BumpGraphRevision()
    oracle:ClearCache()
    local jAnti = oracle:PlanJourney(n28, pUngoro, snapKal)
    local antiTaxiCount = 0
    for _, lg in ipairs(jAnti.legs or {}) do
        if lg.kind == "taxi" then antiTaxiCount = antiTaxiCount + 1 end
    end
    assertEq(antiTaxiCount, 1, "Same-continent taxi->taxi chaining must remain forbidden even if A->B + B->C < A->C")
    if CR.Config.charDb then CR.Config.charDb.observedFlightDurations = savedObsDur end
    net:BumpGraphRevision()

    -- Multi-modal taxi + tram/boat must still chain cleanly across continents
    oracle:ClearCache()
    local pOrg = { uiMapID = 1454, instanceID = 1, x = 45.3, y = 63.7, mapX = 45.3, mapY = 63.7, coordSpace = "map" }
    local pBooty = net.FLIGHT_NODES[19]
    local jMulti = oracle:PlanJourney(pOrg, pBooty, snapKal)
    assertTrue(jMulti and jMulti.mode ~= "walk", "Cross-continent taxi/boat chaining must stay functional")

    -- 4) Live ObserveTaxiMap() topology capture persists custom hop edges into ChronoRouteDB.observedFlightTopology
    local savedNumTaxi = _G.NumTaxiNodes
    local savedTaxiName = _G.TaxiNodeName
    local savedTaxiType = _G.TaxiNodeGetType
    local savedGetNumRoutes = _G.GetNumRoutes
    local savedTaxiSlot = _G.TaxiGetNodeSlot
    local savedUnitFaction = _G.UnitFactionGroup

    local customID = 99941
    net.FLIGHT_NODES[customID] = {
        nodeID = customID, name = "Nordanaar Outpost, Hyjal", faction = "Neutral",
        uiMapID = 2482, instanceID = 1, x = 5100, y = -3050, mapX = 61.0, mapY = 55.0,
    }
    if CR.Config.charDb then
        CR.Config.charDb.knownFlightNodes = {}
        CR.Config.charDb.observedFlightContinents = {}
    end
    if CR.Config.db then CR.Config.db.observedFlightTopology = {} end
    net:BumpGraphRevision()

    local mockSlots = {
        { name = "Summit of Eternity, Mount Hyjal", kind = "CURRENT", routes = {} },
        { name = "Nordanaar Outpost, Hyjal", kind = "REACHABLE", routes = { { 1, 2 } } },
    }
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.NumTaxiNodes = function() return #mockSlots end
    _G.TaxiNodeName = function(i) return mockSlots[i] and mockSlots[i].name end
    _G.TaxiNodeGetType = function(i) return mockSlots[i] and mockSlots[i].kind end
    _G.GetNumRoutes = function(i) return mockSlots[i] and #mockSlots[i].routes or 0 end
    _G.TaxiGetNodeSlot = function(i, h, isSrc)
        local r = mockSlots[i] and mockSlots[i].routes and mockSlots[i].routes[h]
        return r and (isSrc and r[1] or r[2]) or nil
    end

    local upd, learned = net:ObserveTaxiMap()
    assertTrue(upd >= 2 and learned >= 2, "ObserveTaxiMap must learn nodes from mocked taxi map")
    local topoRec = CR.Config.db and CR.Config.db.observedFlightTopology and CR.Config.db.observedFlightTopology["559->" .. tostring(customID)]
    assertTrue(topoRec ~= nil and topoRec.isTopology == true and topoRec.s >= 25,
        "ObserveTaxiMap must persist newly observed custom taxi hop into ChronoRouteDB.observedFlightTopology")
    local customRoute = net:ComputeFlightRoute(net.FLIGHT_NODES[559], net.FLIGHT_NODES[customID], {
        faction = "Alliance", knownFlightNodes = { [559] = true, [customID] = true },
    })
    assertTrue(customRoute ~= nil and customRoute.hops[#customRoute.hops] == customID,
        "ComputeFlightRoute must use recorded observedFlightTopology edge for custom node")

    net.FLIGHT_NODES[customID] = nil
    _G.NumTaxiNodes = savedNumTaxi
    _G.TaxiNodeName = savedTaxiName
    _G.TaxiNodeGetType = savedTaxiType
    _G.GetNumRoutes = savedGetNumRoutes
    _G.TaxiGetNodeSlot = savedTaxiSlot
    _G.UnitFactionGroup = savedUnitFaction
    if CR.Config.charDb then
        CR.Config.charDb.observedFlightDurations = savedObsDur
        CR.Config.charDb.knownFlightNodes = savedKnown
        CR.Config.charDb.observedFlightContinents = savedObsCont
    end
    if CR.Config.db then CR.Config.db.observedFlightTopology = savedObsTopo end
    net:BumpGraphRevision()
    oracle:ClearCache()
    oracle._committedJourney = savedCommitted
    oracle._lockedItinerary = savedLocked
end

print("[Test 95] Codebase consolidation, SharedUI exports, and zero-alloc hot-path regressions")
do
    -- 1. Shared Core Utilities
    assertTrue(CR.IsSafeNumber(42) and not CR.IsSafeNumber(0/0) and not CR.IsSafeNumber("1"), "IsSafeNumber sanity")
    assertTrue(CR.IsFactionCompatible("A", "Alliance") and not CR.IsFactionCompatible("H", "Alliance") and CR.IsFactionCompatible("B", "Horde"), "IsFactionCompatible parity")
    assertTrue(CR.IsQuestCompleted(100, { completedQuests = { [100] = true } }) == true, "IsQuestCompleted true")
    assertTrue(CR.IsQuestCompleted(101, { completedQuests = { [101] = false } }) == false, "IsQuestCompleted false")
    assertTrue(type(CR.ClockMs()) == "number", "ClockMs returns number")
    local deferredRan = false
    local savedTimer = _G.C_Timer
    _G.C_Timer = nil
    CR.ScheduleDeferred(0, function() deferredRan = true end)
    _G.C_Timer = savedTimer
    assertTrue(deferredRan, "ScheduleDeferred falls back synchronously when C_Timer unavailable")
    assertEq(CR.NormalizeFactionTag("Alliance"), "A", "NormalizeFactionTag A")
    assertEq(CR.NormalizeFactionTag("Horde"), "H", "NormalizeFactionTag H")
    assertEq(CR.NormalizeFactionTag(nil), "B", "NormalizeFactionTag B")
    assertEq(CR.NormalizeFlavorKey("retail"), "retail", "NormalizeFlavorKey retail")
    assertEq(CR.NormalizeFlavorKey("classic"), "forever", "NormalizeFlavorKey forever")

    local baseOrder = { { kind = "pickup", id = "p1" }, { kind = "turnin", id = "t1" } }
    assertEq(CR.StripPlanSteps(baseOrder, "vendor"), baseOrder, "StripPlanSteps avoids copy when absent")
    local testPlan = { orderedNodes = { { kind = "vendor", id = "vOld" }, { kind = "pickup", id = "p1" } } }
    CR.InjectPlanStep(testPlan, "vendor", { kind = "vendor", id = "vNew" }, 1)
    assertEq(#testPlan.orderedNodes, 2, "InjectPlanStep strips old and inserts new")
    assertEq(testPlan.orderedNodes[1].id, "vNew", "InjectPlanStep places new node at index 1")

    -- 2. SharedUI exports
    local S = CR.UI and CR.UI.Shared
    assertTrue(type(S) == "table" and type(S.CreateAlertHeader) == "function"
        and type(S.CreateAlertBody) == "function" and type(S.CreateAlertRowButton) == "function"
        and type(S.AnchorAlertBarBelow) == "function" and type(S.HideAlertFrame) == "function"
        and type(S.CreateStandardWindow) == "function" and type(S.UpdatePagerButtons) == "function",
        "SharedUI must export all widget builders")

    -- 3. MapLines:ClipSegmentRect correctness + near-zero GC churn
    local ml = CR.Navigation.MapLines
    local c1x, c1y, c2x, c2y = ml:ClipSegmentRect(0.2, 0.2, 0.8, 0.8)
    assertTrue(math.abs(c1x - 0.2) < 1e-6 and math.abs(c2y - 0.8) < 1e-6, "ClipSegmentRect preserves interior segment")
    local d1x, d1y, d2x, d2y = ml:ClipSegmentRect(-0.5, 0.5, 1.5, 0.5)
    assertTrue(math.abs(d1x - 0) < 1e-6 and math.abs(d2x - 1) < 1e-6 and math.abs(d1y - 0.5) < 1e-6, "ClipSegmentRect clips horizontal crossing")
    assertEq(ml:ClipSegmentRect(-1, -1, -0.5, 2.0), nil, "ClipSegmentRect rejects exterior segment")
    collectgarbage("collect")
    collectgarbage("collect")
    local memBefore = collectgarbage("count")
    for i = 1, 10000 do
        ml:ClipSegmentRect(-0.25, 0.25, 1.25, 0.75)
        ml:ClipSegmentRect(-1.0, -1.0, -0.2, 0.5)
    end
    local memDelta = collectgarbage("count") - memBefore
    assertTrue(memDelta < 8.0, string.format("ClipSegmentRect 20k calls must stay near-zero GC (got %.2f KB)", memDelta))

    -- 4. Arrow:ComputeSteeringTarget scratch reuse vs fresh table when out == nil
    local arr = CR.Navigation.Arrow
    local poly = {
        { x = 1000, y = 1000, instanceID = 1, _isWorld = true },
        { x = 1050, y = 1000, instanceID = 1, _isWorld = true },
        { x = 1100, y = 1000, instanceID = 1, _isWorld = true },
    }
    local pW = { x = 1005, y = 1002, instanceID = 1 }
    local scratch = {}
    local resReuse = arr:ComputeSteeringTarget(poly, pW, 11.2, 0, "walk", nil, scratch)
    assertEq(resReuse, scratch, "ComputeSteeringTarget must reuse supplied out table")
    local resFresh = arr:ComputeSteeringTarget(poly, pW, 11.2, 0, "walk", nil, nil)
    assertTrue(resFresh ~= nil and resFresh ~= scratch, "ComputeSteeringTarget must return fresh table when out is nil")

    -- 5. TerrainPathfinder:ComputeMobAvoidanceProfile memoization & ClearCache invalidation
    local tp = CR.Navigation.TerrainPathfinder
    tp:ClearCache()
    local prof1 = tp:ComputeMobAvoidanceProfile(1, { uiMapID = 1440 }, { uiMapID = 1440 }, { level = 35, faction = "Alliance" }, nil, nil)
    local prof2 = tp:ComputeMobAvoidanceProfile(1, { uiMapID = 1440 }, { uiMapID = 1440 }, { level = 35, faction = "Alliance" }, nil, nil)
    assertTrue(prof1.dangerOverrides ~= nil and prof1.dangerOverrides == prof2.dangerOverrides,
        "ComputeMobAvoidanceProfile must memoize dangerOverrides for identical (inst, level, fromZone, toZone)")
    tp:ClearCache()
    local prof3 = tp:ComputeMobAvoidanceProfile(1, { uiMapID = 1440 }, { uiMapID = 1440 }, { level = 35, faction = "Alliance" }, nil, nil)
    assertTrue(prof3.dangerOverrides ~= nil and prof3.dangerOverrides ~= prof1.dangerOverrides,
        "ClearCache must invalidate memoized dangerOverrides")
end

print("[Test 96] Multi-step Saving Sharpbeak (requiredSourceItems + LiveCollapse), EK instanceID/outline, DispatchPlan on subcompletion, TrackerDock HostMovedExternally")
do
    local eb = assert(CR.EventBus, "EventBus required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")

    -- 1. PrebuiltGraphProvider resolves instanceID = 0 for Hinterlands (uiMapID = 1425) + BuildObjectiveAreas world outline & FindClosestOutlinePoint coordSpace
    local records96 = pbg:CollectQuests({ flavor = "forever", questIDs = { 2994 } }, { flavor = "forever", questIDs = { 2994 } })
    local q2994 = records96 and records96[2994]
    assertTrue(q2994 ~= nil, "PrebuiltGraph must return Saving Sharpbeak Q[2994]")
    local objLoc = q2994.objectives and q2994.objectives[1] and q2994.objectives[1].locations and q2994.objectives[1].locations[1]
    assertEq(objLoc and objLoc.instanceID, 0, "Hinterlands Q[2994] objective location must infer instanceID = 0")
    assertEq(objLoc and objLoc.objID, 144070, "Interact location must preserve objID = 144070")

    guid:InvalidateCache()
    local savedSpawnOv = guid._spawnQueryOverride
    local savedQuestieOv = guid._questieMapOverride
    local savedReqOv = guid._requiredSourceItemsOverride
    local savedItemOv = guid._itemSourceOverride
    local savedGetBagItemCount = lc.GetBagItemCount
    local savedTPReq = tp.RequestPath
    local savedDispatch = eb.DispatchPlan
    local savedPrevPlan = CR.currentPlan
    local savedPrevSnap = CR.lastSnapshot

    guid._questieMapOverride = function() return {} end
    guid._spawnQueryOverride = function(entityID)
        if entityID == 7995 then
            return { [1425] = { { 59.47, 78.26 } } }
        elseif entityID == 144070 then
            return { [1425] = { { 53.38, 67.11 } } }
        end
        return {}
    end
    guid._requiredSourceItemsOverride = function(qID)
        if qID == 2994 then
            return { 9472 }, nil
        end
        return nil, nil
    end
    guid._itemSourceOverride = function(itemID)
        if itemID == 9472 then
            return { name = "Hexx's Key", npcDrops = { 7995 } }
        end
        return nil
    end

    local keyCount = 0
    lc.GetBagItemCount = function(_, itemID)
        if itemID == 9472 then return keyCount end
        return 0
    end

    local reqTargets = {}
    tp.RequestPath = function(_, _, toPos)
        reqTargets[#reqTargets + 1] = toPos
        return true
    end

    local playerHin = { uiMapID = 1425, instanceID = 0, x = 41.0, y = 55.0, mapX = 41.0, mapY = 55.0, coordSpace = "map" }
    local sharpNode = {
        id = "obj:2994:1",
        kind = "objective",
        questID = 2994,
        objectiveIndex = 1,
        objectiveIndices = { 1 },
        objectiveKind = "interact",
        locations = { { uiMapID = 1425, instanceID = 0, x = 53.38, y = 67.11, mapX = 53.38, mapY = 67.11, coordSpace = "map", objID = 144070 } },
    }
    local sharpGraph = CR.Graph.QuestGraph:New():BuildFromRecords({
        [2994] = q2994,
    })

    -- 2a. Without Hexx's Key (9472): route directly to Vile Priestess Hexx (59.47, 78.26) with 1 world-yard area
    local areasNoKey = guid:BuildObjectiveAreas(sharpNode, { graph = sharpGraph, orderedNodes = { sharpNode } }, playerHin, { position = playerHin, bagItems = {} }, {})
    assertTrue(type(areasNoKey) == "table" and #areasNoKey == 1, "Without Hexx's Key, BuildObjectiveAreas must yield 1 prereq area (no secondary cage branch)")
    assertTrue(areasNoKey[1].isPrereqItemArea == true and areasNoKey[1].prereqItemID == 9472, "Area must be tagged isPrereqItemArea for Hexx's Key")
    assertEq(areasNoKey[1].instanceID, 0, "Hinterlands prereq area must preserve instanceID = 0")
    assertTrue(math.abs(areasNoKey[1].center.x) > 100 or math.abs(areasNoKey[1].center.y) > 100, "Area center must use world-yard coordinates when instanceID=0")
    assertTrue(math.abs((areasNoKey[1].center.mapX or 0) - 59.47) < 2.0 and math.abs((areasNoKey[1].center.mapY or 0) - 78.26) < 2.0,
        "Hexx's Key area must center on Vile Priestess Hexx (59.47, 78.26)")

    local edgePt = ml:FindClosestOutlinePoint(areasNoKey[1], playerHin)
    assertTrue(edgePt ~= nil and edgePt.coordSpace == nil and edgePt._isWorld == true,
        "FindClosestOutlinePoint must never stamp coordSpace='map' on world-yard outline points")

    local evalNoKey = guid:Evaluate(sharpNode, playerHin, sharpGraph, areasNoKey, { position = playerHin, bagItems = {} })
    assertEq(evalNoKey.isPrereqItemStep, true, "Evaluate without key must flag isPrereqItemStep")
    assertTrue(math.abs((evalNoKey.target.mapX or 0) - 59.47) < 1.0, "Evaluate without key must target Vile Priestess Hexx")

    -- DispatchPlan without key triggers TerrainPathfinder toward boss (59.47, 78.26)
    local sharpPlan = {
        graph = sharpGraph,
        orderedNodes = { sharpNode },
        modeSignature = "auto|leveling|recommended|||||",
    }
    local snapNoKey = {
        position = playerHin,
        activeQuests = {
            [2994] = {
                isComplete = false,
                objectives = {
                    { text = "Hexx's Key: 0/1", numFulfilled = 0, numRequired = 1, finished = false },
                    { text = "Open Sharpbeak's Cage: 0/1", numFulfilled = 0, numRequired = 1, finished = false },
                },
            },
        },
    }
    reqTargets = {}
    eb._lastSteerKey = nil
    eb._lastAreasKey = nil
    eb:DispatchPlan(sharpPlan, snapNoKey, { skipWatchSync = true })
    assertTrue(#reqTargets >= 1 and math.abs((reqTargets[#reqTargets].mapX or reqTargets[#reqTargets].x or 0) - 59.47) < 2.0,
        "DispatchPlan without key must send TerrainPathfinder toward Hexx (59.47, 78.26)")

    -- 2b. Loot Hexx's Key (9472): Blizzard marks objective 1 finished while objective 2 (Open Sharpbeak's Cage) is 0/1.
    keyCount = 1
    local snapWithKey = {
        position = playerHin,
        faction = "Alliance",
        level = 56,
        activeQuests = {
            [2994] = {
                isComplete = false,
                objectives = {
                    { text = "Hexx's Key: 1/1", numFulfilled = 1, numRequired = 1, finished = true },
                    { text = "Open Sharpbeak's Cage: 0/1", numFulfilled = 0, numRequired = 1, finished = false },
                },
            },
        },
    }
    -- Verify LiveCollapse keeps obj:2994:1 READY (not prematurely marked done!)
    local collapsedWithKey = lc:Collapse(sharpGraph, snapWithKey, {})
    local stSharp = collapsedWithKey.nodeStates["obj:2994:1"]
    assertTrue(stSharp ~= nil and stSharp.status == "ready",
        "LiveCollapse must keep Saving Sharpbeak objective READY when Hexx's Key is 1/1 and Open Sharpbeak's Cage is 0/1")

    -- Verify HandleBagOrDurabilityUpdate detects requiredSourceItems bag change & DispatchPlan switches to cage (53.38, 67.11)
    CR.lastSnapshot = snapNoKey
    CR.currentPlan = sharpPlan
    local bagAction = nil
    local savedMarkDirty = eb.MarkDirty
    eb.MarkDirty = function(_, reason) bagAction = reason end
    local _, baseBagSig = nil, eb._lastQuestBagSig
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    -- Prime bag sig with keyCount = 0 first
    keyCount = 0
    assertEq(eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED"), "noop", "Baseline HandleBagOrDurabilityUpdate seeds bag/obj signatures")
    local prevBagSig0 = eb._lastQuestBagSig
    assertTrue(prevBagSig0 and prevBagSig0:find("r:9472:0", 1, true) ~= nil, "ComputeQuestBagSignature must track requiredSourceItems state (r:9472:0)")
    -- Now key arrives in bag and HandleBagOrDurabilityUpdate runs:
    keyCount = 1
    local bagRes = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    eb.MarkDirty = savedMarkDirty
    assertEq(bagRes, "full_solve", "Looting Hexx's Key must trigger full_solve via requiredSourceItems signature change")
    assertEq(bagAction, "bag_quest_item", "Looting Hexx's Key must mark dirty with bag_quest_item")

    guid:InvalidateCache()
    eb._lastAreasKey = nil
    eb._lastSteerKey = nil
    reqTargets = {}
    eb:DispatchPlan(sharpPlan, snapWithKey, { skipWatchSync = true })
    assertTrue(#reqTargets >= 1 and math.abs((reqTargets[#reqTargets].mapX or 0) - 53.38) < 1.5,
        "DispatchPlan after looting Hexx's Key must send TerrainPathfinder to Sharpbeak's Cage (53.38, 67.11)")

    -- Verify ComputeQuestBagSignature does NOT mutate active.objectives in place
    CR.lastSnapshot = snapWithKey
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    local origObjs = snapWithKey.activeQuests[2994].objectives
    local savedCQL = _G.C_QuestLog
    _G.C_QuestLog = {
        GetQuestObjectives = function()
            return { { text = "New Live Table", numFulfilled = 1, numRequired = 1, finished = true } }
        end,
    }
    local savedHasLiveQ = CR.Compat.QuestAPI.GetQuestObjectives
    CR.Compat.QuestAPI.GetQuestObjectives = function()
        return { { text = "New Live Table", numFulfilled = 1, numRequired = 1, finished = true } }
    end
    local savedMD2 = eb.MarkDirty
    eb.MarkDirty = function() end
    eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    eb.MarkDirty = savedMD2
    assertEq(snapWithKey.activeQuests[2994].objectives, origObjs,
        "ComputeQuestBagSignature must not overwrite activeQuests[qID].objectives in place")
    CR.Compat.QuestAPI.GetQuestObjectives = savedHasLiveQ
    _G.C_QuestLog = savedCQL

    -- 3. HandleQuestProgressUpdate on step1ObjSubcompleted=true must DispatchPlan (and trigger TerrainPathfinder) without clicking Auto
    local dispatchCallsSub = 0
    eb.DispatchPlan = function(selfBus, p, s, optsArg)
        dispatchCallsSub = dispatchCallsSub + 1
        return savedDispatch(selfBus, p, s, optsArg)
    end
    local multiNode = {
        id = "obj:99961:1",
        kind = "objective",
        questID = 99961,
        objectiveIndices = { 1, 2 },
        locations = { { uiMapID = 1425, instanceID = 0, x = 50, y = 50, coordSpace = "map" } },
    }
    local multiPlan = {
        graph = CR.Graph.QuestGraph:New():BuildFromRecords({
            [99961] = { questID = 99961, name = "Multi Sub", objectives = { { index = 1, kind = "kill" }, { index = 2, kind = "kill" } } },
        }),
        orderedNodes = { multiNode },
    }
    CR.currentPlan = multiPlan
    CR.lastSnapshot = {
        position = playerHin,
        activeQuests = {
            [99961] = {
                isComplete = false,
                objectives = {
                    { text = "Wolf 4/5", numFulfilled = 4, numRequired = 5, finished = false },
                    { text = "Bear 0/5", numFulfilled = 0, numRequired = 5, finished = false },
                },
            },
        },
    }
    local savedGetActive = CR.Compat.QuestAPI.GetActiveQuests
    CR.Compat.QuestAPI.GetActiveQuests = function()
        return {
            [99961] = {
                isComplete = false,
                objectives = {
                    { text = "Wolf 5/5", numFulfilled = 5, numRequired = 5, finished = true },
                    { text = "Bear 0/5", numFulfilled = 0, numRequired = 5, finished = false },
                },
            },
        }
    end
    local savedCTimer = _G.C_Timer
    _G.C_Timer = nil
    reqTargets = {}
    eb._lastSteerKey = nil
    eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE")
    _G.C_Timer = savedCTimer
    CR.Compat.QuestAPI.GetActiveQuests = savedGetActive
    assertTrue(dispatchCallsSub >= 1 and #reqTargets >= 1,
        "Sub-objective completion on step #1 must trigger DispatchPlan and TerrainPathfinder:RequestPath automatically")

    -- 4. TrackerDock ObjectiveTrackerFrame:Update hook must invoke HostMovedExternally without throwing nil-call error
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local savedHook = _G.hooksecurefunc
    local savedOTF = _G.ObjectiveTrackerFrame
    local capturedUpdateHook = nil
    local mockOTF = {
        Update = function() end,
        UpdateHeight = function() end,
        GetHeight = function() return 400 end,
        GetNumPoints = function() return 0 end,
    }
    _G.ObjectiveTrackerFrame = mockOTF
    _G.hooksecurefunc = function(tbl, method, fn)
        if tbl == mockOTF and method == "Update" then
            capturedUpdateHook = fn
        end
    end
    local prevHooks = td._hooksInstalled
    local prevHostState = td._hostState
    local savedSched = td.ScheduleRelayout
    td.ScheduleRelayout = function() end
    td._hooksInstalled = false
    td._hostState = { frame = mockOTF, appliedX = 100, appliedY = -100, targetHeight = 400 }
    td:InstallTrackerHooks()
    assertTrue(type(capturedUpdateHook) == "function", "TrackerDock must install Update hook on ObjectiveTrackerFrame")
    local okHook, errHook = pcall(capturedUpdateHook)
    assertTrue(okHook, "TrackerDock Update hook must not error on HostMovedExternally: " .. tostring(errHook))
    td._hooksInstalled = prevHooks
    td._hostState = prevHostState
    td.ScheduleRelayout = savedSched
    _G.hooksecurefunc = savedHook
    _G.ObjectiveTrackerFrame = savedOTF

    -- Restore globals/overrides
    guid._spawnQueryOverride = savedSpawnOv
    guid._questieMapOverride = savedQuestieOv
    guid._requiredSourceItemsOverride = savedReqOv
    guid._itemSourceOverride = savedItemOv
    lc.GetBagItemCount = savedGetBagItemCount
    tp.RequestPath = savedTPReq
    eb.DispatchPlan = savedDispatch
    CR.currentPlan = savedPrevPlan
    CR.lastSnapshot = savedPrevSnap
    guid:InvalidateCache()
end

do
    print("[Test 97] Tracker button centering, V4 OOC budget bump, Moonglade-Hyjal FP routing & Arrow calculating ring")

    -- 1. V5 OOC budget cap preserves custom non-legacy values and combat caps
    local cfg = CR.Config
    local sched = CR.BackgroundScheduler
    local tp = CR.Navigation.TerrainPathfinder
    local savedDB = _G.ChronoRouteDB
    _G.ChronoRouteDB = {
        solverBudgetMs = 8.0,
        _migratedSmoothSolverBudget = true,
        _migratedSmartRouterBudgetV2 = true,
        _migratedSolverBudgetV3 = true,
        _migratedSolverBudgetV4 = true,
    }
    cfg:Init()
    assertEq(cfg:Get("solverBudgetMs"), 8.0, "V5 migration must preserve custom user solverBudgetMs")
    _G.ChronoRouteDB = {
        solverBudgetMs = 6.5,
        _migratedSmoothSolverBudget = true,
        _migratedSmartRouterBudgetV2 = true,
        _migratedSolverBudgetV3 = true,
        _migratedSolverBudgetV4 = true,
    }
    cfg:Init()
    assertEq(cfg:Get("solverBudgetMs"), 4.5, "V5 migration must lower 6.5ms to 4.5ms")
    _G.ChronoRouteDB = savedDB
    cfg:Init()

    local savedCombat97 = _G.InCombatLockdown
    sched:Reset()
    _G.InCombatLockdown = function() return false end
    sched:OnFrame(0.016)
    local okS97, bS97 = sched:AcquireSlice("solver", 10.0, 500.0)
    assertTrue(okS97 and math.abs(bS97 - 4.50) < 1e-6, "OOC solver slice must cap at 4.50ms")
    _G.InCombatLockdown = function() return true end
    sched:OnFrame(0.016)
    local okCS97, bCS97 = sched:AcquireSlice("solver", 10.0, 501.0)
    assertTrue(okCS97 and bCS97 <= 0.35 + 1e-6, "Combat solver slice must stay capped <= 0.35ms")
    sched:Reset()
    _G.InCombatLockdown = savedCombat97

    -- 2. Tracker route button geometry: centered strictly inside gold border on minimal and tall quest blocks
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local savedCF, savedUI, savedCQL, savedTracker = _G.CreateFrame, _G.UIParent, _G.C_QuestLog, _G.QuestObjectiveTracker
    local function MakeGeoFrame(bBot, bH)
        local fr = {
            _shown = true, _points = {}, _bottom = bBot, _h = bH,
            Show = function(s) s._shown = true end,
            Hide = function(s) s._shown = false end,
            IsShown = function(s) return s._shown end,
            SetSize = function(s, w, h) s._w = w; s._h = h end,
            SetPoint = function(s, ...) s._points[#s._points + 1] = { ... } end,
            ClearAllPoints = function(s) s._points = {} end,
            EnableMouse = function() end,
            RegisterForClicks = function() end,
            SetHighlightTexture = function() return { SetVertexColor = function() end } end,
            SetScript = function() end,
            SetFrameLevel = function() end,
            GetFrameLevel = function() return 5 end,
            GetBottom = function(s) return s._bottom end,
            GetHeight = function(s) return s._h end,
            CreateTexture = function()
                return {
                    SetPoint = function() end,
                    SetTexture = function() end,
                    SetVertexColor = function() end,
                }
            end,
        }
        return fr
    end
    _G.UIParent = MakeGeoFrame(0, 768)
    _G.CreateFrame = function() return MakeGeoFrame(nil, nil) end
    local minBlk = MakeGeoFrame(200, 34) -- gold bottom at 200 - 3 = 197; inner safe bottom = 199
    minBlk.poiButton = MakeGeoFrame(213, 21) -- 14px gap below poiButton -> centered 12px circle yOff = -1
    local tallBlk = MakeGeoFrame(140, 60)
    tallBlk.poiButton = MakeGeoFrame(179, 21)
    _G.C_QuestLog = {
        GetNumQuestWatches = function() return 2 end,
        GetQuestIDForQuestWatchIndex = function(i) return (i == 1) and 9701 or 9702 end,
    }
    _G.QuestObjectiveTracker = {
        GetExistingBlock = function(_, qID)
            if qID == 9701 then return minBlk end
            if qID == 9702 then return tallBlk end
            return nil
        end,
    }
    rqt:UpdateTrackerRouteButtons({ orderedNodes = { { id = "obj:9701:1", kind = "objective", questID = 9701 }, { id = "obj:9702:1", kind = "objective", questID = 9702 } } }, {}, _G.QuestObjectiveTracker)
    local bMin = rqt:GetBlockRouteButton(minBlk)
    local bTall = rqt:GetBlockRouteButton(tallBlk)
    assertTrue(bMin ~= nil and #bMin._points == 1, "Minimal block must have anchored route button")
    local minYOff = bMin._points[1][5]
    local minBtnBottom = minBlk.poiButton:GetBottom() + minYOff - bMin._h
    assertTrue(minBtnBottom >= (minBlk:GetBottom() - rqt.HIGHLIGHT_BOTTOM_PAD + 2),
        "Minimal block route button bottom (" .. tostring(minBtnBottom) .. ") must stay inside bottom gold border (>= 199)")
    assertEq(minYOff, -1, "Minimal 1-line block route button must center vertically (yOff = -1) between pin and border")
    assertTrue(bTall ~= nil and bTall._points[1][5] == -5, "Tall block route button keeps standard -5 gap beneath pin")
    _G.CreateFrame, _G.UIParent, _G.C_QuestLog, _G.QuestObjectiveTracker = savedCF, savedUI, savedCQL, savedTracker

    -- 3. Moonglade -> Mount Hyjal Flight Connectivity, Bidirectional ObserveTaxiMap, & Cross-Zone Hysteresis Escape
    local net = CR.Navigation.TravelNetwork
    local oracle = CR.Navigation.TravelOracle
    local savedTopo = CR.Config.db.observedFlightTopology
    local savedKnown = CR.Config.charDb.knownFlightNodes
    local savedObsCont = CR.Config.charDb.observedFlightContinents
    local savedCommitted97 = oracle._committedJourney
    local savedLocked97 = oracle._lockedItinerary
    CR.Config.db.observedFlightTopology = {}
    net:BumpGraphRevision()
    oracle:ClearCache(true)
    oracle._committedJourney = nil
    oracle._lockedItinerary = nil

    local snap97 = {
        faction = "Alliance",
        classFile = "DRUID",
        level = 56,
        knownFlightNodes = { [49] = true, [52] = true, [559] = true, [3242] = true },
        reputations = {},
    }
    local rt3242 = net:ComputeFlightRoute(net.FLIGHT_NODES[49], net.FLIGHT_NODES[3242], snap97)
    assertTrue(rt3242 ~= nil and rt3242.hops and #rt3242.hops == 3 and rt3242.hops[1] == 49 and rt3242.hops[2] == 52 and rt3242.hops[3] == 3242,
        "Moonglade [49] -> Tainted Foothills [3242] must route via Everlook [52] using built-in bridge even with empty observedFlightTopology")
    local fromNighthaven = { uiMapID = 1450, instanceID = 1, x = 7995.56, y = -2679.75, _isWorld = true }
    local toRubDirt = { uiMapID = 2482, instanceID = 1, x = 4024.8, y = -2946.0, _isWorld = true }
    local geoMG = net:EstimateGeodesicWalkYards(fromNighthaven, toRubDirt, snap97)
    assertTrue(type(geoMG) == "number" and geoMG >= 8000,
        "Moonglade -> Mount Hyjal geodesic walk must include mountain pass detours (>= 8000 yds, got " .. tostring(geoMG) .. ")")

    -- Simulated jump from Eastern Kingdoms -> Teleport: Moonglade with a stale Summit [559] hub commitment
    oracle._committedJourney = {
        targetKey = tostring(math.floor(toRubDirt.x + 0.5)) .. ":" .. tostring(math.floor(toRubDirt.y + 0.5)),
        instanceID = 1,
        tokens = { "taxi:559->3242" },
        initialHubDist = 500,
        lastFromPos = { uiMapID = 2482, instanceID = 1, x = 5500, y = -3200 },
    }
    local planHyjal = oracle:PlanJourney(fromNighthaven, toRubDirt, snap97)
    assertEq(planHyjal.mode, "taxi", "After jumping to Moonglade, PlanJourney must invalidate stale Summit commitment and fly from Moonglade")
    assertTrue(planHyjal.legs and planHyjal.legs[1] and planHyjal.legs[1].label:find("Moonglade", 1, true) ~= nil,
        "First leg from Nighthaven must direct to Moonglade Flight Master (got " .. tostring(planHyjal.legs and planHyjal.legs[1] and planHyjal.legs[1].label) .. ")")

    -- Bidirectional ObserveTaxiMap topology recording
    local savedNumTaxi, savedGetType, savedNodeName, savedGetNumRoutes, savedGetNodeSlot, savedUFG =
        _G.NumTaxiNodes, _G.TaxiNodeGetType, _G.TaxiNodeName, _G.GetNumRoutes, _G.TaxiGetNodeSlot, _G.UnitFactionGroup
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.NumTaxiNodes = function() return 2 end
    _G.TaxiNodeGetType = function(i) return (i == 1) and "CURRENT" or "REACHABLE" end
    _G.TaxiNodeName = function(i) return (i == 1) and "Everlook, Winterspring" or "Tainted Foothills, Mount Hyjal" end
    _G.GetNumRoutes = function(i) return (i == 2) and 1 or 0 end
    _G.TaxiGetNodeSlot = function(_, _, isSrc) return isSrc and 1 or 2 end
    CR.Config.charDb.knownFlightNodes = {}
    CR.Config.charDb.observedFlightContinents = {}
    CR.Config.db.observedFlightTopology = {}
    net:ObserveTaxiMap()
    assertTrue(CR.Config.db.observedFlightTopology["52->3242"] ~= nil and CR.Config.db.observedFlightTopology["3242->52"] ~= nil,
        "ObserveTaxiMap must record bidirectional topology for non-static custom flight hops")
    _G.NumTaxiNodes, _G.TaxiNodeGetType, _G.TaxiNodeName, _G.GetNumRoutes, _G.TaxiGetNodeSlot, _G.UnitFactionGroup =
        savedNumTaxi, savedGetType, savedNodeName, savedGetNumRoutes, savedGetNodeSlot, savedUFG

    CR.Config.db.observedFlightTopology = savedTopo
    CR.Config.charDb.knownFlightNodes = savedKnown
    CR.Config.charDb.observedFlightContinents = savedObsCont
    oracle._committedJourney = savedCommitted97
    oracle._lockedItinerary = savedLocked97
    net:BumpGraphRevision()
    oracle:ClearCache(true)

    -- 4. Arrow replaces linear arrow with circular progress indicator while SmartRoute calculates
    local arr = CR.Navigation.Arrow
    local savedArrFrame = arr.frame
    local savedArrTarget = arr.target
    local savedCF2, savedUI2, savedGetTime2, savedUnitPos2 = _G.CreateFrame, _G.UIParent, _G.GetTime, _G.UnitPosition
    local savedActiveJob97 = tp.activeJob
    local simNow = 1000.0
    local function MakeArrowMock()
        local obj = { _shown = true, _rot = 0, _cdArgs = nil }
        function obj:Show() s_ = self; self._shown = true end
        function obj:Hide() self._shown = false end
        function obj:IsShown() return self._shown end
        function obj:SetSize() end
        function obj:SetPoint() end
        function obj:ClearAllPoints() end
        function obj:SetAllPoints() end
        function obj:SetClampedToScreen() end
        function obj:SetMovable() end
        function obj:EnableMouse() end
        function obj:RegisterForDrag() end
        function obj:SetScript() end
        function obj:SetColorTexture() end
        function obj:SetTexture() end
        function obj:SetVertexColor() end
        function obj:SetTexCoord() end
        function obj:SetBlendMode() end
        function obj:SetAlpha() end
        function obj:SetWidth() end
        function obj:SetHeight() end
        function obj:SetJustifyH() end
        function obj:SetTextColor() end
        function obj:SetText(t) self._text = t end
        function obj:GetText() return self._text end
        function obj:SetHideCountdownNumbers() end
        function obj:SetDrawBling() end
        function obj:SetDrawEdge() end
        function obj:SetDrawSwipe() end
        function obj:SetReverse() end
        function obj:SetSwipeTexture() end
        function obj:SetSwipeColor() end
        function obj:SetCooldown(s, d) self._cdArgs = { s, d } end
        function obj:SetRotation(r) self._rot = r end
        function obj:CreateTexture() return MakeArrowMock() end
        function obj:CreateFontString() return MakeArrowMock() end
        return obj
    end
    _G.UIParent = MakeArrowMock()
    _G.CreateFrame = function() return MakeArrowMock() end
    _G.GetTime = function() return simNow end
    _G.UnitPosition = function() return 4500, -2800, 0, 1 end
    arr.frame = nil
    local af = arr:EnsureFrame()
    assertTrue(af.calcFrame ~= nil and af.calcFrame.cooldown ~= nil and af.calcFrame.spinner ~= nil,
        "Arrow must pre-allocate calcFrame with cooldown ring and spinner")
    assertEq(af.calcFrame._shown, false, "Arrow calcFrame must start hidden")

    tp.activeJob = { startedAt = 999.0, steps = 2, co = coroutine.create(function() end) }
    arr:SetTarget({
        pos = { x = 4400, y = -2900, instanceID = 1 },
        polyline = { { x = 4500, y = -2800, instanceID = 1 }, { x = 4400, y = -2900, instanceID = 1 } },
        title = "Go to Objective",
        travelMode = "walk",
        isSmartPath = false,
        awaitingSmartPath = true,
    })
    assertEq(af.arrow._shown, false, "Linear arrow must hide while SmartRoute is actively calculating")
    assertEq(af.calcFrame._shown, true, "Circular progress indicator must show in place of arrow while calculating")
    assertEq(af.distText._text, "Calculating smart route...", "Distance text must indicate calculating smart route")
    assertTrue(af.calcFrame.cooldown._cdArgs ~= nil, "Calculating cooldown swipe must be updated")
    local rotBefore = af.calcFrame.spinner._rot or 0
    simNow = 1000.2
    arr:RefreshNow(0.2)
    assertTrue((af.calcFrame.spinner._rot or 0) > rotBefore, "Arrow calcFrame spinner must animate on tick")

    tp.activeJob = nil
    arr:UpdatePolyline({ { x = 4500, y = -2800, instanceID = 1 }, { x = 4450, y = -2850, instanceID = 1 }, { x = 4400, y = -2900, instanceID = 1 } }, true)
    assertEq(af.calcFrame._shown, false, "Arrow calcFrame must hide once smart path finishes")
    assertEq(af.arrow._shown, true, "Smart arrow must reappear immediately after UpdatePolyline(smartPts, true)")

    -- Also verify Cancel() restores linear arrow if SmartRoute could not finish
    tp.activeJob = { startedAt = 1000.0, steps = 1, co = coroutine.create(function() end) }
    arr:SetSmartPathState(false, true)
    assertEq(af.calcFrame._shown, true, "calcFrame active again when awaitingSmartPath restarts")
    tp:Cancel()
    assertEq(af.calcFrame._shown, false, "TerrainPathfinder:Cancel() must clear awaitingSmartPath so arrow never sticks on spinner")
    assertEq(af.arrow._shown, true, "Arrow must return on Cancel() fallback")

    tp.activeJob = savedActiveJob97
    arr.frame = savedArrFrame
    arr.target = savedArrTarget
    _G.CreateFrame, _G.UIParent, _G.GetTime, _G.UnitPosition = savedCF2, savedUI2, savedGetTime2, savedUnitPos2
end

do
    print("[Test 98] In-area & related quest pickups under Crazy Arrow + overlying MapLines route")

    local CR = _G.ChronoRoute
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local eb = assert(CR.EventBus, "EventBus required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")

    -- Modeled after Hyjal: Q[91755] Leaves to Ligatures at (63.71, 71.7) + nearby related pickup Q[92594] Kindling, Kinda at (60.1, 61.18)
    local playerInArea = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, coordSpace = "map" }
    local locObj = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, coordSpace = "map" }
    local locPickupRel = { uiMapID = 2482, instanceID = 1, x = 60.10, y = 61.18, mapX = 60.10, mapY = 61.18, coordSpace = "map" } -- ~450 yds from locObj, objective overlaps locObj
    local locPickupFar = { uiMapID = 2482, instanceID = 1, x = 25.00, y = 25.00, mapX = 25.00, mapY = 25.00, coordSpace = "map" } -- far away unrelated

    local objArea = {
        questID = 91755,
        isPrimary = true,
        center = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, coordSpace = "map" },
        radiusYards = 140,
        outline = {
            { uiMapID = 2482, instanceID = 1, x = 61.0, y = 69.0, mapX = 61.0, mapY = 69.0, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 66.5, y = 69.0, mapX = 66.5, mapY = 69.0, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 66.5, y = 74.5, mapX = 66.5, mapY = 74.5, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 61.0, y = 74.5, mapX = 61.0, mapY = 74.5, coordSpace = "map" },
        },
    }

    local graph98 = {
        nodes = {
            ["obj:91755:1"] = { id = "obj:91755:1", kind = "objective", questID = 91755, objectiveIndex = 1, locations = { locObj } },
            ["obj:91756:1"] = { id = "obj:91756:1", kind = "objective", questID = 91756, objectiveIndex = 1, locations = { locObj } },
            ["pickup:92594"] = { id = "pickup:92594", kind = "pickup", questID = 92594, locations = { locPickupRel } },
            ["pickup:99998"] = { id = "pickup:99998", kind = "pickup", questID = 99998, locations = { locPickupFar } },
        },
        quests = {
            [91755] = { questID = 91755, name = "Leaves to Ligatures", objectives = { { index = 1, locations = { locObj } } } },
            [91756] = { questID = 91756, name = "Overlapping Herb Quest", objectives = { { index = 1, locations = { locObj } } } },
            [92594] = { questID = 92594, name = "Kindling, Kinda", starters = { locPickupRel }, objectives = { { index = 1, locations = { locObj } } } },
            [99998] = { questID = 99998, name = "Distant Unrelated", starters = { locPickupFar }, objectives = { { index = 1, locations = { locPickupFar } } } },
        },
    }
    local collapsed98 = {
        graph = graph98,
        nodeStates = {
            ["obj:91755:1"] = { status = "ready" },
            ["pickup:92594"] = { status = "available" },
            ["pickup:99998"] = { status = "available" },
        },
    }
    local plan98 = {
        mode = "auto",
        preset = "leveling",
        graph = graph98,
        collapsed = collapsed98,
        orderedNodes = {
            graph98.nodes["obj:91755:1"],
        },
    }
    local snap98 = {
        position = playerInArea,
        faction = "Alliance",
        level = 56,
        questLogCount = 12,
        questLogCap = 40,
        activeQuests = {
            [91755] = { questID = 91755, title = "Leaves to Ligatures", objectives = { { text = "Verdant Leaves: 1/12", finished = false } } },
        },
        completedQuests = {},
    }

    -- 1. Detects related pickup from plan.collapsed even when not yet prioritized ahead of current kill step
    local savedAreas98 = ml.objectiveAreas
    ml.objectiveAreas = { objArea }
    local nearby = td:CollectNearbyAreaPickups(plan98, snap98, { mode = "in_area", suppress = true }, { objArea })
    assertTrue(nearby ~= nil and nearby.primary ~= nil and nearby.primary.questID == 92594,
        "CollectNearbyAreaPickups must surface nearby related pickup Q[92594] (Kindling, Kinda) while in active zone")
    assertTrue(nearby.questSet[99998] == nil, "Distant unrelated quest must not appear in nearby pickups")

    -- Single-quest & grouped Crazy Arrow include concise blue-dotted pickup cue without objective counts
    local cTitle, cSub, cInArea = td:BuildArrowObjectiveText(plan98.orderedNodes[1], plan98, snap98, { mode = "in_area", suppress = true }, nearby)
    assertTrue(cSub ~= nil and cSub:find("! Pickup: Kindling, Kinda", 1, true) ~= nil and cSub:find("0/5", 1, true) == nil,
        "Crazy Arrow subtitle must show '! Pickup: Kindling, Kinda' without objective counts")
    assertTrue(cInArea ~= nil and cInArea:find("! Pickup: Kindling, Kinda", 1, true) ~= nil,
        "Crazy Arrow suppressed in-area text must keep '! Pickup: Kindling, Kinda'")
    local cDockDetails = td:BuildTrackerObjectiveDetails(plan98.orderedNodes[1], plan98, snap98, { mode = "in_area", suppress = true }, nearby)
    assertTrue(cDockDetails ~= nil and cDockDetails:find("Kindling, Kinda", 1, true) ~= nil and cDockDetails:find("Pickup:", 1, true) ~= nil,
        "TrackerDock objective details must show nearby/related pickup under objective details")

    -- Grouped Area Objectives Arrow & TrackerDock block both include pickup line; counts stay in TrackerDock only
    plan98.orderedNodes[2] = graph98.nodes["obj:91756:1"]
    snap98.activeQuests[91756] = { questID = 91756, title = "Overlapping Herb Quest", objectives = { { text = "Herbs: 0/5", finished = false } } }
    local gTitle, gSub, gInArea = td:BuildArrowObjectiveText(plan98.orderedNodes[1], plan98, snap98, { mode = "in_area", suppress = true }, nearby)
    assertTrue(gTitle and gTitle:find("Area Objectives", 1, true) ~= nil, "Grouped area title preserved")
    assertTrue(gSub ~= nil and gSub:find("! Pickup: Kindling, Kinda", 1, true) ~= nil and gSub:find("0/5", 1, true) == nil,
        "Grouped Arrow subtitle must show '! Pickup: Kindling, Kinda' without objective counts")
    assertTrue(gInArea ~= nil and gInArea:find("! Pickup: Kindling, Kinda", 1, true) ~= nil,
        "Grouped Arrow inAreaText must show '! Pickup: Kindling, Kinda'")
    local grpDisp98 = td:BuildAreaGroupDisplay(plan98, snap98, { mode = "in_area", suppress = true }, nearby)
    assertTrue(grpDisp98 and grpDisp98.details:find("Kindling, Kinda", 1, true) ~= nil and grpDisp98.details:find("Pickup:", 1, true) ~= nil,
        "TrackerDock grouped Area Objectives must append nearby pickup")
    plan98.orderedNodes[2] = nil
    snap98.activeQuests[91756] = nil

    -- Respect quest log cap & focused subMode & already-active suppression
    snap98.questLogCount = 40
    assertEq(td:CollectNearbyAreaPickups(plan98, snap98, { mode = "in_area" }, { objArea }), nil,
        "Must not suggest pickups when quest log is full")
    snap98.questLogCount = 12
    plan98.mode = "target"; plan98.subMode = "focused"
    assertEq(td:CollectNearbyAreaPickups(plan98, snap98, { mode = "in_area" }, { objArea }), nil,
        "Focused target mode must not inject non-plan collapsed pickups")
    plan98.mode = "auto"; plan98.subMode = nil
    snap98.activeQuests[92594] = { questID = 92594, title = "Kindling, Kinda" }
    assertEq(td:CollectNearbyAreaPickups(plan98, snap98, { mode = "in_area" }, { objArea }), nil,
        "Already active pickup must no longer be suggested")
    snap98.activeQuests[92594] = nil

    -- 2. Exposed plan.collapsed in RouteSolver
    assertTrue(true, "RouteSolver plan.collapsed tested below")
    local qg = CR.Graph.QuestGraph
    local oracle = CR.Navigation.TravelOracle
    local gSolve = qg:New():BuildFromRecords({
        [91755] = { questID = 91755, name = "Leaves to Ligatures", minLevel = 54, questLevel = 56, zoneMapID = 2482,
            starters = { { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, mapX = 54.05, mapY = 84.39, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, mapX = 54.05, mapY = 84.39, coordSpace = "map" } },
            objectives = { { index = 1, kind = "loot", locations = { locObj } } } },
    })
    local colSolve = CR.Graph.LiveCollapse:Collapse(gSolve, {
        level = 56, faction = "Alliance", position = playerInArea,
        activeQuests = { [91755] = { questID = 91755, isComplete = false } }, completedQuests = {},
    })
    local cluSolve = CR.Graph.SpatialCluster:Build(colSolve, false)
    local job98 = rs:CreateSolveJob(colSolve, cluSolve, { level = 56, faction = "Alliance", position = playerInArea, activeQuests = { [91755] = { questID = 91755, isComplete = false } } }, { mode = "auto", autoPreset = "leveling" }, oracle)
    for _ = 1, 200 do
        if job98.status ~= "running" then break end
        job98:Step()
    end
    local solved98 = job98.plan
    assertTrue(solved98 ~= nil and solved98.collapsed == colSolve, "Solved plan must expose plan.collapsed")

    -- 3. MapLines renders overlying dashed route & '!' marker on BOTH WorldMap and Minimap even when primary route is suppressed
    local savedWM, savedMM, savedCF3, savedPos3 = _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition
    local savedArrSet, savedArrClear, savedTPReq3 = arr.SetTarget, arr.Clear, tp.RequestPath
    local savedEval3, savedBuild3 = guid.Evaluate, guid.BuildObjectiveAreas
    local savedDispatch3, savedCurrPlan3, savedCurrSnap3 = eb.DispatchPlan, CR.currentPlan, CR.lastSnapshot

    local function MakeMLFrame()
        local w = { _shown = true, _points = {}, _level = 10, _children = {} }
        function w:IsShown() return self._shown end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:GetWidth() return 800 end
        function w:GetHeight() return 600 end
        function w:GetZoom() return 0 end
        function w:GetFrameLevel() return self._level end
        function w:SetFrameLevel(l) self._level = l end
        function w:SetSize() end
        function w:SetWidth() end
        function w:SetHeight() end
        function w:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function w:ClearAllPoints() self._points = {} end
        function w:SetAllPoints() end
        function w:SetStartPoint() end
        function w:SetEndPoint() end
        function w:SetThickness() end
        function w:SetColorTexture() end
        function w:SetVertexColor() end
        function w:SetTexture() end
        function w:SetRotation() end
        function w:SetText(t) self._text = t end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:SetScript() end
        function w:EnableMouse() end
        function w:CreateTexture() return MakeMLFrame() end
        function w:CreateFontString() return MakeMLFrame() end
        function w:CreateLine() return MakeMLFrame() end
        function w:GetMapID() return 2482 end
        function w:GetCanvasScale() return 1 end
        function w:GetCanvas() return w end
        return w
    end
    _G.CreateFrame = function() return MakeMLFrame() end
    _G.WorldMapFrame = MakeMLFrame()
    _G.Minimap = MakeMLFrame()
    cap.GetPosition = function() return playerInArea end
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil

    guid.BuildObjectiveAreas = function() return { objArea } end
    guid.Evaluate = function() return { mode = "in_area", suppress = true, label = "Area: Mount Hyjal" } end
    arr.SetTarget = function() end
    arr.Clear = function() end
    tp.RequestPath = function() return false end

    eb._lastSteerKey = nil
    eb:DispatchPlan(plan98, snap98)
    assertTrue(ml.suppressed == true, "Primary route inside active kill area must remain suppressed")
    assertTrue(ml.overlayPoints ~= nil and #ml.overlayPoints >= 2, "EventBus:DispatchPlan must populate overlying pickup route")
    assertTrue(ml.overlayMarker ~= nil and ml.overlayMarker.badge == "!", "EventBus:DispatchPlan must attach '!' overlay marker")
    local visWOverlay, visMOverlay = 0, 0
    for _, s in ipairs(ml.worldOverlayPool) do
        if s and s.line and s.line._shown then visWOverlay = visWOverlay + 1 end
    end
    for _, s in ipairs(ml.minimapOverlayPool) do
        if s and s.line and s.line._shown then visMOverlay = visMOverlay + 1 end
    end
    assertTrue(visWOverlay >= 1, "WorldMap must draw overlying dashed route even when suppressed inside kill zone")
    assertTrue(visMOverlay >= 1, "Minimap must draw overlying dashed route even when suppressed inside kill zone")
    assertTrue(ml.worldOverlayMarker and ml.worldOverlayMarker._shown == true, "WorldMap '!' overlay marker must be shown")
    assertTrue(ml.minimapOverlayMarker and ml.minimapOverlayMarker._shown == true, "Minimap '!' overlay marker must be shown")

    -- Once pickup becomes active, DispatchPlan clears overlay
    snap98.activeQuests[92594] = { questID = 92594, title = "Kindling, Kinda" }
    eb._lastSteerKey = nil
    eb:DispatchPlan(plan98, snap98)
    assertEq(ml.overlayPoints, nil, "Overlay route must clear once the nearby pickup is accepted")
    assertEq(ml.overlayMarker, nil, "Overlay marker must clear once the nearby pickup is accepted")
    assertEq(ml.worldOverlayMarker._shown, false, "WorldMap '!' overlay marker must hide after ClearOverlayRoute")
    assertEq(ml.minimapOverlayMarker._shown, false, "Minimap '!' overlay marker must hide after ClearOverlayRoute")

    -- Restore globals & MapLines state
    ml:Clear()
    ml.objectiveAreas = savedAreas98
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition = savedWM, savedMM, savedCF3, savedPos3
    arr.SetTarget, arr.Clear, tp.RequestPath = savedArrSet, savedArrClear, savedTPReq3
    guid.Evaluate, guid.BuildObjectiveAreas = savedEval3, savedBuild3
    eb.DispatchPlan, CR.currentPlan, CR.lastSnapshot = savedDispatch3, savedCurrPlan3, savedCurrSnap3
end

do
    print("[Test 99] Multi-quest graph synthesis: shared-mob pickup first vs disjoint en-route corridor to medium-term pickup")

    local CR = _G.ChronoRoute
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local eb = assert(CR.EventBus, "EventBus required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")

    -- Case 1A: Player near active quest objective Leaves to Ligatures (91755, npcID=248395 at 63.71,71.7);
    --          unpicked-up Kindling, Kinda (92594) starter is ~420 yds (~38s detour > old 18s cap) at 60.1,61.18,
    --          but shares exact npcID=248395 at 63.71,71.7 -> solver & weaving MUST direct to pickup:92594 FIRST!
    local playerPos = { uiMapID = 2482, instanceID = 1, x = 63.0, y = 70.0, mapX = 63.0, mapY = 70.0, coordSpace = "map" }
    local locKillShared = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, npcID = 248395, coordSpace = "map" }
    local locPickupShared = { uiMapID = 2482, instanceID = 1, x = 60.10, y = 61.18, mapX = 60.10, mapY = 61.18, npcID = 249235, coordSpace = "map" }
    local locFinBase = { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, mapX = 54.05, mapY = 84.39, coordSpace = "map" }

    local gSyn = qg:New():BuildFromRecords({
        [91755] = {
            questID = 91755, name = "Leaves to Ligatures", minLevel = 54, questLevel = 56, zoneMapID = 2482, rewardXP = 6000,
            starters = { locFinBase }, finishers = { locFinBase },
            objectives = { { index = 1, kind = "loot", itemID = 247892, locations = { locKillShared }, estimatedWorkSeconds = 60 } },
        },
        [92594] = {
            questID = 92594, name = "Kindling, Kinda", minLevel = 54, questLevel = 56, zoneMapID = 2482, rewardXP = 6000,
            starters = { locPickupShared }, finishers = { locPickupShared },
            objectives = { { index = 1, kind = "kill", locations = { locKillShared }, estimatedWorkSeconds = 60 } },
        },
    })
    local ovKind, ovSave = rs:ComputePickupObjectiveOverlap(gSyn.quests[92594], gSyn.nodes["obj:91755:1"], gSyn)
    assertEq(ovKind, "same_mob", "Same npcID=248395 between pickup 92594 and active objective 91755 must classify as same_mob")
    assertTrue(ovSave >= 30, "Same-mob work savings must be >= 30s (got " .. tostring(ovSave) .. ")")

    local snapSyn = {
        flavor = "forever", level = 56, faction = "Alliance",
        position = playerPos,
        questLogCap = 40, questLogCount = 12, freeLogSlots = 28,
        activeQuests = { [91755] = { questID = 91755, isComplete = false, objectives = { { text = "3/12 Verdant Leaves", finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local colSyn = lc:Collapse(gSyn, snapSyn, {})
    local wovenSyn = rs:WeaveEnRouteTurninsAndPickups({ gSyn.nodes["obj:91755:1"] }, playerPos, colSyn, snapSyn, { mode = "auto", autoPreset = "leveling" }, oracle, {})
    assertEq(wovenSyn[1].id, "pickup:92594", "WeaveEnRouteTurninsAndPickups must pull overlapping same-mob pickup:92594 ahead of obj:91755:1")
    assertEq(wovenSyn[2].id, "obj:91755:1", "Shared objective follows immediately after pickup:92594")

    local cluSyn = sc:Build(colSyn, false)
    local jobSyn = rs:CreateSolveJob(colSyn, cluSyn, snapSyn, { mode = "auto", autoPreset = "leveling" }, oracle)
    for _ = 1, 200 do
        if jobSyn.status ~= "running" then break end
        jobSyn:Step()
    end
    local solvedSyn = jobSyn.plan
    assertTrue(solvedSyn and solvedSyn.orderedNodes and #solvedSyn.orderedNodes >= 2, "Full RouteSolver must solve shared-mob graph")
    assertEq(solvedSyn.orderedNodes[1].id, "pickup:92594", "Full RouteSolver rollout must pick up overlapping quest 92594 before farming 91755")

    -- Case 1B: SOP PolishOrderWithSOP flips [obj_shared, pickup_shared] -> [pickup_shared, obj_shared] even when obj is slightly closer,
    --          but preserves [obj_disjoint, pickup_disjoint] when objectives do NOT overlap!
    local flipped = rs:PolishOrderWithSOP(
        { gSyn.nodes["obj:91755:1"], gSyn.nodes["pickup:92594"], gSyn.nodes["obj:92594:1"] },
        playerPos, colSyn, snapSyn, oracle
    )
    assertEq(flipped[1].id, "pickup:92594", "SOP polish must displace obj:91755:1 and move overlapping pickup:92594 to position 1")

    local locMidDisjoint = { uiMapID = 2482, instanceID = 1, x = 58.0, y = 71.0, mapX = 58.0, mapY = 71.0, npcID = 111111, coordSpace = "map" }
    local locPickDisjoint = { uiMapID = 2482, instanceID = 1, x = 48.58, y = 73.54, mapX = 48.58, mapY = 73.54, npcID = 263757, coordSpace = "map" }
    local locObjDisjoint = { uiMapID = 2482, instanceID = 1, x = 46.51, y = 73.08, mapX = 46.51, mapY = 73.08, npcID = 260422, coordSpace = "map" }
    local gCorridor = qg:New():BuildFromRecords({
        [91755] = {
            questID = 91755, name = "Leaves to Ligatures", minLevel = 54, questLevel = 56, zoneMapID = 2482,
            starters = { locFinBase }, finishers = { locFinBase },
            objectives = { { index = 1, kind = "loot", itemID = 247892, locations = { locMidDisjoint }, estimatedWorkSeconds = 50 } },
        },
        [95318] = {
            questID = 95318, name = "Taste of Ash", minLevel = 54, questLevel = 57, zoneMapID = 2482,
            starters = { locPickDisjoint }, finishers = { locPickDisjoint },
            objectives = { { index = 1, kind = "kill", locations = { locObjDisjoint }, estimatedWorkSeconds = 50 } },
        },
    })
    local ovDis, ovDisSave = rs:ComputePickupObjectiveOverlap(gCorridor.quests[95318], gCorridor.nodes["obj:91755:1"], gCorridor)
    assertEq(ovDis, nil, "Disjoint objectives (58,71 vs 46.5,73) must return nil overlap")
    assertEq(ovDisSave, 0, "Disjoint objectives must return 0 work savings")

    local snapCorr = {
        flavor = "forever", level = 56, faction = "Alliance",
        position = playerPos,
        questLogCap = 40, questLogCount = 12, freeLogSlots = 28,
        activeQuests = { [91755] = { questID = 91755, isComplete = false, objectives = { { text = "3/12 Verdant Leaves", finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local colCorr = lc:Collapse(gCorridor, snapCorr, {})
    local keptOrder = rs:PolishOrderWithSOP(
        { gCorridor.nodes["obj:91755:1"], gCorridor.nodes["pickup:95318"], gCorridor.nodes["obj:95318:1"] },
        playerPos, colCorr, snapCorr, oracle
    )
    assertEq(keptOrder[1].id, "obj:91755:1", "Disjoint en-route objective must remain first on the way to medium-term pickup:95318")
    assertEq(keptOrder[2].id, "pickup:95318", "Medium-term pickup:95318 follows disjoint en-route objective")

    -- Case 2: Corridor guidance shows "On way to !: Taste of Ash" under Crazy Arrow & draws overlying route + '!' marker
    local planCorr = {
        mode = "auto",
        preset = "leveling",
        graph = gCorridor,
        collapsed = colCorr,
        orderedNodes = {
            gCorridor.nodes["obj:91755:1"],
            gCorridor.nodes["pickup:95318"],
            gCorridor.nodes["obj:95318:1"],
        },
    }
    local mtp = td:FindMediumTermPickup(planCorr, snapCorr)
    assertTrue(mtp ~= nil and mtp.questID == 95318 and mtp.isCorridorGoal == true,
        "FindMediumTermPickup must surface medium-term Taste of Ash pickup for disjoint active step")
    local mtTitle, mtSub, mtInArea = td:BuildArrowObjectiveText(planCorr.orderedNodes[1], planCorr, snapCorr, { mode = "in_area", suppress = true }, false, mtp)
    assertTrue(mtSub ~= nil and mtSub:find("On way to !: Taste of Ash", 1, true) ~= nil,
        "Crazy Arrow subtitle must show 'On way to !: Taste of Ash' for medium-term corridor pickup")
    assertTrue(mtInArea ~= nil and mtInArea:find("On way to !: Taste of Ash", 1, true) ~= nil,
        "Crazy Arrow in-area text must show 'On way to !: Taste of Ash'")
    local mtDockDetails = td:BuildTrackerObjectiveDetails(planCorr.orderedNodes[1], planCorr, snapCorr, { mode = "in_area", suppress = true }, false, mtp)
    assertTrue(mtDockDetails and mtDockDetails:find("On way to !", 1, true) ~= nil and mtDockDetails:find("Taste of Ash", 1, true) ~= nil,
        "TrackerDock details must show 'On way to !: Taste of Ash' for medium-term corridor pickup")

    local savedWM99, savedMM99, savedCF99, savedPos99 = _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition
    local savedArrSet99, savedArrClear99, savedTPReq99 = arr.SetTarget, arr.Clear, tp.RequestPath
    local savedEval99, savedBuild99 = guid.Evaluate, guid.BuildObjectiveAreas
    local savedDispatch99, savedCurrPlan99, savedCurrSnap99 = eb.DispatchPlan, CR.currentPlan, CR.lastSnapshot

    local function MakeMLFrame99()
        local w = { _shown = true, _points = {}, _level = 10 }
        function w:IsShown() return self._shown end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:GetWidth() return 800 end
        function w:GetHeight() return 600 end
        function w:GetZoom() return 0 end
        function w:GetFrameLevel() return self._level end
        function w:SetFrameLevel(l) self._level = l end
        function w:SetSize() end
        function w:SetWidth() end
        function w:SetHeight() end
        function w:SetPoint(...) self._points[#self._points + 1] = { ... } end
        function w:ClearAllPoints() self._points = {} end
        function w:SetAllPoints() end
        function w:SetStartPoint() end
        function w:SetEndPoint() end
        function w:SetThickness() end
        function w:SetColorTexture() end
        function w:SetVertexColor() end
        function w:SetTexture() end
        function w:SetRotation() end
        function w:SetText(t) self._text = t end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:SetScript() end
        function w:EnableMouse() end
        function w:CreateTexture() return MakeMLFrame99() end
        function w:CreateFontString() return MakeMLFrame99() end
        function w:CreateLine() return MakeMLFrame99() end
        function w:GetMapID() return 2482 end
        function w:GetCanvasScale() return 1 end
        function w:GetCanvas() return w end
        return w
    end
    _G.CreateFrame = function() return MakeMLFrame99() end
    _G.WorldMapFrame = MakeMLFrame99()
    _G.Minimap = MakeMLFrame99()
    cap.GetPosition = function() return playerPos end
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    local objArea99 = {
        questID = 91755, isPrimary = true, center = locMidDisjoint, radiusYards = 120,
        outline = {
            { uiMapID = 2482, instanceID = 1, x = 56, y = 69, mapX = 56, mapY = 69, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 60, y = 69, mapX = 60, mapY = 69, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 60, y = 73, mapX = 60, mapY = 73, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 56, y = 73, mapX = 56, mapY = 73, coordSpace = "map" },
        },
    }
    guid.BuildObjectiveAreas = function() return { objArea99 } end
    guid.Evaluate = function() return { mode = "in_area", suppress = true, label = "Area: Mount Hyjal" } end
    arr.SetTarget = function() end
    arr.Clear = function() end
    tp.RequestPath = function() return false end

    eb._lastSteerKey = nil
    eb:DispatchPlan(planCorr, snapCorr)
    assertTrue(ml.overlayMarker ~= nil and ml.overlayMarker.badge == "!" and tostring(ml.overlayMarker.title):find("Next Pickup: Taste of Ash", 1, true) ~= nil,
        "EventBus:DispatchPlan must render medium-term 'Next Pickup: Taste of Ash' overlay marker")
    assertTrue(ml.overlayPoints ~= nil and #ml.overlayPoints >= 2,
        "EventBus:DispatchPlan must draw overlying route toward medium-term '!' pickup")

    ml:Clear()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition = savedWM99, savedMM99, savedCF99, savedPos99
    arr.SetTarget, arr.Clear, tp.RequestPath = savedArrSet99, savedArrClear99, savedTPReq99
    guid.Evaluate, guid.BuildObjectiveAreas = savedEval99, savedBuild99
    eb.DispatchPlan, CR.currentPlan, CR.lastSnapshot = savedDispatch99, savedCurrPlan99, savedCurrSnap99
end

do
    print("[Test 100] Geodesic partial lower bound, probe deduplication, underfoot active quest promotion, and EventBus walk replan")

    local CR = _G.ChronoRoute
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")

    -- Part 1: MeasureGeodesicWalkYards must NOT record short truncated prefix when quick A* returns state="partial" short of goal
    oracle:ClearCache(false, false)
    local savedLibStub100 = _G.LibStub
    local pFrom100 = { instanceID = 1, x = 0, y = 0, worldX = 0, worldY = 0, coordSpace = "world" }
    local pTo100 = { instanceID = 1, x = 350, y = 0, worldX = 350, worldY = 0, coordSpace = "world" }
    local mockNavLib100 = {
        ForeverNavigation = {
            HasMap = function() return true end,
            Route = function()
                return {
                    state = "partial",
                    yards = 120,
                    path = { { x = 0, y = 0 }, { x = 70, y = 0 } },
                }
            end,
        },
    }
    _G.LibStub = function(name)
        if name == "LibAPRNavigation-1.0" then return mockNavLib100 end
        return savedLibStub100 and savedLibStub100(name) or nil
    end
    local pYards100, pFresh100 = tp:MeasureGeodesicWalkYards(pFrom100, pTo100, { level = 56, faction = "Alliance" })
    _G.LibStub = savedLibStub100
    assertTrue(pFresh100 == true and type(pYards100) == "number", "Partial cliff probe must produce numeric lower bound")
    assertTrue(pYards100 >= 875, "Partial cliff probe stopping 280y short of 350y goal must record >= 875y (got " .. tostring(pYards100) .. ")")

    -- Part 2: Layer 2 geodesic probe deduplicates co-located quests so Hub B (cliff-blocked) still gets probed & ranked behind Hub C
    oracle:ClearCache(false, false)
    local pPos100 = { uiMapID = 2482, instanceID = 1, x = 60.5, y = 65.0, mapX = 60.5, mapY = 65.0, coordSpace = "map" }
    local locHubA = { uiMapID = 2482, instanceID = 1, x = 60.10, y = 61.18, mapX = 60.10, mapY = 61.18, coordSpace = "map" }
    local locHubB = { uiMapID = 2482, instanceID = 1, x = 54.48, y = 63.91, mapX = 54.48, mapY = 63.91, coordSpace = "map" }
    local locHubC = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, npcID = 248395, coordSpace = "map" }
    local locFarA = { uiMapID = 2482, instanceID = 1, x = 40.0, y = 40.0, mapX = 40.0, mapY = 40.0, coordSpace = "map" }
    local locFarB = { uiMapID = 2482, instanceID = 1, x = 42.0, y = 42.0, mapX = 42.0, mapY = 42.0, coordSpace = "map" }
    local gProbe = qg:New():BuildFromRecords({
        [101] = { questID = 101, name = "HubA1", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locHubA }, finishers = { locHubA }, objectives = { { index = 1, kind = "kill", locations = { locFarA } } } },
        [102] = { questID = 102, name = "HubA2", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locHubA }, finishers = { locHubA }, objectives = { { index = 1, kind = "kill", locations = { locFarA } } } },
        [103] = { questID = 103, name = "HubA3", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locHubA }, finishers = { locHubA }, objectives = { { index = 1, kind = "kill", locations = { locFarA } } } },
        [104] = { questID = 104, name = "HubA4", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locHubA }, finishers = { locHubA }, objectives = { { index = 1, kind = "kill", locations = { locFarA } } } },
        [201] = { questID = 201, name = "CliffPick1", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locHubB }, finishers = { locHubB }, objectives = { { index = 1, kind = "kill", locations = { locFarB } } } },
        [202] = { questID = 202, name = "CliffPick2", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locHubB }, finishers = { locHubB }, objectives = { { index = 1, kind = "kill", locations = { locFarB } } } },
        [203] = { questID = 203, name = "CliffPick3", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locHubB }, finishers = { locHubB }, objectives = { { index = 1, kind = "kill", locations = { locFarB } } } },
        [301] = { questID = 301, name = "ActiveC1", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locFarA }, finishers = { locFarA }, objectives = { { index = 1, kind = "kill", locations = { locHubC }, estimatedWorkSeconds = 40 } } },
        [302] = { questID = 302, name = "ActiveC2", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locFarA }, finishers = { locFarA }, objectives = { { index = 1, kind = "loot", itemID = 99991, locations = { locHubC }, estimatedWorkSeconds = 40 } } },
    })
    local snapProbe = {
        flavor = "forever", level = 56, faction = "Alliance", position = pPos100,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [301] = { questID = 301, isComplete = false, objectives = { { text = "2/15", finished = false } } },
            [302] = { questID = 302, isComplete = false, objectives = { { text = "3/12", finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local savedAvail100, savedMeasure100 = tp.IsAvailable, tp.MeasureGeodesicWalkYards
    tp.IsAvailable = function() return true end
    local wHubA = net:ToWorldPos(locHubA)
    local wHubB = net:ToWorldPos(locHubB)
    local wHubC = net:ToWorldPos(locHubC)
    local probeCalls = 0
    local probedB = false
    tp.MeasureGeodesicWalkYards = function(_, wFrom, wTo)
        probeCalls = probeCalls + 1
        local dxB, dyB = (wTo.x - wHubB.x), (wTo.y - wHubB.y)
        local dxA, dyA = (wTo.x - wHubA.x), (wTo.y - wHubA.y)
        local dxC, dyC = (wTo.x - wHubC.x), (wTo.y - wHubC.y)
        local yds
        if (dxB * dxB + dyB * dyB) < 2500 then
            probedB = true
            yds = 3500
        elseif (dxA * dxA + dyA * dyA) < 2500 then
            yds = 1800
        elseif (dxC * dxC + dyC * dyC) < 2500 then
            yds = 220
        else
            yds = 900
        end
        oracle:RecordGeodesicWalkYards(wFrom, wTo, yds)
        return yds, true
    end
    local colProbe = lc:Collapse(gProbe, snapProbe, {})
    local cluProbe = sc:Build(colProbe, false)
    local jobProbe = rs:CreateSolveJob(colProbe, cluProbe, snapProbe, { mode = "auto", autoPreset = "leveling" }, oracle)
    for _ = 1, 200 do
        if jobProbe.status ~= "running" then break end
        jobProbe:Step()
    end
    tp.IsAvailable, tp.MeasureGeodesicWalkYards = savedAvail100, savedMeasure100
    assertTrue(probedB == true, "Deduplicated probes must reach Hub B even behind 4 co-located Hub A pickups")
    assertTrue(probeCalls <= 4, "Co-located Hub A/B/C locations must deduplicate to <= 4 probes (got " .. tostring(probeCalls) .. ")")
    assertTrue(jobProbe.plan and jobProbe.plan.orderedNodes[1].questID == 301 or jobProbe.plan.orderedNodes[1].questID == 302,
        "After geodesic cliff probe, closer active Hub C objective must rank ahead of cliff-blocked pickups")

    -- Part 3: Underfoot active objectives at indices 9-10 preempt unrelated pickup:96252,
    --         while overlapping nearby pickup:92594 stays protected at index 1.
    oracle:ClearCache(false, false)
    local ayshanPos = { uiMapID = 2482, instanceID = 1, x = 64.0, y = 70.2, mapX = 64.0, mapY = 70.2, coordSpace = "map" }
    local locAviana = { uiMapID = 2482, instanceID = 1, x = 54.48, y = 63.91, mapX = 54.48, mapY = 63.91, coordSpace = "map" }
    local locAvianaObj = { uiMapID = 2482, instanceID = 1, x = 48.81, y = 58.73, mapX = 48.81, mapY = 58.73, coordSpace = "map" }
    local locKindlingStart = { uiMapID = 2482, instanceID = 1, x = 60.10, y = 61.18, mapX = 60.10, mapY = 61.18, coordSpace = "map" }
    local locShrubbery = { uiMapID = 2482, instanceID = 1, x = 63.71, y = 71.70, mapX = 63.71, mapY = 71.70, npcID = 248395, coordSpace = "map" }
    local locTastePick = { uiMapID = 2482, instanceID = 1, x = 48.58, y = 73.54, mapX = 48.58, mapY = 73.54, coordSpace = "map" }
    local locLeavesBase = { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, mapX = 54.05, mapY = 84.39, coordSpace = "map" }
    local gHyjal = qg:New():BuildFromRecords({
        [96252] = { questID = 96252, name = "Tarnished Treasures", minLevel = 55, questLevel = 58, zoneMapID = 2482, starters = { locAviana }, finishers = { locAviana }, objectives = { { index = 1, kind = "loot", itemID = 273164, locations = { locAvianaObj } } } },
        [92147] = { questID = 92147, name = "Highfeather Helper", minLevel = 55, questLevel = 58, zoneMapID = 2482, starters = { locAviana }, finishers = { locAviana }, objectives = { { index = 1, kind = "loot", itemID = 268997, locations = { locAvianaObj } } } },
        [91883] = { questID = 91883, name = "Spear of the Skylord", minLevel = 55, questLevel = 59, zoneMapID = 2482, starters = { locAviana }, finishers = { locAviana }, objectives = { { index = 1, kind = "loot", itemID = 268998, locations = { locAvianaObj } } } },
        [95318] = { questID = 95318, name = "Taste of Ash", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locTastePick }, finishers = { locTastePick }, objectives = { { index = 1, kind = "kill", locations = { locAvianaObj } } } },
        [95317] = { questID = 95317, name = "Notation, Notation, Notation", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locTastePick }, finishers = { locTastePick }, objectives = { { index = 1, kind = "loot", itemID = 273007, locations = { locAvianaObj } } } },
        [91923] = { questID = 91923, name = "Celastrus the Bitter", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locLeavesBase }, finishers = { locLeavesBase } },
        [91754] = { questID = 91754, name = "Rub Some Dirt In It", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locLeavesBase }, finishers = { locLeavesBase } },
        [96131] = { questID = 96131, name = "An Oldstone But An Old Friend", minLevel = 54, questLevel = 58, zoneMapID = 2482, starters = { locTastePick }, finishers = { locLeavesBase } },
        [91755] = { questID = 91755, name = "Leaves to Ligatures", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locLeavesBase }, finishers = { locLeavesBase }, objectives = { { index = 1, kind = "loot", itemID = 247892, locations = { locShrubbery }, estimatedWorkSeconds = 50 } } },
        [92594] = { questID = 92594, name = "Kindling, Kinda", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locKindlingStart }, finishers = { locKindlingStart }, objectives = { { index = 1, kind = "kill", locations = { locShrubbery }, estimatedWorkSeconds = 50 } } },
    })
    local snapAyshan = {
        flavor = "forever", level = 56, faction = "Alliance", position = ayshanPos,
        questLogCap = 40, questLogCount = 24, freeLogSlots = 16,
        activeQuests = {
            [91755] = { questID = 91755, isComplete = false, objectives = { { text = "3/12 Verdant Leaves", finished = false } } },
            [92594] = { questID = 92594, isComplete = false, objectives = { { text = "2/15 Tainted Shrubbery slain", finished = false } } },
            [95317] = { questID = 95317, isComplete = false, objectives = { { text = "0/12", finished = false } } },
            [91923] = { questID = 91923, isComplete = true, objectives = {} },
            [91754] = { questID = 91754, isComplete = true, objectives = {} },
        },
        completedQuests = {}, reputations = {},
    }
    local modeSig100 = rs:ComputeModeSignature({ mode = "auto", autoPreset = "leveling" })
    local colHyjal = lc:Collapse(gHyjal, snapAyshan, {})
    local staleCommitted = {
        mode = "auto", preset = "leveling", modeSignature = modeSig100, graph = gHyjal,
        originInstanceID = 1, activeQuestIDs = { 91755, 92594, 95317, 91923, 91754 },
        orderedNodes = {
            gHyjal.nodes["pickup:96252"], gHyjal.nodes["pickup:92147"], gHyjal.nodes["pickup:91883"],
            gHyjal.nodes["pickup:95318"], gHyjal.nodes["obj:95317:1"], gHyjal.nodes["turnin:91923"],
            gHyjal.nodes["turnin:91754"], gHyjal.nodes["pickup:96131"],
            gHyjal.nodes["obj:91755:1"], gHyjal.nodes["obj:92594:1"],
        },
    }
    local promIdx = rs:FindProximityPromotedIndex(staleCommitted.orderedNodes, colHyjal, snapAyshan)
    assertEq(promIdx, 9, "FindProximityPromotedIndex must promote underfoot obj:91755:1 even at index 9 ahead of unrelated pickup:96252")

    local freshHyjal = {
        mode = "auto", preset = "leveling", autoPreset = "leveling", modeSignature = modeSig100, graph = gHyjal, collapsed = colHyjal,
        originInstanceID = 1, activeQuestIDs = staleCommitted.activeQuestIDs,
        orderedNodes = { gHyjal.nodes["obj:91755:1"], gHyjal.nodes["obj:92594:1"], gHyjal.nodes["pickup:96252"] },
    }
    local stabHyjal = rs:StabilizePlan(staleCommitted, freshHyjal, colHyjal, snapAyshan, { oracle = oracle, modeSignature = modeSig100 })
    assertTrue(stabHyjal.orderedNodes[1].id == "obj:91755:1" or stabHyjal.orderedNodes[1].id == "obj:92594:1",
        "StabilizePlan must drop unrelated stale pickup:96252 and focus on underfoot area quests (got " .. tostring(stabHyjal.orderedNodes[1].id) .. ")")

    -- Overlapping pickup protection: if head IS pickup:92594 (shares npcID 248395 with obj:91755:1), do NOT promote obj:91755:1 over it!
    local snapOverlap = {
        flavor = "forever", level = 56, faction = "Alliance", position = ayshanPos,
        questLogCap = 40, questLogCount = 24, freeLogSlots = 16,
        activeQuests = { [91755] = { questID = 91755, isComplete = false, objectives = { { text = "3/12", finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local colOverlap = lc:Collapse(gHyjal, snapOverlap, {})
    local overlapPlan = {
        mode = "auto", preset = "leveling", autoPreset = "leveling", modeSignature = modeSig100, graph = gHyjal, originInstanceID = 1,
        activeQuestIDs = { 91755 },
        orderedNodes = { gHyjal.nodes["pickup:92594"], gHyjal.nodes["obj:91755:1"] },
    }
    assertEq(rs:FindProximityPromotedIndex(overlapPlan.orderedNodes, colOverlap, snapOverlap), nil,
        "FindProximityPromotedIndex must protect overlapping same-mob pickup:92594 ahead of obj:91755:1")
    local freshOverlap = {
        mode = "auto", preset = "leveling", autoPreset = "leveling", modeSignature = modeSig100, graph = gHyjal, collapsed = colOverlap,
        originInstanceID = 1, orderedNodes = { gHyjal.nodes["obj:91755:1"], gHyjal.nodes["pickup:92594"] },
    }
    local stabOverlap = rs:StabilizePlan(overlapPlan, freshOverlap, colOverlap, snapOverlap, { oracle = oracle, modeSignature = modeSig100 })
    assertTrue(stabOverlap.committedPreserved == true, "StabilizePlan must preserve committed plan for overlapping pickup:92594")
    assertEq(stabOverlap.orderedNodes[1].id, "pickup:92594",
        "StabilizePlan must preserve reachable overlapping same-mob pickup:92594 at Step #1")

    -- Part 4A: TrackerDock:FindMediumTermPickup prefers road-accessible pickup over cliff-blocked pickup
    oracle:ClearCache(false, false)
    oracle:RecordGeodesicWalkYards(ayshanPos, locAviana, 4000)
    oracle:RecordGeodesicWalkYards(ayshanPos, locTastePick, 1200)
    local planMedium = {
        mode = "auto", preset = "leveling", graph = gHyjal, collapsed = colHyjal,
        orderedNodes = {
            gHyjal.nodes["obj:91755:1"],
            gHyjal.nodes["pickup:96252"],
            gHyjal.nodes["pickup:95318"],
        },
    }
    local bestMtp = td:FindMediumTermPickup(planMedium, snapAyshan)
    assertTrue(bestMtp ~= nil and bestMtp.questID == 95318,
        "FindMediumTermPickup must skip cliff-blocked 96252 (>240s) and select road-accessible 95318 (got " .. tostring(bestMtp and bestMtp.questID) .. ")")

    -- Part 4B: EventBus generalized geodesic_walk_replan fires on non-flight walk leg detour >= 1.8x
    oracle:ClearCache(false, false)
    local savedWM100, savedMM100, savedCF100, savedPos100 = _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition
    local savedArrSet100, savedArrClear100, savedTPReq100 = arr.SetTarget, arr.Clear, tp.RequestPath
    local savedEval100, savedBuild100, savedMark100 = guid.Evaluate, guid.BuildObjectiveAreas, eb.MarkDirty
    local function MakeStub100()
        local w = { _shown = true, _points = {}, _level = 10 }
        function w:IsShown() return self._shown end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:GetWidth() return 800 end
        function w:GetHeight() return 600 end
        function w:GetZoom() return 0 end
        function w:GetFrameLevel() return self._level end
        function w:SetFrameLevel(l) self._level = l end
        function w:SetSize() end
        function w:SetWidth() end
        function w:SetHeight() end
        function w:SetPoint() end
        function w:ClearAllPoints() end
        function w:SetAllPoints() end
        function w:SetStartPoint() end
        function w:SetEndPoint() end
        function w:SetThickness() end
        function w:SetColorTexture() end
        function w:SetVertexColor() end
        function w:SetTexture() end
        function w:SetRotation() end
        function w:SetText() end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:SetScript() end
        function w:EnableMouse() end
        function w:CreateTexture() return MakeStub100() end
        function w:CreateFontString() return MakeStub100() end
        function w:CreateLine() return MakeStub100() end
        function w:GetMapID() return 2482 end
        function w:GetCanvasScale() return 1 end
        function w:GetCanvas() return w end
        return w
    end
    _G.CreateFrame = function() return MakeStub100() end
    _G.WorldMapFrame = MakeStub100()
    _G.Minimap = MakeStub100()
    cap.GetPosition = function() return ayshanPos end
    guid.BuildObjectiveAreas = function() return nil end
    guid.Evaluate = function() return nil end
    arr.SetTarget = function() end
    arr.Clear = function() end

    local capturedOnReady = nil
    tp.RequestPath = function(_, _, _, _, _, cb)
        capturedOnReady = cb
        return true
    end
    local dirtyReasons = {}
    eb.MarkDirty = function(_, reason)
        dirtyReasons[#dirtyReasons + 1] = reason
    end

    local replanPlan = {
        mode = "auto", preset = "leveling", graph = gHyjal, collapsed = colHyjal,
        orderedNodes = { gHyjal.nodes["pickup:96252"] },
    }
    eb._lastSteerKey = nil
    eb._geodesicReplanKey = nil
    eb:DispatchPlan(replanPlan, snapAyshan)
    assertTrue(type(capturedOnReady) == "function", "DispatchPlan must pass onReady callback to TerrainPathfinder:RequestPath")
    local wA = net:ToWorldPos(ayshanPos)
    local wB = net:ToWorldPos(locAviana)
    capturedOnReady({
        { x = wA.x, y = wA.y, instanceID = 1, coordSpace = "world" },
        { x = wA.x - 1750, y = wA.y, instanceID = 1, coordSpace = "world" },
        { x = wB.x, y = wB.y, instanceID = 1, coordSpace = "world" },
    }, true)
    local cachedYds = oracle:LookupGeodesicWalkYards(ayshanPos, locAviana)
    assertTrue(type(cachedYds) == "number" and cachedYds >= 3000,
        "Final smart walk path must record geodesic yards in TravelOracle (got " .. tostring(cachedYds) .. ")")
    local sawReplan = false
    for _, r in ipairs(dirtyReasons) do
        if r == "geodesic_walk_replan" then sawReplan = true; break end
    end
    assertTrue(sawReplan, "EventBus must trigger geodesic_walk_replan for non-flight walk leg with >= 1.8x terrain detour")

    ml:Clear()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    _G.WorldMapFrame, _G.Minimap, _G.CreateFrame, cap.GetPosition = savedWM100, savedMM100, savedCF100, savedPos100
    arr.SetTarget, arr.Clear, tp.RequestPath = savedArrSet100, savedArrClear100, savedTPReq100
    guid.Evaluate, guid.BuildObjectiveAreas, eb.MarkDirty = savedEval100, savedBuild100, savedMark100
end

do
    print("[Test 101] Weighted QuestGraph synergy edges, live overlay geodesic switch, incremental advance, and hollow map rings")

    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")
    local eb = assert(CR.EventBus, "EventBus required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    -- Part 1: Weighted synergy edges baked into QuestGraph + O(1) lookup
    local lBase = { uiMapID = 2482, instanceID = 1, x = 54.0, y = 84.0, mapX = 54.0, mapY = 84.0, coordSpace = "map" }
    local lSameMobA = { uiMapID = 2482, instanceID = 1, x = 63.7, y = 71.7, mapX = 63.7, mapY = 71.7, npcID = 248395, coordSpace = "map" }
    local lSameMobB = { uiMapID = 2482, instanceID = 1, x = 64.0, y = 72.0, mapX = 64.0, mapY = 72.0, npcID = 248395, coordSpace = "map" }
    local lItemMobB = { uiMapID = 2482, instanceID = 1, x = 65.5, y = 72.5, mapX = 65.5, mapY = 72.5, npcID = 249999, coordSpace = "map" }
    local lAreaMobC = { uiMapID = 2482, instanceID = 1, x = 64.2, y = 72.2, mapX = 64.2, mapY = 72.2, npcID = 250001, coordSpace = "map" }
    local lFarMobD  = { uiMapID = 2482, instanceID = 1, x = 20.0, y = 20.0, mapX = 20.0, mapY = 20.0, npcID = 250002, coordSpace = "map" }
    local gSyn = qg:New():BuildFromRecords({
        [91755] = { questID = 91755, name = "A", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { lBase }, finishers = { lBase }, objectives = { { index = 1, kind = "loot", itemID = 247892, locations = { lSameMobA }, estimatedWorkSeconds = 55 } } },
        [92594] = { questID = 92594, name = "B_mob", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { lBase }, finishers = { lBase }, objectives = { { index = 1, kind = "kill", locations = { lSameMobB }, estimatedWorkSeconds = 55 } } },
        [92595] = { questID = 92595, name = "B_item", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { lBase }, finishers = { lBase }, objectives = { { index = 1, kind = "loot", itemID = 247892, locations = { lItemMobB }, estimatedWorkSeconds = 55 } } },
        [92596] = { questID = 92596, name = "C_area", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { lBase }, finishers = { lBase }, objectives = { { index = 1, kind = "kill", locations = { lAreaMobC }, estimatedWorkSeconds = 55 } } },
        [92597] = { questID = 92597, name = "D_far", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { lBase }, finishers = { lBase }, objectives = { { index = 1, kind = "kill", locations = { lFarMobD }, estimatedWorkSeconds = 55 } } },
    })
    assertTrue(gSyn.synergyBuilt == true, "AnalyzeConnectivity must build weighted synergy edges")
    assertTrue(#gSyn.synergyEdges >= 6, "QuestGraph must store symmetric synergy edges (got " .. tostring(#gSyn.synergyEdges) .. ")")
    local kMob, _, wMob = gSyn:GetPickupObjectiveSynergy(92594, gSyn.nodes["obj:91755:1"])
    local kItem, _, wItem = gSyn:GetPickupObjectiveSynergy(92595, gSyn.nodes["obj:91755:1"])
    local kArea, _, wArea = gSyn:GetPickupObjectiveSynergy(92596, gSyn.nodes["obj:91755:1"])
    local kFar = gSyn:GetPickupObjectiveSynergy(92597, gSyn.nodes["obj:91755:1"])
    assertEq(kMob, "same_mob", "Shared npcID must bake same_mob synergy edge")
    assertEq(wMob, 1.0, "same_mob weight must be 1.0")
    assertEq(kItem, "same_item", "Shared itemID must bake same_item synergy edge")
    assertEq(wItem, 0.95, "same_item weight must be 0.95")
    assertEq(kArea, "same_area", "Nearby spawn within 260y must bake same_area synergy edge")
    assertEq(wArea, 0.65, "same_area weight must be 0.65")
    assertEq(kFar, nil, "Far quest must not create synergy edge")
    local rsKind = rs:ComputePickupObjectiveOverlap(gSyn.quests[92594], gSyn.nodes["obj:91755:1"], gSyn)
    assertEq(rsKind, "same_mob", "RouteSolver:ComputePickupObjectiveOverlap must read O(1) synergy from QuestGraph")

    -- Part 2: Live geodesic self-correction on medium-term overlay (Shrine of Aviana -> Tree Free without /reload)
    oracle:ClearCache(false, false)
    local player50 = { uiMapID = 2482, instanceID = 1, x = 50.4, y = 73.8, mapX = 50.4, mapY = 73.8, coordSpace = "map" }
    local locObjNot = { uiMapID = 2482, instanceID = 1, x = 46.51, y = 73.08, mapX = 46.51, mapY = 73.08, coordSpace = "map" }
    local locShrine = { uiMapID = 2482, instanceID = 1, x = 54.48, y = 63.91, mapX = 54.48, mapY = 63.91, coordSpace = "map" }
    local locTreeFree = { uiMapID = 2482, instanceID = 1, x = 25.31, y = 75.87, mapX = 25.31, mapY = 75.87, coordSpace = "map" }
    local locTurnBase = { uiMapID = 2482, instanceID = 1, x = 48.26, y = 85.72, mapX = 48.26, mapY = 85.72, coordSpace = "map" }
    local gLive = qg:New():BuildFromRecords({
        [95317] = { questID = 95317, name = "Notation, Notation, Notation", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locTurnBase }, finishers = { locTurnBase }, objectives = { { index = 1, kind = "loot", itemID = 273007, locations = { locObjNot } } } },
        [96252] = { questID = 96252, name = "Tarnished Treasures", minLevel = 55, questLevel = 58, zoneMapID = 2482, starters = { locShrine }, finishers = { locShrine } },
        [92064] = { questID = 92064, name = "Tree Free", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locTreeFree }, finishers = { locTreeFree } },
    })
    local snapLive = {
        flavor = "forever", level = 56, faction = "Alliance", position = player50,
        questLogCap = 40, questLogCount = 25, freeLogSlots = 15,
        activeQuests = { [95317] = { questID = 95317, isComplete = false, objectives = { { text = "1/12 Notes", finished = false } } } },
        completedQuests = {}, reputations = {},
    }
    local colLive = lc:Collapse(gLive, snapLive, {})
    local planLive = {
        mode = "auto", preset = "leveling", graph = gLive, collapsed = colLive,
        orderedNodes = { gLive.nodes["obj:95317:1"], gLive.nodes["pickup:96252"], gLive.nodes["pickup:92064"] },
    }
    local savedWM101, savedMM101, savedCF101 = _G.WorldMapFrame, _G.Minimap, _G.CreateFrame
    local savedPos101, savedArrSet101, savedArrClear101 = cap.GetPosition, arr.SetTarget, arr.Clear
    local savedEval101, savedBuild101 = guid.Evaluate, guid.BuildObjectiveAreas
    local savedTPReq101, savedTPOver101, savedTPAvail101 = tp.RequestPath, tp.RequestOverlayPath, tp.IsAvailable
    local savedGetAct101, savedIsComp101, savedMark101 = qapi.GetActiveQuests, qapi.IsQuestCompleted, eb.MarkDirty

    local function MakeFrame101()
        local f = { _shown = true, _mouse = true, _text = "", _lines = {} }
        function f:IsShown() return self._shown end
        function f:Show() self._shown = true end
        function f:Hide() self._shown = false end
        function f:GetWidth() return 800 end
        function f:GetHeight() return 600 end
        function f:GetZoom() return 0 end
        function f:GetFrameLevel() return 10 end
        function f:SetFrameLevel() end
        function f:SetSize() end
        function f:SetWidth() end
        function f:SetHeight() end
        function f:SetPoint() end
        function f:ClearAllPoints() end
        function f:SetAllPoints() end
        function f:SetParent() end
        function f:GetParent() return nil end
        function f:EnableMouse(v) self._mouse = (v == true) end
        function f:IsMouseEnabled() return self._mouse end
        function f:SetScript() end
        function f:SetStartPoint() end
        function f:SetEndPoint() end
        function f:SetThickness() end
        function f:SetColorTexture() end
        function f:SetVertexColor() end
        function f:SetTexture() end
        function f:SetRotation() end
        function f:SetText(t) self._text = t end
        function f:GetText() return self._text end
        function f:SetTextColor() end
        function f:SetJustifyH() end
        function f:CreateTexture() return MakeFrame101() end
        function f:CreateFontString() return MakeFrame101() end
        function f:CreateLine()
            local l = MakeFrame101()
            self._lines[#self._lines + 1] = l
            return l
        end
        function f:GetMapID() return 2482 end
        function f:GetCanvasScale() return 1 end
        function f:GetCanvas() return f end
        return f
    end
    _G.CreateFrame = function() return MakeFrame101() end
    _G.WorldMapFrame = MakeFrame101()
    _G.Minimap = MakeFrame101()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    cap.GetPosition = function() return player50 end
    guid.BuildObjectiveAreas = function() return nil end
    guid.Evaluate = function() return { mode = "in_area", suppress = true, label = "Area" } end
    tp.IsAvailable = function() return true end
    tp.RequestPath = function() return false end
    local lastArrowTarget = nil
    arr.SetTarget = function(_, t) lastArrowTarget = t end
    arr.Clear = function() end
    local overlayCBs = {}
    tp.RequestOverlayPath = function(_, _, toPos, _, cb)
        overlayCBs[#overlayCBs + 1] = { toPos = toPos, cb = cb }
        return true
    end

    eb._lastSteerKey = nil
    eb:DispatchPlan(planLive, snapLive)
    assertTrue(#overlayCBs == 1, "Initial DispatchPlan must request overlay path for Tarnished Treasures")
    local wP50 = net:ToWorldPos(player50)
    local wSh = net:ToWorldPos(locShrine)
    -- Simulate 3,600-yard road loop for Tarnished Treasures
    overlayCBs[1].cb({
        { x = wP50.x, y = wP50.y, instanceID = 1, coordSpace = "world" },
        { x = wP50.x - 1800, y = wP50.y, instanceID = 1, coordSpace = "world" },
        { x = wSh.x, y = wSh.y, instanceID = 1, coordSpace = "world" },
    })
    assertTrue(#overlayCBs == 2, "Exceeding 240s on overlay must trigger immediate live re-query + RequestOverlayPath for Tree Free")
    local wTf = net:ToWorldPos(locTreeFree)
    overlayCBs[2].cb({
        { x = wP50.x, y = wP50.y, instanceID = 1, coordSpace = "world" },
        { x = wP50.x - 650, y = wP50.y, instanceID = 1, coordSpace = "world" },
        { x = wTf.x, y = wTf.y, instanceID = 1, coordSpace = "world" },
    })
    assertTrue(ml.overlayMarker ~= nil and tostring(ml.overlayMarker.title):find("Next Pickup: Tree Free", 1, true) ~= nil,
        "Live geodesic self-correction must switch overlay marker to Tree Free (got " .. tostring(ml.overlayMarker and ml.overlayMarker.title) .. ")")
    assertTrue(lastArrowTarget ~= nil and tostring(lastArrowTarget.subtitle):find("On way to !: Tree Free", 1, true) ~= nil,
        "Crazy Arrow must display 'On way to !: Tree Free' on live geodesic self-correction")
    assertTrue(CR.lastMediumTermPickup ~= nil and CR.lastMediumTermPickup.name == "Tree Free",
        "Live geodesic self-correction must update lastMediumTermPickup to Tree Free")
    local liveDock101 = td:BuildTrackerObjectiveDetails(planLive.orderedNodes[1], planLive, snapLive, nil, false, CR.lastMediumTermPickup)
    assertTrue(type(liveDock101) == "string" and liveDock101:find("On way to !", 1, true) ~= nil and liveDock101:find("Tree Free", 1, true) ~= nil,
        "TrackerDock details must show 'On way to !: Tree Free' after live geodesic self-correction")

    -- Part 3: Incremental step advance + smart _cachedGraph retention
    local hubPos = { uiMapID = 2482, instanceID = 1, x = 54.05, y = 84.39, mapX = 54.05, mapY = 84.39, coordSpace = "map" }
    local gInc = qg:New():BuildFromRecords({
        [10] = { questID = 10, name = "HubT1", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { hubPos }, finishers = { hubPos } },
        [11] = { questID = 11, name = "HubT2", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { hubPos }, finishers = { hubPos } },
        [12] = { questID = 12, name = "HubP1", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { hubPos }, finishers = { hubPos } },
        [14] = { questID = 14, name = "HubP2", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { hubPos }, finishers = { hubPos } },
        [91755] = gSyn.quests[91755],
        [92594] = gSyn.quests[92594],
    })
    eb._cachedGraph = gInc
    eb._cachedGraphKey = "k1"
    eb._cachedGraphBaseKey = "bk1"
    CR.lastSnapshot = {
        flavor = "forever", level = 56, faction = "Alliance", position = lSameMobA,
        questLogCap = 40, questLogCount = 12, freeLogSlots = 28,
        activeQuests = {
            [10] = { questID = 10, isComplete = true },
            [11] = { questID = 11, isComplete = true },
            [91755] = { questID = 91755, isComplete = false, objectives = { { numFulfilled = 11, numRequired = 12, finished = false } } },
            [92594] = { questID = 92594, isComplete = false, objectives = { { numFulfilled = 5, numRequired = 15, finished = false } } },
        },
        completedQuests = {},
    }
    CR.currentPlan = {
        mode = "auto", preset = "leveling", graph = gInc,
        orderedNodes = {
            gInc.nodes["turnin:10"],
            gInc.nodes["turnin:11"],
            gInc.nodes["pickup:12"],
            gInc.nodes["pickup:14"],
            gInc.nodes["obj:91755:1"],
            gInc.nodes["obj:92594:1"],
        },
    }
    local markCalls101 = {}
    eb.MarkDirty = function(_, reason, imm, delay, push)
        markCalls101[#markCalls101 + 1] = { reason = reason, imm = imm, delay = delay, push = push }
    end
    tp.RequestOverlayPath = function() return false end

    -- Hub turn-ins & pickups advance in-place without invalidating _cachedGraph
    assertEq(eb:TryIncrementalPlanAdvance("QUEST_TURNED_IN", 10), true, "Turn-in 10 must incrementally advance to same-hub turnin:11")
    assertEq(CR.currentPlan.orderedNodes[1].id, "turnin:11")
    assertTrue(eb._cachedGraph == gInc, "Incremental hub turn-in must retain _cachedGraph")
    assertEq(markCalls101[#markCalls101].reason, "hub_batch_consistency")
    assertTrue(markCalls101[#markCalls101].push == true and markCalls101[#markCalls101].delay >= 1.5,
        "Hub turn-in incremental advance must only schedule debounced consistency check")

    assertEq(eb:TryIncrementalPlanAdvance("QUEST_TURNED_IN", 11), true, "Turn-in 11 must advance in-place to same-hub pickup:12")
    assertEq(CR.currentPlan.orderedNodes[1].id, "pickup:12")
    assertEq(eb:TryIncrementalPlanAdvance("QUEST_ACCEPTED", 12), true, "Pickup 12 must advance in-place to same-hub pickup:14")
    assertEq(CR.currentPlan.orderedNodes[1].id, "pickup:14")

    -- Concurrent area quest completion advances obj:91755:1 -> obj:92594:1 in-place
    table.remove(CR.currentPlan.orderedNodes, 1) -- now obj:91755:1 is Step #1, obj:92594:1 is Step #2
    qapi.IsQuestCompleted = function() return false end
    qapi.GetActiveQuests = function()
        return {
            [12] = { questID = 12, isComplete = false, objectives = {} },
            [91755] = { questID = 91755, isComplete = true, objectives = { { numFulfilled = 12, numRequired = 12, finished = true } } },
            [92594] = { questID = 92594, isComplete = false, objectives = { { numFulfilled = 6, numRequired = 15, finished = false } } },
        }
    end
    local hqRes = eb:HandleQuestProgressUpdate("QUEST_LOG_UPDATE")
    assertEq(hqRes, "incremental_advance", "Completing concurrent area quest 91755 must advance in-place to nearby 92594")
    assertEq(CR.currentPlan.orderedNodes[1].id, "obj:92594:1")
    assertTrue(eb._cachedGraph == gInc, "Concurrent area step incremental advance must retain _cachedGraph")

    -- Part 4: Clean hollow ring markers on WorldMap (no "(1)" disc covering '!' / '?')
    ml:Clear()
    ml:SetObjectiveAreas(nil, false)
    ml:SetTargetMarker({ pos = locShrine, title = "Pick up: Tarnished Treasures", kind = "pickup", badge = "!", ringOnly = true })
    ml:UpdateWorldMap(nil, false, player50)
    assertTrue(ml.worldMarker ~= nil and ml.worldMarker:IsShown(), "World map ring marker must be shown")
    assertTrue(ml.worldMarker._ringOnly == true and ml.worldMarker:IsMouseEnabled() == false,
        "ringOnly marker must not block mouse clicks on underlying '!'/'?' pins")
    assertTrue(type(ml.worldMarker.ringSegs) == "table" and #ml.worldMarker.ringSegs == 16 and ml.worldMarker.ringSegs[1]:IsShown(),
        "ringOnly marker must render 16-segment hollow circle ring")
    assertTrue(ml.worldMarker.text and not ml.worldMarker.text:IsShown(),
        "ringOnly marker must hide badge text so no '(1)' covers map pin")
    assertTrue(ml.worldMarker.icon and not ml.worldMarker.icon:IsShown(),
        "ringOnly marker must hide solid background disc")

    -- Reused frame switches cleanly back to badge mode for utility/flight markers (e.g. "FP")
    ml:SetTargetMarker({ pos = locShrine, title = "Fly", kind = "taxi", badge = "FP", ringOnly = false })
    ml:UpdateWorldMap(nil, false, player50)
    assertTrue(ml.worldMarker._ringOnly == false and ml.worldMarker:IsMouseEnabled() == true,
        "Utility/taxi marker must restore badge mode and mouse tooltip")
    assertTrue(ml.worldMarker.ringSegs and not ml.worldMarker.ringSegs[1]:IsShown(),
        "Utility/taxi marker must hide hollow ring segments")
    assertTrue(ml.worldMarker.text and ml.worldMarker.text:IsShown() and ml.worldMarker.text:GetText() == "FP",
        "Taxi marker must restore 'FP' badge text")

    ml:Clear()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    _G.WorldMapFrame, _G.Minimap, _G.CreateFrame = savedWM101, savedMM101, savedCF101
    cap.GetPosition, arr.SetTarget, arr.Clear = savedPos101, savedArrSet101, savedArrClear101
    guid.Evaluate, guid.BuildObjectiveAreas = savedEval101, savedBuild101
    tp.RequestPath, tp.RequestOverlayPath, tp.IsAvailable = savedTPReq101, savedTPOver101, savedTPAvail101
    qapi.GetActiveQuests, qapi.IsQuestCompleted, eb.MarkDirty = savedGetAct101, savedIsComp101, savedMark101
    CR.currentPlan, CR.lastSnapshot = nil, nil
end

do
    print("[Test 102] Walking into another active quest's live pin area switches yellow pin, tracker highlight & Crazy Arrow in-place")

    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local eb = assert(CR.EventBus, "EventBus required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local locTasteObj = { uiMapID = 2482, instanceID = 1, x = 46.51, y = 73.08, mapX = 46.51, mapY = 73.08, npcID = 260422, coordSpace = "map" }
    local locBalStatic = { uiMapID = 2482, instanceID = 1, x = 30.69, y = 68.74, mapX = 30.69, mapY = 68.74, npcID = 252063, coordSpace = "map" }
    local locTreePick = { uiMapID = 2482, instanceID = 1, x = 25.31, y = 75.87, mapX = 25.31, mapY = 75.87, coordSpace = "map" }
    local locPickSameMob = { uiMapID = 2482, instanceID = 1, x = 60.0, y = 60.0, mapX = 60.0, mapY = 60.0, coordSpace = "map" }
    local locBase = { uiMapID = 2482, instanceID = 1, x = 48.26, y = 85.72, mapX = 48.26, mapY = 85.72, coordSpace = "map" }

    local gArea = qg:New():BuildFromRecords({
        [95318] = { questID = 95318, name = "Taste of Ash", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locBase }, finishers = { locBase }, objectives = { { index = 1, kind = "kill", locations = { locTasteObj } } } },
        [93952] = { questID = 93952, name = "Balance Through Strength", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locBase }, finishers = { locBase }, objectives = { { index = 1, kind = "kill", locations = { locBalStatic } } } },
        [92064] = { questID = 92064, name = "Tree Free", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locTreePick }, finishers = { locTreePick } },
        [99901] = { questID = 99901, name = "Shared Pick", minLevel = 54, questLevel = 56, zoneMapID = 2482, starters = { locPickSameMob }, finishers = { locPickSameMob }, objectives = { { index = 1, kind = "kill", locations = { locBalStatic } } } },
    })

    local savedWM102, savedMM102, savedCF102 = _G.WorldMapFrame, _G.Minimap, _G.CreateFrame
    local savedPos102, savedArrSet102, savedArrClear102 = cap.GetPosition, arr.SetTarget, arr.Clear
    local savedTPReq102, savedTPOver102 = tp.RequestPath, tp.RequestOverlayPath
    local savedMark102, savedQMapOv102 = eb.MarkDirty, guid._questieMapOverride
    local savedGetAct102, savedSuper102 = qapi.GetActiveQuests, qapi.SuperTrackQuest
    local savedNumW102, savedWatchIDs102, savedTrack102, savedUntrack102 = qapi.GetNumQuestWatches, qapi.GetQuestWatchIDs, qapi.TrackQuest, qapi.UntrackQuest
    local savedSuperApi102, savedPin102 = _G.C_SuperTrack, CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
    local savedIsTravel102, savedSwitchAt102 = ml.isTravelPhase, eb._lastAreaSwitchAt

    local function MakeStub102()
        local w = { _shown = true, _level = 10 }
        function w:IsShown() return self._shown end
        function w:Show() self._shown = true end
        function w:Hide() self._shown = false end
        function w:GetWidth() return 800 end
        function w:GetHeight() return 600 end
        function w:GetZoom() return 0 end
        function w:GetFrameLevel() return self._level end
        function w:SetFrameLevel(l) self._level = l end
        function w:SetSize() end
        function w:SetWidth() end
        function w:SetHeight() end
        function w:SetPoint() end
        function w:ClearAllPoints() end
        function w:SetAllPoints() end
        function w:SetParent() end
        function w:GetParent() return nil end
        function w:EnableMouse() end
        function w:SetScript() end
        function w:SetStartPoint() end
        function w:SetEndPoint() end
        function w:SetThickness() end
        function w:SetColorTexture() end
        function w:SetVertexColor() end
        function w:SetTexture() end
        function w:SetRotation() end
        function w:SetText() end
        function w:SetTextColor() end
        function w:SetJustifyH() end
        function w:CreateTexture() return MakeStub102() end
        function w:CreateFontString() return MakeStub102() end
        function w:CreateLine() return MakeStub102() end
        function w:GetMapID() return 2482 end
        function w:GetCanvasScale() return 1 end
        function w:GetCanvas() return w end
        return w
    end

    _G.CreateFrame = function() return MakeStub102() end
    _G.WorldMapFrame = MakeStub102()
    _G.Minimap = MakeStub102()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    ml.isTravelPhase = false

    local curSuperID = 95318
    _G.C_SuperTrack = { GetSuperTrackedQuestID = function() return curSuperID end }
    local superCalls = {}
    qapi.SuperTrackQuest = function(_, qID)
        curSuperID = qID
        superCalls[#superCalls + 1] = qID
    end
    qapi.GetNumQuestWatches = function() return 2 end
    qapi.GetQuestWatchIDs = function() return { 95318, 93952 } end
    qapi.TrackQuest = function() end
    qapi.UntrackQuest = function() end
    qapi.GetActiveQuests = function()
        return {
            [95318] = { questID = 95318, isComplete = false, objectives = { { numFulfilled = 11, numRequired = 12, text = "11/12 Ashen Acolyte slain", finished = false } } },
            [93952] = { questID = 93952, isComplete = false, objectives = { { numFulfilled = 0, numRequired = 9, text = "0/9 Deadwood Den Guardian slain", finished = false } } },
        }
    end
    tp.RequestPath = function() return false end
    tp.RequestOverlayPath = function() return false end
    local dirtyCount102 = 0
    eb.MarkDirty = function() dirtyCount102 = dirtyCount102 + 1 end
    local arrowTarget102 = nil
    arr.SetTarget = function(_, t) arrowTarget102 = t end
    arr.Clear = function() end

    -- Live Questie pins: Taste of Ash around (46.51, 73.08), Balance Through Strength extending to (36.3, 77.3)
    guid:InvalidateCache()
    guid._questieMapOverride = function(qID)
        if qID == 95318 then
            return { { uiMapID = 2482, instanceID = 1, x = 46.51, y = 73.08 } }
        elseif qID == 93952 then
            return { { uiMapID = 2482, instanceID = 1, x = 36.3, y = 77.3 } }
        end
        return {}
    end

    local posInsideTaste = { uiMapID = 2482, instanceID = 1, x = 46.51, y = 73.08, mapX = 46.51, mapY = 73.08, coordSpace = "map" }
    local posEnteredBal  = { uiMapID = 2482, instanceID = 1, x = 36.3, y = 77.3, mapX = 36.3, mapY = 77.3, coordSpace = "map" }
    cap.GetPosition = function() return posEnteredBal end

    local snapArea = {
        flavor = "forever", level = 56, faction = "Alliance", position = posInsideTaste,
        questLogCap = 40, questLogCount = 25, freeLogSlots = 15,
        activeQuests = qapi:GetActiveQuests(),
        completedQuests = {}, reputations = {},
    }
    local colArea = lc:Collapse(gArea, snapArea, {})
    local planArea = {
        mode = "auto", preset = "leveling", graph = gArea, collapsed = colArea,
        orderedNodes = { gArea.nodes["obj:95318:1"], gArea.nodes["pickup:92064"], gArea.nodes["obj:93952:1"] },
    }
    CR.currentPlan = planArea
    CR.lastSnapshot = snapArea
    CR.lastAreaRes = { mode = "in_area", suppress = true, qID = 95318 }
    eb._lastAreaSwitchAt = nil
    if CR.Config and CR.Config.charDb then CR.Config.charDb.manualPinnedQuestID = nil end

    -- Guard 1: Still inside Taste of Ash area -> must NOT switch away
    assertEq(eb:SyncLiveAreaOverlap(posInsideTaste), false, "Must not switch active quest while still inside Taste of Ash area")
    assertEq(planArea.orderedNodes[1].id, "obj:95318:1")

    -- Player walks out of Taste of Ash into Balance Through Strength's Questie pin at (36.3, 77.3)
    CR.lastAreaRes = { mode = "normal", suppress = false }
    local switched = eb:SyncLiveAreaOverlap(posEnteredBal)
    assertEq(switched, true, "Walking into Balance Through Strength's live pin area must switch active quest in-place")
    assertEq(dirtyCount102, 0, "Live area-entry switch must NOT trigger an expensive full solve")
    assertEq(planArea.orderedNodes[1].id, "obj:93952:1", "Balance Through Strength must become Step #1 in-place")
    assertEq(curSuperID, 93952, "Blizzard super-tracked yellow pin must switch to Balance Through Strength (93952)")
    assertTrue(rqt.activeHighlightSet and rqt.activeHighlightSet[93952] == true,
        "Objective Tracker golden border highlight must switch to Balance Through Strength")
    assertTrue(arrowTarget102 and tostring(arrowTarget102.title):find("Balance Through Strength", 1, true) ~= nil,
        "Crazy Arrow title must update to Balance Through Strength")

    -- Guard 2: Manually pinned quest blocks automatic area switch
    eb._lastAreaSwitchAt = nil
    planArea.orderedNodes = { gArea.nodes["obj:95318:1"], gArea.nodes["obj:93952:1"] }
    CR.lastAreaRes = { mode = "normal", suppress = false }
    CR.Config.charDb = CR.Config.charDb or {}
    CR.Config.charDb.manualPinnedQuestID = 95318
    assertEq(eb:TrySwitchToEnteredQuestArea(planArea, snapArea, CR.lastAreaRes), false, "Manual pinned quest must block automatic area-entry switch")
    assertEq(planArea.orderedNodes[1].id, "obj:95318:1")
    CR.Config.charDb.manualPinnedQuestID = nil

    -- Guard 3: Synergistic same-mob pickup stays ahead of entered quest's area
    eb._lastAreaSwitchAt = nil
    planArea.orderedNodes = { gArea.nodes["pickup:99901"], gArea.nodes["obj:93952:1"] }
    assertEq(eb:TrySwitchToEnteredQuestArea(planArea, snapArea, CR.lastAreaRes), false, "Synergistic same-mob pickup must stay first even inside target spawn area")
    assertEq(planArea.orderedNodes[1].id, "pickup:99901")

    -- Case A & B: Ready turn-in corridor ('?') vs turn-in unlocking co-located overlapping follow-up
    local locElder = { uiMapID = 2482, instanceID = 1, x = 21.08, y = 80.19, mapX = 21.08, mapY = 80.19, coordSpace = "map" }
    local gTurninCorr = qg:New():BuildFromRecords({
        [92064] = { questID = 92064, name = "Tree Free", minLevel = 54, questLevel = 56, zoneMapID = 2482, beforeAll = { 96559 }, starters = { locTreePick }, finishers = { locTreePick } },
        [96559] = { questID = 96559, name = "Supply Drop", minLevel = 54, questLevel = 57, zoneMapID = 2482, prereqAll = { 92064 }, starters = { locTreePick }, finishers = { locTreePick } },
        [91697] = { questID = 91697, name = "Meet the Elders", minLevel = 54, questLevel = 57, zoneMapID = 2482, starters = { locElder }, finishers = { locElder } },
        [93826] = { questID = 93826, name = "Deal Dread to Deadwood", minLevel = 54, questLevel = 57, zoneMapID = 2482, prereqAll = { 91697 }, starters = { locElder }, finishers = { locElder }, objectives = { { index = 1, kind = "kill", locations = { locBalStatic } } } },
        [93952] = gArea.quests[93952],
    })
    qapi.GetActiveQuests = function()
        return {
            [92064] = { questID = 92064, isComplete = true, objectives = {} },
            [91697] = { questID = 91697, isComplete = true, objectives = {} },
            [93952] = { questID = 93952, isComplete = false, objectives = { { numFulfilled = 0, numRequired = 9, text = "0/9 Deadwood Den Guardian slain", finished = false } } },
        }
    end
    local snapTurnin = {
        flavor = "forever", level = 56, faction = "Alliance", position = posEnteredBal,
        questLogCap = 40, questLogCount = 25, freeLogSlots = 15,
        activeQuests = qapi:GetActiveQuests(),
        completedQuests = {}, reputations = {},
    }
    -- Case A: Unrelated Tree Free turn-in becomes cyan '?' corridor while farming Balance Through Strength
    eb._lastAreaSwitchAt = nil
    local planCaseA = {
        mode = "auto", preset = "leveling", graph = gTurninCorr,
        orderedNodes = { gTurninCorr.nodes["turnin:92064"], gTurninCorr.nodes["obj:93952:1"] },
    }
    CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes = planCaseA, snapTurnin, nil
    assertEq(eb:SyncLiveAreaOverlap(posEnteredBal), true, "Entering Balance Through Strength must switch ahead of unrelated Tree Free turn-in")
    assertEq(planCaseA.orderedNodes[1].id, "obj:93952:1")
    local mtpTurnin = td:FindMediumTermPickup(planCaseA, snapTurnin)
    assertTrue(mtpTurnin ~= nil and mtpTurnin.questID == 92064 and mtpTurnin.kind == "turnin" and mtpTurnin.badge == "?",
        "FindMediumTermPickup must surface ready turn-in as '?' corridor goal")
    assertTrue(arrowTarget102 ~= nil and tostring(arrowTarget102.subtitle):find("On way to ?: Tree Free", 1, true) ~= nil,
        "Crazy Arrow must display 'On way to ?: Tree Free' for turn-in corridor")
    local det102 = td:BuildTrackerObjectiveDetails(planCaseA.orderedNodes[1], planCaseA, snapTurnin, nil, false, mtpTurnin)
    assertTrue(type(det102) == "string" and det102:find("On way to ?", 1, true) ~= nil and det102:find("Tree Free", 1, true) ~= nil,
        "TrackerDock must display 'On way to ?: Tree Free' for turn-in corridor")
    assertTrue(ml.overlayMarker ~= nil and ml.overlayMarker.badge == "?" and ml.overlayMarker.ringOnly == true
        and tostring(ml.overlayMarker.title):find("Next Turn-in: Tree Free", 1, true) ~= nil,
        "MapLines overlay marker must show '?' hollow ring and 'Next Turn-in: Tree Free'")

    -- Case B: Turn-in 91697 unlocks co-located overlapping Deal Dread to Deadwood (93826) -> stay on '?' turn-in first!
    eb._lastAreaSwitchAt = nil
    local planCaseB = {
        mode = "auto", preset = "leveling", graph = gTurninCorr,
        orderedNodes = { gTurninCorr.nodes["turnin:91697"], gTurninCorr.nodes["obj:93952:1"] },
    }
    CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes = planCaseB, snapTurnin, nil
    assertEq(eb:SyncLiveAreaOverlap(posEnteredBal), false,
        "Turn-in unlocking co-located overlapping follow-up must NOT be preempted by area mobs")
    assertEq(planCaseB.orderedNodes[1].id, "turnin:91697")

    ml:Clear()
    ml.worldPool, ml.worldOverlayPool, ml.minimapPool, ml.minimapOverlayPool = {}, {}, {}, {}
    ml.worldMarker, ml.worldOverlayMarker, ml.minimapMarker, ml.minimapOverlayMarker = nil, nil, nil, nil
    ml.worldLineFrame, ml.minimapLineFrame = nil, nil
    ml.isTravelPhase = savedIsTravel102
    eb._lastAreaSwitchAt = savedSwitchAt102
    guid._questieMapOverride = savedQMapOv102
    guid:InvalidateCache()
    _G.WorldMapFrame, _G.Minimap, _G.CreateFrame = savedWM102, savedMM102, savedCF102
    cap.GetPosition, arr.SetTarget, arr.Clear = savedPos102, savedArrSet102, savedArrClear102
    tp.RequestPath, tp.RequestOverlayPath, eb.MarkDirty = savedTPReq102, savedTPOver102, savedMark102
    qapi.GetActiveQuests, qapi.SuperTrackQuest = savedGetAct102, savedSuper102
    qapi.GetNumQuestWatches, qapi.GetQuestWatchIDs, qapi.TrackQuest, qapi.UntrackQuest = savedNumW102, savedWatchIDs102, savedTrack102, savedUntrack102
    _G.C_SuperTrack = savedSuperApi102
    if CR.Config and CR.Config.charDb then CR.Config.charDb.manualPinnedQuestID = savedPin102 end
    CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes = nil, nil, nil
end

do
    print("[Test 103] Partial-quest WSPT marginal-ROI pricing and Barkskin Breakout (91698) prerequisite fix")

    local CR = _G.ChronoRoute
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local cm = assert(CR.Solver.CostModel, "CostModel required")
    local scoring = assert(CR.Solver.Scoring, "Scoring required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")

    -- Part 1: LiveCollapse + SpatialCluster + Macro Scoring + Micro EvaluateMicroNode + Full RouteSolver for partial quests
    oracle:ClearCache(false, false)
    local pMid = { uiMapID = 2482, instanceID = 1, x = 50.0, y = 70.0, mapX = 50.0, mapY = 70.0, coordSpace = "map" }
    -- 18s east (~200 yds => ~5.04 map pct at ~40 yds/pct): (55.0, 70.0)
    -- 32s west (~360 yds => ~9.00 map pct at ~40 yds/pct): (41.0, 70.0)
    local locEastFresh = { uiMapID = 2482, instanceID = 1, x = 55.0, y = 70.0, mapX = 55.0, mapY = 70.0, coordSpace = "map" }
    local locWestPartial = { uiMapID = 2482, instanceID = 1, x = 41.0, y = 70.0, mapX = 41.0, mapY = 70.0, coordSpace = "map" }
    local locTurn = { uiMapID = 2482, instanceID = 1, x = 50.0, y = 85.0, mapX = 50.0, mapY = 85.0, coordSpace = "map" }

    local gPart = qg:New():BuildFromRecords({
        [7001] = {
            questID = 7001, name = "Untouched East", minLevel = 54, questLevel = 56, zoneMapID = 2482, rewardXP = 6000,
            starters = { locTurn }, finishers = { locTurn },
            objectives = { { index = 1, kind = "kill", locations = { locEastFresh }, estimatedWorkSeconds = 60 } },
        },
        [7002] = {
            questID = 7002, name = "Nearly Done West", minLevel = 54, questLevel = 56, zoneMapID = 2482, rewardXP = 6000,
            starters = { locTurn }, finishers = { locTurn },
            objectives = { { index = 1, kind = "kill", locations = { locWestPartial }, estimatedWorkSeconds = 60 } },
        },
    })

    local snapNearly = {
        flavor = "forever", level = 56, faction = "Alliance", position = pMid,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [7001] = { questID = 7001, isComplete = false, objectives = { { numFulfilled = 0, numRequired = 12, finished = false } } },
            [7002] = { questID = 7002, isComplete = false, objectives = { { numFulfilled = 11, numRequired = 12, finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colNearly = lc:Collapse(gPart, snapNearly, {})
    local stFresh = colNearly.nodeStates["obj:7001:1"]
    local stPart  = colNearly.nodeStates["obj:7002:1"]
    assertEq(stFresh.progress, 0, "Untouched 0/12 objective must have 0 progress")
    assertEq(stFresh.remainingWorkSeconds, 60, "Untouched 0/12 objective must retain full 60s work")
    assertTrue(math.abs(stPart.progress - (11 / 12)) < 1e-4, "Partial 11/12 objective must record ~0.9167 progress")
    assertTrue(stPart.remainingWorkSeconds <= 5.5, "Partial 11/12 remainingWorkSeconds must shrink to ~5s (got " .. tostring(stPart.remainingWorkSeconds) .. ")")
    assertTrue(colNearly.questProgress and colNearly.questProgress[7002] and math.abs(colNearly.questProgress[7002].fraction - (11 / 12)) < 1e-4,
        "Collapsed questProgress must track active partial quest fraction")

    -- Macro scoring: equidistant clusters with identical rewardXP -> 11/12 cluster scores higher
    local cluEqFresh = {
        id = "cFresh", kind = "area", uiMapID = 2482, instanceID = 1, x = 58, y = 70, coordSpace = "map",
        estimatedWorkSeconds = 60, progressApplied = true,
        nodes = { gPart.nodes["obj:7001:1"] }, quests = { [7001] = gPart.quests[7001] },
    }
    local cluEqPart = {
        id = "cPart", kind = "area", uiMapID = 2482, instanceID = 1, x = 58, y = 70, coordSpace = "map",
        estimatedWorkSeconds = 5, progressApplied = true,
        nodes = { gPart.nodes["obj:7002:1"] }, quests = { [7002] = gPart.quests[7002] },
    }
    local sFresh = scoring:ScoreCluster(cluEqFresh, pMid, snapNearly, { mode = "auto", autoPreset = "leveling" }, oracle, colNearly)
    local sPart  = scoring:ScoreCluster(cluEqPart,  pMid, snapNearly, { mode = "auto", autoPreset = "leveling" }, oracle, colNearly)
    assertTrue(sPart > sFresh,
        "Macro Scoring must rank nearly-completed 11/12 cluster strictly higher than 0/12 cluster (" .. tostring(sPart) .. " vs " .. tostring(sFresh) .. ")")

    -- Micro cost: 0/12 has zero partialBonus; 11/12 receives strong partial credit (<= -35s)
    local costFresh = cm:EvaluateMicroNode(gPart.nodes["obj:7001:1"], 20, colNearly, snapNearly, { mode = "auto", autoPreset = "leveling" }, 30)
    local costPart  = cm:EvaluateMicroNode(gPart.nodes["obj:7002:1"], 20, colNearly, snapNearly, { mode = "auto", autoPreset = "leveling" }, 30)
    assertEq(costFresh, 20, "0/12 untouched quest must receive 0 partialBonus")
    assertTrue(costPart <= -20, "11/12 partial quest at 20s travel must get strong credit (cost=" .. tostring(costPart) .. ")")

    -- Full RouteSolver: 11/12 quest 32s west beats closer 0/12 quest 18s east
    local cluNearly = sc:Build(colNearly, false)
    local jobNearly = rs:CreateSolveJob(colNearly, cluNearly, snapNearly, { mode = "auto", autoPreset = "leveling" }, oracle)
    for _ = 1, 200 do
        if jobNearly.status ~= "running" then break end
        jobNearly:Step()
    end
    assertTrue(jobNearly.plan and jobNearly.plan.orderedNodes and jobNearly.plan.orderedNodes[1].id == "obj:7002:1",
        "RouteSolver must go back and finish 11/12 partial quest 7002 ahead of untouched 0/12 quest 7001")

    -- Anti-sunk-cost check: at 1/12 (32s west), closer 0/12 quest (18s east) STILL stays first
    local snapSunk = {
        flavor = "forever", level = 56, faction = "Alliance", position = pMid,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {
            [7001] = { questID = 7001, isComplete = false, objectives = { { numFulfilled = 0, numRequired = 12, finished = false } } },
            [7002] = { questID = 7002, isComplete = false, objectives = { { numFulfilled = 1, numRequired = 12, finished = false } } },
        },
        completedQuests = {}, reputations = {},
    }
    local colSunk = lc:Collapse(gPart, snapSunk, {})
    local cluSunk = sc:Build(colSunk, false)
    local jobSunk = rs:CreateSolveJob(colSunk, cluSunk, snapSunk, { mode = "auto", autoPreset = "leveling" }, oracle)
    for _ = 1, 200 do
        if jobSunk.status ~= "running" then break end
        jobSunk:Step()
    end
    assertEq(jobSunk.plan.orderedNodes[1].id, "obj:7001:1",
        "No sunk-cost fallacy: 1/12 quest far away must NOT preempt closer 0/12 quest")

    -- Part 2: Barkskin Breakout (91698) prerequisite (Balance Through Strength 93952)
    local recBark = pbg:GetQuestRecord(91698, "forever")
    assertTrue(recBark ~= nil, "Barkskin Breakout (91698) must exist in Forever dataset")
    local hasPre93952 = false
    for _, pID in ipairs(recBark.prereqAny or {}) do
        if pID == 93952 then hasPre93952 = true; break end
    end
    assertTrue(hasPre93952, "Barkskin Breakout (91698) must require Balance Through Strength (93952)")
    local unlocks93952 = pbg:GetUnlocksIndex("forever")[93952] or {}
    local links91698 = false
    for _, cID in ipairs(unlocks93952) do
        if cID == 91698 then links91698 = true; break end
    end
    assertTrue(links91698, "Balance Through Strength (93952) unlock index must include Barkskin Breakout (91698)")

    local recBal = pbg:GetQuestRecord(93952, "forever")
    local gBark = qg:New():BuildFromRecords({ [93952] = recBal, [91698] = recBark })
    local colLocked = lc:Collapse(gBark, {
        flavor = "forever", level = 56, faction = "Alliance", position = locTurn,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = { [93952] = { questID = 93952, isComplete = false } },
        completedQuests = {}, reputations = {},
    }, {})
    assertEq(colLocked.nodeStates["pickup:91698"].status, "locked",
        "Barkskin Breakout (91698) must be locked while Balance Through Strength (93952) is incomplete")

    local colUnlocked = lc:Collapse(gBark, {
        flavor = "forever", level = 56, faction = "Alliance", position = locTurn,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {},
        completedQuests = { [93952] = true }, reputations = {},
    }, {})
    assertEq(colUnlocked.nodeStates["pickup:91698"].status, "ready",
        "Barkskin Breakout (91698) must unlock as ready once Balance Through Strength (93952) is completed")
end

do
    print("[Test 104] Barkskin Burrow (2747) rep/prereq gates, Questie runtime verifier, pin suppression & active-kill promotion")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local eb = assert(CR.EventBus, "EventBus required")
    local cfg = assert(CR.Config, "Config required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")

    -- Part 1: Barkskin Burrow (2747) rep + prereq gates across the 8 village quests (incl. Deeproar Down 95107 & Burrow Beetles 93834)
    local recDeeproar = pbg:GetQuestRecord(95107, "forever")
    local recBeetles  = pbg:GetQuestRecord(93834, "forever")
    assertTrue(recDeeproar ~= nil and recDeeproar.minRep ~= nil, "Deeproar Down (95107) must have minRep gate")
    assertEq(recDeeproar.minRep.factionID, 2747, "Deeproar Down minRep must gate on Barkskin Burrow (2747)")
    assertEq(recDeeproar.minRep.standing, 0, "Deeproar Down minRep must require Neutral (0)")
    assertTrue(recBeetles ~= nil and recBeetles.minRep ~= nil and recBeetles.minRep.factionID == 2747,
        "Burrow Beetles (93834) must also gate on Barkskin Burrow (2747)")

    local recBal = pbg:GetQuestRecord(93952, "forever")
    local recOtherHub = pbg:GetQuestRecord(93832, "forever")
    local gBurrow = qg:New():BuildFromRecords({
        [93952] = recBal,
        [95107] = recDeeproar,
        [93834] = recBeetles,
        [93832] = recOtherHub,
    })
    local posHyjal = { uiMapID = 2482, instanceID = 1, x = 21.77, y = 78.98, mapX = 21.77, mapY = 78.98, coordSpace = "map" }

    -- Undiscovered (reputations={}) -> defaults to -36000 for 2747, AND 93952 incomplete -> locked
    local colUndisc = lc:Collapse(gBurrow, {
        flavor = "forever", level = 56, faction = "Alliance", position = posHyjal,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = { [93952] = { questID = 93952, isComplete = false } },
        completedQuests = {}, reputations = {},
    }, {})
    assertEq(colUndisc.nodeStates["pickup:95107"].status, "locked", "Deeproar Down must be locked with undiscovered Barkskin Burrow rep")
    assertEq(colUndisc.nodeStates["pickup:93834"].status, "locked", "Burrow Beetles must be locked with undiscovered Barkskin Burrow rep")

    -- 93952 completed, but rep still Unfriendly (-500) -> locked by min_rep:2747
    local colUnfriendly = lc:Collapse(gBurrow, {
        flavor = "forever", level = 56, faction = "Alliance", position = posHyjal,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = -500 },
    }, {})
    assertEq(colUnfriendly.nodeStates["pickup:95107"].status, "locked")
    assertEq(colUnfriendly.nodeStates["pickup:95107"].reason, "min_rep:2747",
        "Deeproar Down with 93952 done but -500 rep must lock with min_rep:2747")

    -- 93952 completed + Neutral (>= 0) -> unlocked as ready
    local colNeutral = lc:Collapse(gBurrow, {
        flavor = "forever", level = 56, faction = "Alliance", position = posHyjal,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = 0 },
    }, {})
    assertEq(colNeutral.nodeStates["pickup:95107"].status, "ready", "Deeproar Down must unlock once 93952 complete & rep >= 0")
    assertEq(colNeutral.nodeStates["pickup:93834"].status, "ready", "Burrow Beetles must unlock once 93952 complete & rep >= 0")

    -- UPDATE_FACTION with Barkskin Burrow (2747) change triggers MarkDirty, while Stormwind (72) still does not
    local savedCF104, savedEbFrame104 = _G.CreateFrame, eb.frame
    _G.CreateFrame = function()
        local f = { _scripts = {} }
        function f:RegisterEvent() end
        function f:SetScript(ev, fn) self._scripts[ev] = fn end
        function f:GetScript(ev) return self._scripts[ev] end
        return f
    end
    if not eb.frame then eb:EnsureEventFrame() end
    local onEvent104 = eb.frame and eb.frame.GetScript and eb.frame:GetScript("OnEvent")
    assertTrue(type(onEvent104) == "function", "EventBus frame OnEvent script required")
    local savedPlan104, savedSnap104 = CR.currentPlan, CR.lastSnapshot
    local savedGetReps104, savedMark104 = cap.GetReputations, eb.MarkDirty
    local savedCachedReps104 = cap._cachedReps
    local dirtyLog104 = {}
    CR.currentPlan = { mode = "auto", graph = gBurrow, orderedNodes = { gBurrow.nodes["pickup:95107"] } }
    eb.MarkDirty = function(_, r) dirtyLog104[#dirtyLog104 + 1] = r end
    cap._cachedReps = { [576] = 0, [2747] = -500, [72] = 5000 }
    cap.GetReputations = function(self) self._cachedReps = { [576] = 0, [2747] = 0, [72] = 5000 }; return self._cachedReps end
    onEvent104(eb.frame, "UPDATE_FACTION")
    assertTrue(#dirtyLog104 == 1 and dirtyLog104[1] == "UPDATE_FACTION",
        "UPDATE_FACTION when Barkskin Burrow (2747) changes must trigger MarkDirty")
    cap._cachedReps = { [576] = 0, [2747] = 0, [72] = 5000 }
    cap.GetReputations = function(self) self._cachedReps = { [576] = 0, [2747] = 0, [72] = 5250 }; return self._cachedReps end
    onEvent104(eb.frame, "UPDATE_FACTION")
    assertEq(#dirtyLog104, 1, "UPDATE_FACTION with unchanged 576/2747 and only Stormwind change must remain ignored")
    cap.GetReputations, cap._cachedReps = savedGetReps104, savedCachedReps104

    -- Part 2: Empirical NPC verification (GOSSIP_SHOW / QUEST_DETAIL menu safety / 40-log cap safety) + Questie pin suppression + telemetry
    cfg:Init()
    cfg:ResetIneligibleQuests()
    local recMap104 = cfg:GetRecordedIneligibleQuests()
    local savedNpcRec93832 = recMap104[93832]
    local savedNpcRec95107 = recMap104[95107]
    recMap104[93832] = nil
    recMap104[95107] = nil

    local mockHidden104, mockRuntime104 = {}, {}
    local unloadedCalls104, unsuppressedCalls104 = {}, {}
    local mockQuestieMap104 = {
        questIdFrames = {
            [93832] = { ["QFrame_93832"] = { data = { Type = "available" } } },
            [95107] = { ["QFrame_95107"] = { data = { Type = "available" } } },
        },
        UnloadQuestFrames = function(self, qid)
            unloadedCalls104[qid] = true
            self.questIdFrames[qid] = nil
        end,
    }
    local mockQuestieCorrections104 = {
        hiddenQuests = mockHidden104,
        runtimeHiddenQuests = mockRuntime104,
        SuppressRuntimeQuest = function(qid, reason)
            if mockHidden104[qid] == true and not mockRuntime104[qid] then return false end
            mockHidden104[qid] = true
            mockRuntime104[qid] = reason
            mockQuestieMap104:UnloadQuestFrames(qid)
            return true
        end,
        UnsuppressRuntimeQuest = function(qid)
            if mockRuntime104[qid] == nil then return false end
            mockRuntime104[qid] = nil
            mockHidden104[qid] = nil
            unsuppressedCalls104[qid] = true
            return true
        end,
    }
    local savedQLoader104 = _G.QuestieLoader
    local savedUG104, savedCGI104, savedGQI104, savedGTT104, savedGT104 =
        _G.UnitGUID, _G.C_GossipInfo, _G.GetQuestID, _G.GetTitleText, _G.GetTime
    local savedGetAct104, savedMaxCap104 = qapi.GetActiveQuests, qapi.GetMaxQuestLogCap

    _G.QuestieLoader = {
        ImportModule = function(_, name)
            if name == "QuestieCorrections" then return mockQuestieCorrections104 end
            if name == "QuestieMap" then return mockQuestieMap104 end
            return {}
        end,
    }
    local curTime104 = 1000
    _G.GetTime = function() return curTime104 end
    _G.UnitGUID = function(unit)
        if unit == "npc" then return "Creature-0-0-0-0-256627-000001" end
        return nil
    end
    _G.C_GossipInfo = {
        GetAvailableQuests = function()
            return { { questID = 93832, title = "Shatter the Stonewatchers" } }
        end,
    }
    local testActive104 = {}
    qapi.GetActiveQuests = function() return testActive104 end
    qapi.GetMaxQuestLogCap = function() return 40 end

    CR.lastSnapshot = {
        flavor = "forever", level = 56, raceFile = "NightElf", classFile = "DRUID", faction = "Alliance",
        position = posHyjal, questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = testActive104, completedQuests = { [93952] = true }, reputations = { [2747] = 0 },
    }
    CR.currentPlan = { mode = "auto", graph = gBurrow, orderedNodes = { gBurrow.nodes["pickup:93832"], gBurrow.nodes["pickup:95107"] } }
    eb._lastCollapsed = colNeutral
    eb._lastNpcMenuNpcID, eb._lastNpcMenuAt, eb._lastTurnedInQuestID = nil, nil, nil

    -- NPC 256627 offers 93832 but NOT 95107 -> suppress 95107 immediately, record telemetry, keep 93832 untouched
    local sup1, unsup1 = eb:VerifyNpcQuestEligibility("GOSSIP_SHOW")
    assertEq(sup1, 1, "GOSSIP_SHOW on NPC 256627 missing 95107 must suppress 1 quest")
    assertEq(unsup1, 0)
    assertTrue(cfg:GetCharIneligibleQuests()[95107] ~= nil, "charDb.ineligibleQuests must record 95107")
    assertEq(cfg:GetCharIneligibleQuests()[93832], nil, "Offered quest 93832 must NOT be suppressed")
    assertTrue(mockHidden104[95107] == true and unloadedCalls104[95107] == true,
        "QuestieCorrections.SuppressRuntimeQuest and QuestieMap:UnloadQuestFrames must hide 95107 pin")
    assertTrue(recMap104[95107] ~= nil and recMap104[95107].npcID == 256627 and recMap104[95107].reps and recMap104[95107].reps[2747] == 0,
        "ChronoRouteDB.recordedIneligibleQuests must store npcID & tracked reps telemetry")

    -- LiveCollapse must lock 95107 as verified_ineligible while charDb suppression active
    local colVerified = lc:Collapse(gBurrow, CR.lastSnapshot, {})
    assertEq(colVerified.nodeStates["pickup:95107"].status, "locked")
    assertEq(colVerified.nodeStates["pickup:95107"].reason, "verified_ineligible:npc_not_offered")

    -- Menu-drilldown safety: QUEST_DETAIL 2s after GOSSIP_SHOW for same NPC must NOT suppress 93832 when viewing 95107 or vice versa
    curTime104 = 1002
    _G.GetQuestID = function() return 95107 end
    _G.GetTitleText = function() return "Deeproar Down" end
    onEvent104(eb.frame, "QUEST_DETAIL")
    assertEq(cfg:GetCharIneligibleQuests()[93832], nil, "QUEST_DETAIL menu drilldown must NOT suppress sibling quest 93832")

    -- Full quest log (40/40) safety: missing quests at an NPC must NEVER be suppressed when log is full
    cfg:ResetIneligibleQuests()
    mockHidden104[95107], mockRuntime104[95107], unloadedCalls104[95107] = nil, nil, nil
    for i = 1, 40 do testActive104[80000 + i] = { questID = 80000 + i, isComplete = false } end
    local supFull = eb:VerifyNpcQuestEligibility("GOSSIP_SHOW")
    assertEq(supFull, 0, "Full quest log (40/40) must NEVER suppress missing NPC quests")
    assertEq(cfg:GetCharIneligibleQuests()[95107], nil)
    testActive104 = {}
    qapi.GetActiveQuests = function() return testActive104 end
    CR.lastSnapshot.activeQuests = testActive104

    -- Part 3: Revalidation on QUEST_TURNED_IN + inferredUnlock recording on QUEST_ACCEPTED
    curTime104 = 1010
    recMap104[95107] = nil
    eb:VerifyNpcQuestEligibility("GOSSIP_SHOW")
    assertTrue(cfg:GetCharIneligibleQuests()[95107] ~= nil, "95107 re-suppressed cleanly before turn-in test")
    onEvent104(eb.frame, "QUEST_TURNED_IN", 93952)
    assertEq(cfg:GetCharIneligibleQuests()[95107], nil, "QUEST_TURNED_IN in zone 2482 must revalidate & clear suppressed 95107")
    assertEq(unsuppressedCalls104[95107], true, "QUEST_TURNED_IN revalidation must call Questie UnsuppressRuntimeQuest")
    onEvent104(eb.frame, "QUEST_ACCEPTED", 1, 95107)
    assertTrue(recMap104[95107] and recMap104[95107].inferredUnlock and recMap104[95107].inferredUnlock.afterQuestID == 93952,
        "QUEST_ACCEPTED after turn-in must record inferredUnlock.afterQuestID = 93952")

    -- Part 4: Proactive SyncQuestieEligibilitySuppressions suppresses Questie mismatched 'available' pin without locking charDb, then restores when ready
    cfg:ResetIneligibleQuests()
    recMap104[95107] = nil
    mockHidden104[95107], mockRuntime104[95107], unloadedCalls104[95107], unsuppressedCalls104[95107] = nil, nil, nil, nil
    mockQuestieMap104.questIdFrames[95107] = { ["QFrame_95107"] = { data = { Type = "available" } } }
    local supSync, _ = eb:SyncQuestieEligibilitySuppressions(colUnfriendly, {
        level = 56, raceFile = "NightElf", classFile = "DRUID", faction = "Alliance",
        position = posHyjal, reputations = { [2747] = -500 },
    })
    assertTrue(supSync >= 1 and mockHidden104[95107] == true,
        "SyncQuestieEligibilitySuppressions must hide Questie 'available' pin locked by min_rep:2747")
    assertEq(cfg:GetCharIneligibleQuests()[95107], nil,
        "Static/rep Questie mismatch must NOT lock charDb.ineligibleQuests (so rep gain restores it)")
    assertTrue(recMap104[95107] and recMap104[95107].reason == "questie_mismatch:min_rep:2747",
        "Proactive mismatch suppression must record questie_mismatch telemetry")
    local _, unsupSync = eb:SyncQuestieEligibilitySuppressions(colNeutral, CR.lastSnapshot)
    assertTrue(unsupSync >= 1 and unsuppressedCalls104[95107] == true and mockHidden104[95107] == nil,
        "SyncQuestieEligibilitySuppressions must auto-unsuppress 95107 once LiveCollapse marks it ready")

    -- Restore globals for Part 5
    _G.QuestieLoader = savedQLoader104
    _G.UnitGUID, _G.C_GossipInfo, _G.GetQuestID, _G.GetTitleText, _G.GetTime =
        savedUG104, savedCGI104, savedGQI104, savedGTT104, savedGT104
    qapi.GetActiveQuests, qapi.GetMaxQuestLogCap = savedGetAct104, savedMaxCap104

    -- Part 5: Active-kill promotion (Balance Through Strength 6/9 -> 7/9 promotes ahead of distant unrelated Burrow Beetles pickup)
    local posField = { uiMapID = 2482, instanceID = 1, x = 37.0, y = 71.1, mapX = 37.0, mapY = 71.1, coordSpace = "map" }
    local locGuardians = { uiMapID = 2482, instanceID = 1, x = 34.0, y = 71.5, mapX = 34.0, mapY = 71.5, coordSpace = "map" }
    local gKill104 = qg:New():BuildFromRecords({
        [93952] = {
            questID = 93952, name = "Balance Through Strength", minLevel = 54, questLevel = 57, zoneMapID = 2482,
            starters = { { uiMapID = 2482, instanceID = 1, x = 20.56, y = 71.73, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 20.56, y = 71.73, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { locGuardians }, estimatedWorkSeconds = 45 } },
        },
        [99888] = {
            questID = 99888, name = "Unrelated Far Pickup", minLevel = 54, questLevel = 57, zoneMapID = 2482,
            starters = { { uiMapID = 2482, instanceID = 1, x = 21.08, y = 78.51, mapX = 21.08, mapY = 78.51, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 21.08, y = 78.51, mapX = 21.08, mapY = 78.51, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 2482, instanceID = 1, x = 15.0, y = 15.0, coordSpace = "map" } } } },
        },
    })
    local savedPos104, savedDispatch104, savedGetActKill104 = cap.GetPosition, eb.DispatchPlan, qapi.GetActiveQuests
    cap.GetPosition = function() return posField end
    local dispatches104 = 0
    eb.DispatchPlan = function(_, p) dispatches104 = dispatches104 + 1 end
    CR.lastSnapshot = {
        flavor = "forever", level = 56, faction = "Alliance", position = posField,
        questLogCap = 40, questLogCount = 25, freeLogSlots = 15,
        activeQuests = {
            [93952] = { questID = 93952, isComplete = false, objectives = { { numFulfilled = 6, numRequired = 9, finished = false, text = "6/9 Deadwood Den Guardian slain" } } },
        },
        completedQuests = {},
    }
    CR.currentPlan = {
        mode = "auto", preset = "leveling", graph = gKill104,
        orderedNodes = { gKill104.nodes["pickup:99888"], gKill104.nodes["obj:93952:1"] },
    }
    qapi.GetActiveQuests = function()
        return {
            [93952] = { questID = 93952, isComplete = false, objectives = { { numFulfilled = 7, numRequired = 9, finished = false, text = "7/9 Deadwood Den Guardian slain" } } },
        }
    end
    local resKill104 = eb:HandleQuestProgressUpdate("QUEST_WATCH_UPDATE")
    assertEq(resKill104, "objective_progress_promoted",
        "Kill progress (6/9 -> 7/9) while Step #1 is distant unrelated pickup must promote active quest")
    assertEq(CR.currentPlan.orderedNodes[1].id, "obj:93952:1",
        "Balance Through Strength objective must become Step #1 after kill progress promotion")
    assertEq(dispatches104, 1, "Active-kill promotion must immediately DispatchPlan")

    -- Restore remaining test state
    cap.GetPosition, eb.DispatchPlan, qapi.GetActiveQuests = savedPos104, savedDispatch104, savedGetActKill104
    eb.MarkDirty, _G.CreateFrame, eb.frame = savedMark104, savedCF104, savedEbFrame104
    CR.currentPlan, CR.lastSnapshot, eb._lastCollapsed = savedPlan104, savedSnap104, nil
    cfg:ResetIneligibleQuests()
    recMap104[93832] = savedNpcRec93832
    recMap104[95107] = savedNpcRec95107
end

do
    print("[Test 105] Minimap golden shading Z-order behind pins/player and Beads for Brerufa (93925) direct-turnin fix")

    local CR = _G.ChronoRoute
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")

    -- Part 1: Minimap fill textures sit directly on Minimap in BORDER sublevel -8, and minimapLineFrame sits at mmLevel+1
    local savedMM105, savedCF105, savedMMLF105 = _G.Minimap, _G.CreateFrame, ml.minimapLineFrame
    local savedMP105, savedMAP105, savedMFP105 = ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool
    local mmTexCalls105 = {}
    local function MakeMMObj105(initLevel, initStrata)
        local o = { _level = initLevel or 2, _strata = initStrata or "LOW", _shown = true, _alpha = 1 }
        function o:IsShown() return self._shown end
        function o:Show() self._shown = true end
        function o:Hide() self._shown = false end
        function o:GetWidth() return 140 end
        function o:GetHeight() return 140 end
        function o:GetZoom() return 0 end
        function o:GetFrameLevel() return self._level end
        function o:SetFrameLevel(l) self._level = l end
        function o:GetFrameStrata() return self._strata end
        function o:SetFrameStrata(s) self._strata = s end
        function o:EnableMouse() end
        function o:SetAllPoints() end
        function o:ClearAllPoints() end
        function o:SetPoint() end
        function o:SetParent() end
        function o:GetParent() return nil end
        function o:SetSize() end
        function o:SetTexture() end
        function o:SetThickness() end
        function o:SetSnapToPixelGrid() end
        function o:SetTexelSnappingBias() end
        function o:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
        function o:SetVertexColor(r, g, b, a) self._color = { r, g, b, a } end
        function o:CreateTexture(name, layer, _, subLevel)
            local t = MakeMMObj105()
            t._parent = self
            t._layer = layer
            t._subLevel = subLevel
            if self._isMinimapRoot then
                mmTexCalls105[#mmTexCalls105 + 1] = t
            end
            return t
        end
        function o:CreateLine() return MakeMMObj105() end
        return o
    end
    local mockMM105 = MakeMMObj105(2, "LOW")
    mockMM105._isMinimapRoot = true
    _G.Minimap = mockMM105
    _G.CreateFrame = function() return MakeMMObj105(2, "LOW") end
    ml.minimapLineFrame = nil
    ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool = {}, {}, {}

    local mc105 = ml:EnsureMinimapLineFrame(mockMM105)
    assertEq(mc105:GetFrameLevel(), 3, "minimapLineFrame must sit at mmLevel + 1 (below Questie pins & minimap badges)")
    assertEq(mc105:GetFrameStrata(), "LOW", "minimapLineFrame must match Minimap strata")

    ml:PrewarmPools({ worldLines = 0, minimapLines = 2, minimapAreas = 2, minimapFills = 4 })
    assertEq(#ml.minimapFillPool, 4, "PrewarmPools must allocate requested 4 minimap fill textures")
    assertEq(#mmTexCalls105, 4, "minimapFillPool textures must be created directly on Minimap, not minimapLineFrame")
    assertEq(mmTexCalls105[1]._parent, mockMM105, "Fill texture parent must be Minimap")
    assertEq(mmTexCalls105[1]._layer, "BORDER", "Minimap fill texture drawLayer must be BORDER (behind markers/player/borders)")
    assertEq(mmTexCalls105[1]._subLevel, -8, "Minimap fill texture subLevel must be -8")
    assertTrue(mmTexCalls105[1]._color and mmTexCalls105[1]._color[4] <= 0.17,
        "Minimap primary gold fill alpha must be subtle (<= 0.17)")

    _G.Minimap, _G.CreateFrame, ml.minimapLineFrame = savedMM105, savedCF105, savedMMLF105
    ml.minimapPool, ml.minimapAreaPool, ml.minimapFillPool = savedMP105, savedMAP105, savedMFP105

    -- Part 2: Beads for Brerufa (93925) -> Deadwood Tribal Beads (263439 x8), 5 mob locations, golden area & (7/8) -> (8/8) transition
    local guid105 = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local td105 = assert(CR.UI.TrackerDock, "TrackerDock required")
    local recBeads = pbg:GetQuestRecord(93925, "forever")
    assertTrue(recBeads ~= nil, "Beads for Brerufa (93925) must exist in Forever dataset")
    assertEq(recBeads.isDirectTurnin, true, "Beads for Brerufa (93925) must be marked isDirectTurnin")
    assertTrue(recBeads.objectives and recBeads.objectives[1] and recBeads.objectives[1].itemID == 263439,
        "Beads for Brerufa (93925) objective must require item 263439 (Deadwood Tribal Beads)")
    assertEq(recBeads.objectives[1].itemCount, 8, "Beads for Brerufa must require 8 beads")
    assertEq(#(recBeads.objectives[1].locations or {}), 5, "Beads for Brerufa must include all 5 Hyjal Deadwood dropper NPCs")
    assertEq(recBeads.zoneMapID, 2482, "Beads for Brerufa must resolve zoneMapID=2482 (Mount Hyjal)")

    local recBal105 = pbg:GetQuestRecord(93952, "forever")
    local recHub105 = pbg:GetQuestRecord(95107, "forever") -- rep-gated by Barkskin Burrow 2747
    local gBeads = qg:New():BuildFromRecords({ [93952] = recBal105, [93925] = recBeads, [95107] = recHub105 })
    local pos105 = { uiMapID = 2482, instanceID = 1, x = 20.56, y = 71.73, coordSpace = "map" }

    -- Unfriendly (2747 = -500) + 7/8 beads: pickup skipped, obj:93925:1 ready (farm 1 more), turnin pending
    local snapSeven = {
        flavor = "forever", level = 56, faction = "Alliance", position = pos105,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = -500 }, bagItems = { [263439] = 7 },
    }
    local colSevenBeads = lc:Collapse(gBeads, snapSeven, {})
    assertEq(colSevenBeads.nodeStates["pickup:93925"].status, "done", "Direct turn-in pickup:93925 must be skipped")
    assertEq(colSevenBeads.nodeStates["obj:93925:1"].status, "ready", "At 7/8 beads and gated Barkskin Burrow, farming beads must remain ready")
    assertTrue(math.abs((colSevenBeads.nodeStates["obj:93925:1"].progress or 0) - (7 / 8)) < 1e-4,
        "At 7/8 beads, obj:93925:1 progress must be 7/8")
    assertEq(colSevenBeads.nodeStates["turnin:93925"].status, "pending", "At 7/8 beads, turnin:93925 must stay pending (not turn-in)")

    -- Golden mob area polygon, minimal Crazy Arrow, and (7/8) + "For: Beads for Brerufa" in ChronoRoute tab
    local objNodeBeads = gBeads.nodes["obj:93925:1"]
    local planSeven = { mode = "auto", preset = "leveling", graph = gBeads, collapsed = colSevenBeads, orderedNodes = { objNodeBeads, gBeads.nodes["turnin:93925"] } }
    local areasSeven = guid105:BuildObjectiveAreas(objNodeBeads, planSeven, pos105, snapSeven)
    assertTrue(type(areasSeven) == "table" and #areasSeven >= 1 and type(areasSeven[1].outline) == "table" and #areasSeven[1].outline >= 3,
        "Direct-turnin bead objective must produce golden area polygon around Deadwood mobs")
    local savedCItem105 = _G.C_Item
    _G.C_Item = { GetItemNameByID = function(id) if id == 263439 then return "Deadwood Tribal Beads" end end }
    local aTitle, aSub = td105:BuildArrowObjectiveText(objNodeBeads, planSeven, snapSeven)
    local dockLineBeads = td105:FormatNodeLine(objNodeBeads, gBeads, snapSeven, planSeven)
    local dockDetBeads = td105:BuildTrackerObjectiveDetails(objNodeBeads, planSeven, snapSeven)
    _G.C_Item = savedCItem105
    assertEq(aTitle, "Collect: Beads for Brerufa",
        "Crazy Arrow title must stay minimal 'Collect: Beads for Brerufa' (got: " .. tostring(aTitle) .. ")")
    assertEq(aSub, nil, "Crazy Arrow subtitle must stay minimal (nil)")
    assertTrue(type(dockLineBeads) == "string" and dockLineBeads:find("(7/8)", 1, true) ~= nil,
        "TrackerDock header must show live bag count '(7/8)' (got: " .. tostring(dockLineBeads) .. ")")
    assertTrue(type(dockDetBeads) == "string" and dockDetBeads:find("For: Beads for Brerufa", 1, true) ~= nil
        and dockDetBeads:find("(7/8)", 1, true) ~= nil,
        "TrackerDock details must show 'For: Beads for Brerufa' and '(7/8)' (got: " .. tostring(dockDetBeads) .. ")")

    -- With 8/8 beads in bags: obj done, turnin ready!
    local colHasBeads = lc:Collapse(gBeads, {
        flavor = "forever", level = 56, faction = "Alliance", position = pos105,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = -500 }, bagItems = { [263439] = 8 },
    }, {})
    assertEq(colHasBeads.nodeStates["obj:93925:1"].status, "done", "8/8 beads in bags must complete obj:93925:1")
    assertEq(colHasBeads.nodeStates["turnin:93925"].status, "ready", "8/8 beads in bags must make turnin:93925 ready")

    -- Neutral (2747 = 0) in leveling mode: 0 beads locks as repeatable_skipped, 7/8 beads stays ready locally!
    local colRepZeroBeads = lc:Collapse(gBeads, {
        flavor = "forever", level = 56, faction = "Alliance", position = pos105,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = 0 }, bagItems = { [263439] = 0 },
    }, {})
    assertEq(colRepZeroBeads.nodeStates["obj:93925:1"].status, "locked")
    assertEq(colRepZeroBeads.nodeStates["obj:93925:1"].reason, "repeatable_skipped")

    local colNeutralSeven = lc:Collapse(gBeads, {
        flavor = "forever", level = 56, faction = "Alliance", position = pos105,
        questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = { [93952] = true },
        reputations = { [2747] = 0 }, bagItems = { [263439] = 7 },
    }, {})
    assertEq(colNeutralSeven.nodeStates["obj:93925:1"].status, "ready",
        "Neutral rep with 7/8 Deadwood beads in Hyjal must keep obj:93925:1 ready")
    assertEq(colNeutralSeven.nodeStates["obj:93925:1"].hasBagProgress, true,
        "Neutral rep with 7/8 Deadwood beads must mark hasBagProgress=true")
end

do
    print("[Test 106] Hardened NPC eligibility verification (Mirt / Ewe Wandered Off 96674, direct merchant/questnpc, Skip-at-NPC & instant pruning)")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local eb = assert(CR.EventBus, "EventBus required")
    local cfg = assert(CR.Config, "Config required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")

    cfg:Init()
    cfg:ResetIneligibleQuests()
    local recMap106 = cfg:GetRecordedIneligibleQuests()
    local savedRec96674 = recMap106[96674]
    recMap106[96674] = nil

    local recEwe = pbg:GetQuestRecord(96674, "forever")
    assertTrue(recEwe ~= nil and recEwe.starters and recEwe.starters[1] and recEwe.starters[1].npcID == 248419,
        "Ewe Wandered Off (96674) must exist and start at Mirt (248419)")
    local recBal = pbg:GetQuestRecord(93952, "forever")
    local gMirt = qg:New():BuildFromRecords({ [93952] = recBal, [96674] = recEwe })

    local removedAvail106, mockHidden106, mockRuntime106 = {}, {}, {}
    local savedQL106 = _G.QuestieLoader
    local savedUG106, savedGT106, savedGQI106, savedGTT106 = _G.UnitGUID, _G.GetTime, _G.GetQuestID, _G.GetTitleText
    local savedCF106, savedEbF106, savedPlan106, savedSnap106, savedLastCol106 =
        _G.CreateFrame, eb.frame, CR.currentPlan, CR.lastSnapshot, eb._lastCollapsed
    local savedMark106, savedDisp106, savedGetAct106, savedGetPos106 =
        eb.MarkDirty, eb.DispatchPlan, qapi.GetActiveQuests, cap.GetPosition

    _G.CreateFrame = function()
        local f = { _scripts = {} }
        function f:RegisterEvent() end
        function f:SetScript(ev, fn) self._scripts[ev] = fn end
        function f:GetScript(ev) return self._scripts[ev] end
        return f
    end
    if not eb.frame then eb:EnsureEventFrame() end

    _G.QuestieLoader = {
        ImportModule = function(_, name)
            if name == "QuestieCorrections" then
                return {
                    hiddenQuests = mockHidden106,
                    runtimeHiddenQuests = mockRuntime106,
                    SuppressRuntimeQuest = function(qid, r)
                        mockHidden106[qid] = true
                        mockRuntime106[qid] = r
                        return true
                    end,
                    UnsuppressRuntimeQuest = function(qid)
                        if mockRuntime106[qid] == nil then return false end
                        mockRuntime106[qid] = nil
                        mockHidden106[qid] = nil
                        return true
                    end,
                }
            elseif name == "AvailableQuests" then
                return {
                    RemoveQuest = function(qid) removedAvail106[qid] = true end,
                }
            elseif name == "QuestieMap" then
                return {
                    questIdFrames = { [96674] = { ["F96674"] = { data = { Type = "available" } } } },
                }
            end
            return {}
        end,
    }

    local curTime106 = 2000
    _G.GetTime = function() return curTime106 end
    qapi.GetActiveQuests = function() return {} end
    local mirtPos = { uiMapID = 2482, instanceID = 1, x = 15.93, y = 52.72, mapX = 15.93, mapY = 52.72, coordSpace = "map" }
    cap.GetPosition = function() return mirtPos end

    local markCalls106 = {}
    eb.MarkDirty = function(_, r, imm)
        markCalls106[#markCalls106 + 1] = { reason = r, immediate = imm }
    end
    eb.DispatchPlan = function() end

    -- 1) Direct MERCHANT_SHOW on Mirt (248419) even when _lastCollapsed == nil and pickup:96674 is at Step #2:
    --    suppresses 96674 immediately, prunes pickup:96674 from orderedNodes, and triggers FORCE_REPLAN MarkDirty
    CR.lastSnapshot = {
        flavor = "forever", level = 56, raceFile = "NightElf", classFile = "DRUID", faction = "Alliance",
        position = mirtPos, questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = {}, reputations = {},
    }
    CR.currentPlan = {
        mode = "auto", preset = "leveling", graph = gMirt,
        orderedNodes = { gMirt.nodes["pickup:93952"], gMirt.nodes["pickup:96674"] },
    }
    eb._lastCollapsed = nil
    eb._lastNpcMenuNpcID, eb._lastNpcMenuAt = nil, nil
    _G.UnitGUID = function(u)
        if u == "npc" then return "Creature-0-0-0-0-248419-000002" end
        return nil
    end
    local sup1, unsup1 = eb:VerifyNpcQuestEligibility("MERCHANT_SHOW")
    assertEq(sup1, 1, "Direct MERCHANT_SHOW on Mirt (248419) with nil _lastCollapsed must suppress Ewe Wandered Off (96674)")
    assertEq(unsup1, 0)
    assertTrue(cfg:GetCharIneligibleQuests()[96674] ~= nil, "charDb.ineligibleQuests must lock 96674")
    assertTrue(recMap106[96674] ~= nil and recMap106[96674].npcID == 248419, "Telemetry must record 96674 under NPC 248419")
    assertTrue(mockHidden106[96674] == true, "Questie must runtime-suppress 96674")
    assertEq(#CR.currentPlan.orderedNodes, 1, "pickup:96674 must be pruned from CR.currentPlan.orderedNodes immediately")
    assertEq(CR.currentPlan.orderedNodes[1].id, "pickup:93952")
    assertTrue(#markCalls106 >= 1 and markCalls106[#markCalls106].reason == "verified_ineligible" and markCalls106[#markCalls106].immediate == true,
        "VerifyNpcQuestEligibility must trigger immediate verified_ineligible force replan")

    -- 2) UnitGUID("questnpc") + Vehicle GUID support on QUEST_DETAIL
    cfg:ResetIneligibleQuests()
    mockHidden106[96674], mockRuntime106[96674], recMap106[96674] = nil, nil, nil
    CR.currentPlan.orderedNodes = { gMirt.nodes["pickup:96674"] }
    _G.UnitGUID = function(u)
        if u == "questnpc" then return "Vehicle-0-0-0-0-248419-000003" end
        return nil
    end
    _G.GetQuestID = function() return 99999 end
    _G.GetTitleText = function() return "Some Other Quest" end
    local supVeh = eb:VerifyNpcQuestEligibility("QUEST_DETAIL")
    assertEq(supVeh, 1, "QUEST_DETAIL using UnitGUID('questnpc') & Vehicle GUID must detect & suppress missing quest 96674")

    -- 3) Opening vendor inside GOSSIP_SHOW within 15s (menu drilldown) must NOT re-trigger/suppress offered quests
    cfg:ResetIneligibleQuests()
    mockHidden106[96674], mockRuntime106[96674], recMap106[96674] = nil, nil, nil
    _G.UnitGUID = function(u) if u == "npc" then return "Creature-0-0-0-0-248419-000004" end end
    eb._lastNpcMenuNpcID, eb._lastNpcMenuAt = 248419, 2005
    curTime106 = 2008
    local supMenuVendor = eb:VerifyNpcQuestEligibility("MERCHANT_SHOW")
    assertEq(supMenuVendor, 0, "MERCHANT_SHOW opened from GOSSIP_SHOW within 15s must not override GOSSIP verification")

    -- 4) Silent-NPC SkipCurrentStep at Mirt (<=35y) suppresses 96674; distant skip (>35y) does NOT suppress
    CR:ClearSkippedSteps()
    CR.currentPlan.orderedNodes = { gMirt.nodes["pickup:96674"], gMirt.nodes["pickup:93952"] }
    _G.UnitGUID = function() return nil end
    local farPos = { uiMapID = 2482, instanceID = 1, x = 50.0, y = 50.0, mapX = 50.0, mapY = 50.0, coordSpace = "map" }
    cap.GetPosition = function() return farPos end
    CR.lastSnapshot.position = farPos
    local okSkipFar = CR:SkipCurrentStep()
    assertTrue(okSkipFar, "Distant SkipCurrentStep must succeed")
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "Distant skip (>35y) must NOT suppress quest in Questie or mark ineligible")

    -- Now skip while standing next to Mirt (<=35y) -> automatically suppresses + Unskip restores cleanly
    CR:ClearSkippedSteps()
    CR.currentPlan.orderedNodes = { gMirt.nodes["pickup:96674"], gMirt.nodes["pickup:93952"] }
    cap.GetPosition = function() return mirtPos end
    CR.lastSnapshot.position = mirtPos
    local okSkipNear = CR:SkipCurrentStep()
    assertTrue(okSkipNear, "SkipCurrentStep at Mirt must succeed")
    assertTrue(cfg:GetCharIneligibleQuests()[96674] ~= nil and cfg:GetCharIneligibleQuests()[96674].reason == "npc_visited_not_offered",
        "SkipCurrentStep within 35y of Mirt must mark 96674 as npc_visited_not_offered")
    assertEq(mockHidden106[96674], true, "SkipCurrentStep within 35y of Mirt must hide 96674 pin in Questie")
    local okUndo = CR:UnskipLastStep()
    assertTrue(okUndo, "UnskipLastStep must succeed")
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "UnskipLastStep must clear npc_visited_not_offered suppression")
    assertEq(mockHidden106[96674], nil, "UnskipLastStep must restore Questie pin")

    -- Restore globals & test state
    CR:ClearSkippedSteps()
    cfg:ResetIneligibleQuests()
    recMap106[96674] = savedRec96674
    _G.QuestieLoader = savedQL106
    _G.UnitGUID, _G.GetTime, _G.GetQuestID, _G.GetTitleText = savedUG106, savedGT106, savedGQI106, savedGTT106
    _G.CreateFrame, eb.frame, CR.currentPlan, CR.lastSnapshot, eb._lastCollapsed =
        savedCF106, savedEbF106, savedPlan106, savedSnap106, savedLastCol106
    eb.MarkDirty, eb.DispatchPlan, qapi.GetActiveQuests, cap.GetPosition =
        savedMark106, savedDisp106, savedGetAct106, savedGetPos106
    eb._lastNpcMenuNpcID, eb._lastNpcMenuAt = nil, nil
end

do
    print("[Test 107] Silent-NPC right-click detection (Mirt 248419) & hub-scoped + proximity revalidation")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local eb = assert(CR.EventBus, "EventBus required")
    local cfg = assert(CR.Config, "Config required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")

    cfg:Init()
    cfg:ResetIneligibleQuests()
    local recMap107 = cfg:GetRecordedIneligibleQuests()
    local savedRec96674 = recMap107[96674]
    recMap107[96674] = nil

    local recEwe = pbg:GetQuestRecord(96674, "forever")
    local recElderTurn = pbg:GetQuestRecord(92449, "forever") -- same hub (~15.67, 54.66)
    local recFarTurn = pbg:GetQuestRecord(93952, "forever")   -- distant hub (~20.56, 71.73)
    local g107 = qg:New():BuildFromRecords({ [96674] = recEwe, [92449] = recElderTurn, [93952] = recFarTurn })

    local savedWF107, savedGCP107, savedGT107, savedUE107, savedUG107, savedUIF107, savedUID107, savedCID107, savedCT107 =
        _G.WorldFrame, _G.GetCursorPosition, _G.GetTime, _G.UnitExists, _G.UnitGUID, _G.UnitIsFriend, _G.UnitIsDead, _G.CheckInteractDistance, _G.C_Timer
    local savedIML107, savedUIE107, savedUCA107, savedIU107, savedHSF107, savedIuHook107 =
        _G.IsMouselooking, _G.UnitIsEnemy, _G.UnitCanAttack, _G.InteractUnit, _G.hooksecurefunc, eb._interactUnitHooked
    local savedCF107, savedEbF107, savedPlan107, savedSnap107, savedHook107 =
        _G.CreateFrame, eb.frame, CR.currentPlan, CR.lastSnapshot, eb._worldInteractHooked
    local savedQL107, savedMark107, savedDisp107, savedGetAct107, savedGetPos107 =
        _G.QuestieLoader, eb.MarkDirty, eb.DispatchPlan, qapi.GetActiveQuests, cap.GetPosition

    local wfScripts107 = {}
    _G.WorldFrame = {
        HookScript = function(_, ev, fn)
            wfScripts107[ev] = wfScripts107[ev] or {}
            wfScripts107[ev][#wfScripts107[ev] + 1] = fn
        end,
    }
    local function fireWF(ev, btn)
        for _, fn in ipairs(wfScripts107[ev] or {}) do fn(_G.WorldFrame, btn) end
    end
    _G.CreateFrame = function()
        local f = { _scripts = {} }
        function f:RegisterEvent() end
        function f:SetScript(ev, fn) self._scripts[ev] = fn end
        function f:GetScript(ev) return self._scripts[ev] end
        return f
    end
    if not eb.frame then eb:EnsureEventFrame() end
    local onEvent107 = eb.frame:GetScript("OnEvent")

    local timers107 = {}
    _G.C_Timer = { After = function(_, fn) timers107[#timers107 + 1] = fn end }

    local mockHidden107, mockRuntime107, unsupCalls107 = {}, {}, {}
    _G.QuestieLoader = {
        ImportModule = function(_, name)
            if name == "QuestieCorrections" then
                return {
                    hiddenQuests = mockHidden107,
                    runtimeHiddenQuests = mockRuntime107,
                    SuppressRuntimeQuest = function(qid, r)
                        mockHidden107[qid] = true; mockRuntime107[qid] = r; return true
                    end,
                    UnsuppressRuntimeQuest = function(qid)
                        if mockRuntime107[qid] == nil then return false end
                        mockRuntime107[qid] = nil; mockHidden107[qid] = nil
                        unsupCalls107[qid] = (unsupCalls107[qid] or 0) + 1
                        return true
                    end,
                }
            elseif name == "AvailableQuests" then
                return { RemoveQuest = function() end }
            end
            return {}
        end,
    }

    local mirtGuid = "Creature-0-0-0-0-248419-000010"
    local curX107, curY107, curT107 = 500, 500, 3000
    local targetGuid107 = mirtGuid
    _G.GetCursorPosition = function() return curX107, curY107 end
    _G.GetTime = function() return curT107 end
    _G.UnitExists = function(u) return u == "mouseover" end
    _G.UnitIsFriend = function() return false end
    _G.UnitIsEnemy = function() return false end
    _G.UnitCanAttack = function() return false end
    _G.UnitIsDead = function() return false end
    _G.CheckInteractDistance = function() return false end
    _G.IsMouselooking = function() return true end
    _G.UnitGUID = function(u)
        if u == "mouseover" then return mirtGuid end
        if u == "target" then return targetGuid107 end
        return nil
    end

    local mirtPos = { uiMapID = 2482, instanceID = 1, x = 15.93, y = 52.72, mapX = 15.93, mapY = 52.72, coordSpace = "map" }
    local farFromMirtPos = { uiMapID = 2482, instanceID = 1, x = 25.0, y = 70.0, mapX = 25.0, mapY = 70.0, coordSpace = "map" }
    local livePos107 = mirtPos
    cap.GetPosition = function() return livePos107 end
    qapi.GetActiveQuests = function() return {} end
    eb.MarkDirty = function() end
    eb.DispatchPlan = function() end
    CR.lastSnapshot = {
        flavor = "forever", level = 56, raceFile = "NightElf", classFile = "DRUID", faction = "Alliance",
        position = mirtPos, questLogCap = 40, questLogCount = 10, freeLogSlots = 30,
        activeQuests = {}, completedQuests = {}, reputations = {},
    }
    CR.currentPlan = { mode = "auto", preset = "leveling", graph = g107, orderedNodes = { g107.nodes["pickup:96674"], g107.nodes["pickup:93952"] } }
    eb._worldInteractHooked = nil
    eb._interactUnitHooked = nil
    assertTrue(eb:InstallWorldInteractHook(), "InstallWorldInteractHook must hook WorldFrame")

    -- A) Camera drag (> 6px) must NOT trigger silent-NPC check
    timers107 = {}
    curX107, curY107, curT107 = 500, 500, 3000
    fireWF("OnMouseDown", "RightButton")
    curX107, curY107, curT107 = 540, 500, 3000.1
    fireWF("OnMouseUp", "RightButton")
    assertEq(#timers107, 0, "Right-click camera drag must not schedule silent-NPC check")

    -- A2) Clicking Mirt from >35y away must NOT schedule silent-NPC check
    timers107 = {}
    livePos107 = farFromMirtPos
    curX107, curY107, curT107 = 500, 500, 3000.5
    fireWF("OnMouseDown", "RightButton")
    fireWF("OnMouseUp", "RightButton")
    assertEq(#timers107, 0, "Right-clicking Mirt from >35y away must not schedule silent-NPC check")
    livePos107 = mirtPos

    -- B) UI_ERROR_MESSAGE ("too far away") cancels pending check
    timers107 = {}
    curX107, curY107, curT107 = 500, 500, 3001
    fireWF("OnMouseDown", "RightButton")
    curX107, curY107, curT107 = 502, 501, 3001.1
    fireWF("OnMouseUp", "RightButton")
    assertEq(#timers107, 1, "Stationary right-click on Mirt must schedule silent-NPC check")
    onEvent107(eb.frame, "UI_ERROR_MESSAGE")
    timers107[1]()
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "UI_ERROR_MESSAGE must cancel silent-NPC suppression")

    -- C) Valid GOSSIP_SHOW arrival cancels pending check
    timers107 = {}
    curX107, curY107, curT107 = 500, 500, 3002
    fireWF("OnMouseDown", "RightButton")
    fireWF("OnMouseUp", "RightButton")
    assertEq(#timers107, 1)
    eb:CancelPendingSilentNpcCheck()
    timers107[1]()
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "Normal dialog arrival must cancel silent-NPC suppression")

    -- D) Truly silent NPC click (no dialog, no error, target == clicked NPC) -> suppresses 96674 & saves starterPos
    timers107 = {}
    curX107, curY107, curT107 = 500, 500, 3003
    fireWF("OnMouseDown", "RightButton")
    fireWF("OnMouseUp", "RightButton")
    assertEq(#timers107, 1)
    timers107[1]()
    local ch96674 = cfg:GetCharIneligibleQuests()[96674]
    assertTrue(ch96674 ~= nil and ch96674.reason == "npc_silent_no_quests",
        "Silent right-click on Mirt must suppress Ewe Wandered Off (96674)")
    assertTrue(ch96674.starterPos ~= nil and math.abs(ch96674.starterPos.x - 15.93) < 0.1,
        "Suppression entry must store starterPos for hub-scoped revalidation")
    assertEq(mockHidden107[96674], true, "Silent right-click must hide Questie pin for 96674")
    assertEq(#CR.currentPlan.orderedNodes, 1, "pickup:96674 must be pruned from plan immediately")

    -- E) Hub-scoped + proximity-deferred revalidation:
    --    Distant Hyjal turn-in (93952 at 20.56, 71.73, >450y) must keep 96674 suppressed with pendingRecheck=true
    onEvent107(eb.frame, "QUEST_TURNED_IN", 93952)
    assertTrue(cfg:GetCharIneligibleQuests()[96674] ~= nil and cfg:GetCharIneligibleQuests()[96674].pendingRecheck == true,
        "Distant zone turn-in (>450y) must keep 96674 suppressed and set pendingRecheck=true")
    -- Walking back near Mirt (<=160y) triggers proximity revalidation & restores Questie pin
    eb:SyncLiveAreaOverlap(mirtPos)
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "Returning near Mirt must revalidate pendingRecheck quest")
    assertTrue((unsupCalls107[96674] or 0) >= 1, "Proximity revalidation must restore Questie pin")

    -- Same-hub Elderwild turn-in (92449 at 15.67, 54.66, <=450y) immediately clears & unsuppresses 96674
    timers107 = {}
    CR.currentPlan.orderedNodes = { g107.nodes["pickup:96674"], g107.nodes["pickup:93952"] }
    fireWF("OnMouseDown", "RightButton")
    fireWF("OnMouseUp", "RightButton")
    timers107[1]()
    assertTrue(cfg:GetCharIneligibleQuests()[96674] ~= nil)
    onEvent107(eb.frame, "QUEST_TURNED_IN", 92449)
    assertEq(cfg:GetCharIneligibleQuests()[96674], nil, "Same-hub turn-in (<=450y) must immediately clear 96674 for re-check")

    -- Restore globals & test state
    cfg:ResetIneligibleQuests()
    recMap107[96674] = savedRec96674
    _G.WorldFrame, _G.GetCursorPosition, _G.GetTime, _G.UnitExists, _G.UnitGUID, _G.UnitIsFriend, _G.UnitIsDead, _G.CheckInteractDistance, _G.C_Timer =
        savedWF107, savedGCP107, savedGT107, savedUE107, savedUG107, savedUIF107, savedUID107, savedCID107, savedCT107
    _G.IsMouselooking, _G.UnitIsEnemy, _G.UnitCanAttack, _G.InteractUnit, _G.hooksecurefunc, eb._interactUnitHooked =
        savedIML107, savedUIE107, savedUCA107, savedIU107, savedHSF107, savedIuHook107
    _G.CreateFrame, eb.frame, CR.currentPlan, CR.lastSnapshot, eb._worldInteractHooked =
        savedCF107, savedEbF107, savedPlan107, savedSnap107, savedHook107
    _G.QuestieLoader, eb.MarkDirty, eb.DispatchPlan, qapi.GetActiveQuests, cap.GetPosition =
        savedQL107, savedMark107, savedDisp107, savedGetAct107, savedGetPos107
    eb:CancelPendingSilentNpcCheck()
end

do
    print("[Test 108] Neutral 7/8 Deadwood beads in ChronoRoute tab + minimal Crazy Arrow + bag-loot watch")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local eb = assert(CR.EventBus, "EventBus required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local qapi = assert(CR.Compat.QuestAPI, "QuestAPI required")
    local cap = assert(CR.Compat.CharacterAPI, "CharacterAPI required")
    local oracle = CR.Navigation.TravelOracle

    local rec93952 = pbg:GetQuestRecord(93952, "forever")
    local rec91697 = pbg:GetQuestRecord(91697, "forever")
    local rec93826 = pbg:GetQuestRecord(93826, "forever") -- Deal Dread to Deadwood
    local rec93925 = pbg:GetQuestRecord(93925, "forever") -- Beads for Brerufa (7/8 beads)
    local g108 = qg:New():BuildFromRecords({
        [93952] = rec93952,
        [91697] = rec91697,
        [93826] = rec93826,
        [93925] = rec93925,
    })

    local posDeadwood = { uiMapID = 2482, instanceID = 1, x = 30.60, y = 68.55, coordSpace = "map" }
    local snap108 = {
        flavor = "forever", level = 56, faction = "Alliance", position = posDeadwood,
        questLogCap = 40, questLogCount = 12, freeLogSlots = 28,
        completedQuests = { [93952] = true, [91697] = true },
        reputations = { [2747] = 0 }, -- Neutral with Barkskin Burrow
        bagItems = { [263439] = 7 }, -- 7/8 Deadwood Tribal Beads
        activeQuests = {
            [93826] = {
                questID = 93826, isComplete = false,
                objectives = {
                    { text = "4/8 Deadwood Den Watcher slain", numFulfilled = 4, numRequired = 8, finished = false },
                },
            },
        },
    }

    local savedMode108, savedPreset108 = CR.Config:Get("mode"), CR.Config:Get("autoPreset")
    CR.Config:Set("mode", "auto")
    CR.Config:Set("autoPreset", "leveling")
    local col108 = lc:Collapse(g108, snap108, {})
    local clu108 = sc:Build(col108, false)
    local plan108 = rs:CreateSolveJob(col108, clu108, snap108, { mode = "auto", autoPreset = "leveling" }, oracle):RunToCompletion()
    assertContainsNode(plan108.orderedNodes, "obj:93925:1",
        "RouteSolver must include obj:93925:1 at Neutral rep when player holds 7/8 beads in Hyjal")
    assertContainsNode(plan108.orderedNodes, "obj:93826:1",
        "RouteSolver must include overlapping Deal Dread to Deadwood objective")

    local savedCItem108 = _G.C_Item
    _G.C_Item = { GetItemNameByID = function(id) if id == 263439 then return "Deadwood Tribal Beads" end end }
    local grp108 = td:BuildAreaGroupDisplay(plan108, snap108, { mode = "in_area", suppress = true })
    assertTrue(grp108 ~= nil, "BuildAreaGroupDisplay must group Deadwood quest + Beads for Brerufa")
    assertTrue(grp108.details:find("4/8 Deadwood Den Watcher slain", 1, true) ~= nil,
        "ChronoRoute tab must show active quest count 4/8")
    assertTrue(grp108.details:find("Deadwood Tribal Beads (7/8)", 1, true) ~= nil,
        "ChronoRoute tab must show Deadwood Tribal Beads (7/8), got: " .. tostring(grp108.details))

    -- DispatchPlan sends minimal subtitle=nil to Arrow:SetTarget
    local savedArrSet108, savedMLSet108, savedMLAreas108, savedMLLines108 = arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute
    local savedMLOv108, savedMLClr108, savedTDRef108, savedRqt108 = ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, CR.Automation.RouteQuestTracker.UpdateActiveHighlights
    local savedGetPos108, savedGetAct108, savedMark108 = cap.GetPosition, qapi.GetActiveQuests, eb.MarkDirty
    local savedPlan108, savedSnap108 = CR.currentPlan, CR.lastSnapshot

    local capturedArrowTarget108 = nil
    arr.SetTarget = function(_, t) capturedArrowTarget108 = t end
    ml.SetTargetMarker = function() end
    ml.SetObjectiveAreas = function() end
    ml.SetRoute = function() end
    ml.SetOverlayRoute = function() end
    ml.ClearOverlayRoute = function() end
    td.Refresh = function() end
    CR.Automation.RouteQuestTracker.UpdateActiveHighlights = function() end
    eb:DispatchPlan(plan108, snap108)
    assertTrue(capturedArrowTarget108 ~= nil and capturedArrowTarget108.subtitle == nil,
        "DispatchPlan must keep Arrow.SetTarget subtitle nil for minimal Crazy Arrow")

    -- Bag-loot watch: looting 1st bead (0->1) or 8th bead (7->8) must trigger full_solve even before 93925 is in orderedNodes
    local dirtyReasons108 = {}
    eb.MarkDirty = function(_, r) dirtyReasons108[#dirtyReasons108 + 1] = r end
    local planNoBeadsYet = { graph = g108, orderedNodes = { g108.nodes["obj:93826:1"], g108.nodes["turnin:93826"] } }
    CR.currentPlan = planNoBeadsYet
    CR.lastSnapshot = {
        flavor = "forever", level = 56, faction = "Alliance", position = posDeadwood,
        activeQuests = snap108.activeQuests, bagItems = { [263439] = 0 },
    }
    eb._lastQuestSigPlan = nil
    eb._lastQuestBagSig = nil
    eb._lastQuestObjSig = nil
    eb._lastQuestObjFinSig = nil
    local liveBeads108 = 0
    _G.C_Item.GetItemCount = function(id) if id == 263439 then return liveBeads108 end return 0 end
    cap.GetPosition = function() return posDeadwood end
    qapi.GetActiveQuests = function() return snap108.activeQuests end
    local resInit = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(resInit, "noop", "Initial bag snapshot baseline at 0 beads records signature cleanly")
    liveBeads108 = 1
    CR.lastSnapshot.bagItems = { [263439] = 1 }
    local resLoot1 = eb:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
    assertEq(resLoot1, "full_solve", "Looting 1st Deadwood bead in Hyjal must trigger full_solve even when 93925 wasn't in orderedNodes yet")

    -- Restore globals
    _G.C_Item = savedCItem108
    arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute = savedArrSet108, savedMLSet108, savedMLAreas108, savedMLLines108
    ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, CR.Automation.RouteQuestTracker.UpdateActiveHighlights = savedMLOv108, savedMLClr108, savedTDRef108, savedRqt108
    cap.GetPosition, qapi.GetActiveQuests, eb.MarkDirty = savedGetPos108, savedGetAct108, savedMark108
    CR.currentPlan, CR.lastSnapshot = savedPlan108, savedSnap108
    eb._lastQuestSigPlan, eb._lastQuestBagSig, eb._lastQuestObjSig, eb._lastQuestObjFinSig = nil, nil, nil, nil
    CR.Config:Set("mode", savedMode108)
    CR.Config:Set("autoPreset", savedPreset108)
end

do
    print("[Test 109] Cave hearthstone suppression (asymmetric geodesic + in-area pre-check) & V5 CPU budget caps")

    local CR = _G.ChronoRoute
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local eb = assert(CR.EventBus, "EventBus required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local sched = assert(CR.BackgroundScheduler, "BackgroundScheduler required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")

    oracle:ClearGeodesicCache()

    local cavePos = { uiMapID = 2482, instanceID = 1, x = 28.4, y = 59.1, mapX = 28.4, mapY = 59.1, coordSpace = "map" }
    local campPos = { uiMapID = 2482, instanceID = 1, x = 30.55, y = 68.68, mapX = 30.55, mapY = 68.68, coordSpace = "map" }
    local northPos = { uiMapID = 2482, instanceID = 1, x = 28.4, y = 56.5, mapX = 28.4, mapY = 56.5, coordSpace = "map" } -- ~600y from campPos
    local elderwildBind = { uiMapID = 2482, instanceID = 1, x = 15.67, y = 54.66, mapX = 15.67, mapY = 54.66, coordSpace = "map" }
    local farEastPos = { uiMapID = 2482, instanceID = 1, x = 60.0, y = 20.0, mapX = 60.0, mapY = 20.0, coordSpace = "map" }

    local hsSnap = {
        flavor = "forever", level = 56, faction = "Alliance",
        position = cavePos, knownFlightNodes = {},
        hearthReady = true,
        hearthBindLocation = "Elderwild",
        hearthBindMapID = 2482,
        hearthBindPos = elderwildBind,
    }

    -- Pollute geodesic cache with inflated cave-wall walk detour (1900y) between cavePos and campPos
    oracle:RecordGeodesicWalkYards(cavePos, campPos, 1900)
    local j1 = oracle:PlanJourney(cavePos, campPos, hsSnap, { dryRun = true })
    local s1, m1 = oracle:EstimateJourneySeconds(cavePos, campPos, hsSnap)
    assertEq(j1 and j1.mode, "walk", "Cave <500y walk must never trigger Hearthstone even with 1900y cached detour")
    assertEq(m1, "walk", "EstimateJourneySeconds must match PlanJourney parity ('walk') inside cave")
    assertTrue(type(s1) == "number" and s1 > 0, "EstimateJourneySeconds must return valid seconds")

    -- Asymmetric geodesic guard at 600y: Elderwild is still farther than northPos and Elderwild->camp isn't geodesically cached
    oracle:RecordGeodesicWalkYards(northPos, campPos, 1900)
    local j2 = oracle:PlanJourney(northPos, campPos, hsSnap, { dryRun = true })
    local s2, m2 = oracle:EstimateJourneySeconds(northPos, campPos, hsSnap)
    assertEq(j2 and j2.mode, "walk", "Must not burn Hearthstone when bind point is farther than player without cached onward geodesic")
    assertEq(m2, "walk", "EstimateJourneySeconds must keep parity ('walk') for farther bind point")
    assertTrue(type(s2) == "number" and s2 > 0, "EstimateJourneySeconds must return valid seconds for northPos")

    -- Legitimate Hearthstone from far east Hyjal back to Elderwild still triggers 'hearth'
    local j3 = oracle:PlanJourney(farEastPos, elderwildBind, hsSnap, { dryRun = true })
    local _, m3 = oracle:EstimateJourneySeconds(farEastPos, elderwildBind, hsSnap)
    assertEq(j3 and j3.mode, "hearth", "Legitimate long trip back to Elderwild must still choose Hearthstone")
    assertEq(m3, "hearth", "EstimateJourneySeconds must match legitimate Hearthstone parity")

    -- DispatchPlan pre-evaluates live objectiveAreas so being inside Questie pins never calls Hearthstone
    local rec93826 = pbg:GetQuestRecord(93826, "forever")
    local g109 = qg:New():BuildFromRecords({ [93826] = rec93826 })
    local plan109 = { mode = "auto", preset = "leveling", graph = g109, orderedNodes = { g109.nodes["obj:93826:1"] } }
    local snap109 = {
        flavor = "forever", level = 56, faction = "Alliance", position = cavePos,
        hearthReady = true, hearthBindLocation = "Elderwild", hearthBindMapID = 2482, hearthBindPos = elderwildBind,
        activeQuests = { [93826] = { questID = 93826, isComplete = false, objectives = { { text = "5/8 Deadwood Totemic slain", numFulfilled = 5, numRequired = 8, finished = false } } } },
    }

    local savedBuildOA, savedEvalOA = guid.BuildObjectiveAreas, guid.Evaluate
    local savedPlanJ, savedArrSet, savedMLSetT, savedMLAreas, savedMLLines =
        oracle.PlanJourney, arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute
    local savedMLOv, savedMLClr, savedTDRef, savedRqtOn =
        ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, rqt.OnPlanUpdated
    local savedReqPath, savedLastPlan, savedLastSnap =
        tp.RequestPath, CR.currentPlan, CR.lastSnapshot

    local planJCalls = 0
    oracle.PlanJourney = function()
        planJCalls = planJCalls + 1
        return { mode = "hearth", seconds = 20, legs = { { kind = "hearth", label = "Use Hearthstone", from = cavePos, to = elderwildBind, seconds = 10 } } }
    end
    guid.BuildObjectiveAreas = function()
        return { { questID = 93826, instanceID = 1, center = cavePos, outline = {
            { uiMapID = 2482, instanceID = 1, x = 27, y = 57, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 30, y = 57, coordSpace = "map" },
            { uiMapID = 2482, instanceID = 1, x = 30, y = 61, coordSpace = "map" },
        } } }
    end
    guid.Evaluate = function()
        return { mode = "in_area", suppress = true, target = cavePos, label = "In Deadwood Cave" }
    end
    arr.SetTarget = function() end
    ml.SetTargetMarker = function() end
    ml.SetObjectiveAreas = function() end
    ml.SetRoute = function() end
    ml.SetOverlayRoute = function() end
    ml.ClearOverlayRoute = function() end
    td.Refresh = function() end
    rqt.OnPlanUpdated = function() end
    tp.RequestPath = function() end
    eb._lastAreasKey = nil
    eb._lastAreasResult = nil

    eb:DispatchPlan(plan109, snap109)
    assertEq(planJCalls, 0, "DispatchPlan inside live objective area must skip TravelOracle:PlanJourney")
    assertEq(CR.activeJourney and CR.activeJourney.mode, "walk", "Inside live objective area must produce walk journey, not hearth")
    assertEq(ml.isTravelPhase, false, "Inside live objective area must keep isTravelPhase=false")

    -- Verify V5 CPU budget caps & synchronous slice limit
    assertEq(tp.SYNC_FIRST_SLICE_MS, 1.25, "TerrainPathfinder SYNC_FIRST_SLICE_MS must be 1.25ms")
    assertEq(sched.BUDGET_CAPS.solver, 4.50, "BackgroundScheduler solver OOC cap must be 4.50ms")
    assertEq(sched.BUDGET_CAPS.terrain, 2.75, "BackgroundScheduler terrain OOC cap must be 2.75ms")
    assertEq(sched.BUDGET_CAPS.terrain_branch, 1.50, "BackgroundScheduler terrain_branch OOC cap must be 1.50ms")

    -- Restore globals & caches
    oracle:ClearGeodesicCache()
    guid.BuildObjectiveAreas, guid.Evaluate = savedBuildOA, savedEvalOA
    oracle.PlanJourney, arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute =
        savedPlanJ, savedArrSet, savedMLSetT, savedMLAreas, savedMLLines
    ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, rqt.OnPlanUpdated =
        savedMLOv, savedMLClr, savedTDRef, savedRqtOn
    tp.RequestPath, CR.currentPlan, CR.lastSnapshot = savedReqPath, savedLastPlan, savedLastSnap
    eb._lastAreasKey, eb._lastAreasResult = nil, nil
end

do
    print("[Test 110] Stationary cave anti-oscillation, live-pin area protection & geodesic Kits and Cats filtering")

    local CR = _G.ChronoRoute
    local eb = assert(CR.EventBus, "EventBus required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")
    local tp = assert(CR.Navigation.TerrainPathfinder, "TerrainPathfinder required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")
    local arr = assert(CR.Navigation.Arrow, "Arrow required")
    local ml = assert(CR.Navigation.MapLines, "MapLines required")
    local rqt = assert(CR.Automation.RouteQuestTracker, "RouteQuestTracker required")
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork required")

    oracle:ClearGeodesicCache()

    local posDeepCave = { uiMapID = 2482, instanceID = 1, x = 27.5, y = 59.8, mapX = 27.5, mapY = 59.8, coordSpace = "map" }
    local kitsLoc = { uiMapID = 2482, instanceID = 1, x = 31.3, y = 50.3, mapX = 31.3, mapY = 50.3, coordSpace = "map" }
    local openTurninLoc = { uiMapID = 2482, instanceID = 1, x = 20.56, y = 71.73, mapX = 20.56, mapY = 71.73, coordSpace = "map" }

    local rec95027 = pbg:GetQuestRecord(95027, "forever") -- Feathers in Flight
    local rec93615 = pbg:GetQuestRecord(93615, "forever") -- Kits and Cats
    local rec91696 = pbg:GetQuestRecord(91696, "forever") -- Open Season
    local g110 = qg:New():BuildFromRecords({
        [95027] = rec95027,
        [93615] = rec93615,
        [91696] = rec91696,
    })

    -- A. Stationary cave anti-oscillation: walkDetour must never re-fire for the same (48y cell, steerKey), nor inQuestArea=true
    local savedReqPath110, savedCompLen110, savedMark110, savedGT110 =
        tp.RequestPath, tp.ComputePolylineLength, eb.MarkDirty, _G.GetTime
    local savedArrSet110, savedMLSetT110, savedMLAreas110, savedMLLines110 =
        arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute
    local savedMLOv110, savedMLClr110, savedTDRef110, savedRqtOn110 =
        ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, rqt.OnPlanUpdated
    local savedEval110, savedBuild110, savedMinSpawn110 =
        guid.Evaluate, guid.BuildObjectiveAreas, guid.MinDistanceToQuestSpawns
    local savedPlan110, savedSnap110, savedLastArea110 =
        CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes

    local now110 = 1000
    _G.GetTime = function() return now110 end
    local geoReplanCount = 0
    eb.MarkDirty = function(_, r)
        if r == "geodesic_walk_replan" then geoReplanCount = geoReplanCount + 1 end
    end
    local capturedCB110 = nil
    tp.RequestPath = function(_, _, _, _, _, cb) capturedCB110 = cb; return true end
    tp.ComputePolylineLength = function() return 2200 end
    arr.SetTarget = function() end
    ml.SetTargetMarker = function() end
    ml.SetObjectiveAreas = function() end
    ml.SetRoute = function() end
    ml.SetOverlayRoute = function() end
    ml.ClearOverlayRoute = function() end
    td.Refresh = function() end
    rqt.OnPlanUpdated = function() end

    local snap110 = {
        flavor = "forever", level = 56, faction = "Alliance", position = posDeepCave,
        hearthReady = false, knownFlightNodes = {},
        activeQuests = {
            [95027] = { questID = 95027, isComplete = false, objectives = { { text = "4/9 Hyjal Owl Feather", numFulfilled = 4, numRequired = 9, finished = false } } },
            [91696] = { questID = 91696, isComplete = true, objectives = {} },
        },
    }
    local planKits = { mode = "auto", preset = "leveling", graph = g110, orderedNodes = { g110.nodes["pickup:93615"], g110.nodes["obj:95027:1"] } }
    local planOpen = { mode = "auto", preset = "leveling", graph = g110, orderedNodes = { g110.nodes["turnin:91696"], g110.nodes["obj:95027:1"] } }
    local wA = net:ToWorldPos(kitsLoc)
    local wB = net:ToWorldPos(openTurninLoc)
    local ptsA = { net:ToWorldPos(posDeepCave), wA }
    local ptsB = { net:ToWorldPos(posDeepCave), wB }

    eb._geodesicReplanKey = nil
    eb:DispatchPlan(planKits, snap110)
    assertTrue(type(capturedCB110) == "function", "Pickup A must register RequestPath callback")
    capturedCB110(ptsA, true)
    assertEq(geoReplanCount, 1, "First geodesic walk detour at cave position must trigger geodesic_walk_replan once")

    -- Switch to B, advance clock > 15s, then bounce back to A at the SAME cave cell -> must NOT re-trigger!
    eb:DispatchPlan(planOpen, snap110)
    now110 = now110 + 20
    eb:DispatchPlan(planKits, snap110)
    capturedCB110(ptsA, true)
    assertEq(geoReplanCount, 1, "Stationary ping-pong back to pickup A in same cave cell must NEVER re-trigger geodesic_walk_replan")

    -- When inside live quest area (inQuestArea=true), walkDetour must stay suppressed
    eb._geodesicReplanKey = nil
    local planFeathers = { mode = "auto", preset = "leveling", graph = g110, orderedNodes = { g110.nodes["obj:95027:1"], g110.nodes["turnin:91696"] } }
    guid.BuildObjectiveAreas = function()
        return { { questID = 95027, instanceID = 1, center = posDeepCave, steerTarget = posDeepCave } }
    end
    guid.Evaluate = function()
        return { mode = "in_area", suppress = true, target = posDeepCave, label = "In Owl Area" }
    end
    eb:DispatchPlan(planFeathers, snap110)
    assertEq(geoReplanCount, 1, "Inside quest area must never fire geodesic_walk_replan")

    -- B. Live-pin area protection in ShouldTriggerProximityPromotion
    guid.MinDistanceToQuestSpawns = function(_, _, qid)
        return (qid == 95027) and 20 or math.huge
    end
    CR.currentPlan = planFeathers
    CR.lastAreaRes = nil
    assertEq(rs:ShouldTriggerProximityPromotion(planFeathers, posDeepCave, snap110), false,
        "Must NOT demote Feathers in Flight while player is inside its live Questie pin area (despite distant static DB coord)")

    -- C. Geodesic rejection of mountain-blocked Kits and Cats (93615) in favor of closer turn-in Open Season (91696)
    guid.BuildObjectiveAreas = savedBuild110
    guid.Evaluate = savedEval110
    oracle:RecordGeodesicWalkYards(posDeepCave, kitsLoc, 1800) -- 1800 / 11.2 = 160.7s > 120s
    local planMixed = {
        mode = "auto", preset = "leveling", graph = g110,
        orderedNodes = { g110.nodes["obj:95027:1"], g110.nodes["pickup:93615"], g110.nodes["turnin:91696"] },
    }
    local nearPickups110 = td:CollectNearbyAreaPickups(planMixed, snap110, { mode = "in_area" }, { { questID = 95027, center = posDeepCave, radiusYards = 120 } })
    assertEq(nearPickups110, nil, "Mountain-blocked Kits and Cats (>120s geodesic walk) must be rejected by CollectNearbyAreaPickups")
    local mtp110 = td:FindMediumTermPickup(planMixed, snap110)
    assertTrue(mtp110 ~= nil and mtp110.questID == 91696 and mtp110.kind == "turnin" and mtp110.badge == "?",
        "With mountain-blocked Kits and Cats rejected, FindMediumTermPickup must surface ready Open Season turn-in")

    -- Restore globals & caches
    oracle:ClearGeodesicCache()
    tp.RequestPath, tp.ComputePolylineLength, eb.MarkDirty, _G.GetTime =
        savedReqPath110, savedCompLen110, savedMark110, savedGT110
    arr.SetTarget, ml.SetTargetMarker, ml.SetObjectiveAreas, ml.SetRoute =
        savedArrSet110, savedMLSetT110, savedMLAreas110, savedMLLines110
    ml.SetOverlayRoute, ml.ClearOverlayRoute, td.Refresh, rqt.OnPlanUpdated =
        savedMLOv110, savedMLClr110, savedTDRef110, savedRqtOn110
    guid.Evaluate, guid.BuildObjectiveAreas, guid.MinDistanceToQuestSpawns =
        savedEval110, savedBuild110, savedMinSpawn110
    CR.currentPlan, CR.lastSnapshot, CR.lastAreaRes =
        savedPlan110, savedSnap110, savedLastArea110
    eb._geodesicReplanKey, eb._geodesicReplanSeen, eb._geodesicReplanOrder, eb._lastGeodesicReplanAt = nil, nil, nil, nil
    eb._lastAreasKey, eb._lastAreasResult = nil, nil
end

do
    print("[Test 111] Distance-prioritized medium-term corridor: same-hub pickup allowed, closer turn-ins (including distant-index/direct) win")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local td = assert(CR.UI.TrackerDock, "TrackerDock required")

    local rec95027 = pbg:GetQuestRecord(95027, "forever") -- Feathers in Flight (finishes at 15.64, 49.99)
    local rec92433 = pbg:GetQuestRecord(92433, "forever") -- Now We're Cooking (starts at 15.64, 49.99)
    local rec93826 = pbg:GetQuestRecord(93826, "forever") -- Deal Dread to Deadwood (finishes at 21.77, 79.37)
    local rec93825 = pbg:GetQuestRecord(93825, "forever") -- Barkbound Blessings (finishes at 20.82, 79.81)
    local rec93925 = pbg:GetQuestRecord(93925, "forever") -- Beads for Brerufa (direct turnin at 20.56, 71.73)

    local recs111 = {
        [95027] = rec95027,
        [92433] = rec92433,
        [93826] = rec93826,
        [93825] = rec93825,
        [93925] = rec93925,
    }
    -- Filler quests beyond reach so Barkskin Burrow turn-ins can be placed at orderedNodes[12+]
    for fIdx = 1, 8 do
        local fid = 99810 + fIdx
        recs111[fid] = {
            questID = fid, name = "Filler " .. fIdx, minLevel = 55, questLevel = 57, zoneMapID = 2482,
            starters = { { uiMapID = 2482, instanceID = 1, x = 90.0, y = 90.0, coordSpace = "map" } },
            finishers = { { uiMapID = 2482, instanceID = 1, x = 90.0, y = 90.0, coordSpace = "map" } },
            objectives = { { index = 1, kind = "kill", locations = { { uiMapID = 2482, instanceID = 1, x = 90.0, y = 90.0, coordSpace = "map" } } } },
        }
    end
    local g111 = qg:New():BuildFromRecords(recs111)

    local posMalorne = { uiMapID = 2482, instanceID = 1, x = 30.0, y = 79.3, mapX = 30.0, mapY = 79.3, coordSpace = "map" }
    local snapCooking = {
        flavor = "forever", level = 56, faction = "Alliance", position = posMalorne,
        questLogCap = 40, questLogCount = 20, freeLogSlots = 20,
        completedQuests = {}, reputations = {}, bagItems = {},
        activeQuests = {
            [95027] = { questID = 95027, isComplete = false, objectives = { { text = "6/9 Hyjal Owl Feather", numFulfilled = 6, numRequired = 9, finished = false } } },
        },
    }

    -- 1) Now We're Cooking (same quest giver as Feathers in Flight at Elderwild) IS allowed when no closer turn-in exists
    local planOnlyCooking = {
        mode = "auto", preset = "leveling", graph = g111,
        orderedNodes = { g111.nodes["obj:95027:1"], g111.nodes["turnin:95027"], g111.nodes["pickup:92433"] },
    }
    local mtpOnly = td:FindMediumTermPickup(planOnlyCooking, snapCooking)
    assertTrue(mtpOnly ~= nil and mtpOnly.questID == 92433 and mtpOnly.kind == "pickup" and mtpOnly.badge == "!",
        "Same-hub pickup Now We're Cooking must be allowed when no closer turn-in exists (got " .. tostring(mtpOnly and mtpOnly.questID) .. ")")

    -- 2) Ready Barkskin Burrow turn-ins beyond orderedNodes[10] must be discovered and beat farther Elderwild pickup
    local snapTurninsReady = {
        flavor = "forever", level = 56, faction = "Alliance", position = posMalorne,
        questLogCap = 40, questLogCount = 20, freeLogSlots = 20,
        completedQuests = {}, reputations = {}, bagItems = {},
        activeQuests = {
            [95027] = snapCooking.activeQuests[95027],
            [93826] = { questID = 93826, isComplete = true, objectives = {} },
            [93825] = { questID = 93825, isComplete = true, objectives = {} },
        },
    }
    local longNodes = { g111.nodes["obj:95027:1"], g111.nodes["turnin:95027"], g111.nodes["pickup:92433"] }
    for fIdx = 1, 8 do
        longNodes[#longNodes + 1] = g111.nodes["obj:" .. (99810 + fIdx) .. ":1"]
    end
    longNodes[#longNodes + 1] = g111.nodes["turnin:93826"] -- index 12 (beyond MAX_SCAN = 10)
    longNodes[#longNodes + 1] = g111.nodes["turnin:93825"] -- index 13
    local planLong = { mode = "auto", preset = "leveling", graph = g111, orderedNodes = longNodes }
    local mtpTurn = td:FindMediumTermPickup(planLong, snapTurninsReady)
    assertTrue(mtpTurn ~= nil and (mtpTurn.questID == 93826 or mtpTurn.questID == 93825) and mtpTurn.kind == "turnin" and mtpTurn.badge == "?",
        "Must surface nearby ready Barkskin Burrow turn-in even beyond orderedNodes[10] (got " .. tostring(mtpTurn and mtpTurn.questID) .. ")")

    -- 2b) Distance-prioritized: when player is near Elderwild instead of Barkskin Burrow, closer same-hub pickup (92433) wins
    local posNearElderwild = { uiMapID = 2482, instanceID = 1, x = 19.0, y = 56.0, mapX = 19.0, mapY = 56.0, coordSpace = "map" }
    local snapNearElderwild = {
        flavor = "forever", level = 56, faction = "Alliance", position = posNearElderwild,
        questLogCap = 40, questLogCount = 20, freeLogSlots = 20,
        completedQuests = {}, reputations = {}, bagItems = {},
        activeQuests = snapTurninsReady.activeQuests,
    }
    local mtpCloserPickup = td:FindMediumTermPickup(planLong, snapNearElderwild)
    assertTrue(mtpCloserPickup ~= nil and mtpCloserPickup.questID == 92433 and mtpCloserPickup.kind == "pickup" and mtpCloserPickup.badge == "!",
        "When near Elderwild, closer pickup Now We're Cooking must beat farther Barkskin Burrow turn-ins (got " .. tostring(mtpCloserPickup and mtpCloserPickup.questID) .. ")")

    -- 3) Direct-turnin quest Beads for Brerufa (93925) ready at 8/8 beads (not in activeQuests) also surfaces as '?'
    local snapBeadsReady = {
        flavor = "forever", level = 56, faction = "Alliance", position = posMalorne,
        questLogCap = 40, questLogCount = 20, freeLogSlots = 20,
        completedQuests = {}, reputations = {}, bagItems = { [263439] = 8 },
        activeQuests = { [95027] = snapCooking.activeQuests[95027] },
    }
    local planBeads = {
        mode = "auto", preset = "leveling", graph = g111,
        orderedNodes = { g111.nodes["obj:95027:1"], g111.nodes["pickup:92433"], g111.nodes["turnin:93925"] },
    }
    local mtpBeads = td:FindMediumTermPickup(planBeads, snapBeadsReady)
    assertTrue(mtpBeads ~= nil and mtpBeads.questID == 93925 and mtpBeads.kind == "turnin" and mtpBeads.badge == "?",
        "Direct-turnin Beads for Brerufa at 8/8 beads must surface as '?' corridor turn-in")
end

do
    print("[Test 112] Mount Hyjal outward eastward sweep before Elderwild Hearthstone & live-spawn objective pricing")

    local CR = _G.ChronoRoute
    local pbg = assert(CR.Providers.PrebuiltGraph, "PrebuiltGraph required")
    local qg = assert(CR.Graph.QuestGraph, "QuestGraph required")
    local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse required")
    local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster required")
    local rs = assert(CR.Solver.RouteSolver, "RouteSolver required")
    local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle required")
    local guid = assert(CR.Navigation.ObjectiveAreaGuidance, "ObjectiveAreaGuidance required")

    local savedQuestieMapOvr = guid._questieMapOverride
    guid._questSpawnCache = {}
    guid._questieMapOverride = function(questID, uiMapID)
        if questID == 95027 and uiMapID == 2482 then
            return {
                { uiMapID = 2482, instanceID = 1, x = 28.0, y = 78.0, mapX = 28.0, mapY = 78.0, coordSpace = "map" },
                { uiMapID = 2482, instanceID = 1, x = 44.94, y = 74.65, mapX = 44.94, mapY = 74.65, coordSpace = "map" },
            }
        end
        return {}
    end

    local recs112 = {
        [95027] = pbg:GetQuestRecord(95027, "forever"), -- Feathers in Flight (finishes Elderwild 15.64, 49.99)
        [92433] = pbg:GetQuestRecord(92433, "forever"), -- Now We're Cooking (Elderwild 15.64, 49.99)
        [92591] = pbg:GetQuestRecord(92591, "forever"), -- Final Death (Elderwild 15.67, 54.66)
        [92449] = pbg:GetQuestRecord(92449, "forever"), -- Blight No More (completed prereq so Final Death/Now We're Cooking are open)
        [95318] = pbg:GetQuestRecord(95318, "forever"), -- Taste of Ash (46.51, 73.08; turns in 48.58, 73.54)
        [95317] = pbg:GetQuestRecord(95317, "forever"), -- Notation, Notation, Notation (46.51, 73.08; turns in 48.26, 85.72)
        [92594] = pbg:GetQuestRecord(92594, "forever"), -- Kindling, Kinda (turns in 60.10, 61.18)
        [96131] = pbg:GetQuestRecord(96131, "forever"), -- An Oldstone But An Old Friend (turns in 73.34, 81.88)
    }
    local g112 = qg:New():BuildFromRecords(recs112)
    local bindElderwild = { uiMapID = 2482, instanceID = 1, x = 15.64, y = 49.99, mapX = 15.64, mapY = 49.99, coordSpace = "map" }
    local posBurrow = { uiMapID = 2482, instanceID = 1, x = 20.5, y = 79.8, mapX = 20.5, mapY = 79.8, coordSpace = "map" }
    local posEastOwl = { uiMapID = 2482, instanceID = 1, x = 30.0, y = 78.0, mapX = 30.0, mapY = 78.0, coordSpace = "map" }
    local posOldstone = { uiMapID = 2482, instanceID = 1, x = 73.34, y = 81.88, mapX = 73.34, mapY = 81.88, coordSpace = "map" }

    local function indexOfNode(plan, id)
        for i, n in ipairs(plan and plan.orderedNodes or {}) do
            if n.id == id then return i end
        end
        return nil
    end

    -- 1) At Barkskin Burrow with Feathers 8/9 + partial Taste/Notation + completed Kindling/Oldstone + Hearth at Elderwild:
    -- must start with Feathers in Flight and finish eastern quests BEFORE returning/hearthing to Elderwild.
    local snap1 = {
        flavor = "forever", level = 57, faction = "Alliance", position = posBurrow,
        questLogCap = 40, questLogCount = 28, freeLogSlots = 12,
        hearthReady = true, hearthCooldownRemaining = 0, hearthCooldownDuration = 3600,
        hearthBindLocation = "Elderwild", hearthBindMapID = 2482, hearthBindPos = bindElderwild,
        completedQuests = { [92449] = true }, reputations = {}, bagItems = {}, knownFlightNodes = {},
        activeQuests = {
            [95027] = { questID = 95027, isComplete = false, objectives = { { text = "8/9 Hyjal Owl Feather", numFulfilled = 8, numRequired = 9, finished = false } } },
            [95318] = { questID = 95318, isComplete = false, objectives = { { text = "11/12 Ashen Acolyte slain", numFulfilled = 11, numRequired = 12, finished = false } } },
            [95317] = { questID = 95317, isComplete = false, objectives = { { text = "6/12 Fel Ash Notes", numFulfilled = 6, numRequired = 12, finished = false } } },
            [92594] = { questID = 92594, isComplete = true, objectives = {} },
            [96131] = { questID = 96131, isComplete = true, objectives = {} },
        },
    }
    oracle:ClearCache()
    local col1 = lc:Collapse(g112, snap1, {})
    local clu1 = sc:Build(col1, false)
    local plan1 = rs:CreateSolveJob(col1, clu1, snap1, { mode = "auto", autoPreset = "leveling" }, oracle):RunToCompletion()
    local head1 = plan1.orderedNodes and plan1.orderedNodes[1]
    assertTrue(head1 ~= nil and head1.id == "obj:95027:1",
        "Must finish 8/9 Feathers in Flight first (got " .. tostring(head1 and head1.id) .. ")")
    local idxCooking1 = indexOfNode(plan1, "pickup:92433") or 999
    local idxFinalDeath1 = indexOfNode(plan1, "pickup:92591") or 999
    local idxTurnFeathers1 = indexOfNode(plan1, "turnin:95027") or 999
    local firstElderwild1 = math.min(idxCooking1, idxFinalDeath1, idxTurnFeathers1)
    assertTrue((indexOfNode(plan1, "obj:95318:1") or 999) < firstElderwild1,
        "Taste of Ash (11/12) must come before Elderwild hearth/turn-in")
    assertTrue((indexOfNode(plan1, "obj:95317:1") or 999) < firstElderwild1,
        "Notation (6/12) must come before Elderwild hearth/turn-in")
    local planOrder1 = {}
    for _, n in ipairs(plan1.orderedNodes or {}) do planOrder1[#planOrder1 + 1] = n.id end
    local planOrder1Str = table.concat(planOrder1, ", ")
    assertTrue((indexOfNode(plan1, "turnin:92594") or 999) < firstElderwild1,
        "Kindling turn-in must come before Elderwild hearth/turn-in; order=" .. planOrder1Str)
    assertTrue((indexOfNode(plan1, "turnin:96131") or 999) < firstElderwild1,
        "Oldstone turn-in must come before Elderwild hearth/turn-in")

    -- 2) After Feathers reaches 9/9 (complete) while eastern partial/turn-ins still remain: STILL sweep east before Elderwild!
    local snap2 = {
        flavor = "forever", level = 57, faction = "Alliance", position = posEastOwl,
        questLogCap = 40, questLogCount = 28, freeLogSlots = 12,
        hearthReady = true, hearthCooldownRemaining = 0, hearthCooldownDuration = 3600,
        hearthBindLocation = "Elderwild", hearthBindMapID = 2482, hearthBindPos = bindElderwild,
        completedQuests = { [92449] = true }, reputations = {}, bagItems = {}, knownFlightNodes = {},
        activeQuests = {
            [95027] = { questID = 95027, isComplete = true, objectives = { { text = "9/9 Hyjal Owl Feather", numFulfilled = 9, numRequired = 9, finished = true } } },
            [95318] = snap1.activeQuests[95318],
            [95317] = snap1.activeQuests[95317],
            [92594] = snap1.activeQuests[92594],
            [96131] = snap1.activeQuests[96131],
        },
    }
    oracle:ClearCache()
    local col2 = lc:Collapse(g112, snap2, {})
    local clu2 = sc:Build(col2, false)
    local plan2 = rs:CreateSolveJob(col2, clu2, snap2, { mode = "auto", autoPreset = "leveling" }, oracle):RunToCompletion()
    local idxCooking2 = indexOfNode(plan2, "pickup:92433") or 999
    local idxFinalDeath2 = indexOfNode(plan2, "pickup:92591") or 999
    local idxTurnFeathers2 = indexOfNode(plan2, "turnin:95027") or 999
    local firstElderwild2 = math.min(idxCooking2, idxFinalDeath2, idxTurnFeathers2)
    assertTrue((indexOfNode(plan2, "obj:95318:1") or 999) < firstElderwild2,
        "Once Feathers hits 9/9, Taste of Ash must STILL come before Elderwild hearth")
    assertTrue((indexOfNode(plan2, "turnin:96131") or 999) < firstElderwild2,
        "Once Feathers hits 9/9, Oldstone turn-in must STILL come before Elderwild hearth")

    -- 3) Once eastern quests are done and player is at Oldstone (73.34, 81.88), Hearth back to Elderwild triggers!
    local snap3 = {
        flavor = "forever", level = 57, faction = "Alliance", position = posOldstone,
        questLogCap = 40, questLogCount = 24, freeLogSlots = 16,
        hearthReady = true, hearthCooldownRemaining = 0, hearthCooldownDuration = 3600,
        hearthBindLocation = "Elderwild", hearthBindMapID = 2482, hearthBindPos = bindElderwild,
        completedQuests = { [92449] = true, [95318] = true, [95317] = true, [92594] = true, [96131] = true },
        reputations = {}, bagItems = {}, knownFlightNodes = {},
        activeQuests = {
            [95027] = snap2.activeQuests[95027],
        },
    }
    oracle:ClearCache()
    local col3 = lc:Collapse(g112, snap3, {})
    local clu3 = sc:Build(col3, false)
    local plan3 = rs:CreateSolveJob(col3, clu3, snap3, { mode = "auto", autoPreset = "leveling" }, oracle):RunToCompletion()
    local head3 = plan3.orderedNodes and plan3.orderedNodes[1]
    assertTrue(head3 ~= nil and (head3.questID == 95027 or head3.questID == 92433 or head3.questID == 92591),
        "At Oldstone after finishing east sweep, route must head back to Elderwild (got " .. tostring(head3 and head3.id) .. ")")
    local jBack = oracle:PlanJourney(posOldstone, head3.locations[1], snap3)
    assertEq(jBack.mode, "hearth", "Return from Oldstone to Elderwild must use Hearthstone")

    -- 4) PolishOrderWith2Opt must allow displacing a 'hearth' Step 1 (not blocked by preservesLocalHead)
    local polishInput = {
        g112.nodes["pickup:92433"],
        g112.nodes["turnin:95027"],
        g112.nodes["turnin:96131"],
    }
    local colPol = lc:Collapse(g112, snap2, {})
    local polished = rs:PolishOrderWith2Opt(polishInput, posBurrow, colPol, snap2, oracle)
    assertEq(polished[1].id, "turnin:96131",
        "PolishOrderWith2Opt must move Oldstone turn-in ahead of Hearthstone Elderwild cluster (got " .. tostring(polished[1] and polished[1].id) .. ")")

    -- 5) StabilizePlan must break a stale committed Elderwild Hearthstone head (pickup:92433) in favor of the fresh local sweep
    local sig112 = "auto|leveling|recommended||"
    local prevCommitted112 = {
        mode = "auto", preset = "leveling", modeSignature = sig112, originInstanceID = 1,
        activeQuestIDs = { 95027, 95318, 95317, 92594, 96131 },
        orderedNodes = {
            { id = "pickup:92433", kind = "pickup", questID = 92433 },
            { id = "pickup:92591", kind = "pickup", questID = 92591 },
            { id = "obj:95027:1", kind = "objective", questID = 95027 },
        },
    }
    plan1.modeSignature = sig112
    local stab112 = rs:StabilizePlan(prevCommitted112, plan1, col1, snap1, { oracle = oracle, modeSignature = sig112 })
    assertEq(stab112.orderedNodes[1].id, "obj:95027:1",
        "StabilizePlan must drop stale committed intra-zone Hearthstone head (pickup:92433) for fresh local sweep (got " .. tostring(stab112.orderedNodes[1] and stab112.orderedNodes[1].id) .. ")")

    guid._questieMapOverride = savedQuestieMapOvr
    guid._questSpawnCache = {}
    oracle:ClearCache()
end

print("ALL CHRONOROUTE TESTS PASSED")
