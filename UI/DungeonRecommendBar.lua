-- Separate Blizzard-styled banner recommending level-relevant dungeons without polluting Auto Leveling.
local _, CR = ...
CR = CR or _G.ChronoRoute

local DungeonRecommendBar = {}
CR.UI.DungeonRecommendBar = DungeonRecommendBar

DungeonRecommendBar._dismissed = false

function DungeonRecommendBar:FindNextSuggestedDungeon(snapshot, graph, allowSingleMissing, precomputedList)
    local dp = CR.Solver and CR.Solver.DungeonPrep
    if not dp or type(dp.ListDungeons) ~= "function" then return nil end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    graph = graph or (CR.currentPlan and CR.currentPlan.graph)

    local list = precomputedList or dp:ListDungeons(snapshot, graph, { includeAll = false })
    local bestActive = nil
    local bestMissing = nil
    local bestSingle = nil
    for _, d in ipairs(list) do
        if d.relevant ~= false then
            if (d.activeCount or 0) > 0 then
                if not bestActive or d.activeCount > bestActive.activeCount then
                    bestActive = d
                end
            elseif (d.missingCount or 0) >= 2 and not bestMissing then
                bestMissing = d
            elseif allowSingleMissing and (d.missingCount or 0) >= 1 and not bestSingle then
                bestSingle = d
            end
        end
    end
    return bestActive or bestMissing or bestSingle
end

function DungeonRecommendBar:GetRecommendedDungeon(snapshot, graph)
    if self._dismissed then return nil end
    if CR.Config and CR.Config.Get and CR.Config:Get("showDungeonBanner") == false then
        return nil
    end
    local dp = CR.Solver and CR.Solver.DungeonPrep
    if not dp or type(dp.ListDungeons) ~= "function" then return nil end

    snapshot = snapshot or CR.lastSnapshot
        or (CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    graph = graph or (CR.currentPlan and CR.currentPlan.graph)

    local curMode = (CR.Config and CR.Config.Get and CR.Config:Get("mode")) or "auto"
    local selectedID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
    local actCount, actSum = 0, 0
    if type(snapshot.activeQuests) == "table" then
        for qID in pairs(snapshot.activeQuests) do
            actCount = actCount + 1
            if type(qID) == "number" then actSum = actSum + qID end
        end
    end
    local compCount = 0
    if type(snapshot.completedQuests) == "table" then
        for _, v in pairs(snapshot.completedQuests) do
            if v then compCount = compCount + 1 end
        end
    end
    local repSig = ""
    if type(snapshot.reputations) == "table" then
        repSig = tostring(snapshot.reputations[576] or "") .. ":" .. tostring(snapshot.reputations[2747] or "")
    end
    local memoKey = string.format("%s|%s|%s|%s|%d|%d|%d|%s",
        tostring(curMode), tostring(selectedID), tostring(snapshot.level),
        tostring(snapshot.faction), actCount, actSum, compCount, repSig)
    if self._recMemoKey == memoKey and self._recMemoGraph == graph and self._recMemoSnap == snapshot then
        return self._recMemoResult
    end

    local list = dp:ListDungeons(snapshot, graph, { includeAll = (curMode == "dungeon_prep") })
    local result = nil
    if selectedID and (curMode == "dungeon_prep" or curMode == "target") then
        for _, d in ipairs(list) do
            if d.id == selectedID then
                local copy = {}
                for k, v in pairs(d) do copy[k] = v end
                copy.isActiveFocus = (curMode == "dungeon_prep")
                result = copy
                break
            end
        end
    end
    if not result then
        result = self:FindNextSuggestedDungeon(snapshot, graph, curMode == "dungeon_prep" and not selectedID, list)
    end
    self._recMemoKey = memoKey
    self._recMemoGraph = graph
    self._recMemoSnap = snapshot
    self._recMemoResult = result
    return result
end

function DungeonRecommendBar:ActivateRecommended(rec)
    if not rec or not rec.id then return false end
    if CR.SelectDungeonPrep then
        return CR:SelectDungeonPrep(rec.id, rec.name, "dungeon_banner_click")
    end
    if CR.Config then
        CR.Config:Set("selectedDungeonID", rec.id)
        CR.Config:Set("mode", "dungeon_prep")
    end
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("dungeon_banner_click", true)
    end
    return true
end

function DungeonRecommendBar:Dismiss()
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

function DungeonRecommendBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteDungeonBanner", _G.UIParent)
    f:SetSize(240, 56)

    local header, closeBtn = S.CreateAlertHeader(f, "ChronoRouteDungeonHeader", "Recommended Dungeon", function()
        DungeonRecommendBar:Dismiss()
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = S.CreateAlertBody(f, header, "ChronoRouteDungeonBody")
    f.body = body

    local btn = S.CreateAlertRowButton(body, {
        name = "ChronoRouteDungeonBannerBtn",
        iconTexture = "Interface\\Icons\\INV_Misc_Map_01",
        infoColor = { 0.55, 0.85, 1.0 },
        textRightPad = -4,
    })
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -30, 3)

    btn:SetScript("OnClick", function()
        if DungeonRecommendBar._isSelectPrompt then
            if CR.UI and CR.UI.RoutePickerPanel and CR.UI.RoutePickerPanel.ShowDungeons then
                CR.UI.RoutePickerPanel:ShowDungeons()
            end
            return
        end
        local rec = DungeonRecommendBar._currentRec
        if rec and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleDungeonPopup then
            CR.UI.InfoPopups:ToggleDungeonPopup(rec)
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and DungeonRecommendBar._isSelectPrompt then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Select New Dungeon", 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine("Click to open the Dungeons picker and choose another dungeon.", 1, 1, 1, true)
            _G.GameTooltip:Show()
            return
        end
        if _G.GameTooltip and DungeonRecommendBar._currentRec then
            local rec = DungeonRecommendBar._currentRec
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(string.format("%s (%d-%d)", rec.name, rec.minLevel, rec.maxLevel))
            _G.GameTooltip:AddLine("Click to inspect Dungeon Prep quest status. Use the Route icon on the right to start/stop Dungeon Prep.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    local routeBtn = S.CreateCircularRouteButton(body, "ChronoRouteDungeonRouteBtn", 6)
    routeBtn:SetPoint("RIGHT", body, "RIGHT", -5, 0)

    routeBtn:SetScript("OnClick", function()
        if DungeonRecommendBar._isSelectPrompt then
            if CR.UI and CR.UI.RoutePickerPanel and CR.UI.RoutePickerPanel.ShowDungeons then
                CR.UI.RoutePickerPanel:ShowDungeons()
            end
            return
        end
        local rec = DungeonRecommendBar._currentRec
        if rec then
            if rec.isActiveFocus == true and CR.ReturnToAutoMode then
                CR:ReturnToAutoMode()
            else
                DungeonRecommendBar:ActivateRecommended(rec)
            end
        end
    end)
    routeBtn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip and DungeonRecommendBar._isSelectPrompt then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Open Dungeons Picker", 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine("Click to select a new dungeon.", 1, 1, 1, true)
            _G.GameTooltip:Show()
            return
        end
        if _G.GameTooltip and DungeonRecommendBar._currentRec then
            local rec = DungeonRecommendBar._currentRec
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(rec.isActiveFocus and "Dungeon Prep Active — Return to Auto" or "Start Dungeon Prep Route", 1.0, 0.85, 0.25)
            local isMax = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(CR.lastSnapshot) == true) or false
            _G.GameTooltip:AddLine(rec.isActiveFocus
                and (isMax and "Click to cancel Dungeon Prep and return to Auto Gold/hr." or "Click to cancel Dungeon Prep and return to Auto Leveling.")
                or string.format("Click to route Dungeon Prep quests for %s.", rec.name), 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    routeBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)

    local inDungeonBtn = _G.CreateFrame("Button", "ChronoRouteInDungeonBtn", body)
    inDungeonBtn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    inDungeonBtn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 3)
    if inDungeonBtn.EnableMouse then inDungeonBtn:EnableMouse(true) end
    if inDungeonBtn.RegisterForClicks then inDungeonBtn:RegisterForClicks("LeftButtonUp") end
    if inDungeonBtn.SetFrameLevel then inDungeonBtn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    if inDungeonBtn.SetHighlightTexture then
        inDungeonBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    end

    local questTxt = inDungeonBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    questTxt:SetPoint("TOPLEFT", inDungeonBtn, "TOPLEFT", 4, -2)
    questTxt:SetPoint("TOPRIGHT", inDungeonBtn, "TOPRIGHT", -4, -2)
    if questTxt.SetJustifyH then questTxt:SetJustifyH("LEFT") end
    if questTxt.SetTextColor then questTxt:SetTextColor(0.55, 0.85, 1.0) end
    inDungeonBtn.questTxt = questTxt

    local idDiv = inDungeonBtn:CreateTexture(nil, "ARTWORK")
    idDiv:SetPoint("TOPLEFT", questTxt, "BOTTOMLEFT", 0, -3)
    idDiv:SetPoint("TOPRIGHT", questTxt, "BOTTOMRIGHT", 0, -3)
    idDiv:SetHeight(1)
    if idDiv.SetColorTexture then idDiv:SetColorTexture(0.55, 0.44, 0.20, 0.35) end
    inDungeonBtn.divider = idDiv
    inDungeonBtn.bossRows = {}

    inDungeonBtn:SetScript("OnClick", function()
        local rec = DungeonRecommendBar._currentInDungeonRec
        if rec and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleDungeonPopup then
            CR.UI.InfoPopups:ToggleDungeonPopup(rec)
        end
    end)
    inDungeonBtn:SetScript("OnEnter", function(selfBtn)
        local st = DungeonRecommendBar._currentInDungeonState
        if _G.GameTooltip and st then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(st.name or "Dungeon", 1.0, 0.85, 0.25)
            _G.GameTooltip:AddLine(string.format("Quests completed: %d/%d", st.questsDone or 0, st.questsTotal or 0), 0.55, 0.85, 1.0)
            if (st.bossesTotal or 0) > 0 then
                _G.GameTooltip:AddLine(string.format("Bosses: %d/%d", st.bossesDead or 0, st.bossesTotal or 0), 0.9, 0.9, 0.9)
            end
            _G.GameTooltip:AddLine("Click to open detailed dungeon quest list.", 1, 1, 1, true)
            _G.GameTooltip:Show()
        end
    end)
    inDungeonBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    inDungeonBtn:Hide()

    f.button = btn
    f.routeBtn = routeBtn
    f.inDungeonBtn = inDungeonBtn
    f:Hide()
    self.frame = f
    return f
end

local function EnsureBossRow(inDungeonBtn, idx)
    local rows = inDungeonBtn.bossRows
    if rows[idx] then return rows[idx] end
    local row = _G.CreateFrame("Frame", nil, inDungeonBtn)
    row:SetHeight(14)
    if idx == 1 then
        row:SetPoint("TOPLEFT", inDungeonBtn.divider, "BOTTOMLEFT", 0, -2)
        row:SetPoint("TOPRIGHT", inDungeonBtn.divider, "BOTTOMRIGHT", 0, -2)
    else
        row:SetPoint("TOPLEFT", rows[idx - 1], "BOTTOMLEFT", 0, -1)
        row:SetPoint("TOPRIGHT", rows[idx - 1], "BOTTOMRIGHT", 0, -1)
    end
    local checkTex = row:CreateTexture(nil, "OVERLAY")
    checkTex:SetSize(12, 12)
    checkTex:SetPoint("LEFT", row, "LEFT", 4, 0)
    checkTex:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    checkTex:Hide()
    row.checkTex = checkTex

    local bulletTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bulletTxt:SetPoint("CENTER", checkTex, "CENTER", 0, 0)
    bulletTxt:SetText("-")
    if bulletTxt.SetTextColor then bulletTxt:SetTextColor(0.55, 0.55, 0.55) end
    row.bulletTxt = bulletTxt

    local nameTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nameTxt:SetPoint("LEFT", checkTex, "RIGHT", 4, 0)
    nameTxt:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    if nameTxt.SetJustifyH then nameTxt:SetJustifyH("LEFT") end
    if nameTxt.SetWordWrap then nameTxt:SetWordWrap(false) end
    row.nameTxt = nameTxt

    rows[idx] = row
    return row
end

function DungeonRecommendBar:RefreshInDungeonStatus(snapshot, graph)
    local prevH = self._lastHeight or 0
    local newH = self:Refresh(nil, snapshot or CR.lastSnapshot, graph or (CR.currentPlan and CR.currentPlan.graph), self._lastAnchorWidth, self._lastAnchorY) or 0
    if newH ~= prevH and not (_G.InCombatLockdown and _G.InCombatLockdown()) then
        if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end
    return newH
end

function DungeonRecommendBar:AnchorBelow(anchorFrame, explicitWidth, yOffset)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, nil, yOffset)
end

function DungeonRecommendBar:Refresh(anchorFrame, snapshot, graph, explicitWidth, yOffset)
    local S = CR.UI.Shared
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth, yOffset) end

    local bannerAllowed = (not self._dismissed)
        and (not CR.Config or not CR.Config.Get or CR.Config:Get("showDungeonBanner") ~= false)
    local dpProg = CR.Automation and CR.Automation.DungeonProgress
    local inState = (bannerAllowed and dpProg and dpProg.GetInDungeonState)
        and dpProg:GetInDungeonState(snapshot, graph)
        or nil

    if inState then
        self._currentInDungeonState = inState
        self._currentInDungeonRec = inState.rec
        self._currentRec = inState.rec
        self._isSelectPrompt = false

        local headerText = inState.name or "Dungeon"
        local summaryText = string.format("Quests completed: %d/%d", inState.questsDone or 0, inState.questsTotal or 0)
        local bosses = inState.bosses or {}
        local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
        local sigParts = { "in_dungeon", headerText, tostring(inState.questsDone or 0), tostring(inState.questsTotal or 0), tostring(anchorFrame), tostring(w), tostring(yOffset or -3) }
        for i = 1, #bosses do
            local b = bosses[i]
            sigParts[#sigParts + 1] = tostring(b.name or "") .. (b.dead and ":1" or ":0")
        end
        local totalH = 24 + 2 + 8 + 16 + (#bosses > 0 and (5 + #bosses * 15) or 0)
        local renderSig = table.concat(sigParts, "\31")
        if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
            return self._lastHeight or (totalH + 3)
        end

        if f.button and f.button.Hide then f.button:Hide() end
        if f.routeBtn and f.routeBtn.Hide then f.routeBtn:Hide() end
        if f.inDungeonBtn then
            if f.inDungeonBtn.Show then f.inDungeonBtn:Show() end
            if f.inDungeonBtn.questTxt then
                f.inDungeonBtn.questTxt:SetText(summaryText)
                if f.inDungeonBtn.questTxt.SetTextColor then
                    if (inState.questsTotal or 0) > 0 and (inState.questsDone or 0) >= (inState.questsTotal or 0) then
                        f.inDungeonBtn.questTxt:SetTextColor(0.40, 0.95, 0.55)
                    else
                        f.inDungeonBtn.questTxt:SetTextColor(0.55, 0.85, 1.0)
                    end
                end
            end
            if f.inDungeonBtn.divider then
                if #bosses > 0 then
                    if f.inDungeonBtn.divider.Show then f.inDungeonBtn.divider:Show() end
                else
                    if f.inDungeonBtn.divider.Hide then f.inDungeonBtn.divider:Hide() end
                end
            end
            for i = 1, #bosses do
                local b = bosses[i]
                local row = EnsureBossRow(f.inDungeonBtn, i)
                row.nameTxt:SetText(b.name or "")
                if b.dead then
                    if row.checkTex and row.checkTex.Show then row.checkTex:Show() end
                    if row.bulletTxt and row.bulletTxt.Hide then row.bulletTxt:Hide() end
                    if row.nameTxt and row.nameTxt.SetTextColor then row.nameTxt:SetTextColor(0.50, 0.50, 0.50) end
                else
                    if row.checkTex and row.checkTex.Hide then row.checkTex:Hide() end
                    if row.bulletTxt and row.bulletTxt.Show then row.bulletTxt:Show() end
                    if row.nameTxt and row.nameTxt.SetTextColor then row.nameTxt:SetTextColor(0.95, 0.95, 0.95) end
                end
                if row.Show then row:Show() end
            end
            local pool = f.inDungeonBtn.bossRows or {}
            for i = #bosses + 1, #pool do
                if pool[i] and pool[i].Hide then pool[i]:Hide() end
            end
        end

        if f.header and f.header.Text and f.header.Text.SetText then
            f.header.Text:SetText(headerText)
        end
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

    self._currentInDungeonState = nil
    self._currentInDungeonRec = nil
    if f.inDungeonBtn and f.inDungeonBtn.Hide then f.inDungeonBtn:Hide() end
    if f.button and f.button.Show then f.button:Show() end
    if f.routeBtn and f.routeBtn.Show then f.routeBtn:Show() end

    local curMode = (CR.Config and CR.Config.Get and CR.Config:Get("mode")) or "auto"
    local selectedID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
    local rec = self:GetRecommendedDungeon(snapshot, graph)
    self._currentRec = rec
    self._isSelectPrompt = false
    if not rec then
        if not self._dismissed
            and (not CR.Config or not CR.Config.Get or CR.Config:Get("showDungeonBanner") ~= false)
            and curMode == "dungeon_prep" and not selectedID
        then
            self._isSelectPrompt = true
            local completedName = CR.Config and CR.Config.charDb and CR.Config.charDb.lastCompletedDungeonName
            local headerText = "Dungeon Prep"
            local title = completedName and (tostring(completedName) .. " — Done!") or "No Dungeon Selected"
            local info = "Click to select new dungeon"
            if f.header and f.header.Text and f.header.Text.SetText then
                f.header.Text:SetText(headerText)
            end
            local totalH = 62
            local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
            local renderSig = table.concat({ headerText, title, info, tostring(anchorFrame), tostring(w), tostring(yOffset or -3), "select_prompt" }, "\31")
            if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
                return self._lastHeight or (totalH + 3)
            end
            f.button.titleTxt:SetText(title)
            f.button.infoTxt:SetText(info)
            CR.UI.Shared.UpdateRouteButtonColor(f.routeBtn, false)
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
        S.HideAlertFrame(self, f)
        return 0
    end

    local isActive = (rec.isActiveFocus == true)
    local headerText = isActive and "Dungeon Prep" or "Recommended Dungeon"
    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end
    local title = string.format("%s (%d-%d)", rec.name, rec.minLevel, rec.maxLevel)
    local info
    local repLockedN = rec.repLockedCount or 0
    local repSuffix = (repLockedN > 0) and string.format(", %d rep-locked", repLockedN) or ""
    if isActive then
        if (rec.missingCount or 0) > 0 then
            info = string.format("%d active, %d missing%s, %d done — Active", rec.activeCount or 0, rec.missingCount or 0, repSuffix, rec.completedCount or 0)
        elseif repLockedN > 0 then
            info = string.format("%d active%s — Active", rec.activeCount or 0, repSuffix)
        else
            info = string.format("%d active, ready to enter! — Active", rec.activeCount or 0)
        end
    else
        if (rec.missingCount or 0) > 0 then
            info = string.format("%d active, %d missing%s — Click for details", rec.activeCount or 0, rec.missingCount or 0, repSuffix)
        elseif repLockedN > 0 then
            info = string.format("%d active%s — Click for details", rec.activeCount or 0, repSuffix)
        else
            info = string.format("%d active, ready! — Click for details", rec.activeCount or 0)
        end
    end
    local totalH = 62
    local w = explicitWidth or (anchorFrame and anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    local renderSig = table.concat({ headerText, title, info, tostring(anchorFrame), tostring(w), tostring(yOffset or -3) }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or (totalH + 3)
    end

    f.button.titleTxt:SetText(title)
    f.button.infoTxt:SetText(info)
    CR.UI.Shared.UpdateRouteButtonColor(f.routeBtn, isActive)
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
