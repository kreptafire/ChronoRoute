-- Non-disruptive Vendor/Repair + Auction House notification bar anchored with TrackerDock/XPBuffBar/DungeonRecommendBar.
-- Shows Repair & Sell row and/or Auction House profit row (via Auctionator); clicking authorizes/cancels detour.
local _, CR = ...
CR = CR or _G.ChronoRoute

local VendorAlertBar = {
    _dismissed = false,
}
CR.UI = CR.UI or {}
CR.UI.VendorAlertBar = VendorAlertBar

function VendorAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteVendorAlertBar", _G.UIParent)
    f:SetSize(240, 56)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteVendorAlertHeader", "Vendor & Bank", function()
        local vr = CR.Automation and CR.Automation.VendorRouting
        if vr then
            if vr.IsDetourActive and vr:IsDetourActive() and vr.CancelVendorDetour then
                vr:CancelVendorDetour()
            elseif VendorAlertBar._currentSig and vr.DismissCurrentBanner then
                vr:DismissCurrentBanner(VendorAlertBar._currentSig)
            end
            if vr.IsBankDetourActive and vr:IsBankDetourActive() and vr.CancelBankDetour then
                vr:CancelBankDetour()
            end
            if vr.IsAHDetourActive and vr:IsAHDetourActive() and vr.CancelAHDetour then
                vr:CancelAHDetour()
            elseif VendorAlertBar._currentAHSig and vr.DismissCurrentAHBanner then
                vr:DismissCurrentAHBanner(VendorAlertBar._currentAHSig)
            end
            if vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive() and vr.CancelAHBuyDetour then
                vr:CancelAHBuyDetour()
            elseif VendorAlertBar._currentAHBuySig and vr.DismissCurrentAHBuyBanner then
                vr:DismissCurrentAHBuyBanner(VendorAlertBar._currentAHBuySig)
            end
        end
        VendorAlertBar._dismissed = true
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
            if node.standby then
                local locParts = {}
                if type(node.mapName) == "string" and node.mapName ~= "" then
                    locParts[#locParts + 1] = node.mapName
                end
                if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
                    locParts[#locParts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
                end
                if #locParts > 0 then
                    _G.GameTooltip:AddLine("Nearest: " .. table.concat(locParts, " · "), 0.55, 0.92, 0.65, true)
                end
                _G.GameTooltip:AddLine("No urgent repair or trash right now. Click for details or use the Route icon to visit.", 1, 1, 1, true)
            else
                _G.GameTooltip:AddLine("Click for Repair & Trash item breakdown. Use the Route icon on the right to set route.", 1, 1, 1, true)
            end
            _G.GameTooltip:Show()
        end
    end)
    vBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    local function IsVendorActive(vr, plan)
        if not vr then return false end
        if vr.IsVendorRouteActive then
            return vr:IsVendorRouteActive(plan or CR.currentPlan) == true
        end
        return (vr.IsDetourActive and vr:IsDetourActive()) == true
    end

    if vBtn.routeBtn then
        vBtn.routeBtn:SetScript("OnClick", function(selfBtn)
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if IsVendorActive(vr, CR.currentPlan) and vr.CancelVendorDetour then
                vr:CancelVendorDetour()
            elseif vr.RequestVendorDetour then
                vr:RequestVendorDetour()
            end
            if CR.UI.Shared and CR.UI.Shared.UpdateRouteButtonColor then
                CR.UI.Shared.UpdateRouteButtonColor(selfBtn, IsVendorActive(vr, CR.currentPlan))
            end
        end)
        vBtn.routeBtn:SetScript("OnEnter", function(selfBtn)
            if _G.GameTooltip and VendorAlertBar._currentNode then
                local node = VendorAlertBar._currentNode
                local vr = CR.Automation and CR.Automation.VendorRouting
                local active = IsVendorActive(vr, CR.currentPlan)
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(active and "Cancel Vendor Route" or ("Route to " .. tostring(node.vendorName or "Vendor")), 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine("Click to route to this vendor (AH-profitable items protected) and resume quests afterward.", 1, 1, 1, true)
                _G.GameTooltip:Show()
            end
        end)
        vBtn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    local function toggleBankDetour()
        local vr = CR.Automation and CR.Automation.VendorRouting
        if not vr then return end
        if vr.IsBankDetourActive and vr:IsBankDetourActive() and vr.CancelBankDetour then
            vr:CancelBankDetour()
        elseif vr.RequestBankDetour then
            vr:RequestBankDetour()
        end
        if CR.UI.Shared and CR.UI.Shared.UpdateRouteButtonColor and VendorAlertBar.frame and VendorAlertBar.frame.bankBtn then
            CR.UI.Shared.UpdateRouteButtonColor(VendorAlertBar.frame.bankBtn.routeBtn, (vr.IsBankDetourActive and vr:IsBankDetourActive()) == true)
        end
    end

    local function showBankTooltip(selfBtn)
        if not _G.GameTooltip or not VendorAlertBar._currentBankNode then return end
        local node = VendorAlertBar._currentBankNode
        local vr = CR.Automation and CR.Automation.VendorRouting
        local active = vr and vr.IsBankDetourActive and vr:IsBankDetourActive()
        _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
        _G.GameTooltip:SetText(active and "Cancel Bank Route" or ("Route to " .. tostring(node.bankerName or "Bank")), 0.45, 0.85, 1.0)
        local locParts = {}
        if type(node.mapName) == "string" and node.mapName ~= "" then
            locParts[#locParts + 1] = node.mapName
        end
        if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
            locParts[#locParts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
        end
        if #locParts > 0 then
            _G.GameTooltip:AddLine("Nearest: " .. table.concat(locParts, " · "), 0.70, 0.90, 1.0, true)
        end
        _G.GameTooltip:AddLine(active and "Click to cancel bank route and resume quests." or "Click to route to the nearest bank and resume quests when bank closes.", 1, 1, 1, true)
        _G.GameTooltip:Show()
    end

    local bankBtn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteBankAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Bag_10",
        infoColor = { 0.55, 0.85, 1.00 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
    })
    bankBtn:SetPoint("TOPLEFT", vBtn, "BOTTOMLEFT", 0, -2)
    bankBtn:SetPoint("TOPRIGHT", vBtn, "BOTTOMRIGHT", 0, -2)
    bankBtn:SetScript("OnClick", toggleBankDetour)
    bankBtn:SetScript("OnEnter", showBankTooltip)
    bankBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    if bankBtn.routeBtn then
        bankBtn.routeBtn:SetScript("OnClick", toggleBankDetour)
        bankBtn.routeBtn:SetScript("OnEnter", showBankTooltip)
        bankBtn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    local ahBtn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteAHAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Coin_02",
        infoColor = { 1.00, 0.85, 0.35 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
    })
    ahBtn:SetPoint("TOPLEFT", bankBtn, "BOTTOMLEFT", 0, -2)
    ahBtn:SetPoint("TOPRIGHT", bankBtn, "BOTTOMRIGHT", 0, -2)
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
        ahBtn.routeBtn:SetScript("OnClick", function(selfBtn)
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if vr.IsAHDetourActive and vr:IsAHDetourActive() and vr.CancelAHDetour then
                vr:CancelAHDetour()
            elseif vr.RequestAHDetour then
                vr:RequestAHDetour()
            end
            if CR.UI.Shared and CR.UI.Shared.UpdateRouteButtonColor then
                CR.UI.Shared.UpdateRouteButtonColor(selfBtn, (vr.IsAHDetourActive and vr:IsAHDetourActive()) == true)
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

    local ahBuyBtn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteAHBuyAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Coin_02",
        infoColor = { 0.55, 0.90, 1.00 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
    })
    ahBuyBtn:SetPoint("TOPLEFT", ahBtn, "BOTTOMLEFT", 0, -2)
    ahBuyBtn:SetPoint("TOPRIGHT", ahBtn, "BOTTOMRIGHT", 0, -2)
    ahBuyBtn:SetScript("OnClick", function()
        if CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleVendorPopup then
            CR.UI.InfoPopups:ToggleVendorPopup("ah_buy")
        end
    end)
    ahBuyBtn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and VendorAlertBar._currentAHBuyNode then
            local node = VendorAlertBar._currentAHBuyNode
            local vr = CR.Automation and CR.Automation.VendorRouting
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Buy Quest Items — " .. tostring(node.auctioneerName or "Auctioneer"))
            if node.topItemName then
                local priceStr = (node.topItemTotalCopper and node.topItemTotalCopper > 0 and vr and vr.FormatCopper)
                    and (" — ~" .. vr:FormatCopper(node.topItemTotalCopper))
                    or ""
                local unitStr = (node.topItemUnitCopper and node.topItemUnitCopper > 0 and vr and vr.FormatCopper)
                    and (" (" .. vr:FormatCopper(node.topItemUnitCopper) .. " ea)")
                    or ""
                _G.GameTooltip:AddLine(string.format("Top: %s x%d%s%s", node.topItemName, node.topItemMissing or 1, priceStr, unitStr), 0.7, 0.92, 1.0, true)
            end
            if node.totalCostCopper and node.totalCostCopper > 0 and vr and vr.FormatCopper then
                _G.GameTooltip:AddLine("Est. total: ~" .. vr:FormatCopper(node.totalCostCopper), 1, 0.85, 0.3, true)
            end
            _G.GameTooltip:AddLine("Click for full quest shopping list. Use the Route icon on the right to route.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    ahBuyBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    if ahBuyBtn.routeBtn then
        ahBuyBtn.routeBtn:SetScript("OnClick", function(selfBtn)
            local vr = CR.Automation and CR.Automation.VendorRouting
            if not vr then return end
            if vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive() and vr.CancelAHBuyDetour then
                vr:CancelAHBuyDetour()
            elseif vr.RequestAHBuyDetour then
                vr:RequestAHBuyDetour()
            end
            if CR.UI.Shared and CR.UI.Shared.UpdateRouteButtonColor then
                CR.UI.Shared.UpdateRouteButtonColor(selfBtn, (vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive()) == true)
            end
        end)
        ahBuyBtn.routeBtn:SetScript("OnEnter", function(selfBtn)
            if _G.GameTooltip and VendorAlertBar._currentAHBuyNode then
                local node = VendorAlertBar._currentAHBuyNode
                local vr = CR.Automation and CR.Automation.VendorRouting
                local active = vr and vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive()
                _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText(active and "Cancel AH Buy Route" or ("Route to " .. tostring(node.auctioneerName or "Auctioneer")), 0.6, 0.9, 1.0)
                _G.GameTooltip:AddLine("Click to route to the Auction House to buy quest items and auto-resume your route when finished.", 1, 1, 1, true)
                _G.GameTooltip:Show()
            end
        end)
        ahBuyBtn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    f.button = vBtn
    f.vendorBtn = vBtn
    f.bankBtn = bankBtn
    f.ahBtn = ahBtn
    f.ahBuyBtn = ahBuyBtn
    f:Hide()
    self.frame = f
    return f
end

function VendorAlertBar:AnchorBelow(anchorFrame, explicitWidth, yOffset)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, nil, yOffset)
end

local function FormatVendorRowText(node, detourActive)
    local vName = node.vendorName or "Vendor"
    local title
    if detourActive then
        title = "Routing: " .. vName
    elseif node.standby then
        title = "Vendor — " .. vName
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
    if node.standby then
        if type(node.mapName) == "string" and node.mapName ~= "" then
            parts[#parts + 1] = node.mapName
        end
    else
        if type(node.trashCount) == "number" and node.trashCount > 0 then
            parts[#parts + 1] = node.trashCount .. " trash"
        elseif node.hasTrash then
            parts[#parts + 1] = "Trash"
        end
        if node.needsRepair and type(node.lowestDurability) == "number" and node.lowestDurability < 100 then
            if detourActive and not node.hasTrash then
                parts[#parts + 1] = "Repair · " .. node.lowestDurability .. "% gear"
            else
                parts[#parts + 1] = node.lowestDurability .. "% gear"
            end
        end
        if type(node.freeBagSlots) == "number" and (node.reason == "bags_full" or node.freeBagSlots <= 6) then
            parts[#parts + 1] = node.freeBagSlots .. " free"
        end
    end
    if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        parts[#parts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
    end
    local summary = table.concat(parts, " · ")
    local action = detourActive and "Routing" or "Click for details"
    local info = (summary ~= "" and (summary .. " — " .. action)) or action
    return title, info
end

local function FormatBankRowText(node, bankActive)
    local bName = (node and node.bankerName) or "Nearest Bank"
    local title = bankActive and ("Routing Bank: " .. bName) or ("Bank — " .. bName)
    local parts = {}
    if node and type(node.mapName) == "string" and node.mapName ~= "" then
        parts[#parts + 1] = node.mapName
    end
    if node and type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        parts[#parts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
    end
    local summary = table.concat(parts, " · ")
    local action = bankActive and "Routing" or "Click to route"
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

local function FormatAHBuyRowText(node, buyActive, vr)
    local aucName = node.auctioneerName or "Auctioneer"
    local cnt = node.itemCount or 0
    local title
    if buyActive then
        title = "Routing AH Buy: " .. aucName
    elseif cnt == 1 and node.topItemName then
        title = string.format("Buy: %s x%d", node.topItemName, node.topItemMissing or 1)
    else
        title = "Buy Quest Items — " .. aucName
    end
    local parts = {}
    if (node.pricedCount or 0) > 0 and (node.totalCostCopper or 0) > 0 and vr and vr.FormatCopper then
        local costTxt = "~" .. vr:FormatCopper(node.totalCostCopper)
        if cnt == 1 and node.topItemUnitCopper and node.topItemUnitCopper > 0 then
            costTxt = costTxt .. " (" .. vr:FormatCopper(node.topItemUnitCopper) .. " ea)"
        end
        parts[#parts + 1] = costTxt
    else
        parts[#parts + 1] = "Price unknown (scan AH)"
    end
    if cnt > 1 then
        parts[#parts + 1] = string.format("%d items", cnt)
    end
    if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        parts[#parts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
    end
    local action = buyActive and "Routing" or "Click for list"
    return title, table.concat(parts, " · ") .. " — " .. action
end

function VendorAlertBar:Refresh(anchorFrame, snapshot, plan, explicitWidth, yOffset)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth, yOffset) end

    if CR.Config and CR.Config.Get and CR.Config:Get("showVendorBanner") == false then
        self._currentNode, self._currentSig = nil, nil
        self._currentBankNode = nil
        self._currentAHNode, self._currentAHSig = nil, nil
        self._currentAHBuyNode, self._currentAHBuySig = nil, nil
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    local vr = CR.Automation and CR.Automation.VendorRouting
    if not vr or type(vr.GetBannerRecommendation) ~= "function" then
        self._currentNode, self._currentSig = nil, nil
        self._currentBankNode = nil
        self._currentAHNode, self._currentAHSig = nil, nil
        self._currentAHBuyNode, self._currentAHBuySig = nil, nil
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    local pPos = snapshot.position
    local quickKey = nil
    if pPos and type(pPos.x) == "number" and type(pPos.y) == "number"
        and not vr._serviceOverride and not vr._bankServiceOverride
    then
        local qx, qy
        if pPos.coordSpace == "map" then
            qx, qy = math.floor(pPos.x * 100), math.floor(pPos.y * 100)
        else
            qx, qy = math.floor(pPos.x / 20), math.floor(pPos.y / 20)
        end
        quickKey = table.concat({
            tostring(pPos.uiMapID),
            tostring(qx),
            tostring(qy),
            tostring(snapshot.freeBagSlots or ""),
            tostring(snapshot.trashValueCopper or ""),
            tostring(snapshot.trashCount or ""),
            tostring(snapshot.minDurabilityPct or ""),
            tostring(snapshot.needsRepair == true),
            tostring(vr.IsDetourActive and vr:IsDetourActive() == true),
            tostring(vr.IsBankDetourActive and vr:IsBankDetourActive() == true),
            tostring(vr.IsVendorRouteActive and vr:IsVendorRouteActive(plan) == true),
            tostring(vr._bagEvalRev or 0),
            tostring(vr.GetBannerRecommendation),
            tostring(vr.GetAHBannerRecommendation),
            tostring(vr.GetAHBuyBannerRecommendation),
            tostring(vr.FindNearestVendor),
            tostring(vr.FindNearestBanker),
            tostring(self._dismissed == true),
            tostring(anchorFrame),
            tostring(explicitWidth or ""),
            tostring(yOffset or -3),
            tostring(plan and plan.orderedNodes and plan.orderedNodes[1] and plan.orderedNodes[1].id or ""),
        }, "\31")
        if self._lastFrame == f and self._lastQuickKey == quickKey and self._lastVisible ~= nil then
            return self._lastVisible and (self._lastHeight or 0) or 0
        end
    end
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
    local buyNode, buySig, buyActive = nil, nil, false
    if vr.GetAHBuyBannerRecommendation then
        buyNode, buySig, buyActive = vr:GetAHBuyBannerRecommendation(snapshot, plan, skippedNodes)
    end
    local bActive = (vr.IsBankDetourActive and vr:IsBankDetourActive()) == true

    if vNode ~= nil or aNode ~= nil or buyNode ~= nil or bActive then
        self._dismissed = false
    end

    local alwaysOn = (f.bankBtn ~= nil)
    if alwaysOn and self._dismissed and not vNode and not aNode and not buyNode and not bActive then
        self._currentNode, self._currentSig = nil, nil
        self._currentBankNode = nil
        self._currentAHNode, self._currentAHSig = nil, nil
        self._currentAHBuyNode, self._currentAHBuySig = nil, nil
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    local bNode = nil
    if alwaysOn then
        if not vNode then
            local vendor, dist = nil, math.huge
            if vr.FindNearestVendor and snapshot.position then
                vendor, dist = vr:FindNearestVendor(snapshot.position, snapshot.faction, snapshot.flavor, true)
                if not vendor then
                    vendor, dist = vr:FindNearestVendor(snapshot.position, snapshot.faction, snapshot.flavor, false)
                end
            end
            vNode = {
                vendorName = (vendor and vendor.name) or "Nearest Vendor",
                mapName = vendor and vendor.mapName,
                distanceYards = dist,
                standby = true,
                needsRepair = false,
                hasTrash = false,
            }
            vSig = nil
            vActive = ((vr.IsVendorRouteActive and vr:IsVendorRouteActive(plan)) or (vr.IsDetourActive and vr:IsDetourActive())) == true
        end
        local banker, bDist = nil, math.huge
        if vr.FindNearestBanker and snapshot.position then
            banker, bDist = vr:FindNearestBanker(snapshot.position, snapshot.faction, snapshot.flavor)
        end
        bNode = {
            bankerName = (banker and banker.name) or "Nearest Bank",
            mapName = banker and banker.mapName,
            distanceYards = bDist,
        }
    end

    self._currentNode, self._currentSig = vNode, vSig
    self._currentBankNode = bNode
    self._currentAHNode, self._currentAHSig = aNode, aSig
    self._currentAHBuyNode, self._currentAHBuySig = buyNode, buySig

    if not vNode and not bNode and not aNode and not buyNode then
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    local vBtn = f.vendorBtn or f.button
    local bankBtn = f.bankBtn
    local ahBtn = f.ahBtn
    local ahBuyBtn = f.ahBuyBtn
    local hasAnyAH = (aNode ~= nil) or (buyNode ~= nil)
    local headerText
    if bNode ~= nil then
        headerText = hasAnyAH and "Vendor, Bank & AH" or "Vendor & Bank"
    else
        headerText = (vNode and hasAnyAH) and "Repair & Auction" or (hasAnyAH and "Auction House" or "Repair & Sell")
    end

    local vTitle, vInfo = "", ""
    if vNode and vBtn then
        vTitle, vInfo = FormatVendorRowText(vNode, vActive)
    end
    local bTitle, bInfo = "", ""
    if bNode and bankBtn then
        bTitle, bInfo = FormatBankRowText(bNode, bActive)
    end
    local aTitle, aInfo = "", ""
    if aNode and ahBtn then
        aTitle, aInfo = FormatAHRowText(aNode, aActive, vr)
    end
    local buyTitle, buyInfo = "", ""
    if buyNode and ahBuyBtn then
        buyTitle, buyInfo = FormatAHBuyRowText(buyNode, buyActive, vr)
    end

    local rowsShown = ((vNode and vBtn) and 1 or 0)
        + ((bNode and bankBtn) and 1 or 0)
        + ((aNode and ahBtn) and 1 or 0)
        + ((buyNode and ahBuyBtn) and 1 or 0)
    local totalH = 26 + (math.max(1, rowsShown) * 36)
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        vNode and "1" or "0",
        bNode and "1" or "0",
        aNode and "1" or "0",
        buyNode and "1" or "0",
        vActive and "1" or "0",
        bActive and "1" or "0",
        aActive and "1" or "0",
        buyActive and "1" or "0",
        headerText,
        vTitle,
        vInfo,
        bTitle,
        bInfo,
        aTitle,
        aInfo,
        buyTitle,
        buyInfo,
        tostring(rowsShown),
        tostring(totalH),
        tostring(anchorFrame),
        tostring(w),
        tostring(yOffset or -3),
    }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        self._lastQuickKey = quickKey
        return self._lastHeight or (totalH + 3)
    end
    self._lastQuickKey = quickKey

    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end

    local prevRow = nil
    local function placeRow(btn, show, title, info, active)
        if not btn then return end
        if show then
            btn.titleTxt:SetText(title)
            btn.infoTxt:SetText(info)
            if btn.ClearAllPoints and f.body then
                btn:ClearAllPoints()
                if prevRow then
                    btn:SetPoint("TOPLEFT", prevRow, "BOTTOMLEFT", 0, -2)
                    btn:SetPoint("TOPRIGHT", prevRow, "BOTTOMRIGHT", 0, -2)
                else
                    btn:SetPoint("TOPLEFT", f.body, "TOPLEFT", 4, -3)
                    btn:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", -4, -3)
                end
            end
            CR.UI.Shared.UpdateRouteButtonColor(btn.routeBtn, active)
            if btn.Show then btn:Show() end
            prevRow = btn
        elseif btn.Hide then
            btn:Hide()
        end
    end

    placeRow(vBtn, vNode ~= nil and vBtn ~= nil, vTitle, vInfo, vActive)
    placeRow(bankBtn, bNode ~= nil and bankBtn ~= nil, bTitle, bInfo, bActive)
    placeRow(ahBtn, aNode ~= nil and ahBtn ~= nil, aTitle, aInfo, aActive)
    placeRow(ahBuyBtn, buyNode ~= nil and ahBuyBtn ~= nil, buyTitle, buyInfo, buyActive)

    if (_G.InCombatLockdown and _G.InCombatLockdown() == true) and f.IsProtected and f:IsProtected() then
        self._pendingCombatRefresh = true
        return self._lastHeight or 0
    end
    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
