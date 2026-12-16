-- Live character snapshot normalization across Classic/Forever and Retail.
local _, CR = ...
CR = CR or _G.ChronoRoute

local CharacterAPI = {}
CR.Compat.CharacterAPI = CharacterAPI

function CharacterAPI:GetReputations()
    local reps = {}
    if _G.C_Reputation and type(_G.C_Reputation.GetNumFactions) == "function"
        and type(_G.C_Reputation.GetFactionDataByIndex) == "function"
    then
        local num = _G.C_Reputation.GetNumFactions() or 0
        for i = 1, num do
            local data = _G.C_Reputation.GetFactionDataByIndex(i)
            if data and type(data.factionID) == "number" and data.factionID > 0 then
                reps[data.factionID] = data.currentStanding or 0
            end
        end
        return reps
    end
    if type(_G.GetNumFactions) == "function" and type(_G.GetFactionInfo) == "function" then
        local num = _G.GetNumFactions() or 0
        for i = 1, num do
            local _, _, _, _, _, earnedValue, _, _, isHeader, _, _, _, _, factionID = _G.GetFactionInfo(i)
            if not isHeader and type(factionID) == "number" and factionID > 0 then
                reps[factionID] = earnedValue or 0
            end
        end
    end
    return reps
end

function CharacterAPI:GetSkills()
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

function CharacterAPI:GetPosition()
    local mapID = _G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetBestMapForUnit("player")
    local mapX, mapY
    if type(mapID) == "number" and _G.C_Map and _G.C_Map.GetPlayerMapPosition then
        local ok, vec = pcall(_G.C_Map.GetPlayerMapPosition, mapID, "player")
        if ok and vec and vec.GetXY then
            local px, py = vec:GetXY()
            if type(px) == "number" and type(py) == "number" then
                mapX = px * 100
                mapY = py * 100
            end
        end
    end
    local wy, wx, _, instanceID
    if _G.UnitPosition then
        wy, wx, _, instanceID = _G.UnitPosition("player")
    end
    return {
        uiMapID = type(mapID) == "number" and mapID or nil,
        instanceID = type(instanceID) == "number" and instanceID or 1,
        x = type(wy) == "number" and wy or (mapX or 0),
        y = type(wx) == "number" and wx or (mapY or 0),
        mapX = mapX,
        mapY = mapY,
    }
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
    if ok and type(start) == "number" and type(duration) == "number" and start > 0 and duration > 1.5 then
        local now = _G.GetTime and _G.GetTime() or 0
        if (start + duration) > now then
            return false
        end
    end
    return true
end

function CharacterAPI:GetCharacterSnapshot()
    local QuestAPI = CR.Compat.QuestAPI
    local Flavor = CR.Compat.Flavor
    local level = (_G.UnitLevel and _G.UnitLevel("player")) or 1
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
        hearthBindLocation = _G.GetBindLocation and _G.GetBindLocation() or nil,
        hearthBindMapID = bindPos and bindPos.uiMapID or nil,
        hearthBindPos = bindPos,
        hearthReady = self:GetHearthstoneReady(),
        knownSpells = knownSpells,
        knownFlightNodes = knownFlightNodes,
    }
end
