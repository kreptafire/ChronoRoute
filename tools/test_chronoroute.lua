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
                else
                    sharedList[#sharedList + 1] = norm
                end
                local check = io.open(norm, "r")
                assertTrue(check ~= nil, "TOC references missing file: " .. norm)
                check:close()
            end
        end
        assertEq(dataCount, 1, entry.file .. " must load exactly 1 flavor prebuilt graph")
        assertTrue(#sharedList >= 16, entry.file .. " must list all core modules")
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

print("ALL CHRONOROUTE TESTS PASSED")
