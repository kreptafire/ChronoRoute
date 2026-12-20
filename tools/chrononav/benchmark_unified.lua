-- Head-to-head Lua 5.1 benchmark: Legacy GeodesicGraph vs Unified ChronoNav CNH1 macro metric.
-- Run from ChronoRoute root:
--   & 'D:\Games\World of Warcraft\_addon_manager\tools\lua\lua.exe' tools\chrononav\benchmark_unified.lua

local function loadAddon()
    _G.ChronoRoute = {
        VERSION = "bench",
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
        Profiler = nil,
        IsSafeNumber = function(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end,
    }
    _G.ChronoRouteDB = {
        navEngine = "chrononav",
        unifiedNavMetric = true,
        pathSafety = 0.5,
    }
    _G.GetTime = os.clock
    _G.debugprofilestop = function() return os.clock() * 1000 end
    _G.CreateFrame = nil
    _G.UIParent = nil

    local function load(path)
        local fn, err = loadfile(path)
        if not fn then error("Failed to load " .. path .. ": " .. tostring(err)) end
        fn("ChronoRoute", _G.ChronoRoute)
    end

    local f = assert(io.open("ChronoRoute.toc", "r"), "Run from ChronoRoute addon root")
    local content = f:read("*a")
    f:close()

    for line in content:gmatch("[^\r\n]+") do
        local t = line:match("^%s*(.-)%s*$")
        if t ~= "" and t:sub(1, 1) ~= "#" then
            local norm = t:gsub("\\", "/")
            if norm:match("%.lua$")
                and not norm:match("^UI/")
                and not norm:match("^Data/Graph_")
                and not norm:match("^Data/QuestTips_")
                and not norm:match("^Data/ModelWeights")
                and not norm:match("^Libs/LibAPR")
                and not norm:match("^Core/Init%.lua$")
                and not norm:match("^Core/EventBus%.lua$")
                and not norm:match("^Automation/")
            then
                local ok = io.open(norm, "r")
                if ok then
                    ok:close()
                    load(norm)
                end
            end
        end
    end
    return _G.ChronoRoute
end

local CR = loadAddon()
local cn = CR.ChronoNav
local gg = CR.Navigation.GeodesicGraph
local oracle = CR.Navigation.TravelOracle
local net = CR.Navigation.TravelNetwork

assert(cn and cn.EstimateDistance and cn.EstimateLowerBound, "ChronoNav macro API missing")
assert(gg and gg.QueryDistance, "GeodesicGraph missing")
assert(oracle and oracle.PlanJourney, "TravelOracle missing")

-- Wire offline base64+zlib decompression (matches WoW C_EncodingUtil & Test 191)
_G.strmatch = _G.strmatch or string.match
_G.strfind = _G.strfind or string.find
_G.strsub = _G.strsub or string.sub
do
    local libDef = _G.LibStub and _G.LibStub("LibDeflate", true)
    if not libDef and _G.LibStub then
        local f = io.open("../LiteMount/Libs/LibDeflate/LibDeflate.lua", "r")
        if f then
            f:close()
            dofile("../LiteMount/Libs/LibDeflate/LibDeflate.lua")
            libDef = _G.LibStub("LibDeflate", true)
        end
    end
    assert(libDef, "LibDeflate required for offline benchmark")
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

-- Ensure Config stub reads ChronoRouteDB directly
CR.Config.Init = CR.Config.Init or function() end
if CR.Config.Init then pcall(CR.Config.Init, CR.Config) end
CR.Config:Set("navEngine", "chrononav")
CR.Config:Set("unifiedNavMetric", true)
CR.Config:Set("pathSafety", 0.5)

local function pt(inst, mapID, x, y, z)
    return { instanceID = inst, uiMapID = mapID, x = x, y = y, z = z }
end

local ROUTES = {
    -- Eastern Kingdoms cross-zone & landmark routes
    { name = "SW -> Goldshire", a = pt(0, 1453, -8835, 490, 109), b = pt(0, 1429, -9465, 62, 56) },
    { name = "SW -> Lakeshire", a = pt(0, 1453, -8835, 490, 109), b = pt(0, 1433, -9435, -2234, 69) },
    { name = "SW -> Darkshire", a = pt(0, 1453, -8835, 490, 109), b = pt(0, 1431, -10513, -1259, 41) },
    { name = "SW -> Ironforge", a = pt(0, 1453, -8835, 490, 109), b = pt(0, 1455, -4820, -1152, 502) },
    { name = "SW -> Sentinel Hill", a = pt(0, 1453, -8835, 490, 109), b = pt(0, 1436, -10628, 1037, 34) },
    { name = "IF -> Thelsamar", a = pt(0, 1455, -4820, -1152, 502), b = pt(0, 1432, -5424, -2929, 347) },
    { name = "IF -> Menethil", a = pt(0, 1455, -4820, -1152, 502), b = pt(0, 1437, -3793, -782, 9) },
    { name = "Thelsamar -> Menethil", a = pt(0, 1432, -5424, -2929, 347), b = pt(0, 1437, -3793, -782, 9) },
    { name = "Menethil -> Refuge Pointe", a = pt(0, 1437, -3793, -782, 9), b = pt(0, 1417, -1240, -2513, 21) },
    { name = "Refuge -> Southshore", a = pt(0, 1417, -1240, -2513, 21), b = pt(0, 1424, -715, -512, 26) },
    { name = "Southshore -> Tarren Mill", a = pt(0, 1424, -715, -512, 26), b = pt(0, 1424, -31, -932, 55) },
    { name = "Tarren Mill -> Undercity", a = pt(0, 1424, -31, -932, 55), b = pt(0, 1458, 1568, 262, -43) },
    { name = "Southshore -> Aerie Peak", a = pt(0, 1424, -715, -512, 26), b = pt(0, 1425, 282, -2001, 194) },
    { name = "Aerie -> Revantusk (wall)", a = pt(0, 1425, 282, -2001, 194), b = pt(0, 1425, -624, -4241, 14) },
    { name = "Darkshire -> Booty Bay", a = pt(0, 1431, -10513, -1259, 41), b = pt(0, 1434, -14477, 464, 36) },
    -- Lifts (EK + Kalimdor)
    { name = "UC Courtyard -> Lower Ring", a = pt(0, 1458, 1866.2, 272.4, 61.9), b = pt(0, 1458, 1649.3, 243.8, -61.8) },
    { name = "TB East Lift Base -> Top", a = pt(1, 1456, -980.8, -175.8, 32.3), b = pt(1, 1456, -1025.9, -199.3, 159.2) },
    { name = "1k Needles Great Lift", a = pt(1, 1441, -4643.8, -1835.1, 85.7), b = pt(1, 1441, -4669.7, -1817.9, -44.3) },
    -- Kalimdor cross-zone, mountain & arbitrary non-POI routes
    { name = "Org -> Razor Hill", a = pt(1, 1454, 1676, -4313, 61), b = pt(1, 1411, 320, -4741, 9) },
    { name = "Org -> Crossroads", a = pt(1, 1454, 1676, -4313, 61), b = pt(1, 1413, -441, -2596, 95) },
    { name = "Crossroads -> Ratchet", a = pt(1, 1413, -441, -2596, 95), b = pt(1, 1413, -894, -3770, 11) },
    { name = "Crossroads -> Camp Taurajo", a = pt(1, 1413, -441, -2596, 95), b = pt(1, 1413, -2383, -1905, 95) },
    { name = "Crossroads -> Splintertree", a = pt(1, 1413, -441, -2596, 95), b = pt(1, 1440, 2310, -2528, 102) },
    { name = "Crossroads -> Astranaar", a = pt(1, 1413, -441, -2596, 95), b = pt(1, 1440, 2827, -287, 107) },
    { name = "Astranaar -> Auberdine", a = pt(1, 1440, 2827, -287, 107), b = pt(1, 1439, 6343, 561, 15) },
    { name = "Felwood -> Everlook", a = pt(1, 1448, 6205, -1951, 571), b = pt(1, 1452, 6724, -4689, 721) },
    { name = "Org -> Everlook", a = pt(1, 1454, 1676, -4313, 61), b = pt(1, 1452, 6724, -4689, 721) },
    { name = "Gadgetzan -> Marshal's Ref", a = pt(1, 1446, -7224, -3714, 8), b = pt(1, 1449, -6110, -1140, -183) },
    { name = "Gadgetzan -> Freewind", a = pt(1, 1446, -7224, -3714, 8), b = pt(1, 1441, -5435, -2429, 89) },
    { name = "Camp Mojache -> Feathermoon", a = pt(1, 1444, -4418, 224, 24), b = pt(1, 1444, -4370, 3340, 12) },
    -- Disconnected island test
    { name = "Teldrassil -> Darkshore (disc)", a = pt(1, 1438, 9946, 2612, 1316), b = pt(1, 1439, 6343, 561, 15), disconnected = true },
}

local function pctErr(est, gt)
    if type(est) ~= "number" or type(gt) ~= "number" or gt <= 0 then return nil end
    return math.abs(est - gt) / gt * 100
end

local function median(arr)
    if #arr == 0 then return 0 end
    local copy = {}
    for i = 1, #arr do copy[i] = arr[i] end
    table.sort(copy)
    local mid = math.floor((#copy + 1) / 2)
    return copy[mid]
end

local function mean(arr)
    if #arr == 0 then return 0 end
    local s = 0
    for i = 1, #arr do s = s + arr[i] end
    return s / #arr
end

print("=== ChronoNav CNH1 Unified Metric vs Legacy GeodesicGraph Benchmark ===")
print(string.format("Routes: %d (EK + Kalimdor + Lifts + Walls + Water + Disconnected)", #ROUTES))
print("")

-- Pre-load hierarchies so cold query numbers reflect query time, not one-time file decode
collectgarbage("collect")
local m0 = collectgarbage("count")
cn.GetHierarchy(0)
cn.GetHierarchy(1)
collectgarbage("collect")
local mHier = collectgarbage("count")
print(string.format("Hierarchy load RAM delta (EK + Kalimdor): %.2f MB", (mHier - m0) / 1024))

-- Ground truth using full ChronoNav.Route (Balanced)
local gtBalanced, gtRoads, gtDirect, gtWW = {}, {}, {}, {}
for i, r in ipairs(ROUTES) do
    local resB = cn.Route(r.a.instanceID, r.a, r.b, { pathSafety = 0.5 })
    if resB and resB.state == "ready" then
        gtBalanced[i] = resB.yards
    elseif resB and resB.state == "no_path" then
        gtBalanced[i] = false
    end
end

-- 1. Accuracy vs Ground Truth (Balanced) + Latency
cn.ClearCache()
cn.GetHierarchy(0)
cn.GetHierarchy(1)
gg:ClearCache()

local uniColdMs, uniWarmMs, lbUs = {}, {}, {}
local ggColdMs, ggWarmMs = {}, {}
local uniErrs, uniGeomErrs, ggErrs = {}, {}, {}
local uniMiss, ggMiss = 0, 0
local uniDiscOK, lbViolations = 0, 0

for i, r in ipairs(ROUTES) do
    -- O(16) lower bound timing (20 reps for sub-ms precision)
    local tLb = os.clock()
    local lbVal = nil
    for _ = 1, 20 do
        lbVal = cn.EstimateLowerBound(r.a.instanceID, r.a, r.b, { pathSafety = 0.5 })
    end
    lbUs[#lbUs + 1] = ((os.clock() - tLb) / 20) * 1e6

    -- Unified cold
    local t0 = os.clock()
    local uVal, uMeta = cn.EstimateDistance(r.a.instanceID, r.a, r.b, { pathSafety = 0.5 })
    uniColdMs[#uniColdMs + 1] = (os.clock() - t0) * 1000

    -- Unified warm (50 reps)
    local t1 = os.clock()
    for _ = 1, 50 do
        cn.EstimateDistance(r.a.instanceID, r.a, r.b, { pathSafety = 0.5 })
    end
    uniWarmMs[#uniWarmMs + 1] = ((os.clock() - t1) / 50) * 1000

    -- Legacy GeodesicGraph cold
    local t2 = os.clock()
    local gVal = gg:QueryDistance(r.a, r.b, { timbermawBlocked = false })
    ggColdMs[#ggColdMs + 1] = (os.clock() - t2) * 1000

    -- Legacy GeodesicGraph warm (50 reps)
    local t3 = os.clock()
    for _ = 1, 50 do
        gg:QueryDistance(r.a, r.b, { timbermawBlocked = false })
    end
    ggWarmMs[#ggWarmMs + 1] = ((os.clock() - t3) / 50) * 1000

    if r.disconnected then
        if uVal == false then uniDiscOK = uniDiscOK + 1 end
        print(string.format("  [DISC] %-28s unified=%s (exp=%s) | legacy=%s",
            r.name, tostring(uVal), tostring(uMeta and uMeta.exp), tostring(gVal)))
    else
        local gt = gtBalanced[i]
        if type(gt) == "number" then
            local gEst = (uMeta and uMeta.geomYards) or uVal
            local ue = pctErr(uVal, gt)
            local uge = pctErr(gEst, gt)
            local ge = pctErr(gVal, gt)
            if ue then uniErrs[#uniErrs + 1] = ue else uniMiss = uniMiss + 1 end
            if uge then uniGeomErrs[#uniGeomErrs + 1] = uge end
            if ge then ggErrs[#ggErrs + 1] = ge else ggMiss = ggMiss + 1 end
            local lbBad = (type(lbVal) == "number" and lbVal > gt + 1.0)
            if lbBad then lbViolations = lbViolations + 1 end
            print(string.format("  %-30s GT=%6.0fy | GEOM=%6s (%5.1f%%) TRV=%6s (%5.1f%%) %4.2fms lb=%5.0fy%s | LEG=%6s (%5s, %4.2fms)",
                r.name, gt,
                type(gEst) == "number" and string.format("%.0fy", gEst) or tostring(gEst),
                uge or -1,
                type(uVal) == "number" and string.format("%.0fy", uVal) or tostring(uVal),
                ue or -1, uniColdMs[#uniColdMs], lbVal or -1, lbBad and " [LB>GT!]" or "",
                type(gVal) == "number" and string.format("%.0fy", gVal) or "nil",
                ge and string.format("%.1f%%", ge) or "MISS",
                ggColdMs[#ggColdMs]))
        end
    end
end

print("")
print("--- Scalar Metric Summary (Balanced, vs ChronoNav.Route Funnel Ground Truth) ---")
print(string.format("  Unified GEOM   : MAPE=%.2f%%  Median=%.2f%%  Miss=%d  DiscOK=%d/1  LBViol=%d",
    mean(uniGeomErrs), median(uniGeomErrs), uniMiss, uniDiscOK, lbViolations))
print(string.format("  Unified TRAVEL : MAPE=%.2f%%  Median=%.2f%%  ColdMean=%.3fms  ColdMed=%.3fms  WarmMean=%.4fms",
    mean(uniErrs), median(uniErrs), mean(uniColdMs), median(uniColdMs), mean(uniWarmMs)))
print(string.format("  Legacy GeoGraph: MAPE=%.2f%%  Median=%.2f%%  Miss=%d  ColdMean=%.3fms  ColdMed=%.3fms  WarmMean=%.4fms",
    mean(ggErrs), median(ggErrs), ggMiss, mean(ggColdMs), median(ggColdMs), mean(ggWarmMs)))
print(string.format("  O(16) ALT LB   : Mean=%.2f us  Median=%.2f us", mean(lbUs), median(lbUs)))

-- 2. Style Responsiveness (Feathermoon + SW->Lakeshire)
print("")
print("--- Style Responsiveness (Unified CNH1) ---")
local fmA = pt(1, 1444, -4418, 224, 24)
local fmB = pt(1, 1444, -4370, 3340, 12)
local fmN = cn.EstimateDistance(1, fmA, fmB, { pathSafety = 0.5 })
local fmAq = cn.EstimateDistance(1, fmA, fmB, { pathSafety = 0.5, hasAquaticForm = true })
local fmW = cn.EstimateDistance(1, fmA, fmB, { pathSafety = 0.5, waterWalking = true })
print(string.format("  Feathermoon strait: normal=%.0fy  aquatic=%.0fy  waterWalk=%.0fy", fmN or -1, fmAq or -1, fmW or -1))
local slD = cn.EstimateDistance(0, pt(0, 1453, -8835, 490, 109), pt(0, 1433, -9435, -2234, 69), { pathSafety = 0.0 })
local slB = cn.EstimateDistance(0, pt(0, 1453, -8835, 490, 109), pt(0, 1433, -9435, -2234, 69), { pathSafety = 0.5 })
local slR = cn.EstimateDistance(0, pt(0, 1453, -8835, 490, 109), pt(0, 1433, -9435, -2234, 69), { pathSafety = 1.0 })
print(string.format("  SW -> Lakeshire   : direct=%.0fy  balanced=%.0fy  roads=%.0fy", slD or -1, slB or -1, slR or -1))
local caD = cn.EstimateDistance(1, pt(1, 1413, -441, -2596, 95), pt(1, 1440, 2827, -287, 107), { pathSafety = 0.0 })
local caB = cn.EstimateDistance(1, pt(1, 1413, -441, -2596, 95), pt(1, 1440, 2827, -287, 107), { pathSafety = 0.5 })
local caR = cn.EstimateDistance(1, pt(1, 1413, -441, -2596, 95), pt(1, 1440, 2827, -287, 107), { pathSafety = 1.0 })
print(string.format("  XR -> Astranaar   : direct=%.0fy  balanced=%.0fy  roads=%.0fy", caD or -1, caB or -1, caR or -1))

-- 3. Full TravelOracle:PlanJourney (including BuildTransitGraph cold & warm)
local function buildKnownSet(faction)
    local known = {}
    if net and net.FLIGHT_NODES then
        for id, node in pairs(net.FLIGHT_NODES) do
            if node and net:IsFactionMatch(node.faction, faction) then
                known[id] = true
            end
        end
    end
    return known
end

local allSnap = {
    flavor = "forever", faction = "Alliance", level = 60, mountSpeedFactor = 1.6,
    knownFlightNodes = buildKnownSet("Alliance"), hearthReady = false,
    activeQuests = {}, completedQuests = {},
}
local hSnap = {
    flavor = "forever", faction = "Horde", level = 60, mountSpeedFactor = 1.6,
    knownFlightNodes = buildKnownSet("Horde"), hearthReady = false,
    activeQuests = {}, completedQuests = {},
}

local TRIPS_A = {
    { pt(0, 1453, -8835, 490), pt(0, 1455, -4820, -1152) },
    { pt(0, 1453, -8835, 490), pt(0, 1434, -14477, 464) },
    { pt(0, 1455, -4820, -1152), pt(0, 1424, -715, -512) },
    { pt(0, 1437, -3793, -782), pt(1, 1439, 6343, 561) },
    { pt(1, 1439, 6343, 561), pt(1, 1446, -7224, -3714) },
    { pt(1, 1440, 2827, -287), pt(1, 1452, 6724, -4689) },
    { pt(1, 1444, -4418, 224), pt(1, 1444, -4370, 3340) },
    { pt(0, 1453, -8835, 490), pt(0, 1433, -9435, -2234) },
}
local TRIPS_H = {
    { pt(1, 1454, 1676, -4313), pt(1, 1452, 6724, -4689) },
    { pt(1, 1454, 1676, -4313), pt(1, 1456, -1025, -199) },
    { pt(1, 1413, -441, -2596), pt(1, 1446, -7224, -3714) },
    { pt(1, 1454, 1676, -4313), pt(0, 1458, 1568, 262) },
    { pt(0, 1458, 1568, 262), pt(0, 1424, -31, -932) },
    { pt(0, 1425, -624, -4241), pt(0, 1434, -14250, 290) },
    { pt(1, 1441, -5435, -2429), pt(1, 1444, -4418, 224) },
    { pt(0, 1458, 1866, 272, 61.9), pt(0, 1458, 1649, 243, -61.8) },
}

local function benchMode(label, unified)
    CR.Config:Set("unifiedNavMetric", unified)
    cn.ClearCache()
    gg:ClearCache()
    oracle:ClearCache(false, false)

    -- Pre-decode CNH1 hierarchies separately (one-time load cost, matching GeodesicGraph load at login)
    local tHier = 0
    if unified then
        local th0 = os.clock()
        cn.GetHierarchy(0)
        cn.GetHierarchy(1)
        tHier = (os.clock() - th0) * 1000
    end

    local tA = os.clock()
    oracle:PlanJourney(TRIPS_A[1][1], TRIPS_A[1][2], allSnap, { dryRun = true })
    local apspAMs = (os.clock() - tA) * 1000

    local tH = os.clock()
    oracle:PlanJourney(TRIPS_H[1][1], TRIPS_H[1][2], hSnap, { dryRun = true })
    local apspHMs = (os.clock() - tH) * 1000

    local coldTrips = {}
    for _, tr in ipairs(TRIPS_A) do
        local ts = os.clock()
        oracle:PlanJourney(tr[1], tr[2], allSnap, { dryRun = true })
        coldTrips[#coldTrips + 1] = (os.clock() - ts) * 1000
    end
    for _, tr in ipairs(TRIPS_H) do
        local ts = os.clock()
        oracle:PlanJourney(tr[1], tr[2], hSnap, { dryRun = true })
        coldTrips[#coldTrips + 1] = (os.clock() - ts) * 1000
    end

    local warmTrips = {}
    for _, tr in ipairs(TRIPS_A) do
        local ts = os.clock()
        for _ = 1, 10 do oracle:PlanJourney(tr[1], tr[2], allSnap, { dryRun = true }) end
        warmTrips[#warmTrips + 1] = ((os.clock() - ts) / 10) * 1000
    end
    for _, tr in ipairs(TRIPS_H) do
        local ts = os.clock()
        for _ = 1, 10 do oracle:PlanJourney(tr[1], tr[2], hSnap, { dryRun = true }) end
        warmTrips[#warmTrips + 1] = ((os.clock() - ts) / 10) * 1000
    end

    print(string.format("  %-16s | HierDecode=%6.1fms | Cold(A+APSP)=%6.1fms  Cold(H+APSP)=%6.1fms | 16 Trips Cold=%.2fms (med %.2fms)  Warm=%.3fms",
        label, tHier, apspAMs, apspHMs, mean(coldTrips), median(coldTrips), mean(warmTrips)))
end

print("")
print("--- TravelOracle Cold APSP + 16 PlanJourney Trips (incl. 2nd Best) ---")
benchMode("Legacy GeoGraph", false)
benchMode("Unified CNH1", true)
print("BENCHMARK DONE")
