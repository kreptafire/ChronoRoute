-- Cooldown-filtered XP bonus bar anchored cleanly beneath ChronoRouteTrackerDock and above All Objectives.
local _, CR = ...
CR = CR or _G.ChronoRoute

local XPBuffBar = {}
CR.UI.XPBuffBar = XPBuffBar

XPBuffBar.REFRESH_THRESHOLD_SECONDS = 600

XPBuffBar.ITEMS = {
    { key = "sleeping_bag", name = "Cozy Sleeping Bag",   itemID = 211527, auras = { 429959 }, auraNames = { "Cozy Rest", "Well-Rested", "Cozy Sleeping Bag" }, maxLevel = 59 },
    { key = "herb_egg",     name = "Herb Baked Egg",      itemID = 6888,   auras = { 1243969 }, isFood = true, maxLevel = 59 },
    { key = "sweetpaw_jam", name = "Sweetpaw Jam",        itemID = 267341, auras = { 1243969 }, isFood = true, maxLevel = 59 },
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

local function ReadTooltipLowerText(tip)
    if type(tip) ~= "table" or type(tip.lines) ~= "table" then
        return ""
    end
    local parts = {}
    for _, ln in ipairs(tip.lines) do
        if type(ln) == "table" then
            if type(ln.leftText) == "string" and ln.leftText ~= "" then
                parts[#parts + 1] = ln.leftText
            end
            if type(ln.rightText) == "string" and ln.rightText ~= "" then
                parts[#parts + 1] = ln.rightText
            end
        end
    end
    return table.concat(parts, "\n"):lower()
end

local function AuraRemainingFromData(aura, now)
    local exp = type(aura) == "table" and aura.expirationTime
    if IsSafeNum(exp) and exp > 0 then
        return true, math.max(0, exp - now)
    end
    return true, math.huge
end

local function GetAuraRemaining(auraIDs, auraNames)
    local now = (_G.GetTime and _G.GetTime()) or 0
    if not IsSafeNum(now) then now = 0 end
    if auraIDs then
        for _, spellID in ipairs(auraIDs) do
            if _G.C_UnitAuras and type(_G.C_UnitAuras.GetPlayerAuraBySpellID) == "function" then
                local ok, aura = pcall(_G.C_UnitAuras.GetPlayerAuraBySpellID, spellID)
                if ok and aura ~= nil then
                    return AuraRemainingFromData(aura, now)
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
    end
    if type(auraNames) == "table" and #auraNames > 0 then
        local wanted = {}
        for _, n in ipairs(auraNames) do
            if type(n) == "string" and n ~= "" then
                wanted[n:lower()] = n
            end
        end
        if _G.C_UnitAuras and type(_G.C_UnitAuras.GetAuraDataByIndex) == "function" then
            for idx = 1, 40 do
                local ok, aura = pcall(_G.C_UnitAuras.GetAuraDataByIndex, "player", idx, "HELPFUL")
                if not ok or not aura then break end
                if type(aura.name) == "string" and wanted[aura.name:lower()] then
                    return AuraRemainingFromData(aura, now)
                end
            end
        elseif _G.AuraUtil and type(_G.AuraUtil.FindAuraByName) == "function" then
            for _, origName in ipairs(auraNames) do
                local okA, foundName, _, _, _, _, exp = pcall(_G.AuraUtil.FindAuraByName, origName, "player", "HELPFUL")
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

local function IsXPFoodBuffData(aura)
    if type(aura) ~= "table" then return false end
    local sid = aura.spellId
    if sid == 1243969 then return true end
    local cache = XPBuffBar._auraXPCache
    if type(sid) == "number" and cache and cache[sid] ~= nil then
        return cache[sid] == true
    end
    local tipFn = _G.C_TooltipInfo and _G.C_TooltipInfo.GetUnitBuffByAuraInstanceID
    if type(tipFn) == "function" and aura.auraInstanceID ~= nil then
        local ok, tip = pcall(tipFn, "player", aura.auraInstanceID)
        if ok and type(tip) == "table" then
            local txt = ReadTooltipLowerText(tip)
            local hasXP = (txt:find("experience", 1, true) ~= nil or txt:find("xp", 1, true) ~= nil)
                and (txt:find("%", 1, true) ~= nil or txt:find("bonus", 1, true) ~= nil or txt:find("increase", 1, true) ~= nil)
            local isFood = (type(aura.name) == "string" and aura.name:lower() == "well fed")
                or txt:find("well fed", 1, true) ~= nil
                or txt:find("food", 1, true) ~= nil
                or txt:find("eat", 1, true) ~= nil
            local res = hasXP and isFood
            if type(sid) == "number" then
                XPBuffBar._auraXPCache = XPBuffBar._auraXPCache or {}
                XPBuffBar._auraXPCache[sid] = res
            end
            return res
        end
    end
    return false
end

local function GetActiveXPFoodAuraRemaining(auraIDs, auraNames)
    local hasAura, auraRem = GetAuraRemaining(auraIDs or { 1243969 }, auraNames)
    if hasAura then
        return true, auraRem
    end
    if _G.C_UnitAuras and type(_G.C_UnitAuras.GetAuraDataByIndex) == "function" then
        local now = (_G.GetTime and _G.GetTime()) or 0
        if not IsSafeNum(now) then now = 0 end
        for idx = 1, 40 do
            local ok, aura = pcall(_G.C_UnitAuras.GetAuraDataByIndex, "player", idx, "HELPFUL")
            if not ok or not aura then break end
            if IsXPFoodBuffData(aura) then
                return AuraRemainingFromData(aura, now)
            end
        end
    end
    return false, 0
end

local function ClassifyTooltipXPConsumable(itemID)
    local cache = XPBuffBar._itemXPCache
    if cache and cache[itemID] ~= nil then
        local cached = cache[itemID]
        return (cached ~= false) and cached or nil
    end
    local tipFn = _G.C_TooltipInfo and _G.C_TooltipInfo.GetItemByID
    if type(tipFn) ~= "function" then return nil end
    local ok, tip = pcall(tipFn, itemID)
    if not ok or type(tip) ~= "table" or type(tip.lines) ~= "table" or #tip.lines == 0 then
        return nil
    end
    local txt = ReadTooltipLowerText(tip)
    local isExcluded = txt:find("quest item", 1, true) ~= nil
        or txt:find("waylaid crate", 1, true) ~= nil
        or txt:find("sealed ", 1, true) ~= nil
    local hasXP = (txt:find("experience", 1, true) ~= nil or txt:find("xp", 1, true) ~= nil)
        and (txt:find("%", 1, true) ~= nil or txt:find("bonus", 1, true) ~= nil or txt:find("increase", 1, true) ~= nil)
    local isUsable = txt:find("use:", 1, true) ~= nil
        or txt:find("eat", 1, true) ~= nil
        or txt:find("well fed", 1, true) ~= nil
        or txt:find("drink", 1, true) ~= nil
        or txt:find("while seated", 1, true) ~= nil
    local result = false
    if (not isExcluded) and hasXP and isUsable then
        local itemName = (_G.C_Item and _G.C_Item.GetItemNameByID and _G.C_Item.GetItemNameByID(itemID))
            or (_G.GetItemInfo and _G.GetItemInfo(itemID))
            or (type(tip.lines[1]) == "table" and tip.lines[1].leftText)
            or ("Item " .. tostring(itemID))
        local isFood = txt:find("well fed", 1, true) ~= nil
            or txt:find("eating", 1, true) ~= nil
            or txt:find("while seated", 1, true) ~= nil
        result = {
            key = "bag_xp_" .. tostring(itemID),
            name = itemName,
            itemID = itemID,
            auras = isFood and { 1243969 } or nil,
            isFood = isFood,
            maxLevel = 80,
        }
    end
    XPBuffBar._itemXPCache = XPBuffBar._itemXPCache or {}
    XPBuffBar._itemXPCache[itemID] = result
    return (result ~= false) and result or nil
end

local function ScanBagXPConsumables(knownIDSet)
    local bagRev = CR.EventBus and CR.EventBus._bagScanRev
    if bagRev ~= nil and XPBuffBar._bagXPCacheRev == bagRev and XPBuffBar._bagXPCacheList ~= nil then
        return XPBuffBar._bagXPCacheList
    end
    local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    local getItemID = (_G.C_Container and _G.C_Container.GetContainerItemID) or _G.GetContainerItemID
    if type(getNumSlots) ~= "function" or type(getItemID) ~= "function"
        or not (_G.C_TooltipInfo and type(_G.C_TooltipInfo.GetItemByID) == "function")
    then
        return {}
    end
    local discovered = {}
    local seen = {}
    for bag = 0, 4 do
        local okN, numSlots = pcall(getNumSlots, bag)
        if okN and type(numSlots) == "number" and numSlots > 0 then
            for slot = 1, numSlots do
                local okI, itemID = pcall(getItemID, bag, slot)
                if okI and type(itemID) == "number" and itemID > 0 and not knownIDSet[itemID] and not seen[itemID] then
                    seen[itemID] = true
                    local entry = ClassifyTooltipXPConsumable(itemID)
                    if entry then
                        discovered[#discovered + 1] = entry
                    end
                end
            end
        end
    end
    if bagRev ~= nil then
        XPBuffBar._bagXPCacheRev = bagRev
        XPBuffBar._bagXPCacheList = discovered
    end
    return discovered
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
    local capApi = CR.Compat and CR.Compat.CharacterAPI
    local maxCap = (capApi and type(capApi.GetMaxPlayerLevel) == "function" and capApi:GetMaxPlayerLevel())
        or nil
    if not maxCap then
        local rawMaxCap = _G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel()
        maxCap = (CR.IsSafeNumber and CR.IsSafeNumber(rawMaxCap) and rawMaxCap)
            or ((type(rawMaxCap) == "number" and not (_G.issecretvalue and _G.issecretvalue(rawMaxCap))) and rawMaxCap)
            or 60
    end
    local isMax = (capApi and type(capApi.IsMaxLevel) == "function")
        and (capApi:IsMaxLevel({ level = level }) == true)
        or (level >= maxCap)
    local actionable = {}
    local minWakeSec = nil
    local function noteWake(sec)
        if IsSafeNum(sec) and sec > 0 and sec < math.huge then
            minWakeSec = minWakeSec and math.min(minWakeSec, sec) or sec
        end
    end

    -- Skyborne (Sky Elf) Ley Line / Elemental Convergence cast prompt works at any level including cap
    local ll = CR.Automation and CR.Automation.LeyLineRouting
    if ll and ll.GetActionBarPrompt then
        local llPrompt, llCD = ll:GetActionBarPrompt(CR.lastSnapshot, CR.currentPlan)
        if llPrompt then
            actionable[#actionable + 1] = llPrompt
        elseif llCD and llCD > 0 then
            noteWake(llCD)
        end
    end

    if isMax then
        return actionable, minWakeSec
    end

    local leadSec = (CR.Config and CR.Config.Get and CR.Config:Get("xpBuffRefreshLeadSeconds"))
        or self.REFRESH_THRESHOLD_SECONDS
        or 600
    local candidates = {}
    local knownIDSet = {}
    for _, def in ipairs(self.ITEMS) do
        candidates[#candidates + 1] = def
        if def.itemID then knownIDSet[def.itemID] = true end
    end
    for _, dyn in ipairs(ScanBagXPConsumables(knownIDSet)) do
        candidates[#candidates + 1] = dyn
    end

    local foodEmitted = false
    for _, def in ipairs(candidates) do
        if level <= (def.maxLevel or 80) and (not def.isFood or not foodEmitted) and GetItemCountCompat(def.itemID) > 0 then
            local hasAura, auraRem
            if def.isFood then
                hasAura, auraRem = GetActiveXPFoodAuraRemaining(def.auras, def.auraNames)
            else
                hasAura, auraRem = GetAuraRemaining(def.auras, def.auraNames)
            end
            if hasAura and auraRem > leadSec then
                if auraRem < math.huge then
                    noteWake(auraRem - leadSec)
                end
            else
                local cdRem = GetItemCooldownRemaining(def.itemID)
                if cdRem > 0 then
                    noteWake(cdRem)
                else
                    if def.isFood then
                        foodEmitted = true
                    end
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

local function OnXPRowEnter(btn)
    local b = btn._buffEntry
    if _G.GameTooltip and b and b.itemID then
        _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
        _G.GameTooltip:SetItemByID(b.itemID)
        _G.GameTooltip:Show()
    end
end

local function OnXPRowLeave()
    if _G.GameTooltip then _G.GameTooltip:Hide() end
end

local function OnXPRowPostClick(btn)
    local b = btn._buffEntry
    if b and b.kind == "hint" and _G.C_PvP and type(_G.C_PvP.ToggleWarMode) == "function" then
        pcall(_G.C_PvP.ToggleWarMode)
    end
end

function XPBuffBar:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local S = CR.UI.Shared
    local f = _G.CreateFrame("Frame", "ChronoRouteXPBuffBar", _G.UIParent)
    f:SetSize(240, 30)

    local header = S.CreateAlertHeader(f, "ChronoRouteXPBuffHeader", "XP Bonuses", nil)
    f.header = header

    local body = S.CreateAlertBody(f, header, "ChronoRouteXPBuffBody")
    f.body = body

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
    local w = explicitWidth or (anchorFrame.GetWidth and anchorFrame:GetWidth()) or 240
    local uiParent = _G.UIParent
    if uiParent
        and type(anchorFrame.GetLeft) == "function"
        and type(anchorFrame.GetBottom) == "function"
        and type(anchorFrame.GetEffectiveScale) == "function"
        and type(f.GetEffectiveScale) == "function"
        and type(uiParent.GetEffectiveScale) == "function"
        and (type(uiParent.GetTop) == "function" or type(uiParent.GetHeight) == "function")
    then
        local aLeft = anchorFrame:GetLeft()
        local aBottom = anchorFrame:GetBottom()
        local aScale = anchorFrame:GetEffectiveScale()
        local uScale = uiParent:GetEffectiveScale()
        local fScale = f:GetEffectiveScale()
        local uTop = (type(uiParent.GetTop) == "function" and uiParent:GetTop())
            or (type(uiParent.GetHeight) == "function" and uiParent:GetHeight())
        if type(aLeft) == "number" and type(aBottom) == "number"
            and type(aScale) == "number" and aScale > 0
            and type(uScale) == "number" and uScale > 0
            and type(fScale) == "number" and fScale > 0
            and type(uTop) == "number" and uTop > 0
        then
            local xOff = (aLeft * aScale) / fScale
            local yOff = ((aBottom * aScale) - (uTop * uScale)) / fScale - 3
            if self._lastFrame == f
                and self._lastAnchor == anchorFrame
                and self._lastAnchorWidth == w
                and self._lastAbsX and math.abs(self._lastAbsX - xOff) <= 0.5
                and self._lastAbsY and math.abs(self._lastAbsY - yOff) <= 0.5
            then
                return
            end
            self._lastFrame = f
            self._lastAnchor = anchorFrame
            self._lastAnchorWidth = w
            self._lastAbsX = xOff
            self._lastAbsY = yOff
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", uiParent, "TOPLEFT", xOff, yOff)
            if type(w) == "number" and w > 0 then
                if f.SetWidth then f:SetWidth(w) end
                if f.header and f.header.SetWidth then
                    f.header:SetWidth(w)
                end
            end
            return
        end
    end
    return CR.UI.Shared.AnchorAlertBarBelow(self, anchorFrame, explicitWidth, "_pendingCombatRefresh")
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
        local pb = CR.UI and CR.UI.POIAlertBar
        local baseAnchor = (pb and pb.frame and pb.frame.IsShown and pb.frame:IsShown() and pb.frame)
            or dockAnchor
            or (CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
        if baseAnchor then
            local xpFrameH = (xpVisible and xpFrame and xpFrame.GetHeight and xpFrame:GetHeight()) or 0
            local yOff = (xpVisible and xpFrameH > 0) and -(xpFrameH + 6) or -3
            db:AnchorBelow(baseAnchor, explicitWidth, yOff)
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

    local capApi = CR.Compat and CR.Compat.CharacterAPI
    local isMax = (capApi and type(capApi.IsMaxLevel) == "function" and capApi:IsMaxLevel() == true) or false
    local onlyLeyLine = (#bonuses > 0)
    for _, b in ipairs(bonuses) do
        if b.kind ~= "ley_line" and not (b.key and tostring(b.key):find("ley", 1, true)) then
            onlyLeyLine = false
            break
        end
    end
    if f.header and f.header.Text and f.header.Text.SetText then
        f.header.Text:SetText((isMax or onlyLeyLine) and "Ley Line Buff" or "XP Bonuses")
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
            if row.ClearAllPoints and row.SetPoint then
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", parentBody, "TOPLEFT", 6, yOffset)
                row:SetPoint("TOPRIGHT", parentBody, "TOPRIGHT", -6, yOffset)
            end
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
            if row.SetScript then
                row:SetScript("OnEnter", OnXPRowEnter)
                row:SetScript("OnLeave", OnXPRowLeave)
                -- Use PostClick so SecureActionButton_OnClick for item actions is never overwritten
                row:SetScript("PostClick", OnXPRowPostClick)
            end
            row._yOffset = yOffset
            f.rows[idx] = row
        elseif row._yOffset ~= yOffset and row.ClearAllPoints and row.SetPoint then
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", parentBody, "TOPLEFT", 6, yOffset)
            row:SetPoint("TOPRIGHT", parentBody, "TOPRIGHT", -6, yOffset)
            row._yOffset = yOffset
        end
        row._buffEntry = b
        if row.icon and row.icon.SetTexture and row._lastIcon ~= b.icon then
            row._lastIcon = b.icon
            row.icon:SetTexture(b.icon)
        end
        if row.text and row.text.SetText and row._lastLabel ~= b.label then
            row._lastLabel = b.label
            row.text:SetText(b.label)
        end
        if not inCombat and row.SetAttribute then
            local wantType, wantItem, wantSpell = nil, nil, nil
            if b.kind == "item" and b.itemID then
                wantType = "item"
                wantItem = "item:" .. b.itemID
            elseif b.kind == "spell" and b.spellName then
                wantType = "spell"
                wantSpell = b.spellName
            end
            if row._attrType ~= wantType or row._attrItem ~= wantItem or row._attrSpell ~= wantSpell then
                row._attrType = wantType
                row._attrItem = wantItem
                row._attrSpell = wantSpell
                row:SetAttribute("type", wantType)
                row:SetAttribute("item", wantItem)
                row:SetAttribute("spell", wantSpell)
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
