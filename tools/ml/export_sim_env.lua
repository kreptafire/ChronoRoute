-- Headless ChronoRoute Forever Connected-Graph Environment Exporter for Offline ML Training & Zone Simulation.
-- Usage: lua.exe tools/ml/export_sim_env.lua [--out=path/to/sim_env.json]

local outPath = nil
for _, a in ipairs(arg or {}) do
    local m = tostring(a):match("^%-%-out=(.+)$")
    if m then outPath = m end
end
if not outPath then
    outPath = "tools/ml/.cache/sim_env.json"
end

-- Minimal WoW API shim for headless loading
_G.ChronoRoute = nil
_G.LibStub = nil
_G.SlashCmdList = {}
_G.SLASH_CHRONOROUTE1 = nil
_G.GetBuildInfo = function() return "1.14.0", "1", "Jan 1", 16001 end
_G.GetTime = function() return 1000 end
_G.UnitLevel = function() return 56 end
_G.UnitFactionGroup = function() return "Alliance" end
_G.UnitRace = function() return "Night Elf", "NightElf" end
_G.UnitClass = function() return "Druid", "DRUID", 11 end
_G.UnitXP = function() return 10000 end
_G.UnitXPMax = function() return 100000 end
_G.GetLocale = function() return "enUS" end
_G.InCombatLockdown = function() return false end
_G.UnitIsDeadOrGhost = function() return false end
_G.IsMounted = function() return true end
_G.C_QuestLog = {
    GetMaxNumQuestsCanAccept = function() return 40 end,
    IsQuestFlaggedCompleted = function() return false end,
    GetNumQuestLogEntries = function() return 0 end,
}

local function LoadFile(path)
    local fn, err = loadfile(path)
    if not fn then error("Failed to load " .. path .. ": " .. tostring(err)) end
    return fn("ChronoRoute", _G.ChronoRoute)
end

local tocFile = assert(io.open("ChronoRoute.toc", "r"), "Run from ChronoRoute root directory")
local tocContent = tocFile:read("*a")
tocFile:close()

for line in tocContent:gmatch("[^\r\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
        local norm = trimmed:gsub("\\", "/")
        if norm:match("%.lua$") then
            LoadFile(norm)
        end
    end
end

local CR = assert(_G.ChronoRoute, "ChronoRoute namespace failed to load")
local net = CR.Navigation.TravelNetwork
local oracle = CR.Navigation.TravelOracle
local qg = CR.Graph.QuestGraph
local lc = CR.Graph.LiveCollapse
local rs = CR.Solver.RouteSolver
local cm = CR.Solver.CostModel

local TARGET_ZONES = {
    { uiMapID = 2482, name = "Mount Hyjal",       level = 58, hearth = { x = 15.7, y = 54.7 } },
    { uiMapID = 1448, name = "Felwood",           level = 52, hearth = { x = 62.5, y = 24.2 } },
    { uiMapID = 1449, name = "Un'Goro Crater",    level = 52, hearth = { x = 45.2, y = 5.8  } },
    { uiMapID = 1451, name = "Silithus",          level = 57, hearth = { x = 50.6, y = 34.5 } },
    { uiMapID = 1446, name = "Tanaris",           level = 46, hearth = { x = 51.0, y = 29.3 } },
    { uiMapID = 1452, name = "Winterspring",      level = 57, hearth = { x = 62.3, y = 36.6 } },
    { uiMapID = 1444, name = "Feralas",           level = 45, hearth = { x = 30.2, y = 43.2 } },
    { uiMapID = 1423, name = "Eastern Plaguelands", level = 56, hearth = { x = 81.6, y = 59.3 } },
}

local function JsonEscape(s)
    s = tostring(s or "")
    s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", ""):gsub("\t", "\\t")
    return '"' .. s .. '"'
end

local function Round(v, dec)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return 0 end
    local m = 10 ^ (dec or 3)
    return math.floor(v * m + 0.5) / m
end

local function IsFiniteNum(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function SortedKeys(t)
    local keys = {}
    for k in pairs(t or {}) do
        keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
        if type(a) == "number" and type(b) == "number" then return a < b end
        return tostring(a) < tostring(b)
    end)
    return keys
end

local zoneOutputs = {}

for _, zMeta in ipairs(TARGET_ZONES) do
    local uiMapID = zMeta.uiMapID
    local instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(uiMapID)) or 1
    local hearthPos = {
        uiMapID = uiMapID, instanceID = instID,
        x = zMeta.hearth.x, y = zMeta.hearth.y,
        mapX = zMeta.hearth.x, mapY = zMeta.hearth.y,
        coordSpace = "map",
    }
    local snap = {
        flavor = "forever",
        level = zMeta.level,
        faction = "Alliance",
        raceID = 4, raceFile = "NightElf", raceMask = 8,
        classFile = "DRUID",
        xpPct = 0.25,
        position = hearthPos,
        hearthBindPos = hearthPos,
        hearthReady = false,
        knownFlightNodes = {},
        completedQuests = {},
        activeQuests = {},
        reputations = {},
        skills = {},
        travelSpeedYPS = 11.2,
        questLogCap = 40,
        questLogCount = 8,
        freeLogSlots = 32,
    }
    local records = CR.Providers.Registry:CollectQuests(snap, { fullGraph = false, zones = { uiMapID } })
    local graph = qg:New():BuildFromRecords(records)
    local col = lc:Collapse(graph, snap, { allowRepeatable = false })

    local exportedQuests = {}
    local validQSet = {}
    for _, qID in ipairs(SortedKeys(graph.quests)) do
        local rec = graph.quests[qID]
        if rec and not rec.isDungeon and not rec.isRepeatable
            and not rec.isInteriorFinisher and not rec.hasInteriorFinisher and not rec.hasMissingFinisher
            and not (col.prunedReasons and col.prunedReasons[qID])
        then
            local pNode = graph.nodes["pickup:" .. qID]
            local tNode = graph.nodes["turnin:" .. qID]
            if pNode and tNode and pNode.locations and #pNode.locations > 0 and tNode.locations and #tNode.locations > 0 then
                local pLoc = pNode.locations[1]
                local tLoc = tNode.locations[1]
                if (not pLoc.uiMapID or pLoc.uiMapID == uiMapID) and (not tLoc.uiMapID or tLoc.uiMapID == uiMapID) then
                    validQSet[qID] = true
                end
            end
        end
    end

    local nodeList = {}
    local nodeIndexByID = {}
    local locList = {}
    local locIndexByKey = {}

    local function internLoc(l)
        if not l or not IsFiniteNum(l.x) or not IsFiniteNum(l.y) then return nil end
        local mx = l.mapX or l.x
        local my = l.mapY or l.y
        if not IsFiniteNum(mx) or not IsFiniteNum(my) then return nil end
        local m = l.uiMapID or uiMapID
        local key = string.format("%d:%.2f:%.2f", m, mx, my)
        if not locIndexByKey[key] then
            local idx = #locList + 1
            locIndexByKey[key] = idx
            locList[idx] = {
                uiMapID = m,
                instanceID = l.instanceID or instID,
                x = mx,
                y = my,
                mapX = mx,
                mapY = my,
                coordSpace = l.coordSpace or "map",
            }
        end
        return locIndexByKey[key]
    end

    local hearthLocIdx = internLoc(hearthPos)

    for _, qID in ipairs(SortedKeys(validQSet)) do
        local rec = graph.quests[qID]
        local pNode = graph.nodes["pickup:" .. qID]
        local tNode = graph.nodes["turnin:" .. qID]
        local pIdx = internLoc(pNode.locations[1])
        local tIdx = internLoc(tNode.locations[1])
        if pIdx and tIdx then
            local obIds = {}
            local validObs = {}
            for oi, ob in ipairs(rec.objectives or {}) do
                local nid = "obj:" .. qID .. ":" .. tostring(ob.index or oi)
                local oNode = graph.nodes[nid]
                if oNode and oNode.locations and #oNode.locations > 0 then
                    local oLoc = oNode.locations[1]
                    if not oLoc.uiMapID or oLoc.uiMapID == uiMapID then
                        local oLocIdx = internLoc(oLoc)
                        if oLocIdx then
                            local targetIDs = {}
                            local seenT = {}
                            for _, l in ipairs(oNode.locations or {}) do
                                local tid = l.npcID or l.objID or l.targetID or l.id
                                if type(tid) == "number" and tid > 0 and not seenT[tid] then
                                    seenT[tid] = true
                                    targetIDs[#targetIDs + 1] = tid
                                end
                            end
                            local ni = #nodeList + 1
                            nodeIndexByID[nid] = ni
                            nodeList[ni] = {
                                id = nid, kind = "objective", qID = qID,
                                locIdx = oLocIdx, workSec = Round(oNode.estimatedWorkSeconds or 45, 2),
                                targetIDs = targetIDs,
                                itemID = ob.itemID or 0,
                            }
                            obIds[#obIds + 1] = ni
                            validObs[#validObs + 1] = nid
                        end
                    end
                end
            end
            local pNi = #nodeList + 1
            nodeIndexByID[pNode.id] = pNi
            nodeList[pNi] = {
                id = pNode.id, kind = "pickup", qID = qID,
                locIdx = pIdx, workSec = Round(pNode.estimatedWorkSeconds or 3, 2),
                npcID = (pNode.locations[1] and (pNode.locations[1].npcID or pNode.locations[1].id)) or 0,
            }
            local tNi = #nodeList + 1
            nodeIndexByID[tNode.id] = tNi
            nodeList[tNi] = {
                id = tNode.id, kind = "turnin", qID = qID,
                locIdx = tIdx, workSec = Round(tNode.estimatedWorkSeconds or 3, 2),
                npcID = (tNode.locations[1] and (tNode.locations[1].npcID or tNode.locations[1].id)) or 0,
            }

            local prereqAll = {}
            for _, pid in ipairs(rec.prereqAll or {}) do
                if validQSet[pid] then prereqAll[#prereqAll + 1] = pid end
            end
            local prereqAny = {}
            for _, pid in ipairs(rec.prereqAny or {}) do
                if validQSet[pid] then prereqAny[#prereqAny + 1] = pid end
            end
            local unlocks = {}
            for _, cid in ipairs((graph.unlocks and graph.unlocks[qID]) or {}) do
                if validQSet[cid] then unlocks[#unlocks + 1] = cid end
            end
            exportedQuests[#exportedQuests + 1] = {
                qID = qID,
                name = rec.name or ("Quest " .. qID),
                minLevel = rec.minLevel or zMeta.level,
                questLevel = rec.questLevel or zMeta.level,
                rewardXP = rec.rewardXP or 0,
                isElite = rec.isElite == true,
                isDirectTurnin = rec.isDirectTurnin == true,
                downstreamCount = rec.downstreamCount or #unlocks,
                prereqAll = prereqAll,
                prereqAny = prereqAny,
                unlocks = unlocks,
                pickupNode = pNi,
                turninNode = tNi,
                objNodes = obIds,
            }
        end
    end

    -- Compute exact overlap pairs among valid quest nodes
    local synergies = {}
    for _, q in ipairs(exportedQuests) do
        local qRec = graph.quests[q.qID]
        for _, oNode in ipairs(nodeList) do
            if oNode.kind == "objective" and oNode.qID ~= q.qID then
                local kind, save = rs:ComputePickupObjectiveOverlap(qRec, graph.nodes[oNode.id], graph)
                if kind and save and save > 0 then
                    synergies[#synergies + 1] = {
                        pQID = q.qID,
                        oNodeID = oNode.id,
                        kind = kind,
                        saveSec = Round(save, 2),
                    }
                end
            end
        end
    end

    -- Precompute exact geodesic walk seconds & Euclidean planar yards between all unique zone locations
    oracle:ClearCache(true, true)
    local walkSecRows = {}
    local walkDistRows = {}
    local nLoc = #locList
    for i = 1, nLoc do
        local rowS = {}
        local rowD = {}
        local a = locList[i]
        for j = 1, nLoc do
            if i == j then
                rowS[j] = 0
                rowD[j] = 0
            else
                local b = locList[j]
                local sec, mode = oracle:EstimateTravelSeconds(a, b, snap)
                if mode ~= "walk" then
                    sec = sec
                end
                local dx = (a.mapX - b.mapX) * 40
                local dy = (a.mapY - b.mapY) * 40
                local planarD = math.sqrt(dx * dx + dy * dy)
                rowS[j] = Round(sec or (planarD / 11.2), 2)
                rowD[j] = Round(planarD, 1)
            end
        end
        walkSecRows[i] = rowS
        walkDistRows[i] = rowD
    end

    zoneOutputs[#zoneOutputs + 1] = {
        uiMapID = uiMapID,
        name = zMeta.name,
        level = zMeta.level,
        hearthLocIdx = hearthLocIdx,
        quests = exportedQuests,
        nodes = nodeList,
        locs = locList,
        synergies = synergies,
        walkSec = walkSecRows,
        planarDist = walkDistRows,
    }
    io.stderr:write(string.format("Exported %s (%d): %d quests, %d nodes, %d unique locs, %d synergies\n",
        zMeta.name, uiMapID, #exportedQuests, #nodeList, #locList, #synergies))
end

-- Serialize JSON
local out = {}
local function w(s) out[#out + 1] = s end
local function encNumArr(arr, prec)
    local parts = {}
    for i = 1, #arr do parts[i] = tostring(prec and Round(arr[i], prec) or arr[i]) end
    return "[" .. table.concat(parts, ",") .. "]"
end

w('{\n"generatedAt":"offline_export",\n"zones":[\n')
for zi, z in ipairs(zoneOutputs) do
    if zi > 1 then w(",\n") end
    w("  {\n")
    w(string.format('    "uiMapID":%d,"name":%s,"level":%d,"hearthLocIdx":%d,\n',
        z.uiMapID, JsonEscape(z.name), z.level, z.hearthLocIdx - 1))

    w('    "locs":[')
    for li, l in ipairs(z.locs) do
        if li > 1 then w(",") end
        w(string.format('{"x":%.2f,"y":%.2f}', l.mapX, l.mapY))
    end
    w("],\n")

    w('    "nodes":[\n')
    for ni, n in ipairs(z.nodes) do
        if ni > 1 then w(",\n") end
        w(string.format('      {"id":%s,"kind":%s,"qID":%d,"locIdx":%d,"workSec":%.2f,"npcID":%d,"itemID":%d,"targetIDs":%s}',
            JsonEscape(n.id), JsonEscape(n.kind), n.qID, n.locIdx - 1, n.workSec, n.npcID or 0, n.itemID or 0, encNumArr(n.targetIDs or {})))
    end
    w('\n    ],\n')

    w('    "quests":[\n')
    for qi, q in ipairs(z.quests) do
        if qi > 1 then w(",\n") end
        local obZero = {}
        for k, v in ipairs(q.objNodes) do obZero[k] = v - 1 end
        w(string.format('      {"qID":%d,"name":%s,"minLevel":%d,"questLevel":%d,"rewardXP":%d,"isElite":%s,"isDirectTurnin":%s,"downstreamCount":%d,"pickupNode":%d,"turninNode":%d,"objNodes":%s,"prereqAll":%s,"prereqAny":%s,"unlocks":%s}',
            q.qID, JsonEscape(q.name), q.minLevel, q.questLevel, q.rewardXP,
            q.isElite and "true" or "false", q.isDirectTurnin and "true" or "false",
            q.downstreamCount, q.pickupNode - 1, q.turninNode - 1,
            encNumArr(obZero), encNumArr(q.prereqAll), encNumArr(q.prereqAny), encNumArr(q.unlocks)))
    end
    w('\n    ],\n')

    w('    "synergies":[\n')
    for si, s in ipairs(z.synergies) do
        if si > 1 then w(",\n") end
        w(string.format('      {"pQID":%d,"oNodeID":%s,"kind":%s,"saveSec":%.2f}',
            s.pQID, JsonEscape(s.oNodeID), JsonEscape(s.kind), s.saveSec))
    end
    w('\n    ],\n')

    w('    "walkSec":[')
    for ri, row in ipairs(z.walkSec) do
        if ri > 1 then w(",") end
        w(encNumArr(row, 2))
    end
    w("],\n")

    w('    "planarDist":[')
    for ri, row in ipairs(z.planarDist) do
        if ri > 1 then w(",") end
        w(encNumArr(row, 1))
    end
    w("]\n  }")
end
w("\n]}\n")

local dir = outPath:match("^(.*)[/\\][^/\\]+$")
if dir and dir ~= "" then
    os.execute(('mkdir "%s" 2>nul'):format(dir:gsub("/", "\\")))
end
local f = assert(io.open(outPath, "w"), "Could not open " .. outPath)
f:write(table.concat(out))
f:close()
io.stderr:write("Wrote " .. outPath .. "\n")
