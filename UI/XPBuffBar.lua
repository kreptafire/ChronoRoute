-- Cooldown-filtered XP bonus bar anchored cleanly beneath ChronoRouteTrackerDock and above All Objectives.
local _, CR = ...
CR = CR or _G.ChronoRoute

local XPBuffBar = {}
CR.UI.XPBuffBar = XPBuffBar

XPBuffBar.REFRESH_THRESHOLD_SECONDS = 300

XPBuffBar.ITEMS = {
    { key = "sleeping_bag", name = "Cozy Sleeping Bag",   itemID = 211527, auras = { 429959 },        maxLevel = 59 },
    { key = "herb_egg",     name = "Herb Baked Egg",      itemID = 6888,   auras = { 1243969 },       maxLevel = 59 },
    { key = "mysterious",   name = "Mysterious Wisdom",   itemID = 239142, auras = { 1221184 },       maxLevel = 80 },
    { key = "darkmoon_hat", name = "Darkmoon Top Hat",    itemID = 93730,  auras = { 136583, 46668 }, maxLevel = 80 },
    { key = "dmf_hat_alt",  name = "Darkmoon Top Hat",    itemID = 171364, auras = { 136583, 46668 }, maxLevel = 80 },
    { key = "ten_lands",    name = "Draught of Ten Lands",itemID = 166750, auras = { 289982 },        maxLevel = 49 },
    { key = "ten_lands_h",  name = "Draught of Ten Lands",itemID = 166751, auras = { 289982 },        maxLevel = 49 },
}

local function IsSafeNum(v)
    if CR.IsSafeNumber then return CR.IsSafeNumber(v) end
    return type(v) == "number" and not (_G.issecretvalue and _G.issecretvalue(v)) and v == v
end

local function GetAuraRemaining(auraIDs)
    if not auraIDs then return false, 0 end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if not IsSafeNum(now) then now = 0 end
    for _, spellID in ipairs(auraIDs) do
        if _G.C_UnitAuras and type(_G.C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
            local ok, aura = pcall(_G.C_UnitAuras.GetPlayerAuraBySpellID, spellID)
            if ok and aura ~= nil then
                local exp = type(aura) == "table" and aura.expirationTime
                if IsSafeNum(exp) and exp > 0 then
                    return true, math.max(0, exp - now)
                end
                return true, math.huge
            end
        elseif _G.AuraUtil and type(_G.AuraUtil.FindAuraByName) == "function" and _G.GetSpellInfo then
            local okN, name = pcall(_G.GetSpellInfo, spellID)
            if okN and name then
                local okA, foundName, _, _, _, _, exp = pcall(_G.AuraUtil.FindAuraByName, name, "player", "HELPFUL")
                if okA and foundName ~= nil then
                    if IsSafeNum(exp) and exp > 0 then
                        return true, math.max(0, exp - now)
                    end
                    return true, math.huge
                end
            end
        end
    end
    return false, 0
end

local function GetItemCountCompat(itemID)
    if _G.C_Item and type(_G.C_Item.GetItemCount) == "function" then
        return _G.C_Item.GetItemCount(itemID) or 0
    elseif type(_G.GetItemCount) == "function" then
        return _G.GetItemCount(itemID) or 0
    end
    return 0
end

local function GetItemCooldownRemaining(itemID)
    local getCD = (_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown
    if type(getCD) ~= "function" then return 0 end
    local ok, start, duration = pcall(getCD, itemID)
    if ok and type(start) == "number" and type(duration) == "number" and start > 0 and duration > 1.5 then
        local now = (_G.GetTime and _G.GetTime()) or 0
        local rem = (start + duration) - now
        if rem > 0 then return rem end
    end
    return 0
end

function XPBuffBar:GetActionableBonuses()
    if CR.Config and CR.Config.Get and CR.Config:Get("showXPBuffs") == false then
        return {}, nil
    end
    local rawLevel = _G.UnitLevel and _G.UnitLevel("player")
    local level = (CR.IsSafeNumber and CR.IsSafeNumber(rawLevel) and rawLevel)
        or ((type(rawLevel) == "number" and not (_G.issecretvalue and _G.issecretvalue(rawLevel))) and rawLevel)
        or 1
    local rawMaxCap = _G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel()
    local maxCap = (CR.IsSafeNumber and CR.IsSafeNumber(rawMaxCap) and rawMaxCap)
        or ((type(rawMaxCap) == "number" and not (_G.issecretvalue and _G.issecretvalue(rawMaxCap))) and rawMaxCap)
        or 60
    if level >= maxCap then
        return {}, nil
    end

    local leadSec = (CR.Config and CR.Config.Get and CR.Config:Get("xpBuffRefreshLeadSeconds"))
        or self.REFRESH_THRESHOLD_SECONDS
        or 300
    local actionable = {}
    local minWakeSec = nil
    local function noteWake(sec)
        if IsSafeNum(sec) and sec > 0 and sec < math.huge then
            minWakeSec = minWakeSec and math.min(minWakeSec, sec) or sec
        end
    end

    for _, def in ipairs(self.ITEMS) do
        if level <= (def.maxLevel or 80) and GetItemCountCompat(def.itemID) > 0 then
            local hasAura, auraRem = GetAuraRemaining(def.auras)
            if hasAura and auraRem > leadSec then
                if auraRem < math.huge then
                    noteWake(auraRem - leadSec)
                end
            else
                local cdRem = GetItemCooldownRemaining(def.itemID)
                if cdRem > 0 then
                    noteWake(cdRem)
                else
                    local icon = (_G.C_Item and _G.C_Item.GetItemIconByID and _G.C_Item.GetItemIconByID(def.itemID)) or 134400
                    local label
                    if hasAura then
                        local tag = auraRem < 60 and "<1m" or (tostring(math.ceil(auraRem / 60)) .. "m")
                        label = string.format("Refresh %s (%s left)", def.name, tag)
                        local tick = (auraRem > 60)
                            and ((auraRem % 60) > 1 and (auraRem % 60) or 60)
                            or math.max(1, auraRem)
                        noteWake(tick)
                    else
                        label = "Use " .. def.name
                    end
                    actionable[#actionable + 1] = {
                        kind = "item",
                        itemID = def.itemID,
                        label = label,
                        icon = icon,
                        isExpiring = hasAura == true,
                        auraRemaining = hasAura and auraRem or 0,
                    }
                end
            end
        end
    end

    -- War Mode hint on Retail
    if _G.C_PvP and type(_G.C_PvP.IsWarModeActive) == "function" and type(_G.C_PvP.CanToggleWarModeInArea) == "function" then
        if level >= 20 and not _G.C_PvP.IsWarModeActive() and _G.C_PvP.CanToggleWarModeInArea() then
            actionable[#actionable + 1] = {
                kind = "hint",
                label = "Enable War Mode (+XP)",
                icon = 132272,
            }
        end
    end

    return actionable, minWakeSec
end

function XPBuffBar:ScheduleWakeup(waitSec)
    if not IsSafeNum(waitSec) or waitSec <= 0 or not _G.C_Timer or not _G.C_Timer.After then
        return
    end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if not IsSafeNum(now) then now = 0 end
    local targetAt = now + waitSec
    if self._nextWakeAt and targetAt >= (self._nextWakeAt - 1) then
        return
    end
    self._wakeToken = (self._wakeToken or 0) + 1
    local token = self._wakeToken
    self._nextWakeAt = targetAt
    _G.C_Timer.After(waitSec + 0.5, function()
        if self._wakeToken ~= token then return end
        self._nextWakeAt = nil
        self._lastSignature = nil
        if self:RefreshIfChanged(CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
            and CR.UI.TrackerDock and CR.UI.TrackerDock.ScheduleRelayout
        then
            CR.UI.TrackerDock:ScheduleRelayout(0.05)
        end
    end)
end

function XPBuffBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteXPBuffBar", _G.UIParent)
    f:SetSize(240, 30)

    local ok, header = pcall(_G.CreateFrame, "Frame", "ChronoRouteXPBuffHeader", f, "ObjectiveTrackerContainerHeaderTemplate")
    if not ok or not header then
        header = _G.CreateFrame("Frame", "ChronoRouteXPBuffHeader", f)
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
        header.Text:SetText("XP Bonuses")
        header.Text:SetJustifyH("LEFT")
    end
    if header.MinimizeButton then
        header.MinimizeButton:Hide()
    end
    f.header = header

    local body = _G.CreateFrame("Frame", "ChronoRouteXPBuffBody", f, "BackdropTemplate")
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

    f.rows = {}
    f:Hide()
    self.frame = f
    return f
end

function XPBuffBar:AnchorBelow(anchorFrame, explicitWidth)
    if not anchorFrame then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingCombatRefresh = anchorFrame
        self._pendingWidth = explicitWidth
        return
    end
    local f = self:EnsureFrame()
    if not f then return end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, -3)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, -3)
    local w = explicitWidth or (anchorFrame.GetWidth and anchorFrame:GetWidth())
    if type(w) == "number" and w > 0 then
        if f.SetWidth then f:SetWidth(w) end
        if f.header and f.header.SetWidth then
            f.header:SetWidth(w)
        end
    end
end

function XPBuffBar:GetActiveHeight()
    if not self.frame or not self.frame:IsShown() then return 0 end
    return (self.frame:GetHeight() or 0) + 2
end

local function ComputeBonusSignature(bonuses)
    if type(bonuses) ~= "table" or #bonuses == 0 then return "" end
    local parts = {}
    for i, b in ipairs(bonuses) do
        parts[i] = tostring(b.itemID or b.kind or "") .. ":" .. tostring(b.label or "")
    end
    return table.concat(parts, "|")
end

local function ReanchorDungeonBannerBelow(xpVisible, xpFrame, dockAnchor, explicitWidth)
    local db = CR.UI and CR.UI.DungeonRecommendBar
    if db and db.frame and db.frame.IsShown and db.frame:IsShown() and db.AnchorBelow then
        local targetAnchor = (xpVisible and xpFrame) or dockAnchor or (CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
        if targetAnchor then
            db:AnchorBelow(targetAnchor, explicitWidth)
        end
    end
end

function XPBuffBar:Refresh(anchorFrame, precomputedBonuses, precomputedMinCD, explicitWidth)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingCombatRefresh = anchorFrame or self._pendingCombatRefresh
        self._pendingWidth = explicitWidth or self._pendingWidth
        return self:GetActiveHeight()
    end
    local useAnchor = anchorFrame or self._pendingCombatRefresh
    local useW = explicitWidth or self._pendingWidth
    self._pendingCombatRefresh = nil
    self._pendingWidth = nil
    local f = self:EnsureFrame()
    if not f then return 0 end
    if useAnchor then self:AnchorBelow(useAnchor, useW) end

    local bonuses, minCD
    if precomputedBonuses then
        bonuses, minCD = precomputedBonuses, precomputedMinCD
    else
        bonuses, minCD = self:GetActionableBonuses()
    end
    self._lastSignature = ComputeBonusSignature(bonuses)
    self:ScheduleWakeup(minCD)

    if #bonuses == 0 then
        for _, row in ipairs(f.rows) do row:Hide() end
        f:Hide()
        ReanchorDungeonBannerBelow(false, f, useAnchor, useW)
        return 0
    end

    local inCombat = _G.InCombatLockdown and _G.InCombatLockdown()
    local yOffset = -4
    local parentBody = f.body or f
    local baseLevel = (parentBody.GetFrameLevel and parentBody:GetFrameLevel()) or 1
    for idx, b in ipairs(bonuses) do
        local row = f.rows[idx]
        if not row then
            row = _G.CreateFrame("Button", "ChronoRouteXPBuffRow" .. idx, parentBody, "SecureActionButtonTemplate")
            if row.SetHeight then row:SetHeight(22) end
            if row.EnableMouse then row:EnableMouse(true) end
            if row.RegisterForClicks then row:RegisterForClicks("AnyUp", "AnyDown") end
            if row.SetFrameLevel then row:SetFrameLevel(baseLevel + 5) end
            if row.SetHighlightTexture then row:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD") end
            local icon = row.CreateTexture and row:CreateTexture(nil, "ARTWORK")
            if icon then
                icon:SetSize(18, 18)
                icon:SetPoint("LEFT", row, "LEFT", 4, 0)
                if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
                row.icon = icon
            end
            local txt = row.CreateFontString and row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if txt then
                if icon then txt:SetPoint("LEFT", icon, "RIGHT", 6, 0) else txt:SetPoint("LEFT", row, "LEFT", 4, 0) end
                txt:SetPoint("RIGHT", row, "RIGHT", -4, 0)
                txt:SetJustifyH("LEFT")
                row.text = txt
            end
            f.rows[idx] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", parentBody, "TOPLEFT", 6, yOffset)
        row:SetPoint("TOPRIGHT", parentBody, "TOPRIGHT", -6, yOffset)
        if row.SetFrameLevel then row:SetFrameLevel(baseLevel + 5) end
        if row.RegisterForClicks then row:RegisterForClicks("AnyUp", "AnyDown") end
        if row.icon and row.icon.SetTexture then row.icon:SetTexture(b.icon) end
        if row.text and row.text.SetText then row.text:SetText(b.label) end
        if row.SetScript then
            row:SetScript("OnEnter", function(btn)
                if _G.GameTooltip and b.itemID then
                    _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
                    _G.GameTooltip:SetItemByID(b.itemID)
                    _G.GameTooltip:Show()
                end
            end)
            row:SetScript("OnLeave", function()
                if _G.GameTooltip then _G.GameTooltip:Hide() end
            end)
            -- Use PostClick so SecureActionButton_OnClick for item actions is never overwritten
            row:SetScript("PostClick", function()
                if b.kind == "hint" and _G.C_PvP and type(_G.C_PvP.ToggleWarMode) == "function" then
                    pcall(_G.C_PvP.ToggleWarMode)
                end
            end)
        end
        if not inCombat and row.SetAttribute then
            if b.kind == "item" and b.itemID then
                row:SetAttribute("type", "item")
                row:SetAttribute("item", "item:" .. b.itemID)
            else
                row:SetAttribute("type", nil)
                row:SetAttribute("item", nil)
            end
        end
        if row.Show then row:Show() end
        yOffset = yOffset - 24
    end
    for i = #bonuses + 1, #f.rows do
        f.rows[i]:Hide()
    end

    local totalH = 30 + (#bonuses * 24)
    f:SetHeight(totalH)
    f:Show()
    ReanchorDungeonBannerBelow(true, f, useAnchor, useW)
    return totalH + 3
end

function XPBuffBar:RefreshIfChanged(anchorFrame, explicitWidth)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingCombatRefresh = anchorFrame or self._pendingCombatRefresh
        self._pendingWidth = explicitWidth or self._pendingWidth
        return false
    end
    local bonuses, minCD = self:GetActionableBonuses()
    local sig = ComputeBonusSignature(bonuses)
    local f = self.frame
    local shouldShow = #bonuses > 0
    local isShown = f ~= nil and f.IsShown ~= nil and f:IsShown() == true
    if not self._pendingCombatRefresh and self._lastSignature ~= nil and self._lastSignature == sig and isShown == shouldShow then
        self:ScheduleWakeup(minCD)
        return false
    end
    self:Refresh(anchorFrame or self._pendingCombatRefresh, bonuses, minCD, explicitWidth or self._pendingWidth)
    return true
end
