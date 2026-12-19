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

local function FormatEtaShort(sec)
    if type(sec) ~= "number" or sec <= 0 or sec == math.huge then
        return nil
    end
    local r = math.floor(sec + 0.5)
    if r >= 60 then
        local m = math.floor(r / 60)
        local s = r % 60
        if s >= 15 then
            return string.format("~%dm%ds", m, s)
        end
        return string.format("~%dm", m)
    end
    return string.format("~%ds", r)
end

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

function TaxiHighlight:EnsureHighlightFrame(parent)
    local f = self._frame
    if not f and _G.CreateFrame then
        f = _G.CreateFrame("Frame", nil, parent or _G.UIParent)
        if f.EnableMouse then f:EnableMouse(false) end
        if f.SetSize then f:SetSize(44, 44) end

        if f.CreateTexture then
            local glow = f:CreateTexture(nil, "OVERLAY")
            if glow then
                if glow.SetTexture then glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border") end
                if glow.SetBlendMode then glow:SetBlendMode("ADD") end
                if glow.SetVertexColor then glow:SetVertexColor(1.0, 0.84, 0.14, 0.95) end
                if glow.SetSize then glow:SetSize(44, 44) end
                if glow.SetPoint then glow:SetPoint("CENTER", f, "CENTER", 0, 0) end
                f.glow = glow
            end
            local ring = f:CreateTexture(nil, "OVERLAY")
            if ring then
                if ring.SetTexture then ring:SetTexture("Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga") end
                if ring.SetVertexColor then ring:SetVertexColor(1.0, 0.86, 0.22, 0.35) end
                if ring.SetSize then ring:SetSize(28, 28) end
                if ring.SetPoint then ring:SetPoint("CENTER", f, "CENTER", 0, 0) end
                f.ring = ring
            end
        end

        if f.CreateAnimationGroup and f.glow then
            local okAG, ag = pcall(f.glow.CreateAnimationGroup, f.glow)
            if okAG and ag then
                if ag.SetLooping then ag:SetLooping("REPEAT") end
                if ag.CreateAnimation then
                    local sUp = ag:CreateAnimation("Scale")
                    if sUp then
                        if sUp.SetScale then sUp:SetScale(1.28, 1.28) end
                        if sUp.SetDuration then sUp:SetDuration(0.65) end
                        if sUp.SetOrder then sUp:SetOrder(1) end
                        if sUp.SetSmoothing then sUp:SetSmoothing("IN_OUT") end
                    end
                    local sDn = ag:CreateAnimation("Scale")
                    if sDn then
                        if sDn.SetScale then sDn:SetScale(1 / 1.28, 1 / 1.28) end
                        if sDn.SetDuration then sDn:SetDuration(0.65) end
                        if sDn.SetOrder then sDn:SetOrder(2) end
                        if sDn.SetSmoothing then sDn:SetSmoothing("IN_OUT") end
                    end
                    local aUp = ag:CreateAnimation("Alpha")
                    if aUp then
                        if aUp.SetFromAlpha then aUp:SetFromAlpha(0.65) end
                        if aUp.SetToAlpha then aUp:SetToAlpha(1.0) end
                        if aUp.SetDuration then aUp:SetDuration(0.65) end
                        if aUp.SetOrder then aUp:SetOrder(1) end
                    end
                    local aDn = ag:CreateAnimation("Alpha")
                    if aDn then
                        if aDn.SetFromAlpha then aDn:SetFromAlpha(1.0) end
                        if aDn.SetToAlpha then aDn:SetToAlpha(0.65) end
                        if aDn.SetDuration then aDn:SetDuration(0.65) end
                        if aDn.SetOrder then aDn:SetOrder(2) end
                    end
                end
                f.pulse = ag
            end
        end

        local pill = _G.CreateFrame("Frame", nil, f)
        if pill then
            if pill.EnableMouse then pill:EnableMouse(false) end
            if pill.SetSize then pill:SetSize(110, 18) end
            if pill.CreateTexture then
                local bg = pill:CreateTexture(nil, "BACKGROUND")
                if bg then
                    if bg.SetColorTexture then bg:SetColorTexture(0.06, 0.05, 0.03, 0.90) end
                    if bg.SetAllPoints then bg:SetAllPoints(pill) end
                    pill.bg = bg
                end
                local borderTop = pill:CreateTexture(nil, "BORDER")
                if borderTop then
                    if borderTop.SetColorTexture then borderTop:SetColorTexture(1.0, 0.84, 0.20, 0.90) end
                    if borderTop.SetHeight then borderTop:SetHeight(1) end
                    if borderTop.SetPoint then
                        borderTop:SetPoint("TOPLEFT", pill, "TOPLEFT", 0, 0)
                        borderTop:SetPoint("TOPRIGHT", pill, "TOPRIGHT", 0, 0)
                    end
                end
                local borderBot = pill:CreateTexture(nil, "BORDER")
                if borderBot then
                    if borderBot.SetColorTexture then borderBot:SetColorTexture(1.0, 0.84, 0.20, 0.90) end
                    if borderBot.SetHeight then borderBot:SetHeight(1) end
                    if borderBot.SetPoint then
                        borderBot:SetPoint("BOTTOMLEFT", pill, "BOTTOMLEFT", 0, 0)
                        borderBot:SetPoint("BOTTOMRIGHT", pill, "BOTTOMRIGHT", 0, 0)
                    end
                end
            end
            if pill.CreateFontString then
                local lbl = pill:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                if lbl then
                    if lbl.SetPoint then lbl:SetPoint("CENTER", pill, "CENTER", 0, 0) end
                    if lbl.SetTextColor then lbl:SetTextColor(1.0, 0.84, 0.30, 1.0) end
                    pill.label = lbl
                end
            end
            f.pill = pill
        end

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
        if f.pulse and f.pulse.Stop then pcall(f.pulse.Stop, f.pulse) end
        if f.Hide then f:Hide() end
    end
end

function TaxiHighlight:Refresh(originNodeID)
    self:EnsureHooks()
    local destNode, etaSec = self:GetRecommendedFlightNode(originNodeID)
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
    local btnLevel = (targetBtn.GetFrameLevel and targetBtn:GetFrameLevel()) or 10
    if f.SetFrameLevel then f:SetFrameLevel(btnLevel + 12) end
    if f.ClearAllPoints then f:ClearAllPoints() end
    if f.SetPoint then f:SetPoint("CENTER", targetBtn, "CENTER", 0, 0) end

    if f.pill then
        local etaStr = FormatEtaShort(etaSec)
        local txt = etaStr and ("★ Fly Here (" .. etaStr .. ")") or "★ Fly Here"
        if f.pill.label and f.pill.label.SetText then
            f.pill.label:SetText(txt)
            local sw = f.pill.label.GetStringWidth and f.pill.label:GetStringWidth() or nil
            if f.pill.SetWidth then
                f.pill:SetWidth(math.max(76, (sw and (sw + 14)) or (#txt * 6.5 + 14)))
            end
        end
        local placeBelow = false
        if hostFrame and hostFrame.GetTop and targetBtn.GetTop then
            local hTop = hostFrame:GetTop()
            local bTop = targetBtn:GetTop()
            if type(hTop) == "number" and type(bTop) == "number" and (hTop - bTop) < 28 then
                placeBelow = true
            end
        end
        if f.pill.ClearAllPoints then f.pill:ClearAllPoints() end
        if f.pill.SetPoint then
            if placeBelow then
                f.pill:SetPoint("TOP", f, "BOTTOM", 0, -2)
            else
                f.pill:SetPoint("BOTTOM", f, "TOP", 0, 2)
            end
        end
        if f.pill.Show then f.pill:Show() end
    end

    if f.Show then f:Show() end
    if f.pulse and f.pulse.Play then pcall(f.pulse.Play, f.pulse) end
    self._activeSlot = slotOrID
    self._activeNodeID = destNode.nodeID
    self._activeButton = targetBtn
    return true
end
