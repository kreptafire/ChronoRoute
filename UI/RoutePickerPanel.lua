-- GPS-style starting zone route picker popup (/cr routes or [Routes] button on TrackerDock).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RoutePickerPanel = {}
CR.UI.RoutePickerPanel = RoutePickerPanel

RoutePickerPanel.MAX_ROWS = 8
RoutePickerPanel._sortBy = "recommended"
RoutePickerPanel._view = "zones"
RoutePickerPanel._showAllDungeons = false
RoutePickerPanel._dungeonPage = 1
RoutePickerPanel._zonePage = 1
RoutePickerPanel._repPage = 1
RoutePickerPanel._repOnlyWithQuests = false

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

    local f = CR.UI.Shared.CreateStandardWindow("ChronoRoutePickerPanel", "ChronoRoute — Routes, Dungeons & Reputations", 456, 504, {
        bgAlpha = 0.95,
        titleX = 14,
        titleY = -10,
        centerY = 30,
        registerSpecial = true,
    })
    if not f then return nil end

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

    -- View tabs (Zones | Dungeons | Reputation) + right-side contextual controls
    local zonesTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    zonesTabBtn:SetSize(56, 18)
    zonesTabBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -62)
    zonesTabBtn:SetText("Zones")
    zonesTabBtn:SetScript("OnClick", function()
        RoutePickerPanel._view = "zones"
        RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
    end)
    f.zonesTabBtn = zonesTabBtn

    local dungeonsTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    dungeonsTabBtn:SetSize(72, 18)
    dungeonsTabBtn:SetPoint("LEFT", zonesTabBtn, "RIGHT", 4, 0)
    dungeonsTabBtn:SetText("Dungeons")
    dungeonsTabBtn:SetScript("OnClick", function()
        RoutePickerPanel._view = "dungeons"
        RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
    end)
    f.dungeonsTabBtn = dungeonsTabBtn

    local reputationTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    reputationTabBtn:SetSize(80, 18)
    reputationTabBtn:SetPoint("LEFT", dungeonsTabBtn, "RIGHT", 4, 0)
    reputationTabBtn:SetText("Reputation")
    reputationTabBtn:SetScript("OnClick", function()
        RoutePickerPanel._view = "reputation"
        RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
    end)
    f.reputationTabBtn = reputationTabBtn

    -- Sort pills (visible in Zones view)
    f.sortBtns = {}
    for idx, spec in ipairs(SORT_SPECS) do
        local sb = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        sb:SetSize(50, 18)
        sb:SetPoint("LEFT", reputationTabBtn, "RIGHT", 10 + (idx - 1) * 53, 0)
        sb:SetText(spec.label)
        sb:SetScript("OnClick", function()
            RoutePickerPanel._sortBy = spec.id
            RoutePickerPanel._zonePage = 1
            if spec.id == "xp" or spec.id == "gold" then
                local targetPreset = (spec.id == "xp") and "leveling" or "gold"
                if CR.Config then
                    if CR.Config.SetExplicitAutoPreset then
                        CR.Config:SetExplicitAutoPreset(targetPreset)
                    elseif CR.Config.Set then
                        CR.Config:Set("autoPreset", targetPreset)
                    end
                    CR.Config:Set("mode", "auto")
                end
                if CR.EventBus and CR.EventBus.MarkDirty then
                    CR.EventBus:MarkDirty("ui_routes_preset_" .. targetPreset, true)
                end
            end
            RoutePickerPanel:Refresh(CR.lastSnapshot, nil)
        end)
        f.sortBtns[spec.id] = sb
    end

    -- Dungeon toolbar controls (visible in Dungeons view)
    local allDungeonsBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    allDungeonsBtn:SetSize(88, 18)
    allDungeonsBtn:SetPoint("LEFT", reputationTabBtn, "RIGHT", 10, 0)
    allDungeonsBtn:SetText("Show All")
    allDungeonsBtn:SetScript("OnClick", function()
        RoutePickerPanel._showAllDungeons = not RoutePickerPanel._showAllDungeons
        RoutePickerPanel._dungeonPage = 1
        RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
    end)
    allDungeonsBtn:Hide()
    f.allDungeonsBtn = allDungeonsBtn

    -- Reputation toolbar controls (visible in Reputation view)
    local repFilterBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    repFilterBtn:SetSize(96, 18)
    repFilterBtn:SetPoint("LEFT", reputationTabBtn, "RIGHT", 10, 0)
    repFilterBtn:SetText("All Reps")
    repFilterBtn:SetScript("OnClick", function()
        RoutePickerPanel._repOnlyWithQuests = not RoutePickerPanel._repOnlyWithQuests
        RoutePickerPanel._repPage = 1
        RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
    end)
    repFilterBtn:Hide()
    f.repFilterBtn = repFilterBtn

    local prevPageBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    prevPageBtn:SetSize(28, 20)
    prevPageBtn:SetPoint("BOTTOM", f, "BOTTOM", -44, 10)
    prevPageBtn:SetText("<")
    prevPageBtn:SetScript("OnClick", function()
        if RoutePickerPanel._view == "dungeons" then
            RoutePickerPanel._dungeonPage = math.max(1, (RoutePickerPanel._dungeonPage or 1) - 1)
        elseif RoutePickerPanel._view == "reputation" then
            RoutePickerPanel._repPage = math.max(1, (RoutePickerPanel._repPage or 1) - 1)
        else
            RoutePickerPanel._zonePage = math.max(1, (RoutePickerPanel._zonePage or 1) - 1)
        end
        RoutePickerPanel:Refresh(CR.lastSnapshot, nil)
    end)
    f.prevPageBtn = prevPageBtn

    local pageTxt = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pageTxt:SetPoint("LEFT", prevPageBtn, "RIGHT", 6, 0)
    pageTxt:SetWidth(48)
    pageTxt:SetJustifyH("CENTER")
    pageTxt:SetText("1/1")
    f.pageTxt = pageTxt

    local nextPageBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    nextPageBtn:SetSize(28, 20)
    nextPageBtn:SetPoint("LEFT", pageTxt, "RIGHT", 6, 0)
    nextPageBtn:SetText(">")
    nextPageBtn:SetScript("OnClick", function()
        if RoutePickerPanel._view == "dungeons" then
            RoutePickerPanel._dungeonPage = (RoutePickerPanel._dungeonPage or 1) + 1
        elseif RoutePickerPanel._view == "reputation" then
            RoutePickerPanel._repPage = (RoutePickerPanel._repPage or 1) + 1
        else
            RoutePickerPanel._zonePage = (RoutePickerPanel._zonePage or 1) + 1
        end
        RoutePickerPanel:Refresh(CR.lastSnapshot, nil)
    end)
    f.nextPageBtn = nextPageBtn

    local statusTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -86)
    statusTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -86)
    statusTxt:SetJustifyH("LEFT")
    statusTxt:SetTextColor(0.95, 0.82, 0.35)
    f.statusTxt = statusTxt

    -- Pre-allocated pool of 8 clickable rows
    f.rows = {}
    for i = 1, self.MAX_ROWS do
        local row = _G.CreateFrame("Button", nil, f)
        row:SetSize(424, 42)
        row:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -106 - (i - 1) * 44)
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
            local rep = selfBtn._reputation
            if rep and CR.SelectReputationRoute then
                CR:SelectReputationRoute(rep.factionID, rep.name)
                RoutePickerPanel:Refresh(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
                return
            end
            local dng = selfBtn._dungeon
            if dng and CR.SelectDungeonPrep then
                CR:SelectDungeonPrep(dng.id, dng.name, "route_picker_dungeon")
                RoutePickerPanel:Hide()
                return
            end
            local opt = selfBtn._option
            if opt and CR.SelectStartZone then
                CR:SelectStartZone(opt.uiMapID, opt.zoneName)
            end
            RoutePickerPanel:Hide()
        end)
        row:SetScript("OnEnter", function(selfBtn)
            local rep = selfBtn._reputation
            if _G.GameTooltip and rep then
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(tostring(rep.name or ("Faction " .. tostring(rep.factionID))), 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine(string.format("Standing: %s (%d)", tostring(rep.standingLabel or "Neutral"), rep.standing or 0), 0.55, 0.95, 0.65, true)
                local qLine = string.format("%d quests · +%d total rep", rep.questCount or 0, rep.totalRep or 0)
                if (rep.repeatableCount or 0) > 0 then
                    qLine = qLine .. string.format(" (%d repeatable)", rep.repeatableCount)
                end
                _G.GameTooltip:AddLine(qLine, 0.82, 0.88, 0.96, true)
                if type(rep.sampleQuests) == "table" and #rep.sampleQuests > 0 then
                    _G.GameTooltip:AddLine(" ")
                    for _, sq in ipairs(rep.sampleQuests) do
                        local tag = sq.isRepeatable and "|cff55ccff[Repeat]|r " or "|cffffd200[Quest]|r "
                        _G.GameTooltip:AddLine(string.format("%s%s (+%d)", tag, tostring(sq.name), sq.amount or 0), 1, 1, 1, true)
                    end
                end
                _G.GameTooltip:AddLine(" ")
                _G.GameTooltip:AddLine("Click to optimize ChronoRoute for this reputation.", 0.75, 0.75, 0.75, true)
                _G.GameTooltip:Show()
                return
            end
            local dng = selfBtn._dungeon
            if _G.GameTooltip and dng then
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(string.format("%s (%d-%d)", tostring(dng.name or "Dungeon"), dng.minLevel or 1, dng.maxLevel or 60), 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine(string.format("%d active · %d missing · %d completed (%d eligible)",
                    dng.activeCount or 0, dng.missingCount or 0, dng.completedCount or 0, dng.totalEligible or 0),
                    0.55, 0.95, 0.65, true)
                if (dng.skippedCount or 0) > 0 then
                    _G.GameTooltip:AddLine(string.format("%d quest(s) currently skipped", dng.skippedCount), 0.95, 0.65, 0.45, true)
                end
                _G.GameTooltip:AddLine(" ")
                _G.GameTooltip:AddLine("Click to activate Dungeon Prep (use Skip '>' on any prep quest you don't want).", 0.75, 0.75, 0.75, true)
                _G.GameTooltip:Show()
                return
            end
            local opt = selfBtn._option
            if not _G.GameTooltip or not opt then return end
            local ro = CR.Solver and CR.Solver.RouteOptions
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(opt.zoneName or ("Zone " .. tostring(opt.uiMapID)), 1.0, 0.85, 0.25)
            if ro then
                if RoutePickerPanel._isMaxLevel then
                    _G.GameTooltip:AddLine(string.format("Est. %s · %s total",
                        ro:FormatGoldPerHour(opt.copperPerHour),
                        ro:FormatDuration(opt.durationSec)
                    ), 0.55, 0.95, 0.65, true)
                else
                    _G.GameTooltip:AddLine(string.format("Est. %s · %s · %s total",
                        ro:FormatXPPerHour(opt.xpPerHour),
                        ro:FormatGoldPerHour(opt.copperPerHour),
                        ro:FormatDuration(opt.durationSec)
                    ), 0.55, 0.95, 0.65, true)
                end
            end
            if type(opt.sampleQuests) == "table" and #opt.sampleQuests > 0 then
                _G.GameTooltip:AddLine(" ")
                for _, sq in ipairs(opt.sampleQuests) do
                    local prefix = sq.isReady and "|cff55ee66[Turn-in]|r " or (sq.isActive and "|cffffd200[Active]|r " or "|cffcccccc[Pickup]|r ")
                    _G.GameTooltip:AddLine(prefix .. tostring(sq.name), 1, 1, 1, true)
                end
            end
            if opt.isUnvisited and opt.hasBreadcrumb and opt.breadcrumbName then
                _G.GameTooltip:AddLine(" ")
                _G.GameTooltip:AddLine(string.format("Breadcrumb: %s (%s)",
                    tostring(opt.breadcrumbName), tostring(opt.breadcrumbFromZone or "nearby")), 0.45, 0.85, 1.0, true)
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
    local dp = CR.Solver and CR.Solver.DungeonPrep
    if self._view ~= "dungeons" and not ro then return {} end
    if self._view == "dungeons" and not dp then return {} end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}

    local prefID, prefName = nil, nil
    if CR.Config and CR.Config.GetPreferredStartZone then
        prefID, prefName = CR.Config:GetPreferredStartZone()
    end
    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode") or "auto"
    local curPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset") or "leveling"
    local selectedDungeonID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID") or nil

    local isDungeons = (self._view == "dungeons")
    local isReputation = (self._view == "reputation")
    local evalGraph = (isDungeons or isReputation) and (graph or (CR.currentPlan and CR.currentPlan.graph)) or graph
    local selectedRepID = CR.Config and CR.Config.Get and CR.Config:Get("reputationFactionID") or nil
    local snapIsMax = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(snapshot) == true) or false
    if snapIsMax and self._sortBy == "xp" then
        self._sortBy = "gold"
    end
    if f.zonesTabBtn and f.zonesTabBtn.SetEnabled then f.zonesTabBtn:SetEnabled(isDungeons or isReputation) end
    if f.dungeonsTabBtn and f.dungeonsTabBtn.SetEnabled then f.dungeonsTabBtn:SetEnabled(not isDungeons) end
    if f.reputationTabBtn and f.reputationTabBtn.SetEnabled then f.reputationTabBtn:SetEnabled(not isReputation) end
    if f.allDungeonsBtn and f.allDungeonsBtn.SetShown then
        f.allDungeonsBtn:SetShown(isDungeons)
        if f.allDungeonsBtn.SetText then
            f.allDungeonsBtn:SetText(self._showAllDungeons and "Show: All" or "Show All")
        end
    end
    if f.repFilterBtn and f.repFilterBtn.SetShown then
        f.repFilterBtn:SetShown(isReputation)
        if f.repFilterBtn.SetText then
            f.repFilterBtn:SetText(self._repOnlyWithQuests and "Quests Only" or "All Reps")
        end
    end
    if f.prevPageBtn and f.prevPageBtn.SetShown then f.prevPageBtn:SetShown(true) end
    if f.pageTxt and f.pageTxt.SetShown then f.pageTxt:SetShown(true) end
    if f.nextPageBtn and f.nextPageBtn.SetShown then f.nextPageBtn:SetShown(true) end

    local zoneOptions, zoneMeta = nil, nil
    if (not isReputation) and ro and ro.BuildZoneOptions then
        zoneOptions, zoneMeta = ro:BuildZoneOptions(snapshot, graph, collapsed, clusters, CR.Navigation and CR.Navigation.TravelOracle, {
            sortBy = self._sortBy,
            maxOptions = 0,
        })
    end
    local isMax = (zoneMeta and zoneMeta.isMaxLevel == true) or snapIsMax
    self._isMaxLevel = isMax
    if isMax and self._sortBy == "xp" then
        self._sortBy = "gold"
    end
    local visSortIdx = 0
    for _, spec in ipairs(SORT_SPECS) do
        local sb = f.sortBtns and f.sortBtns[spec.id]
        if sb then
            local showPill = (not isDungeons) and (not isReputation) and (not (isMax and spec.id == "xp"))
            if sb.SetShown then sb:SetShown(showPill) end
            if showPill then
                visSortIdx = visSortIdx + 1
                if sb.ClearAllPoints and sb.SetPoint and f.reputationTabBtn then
                    sb:ClearAllPoints()
                    sb:SetPoint("LEFT", f.reputationTabBtn, "RIGHT", 10 + (visSortIdx - 1) * 53, 0)
                end
                local presetMismatch = (spec.id == "xp" and curPreset ~= "leveling")
                    or (spec.id == "gold" and curPreset ~= "gold")
                if sb.SetEnabled then sb:SetEnabled(self._sortBy ~= spec.id or presetMismatch) end
            end
        end
    end
    if f.turninsBtn and f.turninsBtn.SetText then
        local rc = (zoneMeta and zoneMeta.readyTurninCount) or 0
        f.turninsBtn:SetText(rc > 0 and string.format("Turn In All (%d)", rc) or "Turn In All")
    end

    local activeDungeonName = nil
    if curMode == "dungeon_prep" and selectedDungeonID and dp and dp.GetCatalog then
        local cat = dp:GetCatalog(snapshot)
        activeDungeonName = cat and cat[selectedDungeonID] and cat[selectedDungeonID].n or ("Dungeon " .. tostring(selectedDungeonID))
    end
    local activeRepName = nil
    if curMode == "auto" and curPreset == "reputation" then
        if selectedRepID then
            local cap = CR.Compat and CR.Compat.CharacterAPI
            activeRepName = (cap and cap.GetFactionName and cap:GetFactionName(selectedRepID)) or ("Faction " .. tostring(selectedRepID))
        else
            activeRepName = "Any Faction"
        end
    end

    if f.statusTxt and f.statusTxt.SetText then
        if curMode == "auto" and curPreset == "reputation" and activeRepName then
            f.statusTxt:SetText("Current: Reputation — " .. tostring(activeRepName))
        elseif curMode == "dungeon_prep" and activeDungeonName then
            f.statusTxt:SetText("Current: Dungeon Prep — " .. tostring(activeDungeonName))
        elseif curMode == "dungeon_prep" then
            f.statusTxt:SetText("Current: Dungeon Prep — Pick a dungeon to start:")
        elseif curMode == "auto" and curPreset == "turnins" then
            f.statusTxt:SetText("Current: Turn In All Completed Quests")
        elseif prefID then
            f.statusTxt:SetText("Current Start Route: " .. tostring(prefName or ("Zone " .. tostring(prefID))) .. " (auto-resumes after)")
        elseif isReputation then
            f.statusTxt:SetText("All Reputations — Pick a faction to optimize:")
        elseif isDungeons then
            f.statusTxt:SetText("Current: Best Overall (Full Auto) — Pick a dungeon to prep:")
        else
            f.statusTxt:SetText(string.format("All Level Zones (%d) — Pick a zone to start there:", #(zoneOptions or {})))
        end
    end

    if isReputation then
        local list = (ro and ro.BuildReputationOptions) and ro:BuildReputationOptions(snapshot, evalGraph, collapsed, {
            onlyWithQuests = self._repOnlyWithQuests == true,
        }) or {}
        self._lastReputations = list
        local perPage = self.MAX_ROWS
        local totalPages = math.max(1, math.ceil(#list / perPage))
        local page = math.max(1, math.min(totalPages, self._repPage or 1))
        self._repPage = page
        if CR.UI.Shared and CR.UI.Shared.UpdatePagerButtons then
            CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, page, totalPages)
        end

        local startIdx = (page - 1) * perPage
        for i = 1, self.MAX_ROWS do
            local row = f.rows[i]
            local rep = list[startIdx + i]
            if row then
                row._option = nil
                row._dungeon = nil
                if rep then
                    row._reputation = rep
                    local badge = rep.isSelected and " |cffffd200[Active]|r" or ""
                    row.titleTxt:SetText(tostring(rep.name or ("Faction " .. tostring(rep.factionID))) .. badge)
                    row.rateTxt:SetText(tostring(rep.standingLabel or "Neutral"))
                    local info
                    if (rep.questCount or 0) > 0 then
                        info = string.format("%d quests · +%d rep", rep.questCount, rep.totalRep or 0)
                        if (rep.repeatableCount or 0) > 0 then
                            info = info .. string.format(" (%d repeat)", rep.repeatableCount)
                        end
                    else
                        info = "0 quests in current graph"
                    end
                    if rep.hasLiveStanding then
                        info = info .. string.format(" · Standing %d", rep.standing or 0)
                    end
                    row.infoTxt:SetText(info)
                    ApplyRowStyle(row, rep.isSelected == true)
                    row:Show()
                else
                    row._reputation = nil
                    row:Hide()
                end
            end
        end
        if #list == 0 and f.statusTxt and f.statusTxt.SetText then
            f.statusTxt:SetText("No matching reputations found. Click 'All Reps' above.")
        end
        return list
    end

    if isDungeons then
        local list = dp:ListDungeons(snapshot, evalGraph, { includeAll = self._showAllDungeons == true })
        self._lastDungeons = list
        local perPage = self.MAX_ROWS
        local totalPages = math.max(1, math.ceil(#list / perPage))
        local page = math.max(1, math.min(totalPages, self._dungeonPage or 1))
        self._dungeonPage = page
        if CR.UI.Shared and CR.UI.Shared.UpdatePagerButtons then
            CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, page, totalPages)
        end

        local startIdx = (page - 1) * perPage
        for i = 1, self.MAX_ROWS do
            local row = f.rows[i]
            local d = list[startIdx + i]
            if row then
                row._option = nil
                row._reputation = nil
                if d then
                    row._dungeon = d
                    local isSelected = (curMode == "dungeon_prep" and selectedDungeonID == d.id)
                    local badge = isSelected and " |cffffd200[Active]|r"
                        or ((d.missingCount == 0 and (d.activeCount or 0) > 0) and " |cff55ee66[Ready]|r" or "")
                    row.titleTxt:SetText(tostring(d.name or ("Dungeon " .. tostring(d.id))) .. badge)
                    row.rateTxt:SetText(string.format("Lv %d-%d", d.minLevel or 1, d.maxLevel or 60))
                    local info = string.format("%d active · %d missing · %d done (%d total)",
                        d.activeCount or 0, d.missingCount or 0, d.completedCount or 0, d.totalEligible or 0)
                    if (d.skippedCount or 0) > 0 then
                        info = info .. string.format(" · %d skipped", d.skippedCount)
                    end
                    row.infoTxt:SetText(info)
                    ApplyRowStyle(row, isSelected)
                    row:Show()
                else
                    row._dungeon = nil
                    row:Hide()
                end
            end
        end
        if #list == 0 and f.statusTxt and f.statusTxt.SetText then
            f.statusTxt:SetText("No eligible dungeons found at your level. Click 'Show All' above.")
        end
        return list
    end

    local options = zoneOptions or {}
    self._lastOptions = options
    local perPage = self.MAX_ROWS
    local totalPages = math.max(1, math.ceil(#options / perPage))
    local page = math.max(1, math.min(totalPages, self._zonePage or 1))
    self._zonePage = page
    if CR.UI.Shared and CR.UI.Shared.UpdatePagerButtons then
        CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, page, totalPages)
    end

    local startIdx = (page - 1) * perPage
    for i = 1, self.MAX_ROWS do
        local row = f.rows[i]
        local opt = options[startIdx + i]
        if row then
            row._dungeon = nil
            row._reputation = nil
            if opt then
                row._option = opt
                local tagStr = opt.tag and (" |cffffd200[" .. opt.tag .. "]|r") or ""
                row.titleTxt:SetText(tostring(opt.zoneName or ("Zone " .. tostring(opt.uiMapID))) .. tagStr)
                if isMax then
                    row.rateTxt:SetText(ro:FormatGoldPerHour(opt.copperPerHour))
                else
                    row.rateTxt:SetText(string.format("%s · %s", ro:FormatXPPerHour(opt.xpPerHour), ro:FormatGoldPerHour(opt.copperPerHour)))
                end
                local travelStr = (opt.travelToStartSec or 0) <= 15 and "Here" or (ro:FormatDuration(opt.travelToStartSec) .. " travel")
                local bcSuffix = (opt.isUnvisited and opt.hasBreadcrumb) and " · Breadcrumb" or ""
                row.infoTxt:SetText(string.format("%s · %s · %s total%s", FormatQuestBreakdown(opt), travelStr, ro:FormatDuration(opt.durationSec), bcSuffix))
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

function RoutePickerPanel:ShowDungeons()
    self._view = "dungeons"
    self._dungeonPage = 1
    self:Show()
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
