-- Headless ChronoRoute Whole-World Forever Connected-Graph Environment Exporter
-- Exports all populated Forever zones, Alliance/Horde quests, multi-modal travel network,
-- terrain geodesic graphs, and shared-mob/item synergies for hierarchical Macro+Micro ML training.
-- Usage: lua.exe tools/ml/export_sim_env.lua [--out=path/to/world_sim_env.json]

local outPath = nil
local geodesicOverride = nil
for _, a in ipairs(arg or {}) do
    local m = tostring(a):match("^%-%-out=(.+)$")
    if m then outPath = m end
    local g = tostring(a):match("^%-%-geodesic=(.+)$")
    if g then geodesicOverride = g end
end
if not outPath then
    outPath = (os.getenv("TEMP") or os.getenv("TMP") or "/tmp") .. "/chronoroute_world_sim_env.json"
end

-- Minimal WoW API shim for headless loading
_G.ChronoRoute = nil
_G.LibStub = nil
_G.SlashCmdList = {}
_G.SLASH_CHRONOROUTE1 = nil
_G.GetBuildInfo = function() return "1.14.0", "1", "Jan 1", 16001 end
_G.GetTime = function() return 1000 end
_G.UnitLevel = function() return 60 end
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
        if norm:match("%.lua$") and not norm:match("^Data/ChronoNav/") then
            if norm == "Data/GeodesicGraph_Forever.lua" then
                local srcPath = geodesicOverride or norm
                local fCheck = io.open(srcPath, "r")
                if fCheck then
                    fCheck:close()
                    LoadFile(srcPath)
                end
            else
                LoadFile(norm)
            end
        end
    end
end

local CR = assert(_G.ChronoRoute, "ChronoRoute namespace failed to load")
local net = CR.Navigation.TravelNetwork
local qg = CR.Graph.QuestGraph
local rs = CR.Solver.RouteSolver
local qdb = CR.Providers.QuestieDB
local hr = CR.Automation and CR.Automation.HearthstoneRouting
local ct = CR.Automation and CR.Automation.ClassTrainerRouting
local cp = CR.Solver and CR.Solver.ClassQuestPlanner
local pp = CR.Solver and CR.Solver.ProfessionPlanner
local pgov = CR.Providers and CR.Providers.PrebuiltGraph

local ALLIANCE_RACE_MASK = 1 + 4 + 8 + 64 + 1024 + 2097152 + 4294967296
local HORDE_RACE_MASK = 2 + 16 + 32 + 128 + 256 + 512 + 8589934592

local function JsonEscape(s)
    s = tostring(s or "")
    s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", ""):gsub("\t", "\\t")
    return '"' .. s .. '"'
end

local function Round(v, dec)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return 0 end
    local m = 10 ^ (dec or 2)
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

local function encNumArr(arr, prec)
    local parts = {}
    for i = 1, #arr do parts[i] = tostring(prec and Round(arr[i], prec) or arr[i]) end
    return "[" .. table.concat(parts, ",") .. "]"
end

local function ResolveFaction(rec)
    if rec.reqFaction == "Alliance" then return "Alliance" end
    if rec.reqFaction == "Horde" then return "Horde" end
    local rm = tonumber(rec.reqRaceMask)
    if rm and rm > 0 and qdb and qdb.MasksOverlap then
        local canA = qdb.MasksOverlap(rm, ALLIANCE_RACE_MASK)
        local canH = qdb.MasksOverlap(rm, HORDE_RACE_MASK)
        if canA and not canH then return "Alliance" end
        if canH and not canA then return "Horde" end
        if not canA and not canH then return "None" end
    end
    return "Both"
end

local function ProjectLoc(loc, fallbackZoneID)
    if type(loc) ~= "table" then return nil end
    local uiMapID = loc.uiMapID or fallbackZoneID
    local isWorldInput = (loc.coordSpace == "world")
        or (loc.coordSpace == nil and loc.x and loc.y and (math.abs(loc.x) > 100 or math.abs(loc.y) > 100))
    local copy = {
        uiMapID = uiMapID,
        instanceID = loc.instanceID or (uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(uiMapID)) or 1,
        x = loc.x,
        y = loc.y,
        mapX = loc.mapX or (not isWorldInput and loc.x) or nil,
        mapY = loc.mapY or (not isWorldInput and loc.y) or nil,
        coordSpace = isWorldInput and "world" or (loc.coordSpace or "map"),
        _isWorld = isWorldInput and true or nil,
    }
    local w = (net and net.ToWorldPos and net:ToWorldPos(copy)) or copy
    if not w or not IsFiniteNum(w.x) or not IsFiniteNum(w.y) then
        return nil
    end
    -- Skip degenerate 0,0 world coords unless legitimately in a valid city/zone
    local instID = tonumber(w.instanceID) or copy.instanceID or 1
    if not IsFiniteNum(w.x) or not IsFiniteNum(w.y) then return nil end
    return {
        uiMapID = uiMapID or w.uiMapID or 0,
        instanceID = instID,
        wx = Round(w.x, 1),
        wy = Round(w.y, 1),
        mx = Round(copy.mapX or loc.x or 50, 2),
        my = Round(copy.mapY or loc.y or 50, 2),
        npcID = loc.npcID or loc.objID or loc.id or 0,
    }
end

-- Build full world graph from PrebuiltGraph + Registry
local baseSnap = {
    flavor = "forever",
    level = 60,
    faction = "Alliance",
    raceID = 4, raceFile = "NightElf", raceMask = 8,
    classFile = "DRUID",
    xpPct = 0,
    position = { uiMapID = 2482, instanceID = 1, x = 20, y = 55, coordSpace = "map" },
    knownFlightNodes = {},
    completedQuests = {},
    activeQuests = {},
    reputations = {},
    skills = {},
    travelSpeedYPS = 14.0,
    questLogCap = 40,
}

local records = CR.Providers.Registry:CollectQuests(baseSnap, { fullGraph = true })
local graph = qg:New():BuildFromRecords(records)

-- Export all locatable outdoor/city quests across all Forever zones
local exportedQuests = {}
local validQSet = {}
local zoneStats = {}

local function ensureZoneStat(uiMapID, instID)
    if not uiMapID or uiMapID <= 0 then return nil end
    local zs = zoneStats[uiMapID]
    if not zs then
        local zName = (net and net.ZONE_NAMES and net.ZONE_NAMES[uiMapID]) or ("Zone " .. tostring(uiMapID))
        local mobInfo = net and net.ZONE_MOB_LEVELS and net.ZONE_MOB_LEVELS[uiMapID]
        local canonicalInst = (mobInfo and mobInfo.instanceID)
            or (net and net.GetInstanceForMap and net:GetInstanceForMap(uiMapID))
            or instID or 1
        zs = {
            uiMapID = uiMapID,
            name = zName,
            instanceID = canonicalInst,
            minLevel = (mobInfo and mobInfo.min) or 99,
            maxLevel = (mobInfo and mobInfo.max) or 1,
            questCount = 0,
            allianceQuests = 0,
            hordeQuests = 0,
            sumX_A = 0, sumY_A = 0, cntA = 0,
            sumX_H = 0, sumY_H = 0, cntH = 0,
        }
        zoneStats[uiMapID] = zs
    end
    return zs
end

for _, qID in ipairs(SortedKeys(graph.quests)) do
    local rec = graph.quests[qID]
    if rec and not rec.isDungeon and not rec.isRepeatable
        and not rec.isInteriorFinisher and not rec.hasInteriorFinisher and not rec.hasMissingFinisher
        and not rec.isSeasonalEvent and not rec.isHidden
    then
        local faction = ResolveFaction(rec)
        if faction ~= "None" then
            local pNode = graph.nodes["pickup:" .. qID]
            local tNode = graph.nodes["turnin:" .. qID]
            local pLocRaw = pNode and pNode.locations and pNode.locations[1]
            local tLocRaw = tNode and tNode.locations and tNode.locations[1]
            local zMap = rec.zoneMapID or (pLocRaw and pLocRaw.uiMapID) or (tLocRaw and tLocRaw.uiMapID)
            local pLoc = pLocRaw and ProjectLoc(pLocRaw, zMap)
            local tLoc = tLocRaw and ProjectLoc(tLocRaw, zMap)
            if pLoc and tLoc and (pLoc.instanceID == 0 or pLoc.instanceID == 1 or pLoc.instanceID == 2521)
                and (tLoc.instanceID == 0 or tLoc.instanceID == 1 or tLoc.instanceID == 2521)
                and zMap and zMap > 0
            then
                local objs = {}
                for oi, ob in ipairs(rec.objectives or {}) do
                    local nid = "obj:" .. qID .. ":" .. tostring(ob.index or oi)
                    local oNode = graph.nodes[nid]
                    if oNode and oNode.locations and #oNode.locations > 0 then
                        local oLoc = ProjectLoc(oNode.locations[1], zMap)
                        if oLoc then
                            local targetIDs = {}
                            local seenT = {}
                            for _, l in ipairs(oNode.locations or {}) do
                                local tid = l.npcID or l.objID or l.targetID or l.id
                                if type(tid) == "number" and tid > 0 and not seenT[tid] then
                                    seenT[tid] = true
                                    targetIDs[#targetIDs + 1] = tid
                                end
                            end
                            objs[#objs + 1] = {
                                id = nid,
                                kind = ob.kind or "kill",
                                workSec = Round(oNode.estimatedWorkSeconds or 45, 1),
                                itemID = ob.itemID or 0,
                                targetIDs = targetIDs,
                                loc = oLoc,
                            }
                        end
                    end
                end
                validQSet[qID] = true
                local zs = ensureZoneStat(zMap, pLoc.instanceID)
                if zs then
                    zs.questCount = zs.questCount + 1
                    local ml = rec.minLevel or 1
                    local ql = rec.questLevel or ml
                    if ml > 0 and ml < zs.minLevel then zs.minLevel = ml end
                    if ql > zs.maxLevel and ql <= 62 then zs.maxLevel = ql end
                    if faction == "Alliance" or faction == "Both" then
                        zs.allianceQuests = zs.allianceQuests + 1
                        zs.sumX_A = zs.sumX_A + pLoc.wx
                        zs.sumY_A = zs.sumY_A + pLoc.wy
                        zs.cntA = zs.cntA + 1
                    end
                    if faction == "Horde" or faction == "Both" then
                        zs.hordeQuests = zs.hordeQuests + 1
                        zs.sumX_H = zs.sumX_H + pLoc.wx
                        zs.sumY_H = zs.sumY_H + pLoc.wy
                        zs.cntH = zs.cntH + 1
                    end
                end
                local cqInfo = (cp and cp.ClassifyQuest) and cp:ClassifyQuest(rec, qID) or nil
                local pqInfo = (pp and pp.ClassifyQuest) and pp:ClassifyQuest(rec, qID) or nil
                exportedQuests[#exportedQuests + 1] = {
                    qID = qID,
                    name = rec.name or ("Quest " .. qID),
                    zoneMapID = zMap,
                    faction = faction,
                    raceMask = tonumber(rec.reqRaceMask) or 0,
                    classMask = rec.reqClassMask or 0,
                    minLevel = rec.minLevel or 1,
                    questLevel = rec.questLevel or rec.minLevel or 1,
                    rewardXP = rec.rewardXP or 0,
                    rewardCopper = tonumber(rec.rewardCopper) or 0,
                    downstreamXP = rec.downstreamXP or 0,
                    downstreamCount = rec.downstreamCount or 0,
                    isElite = rec.isElite == true,
                    isDirectTurnin = rec.isDirectTurnin == true,
                    isDungeon = rec.isDungeon == true,
                    dungeonID = tonumber(rec.dungeonID) or 0,
                    cq = cqInfo,
                    pq = pqInfo,
                    rewardRep = rec.rewardRep or {},
                    minRep = rec.minRep,
                    reqSkill = rec.reqSkill,
                    prereqAll = rec.prereqAll or {},
                    prereqAny = rec.prereqAny or {},
                    exclusiveWith = rec.exclusiveWith or {},
                    blockedAfter = rec.blockedAfter or {},
                    unlocks = (graph.unlocks and graph.unlocks[qID]) or {},
                    pickupLoc = pLoc,
                    turninLoc = tLoc,
                    pickupWorkSec = Round((pNode and pNode.estimatedWorkSeconds) or 3, 1),
                    turninWorkSec = Round((tNode and tNode.estimatedWorkSeconds) or 3, 1),
                    objectives = objs,
                    _rec = rec,
                }
            end
        end
    end
end

-- Filter prereqs/unlocks/exclusives to validQSet
for _, q in ipairs(exportedQuests) do
    local pa, po, ul, ex, ba = {}, {}, {}, {}, {}
    for _, pid in ipairs(q.prereqAll) do if validQSet[pid] then pa[#pa + 1] = pid end end
    for _, pid in ipairs(q.prereqAny) do if validQSet[pid] then po[#po + 1] = pid end end
    for _, cid in ipairs(q.unlocks) do if validQSet[cid] then ul[#ul + 1] = cid end end
    for _, eid in ipairs(q.exclusiveWith) do if validQSet[eid] then ex[#ex + 1] = eid end end
    for _, bid in ipairs(q.blockedAfter) do if validQSet[bid] then ba[#ba + 1] = bid end end
    q.prereqAll = pa
    q.prereqAny = po
    q.unlocks = ul
    q.exclusiveWith = ex
    q.blockedAfter = ba
    q.downstreamCount = math.max(q.downstreamCount, #ul)
end

-- Fast inverted spatial + target index for cross-quest pickup-objective synergy extraction
local objByItem = {}
local objByTarget = {}
local objByCell = {}
local allObjRefs = {}

for _, q in ipairs(exportedQuests) do
    for _, ob in ipairs(q.objectives) do
        local ref = { qID = q.qID, q = q, ob = ob, oNode = graph.nodes[ob.id] }
        allObjRefs[#allObjRefs + 1] = ref
        if ob.itemID and ob.itemID > 0 then
            local b = objByItem[ob.itemID]
            if not b then b = {}; objByItem[ob.itemID] = b end
            b[#b + 1] = ref
        end
        for _, tid in ipairs(ob.targetIDs or {}) do
            local b = objByTarget[tid]
            if not b then b = {}; objByTarget[tid] = b end
            b[#b + 1] = ref
        end
        local l = ob.loc
        local ckey = string.format("%d:%d:%d", l.instanceID, math.floor(l.wx / 300), math.floor(l.wy / 300))
        local cb = objByCell[ckey]
        if not cb then cb = {}; objByCell[ckey] = cb end
        cb[#cb + 1] = ref
    end
end

local synergies = {}
local seenSynPair = {}
for _, pq in ipairs(exportedQuests) do
    local pFaction = pq.faction
    local candRefs = {}
    local seenRef = {}
    local function addRef(ref)
        if ref and ref.qID ~= pq.qID and not seenRef[ref] then
            local oFaction = ref.q.faction
            if pFaction == "Both" or oFaction == "Both" or pFaction == oFaction then
                seenRef[ref] = true
                candRefs[#candRefs + 1] = ref
            end
        end
    end
    for _, pob in ipairs(pq.objectives) do
        if pob.itemID and pob.itemID > 0 and objByItem[pob.itemID] then
            for _, ref in ipairs(objByItem[pob.itemID]) do addRef(ref) end
        end
        for _, tid in ipairs(pob.targetIDs or {}) do
            if objByTarget[tid] then
                for _, ref in ipairs(objByTarget[tid]) do addRef(ref) end
            end
        end
        local l = pob.loc
        local cx = math.floor(l.wx / 300)
        local cy = math.floor(l.wy / 300)
        for dx = -1, 1 do
            for dy = -1, 1 do
                local cb = objByCell[string.format("%d:%d:%d", l.instanceID, cx + dx, cy + dy)]
                if cb then
                    for _, ref in ipairs(cb) do addRef(ref) end
                end
            end
        end
    end
    for _, ref in ipairs(candRefs) do
        if ref.oNode then
            local kind, save = rs:ComputePickupObjectiveOverlap(pq._rec, ref.oNode, graph)
            if kind and save and save > 0 then
                local pk = tostring(pq.qID) .. "|" .. ref.ob.id
                if not seenSynPair[pk] then
                    seenSynPair[pk] = true
                    synergies[#synergies + 1] = {
                        pQID = pq.qID,
                        oNodeID = ref.ob.id,
                        kind = kind,
                        saveSec = Round(save, 1),
                    }
                end
            end
        end
    end
end

-- Determine zone hearth hubs for Alliance & Horde using FALLBACK_INNS -> FLIGHT_NODES -> zone centroid
local innByZone = {}
if hr and hr.FALLBACK_INNS then
    for _, inn in ipairs(hr.FALLBACK_INNS) do
        local loc = ProjectLoc({ uiMapID = inn.mapID, x = inn.x, y = inn.y, coordSpace = "map" }, inn.mapID)
        if loc then
            innByZone[inn.mapID] = innByZone[inn.mapID] or {}
            if inn.faction == "A" or inn.faction == "B" then
                innByZone[inn.mapID].Alliance = innByZone[inn.mapID].Alliance or loc
            end
            if inn.faction == "H" or inn.faction == "B" then
                innByZone[inn.mapID].Horde = innByZone[inn.mapID].Horde or loc
            end
        end
    end
end

local fpByZone = {}
for id, fn in pairs(net.FLIGHT_NODES or {}) do
    if type(id) == "number" and fn.uiMapID then
        local loc = {
            uiMapID = fn.uiMapID,
            instanceID = fn.instanceID,
            wx = Round(fn.x, 1),
            wy = Round(fn.y, 1),
            mx = Round(fn.mapX or 50, 2),
            my = Round(fn.mapY or 50, 2),
        }
        fpByZone[fn.uiMapID] = fpByZone[fn.uiMapID] or {}
        if fn.faction == "Alliance" or fn.faction == "Neutral" then
            fpByZone[fn.uiMapID].Alliance = fpByZone[fn.uiMapID].Alliance or loc
        end
        if fn.faction == "Horde" or fn.faction == "Neutral" then
            fpByZone[fn.uiMapID].Horde = fpByZone[fn.uiMapID].Horde or loc
        end
    end
end

local exportedZones = {}
for _, zID in ipairs(SortedKeys(zoneStats)) do
    local zs = zoneStats[zID]
    if zs.questCount >= 1 then
        if zs.minLevel > 60 then zs.minLevel = 1 end
        if zs.maxLevel < zs.minLevel then zs.maxLevel = zs.minLevel end
        local inns = innByZone[zID] or {}
        local fps = fpByZone[zID] or {}
        local centA = zs.cntA > 0 and { uiMapID = zID, instanceID = zs.instanceID, wx = Round(zs.sumX_A / zs.cntA, 1), wy = Round(zs.sumY_A / zs.cntA, 1), mx = 50, my = 50 } or nil
        local centH = zs.cntH > 0 and { uiMapID = zID, instanceID = zs.instanceID, wx = Round(zs.sumX_H / zs.cntH, 1), wy = Round(zs.sumY_H / zs.cntH, 1), mx = 50, my = 50 } or nil
        local hearthA = inns.Alliance or fps.Alliance or centA or centH
        local hearthH = inns.Horde or fps.Horde or centH or centA
        exportedZones[#exportedZones + 1] = {
            uiMapID = zID,
            name = zs.name,
            instanceID = zs.instanceID,
            minLevel = zs.minLevel,
            maxLevel = zs.maxLevel,
            questCount = zs.questCount,
            allianceQuests = zs.allianceQuests,
            hordeQuests = zs.hordeQuests,
            hearthA = hearthA,
            hearthH = hearthH,
        }
    end
end

-- Serialize JSON
local out = {}
local function w(s) out[#out + 1] = s end
local function encLoc(l)
    if not l then return "null" end
    return string.format('{"m":%d,"i":%d,"wx":%.1f,"wy":%.1f,"mx":%.2f,"my":%.2f,"npc":%d}',
        l.uiMapID or 0, l.instanceID or 1, l.wx or 0, l.wy or 0, l.mx or 50, l.my or 50, l.npcID or 0)
end

w('{\n"generatedAt":"whole_world_forever_export_v4",\n"unifiedChronoNav":true,\n')

-- Zones
w('"zones":[\n')
for zi, z in ipairs(exportedZones) do
    if zi > 1 then w(",\n") end
    w(string.format('  {"uiMapID":%d,"name":%s,"instanceID":%d,"minLevel":%d,"maxLevel":%d,"questCount":%d,"allianceQuests":%d,"hordeQuests":%d,"hearthA":%s,"hearthH":%s}',
        z.uiMapID, JsonEscape(z.name), z.instanceID, z.minLevel, z.maxLevel, z.questCount, z.allianceQuests, z.hordeQuests, encLoc(z.hearthA), encLoc(z.hearthH)))
end
w('\n],\n"zoneMobLevels":{')
local zmlKeys = SortedKeys(net and net.ZONE_MOB_LEVELS or {})
for zi, zID in ipairs(zmlKeys) do
    local zm = net.ZONE_MOB_LEVELS[zID]
    if zi > 1 then w(",") end
    w(string.format('"%d":{"min":%d,"max":%d,"elite":%d,"i":%d}',
        zID, zm.min or 1, zm.max or 60, zm.eliteLevel or 0, zm.instanceID or 1))
end
w('},\n')

-- Travel Network (flightNodes, flightEdges, transports, teleports, geodesic)
w('"travel":{\n  "flightNodes":[\n')
local fpKeys = SortedKeys(net.FLIGHT_NODES or {})
local fpWritten = 0
for _, id in ipairs(fpKeys) do
    local fn = net.FLIGHT_NODES[id]
    if fn and IsFiniteNum(fn.x) and IsFiniteNum(fn.y) then
        if fpWritten > 0 then w(",\n") end
        fpWritten = fpWritten + 1
        local dtStr = "{}"
        if fn.directTargets then
            local parts = {}
            for _, tid in ipairs(SortedKeys(fn.directTargets)) do
                parts[#parts + 1] = string.format('"%s":%d', tostring(tid), fn.directTargets[tid])
            end
            dtStr = "{" .. table.concat(parts, ",") .. "}"
        end
        w(string.format('    {"id":%s,"name":%s,"faction":%s,"uiMapID":%d,"instanceID":%d,"wx":%.1f,"wy":%.1f,"mx":%.2f,"my":%.2f,"druidOnly":%s,"directTargets":%s}',
            JsonEscape(tostring(id)), JsonEscape(fn.name), JsonEscape(fn.faction or "Neutral"),
            fn.uiMapID or 0, fn.instanceID or 1, fn.x, fn.y, fn.mapX or 50, fn.mapY or 50,
            fn.druidOnly and "true" or "false", dtStr))
    end
end
w('\n  ],\n  "flightEdges":{\n')
local feSrcKeys = SortedKeys(CR.Data and CR.Data.FlightPaths or {})
for si, srcID in ipairs(feSrcKeys) do
    if si > 1 then w(",\n") end
    local targets = CR.Data.FlightPaths[srcID]
    local parts = {}
    for _, dstID in ipairs(SortedKeys(targets)) do
        local e = targets[dstID]
        if e and IsFiniteNum(e.s) then
            parts[#parts + 1] = string.format('"%s":%.1f', tostring(dstID), e.s)
        end
    end
    w(string.format('    "%s":{%s}', tostring(srcID), table.concat(parts, ",")))
end
w('\n  },\n  "transports":[\n')
for ti, tr in ipairs(net.TRANSPORTS or {}) do
    if ti > 1 then w(",\n") end
    local fLoc = ProjectLoc(tr.from, tr.from and tr.from.uiMapID)
    local tLoc = ProjectLoc(tr.to, tr.to and tr.to.uiMapID)
    w(string.format('    {"id":%s,"kind":%s,"faction":%s,"race":%s,"bidirectional":%s,"seconds":%.1f,"from":%s,"to":%s}',
        JsonEscape(tr.id), JsonEscape(tr.kind), JsonEscape(tr.faction or "Neutral"), JsonEscape(tr.race or ""),
        tr.bidirectional and "true" or "false", tr.seconds or 180, encLoc(fLoc), encLoc(tLoc)))
end
w('\n  ],\n  "teleports":[\n')
for ti, tp in ipairs(net.TELEPORTS or {}) do
    if ti > 1 then w(",\n") end
    local toLoc = ProjectLoc(tp.to, tp.to and tp.to.uiMapID)
    w(string.format('    {"spellID":%d,"name":%s,"faction":%s,"classFile":%s,"castSeconds":%.1f,"to":%s}',
        tp.spellID or 0, JsonEscape(tp.name), JsonEscape(tp.faction or "Neutral"),
        JsonEscape(tp.classFile or ""), tp.castSeconds or 12, encLoc(toLoc)))
end
w('\n  ],\n  "geodesic":{\n')
local geoInstKeys = SortedKeys(CR.PrebuiltGeodesic or {})
local geoWritten = 0
for _, instID in ipairs(geoInstKeys) do
    local pg = CR.PrebuiltGeodesic[instID]
    if type(pg) == "table" and (pg.n or 0) > 0 then
        if geoWritten > 0 then w(",\n") end
        geoWritten = geoWritten + 1
        w(string.format('    "%d":{"n":%d,"nx":%s,"ny":%s,"nm":%s,"adj":[',
            instID, pg.n, encNumArr(pg.nx, 0), encNumArr(pg.ny, 0), encNumArr(pg.nm, 0)))
        for vi = 1, pg.n do
            if vi > 1 then w(",") end
            w(encNumArr(pg.adj[vi] or {}))
        end
        w(']}')
    end
end
w('\n  }\n},\n')

-- Class Trainers
w('"classTrainers":{\n')
local ctClasses = SortedKeys(ct and ct.TRAINERS_BY_CLASS or {})
for ci, cls in ipairs(ctClasses) do
    if ci > 1 then w(",\n") end
    w(string.format('  %s:[', JsonEscape(cls)))
    local list = ct.TRAINERS_BY_CLASS[cls] or {}
    local written = 0
    for _, tr in ipairs(list) do
        local loc = ProjectLoc({ uiMapID = tr.mapID, x = tr.x, y = tr.y, coordSpace = "map", npcID = tr.npcID }, tr.mapID)
        if loc then
            if written > 0 then w(",") end
            written = written + 1
            w(string.format('{"npcID":%d,"name":%s,"faction":%s,"loc":%s}',
                tr.npcID or 0, JsonEscape(tr.name), JsonEscape(tr.faction or "Both"), encLoc(loc)))
        end
    end
    w(']')
end
w('\n},\n')

-- Professions (12 skills, trainers, Expert books & key vendor recipes)
w('"professions":{\n  "list":[')
local profKeys = SortedKeys(pp and pp.PROFESSIONS or {})
for pi, sid in ipairs(profKeys) do
    if pi > 1 then w(",") end
    local pr = pp.PROFESSIONS[sid]
    w(string.format('{"id":%d,"name":%s,"secondary":%s,"bookExpert":%s,"questArtisan":%s}',
        pr.id or sid, JsonEscape(pr.name), pr.secondary and "true" or "false",
        pr.bookExpert and "true" or "false", pr.questArtisan and "true" or "false"))
end
w('],\n  "trainers":[')
local ptWritten = 0
for _, tr in ipairs(pp and pp.TRAINERS or {}) do
    local loc = ProjectLoc({ uiMapID = tr.mapID, x = tr.x, y = tr.y, coordSpace = "map", npcID = tr.npcID }, tr.mapID)
    if loc then
        if ptWritten > 0 then w(",") end
        ptWritten = ptWritten + 1
        w(string.format('{"skillID":%d,"tier":%s,"maxCap":%d,"npcID":%d,"name":%s,"faction":%s,"loc":%s}',
            tr.skillID or 0, JsonEscape(tr.tier or "artisan"), tr.maxCap or 300, tr.npcID or 0,
            JsonEscape(tr.name), JsonEscape(tr.faction or "B"), encLoc(loc)))
    end
end
w('],\n  "recipes":[')
local prWritten = 0
for _, recp in ipairs(pp and pp.VENDOR_RECIPES or {}) do
    local loc = ProjectLoc({ uiMapID = recp.mapID, x = recp.x, y = recp.y, coordSpace = "map", npcID = recp.npcID }, recp.mapID)
    if loc then
        if prWritten > 0 then w(",") end
        prWritten = prWritten + 1
        w(string.format('{"itemID":%d,"name":%s,"skillID":%d,"minSkill":%d,"maxSkill":%d,"exactCap":%d,"faction":%s,"loc":%s}',
            recp.itemID or 0, JsonEscape(recp.name), recp.skillID or 0, recp.minSkill or 1, recp.maxSkill or 300,
            recp.exactCap or 0, JsonEscape(recp.faction or "B"), encLoc(loc)))
    end
end
w(']\n},\n')

-- Dungeons Catalog
w('"dungeons":[\n')
local dCat = (pgov and pgov.GetDungeonCatalog) and pgov:GetDungeonCatalog("forever") or {}
local dKeys = SortedKeys(dCat)
for di, did in ipairs(dKeys) do
    if di > 1 then w(",\n") end
    local d = dCat[did]
    local ent = d.ent and ProjectLoc({ uiMapID = d.ent.m, x = d.ent.x, y = d.ent.y, coordSpace = "map" }, d.ent.m) or nil
    local qmParts = {}
    for _, qid in ipairs(d.q or {}) do
        local qrec = graph.quests and graph.quests[qid]
        if qrec then
            qmParts[#qmParts + 1] = string.format('{"id":%d,"f":%s,"ml":%d,"ql":%d,"xp":%d,"pa":%s}',
                qid, JsonEscape(ResolveFaction(qrec)), qrec.minLevel or d.ml or 1,
                qrec.questLevel or d.ml or 1, qrec.rewardXP or 0, encNumArr(qrec.prereqAll or {}))
        end
    end
    w(string.format('  {"id":%d,"name":%s,"ml":%d,"xl":%d,"z":%d,"isRaid":%s,"ent":%s,"q":%s,"qMeta":[%s]}',
        tonumber(did) or 0, JsonEscape(d.n), d.ml or 1, d.xl or 60, d.z or 0,
        d.isRaid and "true" or "false", encLoc(ent), encNumArr(d.q or {}), table.concat(qmParts, ",")))
end
w('\n],\n')

-- World Quests
w('"quests":[\n')
for qi, q in ipairs(exportedQuests) do
    if qi > 1 then w(",\n") end
    local cqJson = "null"
    if q.cq and q.cq.tier then
        cqJson = string.format('{"t":%s,"min":%d,"max":%d}',
            JsonEscape(q.cq.tier), q.cq.idealMin or q.minLevel or 1, q.cq.idealMax or 60)
    end
    local pqJson = "null"
    if q.pq and q.pq.tier then
        pqJson = string.format('{"t":%s,"sid":%d,"ms":%d,"min":%d,"max":%d}',
            JsonEscape(q.pq.tier), q.pq.skillID or 0, q.pq.minSkill or 0, q.pq.idealMin or q.minLevel or 1, q.pq.idealMax or 60)
    end
    local repParts = {}
    for _, rp in ipairs(q.rewardRep or {}) do
        if type(rp.factionID) == "number" and (rp.amount or 0) ~= 0 then
            repParts[#repParts + 1] = string.format('{"f":%d,"a":%d}', rp.factionID, rp.amount)
        end
    end
    local repJson = "[" .. table.concat(repParts, ",") .. "]"
    local mrepJson = "null"
    if q.minRep and q.minRep.factionID then
        mrepJson = string.format('{"f":%d,"s":%d}', q.minRep.factionID, q.minRep.standing or 0)
    end
    local rskJson = "null"
    if q.reqSkill and q.reqSkill.skillID then
        rskJson = string.format('{"sid":%d,"r":%d}', q.reqSkill.skillID, q.reqSkill.rank or 1)
    end
    w(string.format('  {"qID":%d,"name":%s,"z":%d,"f":%s,"rm":"%.0f","cm":%d,"ml":%d,"ql":%d,"xp":%d,"rc":%d,"dx":%d,"dc":%d,"el":%s,"dt":%s,"dng":%s,"did":%d,"cq":%s,"pq":%s,"rep":%s,"mrep":%s,"rsk":%s,"pw":%.1f,"tw":%.1f,"p":%s,"t":%s,"pa":%s,"po":%s,"ul":%s,"ex":%s,"ba":%s,"ob":[',
        q.qID, JsonEscape(q.name), q.zoneMapID, JsonEscape(q.faction), q.raceMask or 0, q.classMask,
        q.minLevel, q.questLevel, q.rewardXP, q.rewardCopper or 0, q.downstreamXP, q.downstreamCount,
        q.isElite and "true" or "false", q.isDirectTurnin and "true" or "false",
        q.isDungeon and "true" or "false", q.dungeonID or 0,
        cqJson, pqJson, repJson, mrepJson, rskJson,
        q.pickupWorkSec, q.turninWorkSec, encLoc(q.pickupLoc), encLoc(q.turninLoc),
        encNumArr(q.prereqAll), encNumArr(q.prereqAny), encNumArr(q.unlocks), encNumArr(q.exclusiveWith), encNumArr(q.blockedAfter)))
    for oi, ob in ipairs(q.objectives) do
        if oi > 1 then w(",") end
        w(string.format('{"id":%s,"k":%s,"w":%.1f,"item":%d,"tids":%s,"l":%s}',
            JsonEscape(ob.id), JsonEscape(ob.kind), ob.workSec, ob.itemID,
            encNumArr(ob.targetIDs or {}), encLoc(ob.loc)))
    end
    w(']}')
end
w('\n],\n')

-- Synergies
w('"synergies":[\n')
for si, s in ipairs(synergies) do
    if si > 1 then w(",\n") end
    w(string.format('  {"pQID":%d,"oNodeID":%s,"kind":%s,"saveSec":%.1f}',
        s.pQID, JsonEscape(s.oNodeID), JsonEscape(s.kind), s.saveSec))
end
w('\n]\n}\n')

local dir = outPath:match("^(.*)[/\\][^/\\]+$")
if dir and dir ~= "" then
    os.execute(('mkdir "%s" 2>nul'):format(dir:gsub("/", "\\")))
end
local f = assert(io.open(outPath, "w"), "Could not open " .. outPath)
f:write(table.concat(out))
f:close()
io.stderr:write(string.format("World Export Complete: %d zones, %d quests, %d synergies -> %s\n",
    #exportedZones, #exportedQuests, #synergies, outPath))
