-- Separate Blizzard-styled banner recommending level-relevant dungeons without polluting Auto Leveling.
local _, CR = ...
CR = CR or _G.ChronoRoute

local DungeonRecommendBar = {}
CR.UI.DungeonRecommendBar = DungeonRecommendBar

DungeonRecommendBar._dismissed = false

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
    local list = dp:ListDungeons(snapshot, graph, { includeAll = (curMode == "dungeon_prep") })

    if selectedID and (curMode == "dungeon_prep" or curMode == "target") then
        for _, d in ipairs(list) do
            if d.id == selectedID then
                local copy = {}
                for k, v in pairs(d) do copy[k] = v end
                copy.isActiveFocus = (curMode == "dungeon_prep")
                return copy
            end
        end
    end

    local bestActive = nil
    local bestMissing = nil
    for _, d in ipairs(list) do
        if d.relevant ~= false then
            if (d.activeCount or 0) > 0 then
                if not bestActive or d.activeCount > bestActive.activeCount then
                    bestActive = d
                end
            elseif (d.missingCount or 0) >= 2 and not bestMissing then
                bestMissing = d
            end
        end
    end
    return bestActive or bestMissing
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

    local f = _G.CreateFrame("Frame", "ChronoRouteDungeonBanner", _G.UIParent)
    f:SetSize(240, 56)

    local ok, header = pcall(_G.CreateFrame, "Frame", "ChronoRouteDungeonHeader", f, "ObjectiveTrackerContainerHeaderTemplate")
    if not ok or not header then
        header = _G.CreateFrame("Frame", "ChronoRouteDungeonHeader", f)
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
        header.Text:SetText("Recommended Dungeon")
        header.Text:SetJustifyH("LEFT")
    end
    if header.MinimizeButton then
        header.MinimizeButton:Hide()
    end

    local closeBtn = _G.CreateFrame("Button", nil, header, "UIPanelCloseButton")
    closeBtn:SetSize(18, 18)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
    closeBtn:SetScript("OnClick", function()
        DungeonRecommendBar:Dismiss()
    end)
    f.header = header
    f.closeBtn = closeBtn

    local body = _G.CreateFrame("Frame", "ChronoRouteDungeonBody", f, "BackdropTemplate")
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

    local btn = _G.CreateFrame("Button", "ChronoRouteDungeonBannerBtn", body)
    btn:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -3)
    btn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -30, 3)
    if btn.EnableMouse then btn:EnableMouse(true) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
    if btn.SetFrameLevel then btn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", btn, "LEFT", 4, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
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
    infoTxt:SetTextColor(0.55, 0.85, 1.0)
    btn.infoTxt = infoTxt

    btn:SetScript("OnClick", function()
        local rec = DungeonRecommendBar._currentRec
        if rec and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleDungeonPopup then
            CR.UI.InfoPopups:ToggleDungeonPopup(rec)
        end
    end)
    btn:SetScript("OnEnter", function(selfBtn)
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

    local routeBtn = _G.CreateFrame("Button", "ChronoRouteDungeonRouteBtn", body)
    routeBtn:SetSize(22, 22)
    routeBtn:SetPoint("RIGHT", body, "RIGHT", -5, 0)
    if routeBtn.EnableMouse then routeBtn:EnableMouse(true) end
    if routeBtn.RegisterForClicks then routeBtn:RegisterForClicks("LeftButtonUp") end
    if routeBtn.SetFrameLevel then routeBtn:SetFrameLevel((body:GetFrameLevel() or 1) + 6) end
    routeBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local rBg = routeBtn:CreateTexture(nil, "BACKGROUND")
    rBg:SetAllPoints(routeBtn)
    if rBg.SetColorTexture then rBg:SetColorTexture(0.08, 0.06, 0.02, 0.82) end
    routeBtn.bg = rBg

    local rIcon = routeBtn:CreateTexture(nil, "ARTWORK")
    rIcon:SetPoint("TOPLEFT", routeBtn, "TOPLEFT", 2, -2)
    rIcon:SetPoint("BOTTOMRIGHT", routeBtn, "BOTTOMRIGHT", -2, 2)
    rIcon:SetTexture("Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga")
    routeBtn.icon = rIcon

    local rGlow = routeBtn:CreateTexture(nil, "OVERLAY")
    rGlow:SetAllPoints(routeBtn)
    if rGlow.SetColorTexture then rGlow:SetColorTexture(1.00, 0.84, 0.18, 0.40) end
    rGlow:Hide()
    routeBtn.glow = rGlow

    routeBtn:SetScript("OnClick", function()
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

function DungeonRecommendBar:Refresh(anchorFrame, snapshot, graph, explicitWidth)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame, explicitWidth) end

    local rec = self:GetRecommendedDungeon(snapshot, graph)
    self._currentRec = rec
    if not rec then
        if self._lastFrame ~= f or self._lastVisible ~= false then
            f:Hide()
            self._lastFrame = f
            self._lastVisible = false
            self._lastRenderSig = "hidden"
            self._lastHeight = 0
        end
        return 0
    end

    local isActive = (rec.isActiveFocus == true)
    local headerText = isActive and "Dungeon Prep" or "Recommended Dungeon"
    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText(headerText)
    end
    local title = string.format("%s (%d-%d)", rec.name, rec.minLevel, rec.maxLevel)
    local info
    if isActive then
        if (rec.missingCount or 0) > 0 then
            info = string.format("%d active, %d missing, %d done — Active", rec.activeCount or 0, rec.missingCount or 0, rec.completedCount or 0)
        else
            info = string.format("%d active, ready to enter! — Active", rec.activeCount or 0)
        end
    else
        if (rec.missingCount or 0) > 0 then
            info = string.format("%d active, %d missing — Click for details", rec.activeCount or 0, rec.missingCount or 0)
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
    if f.routeBtn then
        if f.routeBtn.SetAlpha then f.routeBtn:SetAlpha(isActive and 1.0 or 0.78) end
        if f.routeBtn.glow then
            if isActive and f.routeBtn.glow.Show then f.routeBtn.glow:Show()
            elseif not isActive and f.routeBtn.glow.Hide then f.routeBtn.glow:Hide() end
        end
    end
    f:SetHeight(totalH)
    f:Show()
    self._lastFrame = f
    self._lastVisible = true
    self._lastRenderSig = renderSig
    self._lastHeight = totalH + 3
    return self._lastHeight
end
