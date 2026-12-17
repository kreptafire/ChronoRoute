-- Non-disruptive Vendor/Repair + Auction House notification bar anchored with TrackerDock/XPBuffBar/DungeonRecommendBar.
-- Shows Repair & Sell row and/or Auction House profit row (via Auctionator); clicking authorizes/cancels detour.
local _, CR = ...
CR = CR or _G.ChronoRoute

local VendorAlertBar = {}
CR.UI = CR.UI or {}
CR.UI.VendorAlertBar = VendorAlertBar

function VendorAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteVendorAlertBar", _G.UIParent)
    f:SetSize(240, 56)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteVendorAlertHeader", "Repair & Sell", function()
        local vr = CR.Automation and CR.Automation.VendorRouting
        if vr then
            if vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
                vr:CancelVendorDetour()
            elseif VendorAlertBar._currentSig and vr.DismissCurrentBanner then
                vr:DismissCurrentBanner(VendorAlertBar._currentSig)
            end
            if vr.IsAHDetourActive and vr:IsAHDetourActive() and vr.CancelAHDetour then
                vr:CancelAHDetour()
            elseif VendorAlertBar._currentAHSig and vr.DismissCurrentAHBanner then
                vr:DismissCurrentAHBanner(VendorAlertBar._currentAHSig)
            end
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

    local body = S.CreateAlertBody(f, header, "ChronoRouteVendorAlertBody")
    f.body = body

    local vBtn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteVendorAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Coin_01",
        infoColor = { 0.55, 0.92, 0.65 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
    })
    vBtn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    vBtn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -3)
    vBtn:SetScript("OnClick", function()
        if CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleVendorPopup then
            CR.UI.InfoPopups:ToggleVendorPopup("vendor")
        end
    end)
    vBtn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and VendorAlertBar._currentNode then
            local node = VendorAlertBar._currentNode
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(node.vendorName or "Vendor")
            _G.GameTooltip:AddLine("Click for Repair & Trash item breakdown. Use the Route icon on the right to set route.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    vBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    if vBtn.routeBtn then
        vBtn.routeBtn:SetScript("OnClick", function()
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
                vr:CancelVendorDetour()
            elseif vr.RequestVendorDetour then
                vr:RequestVendorDetour()
            end
        end)
        vBtn.routeBtn:SetScript("OnEnter", function(selfBtn)
            if _G.GameTooltip and VendorAlertBar._currentNode then
                local node = VendorAlertBar._currentNode
                local vr = CR.Automation and CR.Automation.VendorRouting
                local active = vr and vr.IsDetourActive and vr:IsDetourActive()
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(active and "Cancel Vendor Route" or ("Route to " .. tostring(node.vendorName or "Vendor")), 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine("Click to route to this vendor (AH-profitable items protected) and resume quests afterward.", 1, 1, 1, true)
                _G.GameTooltip:Show()
            end
        end)
        vBtn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    local ahBtn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteAHAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Coin_02",
        infoColor = { 1.00, 0.85, 0.35 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
    })
    ahBtn:SetPoint("TOPLEFT", vBtn, "BOTTOMLEFT", 0, -2)
    ahBtn:SetPoint("TOPRIGHT", vBtn, "BOTTOMRIGHT", 0, -2)
    ahBtn:SetScript("OnClick", function()
        if CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleVendorPopup then
            CR.UI.InfoPopups:ToggleVendorPopup("ah")
        end
    end)
    ahBtn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and VendorAlertBar._currentAHNode then
            local node = VendorAlertBar._currentAHNode
            local vr = CR.Automation and CR.Automation.VendorRouting
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(node.auctioneerName or "Auctioneer")
            if node.topItemName and vr and vr.FormatCopper then
                _G.GameTooltip:AddLine(string.format("Top item: %s (+%s net)", node.topItemName, vr:FormatCopper(node.topItemGainCopper)), 1, 0.85, 0.3, true)
            end
            _G.GameTooltip:AddLine("Click for full Auction House item breakdown. Use the Route icon on the right to route.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    ahBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    if ahBtn.routeBtn then
        ahBtn.routeBtn:SetScript("OnClick", function()
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if vr.IsAHDetourActive and vr:IsAHDetourActive() and vr.CancelAHDetour then
                vr:CancelAHDetour()
            elseif vr.RequestAHDetour then
                vr:RequestAHDetour()
            end
        end)
        ahBtn.routeBtn:SetScript("OnEnter", function(selfBtn)
            if _G.GameTooltip and VendorAlertBar._currentAHNode then
                local node = VendorAlertBar._currentAHNode
                local vr = CR.Automation and CR.Automation.VendorRouting
                local active = vr and vr.IsAHDetourActive and vr:IsAHDetourActive()
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(active and "Cancel AH Route" or ("Route to " .. tostring(node.auctioneerName or "Auctioneer")), 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine("Click to route to the Auction House and auto-resume your quest route when finished.", 1, 1, 1, true)
                _G.GameTooltip:Show()
            end
        end)
        ahBtn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    f.button = vBtn
    f.vendorBtn = vBtn
    f.ahBtn = ahBtn
    f:Hide()
    self.frame = f
    return f
end

function VendorAlertBar:AnchorBelow(anchorFrame, explicitWidth)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth)
end

local function FormatVendorRowText(node, detourActive)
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
    local action = detourActive and "Routing" or "Click for details"
    local info = (summary ~= "" and (summary .. " — " .. action)) or action
    return title, info
end

local function FormatAHRowText(node, ahActive, vr)
    local aucName = node.auctioneerName or "Auctioneer"
    local gainStr = (vr and vr.FormatCopper and vr:FormatCopper(node.totalGainCopper)) or "profit"
    local title
    if ahActive then
        title = "Routing AH: " .. aucName
    elseif node.urgent and node.reason == "bags_full" then
        title = "Bags Full — " .. aucName
    elseif node.reason == "bags_full" then
        title = "Bags Filling — " .. aucName
    else
        title = "Auction House — " .. aucName
    end
    local summary = string.format("%d item%s · +%s", node.itemCount or 0, (node.itemCount or 0) == 1 and "" or "s", gainStr)
    if type(node.freeBagSlots) == "number" and (node.reason == "bags_full" or node.freeBagSlots <= 6) then
        summary = summary .. " · " .. node.freeBagSlots .. " free"
    end
    if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        summary = summary .. " · " .. math.floor(node.distanceYards + 0.5) .. "y"
    end
    local action = ahActive and "Routing" or "Click for details"
    return title, summary .. " — " .. action
end

function VendorAlertBar:Refresh(anchorFrame, snapshot, plan, explicitWidth)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

    if CR.Config and CR.Config.Get and CR.Config:Get("showVendorBanner") == false then
        self._currentNode, self._currentSig = nil, nil
        self._currentAHNode, self._currentAHSig = nil, nil
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    local vr = CR.Automation and CR.Automation.VendorRouting
    if not vr or type(vr.GetBannerRecommendation) ~= "function" then
        self._currentNode, self._currentSig = nil, nil
        self._currentAHNode, self._currentAHSig = nil, nil
        CR.UI.Shared.HideAlertFrame(self, f)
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

    local vNode, vSig, vActive = vr:GetBannerRecommendation(snapshot, plan, skippedNodes)
    local aNode, aSig, aActive = nil, nil, false
    if vr.GetAHBannerRecommendation then
        aNode, aSig, aActive = vr:GetAHBannerRecommendation(snapshot, plan, skippedNodes)
    end
    self._currentNode, self._currentSig = vNode, vSig
    self._currentAHNode, self._currentAHSig = aNode, aSig

    if not vNode and not aNode then
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    local vBtn = f.vendorBtn or f.button
    local ahBtn = f.ahBtn
    local headerText = (vNode and aNode) and "Repair & Auction" or (aNode and "Auction House" or "Repair & Sell")
    local vTitle, vInfo = "", ""
    if vNode and vBtn then
        vTitle, vInfo = FormatVendorRowText(vNode, vActive)
    end
    local aTitle, aInfo = "", ""
    if aNode and ahBtn then
        aTitle, aInfo = FormatAHRowText(aNode, aActive, vr)
    end
    local rowsShown = ((vNode and vBtn) and 1 or 0) + ((aNode and ahBtn) and 1 or 0)
    local totalH = (rowsShown >= 2) and 98 or 62
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        vNode and "1" or "0",
        aNode and "1" or "0",
        vActive and "1" or "0",
        aActive and "1" or "0",
        headerText,
        vTitle,
        vInfo,
        aTitle,
        aInfo,
        tostring(totalH),
        tostring(anchorFrame),
        tostring(w),
    }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or (totalH + 3)
    end

    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end

    local frameChanged = (self._lastFrame ~= f)
    if vNode and vBtn then
        vBtn.titleTxt:SetText(vTitle)
        vBtn.infoTxt:SetText(vInfo)
        if vBtn.ClearAllPoints and f.body and (frameChanged or not self._vBtnAnchored) then
            vBtn:ClearAllPoints()
            vBtn:SetPoint("TOPLEFT", f.body, "TOPLEFT", 4, -3)
            vBtn:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", -4, -3)
            self._vBtnAnchored = true
        end
        CR.UI.Shared.UpdateRouteButtonColor(vBtn.routeBtn, vActive)
        if vBtn.Show then vBtn:Show() end
    elseif vBtn and vBtn.Hide then
        vBtn:Hide()
    end

    if aNode and ahBtn then
        ahBtn.titleTxt:SetText(aTitle)
        ahBtn.infoTxt:SetText(aInfo)
        local anchoredToVendor = (vNode ~= nil and vBtn ~= nil)
        if ahBtn.ClearAllPoints and f.body and (frameChanged or self._lastAhAnchoredToVendor ~= anchoredToVendor) then
            ahBtn:ClearAllPoints()
            if anchoredToVendor then
                ahBtn:SetPoint("TOPLEFT", vBtn, "BOTTOMLEFT", 0, -2)
                ahBtn:SetPoint("TOPRIGHT", vBtn, "BOTTOMRIGHT", 0, -2)
            else
                ahBtn:SetPoint("TOPLEFT", f.body, "TOPLEFT", 4, -3)
                ahBtn:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", -4, -3)
            end
            self._lastAhAnchoredToVendor = anchoredToVendor
        end
        CR.UI.Shared.UpdateRouteButtonColor(ahBtn.routeBtn, aActive)
        if ahBtn.Show then ahBtn:Show() end
    elseif ahBtn and ahBtn.Hide then
        ahBtn:Hide()
    end

    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
