-- Reactive event bus that incrementally re-collapses and re-solves on character/quest events.
local _, CR = ...
CR = CR or _G.ChronoRoute

local EventBus = CR.EventBus

EventBus.EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "QUEST_LOG_UPDATE",
    "QUEST_ACCEPTED",
    "QUEST_TURNED_IN",
    "QUEST_REMOVED",
    "PLAYER_LEVEL_UP",
    "UPDATE_FACTION",
    "BAG_UPDATE_DELAYED",
    "ZONE_CHANGED_NEW_AREA",
    "HEARTHSTONE_BOUND",
    "SKILL_LINES_CHANGED",
}

function CR:RunSolveNow(options)
    self.Config:Init()
    local snapshot = self.Compat.CharacterAPI:GetCharacterSnapshot()
    local records = self.Providers.Registry:CollectQuests(snapshot, options)
    local graph = self.Graph.QuestGraph:New():BuildFromRecords(records)
    local targets = self.Config:GetTargetQuests()
    local targetSet = {}
    for _, qID in ipairs(targets) do targetSet[qID] = true end

    local collapsed = self.Graph.LiveCollapse:Collapse(graph, snapshot, { targetSet = targetSet })
    local includeAll = self.Config:Get("mode") == "target"
    local clusters = self.Graph.SpatialCluster:Build(collapsed, includeAll)
    local config = {
        mode = self.Config:Get("mode"),
        autoPreset = self.Config:Get("autoPreset"),
        targetSubMode = self.Config:Get("targetSubMode"),
        reputationFactionID = self.Config:Get("reputationFactionID"),
        targetQuests = targets,
        detourRatio = self.Config:Get("detourRatio"),
        solverBudgetMs = self.Config:Get("solverBudgetMs"),
    }
    local job = self.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, config, self.Navigation.TravelOracle)
    self.currentJob = job
    return job:RunToCompletion(), collapsed, clusters
end

function EventBus:PumpJob()
    local job = self.activeJob
    if not job or job.status ~= "running" then
        self.activeJob = nil
        return
    end
    local status, plan = job:Step()
    if status == "ready" then
        CR.currentPlan = plan
        self.activeJob = nil
        CR:Debug("Solve complete. Steps:", plan and #plan.orderedNodes or 0)
    elseif status == "running" and _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(0, function() EventBus:PumpJob() end)
    else
        self.activeJob = nil
    end
end

function EventBus:MarkDirty(reason, immediate)
    self.dirty = true
    self.lastReason = reason
    if self.timerPending then return end
    local delay = immediate and 0 or 0.25
    if _G.C_Timer and _G.C_Timer.After then
        self.timerPending = true
        _G.C_Timer.After(delay, function()
            EventBus.timerPending = nil
            if not EventBus.dirty then return end
            EventBus.dirty = nil
            CR.Config:Init()
            local snapshot = CR.Compat.CharacterAPI:GetCharacterSnapshot()
            local records = CR.Providers.Registry:CollectQuests(snapshot)
            local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
            local targets = CR.Config:GetTargetQuests()
            local targetSet = {}
            for _, qID in ipairs(targets) do targetSet[qID] = true end
            local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, { targetSet = targetSet })
            local clusters = CR.Graph.SpatialCluster:Build(collapsed, CR.Config:Get("mode") == "target")
            local cfg = {
                mode = CR.Config:Get("mode"),
                autoPreset = CR.Config:Get("autoPreset"),
                targetSubMode = CR.Config:Get("targetSubMode"),
                reputationFactionID = CR.Config:Get("reputationFactionID"),
                targetQuests = targets,
                detourRatio = CR.Config:Get("detourRatio"),
                solverBudgetMs = CR.Config:Get("solverBudgetMs"),
            }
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
    frame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_ENTERING_WORLD" then
            CR.Config:Init()
        end
        EventBus:MarkDirty(event, false)
    end)
    EventBus.frame = frame
end
