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

function ClassTrainerAlertBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteClassTrainerAlertBar", _G.UIParent)
    f:SetSize(240, 62)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteClassTrainerAlertHeader", "Class Trainer", function()
        local ctr = CR.Automation and CR.Automation.ClassTrainerRouting
        if ctr then
            if ctr.IsDetourActive and ctr:IsDetourActive() and ctr.CancelTrainerDetour then
                ctr:CancelTrainerDetour()
            elseif ctr.DismissLevel then
                local node = ClassTrainerAlertBar._currentNode
                ctr:DismissLevel(node and node.dueLevel)
            end
        end
        if ClassTrainerAlertBar.frame then
            S.HideAlertFrame(ClassTrainerAlertBar, ClassTrainerAlertBar.frame)
        end
        if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = S.CreateAlertBody(f, header, "ChronoRouteClassTrainerAlertBody")
    f.body = body

    local btn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteClassTrainerAlertBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Book_09",
        infoColor = { 0.55, 0.85, 1.00 },
        height = 32,
        textRightPad = -4,
    })
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -4, -3)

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

function ClassTrainerAlertBar:AnchorBelow(anchorFrame, explicitWidth, yOffset)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, nil, yOffset)
end

function ClassTrainerAlertBar:Refresh(anchorFrame, snapshot, plan, explicitWidth, yOffset)
    local S = CR.UI.Shared
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth, yOffset) end

    if CR.Config and CR.Config.Get
        and (CR.Config:Get("showClassTrainerBanner") == false or CR.Config:Get("autoTrainSkills") == false)
    then
        self._currentNode, self._currentSig = nil, nil
        S.HideAlertFrame(self, f)
        return 0
    end

    local ctr = CR.Automation and CR.Automation.ClassTrainerRouting
    if not ctr or type(ctr.GetBannerRecommendation) ~= "function" then
        self._currentNode, self._currentSig = nil, nil
        S.HideAlertFrame(self, f)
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
        S.HideAlertFrame(self, f)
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
        tostring(yOffset or -3),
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
