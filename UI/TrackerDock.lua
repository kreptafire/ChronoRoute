-- Seamless route dock matched to ObjectiveTrackerFrame width, with height budgeting and step formatting.
local _, CR = ...
CR = CR or _G.ChronoRoute

local TrackerDock = {}
CR.UI.TrackerDock = TrackerDock

TrackerDock.SCREEN_MARGIN = 12
TrackerDock.MIN_TRACKER_HEIGHT = 180
TrackerDock.GAP = 4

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
        return node.label or "Enter Dungeon"
    end
    local rec = graph and graph.quests and node.questID and graph.quests[node.questID]
    local qName = (rec and rec.name) or ("Quest " .. tostring(node.questID or ""))
    if node.kind == "pickup" then
        return "|cff44ff88Pick up:|r " .. qName
    elseif node.kind == "turnin" then
        return "|cffffd244Turn in:|r " .. qName
    elseif node.kind == "objective" then
        local extra = node.text and (": " .. node.text) or ""
        return "|cff66ccffObjective:|r " .. qName .. extra
    end
    return qName
end

function TrackerDock:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteTrackerDock", _G.UIParent, "BackdropTemplate")
    f:SetSize(240, 88)
    f:SetClampedToScreen(true)
    f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    f:SetBackdropColor(0.06, 0.08, 0.12, 0.90)
    f:SetBackdropBorderColor(0.25, 0.55, 0.75, 0.9)

    local headerBg = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    headerBg:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
    headerBg:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    headerBg:SetHeight(22)
    headerBg:SetColorTexture(0.10, 0.22, 0.34, 0.92)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -6)
    title:SetText("|cff33ccffChronoRoute|r")
    f.title = title

    local modeText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    modeText:SetPoint("LEFT", title, "RIGHT", 6, 0)
    modeText:SetPoint("RIGHT", f, "RIGHT", -56, 0)
    modeText:SetJustifyH("LEFT")
    modeText:SetWordWrap(false)
    f.modeText = modeText

    local collapseBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    collapseBtn:SetSize(18, 16)
    collapseBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    collapseBtn:SetText("-")
    collapseBtn:SetScript("OnClick", function()
        local cur = CR.Config:Get("trackerDockCollapsed")
        CR.Config:Set("trackerDockCollapsed", not cur)
        TrackerDock:Refresh()
    end)
    f.collapseBtn = collapseBtn

    local modeBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    modeBtn:SetSize(44, 16)
    modeBtn:SetPoint("RIGHT", collapseBtn, "LEFT", -2, 0)
    modeBtn:SetText("Mode")
    modeBtn:SetScript("OnClick", function()
        if CR.UI.ModePanel and CR.UI.ModePanel.Toggle then
            CR.UI.ModePanel:Toggle()
        end
    end)
    f.modeBtn = modeBtn

    local stepText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    stepText:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -28)
    stepText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -28)
    stepText:SetJustifyH("LEFT")
    stepText:SetWordWrap(true)
    f.stepText = stepText

    local subText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    subText:SetPoint("TOPLEFT", stepText, "BOTTOMLEFT", 0, -4)
    subText:SetPoint("TOPRIGHT", stepText, "BOTTOMRIGHT", 0, -4)
    subText:SetJustifyH("LEFT")
    subText:SetWordWrap(true)
    subText:SetTextColor(0.75, 0.78, 0.84)
    f.subText = subText

    local warnText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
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

function TrackerDock:InstallTrackerHooks()
    if self._hooksInstalled or not _G.hooksecurefunc then return end
    local tracker = _G.ObjectiveTrackerFrame
    if tracker then
        if type(tracker.UpdateHeight) == "function" then
            _G.hooksecurefunc(tracker, "UpdateHeight", function()
                TrackerDock:Relayout()
            end)
        end
        if type(tracker.Update) == "function" then
            _G.hooksecurefunc(tracker, "Update", function()
                TrackerDock:Relayout()
            end)
        end
        self._hooksInstalled = true
    end
end

function TrackerDock:Relayout()
    local f = self:EnsureFrame()
    if not f then return end

    local host = DetectHostTracker()
    local width = 240
    if host and host.GetWidth then
        local w = host:GetWidth()
        if type(w) == "number" and w >= 180 and w <= 420 then
            width = math.floor(w + 0.5)
        end
    end
    f:SetWidth(width)

    local xpH = (CR.UI.XPBuffBar and CR.UI.XPBuffBar.Refresh and CR.UI.XPBuffBar:Refresh(f)) or 0
    local dockH = f:GetHeight() or 88
    local reserved = dockH + xpH + self.GAP

    if host and host.GetPoint and not (_G.InCombatLockdown and _G.InCombatLockdown()) then
        if not self._hostBaseAnchor then
            local p, rel, rp, x, y = host:GetPoint(1)
            local top = host.GetTop and host:GetTop()
            local scale = (host.GetScale and host:GetScale()) or 1
            local origH = (host.GetHeight and host:GetHeight()) or 500
            if p then
                self._hostBaseAnchor = { p = p, rel = rel or _G.UIParent, rp = rp or p, x = x or 0, y = y or 0, top = top, scale = scale, origH = origH }
            end
        end

        local base = self._hostBaseAnchor
        if base then
            f:ClearAllPoints()
            f:SetPoint(base.p, base.rel, base.rp, base.x, base.y)
            if CR.UI.XPBuffBar and CR.UI.XPBuffBar.AnchorBelow then
                CR.UI.XPBuffBar:AnchorBelow(f)
            end

            if host.ignoreFramePositionManager ~= nil then
                host.ignoreFramePositionManager = true
            end
            if not self._isRepositioningHost then
                self._isRepositioningHost = true
                local scale = (host.GetScale and host:GetScale()) or 1
                host:ClearAllPoints()
                host:SetPoint(base.p, base.rel, base.rp, base.x, base.y - (reserved / scale))
                if host.SetHeight and host.GetTop then
                    local hostTop = host:GetTop()
                    if type(hostTop) == "number" then
                        local maxScreenH = math.max(self.MIN_TRACKER_HEIGHT, (hostTop - self.SCREEN_MARGIN) / scale)
                        local targetH = math.min(base.origH or 550, maxScreenH)
                        host:SetHeight(math.max(self.MIN_TRACKER_HEIGHT, targetH))
                    end
                end
                self._isRepositioningHost = false
            end
            return
        end
    end

    -- Fallback standalone placement if no host tracker exists
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -28, -220)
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
    f.collapseBtn:SetText(collapsed and "+" or "-")

    if collapsed then
        f.stepText:Hide()
        f.subText:Hide()
        f.warnText:Hide()
        f:SetHeight(26)
        f:Show()
        self:Relayout()
        return
    end

    f.stepText:Show()
    f.subText:Show()

    local nodes = (plan and plan.orderedNodes) or {}
    local graph = plan and plan.graph
    local first = nodes[1]
    local leg1 = journey and journey.legs and journey.legs[1]

    local primaryLine
    if leg1 and leg1.kind ~= "walk" then
        primaryLine = "|cff44ddffTravel:|r " .. (leg1.label or "Follow route") .. "\n|cffaaaaaaThen:|r " .. self:FormatNodeLine(first, graph)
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
        f.subText:SetText(first and "Final step in queue" or "Select a mode or dungeon via [Mode]")
    end

    if plan and plan.logWarning then
        f.warnText:SetText(plan.logWarning)
        f.warnText:Show()
    else
        f.warnText:SetText("")
        f.warnText:Hide()
    end

    local h = 32
        + (f.stepText:GetStringHeight() or 16) + 6
        + (f.subText:GetStringHeight() or 14) + 6
        + (plan and plan.logWarning and ((f.warnText:GetStringHeight() or 14) + 6) or 0)
    f:SetHeight(math.max(68, math.ceil(h)))
    f:Show()
    self:Relayout()
end
