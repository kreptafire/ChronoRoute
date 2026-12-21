-- Separate Blizzard-styled banner showing available class questlines with a 3-state golden circle button:
--   interleave (sky-blue "A") -> focus (gold "F") -> off (grey "")
-- Right-click toggles focus directly.
local _, CR = ...
CR = CR or _G.ChronoRoute

local ClassQuestBar = {}
CR.UI.ClassQuestBar = ClassQuestBar

ClassQuestBar._dismissed = false

local function GetMode()
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    if cqp and cqp.GetRouteMode then
        return cqp:GetRouteMode()
    end
    if CR.Config and CR.Config.charDb then
        local m = CR.Config.charDb.classQuestRouteMode
        if m == "off" or m == "interleave" or m == "focus" then return m end
    end
    return "interleave"
end

function ClassQuestBar:GetAvailableList(snapshot, graph)
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    if not cqp or type(cqp.ListAvailableClassQuests) ~= "function" then return {} end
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
        tostring(snapshot.classFile), tostring(snapshot.level), tostring(curMap),
        qx, qy, actCount, actSum, actDoneCount, actObjDoneCount, compCount, tostring(snapshot.faction):len())
    if self._recMemoKey == memoKey and self._recMemoGraph == graph and self._recMemoSnap == snapshot then
        return self._recMemoResult or {}
    end
    local list = cqp:ListAvailableClassQuests(snapshot, graph) or {}
    self._recMemoKey = memoKey
    self._recMemoGraph = graph
    self._recMemoSnap = snapshot
    self._recMemoResult = list
    return list
end

function ClassQuestBar:ApplyMode(nextMode, targetQuestID)
    if nextMode ~= "interleave" and nextMode ~= "focus" and nextMode ~= "off" then
        nextMode = "interleave"
    end
    if CR.Config and CR.Config.Init and not CR.Config.charDb then
        CR.Config:Init()
    end
    local charDb = CR.Config and CR.Config.charDb
    if charDb then
        charDb.classQuestRouteMode = nextMode
    end
    if CR.Config and CR.Config.Set then
        CR.Config:Set("includeClassQuests", nextMode ~= "off")
    end
    if nextMode == "focus" then
        local qID = targetQuestID or (self._currentRec and self._currentRec.questID)
        if qID and CR.Config and CR.Config.SetAutoPriorityQuestID then
            CR.Config:SetAutoPriorityQuestID(qID, "class_focus")
        end
    elseif charDb and charDb.autoPriorityKind == "class_focus" and CR.Config and CR.Config.ClearAutoPriorityQuestID then
        CR.Config:ClearAutoPriorityQuestID()
    end
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("class_quest_mode_" .. nextMode, true)
    end
    if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
    return nextMode
end

function ClassQuestBar:CycleMode(rec)
    local cur = GetMode()
    local nextMode = (cur == "interleave") and "focus" or ((cur == "focus") and "off" or "interleave")
    return self:ApplyMode(nextMode, rec and rec.questID)
end

function ClassQuestBar:ToggleFocus(rec)
    local cur = GetMode()
    local nextMode = (cur == "focus") and "interleave" or "focus"
    return self:ApplyMode(nextMode, rec and rec.questID)
end

function ClassQuestBar:Dismiss()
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

local function UpdateTriStateRouteButton(routeBtn, mode)
    if not routeBtn then return end
    if routeBtn.SetAlpha then routeBtn:SetAlpha(1.0) end
    if routeBtn.icon and routeBtn.icon.SetVertexColor then
        if mode == "focus" then
            routeBtn.icon:SetVertexColor(1.0, 0.85, 0.15)
        elseif mode == "interleave" then
            routeBtn.icon:SetVertexColor(0.35, 0.78, 1.0)
        else
            routeBtn.icon:SetVertexColor(0.55, 0.55, 0.55)
        end
    end
    if routeBtn.badgeTxt and routeBtn.badgeTxt.SetText then
        if mode == "focus" then
            routeBtn.badgeTxt:SetText("F")
            if routeBtn.badgeTxt.SetTextColor then routeBtn.badgeTxt:SetTextColor(1.0, 0.90, 0.30) end
        elseif mode == "interleave" then
            routeBtn.badgeTxt:SetText("A")
            if routeBtn.badgeTxt.SetTextColor then routeBtn.badgeTxt:SetTextColor(0.55, 0.90, 1.0) end
        else
            routeBtn.badgeTxt:SetText("")
        end
    end
end

function ClassQuestBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteClassQuestBanner", _G.UIParent)
    f:SetSize(240, 56)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteClassQuestHeader", "Class Quests", function()
        ClassQuestBar:Dismiss()
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = S.CreateAlertBody(f, header, "ChronoRouteClassQuestBody")
    f.body = body

    local btn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteClassQuestBannerBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Book_11",
        infoColor = { 0.55, 0.85, 1.0 },
        textRightPad = -4,
    })
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -30, 3)

    btn:SetScript("OnClick", function()
        local list = ClassQuestBar._currentList
        if list and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleClassQuestPopup then
            CR.UI.InfoPopups:ToggleClassQuestPopup(list)
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
        local rec = ClassQuestBar._currentRec
        if _G.GameTooltip and rec then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(rec.name or "Class Quest", 1.0, 0.85, 0.25)
            if rec.tip then
                _G.GameTooltip:AddLine(rec.tip, 0.9, 0.9, 0.9, true)
            end
            _G.GameTooltip:AddLine("Click to view all available class quests. Use the circle button to cycle Interleave (A) / Focus (F) / Off.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    local routeBtn = S.CreateCircularRouteButton(body, "ChronoRouteClassQuestRouteBtn", 6)
    routeBtn:SetPoint("RIGHT", body, "RIGHT", -5, 0)
    if routeBtn.RegisterForClicks then
        routeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    local badgeTxt = routeBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    badgeTxt:SetPoint("CENTER", routeBtn, "CENTER", 0, 0)
    routeBtn.badgeTxt = badgeTxt

    routeBtn:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            ClassQuestBar:ToggleFocus(ClassQuestBar._currentRec)
        else
            ClassQuestBar:CycleMode(ClassQuestBar._currentRec)
        end
    end)
    routeBtn:SetScript("OnEnter", function(selfBtn)
        local mode = GetMode()
        local label = (mode == "focus" and "Focus (F)") or (mode == "interleave" and "Interleave (A)") or "Off"
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Class Quest Routing: " .. label, 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine("Left-click: Cycle Interleave (A) -> Focus (F) -> Off.\nRight-click: Toggle Focus directly.", 1, 1, 1, true)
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

function ClassQuestBar:AnchorBelow(anchorFrame, explicitWidth, yOffset)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, nil, yOffset)
end

function ClassQuestBar:Refresh(anchorFrame, snapshot, graph, explicitWidth, yOffset)
    local S = CR.UI.Shared
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth, yOffset) end

    if self._dismissed or (CR.Config and CR.Config.Get and CR.Config:Get("showClassQuestBanner") == false) then
        self._currentRec, self._currentList = nil, nil
        S.HideAlertFrame(self, f)
        return 0
    end

    local list = self:GetAvailableList(snapshot, graph)
    local rec = list and list[1] or nil
    self._currentList = list
    self._currentRec = rec
    if not rec then
        S.HideAlertFrame(self, f)
        return 0
    end

    local mode = GetMode()
    local headerText = (mode == "focus" and "Class Quest (Focus)")
        or (mode == "interleave" and "Class Quests")
        or "Class Quests (Off)"
    local title = rec.name or ("Quest " .. tostring(rec.questID))
    local locPart = rec.mapName or (rec.sameContinent == false and "Other continent") or "Nearby"
    if rec.distanceYards and rec.distanceYards > 0 then
        locPart = string.format("%s · %dy", locPart, math.floor(rec.distanceYards + 0.5))
    end
    local modeTag = (mode == "focus" and "Focus · ") or (mode == "interleave" and "Auto · ") or "Off · "
    local extra = (#list > 1) and string.format(" (+%d more)", #list - 1) or ""
    local info = modeTag .. locPart .. extra

    local totalH = 62
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({
        headerText, title, info, mode, tostring(anchorFrame), tostring(w), tostring(yOffset or -3)
    }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or (totalH + 3)
    end

    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end
    f.button.titleTxt:SetText(title)
    f.button.infoTxt:SetText(info)
    UpdateTriStateRouteButton(f.routeBtn, mode)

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
