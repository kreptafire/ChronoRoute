-- Built-in Crazy Arrow with smart-path lookahead, live ETA, and brief NPC/objective descriptions.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Arrow = {}
CR.Navigation.Arrow = Arrow

local IsSafeNumber = CR.IsSafeNumber

Arrow.TEXTURE_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\Arrow.blp"
Arrow.TEXTURE_COLUMNS = 9
Arrow.TEXTURE_ROWS = 12
Arrow.CELL_WIDTH = 56
Arrow.CELL_HEIGHT = 42
Arrow.OVERLAY_ARROW_WIDTH = 36
Arrow.OVERLAY_ARROW_HEIGHT = 27
Arrow.OVERLAY_ARROW_COLOR = { 0.30, 0.84, 1.00, 0.94 }
Arrow.OVERLAY_ARROW_OFFSET_Y = 2
Arrow.ARRIVAL_TEXTURE_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\Arrow-UP.blp"
Arrow.ARRIVAL_TEXTURE_COLUMNS = 9
Arrow.ARRIVAL_TEXTURE_ROWS = 6
Arrow.ARRIVAL_TOTAL_CELLS = 54
Arrow.ARRIVAL_CELL_WIDTH = 53
Arrow.ARRIVAL_CELL_HEIGHT = 70
Arrow.ARRIVAL_DISPLAY_WIDTH = 46
Arrow.ARRIVAL_DISPLAY_HEIGHT = 60
Arrow.ARRIVAL_DISTANCE_YARDS = 15
Arrow.ARRIVAL_EXIT_DISTANCE_YARDS = 17
Arrow.ARRIVAL_FRAME_TIME = 0.016
Arrow.ARRIVAL_COLOR = { 0.15, 1.0, 0.25 }
Arrow.SPINNER_TRACK_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\SpinnerTrack.tga"
Arrow.SPINNER_ARC_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\SpinnerArc.tga"
Arrow.SPINNER_GOLD_COLOR = { 1.0, 0.82, 0.18 }
Arrow.LOOKAHEAD_YARDS = 25
Arrow.LOOKAHEAD_TIME_SEC = 2.6
Arrow.MIN_LOOKAHEAD_YARDS = 24
Arrow.MAX_LOOKAHEAD_YARDS = 75
Arrow.MAX_INTERCEPT_YARDS = 135
Arrow.TANGENT_SPAN_YARDS = 28
Arrow.OFF_PATH_YARDS = 45
Arrow.SMOOTH_TAU_SMALL = 0.14
Arrow.SMOOTH_TAU_LARGE = 0.045
Arrow.CELL_HYSTERESIS_RATIO = 0.56
Arrow.UPDATE_INTERVAL = 0
Arrow.DIST_UPDATE_INTERVAL = 0.10
Arrow.AREA_CHECK_INTERVAL = 0.20
Arrow.DEFAULT_POS = { p = "TOP", rp = "TOP", x = 0, y = -90 }
Arrow.UNLOCKED_BG_COLOR = { 0.08, 0.06, 0.02, 0.58 }
Arrow.UNLOCKED_BORDER_COLOR = { 1.00, 0.82, 0.20, 0.88 }
Arrow.UNLOCKED_PLACEHOLDER = "ChronoRoute Arrow\nDrag to move · Right-click to lock"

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
    local snapSpeed = CR.lastSnapshot and CR.lastSnapshot.travelSpeedYPS
    local indoors = (_G.IsIndoors and _G.IsIndoors() == true) or false
    if _G.GetUnitSpeed then
        local ok, cur, runSp, flySp, swimSp = pcall(_G.GetUnitSpeed, "player")
        if ok then
            if IsSafeNumber(cur) and cur > 0.5 then return cur end
            if _G.IsFlying and _G.IsFlying() and IsSafeNumber(flySp) and flySp > 0 then return flySp end
            if _G.IsSwimming and _G.IsSwimming() and IsSafeNumber(swimSp) and swimSp > 0 then return swimSp end
            if not indoors and IsSafeNumber(snapSpeed) and snapSpeed > 0.5 then
                return math.max(IsSafeNumber(runSp) and runSp or 0, snapSpeed)
            end
            if IsSafeNumber(runSp) and runSp > 0 then return runSp end
        end
    end
    if not indoors and IsSafeNumber(snapSpeed) and snapSpeed > 0.5 then
        return snapSpeed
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

local function BuildPolylineCumRem(wPts)
    if type(wPts) ~= "table" or #wPts < 2 then
        return nil
    end
    local n = #wPts
    local cum = {}
    cum[n] = 0
    for i = n - 1, 1, -1 do
        local a, b = wPts[i], wPts[i + 1]
        local segLen = 0
        if a and b and IsSafeNumber(a.x) and IsSafeNumber(a.y) and IsSafeNumber(b.x) and IsSafeNumber(b.y)
            and (a.instanceID or 1) == (b.instanceID or 1)
        then
            segLen = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        end
        cum[i] = (cum[i + 1] or 0) + segLen
    end
    return cum
end

local function ComputeRemainingFromProjection(wPts, bestSeg, bestProjX, bestProjY, crossTrack, cumRem)
    if not wPts or not bestSeg then return nil end
    local n = #wPts
    local b = wPts[bestSeg + 1]
    local segRem = 0
    if b and IsSafeNumber(b.x) and IsSafeNumber(b.y) then
        segRem = math.sqrt((b.x - bestProjX) ^ 2 + (b.y - bestProjY) ^ 2)
    end
    local tailRem = 0
    if cumRem and cumRem[bestSeg + 1] ~= nil then
        tailRem = cumRem[bestSeg + 1]
    else
        for i = bestSeg + 1, n - 1 do
            local p1, p2 = wPts[i], wPts[i + 1]
            if p1 and p2 and IsSafeNumber(p1.x) and IsSafeNumber(p1.y) and IsSafeNumber(p2.x) and IsSafeNumber(p2.y)
                and (p1.instanceID or 1) == (p2.instanceID or 1)
            then
                tailRem = tailRem + math.sqrt((p2.x - p1.x) ^ 2 + (p2.y - p1.y) ^ 2)
            end
        end
    end
    return (crossTrack or 0) + segRem + tailRem
end

function Arrow:ComputeRemainingPathDistance(polyline, playerW, fallbackDestW, cumRem)
    if type(polyline) == "table" and #polyline >= 3 and playerW and IsSafeNumber(playerW.x) and IsSafeNumber(playerW.y) then
        local wPts, bestSeg, _, bestDistSq, bestProjX, bestProjY = ProjectToWorldPolyline(self, polyline, playerW)
        if wPts and bestSeg then
            local rem = ComputeRemainingFromProjection(wPts, bestSeg, bestProjX, bestProjY, math.sqrt(bestDistSq), cumRem)
            if IsSafeNumber(rem) then
                return rem
            end
        end
    end
    if playerW and fallbackDestW and IsSafeNumber(playerW.x) and IsSafeNumber(playerW.y)
        and IsSafeNumber(fallbackDestW.x) and IsSafeNumber(fallbackDestW.y)
        and (playerW.instanceID or 1) == (fallbackDestW.instanceID or 1)
    then
        return math.sqrt((fallbackDestW.x - playerW.x) ^ 2 + (fallbackDestW.y - playerW.y) ^ 2)
    end
    return nil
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
function Arrow:ComputeSteeringTarget(polyline, playerW, speedYPS, facing, travelMode, cumRem, out)
    local wPts, bestSeg, bestT, bestDistSq, bestProjX, bestProjY = ProjectToWorldPolyline(self, polyline, playerW)
    if not wPts then return nil end

    local crossTrack = math.sqrt(bestDistSq)
    local pathRemainingDist = nil
    if #wPts >= 3 then
        pathRemainingDist = ComputeRemainingFromProjection(wPts, bestSeg, bestProjX, bestProjY, crossTrack, cumRem)
    end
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
    local res = out or {}
    res.x = aimX
    res.y = aimY
    res.instanceID = playerW.instanceID or 1
    res.crossTrack = crossTrack
    res.lookAhead = lookAhead
    res.alignCos = alignCos
    res.pathRemainingDist = pathRemainingDist
    return res
end

local function SmoothAngleField(self, field, rawAngle, dt)
    local target = NormalizeAngle(rawAngle)
    local prev = self[field]
    if prev == nil then
        self[field] = target
        return target
    end
    local diff = NormalizeAngle(target - prev)
    local tBlend = math.min(1, math.abs(diff) / (math.pi * 0.5))
    local tau = self.SMOOTH_TAU_SMALL + (self.SMOOTH_TAU_LARGE - self.SMOOTH_TAU_SMALL) * (tBlend * tBlend)
    local fallbackDt = (self.UPDATE_INTERVAL and self.UPDATE_INTERVAL > 0) and self.UPDATE_INTERVAL or 0.016
    local clampedDt = math.min(0.25, math.max(0.001, IsSafeNumber(dt) and dt or fallbackDt))
    local alpha = 1 - math.exp(-clampedDt / math.max(0.02, tau))
    local nextVal = NormalizeAngle(prev + diff * alpha)
    self[field] = nextVal
    return nextVal
end

function Arrow:SmoothRelativeAngle(rawRelAngle, dt)
    return SmoothAngleField(self, "_smoothedRelAngle", rawRelAngle, dt)
end

function Arrow:SmoothWorldBearing(rawBearing, dt)
    return SmoothAngleField(self, "_smoothedBearing", rawBearing, dt)
end

function Arrow:SelectSpriteCell(angle, lastCellField)
    local field = lastCellField or "_lastCell"
    local lastCell = self[field]
    local norm = NormalizeAngle(angle)
    if lastCell ~= nil then
        local centerAngle = lastCell * CELL_STEP
        if math.abs(NormalizeAngle(norm - centerAngle)) <= (CELL_STEP * self.CELL_HYSTERESIS_RATIO) then
            return lastCell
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

local function SafeTexColor(tex, c)
    if not tex or not c then return end
    if type(tex.SetColorTexture) == "function" then
        tex:SetColorTexture(c[1], c[2], c[3], c[4])
    elseif type(tex.SetVertexColor) == "function" then
        tex:SetVertexColor(c[1], c[2], c[3], c[4])
    end
end

local function SetDescText(self, f, txt)
    local nextStr = tostring(txt or "")
    if self._lastDescText ~= nextStr then
        self._lastDescText = nextStr
        if f.descText and f.descText.SetText then
            f.descText:SetText(nextStr)
        end
        if self.UpdateFrameHitbox then
            self:UpdateFrameHitbox()
        end
    end
end

function Arrow:IsLocked()
    return not (CR.Config and CR.Config.Get and CR.Config:Get("arrowLocked") == false)
end

function Arrow:UpdateFrameHitbox()
    local f = self.frame
    if not f or type(f.SetSize) ~= "function" then return end
    local locked = self:IsLocked()
    local distH = (f.distText and f.distText.GetStringHeight and f.distText:GetStringHeight()) or 12
    local descH = (f.descText and f.descText.GetStringHeight and f.descText:GetStringHeight()) or 18
    local hintH = (not locked) and 18 or 0
    local overlayShown = (f.overlayArrow and f.overlayArrow.IsShown and f.overlayArrow:IsShown() == true)
    local arrowH = (f.arrow and f.arrow.IsShown and f.arrow:IsShown() == false)
        and (overlayShown and (self.OVERLAY_ARROW_HEIGHT or 27) or 10)
        or (self._isArrivalArrow and (self.ARRIVAL_DISPLAY_HEIGHT or 60) or (self.CELL_HEIGHT or 42))
    local h = math.max(96, math.ceil(arrowH + distH + descH + hintH + 18))
    local w = (not locked) and 260 or 240
    f:SetSize(w, h)
end

function Arrow:ApplyLockState()
    local f = self.frame
    if not f then return end
    local locked = self:IsLocked()
    local ov = f.dragOverlay
    if ov then
        for _, key in ipairs({ "bg", "top", "bottom", "left", "right", "hint" }) do
            local elem = ov[key]
            if elem then
                if locked and elem.Hide then elem:Hide()
                elseif not locked and elem.Show then elem:Show() end
            end
        end
    end
    self:UpdateFrameHitbox()
end

function Arrow:SetLocked(locked)
    CR.Config:Init()
    CR.Config:Set("arrowLocked", locked == true)
    local f = self:EnsureFrame()
    self:ApplyLockState()
    if f then
        if not self:IsLocked() then
            if not self.target then
                if f.arrow and f.arrow.Show then f.arrow:Show() end
                if f.distText and f.distText.SetText then f.distText:SetText("Unlocked") end
                SetDescText(self, f, self.UNLOCKED_PLACEHOLDER)
            end
            if f.Show then f:Show() end
        elseif not self.target then
            if f.Hide then f:Hide() end
        end
    end
    if self.contextMenu and self.contextMenu.Hide then
        self.contextMenu:Hide()
    end
end

function Arrow:ResetPosition()
    CR.Config:Init()
    CR.Config:Set("arrowPos", nil)
    local f = self:EnsureFrame()
    if f then
        if f.ClearAllPoints then f:ClearAllPoints() end
        if f.SetPoint and _G.UIParent then
            local dp = self.DEFAULT_POS
            f:SetPoint(dp.p, _G.UIParent, dp.rp, dp.x, dp.y)
        end
    end
    if self.contextMenu and self.contextMenu.Hide then
        self.contextMenu:Hide()
    end
end

function Arrow:EnsureContextMenuFrame()
    if self.contextMenu or not _G.CreateFrame or not _G.UIParent then return self.contextMenu end
    local m = _G.CreateFrame("Frame", "ChronoRouteArrowMenuFrame", _G.UIParent)
    if not m then return nil end
    if m.SetSize then m:SetSize(164, 72) end
    if m.SetFrameStrata then m:SetFrameStrata("DIALOG") end
    if m.SetClampedToScreen then m:SetClampedToScreen(true) end
    if m.EnableMouse then m:EnableMouse(true) end

    if m.CreateTexture then
        local bg = m:CreateTexture(nil, "BACKGROUND")
        if bg then
            SafeTexColor(bg, { 0.05, 0.05, 0.07, 0.94 })
            if bg.SetAllPoints then bg:SetAllPoints(m) end
        end
        local borderTop = m:CreateTexture(nil, "BORDER")
        local borderBottom = m:CreateTexture(nil, "BORDER")
        local borderLeft = m:CreateTexture(nil, "BORDER")
        local borderRight = m:CreateTexture(nil, "BORDER")
        for _, b in ipairs({ borderTop, borderBottom, borderLeft, borderRight }) do
            SafeTexColor(b, self.UNLOCKED_BORDER_COLOR)
        end
        if borderTop and borderTop.SetHeight then
            borderTop:SetHeight(1)
            if borderTop.SetPoint then borderTop:SetPoint("TOPLEFT", m, "TOPLEFT", 0, 0); borderTop:SetPoint("TOPRIGHT", m, "TOPRIGHT", 0, 0) end
        end
        if borderBottom and borderBottom.SetHeight then
            borderBottom:SetHeight(1)
            if borderBottom.SetPoint then borderBottom:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 0, 0); borderBottom:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", 0, 0) end
        end
        if borderLeft and borderLeft.SetWidth then
            borderLeft:SetWidth(1)
            if borderLeft.SetPoint then borderLeft:SetPoint("TOPLEFT", m, "TOPLEFT", 0, 0); borderLeft:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 0, 0) end
        end
        if borderRight and borderRight.SetWidth then
            borderRight:SetWidth(1)
            if borderRight.SetPoint then borderRight:SetPoint("TOPRIGHT", m, "TOPRIGHT", 0, 0); borderRight:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", 0, 0) end
        end
    end

    if m.CreateFontString then
        local hdr = m:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if hdr then
            if hdr.SetPoint then hdr:SetPoint("TOPLEFT", m, "TOPLEFT", 8, -6) end
            if hdr.SetText then hdr:SetText("ChronoRoute Arrow") end
            if hdr.SetTextColor then hdr:SetTextColor(1, 0.84, 0.18) end
            m.headerText = hdr
        end
    end

    local function makeBtn(yOff, onClick)
        local ok, btn = pcall(_G.CreateFrame, "Button", nil, m, "UIPanelButtonTemplate")
        if not ok or not btn then
            btn = _G.CreateFrame("Button", nil, m)
        end
        if btn then
            if btn.SetSize then btn:SetSize(148, 20) end
            if btn.SetPoint then btn:SetPoint("TOP", m, "TOP", 0, yOff) end
            if btn.SetScript then btn:SetScript("OnClick", onClick) end
        end
        return btn
    end

    m.lockBtn = makeBtn(-22, function()
        Arrow:SetLocked(not Arrow:IsLocked())
    end)
    m.resetBtn = makeBtn(-45, function()
        Arrow:ResetPosition()
    end)
    if m.resetBtn and m.resetBtn.SetText then
        m.resetBtn:SetText("Reset Position")
    end
    if m.Hide then m:Hide() end
    self.contextMenu = m
    return m
end

function Arrow:ShowContextMenu(anchorFrame)
    if _G.MenuUtil and type(_G.MenuUtil.CreateContextMenu) == "function" then
        _G.MenuUtil.CreateContextMenu(anchorFrame or self.frame, function(_, rootDescription)
            if not rootDescription then return end
            if rootDescription.CreateTitle then
                rootDescription:CreateTitle("ChronoRoute Arrow")
            end
            if rootDescription.CreateButton then
                local lockLabel = Arrow:IsLocked() and "Unlock Arrow" or "Lock Arrow"
                rootDescription:CreateButton(lockLabel, function()
                    Arrow:SetLocked(not Arrow:IsLocked())
                end)
                rootDescription:CreateButton("Reset Position", function()
                    Arrow:ResetPosition()
                end)
            end
        end)
        return "MenuUtil"
    end
    local m = self:EnsureContextMenuFrame()
    if not m then return nil end
    if m.IsShown and m:IsShown() == true then
        if m.Hide then m:Hide() end
        return "hidden"
    end
    if m.lockBtn and m.lockBtn.SetText then
        m.lockBtn:SetText(self:IsLocked() and "Unlock Arrow" or "Lock Arrow")
    end
    if anchorFrame then
        if m.ClearAllPoints then m:ClearAllPoints() end
        if m.SetPoint then m:SetPoint("TOPLEFT", anchorFrame, "TOPRIGHT", 6, 0) end
    end
    if m.Show then m:Show() end
    return "fallback"
end

function Arrow:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteArrowFrame", _G.UIParent)
    if f.SetSize then f:SetSize(240, 108) end
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
    if f.SetMovable then f:SetMovable(true) end
    if f.EnableMouse then f:EnableMouse(true) end
    if f.RegisterForDrag then f:RegisterForDrag("LeftButton") end
    if f.SetScript then
        f:SetScript("OnDragStart", function(selfFrame)
            if not Arrow:IsLocked() and selfFrame.StartMoving then
                selfFrame:StartMoving()
            end
        end)
        f:SetScript("OnDragStop", function(selfFrame)
            if not Arrow:IsLocked() then
                if selfFrame.StopMovingOrSizing then selfFrame:StopMovingOrSizing() end
                if selfFrame.GetPoint then
                    local p, _, rp, x, y = selfFrame:GetPoint(1)
                    if CR.Config and CR.Config.Set and p then
                        CR.Config:Set("arrowPos", { p = p, rp = rp, x = x, y = y })
                    end
                end
            end
        end)
        f:SetScript("OnMouseUp", function(selfFrame, button)
            if button == "RightButton" then
                Arrow:ShowContextMenu(selfFrame)
            end
        end)
    end

    local savedPos = CR.Config and CR.Config.Get and CR.Config:Get("arrowPos")
    if f.SetPoint then
        if savedPos and savedPos.p then
            f:SetPoint(savedPos.p, _G.UIParent, savedPos.rp or savedPos.p, savedPos.x or 0, savedPos.y or -90)
        else
            local dp = self.DEFAULT_POS
            f:SetPoint(dp.p, _G.UIParent, dp.rp, dp.x, dp.y)
        end
    end

    if f.CreateTexture then
        local dragBg = f:CreateTexture(nil, "BACKGROUND")
        if dragBg then
            SafeTexColor(dragBg, self.UNLOCKED_BG_COLOR)
            if dragBg.SetAllPoints then dragBg:SetAllPoints(f) end
            if dragBg.Hide then dragBg:Hide() end
        end
        local bTop = f:CreateTexture(nil, "BORDER")
        local bBottom = f:CreateTexture(nil, "BORDER")
        local bLeft = f:CreateTexture(nil, "BORDER")
        local bRight = f:CreateTexture(nil, "BORDER")
        for _, bt in ipairs({ bTop, bBottom, bLeft, bRight }) do
            SafeTexColor(bt, self.UNLOCKED_BORDER_COLOR)
            if bt and bt.Hide then bt:Hide() end
        end
        if bTop and bTop.SetHeight then
            bTop:SetHeight(1)
            if bTop.SetPoint then bTop:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); bTop:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0) end
        end
        if bBottom and bBottom.SetHeight then
            bBottom:SetHeight(1)
            if bBottom.SetPoint then bBottom:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0); bBottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0) end
        end
        if bLeft and bLeft.SetWidth then
            bLeft:SetWidth(1)
            if bLeft.SetPoint then bLeft:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); bLeft:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0) end
        end
        if bRight and bRight.SetWidth then
            bRight:SetWidth(1)
            if bRight.SetPoint then bRight:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0); bRight:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0) end
        end
        local dragHint = f.CreateFontString and f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") or nil
        if dragHint then
            if dragHint.SetPoint then dragHint:SetPoint("BOTTOM", f, "BOTTOM", 0, 4) end
            if dragHint.SetWidth then dragHint:SetWidth(250) end
            if dragHint.SetJustifyH then dragHint:SetJustifyH("CENTER") end
            if dragHint.SetTextColor then dragHint:SetTextColor(1, 0.86, 0.35) end
            if dragHint.SetText then dragHint:SetText("Drag to move · Right-click to lock") end
            if dragHint.Hide then dragHint:Hide() end
        end
        f.dragOverlay = { bg = dragBg, top = bTop, bottom = bBottom, left = bLeft, right = bRight, hint = dragHint }
    end

    local tex = f:CreateTexture(nil, "OVERLAY")
    if tex then
        if tex.SetSize then tex:SetSize(self.CELL_WIDTH, self.CELL_HEIGHT) end
        if tex.SetPoint then tex:SetPoint("TOP", f, "TOP", 0, -4) end
        if tex.SetTexture then tex:SetTexture(self.TEXTURE_PATH) end
    end
    f.arrow = tex

    -- Secondary smaller blue arrow layered slightly above main Crazy Arrow (like clock hands) for medium-term blue objectives
    local ovTex = f.CreateTexture and (f:CreateTexture(nil, "OVERLAY", nil, 2) or f:CreateTexture(nil, "OVERLAY")) or nil
    if ovTex then
        if ovTex.SetSize then ovTex:SetSize(self.OVERLAY_ARROW_WIDTH or 36, self.OVERLAY_ARROW_HEIGHT or 27) end
        if ovTex.SetPoint and tex then ovTex:SetPoint("CENTER", tex, "CENTER", 0, self.OVERLAY_ARROW_OFFSET_Y or 2) end
        if ovTex.SetTexture then ovTex:SetTexture(self.TEXTURE_PATH) end
        local oc = self.OVERLAY_ARROW_COLOR or { 0.30, 0.84, 1.00, 0.94 }
        if ovTex.SetVertexColor then ovTex:SetVertexColor(oc[1], oc[2], oc[3], oc[4]) end
        if ovTex.Hide then ovTex:Hide() end
    end
    f.overlayArrow = ovTex

    -- Subtle gold border shown only around cropped square travel-action icons (Hearthstone, Portal, Zeppelin, Tram, etc.)
    if _G.CreateFrame and tex then
        local iconBorder = _G.CreateFrame("Frame", nil, f)
        if iconBorder then
            if iconBorder.SetPoint then
                iconBorder:SetPoint("TOPLEFT", tex, "TOPLEFT", -1, 1)
                iconBorder:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 1, -1)
            end
            if iconBorder.CreateTexture then
                local function makeEdge(p1, p2, w, h)
                    local e = iconBorder:CreateTexture(nil, "OVERLAY")
                    if not e then return end
                    if e.SetPoint then
                        e:SetPoint(p1, iconBorder, p1, 0, 0)
                        e:SetPoint(p2, iconBorder, p2, 0, 0)
                    end
                    if w and e.SetWidth then e:SetWidth(w) end
                    if h and e.SetHeight then e:SetHeight(h) end
                    if e.SetColorTexture then e:SetColorTexture(1.0, 0.82, 0.18, 0.90) end
                end
                makeEdge("TOPLEFT", "TOPRIGHT", nil, 1)
                makeEdge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
                makeEdge("TOPLEFT", "BOTTOMLEFT", 1, nil)
                makeEdge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
            end
            if iconBorder.Hide then iconBorder:Hide() end
            f.iconBorder = iconBorder
        end
    end

    -- Pre-allocated Windows-11 gold donut progress indicator shown only when no route target exists yet
    local calcFrame = _G.CreateFrame("Frame", nil, f)
    if calcFrame then
        if calcFrame.SetSize then calcFrame:SetSize(34, 34) end
        if calcFrame.SetPoint and tex then calcFrame:SetPoint("CENTER", tex, "CENTER", 0, 0) end

        local gold = self.SPINNER_GOLD_COLOR or { 1.0, 0.82, 0.18 }
        local cTrack = calcFrame.CreateTexture and calcFrame:CreateTexture(nil, "BACKGROUND") or nil
        if cTrack then
            if cTrack.SetAllPoints then cTrack:SetAllPoints(calcFrame) end
            if cTrack.SetTexture then cTrack:SetTexture(self.SPINNER_TRACK_PATH) end
            if cTrack.SetVertexColor then cTrack:SetVertexColor(gold[1], gold[2], gold[3], 0.22) end
            calcFrame.track = cTrack
        end

        local cSpin = calcFrame.CreateTexture and calcFrame:CreateTexture(nil, "OVERLAY") or nil
        if cSpin then
            if cSpin.SetAllPoints then cSpin:SetAllPoints(calcFrame) end
            if cSpin.SetTexture then cSpin:SetTexture(self.SPINNER_ARC_PATH) end
            if cSpin.SetVertexColor then cSpin:SetVertexColor(gold[1], gold[2], gold[3], 1.0) end
            calcFrame.spinner = cSpin
        end

        if calcFrame.Hide then calcFrame:Hide() end
        f.calcFrame = calcFrame
    end

    local distText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if distText then
        if distText.SetPoint then distText:SetPoint("TOP", tex, "BOTTOM", 0, -2) end
        if distText.SetWidth then distText:SetWidth(240) end
        if distText.SetJustifyH then distText:SetJustifyH("CENTER") end
    end
    f.distText = distText

    local descText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if descText then
        if descText.SetPoint then descText:SetPoint("TOP", distText, "BOTTOM", 0, -2) end
        if descText.SetWidth then descText:SetWidth(280) end
        if descText.SetJustifyH then descText:SetJustifyH("CENTER") end
        if descText.SetTextColor then descText:SetTextColor(1, 0.92, 0.65) end
    end
    f.descText = descText

    if f.Hide then f:Hide() end
    self.frame = f
    self:ApplyLockState()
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

local function HideCalcIndicator(self, f)
    if f and f.calcFrame and f.calcFrame.Hide and (not f.calcFrame.IsShown or f.calcFrame:IsShown()) then
        f.calcFrame:Hide()
    end
    self._lastCalcPctQ = nil
end

local function HideOverlayArrow(self, f)
    if f and f.overlayArrow and f.overlayArrow.Hide and (not f.overlayArrow.IsShown or f.overlayArrow:IsShown()) then
        f.overlayArrow:Hide()
    end
    self._overlayLastCell = nil
end

local function UpdateOverlayArrow(self, f, wp, speed, facing, dt, allowShow)
    if not f or not f.overlayArrow then return false end
    local enabled = (CR.Config and CR.Config.Get and CR.Config:Get("showOverlayArrow") == true)
    local ov = self.overlayTarget
    local ovWt = ov and (ov.worldPos or ov.pos)
    if not allowShow or not enabled or not ov or not wp or not ovWt
        or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y)
        or not IsSafeNumber(ovWt.x) or not IsSafeNumber(ovWt.y)
        or (wp.instanceID or 1) ~= (ovWt.instanceID or 1)
    then
        HideOverlayArrow(self, f)
        return false
    end
    self._overlaySteerScratch = self._overlaySteerScratch or {}
    local ovAim = self:ComputeSteeringTarget(
        ov.worldPolyline or ov.polyline,
        wp,
        speed or 11.2,
        facing or 0,
        "walk",
        ov.polylineCumRem,
        self._overlaySteerScratch
    ) or ovWt
    local westDelta = ovAim.y - wp.y
    local northDelta = ovAim.x - wp.x
    local rawBearing = math.atan2(westDelta, northDelta)
    local smoothBearing = SmoothAngleField(self, "_overlaySmoothedBearing", rawBearing, dt or 0.016)
    local displayAngle = NormalizeAngle(smoothBearing - (facing or 0))
    local oc = self.OVERLAY_ARROW_COLOR or { 0.30, 0.84, 1.00, 0.94 }
    if f.overlayArrow.SetVertexColor then
        f.overlayArrow:SetVertexColor(oc[1], oc[2], oc[3], oc[4])
    end
    local cell = self:SelectSpriteCell(displayAngle, "_overlayLastCell")
    if self._overlayLastCell ~= cell and f.overlayArrow.SetTexCoord then
        local col = cell % self.TEXTURE_COLUMNS
        local row = math.floor(cell / self.TEXTURE_COLUMNS)
        f.overlayArrow:SetTexCoord(
            (col * self.CELL_WIDTH) / 512,
            ((col + 1) * self.CELL_WIDTH) / 512,
            (row * self.CELL_HEIGHT) / 512,
            ((row + 1) * self.CELL_HEIGHT) / 512
        )
        self._overlayLastCell = cell
    end
    if f.overlayArrow.Show and (not f.overlayArrow.IsShown or not f.overlayArrow:IsShown()) then
        f.overlayArrow:Show()
    end
    return true
end

Arrow.ACTION_ICONS = {
    hearth        = { texture = "Interface\\Icons\\INV_Misc_Rune_01", crop = true, size = 42 },
    taxi          = { texture = "Interface\\Minimap\\Tracking\\FlightMaster", crop = false, size = 44 },
    boat          = { texture = "Interface\\AddOns\\ChronoRoute\\Assets\\BoatIcon.tga", crop = false, size = 44 },
    zeppelin      = { texture = "Interface\\Icons\\Trade_Engineering", crop = true, size = 42 },
    tram          = { texture = "Interface\\Icons\\Trade_Engineering", crop = true, size = 42 },
    portal        = { texture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", crop = true, size = 42 },
    spell         = { texture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", crop = true, size = 42 },
    item_teleport = { texture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", crop = true, size = 42 },
    dead_release  = { texture = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", crop = true, size = 42 },
}

function Arrow:ResolveActionIcon(target)
    if type(target) ~= "table" then return nil end
    local key = target.travelMode
    if (key == nil or key == "walk") and target.nodeKind == "dead_release" then
        key = "dead_release"
    end
    if not key or key == "walk" then return nil end
    local base = self.ACTION_ICONS and self.ACTION_ICONS[key]
    if not base then return nil end

    local tex = base.texture
    if key == "spell" and type(target.spellID) == "number" and target.spellID > 0 then
        local liveTex = nil
        if _G.C_Spell and type(_G.C_Spell.GetSpellTexture) == "function" then
            local ok, t = pcall(_G.C_Spell.GetSpellTexture, target.spellID)
            if ok and t then liveTex = t end
        elseif type(_G.GetSpellTexture) == "function" then
            local ok, t = pcall(_G.GetSpellTexture, target.spellID)
            if ok and t then liveTex = t end
        end
        if liveTex then tex = liveTex end
    elseif (key == "hearth" or key == "item_teleport") and type(target.itemID) == "number" and target.itemID > 0 then
        local liveTex = nil
        if _G.C_Item and type(_G.C_Item.GetItemIconByID) == "function" then
            local ok, t = pcall(_G.C_Item.GetItemIconByID, target.itemID)
            if ok and t then liveTex = t end
        elseif type(_G.GetItemIcon) == "function" then
            local ok, t = pcall(_G.GetItemIcon, target.itemID)
            if ok and t then liveTex = t end
        end
        if liveTex then tex = liveTex end
    end

    return {
        key = key .. ":" .. tostring(tex),
        mode = key,
        texture = tex,
        crop = base.crop == true,
        size = base.size or 42,
    }
end

local function SwitchToActionIcon(self, f, iconSpec)
    if not iconSpec then return end
    if self._actionIconKey == iconSpec.key then return end
    self._isArrivalArrow = false
    self._actionIconKey = iconSpec.key
    self._arrivalFrame = 0
    self._arrivalElapsed = 0
    self._lastArrivalCell = nil
    self._lastCell = nil
    self._lastColorKey = nil
    if f and f.arrow then
        if f.arrow.SetTexture then f.arrow:SetTexture(iconSpec.texture) end
        if f.arrow.SetSize then f.arrow:SetSize(iconSpec.size, iconSpec.size) end
        if f.arrow.SetTexCoord then
            if iconSpec.crop then
                f.arrow:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            else
                f.arrow:SetTexCoord(0, 1, 0, 1)
            end
        end
        if f.arrow.SetVertexColor then f.arrow:SetVertexColor(1, 1, 1, 1) end
    end
    if f and f.iconBorder then
        if iconSpec.crop then
            if f.iconBorder.Show then f.iconBorder:Show() end
        else
            if f.iconBorder.Hide then f.iconBorder:Hide() end
        end
    end
    if self.UpdateFrameHitbox then self:UpdateFrameHitbox() end
end

local function SwitchToNavigationSprite(self, f)
    if not self._isArrivalArrow and not self._actionIconKey then return end
    self._isArrivalArrow = false
    self._actionIconKey = nil
    self._arrivalFrame = 0
    self._arrivalElapsed = 0
    self._lastArrivalCell = nil
    self._lastCell = nil
    self._lastColorKey = nil
    if f and f.iconBorder and f.iconBorder.Hide then f.iconBorder:Hide() end
    if f and f.arrow then
        if f.arrow.SetTexture then f.arrow:SetTexture(self.TEXTURE_PATH) end
        if f.arrow.SetSize then f.arrow:SetSize(self.CELL_WIDTH, self.CELL_HEIGHT) end
        if self.UpdateFrameHitbox then self:UpdateFrameHitbox() end
    end
end

local function SwitchToArrivalSprite(self, f)
    if self._isArrivalArrow and not self._actionIconKey then return end
    self._isArrivalArrow = true
    self._actionIconKey = nil
    self._arrivalFrame = 0
    self._arrivalElapsed = 0
    self._lastArrivalCell = nil
    self._lastCell = nil
    self._lastColorKey = nil
    if f and f.iconBorder and f.iconBorder.Hide then f.iconBorder:Hide() end
    if f and f.arrow then
        if f.arrow.SetTexture then f.arrow:SetTexture(self.ARRIVAL_TEXTURE_PATH) end
        if f.arrow.SetSize then
            f.arrow:SetSize(self.ARRIVAL_DISPLAY_WIDTH or 46, self.ARRIVAL_DISPLAY_HEIGHT or 60)
        end
        local c = self.ARRIVAL_COLOR or { 0.15, 1.0, 0.25 }
        if f.arrow.SetVertexColor then f.arrow:SetVertexColor(c[1], c[2], c[3]) end
        if self.UpdateFrameHitbox then self:UpdateFrameHitbox() end
    end
end

function Arrow:StepArrivalAnimation(f, dt)
    if not f or not f.arrow or type(f.arrow.SetTexCoord) ~= "function" then return end
    local frameTime = self.ARRIVAL_FRAME_TIME or 0.016
    local total = self.ARRIVAL_TOTAL_CELLS or 54
    local cols = self.ARRIVAL_TEXTURE_COLUMNS or 9
    local cw = self.ARRIVAL_CELL_WIDTH or 53
    local ch = self.ARRIVAL_CELL_HEIGHT or 70
    local clampedDt = math.min(0.25, math.max(0, IsSafeNumber(dt) and dt or 0))
    self._arrivalElapsed = (self._arrivalElapsed or 0) + clampedDt
    local iters = math.floor(self._arrivalElapsed / frameTime)
    if iters > 0 or self._lastArrivalCell == nil then
        if iters > 0 then
            self._arrivalElapsed = self._arrivalElapsed - iters * frameTime
        end
        local cell = ((self._arrivalFrame or 0) + iters) % total
        self._arrivalFrame = cell
        if self._lastArrivalCell ~= cell then
            local col = cell % cols
            local row = math.floor(cell / cols)
            f.arrow:SetTexCoord(
                (col * cw) / 512,
                ((col + 1) * cw) / 512,
                (row * ch) / 512,
                ((row + 1) * ch) / 512
            )
            self._lastArrivalCell = cell
        end
    end
end

local function NotifyDockSmartCalc(active, progress)
    local td = CR.UI and CR.UI.TrackerDock
    if td and type(td.SetSmartCalculatingState) == "function" then
        td:SetSmartCalculatingState(active == true, progress)
    end
end

function Arrow:SetCalculatingState(active, progress, stageLabel)
    self._routeCalcActive = (active == true)
    self._routeCalcProgress = math.max(0, math.min(1, tonumber(progress) or 0))
    self._routeCalcStage = stageLabel
    if self._routeCalcActive then
        self:EnsureFrame()
        self:RefreshNow(0)
    elseif self.frame then
        self:RefreshNow(0)
    end
end

function Arrow:SetTarget(target)
    self.target = target
    if self.target then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        if self.target.pos and net and net.ToWorldPos then
            self.target.worldPos = net:ToWorldPos(self.target.pos) or self.target.pos
        end
        self.target.worldPolyline = ResolveWorldList(self.target.polyline)
        self.target.polylineCumRem = BuildPolylineCumRem(self.target.worldPolyline)
    end
    self._lastAreaEvalRev = nil
    self._lastAreaEvalIndoors = nil
    self._lastAreaSuppressed = nil
    self._smoothedRelAngle = nil
    self._smoothedBearing = nil
    self._lastRefreshTime = nil
    self._lastCell = nil
    self._lastColorKey = nil
    self._lastDistText = nil
    self._lastCalcPctQ = nil
    self:RefreshNow()
end

function Arrow:SetSmartPathState(isSmartPath, awaitingSmartPath)
    if not self.target then return end
    self.target.isSmartPath = (isSmartPath == true)
    self.target.awaitingSmartPath = (awaitingSmartPath == true) and not self.target.isSmartPath
    self:RefreshNow()
end

function Arrow:UpdatePolyline(polyline, isSmartPath)
    if not self.target then return end
    self.target.polyline = polyline
    self.target.worldPolyline = ResolveWorldList(polyline)
    self.target.polylineCumRem = BuildPolylineCumRem(self.target.worldPolyline)
    if isSmartPath ~= nil then
        self.target.isSmartPath = (isSmartPath == true)
        if isSmartPath == true then
            self.target.awaitingSmartPath = false
        end
    end
    self._lastAreaEvalRev = nil
    self._lastDistText = nil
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
            SetDescText(self, f, inAreaText or title or "In Quest Area")
        else
            SetDescText(self, f, subtitle and (tostring(title or "") .. "\n" .. tostring(subtitle)) or (title or ""))
        end
    end
end

function Arrow:SetOverlayTarget(overlayTarget)
    if not overlayTarget or not overlayTarget.pos then
        self.overlayTarget = nil
        self._overlaySmoothedBearing = nil
        self._overlayLastCell = nil
        if self.frame then
            HideOverlayArrow(self, self.frame)
        end
        return
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(overlayTarget.pos)) or overlayTarget.pos
    local prev = self.overlayTarget
    local prevW = prev and (prev.worldPos or prev.pos)
    local sameDest = prevW and wPos and IsSafeNumber(prevW.x) and IsSafeNumber(prevW.y)
        and IsSafeNumber(wPos.x) and IsSafeNumber(wPos.y)
        and (prevW.instanceID or 1) == (wPos.instanceID or 1)
        and (((prevW.x - wPos.x) ^ 2 + (prevW.y - wPos.y) ^ 2) <= 25)
    local wPoly = ResolveWorldList(overlayTarget.polyline)
    self.overlayTarget = {
        pos = overlayTarget.pos,
        worldPos = wPos,
        polyline = overlayTarget.polyline,
        worldPolyline = wPoly,
        polylineCumRem = BuildPolylineCumRem(wPoly),
    }
    if not sameDest then
        self._overlaySmoothedBearing = nil
        self._overlayLastCell = nil
    end
    if self.frame then
        self:RefreshNow()
    end
end

function Arrow:UpdateOverlayPolyline(polyline)
    if not self.overlayTarget then return end
    self.overlayTarget.polyline = polyline
    self.overlayTarget.worldPolyline = ResolveWorldList(polyline)
    self.overlayTarget.polylineCumRem = BuildPolylineCumRem(self.overlayTarget.worldPolyline)
    if self.frame then
        self:RefreshNow()
    end
end

function Arrow:Clear()
    self.target = nil
    self.overlayTarget = nil
    self._overlaySmoothedBearing = nil
    self._overlayLastCell = nil
    self._lastAreaEvalRev = nil
    self._lastAreaEvalIndoors = nil
    self._lastAreaSuppressed = nil
    self._smoothedRelAngle = nil
    self._smoothedBearing = nil
    self._lastRefreshTime = nil
    self._lastCell = nil
    self._lastColorKey = nil
    self._lastDistText = nil
    self._lastDescText = nil
    self._lastCalcPctQ = nil
    self._calcSpinAngle = nil
    self._calcSpinPhase = nil
    NotifyDockSmartCalc(false, 0)
    if self.frame then
        HideCalcIndicator(self, self.frame)
        HideOverlayArrow(self, self.frame)
        SwitchToNavigationSprite(self, self.frame)
        if not self:IsLocked() then
            if self.frame.arrow and self.frame.arrow.Show then self.frame.arrow:Show() end
            if self.frame.distText and self.frame.distText.SetText then self.frame.distText:SetText("Unlocked") end
            SetDescText(self, self.frame, self.UNLOCKED_PLACEHOLDER)
            self:ApplyLockState()
            if self.frame.Show then self.frame:Show() end
        elseif self.frame.Hide then
            self.frame:Hide()
        end
    end
end

local function ReadLiveWorldPosFast(self)
    if _G.UnitPosition then
        local okPos, wy, wx, _, inst = pcall(_G.UnitPosition, "player")
        if okPos and IsSafeNumber(wy) and IsSafeNumber(wx) then
            local s = self._liveWpScratch
            if not s then
                s = { _isWorld = true }
                self._liveWpScratch = s
            end
            s.x = wy
            s.y = wx
            s.instanceID = IsSafeNumber(inst) and inst or 1
            s.uiMapID = (CR.lastSnapshot and CR.lastSnapshot.position and CR.lastSnapshot.position.uiMapID) or nil
            return s
        end
    end
    return CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition() or nil
end

function Arrow:RefreshNow(elapsed, opts)
    local f = self:EnsureFrame()
    if not f then return end
    local hideForDungeon = (CR.EventBus and CR.EventBus.ShouldHideDungeonNavigation and CR.EventBus:ShouldHideDungeonNavigation(CR.lastSnapshot) == true) or false
    if hideForDungeon or (CR.Config and CR.Config.Get and CR.Config:Get("showArrow") == false) then
        HideCalcIndicator(self, f)
        HideOverlayArrow(self, f)
        SwitchToNavigationSprite(self, f)
        NotifyDockSmartCalc(false, 0)
        if not f.IsShown or f:IsShown() then f:Hide() end
        return
    end
    local hasRouteTarget = (self.target ~= nil and self.target.pos ~= nil)
    if self._routeCalcActive == true and not hasRouteTarget then
        HideOverlayArrow(self, f)
        SwitchToNavigationSprite(self, f)
        NotifyDockSmartCalc(false, 0)
        if f.arrow and f.arrow.Hide and (not f.arrow.IsShown or f.arrow:IsShown()) then f.arrow:Hide() end
        local dtCalc = IsSafeNumber(elapsed) and elapsed > 0 and elapsed or nil
        local nowCalc = _G.GetTime and _G.GetTime()
        if not dtCalc and IsSafeNumber(nowCalc) then
            if IsSafeNumber(self._lastRefreshTime) and nowCalc > self._lastRefreshTime then
                dtCalc = nowCalc - self._lastRefreshTime
            end
        end
        if IsSafeNumber(nowCalc) then
            self._lastRefreshTime = nowCalc
        end
        if f.calcFrame then
            if f.calcFrame.Show and (not f.calcFrame.IsShown or not f.calcFrame:IsShown()) then
                f.calcFrame:Show()
            end
            local stepDt = math.min(0.05, math.max(0.001, dtCalc or 0.016))
            self._calcSpinPhase = ((self._calcSpinPhase or 0) + stepDt * 3.1) % FULL_TURN
            local vel = 4.6 + 1.6 * math.sin(self._calcSpinPhase)
            self._calcSpinAngle = ((self._calcSpinAngle or 0) + stepDt * vel) % FULL_TURN
            if f.calcFrame.spinner and type(f.calcFrame.spinner.SetRotation) == "function" then
                f.calcFrame.spinner:SetRotation(-self._calcSpinAngle)
            end
        end
        local pct = math.floor((tonumber(self._routeCalcProgress) or 0) * 100 + 0.5)
        local calcLabel = (pct >= 1) and string.format("Calculating route (%d%%)...", pct) or "Calculating route..."
        if f.distText and f.distText.SetText and self._lastDistText ~= calcLabel then
            self._lastDistText = calcLabel
            f.distText:SetText(calcLabel)
        end
        SetDescText(self, f, "")
        self._lastCombinedTitle = nil
        self._lastCombinedSub = nil
        if not f.IsShown or not f:IsShown() then f:Show() end
        return
    end
    if not hasRouteTarget then
        HideCalcIndicator(self, f)
        HideOverlayArrow(self, f)
        SwitchToNavigationSprite(self, f)
        NotifyDockSmartCalc(false, 0)
        if not self:IsLocked() then
            if f.arrow and f.arrow.Show and (not f.arrow.IsShown or not f.arrow:IsShown()) then f.arrow:Show() end
            if f.distText and f.distText.SetText and self._lastDistText ~= "Unlocked" then
                self._lastDistText = "Unlocked"
                f.distText:SetText("Unlocked")
            end
            SetDescText(self, f, self.UNLOCKED_PLACEHOLDER)
            self:ApplyLockState()
            if not f.IsShown or not f:IsShown() then f:Show() end
        else
            if not f.IsShown or f:IsShown() then f:Hide() end
        end
        return
    end

    local fromTicker = type(opts) == "table" and opts.fromTicker == true
    local doAreaCheck = not fromTicker or (opts and opts.updateArea == true) or self._lastAreaSuppressed == nil
    local doDistUpdate = not fromTicker or (opts and opts.updateDist == true) or self._lastDistText == nil

    local livePos = fromTicker and ReadLiveWorldPosFast(self)
        or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
        or ReadLiveWorldPosFast(self)

    local suppressed = self.target.suppressed == true
    local ml = CR.Navigation.MapLines
    local inTravelPhase = ml and ml.isTravelPhase
    if not inTravelPhase then
        if doAreaCheck then
            local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
            if first and first.kind == "objective"
                and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate
            then
                local areaPos = (livePos and livePos.uiMapID and livePos)
                    or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
                    or livePos
                if areaPos then
                    local rev = (ml and ml._revision) or 0
                    local curIndoors = (_G.IsIndoors and _G.IsIndoors() == true) or false
                    local evalDx = self._lastAreaEvalX and IsSafeNumber(areaPos.x) and (areaPos.x - self._lastAreaEvalX) or 999
                    local evalDy = self._lastAreaEvalY and IsSafeNumber(areaPos.y) and (areaPos.y - self._lastAreaEvalY) or 999
                    local evalThreshSq = (areaPos.coordSpace == "map" and math.abs(areaPos.x or 0) <= 100 and math.abs(areaPos.y or 0) <= 100) and 0.0225 or 36
                    if self._lastAreaEvalRev ~= rev or self._lastAreaEvalIndoors ~= curIndoors or self._lastAreaSuppressed == nil or (evalDx * evalDx + evalDy * evalDy) >= evalThreshSq then
                        local prevSup = self._lastAreaSuppressed
                        local liveAreas = ml and ml.objectiveAreas
                        local areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, areaPos, CR.currentPlan.graph, liveAreas)
                        if areaRes and areaRes.suppress ~= nil then
                            self._lastAreaSuppressed = (areaRes.suppress == true)
                        else
                            self._lastAreaSuppressed = self.target.suppressed == true
                        end
                        self._lastAreaEvalRev = rev
                        self._lastAreaEvalIndoors = curIndoors
                        self._lastAreaEvalX = areaPos.x
                        self._lastAreaEvalY = areaPos.y
                        if fromTicker and prevSup ~= nil and prevSup ~= self._lastAreaSuppressed
                            and CR.EventBus and CR.EventBus.SyncLiveAreaOverlap
                        then
                            CR.EventBus:SyncLiveAreaOverlap(areaPos)
                        end
                    end
                end
            end
        end
        if self._lastAreaSuppressed ~= nil then
            suppressed = self._lastAreaSuppressed
        end
    end

    if suppressed then
        HideCalcIndicator(self, f)
        SwitchToNavigationSprite(self, f)
        NotifyDockSmartCalc(false, 0)
        if not f.arrow.IsShown or f.arrow:IsShown() then f.arrow:Hide() end
        local ovEnabled = (CR.Config and CR.Config.Get and CR.Config:Get("showOverlayArrow") == true)
        if ovEnabled and self.overlayTarget then
            local dtSup = IsSafeNumber(elapsed) and elapsed > 0 and elapsed or nil
            local nowSup = _G.GetTime and _G.GetTime()
            if not dtSup and IsSafeNumber(nowSup) and IsSafeNumber(self._lastRefreshTime) and nowSup > self._lastRefreshTime then
                dtSup = nowSup - self._lastRefreshTime
            end
            if IsSafeNumber(nowSup) then self._lastRefreshTime = nowSup end
            local netSup = CR.Navigation.TravelNetwork
            local wpSup = (livePos and livePos._isWorld and livePos) or (netSup and netSup:ToWorldPos(livePos)) or livePos
            local facingSup = 0
            if _G.GetPlayerFacing then
                local okF, rawF = pcall(_G.GetPlayerFacing)
                if okF and IsSafeNumber(rawF) then facingSup = rawF end
            end
            UpdateOverlayArrow(self, f, wpSup, self:GetEffectiveSpeedYPS("walk"), facingSup, dtSup or 0.016, true)
        else
            HideOverlayArrow(self, f)
        end
        if self._lastDistText ~= "" then
            self._lastDistText = ""
            f.distText:SetText("")
        end
        SetDescText(self, f, self.target.inAreaText or self.target.title or "In Quest Area")
        self._lastCombinedTitle = nil
        if not f.IsShown or not f:IsShown() then f:Show() end
        return
    end

    local actionIcon = self:ResolveActionIcon(self.target)
    local net = CR.Navigation.TravelNetwork
    local wp = (livePos and livePos._isWorld and livePos) or (net and net:ToWorldPos(livePos)) or livePos
    local wt = self.target.worldPos or (net and net:ToWorldPos(self.target.pos)) or self.target.pos
    if not wp or not wt or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) or not IsSafeNumber(wt.x) or not IsSafeNumber(wt.y) then
        HideCalcIndicator(self, f)
        HideOverlayArrow(self, f)
        if actionIcon then
            SwitchToActionIcon(self, f, actionIcon)
        else
            SwitchToNavigationSprite(self, f)
        end
        NotifyDockSmartCalc(false, 0)
        if not f.arrow.IsShown or not f.arrow:IsShown() then f.arrow:Show() end
        if self._lastDistText ~= "Location Unavailable" then
            self._lastDistText = "Location Unavailable"
            f.distText:SetText("Location Unavailable")
        end
        SetDescText(self, f, self.target.title or "Follow Route")
        self._lastCombinedTitle = nil
        if not f.IsShown or not f:IsShown() then f:Show() end
        return
    end
    if (wp.instanceID or 1) ~= (wt.instanceID or 1) then
        HideCalcIndicator(self, f)
        HideOverlayArrow(self, f)
        if actionIcon then
            SwitchToActionIcon(self, f, actionIcon)
        else
            SwitchToNavigationSprite(self, f)
        end
        NotifyDockSmartCalc(false, 0)
        if not f.arrow.IsShown or not f.arrow:IsShown() then f.arrow:Show() end
        if self._lastDistText ~= "Cross-Continent" then
            self._lastDistText = "Cross-Continent"
            f.distText:SetText("Cross-Continent")
        end
        SetDescText(self, f, self.target.title or "Follow Route")
        if not f.IsShown or not f:IsShown() then f:Show() end
        return
    end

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

    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    local isSmartCalc = (self.target.isSmartPath ~= true)
        and (self.target.awaitingSmartPath == true)
        and (tp ~= nil and type(tp.IsCalculating) == "function" and tp:IsCalculating() == true)
    NotifyDockSmartCalc(isSmartCalc, isSmartCalc and tp.GetCalculatingProgress and tp:GetCalculatingProgress() or 0)

    HideCalcIndicator(self, f)
    if not f.arrow.IsShown or not f.arrow:IsShown() then f.arrow:Show() end

    local tm = self.target.travelMode
    local speed = self:GetEffectiveSpeedYPS(tm)
    local directDist = math.sqrt((wt.x - wp.x) ^ 2 + (wt.y - wp.y) ^ 2)
    local isTeleportMode = (tm == "hearth" or tm == "spell" or tm == "item_teleport")
    local enterDist = self.ARRIVAL_DISTANCE_YARDS or 15
    local exitDist = self.ARRIVAL_EXIT_DISTANCE_YARDS or 17
    local shouldArrive = (not isTeleportMode)
        and ((self._isArrivalArrow and directDist <= exitDist) or (directDist <= enterDist))
    if shouldArrive then
        local destZ = wt.z
        if destZ == nil then
            local wpList = self.target.worldPolyline or self.target.polyline
            local lastPt = type(wpList) == "table" and #wpList >= 2 and wpList[#wpList] or nil
            if lastPt and IsSafeNumber(lastPt.z) and IsSafeNumber(lastPt.x) and IsSafeNumber(lastPt.y) then
                local dx, dy = lastPt.x - wt.x, lastPt.y - wt.y
                if (dx * dx + dy * dy) <= (25 * 25) then
                    destZ = lastPt.z
                end
            end
        end
        if IsSafeNumber(destZ) and tp and tp.GetTrackedPlayerZ then
            local playerZ = wp.z or tp:GetTrackedPlayerZ(wp, wp.instanceID or 1)
            if IsSafeNumber(playerZ) and math.abs(playerZ - destZ) >= 12.0 then
                shouldArrive = false
            end
        end
    end

    local aim = nil
    local facing = 0
    if _G.GetPlayerFacing then
        local okF, rawFacing = pcall(_G.GetPlayerFacing)
        if okF and IsSafeNumber(rawFacing) then
            facing = rawFacing
        end
    end
    if actionIcon then
        SwitchToActionIcon(self, f, actionIcon)
        HideOverlayArrow(self, f)
    elseif shouldArrive then
        SwitchToArrivalSprite(self, f)
        self:StepArrivalAnimation(f, dt or 0.016)
        UpdateOverlayArrow(self, f, wp, speed, facing, dt or 0.016, true)
    else
        SwitchToNavigationSprite(self, f)
        self._steerScratch = self._steerScratch or {}
        aim = self:ComputeSteeringTarget(self.target.worldPolyline or self.target.polyline, wp, speed, facing, tm, self.target.polylineCumRem, self._steerScratch) or wt

        -- Bearing in WoW UnitPosition axes: x=North, y=West
        local westDelta = aim.y - wp.y
        local northDelta = aim.x - wp.x
        local rawBearing = math.atan2(westDelta, northDelta)

        local smoothBearing = self:SmoothWorldBearing(rawBearing, dt or 0.016)
        local displayAngle = NormalizeAngle(smoothBearing - facing)

        local r, g, b = ColorForAngle(math.abs(displayAngle))
        local cKey = math.floor(r * 200 + 0.5) * 65536 + math.floor(g * 200 + 0.5) * 256 + math.floor(b * 200 + 0.5)
        if self._lastColorKey ~= cKey then
            self._lastColorKey = cKey
            f.arrow:SetVertexColor(r, g, b)
        end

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
        UpdateOverlayArrow(self, f, wp, speed, facing, dt or 0.016, true)
    end

    if doDistUpdate then
        local isTransportArc = (tm == "boat" or tm == "zeppelin" or tm == "tram" or tm == "portal" or tm == "spell" or tm == "item_teleport" or tm == "hearth")
            or (tm == "taxi" and not self.target.hasRealFlightPath)
        local finalDist
        if not isTransportArc and aim and IsSafeNumber(aim.pathRemainingDist) then
            finalDist = aim.pathRemainingDist
        else
            finalDist = math.sqrt((wt.x - wp.x) ^ 2 + (wt.y - wp.y) ^ 2)
        end
        local dInt = (finalDist == math.huge) and -1 or math.floor(finalDist + 0.5)
        local etaOn = not (CR.Config and CR.Config.Get and CR.Config:Get("showArrowETA") == false)
        local spdQ = math.floor(speed * 10 + 0.5)
        if not self._lastDistText or self._lastDistQ ~= dInt or self._lastDistTm ~= tm or self._lastDistSpd ~= spdQ or self._lastDistEta ~= etaOn then
            self._lastDistQ = dInt
            self._lastDistTm = tm
            self._lastDistSpd = spdQ
            self._lastDistEta = etaOn
            local nextDist = self:FormatDistanceAndETA(finalDist, tm)
            if self._lastDistText ~= nextDist then
                self._lastDistText = nextDist
                f.distText:SetText(nextDist)
            end
        end
    end
    local title = self.target.title or ""
    local sub = self.target.subtitle
    if self._lastCombinedTitle ~= title or self._lastCombinedSub ~= sub or self._lastDescText == nil then
        self._lastCombinedTitle = title
        self._lastCombinedSub = sub
        SetDescText(self, f, sub and (title .. "\n" .. sub) or title)
    end
    if not f.IsShown or not f:IsShown() then f:Show() end
end

if _G.CreateFrame then
    local ticker = _G.CreateFrame("Frame")
    if ticker.SetScript then
        local accum = 0
        local distAccum = 0
        local areaAccum = 0
        local legAccum = 0
        local offPathAccum = 0
        local proxAccum = 0
        ticker:SetScript("OnUpdate", function(_, elapsed)
            local dt = elapsed or 0
            accum = accum + dt
            distAccum = distAccum + dt
            areaAccum = areaAccum + dt
            legAccum = legAccum + dt
            offPathAccum = offPathAccum + dt
            proxAccum = proxAccum + dt
            local interval = Arrow.UPDATE_INTERVAL or 0
            if interval > 0 and accum < interval then return end
            local stepDt = accum
            accum = 0

            local needsTransitPoll = (legAccum >= (Arrow.AREA_CHECK_INTERVAL or 0.20))
            local needsLeg = (needsTransitPoll and CR.activeJourney and CR.activeJourney.legs and #CR.activeJourney.legs > 1)
            local sched = CR.BackgroundScheduler
            local offPathInterval = (sched and sched.GetHeadroomFactor and sched:GetHeadroomFactor() > 0) and 0.25
                or ((CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.CHECK_INTERVAL) or 0.35)
            local needsOffPath = (offPathAccum >= offPathInterval)
            local needsProx = (proxAccum >= 1.0)
            local pos = nil
            local onTaxi = nil
            if needsTransitPoll or needsLeg or needsOffPath or needsProx then
                pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
                onTaxi = _G.UnitOnTaxi and _G.UnitOnTaxi("player") == true or false
            end

            local inTransit = (onTaxi == true) or ((needsTransitPoll or needsLeg or needsOffPath or needsProx) and CR.EventBus and CR.EventBus.IsInTransit and CR.EventBus:IsInTransit(pos, { onTaxi = onTaxi }) == true)
            if onTaxi then
                if CR.lastSnapshot then
                    CR.lastSnapshot.onTaxi = true
                end
                if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.activeJob and CR.Navigation.TerrainPathfinder.Cancel then
                    CR.Navigation.TerrainPathfinder:Cancel()
                end
                if CR.EventBus then
                    CR.EventBus._wasInTransit = true
                    if not CR.EventBus._flightDisplayActive and CR.EventBus.EnterActiveFlightDisplay then
                        CR.EventBus:EnterActiveFlightDisplay(pos)
                        legAccum = 0
                        return
                    end
                    if (needsOffPath or needsProx) and pos and CR.EventBus.SampleActiveFlightPosition then
                        CR.EventBus:SampleActiveFlightPosition(pos)
                    end
                end
                legAccum = 0
                if needsOffPath then offPathAccum = 0 end
                if needsProx then proxAccum = 0 end
                return
            elseif inTransit then
                if CR.EventBus then
                    CR.EventBus._wasInTransit = true
                    if (needsOffPath or needsProx) and pos and CR.EventBus.SampleBoatTransit then
                        local nowB = (_G.GetTime and _G.GetTime()) or 0
                        if nowB == 0 or (nowB - (Arrow._lastBoatSampleAt or 0)) >= 1.5 then
                            Arrow._lastBoatSampleAt = nowB
                            CR.EventBus:SampleBoatTransit(pos)
                        end
                    end
                end
            elseif (needsTransitPoll or needsLeg or needsOffPath or needsProx) and CR.EventBus and CR.EventBus._wasInTransit and CR.EventBus.OnTransitEnded then
                CR.EventBus:OnTransitEnded(pos)
                return
            end

            if needsTransitPoll then
                legAccum = 0
            end
            if needsLeg then
                if CR.Navigation.TravelOracle and pos then
                    local _, idx = CR.Navigation.TravelOracle:GetActiveLeg(CR.activeJourney, pos, { onTaxi = onTaxi })
                    if idx and idx ~= CR.activeLegIdx and CR.lastSnapshot and CR.currentPlan and CR.EventBus and CR.EventBus.DispatchPlan then
                        CR.lastSnapshot.position = pos
                        CR.lastSnapshot.onTaxi = onTaxi
                        CR.EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
                        return
                    end
                end
            end

            if needsOffPath then
                offPathAccum = 0
                local inCombatOff = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
                local willCheckOffPath = (not inCombatOff and not inTransit and CR.Navigation.TerrainPathfinder
                    and CR.Navigation.TerrainPathfinder.CheckOffPath and pos and Arrow.target) and true or false
                if willCheckOffPath then
                    local snap = CR.lastSnapshot
                    if snap then snap.onTaxi = onTaxi end
                    CR.Navigation.TerrainPathfinder:CheckOffPath(pos, snap)
                elseif not inTransit and not onTaxi and pos and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.UpdateTrackedPlayerZ then
                    CR.Navigation.TerrainPathfinder:UpdateTrackedPlayerZ(pos)
                end
                if not inTransit and not onTaxi and pos and CR.Automation and CR.Automation.MapPOIRouting
                    and CR.Automation.MapPOIRouting.HasActivePOI and CR.Automation.MapPOIRouting:HasActivePOI()
                then
                    CR.Automation.MapPOIRouting:CheckArrival(pos)
                end
            end

            if needsProx then
                proxAccum = 0
                if not onTaxi and pos and CR.EventBus and CR.EventBus.SampleBoatTransit then
                    local nowB = (_G.GetTime and _G.GetTime()) or 0
                    if nowB == 0 or (nowB - (Arrow._lastBoatSampleAt or 0)) >= 1.5 then
                        Arrow._lastBoatSampleAt = nowB
                        CR.EventBus:SampleBoatTransit(pos)
                    end
                end
                local inCombatProx = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
                local isDeadLocked = (CR.Automation and CR.Automation.DeathRouting and CR.Automation.DeathRouting.IsGhostRecoveryLocked
                    and CR.Automation.DeathRouting:IsGhostRecoveryLocked(CR.currentPlan, CR.lastSnapshot)) == true
                if not inCombatProx and not isDeadLocked and not inTransit and not onTaxi and pos and CR.currentPlan and CR.currentPlan.orderedNodes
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
                        local odx = px - (Arrow._lastOverlapX or 0)
                        local ody = py - (Arrow._lastOverlapY or 0)
                        local odSq = odx * odx + ody * ody
                        local overlapScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (odSq * 1600) or odSq
                        local overlapMoved = (Arrow._lastOverlapPlan ~= CR.currentPlan)
                            or (Arrow._lastOverlapMap ~= pMap)
                            or (overlapScaleSq >= 225)
                        if overlapMoved and (now - (Arrow._lastOverlapCheckAt or 0)) >= 2.0
                            and CR.EventBus and CR.EventBus.SyncLiveAreaOverlap
                        then
                            Arrow._lastOverlapCheckAt = now
                            Arrow._lastOverlapX = px
                            Arrow._lastOverlapY = py
                            Arrow._lastOverlapMap = pMap
                            Arrow._lastOverlapPlan = CR.currentPlan
                            CR.EventBus:SyncLiveAreaOverlap(pos)
                        end
                        if (now - (Arrow._lastProxTrigger or 0)) >= 3.0 then
                            Arrow._lastProxX = px
                            Arrow._lastProxY = py
                            Arrow._lastProxMap = pMap
                            Arrow._lastProxPlan = CR.currentPlan
                            if (now - (Arrow._lastVendorProxAt or 0)) >= 20.0
                                and CR.Automation and CR.Automation.VendorRouting
                                and CR.Automation.VendorRouting.ShouldTriggerLiveUpdate
                                and CR.Automation.VendorRouting:ShouldTriggerLiveUpdate(CR.currentPlan, pos, CR.lastSnapshot, true)
                            then
                                Arrow._lastProxTrigger = now
                                Arrow._lastVendorProxAt = now
                                if CR.lastSnapshot then
                                    CR.lastSnapshot.position = pos
                                end
                                if CR.Automation.VendorRouting.ApplyDetourFastPath then
                                    CR.Automation.VendorRouting:ApplyDetourFastPath("vendor_proximity")
                                else
                                    CR.EventBus:MarkDirty("vendor_proximity", false, 0.25)
                                end
                            elseif #CR.currentPlan.orderedNodes >= 2
                                and CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.ShouldTriggerProximityPromotion
                            then
                                local proxMoved = false
                                if Arrow._lastProxEvalPlan ~= CR.currentPlan or Arrow._lastProxEvalMap ~= pMap or Arrow._lastProxEvalX == nil then
                                    Arrow._lastProxEvalX = px
                                    Arrow._lastProxEvalY = py
                                    Arrow._lastProxEvalMap = pMap
                                    Arrow._lastProxEvalPlan = CR.currentPlan
                                else
                                    local pdx = px - (Arrow._lastProxEvalX or 0)
                                    local pdy = py - (Arrow._lastProxEvalY or 0)
                                    local pdSq = pdx * pdx + pdy * pdy
                                    local proxScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (pdSq * 1600) or pdSq
                                    if proxScaleSq >= 324 then
                                        Arrow._lastProxEvalX = px
                                        Arrow._lastProxEvalY = py
                                        proxMoved = true
                                    end
                                end
                                if proxMoved then
                                    local proxSig = tostring(CR.currentPlan.orderedNodes[1] and CR.currentPlan.orderedNodes[1].id)
                                        .. ">" .. tostring(CR.currentPlan.orderedNodes[2] and CR.currentPlan.orderedNodes[2].id)
                                    if (Arrow._lastProxStepSig ~= proxSig or (now - (Arrow._lastProxStepAt or 0)) >= 20.0)
                                        and CR.Solver.RouteSolver:ShouldTriggerProximityPromotion(CR.currentPlan, pos, CR.lastSnapshot)
                                    then
                                        Arrow._lastProxTrigger = now
                                        Arrow._lastProxStepSig = proxSig
                                        Arrow._lastProxStepAt = now
                                        CR.EventBus:MarkDirty("proximity_step", false, 0.25)
                                    end
                                end
                            elseif CR.activeJourney and CR.Navigation and CR.Navigation.TravelOracle
                                and CR.Navigation.TravelOracle.ShouldReplanJourney
                                and CR.lastSnapshot and CR.EventBus and CR.EventBus.DispatchPlan
                            then
                                local shouldProbeJourney = false
                                if Arrow._lastJourneyProbeJourney ~= CR.activeJourney
                                    or Arrow._lastJourneyProbeMap ~= pMap
                                    or Arrow._lastJourneyProbeX == nil
                                then
                                    Arrow._lastJourneyProbeX = px
                                    Arrow._lastJourneyProbeY = py
                                    Arrow._lastJourneyProbeMap = pMap
                                    Arrow._lastJourneyProbeJourney = CR.activeJourney
                                    Arrow._lastJourneyProbeAt = now
                                elseif (now - (Arrow._lastJourneyProbeAt or 0)) >= 8.0 then
                                    local pdx = px - (Arrow._lastJourneyProbeX or 0)
                                    local pdy = py - (Arrow._lastJourneyProbeY or 0)
                                    local pdSq = pdx * pdx + pdy * pdy
                                    local probeScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (pdSq * 1600) or pdSq
                                    if probeScaleSq >= 2025 then
                                        Arrow._lastJourneyProbeX = px
                                        Arrow._lastJourneyProbeY = py
                                        Arrow._lastJourneyProbeAt = now
                                        shouldProbeJourney = true
                                    end
                                end
                                if shouldProbeJourney
                                    and CR.Navigation.TravelOracle:ShouldReplanJourney(CR.activeJourney, CR.activeLegIdx, pos, CR.lastSnapshot)
                                then
                                    Arrow._lastProxTrigger = now
                                    CR.lastSnapshot.position = pos
                                    CR.lastSnapshot.onTaxi = onTaxi
                                    CR.EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
                                    local jdx = px - (Arrow._lastJourneyFlipX or 0)
                                    local jdy = py - (Arrow._lastJourneyFlipY or 0)
                                    local jdSq = jdx * jdx + jdy * jdy
                                    local jScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (jdSq * 1600) or jdSq
                                    local jMoved = (Arrow._lastJourneyFlipMap ~= pMap) or (Arrow._lastJourneyFlipX == nil) or (jScaleSq >= 900)
                                    if #CR.currentPlan.orderedNodes >= 2 and jMoved and (now - (Arrow._lastJourneyFlipAt or 0)) >= 12.0 then
                                        Arrow._lastJourneyFlipX = px
                                        Arrow._lastJourneyFlipY = py
                                        Arrow._lastJourneyFlipMap = pMap
                                        Arrow._lastJourneyFlipAt = now
                                        CR.EventBus:MarkDirty("journey_priority_flip", false, 0.25)
                                    end
                                end
                            elseif #CR.currentPlan.orderedNodes >= 2
                                and CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.ShouldTriggerPriorityFlipReplan
                                and CR.lastSnapshot and CR.EventBus and CR.EventBus.MarkDirty
                            then
                                local flipMoved = false
                                if Arrow._lastFlipEvalPlan ~= CR.currentPlan or Arrow._lastFlipEvalMap ~= pMap or Arrow._lastFlipEvalX == nil then
                                    -- Record baseline on new plan/map; never fire priority_flip while standing still
                                    Arrow._lastFlipEvalX = px
                                    Arrow._lastFlipEvalY = py
                                    Arrow._lastFlipEvalMap = pMap
                                    Arrow._lastFlipEvalPlan = CR.currentPlan
                                    Arrow._lastFlipCheckAt = now
                                elseif (now - (Arrow._lastFlipCheckAt or 0)) >= 6.0 then
                                    local fdx = px - (Arrow._lastFlipEvalX or 0)
                                    local fdy = py - (Arrow._lastFlipEvalY or 0)
                                    local fdSq = fdx * fdx + fdy * fdy
                                    local flipScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (fdSq * 1600) or fdSq
                                    flipMoved = (flipScaleSq >= 3600)
                                end
                                if flipMoved then
                                    Arrow._lastFlipEvalX = px
                                    Arrow._lastFlipEvalY = py
                                    Arrow._lastFlipCheckAt = now
                                    local flipSig = tostring(CR.currentPlan.orderedNodes[1] and CR.currentPlan.orderedNodes[1].id)
                                        .. ">" .. tostring(CR.currentPlan.orderedNodes[2] and CR.currentPlan.orderedNodes[2].id)
                                    local tdx = px - (Arrow._lastFlipTriggerX or 0)
                                    local tdy = py - (Arrow._lastFlipTriggerY or 0)
                                    local tdSq = tdx * tdx + tdy * tdy
                                    local trigScaleSq = (math.abs(px) <= 100 and math.abs(py) <= 100 and pMap > 0) and (tdSq * 1600) or tdSq
                                    local trigMoved = (Arrow._lastFlipTriggerX == nil) or (Arrow._lastFlipTriggerMap ~= pMap) or (trigScaleSq >= 3600)
                                    if trigMoved and (Arrow._lastFlipSig ~= flipSig or (now - (Arrow._lastFlipAt or 0)) >= 30.0)
                                        and CR.Solver.RouteSolver:ShouldTriggerPriorityFlipReplan(CR.currentPlan, pos, CR.lastSnapshot, CR.Navigation and CR.Navigation.TravelOracle)
                                    then
                                        Arrow._lastProxTrigger = now
                                        Arrow._lastFlipSig = flipSig
                                        Arrow._lastFlipAt = now
                                        Arrow._lastFlipTriggerX = px
                                        Arrow._lastFlipTriggerY = py
                                        Arrow._lastFlipTriggerMap = pMap
                                        CR.EventBus:MarkDirty("priority_flip", false, 0.25)
                                    end
                                end
                            end
                        end
                    end
                end
            end

            if Arrow.target or Arrow._routeCalcActive then
                local updateDist = (distAccum >= (Arrow.DIST_UPDATE_INTERVAL or 0.10))
                if updateDist then distAccum = 0 end
                local updateArea = (areaAccum >= (Arrow.AREA_CHECK_INTERVAL or 0.20))
                if updateArea then areaAccum = 0 end
                Arrow:RefreshNow(stepDt, { fromTicker = true, updateDist = updateDist, updateArea = updateArea })
            end
        end)
    end
    Arrow.ticker = ticker
end
