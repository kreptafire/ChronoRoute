-- Clean-room pure Lua 5.1 ChronoNav pathfinding engine.
-- Algorithms: 16-Landmark ALT Bidirectional A* (4 baked style columns) + Tile Corridor LRU Cache
--             + NavMesh polygon A* + Oriented Simple Stupid Funnel (exact any-angle smoothing).
-- Exposes the exact API expected by ChronoRoute's TerrainPathfinder.lua.

local _, CR = ...
if type(CR) ~= "table" then
    CR = _G.ChronoRoute or {}
    _G.ChronoRoute = CR
end

local ChronoNav = CR.ChronoNav
if not ChronoNav then return end

local floor = math.floor
local sqrt = math.sqrt
local abs = math.abs
local min = math.min
local max = math.max
local huge = math.huge
local byte = string.byte

local TILE_SIZE = ChronoNav.TILE_SIZE
local WORLD_HALF = ChronoNav.WORLD_HALF
local BUCKET_N = 8
local BUCKET_SIZE = TILE_SIZE / BUCKET_N

local AREA_GROUND = ChronoNav.AREA_GROUND
local AREA_ROAD = ChronoNav.AREA_ROAD
local AREA_ROUGH = ChronoNav.AREA_ROUGH
local AREA_SHALLOW = ChronoNav.AREA_SHALLOW
local AREA_SWIM = ChronoNav.AREA_SWIM
local AREA_LIFT = ChronoNav.AREA_LIFT or 6

local STYLE_WEIGHTS = {
    [1] = { [AREA_GROUND] = 1.0, [AREA_ROAD] = 0.8, [AREA_ROUGH] = 1.8, [AREA_SHALLOW] = 1.6, [AREA_SWIM] = 9.0 },  -- balanced
    [2] = { [AREA_GROUND] = 1.3, [AREA_ROAD] = 0.5, [AREA_ROUGH] = 3.0, [AREA_SHALLOW] = 1.9, [AREA_SWIM] = 11.0 }, -- roads
    [3] = { [AREA_GROUND] = 1.0, [AREA_ROAD] = 1.0, [AREA_ROUGH] = 1.15, [AREA_SHALLOW] = 1.2, [AREA_SWIM] = 8.0 }, -- fastest
    [4] = { [AREA_GROUND] = 1.0, [AREA_ROAD] = 0.8, [AREA_ROUGH] = 1.8, [AREA_SHALLOW] = 1.0, [AREA_SWIM] = 1.0 },  -- waterWalk
}

-- Provably admissible area-weight ratio alpha against `balanced`-baked CNH1 ALT landmarks:
-- alpha[s] = min_a (w_s[a] / w_balanced[a]).
local LM_ALPHA = {
    [1] = 1.0,   -- balanced (exact!)
    [2] = 0.625, -- roads (0.5 / 0.8)
    [3] = 0.638, -- fastest (1.15 / 1.8)
    [4] = 0.0,   -- waterWalk (Euclidean lower bound only)
}

local MIN_STYLE_W = {
    [1] = 0.8,
    [2] = 0.5,
    [3] = 1.0,
    [4] = 0.8,
}

local function selectStyle(options)
    if options and options.waterWalking then return 4, STYLE_WEIGHTS[4], "s4", MIN_STYLE_W[4] end
    local s = options and options.style
    local idx, base = 1, STYLE_WEIGHTS[1]
    if s == "roads" then
        idx, base = 2, STYLE_WEIGHTS[2]
    elseif s == "fastest" then
        idx, base = 3, STYLE_WEIGHTS[3]
    end
    local pathSafety = options and options.pathSafety
    local swimFactor = options and options.swimFactor
    if type(pathSafety) == "number" then
        local t = max(0, min(1, pathSafety))
        if t <= 0.25 then
            idx = 3
        elseif t >= 0.75 then
            idx = 2
        end
        local swimW = 8.0 + 4.0 * t
        local sfKey = ""
        if type(swimFactor) == "number" and swimFactor > 1 then
            swimW = max(2.5, swimW / swimFactor)
            sfKey = ":sf" .. floor(swimFactor * 10 + 0.5)
        end
        local roadW = 1.0 - 0.55 * t
        local custom = {
            [AREA_ROAD] = roadW,
            [AREA_GROUND] = 1.0 + 0.50 * t,
            [AREA_ROUGH] = 1.05 + 2.45 * t,
            [AREA_SHALLOW] = 1.15 + 0.95 * t,
            [AREA_SWIM] = swimW,
        }
        local minW = min(roadW, custom[AREA_GROUND], custom[AREA_ROUGH], custom[AREA_SHALLOW], swimW)
        return idx, custom, "ps" .. floor(t * 100 + 0.5) .. sfKey, minW
    end
    if type(swimFactor) == "number" and swimFactor > 1 then
        local custom = {}
        local minW = huge
        for k, v in pairs(base) do
            custom[k] = v
            if v < minW then minW = v end
        end
        custom[AREA_SWIM] = max(2.5, base[AREA_SWIM] / swimFactor)
        if custom[AREA_SWIM] < minW then minW = custom[AREA_SWIM] end
        return idx, custom, "s" .. idx .. ":sf" .. floor(swimFactor * 10 + 0.5), minW
    end
    return idx, base, "s" .. idx, MIN_STYLE_W[idx]
end

-- Fast binary min-heap (parallel arrays for minimal GC pressure in Lua 5.1)
local function newHeap()
    return { k = {}, v = {}, n = 0 }
end

local function heapPush(h, key, val)
    local n = h.n + 1
    h.n = n
    local hk, hv = h.k, h.v
    hk[n] = key
    hv[n] = val
    while n > 1 do
        local p = floor(n * 0.5)
        if hk[p] <= hk[n] then break end
        hk[p], hk[n] = hk[n], hk[p]
        hv[p], hv[n] = hv[n], hv[p]
        n = p
    end
end

local function heapPop(h)
    local n = h.n
    if n == 0 then return nil, nil end
    local hk, hv = h.k, h.v
    local tk, tv = hk[1], hv[1]
    if n == 1 then
        h.n = 0
        return tk, tv
    end
    local lk, lv = hk[n], hv[n]
    n = n - 1
    h.n = n
    hk[1] = lk
    hv[1] = lv
    local i = 1
    while true do
        local l = i + i
        if l > n then break end
        local r = l + 1
        local s = l
        if r <= n and hk[r] < hk[l] then s = r end
        if lk <= hk[s] then break end
        hk[i], hk[s] = hk[s], hk[i]
        hv[i], hv[s] = hv[s], hv[i]
        i = s
    end
    return tk, tv
end

-- Point-in-polygon 2D test using flattened tile arrays
local function pointInPoly2D(tile, pi, x, y)
    local st = tile.pStart[pi]
    local k = tile.pCount[pi]
    local vx, vy, pv = tile.vx, tile.vy, tile.pVerts
    local inside = false
    local j = st + k - 1
    for i = st, st + k - 1 do
        local vi = pv[i]
        local vj = pv[j]
        local xi, yi = vx[vi], vy[vi]
        local xj, yj = vx[vj], vy[vj]
        if (yi > y) ~= (yj > y) then
            local denom = yj - yi
            if denom == 0 then denom = 1e-12 end
            if x < (xj - xi) * (y - yi) / denom + xi then
                inside = not inside
            end
        end
        j = i
    end
    return inside
end

-- Interpolate Z inside polygon plane (falls back to centroid Z)
local function interpPolyZ(tile, pi, x, y)
    local st = tile.pStart[pi]
    local pv = tile.pVerts
    local vx, vy, vz = tile.vx, tile.vy, tile.vz
    local v0, v1, v2 = pv[st], pv[st + 1], pv[st + 2]
    local ax, ay, az = vx[v0], vy[v0], vz[v0]
    local ux, uy, uz = vx[v1] - ax, vy[v1] - ay, vz[v1] - az
    local wx, wy, wz = vx[v2] - ax, vy[v2] - ay, vz[v2] - az
    local nx = uy * wz - uz * wy
    local ny = uz * wx - ux * wz
    local nz = ux * wy - uy * wx
    if abs(nz) > 1e-4 then
        return az - (nx * (x - ax) + ny * (y - ay)) / nz
    end
    return tile.cz[pi]
end

-- Lazy connected-component caches (zero cost on normal queries)
local function ensureHierComps(hier)
    if not hier then return nil end
    if hier._pComp then return hier._pComp end
    local nP = hier.nP
    local eStart, eEnd = hier.eStart, hier.eEnd
    local raw = hier.raw
    local eToB0, eToB1, eToB2, eToB3 = hier.eToB0, hier.eToB1, hier.eToB2, hier.eToB3
    local pComp = {}
    local pCompSize = {}
    local mainCompId, mainSize = 0, -1
    local cid = 0
    for pid = 1, nP do
        if not pComp[pid] then
            cid = cid + 1
            pComp[pid] = cid
            local q = { pid }
            local qi, qn = 1, 1
            while qi <= qn do
                local u = q[qi]
                qi = qi + 1
                for ei = eStart[u], eEnd[u] do
                    local off = ei - 1
                    local zz = byte(raw, eToB0 + off)
                        + byte(raw, eToB1 + off) * 256
                        + byte(raw, eToB2 + off) * 65536
                        + byte(raw, eToB3 + off) * 16777216
                    local v = u + ((zz % 2 == 0) and (zz * 0.5) or (-(zz + 1) * 0.5))
                    if not pComp[v] then
                        pComp[v] = cid
                        qn = qn + 1
                        q[qn] = v
                    end
                end
            end
            pCompSize[cid] = qn
            if qn > mainSize then
                mainSize = qn
                mainCompId = cid
            end
        end
    end
    hier._pComp = pComp
    hier._pCompSize = pCompSize
    hier._mainCompId = mainCompId
    return pComp
end

local function ensureTileComps(tile, hier)
    if not tile then return nil end
    local compId = tile._compId
    local compSize = tile._compSize
    if not compId then
        local np = tile.np
        local pStart, pCount, pNbrs = tile.pStart, tile.pCount, tile.pNbrs
        compId = {}
        compSize = {}
        local cid = 0
        for pi = 1, np do
            if not compId[pi] then
                cid = cid + 1
                compId[pi] = cid
                local q = { pi }
                local qi, qn = 1, 1
                while qi <= qn do
                    local u = q[qi]
                    qi = qi + 1
                    local st, k = pStart[u], pCount[u]
                    for j = 0, k - 1 do
                        local v = pNbrs[st + j]
                        if v > 0 and not compId[v] then
                            compId[v] = cid
                            qn = qn + 1
                            q[qn] = v
                        end
                    end
                end
                compSize[cid] = qn
            end
        end
        tile._compId = compId
        tile._compSize = compSize
    end
    if hier and tile._compMainHier ~= hier then
        local pComp = ensureHierComps(hier)
        local mainCompId = hier._mainCompId
        local compPortals = {}
        local compMain = {}
        local portals = hier.tilePortals[tile.key]
        if portals then
            local pPoly = hier.pPoly
            for i = 1, #portals do
                local pid = portals[i]
                local poly = pPoly[pid]
                local cid = poly and compId[poly]
                if cid then
                    compPortals[cid] = (compPortals[cid] or 0) + 1
                    if pComp and pComp[pid] == mainCompId then
                        compMain[cid] = true
                    end
                end
            end
        end
        tile._compPortals = compPortals
        tile._compMain = compMain
        tile._compMainHier = hier
    end
    return compId
end

local function findNearestPoly(tile, x, y, z, maxZDist, hier)
    if not tile or tile.np == 0 then return nil end
    local buckets = ChronoNav.EnsureBuckets(tile)
    local bx = max(0, min(BUCKET_N - 1, floor((x - tile.xMin) / BUCKET_SIZE)))
    local by = max(0, min(BUCKET_N - 1, floor((y - tile.yMin) / BUCKET_SIZE)))
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local best, bestScore = nil, huge
    local maxZ = maxZDist or 12
    local cands = (not z) and {} or nil
    local closeCount = 0

    local function scanRadius(r)
        for dx = -r, r do
            local ix = bx + dx
            if ix >= 0 and ix < BUCKET_N then
                local rowBase = ix * BUCKET_N
                for dy = -r, r do
                    local iy = by + dy
                    if iy >= 0 and iy < BUCKET_N and (r == 0 or abs(dx) == r or abs(dy) == r) then
                        local list = buckets[rowBase + iy]
                        if list then
                            for i = 1, #list do
                                local pi = list[i]
                                local pz = cz[pi]
                                local dz = z and abs(pz - z) or 0
                                if not z or dz <= maxZ then
                                    local inside = pointInPoly2D(tile, pi, x, y)
                                    local ddx = cx[pi] - x
                                    local ddy = cy[pi] - y
                                    local dxy = sqrt(ddx * ddx + ddy * ddy)
                                    local score = (inside and 0 or (dxy + 2.0)) + dz * 0.5
                                    if cands then
                                        if inside or dxy <= 3.0 then
                                            closeCount = closeCount + 1
                                        end
                                        cands[#cands + 1] = pi
                                        cands[#cands + 1] = score
                                    end
                                    if score < bestScore then
                                        bestScore = score
                                        best = pi
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    scanRadius(0)
    if not best then scanRadius(1) end
    if not best then scanRadius(2) end
    -- When Z is unknown and multiple polygons overlap vertically, prefer main/portal-connected ground
    if cands and closeCount > 1 then
        ensureTileComps(tile, hier)
        local compId = tile._compId
        local compSize = tile._compSize
        local compPortals = tile._compPortals
        local compMain = tile._compMain
        best, bestScore = nil, huge
        for i = 1, #cands, 2 do
            local pi = cands[i]
            local score = cands[i + 1]
            local cid = compId[pi]
            if cid then
                if compMain and compMain[cid] then
                    score = score - 1000
                elseif compPortals and (compPortals[cid] or 0) > 0 then
                    score = score - 500
                end
                score = score - min(50, (compSize[cid] or 0) * 0.01)
            end
            if score < bestScore then
                bestScore = score
                best = pi
            end
        end
    end
    -- Retry without Z cap if target Z was slightly off-mesh (e.g. elevated NPC or unknown Z)
    if not best and z then
        return findNearestPoly(tile, x, y, nil, nil, hier)
    end
    return best
end

local function findConnectedPolyNear(tile, x, y, z, maxDist, acceptFn)
    if not tile or tile.np == 0 then return nil, huge, false end
    local buckets = ChronoNav.EnsureBuckets(tile)
    local bx = max(0, min(BUCKET_N - 1, floor((x - tile.xMin) / BUCKET_SIZE)))
    local by = max(0, min(BUCKET_N - 1, floor((y - tile.yMin) / BUCKET_SIZE)))
    local maxR = max(1, min(BUCKET_N - 1, floor(maxDist / BUCKET_SIZE) + 1))
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local best, bestScore, bestDxy, bestInside = nil, huge, huge, false
    for dx = -maxR, maxR do
        local ix = bx + dx
        if ix >= 0 and ix < BUCKET_N then
            local rowBase = ix * BUCKET_N
            for dy = -maxR, maxR do
                local iy = by + dy
                if iy >= 0 and iy < BUCKET_N then
                    local list = buckets[rowBase + iy]
                    if list then
                        for i = 1, #list do
                            local pi = list[i]
                            if not acceptFn or acceptFn(pi) then
                                local inside = pointInPoly2D(tile, pi, x, y)
                                local ddx = cx[pi] - x
                                local ddy = cy[pi] - y
                                local dxy = sqrt(ddx * ddx + ddy * ddy)
                                if inside or dxy <= maxDist then
                                    local dz = z and abs(cz[pi] - z) or 0
                                    local score = (inside and 0 or (dxy + 2.0)) + dz * 0.15
                                    if score < bestScore then
                                        bestScore = score
                                        best = pi
                                        bestDxy = dxy
                                        bestInside = inside
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return best, bestDxy, bestInside
end

-- Signed 2D triangle area (> 0 when C is strictly left of A -> B)
local function triArea2(ax, ay, bx, by, cx, cy)
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
end

-- Oriented shared portal edge between adjacent polygons A -> B (left strictly LEFT of centerA -> edgeMid)
local function getSharedPortal(tile, polyA, polyB)
    local st = tile.pStart[polyA]
    local k = tile.pCount[polyA]
    local pVerts, pNbrs = tile.pVerts, tile.pNbrs
    local vx, vy, vz = tile.vx, tile.vy, tile.vz
    for j = 0, k - 1 do
        if pNbrs[st + j] == polyB then
            local a = pVerts[st + j]
            local b = pVerts[st + ((j + 1) % k)]
            local ax, ay, az = vx[a], vy[a], vz[a]
            local bx, by, bz = vx[b], vy[b], vz[b]
            local mx, my = (ax + bx) * 0.5, (ay + by) * 0.5
            if triArea2(tile.cx[polyA], tile.cy[polyA], mx, my, ax, ay) >= 0 then
                return ax, ay, az, bx, by, bz
            end
            return bx, by, bz, ax, ay, az
        end
    end
    local px, py, pz = tile.cx[polyB], tile.cy[polyB], tile.cz[polyB]
    return px, py, pz, px, py, pz
end

-- Loop-safe Simple Stupid Funnel (Mikko Mononen)
local function funnelSmooth(tile, polyPath, sx, sy, sz, gx, gy, gz)
    local out = { { x = sx, y = sy, z = sz, mode = "walk" } }
    local nPolys = #polyPath
    if nPolys <= 1 then
        if sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy)) > 0.1 then
            out[2] = { x = gx, y = gy, z = gz, mode = "walk" }
        end
        return out
    end

    local plx, ply, plz, prx, pry, prz = {}, {}, {}, {}, {}, {}
    local pn = 1
    plx[1], ply[1], plz[1], prx[1], pry[1], prz[1] = sx, sy, sz, sx, sy, sz
    for i = 1, nPolys - 1 do
        pn = pn + 1
        local lx, ly, lz, rx, ry, rz = getSharedPortal(tile, polyPath[i], polyPath[i + 1])
        plx[pn], ply[pn], plz[pn] = lx, ly, lz
        prx[pn], pry[pn], prz[pn] = rx, ry, rz
    end
    pn = pn + 1
    plx[pn], ply[pn], plz[pn], prx[pn], pry[pn], prz[pn] = gx, gy, gz, gx, gy, gz

    local ax, ay, az, aIdx = sx, sy, sz, 1
    local lx, ly, lz, lIdx = sx, sy, sz, 1
    local rx, ry, rz, rIdx = sx, sy, sz, 1
    local maxSteps = pn * 8 + 32
    local steps = 0
    local i = 2
    while i <= pn and steps < maxSteps do
        steps = steps + 1
        local crx, cry, crz = prx[i], pry[i], prz[i]
        local clx, cly, clz = plx[i], ply[i], plz[i]
        local jumped = false

        if triArea2(ax, ay, rx, ry, crx, cry) >= 0 then
            if (ax == rx and ay == ry) or triArea2(ax, ay, lx, ly, crx, cry) < 0 then
                rx, ry, rz, rIdx = crx, cry, crz, i
            else
                out[#out + 1] = { x = lx, y = ly, z = lz, mode = "walk" }
                if lIdx <= aIdx then break end
                ax, ay, az, aIdx = lx, ly, lz, lIdx
                lx, ly, lz, lIdx = ax, ay, az, aIdx
                rx, ry, rz, rIdx = ax, ay, az, aIdx
                i = aIdx + 1
                jumped = true
            end
        end

        if not jumped and triArea2(ax, ay, lx, ly, clx, cly) <= 0 then
            if (ax == lx and ay == ly) or triArea2(ax, ay, rx, ry, clx, cly) > 0 then
                lx, ly, lz, lIdx = clx, cly, clz, i
            else
                out[#out + 1] = { x = rx, y = ry, z = rz, mode = "walk" }
                if rIdx <= aIdx then break end
                ax, ay, az, aIdx = rx, ry, rz, rIdx
                lx, ly, lz, lIdx = ax, ay, az, aIdx
                rx, ry, rz, rIdx = ax, ay, az, aIdx
                i = aIdx + 1
                jumped = true
            end
        end

        if not jumped then i = i + 1 end
    end

    local last = out[#out]
    if sqrt((last.x - gx) * (last.x - gx) + (last.y - gy) * (last.y - gy)) > 0.1 then
        out[#out + 1] = { x = gx, y = gy, z = gz, mode = "walk" }
    end
    return out
end

-- Stamped zero-GC scratch arrays for localAStar
local _laSeen, _laClosed, _laG, _laPar, _laHK, _laHV = {}, {}, {}, {}, {}, {}
local _laStamp = 0

-- Local polygon A* inside one ADT tile (zero-GC stamped scratch + inlined heap + tight minW heuristic)
local function localAStar(tile, srcPoly, dstPoly, weights, minW, work)
    if srcPoly == dstPoly then
        return { srcPoly }, 0, 1
    end
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local pStart, pCount, pNbrs, pArea = tile.pStart, tile.pCount, tile.pNbrs, tile.pArea
    local gx, gy = cx[dstPoly], cy[dstPoly]
    local hScale = minW or 0.5

    _laStamp = _laStamp + 1
    local stamp = _laStamp
    local seen, closed, gScore, parent, hk, hv = _laSeen, _laClosed, _laG, _laPar, _laHK, _laHV

    seen[srcPoly] = stamp
    gScore[srcPoly] = 0
    parent[srcPoly] = nil
    local ddx, ddy = cx[srcPoly] - gx, cy[srcPoly] - gy
    local hn = 1
    hk[1] = sqrt(ddx * ddx + ddy * ddy) * hScale
    hv[1] = srcPoly
    local exp = 0

    while hn > 0 do
        local u = hv[1]
        if hn == 1 then
            hn = 0
        else
            local lk, lv = hk[hn], hv[hn]
            hn = hn - 1
            hk[1] = lk
            hv[1] = lv
            local i = 1
            while true do
                local l = i + i
                if l > hn then break end
                local r = l + 1
                local s = (r <= hn and hk[r] < hk[l]) and r or l
                if lk <= hk[s] then break end
                hk[i], hk[s] = hk[s], hk[i]
                hv[i], hv[s] = hv[s], hv[i]
                i = s
            end
        end

        if closed[u] ~= stamp then
            closed[u] = stamp
            exp = exp + 1
            if work and exp % 64 == 0 then work() end
            if u == dstPoly then
                local rev = {}
                local cur = u
                while cur do
                    rev[#rev + 1] = cur
                    cur = parent[cur]
                end
                local path = {}
                for i = #rev, 1, -1 do path[#path + 1] = rev[i] end
                return path, gScore[u], exp
            end
            local gu = gScore[u]
            local ux, uy, uz = cx[u], cy[u], cz[u]
            local wu = weights[pArea[u]] or 1.0
            local st = pStart[u]
            local k = pCount[u]
            for j = 0, k - 1 do
                local v = pNbrs[st + j]
                if v > 0 and closed[v] ~= stamp then
                    local wv = weights[pArea[v]] or 1.0
                    local sx, sy, sz = cx[v] - ux, cy[v] - uy, (cz[v] - uz) * 0.5
                    local nd = gu + sqrt(sx * sx + sy * sy + sz * sz) * (wu + wv) * 0.5
                    if seen[v] ~= stamp or nd < gScore[v] then
                        seen[v] = stamp
                        gScore[v] = nd
                        parent[v] = u
                        local hx, hy = cx[v] - gx, cy[v] - gy
                        local fk = nd + sqrt(hx * hx + hy * hy) * hScale
                        hn = hn + 1
                        local n = hn
                        hk[n] = fk
                        hv[n] = v
                        while n > 1 do
                            local p = floor(n * 0.5)
                            if hk[p] <= fk then break end
                            hk[n] = hk[p]
                            hv[n] = hv[p]
                            n = p
                        end
                        hk[n] = fk
                        hv[n] = v
                    end
                end
            end
        end
    end
    return nil, huge, exp
end

-- Stamped zero-GC scratch arrays + LRU cache for endpoint-to-portal Dijkstra
local _epSeen, _epClosed, _epDist, _epHK, _epHV = {}, {}, {}, {}, {}
local _epStamp = 0
local MAX_EP_CACHE = 32
local epCache = {}
local epOrder = {}
local epSerial = 0

local function getTilePortalPolyIndex(hier, tk, portalList)
    local cache = hier._tileByPoly
    if not cache then
        cache = {}
        hier._tileByPoly = cache
    end
    local entry = cache[tk]
    if entry then return entry.byPoly, entry.nUnique end
    local byPoly = {}
    local nUnique = 0
    local pPoly = hier.pPoly
    for i = 1, #portalList do
        local pid = portalList[i]
        local p = pPoly[pid]
        local arr = byPoly[p]
        if not arr then
            byPoly[p] = { pid }
            nUnique = nUnique + 1
        else
            arr[#arr + 1] = pid
        end
    end
    cache[tk] = { byPoly = byPoly, nUnique = nUnique }
    return byPoly, nUnique
end

-- Single-source Dijkstra connecting an endpoint poly (using real world coords) to ALL reachable portals in that tile
local function connectEndpointToPortals(world, tile, srcPoly, sx, sy, sz, weights, weightsKey, portalList, hier, work)
    local ek = world .. ":" .. tile.key .. ":" .. srcPoly .. ":" .. weightsKey
    local hit = epCache[ek]
    if hit then
        local dx, dy = sx - hit.sx, sy - hit.sy
        if dx * dx + dy * dy <= 16 then
            epSerial = epSerial + 1
            hit._stamp = epSerial
            return hit.out, 0
        end
    end

    hier = hier or ChronoNav._activeHier
    local byPoly, nUnique = getTilePortalPolyIndex(hier, tile.key, portalList)
    local hpx, hpy, hpz = hier.px, hier.py, hier.pz

    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local pStart, pCount, pNbrs, pArea = tile.pStart, tile.pCount, tile.pNbrs, tile.pArea

    _epStamp = _epStamp + 1
    local stamp = _epStamp
    local seen, closed, dist, hk, hv = _epSeen, _epClosed, _epDist, _epHK, _epHV
    seen[srcPoly] = stamp
    dist[srcPoly] = 0
    local hn = 1
    hk[1] = 0
    hv[1] = srcPoly

    local out = {}
    local exp = 0
    local foundPolys = 0

    while hn > 0 do
        local d = hk[1]
        local u = hv[1]
        if hn == 1 then
            hn = 0
        else
            local lk, lv = hk[hn], hv[hn]
            hn = hn - 1
            hk[1] = lk
            hv[1] = lv
            local i = 1
            while true do
                local l = i + i
                if l > hn then break end
                local r = l + 1
                local s = (r <= hn and hk[r] < hk[l]) and r or l
                if lk <= hk[s] then break end
                hk[i], hk[s] = hk[s], hk[i]
                hv[i], hv[s] = hv[s], hv[i]
                i = s
            end
        end

        if closed[u] ~= stamp then
            closed[u] = stamp
            exp = exp + 1
            if work and exp % 64 == 0 then work() end
            local ux, uy, uz
            if u == srcPoly then
                ux, uy, uz = sx, sy, sz
            else
                ux, uy, uz = cx[u], cy[u], cz[u]
            end
            local wu = weights[pArea[u]] or 1.0
            local pids = byPoly[u]
            if pids then
                for i = 1, #pids do
                    local pid = pids[i]
                    local pdx = hpx[pid] - ux
                    local pdy = hpy[pid] - uy
                    local pdz = (hpz[pid] - uz) * 0.5
                    out[pid] = d + sqrt(pdx * pdx + pdy * pdy + pdz * pdz) * wu
                end
                foundPolys = foundPolys + 1
                if foundPolys >= nUnique then break end
            end
            local st = pStart[u]
            local k = pCount[u]
            for j = 0, k - 1 do
                local v = pNbrs[st + j]
                if v > 0 and closed[v] ~= stamp then
                    local wv = weights[pArea[v]] or 1.0
                    local sdx, sdy, sdz = cx[v] - ux, cy[v] - uy, (cz[v] - uz) * 0.5
                    local nd = d + sqrt(sdx * sdx + sdy * sdy + sdz * sdz) * (wu + wv) * 0.5
                    if seen[v] ~= stamp or nd < dist[v] then
                        seen[v] = stamp
                        dist[v] = nd
                        hn = hn + 1
                        local n = hn
                        while n > 1 do
                            local p = floor(n * 0.5)
                            if hk[p] <= nd then break end
                            hk[n] = hk[p]
                            hv[n] = hv[p]
                            n = p
                        end
                        hk[n] = nd
                        hv[n] = v
                    end
                end
            end
        end
    end

    epSerial = epSerial + 1
    if hit then
        hit.sx, hit.sy, hit.out, hit._stamp = sx, sy, out, epSerial
    else
        epCache[ek] = { sx = sx, sy = sy, out = out, _stamp = epSerial }
        epOrder[#epOrder + 1] = ek
        if #epOrder > MAX_EP_CACHE then
            local oldestIdx, oldestStamp = 1, huge
            for i = 1, #epOrder do
                local k = epOrder[i]
                local c = epCache[k]
                if c and c._stamp < oldestStamp then
                    oldestStamp = c._stamp
                    oldestIdx = i
                end
            end
            local oldK = table.remove(epOrder, oldestIdx)
            if oldK then epCache[oldK] = nil end
        end
    end
    return out, exp
end

-- 16-Landmark ALT lower-bound heuristic reading directly from CNH1 raw byte slices
local function altHeuristic(hier, u, v)
    local dx = hier.px[u] - hier.px[v]
    local dy = hier.py[u] - hier.py[v]
    local best = sqrt(dx * dx + dy * dy) * 0.5
    local nLM = hier.nLM
    if nLM > 0 and hier.lmLo then
        local raw = hier.raw
        local lmLo, lmHi, nP = hier.lmLo, hier.lmHi, hier.nP
        for l = 0, nLM - 1 do
            local base = l * nP
            local du = byte(raw, lmLo + base + u - 1) + byte(raw, lmHi + base + u - 1) * 256
            local dv = byte(raw, lmLo + base + v - 1) + byte(raw, lmHi + base + v - 1) * 256
            if du < 65535 and dv < 65535 then
                local diff = du - dv
                if diff < 0 then diff = -diff end
                if diff > best then best = diff end
            end
        end
    end
    return best
end

-- Tile Corridor LRU cache (O(1) reuse during movement / re-routing)
local MAX_CORRIDORS = 256
local corridorCache = {}
local corridorOrder = {}
local corridorSerial = 0

local function getRefinedLeg(mapId, tile, pA, pB, weightsKey, weights, minW, ptA, ptB, work)
    local ck = mapId .. ":" .. tile.key .. ":" .. pA .. ":" .. pB .. ":" .. weightsKey
    local hit = corridorCache[ck]
    if hit then
        corridorSerial = corridorSerial + 1
        hit._stamp = corridorSerial
        return hit.pts, hit.exp, true
    end
    local polyPath, _, exp = localAStar(tile, pA, pB, weights, minW, work)
    if not polyPath then return nil, exp, false end
    local pts = funnelSmooth(tile, polyPath, ptA.x, ptA.y, ptA.z, ptB.x, ptB.y, ptB.z)
    corridorSerial = corridorSerial + 1
    corridorCache[ck] = { pts = pts, exp = exp, _stamp = corridorSerial }
    corridorOrder[#corridorOrder + 1] = ck
    if #corridorOrder > MAX_CORRIDORS then
        local oldestIdx, oldestStamp = 1, huge
        for i = 1, #corridorOrder do
            local k = corridorOrder[i]
            local c = corridorCache[k]
            if c and c._stamp < oldestStamp then
                oldestStamp = c._stamp
                oldestIdx = i
            end
        end
        local oldK = table.remove(corridorOrder, oldestIdx)
        if oldK then corridorCache[oldK] = nil end
    end
    return pts, exp, false
end

-- Clean-room Forever lift metadata (matches OFF_MESH_LINKS baked into CNH1 hierarchies)
ChronoNav.Lifts = {
    [0] = {
        { name = "Undercity Courtyard -> Lower Ring", from = { x = 1866.2, y = 272.4, z = 61.9 }, to = { x = 1649.3, y = 243.8, z = -61.8 }, seconds = 18 },
        { name = "Undercity Lift Lobby -> Lower Ring", from = { x = 1627.8, y = 234.4, z = 63.4 }, to = { x = 1649.3, y = 243.8, z = -61.8 }, seconds = 18 },
    },
    [1] = {
        { name = "Thunder Bluff East Lift", from = { x = -980.8, y = -175.8, z = 32.3 }, to = { x = -1025.9, y = -199.3, z = 159.2 }, seconds = 20 },
        { name = "Thunder Bluff South Lift", from = { x = -1360.0, y = 1.1, z = 47.1 }, to = { x = -1239.3, y = 28.7, z = 128.5 }, seconds = 20 },
        { name = "Thousand Needles Great Lift", from = { x = -4643.8, y = -1835.1, z = 85.7 }, to = { x = -4669.7, y = -1817.9, z = -44.3 }, seconds = 22 },
    },
}

-- ---------- Public Engine Interface (matches TerrainPathfinder.lua expectations) ----------
function ChronoNav.HasMap(world)
    return ChronoNav.HasMapData(world)
end

function ChronoNav.Height(world, point, previous, work)
    if type(point) ~= "table" or not point.x or not point.y then return nil end
    local tx, ty = ChronoNav.WorldToTile(point.x, point.y)
    local tile = ChronoNav.GetTile(world, tx, ty, work)
    if not tile then return nil end
    local prefZ = (previous and previous.z) or point.z
    local hier = nil
    if prefZ == nil then
        if ChronoNav._activeHier and ChronoNav._activeHier.mapId == world then
            hier = ChronoNav._activeHier
        elseif ChronoNav.HasMapData(world) then
            hier = ChronoNav.GetHierarchy(world, work)
        end
    end
    local pi = findNearestPoly(tile, point.x, point.y, prefZ, prefZ and 6.0 or nil, hier)
    if not pi then return nil end
    return interpPolyZ(tile, pi, point.x, point.y)
end

function ChronoNav.Sight(world, from, to, options, work)
    if not from or not to then return false end
    local dist = sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
    if dist < 2 then return true, "walk" end
    local steps = max(2, floor(dist / 3))
    local prev = from
    for i = 1, steps do
        if work and i % 16 == 0 then work() end
        local t = i / steps
        local px = from.x + (to.x - from.x) * t
        local py = from.y + (to.y - from.y) * t
        local h = ChronoNav.Height(world, { x = px, y = py }, prev, work)
        if not h then return false end
        if prev.z and abs(h - prev.z) > 2.5 then return false end
        prev = { x = px, y = py, z = h }
    end
    return true, "walk"
end

-- Stamped zero-GC scratch arrays for Top-8 Dynamic Active-Landmark Unidirectional ALT
-- (Outperforms bidirectional on multi-goal portal tiles: 1.5x-2x fewer expansions & 1 heap/1 hCache!)
local _aSeen, _aClosed, _aG, _aPar, _aHK, _aHV, _aH, _aHSt = {}, {}, {}, {}, {}, {}, {}, {}
local _aStamp = 0
local MAX_ACTIVE_LMS = 8

local function runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work)
    local raw = hier.raw
    local nP = hier.nP
    local nLM = hier.nLM
    local lmLo, lmHi = hier.lmLo, hier.lmHi
    local hpx, hpy = hier.px, hier.py
    local alpha = LM_ALPHA[styleIdx] or 0.0
    local minW = MIN_STYLE_W[styleIdx] or 0.5

    local activeLMsG, gPlus, gMinus, nActiveG = {}, {}, {}, 0
    if alpha > 0 and nLM > 0 and lmLo then
        local goalIds, startIds = {}, {}
        for gid in pairs(gCosts) do goalIds[#goalIds + 1] = gid end
        for sid in pairs(sCosts) do startIds[#startIds + 1] = sid end
        local nGoals = #goalIds
        local nStarts = #startIds
        local cands = {}
        local nCands = 0
        for l = 0, nLM - 1 do
            local base = l * nP
            local pMinG, mMinG, gotG = huge, huge, false
            for i = 1, nGoals do
                local gid = goalIds[i]
                local rawG = byte(raw, lmLo + base + gid - 1) + byte(raw, lmHi + base + gid - 1) * 256
                if rawG < 65535 then
                    local dg = rawG * 2
                    local dLo = (rawG > 0) and ((dg - 2) * alpha) or 0
                    local dHi = (dg + 2) * alpha
                    local cg = gCosts[gid]
                    local vp = cg - dHi
                    local vm = cg + dLo
                    if vp < pMinG then pMinG = vp end
                    if vm < mMinG then mMinG = vm end
                    gotG = true
                end
            end
            if gotG then
                local score = 0
                for i = 1, nStarts do
                    local sid = startIds[i]
                    local rawS = byte(raw, lmLo + base + sid - 1) + byte(raw, lmHi + base + sid - 1) * 256
                    if rawS < 65535 then
                        local ds = rawS * 2
                        local dLo = (rawS > 0) and ((ds - 2) * alpha) or 0
                        local dHi = (ds + 2) * alpha
                        local v1 = dLo + pMinG
                        local v2 = mMinG - dHi
                        local b = (v1 > v2) and v1 or v2
                        if b > score then score = b end
                    end
                end
                nCands = nCands + 1
                cands[nCands] = { base = base, pMin = pMinG, mMin = mMinG, score = score }
            end
        end
        if nCands > MAX_ACTIVE_LMS then
            table.sort(cands, function(a, b) return a.score > b.score end)
            nCands = MAX_ACTIVE_LMS
        end
        for i = 1, nCands do
            local c = cands[i]
            nActiveG = nActiveG + 1
            activeLMsG[nActiveG] = c.base
            gPlus[nActiveG] = c.pMin
            gMinus[nActiveG] = c.mMin
        end
    end

    _aStamp = _aStamp + 1
    local stamp = _aStamp
    local seen, closed, gScore, parent, hk, hv, hVal, hSt = _aSeen, _aClosed, _aG, _aPar, _aHK, _aHV, _aH, _aHSt

    local function hGoal(u)
        if hSt[u] == stamp then return hVal[u] end
        local dx = hpx[u] - gx
        local dy = hpy[u] - gy
        local best = sqrt(dx * dx + dy * dy) * minW
        for k = 1, nActiveG do
            local idx = activeLMsG[k] + u - 1
            local rawU = byte(raw, lmLo + idx) + byte(raw, lmHi + idx) * 256
            if rawU < 65535 then
                local du = rawU * 2
                local dLo = (rawU > 0) and ((du - 2) * alpha) or 0
                local dHi = (du + 2) * alpha
                local v1 = dLo + gPlus[k]
                if v1 > best then best = v1 end
                local v2 = gMinus[k] - dHi
                if v2 > best then best = v2 end
            end
        end
        hSt[u] = stamp
        hVal[u] = best
        return best
    end

    local hn = 0
    local bestEnd, bestCost = nil, huge
    for spid, sc in pairs(sCosts) do
        seen[spid] = stamp
        gScore[spid] = sc
        parent[spid] = nil
        local gc = gCosts[spid]
        if gc and sc + gc < bestCost then
            bestCost = sc + gc
            bestEnd = spid
        end
        local fk = sc + hGoal(spid)
        if fk < bestCost then
            hn = hn + 1
            local n = hn
            while n > 1 do
                local p = floor(n * 0.5)
                if hk[p] <= fk then break end
                hk[n] = hk[p]
                hv[n] = hv[p]
                n = p
            end
            hk[n] = fk
            hv[n] = spid
        end
    end

    local eStart, eEnd = hier.eStart, hier.eEnd
    local eToB0, eToB1, eToB2, eToB3 = hier.eToB0, hier.eToB1, hier.eToB2, hier.eToB3
    local eWLoS, eWHiS = hier.eWLo[styleIdx], hier.eWHi[styleIdx]
    local portalExp = 0

    while hn > 0 do
        local topF = hk[1]
        if topF >= bestCost then break end
        local u = hv[1]
        if hn == 1 then
            hn = 0
        else
            local lk, lv = hk[hn], hv[hn]
            hn = hn - 1
            hk[1] = lk
            hv[1] = lv
            local i = 1
            while true do
                local l = i + i
                if l > hn then break end
                local r = l + 1
                local s = (r <= hn and hk[r] < hk[l]) and r or l
                if lk <= hk[s] then break end
                hk[i], hk[s] = hk[s], hk[i]
                hv[i], hv[s] = hv[s], hv[i]
                i = s
            end
        end

        if closed[u] ~= stamp then
            closed[u] = stamp
            portalExp = portalExp + 1
            if work and portalExp % 32 == 0 then work() end
            local gu = gScore[u]
            local gc = gCosts[u]
            if gc and gu + gc < bestCost then
                bestCost = gu + gc
                bestEnd = u
            end
            for ei = eStart[u], eEnd[u] do
                local off = ei - 1
                local zz = byte(raw, eToB0 + off)
                    + byte(raw, eToB1 + off) * 256
                    + byte(raw, eToB2 + off) * 65536
                    + byte(raw, eToB3 + off) * 16777216
                local v = u + ((zz % 2 == 0) and (zz * 0.5) or (-(zz + 1) * 0.5))
                if closed[v] ~= stamp then
                    local w = (byte(raw, eWLoS + off) + byte(raw, eWHiS + off) * 256) * 0.5
                    local nd = gu + w
                    if seen[v] ~= stamp or nd < gScore[v] then
                        seen[v] = stamp
                        gScore[v] = nd
                        parent[v] = u
                        local fk = nd + hGoal(v)
                        if fk < bestCost then
                            hn = hn + 1
                            local n = hn
                            while n > 1 do
                                local p = floor(n * 0.5)
                                if hk[p] <= fk then break end
                                hk[n] = hk[p]
                                hv[n] = hv[p]
                                n = p
                            end
                            hk[n] = fk
                            hv[n] = v
                        end
                    end
                end
            end
        end
    end

    if not bestEnd then return nil, huge, portalExp end
    local rev = {}
    local cur = bestEnd
    while cur do
        rev[#rev + 1] = cur
        cur = parent[cur]
    end
    local chain = {}
    for i = #rev, 1, -1 do chain[#chain + 1] = rev[i] end
    return chain, bestCost, portalExp
end

-- Portal Chain LRU cache (turns repeat / micro-movement cross-continent queries into O(1) lookups!)
local MAX_CHAIN_CACHE = 64
local chainCache = {}
local chainOrder = {}
local chainSerial = 0

local function hasLiftPortal(hier, tk)
    if not hier then return false end
    local list = hier.tilePortals[tk]
    if not list then return false end
    local pArea = hier.pArea
    for i = 1, #list do
        if pArea[list[i]] == AREA_LIFT then return true end
    end
    return false
end

local function hasMainCompPortal(costs, hier)
    if not costs or not hier then return false end
    local pComp = hier._pComp
    local mainCompId = hier._mainCompId
    if not pComp then return false end
    for pid in pairs(costs) do
        if pComp[pid] == mainCompId then return true end
    end
    return false
end

local function snapEndpointToMainComp(world, tile, tk, tx, ty, x, y, z, hier, maxDist, work)
    local bestTile, bestTk, bestPoly, bestDxy, bestInside = nil, nil, nil, huge, false
    local function tryTile(candTile, candTk)
        if not candTile then return end
        ensureTileComps(candTile, hier)
        local compMain = candTile._compMain
        if not compMain then return end
        local compId = candTile._compId
        local pi, dxy, inside = findConnectedPolyNear(candTile, x, y, z, maxDist, function(p)
            local cid = compId[p]
            return cid and compMain[cid] == true
        end)
        if pi then
            local better = false
            if not bestPoly then
                better = true
            elseif inside and not bestInside then
                better = true
            elseif inside == bestInside and dxy < bestDxy then
                better = true
            end
            if better then
                bestTile, bestTk, bestPoly, bestDxy, bestInside = candTile, candTk, pi, dxy, inside
            end
        end
    end

    tryTile(tile, tk)
    if not bestPoly then
        local xMin = WORLD_HALF - (ty + 1) * TILE_SIZE
        local yMin = WORLD_HALF - (tx + 1) * TILE_SIZE
        local adj = {}
        if x - xMin <= maxDist then adj[#adj + 1] = { tx, ty + 1 } end
        if (xMin + TILE_SIZE) - x <= maxDist then adj[#adj + 1] = { tx, ty - 1 } end
        if y - yMin <= maxDist then adj[#adj + 1] = { tx + 1, ty } end
        if (yMin + TILE_SIZE) - y <= maxDist then adj[#adj + 1] = { tx - 1, ty } end
        for i = 1, #adj do
            local ntx, nty = adj[i][1], adj[i][2]
            if ntx >= 0 and ntx < 64 and nty >= 0 and nty < 64 then
                local nt = ChronoNav.GetTile(world, ntx, nty, work)
                if nt then tryTile(nt, ntx .. "_" .. nty) end
            end
        end
    end
    if not bestPoly then return nil end
    local nx, ny, nz
    if bestInside then
        nx, ny, nz = x, y, interpPolyZ(bestTile, bestPoly, x, y)
    else
        nx, ny, nz = bestTile.cx[bestPoly], bestTile.cy[bestPoly], bestTile.cz[bestPoly]
    end
    return bestTile, bestTk, bestPoly, nx, ny, nz
end

local function finishSameTile(tile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, exp)
    local path = funnelSmooth(tile, polyPath, sx, sy, sz, gx, gy, gz)
    local yards = 0
    for i = 2, #path do
        local a, b = path[i - 1], path[i]
        yards = yards + sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + (b.z - a.z) ^ 2)
    end
    return {
        state = "ready",
        path = path,
        yards = yards,
        wetYards = 0,
        cost = cost,
        stats = { portalExp = 0, localExp = exp, corridorHits = 0, tiles = 1 },
    }
end

local function recoverSameTileEndpoints(tile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, rawFrom, rawTo, maxDist)
    ensureTileComps(tile, nil)
    local compId = tile._compId
    local compSize = tile._compSize
    local sComp, gComp = compId[sPoly], compId[gPoly]

    local g2, _, gIn = findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
        return compId[p] == sComp
    end)
    if g2 then
        local ngx, ngy, ngz = rawTo.x, rawTo.y, gIn and interpPolyZ(tile, g2, rawTo.x, rawTo.y) or tile.cz[g2]
        if not gIn then ngx, ngy = tile.cx[g2], tile.cy[g2] end
        return sPoly, g2, sx, sy, sz, ngx, ngy, ngz
    end

    local s2, _, sIn = findConnectedPolyNear(tile, rawFrom.x, rawFrom.y, rawFrom.z, maxDist, function(p)
        return compId[p] == gComp
    end)
    if s2 then
        local nsx, nsy, nsz = rawFrom.x, rawFrom.y, sIn and interpPolyZ(tile, s2, rawFrom.x, rawFrom.y) or tile.cz[s2]
        if not sIn then nsx, nsy = tile.cx[s2], tile.cy[s2] end
        return s2, gPoly, nsx, nsy, nsz, gx, gy, gz
    end

    local sByComp = {}
    findConnectedPolyNear(tile, rawFrom.x, rawFrom.y, rawFrom.z, maxDist, function(p)
        local c = compId[p]
        if c and not sByComp[c] then sByComp[c] = true end
        return false
    end)
    local bestComp, bestSize = nil, -1
    findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
        local c = compId[p]
        if c and sByComp[c] and (compSize[c] or 0) > bestSize then
            bestSize = compSize[c] or 0
            bestComp = c
        end
        return false
    end)
    if bestComp then
        local rs, _, rsIn = findConnectedPolyNear(tile, rawFrom.x, rawFrom.y, rawFrom.z, maxDist, function(p)
            return compId[p] == bestComp
        end)
        local rg, _, rgIn = findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
            return compId[p] == bestComp
        end)
        if rs and rg then
            local nsx, nsy, nsz = rawFrom.x, rawFrom.y, rsIn and interpPolyZ(tile, rs, rawFrom.x, rawFrom.y) or tile.cz[rs]
            if not rsIn then nsx, nsy = tile.cx[rs], tile.cy[rs] end
            local ngx, ngy, ngz = rawTo.x, rawTo.y, rgIn and interpPolyZ(tile, rg, rawTo.x, rawTo.y) or tile.cz[rg]
            if not rgIn then ngx, ngy = tile.cx[rg], tile.cy[rg] end
            return rs, rg, nsx, nsy, nsz, ngx, ngy, ngz
        end
    end
    return nil
end

function ChronoNav.Route(world, from, to, options, work)
    if not from or not to or not from.x or not from.y or not to.x or not to.y then
        return { state = "unavailable", reason = "args" }
    end
    local styleIdx, weights, weightsKey, minW = selectStyle(options)
    local ftx, fty = ChronoNav.WorldToTile(from.x, from.y)
    local ttx, tty = ChronoNav.WorldToTile(to.x, to.y)
    local sTk = ftx .. "_" .. fty
    local gTk = ttx .. "_" .. tty

    local sTile = ChronoNav.GetTile(world, ftx, fty, work)
    local gTile = ChronoNav.GetTile(world, ttx, tty, work)
    if not sTile or not gTile then
        return { state = "unavailable", reason = "data" }
    end

    local hier = nil
    if sTk ~= gTk or from.z == nil or to.z == nil then
        hier = ChronoNav.GetHierarchy(world, work)
    end
    if hier then ChronoNav._activeHier = hier end

    local sPoly = findNearestPoly(sTile, from.x, from.y, from.z, 10, hier)
    local gPoly = findNearestPoly(gTile, to.x, to.y, to.z, 10, hier)
    if not sPoly or not gPoly then
        return { state = "no_path", reason = "surface" }
    end

    local sx, sy = from.x, from.y
    local gx, gy = to.x, to.y
    local sz = from.z or interpPolyZ(sTile, sPoly, sx, sy)
    local gz = to.z or interpPolyZ(gTile, gPoly, gx, gy)

    -- Fast path: same ADT tile (try direct polygon A* first; fall through to portal/lift graph if tile has lifts)
    if sTk == gTk then
        local polyPath, cost, exp = localAStar(sTile, sPoly, gPoly, weights, minW, work)
        if polyPath then
            return finishSameTile(sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, exp)
        end
        if not hier and ChronoNav.HasMapData(world) then
            hier = ChronoNav.GetHierarchy(world, work)
            if hier then ChronoNav._activeHier = hier end
        end
        local tryLiftPortal = hier and hasLiftPortal(hier, sTk)
        if not tryLiftPortal then
            local rs, rg, nsx, nsy, nsz, ngx, ngy, ngz = recoverSameTileEndpoints(
                sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, from, to, 48
            )
            if rs and rg then
                local exp2
                polyPath, cost, exp2 = localAStar(sTile, rs, rg, weights, minW, work)
                exp = exp + exp2
                if polyPath then
                    sx, sy, sz, gx, gy, gz = nsx, nsy, nsz, ngx, ngy, ngz
                    return finishSameTile(sTile, rs, rg, sx, sy, sz, gx, gy, gz, polyPath, cost, exp)
                end
            end
            return { state = "no_path", stats = { expansions = exp } }
        end
    end

    -- Cross-tile (or same-tile lift) macro search via Bidirectional 16-Landmark ALT on CNH1 portal graph
    if not hier then
        hier = ChronoNav.GetHierarchy(world, work)
        if not hier then
            return { state = "unavailable", reason = "hierarchy" }
        end
        ChronoNav._activeHier = hier
    end

    local sPortals = hier.tilePortals[sTk]
    local gPortals = hier.tilePortals[gTk]
    if not sPortals or not gPortals or #sPortals == 0 or #gPortals == 0 then
        return { state = "no_path", reason = "isolated_tile" }
    end

    local ck = world .. ":" .. sTk .. ":" .. gTk .. ":" .. sPoly .. ":" .. gPoly .. ":" .. weightsKey
    local cHit = chainCache[ck]
    local sCosts, gCosts, sExp, gExp, chain, bestCost, portalExp
    if cHit and (sx - cHit.sx) ^ 2 + (sy - cHit.sy) ^ 2 <= 16 and (gx - cHit.gx) ^ 2 + (gy - cHit.gy) ^ 2 <= 16 then
        chainSerial = chainSerial + 1
        cHit._stamp = chainSerial
        chain, bestCost, portalExp = cHit.chain, cHit.cost, 0
        sExp, gExp = 0, 0
        sCosts, gCosts = cHit.sCosts, cHit.gCosts
    else
        sCosts, sExp = connectEndpointToPortals(world, sTile, sPoly, sx, sy, sz, weights, weightsKey, sPortals, hier, work)
        gCosts, gExp = connectEndpointToPortals(world, gTile, gPoly, gx, gy, gz, weights, weightsKey, gPortals, hier, work)
        chain, bestCost, portalExp = nil, huge, 0
        if next(sCosts) and next(gCosts) then
            chain, bestCost, portalExp = runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work)
        end
        if chain then
            chainSerial = chainSerial + 1
            chainCache[ck] = { sx = sx, sy = sy, gx = gx, gy = gy, chain = chain, cost = bestCost, sCosts = sCosts, gCosts = gCosts, _stamp = chainSerial }
            if not cHit then
                chainOrder[#chainOrder + 1] = ck
                if #chainOrder > MAX_CHAIN_CACHE then
                    local oldestIdx, oldestStamp = 1, huge
                    for i = 1, #chainOrder do
                        local k = chainOrder[i]
                        local c = chainCache[k]
                        if c and c._stamp < oldestStamp then
                            oldestStamp = c._stamp
                            oldestIdx = i
                        end
                    end
                    local oldK = table.remove(chainOrder, oldestIdx)
                    if oldK then chainCache[oldK] = nil end
                end
            end
        end
    end

    -- Connected-component recovery when endpoint landed on a disconnected roof/rock/cliff island
    if not chain then
        ensureHierComps(hier)
        local changed = false
        if not hasMainCompPortal(sCosts, hier) then
            local nsTile, nsTk, nsPoly, nsx, nsy, nsz = snapEndpointToMainComp(
                world, sTile, sTk, ftx, fty, from.x, from.y, from.z, hier, 48, work
            )
            if nsPoly then
                sTile, sTk, sPoly, sx, sy, sz = nsTile, nsTk, nsPoly, nsx, nsy, nsz
                sPortals = hier.tilePortals[sTk]
                if sPortals and #sPortals > 0 then
                    local e2
                    sCosts, e2 = connectEndpointToPortals(world, sTile, sPoly, sx, sy, sz, weights, weightsKey, sPortals, hier, work)
                    sExp = sExp + e2
                else
                    sCosts = {}
                end
                changed = true
            end
        end
        if not hasMainCompPortal(gCosts, hier) then
            local ngTile, ngTk, ngPoly, ngx, ngy, ngz = snapEndpointToMainComp(
                world, gTile, gTk, ttx, tty, to.x, to.y, to.z, hier, 48, work
            )
            if ngPoly then
                gTile, gTk, gPoly, gx, gy, gz = ngTile, ngTk, ngPoly, ngx, ngy, ngz
                gPortals = hier.tilePortals[gTk]
                if gPortals and #gPortals > 0 then
                    local e2
                    gCosts, e2 = connectEndpointToPortals(world, gTile, gPoly, gx, gy, gz, weights, weightsKey, gPortals, hier, work)
                    gExp = gExp + e2
                else
                    gCosts = {}
                end
                changed = true
            end
        end
        if changed then
            if sTk == gTk then
                local polyPath, cost, exp = localAStar(sTile, sPoly, gPoly, weights, minW, work)
                if polyPath then
                    return finishSameTile(sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, sExp + gExp + exp)
                end
            end
            if next(sCosts) and next(gCosts) then
                local pExp2
                chain, bestCost, pExp2 = runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work)
                portalExp = portalExp + pExp2
            end
        end
    end

    if not next(sCosts) or not next(gCosts) then
        return { state = "no_path", reason = "isolated_endpoint", stats = { localExp = sExp + gExp } }
    end
    if not chain then
        return { state = "no_path", stats = { portalExp = portalExp, localExp = sExp + gExp } }
    end

    -- Refine each crossed tile using Corridor LRU cache + Simple Stupid Funnel (emit mode="lift" on off-mesh lifts)
    local px, py, pz, pTx, pTy, pPoly, pArea = hier.px, hier.py, hier.pz, hier.pTx, hier.pTy, hier.pPoly, hier.pArea
    local out = { { x = sx, y = sy, z = sz, mode = "walk" } }
    local localExp = sExp + gExp
    local corridorHits = 0
    local tilesCrossed = 1

    local function appendLeg(pts)
        if not pts then return end
        for i = 2, #pts do out[#out + 1] = pts[i] end
    end

    local firstP = chain[1]
    local pts0, exp0 = getRefinedLeg(world, sTile, sPoly, pPoly[firstP], weightsKey, weights, minW,
        { x = sx, y = sy, z = sz }, { x = px[firstP], y = py[firstP], z = pz[firstP] }, work)
    localExp = localExp + exp0
    appendLeg(pts0)

    for i = 1, #chain - 1 do
        local a, b = chain[i], chain[i + 1]
        if pTx[a] == pTx[b] and pTy[a] == pTy[b] then
            if pArea[a] == AREA_LIFT and pArea[b] == AREA_LIFT and abs(pz[a] - pz[b]) > 15 then
                out[#out + 1] = { x = px[a], y = py[a], z = pz[a], mode = "lift" }
                out[#out + 1] = { x = px[b], y = py[b], z = pz[b], mode = "lift" }
            else
                local legTile = ChronoNav.GetTile(world, pTx[a], pTy[a], work)
                if legTile then
                    tilesCrossed = tilesCrossed + 1
                    local pts, exp, cached = getRefinedLeg(world, legTile, pPoly[a], pPoly[b], weightsKey, weights, minW,
                        { x = px[a], y = py[a], z = pz[a] }, { x = px[b], y = py[b], z = pz[b] }, work)
                    localExp = localExp + exp
                    if cached then corridorHits = corridorHits + 1 end
                    appendLeg(pts)
                end
            end
        end
    end

    local lastP = chain[#chain]
    if sTk ~= gTk then tilesCrossed = tilesCrossed + 1 end
    local ptsN, expN = getRefinedLeg(world, gTile, pPoly[lastP], gPoly, weightsKey, weights, minW,
        { x = px[lastP], y = py[lastP], z = pz[lastP] }, { x = gx, y = gy, z = gz }, work)
    localExp = localExp + expN
    appendLeg(ptsN)

    local yards, wetYards = 0, 0
    for i = 2, #out do
        local a, b = out[i - 1], out[i]
        yards = yards + sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + (b.z - a.z) ^ 2)
    end

    return {
        state = "ready",
        path = out,
        yards = yards,
        wetYards = wetYards,
        cost = bestCost,
        stats = {
            portals = #chain,
            portalExp = portalExp,
            localExp = localExp,
            corridorHits = corridorHits,
            tiles = tilesCrossed,
        },
    }
end

function ChronoNav.ClearCache()
    corridorCache = {}
    corridorOrder = {}
    epCache = {}
    epOrder = {}
    chainCache = {}
    chainOrder = {}
    ChronoNav.ClearDecoderCaches()
end

ChronoNav.Data = {
    State = function(mapId)
        if not ChronoNav.HasMapData(mapId) then return nil end
        return ChronoNav.GetDecoderStats()
    end,
    ClearCache = ChronoNav.ClearCache,
    GetStats = function()
        local s = ChronoNav.GetDecoderStats()
        s.cachedCorridors = #corridorOrder
        s.maxCachedCorridors = MAX_CORRIDORS
        return s
    end,
}
