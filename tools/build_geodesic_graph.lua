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

local useChronoNav = (tostring(opts.engine or "apr"):lower() == "chrononav")

-- Load ChronoRoute data modules early so we can pass CR namespace to ChronoNav if needed
local CR = {
    Navigation = {},
    Providers = { Registry = { Register = function() end } },
    PrebuiltGraphs = {},
    Compat = { Flavor = { GetProfile = function() return "forever" end } },
    IsSafeNumber = function(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end,
}

local eng
if useChronoNav then
    _G.ChronoRoute = CR
    assert(loadfile("Libs\\ChronoNav\\Decoder.lua"))("ChronoRoute", CR)
    assert(loadfile("Libs\\ChronoNav\\Engine.lua"))("ChronoRoute", CR)
    local cn = CR.ChronoNav
    cn._DecompressBase64Zlib = function(b64)
        local raw = decodeBase64(b64)
        if not raw then return nil end
        return LibDeflate:DecompressZlib(raw)
    end
    if not opts.merge then
        local toc = assert(io.open("ChronoRoute_Camelot.toc", "r")):read("*a")
        for line in toc:gmatch("[^\r\n]+") do
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed:match("^Data\\ChronoNav\\.+%.lua$") then
                dofile(trimmed)
            end
        end
    end
    eng = cn
    print("Geodesic graph engine: ChronoNav (CNV3+CNH1)")
else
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

    eng = Lib.ForeverNavigation
    print("Geodesic graph engine: LibAPRNavigation-1.0 (ForeverBase)")
end

-- Load ChronoRoute data modules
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

-- Skip continent/world maps so zone POIs keep their real zone uiMapID
local SKIP_MAPS = { [947] = true, [1414] = true, [1415] = true }

-- 1. Build deterministic vertices per continent c in {0, 1, 2991}
local CLUSTER_R = tonumber(opts.radius) or 125
local CLUSTER_R2 = CLUSTER_R * CLUSTER_R
local continents = { 0, 1, 2991 }
local vertsByInst = { [0] = {}, [1] = {}, [2991] = {} }
local fpTargets = {}

local function tryAddVertex(c, x, y, m, z, priority, isHub)
    local list = vertsByInst[c]
    if not list then return end
    if m and SKIP_MAPS[m] then return end
    local reg = regionTag(c, m, x, y)
    local minR2 = priority and 900 or CLUSTER_R2 -- 30y dedupe for critical hubs, 125y for quest POIs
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
            fpTargets[#fpTargets + 1] = { id = id, c = c, x = wx, y = wy, m = fn.uiMapID }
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

-- Priority 1C: Zone border passage endpoints so cross-zone road paths connect seamlessly
for _, cr in ipairs(TN.ZONE_CROSSINGS or {}) do
    if cr and cr.c then
        for _, side in ipairs({ "a", "b" }) do
            local p = cr[side]
            if p and p.map and p.x and p.y then
                tryAddVertex(cr.c, math.floor(p.x + 0.5), math.floor(p.y + 0.5), p.map, nil, true, true)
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

-- Map every Flight Node ID to its deterministic vertex index after sort
local fpVertByInst = { [0] = {}, [1] = {}, [2991] = {} }
for _, fp in ipairs(fpTargets) do
    local verts = vertsByInst[fp.c]
    local bestIdx, bestD2 = nil, 2500 -- within 50y
    for i = 1, #verts do
        local v = verts[i]
        local dx, dy = v.x - fp.x, v.y - fp.y
        local d2 = dx * dx + dy * dy
        if d2 <= bestD2 then
            bestD2 = d2
            bestIdx = i
        end
    end
    if bestIdx then
        fpVertByInst[fp.c][fp.id] = bestIdx
    end
end

-- 2. Build deterministic candidate undirected edge list (k = 5 nearest neighbors + nearest 2 hubs)
local candidatePairs = {}
local K_KNN = 5
local MAX_EDGE_DIST = 1200
local MAX_HUB_DIST = 1800
local FALLBACK_EDGE_DIST = 2400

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
        for hk = 1, math.min(2, #nearHubs) do
            addPair(i, nearHubs[hk].j, nearHubs[hk].d)
        end
    end
end

print(string.format("Vertices: EK=%d Kal=%d Zeph=%d Total=%d | Candidate edges: %d",
    #vertsByInst[0], #vertsByInst[1], #vertsByInst[2991],
    #vertsByInst[0] + #vertsByInst[1] + #vertsByInst[2991], #candidatePairs))

if opts["dry-run"] then
    return
end

local snapOffsets = {
    { 0, 0 }, { 10, 0 }, { -10, 0 }, { 0, 10 }, { 0, -10 },
    { 18, 18 }, { -18, 18 }, { 18, -18 }, { -18, -18 },
    { 28, 0 }, { -28, 0 }, { 0, 28 }, { 0, -28 },
    { 40, 0 }, { -40, 0 }, { 0, 40 }, { 0, -40 },
}
local snapCache = {}
local function snapToSurface(c, v, idx)
    local ck = c .. ":" .. idx
    local cached = snapCache[ck]
    if cached then return cached[1], cached[2], cached[3] end
    if v.z ~= nil then
        local res = { v.x, v.y, math.floor(v.z + 0.5) }
        snapCache[ck] = res
        return res[1], res[2], res[3]
    end
    local noop = function() end
    for _, o in ipairs(snapOffsets) do
        local px, py = v.x + o[1], v.y + o[2]
        local h = eng.Height(c, { x = px, y = py }, nil, noop)
        if type(h) == "number" then
            local res = { px, py, math.floor(h + 0.5) }
            snapCache[ck] = res
            return res[1], res[2], res[3]
        end
    end
    local res = { v.x, v.y, false }
    snapCache[ck] = res
    return v.x, v.y, false
end

local function pointSegDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    if l2 < 1e-4 then return math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2) end
    local t = ((px - ax) * dx + (py - ay) * dy) / l2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local cx, cy = ax + t * dx, ay + t * dy
    return math.sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
end

local function simplifyDouglasPeucker(pts, i0, i1, tol, keep)
    if i1 - i0 <= 1 then return end
    local a, b = pts[i0], pts[i1]
    local maxD, maxIdx = -1, nil
    for i = i0 + 1, i1 - 1 do
        local d = pointSegDist(pts[i].x, pts[i].y, a.x, a.y, b.x, b.y)
        if d > maxD then maxD, maxIdx = d, i end
    end
    if maxIdx and maxD > tol then
        keep[maxIdx] = true
        simplifyDouglasPeucker(pts, i0, maxIdx, tol, keep)
        simplifyDouglasPeucker(pts, maxIdx, i1, tol, keep)
    end
end

local function extractEdgePolyline(path, tol, maxMid)
    if type(path) ~= "table" or #path < 3 then return nil end
    -- Quick deviation check before DP
    local first, last = path[1], path[#path]
    local maxDev = 0
    for i = 2, #path - 1 do
        local d = pointSegDist(path[i].x, path[i].y, first.x, first.y, last.x, last.y)
        if d > maxDev then maxDev = d end
    end
    if maxDev <= tol then return nil end
    local keep = { [1] = true, [#path] = true }
    simplifyDouglasPeucker(path, 1, #path, tol, keep)
    local mids = {}
    for i = 2, #path - 1 do
        if keep[i] then
            mids[#mids + 1] = path[i]
        end
    end
    if #mids == 0 then return nil end
    if #mids > maxMid then
        local trimmed = {}
        local step = (#mids - 1) / math.max(1, maxMid - 1)
        for k = 0, maxMid - 1 do
            trimmed[#trimmed + 1] = mids[math.floor(1 + k * step + 0.5)]
        end
        mids = trimmed
    end
    local flat = {}
    for _, pt in ipairs(mids) do
        flat[#flat + 1] = math.floor(pt.x + 0.5)
        flat[#flat + 1] = math.floor(pt.y + 0.5)
    end
    return flat
end

local function measurePair(pair)
    local verts = vertsByInst[pair.c]
    local a = verts[pair.i]
    local b = verts[pair.j]
    local ax, ay, az = snapToSurface(pair.c, a, pair.i)
    local bx, by, bz = snapToSurface(pair.c, b, pair.j)
    local fromArg = { x = ax, y = ay, z = (a.z ~= nil) and a.z or nil }
    local toArg = { x = bx, y = by, z = (b.z ~= nil) and b.z or nil }
    local noop = function() end
    local snapD = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    if snapD <= 400 and a.z == nil and b.z == nil then
        local okS, modeS = eng.Sight(pair.c, fromArg, toArg, { style = "safe" }, noop)
        if okS == true and modeS == "walk" then
            return math.max(1, math.floor(pair.d + 0.5)), nil, az, bz
        end
    end
    local r = eng.Route(pair.c, fromArg, toArg, { style = "safe", quick = true }, noop)
    if type(r) == "table" and r.path and #r.path >= 2 then
        local first = r.path[1]
        local last = r.path[#r.path]
        local startErr = math.sqrt((first.x - ax) ^ 2 + (first.y - ay) ^ 2)
        local endErr = math.sqrt((last.x - bx) ^ 2 + (last.y - by) ^ 2)
        if r.state == "ready" or (r.state == "partial" and startErr <= 35 and endErr <= 35) then
            local len = 0
            for idx = 2, #r.path do
                local p0, p1 = r.path[idx - 1], r.path[idx]
                len = len + math.sqrt((p1.x - p0.x) ^ 2 + (p1.y - p0.y) ^ 2)
            end
            local origStartErr = math.sqrt((first.x - a.x) ^ 2 + (first.y - a.y) ^ 2)
            local origEndErr = math.sqrt((last.x - b.x) ^ 2 + (last.y - b.y) ^ 2)
            len = len + math.min(origStartErr, startErr + 40) + math.min(origEndErr, endErr + 40)
            if len >= pair.d * 0.90 then
                local flatPoly = extractEdgePolyline(r.path, 22, 6)
                local z1 = (type(az) == "number") and az or (first.z and math.floor(first.z + 0.5) or false)
                local z2 = (type(bz) == "number") and bz or (last.z and math.floor(last.z + 0.5) or false)
                return math.max(1, math.floor(len + 0.5)), flatPoly, z1, z2
            end
        end
    end
    return false, nil, az, bz
end

local measuredByKey = {}
local polyByKey = {}
local zByVert = { [0] = {}, [1] = {}, [2991] = {} }

if opts.merge then
    for sPath in tostring(opts.merge):gmatch("[^,]+") do
        local tbl = assert(loadfile(sPath))()
        for k, v in pairs(tbl.e or tbl) do
            if type(v) == "table" then
                measuredByKey[k] = v[1]
                if v[2] then polyByKey[k] = v[2] end
            else
                measuredByKey[k] = v
            end
        end
        if tbl.z then
            for cKey, zMap in pairs(tbl.z) do
                local dst = zByVert[cKey]
                if dst then
                    for vi, zv in pairs(zMap) do
                        if dst[vi] == nil and type(zv) == "number" then
                            dst[vi] = zv
                        end
                    end
                end
            end
        end
    end
elseif opts.shard then
    local idxStr, totStr = tostring(opts.shard):match("^(%d+)/(%d+)$")
    local shardIdx = assert(tonumber(idxStr))
    local shardTot = assert(tonumber(totStr))
    local outPath = assert(opts.out, "--out required with --shard")
    local t0 = os.clock()
    local done, okCnt = 0, 0
    local outLines = { "return { e = {" }
    local shardZ = { [0] = {}, [1] = {}, [2991] = {} }
    for idx = shardIdx, #candidatePairs, shardTot do
        local pair = candidatePairs[idx]
        local res, poly, z1, z2 = measurePair(pair)
        done = done + 1
        if type(res) == "number" then
            okCnt = okCnt + 1
            if poly and #poly >= 2 then
                outLines[#outLines + 1] = string.format("[%q]={%d,{%s}},", pair.key, res, table.concat(poly, ","))
            else
                outLines[#outLines + 1] = string.format("[%q]=%d,", pair.key, res)
            end
        else
            outLines[#outLines + 1] = string.format("[%q]=false,", pair.key)
        end
        if type(z1) == "number" then shardZ[pair.c][pair.i] = z1 end
        if type(z2) == "number" then shardZ[pair.c][pair.j] = z2 end
    end
    outLines[#outLines + 1] = "}, z = {"
    for _, c in ipairs(continents) do
        local parts = {}
        for vi, zv in pairs(shardZ[c]) do
            parts[#parts + 1] = string.format("[%d]=%d", vi, zv)
        end
        if #parts > 0 then
            outLines[#outLines + 1] = string.format("[%d]={%s},", c, table.concat(parts, ","))
        end
    end
    outLines[#outLines + 1] = "} }"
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
        local res, poly, z1, z2 = measurePair(pair)
        measuredByKey[pair.key] = res
        if poly and #poly >= 2 then polyByKey[pair.key] = poly end
        if type(z1) == "number" then zByVert[pair.c][pair.i] = z1 end
        if type(z2) == "number" then zByVert[pair.c][pair.j] = z2 end
        if type(res) == "number" then okCnt = okCnt + 1 end
        if idx % 400 == 0 then
            print(string.format("Progress: %d/%d (%.1fs)", idx, #candidatePairs, os.clock() - t0))
        end
    end
    print(string.format("Single-process finished: %d/%d ok in %.2fs", okCnt, #candidatePairs, os.clock() - t0))
end

-- 3. Assemble adjacency lists & edge polylines
local totalOkEdges, totalFailEdges, totalPolyEdges = 0, 0, 0
local adjByInst = {}
local epByInst = {}
for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local adj = {}
    for i = 1, #verts do
        adj[i] = {}
        if verts[i].z ~= nil and zByVert[c][i] == nil then
            zByVert[c][i] = math.floor(verts[i].z + 0.5)
        end
    end
    adjByInst[c] = adj
    epByInst[c] = {}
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
        local poly = polyByKey[pair.key]
        if poly and #poly >= 2 then
            totalPolyEdges = totalPolyEdges + 1
            epByInst[pair.c][pair.i .. ":" .. pair.j] = poly
        end
    else
        totalFailEdges = totalFailEdges + 1
    end
end

-- 4. Offline Dijkstra helper for Flight-Point -> Vertex distances (<= 5500y) and Quest internal distances
local function runDijkstraFrom(adj, startIdx, maxDist)
    local dist = { [startIdx] = 0 }
    local heap = { { v = startIdx, d = 0 } }
    local function hPush(v, d)
        local i = #heap + 1
        while i > 1 do
            local p = math.floor(i / 2)
            if heap[p].d <= d then break end
            heap[i] = heap[p]
            i = p
        end
        heap[i] = { v = v, d = d }
    end
    local function hPop()
        local top = heap[1]
        local n = #heap
        local tail = heap[n]
        heap[n] = nil
        if n > 1 then
            local i = 1
            n = n - 1
            while true do
                local l = i * 2
                if l > n then break end
                local r = l + 1
                local s = (r <= n and heap[r].d < heap[l].d) and r or l
                if tail.d <= heap[s].d then break end
                heap[i] = heap[s]
                i = s
            end
            heap[i] = tail
        end
        return top
    end
    while #heap > 0 do
        local top = hPop()
        local u, du = top.v, top.d
        if du > maxDist then break end
        if du <= (dist[u] or math.huge) + 1e-6 then
            local nb = adj[u]
            if nb then
                for ni = 1, #nb, 2 do
                    local v = nb[ni]
                    local rawW = nb[ni + 1]
                    local w = rawW < 0 and -rawW or rawW
                    local nd = du + w
                    if nd <= maxDist and nd < (dist[v] or math.huge) then
                        dist[v] = nd
                        hPush(v, nd)
                    end
                end
            end
        end
    end
    return dist
end

local fpDistByInst = { [0] = {}, [1] = {}, [2991] = {} }
local totalFpEntries = 0
for _, c in ipairs(continents) do
    local adj = adjByInst[c]
    for fpID, vIdx in pairs(fpVertByInst[c]) do
        local dMap = runDijkstraFrom(adj, vIdx, 5500)
        local compact = {}
        local cnt = 0
        for targetV, d in pairs(dMap) do
            if targetV ~= vIdx then
                compact[targetV] = math.floor(d + 0.5)
                cnt = cnt + 1
            end
        end
        if cnt > 0 then
            fpDistByInst[c][fpID] = compact
            totalFpEntries = totalFpEntries + cnt
        end
    end
end

-- Build spatial index per continent for fast offline questGeo precalculation
local offlineIdx = {}
for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local cells = {}
    for i = 1, #verts do
        local vx, vy = verts[i].x, verts[i].y
        local ck = math.floor(vx / 250) * 10000 + math.floor(vy / 250)
        local b = cells[ck]
        if not b then b = {}; cells[ck] = b end
        b[#b + 1] = i
    end
    offlineIdx[c] = cells
end

local function findNearestVert(c, x, y, maxR)
    local verts = vertsByInst[c]
    local cells = offlineIdx[c]
    if not verts or not cells then return nil, math.huge end
    local cx0, cy0 = math.floor(x / 250), math.floor(y / 250)
    local span = math.max(1, math.ceil(maxR / 250))
    local bestV, bestD2 = nil, maxR * maxR
    for dx = -span, span do
        for dy = -span, span do
            local b = cells[(cx0 + dx) * 10000 + (cy0 + dy)]
            if b then
                for bi = 1, #b do
                    local vi = b[bi]
                    local ox, oy = verts[vi].x - x, verts[vi].y - y
                    local d2 = ox * ox + oy * oy
                    if d2 <= bestD2 then
                        bestD2 = d2
                        bestV = vi
                    end
                end
            end
        end
    end
    return bestV, bestV and math.sqrt(bestD2) or math.huge
end

local function offlineGeoDist(cA, xA, yA, cB, xB, yB)
    if cA ~= cB then return nil end
    local straight = math.sqrt((xB - xA) ^ 2 + (yB - yA) ^ 2)
    if straight < 50 then return math.floor(straight + 0.5) end
    if straight > 3500 then return nil end
    local vA, dA = findNearestVert(cA, xA, yA, 300)
    local vB, dB = findNearestVert(cB, xB, yB, 300)
    if not vA or not vB then return math.floor(straight + 0.5) end
    if vA == vB then return math.floor(straight + 0.5) end
    -- Fast A* over assembled adj
    local verts = vertsByInst[cA]
    local adj = adjByInst[cA]
    local gx, gy = verts[vB].x, verts[vB].y
    local seen = { [vA] = 0 }
    local heap = { { v = vA, g = 0, f = math.sqrt((verts[vA].x - gx) ^ 2 + (verts[vA].y - gy) ^ 2) } }
    local maxE = 0
    while #heap > 0 do
        local top = heap[1]
        local n = #heap
        local tail = heap[n]
        heap[n] = nil
        if n > 1 then
            local i = 1; n = n - 1
            while true do
                local l = i * 2; if l > n then break end
                local r = l + 1
                local s = (r <= n and heap[r].f < heap[l].f) and r or l
                if tail.f <= heap[s].f then break end
                heap[i] = heap[s]; i = s
            end
            heap[i] = tail
        end
        if top.v == vB then
            local tot = top.g + dA + dB
            return math.max(math.floor(straight + 0.5), math.floor(tot + 0.5))
        end
        maxE = maxE + 1
        if maxE > 400 then break end
        if top.g <= (seen[top.v] or math.huge) + 1e-6 then
            local nb = adj[top.v]
            if nb then
                for ni = 1, #nb, 2 do
                    local v = nb[ni]
                    local rawW = nb[ni + 1]
                    local w = rawW < 0 and -rawW or rawW
                    local ng = top.g + w
                    if ng < (seen[v] or math.huge) and ng <= 4500 then
                        seen[v] = ng
                        local nf = ng + math.sqrt((verts[v].x - gx) ^ 2 + (verts[v].y - gy) ^ 2)
                        local i = #heap + 1
                        while i > 1 do
                            local p = math.floor(i / 2)
                            if heap[p].f <= nf then break end
                            heap[i] = heap[p]; i = p
                        end
                        heap[i] = { v = v, g = ng, f = nf }
                    end
                end
            end
        end
    end
    return math.floor(straight + 0.5)
end

local questGeo = {}
local totalQuestGeo = 0
for _, qID in ipairs(qIDs) do
    local q = DS.quests[qID]
    local stL = q.st and q.st[1]
    local fnL = q.fn and q.fn[1]
    local sc, sx, sy = nil, nil, nil
    if stL and stL.m and stL.x and stL.y then sc, sx, sy = toNavWorld(stL.m, stL.x, stL.y) end
    local fc, fx, fy = nil, nil, nil
    if fnL and fnL.m and fnL.x and fnL.y then fc, fx, fy = toNavWorld(fnL.m, fnL.x, fnL.y) end
    local objPts = {}
    for _, ob in ipairs(q.ob or {}) do
        local ol = ob and ob.l and ob.l[1]
        if ol and ol.m and ol.x and ol.y then
            local oc, ox, oy = toNavWorld(ol.m, ol.x, ol.y)
            if oc then objPts[#objPts + 1] = { c = oc, x = ox, y = oy } end
        end
    end
    local s2o, o2f, s2f, span = 0, 0, 0, 0
    if sc and #objPts >= 1 then
        local d = offlineGeoDist(sc, sx, sy, objPts[1].c, objPts[1].x, objPts[1].y)
        if d then s2o = d end
    end
    if fc and #objPts >= 1 then
        local lastO = objPts[#objPts]
        local d = offlineGeoDist(lastO.c, lastO.x, lastO.y, fc, fx, fy)
        if d then o2f = d end
    end
    if sc and fc then
        local d = offlineGeoDist(sc, sx, sy, fc, fx, fy)
        if d then s2f = d end
    end
    if #objPts >= 2 then
        local used = { [1] = true }
        local cur = objPts[1]
        for _ = 2, #objPts do
            local bestJ, bestD = nil, math.huge
            for j = 2, #objPts do
                if not used[j] then
                    local dj = offlineGeoDist(cur.c, cur.x, cur.y, objPts[j].c, objPts[j].x, objPts[j].y) or math.huge
                    if dj < bestD then bestD, bestJ = dj, j end
                end
            end
            if bestJ and bestD < math.huge then
                used[bestJ] = true
                span = span + bestD
                cur = objPts[bestJ]
            end
        end
        span = math.floor(span + 0.5)
    end
    if s2o > 0 or o2f > 0 or s2f > 0 or span > 0 then
        questGeo[qID] = { s2o, o2f, s2f, span }
        totalQuestGeo = totalQuestGeo + 1
    end
end

-- 5. Emit Data/GeodesicGraph_Forever.lua using (function() ... end)() IIFEs so Lua 5.1 never hits 65k constants
local outPath = opts.out or "Data\\GeodesicGraph_Forever.lua"
local out = {}
out[#out + 1] = "-- AUTO-GENERATED OFFLINE BY tools/build_geodesic_graph.lua. DO NOT EDIT BY HAND."
out[#out + 1] = "local _, CR = ..."
out[#out + 1] = "CR = CR or _G.ChronoRoute"
out[#out + 1] = "CR.PrebuiltGeodesic = CR.PrebuiltGeodesic or {}"

local function emitIIFEChunks(lines, maxPerChunk, emitFn)
    local buf = {}
    local function flush()
        if #buf == 0 then return end
        lines[#lines + 1] = ";(function()"
        for i = 1, #buf do lines[#lines + 1] = buf[i] end
        lines[#lines + 1] = "end)()"
        buf = {}
    end
    emitFn(function(s)
        buf[#buf + 1] = s
        if #buf >= maxPerChunk then flush() end
    end)
    flush()
end

for _, c in ipairs(continents) do
    local verts = vertsByInst[c]
    local adj = adjByInst[c]
    local zMap = zByVert[c]
    local epMap = epByInst[c]
    local fpVerts = fpVertByInst[c]
    local fpDists = fpDistByInst[c]
    local n = #verts
    out[#out + 1] = "do local nx,ny,nz,nm,adj,ep,fpVert,fpDist={},{},{},{},{},{},{},{}"
    emitIIFEChunks(out, 200, function(add)
        for i = 1, n do
            local v = verts[i]
            local aStr = table.concat(adj[i], ",")
            local zv = zMap[i]
            if type(zv) == "number" then
                add(string.format("nx[%d]=%d ny[%d]=%d nz[%d]=%d nm[%d]=%d adj[%d]={%s}",
                    i, v.x, i, v.y, i, zv, i, v.m, i, aStr))
            else
                add(string.format("nx[%d]=%d ny[%d]=%d nm[%d]=%d adj[%d]={%s}",
                    i, v.x, i, v.y, i, v.m, i, aStr))
            end
        end
    end)
    local epKeys = {}
    for k in pairs(epMap) do epKeys[#epKeys + 1] = k end
    table.sort(epKeys)
    emitIIFEChunks(out, 200, function(add)
        for _, k in ipairs(epKeys) do
            add(string.format("ep[%q]={%s}", k, table.concat(epMap[k], ",")))
        end
    end)
    local fpKeys = {}
    for k in pairs(fpVerts) do fpKeys[#fpKeys + 1] = k end
    table.sort(fpKeys, function(a, b) return tostring(a) < tostring(b) end)
    emitIIFEChunks(out, 200, function(add)
        for _, fpID in ipairs(fpKeys) do
            local keyFmt = type(fpID) == "number" and string.format("%d", fpID) or string.format("%q", fpID)
            add(string.format("fpVert[%s]=%d", keyFmt, fpVerts[fpID]))
            local dm = fpDists[fpID]
            if dm then
                local parts = {}
                for tv, d in pairs(dm) do
                    parts[#parts + 1] = string.format("[%d]=%d", tv, d)
                end
                if #parts > 0 then
                    add(string.format("fpDist[%s]={%s}", keyFmt, table.concat(parts, ",")))
                end
            end
        end
    end)
    out[#out + 1] = string.format("CR.PrebuiltGeodesic[%d]={n=%d,nx=nx,ny=ny,nz=nz,nm=nm,adj=adj,ep=ep,fpVert=fpVert,fpDist=fpDist} end", c, n)
end

-- Emit Quest internal geodesic table
out[#out + 1] = "do local qg={}"
local qgKeys = {}
for qID in pairs(questGeo) do qgKeys[#qgKeys + 1] = qID end
table.sort(qgKeys)
emitIIFEChunks(out, 300, function(add)
    for _, qID in ipairs(qgKeys) do
        local r = questGeo[qID]
        add(string.format("qg[%d]={%d,%d,%d,%d}", qID, r[1], r[2], r[3], r[4]))
    end
end)
out[#out + 1] = "CR.PrebuiltGeodesic.questGeo=qg end"

local fh = assert(io.open(outPath, "w"))
fh:write(table.concat(out, "\n"))
fh:write("\n")
fh:close()

print(string.format("Wrote %s (%d connected edges, %d curved polylines, %d fpDist entries, %d questGeo entries, %d pruned)",
    outPath, totalOkEdges, totalPolyEdges, totalFpEntries, totalQuestGeo, totalFailEdges))
