-- Offline generator for Data/ChronoNav/PoiDistanceTable.lua
-- Pre-bakes sparse CSR binary table of fixed CNH1 geodesic distances between quest POIs
-- (pickups, turn-ins, objectives) and travel points (flight masters, boats/zeppelins/trams,
-- lifts, zone inns) across all 3 pathSafety styles (Balanced, Roads, Direct).
--
-- Run from ChronoRoute addon root:
--   & 'D:\Games\World of Warcraft\_addon_manager\tools\lua\lua.exe' tools\chrononav\build_poi_distance_table.lua [--cross-radius=2200]

local crossRadius = 1000
local hubRadius = 4500
local topKHubs = 4
local onlyMap = nil
local outMapPath = nil
local mergeSpec = nil
for _, a in ipairs(arg or {}) do
    local s = tostring(a)
    local cr = s:match("^%-%-cross%-radius=(%d+)$")
    if cr then crossRadius = tonumber(cr) or 1000 end
    local om = s:match("^%-%-only%-map=(%d+)$")
    if om then onlyMap = tonumber(om) end
    local op = s:match("^%-%-out%-map=(.+)$")
    if op then outMapPath = op end
    local ms = s:match("^%-%-merge%-maps=(.+)$")
    if ms then mergeSpec = ms end
end

if mergeSpec then
    local parts = {
        "-- AUTO-GENERATED OFFLINE BY tools/chrononav/build_poi_distance_table.lua. DO NOT EDIT BY HAND.",
        "-- Sparse CSR binary table of precomputed CNH1 geodesic distances (Balanced/Roads/Direct) across quest POIs & travel points.",
        "_G.ChronoNavData = _G.ChronoNavData or {}",
        "_G.ChronoNavData._poiDist = {",
        "    version = 1,",
        "    cellSize = 64,",
        "    maps = {",
    }
    for entry in mergeSpec:gmatch("[^,]+") do
        local f = assert(io.open(entry, "r"), "Missing map shard: " .. entry)
        local txt = f:read("*a")
        f:close()
        parts[#parts + 1] = txt:gsub("%s+$", "")
    end
    parts[#parts + 1] = "    },"
    parts[#parts + 1] = "}"
    local content = table.concat(parts, "\n") .. "\n"
    local out = assert(io.open("Data/ChronoNav/PoiDistanceTable.lua", "w"))
    out:write(content)
    out:close()
    print(string.format("Merged Data/ChronoNav/PoiDistanceTable.lua: %.1f KB", #content / 1024))
    return
end

local floor = math.floor
local sqrt = math.sqrt
local char = string.char
local byte = string.byte
local concat = table.concat

local function writeU16BE(v)
    if v < 0 then v = 0 elseif v > 65535 then v = 65535 end
    return char(floor(v / 256) % 256, v % 256)
end

local function writeU32BE(v)
    if v < 0 then v = 0 end
    return char(
        floor(v / 16777216) % 256,
        floor(v / 65536) % 256,
        floor(v / 256) % 256,
        v % 256
    )
end

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64enc = {}
local b64dec = {}
for i = 1, #b64chars do
    b64enc[i - 1] = b64chars:sub(i, i)
    b64dec[b64chars:byte(i)] = i - 1
end

local function enc64(data)
    local out = {}
    local n = #data
    local oi = 0
    for i = 1, n, 3 do
        local a = byte(data, i)
        local b = byte(data, i + 1)
        local c = byte(data, i + 2)
        local n2 = a * 65536 + (b or 0) * 256 + (c or 0)
        oi = oi + 1; out[oi] = b64enc[floor(n2 / 262144) % 64]
        oi = oi + 1; out[oi] = b64enc[floor(n2 / 4096) % 64]
        oi = oi + 1; out[oi] = b and b64enc[floor(n2 / 64) % 64] or "="
        oi = oi + 1; out[oi] = c and b64enc[n2 % 64] or "="
    end
    return concat(out)
end

local function dec64(s)
    local out, n, i = {}, #s, 1
    while i <= n do
        local a = b64dec[s:byte(i)] or 0
        local b = b64dec[s:byte(i + 1)] or 0
        local c = s:byte(i + 2)
        local d = s:byte(i + 3)
        out[#out + 1] = char(a * 4 + floor(b / 16))
        if c and c ~= 61 then
            local cv = b64dec[c] or 0
            out[#out + 1] = char((b % 16) * 16 + floor(cv / 4))
            if d and d ~= 61 then
                local dv = b64dec[d] or 0
                out[#out + 1] = char((cv % 4) * 64 + dv)
            end
        end
        i = i + 4
    end
    return concat(out)
end

-- Minimal globals for headless bake
_G.ChronoRoute = {
    VERSION = "poi_baker",
    Compat = {},
    Core = {},
    Data = {},
    Graph = {},
    Providers = {},
    Navigation = {},
    Solver = {},
    Automation = {},
    UI = {},
    Config = {},
    EventBus = {},
    PrebuiltGraphs = {},
    IsSafeNumber = function(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end,
}
_G.ChronoNavData = {}
_G.ChronoNavMacroHubs = nil
_G.strmatch = string.match
_G.strfind = string.find
_G.strsub = string.sub

local function loadLua(path)
    local fn, err = loadfile(path)
    if not fn then error("Failed to load " .. path .. ": " .. tostring(err)) end
    fn("ChronoRoute", _G.ChronoRoute)
end

loadLua("Libs/LibStub/LibStub.lua")
loadLua("../LiteMount/Libs/LibDeflate/LibDeflate.lua")
loadLua("Libs/ChronoNav/Decoder.lua")
loadLua("Libs/ChronoNav/Engine.lua")
loadLua("Navigation/TravelNetwork.lua")
loadLua("Automation/HearthstoneRouting.lua")
loadLua("Data/Graph_Forever.lua")

local CR = _G.ChronoRoute
local cn = CR.ChronoNav
local net = CR.Navigation.TravelNetwork
local hr = CR.Automation.HearthstoneRouting
local libDef = _G.LibStub("LibDeflate")
assert(cn and net and libDef, "Required modules failed to load")

cn._DecompressBase64Zlib = function(b64)
    local raw = dec64(b64)
    return raw and libDef:DecompressZlib(raw)
end

-- Load Map 0, 1, 2991 hierarchies + tiles + MacroHubTable (do NOT load PoiDistanceTable)
local toc = assert(io.open("ChronoRoute.toc", "r")):read("*a")
for line in toc:gmatch("[^\r\n]+") do
    local t = line:match("^%s*(.-)%s*$")
    if t ~= "" and t:sub(1, 1) ~= "#" then
        local norm = t:gsub("\\", "/")
        if norm:match("^Data/ChronoNav/Map(%d+)/") or norm == "Data/ChronoNav/MacroHubTable.lua" then
            loadLua(norm)
        end
    end
end

local CELL = 64
local VALID_MAPS = onlyMap and { onlyMap } or { 0, 1, 2991 }
local nodesByMap = { [0] = {}, [1] = {}, [2991] = {} }
local nodeMapByCell = { [0] = {}, [1] = {}, [2991] = {} }

local function addNode(pos, uiMapID, isHub)
    if not pos then return end
    local w
    if pos.coordSpace == "world" or (pos.instanceID ~= nil and type(pos.x) == "number" and type(pos.y) == "number" and pos.coordSpace ~= "map") then
        w = pos
    else
        w = net:ToWorldPos(pos)
    end
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then return end
    local inst = w.instanceID
    if not nodesByMap[inst] then return end
    if not cn.HasMapData(inst) then return end
    local cx = floor(w.x / CELL + 0.5)
    local cy = floor(w.y / CELL + 0.5)
    if cx < -2048 or cx > 2047 or cy < -2048 or cy > 2047 then return end
    local tx, ty = cn.WorldToTile(w.x, w.y)
    local isLift = cn._IsLiftTile(inst, tx, ty)
    local zb = 0
    if isLift and type(w.z) == "number" then
        zb = floor(w.z / 25 + 0.5)
        if zb < -32 then zb = -32 elseif zb > 31 then zb = 31 end
    end
    local ck = ((cx + 2048) * 4096 + (cy + 2048)) * 64 + (zb + 32)
    local rec = nodeMapByCell[inst][ck]
    local mID = uiMapID or pos.uiMapID
    if not rec then
        local list = nodesByMap[inst]
        rec = {
            id = #list + 1,
            inst = inst,
            x = cx * CELL,
            y = cy * CELL,
            z = isLift and w.z or nil,
            cx = cx,
            cy = cy,
            zb = zb,
            tx = tx,
            ty = ty,
            tk = tx .. "_" .. ty,
            isLift = isLift,
            isExact = cn._IsExactConnectTile(inst, tx, ty),
            isHub = isHub and true or false,
            maps = {},
        }
        if mID then rec.maps[mID] = true end
        list[#list + 1] = rec
        nodeMapByCell[inst][ck] = rec
    else
        if isHub then rec.isHub = true end
        if mID then rec.maps[mID] = true end
        if isLift and not rec.z and w.z then rec.z = w.z end
    end
end

-- 1. Quest POIs from Graph_Forever
local g = CR.PrebuiltGraphs and CR.PrebuiltGraphs.forever
assert(g and g.quests, "Graph_Forever missing")
for _, q in pairs(g.quests) do
    local function addLoc(l)
        if l and l.m and l.x and l.y then
            addNode({ uiMapID = l.m, x = l.x, y = l.y, coordSpace = "map" }, l.m, false)
        end
    end
    for _, l in ipairs(q.st or {}) do addLoc(l) end
    for _, l in ipairs(q.fn or {}) do addLoc(l) end
    for _, ob in ipairs(q.ob or {}) do
        for _, l in ipairs(ob.l or {}) do addLoc(l) end
    end
end

-- 2. Fixed Travel Points (Flight Nodes, Transports, Lifts, Inns)
for _, fn in pairs(net.FLIGHT_NODES or {}) do
    if fn then addNode(fn, fn.uiMapID, true) end
end
for _, tr in ipairs(net.TRANSPORTS or {}) do
    if tr then
        if tr.from then addNode(tr.from, tr.from.uiMapID, true) end
        if tr.to then addNode(tr.to, tr.to.uiMapID, true) end
    end
end
for _, inst in ipairs(VALID_MAPS) do
    for _, lf in ipairs((cn.Lifts and cn.Lifts[inst]) or {}) do
        addNode({ instanceID = inst, x = lf.from.x, y = lf.from.y, z = lf.from.z, coordSpace = "world" }, nil, true)
        addNode({ instanceID = inst, x = lf.to.x, y = lf.to.y, z = lf.to.z, coordSpace = "world" }, nil, true)
    end
end
for _, inn in ipairs((hr and hr.FALLBACK_INNS) or {}) do
    if inn and inn.uiMapID and inn.x and inn.y then
        addNode({ uiMapID = inn.uiMapID, x = inn.x, y = inn.y, coordSpace = "map" }, inn.uiMapID, true)
    end
end

local function sharesMap(a, b)
    for m in pairs(a.maps) do
        if b.maps[m] then return true end
    end
    return false
end

local function encodeU16Dist(v)
    if v == false then return 0 end
    if type(v) ~= "number" or v ~= v then return 65535 end
    local r = floor(v + 0.5)
    if r < 1 then r = 1 elseif r > 65534 then r = 65534 end
    return r
end

local STYLES = {
    { idx = 1, opts = { pathSafety = 0.5, maxExpansions = 4500 } },
    { idx = 2, opts = { pathSafety = 1.0, maxExpansions = 4500 } },
    { idx = 3, opts = { pathSafety = 0.0, maxExpansions = 4500 } },
}

local t0 = os.clock()
local encodedMaps = {}

for _, inst in ipairs(VALID_MAPS) do
    local nodes = nodesByMap[inst]
    local n = #nodes
    if n >= 2 then
        local mt0 = os.clock()
        local hubs = {}
        for i = 1, n do
            if nodes[i].isHub then hubs[#hubs + 1] = nodes[i] end
        end

        -- Build symmetric sparse undirected pair sets adj[u][v] = true for u < v
        local adj = {}
        for i = 1, n do adj[i] = {} end
        local function addPair(i, j)
            if i == j then return end
            if i > j then i, j = j, i end
            local a, b = nodes[i], nodes[j]
            if a.tk == b.tk and not a.isExact then
                if not (a.isLift and a.z and b.z and math.abs(a.z - b.z) > 20) then
                    return
                end
            end
            adj[i][j] = true
        end

        local cr2 = crossRadius * crossRadius
        local hr2 = hubRadius * hubRadius
        for i = 1, n - 1 do
            local a = nodes[i]
            for j = i + 1, n do
                local b = nodes[j]
                local dx, dy = a.x - b.x, a.y - b.y
                local d2 = dx * dx + dy * dy
                if sharesMap(a, b) or d2 <= cr2 or (a.isHub and b.isHub and d2 <= hr2) then
                    addPair(i, j)
                end
            end
        end

        -- Top-K nearest travel hubs per node (any distance on continent)
        if #hubs > 0 then
            for i = 1, n do
                local a = nodes[i]
                local cands = {}
                for hi = 1, #hubs do
                    local h = hubs[hi]
                    if h.id ~= i then
                        local dx, dy = a.x - h.x, a.y - h.y
                        cands[#cands + 1] = { id = h.id, d2 = dx * dx + dy * dy }
                    end
                end
                table.sort(cands, function(p, q) return p.d2 < q.d2 end)
                local lim = math.min(topKHubs, #cands)
                for k = 1, lim do
                    addPair(i, cands[k].id)
                end
            end
        end

        -- Count edges and bake distances for all 3 styles
        local edgeCount = 0
        local offArr = { 1 }
        local edgeChunks = {}
        local baked = 0
        local crossHits = 0
        local exactHits = 0

        for u = 1, n do
            local vs = {}
            for v in pairs(adj[u]) do vs[#vs + 1] = v end
            table.sort(vs)
            if #vs > 0 then
                local src = nodes[u]
                local batchTargets = {}
                local exactTargets = {}
                for vi = 1, #vs do
                    local v = vs[vi]
                    local dst = nodes[v]
                    if src.tk == dst.tk then
                        exactTargets[#exactTargets + 1] = v
                    else
                        batchTargets[#batchTargets + 1] = { id = v, pos = { x = dst.x, y = dst.y, z = dst.z } }
                    end
                end

                local resByStyle = {}
                local maxTargetDist = 0
                for bi = 1, #batchTargets do
                    local bp = batchTargets[bi].pos
                    local dx, dy = bp.x - src.x, bp.y - src.y
                    local d = sqrt(dx * dx + dy * dy)
                    if d > maxTargetDist then maxTargetDist = d end
                end
                local boundedMaxYards = (maxTargetDist > 0) and (maxTargetDist * 1.15 + 300) or nil
                for si = 1, 3 do
                    local st = STYLES[si]
                    local mapRes = {}
                    if #batchTargets > 0 then
                        local bRes = cn.EstimateDistancesFromSource(inst, { x = src.x, y = src.y, z = src.z }, batchTargets, boundedMaxYards, st.opts)
                        for v, val in pairs(bRes) do mapRes[v] = val end
                        -- Elevation-coherence retry for cliff-rim / multi-tier 2D mis-snaps (e.g. Un'Goro crater floor vs rim)
                        for bi = 1, #batchTargets do
                            local bt = batchTargets[bi]
                            local v = bt.id
                            local dVal = mapRes[v]
                            if type(dVal) == "number" then
                                local dx, dy = bt.pos.x - src.x, bt.pos.y - src.y
                                local eu = sqrt(dx * dx + dy * dy)
                                if dVal > 4.0 * eu + 1800 and eu <= 3000 then
                                    local fixed = cn.EstimateDistance(inst, { x = src.x, y = src.y, z = src.z }, bt.pos, st.opts)
                                    if type(fixed) == "number" and fixed < dVal then
                                        mapRes[v] = fixed
                                    end
                                end
                            end
                        end
                    end
                    for ei = 1, #exactTargets do
                        local v = exactTargets[ei]
                        local dst = nodes[v]
                        local d = cn.EstimateDistance(inst, { x = src.x, y = src.y, z = src.z }, { x = dst.x, y = dst.y, z = dst.z }, st.opts)
                        if d ~= nil then mapRes[v] = d end
                    end
                    resByStyle[si] = mapRes
                end
                crossHits = crossHits + #batchTargets
                exactHits = exactHits + #exactTargets

                for vi = 1, #vs do
                    local v = vs[vi]
                    local d1 = encodeU16Dist(resByStyle[1][v])
                    local d2 = encodeU16Dist(resByStyle[2][v])
                    local d3 = encodeU16Dist(resByStyle[3][v])
                    edgeCount = edgeCount + 1
                    edgeChunks[edgeCount] = writeU16BE(v) .. writeU16BE(d1) .. writeU16BE(d2) .. writeU16BE(d3)
                end
                baked = baked + #vs
            end
            offArr[u + 1] = edgeCount + 1
            if u % 100 == 0 or u == n then
                print(string.format("  Map %d: %d/%d nodes (%d edges, %.1fs)", inst, u, n, edgeCount, os.clock() - mt0))
                io.stdout:flush()
            end
        end

        local nodeChunks = {}
        for u = 1, n do
            local nd = nodes[u]
            nodeChunks[u] = writeU16BE(nd.cx + 32768)
                .. writeU16BE(nd.cy + 32768)
                .. char((nd.zb + 128) % 256, nd.isHub and 1 or 0)
        end
        local offChunks = {}
        for u = 1, n + 1 do
            offChunks[u] = writeU32BE(offArr[u])
        end

        local raw = writeU16BE(n) .. writeU32BE(edgeCount) .. concat(nodeChunks) .. concat(offChunks) .. concat(edgeChunks)
        local comp = assert(libDef:CompressZlib(raw, { level = 9 }), "CompressZlib failed for map " .. inst)
        local b64 = enc64(comp)
        encodedMaps[inst] = b64
        print(string.format("Baked Map %d: %d nodes (%d hubs), %d edges (cross=%d exact=%d), raw=%.1f KB, zlib=%.1f KB, b64=%.1f KB in %.1fs",
            inst, n, #hubs, edgeCount, crossHits, exactHits, #raw / 1024, #comp / 1024, #b64 / 1024, os.clock() - mt0))
    end
end

if outMapPath and onlyMap then
    if encodedMaps[onlyMap] then
        local shard = string.format("        [%d] = %q,\n", onlyMap, encodedMaps[onlyMap])
        local sf = assert(io.open(outMapPath, "w"))
        sf:write(shard)
        sf:close()
        print(string.format("Wrote shard %s: %.1f KB", outMapPath, #shard / 1024))
    else
        local sf = assert(io.open(outMapPath, "w"))
        sf:write("")
        sf:close()
    end
    return
end

local lines = {
    "-- AUTO-GENERATED OFFLINE BY tools/chrononav/build_poi_distance_table.lua. DO NOT EDIT BY HAND.",
    "-- Sparse CSR binary table of precomputed CNH1 geodesic distances (Balanced/Roads/Direct) across quest POIs & travel points.",
    "_G.ChronoNavData = _G.ChronoNavData or {}",
    "_G.ChronoNavData._poiDist = {",
    "    version = 1,",
    "    cellSize = 64,",
    "    maps = {",
}
for _, inst in ipairs(VALID_MAPS) do
    if encodedMaps[inst] then
        lines[#lines + 1] = string.format("        [%d] = %q,", inst, encodedMaps[inst])
    end
end
lines[#lines + 1] = "    },"
lines[#lines + 1] = "}"

local outPath = "Data/ChronoNav/PoiDistanceTable.lua"
local content = concat(lines, "\n") .. "\n"
local f = assert(io.open(outPath, "w"))
f:write(content)
f:close()

print(string.format("Wrote %s: %.1f KB total in %.1fs", outPath, #content / 1024, os.clock() - t0))
