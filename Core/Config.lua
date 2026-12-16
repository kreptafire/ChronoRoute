-- SavedVariables configuration and runtime settings accessors.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Config = CR.Config
Config.DEFAULTS = {
    enabled = true,
    mode = "auto",                  -- "auto" | "target" | "dungeon_prep"
    autoPreset = "leveling",        -- "leveling" | "dungeons" | "completionist" | "reputation"
    targetSubMode = "recommended",  -- "focused" | "recommended"
    selectedDungeonID = nil,
    reputationFactionID = nil,
    detourRatio = 0.25,
    solverBudgetMs = 5,
    autoVendorRouting = true,
    autoVendorFreeSlots = 4,
    autoVendorVicinityYards = 180,
    autoRepairCriticalPct = 25,
    autoSellTrash = true,
    autoRepairGear = true,
    autoTrainSkills = true,
    showArrow = true,
    showArrowETA = true,
    showMapLines = true,
    routeSortTracker = true,
    routeSortQuestLog = true,
    autoTrackRouteQuests = true,
    showXPBuffs = true,
    showDungeonBanner = true,
    arrowScale = 1.0,
    arrowPos = nil,
    trackerDockCollapsed = false,
    debug = false,
}

Config.CHAR_DEFAULTS = {
    targetQuests = {},
    manualPinnedQuestID = nil,
    knownFlightNodes = {},
    hearthBindPos = nil,
    skippedSteps = {},
}

local function ApplyDefaults(dst, defaults)
    for key, value in pairs(defaults) do
        if dst[key] == nil then
            if type(value) == "table" then
                dst[key] = {}
                ApplyDefaults(dst[key], value)
            else
                dst[key] = value
            end
        end
    end
end

function Config:Init()
    _G.ChronoRouteDB = _G.ChronoRouteDB or {}
    _G.ChronoRouteCharDB = _G.ChronoRouteCharDB or {}
    ApplyDefaults(_G.ChronoRouteDB, self.DEFAULTS)
    ApplyDefaults(_G.ChronoRouteCharDB, self.CHAR_DEFAULTS)
    self.db = _G.ChronoRouteDB
    self.charDb = _G.ChronoRouteCharDB
end

function Config:Get(key)
    if not self.db then self:Init() end
    return self.db[key]
end

function Config:Set(key, value)
    if not self.db then self:Init() end
    self.db[key] = value
end

function Config:GetTargetQuests()
    if not self.charDb then self:Init() end
    return self.charDb.targetQuests
end

function Config:AddTargetQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return end
    local targets = self:GetTargetQuests()
    for _, existing in ipairs(targets) do
        if existing == questID then return end
    end
    targets[#targets + 1] = questID
end

function Config:ClearTargets()
    if not self.charDb then self:Init() end
    self.charDb.targetQuests = {}
    self.charDb.manualPinnedQuestID = nil
end

function Config:GetSkippedSteps()
    if not self.charDb then self:Init() end
    if type(self.charDb.skippedSteps) ~= "table" then
        self.charDb.skippedSteps = {}
    end
    return self.charDb.skippedSteps
end

function Config:PushSkippedStep(entry)
    if type(entry) ~= "table" then return 0 end
    local list = self:GetSkippedSteps()
    for _, existing in ipairs(list) do
        if entry.kind == "quest" and entry.questID and existing.kind == "quest" and existing.questID == entry.questID then
            return #list
        elseif entry.nodeId and existing.nodeId == entry.nodeId then
            return #list
        end
    end
    local copyIds
    if type(entry.nodeIds) == "table" then
        copyIds = {}
        for i, id in ipairs(entry.nodeIds) do
            copyIds[i] = id
        end
    end
    list[#list + 1] = {
        kind = entry.kind or "node",
        questID = entry.questID,
        nodeId = entry.nodeId,
        nodeIds = copyIds,
        label = entry.label,
    }
    return #list
end

function Config:PopSkippedStep()
    local list = self:GetSkippedSteps()
    if #list == 0 then return nil end
    return table.remove(list)
end

function Config:ClearSkippedSteps()
    if not self.charDb then self:Init() end
    self.charDb.skippedSteps = {}
end

function Config:RemoveSkippedForQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return end
    local list = self:GetSkippedSteps()
    for i = #list, 1, -1 do
        if list[i] and list[i].questID == questID then
            table.remove(list, i)
        end
    end
end

function Config:GetSkippedLookup(activeQuests)
    local skippedQuests = {}
    local skippedNodes = {}
    local list = self:GetSkippedSteps()
    for _, entry in ipairs(list) do
        if entry.kind == "quest" and entry.questID then
            if not (activeQuests and activeQuests[entry.questID]) then
                skippedQuests[entry.questID] = true
            end
        else
            if entry.nodeId then
                skippedNodes[entry.nodeId] = true
            end
            if type(entry.nodeIds) == "table" then
                for _, nid in ipairs(entry.nodeIds) do
                    skippedNodes[nid] = true
                end
            end
        end
    end
    return skippedQuests, skippedNodes
end

function Config:PruneResolvedSkips(snapshot)
    local list = self:GetSkippedSteps()
    if #list == 0 then return end
    local activeQuests = snapshot and snapshot.activeQuests or {}
    local completedQuests = snapshot and snapshot.completedQuests
    local questAPI = CR.Compat and CR.Compat.QuestAPI
    for i = #list, 1, -1 do
        local entry = list[i]
        local qID = entry and entry.questID
        local isDone = false
        if qID then
            if completedQuests and completedQuests[qID] ~= nil then
                isDone = completedQuests[qID] == true
            elseif questAPI and questAPI.IsQuestCompleted then
                isDone = questAPI:IsQuestCompleted(qID) == true
            end
        end
        if isDone then
            table.remove(list, i)
        elseif entry and entry.kind == "quest" and qID and activeQuests[qID] then
            table.remove(list, i)
        end
    end
end
