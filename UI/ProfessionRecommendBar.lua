-- Separate Blizzard-styled banner recommending profession quests & letting players toggle interleave routing.
local _, CR = ...
CR = CR or _G.ChronoRoute

local ProfessionRecommendBar = {}
CR.UI.ProfessionRecommendBar = ProfessionRecommendBar

ProfessionRecommendBar._dismissed = false

function ProfessionRecommendBar:GetRecommendations(snapshot, graph)
    local pp = CR.Solver and CR.Solver.ProfessionPlanner
    if not pp or type(pp.ListRecommendations) ~= "function" then return {} end
    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    graph = graph or (CR.currentPlan and CR.currentPlan.graph)

    local actCount, actSum, actDoneCount, actObjDoneCount = 0, 0, 0, 0
    if type(snapshot.activeQuests) == "table" then
        for qID, aq in pairs(snapshot.activeQuests) do
            actCount = actCount + 1
            if type(qID) == "number" then actSum = actSum + qID end
            if type(aq) == "table" then
                if aq.isComplete == true then actDoneCount = actDoneCount + 1 end
                if type(aq.objectives) == "table" then
                    for _, ob in ipairs(aq.objectives) do
                        if ob and ob.finished == true then actObjDoneCount = actObjDoneCount + 1 end
                    end
                end
            end
        end
    end
    local compCount = 0
    if type(snapshot.completedQuests) == "table" then
        for _, v in pairs(snapshot.completedQuests) do
            if v then compCount = compCount + 1 end
        end
    end
    local skillSig = 0
    if type(snapshot.skills) == "table" then
        for k, v in pairs(snapshot.skills) do
            if type(v) == "number" then
                skillSig = skillSig + v + (type(k) == "number" and k or 0)
            end
        end
    end
    local pPos = snapshot.position
    local curMap = pPos and pPos.uiMapID or 0
    local qx, qy = 0, 0
    if pPos and type(pPos.x) == "number" and type(pPos.y) == "number" then
        if pPos.coordSpace == "map" then
            qx, qy = math.floor(pPos.x * 10), math.floor(pPos.y * 10)
        else
            qx, qy = math.floor(pPos.x / 20), math.floor(pPos.y / 20)
        end
    end
    local memoKey = string.format("%s|%s|%s|%d|%d|%d|%d|%d|%d|%d|%d",
        tostring(snapshot.level), tostring(snapshot.faction), tostring(curMap),
        qx, qy, actCount, actSum, actDoneCount, actObjDoneCount, compCount, skillSig)
    if self._recMemoKey == memoKey and self._recMemoGraph == graph and self._recMemoSnap == snapshot then
        return self._recMemoResult or {}
    end
    local list = pp:ListRecommendations(snapshot, graph) or {}
    self._recMemoKey = memoKey
    self._recMemoGraph = graph
    self._recMemoSnap = snapshot
    self._recMemoResult = list
    return list
end

function ProfessionRecommendBar:ToggleInterleave()
    local cur = (CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions") == true)
    local nextVal = not cur
    if CR.Config and CR.Config.Set then
        CR.Config:Set("includeProfessions", nextVal)
    end
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("prof_banner_toggle", true)
    end
    if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
    return nextVal
end

function ProfessionRecommendBar:Dismiss()
    self._dismissed = true
    if self.frame and self.frame.Hide then
        if (_G.InCombatLockdown and _G.InCombatLockdown() == true) and self.frame.IsProtected and self.frame:IsProtected() then
            self._pendingCombatRefresh = true
            return
        end
        self.frame:Hide()
    end
    if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
end

function ProfessionRecommendBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteProfessionBanner", _G.UIParent)
    f:SetSize(240, 56)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteProfessionHeader", "Recommended Professions", function()
        ProfessionRecommendBar:Dismiss()
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = S.CreateAlertBody(f, header, "ChronoRouteProfessionBody")
    f.body = body

    local btn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteProfessionBannerBtn",
        iconTexture = "Interface\\Icons\\Trade_BlackSmithing",
        infoColor = { 0.55, 0.85, 1.0 },
        textRightPad = -4,
    })
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -30, 3)

    btn:SetScript("OnClick", function()
        local recs = ProfessionRecommendBar._currentList
        if recs and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleProfessionPopup then
            CR.UI.InfoPopups:ToggleProfessionPopup(recs)
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
        local rec = ProfessionRecommendBar._currentRec
        if _G.GameTooltip and rec then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(string.format("%s — %s", rec.profName or "Profession", rec.name or "Quest"), 1.0, 0.85, 0.25)
            if rec.tip then
                _G.GameTooltip:AddLine(rec.tip, 0.9, 0.9, 0.9, true)
            end
            _G.GameTooltip:AddLine("Click to inspect recommended profession quests. Use the circle button on the right to interleave them into Auto routing.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    local routeBtn = S.CreateCircularRouteButton(body, "ChronoRouteProfessionRouteBtn", 6)
    routeBtn:SetPoint("RIGHT", body, "RIGHT", -5, 0)
    routeBtn:SetScript("OnClick", function()
        ProfessionRecommendBar:ToggleInterleave()
    end)
    routeBtn:SetScript("OnEnter", function(selfBtn)
        local active = (CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions") == true)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(active and "Profession Interleave: ON" or "Profession Interleave: OFF", 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine(active
                and "Click to stop interleaving profession quests in Auto routing."
                or "Click to interleave eligible profession quests into Auto routing.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    routeBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    f.button = btn
    f.routeBtn = routeBtn
    f:Hide()
    self.frame = f
    return f
end

function ProfessionRecommendBar:AnchorBelow(anchorFrame, explicitWidth, yOffset)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, nil, yOffset)
end

function ProfessionRecommendBar:Refresh(anchorFrame, snapshot, graph, explicitWidth, yOffset)
    local S = CR.UI.Shared
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth, yOffset) end

    if self._dismissed or (CR.Config and CR.Config.Get and CR.Config:Get("showProfessionBanner") == false) then
        self._currentRec, self._currentList = nil, nil
        S.HideAlertFrame(self, f)
        return 0
    end

    local list = self:GetRecommendations(snapshot, graph)
    local rec = list and list[1] or nil
    self._currentList = list
    self._currentRec = rec
    if not rec then
        S.HideAlertFrame(self, f)
        return 0
    end

    local active = (CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions") == true)
    local headerText = active and "Professions (Interleaved)" or "Recommended Professions"
    local title = string.format("%s: %s", rec.profName or "Prof", rec.name or ("Quest " .. tostring(rec.questID)))
    local locPart = rec.mapName or (rec.sameContinent == false and "Other continent") or "Nearby"
    if rec.distanceYards and rec.distanceYards > 0 then
        locPart = string.format("%s · %dy", locPart, math.floor(rec.distanceYards + 0.5))
    end
    local extra = (#list > 1) and string.format(" (+%d more)", #list - 1) or ""
    local info = (active and "Interleaved · " or "Off · ") .. locPart .. extra

    local totalH = 62
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        headerText, title, info, active and "1" or "0", tostring(anchorFrame), tostring(w), tostring(yOffset or -3)
    }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or (totalH + 3)
    end

    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end
    f.button.titleTxt:SetText(title)
    f.button.infoTxt:SetText(info)
    S.UpdateRouteButtonColor(f.routeBtn, active)

    if (_G.InCombatLockdown and _G.InCombatLockdown() == true) and f.IsProtected and f:IsProtected() then
        self._pendingCombatRefresh = true
        return self._lastHeight or (totalH + 3)
    end
    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
