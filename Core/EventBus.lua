-- Reactive event bus that incrementally re-collapses, re-solves, and updates Navigation & UI outputs.
local _, CR = ...
CR = CR or _G.ChronoRoute

local EventBus = CR.EventBus

local FORCE_REPLAN_REASONS = {
    slash_mode = true,
    slash_preset = true,
    slash_submode = true,
    slash_dungeon = true,
    slash_target = true,
    slash_clear = true,
    manual_target = true,
    return_to_auto = true,
    unskip_step = true,
    clear_skips = true,
    dungeon_banner = true,
}

local function IsForceReplanReason(reason)
    if type(reason) ~= "string" then return false end
    if FORCE_REPLAN_REASONS[reason] then return true end
    return reason:sub(1, 3) == "ui_"
end

EventBus.EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "QUEST_LOG_UPDATE",
    "QUEST_WATCH_UPDATE",
    "UNIT_QUEST_LOG_CHANGED",
    "QUEST_ACCEPTED",
    "QUEST_TURNED_IN",
    "QUEST_REMOVED",
    "PLAYER_LEVEL_UP",
    "UPDATE_FACTION",
    "BAG_UPDATE_DELAYED",
    "UPDATE_INVENTORY_DURABILITY",
    "MERCHANT_SHOW",
    "MERCHANT_CLOSED",
    "ZONE_CHANGED_NEW_AREA",
    "HEARTHSTONE_BOUND",
    "SKILL_LINES_CHANGED",
    "TAXIMAP_OPENED",
    "PLAYER_REGEN_ENABLED",
    "UNIT_AURA",
    "BAG_UPDATE_COOLDOWN",
    "SPELL_UPDATE_COOLDOWN",
    "PLAYER_CONTROL_GAINED",
    "PLAYER_CONTROL_LOST",
    "ADDON_LOADED",
    "EDIT_MODE_LAYOUTS_UPDATED",
    "SUPER_TRACKING_CHANGED",
}

local function PrimaryLoc(node, plan)
    if node and node.locations and node.locations[1] then
        return node.locations[1]
    end
    if node and node.kind == "pickup" and plan and plan.graph and plan.graph.quests and node.questID then
        local rec = plan.graph.quests[node.questID]
        if rec and rec.finishers and rec.finishers[1] then
            return rec.finishers[1]
        end
    end
    return nil
end

function EventBus:DispatchPlan(plan, snapshot)
    CR.currentPlan = plan
    CR.lastSnapshot = snapshot

    if CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnPlanUpdated then
        CR.Automation.RouteQuestTracker:OnPlanUpdated(plan, snapshot)
    end

    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local targetLoc = PrimaryLoc(first, plan)
    local areaRes = nil
    if CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate and first then
        areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snapshot and snapshot.position, plan and plan.graph)
        if areaRes and areaRes.target then
            targetLoc = areaRes.target
        end
    end

    local journey = nil
    local activeLeg, activeLegIdx = nil, 1
    local polyline = {}
    local details = first and CR.UI.TrackerDock and CR.UI.TrackerDock.ResolveLocationDetails
        and CR.UI.TrackerDock:ResolveLocationDetails(first, plan and plan.graph, snapshot) or nil

    if first and targetLoc and snapshot and snapshot.position and CR.Navigation.TravelOracle then
        journey = CR.Navigation.TravelOracle:PlanJourney(snapshot.position, targetLoc, snapshot)
        activeLeg, activeLegIdx = CR.Navigation.TravelOracle:GetActiveLeg(journey, snapshot.position, snapshot)
        local isTravelPhase = journey and ((journey.legs and #journey.legs > 1) or (activeLeg and activeLeg.kind ~= "walk"))
        local steerPos = (isTravelPhase and activeLeg and activeLeg.to) or targetLoc

        local net = CR.Navigation.TravelNetwork
        local wSteer = (net and net.ToWorldPos and net:ToWorldPos(steerPos)) or steerPos
        local steerKey = string.format("%s:%d:%.1f:%.1f",
            tostring(first.id),
            (wSteer and wSteer.instanceID) or 1,
            tonumber(wSteer and wSteer.x) or 0,
            tonumber(wSteer and wSteer.y) or 0
        )
        local destChanged = (self._lastSteerKey ~= steerKey)
        if destChanged then
            if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
                CR.Navigation.TerrainPathfinder:Cancel()
            end
            self._lastSteerKey = steerKey
        end

        local legKind = (activeLeg and activeLeg.kind) or (journey and journey.mode) or "walk"
        local isTransportLeg = (legKind == "taxi" or legKind == "boat" or legKind == "zeppelin" or legKind == "spell" or legKind == "hearth")
        local inQuestArea = (areaRes and areaRes.mode == "in_area") == true

        if isTransportLeg then
            if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
                CR.Navigation.TerrainPathfinder:Cancel()
            end
            if CR.Navigation.TravelOracle.GetTransportArcPolyline then
                polyline = CR.Navigation.TravelOracle:GetTransportArcPolyline(snapshot.position, steerPos, legKind)
            else
                polyline = CR.Navigation.TravelOracle:GetGroundPolyline(snapshot.position, steerPos, snapshot)
            end
        else
            local reusable = CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.GetReusablePath
                and CR.Navigation.TerrainPathfinder:GetReusablePath(snapshot.position, steerPos, snapshot, { inQuestArea = inQuestArea })
                or nil
            if reusable and #reusable >= 2 then
                polyline = reusable
            elseif not destChanged
                and CR.Navigation.MapLines and CR.Navigation.MapLines.rawPoints and #CR.Navigation.MapLines.rawPoints >= 2
                and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.activeJob
            then
                polyline = CR.Navigation.MapLines.rawPoints
            else
                polyline = CR.Navigation.TravelOracle:GetGroundPolyline(snapshot.position, steerPos, snapshot)
            end
        end

        local title
        local subtitle
        if isTravelPhase and activeLeg then
            title = activeLeg.label or "Follow route"
            if CR.UI.TrackerDock and CR.UI.TrackerDock.FormatPosPlace and activeLeg.to then
                local legPlace = CR.UI.TrackerDock:FormatPosPlace(activeLeg.to)
                subtitle = legPlace and ("At: " .. legPlace) or details
            else
                subtitle = details
            end
        else
            title = (CR.UI.TrackerDock and CR.UI.TrackerDock.FormatNodeLine and CR.UI.TrackerDock:FormatNodeLine(first, plan.graph, snapshot))
                or (CR.UI.TrackerDock and CR.UI.TrackerDock.FormatNodeLine and CR.UI.TrackerDock:FormatNodeLine(first, plan.graph))
                or first.id
            subtitle = (areaRes and areaRes.label) and (details and (areaRes.label .. "\n" .. details) or areaRes.label) or details
        end

        local cleanTitle = title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local suppress = (not isTravelPhase) and (areaRes and areaRes.suppress == true)
        local markerKind = (not isTravelPhase and first.kind == "vendor") and "vendor" or legKind
        local badge = (CR.Navigation.MapLines and CR.Navigation.MapLines.GetRouteStyle and CR.Navigation.MapLines:GetRouteStyle(markerKind).badge) or "1"
        local objectiveAreas = nil
        if not isTravelPhase and first.kind == "objective"
            and CR.Navigation.ObjectiveAreaGuidance
            and CR.Navigation.ObjectiveAreaGuidance.BuildObjectiveAreas
        then
            objectiveAreas = CR.Navigation.ObjectiveAreaGuidance:BuildObjectiveAreas(
                first, plan, snapshot.position, snapshot,
                { steerPos = steerPos, title = cleanTitle, subtitle = subtitle }
            )
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetObjectiveAreas then
            CR.Navigation.MapLines:SetObjectiveAreas(objectiveAreas, true)
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetRoute then
            CR.Navigation.MapLines:SetRoute(polyline, suppress, isTravelPhase, legKind)
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetTargetMarker then
            CR.Navigation.MapLines:SetTargetMarker({
                pos = steerPos,
                title = cleanTitle,
                subtitle = subtitle,
                kind = markerKind,
                badge = badge,
            })
        end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.SetTarget then
            CR.Navigation.Arrow:SetTarget({
                pos = steerPos,
                polyline = polyline,
                title = cleanTitle,
                subtitle = subtitle,
                travelMode = legKind,
                suppressed = suppress,
            })
        end
        if not isTransportLeg and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.RequestPath then
            CR.Navigation.TerrainPathfinder:RequestPath(
                snapshot.position,
                steerPos,
                snapshot,
                { inQuestArea = inQuestArea },
                function(smartPoints)
                    if EventBus._lastSteerKey ~= steerKey or type(smartPoints) ~= "table" or #smartPoints < 2 then
                        return
                    end
                    if CR.Navigation.MapLines and CR.Navigation.MapLines.SetRoute then
                        CR.Navigation.MapLines:SetRoute(smartPoints, suppress, isTravelPhase, legKind)
                    end
                    if CR.Navigation.Arrow and CR.Navigation.Arrow.UpdatePolyline then
                        CR.Navigation.Arrow:UpdatePolyline(smartPoints)
                    end
                end
            )
        end
    else
        self._lastSteerKey = nil
        if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
            CR.Navigation.TerrainPathfinder:Cancel()
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.Clear then CR.Navigation.MapLines:Clear() end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.Clear then CR.Navigation.Arrow:Clear() end
    end

    CR.activeJourney = journey
    CR.activeLegIdx = activeLegIdx
    if CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
        CR.UI.TrackerDock:Refresh(plan, journey, activeLegIdx)
    end
end

local function FilterSkippedPlanNodes(plan, skippedNodes, skippedQuests)
    if not plan or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    local hasNodes = skippedNodes and next(skippedNodes) ~= nil
    local hasQuests = skippedQuests and next(skippedQuests) ~= nil
    if not hasNodes and not hasQuests then
        return plan
    end
    local filtered = {}
    for _, node in ipairs(plan.orderedNodes) do
        local dropNode = hasNodes and skippedNodes[node.id]
        local dropQuest = hasQuests and node.questID and skippedQuests[node.questID]
        if node and not dropNode and not dropQuest then
            filtered[#filtered + 1] = node
        end
    end
    plan.orderedNodes = filtered
    return plan
end

function CR:RunSolveNow(options)
    self.Config:Init()
    local snapshot = self.Compat.CharacterAPI:GetCharacterSnapshot()
    if self.Navigation.TravelNetwork and snapshot.position and snapshot.position.uiMapID then
        self.Navigation.TravelNetwork:HydrateFromClient(snapshot.position.uiMapID)
    end
    self.Config:PruneResolvedSkips(snapshot)
    local skippedQuests, skippedNodes = self.Config:GetSkippedLookup(snapshot.activeQuests)
    local records = self.Providers.Registry:CollectQuests(snapshot, options)
    local graph = self.Graph.QuestGraph:New():BuildFromRecords(records)
    local targets = self.Config:GetTargetQuests()
    local targetSet = {}
    for _, qID in ipairs(targets) do targetSet[qID] = true end

    local mode = self.Config:Get("mode")
    local preset = self.Config:Get("autoPreset")
    local pinnedID = self.Config.charDb and self.Config.charDb.manualPinnedQuestID
    local subMode = self.Config:Get("targetSubMode")
    if mode == "target" and pinnedID and targets[1] == pinnedID then
        subMode = "focused"
    end
    local collapsed = self.Graph.LiveCollapse:Collapse(graph, snapshot, {
        targetSet = targetSet,
        allowRepeatable = (mode == "auto" and preset == "reputation"),
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
    })
    local includeAll = mode == "target" or mode == "dungeon_prep"
    local clusters = self.Graph.SpatialCluster:Build(collapsed, includeAll)
    local config = {
        mode = mode,
        autoPreset = preset,
        targetSubMode = subMode,
        selectedDungeonID = self.Config:Get("selectedDungeonID"),
        reputationFactionID = self.Config:Get("reputationFactionID"),
        targetQuests = targets,
        detourRatio = self.Config:Get("detourRatio"),
        solverBudgetMs = self.Config:Get("solverBudgetMs"),
    }
    local job = self.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, config, self.Navigation.TravelOracle)
    self.currentJob = job
    local plan = job:RunToCompletion()
    FilterSkippedPlanNodes(plan, skippedNodes, skippedQuests)
    local modeSig = self.Solver.RouteSolver.ComputeModeSignature and self.Solver.RouteSolver:ComputeModeSignature(config) or nil
    if self.Solver.RouteSolver.StabilizePlan then
        plan = self.Solver.RouteSolver:StabilizePlan(self.currentPlan, plan, collapsed, snapshot, {
            forceReplan = not (options and options.preservePlan == true),
            modeSignature = modeSig,
            skippedNodes = skippedNodes,
            skippedQuests = skippedQuests,
        })
    end
    if self.Automation and self.Automation.VendorRouting and self.Automation.VendorRouting.InjectVendorStep then
        plan = self.Automation.VendorRouting:InjectVendorStep(plan, snapshot, skippedNodes)
    end
    EventBus:DispatchPlan(plan, snapshot)
    return plan, collapsed, clusters
end

function EventBus:PumpJob()
    local job = self.activeJob
    if not job or job.status ~= "running" then
        self.activeJob = nil
        return
    end
    local status, plan = job:Step()
    if status == "ready" then
        self.activeJob = nil
        local active = self._pendingSnapshot and self._pendingSnapshot.activeQuests
        local sq, sn = CR.Config and CR.Config.GetSkippedLookup and CR.Config:GetSkippedLookup(active)
        local finalSkippedNodes = sn or self._pendingSkippedNodes
        FilterSkippedPlanNodes(plan, finalSkippedNodes, sq)
        if CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.StabilizePlan then
            plan = CR.Solver.RouteSolver:StabilizePlan(CR.currentPlan, plan, self._pendingCollapsed, self._pendingSnapshot, {
                forceReplan = self._pendingForceReplanRun == true,
                modeSignature = self._pendingModeSig,
                skippedNodes = finalSkippedNodes,
                skippedQuests = sq,
            })
        end
        if CR.Automation and CR.Automation.VendorRouting and CR.Automation.VendorRouting.InjectVendorStep then
            plan = CR.Automation.VendorRouting:InjectVendorStep(plan, self._pendingSnapshot, finalSkippedNodes)
        end
        self._pendingSkippedNodes = nil
        self._pendingCollapsed = nil
        self._pendingForceReplanRun = nil
        self:DispatchPlan(plan, self._pendingSnapshot)
        CR:Debug("Solve complete. Steps:", plan and #plan.orderedNodes or 0)
    elseif status == "running" and _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(0, function() EventBus:PumpJob() end)
    else
        self.activeJob = nil
    end
end

function EventBus:MarkDirty(reason, immediate, customDelay)
    self.dirty = true
    self.lastReason = reason
    if IsForceReplanReason(reason) then
        self._pendingForceReplan = true
    end
    if self.timerPending then return end
    local delay = customDelay or (immediate and 0 or 0.25)
    if _G.C_Timer and _G.C_Timer.After then
        self.timerPending = true
        _G.C_Timer.After(delay, function()
            EventBus.timerPending = nil
            if not EventBus.dirty then return end
            EventBus.dirty = nil
            local forceThisRun = EventBus._pendingForceReplan == true
            EventBus._pendingForceReplan = nil
            CR.Config:Init()
            local snapshot = CR.Compat.CharacterAPI:GetCharacterSnapshot()
            if CR.Navigation.TravelNetwork and snapshot.position and snapshot.position.uiMapID then
                CR.Navigation.TravelNetwork:HydrateFromClient(snapshot.position.uiMapID)
            end
            CR.Config:PruneResolvedSkips(snapshot)
            local skippedQuests, skippedNodes = CR.Config:GetSkippedLookup(snapshot.activeQuests)
            local records = CR.Providers.Registry:CollectQuests(snapshot)
            local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
            local targets = CR.Config:GetTargetQuests()
            local targetSet = {}
            for _, qID in ipairs(targets) do targetSet[qID] = true end
            local mode = CR.Config:Get("mode")
            local preset = CR.Config:Get("autoPreset")
            local pinnedID = CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
            local subMode = CR.Config:Get("targetSubMode")
            if mode == "target" and pinnedID and targets[1] == pinnedID then
                subMode = "focused"
            end
            local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {
                targetSet = targetSet,
                allowRepeatable = (mode == "auto" and preset == "reputation"),
                skippedQuests = skippedQuests,
                skippedNodes = skippedNodes,
            })
            local clusters = CR.Graph.SpatialCluster:Build(collapsed, mode == "target" or mode == "dungeon_prep")
            local cfg = {
                mode = mode,
                autoPreset = preset,
                targetSubMode = subMode,
                selectedDungeonID = CR.Config:Get("selectedDungeonID"),
                reputationFactionID = CR.Config:Get("reputationFactionID"),
                targetQuests = targets,
                detourRatio = CR.Config:Get("detourRatio"),
                solverBudgetMs = CR.Config:Get("solverBudgetMs"),
            }
            EventBus._pendingSnapshot = snapshot
            EventBus._pendingSkippedNodes = skippedNodes
            EventBus._pendingCollapsed = collapsed
            EventBus._pendingModeSig = CR.Solver.RouteSolver.ComputeModeSignature and CR.Solver.RouteSolver:ComputeModeSignature(cfg) or nil
            EventBus._pendingForceReplanRun = forceThisRun
            EventBus.activeJob = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, cfg, CR.Navigation.TravelOracle)
            EventBus:PumpJob()
        end)
    end
end

if _G.CreateFrame then
    local frame = _G.CreateFrame("Frame")
    for _, ev in ipairs(EventBus.EVENTS) do
        pcall(frame.RegisterEvent, frame, ev)
    end
    frame:SetScript("OnEvent", function(_, event, arg1)
        if event == "PLAYER_ENTERING_WORLD" then
            CR.Config:Init()
            if CR.Navigation.TravelNetwork and CR.Navigation.TravelNetwork.HydrateContinents then
                local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
                CR.Navigation.TravelNetwork:HydrateContinents(pos and pos.uiMapID)
            end
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:InstallHooks() end
            if CR.UI.TrackerDock then CR.UI.TrackerDock:InstallTrackerHooks() end
            -- Give Edit Mode a moment after login/reload to finish placing ObjectiveTrackerFrame
            EventBus:MarkDirty(event, false, 0.65)
            return
        elseif event == "EDIT_MODE_LAYOUTS_UPDATED" then
            if CR.UI.TrackerDock then
                CR.UI.TrackerDock:ReleaseHost(false)
                if _G.C_Timer and _G.C_Timer.After then
                    _G.C_Timer.After(0.2, function() CR.UI.TrackerDock:Relayout() end)
                else
                    CR.UI.TrackerDock:Relayout()
                end
            end
            return
        elseif event == "ADDON_LOADED" then
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:InstallHooks() end
            if CR.UI.TrackerDock then CR.UI.TrackerDock:InstallTrackerHooks() end
            return
        elseif event == "TAXIMAP_OPENED" then
            if CR.Navigation.TravelNetwork then
                CR.Navigation.TravelNetwork:ObserveTaxiMap()
            end
        elseif event == "MERCHANT_SHOW" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnMerchantShow then
                CR.Automation.VendorRouting:OnMerchantShow()
            end
            return
        elseif event == "MERCHANT_CLOSED" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnMerchantClosed then
                CR.Automation.VendorRouting:OnMerchantClosed()
            end
            return
        elseif event == "HEARTHSTONE_BOUND" then
            CR.Config:Init()
            if CR.Compat.CharacterAPI and CR.Config.charDb then
                CR.Config.charDb.hearthBindPos = CR.Compat.CharacterAPI:GetPosition()
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:OnCombatEnd() end
            if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.OnCombatEnd then
                local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
                CR.Navigation.TerrainPathfinder:OnCombatEnd(pos, CR.lastSnapshot)
            end
            if CR.UI.TrackerDock then CR.UI.TrackerDock:Relayout() end
            return
        elseif event == "UNIT_QUEST_LOG_CHANGED" and arg1 ~= "player" then
            return
        elseif event == "UNIT_AURA" and arg1 ~= "player" then
            return
        elseif event == "UNIT_AURA" or event == "BAG_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_COOLDOWN" then
            if CR.UI.TrackerDock then CR.UI.TrackerDock:Relayout() end
            return
        elseif event == "SUPER_TRACKING_CHANGED" then
            if CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnSuperTrackingChanged then
                CR.Automation.RouteQuestTracker:OnSuperTrackingChanged()
            end
            return
        elseif event == "QUEST_TURNED_IN" then
            CR.Config:Init()
            if CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID and arg1 == CR.Config.charDb.manualPinnedQuestID then
                CR.Config:ClearTargets()
                CR.Config:Set("mode", "auto")
            end
        elseif event == "QUEST_LOG_UPDATE" then
            if CR.Navigation.ObjectiveAreaGuidance then CR.Navigation.ObjectiveAreaGuidance:InvalidateCache() end
        end
        EventBus:MarkDirty(event, false)
    end)
    EventBus.frame = frame
end
