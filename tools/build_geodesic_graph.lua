-- Offline generator for Data/GeodesicGraph_Forever.lua using LibAPRNavigation-1.0 Forever navmesh.
-- Usage (from ChronoRoute root):
--   lua.exe tools/build_geodesic_graph.lua [--shard=IDX/TOTAL --out=shard.lua] [--merge=s1,s2,...]
-- Without --shard or --merge, builds and writes Data/GeodesicGraph_Forever.lua in one process.

strmatch, strfind, strsub, gsub, format, strbyte =
    string.match, string.find, string.sub, string.gsub, string.format, string.byte
wipe = function(t)
    for k in pairs(t) do t[k] = nil end
    return t
end

local function parseArgs(argv)
    local opts = {}
    for _, a in ipairs(argv or {}) do
        local k, v = a:match("^%-%-([^=]+)=(.+)$")
        if k then
            opts[k] = v
        elseif a:match("^%-%-[^=]+$") then
            opts[a:sub(3)] = true
        end
    end
    return opts
end

local opts = parseArgs(arg)

local addOnsRoot = "..\\"
local function firstExisting(candidates)
    for _, p in ipairs(candidates) do
        local f = io.open(p, "r")
        if f then
            f:close()
            return p
        end
    end
    return nil
end

local navBase = "Libs\\LibAPRNavigation-1.0\\"
do
    local f = io.open(navBase .. "Core.lua", "r")
    if f then
        f:close()
    else
        navBase = addOnsRoot .. "LibAPRNavigation\\LibAPRNavigation-1.0\\"
    end
end

-- Load LibStub + LibDeflate for zlib nav decompression
local libStubPath = assert(
    firstExisting({ "Libs\\LibStub\\LibStub.lua", addOnsRoot .. "LibAPRNavigation\\LibStub.lua" }),
    "Could not locate LibStub.lua"
)
dofile(libStubPath)
local deflateCandidates = {
    addOnsRoot .. "LiteMount\\Libs\\LibDeflate\\LibDeflate.lua",
    addOnsRoot .. "Details\\Libs\\LibDeflate\\LibDeflate.lua",
    addOnsRoot .. "DandersFrames\\Libs\\LibDeflate\\LibDeflate.lua",
    addOnsRoot .. "BetterBlizzFrames\\libs\\LibDeflate\\LibDeflate.lua",
}
local deflatePath = assert(firstExisting(deflateCandidates), "Could not locate LibDeflate.lua in sibling AddOns")
dofile(deflatePath)
local LibDeflate = LibStub("LibDeflate")

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64dec = {}
for i = 1, #b64chars do b64dec[b64chars:byte(i)] = i - 1 end
local function decodeBase64(s)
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

_G.Enum = { CompressionMethod = { Zlib = 1 } }
_G.C_EncodingUtil = {
    DecodeBase64 = decodeBase64,
    DecompressString = function(bytes) return LibDeflate:DecompressZlib(bytes) end,
}

local Lib = LibStub:NewLibrary("LibAPRNavigation-1.0", 999)
Lib.datasets = Lib.datasets or {}
function Lib:RegisterData(profile, key, val)
    self.datasets[profile] = self.datasets[profile] or {}
    self.datasets[profile][key] = val
end
function Lib:BeginModule(name)
    self._mods = self._mods or {}
    self._mods[name] = self._mods[name] or {}
    return self._mods[name]
end
Lib.Instance = {}

local function loadNav(rel)
    assert(loadfile(navBase .. rel))()
end

loadNav("Terrain\\Namespace.lua")
loadNav("Terrain\\Costs.lua")
loadNav("Terrain\\PathGrid.lua")
loadNav("Terrain\\Buildings.lua")
loadNav("Terrain\\Path.lua")
loadNav("Terrain\\Partitions.lua")
loadNav("Terrain\\ForeverBaseData.lua")
-- Omit ForeverBaseDetail.lua during offline batch graph building so blocked cliff/water edges return from coarse search immediately
loadNav("Terrain\\ForeverBase.lua")
loadNav("Terrain\\ForeverProvider.lua")
loadNav("Data\\forever\\Geography.lua")
loadNav("Data\\forever\\Passages.lua")

-- Only decompress nav data when we actually evaluate edges
if not opts.merge then
    local xml = assert(io.open(navBase .. "Data\\forever\\Terrain\\Terrain.xml", "r")):read("*a")
    for f in xml:gmatch('file="([^"]+)"') do
        if f:match("%.lua$") then
            loadNav("Data\\forever\\Terrain\\" .. f)
        end
    end
end

local eng = Lib.ForeverNavigation

-- Load ChronoRoute data modules
local CR = {
    Navigation = {},
    Providers = { Registry = { Register = function() end } },
    PrebuiltGraphs = {},
    Compat = { Flavor = { GetProfile = function() return "forever" end } },
    IsSafeNumber = function(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end,
}
assert(loadfile("Navigation\\TravelNetwork.lua"))("ChronoRoute", CR)
assert(loadfile("Data\\Graph_Forever.lua"))("ChronoRoute", CR)
assert(loadfile("Providers\\PrebuiltGraphProvider.lua"))("ChronoRoute", CR)

local TN = CR.Navigation.TravelNetwork
local PG = CR.Providers.PrebuiltGraph
local DS = CR.PrebuiltGraphs.forever
local DUNGEONS = PG:GetDungeonCatalog("forever")

local ZONES = TN.ZONE_BOUNDS
local function toNavWorld(m, mx, my, rawX, rawY, rawZ, fallbackInst)
    local b = m and ZONES[m]
    if b then
        local wx = rawX
        local wy = rawY
        if not wx or not wy or (math.abs(wx) <= 100 and math.abs(wy) <= 100) then
            local pmx = mx or rawX
            local pmy = my or rawY
            if pmx and pmy then
                wx = b.top + (b.bottom - b.top) * (pmy / 100)
                wy = b.left + (b.right - b.left) * (pmx / 100)
            end
        end
        if wx and wy then
            return b.c, math.floor(wx + 0.5), math.floor(wy + 0.5), m, rawZ
        end
    end
    return nil
end

local function regionTag(c, m, wx, wy)
    if c == 1 then
        if m == 1457 then return "teldrassil_upper" end
        if m == 1438 then
            if wx <= 9050 and wx >= 8000 and wy >= 400 and wy <= 1500 then
                return "ruttheran"
            end
            return "teldrassil_upper"
        end
        if m == 1444 and wy >= 2950 then
            return "feathermoon_isle"
        end
    end
    return "c:" .. tostring(c)
end

local function isTimbermawEdge(u, v)
    local m1, m2 = u.m, v.m
    if not m1 or not m2 or m1 == m2 then return false end
    local set = { [1448] = true, [1450] = true, [1452] = true }
    return set[m1] and set[m2]
end

-- 1. Build deterministic vertices per continent c in {0, 1, 2991}
local CLUSTER_R = tonumber(opts.radius) or 220
local CLUSTER_R2 = CLUSTER_R * CLUSTER_R
local continents = { 0, 1, 2991 }
local vertsByInst = { [0] = {}, [1] = {}, [2991] = {} }

local function tryAddVertex(c, x, y, m, z, priority, isHub)
    local list = vertsByInst[c]
    if not list then return end
    local reg = regionTag(c, m, x, y)
    local minR2 = priority and 900 or CLUSTER_R2 -- 30y dedupe for critical hubs, 180y for quest POIs
    for i = 1, #list do
        local v = list[i]
        if v.reg == reg then
            local dx, dy = v.x - x, v.y - y
            if (dx * dx + dy * dy) <= minR2 then
                if isHub and not v.hub then v.hub = true end
                if z ~= nil and v.z == nil then v.z = z end
                return
            end
        end
    end
    list[#list + 1] = {
        c = c,
        x = x,
        y = y,
        m = m,
        z = z,
        reg = reg,
        hub = isHub == true,
    }
end

-- Priority 1A: Flight nodes
local fpIDs = {}
for id in pairs(TN.FLIGHT_NODES) do
    fpIDs[#fpIDs + 1] = id
end
table.sort(fpIDs, function(a, b) return tostring(a) < tostring(b) end)
for _, id in ipairs(fpIDs) do
    local fn = TN.FLIGHT_NODES[id]
    if fn and fn.uiMapID then
        local c, wx, wy = toNavWorld(fn.uiMapID, fn.mapX, fn.mapY, fn.x, fn.y, fn.z, fn.instanceID)
        if c then
            tryAddVertex(c, wx, wy, fn.uiMapID, nil, true, true)
        end
    end
end

-- Priority 1B: Transport piers / towers / portals
for _, tr in ipairs(TN.TRANSPORTS or {}) do
    for _, role in ipairs({ "from", "to" }) do
        local p = tr and tr[role]
        if p and p.uiMapID then
            local c, wx, wy, zm, wz = toNavWorld(p.uiMapID, p.mapX, p.mapY, p.x, p.y, p.z, p.instanceID)
            if c then
                tryAddVertex(c, wx, wy, zm, wz, true, true)
            end
        end
    end
end

-- Priority 1C: Dungeon / Raid entrances
local dunIDs = {}
for id in pairs(DUNGEONS or {}) do dunIDs[#dunIDs + 1] = id end
table.sort(dunIDs)
for _, did in ipairs(dunIDs) do
    local d = DUNGEONS[did]
    if d and d.ent and d.ent.m then
        local c, wx, wy = toNavWorld(d.ent.m, d.ent.x, d.ent.y)
        if c then
            tryAddVertex(c, wx, wy, d.ent.m, nil, true, false)
        end
    end
    if d and d.serviceEnt and d.serviceEnt.m then
        local c, wx, wy = toNavWorld(d.serviceEnt.m, d.serviceEnt.x, d.serviceEnt.y)
        if c then
            tryAddVertex(c, wx, wy, d.serviceEnt.m, nil, true, false)
        end
    end
end

-- Priority 2: Quest POIs (sorted deterministically by questID)
local qIDs = {}
for qID in pairs(DS.quests or {}) do qIDs[#qIDs + 1] = qID end
table.sort(qIDs)
for _, qID in ipairs(qIDs) do
    local q = DS.quests[qID]
    local function addLocList(locs)
        for _, l in ipairs(locs or {}) do
            if l and l.m and l.x and l.y then
                local c, wx, wy = toNavWorld(l.m, l.x, l.y)
                if c then
                    tryAddVertex(c, wx, wy, l.m, nil, false, false)
                end
            end
        end
    end
    addLocList(q.st)
    addLocList(q.fn)
    for _, ob in ipairs(q.ob or {}) do
        addLocList(ob.l)
    end
end

-- Deterministic sort of vertices within each continent so sharding matches 100%
for _, c in ipairs(continents) do
    table.sort(vertsByInst[c], function(a, b)
        if a.x ~= b.x then return a.x < b.x end
        if a.y ~= b.y then return a.y < b.y end
        return a.m < b.m
    end)
end

-- 2. Build deterministic candidate undirected edge list (k = 4 nearest neighbors + nearest 1 hub)
local candidatePairs = {}
local K_KNN = 4
local MAX_EDGE_DIST = 1100
local MAX_HUB_DIST = 1600
local FALLBACK_EDGE_DIST = 2200

for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local n = #verts
    local seen = {}
    local function addPair(i, j, d)
        if i == j then return end
        local a, b = i < j and i or j, i < j and j or i
        local key = c .. ":" .. a .. ":" .. b
        if not seen[key] then
            seen[key] = true
            candidatePairs[#candidatePairs + 1] = {
                key = key,
                c = c,
                i = a,
                j = b,
                d = d,
                tm = isTimbermawEdge(verts[a], verts[b]),
            }
        end
    end
    for i = 1, n do
        local u = verts[i]
        local nearAll = {}
        local nearFar = {}
        local nearHubs = {}
        for j = 1, n do
            if i ~= j then
                local v = verts[j]
                if u.reg == v.reg then
                    local dx, dy = u.x - v.x, u.y - v.y
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d <= MAX_EDGE_DIST then
                        nearAll[#nearAll + 1] = { j = j, d = d }
                    elseif d <= FALLBACK_EDGE_DIST then
                        nearFar[#nearFar + 1] = { j = j, d = d }
                    end
                    if v.hub and d <= MAX_HUB_DIST then
                        nearHubs[#nearHubs + 1] = { j = j, d = d }
                    end
                end
            end
        end
        table.sort(nearAll, function(a, b) return a.d < b.d end)
        for k = 1, math.min(K_KNN, #nearAll) do
            addPair(i, nearAll[k].j, nearAll[k].d)
        end
        if #nearAll < 2 and #nearFar > 0 then
            table.sort(nearFar, function(a, b) return a.d < b.d end)
            for k = 1, math.min(2 - #nearAll, #nearFar) do
                addPair(i, nearFar[k].j, nearFar[k].d)
            end
        end
        table.sort(nearHubs, function(a, b) return a.d < b.d end)
        if #nearHubs >= 1 then
            addPair(i, nearHubs[1].j, nearHubs[1].d)
        end
    end
end

print(string.format("Vertices: EK=%d Kal=%d Zeph=%d Total=%d | Candidate edges: %d",
    #vertsByInst[0], #vertsByInst[1], #vertsByInst[2991],
    #vertsByInst[0] + #vertsByInst[1] + #vertsByInst[2991], #candidatePairs))

if opts["dry-run"] then
    return
end

local function measurePair(pair)
    local verts = vertsByInst[pair.c]
    local a = verts[pair.i]
    local b = verts[pair.j]
    local fromArg = { x = a.x, y = a.y, z = a.z }
    local toArg = { x = b.x, y = b.y, z = b.z }
    local noop = function() end
    if pair.d <= 400 and a.z == nil and b.z == nil then
        local okS, modeS = eng.Sight(pair.c, fromArg, toArg, { style = "safe" }, noop)
        if okS == true and modeS == "walk" then
            return math.max(1, math.floor(pair.d + 0.5))
        end
    end
    local r = eng.Route(pair.c, fromArg, toArg, { style = "safe", quick = true }, noop)
    if type(r) == "table" and r.path and #r.path >= 2 then
        local first = r.path[1]
        local last = r.path[#r.path]
        local startErr = math.sqrt((first.x - a.x) ^ 2 + (first.y - a.y) ^ 2)
        local endErr = math.sqrt((last.x - b.x) ^ 2 + (last.y - b.y) ^ 2)
        if r.state == "ready" or (r.state == "partial" and startErr <= 30 and endErr <= 30) then
            local len = 0
            for idx = 2, #r.path do
                local p0, p1 = r.path[idx - 1], r.path[idx]
                len = len + math.sqrt((p1.x - p0.x) ^ 2 + (p1.y - p0.y) ^ 2)
            end
            len = len + startErr + endErr
            if len >= pair.d * 0.95 then
                return math.max(1, math.floor(len + 0.5))
            end
        end
    end
    return false
end

local measuredByKey = {}

if opts.merge then
    for sPath in tostring(opts.merge):gmatch("[^,]+") do
        local tbl = assert(loadfile(sPath))()
        for k, v in pairs(tbl) do
            measuredByKey[k] = v
        end
    end
elseif opts.shard then
    local idxStr, totStr = tostring(opts.shard):match("^(%d+)/(%d+)$")
    local shardIdx = assert(tonumber(idxStr))
    local shardTot = assert(tonumber(totStr))
    local outPath = assert(opts.out, "--out required with --shard")
    local t0 = os.clock()
    local done, okCnt = 0, 0
    local outLines = { "return {" }
    for idx = shardIdx, #candidatePairs, shardTot do
        local pair = candidatePairs[idx]
        local res = measurePair(pair)
        done = done + 1
        if type(res) == "number" then okCnt = okCnt + 1 end
        outLines[#outLines + 1] = string.format("[%q]=%s,", pair.key, tostring(res))
    end
    outLines[#outLines + 1] = "}"
    local f = assert(io.open(outPath, "w"))
    f:write(table.concat(outLines, "\n"))
    f:close()
    print(string.format("Shard %d/%d finished: %d/%d ok in %.2fs -> %s",
        shardIdx, shardTot, okCnt, done, os.clock() - t0, outPath))
    return
else
    local t0 = os.clock()
    local okCnt = 0
    for idx, pair in ipairs(candidatePairs) do
        local res = measurePair(pair)
        measuredByKey[pair.key] = res
        if type(res) == "number" then okCnt = okCnt + 1 end
        if idx % 400 == 0 then
            print(string.format("Progress: %d/%d (%.1fs)", idx, #candidatePairs, os.clock() - t0))
        end
    end
    print(string.format("Single-process finished: %d/%d ok in %.2fs", okCnt, #candidatePairs, os.clock() - t0))
end

-- 3. Assemble adjacency lists & write Data/GeodesicGraph_Forever.lua
local totalOkEdges, totalFailEdges = 0, 0
local adjByInst = {}
for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local adj = {}
    for i = 1, #verts do adj[i] = {} end
    adjByInst[c] = adj
end

for _, pair in ipairs(candidatePairs) do
    local w = measuredByKey[pair.key]
    if type(w) == "number" and w > 0 then
        totalOkEdges = totalOkEdges + 1
        local signedW = pair.tm and -w or w
        local adj = adjByInst[pair.c]
        local ai = adj[pair.i]
        ai[#ai + 1] = pair.j
        ai[#ai + 1] = signedW
        local aj = adj[pair.j]
        aj[#aj + 1] = pair.i
        aj[#aj + 1] = signedW
    else
        totalFailEdges = totalFailEdges + 1
    end
end

local outPath = opts.out or "Data\\GeodesicGraph_Forever.lua"
local out = {}
out[#out + 1] = "-- AUTO-GENERATED OFFLINE BY tools/build_geodesic_graph.lua. DO NOT EDIT BY HAND."
out[#out + 1] = "local _, CR = ..."
out[#out + 1] = "CR = CR or _G.ChronoRoute"
out[#out + 1] = "CR.PrebuiltGeodesic = CR.PrebuiltGeodesic or {}"

for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local adj = adjByInst[c]
    local n = #verts
    out[#out + 1] = string.format("do local nx,ny,nm,adj={},{},{},{}")
    -- Emit in chunks of 250 vertices inside do..end to respect Lua 5.1 per-chunk constant limits
    local CHUNK = 250
    for startIdx = 1, n, CHUNK do
        local endIdx = math.min(n, startIdx + CHUNK - 1)
        out[#out + 1] = "do"
        for i = startIdx, endIdx do
            local v = verts[i]
            local aStr = table.concat(adj[i], ",")
            out[#out + 1] = string.format("nx[%d]=%d ny[%d]=%d nm[%d]=%d adj[%d]={%s}",
                i, v.x, i, v.y, i, v.m, i, aStr)
        end
        out[#out + 1] = "end"
    end
    out[#out + 1] = string.format("CR.PrebuiltGeodesic[%d]={n=%d,nx=nx,ny=ny,nm=nm,adj=adj} end", c, n)
end

local fh = assert(io.open(outPath, "w"))
fh:write(table.concat(out, "\n"))
fh:write("\n")
fh:close()

print(string.format("Wrote %s (%d connected edges, %d pruned/disconnected)", outPath, totalOkEdges, totalFailEdges))
