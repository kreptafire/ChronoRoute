-- Lightweight rolling performance & spike telemetry persisted into ChronoRouteDB.perfLog (/cr perf).
local _, CR = ...
CR = CR or _G.ChronoRoute

local Profiler = {}
CR.Profiler = Profiler

Profiler.SPIKE_THRESHOLD_MS = 6.0
Profiler.LIVE_ALERT_THRESHOLD_MS = 16.0
Profiler.LIVE_ALERT_COOLDOWN_SEC = 5.0
Profiler.MAX_SPIKES = 40
Profiler.MAX_EVENTS = 40
Profiler.MAX_TIMELINE = 60
Profiler._lastLiveAlertAt = 0

local ClockMs = CR.ClockMs

local function MemKB()
    if _G.collectgarbage then
        local ok, kb = pcall(_G.collectgarbage, "count")
        if ok and type(kb) == "number" then
            return kb
        end
    end
    return nil
end

local function NowTime()
    return (_G.GetTime and _G.GetTime()) or 0
end

local function InCombatNow()
    return (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
end

local function Round2(v)
    return math.floor((v or 0) * 100 + 0.5) / 100
end

local function Round1(v)
    return math.floor((v or 0) * 10 + 0.5) / 10
end

local function CountKeys(t)
    if type(t) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function Profiler:IsEnabled()
    if CR.Config and CR.Config.Get and CR.Config.db and CR.Config:Get("perfMonitor") == false then
        return false
    end
    return true
end

function Profiler:EnsureStore()
    local db = (CR.Config and CR.Config.db) or _G.ChronoRouteDB
    if type(db) == "table" then
        if type(db.perfLog) ~= "table" then
            db.perfLog = { stats = {}, counters = {}, recentSpikes = {}, recentEvents = {}, memTimeline = {} }
        end
        db.perfLog.stats = db.perfLog.stats or {}
        db.perfLog.counters = db.perfLog.counters or {}
        db.perfLog.recentSpikes = db.perfLog.recentSpikes or {}
        db.perfLog.recentEvents = db.perfLog.recentEvents or {}
        db.perfLog.memTimeline = db.perfLog.memTimeline or {}
        self._fallbackStore = nil
        return db.perfLog
    end
    if not self._fallbackStore then
        self._fallbackStore = { stats = {}, counters = {}, recentSpikes = {}, recentEvents = {}, memTimeline = {} }
    end
    return self._fallbackStore
end

function Profiler:Reset()
    local store = self:EnsureStore()
    store.stats = {}
    store.counters = {}
    store.recentSpikes = {}
    store.recentEvents = {}
    store.memTimeline = {}
end

function Profiler:IncCounter(name, delta)
    if not name or not self:IsEnabled() then return end
    local store = self:EnsureStore()
    store.counters[name] = (store.counters[name] or 0) + (delta or 1)
end

function Profiler:SetGauge(name, val)
    if not name or not self:IsEnabled() then return end
    local store = self:EnsureStore()
    store.counters[name] = val
end

function Profiler:CollectCacheSizes()
    local out = {}
    local ora = CR.Navigation and CR.Navigation.TravelOracle
    if ora and ora.GetCacheStats then
        out.oracle = ora:GetCacheStats()
    end
    local geo = CR.Navigation and CR.Navigation.GeodesicGraph
    if geo and geo.GetCacheStats then
        out.geodesic = geo:GetCacheStats()
    end
    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    if tp and tp.GetCacheStats then
        out.terrain = tp:GetCacheStats()
    end
    local oag = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    if oag then
        out.guidance = {
            entitySpawn = CountKeys(oag._entitySpawnCache),
            questSpawn = CountKeys(oag._questSpawnCache),
            reqSource = CountKeys(oag._reqSourceCache),
            itemSource = CountKeys(oag._itemSourceCache),
        }
    end
    local ml = CR.Navigation and CR.Navigation.MapLines
    if ml then
        local pooled = 0
        for _, poolName in ipairs({
            "worldPool", "worldAreaPool", "worldFillPool", "worldBranchPool",
            "battlefieldPool", "battlefieldAreaPool", "battlefieldFillPool", "battlefieldBranchPool",
            "minimapPool", "minimapAreaPool", "minimapFillPool", "minimapBranchPool",
            "worldOverlayPool", "battlefieldOverlayPool", "minimapOverlayPool",
        }) do
            local p = ml[poolName]
            if type(p) == "table" then pooled = pooled + #p end
        end
        out.maplines = { pooledWidgets = pooled }
    end
    return out
end

function Profiler:SampleSessionHealth(reason)
    if not self:IsEnabled() then return nil end
    local store = self:EnsureStore()
    local sched = CR.BackgroundScheduler
    local sample = {
        t = Round1(NowTime()),
        memKB = Round1(MemKB() or 0),
        frameEmaMs = sched and Round2(sched.emaFrameMs or 0) or 0,
        inCombat = InCombatNow(),
        reason = reason or "periodic",
        caches = self:CollectCacheSizes(),
    }
    local tl = store.memTimeline
    tl[#tl + 1] = sample
    while #tl > self.MAX_TIMELINE do
        table.remove(tl, 1)
    end
    return sample
end

function Profiler:Begin(label, trackMem)
    if not label or not self:IsEnabled() then
        return nil, nil
    end
    return ClockMs(), trackMem and MemKB() or nil
end

function Profiler:End(label, t0, m0, detail)
    if not t0 then
        return 0, 0
    end
    local ms = math.max(0, ClockMs() - t0)
    local kb = 0
    if m0 then
        local m1 = MemKB()
        if m1 then
            kb = m1 - m0
        end
    end

    local store = self:EnsureStore()
    local st = store.stats[label]
    if not st then
        st = { calls = 0, totalMs = 0, maxMs = 0, lastMs = 0, totalKB = 0, maxKB = 0 }
        store.stats[label] = st
    end
    st.calls = st.calls + 1
    st.totalMs = Round2(st.totalMs + ms)
    st.lastMs = Round2(ms)
    if ms > st.maxMs then
        st.maxMs = Round2(ms)
    end
    if kb > 0 then
        st.totalKB = Round1(st.totalKB + kb)
        if kb > st.maxKB then
            st.maxKB = Round1(kb)
        end
    end

    if ms >= self.SPIKE_THRESHOLD_MS then
        local inCombat = InCombatNow()
        local curKB = m0 and Round1(m0 + kb) or 0
        local spikes = store.recentSpikes
        spikes[#spikes + 1] = {
            t = Round1(NowTime()),
            label = label,
            ms = Round2(ms),
            kb = Round1(kb),
            memKB = curKB,
            inCombat = inCombat,
            detail = detail,
        }
        while #spikes > self.MAX_SPIKES do
            table.remove(spikes, 1)
        end
        if ms >= self.LIVE_ALERT_THRESHOLD_MS
            and CR.Config and CR.Config.Get
            and (CR.Config:Get("debug") == true or CR.Config:Get("perfLiveAlerts") == true)
        then
            local now = NowTime()
            if (now - (self._lastLiveAlertAt or 0)) >= self.LIVE_ALERT_COOLDOWN_SEC and CR.Print then
                self._lastLiveAlertAt = now
                CR:Print(string.format("|cffff9900[PERF SPIKE]|r %s %.2fms (+%.1fKB) combat=%s%s",
                    tostring(label), ms, kb, tostring(inCombat),
                    detail and (" [" .. tostring(detail) .. "]") or ""))
            end
        end
    end

    return ms, kb
end

function Profiler:RecordEvent(event, action, ms, kb)
    if not self:IsEnabled() then return end
    local store = self:EnsureStore()
    local events = store.recentEvents
    events[#events + 1] = {
        t = Round1(NowTime()),
        event = tostring(event or ""),
        action = tostring(action or ""),
        ms = Round2(ms or 0),
        kb = Round1(kb or 0),
        inCombat = InCombatNow(),
    }
    while #events > self.MAX_EVENTS do
        table.remove(events, 1)
    end
end

function Profiler:PrintSummary(printFn, section)
    local out = printFn or function(...)
        if CR and CR.Print then
            CR:Print(...)
        end
    end
    local sec = type(section) == "string" and section:lower() or "summary"
    local store = self:EnsureStore()
    local curMemKB = Round1(MemKB() or 0)

    if sec == "caches" or sec == "mem" then
        local c = self:CollectCacheSizes()
        out(string.format("Memory: %.1fKB (%.2fMB) | timeline samples=%d", curMemKB, curMemKB / 1024, #(store.memTimeline or {})))
        if c.oracle then
            out(string.format("  TravelOracle: apsp=%d est=%d geoWalk=%d flightCtx=%d",
                c.oracle.apsp or 0, c.oracle.est or 0, c.oracle.geoWalk or 0, c.oracle.flightCtx or 0))
        end
        if c.geodesic then
            out(string.format("  GeodesicGraph: memo=%d", c.geodesic.memo or 0))
        end
        if c.terrain then
            local e = c.terrain.engine
            out(string.format("  TerrainPathfinder: paths=%d heights=%d mobOvr=%d branchQ=%d",
                c.terrain.paths or 0, c.terrain.heights or 0, c.terrain.mobOverrides or 0, c.terrain.branchQueue or 0))
            if e then
                out(string.format("  LibAPRNav engine: regions=%d zones=%d spawns=%d graphs=%d details=%d grids=%d",
                    e.regions or 0, e.zones or 0, e.spawns or 0, e.graphs or 0, e.details or 0, e.grids or 0))
            end
        end
        if c.guidance then
            out(string.format("  Guidance: entity=%d quest=%d reqSrc=%d itemSrc=%d",
                c.guidance.entitySpawn or 0, c.guidance.questSpawn or 0, c.guidance.reqSource or 0, c.guidance.itemSource or 0))
        end
        if c.maplines then
            out(string.format("  MapLines: pooledWidgets=%d", c.maplines.pooledWidgets or 0))
        end
        local tl = store.memTimeline or {}
        if #tl >= 2 then
            local first, last = tl[1], tl[#tl]
            out(string.format("  Heap drift: %.1fKB -> %.1fKB (%+.1fKB over %.0fs)",
                first.memKB or 0, last.memKB or 0, (last.memKB or 0) - (first.memKB or 0),
                math.max(0, (last.t or 0) - (first.t or 0))))
        end
        return
    end

    if sec == "counters" then
        local keys = {}
        for k in pairs(store.counters or {}) do keys[#keys + 1] = k end
        table.sort(keys)
        out(string.format("Perf counters (%d):", #keys))
        for _, k in ipairs(keys) do
            out(string.format("  %s = %s", k, tostring(store.counters[k])))
        end
        return
    end

    if sec == "spikes" then
        local spikes = store.recentSpikes or {}
        out(string.format("Recent spikes (%d total, showing last 15):", #spikes))
        local startIdx = math.max(1, #spikes - 14)
        for i = startIdx, #spikes do
            local sp = spikes[i]
            out(string.format("  t=%.1f %s%s=%.2fms (+%.1fKB, heap=%.0fKB)%s",
                sp.t or 0, tostring(sp.label), sp.inCombat and "[C]" or "",
                sp.ms or 0, sp.kb or 0, sp.memKB or 0,
                sp.detail and (" [" .. tostring(sp.detail) .. "]") or ""))
        end
        return
    end

    local list = {}
    for label, st in pairs(store.stats or {}) do
        list[#list + 1] = { label = label, st = st }
    end
    local sortByTotal = (sec == "full")
    table.sort(list, function(a, b)
        if sortByTotal and (a.st.totalMs or 0) ~= (b.st.totalMs or 0) then
            return (a.st.totalMs or 0) > (b.st.totalMs or 0)
        end
        if (a.st.maxMs or 0) ~= (b.st.maxMs or 0) then
            return (a.st.maxMs or 0) > (b.st.maxMs or 0)
        end
        return a.label < b.label
    end)

    local cnt = store.counters or {}
    local gHit = (cnt["geodesic.hit"] or 0) + (cnt["geodesic.fpHit"] or 0)
    local gMiss = cnt["geodesic.miss"] or 0
    local gPct = (gHit + gMiss > 0) and (gHit * 100 / (gHit + gMiss)) or 0
    out(string.format("Perf monitor: enabled=%s | metrics=%d | spikes>=%.1fms=%d | heap=%.1fMB | geo=%.0f%% (%d/%d) | liveA*=%d",
        tostring(self:IsEnabled()), #list, self.SPIKE_THRESHOLD_MS, #(store.recentSpikes or {}),
        curMemKB / 1024, gPct, gHit, gHit + gMiss, cnt["terrain.liveAStarStart"] or 0))

    local maxShow = (sec == "full") and 25 or 12
    for i = 1, math.min(#list, maxShow) do
        local item = list[i]
        local st = item.st
        local avg = st.calls > 0 and (st.totalMs / st.calls) or 0
        out(string.format("  %s: total=%.1fms max=%.2fms avg=%.2fms calls=%d maxMem=%.1fKB",
            item.label, st.totalMs or 0, st.maxMs or 0, avg, st.calls or 0, st.maxKB or 0))
    end

    local spikes = store.recentSpikes or {}
    if #spikes > 0 and sec ~= "full" then
        local startIdx = math.max(1, #spikes - 4)
        out("Recent spikes:")
        for i = startIdx, #spikes do
            local sp = spikes[i]
            out(string.format("  t=%.1f %s%s=%.2fms (%.1fKB)%s",
                sp.t or 0, tostring(sp.label), sp.inCombat and "[C]" or "",
                sp.ms or 0, sp.kb or 0,
                sp.detail and (" [" .. tostring(sp.detail) .. "]") or ""))
        end
    end
end
