-- Seamless route dock matched to ObjectiveTrackerFrame Edit Mode position and width, with height budgeting.
local _, CR = ...
CR = CR or _G.ChronoRoute

local TrackerDock = {}
CR.UI.TrackerDock = TrackerDock

TrackerDock.SCREEN_MARGIN = 12
TrackerDock.MIN_TRACKER_HEIGHT = 180
TrackerDock.GAP = 4

local function IsEditModeActive()
    local em = _G.EditModeManagerFrame
    return em and em.editModeActive == true
end

local function DetectHostTracker()
    local candidates = {
        _G.ObjectiveTrackerFrame,
        _G.QuestWatchFrame,
        _G["!KalielsTrackerFrame"],
        _G.KalielsTrackerFrame,
        _G.Questie_BaseFrame,
    }
    for _, f in ipairs(candidates) do
        if f and f.IsShown and f:IsShown() then
            return f
        end
    end
    return _G.ObjectiveTrackerFrame or _G.QuestWatchFrame
end

local function ReadPoints(frame)
    if not frame or not frame.GetNumPoints or not frame.GetPoint then return nil end
    local n = frame:GetNumPoints() or 0
    if n == 0 then return nil end
    local pts = {}
    for i = 1, n do
        local p, rel, rp, x, y = frame:GetPoint(i)
        if p then
            pts[#pts + 1] = { p = p, rel = rel, rp = rp, x = x or 0, y = y or 0 }
        end
    end
    return #pts > 0 and pts or nil
end

local function RestorePoints(frame, pts)
    if not frame or not pts or #pts == 0 then return end
    frame:ClearAllPoints()
    for _, pt in ipairs(pts) do
        frame:SetPoint(pt.p, pt.rel, pt.rp, pt.x, pt.y)
    end
end

local function GetScreenGeometry(frame)
    if not frame or not _G.UIParent then return nil end
    local cx = frame.GetCenter and frame:GetCenter()
    local top = frame.GetTop and frame:GetTop()
    local fScale = frame.GetEffectiveScale and frame:GetEffectiveScale()
    local uScale = _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale()
    if type(cx) ~= "number" or type(top) ~= "number" or type(fScale) ~= "number" or type(uScale) ~= "number" or uScale <= 0 then
        return nil
    end
    local ratio = fScale / uScale
    if ratio <= 0 then return nil end
    return cx * ratio, top * ratio, ratio
end

local function GetVisualBounds(host)
    if not host or not _G.UIParent then return 240, 0 end
    local uScale = _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale() or 1
    local fScale = (host.GetEffectiveScale and host:GetEffectiveScale()) or uScale
    local ratio = (uScale > 0 and fScale / uScale) or 1
    local rawW = host.GetWidth and host:GetWidth()
    local rawCenter = host.GetCenter and host:GetCenter()
    local frameW = type(rawW) == "number" and (rawW * ratio) or 240
    local frameCenter = type(rawCenter) == "number" and (rawCenter * ratio) or nil

    local header = host.Header
    local bg = header and header.Background
    if bg and (not bg.IsShown or bg:IsShown()) and bg.GetLeft and bg.GetRight and uScale > 0 then
        local l, r = bg:GetLeft(), bg:GetRight()
        local bScale = (bg.GetEffectiveScale and bg:GetEffectiveScale()) or fScale
        if type(l) == "number" and type(r) == "number" and type(bScale) == "number" then
            local s = bScale / uScale
            local sl, sr = l * s, r * s
            local bgSpan = sr - sl
            if frameW > 0 and bgSpan >= frameW * 0.95 and bgSpan <= frameW * 1.35 then
                local w = math.floor((bgSpan / 1.10) + 0.5)
                local c = sl + 0.54 * (bgSpan / 1.10)
                local xOff = frameCenter and (c - frameCenter) or 0
                return math.max(180, math.min(420, w)), xOff
            end
        end
    end
    return math.max(180, math.min(420, math.floor(frameW + 0.5))), 0
end

local function FormatModeLabel()
    local mode = CR.Config and CR.Config:Get("mode") or "auto"
    local sub = CR.Config and CR.Config:Get("targetSubMode") or "recommended"
    if mode == "dungeon_prep" then
        local plan = CR.currentPlan
        local dName = (plan and plan.dungeonName) or "Dungeon"
        return string.format("Dungeon (%s): %s", sub == "focused" and "Focused" or "Rec", dName)
    elseif mode == "target" then
        return "Target (" .. (sub == "focused" and "Focused" or "Recommended") .. ")"
    end
    local preset = CR.Config and CR.Config:Get("autoPreset") or "leveling"
    local labels = {
        leveling = "Auto: Leveling",
        dungeons = "Auto: Lvling+Dungeons",
        completionist = "Auto: Completionist",
        reputation = "Auto: Reputation",
    }
    return labels[preset] or ("Auto: " .. tostring(preset))
end

function TrackerDock:FormatNodeLine(node, graph)
    if not node then return "All route objectives complete" end
    if node.kind == "dungeon" then
        return "|cffffd200Dungeon:|r " .. (node.label or "Enter Dungeon")
    end
    local rec = graph and graph.quests and node.questID and graph.quests[node.questID]
    local qName = (rec and rec.name) or ("Quest " .. tostring(node.questID or ""))
    if node.kind == "pickup" then
        return "|cffffd200Pick up:|r " .. qName
    elseif node.kind == "turnin" then
        return "|cffffd200Turn in:|r " .. qName
    elseif node.kind == "objective" then
        local extra = node.text and (": " .. node.text) or ""
        return "|cffffd200Objective:|r " .. qName .. extra
    end
    return qName
end

local function CreateTrackerHeader(parent, name, titleText, showOptions)
    local ok, header = pcall(_G.CreateFrame, "Frame", name, parent, "ObjectiveTrackerContainerHeaderTemplate")
    local usedTemplate = ok and header ~= nil
    if not usedTemplate then
        header = _G.CreateFrame("Frame", name, parent)
        header:SetHeight(25)
        local bgLine = header:CreateTexture(nil, "ARTWORK")
        bgLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 1)
        bgLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 1)
        bgLine:SetHeight(1)
        bgLine:SetColorTexture(0.78, 0.62, 0.24, 0.7)

        local text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:SetPoint("LEFT", header, "LEFT", 8, 0)
        text:SetTextColor(1, 0.82, 0)
        header.Text = text

        local minBtn = _G.CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
        minBtn:SetSize(18, 16)
        minBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
        minBtn:SetText("-")
        header.MinimizeButton = minBtn
    end

    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    header:SetHeight(25)

    if header.Text then
        header.Text:SetText(titleText)
        header.Text:SetJustifyH("LEFT")
        if showOptions and header.MinimizeButton then
            header.Text:ClearAllPoints()
            header.Text:SetPoint("LEFT", header, "LEFT", 10, 0)
            header.Text:SetPoint("RIGHT", header.MinimizeButton, "LEFT", -28, 0)
        end
    end

    if showOptions and header.MinimizeButton then
        local gear = _G.CreateFrame("Button", name .. "SettingsButton", header)
        gear:SetSize(22, 22)
        gear:SetPoint("RIGHT", header.MinimizeButton, "LEFT", -3, 0)
        gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
        local norm = gear:GetNormalTexture()
        if norm then
            norm:ClearAllPoints()
            norm:SetPoint("CENTER", gear, "CENTER", 0, 0)
            norm:SetSize(16, 16)
        end
        gear:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        gear:SetScript("OnClick", function()
            if CR.UI.ModePanel and CR.UI.ModePanel.Toggle then
                CR.UI.ModePanel:Toggle()
            end
        end)
        gear:SetScript("OnEnter", function(btn)
            if _G.GameTooltip then
                _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText("ChronoRoute Modes & Dungeon Prep")
                _G.GameTooltip:Show()
            end
        end)
        gear:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.SettingsButton = gear
    end

    return header, usedTemplate
end

function TrackerDock:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteTrackerDock", _G.UIParent)
    f:SetSize(240, 92)
    f:SetClampedToScreen(true)

    local header = CreateTrackerHeader(f, "ChronoRouteTrackerHeader", "ChronoRoute", true)
    f.header = header
    if header.MinimizeButton then
        header.MinimizeButton:SetScript("OnClick", function()
            local cur = CR.Config:Get("trackerDockCollapsed")
            CR.Config:Set("trackerDockCollapsed", not cur)
            TrackerDock:Refresh()
        end)
        f.collapseBtn = header.MinimizeButton
    end

    -- Borderless translucent backdrop matching Blizzard's ObjectiveTracker block style
    local body = _G.CreateFrame("Frame", "ChronoRouteTrackerBody", f, "BackdropTemplate")
    body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    body:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    body:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    body:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    body:SetBackdropColor(0, 0, 0, 0.42)
    f.body = body

    local divider = body:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 4, 0)
    divider:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 0)
    divider:SetHeight(1)
    divider:SetColorTexture(0.55, 0.44, 0.20, 0.45)

    local modeTag = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    modeTag:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -5)
    modeTag:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -5)
    modeTag:SetJustifyH("LEFT")
    modeTag:SetWordWrap(false)
    modeTag:SetTextColor(0.95, 0.82, 0.35)
    f.modeText = modeTag

    local stepText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    stepText:SetPoint("TOPLEFT", modeTag, "BOTTOMLEFT", 0, -3)
    stepText:SetPoint("TOPRIGHT", modeTag, "BOTTOMRIGHT", 0, -3)
    stepText:SetJustifyH("LEFT")
    stepText:SetWordWrap(true)
    f.stepText = stepText

    local subText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subText:SetPoint("TOPLEFT", stepText, "BOTTOMLEFT", 0, -4)
    subText:SetPoint("TOPRIGHT", stepText, "BOTTOMRIGHT", 0, -4)
    subText:SetJustifyH("LEFT")
    subText:SetWordWrap(true)
    subText:SetTextColor(0.80, 0.80, 0.80)
    f.subText = subText

    local warnText = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    warnText:SetPoint("TOPLEFT", subText, "BOTTOMLEFT", 0, -4)
    warnText:SetPoint("TOPRIGHT", subText, "BOTTOMRIGHT", 0, -4)
    warnText:SetJustifyH("LEFT")
    warnText:SetWordWrap(true)
    warnText:SetTextColor(1, 0.45, 0.35)
    f.warnText = warnText

    self.frame = f
    self:InstallTrackerHooks()
    return f
end

function TrackerDock:ReleaseHost(skipAnchorRestore)
    local st = self._hostState
    if not st then return end
    self._hostState = nil
    local host = st.frame
    if not host then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingRelease = true
        return
    end

    self._isRepositioningHost = true
    if st.editModeHeight ~= nil then
        host.editModeHeight = st.editModeHeight
    end
    if st.clamped ~= nil and host.SetClampedToScreen then
        host:SetClampedToScreen(st.clamped)
    end
    if st.rootHeight and host.SetHeight then
        host:SetHeight(st.rootHeight)
    end
    if not skipAnchorRestore then
        if st.managed and st.manager and host.SetParent then
            if st.parent then host:SetParent(st.parent) end
            if st.localScale and host.SetScale then host:SetScale(st.localScale) end
            host.ignoreFramePositionManager = st.ignoreManager
            if type(st.manager.AddManagedFrame) == "function" then
                pcall(st.manager.AddManagedFrame, st.manager, host)
            end
        elseif st.originalPoints then
            RestorePoints(host, st.originalPoints)
        end
    elseif st.managed then
        host.ignoreFramePositionManager = st.ignoreManager
    end
    if host.UpdateHeight then
        pcall(host.UpdateHeight, host)
    end
    self._isRepositioningHost = false
end

function TrackerDock:InstallTrackerHooks()
    if self._hooksInstalled or not _G.hooksecurefunc then return end
    local tracker = _G.ObjectiveTrackerFrame
    if tracker then
        if type(tracker.UpdateHeight) == "function" then
            _G.hooksecurefunc(tracker, "UpdateHeight", function(target)
                if self._isRepositioningHost or IsEditModeActive() or (_G.InCombatLockdown and _G.InCombatLockdown()) then
                    return
                end
                local st = self._hostState
                if st and st.frame == target and st.targetHeight and target.SetHeight then
                    if math.abs((target:GetHeight() or 0) - st.targetHeight) > 0.5 then
                        self._isRepositioningHost = true
                        if st.editModeHeight ~= nil then target.editModeHeight = st.targetHeight end
                        target:SetHeight(st.targetHeight)
                        self._isRepositioningHost = false
                    end
                end
            end)
        end
        if type(tracker.Update) == "function" then
            _G.hooksecurefunc(tracker, "Update", function()
                if not self._isRepositioningHost and not IsEditModeActive() then
                    TrackerDock:Relayout()
                end
            end)
        end
    end

    local em = _G.EditModeManagerFrame
    if em and not self._editModeHooked then
        if type(em.EnterEditMode) == "function" then
            _G.hooksecurefunc(em, "EnterEditMode", function()
                TrackerDock:ReleaseHost(false)
            end)
        end
        if type(em.ExitEditMode) == "function" then
            _G.hooksecurefunc(em, "ExitEditMode", function()
                TrackerDock:ReleaseHost(false)
                if _G.C_Timer and _G.C_Timer.After then
                    _G.C_Timer.After(0.15, function() TrackerDock:Relayout() end)
                else
                    TrackerDock:Relayout()
                end
            end)
        end
        if type(em.UpdateLayoutInfo) == "function" then
            _G.hooksecurefunc(em, "UpdateLayoutInfo", function()
                if not IsEditModeActive() then
                    TrackerDock:ReleaseHost(false)
                    if _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(0.15, function() TrackerDock:Relayout() end)
                    else
                        TrackerDock:Relayout()
                    end
                end
            end)
        end
        self._editModeHooked = true
    end

    if tracker then
        self._hooksInstalled = true
    end
end

local function HostMovedExternally(host, st)
    if not host or not st or not st.appliedX or not st.appliedY then return false end
    local pts = ReadPoints(host)
    if not pts or #pts ~= 1 then return true end
    local p = pts[1]
    if p.p ~= "TOP" or p.rel ~= _G.UIParent or p.rp ~= "TOPLEFT" then return true end
    return math.abs((p.x or 0) - st.appliedX) > 1 or math.abs((p.y or 0) - st.appliedY) > 1
end

function TrackerDock:Relayout()
    local f = self:EnsureFrame()
    if not f then return end

    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingRelayout = true
        return
    end
    if IsEditModeActive() then
        self:ReleaseHost(false)
        return
    end

    local host = DetectHostTracker()
    local uiParent = _G.UIParent
    local screenH = uiParent and uiParent.GetHeight and uiParent:GetHeight()
    local screenW = uiParent and uiParent.GetWidth and uiParent:GetWidth()

    if host and type(screenH) == "number" and screenH > 0 then
        local st = self._hostState
        if st and st.frame ~= host then
            self:ReleaseHost(false)
            st = nil
        end

        local hx, hTop, hScale = GetScreenGeometry(host)
        if not hx or not hTop or not hScale then
            -- Host hasn't completed layout pass yet; wait briefly instead of placing at top-left
            if not self._retryPending and _G.C_Timer and _G.C_Timer.After then
                self._retryPending = true
                _G.C_Timer.After(0.15, function()
                    self._retryPending = nil
                    self:Relayout()
                end)
            end
            return
        end

        if st then
            local displayChanged = (st.screenHeight and math.abs(st.screenHeight - screenH) > 0.5)
                or (st.scale and math.abs(st.scale - hScale) > 0.001)
            local moved = HostMovedExternally(host, st)
            if displayChanged or moved then
                self:ReleaseHost(moved and not displayChanged)
                st = nil
                hx, hTop, hScale = GetScreenGeometry(host)
                if not hx or not hTop or not hScale then return end
            end
        end

        if not st then
            local origPts = ReadPoints(host)
            local rootH = (host.GetHeight and host:GetHeight()) or 450
            if rootH < self.MIN_TRACKER_HEIGHT then
                rootH = math.max(rootH, 450)
            end
            st = {
                frame = host,
                originalPoints = origPts,
                baseX = hx,
                baseTop = hTop,
                rootHeight = rootH,
                editModeHeight = host.editModeHeight,
                screenHeight = screenH,
                screenWidth = screenW,
                scale = hScale,
                clamped = host.IsClampedToScreen and host:IsClampedToScreen() or false,
            }
            local manager = host.GetManagedFrameContainer and host:GetManagedFrameContainer()
            if manager and host.IsInDefaultPosition and host:IsInDefaultPosition() and not host.ignoreFramePositionManager then
                st.managed = true
                st.manager = manager
                st.parent = host.GetParent and host:GetParent()
                st.localScale = host.GetScale and host:GetScale()
                st.ignoreManager = host.ignoreFramePositionManager
                host.ignoreFramePositionManager = true
                if type(manager.RemoveManagedFrame) == "function" then
                    pcall(manager.RemoveManagedFrame, manager, host)
                end
                if host.SetParent then host:SetParent(uiParent) end
                if host.SetScale then host:SetScale(hScale) end
            end
            self._hostState = st
        end

        local visualWidth, visualXOffset = GetVisualBounds(host)
        f:SetWidth(visualWidth)
        if f.header and f.header.SetWidth then
            f.header:SetWidth(visualWidth)
        end

        local dockScale = (f.GetEffectiveScale and uiParent.GetEffectiveScale and (f:GetEffectiveScale() / uiParent:GetEffectiveScale())) or 1
        if dockScale <= 0 then dockScale = 1 end

        local dockX = (st.baseX + visualXOffset) / dockScale
        local dockY = (st.baseTop - screenH) / dockScale
        f:ClearAllPoints()
        f:SetPoint("TOP", uiParent, "TOPLEFT", dockX, dockY)

        if CR.UI.XPBuffBar and CR.UI.XPBuffBar.AnchorBelow then
            CR.UI.XPBuffBar:AnchorBelow(f)
        end
        local xpH = (CR.UI.XPBuffBar and CR.UI.XPBuffBar.Refresh and CR.UI.XPBuffBar:Refresh(f)) or 0
        local dockH = f:GetHeight() or 88
        local reserved = dockH + xpH + self.GAP

        local minVisible = math.min(st.rootHeight, self.MIN_TRACKER_HEIGHT)
        local minTop = self.SCREEN_MARGIN + minVisible * st.scale
        local maxTop = math.max(minTop, screenH - self.SCREEN_MARGIN)
        local trackerTop = math.max(minTop, math.min(maxTop, st.baseTop - reserved))

        local budgetH = st.rootHeight - (reserved / st.scale)
        local screenLim = (trackerTop - self.SCREEN_MARGIN) / st.scale
        local targetH = math.max(minVisible, math.min(st.rootHeight, budgetH, screenLim))
        st.targetHeight = targetH

        self._isRepositioningHost = true
        if host.SetClampedToScreen then
            host:SetClampedToScreen(false)
        end
        if st.editModeHeight ~= nil then
            host.editModeHeight = targetH
        end
        if host.SetHeight then
            host:SetHeight(targetH)
        end
        local appliedX = st.baseX / st.scale
        local appliedY = (trackerTop - screenH) / st.scale
        host:ClearAllPoints()
        host:SetPoint("TOP", uiParent, "TOPLEFT", appliedX, appliedY)
        st.appliedX = appliedX
        st.appliedY = appliedY
        self._isRepositioningHost = false
        return
    end

    -- Fallback standalone placement only when no host tracker exists
    f:SetWidth(240)
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", uiParent, "TOPRIGHT", -28, -220)
    if CR.UI.XPBuffBar and CR.UI.XPBuffBar.AnchorBelow then
        CR.UI.XPBuffBar:AnchorBelow(f)
    end
end

function TrackerDock:Refresh(plan, journey)
    local f = self:EnsureFrame()
    if not f then return end

    plan = plan or CR.currentPlan
    local collapsed = CR.Config and CR.Config.Get and CR.Config:Get("trackerDockCollapsed")
    f.modeText:SetText(FormatModeLabel())
    if f.collapseBtn then
        if type(f.collapseBtn.SetCollapsed) == "function" then
            f.collapseBtn:SetCollapsed(collapsed == true)
        elseif type(f.collapseBtn.SetText) == "function" then
            f.collapseBtn:SetText(collapsed and "+" or "-")
        end
    end

    if collapsed then
        if f.body then f.body:Hide() end
        f.stepText:Hide()
        f.subText:Hide()
        f.warnText:Hide()
        f:SetHeight(25)
        f:Show()
        self:Relayout()
        return
    end

    if f.body then f.body:Show() end
    f.stepText:Show()
    f.subText:Show()

    local nodes = (plan and plan.orderedNodes) or {}
    local graph = plan and plan.graph
    local first = nodes[1]
    local leg1 = journey and journey.legs and journey.legs[1]

    local primaryLine
    if leg1 and leg1.kind ~= "walk" then
        primaryLine = "|cffffd200Travel:|r " .. (leg1.label or "Follow route") .. "\n|cffb8b8b8Then:|r " .. self:FormatNodeLine(first, graph)
    else
        primaryLine = self:FormatNodeLine(first, graph)
    end
    f.stepText:SetText(primaryLine)

    local preview = {}
    for i = 2, math.min(#nodes, 4) do
        preview[#preview + 1] = string.format("%d. %s", i, self:FormatNodeLine(nodes[i], graph))
    end
    if #preview > 0 then
        f.subText:SetText(table.concat(preview, "\n"))
    else
        f.subText:SetText(first and "Final step in queue" or "Click gear icon for Modes & Dungeons")
    end

    if plan and plan.logWarning then
        f.warnText:SetText(plan.logWarning)
        f.warnText:Show()
    else
        f.warnText:SetText("")
        f.warnText:Hide()
    end

    local h = 34
        + (f.modeText:GetStringHeight() or 12) + 4
        + (f.stepText:GetStringHeight() or 16) + 6
        + (f.subText:GetStringHeight() or 14) + 8
        + (plan and plan.logWarning and ((f.warnText:GetStringHeight() or 14) + 6) or 0)
    f:SetHeight(math.max(76, math.ceil(h)))
    f:Show()
    self:Relayout()
end
