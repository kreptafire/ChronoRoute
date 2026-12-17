-- Non-disruptive Class Trainer notification bar anchored below VendorAlertBar (or TrackerDock stack).
-- Prompts when even-level spells are due (Lv 2, 4, ..., 56, 58, 60); clicking toggles fast-path detour.
local _, CR = ...
CR = CR or _G.ChronoRoute

local ClassTrainerAlertBar = {}
CR.UI = CR.UI or {}
CR.UI.ClassTrainerAlertBar = ClassTrainerAlertBar

local function FormatEta(sec)
    if type(sec) ~= "number" or sec <= 0 or sec >= math.huge then return nil end
    local s = math.floor(sec + 0.5)
    if s >= 60 then
        return string.format("~%dm%ds", math.floor(s / 60), s % 60)
    end
    return string.format("~%ds", s)
end

local function FormatTrainerRowText(node, detourActive)
    local tName = node.trainerName or "Class Trainer"
    local dueLvl = node.dueLevel or 0
    local title
    if detourActive then
        title = "Routing: " .. tName
    elseif node.inVicinity then
        title = string.format("Nearby — Train Lv %d: %s", dueLvl, tName)
    else
        title = string.format("Train Skills (Lv %d) — %s", dueLvl, tName)
    end

    local parts = {}
    if node.zoneName and node.zoneName ~= "" then
        parts[#parts + 1] = node.zoneName
    end
    if type(node.distanceYards) == "number" and node.distanceYards < math.huge then
        parts[#parts + 1] = math.floor(node.distanceYards + 0.5) .. "y"
    else
        local eta = FormatEta(node.travelSeconds)
        local lbl = type(node.travelLabel) == "string" and node.travelLabel or ""
        local isTeleport = (node.travelMode == "teleport_moonglade" or node.travelMode == "teleport" or node.travelMode == "item_teleport")
            or lbl:match("^Cast Teleport:") ~= nil
            or lbl:match("^Use ") ~= nil
        local isHearth = (node.travelMode == "hearth")
            or lbl:match("^Use Hearthstone") ~= nil
            or lbl:match("^Cast Astral Recall") ~= nil
        if isTeleport then
            parts[#parts + 1] = eta and ("Teleport (" .. eta .. ")") or "Teleport"
        elseif isHearth then
            parts[#parts + 1] = eta and ("Hearth (" .. eta .. ")") or "Hearth"
        elseif eta then
            parts[#parts + 1] = eta
        end
    end
    local summary = table.concat(parts, " · ")
    local action = detourActive and "Click to resume" or "Click to route"
    local info = (summary ~= "" and (summary .. " — " .. action)) or action
    return title, info
end

local function HideAlertFrame(self, f)
    if self._lastFrame ~= f or self._lastVisible ~= false then
        f:Hide()
        self._lastFrame = f
        self._lastVisible = false
        self._lastRenderSig = "hidden"
        self._lastHeight = 0
    end
end

function ClassTrainerAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteClassTrainerAlertBar", _G.UIParent)
    f:SetSize(240, 62)

    local ok, header = pcall(_G.CreateFrame, "Frame", "ChronoRouteClassTrainerAlertHeader", f, "ObjectiveTrackerContainerHeaderTemplate")
    if not ok or not header then
        header = _G.CreateFrame("Frame", "ChronoRouteClassTrainerAlertHeader", f)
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
        header.Text:SetText("Class Trainer")
        header.Text:SetJustifyH("LEFT")
    end
    if header.MinimizeButton then
        header.MinimizeButton:Hide()
    end

    local closeBtn = _G.CreateFrame("Button", nil, header, "UIPanelCloseButton")
    closeBtn:SetSize(18, 18)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
    closeBtn:SetScript("OnClick", function()
        local ctr = CR.Automation and CR.Automation.ClassTrainerRouting
        if ctr then
            if ctr.IsDetourActive and ctr:IsDetourActive() and ctr.CancelTrainerDetour then
                ctr:CancelTrainerDetour()
            elseif ctr.DismissLevel then
                local node = ClassTrainerAlertBar._currentNode
                ctr:DismissLevel(node and node.dueLevel)
            end
        end
        if ClassTrainerAlertBar.frame and ClassTrainerAlertBar.frame.Hide then
            ClassTrainerAlertBar.frame:Hide()
            ClassTrainerAlertBar._lastVisible = false
            ClassTrainerAlertBar._lastRenderSig = "hidden"
            ClassTrainerAlertBar._lastHeight = 0
        end
        if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = _G.CreateFrame("Frame", "ChronoRouteClassTrainerAlertBody", f, "BackdropTemplate")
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

    local btn = _G.CreateFrame("Button", "ChronoRouteClassTrainerAlertBtn", body)
    btn:SetHeight(32)
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -3)
    if btn.EnableMouse then btn:EnableMouse(true) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
    if btn.SetFrameLevel then btn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", btn, "LEFT", 4, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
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
    infoTxt:SetTextColor(0.55, 0.85, 1.00)
    btn.infoTxt = infoTxt

    btn:SetScript("OnClick", function()
        local ctr = CR.Automation and CR.Automation.ClassTrainerRouting
        if not ctr then return end
        if ctr.IsDetourActive and ctr:IsDetourActive() and ctr.CancelTrainerDetour then
            ctr:CancelTrainerDetour()
        elseif ctr.RequestTrainerDetour then
            ctr:RequestTrainerDetour()
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and ClassTrainerAlertBar._currentNode then
            local node = ClassTrainerAlertBar._currentNode
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(string.format("%s (%s)", tostring(node.trainerName or "Class Trainer"), tostring(node.zoneName or "City")))
            _G.GameTooltip:AddLine(string.format("New spells available at level %d.", node.dueLevel or 0), 0.55, 0.85, 1.00, true)
            if node.travelLabel and node.travelLabel ~= "" then
                _G.GameTooltip:AddLine("Route uses: " .. node.travelLabel, 1, 0.85, 0.30, true)
            end
            _G.GameTooltip:AddLine("Click to route to this class trainer; automatically resumes your quest route after closing the trainer window.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)

    f.button = btn
    f.trainerBtn = btn
    f:Hide()
    self.frame = f
    return f
end

function ClassTrainerAlertBar:AnchorBelow(anchorFrame, explicitWidth)
    if not anchorFrame then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingAnchor = anchorFrame
        self._pendingWidth = explicitWidth
        return
    end
    local f = self:EnsureFrame()
    if not f then return end
    local w = explicitWidth or (anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    if self._lastFrame == f and self._lastAnchor == anchorFrame and self._lastAnchorWidth == w then
        return
    end
    self._lastFrame = f
    self._lastAnchor = anchorFrame
    self._lastAnchorWidth = w
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, -3)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, -3)
    if type(w) == "number" and w > 0 then
        if f.SetWidth then f:SetWidth(w) end
        if f.header and f.header.SetWidth then
            f.header:SetWidth(w)
        end
    end
end

function ClassTrainerAlertBar:Refresh(anchorFrame, snapshot, plan, explicitWidth)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

    if CR.Config and CR.Config.Get
        and (CR.Config:Get("showClassTrainerBanner") == false or CR.Config:Get("autoTrainSkills") == false)
    then
        self._currentNode, self._currentSig = nil, nil
        HideAlertFrame(self, f)
        return 0
    end

    local ctr = CR.Automation and CR.Automation.ClassTrainerRouting
    if not ctr or type(ctr.GetBannerRecommendation) ~= "function" then
        self._currentNode, self._currentSig = nil, nil
        HideAlertFrame(self, f)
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

    local node, sig, active = ctr:GetBannerRecommendation(snapshot, plan, skippedNodes, CR.Navigation and CR.Navigation.TravelOracle)
    self._currentNode, self._currentSig = node, sig

    if not node then
        HideAlertFrame(self, f)
        return 0
    end

    local btn = f.trainerBtn or f.button
    local title, info = FormatTrainerRowText(node, active)
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        tostring(sig),
        active and "1" or "0",
        title,
        info,
        tostring(anchorFrame),
        tostring(w),
    }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or 65
    end

    local btnH = 32
    if btn then
        btn.titleTxt:SetText(title)
        btn.infoTxt:SetText(info)
        local tH = btn.titleTxt.GetStringHeight and btn.titleTxt:GetStringHeight() or 0
        local iH = btn.infoTxt.GetStringHeight and btn.infoTxt:GetStringHeight() or 0
        if type(tH) == "number" and type(iH) == "number" and tH > 0 and iH > 0 then
            local textH = tH + iH
            if textH > 28 then
                btnH = math.ceil(textH + 6)
            end
        end
        if btn.SetHeight then btn:SetHeight(btnH) end
        if btn.Show then btn:Show() end
    end

    local totalH = math.max(62, btnH + 30)
    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
