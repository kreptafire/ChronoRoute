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
    autoTrainSkills = true,
    showArrow = true,
    showArrowETA = true,
    showMapLines = true,
    routeSortTracker = true,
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
