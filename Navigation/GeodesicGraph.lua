-- Prebuilt sparse k-NN geodesic POI graph runtime lookup & single-source Dijkstra engine.
local _, CR = ...
CR = CR or _G.ChronoRoute

local GeodesicGraph = {}
CR.Navigation.GeodesicGraph = GeodesicGraph

GeodesicGraph._enabled = true
GeodesicGraph.CELL_SIZE = 250
GeodesicGraph.ANCHOR_RADIUS = 320
GeodesicGraph.GOAL_RADIUS = 280
GeodesicGraph.MIN_QUERY_YARDS = 140
GeodesicGraph.MAX_QUERY_YARDS = 10000
GeodesicGraph.MAX_EXPANSIONS = 700
GeodesicGraph.MEMO_MAX = 2048

local memoCache = {}
local memoPrev = {}
local memoCount = 0
local spatialByInst = {}

-- Preallocated scratch arrays for zero-allocation A* queries
local astarGen = 0
local astarSeen = {}
local astarDist = {}
local astarParent = {}
local astarGoalGen = 0
local astarGoalMark = {}
local astarGoalSlack = {}
local heapV, heapG, heapF = {}, {}, {}
local ancIdx, ancD = {}, {}
local golIdx, golD = {}, {}

local function ResolveGraphInst(instanceID, uiMapID)
    if instanceID == 2521 or uiMapID == 2521 then
        return 2991
    end
    return instanceID
end

local function RegionKey(instID, uiMapID, x, y)
    if instID == 1 then
        if uiMapID == 1457 then
            return "upper_tel"
        elseif uiMapID == 1438 then
            if x >= 8000 and x <= 9050 and y >= 400 and y <= 1500 then
                return "ruttheran"
            end
            return "upper_tel"
        elseif uiMapID == 1444 and y >= 2950 then
            return "feathermoon"
        end
    end
    return nil
end

local CITY_ADJACENT_ZONES = {
    [1453] = 1429, [1429] = 1453, -- Stormwind <-> Elwynn Forest
    [1455] = 1426, [1426] = 1455, -- Ironforge <-> Dun Morogh
    [1457] = 1438, [1438] = 1457, -- Darnassus <-> Teldrassil
    [1454] = 1411, [1411] = 1454, -- Orgrimmar <-> Durotar
    [1458] = 1420, [1420] = 1458, -- Undercity <-> Tirisfal Glades
    [1456] = 1412, [1412] = 1456, -- Thunder Bluff <-> Mulgore
}

local CONTINENT_MAPS = {
    [946] = true,  -- Cosmic / World
    [947] = true,  -- Azeroth
    [1414] = true, -- Kalimdor
    [1415] = true, -- Eastern Kingdoms
}

local OVERLAPPING_CUSTOM_ZONES = {
    [2482] = true, -- Mount Hyjal (nested inside Winterspring/Felwood/Ashenvale)
    [2548] = true, -- Riverglades (nested inside EK border zones)
    [2652] = true, -- Shen'dralas (nested inside Desolace/Mulgore)
}

local function EnsureSpatialIndex(instID)
    local pg = CR.PrebuiltGeodesic and CR.PrebuiltGeodesic[instID]
    if type(pg) ~= "table" or not pg.n or pg.n <= 0 then
        return nil
    end
    local existing = spatialByInst[instID]
    if existing and existing.pg == pg then
        return existing
    end
    local cellSize = GeodesicGraph.CELL_SIZE or 250
    local cells = {}
    local zones = {}
    local nx, ny, nm, adj = pg.nx, pg.ny, pg.nm, pg.adj
    for i = 1, pg.n do
        local vx, vy, vm = nx[i], ny[i], nm[i]
        if vx and vy and adj and adj[i] and #adj[i] > 0 then
            local cx = math.floor(vx / cellSize)
            local cy = math.floor(vy / cellSize)
            local ckey = cx * 10000 + cy
            local bucket = cells[ckey]
            if not bucket then
                bucket = {}
                cells[ckey] = bucket
            end
            bucket[#bucket + 1] = i
        end
        if vm then
            zones[vm] = true
        end
    end
    local idxObj = {
        pg = pg,
        cellSize = cellSize,
        cells = cells,
        zones = zones,
    }
    spatialByInst[instID] = idxObj
    return idxObj
end

-- Min-heap helpers (zero-alloc parallel arrays sorted by f = g + h)
local function AStarHeapPush(n, v, gVal, fVal)
    n = n + 1
    local i = n
    while i > 1 do
        local p = math.floor(i / 2)
        if heapF[p] <= fVal then break end
        heapV[i], heapG[i], heapF[i] = heapV[p], heapG[p], heapF[p]
        i = p
    end
    heapV[i], heapG[i], heapF[i] = v, gVal, fVal
    return n
end

local function AStarHeapPop(n)
    local tv, tg, tf = heapV[1], heapG[1], heapF[1]
    local lv, lg, lf = heapV[n], heapG[n], heapF[n]
    heapV[n], heapG[n], heapF[n] = nil, nil, nil
    n = n - 1
    if n >= 1 then
        local i = 1
        while true do
            local left = i * 2
            if left > n then break end
            local right = left + 1
            local smallest = left
            if right <= n and heapF[right] < heapF[left] then
                smallest = right
            end
            if lf <= heapF[smallest] then break end
            heapV[i], heapG[i], heapF[i] = heapV[smallest], heapG[smallest], heapF[smallest]
            i = smallest
        end
        heapV[i], heapG[i], heapF[i] = lv, lg, lf
    end
    return n, tv, tg, tf
end

-- Table-based min-heap for ComputeSingleSource (single call per solve)
local function HeapPush(heap, v, d)
    local i = #heap + 1
    while i > 1 do
        local p = math.floor(i / 2)
        if heap[p].d <= d then break end
        heap[i] = heap[p]
        i = p
    end
    heap[i] = { v = v, d = d }
end

local function HeapPop(heap)
    local top = heap[1]
    local n = #heap
    local tail = heap[n]
    heap[n] = nil
    if n > 1 then
        local i = 1
        n = n - 1
        while true do
            local left = i * 2
            if left > n then break end
            local right = left + 1
            local smallest = left
            if right <= n and heap[right].d < heap[left].d then
                smallest = right
            end
            if tail.d <= heap[smallest].d then break end
            heap[i] = heap[smallest]
            i = smallest
        end
        heap[i] = tail
    end
    return top
end

function GeodesicGraph:ClearCache()
    memoCache = {}
    memoPrev = {}
    memoCount = 0
end

function GeodesicGraph:GetCacheStats()
    return { memo = memoCount }
end

function GeodesicGraph:GetQuestGeodesic(questID)
    if self._enabled == false or type(questID) ~= "number" then return nil end
    local qg = CR.PrebuiltGeodesic and CR.PrebuiltGeodesic.questGeo
    return qg and qg[questID] or nil
end

local function ScanNearest3(sIdx, instID, x, y, r, uiMapID, outIdx, outD)
    local r2 = r * r
    local cs = sIdx.cellSize
    local span = math.ceil(r / cs)
    if span < 1 then span = 1 end
    local cx0 = math.floor(x / cs)
    local cy0 = math.floor(y / cs)
    local nx, ny, nm = sIdx.pg.nx, sIdx.pg.ny, sIdx.pg.nm
    local cells = sIdx.cells
    local regPos = RegionKey(instID, uiMapID, x, y)
    local checkReg = (regPos ~= nil)
    local checkMap = (type(uiMapID) == "number" and sIdx.zones[uiMapID] == true)
    local adjMap = checkMap and CITY_ADJACENT_ZONES[uiMapID] or nil
    local i1, d1, i2, d2, i3, d3 = 0, math.huge, 0, math.huge, 0, math.huge

    local function scanPass(filterMap, maxR2, onlyCustomOverlap)
        local lim2 = maxR2 or r2
        for dx = -span, span do
            local baseKey = (cx0 + dx) * 10000 + cy0
            for dy = -span, span do
                local bucket = cells[baseKey + dy]
                if bucket then
                    for bi = 1, #bucket do
                        local vi = bucket[bi]
                        local vx, vy, vm = nx[vi], ny[vi], nm[vi]
                        if (not filterMap or vm == uiMapID or vm == adjMap or vm == nil)
                            and (not onlyCustomOverlap or OVERLAPPING_CUSTOM_ZONES[vm] == true)
                            and (not checkReg or RegionKey(instID, vm, vx, vy) == regPos)
                        then
                            local ox, oy = vx - x, vy - y
                            local dist2 = ox * ox + oy * oy
                            if dist2 <= lim2 then
                                if dist2 < d1 then
                                    i3, d3 = i2, d2
                                    i2, d2 = i1, d1
                                    i1, d1 = vi, dist2
                                elseif dist2 < d2 then
                                    i3, d3 = i2, d2
                                    i2, d2 = vi, dist2
                                elseif dist2 < d3 then
                                    i3, d3 = vi, dist2
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    scanPass(checkMap, r2, false)
    if i1 == 0 and checkMap then
        scanPass(false, math.min(r2, 80 * 80), true)
    end

    if i1 == 0 then return 0 end
    outIdx[1], outD[1] = i1, math.sqrt(d1)
    if i2 == 0 then return 1 end
    outIdx[2], outD[2] = i2, math.sqrt(d2)
    if i3 == 0 then return 2 end
    outIdx[3], outD[3] = i3, math.sqrt(d3)
    return 3
end

local function ToWorld(pos)
    if not pos then return nil end
    if pos._isWorld and type(pos.x) == "number" and type(pos.y) == "number" then
        return pos
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.ToWorldPos then
        return net:ToWorldPos(pos)
    end
    return pos
end

local function IsCustomTerrainMockActive(uiMapID)
    if _G.LibStub then
        local ok, lib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
        if ok and lib ~= nil and lib ~= CR._internalNavLib then
            return true
        end
    end
    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    if tp then
        if tp._origRequestOverlayFn and tp.RequestOverlayPath ~= tp._origRequestOverlayFn then
            return true
        end
        if tp._origMeasureFn and tp.MeasureGeodesicWalkYards ~= tp._origMeasureFn
            and (uiMapID == nil or uiMapID == 2482)
        then
            return true
        end
    end
    return false
end

function GeodesicGraph:QueryNearestHeight(pos, maxRadius)
    if self._enabled == false or not pos then return nil end
    local w = ToWorld(pos)
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then
        return nil
    end
    local uiMapID = w.uiMapID or pos.uiMapID
    if IsCustomTerrainMockActive(uiMapID) then return nil end
    local instID = ResolveGraphInst(w.instanceID or 1, uiMapID)
    local sIdx = EnsureSpatialIndex(instID)
    if not sIdx or not sIdx.pg.nz then
        return nil
    end
    local r = maxRadius or 90
    local nFound = ScanNearest3(sIdx, instID, w.x, w.y, r, uiMapID, ancIdx, ancD)
    local nz = sIdx.pg.nz
    for i = 1, nFound do
        local z = nz[ancIdx[i]]
        if type(z) == "number" then
            return z
        end
    end
    return nil
end

function GeodesicGraph:QueryFlightNodeDistance(fpNodeID, targetPos, tmBlocked)
    if self._enabled == false or fpNodeID == nil or not targetPos then
        return nil
    end
    local wT = ToWorld(targetPos)
    if not wT or type(wT.x) ~= "number" or type(wT.y) ~= "number" then
        return nil
    end
    local mapT = wT.uiMapID or targetPos.uiMapID
    if IsCustomTerrainMockActive(mapT) then return nil end
    local instT = ResolveGraphInst(wT.instanceID or 1, mapT)
    local sIdx = EnsureSpatialIndex(instT)
    if not sIdx or not sIdx.pg.fpDist then
        return nil
    end
    if tmBlocked and instT == 1 and (mapT == 1448 or mapT == 1450 or mapT == 1452) then
        return nil -- Fall back to live A* edge query when Timbermaw tunnel is blocked
    end
    local dMap = sIdx.pg.fpDist[fpNodeID]
    if not dMap then
        return nil
    end
    local fpVert = sIdx.pg.fpVert and sIdx.pg.fpVert[fpNodeID]
    local nGol = ScanNearest3(sIdx, instT, wT.x, wT.y, self.GOAL_RADIUS or 280, mapT, golIdx, golD)
    if nGol == 0 then
        return nil
    end
    local best = math.huge
    for gi = 1, nGol do
        local gv = golIdx[gi]
        local dv = (gv == fpVert) and 0 or dMap[gv]
        if dv ~= nil then
            local cand = dv + golD[gi]
            if cand < best then
                best = cand
            end
        end
    end
    if best < math.huge then
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter("geodesic.fpHit")
        end
        return best
    end
    return nil
end

function GeodesicGraph:InferZoneForWorldPos(instanceID, x, y, maxRadius)
    if self._enabled == false or type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    local gInst = ResolveGraphInst(instanceID or 1, nil)
    if type(gInst) ~= "number" then return nil end
    local sIdx = EnsureSpatialIndex(gInst)
    if not sIdx or not sIdx.pg or not sIdx.pg.nm then
        return nil
    end
    local nFound = ScanNearest3(sIdx, gInst, x, y, maxRadius or 400, nil, ancIdx, ancD)
    if nFound > 0 then
        return sIdx.pg.nm[ancIdx[1]], ancD[1]
    end
    return nil, nil
end

function GeodesicGraph:IsAvailable(instanceID, uiMapID)
    if self._enabled == false then return false end
    if IsCustomTerrainMockActive(uiMapID) then return false end
    local gInst = ResolveGraphInst(instanceID, uiMapID)
    if type(gInst) ~= "number" then return false end
    local sIdx = EnsureSpatialIndex(gInst)
    if not sIdx then return false end
    if type(uiMapID) == "number" and not sIdx.zones[uiMapID] then
        return false
    end
    return true
end

function GeodesicGraph:FindNearestVertices(instanceID, x, y, maxRadius, limit, uiMapID)
    local sIdx = EnsureSpatialIndex(instanceID)
    if not sIdx or type(x) ~= "number" or type(y) ~= "number" then
        return {}
    end
    local r = maxRadius or self.ANCHOR_RADIUS or 320
    local r2 = r * r
    local k = limit or 3
    local cs = sIdx.cellSize
    local span = math.max(1, math.ceil(r / cs))
    local cx0 = math.floor(x / cs)
    local cy0 = math.floor(y / cs)
    local nx, ny, nm = sIdx.pg.nx, sIdx.pg.ny, sIdx.pg.nm
    local regPos = RegionKey(instanceID, uiMapID, x, y)
    local checkMap = (type(uiMapID) == "number" and sIdx.zones[uiMapID] == true)
    local adjMap = checkMap and CITY_ADJACENT_ZONES[uiMapID] or nil
    local cands = {}

    for dx = -span, span do
        for dy = -span, span do
            local bucket = sIdx.cells[(cx0 + dx) * 10000 + (cy0 + dy)]
            if bucket then
                for bi = 1, #bucket do
                    local vi = bucket[bi]
                    local vx, vy, vm = nx[vi], ny[vi], nm[vi]
                    if (not checkMap or vm == uiMapID or vm == adjMap or vm == nil)
                        and (regPos == nil or RegionKey(instanceID, vm, vx, vy) == regPos)
                    then
                        local ox, oy = vx - x, vy - y
                        local d2 = ox * ox + oy * oy
                        if d2 <= r2 then
                            cands[#cands + 1] = { idx = vi, d = math.sqrt(d2), d2 = d2 }
                        end
                    end
                end
            end
        end
    end

    if #cands > 1 then
        table.sort(cands, function(a, b) return a.d2 < b.d2 end)
    end
    while #cands > k do
        cands[#cands] = nil
    end
    return cands
end

local function MemoPut(key, val)
    if memoCache[key] == nil then
        memoCount = memoCount + 1
        if memoCount > (GeodesicGraph.MEMO_MAX or 2048) then
            -- O(1) two-generation eviction avoids O(N) table.remove shifts on every miss
            memoPrev = memoCache
            memoCache = {}
            memoCount = 1
        end
    end
    memoCache[key] = val
end

--- Queries shortest path distance in yards over the prebuilt geodesic POI graph.
-- opts may be a table { timbermawBlocked, minYards, maxYards, maxExpansions } or boolean (timbermawBlocked).
-- Returns yards (number >= straight-line distance), or nil if outside graph / within MIN_QUERY_YARDS / cap exceeded.
function GeodesicGraph:QueryDistance(fromPos, toPos, opts)
    if self._enabled == false then return nil end
    local wA = ToWorld(fromPos)
    local wB = ToWorld(toPos)
    if not wA or not wB or type(wA.x) ~= "number" or type(wA.y) ~= "number"
        or type(wB.x) ~= "number" or type(wB.y) ~= "number"
    then
        return nil
    end
    local dx = wA.x - wB.x
    local dy = wA.y - wB.y
    local d2 = dx * dx + dy * dy
    local hasOpts = type(opts) == "table"
    local minYards = (hasOpts and opts.minYards) or self.MIN_QUERY_YARDS or 140
    if d2 < minYards * minYards then
        return nil
    end
    local maxStraightYards = (hasOpts and opts.maxYards) or 10000
    if d2 > maxStraightYards * maxStraightYards then
        return nil
    end
    local maxPathYards = (hasOpts and opts.maxPathYards) or math.max(maxStraightYards * 2, 18000)

    local mapA = wA.uiMapID or (fromPos and fromPos.uiMapID)
    local mapB = wB.uiMapID or (toPos and toPos.uiMapID)
    if IsCustomTerrainMockActive(mapA) or IsCustomTerrainMockActive(mapB) then return nil end
    local instA = ResolveGraphInst(wA.instanceID or 1, mapA)
    local instB = ResolveGraphInst(wB.instanceID or 1, mapB)
    if instA ~= instB then
        return nil
    end
    local sIdx = EnsureSpatialIndex(instA)
    if not sIdx then
        return nil
    end
    if (type(mapA) == "number" and not CONTINENT_MAPS[mapA] and not sIdx.zones[mapA])
        or (type(mapB) == "number" and not CONTINENT_MAPS[mapB] and not sIdx.zones[mapB])
    then
        return nil
    end

    local straight = math.sqrt(d2)
    local tmBlocked = (opts == true) or (hasOpts and opts.timbermawBlocked == true) or false
    local bAx = math.floor(wA.x / 48 + 0.5) + 512
    local bAy = math.floor(wA.y / 48 + 0.5) + 512
    local bBx = math.floor(wB.x / 48 + 0.5) + 512
    local bBy = math.floor(wB.y / 48 + 0.5) + 512
    -- Pure 41-bit numeric key (zero string allocations on cache hit) when coordinates fit +-24,000y
    local mKey
    if bAx >= 0 and bAx < 1024 and bAy >= 0 and bAy < 1024 and bBx >= 0 and bBx < 1024 and bBy >= 0 and bBy < 1024 then
        local pA = bAx * 1024 + bAy
        local pB = bBx * 1024 + bBy
        local lo, hi = pA, pB
        if pB < pA then lo, hi = pB, pA end
        mKey = ((lo * 1048576 + hi) * 8 + (instA == 0 and 0 or (instA == 1 and 1 or 2))) * 2 + (tmBlocked and 1 or 0)
    else
        local kA = instA .. ":" .. bAx .. ":" .. bAy
        local kB = instA .. ":" .. bBx .. ":" .. bBy
        local tmSuffix = tmBlocked and ":T" or ":O"
        mKey = (kA <= kB) and (kA .. "|" .. kB .. tmSuffix) or (kB .. "|" .. kA .. tmSuffix)
    end
    local cached = memoCache[mKey]
    if cached == nil then
        cached = memoPrev[mKey]
        if cached ~= nil then
            MemoPut(mKey, cached)
        end
    end
    if cached ~= nil then
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter(cached == false and "geodesic.miss" or "geodesic.hit")
        end
        if cached == false then return nil end
        return (cached * cached >= d2) and cached or math.sqrt(d2)
    end

    local nAnc = ScanNearest3(sIdx, instA, wA.x, wA.y, self.ANCHOR_RADIUS or 320, mapA, ancIdx, ancD)
    if nAnc == 0 then
        MemoPut(mKey, false)
        return nil
    end
    local nGol = ScanNearest3(sIdx, instA, wB.x, wB.y, self.GOAL_RADIUS or 280, mapB, golIdx, golD)
    if nGol == 0 then
        MemoPut(mKey, false)
        return nil
    end

    local nx, ny, nm, adj = sIdx.pg.nx, sIdx.pg.ny, sIdx.pg.nm, sIdx.pg.adj
    local gx, gy = wB.x, wB.y
    astarGoalGen = astarGoalGen + 1
    local gGen = astarGoalGen
    for gi = 1, nGol do
        local gIdx = golIdx[gi]
        astarGoalMark[gIdx] = gGen
        astarGoalSlack[gIdx] = golD[gi]
    end

    astarGen = astarGen + 1
    local sGen = astarGen
    local best = math.huge
    local bestGoalVert = nil
    local heapN = 0
    for ai = 1, nAnc do
        local aIdx = ancIdx[ai]
        local aDist = ancD[ai]
        if astarGoalMark[aIdx] == gGen then
            local cand = aDist + astarGoalSlack[aIdx]
            if cand < best then
                best = cand
                bestGoalVert = aIdx
            end
        end
        if astarSeen[aIdx] ~= sGen or aDist < astarDist[aIdx] then
            astarSeen[aIdx] = sGen
            astarDist[aIdx] = aDist
            local vx, vy = nx[aIdx], ny[aIdx]
            local h = math.sqrt((vx - gx) ^ 2 + (vy - gy) ^ 2)
            if (aDist + h) < best and aDist <= maxPathYards then
                heapN = AStarHeapPush(heapN, aIdx, aDist, aDist + h)
            end
        end
    end

    local expansions = 0
    local maxExp = (hasOpts and opts.maxExpansions) or self.MAX_EXPANSIONS or 700

    while heapN > 0 do
        local u, du, fu
        heapN, u, du, fu = AStarHeapPop(heapN)
        if fu >= best or du > maxPathYards then
            break
        end
        if astarSeen[u] == sGen and du <= astarDist[u] + 1e-6 then
            if astarGoalMark[u] == gGen then
                local total = du + astarGoalSlack[u]
                if total < best then
                    best = total
                    bestGoalVert = u
                end
            end
            expansions = expansions + 1
            if expansions > maxExp then
                break
            end
            local neighbors = adj[u]
            if neighbors then
                for ni = 1, #neighbors, 2 do
                    local v = neighbors[ni]
                    local rawW = neighbors[ni + 1]
                    if not (tmBlocked and rawW < 0) then
                        local w = rawW < 0 and -rawW or rawW
                        local nd = du + w
                        if nd <= maxPathYards and (astarSeen[v] ~= sGen or nd < astarDist[v]) then
                            local vx, vy = nx[v], ny[v]
                            local nf = nd + math.sqrt((vx - gx) ^ 2 + (vy - gy) ^ 2)
                            if nf < best then
                                astarSeen[v] = sGen
                                astarDist[v] = nd
                                heapN = AStarHeapPush(heapN, v, nd, nf)
                            end
                        end
                    end
                end
            end
        end
    end

    if best < math.huge then
        local startVertMap = nm and ancIdx[1] and nm[ancIdx[1]]
        local goalVertMap = nm and bestGoalVert and nm[bestGoalVert]
        if startVertMap ~= nil and startVertMap == goalVertMap and best > math.max(2400, straight * 5.5) then
            MemoPut(mKey, false)
            if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("geodesic.miss") end
            return nil
        end
        local out = (best * best >= d2) and best or math.sqrt(d2)
        MemoPut(mKey, out)
        if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("geodesic.hit") end
        return out
    end
    MemoPut(mKey, false)
    if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("geodesic.miss") end
    return nil
end

--- Reconstructs a road-following polyline from the prebuilt geodesic graph (including stored curved edge points & z heights).
function GeodesicGraph:QueryPath(fromPos, toPos, opts)
    if self._enabled == false then return nil end
    local wA = ToWorld(fromPos)
    local wB = ToWorld(toPos)
    if not wA or not wB or type(wA.x) ~= "number" or type(wA.y) ~= "number"
        or type(wB.x) ~= "number" or type(wB.y) ~= "number"
    then
        return nil
    end
    local dx = wA.x - wB.x
    local dy = wA.y - wB.y
    local d2 = dx * dx + dy * dy
    local hasOpts = type(opts) == "table"
    local minYards = (hasOpts and opts.minYards) or self.MIN_QUERY_YARDS or 140
    if d2 < minYards * minYards then
        return nil
    end
    local maxYards = (hasOpts and opts.maxYards) or 6000
    if d2 > maxYards * maxYards then
        return nil
    end
    local mapA = wA.uiMapID or (fromPos and fromPos.uiMapID)
    local mapB = wB.uiMapID or (toPos and toPos.uiMapID)
    if IsCustomTerrainMockActive(mapA) or IsCustomTerrainMockActive(mapB) then return nil end
    local instA = ResolveGraphInst(wA.instanceID or 1, mapA)
    local instB = ResolveGraphInst(wB.instanceID or 1, mapB)
    if instA ~= instB then
        return nil
    end
    local sIdx = EnsureSpatialIndex(instA)
    if not sIdx then return nil end
    if (type(mapA) == "number" and not sIdx.zones[mapA])
        or (type(mapB) == "number" and not sIdx.zones[mapB])
    then
        return nil
    end

    local nAnc = ScanNearest3(sIdx, instA, wA.x, wA.y, self.ANCHOR_RADIUS or 320, mapA, ancIdx, ancD)
    if nAnc == 0 then return nil end
    local nGol = ScanNearest3(sIdx, instA, wB.x, wB.y, self.GOAL_RADIUS or 280, mapB, golIdx, golD)
    if nGol == 0 then return nil end

    local tmBlocked = (opts == true) or (hasOpts and opts.timbermawBlocked == true) or false
    local nx, ny, nz, adj, ep = sIdx.pg.nx, sIdx.pg.ny, sIdx.pg.nz, sIdx.pg.adj, sIdx.pg.ep
    local gx, gy = wB.x, wB.y
    astarGoalGen = astarGoalGen + 1
    local gGen = astarGoalGen
    for gi = 1, nGol do
        local gIdx = golIdx[gi]
        astarGoalMark[gIdx] = gGen
        astarGoalSlack[gIdx] = golD[gi]
    end

    astarGen = astarGen + 1
    local sGen = astarGen
    local best, bestGoalV = math.huge, nil
    local heapN = 0
    for ai = 1, nAnc do
        local aIdx = ancIdx[ai]
        local aDist = ancD[ai]
        if astarGoalMark[aIdx] == gGen then
            local cand = aDist + astarGoalSlack[aIdx]
            if cand < best then
                best = cand
                bestGoalV = aIdx
            end
        end
        if astarSeen[aIdx] ~= sGen or aDist < astarDist[aIdx] then
            astarSeen[aIdx] = sGen
            astarDist[aIdx] = aDist
            astarParent[aIdx] = 0
            local h = math.sqrt((nx[aIdx] - gx) ^ 2 + (ny[aIdx] - gy) ^ 2)
            if (aDist + h) < best and aDist <= maxYards then
                heapN = AStarHeapPush(heapN, aIdx, aDist, aDist + h)
            end
        end
    end

    local expansions = 0
    local maxExp = (hasOpts and opts.maxExpansions) or self.MAX_EXPANSIONS or 700
    while heapN > 0 do
        local u, du, fu
        heapN, u, du, fu = AStarHeapPop(heapN)
        if fu >= best or du > maxYards then break end
        if astarSeen[u] == sGen and du <= astarDist[u] + 1e-6 then
            if astarGoalMark[u] == gGen then
                local total = du + astarGoalSlack[u]
                if total < best then
                    best = total
                    bestGoalV = u
                end
            end
            expansions = expansions + 1
            if expansions > maxExp then break end
            local neighbors = adj[u]
            if neighbors then
                for ni = 1, #neighbors, 2 do
                    local v = neighbors[ni]
                    local rawW = neighbors[ni + 1]
                    if not (tmBlocked and rawW < 0) then
                        local w = rawW < 0 and -rawW or rawW
                        local nd = du + w
                        if nd <= maxYards and (astarSeen[v] ~= sGen or nd < astarDist[v]) then
                            local nf = nd + math.sqrt((nx[v] - gx) ^ 2 + (ny[v] - gy) ^ 2)
                            if nf < best then
                                astarSeen[v] = sGen
                                astarDist[v] = nd
                                astarParent[v] = u
                                heapN = AStarHeapPush(heapN, v, nd, nf)
                            end
                        end
                    end
                end
            end
        end
    end

    if not bestGoalV or best == math.huge then
        return nil
    end
    local straight = math.sqrt(d2)
    if mapA ~= nil and mapA == mapB and best > math.max(2400, straight * 5.5) then
        return nil
    end

    -- Reconstruct vertex chain from bestGoalV back to anchor
    local revChain = {}
    local cur = bestGoalV
    local guard = 0
    while cur and cur > 0 and guard < 256 do
        guard = guard + 1
        revChain[#revChain + 1] = cur
        cur = astarParent[cur]
    end
    if #revChain == 0 then return nil end

    local out = {}
    out[#out + 1] = {
        x = wA.x,
        y = wA.y,
        z = wA.z or (nz and nz[revChain[#revChain]]) or nil,
        instanceID = instA,
    }
    local prevV = nil
    for ri = #revChain, 1, -1 do
        local v = revChain[ri]
        if prevV and ep then
            local lo, hi = prevV, v
            local reversed = false
            if v < prevV then
                lo, hi = v, prevV
                reversed = true
            end
            local flat = ep[lo .. ":" .. hi]
            if flat and #flat >= 2 then
                if reversed then
                    for fi = #flat - 1, 1, -2 do
                        out[#out + 1] = { x = flat[fi], y = flat[fi + 1], instanceID = instA }
                    end
                else
                    for fi = 1, #flat, 2 do
                        out[#out + 1] = { x = flat[fi], y = flat[fi + 1], instanceID = instA }
                    end
                end
            end
        end
        out[#out + 1] = {
            x = nx[v],
            y = ny[v],
            z = nz and nz[v] or nil,
            instanceID = instA,
        }
        prevV = v
    end
    out[#out + 1] = {
        x = wB.x,
        y = wB.y,
        z = wB.z or (nz and nz[bestGoalV]) or nil,
        instanceID = instA,
    }
    if CR.Profiler and CR.Profiler.IncCounter then
        CR.Profiler:IncCounter("geodesic.pathHit")
    end
    return out
end

--- Runs ONE single-source Dijkstra from fromPos over the prebuilt geodesic graph and evaluates targetList.
-- targetList items may be { wLoc = { x, y, instanceID, uiMapID } } or direct world/map positions.
-- Returns table results[idx] = geodesicYards for each resolved target (omits misses so caller can fall back).
function GeodesicGraph:ComputeSingleSource(fromPos, targetList, maxYards, opts)
    local out = {}
    if self._enabled == false or type(targetList) ~= "table" or #targetList == 0 then
        return out
    end
    local wA = ToWorld(fromPos)
    if not wA or type(wA.x) ~= "number" or type(wA.y) ~= "number" then
        return out
    end
    local mapA = wA.uiMapID or (fromPos and fromPos.uiMapID)
    if IsCustomTerrainMockActive(mapA) then return out end
    local instA = ResolveGraphInst(wA.instanceID or 1, mapA)
    local sIdx = EnsureSpatialIndex(instA)
    if not sIdx then
        return out
    end
    if type(mapA) == "number" and not sIdx.zones[mapA] then
        return out
    end

    local anchors = self:FindNearestVertices(instA, wA.x, wA.y, self.ANCHOR_RADIUS, 3, mapA)
    if #anchors == 0 then
        return out
    end
    if anchors[1].d <= 40 and #anchors > 1 then
        anchors = { anchors[1] }
    end

    local verifyFn = opts and opts.verifyAnchorFn
    local nx, ny, nm = sIdx.pg.nx, sIdx.pg.ny, sIdx.pg.nm
    local dist = {}
    local heap = {}
    local seeded = 0

    for _, a in ipairs(anchors) do
        local startD = a.d
        local keep = true
        if verifyFn then
            local okD = verifyFn(wA, {
                instanceID = instA,
                uiMapID = nm[a.idx],
                x = nx[a.idx],
                y = ny[a.idx],
                _isWorld = true,
            }, a.d)
            if okD == false then
                keep = false
            elseif type(okD) == "number" and okD > 0 then
                startD = math.max(a.d, okD)
            end
        end
        if keep and (not dist[a.idx] or startD < dist[a.idx]) then
            dist[a.idx] = startD
            HeapPush(heap, a.idx, startD)
            seeded = seeded + 1
        end
    end

    if seeded == 0 then
        return out
    end

    local limitYards = maxYards or 4500
    local tmBlocked = (opts and opts.timbermawBlocked == true) and true or false
    local yieldFn = opts and opts.yieldFn
    if CR.Profiler and CR.Profiler.IncCounter then
        CR.Profiler:IncCounter("geodesic.singleSourceCalls")
    end
    local adj = sIdx.pg.adj
    local expansions = 0
    local maxExp = (opts and opts.maxExpansions) or 900

    while #heap > 0 do
        local top = HeapPop(heap)
        local u = top.v
        local du = top.d
        if du > limitYards then
            break
        end
        if du <= (dist[u] or math.huge) + 1e-6 then
            expansions = expansions + 1
            if expansions > maxExp then
                break
            end
            if yieldFn and (expansions % 128) == 0 then
                yieldFn()
            end
            local neighbors = adj[u]
            if neighbors then
                for ni = 1, #neighbors, 2 do
                    local v = neighbors[ni]
                    local rawW = neighbors[ni + 1]
                    if not (tmBlocked and rawW < 0) then
                        local w = rawW < 0 and -rawW or rawW
                        local nd = du + w
                        if nd <= limitYards and nd < (dist[v] or math.huge) then
                            dist[v] = nd
                            HeapPush(heap, v, nd)
                        end
                    end
                end
            end
        end
    end

    local minTargetYards = (opts and opts.minYards) or self.MIN_QUERY_YARDS or 140
    for idx, item in ipairs(targetList) do
        local tPos = (type(item) == "table" and item.wLoc) or item
        local wT = ToWorld(tPos)
        if wT and type(wT.x) == "number" and type(wT.y) == "number" then
            local mapT = wT.uiMapID or (tPos and tPos.uiMapID)
            local instT = ResolveGraphInst(wT.instanceID or instA, mapT)
            if instT == instA and (type(mapT) ~= "number" or sIdx.zones[mapT]) then
                local straight = math.sqrt((wA.x - wT.x) ^ 2 + (wA.y - wT.y) ^ 2)
                if straight >= minTargetYards and straight <= limitYards then
                    local gVerts = self:FindNearestVertices(instA, wT.x, wT.y, self.GOAL_RADIUS, 3, mapT)
                    local best = math.huge
                    for _, gv in ipairs(gVerts) do
                        local dv = dist[gv.idx]
                        if dv then
                            local cand = dv + gv.d
                            if cand < best then
                                best = cand
                            end
                        end
                    end
                    if best < math.huge then
                        if not (mapA ~= nil and mapA == mapT and best > math.max(2400, straight * 5.5)) then
                            out[idx] = math.max(straight, best)
                        end
                    end
                end
            end
        end
    end

    return out
end
