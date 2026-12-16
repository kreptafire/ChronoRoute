-- Non-disruptive Vendor & Repair notification bar anchored with TrackerDock/XPBuffBar/DungeonRecommendBar.
-- Shows when trash/low-durability or bags-full conditions apply; clicking authorizes/cancels vendor detour.
local _, CR = ...
CR = CR or _G.ChronoRoute

local VendorAlertBar = {}
CR.UI = CR.UI or {}
CR.UI.VendorAlertBar = VendorAlertBar

function VendorAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteVendorAlertBar", _G.UIParent)
    f:SetSize(240, 56)

    local ok, header = pcall(_G.CreateFrame, "Frame", "ChronoRouteVendorAlertHeader", f, "ObjectiveTrackerContainerHeaderTemplate")
    if not ok or not header then
        header = _G.CreateFrame("Frame", "ChronoRouteVendorAlertHeader", f)
        local bgLine = header:CreateTexture(nil, "ARTWORK")
        bgLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 1)
        bgLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 1)
        bgLine:SetHeight(1)
        bgLine:SetColorTexture(0.78, 0.62, 0.24, 0.7)
        local text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:SetPoint("LEFT", header, "LEFT", 8, 0)
        text:SetTextColor(1, 0.82, 0)
        header.Text = text
    end
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    header:SetHeight(24)
    if header.Text then
        header.Text:SetText("Repair & Sell")
        header.Text:SetJustifyH("LEFT")
    end
    if header.MinimizeButton then
        header.MinimizeButton:Hide()
    end

    local closeBtn = _G.CreateFrame("Button", nil, header, "UIPanelCloseButton")
    closeBtn:SetSize(18, 18)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
    closeBtn:SetScript("OnClick", function()
        local vr = CR.Automation and CR.Automation.VendorRouting
        if vr and vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
            vr:CancelVendorDetour()
        elseif vr and vr.DismissCurrentBanner then
            vr:DismissCurrentBanner(VendorAlertBar._currentSig)
        end
        if VendorAlertBar.frame and VendorAlertBar.frame.Hide then
            VendorAlertBar.frame:Hide()
        end
        if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = _G.CreateFrame("Frame", "ChronoRouteVendorAlertBody", f, "BackdropTemplate")
    body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    body:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    body:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    body:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    body:SetBackdropColor(0, 0, 0, 0.42)
    if body.EnableMouse then body:EnableMouse(false) end
    f.body = body

    local divider = body:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 4, 0)
    divider:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 0)
    divider:SetHeight(1)
    divider:SetColorTexture(0.55, 0.44, 0.20, 0.45)

    local btn = _G.CreateFrame("Button", "ChronoRouteVendorAlertBtn", body)
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 3)
    if btn.EnableMouse then btn:EnableMouse(true) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
    if btn.SetFrameLevel then btn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", btn, "LEFT", 4, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn.icon = icon

    local titleTxt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleTxt:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, 2)
    titleTxt:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    titleTxt:SetJustifyH("LEFT")
    titleTxt:SetTextColor(1, 0.85, 0.25)
    btn.titleTxt = titleTxt

    local infoTxt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    infoTxt:SetPoint("TOPLEFT", titleTxt, "BOTTOMLEFT", 0, -2)
    infoTxt:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    infoTxt:SetJustifyH("LEFT")
    infoTxt:SetTextColor(0.55, 0.92, 0.65)
    btn.infoTxt = infoTxt

    btn:SetScript("OnClick", function()
        local vr = CR.Automation and CR.Automation.VendorRouting
        if not vr then return end
        if vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
            vr:CancelVendorDetour()
        elseif vr.RequestVendorDetour then
            vr:RequestVendorDetour()
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and VendorAlertBar._currentNode then
            local node = VendorAlertBar._currentNode
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(node.vendorName or "Vendor")
            _G.GameTooltip:AddLine("Click to route to this vendor and automatically resume your quest route afterward.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    f.button = btn
    f:Hide()
    self.frame = f
    return f
end

function VendorAlertBar:AnchorBelow(anchorFrame, explicitWidth)
    if not anchorFrame then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingAnchor = anchorFrame
        self._pendingWidth = explicitWidth
        return
    end
    local f = self:EnsureFrame()
    if not f then return end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, -3)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, -3)
    local w = explicitWidth or (anchorFrame.GetWidth and anchorFrame:GetWidth())
    if type(w) == "number" and w > 0 then
        if f.SetWidth then f:SetWidth(w) end
        if f.header and f.header.SetWidth then
            f.header:SetWidth(w)
        end
    end
end

local function FormatBannerText(node, detourActive)
    local vName = node.vendorName or "Vendor"
    local title
    if detourActive then
        title = "Routing: " .. vName
    elseif node.urgent and node.reason == "low_durability" then
        title = "Low Gear — " .. vName
    elseif node.urgent and node.reason == "bags_full" then
        title = "Bags Full — " .. vName
    elseif node.needsRepair and node.hasTrash then
        title = "Repair & Sell — " .. vName
    elseif node.needsRepair then
        title = "Repair Gear — " .. vName
    else
        title = "Sell Trash — " .. vName
    end

    local parts = {}
    if type(node.trashCount) == "number" and node.trashCount > 0 then
        parts[#parts + 1] = node.trashCount .. " trash"
    elseif node.hasTrash then
        parts[#parts + 1] = "Trash"
    end
    if node.needsRepair and type(node.lowestDurability) == "number" and node.lowestDurability < 100 then
        parts[#parts + 1] = node.lowestDurability .. "% gear"
    end
    if type(node.freeBagSlots) == "number" and (node.reason == "bags_full" or node.freeBagSlots <= 6) then
        parts[#parts + 1] = node.freeBagSlots .. " free"
    end
    if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        parts[#parts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
    end
    local summary = table.concat(parts, " · ")
    local action = detourActive and "Click to resume quest route" or "Click to route"
    local info = (summary ~= "" and (summary .. " — " .. action)) or action
    return title, info
end

function VendorAlertBar:Refresh(anchorFrame, snapshot, plan, explicitWidth)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

    if CR.Config and CR.Config.Get and CR.Config:Get("showVendorBanner") == false then
        self._currentNode = nil
        self._currentSig = nil
        f:Hide()
        return 0
    end

    local vr = CR.Automation and CR.Automation.VendorRouting
    if not vr or type(vr.GetBannerRecommendation) ~= "function" then
        self._currentNode = nil
        self._currentSig = nil
        f:Hide()
        return 0
    end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    local skippedNodes = nil
    if CR.Config and CR.Config.GetSkippedLookup then
        local _, sn = CR.Config:GetSkippedLookup(snapshot.activeQuests)
        skippedNodes = sn
    end

    local node, sig, detourActive = vr:GetBannerRecommendation(snapshot, plan, skippedNodes)
    self._currentNode = node
    self._currentSig = sig
    if not node then
        f:Hide()
        return 0
    end

    local title, info = FormatBannerText(node, detourActive)
    f.button.titleTxt:SetText(title)
    f.button.infoTxt:SetText(info)
    local totalH = 62
    f:SetHeight(totalH)
    f:Show()
    return totalH + 3
end
