-- Asynchronous LibAPRNavigation-1.0 terrain A* wrapper (road-following, cliff/water/mob-density avoidance).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TerrainPathfinder = {}
CR.Navigation.TerrainPathfinder = TerrainPathfinder

TerrainPathfinder.BUDGET_MS = 2.5
TerrainPathfinder.OFF_PATH_YARDS = 45
TerrainPathfinder.OFF_PATH_REPLAN_COOLDOWN = 1.2
TerrainPathfinder.OFF_PATH_MIN_MOVE_YARDS = 18
TerrainPathfinder.START_BUCKET_YARDS = 16
TerrainPathfinder.BRANCH_START_BUCKET_YARDS = 32
TerrainPathfinder.CACHE_MAX = 96
TerrainPathfinder.CHECK_INTERVAL = 0.35
TerrainPathfinder.BRANCH_BUDGET_MS = 1.5
TerrainPathfinder.SYNC_FIRST_SLICE_MS = 2.5
TerrainPathfinder.ELEVATION_THRESHOLD_YARDS = 8
TerrainPathfinder.ELEVATION_MAX_DIST_YARDS = 600
TerrainPathfinder.branchQueue = {}
TerrainPathfinder.activeBranchJob = nil

local pathCache = {}
local cacheOrder = {}
local mobOverrideCache = {}
local mobOverrideOrder = {}
local MOB_OVERRIDE_CACHE_MAX = 64

local function IsPlayerOnTaxi(snapshot)
    return ((_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (snapshot and snapshot.onTaxi == true)) == true
end

local function ResolveWaterOptions(snapshot, isGhost)
    local waterWalking = (isGhost == true) or (snapshot and snapshot.canWaterWalk == true) or false
    local swimFactor = (not waterWalking and snapshot and type(snapshot.waterSwimFactor) == "number" and snapshot.waterSwimFactor >= 1)
        and snapshot.waterSwimFactor or nil
    local waterTag = waterWalking and ":ww" or (swimFactor and string.format(":sw%.2f", swimFactor) or "")
    return waterWalking, swimFactor, waterTag
end

local function BuildPathCacheKey(bx, by, destKey)
    return string.format("%d:%d:%s", bx, by, destKey)
end

local ClockMs = CR.ClockMs

local function GetPreferredEngineName()
    local cfg = CR.Config
    local mode = cfg and cfg.Get and cfg:Get("navEngine") or "chrononav"
    if mode == "apr" then
        return "apr"
    end
    return "chrononav"
end

local function GetAPREngine()
    if not _G.LibStub then return nil end
    local ok, lib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
    if not ok or type(lib) ~= "table" then return nil end
    local eng = (lib == CR._internalNavLib and CR._internalForeverNav) or lib.ForeverNavigation
    if type(eng) == "table" and type(eng.Route) == "function" and type(eng.HasMap) == "function" then
        return eng
    end
    return nil
end

local function GetChronoNavEngine()
    local eng = CR.ChronoNav or _G.ChronoNav
    if type(eng) == "table" and type(eng.Route) == "function" and type(eng.HasMap) == "function" then
        return eng
    end
    return nil
end

local function GetEngine(instanceID)
    if GetPreferredEngineName() == "chrononav" then
        local cn = GetChronoNavEngine()
        if cn then
            if type(instanceID) ~= "number" then
                return cn, "chrononav"
            end
            local ok, has = pcall(cn.HasMap, instanceID)
            if ok and has == true then
                return cn, "chrononav"
            end
        end
    end
    local apr = GetAPREngine()
    if apr then
        return apr, "apr"
    end
    return nil, "none"
end

function TerrainPathfinder:GetActiveEngineName(instanceID)
    local _, name = GetEngine(instanceID)
    return name
end

function TerrainPathfinder:IsAvailable(instanceID)
    local eng = GetEngine(instanceID)
    if not eng or type(instanceID) ~= "number" then return false end
    local ok, has = pcall(eng.HasMap, instanceID)
    return ok and has == true
end

function TerrainPathfinder:GetStatusInfo(instanceID)
    local hasLib = false
    if _G.LibStub then
        local ok, lib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
        hasLib = ok and type(lib) == "table"
    end
    local eng, activeName = GetEngine(instanceID)
    local hasMap = eng and type(instanceID) == "number" and self:IsAvailable(instanceID) or false
    return {
        libLoaded = hasLib,
        chronoNavLoaded = GetChronoNavEngine() ~= nil,
        preferredEngine = GetPreferredEngineName(),
        activeEngine = activeName,
        engineLoaded = eng ~= nil,
        hasMap = hasMap,
        activeVertices = self.activePath and #self.activePath or 0,
        activeDestKey = self.activeDestKey,
        jobRunning = self.activeJob ~= nil,
        lastState = self.lastRouteState,
        lastReason = self.lastRouteReason,
        lastApproach = self.lastUsedApproach == true,
    }
end

function TerrainPathfinder:DistanceToPolyline(pos, polyline)
    if not pos or type(polyline) ~= "table" or #polyline == 0 then
        return math.huge
    end
    local inst = pos.instanceID or 1
    local px, py = pos.x or 0, pos.y or 0
    if #polyline == 1 then
        local a = polyline[1]
        if (a.instanceID or 1) ~= inst then return math.huge end
        return math.sqrt((px - (a.x or 0)) ^ 2 + (py - (a.y or 0)) ^ 2)
    end
    local bestSq = math.huge
    for i = 1, #polyline - 1 do
        local a, b = polyline[i], polyline[i + 1]
        if a and b and (a.instanceID or 1) == inst and (b.instanceID or 1) == inst then
            local ax, ay = a.x or 0, a.y or 0
            local bx, by = b.x or 0, b.y or 0
            local dx, dy = bx - ax, by - ay
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and (((px - ax) * dx + (py - ay) * dy) / len2) or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local cx, cy = ax + t * dx, ay + t * dy
            local ox, oy = px - cx, py - cy
            local d2 = ox * ox + oy * oy
            if d2 < bestSq then bestSq = d2 end
        end
    end
    if bestSq == math.huge then return math.huge end
    return math.sqrt(bestSq)
end

function TerrainPathfinder:ComputePolylineLength(polyline)
    if type(polyline) ~= "table" or #polyline < 2 then
        return 0
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local total = 0
    local prevW = nil
    for i = 1, #polyline do
        local pt = polyline[i]
        local w = (pt and pt._isWorld == true and pt) or (net and net.ToWorldPos and net:ToWorldPos(pt)) or pt
        if w and type(w.x) == "number" and type(w.y) == "number" then
            if prevW and (w.instanceID or 1) == (prevW.instanceID or 1) then
                total = total + math.sqrt((w.x - prevW.x) ^ 2 + (w.y - prevW.y) ^ 2)
            end
            prevW = w
        end
    end
    return total
end

local function Dist2D(a, b)
    if not a or not b then return math.huge end
    return math.sqrt(((a.x or 0) - (b.x or 0)) ^ 2 + ((a.y or 0) - (b.y or 0)) ^ 2)
end

function TerrainPathfinder:NormalizePath(rawPath, instanceID, fromPos, toPos)
    if type(rawPath) ~= "table" or #rawPath == 0 then return {} end
    local inst = instanceID or (fromPos and fromPos.instanceID) or 1
    local out = {}
    local function pushPt(x, y, z)
        if type(x) ~= "number" or type(y) ~= "number" then return end
        local prev = out[#out]
        if prev and (((x - prev.x) ^ 2 + (y - prev.y) ^ 2) < 2.25) then
            return
        end
        -- Omit mapX/mapY so MapLines always projects accurately via GetMapRect across zone borders
        out[#out + 1] = {
            x = x,
            y = y,
            z = z,
            instanceID = inst,
        }
    end

    if fromPos and type(fromPos.x) == "number" and type(fromPos.y) == "number" then
        local first = rawPath[1]
        if not first or Dist2D(fromPos, first) > 2 then
            pushPt(fromPos.x, fromPos.y, fromPos.z)
        end
    end

    for _, pt in ipairs(rawPath) do
        if type(pt) == "table" and type(pt.x) == "number" and type(pt.y) == "number" then
            pushPt(pt.x, pt.y, pt.z)
        end
    end

    if toPos and type(toPos.x) == "number" and type(toPos.y) == "number" then
        local last = out[#out]
        if not last or Dist2D(last, toPos) > 2 then
            pushPt(toPos.x, toPos.y, toPos.z)
        end
    end

    return out
end

local function CachePut(key, path)
    if pathCache[key] then
        pathCache[key] = path
        return
    end
    pathCache[key] = path
    cacheOrder[#cacheOrder + 1] = key
    while #cacheOrder > TerrainPathfinder.CACHE_MAX do
        local old = table.remove(cacheOrder, 1)
        pathCache[old] = nil
    end
end

function TerrainPathfinder:ClearCache()
    pathCache = {}
    cacheOrder = {}
    mobOverrideCache = {}
    mobOverrideOrder = {}
    self._lastBranchAreas = nil
    self._lastBranchFrom = nil
    self._lastBranchOnReady = nil
    self._lastBranchReplanAt = nil
end

local function CountTableEntries(t)
    if type(t) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function TerrainPathfinder:GetEngineMemoryStats()
    local eng, activeName = GetEngine()
    local data = eng and eng.Data
    if not data then
        return nil
    end
    if activeName == "chrononav" and type(data.GetStats) == "function" then
        local s = data.GetStats()
        if type(s) == "table" then
            return {
                engine = "chrononav",
                regions = s.cachedHierarchies or 0,
                zones = s.cachedTiles or 0,
                spawns = 0,
                graphs = s.cachedCorridors or 0,
                details = s.maxCachedTiles or 0,
                grids = s.maxCachedCorridors or 0,
            }
        end
        return nil
    end
    if type(data.State) ~= "function" then
        return nil
    end
    local out = { engine = "apr", regions = 0, zones = 0, spawns = 0, graphs = 0, details = 0, grids = 0 }
    for _, inst in ipairs({ 0, 1, 2991 }) do
        local st = data.State(inst)
        if type(st) == "table" then
            out.regions = out.regions + CountTableEntries(st.regions)
            out.zones = out.zones + CountTableEntries(st.zones)
            out.spawns = out.spawns + CountTableEntries(st.spawns)
            out.graphs = out.graphs + CountTableEntries(st.graphs)
            out.details = out.details + CountTableEntries(st.details)
            out.grids = out.grids + CountTableEntries(st.grids)
        end
    end
    return out
end

function TerrainPathfinder:GetCacheStats()
    local engStats = self:GetEngineMemoryStats()
    return {
        paths = #cacheOrder,
        heights = self._heightOrder and #self._heightOrder or 0,
        mobOverrides = #mobOverrideOrder,
        branchQueue = self.branchQueue and #self.branchQueue or 0,
        engine = engStats,
    }
end

function TerrainPathfinder:TrimIdleEngineCaches(threshold)
    if self.activeJob or self.activeBranchJob then return false end
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then return false end
    local eng, activeName = GetEngine()
    local data = eng and eng.Data
    if not data then return false end
    if activeName == "chrononav" then
        local lim = threshold or 24
        local s = type(data.GetStats) == "function" and data.GetStats() or nil
        if s and ((s.cachedTiles or 0) > lim or (s.cachedCorridors or 0) > 256) and type(eng.ClearCache) == "function" then
            eng.ClearCache()
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("terrain.engineTrimCount")
            end
            return true
        end
        return false
    end
    if type(data.State) ~= "function" then return false end
    local lim = threshold or 96
    local trimmed = false
    for _, inst in ipairs({ 0, 1, 2991 }) do
        local st = data.State(inst)
        if type(st) == "table" then
            local zCnt = CountTableEntries(st.zones)
            local sCnt = CountTableEntries(st.spawns)
            if (zCnt + sCnt) > lim then
                st.zones = {}
                st.spawns = {}
                st.regions = {}
                trimmed = true
            end
        end
    end
    if trimmed and CR.Profiler and CR.Profiler.IncCounter then
        CR.Profiler:IncCounter("terrain.engineTrimCount")
    end
    return trimmed
end

local function ClearArrowAwaitingSmartPath()
    local arr = CR.Navigation and CR.Navigation.Arrow
    if arr and arr.target and arr.target.awaitingSmartPath then
        arr.target.awaitingSmartPath = false
        if arr.RefreshNow then
            arr:RefreshNow()
        end
    end
    local td = CR.UI and CR.UI.TrackerDock
    if td and type(td.SetSmartCalculatingState) == "function" then
        td:SetSmartCalculatingState(false, 0)
    end
end

function TerrainPathfinder:IsCalculating()
    return self.activeJob ~= nil
end

function TerrainPathfinder:GetCalculatingProgress()
    local job = self.activeJob
    if not job then return nil end
    local now = (_G.GetTime and _G.GetTime()) or 0
    local elapsed = math.max(0, now - (job.startedAt or now))
    local steps = job.steps or 0
    local p = 1 - math.exp(-0.18 * steps - 0.55 * elapsed)
    return math.max(0.08, math.min(0.94, p))
end

function TerrainPathfinder:Cancel()
    self.activeJob = nil
    self.activeDestKey = nil
    self.activePath = nil
    self.activeTo = nil
    self.activeStyle = nil
    self.activeOpts = nil
    self.activeOnReady = nil
    self._pendingCombatRetry = nil
    self.lastRequestedTo = nil
    self.lastRequestedOpts = nil
    self.lastRequestedOnReady = nil
    self.lastAttemptFrom = nil
    self._failedDestKey = nil
    self._failedAt = nil
    self._failedFrom = nil
    self._failedCount = nil
    self._lastOffPathDestKey = nil
    self._lastOffPathAt = nil
    self._lastOffPathFrom = nil
    self._offPathStreak = nil
    self.branchQueue = {}
    self.activeBranchJob = nil
    self._lastBranchAreas = nil
    self._lastBranchFrom = nil
    self._lastBranchOnReady = nil
    self._lastBranchReplanAt = nil
    if self.ClearOverlayState then
        self:ClearOverlayState()
    end
    ClearArrowAwaitingSmartPath()
end

function TerrainPathfinder:ClearOverlayState()
    self.activeOverlayTo = nil
    self.activeOverlayFrom = nil
    self.activeOverlayPath = nil
    self.activeOverlayOnReady = nil
    self.activeOverlayDestKey = nil
    self._lastOverlayOffPathAt = nil
    self._lastOverlayOffPathFrom = nil
    self._overlayFailedCount = nil
    self._overlayFailedAt = nil
    self._overlayFailedFrom = nil
    if type(self.branchQueue) == "table" and #self.branchQueue > 0 then
        local kept = {}
        for i = 1, #self.branchQueue do
            local it = self.branchQueue[i]
            if it and not it.isOverlay then
                kept[#kept + 1] = it
            end
        end
        self.branchQueue = kept
    end
    if self.activeBranchJob and self.activeBranchJob.isOverlay then
        self.activeBranchJob = nil
    end
end

local function IsGhostSnapshot(snapshot)
    return type(snapshot) == "table" and (snapshot.isGhost == true or snapshot.isDeadOrGhost == true)
end

local function ResolveIndoorsFlag(pos)
    if pos and type(pos.indoors) == "boolean" then
        return pos.indoors
    end
    if _G.IsIndoors then
        return _G.IsIndoors() == true
    end
    return nil
end

TerrainPathfinder._trackedZ = nil

function TerrainPathfinder:ResetTrackedPlayerZ()
    self._trackedZ = nil
end

function TerrainPathfinder:UpdateTrackedPlayerZ(pos, opts)
    if not pos then return nil end
    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (_G.IsFlying and _G.IsFlying() == true) then
        self._trackedZ = nil
        return nil
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    if not wPos or type(wPos.x) ~= "number" or type(wPos.y) ~= "number" then
        return nil
    end
    local inst = wPos.instanceID or 1
    local engine = GetEngine(inst)
    if not engine or type(engine.Height) ~= "function" then
        return nil
    end
    local cachedOnly = not (opts and opts.allowDecode == true)
    if cachedOnly and type(engine.WorldToTile) == "function" and type(engine.IsTileCached) == "function" then
        local tx, ty = engine.WorldToTile(wPos.x, wPos.y)
        if not engine.IsTileCached(inst, tx, ty) then
            return nil
        end
    end
    local indoors = ResolveIndoorsFlag(pos)
    local falling = (_G.IsFalling and _G.IsFalling() == true) or false
    local now = (_G.GetTime and _G.GetTime()) or 0
    local prev = self._trackedZ
    if prev and (prev.inst ~= inst or Dist2D(prev, wPos) > 45) then
        prev = nil
        self._trackedZ = nil
    end
    if prev and prev.inst == inst and prev.indoors == indoors and not falling and not prev.wasFalling then
        local sdx, sdy = wPos.x - prev.x, wPos.y - prev.y
        if (sdx * sdx + sdy * sdy) < 0.64 then
            prev.t = now
            return prev.z
        end
    end
    if indoors == false then
        if falling then
            if prev then prev.wasFalling = true end
            return prev and prev.z or nil
        end
        local okH, h = pcall(engine.Height, inst, { x = wPos.x, y = wPos.y, indoors = false }, { cachedOnly = cachedOnly })
        if okH and type(h) == "number" then
            self._trackedZ = { inst = inst, x = wPos.x, y = wPos.y, z = h, indoors = false, t = now, wasFalling = false }
            return h
        end
        return prev and prev.z or nil
    end
    if falling then
        if prev then prev.wasFalling = true end
        return prev and prev.z or nil
    end
    if prev then
        if prev.wasFalling then
            local okH, h = pcall(engine.Height, inst, { x = wPos.x, y = wPos.y, indoors = indoors }, { z = prev.z, maxZDist = 14.0, strictZ = false, cachedOnly = cachedOnly })
            if okH and type(h) == "number" then
                self._trackedZ = { inst = inst, x = wPos.x, y = wPos.y, z = h, indoors = indoors, t = now, wasFalling = false }
                return h
            end
            prev.t = now
            return prev.z
        end
        local okH, h = pcall(engine.Height, inst, { x = wPos.x, y = wPos.y, indoors = indoors }, { z = prev.z, maxZDist = 4.5, strictZ = true, cachedOnly = cachedOnly })
        if okH and type(h) == "number" then
            self._trackedZ = { inst = inst, x = wPos.x, y = wPos.y, z = h, indoors = indoors, t = now, wasFalling = false }
            return h
        end
        prev.t = now
        return prev.z
    end
    local okH, h = pcall(engine.Height, inst, { x = wPos.x, y = wPos.y, indoors = indoors }, { cachedOnly = cachedOnly })
    if okH and type(h) == "number" then
        self._trackedZ = { inst = inst, x = wPos.x, y = wPos.y, z = h, indoors = indoors, t = now, wasFalling = false }
        return h
    end
    return nil
end

function TerrainPathfinder:GetTrackedPlayerZ(wPos, inst)
    if _G.IsFlying and _G.IsFlying() == true then return nil end
    local tz = self._trackedZ
    if tz and tz.inst == inst and wPos and type(wPos.x) == "number" and type(wPos.y) == "number" and Dist2D(tz, wPos) <= 24 then
        return tz.z
    end
    return nil
end

local function ResolvePlayerFromZ(self, fromPos, wFrom, inst)
    return (fromPos and fromPos.z) or (wFrom and wFrom.z) or self:GetTrackedPlayerZ(wFrom, inst)
end

local function ResolveZoneID(pos, inst, engine)
    if not pos then return nil end
    if type(pos.uiMapID) == "number" then
        return pos.uiMapID
    end
    if engine and engine.Data and type(engine.Data.State) == "function" and type(engine.Data.ZoneAt) == "function" then
        local okSt, st = pcall(engine.Data.State, inst)
        if okSt and st then
            local okZ, zid = pcall(engine.Data.ZoneAt, st, pos)
            if okZ and type(zid) == "number" then
                return zid
            end
        end
    end
    return nil
end

--- Computes dynamic mob-avoidance routing style and per-zone dangerOverrides from player level vs zone/elite levels.
function TerrainPathfinder:ComputeMobAvoidanceProfile(inst, fromPos, toPos, snapshot, opts, engine)
    if IsGhostSnapshot(snapshot) then
        return {
            style = "fastest",
            dangerOverrides = nil,
            threatTier = "ghost",
            fromZone = nil,
            toZone = nil,
        }
    end
    local inQuestArea = (opts and opts.inQuestArea == true) or false
    local level = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local fromZone = ResolveZoneID(fromPos, inst, engine)
    local toZone = ResolveZoneID(toPos, inst, engine)
    local net = CR.Navigation and CR.Navigation.TravelNetwork

    local overrides = nil
    if level and net and net.ZONE_MOB_LEVELS then
        local oKey = string.format("%d:%d:%d:%d", inst or 0, math.floor(level), fromZone or 0, toZone or 0)
        local cachedOv = mobOverrideCache[oKey]
        if cachedOv ~= nil then
            overrides = (cachedOv ~= false) and cachedOv or nil
        else
            local buf = {}
            for zoneID, info in pairs(net.ZONE_MOB_LEVELS) do
                if info and info.instanceID == inst and not info.safe and zoneID ~= fromZone and zoneID ~= toZone then
                    local typical = ((info.min or 1) + (info.max or 1)) * 0.5
                    local eliteBump = (info.eliteLevel and info.eliteLevel >= level - 2) and 2.5 or 0
                    local effDiff = (typical - level) + eliteBump
                    local factor = nil
                    if effDiff >= 10 or (info.min and info.min >= level + 8) then
                        factor = 25
                    elseif effDiff >= 6 or (info.min and info.min >= level + 4) then
                        factor = 10
                    elseif effDiff >= 3 or (info.eliteLevel and info.eliteLevel >= level + 2) then
                        factor = 4.5
                    elseif effDiff >= 1 or ((info.max or 0) >= level + 4 and info.eliteLevel and info.eliteLevel >= level - 1) then
                        factor = 2.2
                    end
                    if factor then
                        buf[zoneID] = factor
                    end
                end
            end
            overrides = next(buf) and buf or nil
            mobOverrideCache[oKey] = overrides or false
            mobOverrideOrder[#mobOverrideOrder + 1] = oKey
            if #mobOverrideOrder > MOB_OVERRIDE_CACHE_MAX then
                local oldKey = table.remove(mobOverrideOrder, 1)
                mobOverrideCache[oldKey] = nil
            end
        end
    end

    local resolvedAny = false
    local unsafeCount = 0
    local maxMobDiff = -999
    local typicalDiff = -999
    local hasRelevantElites = false
    local maxEliteDiff = -999
    if level and net and type(net.GetZoneMobInfo) == "function" then
        for pass = 1, 2 do
            local zid = (pass == 1) and fromZone or toZone
            if zid then
                local info = net:GetZoneMobInfo(zid)
                if info then
                    resolvedAny = true
                    if not info.safe then
                        unsafeCount = unsafeCount + 1
                        local md = (info.max or 1) - level
                        local td = (((info.min or 1) + (info.max or 1)) * 0.5) - level
                        if md > maxMobDiff then maxMobDiff = md end
                        if td > typicalDiff then typicalDiff = td end
                        if info.eliteLevel and info.eliteLevel >= level - 4 then
                            hasRelevantElites = true
                            local ed = info.eliteLevel - level
                            if ed > maxEliteDiff then maxEliteDiff = ed end
                        end
                    end
                end
            end
        end
    end

    local style, threatTier
    if not level or not resolvedAny then
        style = inQuestArea and "fastest" or "balanced"
        threatTier = "default"
    elseif unsafeCount == 0 then
        style = inQuestArea and "fastest" or "balanced"
        threatTier = "safe"
    elseif inQuestArea then
        if typicalDiff >= 5 or (hasRelevantElites and maxEliteDiff >= 4) then
            style = "roads"
            threatTier = "extreme"
        elseif typicalDiff >= 2 or (hasRelevantElites and maxEliteDiff >= 1) then
            style = "balanced"
            threatTier = "elevated"
        else
            style = "fastest"
            threatTier = "quest_area"
        end
    else
        if maxMobDiff >= 0 or hasRelevantElites then
            if opts and opts.preferBalancedOffRoad == true and typicalDiff < 3 and maxEliteDiff < 3 then
                style = "balanced"
                threatTier = "moderate_elite"
            else
                style = "roads"
                threatTier = (typicalDiff >= 3 or maxEliteDiff >= 3) and "high" or "moderate_elite"
            end
        elseif maxMobDiff >= -6 then
            style = "balanced"
            threatTier = "normal"
        else
            style = "fastest"
            threatTier = "trivial"
        end
    end

    local safety, isAutoSafety
    if CR.Config and type(CR.Config.GetEffectivePathSafety) == "function" then
        safety, isAutoSafety = CR.Config:GetEffectivePathSafety(snapshot, fromZone, toZone)
    else
        safety = (CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))) or 0.5
        isAutoSafety = false
    end
    safety = tonumber(safety) or 0.5
    if safety < 0 then safety = 0 elseif safety > 1 then safety = 1 end
    if isAutoSafety then
        if safety <= 0.25 then
            style = "fastest"
        elseif safety >= 0.75 then
            style = "roads"
        elseif not inQuestArea and style == "fastest" then
            style = "balanced"
        end
    else
        if safety <= 0.10 then
            style = "fastest"
            overrides = nil
            threatTier = "slider_direct"
        elseif safety <= 0.25 then
            style = "fastest"
            if overrides then
                local scaled = {}
                for k, v in pairs(overrides) do scaled[k] = math.max(1.2, v * 0.5) end
                overrides = scaled
            end
        elseif safety >= 0.75 then
            style = "roads"
            if overrides then
                local scaled = {}
                for k, v in pairs(overrides) do scaled[k] = v * 1.5 end
                overrides = scaled
            end
        end
    end

    return {
        style = style,
        dangerOverrides = overrides,
        threatTier = threatTier,
        pathSafety = safety,
        pathSafetyAuto = isAutoSafety,
        fromZone = fromZone,
        toZone = toZone,
    }
end

local function IsCaveLikeText(txt)
    if type(txt) ~= "string" or txt == "" then return false end
    local lo = txt:lower()
    for _, kw in ipairs({ "mine", "cave", "barrow", "crypt", "tomb", "tunnel", "cavern", "vault", "cellar", "basement", "den", "burrow", "catacomb", "sewer", "undercity" }) do
        if lo:find(kw, 1, true) then
            return true
        end
    end
    return false
end

local function ResolveObservedTargetHint(toPos, wTo, inst, opts)
    local explicitZ = (toPos and type(toPos.z) == "number" and toPos.z)
        or (wTo and type(wTo.z) == "number" and wTo.z)
        or nil
    local explicitUg = nil
    if toPos and type(toPos.preferUnderground) == "boolean" then
        explicitUg = toPos.preferUnderground
    elseif opts and type(opts.preferUnderground) == "boolean" then
        explicitUg = opts.preferUnderground
    end
    if explicitZ ~= nil then
        return explicitZ, explicitUg
    end
    local cfg = CR.Config
    if cfg and type(cfg.LookupObservedTargetZ) == "function" and wTo and type(wTo.x) == "number" and type(wTo.y) == "number" then
        local npcID = (toPos and toPos.npcID) or (opts and opts.npcID)
        local questID = (toPos and toPos.questID) or (opts and opts.questID)
        local obsZ, obsInd = cfg:LookupObservedTargetZ(inst, wTo.x, wTo.y, npcID, questID)
        if obsZ ~= nil then
            local ug = (obsInd == true) and true or ((obsInd == false) and false or explicitUg)
            return obsZ, ug
        end
        if type(obsInd) == "boolean" then
            return nil, obsInd
        end
    end
    if explicitUg ~= nil then
        return nil, explicitUg
    end
    if opts and (IsCaveLikeText(opts.subZone) or IsCaveLikeText(opts.questName)) then
        return nil, true
    end
    return nil, nil
end

function TerrainPathfinder:ComputeDestKey(toPos, opts, snapshot, fromPos)
    if not toPos then return nil, nil, nil, nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wTo or type(wTo.x) ~= "number" or type(wTo.y) ~= "number" then
        return nil, nil, nil, nil
    end
    local wFrom = fromPos and ((net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos) or nil
    local inst = wTo.instanceID or 1
    local avoidProfile = self:ComputeMobAvoidanceProfile(inst, wFrom, wTo, snapshot, opts, GetEngine(inst))
    local style = avoidProfile.style
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local isGhost = IsGhostSnapshot(snapshot)
    local _, _, waterTag = ResolveWaterOptions(snapshot, isGhost)
    local ghostTag = isGhost and ":ghost" or ""
    local levelTag = (not isGhost and snapshot and type(snapshot.level) == "number" and snapshot.level > 0)
        and (":L" .. tostring(math.floor(snapshot.level))) or ""
    local safety = avoidProfile.pathSafety or 0.5
    local psTag = (not isGhost and math.abs(safety - 0.5) > 0.01)
        and (":ps" .. tostring(math.floor(safety * 100 + 0.5))) or ""
    local indTag = ""
    if fromPos and type(fromPos.indoors) == "boolean" then
        indTag = fromPos.indoors and ":in1" or ":in0"
    elseif _G.IsIndoors then
        indTag = (_G.IsIndoors() == true) and ":in1" or ":in0"
    end
    if indTag == ":in1" and wFrom then
        local fz = ResolvePlayerFromZ(self, fromPos, wFrom, inst)
        if type(fz) == "number" then
            indTag = ":in1:z" .. tostring(math.floor(fz / 5 + 0.5))
        end
    end
    local tzHint, ugHint = ResolveObservedTargetHint(toPos, wTo, inst, opts)
    local tzTag = ""
    if type(tzHint) == "number" then
        tzTag = ":tz" .. tostring(math.floor(tzHint / 3 + 0.5))
    elseif type(ugHint) == "boolean" then
        tzTag = ugHint and ":ug1" or ":ug0"
    end
    local destKey = string.format("%d:%.1f:%.1f:%s:%s%s%s%s%s%s%s", inst, wTo.x, wTo.y, style, faction, ghostTag, levelTag, waterTag, psTag, indTag, tzTag)
    return destKey, wTo, style, avoidProfile
end

function TerrainPathfinder:GetReusablePath(fromPos, toPos, snapshot, opts)
    if not fromPos or not toPos then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local destKey, wTo, style = self:ComputeDestKey(toPos, opts, snapshot, wFrom)
    if not wFrom or not wTo or not destKey or type(wFrom.x) ~= "number" then
        return nil
    end
    local inst = wFrom.instanceID or 1
    if inst ~= (wTo.instanceID or 1) or not self:IsAvailable(inst) then
        return nil
    end
    if self.activeDestKey == destKey and self.activePath and #self.activePath >= 2 then
        if (snapshot and snapshot.onTaxi) or self:DistanceToPolyline(wFrom, self.activePath) <= self.OFF_PATH_YARDS then
            return self.activePath
        end
    end
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local cacheKey = BuildPathCacheKey(bx, by, destKey)
    local cached = pathCache[cacheKey]
    if cached and #cached >= 2 then
        self.activeDestKey = destKey
        self.activePath = cached
        self.activeTo = wTo
        self.activeStyle = style
        self.activeOpts = opts
        return cached
    end
    return nil
end

function TerrainPathfinder:OnCombatEnd(playerPos, snapshot)
    local retry = self._pendingCombatRetry
    if not retry then return false end
    if _G.InCombatLockdown and _G.InCombatLockdown() then return false end
    self._pendingCombatRetry = nil
    local pos = playerPos or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
    local snap = snapshot or CR.lastSnapshot
    if not pos or not retry.toPos then return false end
    return self:RequestPath(pos, retry.toPos, snap, retry.opts, retry.onReady)
end

local function IsUsableRouteResult(res)
    return type(res) == "table"
        and (res.state == "ready" or res.state == "partial")
        and type(res.path) == "table"
        and #res.path >= 2
end

local function CopyRouteOpts(routeOpts, goalPos, originPos, fastProbe)
    local copy = {}
    for k, v in pairs(routeOpts) do
        copy[k] = v
    end
    if goalPos then copy.walkingGoal = goalPos end
    if originPos then copy.walkingOrigin = originPos end
    if fastProbe == true then
        copy.quick = true
        copy.preview = nil
    end
    return copy
end

local function PointInHub(pt, hub, pad)
    if not pt or not hub or type(pt.x) ~= "number" or type(pt.y) ~= "number" then
        return false
    end
    local r = (hub.radius or 145) + (pad or 0)
    local dx = pt.x - (hub.x or 0)
    local dy = pt.y - (hub.y or 0)
    return (dx * dx + dy * dy) <= (r * r)
end

local function SegmentHitsCircle(ax, ay, bx, by, cx, cy, r)
    local dx, dy = bx - ax, by - ay
    local lenSq = dx * dx + dy * dy
    local t = 0
    if lenSq > 1e-9 then
        t = ((cx - ax) * dx + (cy - ay) * dy) / lenSq
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local px = ax + t * dx
    local py = ay + t * dy
    local ox, oy = cx - px, cy - py
    local dist = math.sqrt(ox * ox + oy * oy)
    return dist < r, dist, t
end

local function StitchPaths(parts)
    local out = {}
    for _, segPath in ipairs(parts or {}) do
        for _, pt in ipairs(segPath or {}) do
            local prev = out[#out]
            if not prev or (((prev.x or 0) - (pt.x or 0)) ^ 2 + ((prev.y or 0) - (pt.y or 0)) ^ 2) > 1.0 then
                out[#out + 1] = {
                    instanceID = pt.instanceID,
                    x = pt.x,
                    y = pt.y,
                    z = pt.z,
                }
            end
        end
    end
    return out
end

function TerrainPathfinder:CountHostileIntersections(path, hubs, fromPos, toPos)
    if type(path) ~= "table" or #path < 2 or type(hubs) ~= "table" or #hubs == 0 then
        return 0, 0
    end
    local hitCount = 0
    local totalPen = 0
    for _, hub in ipairs(hubs) do
        local r = hub.radius or 145
        if not PointInHub(fromPos, hub, 15) and not PointInHub(toPos, hub, 15) then
            local minDist = math.huge
            local hit = false
            for i = 1, #path - 1 do
                local a, b = path[i], path[i + 1]
                if a and b and type(a.x) == "number" and type(b.x) == "number" then
                    local isHit, d = SegmentHitsCircle(a.x, a.y, b.x, b.y, hub.x, hub.y, r)
                    if d < minDist then minDist = d end
                    if isHit then hit = true end
                end
            end
            if hit then
                hitCount = hitCount + 1
                totalPen = totalPen + math.max(0, r - minDist)
            end
        end
    end
    return hitCount, totalPen
end

local function FindFirstHostileHubOnPath(path, hubs, fromPos, toPos)
    if type(path) ~= "table" or #path < 2 or type(hubs) ~= "table" or #hubs == 0 then
        return nil, nil, nil
    end
    local activeHubs = {}
    for _, hub in ipairs(hubs) do
        if not PointInHub(fromPos, hub, 15) and not PointInHub(toPos, hub, 15) then
            activeHubs[#activeHubs + 1] = hub
        end
    end
    if #activeHubs == 0 then return nil, nil, nil end

    for i = 1, #path - 1 do
        local a, b = path[i], path[i + 1]
        if a and b and type(a.x) == "number" and type(b.x) == "number" then
            for _, hub in ipairs(activeHubs) do
                local r = hub.radius or 145
                if SegmentHitsCircle(a.x, a.y, b.x, b.y, hub.x, hub.y, r) then
                    local lastIdx = i
                    for j = i + 1, #path - 1 do
                        local aj, bj = path[j], path[j + 1]
                        if aj and bj and type(aj.x) == "number" and type(bj.x) == "number" then
                            if SegmentHitsCircle(aj.x, aj.y, bj.x, bj.y, hub.x, hub.y, r) then
                                lastIdx = j
                            end
                        end
                    end
                    return hub, i, lastIdx
                end
            end
        end
    end
    return nil, nil, nil
end

local function SlicePath(path, startIdx, endIdx)
    local out = {}
    if type(path) ~= "table" or startIdx > endIdx then return out end
    for i = startIdx, endIdx do
        if path[i] then
            out[#out + 1] = path[i]
        end
    end
    return out
end

function TerrainPathfinder:AvoidHostileHubs(rawPath, fromPos, toPos, inst, faction, isGhost, engine, routeOpts, work, playerLevel, onBeforeDetour)
    if isGhost == true or type(rawPath) ~= "table" or #rawPath < 2 then
        return rawPath
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net then
        return rawPath
    end
    local hubs = {}
    if (faction == "Alliance" or faction == "Horde") and type(net.GetHostileHubs) == "function" then
        for _, h in ipairs(net:GetHostileHubs(faction, inst) or {}) do
            hubs[#hubs + 1] = h
        end
    end
    local effLevel = playerLevel or (routeOpts and routeOpts.level)
    if type(effLevel) == "number" and effLevel > 0 and type(net.GetEliteHazards) == "function" then
        for _, h in ipairs(net:GetEliteHazards(inst, effLevel) or {}) do
            hubs[#hubs + 1] = h
        end
    end
    if #hubs == 0 then
        return rawPath
    end

    local fromArg = { instanceID = inst, x = fromPos.x, y = fromPos.y, z = fromPos.z }
    local toArg = { instanceID = inst, x = toPos.x, y = toPos.y, z = toPos.z }
    local subOpts = CopyRouteOpts(routeOpts or {}, nil, nil, true)

    local hasHeight = type(engine.Height) == "function"
    local function snapPoint(wx, wy, ox, oy)
        local offsets = { 0, 25, 50 }
        for _, d in ipairs(offsets) do
            local px = wx + (ox or 0) * d
            local py = wy + (oy or 0) * d
            local probe = { instanceID = inst, x = px, y = py }
            if hasHeight then
                local okH, h = pcall(engine.Height, inst, probe)
                if okH and h ~= nil then
                    return { instanceID = inst, x = px, y = py, z = h }
                end
            else
                return probe
            end
        end
        return nil
    end

    local curPath = rawPath
    local MAX_AVOID_HOPS = 2
    local MAX_TOTAL_PROBES = 12
    local totalProbes = 0
    for _ = 1, MAX_AVOID_HOPS do
        if totalProbes >= MAX_TOTAL_PROBES then
            break
        end
        local hitHub, firstIdx, lastIdx = FindFirstHostileHubOnPath(curPath, hubs, fromPos, toPos)
        if not hitHub then
            break
        end
        if type(onBeforeDetour) == "function" then
            local previewCb = onBeforeDetour
            onBeforeDetour = nil
            previewCb(curPath)
            if work then work() end
        end
        local curHits, curPen = self:CountHostileIntersections(curPath, hubs, fromPos, toPos)
        local bestHits, bestPen, bestLen = curHits, curPen, math.huge
        local bestPath = nil

        local radius = hitHub.radius or 145
        local anchorDist = radius + 160
        local entryIdx = 1
        for i = math.max(1, firstIdx - 1), 1, -1 do
            if curPath[i] and Dist2D(curPath[i], hitHub) >= anchorDist then
                entryIdx = i
                break
            end
        end
        local exitIdx = #curPath
        for i = math.min(#curPath, (lastIdx or firstIdx) + 1), #curPath do
            if curPath[i] and Dist2D(curPath[i], hitHub) >= anchorDist then
                exitIdx = i
                break
            end
        end
        local localFrom = (entryIdx <= 1) and fromArg
            or { instanceID = inst, x = curPath[entryIdx].x, y = curPath[entryIdx].y, z = curPath[entryIdx].z }
        local localTo = (exitIdx >= #curPath) and toArg
            or { instanceID = inst, x = curPath[exitIdx].x, y = curPath[exitIdx].y, z = curPath[exitIdx].z }
        local prefix = (entryIdx > 1) and SlicePath(curPath, 1, entryIdx) or nil
        local suffix = (exitIdx < #curPath) and SlicePath(curPath, exitIdx, #curPath) or nil
        local isLocalSplice = (localFrom ~= fromArg) or (localTo ~= toArg)
        local allowArcProbes = (not isLocalSplice) or (Dist2D(localFrom, localTo) <= 1400)

        local function spliceDetour(legs)
            local parts = {}
            if prefix and #prefix >= 2 then parts[#parts + 1] = prefix end
            for _, lp in ipairs(legs) do
                if lp and #lp >= 2 then parts[#parts + 1] = lp end
            end
            if suffix and #suffix >= 2 then parts[#parts + 1] = suffix end
            return StitchPaths(parts)
        end

        local pIn = curPath[math.max(1, firstIdx)] or localFrom
        local pOut = curPath[math.min(#curPath, (lastIdx or firstIdx) + 1)] or localTo
        local dx, dy = (pOut.x or localTo.x) - (pIn.x or localFrom.x), (pOut.y or localTo.y) - (pIn.y or localFrom.y)
        local len = math.sqrt(dx * dx + dy * dy)
        if len <= 1e-3 then
            dx, dy = (localTo.x or 0) - (localFrom.x or 0), (localTo.y or 0) - (localFrom.y or 0)
            len = math.sqrt(dx * dx + dy * dy)
        end
        local ux = (len > 1e-3) and (dx / len) or 1
        local uy = (len > 1e-3) and (dy / len) or 0

        local function evalCandidate(candPath)
            local hits, pen = self:CountHostileIntersections(candPath, hubs, fromPos, toPos)
            local candLen = self:ComputePolylineLength(candPath)
            local isBetter = (hits < bestHits)
                or (hits == bestHits and hits > 0 and pen < bestPen - 1e-3)
                or (hits == 0 and bestHits == 0 and candLen < bestLen - 1e-3)
            if isBetter then
                bestHits, bestPen, bestLen = hits, pen, candLen
                bestPath = candPath
            end
            return hits
        end

        local function routeDetourLeg(a, b)
            local probeOpts = CopyRouteOpts(subOpts, b, a)
            if isLocalSplice then
                probeOpts.maxAbstractCost = math.max(1500, Dist2D(a, b) * 4.5)
            end
            return engine.Route(inst, a, b, probeOpts, work)
        end

        local sideDot = (hitHub.x - (pIn.x or localFrom.x)) * (-uy) + (hitHub.y - (pIn.y or localFrom.y)) * ux
        local firstSign = (sideDot > 0) and -1 or 1
        for _, sign in ipairs({ firstSign, -firstSign }) do
            if totalProbes >= MAX_TOTAL_PROBES then break end
            local px, py = -uy * sign, ux * sign
            local sideClear = false
            for _, clearance in ipairs({ radius + 55, radius + 115 }) do
                if totalProbes >= MAX_TOTAL_PROBES then break end
                if work then work() end
                local wp = snapPoint(hitHub.x + px * clearance, hitHub.y + py * clearance, px, py)
                if wp then
                    totalProbes = totalProbes + 1
                    local leg1 = routeDetourLeg(localFrom, wp)
                    local leg2 = nil
                    if IsUsableRouteResult(leg1) and totalProbes < MAX_TOTAL_PROBES then
                        if work then work() end
                        totalProbes = totalProbes + 1
                        leg2 = routeDetourLeg(wp, localTo)
                    end
                    if IsUsableRouteResult(leg1) and IsUsableRouteResult(leg2) then
                        local stitched = spliceDetour({ leg1.path, leg2.path })
                        if #stitched >= 2 and evalCandidate(stitched) == 0 then
                            sideClear = true
                            break
                        end
                    end
                end
            end
            if not sideClear and allowArcProbes and (totalProbes + 3) <= MAX_TOTAL_PROBES then
                local arcDist = radius + 60
                local span = radius * 0.65
                if work then work() end
                local wpA = snapPoint(hitHub.x - ux * span + px * arcDist, hitHub.y - uy * span + py * arcDist, px, py)
                local wpB = wpA and snapPoint(hitHub.x + ux * span + px * arcDist, hitHub.y + uy * span + py * arcDist, px, py) or nil
                if wpA and wpB then
                    totalProbes = totalProbes + 1
                    local leg1 = routeDetourLeg(localFrom, wpA)
                    local leg2 = nil
                    if IsUsableRouteResult(leg1) and totalProbes < MAX_TOTAL_PROBES then
                        if work then work() end
                        totalProbes = totalProbes + 1
                        leg2 = routeDetourLeg(wpA, wpB)
                    end
                    local leg3 = nil
                    if IsUsableRouteResult(leg2) and totalProbes < MAX_TOTAL_PROBES then
                        if work then work() end
                        totalProbes = totalProbes + 1
                        leg3 = routeDetourLeg(wpB, localTo)
                    end
                    if IsUsableRouteResult(leg1) and IsUsableRouteResult(leg2) and IsUsableRouteResult(leg3) then
                        local stitched = spliceDetour({ leg1.path, leg2.path, leg3.path })
                        if #stitched >= 2 then
                            evalCandidate(stitched)
                        end
                    end
                end
            end
            if bestHits == 0 then
                break
            end
        end

        if bestPath then
            curPath = bestPath
        else
            break
        end
    end

    return curPath
end

function TerrainPathfinder:StepActiveJob(budgetMs)
    local job = self.activeJob
    if not job then return false end
    if coroutine.status(job.co) == "dead" then
        self.activeJob = nil
        return false
    end

    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("TerrainPathfinder:StepActiveJob")
    local sliceStartMs = ClockMs()
    job.steps = (job.steps or 0) + 1
    job.deadline = ClockMs() + (budgetMs or self.BUDGET_MS)
    local ok, res = coroutine.resume(job.co)
    if not ok then
        self.activeJob = nil
        self.lastRouteState = "error"
        self.lastRouteReason = tostring(res)
        if CR and CR.Debug then
            CR:Debug("TerrainPathfinder coroutine error:", tostring(res))
        end
        ClearArrowAwaitingSmartPath()
        if prof and t0 then prof:End("TerrainPathfinder:StepActiveJob", t0, m0, "err") end
        return false
    end
    if coroutine.status(job.co) == "dead" then
        self.activeJob = nil
        self.lastRouteState = type(res) == "table" and res.state or nil
        self.lastRouteReason = type(res) == "table" and res.reason or nil
        self.lastUsedApproach = type(res) == "table" and res._usedApproach == true or false
        if IsUsableRouteResult(res) then
            local norm = self:NormalizePath(res.path, job.instanceID, job.fromPos, job.toPos)
            if #norm >= 2 then
                CachePut(job.cacheKey, norm)
                local ora = CR.Navigation and CR.Navigation.TravelOracle
                if ora and ora.RecordGeodesicWalkYards then
                    local polyLen = self:ComputePolylineLength(norm)
                    if polyLen and polyLen > 0 then
                        ora:RecordGeodesicWalkYards(job.fromPos, job.toPos, polyLen)
                    end
                end
                self._pendingCombatRetry = nil
                self._failedDestKey = nil
                self._failedAt = nil
                self._failedFrom = nil
                self._failedCount = nil
                self.activeDestKey = job.destKey
                self.activePath = norm
                self.activeTo = job.toPos
                self.activeStyle = job.style
                self.activeOpts = job.opts
                if type(job.onReady) == "function" then
                    local cb, destKeyRef = job.onReady, job.destKey
                    if CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive
                        and _G.C_Timer and type(_G.C_Timer.After) == "function"
                        and (ClockMs() - sliceStartMs) >= 0.55
                    then
                        _G.C_Timer.After(0, function()
                            if self.activeDestKey == destKeyRef and self.activePath == norm then
                                cb(norm, true)
                            end
                        end)
                    else
                        cb(norm, true)
                    end
                end
            else
                self._failedCount = (self._failedDestKey == job.destKey and (self._failedCount or 0) or 0) + 1
                self._failedDestKey = job.destKey
                self._failedAt = (_G.GetTime and _G.GetTime()) or 0
                self._failedFrom = job.fromPos
                ClearArrowAwaitingSmartPath()
            end
        elseif type(res) == "table" and res.state == "unavailable"
            and (res.reason == "data" or (_G.InCombatLockdown and _G.InCombatLockdown()))
        then
            self._pendingCombatRetry = {
                toPos = job.toPos,
                opts = job.opts,
                onReady = job.onReady,
                destKey = job.destKey,
            }
            ClearArrowAwaitingSmartPath()
        else
            self._failedCount = (self._failedDestKey == job.destKey and (self._failedCount or 0) or 0) + 1
            self._failedDestKey = job.destKey
            self._failedAt = (_G.GetTime and _G.GetTime()) or 0
            self._failedFrom = job.fromPos
            ClearArrowAwaitingSmartPath()
        end
        if prof and t0 then prof:End("TerrainPathfinder:StepActiveJob", t0, m0, "done") end
        return false
    end
    if prof and t0 then prof:End("TerrainPathfinder:StepActiveJob", t0, m0, "yield") end
    return true
end

function TerrainPathfinder:RequestPath(fromPos, toPos, snapshot, opts, onReady)
    if IsPlayerOnTaxi(snapshot) then
        if self.activeJob then
            self:Cancel()
        end
        return false
    end
    if not fromPos or not toPos then
        self:Cancel()
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local destKey, wTo, style, avoidProfile = self:ComputeDestKey(toPos, opts, snapshot, wFrom)
    if not wFrom or not wTo or not destKey or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
        self:Cancel()
        return false
    end
    local inst = wFrom.instanceID or 1
    if inst ~= (wTo.instanceID or 1) then
        self:Cancel()
        return false
    end
    if not self:IsAvailable(inst) then
        return false
    end

    self.lastRequestedTo = wTo
    self.lastRequestedOpts = opts
    self.lastRequestedOnReady = onReady
    self.lastAttemptFrom = wFrom

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local isGhost = IsGhostSnapshot(snapshot)
    local waterWalking, swimFactor, waterTag = ResolveWaterOptions(snapshot, isGhost)
    local coordKey = string.format("%d:%.1f:%.1f:%s:%s%s", inst, wTo.x, wTo.y, tostring(faction), tostring(isGhost), tostring(waterTag))

    -- Never cancel/restart an in-flight A* job for the SAME destination coordinates just because avoidance style flipped
    if self.activeJob and (self.activeJob.coordKey == coordKey or self.activeJob.destKey == destKey) then
        self.activeJob.onReady = onReady
        self.activeOnReady = onReady
        return true
    end

    if (self.activeDestKey and self.activeDestKey ~= destKey) or self.activeJob then
        self.activeJob = nil
        self.activePath = nil
        self.activeDestKey = nil
        self._pendingCombatRetry = nil
        self._lastOffPathDestKey = nil
        self._lastOffPathAt = nil
        self._lastOffPathFrom = nil
        self._offPathStreak = nil
    end

    local reusable = self:GetReusablePath(wFrom, wTo, snapshot, opts)
    if reusable then
        self.activeOnReady = onReady
        if type(onReady) == "function" then onReady(reusable, true) end
        return true
    end

    local rawLevel = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local level = rawLevel or 1
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local cacheKey = BuildPathCacheKey(bx, by, destKey)

    local engine = GetEngine(inst)
    if not engine then return false end

    local liveIndoors = ResolveIndoorsFlag(fromPos)
    local fromArg = {
        instanceID = inst,
        x = wFrom.x,
        y = wFrom.y,
        z = ResolvePlayerFromZ(self, fromPos, wFrom, inst),
        indoors = liveIndoors,
    }
    local targetZ, preferUnderground = ResolveObservedTargetHint(toPos, wTo, inst, opts)
    local toArg = {
        instanceID = inst,
        x = wTo.x,
        y = wTo.y,
        z = targetZ,
        preferUnderground = preferUnderground,
    }

    local job
    local function work()
        if job and job.deadline and ClockMs() >= job.deadline then
            coroutine.yield()
        end
    end
    local lastPreviewAt, lastPreviewCount = 0, 0

    local routeOpts = {
        style = style,
        pathSafety = (not isGhost) and avoidProfile.pathSafety or nil,
        waterWalking = waterWalking,
        swimFactor = swimFactor,
        walkingOrigin = fromArg,
        walkingGoal = toArg,
        preview = function(previewArg)
            local raw = (type(previewArg) == "table" and previewArg.path) or previewArg
            if type(raw) == "table" and #raw >= 2 and TerrainPathfinder.activeJob == job then
                local nowP = (_G.GetTime and _G.GetTime()) or 0
                if nowP > 0 and lastPreviewAt > 0 and (nowP - lastPreviewAt) < 0.25 then
                    return
                end
                if lastPreviewCount > 0 and math.abs(#raw - lastPreviewCount) < 3 then
                    return
                end
                lastPreviewAt = nowP
                lastPreviewCount = #raw
                local norm = TerrainPathfinder:NormalizePath(raw, inst, wFrom, wTo)
                if #norm >= 2 then
                    TerrainPathfinder.activeDestKey = destKey
                    TerrainPathfinder.activePath = norm
                    TerrainPathfinder.activeTo = wTo
                    TerrainPathfinder.activeStyle = style
                    TerrainPathfinder.activeOpts = opts
                    if type(job.onReady) == "function" then
                        job.onReady(norm, false)
                    end
                    work()
                end
            end
        end,
    }
    if isGhost then
        routeOpts.danger = false
    else
        routeOpts.profile = faction
        routeOpts.level = level
        if avoidProfile and avoidProfile.dangerOverrides then
            routeOpts.dangerOverrides = avoidProfile.dangerOverrides
        end
        if net then
            local hubs = {}
            if (faction == "Alliance" or faction == "Horde") and type(net.GetHostileHubs) == "function" then
                for _, h in ipairs(net:GetHostileHubs(faction, inst) or {}) do
                    hubs[#hubs + 1] = h
                end
            end
            if type(rawLevel) == "number" and rawLevel > 0 and type(net.GetEliteHazards) == "function" then
                for _, h in ipairs(net:GetEliteHazards(inst, rawLevel) or {}) do
                    hubs[#hubs + 1] = h
                end
            end
            if #hubs > 0 then
                routeOpts.avoidHubs = hubs
            end
        end
    end

    local function resolveRawRoute()
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("terrain.liveAStarStart")
            end
            local res = engine.Route(inst, fromArg, toArg, routeOpts, work)
            if IsUsableRouteResult(res) then
                return res
            end
            if type(res) == "table" and res.state == "unavailable" and (res.reason == "data" or res.reason == "unreachable") then
                return res
            end

            local hasHeightFn = type(engine.Height) == "function"
            local function hasSurface(pt)
                if not hasHeightFn then return true end
                local okH, h = pcall(engine.Height, inst, pt, nil, work)
                return okH and h ~= nil
            end

            local dx = (fromArg.x or 0) - (toArg.x or 0)
            local dy = (fromArg.y or 0) - (toArg.y or 0)
            local len = math.sqrt(dx * dx + dy * dy)
            local ux = (len > 0.001) and (dx / len) or 1
            local uy = (len > 0.001) and (dy / len) or 0
            local goalHasSurface = hasSurface(toArg)

            -- Origin-ledge/graveyard recovery when player spawned onto an off-mesh archway, ledge, or tomb
            local workFrom = fromArg
            if type(res) == "table" and res.state == "unavailable" and res.reason == "surface"
                and (not hasHeightFn or not hasSurface(fromArg))
            then
                local originOffsets = {
                    { -ux * 6, -uy * 6 },
                    { -ux * 14, -uy * 14 },
                    { -ux * 24, -uy * 24 },
                    { -uy * 8, ux * 8 },
                    { uy * 8, -ux * 8 },
                    { -uy * 18, ux * 18 },
                    { uy * 18, -ux * 18 },
                }
                local workFromPicked = false
                for _, off in ipairs(originOffsets) do
                    work()
                    local probeFrom = { instanceID = inst, x = fromArg.x + off[1], y = fromArg.y + off[2] }
                    if hasSurface(probeFrom) then
                        if not workFromPicked then
                            workFrom = probeFrom
                            workFromPicked = true
                        end
                        local probeRes = engine.Route(inst, probeFrom, toArg, CopyRouteOpts(routeOpts, toArg, probeFrom, true), work)
                        if IsUsableRouteResult(probeRes) then
                            probeRes._usedApproach = true
                            return probeRes
                        end
                        if (not goalHasSurface) or (type(probeRes) == "table" and probeRes.state == "no_path") then
                            break
                        end
                    end
                end
            end

            -- Retry without explicit goal height if NPC height landed off-mesh (e.g., booth counter)
            if toArg.z ~= nil then
                work()
                local probeTo = { instanceID = inst, x = toArg.x, y = toArg.y }
                local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom, true), work)
                if IsUsableRouteResult(probeRes) then
                    probeRes._usedApproach = true
                    return probeRes
                end
            end

            -- Probe nearby walkable approach spots around interior/behind-counter NPCs (Ring 1)
            local offsets = {
                { ux * 6, uy * 6 },
                { ux * 12, uy * 12 },
                { -uy * 8, ux * 8 },
                { uy * 8, -ux * 8 },
                { -ux * 8, -uy * 8 },
                { (ux - uy) * 10, (uy + ux) * 10 },
            }
            for _, off in ipairs(offsets) do
                work()
                local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                if hasSurface(probeTo) then
                    local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom, true), work)
                    if IsUsableRouteResult(probeRes) then
                        probeRes._usedApproach = true
                        return probeRes
                    end
                end
            end

            -- Snap to walkable golden objective border point only if interior POI & Ring 1 are unreachable
            if opts and opts.fallbackGoal then
                local wFb = (net and net.ToWorldPos and net:ToWorldPos(opts.fallbackGoal)) or opts.fallbackGoal
                if wFb and type(wFb.x) == "number" and type(wFb.y) == "number" and (wFb.instanceID or inst) == inst then
                    work()
                    local fbTo = {
                        instanceID = inst,
                        x = wFb.x,
                        y = wFb.y,
                        z = opts.fallbackGoal.z or wFb.z,
                    }
                    local fbRes = engine.Route(inst, workFrom, fbTo, CopyRouteOpts(routeOpts, fbTo, workFrom, true), work)
                    if IsUsableRouteResult(fbRes) then
                        fbRes._usedApproach = true
                        return fbRes
                    end
                    if fbTo.z ~= nil then
                        work()
                        local fbZless = { instanceID = inst, x = fbTo.x, y = fbTo.y }
                        local fbZlessRes = engine.Route(inst, workFrom, fbZless, CopyRouteOpts(routeOpts, fbZless, workFrom, true), work)
                        if IsUsableRouteResult(fbZlessRes) then
                            fbZlessRes._usedApproach = true
                            return fbZlessRes
                        end
                    end
                end
            end

            -- Only probe wide Ring 2/3 cave approaches when goal itself is off-mesh or player is a ghost
            local goalOffMesh = (not hasHeightFn) or (not goalHasSurface) or isGhost
            if not goalOffMesh then
                return res
            end

            -- Ring 2: wider cave/temple entrance approach probes (e.g. Ancient Egg inside Jintha'Alor cave)
            local ring2Offsets = {
                { ux * 24, uy * 24 },
                { ux * 42, uy * 42 },
                { ux * 65, uy * 65 },
                { -uy * 28, ux * 28 },
                { uy * 28, -ux * 28 },
                { (ux - uy) * 35, (uy + ux) * 35 },
                { (ux + uy) * 35, (uy - ux) * 35 },
                { -ux * 30, -uy * 30 },
            }
            for _, off in ipairs(ring2Offsets) do
                work()
                local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                if hasSurface(probeTo) then
                    local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom, true), work)
                    if IsUsableRouteResult(probeRes) then
                        probeRes._usedApproach = true
                        return probeRes
                    end
                end
            end

            -- Ring 3: deep cave/crypt approach probes (e.g. corpse recovery deep inside temple/tunnel)
            local ring3Offsets = {
                { ux * 95, uy * 95 },
                { ux * 130, uy * 130 },
                { (ux - uy) * 70, (uy + ux) * 70 },
                { (ux + uy) * 70, (uy - ux) * 70 },
            }
            for _, off in ipairs(ring3Offsets) do
                work()
                local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                if hasSurface(probeTo) then
                    local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom, true), work)
                    if IsUsableRouteResult(probeRes) then
                        probeRes._usedApproach = true
                        return probeRes
                    end
                end
            end
            return res
    end

    job = {
        instanceID = inst,
        destKey = destKey,
        coordKey = coordKey,
        cacheKey = cacheKey,
        style = style,
        opts = opts,
        fromPos = wFrom,
        toPos = wTo,
        onReady = onReady,
        deadline = 0,
        startedAt = (_G.GetTime and _G.GetTime()) or 0,
        steps = 0,
        co = coroutine.create(function()
            local res = resolveRawRoute()
            if IsUsableRouteResult(res) and not isGhost then
                local avoided = TerrainPathfinder:AvoidHostileHubs(res.path, wFrom, wTo, inst, faction, isGhost, engine, routeOpts, work, rawLevel, function(curRaw)
                    local previewNorm = TerrainPathfinder:NormalizePath(curRaw, inst, wFrom, wTo)
                    if #previewNorm >= 2 and TerrainPathfinder.activeJob == job then
                        TerrainPathfinder.activeDestKey = destKey
                        TerrainPathfinder.activePath = previewNorm
                        TerrainPathfinder.activeTo = wTo
                        TerrainPathfinder.activeStyle = style
                        TerrainPathfinder.activeOpts = opts
                        if type(job.onReady) == "function" then
                            job.onReady(previewNorm, false)
                        end
                    end
                end)
                if type(avoided) == "table" and #avoided >= 2 then
                    res.path = avoided
                end
            end
            return res
        end),
    }

    self.activeJob = job
    self.activeOnReady = onReady
    -- Cap synchronous initial slice and honor live BackgroundScheduler pacing
    local sched = CR.BackgroundScheduler
    if sched and sched._onUpdateActive and sched.AcquireSlice then
        if CR.EventBus and CR.EventBus._inDispatchPlan == true then
            return true
        end
        local canSync, syncBudget = sched:AcquireSlice("terrain", self:GetSliceBudget("terrain", math.min(2.0, self.BUDGET_MS)))
        if canSync then
            self:StepActiveJob(syncBudget)
        end
    else
        self:StepActiveJob(self.SYNC_FIRST_SLICE_MS or self.BUDGET_MS)
    end
    return true
end

--- Measures true geodesic walking distance via LibAPRNavigation-1.0 quick A* and caches it in TravelOracle.
-- Returns yards (number) or false (no_path), followed by whether a fresh probe ran.
function TerrainPathfinder:MeasureGeodesicWalkYards(fromPos, toPos, snapshot, yieldFn, batchCache)
    if self._measureSpy then self._measureSpy(fromPos, toPos) end
    if not fromPos or not toPos then return nil, false end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
        return nil, false
    end
    local inst = wFrom.instanceID or 1
    if inst ~= (wTo.instanceID or 1) then
        return nil, false
    end
    local ora = CR.Navigation and CR.Navigation.TravelOracle
    if ora and ora.LookupGeodesicWalkYards then
        local cached = ora:LookupGeodesicWalkYards(wFrom, wTo)
        if cached ~= nil then
            return cached, false
        end
    end
    if not self:IsAvailable(inst) then
        return nil, false
    end
    local engine = GetEngine(inst)
    if not engine then
        return nil, false
    end

    local isGhost = IsGhostSnapshot(snapshot)
    local rawLevel = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local isBatchProbe = (batchCache ~= nil)
    local avoidProfile = (not isBatchProbe) and self:ComputeMobAvoidanceProfile(inst, wFrom, wTo, snapshot, nil, engine) or nil
    local liveIndoors = ResolveIndoorsFlag(fromPos)
    local fromArg = {
        instanceID = inst,
        x = wFrom.x,
        y = wFrom.y,
        z = ResolvePlayerFromZ(self, fromPos, wFrom, inst),
        indoors = liveIndoors,
    }
    local mTargetZ, mPreferUg = ResolveObservedTargetHint(toPos, wTo, inst, nil)
    local toArg = {
        instanceID = inst,
        x = wTo.x,
        y = wTo.y,
        z = mTargetZ,
        preferUnderground = mPreferUg,
    }
    local waterWalking, swimFactor = ResolveWaterOptions(snapshot, isGhost)
    local probeOpts = {
        style = isBatchProbe and "fastest" or avoidProfile.style,
        waterWalking = waterWalking,
        swimFactor = swimFactor,
        walkingOrigin = fromArg,
        walkingGoal = toArg,
        quick = true,
        batch = batchCache,
    }
    if isGhost or isBatchProbe then
        probeOpts.danger = false
        if not isGhost then
            probeOpts.profile = faction
            probeOpts.level = rawLevel or 1
        end
    else
        probeOpts.profile = faction
        probeOpts.level = rawLevel or 1
        if avoidProfile and avoidProfile.dangerOverrides then
            probeOpts.dangerOverrides = avoidProfile.dangerOverrides
        end
    end
    local work = (type(yieldFn) == "function") and yieldFn or nil
    local straightYards = math.sqrt((wTo.x - wFrom.x) ^ 2 + (wTo.y - wFrom.y) ^ 2)
    if isBatchProbe and straightYards > 0 and straightYards <= 450 and type(engine.Sight) == "function" then
        local clear
        if work then
            clear = engine.Sight(inst, fromArg, toArg, probeOpts, work)
        else
            local okS, sRes = pcall(engine.Sight, inst, fromArg, toArg, probeOpts, nil)
            clear = okS and sRes
        end
        if clear == true then
            local sightYards = straightYards * 1.05
            if ora and ora.RecordGeodesicWalkYards then
                ora:RecordGeodesicWalkYards(wFrom, wTo, sightYards)
            end
            return sightYards, true
        end
    end
    local function runRoute(fArg, tArg)
        probeOpts.walkingOrigin = fArg
        probeOpts.walkingGoal = tArg
        if work then
            return engine.Route(inst, fArg, tArg, probeOpts, work)
        end
        local okR, r = pcall(engine.Route, inst, fArg, tArg, probeOpts, nil)
        return okR and r or nil
    end
    local res = runRoute(fromArg, toArg)
    if type(res) == "table" and res.state == "unavailable" and res.reason == "surface" then
        if toArg.z ~= nil then
            res = runRoute(fromArg, { instanceID = inst, x = toArg.x, y = toArg.y })
        end
        if not isBatchProbe and type(res) == "table" and res.state == "unavailable" and res.reason == "surface" then
            local dx = (fromArg.x or 0) - (toArg.x or 0)
            local dy = (fromArg.y or 0) - (toArg.y or 0)
            local len = math.sqrt(dx * dx + dy * dy)
            local ux = (len > 0.001) and (dx / len) or 1
            local uy = (len > 0.001) and (dy / len) or 0
            local offsets = {
                { ux * 10, uy * 10 },
                { -uy * 10, ux * 10 },
            }
            for _, off in ipairs(offsets) do
                local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                local cand = runRoute(fromArg, probeTo)
                if type(cand) == "table" and (cand.state == "ready" or cand.state == "partial" or cand.state == "no_path") then
                    res = cand
                    break
                end
            end
        end
    end
    if type(res) ~= "table" then
        return nil, false
    end
    if res.state == "ready" and type(res.path) == "table" and #res.path >= 2 then
        local yards = (type(res.yards) == "number" and res.yards > 0) and res.yards
            or self:ComputePolylineLength(res.path)
        if yards and yards > 0 then
            if ora and ora.RecordGeodesicWalkYards then
                ora:RecordGeodesicWalkYards(wFrom, wTo, yards)
            end
            return yards, true
        end
    elseif res.state == "partial" and type(res.path) == "table" and #res.path >= 2 then
        local partialYards = (type(res.yards) == "number" and res.yards > 0) and res.yards
            or self:ComputePolylineLength(res.path)
            or 0
        local sdx, sdy = (wTo.x - wFrom.x), (wTo.y - wFrom.y)
        local straightYards = math.sqrt(sdx * sdx + sdy * sdy)
        local endPt = res.path[#res.path]
        local remYards = straightYards
        if endPt and type(endPt.x) == "number" and type(endPt.y) == "number" then
            local rdx, rdy = (wTo.x - endPt.x), (wTo.y - endPt.y)
            remYards = math.sqrt(rdx * rdx + rdy * rdy)
        end
        local estYards
        if remYards <= 120 then
            estYards = partialYards + remYards
        else
            estYards = math.max(partialYards + remYards * 2.5, straightYards * 2.5)
        end
        if estYards > 0 then
            if ora and ora.RecordGeodesicWalkYards then
                ora:RecordGeodesicWalkYards(wFrom, wTo, estYards)
            end
            return estYards, true
        end
    elseif res.state == "no_path" then
        if ora and ora.RecordGeodesicWalkYards then
            ora:RecordGeodesicWalkYards(wFrom, wTo, false)
        end
        return false, true
    end
    return nil, false
end

function TerrainPathfinder:StepBranchJob(budgetMs)
    if self.activeJob then return false end
    local sliceBudget = budgetMs or self.BRANCH_BUDGET_MS
    local sliceStartMs = ClockMs()
    local sliceDeadline = sliceStartMs + sliceBudget
    local mapSurfaceOpen = (_G.WorldMapFrame and _G.WorldMapFrame.IsShown and _G.WorldMapFrame:IsShown() == true)
        or (_G.BattlefieldMapFrame and _G.BattlefieldMapFrame.IsShown and _G.BattlefieldMapFrame:IsShown() == true)
    local maxJobsPerSlice = mapSurfaceOpen and 1 or 2
    local jobsDone = 0
    local prof = CR.Profiler

    while jobsDone < maxJobsPerSlice do
        if jobsDone > 0 and ClockMs() >= sliceDeadline then break end
        local job = self.activeBranchJob
        if not job then
            if type(self.branchQueue) ~= "table" or #self.branchQueue == 0 then
                return false
            end
            local item = table.remove(self.branchQueue, 1)
            if not item then return false end
            local engine = GetEngine(item.instanceID)
            if not engine then
                self.branchQueue = {}
                return false
            end
            local inst = item.instanceID
            local wFrom = item.fromPos
            local wTo = item.toPos
            if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
                jobsDone = jobsDone + 1
                if #self.branchQueue == 0 then return false end
            else
            local fromArg = { instanceID = inst, x = wFrom.x, y = wFrom.y, z = item.fromZ or wFrom.z, indoors = item.indoors }
            local bTz, bUg = ResolveObservedTargetHint(wTo, wTo, inst, item.opts)
            local toArg = { instanceID = inst, x = wTo.x, y = wTo.y, z = bTz, preferUnderground = bUg }
            local bJob
            local function work()
                if bJob and bJob.deadline and ClockMs() >= bJob.deadline then
                    coroutine.yield()
                end
            end
            local isOverlay = (item.isOverlay == true)
            local isPreview = (item.isPreview == true)
            local isGhost = (item.isGhost == true)
            local branchAvoid = TerrainPathfinder:ComputeMobAvoidanceProfile(inst, wFrom, wTo, { faction = item.faction, level = item.rawLevel }, nil, engine)
            local bOpts = {
                style = branchAvoid.style,
                pathSafety = (not isGhost) and branchAvoid.pathSafety or nil,
                profile = (not isGhost) and item.faction or nil,
                level = (not isGhost) and item.level or nil,
                danger = (not isGhost) and nil or false,
                dangerOverrides = (not isGhost) and branchAvoid.dangerOverrides or nil,
                waterWalking = (item.waterWalking == true),
                swimFactor = item.swimFactor,
                walkingOrigin = fromArg,
                walkingGoal = toArg,
                quick = (not isOverlay),
            }
            if not isGhost and CR.Navigation and CR.Navigation.TravelNetwork then
                local bNet = CR.Navigation.TravelNetwork
                local hubs = {}
                if (item.faction == "Alliance" or item.faction == "Horde") and type(bNet.GetHostileHubs) == "function" then
                    for _, h in ipairs(bNet:GetHostileHubs(item.faction, inst) or {}) do
                        hubs[#hubs + 1] = h
                    end
                end
                if type(item.rawLevel) == "number" and item.rawLevel > 0 and type(bNet.GetEliteHazards) == "function" then
                    for _, h in ipairs(bNet:GetEliteHazards(inst, item.rawLevel) or {}) do
                        hubs[#hubs + 1] = h
                    end
                end
                if #hubs > 0 then
                    bOpts.avoidHubs = hubs
                end
            end
            bJob = {
                area = item.area,
                instanceID = inst,
                cacheKey = item.cacheKey,
                fromPos = wFrom,
                toPos = wTo,
                onReady = item.onReady,
                isOverlay = isOverlay,
                isPreview = isPreview,
                previewIdx = item.previewIdx,
                deadline = 0,
                cpuMs = 0,
                co = coroutine.create(function()
                    local res = engine.Route(inst, fromArg, toArg, bOpts, work)
                    if isOverlay then
                        local function overBudget()
                            return (bJob.cpuMs or 0) >= 35
                        end
                        if not IsUsableRouteResult(res) and not overBudget()
                            and not (type(res) == "table" and res.state == "unavailable" and (res.reason == "data" or res.reason == "unreachable"))
                        then
                            local hasHeightFn = type(engine.Height) == "function"
                            local function hasSurface(pt)
                                if not hasHeightFn then return true end
                                local okH, h = pcall(engine.Height, inst, pt, nil, work)
                                return okH and h ~= nil
                            end
                            local dx = (fromArg.x or 0) - (toArg.x or 0)
                            local dy = (fromArg.y or 0) - (toArg.y or 0)
                            local len = math.sqrt(dx * dx + dy * dy)
                            local ux = (len > 0.001) and (dx / len) or 1
                            local uy = (len > 0.001) and (dy / len) or 0
                            local workFrom = fromArg
                            if type(res) == "table" and res.state == "unavailable" and res.reason == "surface"
                                and (not hasHeightFn or not hasSurface(fromArg))
                            then
                                local originOffsets = {
                                    { -ux * 6, -uy * 6 },
                                    { -ux * 14, -uy * 14 },
                                    { -ux * 24, -uy * 24 },
                                    { -uy * 8, ux * 8 },
                                    { uy * 8, -ux * 8 },
                                    { -uy * 18, ux * 18 },
                                    { uy * 18, -ux * 18 },
                                }
                                for _, off in ipairs(originOffsets) do
                                    if overBudget() then break end
                                    work()
                                    local probeFrom = { instanceID = inst, x = fromArg.x + off[1], y = fromArg.y + off[2] }
                                    if hasSurface(probeFrom) then
                                        workFrom = probeFrom
                                        local probeRes = engine.Route(inst, probeFrom, toArg, CopyRouteOpts(bOpts, toArg, probeFrom, false), work)
                                        if IsUsableRouteResult(probeRes) then
                                            res = probeRes
                                            break
                                        end
                                        if type(probeRes) == "table" and probeRes.state == "no_path" then
                                            break
                                        end
                                    end
                                end
                            end
                            if not IsUsableRouteResult(res) and not overBudget() and toArg.z ~= nil then
                                work()
                                local probeTo = { instanceID = inst, x = toArg.x, y = toArg.y }
                                local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(bOpts, probeTo, workFrom, false), work)
                                if IsUsableRouteResult(probeRes) then
                                    res = probeRes
                                end
                            end
                            if not IsUsableRouteResult(res) and not overBudget() then
                                local ring1 = {
                                    { ux * 6, uy * 6 },
                                    { ux * 12, uy * 12 },
                                    { -uy * 8, ux * 8 },
                                    { uy * 8, -ux * 8 },
                                    { -ux * 8, -uy * 8 },
                                    { (ux - uy) * 10, (uy + ux) * 10 },
                                }
                                for _, off in ipairs(ring1) do
                                    if overBudget() then break end
                                    work()
                                    local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                                    if hasSurface(probeTo) then
                                        local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(bOpts, probeTo, workFrom, false), work)
                                        if IsUsableRouteResult(probeRes) then
                                            res = probeRes
                                            break
                                        end
                                    end
                                end
                            end
                            if not IsUsableRouteResult(res) and not overBudget() then
                                local ring2 = {
                                    { 18, 0 }, { -18, 0 }, { 0, 18 }, { 0, -18 },
                                    { 24, 24 }, { -24, 24 }, { 24, -24 }, { -24, -24 },
                                }
                                for _, off in ipairs(ring2) do
                                    if overBudget() then break end
                                    work()
                                    local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                                    if hasSurface(probeTo) then
                                        local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(bOpts, probeTo, workFrom, false), work)
                                        if IsUsableRouteResult(probeRes) then
                                            res = probeRes
                                            break
                                        end
                                    end
                                end
                            end
                        end
                        if IsUsableRouteResult(res) and not isGhost and self.AvoidHostileHubs then
                            local ovPreviewCb = nil
                            if item.isOverlay and type(item.onReady) == "function" then
                                ovPreviewCb = function(curRaw)
                                    local ovPreview = self:NormalizePath(curRaw, inst, wFrom, wTo)
                                    if #ovPreview >= 2 then
                                        item.onReady(item.area, ovPreview)
                                    end
                                end
                            end
                            local avoided = self:AvoidHostileHubs(res.path, wFrom, wTo, inst, item.faction, false, engine, bOpts, work, item.rawLevel, ovPreviewCb)
                            if type(avoided) == "table" and #avoided >= 2 then
                                res = { state = res.state, path = avoided, yards = res.yards }
                            end
                        end
                    elseif not IsUsableRouteResult(res)
                        and not (type(res) == "table" and res.state == "unavailable" and res.reason == "data")
                    then
                        -- Lightweight off-mesh endpoint recovery for secondary branches & preview legs
                        if toArg.z ~= nil then
                            work()
                            local probeTo = { instanceID = inst, x = toArg.x, y = toArg.y }
                            local probeRes = engine.Route(inst, fromArg, probeTo, CopyRouteOpts(bOpts, probeTo, fromArg, false), work)
                            if IsUsableRouteResult(probeRes) then
                                res = probeRes
                            end
                        end
                        if not IsUsableRouteResult(res) and (bJob.cpuMs or 0) < 15 then
                            local cardOffsets = {
                                { 10, 0 }, { -10, 0 }, { 0, 10 }, { 0, -10 },
                            }
                            for _, off in ipairs(cardOffsets) do
                                if (bJob.cpuMs or 0) >= 15 then break end
                                work()
                                local probeTo = { instanceID = inst, x = toArg.x + off[1], y = toArg.y + off[2] }
                                local probeRes = engine.Route(inst, fromArg, probeTo, CopyRouteOpts(bOpts, probeTo, fromArg, false), work)
                                if IsUsableRouteResult(probeRes) then
                                    res = probeRes
                                    break
                                end
                            end
                        end
                    end
                    return res
                end),
            }
            self.activeBranchJob = bJob
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("terrain.liveAStarStart")
            end
            job = bJob
            end
        end

        if not job then
            -- skipped invalid queue entry
        elseif coroutine.status(job.co) == "dead" then
            self.activeBranchJob = nil
            jobsDone = jobsDone + 1
        else
            local t0, m0 = prof and prof:Begin("TerrainPathfinder:StepBranchJob")
            local resStartMs = ClockMs()
            job.deadline = sliceDeadline
            local ok, res = coroutine.resume(job.co)
            job.cpuMs = (job.cpuMs or 0) + math.max(0, ClockMs() - resStartMs)
            if not ok then
                self.activeBranchJob = nil
                jobsDone = jobsDone + 1
                if prof and t0 then prof:End("TerrainPathfinder:StepBranchJob", t0, m0, "err") end
            elseif coroutine.status(job.co) == "dead" then
                self.activeBranchJob = nil
                jobsDone = jobsDone + 1
                local handled = false
                if IsUsableRouteResult(res) then
                    local norm = self:NormalizePath(res.path, job.instanceID, job.fromPos, job.toPos)
                    if #norm >= 2 then
                        handled = true
                        CachePut(job.cacheKey, norm)
                        if job.isOverlay then
                            self.activeOverlayPath = norm
                            self.activeOverlayFrom = job.fromPos
                            self._overlayFailedCount = nil
                            self._overlayFailedAt = nil
                            self._overlayFailedFrom = nil
                        end
                        local ora = CR.Navigation and CR.Navigation.TravelOracle
                        if ora and ora.RecordGeodesicWalkYards then
                            local polyLen = self:ComputePolylineLength(norm)
                            if polyLen and polyLen > 0 then
                                ora:RecordGeodesicWalkYards(job.fromPos, job.toPos, polyLen)
                            end
                        end
                        if type(job.onReady) == "function" then
                            local cb, areaRef, isOv, cKey = job.onReady, job.area, job.isOverlay, job.cacheKey
                            if CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive
                                and _G.C_Timer and type(_G.C_Timer.After) == "function"
                                and (ClockMs() - sliceStartMs) >= 0.55
                            then
                                _G.C_Timer.After(0, function()
                                    if (not isOv) or self.activeOverlayDestKey == cKey then
                                        cb(areaRef, norm)
                                    end
                                end)
                            else
                                cb(areaRef, norm)
                            end
                        end
                    end
                end
                if not handled and job.isOverlay then
                    self._overlayFailedCount = (self._overlayFailedCount or 0) + 1
                    self._overlayFailedAt = (_G.GetTime and _G.GetTime()) or 0
                    self._overlayFailedFrom = job.fromPos
                end
                if prof and t0 then prof:End("TerrainPathfinder:StepBranchJob", t0, m0, "done") end
            else
                if prof and t0 then prof:End("TerrainPathfinder:StepBranchJob", t0, m0, "yield") end
                return true
            end
        end

        if #self.branchQueue == 0 and not self.activeBranchJob then
            return false
        end
        if ClockMs() >= sliceDeadline then
            return true
        end
        local nextItem = self.branchQueue[1]
        local nextInst = (self.activeBranchJob and self.activeBranchJob.instanceID) or (nextItem and nextItem.instanceID)
        if self:GetActiveEngineName(nextInst) ~= "chrononav" then
            return true
        end
    end
    return (self.activeBranchJob ~= nil) or (#self.branchQueue > 0)
end

function TerrainPathfinder:RequestSecondaryBranchPaths(fromPos, areas, snapshot, onBranchReady)
    if type(self.branchQueue) == "table" and #self.branchQueue > 0 then
        local kept = {}
        for i = 1, #self.branchQueue do
            local it = self.branchQueue[i]
            if it and (it.isOverlay or it.isPreview or it.area == nil) then
                kept[#kept + 1] = it
            end
        end
        self.branchQueue = kept
    else
        self.branchQueue = {}
    end
    if self.activeBranchJob and self.activeBranchJob.area ~= nil then
        self.activeBranchJob = nil
    end
    if IsPlayerOnTaxi(snapshot) then
        return false
    end
    if not fromPos or type(areas) ~= "table" or #areas < 2 then
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    if not wFrom or type(wFrom.x) ~= "number" or type(wFrom.y) ~= "number" then
        return false
    end
    local inst = wFrom.instanceID or 1
    if not self:IsAvailable(inst) then
        return false
    end

    self._lastBranchAreas = areas
    self._lastBranchFrom = { x = wFrom.x, y = wFrom.y, instanceID = inst }
    self._lastBranchOnReady = onBranchReady

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local rawLevel = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local level = rawLevel or 1
    local isGhost = IsGhostSnapshot(snapshot)
    local waterWalking, swimFactor, waterTag = ResolveWaterOptions(snapshot, isGhost)
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local engine = GetEngine(inst)
    local isChronoNav = (self:GetActiveEngineName(inst) == "chrononav")

    local maxAreas = math.min(4, #areas)
    local queued = 0
    for idx = 2, maxAreas do
        local area = areas[idx]
        if area then
            local edgePt = (CR.Navigation.MapLines and CR.Navigation.MapLines.FindClosestOutlinePoint
                and CR.Navigation.MapLines:FindClosestOutlinePoint(area, fromPos)) or area.center
            local wTo = edgePt and ((net and net.ToWorldPos and net:ToWorldPos(edgePt)) or edgePt) or nil
            if wTo and type(wTo.x) == "number" and type(wTo.y) == "number" and (wTo.instanceID or inst) == inst then
                local destKey = self:ComputeDestKey(wTo, nil, snapshot, wFrom)
                local cacheKey = destKey and BuildPathCacheKey(bx, by, destKey) or string.format("%d:%d:%d:%.1f:%.1f", inst, bx, by, wTo.x, wTo.y)
                local cached = pathCache[cacheKey]
                if cached and #cached >= 2 then
                    if type(onBranchReady) == "function" then
                        onBranchReady(area, cached)
                    end
                else
                    local prePath = nil
                    local isUnifiedMacro = (CR.Navigation and CR.Navigation.TravelOracle
                        and CR.Navigation.TravelOracle.IsUnifiedMetricActive
                        and CR.Navigation.TravelOracle:IsUnifiedMetricActive(inst)) == true
                    if not isChronoNav and not isUnifiedMacro then
                        local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
                        if geoGraph and geoGraph.QueryPath then
                            local rep576 = snapshot and snapshot.reputations and snapshot.reputations[576]
                            local tmBlocked = (type(rep576) == "number" and rep576 < 0) or false
                            prePath = geoGraph:QueryPath(wFrom, wTo, { timbermawBlocked = tmBlocked, minYards = 55 })
                        end
                    end
                    if prePath and #prePath >= 2 then
                        CachePut(cacheKey, prePath)
                        if CR.Profiler and CR.Profiler.IncCounter then
                            CR.Profiler:IncCounter("terrain.branchPrebuiltHit")
                        end
                        if type(onBranchReady) == "function" then
                            onBranchReady(area, prePath)
                        end
                    elseif #self.branchQueue < 32 then
                        queued = queued + 1
                        self.branchQueue[#self.branchQueue + 1] = {
                            area = area,
                            instanceID = inst,
                            fromPos = wFrom,
                            toPos = wTo,
                            cacheKey = cacheKey,
                            faction = faction,
                            level = level,
                            rawLevel = rawLevel,
                            indoors = ResolveIndoorsFlag(wFrom),
                            fromZ = ResolvePlayerFromZ(self, fromPos, wFrom, inst),
                            waterWalking = waterWalking,
                            swimFactor = swimFactor,
                            isGhost = isGhost,
                            onReady = onBranchReady,
                        }
                    end
                end
            end
        end
    end

    if queued > 0 and #self.branchQueue > 0 and not self.activeJob then
        local sched = CR.BackgroundScheduler
        if not (sched and sched._onUpdateActive) then
            self:StepBranchJob(self.SYNC_FIRST_SLICE_MS or self.BRANCH_BUDGET_MS)
        end
    end
    return true
end

function TerrainPathfinder:RequestPreviewChainPaths(legs, snapshot, onLegReady)
    if type(self.branchQueue) == "table" and #self.branchQueue > 0 then
        local kept = {}
        for i = 1, #self.branchQueue do
            local it = self.branchQueue[i]
            if it and not it.isPreview then
                kept[#kept + 1] = it
            end
        end
        self.branchQueue = kept
    else
        self.branchQueue = {}
    end
    if self.activeBranchJob and self.activeBranchJob.isPreview then
        self.activeBranchJob = nil
    end
    if IsPlayerOnTaxi(snapshot) or type(legs) ~= "table" or #legs == 0 then
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local rawLevel = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local level = rawLevel or 1
    local isGhost = IsGhostSnapshot(snapshot)
    local waterWalking, swimFactor, waterTag = ResolveWaterOptions(snapshot, isGhost)
    local bucket = self.START_BUCKET_YARDS or 16
    local queued = 0

    for i = 1, #legs do
        local leg = legs[i]
        if leg and leg.fromPos and leg.toPos then
            local wFrom = (net and net.ToWorldPos and net:ToWorldPos(leg.fromPos)) or leg.fromPos
            local wTo = (net and net.ToWorldPos and net:ToWorldPos(leg.toPos)) or leg.toPos
            if wFrom and wTo and type(wFrom.x) == "number" and type(wFrom.y) == "number"
                and type(wTo.x) == "number" and type(wTo.y) == "number"
            then
                local inst = leg.instanceID or wFrom.instanceID or 1
                if inst == (wTo.instanceID or inst) and self:IsAvailable(inst) then
                    local engine = GetEngine(inst)
                    local avoid = self:ComputeMobAvoidanceProfile(inst, wFrom, wTo, snapshot, nil, engine)
                    local fbx = math.floor(wFrom.x / bucket)
                    local fby = math.floor(wFrom.y / bucket)
                    local tbx = math.floor(wTo.x / bucket)
                    local tby = math.floor(wTo.y / bucket)
                    local cacheKey = string.format("%d:%d:%d:%d:%d:%s:%s%s:preview", inst, fbx, fby, tbx, tby, avoid.style, faction, waterTag)
                    local cached = pathCache[cacheKey]
                    if cached and #cached >= 2 then
                        if type(onLegReady) == "function" then
                            onLegReady(leg.idx or i, cached)
                        end
                    elseif #self.branchQueue < 32 then
                        local legIdx = leg.idx or i
                        queued = queued + 1
                        self.branchQueue[#self.branchQueue + 1] = {
                            area = nil,
                            isPreview = true,
                            previewIdx = legIdx,
                            isGhost = isGhost,
                            instanceID = inst,
                            fromPos = wFrom,
                            toPos = wTo,
                            cacheKey = cacheKey,
                            faction = faction,
                            level = level,
                            rawLevel = rawLevel,
                            waterWalking = waterWalking,
                            swimFactor = swimFactor,
                            onReady = function(_, pts)
                                if type(onLegReady) == "function" then
                                    onLegReady(legIdx, pts)
                                end
                            end,
                        }
                    end
                end
            end
        end
    end

    if queued > 0 and not self.activeJob then
        local sched = CR.BackgroundScheduler
        if not (sched and sched._onUpdateActive) then
            self:StepBranchJob(self.SYNC_FIRST_SLICE_MS or self.BRANCH_BUDGET_MS)
        end
    end
    return true
end

function TerrainPathfinder:RequestOverlayPath(fromPos, toPos, snapshot, onReady)
    if IsPlayerOnTaxi(snapshot) then
        return false
    end
    if not fromPos or not toPos or type(onReady) ~= "function" then
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
        return false
    end
    local inst = wFrom.instanceID or 1
    if inst ~= (wTo.instanceID or 1) or not self:IsAvailable(inst) then
        return false
    end

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local rawLevel = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
    local level = rawLevel or 1
    local isGhost = IsGhostSnapshot(snapshot)
    local waterWalking, swimFactor, waterTag = ResolveWaterOptions(snapshot, isGhost)
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local engine = GetEngine(inst)
    local avoid = self:ComputeMobAvoidanceProfile(inst, wFrom, wTo, snapshot, nil, engine)
    local levelTag = rawLevel and (":L" .. tostring(math.floor(rawLevel))) or ""
    local ps = avoid.pathSafety or 0.5
    local psTag = (not isGhost and math.abs(ps - 0.5) > 0.01)
        and (":ps" .. tostring(math.floor(ps * 100 + 0.5))) or ""
    local fromIndoors = ResolveIndoorsFlag(fromPos)
    local ovFromZ = ResolvePlayerFromZ(self, fromPos, wFrom, inst)
    local indTag = ""
    if fromIndoors == true then
        indTag = ":in1" .. (type(ovFromZ) == "number" and (":z" .. tostring(math.floor(ovFromZ / 5 + 0.5))) or "")
    elseif fromIndoors == false then
        indTag = ":in0"
    end
    local cacheKey = string.format("%d:%d:%d:%.1f:%.1f:%s:%s%s%s%s%s:overlay", inst, bx, by, wTo.x, wTo.y, avoid.style, faction, levelTag, waterTag, psTag, indTag)
    self.activeOverlayTo = wTo
    self.activeOverlayFrom = wFrom
    self.activeOverlayOnReady = onReady
    self.activeOverlayDestKey = cacheKey
    local cached = pathCache[cacheKey]
    if cached and #cached >= 2 then
        self.activeOverlayPath = cached
        onReady(cached)
        return true
    end

    if self.activeBranchJob and self.activeBranchJob.isOverlay then
        if self.activeBranchJob.cacheKey == cacheKey then
            self.activeBranchJob.onReady = function(_, pathPts)
                onReady(pathPts)
            end
            return true
        end
        self.activeBranchJob = nil
    end

    if type(self.branchQueue) == "table" and #self.branchQueue > 0 then
        local kept = {}
        for i = 1, #self.branchQueue do
            local it = self.branchQueue[i]
            if it and not it.isOverlay then
                kept[#kept + 1] = it
            end
        end
        self.branchQueue = kept
    end

    if #self.branchQueue < 32 then
        table.insert(self.branchQueue, 1, {
            area = nil,
            isOverlay = true,
            isGhost = isGhost,
            instanceID = inst,
            fromPos = wFrom,
            toPos = wTo,
            cacheKey = cacheKey,
            faction = faction,
            level = level,
            rawLevel = rawLevel,
            indoors = fromIndoors,
            fromZ = ovFromZ,
            waterWalking = waterWalking,
            swimFactor = swimFactor,
            onReady = function(_, pathPts)
                onReady(pathPts)
            end,
        })
        if not self.activeJob then
            local sched = CR.BackgroundScheduler
            if sched and sched._onUpdateActive and sched.AcquireSlice then
                if not (CR.EventBus and CR.EventBus._inDispatchPlan == true) then
                    local canSync, syncBudget = sched:AcquireSlice("terrain", self:GetSliceBudget("terrain", math.min(2.0, self.BUDGET_MS)))
                    if canSync then
                        self:StepBranchJob(syncBudget)
                    end
                end
            else
                self:StepBranchJob(self.SYNC_FIRST_SLICE_MS or self.BUDGET_MS)
            end
        end
    end
    return true
end

function TerrainPathfinder:CheckOverlayOffPath(wPlayer, snapshot)
    if not wPlayer or not self.activeOverlayTo or not self.activeOverlayOnReady
        or (snapshot and snapshot.onTaxi)
        or self.activeJob
        or (self.activeBranchJob and self.activeBranchJob.isOverlay)
        or (_G.InCombatLockdown and _G.InCombatLockdown())
    then
        return false
    end
    local inst = wPlayer.instanceID or 1
    if inst ~= (self.activeOverlayTo.instanceID or 1) or not self:IsAvailable(inst) then
        return false
    end
    local now = (_G.GetTime and _G.GetTime()) or 0
    local needReplan = false
    local dist = 0
    if self.activeOverlayPath and #self.activeOverlayPath >= 2 then
        dist = self:DistanceToPolyline(wPlayer, self.activeOverlayPath)
        needReplan = (dist > self.OFF_PATH_YARDS)
    else
        if (self._overlayFailedCount or 0) >= 1 then
            local elapsed = now - (self._overlayFailedAt or 0)
            local failWait = ((self._overlayFailedCount or 0) >= 2) and 15.0 or 4.0
            local farMoved = (not self._overlayFailedFrom) or Dist2D(wPlayer, self._overlayFailedFrom) >= 60
            if elapsed < failWait and not farMoved then
                return false
            end
        end
        local hfOv = (CR.BackgroundScheduler and CR.BackgroundScheduler.GetHeadroomFactor and CR.BackgroundScheduler:GetHeadroomFactor()) or 0
        local minOvMove = (hfOv > 0) and 15 or 25
        needReplan = (not self.activeOverlayFrom) or (Dist2D(wPlayer, self.activeOverlayFrom) >= minOvMove)
    end
    if not needReplan then
        return false
    end
    local cooldown = self.OFF_PATH_REPLAN_COOLDOWN or 2.5
    local minMove = self.OFF_PATH_MIN_MOVE_YARDS or 18
    if now > 0 and self._lastOverlayOffPathAt and (now - self._lastOverlayOffPathAt) < cooldown
        and dist <= (self.OFF_PATH_YARDS * 2.2)
        and (not self._lastOverlayOffPathFrom or Dist2D(wPlayer, self._lastOverlayOffPathFrom) < minMove)
    then
        return false
    end
    self._lastOverlayOffPathAt = now
    self._lastOverlayOffPathFrom = { x = wPlayer.x, y = wPlayer.y, instanceID = wPlayer.instanceID }
    return self:RequestOverlayPath(wPlayer, self.activeOverlayTo, snapshot, self.activeOverlayOnReady)
end

function TerrainPathfinder:CheckOffPath(playerPos, snapshot, onReady)
    if not playerPos or IsPlayerOnTaxi(snapshot) or self.activeJob then return false end
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("TerrainPathfinder:CheckOffPath")
    local function finishCheck(ret)
        if prof and t0 then
            prof:End("TerrainPathfinder:CheckOffPath", t0, m0)
        end
        return ret
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPlayer = (net and net.ToWorldPos and net:ToWorldPos(playerPos)) or playerPos
    if not wPlayer or type(wPlayer.x) ~= "number" or type(wPlayer.y) ~= "number" then return finishCheck(false) end
    self:UpdateTrackedPlayerZ(wPlayer)
    if self.activeTo and self.activePath then
        if (wPlayer.instanceID or 1) == (self.activeTo.instanceID or 1) then
            local dist = self:DistanceToPolyline(wPlayer, self.activePath)
            local floorChanged = false
            if self.activeDestKey and self.activeDestKey:find(":in1:z", 1, true) then
                local curDestKey = self:ComputeDestKey(self.activeTo, self.activeOpts, snapshot, wPlayer)
                local prevZTag = self.activeDestKey:match(":in1:z(%-?%d+)")
                local curZTag = curDestKey and curDestKey:match(":in1:z(%-?%d+)")
                if prevZTag and curZTag and prevZTag ~= curZTag then
                    floorChanged = true
                end
            end
            if dist > self.OFF_PATH_YARDS or floorChanged then
                local now = (_G.GetTime and _G.GetTime()) or 0
                local cooldown = self.OFF_PATH_REPLAN_COOLDOWN or 2.5
                local minMove = self.OFF_PATH_MIN_MOVE_YARDS or 18
                if not (self.activeDestKey and self._lastOffPathDestKey == self.activeDestKey
                    and now > 0 and self._lastOffPathAt and (now - self._lastOffPathAt) < cooldown
                    and dist <= (self.OFF_PATH_YARDS * 2.2)
                    and (not self._lastOffPathFrom or Dist2D(wPlayer, self._lastOffPathFrom) < minMove))
                then
                    local prevDestKey = self.activeDestKey
                    local nextStreak = (self._lastOffPathDestKey == prevDestKey) and ((self._offPathStreak or 0) + 1) or 1
                    self._lastOffPathDestKey = prevDestKey
                    self._lastOffPathAt = now
                    self._lastOffPathFrom = { x = wPlayer.x, y = wPlayer.y, instanceID = wPlayer.instanceID }
                    self._offPathStreak = nextStreak
                    local reqOpts = self.activeOpts
                    if nextStreak >= 2 then
                        local copy = {}
                        if type(reqOpts) == "table" then
                            for k, v in pairs(reqOpts) do copy[k] = v end
                        end
                        copy.preferBalancedOffRoad = true
                        reqOpts = copy
                    end
                    local cb = onReady or self.activeOnReady
                    local started = self:RequestPath(wPlayer, self.activeTo, snapshot, reqOpts, cb)
                    if started then
                        -- Keep streak tracking attached across relaxed off-road replan
                        self._lastOffPathDestKey = (self.activeJob and self.activeJob.destKey) or self.activeDestKey or prevDestKey
                        self._lastOffPathAt = now
                        self._lastOffPathFrom = { x = wPlayer.x, y = wPlayer.y, instanceID = wPlayer.instanceID }
                        self._offPathStreak = nextStreak
                        return finishCheck(true)
                    end
                end
            end
        end
        return finishCheck(self:CheckOverlayOffPath(wPlayer, snapshot))
    end
    local branchInst = wPlayer.instanceID or 1
    if self:GetActiveEngineName(branchInst) == "chrononav"
        and self._lastBranchAreas and self._lastBranchFrom and self._lastBranchOnReady
        and not (self.activeBranchJob and self.activeBranchJob.area ~= nil)
    then
        local nowB = (_G.GetTime and _G.GetTime()) or 0
        local hfB = (CR.BackgroundScheduler and CR.BackgroundScheduler.GetHeadroomFactor and CR.BackgroundScheduler:GetHeadroomFactor()) or 0
        local branchCd = (hfB > 0) and 6.0 or 8.0
        local branchDist = (hfB > 0) and 90 or 120
        if (not self._lastBranchReplanAt or nowB == 0 or (nowB - self._lastBranchReplanAt) >= branchCd)
            and Dist2D(wPlayer, self._lastBranchFrom) >= branchDist
        then
            local needBranchReplan = false
            local maxCheck = math.min(4, #self._lastBranchAreas)
            for bi = 2, maxCheck do
                local ba = self._lastBranchAreas[bi]
                if ba and (type(ba._smartBranchPath) ~= "table" or #ba._smartBranchPath < 2
                    or self:DistanceToPolyline(wPlayer, ba._smartBranchPath) > 65)
                then
                    needBranchReplan = true
                    break
                end
            end
            if needBranchReplan then
                self._lastBranchReplanAt = nowB
                self:RequestSecondaryBranchPaths(wPlayer, self._lastBranchAreas, snapshot, self._lastBranchOnReady)
            end
        end
    end
    if not self.activePath and self._pendingCombatRetry
        and not (_G.InCombatLockdown and _G.InCombatLockdown())
    then
        if self:OnCombatEnd(wPlayer, snapshot) then
            return finishCheck(true)
        end
    end
    if not self.activePath and self.lastRequestedTo and self.lastRequestedOnReady
        and not (_G.InCombatLockdown and _G.InCombatLockdown())
    then
        local inst = wPlayer.instanceID or 1
        if inst == (self.lastRequestedTo.instanceID or 1) and self:IsAvailable(inst) then
            local curDestKey = self:ComputeDestKey(self.lastRequestedTo, self.lastRequestedOpts, snapshot, wPlayer)
            local blockedByFail = false
            if self._failedDestKey and self._failedDestKey == curDestKey and (self._failedCount or 0) >= 2 then
                local now = (_G.GetTime and _G.GetTime()) or 0
                local elapsed = now - (self._failedAt or 0)
                local farMoved = (not self._failedFrom) or Dist2D(wPlayer, self._failedFrom) >= 90
                if elapsed < 25.0 or not farMoved then
                    blockedByFail = true
                end
            end
            local moved = (self._failedCount == nil) or (not self.lastAttemptFrom) or Dist2D(wPlayer, self.lastAttemptFrom) >= 12
            if not blockedByFail and moved then
                if self:RequestPath(wPlayer, self.lastRequestedTo, snapshot, self.lastRequestedOpts, onReady or self.lastRequestedOnReady) then
                    return finishCheck(true)
                end
            end
        end
    end
    return finishCheck(self:CheckOverlayOffPath(wPlayer, snapshot))
end

function TerrainPathfinder:ResolveTerrainHeight(pos, allowEngineLoad)
    if not pos then return nil, nil end
    if type(pos.z) == "number" and pos.z == pos.z and (math.abs(pos.z) > 1e-4 or pos._explicitZ) then
        return pos.z, "explicit"
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    if not wPos or type(wPos.x) ~= "number" or type(wPos.y) ~= "number" then
        return nil, nil
    end
    if type(wPos.z) == "number" and wPos.z == wPos.z and (math.abs(wPos.z) > 1e-4 or wPos._explicitZ) then
        return wPos.z, "explicit"
    end
    local inst = wPos.instanceID or pos.instanceID or 1
    self._heightCache = self._heightCache or {}
    self._heightOrder = self._heightOrder or {}
    local cKey = string.format("%d:%d:%d", inst, math.floor(wPos.x / 16 + 0.5), math.floor(wPos.y / 16 + 0.5))
    local function cachePut(val, src)
        if self._heightCache[cKey] == nil then
            self._heightOrder[#self._heightOrder + 1] = cKey
            if #self._heightOrder > 512 then
                local old = table.remove(self._heightOrder, 1)
                if old then self._heightCache[old] = nil end
            end
        end
        self._heightCache[cKey] = { z = val, src = src }
    end

    local cached = self._heightCache[cKey]
    if cached ~= nil then
        if type(cached) == "table" then
            if cached.src == "engine" then
                return cached.z, "engine"
            elseif cached.src == "engine_miss" then
                if allowEngineLoad == true then
                    return nil, nil
                end
            elseif cached.src == "coarse_geo" and allowEngineLoad ~= true then
                return cached.z, "coarse_geo"
            elseif cached.src == "coarse_miss" and allowEngineLoad ~= true then
                return nil, nil
            end
        elseif cached == false then
            if allowEngineLoad == true then return nil, nil end
        elseif type(cached) == "number" and allowEngineLoad ~= true then
            return cached, "coarse_geo"
        end
    end

    if allowEngineLoad == true then
        local engine = GetEngine(inst)
        if engine and type(engine.Height) == "function" then
            local ok, z = pcall(engine.Height, inst, { x = wPos.x, y = wPos.y })
            if ok and type(z) == "number" and z == z and z ~= math.huge and z ~= -math.huge then
                cachePut(z, "engine")
                return z, "engine"
            end
        end
        local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
        if geoGraph and geoGraph.QueryNearestHeight then
            local preZ = geoGraph:QueryNearestHeight(wPos, 25)
            if type(preZ) == "number" then
                cachePut(preZ, "coarse_geo")
                return preZ, "coarse_geo"
            end
        end
        cachePut(nil, "engine_miss")
        return nil, nil
    end

    local geoGraph = CR.Navigation and CR.Navigation.GeodesicGraph
    if geoGraph and geoGraph.QueryNearestHeight then
        local preZ = geoGraph:QueryNearestHeight(wPos, 25)
        if type(preZ) == "number" then
            cachePut(preZ, "coarse_geo")
            return preZ, "coarse_geo"
        end
    end
    cachePut(nil, "coarse_miss")
    return nil, nil
end

function TerrainPathfinder:ResolveElevationDelta(fromPos, toPos, path, noSyncEngineLoad)
    local allowLoad = (noSyncEngineLoad ~= true)
    if not fromPos or not toPos then return nil, nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wFrom.y) ~= "number"
        or type(wTo.x) ~= "number" or type(wTo.y) ~= "number"
    then
        return nil, nil
    end
    if (wFrom.instanceID or 1) ~= (wTo.instanceID or 1) then
        return nil, nil
    end
    local dist2D = Dist2D(wFrom, wTo)
    if dist2D > (self.ELEVATION_MAX_DIST_YARDS or 600) then
        return nil, nil
    end

    local pathFirstZ, pathFirstIdx = nil, nil
    local pathLastZ, pathLastIdx = nil, nil
    if type(path) == "table" and #path >= 2 then
        local maxFirst = math.min(#path, 3)
        for i = 1, maxFirst do
            local pt = path[i]
            if pt and type(pt.z) == "number" and pt.z == pt.z and Dist2D(wFrom, pt) <= 30 then
                pathFirstZ = pt.z
                pathFirstIdx = i
                break
            end
        end
        local minLast = math.max(1, #path - 2)
        for j = #path, minLast, -1 do
            local pt = path[j]
            if pt and type(pt.z) == "number" and pt.z == pt.z and Dist2D(wTo, pt) <= 30 then
                pathLastZ = pt.z
                pathLastIdx = j
                break
            end
        end
    end

    local fromZ, fromSrc = nil, nil
    if type(fromPos.z) == "number" and fromPos.z == fromPos.z and (math.abs(fromPos.z) > 1e-4 or fromPos._explicitZ) then
        fromZ, fromSrc = fromPos.z, "exact"
    elseif type(wFrom.z) == "number" and wFrom.z == wFrom.z and (math.abs(wFrom.z) > 1e-4 or wFrom._explicitZ) then
        fromZ, fromSrc = wFrom.z, "exact"
    elseif pathFirstZ ~= nil then
        fromZ, fromSrc = pathFirstZ, "path"
    else
        fromZ, fromSrc = self:ResolveTerrainHeight(wFrom, allowLoad)
    end

    local toZ, toSrc = nil, nil
    if type(toPos.z) == "number" and toPos.z == toPos.z and (math.abs(toPos.z) > 1e-4 or toPos._explicitZ) then
        toZ, toSrc = toPos.z, "exact"
    elseif type(wTo.z) == "number" and wTo.z == wTo.z and (math.abs(wTo.z) > 1e-4 or wTo._explicitZ) then
        toZ, toSrc = wTo.z, "exact"
    elseif pathLastZ ~= nil and (pathLastIdx ~= pathFirstIdx or fromSrc ~= "path") then
        toZ, toSrc = pathLastZ, "path"
    else
        toZ, toSrc = self:ResolveTerrainHeight(wTo, allowLoad)
    end

    if type(fromZ) ~= "number" or type(toZ) ~= "number" then
        return nil, nil
    end
    if (fromSrc == "coarse_geo") ~= (toSrc == "coarse_geo") then
        return nil, nil
    end
    if fromSrc == "coarse_geo" and dist2D < 60 then
        return nil, nil
    end
    if fromSrc == "exact" and toSrc == "path" and pathFirstZ ~= nil and math.abs(fromZ - pathFirstZ) >= 6 then
        local dzCand = toZ - fromZ
        local pathDz = pathLastZ - pathFirstZ
        if (dzCand > 0 and pathDz <= 0) or (dzCand < 0 and pathDz >= 0) then
            return nil, nil
        end
    end

    local dz = toZ - fromZ
    local thresh = self.ELEVATION_THRESHOLD_YARDS or 8
    if dz >= thresh then
        return "up", dz
    elseif dz <= -thresh then
        return "down", dz
    end
    return nil, dz
end

function TerrainPathfinder:GetSliceBudget(kind, baseBudget)
    local sched = CR.BackgroundScheduler
    if sched and sched.GetAdaptiveBudgetMs then
        return sched:GetAdaptiveBudgetMs(kind, baseBudget)
    end
    return baseBudget
end

TerrainPathfinder._origMeasureFn = TerrainPathfinder.MeasureGeodesicWalkYards
TerrainPathfinder._origRequestOverlayFn = TerrainPathfinder.RequestOverlayPath

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    if f.SetScript then
        f:SetScript("OnUpdate", function()
            local sched = CR.BackgroundScheduler
            if TerrainPathfinder.activeJob then
                local wantMain = TerrainPathfinder:GetSliceBudget("terrain", TerrainPathfinder.BUDGET_MS)
                local canRun, effBudget = true, wantMain
                if sched and sched.AcquireSlice then
                    canRun, effBudget = sched:AcquireSlice("terrain", wantMain)
                end
                if canRun then
                    local tStart = ClockMs()
                    TerrainPathfinder:StepActiveJob(effBudget)
                    -- Same-frame remaining-budget spillover (yellow -> blue) when CPU headroom exists
                    if not TerrainPathfinder.activeJob
                        and (TerrainPathfinder.activeBranchJob or #TerrainPathfinder.branchQueue > 0)
                        and sched and sched.GetHeadroomFactor and sched:GetHeadroomFactor() > 0
                    then
                        local rem = effBudget - (ClockMs() - tStart)
                        if rem >= 1.0 then
                            local isOverlayNext = (TerrainPathfinder.activeBranchJob and TerrainPathfinder.activeBranchJob.isOverlay == true)
                                or (TerrainPathfinder.branchQueue[1] and TerrainPathfinder.branchQueue[1].isOverlay == true)
                            local wantKind = isOverlayNext and "terrain" or "terrain_branch"
                            local wantBase = isOverlayNext and TerrainPathfinder.BUDGET_MS or TerrainPathfinder.BRANCH_BUDGET_MS
                            local wantBranch = TerrainPathfinder:GetSliceBudget(wantKind, wantBase)
                            TerrainPathfinder:StepBranchJob(math.min(rem, wantBranch))
                        end
                    end
                end
            elseif TerrainPathfinder.activeBranchJob or #TerrainPathfinder.branchQueue > 0 then
                local isOverlayNext = (TerrainPathfinder.activeBranchJob and TerrainPathfinder.activeBranchJob.isOverlay == true)
                    or (TerrainPathfinder.branchQueue[1] and TerrainPathfinder.branchQueue[1].isOverlay == true)
                local wantKind = isOverlayNext and "terrain" or "terrain_branch"
                local wantBase = isOverlayNext and TerrainPathfinder.BUDGET_MS or TerrainPathfinder.BRANCH_BUDGET_MS
                local wantBudget = TerrainPathfinder:GetSliceBudget(wantKind, wantBase)
                local canRun, effBudget = true, wantBudget
                if sched and sched.AcquireSlice then
                    canRun, effBudget = sched:AcquireSlice(wantKind, wantBudget)
                end
                if canRun then
                    TerrainPathfinder:StepBranchJob(effBudget)
                end
            end
        end)
    end
    TerrainPathfinder.frame = f
end
