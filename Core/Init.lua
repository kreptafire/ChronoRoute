-- Global addon namespace and slash-command entrypoint.
local addonName, CR = ...
if type(CR) ~= "table" then
    CR = _G.ChronoRoute or {}
end
_G.ChronoRoute = CR

CR.name = addonName or "ChronoRoute"
CR.version = "0.1.0"
CR.Compat = CR.Compat or {}
CR.Providers = CR.Providers or {}
CR.Graph = CR.Graph or {}
CR.Navigation = CR.Navigation or {}
CR.Solver = CR.Solver or {}
CR.Automation = CR.Automation or {}
CR.UI = CR.UI or {}
CR.Config = CR.Config or {}
CR.EventBus = CR.EventBus or {}

function CR.IsSafeNumber(v)
    if type(v) ~= "number" then return false end
    if _G.issecretvalue and _G.issecretvalue(v) then return false end
    return v == v
end

function CR:Print(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring(select(i, ...))
    end
    local msg = "|cff33ccff[ChronoRoute]|r " .. table.concat(parts, " ")
    if _G.DEFAULT_CHAT_FRAME and _G.DEFAULT_CHAT_FRAME.AddMessage then
        _G.DEFAULT_CHAT_FRAME:AddMessage(msg)
    elseif print then
        print(msg)
    end
end

function CR:Debug(...)
    if self.Config and self.Config.Get and self.Config:Get("debug") then
        self:Print("|cffaaaaaa[DEBUG]|r", ...)
    end
end

function CR:SelectManualTargetQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    self.Config:Init()
    self.Config.charDb.targetQuests = { questID }
    self.Config.charDb.manualPinnedQuestID = questID
    self.Config:Set("mode", "target")
    if self.EventBus then
        self.EventBus.activeJob = nil
    end
    if self.Automation and self.Automation.RouteQuestTracker then
        local now = (_G.GetTime and _G.GetTime()) or 0
        self.Automation.RouteQuestTracker._lastAutoSuperTrackID = questID
        self.Automation.RouteQuestTracker._internalSuperTrackUntil = now + 1.5
        if self.Automation.RouteQuestTracker.ScheduleSort then
            self.Automation.RouteQuestTracker:ScheduleSort()
        end
    end
    self:Debug("Activated manual Target route for quest:", questID)
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("manual_target", true)
    end
    return true
end

function CR:ReturnToAutoMode()
    self.Config:Init()
    self.Config:ClearTargets()
    self.Config:Set("mode", "auto")
    if CR.UI and CR.UI.DungeonRecommendBar then
        CR.UI.DungeonRecommendBar._dismissed = false
    end
    self:Debug("Returned to Auto routing mode.")
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("return_to_auto", true)
    end
    return true
end

function CR:HandleSlashCommand(raw)
    local input = tostring(raw or ""):match("^%s*(.-)%s*$")
    local cmd, arg = input:match("^(%S+)%s*(.-)$")
    cmd = cmd and cmd:lower() or "status"

    if cmd == "mode" and (arg == "auto" or arg == "target" or arg == "dungeon_prep") then
        self.Config:Set("mode", arg)
        self:Print("Mode set to:", arg)
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_mode", true) end
    elseif cmd == "preset" and (arg == "leveling" or arg == "dungeons" or arg == "completionist" or arg == "reputation") then
        self.Config:Set("autoPreset", arg)
        self.Config:Set("mode", "auto")
        self:Print("Auto preset set to:", arg)
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_preset", true) end
    elseif cmd == "submode" and (arg == "focused" or arg == "recommended") then
        self.Config:Set("targetSubMode", arg)
        self:Print("Target sub-mode set to:", arg)
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_submode", true) end
    elseif cmd == "dungeon" then
        local dp = self.Solver and self.Solver.DungeonPrep
        if not dp then
            self:Print("DungeonPrep module not loaded.")
        elseif arg == "" then
            self:Print("Usage: /cr dungeon <name or areaID> | /cr dungeons")
        else
            local snapshot = self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetCharacterSnapshot() or {}
            local list = dp:ListDungeons(snapshot, nil, { includeAll = true })
            local exactId = tonumber(arg)
            local needle = arg:lower()
            local match
            for _, d in ipairs(list) do
                if (exactId and d.id == exactId) or (d.name and d.name:lower():find(needle, 1, true)) then
                    match = d
                    break
                end
            end
            if match then
                self.Config:Set("selectedDungeonID", match.id)
                self.Config:Set("mode", "dungeon_prep")
                self:Print(string.format("Dungeon Prep set to: %s (%d missing / %d total eligible)", match.name, match.missingCount, match.totalEligible))
                if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_dungeon", true) end
            else
                self:Print("No matching dungeon found for:", arg)
            end
        end
    elseif cmd == "dungeons" then
        local dp = self.Solver and self.Solver.DungeonPrep
        local snapshot = self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetCharacterSnapshot() or {}
        if dp then
            local list = dp:ListDungeons(snapshot, nil, { includeAll = false })
            self:Print("Level-relevant dungeons (" .. #list .. "):")
            for i = 1, math.min(#list, 12) do
                local d = list[i]
                self:Print(string.format("  [%d] %s (%d-%d): %d missing / %d active / %d done",
                    d.id, d.name, d.minLevel, d.maxLevel, d.missingCount, d.activeCount, d.completedCount))
            end
        end
    elseif cmd == "ui" then
        if self.UI and self.UI.ModePanel and self.UI.ModePanel.Toggle then
            self.UI.ModePanel:Toggle()
        else
            self:Print("ModePanel UI not loaded.")
        end
    elseif cmd == "target" then
        local qID = tonumber(arg)
        if qID then
            self.Config:AddTargetQuest(qID)
            self.Config:Set("mode", "target")
            self:Print("Added target quest:", qID)
            if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_target", true) end
        else
            self:Print("Usage: /cr target <questID>")
        end
    elseif cmd == "clear" then
        self.Config:ClearTargets()
        self:Print("Cleared all target quests.")
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_clear", true) end
    elseif cmd == "solve" then
        if self.RunSolveNow then
            local plan = self:RunSolveNow()
            local first = plan and plan.orderedNodes and plan.orderedNodes[1]
            self:Print("Solved:", plan and #plan.orderedNodes or 0, "steps. Next:", first and first.id or "none")
        end
    elseif cmd == "navdebug" then
        local pos = self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetPosition()
        local inst = pos and pos.instanceID or 1
        local status = self.Navigation.TerrainPathfinder and self.Navigation.TerrainPathfinder.GetStatusInfo
            and self.Navigation.TerrainPathfinder:GetStatusInfo(inst) or {}
        local pinned = self.Config and self.Config.charDb and self.Config.charDb.manualPinnedQuestID
        local hasMarker = (self.Navigation.MapLines and self.Navigation.MapLines.targetMarker ~= nil)
        self:Print(string.format(
            "NavDebug: libAPR=%s engine=%s hasMap(%s)=%s pathVerts=%s marker=%s pinnedQuest=%s",
            tostring(status.libLoaded), tostring(status.engineLoaded), tostring(inst),
            tostring(status.hasMap), tostring(status.activeVertices or 0),
            tostring(hasMarker), tostring(pinned)
        ))
    elseif cmd == "debug" then
        local nextVal = not self.Config:Get("debug")
        self.Config:Set("debug", nextVal)
        self:Print("Debug logging:", tostring(nextVal))
    else
        local mode = self.Config and self.Config:Get("mode") or "auto"
        local preset = self.Config and self.Config:Get("autoPreset") or "leveling"
        local subMode = self.Config and self.Config:Get("targetSubMode") or "recommended"
        local flavor = self.Compat.Flavor and self.Compat.Flavor:GetProfile() or "unknown"
        local logCap = self.Compat.QuestAPI and self.Compat.QuestAPI:GetMaxQuestLogCap() or "?"
        local planCount = self.currentPlan and self.currentPlan.orderedNodes and #self.currentPlan.orderedNodes or 0
        self:Print(string.format(
            "v%s | flavor=%s | mode=%s (%s / %s) | logCap=%s | planSteps=%d",
            self.version, flavor, mode, preset, subMode, tostring(logCap), planCount
        ))
        self:Print("Commands: /cr mode <auto|target|dungeon_prep> | preset <leveling|dungeons|completionist|reputation> | dungeon <name|id> | dungeons | submode <focused|recommended> | target <questID> | ui | clear | solve | debug")
    end
end

if _G.SlashCmdList then
    _G.SLASH_CHRONOROUTE1 = "/cr"
    _G.SLASH_CHRONOROUTE2 = "/chronoroute"
    _G.SlashCmdList["CHRONOROUTE"] = function(msg)
        CR:HandleSlashCommand(msg)
    end
end
