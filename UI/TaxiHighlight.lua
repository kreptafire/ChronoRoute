-- Highlights the recommended destination flight point on TaxiFrame (Classic/Forever) and FlightMapFrame (Retail).
local _, CR = ...
CR = CR or _G.ChronoRoute

CR.UI = CR.UI or {}
local TaxiHighlight = {}
CR.UI.TaxiHighlight = TaxiHighlight

TaxiHighlight._frame = nil
TaxiHighlight._activeSlot = nil
TaxiHighlight._activeNodeID = nil
TaxiHighlight._activeButton = nil
TaxiHighlight._hookedTaxiFrame = false
TaxiHighlight._hookedFlightMap = false

local RING_SEGMENTS = 20
local FILL_GOLD_COLOR = { 1.00, 0.84, 0.18, 0.94 }
local RING_SHADOW_COLOR = { 0.10, 0.05, 0.00, 0.85 }
local RING_GOLD_COLOR = { 1.00, 0.84, 0.18, 1.00 }
local DISC_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga"
local FLIGHT_ICON_TEXTURE = "Interface\\Minimap\\Tracking\\FlightMaster"

function TaxiHighlight:GetRecommendedFlightNode(originNodeID)
    local journey = CR.activeJourney
    local legs = journey and journey.legs
    if type(legs) ~= "table" or #legs == 0 then
        return nil, nil, nil
    end
    local startIdx = CR.activeLegIdx or 1
    if startIdx < 1 then startIdx = 1 end
    local function scan(fromIdx, toIdx)
        for i = fromIdx, toIdx do
            local lg = legs[i]
            if lg and lg.kind == "taxi" and lg.destNode then
                local legOrig = lg.originNode and lg.originNode.nodeID or nil
                if originNodeID == nil or legOrig == nil or legOrig == originNodeID then
                    return lg.destNode, lg.seconds, lg.label
                end
            end
        end
        return nil, nil, nil
    end
    local dest, sec, label = scan(startIdx, #legs)
    if not dest and startIdx > 1 then
        dest, sec, label = scan(1, startIdx - 1)
    end
    return dest, sec, label
end

function TaxiHighlight:FindClassicTaxiButton(destNode)
    if not destNode then return nil, nil, nil end
    local count = (type(_G.NumTaxiNodes) == "function" and tonumber(_G.NumTaxiNodes())) or 0
    if count <= 0 then return nil, nil, nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local slotMap = net and net._lastTaxiSlotNodeID or nil
    for slot = 1, count do
        local tType = type(_G.TaxiNodeGetType) == "function" and _G.TaxiNodeGetType(slot) or nil
        if tType == "REACHABLE" then
            local name = type(_G.TaxiNodeName) == "function" and _G.TaxiNodeName(slot) or nil
            local idMatch = (slotMap and destNode.nodeID ~= nil and slotMap[slot] == destNode.nodeID)
            local nameMatch = (destNode.name and name and name == destNode.name)
            if idMatch or nameMatch then
                local btn = _G["TaxiButton" .. tostring(slot)]
                return btn, slot, name
            end
        end
    end
    return nil, nil, nil
end

function TaxiHighlight:FindRetailFlightPin(destNode)
    if not destNode then return nil, nil, nil end
    local fm = _G.FlightMapFrame
    if not fm or not fm.IsShown or not fm:IsShown() or type(fm.EnumeratePinsByTemplate) ~= "function" then
        return nil, nil, nil
    end
    local ok, iter, s, v = pcall(fm.EnumeratePinsByTemplate, fm, "FlightMap_FlightPointPinTemplate")
    if not ok or type(iter) ~= "function" then
        return nil, nil, nil
    end
    for pin in iter, s, v do
        local data = pin and pin.taxiNodeData
        if type(data) == "table" and data.state ~= (_G.Enum and _G.Enum.FlightPathState and _G.Enum.FlightPathState.Current or 0) then
            local idMatch = (destNode.nodeID ~= nil and data.nodeID == destNode.nodeID)
            local nameMatch = (destNode.name and data.name and data.name == destNode.name)
            if idMatch or nameMatch then
                return pin, data.nodeID, data.name
            end
        end
    end
    return nil, nil, nil
end

local function ApplyBorderRing(f, radius)
    if not f then return false end
    local rad = math.max(11, math.min(20, radius or 13))
    local dia = math.floor(rad * 2 + 8 + 0.5)
    local discDia = math.floor(rad * 2 + 0.5)
    local iconSize = math.max(14, math.floor(rad * 1.45 + 0.5))
    if f.SetSize then f:SetSize(dia, dia) end

    if f.CreateTexture then
        if not f.fillDisc then
            local disc = f:CreateTexture(nil, "ARTWORK", nil, 0)
            if disc then
                if disc.SetTexture then disc:SetTexture(DISC_TEXTURE) end
                if disc.SetBlendMode then disc:SetBlendMode("BLEND") end
                if disc.SetVertexColor then
                    disc:SetVertexColor(FILL_GOLD_COLOR[1], FILL_GOLD_COLOR[2], FILL_GOLD_COLOR[3], FILL_GOLD_COLOR[4])
                end
                if disc.SetPoint then disc:SetPoint("CENTER", f, "CENTER", 0, 0) end
                f.fillDisc = disc
            end
        end
        if f.fillDisc then
            if f.fillDisc.SetSize then f.fillDisc:SetSize(discDia, discDia) end
            if f.fillDisc.Show then f.fillDisc:Show() end
        end

        if not f.badgeIcon then
            local badge = f:CreateTexture(nil, "OVERLAY", nil, 2)
            if badge then
                if badge.SetTexture then badge:SetTexture(FLIGHT_ICON_TEXTURE) end
                if badge.SetTexCoord then badge:SetTexCoord(0, 1, 0, 1) end
                if badge.SetPoint then badge:SetPoint("CENTER", f, "CENTER", 0, 0) end
                f.badgeIcon = badge
            end
        end
        if f.badgeIcon then
            if f.badgeIcon.SetSize then f.badgeIcon:SetSize(iconSize, iconSize) end
            if f.badgeIcon.Show then f.badgeIcon:Show() end
        end
    end

    if f.CreateLine then
        if not f.ringShadowSegs then
            f.ringShadowSegs = {}
            for i = 1, RING_SEGMENTS do
                local sLine = f:CreateLine(nil, "BORDER")
                if sLine then f.ringShadowSegs[i] = sLine end
            end
        end
        if not f.ringSegs then
            f.ringSegs = {}
            for i = 1, RING_SEGMENTS do
                local gLine = f:CreateLine(nil, "OVERLAY", nil, 1)
                if gLine then f.ringSegs[i] = gLine end
            end
        end
        if f.borderRing and f.borderRing.Hide then f.borderRing:Hide() end
        local radQ = math.floor(rad * 10 + 0.5)
        if f._ringRadQ ~= radQ then
            local step = (2 * math.pi) / RING_SEGMENTS
            for i = 1, RING_SEGMENTS do
                local a0 = (i - 1) * step
                local a1 = i * step
                local sx0, sy0 = math.cos(a0) * rad, math.sin(a0) * rad
                local sx1, sy1 = math.cos(a1) * rad, math.sin(a1) * rad
                local sLine = f.ringShadowSegs[i]
                if sLine then
                    if sLine.SetThickness then sLine:SetThickness(4.0) end
                    if sLine.SetColorTexture then
                        sLine:SetColorTexture(RING_SHADOW_COLOR[1], RING_SHADOW_COLOR[2], RING_SHADOW_COLOR[3], RING_SHADOW_COLOR[4])
                    elseif sLine.SetVertexColor then
                        sLine:SetVertexColor(RING_SHADOW_COLOR[1], RING_SHADOW_COLOR[2], RING_SHADOW_COLOR[3], RING_SHADOW_COLOR[4])
                    end
                    if sLine.SetStartPoint then sLine:SetStartPoint("CENTER", f, sx0, sy0) end
                    if sLine.SetEndPoint then sLine:SetEndPoint("CENTER", f, sx1, sy1) end
                    if sLine.Show then sLine:Show() end
                end
                local gLine = f.ringSegs[i]
                if gLine then
                    if gLine.SetThickness then gLine:SetThickness(2.4) end
                    if gLine.SetColorTexture then
                        gLine:SetColorTexture(RING_GOLD_COLOR[1], RING_GOLD_COLOR[2], RING_GOLD_COLOR[3], RING_GOLD_COLOR[4])
                    elseif gLine.SetVertexColor then
                        gLine:SetVertexColor(RING_GOLD_COLOR[1], RING_GOLD_COLOR[2], RING_GOLD_COLOR[3], RING_GOLD_COLOR[4])
                    end
                    if gLine.SetStartPoint then gLine:SetStartPoint("CENTER", f, sx0, sy0) end
                    if gLine.SetEndPoint then gLine:SetEndPoint("CENTER", f, sx1, sy1) end
                    if gLine.Show then gLine:Show() end
                end
            end
            f._ringRadQ = radQ
        else
            for i = 1, RING_SEGMENTS do
                if f.ringShadowSegs[i] and f.ringShadowSegs[i].Show then f.ringShadowSegs[i]:Show() end
                if f.ringSegs[i] and f.ringSegs[i].Show then f.ringSegs[i]:Show() end
            end
        end
        return true
    end

    if f.CreateTexture then
        if not f.borderRing then
            local ring = f:CreateTexture(nil, "OVERLAY", nil, 1)
            if ring then
                if ring.SetTexture then ring:SetTexture("Interface\\AddOns\\ChronoRoute\\Assets\\SpinnerTrack.tga") end
                if ring.SetBlendMode then ring:SetBlendMode("BLEND") end
                if ring.SetVertexColor then
                    ring:SetVertexColor(RING_GOLD_COLOR[1], RING_GOLD_COLOR[2], RING_GOLD_COLOR[3], RING_GOLD_COLOR[4])
                end
                if ring.SetPoint then ring:SetPoint("CENTER", f, "CENTER", 0, 0) end
                f.borderRing = ring
            end
        end
        if f.borderRing then
            local ringDia = math.floor(rad * 2 + 2 + 0.5)
            if f.borderRing.SetSize then f.borderRing:SetSize(ringDia, ringDia) end
            if f.borderRing.Show then f.borderRing:Show() end
            return true
        end
    end
    return f.fillDisc ~= nil
end

function TaxiHighlight:EnsureHighlightFrame(parent)
    local f = self._frame
    if not f and _G.CreateFrame then
        f = _G.CreateFrame("Frame", nil, parent or _G.UIParent)
        if f.EnableMouse then f:EnableMouse(false) end
        if f.SetSize then f:SetSize(32, 32) end
        ApplyBorderRing(f, 13)
        if f.Hide then f:Hide() end
        self._frame = f
    end
    if f and parent and f.GetParent and f:GetParent() ~= parent and f.SetParent then
        f:SetParent(parent)
    end
    return f
end

function TaxiHighlight:EnsureHooks()
    if not self._hookedTaxiFrame and _G.TaxiFrame and type(_G.TaxiFrame.HookScript) == "function" then
        self._hookedTaxiFrame = true
        pcall(_G.TaxiFrame.HookScript, _G.TaxiFrame, "OnHide", function()
            TaxiHighlight:Hide()
        end)
    end
    if not self._hookedFlightMap and _G.FlightMapFrame and type(_G.FlightMapFrame.HookScript) == "function" then
        self._hookedFlightMap = true
        pcall(_G.FlightMapFrame.HookScript, _G.FlightMapFrame, "OnHide", function()
            TaxiHighlight:Hide()
        end)
    end
end

function TaxiHighlight:Hide()
    self._activeSlot = nil
    self._activeNodeID = nil
    self._activeButton = nil
    local f = self._frame
    if f then
        if f.Hide then f:Hide() end
    end
end

function TaxiHighlight:Refresh(originNodeID)
    self:EnsureHooks()
    local destNode = self:GetRecommendedFlightNode(originNodeID)
    if not destNode then
        self:Hide()
        return false
    end
    local targetBtn, slotOrID, hostFrame = nil, nil, nil
    local taxiShown = (_G.TaxiFrame and _G.TaxiFrame.IsShown and _G.TaxiFrame:IsShown() == true)
    local fmShown = (_G.FlightMapFrame and _G.FlightMapFrame.IsShown and _G.FlightMapFrame:IsShown() == true)
    if taxiShown or (not fmShown and type(_G.NumTaxiNodes) == "function") then
        local btn, slot = self:FindClassicTaxiButton(destNode)
        if btn then
            targetBtn, slotOrID, hostFrame = btn, slot, _G.TaxiFrame or btn:GetParent() or btn
        end
    end
    if not targetBtn and fmShown then
        local pin, nodeID = self:FindRetailFlightPin(destNode)
        if pin then
            targetBtn, slotOrID, hostFrame = pin, nodeID, _G.FlightMapFrame
        end
    end
    if not targetBtn then
        self:Hide()
        return false
    end

    local f = self:EnsureHighlightFrame(hostFrame or targetBtn)
    if not f then
        return false
    end
    local btnW = (targetBtn.GetWidth and tonumber(targetBtn:GetWidth())) or 18
    local btnH = (targetBtn.GetHeight and tonumber(targetBtn:GetHeight())) or btnW
    local btnSize = math.max(btnW, btnH)
    ApplyBorderRing(f, math.max(12, math.min(20, (btnSize * 0.55) + 3)))

    local btnLevel = (targetBtn.GetFrameLevel and targetBtn:GetFrameLevel()) or 10
    if f.SetFrameLevel then f:SetFrameLevel(btnLevel + 12) end
    if f.ClearAllPoints then f:ClearAllPoints() end
    if f.SetPoint then f:SetPoint("CENTER", targetBtn, "CENTER", 0, 0) end

    if f.Show then f:Show() end
    self._activeSlot = slotOrID
    self._activeNodeID = destNode.nodeID
    self._activeButton = targetBtn
    return true
end
