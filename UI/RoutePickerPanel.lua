-- GPS-style starting zone route picker popup (/cr routes or [Routes] button on TrackerDock).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RoutePickerPanel = {}
CR.UI.RoutePickerPanel = RoutePickerPanel

RoutePickerPanel.MAX_ROWS = 8
RoutePickerPanel._sortBy = "recommended"

local SORT_SPECS = {
    { id = "recommended", label = "Rec" },
    { id = "xp",          label = "XP/hr" },
    { id = "gold",        label = "Gold/hr" },
    { id = "closest",     label = "Closest" },
}

local function FormatQuestBreakdown(opt)
    local parts = {}
    if (opt.activeCount or 0) > 0 then
        parts[#parts + 1] = opt.activeCount .. " active"
    end
    if (opt.turninCount or 0) > 0 then
        parts[#parts + 1] = opt.turninCount .. " turn-in"
    end
    if (opt.pickupCount or 0) > 0 then
        parts[#parts + 1] = opt.pickupCount .. " pickup"
    end
    if #parts == 0 then
        parts[#parts + 1] = tostring(opt.questCount or 0) .. " quests"
    end
    return table.concat(parts, " · ")
end

local function ApplyRowStyle(row, selected)
    if not row or not row.bg then return end
    if selected then
        if row.bg.SetColorTexture then row.bg:SetColorTexture(0.24, 0.19, 0.04, 0.90) end
        if row.borderTop and row.borderTop.SetColorTexture then row.borderTop:SetColorTexture(1.0, 0.84, 0.22, 0.90) end
        if row.borderBot and row.borderBot.SetColorTexture then row.borderBot:SetColorTexture(1.0, 0.84, 0.22, 0.90) end
    else
        if row.bg.SetColorTexture then row.bg:SetColorTexture(0.08, 0.08, 0.10, 0.82) end
        if row.borderTop and row.borderTop.SetColorTexture then row.borderTop:SetColorTexture(0.38, 0.34, 0.20, 0.45) end
        if row.borderBot and row.borderBot.SetColorTexture then row.borderBot:SetColorTexture(0.38, 0.34, 0.20, 0.45) end
    end
end

function RoutePickerPanel:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local ok, f = pcall(_G.CreateFrame, "Frame", "ChronoRoutePickerPanel", _G.UIParent, "BasicFrameTemplateWithInset")
    if ok and f then
        f:SetSize(424, 468)
        if f.TitleText then
            f.TitleText:SetText("ChronoRoute — Choose Starting Route")
        end
    else
        f = _G.CreateFrame("Frame", "ChronoRoutePickerPanel", _G.UIParent, "BackdropTemplate")
        f:SetSize(424, 468)
        if f.SetBackdrop then
            f:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 16, edgeSize = 24,
                insets = { left = 6, right = 6, top = 6, bottom = 6 },
            })
            f:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
        end
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
        title:SetText("ChronoRoute — Choose Starting Route")
        f.TitleText = title
        local closeBtn = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    end

    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 30)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(selfFrame) selfFrame:StartMoving() end)
    f:SetScript("OnDragStop", function(selfFrame) selfFrame:StopMovingOrSizing() end)

    if type(_G.UISpecialFrames) == "table" then
        local seen = false
        for _, name in ipairs(_G.UISpecialFrames) do
            if name == "ChronoRoutePickerPanel" then seen = true; break end
        end
        if not seen then
            table.insert(_G.UISpecialFrames, "ChronoRoutePickerPanel")
        end
    end

    -- Top GPS control bar: Best Overall (Auto) | Turn In All | Refresh
    local autoBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    autoBtn:SetSize(156, 22)
    autoBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -34)
    autoBtn:SetText("Best Overall (Auto)")
    autoBtn:SetScript("OnClick", function()
        if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
        RoutePickerPanel:Hide()
    end)
    f.autoBtn = autoBtn

    local turninsBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    turninsBtn:SetSize(136, 22)
    turninsBtn:SetPoint("LEFT", autoBtn, "RIGHT", 6, 0)
    turninsBtn:SetText("Turn In All")
    turninsBtn:SetScript("OnClick", function()
        if CR.Config then
            if CR.Config.ClearTargets then CR.Config:ClearTargets() end
            if CR.Config.ClearPreferredStartZone then CR.Config:ClearPreferredStartZone() end
            CR.Config:Set("mode", "auto")
            CR.Config:Set("autoPreset", "turnins")
        end
        if CR.EventBus and CR.EventBus.MarkDirty then
            CR.EventBus:MarkDirty("ui_preset_turnins", true)
        end
        RoutePickerPanel:Hide()
    end)
    f.turninsBtn = turninsBtn

    local refreshBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    refreshBtn:SetSize(84, 22)
    refreshBtn:SetPoint("LEFT", turninsBtn, "RIGHT", 6, 0)
    refreshBtn:SetText("Refresh")
    refreshBtn:SetScript("OnClick", function()
        RoutePickerPanel:Refresh()
    end)
    f.refreshBtn = refreshBtn

    -- Sort pills
    local sortLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sortLbl:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -64)
    sortLbl:SetText("Sort by:")
    sortLbl:SetTextColor(0.85, 0.85, 0.85)

    f.sortBtns = {}
    for idx, spec in ipairs(SORT_SPECS) do
        local sb = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        sb:SetSize(64, 18)
        sb:SetPoint("LEFT", sortLbl, "RIGHT", 8 + (idx - 1) * 68, 0)
        sb:SetText(spec.label)
        sb:SetScript("OnClick", function()
            RoutePickerPanel._sortBy = spec.id
            RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
        end)
        f.sortBtns[spec.id] = sb
    end

    local statusTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -84)
    statusTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -84)
    statusTxt:SetJustifyH("LEFT")
    statusTxt:SetTextColor(0.95, 0.82, 0.35)
    f.statusTxt = statusTxt

    -- Pre-allocated pool of 8 clickable zone rows
    f.rows = {}
    for i = 1, self.MAX_ROWS do
        local row = _G.CreateFrame("Button", nil, f)
        row:SetSize(392, 42)
        row:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -104 - (i - 1) * 44)
        if row.EnableMouse then row:EnableMouse(true) end
        if row.RegisterForClicks then row:RegisterForClicks("LeftButtonUp") end
        if row.SetHighlightTexture then
            row:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        end

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(row)
        row.bg = bg

        local borderTop = row:CreateTexture(nil, "BORDER")
        borderTop:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        borderTop:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
        borderTop:SetHeight(1)
        row.borderTop = borderTop

        local borderBot = row:CreateTexture(nil, "BORDER")
        borderBot:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        borderBot:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
        borderBot:SetHeight(1)
        row.borderBot = borderBot

        local titleTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        titleTxt:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -5)
        titleTxt:SetPoint("RIGHT", row, "RIGHT", -156, 0)
        titleTxt:SetJustifyH("LEFT")
        titleTxt:SetWordWrap(false)
        row.titleTxt = titleTxt

        local rateTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        rateTxt:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
        rateTxt:SetWidth(148)
        rateTxt:SetJustifyH("RIGHT")
        rateTxt:SetWordWrap(false)
        rateTxt:SetTextColor(1.0, 0.88, 0.35)
        row.rateTxt = rateTxt

        local infoTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        infoTxt:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 5)
        infoTxt:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 5)
        infoTxt:SetJustifyH("LEFT")
        infoTxt:SetWordWrap(false)
        infoTxt:SetTextColor(0.82, 0.86, 0.90)
        row.infoTxt = infoTxt

        row:SetScript("OnClick", function(selfBtn)
            local opt = selfBtn._option
            if opt and CR.SelectStartZone then
                CR:SelectStartZone(opt.uiMapID, opt.zoneName)
            end
            RoutePickerPanel:Hide()
        end)
        row:SetScript("OnEnter", function(selfBtn)
            local opt = selfBtn._option
            if not _G.GameTooltip or not opt then return end
            local ro = CR.Solver and CR.Solver.RouteOptions
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(opt.zoneName or ("Zone " .. tostring(opt.uiMapID)), 1.0, 0.85, 0.25)
            if ro then
                _G.GameTooltip:AddLine(string.format("Est. %s · %s · %s total",
                    ro:FormatXPPerHour(opt.xpPerHour),
                    ro:FormatGoldPerHour(opt.copperPerHour),
                    ro:FormatDuration(opt.durationSec)
                ), 0.55, 0.95, 0.65, true)
            end
            if type(opt.sampleQuests) == "table" and #opt.sampleQuests > 0 then
                _G.GameTooltip:AddLine(" ")
                for _, sq in ipairs(opt.sampleQuests) do
                    local prefix = sq.isReady and "|cff55ee66[Turn-in]|r " or (sq.isActive and "|cffffd200[Active]|r " or "|cffcccccc[Pickup]|r ")
                    _G.GameTooltip:AddLine(prefix .. tostring(sq.name), 1, 1, 1, true)
                end
            end
            _G.GameTooltip:AddLine(" ")
            _G.GameTooltip:AddLine("Click to start here (resumes full Auto when finished).", 0.75, 0.75, 0.75, true)
            _G.GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)

        row:Hide()
        f.rows[i] = row
    end

    f:Hide()
    self.frame = f
    return f
end

function RoutePickerPanel:Refresh(snapshot, graph, collapsed, clusters)
    local f = self:EnsureFrame()
    if not f then return {} end

    local ro = CR.Solver and CR.Solver.RouteOptions
    if not ro then return {} end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    graph = graph or (CR.currentPlan and CR.currentPlan.graph) or nil

    local options, meta = ro:BuildZoneOptions(snapshot, graph, collapsed, clusters, CR.Navigation and CR.Navigation.TravelOracle, {
        sortBy = self._sortBy,
        maxOptions = self.MAX_ROWS,
    })
    self._lastOptions = options

    local prefID, prefName = nil, nil
    if CR.Config and CR.Config.GetPreferredStartZone then
        prefID, prefName = CR.Config:GetPreferredStartZone()
    end
    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode") or "auto"
    local curPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset") or "leveling"

    if f.turninsBtn and f.turninsBtn.SetText then
        local rc = meta and meta.readyTurninCount or 0
        f.turninsBtn:SetText(rc > 0 and string.format("Turn In All (%d)", rc) or "Turn In All")
    end
    for id, sb in pairs(f.sortBtns or {}) do
        if sb.SetEnabled then sb:SetEnabled(self._sortBy ~= id) end
    end
    if f.statusTxt and f.statusTxt.SetText then
        if curMode == "auto" and curPreset == "turnins" then
            f.statusTxt:SetText("Current: Turn In All Completed Quests")
        elseif prefID then
            f.statusTxt:SetText("Current Start Route: " .. tostring(prefName or ("Zone " .. tostring(prefID))) .. " (auto-resumes after)")
        else
            f.statusTxt:SetText("Current: Best Overall (Full Auto) — Pick a zone to start there:")
        end
    end

    for i = 1, self.MAX_ROWS do
        local row = f.rows[i]
        local opt = options[i]
        if row then
            if opt then
                row._option = opt
                local tagStr = opt.tag and (" |cffffd200[" .. opt.tag .. "]|r") or ""
                row.titleTxt:SetText(tostring(opt.zoneName or ("Zone " .. tostring(opt.uiMapID))) .. tagStr)
                row.rateTxt:SetText(string.format("%s · %s", ro:FormatXPPerHour(opt.xpPerHour), ro:FormatGoldPerHour(opt.copperPerHour)))
                local travelStr = (opt.travelToStartSec or 0) <= 15 and "Here" or (ro:FormatDuration(opt.travelToStartSec) .. " travel")
                row.infoTxt:SetText(string.format("%s · %s · %s zone total", FormatQuestBreakdown(opt), travelStr, ro:FormatDuration(opt.durationSec)))
                ApplyRowStyle(row, opt.isSelected == true)
                row:Show()
            else
                row._option = nil
                row:Hide()
            end
        end
    end

    if #options == 0 and f.statusTxt and f.statusTxt.SetText then
        f.statusTxt:SetText("No eligible outdoor zone clusters found right now.")
    end
    return options
end

function RoutePickerPanel:Show()
    local f = self:EnsureFrame()
    if not f then return end
    self:Refresh()
    f:Show()
end

function RoutePickerPanel:Hide()
    if self.frame and self.frame.Hide then
        self.frame:Hide()
    end
end

function RoutePickerPanel:Toggle()
    local f = self:EnsureFrame()
    if not f then return end
    if f.IsShown and f:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end
