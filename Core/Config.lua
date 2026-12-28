-- SavedVariables configuration and runtime settings accessors.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Config = CR.Config
Config.DEFAULTS = {
    enabled = true,
    autoEnabled = true,
    mode = "auto",                  -- "auto" | "target" | "dungeon_prep"
    autoPreset = "leveling",        -- "leveling" | "gold" | "dungeons" | "completionist" | "reputation" | "turnins"
    targetSubMode = "recommended",  -- "focused" | "recommended"
    selectedDungeonID = nil,
    reputationFactionID = nil,
    detourRatio = 0.25,
    solverBudgetMs = 2.5,
    solverPolicy = "neural",        -- "neural" | "classic"
    navEngine = "chrononav",        -- "chrononav" | "apr" (side-by-side fallback toggle)
    unifiedNavMetric = true,        -- Use ChronoNav CNH1 G_portal macro distances in TravelOracle/RouteSolver
    showPreviewChain = true,        -- multi-step geodesic preview chain (ChronoNav)
    pathSafety = 0.5,               -- 0.0 = Direct, 0.5 = Balanced, 1.0 = Roads / Avoid Mobs
    pathSafetyAuto = true,          -- Automatically adapt pathSafety to player level vs zone level
    autoVendorRouting = true,
    vendorRoutingMode = "auto",     -- "notify" | "auto"
    autoVendorFreeSlots = 3,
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
    autoLeyLineRouting = true,
    autoRouteLeyLines = true,
    autoTrainSkills = true,
    classTrainerRoutingMode = "notify", -- "notify" | "auto"
    showClassTrainerBanner = true,
    classTrainerVicinityYards = 350,
    showArrow = true,
    showArrowETA = true,
    showOverlayArrow = false,
    showMapLines = true,
    routeSortTracker = true,
    routeSortQuestLog = false,
    autoTrackRouteQuests = true,
    showXPBuffs = true,
    xpBuffRefreshLeadSeconds = 600,
    showDungeonBanner = true,
    showProfessionBanner = true,
    showClassQuestBanner = true,
    showVendorBanner = true,
    showAHBagMarkers = true,
    showQuestTips = true,
    includeClassQuests = true,
    includeProfessions = false,
    includePvPQuests = false,
    arrowScale = 1.0,
    arrowPos = nil,
    arrowLocked = true,
    trackerDockCollapsed = false,
    observedFlightDurations = {},
    observedFlightPaths = {},
    observedBoatDurations = {},
    observedBoatPaths = {},
    observedLeyLines = {},
    observedConvergences = {},
    observedEntities = {},
    observedItemDrops = {},
    observedQuestData = {},
    debug = false,
    perfMonitor = true,
    perfLiveAlerts = false,
}

Config.CHAR_DEFAULTS = {
    targetQuests = {},
    manualPinnedQuestID = nil,
    prePinRouteState = nil,
    preAutoPriorityCommittedPlan = nil,
    autoPriorityQuestID = nil,
    autoPriorityKind = nil,
    preferredStartZoneID = nil,
    preferredStartZoneName = nil,
    activeCampaignLabel = nil,
    activeCampaignMeta = nil,
    knownFlightNodes = {},
    observedFlightContinents = {},
    observedFlightDurations = {},
    observedFlightPaths = {},
    observedBoatDurations = {},
    observedBoatPaths = {},
    observedLeyLines = {},
    observedConvergences = {},
    discoveredFlightNodes = {},
    hearthBindPos = nil,
    hearthBindLocation = nil,
    skippedSteps = {},
    boughtRecipes = {},
    lastTrainedLevel = nil,
    dismissedTrainLevel = nil,
    committedPlan = nil,
    timedQuests = {},
    sessionState = nil,
    completedRepeatableQuests = {},
    lastDeathPos = nil,
    classQuestRouteMode = "interleave",
    focusedClassQuestIDs = {},
}

Config.CHAR_SCOPED_KEYS = {
    autoEnabled = true,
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
    if not _G.ChronoRouteDB._migratedDefaultChronoNav then
        if _G.ChronoRouteDB.navEngine == "apr" then
            _G.ChronoRouteDB.navEngine = "chrononav"
        end
        _G.ChronoRouteDB._migratedDefaultChronoNav = true
    end
    if not _G.ChronoRouteDB._migratedPerfLiveAlertsOffV1 then
        _G.ChronoRouteDB.perfLiveAlerts = false
        _G.ChronoRouteDB._migratedPerfLiveAlertsOffV1 = true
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
    if not _G.ChronoRouteDB._migratedSolverBudgetV5 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5
            or _G.ChronoRouteDB.solverBudgetMs == 2.0
            or _G.ChronoRouteDB.solverBudgetMs == 4.0
            or _G.ChronoRouteDB.solverBudgetMs == 5
            or _G.ChronoRouteDB.solverBudgetMs == 6.5
        then
            _G.ChronoRouteDB.solverBudgetMs = 4.5
        end
        _G.ChronoRouteDB._migratedSolverBudgetV5 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV6 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5
            or _G.ChronoRouteDB.solverBudgetMs == 2.0
            or _G.ChronoRouteDB.solverBudgetMs == 4.0
            or _G.ChronoRouteDB.solverBudgetMs == 4.5
            or _G.ChronoRouteDB.solverBudgetMs == 5
            or _G.ChronoRouteDB.solverBudgetMs == 6.5
        then
            _G.ChronoRouteDB.solverBudgetMs = 2.5
        end
        _G.ChronoRouteDB._migratedSolverBudgetV6 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV7 then
        if _G.ChronoRouteDB.solverBudgetMs == 1.5
            or _G.ChronoRouteDB.solverBudgetMs == 2.0
            or _G.ChronoRouteDB.solverBudgetMs == 2.5
            or _G.ChronoRouteDB.solverBudgetMs == 4.0
            or _G.ChronoRouteDB.solverBudgetMs == 4.5
            or _G.ChronoRouteDB.solverBudgetMs == 5
            or _G.ChronoRouteDB.solverBudgetMs == 6.5
        then
            _G.ChronoRouteDB.solverBudgetMs = 1.25
        end
        _G.ChronoRouteDB._migratedSolverBudgetV7 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV8 then
        local b = _G.ChronoRouteDB.solverBudgetMs
        if b == 1.25 or b == 1.5 or b == 2.0 or b == 2.5 or b == 4.0 or b == 4.5 or b == 5 or b == 6.5 then
            _G.ChronoRouteDB.solverBudgetMs = 0.65
        end
        _G.ChronoRouteDB._migratedSolverBudgetV8 = true
    end
    if not _G.ChronoRouteDB._migratedSolverBudgetV9 then
        local b = _G.ChronoRouteDB.solverBudgetMs
        if b == 0.65 or b == 1.25 or b == 1.5 or b == 2.0 or b == 4.0 or b == 4.5 or b == 5 or b == 6.5 then
            _G.ChronoRouteDB.solverBudgetMs = 2.5
        end
        _G.ChronoRouteDB._migratedSolverBudgetV9 = true
    end
    if not _G.ChronoRouteDB._migratedXPBuffLeadV2 then
        if _G.ChronoRouteDB.xpBuffRefreshLeadSeconds == 300 then
            _G.ChronoRouteDB.xpBuffRefreshLeadSeconds = 600
        end
        _G.ChronoRouteDB._migratedXPBuffLeadV2 = true
    end
    if not _G.ChronoRouteDB._migratedVendorInterleaveV1 then
        if _G.ChronoRouteDB.vendorRoutingMode == "notify" then
            _G.ChronoRouteDB.vendorRoutingMode = "auto"
        end
        _G.ChronoRouteDB._migratedVendorInterleaveV1 = true
    end
    if not _G.ChronoRouteDB._migratedSeparateProfBannerV1 then
        _G.ChronoRouteDB.includeProfessions = false
        _G.ChronoRouteDB._migratedSeparateProfBannerV1 = true
    end
    if not _G.ChronoRouteDB._migratedOverlayArrowOffV1 then
        _G.ChronoRouteDB.showOverlayArrow = false
        _G.ChronoRouteDB._migratedOverlayArrowOffV1 = true
    end
    if not _G.ChronoRouteDB._migratedVendorFreeSlotsV1 then
        if _G.ChronoRouteDB.autoVendorFreeSlots == 4 then
            _G.ChronoRouteDB.autoVendorFreeSlots = 3
        end
        _G.ChronoRouteDB._migratedVendorFreeSlotsV1 = true
    end
    self.db = _G.ChronoRouteDB
    self.charDb = _G.ChronoRouteCharDB
    for key in pairs(self.CHAR_SCOPED_KEYS) do
        if self.charDb[key] == nil then
            if key == "autoPreset" then
                self.charDb[key] = self:GetDefaultAutoPreset()
            elseif key == "selectedDungeonID" or key == "reputationFactionID" or key == "targetSubMode" then
                self.charDb[key] = self.DEFAULTS[key]
            elseif self.db[key] ~= nil then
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

function Config:GetAll()
    if not self.db then self:Init() end
    local out = {}
    if type(self.db) == "table" then
        for k, v in pairs(self.db) do
            out[k] = v
        end
    end
    if type(self.charDb) == "table" then
        for key in pairs(self.CHAR_SCOPED_KEYS) do
            if self.charDb[key] ~= nil then
                out[key] = self.charDb[key]
            end
        end
    end
    return out
end

function Config:Set(key, value)
    if not self.db then self:Init() end
    if key == "pathSafety" and type(value) == "number" then
        self.db.pathSafetyAuto = false
    end
    if self.CHAR_SCOPED_KEYS[key] and self.charDb then
        self.charDb[key] = value
        return
    end
    self.db[key] = value
end

function Config:SetExplicitAutoPreset(preset)
    if not self.db then self:Init() end
    self:Set("autoPreset", preset)
    if self.charDb then
        self.charDb._explicitAutoPreset = true
    end
end

function Config:IsAutoEnabled()
    return self:Get("autoEnabled") ~= false
end

function Config:IsUnifiedNavMetricEnabled()
    return self:Get("unifiedNavMetric") ~= false
end

function Config:IsPathSafetyAuto()
    return self:Get("pathSafetyAuto") ~= false
end

--- Computes automatic pathSafety in [0.50, 1.00] from playerLevel vs zone level range(s).
-- Minimum floor in Auto mode is 0.50 (50% Balanced) so road affinity is always preserved.
-- At-level ([min, max]) -> 0.50; zone greatly above player (+8 over min) -> 1.00;
-- player above zone (> max) or safe zone -> 0.50; cross-zone uses max danger.
function Config:ComputeAutoPathSafety(playerLevel, fromZoneID, toZoneID)
    local lvl = (type(playerLevel) == "number" and playerLevel > 0) and playerLevel or nil
    if not lvl then
        local snapLvl = CR.lastSnapshot and CR.lastSnapshot.level
        if type(snapLvl) == "number" and snapLvl > 0 then
            lvl = snapLvl
        elseif _G.UnitLevel then
            local ok, ul = pcall(_G.UnitLevel, "player")
            if ok and type(ul) == "number" and ul > 0 then lvl = ul end
        end
    end
    if not lvl then
        return 0.5, "unknown", nil
    end

    local fz = fromZoneID
    if not fz then
        local cap = CR.Compat and CR.Compat.CharacterAPI
        local pos = cap and cap.GetPosition and cap:GetPosition()
        fz = (pos and pos.uiMapID)
            or (CR.lastSnapshot and CR.lastSnapshot.position and CR.lastSnapshot.position.uiMapID)
            or (_G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetBestMapForUnit("player"))
            or nil
    end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or type(net.GetZoneMobInfo) ~= "function" then
        return 0.5, "unknown", nil
    end

    local sawOutdoor = false
    local sawSafe = false
    local safeInfo = nil
    local bestRaw = -1
    local bestReason = "unknown"
    local bestInfo = nil

    for pass = 1, 2 do
        local zid = (pass == 1) and fz or toZoneID
        if zid and (pass == 1 or zid ~= fz) then
            local info = net:GetZoneMobInfo(zid)
            if info then
                if info.safe == true then
                    sawSafe = true
                    if not safeInfo then safeInfo = info end
                else
                    sawOutdoor = true
                    local zMin = info.min or 1
                    local zMax = info.max or zMin
                    local raw, reason
                    if lvl >= zMin and lvl <= zMax then
                        raw, reason = 0.50, "at_level"
                    elseif lvl < zMin then
                        local delta = zMin - lvl
                        raw = 0.50 + 0.50 * math.min(1, delta / 8)
                        reason = "high_danger"
                    else
                        raw, reason = 0.50, "low_danger"
                    end
                    if raw > bestRaw then
                        bestRaw = raw
                        bestReason = reason
                        bestInfo = info
                    end
                end
            end
        end
    end

    if not sawOutdoor then
        if sawSafe then
            return 0.5, "safe_zone", safeInfo
        end
        return 0.5, "unknown", nil
    end

    local rounded = math.floor(bestRaw * 20 + 0.5) / 20
    if rounded < 0.5 then rounded = 0.5 elseif rounded > 1 then rounded = 1 end
    return rounded, bestReason, bestInfo
end

--- Returns effective pathSafety in [0, 1], isAuto flag, and reason string.
function Config:GetEffectivePathSafety(snapshot, fromZoneID, toZoneID)
    if self:IsPathSafetyAuto() then
        local lvl = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0) and snapshot.level or nil
        local fz = fromZoneID or (snapshot and snapshot.position and snapshot.position.uiMapID) or nil
        local s, reason = self:ComputeAutoPathSafety(lvl, fz, toZoneID)
        return s, true, reason
    end
    local v = tonumber(self:Get("pathSafety")) or 0.5
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    return v, false, "manual"
end

function Config:SetAutoEnabled(val)
    self:Set("autoEnabled", val == true)
end

function Config:IsMaxLevel(snapshot)
    local cap = CR.Compat and CR.Compat.CharacterAPI
    if cap and type(cap.IsMaxLevel) == "function" then
        return cap:IsMaxLevel(snapshot) == true
    end
    local pLevel = (type(snapshot) == "table" and tonumber(snapshot.level))
        or (CR.lastSnapshot and tonumber(CR.lastSnapshot.level))
        or 1
    return pLevel >= 60
end

function Config:GetDefaultAutoPreset(snapshot)
    return self:IsMaxLevel(snapshot) and "gold" or "leveling"
end

function Config:GetEffectiveAutoPreset(snapshot, rawPreset)
    local preset = rawPreset
    if preset == nil then
        preset = self:Get("autoPreset")
    end
    if type(preset) ~= "string" or preset == "" then
        return self:GetDefaultAutoPreset(snapshot)
    end
    if preset == "leveling" and self:IsMaxLevel(snapshot) then
        return "gold"
    end
    return preset
end

function Config:PromoteMaxLevelPreset(snapshot)
    if self:IsMaxLevel(snapshot) and self:Get("autoPreset") == "leveling" then
        self:Set("autoPreset", "gold")
        return true
    end
    local pLevel = (type(snapshot) == "table" and tonumber(snapshot.level))
        or (CR.lastSnapshot and tonumber(CR.lastSnapshot.level))
        or (type(_G.UnitLevel) == "function" and tonumber(_G.UnitLevel("player")))
        or nil
    if type(pLevel) == "number" and pLevel > 0 and not self:IsMaxLevel(snapshot)
        and self.charDb and self.charDb.autoPreset == "gold"
        and self.charDb._explicitAutoPreset ~= true
    then
        self.charDb.autoPreset = "leveling"
        return true
    end
    return false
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
    self.charDb.prePinRouteState = nil
    self.charDb.preAutoPriorityCommittedPlan = nil
    self.charDb.autoPriorityQuestID = nil
    self.charDb.autoPriorityKind = nil
    self.charDb.activeCampaignLabel = nil
    self.charDb.activeCampaignMeta = nil
end

function Config:GetAutoPriorityQuestID(snapshot)
    if not self.charDb then self:Init() end
    if self:Get("mode") ~= "auto" then return nil, nil end
    local qID = self.charDb.autoPriorityQuestID
    local kind = self.charDb.autoPriorityKind
    if type(qID) ~= "number" or qID <= 0 then
        return nil, nil
    end
    if snapshot and type(snapshot.activeQuests) == "table" then
        local aq = snapshot.activeQuests[qID]
        if kind == "class_focus" then
            if CR.IsQuestCompleted and CR.IsQuestCompleted(qID, snapshot) then
                self.charDb.autoPriorityQuestID = nil
                self.charDb.autoPriorityKind = nil
                if self.charDb.classQuestRouteMode == "focus" then
                    self.charDb.classQuestRouteMode = "interleave"
                end
                return nil, nil
            end
            return qID, kind
        end
        if not aq then
            self.charDb.autoPriorityQuestID = nil
            self.charDb.autoPriorityKind = nil
            return nil, nil
        end
        if kind == "objective" and aq.isComplete == true then
            self.charDb.autoPriorityQuestID = nil
            self.charDb.autoPriorityKind = nil
            return nil, nil
        end
    end
    return qID, kind or "objective"
end

function Config:SetAutoPriorityQuestID(questID, kind)
    if not self.charDb then self:Init() end
    if type(questID) ~= "number" or questID <= 0 then
        self.charDb.autoPriorityQuestID = nil
        self.charDb.autoPriorityKind = nil
        return
    end
    self.charDb.autoPriorityQuestID = questID
    self.charDb.autoPriorityKind = kind or "objective"
end

function Config:ClearAutoPriorityQuestID()
    if not self.charDb then self:Init() end
    self.charDb.autoPriorityQuestID = nil
    self.charDb.autoPriorityKind = nil
end

function Config:GetEffectivePinnedQuestID(snapshot)
    if not self.charDb then self:Init() end
    local mode = self:Get("mode")
    if mode == "target" then
        return self.charDb.manualPinnedQuestID
    elseif mode == "auto" then
        local qID = self:GetAutoPriorityQuestID(snapshot)
        return qID or self.charDb.manualPinnedQuestID
    end
    return self.charDb.manualPinnedQuestID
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
    self._skipRevision = (self._skipRevision or 0) + 1
    return #list
end

function Config:AddSkippedStep(nodeId, questID, label)
    local isPickup = type(nodeId) == "string" and nodeId:sub(1, 7) == "pickup:"
    return self:PushSkippedStep({
        kind = isPickup and "quest" or "node",
        questID = questID,
        nodeId = nodeId,
        nodeIds = nodeId and { nodeId } or nil,
        label = label,
    })
end

function Config:PopSkippedStep()
    local list = self:GetSkippedSteps()
    if #list == 0 then return nil end
    self._skipRevision = (self._skipRevision or 0) + 1
    return table.remove(list)
end

function Config:RemoveSkippedStepAt(index)
    local list = self:GetSkippedSteps()
    if type(index) ~= "number" or index < 1 or index > #list then
        return nil
    end
    local idx = math.floor(index)
    if idx < 1 or idx > #list then return nil end
    self._skipRevision = (self._skipRevision or 0) + 1
    return table.remove(list, idx)
end

function Config:RemoveSkippedEntry(nodeId, questID)
    local list = self:GetSkippedSteps()
    for i = #list, 1, -1 do
        local entry = list[i]
        if entry and ((nodeId and entry.nodeId == nodeId) or (questID and entry.questID == questID)) then
            self._skipRevision = (self._skipRevision or 0) + 1
            return table.remove(list, i)
        end
    end
    return nil
end

function Config:ClearSkippedSteps()
    if not self.charDb then self:Init() end
    self.charDb.skippedSteps = {}
    self._skipRevision = (self._skipRevision or 0) + 1
end

function Config:RemoveSkippedForQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return end
    local list = self:GetSkippedSteps()
    local removed = false
    for i = #list, 1, -1 do
        if list[i] and list[i].questID == questID then
            table.remove(list, i)
            removed = true
        end
    end
    if removed then
        self._skipRevision = (self._skipRevision or 0) + 1
    end
end

function Config:GetSkippedLookup(activeQuests)
    local skippedQuests = {}
    local skippedNodes = {}
    local skippedActiveQuests = {}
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
            if type(entry.questID) == "number" and entry.questID > 0 then
                skippedActiveQuests[entry.questID] = true
            end
        end
    end
    return skippedQuests, skippedNodes, skippedActiveQuests
end

function Config:IsQuestOrNodeSkipped(questID, nodeId, activeQuests)
    local act = activeQuests
    if act == nil and CR.lastSnapshot then
        act = CR.lastSnapshot.activeQuests
    end
    local sq, sn, saq = self:GetSkippedLookup(act)
    if nodeId and sn[nodeId] then
        return true
    end
    if type(questID) == "number" and questID > 0 and (sq[questID] or saq[questID]) then
        return true
    end
    return false
end

function Config:PruneResolvedSkips(snapshot)
    local list = self:GetSkippedSteps()
    if #list == 0 then return end
    local activeQuests = snapshot and snapshot.activeQuests or {}
    local completedQuests = snapshot and snapshot.completedQuests
    local questAPI = CR.Compat and CR.Compat.QuestAPI
    local changed = false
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
            changed = true
        elseif entry and entry.kind == "quest" and qID and activeQuests[qID] then
            table.remove(list, i)
            changed = true
        end
    end
    if changed then
        self._skipRevision = (self._skipRevision or 0) + 1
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
    local ho = CR.Solver and CR.Solver.HorizonOrchestrator
    local arcCopy = (ho and ho.CloneTransitArc and plan.activeJourneyCommitment)
        and ho:CloneTransitArc(plan.activeJourneyCommitment) or nil
    local chapCopy = (ho and ho.CloneChapter and plan.activeChapter)
        and ho:CloneChapter(plan.activeChapter) or nil
    if arcCopy then
        digestParts[#digestParts + 1] = string.format("jc:%s:%s:%d:%d",
            tostring(arcCopy.targetNodeID),
            tostring(arcCopy.transitEngaged == true),
            arcCopy.legsCompleted or 0,
            type(arcCopy.transportTokens) == "table" and #arcCopy.transportTokens or 0
        )
    end
    if chapCopy then
        digestParts[#digestParts + 1] = string.format("ch:%s:%s",
            tostring(chapCopy.uiMapID),
            tostring(chapCopy.instanceID or 1)
        )
    end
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
        activeJourneyCommitment = arcCopy,
        activeChapter = chapCopy,
    }
end

function Config:ClearCommittedPlan()
    if not self.charDb then self:Init() end
    self.charDb.committedPlan = nil
    self._lastCommittedDigest = nil
end

function Config:SyncTimedQuests(activeQuests, nowEpoch)
    if not self.charDb then self:Init() end
    if type(self.charDb.timedQuests) ~= "table" then
        self.charDb.timedQuests = {}
    end
    local store = self.charDb.timedQuests
    if type(activeQuests) ~= "table" then
        return store
    end
    local ne = nowEpoch or (_G.time and _G.time()) or nil
    for qID in pairs(store) do
        local aq = activeQuests[qID]
        if not aq then
            store[qID] = nil
        elseif ne and type(store[qID].deadlineEpoch) == "number" and store[qID].deadlineEpoch <= ne then
            store[qID] = nil
        end
    end
    for qID, aq in pairs(activeQuests) do
        if type(qID) == "number" and qID > 0 and type(aq) == "table" and type(aq.deadlineEpoch) == "number" then
            if not ne or aq.deadlineEpoch > ne then
                store[qID] = {
                    deadlineEpoch = aq.deadlineEpoch,
                    totalSeconds = aq.timeTotal,
                }
            else
                store[qID] = nil
            end
        end
    end
    return store
end

function Config:SaveSessionState(state)
    if not self.charDb then self:Init() end
    if type(state) ~= "table" then
        self.charDb.sessionState = nil
        return
    end
    local cjCopy = nil
    if type(state.committedJourney) == "table" then
        local cj = state.committedJourney
        local tokCopy = nil
        if type(cj.tokens) == "table" then
            tokCopy = {}
            for i, t in ipairs(cj.tokens) do
                tokCopy[i] = t
            end
        end
        local lfpCopy = nil
        if type(cj.lastFromPos) == "table" then
            lfpCopy = {
                x = cj.lastFromPos.x,
                y = cj.lastFromPos.y,
                instanceID = cj.lastFromPos.instanceID,
                uiMapID = cj.lastFromPos.uiMapID,
            }
        end
        cjCopy = {
            targetKey = cj.targetKey,
            tokens = tokCopy,
            initialHubDist = cj.initialHubDist,
            lastFromPos = lfpCopy,
        }
    end
    local uiCopy = nil
    if type(state.uiState) == "table" then
        uiCopy = {
            dungeonBannerDismissed = state.uiState.dungeonBannerDismissed == true,
            vendorBannerDismissed = state.uiState.vendorBannerDismissed == true,
        }
    end
    self.charDb.sessionState = {
        savedAt = state.savedAt or (_G.time and _G.time()) or 0,
        modeSignature = state.modeSignature,
        originInstanceID = state.originInstanceID,
        committedJourney = cjCopy,
        lastSteerNodeID = state.lastSteerNodeID,
        lastQuestBagSig = state.lastQuestBagSig,
        lastQuestObjSig = state.lastQuestObjSig,
        lastQuestObjFinSig = state.lastQuestObjFinSig,
        uiState = uiCopy,
    }
end

function Config:GetSessionState()
    if not self.charDb then self:Init() end
    return self.charDb and self.charDb.sessionState or nil
end

function Config:MarkRepeatableCompleted(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if not self.charDb then self:Init() end
    if type(self.charDb.completedRepeatableQuests) ~= "table" then
        self.charDb.completedRepeatableQuests = {}
    end
    self.charDb.completedRepeatableQuests[questID] = true
    return true
end

function Config:IsRepeatableCompleted(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local tbl = self.charDb and self.charDb.completedRepeatableQuests
    return (type(tbl) == "table" and tbl[questID] == true) or false
end

function Config:ClearRepeatableCompleted(questID)
    if not self.charDb then self:Init() end
    if questID == nil then
        self.charDb.completedRepeatableQuests = {}
    elseif type(self.charDb.completedRepeatableQuests) == "table" then
        self.charDb.completedRepeatableQuests[questID] = nil
    end
end

local function LeyLineBucketKey(nodeKind)
    if nodeKind == "elemental_convergence" then
        return "observedConvergences"
    end
    return "observedLeyLines"
end

function Config:RecordObservedLeyLine(nodeKind, uiMapID, x, y, name, confirmed)
    if type(uiMapID) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
        return false, nil
    end
    if not self.db then self:Init() end
    local bucketName = LeyLineBucketKey(nodeKind)
    if type(self.db[bucketName]) ~= "table" then
        self.db[bucketName] = {}
    end
    local mapBucket = self.db[bucketName][uiMapID]
    if type(mapBucket) ~= "table" then
        mapBucket = {}
        self.db[bucketName][uiMapID] = mapBucket
    end
    local rx = math.floor(x * 10 + 0.5) / 10
    local ry = math.floor(y * 10 + 0.5) / 10
    local now = (_G.time and _G.time()) or 0
    for _, existing in ipairs(mapBucket) do
        if existing and type(existing.x) == "number" and type(existing.y) == "number" then
            local dx = existing.x - rx
            local dy = existing.y - ry
            if (dx * dx + dy * dy) <= (0.6 * 0.6) then
                if confirmed == true then existing.confirmed = true end
                if type(name) == "string" and name ~= "" and (not existing.name or existing.name == "") then
                    existing.name = name
                end
                existing.lastSeen = now
                return false, existing
            end
        end
    end
    local entry = {
        uiMapID = uiMapID,
        x = rx,
        y = ry,
        name = (type(name) == "string" and name ~= "") and name or nil,
        confirmed = (confirmed == true),
        lastSeen = now,
    }
    mapBucket[#mapBucket + 1] = entry
    return true, entry
end

function Config:GetObservedLeyLines(nodeKind, uiMapID)
    if not self.db then self:Init() end
    local bucketName = LeyLineBucketKey(nodeKind)
    local root = self.db and self.db[bucketName]
    if type(root) ~= "table" then return {} end
    if uiMapID ~= nil then
        local list = root[uiMapID]
        return (type(list) == "table") and list or {}
    end
    local all = {}
    for _, list in pairs(root) do
        if type(list) == "table" then
            for _, entry in ipairs(list) do
                all[#all + 1] = entry
            end
        end
    end
    return all
end

function Config:ClearObservedLeyLines(nodeKind)
    if not self.db then self:Init() end
    local bucketName = LeyLineBucketKey(nodeKind)
    self.db[bucketName] = {}
end

function Config:GetCharIneligibleQuests()
    if not self.charDb then self:Init() end
    if type(self.charDb.ineligibleQuests) ~= "table" then
        self.charDb.ineligibleQuests = {}
    end
    return self.charDb.ineligibleQuests
end

function Config:GetRecordedIneligibleQuests()
    if not self.db then self:Init() end
    if type(self.db.recordedIneligibleQuests) ~= "table" then
        self.db.recordedIneligibleQuests = {}
    end
    return self.db.recordedIneligibleQuests
end

local function ShallowCopyReps(reps)
    if type(reps) ~= "table" then return nil end
    local out, hasAny = {}, false
    for k, v in pairs(reps) do
        if type(k) == "number" and type(v) == "number" then
            out[k] = v
            hasAny = true
        end
    end
    return hasAny and out or nil
end

local function CopyStarterPos(pos)
    if type(pos) ~= "table" or type(pos.x) ~= "number" or type(pos.y) ~= "number" then
        return nil
    end
    return {
        uiMapID = pos.uiMapID,
        instanceID = pos.instanceID,
        x = pos.x,
        y = pos.y,
        coordSpace = pos.coordSpace,
    }
end

function Config:RecordIneligibleQuest(questID, info)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    info = info or {}
    local now = (_G.time and _G.time()) or (_G.GetTime and math.floor(_G.GetTime())) or 0
    local charMap = self:GetCharIneligibleQuests()
    local prevChar = charMap[questID]
    local missCount = (type(prevChar) == "table" and prevChar.missCount or 0) + 1
    charMap[questID] = {
        npcID = info.npcID,
        zoneMapID = info.zoneMapID,
        starterPos = CopyStarterPos(info.starterPos) or (type(prevChar) == "table" and prevChar.starterPos) or nil,
        level = info.level,
        reason = info.reason or "npc_not_offered",
        missCount = missCount,
        pendingRecheck = nil,
        observedAt = now,
    }

    local recMap = self:GetRecordedIneligibleQuests()
    local prev = recMap[questID]
    local copyZone = nil
    if type(info.activeZoneQuests) == "table" then
        copyZone = {}
        for i, q in ipairs(info.activeZoneQuests) do
            if i <= 15 then copyZone[i] = q end
        end
    end
    local copyReps = ShallowCopyReps(info.reps)
    recMap[questID] = {
        questID = questID,
        name = info.name or (prev and prev.name) or nil,
        npcID = info.npcID or (prev and prev.npcID) or nil,
        zoneMapID = info.zoneMapID or (prev and prev.zoneMapID) or nil,
        level = info.level or (prev and prev.level) or nil,
        race = info.race or (prev and prev.race) or nil,
        classFile = info.classFile or (prev and prev.classFile) or nil,
        faction = info.faction or (prev and prev.faction) or nil,
        reps = copyReps or (prev and prev.reps) or nil,
        reason = info.reason or (prev and prev.reason) or "npc_not_offered",
        missingCount = (prev and prev.missingCount or 0) + 1,
        firstSeen = (prev and prev.firstSeen) or now,
        lastSeen = now,
        activeZoneQuests = copyZone or (prev and prev.activeZoneQuests) or nil,
        inferredUnlock = prev and prev.inferredUnlock or nil,
    }
    return recMap[questID]
end

function Config:RecordQuestieMismatchTelemetry(questID, info)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    info = info or {}
    local now = (_G.time and _G.time()) or (_G.GetTime and math.floor(_G.GetTime())) or 0
    local recMap = self:GetRecordedIneligibleQuests()
    local prev = recMap[questID]
    local copyReps = ShallowCopyReps(info.reps)
    recMap[questID] = {
        questID = questID,
        name = info.name or (prev and prev.name) or nil,
        npcID = info.npcID or (prev and prev.npcID) or nil,
        zoneMapID = info.zoneMapID or (prev and prev.zoneMapID) or nil,
        level = info.level or (prev and prev.level) or nil,
        race = info.race or (prev and prev.race) or nil,
        classFile = info.classFile or (prev and prev.classFile) or nil,
        faction = info.faction or (prev and prev.faction) or nil,
        reps = copyReps or (prev and prev.reps) or nil,
        reason = info.reason or (prev and prev.reason) or "questie_mismatch",
        missingCount = (prev and prev.missingCount or 0) + 1,
        firstSeen = (prev and prev.firstSeen) or now,
        lastSeen = now,
        activeZoneQuests = prev and prev.activeZoneQuests or nil,
        inferredUnlock = prev and prev.inferredUnlock or nil,
    }
    return recMap[questID]
end

function Config:ClearIneligibleQuestForChar(questID, unlockCtx)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local charMap = self:GetCharIneligibleQuests()
    local hadEntry = (charMap[questID] ~= nil)
    charMap[questID] = nil
    if unlockCtx then
        local recMap = self:GetRecordedIneligibleQuests()
        local rec = recMap[questID]
        if rec then
            local now = (_G.time and _G.time()) or (_G.GetTime and math.floor(_G.GetTime())) or 0
            rec.inferredUnlock = {
                afterQuestID = unlockCtx.lastTurnedInQuestID,
                atLevel = unlockCtx.level,
                reason = unlockCtx.reason,
                reps = ShallowCopyReps(unlockCtx.reps),
                unlockedAt = now,
            }
        end
    end
    return hadEntry
end

function Config:RevalidateIneligibleQuestsForZone(zoneMapID, reason, turninPos)
    local charMap = self:GetCharIneligibleQuests()
    local clearAll = (reason == "PLAYER_LEVEL_UP" or reason == "UPDATE_FACTION" or reason == "SKILL_LINES_CHANGED" or zoneMapID == nil)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local cleared = {}
    for qID, entry in pairs(charMap) do
        if clearAll then
            cleared[#cleared + 1] = qID
        elseif type(entry) == "table" and (entry.zoneMapID == zoneMapID or entry.zoneMapID == nil) then
            local dist = nil
            if turninPos and entry.starterPos and net and net.PlanarDistance then
                dist = net:PlanarDistance(turninPos, entry.starterPos)
            end
            local maxRadius = ((entry.missCount or 1) >= 2) and 200 or 450
            if type(dist) ~= "number" or dist <= maxRadius then
                cleared[#cleared + 1] = qID
            else
                entry.pendingRecheck = true
            end
        end
    end
    for _, qID in ipairs(cleared) do
        charMap[qID] = nil
    end
    return cleared
end

function Config:RevalidatePendingNearPosition(pos, radiusYards)
    if type(pos) ~= "table" then return {} end
    local charMap = self:GetCharIneligibleQuests()
    if next(charMap) == nil then return {} end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or not net.PlanarDistance then return {} end
    local maxR = radiusYards or 160
    local cleared = {}
    for qID, entry in pairs(charMap) do
        if type(entry) == "table" and entry.pendingRecheck == true and entry.starterPos then
            local d = net:PlanarDistance(pos, entry.starterPos)
            if type(d) == "number" and d <= maxR then
                cleared[#cleared + 1] = qID
            end
        end
    end
    for _, qID in ipairs(cleared) do
        charMap[qID] = nil
    end
    return cleared
end

function Config:ResetIneligibleQuests()
    local charMap = self:GetCharIneligibleQuests()
    local cleared = {}
    for qID in pairs(charMap) do
        cleared[#cleared + 1] = qID
        charMap[qID] = nil
    end
    return cleared
end

-- =========================================================================
-- Persistent Observed Entity, Item-Drop & Quest-Anchor Enrichment DB
-- =========================================================================
local OBSERVED_ENTITY_MAX = 1500
local OBSERVED_ITEM_DROP_MAX = 500
local OBSERVED_QUEST_DATA_MAX = 1000
local OBSERVED_SPAWNS_PER_ENTITY = 6
local OBSERVED_DROPS_PER_ITEM = 12

local function Round1(v)
    if type(v) ~= "number" or v ~= v then return nil end
    return math.floor(v * 10 + 0.5) / 10
end

local function Round2(v)
    if type(v) ~= "number" or v ~= v then return nil end
    return math.floor(v * 100 + 0.5) / 100
end

local function PruneOldestMapEntries(tbl, maxCap)
    if type(tbl) ~= "table" then return end
    local count = 0
    for _ in pairs(tbl) do count = count + 1 end
    while count > maxCap do
        local oldestKey, oldestT = nil, math.huge
        for k, v in pairs(tbl) do
            local tv = (type(v) == "table" and tonumber(v.t)) or 0
            if tv < oldestT then
                oldestT = tv
                oldestKey = k
            end
        end
        if oldestKey == nil then break end
        tbl[oldestKey] = nil
        count = count - 1
    end
end

local function NowEpoch()
    if _G.time then
        local ok, t = pcall(_G.time)
        if ok and type(t) == "number" then return t end
    end
    if _G.GetTime then
        local ok, t = pcall(_G.GetTime)
        if ok and type(t) == "number" then return math.floor(t) end
    end
    return 0
end

function Config:GetObservedEntities()
    if not self.db then self:Init() end
    if type(self.db.observedEntities) ~= "table" then
        self.db.observedEntities = {}
    end
    return self.db.observedEntities
end

function Config:GetObservedItemDropsTable()
    if not self.db then self:Init() end
    if type(self.db.observedItemDrops) ~= "table" then
        self.db.observedItemDrops = {}
    end
    return self.db.observedItemDrops
end

function Config:GetObservedQuestDataTable()
    if not self.db then self:Init() end
    if type(self.db.observedQuestData) ~= "table" then
        self.db.observedQuestData = {}
    end
    return self.db.observedQuestData
end

function Config:GetObservedEntity(entityID, isObject)
    if type(entityID) ~= "number" or entityID <= 0 then return nil end
    local tbl = self:GetObservedEntities()
    local key = isObject and ("obj:" .. tostring(math.floor(entityID))) or math.floor(entityID)
    return tbl[key]
end

function Config:RecordObservedEntity(entityID, info)
    if type(entityID) ~= "number" or entityID <= 0 or type(info) ~= "table" then
        return false, false
    end
    local id = math.floor(entityID)
    local isObject = (info.isObject == true)
    local key = isObject and ("obj:" .. tostring(id)) or id
    local tbl = self:GetObservedEntities()
    local now = NowEpoch()
    local entry = tbl[key]
    local changed = false
    local zChanged = false

    if type(entry) ~= "table" then
        entry = { id = id, kind = isObject and "object" or "npc", spawns = {}, t = now }
        tbl[key] = entry
        changed = true
    end

    if type(info.name) == "string" and info.name ~= "" and entry.name ~= info.name then
        entry.name = info.name
        changed = true
    end

    if info.nameOnly == true then
        entry.t = now
        if changed then PruneOldestMapEntries(tbl, OBSERVED_ENTITY_MAX) end
        return changed, false
    end

    if type(info.subZone) == "string" and info.subZone ~= "" and entry.subZone ~= info.subZone then
        entry.subZone = info.subZone
        changed = true
    end

    local inst = (type(info.inst) == "number") and info.inst or nil
    local wx = Round1(info.x)
    local wy = Round1(info.y)
    local wz = Round1(info.z)
    local m = (type(info.uiMapID) == "number" and info.uiMapID > 0) and info.uiMapID or nil
    local mx = Round2(info.mapX)
    local my = Round2(info.mapY)
    local ind = (type(info.indoors) == "boolean") and info.indoors or nil

    if inst ~= nil and wx ~= nil and wy ~= nil then
        entry.spawns = (type(entry.spawns) == "table") and entry.spawns or {}
        local matched = nil
        local bestD2 = 15 * 15
        for _, sp in ipairs(entry.spawns) do
            if type(sp) == "table" and sp.inst == inst and type(sp.x) == "number" and type(sp.y) == "number" then
                local dx, dy = sp.x - wx, sp.y - wy
                local d2 = dx * dx + dy * dy
                if d2 < bestD2 then
                    bestD2 = d2
                    matched = sp
                end
            end
        end
        if matched then
            if wz ~= nil and (matched.z == nil or math.abs(matched.z - wz) >= 2.0) then
                matched.z = wz
                changed = true
                zChanged = true
            end
            if ind ~= nil and matched.ind ~= ind then
                matched.ind = ind
                changed = true
            end
            if m ~= nil and matched.m == nil then
                matched.m = m
                changed = true
            end
            if mx ~= nil and my ~= nil and (matched.mx == nil or matched.my == nil) then
                matched.mx = mx
                matched.my = my
                changed = true
            end
            if type(info.subZone) == "string" and info.subZone ~= "" and matched.subZone ~= info.subZone then
                matched.subZone = info.subZone
                changed = true
            end
            matched.t = now
        else
            local newSp = {
                inst = inst,
                x = wx,
                y = wy,
                m = m,
                mx = mx,
                my = my,
                z = wz,
                ind = ind,
                subZone = (type(info.subZone) == "string" and info.subZone ~= "") and info.subZone or nil,
                t = now,
            }
            if #entry.spawns >= OBSERVED_SPAWNS_PER_ENTITY then
                local oldestIdx, oldestT = 1, math.huge
                for i, sp in ipairs(entry.spawns) do
                    local st = (type(sp) == "table" and tonumber(sp.t)) or 0
                    if st < oldestT then
                        oldestT = st
                        oldestIdx = i
                    end
                end
                entry.spawns[oldestIdx] = newSp
            else
                entry.spawns[#entry.spawns + 1] = newSp
            end
            changed = true
            if wz ~= nil then zChanged = true end
        end
    end

    entry.t = now
    if changed then
        PruneOldestMapEntries(tbl, OBSERVED_ENTITY_MAX)
    end
    return changed, zChanged
end

function Config:GetObservedItemDrops(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return nil end
    local tbl = self:GetObservedItemDropsTable()
    return tbl[math.floor(itemID)]
end

function Config:RecordObservedItemDrop(itemID, itemName, sourceID, sourceName, sourceKind)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    local iid = math.floor(itemID)
    local tbl = self:GetObservedItemDropsTable()
    local now = NowEpoch()
    local entry = tbl[iid]
    local changed = false
    if type(entry) ~= "table" then
        entry = { npcs = {}, objs = {}, t = now }
        tbl[iid] = entry
        changed = true
    end
    if type(itemName) == "string" and itemName ~= "" and entry.name ~= itemName then
        entry.name = itemName
        changed = true
    end
    if type(sourceID) == "number" and sourceID > 0 then
        local sid = math.floor(sourceID)
        local bucketName = (sourceKind == "object") and "objs" or "npcs"
        entry[bucketName] = (type(entry[bucketName]) == "table") and entry[bucketName] or {}
        local bucket = entry[bucketName]
        local rec = bucket[sid]
        if type(rec) ~= "table" then
            local bCount = 0
            for _ in pairs(bucket) do bCount = bCount + 1 end
            if bCount >= OBSERVED_DROPS_PER_ITEM then
                local oldestK, oldestT = nil, math.huge
                for k, v in pairs(bucket) do
                    local vt = (type(v) == "table" and tonumber(v.t)) or 0
                    if vt < oldestT then
                        oldestT = vt
                        oldestK = k
                    end
                end
                if oldestK ~= nil then bucket[oldestK] = nil end
            end
            bucket[sid] = { name = (type(sourceName) == "string" and sourceName ~= "") and sourceName or nil, n = 1, t = now }
            changed = true
        else
            rec.n = (tonumber(rec.n) or 0) + 1
            rec.t = now
            if type(sourceName) == "string" and sourceName ~= "" and rec.name ~= sourceName then
                rec.name = sourceName
                changed = true
            end
        end
    end
    entry.t = now
    if changed then
        PruneOldestMapEntries(tbl, OBSERVED_ITEM_DROP_MAX)
    end
    return changed
end

function Config:GetObservedQuestData(questID)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    local tbl = self:GetObservedQuestDataTable()
    return tbl[math.floor(questID)]
end

function Config:RecordObservedQuestAnchor(questID, role, anchor)
    if type(questID) ~= "number" or questID <= 0 or type(anchor) ~= "table" then
        return false, false
    end
    local qid = math.floor(questID)
    local tbl = self:GetObservedQuestDataTable()
    local now = NowEpoch()
    local entry = tbl[qid]
    local changed = false
    local zChanged = false
    if type(entry) ~= "table" then
        entry = { t = now }
        tbl[qid] = entry
        changed = true
    end
    local rec = {
        npcID = (type(anchor.npcID) == "number" and anchor.npcID > 0) and math.floor(anchor.npcID) or nil,
        name = (type(anchor.name) == "string" and anchor.name ~= "") and anchor.name or nil,
        itemID = (type(anchor.itemID) == "number" and anchor.itemID > 0) and math.floor(anchor.itemID) or nil,
        inst = (type(anchor.inst) == "number") and anchor.inst or nil,
        m = (type(anchor.m) == "number" and anchor.m > 0) and anchor.m or nil,
        x = Round1(anchor.x),
        y = Round1(anchor.y),
        mx = Round2(anchor.mx),
        my = Round2(anchor.my),
        z = Round1(anchor.z),
        ind = (type(anchor.ind) == "boolean") and anchor.ind or nil,
        subZone = (type(anchor.subZone) == "string" and anchor.subZone ~= "") and anchor.subZone or nil,
        t = now,
    }
    if role == "starter" or role == "finisher" then
        local prev = entry[role]
        if type(prev) ~= "table" then
            entry[role] = rec
            changed = true
            if rec.z ~= nil then zChanged = true end
        else
            for k, v in pairs(rec) do
                if k ~= "t" and v ~= nil then
                    if k == "z" then
                        if prev.z == nil or math.abs(prev.z - v) >= 2.0 then
                            prev.z = v
                            changed = true
                            zChanged = true
                        end
                    elseif prev[k] ~= v then
                        prev[k] = v
                        changed = true
                    end
                end
            end
            prev.t = now
        end
    elseif role == "objective" then
        entry.objectives = (type(entry.objectives) == "table") and entry.objectives or {}
        local oKey = anchor.objIdx or anchor.itemID or 1
        local prev = entry.objectives[oKey]
        if type(prev) ~= "table" then
            if rec.npcID then rec.npcIDs = { [rec.npcID] = true } end
            entry.objectives[oKey] = rec
            changed = true
            if rec.z ~= nil then zChanged = true end
        else
            if rec.npcID then
                prev.npcIDs = (type(prev.npcIDs) == "table") and prev.npcIDs or {}
                if not prev.npcIDs[rec.npcID] then
                    prev.npcIDs[rec.npcID] = true
                    changed = true
                end
            end
            for k, v in pairs(rec) do
                if k ~= "t" and v ~= nil then
                    if k == "z" then
                        if prev.z == nil or math.abs(prev.z - v) >= 2.0 then
                            prev.z = v
                            changed = true
                            zChanged = true
                        end
                    elseif prev[k] ~= v then
                        prev[k] = v
                        changed = true
                    end
                end
            end
            prev.t = now
        end
    end
    entry.t = now
    if changed then
        PruneOldestMapEntries(tbl, OBSERVED_QUEST_DATA_MAX)
    end
    return changed, zChanged
end

function Config:LookupObservedTargetZ(inst, wx, wy, npcID, questID)
    if type(inst) ~= "number" or type(wx) ~= "number" or type(wy) ~= "number" then
        return nil, nil, nil
    end
    -- Priority 1: npcID in observedEntities
    if type(npcID) == "number" and npcID > 0 then
        local ent = self:GetObservedEntity(npcID, false)
        if ent and type(ent.spawns) == "table" then
            local bestSp, bestD2 = nil, math.huge
            local nSameInst = 0
            for _, sp in ipairs(ent.spawns) do
                if type(sp) == "table" and sp.inst == inst and type(sp.x) == "number" and type(sp.y) == "number" then
                    nSameInst = nSameInst + 1
                    local dx, dy = sp.x - wx, sp.y - wy
                    local d2 = dx * dx + dy * dy
                    if d2 < bestD2 then
                        bestD2 = d2
                        bestSp = sp
                    end
                end
            end
            if bestSp and (bestD2 <= (45 * 45) or (nSameInst == 1 and bestD2 <= (80 * 80) and bestSp.z ~= nil)) then
                return bestSp.z, bestSp.ind, bestSp.subZone or ent.subZone
            end
        end
    end
    -- Priority 2: questID in observedQuestData
    if type(questID) == "number" and questID > 0 then
        local qd = self:GetObservedQuestData(questID)
        if type(qd) == "table" then
            local bestA, bestD2 = nil, 45 * 45
            local function checkAnchor(a)
                if type(a) == "table" and a.inst == inst and type(a.x) == "number" and type(a.y) == "number" and (a.z ~= nil or a.ind ~= nil) then
                    local dx, dy = a.x - wx, a.y - wy
                    local d2 = dx * dx + dy * dy
                    if d2 <= bestD2 then
                        bestD2 = d2
                        bestA = a
                    end
                end
            end
            checkAnchor(qd.starter)
            checkAnchor(qd.finisher)
            if type(qd.objectives) == "table" then
                for _, oa in pairs(qd.objectives) do
                    checkAnchor(oa)
                end
            end
            if bestA then
                return bestA.z, bestA.ind, bestA.subZone
            end
        end
    end
    -- Priority 3: nearby observedEntity spawn with z within <= 25 yd
    local entities = self:GetObservedEntities()
    local bestSp, bestEnt, bestD2 = nil, nil, 25 * 25
    for _, ent in pairs(entities) do
        if type(ent) == "table" and type(ent.spawns) == "table" then
            for _, sp in ipairs(ent.spawns) do
                if type(sp) == "table" and sp.inst == inst and sp.z ~= nil and type(sp.x) == "number" and type(sp.y) == "number" then
                    local dx, dy = sp.x - wx, sp.y - wy
                    local d2 = dx * dx + dy * dy
                    if d2 <= bestD2 then
                        bestD2 = d2
                        bestSp = sp
                        bestEnt = ent
                    end
                end
            end
        end
    end
    if bestSp then
        return bestSp.z, bestSp.ind, bestSp.subZone or (bestEnt and bestEnt.subZone) or nil
    end
    return nil, nil, nil
end
