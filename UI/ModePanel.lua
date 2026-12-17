-- Mode switcher & Dungeon Prep selector UI (/cr ui or [Mode] button on TrackerDock).
local _, CR = ...
CR = CR or _G.ChronoRoute

local ModePanel = {}
CR.UI.ModePanel = ModePanel

local AUTO_PRESETS = {
    { id = "leveling",      label = "Leveling (XP / hr)" },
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

    local ok, f = pcall(_G.CreateFrame, "Frame", "ChronoRouteModePanel", _G.UIParent, "BasicFrameTemplateWithInset")
    if ok and f then
        f:SetSize(388, 500)
        if f.TitleText then
            f.TitleText:SetText("ChronoRoute Modes & Dungeon Prep")
        end
    else
        f = _G.CreateFrame("Frame", "ChronoRouteModePanel", _G.UIParent, "BackdropTemplate")
        f:SetSize(388, 500)
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 16, edgeSize = 24,
            insets = { left = 6, right = 6, top = 6, bottom = 6 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.07, 0.94)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -12)
        title:SetText("ChronoRoute Modes & Dungeon Prep")
        local closeBtn = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    end
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 20)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(selfFrame) selfFrame:StartMoving() end)
    f:SetScript("OnDragStop", function(selfFrame) selfFrame:StopMovingOrSizing() end)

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
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 172)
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
            CR.Config:Set("autoPreset", p.id)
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

    -- Footer toggles
    local toggles = {
        { key = "showArrow",            label = "Crazy Arrow" },
        { key = "showArrowETA",         label = "Arrow ETA" },
        { key = "showMapLines",         label = "Map Lines" },
        { key = "routeSortTracker",     label = "Route-Order Tracker" },
        { key = "autoTrackRouteQuests", label = "Auto-Watch Quests" },
        { key = "showXPBuffs",          label = "XP Bonus Bar" },
        { key = "showDungeonBanner",    label = "Dungeon Banner" },
        { key = "showVendorBanner",     label = "Vendor Banner" },
        { key = "showQuestTips",        label = "Quest Tips" },
        { key = "includeClassQuests",   label = "Class Quests" },
        { key = "includeProfessions",   label = "Profession Guide" },
    }
    f.checks = {}
    for i, t in ipairs(toggles) do
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local cb = _G.CreateFrame("CheckButton", "ChronoRouteOpt_" .. t.key, f, "UICheckButtonTemplate")
        cb:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14 + col * 175, 136 - row * 22)
        if cb.Text then cb.Text:SetText(t.label) end
        cb:SetScript("OnClick", function(selfBtn)
            CR.Config:Set(t.key, selfBtn:GetChecked() == true)
            TriggerResolve("ui_opt_" .. t.key)
        end)
        f.checks[t.key] = cb
    end

    f:Hide()
    self.frame = f
    return f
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
    local preset = CR.Config:Get("autoPreset") or "leveling"
    local sub = CR.Config:Get("targetSubMode") or "recommended"

    f.autoPane:SetShown(mode == "auto")
    f.targetPane:SetShown(mode == "target")
    f.dungeonPane:SetShown(mode == "dungeon_prep")
    f.focusedBtn:SetShown(mode ~= "auto")
    f.recBtn:SetShown(mode ~= "auto")

    for _, p in ipairs(AUTO_PRESETS) do
        local btn = f.autoPane.buttons[p.id]
        if btn then
            btn:SetEnabled(preset ~= p.id or mode ~= "auto")
        end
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

    for key, cb in pairs(f.checks) do
        cb:SetChecked(CR.Config:Get(key) ~= false)
    end
end

function ModePanel:Toggle()
    local f = self:EnsureFrame()
    if not f then return end
    if f:IsShown() then
        f:Hide()
    else
        self:Refresh()
        f:Show()
    end
end
