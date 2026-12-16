-- Lightweight rolling performance & spike telemetry persisted into ChronoRouteDB.perfLog (/cr perf).
local _, CR = ...
CR = CR or _G.ChronoRoute

local Profiler = {}
CR.Profiler = Profiler

Profiler.SPIKE_THRESHOLD_MS = 2.5
Profiler.MAX_SPIKES = 40
Profiler.MAX_EVENTS = 40

local function ClockMs()
    if _G.debugprofilestop then
        return _G.debugprofilestop()
    end
    return os and os.clock and (os.clock() * 1000) or 0
end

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

local function Round2(v)
    return math.floor((v or 0) * 100 + 0.5) / 100
end

local function Round1(v)
    return math.floor((v or 0) * 10 + 0.5) / 10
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
            db.perfLog = { stats = {}, recentSpikes = {}, recentEvents = {} }
        end
        db.perfLog.stats = db.perfLog.stats or {}
        db.perfLog.recentSpikes = db.perfLog.recentSpikes or {}
        db.perfLog.recentEvents = db.perfLog.recentEvents or {}
        self._fallbackStore = nil
        return db.perfLog
    end
    if not self._fallbackStore then
        self._fallbackStore = { stats = {}, recentSpikes = {}, recentEvents = {} }
    end
    return self._fallbackStore
end

function Profiler:Reset()
    local store = self:EnsureStore()
    store.stats = {}
    store.recentSpikes = {}
    store.recentEvents = {}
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
        local spikes = store.recentSpikes
        spikes[#spikes + 1] = {
            t = Round1(NowTime()),
            label = label,
            ms = Round2(ms),
            kb = Round1(kb),
            detail = detail,
        }
        while #spikes > self.MAX_SPIKES do
            table.remove(spikes, 1)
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
    }
    while #events > self.MAX_EVENTS do
        table.remove(events, 1)
    end
end

function Profiler:PrintSummary(printFn)
    local out = printFn or function(...)
        if CR and CR.Print then
            CR:Print(...)
        end
    end
    local store = self:EnsureStore()
    local list = {}
    for label, st in pairs(store.stats or {}) do
        list[#list + 1] = { label = label, st = st }
    end
    table.sort(list, function(a, b)
        if (a.st.maxMs or 0) ~= (b.st.maxMs or 0) then
            return (a.st.maxMs or 0) > (b.st.maxMs or 0)
        end
        return a.label < b.label
    end)

    out(string.format("Perf monitor: enabled=%s | metrics=%d | spikes>=%.1fms=%d",
        tostring(self:IsEnabled()), #list, self.SPIKE_THRESHOLD_MS, #(store.recentSpikes or {})))

    for i = 1, math.min(#list, 8) do
        local item = list[i]
        local st = item.st
        local avg = st.calls > 0 and (st.totalMs / st.calls) or 0
        out(string.format("  %s: max=%.2fms avg=%.2fms calls=%d maxMem=%.1fKB",
            item.label, st.maxMs or 0, avg, st.calls or 0, st.maxKB or 0))
    end

    local spikes = store.recentSpikes or {}
    if #spikes > 0 then
        local startIdx = math.max(1, #spikes - 4)
        out("Recent spikes:")
        for i = startIdx, #spikes do
            local sp = spikes[i]
            out(string.format("  t=%.1f %s=%.2fms (%.1fKB)%s",
                sp.t or 0, tostring(sp.label), sp.ms or 0, sp.kb or 0,
                sp.detail and (" [" .. tostring(sp.detail) .. "]") or ""))
        end
    end
end
