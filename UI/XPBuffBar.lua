-- Cooldown-filtered XP bonus bar anchored cleanly beneath ChronoRouteTrackerDock and above All Objectives.
local _, CR = ...
CR = CR or _G.ChronoRoute

local XPBuffBar = {}
CR.UI.XPBuffBar = XPBuffBar

XPBuffBar.ITEMS = {
    { key = "sleeping_bag", name = "Cozy Sleeping Bag",   itemID = 211527, auras = { 429959 },        maxLevel = 59 },
    { key = "herb_egg",     name = "Herb Baked Egg",      itemID = 6888,   auras = { 1243969 },       maxLevel = 59 },
    { key = "mysterious",   name = "Mysterious Wisdom",   itemID = 239142, auras = { 1221184 },       maxLevel = 80 },
    { key = "darkmoon_hat", name = "Darkmoon Top Hat",    itemID = 93730,  auras = { 136583, 46668 }, maxLevel = 80 },
    { key = "dmf_hat_alt",  name = "Darkmoon Top Hat",    itemID = 171364, auras = { 136583, 46668 }, maxLevel = 80 },
    { key = "ten_lands",    name = "Draught of Ten Lands",itemID = 166750, auras = { 289982 },        maxLevel = 49 },
    { key = "ten_lands_h",  name = "Draught of Ten Lands",itemID = 166751, auras = { 289982 },        maxLevel = 49 },
}

local function HasAnyAura(auraIDs)
    if not auraIDs then return false end
    for _, spellID in ipairs(auraIDs) do
        if _G.C_UnitAuras and type(_G.C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
            if _G.C_UnitAuras.GetPlayerAuraBySpellID(spellID) ~= nil then
                return true
            end
        elseif _G.AuraUtil and type(_G.AuraUtil.FindAuraByName) == "function" and _G.GetSpellInfo then
            local name = _G.GetSpellInfo(spellID)
            if name and _G.AuraUtil.FindAuraByName(name, "player", "HELPFUL") ~= nil then
                return true
            end
        end
    end
    return false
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
    local level = (_G.UnitLevel and _G.UnitLevel("player")) or 1
    local maxCap = (_G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel()) or 60
    if level >= maxCap then
        return {}, nil
    end

    local actionable = {}
    local minRemainingCD = nil

    for _, def in ipairs(self.ITEMS) do
        if level <= (def.maxLevel or 80) and GetItemCountCompat(def.itemID) > 0 and not HasAnyAura(def.auras) then
            local rem = GetItemCooldownRemaining(def.itemID)
            if rem > 0 then
                minRemainingCD = minRemainingCD and math.min(minRemainingCD, rem) or rem
            else
                local icon = (_G.C_Item and _G.C_Item.GetItemIconByID and _G.C_Item.GetItemIconByID(def.itemID)) or 134400
                actionable[#actionable + 1] = {
                    kind = "item",
                    itemID = def.itemID,
                    label = "Use " .. def.name,
                    icon = icon,
                }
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

    return actionable, minRemainingCD
end

function XPBuffBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteXPBuffBar", _G.UIParent, "BackdropTemplate")
    f:SetSize(240, 28)
    f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    f:SetBackdropColor(0.08, 0.08, 0.11, 0.88)
    f:SetBackdropBorderColor(0.35, 0.30, 0.15, 0.9)

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -5)
    header:SetText("XP Bonuses")
    header:SetTextColor(1, 0.82, 0.25)
    f.header = header

    f.rows = {}
    f:Hide()
    self.frame = f
    return f
end

function XPBuffBar:AnchorBelow(anchorFrame)
    local f = self:EnsureFrame()
    if not f or not anchorFrame then return end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, -2)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, -2)
end

function XPBuffBar:GetActiveHeight()
    if not self.frame or not self.frame:IsShown() then return 0 end
    return (self.frame:GetHeight() or 0) + 2
end

function XPBuffBar:Refresh(anchorFrame)
    local f = self:EnsureFrame()
    if not f then return 0 end
    if anchorFrame then self:AnchorBelow(anchorFrame) end

    local bonuses, minCD = self:GetActionableBonuses()
    if minCD and minCD > 0 and _G.C_Timer and _G.C_Timer.After then
        if not self._cdTimerPending then
            self._cdTimerPending = true
            _G.C_Timer.After(minCD + 0.5, function()
                self._cdTimerPending = nil
                self:Refresh(CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
                if CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
                    CR.UI.TrackerDock:Relayout()
                end
            end)
        end
    end

    if #bonuses == 0 then
        for _, row in ipairs(f.rows) do row:Hide() end
        f:Hide()
        return 0
    end

    local inCombat = _G.InCombatLockdown and _G.InCombatLockdown()
    local yOffset = -20
    for idx, b in ipairs(bonuses) do
        local row = f.rows[idx]
        if not row then
            row = _G.CreateFrame("Button", "ChronoRouteXPBuffRow" .. idx, f, "SecureActionButtonTemplate")
            row:SetHeight(20)
            row:SetPoint("LEFT", f, "LEFT", 6, 0)
            row:SetPoint("RIGHT", f, "RIGHT", -6, 0)
            local icon = row:CreateTexture(nil, "ARTWORK")
            icon:SetSize(16, 16)
            icon:SetPoint("LEFT", row, "LEFT", 2, 0)
            row.icon = icon
            local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            txt:SetPoint("LEFT", icon, "RIGHT", 6, 0)
            txt:SetPoint("RIGHT", row, "RIGHT", -2, 0)
            txt:SetJustifyH("LEFT")
            row.text = txt
            f.rows[idx] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f, "TOPLEFT", 6, yOffset)
        row:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, yOffset)
        row.icon:SetTexture(b.icon)
        row.text:SetText(b.label)
        if not inCombat and row.SetAttribute then
            if b.kind == "item" and b.itemID then
                row:SetAttribute("type", "item")
                row:SetAttribute("item", "item:" .. b.itemID)
            else
                row:SetAttribute("type", nil)
            end
        end
        row:Show()
        yOffset = yOffset - 22
    end
    for i = #bonuses + 1, #f.rows do
        f.rows[i]:Hide()
    end

    local totalH = 24 + (#bonuses * 22)
    f:SetHeight(totalH)
    f:Show()
    return totalH + 2
end
