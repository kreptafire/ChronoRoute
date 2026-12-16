-- Live character snapshot normalization across Classic/Forever and Retail.
local _, CR = ...
CR = CR or _G.ChronoRoute

local CharacterAPI = {}
CR.Compat.CharacterAPI = CharacterAPI

local function IsSafeNumber(v)
    if CR and CR.IsSafeNumber then
        return CR.IsSafeNumber(v)
    end
    if type(v) ~= "number" then return false end
    if _G.issecretvalue and _G.issecretvalue(v) then return false end
    return v == v
end

function CharacterAPI:InvalidateReputations()
    self._cachedReps = nil
end

function CharacterAPI:InvalidateSkills()
    self._cachedSkills = nil
end

function CharacterAPI:GetReputations()
    if self._cachedReps then
        return self._cachedReps
    end
    local reps = {}
    local hasAPI = false
    if _G.C_Reputation and type(_G.C_Reputation.GetNumFactions) == "function"
        and type(_G.C_Reputation.GetFactionDataByIndex) == "function"
    then
        hasAPI = true
        local num = _G.C_Reputation.GetNumFactions() or 0
        for i = 1, num do
            local data = _G.C_Reputation.GetFactionDataByIndex(i)
            if data and type(data.factionID) == "number" and data.factionID > 0 then
                reps[data.factionID] = data.currentStanding or 0
            end
        end
        self._cachedReps = reps
        return reps
    end
    if type(_G.GetNumFactions) == "function" and type(_G.GetFactionInfo) == "function" then
        hasAPI = true
        local num = _G.GetNumFactions() or 0
        for i = 1, num do
            local _, _, _, _, _, earnedValue, _, _, isHeader, _, _, _, _, factionID = _G.GetFactionInfo(i)
            if not isHeader and type(factionID) == "number" and factionID > 0 then
                reps[factionID] = earnedValue or 0
            end
        end
    end
    if hasAPI then
        self._cachedReps = reps
    end
    return reps
end

function CharacterAPI:GetSkills()
    if self._cachedSkills then
        return self._cachedSkills
    end
    local skills = {}
    if type(_G.GetNumSkillLines) == "function" and type(_G.GetSkillLineInfo) == "function" then
        local num = _G.GetNumSkillLines() or 0
        for i = 1, num do
            local name, isHeader, _, rank, _, _, _, _, _, _, _, _, skillID = _G.GetSkillLineInfo(i)
            if not isHeader and name then
                if type(skillID) == "number" and skillID > 0 then
                    skills[skillID] = rank or 0
                end
                skills[name] = rank or 0
            end
        end
        self._cachedSkills = skills
    end
    return skills
end

function CharacterAPI:GetFreeBagSlots()
    local getFree = (_G.C_Container and _G.C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    if type(getFree) ~= "function" then return nil end
    local maxBag = _G.NUM_BAG_SLOTS or 4
    local free = 0
    for bag = 0, maxBag do
        local slots, bagType = getFree(bag)
        if type(slots) == "number" and (bagType == nil or bagType == 0) then
            free = free + slots
        end
    end
    return free
end

function CharacterAPI:GetTrashInfo()
    local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    if type(getNumSlots) ~= "function" then return 0 end
    local cInfo = _G.C_Container and _G.C_Container.GetContainerItemInfo
    local legInfo = _G.GetContainerItemInfo
    local maxBag = _G.NUM_BAG_SLOTS or 4
    local trashCount = 0
    for bag = 0, maxBag do
        local okN, numSlots = pcall(getNumSlots, bag)
        if okN and IsSafeNumber(numSlots) and numSlots > 0 then
            for slot = 1, numSlots do
                local quality, noValue
                if type(cInfo) == "function" then
                    local okI, info = pcall(cInfo, bag, slot)
                    if okI and type(info) == "table" then
                        quality = info.quality
                        noValue = info.hasNoValue
                    end
                elseif type(legInfo) == "function" then
                    local okI, _, _, _, q, _, _, _, _, nv = pcall(legInfo, bag, slot)
                    if okI then
                        quality = q
                        noValue = nv
                    end
                end
                if IsSafeNumber(quality) and quality == 0 and not noValue then
                    trashCount = trashCount + 1
                end
            end
        end
    end
    return trashCount
end

function CharacterAPI:GetDurabilityInfo()
    if type(_G.GetInventoryItemDurability) ~= "function" then
        return 100, 0
    end
    local lowestPct = 100
    local damagedSlots = 0
    for slot = 1, 18 do
        local ok, cur, max = pcall(_G.GetInventoryItemDurability, slot)
        if ok and IsSafeNumber(cur) and IsSafeNumber(max) and max > 0 then
            if cur < max then
                damagedSlots = damagedSlots + 1
                local pct = math.floor((cur / max) * 100 + 0.5)
                if pct < lowestPct then
                    lowestPct = pct
                end
            end
        end
    end
    return lowestPct, damagedSlots
end

function CharacterAPI:GetPosition()
    local rawMapID = _G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetBestMapForUnit("player")
    local safeMapID = IsSafeNumber(rawMapID) and rawMapID or nil
    local mapX, mapY
    if safeMapID and _G.C_Map and _G.C_Map.GetPlayerMapPosition then
        local ok, vec = pcall(_G.C_Map.GetPlayerMapPosition, safeMapID, "player")
        if ok and vec and vec.GetXY then
            local okXY, px, py = pcall(vec.GetXY, vec)
            if okXY and IsSafeNumber(px) and IsSafeNumber(py) then
                mapX = px * 100
                mapY = py * 100
            end
        end
    end

    local safeWy, safeWx, safeInst
    if _G.UnitPosition then
        local okPos, wy, wx, _, instanceID = pcall(_G.UnitPosition, "player")
        if okPos and IsSafeNumber(wy) and IsSafeNumber(wx) then
            safeWy, safeWx = wy, wx
            safeInst = IsSafeNumber(instanceID) and instanceID or 1
        elseif okPos and IsSafeNumber(instanceID) then
            safeInst = instanceID
        end
    end

    if safeWy and safeWx then
        local pos = {
            uiMapID = safeMapID,
            instanceID = safeInst or 1,
            x = safeWy,
            y = safeWx,
            mapX = mapX,
            mapY = mapY,
        }
        self._lastSafePos = pos
        return pos
    elseif mapX and mapY and safeMapID then
        local pos = {
            uiMapID = safeMapID,
            instanceID = safeInst or 1,
            x = mapX,
            y = mapY,
            mapX = mapX,
            mapY = mapY,
            coordSpace = "map",
        }
        self._lastSafePos = pos
        return pos
    end

    return self._lastSafePos
end

local TRACKED_TRAVEL_SPELLS = {
    3561, 3562, 3565, 3567, 3563, 3566, 49359, 49358, -- Mage teleports
    18960, -- Druid Teleport: Moonglade
    556,   -- Shaman Astral Recall
}

local function IsSpellKnownCompat(spellID)
    if _G.C_SpellBook and type(_G.C_SpellBook.IsSpellKnown) == "function" then
        local ok, res = pcall(_G.C_SpellBook.IsSpellKnown, spellID)
        if ok and res ~= nil then return res == true end
    end
    if type(_G.IsPlayerSpell) == "function" then
        local ok, res = pcall(_G.IsPlayerSpell, spellID)
        if ok and res == true then return true end
    end
    if type(_G.IsSpellKnown) == "function" then
        local ok, res = pcall(_G.IsSpellKnown, spellID)
        if ok and res == true then return true end
    end
    return false
end

function CharacterAPI:GetHearthstoneReady()
    local getCD = (_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown
    if type(getCD) ~= "function" then return true end
    local ok, start, duration = pcall(getCD, 6948)
    if ok and IsSafeNumber(start) and IsSafeNumber(duration) and start > 0 and duration > 1.5 then
        local now = _G.GetTime and _G.GetTime() or 0
        if IsSafeNumber(now) and (start + duration) > now then
            return false
        end
    end
    return true
end

function CharacterAPI:GetCharacterSnapshot()
    local QuestAPI = CR.Compat.QuestAPI
    local Flavor = CR.Compat.Flavor
    local rawLevel = _G.UnitLevel and _G.UnitLevel("player")
    local level = IsSafeNumber(rawLevel) and rawLevel or 1
    local faction = (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance"
    local _, raceFile, raceID = nil, nil, nil
    if _G.UnitRace then _, raceFile, raceID = _G.UnitRace("player") end
    local _, classFile, classID = nil, nil, nil
    if _G.UnitClass then _, classFile, classID = _G.UnitClass("player") end
    local activeQuests, activeCount = QuestAPI:GetActiveQuests()
    local logCap = QuestAPI:GetMaxQuestLogCap()
    local pos = self:GetPosition()

    local knownSpells = {}
    for _, spellID in ipairs(TRACKED_TRAVEL_SPELLS) do
        if IsSpellKnownCompat(spellID) then
            knownSpells[spellID] = true
        end
    end

    local charDb = CR.Config and CR.Config.charDb
    local knownFlightNodes = (charDb and charDb.knownFlightNodes) or {}
    local bindPos = charDb and charDb.hearthBindPos or nil
    local trashCount = self:GetTrashInfo()
    local lowestDurability, damagedSlots = self:GetDurabilityInfo()

    return {
        flavor = Flavor:GetProfile(),
        level = level,
        faction = faction,
        raceID = raceID,
        raceFile = raceFile,
        classFile = classFile,
        classID = classID,
        position = pos,
        onTaxi = _G.UnitOnTaxi and _G.UnitOnTaxi("player") == true or false,
        questLogCount = activeCount,
        questLogCap = logCap,
        freeLogSlots = math.max(0, logCap - activeCount),
        activeQuests = activeQuests,
        reputations = self:GetReputations(),
        skills = self:GetSkills(),
        freeBagSlots = self:GetFreeBagSlots(),
        trashCount = trashCount,
        hasTrash = trashCount > 0,
        lowestDurability = lowestDurability,
        damagedSlots = damagedSlots,
        hasDamagedGear = damagedSlots > 0,
        hearthBindLocation = _G.GetBindLocation and _G.GetBindLocation() or nil,
        hearthBindMapID = bindPos and bindPos.uiMapID or nil,
        hearthBindPos = bindPos,
        hearthReady = self:GetHearthstoneReady(),
        knownSpells = knownSpells,
        knownFlightNodes = knownFlightNodes,
    }
end
