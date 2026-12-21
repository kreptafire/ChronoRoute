-- Mode switcher & Dungeon Prep selector UI (/cr ui or [Mode] button on TrackerDock).
local _, CR = ...
CR = CR or _G.ChronoRoute

local ModePanel = {}
CR.UI.ModePanel = ModePanel

local AUTO_PRESETS = {
    { id = "leveling",      label = "Leveling (XP / hr)" },
    { id = "gold",          label = "Gold / hr" },
    { id = "dungeons",      label = "Leveling + Relevant Dungeons" },
    { id = "completionist", label = "Completionist (All Unfinished)" },
    { id = "reputation",    label = "Reputation / Faction Unlock" },
    { id = "turnins",       label = "Turn In All Completed Quests" },
}

local function TriggerResolve(reason)
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(reason or "mode_panel", true)
    end
end

function ModePanel:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = CR.UI.Shared.CreateStandardWindow("ChronoRouteModePanel", "ChronoRoute Modes & Dungeon Prep", 388, 602, {
        bgAlpha = 0.94,
        titleX = 16,
        titleY = -12,
        centerY = 20,
    })
    if not f then return nil end

    -- Mode tabs: Auto | Target | Dungeon Prep
    local tabSpecs = {
        { id = "auto",         label = "Auto Mode" },
        { id = "target",       label = "Target Mode" },
        { id = "dungeon_prep", label = "Dungeon Prep" },
    }
    f.tabs = {}
    for idx, spec in ipairs(tabSpecs) do
        local btn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        btn:SetSize(112, 24)
        btn:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (idx - 1) * 118, -40)
        btn:SetText(spec.label)
        btn:SetScript("OnClick", function()
            CR.Config:Set("mode", spec.id)
            ModePanel:Refresh()
            TriggerResolve("ui_tab_" .. spec.id)
        end)
        f.tabs[spec.id] = btn
    end

    -- Content container
    local body = _G.CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -74)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 274)
    f.body = body

    -- Auto pane
    local autoPane = _G.CreateFrame("Frame", nil, body)
    autoPane:SetAllPoints()
    autoPane.buttons = {}
    for idx, p in ipairs(AUTO_PRESETS) do
        local b = _G.CreateFrame("Button", nil, autoPane, "UIPanelButtonTemplate")
        b:SetSize(340, 26)
        b:SetPoint("TOPLEFT", autoPane, "TOPLEFT", 4, -8 - (idx - 1) * 32)
        b:SetText(p.label)
        b:SetScript("OnClick", function()
            CR.Config:Set("mode", "auto")
            if CR.Config.SetExplicitAutoPreset then
                CR.Config:SetExplicitAutoPreset(p.id)
            else
                CR.Config:Set("autoPreset", p.id)
            end
            if p.id == "reputation" then
                ModePanel:Refresh()
                ModePanel:ShowRepPicker()
                TriggerResolve("ui_preset_reputation")
                return
            end
            ModePanel:HideRepPicker()
            ModePanel:Refresh()
            TriggerResolve("ui_preset_" .. p.id)
        end)
        autoPane.buttons[p.id] = b
    end
    f.autoPane = autoPane

    -- Target pane
    local targetPane = _G.CreateFrame("Frame", nil, body)
    targetPane:SetAllPoints()
    local tInfo = targetPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tInfo:SetPoint("TOPLEFT", targetPane, "TOPLEFT", 4, -8)
    tInfo:SetWidth(340)
    tInfo:SetJustifyH("LEFT")
    targetPane.info = tInfo

    local clearBtn = _G.CreateFrame("Button", nil, targetPane, "UIPanelButtonTemplate")
    clearBtn:SetSize(130, 22)
    clearBtn:SetPoint("TOPLEFT", targetPane, "TOPLEFT", 4, -120)
    clearBtn:SetText("Clear Targets")
    clearBtn:SetScript("OnClick", function()
        CR.Config:ClearTargets()
        ModePanel:Refresh()
        TriggerResolve("ui_clear_targets")
    end)
    f.targetPane = targetPane

    -- Dungeon Prep pane
    local dungeonPane = _G.CreateFrame("Frame", nil, body)
    dungeonPane:SetAllPoints()

    local allChk = _G.CreateFrame("CheckButton", "ChronoRouteShowAllDungeonsCheck", dungeonPane, "UICheckButtonTemplate")
    allChk:SetPoint("TOPLEFT", dungeonPane, "TOPLEFT", 0, -2)
    if allChk.Text then allChk.Text:SetText("Show all dungeons (incl. grey/high)") end
    allChk:SetScript("OnClick", function(selfBtn)
        ModePanel._showAllDungeons = selfBtn:GetChecked() == true
        ModePanel:RefreshDungeonList()
    end)
    dungeonPane.showAllCheck = allChk

    local scroll = _G.CreateFrame("ScrollFrame", "ChronoRouteDungeonScroll", dungeonPane, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", dungeonPane, "TOPLEFT", 0, -28)
    scroll:SetPoint("BOTTOMRIGHT", dungeonPane, "BOTTOMRIGHT", -24, 34)
    local content = _G.CreateFrame("Frame", nil, scroll)
    content:SetSize(320, 200)
    scroll:SetScrollChild(content)
    dungeonPane.scrollContent = content
    dungeonPane.rows = {}
    f.dungeonPane = dungeonPane

    -- Shared Focused vs Recommended sub-mode toggle (visible in Target & Dungeon Prep)
    local focusedBtn = _G.CreateFrame("Button", nil, body, "UIPanelButtonTemplate")
    focusedBtn:SetSize(160, 22)
    focusedBtn:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 4, 4)
    focusedBtn:SetText("Sub-Mode: Focused")
    focusedBtn:SetScript("OnClick", function()
        CR.Config:Set("targetSubMode", "focused")
        ModePanel:Refresh()
        TriggerResolve("ui_sub_focused")
    end)
    f.focusedBtn = focusedBtn

    local recBtn = _G.CreateFrame("Button", nil, body, "UIPanelButtonTemplate")
    recBtn:SetSize(172, 22)
    recBtn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 4)
    recBtn:SetText("Sub-Mode: Recommended")
    recBtn:SetScript("OnClick", function()
        CR.Config:Set("targetSubMode", "recommended")
        ModePanel:Refresh()
        TriggerResolve("ui_sub_recommended")
    end)
    f.recBtn = recBtn

    -- Pathing style slider (Direct <-> Roads / Avoid Mobs) with Auto mode
    local function formatSafetyLabel(pct, isAuto, reason)
        if isAuto then
            if reason == "safe_zone" then
                local tag = (pct <= 25 and "Direct") or (pct >= 75 and "Roads / Safe") or "Balanced"
                return string.format("Pathing: Auto — %s (%d%%, Safe Zone)", tag, pct)
            elseif pct <= 25 then
                return string.format("Pathing: Auto — Direct (%d%%)", pct)
            elseif pct >= 75 then
                return string.format("Pathing: Auto — Roads / Safe (%d%%)", pct)
            end
            return string.format("Pathing: Auto — Balanced (%d%%)", pct)
        end
        if pct <= 25 then
            return string.format("Pathing: Direct (%d%%)", pct)
        elseif pct >= 75 then
            return string.format("Pathing: Roads / Avoid Mobs (%d%%)", pct)
        end
        return string.format("Pathing: Balanced (%d%%)", pct)
    end
    local pathLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pathLabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 18, 250)
    pathLabel:SetText(formatSafetyLabel(50, true, "at_level"))
    f.pathSafetyLabel = pathLabel

    local autoCheck = _G.CreateFrame("CheckButton", "ChronoRouteOpt_pathSafetyAuto", f, "UICheckButtonTemplate")
    autoCheck:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 308, 244)
    if autoCheck.Text then autoCheck.Text:SetText("Auto") end
    f.pathSafetyAutoCheck = autoCheck

    local slider = _G.CreateFrame("Slider", "ChronoRoutePathSafetySlider", f, "OptionsSliderTemplate")
    slider:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 20, 226)
    slider:SetSize(348, 16)
    if slider.SetMinMaxValues then slider:SetMinMaxValues(0, 100) end
    if slider.SetValueStep then slider:SetValueStep(5) end
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    local lowTxt = slider.Low or _G["ChronoRoutePathSafetySliderLow"]
    local highTxt = slider.High or _G["ChronoRoutePathSafetySliderHigh"]
    local midTxt = slider.Text or _G["ChronoRoutePathSafetySliderText"]
    if type(lowTxt) == "table" and type(lowTxt.SetText) == "function" then lowTxt:SetText("Direct") end
    if type(highTxt) == "table" and type(highTxt.SetText) == "function" then highTxt:SetText("Roads / Avoid Mobs") end
    if type(midTxt) == "table" and type(midTxt.SetText) == "function" then midTxt:SetText("") end
    autoCheck:SetScript("OnClick", function(selfBtn)
        local checked = (selfBtn:GetChecked() == true)
        CR.Config:Set("pathSafetyAuto", checked)
        if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ClearCache then
            CR.Navigation.TerrainPathfinder:ClearCache()
        end
        if CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
            CR.Navigation.TravelOracle:ClearCache(true, false)
        end
        ModePanel:Refresh()
        TriggerResolve("ui_path_safety_auto")
    end)
    slider:SetScript("OnValueChanged", function(_, rawVal)
        if f._syncingPathSafety then return end
        local n = tonumber(rawVal) or 50
        local rounded = math.floor(n / 5 + 0.5) * 5
        if rounded < 0 then rounded = 0 elseif rounded > 100 then rounded = 100 end
        local v = rounded / 100
        if f.pathSafetyLabel and f.pathSafetyLabel.SetText then
            f.pathSafetyLabel:SetText(formatSafetyLabel(rounded, false))
        end
        local cur = (CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))) or 0.5
        local wasAuto = (CR.Config and CR.Config.IsPathSafetyAuto and CR.Config:IsPathSafetyAuto()) == true
        if wasAuto or math.abs(v - cur) >= 0.01 then
            CR.Config:Set("pathSafety", v)
            if f.pathSafetyAutoCheck and f.pathSafetyAutoCheck.SetChecked then
                f.pathSafetyAutoCheck:SetChecked(false)
            end
            if slider.SetAlpha then slider:SetAlpha(1.0) end
            if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ClearCache then
                CR.Navigation.TerrainPathfinder:ClearCache()
            end
            if CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
                CR.Navigation.TravelOracle:ClearCache(true, false)
            end
            TriggerResolve("ui_path_safety")
        end
    end)
    f.pathSafetySlider = slider

    -- Footer toggles
    local toggles = {
        { key = "showArrow",            label = "Crazy Arrow" },
        { key = "showArrowETA",         label = "Arrow ETA" },
        { key = "showOverlayArrow",     label = "Secondary Blue Arrow" },
        { key = "showMapLines",         label = "Map Lines" },
        { key = "routeSortTracker",     label = "Route-Order Tracker" },
        { key = "autoTrackRouteQuests", label = "Auto-Watch Quests" },
        { key = "showXPBuffs",          label = "XP Bonus Bar" },
        { key = "showDungeonBanner",    label = "Dungeon Banner" },
        { key = "showVendorBanner",     label = "Vendor Banner" },
        { key = "showQuestTips",        label = "Quest Tips" },
        { key = "includeClassQuests",   label = "Class Quests" },
        { key = "includeProfessions",   label = "Profession Guide" },
        { key = "includePvPQuests",     label = "Include PvP Quests" },
        { key = "autoVendorRouting",    label = "Auto Vendor Stops" },
    }
    f.checks = {}
    for i, t in ipairs(toggles) do
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local cb = _G.CreateFrame("CheckButton", "ChronoRouteOpt_" .. t.key, f, "UICheckButtonTemplate")
        cb:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14 + col * 175, 190 - row * 22)
        if cb.Text then cb.Text:SetText(t.label) end
        cb:SetScript("OnClick", function(selfBtn)
            CR.Config:Set(t.key, selfBtn:GetChecked() == true)
            if t.key == "showOverlayArrow" and CR.Navigation and CR.Navigation.Arrow and CR.Navigation.Arrow.RefreshNow then
                CR.Navigation.Arrow:RefreshNow()
            end
            TriggerResolve("ui_opt_" .. t.key)
        end)
        f.checks[t.key] = cb
    end

    local perfLogBtn = _G.CreateFrame("Button", "ChronoRoutePerfLogButton", f, "UIPanelButtonTemplate")
    perfLogBtn:SetSize(140, 22)
    perfLogBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
    perfLogBtn:SetText("Performance Log")
    perfLogBtn:SetScript("OnClick", function()
        if CR.UI and CR.UI.InfoPopups and CR.UI.InfoPopups.TogglePerfLogPopup then
            CR.UI.InfoPopups:TogglePerfLogPopup()
        end
    end)
    f.perfLogBtn = perfLogBtn

    if f.SetScript then
        f:SetScript("OnHide", function()
            ModePanel:HideRepPicker()
        end)
    end
    f:Hide()
    self.frame = f
    return f
end

function ModePanel:EnsureRepPickerFrame()
    if self.repPickerFrame or not _G.CreateFrame or not _G.UIParent then return self.repPickerFrame end
    local parent = self:EnsureFrame()
    if not parent then return nil end

    local rf = CR.UI.Shared.CreateStandardWindow("ChronoRouteRepPickerPanel", "Pick Reputation", 320, 460, {
        bgAlpha = 0.95,
        titleX = 14,
        titleY = -12,
        centerY = 20,
    })
    if not rf then return nil end
    if rf.ClearAllPoints and rf.SetPoint then
        rf:ClearAllPoints()
        rf:SetPoint("TOPLEFT", parent, "TOPRIGHT", 6, 0)
    end

    local anyBtn = _G.CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
    anyBtn:SetSize(164, 22)
    anyBtn:SetPoint("TOPLEFT", rf, "TOPLEFT", 14, -38)
    anyBtn:SetText("Any Reputation (Auto)")
    anyBtn:SetScript("OnClick", function()
        if CR.SelectReputationRoute then
            CR:SelectReputationRoute(nil)
        else
            CR.Config:Set("mode", "auto")
            CR.Config:Set("autoPreset", "reputation")
            CR.Config:Set("reputationFactionID", nil)
            TriggerResolve("ui_rep_any")
        end
        ModePanel:Refresh()
        ModePanel:RefreshRepPicker()
    end)
    rf.anyBtn = anyBtn

    local chk = _G.CreateFrame("CheckButton", "ChronoRouteRepQuestsOnlyCheck", rf, "UICheckButtonTemplate")
    chk:SetPoint("LEFT", anyBtn, "RIGHT", 6, 0)
    if chk.Text then chk.Text:SetText("Quests Only") end
    chk:SetScript("OnClick", function(selfBtn)
        ModePanel._repOnlyWithQuests = selfBtn:GetChecked() == true
        ModePanel:RefreshRepPicker()
    end)
    rf.questsOnlyChk = chk

    local scroll = _G.CreateFrame("ScrollFrame", "ChronoRouteRepPickerScroll", rf, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", rf, "TOPLEFT", 12, -68)
    scroll:SetPoint("BOTTOMRIGHT", rf, "BOTTOMRIGHT", -28, 14)
    local content = _G.CreateFrame("Frame", nil, scroll)
    content:SetSize(272, 200)
    scroll:SetScrollChild(content)
    rf.scrollContent = content
    rf.rows = {}

    rf:Hide()
    self.repPickerFrame = rf
    return rf
end

function ModePanel:RefreshRepPicker()
    local rf = self.repPickerFrame
    if not rf then return {} end
    local ro = CR.Solver and CR.Solver.RouteOptions
    if not ro or not ro.BuildReputationOptions then return {} end

    local snapshot = CR.lastSnapshot
        or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    local evalGraph = CR.currentPlan and CR.currentPlan.graph
    local list = ro:BuildReputationOptions(snapshot, evalGraph, nil, {
        onlyWithQuests = self._repOnlyWithQuests == true,
    })
    local selectedID = CR.Config and CR.Config:Get("reputationFactionID") or nil
    if rf.questsOnlyChk and rf.questsOnlyChk.SetChecked then
        rf.questsOnlyChk:SetChecked(self._repOnlyWithQuests == true)
    end
    if rf.anyBtn and rf.anyBtn.SetEnabled then
        rf.anyBtn:SetEnabled(selectedID ~= nil)
    end

    for idx, rep in ipairs(list) do
        local row = rf.rows[idx]
        if not row then
            row = _G.CreateFrame("Button", nil, rf.scrollContent, "UIPanelButtonTemplate")
            row:SetSize(268, 22)
            row:SetPoint("TOPLEFT", rf.scrollContent, "TOPLEFT", 2, -(idx - 1) * 24)
            rf.rows[idx] = row
        end
        row._reputation = rep
        local prefix = (selectedID == rep.factionID) and "|cffffd200> |r" or ""
        local qTag = ((rep.questCount or 0) > 0) and string.format(" (%dq)", rep.questCount) or ""
        row:SetText(string.format("%s%s — %s%s", prefix, tostring(rep.name or ("Faction " .. tostring(rep.factionID))), tostring(rep.standingLabel or "Neutral"), qTag))
        row:SetScript("OnClick", function(selfBtn)
            local r = selfBtn._reputation
            if not r then return end
            if CR.SelectReputationRoute then
                CR:SelectReputationRoute(r.factionID, r.name)
            else
                CR.Config:Set("mode", "auto")
                CR.Config:Set("autoPreset", "reputation")
                CR.Config:Set("reputationFactionID", r.factionID)
                TriggerResolve("ui_select_reputation")
            end
            ModePanel:Refresh()
            ModePanel:RefreshRepPicker()
        end)
        row:Show()
    end
    for i = #list + 1, #rf.rows do
        rf.rows[i]._reputation = nil
        rf.rows[i]:Hide()
    end
    if rf.scrollContent and rf.scrollContent.SetHeight then
        rf.scrollContent:SetHeight(math.max(120, #list * 24))
    end
    return list
end

function ModePanel:ShowRepPicker()
    local rf = self:EnsureRepPickerFrame()
    if not rf then return nil end
    self:RefreshRepPicker()
    rf:Show()
    return rf
end

function ModePanel:HideRepPicker()
    if self.repPickerFrame and self.repPickerFrame.Hide then
        self.repPickerFrame:Hide()
    end
end

function ModePanel:RefreshDungeonList()
    local f = self.frame
    if not f or not f.dungeonPane or not CR.Solver.DungeonPrep then return end
    local dp = f.dungeonPane
    local snapshot = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot() or {}
    local list = CR.Solver.DungeonPrep:ListDungeons(snapshot, CR.currentPlan and CR.currentPlan.graph, {
        includeAll = self._showAllDungeons == true,
    })
    local selectedID = CR.Config and CR.Config:Get("selectedDungeonID")

    for idx, d in ipairs(list) do
        local row = dp.rows[idx]
        if not row then
            row = _G.CreateFrame("Button", nil, dp.scrollContent, "UIPanelButtonTemplate")
            row:SetSize(316, 22)
            row:SetPoint("TOPLEFT", dp.scrollContent, "TOPLEFT", 2, -(idx - 1) * 24)
            dp.rows[idx] = row
        end
        local prefix = (selectedID == d.id) and "|cffffd200> |r" or ""
        row:SetText(string.format("%s[%d-%d] %s (%d missing / %d)", prefix, d.minLevel, d.maxLevel, d.name, d.missingCount, d.totalEligible))
        row:SetScript("OnClick", function()
            if CR.SelectDungeonPrep then
                CR:SelectDungeonPrep(d.id, d.name, "ui_select_dungeon")
                ModePanel:Refresh()
                return
            end
            CR.Config:Set("selectedDungeonID", d.id)
            CR.Config:Set("mode", "dungeon_prep")
            ModePanel:Refresh()
            TriggerResolve("ui_select_dungeon")
        end)
        row:Show()
    end
    for i = #list + 1, #dp.rows do
        dp.rows[i]:Hide()
    end
    dp.scrollContent:SetHeight(math.max(120, #list * 24))
end

function ModePanel:Refresh()
    local f = self:EnsureFrame()
    if not f then return end

    local mode = CR.Config:Get("mode") or "auto"
    local isMax = (CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(CR.lastSnapshot) == true) or false
    local rawPreset = CR.Config:Get("autoPreset") or (isMax and "gold" or "leveling")
    local preset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(CR.lastSnapshot, rawPreset)) or rawPreset
    local sub = CR.Config:Get("targetSubMode") or "recommended"

    f.autoPane:SetShown(mode == "auto")
    f.targetPane:SetShown(mode == "target")
    f.dungeonPane:SetShown(mode == "dungeon_prep")
    f.focusedBtn:SetShown(mode ~= "auto")
    f.recBtn:SetShown(mode ~= "auto")

    local visIdx = 0
    local stepY = isMax and 32 or 28
    for _, p in ipairs(AUTO_PRESETS) do
        local btn = f.autoPane.buttons[p.id]
        if btn then
            if isMax and p.id == "leveling" then
                if btn.Hide then btn:Hide() end
            else
                visIdx = visIdx + 1
                if btn.ClearAllPoints and btn.SetPoint then
                    btn:ClearAllPoints()
                    btn:SetPoint("TOPLEFT", f.autoPane, "TOPLEFT", 4, -8 - (visIdx - 1) * stepY)
                end
                if btn.SetText then
                    if isMax and p.id == "gold" then
                        btn:SetText("Gold / hr (Default)")
                    elseif isMax and p.id == "dungeons" then
                        btn:SetText("Gold + Relevant Dungeons")
                    elseif p.id == "reputation" and mode == "auto" and preset == "reputation" then
                        local repID = CR.Config and CR.Config:Get("reputationFactionID")
                        if repID then
                            local cap = CR.Compat and CR.Compat.CharacterAPI
                            local rName = (cap and cap.GetFactionName and cap:GetFactionName(repID)) or ("Faction " .. tostring(repID))
                            btn:SetText("Reputation: " .. rName .. " (Change...)")
                        else
                            btn:SetText("Reputation: Any Faction (Pick...)")
                        end
                    else
                        btn:SetText(p.label)
                    end
                end
                if btn.Show then btn:Show() end
                if p.id == "reputation" then
                    btn:SetEnabled(true)
                else
                    btn:SetEnabled(preset ~= p.id or mode ~= "auto")
                end
            end
        end
    end
    local xpCb = f.checks and f.checks["showXPBuffs"]
    if xpCb and xpCb.Text and xpCb.Text.SetText then
        xpCb.Text:SetText(isMax and "Buffs Bar" or "XP Bonus Bar")
    end
    f.focusedBtn:SetEnabled(sub ~= "focused")
    f.recBtn:SetEnabled(sub ~= "recommended")

    local targets = CR.Config:GetTargetQuests() or {}
    if #targets == 0 then
        f.targetPane.info:SetText("No target quests set. Use /cr target <questID> to add a goal.")
    else
        local strs = {}
        for _, qid in ipairs(targets) do strs[#strs + 1] = tostring(qid) end
        f.targetPane.info:SetText("Target quest IDs: " .. table.concat(strs, ", "))
    end

    if mode == "dungeon_prep" then
        self:RefreshDungeonList()
    end
    if mode ~= "auto" or preset ~= "reputation" then
        self:HideRepPicker()
    elseif self.repPickerFrame and self.repPickerFrame.IsShown and self.repPickerFrame:IsShown() then
        self:RefreshRepPicker()
    end

    for key, cb in pairs(f.checks) do
        cb:SetChecked(CR.Config:Get(key) ~= false)
    end
    if f.pathSafetySlider and f.pathSafetySlider.SetValue then
        local effSafety, isAuto, reason
        if CR.Config and CR.Config.GetEffectivePathSafety then
            effSafety, isAuto, reason = CR.Config:GetEffectivePathSafety(CR.lastSnapshot)
        else
            effSafety = (CR.Config and CR.Config.Get and tonumber(CR.Config:Get("pathSafety"))) or 0.5
            isAuto = false
        end
        local pct = math.floor((tonumber(effSafety) or 0.5) * 100 + 0.5)
        if f.pathSafetyAutoCheck and f.pathSafetyAutoCheck.SetChecked then
            f.pathSafetyAutoCheck:SetChecked(isAuto == true)
        end
        f._syncingPathSafety = true
        f.pathSafetySlider:SetValue(pct)
        f._syncingPathSafety = false
        if f.pathSafetySlider.SetAlpha then
            f.pathSafetySlider:SetAlpha(isAuto and 0.65 or 1.0)
        end
        if f.pathSafetyLabel and f.pathSafetyLabel.SetText then
            if isAuto then
                if reason == "safe_zone" then
                    local tag = (pct <= 25 and "Direct") or (pct >= 75 and "Roads / Safe") or "Balanced"
                    f.pathSafetyLabel:SetText(string.format("Pathing: Auto — %s (%d%%, Safe Zone)", tag, pct))
                elseif pct <= 25 then
                    f.pathSafetyLabel:SetText(string.format("Pathing: Auto — Direct (%d%%)", pct))
                elseif pct >= 75 then
                    f.pathSafetyLabel:SetText(string.format("Pathing: Auto — Roads / Safe (%d%%)", pct))
                else
                    f.pathSafetyLabel:SetText(string.format("Pathing: Auto — Balanced (%d%%)", pct))
                end
            elseif pct <= 25 then
                f.pathSafetyLabel:SetText(string.format("Pathing: Direct (%d%%)", pct))
            elseif pct >= 75 then
                f.pathSafetyLabel:SetText(string.format("Pathing: Roads / Avoid Mobs (%d%%)", pct))
            else
                f.pathSafetyLabel:SetText(string.format("Pathing: Balanced (%d%%)", pct))
            end
        end
    end
end

function ModePanel:Toggle()
    local f = self:EnsureFrame()
    if not f then return end
    if f:IsShown() then
        self:HideRepPicker()
        f:Hide()
    else
        self:Refresh()
        f:Show()
    end
end
