-- Active Map POI panel anchored directly below ChronoRoute in TrackerDock.
-- Displays details and a yellow ON circle toggle; clicking it off hides the panel and resumes prior routing.
local _, CR = ...
CR = CR or _G.ChronoRoute

local POIAlertBar = {}
CR.UI = CR.UI or {}
CR.UI.POIAlertBar = POIAlertBar

local CATEGORY_HEADERS = {
    mailbox       = "Mailbox",
    bank          = "Bank",
    auction       = "Auction House",
    innkeeper     = "Innkeeper",
    vendor        = "Vendor",
    taxi          = "Flight Master",
    boat          = "Boat",
    zeppelin      = "Zeppelin",
    tram          = "Deeprun Tram",
    portal        = "Portal",
    dungeon       = "Dungeon",
    class_trainer = "Class Trainer",
    prof_trainer  = "Profession Trainer",
    spirit_healer = "Spirit Healer",
    quest_pickup  = "Quest Pickup",
    map_poi       = "Selected POI",
}

local function FormatDistance(yards)
    if type(yards) ~= "number" or yards ~= yards or yards == math.huge or yards < 0 then
        return nil
    end
    if yards >= 1000 then
        return string.format("%.1f km", yards / 1000)
    end
    return string.format("%dy", math.floor(yards + 0.5))
end

local function ResolvePOIZoneName(poi)
    if not poi or type(poi.mapID) ~= "number" then return nil end
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(_G.C_Map.GetMapInfo, poi.mapID)
        if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    return nil
end

local function BuildPOIDetails(poi, snapshot)
    local parts = {}
    if type(poi.subtitle) == "string" and poi.subtitle ~= "" then
        parts[#parts + 1] = poi.subtitle
    end
    local zoneName = ResolvePOIZoneName(poi)
    if type(poi.mapX) == "number" and type(poi.mapY) == "number" then
        local coords = string.format("%.1f, %.1f", poi.mapX, poi.mapY)
        parts[#parts + 1] = zoneName and (zoneName .. " (" .. coords .. ")") or ("(" .. coords .. ")")
    elseif zoneName then
        parts[#parts + 1] = zoneName
    end
    if snapshot and snapshot.position and poi.loc then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        if net and net.PlanarDistance then
            local wp = (net.ToWorldPos and net:ToWorldPos(snapshot.position)) or snapshot.position
            local wPoi = (net.ToWorldPos and net:ToWorldPos(poi.loc)) or poi.loc
            if wp and wPoi and (wp.instanceID or 1) == (wPoi.instanceID or 1) then
                local dStr = FormatDistance(net:PlanarDistance(wp, wPoi))
                if dStr then parts[#parts + 1] = dStr end
            end
        end
    end
    if #parts == 0 then
        return "Routing active"
    end
    return table.concat(parts, " \194\183 ")
end

local function CancelActivePOI(self)
    local mpr = CR.Automation and CR.Automation.MapPOIRouting
    if mpr and mpr.ClearTargetPOI then
        mpr:ClearTargetPOI("poi_bar_cancel")
    end
    local f = self.frame
    if f then
        CR.UI.Shared.HideAlertFrame(self, f)
    end
    if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
end

local function ShowPOITooltip(selfBtn)
    if not _G.GameTooltip or not POIAlertBar._currentPOI then return end
    local poi = POIAlertBar._currentPOI
    local details = POIAlertBar._currentDetails
    _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
    _G.GameTooltip:SetText(tostring(poi.name or "Selected POI"), 1.00, 0.84, 0.20)
    if details and details ~= "" then
        _G.GameTooltip:AddLine(details, 1.0, 0.92, 0.72, true)
    end
    _G.GameTooltip:AddLine("Click the yellow circle to turn off and resume your prior route.", 1, 1, 1, true)
    _G.GameTooltip:Show()
end

function POIAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRoutePOIAlertBar", _G.UIParent)
    f:SetSize(240, 62)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRoutePOIAlertHeader", "Selected POI", function()
        CancelActivePOI(POIAlertBar)
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = S.CreateAlertBody(f, header, "ChronoRoutePOIAlertBody")
    f.body = body

    local btn = S.CreateAlertRowButton(body, {
        name = "ChronoRoutePOIAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Map_01",
        infoColor = { 1.00, 0.88, 0.45 },
        height = 32,
        textRightPad = -28,
        includeRouteBtn = true,
        routeBtnName = "ChronoRoutePOIAlertRouteBtn",
    })
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -3)
    btn:SetScript("OnClick", function()
        CancelActivePOI(POIAlertBar)
    end)
    btn:SetScript("OnEnter", ShowPOITooltip)
    btn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    if btn.routeBtn then
        btn.routeBtn:SetScript("OnClick", function()
            CancelActivePOI(POIAlertBar)
        end)
        btn.routeBtn:SetScript("OnEnter", ShowPOITooltip)
        btn.routeBtn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    end

    f.button = btn
    f:Hide()
    self.frame = f
    return f
end

function POIAlertBar:AnchorBelow(anchorFrame, explicitWidth)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth)
end

function POIAlertBar:Refresh(anchorFrame, snapshot, explicitWidth)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

    local mpr = CR.Automation and CR.Automation.MapPOIRouting
    local poi = mpr and mpr.GetActivePOI and mpr:GetActivePOI() or nil
    if not poi then
        self._currentPOI = nil
        self._currentDetails = nil
        CR.UI.Shared.HideAlertFrame(self, f)
        return 0
    end

    snapshot = snapshot or CR.lastSnapshot or {}
    local cat = poi.category or "map_poi"
    local headerText = CATEGORY_HEADERS[cat] or "Selected POI"
    local title = tostring(poi.name or headerText)
    local details = BuildPOIDetails(poi, snapshot)

    local ml = CR.Navigation and CR.Navigation.MapLines
    local style = (ml and ml.GetRouteStyle and ml:GetRouteStyle(cat)) or nil
    local iconTex = (style and style.iconTexture) or poi.iconTexture or (cat == "quest_pickup" and "Interface\\GossipFrame\\AvailableQuestIcon") or "Interface\\Icons\\INV_Misc_Map_01"
    local iconCrop = false
    if cat == "quest_pickup" then
        iconCrop = false
    elseif style and style.iconTexture then
        iconCrop = (style.iconCrop == true)
    elseif poi.iconTexture then
        iconCrop = (type(poi.iconTexture) == "string" and poi.iconTexture:lower():find("\\icons\\", 1, true) ~= nil)
    end

    self._currentPOI = poi
    self._currentDetails = details

    local totalH = 62
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        tostring(poi.id or ""),
        headerText,
        title,
        details,
        tostring(iconTex),
        iconCrop and "1" or "0",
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

    local btn = f.button
    if btn then
        if btn.titleTxt and btn.titleTxt.SetText then
            btn.titleTxt:SetText(title)
        end
        if btn.infoTxt and btn.infoTxt.SetText then
            btn.infoTxt:SetText(details)
        end
        if btn.icon then
            if btn.icon.SetTexture then btn.icon:SetTexture(iconTex) end
            if btn.icon.SetTexCoord then
                if iconCrop then
                    btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                else
                    btn.icon:SetTexCoord(0, 1, 0, 1)
                end
            end
        end
        CR.UI.Shared.UpdateRouteButtonColor(btn.routeBtn, true)
        if btn.Show then btn:Show() end
    end

    if (_G.InCombatLockdown and _G.InCombatLockdown() == true) and f.IsProtected and f:IsProtected() then
        self._pendingCombatRefresh = true
        return self._lastHeight or 0
    end
    if f.SetHeight then f:SetHeight(totalH) end
    if f.Show then f:Show() end
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
