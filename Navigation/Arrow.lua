-- Built-in Crazy Arrow with smart-path lookahead, live ETA, and brief NPC/objective descriptions.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Arrow = {}
CR.Navigation.Arrow = Arrow

local function IsSafeNumber(v)
    if CR and CR.IsSafeNumber then
        return CR.IsSafeNumber(v)
    end
    if type(v) ~= "number" then return false end
    if _G.issecretvalue and _G.issecretvalue(v) then return false end
    return v == v
end

Arrow.TEXTURE_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\Arrow.blp"
Arrow.TEXTURE_COLUMNS = 9
Arrow.TEXTURE_ROWS = 12
Arrow.CELL_WIDTH = 56
Arrow.CELL_HEIGHT = 42
Arrow.LOOKAHEAD_YARDS = 25
Arrow.LOOKAHEAD_TIME_SEC = 2.6
Arrow.MIN_LOOKAHEAD_YARDS = 24
Arrow.MAX_LOOKAHEAD_YARDS = 75
Arrow.MAX_INTERCEPT_YARDS = 135
Arrow.TANGENT_SPAN_YARDS = 28
Arrow.OFF_PATH_YARDS = 45
Arrow.SMOOTH_TAU_SMALL = 0.28
Arrow.SMOOTH_TAU_LARGE = 0.08
Arrow.CELL_HYSTERESIS_RATIO = 0.62
Arrow.UPDATE_INTERVAL = 0.033

local FULL_TURN = 2 * math.pi
local TOTAL_CELLS = Arrow.TEXTURE_COLUMNS * Arrow.TEXTURE_ROWS
local CELL_STEP = FULL_TURN / TOTAL_CELLS

local function NormalizeAngle(a)
    if not IsSafeNumber(a) then return 0 end
    return ((a + math.pi) % FULL_TURN) - math.pi
end

function Arrow:FormatDistance(yards)
    if not yards or yards == math.huge then return "--" end
    if yards >= 1000 then
        return string.format("%.1f km", yards / 1000)
    end
    return string.format("%d yds", math.floor(yards + 0.5))
end

function Arrow:FormatETA(seconds)
    if not seconds or seconds <= 0 or seconds == math.huge then return nil end
    local total = math.floor(seconds + 0.5)
    local h = math.floor(total / 3600)
    local m = math.floor((total % 3600) / 60)
    local s = total % 60
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s)
    end
    return string.format("%d:%02d", m, s)
end

function Arrow:GetEffectiveSpeedYPS(mode)
    if mode == "taxi" then return 32 end
    if _G.GetUnitSpeed then
        local ok, cur, runSp, flySp, swimSp = pcall(_G.GetUnitSpeed, "player")
        if ok then
            if IsSafeNumber(cur) and cur > 0.5 then return cur end
            if _G.IsFlying and _G.IsFlying() and IsSafeNumber(flySp) and flySp > 0 then return flySp end
            if _G.IsSwimming and _G.IsSwimming() and IsSafeNumber(swimSp) and swimSp > 0 then return swimSp end
            if IsSafeNumber(runSp) and runSp > 0 then return runSp end
        end
    end
    return 11.2
end

function Arrow:FormatDistanceAndETA(yards, mode)
    local distStr = self:FormatDistance(yards)
    local showETA = not (CR.Config and CR.Config.Get and CR.Config:Get("showArrowETA") == false)
    if not showETA or not yards or yards == math.huge then
        return distStr
    end
    local speed = self:GetEffectiveSpeedYPS(mode)
    local eta = self:FormatETA(yards / math.max(1, speed))
    return eta and (distStr .. " (" .. eta .. ")") or distStr
end

local function ProjectToWorldPolyline(self, polyline, playerW)
    if type(polyline) ~= "table" or #polyline < 2 or not playerW then
        return nil
    end
    if not IsSafeNumber(playerW.x) or not IsSafeNumber(playerW.y) then
        return nil
    end
    local net = CR.Navigation.TravelNetwork

    local bestSeg = 1
    local bestT = 0
    local bestDistSq = math.huge
    local bestProjX, bestProjY = polyline[1].x, polyline[1].y

    local wPts
    if polyline[1] and polyline[1]._isWorld == true then
        wPts = polyline
    else
        wPts = self._wPtsScratch
        if not wPts then
            wPts = {}
            self._wPtsScratch = wPts
        end
        local n = #polyline
        for i = 1, n do
            wPts[i] = (net and net:ToWorldPos(polyline[i])) or polyline[i]
        end
        for i = n + 1, #wPts do wPts[i] = nil end
    end

    for i = 1, #wPts - 1 do
        local a, b = wPts[i], wPts[i + 1]
        if a and b and IsSafeNumber(a.x) and IsSafeNumber(a.y) and IsSafeNumber(b.x) and IsSafeNumber(b.y)
            and (a.instanceID or 1) == (playerW.instanceID or 1)
        then
            local dx = b.x - a.x
            local dy = b.y - a.y
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and (((playerW.x - a.x) * dx + (playerW.y - a.y) * dy) / len2) or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local px = a.x + t * dx
            local py = a.y + t * dy
            local ox = playerW.x - px
            local oy = playerW.y - py
            local d2 = ox * ox + oy * oy
            if d2 < bestDistSq then
                bestDistSq = d2
                bestSeg = i
                bestT = t
                bestProjX, bestProjY = px, py
            end
        end
    end

    if bestDistSq == math.huge then return nil end
    return wPts, bestSeg, bestT, bestDistSq, bestProjX, bestProjY
end

local function AdvanceAlongPolyline(wPts, startSeg, startT, distanceYards)
    local remaining = distanceYards
    for i = startSeg, #wPts - 1 do
        local a, b = wPts[i], wPts[i + 1]
        if a and b and IsSafeNumber(a.x) and IsSafeNumber(a.y) and IsSafeNumber(b.x) and IsSafeNumber(b.y) then
            local segT = (i == startSeg) and startT or 0
            local segLen = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
            local avail = segLen * (1 - segT)
            if avail >= remaining and segLen > 0 then
                local tFinal = segT + (remaining / segLen)
                return a.x + tFinal * (b.x - a.x), a.y + tFinal * (b.y - a.y)
            end
            remaining = remaining - avail
        end
    end
    local last = wPts[#wPts]
    if last and IsSafeNumber(last.x) and IsSafeNumber(last.y) then
        return last.x, last.y
    end
    return nil, nil
end

--- Finds closest projection on path polyline and advances `lookAhead` yards forward along it.
function Arrow:ResolveLookaheadTarget(polyline, playerW, lookAhead)
    local wPts, bestSeg, bestT, bestDistSq, bestProjX, bestProjY = ProjectToWorldPolyline(self, polyline, playerW)
    if not wPts then return nil end
    if bestDistSq > (self.OFF_PATH_YARDS * self.OFF_PATH_YARDS) then
        return { x = bestProjX, y = bestProjY, instanceID = playerW.instanceID or 1 }
    end
    local ax, ay = AdvanceAlongPolyline(wPts, bestSeg, bestT, lookAhead or self.LOOKAHEAD_YARDS)
    if ax and ay then
        return { x = ax, y = ay, instanceID = playerW.instanceID or 1 }
    end
    return nil
end

--- Speed-, heading-, and cross-track-aware smooth merge steering target along the route polyline.
function Arrow:ComputeSteeringTarget(polyline, playerW, speedYPS, facing, travelMode)
    local wPts, bestSeg, bestT, bestDistSq, bestProjX, bestProjY = ProjectToWorldPolyline(self, polyline, playerW)
    if not wPts then return nil end

    local crossTrack = math.sqrt(bestDistSq)
    local tanX, tanY = AdvanceAlongPolyline(wPts, bestSeg, bestT, self.TANGENT_SPAN_YARDS)
    local tx = (tanX or bestProjX) - bestProjX
    local ty = (tanY or bestProjY) - bestProjY
    local tLen = math.sqrt(tx * tx + ty * ty)
    if tLen < 1e-3 then
        local last = wPts[#wPts]
        if last and IsSafeNumber(last.x) and IsSafeNumber(last.y) then
            tx = last.x - playerW.x
            ty = last.y - playerW.y
            tLen = math.sqrt(tx * tx + ty * ty)
        end
    end

    local alignCos = 0
    if tLen >= 1e-3 and IsSafeNumber(facing) then
        local routeDirX, routeDirY = tx / tLen, ty / tLen
        alignCos = math.cos(facing) * routeDirX + math.sin(facing) * routeDirY
    end
    local alignPos = math.max(0, alignCos)

    local speed = (IsSafeNumber(speedYPS) and speedYPS > 0.5) and speedYPS or self:GetEffectiveSpeedYPS(travelMode)
    local lSpeed = math.max(self.MIN_LOOKAHEAD_YARDS, math.min(self.MAX_LOOKAHEAD_YARDS, speed * self.LOOKAHEAD_TIME_SEC))
    if alignCos < -0.25 then
        lSpeed = math.max(18, lSpeed * math.max(0.60, 1 + 0.35 * alignCos))
    end
    local rejoinExtra = math.min(crossTrack * (0.55 + 0.85 * alignPos), 90)
    local lookAhead = math.min(self.MAX_INTERCEPT_YARDS, lSpeed + rejoinExtra)

    local aimX, aimY = AdvanceAlongPolyline(wPts, bestSeg, bestT, lookAhead)
    if not aimX or not aimY then return nil end
    return {
        x = aimX,
        y = aimY,
        instanceID = playerW.instanceID or 1,
        crossTrack = crossTrack,
        lookAhead = lookAhead,
        alignCos = alignCos,
    }
end

function Arrow:SmoothRelativeAngle(rawRelAngle, dt)
    local target = NormalizeAngle(rawRelAngle)
    if self._smoothedRelAngle == nil then
        self._smoothedRelAngle = target
        return target
    end
    local diff = NormalizeAngle(target - self._smoothedRelAngle)
    local tBlend = math.min(1, math.abs(diff) / (math.pi * 0.5))
    local tau = self.SMOOTH_TAU_SMALL + (self.SMOOTH_TAU_LARGE - self.SMOOTH_TAU_SMALL) * (tBlend * tBlend)
    local clampedDt = math.min(0.25, math.max(0.005, IsSafeNumber(dt) and dt or self.UPDATE_INTERVAL))
    local alpha = 1 - math.exp(-clampedDt / math.max(0.02, tau))
    self._smoothedRelAngle = NormalizeAngle(self._smoothedRelAngle + diff * alpha)
    return self._smoothedRelAngle
end

function Arrow:SelectSpriteCell(angle)
    local norm = NormalizeAngle(angle)
    if self._lastCell ~= nil then
        local centerAngle = self._lastCell * CELL_STEP
        if math.abs(NormalizeAngle(norm - centerAngle)) <= (CELL_STEP * self.CELL_HYSTERESIS_RATIO) then
            return self._lastCell
        end
    end
    return math.floor(norm / FULL_TURN * TOTAL_CELLS + 0.5) % TOTAL_CELLS
end

local function ColorForAngle(absAngle)
    local perc = math.abs((math.pi - absAngle) / math.pi)
    if perc >= 0.5 then
        local t = (perc - 0.5) * 2
        return 1.0, 0.52 + 0.32 * t, 0.08 + 0.10 * t
    end
    local t = perc * 2
    return 0.92 + 0.08 * t, 0.16 + 0.36 * t, 0.12 - 0.04 * t
end
Arrow.ColorForAngle = ColorForAngle

function Arrow:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteArrowFrame", _G.UIParent)
    f:SetSize(72, 92)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(selfFrame) selfFrame:StartMoving() end)
    f:SetScript("OnDragStop", function(selfFrame)
        selfFrame:StopMovingOrSizing()
        local p, _, rp, x, y = selfFrame:GetPoint(1)
        if CR.Config and CR.Config.Set then
            CR.Config:Set("arrowPos", { p = p, rp = rp, x = x, y = y })
        end
    end)

    local savedPos = CR.Config and CR.Config.Get and CR.Config:Get("arrowPos")
    if savedPos and savedPos.p then
        f:SetPoint(savedPos.p, _G.UIParent, savedPos.rp or savedPos.p, savedPos.x or 0, savedPos.y or 180)
    else
        f:SetPoint("TOP", _G.UIParent, "TOP", 0, -90)
    end

    local tex = f:CreateTexture(nil, "OVERLAY")
    tex:SetSize(self.CELL_WIDTH, self.CELL_HEIGHT)
    tex:SetPoint("TOP", f, "TOP", 0, 0)
    tex:SetTexture(self.TEXTURE_PATH)
    f.arrow = tex

    local distText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    distText:SetPoint("TOP", tex, "BOTTOM", 0, -2)
    distText:SetWidth(240)
    distText:SetJustifyH("CENTER")
    f.distText = distText

    local descText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    descText:SetPoint("TOP", distText, "BOTTOM", 0, -2)
    descText:SetWidth(280)
    descText:SetJustifyH("CENTER")
    descText:SetTextColor(1, 0.92, 0.65)
    f.descText = descText

    f:Hide()
    self.frame = f
    return f
end

--- target = { pos, polyline, title, subtitle, travelMode, suppressed }
local function ResolveWorldList(pts)
    if type(pts) ~= "table" or #pts == 0 then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local out = {}
    for i, pt in ipairs(pts) do
        local wp = (net and net.ToWorldPos and net:ToWorldPos(pt)) or pt
        if wp and type(wp) == "table" then
            if wp._isWorld == nil and IsSafeNumber(wp.x) and IsSafeNumber(wp.y) then
                out[i] = { x = wp.x, y = wp.y, instanceID = wp.instanceID or 1, uiMapID = wp.uiMapID, _isWorld = true }
            else
                out[i] = wp
            end
        else
            out[i] = pt
        end
    end
    return out
end

function Arrow:SetTarget(target)
    self.target = target
    if self.target then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        if self.target.pos and net and net.ToWorldPos then
            self.target.worldPos = net:ToWorldPos(self.target.pos) or self.target.pos
        end
        self.target.worldPolyline = ResolveWorldList(self.target.polyline)
    end
    self._lastAreaEvalRev = nil
    self._lastAreaSuppressed = nil
    self._smoothedRelAngle = nil
    self._lastRefreshTime = nil
    self._lastCell = nil
    self:RefreshNow()
end

function Arrow:UpdatePolyline(polyline)
    if not self.target then return end
    self.target.polyline = polyline
    self.target.worldPolyline = ResolveWorldList(polyline)
    self._lastAreaEvalRev = nil
    self:RefreshNow()
end

function Arrow:UpdateLabels(title, subtitle, inAreaText)
    if not self.target then return end
    self.target.title = title
    self.target.subtitle = subtitle
    self.target.inAreaText = inAreaText
    local f = self.frame
    if f and f.descText and f.descText.SetText then
        local suppressed = self._lastAreaSuppressed
        if suppressed == nil then
            suppressed = (self.target.suppressed == true)
        end
        if suppressed then
            f.descText:SetText(inAreaText or title or "In Quest Area")
        else
            f.descText:SetText(subtitle and (tostring(title or "") .. "\n" .. tostring(subtitle)) or (title or ""))
        end
    end
end

function Arrow:Clear()
    self.target = nil
    self._lastAreaEvalRev = nil
    self._lastAreaSuppressed = nil
    self._smoothedRelAngle = nil
    self._lastRefreshTime = nil
    self._lastCell = nil
    if self.frame then self.frame:Hide() end
end

function Arrow:RefreshNow(elapsed)
    local f = self:EnsureFrame()
    if not f then return end
    if (CR.Config and CR.Config.Get and CR.Config:Get("showArrow") == false) or not self.target or not self.target.pos then
        f:Hide()
        return
    end
    local playerPos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
    local suppressed = self.target.suppressed == true
    local ml = CR.Navigation.MapLines
    local inTravelPhase = ml and ml.isTravelPhase
    if not inTravelPhase then
        local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
        if first and first.kind == "objective" and playerPos
            and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate
        then
            local rev = (ml and ml._revision) or 0
            local evalDx = self._lastAreaEvalX and IsSafeNumber(playerPos.x) and (playerPos.x - self._lastAreaEvalX) or 999
            local evalDy = self._lastAreaEvalY and IsSafeNumber(playerPos.y) and (playerPos.y - self._lastAreaEvalY) or 999
            if self._lastAreaEvalRev ~= rev or self._lastAreaSuppressed == nil or (evalDx * evalDx + evalDy * evalDy) >= 4 then
                local liveAreas = ml and ml.objectiveAreas
                local areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, playerPos, CR.currentPlan.graph, liveAreas)
                if areaRes and areaRes.suppress ~= nil then
                    self._lastAreaSuppressed = (areaRes.suppress == true)
                else
                    self._lastAreaSuppressed = self.target.suppressed == true
                end
                self._lastAreaEvalRev = rev
                self._lastAreaEvalX = playerPos.x
                self._lastAreaEvalY = playerPos.y
            end
            if self._lastAreaSuppressed ~= nil then
                suppressed = self._lastAreaSuppressed
            end
        end
    end

    if suppressed then
        f.arrow:Hide()
        f.distText:SetText("")
        f.descText:SetText(self.target.inAreaText or self.target.title or "In Quest Area")
        f:Show()
        return
    end

    f.arrow:Show()
    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    local wt = self.target.worldPos or (net and net:ToWorldPos(self.target.pos)) or self.target.pos
    if not wp or not wt or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) or not IsSafeNumber(wt.x) or not IsSafeNumber(wt.y) then
        f.distText:SetText("Location Unavailable")
        f.descText:SetText(self.target.title or "Follow Route")
        f:Show()
        return
    end
    if (wp.instanceID or 1) ~= (wt.instanceID or 1) then
        f.distText:SetText("Cross-Continent")
        f.descText:SetText(self.target.title or "Follow Route")
        f:Show()
        return
    end

    local finalDist = math.sqrt((wt.x - wp.x) ^ 2 + (wt.y - wp.y) ^ 2)
    local facing = 0
    if _G.GetPlayerFacing then
        local okF, rawFacing = pcall(_G.GetPlayerFacing)
        if okF and IsSafeNumber(rawFacing) then
            facing = rawFacing
        end
    end
    local speed = self:GetEffectiveSpeedYPS(self.target.travelMode)
    local aim = self:ComputeSteeringTarget(self.target.worldPolyline or self.target.polyline, wp, speed, facing, self.target.travelMode) or wt

    -- Bearing in WoW UnitPosition axes: x=North, y=West
    local westDelta = aim.y - wp.y
    local northDelta = aim.x - wp.x
    local bearing = math.atan2(westDelta, northDelta)
    local rawRelAngle = NormalizeAngle(bearing - facing)

    local dt = IsSafeNumber(elapsed) and elapsed > 0 and elapsed or nil
    local now = _G.GetTime and _G.GetTime()
    if not dt and IsSafeNumber(now) then
        if IsSafeNumber(self._lastRefreshTime) and now > self._lastRefreshTime then
            dt = now - self._lastRefreshTime
        end
    end
    if IsSafeNumber(now) then
        self._lastRefreshTime = now
    end
    local displayAngle = self:SmoothRelativeAngle(rawRelAngle, dt or self.UPDATE_INTERVAL)

    local r, g, b = ColorForAngle(math.abs(displayAngle))
    f.arrow:SetVertexColor(r, g, b)

    local cell = self:SelectSpriteCell(displayAngle)
    if self._lastCell ~= cell then
        local col = cell % self.TEXTURE_COLUMNS
        local row = math.floor(cell / self.TEXTURE_COLUMNS)
        f.arrow:SetTexCoord(
            (col * self.CELL_WIDTH) / 512,
            ((col + 1) * self.CELL_WIDTH) / 512,
            (row * self.CELL_HEIGHT) / 512,
            ((row + 1) * self.CELL_HEIGHT) / 512
        )
        self._lastCell = cell
    end

    f.distText:SetText(self:FormatDistanceAndETA(finalDist, self.target.travelMode))
    local title = self.target.title or ""
    local sub = self.target.subtitle
    f.descText:SetText(sub and (title .. "\n" .. sub) or title)
    f:Show()
end

if _G.CreateFrame then
    local ticker = _G.CreateFrame("Frame")
    if ticker.SetScript then
        local accum = 0
        local offPathAccum = 0
        local proxAccum = 0
        ticker:SetScript("OnUpdate", function(_, elapsed)
            local dt = elapsed or 0
            accum = accum + dt
            offPathAccum = offPathAccum + dt
            proxAccum = proxAccum + dt
            if accum < Arrow.UPDATE_INTERVAL then return end
            local stepDt = accum
            accum = 0
            local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
            local onTaxi = _G.UnitOnTaxi and _G.UnitOnTaxi("player") == true or false
            if CR.activeJourney and CR.activeJourney.legs and #CR.activeJourney.legs > 1 and CR.Navigation.TravelOracle and pos then
                local _, idx = CR.Navigation.TravelOracle:GetActiveLeg(CR.activeJourney, pos, { onTaxi = onTaxi })
                if idx and idx ~= CR.activeLegIdx and CR.lastSnapshot and CR.currentPlan and CR.EventBus and CR.EventBus.DispatchPlan then
                    CR.lastSnapshot.position = pos
                    CR.lastSnapshot.onTaxi = onTaxi
                    CR.EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
                    return
                end
            end
            if offPathAccum >= 0.5 then
                offPathAccum = 0
                if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.CheckOffPath and pos and Arrow.target then
                    local snap = CR.lastSnapshot
                    if snap then snap.onTaxi = onTaxi end
                    CR.Navigation.TerrainPathfinder:CheckOffPath(pos, snap)
                end
            end
            if proxAccum >= 1.0 then
                proxAccum = 0
                if not onTaxi and pos and CR.currentPlan and CR.currentPlan.orderedNodes
                    and CR.EventBus and CR.EventBus.MarkDirty
                then
                    local net = CR.Navigation and CR.Navigation.TravelNetwork
                    local wp = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
                    local px = (wp and wp.x) or pos.x or 0
                    local py = (wp and wp.y) or pos.y or 0
                    local pMap = pos.uiMapID or 0
                    local dx = px - (Arrow._lastProxX or 0)
                    local dy = py - (Arrow._lastProxY or 0)
                    local dSq = dx * dx + dy * dy
                    local scaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (dSq * 1600) or dSq
                    local moved = (Arrow._lastProxPlan ~= CR.currentPlan)
                        or (Arrow._lastProxMap ~= pMap)
                        or (scaleSq >= 144)
                    if moved then
                        local now = _G.GetTime and _G.GetTime() or 0
                        if (now - (Arrow._lastProxTrigger or 0)) >= 3.0 then
                            Arrow._lastProxX = px
                            Arrow._lastProxY = py
                            Arrow._lastProxMap = pMap
                            Arrow._lastProxPlan = CR.currentPlan
                            if CR.Automation and CR.Automation.VendorRouting
                                and CR.Automation.VendorRouting.ShouldTriggerLiveUpdate
                                and CR.Automation.VendorRouting:ShouldTriggerLiveUpdate(CR.currentPlan, pos, CR.lastSnapshot, true)
                            then
                                Arrow._lastProxTrigger = now
                                CR.EventBus:MarkDirty("vendor_proximity", true)
                            elseif #CR.currentPlan.orderedNodes >= 2
                                and CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.ShouldTriggerProximityPromotion
                                and CR.Solver.RouteSolver:ShouldTriggerProximityPromotion(CR.currentPlan, pos, CR.lastSnapshot)
                            then
                                Arrow._lastProxTrigger = now
                                CR.EventBus:MarkDirty("proximity_step", true)
                            end
                        end
                    end
                end
            end
            if Arrow.target then
                Arrow:RefreshNow(stepDt)
            end
        end)
    end
    Arrow.ticker = ticker
end
