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

function XPBuffBar:AnchorBelow(anchorFrame)
    local f = self:EnsureFrame()
    if not f or not anchorFrame then return end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, -3)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, -3)
    local w = anchorFrame.GetWidth and anchorFrame:GetWidth()
    if f.header and f.header.SetWidth and type(w) == "number" and w > 0 then
        f.header:SetWidth(w)
    end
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
    local yOffset = -4
    local parentBody = f.body or f
    for idx, b in ipairs(bonuses) do
        local row = f.rows[idx]
        if not row then
            row = _G.CreateFrame("Button", "ChronoRouteXPBuffRow" .. idx, parentBody, "SecureActionButtonTemplate")
            row:SetHeight(22)
            row:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
            local icon = row:CreateTexture(nil, "ARTWORK")
            icon:SetSize(18, 18)
            icon:SetPoint("LEFT", row, "LEFT", 4, 0)
            icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            row.icon = icon
            local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            txt:SetPoint("LEFT", icon, "RIGHT", 6, 0)
            txt:SetPoint("RIGHT", row, "RIGHT", -4, 0)
            txt:SetJustifyH("LEFT")
            row.text = txt
            f.rows[idx] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", parentBody, "TOPLEFT", 6, yOffset)
        row:SetPoint("TOPRIGHT", parentBody, "TOPRIGHT", -6, yOffset)
        row.icon:SetTexture(b.icon)
        row.text:SetText(b.label)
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
        if not inCombat and row.SetAttribute then
            if b.kind == "item" and b.itemID then
                row:SetAttribute("type", "item")
                row:SetAttribute("item", "item:" .. b.itemID)
            else
                row:SetAttribute("type", nil)
            end
        end
        row:Show()
        yOffset = yOffset - 24
    end
    for i = #bonuses + 1, #f.rows do
        f.rows[i]:Hide()
    end

    local totalH = 30 + (#bonuses * 24)
    f:SetHeight(totalH)
    f:Show()
    return totalH + 3
end
