-- SavedVariables configuration and runtime settings accessors.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Config = CR.Config
Config.DEFAULTS = {
    enabled = true,
    mode = "auto",                  -- "auto" | "target" | "dungeon_prep"
    autoPreset = "leveling",        -- "leveling" | "dungeons" | "completionist" | "reputation" | "turnins"
    targetSubMode = "recommended",  -- "focused" | "recommended"
    selectedDungeonID = nil,
    reputationFactionID = nil,
    detourRatio = 0.25,
    solverBudgetMs = 6.5,
    autoVendorRouting = true,
    vendorRoutingMode = "notify",   -- "notify" | "auto"
    autoVendorFreeSlots = 4,
    autoVendorVicinityYards = 180,
    autoRepairCriticalPct = 25,
    autoSellTrash = true,
    autoRepairGear = true,
    enableAuctionatorPricing = true,
    ahCutPct = 0.05,
    ahDepositPct = 0.15,
    ahMinItemProfitCopper = 5000,
    ahNotifyMinTotalGainCopper = 50000,
    ahVicinityYards = 450,
    autoHearthRouting = true,
    autoTrainSkills = true,
    classTrainerRoutingMode = "notify", -- "notify" | "auto"
    showClassTrainerBanner = true,
    classTrainerVicinityYards = 350,
    showArrow = true,
    showArrowETA = true,
    showMapLines = true,
    routeSortTracker = true,
    routeSortQuestLog = false,
    autoTrackRouteQuests = true,
    showXPBuffs = true,
    xpBuffRefreshLeadSeconds = 300,
    showDungeonBanner = true,
    showVendorBanner = true,
    showAHBagMarkers = true,
    showQuestTips = true,
    includeClassQuests = true,
    includeProfessions = true,
    arrowScale = 1.0,
    arrowPos = nil,
    arrowLocked = true,
    trackerDockCollapsed = false,
    observedFlightDurations = {},
    observedFlightPaths = {},
    debug = false,
    perfMonitor = true,
}

Config.CHAR_DEFAULTS = {
    targetQuests = {},
    manualPinnedQuestID = nil,
    preferredStartZoneID = nil,
    preferredStartZoneName = nil,
    knownFlightNodes = {},
    observedFlightContinents = {},
    observedFlightDurations = {},
    observedFlightPaths = {},
    discoveredFlightNodes = {},
    hearthBindPos = nil,
    hearthBindLocation = nil,
    skippedSteps = {},
    boughtRecipes = {},
    lastTrainedLevel = nil,
    dismissedTrainLevel = nil,
    committedPlan = nil,
}

Config.CHAR_SCOPED_KEYS = {
    mode = true,
    autoPreset = true,
    targetSubMode = true,
    selectedDungeonID = true,
    reputationFactionID = true,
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
    if not _G.ChronoRouteDB._migratedDefaultQuestLogSortOff then
        _G.ChronoRouteDB.routeSortQuestLog = false
        _G.ChronoRouteDB._migratedDefaultQuestLogSortOff = true
    end
    if not _G.ChronoRouteDB._migratedSmoothSolverBudget then
        if _G.ChronoRouteDB.solverBudgetMs == 5 then
            _G.ChronoRouteDB.solverBudgetMs = 4.0
        end
        _G.ChronoRouteDB._migratedSmoothSolverBudget = true
    end
    if not _G.ChronoRouteDB._migratedSmartRouterBudgetV2 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5 then
            _G.ChronoRouteDB.solverBudgetMs = 4.0
        end
        _G.ChronoRouteDB._migratedSmartRouterBudgetV2 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV3 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5 or _G.ChronoRouteDB.solverBudgetMs == 2.0 then
            _G.ChronoRouteDB.solverBudgetMs = 4.0
        end
        _G.ChronoRouteDB._migratedSolverBudgetV3 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV4 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5
            or _G.ChronoRouteDB.solverBudgetMs == 2.0
            or _G.ChronoRouteDB.solverBudgetMs == 4.0
            or _G.ChronoRouteDB.solverBudgetMs == 5
        then
            _G.ChronoRouteDB.solverBudgetMs = 6.5
        end
        _G.ChronoRouteDB._migratedSolverBudgetV4 = true
    end
    self.db = _G.ChronoRouteDB
    self.charDb = _G.ChronoRouteCharDB
    for key in pairs(self.CHAR_SCOPED_KEYS) do
        if self.charDb[key] == nil then
            if self.db[key] ~= nil then
                self.charDb[key] = self.db[key]
            elseif self.DEFAULTS[key] ~= nil then
                self.charDb[key] = self.DEFAULTS[key]
            end
        end
    end
end

function Config:Get(key)
    if not self.db then self:Init() end
    if self.CHAR_SCOPED_KEYS[key] and self.charDb and self.charDb[key] ~= nil then
        return self.charDb[key]
    end
    return self.db[key]
end

function Config:Set(key, value)
    if not self.db then self:Init() end
    self.db[key] = value
    if self.CHAR_SCOPED_KEYS[key] and self.charDb then
        self.charDb[key] = value
    end
end

function Config:GetPreferredStartZone()
    if not self.charDb then self:Init() end
    return self.charDb.preferredStartZoneID, self.charDb.preferredStartZoneName
end

function Config:SetPreferredStartZone(uiMapID, zoneName)
    if not self.charDb then self:Init() end
    if type(uiMapID) == "number" and uiMapID > 0 then
        self.charDb.preferredStartZoneID = uiMapID
        self.charDb.preferredStartZoneName = (type(zoneName) == "string" and zoneName ~= "") and zoneName or nil
    else
        self.charDb.preferredStartZoneID = nil
        self.charDb.preferredStartZoneName = nil
    end
end

function Config:ClearPreferredStartZone()
    if not self.charDb then self:Init() end
    self.charDb.preferredStartZoneID = nil
    self.charDb.preferredStartZoneName = nil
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

function Config:GetCommittedPlan()
    if not self.charDb then self:Init() end
    local saved = self.charDb and self.charDb.committedPlan
    if type(saved) ~= "table" or type(saved.orderedNodes) ~= "table" or #saved.orderedNodes == 0 then
        return nil
    end
    return saved
end

function Config:SaveCommittedPlan(plan)
    if not self.charDb then self:Init() end
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" or not plan.modeSignature then
        return
    end
    local nodes = {}
    local activeCopy = nil
    if type(plan.activeQuestIDs) == "table" then
        activeCopy = {}
        for _, qID in ipairs(plan.activeQuestIDs) do
            if type(qID) == "number" and qID > 0 then
                activeCopy[#activeCopy + 1] = qID
            end
        end
    end
    local digestParts = {
        tostring(plan.modeSignature),
        tostring(plan.originInstanceID or 1),
        activeCopy and ("act:" .. table.concat(activeCopy, ",")) or "",
    }
    for _, node in ipairs(plan.orderedNodes) do
        if #nodes >= 30 then break end
        local k = node and node.kind
        local isEphemeral = (k == "vendor" or k == "auction" or k == "bind_hearth" or k == "dead_release" or k == "corpse_run" or k == "spirit_healer" or k == "prof_trainer" or k == "prof_recipe" or k == "class_trainer")
        if node and node.id and not isEphemeral then
            local objCopy = nil
            if type(node.objectiveIndices) == "table" and #node.objectiveIndices > 0 then
                objCopy = {}
                for i, idx in ipairs(node.objectiveIndices) do
                    objCopy[i] = idx
                end
            end
            nodes[#nodes + 1] = {
                id = node.id,
                kind = node.kind,
                questID = node.questID,
                objectiveIndices = objCopy,
            }
            digestParts[#digestParts + 1] = tostring(node.id)
        end
    end
    if #nodes == 0 then return end
    local digest = table.concat(digestParts, "|")
    if self._lastCommittedDigest == digest and self.charDb.committedPlan then
        return
    end
    self._lastCommittedDigest = digest
    self.charDb.committedPlan = {
        modeSignature = plan.modeSignature,
        originInstanceID = plan.originInstanceID,
        orderedNodes = nodes,
        activeQuestIDs = activeCopy,
    }
end

function Config:ClearCommittedPlan()
    if not self.charDb then self:Init() end
    self.charDb.committedPlan = nil
    self._lastCommittedDigest = nil
end
