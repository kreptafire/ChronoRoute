-- BtWQuests graph provider (supports both Forever/Classic and Retail).
local _, CR = ...
CR = CR or _G.ChronoRoute

local Provider = {
    name = "BtWQuests",
    priority = 80,
}
CR.Providers.BtWQuests = Provider

function Provider:SetProvider(database, player)
    self._overrideDB = database
    self._overridePlayer = player
end

function Provider:GetDatabase()
    if self._overrideDB then return self._overrideDB end
    return _G.BtWQuestsDatabase
end

function Provider:GetPlayer()
    if self._overridePlayer then return self._overridePlayer end
    if type(_G.BtWQuestsCharacters) == "table" and type(_G.BtWQuestsCharacters.GetPlayer) == "function" then
        local ok, player = pcall(_G.BtWQuestsCharacters.GetPlayer, _G.BtWQuestsCharacters)
        if ok then return player end
    end
    return nil
end

function Provider:IsAvailable(snapshot, options)
    if not (options and options.forceRuntimeDB) and CR.Providers.PrebuiltGraph and CR.Providers.PrebuiltGraph:IsAvailable(snapshot) then
        return false
    end
    local db = self:GetDatabase()
    return type(db) == "table" and type(db.GetQuestItem) == "function"
end

local function ExtractPrereqQuestIDs(prereqs)
    local all = {}
    if type(prereqs) ~= "table" then return all end
    for _, item in ipairs(prereqs) do
        if type(item) == "table" and item.type == "quest" and type(item.id) == "number" then
            all[#all + 1] = item.id
        end
    end
    return all
end

function Provider:BuildRecord(qID, db, player)
    local ok, questItem = pcall(db.GetQuestItem, db, qID, player)
    if not ok or not questItem then return nil end

    local name = questItem.GetName and questItem:GetName() or ("Quest " .. qID)
    local minLevel = questItem.GetRequiredLevel and questItem:GetRequiredLevel() or 1
    local qLevel = questItem.GetLevel and questItem:GetLevel() or minLevel
    local maxLevel = questItem.GetMaxLevel and questItem:GetMaxLevel() or nil
    local prereqs = questItem.GetPrerequisites and questItem:GetPrerequisites() or nil
    local targetMap = questItem.GetTargetMapID and questItem:GetTargetMapID() or nil
    local objMap = questItem.GetCurrentObjectiveMapID and questItem:GetCurrentObjectiveMapID() or targetMap
    local zoneMap = objMap or targetMap

    local finishers = {}
    if targetMap then
        finishers[#finishers + 1] = { uiMapID = targetMap, instanceID = 1, x = 0, y = 0 }
    end

    return {
        questID = qID,
        name = name,
        source = "BtWQuests",
        minLevel = minLevel or 1,
        questLevel = qLevel or minLevel or 1,
        maxLevel = maxLevel,
        zoneMapID = zoneMap,
        prereqAll = ExtractPrereqQuestIDs(prereqs),
        prereqAny = {},
        exclusiveWith = {},
        blockedAfter = {},
        rewardXP = 0,
        rewardRep = {},
        starters = finishers,
        finishers = finishers,
        objectives = {},
    }
end

function Provider:CollectQuests(snapshot, options)
    local db = self:GetDatabase()
    if not db then return {} end
    local player = self:GetPlayer()
    local records = {}

    local questIDs = options and options.questIDs
    if type(questIDs) == "table" then
        for _, qID in ipairs(questIDs) do
            local rec = self:BuildRecord(qID, db, player)
            if rec then records[qID] = rec end
        end
    elseif type(db.GetQuestList) == "function" then
        local ok, list = pcall(db.GetQuestList, db, player)
        if ok and type(list) == "table" then
            for _, qID in ipairs(list) do
                local rec = self:BuildRecord(qID, db, player)
                if rec then records[qID] = rec end
            end
        end
    end
    return records
end

CR.Providers.Registry:Register(Provider)
