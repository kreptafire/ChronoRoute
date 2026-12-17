-- Unified interactive detail popups for ChronoRoute:
--   1. Dungeon Prep Status Popup (quest-by-quest breakdown + Route/Skip/Restore)
--   2. Repair & Auction House Details Popup (damaged gear, grey trash & Auctionator AH items)
--   3. Full Route Overview Popup (complete ordered step list with per-step Route/Skip)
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

local function RegisterSpecialFrame(name)
    if type(_G.UISpecialFrames) ~= "table" or type(name) ~= "string" then return end
    for _, existing in ipairs(_G.UISpecialFrames) do
        if existing == name then return end
    end
    table.insert(_G.UISpecialFrames, name)
end

local function CreateShellFrame(frameName, titleText, width, height)
    if not _G.CreateFrame or not _G.UIParent then return nil end
    local ok, f = pcall(_G.CreateFrame, "Frame", frameName, _G.UIParent, "BasicFrameTemplateWithInset")
    if ok and f then
        if f.SetSize then f:SetSize(width, height) end
        if f.TitleText and f.TitleText.SetText then
            f.TitleText:SetText(titleText)
        end
    else
        f = _G.CreateFrame("Frame", frameName, _G.UIParent, "BackdropTemplate")
        if not f then return nil end
        if f.SetSize then f:SetSize(width, height) end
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
        title:SetText(titleText)
        f.TitleText = title
        local closeBtn = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
        f.CloseButton = closeBtn
    end
    if f.SetPoint then f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 20) end
    if f.SetFrameStrata then f:SetFrameStrata("DIALOG") end
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
    if f.SetMovable then f:SetMovable(true) end
    if f.EnableMouse then f:EnableMouse(true) end
    if f.RegisterForDrag then f:RegisterForDrag("LeftButton") end
    if f.SetScript then
        f:SetScript("OnDragStart", function(selfFrame) selfFrame:StartMoving() end)
        f:SetScript("OnDragStop", function(selfFrame) selfFrame:StopMovingOrSizing() end)
    end
    RegisterSpecialFrame(frameName)
    return f
end

local function ApplyRowVisual(row, highlighted)
    if not row then return end
    if row.bg then
        if highlighted then
            if row.bg.SetColorTexture then row.bg:SetColorTexture(0.24, 0.19, 0.04, 0.90) end
        else
            if row.bg.SetColorTexture then row.bg:SetColorTexture(0.08, 0.08, 0.10, 0.82) end
        end
    end
    local edgeC = highlighted and { 1.0, 0.84, 0.22, 0.90 } or { 0.38, 0.34, 0.20, 0.45 }
    if row.borderTop and row.borderTop.SetColorTexture then
        row.borderTop:SetColorTexture(edgeC[1], edgeC[2], edgeC[3], edgeC[4])
    end
    if row.borderBot and row.borderBot.SetColorTexture then
        row.borderBot:SetColorTexture(edgeC[1], edgeC[2], edgeC[3], edgeC[4])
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
            row.skipBtn = skipBtn

            local actBtn = _G.CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            actBtn:SetSize(56, 18)
            actBtn:SetPoint("RIGHT", skipBtn, "LEFT", -4, 0)
            actBtn:SetText("Route")
            row.actBtn = actBtn
        end

        ApplyRowVisual(row, false)
        row:Hide()
        rows[i] = row
    end
    return rows
end

local function SetRowTextAnchor(row, hasIcon)
    if not row or not row.titleTxt or not row.titleTxt.ClearAllPoints then return end
    row.titleTxt:ClearAllPoints()
    if hasIcon and row.icon then
        row.icon:Show()
        row.titleTxt:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 4)
    else
        if row.icon then row.icon:Hide() end
        row.titleTxt:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -4)
    end
    local rightOff = row.actBtn and -94 or -92
    row.titleTxt:SetPoint("RIGHT", row, "RIGHT", rightOff, 0)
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
    local f = CreateShellFrame("ChronoRouteDungeonInfoPopup", "ChronoRoute — Dungeon Prep Status", 440, 444)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)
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
    active    = "|cff66ee99[Active]|r",
    missing   = "|cffffd200[Missing]|r",
    skipped   = "|cff999999[Skipped]|r",
    completed = "|cff55aaee[Done]|r",
}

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
        if f.TitleText and f.TitleText.SetText then f.TitleText:SetText("ChronoRoute — Dungeon Prep Status") end
        if f.summaryTxt and f.summaryTxt.SetText then f.summaryTxt:SetText("No dungeon data available.") end
        for i = 1, self.MAX_ROWS do if f.rows[i] then f.rows[i]:Hide() end end
        return
    end

    self._dungeonName = breakdown.name
    if f.TitleText and f.TitleText.SetText then
        f.TitleText:SetText(string.format("Dungeon Prep — %s (%d-%d)", breakdown.name, breakdown.minLevel, breakdown.maxLevel))
    end
    local zoneStr = breakdown.zoneName and (breakdown.zoneName .. " · ") or ""
    local skipStr = (breakdown.skippedCount > 0) and string.format(" · Skipped: %d", breakdown.skippedCount) or ""
    if f.summaryTxt and f.summaryTxt.SetText then
        f.summaryTxt:SetText(string.format(
            "%sActive: %d · Missing: %d · Done: %d%s",
            zoneStr, breakdown.activeCount, breakdown.missingCount, breakdown.completedCount, skipStr
        ))
    end

    local curMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
    local selID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
    local isActive = (curMode == "dungeon_prep" and selID == breakdown.id)
    if f.primaryBtn and f.primaryBtn.SetText then
        f.primaryBtn:SetText(isActive and "Return to Auto" or "Start Prep Route")
    end

    local items = breakdown.items or {}
    local totalPages = math.max(1, math.ceil(#items / self.MAX_ROWS))
    self._dungeonPage = math.min(totalPages, math.max(1, self._dungeonPage or 1))
    local startIdx = (self._dungeonPage - 1) * self.MAX_ROWS + 1

    if f.pageTxt and f.pageTxt.SetText then
        f.pageTxt:SetText(string.format("%d/%d", self._dungeonPage, totalPages))
    end
    if f.prevPageBtn then
        if self._dungeonPage > 1 and f.prevPageBtn.Enable then f.prevPageBtn:Enable()
        elseif f.prevPageBtn.Disable then f.prevPageBtn:Disable() end
    end
    if f.nextPageBtn then
        if self._dungeonPage < totalPages and f.nextPageBtn.Enable then f.nextPageBtn:Enable()
        elseif f.nextPageBtn.Disable then f.nextPageBtn:Disable() end
    end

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
            ApplyRowVisual(row, pinnedID == item.questID)

            if row.actBtn and row.skipBtn then
                if item.status == "active" or item.status == "missing" then
                    row.actBtn:SetText((pinnedID == item.questID) and "Auto" or "Route")
                    row.actBtn:SetScript("OnClick", function()
                        if CR.Config and CR.Config:Get("mode") == "target" and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID == item.questID then
                            if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
                        elseif CR.SelectManualTargetQuest then
                            CR:SelectManualTargetQuest(item.questID)
                        end
                        InfoPopups:RefreshDungeonPopup()
                    end)
                    row.actBtn:Show()

                    row.skipBtn:SetScript("OnClick", function()
                        if CR.Config and CR.Config.AddSkippedStep then
                            local nid = (item.status == "missing") and ("pickup:" .. tostring(item.questID)) or ("turnin:" .. tostring(item.questID))
                            CR.Config:AddSkippedStep(nid, item.questID, item.name)
                        end
                        if CR.EventBus and CR.EventBus.MarkDirty then
                            CR.EventBus:MarkDirty("ui_dungeon_skip", true)
                        end
                        InfoPopups:RefreshDungeonPopup()
                    end)
                    row.skipBtn:Show()
                elseif item.status == "skipped" then
                    row.actBtn:SetText("Restore")
                    row.actBtn:SetScript("OnClick", function()
                        if CR.Config and CR.Config.RemoveSkippedForQuest then
                            CR.Config:RemoveSkippedForQuest(item.questID)
                        end
                        if CR.EventBus and CR.EventBus.MarkDirty then
                            CR.EventBus:MarkDirty("ui_dungeon_restore", true)
                        end
                        InfoPopups:RefreshDungeonPopup()
                    end)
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
    local dID = (type(recOrID) == "table" and recOrID.id) or (type(recOrID) == "number" and recOrID) or nil
    if not dID then return false end
    self:HideAllExcept("dungeon")
    if self._dungeonID ~= dID then
        self._dungeonPage = 1
    end
    self._dungeonID = dID
    self._dungeonName = (type(recOrID) == "table" and recOrID.name) or self._dungeonName
    local f = self:EnsureDungeonPopup()
    if not f then return false end
    self:RefreshDungeonPopup()
    if f.Show then f:Show() end
    return true
end

function InfoPopups:ToggleDungeonPopup(recOrID)
    local dID = (type(recOrID) == "table" and recOrID.id) or (type(recOrID) == "number" and recOrID) or self._dungeonID
    if self.dungeonFrame and self.dungeonFrame.IsShown and self.dungeonFrame:IsShown() and self._dungeonID == dID then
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
    vendorTabBtn:SetSize(140, 20)
    vendorTabBtn:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32)
    vendorTabBtn:SetText("Repair & Trash")
    vendorTabBtn:SetScript("OnClick", function()
        InfoPopups._vendorTab = "vendor"
        InfoPopups._vendorPage = 1
        InfoPopups:RefreshVendorPopup()
    end)
    f.vendorTabBtn = vendorTabBtn

    local ahTabBtn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    ahTabBtn:SetSize(140, 20)
    ahTabBtn:SetPoint("LEFT", vendorTabBtn, "RIGHT", 6, 0)
    ahTabBtn:SetText("Auction House")
    ahTabBtn:SetScript("OnClick", function()
        InfoPopups._vendorTab = "ah"
        InfoPopups._vendorPage = 1
        InfoPopups:RefreshVendorPopup()
    end)
    f.ahTabBtn = ahTabBtn

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -58)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -58)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, 9, -78, 32, 34, false)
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
            if InfoPopups._vendorTab == "ah" then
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
    local breakdown = (vr and vr.GetTrashAndDurabilityBreakdown and vr:GetTrashAndDurabilityBreakdown())
        or { trashItems = {}, trashStacks = 0, totalTrashCopper = 0, durability = { lowestPct = 100, damagedSlots = 0, items = {} } }

    local tab = (self._vendorTab == "ah") and "ah" or "vendor"
    self._vendorTab = tab

    if f.vendorTabBtn then
        f.vendorTabBtn:SetText(string.format("Repair & Trash (%d)", (breakdown.trashStacks or 0) + ((breakdown.durability and breakdown.durability.damagedSlots) or 0)))
        if f.vendorTabBtn.SetAlpha then f.vendorTabBtn:SetAlpha(tab == "vendor" and 1.0 or 0.68) end
    end
    if f.ahTabBtn then
        f.ahTabBtn:SetText(string.format("Auction House (%d)", ahSummary.itemCount or 0))
        if f.ahTabBtn.SetAlpha then f.ahTabBtn:SetAlpha(tab == "ah" and 1.0 or 0.68) end
    end

    local displayRows = {}
    if tab == "ah" then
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
    if f.pageTxt then f.pageTxt:SetText(string.format("%d/%d", self._vendorPage, totalPages)) end
    if f.prevPageBtn then
        if self._vendorPage > 1 and f.prevPageBtn.Enable then f.prevPageBtn:Enable()
        elseif f.prevPageBtn.Disable then f.prevPageBtn:Disable() end
    end
    if f.nextPageBtn then
        if self._vendorPage < totalPages and f.nextPageBtn.Enable then f.nextPageBtn:Enable()
        elseif f.nextPageBtn.Disable then f.nextPageBtn:Disable() end
    end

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
            row:SetScript("OnEnter", function(selfBtn)
                if d.itemLink and _G.GameTooltip and _G.GameTooltip.SetOwner and _G.GameTooltip.SetHyperlink then
                    _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                    pcall(_G.GameTooltip.SetHyperlink, _G.GameTooltip, d.itemLink)
                    _G.GameTooltip:Show()
                end
            end)
            row:SetScript("OnLeave", function()
                if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end
            end)
            row:Show()
        elseif row then
            row:Hide()
        end
    end
end

function InfoPopups:ShowVendorPopup(initialTab)
    self:HideAllExcept("vendor")
    if initialTab == "ah" or initialTab == "vendor" then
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
-- 3. Full Route Overview Popup
-- ==========================================================================

function InfoPopups:EnsureRouteOverview()
    if self.routeFrame or not _G.CreateFrame or not _G.UIParent then
        return self.routeFrame
    end
    local f = CreateShellFrame("ChronoRouteOverviewPopup", "ChronoRoute — Full Route Overview", 440, 444)
    if not f then return nil end

    local summaryTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    summaryTxt:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -34)
    summaryTxt:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -34)
    summaryTxt:SetJustifyH("LEFT")
    summaryTxt:SetTextColor(0.95, 0.85, 0.35)
    f.summaryTxt = summaryTxt

    f.rows = CreatePooledRows(f, self.MAX_ROWS, -56, 32, 34, true)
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

    if f.primaryBtn then
        if plan and plan.mode and plan.mode ~= "auto" then
            f.primaryBtn:Show()
        else
            f.primaryBtn:Hide()
        end
    end

    local totalPages = math.max(1, math.ceil(#nodes / self.MAX_ROWS))
    self._routePage = math.min(totalPages, math.max(1, self._routePage or 1))
    local startIdx = (self._routePage - 1) * self.MAX_ROWS + 1
    if f.pageTxt then f.pageTxt:SetText(string.format("%d/%d", self._routePage, totalPages)) end
    if f.prevPageBtn then
        if self._routePage > 1 and f.prevPageBtn.Enable then f.prevPageBtn:Enable()
        elseif f.prevPageBtn.Disable then f.prevPageBtn:Disable() end
    end
    if f.nextPageBtn then
        if self._routePage < totalPages and f.nextPageBtn.Enable then f.nextPageBtn:Enable()
        elseif f.nextPageBtn.Disable then f.nextPageBtn:Disable() end
    end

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
            if row.rightTxt then row.rightTxt:SetText("") end
            ApplyRowVisual(row, idx == 1)

            if row.actBtn and row.skipBtn then
                local qID = node.questID
                local isQuestStep = type(qID) == "number" and qID > 0 and (node.kind == "pickup" or node.kind == "objective" or node.kind == "turnin")
                if isQuestStep then
                    row.actBtn:SetText((pinnedID == qID) and "Auto" or "Route")
                    row.actBtn:SetScript("OnClick", function()
                        if CR.Config and CR.Config:Get("mode") == "target" and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID == qID then
                            if CR.ReturnToAutoMode then CR:ReturnToAutoMode() end
                        elseif CR.SelectManualTargetQuest then
                            CR:SelectManualTargetQuest(qID)
                        end
                        InfoPopups:RefreshRouteOverview()
                    end)
                    row.actBtn:Show()
                else
                    row.actBtn:Hide()
                end
                local isSkippable = node.id and node.kind ~= "dead_release" and node.kind ~= "corpse_run" and node.kind ~= "spirit_healer"
                if isSkippable then
                    row.skipBtn:SetScript("OnClick", function()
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
                    end)
                    row.skipBtn:Show()
                else
                    row.skipBtn:Hide()
                end
            end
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
