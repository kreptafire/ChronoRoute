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
local WALL_CLEARANCE = 2.4 -- ~2.4 yd breathing room off building/cave walls (centered in narrow doorways)

local AREA_GROUND = ChronoNav.AREA_GROUND
local AREA_ROAD = ChronoNav.AREA_ROAD
local AREA_ROUGH = ChronoNav.AREA_ROUGH
local AREA_SHALLOW = ChronoNav.AREA_SHALLOW
local AREA_SWIM = ChronoNav.AREA_SWIM
local AREA_LIFT = ChronoNav.AREA_LIFT or 6
local AREA_INDOOR = ChronoNav.AREA_INDOOR or 7
local INDOOR_ENTRY_COST = 10.0

local STYLE_WEIGHTS = {
    [1] = { [AREA_GROUND] = 1.00, [AREA_ROAD] = 0.72, [AREA_ROUGH] = 1.85, [AREA_SHALLOW] = 1.60, [AREA_SWIM] = 9.00, [AREA_INDOOR] = 1.15 }, -- balanced
    [2] = { [AREA_GROUND] = 1.35, [AREA_ROAD] = 0.45, [AREA_ROUGH] = 3.10, [AREA_SHALLOW] = 1.95, [AREA_SWIM] = 11.0, [AREA_INDOOR] = 1.55 }, -- roads
    [3] = { [AREA_GROUND] = 1.00, [AREA_ROAD] = 0.95, [AREA_ROUGH] = 1.15, [AREA_SHALLOW] = 1.20, [AREA_SWIM] = 8.00, [AREA_INDOOR] = 1.05 }, -- fastest
    [4] = { [AREA_GROUND] = 1.00, [AREA_ROAD] = 0.72, [AREA_ROUGH] = 1.85, [AREA_SHALLOW] = 1.00, [AREA_SWIM] = 1.00, [AREA_INDOOR] = 1.15 }, -- waterWalk
}

-- Provably admissible area-weight ratio alpha against `balanced`-baked CNH1 ALT landmarks:
-- alpha[s] = min_a (w_s[a] / w_balanced[a]).
local LM_ALPHA = {
    [1] = 1.0,   -- balanced (exact!)
    [2] = 0.625, -- roads (0.45 / 0.72)
    [3] = 0.62,  -- fastest (1.15 / 1.85 = 0.6216)
    [4] = 0.0,   -- waterWalk (Euclidean lower bound only)
}

local MIN_STYLE_W = {
    [1] = 0.72,
    [2] = 0.45,
    [3] = 0.95,
    [4] = 0.72,
}

local function isPointInHubs(x, y, hubs)
    if not hubs then return false end
    for i = 1, #hubs do
        local h = hubs[i]
        local dx = x - h.x
        local dy = y - h.y
        if dx * dx + dy * dy <= h.r2 then
            return true
        end
    end
    return false
end

local function filterActiveHubs(options, sx, sy, gx, gy)
    local raw = options and options.avoidHubs
    if type(raw) ~= "table" or #raw == 0 then return nil, "" end
    local minX = min(sx, gx) - 2800
    local maxX = max(sx, gx) + 2800
    local minY = min(sy, gy) - 2800
    local maxY = max(sy, gy) + 2800
    local active = nil
    local keyParts = nil
    for i = 1, #raw do
        local h = raw[i]
        local hx, hy, r = h and h.x, h and h.y, (h and h.radius) or 145
        if type(hx) == "number" and type(hy) == "number" then
            if hx + r >= minX and hx - r <= maxX and hy + r >= minY and hy - r <= maxY then
                local padR = r + 15
                local padR2 = padR * padR
                local sdx, sdy = sx - hx, sy - hy
                local gdx, gdy = gx - hx, gy - hy
                if (sdx * sdx + sdy * sdy > padR2) and (gdx * gdx + gdy * gdy > padR2) then
                    if not active then
                        active = {}
                        keyParts = {}
                    end
                    active[#active + 1] = { x = hx, y = hy, r2 = r * r }
                    keyParts[#keyParts + 1] = floor(hx) .. "," .. floor(hy) .. "," .. floor(r)
                end
            end
        end
    end
    if not active then return nil, "" end
    return active, ":ah" .. table.concat(keyParts, ";")
end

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
            [AREA_INDOOR] = 1.15 + 0.50 * t,
        }
        if t <= 0.05 then
            custom[AREA_INDOOR] = 1.05
        end
        local minW = min(roadW, custom[AREA_GROUND], custom[AREA_ROUGH], custom[AREA_SHALLOW], swimW, custom[AREA_INDOOR])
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

-- Closest point on polygon boundary in 2D (returns 0, x, y, true when inside)
local function closestPointOnPoly2D(tile, pi, x, y)
    if pointInPoly2D(tile, pi, x, y) then
        return 0, x, y, true
    end
    local st = tile.pStart[pi]
    local k = tile.pCount[pi]
    local vx, vy, pv = tile.vx, tile.vy, tile.pVerts
    local bestD2 = huge
    local bestX, bestY = tile.cx[pi], tile.cy[pi]
    local j = st + k - 1
    for i = st, st + k - 1 do
        local vi = pv[i]
        local vj = pv[j]
        local ax, ay = vx[vj], vy[vj]
        local bx, by = vx[vi], vy[vi]
        local abx, aby = bx - ax, by - ay
        local denom = abx * abx + aby * aby
        local t = 0
        if denom > 1e-9 then
            t = ((x - ax) * abx + (y - ay) * aby) / denom
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
        end
        local px, py = ax + abx * t, ay + aby * t
        local dx, dy = x - px, y - py
        local d2 = dx * dx + dy * dy
        if d2 < bestD2 then
            bestD2 = d2
            bestX, bestY = px, py
        end
        j = i
    end
    return sqrt(bestD2), bestX, bestY, false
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
local function ensureHierComps(hier, work)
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
    local steps = 0
    for pid = 1, nP do
        if not pComp[pid] then
            cid = cid + 1
            pComp[pid] = cid
            local q = { pid }
            local qi, qn = 1, 1
            while qi <= qn do
                local u = q[qi]
                qi = qi + 1
                steps = steps + 1
                if work and steps % 512 == 0 then work() end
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

-- Returns the main connected component for a tile, supporting island continents (e.g. Teldrassil/Darnassus)
-- whose largest component differs from the global mainland hier._mainCompId.
local function getTileMainHierComp(hier, tk, work)
    if not hier then return nil end
    if not tk then
        ensureHierComps(hier, work)
        return hier._mainCompId
    end
    local cache = hier._tileMainComp
    if not cache then
        cache = {}
        hier._tileMainComp = cache
    end
    local cached = cache[tk]
    if cached ~= nil then return cached end
    local pComp = ensureHierComps(hier, work)
    local mainCompId = hier._mainCompId
    local portals = tk and hier.tilePortals and hier.tilePortals[tk]
    if not portals or #portals == 0 or not pComp then
        cache[tk] = mainCompId
        return mainCompId
    end
    local pCompSize = hier._pCompSize
    local bestComp, bestSize = nil, -1
    for i = 1, #portals do
        local c = pComp[portals[i]]
        if c == mainCompId then
            cache[tk] = mainCompId
            return mainCompId
        end
        if c then
            local sz = (pCompSize and pCompSize[c]) or 0
            if sz > bestSize then
                bestSize = sz
                bestComp = c
            end
        end
    end
    local res = bestComp or mainCompId
    cache[tk] = res
    return res
end

local function ensureTileComps(tile, hier, work)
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
            if work and pi % 384 == 0 then work() end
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
        -- Bridge exact shared-vertex doorway pinches between disconnected initial components
        local pVerts = tile.pVerts
        local cz = tile.cz
        if cid > 1 and pVerts then
            local v2p = {}
            for pi = 1, np do
                if work and pi % 384 == 0 then work() end
                local st, k = pStart[pi], pCount[pi]
                for j = 0, k - 1 do
                    local vi = pVerts[st + j]
                    local cur = v2p[vi]
                    if not cur then
                        v2p[vi] = pi
                    elseif type(cur) == "number" then
                        v2p[vi] = { cur, pi }
                    else
                        cur[#cur + 1] = pi
                    end
                end
            end
            local par = {}
            for c = 1, cid do par[c] = c end
            local function find(x)
                while par[x] ~= x do
                    par[x] = par[par[x]]
                    x = par[x]
                end
                return x
            end
            local pinchNbrs = nil
            local mergedAny = false
            local function addPinch(a, b, vi)
                local la = pinchNbrs[a]
                if la then
                    for idx = 1, #la, 2 do
                        if la[idx] == b then return end
                    end
                    la[#la + 1] = b
                    la[#la + 1] = vi
                else
                    pinchNbrs[a] = { b, vi }
                end
            end
            if work then work() end
            for vi, list in pairs(v2p) do
                if type(list) == "table" then
                    local ln = #list
                    for i = 1, ln - 1 do
                        local pA = list[i]
                        local cA = compId[pA]
                        for j = i + 1, ln do
                            local pB = list[j]
                            local cB = compId[pB]
                            if cA ~= cB and abs(cz[pA] - cz[pB]) <= 2.5 then
                                if not pinchNbrs then pinchNbrs = {} end
                                addPinch(pA, pB, vi)
                                addPinch(pB, pA, vi)
                                local rA, rB = find(cA), find(cB)
                                if rA ~= rB then
                                    par[rA] = rB
                                    mergedAny = true
                                end
                            end
                        end
                    end
                end
            end
            if mergedAny then
                local newSize = {}
                for pi = 1, np do
                    local r = find(compId[pi])
                    compId[pi] = r
                    newSize[r] = (newSize[r] or 0) + 1
                end
                compSize = newSize
                tile._pinchNbrs = pinchNbrs
            end
        end
        tile._compId = compId
        tile._compSize = compSize
    end
    if hier and tile._compMainHier ~= hier then
        local pComp = ensureHierComps(hier, work)
        local mainCompId = getTileMainHierComp(hier, tile.key, work)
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

local function findNearestPoly(tile, x, y, z, maxZDist, hier, isIndoors, prevPoly, work)
    if not tile or tile.np == 0 then return nil end
    local buckets = ChronoNav.EnsureBuckets(tile, work)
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
                                    local inside, ed
                                    if abs(cx[pi] - x) <= 36 and abs(cy[pi] - y) <= 36 then
                                        ed, _, _, inside = closestPointOnPoly2D(tile, pi, x, y)
                                    else
                                        local ddx = cx[pi] - x
                                        local ddy = cy[pi] - y
                                        ed = sqrt(ddx * ddx + ddy * ddy)
                                        inside = false
                                    end
                                    local score = inside and (dz * 2.0) or ((ed + 2.0) + dz * 3.5)
                                    if cands then
                                        if inside or ed <= 5.0 then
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
    -- When Z is unknown and multiple polygons overlap vertically, prefer indoor/outdoor layer, continuity & main/portal ground
    if cands and closeCount > 1 then
        ensureTileComps(tile, hier, work)
        local compId = tile._compId
        local compSize = tile._compSize
        local compPortals = tile._compPortals
        local compMain = tile._compMain
        local prevCid = (prevPoly and compId) and compId[prevPoly] or nil
        local prevZ = (prevPoly and cz) and cz[prevPoly] or nil
        local minZ, maxZFound = huge, -huge
        for i = 1, #cands, 2 do
            if cands[i + 1] <= 7.0 then
                local pz = cz[cands[i]]
                if pz < minZ then minZ = pz end
                if pz > maxZFound then maxZFound = pz end
            end
        end
        local hasVerticalSplit = (isIndoors ~= nil) and ((maxZFound - minZ) >= 5.0)
        best, bestScore = nil, huge
        for i = 1, #cands, 2 do
            local pi = cands[i]
            local ed = cands[i + 1]
            local score = ed
            local cid = compId[pi]
            if cid and score <= 7.0 then
                if ed <= 0.01 then
                    score = score - 300
                end
                if prevCid and cid == prevCid and prevZ and abs(cz[pi] - prevZ) <= 3.5 then
                    score = score - 250
                end
                if hasVerticalSplit then
                    if isIndoors == true and cz[pi] <= maxZFound - 5.0 then
                        score = score - 200 + (cz[pi] - minZ) * 0.5
                    elseif isIndoors == false and cz[pi] >= maxZFound - 5.0 then
                        score = score - 200
                    end
                end
                if compMain and compMain[cid] then
                    score = score - 1000
                elseif compPortals and (compPortals[cid] or 0) > 0 then
                    score = score - 500
                end
                score = score - min(2.0, (compSize[cid] or 0) * 0.0005)
            end
            if score < bestScore then
                bestScore = score
                best = pi
            end
        end
    end
    -- Retry without Z cap if target Z was slightly off-mesh (e.g. elevated NPC or unknown Z)
    if not best and z then
        return findNearestPoly(tile, x, y, nil, nil, hier, isIndoors, prevPoly, work)
    end
    return best
end

-- Finds distinct vertical navmesh layers near (x, y) clustered by Z gap (for cave/roof/multi-story goal disambiguation)
local function findVerticalLayerPolys(tile, x, y, maxEdgeDist, minZGap, hier, work)
    if not tile or tile.np == 0 then return nil end
    ensureTileComps(tile, hier, work)
    local compId = tile._compId
    local compSize = tile._compSize
    local compPortals = tile._compPortals
    local compMain = tile._compMain
    local buckets = ChronoNav.EnsureBuckets(tile, work)
    local bx = max(0, min(BUCKET_N - 1, floor((x - tile.xMin) / BUCKET_SIZE)))
    local by = max(0, min(BUCKET_N - 1, floor((y - tile.yMin) / BUCKET_SIZE)))
    local pad = maxEdgeDist + 24
    local minIx = bx
    local maxIx = bx
    local minIy = by
    local maxIy = by
    if bx > 0 and (x - (tile.xMin + bx * BUCKET_SIZE)) <= pad then minIx = bx - 1 end
    if bx < BUCKET_N - 1 and ((tile.xMin + (bx + 1) * BUCKET_SIZE) - x) <= pad then maxIx = bx + 1 end
    if by > 0 and (y - (tile.yMin + by * BUCKET_SIZE)) <= pad then minIy = by - 1 end
    if by < BUCKET_N - 1 and ((tile.yMin + (by + 1) * BUCKET_SIZE) - y) <= pad then maxIy = by + 1 end
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local layers = {}
    for ix = minIx, maxIx do
        local rowBase = ix * BUCKET_N
        for iy = minIy, maxIy do
            local list = buckets[rowBase + iy]
            if list then
                for i = 1, #list do
                    local pi = list[i]
                    if abs(cx[pi] - x) <= 36 and abs(cy[pi] - y) <= 36 then
                        local ed, cpx, cpy, inside = closestPointOnPoly2D(tile, pi, x, y)
                        if ed <= maxEdgeDist then
                            local cid = compId and compId[pi]
                            local rScore = ed
                            if inside then
                                rScore = rScore - 300
                            end
                            if cid then
                                if compMain and compMain[cid] then
                                    rScore = rScore - 1000
                                elseif compPortals and (compPortals[cid] or 0) > 0 then
                                    rScore = rScore - 500
                                end
                                rScore = rScore - min(2.0, (compSize[cid] or 0) * 0.0005)
                            end
                            local pz = cz[pi]
                            local matched = nil
                            for li = 1, #layers do
                                if abs(pz - layers[li].z) < minZGap then
                                    matched = layers[li]
                                    break
                                end
                            end
                            if matched then
                                if rScore < matched.rScore then
                                    matched.poly = pi
                                    matched.z = pz
                                    matched.edgeDist = ed
                                    matched.inside = inside
                                    matched.cpx = cpx
                                    matched.cpy = cpy
                                    matched.rScore = rScore
                                end
                            else
                                layers[#layers + 1] = {
                                    poly = pi,
                                    z = pz,
                                    edgeDist = ed,
                                    inside = inside,
                                    cpx = cpx,
                                    cpy = cpy,
                                    rScore = rScore,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    return layers
end

local function findConnectedPolyNear(tile, x, y, z, maxDist, acceptFn, work)
    if not tile or tile.np == 0 then return nil, huge, false end
    local buckets = ChronoNav.EnsureBuckets(tile, work)
    local bx = max(0, min(BUCKET_N - 1, floor((x - tile.xMin) / BUCKET_SIZE)))
    local by = max(0, min(BUCKET_N - 1, floor((y - tile.yMin) / BUCKET_SIZE)))
    local maxR = max(1, min(BUCKET_N - 1, floor(maxDist / BUCKET_SIZE) + 1))
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local best, bestScore, bestDxy, bestInside = nil, huge, huge, false
    local scans = 0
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
                            scans = scans + 1
                            if work and scans % 128 == 0 then work() end
                            local pi = list[i]
                            if not acceptFn or acceptFn(pi) then
                                local inside = pointInPoly2D(tile, pi, x, y)
                                local ddx = cx[pi] - x
                                local ddy = cy[pi] - y
                                local dxy = sqrt(ddx * ddx + ddy * ddy)
                                if inside or dxy <= maxDist then
                                    local dz = z and abs(cz[pi] - z) or 0
                                    if not z or dz <= 14.0 then
                                        local score = (inside and 0 or (dxy + 2.0)) + dz * 2.5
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
    end
    return best, bestDxy, bestInside
end

-- Signed 2D triangle area (> 0 when C is strictly left of A -> B)
local function triArea2(ax, ay, bx, by, cx, cy)
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
end

-- Marks vertices & polygons touching real obstacle/wall edges (excludes invisible ADT tile borders)
local function ensureWallVerts(tile, work)
    local wallVert = tile._wallVert
    if wallVert then return wallVert, tile._wallPoly end
    wallVert = {}
    local wallPoly = {}
    local vx, vy = tile.vx, tile.vy
    local pStart, pCount, pVerts, pNbrs = tile.pStart, tile.pCount, tile.pVerts, tile.pNbrs
    local xMin, xMax = tile.xMin + 0.6, tile.xMin + TILE_SIZE - 0.6
    local yMin, yMax = tile.yMin + 0.6, tile.yMin + TILE_SIZE - 0.6
    for pi = 1, tile.np do
        if work and pi % 256 == 0 then work() end
        local st = pStart[pi]
        local k = pCount[pi]
        local hasWall = false
        for j = 0, k - 1 do
            if pNbrs[st + j] == 0 then
                local a = pVerts[st + j]
                local b = pVerts[st + ((j + 1) % k)]
                local ax, ay = vx[a], vy[a]
                local bx, by = vx[b], vy[b]
                local onBorder = (ax <= xMin and bx <= xMin)
                    or (ax >= xMax and bx >= xMax)
                    or (ay <= yMin and by <= yMin)
                    or (ay >= yMax and by >= yMax)
                if not onBorder then
                    wallVert[a] = true
                    wallVert[b] = true
                    hasWall = true
                end
            end
        end
        if hasWall then
            local pcx, pcy = tile.cx[pi], tile.cy[pi]
            local maxR2 = 0
            for j = 0, k - 1 do
                local vi = pVerts[st + j]
                local dx, dy = vx[vi] - pcx, vy[vi] - pcy
                local r2 = dx * dx + dy * dy
                if r2 > maxR2 then maxR2 = r2 end
            end
            if maxR2 > 6.25 then
                wallPoly[pi] = true
            end
        end
    end
    tile._wallVert = wallVert
    tile._wallPoly = wallPoly
    return wallVert, wallPoly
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
                return ax, ay, az, bx, by, bz, a, b
            end
            return bx, by, bz, ax, ay, az, b, a
        end
    end
    local pn = tile._pinchNbrs and tile._pinchNbrs[polyA]
    if pn then
        for j = 1, #pn, 2 do
            if pn[j] == polyB then
                local vi = pn[j + 1]
                local px, py, pz = vx[vi], vy[vi], vz[vi]
                return px, py, pz, px, py, pz, nil, nil
            end
        end
    end
    local px, py, pz = tile.cx[polyB], tile.cy[polyB], tile.cz[polyB]
    return px, py, pz, px, py, pz, nil, nil
end

-- Loop-safe Simple Stupid Funnel (Mikko Mononen) with centered doorways & APR-style road corridor clamping
local function funnelSmooth(tile, polyPath, sx, sy, sz, gx, gy, gz, weights, work)
    local out = { { x = sx, y = sy, z = sz, mode = "walk" } }
    local nPolys = #polyPath
    if nPolys <= 1 then
        if sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy)) > 0.1 then
            out[2] = { x = gx, y = gy, z = gz, mode = "walk" }
        end
        return out
    end

    local wallVert = ensureWallVerts(tile, work)
    local pArea = tile.pArea
    local clampRoads = weights and pArea and ((weights[AREA_ROAD] or 1.0) < (weights[AREA_GROUND] or 1.0) * 0.90)
    local plx, ply, plz, prx, pry, prz, plvi, prvi = {}, {}, {}, {}, {}, {}, {}, {}
    local pn = 1
    plx[1], ply[1], plz[1], prx[1], pry[1], prz[1] = sx, sy, sz, sx, sy, sz
    for i = 1, nPolys - 1 do
        if work and i % 48 == 0 then work() end
        pn = pn + 1
        local pA, pB = polyPath[i], polyPath[i + 1]
        local lx, ly, lz, rx, ry, rz, lvi, rvi = getSharedPortal(tile, pA, pB)
        if clampRoads then
            local a1, a2 = pArea[pA], pArea[pB]
            if (a1 == AREA_ROAD or a2 == AREA_ROAD) and not (lvi and wallVert[lvi]) and not (rvi and wallVert[rvi]) then
                local w = sqrt((rx - lx) * (rx - lx) + (ry - ly) * (ry - ly))
                if w > 4.5 then
                    local shrink = (a1 == AREA_ROAD and a2 == AREA_ROAD) and 0.22 or 0.35
                    local dx, dy, dz = rx - lx, ry - ly, rz - lz
                    lx, ly, lz = lx + dx * shrink, ly + dy * shrink, lz + dz * shrink
                    rx, ry, rz = rx - dx * shrink, ry - dy * shrink, rz - dz * shrink
                end
            end
        end
        plx[pn], ply[pn], plz[pn] = lx, ly, lz
        prx[pn], pry[pn], prz[pn] = rx, ry, rz
        plvi[pn], prvi[pn] = lvi, rvi
    end
    pn = pn + 1
    plx[pn], ply[pn], plz[pn], prx[pn], pry[pn], prz[pn] = gx, gy, gz, gx, gy, gz

    local function pushCornerFromWall(pIdx, isLeft)
        local vi = isLeft and plvi[pIdx] or prvi[pIdx]
        local wx = isLeft and plx[pIdx] or prx[pIdx]
        local wy = isLeft and ply[pIdx] or pry[pIdx]
        local wz = isLeft and plz[pIdx] or prz[pIdx]
        if not (vi and wallVert[vi]) then
            return wx, wy, wz
        end
        -- Scan consecutive portals sharing the same corner vertex so a triangle fan around a 90° corner
        -- pushes outward along the middle (bisector) portal edge rather than grazing one wall.
        local lastSame = pIdx
        for k = pIdx + 1, pn - 1 do
            local kvi = isLeft and plvi[k] or prvi[k]
            if kvi == vi then
                lastSame = k
            else
                break
            end
        end
        local midIdx = floor((pIdx + lastSame) * 0.5)
        local ox = isLeft and prx[midIdx] or plx[midIdx]
        local oy = isLeft and pry[midIdx] or ply[midIdx]
        local oz = isLeft and prz[midIdx] or plz[midIdx]
        local ovi = isLeft and prvi[midIdx] or plvi[midIdx]
        local dx, dy = ox - wx, oy - wy
        local w = sqrt(dx * dx + dy * dy)
        if w <= 0.25 then
            return wx, wy, wz
        end
        local bothWalls = (ovi and wallVert[ovi]) and true or false
        local t
        if bothWalls then
            if w <= 5.2 then
                t = 0.5 -- Dead-center through narrow doorways, stairs, hallways & cave tunnels
            else
                t = min(WALL_CLEARANCE, w * 0.45) / w
            end
        else
            t = min(WALL_CLEARANCE, w * 0.45) / w
        end
        return wx + dx * t, wy + dy * t, wz + (oz - wz) * t
    end

    local outIdx = { 1 }
    local ax, ay, az, aIdx = sx, sy, sz, 1
    local lx, ly, lz, lIdx = sx, sy, sz, 1
    local rx, ry, rz, rIdx = sx, sy, sz, 1
    local maxSteps = pn * 8 + 32
    local steps = 0
    local i = 2
    while i <= pn and steps < maxSteps do
        steps = steps + 1
        if work and steps % 48 == 0 then work() end
        local crx, cry, crz = prx[i], pry[i], prz[i]
        local clx, cly, clz = plx[i], ply[i], plz[i]
        local jumped = false

        if triArea2(ax, ay, rx, ry, crx, cry) >= 0 then
            if (ax == rx and ay == ry) or triArea2(ax, ay, lx, ly, crx, cry) < 0 then
                rx, ry, rz, rIdx = crx, cry, crz, i
            else
                local px, py, pz = pushCornerFromWall(lIdx, true)
                out[#out + 1] = { x = px, y = py, z = pz, mode = "walk" }
                outIdx[#outIdx + 1] = lIdx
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
                local px, py, pz = pushCornerFromWall(rIdx, false)
                out[#out + 1] = { x = px, y = py, z = pz, mode = "walk" }
                outIdx[#outIdx + 1] = rIdx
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
        outIdx[#outIdx + 1] = pn
    end

    -- Preserve vertical elevation steps along multi-portal staircases/ramps where 2D funnel collapses spans
    local hasSlopeSpan = false
    for k = 1, #out - 1 do
        if outIdx[k + 1] > outIdx[k] + 1 and abs(out[k + 1].z - out[k].z) >= 2.0 then
            hasSlopeSpan = true
            break
        end
    end
    if hasSlopeSpan then
        local dense = { out[1] }
        for k = 1, #out - 1 do
            local a, b = out[k], out[k + 1]
            local ia, ib = outIdx[k], outIdx[k + 1]
            if ib > ia + 1 and abs(b.z - a.z) >= 2.0 then
                local lastZ = a.z
                local sdx, sdy = b.x - a.x, b.y - a.y
                for p = ia + 1, ib - 1 do
                    local lxP, lyP, lzP = plx[p], ply[p], plz[p]
                    local rxP, ryP, rzP = prx[p], pry[p], prz[p]
                    local midZ = (lzP + rzP) * 0.5
                    if abs(midZ - lastZ) >= 1.8 then
                        local pdx, pdy = rxP - lxP, ryP - lyP
                        local denom = sdx * pdy - sdy * pdx
                        if abs(denom) > 1e-6 then
                            local u = ((lxP - a.x) * pdy - (lyP - a.y) * pdx) / denom
                            if u > 0.02 and u < 0.98 then
                                local tP = ((lxP - a.x) * sdy - (lyP - a.y) * sdx) / denom
                                if tP < 0.20 then tP = 0.20 elseif tP > 0.80 then tP = 0.80 end
                                local ix = lxP + pdx * tP
                                local iy = lyP + pdy * tP
                                local iz = lzP + (rzP - lzP) * tP
                                dense[#dense + 1] = { x = ix, y = iy, z = iz, mode = "walk" }
                                lastZ = iz
                            end
                        end
                    end
                end
            end
            dense[#dense + 1] = b
        end
        return dense
    end
    return out
end

-- Coroutine-reentrant pooled zero-GC scratch arrays for portal-midpoint localAStar
local _laPool = {}
local _laPoolMax = 4
local function acquireLaScratch()
    local n = #_laPool
    local s
    if n > 0 then
        s = _laPool[n]
        _laPool[n] = nil
    else
        s = { seen = {}, closed = {}, g = {}, par = {}, hk = {}, hv = {}, ex = {}, ey = {}, ez = {}, stamp = 0 }
    end
    s.stamp = s.stamp + 1
    return s
end
local function releaseLaScratch(s)
    if #_laPool < _laPoolMax then
        _laPool[#_laPool + 1] = s
    end
end

-- Local polygon A* inside one ADT tile (portal-midpoint relaxation + wall-fringe & door entry costs + inline avoidHubs)
local function localAStar(tile, srcPoly, dstPoly, weights, minW, work, maxCost, sx, sy, sz, gx, gy, gz, avoidHubs)
    if srcPoly == dstPoly then
        return { srcPoly }, 0, 1
    end
    if not tile._compId then ensureTileComps(tile, nil, work) end
    local _, wallPoly = ensureWallVerts(tile, work)
    local cx, cy, cz = tile.cx, tile.cy, tile.cz
    local vx, vy, vz = tile.vx, tile.vy, tile.vz
    local pStart, pCount, pVerts, pNbrs, pArea = tile.pStart, tile.pCount, tile.pVerts, tile.pNbrs, tile.pArea
    local pinchNbrs = tile._pinchNbrs
    sx = sx or cx[srcPoly]
    sy = sy or cy[srcPoly]
    sz = sz or cz[srcPoly]
    gx = gx or cx[dstPoly]
    gy = gy or cy[dstPoly]
    gz = gz or cz[dstPoly]
    local hScale = minW or 0.45

    local sc = acquireLaScratch()
    local stamp = sc.stamp
    local seen, closed, gScore, parent, hk, hv = sc.seen, sc.closed, sc.g, sc.par, sc.hk, sc.hv
    local laEX, laEY, laEZ = sc.ex, sc.ey, sc.ez

    seen[srcPoly] = stamp
    gScore[srcPoly] = 0
    parent[srcPoly] = nil
    laEX[srcPoly], laEY[srcPoly], laEZ[srcPoly] = sx, sy, sz
    local ddx, ddy = sx - gx, sy - gy
    local hn = 1
    hk[1] = sqrt(ddx * ddx + ddy * ddy) * hScale
    hv[1] = srcPoly
    local exp = 0

    local function relaxEdge(u, gu, ux, uy, uz, areaU, effWu, v, mx, my, mz)
        local areaV = pArea[v]
        local doorPen = (areaU ~= AREA_INDOOR and areaV == AREA_INDOOR) and INDOOR_ENTRY_COST or 0
        local hubMult = (avoidHubs and isPointInHubs(mx, my, avoidHubs)) and 20.0 or 1.0
        local ex, ey, ez = mx - ux, my - uy, (mz - uz) * 0.5
        local nd = gu + sqrt(ex * ex + ey * ey + ez * ez) * effWu * hubMult + doorPen
        local fk
        if v == dstPoly then
            local effWv = (weights[areaV] or 1.0) * ((wallPoly and wallPoly[v] and areaV ~= AREA_ROAD) and 1.15 or 1.0)
            local fx, fy, fz = gx - mx, gy - my, (gz - mz) * 0.5
            nd = nd + sqrt(fx * fx + fy * fy + fz * fz) * effWv * hubMult
            fk = nd
        else
            local hx, hy = mx - gx, my - gy
            fk = nd + sqrt(hx * hx + hy * hy) * hScale
        end
        if seen[v] ~= stamp or nd < gScore[v] then
            seen[v] = stamp
            gScore[v] = nd
            parent[v] = u
            laEX[v], laEY[v], laEZ[v] = mx, my, mz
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

    while hn > 0 do
        local poppedF = hk[1]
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

        if maxCost and poppedF > maxCost then
            break
        end

        if closed[u] ~= stamp then
            closed[u] = stamp
            exp = exp + 1
            if work and exp % 32 == 0 then work() end
            if u == dstPoly then
                local rev = {}
                local cur = u
                local steps, maxSteps = 0, (tile.np or 65536) + 1
                while cur and steps < maxSteps do
                    rev[#rev + 1] = cur
                    steps = steps + 1
                    cur = parent[cur]
                end
                if cur ~= nil then
                    releaseLaScratch(sc)
                    return nil, huge, exp
                end
                local path = {}
                for i = #rev, 1, -1 do path[#path + 1] = rev[i] end
                local totalG = gScore[u]
                releaseLaScratch(sc)
                return path, totalG, exp
            end
            local gu = gScore[u]
            local ux, uy, uz = laEX[u], laEY[u], laEZ[u]
            local areaU = pArea[u]
            local effWu = (weights[areaU] or 1.0) * ((wallPoly and wallPoly[u] and areaU ~= AREA_ROAD) and 1.15 or 1.0)
            local st = pStart[u]
            local k = pCount[u]
            for j = 0, k - 1 do
                local v = pNbrs[st + j]
                if v > 0 and closed[v] ~= stamp then
                    local a = pVerts[st + j]
                    local b = pVerts[st + ((j + 1) % k)]
                    relaxEdge(u, gu, ux, uy, uz, areaU, effWu, v, (vx[a] + vx[b]) * 0.5, (vy[a] + vy[b]) * 0.5, (vz[a] + vz[b]) * 0.5)
                end
            end
            local pn = pinchNbrs and pinchNbrs[u]
            if pn then
                for j = 1, #pn, 2 do
                    local v = pn[j]
                    if v > 0 and closed[v] ~= stamp then
                        local vi = pn[j + 1]
                        relaxEdge(u, gu, ux, uy, uz, areaU, effWu, v, vx[vi], vy[vi], vz[vi])
                    end
                end
            end
        end
    end
    releaseLaScratch(sc)
    return nil, huge, exp
end

-- Coroutine-reentrant pooled zero-GC scratch arrays + LRU cache for endpoint-to-portal Dijkstra
local _epPool = {}
local _epPoolMax = 4
local function acquireEpScratch()
    local n = #_epPool
    local s
    if n > 0 then
        s = _epPool[n]
        _epPool[n] = nil
    else
        s = { seen = {}, closed = {}, dist = {}, hk = {}, hv = {}, ex = {}, ey = {}, ez = {}, stamp = 0 }
    end
    s.stamp = s.stamp + 1
    return s
end
local function releaseEpScratch(s)
    if #_epPool < _epPoolMax then
        _epPool[#_epPool + 1] = s
    end
end
local MAX_EP_CACHE = 256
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

-- Single-source portal-midpoint Dijkstra connecting an endpoint poly to ALL reachable portals in that tile
local function connectEndpointToPortals(world, tile, srcPoly, sx, sy, sz, weights, weightsKey, portalList, hier, work, avoidHubs)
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

    if not tile._compId then ensureTileComps(tile, nil, work) end
    local _, wallPoly = ensureWallVerts(tile, work)
    local vx, vy, vz = tile.vx, tile.vy, tile.vz
    local pStart, pCount, pVerts, pNbrs, pArea = tile.pStart, tile.pCount, tile.pVerts, tile.pNbrs, tile.pArea
    local pinchNbrs = tile._pinchNbrs

    local epSc = acquireEpScratch()
    local stamp = epSc.stamp
    local seen, closed, dist, hk, hv = epSc.seen, epSc.closed, epSc.dist, epSc.hk, epSc.hv
    local epEX, epEY, epEZ = epSc.ex, epSc.ey, epSc.ez
    seen[srcPoly] = stamp
    dist[srcPoly] = 0
    epEX[srcPoly], epEY[srcPoly], epEZ[srcPoly] = sx, sy, sz
    local hn = 1
    hk[1] = 0
    hv[1] = srcPoly

    local out = {}
    local exp = 0
    local foundPolys = 0

    local function relaxEp(u, d, ux, uy, uz, areaU, effWu, v, mx, my, mz)
        local areaV = pArea[v]
        local doorPen = (areaU ~= AREA_INDOOR and areaV == AREA_INDOOR) and INDOOR_ENTRY_COST or 0
        local hubMult = (avoidHubs and isPointInHubs(mx, my, avoidHubs)) and 20.0 or 1.0
        local ex, ey, ez = mx - ux, my - uy, (mz - uz) * 0.5
        local nd = d + sqrt(ex * ex + ey * ey + ez * ez) * effWu * hubMult + doorPen
        if seen[v] ~= stamp or nd < dist[v] then
            seen[v] = stamp
            dist[v] = nd
            epEX[v], epEY[v], epEZ[v] = mx, my, mz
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
            if work and exp % 32 == 0 then work() end
            local ux, uy, uz = epEX[u], epEY[u], epEZ[u]
            local areaU = pArea[u]
            local effWu = (weights[areaU] or 1.0) * ((wallPoly and wallPoly[u] and areaU ~= AREA_ROAD) and 1.15 or 1.0)
            local pids = byPoly[u]
            if pids then
                for i = 1, #pids do
                    local pid = pids[i]
                    local pdx = hpx[pid] - ux
                    local pdy = hpy[pid] - uy
                    local pdz = (hpz[pid] - uz) * 0.5
                    local hMult = (avoidHubs and isPointInHubs(hpx[pid], hpy[pid], avoidHubs)) and 20.0 or 1.0
                    out[pid] = d + sqrt(pdx * pdx + pdy * pdy + pdz * pdz) * effWu * hMult
                end
                foundPolys = foundPolys + 1
                if foundPolys >= nUnique then break end
            end
            local st = pStart[u]
            local k = pCount[u]
            for j = 0, k - 1 do
                local v = pNbrs[st + j]
                if v > 0 and closed[v] ~= stamp then
                    local a = pVerts[st + j]
                    local b = pVerts[st + ((j + 1) % k)]
                    relaxEp(u, d, ux, uy, uz, areaU, effWu, v, (vx[a] + vx[b]) * 0.5, (vy[a] + vy[b]) * 0.5, (vz[a] + vz[b]) * 0.5)
                end
            end
            local pn = pinchNbrs and pinchNbrs[u]
            if pn then
                for j = 1, #pn, 2 do
                    local v = pn[j]
                    if v > 0 and closed[v] ~= stamp then
                        local vi = pn[j + 1]
                        relaxEp(u, d, ux, uy, uz, areaU, effWu, v, vx[vi], vy[vi], vz[vi])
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
    releaseEpScratch(epSc)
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

local function getRefinedLeg(mapId, tile, pA, pB, weightsKey, weights, minW, ptA, ptB, work, avoidHubs)
    local ck = mapId .. ":" .. tile.key .. ":" .. pA .. ":" .. pB .. ":" .. weightsKey
    local hit = corridorCache[ck]
    if hit then
        corridorSerial = corridorSerial + 1
        hit._stamp = corridorSerial
        return hit.pts, hit.exp, true
    end
    local polyPath, _, exp = localAStar(tile, pA, pB, weights, minW, work, nil, ptA.x, ptA.y, ptA.z, ptB.x, ptB.y, ptB.z, avoidHubs)
    if not polyPath then return nil, exp, false end
    local pts = funnelSmooth(tile, polyPath, ptA.x, ptA.y, ptA.z, ptB.x, ptB.y, ptB.z, weights, work)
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
    if previous and previous.cachedOnly == true and ChronoNav.IsTileCached and not ChronoNav.IsTileCached(world, tx, ty) then
        return nil
    end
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
    local maxZDist = (previous and previous.maxZDist) or (prefZ and 6.0 or nil)
    local pi = findNearestPoly(tile, point.x, point.y, prefZ, maxZDist, hier, point.indoors, nil, work)
    if not pi then return nil end
    local hz = interpPolyZ(tile, pi, point.x, point.y)
    if previous and previous.strictZ == true and prefZ ~= nil and maxZDist and abs(hz - prefZ) > maxZDist then
        return nil
    end
    return hz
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

-- Coroutine-reentrant pooled zero-GC scratch arrays for Top-8 Dynamic Active-Landmark Unidirectional ALT
-- (Outperforms bidirectional on multi-goal portal tiles: 1.5x-2x fewer expansions & 1 heap/1 hCache!)
local _altPool = {}
local _altPoolMax = 4
local function acquireAltScratch()
    local n = #_altPool
    local s
    if n > 0 then
        s = _altPool[n]
        _altPool[n] = nil
    else
        s = { seen = {}, closed = {}, g = {}, par = {}, hk = {}, hv = {}, hVal = {}, hSt = {}, stamp = 0 }
    end
    s.stamp = s.stamp + 1
    return s
end
local function releaseAltScratch(s)
    if #_altPool < _altPoolMax then
        _altPool[#_altPool + 1] = s
    end
end
local MAX_ACTIVE_LMS = 8

local function runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work, maxExp, weights, customMinW, avoidHubs)
    local raw = hier.raw
    local nP = hier.nP
    local nLM = hier.nLM
    local lmLo, lmHi = hier.lmLo, hier.lmHi
    local hpx, hpy = hier.px, hier.py
    local alpha = LM_ALPHA[styleIdx] or 0.0
    if alpha > 0 and weights then
        local balW = STYLE_WEIGHTS[1]
        for a, bw in pairs(balW) do
            local cw = weights[a]
            if cw and bw > 0 then
                local r = cw / bw
                if r < alpha then alpha = r end
            end
        end
    end
    local minW = customMinW or MIN_STYLE_W[styleIdx] or 0.45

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

    local altSc = acquireAltScratch()
    local stamp = altSc.stamp
    local seen, closed, gScore, parent, hk, hv, hVal, hSt = altSc.seen, altSc.closed, altSc.g, altSc.par, altSc.hk, altSc.hv, altSc.hVal, altSc.hSt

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
            if maxExp and portalExp > maxExp then
                releaseAltScratch(altSc)
                return nil, huge, portalExp, true
            end
            if work and portalExp % 16 == 0 then work() end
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
                    if avoidHubs and isPointInHubs(hpx[v], hpy[v], avoidHubs) then
                        w = w * 20.0
                    end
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

    if not bestEnd then
        releaseAltScratch(altSc)
        return nil, huge, portalExp
    end
    local rev = {}
    local cur = bestEnd
    local steps, maxSteps = 0, (nP or 65536) + 1
    while cur and steps < maxSteps do
        rev[#rev + 1] = cur
        steps = steps + 1
        cur = parent[cur]
    end
    releaseAltScratch(altSc)
    if cur ~= nil then
        return nil, huge, portalExp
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

local function hasMainCompPortal(costs, hier, tk)
    if not costs or not hier then return false end
    local pComp = hier._pComp
    local targetComp = (tk and getTileMainHierComp(hier, tk)) or hier._mainCompId
    if not pComp then return false end
    for pid in pairs(costs) do
        if pComp[pid] == targetComp then return true end
    end
    return false
end

local function snapEndpointToMainComp(world, tile, tk, tx, ty, x, y, z, hier, maxDist, work)
    local bestTile, bestTk, bestPoly, bestDxy, bestInside = nil, nil, nil, huge, false
    local function tryTile(candTile, candTk)
        if not candTile then return end
        ensureTileComps(candTile, hier, work)
        local compMain = candTile._compMain
        if not compMain then return end
        local compId = candTile._compId
        local pi, dxy, inside = findConnectedPolyNear(candTile, x, y, z, maxDist, function(p)
            local cid = compId[p]
            return cid and compMain[cid] == true
        end, work)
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

local function finishSameTile(tile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, exp, weights, work)
    local path = funnelSmooth(tile, polyPath, sx, sy, sz, gx, gy, gz, weights, work)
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

local function recoverSameTileEndpoints(tile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, rawFrom, rawTo, maxDist, work)
    ensureTileComps(tile, nil, work)
    local compId = tile._compId
    local compSize = tile._compSize
    local sComp, gComp = compId[sPoly], compId[gPoly]

    local g2, _, gIn = findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
        return compId[p] == sComp
    end, work)
    if g2 then
        local ngx, ngy, ngz = rawTo.x, rawTo.y, gIn and interpPolyZ(tile, g2, rawTo.x, rawTo.y) or tile.cz[g2]
        if not gIn then ngx, ngy = tile.cx[g2], tile.cy[g2] end
        return sPoly, g2, sx, sy, sz, ngx, ngy, ngz
    end

    local s2, _, sIn = findConnectedPolyNear(tile, rawFrom.x, rawFrom.y, rawFrom.z, maxDist, function(p)
        return compId[p] == gComp
    end, work)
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
    end, work)
    local bestComp, bestSize = nil, -1
    findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
        local c = compId[p]
        if c and sByComp[c] and (compSize[c] or 0) > bestSize then
            bestSize = compSize[c] or 0
            bestComp = c
        end
        return false
    end, work)
    if bestComp then
        local rs, _, rsIn = findConnectedPolyNear(tile, rawFrom.x, rawFrom.y, rawFrom.z, maxDist, function(p)
            return compId[p] == bestComp
        end, work)
        local rg, _, rgIn = findConnectedPolyNear(tile, rawTo.x, rawTo.y, rawTo.z, maxDist, function(p)
            return compId[p] == bestComp
        end, work)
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

local function filterGoalLayers(gLayers, gTile, sTile, sPoly, sz, fromIndoors, preferUnderground)
    if not gLayers or #gLayers == 0 then return gLayers end
    local compId = gTile._compId
    local compMain = gTile._compMain
    local compPortals = gTile._compPortals
    local sCompId = (sTile == gTile and compId) and compId[sPoly] or nil
    local hasConnectedInside = false
    for li = 1, #gLayers do
        local layer = gLayers[li]
        if layer.inside then
            local cid = compId and compId[layer.poly]
            if cid and ((compMain and compMain[cid]) or (compPortals and (compPortals[cid] or 0) > 0) or (sCompId and cid == sCompId)) then
                hasConnectedInside = true
                break
            end
        end
    end
    if not hasConnectedInside then return gLayers end
    local filtered = {}
    for li = 1, #gLayers do
        local layer = gLayers[li]
        if layer.inside then
            filtered[#filtered + 1] = layer
        elseif fromIndoors == true and abs(layer.z - sz) <= 12.0 and layer.edgeDist <= 12.0 then
            filtered[#filtered + 1] = layer
        elseif preferUnderground == true and (
            (layer.edgeDist <= 8.0 and gTile.pArea and gTile.pArea[layer.poly] == AREA_INDOOR)
            or layer.edgeDist <= 4.0
        ) then
            local cid = compId and compId[layer.poly]
            if cid and ((compMain and compMain[cid]) or (compPortals and (compPortals[cid] or 0) > 0) or (sCompId and cid == sCompId)) then
                filtered[#filtered + 1] = layer
            end
        end
    end
    if #filtered > 1 and gTile.pArea then
        local lowestFlatZ = huge
        for li = 1, #filtered do
            local layer = filtered[li]
            if layer.inside then
                local a = gTile.pArea[layer.poly]
                if (a == AREA_INDOOR or a == AREA_ROAD or a == AREA_GROUND) and layer.z < lowestFlatZ then
                    lowestFlatZ = layer.z
                end
            end
        end
        if lowestFlatZ < huge then
            local noRoof = {}
            for li = 1, #filtered do
                local layer = filtered[li]
                local a = gTile.pArea[layer.poly]
                if not (a == AREA_ROUGH and layer.z >= lowestFlatZ + 3.0) then
                    noRoof[#noRoof + 1] = layer
                end
            end
            if #noRoof > 0 then filtered = noRoof end
        end
    end
    if #filtered > 1 and gTile.pArea then
        local lowestZ, highestZ = huge, -huge
        local lowestWmoZ = huge
        local highestGroundZ = -huge
        for li = 1, #filtered do
            local layer = filtered[li]
            local a = gTile.pArea[layer.poly]
            if layer.inside or (a == AREA_INDOOR and layer.edgeDist <= 8.0) or layer.edgeDist <= 4.0 then
                if layer.z < lowestZ then lowestZ = layer.z end
                if layer.z > highestZ then highestZ = layer.z end
                if layer.inside and a == AREA_INDOOR and layer.z < lowestWmoZ then
                    lowestWmoZ = layer.z
                elseif layer.inside and (a == AREA_GROUND or a == AREA_ROAD or a == AREA_ROUGH) and layer.z > highestGroundZ then
                    highestGroundZ = layer.z
                end
            end
        end
        local stackedGap = (lowestZ < huge and highestZ > -huge) and (highestZ - lowestZ) or 0
        if preferUnderground == true and stackedGap >= 8.0 then
            local ugOnly = {}
            for li = 1, #filtered do
                local layer = filtered[li]
                local a = gTile.pArea[layer.poly]
                if not ((a == AREA_GROUND or a == AREA_ROAD or a == AREA_ROUGH) and layer.z >= lowestZ + 8.0) then
                    ugOnly[#ugOnly + 1] = layer
                end
            end
            if #ugOnly > 0 then filtered = ugOnly end
        elseif preferUnderground == false and stackedGap >= 12.0 and highestGroundZ > -huge then
            local outOnly = {}
            for li = 1, #filtered do
                local layer = filtered[li]
                if not (layer.z <= highestGroundZ - 12.0) then
                    outOnly[#outOnly + 1] = layer
                end
            end
            if #outOnly > 0 then filtered = outOnly end
        elseif preferUnderground == nil and lowestWmoZ < huge and highestGroundZ >= lowestWmoZ + 15.0 then
            local deepCave = {}
            for li = 1, #filtered do
                local layer = filtered[li]
                local a = gTile.pArea[layer.poly]
                if not ((a == AREA_GROUND or a == AREA_ROAD or a == AREA_ROUGH) and layer.z >= lowestWmoZ + 15.0) then
                    deepCave[#deepCave + 1] = layer
                end
            end
            if #deepCave > 0 then filtered = deepCave end
        end
    end
    return (#filtered > 0) and filtered or gLayers
end

function ChronoNav.InspectVerticalLayers(world, x, y, cachedOnly)
    if type(world) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    local tx, ty = ChronoNav.WorldToTile(x, y)
    if cachedOnly ~= false and ChronoNav.IsTileCached and not ChronoNav.IsTileCached(world, tx, ty) then
        return nil
    end
    local tile = ChronoNav.GetTile(world, tx, ty)
    if not tile then return nil end
    local layers = findVerticalLayerPolys(tile, x, y, 12.0, 5.0, ChronoNav._activeHier)
    if not layers or #layers == 0 then return nil end
    local pArea = tile.pArea
    local lowestWmoZ, highestWmoZ = huge, -huge
    local lowestGroundZ, highestGroundZ = huge, -huge
    local lowestAnyZ, highestAnyZ = huge, -huge
    local nInsideLayers = 0
    local nNearLayers = 0
    for li = 1, #layers do
        local layer = layers[li]
        local a = pArea and pArea[layer.poly]
        if layer.inside or layer.edgeDist <= 4.0 then
            nNearLayers = nNearLayers + 1
            if layer.z < lowestAnyZ then lowestAnyZ = layer.z end
            if layer.z > highestAnyZ then highestAnyZ = layer.z end
        end
        if layer.inside then
            nInsideLayers = nInsideLayers + 1
        end
        if a == AREA_INDOOR and (layer.inside or layer.edgeDist <= 8.0) then
            if layer.z < lowestWmoZ then lowestWmoZ = layer.z end
            if layer.z > highestWmoZ then highestWmoZ = layer.z end
        elseif layer.inside and (a == AREA_GROUND or a == AREA_ROAD or a == AREA_ROUGH) then
            if layer.z < lowestGroundZ then lowestGroundZ = layer.z end
            if layer.z > highestGroundZ then highestGroundZ = layer.z end
        end
    end
    local hasWmo = (lowestWmoZ < huge)
    local hasGround = (highestGroundZ > -huge)
    local stackedCave = (nInsideLayers >= 2 or nNearLayers >= 2 or hasWmo) and hasGround and lowestAnyZ < huge and ((highestAnyZ - lowestAnyZ) >= 12.0)
    local hasWmoUnder = (hasWmo and hasGround and ((highestGroundZ - lowestWmoZ) >= 12.0)) or stackedCave
    local pureOutdoor = (not hasWmo) and (not stackedCave) and hasGround
    return {
        hasWmo = hasWmo or stackedCave,
        hasGround = hasGround,
        hasWmoUnder = hasWmoUnder,
        pureOutdoor = pureOutdoor,
        lowestWmoZ = (hasWmo and lowestWmoZ) or (stackedCave and lowestAnyZ) or nil,
        highestWmoZ = (hasWmo and highestWmoZ) or (stackedCave and lowestAnyZ) or nil,
        groundZ = hasGround and highestGroundZ or nil,
        nLayers = #layers,
    }
end

function ChronoNav.Route(world, from, to, options, work)
    if not from or not to or not from.x or not from.y or not to.x or not to.y then
        return { state = "unavailable", reason = "args" }
    end
    local styleIdx, weights, weightsKey, minW = selectStyle(options)
    local avoidHubs, hubKey = filterActiveHubs(options, from.x, from.y, to.x, to.y)
    if hubKey ~= "" then weightsKey = weightsKey .. hubKey end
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

    local fromIndoors = nil
    if type(from.indoors) == "boolean" then fromIndoors = from.indoors end
    local prevPoly = nil
    local ls = ChronoNav._lastStart
    if ls and ls.world == world and ls.tk == sTk and ((from.x - ls.x) ^ 2 + (from.y - ls.y) ^ 2) <= 100 then
        prevPoly = ls.poly
    end
    local sPoly = findNearestPoly(sTile, from.x, from.y, from.z, 10, hier, fromIndoors, prevPoly, work)
    local gPoly = findNearestPoly(gTile, to.x, to.y, to.z, 10, hier, nil, nil, work)
    if not sPoly or not gPoly then
        return { state = "no_path", reason = "surface" }
    end

    local sx, sy = from.x, from.y
    local gx, gy = to.x, to.y
    local _, scpx, scpy, sInside = closestPointOnPoly2D(sTile, sPoly, sx, sy)
    if not sInside then
        sx, sy = scpx, scpy
    end
    local sz = from.z or interpPolyZ(sTile, sPoly, sx, sy)
    ChronoNav._lastStart = { world = world, tk = sTk, x = sx, y = sy, z = sz, poly = sPoly }
    local gz = to.z or interpPolyZ(gTile, gPoly, gx, gy)
    local gLayers = (to.z == nil) and findVerticalLayerPolys(gTile, to.x, to.y, 12.0, 5.0, hier, work) or nil
    if gLayers then
        gLayers = filterGoalLayers(gLayers, gTile, sTile, sPoly, sz, fromIndoors, to.preferUnderground)
        if #gLayers == 1 then
            gPoly = gLayers[1].poly
            if gLayers[1].inside then
                gz = interpPolyZ(gTile, gPoly, gx, gy)
            else
                gx, gy = gLayers[1].cpx, gLayers[1].cpy
                gz = interpPolyZ(gTile, gPoly, gx, gy)
            end
        end
    end
    if not (gLayers and #gLayers >= 2) then
        local _, gcpx, gcpy, gInside = closestPointOnPoly2D(gTile, gPoly, gx, gy)
        if not gInside then
            gx, gy = gcpx, gcpy
            gz = to.z or interpPolyZ(gTile, gPoly, gx, gy)
        end
    end

    -- Fast path: same ADT tile (try direct polygon A* first; fall through to portal/lift graph if tile has lifts)
    if sTk == gTk then
        if gLayers and #gLayers >= 2 then
            table.sort(gLayers, function(a, b) return abs(a.z - sz) < abs(b.z - sz) end)
            local bestPath, bestLayerCost, bestScore, bestLayer, totalExp = nil, huge, huge, nil, 0
            for li = 1, #gLayers do
                local layer = gLayers[li]
                local snapPen = layer.edgeDist * 1.5
                local cutoff = (bestScore < huge) and (bestScore - snapPen) or nil
                if not cutoff or cutoff > 0 then
                    local lgx = layer.inside and gx or layer.cpx
                    local lgy = layer.inside and gy or layer.cpy
                    local lgz = interpPolyZ(gTile, layer.poly, lgx, lgy)
                    local lp, lc, le = localAStar(sTile, sPoly, layer.poly, weights, minW, work, cutoff, sx, sy, sz, lgx, lgy, lgz, avoidHubs)
                    totalExp = totalExp + (le or 0)
                    if lp and (lc + snapPen) < bestScore then
                        bestPath = lp
                        bestLayerCost = lc
                        bestScore = lc + snapPen
                        bestLayer = layer
                    end
                end
            end
            if bestPath and bestLayer then
                gPoly = bestLayer.poly
                if bestLayer.inside then
                    gz = interpPolyZ(gTile, gPoly, gx, gy)
                else
                    gx, gy = bestLayer.cpx, bestLayer.cpy
                    gz = interpPolyZ(gTile, gPoly, gx, gy)
                end
                return finishSameTile(sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, bestPath, bestLayerCost, totalExp, weights, work)
            end
        end
        local polyPath, cost, exp = localAStar(sTile, sPoly, gPoly, weights, minW, work, nil, sx, sy, sz, gx, gy, gz, avoidHubs)
        if polyPath then
            return finishSameTile(sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, exp, weights, work)
        end
        if not hier and ChronoNav.HasMapData(world) then
            hier = ChronoNav.GetHierarchy(world, work)
            if hier then ChronoNav._activeHier = hier end
        end
        local tryLiftPortal = hier and hasLiftPortal(hier, sTk)
        if not tryLiftPortal then
            local rs, rg, nsx, nsy, nsz, ngx, ngy, ngz = recoverSameTileEndpoints(
                sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, from, to, 48, work
            )
            if rs and rg then
                local exp2
                polyPath, cost, exp2 = localAStar(sTile, rs, rg, weights, minW, work, nil, nsx, nsy, nsz, ngx, ngy, ngz, avoidHubs)
                exp = exp + exp2
                if polyPath then
                    sx, sy, sz, gx, gy, gz = nsx, nsy, nsz, ngx, ngy, ngz
                    return finishSameTile(sTile, rs, rg, sx, sy, sz, gx, gy, gz, polyPath, cost, exp, weights, work)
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

    local multiLayerGoal = (to.z == nil) and gLayers and (#gLayers >= 2)
    local ugTag = (type(to.preferUnderground) == "boolean") and (to.preferUnderground and ":ug1" or ":ug0") or ""
    local ck = multiLayerGoal
        and (world .. ":" .. sTk .. ":" .. gTk .. ":" .. sPoly .. ":ml:" .. floor(gx + 0.5) .. ":" .. floor(gy + 0.5) .. ":" .. weightsKey .. ugTag)
        or (world .. ":" .. sTk .. ":" .. gTk .. ":" .. sPoly .. ":" .. gPoly .. ":" .. weightsKey .. ugTag)
    local cHit = chainCache[ck]
    local sCosts, gCosts, sExp, gExp, chain, bestCost, portalExp
    if cHit and (sx - cHit.sx) ^ 2 + (sy - cHit.sy) ^ 2 <= 16 and (gx - cHit.gx) ^ 2 + (gy - cHit.gy) ^ 2 <= 16 then
        chainSerial = chainSerial + 1
        cHit._stamp = chainSerial
        chain, bestCost, portalExp = cHit.chain, cHit.cost, 0
        sExp, gExp = 0, 0
        sCosts, gCosts = cHit.sCosts, cHit.gCosts
        if cHit.gPoly then
            gPoly = cHit.gPoly
            gx = cHit.winGx or gx
            gy = cHit.winGy or gy
            gz = cHit.winGz or gz
        end
    else
        sCosts, sExp = connectEndpointToPortals(world, sTile, sPoly, sx, sy, sz, weights, weightsKey, sPortals, hier, work, avoidHubs)
        local gOwner = nil
        if multiLayerGoal then
            gCosts = {}
            gExp = 0
            gOwner = {}
            for li = 1, #gLayers do
                local layer = gLayers[li]
                local lgx = layer.inside and gx or layer.cpx
                local lgy = layer.inside and gy or layer.cpy
                local lgz = interpPolyZ(gTile, layer.poly, lgx, lgy)
                local lc, le = connectEndpointToPortals(world, gTile, layer.poly, lgx, lgy, lgz, weights, weightsKey, gPortals, hier, work, avoidHubs)
                gExp = gExp + (le or 0)
                local snapPen = layer.edgeDist * 1.5
                for pid, c in pairs(lc) do
                    local adj = c + snapPen
                    if not gCosts[pid] or adj < gCosts[pid] then
                        gCosts[pid] = adj
                        gOwner[pid] = layer
                    end
                end
            end
        else
            gCosts, gExp = connectEndpointToPortals(world, gTile, gPoly, gx, gy, gz, weights, weightsKey, gPortals, hier, work, avoidHubs)
        end
        chain, bestCost, portalExp = nil, huge, 0
        if next(sCosts) and next(gCosts) then
            chain, bestCost, portalExp = runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work, nil, weights, minW, avoidHubs)
        end
        local rawGx, rawGy = gx, gy
        if chain and gOwner then
            local winLayer = gOwner[chain[#chain]]
            if winLayer then
                gPoly = winLayer.poly
                if winLayer.inside then
                    gz = interpPolyZ(gTile, gPoly, gx, gy)
                else
                    gx, gy = winLayer.cpx, winLayer.cpy
                    gz = interpPolyZ(gTile, gPoly, gx, gy)
                end
            end
        end
        if chain then
            chainSerial = chainSerial + 1
            chainCache[ck] = {
                sx = sx, sy = sy, gx = rawGx, gy = rawGy,
                gPoly = gPoly, winGx = gx, winGy = gy, winGz = gz,
                chain = chain, cost = bestCost, sCosts = sCosts, gCosts = gCosts, _stamp = chainSerial,
            }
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
        ensureHierComps(hier, work)
        local changed = false
        if not hasMainCompPortal(sCosts, hier, sTk) then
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
        if not hasMainCompPortal(gCosts, hier, gTk) then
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
                local polyPath, cost, exp = localAStar(sTile, sPoly, gPoly, weights, minW, work, nil, sx, sy, sz, gx, gy, gz, avoidHubs)
                if polyPath then
                    return finishSameTile(sTile, sPoly, gPoly, sx, sy, sz, gx, gy, gz, polyPath, cost, sExp + gExp + exp, weights, work)
                end
            end
            if next(sCosts) and next(gCosts) then
                local pExp2
                chain, bestCost, pExp2 = runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work, nil, weights, minW, avoidHubs)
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
    if work then work() end
    local pts0, exp0 = getRefinedLeg(world, sTile, sPoly, pPoly[firstP], weightsKey, weights, minW,
        { x = sx, y = sy, z = sz }, { x = px[firstP], y = py[firstP], z = pz[firstP] }, work, avoidHubs)
    localExp = localExp + exp0
    appendLeg(pts0)

    for i = 1, #chain - 1 do
        local a, b = chain[i], chain[i + 1]
        if pTx[a] == pTx[b] and pTy[a] == pTy[b] then
            if pArea[a] == AREA_LIFT and pArea[b] == AREA_LIFT and abs(pz[a] - pz[b]) > 15 then
                out[#out + 1] = { x = px[a], y = py[a], z = pz[a], mode = "lift" }
                out[#out + 1] = { x = px[b], y = py[b], z = pz[b], mode = "lift" }
            else
                if work then work() end
                local legTile = ChronoNav.GetTile(world, pTx[a], pTy[a], work)
                if legTile then
                    tilesCrossed = tilesCrossed + 1
                    local pts, exp, cached = getRefinedLeg(world, legTile, pPoly[a], pPoly[b], weightsKey, weights, minW,
                        { x = px[a], y = py[a], z = pz[a] }, { x = px[b], y = py[b], z = pz[b] }, work, avoidHubs)
                    localExp = localExp + exp
                    if cached then corridorHits = corridorHits + 1 end
                    appendLeg(pts)
                end
            end
        end
    end

    local lastP = chain[#chain]
    if sTk ~= gTk then tilesCrossed = tilesCrossed + 1 end
    if work then work() end
    local ptsN, expN = getRefinedLeg(world, gTile, pPoly[lastP], gPoly, weightsKey, weights, minW,
        { x = px[lastP], y = py[lastP], z = pz[lastP] }, { x = gx, y = gy, z = gz }, work, avoidHubs)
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

-- ---------- Zero-Tile-Decode Macro-Distance API (CNH1 G_portal + O(16) ALT Lower Bound) ----------
local MAX_MACRO_CACHE = 4096
local macroCache = {}
local macroOrder = {}
local macroSerial = 0

local function findNearestMacroPortal(hier, tx, ty, x, y, z, pComp, mainComp)
    local tk = tx .. "_" .. ty
    local portals = hier.tilePortals[tk]
    if not portals or #portals == 0 then
        local bestPid, bestD2 = nil, 180 * 180
        local px, py = hier.px, hier.py
        for dx = -1, 1 do
            for dy = -1, 1 do
                if dx ~= 0 or dy ~= 0 then
                    local np = hier.tilePortals[(tx + dx) .. "_" .. (ty + dy)]
                    if np then
                        for i = 1, #np do
                            local pid = np[i]
                            local ex, ey = px[pid] - x, py[pid] - y
                            local d2 = ex * ex + ey * ey
                            if d2 < bestD2 then
                                bestD2 = d2
                                bestPid = pid
                            end
                        end
                    end
                end
            end
        end
        if bestPid then return bestPid, sqrt(bestD2) end
        return nil, nil
    end
    local px, py, pz = hier.px, hier.py, hier.pz
    local isLift = hasLiftPortal(hier, tk)
    local bestPref, bestPrefD2 = nil, huge
    local bestAny, bestAnyD2 = nil, huge
    for i = 1, #portals do
        local pid = portals[i]
        local ex, ey = px[pid] - x, py[pid] - y
        local d2 = ex * ex + ey * ey
        if d2 < bestAnyD2 then
            bestAnyD2 = d2
            bestAny = pid
        end
        local pref = false
        if isLift and type(z) == "number" then
            pref = abs(pz[pid] - z) <= 35
        elseif pComp then
            pref = (pComp[pid] == mainComp)
        end
        if pref and d2 < bestPrefD2 then
            bestPrefD2 = d2
            bestPref = pid
        end
    end
    if bestPref then return bestPref, sqrt(bestPrefD2) end
    if bestAny then return bestAny, sqrt(bestAnyD2) end
    return nil, nil
end

local EXACT_CONNECT_TILES = {
    [0] = {
        ["31_48"] = true, ["30_48"] = true, ["31_47"] = true, -- Stormwind
        ["34_41"] = true, ["33_41"] = true, ["33_40"] = true, -- Ironforge
        ["31_28"] = true, ["31_29"] = true,                   -- Undercity
    },
    [1] = {
        ["40_28"] = true, ["40_29"] = true,                   -- Orgrimmar
        ["31_34"] = true, ["32_33"] = true,                   -- Thunder Bluff
        ["27_13"] = true,                                     -- Darnassus
        ["35_40"] = true,                                     -- Thousand Needles Great Lift
    },
}

local function isExactConnectTile(world, hier, tk)
    local t = EXACT_CONNECT_TILES[world]
    if t and t[tk] then return true end
    return hasLiftPortal(hier, tk)
end

local function makeEpKey(world, tk, styleIdx, x, y, z, isLift)
    local zBand = (isLift and type(z) == "number") and floor(z / 25 + 0.5) or 0
    return world .. ":" .. tk .. ":" .. tostring(styleIdx) .. ":"
        .. floor(x / 16 + 0.5) .. "," .. floor(y / 16 + 0.5) .. "," .. zBand
end

local function lookupPrebakedPair(key)
    local tbl = _G.ChronoNavMacroHubs
    local pairsTbl = tbl and tbl.pairs
    if not pairsTbl then return nil, nil end
    local entry = pairsTbl[key]
    if entry == nil then return nil, nil end
    if entry == false then
        return false, { disconnected = true, prebaked = true }
    end
    if type(entry) == "table" then
        return entry[1], { geomYards = entry[2], prebaked = true }
    end
    return nil, nil
end

local _poiDistCache = {}
local _poiDistMissing = {}
local POI_CELL = 64
local function poiCellKey(x, y, z, isLift, cellSize)
    local cs = cellSize or POI_CELL
    local cx = floor(x / cs + 0.5)
    local cy = floor(y / cs + 0.5)
    if cx < -2048 or cx > 2047 or cy < -2048 or cy > 2047 then return nil end
    local zb = 0
    if isLift and type(z) == "number" then
        zb = floor(z / 25 + 0.5)
        if zb < -32 then zb = -32 elseif zb > 31 then zb = 31 end
    end
    return ((cx + 2048) * 4096 + (cy + 2048)) * 64 + (zb + 32)
end

local function readU16BE(s, p)
    local a, b = string.byte(s, p, p + 1)
    return a * 256 + b
end

local function readU32BE(s, p)
    local a, b, c, d = string.byte(s, p, p + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

local function getPoiDistMap(world, work)
    local cached = _poiDistCache[world]
    if cached then return cached end
    if _poiDistMissing[world] then return nil end
    local root = _G.ChronoNavData
    local pd = root and root._poiDist
    local maps = pd and pd.maps
    if type(maps) ~= "table" then
        return nil
    end
    local b64 = maps[world]
    if type(b64) ~= "string" or #b64 == 0 then
        _poiDistMissing[world] = true
        return nil
    end
    local decFn = ChronoNav._DecompressPayload or ChronoNav._DecompressBase64Zlib
    if type(decFn) ~= "function" then
        return nil
    end
    local raw = decFn(b64)
    if work then work() end
    if type(raw) ~= "string" or #raw < 6 then
        _poiDistMissing[world] = true
        return nil
    end
    local nodeCount = readU16BE(raw, 1)
    local edgeCount = readU32BE(raw, 3)
    local nodeBase = 7
    local offBase = nodeBase + nodeCount * 6
    local edgeBase = offBase + (nodeCount + 1) * 4
    if #raw < edgeBase + edgeCount * 8 - 1 then
        _poiDistMissing[world] = true
        return nil
    end
    local nodeByCell = {}
    for u = 1, nodeCount do
        if work and u % 384 == 0 then work() end
        local np = nodeBase + (u - 1) * 6
        local cx = readU16BE(raw, np) - 32768
        local cy = readU16BE(raw, np + 2) - 32768
        local zb = string.byte(raw, np + 4) - 128
        local ck = ((cx + 2048) * 4096 + (cy + 2048)) * 64 + (zb + 32)
        nodeByCell[ck] = u
    end
    local off = {}
    for u = 1, nodeCount + 1 do
        if work and u % 384 == 0 then work() end
        off[u] = readU32BE(raw, offBase + (u - 1) * 4)
    end
    local cellSize = (pd and type(pd.cellSize) == "number" and pd.cellSize > 0) and pd.cellSize or POI_CELL
    cached = { raw = raw, cellSize = cellSize, nodeCount = nodeCount, edgeCount = edgeCount, nodeByCell = nodeByCell, off = off, edgeBase = edgeBase }
    _poiDistCache[world] = cached
    return cached
end

local function lookupPrebakedPoiPair(world, styleIdx, waterWalk, aq, sx, sy, sz, sLift, gx, gy, gz, gLift, work)
    if waterWalk or aq or styleIdx < 1 or styleIdx > 3 then return nil, nil end
    local m = getPoiDistMap(world, work)
    if not m then return nil, nil end
    local ckA = poiCellKey(sx, sy, sz, sLift, m.cellSize)
    local ckB = poiCellKey(gx, gy, gz, gLift, m.cellSize)
    if not ckA or not ckB then return nil, nil end
    local u = m.nodeByCell[ckA]
    local v = m.nodeByCell[ckB]
    if not u or not v or u == v then return nil, nil end
    if u > v then u, v = v, u end
    local lo = m.off[u]
    local hi = m.off[u + 1] - 1
    if lo > hi then return nil, nil end
    local raw = m.raw
    local edgeBase = m.edgeBase
    while lo <= hi do
        local mid = floor((lo + hi) * 0.5)
        local ep = edgeBase + (mid - 1) * 8
        local ev = readU16BE(raw, ep)
        if ev == v then
            local dv = readU16BE(raw, ep + styleIdx * 2)
            if dv == 0 then
                return false, { disconnected = true, prebakedPoi = true }
            elseif dv == 65535 then
                return nil, nil
            end
            return dv, { geomYards = dv, prebakedPoi = true }
        elseif ev < v then
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    return nil, nil
end

local function lookupPrebakedEp(hier, world, tk, styleIdx, x, y, z, isLift, pComp)
    local tbl = _G.ChronoNavMacroHubs
    local epTbl = tbl and tbl.ep
    if not epTbl then return nil end
    local flat = epTbl[makeEpKey(world, tk, styleIdx, x, y, z, isLift)]
    if type(flat) ~= "table" or #flat < 2 then return nil end
    local px, py = hier.px, hier.py
    local costs, rawDist, compSet = {}, {}, {}
    for i = 1, #flat, 2 do
        local pid = flat[i]
        local wCost = flat[i + 1]
        if pid and wCost and px[pid] then
            costs[pid] = wCost
            local ex, ey = px[pid] - x, py[pid] - y
            local eu = sqrt(ex * ex + ey * ey)
            rawDist[pid] = max(eu, wCost * 0.82)
            local c = pComp and pComp[pid]
            if c then compSet[c] = true end
        end
    end
    if next(costs) then
        return costs, rawDist, compSet
    end
    return nil
end

local function resolveExactStyleIdx(weightsKey)
    if weightsKey == "s2" then return 2 end
    if weightsKey == "s3" then return 3 end
    if weightsKey == "s4" then return 4 end
    return 1
end

local function getTileIntraComps(hier, tk, tx, ty, portals, work)
    local cache = hier._intraComp
    if not cache then
        cache = {}
        hier._intraComp = cache
    end
    local entry = cache[tk]
    if entry then return entry.ic, entry.icSize end
    local ic, icSize = {}, {}
    local pTx, pTy = hier.pTx, hier.pTy
    local eStart, eEnd = hier.eStart, hier.eEnd
    local raw = hier.raw
    local eToB0, eToB1, eToB2, eToB3 = hier.eToB0, hier.eToB1, hier.eToB2, hier.eToB3
    local cid = 0
    local steps = 0
    for i = 1, #portals do
        local start = portals[i]
        if not ic[start] then
            cid = cid + 1
            ic[start] = cid
            local q = { start }
            local qi, qn = 1, 1
            while qi <= qn do
                local u = q[qi]
                qi = qi + 1
                steps = steps + 1
                if work and steps % 512 == 0 then work() end
                for ei = eStart[u], eEnd[u] do
                    local off = ei - 1
                    local zz = byte(raw, eToB0 + off)
                        + byte(raw, eToB1 + off) * 256
                        + byte(raw, eToB2 + off) * 65536
                        + byte(raw, eToB3 + off) * 16777216
                    local delta = (zz % 2 == 0) and (zz * 0.5) or (-(zz + 1) * 0.5)
                    local nb = u + delta
                    if pTx[nb] == tx and pTy[nb] == ty and not ic[nb] then
                        ic[nb] = cid
                        qn = qn + 1
                        q[qn] = nb
                    end
                end
            end
            icSize[cid] = qn
        end
    end
    cache[tk] = { ic = ic, icSize = icSize }
    return ic, icSize
end

local function connectMacroPortals(world, hier, tx, ty, x, y, z, weights, weightsKey, work)
    local tk = tx .. "_" .. ty
    local portals = hier.tilePortals[tk]
    local px, py, pz = hier.px, hier.py, hier.pz
    local pComp = ensureHierComps(hier, work)
    local mainComp = getTileMainHierComp(hier, tk, work)
    local wGround = (weights and weights[AREA_GROUND]) or 1.0
    local isLift = hasLiftPortal(hier, tk)

    -- Exact pre-baked or epCache-backed tile polygon connect on walled capitals & multi-floor lift tiles
    if isExactConnectTile(world, hier, tk) and portals and #portals > 0 then
        local styleIdx = resolveExactStyleIdx(weightsKey)
        local pbC, pbR, pbS = lookupPrebakedEp(hier, world, tk, styleIdx, x, y, z, isLift, pComp)
        if pbC then
            return pbC, pbR, pbS
        end
        local liveSync = (work == nil) and CR and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
        local tile = (not liveSync or (ChronoNav.IsTileCached and ChronoNav.IsTileCached(world, tx, ty)))
            and ChronoNav.GetTile(world, tx, ty, work) or nil
        if tile then
            local poly = findNearestPoly(tile, x, y, z, z and 10 or nil, hier, nil, nil, work)
            if poly then
                local sz = z or interpPolyZ(tile, poly, x, y)
                local epOut = connectEndpointToPortals(world, tile, poly, x, y, sz, weights, weightsKey, portals, hier, work)
                if epOut and next(epOut) and not hasMainCompPortal(epOut, hier, tk) and not (isLift and type(z) == "number") then
                    local nsTile, nsTk, nsPoly, nsx, nsy, nsz = snapEndpointToMainComp(
                        world, tile, tk, tx, ty, x, y, z, hier, 48, work
                    )
                    if nsPoly and nsTk == tk then
                        local ep2 = connectEndpointToPortals(world, nsTile, nsPoly, nsx, nsy, nsz, weights, weightsKey, portals, hier, work)
                        if ep2 and next(ep2) then
                            epOut = ep2
                            x, y = nsx, nsy
                        end
                    end
                end
                if epOut and next(epOut) then
                    local costs, rawDist, compSet = {}, {}, {}
                    for pid, wCost in pairs(epOut) do
                        costs[pid] = wCost
                        local ex, ey = px[pid] - x, py[pid] - y
                        local eu = sqrt(ex * ex + ey * ey)
                        rawDist[pid] = max(eu, wCost * 0.82)
                        local c = pComp and pComp[pid]
                        if c then compSet[c] = true end
                    end
                    return costs, rawDist, compSet
                end
            end
        end
    end

    local costs, rawDist, compSet = {}, {}, {}
    local found = false

    if not portals or #portals == 0 then
        local maxD2 = 180 * 180
        for dx = -1, 1 do
            for dy = -1, 1 do
                if dx ~= 0 or dy ~= 0 then
                    local np = hier.tilePortals[(tx + dx) .. "_" .. (ty + dy)]
                    if np then
                        for i = 1, #np do
                            local pid = np[i]
                            local ex, ey = px[pid] - x, py[pid] - y
                            local d2 = ex * ex + ey * ey
                            if d2 <= maxD2 then
                                local d = sqrt(d2)
                                rawDist[pid] = d
                                costs[pid] = d * wGround
                                local c = pComp and pComp[pid]
                                if c then compSet[c] = true end
                                found = true
                            end
                        end
                    end
                end
            end
        end
        if not found then return nil, nil, nil end
        return costs, rawDist, compSet
    end

    if isLift and type(z) == "number" then
        for i = 1, #portals do
            local pid = portals[i]
            if abs(pz[pid] - z) <= 35 then
                local ex, ey = px[pid] - x, py[pid] - y
                local d = sqrt(ex * ex + ey * ey)
                rawDist[pid] = d
                costs[pid] = d * wGround
                local c = pComp and pComp[pid]
                if c then compSet[c] = true end
                found = true
            end
        end
        if not found then
            -- Fallback to nearest 3D portal when z sits outside 35-yd layer band
            local bestPid, bestD3, bestD2 = nil, huge, huge
            for i = 1, #portals do
                local pid = portals[i]
                local ex, ey, ez = px[pid] - x, py[pid] - y, pz[pid] - z
                local d3 = ex * ex + ey * ey + ez * ez
                if d3 < bestD3 then
                    bestD3 = d3
                    bestD2 = ex * ex + ey * ey
                    bestPid = pid
                end
            end
            if bestPid then
                local d = sqrt(bestD2)
                rawDist[bestPid] = d
                costs[bestPid] = d * wGround
                local c = pComp and pComp[bestPid]
                if c then compSet[c] = true end
                found = true
            end
        end
    else
        local ic, icSize = getTileIntraComps(hier, tk, tx, ty, portals, work)
        local bestIC, bestScore = nil, huge
        local hasZ = type(z) == "number"
        for i = 1, #portals do
            local pid = portals[i]
            if not pComp or pComp[pid] == mainComp then
                local ex, ey = px[pid] - x, py[pid] - y
                local d = sqrt(ex * ex + ey * ey)
                local c = ic[pid]
                local sc = hasZ and (d + abs(pz[pid] - z) * 4.0) or (d - min(30, (icSize[c] or 1) * 3))
                if sc < bestScore then
                    bestScore = sc
                    bestIC = c
                end
            end
        end
        if bestIC then
            for i = 1, #portals do
                local pid = portals[i]
                if (not pComp or pComp[pid] == mainComp) and ic[pid] == bestIC then
                    local ex, ey = px[pid] - x, py[pid] - y
                    local d = sqrt(ex * ex + ey * ey)
                    rawDist[pid] = d
                    costs[pid] = d * wGround
                    local c = pComp and pComp[pid]
                    if c then compSet[c] = true end
                    found = true
                end
            end
        end
        if not found then
            for i = 1, #portals do
                local pid = portals[i]
                local ex, ey = px[pid] - x, py[pid] - y
                local d = sqrt(ex * ex + ey * ey)
                rawDist[pid] = d
                costs[pid] = d * wGround
                local c = pComp and pComp[pid]
                if c then compSet[c] = true end
                found = true
            end
        end
    end

    if not found then return nil, nil, nil end
    return costs, rawDist, compSet
end

local function avgPortalZ(hier, costs)
    local pz = hier and hier.pz
    if not pz or not costs then return nil end
    local sum, cnt = 0, 0
    for pid in pairs(costs) do
        local z = pz[pid]
        if type(z) == "number" then
            sum = sum + z
            cnt = cnt + 1
        end
    end
    if cnt == 0 then return nil end
    return sum / cnt
end

local function connectMacroPortalsNearZ(world, hier, tx, ty, x, y, targetZ, weights, work)
    local tk = tx .. "_" .. ty
    local portals = hier.tilePortals[tk]
    if not portals or #portals == 0 then return nil, nil, nil end
    local px, py, pz = hier.px, hier.py, hier.pz
    local pComp = ensureHierComps(hier, work)
    local mainComp = getTileMainHierComp(hier, tk, work)
    local wGround = (weights and weights[AREA_GROUND]) or 1.0
    local ic, icSize = getTileIntraComps(hier, tk, tx, ty, portals, work)
    local bestIC, bestScore = nil, huge
    for i = 1, #portals do
        local pid = portals[i]
        if not pComp or pComp[pid] == mainComp then
            local dz = abs(pz[pid] - targetZ)
            if dz <= 180 then
                local ex, ey = px[pid] - x, py[pid] - y
                local d = sqrt(ex * ex + ey * ey)
                local c = ic[pid]
                local sc = d + dz * 4.0 - min(30, (icSize[c] or 1) * 3)
                if sc < bestScore then
                    bestScore = sc
                    bestIC = c
                end
            end
        end
    end
    if not bestIC then return nil, nil, nil end
    local costs, rawDist, compSet = {}, {}, {}
    local found = false
    for i = 1, #portals do
        local pid = portals[i]
        if (not pComp or pComp[pid] == mainComp) and ic[pid] == bestIC then
            local ex, ey = px[pid] - x, py[pid] - y
            local d = sqrt(ex * ex + ey * ey)
            rawDist[pid] = d
            costs[pid] = d * wGround
            local c = pComp and pComp[pid]
            if c then compSet[c] = true end
            found = true
        end
    end
    if not found then return nil, nil, nil end
    return costs, rawDist, compSet
end

local function hasSharedComp(aSet, bSet)
    if not aSet or not bSet then return true end
    for cid in pairs(aSet) do
        if bSet[cid] then return true end
    end
    return false
end

local function measureChainTravelYards(hier, chain, sRawDist, gRawDist, waterWalk, hasAquaticForm)
    local raw = hier.raw
    local px, py, pz, pArea = hier.px, hier.py, hier.pz, hier.pArea
    local eStart, eEnd = hier.eStart, hier.eEnd
    local eToB0, eToB1, eToB2, eToB3 = hier.eToB0, hier.eToB1, hier.eToB2, hier.eToB3
    local physCol = waterWalk and 4 or 3
    local eWLoP, eWHiP = hier.eWLo[physCol], hier.eWHi[physCol]
    local startEnd = (sRawDist[chain[1]] or 0) + (gRawDist[chain[#chain]] or 0)
    local travelTotal = startEnd
    local geomTotal = startEnd
    for i = 1, #chain - 1 do
        local u = chain[i]
        local v = chain[i + 1]
        local dx, dy, dz = px[v] - px[u], py[v] - py[u], pz[v] - pz[u]
        local eu = sqrt(dx * dx + dy * dy + dz * dz)
        local hopW = nil
        for ei = eStart[u], eEnd[u] do
            local off = ei - 1
            local zz = byte(raw, eToB0 + off)
                + byte(raw, eToB1 + off) * 256
                + byte(raw, eToB2 + off) * 65536
                + byte(raw, eToB3 + off) * 16777216
            local nbr = u + ((zz % 2 == 0) and (zz * 0.5) or (-(zz + 1) * 0.5))
            if nbr == v then
                local w = (byte(raw, eWLoP + off) + byte(raw, eWHiP + off) * 256) * 0.5
                if not hopW or w < hopW then hopW = w end
            end
        end
        if not hopW then
            travelTotal = travelTotal + eu
            geomTotal = geomTotal + eu
        elseif pArea[u] == AREA_LIFT and pArea[v] == AREA_LIFT and abs(pz[u] - pz[v]) > 15 then
            travelTotal = travelTotal + hopW
            geomTotal = geomTotal + eu
        elseif not waterWalk and eu > 1 and hopW > eu * 4.0 then
            local swimPhys = max(eu, hopW * 0.125)
            travelTotal = travelTotal + swimPhys * (hasAquaticForm and 1.5 or 2.4)
            geomTotal = geomTotal + swimPhys
        else
            local landY = max(eu, hopW * 0.80)
            travelTotal = travelTotal + landY
            geomTotal = geomTotal + landY
        end
    end
    return travelTotal, geomTotal
end

local function makeMacroKey(world, sTag, sx, sy, sz, sLift, gx, gy, gz, gLift)
    local bxA, byA = floor(sx / 48 + 0.5), floor(sy / 48 + 0.5)
    local bxB, byB = floor(gx / 48 + 0.5), floor(gy / 48 + 0.5)
    local zA = (sLift and type(sz) == "number") and floor(sz / 25 + 0.5) or 0
    local zB = (gLift and type(gz) == "number") and floor(gz / 25 + 0.5) or 0
    if bxB < bxA or (bxB == bxA and (byB < byA or (byB == byA and zB < zA))) then
        bxA, bxB = bxB, bxA
        byA, byB = byB, byA
        zA, zB = zB, zA
    end
    if zA ~= 0 or zB ~= 0 then
        return world .. ":" .. sTag .. ":" .. bxA .. "," .. byA .. "," .. zA .. ":" .. bxB .. "," .. byB .. "," .. zB
    end
    return world .. ":" .. sTag .. ":" .. bxA .. "," .. byA .. ":" .. bxB .. "," .. byB
end

local function putMacroCache(key, val, meta)
    local prev = macroCache[key]
    macroSerial = macroSerial + 1
    macroCache[key] = { val = val, meta = meta, _stamp = macroSerial }
    if not prev then
        macroOrder[#macroOrder + 1] = key
        if #macroOrder > MAX_MACRO_CACHE then
            local oldestIdx, oldestStamp = 1, huge
            for i = 1, #macroOrder do
                local k = macroOrder[i]
                local c = macroCache[k]
                if c and c._stamp < oldestStamp then
                    oldestStamp = c._stamp
                    oldestIdx = i
                end
            end
            local oldK = table.remove(macroOrder, oldestIdx)
            if oldK then macroCache[oldK] = nil end
        end
    end
end

-- O(16) admissible terrain lower bound from CNH1 landmarks (zero heap, zero tile decode).
function ChronoNav.EstimateLowerBound(world, from, to, options)
    if not from or not to or not from.x or not from.y or not to.x or not to.y then
        return nil
    end
    local sx, sy = from.x, from.y
    local gx, gy = to.x, to.y
    local eu = sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy))
    if not ChronoNav.HasMapData(world) then return eu end
    local sched = _G.ChronoRoute and _G.ChronoRoute.BackgroundScheduler
    local liveSync = (sched and sched._onUpdateActive == true)
    if liveSync
        and not (ChronoNav._activeHier and ChronoNav._activeHier.mapId == world)
        and ChronoNav.IsHierarchyCached and not ChronoNav.IsHierarchyCached(world)
    then
        return eu
    end
    local hier = (ChronoNav._activeHier and ChronoNav._activeHier.mapId == world)
        and ChronoNav._activeHier
        or ChronoNav.GetHierarchy(world)
    if not hier or not hier.lmLo or not hier.nLM or hier.nLM <= 0 then
        return eu
    end
    local ftx, fty = ChronoNav.WorldToTile(sx, sy)
    local ttx, tty = ChronoNav.WorldToTile(gx, gy)
    if ftx == ttx and fty == tty then return eu end
    if liveSync and not hier._pComp then
        return eu
    end
    local pComp = ensureHierComps(hier)
    local sMainComp = getTileMainHierComp(hier, ftx .. "_" .. fty)
    local gMainComp = getTileMainHierComp(hier, ttx .. "_" .. tty)
    local pS, dS = findNearestMacroPortal(hier, ftx, fty, sx, sy, from.z, pComp, sMainComp)
    local pG, dG = findNearestMacroPortal(hier, ttx, tty, gx, gy, to.z, pComp, gMainComp)
    if not pS or not pG then return eu end
    if pS == pG then return eu end

    local raw = hier.raw
    local nP = hier.nP
    local lmLo, lmHi = hier.lmLo, hier.lmHi
    -- Provably admissible across all area weights (balanced AREA_SWIM = 9.0 -> 1/9 = 0.111)
    local lbScale = 0.11
    local bestLB = eu
    local snapPad = 2 + dS + dG
    for l = 0, hier.nLM - 1 do
        local base = l * nP
        local iS = base + pS - 1
        local iG = base + pG - 1
        local rawS = byte(raw, lmLo + iS) + byte(raw, lmHi + iS) * 256
        local rawG = byte(raw, lmLo + iG) + byte(raw, lmHi + iG) * 256
        if rawS < 65535 and rawG < 65535 then
            local lb = abs(rawS - rawG) * 2 * lbScale - snapPad
            if lb > bestLB then bestLB = lb end
        end
    end
    return bestLB
end

-- Zero-tile-decode G_portal macro distance estimator (symmetric 48-yd LRU cache).
-- Returns yards (number), false (proven disconnected), or nil (no coverage / search capped).
function ChronoNav.EstimateDistance(world, from, to, options, work)
    if not from or not to or not from.x or not from.y or not to.x or not to.y then
        return nil
    end
    if not ChronoNav.HasMapData(world) then return nil end
    local sx, sy, sz = from.x, from.y, from.z
    local gx, gy, gz = to.x, to.y, to.z
    local styleIdx, weights, weightsKey, minW = selectStyle(options)
    local waterWalk = (options and options.waterWalking == true) or false
    local aq = (options and options.hasAquaticForm == true) or false

    local hier = (ChronoNav._activeHier and ChronoNav._activeHier.mapId == world)
        and ChronoNav._activeHier
        or ChronoNav.GetHierarchy(world, work)
    if not hier then return nil end
    ChronoNav._activeHier = hier

    local ftx, fty = ChronoNav.WorldToTile(sx, sy)
    local ttx, tty = ChronoNav.WorldToTile(gx, gy)
    local sTk = ftx .. "_" .. fty
    local gTk = ttx .. "_" .. tty
    local sLift = hasLiftPortal(hier, sTk)
    local gLift = hasLiftPortal(hier, gTk)

    local sTag = tostring(styleIdx) .. (waterWalk and "W" or (aq and "A" or "N"))
    local key = makeMacroKey(world, sTag, sx, sy, sz, sLift, gx, gy, gz, gLift)

    local pbVal, pbMeta = lookupPrebakedPair(key)
    if pbVal ~= nil then
        return pbVal, pbMeta
    end

    local isSameSimpleTile = (sTk == gTk) and not (sLift and type(sz) == "number" and type(gz) == "number" and abs(sz - gz) > 20)
    if isSameSimpleTile then
        local eu = sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy))
        if not isExactConnectTile(world, hier, sTk) or eu < 20 then
            return eu, { sameTile = true }
        end
    end

    local poiVal, poiMeta = lookupPrebakedPoiPair(world, styleIdx, waterWalk, aq, sx, sy, sz, sLift, gx, gy, gz, gLift, work)
    if poiVal ~= nil then
        return poiVal, poiMeta
    end

    if isSameSimpleTile then
        local eu = sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy))
        local sHit = macroCache[key]
        if sHit then
            macroSerial = macroSerial + 1
            sHit._stamp = macroSerial
            return sHit.val, sHit.meta
        end
        local liveSync = (work == nil) and CR and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
        local tile = (not liveSync or (ChronoNav.IsTileCached and ChronoNav.IsTileCached(world, ftx, fty)))
            and ChronoNav.GetTile(world, ftx, fty, work) or nil
        if tile then
            local sPoly = findNearestPoly(tile, sx, sy, sz, sz and 10 or nil, hier, nil, nil, work)
            local gPoly = findNearestPoly(tile, gx, gy, gz, gz and 10 or nil, hier, nil, nil, work)
            if sPoly and gPoly then
                local polyPath, cost = localAStar(tile, sPoly, gPoly, weights, minW, work, nil, sx, sy, sz or tile.cz[sPoly], gx, gy, gz or tile.cz[gPoly])
                if polyPath and cost then
                    local est = max(eu, cost * 0.80)
                    local meta = { sameTile = true, exact = true, geomYards = est }
                    putMacroCache(key, est, meta)
                    return est, meta
                end
            end
        end
        return eu, { sameTile = true }
    end

    local liveSync = (work == nil) and CR and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
    local reqExp = (options and options.maxExpansions) or 14000
    if liveSync and reqExp > 600 then
        reqExp = 600
    end
    local hit = macroCache[key]
    if hit and (not hit.cappedAt or reqExp <= hit.cappedAt) then
        macroSerial = macroSerial + 1
        hit._stamp = macroSerial
        return hit.val, hit.meta
    end
    if options and options.cachedOnly == true then
        return nil, { reason = "cached_only_miss" }
    end

    local sCosts, sRawDist, sCompSet = connectMacroPortals(world, hier, ftx, fty, sx, sy, sz, weights, weightsKey, work)
    local gCosts, gRawDist, gCompSet = connectMacroPortals(world, hier, ttx, tty, gx, gy, gz, weights, weightsKey, work)
    if not sCosts or not gCosts then
        return nil, { reason = "no_portals" }
    end
    if sTk ~= gTk and not hasSharedComp(sCompSet, gCompSet) then
        local meta = { disconnected = true, exp = 0 }
        putMacroCache(key, false, meta)
        return false, meta
    end

    local maxExp = reqExp
    local chain, _, portalExp, capped = runCrossTileALT(hier, styleIdx, sCosts, gCosts, sx, sy, gx, gy, work, maxExp)
    if chain then
        local yards, geomYards = measureChainTravelYards(hier, chain, sRawDist, gRawDist, waterWalk, aq)
        local zRetry = false
        local eu = sqrt((gx - sx) * (gx - sx) + (gy - sy) * (gy - sy))
        if yards > 4.0 * eu + 1800 and eu <= 3000 and (sz == nil or gz == nil) then
            local sAvgZ = avgPortalZ(hier, sCosts)
            local gAvgZ = avgPortalZ(hier, gCosts)
            if sAvgZ and gAvgZ and abs(sAvgZ - gAvgZ) > 160 then
                if gz == nil and not isExactConnectTile(world, hier, gTk) then
                    local gC2, gR2, gS2 = connectMacroPortalsNearZ(world, hier, ttx, tty, gx, gy, sAvgZ, weights, work)
                    if gC2 and hasSharedComp(sCompSet, gS2) then
                        local ch2, _, exp2 = runCrossTileALT(hier, styleIdx, sCosts, gC2, sx, sy, gx, gy, work, maxExp)
                        if ch2 then
                            local y2, gm2 = measureChainTravelYards(hier, ch2, sRawDist, gR2, waterWalk, aq)
                            if y2 < yards then
                                chain, yards, geomYards, portalExp, zRetry = ch2, y2, gm2, portalExp + (exp2 or 0), true
                            end
                        end
                    end
                end
                if sz == nil and not isExactConnectTile(world, hier, sTk) then
                    local sC2, sR2, sS2 = connectMacroPortalsNearZ(world, hier, ftx, fty, sx, sy, gAvgZ, weights, work)
                    if sC2 and hasSharedComp(sS2, gCompSet) then
                        local ch3, _, exp3 = runCrossTileALT(hier, styleIdx, sC2, gCosts, sx, sy, gx, gy, work, maxExp)
                        if ch3 then
                            local y3, gm3 = measureChainTravelYards(hier, ch3, sR2, gRawDist, waterWalk, aq)
                            if y3 < yards then
                                chain, yards, geomYards, portalExp, zRetry = ch3, y3, gm3, portalExp + (exp3 or 0), true
                            end
                        end
                    end
                end
            end
        end
        local meta = { portals = #chain, exp = portalExp, styleIdx = styleIdx, geomYards = geomYards, zRetry = zRetry or nil }
        putMacroCache(key, yards, meta)
        return yards, meta
    end
    if capped then
        local meta = { capped = true, exp = portalExp, cappedAt = maxExp }
        if not liveSync then
            putMacroCache(key, nil, meta)
            if macroCache[key] then
                macroCache[key].cappedAt = maxExp
            end
        end
        return nil, meta
    end
    local meta = { disconnected = true, exp = portalExp }
    putMacroCache(key, false, meta)
    return false, meta
end

-- Single-source bounded multi-target Dijkstra on CNH1 G_portal.
-- Computes distances from `source` to all `targets` ({ { id=..., pos={x,y,z?} }, ... }) in ONE wave
-- and populates the shared symmetric 48-yd macroCache for subsequent O(1) lookups.
function ChronoNav.EstimateDistancesFromSource(world, source, targets, maxYards, options, work)
    local results = {}
    if not source or not source.x or not source.y or type(targets) ~= "table" or #targets == 0 then
        return results
    end
    if not ChronoNav.HasMapData(world) then return results end
    local sx, sy, sz = source.x, source.y, source.z
    local styleIdx, weights, weightsKey = selectStyle(options)
    local waterWalk = (options and options.waterWalking == true) or false
    local aq = (options and options.hasAquaticForm == true) or false
    local sTag = tostring(styleIdx) .. (waterWalk and "W" or (aq and "A" or "N"))
    local wGround = (weights and weights[AREA_GROUND]) or 1.0

    local hier = (ChronoNav._activeHier and ChronoNav._activeHier.mapId == world)
        and ChronoNav._activeHier
        or ChronoNav.GetHierarchy(world, work)
    if not hier then return results end
    ChronoNav._activeHier = hier

    local ftx, fty = ChronoNav.WorldToTile(sx, sy)
    local sTk = ftx .. "_" .. fty
    local sLift = hasLiftPortal(hier, sTk)
    local sCosts, sRawDist, sCompSet = connectMacroPortals(world, hier, ftx, fty, sx, sy, sz, weights, weightsKey, work)
    local maxD2 = (type(maxYards) == "number" and maxYards > 0) and (maxYards * maxYards) or huge

    local pending = {}
    local portalToTargets = {}
    local totalPending = 0
    for i = 1, #targets do
        local t = targets[i]
        local tp = t and t.pos
        if tp and tp.x and tp.y then
            local gx, gy, gz = tp.x, tp.y, tp.z
            local dx, dy = gx - sx, gy - sy
            local d2 = dx * dx + dy * dy
            if d2 <= maxD2 then
                local ttx, tty = ChronoNav.WorldToTile(gx, gy)
                local gTk = ttx .. "_" .. tty
                local gLift = hasLiftPortal(hier, gTk)
                if sTk == gTk and not (sLift and type(sz) == "number" and type(gz) == "number" and abs(sz - gz) > 20) then
                    results[t.id] = sqrt(d2)
                else
                local key = makeMacroKey(world, sTag, sx, sy, sz, sLift, gx, gy, gz, gLift)
                local pbVal = lookupPrebakedPair(key)
                if pbVal == nil then
                    pbVal = lookupPrebakedPoiPair(world, styleIdx, waterWalk, aq, sx, sy, sz, sLift, gx, gy, gz, gLift)
                end
                if pbVal ~= nil then
                    results[t.id] = pbVal
                else
                    local hit = macroCache[key]
                        if hit then
                            macroSerial = macroSerial + 1
                            hit._stamp = macroSerial
                            results[t.id] = hit.val
                        elseif sCosts then
                            local _, gRawDist, gCompSet = connectMacroPortals(world, hier, ttx, tty, gx, gy, gz, weights, weightsKey, work)
                            if gRawDist then
                                if sTk ~= gTk and not hasSharedComp(sCompSet, gCompSet) then
                                    putMacroCache(key, false, { disconnected = true, exp = 0, batch = true })
                                    results[t.id] = false
                                else
                                    totalPending = totalPending + 1
                                    pending[totalPending] = {
                                        id = t.id,
                                        key = key,
                                        gRawDist = gRawDist,
                                        bestCost = huge,
                                        bestEnd = nil,
                                    }
                                    for pid, rawD in pairs(gRawDist) do
                                        local bucket = portalToTargets[pid]
                                        if not bucket then
                                            bucket = {}
                                            portalToTargets[pid] = bucket
                                        end
                                        bucket[#bucket + 1] = totalPending
                                        bucket[#bucket + 1] = rawD
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if totalPending == 0 or not sCosts then
        return results
    end

    local maxCost = (type(maxYards) == "number" and maxYards > 0)
        and (maxYards * ((styleIdx == 2) and 1.65 or 1.45))
        or huge
    local maxExp = (options and options.maxExpansions)
        or ((type(maxYards) == "number" and maxYards > 0) and 1200 or nil)

    local altSc = acquireAltScratch()
    local stamp = altSc.stamp
    local seen, closed, gScore, parent, hk, hv = altSc.seen, altSc.closed, altSc.g, altSc.par, altSc.hk, altSc.hv
    local hn = 0
    for spid, sc in pairs(sCosts) do
        if sc <= maxCost then
            seen[spid] = stamp
            gScore[spid] = sc
            parent[spid] = nil
            hn = hn + 1
            local n = hn
            while n > 1 do
                local p = floor(n * 0.5)
                if hk[p] <= sc then break end
                hk[n] = hk[p]
                hv[n] = hv[p]
                n = p
            end
            hk[n] = sc
            hv[n] = spid
        end
    end

    local raw = hier.raw
    local eStart, eEnd = hier.eStart, hier.eEnd
    local eToB0, eToB1, eToB2, eToB3 = hier.eToB0, hier.eToB1, hier.eToB2, hier.eToB3
    local eWLoS, eWHiS = hier.eWLo[styleIdx], hier.eWHi[styleIdx]
    local hitCount = 0
    local maxBestCost = huge
    local exp = 0
    local capped = false

    local function recomputeMaxBest()
        local mb = 0
        for ti = 1, totalPending do
            local bc = pending[ti].bestCost
            if bc > mb then mb = bc end
        end
        maxBestCost = mb
    end

    while hn > 0 do
        local topG = hk[1]
        if topG > maxCost or topG >= maxBestCost then break end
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
            if maxExp and exp > maxExp then
                capped = true
                break
            end
            if work and exp % 24 == 0 then work() end
            local gu = gScore[u]
            local bucket = portalToTargets[u]
            if bucket then
                local lowered = false
                for bi = 1, #bucket, 2 do
                    local ti = bucket[bi]
                    local rawD = bucket[bi + 1]
                    local rec = pending[ti]
                    local cand = gu + rawD * wGround
                    if cand < rec.bestCost then
                        local wasHit = (rec.bestEnd ~= nil)
                        rec.bestCost = cand
                        rec.bestEnd = u
                        if not wasHit then
                            hitCount = hitCount + 1
                            if hitCount == totalPending then
                                recomputeMaxBest()
                            end
                        elseif hitCount == totalPending then
                            lowered = true
                        end
                    end
                end
                if lowered then recomputeMaxBest() end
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
                    if avoidHubs and isPointInHubs(hpx[v], hpy[v], avoidHubs) then
                        w = w * 20.0
                    end
                    local nd = gu + w
                    if nd <= maxCost and nd < maxBestCost and (seen[v] ~= stamp or nd < gScore[v]) then
                        seen[v] = stamp
                        gScore[v] = nd
                        parent[v] = u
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

    local exhausted = (hn == 0) and not capped
    local maxReconSteps = (hier.nP or 65536) + 1
    for ti = 1, totalPending do
        local rec = pending[ti]
        if rec.bestEnd then
            local rev = {}
            local cur = rec.bestEnd
            local steps = 0
            while cur and steps < maxReconSteps do
                rev[#rev + 1] = cur
                steps = steps + 1
                cur = parent[cur]
            end
            if cur == nil then
                local chain = {}
                for i = #rev, 1, -1 do chain[#chain + 1] = rev[i] end
                local yards, geomYards = measureChainTravelYards(hier, chain, sRawDist, rec.gRawDist, waterWalk, aq)
                putMacroCache(rec.key, yards, { portals = #chain, exp = exp, batch = true, geomYards = geomYards })
                results[rec.id] = yards
            end
        elseif exhausted and maxCost == huge then
            putMacroCache(rec.key, false, { disconnected = true, exp = exp, batch = true })
            results[rec.id] = false
        end
    end
    releaseAltScratch(altSc)
    return results
end

-- Offline baker helpers (used by tools/chrononav/build_macro_hub_table.lua)
ChronoNav.EXACT_CONNECT_TILES = EXACT_CONNECT_TILES
function ChronoNav._IsExactConnectTile(world, tx, ty)
    local hier = ChronoNav.GetHierarchy(world)
    if not hier then return false end
    return isExactConnectTile(world, hier, tx .. "_" .. ty)
end
function ChronoNav._IsLiftTile(world, tx, ty)
    local hier = ChronoNav.GetHierarchy(world)
    if not hier then return false end
    return hasLiftPortal(hier, tx .. "_" .. ty)
end
function ChronoNav._GetPoiDistStats(world)
    local m = getPoiDistMap(world)
    if not m then return nil end
    return { nodes = m.nodeCount, edges = m.edgeCount }
end
function ChronoNav._MakeMacroPairKey(world, options, a, b)
    local hier = ChronoNav.GetHierarchy(world)
    if not hier then return nil end
    local styleIdx = selectStyle(options)
    local waterWalk = (options and options.waterWalking == true) or false
    local aq = (options and options.hasAquaticForm == true) or false
    local sTag = tostring(styleIdx) .. (waterWalk and "W" or (aq and "A" or "N"))
    local ftx, fty = ChronoNav.WorldToTile(a.x, a.y)
    local ttx, tty = ChronoNav.WorldToTile(b.x, b.y)
    return makeMacroKey(world, sTag, a.x, a.y, a.z, hasLiftPortal(hier, ftx .. "_" .. fty),
        b.x, b.y, b.z, hasLiftPortal(hier, ttx .. "_" .. tty))
end
function ChronoNav._MakeMacroEpKey(world, tx, ty, styleIdx, x, y, z)
    local hier = ChronoNav.GetHierarchy(world)
    local tk = tx .. "_" .. ty
    local isLift = hier and hasLiftPortal(hier, tk) or false
    return makeEpKey(world, tk, styleIdx, x, y, z, isLift)
end
function ChronoNav.BakeEndpointPortals(world, tx, ty, x, y, z, styleIdx)
    local hier = ChronoNav.GetHierarchy(world)
    if not hier then return nil end
    local tk = tx .. "_" .. ty
    local portals = hier.tilePortals[tk]
    if not portals or #portals == 0 then return nil end
    local tile = ChronoNav.GetTile(world, tx, ty)
    if not tile then return nil end
    local weights = STYLE_WEIGHTS[styleIdx] or STYLE_WEIGHTS[1]
    local weightsKey = "s" .. tostring(styleIdx)
    local poly = findNearestPoly(tile, x, y, z, z and 10 or nil, hier)
    if not poly then return nil end
    local sz = z or interpPolyZ(tile, poly, x, y)
    local epOut = connectEndpointToPortals(world, tile, poly, x, y, sz, weights, weightsKey, portals, hier)
    local isLift = hasLiftPortal(hier, tk)
    if epOut and next(epOut) and not hasMainCompPortal(epOut, hier, tk) and not (isLift and type(z) == "number") then
        local nsTile, nsTk, nsPoly, nsx, nsy, nsz = snapEndpointToMainComp(world, tile, tk, tx, ty, x, y, z, hier, 48)
        if nsPoly and nsTk == tk then
            local ep2 = connectEndpointToPortals(world, nsTile, nsPoly, nsx, nsy, nsz, weights, weightsKey, portals, hier)
            if ep2 and next(ep2) then epOut = ep2 end
        end
    end
    return epOut
end

function ChronoNav.ClearCache()
    corridorCache = {}
    corridorOrder = {}
    epCache = {}
    epOrder = {}
    chainCache = {}
    chainOrder = {}
    macroCache = {}
    macroOrder = {}
    _poiDistCache = {}
    _poiDistMissing = {}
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
        s.cachedMacro = #macroOrder
        s.maxCachedMacro = MAX_MACRO_CACHE
        return s
    end,
}
