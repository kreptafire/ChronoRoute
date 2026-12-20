-- Headless Lua 5.1 Multi-Scale Quest-Loop & Movement Telemetry Simulator
-- Exercises the REAL ChronoRoute addon stack (ChronoNav 1536x1536 CNH1 + tiles,
-- Graph_Forever, LiveCollapse, SpatialCluster, TravelOracle, CostModel, Scoring,
-- NeuralScorer, HorizonOrchestrator, RouteSolver, DungeonPrep, Automation).
--
-- Usage (run from ChronoRoute addon root):
--   lua.exe tools/sim_multiscale_loops.lua [--scale=all|micro|meso|macro] [--json=out.json] [--verbose] [--compare-full-solve]

local optScale = "all"
local optJson = nil
local optVerbose = false
local optCompareFull = false
local optOnly = nil
local optNo3D = false
local optWeights = nil
for _, a in ipairs(arg or {}) do
    local s = tostring(a)
    local sc = s:match("^%-%-scale=(.+)$")
    if sc then optScale = sc end
    local jp = s:match("^%-%-json=(.+)$")
    if jp then optJson = jp end
    local ol = s:match("^%-%-only=(.+)$")
    if ol then optOnly = ol:lower() end
    local wt = s:match("^%-%-weights=(.+)$")
    if wt then optWeights = wt end
    if s == "--verbose" then optVerbose = true end
    if s == "--compare-full-solve" then optCompareFull = true end
    if s == "--no-3d" then optNo3D = true end
end

-- =========================================================================
-- 1. Headless WoW API shim & addon loader
-- =========================================================================
_G.ChronoRoute = nil
_G.LibStub = nil
_G.ChronoRouteDB = {
    enabled = true,
    autoEnabled = true,
    navEngine = "chrononav",
    unifiedNavMetric = true,
    pathSafety = 0.5,
    pathSafetyAuto = true,
    solverPolicy = "neural",
    solverBudgetMs = 2.5,
    includeClassQuests = true,
    includeProfessions = true,
    includePvPQuests = false,
}
_G.ChronoRouteCharDB = {
    knownFlightNodes = {},
    completedRepeatableQuests = {},
    skippedSteps = {},
    targetQuests = {},
}
_G.ChronoNavData = {}
_G.ChronoNavMacroHubs = nil
_G.SlashCmdList = {}
_G.strmatch = string.match
_G.strfind = string.find
_G.strsub = string.sub
_G.strbyte = string.byte
_G.strchar = string.char
_G.strlen = string.len
_G.strgsub = string.gsub
_G.tinsert = table.insert
_G.tremove = table.remove
_G.tconcat = table.concat
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

local simNowSec = 1000.0
_G.GetTime = function() return simNowSec end
_G.debugprofilestop = function() return os.clock() * 1000 end
_G.GetBuildInfo = function() return "1.14.0", "1", "Jan 1", 16001 end
_G.GetLocale = function() return "enUS" end
_G.InCombatLockdown = function() return false end
_G.UnitIsDeadOrGhost = function() return false end
_G.UnitIsGhost = function() return false end
_G.UnitIsDead = function() return false end
_G.UnitOnTaxi = function() return false end
_G.IsMounted = function() return false end
_G.GetMaxPlayerLevel = function() return 60 end
_G.CreateFrame = nil
_G.UIParent = nil

local activeUnitSnap = {
    level = 1,
    faction = "Alliance",
    race = "Human",
    raceFile = "Human",
    className = "Warrior",
    classFile = "WARRIOR",
    classID = 1,
    xp = 0,
    xpMax = 400,
    completedQuests = {},
    activeQuests = {},
}
_G.UnitLevel = function() return activeUnitSnap.level end
_G.UnitFactionGroup = function() return activeUnitSnap.faction end
_G.UnitRace = function() return activeUnitSnap.race, activeUnitSnap.raceFile end
_G.UnitClass = function() return activeUnitSnap.className, activeUnitSnap.classFile, activeUnitSnap.classID end
_G.UnitXP = function() return activeUnitSnap.xp or 0 end
_G.UnitXPMax = function() return activeUnitSnap.xpMax or 400 end
_G.C_QuestLog = {
    GetMaxNumQuestsCanAccept = function() return 40 end,
    IsQuestFlaggedCompleted = function(qid) return activeUnitSnap.completedQuests[qid] == true end,
    GetNumQuestLogEntries = function() return 0 end,
}

local function loadLua(path)
    local fn, err = loadfile(path)
    if not fn then error("Failed to load " .. path .. ": " .. tostring(err)) end
    return fn("ChronoRoute", _G.ChronoRoute)
end

local tileChunksByMap = {}
do
    local f = assert(io.open("ChronoRoute.toc", "r"), "Run from ChronoRoute addon root")
    local content = f:read("*a")
    f:close()
    for line in content:gmatch("[^\r\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if t ~= "" and t:sub(1, 1) ~= "#" then
            local norm = t:gsub("\\", "/")
            local cnMap = norm:match("^Data/ChronoNav/Map(%d+)/Tiles_%d+_%d+%.lua$")
            if cnMap then
                local mid = tonumber(cnMap)
                tileChunksByMap[mid] = tileChunksByMap[mid] or {}
                tileChunksByMap[mid][#tileChunksByMap[mid] + 1] = norm
            elseif norm:match("^Data/ChronoNav/Map(%d+)/Hierarchy_%d+%.lua$") or norm == "Data/ChronoNav/MacroHubTable.lua" or norm == "Data/ChronoNav/PoiDistanceTable.lua" then
                loadLua(norm)
            elseif norm:match("%.lua$")
                and not norm:match("^UI/")
                and not norm:match("^Libs/LibAPR")
                and not norm:match("^Core/EventBus%.lua$")
            then
                local ok = io.open(norm, "r")
                if ok then
                    ok:close()
                    if norm == "Data/ModelWeights.lua" and optWeights then
                        loadLua(optWeights)
                    else
                        loadLua(norm)
                    end
                end
            end
        end
    end
end

local CR = assert(_G.ChronoRoute, "ChronoRoute failed to load")
local cn = assert(CR.ChronoNav, "ChronoNav missing")
local net = assert(CR.Navigation.TravelNetwork, "TravelNetwork missing")
local qg = assert(CR.Graph.QuestGraph, "QuestGraph missing")
local lc = assert(CR.Graph.LiveCollapse, "LiveCollapse missing")
local sc = assert(CR.Graph.SpatialCluster, "SpatialCluster missing")
local oracle = assert(CR.Navigation.TravelOracle, "TravelOracle missing")
local cm = assert(CR.Solver.CostModel, "CostModel missing")
local scoring = assert(CR.Solver.Scoring, "Scoring missing")
local rs = assert(CR.Solver.RouteSolver, "RouteSolver missing")
local ro = assert(CR.Solver.RouteOptions, "RouteOptions missing")
local hr = CR.Automation and CR.Automation.HearthstoneRouting
local vr = CR.Automation and CR.Automation.VendorRouting

-- Wire LibDeflate for offline ChronoNav chunk decompression
local libDef = _G.LibStub and _G.LibStub("LibDeflate", true)
if not libDef then
    local f = io.open("../LiteMount/Libs/LibDeflate/LibDeflate.lua", "r")
    if f then
        f:close()
        dofile("../LiteMount/Libs/LibDeflate/LibDeflate.lua")
        libDef = _G.LibStub and _G.LibStub("LibDeflate", true)
    end
end
assert(libDef, "LibDeflate required for offline ChronoNav")
do
    local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local b64dec = {}
    for i = 1, #b64chars do b64dec[b64chars:byte(i)] = i - 1 end
    local function dec64(s)
        local out, n, i = {}, #s, 1
        while i <= n do
            local a = b64dec[s:byte(i)] or 0
            local b = b64dec[s:byte(i + 1)] or 0
            local c = s:byte(i + 2)
            local d = s:byte(i + 3)
            out[#out + 1] = string.char(a * 4 + math.floor(b / 16))
            if c and c ~= 61 then
                local cv = b64dec[c] or 0
                out[#out + 1] = string.char((b % 16) * 16 + math.floor(cv / 4))
                if d and d ~= 61 then
                    local dv = b64dec[d] or 0
                    out[#out + 1] = string.char((cv % 4) * 64 + dv)
                end
            end
            i = i + 4
        end
        return table.concat(out)
    end
    cn._DecompressBase64Zlib = function(b64)
        local raw = dec64(b64)
        return raw and libDef:DecompressZlib(raw)
    end
end

-- Initialize Config cleanly
if CR.Config and CR.Config.Init then CR.Config:Init() end
CR.Config:Set("navEngine", "chrononav")
CR.Config:Set("unifiedNavMetric", true)
CR.Config:Set("pathSafety", 0.5)
_G.ChronoRouteDB.pathSafetyAuto = true

-- Track which tile chunks we've already loaded (lazy tile loader for 3D ground-truth checks)
local loadedChunksByMap = {}
local loadedChunkIdx = {}
local function ensureTilesForWorldPoints(instID, pts)
    local chunkList = tileChunksByMap[instID]
    if not chunkList then return end
    loadedChunksByMap[instID] = loadedChunksByMap[instID] or {}
    loadedChunkIdx[instID] = loadedChunkIdx[instID] or 0
    if loadedChunkIdx[instID] >= #chunkList then return end
    _G.ChronoNavData[instID] = _G.ChronoNavData[instID] or {}
    local tRoot = _G.ChronoNavData[instID].tiles or {}
    local TILE_SIZE = 533.33333
    local needed = {}
    for _, p in ipairs(pts or {}) do
        if p and type(p.x) == "number" and type(p.y) == "number" then
            local tx = math.floor(32 - (p.x / TILE_SIZE))
            local ty = math.floor(32 - (p.y / TILE_SIZE))
            local key = ty .. "_" .. tx
            if not tRoot[key] then
                needed[key] = true
            end
        end
    end
    if not next(needed) then return end
    while loadedChunkIdx[instID] < #chunkList do
        local stillMissing = false
        tRoot = _G.ChronoNavData[instID].tiles or {}
        for k in pairs(needed) do
            if not tRoot[k] then
                stillMissing = true
                break
            end
        end
        if not stillMissing then break end
        loadedChunkIdx[instID] = loadedChunkIdx[instID] + 1
        local path = chunkList[loadedChunkIdx[instID]]
        if not loadedChunksByMap[instID][path] then
            loadedChunksByMap[instID][path] = true
            local fn = assert(loadfile(path))
            fn()
        end
    end
end

-- Helper tables
local XP_TO_NEXT = {
    400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600,
    8800, 10100, 11400, 12900, 14400, 16000, 17700, 19400, 21300, 23200,
    25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400,
    50800, 54500, 58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700,
    95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500,
    153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800, 217000,
}

local RACE_META = {
    Human    = { raceID = 1, raceFile = "Human",    raceMask = 1, faction = "Alliance" },
    Dwarf    = { raceID = 3, raceFile = "Dwarf",    raceMask = 4, faction = "Alliance" },
    NightElf = { raceID = 4, raceFile = "NightElf", raceMask = 8, faction = "Alliance" },
    Orc      = { raceID = 2, raceFile = "Orc",      raceMask = 2, faction = "Horde" },
    Undead   = { raceID = 5, raceFile = "Scourge",  raceMask = 16, faction = "Horde" },
    Tauren   = { raceID = 6, raceFile = "Tauren",   raceMask = 32, faction = "Horde" },
    Skyborne = { raceID = 34, raceFile = "Skyborne", raceMask = 4294967296, faction = "Alliance" },
}

local CLASS_META = {
    WARRIOR = { id = 1, name = "Warrior", mask = 1 },
    PALADIN = { id = 2, name = "Paladin", mask = 2 },
    HUNTER  = { id = 3, name = "Hunter",  mask = 4 },
    ROGUE   = { id = 4, name = "Rogue",   mask = 8 },
    PRIEST  = { id = 5, name = "Priest",  mask = 16 },
    SHAMAN  = { id = 7, name = "Shaman",  mask = 64 },
    MAGE    = { id = 8, name = "Mage",    mask = 128 },
    WARLOCK = { id = 9, name = "Warlock", mask = 256 },
    DRUID   = { id = 11, name = "Druid",  mask = 1024 },
}

local function speedFor(level, classFile)
    if level >= 60 then return 14.0 end
    if level >= 40 then return 11.2 end
    if level >= 20 and (classFile == "DRUID" or classFile == "SHAMAN" or classFile == "HUNTER") then
        return 9.8
    end
    return 7.0
end

local function makePos(mapID, mx, my)
    local inst = (net.GetInstanceForMap and net:GetInstanceForMap(mapID)) or 1
    local p = { uiMapID = mapID, instanceID = inst, x = mx, y = my, mapX = mx, mapY = my, coordSpace = "map" }
    local w = net.ToWorldPos and net:ToWorldPos(p)
    if w and type(w.x) == "number" and type(w.y) == "number" then
        p.wx, p.wy = w.x, w.y
    end
    return p
end

local function toWorld(loc)
    if not loc then return nil end
    local w = (net.ToWorldPos and net:ToWorldPos(loc)) or loc
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then return nil end
    return { instanceID = w.instanceID or loc.instanceID or 1, uiMapID = loc.uiMapID or w.uiMapID, x = w.x, y = w.y, z = loc.z or w.z }
end

local function distYards(a, b)
    if not a or not b then return math.huge end
    local wa, wb = toWorld(a), toWorld(b)
    if not wa or not wb then return math.huge end
    if (wa.instanceID or 1) ~= (wb.instanceID or 1) then return math.huge end
    local dx, dy = wa.x - wb.x, wa.y - wb.y
    return math.sqrt(dx * dx + dy * dy)
end

local function sameNPC(locA, locB)
    if not locA or not locB then return false end
    local idA = (type(locA.npcID) == "number" and locA.npcID > 0) and locA.npcID or nil
    local idB = (type(locB.npcID) == "number" and locB.npcID > 0) and locB.npcID or nil
    if idA and idB then return idA == idB end
    return distYards(locA, locB) <= 12
end

local function exactHeldKarpHubTSP(startPos, npcGroups, exitPos)
    local m = #npcGroups
    if m <= 1 then return 0 end
    if m > 10 then
        -- Fallback greedy lower bound approximation
        local d = distYards(startPos, npcGroups[1].loc)
        for i = 2, m do d = d + distYards(npcGroups[i - 1].loc, npcGroups[i].loc) end
        if exitPos then d = d + distYards(npcGroups[m].loc, exitPos) end
        return d
    end
    local totalMasks = 2 ^ m
    local distMat = {}
    for i = 1, m do
        distMat[i] = {}
        for j = 1, m do
            distMat[i][j] = (i == j) and 0 or distYards(npcGroups[i].loc, npcGroups[j].loc)
        end
    end
    local dp = {}
    for mask = 0, totalMasks - 1 do dp[mask] = {} end
    for i = 1, m do
        local bit = 2 ^ (i - 1)
        dp[bit][i] = distYards(startPos, npcGroups[i].loc)
    end
    for mask = 1, totalMasks - 1 do
        local row = dp[mask]
        for last = 1, m do
            local cur = row[last]
            if cur then
                for nxt = 1, m do
                    local nbit = 2 ^ (nxt - 1)
                    if (math.floor(mask / nbit) % 2) == 0 then
                        local nmask = mask + nbit
                        local cand = cur + distMat[last][nxt]
                        local prev = dp[nmask][nxt]
                        if not prev or cand < prev then
                            dp[nmask][nxt] = cand
                        end
                    end
                end
            end
        end
    end
    local full = totalMasks - 1
    local best = math.huge
    for last = 1, m do
        local v = dp[full][last]
        if v then
            if exitPos and distYards(npcGroups[last].loc, exitPos) < math.huge then
                v = v + distYards(npcGroups[last].loc, exitPos)
            end
            if v < best then best = v end
        end
    end
    return (best < math.huge) and best or 0
end

local function percentile(arr, p)
    if #arr == 0 then return 0 end
    local copy = {}
    for i = 1, #arr do copy[i] = arr[i] end
    table.sort(copy)
    local idx = math.max(1, math.min(#copy, math.ceil(#copy * p)))
    return copy[idx]
end

local function round(v, d)
    if type(v) ~= "number" or v ~= v or math.abs(v) == math.huge then return 0 end
    local m = 10 ^ (d or 2)
    return math.floor(v * m + 0.5) / m
end

-- Build graph once per faction/race/class combo cache
local graphCache = {}
local function getGraphForSnapshot(snap)
    local key = table.concat({ snap.faction, snap.raceFile, snap.classFile }, "|")
    if graphCache[key] then return graphCache[key] end
    local records = CR.Providers.Registry:CollectQuests(snap, { fullGraph = true })
    local g = qg:New():BuildFromRecords(records)
    graphCache[key] = g
    return g
end

local function buildSnapshot(cfg)
    local rm = RACE_META[cfg.race] or RACE_META.Human
    local cmMeta = CLASS_META[cfg.class] or CLASS_META.WARRIOR
    local knownFPs = {}
    for _, id in ipairs(cfg.startFPs or {}) do knownFPs[id] = true end
    local bindPos = cfg.bindPos or cfg.startPos
    local snap = {
        flavor = "forever",
        level = cfg.level or 1,
        faction = rm.faction,
        race = rm.raceFile,
        raceID = rm.raceID,
        raceFile = rm.raceFile,
        raceMask = rm.raceMask,
        classFile = cfg.class,
        className = cmMeta.name,
        classID = cmMeta.id,
        xp = 0,
        xpMax = XP_TO_NEXT[cfg.level or 1] or 200000,
        xpPct = 0,
        position = {
            uiMapID = cfg.startPos.uiMapID,
            instanceID = cfg.startPos.instanceID,
            x = cfg.startPos.x,
            y = cfg.startPos.y,
            mapX = cfg.startPos.mapX,
            mapY = cfg.startPos.mapY,
            coordSpace = "map",
        },
        hearthReady = true,
        hearthCooldownEnd = 0,
        hearthBindPos = bindPos,
        knownFlightNodes = knownFPs,
        completedQuests = {},
        completedRepeatableQuests = {},
        activeQuests = {},
        reputations = {},
        skills = {},
        bagItems = {},
        questLogCap = 40,
        questLogCount = 0,
        freeLogSlots = 40,
        travelSpeedYPS = speedFor(cfg.level or 1, cfg.class),
        hasMount = (cfg.level or 1) >= 40,
        inGroup = false,
        allowPvPQuests = false,
    }
    if cfg.reputations then
        for fid, val in pairs(cfg.reputations) do snap.reputations[fid] = val end
    end
    if cfg.completedQuests then
        for qid, val in pairs(cfg.completedQuests) do snap.completedQuests[qid] = val end
    end
    return snap
end

local function makeActiveQuestObj(rec)
    local objs = {}
    for i, ob in ipairs(rec and rec.objectives or {}) do
        objs[i] = {
            text = ob.text or ("Obj " .. i),
            type = ob.kind or "monster",
            numFulfilled = 0,
            numRequired = tonumber(ob.count) or 1,
            finished = false,
        }
    end
    return {
        questID = rec.questID,
        title = rec.name or ("Quest " .. tostring(rec.questID)),
        level = rec.questLevel or rec.minLevel or 1,
        isComplete = (#objs == 0),
        readyForTurnIn = (#objs == 0),
        objectives = objs,
    }
end

local function syncSnapCounts(snap)
    local cnt = 0
    for _ in pairs(snap.activeQuests) do cnt = cnt + 1 end
    snap.questLogCount = cnt
    snap.freeLogSlots = math.max(0, (snap.questLogCap or 40) - cnt)
    snap.xpMax = XP_TO_NEXT[snap.level] or 217000
    snap.xpPct = math.min(1, (snap.xp or 0) / math.max(1, snap.xpMax))
    snap.travelSpeedYPS = speedFor(snap.level, snap.classFile)
    snap.hasMount = snap.level >= 40
    activeUnitSnap = snap
end

local function awardXPAndCopper(snap, qRec, effWorkSec)
    local gainedXP = 0
    local gainedCopper = 0
    if qRec then
        local prof = cm:GetProfile("leveling")
        local rawXP = cm:ComputeEffectiveQuestXP(qRec, snap.level, snap, prof, true)
        if snap.level < 60 then
            gainedXP = math.max(0, math.floor(rawXP + 0.5))
            snap.xp = (snap.xp or 0) + gainedXP
            while snap.level < 60 and snap.xp >= (XP_TO_NEXT[snap.level] or 217000) do
                snap.xp = snap.xp - (XP_TO_NEXT[snap.level] or 217000)
                snap.level = snap.level + 1
            end
        end
        local c = cm:ComputeEffectiveQuestCopper(qRec, snap.level, snap, prof, true)
        gainedCopper = gainedCopper + (c or 0)
        for _, rp in ipairs(qRec.rewardRep or {}) do
            if type(rp.factionID) == "number" and (rp.amount or 0) > 0 then
                snap.reputations[rp.factionID] = (snap.reputations[rp.factionID] or 0) + rp.amount
            end
        end
    end
    if effWorkSec and effWorkSec > 0 and ro and ro.EstimateLootCopperPerSec then
        gainedCopper = gainedCopper + ro:EstimateLootCopperPerSec(snap.level) * effWorkSec
    end
    syncSnapCounts(snap)
    return gainedXP, gainedCopper
end

local function discoverNearbyFPs(pos, snap)
    if not pos or not net.FLIGHT_NODES then return end
    for id, fn in pairs(net.FLIGHT_NODES) do
        if type(id) == "number" and not fn.druidOnly and not snap.knownFlightNodes[id]
            and net:IsFactionMatch(fn.faction, snap.faction)
        then
            if distYards(pos, fn) <= 120 then
                snap.knownFlightNodes[id] = true
            end
        end
    end
end

local function bestNodeLoc(node, fromPos, snap)
    if not node or type(node.locations) ~= "table" or #node.locations == 0 then return nil end
    local best, bestT = node.locations[1], math.huge
    if #node.locations > 1 and fromPos then
        for _, l in ipairs(node.locations) do
            local t = oracle:EstimateTravelSeconds(fromPos, l, snap) or math.huge
            if t < bestT then
                bestT = t
                best = l
            end
        end
    end
    return best
end

local function runFullSolve(graph, snap, solveCfg, prevPlan, forceReplan, acceptedQ, turnedInQ)
    local t0 = os.clock() * 1000
    local collapsed = lc:Collapse(graph, snap, {
        allowRepeatable = (solveCfg.autoPreset == "reputation"),
        allowPvPQuests = false,
        targetSet = solveCfg.targetSet or {},
    })
    local clusters = sc:Build(collapsed, solveCfg.mode == "target" or solveCfg.mode == "dungeon_prep")
    local cfgCopy = {}
    for k, v in pairs(solveCfg) do cfgCopy[k] = v end
    cfgCopy.solverBudgetMs = 2.5
    cfgCopy.stabilize = prevPlan and {
        prevPlan = prevPlan,
        forceReplan = forceReplan == true,
        modeSignature = rs:ComputeModeSignature(cfgCopy),
        acceptedQuests = acceptedQ,
        turnedInQuests = turnedInQ,
        oracle = oracle,
    } or nil
    local job = rs:CreateSolveJob(collapsed, clusters, snap, cfgCopy, oracle)
    local sliceMs = {}
    while job.status == "running" do
        local s0 = os.clock() * 1000
        job:Step(2.5)
        local dt = os.clock() * 1000 - s0
        sliceMs[#sliceMs + 1] = dt
    end
    local totalMs = os.clock() * 1000 - t0
    if job.status == "error" then
        error("CreateSolveJob error: " .. tostring(job.error))
    end
    local plan = job.plan
    if plan and not plan.modeSignature then
        plan.modeSignature = rs:ComputeModeSignature(cfgCopy)
    end
    return plan, collapsed, sliceMs, totalMs
end

local function runPartialOrFull(prevPlan, graph, snap, solveCfg, acceptedQ, turnedInQ, sliceAcc)
    if prevPlan and rs.CreatePartialRecalcJob then
        local job = rs:CreatePartialRecalcJob(prevPlan, graph, snap, solveCfg, oracle, {
            forceReplan = false,
            acceptedQuests = acceptedQ,
            turnedInQuests = turnedInQ,
        })
        local okSlices = {}
        while job.status == "running" do
            local s0 = os.clock() * 1000
            job:Step(2.5)
            okSlices[#okSlices + 1] = os.clock() * 1000 - s0
        end
        for _, v in ipairs(okSlices) do sliceAcc[#sliceAcc + 1] = v end
        if job.status == "ready" and (job.reason == "partial_repaired" or job.reason == "consistent_noop") and job.repaired then
            return job.repaired, job.repaired.collapsed, job.reason
        end
    end
    local plan, col, slices = runFullSolve(graph, snap, solveCfg, prevPlan, false, acceptedQ, turnedInQ)
    for _, v in ipairs(slices) do sliceAcc[#sliceAcc + 1] = v end
    return plan, col, "full_solve"
end

-- =========================================================================
-- 2. Scenario Runner with Comprehensive Movement Inefficiency Detectors
-- =========================================================================
local function runScenario(spec)
    local snap = buildSnapshot(spec)
    syncSnapCounts(snap)
    local graph = getGraphForSnapshot(snap)

    -- Apply optional pre-seeded active quests (e.g., quest-log pressure stress test)
    if spec.seedActiveQuests then
        for _, qid in ipairs(spec.seedActiveQuests) do
            local rec = graph.quests[qid]
            if rec then
                local aq = makeActiveQuestObj(rec)
                if spec.seedCompleteSet and spec.seedCompleteSet[qid] then
                    aq.isComplete = true
                    aq.readyForTurnIn = true
                    for _, ob in ipairs(aq.objectives) do
                        ob.numFulfilled = ob.numRequired
                        ob.finished = true
                    end
                end
                snap.activeQuests[qid] = aq
            end
        end
        syncSnapCounts(snap)
    elseif spec.fillLogCount and spec.fillLogCount > 0 then
        -- Fill remaining log slots with distant active placeholder quests (e.g., Silithus/EPL/Winterspring)
        local filled = 0
        for qid, rec in pairs(graph.quests) do
            if filled >= spec.fillLogCount then break end
            if rec and not rec.isDungeon and not rec.isRepeatable and rec.zoneMapID ~= spec.startPos.uiMapID
                and (not rec.reqFaction or rec.reqFaction == snap.faction)
                and (rec.minLevel or 1) <= snap.level
            then
                local aq = makeActiveQuestObj(rec)
                snap.activeQuests[qid] = aq
                filled = filled + 1
            end
        end
        syncSnapCounts(snap)
    end

    local effectivePreset = spec.autoPreset
    if not effectivePreset then
        effectivePreset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snap, "leveling")) or "leveling"
    end
    CR.Config:Set("mode", spec.mode or "auto")
    CR.Config:Set("autoPreset", effectivePreset)
    CR.Config:Set("selectedDungeonID", spec.selectedDungeonID)
    CR.Config:Set("reputationFactionID", spec.reputationFactionID)

    local solveCfg = {
        mode = spec.mode or "auto",
        autoPreset = effectivePreset,
        selectedDungeonID = spec.selectedDungeonID,
        reputationFactionID = spec.reputationFactionID,
        targetSubMode = spec.targetSubMode or "recommended",
        solverPolicy = spec.solverPolicy or "neural",
        solverBudgetMs = 2.5,
    }

    oracle:ClearCache(false, false)
    local allSlices = {}
    local plan, collapsed, initSlices = runFullSolve(graph, snap, solveCfg, nil, true)
    for _, v in ipairs(initSlices) do allSlices[#allSlices + 1] = v end

    -- Metrics
    local maxSteps = spec.maxSteps or 25
    local hubCenter = spec.hubCenter or spec.startPos
    local totalWalkYards = 0
    local totalTravelSec = 0
    local totalWorkSec = 0
    local totalXP = 0
    local totalCopper = 0
    local hearthUses = 0
    local npcPingPongCount = 0
    local prematureHubBounceCount = 0
    local caveWallShortcutCount = 0
    local doubleFarmCampRevisits = 0
    local acuteZigZagCount = 0
    local badIntraZoneHearthCount = 0
    local stuckCount = 0
    local fullSolveCalls = 1
    local partialCalls = 0
    local partialGapTravelSum = 0
    local partialGapSamples = 0
    local simHearthReadyAt = 0
    local simElapsed = 0

    -- Hub visit tracking
    local hubStayActive = false
    local visitedNPCsThisStay = {}
    local lastNPCKey = nil
    local unlockedNPCKeysThisStay = {}
    local hubEntryPos = nil
    local hubNPCSeq = {}
    local hubWalkYards = 0
    local hubTortuosityRatios = {}
    local leftHubAtStep = nil
    local readyHubPickupsAtLeave = {}
    local readyHubPickupsBeforeCamp = {} -- last hub snapshot of ready pickups before visiting a camp
    local repeatableCounts = {}

    -- Camp & zig-zag tracking
    local visitedCamps = {} -- { loc, step, questID, availableAtPrevHub }
    local groundLegs = {}   -- { a, b, dist, uiMapID, nodeID }
    local trace = {}
    local prevStepSig = nil
    local repeatSigCount = 0
    local visitedAnyCaveCheck = {}

    local function recordHubReadyPickups(curCol)
        local m = {}
        if not curCol or not curCol.readyNodes then return m end
        for _, rn in ipairs(curCol.readyNodes) do
            if rn and rn.kind == "pickup" and rn.questID then
                local rl = rn.locations and rn.locations[1]
                if rl and distYards(rl, hubCenter) <= 210 then
                    m[rn.questID] = rn
                end
            end
        end
        return m
    end

    local function npcKeyFor(loc)
        if not loc then return "nil" end
        if type(loc.npcID) == "number" and loc.npcID > 0 then
            return "npc:" .. tostring(loc.npcID)
        end
        local w = toWorld(loc)
        if w then
            return string.format("xy:%d:%d", math.floor(w.x / 12 + 0.5), math.floor(w.y / 12 + 0.5))
        end
        return "unk"
    end

    local stepsDone = 0
    for step = 1, maxSteps do
        if not plan or not plan.orderedNodes or #plan.orderedNodes == 0 then
            break
        end
        local head = plan.orderedNodes[1]
        if not head then break end
        local sig = tostring(head.id)
        if sig == prevStepSig then
            repeatSigCount = repeatSigCount + 1
            if repeatSigCount >= 3 then
                stuckCount = stuckCount + 1
                break
            end
        else
            prevStepSig = sig
            repeatSigCount = 0
        end

        local targetLoc = bestNodeLoc(head, snap.position, snap)
        if not targetLoc then
            stuckCount = stuckCount + 1
            break
        end

        -- Advance hearth readiness
        snap.hearthReady = (simElapsed >= simHearthReadyAt)
        local journey = oracle:PlanJourney(snap.position, targetLoc, snap)
        local legSec = (journey and journey.seconds) or oracle:EstimateTravelSeconds(snap.position, targetLoc, snap) or 0
        local legMode = (journey and journey.mode) or "walk"
        local straightD = distYards(snap.position, targetLoc)
        local walkYds = straightD

        -- Ground-truth 3D ChronoNav walk check for short local legs (<= 450 yd)
        if not optNo3D and legMode == "walk" and straightD > 8 and straightD <= 450
            and (snap.position.instanceID or 1) == (targetLoc.instanceID or 1)
        then
            local wA = toWorld(snap.position)
            local wB = toWorld(targetLoc)
            if wA and wB and cn.Route then
                local pairK = string.format("%d:%d:%d:%d", math.floor(wA.x / 8), math.floor(wA.y / 8), math.floor(wB.x / 8), math.floor(wB.y / 8))
                if not visitedAnyCaveCheck[pairK] then
                    visitedAnyCaveCheck[pairK] = true
                    ensureTilesForWorldPoints(wA.instanceID, { wA, wB })
                    local res = cn.Route(wA.instanceID, wA, wB, { pathSafety = 0.5 })
                    if res and res.state == "ready" and type(res.yards) == "number" then
                        local gtYds = res.yards
                        local oracleYds = legSec * (snap.travelSpeedYPS or 7.0)
                        if gtYds > 2.2 * math.max(15, oracleYds) + 35 then
                            caveWallShortcutCount = caveWallShortcutCount + 1
                        end
                        walkYds = gtYds
                    elseif res and res.state == "no_path" then
                        caveWallShortcutCount = caveWallShortcutCount + 1
                    end
                end
            end
        end

        if legMode == "hearth" then
            hearthUses = hearthUses + 1
            simHearthReadyAt = simElapsed + 1800
            snap.hearthReady = false
            -- Detect truly wasteful intra-zone hearth burn: destination is in the same zone as the bind,
            -- and an active unfinished objective or completed turn-in > 300y from bind is left closer to
            -- the player than to the inn with > 45s geodesic round-trip walkback loss.
            if snap.hearthBindPos and snap.position.uiMapID == snap.hearthBindPos.uiMapID
                and targetLoc and targetLoc.uiMapID == snap.hearthBindPos.uiMapID
            then
                local hasWastefulHearth = false
                local nhSnap = nil
                for _, other in ipairs(plan.orderedNodes) do
                    local aq = other and other.questID and snap.activeQuests and snap.activeQuests[other.questID]
                    if other ~= head and aq and ((other.kind == "objective" and not aq.isComplete) or (other.kind == "turnin" and aq.isComplete == true)) then
                        local oLocBefore = bestNodeLoc(other, snap.position, snap)
                        local oLocAfter = bestNodeLoc(other, targetLoc, snap) or oLocBefore
                        if oLocBefore and oLocAfter and oLocAfter.uiMapID == snap.hearthBindPos.uiMapID and distYards(oLocAfter, snap.hearthBindPos) > 300 then
                            if not nhSnap then
                                nhSnap = {}
                                for sk, sv in pairs(snap) do nhSnap[sk] = sv end
                                nhSnap.hearthReady = false
                            end
                            local tOut = oracle:EstimateTravelSeconds(snap.hearthBindPos, oLocAfter, nhSnap) or 0
                            local tBack = oracle:EstimateTravelSeconds(oLocAfter, targetLoc, nhSnap) or 0
                            local tDirect = oracle:EstimateTravelSeconds(snap.position, oLocBefore, nhSnap) or 0
                            local oppLoss = (tOut + tBack) - tDirect
                            if oppLoss > 45 and tDirect < tOut then
                                hasWastefulHearth = true
                                break
                            end
                        end
                    end
                end
                if hasWastefulHearth then
                    badIntraZoneHearthCount = badIntraZoneHearthCount + 1
                end
            end
        end

        if legMode == "walk" and straightD < math.huge then
            totalWalkYards = totalWalkYards + walkYds
            if snap.position.uiMapID == targetLoc.uiMapID and straightD >= 180 then
                if #groundLegs >= 1 then
                    local prev = groundLegs[#groundLegs]
                    if prev.uiMapID == snap.position.uiMapID then
                        local vx1, vy1 = prev.b.x - prev.a.x, prev.b.y - prev.a.y
                        local vx2, vy2 = (toWorld(targetLoc).x - toWorld(snap.position).x), (toWorld(targetLoc).y - toWorld(snap.position).y)
                        local l1 = math.sqrt(vx1 * vx1 + vy1 * vy1)
                        local l2 = math.sqrt(vx2 * vx2 + vy2 * vy2)
                        if l1 >= 180 and l2 >= 180 then
                            local cosA = (vx1 * vx2 + vy1 * vy2) / (l1 * l2)
                            if cosA < -0.82 then
                                acuteZigZagCount = acuteZigZagCount + 1
                            end
                        end
                    end
                end
                local wS, wT = toWorld(snap.position), toWorld(targetLoc)
                if wS and wT then
                    groundLegs[#groundLegs + 1] = { a = wS, b = wT, dist = straightD, uiMapID = snap.position.uiMapID, nodeID = head.id }
                end
            end
        end

        -- Hub stay / NPC ping-pong / premature bounce / tortuosity tracking
        local function flushHubStay(exitTarget, includeExitLeg)
            if #hubNPCSeq >= 2 and hubEntryPos then
                local tailUniq = {}
                local seenU = { [hubNPCSeq[1].key] = true }
                for hIdx = 2, #hubNPCSeq do
                    local h = hubNPCSeq[hIdx]
                    if not seenU[h.key] then
                        seenU[h.key] = true
                        tailUniq[#tailUniq + 1] = h
                    end
                end
                if #tailUniq >= 1 then
                    local useExit = includeExitLeg and exitTarget and legMode == "walk"
                        and exitTarget.uiMapID == hubEntryPos.uiMapID and straightD < math.huge
                    local tsp = exactHeldKarpHubTSP(hubEntryPos, tailUniq, useExit and exitTarget or nil)
                    if tsp > 25 then
                        local fullHub = hubWalkYards + (useExit and walkYds or 0)
                        hubTortuosityRatios[#hubTortuosityRatios + 1] = math.max(1.0, fullHub / tsp)
                    end
                end
            end
            hubStayActive = false
        end

        local targetDistHub = distYards(targetLoc, hubCenter)
        local inHubNow = (targetDistHub <= 210)
        if head.kind == "pickup" or head.kind == "turnin" then
            if inHubNow then
                local nk = npcKeyFor(targetLoc)
                if not hubStayActive then
                    -- Entering hub stay anchored at NPC_1
                    if leftHubAtStep and (step - leftHubAtStep) <= 3 and head.questID and readyHubPickupsAtLeave[head.questID] and snap.freeLogSlots > 0 then
                        prematureHubBounceCount = prematureHubBounceCount + 1
                    end
                    hubStayActive = true
                    visitedNPCsThisStay = { [nk] = true }
                    unlockedNPCKeysThisStay = {}
                    lastNPCKey = nk
                    hubEntryPos = targetLoc
                    hubNPCSeq = { { key = nk, loc = targetLoc } }
                    hubWalkYards = 0
                elseif nk ~= lastNPCKey then
                    if visitedNPCsThisStay[nk] and not unlockedNPCKeysThisStay[nk] then
                        npcPingPongCount = npcPingPongCount + 1
                    end
                    visitedNPCsThisStay[nk] = true
                    hubNPCSeq[#hubNPCSeq + 1] = { key = nk, loc = targetLoc }
                    if legMode == "walk" and straightD < math.huge then
                        hubWalkYards = hubWalkYards + walkYds
                    end
                    lastNPCKey = nk
                end
            else
                if hubStayActive then
                    readyHubPickupsAtLeave = recordHubReadyPickups(collapsed)
                    readyHubPickupsBeforeCamp = readyHubPickupsAtLeave
                    leftHubAtStep = step
                    flushHubStay(targetLoc, true)
                end
            end
        elseif head.kind == "objective" then
            if hubStayActive and not inHubNow then
                readyHubPickupsAtLeave = recordHubReadyPickups(collapsed)
                readyHubPickupsBeforeCamp = readyHubPickupsAtLeave
                leftHubAtStep = step
                flushHubStay(targetLoc, true)
            end
            -- Camp revisit / double-farm detection
            if head.questID and not inHubNow then
                for _, vc in ipairs(visitedCamps) do
                    if vc.questID ~= head.questID and (step - vc.step) >= 2
                        and distYards(vc.loc, targetLoc) <= 155
                        and vc.readyPickups[head.questID] ~= nil
                        and (vc.freeSlotsAtHub or 40) > 0
                    then
                        local leftFar = false
                        for m = vc.step + 1, step - 1 do
                            if trace[m] and trace[m].loc and distYards(vc.loc, trace[m].loc) > 350 then
                                leftFar = true
                                break
                            end
                        end
                        if leftFar then
                            doubleFarmCampRevisits = doubleFarmCampRevisits + 1
                            break
                        end
                    end
                end
                visitedCamps[#visitedCamps + 1] = {
                    loc = targetLoc,
                    step = step,
                    questID = head.questID,
                    readyPickups = readyHubPickupsBeforeCamp,
                    freeSlotsAtHub = snap.freeLogSlots,
                }
            end
        end

        -- Execute node
        local workSec = (head.kind == "objective") and (head.estimatedWorkSeconds or 45) or (head.estimatedWorkSeconds or 4)
        totalTravelSec = totalTravelSec + legSec
        totalWorkSec = totalWorkSec + workSec
        simElapsed = simElapsed + legSec + workSec
        simNowSec = simNowSec + legSec + workSec

        snap.position = {
            uiMapID = targetLoc.uiMapID,
            instanceID = targetLoc.instanceID or (targetLoc.uiMapID and net:GetInstanceForMap(targetLoc.uiMapID)) or 1,
            x = targetLoc.x,
            y = targetLoc.y,
            mapX = targetLoc.mapX or (targetLoc.coordSpace == "map" and targetLoc.x) or nil,
            mapY = targetLoc.mapY or (targetLoc.coordSpace == "map" and targetLoc.y) or nil,
            coordSpace = targetLoc.coordSpace or "map",
            npcID = targetLoc.npcID,
        }
        discoverNearbyFPs(snap.position, snap)

        local acceptedQ, turnedInQ = nil, nil
        local qID = head.questID
        local qRec = qID and graph.quests[qID]
        if head.kind == "pickup" and qID and qRec then
            snap.activeQuests[qID] = makeActiveQuestObj(qRec)
            acceptedQ = { [qID] = true }
            if optVerbose then
                print(string.format("    [%02d] ! %-28s  %.0fy %4.0fs (%s)", step, qRec.name or qID, straightD, legSec, legMode))
            end
        elseif head.kind == "objective" and qID and qRec then
            local idxs = head.objectiveIndices or (head.objectiveIndex and { head.objectiveIndex }) or nil
            local aq = snap.activeQuests[qID]
            if aq then
                if idxs then
                    for _, oi in ipairs(idxs) do
                        if aq.objectives[oi] then
                            aq.objectives[oi].numFulfilled = aq.objectives[oi].numRequired
                            aq.objectives[oi].finished = true
                        end
                    end
                else
                    for _, ob in ipairs(aq.objectives) do
                        ob.numFulfilled = ob.numRequired
                        ob.finished = true
                    end
                end
                local allDone = true
                for _, ob in ipairs(aq.objectives) do
                    if not ob.finished then allDone = false break end
                end
                if allDone then
                    aq.isComplete = true
                    aq.readyForTurnIn = true
                end
            end
            -- Populate bagItems for direct-turnin / item-requirement objectives
            if qRec.objectives then
                snap.bagItems = snap.bagItems or {}
                local lcMod = CR.Graph and CR.Graph.LiveCollapse
                local function fulfillObjItem(ob)
                    if ob and type(ob.itemID) == "number" and ob.itemID > 0 then
                        local reqCount = tonumber(ob.count or ob.itemCount or ob.numRequired)
                            or (lcMod and lcMod.GetRequiredItemCount and lcMod:GetRequiredItemCount(ob, qRec))
                            or 5
                        if reqCount < 1 then reqCount = 1 end
                        local prev = snap.bagItems[ob.itemID] or 0
                        if prev < reqCount then
                            snap.bagItems[ob.itemID] = reqCount
                        end
                    end
                end
                if idxs then
                    for _, oi in ipairs(idxs) do
                        fulfillObjItem(qRec.objectives[oi])
                    end
                else
                    for _, ob in ipairs(qRec.objectives) do
                        fulfillObjItem(ob)
                    end
                end
            end
            local _, lcGain = awardXPAndCopper(snap, nil, workSec)
            totalCopper = totalCopper + lcGain
            if optVerbose then
                print(string.format("    [%02d] * %-28s  %.0fy %4.0fs (%s) work=%.0fs", step, qRec.name or qID, straightD, legSec, legMode, workSec))
            end
        elseif head.kind == "turnin" and qID and qRec then
            snap.activeQuests[qID] = nil
            -- Consume required turn-in items from bags
            if qRec.objectives and snap.bagItems then
                local lcMod = CR.Graph and CR.Graph.LiveCollapse
                for _, ob in ipairs(qRec.objectives) do
                    if ob and type(ob.itemID) == "number" and ob.itemID > 0 and snap.bagItems[ob.itemID] then
                        local reqCount = tonumber(ob.count or ob.itemCount or ob.numRequired)
                            or (lcMod and lcMod.GetRequiredItemCount and lcMod:GetRequiredItemCount(ob, qRec))
                            or 5
                        snap.bagItems[ob.itemID] = math.max(0, snap.bagItems[ob.itemID] - math.max(1, reqCount))
                        if snap.bagItems[ob.itemID] == 0 then snap.bagItems[ob.itemID] = nil end
                    end
                end
            end
            -- Apply reputation gains
            if qRec.rewardRep then
                snap.reputations = snap.reputations or {}
                for _, rp in ipairs(qRec.rewardRep) do
                    if type(rp.factionID) == "number" and type(rp.amount) == "number" then
                        snap.reputations[rp.factionID] = (snap.reputations[rp.factionID] or 0) + rp.amount
                    end
                end
            end
            if qRec.isRepeatable then
                repeatableCounts[qID] = (repeatableCounts[qID] or 0) + 1
                local targetRepMet = false
                if spec.reputationFactionID and snap.reputations and (snap.reputations[spec.reputationFactionID] or -42000) >= 0 then
                    targetRepMet = true
                end
                if targetRepMet or repeatableCounts[qID] >= 3 then
                    snap.completedQuests[qID] = true
                end
            else
                snap.completedQuests[qID] = true
            end
            turnedInQ = { [qID] = true }
            local gXP, gC = awardXPAndCopper(snap, qRec, 0)
            totalXP = totalXP + gXP
            totalCopper = totalCopper + gC
            -- Mark any newly unlocked NPCs at this hub so follow-up pickups don't count as ping-pong
            if inHubNow and graph.unlocks and graph.unlocks[qID] then
                for _, cid in ipairs(graph.unlocks[qID]) do
                    local pNode = graph.nodes["pickup:" .. tostring(cid)]
                    if pNode and pNode.locations and pNode.locations[1] then
                        unlockedNPCKeysThisStay[npcKeyFor(pNode.locations[1])] = true
                    end
                end
            end
            if optVerbose then
                print(string.format("    [%02d] ? %-28s  %.0fy %4.0fs (%s) +%dxp", step, qRec.name or qID, straightD, legSec, legMode, gXP))
            end
        elseif head.kind == "dungeon" then
            if optVerbose then
                print(string.format("    [%02d] D %-28s  %.0fy %4.0fs (%s)", step, head.label or "Dungeon", straightD, legSec, legMode))
            end
            stepsDone = step
            trace[step] = { id = head.id, kind = head.kind, loc = targetLoc }
            break
        end

        syncSnapCounts(snap)
        trace[step] = { id = head.id, kind = head.kind, loc = targetLoc }
        stepsDone = step

        -- Advance effectivePreset dynamically at max level
        local newPreset = spec.autoPreset
        if not newPreset then
            newPreset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snap, "leveling")) or "leveling"
        end
        solveCfg.autoPreset = newPreset
        CR.Config:Set("autoPreset", newPreset)

        local nextPlan, nextCol, how = runPartialOrFull(plan, graph, snap, solveCfg, acceptedQ, turnedInQ, allSlices)
        if how == "full_solve" then
            fullSolveCalls = fullSolveCalls + 1
        else
            partialCalls = partialCalls + 1
            if optCompareFull and (step % 4 == 0) then
                local fullRef = runFullSolve(graph, snap, solveCfg, nil, true)
                local f1 = fullRef and fullRef.orderedNodes and fullRef.orderedNodes[1]
                local p1 = nextPlan and nextPlan.orderedNodes and nextPlan.orderedNodes[1]
                if f1 and p1 and f1.id ~= p1.id then
                    local tF = oracle:EstimateTravelSeconds(snap.position, bestNodeLoc(f1, snap.position, snap), snap) or 0
                    local tP = oracle:EstimateTravelSeconds(snap.position, bestNodeLoc(p1, snap.position, snap), snap) or 0
                    partialGapTravelSum = partialGapTravelSum + (tP - tF)
                    partialGapSamples = partialGapSamples + 1
                end
            end
        end
        plan = nextPlan
        collapsed = nextCol or collapsed
    end

    local meanTort = 1.0
    if #hubTortuosityRatios > 0 then
        local s = 0
        for _, v in ipairs(hubTortuosityRatios) do s = s + v end
        meanTort = s / #hubTortuosityRatios
    end
    local totalSec = totalTravelSec + totalWorkSec
    local wastedPct = (totalSec > 0) and (totalTravelSec / totalSec * 100) or 0
    local xph = (totalSec > 0) and (totalXP / totalSec * 3600) or 0
    local gph = (totalSec > 0) and ((totalCopper / 10000) / totalSec * 3600) or 0

    return {
        name = spec.name,
        scale = spec.scale,
        steps = stepsDone,
        endLevel = snap.level,
        effectivePreset = solveCfg.autoPreset,
        totalSec = round(totalSec, 1),
        travelSec = round(totalTravelSec, 1),
        workSec = round(totalWorkSec, 1),
        totalWalkYards = round(totalWalkYards, 0),
        wastedTravelPct = round(wastedPct, 1),
        xpPerHour = round(xph, 0),
        goldPerHour = round(gph, 2),
        hearthUses = hearthUses,
        npcPingPongCount = npcPingPongCount,
        prematureHubBounceCount = prematureHubBounceCount,
        hubTortuosityRatio = round(meanTort, 3),
        caveWallShortcutCount = caveWallShortcutCount,
        doubleFarmCampRevisits = doubleFarmCampRevisits,
        acuteZigZagCount = acuteZigZagCount,
        badIntraZoneHearthCount = badIntraZoneHearthCount,
        stuckCount = stuckCount,
        fullSolveCalls = fullSolveCalls,
        partialCalls = partialCalls,
        partialGapAvgSec = partialGapSamples > 0 and round(partialGapTravelSum / partialGapSamples, 1) or 0,
        sliceP50Ms = round(percentile(allSlices, 0.50), 2),
        sliceP95Ms = round(percentile(allSlices, 0.95), 2),
        sliceMaxMs = round(percentile(allSlices, 1.00), 2),
    }
end

-- =========================================================================
-- 3. Scenario Suites (Micro 16 + Meso 12 + Macro Multi-Bracket)
-- =========================================================================
local MICRO_SCENARIOS = {
    { scale = "micro", name = "Northshire (L1 Human Warlock)",         race = "Human",    class = "WARLOCK", level = 1,  startPos = makePos(1429, 48.2, 42.9), maxSteps = 16 },
    { scale = "micro", name = "Northshire + Echo Ridge (L3 Warlock)",  race = "Human",    class = "WARLOCK", level = 3,  startPos = makePos(1429, 48.9, 41.6), maxSteps = 20 },
    { scale = "micro", name = "Goldshire (L6 Human Warrior)",          race = "Human",    class = "WARRIOR", level = 6,  startPos = makePos(1429, 42.1, 65.9), maxSteps = 22 },
    { scale = "micro", name = "Shadowglen (L1 Night Elf Druid)",       race = "NightElf", class = "DRUID",   level = 1,  startPos = makePos(1438, 58.7, 44.3), maxSteps = 16 },
    { scale = "micro", name = "Shadowglen + Fel Rock (L3 NE Druid)",   race = "NightElf", class = "DRUID",   level = 3,  startPos = makePos(1438, 57.8, 41.6), maxSteps = 20 },
    { scale = "micro", name = "Dolanaar + Barrow Den (L6 NE Druid)",   race = "NightElf", class = "DRUID",   level = 6,  startPos = makePos(1438, 55.9, 57.3), maxSteps = 22 },
    { scale = "micro", name = "Coldridge (L1 Dwarf Paladin)",          race = "Dwarf",    class = "PALADIN", level = 1,  startPos = makePos(1426, 29.9, 71.2), maxSteps = 16 },
    { scale = "micro", name = "Kharanos (L6 Dwarf Hunter)",            race = "Dwarf",    class = "HUNTER",  level = 6,  startPos = makePos(1426, 46.8, 53.8), maxSteps = 22 },
    { scale = "micro", name = "Deathknell (L1 Undead Warlock)",        race = "Undead",   class = "WARLOCK", level = 1,  startPos = makePos(1420, 30.2, 71.6), maxSteps = 16 },
    { scale = "micro", name = "Brill (L6 Undead Warlock)",             race = "Undead",   class = "WARLOCK", level = 6,  startPos = makePos(1420, 61.3, 52.3), maxSteps = 22 },
    { scale = "micro", name = "Valley of Trials (L1 Orc Shaman)",      race = "Orc",      class = "SHAMAN",  level = 1,  startPos = makePos(1411, 42.1, 68.3), maxSteps = 16 },
    { scale = "micro", name = "Razor Hill (L6 Orc Warrior)",           race = "Orc",      class = "WARRIOR", level = 6,  startPos = makePos(1411, 52.0, 43.5), maxSteps = 22 },
    { scale = "micro", name = "Camp Narache (L1 Tauren Druid)",        race = "Tauren",   class = "DRUID",   level = 1,  startPos = makePos(1412, 44.5, 77.5), maxSteps = 16 },
    { scale = "micro", name = "Bloodhoof Village (L6 Tauren Druid)",   race = "Tauren",   class = "DRUID",   level = 6,  startPos = makePos(1412, 47.0, 60.0), maxSteps = 22 },
    { scale = "micro", name = "Crossroads (L13 Orc Warrior)",          race = "Orc",      class = "WARRIOR", level = 13, startPos = makePos(1413, 52.0, 30.3), maxSteps = 22 },
    { scale = "micro", name = "Sentinel Hill (L13 Human Warrior)",     race = "Human",    class = "WARRIOR", level = 13, startPos = makePos(1436, 56.3, 47.5), maxSteps = 22 },
}

local MESO_SCENARIOS = {
    { scale = "meso", name = "Elwynn Forest Full Loop (L6->L11)",        race = "Human",    class = "WARRIOR", level = 6,  startPos = makePos(1429, 42.1, 65.9), maxSteps = 55 },
    { scale = "meso", name = "Westfall Deadmines Prep (L17)",           race = "Human",    class = "WARRIOR", level = 17, startPos = makePos(1436, 56.3, 47.5), mode = "dungeon_prep", selectedDungeonID = 1581, maxSteps = 45 },
    { scale = "meso", name = "Redridge + Duskwood Loop (L20)",          race = "Human",    class = "WARRIOR", level = 20, startPos = makePos(1433, 27.0, 44.9), startFPs = { 2, 5, 4 }, maxSteps = 45 },
    { scale = "meso", name = "Teldrassil -> Darkshore Loop (L9 Druid)", race = "NightElf", class = "DRUID",   level = 9,  startPos = makePos(1438, 55.9, 57.3), maxSteps = 45 },
    { scale = "meso", name = "Loch Modan Lake Loop (L12 Hunter)",       race = "Dwarf",    class = "HUNTER",  level = 12, startPos = makePos(1432, 34.8, 49.3), startFPs = { 6, 8 }, maxSteps = 45 },
    { scale = "meso", name = "Tirisfal -> Silverpine Loop (L9)",        race = "Undead",   class = "WARLOCK", level = 9,  startPos = makePos(1420, 61.3, 52.3), maxSteps = 45 },
    { scale = "meso", name = "Barrens Crossroads+Ratchet Loop (L13)",   race = "Orc",      class = "WARRIOR", level = 13, startPos = makePos(1413, 52.0, 30.3), startFPs = { 23, 25 }, maxSteps = 50 },
    { scale = "meso", name = "STV Nesingwary+BB Loop (L34)",            race = "Human",    class = "WARRIOR", level = 34, startPos = makePos(1434, 35.6, 10.5), startFPs = { 2, 5, 4, 12, 19 }, maxSteps = 50 },
    { scale = "meso", name = "Un'Goro Crater Ring Loop (L52)",          race = "Dwarf",    class = "HUNTER",  level = 52, startPos = makePos(1449, 45.2, 5.8),  startFPs = { 6, 40, 79 }, maxSteps = 50 },
    { scale = "meso", name = "STV Quest-Log Pressure (37/40)",          race = "Human",    class = "WARRIOR", level = 34, startPos = makePos(1434, 35.6, 10.5), startFPs = { 2, 5, 4, 12, 19 }, fillLogCount = 37, maxSteps = 35 },
    { scale = "meso", name = "L60 Auto Gold/hr Loop (Winterspring)",    race = "Human",    class = "WARRIOR", level = 60, startPos = makePos(1452, 61.3, 38.8), startFPs = { 2, 6, 52, 53 }, maxSteps = 40 },
    { scale = "meso", name = "L60 Timbermaw Rep Loop (576, -500)",      race = "NightElf", class = "DRUID",   level = 60, startPos = makePos(1448, 62.5, 24.4), autoPreset = "reputation", reputationFactionID = 576, reputations = { [576] = -500 }, startFPs = { 26, 27, 48, 52 }, maxSteps = 40 },
}

local MACRO_SCENARIOS = {
    { scale = "macro", name = "Macro Human Warrior L28",     race = "Human",    class = "WARRIOR", level = 28, startPos = makePos(1431, 73.8, 44.4), startFPs = { 2, 5, 4, 12 }, maxSteps = 30 },
    { scale = "macro", name = "Macro NE Druid L35",          race = "NightElf", class = "DRUID",   level = 35, startPos = makePos(1440, 37.0, 49.2), startFPs = { 26, 27, 28, 32 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Dwarf Paladin L42",     race = "Dwarf",    class = "PALADIN", level = 42, startPos = makePos(1434, 27.0, 77.3), startFPs = { 2, 6, 8, 12, 19 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Human Mage L48",        race = "Human",    class = "MAGE",    level = 48, startPos = makePos(1446, 52.5, 27.9), startFPs = { 2, 6, 39, 40 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Skyborne Hunter L18",   race = "Skyborne", class = "HUNTER",  level = 18, startPos = makePos(1453, 62.0, 72.0), startFPs = { 2 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Orc Shaman L28",        race = "Orc",      class = "SHAMAN",  level = 28, startPos = makePos(1413, 52.0, 30.3), startFPs = { 23, 25, 29, 77 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Tauren Druid L45",      race = "Tauren",   class = "DRUID",   level = 45, startPos = makePos(1444, 74.8, 45.1), startFPs = { 22, 23, 25, 42 }, maxSteps = 30 },
    { scale = "macro", name = "Macro Undead Mage L55",       race = "Undead",   class = "MAGE",    level = 55, startPos = makePos(1423, 75.0, 52.0), startFPs = { 11, 13, 67, 68 }, maxSteps = 30 },
}

local toRun = {}
if optScale == "all" or optScale == "micro" then
    for _, s in ipairs(MICRO_SCENARIOS) do toRun[#toRun + 1] = s end
end
if optScale == "all" or optScale == "meso" then
    for _, s in ipairs(MESO_SCENARIOS) do toRun[#toRun + 1] = s end
end
if optScale == "all" or optScale == "macro" then
    for _, s in ipairs(MACRO_SCENARIOS) do toRun[#toRun + 1] = s end
end

local filtered = {}
for _, s in ipairs(toRun) do
    if not optOnly or s.name:lower():find(optOnly, 1, true) then
        filtered[#filtered + 1] = s
    end
end
toRun = filtered

local results = {}
local agg = {
    scenarios = 0, totalSteps = 0, pingPongs = 0, bounces = 0, caveClips = 0,
    doubleFarms = 0, zigZags = 0, badHearths = 0, stuck = 0, maxSliceMs = 0,
    tortSum = 0, tortCnt = 0, wastedSum = 0, p95Max = 0,
}

print(string.format("=== ChronoRoute Multi-Scale Quest-Loop Simulator (scale=%s, n=%d, 3d=%s) ===", optScale, #toRun, optNo3D and "off" or "on"))
io.stdout:flush()
for _, spec in ipairs(toRun) do
    local scT0 = os.clock()
    local r = runScenario(spec)
    local scDt = os.clock() - scT0
    results[#results + 1] = r
    agg.scenarios = agg.scenarios + 1
    agg.totalSteps = agg.totalSteps + r.steps
    agg.pingPongs = agg.pingPongs + r.npcPingPongCount
    agg.bounces = agg.bounces + r.prematureHubBounceCount
    agg.caveClips = agg.caveClips + r.caveWallShortcutCount
    agg.doubleFarms = agg.doubleFarms + r.doubleFarmCampRevisits
    agg.zigZags = agg.zigZags + r.acuteZigZagCount
    agg.badHearths = agg.badHearths + r.badIntraZoneHearthCount
    agg.stuck = agg.stuck + r.stuckCount
    agg.wastedSum = agg.wastedSum + r.wastedTravelPct
    if r.hubTortuosityRatio and r.hubTortuosityRatio > 0 then
        agg.tortSum = agg.tortSum + r.hubTortuosityRatio
        agg.tortCnt = agg.tortCnt + 1
    end
    if r.sliceMaxMs > agg.maxSliceMs then agg.maxSliceMs = r.sliceMaxMs end
    if r.sliceP95Ms > agg.p95Max then agg.p95Max = r.sliceP95Ms end

    print(string.format(
        "  [%-5s] %-38s st=%2d pp=%d bnc=%d tort=%.2f cav=%d df=%d zz=%d hsB=%d trv=%4.1f%% xph=%6.0f p95=%4.1fms max=%5.1fms (%.1fs)%s",
        r.scale, r.name, r.steps,
        r.npcPingPongCount, r.prematureHubBounceCount, r.hubTortuosityRatio,
        r.caveWallShortcutCount, r.doubleFarmCampRevisits, r.acuteZigZagCount, r.badIntraZoneHearthCount,
        r.wastedTravelPct, r.xpPerHour, r.sliceP95Ms, r.sliceMaxMs, scDt,
        r.stuckCount > 0 and " [STUCK]" or ""
    ))
    io.stdout:flush()
end

local meanTort = agg.tortCnt > 0 and (agg.tortSum / agg.tortCnt) or 1.0
local meanWasted = agg.scenarios > 0 and (agg.wastedSum / agg.scenarios) or 0
print("")
print(string.format(
    "SUMMARY: scenarios=%d steps=%d | pingPong=%d bounce=%d meanTort=%.3f caveClip=%d | doubleFarm=%d zigZag=%d badHS=%d stuck=%d | meanTravel=%.1f%% worstP95=%.1fms maxSlice=%.1fms",
    agg.scenarios, agg.totalSteps,
    agg.pingPongs, agg.bounces, meanTort, agg.caveClips,
    agg.doubleFarms, agg.zigZags, agg.badHearths, agg.stuck,
    meanWasted, agg.p95Max, agg.maxSliceMs
))

if optJson then
    local function esc(s) return '"' .. tostring(s or ""):gsub('\\', '\\\\'):gsub('"', '\\"') .. '"' end
    local out = assert(io.open(optJson, "w"))
    out:write('{\n"summary":{')
    out:write(string.format('"scenarios":%d,"steps":%d,"pingPong":%d,"bounce":%d,"meanTort":%.3f,"caveClip":%d,"doubleFarm":%d,"zigZag":%d,"badHS":%d,"stuck":%d,"meanTravelPct":%.1f,"worstP95Ms":%.2f,"maxSliceMs":%.2f',
        agg.scenarios, agg.totalSteps, agg.pingPongs, agg.bounces, meanTort, agg.caveClips,
        agg.doubleFarms, agg.zigZags, agg.badHearths, agg.stuck, meanWasted, agg.p95Max, agg.maxSliceMs))
    out:write('},\n"scenarios":[\n')
    for i, r in ipairs(results) do
        if i > 1 then out:write(",\n") end
        out:write(string.format(
            '  {"scale":%s,"name":%s,"steps":%d,"endLevel":%d,"preset":%s,"totalSec":%.1f,"travelSec":%.1f,"workSec":%.1f,"walkYds":%.0f,"wastedTravelPct":%.1f,"xpPerHour":%.0f,"goldPerHour":%.2f,"hearthUses":%d,"npcPingPongCount":%d,"prematureHubBounceCount":%d,"hubTortuosityRatio":%.3f,"caveWallShortcutCount":%d,"doubleFarmCampRevisits":%d,"acuteZigZagCount":%d,"badIntraZoneHearthCount":%d,"stuckCount":%d,"fullSolves":%d,"partials":%d,"partialGapAvgSec":%.1f,"sliceP50Ms":%.2f,"sliceP95Ms":%.2f,"sliceMaxMs":%.2f}',
            esc(r.scale), esc(r.name), r.steps, r.endLevel, esc(r.effectivePreset),
            r.totalSec, r.travelSec, r.workSec, r.totalWalkYards, r.wastedTravelPct,
            r.xpPerHour, r.goldPerHour, r.hearthUses, r.npcPingPongCount, r.prematureHubBounceCount,
            r.hubTortuosityRatio, r.caveWallShortcutCount, r.doubleFarmCampRevisits, r.acuteZigZagCount,
            r.badIntraZoneHearthCount, r.stuckCount, r.fullSolveCalls, r.partialCalls, r.partialGapAvgSec,
            r.sliceP50Ms, r.sliceP95Ms, r.sliceMaxMs
        ))
    end
    out:write('\n]}\n')
    out:close()
    print("Wrote JSON telemetry to " .. optJson)
end
