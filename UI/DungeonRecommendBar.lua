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
            _G.GameTooltip:AddLine(rec.isActiveFocus
                and "Click to cancel Dungeon Prep and return to Auto Leveling."
                or string.format("Click to route Dungeon Prep quests for %s.", rec.name), 1, 1, 1, true)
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

function DungeonRecommendBar:AnchorBelow(anchorFrame, explicitWidth)
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth)
end

function DungeonRecommendBar:Refresh(anchorFrame, snapshot, graph, explicitWidth)
    local S = CR.UI.Shared
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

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
            local renderSig = table.concat({ headerText, title, info, tostring(anchorFrame), tostring(w), "select_prompt" }, "\31")
            if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
                return self._lastHeight or (totalH + 3)
            end
            f.button.titleTxt:SetText(title)
            f.button.infoTxt:SetText(info)
            CR.UI.Shared.UpdateRouteButtonColor(f.routeBtn, false)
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
    local renderSig = table.concat({ headerText, title, info, tostring(anchorFrame), tostring(w) }, "\31")
    if self._lastFrame == f and self._lastVisible == true and self._lastRenderSig == renderSig then
        return self._lastHeight or (totalH + 3)
    end

    f.button.titleTxt:SetText(title)
    f.button.infoTxt:SetText(info)
    CR.UI.Shared.UpdateRouteButtonColor(f.routeBtn, isActive)
    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
