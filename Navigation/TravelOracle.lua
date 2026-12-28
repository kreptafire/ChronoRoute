-- Multi-modal travel planner and cost oracle (walk, FP discovery, taxi, boats, zeppelins, portals, hearth, Druid Moonglade).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TravelOracle = {}
CR.Navigation.TravelOracle = TravelOracle

TravelOracle.MOONGLADE_SPELL_ID = 18960
TravelOracle.GROUND_SPEED_YPS = 11.2
TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS = 180
TravelOracle.DISCOVER_FP_PREFERENCE_BONUS = 15 -- Slight bonus to incentivize discovering a nearby unlearned hub
TravelOracle.HEARTH_MIN_SAVINGS_SEC = 90
TravelOracle.HEARTH_MIN_SAVINGS_RETAIL_SEC = 60
TravelOracle.HEARTH_MIN_DIST_YARDS = 500
TravelOracle.JOURNEY_SWITCH_HYSTERESIS_SEC = 90
TravelOracle.JOURNEY_SWITCH_MIN_GAIN_RATIO = 0.25
TravelOracle.SWITCH_COST_TIER1_SEC = 30
TravelOracle.SWITCH_COST_TIER2_SEC = 90
TravelOracle.SWITCH_COST_TIER2_RATIO = 0.25
TravelOracle.SWITCH_COST_TIER3_SEC = 210
TravelOracle.SWITCH_COST_TIER3_RATIO = 0.35
TravelOracle.SWITCH_COST_TO_WALK_SEC = 25
TravelOracle.SWITCH_INERTIA_MAX_SEC = 60
TravelOracle.APPROACH_LOCK_RADIUS_YARDS = 150
TravelOracle.APPROACH_LOCK_BONUS_SEC = 180
TravelOracle.TAXI_INTENT_MAX_EXTRA_SEC = 45
TravelOracle.TAXI_INTENT_MAX_EXTRA_RATIO = 0.15
TravelOracle.TAXI_INTENT_MIN_WALK_SEC = 60
TravelOracle.TAXI_INTENT_MIN_WALK_SAVINGS_SEC = 30
TravelOracle.TAXI_INTENT_MAX_EXIT_RATIO = 0.85
TravelOracle.TAXI_INTENT_MAX_ORIGIN_DIST_YARDS = 85

local MAP_PCT_TO_YARDS = 40

local function Net()
    return CR.Navigation.TravelNetwork
end

local function IsDeadOrGhost(snapshot)
    return type(snapshot) == "table"
        and (snapshot.isDeadOrGhost == true or snapshot.isDead == true or snapshot.isGhost == true)
end

local function SpeedFor(snapshot)
    if IsDeadOrGhost(snapshot) then
        local dr = CR.Automation and CR.Automation.DeathRouting
        if dr and type(dr.GetGhostSpeedYPS) == "function" then
            return dr:GetGhostSpeedYPS(snapshot)
        end
        local base = (snapshot and snapshot.flavor == "retail") and 12.5 or 8.75
        if snapshot and snapshot.raceFile == "NightElf" then
            base = base * 1.50
        end
        return base
    end
    local sp = snapshot and snapshot.travelSpeedYPS
    if type(sp) == "number" and sp > 1 then
        return sp
    end
    return TravelOracle.GROUND_SPEED_YPS
end

local COMPACT_CITY_MAPS = {
    [1453] = true, [1454] = true, [1455] = true,
    [1456] = true, [1457] = true, [1458] = true,
    [84] = true, [85] = true, [87] = true,
    [88] = true, [89] = true, [90] = true,
}

local function DistYards(a, b)
    if a and b and (a.instanceID or 1) == (b.instanceID or 1)
        and (COMPACT_CITY_MAPS[a.uiMapID] or COMPACT_CITY_MAPS[b.uiMapID])
        and a.coordSpace ~= "map" and b.coordSpace ~= "map"
        and type(a.x) == "number" and type(a.y) == "number"
        and type(b.x) == "number" and type(b.y) == "number"
        and (math.abs(a.x) > 105 or math.abs(a.y) > 105)
        and (math.abs(b.x) > 105 or math.abs(b.y) > 105)
    then
        return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
    end
    local net = Net()
    if net and net.PlanarDistance then
        -- When both points share the exact same uiMapID and carry local map percentages, keep tight 40y/pct planar scale
        if a and b and a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID
            and a.uiMapID ~= 2482 and a.uiMapID ~= 2652
        then
            local ax = a.mapX or (a.coordSpace == "map" and a.x)
            local ay = a.mapY or (a.coordSpace == "map" and a.y)
            local bx = b.mapX or (b.coordSpace == "map" and b.x)
            local by = b.mapY or (b.coordSpace == "map" and b.y)
            if ax and ay and bx and by then
                return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
            end
        end
        return net:PlanarDistance(a, b)
    end
    return 1800
end

TravelOracle._geodesicWalkCache = {}
TravelOracle._geodesicWalkOrder = {}
TravelOracle._geoWalkRev = 0
local GEODESIC_WALK_CACHE_MAX = 256
TravelOracle.MAX_APSP_CACHE = 3
TravelOracle.MAX_ESTIMATE_CACHE = 2048
TravelOracle.MAX_FLIGHT_CTX_CACHE = 32
TravelOracle._apspCacheOrder = {}
TravelOracle._estimateCachePrev = {}
TravelOracle._estimateCacheCount = 0
TravelOracle._flightCtxCacheCount = 0

function TravelOracle:GetCacheStats()
    local apspN, geoN, flCtxN = 0, 0, 0
    for _ in pairs(self._apspCache or {}) do apspN = apspN + 1 end
    for _ in pairs(self._geodesicWalkCache or {}) do geoN = geoN + 1 end
    for _ in pairs(self._flightCtxCache or {}) do flCtxN = flCtxN + 1 end
    return {
        apsp = apspN,
        est = self._estimateCacheCount or 0,
        geoWalk = geoN,
        flightCtx = flCtxN,
    }
end

function TravelOracle:ClearGeodesicCache()
    self._geodesicWalkCache = {}
    self._geodesicWalkOrder = {}
    self._geoWalkRev = (self._geoWalkRev or 0) + 1
end

local function GeodesicEndpointBucket(p)
    if not p then return nil end
    local net = Net()
    local w = (net and net.ToWorldPos and net:ToWorldPos(p)) or p
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then return nil end
    local inst = tonumber(w.instanceID) or 1
    local bx = math.floor(w.x / 48 + 0.5)
    local by = math.floor(w.y / 48 + 0.5)
    return inst, string.format("%d:%d:%d", inst, bx, by)
end

local function CanonicalGeodesicKey(a, b)
    local instA, ka = GeodesicEndpointBucket(a)
    local instB, kb = GeodesicEndpointBucket(b)
    if not ka or not kb or instA ~= instB then return nil end
    if ka <= kb then
        return ka .. "|" .. kb
    end
    return kb .. "|" .. ka
end

function TravelOracle:RecordGeodesicWalkYards(fromPos, toPos, yards)
    if yards ~= false and (type(yards) ~= "number" or yards <= 0) then return false end
    local key = CanonicalGeodesicKey(fromPos, toPos)
    if not key then return false end
    self._geodesicWalkCache = self._geodesicWalkCache or {}
    self._geodesicWalkOrder = self._geodesicWalkOrder or {}
    local prevVal = self._geodesicWalkCache[key]
    if prevVal == nil then
        self._geodesicWalkOrder[#self._geodesicWalkOrder + 1] = key
        while #self._geodesicWalkOrder > GEODESIC_WALK_CACHE_MAX do
            local oldKey = table.remove(self._geodesicWalkOrder, 1)
            self._geodesicWalkCache[oldKey] = nil
        end
    end
    self._geodesicWalkCache[key] = yards
    if prevVal ~= yards then
        self._geoWalkRev = (self._geoWalkRev or 0) + 1
    end
    return true
end

function TravelOracle:LookupGeodesicWalkYards(fromPos, toPos)
    if not self._geodesicWalkCache or not next(self._geodesicWalkCache) then
        return nil
    end
    local key = CanonicalGeodesicKey(fromPos, toPos)
    return key and self._geodesicWalkCache[key] or nil
end

local _qExits = {}
local _qExitN = 0
local _qEntries = {}
local _qEntryN = 0
local SCALAR_CACHE_MAX = 512

local function WipeScalarCaches(apspCache)
    if type(apspCache) ~= "table" then return end
    for _, g in pairs(apspCache) do
        if type(g) == "table" then
            g._scalarExitCache = nil
            g._scalarExitCount = nil
            g._scalarEntryCache = nil
            g._scalarEntryCount = nil
            g._scalarTpCache = nil
            g._scalarTpCount = nil
        end
    end
end

local gridKeyMemo = setmetatable({}, { __mode = "k" })

local function BuildTpItemKey(snapshot)
    if snapshot and snapshot.readyTeleportItems and next(snapshot.readyTeleportItems) ~= nil then
        local tpIDs = {}
        for id, ok in pairs(snapshot.readyTeleportItems) do
            if ok then tpIDs[#tpIDs + 1] = tostring(id) end
        end
        table.sort(tpIDs)
        return table.concat(tpIDs, ",")
    end
    return ""
end

-- Coarse spatial key (0.1 map pct or 10 world yards) for high hit-rate cost estimation cache
local function GridPosKey(p)
    if not p then return "nil" end
    if type(p) == "table" then
        local m = gridKeyMemo[p]
        if m and m.sx == p.x and m.sy == p.y and m.smx == p.mapX and m.smy == p.mapY
            and m.smap == p.uiMapID and m.sinst == p.instanceID and m.scs == p.coordSpace
        then
            return m.key
        end
        local inst = tonumber(p.instanceID) or 1
        local mapID = tonumber(p.uiMapID) or 0
        local rawX = tonumber(p.mapX or p.x or 0) or 0
        local rawY = tonumber(p.mapY or p.y or 0) or 0
        local key
        if p.mapX or p.coordSpace == "map" or (mapID > 0 and rawX >= 0 and rawX <= 100 and rawY >= 0 and rawY <= 100) then
            local x = math.floor(rawX * 10 + 0.5)
            local y = math.floor(rawY * 10 + 0.5)
            key = string.format("%d:%d:m:%d:%d", inst, mapID, x, y)
        else
            local x = math.floor(rawX / 10 + 0.5)
            local y = math.floor(rawY / 10 + 0.5)
            key = string.format("%d:%d:w:%d:%d", inst, mapID, x, y)
        end
        if not m then m = {}; gridKeyMemo[p] = m end
        m.sx, m.sy, m.smx, m.smy = p.x, p.y, p.mapX, p.mapY
        m.smap, m.sinst, m.scs, m.key = p.uiMapID, p.instanceID, p.coordSpace, key
        return key
    end
    return "nil"
end

function TravelOracle:ClearCache(keepCommitted, keepAPSP)
    self._estimateCache = {}
    self._estimateCachePrev = {}
    self._estimateCacheCount = 0
    self._flightCtxCache = {}
    self._flightCtxCacheCount = 0
    self._nonHearthCache = {}
    self._nonHearthCount = 0
    if self._batchEstHearth then
        for k in pairs(self._batchEstHearth) do self._batchEstHearth[k] = nil end
    end
    if self._batchEstNoHearth then
        for k in pairs(self._batchEstNoHearth) do self._batchEstNoHearth[k] = nil end
    end
    self._batchGraphCache = nil
    self._batchEstHearth = nil
    self._batchEstNoHearth = nil
    if keepAPSP ~= true then
        self._apspCache = {}
        self._apspCacheOrder = {}
        self:ClearGeodesicCache()
    else
        WipeScalarCaches(self._apspCache)
    end
    if keepCommitted ~= true then
        self._committedJourney = nil
    end
end

function TravelOracle:ResetEstimateCache()
    self._estimateCache = {}
    self._estimateCachePrev = {}
    self._estimateCacheCount = 0
    if self._batchEstHearth then
        for k in pairs(self._batchEstHearth) do self._batchEstHearth[k] = nil end
    end
    if self._batchEstNoHearth then
        for k in pairs(self._batchEstNoHearth) do self._batchEstNoHearth[k] = nil end
    end
    self._batchGraphCache = nil
end

function TravelOracle:BeginSolveBatch(snapshot, batchState)
    local net = Net()
    local durs = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightDurations
    local durCount = 0
    if type(durs) == "table" then
        for _ in pairs(durs) do durCount = durCount + 1 end
    end
    self._batchGraphCache = {}
    self._batchGraphRev = (net and net._graphRevision) or 0
    self._batchTrCount = (net and net.TRANSPORTS and #net.TRANSPORTS) or 0
    self._batchDurCount = durCount
    self._batchKnownRef = snapshot and snapshot.knownFlightNodes or nil
    self._batchFaction = (snapshot and snapshot.faction) or "Alliance"
    self._batchRace = (snapshot and (snapshot.raceFile or snapshot.race)) or ""
    self._batchIsDruid = (snapshot and snapshot.classFile == "DRUID" and (snapshot.level or 1) >= 10) and "D1" or "D0"
    local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
    self._batchTimbermaw = (type(rep576) == "number" and rep576 < 0) and "T1" or "T0"
    self._batchWaterTok = (snapshot and snapshot.canWaterWalk) and "W"
        or ((snapshot and snapshot.hasAquaticForm) and ("A" .. tostring(math.floor(((snapshot.waterSwimFactor or 1.58) * 10) + 0.5))) or "N")
    if type(batchState) == "table" then
        batchState.estHearth = batchState.estHearth or {}
        batchState.estNoHearth = batchState.estNoHearth or {}
        self._batchEstHearth = batchState.estHearth
        self._batchEstNoHearth = batchState.estNoHearth
    else
        self._batchEstHearth = {}
        self._batchEstNoHearth = {}
    end
    self._batchEstBindKey = (snapshot and snapshot.hearthBindPos and GridPosKey(snapshot.hearthBindPos))
        or tostring(snapshot and snapshot.hearthBindMapID or "")
    self._batchEstHsSrc = tostring(snapshot and snapshot.hearthSourceKind or "")
    self._batchEstTpKey = BuildTpItemKey(snapshot)
    self._batchEstSpBucket = math.floor(SpeedFor(snapshot) * 10 + 0.5)
    self._batchEstClass = snapshot and snapshot.classFile or nil
end

function TravelOracle:EndSolveBatch()
    self._batchGraphCache = nil
    self._batchKnownRef = nil
    self._batchEstHearth = nil
    self._batchEstNoHearth = nil
end

local function PosKey(p)
    if not p then return "nil" end
    return string.format("%s:%s:%.1f:%.1f",
        tostring(p.instanceID or 1),
        tostring(p.uiMapID or 0),
        tonumber(p.mapX or p.x or 0) or 0,
        tonumber(p.mapY or p.y or 0) or 0
    )
end

TravelOracle.CROSS_ZONE_WALK_FACTOR = 1.55 -- Roads and mountain passes add ~55% over straight-line Euclidean across zone borders

local TIMBERMAW_WEST = { [1448] = true }
local TIMBERMAW_EAST = { [1452] = true }

local function IsBlockedByTimbermaw(wFrom, wTo, snapshot)
    local m1, m2 = wFrom and wFrom.uiMapID, wTo and wTo.uiMapID
    if not m1 or not m2 or m1 == m2 then return false end
    local crosses = (m1 == 1450 or m2 == 1450)
        or (TIMBERMAW_WEST[m1] and TIMBERMAW_EAST[m2])
        or (TIMBERMAW_EAST[m1] and TIMBERMAW_WEST[m2])
    if not crosses then return false end
    local rep = snapshot and snapshot.reputations and snapshot.reputations[576]
    return type(rep) == "number" and rep < 0
end

local function IsInRuttheranVillage(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1438 then
        local my = p.mapY or (p.coordSpace == "map" and p.y)
        if type(my) == "number" then
            return my >= 85
        end
        return type(p.x) == "number" and p.x >= 8000 and p.x <= 9050
    elseif p.uiMapID == nil then
        return type(p.x) == "number" and type(p.y) == "number"
            and p.x >= 8000 and p.x <= 9050 and p.y >= 400 and p.y <= 1500
    end
    return false
end

local function IsOnUpperTeldrassil(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1457 then
        return true
    end
    if p.uiMapID == 1438 then
        return not IsInRuttheranVillage(p)
    end
    return false
end

local function IsBlockedByTeldrassilCliff(wFrom, wTo)
    if not wFrom or not wTo or (wFrom.instanceID or 1) ~= 1 or (wTo.instanceID or 1) ~= 1 then
        return false
    end
    return IsOnUpperTeldrassil(wFrom) ~= IsOnUpperTeldrassil(wTo)
end

local function IsOnFeathermoonIsle(p)
    if not p or (p.instanceID or 1) ~= 1 then return false end
    if p.uiMapID == 1444 then
        local mx = p.mapX or (p.coordSpace == "map" and p.x)
        if type(mx) == "number" then
            return mx <= 36.0
        end
        return type(p.y) == "number" and p.y >= 2950
    elseif p.uiMapID == nil then
        return type(p.x) == "number" and type(p.y) == "number"
            and p.x <= -4100 and p.x >= -4900 and p.y >= 2950 and p.y <= 3900
    end
    return false
end

local CITY_ADJACENT_ZONES = {
    [1453] = 1429, [1429] = 1453, -- Stormwind <-> Elwynn Forest
    [1455] = 1426, [1426] = 1455, -- Ironforge <-> Dun Morogh
    [1457] = 1438, [1438] = 1457, -- Darnassus <-> Teldrassil
    [1454] = 1411, [1411] = 1454, -- Orgrimmar <-> Durotar
    [1458] = 1420, [1420] = 1458, -- Undercity <-> Tirisfal Glades
    [1456] = 1412, [1412] = 1456, -- Thunder Bluff <-> Mulgore
}

local function IsCrossZoneWalk(a, b)
    local ma, mb = a and a.uiMapID, b and b.uiMapID
    if not ma or not mb or ma == mb then
        return false
    end
    return CITY_ADJACENT_ZONES[ma] ~= mb
end

local function IsBlockedByHinterlandsWall(a, b)
    if not a or not b or (a.instanceID or 1) ~= 0 or (b.instanceID or 1) ~= 0 then
        return false
    end
    return ((a.uiMapID == 1425 or a.uiMapID == 1417) and b.uiMapID == 1423)
        or (a.uiMapID == 1423 and (b.uiMapID == 1425 or b.uiMapID == 1417))
end

local function FeathermoonSwimMultiplier(snapshot)
    if IsDeadOrGhost(snapshot) or (snapshot and snapshot.canWaterWalk == true) then
        return 1.0
    end
    if snapshot and snapshot.hasAquaticForm == true then
        local sf = snapshot.waterSwimFactor
        return math.min(2.4, (type(sf) == "number" and sf >= 1) and sf or 1.58)
    end
    return 2.4
end

local function PathSafetyStyleBucket(snapshot, fromPos, toPos)
    local ps
    if CR.Config and type(CR.Config.GetEffectivePathSafety) == "function" then
        ps = CR.Config:GetEffectivePathSafety(snapshot, fromPos and fromPos.uiMapID, toPos and toPos.uiMapID)
    else
        ps = CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))
    end
    if type(ps) ~= "number" then return "B" end
    if ps <= 0.25 then return "F" end
    if ps >= 0.75 then return "R" end
    return "B"
end

local function IsUnifiedChronoNavActive(instID)
    if type(instID) ~= "number" then return false end
    if not (CR.Config and CR.Config.IsUnifiedNavMetricEnabled and CR.Config:IsUnifiedNavMetricEnabled()) then
        return false
    end
    local cn = CR.ChronoNav
    if not cn or type(cn.EstimateDistance) ~= "function" or type(cn.HasMapData) ~= "function" then
        return false
    end
    local gg = CR.Navigation and CR.Navigation.GeodesicGraph
    if gg and gg._forceLegacy == true then
        return false
    end
    if cn.HasMapData(instID) ~= true then
        return false
    end
    local yieldFn = TravelOracle._activeYieldFn
    if yieldFn == nil and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
        and type(cn.IsHierarchyCached) == "function" and not cn.IsHierarchyCached(instID)
    then
        return false
    end
    if type(cn.GetHierarchy) == "function" and cn.GetHierarchy(instID, yieldFn) == nil then
        return false
    end
    return true
end

function TravelOracle:IsUnifiedMetricActive(instID)
    return IsUnifiedChronoNavActive(instID)
end

local function BuildMacroNavOpts(snapshot, fromPos, toPos)
    local ps
    if CR.Config and type(CR.Config.GetEffectivePathSafety) == "function" then
        ps = CR.Config:GetEffectivePathSafety(snapshot, fromPos and fromPos.uiMapID, toPos and toPos.uiMapID)
    else
        ps = (CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))) or 0.5
    end
    return {
        pathSafety = ps,
        waterWalking = (snapshot and snapshot.canWaterWalk == true) or false,
        hasAquaticForm = (snapshot and snapshot.hasAquaticForm == true) or false,
    }
end

function TravelOracle:EstimateMacroWalkYards(a, b, snapshot, opts)
    local net = Net()
    local wA = (a and net and net.ToWorldPos and net:ToWorldPos(a)) or a
    local wB = (b and net and net.ToWorldPos and net:ToWorldPos(b)) or b
    if not wA or not wB or type(wA.x) ~= "number" or type(wA.y) ~= "number"
        or type(wB.x) ~= "number" or type(wB.y) ~= "number"
    then
        return nil
    end
    local instA = wA.instanceID or 1
    local instB = wB.instanceID or 1
    if instA ~= instB then return false end
    if IsBlockedByTimbermaw(wA, wB, snapshot) or IsBlockedByTeldrassilCliff(wA, wB) then
        return false
    end
    local minYards = (type(opts) == "table" and opts.minYards) or 140
    local straightD = DistYards(wA, wB)
    if straightD < minYards then return straightD end
    if IsUnifiedChronoNavActive(instA) then
        local mOpts = BuildMacroNavOpts(snapshot, wA, wB)
        if type(opts) == "table" and opts.maxExpansions then
            mOpts.maxExpansions = opts.maxExpansions
        end
        local macroYards = CR.ChronoNav.EstimateDistance(instA, wA, wB, mOpts, TravelOracle._activeYieldFn)
        if macroYards == false then return false end
        if type(macroYards) == "number" and macroYards > 0 then
            return macroYards
        end
    end
    if IsUnifiedChronoNavActive(instA) then
        return nil
    end
    local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
    if geoGraph and geoGraph.QueryDistance then
        local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
        local tmBlocked = (type(opts) == "table" and opts.timbermawBlocked ~= nil) and (opts.timbermawBlocked == true)
            or (type(rep576) == "number" and rep576 < 0) or false
        return geoGraph:QueryDistance(wA, wB, { minYards = minYards, timbermawBlocked = tmBlocked })
    end
    return nil
end

local function AdmissibleWalkLowerBoundYards(a, b, snapshot)
    local eu = DistYards(a, b)
    if eu == math.huge then return math.huge end
    local instA = (a and a.instanceID) or 1
    local lb = eu
    if IsUnifiedChronoNavActive(instA) and CR.ChronoNav and type(CR.ChronoNav.EstimateLowerBound) == "function" then
        local mOpts = BuildMacroNavOpts(snapshot, a, b)
        local cLb = CR.ChronoNav.EstimateLowerBound(instA, a, b, mOpts)
        if type(cLb) == "number" and cLb > lb then
            lb = cLb
        end
    end
    lb = lb - 110
    if lb < 0 then lb = 0 end
    return lb
end

local function BaseWalkSeconds(a, b, speed, snapshot, crossZoneFactor, maxUnifiedYards, cachedOnlyUnified, solverFastMetric)
    local straightD = DistYards(a, b)
    local inCompactCity = a and b
        and ((a.uiMapID and COMPACT_CITY_MAPS[a.uiMapID]) or (b.uiMapID and COMPACT_CITY_MAPS[b.uiMapID]))
        and straightD < 500
    if not inCompactCity then
        local cachedGeo = TravelOracle:LookupGeodesicWalkYards(a, b)
        if cachedGeo == false then
            return nil
        elseif type(cachedGeo) == "number" and cachedGeo > 0 then
            return cachedGeo / speed
        end
    end
    if IsBlockedByTimbermaw(a, b, snapshot) or IsBlockedByTeldrassilCliff(a, b) then
        return nil
    end
    local instA = (a and a.instanceID) or 1
    local crossZone = IsCrossZoneWalk(a, b)
    local sameMap = (a and b and a.uiMapID ~= nil and b.uiMapID ~= nil and a.uiMapID == b.uiMapID) and not crossZone
    local fastCapExceeded = (solverFastMetric == true) and (not cachedOnlyUnified)
        and (straightD > (sameMap and 2600 or 1650))
    if not inCompactCity and straightD >= 85 and IsUnifiedChronoNavActive(instA)
        and (not maxUnifiedYards or straightD <= maxUnifiedYards)
    then
        local mOpts = BuildMacroNavOpts(snapshot, a, b)
        local isLiveSync = (TravelOracle._activeYieldFn == nil)
            and (CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true)
        local liveFastOnly = isLiveSync and (snapshot ~= nil and snapshot._liveUiFast == true)
        if cachedOnlyUnified == true or fastCapExceeded or liveFastOnly then
            mOpts.cachedOnly = true
        elseif isLiveSync then
            mOpts.maxExpansions = 220
        elseif snapshot and snapshot._walkOnly == true and TravelOracle._activeYieldFn == nil then
            mOpts.maxExpansions = 1200
        end
        local macroYards = CR.ChronoNav.EstimateDistance(instA, a, b, mOpts, TravelOracle._activeYieldFn)
        if macroYards == false then
            return nil
        elseif type(macroYards) == "number" and macroYards > 0 then
            return macroYards / speed
        end
        if fastCapExceeded or liveFastOnly then
            local netF = Net()
            local lbY = (CR.ChronoNav.EstimateLowerBound and CR.ChronoNav.EstimateLowerBound(instA, a, b, mOpts)) or 0
            local geoY = (netF and type(netF.EstimateGeodesicWalkYards) == "function")
                and netF:EstimateGeodesicWalkYards(a, b, snapshot) or nil
            if geoY == false then
                return nil
            end
            local fallbackY = (type(geoY) == "number" and geoY > 0) and geoY
                or (straightD * (sameMap and 1.18 or (crossZoneFactor or 1.18)))
            local estY = math.max(type(lbY) == "number" and lbY or 0, fallbackY)
            if IsBlockedByHinterlandsWall(a, b) then
                estY = math.max(estY, straightD * 2.3)
            end
            local swimMul = (IsOnFeathermoonIsle(a) ~= IsOnFeathermoonIsle(b)) and FeathermoonSwimMultiplier(snapshot) or 1.0
            return (estY * swimMul) / speed
        end
    end
    local net = Net()
    local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
    local allowGeoGraph = (not crossZone and straightD <= 4000)
        or (crossZone and crossZoneFactor ~= nil
            and a and b and net and net.AreZonesDirectlyAdjacent
            and net:AreZonesDirectlyAdjacent(a.uiMapID, b.uiMapID))
    if allowGeoGraph
        and not inCompactCity
        and not IsUnifiedChronoNavActive(instA)
        and geoGraph and geoGraph.QueryDistance
    then
        local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
        local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
        local preGeoYards = nil
        if straightD >= (geoGraph.MIN_QUERY_YARDS or 140) and geoGraph.QueryFlightNodeDistance then
            local fpA = a and (a._fpNodeID or a.nodeID)
            local fpB = b and (b._fpNodeID or b.nodeID)
            if fpA ~= nil then
                preGeoYards = geoGraph:QueryFlightNodeDistance(fpA, b, tmBlocked)
            elseif fpB ~= nil then
                preGeoYards = geoGraph:QueryFlightNodeDistance(fpB, a, tmBlocked)
            end
        end
        if preGeoYards == nil then
            preGeoYards = geoGraph:QueryDistance(a, b, tmBlocked)
        end
        if type(preGeoYards) == "number" and preGeoYards > 0 then
            local swimMul = (IsOnFeathermoonIsle(a) ~= IsOnFeathermoonIsle(b)) and FeathermoonSwimMultiplier(snapshot) or 1.0
            return (preGeoYards * swimMul) / speed
        end
    end
    local mayBeCrossZone = crossZone
        or not (a and a.uiMapID) or not (b and b.uiMapID)
        or (a.uiMapID == 1414 or b.uiMapID == 1414 or a.uiMapID == 1415 or b.uiMapID == 1415)
        or (a.uiMapID == b.uiMapID and straightD >= 600)
    if mayBeCrossZone and net and type(net.EstimateGeodesicWalkYards) == "function" then
        local geoYards = net:EstimateGeodesicWalkYards(a, b, snapshot)
        if geoYards == false then
            return nil
        elseif type(geoYards) == "number" and geoYards > 0 then
            if crossZoneFactor then
                local swimMul = (IsOnFeathermoonIsle(a) ~= IsOnFeathermoonIsle(b)) and FeathermoonSwimMultiplier(snapshot) or 1.0
                return (geoYards * swimMul) / speed
            end
            if (net.ISOLATED_ZONES and (net.ISOLATED_ZONES[a.uiMapID] or net.ISOLATED_ZONES[b.uiMapID]))
                or (straightD > 0 and geoYards > straightD * 2.5)
            then
                return geoYards / speed
            end
        end
    end
    if straightD == math.huge then return nil end
    local factor = (crossZone and crossZoneFactor) or 1.0
    if IsBlockedByHinterlandsWall(a, b) then
        factor = math.max(factor, 2.3)
    end
    if IsOnFeathermoonIsle(a) ~= IsOnFeathermoonIsle(b) then
        factor = math.max(factor, FeathermoonSwimMultiplier(snapshot)) -- Swimming across the Feathermoon strait vs Water Walking / Aquatic Form
    end
    return (straightD * factor) / speed
end

local function DirectWalkSeconds(wFrom, wTo, speed, snapshot, maxUnifiedYards, cachedOnlyUnified, solverFastMetric)
    return BaseWalkSeconds(wFrom, wTo, speed, snapshot, TravelOracle.CROSS_ZONE_WALK_FACTOR, maxUnifiedYards, cachedOnlyUnified, solverFastMetric)
end

local function HubWalkSeconds(a, b, speed, snapshot, maxUnifiedYards, cachedOnlyUnified, solverFastMetric)
    return BaseWalkSeconds(a, b, speed, snapshot, nil, maxUnifiedYards, cachedOnlyUnified, solverFastMetric)
end

local _knownIDBuf = {}

local function BuildTransitGraphKey(net, snapshot, speed)
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local race = (snapshot and (snapshot.raceFile or snapshot.race)) or ""
    local isDruid = (snapshot and snapshot.classFile == "DRUID" and (snapshot.level or 1) >= 10) and "D1" or "D0"
    local capFb = (snapshot and snapshot.allowCapitalFlightFallback == true) and "C1" or "C0"
    local timbermaw = IsBlockedByTimbermaw({ uiMapID = 1448 }, { uiMapID = 1452 }, snapshot) and "T1" or "T0"
    local spBucket = math.floor((speed or 11.2) * 10 + 0.5)
    local waterTok = (snapshot and snapshot.canWaterWalk) and "W"
        or ((snapshot and snapshot.hasAquaticForm) and ("A" .. tostring(math.floor(((snapshot.waterSwimFactor or 1.58) * 10) + 0.5))) or "N")
    local rev = (net and net._graphRevision) or 0
    local n = 0
    if net and net.FLIGHT_NODES then
        for id, node in pairs(net.FLIGHT_NODES) do
            if node and net:IsFactionMatch(node.faction, faction) and net:IsFlightNodeKnown(node, snapshot) then
                n = n + 1
                _knownIDBuf[n] = tostring(id)
            end
        end
    end
    for i = n + 1, #_knownIDBuf do _knownIDBuf[i] = nil end
    table.sort(_knownIDBuf)
    local fpSig = table.concat(_knownIDBuf, ",")
    local durCount = 0
    local durs = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightDurations
    if type(durs) == "table" then
        for _ in pairs(durs) do durCount = durCount + 1 end
    end
    local trCount = (net and net.TRANSPORTS and #net.TRANSPORTS) or 0
    local uTok = (CR.Config and CR.Config.IsUnifiedNavMetricEnabled and CR.Config:IsUnifiedNavMetricEnabled()) and "U1" or "U0"
    local psTok = PathSafetyStyleBucket(snapshot)
    return table.concat({
        faction, race, isDruid, capFb, timbermaw, waterTok, uTok, psTok,
        tostring(spBucket), tostring(rev), tostring(trCount), tostring(durCount), fpSig,
    }, "|")
end

local function ClassifyGraphPathMode(entryKind, tpMode, hasTaxi, transportKind)
    if entryKind == "spell" or entryKind == "item_teleport" then
        return tpMode or entryKind
    end
    if transportKind then
        return transportKind
    end
    if entryKind == "discover_fp" then
        return "discover_fp"
    end
    if hasTaxi then
        return "taxi"
    end
    return "walk"
end

local function ReconstructGraphLegs(graph, startIdx, endIdx, outLegs)
    if not graph or not startIdx or not endIdx or startIdx == endIdx then
        return
    end
    local N = graph.n
    local cur = startIdx
    local steps = 0
    while cur and cur ~= endIdx and steps < 16 do
        steps = steps + 1
        local edge = graph.firstEdge[cur * N + endIdx]
        if not edge then break end
        local nextIdx = edge.toIdx
        local peekNext = (nextIdx and nextIdx ~= endIdx) and graph.firstEdge[nextIdx * N + endIdx] or nil

        if edge.kind == "walk" then
            if (edge.distYards or 0) > 15 then
                local lbl = "Travel to waypoint"
                if peekNext and peekNext.approachLabel
                    and (peekNext.kind == "portal" or peekNext.kind == "boat" or peekNext.kind == "zeppelin" or peekNext.kind == "tram")
                then
                    lbl = peekNext.approachLabel
                elseif peekNext and peekNext.kind == "taxi" and peekNext.originNode then
                    lbl = "Go to Flight Master: " .. tostring(peekNext.originNode.name)
                elseif peekNext and peekNext.label then
                    lbl = "Go to " .. tostring(peekNext.label)
                end
                outLegs[#outLegs + 1] = {
                    kind = "walk",
                    label = lbl,
                    from = edge.from,
                    to = edge.to,
                    seconds = edge.seconds,
                }
            end
        elseif edge.kind == "taxi" then
            if edge.viaHub and edge.viaHub.nodeID ~= (edge.destNode and edge.destNode.nodeID) then
                local hop1 = edge.hop1Sec or 140
                outLegs[#outLegs + 1] = {
                    kind = "taxi",
                    label = "Druid Flight to " .. tostring(edge.viaHub.name),
                    from = edge.originNode,
                    to = edge.viaHub,
                    originNode = edge.originNode,
                    destNode = edge.viaHub,
                    seconds = hop1,
                }
                outLegs[#outLegs + 1] = {
                    kind = "taxi",
                    label = "Fly to " .. tostring(edge.destNode and edge.destNode.name or "destination"),
                    from = edge.viaHub,
                    to = edge.destNode,
                    originNode = edge.viaHub,
                    destNode = edge.destNode,
                    seconds = math.max(15, (edge.seconds or 0) - hop1),
                }
            else
                outLegs[#outLegs + 1] = {
                    kind = "taxi",
                    label = "Fly from " .. tostring(edge.originNode and edge.originNode.name) .. " to " .. tostring(edge.destNode and edge.destNode.name),
                    from = edge.originNode or edge.from,
                    to = edge.destNode or edge.to,
                    originNode = edge.originNode,
                    destNode = edge.destNode,
                    seconds = edge.seconds,
                }
            end
        else
            outLegs[#outLegs + 1] = {
                kind = edge.kind,
                label = edge.label,
                transportId = edge.transport and edge.transport.id or nil,
                direction = edge.direction,
                from = edge.from,
                to = edge.to,
                seconds = edge.seconds,
            }
        end
        cur = nextIdx
    end
end

local function BuildTransitGraph(net, snapshot, speed)
    TravelOracle._apspCache = TravelOracle._apspCache or {}
    local batchKey = nil
    if TravelOracle._batchGraphCache and TravelOracle._flightNetwork == nil and snapshot then
        local rev = (net and net._graphRevision) or 0
        local trCount = (net and net.TRANSPORTS and #net.TRANSPORTS) or 0
        local durs = CR.Config and CR.Config.charDb and CR.Config.charDb.observedFlightDurations
        local durCount = 0
        if type(durs) == "table" then
            for _ in pairs(durs) do durCount = durCount + 1 end
        end
        local faction = snapshot.faction or "Alliance"
        local race = snapshot.raceFile or snapshot.race or ""
        local isDruid = (snapshot.classFile == "DRUID" and (snapshot.level or 1) >= 10) and "D1" or "D0"
        local timbermaw = IsBlockedByTimbermaw({ uiMapID = 1448 }, { uiMapID = 1452 }, snapshot) and "T1" or "T0"
        local waterTok = snapshot.canWaterWalk and "W"
            or (snapshot.hasAquaticForm and ("A" .. tostring(math.floor(((snapshot.waterSwimFactor or 1.58) * 10) + 0.5))) or "N")
        if rev == TravelOracle._batchGraphRev
            and trCount == TravelOracle._batchTrCount
            and durCount == TravelOracle._batchDurCount
            and snapshot.knownFlightNodes == TravelOracle._batchKnownRef
            and faction == TravelOracle._batchFaction
            and race == TravelOracle._batchRace
            and isDruid == TravelOracle._batchIsDruid
            and timbermaw == TravelOracle._batchTimbermaw
            and waterTok == TravelOracle._batchWaterTok
        then
            local spBucket = math.floor((speed or 11.2) * 10 + 0.5)
            local capFb = (snapshot.allowCapitalFlightFallback == true) and "1" or "0"
            batchKey = tostring(spBucket) .. ":" .. capFb
            local bCached = TravelOracle._batchGraphCache[batchKey]
            if bCached then
                return bCached
            end
        end
    end
    local cacheKey = BuildTransitGraphKey(net, snapshot, speed)
    local cached = TravelOracle._apspCache[cacheKey]
    if cached then
        if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("oracle.apspHit") end
        if batchKey then TravelOracle._batchGraphCache[batchKey] = cached end
        return cached
    end
    if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("oracle.apspBuild") end

    TravelOracle._apspCacheOrder = TravelOracle._apspCacheOrder or {}
    local maxApsp = TravelOracle.MAX_APSP_CACHE or 6
    while #TravelOracle._apspCacheOrder >= maxApsp do
        local oldestKey = table.remove(TravelOracle._apspCacheOrder, 1)
        if oldestKey and oldestKey ~= cacheKey then
            TravelOracle._apspCache[oldestKey] = nil
        end
    end

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local nodes = {}
    local edges = {}
    local nodesByInst = {}
    local fpIndexByNodeID = {}
    local nodeIndexById = {}
    local transportEndsById = {}

    local function addVertex(v)
        local idx = #nodes + 1
        v.index = idx
        nodes[idx] = v
        nodeIndexById[v.id] = idx
        local inst = v.instanceID or 1
        nodesByInst[inst] = nodesByInst[inst] or {}
        nodesByInst[inst][#nodesByInst[inst] + 1] = idx
        return idx
    end

    -- 1. Known Flight Point vertices (sorted for deterministic APSP tie-breaking)
    if net and net.FLIGHT_NODES then
        local fpList = {}
        for _, fnode in pairs(net.FLIGHT_NODES) do
            if fnode and net:IsFactionMatch(fnode.faction, faction) and net:IsFlightNodeKnown(fnode, snapshot) then
                fpList[#fpList + 1] = fnode
            end
        end
        table.sort(fpList, function(a, b) return tostring(a.nodeID) < tostring(b.nodeID) end)
        for _, fnode in ipairs(fpList) do
            local idx = addVertex({
                id = "fp:" .. tostring(fnode.nodeID),
                kind = "fp",
                name = fnode.name,
                node = fnode,
                pos = fnode,
                instanceID = fnode.instanceID or 1,
                uiMapID = fnode.uiMapID,
                druidOnly = (fnode.druidOnly == true),
                eplPvpTower = (fnode.eplPvpTower == true),
                eplTowerOriginOnly = (fnode.eplPvpTower == true and fnode.eplTowerOrigin == true),
                eplTowerDestOnly = (fnode.eplPvpTower == true and fnode.eplTowerOrigin ~= true),
            })
            fpIndexByNodeID[fnode.nodeID] = idx
        end
    end

    -- 2. Transport endpoints (boats, zeppelins, skyships, ferries, tram, portals)
    local activeTransports = {}
    if net and net.TRANSPORTS then
        local playerRace = snapshot and (snapshot.raceFile or snapshot.race)
        local playerRaceLower = type(playerRace) == "string" and playerRace:lower() or nil
        for _, tr in ipairs(net.TRANSPORTS) do
            local raceOk = (not tr.race) or (playerRaceLower ~= nil and tr.race:lower() == playerRaceLower)
            if tr and tr.from and tr.to and raceOk and net:IsFactionMatch(tr.faction, faction) then
                local wA = net:ToWorldPos(tr.from) or tr.from
                local wB = net:ToWorldPos(tr.to) or tr.to
                local fromIdx = addVertex({
                    id = "tr:" .. tostring(tr.id) .. ":from",
                    kind = "transport_end",
                    name = tr.label or tr.id,
                    pos = wA,
                    instanceID = wA.instanceID or 1,
                    uiMapID = wA.uiMapID,
                    transport = tr,
                    endRole = "from",
                    druidOnly = false,
                })
                local toIdx = addVertex({
                    id = "tr:" .. tostring(tr.id) .. ":to",
                    kind = "transport_end",
                    name = tr.label or tr.id,
                    pos = wB,
                    instanceID = wB.instanceID or 1,
                    uiMapID = wB.uiMapID,
                    transport = tr,
                    endRole = "to",
                    druidOnly = false,
                })
                transportEndsById[tr.id] = { fromIdx = fromIdx, toIdx = toIdx }
                activeTransports[#activeTransports + 1] = {
                    tr = tr,
                    wA = wA,
                    wB = wB,
                    fromIdx = fromIdx,
                    toIdx = toIdx,
                }
            end
        end
    end

    local N = #nodes
    local INF = 1e15
    local dist = {}
    local hops = {}
    local firstEdge = {}
    local lastEdgeKind = {}
    local pathHasTaxi = {}
    local pathTransportKind = {}

    for i = 1, N do
        local row = i * N
        for j = 1, N do
            dist[row + j] = (i == j) and 0 or INF
            hops[row + j] = (i == j) and 0 or 999
        end
    end

    local function addDirectEdge(uIdx, vIdx, weight, edgeSpec)
        if not weight then return end
        local cell = uIdx * N + vIdx
        if weight > dist[cell] + 1e-6 then
            return
        end
        if math.abs(weight - dist[cell]) <= 1e-6 and 1 >= hops[cell] then
            return
        end
        edgeSpec.toIdx = vIdx
        dist[cell] = weight
        hops[cell] = 1
        firstEdge[cell] = edgeSpec
        lastEdgeKind[cell] = edgeSpec.kind
        edges[#edges + 1] = { fromIdx = uIdx, toIdx = vIdx, kind = edgeSpec.kind, weight = weight }
        if edgeSpec.kind == "taxi" then
            pathHasTaxi[uIdx * N + vIdx] = true
            pathTransportKind[uIdx * N + vIdx] = nil
        elseif edgeSpec.kind == "boat" or edgeSpec.kind == "zeppelin" or edgeSpec.kind == "tram" or edgeSpec.kind == "portal" then
            pathHasTaxi[uIdx * N + vIdx] = false
            pathTransportKind[uIdx * N + vIdx] = edgeSpec.kind
        else
            pathHasTaxi[uIdx * N + vIdx] = false
            pathTransportKind[uIdx * N + vIdx] = nil
        end
    end

    -- 3A. Fixed transport edges
    for _, item in ipairs(activeTransports) do
        local tr, wA, wB = item.tr, item.wA, item.wB
        local fwSec = (net and net.GetTransportSeconds and net:GetTransportSeconds(tr, "fw"))
            or tr.seconds or (tr.kind == "portal" and 6 or 120)
        addDirectEdge(item.fromIdx, item.toIdx, fwSec, {
            kind = tr.kind,
            transport = tr,
            direction = "fw",
            label = tr.forwardLabel or tr.label,
            approachLabel = tr.forwardApproachLabel,
            from = wA,
            to = wB,
            seconds = fwSec,
        })
        if tr.bidirectional == true then
            local bwSec = (net and net.GetTransportSeconds and net:GetTransportSeconds(tr, "bw"))
                or tr.seconds or (tr.kind == "portal" and 6 or 120)
            addDirectEdge(item.toIdx, item.fromIdx, bwSec, {
                kind = tr.kind,
                transport = tr,
                direction = "bw",
                label = tr.backwardLabel or tr.label,
                approachLabel = tr.backwardApproachLabel,
                from = wB,
                to = wA,
                seconds = bwSec,
            })
        end
    end

    -- 3B. Flight edges between known FPs on the same continent
    for uIdx = 1, N do
        if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
            TravelOracle._activeYieldFn()
        end
        local u = nodes[uIdx]
        if u.kind == "fp" and not u.eplTowerDestOnly then
            local uNode = u.node
            local sameInst = nodesByInst[u.instanceID] or {}
            for _, vIdx in ipairs(sameInst) do
                if vIdx ~= uIdx then
                    local v = nodes[vIdx]
                    if v.kind == "fp" and not v.druidOnly and not v.eplTowerOriginOnly and not IsBlockedByTeldrassilCliff(u.pos, v.pos) then
                        local vNode = v.node
                        if uNode.druidOnly and uNode.directTargets then
                            local directHop = uNode.directTargets[vNode.nodeID]
                            if directHop then
                                addDirectEdge(uIdx, vIdx, directHop, {
                                    kind = "taxi",
                                    originNode = uNode,
                                    destNode = vNode,
                                    seconds = directHop,
                                })
                            else
                                for hubID, hop1Sec in pairs(uNode.directTargets) do
                                    local hubNode = net.FLIGHT_NODES[hubID]
                                    if hubNode then
                                        local hop2Sec = (hubID == vNode.nodeID) and 0 or net:EstimateFlightDuration(hubNode, vNode, snapshot)
                                        if hop2Sec then
                                            local totalFly = hop1Sec + hop2Sec + 8
                                            addDirectEdge(uIdx, vIdx, totalFly, {
                                                kind = "taxi",
                                                originNode = uNode,
                                                destNode = vNode,
                                                viaHub = hubNode,
                                                hop1Sec = hop1Sec,
                                                seconds = totalFly,
                                            })
                                            break
                                        end
                                    end
                                end
                            end
                        else
                            local flySec = net:EstimateFlightDuration(uNode, vNode, snapshot)
                            if flySec then
                                addDirectEdge(uIdx, vIdx, flySec, {
                                    kind = "taxi",
                                    originNode = uNode,
                                    destNode = vNode,
                                    seconds = flySec,
                                })
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3C. Walk transfer edges bridging FPs and transport endpoints on the same continent (up to 600s)
    local maxWalkYards = 600 * math.max(1, speed)
    local batchFn = CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource
    for inst, instIdxs in pairs(nodesByInst) do
        local m = #instIdxs
        if batchFn and IsUnifiedChronoNavActive(inst) then
            local isLiveSync = (TravelOracle._activeYieldFn == nil)
                and (CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true) or false
            local mOpts = BuildMacroNavOpts(snapshot)
            local fpTransferMaxYards = math.min(maxWalkYards, isLiveSync and 1200 or 2600)
            local nonFpTransferMaxYards = math.min(maxWalkYards, isLiveSync and 1500 or 3600)
            if isLiveSync then
                mOpts.maxExpansions = 450
            end
            for a = 1, m - 1 do
                if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                    TravelOracle._activeYieldFn()
                end
                local uIdx = instIdxs[a]
                local u = nodes[uIdx]
                if not u.druidOnly then
                    local targets = {}
                    local distMap = {}
                    local waveMax = 0
                    for b = a + 1, m do
                        local vIdx = instIdxs[b]
                        local v = nodes[vIdx]
                        local allowUV = (not u.eplTowerOriginOnly and not v.eplTowerDestOnly)
                        local allowVU = (not v.eplTowerOriginOnly and not u.eplTowerDestOnly)
                        if not v.druidOnly and (allowUV or allowVU) then
                            local pairCap = (u.kind == "fp" and v.kind == "fp") and fpTransferMaxYards or nonFpTransferMaxYards
                            local dAB = DistYards(u.pos, v.pos)
                            if dAB <= pairCap
                                and not IsBlockedByTeldrassilCliff(u.pos, v.pos)
                                and not IsBlockedByTimbermaw(u.pos, v.pos, snapshot)
                            then
                                targets[#targets + 1] = { id = vIdx, pos = v.pos }
                                distMap[vIdx] = dAB
                                if pairCap > waveMax then waveMax = pairCap end
                            end
                        end
                    end
                    if #targets > 0 then
                        local res = batchFn(inst, u.pos, targets, waveMax, mOpts, TravelOracle._activeYieldFn)
                        for vIdx, yards in pairs(res) do
                            if type(yards) == "number" and yards >= 0 then
                                local wSec = yards / speed
                                if wSec <= 600 then
                                    local dAB = distMap[vIdx] or yards
                                    local v = nodes[vIdx]
                                    if not u.eplTowerOriginOnly and not v.eplTowerDestOnly then
                                        addDirectEdge(uIdx, vIdx, wSec, {
                                            kind = "walk",
                                            from = u.pos,
                                            to = v.pos,
                                            seconds = wSec,
                                            distYards = dAB,
                                        })
                                    end
                                    if not v.eplTowerOriginOnly and not u.eplTowerDestOnly then
                                        addDirectEdge(vIdx, uIdx, wSec, {
                                            kind = "walk",
                                            from = v.pos,
                                            to = u.pos,
                                            seconds = wSec,
                                            distYards = dAB,
                                        })
                                    end
                                end
                            end
                        end
                    end
                end
            end
        else
            for a = 1, m do
                if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                    TravelOracle._activeYieldFn()
                end
                local uIdx = instIdxs[a]
                local u = nodes[uIdx]
                if not u.druidOnly and not u.eplTowerOriginOnly then
                    for b = 1, m do
                        if (b % 4 == 0) and TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                            TravelOracle._activeYieldFn()
                        end
                        if a ~= b then
                            local vIdx = instIdxs[b]
                            local v = nodes[vIdx]
                            if not v.druidOnly and not v.eplTowerDestOnly then
                                local dAB = DistYards(u.pos, v.pos)
                                if dAB <= maxWalkYards and not IsBlockedByTeldrassilCliff(u.pos, v.pos) then
                                    local wSec = DirectWalkSeconds(u.pos, v.pos, speed, snapshot)
                                    if wSec and wSec <= 600 then
                                        addDirectEdge(uIdx, vIdx, wSec, {
                                            kind = "walk",
                                            from = u.pos,
                                            to = v.pos,
                                            seconds = wSec,
                                            distYards = dAB,
                                        })
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 4. Floyd-Warshall APSP across the full multi-modal graph
    for k = 1, N do
        if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
            TravelOracle._activeYieldFn()
        end
        if not nodes[k].druidOnly then
            local kRow = k * N
            for i = 1, N do
                local iRow = i * N
                local dik = dist[iRow + k]
                if dik < INF then
                    for j = 1, N do
                        local feKJ = firstEdge[kRow + j]
                        local sameContinentTaxiChain = nodes[k].kind == "fp"
                            and nodes[i].instanceID == nodes[k].instanceID and nodes[k].instanceID == nodes[j].instanceID
                            and not nodes[i].druidOnly
                            and lastEdgeKind[iRow + k] == "taxi"
                            and feKJ ~= nil and feKJ.kind == "taxi"
                        if not sameContinentTaxiChain then
                            local dkj = dist[kRow + j]
                            if dkj < INF then
                                local alt = dik + dkj
                                local altHops = (hops[iRow + k] or 1) + (hops[kRow + j] or 1)
                                local curDist = dist[iRow + j]
                                local curHops = hops[iRow + j] or 999
                                if alt < (curDist - 1e-6) or (math.abs(alt - curDist) <= 1e-6 and altHops < curHops) then
                                    dist[iRow + j] = alt
                                    hops[iRow + j] = altHops
                                    firstEdge[iRow + j] = firstEdge[iRow + k]
                                    lastEdgeKind[iRow + j] = lastEdgeKind[kRow + j]
                                    pathHasTaxi[iRow + j] = pathHasTaxi[iRow + k] or pathHasTaxi[kRow + j]
                                    pathTransportKind[iRow + j] = pathTransportKind[iRow + k] or pathTransportKind[kRow + j]
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local maxExitAdv, maxEntryAdv = nil, nil
    if N <= 160 then
        maxExitAdv = {}
        maxEntryAdv = {}
        for cand = 1, N do
            if not nodes[cand].druidOnly then
                local cInst = nodes[cand].instanceID
                local cRow = cand * N
                for k = 1, N do
                    if cand ~= k and not nodes[k].druidOnly and nodes[k].instanceID == cInst then
                        local kRow = k * N
                        local advEx = -INF
                        for u = 1, N do
                            local uRow = u * N
                            local duCand = dist[uRow + cand]
                            if duCand < INF then
                                local duK = dist[uRow + k]
                                if duK >= INF then
                                    advEx = INF
                                    break
                                end
                                local diff = duK - duCand
                                if diff > advEx then advEx = diff end
                            end
                        end
                        maxExitAdv[cRow + k] = (advEx > -INF) and advEx or -INF

                        local advEn = -INF
                        for v = 1, N do
                            local dCandV = dist[cRow + v]
                            if dCandV < INF then
                                local dKV = dist[kRow + v]
                                if dKV >= INF then
                                    advEn = INF
                                    break
                                end
                                local diff = dKV - dCandV
                                if diff > advEn then advEn = diff end
                            end
                        end
                        maxEntryAdv[cRow + k] = (advEn > -INF) and advEn or -INF
                    end
                end
            end
        end
    end

    local graph = {
        key = cacheKey,
        n = N,
        nodes = nodes,
        edges = edges,
        nodesByInst = nodesByInst,
        fpIndexByNodeID = fpIndexByNodeID,
        nodeIndexById = nodeIndexById,
        transportEndsById = transportEndsById,
        dist = dist,
        hops = hops,
        firstEdge = firstEdge,
        pathHasTaxi = pathHasTaxi,
        pathTransportKind = pathTransportKind,
        maxExitAdv = maxExitAdv,
        maxEntryAdv = maxEntryAdv,
        inf = INF,
    }
    TravelOracle._apspCache[cacheKey] = graph
    TravelOracle._apspCacheOrder = TravelOracle._apspCacheOrder or {}
    TravelOracle._apspCacheOrder[#TravelOracle._apspCacheOrder + 1] = cacheKey
    if batchKey and TravelOracle._batchGraphCache then
        TravelOracle._batchGraphCache[batchKey] = graph
    end
    return graph
end

function TravelOracle:GetTransitGraph(snapshot)
    local net = Net()
    if not net then return nil end
    return BuildTransitGraph(net, snapshot, SpeedFor(snapshot))
end

local function GetFlightNodesForContinent(net, instanceID, faction)
    if not net or not net.FLIGHT_NODES then return nil end
    TravelOracle._flightCtxCache = TravelOracle._flightCtxCache or {}
    local cacheKey = tostring(net.FLIGHT_NODES) .. ":" .. tostring(instanceID) .. ":" .. tostring(faction)
    local nodes = TravelOracle._flightCtxCache[cacheKey]
    if nodes then
        return nodes
    end
    nodes = {}
    for _, node in pairs(net.FLIGHT_NODES) do
        if node.instanceID == instanceID and net:IsFactionMatch(node.faction, faction) then
            nodes[#nodes + 1] = node
        end
    end
    TravelOracle._flightCtxCacheCount = (TravelOracle._flightCtxCacheCount or 0) + 1
    if TravelOracle._flightCtxCacheCount > (TravelOracle.MAX_FLIGHT_CTX_CACHE or 32) then
        for k in pairs(TravelOracle._flightCtxCache) do TravelOracle._flightCtxCache[k] = nil end
        TravelOracle._flightCtxCacheCount = 1
    end
    TravelOracle._flightCtxCache[cacheKey] = nodes
    return nodes
end

local function AppendLegs(dst, src)
    for _, leg in ipairs(src or {}) do
        dst[#dst + 1] = leg
    end
end

local function CollectAvailableTeleports(net, snapshot)
    local out = {}
    if not net then return out end
    local faction = snapshot and snapshot.faction or "Alliance"
    local classFile = snapshot and snapshot.classFile
    local spells = (snapshot and snapshot.knownSpells) or {}
    local readyItems = (snapshot and snapshot.readyTeleportItems) or {}

    for _, tp in ipairs(net.TELEPORTS or {}) do
        local knowsSpell = spells[tp.spellID] == true
            or (tp.spellID == TravelOracle.MOONGLADE_SPELL_ID and classFile == "DRUID" and ((snapshot and snapshot.level) or 0) >= 10)
        if knowsSpell and net:IsFactionMatch(tp.faction, faction) then
            out[#out + 1] = {
                kind = "spell",
                spellID = tp.spellID,
                name = tp.name,
                castSeconds = tp.castSeconds or 12,
                to = tp.to,
                mode = (tp.spellID == TravelOracle.MOONGLADE_SPELL_ID) and "teleport_moonglade" or "teleport",
            }
        end
    end

    for _, tp in ipairs(net.ITEM_TELEPORTS or {}) do
        if tp.itemID and readyItems[tp.itemID] == true and net:IsFactionMatch(tp.faction, faction) then
            out[#out + 1] = {
                kind = "item_teleport",
                itemID = tp.itemID,
                name = tp.name,
                castSeconds = tp.castSeconds or 10,
                to = tp.to,
                mode = "item_teleport",
            }
        end
    end

    return out
end

local function JourneyTransportTokens(plan)
    local tokens = {}
    for _, leg in ipairs((plan and plan.legs) or {}) do
        if leg then
            local k = leg.kind
            if k == "taxi" then
                local oID = (leg.originNode and leg.originNode.nodeID) or GridPosKey(leg.from)
                local dID = (leg.destNode and leg.destNode.nodeID) or GridPosKey(leg.to)
                tokens[#tokens + 1] = "taxi:" .. tostring(oID) .. "->" .. tostring(dID)
            elseif k == "boat" or k == "zeppelin" or k == "tram" or k == "portal" then
                tokens[#tokens + 1] = k .. ":" .. tostring(leg.transportId or leg.label or "") .. ":" .. tostring(leg.direction or "")
            elseif k == "spell" or k == "item_teleport" then
                tokens[#tokens + 1] = k .. ":" .. tostring(leg.spellID or leg.itemID or leg.label or "")
            elseif k == "hearth" then
                tokens[#tokens + 1] = "hearth:" .. tostring((leg.to and leg.to.uiMapID) or GridPosKey(leg.to))
            end
        end
    end
    return tokens
end

local function JourneyRouteSignature(plan)
    local tokens = JourneyTransportTokens(plan)
    if #tokens == 0 then
        return tostring((plan and plan.mode) or "walk")
    end
    return tostring((plan and plan.mode) or "transit") .. ":" .. table.concat(tokens, ">")
end

local function SelectAlternativeJourney(candidates, bestPlan, wFrom, wTo, speed, snapshot, extraCandidates)
    if not bestPlan then return nil end
    local bestSig = JourneyRouteSignature(bestPlan)
    local bySig = {}
    local function consider(c)
        if type(c) ~= "table" then return end
        if type(c.seconds) ~= "number" or c.seconds <= 0 or c.seconds >= math.huge then return end
        if type(c.legs) ~= "table" or #c.legs == 0 then return end
        local sig = JourneyRouteSignature(c)
        if sig == bestSig then return end
        local prev = bySig[sig]
        if not prev or c.seconds < prev.seconds or (math.abs(c.seconds - prev.seconds) <= 1e-6 and #c.legs < #prev.legs) then
            bySig[sig] = c
        end
    end
    if type(candidates) == "table" then
        for i = 1, #candidates do
            consider(candidates[i])
        end
    end
    if type(extraCandidates) == "table" then
        for i = 1, #extraCandidates do
            consider(extraCandidates[i])
        end
    end
    if bestSig ~= "walk" and not bySig["walk"]
        and wFrom and wTo
        and (wFrom.instanceID or 1) == (wTo.instanceID or 1)
        and not IsBlockedByTeldrassilCliff(wFrom, wTo)
        and not IsBlockedByTimbermaw(wFrom, wTo, snapshot)
        and not IsBlockedByHinterlandsWall(wFrom, wTo)
    then
        local directSec = DirectWalkSeconds(wFrom, wTo, speed, snapshot)
        if type(directSec) == "number" and directSec > 0 and directSec < math.huge then
            consider({
                seconds = directSec,
                effectiveSeconds = directSec,
                mode = "walk",
                legs = {
                    {
                        kind = "walk",
                        label = "Walk / ride directly to destination",
                        from = wFrom,
                        to = wTo,
                        seconds = directSec,
                    },
                },
            })
        end
    end
    local alt = nil
    for _, c in pairs(bySig) do
        if not alt or c.seconds < alt.seconds or (math.abs(c.seconds - alt.seconds) <= 1e-6 and #c.legs < #alt.legs) then
            alt = c
        end
    end
    if not alt then return nil end
    return {
        seconds = alt.seconds,
        effectiveSeconds = alt.effectiveSeconds or alt.seconds,
        mode = alt.mode or "walk",
        legs = alt.legs,
        savedSeconds = alt.savedSeconds,
        deltaSeconds = (alt.seconds or 0) - (bestPlan.seconds or 0),
    }
end

local function IsTokenSuffix(candidateTokens, committedTokens)
    local nc = type(candidateTokens) == "table" and #candidateTokens or 0
    local nm = type(committedTokens) == "table" and #committedTokens or 0
    if nc == 0 or nm == 0 or nc > nm then
        return false
    end
    local offset = nm - nc
    for i = 1, nc do
        if candidateTokens[i] ~= committedTokens[offset + i] then
            return false
        end
    end
    return true
end

function TravelOracle:GetJourneyTransportTokens(journey)
    return JourneyTransportTokens(journey)
end

function TravelOracle:IsTokenSuffix(candidateTokens, committedTokens)
    return IsTokenSuffix(candidateTokens, committedTokens)
end

local function MatchCommittedEdgeToken(graph, entry, firstEdge, committedTokenSet)
    if not committedTokenSet then return nil end
    if entry.entryKind == "discover_fp" and entry.discoverNode and entry.destNode then
        local tok = "taxi:" .. tostring(entry.discoverNode.nodeID) .. "->" .. tostring(entry.destNode.nodeID)
        if committedTokenSet[tok] then return tok end
    end
    if not firstEdge then return nil end
    if firstEdge.kind == "taxi" and firstEdge.originNode and firstEdge.destNode then
        local tok = "taxi:" .. tostring(firstEdge.originNode.nodeID) .. "->" .. tostring(firstEdge.destNode.nodeID)
        if committedTokenSet[tok] then return tok end
    elseif firstEdge.kind == "boat" or firstEdge.kind == "zeppelin" or firstEdge.kind == "tram" or firstEdge.kind == "portal" then
        local tok = firstEdge.kind .. ":" .. tostring(firstEdge.transport and firstEdge.transport.id or firstEdge.label or "") .. ":" .. tostring(firstEdge.direction or "")
        if committedTokenSet[tok] then return tok end
    end
    return nil
end

local function BuildCandidateFromPair(graph, wFrom, wTo, entry, exit)
    local N = graph.n
    local u = graph.nodes[entry.uIdx]
    local v = graph.nodes[exit.vIdx]
    local legs = {}
    local firstEdge = (entry.uIdx ~= exit.vIdx) and graph.firstEdge[entry.uIdx * N + exit.vIdx] or nil

    if entry.entryKind == "walk" then
        if (entry.entryDist or 0) > 15 then
            local lbl = "Travel to waypoint"
            if firstEdge then
                if firstEdge.approachLabel
                    and (firstEdge.kind == "portal" or firstEdge.kind == "boat" or firstEdge.kind == "zeppelin" or firstEdge.kind == "tram")
                then
                    lbl = firstEdge.approachLabel
                elseif firstEdge.kind == "taxi" and firstEdge.originNode then
                    lbl = "Go to Flight Master: " .. tostring(firstEdge.originNode.name)
                elseif firstEdge.label then
                    lbl = "Go to " .. tostring(firstEdge.label)
                end
            elseif u and u.kind == "fp" and u.node then
                lbl = "Go to Flight Master: " .. tostring(u.node.name)
            end
            legs[#legs + 1] = {
                kind = "walk",
                label = lbl,
                from = wFrom,
                to = u.pos,
                flightNode = (firstEdge and firstEdge.originNode) or (u and u.node) or nil,
                seconds = entry.entrySec,
            }
        end
    elseif entry.entryKind == "discover_fp" then
        if entry.discoverNode and entry.destNode then
            legs[#legs + 1] = {
                kind = "discover_fp",
                label = "Discover Flight Point: " .. tostring(entry.discoverNode.name),
                from = wFrom,
                to = entry.discoverNode,
                flightNode = entry.discoverNode,
                seconds = entry.walkToOrig,
            }
            legs[#legs + 1] = {
                kind = "taxi",
                label = "Fly from " .. tostring(entry.discoverNode.name) .. " to " .. tostring(entry.destNode.name),
                from = entry.discoverNode,
                to = entry.destNode,
                originNode = entry.discoverNode,
                destNode = entry.destNode,
                seconds = entry.flySec,
            }
        end
    elseif entry.entryKind == "spell" or entry.entryKind == "item_teleport" then
        local tp = entry.teleport
        legs[#legs + 1] = {
            kind = tp.kind,
            spellID = tp.spellID,
            itemID = tp.itemID,
            label = (tp.kind == "item_teleport" and "Use " or "Cast ") .. tostring(tp.name),
            from = wFrom,
            to = entry.wTp,
            seconds = tp.castSeconds,
        }
        if (entry.tpWalkDist or 0) > 15 then
            local lbl = "Travel to waypoint"
            if firstEdge then
                if firstEdge.approachLabel
                    and (firstEdge.kind == "portal" or firstEdge.kind == "boat" or firstEdge.kind == "zeppelin" or firstEdge.kind == "tram")
                then
                    lbl = firstEdge.approachLabel
                elseif firstEdge.kind == "taxi" and firstEdge.originNode then
                    lbl = "Go to Flight Master: " .. tostring(firstEdge.originNode.name)
                elseif firstEdge.label then
                    lbl = "Go to " .. tostring(firstEdge.label)
                end
            elseif u and u.kind == "fp" and u.node then
                lbl = "Go to Flight Master: " .. tostring(u.node.name)
            end
            legs[#legs + 1] = {
                kind = "walk",
                label = lbl,
                from = entry.wTp,
                to = u.pos,
                flightNode = (firstEdge and firstEdge.originNode) or (u and u.node) or nil,
                seconds = entry.tpWalkSec,
            }
        end
    end

    ReconstructGraphLegs(graph, entry.uIdx, exit.vIdx, legs)

    if (exit.exitDist or 0) > 15 and v then
        legs[#legs + 1] = {
            kind = "walk",
            label = "Travel to destination",
            from = v.pos,
            to = wTo,
            seconds = exit.exitSec,
        }
    end

    return {
        seconds = entry.totalSec,
        effectiveSeconds = entry.effSec,
        mode = entry.mode,
        legs = legs,
    }
end

local function SolveTransitQuery(wFrom, wTo, snapshot, speed, collectCandidates, committedTokenSet)
    local net = Net()
    local subTr = net and net.GetTransitSubInstanceTransport and net:GetTransitSubInstanceTransport(wFrom.instanceID, wFrom.uiMapID)
    if subTr and subTr.from and subTr.to then
        local exitSec = math.max(15, math.floor((subTr.seconds or 95) * 0.5))
        local wA = net:ToWorldPos(subTr.from) or subTr.from
        local wB = net:ToWorldPos(subTr.to) or subTr.to
        local exits = {
            {
                exitPos = wB,
                fromPos = wA,
                direction = "fw",
                label = subTr.forwardLabel or subTr.label or "Ride Deeprun Tram",
            },
            {
                exitPos = wA,
                fromPos = wB,
                direction = "bw",
                label = subTr.backwardLabel or subTr.label or "Ride Deeprun Tram",
            },
        }
        local subCandidates = collectCandidates and {} or nil
        local bestSub = nil
        for _, ex in ipairs(exits) do
            if ex.exitPos and not (net.IsTransitSubInstance and net:IsTransitSubInstance(ex.exitPos.instanceID, ex.exitPos.uiMapID)) then
                local onward = SolveTransitQuery(ex.exitPos, wTo, snapshot, speed, collectCandidates, nil)
                local atDest = (ex.exitPos.instanceID or 0) == (wTo.instanceID or 0) and DistYards(ex.exitPos, wTo) <= 120
                if onward or atDest then
                    local totalSec = exitSec + (onward and onward.seconds or 0)
                    local effSec = exitSec + (onward and (onward.effectiveSeconds or onward.seconds) or 0)
                    local cand = {
                        seconds = totalSec,
                        effectiveSeconds = effSec,
                        mode = subTr.kind or "tram",
                    }
                    if collectCandidates then
                        local legs = {
                            {
                                kind = subTr.kind or "tram",
                                transportId = subTr.id,
                                direction = ex.direction,
                                label = ex.label,
                                from = ex.fromPos,
                                to = ex.exitPos,
                                seconds = exitSec,
                            },
                        }
                        if onward and onward.legs then
                            AppendLegs(legs, onward.legs)
                        end
                        cand.legs = legs
                        subCandidates[#subCandidates + 1] = cand
                    end
                    if not bestSub or cand.effectiveSeconds < bestSub.effectiveSeconds - 1e-6 then
                        bestSub = cand
                    end
                end
            end
        end
        if bestSub then
            if collectCandidates then
                return bestSub, subCandidates
            end
            return { seconds = bestSub.seconds, effectiveSeconds = bestSub.effectiveSeconds, mode = bestSub.mode }, nil
        end
    end

    local solverFastMetric = (not collectCandidates) and (TravelOracle._activeYieldFn ~= nil)
    local sameInst = (wFrom.instanceID == wTo.instanceID)
    local directDist = sameInst and DistYards(wFrom, wTo) or math.huge
    local deferDirectWalk = (not collectCandidates) and sameInst and (directDist >= 450)
        and (not IsDeadOrGhost(snapshot))
        and (not (snapshot and snapshot._walkOnly == true))
        and (TravelOracle._flightNetwork == nil)
    local walkSecDirect = (sameInst and not deferDirectWalk)
        and DirectWalkSeconds(wFrom, wTo, speed, snapshot, nil, nil, solverFastMetric) or nil

    if sameInst and IsDeadOrGhost(snapshot) then
        local ghostSec = walkSecDirect or ((directDist < math.huge) and math.max(1, directDist / math.max(1, speed))) or 1
        if collectCandidates then
            local dw = {
                seconds = ghostSec,
                effectiveSeconds = ghostSec,
                mode = "walk",
                legs = {
                    { kind = "walk", label = "Run to destination", from = wFrom, to = wTo, seconds = ghostSec },
                },
            }
            return dw, { dw }
        end
        return { seconds = ghostSec, effectiveSeconds = ghostSec, mode = "walk" }, nil
    end

    if sameInst and walkSecDirect and ((walkSecDirect * speed) < 450 or (snapshot and snapshot._walkOnly == true)) then
        if collectCandidates then
            local dw = {
                seconds = walkSecDirect,
                effectiveSeconds = walkSecDirect,
                mode = "walk",
                legs = {
                    { kind = "walk", label = "Travel to waypoint", from = wFrom, to = wTo, seconds = walkSecDirect },
                },
            }
            return dw, { dw }
        end
        return { seconds = walkSecDirect, effectiveSeconds = walkSecDirect, mode = "walk" }, nil
    end

    local bestScalarEff = nil
    local bestScalarSec = nil
    local bestScalarMode = nil
    local candidates = collectCandidates and {} or nil

    if walkSecDirect then
        bestScalarEff = walkSecDirect
        bestScalarSec = walkSecDirect
        bestScalarMode = "walk"
        if candidates then
            candidates[#candidates + 1] = {
                seconds = walkSecDirect,
                effectiveSeconds = walkSecDirect,
                mode = "walk",
                legs = {
                    { kind = "walk", label = "Travel to waypoint", from = wFrom, to = wTo, seconds = walkSecDirect },
                },
            }
        end
    end

    -- Test hook override support
    if sameInst and not IsBlockedByTeldrassilCliff(wFrom, wTo)
        and TravelOracle._flightNetwork and type(TravelOracle._flightNetwork.EstimateFlightSeconds) == "function"
    then
        local ok, flightSec = pcall(TravelOracle._flightNetwork.EstimateFlightSeconds, TravelOracle._flightNetwork, wFrom, wTo, snapshot)
        if ok and type(flightSec) == "number" then
            if not bestScalarEff or flightSec < bestScalarEff then
                bestScalarEff = flightSec
                bestScalarSec = flightSec
                bestScalarMode = "taxi"
            end
            if candidates then
                candidates[#candidates + 1] = {
                    seconds = flightSec,
                    effectiveSeconds = flightSec,
                    mode = "taxi",
                    legs = {
                        { kind = "taxi", label = "Fly to destination", from = wFrom, to = wTo, seconds = flightSec },
                    },
                }
            end
        end
    end

    if net then
        local graph = BuildTransitGraph(net, snapshot, speed)
        local N = graph.n
        local INF = graph.inf
        local nodes = graph.nodes
        local distM = graph.dist
        local firstEdgeM = graph.firstEdge
        local pathHasTaxiM = graph.pathHasTaxi
        local pathTransportKindM = graph.pathTransportKind
        local faction = (snapshot and snapshot.faction) or "Alliance"

        -- Collect exit vertices on destination continent
        local isLiveSync = (TravelOracle._activeYieldFn == nil)
            and (CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true) or false
        local exits, entries
        local exitCount, entryCount = 0, 0
        if not collectCandidates then
            local curGeoRev = TravelOracle._geoWalkRev or 0
            if graph._scalarGeoRev ~= curGeoRev then
                graph._scalarExitCache = nil
                graph._scalarExitCount = 0
                graph._scalarEntryCache = nil
                graph._scalarEntryCount = 0
                graph._scalarTpCache = nil
                graph._scalarTpCount = 0
                graph._scalarGeoRev = curGeoRev
            end
            -- Factorized scalar exit cache keyed by PosKey(wTo) on the cached TransitGraph
            local eCache = graph._scalarExitCache
            if not eCache then eCache = {}; graph._scalarExitCache = eCache; graph._scalarExitCount = 0 end
            local eKey = PosKey(wTo)
            local eData = eCache[eKey]
            if not eData then
                local imm, other = {}, nil
                local destIdxs = graph.nodesByInst[wTo.instanceID] or {}
                if CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource and IsUnifiedChronoNavActive(wTo.instanceID) then
                    local pfTargets = {}
                    for i = 1, #destIdxs do
                        local v = nodes[destIdxs[i]]
                        if v and not v.druidOnly and not v.eplTowerOriginOnly and not IsBlockedByTeldrassilCliff(v.pos, wTo) then
                            local dExit = DistYards(v.pos, wTo)
                            if (wTo.uiMapID and v.pos and v.pos.uiMapID == wTo.uiMapID) or (v.kind ~= "fp" and dExit <= 1200) then
                                pfTargets[#pfTargets + 1] = { id = destIdxs[i], pos = v.pos }
                            end
                        end
                    end
                    if #pfTargets > 1 then
                        local bOpts = BuildMacroNavOpts(snapshot, wTo)
                        local bMaxY = isLiveSync and 1800 or 3200
                        if isLiveSync then bOpts.maxExpansions = 260 end
                        CR.ChronoNav.EstimateDistancesFromSource(wTo.instanceID, wTo, pfTargets, bMaxY, bOpts, TravelOracle._activeYieldFn)
                    end
                end
                for i = 1, #destIdxs do
                    local vIdx = destIdxs[i]
                    local v = nodes[vIdx]
                    if v and not v.druidOnly and not v.eplTowerOriginOnly and not IsBlockedByTeldrassilCliff(v.pos, wTo) then
                        local dExit = DistYards(v.pos, wTo)
                        local isImmediateExit = (wTo.uiMapID and v.pos and v.pos.uiMapID == wTo.uiMapID)
                            or (v.kind ~= "fp" and dExit <= 1200)
                        if isImmediateExit then
                            local eSec = DirectWalkSeconds(v.pos, wTo, speed, snapshot, nil, isLiveSync, solverFastMetric)
                            if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                TravelOracle._activeYieldFn()
                            end
                            if eSec then
                                imm[#imm + 1] = { vIdx = vIdx, exitSec = eSec, exitDist = dExit }
                            end
                        elseif not IsBlockedByTimbermaw(v.pos, wTo, snapshot) then
                            other = other or {}
                            other[#other + 1] = { vIdx = vIdx, pos = v.pos, d = dExit }
                        end
                    end
                end
                local topOther = {}
                if other then
                    local maxExitAdv = graph.maxExitAdv
                    table.sort(other, function(a, b) return a.d < b.d end)
                    for i = 1, math.min(4, #other) do
                        local cand = other[i]
                        local dominated = false
                        if maxExitAdv and #imm > 0 then
                            local lbSec = AdmissibleWalkLowerBoundYards(cand.pos, wTo, snapshot) / speed
                            local cRow = cand.vIdx * N
                            for j = 1, #imm do
                                local ex = imm[j]
                                local adv = maxExitAdv[cRow + ex.vIdx]
                                if adv ~= nil and adv < INF and lbSec >= (ex.exitSec + adv - 1e-6) then
                                    dominated = true
                                    break
                                end
                            end
                        end
                        if not dominated then
                            local eSec = DirectWalkSeconds(cand.pos, wTo, speed, snapshot, 3200, isLiveSync, solverFastMetric)
                            if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                TravelOracle._activeYieldFn()
                            end
                            if eSec then
                                topOther[#topOther + 1] = { vIdx = cand.vIdx, exitSec = eSec, exitDist = cand.d }
                            end
                        end
                    end
                end
                eData = { imm = imm, topOther = topOther }
                if (graph._scalarExitCount or 0) >= SCALAR_CACHE_MAX then
                    eCache = {}
                    graph._scalarExitCache = eCache
                    graph._scalarExitCount = 0
                end
                eCache[eKey] = eData
                graph._scalarExitCount = (graph._scalarExitCount or 0) + 1
            end
            _qExitN = 0
            local maxExitDist = walkSecDirect and ((walkSecDirect + 30) * speed) or nil
            local imm = eData.imm
            for i = 1, #imm do
                local ex = imm[i]
                if not maxExitDist or ex.exitDist < maxExitDist then
                    _qExitN = _qExitN + 1
                    _qExits[_qExitN] = ex
                end
            end
            local topOther = eData.topOther
            for i = 1, #topOther do
                local ex = topOther[i]
                if not maxExitDist or ex.exitDist < maxExitDist then
                    _qExitN = _qExitN + 1
                    _qExits[_qExitN] = ex
                end
            end
            exits = _qExits
            exitCount = _qExitN
        else
            exits = {}
            local otherExitFPs = nil
            local destIdxs = graph.nodesByInst[wTo.instanceID] or {}
            local unifiedExitActive = IsUnifiedChronoNavActive(wTo.instanceID)
            local topExitSet = nil
            if unifiedExitActive then
                local HUB_EXACT_RADIUS = 2800
                local maxExitPf = walkSecDirect and math.min(HUB_EXACT_RADIUS, (walkSecDirect + 30) * speed) or HUB_EXACT_RADIUS
                local pfTargets = {}
                local ranked = {}
                for i = 1, #destIdxs do
                    local vIdx = destIdxs[i]
                    local v = nodes[vIdx]
                    if v and not v.druidOnly and not v.eplTowerOriginOnly and not IsBlockedByTeldrassilCliff(v.pos, wTo) then
                        local dExit = DistYards(v.pos, wTo)
                        ranked[#ranked + 1] = { vIdx = vIdx, d = dExit }
                        if dExit <= maxExitPf then
                            pfTargets[#pfTargets + 1] = { id = vIdx, pos = v.pos }
                        end
                    end
                end
                table.sort(ranked, function(a, b) return a.d < b.d end)
                topExitSet = {}
                for i = 1, math.min(3, #ranked) do
                    topExitSet[ranked[i].vIdx] = true
                end
                if #pfTargets > 1 and CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource then
                    local bOpts = BuildMacroNavOpts(snapshot, wTo)
                    local bMaxY = isLiveSync and math.min(maxExitPf, 1800) or maxExitPf
                    if isLiveSync then bOpts.maxExpansions = 260 end
                    CR.ChronoNav.EstimateDistancesFromSource(wTo.instanceID, wTo, pfTargets, bMaxY, bOpts, TravelOracle._activeYieldFn)
                end
            end
            for i = 1, #destIdxs do
                local vIdx = destIdxs[i]
                local v = nodes[vIdx]
                if v and not v.druidOnly and not v.eplTowerOriginOnly and not IsBlockedByTeldrassilCliff(v.pos, wTo) then
                    local dExit = DistYards(v.pos, wTo)
                    if not walkSecDirect or (dExit / speed) < (walkSecDirect + 30) then
                        local capYards = (unifiedExitActive and not (topExitSet and topExitSet[vIdx])) and 2800 or 4500
                        local eSec = DirectWalkSeconds(v.pos, wTo, speed, snapshot, capYards, isLiveSync)
                        if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                            TravelOracle._activeYieldFn()
                        end
                        if eSec then
                            exits[#exits + 1] = {
                                vIdx = vIdx,
                                exitSec = eSec,
                                exitDist = dExit,
                            }
                        end
                    end
                end
            end
            if otherExitFPs then
                table.sort(otherExitFPs, function(a, b) return a.d < b.d end)
            end
            exitCount = #exits
        end

        if exitCount > 0 then
            if not collectCandidates then
                -- Factorized scalar entry cache keyed by PosKey(wFrom) on the cached TransitGraph
                local oCache = graph._scalarEntryCache
                if not oCache then oCache = {}; graph._scalarEntryCache = oCache; graph._scalarEntryCount = 0 end
                local oKey = PosKey(wFrom)
                local oData = oCache[oKey]
                if not oData then
                    local imm, other, disc = {}, nil, {}
                    local fromIdxs = graph.nodesByInst[wFrom.instanceID] or {}
                    if CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource and IsUnifiedChronoNavActive(wFrom.instanceID) then
                        local pfTargets = {}
                        for i = 1, #fromIdxs do
                            local u = nodes[fromIdxs[i]]
                            if u and not u.eplTowerDestOnly and not IsBlockedByTeldrassilCliff(wFrom, u.pos) then
                                local dEntry = DistYards(wFrom, u.pos)
                                if (wFrom.uiMapID and u.pos and u.pos.uiMapID == wFrom.uiMapID) or (u.kind ~= "fp" and dEntry <= 1200) then
                                    pfTargets[#pfTargets + 1] = { id = fromIdxs[i], pos = u.pos }
                                end
                            end
                        end
                        if #pfTargets > 1 then
                            local bOpts = BuildMacroNavOpts(snapshot, wFrom)
                            local bMaxY = isLiveSync and 1800 or 3200
                            if isLiveSync then bOpts.maxExpansions = 260 end
                            CR.ChronoNav.EstimateDistancesFromSource(wFrom.instanceID, wFrom, pfTargets, bMaxY, bOpts, TravelOracle._activeYieldFn)
                        end
                    end
                    for i = 1, #fromIdxs do
                        local uIdx = fromIdxs[i]
                        local u = nodes[uIdx]
                        if u and not u.eplTowerDestOnly and not IsBlockedByTeldrassilCliff(wFrom, u.pos) then
                            local dEntry = DistYards(wFrom, u.pos)
                            local isImmediateEntry = (wFrom.uiMapID and u.pos and u.pos.uiMapID == wFrom.uiMapID)
                                or (u.kind ~= "fp" and dEntry <= 1200)
                            if isImmediateEntry then
                                local eSec = (u.kind == "fp") and HubWalkSeconds(wFrom, u.pos, speed, snapshot, nil, isLiveSync, solverFastMetric) or DirectWalkSeconds(wFrom, u.pos, speed, snapshot, nil, isLiveSync, solverFastMetric)
                                if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                    TravelOracle._activeYieldFn()
                                end
                                if eSec then
                                    imm[#imm + 1] = {
                                        uIdx = uIdx,
                                        entryKind = "walk",
                                        entrySec = eSec,
                                        entryDist = dEntry,
                                        bonus = 0,
                                    }
                                end
                            elseif not IsBlockedByTimbermaw(wFrom, u.pos, snapshot) then
                                other = other or {}
                                other[#other + 1] = { uIdx = uIdx, pos = u.pos, d = dEntry, kind = u.kind }
                            end
                        end
                    end
                    local topOther = {}
                    if other then
                        local maxEntryAdv = graph.maxEntryAdv
                        table.sort(other, function(a, b) return a.d < b.d end)
                        for i = 1, math.min(4, #other) do
                            local cand = other[i]
                            local dominated = false
                            if maxEntryAdv and #imm > 0 then
                                local lbSec = AdmissibleWalkLowerBoundYards(wFrom, cand.pos, snapshot) / speed
                                local cRow = cand.uIdx * N
                                for j = 1, #imm do
                                    local ent = imm[j]
                                    local adv = maxEntryAdv[cRow + ent.uIdx]
                                    if adv ~= nil and adv < INF and lbSec >= (ent.entrySec + adv - 1e-6) then
                                        dominated = true
                                        break
                                    end
                                end
                            end
                            if not dominated then
                                local eSec = (cand.kind == "fp") and HubWalkSeconds(wFrom, cand.pos, speed, snapshot, 3200, isLiveSync, solverFastMetric) or DirectWalkSeconds(wFrom, cand.pos, speed, snapshot, 3200, isLiveSync, solverFastMetric)
                                if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                    TravelOracle._activeYieldFn()
                                end
                                if eSec then
                                    topOther[#topOther + 1] = {
                                        uIdx = cand.uIdx,
                                        entryKind = "walk",
                                        entrySec = eSec,
                                        entryDist = cand.d,
                                        bonus = 0,
                                    }
                                end
                            end
                        end
                    end
                    local hasKnownFpOnCont = false
                    for j = 1, #fromIdxs do
                        local destV = nodes[fromIdxs[j]]
                        if destV and destV.kind == "fp" and not destV.druidOnly and not destV.eplPvpTower then
                            hasKnownFpOnCont = true
                            break
                        end
                    end
                    if hasKnownFpOnCont then
                        local maxDiscoverYards = TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS * speed
                        local fpNodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction) or {}
                        for i = 1, #fpNodes do
                            if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                TravelOracle._activeYieldFn()
                            end
                            local fpNode = fpNodes[i]
                            if fpNode and not fpNode.druidOnly and not fpNode.eplPvpTower
                                and not net:IsFlightNodeKnown(fpNode, snapshot)
                                and not IsBlockedByTeldrassilCliff(wFrom, fpNode)
                            then
                                local dFp = DistYards(wFrom, fpNode)
                                if dFp <= maxDiscoverYards then
                                    local walkToOrig = HubWalkSeconds(wFrom, fpNode, speed, snapshot, maxDiscoverYards, isLiveSync)
                                    if walkToOrig and walkToOrig <= TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS then
                                        for j = 1, #fromIdxs do
                                            local destIdx = fromIdxs[j]
                                            local destV = nodes[destIdx]
                                            if destV and destV.kind == "fp" and not destV.druidOnly and not destV.eplPvpTower and destV.node.nodeID ~= fpNode.nodeID then
                                                local flySec = net:EstimateFlightDuration(fpNode, destV.node, snapshot)
                                                if flySec then
                                                    disc[#disc + 1] = {
                                                        uIdx = destIdx,
                                                        entryKind = "discover_fp",
                                                        entrySec = walkToOrig + flySec,
                                                        bonus = TravelOracle.DISCOVER_FP_PREFERENCE_BONUS,
                                                    }
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                    oData = { imm = imm, topOther = topOther, disc = disc }
                    if (graph._scalarEntryCount or 0) >= SCALAR_CACHE_MAX then
                        oCache = {}
                        graph._scalarEntryCache = oCache
                        graph._scalarEntryCount = 0
                    end
                    oCache[oKey] = oData
                    graph._scalarEntryCount = (graph._scalarEntryCount or 0) + 1
                end
                _qEntryN = 0
                local maxEntryDist = walkSecDirect and ((walkSecDirect + 90) * speed) or nil
                local imm = oData.imm
                for i = 1, #imm do
                    local ent = imm[i]
                    if not maxEntryDist or ent.entryDist < maxEntryDist then
                        _qEntryN = _qEntryN + 1
                        _qEntries[_qEntryN] = ent
                    end
                end
                local topOther = oData.topOther
                for i = 1, #topOther do
                    local ent = topOther[i]
                    if not maxEntryDist or ent.entryDist < maxEntryDist then
                        _qEntryN = _qEntryN + 1
                        _qEntries[_qEntryN] = ent
                    end
                end
                local disc = oData.disc
                for i = 1, #disc do
                    _qEntryN = _qEntryN + 1
                    _qEntries[_qEntryN] = disc[i]
                end

                local tpCache = graph._scalarTpCache
                if not tpCache then tpCache = {}; graph._scalarTpCache = tpCache; graph._scalarTpCount = 0 end
                for _, tp in ipairs(CollectAvailableTeleports(net, snapshot)) do
                    local wTp = net:ToWorldPos(tp.to)
                    local sameZoneTp = wTp and wFrom.instanceID == wTp.instanceID
                        and DistYards(wFrom, wTp) < 1200
                        and (
                            (wFrom.uiMapID and tp.to.uiMapID and wFrom.uiMapID == tp.to.uiMapID)
                            or wFrom.uiMapID == 1414
                            or wFrom.uiMapID == 1415
                            or wFrom.uiMapID == nil
                        )
                    if wTp and not sameZoneTp then
                        if wTp.instanceID == wTo.instanceID and not IsBlockedByTeldrassilCliff(wTp, wTo) then
                            local directOnward = DirectWalkSeconds(wTp, wTo, speed, snapshot)
                            if directOnward then
                                local totalSec = tp.castSeconds + directOnward
                                if not bestScalarEff or totalSec < bestScalarEff then
                                    bestScalarEff = totalSec
                                    bestScalarSec = totalSec
                                    bestScalarMode = tp.mode
                                end
                            end
                        end
                        local tpKey = tostring(tp.kind) .. ":" .. tostring(tp.spellID or tp.itemID or tp.name)
                            .. ":" .. tostring(tp.castSeconds or 0) .. ":" .. PosKey(wTp)
                        local tpEntries = tpCache[tpKey]
                        if not tpEntries then
                            tpEntries = {}
                            local tpIdxs = graph.nodesByInst[wTp.instanceID] or {}
                            local otherTpHubs = nil
                            for i = 1, #tpIdxs do
                                local uIdx = tpIdxs[i]
                                local u = nodes[uIdx]
                                if u and not u.eplTowerDestOnly and not IsBlockedByTeldrassilCliff(wTp, u.pos) then
                                    local dTp = DistYards(wTp, u.pos)
                                    local isImmediateTp = u.druidOnly
                                        or (wTp.uiMapID and u.pos and u.pos.uiMapID == wTp.uiMapID)
                                        or (dTp <= 1200)
                                    if isImmediateTp then
                                        local tpWalk = (u.kind == "fp") and HubWalkSeconds(wTp, u.pos, speed, snapshot, 2800) or DirectWalkSeconds(wTp, u.pos, speed, snapshot, 2800)
                                        if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                            TravelOracle._activeYieldFn()
                                        end
                                        if tpWalk then
                                            tpEntries[#tpEntries + 1] = {
                                                uIdx = uIdx,
                                                entryKind = tp.kind,
                                                entrySec = tp.castSeconds + tpWalk,
                                                teleport = tp,
                                                bonus = 0,
                                            }
                                        end
                                    elseif not IsBlockedByTimbermaw(wTp, u.pos, snapshot) then
                                        otherTpHubs = otherTpHubs or {}
                                        otherTpHubs[#otherTpHubs + 1] = { uIdx = uIdx, pos = u.pos, kind = u.kind, d = dTp }
                                    end
                                end
                            end
                            if otherTpHubs then
                                table.sort(otherTpHubs, function(a, b) return a.d < b.d end)
                                for i = 1, math.min(3, #otherTpHubs) do
                                    local cand = otherTpHubs[i]
                                    local tpWalk = (cand.kind == "fp") and HubWalkSeconds(wTp, cand.pos, speed, snapshot, 3200) or DirectWalkSeconds(wTp, cand.pos, speed, snapshot, 3200)
                                    if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                        TravelOracle._activeYieldFn()
                                    end
                                    if tpWalk then
                                        tpEntries[#tpEntries + 1] = {
                                            uIdx = cand.uIdx,
                                            entryKind = tp.kind,
                                            entrySec = tp.castSeconds + tpWalk,
                                            teleport = tp,
                                            bonus = 0,
                                        }
                                    end
                                end
                            end
                            if (graph._scalarTpCount or 0) >= SCALAR_CACHE_MAX then
                                tpCache = {}
                                graph._scalarTpCache = tpCache
                                graph._scalarTpCount = 0
                            end
                            tpCache[tpKey] = tpEntries
                            graph._scalarTpCount = (graph._scalarTpCount or 0) + 1
                        end
                        for i = 1, #tpEntries do
                            _qEntryN = _qEntryN + 1
                            _qEntries[_qEntryN] = tpEntries[i]
                        end
                    end
                end
                entries = _qEntries
                entryCount = _qEntryN
            else
                -- Full candidate collection path (PlanJourney) remains unchanged
                entries = {}
                local fromIdxs = graph.nodesByInst[wFrom.instanceID] or {}
                local unifiedEntryActive = IsUnifiedChronoNavActive(wFrom.instanceID)
                local topEntrySet = nil
                if unifiedEntryActive then
                    local HUB_EXACT_RADIUS = 2800
                    local maxEntryPf = walkSecDirect and math.min(HUB_EXACT_RADIUS, (walkSecDirect + 90) * speed) or HUB_EXACT_RADIUS
                    local pfTargets = {}
                    local ranked = {}
                    for i = 1, #fromIdxs do
                        local uIdx = fromIdxs[i]
                        local u = nodes[uIdx]
                        if u and not u.eplTowerDestOnly and not IsBlockedByTeldrassilCliff(wFrom, u.pos) then
                            local dEntry = DistYards(wFrom, u.pos)
                            ranked[#ranked + 1] = { uIdx = uIdx, d = dEntry }
                            if dEntry <= maxEntryPf then
                                pfTargets[#pfTargets + 1] = { id = uIdx, pos = u.pos }
                            end
                        end
                    end
                    table.sort(ranked, function(a, b) return a.d < b.d end)
                    topEntrySet = {}
                    for i = 1, math.min(3, #ranked) do
                        topEntrySet[ranked[i].uIdx] = true
                    end
                    if #pfTargets > 1 and CR.ChronoNav and CR.ChronoNav.EstimateDistancesFromSource then
                        local bOpts = BuildMacroNavOpts(snapshot, wFrom)
                        local bMaxY = isLiveSync and math.min(maxEntryPf, 1800) or maxEntryPf
                        if isLiveSync then bOpts.maxExpansions = 260 end
                        CR.ChronoNav.EstimateDistancesFromSource(wFrom.instanceID, wFrom, pfTargets, bMaxY, bOpts, TravelOracle._activeYieldFn)
                    end
                end
                for i = 1, #fromIdxs do
                    local uIdx = fromIdxs[i]
                    local u = nodes[uIdx]
                    if u and not u.eplTowerDestOnly and not IsBlockedByTeldrassilCliff(wFrom, u.pos) then
                        local dEntry = DistYards(wFrom, u.pos)
                        if not walkSecDirect or (dEntry / speed) < (walkSecDirect + 90) then
                            local capYards = (unifiedEntryActive and not (topEntrySet and topEntrySet[uIdx])) and 2800 or 4500
                            local eSec = (u.kind == "fp") and HubWalkSeconds(wFrom, u.pos, speed, snapshot, capYards, isLiveSync) or DirectWalkSeconds(wFrom, u.pos, speed, snapshot, capYards, isLiveSync)
                            if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                TravelOracle._activeYieldFn()
                            end
                            if eSec then
                                entries[#entries + 1] = {
                                    uIdx = uIdx,
                                    entryKind = "walk",
                                    entrySec = eSec,
                                    entryDist = dEntry,
                                    bonus = 0,
                                    bucketKey = "walk:" .. tostring(uIdx),
                                }
                            end
                        end
                    end
                end

                local hasKnownFpOnCont = false
                for j = 1, #fromIdxs do
                    local destV = nodes[fromIdxs[j]]
                    if destV and destV.kind == "fp" and not destV.druidOnly and not destV.eplPvpTower then
                        hasKnownFpOnCont = true
                        break
                    end
                end
                if hasKnownFpOnCont then
                    local maxDiscoverYards = TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS * speed
                    local fpNodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction) or {}
                    for i = 1, #fpNodes do
                        if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                            TravelOracle._activeYieldFn()
                        end
                        local fpNode = fpNodes[i]
                        if fpNode and not fpNode.druidOnly and not fpNode.eplPvpTower
                            and not net:IsFlightNodeKnown(fpNode, snapshot)
                            and not IsBlockedByTeldrassilCliff(wFrom, fpNode)
                        then
                            local dFp = DistYards(wFrom, fpNode)
                            if dFp <= maxDiscoverYards then
                                local walkToOrig = HubWalkSeconds(wFrom, fpNode, speed, snapshot, maxDiscoverYards, isLiveSync)
                                if walkToOrig and walkToOrig <= TravelOracle.MAX_DISCOVER_FP_WALK_SECONDS then
                                    for j = 1, #fromIdxs do
                                        local destIdx = fromIdxs[j]
                                        local destV = nodes[destIdx]
                                        if destV and destV.kind == "fp" and not destV.druidOnly and not destV.eplPvpTower and destV.node.nodeID ~= fpNode.nodeID then
                                            local flySec = net:EstimateFlightDuration(fpNode, destV.node, snapshot)
                                            if flySec then
                                                entries[#entries + 1] = {
                                                    uIdx = destIdx,
                                                    entryKind = "discover_fp",
                                                    entrySec = walkToOrig + flySec,
                                                    bonus = TravelOracle.DISCOVER_FP_PREFERENCE_BONUS,
                                                    discoverNode = fpNode,
                                                    destNode = destV.node,
                                                    walkToOrig = walkToOrig,
                                                    flySec = flySec,
                                                    bucketKey = "disc:" .. tostring(fpNode.nodeID),
                                                }
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                for _, tp in ipairs(CollectAvailableTeleports(net, snapshot)) do
                    local wTp = net:ToWorldPos(tp.to)
                    local sameZoneTp = wTp and wFrom.instanceID == wTp.instanceID
                        and DistYards(wFrom, wTp) < 1200
                        and (
                            (wFrom.uiMapID and tp.to.uiMapID and wFrom.uiMapID == tp.to.uiMapID)
                            or wFrom.uiMapID == 1414
                            or wFrom.uiMapID == 1415
                            or wFrom.uiMapID == nil
                        )
                    if wTp and not sameZoneTp then
                        if wTp.instanceID == wTo.instanceID and not IsBlockedByTeldrassilCliff(wTp, wTo) then
                            local directOnward = DirectWalkSeconds(wTp, wTo, speed, snapshot)
                            if directOnward then
                                local totalSec = tp.castSeconds + directOnward
                                if not bestScalarEff or totalSec < bestScalarEff then
                                    bestScalarEff = totalSec
                                    bestScalarSec = totalSec
                                    bestScalarMode = tp.mode
                                end
                                candidates[#candidates + 1] = {
                                    seconds = totalSec,
                                    effectiveSeconds = totalSec,
                                    mode = tp.mode,
                                    legs = {
                                        {
                                            kind = tp.kind,
                                            spellID = tp.spellID,
                                            itemID = tp.itemID,
                                            label = (tp.kind == "item_teleport" and "Use " or "Cast ") .. tostring(tp.name),
                                            from = wFrom,
                                            to = wTp,
                                            seconds = tp.castSeconds,
                                        },
                                        {
                                            kind = "walk",
                                            label = "Travel to waypoint",
                                            from = wTp,
                                            to = wTo,
                                            seconds = directOnward,
                                        },
                                    },
                                }
                            end
                        end
                        local tpIdxs = graph.nodesByInst[wTp.instanceID] or {}
                        for i = 1, #tpIdxs do
                            local uIdx = tpIdxs[i]
                            local u = nodes[uIdx]
                            if u and not IsBlockedByTeldrassilCliff(wTp, u.pos) then
                                local dTp = DistYards(wTp, u.pos)
                                local tpWalk = (u.kind == "fp") and HubWalkSeconds(wTp, u.pos, speed, snapshot, 2800) or DirectWalkSeconds(wTp, u.pos, speed, snapshot, 2800)
                                if TravelOracle._activeYieldFn and coroutine.running() ~= nil then
                                    TravelOracle._activeYieldFn()
                                end
                                if tpWalk then
                                    entries[#entries + 1] = {
                                        uIdx = uIdx,
                                        entryKind = tp.kind,
                                        entrySec = tp.castSeconds + tpWalk,
                                        tpWalkSec = tpWalk,
                                        tpWalkDist = dTp,
                                        wTp = wTp,
                                        teleport = tp,
                                        bonus = 0,
                                        bucketKey = tostring(tp.kind) .. ":" .. tostring(tp.spellID or tp.itemID or tp.name) .. ":" .. tostring(uIdx),
                                    }
                                end
                            end
                        end
                    end
                end
                entryCount = #entries
            end

            -- Evaluate (entry, exit) pairs against cached APSP matrix
            local bucketWinners = collectCandidates and {} or nil
            local bucketOrder = collectCandidates and {} or nil
            local committedWinners = (collectCandidates and committedTokenSet) and {} or nil
            local bestScalarHops = 999
            local hopsM = graph.hops

            for eIdx = 1, entryCount do
                local ent = entries[eIdx]
                local uIdx = ent.uIdx
                local uRow = uIdx * N
                local minPossible = ent.entrySec - ent.bonus
                if collectCandidates or not bestScalarEff or minPossible <= (bestScalarEff + 1e-6) then
                    for xIdx = 1, exitCount do
                        local ex = exits[xIdx]
                        local vIdx = ex.vIdx
                        if not (uIdx == vIdx and ent.entryKind == "walk")
                            and not (ent.entryKind == "discover_fp" and uIdx ~= vIdx and pathHasTaxiM[uRow + vIdx] and not pathTransportKindM[uRow + vIdx])
                        then
                            local midSec = distM[uRow + vIdx]
                            if midSec < INF then
                                local totalSec = ent.entrySec + midSec + ex.exitSec
                                local effSec = totalSec - ent.bonus
                                local pathHops = (uIdx ~= vIdx and hopsM and hopsM[uRow + vIdx] or 0) + ((ent.entryKind ~= "walk") and 1 or 0)
                                local firstEdge = (uIdx ~= vIdx) and firstEdgeM[uRow + vIdx] or nil
                                local tokMatch = committedWinners and MatchCommittedEdgeToken(graph, ent, firstEdge, committedTokenSet) or nil
                                if tokMatch and nodes[uIdx] and nodes[vIdx] and nodes[uIdx].pos and nodes[vIdx].pos
                                    and (wFrom.instanceID or 1) == (nodes[vIdx].pos.instanceID or 1)
                                    and DistYards(wFrom, nodes[vIdx].pos) <= 220
                                    and DistYards(wFrom, nodes[uIdx].pos) > 250
                                then
                                    tokMatch = nil
                                end
                                local needScalar = (not bestScalarEff) or effSec < (bestScalarEff - 1e-6)
                                    or (math.abs(effSec - bestScalarEff) <= 1e-6 and pathHops < bestScalarHops)
                                local bKey, prev, needBucket
                                if collectCandidates then
                                    bKey = ent.bucketKey
                                    prev = bucketWinners[bKey]
                                    needBucket = (not prev) or effSec < (prev.effSec - 1e-6)
                                        or (math.abs(effSec - prev.effSec) <= 1e-6 and pathHops < prev.hops)
                                end
                                local cPrev, needCommitted
                                if collectCandidates and tokMatch then
                                    cPrev = committedWinners[tokMatch]
                                    needCommitted = (not cPrev) or effSec < (cPrev.effSec - 1e-6)
                                        or (math.abs(effSec - cPrev.effSec) <= 1e-6 and pathHops < cPrev.hops)
                                end
                                if needScalar or needBucket or needCommitted then
                                    local hasTaxi = (uIdx ~= vIdx) and (pathHasTaxiM[uRow + vIdx] == true)
                                    local tKind = (uIdx ~= vIdx) and pathTransportKindM[uRow + vIdx] or nil
                                    local tpMode = ent.teleport and ent.teleport.mode or nil
                                    local m = ClassifyGraphPathMode(ent.entryKind, tpMode, hasTaxi, tKind)
                                    if needScalar then
                                        bestScalarEff = effSec
                                        bestScalarSec = totalSec
                                        bestScalarMode = m
                                        bestScalarHops = pathHops
                                    end
                                    if needBucket then
                                        if not prev then bucketOrder[#bucketOrder + 1] = bKey end
                                        bucketWinners[bKey] = {
                                            entry = ent,
                                            exit = ex,
                                            totalSec = totalSec,
                                            effSec = effSec,
                                            hops = pathHops,
                                            mode = m,
                                        }
                                    end
                                    if needCommitted then
                                        committedWinners[tokMatch] = {
                                            entry = ent,
                                            exit = ex,
                                            totalSec = totalSec,
                                            effSec = effSec,
                                            hops = pathHops,
                                            mode = m,
                                        }
                                    end
                                end
                            end
                        end
                    end
                end
            end

            if collectCandidates then
                for i = 1, #bucketOrder do
                    local win = bucketWinners[bucketOrder[i]]
                    local entCopy = {}
                    for k, v in pairs(win.entry) do entCopy[k] = v end
                    entCopy.totalSec = win.totalSec
                    entCopy.effSec = win.effSec
                    entCopy.mode = win.mode
                    candidates[#candidates + 1] = BuildCandidateFromPair(graph, wFrom, wTo, entCopy, win.exit)
                end
                if committedWinners then
                    for _, win in pairs(committedWinners) do
                        local entCopy = {}
                        for k, v in pairs(win.entry) do entCopy[k] = v end
                        entCopy.totalSec = win.totalSec
                        entCopy.effSec = win.effSec
                        entCopy.mode = win.mode
                        candidates[#candidates + 1] = BuildCandidateFromPair(graph, wFrom, wTo, entCopy, win.exit)
                    end
                end
            end
        end
    end

    if collectCandidates then
        local bestCand = candidates[1]
        for i = 2, #candidates do
            local ci = candidates[i]
            local ai = ci.effectiveSeconds or ci.seconds
            local bi = bestCand.effectiveSeconds or bestCand.seconds
            if ai < (bi - 1e-6) or (math.abs(ai - bi) <= 1e-6 and #(ci.legs or {}) < #(bestCand.legs or {})) then
                bestCand = ci
            end
        end
        return bestCand, candidates
    end
    if deferDirectWalk then
        local needWalk = (not bestScalarEff)
        if not needWalk then
            local lbWalkSec = AdmissibleWalkLowerBoundYards(wFrom, wTo, snapshot) / speed
            needWalk = (lbWalkSec < bestScalarEff - 1e-6)
        end
        if needWalk then
            local dwSec = DirectWalkSeconds(wFrom, wTo, speed, snapshot, nil, nil, solverFastMetric)
            if dwSec and (not bestScalarEff or dwSec < bestScalarEff - 1e-6) then
                bestScalarEff = dwSec
                bestScalarSec = dwSec
                bestScalarMode = "walk"
            end
        end
    end
    if not bestScalarSec then
        return nil, nil
    end
    return { seconds = bestScalarSec, effectiveSeconds = bestScalarEff, mode = bestScalarMode }, nil
end

local function PrimaryJourneyModality(cand)
    for _, lg in ipairs((cand and cand.legs) or {}) do
        if lg and lg.kind and lg.kind ~= "walk" and lg.kind ~= "discover_fp" then
            return lg.kind
        end
    end
    return (cand and cand.mode) or "walk"
end

local function FirstJourneyHubPos(cand)
    for _, lg in ipairs((cand and cand.legs) or {}) do
        if lg then
            if lg.kind == "taxi" and lg.originNode then
                return lg.originNode
            elseif lg.flightNode then
                return lg.flightNode
            elseif lg.kind ~= "walk" and lg.from then
                return lg.from
            end
        end
    end
    return nil
end

function TravelOracle:ComputeJourneySwitchingCost(committedCand, newCand, wFrom, committedMeta)
    if not committedCand or not newCand then
        return self.SWITCH_COST_TIER2_SEC or 90, 2
    end
    local commTokens = JourneyTransportTokens(committedCand)
    local newTokens = JourneyTransportTokens(newCand)
    if IsTokenSuffix(newTokens, commTokens) then
        return 0, 0
    end

    local cMod = PrimaryJourneyModality(committedCand)
    local nMod = PrimaryJourneyModality(newCand)
    local cOrigin = FirstJourneyHubPos(committedCand)
    local tier, baseEnergy
    if cMod == nMod and commTokens[1] ~= nil and commTokens[1] == newTokens[1] then
        tier = 1
        baseEnergy = self.SWITCH_COST_TIER1_SEC or 30
    elseif cMod == nMod then
        tier = 2
        baseEnergy = math.max(self.SWITCH_COST_TIER2_SEC or 90, (committedCand.seconds or 0) * (self.SWITCH_COST_TIER2_RATIO or 0.25))
    elseif nMod == "walk" then
        -- Walking directly to the destination does not pivot to another distant hub;
        -- only require a small stability margin once outside the committed hub's approach lock.
        tier = 1
        baseEnergy = self.SWITCH_COST_TO_WALK_SEC or 25
    else
        tier = 3
        baseEnergy = math.max(self.SWITCH_COST_TIER3_SEC or 210, (committedCand.seconds or 0) * (self.SWITCH_COST_TIER3_RATIO or 0.35))
    end

    local inertiaSec = 0
    if cOrigin and wFrom and (cOrigin.instanceID or 1) == (wFrom.instanceID or 1) then
        local dNow = DistYards(wFrom, cOrigin)
        if dNow <= (self.APPROACH_LOCK_RADIUS_YARDS or 150) then
            inertiaSec = self.APPROACH_LOCK_BONUS_SEC or 180
        elseif committedMeta and committedMeta.initialHubDist and committedMeta.initialHubDist >= 100 then
            local progress = math.max(0, math.min(1, 1 - (dNow / committedMeta.initialHubDist)))
            inertiaSec = (self.SWITCH_INERTIA_MAX_SEC or 60) * progress
        end
    end

    return baseEnergy + inertiaSec, tier
end

function TravelOracle:ProjectPointToHub(pos, snapshot)
    if not pos then return nil end
    local net = Net()
    if not net then return nil end
    local wPos = net:ToWorldPos(pos) or pos
    if not wPos then return nil end
    local graph = BuildTransitGraph(net, snapshot, SpeedFor(snapshot))
    local idxs = graph and graph.nodesByInst and graph.nodesByInst[wPos.instanceID]
    if not idxs then return nil end
    local speed = SpeedFor(snapshot)
    local bestHub, bestSec = nil, math.huge
    for i = 1, #idxs do
        local u = graph.nodes[idxs[i]]
        if u and not u.druidOnly and not IsBlockedByTeldrassilCliff(wPos, u.pos) then
            local lbSec = DistYards(wPos, u.pos) / speed
            if lbSec < bestSec then
                local wSec = DirectWalkSeconds(wPos, u.pos, speed, snapshot, 3200)
                if wSec and wSec < bestSec then
                    bestSec = wSec
                    bestHub = {
                        hubIdx = u.index,
                        hubId = u.id,
                        hubKind = u.kind,
                        name = u.name,
                        hubPos = u.pos,
                        walkSec = wSec,
                        instanceID = u.instanceID,
                        uiMapID = u.uiMapID,
                    }
                end
            end
        end
    end
    return bestHub
end

function TravelOracle:GetGeodesicHubs(fromPos, toPos, snapshot)
    if not fromPos or not toPos then return {} end
    local net = Net()
    if not net then return {} end
    local graph = BuildTransitGraph(net, snapshot, SpeedFor(snapshot))
    local plan = self:PlanJourney(fromPos, toPos, snapshot, { dryRun = true })
    if not plan or type(plan.legs) ~= "table" then return {} end

    local hubs = {}
    local seen = {}
    local function pushHub(id, kind, name, pos)
        if not id or seen[id] or not pos then return end
        seen[id] = true
        hubs[#hubs + 1] = {
            hubId = id,
            kind = kind,
            name = name or id,
            pos = pos,
            instanceID = pos.instanceID or 1,
            uiMapID = pos.uiMapID,
        }
    end

    for _, leg in ipairs(plan.legs) do
        if leg then
            if leg.kind == "taxi" then
                if leg.originNode and leg.originNode.nodeID ~= nil then
                    pushHub("fp:" .. tostring(leg.originNode.nodeID), "fp", leg.originNode.name, leg.originNode)
                end
                if leg.destNode and leg.destNode.nodeID ~= nil then
                    pushHub("fp:" .. tostring(leg.destNode.nodeID), "fp", leg.destNode.name, leg.destNode)
                end
            elseif (leg.kind == "boat" or leg.kind == "zeppelin" or leg.kind == "tram" or leg.kind == "portal") and leg.transportId then
                local fromRole = (leg.direction == "bw") and ":to" or ":from"
                local toRole = (leg.direction == "bw") and ":from" or ":to"
                if leg.from then
                    pushHub("tr:" .. tostring(leg.transportId) .. fromRole, "transport_end", leg.label, leg.from)
                end
                if leg.to then
                    pushHub("tr:" .. tostring(leg.transportId) .. toRole, "transport_end", leg.label, leg.to)
                end
            end
        end
    end
    return hubs
end

local function IsCommittedLegCompleted(committedCand, wFrom, bestPlan)
    if not committedCand or type(committedCand.legs) ~= "table" or not wFrom then
        return false
    end
    local leg = nil
    for _, lg in ipairs(committedCand.legs) do
        if lg and lg.kind and lg.kind ~= "walk" and lg.kind ~= "discover_fp" then
            leg = lg
            break
        end
    end
    if not leg then
        return false
    end
    local orig = leg.originNode or leg.from
    local dest = leg.destNode or leg.to
    if dest and (dest.instanceID or 1) == (wFrom.instanceID or 1) then
        local dDest = DistYards(wFrom, dest)
        if dDest <= 220 then
            return true
        end
        if orig and (orig.instanceID or 1) == (wFrom.instanceID or 1)
            and bestPlan and bestPlan.mode == "walk"
            and (bestPlan.seconds or math.huge) < (committedCand.seconds or 0)
        then
            if dDest + 50 < DistYards(wFrom, orig) then
                return true
            end
        end
    end
    return false
end

function TravelOracle:SetActiveTaxiMapOrigin(nodeID, pos)
    if type(nodeID) ~= "number" or nodeID <= 0 then
        self:ClearActiveTaxiMapOrigin()
        return
    end
    local net = Net()
    local wPos = (pos and net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    self._activeTaxiOriginNodeID = nodeID
    self._activeTaxiOriginPos = wPos
end

function TravelOracle:ClearActiveTaxiMapOrigin()
    self._activeTaxiOriginNodeID = nil
    self._activeTaxiOriginPos = nil
end

function TravelOracle:OnTransitEnded(playerPos)
    self._lockedItinerary = nil
    self:ClearActiveTaxiMapOrigin()
    local cj = self._committedJourney
    if not cj or type(cj.tokens) ~= "table" or #cj.tokens == 0 then
        self._committedJourney = nil
        return
    end
    local tok = cj.tokens[1]
    if type(tok) == "string" and (
        tok:sub(1, 5) == "taxi:"
        or tok:sub(1, 5) == "boat:"
        or tok:sub(1, 9) == "zeppelin:"
        or tok:sub(1, 5) == "tram:"
    ) then
        table.remove(cj.tokens, 1)
        if #cj.tokens == 0 then
            self._committedJourney = nil
        end
    end
end

local function IsHearthWalkShortcutValid(oracle, wFrom, wBind, wTo, onward, snapshot)
    if (wFrom.instanceID or 1) ~= (wTo.instanceID or 1) then
        return true
    end
    if onward and onward.mode ~= "walk" then
        return true
    end
    if IsBlockedByTimbermaw(wFrom, wTo, snapshot)
        or IsBlockedByTeldrassilCliff(wFrom, wTo)
        or IsBlockedByHinterlandsWall(wFrom, wTo)
    then
        return true
    end
    local directDist = DistYards(wFrom, wTo)
    local sameMap = (wFrom.uiMapID ~= nil and wTo.uiMapID ~= nil and wFrom.uiMapID == wTo.uiMapID)
    if sameMap and directDist < (oracle.HEARTH_MIN_DIST_YARDS or 500) then
        return false
    end
    if (wBind.instanceID or 1) == (wTo.instanceID or 1) then
        local bindToDestDist = DistYards(wBind, wTo)
        if bindToDestDist >= directDist then
            local bindGeo = oracle:LookupGeodesicWalkYards(wBind, wTo)
            if type(bindGeo) ~= "number" or bindGeo <= 0 then
                return false
            end
        end
    end
    return true
end

function TravelOracle:PlanJourney(fromPos, toPos, snapshot, opts)
    if not fromPos or not toPos then
        return { seconds = 300, mode = "unknown", legs = {} }
    end
    local dryRun = type(opts) == "table" and opts.dryRun == true
    local net = Net()
    local speed = SpeedFor(snapshot)
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos

    -- Ghosts cannot fly, use portals/boats, or cast Hearthstone; always walk on ground.
    if IsDeadOrGhost(snapshot) and wFrom and wTo and (wFrom.instanceID or 1) == (wTo.instanceID or 1) then
        local d = DistYards(wFrom, wTo)
        local sec = (d < math.huge) and math.max(1, d / math.max(1, speed)) or 1
        return {
            seconds = sec,
            effectiveSeconds = sec,
            mode = "walk",
            _altChecked = true,
            legs = {
                {
                    kind = "walk",
                    label = "Run to destination",
                    from = wFrom,
                    to = wTo,
                    seconds = sec,
                },
            },
        }
    end

    -- On Retail, consult LibAPRNavigation-1.0 (portals, Dreamwalk, teleports, toys) with Blizzard transit-hint fallback.
    if not dryRun and snapshot and snapshot.flavor == "retail"
        and CR.Navigation and CR.Navigation.RetailNavBridge and CR.Navigation.RetailNavBridge.PlanJourney
    then
        local transitHint = opts and opts.blizzardTransitHint or nil
        local sameInst = (wFrom and wTo and (wFrom.instanceID or 1) == (wTo.instanceID or 1))
        local longDist = sameInst and (DistYards(wFrom, wTo) > (CR.Navigation.RetailNavBridge.LONG_QUERY_YARDS or 1200))
        local diffMapWithHint = (transitHint ~= nil) and (fromPos.uiMapID ~= toPos.uiMapID)
        if toPos.isTransitWaypoint == true or not sameInst or diffMapWithHint or longDist then
            local rj = CR.Navigation.RetailNavBridge:PlanJourney(fromPos, toPos, snapshot, transitHint)
            if rj and type(rj.legs) == "table" and #rj.legs > 0 then
                if rj.alternativeJourney == nil and sameInst and rj.mode ~= "walk" then
                    rj.alternativeJourney = SelectAlternativeJourney({}, rj, wFrom, wTo, speed, snapshot)
                end
                rj._altChecked = true
                return rj
            end
        end
    end

    -- Preserve locked taxi itinerary while airborne so routes do not thrash mid-flight
    local targetKey = PosKey(toPos)
    if snapshot and snapshot.onTaxi then
        if self._lockedItinerary and self._lockedItinerary.targetKey == targetKey then
            return self._lockedItinerary.plan
        end
        if CR.activeJourney and type(CR.activeJourney.legs) == "table" then
            for _, lg in ipairs(CR.activeJourney.legs) do
                if lg and lg.kind == "taxi" then
                    if not dryRun then
                        self._lockedItinerary = { targetKey = targetKey, plan = CR.activeJourney }
                    end
                    return CR.activeJourney
                end
            end
        end
    end

    local activeTaxiOrigID = (opts and opts.taxiMapOriginNodeID)
        or (snapshot and snapshot.taxiMapOriginNodeID)
    if not activeTaxiOrigID and self._activeTaxiOriginNodeID then
        local origPos = self._activeTaxiOriginPos
        local maxOrigDist = self.TAXI_INTENT_MAX_ORIGIN_DIST_YARDS or 85
        if origPos and (origPos.instanceID or 1) == (wFrom.instanceID or 1) and DistYards(wFrom, origPos) <= maxOrigDist then
            activeTaxiOrigID = self._activeTaxiOriginNodeID
        else
            self._activeTaxiOriginNodeID = nil
            self._activeTaxiOriginPos = nil
        end
    end
    if snapshot and snapshot.onTaxi then
        activeTaxiOrigID = nil
    end

    if not (snapshot and snapshot.onTaxi) and self._committedJourney and self._committedJourney.lastFromPos then
        local lfp = self._committedJourney.lastFromPos
        if (lfp.instanceID or 1) ~= (wFrom.instanceID or 1) or DistYards(wFrom, lfp) >= 1500 then
            local keepLongArc = false
            if self._committedJourney.targetKey == targetKey and type(self._committedJourney.tokens) == "table" then
                for _, tok in ipairs(self._committedJourney.tokens) do
                    if type(tok) == "string" and (
                        tok:sub(1, 6) == "spell:"
                        or tok:sub(1, 14) == "item_teleport:"
                        or tok:sub(1, 5) == "boat:"
                        or tok:sub(1, 9) == "zeppelin:"
                        or tok:sub(1, 5) == "tram:"
                        or tok:sub(1, 7) == "portal:"
                        or tok:sub(1, 5) == "taxi:"
                    ) then
                        keepLongArc = true
                        break
                    end
                end
            end
            if not keepLongArc then
                self._committedJourney = nil
            end
        end
    end

    local committedTokenSet = nil
    if not (snapshot and snapshot.onTaxi)
        and self._committedJourney
        and self._committedJourney.targetKey == targetKey
        and type(self._committedJourney.tokens) == "table"
        and #self._committedJourney.tokens > 0
    then
        committedTokenSet = {}
        for _, tok in ipairs(self._committedJourney.tokens) do
            committedTokenSet[tok] = true
        end
    end

    local bestNonHearth, candidates = SolveTransitQuery(wFrom, wTo, snapshot, speed, true, committedTokenSet)
    candidates = candidates or {}

    local inTransitSub = net and net.IsTransitSubInstance and net:IsTransitSubInstance(wFrom.instanceID, wFrom.uiMapID)

    -- Strategic Hearthstone / Astral Recall (chaining into APSP multi-modal graph onward)
    local hearthFallbackCand = nil
    if snapshot and snapshot.hearthReady and not inTransitSub then
        local bindPos = snapshot.hearthBindPos
        if not bindPos and snapshot.hearthBindMapID and wTo.uiMapID and snapshot.hearthBindMapID == wTo.uiMapID then
            bindPos = { uiMapID = snapshot.hearthBindMapID, instanceID = wTo.instanceID, x = wTo.x, y = wTo.y }
        end
        if bindPos then
            local wBind = net and net:ToWorldPos(bindPos) or bindPos
            local distFromBind = (wFrom.instanceID == wBind.instanceID) and DistYards(wFrom, wBind) or math.huge
            if distFromBind >= self.HEARTH_MIN_DIST_YARDS then
                local hearthOffSnap = {}
                for k, v in pairs(snapshot) do hearthOffSnap[k] = v end
                hearthOffSnap.hearthReady = false
                local onward = SolveTransitQuery(wBind, wTo, hearthOffSnap, speed, true, nil)
                local bindToDestDist = (wBind.instanceID == wTo.instanceID) and DistYards(wBind, wTo) or math.huge
                if (onward or bindToDestDist < 120) and IsHearthWalkShortcutValid(self, wFrom, wBind, wTo, onward, snapshot) then
                    local hsSec = 10 + (onward and onward.seconds or (bindToDestDist / speed))
                    local minSavings = (snapshot.flavor == "retail")
                        and self.HEARTH_MIN_SAVINGS_RETAIL_SEC
                        or self.HEARTH_MIN_SAVINGS_SEC
                    local savedSec = bestNonHearth and (bestNonHearth.seconds - hsSec) or 600
                    local savedRounded = math.floor(math.max(0, savedSec) + 0.5)
                    local bindName = tostring(snapshot.hearthBindLocation or "Inn")
                    local saveTag
                    if savedRounded >= 60 then
                        saveTag = string.format("saves ~%dm", math.floor(savedRounded / 60 + 0.5))
                    elseif savedSec >= 0 then
                        saveTag = string.format("saves ~%ds", savedRounded)
                    else
                        saveTag = string.format("+%ds slower", math.floor((-savedSec) + 0.5))
                    end
                    local verb = (snapshot.hearthSourceKind == "spell") and "Cast Astral Recall" or "Use Hearthstone"
                    local legs = {
                        {
                            kind = "hearth",
                            itemID = snapshot.hearthSourceKind ~= "spell" and (snapshot.hearthSourceID or 6948) or nil,
                            spellID = snapshot.hearthSourceKind == "spell" and (snapshot.hearthSourceID or 556) or nil,
                            label = string.format("%s (%s — %s)", verb, bindName, saveTag),
                            savedSeconds = savedRounded,
                            from = wFrom,
                            to = wBind,
                            seconds = 10,
                        },
                    }
                    if onward and onward.legs then AppendLegs(legs, onward.legs) end
                    local hsCand = {
                        seconds = hsSec,
                        effectiveSeconds = hsSec,
                        mode = "hearth",
                        savedSeconds = savedRounded,
                        legs = legs,
                    }
                    if not bestNonHearth or savedSec >= minSavings then
                        candidates[#candidates + 1] = hsCand
                    else
                        hearthFallbackCand = hsCand
                    end
                end
            end
        end
    end

    local bestPlan = candidates[1]
    for i = 2, #candidates do
        local ci = candidates[i]
        local ai = ci.effectiveSeconds or ci.seconds
        local bi = bestPlan.effectiveSeconds or bestPlan.seconds
        if ai < (bi - 1e-6) or (math.abs(ai - bi) <= 1e-6 and #(ci.legs or {}) < #(bestPlan.legs or {})) then
            bestPlan = ci
        end
    end

    if bestPlan and not activeTaxiOrigID and not (snapshot and snapshot.onTaxi)
        and self._committedJourney
        and self._committedJourney.targetKey == targetKey
        and type(self._committedJourney.tokens) == "table"
        and #self._committedJourney.tokens > 0
    then
        local committedCand = nil
        for _, cand in ipairs(candidates) do
            local candTokens = JourneyTransportTokens(cand)
            if IsTokenSuffix(candTokens, self._committedJourney.tokens) then
                if not committedCand or cand.seconds < committedCand.seconds then
                    committedCand = cand
                end
            end
        end
        if committedCand and bestPlan ~= committedCand and not IsCommittedLegCompleted(committedCand, wFrom, bestPlan) then
            local switchForNewHearth = (bestPlan.mode == "hearth" and committedCand.mode ~= "hearth")
            local nearAltFlightMaster = false
            local bLeg1 = bestPlan.legs and bestPlan.legs[1]
            local cLeg1 = committedCand.legs and committedCand.legs[1]
            local bOrigin = bLeg1 and ((bLeg1.kind == "taxi" and bLeg1.originNode) or bLeg1.flightNode)
            local cOrigin = cLeg1 and ((cLeg1.kind == "taxi" and cLeg1.originNode) or cLeg1.flightNode)
            if bOrigin and cOrigin and bOrigin.nodeID ~= cOrigin.nodeID then
                local dBestOrig = DistYards(wFrom, bOrigin)
                local dCommOrig = DistYards(wFrom, cOrigin)
                if (dBestOrig <= 180 and dCommOrig >= 450 and bestPlan.seconds < committedCand.seconds)
                    or (bOrigin.uiMapID and wFrom.uiMapID and bOrigin.uiMapID == wFrom.uiMapID
                        and cOrigin.uiMapID ~= wFrom.uiMapID
                        and dBestOrig <= 900 and dCommOrig >= 1500
                        and (bestPlan.seconds + 30) < committedCand.seconds)
                then
                    nearAltFlightMaster = true
                end
            end
            local gainSec = committedCand.seconds - bestPlan.seconds
            local activationEnergy = self:ComputeJourneySwitchingCost(committedCand, bestPlan, wFrom, self._committedJourney)
            if not switchForNewHearth and not nearAltFlightMaster and gainSec < activationEnergy then
                bestPlan = committedCand
            end
        end
    end

    if activeTaxiOrigID and #candidates > 0 then
        local taxiCand = nil
        local taxiLegIdx = nil
        for _, cand in ipairs(candidates) do
            local legs = cand and cand.legs
            if type(legs) == "table" then
                local firstNonWalkIdx, firstNonWalk = nil, nil
                local leadWalkSec = 0
                for li, lg in ipairs(legs) do
                    if lg.kind == "walk" then
                        leadWalkSec = leadWalkSec + (lg.seconds or 0)
                    else
                        firstNonWalkIdx = li
                        firstNonWalk = lg
                        break
                    end
                end
                if firstNonWalk and firstNonWalk.kind == "taxi"
                    and firstNonWalk.originNode and firstNonWalk.originNode.nodeID == activeTaxiOrigID
                    and leadWalkSec <= 15
                then
                    if not taxiCand or cand.seconds < taxiCand.seconds then
                        taxiCand = cand
                        taxiLegIdx = firstNonWalkIdx
                    end
                end
            end
        end

        if taxiCand then
            local walkSecDirect = nil
            for _, cand in ipairs(candidates) do
                if cand and cand.mode == "walk" then
                    walkSecDirect = cand.seconds
                    break
                end
            end
            if not walkSecDirect and (wFrom.instanceID or 1) == (wTo.instanceID or 1) and not IsBlockedByTeldrassilCliff(wFrom, wTo) then
                walkSecDirect = DirectWalkSeconds(wFrom, wTo, speed, snapshot)
            end

            local lastTaxiIdx = taxiLegIdx
            for li = taxiLegIdx + 1, #taxiCand.legs do
                if taxiCand.legs[li] and taxiCand.legs[li].kind == "taxi" then
                    lastTaxiIdx = li
                end
            end
            local exitWalkSec = 0
            for li = lastTaxiIdx + 1, #taxiCand.legs do
                local lg = taxiCand.legs[li]
                if lg and lg.kind == "walk" then
                    exitWalkSec = exitWalkSec + (lg.seconds or 0)
                end
            end

            local makesSense = false
            if not walkSecDirect then
                makesSense = true
            elseif walkSecDirect > (self.TAXI_INTENT_MIN_WALK_SEC or 60)
                and exitWalkSec < (walkSecDirect - (self.TAXI_INTENT_MIN_WALK_SAVINGS_SEC or 30))
                and exitWalkSec < (walkSecDirect * (self.TAXI_INTENT_MAX_EXIT_RATIO or 0.85))
                and taxiCand.seconds <= (walkSecDirect + math.min(self.TAXI_INTENT_MAX_EXTRA_SEC or 45, walkSecDirect * (self.TAXI_INTENT_MAX_EXTRA_RATIO or 0.15)))
            then
                if bestPlan and bestPlan.mode ~= "walk" and bestPlan ~= taxiCand then
                    makesSense = taxiCand.seconds <= ((bestPlan.seconds or math.huge) + (self.TAXI_INTENT_MAX_EXTRA_SEC or 45))
                else
                    makesSense = true
                end
            end

            if makesSense then
                local newLegs = {}
                local strippedSec = 0
                for li = 1, taxiLegIdx - 1 do
                    strippedSec = strippedSec + (taxiCand.legs[li].seconds or 0)
                end
                for li = taxiLegIdx, #taxiCand.legs do
                    newLegs[#newLegs + 1] = taxiCand.legs[li]
                end
                local newSec = math.max(1, (taxiCand.seconds or 0) - strippedSec)
                bestPlan = {
                    seconds = newSec,
                    effectiveSeconds = newSec,
                    mode = taxiCand.mode or "taxi",
                    taxiIntentPromoted = true,
                    legs = newLegs,
                }
            end
        end
    end

    if not bestPlan then
        bestPlan = {
            seconds = 1200,
            mode = "walk",
            legs = {
                { kind = "walk", label = "Travel to destination", from = wFrom, to = wTo, seconds = 1200 },
            },
        }
    end

    bestPlan.alternativeJourney = SelectAlternativeJourney(
        candidates, bestPlan, wFrom, wTo, speed, snapshot,
        hearthFallbackCand and { hearthFallbackCand } or nil
    )
    bestPlan._altChecked = true

    if not dryRun then
        if snapshot and snapshot.onTaxi then
            self._lockedItinerary = { targetKey = targetKey, plan = bestPlan }
        else
            self._lockedItinerary = nil
            local bestTokens = JourneyTransportTokens(bestPlan)
            if #bestTokens > 0 then
                local sameSuffix = self._committedJourney
                    and self._committedJourney.targetKey == targetKey
                    and IsTokenSuffix(bestTokens, self._committedJourney.tokens)
                local initDist = sameSuffix and self._committedJourney.initialHubDist or nil
                if not initDist then
                    for _, lg in ipairs(bestPlan.legs or {}) do
                        if lg then
                            local originP = (lg.kind == "taxi" and lg.originNode) or lg.flightNode or (lg.kind ~= "walk" and lg.from)
                            if originP and (originP.instanceID or 1) == (wFrom.instanceID or 1) then
                                initDist = DistYards(wFrom, originP)
                                break
                            end
                        end
                    end
                end
                self._committedJourney = {
                    targetKey = targetKey,
                    instanceID = wFrom.instanceID,
                    tokens = bestTokens,
                    initialHubDist = initDist,
                    lastFromPos = { x = wFrom.x, y = wFrom.y, instanceID = wFrom.instanceID, uiMapID = wFrom.uiMapID },
                }
            else
                self._committedJourney = nil
            end
        end
    end

    return bestPlan
end

local function BuildNoHearthBaseKey(fromPos, toPos, snapshot, speed, net, tpItemKey)
    local spKey = tostring(math.floor(speed * 10 + 0.5))
    local revKey = tostring((net and net._graphRevision) or 0)
    local tmKey = (snapshot and snapshot.reputations and (snapshot.reputations[576] or 0) < 0) and "1" or "0"
    local waterTok = (snapshot and snapshot.canWaterWalk) and "W"
        or ((snapshot and snapshot.hasAquaticForm) and ("A" .. tostring(math.floor(((snapshot.waterSwimFactor or 1.58) * 10) + 0.5))) or "N")
    local deadKey = IsDeadOrGhost(snapshot) and "1" or "0"
    local capFb = (snapshot and snapshot.allowCapitalFlightFallback == true) and "1" or "0"
    local isDruid = (snapshot and snapshot.classFile == "DRUID" and (snapshot.level or 1) >= 10) and "1" or "0"
    local uTok = (CR.Config and CR.Config.IsUnifiedNavMetricEnabled and CR.Config:IsUnifiedNavMetricEnabled()) and "U1" or "U0"
    local psTok = PathSafetyStyleBucket(snapshot, fromPos, toPos)
    local geoRevKey = tostring(TravelOracle._geoWalkRev or 0)
    return GridPosKey(fromPos) .. "->" .. GridPosKey(toPos)
        .. ":" .. tostring(snapshot and snapshot.faction)
        .. ":" .. tostring(snapshot and (snapshot.raceFile or snapshot.race))
        .. ":" .. tostring(snapshot and snapshot.classFile)
        .. ":" .. isDruid .. ":" .. capFb .. ":" .. deadKey .. ":" .. waterTok .. ":" .. tmKey
        .. ":" .. uTok .. ":" .. psTok
        .. ":" .. (tpItemKey or "") .. ":" .. spKey .. ":" .. revKey .. ":" .. geoRevKey
end

local function LookupOrSolveNoHearth(oracle, wFrom, wTo, snapshot, speed, net, tpItemKey)
    if oracle._flightNetwork ~= nil then
        local r = SolveTransitQuery(wFrom, wTo, snapshot, speed, false, nil)
        return r and r.seconds or nil, r and r.mode or nil, (r ~= nil)
    end
    local cache = oracle._nonHearthCache
    if not cache then
        cache = {}
        oracle._nonHearthCache = cache
        oracle._nonHearthCount = 0
    end
    local nhKey = BuildNoHearthBaseKey(wFrom, wTo, snapshot, speed, net, tpItemKey)
    local hit = cache[nhKey]
    if hit then
        return hit.seconds, hit.mode, hit.found
    end
    local r = SolveTransitQuery(wFrom, wTo, snapshot, speed, false, nil)
    local entry = {
        seconds = r and r.seconds or nil,
        mode = r and r.mode or nil,
        found = (r ~= nil),
    }
    if (oracle._nonHearthCount or 0) >= 2048 then
        cache = {}
        oracle._nonHearthCache = cache
        oracle._nonHearthCount = 0
    end
    cache[nhKey] = entry
    oracle._nonHearthCount = (oracle._nonHearthCount or 0) + 1
    return entry.seconds, entry.mode, entry.found
end

function TravelOracle:EstimateJourneySeconds(fromPos, toPos, snapshot, tpItemKeyPre)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local net = Net()
    local speed = SpeedFor(snapshot)
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos

    if snapshot and snapshot.onTaxi and self._lockedItinerary and self._lockedItinerary.targetKey == PosKey(toPos) then
        local lockedPlan = self._lockedItinerary.plan
        if lockedPlan then
            return lockedPlan.seconds, lockedPlan.mode
        end
    end

    local tpItemKey = tpItemKeyPre or BuildTpItemKey(snapshot)
    local bestSec, bestMode = LookupOrSolveNoHearth(self, wFrom, wTo, snapshot, speed, net, tpItemKey)
    local bestNonHearthSec = bestSec

    local inTransitSub = net and net.IsTransitSubInstance and net:IsTransitSubInstance(wFrom.instanceID, wFrom.uiMapID)
    if snapshot and snapshot.hearthReady and not inTransitSub then
        local bindPos = snapshot.hearthBindPos
        if not bindPos and snapshot.hearthBindMapID and wTo.uiMapID and snapshot.hearthBindMapID == wTo.uiMapID then
            bindPos = { uiMapID = snapshot.hearthBindMapID, instanceID = wTo.instanceID, x = wTo.x, y = wTo.y }
        end
        if bindPos then
            local wBind = net and net:ToWorldPos(bindPos) or bindPos
            local distFromBind = (wFrom.instanceID == wBind.instanceID) and DistYards(wFrom, wBind) or math.huge
            if distFromBind >= self.HEARTH_MIN_DIST_YARDS then
                local minSavings = (snapshot.flavor == "retail")
                    and self.HEARTH_MIN_SAVINGS_RETAIL_SEC
                    or self.HEARTH_MIN_SAVINGS_SEC
                if not bestNonHearthSec or 10 <= (bestNonHearthSec - minSavings) then
                    local onwSec, onwMode, onwFound = LookupOrSolveNoHearth(self, wBind, wTo, snapshot, speed, net, tpItemKey)
                    local onward = onwFound and { seconds = onwSec, mode = onwMode } or nil
                    local bindToDestDist = (wBind.instanceID == wTo.instanceID) and DistYards(wBind, wTo) or math.huge
                    if (onward or bindToDestDist < 120) and IsHearthWalkShortcutValid(self, wFrom, wBind, wTo, onward, snapshot) then
                        local hsSec = 10 + (onward and onward.seconds or (bindToDestDist / speed))
                        local savedSec = bestNonHearthSec and (bestNonHearthSec - hsSec) or 600
                        if not bestNonHearthSec or savedSec >= minSavings then
                            if not bestNonHearthSec or hsSec < bestNonHearthSec then
                                bestSec = hsSec
                                bestMode = "hearth"
                            end
                        end
                    end
                end
            end
        end
    end

    if not bestSec then
        return 1200, "walk"
    end
    return bestSec, bestMode
end

function TravelOracle:EstimateTravelSeconds(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local net = Net()
    local spBucket = math.floor(SpeedFor(snapshot) * 10 + 0.5)
    local rev = (net and net._graphRevision) or 0
    local hsReady = (snapshot and snapshot.hearthReady == true) or false
    local bNoH = self._batchEstNoHearth
    if bNoH and self._flightNetwork == nil and not (snapshot and snapshot._walkOnly == true)
        and rev == self._batchGraphRev and spBucket == self._batchEstSpBucket
        and snapshot and snapshot.knownFlightNodes == self._batchKnownRef
        and (snapshot.faction or "Alliance") == self._batchFaction
        and (snapshot.classFile or nil) == self._batchEstClass
    then
        local hsOk = (not hsReady)
            or ((((snapshot.hearthBindPos and GridPosKey(snapshot.hearthBindPos)) or tostring(snapshot.hearthBindMapID or "")) == self._batchEstBindKey)
                and tostring(snapshot.hearthSourceKind or "") == self._batchEstHsSrc)
        if hsOk then
            local tbl = hsReady and self._batchEstHearth or bNoH
            local fk = GridPosKey(fromPos)
            local tk = GridPosKey(toPos)
            local row = tbl[fk]
            local hit = row and row[tk]
            if hit then
                return hit.seconds, hit.mode
            end
            local sec, mode = self:EstimateJourneySeconds(fromPos, toPos, snapshot, self._batchEstTpKey)
            if not row then row = {}; tbl[fk] = row end
            row[tk] = { seconds = sec, mode = mode }
            return sec, mode
        end
    end
    local hsBindKey = (hsReady and snapshot.hearthBindPos)
        and GridPosKey(snapshot.hearthBindPos)
        or tostring(hsReady and snapshot.hearthBindMapID or "")
    local hsSrc = hsReady and tostring(snapshot.hearthSourceKind or "") or ""
    local tpItemKey = BuildTpItemKey(snapshot)
    local key = GridPosKey(fromPos) .. "->" .. GridPosKey(toPos) .. ":" .. tostring(snapshot and snapshot.hearthReady)
        .. ":" .. hsBindKey .. ":" .. hsSrc .. ":" .. tostring(snapshot and snapshot.classFile) .. ":" .. tpItemKey
        .. ":" .. tostring(spBucket) .. ":" .. tostring(rev) .. (snapshot and snapshot._walkOnly == true and ":W1" or "")
    self._estimateCache = self._estimateCache or {}
    self._estimateCachePrev = self._estimateCachePrev or {}
    local cached = self._estimateCache[key]
    if not cached then
        cached = self._estimateCachePrev[key]
        if cached then
            self._estimateCache[key] = cached
            self._estimateCacheCount = (self._estimateCacheCount or 0) + 1
        end
    end
    if cached then
        if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("oracle.estCacheHit") end
        return cached.seconds, cached.mode
    end
    if CR.Profiler and CR.Profiler.IncCounter then CR.Profiler:IncCounter("oracle.estCacheMiss") end
    local sec, mode = self:EstimateJourneySeconds(fromPos, toPos, snapshot, tpItemKey)
    self._estimateCacheCount = (self._estimateCacheCount or 0) + 1
    if self._estimateCacheCount > (self.MAX_ESTIMATE_CACHE or 2048) then
        self._estimateCachePrev = self._estimateCache
        self._estimateCache = {}
        self._estimateCacheCount = 1
    end
    self._estimateCache[key] = { seconds = sec, mode = mode }
    return sec, mode
end

--- Selects which leg of a multi-leg journey the player should execute right now.
function TravelOracle:GetActiveLeg(journey, playerPos, snapshot)
    local legs = journey and journey.legs
    if type(legs) ~= "table" or #legs == 0 then
        return nil, 1
    end
    local idx = 1
    local leg = legs[1]
    if snapshot and snapshot.onTaxi then
        for i, cand in ipairs(legs) do
            if cand.kind == "taxi" then
                return cand, i
            end
        end
    end
    if leg and leg.isBlizzardTransit == true then
        return leg, idx
    end
    local activeOrig = (snapshot and snapshot.taxiMapOriginNodeID) or self._activeTaxiOriginNodeID
    if activeOrig and #legs > 1 and legs[1].kind == "walk" and legs[2] and legs[2].kind == "taxi"
        and legs[2].originNode and legs[2].originNode.nodeID == activeOrig
    then
        idx = 2
        leg = legs[2]
    elseif #legs > 1 and (leg.kind == "walk" or leg.kind == "discover_fp") and leg.to and playerPos then
        local d = DistYards(playerPos, leg.to)
        if d <= 15 and legs[2] then
            idx = 2
            leg = legs[2]
        end
    end
    if not (snapshot and snapshot.onTaxi) and leg.kind == "taxi" and leg.from and playerPos then
        local dOrig = DistYards(playerPos, leg.from)
        local atActiveTaxi = activeOrig and leg.originNode and leg.originNode.nodeID == activeOrig
            and dOrig <= (self.TAXI_INTENT_MAX_ORIGIN_DIST_YARDS or 85)
        if dOrig > 25 and not atActiveTaxi then
            return {
                kind = "walk",
                label = "Go to Flight Master: " .. tostring((leg.originNode and leg.originNode.name) or "Flight Master"),
                from = playerPos,
                to = leg.from,
                flightNode = leg.originNode,
            }, 0
        end
    end
    return leg, idx
end

--- Checks whether the player has moved next to (or much closer to) a different Flight Master than the committed walk leg targets.
function TravelOracle:ShouldReplanJourney(journey, activeLegIdx, playerPos, snapshot)
    if not journey or not journey.legs or #journey.legs < 2 or not playerPos or (snapshot and snapshot.onTaxi) then
        return false
    end
    local idx = activeLegIdx or 1
    local leg = journey.legs[idx]
    local nextLeg = journey.legs[idx + 1]
    if not leg or (leg.kind ~= "walk" and leg.kind ~= "discover_fp") or not leg.to then
        return false
    end
    if not (leg.flightNode ~= nil or (nextLeg and nextLeg.kind == "taxi")) then
        return false
    end

    local net = Net()
    if not net then return false end
    local wFrom = net:ToWorldPos(playerPos) or playerPos
    if not wFrom or not wFrom.x or not wFrom.y then return false end

    local dCur = DistYards(wFrom, leg.to)
    if dCur <= 80 then
        return false
    end

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local speed = SpeedFor(snapshot)
    local curNodeID = leg.flightNode and leg.flightNode.nodeID or (nextLeg and nextLeg.originNode and nextLeg.originNode.nodeID)
    local nodes = GetFlightNodesForContinent(net, wFrom.instanceID, faction) or {}
    local foundCloser = false
    for i = 1, #nodes do
        local alt = nodes[i]
        if alt and alt.nodeID ~= curNodeID and not alt.druidOnly
            and not (alt.eplPvpTower and not alt.eplTowerOrigin)
        then
            local known = net:IsFlightNodeKnown(alt, snapshot)
            local dAlt = DistYards(wFrom, alt)
            local discoverable = (not alt.eplPvpTower) and (not known) and ((dAlt / speed) <= self.MAX_DISCOVER_FP_WALK_SECONDS)
            if (known or discoverable) and (dAlt <= 250 or (dAlt + 350 < dCur)) then
                foundCloser = true
                break
            end
        end
    end
    if not foundCloser then
        local destPos = journey.legs[#journey.legs] and journey.legs[#journey.legs].to
        local wOrigFrom = leg.from and (net:ToWorldPos(leg.from) or leg.from) or nil
        local wDest = destPos and (net:ToWorldPos(destPos) or destPos) or nil
        local movedAwayFromFP = false
        if wOrigFrom and (wOrigFrom.instanceID or 1) == (wFrom.instanceID or 1) and dCur > (DistYards(wOrigFrom, leg.to) + 180) then
            movedAwayFromFP = true
        elseif self._committedJourney and self._committedJourney.initialHubDist and dCur > (self._committedJourney.initialHubDist + 180) then
            movedAwayFromFP = true
        elseif dCur >= 400 and wOrigFrom and wDest
            and (wOrigFrom.instanceID or 1) == (wFrom.instanceID or 1)
            and (wDest.instanceID or 1) == (wFrom.instanceID or 1)
            and (DistYards(wFrom, wDest) + 180) < DistYards(wOrigFrom, wDest)
        then
            movedAwayFromFP = true
        end
        if not movedAwayFromFP then
            return false
        end
    end

    local destPos = journey.legs[#journey.legs] and journey.legs[#journey.legs].to
    if not destPos then return false end
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("TravelOracle:ShouldReplanJourney")
    local probeSnap = snapshot
    if type(snapshot) == "table" and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true then
        probeSnap = {}
        for k, v in pairs(snapshot) do
            probeSnap[k] = v
        end
        probeSnap._liveUiFast = true
    end
    local probe = self:PlanJourney(playerPos, destPos, probeSnap, { dryRun = true })
    if prof and t0 then
        prof:End("TravelOracle:ShouldReplanJourney", t0, m0)
    end
    if not probe then return false end

    local curToks = JourneyTransportTokens(journey)
    local probeToks = JourneyTransportTokens(probe)
    if #curToks ~= #probeToks then
        return true
    end
    for i = 1, #curToks do
        if curToks[i] ~= probeToks[i] then
            return true
        end
    end
    return false
end

--- Returns a curved aerial/sea transit arc between origin and destination for flight, boat, zeppelin, or teleport legs.
function TravelOracle:GetTransportArcPolyline(fromPos, toPos, kind)
    local net = Net()
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos
    if not wFrom or not wTo then return {} end

    local instFrom = wFrom.instanceID or 1
    local instTo = wTo.instanceID or 1
    if instFrom ~= instTo then
        return {
            { x = wFrom.x or 0, y = wFrom.y or 0, instanceID = instFrom, uiMapID = wFrom.uiMapID },
            { x = wTo.x or 0, y = wTo.y or 0, instanceID = instTo, uiMapID = wTo.uiMapID },
        }
    end

    local ax, ay = wFrom.x or 0, wFrom.y or 0
    local bx, by = wTo.x or 0, wTo.y or 0
    local dx, dy = bx - ax, by - ay
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = 10
    local bow = (dist >= 50) and math.min(180, dist * 0.10) or 0
    -- Perpendicular unit normal (-dy/dist, dx/dist) gives a gentle overhead flight/shipping arc
    local nx = (dist > 0) and (-dy / dist) or 0
    local ny = (dist > 0) and (dx / dist) or 0
    local cx = (ax + bx) * 0.5 + nx * bow
    local cy = (ay + by) * 0.5 + ny * bow

    local points = {}
    for i = 0, steps do
        local t = i / steps
        local omt = 1 - t
        points[#points + 1] = {
            x = (omt * omt * ax) + (2 * omt * t * cx) + (t * t * bx),
            y = (omt * omt * ay) + (2 * omt * t * cy) + (t * t * by),
            uiMapID = t < 0.5 and wFrom.uiMapID or wTo.uiMapID,
            instanceID = instFrom,
        }
    end
    return points
end

--- Returns real flight spline points + true when available, otherwise falls back to a smooth transport arc + false.
function TravelOracle:GetFlightPathPolyline(fromPos, toPos, activeLeg, snapshot)
    local net = Net()
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local originNode = activeLeg and activeLeg.originNode or nil
    local destNode = activeLeg and activeLeg.destNode or nil
    if net and activeLeg and type(activeLeg.hops) == "table" and #activeLeg.hops >= 1 and net.GetFlightPolylineForHops then
        local hopInst = (originNode and originNode.instanceID) or (fromPos and fromPos.instanceID) or 1
        local hPts, hReal = net:GetFlightPolylineForHops(activeLeg.hops, hopInst)
        if type(hPts) == "table" and #hPts >= 2 then
            return hPts, hReal == true
        end
    end
    if net and net.FindNearestFlightNode then
        if not originNode and fromPos then
            originNode = net:FindNearestFlightNode(fromPos, faction, 160)
        end
        if not destNode and toPos then
            destNode = net:FindNearestFlightNode(toPos, faction, 160)
        end
    end
    if net and net.GetFlightPolyline and originNode and destNode then
        local pts, isReal = net:GetFlightPolyline(originNode, destNode, snapshot)
        if isReal and type(pts) == "table" and #pts >= 2 then
            return pts, true
        end
    end
    return self:GetTransportArcPolyline(fromPos, toPos, "taxi"), false
end

--- Returns real recorded boat spline points + true when available for the current continent, else curved arc + false.
function TravelOracle:GetBoatPathPolyline(fromPos, toPos, activeLeg)
    local net = Net()
    local trID = activeLeg and (activeLeg.transportId or (activeLeg.transport and activeLeg.transport.id)) or nil
    local dir = (activeLeg and activeLeg.direction == "bw") and "bw" or "fw"
    local wFrom = fromPos and ((net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos) or nil
    local curInst = (wFrom and wFrom.instanceID) or (fromPos and fromPos.instanceID) or nil
    if net and trID and net.GetBoatPolyline then
        local pts, isReal = net:GetBoatPolyline(trID, dir, curInst)
        if isReal and type(pts) == "table" and #pts >= 2 then
            return pts, true
        end
    end
    return self:GetTransportArcPolyline(fromPos, toPos, (activeLeg and activeLeg.kind) or "boat"), false
end

--- Bends a straight polyline around the nearer tangent side of any intersected hostile hub.
function TravelOracle:BendPolylineAroundHostileHubs(wFrom, wTo, faction, isGhost)
    if isGhost == true or not wFrom or not wTo then return nil end
    if faction ~= "Alliance" and faction ~= "Horde" then return nil end
    local net = Net()
    if not net or type(net.GetHostileHubs) ~= "function" then return nil end
    local inst = wFrom.instanceID or 1
    if (wTo.instanceID or inst) ~= inst then return nil end
    local hubs = net:GetHostileHubs(faction, inst)
    if type(hubs) ~= "table" or #hubs == 0 then return nil end

    local ax, ay = wFrom.x or 0, wFrom.y or 0
    local bx, by = wTo.x or 0, wTo.y or 0
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len <= 1e-3 then return nil end
    local lenSq = dx * dx + dy * dy

    local hitHub = nil
    local hitT = math.huge
    for _, hub in ipairs(hubs) do
        local r = hub.radius or 145
        local rInsideSq = (r + 15) * (r + 15)
        local dFromSq = (ax - hub.x) ^ 2 + (ay - hub.y) ^ 2
        local dToSq = (bx - hub.x) ^ 2 + (by - hub.y) ^ 2
        if dFromSq > rInsideSq and dToSq > rInsideSq then
            local t = ((hub.x - ax) * dx + (hub.y - ay) * dy) / lenSq
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local cx, cy = ax + t * dx, ay + t * dy
            local distSq = (hub.x - cx) ^ 2 + (hub.y - cy) ^ 2
            if distSq < (r * r) and t < hitT then
                hitT = t
                hitHub = hub
            end
        end
    end
    if not hitHub then return nil end

    local ux, uy = dx / len, dy / len
    local perpX, perpY = -uy, ux
    local sideDot = (hitHub.x - ax) * perpX + (hitHub.y - ay) * perpY
    local sign = (sideDot > 0) and -1 or 1
    local ox, oy = perpX * sign, perpY * sign
    local r = hitHub.radius or 145
    local clearance = r + 50
    local span = r * 0.65

    local waypoints = {
        { x = ax, y = ay, uiMapID = wFrom.uiMapID, mapX = wFrom.mapX, mapY = wFrom.mapY, instanceID = inst },
        { x = hitHub.x - ux * span + ox * clearance, y = hitHub.y - uy * span + oy * clearance, uiMapID = wFrom.uiMapID or wTo.uiMapID, instanceID = inst },
        { x = hitHub.x + ux * span + ox * clearance, y = hitHub.y + uy * span + oy * clearance, uiMapID = wTo.uiMapID or wFrom.uiMapID, instanceID = inst },
        { x = bx, y = by, uiMapID = wTo.uiMapID, mapX = wTo.mapX, mapY = wTo.mapY, instanceID = inst },
    }

    local out = {}
    for seg = 1, #waypoints - 1 do
        local p1, p2 = waypoints[seg], waypoints[seg + 1]
        local steps = 3
        local startStep = (seg == 1) and 0 or 1
        for i = startStep, steps do
            local t = i / steps
            out[#out + 1] = {
                x = p1.x + (p2.x - p1.x) * t,
                y = p1.y + (p2.y - p1.y) * t,
                mapX = (i == 0 and seg == 1) and p1.mapX or ((i == steps and seg == #waypoints - 1) and p2.mapX or nil),
                mapY = (i == 0 and seg == 1) and p1.mapY or ((i == steps and seg == #waypoints - 1) and p2.mapY or nil),
                uiMapID = t < 0.5 and p1.uiMapID or p2.uiMapID,
                instanceID = inst,
            }
        end
    end
    return out
end

--- Returns a smooth polyline of points { x, y, instanceID, uiMapID, mapX, mapY } for MapLines & Arrow lookahead.
function TravelOracle:GetGroundPolyline(fromPos, toPos, snapshot)
    local net = Net()
    local wFrom = net and net:ToWorldPos(fromPos) or fromPos
    local wTo = net and net:ToWorldPos(toPos) or toPos
    if not wFrom or not wTo then return {} end

    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    if tp and tp.GetReusablePath then
        local reusable = tp:GetReusablePath(wFrom, wTo, snapshot)
        if type(reusable) == "table" and #reusable >= 2 then
            return reusable
        end
    end

    local isGhost = snapshot and (snapshot.isGhost == true or snapshot.isDeadOrGhost == true)
    local faction = snapshot and snapshot.faction
    local bent = self:BendPolylineAroundHostileHubs(wFrom, wTo, faction, isGhost)
    if type(bent) == "table" and #bent >= 2 then
        return bent
    end
    local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
    if geoGraph and geoGraph.QueryPath and not isGhost and not IsUnifiedChronoNavActive((wFrom and wFrom.instanceID) or 1) then
        local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
        local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
        local prePath = geoGraph:QueryPath(wFrom, wTo, { timbermawBlocked = tmBlocked, minYards = 140 })
        if type(prePath) == "table" and #prePath >= 2 then
            return prePath
        end
    end

    -- Smooth fallback curve; live smart road/terrain paths arrive via TerrainPathfinder when available.
    local ax, ay = wFrom.x or 0, wFrom.y or 0
    local bx, by = wTo.x or 0, wTo.y or 0
    local dx, dy = bx - ax, by - ay
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = dist > 200 and 8 or 4
    local sameMap = wFrom.uiMapID and wTo.uiMapID and wFrom.uiMapID == wTo.uiMapID and wFrom.mapX and wTo.mapX and wFrom.mapY and wTo.mapY
    local points = {}
    for i = 0, steps do
        local t = i / steps
        local px = ax + dx * t
        local py = ay + dy * t
        local mx = sameMap and (wFrom.mapX + (wTo.mapX - wFrom.mapX) * t) or nil
        local my = sameMap and (wFrom.mapY + (wTo.mapY - wFrom.mapY) * t) or nil
        points[#points + 1] = {
            x = px,
            y = py,
            mapX = mx,
            mapY = my,
            uiMapID = t < 0.5 and wFrom.uiMapID or wTo.uiMapID,
            instanceID = wFrom.instanceID or 1,
        }
    end
    return points
end
