-- Asynchronous LibAPRNavigation-1.0 terrain A* wrapper (road-following, cliff/water/mob-density avoidance).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TerrainPathfinder = {}
CR.Navigation.TerrainPathfinder = TerrainPathfinder

TerrainPathfinder.BUDGET_MS = 3.5
TerrainPathfinder.OFF_PATH_YARDS = 45
TerrainPathfinder.START_BUCKET_YARDS = 16
TerrainPathfinder.CACHE_MAX = 40
TerrainPathfinder.CHECK_INTERVAL = 0.5

local pathCache = {}
local cacheOrder = {}

local function ClockMs()
    if _G.debugprofilestop then
        return _G.debugprofilestop()
    end
    if _G.GetTime then
        return _G.GetTime() * 1000
    end
    return 0
end

local function GetEngine()
    if not _G.LibStub then return nil end
    local ok, lib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
    if not ok or type(lib) ~= "table" then return nil end
    local eng = lib.ForeverNavigation
    if type(eng) == "table" and type(eng.Route) == "function" and type(eng.HasMap) == "function" then
        return eng
    end
    return nil
end

function TerrainPathfinder:IsAvailable(instanceID)
    local eng = GetEngine()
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
    local eng = GetEngine()
    local hasMap = eng and type(instanceID) == "number" and self:IsAvailable(instanceID) or false
    return {
        libLoaded = hasLib,
        engineLoaded = eng ~= nil,
        hasMap = hasMap,
        activeVertices = self.activePath and #self.activePath or 0,
        activeDestKey = self.activeDestKey,
        jobRunning = self.activeJob ~= nil,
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
end

function TerrainPathfinder:Cancel()
    self.activeJob = nil
    self.activeDestKey = nil
    self.activePath = nil
    self.activeTo = nil
    self.activeStyle = nil
    self.activeOpts = nil
    self.activeOnReady = nil
end

function TerrainPathfinder:StepActiveJob(budgetMs)
    local job = self.activeJob
    if not job then return false end
    if coroutine.status(job.co) == "dead" then
        self.activeJob = nil
        return false
    end

    job.deadline = ClockMs() + (budgetMs or self.BUDGET_MS)
    local ok, res = coroutine.resume(job.co)
    if not ok then
        self.activeJob = nil
        return false
    end
    if coroutine.status(job.co) == "dead" then
        self.activeJob = nil
        if type(res) == "table" and (res.state == "ready" or res.state == "partial")
            and type(res.path) == "table" and #res.path >= 2
        then
            local norm = self:NormalizePath(res.path, job.instanceID, job.fromPos, job.toPos)
            if #norm >= 2 then
                CachePut(job.cacheKey, norm)
                self.activeDestKey = job.destKey
                self.activePath = norm
                self.activeTo = job.toPos
                self.activeStyle = job.style
                self.activeOpts = job.opts
                if type(job.onReady) == "function" then
                    job.onReady(norm, true)
                end
            end
        end
        return false
    end
    return true
end

function TerrainPathfinder:RequestPath(fromPos, toPos, snapshot, opts, onReady)
    if not fromPos or not toPos then
        self:Cancel()
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wFrom or not wTo or type(wFrom.x) ~= "number" or type(wTo.x) ~= "number" then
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

    local style = (opts and opts.inQuestArea) and "fastest" or "balanced"
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local level = (snapshot and snapshot.level) or 1
    local destKey = string.format("%d:%.1f:%.1f:%s", inst, wTo.x, wTo.y, style)

    if snapshot and snapshot.onTaxi and self.activeDestKey == destKey and self.activePath then
        self.activeOnReady = onReady
        if type(onReady) == "function" then onReady(self.activePath, true) end
        return true
    end

    if self.activeDestKey == destKey and self.activePath and self:DistanceToPolyline(wFrom, self.activePath) <= self.OFF_PATH_YARDS then
        self.activeOnReady = onReady
        if type(onReady) == "function" then onReady(self.activePath, true) end
        return true
    end

    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local cacheKey = string.format("%d:%d:%d:%.1f:%.1f:%s:%s", inst, bx, by, wTo.x, wTo.y, style, faction)

    local cached = pathCache[cacheKey]
    if cached and #cached >= 2 then
        self.activeJob = nil
        self.activeDestKey = destKey
        self.activePath = cached
        self.activeTo = wTo
        self.activeStyle = style
        self.activeOpts = opts
        self.activeOnReady = onReady
        if type(onReady) == "function" then onReady(cached, true) end
        return true
    end

    -- Reuse an in-flight job if heading to same dest from same bucket
    if self.activeJob and self.activeJob.cacheKey == cacheKey then
        self.activeJob.onReady = onReady
        return true
    end

    local engine = GetEngine()
    if not engine then return false end

    local fromArg = { instanceID = inst, x = wFrom.x, y = wFrom.y, z = fromPos.z }
    local toArg = { instanceID = inst, x = wTo.x, y = wTo.y, z = toPos.z }

    local job
    local function work()
        if job and job.deadline and ClockMs() >= job.deadline then
            coroutine.yield()
        end
    end

    local routeOpts = {
        style = style,
        profile = faction,
        level = level,
        waterWalking = false,
        walkingOrigin = fromArg,
        walkingGoal = toArg,
        preview = function(previewArg)
            local raw = (type(previewArg) == "table" and previewArg.path) or previewArg
            if type(raw) == "table" and #raw >= 2 and TerrainPathfinder.activeJob == job then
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
                end
            end
        end,
    }

    job = {
        instanceID = inst,
        destKey = destKey,
        cacheKey = cacheKey,
        style = style,
        opts = opts,
        fromPos = wFrom,
        toPos = wTo,
        onReady = onReady,
        deadline = 0,
        co = coroutine.create(function()
            return engine.Route(inst, fromArg, toArg, routeOpts, work)
        end),
    }

    self.activeJob = job
    self.activeOnReady = onReady
    -- Run first budget slice synchronously so fast/adjacent-tile routes finish immediately
    self:StepActiveJob(self.BUDGET_MS)
    return true
end

function TerrainPathfinder:CheckOffPath(playerPos, snapshot, onReady)
    if not playerPos or (snapshot and snapshot.onTaxi) then return false end
    if not self.activeTo or not self.activePath or self.activeJob then return false end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPlayer = (net and net.ToWorldPos and net:ToWorldPos(playerPos)) or playerPos
    if not wPlayer or (wPlayer.instanceID or 1) ~= (self.activeTo.instanceID or 1) then return false end
    local dist = self:DistanceToPolyline(wPlayer, self.activePath)
    if dist > self.OFF_PATH_YARDS then
        local cb = onReady or self.activeOnReady
        return self:RequestPath(wPlayer, self.activeTo, snapshot, self.activeOpts, cb)
    end
    return false
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    if f.SetScript then
        f:SetScript("OnUpdate", function()
            if TerrainPathfinder.activeJob then
                TerrainPathfinder:StepActiveJob(TerrainPathfinder.BUDGET_MS)
            end
        end)
    end
    TerrainPathfinder.frame = f
end
