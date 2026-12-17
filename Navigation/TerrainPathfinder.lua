-- Asynchronous LibAPRNavigation-1.0 terrain A* wrapper (road-following, cliff/water/mob-density avoidance).
local _, CR = ...
CR = CR or _G.ChronoRoute

local TerrainPathfinder = {}
CR.Navigation.TerrainPathfinder = TerrainPathfinder

TerrainPathfinder.BUDGET_MS = 1.0
TerrainPathfinder.OFF_PATH_YARDS = 45
TerrainPathfinder.START_BUCKET_YARDS = 16
TerrainPathfinder.CACHE_MAX = 40
TerrainPathfinder.CHECK_INTERVAL = 0.5
TerrainPathfinder.BRANCH_BUDGET_MS = 0.6
TerrainPathfinder.branchQueue = {}
TerrainPathfinder.activeBranchJob = nil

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
    self.branchQueue = {}
    self.activeBranchJob = nil
end

local function IsGhostSnapshot(snapshot)
    return type(snapshot) == "table" and (snapshot.isGhost == true or snapshot.isDeadOrGhost == true)
end

function TerrainPathfinder:ComputeDestKey(toPos, opts, snapshot)
    if not toPos then return nil, nil, nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wTo = (net and net.ToWorldPos and net:ToWorldPos(toPos)) or toPos
    if not wTo or type(wTo.x) ~= "number" or type(wTo.y) ~= "number" then
        return nil, nil, nil
    end
    local inst = wTo.instanceID or 1
    local style = (opts and opts.inQuestArea) and "fastest" or "balanced"
    local ghostTag = IsGhostSnapshot(snapshot) and ":ghost" or ""
    local destKey = string.format("%d:%.1f:%.1f:%s%s", inst, wTo.x, wTo.y, style, ghostTag)
    return destKey, wTo, style
end

function TerrainPathfinder:GetReusablePath(fromPos, toPos, snapshot, opts)
    if not fromPos or not toPos then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local destKey, wTo, style = self:ComputeDestKey(toPos, opts, snapshot)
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
    local faction = (snapshot and snapshot.faction) or "Alliance"
    local isGhost = IsGhostSnapshot(snapshot)
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local cacheKey = string.format("%d:%d:%d:%.1f:%.1f:%s:%s%s", inst, bx, by, wTo.x, wTo.y, style, faction, isGhost and ":ghost" or "")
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

local function CopyRouteOpts(routeOpts, goalPos, originPos)
    local copy = {}
    for k, v in pairs(routeOpts) do
        copy[k] = v
    end
    if goalPos then copy.walkingGoal = goalPos end
    if originPos then copy.walkingOrigin = originPos end
    return copy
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
    job.deadline = ClockMs() + (budgetMs or self.BUDGET_MS)
    local ok, res = coroutine.resume(job.co)
    if not ok then
        self.activeJob = nil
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
                self._pendingCombatRetry = nil
                self.activeDestKey = job.destKey
                self.activePath = norm
                self.activeTo = job.toPos
                self.activeStyle = job.style
                self.activeOpts = job.opts
                if type(job.onReady) == "function" then
                    job.onReady(norm, true)
                end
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
        end
        if prof and t0 then prof:End("TerrainPathfinder:StepActiveJob", t0, m0, "done") end
        return false
    end
    if prof and t0 then prof:End("TerrainPathfinder:StepActiveJob", t0, m0, "yield") end
    return true
end

function TerrainPathfinder:RequestPath(fromPos, toPos, snapshot, opts, onReady)
    if not fromPos or not toPos then
        self:Cancel()
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local destKey, wTo, style = self:ComputeDestKey(toPos, opts, snapshot)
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

    if (self.activeDestKey and self.activeDestKey ~= destKey) or (self.activeJob and self.activeJob.destKey ~= destKey) then
        self.activeJob = nil
        self.activePath = nil
        self.activeDestKey = nil
        self._pendingCombatRetry = nil
    end

    -- Never cancel/restart an in-flight A* job for the SAME destination just because player crossed a 16y bucket
    if self.activeJob and self.activeJob.destKey == destKey then
        self.activeJob.onReady = onReady
        self.activeOnReady = onReady
        return true
    end

    local reusable = self:GetReusablePath(wFrom, wTo, snapshot, opts)
    if reusable then
        self.activeOnReady = onReady
        if type(onReady) == "function" then onReady(reusable, true) end
        return true
    end

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local level = (snapshot and snapshot.level) or 1
    local isGhost = IsGhostSnapshot(snapshot)
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)
    local cacheKey = string.format("%d:%d:%d:%.1f:%.1f:%s:%s%s", inst, bx, by, wTo.x, wTo.y, style, faction, isGhost and ":ghost" or "")

    local engine = GetEngine()
    if not engine then return false end

    local fromArg = {
        instanceID = inst,
        x = wFrom.x,
        y = wFrom.y,
        z = fromPos.z or wFrom.z,
        indoors = (_G.IsIndoors and _G.IsIndoors() == true) or nil,
    }
    local toArg = {
        instanceID = inst,
        x = wTo.x,
        y = wTo.y,
        z = toPos.z or wTo.z,
    }

    local job
    local function work()
        if job and job.deadline and ClockMs() >= job.deadline then
            coroutine.yield()
        end
    end

    local routeOpts = {
        style = style,
        waterWalking = (isGhost == true),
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
    if isGhost then
        routeOpts.danger = false
    else
        routeOpts.profile = faction
        routeOpts.level = level
    end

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
            local res = engine.Route(inst, fromArg, toArg, routeOpts, work)
            if IsUsableRouteResult(res) then
                return res
            end
            if type(res) == "table" and res.state == "unavailable" and res.reason == "data" then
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
                        local probeRes = engine.Route(inst, probeFrom, toArg, CopyRouteOpts(routeOpts, toArg, probeFrom), work)
                        if IsUsableRouteResult(probeRes) then
                            probeRes._usedApproach = true
                            return probeRes
                        end
                    end
                end
            end

            -- Snap to walkable green objective border point if interior spawn/object is off-mesh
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
                    local fbRes = engine.Route(inst, workFrom, fbTo, CopyRouteOpts(routeOpts, fbTo, workFrom), work)
                    if IsUsableRouteResult(fbRes) then
                        fbRes._usedApproach = true
                        return fbRes
                    end
                    if fbTo.z ~= nil then
                        work()
                        local fbZless = { instanceID = inst, x = fbTo.x, y = fbTo.y }
                        local fbZlessRes = engine.Route(inst, workFrom, fbZless, CopyRouteOpts(routeOpts, fbZless, workFrom), work)
                        if IsUsableRouteResult(fbZlessRes) then
                            fbZlessRes._usedApproach = true
                            return fbZlessRes
                        end
                    end
                end
            end

            -- Retry without explicit goal height if NPC height landed off-mesh (e.g., booth counter)
            if toArg.z ~= nil then
                work()
                local probeTo = { instanceID = inst, x = toArg.x, y = toArg.y }
                local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom), work)
                if IsUsableRouteResult(probeRes) then
                    probeRes._usedApproach = true
                    return probeRes
                end
            end

            -- Probe nearby walkable approach spots around indoor/behind-counter NPCs (Ring 1)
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
                local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom), work)
                if IsUsableRouteResult(probeRes) then
                    probeRes._usedApproach = true
                    return probeRes
                end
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
                    local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom), work)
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
                    local probeRes = engine.Route(inst, workFrom, probeTo, CopyRouteOpts(routeOpts, probeTo, workFrom), work)
                    if IsUsableRouteResult(probeRes) then
                        probeRes._usedApproach = true
                        return probeRes
                    end
                end
            end
            return res
        end),
    }

    self.activeJob = job
    self.activeOnReady = onReady
    -- Run first budget slice synchronously so fast/adjacent-tile routes finish immediately
    self:StepActiveJob(self.BUDGET_MS)
    return true
end

function TerrainPathfinder:StepBranchJob(budgetMs)
    if self.activeJob then return false end
    local job = self.activeBranchJob
    if not job then
        if type(self.branchQueue) ~= "table" or #self.branchQueue == 0 then
            return false
        end
        local item = table.remove(self.branchQueue, 1)
        if not item then return false end
        local engine = GetEngine()
        if not engine then
            self.branchQueue = {}
            return false
        end
        local inst = item.instanceID
        local wFrom = item.fromPos
        local wTo = item.toPos
        local fromArg = { instanceID = inst, x = wFrom.x, y = wFrom.y, z = wFrom.z }
        local toArg = { instanceID = inst, x = wTo.x, y = wTo.y, z = wTo.z }
        local bJob
        local function work()
            if bJob and bJob.deadline and ClockMs() >= bJob.deadline then
                coroutine.yield()
            end
        end
        local bOpts = {
            style = "balanced",
            profile = item.faction,
            level = item.level,
            waterWalking = false,
            walkingOrigin = fromArg,
            walkingGoal = toArg,
        }
        bJob = {
            area = item.area,
            instanceID = inst,
            cacheKey = item.cacheKey,
            fromPos = wFrom,
            toPos = wTo,
            onReady = item.onReady,
            deadline = 0,
            co = coroutine.create(function()
                local res = engine.Route(inst, fromArg, toArg, bOpts, work)
                if IsUsableRouteResult(res) then
                    return res
                end
                if type(res) == "table" and res.state == "unavailable" and res.reason == "data" then
                    return res
                end
                local dx = (fromArg.x or 0) - (toArg.x or 0)
                local dy = (fromArg.y or 0) - (toArg.y or 0)
                local len = math.sqrt(dx * dx + dy * dy)
                local ux = (len > 0.001) and (dx / len) or 1
                local uy = (len > 0.001) and (dy / len) or 0
                work()
                local probeTo = { instanceID = inst, x = toArg.x + ux * 8, y = toArg.y + uy * 8 }
                local probeRes = engine.Route(inst, fromArg, probeTo, CopyRouteOpts(bOpts, probeTo), work)
                if IsUsableRouteResult(probeRes) then
                    return probeRes
                end
                return res
            end),
        }
        self.activeBranchJob = bJob
        job = bJob
    end

    if coroutine.status(job.co) == "dead" then
        self.activeBranchJob = nil
        return #self.branchQueue > 0
    end

    job.deadline = ClockMs() + (budgetMs or self.BRANCH_BUDGET_MS)
    local ok, res = coroutine.resume(job.co)
    if not ok then
        self.activeBranchJob = nil
        return #self.branchQueue > 0
    end
    if coroutine.status(job.co) == "dead" then
        self.activeBranchJob = nil
        if IsUsableRouteResult(res) then
            local norm = self:NormalizePath(res.path, job.instanceID, job.fromPos, job.toPos)
            if #norm >= 2 then
                CachePut(job.cacheKey, norm)
                if type(job.onReady) == "function" then
                    job.onReady(job.area, norm)
                end
            end
        end
        return #self.branchQueue > 0
    end
    return true
end

function TerrainPathfinder:RequestSecondaryBranchPaths(fromPos, areas, snapshot, onBranchReady)
    self.branchQueue = {}
    self.activeBranchJob = nil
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

    local faction = (snapshot and snapshot.faction) or "Alliance"
    local level = (snapshot and snapshot.level) or 1
    local bx = math.floor((wFrom.x or 0) / self.START_BUCKET_YARDS)
    local by = math.floor((wFrom.y or 0) / self.START_BUCKET_YARDS)

    for idx = 2, math.min(#areas, 4) do
        local area = areas[idx]
        if area then
            local edgePt = (CR.Navigation.MapLines and CR.Navigation.MapLines.FindClosestOutlinePoint
                and CR.Navigation.MapLines:FindClosestOutlinePoint(area, fromPos)) or area.center
            local wTo = edgePt and ((net and net.ToWorldPos and net:ToWorldPos(edgePt)) or edgePt) or nil
            if wTo and type(wTo.x) == "number" and type(wTo.y) == "number" and (wTo.instanceID or inst) == inst then
                local cacheKey = string.format("%d:%d:%d:%.1f:%.1f:%s:%s", inst, bx, by, wTo.x, wTo.y, "balanced", faction)
                local cached = pathCache[cacheKey]
                if cached and #cached >= 2 then
                    if type(onBranchReady) == "function" then
                        onBranchReady(area, cached)
                    end
                else
                    self.branchQueue[#self.branchQueue + 1] = {
                        area = area,
                        instanceID = inst,
                        fromPos = wFrom,
                        toPos = wTo,
                        cacheKey = cacheKey,
                        faction = faction,
                        level = level,
                        onReady = onBranchReady,
                    }
                end
            end
        end
    end

    if #self.branchQueue > 0 and not self.activeJob then
        self:StepBranchJob(self.BRANCH_BUDGET_MS)
    end
    return true
end

function TerrainPathfinder:CheckOffPath(playerPos, snapshot, onReady)
    if not playerPos or (snapshot and snapshot.onTaxi) or self.activeJob then return false end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPlayer = (net and net.ToWorldPos and net:ToWorldPos(playerPos)) or playerPos
    if not wPlayer or type(wPlayer.x) ~= "number" or type(wPlayer.y) ~= "number" then return false end
    if self.activeTo and self.activePath then
        if (wPlayer.instanceID or 1) ~= (self.activeTo.instanceID or 1) then return false end
        local dist = self:DistanceToPolyline(wPlayer, self.activePath)
        if dist > self.OFF_PATH_YARDS then
            local cb = onReady or self.activeOnReady
            return self:RequestPath(wPlayer, self.activeTo, snapshot, self.activeOpts, cb)
        end
        return false
    end
    if not self.activePath and self._pendingCombatRetry
        and not (_G.InCombatLockdown and _G.InCombatLockdown())
    then
        return self:OnCombatEnd(wPlayer, snapshot)
    end
    if not self.activePath and self.lastRequestedTo and self.lastRequestedOnReady
        and not (_G.InCombatLockdown and _G.InCombatLockdown())
    then
        local inst = wPlayer.instanceID or 1
        if inst == (self.lastRequestedTo.instanceID or 1) and self:IsAvailable(inst) then
            local moved = (not self.lastAttemptFrom) or Dist2D(wPlayer, self.lastAttemptFrom) >= 12
            if moved then
                return self:RequestPath(wPlayer, self.lastRequestedTo, snapshot, self.lastRequestedOpts, onReady or self.lastRequestedOnReady)
            end
        end
    end
    return false
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    if f.SetScript then
        f:SetScript("OnUpdate", function()
            if TerrainPathfinder.activeJob then
                TerrainPathfinder:StepActiveJob(TerrainPathfinder.BUDGET_MS)
            elseif TerrainPathfinder.activeBranchJob or #TerrainPathfinder.branchQueue > 0 then
                TerrainPathfinder:StepBranchJob(TerrainPathfinder.BRANCH_BUDGET_MS)
            end
        end)
    end
    TerrainPathfinder.frame = f
end
