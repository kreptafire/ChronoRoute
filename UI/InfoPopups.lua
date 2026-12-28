-- Unified interactive detail popups for ChronoRoute:
--   1. Dungeon Prep Status Popup (quest-by-quest breakdown + Route/Skip/Restore)
--   2. Repair & Auction House Details Popup (damaged gear, grey trash & Auctionator AH items)
--   3. Full Route Overview Popup (complete ordered step list with per-step Route/Skip)
--   4. Skipped Quests & Steps Popup (selective Unskip or Unskip All)
local _, CR = ...
CR = CR or _G.ChronoRoute

local InfoPopups = {}
CR.UI = CR.UI or {}
CR.UI.InfoPopups = InfoPopups

InfoPopups.MAX_ROWS = 10
InfoPopups._dungeonPage = 1
InfoPopups._vendorPage = 1
InfoPopups._vendorTab = "vendor" -- "vendor" | "ah"
InfoPopups._routePage = 1
InfoPopups._routeViewMode = "legs" -- "legs" | "queue"
InfoPopups._routeRank = 1 -- 1 = Best (#1) | 2 = 2nd Best (#2)
InfoPopups._skippedPage = 1

local function FormatZoneName(uiMapID)
    if type(uiMapID) ~= "number" or uiMapID <= 0 then return nil end
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(_G.C_Map.GetMapInfo, uiMapID)
        if ok and info and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.ZONE_NAMES) == "table" and net.ZONE_NAMES[uiMapID] then
        return net.ZONE_NAMES[uiMapID]
    end
    return nil
end

local function FormatCopper(copper)
    local vr = CR.Automation and CR.Automation.VendorRouting
    if vr and type(vr.FormatCopper) == "function" then
        return vr:FormatCopper(copper)
    end
    local c = math.max(0, math.floor((copper or 0) + 0.5))
    local g = math.floor(c / 10000)
    local s = math.floor((c % 10000) / 100)
    local rem = c % 100
    if g > 0 then return string.format("%dg %ds", g, s) end
    if s > 0 then return string.format("%ds %dc", s, rem) end
    return string.format("%dc", rem)
end

local EDGE_HIGHLIGHT = { 1.0, 0.84, 0.22, 0.90 }
local EDGE_NORMAL    = { 0.38, 0.34, 0.20, 0.45 }

local function CreateShellFrame(frameName, titleText, width, height)
    return CR.UI.Shared.CreateStandardWindow(frameName, titleText, width, height, {
        bgAlpha = 0.95,
        titleX = 14,
        titleY = -10,
        centerY = 20,
        registerSpecial = true,
    })
end

local function ApplyRowVisual(row, highlighted, variant)
    if not row then return end
    local isWarning = (variant == "rep_locked")
    if row.bg and row.bg.SetColorTexture then
        if isWarning then
            row.bg:SetColorTexture(0.26, 0.11, 0.04, 0.90)
        elseif highlighted then
            row.bg:SetColorTexture(0.24, 0.19, 0.04, 0.90)
        else
            row.bg:SetColorTexture(0.08, 0.08, 0.10, 0.82)
        end
    end
    local edgeC = isWarning and { 0.95, 0.45, 0.15, 0.85 } or (highlighted and EDGE_HIGHLIGHT or EDGE_NORMAL)
    if row.borderTop and row.borderTop.SetColorTexture then
        row.borderTop:SetColorTexture(edgeC[1], edgeC[2], edgeC[3], edgeC[4])
    end
    if row.borderBot and row.borderBot.SetColorTexture then
        row.borderBot:SetColorTexture(edgeC[1], edgeC[2], edgeC[3], edgeC[4])
    end
    if row.subTxt and row.subTxt.SetTextColor then
        if isWarning then
            row.subTxt:SetTextColor(1.0, 0.62, 0.28)
        else
            row.subTxt:SetTextColor(0.76, 0.78, 0.82)
        end
    end
end

local function OnVendorRowEnter(selfBtn)
    local link = selfBtn._itemLink
    if link and _G.GameTooltip and _G.GameTooltip.SetOwner and _G.GameTooltip.SetHyperlink then
        _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
        pcall(_G.GameTooltip.SetHyperlink, _G.GameTooltip, link)
        _G.GameTooltip:Show()
    end
end

local function OnVendorRowLeave()
    if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end
end

local function OnPopupActClick(btn)
    local mode = btn._popupMode
    if mode == "dungeon" then
        local item = btn._item
        if not item then return end
        if item.status == "skipped" then
            if CR.Config and CR.Config.RemoveSkippedForQuest then
                CR.Config:RemoveSkippedForQuest(item.questID)
            end
            if CR.EventBus and CR.EventBus.MarkDirty then
                CR.EventBus:MarkDirty("ui_dungeon_restore", true)
            end
        else
            if CR.Config and CR.Config:Get("mode") == "target" and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID == item.questID then
                if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
            elseif CR.SelectManualTargetQuest then
                CR:SelectManualTargetQuest(item.questID)
            end
        end
        InfoPopups:RefreshDungeonPopup()
    elseif mode == "route" then
        local qID = btn._questID
        if CR.Config and CR.Config:Get("mode") == "target" and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID == qID then
            if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
        elseif CR.SelectManualTargetQuest then
            CR:SelectManualTargetQuest(qID)
        end
        InfoPopups:RefreshRouteOverview()
    elseif mode == "skipped" then
        if CR.UnskipStepAt and btn._skipIndex then
            CR:UnskipStepAt(btn._skipIndex)
        end
        InfoPopups:RefreshSkippedPopup()
    end
end

local function OnPopupSkipClick(btn)
    local mode = btn._popupMode
    if mode == "dungeon" then
        local item = btn._item
        if not item then return end
        if CR.Config and CR.Config.AddSkippedStep then
            local nid = (item.status == "missing") and ("pickup:" .. tostring(item.questID)) or ("turnin:" .. tostring(item.questID))
            CR.Config:AddSkippedStep(nid, item.questID, item.name)
        end
        if CR.EventBus and CR.EventBus.MarkDirty then
            CR.EventBus:MarkDirty("ui_dungeon_skip", true)
        end
        InfoPopups:RefreshDungeonPopup()
    elseif mode == "route" then
        local idx, node, line = btn._idx, btn._node, btn._line
        if idx == 1 and CR.SkipCurrentStep then
            CR:SkipCurrentStep()
        else
            if CR.Config and CR.Config.AddSkippedStep then
                CR.Config:AddSkippedStep(node.id, node.questID, line)
            end
            if CR.EventBus and CR.EventBus.MarkDirty then
                CR.EventBus:MarkDirty("ui_overview_skip", true)
            end
        end
        InfoPopups:RefreshRouteOverview()
    end
end

local function CreatePooledRows(parent, count, topY, rowH, stepY, withActionBtns)
    local rows = {}
    for i = 1, count do
        local row = _G.CreateFrame("Button", nil, parent)
        row:SetSize(412, rowH)
        row:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, topY - (i - 1) * stepY)
        if row.EnableMouse then row:EnableMouse(true) end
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

        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("LEFT", row, "LEFT", 6, 0)
        if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        icon:Hide()
        row.icon = icon

        local titleTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        titleTxt:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -4)
        titleTxt:SetPoint("RIGHT", row, "RIGHT", withActionBtns and -94 or -86, 0)
        titleTxt:SetJustifyH("LEFT")
        titleTxt:SetWordWrap(false)
        row.titleTxt = titleTxt

        local subTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        subTxt:SetPoint("TOPLEFT", titleTxt, "BOTTOMLEFT", 0, -2)
        subTxt:SetPoint("RIGHT", row, "RIGHT", withActionBtns and -94 or -86, 0)
        subTxt:SetJustifyH("LEFT")
        subTxt:SetWordWrap(false)
        subTxt:SetTextColor(0.76, 0.80, 0.86)
        row.subTxt = subTxt

        local rightTxt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        rightTxt:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        rightTxt:SetJustifyH("RIGHT")
        row.rightTxt = rightTxt

        if withActionBtns then
            local skipBtn = _G.CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            skipBtn:SetSize(22, 18)
            skipBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
            skipBtn:SetText("×")
            skipBtn:SetScript("OnClick", OnPopupSkipClick)
            row.skipBtn = skipBtn

            local actBtn = _G.CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            actBtn:SetSize(56, 18)
            actBtn:SetPoint("RIGHT", skipBtn, "LEFT", -4, 0)
            actBtn:SetText("Route")
            actBtn:SetScript("OnClick", OnPopupActClick)
            row.actBtn = actBtn
        else
            row:SetScript("OnEnter", OnVendorRowEnter)
            row:SetScript("OnLeave", OnVendorRowLeave)
        end

        ApplyRowVisual(row, false)
        row:Hide()
        rows[i] = row
    end
    return rows
end

local function SetRowTextAnchor(row, hasIcon, rightOffset)
    if not row or not row.titleTxt or not row.titleTxt.ClearAllPoints then return end
    row.titleTxt:ClearAllPoints()
    if hasIcon and row.icon then
        row.icon:Show()
        row.titleTxt:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 4)
    else
        if row.icon then row.icon:Hide() end
        row.titleTxt:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -4)
    end
    local rightOff = rightOffset or (row.actBtn and -94 or -92)
    row.titleTxt:SetPoint("RIGHT", row, "RIGHT", rightOff, 0)
    if row.subTxt and row.subTxt.ClearAllPoints then
        row.subTxt:ClearAllPoints()
        row.subTxt:SetPoint("TOPLEFT", row.titleTxt, "BOTTOMLEFT", 0, -2)
        row.subTxt:SetPoint("RIGHT", row, "RIGHT", rightOff, 0)
    end
end

local function CreateFooterPager(f, onPrev, onNext, primaryLabel, onPrimary, onClose)
    local primaryBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    primaryBtn:SetSize(134, 22)
    primaryBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
    primaryBtn:SetText(primaryLabel)
    primaryBtn:SetScript("OnClick", onPrimary)
    f.primaryBtn = primaryBtn

    local closeBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    closeBtn:SetSize(64, 22)
    closeBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
    closeBtn:SetText("Close")
    closeBtn:SetScript("OnClick", onClose)
    f.footerCloseBtn = closeBtn

    local nextBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    nextBtn:SetSize(24, 20)
    nextBtn:SetPoint("RIGHT", closeBtn, "LEFT", -8, 0)
    nextBtn:SetText(">")
    nextBtn:SetScript("OnClick", onNext)
    f.nextPageBtn = nextBtn

    local pageTxt = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pageTxt:SetPoint("RIGHT", nextBtn, "LEFT", -4, 0)
    pageTxt:SetWidth(42)
    pageTxt:SetJustifyH("CENTER")
    pageTxt:SetText("1/1")
    f.pageTxt = pageTxt

    local prevBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    prevBtn:SetSize(24, 20)
    prevBtn:SetPoint("RIGHT", pageTxt, "LEFT", -4, 0)
    prevBtn:SetText("<")
    prevBtn:SetScript("OnClick", onPrev)
    f.prevPageBtn = prevBtn
end

function InfoPopups:HideAllExcept(keepKind)
    if keepKind ~= "dungeon" and self.dungeonFrame and self.dungeonFrame.Hide then
        self.dungeonFrame:Hide()
    end
    if keepKind ~= "vendor" and self.vendorFrame and self.vendorFrame.Hide then
        self.vendorFrame:Hide()
    end
    if keepKind ~= "route" and self.routeFrame and self.routeFrame.Hide then
        self.routeFrame:Hide()
    end
    if keepKind ~= "skipped" and self.skippedFrame and self.skippedFrame.Hide then
        self.skippedFrame:Hide()
    end
    if keepKind ~= "profession" and self.professionFrame and self.professionFrame.Hide then
        self.professionFrame:Hide()
    end
    if keepKind ~= "class_quest" and self.classQuestFrame and self.classQuestFrame.Hide then
        self.classQuestFrame:Hide()
    end
    if keepKind ~= "perf_log" and self.perfLogFrame and self.perfLogFrame.Hide then
        self.perfLogFrame:Hide()
    end
end

function InfoPopups:HideAll()
    self:HideAllExcept(nil)
end

-- ==========================================================================
-- 1. Dungeon Prep Status Popup
-- ==========================================================================

function InfoPopups:EnsureDungeonPopup()
    if self.dungeonFrame or not _G.CreateFrame or not _G.UIParent then
        return self.dungeonFrame
    end
    local f = CreateShellFrame("ChronoRouteDungeonInfoPopup", "ChronoRoute — Dungeon Prep Status", 440, 478)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)

    local repBar = _G.CreateFrame("Frame", nil, f)
    repBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 42)
    repBar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 42)
    repBar:SetHeight(30)
    local repBg = repBar:CreateTexture(nil, "BACKGROUND")
    repBg:SetAllPoints(repBar)
    repBg:SetColorTexture(0.24, 0.11, 0.03, 0.90)
    local repTop = repBar:CreateTexture(nil, "BORDER")
    repTop:SetHeight(1)
    repTop:SetPoint("TOPLEFT", repBar, "TOPLEFT", 0, 0)
    repTop:SetPoint("TOPRIGHT", repBar, "TOPRIGHT", 0, 0)
    repTop:SetColorTexture(0.95, 0.50, 0.15, 0.85)
    local repBot = repBar:CreateTexture(nil, "BORDER")
    repBot:SetHeight(1)
    repBot:SetPoint("BOTTOMLEFT", repBar, "BOTTOMLEFT", 0, 0)
    repBot:SetPoint("BOTTOMRIGHT", repBar, "BOTTOMRIGHT", 0, 0)
    repBot:SetColorTexture(0.95, 0.50, 0.15, 0.85)
    local repTxt = repBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    repTxt:SetPoint("LEFT", repBar, "LEFT", 8, 0)
    repTxt:SetPoint("RIGHT", repBar, "RIGHT", -178, 0)
    repTxt:SetJustifyH("LEFT")
    repTxt:SetTextColor(1.0, 0.72, 0.34)
    local repBtn = _G.CreateFrame("Button", nil, repBar, "UIPanelButtonTemplate")
    repBtn:SetSize(166, 22)
    repBtn:SetPoint("RIGHT", repBar, "RIGHT", -6, 0)
    repBtn:SetText("Optimize Rep")
    repBtn:SetScript("OnClick", function()
        local gate = InfoPopups._primaryRepGate
        if not gate then return end
        local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
        local curPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")
        local curFaction = CR.Config and CR.Config.Get and CR.Config:Get("reputationFactionID")
        if curMode == "auto" and curPreset == "reputation" and curFaction == gate.factionID then
            if CR.StopFactionRepRoute then CR:StopFactionRepRoute(true) end
        elseif CR.StartFactionRepRoute then
            CR:StartFactionRepRoute(gate.factionID, gate.factionName, gate.requiredStanding, InfoPopups._dungeonID)
        end
        InfoPopups:RefreshDungeonPopup()
    end)
    repBtn:SetScript("OnEnter", function(selfBtn)
        local gate = InfoPopups._primaryRepGate
        if _G.GameTooltip and gate then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Optimize " .. tostring(gate.factionName) .. " Reputation", 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine("Switches ChronoRoute to optimize outdoor reputation quests and repeatables for this faction until " .. tostring(gate.requiredLabel) .. " is reached.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    repBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    repBar:Hide()
    f.repBar = repBar
    f.repTxt = repTxt
    f.repBtn = repBtn
    f.repBar:Hide()

    CreateFooterPager(
        f,
        function()
            InfoPopups._dungeonPage = math.max(1, (InfoPopups._dungeonPage or 1) - 1)
            InfoPopups:RefreshDungeonPopup()
        end,
        function()
            InfoPopups._dungeonPage = (InfoPopups._dungeonPage or 1) + 1
            InfoPopups:RefreshDungeonPopup()
        end,
        "Start Prep Route",
        function()
            local dID = InfoPopups._dungeonID
            local dName = InfoPopups._dungeonName
            local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
            local selID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
            if curMode == "dungeon_prep" and selID == dID and CR.ReturnToAutoMode then
                CR:ReturnToAutoMode()
            elseif dID and CR.SelectDungeonPrep then
                CR:SelectDungeonPrep(dID, dName, "dungeon_popup_route")
            end
            InfoPopups:RefreshDungeonPopup()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.dungeonFrame = f
    return f
end

local STATUS_LABELS = {
    active     = "|cff66ee99[Active]|r",
    missing    = "|cffffd200[Missing]|r",
    rep_locked = "|cffff6633[Rep Locked]|r",
    inside     = "|cff66ccee[Inside]|r",
    skipped    = "|cff999999[Skipped]|r",
    completed  = "|cff55aaee[Done]|r",
}

local function FormatShortFactionButtonLabel(factionName)
    local name = tostring(factionName or "Faction")
    local firstWord = name:match("^(%S+)") or name
    local fullLabel = "Optimize " .. name .. " Rep"
    if #fullLabel <= 24 then
        return fullLabel
    end
    local shortLabel = "Optimize " .. firstWord .. " Rep"
    if #shortLabel <= 24 then
        return shortLabel
    end
    return "Optimize Rep"
end

function InfoPopups:RefreshDungeonPopup()
    local f = self:EnsureDungeonPopup()
    if not f then return end
    local dp = CR.Solver and CR.Solver.DungeonPrep
    local snap = CR.lastSnapshot or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot()) or {}
    local graph = CR.currentPlan and CR.currentPlan.graph
    local breakdown = (dp and dp.GetDungeonBreakdown and self._dungeonID)
        and dp:GetDungeonBreakdown(self._dungeonID, snap, graph)
        or nil

    if not breakdown then
        self._primaryRepGate = nil
        if f.repBar then f.repBar:Hide() end
        if self._dungeonFallbackRec then
            local fb = self._dungeonFallbackRec
            local fbName = fb.instanceName or fb.name or "Dungeon"
            local summary = (dp and dp.GetInDungeonQuestSummary)
                and dp:GetInDungeonQuestSummary(nil, fbName, snap, graph)
                or nil
            local items = (summary and summary.fallbackItems) or fb.fallbackItems or {}
            local doneCnt = (summary and summary.questsDone) or 0
            if f.TitleText and f.TitleText.SetText then
                f.TitleText:SetText(string.format("%s — Quests", fbName))
            end
            if f.summaryTxt and f.summaryTxt.SetText then
                if #items > 0 then
                    f.summaryTxt:SetText(string.format("Active: %d · Ready: %d", #items, doneCnt))
                else
                    f.summaryTxt:SetText("No quests in log for this dungeon.")
                end
            end
            if f.primaryBtn and f.primaryBtn.Hide then f.primaryBtn:Hide() end
            local totalPages = math.max(1, math.ceil(#items / self.MAX_ROWS))
            self._dungeonPage = math.min(totalPages, math.max(1, self._dungeonPage or 1))
            local startIdx = (self._dungeonPage - 1) * self.MAX_ROWS + 1
            CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._dungeonPage, totalPages)
            for i = 1, self.MAX_ROWS do
                local row = f.rows[i]
                local item = items[startIdx + i - 1]
                if row and item then
                    SetRowTextAnchor(row, false)
                    local tag = STATUS_LABELS[item.status] or ""
                    row.titleTxt:SetText(string.format("%s [%d] %s", tag, item.level or 0, item.name or ""))
                    row.subTxt:SetText(item.statusText or "")
                    if row.rightTxt then row.rightTxt:SetText("") end
                    ApplyRowVisual(row, false, item.status)
                    if row.actBtn then row.actBtn:Hide() end
                    if row.skipBtn then row.skipBtn:Hide() end
                    row:Show()
                elseif row then
                    row:Hide()
                end
            end
            return
        end
        if f.TitleText and f.TitleText.SetText then f.TitleText:SetText("ChronoRoute — Dungeon Prep Status") end
        if f.summaryTxt and f.summaryTxt.SetText then f.summaryTxt:SetText("No dungeon data available.") end
        for i = 1, self.MAX_ROWS do if f.rows[i] then f.rows[i]:Hide() end end
        return
    end
    if f.primaryBtn and f.primaryBtn.Show then f.primaryBtn:Show() end

    self._dungeonName = breakdown.name
    if f.TitleText and f.TitleText.SetText then
        f.TitleText:SetText(string.format("Dungeon Prep — %s (%d-%d)", breakdown.name, breakdown.minLevel, breakdown.maxLevel))
    end
    local zoneStr = breakdown.zoneName and (breakdown.zoneName .. " · ") or ""
    local repStr = ((breakdown.repLockedCount or 0) > 0) and string.format(" · Rep Locked: %d", breakdown.repLockedCount) or ""
    local skipStr = (breakdown.skippedCount > 0) and string.format(" · Skipped: %d", breakdown.skippedCount) or ""
    if f.summaryTxt and f.summaryTxt.SetText then
        f.summaryTxt:SetText(string.format(
            "%sActive: %d · Missing: %d · Done: %d%s%s",
            zoneStr, breakdown.activeCount, breakdown.missingCount, breakdown.completedCount, repStr, skipStr
        ))
    end

    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
    local curPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")
    local curRepFaction = CR.Config and CR.Config.Get and CR.Config:Get("reputationFactionID")
    local selID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
    local isActive = (curMode == "dungeon_prep" and selID == breakdown.id)
    if f.primaryBtn and f.primaryBtn.SetText then
        f.primaryBtn:SetText(isActive and "Return to Auto" or "Start Prep Route")
    end

    local primaryGate = breakdown.repGateFactions and breakdown.repGateFactions[1] or nil
    self._primaryRepGate = primaryGate
    if f.repBar then
        if primaryGate then
            local isFarming = (curMode == "auto" and curPreset == "reputation" and curRepFaction == primaryGate.factionID)
            if f.repTxt and f.repTxt.SetText then
                f.repTxt:SetText(string.format(
                    "|cffff9933Need Rep:|r %s (%s) — %d locked",
                    tostring(primaryGate.factionName),
                    tostring(primaryGate.requiredLabel),
                    primaryGate.gatedCount or 1
                ))
            end
            if f.repBtn and f.repBtn.SetText then
                f.repBtn:SetText(isFarming and "Stop Rep Farm" or FormatShortFactionButtonLabel(primaryGate.factionName))
            end
            f.repBar:Show()
        else
            f.repBar:Hide()
        end
    end

    local items = breakdown.items or {}
    local totalPages = math.max(1, math.ceil(#items / self.MAX_ROWS))
    self._dungeonPage = math.min(totalPages, math.max(1, self._dungeonPage or 1))
    local startIdx = (self._dungeonPage - 1) * self.MAX_ROWS + 1

    CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._dungeonPage, totalPages)

    local pinnedID = (curMode == "target" and CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID) or nil
    for i = 1, self.MAX_ROWS do
        local row = f.rows[i]
        local item = items[startIdx + i - 1]
        if row and item then
            SetRowTextAnchor(row, false)
            local tag = STATUS_LABELS[item.status] or ""
            row.titleTxt:SetText(string.format("%s [%d] %s", tag, item.level or 1, item.name or ""))
            row.subTxt:SetText(item.statusText or "")
            if row.rightTxt then row.rightTxt:SetText("") end
            ApplyRowVisual(row, pinnedID == item.questID, item.status)

            if row.actBtn and row.skipBtn then
                row.actBtn._popupMode = "dungeon"
                row.actBtn._item = item
                row.skipBtn._popupMode = "dungeon"
                row.skipBtn._item = item
                if item.status == "active" or item.status == "missing" then
                    row.actBtn:SetText((pinnedID == item.questID) and "Auto" or "Route")
                    row.actBtn:Show()
                    row.skipBtn:Show()
                elseif item.status == "skipped" then
                    row.actBtn:SetText("Restore")
                    row.actBtn:Show()
                    row.skipBtn:Hide()
                else
                    row.actBtn:Hide()
                    row.skipBtn:Hide()
                end
            end
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowDungeonPopup(recOrID)
    local isFallback = (type(recOrID) == "table" and recOrID.fallbackInstance == true and recOrID.id == nil)
    if isFallback then
        self:HideAllExcept("dungeon")
        local fbName = recOrID.name or recOrID.instanceName or "Dungeon"
        if self._dungeonID ~= nil or not self._dungeonFallbackRec or self._dungeonFallbackRec.name ~= fbName then
            self._dungeonPage = 1
        end
        self._dungeonID = nil
        self._dungeonFallbackRec = recOrID
        self._dungeonName = fbName
        local f = self:EnsureDungeonPopup()
        if not f then return false end
        self:RefreshDungeonPopup()
        if f.Show then f:Show() end
        return true
    end
    local dID = (type(recOrID) == "table" and recOrID.id) or (type(recOrID) == "number" and recOrID) or nil
    if not dID then return false end
    self:HideAllExcept("dungeon")
    if self._dungeonID ~= dID or self._dungeonFallbackRec ~= nil then
        self._dungeonPage = 1
    end
    self._dungeonID = dID
    self._dungeonFallbackRec = nil
    self._dungeonName = (type(recOrID) == "table" and recOrID.name) or self._dungeonName
    local f = self:EnsureDungeonPopup()
    if not f then return false end
    self:RefreshDungeonPopup()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleDungeonPopup(recOrID)
    if type(recOrID) == "table" and recOrID.fallbackInstance == true and recOrID.id == nil then
        local fbName = recOrID.name or recOrID.instanceName or "Dungeon"
        if self.dungeonFrame and self.dungeonFrame.IsShown and self.dungeonFrame:IsShown()
            and self._dungeonID == nil and self._dungeonFallbackRec and self._dungeonFallbackRec.name == fbName
        then
            self.dungeonFrame:Hide()
            return false
        end
        return self:ShowDungeonPopup(recOrID)
    end
    local dID = (type(recOrID) == "table" and recOrID.id) or (type(recOrID) == "number" and recOrID) or self._dungeonID
    if self.dungeonFrame and self.dungeonFrame.IsShown and self.dungeonFrame:IsShown() and self._dungeonID == dID and self._dungeonFallbackRec == nil then
        self.dungeonFrame:Hide()
        return false
    end
    return self:ShowDungeonPopup(dID or recOrID)
end

-- ==========================================================================
-- 2. Repair & Auction House Details Popup
-- ==========================================================================

function InfoPopups:EnsureVendorPopup()
    if self.vendorFrame or not _G.CreateFrame or not _G.UIParent then
        return self.vendorFrame
    end
    local f = CreateShellFrame("ChronoRouteVendorInfoPopup", "ChronoRoute — Repair & Auction Details", 440, 444)
    if not f then return nil end

    local vendorTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    vendorTabBtn:SetSize(132, 20)
    vendorTabBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32)
    vendorTabBtn:SetText("Repair & Trash")
    vendorTabBtn:SetScript("OnClick", function()
        InfoPopups._vendorTab = "vendor"
        InfoPopups._vendorPage = 1
        InfoPopups:RefreshVendorPopup()
    end)
    f.vendorTabBtn = vendorTabBtn

    local ahTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ahTabBtn:SetSize(132, 20)
    ahTabBtn:SetPoint("LEFT", vendorTabBtn, "RIGHT", 6, 0)
    ahTabBtn:SetText("Sell at AH")
    ahTabBtn:SetScript("OnClick", function()
        InfoPopups._vendorTab = "ah"
        InfoPopups._vendorPage = 1
        InfoPopups:RefreshVendorPopup()
    end)
    f.ahTabBtn = ahTabBtn

    local ahBuyTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ahBuyTabBtn:SetSize(132, 20)
    ahBuyTabBtn:SetPoint("LEFT", ahTabBtn, "RIGHT", 6, 0)
    ahBuyTabBtn:SetText("Buy for Quests")
    ahBuyTabBtn:SetScript("OnClick", function()
        InfoPopups._vendorTab = "ah_buy"
        InfoPopups._vendorPage = 1
        InfoPopups:RefreshVendorPopup()
    end)
    f.ahBuyTabBtn = ahBuyTabBtn

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -58)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -58)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, 9, -78, 32, 34, false)
    for _, row in ipairs(f.rows) do
        if row.SetScript then
            row:SetScript("OnClick", function(selfBtn)
                if selfBtn._ahBuyItemName and CR.Automation and CR.Automation.VendorRouting and CR.Automation.VendorRouting.SearchItemInAuctionator then
                    CR.Automation.VendorRouting:SearchItemInAuctionator(selfBtn._ahBuyItemName)
                end
            end)
        end
    end
    CreateFooterPager(
        f,
        function()
            InfoPopups._vendorPage = math.max(1, (InfoPopups._vendorPage or 1) - 1)
            InfoPopups:RefreshVendorPopup()
        end,
        function()
            InfoPopups._vendorPage = (InfoPopups._vendorPage or 1) + 1
            InfoPopups:RefreshVendorPopup()
        end,
        "Route to Vendor",
        function()
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if InfoPopups._vendorTab == "ah_buy" then
                if vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive() and vr.CancelAHBuyDetour then
                    vr:CancelAHBuyDetour()
                elseif vr.RequestAHBuyDetour then
                    vr:RequestAHBuyDetour()
                end
            elseif InfoPopups._vendorTab == "ah" then
                if vr.IsAHDetourActive and vr:IsAHDetourActive() and vr.CancelAHDetour then
                    vr:CancelAHDetour()
                elseif vr.RequestAHDetour then
                    vr:RequestAHDetour()
                end
            else
                if vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
                    vr:CancelVendorDetour()
                elseif vr.RequestVendorDetour then
                    vr:RequestVendorDetour()
                end
            end
            InfoPopups:RefreshVendorPopup()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.vendorFrame = f
    return f
end

function InfoPopups:RefreshVendorPopup()
    local f = self:EnsureVendorPopup()
    if not f then return end
    local vr = CR.Automation and CR.Automation.VendorRouting
    local snap = CR.lastSnapshot or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot()) or {}
    local ahSummary = (vr and vr.GetCachedAHSummary and vr:GetCachedAHSummary()) or { itemCount = 0, items = {}, totalGainCopper = 0 }
    local buySummary = (vr and vr.ScanQuestAHBuyItems and vr:ScanQuestAHBuyItems(snap, CR.currentPlan))
        or { itemCount = 0, items = {}, totalCostCopper = 0, pricedCount = 0 }
    local breakdown = (vr and vr.GetTrashAndDurabilityBreakdown and vr:GetTrashAndDurabilityBreakdown())
        or { trashItems = {}, trashStacks = 0, totalTrashCopper = 0, durability = { lowestPct = 100, damagedSlots = 0, items = {} } }

    local tab = (self._vendorTab == "ah" or self._vendorTab == "ah_buy") and self._vendorTab or "vendor"
    self._vendorTab = tab

    if f.vendorTabBtn then
        f.vendorTabBtn:SetText(string.format("Repair & Trash (%d)", (breakdown.trashStacks or 0) + ((breakdown.durability and breakdown.durability.damagedSlots) or 0)))
        if f.vendorTabBtn.SetAlpha then f.vendorTabBtn:SetAlpha(tab == "vendor" and 1.0 or 0.68) end
    end
    if f.ahTabBtn then
        f.ahTabBtn:SetText(string.format("Sell at AH (%d)", ahSummary.itemCount or 0))
        if f.ahTabBtn.SetAlpha then f.ahTabBtn:SetAlpha(tab == "ah" and 1.0 or 0.68) end
    end
    if f.ahBuyTabBtn then
        f.ahBuyTabBtn:SetText(string.format("Buy Quests (%d)", buySummary.itemCount or 0))
        if f.ahBuyTabBtn.SetAlpha then f.ahBuyTabBtn:SetAlpha(tab == "ah_buy" and 1.0 or 0.68) end
    end

    local displayRows = {}
    if tab == "ah_buy" then
        local bNode = CR.UI.VendorAlertBar and CR.UI.VendorAlertBar._currentAHBuyNode
        local aucName = (bNode and bNode.auctioneerName) or "Nearest Auctioneer"
        local distStr = (bNode and type(bNode.distanceYards) == "number" and bNode.distanceYards < math.huge)
            and string.format(" · %dy", math.floor(bNode.distanceYards + 0.5)) or ""
        if f.summaryTxt then
            if (buySummary.pricedCount or 0) > 0 and (buySummary.totalCostCopper or 0) > 0 then
                f.summaryTxt:SetText(string.format("%s%s — %d quest item%s · Est. total: ~%s",
                    aucName, distStr, buySummary.itemCount or 0, (buySummary.itemCount or 0) == 1 and "" or "s",
                    FormatCopper(buySummary.totalCostCopper or 0)))
            else
                f.summaryTxt:SetText(string.format("%s%s — %d quest item%s · Scan AH with Auctionator for prices",
                    aucName, distStr, buySummary.itemCount or 0, (buySummary.itemCount or 0) == 1 and "" or "s"))
            end
        end
        local buyActive = vr and vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive()
        if f.primaryBtn then f.primaryBtn:SetText(buyActive and "Cancel AH Route" or "Route to AH") end

        for _, entry in ipairs(buySummary.items or {}) do
            local ageTxt = (vr and vr.FormatPriceAge and entry.ageDays ~= nil) and vr:FormatPriceAge(entry.ageDays) or nil
            local ageSuffix = ageTxt and (" · " .. ageTxt) or ""
            local priceInfo = (entry.unitCopper and entry.unitCopper > 0)
                and (FormatCopper(entry.unitCopper) .. " ea" .. ageSuffix)
                or "No AH price scan yet"
            displayRows[#displayRows + 1] = {
                icon = entry.icon,
                itemLink = entry.itemLink,
                ahBuyItemName = entry.name,
                title = string.format("%s x%d (have %d/%d)", tostring(entry.name or "Item"), entry.missing or 1, entry.have or 0, entry.need or 1),
                sub = string.format("For: %s · %s", tostring(entry.questName or "Quest"), priceInfo),
                right = (entry.totalCopper and entry.totalCopper > 0)
                    and ("|cffffd200" .. FormatCopper(entry.totalCopper) .. "|r")
                    or "|cff999999No price|r",
            }
        end
        if #displayRows == 0 then
            displayRows[1] = {
                title = "No buyable quest items needed right now",
                sub = "Requires incomplete quest items with Auctionator pricing or craft/buy tags.",
                right = "",
            }
        end
    elseif tab == "ah" then
        local aNode = CR.UI.VendorAlertBar and CR.UI.VendorAlertBar._currentAHNode
        local aucName = (aNode and aNode.auctioneerName) or "Nearest Auctioneer"
        local distStr = (aNode and type(aNode.distanceYards) == "number" and aNode.distanceYards < math.huge)
            and string.format(" · %dy", math.floor(aNode.distanceYards + 0.5)) or ""
        if f.summaryTxt then
            f.summaryTxt:SetText(string.format("%s%s — %d AH item%s · +%s net over vendor",
                aucName, distStr, ahSummary.itemCount or 0, (ahSummary.itemCount or 0) == 1 and "" or "s",
                FormatCopper(ahSummary.totalGainCopper or 0)))
        end
        local ahActive = vr and vr.IsAHDetourActive and vr:IsAHDetourActive()
        if f.primaryBtn then f.primaryBtn:SetText(ahActive and "Cancel AH Route" or "Route to AH") end

        for _, entry in ipairs(ahSummary.items or {}) do
            displayRows[#displayRows + 1] = {
                icon = entry.icon,
                itemLink = entry.itemLink,
                title = string.format("%s x%d", tostring(entry.name or "Item"), entry.qty or 1),
                sub = string.format("Vendor: %s -> AH Net: %s", FormatCopper(entry.vendorTotal), FormatCopper(entry.netAH)),
                right = "|cff55ee88+" .. FormatCopper(entry.netGain) .. "|r",
            }
        end
        if #displayRows == 0 then
            displayRows[1] = {
                title = "No AH-profitable items found in bags",
                sub = "Requires Auctionator price history exceeding vendor value + AH cut.",
                right = "",
            }
        end
    else
        local vNode = CR.UI.VendorAlertBar and CR.UI.VendorAlertBar._currentNode
        local vName = (vNode and vNode.vendorName) or "Nearest Repair Vendor"
        local distStr = (vNode and type(vNode.distanceYards) == "number" and vNode.distanceYards < math.huge)
            and string.format(" · %dy", math.floor(vNode.distanceYards + 0.5)) or ""
        local freeStr = breakdown.freeBagSlots and string.format(" · %d free bags", breakdown.freeBagSlots) or ""
        local dur = breakdown.durability or { lowestPct = 100, damagedSlots = 0, items = {} }
        if f.summaryTxt then
            f.summaryTxt:SetText(string.format("%s%s — Gear %d%% (%d damaged)%s · Trash %s",
                vName, distStr, dur.lowestPct or 100, dur.damagedSlots or 0, freeStr, FormatCopper(breakdown.totalTrashCopper or 0)))
        end
        local vActive = vr and vr.IsDetourActive and vr:IsDetourActive()
        if f.primaryBtn then f.primaryBtn:SetText(vActive and "Cancel Vendor Route" or "Route to Vendor") end

        for _, slotInfo in ipairs(dur.items or {}) do
            local color = (slotInfo.pct <= 35) and "|cffff5544" or ((slotInfo.pct <= 75) and "|cffffcc33" or "|cffcccccc")
            displayRows[#displayRows + 1] = {
                title = string.format("|cffffb84d[Repair]|r %s", tostring(slotInfo.slotName)),
                sub = string.format("Durability: %d / %d", slotInfo.cur or 0, slotInfo.max or 0),
                right = color .. tostring(slotInfo.pct) .. "%|r",
            }
        end
        for _, tr in ipairs(breakdown.trashItems or {}) do
            displayRows[#displayRows + 1] = {
                icon = tr.icon,
                itemLink = tr.itemLink,
                title = string.format("|cff9d9d9d[Trash]|r %s x%d", tostring(tr.name or "Grey Item"), tr.count or 1),
                sub = string.format("Bag %d Slot %d (%s each)", tr.bag or 0, tr.slot or 0, FormatCopper(tr.unitPrice or 0)),
                right = FormatCopper(tr.totalPrice or 0),
            }
        end
        if #displayRows == 0 then
            displayRows[1] = {
                title = "Gear is 100% and bags have no grey trash",
                sub = "AH-protected items are kept safely in your bags.",
                right = "",
            }
        end
    end

    local maxPerPage = #f.rows
    local totalPages = math.max(1, math.ceil(#displayRows / maxPerPage))
    self._vendorPage = math.min(totalPages, math.max(1, self._vendorPage or 1))
    local startIdx = (self._vendorPage - 1) * maxPerPage + 1
    CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._vendorPage, totalPages)

    for i = 1, maxPerPage do
        local row = f.rows[i]
        local d = displayRows[startIdx + i - 1]
        if row and d then
            local hasIcon = d.icon ~= nil
            if hasIcon and row.icon and row.icon.SetTexture then
                row.icon:SetTexture(d.icon)
            end
            SetRowTextAnchor(row, hasIcon)
            row.titleTxt:SetText(d.title or "")
            row.subTxt:SetText(d.sub or "")
            row.rightTxt:SetText(d.right or "")
            row._itemLink = d.itemLink
            row._ahBuyItemName = d.ahBuyItemName
            row:Show()
        elseif row then
            row._itemLink = nil
            row._ahBuyItemName = nil
            row:Hide()
        end
    end
end

function InfoPopups:ShowVendorPopup(initialTab)
    self:HideAllExcept("vendor")
    if initialTab == "ah" or initialTab == "ah_buy" or initialTab == "vendor" then
        if self._vendorTab ~= initialTab then
            self._vendorPage = 1
        end
        self._vendorTab = initialTab
    end
    local f = self:EnsureVendorPopup()
    if not f then return false end
    self:RefreshVendorPopup()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleVendorPopup(initialTab)
    if self.vendorFrame and self.vendorFrame.IsShown and self.vendorFrame:IsShown()
        and (not initialTab or self._vendorTab == initialTab)
    then
        self.vendorFrame:Hide()
        return false
    end
    return self:ShowVendorPopup(initialTab)
end

-- ==========================================================================
-- 3. Route Details Dropdown (Step-by-Step Legs + 2nd Best + Quest Queue)
-- ==========================================================================

local LEG_KIND_LABELS = {
    walk = "Walk",
    taxi = "Flight",
    boat = "Boat",
    zeppelin = "Zeppelin",
    tram = "Tram",
    portal = "Portal",
    hearth = "Hearthstone",
    spell = "Teleport",
    item_teleport = "Item Teleport",
    lift = "Lift",
}

local function FormatLegDuration(sec)
    if type(sec) ~= "number" or sec < 0 or sec >= math.huge then return "--" end
    if sec < 1 then return "<1s" end
    local s = math.floor(sec + 0.5)
    if s < 60 then
        return string.format("%ds", s)
    elseif s < 3600 then
        return string.format("%dm %02ds", math.floor(s / 60), s % 60)
    else
        local h = math.floor(s / 3600)
        local m = math.floor((s % 3600) / 60)
        return string.format("%dh %02dm", h, m)
    end
end

local function FormatDeltaDuration(deltaSec)
    if type(deltaSec) ~= "number" or deltaSec ~= deltaSec then return "" end
    if math.abs(deltaSec) < 1 then return "+0s" end
    return (deltaSec >= 0 and "+" or "-") .. FormatLegDuration(math.abs(deltaSec))
end

local function FormatLegKindLabel(kind)
    return LEG_KIND_LABELS[kind] or (type(kind) == "string" and kind ~= "" and kind) or "Travel"
end

local function FormatLegDistanceYards(leg)
    if not leg or type(leg.from) ~= "table" or type(leg.to) ~= "table" then return nil end
    local fx, fy = leg.from.x, leg.from.y
    local tx, ty = leg.to.x, leg.to.y
    if type(fx) ~= "number" or type(fy) ~= "number" or type(tx) ~= "number" or type(ty) ~= "number" then
        return nil
    end
    local fi, ti = leg.from.instanceID, leg.to.instanceID
    if fi ~= nil and ti ~= nil and fi ~= ti then
        return nil
    end
    local dx, dy = tx - fx, ty - fy
    local d = math.floor(math.sqrt(dx * dx + dy * dy) + 0.5)
    if d <= 0 then return nil end
    return string.format("%dy", d)
end

local function PositionRouteDropdown(f)
    if not f or not f.ClearAllPoints or not f.SetPoint then return end
    local dock = CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.frame
    if dock and dock.IsShown and dock:IsShown() then
        local dockBottom = dock.GetBottom and dock:GetBottom()
        f:ClearAllPoints()
        if type(dockBottom) == "number" and dockBottom < 480 then
            f:SetPoint("TOPRIGHT", dock, "TOPLEFT", -6, 0)
        else
            f:SetPoint("TOPRIGHT", dock, "BOTTOMRIGHT", 0, -4)
        end
    end
end

local function ResolveRouteJourneys()
    local bestJourney = CR.activeJourney
    local activeLegIdx = CR.activeLegIdx or 1
    if (not bestJourney or bestJourney._altChecked ~= true)
        and CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.PlanJourney
        and CR.lastSnapshot and CR.lastSnapshot.pos
        and CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
    then
        local firstNode = CR.currentPlan.orderedNodes[1]
        local loc = firstNode and firstNode.locations and firstNode.locations[1]
        if loc then
            local ok, queried = pcall(
                CR.Navigation.TravelOracle.PlanJourney,
                CR.Navigation.TravelOracle,
                CR.lastSnapshot.pos,
                loc,
                CR.lastSnapshot,
                { dryRun = true }
            )
            if ok and type(queried) == "table" then
                if not bestJourney then
                    bestJourney = queried
                else
                    bestJourney.alternativeJourney = queried.alternativeJourney
                    bestJourney._altChecked = true
                end
            end
        end
    end
    local altJourney = bestJourney and bestJourney.alternativeJourney or nil
    return bestJourney, altJourney, activeLegIdx
end

local function SumJourneySeconds(journey)
    if not journey then return nil end
    if type(journey.seconds) == "number" and journey.seconds > 0 and journey.seconds < math.huge then
        return journey.seconds
    end
    local sum = 0
    local found = false
    for _, lg in ipairs(journey.legs or {}) do
        if lg and type(lg.seconds) == "number" and lg.seconds >= 0 and lg.seconds < math.huge then
            sum = sum + lg.seconds
            found = true
        end
    end
    return found and sum or nil
end

function InfoPopups:EnsureRouteOverview()
    if self.routeFrame or not _G.CreateFrame or not _G.UIParent then
        return self.routeFrame
    end
    local f = CreateShellFrame("ChronoRouteOverviewPopup", "ChronoRoute — Route Details", 440, 472)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -104, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    local altRouteBtn = _G.CreateFrame("Button", "ChronoRouteOverviewAltRouteBtn", f, "UIPanelButtonTemplate")
    altRouteBtn:SetSize(84, 20)
    altRouteBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -30)
    altRouteBtn:SetText("2nd Best")
    altRouteBtn:SetScript("OnClick", function(btn)
        if not btn._altJourney then return end
        InfoPopups._routeRank = (InfoPopups._routeRank == 2) and 1 or 2
        InfoPopups._routeViewMode = "legs"
        InfoPopups._routePage = 1
        InfoPopups:RefreshRouteOverview()
    end)
    altRouteBtn:SetScript("OnEnter", function(btn)
        if not _G.GameTooltip then return end
        _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
        local alt = btn._altJourney
        local best = btn._bestJourney
        if alt and best then
            local altSec = SumJourneySeconds(alt) or 0
            local bestSec = SumJourneySeconds(best) or 0
            local delta = alt.deltaSeconds or (altSec - bestSec)
            if InfoPopups._routeRank == 2 then
                _G.GameTooltip:SetText("Switch to Best Route (#1)", 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine(string.format("Fastest route: %s", FormatLegDuration(bestSec)), 1, 1, 1, true)
            else
                _G.GameTooltip:SetText("Compare 2nd Best Route (#2)", 0.45, 0.84, 1.0)
                _G.GameTooltip:AddLine(
                    string.format("Total: %s (%s vs Best)", FormatLegDuration(altSec), FormatDeltaDuration(delta)),
                    1, 1, 1, true
                )
            end
        else
            _G.GameTooltip:SetText("No 2nd Route Available", 0.75, 0.75, 0.75)
            _G.GameTooltip:AddLine("Only a single direct route exists for this destination.", 0.85, 0.85, 0.85, true)
        end
        _G.GameTooltip:Show()
    end)
    altRouteBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    f.altRouteBtn = altRouteBtn

    local legsTabBtn = _G.CreateFrame("Button", "ChronoRouteOverviewLegsTab", f, "UIPanelButtonTemplate")
    legsTabBtn:SetSize(116, 18)
    legsTabBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -54)
    legsTabBtn:SetText("Route Legs")
    legsTabBtn:SetScript("OnClick", function()
        InfoPopups._routeViewMode = "legs"
        InfoPopups._routePage = 1
        InfoPopups:RefreshRouteOverview()
    end)
    f.legsTabBtn = legsTabBtn

    local queueTabBtn = _G.CreateFrame("Button", "ChronoRouteOverviewQueueTab", f, "UIPanelButtonTemplate")
    queueTabBtn:SetSize(116, 18)
    queueTabBtn:SetPoint("LEFT", legsTabBtn, "RIGHT", 6, 0)
    queueTabBtn:SetText("Quest Queue")
    queueTabBtn:SetScript("OnClick", function()
        InfoPopups._routeViewMode = "queue"
        InfoPopups._routePage = 1
        InfoPopups:RefreshRouteOverview()
    end)
    f.queueTabBtn = queueTabBtn

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -78, 32, 34, true)
    CreateFooterPager(
        f,
        function()
            InfoPopups._routePage = math.max(1, (InfoPopups._routePage or 1) - 1)
            InfoPopups:RefreshRouteOverview()
        end,
        function()
            InfoPopups._routePage = (InfoPopups._routePage or 1) + 1
            InfoPopups:RefreshRouteOverview()
        end,
        "Best Overall (Auto)",
        function()
            if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
            InfoPopups._routePage = 1
            InfoPopups._skippedPage = 1
            InfoPopups:RefreshRouteOverview()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.routeFrame = f
    return f
end

function InfoPopups:RefreshRouteOverview()
    local f = self:EnsureRouteOverview()
    if not f then return end
    local plan = CR.currentPlan
    local snap = CR.lastSnapshot
    local nodes = (plan and plan.orderedNodes) or {}
    local graph = plan and plan.graph
    local td = CR.UI and CR.UI.TrackerDock

    local bestJourney, altJourney, activeLegIdx = ResolveRouteJourneys()
    local hasLegs = (bestJourney and type(bestJourney.legs) == "table" and #bestJourney.legs > 0) == true
    if self._routeRank == 2 and not altJourney then
        self._routeRank = 1
    end
    local viewMode = self._routeViewMode or "legs"
    if viewMode == "legs" and not hasLegs then
        viewMode = "queue"
    end

    local shownJourney = (self._routeRank == 2 and altJourney) or bestJourney
    local shownLegs = (shownJourney and type(shownJourney.legs) == "table" and shownJourney.legs) or {}

    if f.altRouteBtn then
        f.altRouteBtn._altJourney = altJourney
        f.altRouteBtn._bestJourney = bestJourney
        if altJourney then
            if f.altRouteBtn.SetEnabled then f.altRouteBtn:SetEnabled(true) end
            if f.altRouteBtn.Enable then f.altRouteBtn:Enable() end
            if f.altRouteBtn.SetAlpha then f.altRouteBtn:SetAlpha(1.0) end
            f.altRouteBtn:SetText((self._routeRank == 2) and "Best #1" or "2nd Best")
        else
            if f.altRouteBtn.SetEnabled then f.altRouteBtn:SetEnabled(false) end
            if f.altRouteBtn.Disable then f.altRouteBtn:Disable() end
            if f.altRouteBtn.SetAlpha then f.altRouteBtn:SetAlpha(0.55) end
            f.altRouteBtn:SetText("No 2nd")
        end
    end

    if f.legsTabBtn then
        f.legsTabBtn:SetText(string.format("Route Legs (%d)", #shownLegs))
        if f.legsTabBtn.SetAlpha then f.legsTabBtn:SetAlpha(viewMode == "legs" and 1.0 or 0.65) end
    end
    if f.queueTabBtn then
        f.queueTabBtn:SetText(string.format("Quest Queue (%d)", #nodes))
        if f.queueTabBtn.SetAlpha then f.queueTabBtn:SetAlpha(viewMode == "queue" and 1.0 or 0.65) end
    end

    if f.primaryBtn then
        if plan and plan.mode and plan.mode ~= "auto" then
            f.primaryBtn:Show()
        else
            f.primaryBtn:Hide()
        end
    end

    if viewMode == "legs" then
        local totalSec = SumJourneySeconds(shownJourney)
        local bestSec = SumJourneySeconds(bestJourney) or totalSec or 0
        if f.TitleText and f.TitleText.SetText then
            f.TitleText:SetText(self._routeRank == 2 and "ChronoRoute — 2nd Best Route" or "ChronoRoute — Route Details")
        end
        if f.summaryTxt then
            if self._routeRank == 2 and altJourney then
                local delta = altJourney.deltaSeconds or ((totalSec or 0) - bestSec)
                f.summaryTxt:SetText(string.format(
                    "|cff66d4ff2nd Best (#2)|r · Total: %s (%s) · %d leg%s",
                    FormatLegDuration(totalSec),
                    FormatDeltaDuration(delta),
                    #shownLegs,
                    #shownLegs == 1 and "" or "s"
                ))
            else
                f.summaryTxt:SetText(string.format(
                    "Best Route (#1) · Total: %s · %d leg%s",
                    FormatLegDuration(totalSec),
                    #shownLegs,
                    #shownLegs == 1 and "" or "s"
                ))
            end
        end

        local totalPages = math.max(1, math.ceil(#shownLegs / self.MAX_ROWS))
        self._routePage = math.min(totalPages, math.max(1, self._routePage or 1))
        local startIdx = (self._routePage - 1) * self.MAX_ROWS + 1
        CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._routePage, totalPages)

        local firstStepLine = nil
        if nodes[1] and td and td.FormatNodeLine then
            firstStepLine = td:FormatNodeLine(nodes[1], graph, snap, plan)
        end

        for i = 1, self.MAX_ROWS do
            local row = f.rows[i]
            local idx = startIdx + i - 1
            local leg = shownLegs[idx]
            if row and leg then
                SetRowTextAnchor(row, false, -68)
                local label = (type(leg.label) == "string" and leg.label ~= "") and leg.label or FormatLegKindLabel(leg.kind)
                if label == "Travel to destination" and firstStepLine and firstStepLine ~= "" then
                    label = firstStepLine
                end
                row.titleTxt:SetText(string.format("%d. %s", idx, label))

                local metaParts = {}
                if self._routeRank == 1 then
                    if idx == activeLegIdx then
                        metaParts[#metaParts + 1] = "|cff55ee66Current|r"
                    elseif idx < activeLegIdx then
                        metaParts[#metaParts + 1] = "|cff888888Done|r"
                    end
                end
                metaParts[#metaParts + 1] = FormatLegKindLabel(leg.kind)
                local fromZone = leg.from and FormatZoneName(leg.from.uiMapID) or nil
                local toZone = leg.to and FormatZoneName(leg.to.uiMapID) or nil
                if fromZone and toZone and fromZone ~= toZone then
                    metaParts[#metaParts + 1] = fromZone .. " → " .. toZone
                elseif toZone then
                    metaParts[#metaParts + 1] = toZone
                elseif fromZone then
                    metaParts[#metaParts + 1] = fromZone
                end
                local distStr = FormatLegDistanceYards(leg)
                if distStr then
                    metaParts[#metaParts + 1] = distStr
                end
                row.subTxt:SetText(table.concat(metaParts, " · "))

                if row.rightTxt then
                    row.rightTxt:SetText(FormatLegDuration(leg.seconds))
                    if row.rightTxt.SetTextColor then
                        if self._routeRank == 1 and idx == activeLegIdx then
                            row.rightTxt:SetTextColor(0.35, 0.95, 0.42)
                        elseif self._routeRank == 2 then
                            row.rightTxt:SetTextColor(0.55, 0.86, 1.0)
                        else
                            row.rightTxt:SetTextColor(1.0, 0.85, 0.30)
                        end
                    end
                end
                if row.actBtn then row.actBtn:Hide() end
                if row.skipBtn then row.skipBtn:Hide() end
                ApplyRowVisual(row, self._routeRank == 1 and idx == activeLegIdx)
                row:Show()
            elseif row then
                row:Hide()
            end
        end
        return
    end

    if f.TitleText and f.TitleText.SetText then
        f.TitleText:SetText("ChronoRoute — Full Route Overview")
    end
    local modeLabel = (td and td.FormatModeLabel and plan and td:FormatModeLabel(plan)) or "Auto"
    local skipped = CR.Config and CR.Config.GetSkippedSteps and CR.Config:GetSkippedSteps() or {}
    local zoneSet, zoneCount = {}, 0
    for _, n in ipairs(nodes) do
        local loc = n and n.locations and n.locations[1]
        if loc and type(loc.uiMapID) == "number" and not zoneSet[loc.uiMapID] then
            zoneSet[loc.uiMapID] = true
            zoneCount = zoneCount + 1
        end
    end
    if f.summaryTxt then
        f.summaryTxt:SetText(string.format("%s · %d steps · %d zone%s · %d skipped",
            modeLabel, #nodes, zoneCount, zoneCount == 1 and "" or "s", #skipped))
    end

    local totalPages = math.max(1, math.ceil(#nodes / self.MAX_ROWS))
    self._routePage = math.min(totalPages, math.max(1, self._routePage or 1))
    local startIdx = (self._routePage - 1) * self.MAX_ROWS + 1
    CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._routePage, totalPages)

    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
    local pinnedID = (curMode == "target" and CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID) or nil

    for i = 1, self.MAX_ROWS do
        local row = f.rows[i]
        local idx = startIdx + i - 1
        local node = nodes[idx]
        if row and node then
            SetRowTextAnchor(row, false)
            local line = (td and td.FormatNodeLine and td:FormatNodeLine(node, graph, snap, plan)) or tostring(node.id)
            local loc = node.locations and node.locations[1]
            local zName = loc and FormatZoneName(loc.uiMapID)
            row.titleTxt:SetText(string.format("%d. %s", idx, line))
            row.subTxt:SetText(zName or "")
            local showAct, showSkip = false, false
            if row.actBtn and row.skipBtn then
                local qID = node.questID
                local isQuestStep = type(qID) == "number" and qID > 0 and (node.kind == "pickup" or node.kind == "objective" or node.kind == "turnin")
                row.actBtn._popupMode = "route"
                row.actBtn._questID = qID
                if isQuestStep then
                    row.actBtn:SetText((pinnedID == qID) and "Auto" or "Route")
                    row.actBtn:Show()
                    showAct = true
                else
                    row.actBtn:Hide()
                end
                local isSkippable = node.id and node.kind ~= "dead_release" and node.kind ~= "corpse_run" and node.kind ~= "spirit_healer"
                row.skipBtn._popupMode = "route"
                row.skipBtn._idx = idx
                row.skipBtn._node = node
                row.skipBtn._line = line
                if isSkippable then
                    row.skipBtn:Show()
                    showSkip = true
                else
                    row.skipBtn:Hide()
                end
            end
            if row.rightTxt then
                if idx == 1 and bestJourney and not showAct and not showSkip then
                    row.rightTxt:SetText(FormatLegDuration(SumJourneySeconds(bestJourney)))
                    if row.rightTxt.SetTextColor then row.rightTxt:SetTextColor(1.0, 0.85, 0.30) end
                else
                    row.rightTxt:SetText("")
                end
            end
            ApplyRowVisual(row, idx == 1)
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowRouteOverview()
    self:HideAllExcept("route")
    local f = self:EnsureRouteOverview()
    if not f then return false end
    self._routeRank = 1
    self._routePage = 1
    self._routeViewMode = "legs"
    PositionRouteDropdown(f)
    self:RefreshRouteOverview()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleRouteOverview()
    if self.routeFrame and self.routeFrame.IsShown and self.routeFrame:IsShown() then
        self.routeFrame:Hide()
        return false
    end
    return self:ShowRouteOverview()
end

-- ==========================================================================
-- 4. Skipped Quests & Steps Popup
-- ==========================================================================

function InfoPopups:EnsureSkippedPopup()
    if self.skippedFrame or not _G.CreateFrame or not _G.UIParent then
        return self.skippedFrame
    end
    local f = CreateShellFrame("ChronoRouteSkippedPopup", "ChronoRoute — Skipped Quests & Steps", 440, 444)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)
    for _, row in ipairs(f.rows) do
        if row.skipBtn and row.skipBtn.Hide then row.skipBtn:Hide() end
        if row.actBtn then
            if row.actBtn.SetSize then row.actBtn:SetSize(60, 18) end
            if row.actBtn.ClearAllPoints then row.actBtn:ClearAllPoints() end
            if row.actBtn.SetPoint then row.actBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0) end
            if row.actBtn.SetText then row.actBtn:SetText("Unskip") end
        end
    end

    CreateFooterPager(
        f,
        function()
            InfoPopups._skippedPage = math.max(1, (InfoPopups._skippedPage or 1) - 1)
            InfoPopups:RefreshSkippedPopup()
        end,
        function()
            InfoPopups._skippedPage = (InfoPopups._skippedPage or 1) + 1
            InfoPopups:RefreshSkippedPopup()
        end,
        "Unskip All",
        function()
            if CR.ClearSkippedSteps then CR:ClearSkippedSteps() end
            InfoPopups._skippedPage = 1
            InfoPopups:RefreshSkippedPopup()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.skippedFrame = f
    return f
end

function InfoPopups:RefreshSkippedPopup()
    local f = self:EnsureSkippedPopup()
    if not f then return end
    local list = (CR.Config and CR.Config.GetSkippedSteps and CR.Config:GetSkippedSteps()) or {}
    local count = #list
    if f.summaryTxt then
        if count > 0 then
            f.summaryTxt:SetText(string.format(
                "%d skipped %s — click Unskip to restore individually or Unskip All below.",
                count, count == 1 and "item" or "items"
            ))
        else
            f.summaryTxt:SetText("No skipped quests or steps.")
        end
    end
    if f.primaryBtn then
        if count > 0 then
            f.primaryBtn:Show()
        else
            f.primaryBtn:Hide()
        end
    end

    local totalPages = math.max(1, math.ceil(count / self.MAX_ROWS))
    self._skippedPage = math.min(totalPages, math.max(1, self._skippedPage or 1))
    local startIdx = (self._skippedPage - 1) * self.MAX_ROWS + 1
    CR.UI.Shared.UpdatePagerButtons(f.pageTxt, f.prevPageBtn, f.nextPageBtn, self._skippedPage, totalPages)

    local questAPI = CR.Compat and CR.Compat.QuestAPI
    for i = 1, self.MAX_ROWS do
        local row = f.rows[i]
        -- Display newest-first while storing the real 1-based list index on _skipIndex
        local entryIdx = count - (startIdx + i - 2)
        local entry = (entryIdx >= 1 and entryIdx <= count) and list[entryIdx] or nil
        if row and entry then
            SetRowTextAnchor(row, false)
            local label = entry.label
            if (not label or label == "") and entry.questID and questAPI and questAPI.GetQuestTitle then
                label = questAPI:GetQuestTitle(entry.questID)
            end
            if not label or label == "" then
                label = entry.nodeId or (entry.questID and ("Quest " .. tostring(entry.questID))) or "Skipped step"
            end
            local meta
            if entry.kind == "quest" and entry.questID then
                meta = "Skipped quest pickup · Quest #" .. tostring(entry.questID)
            elseif entry.questID then
                meta = "Skipped quest step · Quest #" .. tostring(entry.questID)
            else
                meta = "Skipped route step"
            end
            row.titleTxt:SetText(tostring(label))
            row.subTxt:SetText(meta)
            if row.rightTxt then row.rightTxt:SetText("") end
            ApplyRowVisual(row, false)
            if row.skipBtn then row.skipBtn:Hide() end
            if row.actBtn then
                row.actBtn._popupMode = "skipped"
                row.actBtn._skipIndex = entryIdx
                row.actBtn:SetText("Unskip")
                row.actBtn:Show()
            end
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowSkippedPopup()
    self:HideAllExcept("skipped")
    local f = self:EnsureSkippedPopup()
    if not f then return false end
    self:RefreshSkippedPopup()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleSkippedPopup()
    if self.skippedFrame and self.skippedFrame.IsShown and self.skippedFrame:IsShown() then
        self.skippedFrame:Hide()
        return false
    end
    return self:ShowSkippedPopup()
end

-- ==========================================================================
-- 5. Recommended Professions Popup
-- ==========================================================================

function InfoPopups:EnsureProfessionPopup()
    if self.professionFrame or not _G.CreateFrame or not _G.UIParent then
        return self.professionFrame
    end
    local f = CreateShellFrame("ChronoRouteProfessionPopup", "ChronoRoute — Recommended Professions", 440, 444)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)
    for _, row in ipairs(f.rows) do
        if row.skipBtn and row.skipBtn.Hide then row.skipBtn:Hide() end
        if row.actBtn then
            if row.actBtn.SetSize then row.actBtn:SetSize(74, 18) end
            if row.actBtn.ClearAllPoints then row.actBtn:ClearAllPoints() end
            if row.actBtn.SetPoint then row.actBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0) end
            if row.actBtn.SetText then row.actBtn:SetText("Track") end
        end
    end

    CreateFooterPager(
        f,
        function()
            InfoPopups._profPage = math.max(1, (InfoPopups._profPage or 1) - 1)
            InfoPopups:RefreshProfessionPopup()
        end,
        function()
            InfoPopups._profPage = (InfoPopups._profPage or 1) + 1
            InfoPopups:RefreshProfessionPopup()
        end,
        "Toggle Auto",
        function()
            if CR.UI and CR.UI.ProfessionRecommendBar and CR.UI.ProfessionRecommendBar.ToggleInterleave then
                CR.UI.ProfessionRecommendBar:ToggleInterleave()
            end
            InfoPopups:RefreshProfessionPopup()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.professionFrame = f
    return f
end

function InfoPopups:RefreshProfessionPopup(recsOverride)
    local f = self.professionFrame
    if not f then return end
    local list = recsOverride or self._profList
        or (CR.UI.ProfessionRecommendBar and CR.UI.ProfessionRecommendBar:GetRecommendations(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph))
        or {}
    self._profList = list
    local active = (CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions") == true)
    if f.summaryTxt then
        f.summaryTxt:SetText(string.format("%d eligible profession quest%s · Auto interleave: %s",
            #list, (#list == 1 and "" or "s"), active and "ON" or "OFF"))
    end
    local perPage = self.MAX_ROWS
    local totalPages = math.max(1, math.ceil(#list / perPage))
    local page = math.min(totalPages, math.max(1, self._profPage or 1))
    self._profPage = page
    local S = CR.UI.Shared
    if S and S.UpdatePagerButtons then
        S.UpdatePagerButtons(f.pageTxt, f.prevBtn, f.nextBtn, page, totalPages)
    end
    local startIdx = (page - 1) * perPage + 1
    for i = 1, perPage do
        local row = f.rows and f.rows[i]
        local entry = list[startIdx + i - 1]
        if row and entry then
            row.titleTxt:SetText(string.format("[%s] %s", entry.profName or "Prof", entry.name or ("Quest " .. tostring(entry.questID))))
            local locPart = entry.mapName or (entry.sameContinent == false and "Other continent") or "Unknown zone"
            if entry.distanceYards and entry.distanceYards > 0 then
                locPart = string.format("%s · %dy", locPart, math.floor(entry.distanceYards + 0.5))
            end
            row.subTxt:SetText(string.format("%s · %s", tostring(entry.tier or "recommended"), locPart))
            if row.rightTxt then row.rightTxt:SetText("") end
            ApplyRowVisual(row, entry.isActive == true)
            if row.actBtn then
                row.actBtn:SetText("Focus")
                row.actBtn:SetScript("OnClick", function()
                    if CR.SelectManualTargetQuest then
                        CR:SelectManualTargetQuest(entry.questID)
                    elseif CR.Config and CR.Config.SetTargetQuests then
                        CR.Config:SetTargetQuests({ entry.questID })
                        CR.Config:Set("mode", "target")
                        if CR.EventBus and CR.EventBus.MarkDirty then CR.EventBus:MarkDirty("prof_popup_focus", true) end
                    end
                    f:Hide()
                end)
                row.actBtn:Show()
            end
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowProfessionPopup(recs)
    self:HideAllExcept("profession")
    local f = self:EnsureProfessionPopup()
    if not f then return false end
    self._profPage = 1
    self:RefreshProfessionPopup(recs)
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleProfessionPopup(recs)
    if self.professionFrame and self.professionFrame.IsShown and self.professionFrame:IsShown() then
        self.professionFrame:Hide()
        return false
    end
    return self:ShowProfessionPopup(recs)
end

-- ==========================================================================
-- 6. Class Quests Popup
-- ==========================================================================

function InfoPopups:EnsureClassQuestPopup()
    if self.classQuestFrame or not _G.CreateFrame or not _G.UIParent then
        return self.classQuestFrame
    end
    local f = CreateShellFrame("ChronoRouteClassQuestPopup", "ChronoRoute — Class Quests", 440, 444)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)
    for _, row in ipairs(f.rows) do
        if row.skipBtn and row.skipBtn.Hide then row.skipBtn:Hide() end
        if row.actBtn then
            if row.actBtn.SetSize then row.actBtn:SetSize(74, 18) end
            if row.actBtn.ClearAllPoints then row.actBtn:ClearAllPoints() end
            if row.actBtn.SetPoint then row.actBtn:SetPoint("RIGHT", row, "RIGHT", -8, 0) end
            if row.actBtn.SetText then row.actBtn:SetText("Focus") end
        end
    end

    CreateFooterPager(
        f,
        function()
            InfoPopups._cqPage = math.max(1, (InfoPopups._cqPage or 1) - 1)
            InfoPopups:RefreshClassQuestPopup()
        end,
        function()
            InfoPopups._cqPage = (InfoPopups._cqPage or 1) + 1
            InfoPopups:RefreshClassQuestPopup()
        end,
        "Cycle Mode",
        function()
            if CR.UI and CR.UI.ClassQuestBar and CR.UI.ClassQuestBar.CycleMode then
                CR.UI.ClassQuestBar:CycleMode(CR.UI.ClassQuestBar._currentRec)
            end
            InfoPopups:RefreshClassQuestPopup()
        end,
        function() f:Hide() end
    )
    f:Hide()
    self.classQuestFrame = f
    return f
end

function InfoPopups:RefreshClassQuestPopup(listOverride)
    local f = self.classQuestFrame
    if not f then return end
    local list = listOverride or self._cqList
        or (CR.UI.ClassQuestBar and CR.UI.ClassQuestBar:GetAvailableList(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph))
        or {}
    self._cqList = list
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    local mode = (cqp and cqp.GetRouteMode and cqp:GetRouteMode()) or "interleave"
    if f.summaryTxt then
        f.summaryTxt:SetText(string.format("%d available class quest%s · Mode: %s",
            #list, (#list == 1 and "" or "s"), mode:upper()))
    end
    local perPage = self.MAX_ROWS
    local totalPages = math.max(1, math.ceil(#list / perPage))
    local page = math.min(totalPages, math.max(1, self._cqPage or 1))
    self._cqPage = page
    local S = CR.UI.Shared
    if S and S.UpdatePagerButtons then
        S.UpdatePagerButtons(f.pageTxt, f.prevBtn, f.nextBtn, page, totalPages)
    end
    local startIdx = (page - 1) * perPage + 1
    for i = 1, perPage do
        local row = f.rows and f.rows[i]
        local entry = list[startIdx + i - 1]
        if row and entry then
            row.titleTxt:SetText(tostring(entry.name or ("Quest " .. tostring(entry.questID))))
            local locPart = entry.mapName or (entry.sameContinent == false and "Other continent") or "Unknown zone"
            if entry.distanceYards and entry.distanceYards > 0 then
                locPart = string.format("%s · %dy", locPart, math.floor(entry.distanceYards + 0.5))
            end
            row.subTxt:SetText(string.format("%s · %s", entry.isActive and "In log" or tostring(entry.tier or "available"), locPart))
            if row.rightTxt then row.rightTxt:SetText("") end
            ApplyRowVisual(row, entry.isActive == true)
            if row.actBtn then
                row.actBtn:SetText("Focus")
                row.actBtn:SetScript("OnClick", function()
                    if CR.UI and CR.UI.ClassQuestBar and CR.UI.ClassQuestBar.ApplyMode then
                        CR.UI.ClassQuestBar:ApplyMode("focus", entry.questID)
                    end
                    f:Hide()
                end)
                row.actBtn:Show()
            end
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowClassQuestPopup(list)
    self:HideAllExcept("class_quest")
    local f = self:EnsureClassQuestPopup()
    if not f then return false end
    self._cqPage = 1
    self:RefreshClassQuestPopup(list)
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleClassQuestPopup(list)
    if self.classQuestFrame and self.classQuestFrame.IsShown and self.classQuestFrame:IsShown() then
        self.classQuestFrame:Hide()
        return false
    end
    return self:ShowClassQuestPopup(list)
end

-- ==========================================================================
-- 7. Performance Log Popup (Scrollable, Copyable)
-- ==========================================================================

function InfoPopups:EnsurePerfLogPopup()
    if self.perfLogFrame or not _G.CreateFrame or not _G.UIParent then
        return self.perfLogFrame
    end
    local f = CreateShellFrame("ChronoRoutePerfLogPopup", "ChronoRoute — Performance Log", 560, 440)
    if not f then return nil end

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    if hint.SetJustifyH then hint:SetJustifyH("LEFT") end
    hint:SetText("Click Highlight All, then press Ctrl+C to copy. Session stats reset on /reload.")
    f.hint = hint

    local scroll = _G.CreateFrame("ScrollFrame", "ChronoRoutePerfLogScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -56)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -34, 48)
    f.scroll = scroll

    local editBox = _G.CreateFrame("EditBox", "ChronoRoutePerfLogEditBox", scroll)
    if editBox.SetMultiLine then editBox:SetMultiLine(true) end
    if editBox.SetAutoFocus then editBox:SetAutoFocus(false) end
    if editBox.SetFontObject then editBox:SetFontObject("ChatFontSmall") end
    if editBox.SetWidth then editBox:SetWidth(500) end
    if editBox.SetHeight then editBox:SetHeight(320) end
    if editBox.SetTextInsets then editBox:SetTextInsets(4, 4, 4, 4) end
    if editBox.SetScript then
        editBox:SetScript("OnEscapePressed", function(selfBox)
            if selfBox.ClearFocus then selfBox:ClearFocus() end
        end)
        editBox:SetScript("OnTextChanged", function(selfBox, isUserInput)
            if isUserInput and not selfBox._updatingText and selfBox._logText ~= nil then
                selfBox._updatingText = true
                selfBox:SetText(selfBox._logText)
                selfBox._updatingText = nil
            end
            if scroll.UpdateScrollChildRect then
                scroll:UpdateScrollChildRect()
            end
        end)
    end
    if scroll.SetScrollChild then
        scroll:SetScrollChild(editBox)
    end
    f.editBox = editBox

    local highlightBtn = _G.CreateFrame("Button", "ChronoRoutePerfLogHighlightBtn", f, "UIPanelButtonTemplate")
    highlightBtn:SetSize(112, 24)
    highlightBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
    highlightBtn:SetText("Highlight All")
    highlightBtn:SetScript("OnClick", function()
        if f.editBox then
            if f.editBox.SetFocus then f.editBox:SetFocus() end
            if f.editBox.HighlightText then f.editBox:HighlightText(0) end
        end
    end)
    f.highlightBtn = highlightBtn

    local refreshBtn = _G.CreateFrame("Button", "ChronoRoutePerfLogRefreshBtn", f, "UIPanelButtonTemplate")
    refreshBtn:SetSize(88, 24)
    refreshBtn:SetPoint("LEFT", highlightBtn, "RIGHT", 8, 0)
    refreshBtn:SetText("Refresh")
    refreshBtn:SetScript("OnClick", function()
        InfoPopups:RefreshPerfLogPopup()
    end)
    f.refreshBtn = refreshBtn

    local resetBtn = _G.CreateFrame("Button", "ChronoRoutePerfLogResetBtn", f, "UIPanelButtonTemplate")
    resetBtn:SetSize(102, 24)
    resetBtn:SetPoint("LEFT", refreshBtn, "RIGHT", 8, 0)
    resetBtn:SetText("Reset Stats")
    resetBtn:SetScript("OnClick", function()
        if CR.Profiler and CR.Profiler.Reset then
            CR.Profiler:Reset()
        end
        InfoPopups:RefreshPerfLogPopup()
    end)
    f.resetBtn = resetBtn

    local closeBtn = _G.CreateFrame("Button", "ChronoRoutePerfLogCloseBtn", f, "UIPanelButtonTemplate")
    closeBtn:SetSize(80, 24)
    closeBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 14)
    closeBtn:SetText("Close")
    closeBtn:SetScript("OnClick", function()
        if f.Hide then f:Hide() end
    end)
    f.closeBtn = closeBtn

    self.perfLogFrame = f
    return f
end

function InfoPopups:RefreshPerfLogPopup()
    local f = self.perfLogFrame or self:EnsurePerfLogPopup()
    if not f or not f.editBox then return end
    local text = (CR.Profiler and CR.Profiler.BuildLogText) and CR.Profiler:BuildLogText(true) or "Profiler unavailable."
    f.editBox._logText = text
    f.editBox._updatingText = true
    if f.editBox.SetText then
        f.editBox:SetText(text)
    end
    f.editBox._updatingText = nil
    local lineCount = 1
    for _ in string.gmatch(text, "\n") do lineCount = lineCount + 1 end
    if f.editBox.SetHeight then
        f.editBox:SetHeight(math.max(320, lineCount * 14 + 24))
    end
    if f.scroll and f.scroll.SetVerticalScroll then
        f.scroll:SetVerticalScroll(0)
    end
    if f.editBox.SetCursorPosition then
        f.editBox:SetCursorPosition(0)
    end
end

function InfoPopups:ShowPerfLogPopup()
    self:HideAllExcept("perf_log")
    local f = self:EnsurePerfLogPopup()
    if not f then return false end
    self:RefreshPerfLogPopup()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:TogglePerfLogPopup()
    if self.perfLogFrame and self.perfLogFrame.IsShown and self.perfLogFrame:IsShown() then
        self.perfLogFrame:Hide()
        return false
    end
    return self:ShowPerfLogPopup()
end
