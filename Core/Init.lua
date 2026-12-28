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

if _G.LibStub then
    local ok, navLib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
    if ok and type(navLib) == "table" and navLib._crInternal then
        CR._internalNavLib = navLib
        CR._internalForeverNav = navLib.ForeverNavigation
    end
end

function CR.IsSafeNumber(v)
    if type(v) ~= "number" then return false end
    if _G.issecretvalue and _G.issecretvalue(v) then return false end
    return v == v
end

function CR.IsFactionCompatible(recFaction, playerFaction)
    if not recFaction or recFaction == "B" or recFaction == "Neutral" or not playerFaction then
        return true
    end
    if recFaction == "A" or recFaction == "Alliance" then
        return playerFaction == "Alliance"
    end
    if recFaction == "H" or recFaction == "Horde" then
        return playerFaction == "Horde"
    end
    return true
end

function CR.IsQuestCompleted(qID, snapshot)
    if type(qID) ~= "number" or qID <= 0 then return false end
    local completed = snapshot and snapshot.completedQuests
    if completed and completed[qID] ~= nil then
        return completed[qID] == true
    end
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if snapshot and snapshot.activeQuests and snapshot.activeQuests[qID] ~= nil then
        local recent = qapi and qapi._recentlyCompleted and qapi._recentlyCompleted[qID]
        if recent == true then
            return true
        elseif type(recent) == "number" and type(_G.GetTime) == "function" and _G.GetTime() <= recent then
            return true
        end
        return false
    end
    if qapi and qapi.IsQuestCompleted then
        return qapi:IsQuestCompleted(qID) == true
    end
    return false
end

function CR.ClockMs()
    if _G.debugprofilestop then
        return _G.debugprofilestop()
    end
    if os and os.clock then
        return os.clock() * 1000
    end
    return ((_G.GetTime and _G.GetTime()) or 0) * 1000
end

function CR.ScheduleDeferred(delay, fn)
    if type(fn) ~= "function" then return end
    if _G.C_Timer and type(_G.C_Timer.After) == "function" then
        _G.C_Timer.After(delay or 0, fn)
    else
        fn()
    end
end

function CR.NormalizeFactionTag(f)
    if f == "A" or f == "Alliance" then return "A" end
    if f == "H" or f == "Horde" then return "H" end
    return "B"
end

function CR.NormalizeFlavorKey(flavor)
    if flavor == "retail" then return "retail" end
    return "forever"
end

function CR.StripPlanSteps(orderedNodes, kindA, kindB, kindC)
    if type(orderedNodes) ~= "table" then return orderedNodes end
    local found = false
    for i = 1, #orderedNodes do
        local n = orderedNodes[i]
        if n and (n.kind == kindA or (kindB and n.kind == kindB) or (kindC and n.kind == kindC)) then
            found = true
            break
        end
    end
    if not found then return orderedNodes end
    local cleaned = {}
    for i = 1, #orderedNodes do
        local n = orderedNodes[i]
        if n and n.kind ~= kindA and not (kindB and n.kind == kindB) and not (kindC and n.kind == kindC) then
            cleaned[#cleaned + 1] = n
        end
    end
    return cleaned
end

function CR.InjectPlanStep(plan, stripKind, stepNode, insertIndex)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    local cleaned = CR.StripPlanSteps(plan.orderedNodes, stripKind)
    if stepNode then
        if cleaned == plan.orderedNodes then
            local copy = {}
            for i = 1, #cleaned do copy[i] = cleaned[i] end
            cleaned = copy
        end
        local idx = insertIndex or 1
        if type(idx) == "function" then
            idx = idx(cleaned, stepNode) or 1
        end
        table.insert(cleaned, idx, stepNode)
    end
    plan.orderedNodes = cleaned
    return plan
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

local function CopyRouteValue(val, depth)
    if type(val) ~= "table" or (depth or 0) > 6 then return val end
    local out = {}
    for k, v in pairs(val) do
        out[k] = CopyRouteValue(v, (depth or 0) + 1)
    end
    return out
end

function CR:SelectManualTargetQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    self.Config:Init()
    if self.Config.RemoveSkippedForQuest then
        self.Config:RemoveSkippedForQuest(questID)
    end
    local rec = self.currentPlan and self.currentPlan.graph and self.currentPlan.graph.quests and self.currentPlan.graph.quests[questID]
    if not rec and self.Providers and self.Providers.PrebuiltGraph then
        local flavor = (self.lastSnapshot and self.lastSnapshot.flavor)
            or (self.Compat and self.Compat.Flavor and self.Compat.Flavor:GetProfile())
            or "forever"
        local ds = self.Providers.PrebuiltGraph:GetDataset(flavor)
        rec = ds and ds.quests and ds.quests[questID]
    end
    local isDungeonQuest = rec and (rec.isDungeon == true or rec.d == true)
    local dungeonID = isDungeonQuest and (rec.dungeonID or rec.di)
    if dungeonID then
        local active = self.lastSnapshot and self.lastSnapshot.activeQuests and self.lastSnapshot.activeQuests[questID]
        local isRaw = (rec.questID == nil)
        local hasInterior = (rec.hasInteriorFinisher == true) or (isRaw and rec.d == true and not rec.fn)
        local isOutdoorTurninReady = (active and active.isComplete == true and not hasInterior)
        if not isOutdoorTurninReady then
            self.Config:ClearTargets()
            self.Config:Set("selectedDungeonID", dungeonID)
            self.Config:Set("mode", "dungeon_prep")
            if self.EventBus then
                self.EventBus.activeJob = nil
            end
            self:Debug("Redirected dungeon quest", questID, "to Dungeon Prep for dungeon:", dungeonID)
            if self.EventBus and self.EventBus.MarkDirty then
                self.EventBus:MarkDirty("manual_dungeon_target", true)
            end
            return true
        end
    end
    if self.Config.charDb.prePinRouteState == nil then
        local cdb = self.Config.charDb
        cdb.prePinRouteState = {
            mode = self.Config:Get("mode"),
            autoPreset = self.Config:Get("autoPreset"),
            targetSubMode = self.Config:Get("targetSubMode"),
            targetQuests = CopyRouteValue(self.Config:GetTargetQuests() or {}, 0),
            activeCampaignLabel = cdb.activeCampaignLabel,
            activeCampaignMeta = CopyRouteValue(cdb.activeCampaignMeta, 0),
            preferredStartZoneID = cdb.preferredStartZoneID,
            preferredStartZoneName = cdb.preferredStartZoneName,
            selectedDungeonID = self.Config:Get("selectedDungeonID"),
            reputationFactionID = self.Config:Get("reputationFactionID"),
            repFarmGoal = CopyRouteValue(cdb.repFarmGoal, 0),
            autoPriorityQuestID = cdb.autoPriorityQuestID,
            autoPriorityKind = cdb.autoPriorityKind,
            autoEnabled = (self.Config.IsAutoEnabled and self.Config:IsAutoEnabled()) ~= false,
            autoOffQuestTarget = cdb.autoOffQuestTarget,
            committedPlan = CopyRouteValue(cdb.committedPlan, 0),
        }
    end
    if self.Config.ClearAutoPriorityQuestID then
        self.Config:ClearAutoPriorityQuestID()
    end
    self.Config.charDb.targetQuests = { questID }
    self.Config.charDb.manualPinnedQuestID = questID
    self.Config:Set("mode", "target")
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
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

function CR:UnpinManualTargetQuest(reason)
    self.Config:Init()
    local cdb = self.Config.charDb
    local prev = cdb and cdb.prePinRouteState or nil
    if cdb then
        cdb.manualPinnedQuestID = nil
        cdb.prePinRouteState = nil
        cdb.preAutoPriorityCommittedPlan = nil
    end
    if self.Config.ClearAutoPriorityQuestID then
        self.Config:ClearAutoPriorityQuestID()
    end
    if type(prev) == "table" and cdb then
        cdb.targetQuests = (type(prev.targetQuests) == "table") and CopyRouteValue(prev.targetQuests, 0) or {}
        cdb.activeCampaignLabel = prev.activeCampaignLabel
        cdb.activeCampaignMeta = CopyRouteValue(prev.activeCampaignMeta, 0)
        cdb.preferredStartZoneID = prev.preferredStartZoneID
        cdb.preferredStartZoneName = prev.preferredStartZoneName
        cdb.repFarmGoal = CopyRouteValue(prev.repFarmGoal, 0)
        cdb.committedPlan = CopyRouteValue(prev.committedPlan, 0)
        cdb.autoOffQuestTarget = prev.autoOffQuestTarget
        cdb.autoPriorityQuestID = prev.autoPriorityQuestID
        cdb.autoPriorityKind = prev.autoPriorityKind
        self.Config:Set("mode", prev.mode or "auto")
        if prev.autoPreset ~= nil then self.Config:Set("autoPreset", prev.autoPreset) end
        if prev.targetSubMode ~= nil then self.Config:Set("targetSubMode", prev.targetSubMode) end
        self.Config:Set("selectedDungeonID", prev.selectedDungeonID)
        self.Config:Set("reputationFactionID", prev.reputationFactionID)
        if prev.autoEnabled ~= nil then
            self.Config:Set("autoEnabled", prev.autoEnabled == true)
        end
        if self.EventBus then
            self.EventBus.activeJob = nil
            self.EventBus._lastSteerKey = nil
            self.EventBus._preJitPlan = nil
        end
        local rqt = self.Automation and self.Automation.RouteQuestTracker
        if rqt then
            rqt._lastAutoSuperTrackID = nil
            if rqt.MarkPassiveSuperTrackWindow then rqt:MarkPassiveSuperTrackWindow(1.5) end
            if rqt.ScheduleSort then rqt:ScheduleSort() end
        end
        if self.UI and self.UI.TrackerDock and self.UI.TrackerDock.UpdateAutoToggleButton then
            self.UI.TrackerDock:UpdateAutoToggleButton()
        end
        self:Debug("Unpinned manual Target quest; restored previous route state.")
        if self.Config.IsAutoEnabled and not self.Config:IsAutoEnabled()
            and self.Config:Get("mode") == "auto" and not cdb.autoOffQuestTarget
            and self.EventBus and self.EventBus.EnterAutoOffIdle
        then
            self.EventBus:EnterAutoOffIdle(self.lastSnapshot)
        elseif self.EventBus and self.EventBus.MarkDirty then
            self.EventBus:MarkDirty(reason or "unpin_target", true)
        end
        return true
    end
    return self:ReturnToAutoMode()
end

function CR:SelectStartZone(uiMapID, zoneName)
    if type(uiMapID) ~= "number" or uiMapID <= 0 then return false end
    self.Config:Init()
    self.Config:ClearTargets()
    if self.Config.charDb then
        self.Config.charDb.repFarmGoal = nil
        self.Config.charDb.activeCampaignLabel = nil
        self.Config.charDb.activeCampaignMeta = nil
    end
    self.Config:Set("reputationFactionID", nil)
    if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
        self.Automation.MapPOIRouting:ClearTargetPOI("route_picker_select", true)
    end
    self.Config:Set("mode", "auto")
    local curPreset = self.Config:Get("autoPreset")
    if curPreset == "turnins" or curPreset == "reputation" then
        self.Config:Set("autoPreset", self.Config:GetDefaultAutoPreset(self.lastSnapshot))
    end
    self.Config:SetPreferredStartZone(uiMapID, zoneName)
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    self:Debug("Selected starting zone route:", tostring(zoneName or uiMapID))
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("route_picker_select", true)
    end
    return true
end

function CR:SelectCampaignRoute(questIDs, label, meta)
    if type(questIDs) ~= "table" then return false end
    self.Config:Init()
    local snap = self.lastSnapshot
        or (self.Compat and self.Compat.CharacterAPI and self.Compat.CharacterAPI.GetCharacterSnapshot and self.Compat.CharacterAPI:GetCharacterSnapshot())
        or {}
    local seen = {}
    local remaining = {}
    for _, rawID in ipairs(questIDs) do
        local qID = tonumber(rawID)
        if qID and qID > 0 and not seen[qID] then
            seen[qID] = true
            local isDone = self.IsQuestCompleted and self.IsQuestCompleted(qID, snap)
            if not isDone then
                remaining[#remaining + 1] = qID
            end
        end
    end
    local displayLabel = (type(label) == "string" and label ~= "") and label or "Campaign"
    if #remaining == 0 then
        self:Print(string.format("All quests in %s are already completed.", displayLabel))
        return false
    end
    if self.Config.ClearAutoPriorityQuestID then
        self.Config:ClearAutoPriorityQuestID()
    end
    if self.Config.ClearPreferredStartZone then
        self.Config:ClearPreferredStartZone()
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
        self.Automation.MapPOIRouting:ClearTargetPOI("btwquests_campaign", true)
    end
    self.Config:Set("reputationFactionID", nil)
    if self.Config:Get("autoPreset") == "reputation" then
        self.Config:Set("autoPreset", self.Config:GetDefaultAutoPreset(self.lastSnapshot))
    end
    self.Config.charDb.repFarmGoal = nil
    self.Config.charDb.prePinRouteState = nil
    self.Config.charDb.preAutoPriorityCommittedPlan = nil
    self.Config.charDb.targetQuests = remaining
    self.Config.charDb.manualPinnedQuestID = (#remaining == 1 and remaining[1] or nil)
    self.Config.charDb.activeCampaignLabel = displayLabel
    self.Config.charDb.activeCampaignMeta = meta
    self.Config:Set("mode", "target")
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    local kindWord = (meta and meta.kind == "category") and "zone" or "campaign"
    self:Print(string.format("Routing %s: %s (%d remaining quest%s)", kindWord, displayLabel, #remaining, #remaining == 1 and "" or "s"))
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("btwquests_campaign", true)
    end
    return true
end

function CR:SelectDungeonPrep(dungeonID, dungeonName, reason)
    if type(dungeonID) ~= "number" or dungeonID <= 0 then return false end
    self.Config:Init()
    self.Config:ClearTargets()
    if self.Config.ClearPreferredStartZone then
        self.Config:ClearPreferredStartZone()
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.Config.charDb then
        self.Config.charDb.exitedDungeonID = nil
        self.Config.charDb.lastCompletedDungeonID = nil
        self.Config.charDb.lastCompletedDungeonName = nil
        self.Config.charDb.repFarmGoal = nil
    end
    self.Config:Set("reputationFactionID", nil)
    if self.Config:Get("autoPreset") == "reputation" then
        self.Config:Set("autoPreset", self.Config:GetDefaultAutoPreset(self.lastSnapshot))
    end
    self.Config:Set("selectedDungeonID", dungeonID)
    self.Config:Set("mode", "dungeon_prep")
    if CR.UI and CR.UI.DungeonRecommendBar then
        CR.UI.DungeonRecommendBar._dismissed = false
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    if self.Navigation and self.Navigation.TravelOracle and self.Navigation.TravelOracle.ClearCache then
        self.Navigation.TravelOracle:ClearCache()
    end
    self:Debug("Activated Dungeon Prep for:", tostring(dungeonName or dungeonID))
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty(reason or "route_picker_dungeon", true)
    end
    return true
end

function CR:ReturnToAutoMode()
    self.Config:Init()
    local curMode = self.Config:Get("mode")
    local curPreset = self.Config:Get("autoPreset")
    self.Config:ClearTargets()
    if self.Config.ClearPreferredStartZone then
        self.Config:ClearPreferredStartZone()
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.Config.charDb then
        self.Config.charDb.exitedDungeonID = nil
        self.Config.charDb.lastCompletedDungeonID = nil
        self.Config.charDb.lastCompletedDungeonName = nil
        self.Config.charDb.repFarmGoal = nil
        self.Config.charDb.prePinRouteState = nil
        self.Config.charDb.preAutoPriorityCommittedPlan = nil
    end
    self.Config:Set("reputationFactionID", nil)
    if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
        self.Automation.MapPOIRouting:ClearTargetPOI("return_to_auto", true)
    end
    self.Config:Set("mode", "auto")
    if curPreset == "reputation" or (curMode == "auto" and curPreset == "turnins") then
        self.Config:Set("autoPreset", self.Config:GetDefaultAutoPreset(self.lastSnapshot))
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    local rqt = self.Automation and self.Automation.RouteQuestTracker
    if rqt then
        rqt._lastAutoSuperTrackID = nil
        if rqt.MarkPassiveSuperTrackWindow then rqt:MarkPassiveSuperTrackWindow(1.5) end
        if rqt.ScheduleSort then rqt:ScheduleSort() end
    end
    if CR.UI and CR.UI.DungeonRecommendBar then
        CR.UI.DungeonRecommendBar._dismissed = false
    end
    self:Debug("Returned to Auto routing mode.")
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("return_to_auto", true)
    end
    return true
end

function CR:StartFactionRepRoute(factionID, factionName, targetStanding, returnDungeonID)
    if type(factionID) ~= "number" or factionID <= 0 then return false end
    self.Config:Init()
    local cap = self.Compat and self.Compat.CharacterAPI
    local fName = factionName or (cap and cap.GetFactionName and cap:GetFactionName(factionID)) or ("Faction " .. tostring(factionID))
    local target = tonumber(targetStanding) or 0
    local standingLabel = (cap and cap.GetStandingLabel and cap:GetStandingLabel(target)) or tostring(target)

    self.Config:ClearTargets()
    if self.Config.ClearPreferredStartZone then
        self.Config:ClearPreferredStartZone()
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
        self.Automation.MapPOIRouting:ClearTargetPOI("faction_rep_farm", true)
    end
    self.Config:Set("mode", "auto")
    self.Config:Set("autoPreset", "reputation")
    self.Config:Set("reputationFactionID", factionID)
    if self.Config.charDb then
        self.Config.charDb.repFarmGoal = {
            factionID = factionID,
            factionName = fName,
            targetStanding = target,
            returnDungeonID = returnDungeonID,
        }
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    self:Print(string.format("Optimizing %s reputation toward %s.", fName, standingLabel))
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("faction_rep_farm", true)
    end
    return true
end

function CR:SelectReputationRoute(factionID, factionName)
    self.Config:Init()
    local cap = self.Compat and self.Compat.CharacterAPI
    local fid = tonumber(factionID)
    if fid and fid > 0 then
        local fName = factionName or (cap and cap.GetFactionName and cap:GetFactionName(fid)) or ("Faction " .. tostring(fid))
        self.Config:ClearTargets()
        if self.Config.ClearPreferredStartZone then self.Config:ClearPreferredStartZone() end
        if self.Config.ClearCommittedPlan then self.Config:ClearCommittedPlan() end
        if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
            self.Automation.MapPOIRouting:ClearTargetPOI("select_reputation", true)
        end
        self.Config:Set("mode", "auto")
        self.Config:Set("autoPreset", "reputation")
        self.Config:Set("reputationFactionID", fid)
        if self.Config.charDb then
            self.Config.charDb.repFarmGoal = {
                factionID = fid,
                factionName = fName,
                targetStanding = 42000,
            }
        end
        if self.EventBus then
            self.EventBus.activeJob = nil
            self.EventBus._lastSteerKey = nil
        end
        self:Print(string.format("Routing for reputation: %s.", fName))
    else
        self.Config:ClearTargets()
        if self.Config.ClearPreferredStartZone then self.Config:ClearPreferredStartZone() end
        if self.Config.ClearCommittedPlan then self.Config:ClearCommittedPlan() end
        if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
            self.Automation.MapPOIRouting:ClearTargetPOI("select_reputation", true)
        end
        self.Config:Set("mode", "auto")
        self.Config:Set("autoPreset", "reputation")
        self.Config:Set("reputationFactionID", nil)
        if self.Config.charDb then
            self.Config.charDb.repFarmGoal = nil
        end
        if self.EventBus then
            self.EventBus.activeJob = nil
            self.EventBus._lastSteerKey = nil
        end
        self:Print("Routing for all reputations (any faction).")
    end
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("select_reputation", true)
    end
    if self.UI and self.UI.ModePanel and self.UI.ModePanel.frame and self.UI.ModePanel.frame.IsShown and self.UI.ModePanel.frame:IsShown() then
        self.UI.ModePanel:Refresh()
    end
    if self.UI and self.UI.RoutePickerPanel and self.UI.RoutePickerPanel.frame and self.UI.RoutePickerPanel.frame.IsShown and self.UI.RoutePickerPanel.frame:IsShown() then
        self.UI.RoutePickerPanel:Refresh(self.lastSnapshot, self.currentPlan and self.currentPlan.graph)
    end
    if self.UI and self.UI.TrackerDock and self.UI.TrackerDock.Refresh and self.currentPlan then
        self.UI.TrackerDock:Refresh(self.currentPlan, self.lastSnapshot)
    end
    return true
end

function CR:StopFactionRepRoute(returnToDungeon)
    self.Config:Init()
    local goal = self.Config.charDb and self.Config.charDb.repFarmGoal
    if self.Config.charDb then
        self.Config.charDb.repFarmGoal = nil
    end
    self.Config:Set("reputationFactionID", nil)
    if returnToDungeon and goal and type(goal.returnDungeonID) == "number" and goal.returnDungeonID > 0 then
        return self:SelectDungeonPrep(goal.returnDungeonID, nil, "rep_farm_return_dungeon")
    end
    self.Config:Set("mode", "auto")
    if self.Config:Get("autoPreset") == "reputation" then
        self.Config:Set("autoPreset", self.Config:GetDefaultAutoPreset(self.lastSnapshot))
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("rep_farm_stop", true)
    end
    return true
end

function CR:SetAutoEnabled(enabled, reason)
    self.Config:Init()
    local turnOn = (enabled == true)
    self.Config:SetAutoEnabled(turnOn)
    if not turnOn then
        if self.Config.ClearAutoPriorityQuestID then
            self.Config:ClearAutoPriorityQuestID()
        end
        if self.Config.ClearPreferredStartZone then
            self.Config:ClearPreferredStartZone()
        end
        if self.Config.ClearCommittedPlan then
            self.Config:ClearCommittedPlan()
        end
        if self.Config.charDb then
            self.Config.charDb.autoOffQuestTarget = nil
        end
        if self.EventBus and self.EventBus.EnterAutoOffIdle then
            self.EventBus:EnterAutoOffIdle(self.lastSnapshot)
        end
    else
        if self.Config.charDb then
            self.Config.charDb.autoOffQuestTarget = nil
        end
        self.Config:Set("mode", "auto")
        if self.EventBus and self.EventBus.MarkDirty then
            self.EventBus:MarkDirty(reason or "toggle_auto_on", true)
        end
    end
    if self.UI and self.UI.TrackerDock and self.UI.TrackerDock.UpdateAutoToggleButton then
        self.UI.TrackerDock:UpdateAutoToggleButton()
    end
    return turnOn
end

function CR:ToggleAutoEnabled()
    self.Config:Init()
    return self:SetAutoEnabled(not self.Config:IsAutoEnabled(), "header_toggle")
end

function CR:SetAutoPriorityQuest(questID, targetKind)
    if type(questID) ~= "number" or questID <= 0 then return false end
    self.Config:Init()
    if self.Config:Get("mode") ~= "auto" then
        return false
    end
    if not targetKind then
        local active = (self.Compat and self.Compat.QuestAPI and self.Compat.QuestAPI.GetActiveQuests and self.Compat.QuestAPI:GetActiveQuests())
            or (self.lastSnapshot and self.lastSnapshot.activeQuests)
            or nil
        local aq = active and active[questID]
        targetKind = (aq and aq.isComplete == true) and "turnin" or "objective"
    end
    if self.Config.RemoveSkippedForQuest then
        self.Config:RemoveSkippedForQuest(questID)
    end
    if self.Automation and self.Automation.MapPOIRouting and self.Automation.MapPOIRouting.HasActivePOI and self.Automation.MapPOIRouting:HasActivePOI() then
        self.Automation.MapPOIRouting:ClearTargetPOI("quest_priority", true)
    end
    if self.Config.charDb and self.Config.charDb.preAutoPriorityCommittedPlan == nil and self.Config.charDb.committedPlan ~= nil then
        self.Config.charDb.preAutoPriorityCommittedPlan = CopyRouteValue(self.Config.charDb.committedPlan, 0)
    end
    if self.Config.SetAutoPriorityQuestID then
        self.Config:SetAutoPriorityQuestID(questID, targetKind)
    end
    if self.Config.IsAutoEnabled and not self.Config:IsAutoEnabled() and self.Config.charDb then
        self.Config.charDb.autoOffQuestTarget = questID
    end
    if self.Config.ClearCommittedPlan then
        self.Config:ClearCommittedPlan()
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
    end
    if self.Automation and self.Automation.RouteQuestTracker then
        local now = (_G.GetTime and _G.GetTime()) or 0
        self.Automation.RouteQuestTracker._lastAutoSuperTrackID = questID
        self.Automation.RouteQuestTracker._internalSuperTrackUntil = now + 1.5
        if self.Automation.RouteQuestTracker.ScheduleSort then
            self.Automation.RouteQuestTracker:ScheduleSort()
        end
    end
    self:Debug("Prioritized manual yellow quest in Auto route:", questID, tostring(targetKind))
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty("manual_yellow_priority", true)
    end
    return true
end

function CR:ClearAutoPriorityQuest(reason)
    self.Config:Init()
    local cdb = self.Config.charDb
    if self.Config.ClearAutoPriorityQuestID then
        self.Config:ClearAutoPriorityQuestID()
    end
    if cdb and cdb.preAutoPriorityCommittedPlan ~= nil then
        cdb.committedPlan = CopyRouteValue(cdb.preAutoPriorityCommittedPlan, 0)
        cdb.preAutoPriorityCommittedPlan = nil
    end
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
        self.EventBus._preJitPlan = nil
    end
    local rqt = self.Automation and self.Automation.RouteQuestTracker
    if rqt then
        rqt._lastAutoSuperTrackID = nil
        if rqt.MarkPassiveSuperTrackWindow then rqt:MarkPassiveSuperTrackWindow(1.5) end
        if rqt.ScheduleSort then rqt:ScheduleSort() end
    end
    self:Debug("Cleared manual yellow priority quest; restoring prior Auto plan.")
    if self.EventBus and self.EventBus.MarkDirty then
        self.EventBus:MarkDirty(reason or "clear_auto_priority", true)
    end
    return true
end

function CR:SkipCurrentStep()
    self.Config:Init()
    local plan = self.currentPlan
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first then return false end
    if first.questID and self.Config.charDb and self.Config.charDb.autoPriorityQuestID == first.questID and self.Config.ClearAutoPriorityQuestID then
        self.Config:ClearAutoPriorityQuestID()
    end

    if first.kind == "class_trainer" and self.Automation and self.Automation.ClassTrainerRouting then
        local ctr = self.Automation.ClassTrainerRouting
        if ctr.DismissLevel then ctr:DismissLevel(first.dueLevel) end
        if ctr.CancelTrainerDetour then ctr:CancelTrainerDetour() end
        return true, { kind = "node", nodeId = first.id, label = "Class Trainer" }
    end
    if first.kind == "vendor" and self.Automation and self.Automation.VendorRouting then
        local vr = self.Automation.VendorRouting
        local rawVLabel = (self.UI and self.UI.TrackerDock and self.UI.TrackerDock.FormatNodeLine
            and self.UI.TrackerDock:FormatNodeLine(first, plan.graph, self.lastSnapshot))
            or first.vendorName or first.id
        local cleanVLabel = tostring(rawVLabel):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local vEntry = { kind = "node", nodeId = first.id, label = cleanVLabel }
        if vr.SkipCurrentVendorStop then
            vr:SkipCurrentVendorStop(first, self.lastSnapshot)
        end
        if self.Config.PushSkippedStep then
            self.Config:PushSkippedStep(vEntry)
        end
        if type(plan.orderedNodes) == "table" and plan.orderedNodes[1] == first then
            table.remove(plan.orderedNodes, 1)
        end
        plan.vendorRecommendation = nil
        plan.vendorStepActive = nil
        plan.vendorInterleaved = nil
        if self.EventBus then
            self.EventBus._lastSteerKey = nil
        end
        if self.Navigation and self.Navigation.TerrainPathfinder and self.Navigation.TerrainPathfinder.Cancel then
            self.Navigation.TerrainPathfinder:Cancel()
        end
        if self.EventBus and self.EventBus.DispatchPlan and self.lastSnapshot then
            self.EventBus:DispatchPlan(plan, self.lastSnapshot, { reason = "skip_vendor" })
        elseif self.UI and self.UI.TrackerDock and self.UI.TrackerDock.Refresh then
            self.UI.TrackerDock:Refresh(plan)
        end
        return true, vEntry
    end
    if first.kind == "map_poi" and self.Automation and self.Automation.MapPOIRouting then
        self.Automation.MapPOIRouting:ClearTargetPOI("skip")
        if self.Config.IsAutoEnabled and not self.Config:IsAutoEnabled() and self.EventBus and self.EventBus.EnterAutoOffIdle then
            self.EventBus:EnterAutoOffIdle(self.lastSnapshot)
        end
        return true, { kind = "node", nodeId = first.id, label = first.poiName or "POI" }
    end
    if self.Config.IsAutoEnabled and not self.Config:IsAutoEnabled() then
        if self.Config.ClearAutoPriorityQuestID then self.Config:ClearAutoPriorityQuestID() end
        if self.Config.charDb then self.Config.charDb.autoOffQuestTarget = nil end
        if self.EventBus and self.EventBus.EnterAutoOffIdle then
            self.EventBus:EnterAutoOffIdle(self.lastSnapshot)
        end
        return true, { kind = "node", nodeId = first.id, label = first.title or first.id }
    end

    local rawLabel = (self.UI and self.UI.TrackerDock and self.UI.TrackerDock.FormatNodeLine
        and self.UI.TrackerDock:FormatNodeLine(first, plan.graph, self.lastSnapshot))
        or first.id
    local cleanLabel = tostring(rawLabel):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")

    local entry
    if first.kind == "pickup" and first.questID then
        entry = {
            kind = "quest",
            questID = first.questID,
            nodeId = first.id,
            label = cleanLabel,
        }
    else
        local nodeIds = { first.id }
        local seen = { [first.id] = true }
        if first.kind == "objective" and first.questID and type(first.objectiveIndices) == "table" then
            for _, idx in ipairs(first.objectiveIndices) do
                local nid = "obj:" .. tostring(first.questID) .. ":" .. tostring(idx)
                if not seen[nid] then
                    seen[nid] = true
                    nodeIds[#nodeIds + 1] = nid
                end
            end
        end
        entry = {
            kind = "node",
            questID = first.questID,
            nodeId = first.id,
            nodeIds = nodeIds,
            label = cleanLabel,
        }
    end

    local suppressedAtNpc = false
    if first.kind == "pickup" and first.questID then
        local logFull = (self.lastSnapshot and type(self.lastSnapshot.freeLogSlots) == "number" and self.lastSnapshot.freeLogSlots <= 0) or false
        if not logFull then
            local net = self.Navigation and self.Navigation.TravelNetwork
            local cap = self.Compat and self.Compat.CharacterAPI
            local curPos = (cap and cap.GetPosition and cap:GetPosition()) or (self.lastSnapshot and self.lastSnapshot.position)
            local targetGuid = _G.UnitGUID and _G.UnitGUID("target")
            local targetNpcStr = type(targetGuid) == "string"
                and (targetGuid:match("^Creature%-[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-(%d+)%-")
                    or targetGuid:match("^Vehicle%-[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-(%d+)%-"))
                or nil
            local targetNpcID = targetNpcStr and tonumber(targetNpcStr) or nil
            local matchedNpcID = nil
            local nearStarter = false
            for _, loc in ipairs(first.locations or {}) do
                if targetNpcID and loc.npcID and loc.npcID == targetNpcID then
                    nearStarter = true
                    matchedNpcID = loc.npcID
                    break
                end
                if curPos and net and net.PlanarDistance then
                    local d = net:PlanarDistance(curPos, loc)
                    if type(d) == "number" and d <= 35 then
                        nearStarter = true
                        matchedNpcID = loc.npcID
                        break
                    end
                end
            end
            if nearStarter and self.EventBus and self.EventBus.SuppressUnavailableQuest then
                suppressedAtNpc = self.EventBus:SuppressUnavailableQuest(first.questID, "npc_visited_not_offered", matchedNpcID)
            end
        end
    end

    self.Config:PushSkippedStep(entry)

    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
        self.EventBus._lastAreasKey = nil
        self.EventBus._lastAreasResult = nil
        self.EventBus._lastOverlapPlan = nil
        self.EventBus._lastOverlapGroupSig = nil
    end
    if self.Navigation and self.Navigation.ObjectiveAreaGuidance then
        if self.Navigation.ObjectiveAreaGuidance.InvalidateCache then
            self.Navigation.ObjectiveAreaGuidance:InvalidateCache()
        end
        self.Navigation.ObjectiveAreaGuidance._lastTargetKey = nil
        self.Navigation.ObjectiveAreaGuidance._lastQuestID = nil
    end
    if self.UI and self.UI.TrackerDock then
        self.UI.TrackerDock._overlapCache = nil
        self.UI.TrackerDock._nearbyPickupCache = nil
        self.UI.TrackerDock._mediumTermCache = nil
    end
    if self.Navigation and self.Navigation.TerrainPathfinder and self.Navigation.TerrainPathfinder.Cancel then
        self.Navigation.TerrainPathfinder:Cancel()
    end

    if self.Config.charDb and self.Config.charDb.manualPinnedQuestID and first.questID == self.Config.charDb.manualPinnedQuestID then
        self.Config:ClearTargets()
        self.Config:Set("mode", "auto")
    end

    local jc = plan.activeJourneyCommitment
    if jc and (jc.targetNodeID == first.id or (first.questID and jc.targetQuestID == first.questID)) then
        local ho = self.Solver and self.Solver.HorizonOrchestrator
        local oracle = self.Navigation and self.Navigation.TravelOracle
        if ho and ho.ReleaseArc then
            ho:ReleaseArc(plan, oracle)
        else
            plan.activeJourneyCommitment = nil
            if oracle then oracle._committedJourney = nil end
        end
    end

    local removeSet = {}
    if entry.nodeId then removeSet[entry.nodeId] = true end
    if type(entry.nodeIds) == "table" then
        for _, nid in ipairs(entry.nodeIds) do
            removeSet[nid] = true
        end
    end
    if type(plan.orderedNodes) == "table" then
        local remaining = {}
        for _, node in ipairs(plan.orderedNodes) do
            local drop = removeSet[node.id] == true
                or (entry.questID and node.questID == entry.questID)
            if not drop then
                remaining[#remaining + 1] = node
            end
        end
        plan.orderedNodes = remaining
    end

    if self.lastSnapshot and self.Compat and self.Compat.CharacterAPI and self.Compat.CharacterAPI.GetPosition then
        local livePos = self.Compat.CharacterAPI:GetPosition()
        if livePos and (livePos.uiMapID or (livePos.x and livePos.x ~= 0) or (livePos.y and livePos.y ~= 0)) then
            self.lastSnapshot.position = livePos
        end
    end

    if self.EventBus and self.EventBus.DispatchPlan and self.lastSnapshot then
        self.EventBus:DispatchPlan(plan, self.lastSnapshot)
    elseif self.UI and self.UI.TrackerDock and self.UI.TrackerDock.Refresh then
        self.UI.TrackerDock:Refresh(plan)
    end
    if self.EventBus and self.EventBus.MarkDirty and _G.C_Timer and _G.C_Timer.After and not suppressedAtNpc then
        self.EventBus:MarkDirty("skip_step", true)
    end
    return true, entry
end

local function ClearIneligibleForSkippedEntry(self, entry)
    if not entry then return end
    if type(entry.nodeId) == "string" and entry.nodeId:sub(1, 7) == "vendor:"
        and self.Automation and self.Automation.VendorRouting and self.Automation.VendorRouting.ClearVendorSkip
    then
        self.Automation.VendorRouting:ClearVendorSkip()
    end
    if not entry.questID then return end
    if self.Config and self.Config.GetCharIneligibleQuests then
        local ch = self.Config:GetCharIneligibleQuests()
        local inel = ch and ch[entry.questID]
        if type(inel) == "table" and inel.reason == "npc_visited_not_offered" then
            self.Config:ClearIneligibleQuestForChar(entry.questID)
            if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
                local okC, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
                if okC and type(qc) == "table" and type(qc.UnsuppressRuntimeQuest) == "function" then
                    pcall(qc.UnsuppressRuntimeQuest, entry.questID)
                end
            end
        end
    end
end

local function FinalizeUnskipRefresh(self, reason)
    if self.EventBus then
        self.EventBus.activeJob = nil
        self.EventBus._lastSteerKey = nil
        self.EventBus._lastAreasKey = nil
        self.EventBus._lastAreasResult = nil
        self.EventBus._lastOverlapPlan = nil
        self.EventBus._lastOverlapGroupSig = nil
    end
    if self.UI and self.UI.TrackerDock then
        self.UI.TrackerDock._overlapCache = nil
        self.UI.TrackerDock._nearbyPickupCache = nil
        self.UI.TrackerDock._mediumTermCache = nil
    end
    if self.Navigation and self.Navigation.TerrainPathfinder and self.Navigation.TerrainPathfinder.Cancel then
        self.Navigation.TerrainPathfinder:Cancel()
    end
    if self.EventBus and self.EventBus.MarkDirty and _G.C_Timer and _G.C_Timer.After then
        self.EventBus:MarkDirty(reason or "unskip_step", true)
    elseif self.UI and self.UI.TrackerDock and self.UI.TrackerDock.Refresh then
        self.UI.TrackerDock:Refresh()
    end
    if self.UI and self.UI.InfoPopups and self.UI.InfoPopups.skippedFrame
        and self.UI.InfoPopups.skippedFrame.IsShown and self.UI.InfoPopups.skippedFrame:IsShown()
        and self.UI.InfoPopups.RefreshSkippedPopup
    then
        self.UI.InfoPopups:RefreshSkippedPopup()
    end
end

function CR:UnskipStepAt(index)
    self.Config:Init()
    local removed = self.Config.RemoveSkippedStepAt and self.Config:RemoveSkippedStepAt(index) or nil
    if not removed then return false end
    ClearIneligibleForSkippedEntry(self, removed)
    FinalizeUnskipRefresh(self, "unskip_step")
    return true, removed
end

function CR:UnskipLastStep()
    self.Config:Init()
    local popped = self.Config:PopSkippedStep()
    if not popped then return false end
    ClearIneligibleForSkippedEntry(self, popped)
    FinalizeUnskipRefresh(self, "unskip_step")
    return true, popped
end

function CR:ClearSkippedSteps()
    self.Config:Init()
    local list = self.Config:GetSkippedSteps()
    if #list == 0 then return false end
    for i = 1, #list do
        ClearIneligibleForSkippedEntry(self, list[i])
    end
    self.Config:ClearSkippedSteps()
    if self.Automation and self.Automation.VendorRouting and self.Automation.VendorRouting.ClearVendorSkip then
        self.Automation.VendorRouting:ClearVendorSkip()
    end
    FinalizeUnskipRefresh(self, "clear_skips")
    return true
end

function CR:HandleSlashCommand(raw)
    local input = tostring(raw or ""):match("^%s*(.-)%s*$")
    local cmd, arg = input:match("^(%S+)%s*(.-)$")
    cmd = cmd and cmd:lower() or "status"

    if cmd == "on" then
        self:SetAutoEnabled(true, "slash_on")
        self:Print("Full Auto enabled.")
    elseif cmd == "off" then
        self:SetAutoEnabled(false, "slash_off")
        self:Print("Full Auto disabled. Click any quest or map pin to route.")
    elseif cmd == "mode" and (arg == "auto" or arg == "target" or arg == "dungeon_prep") then
        self.Config:Set("mode", arg)
        self:Print("Mode set to:", arg)
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_mode", true) end
    elseif cmd == "preset" and (arg == "leveling" or arg == "gold" or arg == "dungeons" or arg == "completionist" or arg == "reputation" or arg == "turnins") then
        if arg == "leveling" and self.Config:IsMaxLevel(self.lastSnapshot) then
            if self.Config.SetExplicitAutoPreset then self.Config:SetExplicitAutoPreset("gold") else self.Config:Set("autoPreset", "gold") end
            self.Config:Set("mode", "auto")
            self:Print("At max level: auto preset set to gold (Gold/hr).")
        else
            if self.Config.SetExplicitAutoPreset then self.Config:SetExplicitAutoPreset(arg) else self.Config:Set("autoPreset", arg) end
            self.Config:Set("mode", "auto")
            self:Print("Auto preset set to:", arg)
        end
        if self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_preset", true) end
    elseif cmd == "turnins" then
        if self.Config.SetExplicitAutoPreset then self.Config:SetExplicitAutoPreset("turnins") else self.Config:Set("autoPreset", "turnins") end
        self.Config:Set("mode", "auto")
        self:Print("Auto preset set to: Turn In All Completed Quests")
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
    elseif cmd == "routes" or cmd == "route" then
        if self.UI and self.UI.RoutePickerPanel and self.UI.RoutePickerPanel.Toggle then
            self.UI.RoutePickerPanel:Toggle()
        else
            self:Print("RoutePickerPanel UI not loaded.")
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
    elseif cmd == "nav" then
        self.Config:Init()
        local sub, sub2 = (arg or ""):match("^(%S*)%s*(%S*)")
        sub = sub and sub:lower() or ""
        sub2 = sub2 and sub2:lower() or ""
        local tp = self.Navigation and self.Navigation.TerrainPathfinder
        local pos = self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetPosition()
        local inst = pos and pos.instanceID or 1
        if sub == "apr" or sub == "chrononav" then
            self.Config:Set("navEngine", sub)
            if tp and tp.ClearCache then tp:ClearCache() end
            if self.Navigation and self.Navigation.TravelOracle and self.Navigation.TravelOracle.ClearCache then
                self.Navigation.TravelOracle:ClearCache(true, false)
            end
            local active = tp and tp.GetActiveEngineName and tp:GetActiveEngineName(inst) or sub
            local unifiedOn = (self.Config.IsUnifiedNavMetricEnabled and self.Config:IsUnifiedNavMetricEnabled()) == true
            local modeTag = (sub == "apr" and unifiedOn) and " [Hybrid: Unified G_portal Macro + APR SmartPath Micro]"
                or ((sub == "chrononav" and unifiedOn) and " [Full Unified ChronoNav v2]" or "")
            self:Print(string.format("Nav engine set to '%s' (active on map %s: %s)%s.", sub, tostring(inst), tostring(active), modeTag))
            if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_nav", true) end
        elseif sub == "unified" and (sub2 == "on" or sub2 == "off") then
            local enabled = (sub2 == "on")
            self.Config:Set("unifiedNavMetric", enabled)
            if self.Navigation and self.Navigation.TravelOracle and self.Navigation.TravelOracle.ClearCache then
                self.Navigation.TravelOracle:ClearCache(true, false)
            end
            self:Print(string.format("Unified CNH1 distance metric: %s.", enabled and "ON" or "OFF"))
            if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_nav_unified", true) end
        elseif sub == "chain" and (sub2 == "on" or sub2 == "off") then
            local enabled = (sub2 == "on")
            self.Config:Set("showPreviewChain", enabled)
            if not enabled and self.Navigation and self.Navigation.MapLines and self.Navigation.MapLines.ClearPreviewLegs then
                self.Navigation.MapLines:ClearPreviewLegs()
            end
            self:Print(string.format("Preview chain geodesic lines: %s.", enabled and "ON" or "OFF"))
            if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_nav_chain", true) end
        elseif sub == "safety" then
            if sub2 == "auto" then
                self.Config:Set("pathSafetyAuto", true)
                if tp and tp.ClearCache then tp:ClearCache() end
                if self.Navigation and self.Navigation.TravelOracle and self.Navigation.TravelOracle.ClearCache then
                    self.Navigation.TravelOracle:ClearCache(true, false)
                end
                local eff = (self.Config.GetEffectivePathSafety and self.Config:GetEffectivePathSafety(self.lastSnapshot)) or 0.5
                local pct = math.floor(eff * 100 + 0.5)
                local label = (pct <= 25 and "Direct") or (pct >= 75 and "Roads / Safe") or "Balanced"
                self:Print(string.format("Pathing style set to Auto (currently %s, %d%%).", label, pct))
                if self.UI and self.UI.ModePanel and self.UI.ModePanel.frame and self.UI.ModePanel.frame.IsShown and self.UI.ModePanel.frame:IsShown() then
                    self.UI.ModePanel:Refresh()
                end
                if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_nav_safety", true) end
            else
                local n = tonumber(sub2)
                if n then
                    if n < 0 then n = 0 elseif n > 100 then n = 100 end
                    local v = n / 100
                    self.Config:Set("pathSafety", v)
                    if tp and tp.ClearCache then tp:ClearCache() end
                    if self.Navigation and self.Navigation.TravelOracle and self.Navigation.TravelOracle.ClearCache then
                        self.Navigation.TravelOracle:ClearCache(true, false)
                    end
                    local label = (n <= 25 and "Direct") or (n >= 75 and "Roads / Avoid Mobs") or "Balanced"
                    self:Print(string.format("Pathing style set to %s (%d%%).", label, math.floor(n + 0.5)))
                    if self.UI and self.UI.ModePanel and self.UI.ModePanel.frame and self.UI.ModePanel.frame.IsShown and self.UI.ModePanel.frame:IsShown() then
                        self.UI.ModePanel:Refresh()
                    end
                    if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("slash_nav_safety", true) end
                else
                    self:Print("Usage: /cr nav safety auto | <0-100> (0=Direct, 50=Balanced, 100=Roads/Avoid Mobs)")
                end
            end
        else
            local st = tp and tp.GetStatusInfo and tp:GetStatusInfo(inst) or {}
            local mem = tp and tp.GetEngineMemoryStats and tp:GetEngineMemoryStats() or {}
            local cnStats = self.ChronoNav and self.ChronoNav.Data and self.ChronoNav.Data.GetStats and self.ChronoNav.Data.GetStats() or {}
            local effSafety, isAutoSafety = 0.5, false
            if self.Config.GetEffectivePathSafety then
                effSafety, isAutoSafety = self.Config:GetEffectivePathSafety(self.lastSnapshot)
            else
                effSafety = tonumber(self.Config:Get("pathSafety")) or 0.5
            end
            local safetyPct = math.floor(effSafety * 100 + 0.5)
            local safetyStr = isAutoSafety and string.format("auto(%d%%)", safetyPct) or string.format("%d%%", safetyPct)
            local unifiedOn = (self.Config.IsUnifiedNavMetricEnabled and self.Config:IsUnifiedNavMetricEnabled()) == true
            self:Print(string.format(
                "Nav engine: pref=%s active=%s (map %s) unified=%s chain=%s safety=%s libAPR=%s chronoNav=%s hasMap=%s | cached tiles/zones=%s hierarchies/regions=%s corridors/graphs=%s macro=%s",
                tostring(st.preferredEngine or self.Config:Get("navEngine") or "chrononav"),
                tostring(st.activeEngine or "none"),
                tostring(inst),
                tostring(unifiedOn),
                tostring(self.Config:Get("showPreviewChain") ~= false),
                safetyStr,
                tostring(st.libLoaded),
                tostring(st.chronoNavLoaded),
                tostring(st.hasMap),
                tostring(mem.zones or 0),
                tostring(mem.regions or 0),
                tostring(mem.graphs or 0),
                tostring(cnStats.cachedMacro or 0)
            ))
            self:Print("Usage: /cr nav apr | chrononav | unified on|off | chain on|off | safety auto | <0-100> | status")
        end
    elseif cmd == "navdebug" then
        local pos = self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetPosition()
        local inst = pos and pos.instanceID or 1
        local status = self.Navigation.TerrainPathfinder and self.Navigation.TerrainPathfinder.GetStatusInfo
            and self.Navigation.TerrainPathfinder:GetStatusInfo(inst) or {}
        local pinned = self.Config and self.Config.charDb and self.Config.charDb.manualPinnedQuestID
        local hasMarker = (self.Navigation.MapLines and self.Navigation.MapLines.targetMarker ~= nil)
        self:Print(string.format(
            "NavDebug: pref=%s active=%s libAPR=%s chronoNav=%s hasMap(%s)=%s pathVerts=%s marker=%s pinnedQuest=%s lastState=%s(%s) approach=%s",
            tostring(status.preferredEngine), tostring(status.activeEngine),
            tostring(status.libLoaded), tostring(status.chronoNavLoaded), tostring(inst),
            tostring(status.hasMap), tostring(status.activeVertices or 0),
            tostring(hasMarker), tostring(pinned),
            tostring(status.lastState), tostring(status.lastReason), tostring(status.lastApproach)
        ))
    elseif cmd == "skip" or cmd == "next" then
        local ok, entry = self:SkipCurrentStep()
        if ok and entry then
            self:Print("Skipped step:", entry.label or entry.nodeId or "step")
        else
            self:Print("No active step to skip.")
        end
    elseif cmd == "skipped" then
        if self.UI and self.UI.InfoPopups and self.UI.InfoPopups.ToggleSkippedPopup then
            self.UI.InfoPopups:ToggleSkippedPopup()
        else
            local list = self.Config and self.Config.GetSkippedSteps and self.Config:GetSkippedSteps() or {}
            self:Print(string.format("Skipped items: %d", #list))
        end
    elseif cmd == "leyline" or cmd == "leylines" then
        self.Config:Init()
        local ll = self.Automation and self.Automation.LeyLineRouting
        local sub = (arg or ""):match("^(%S*)")
        sub = sub and sub:lower() or ""
        local snap = self.Compat and self.Compat.CharacterAPI and self.Compat.CharacterAPI.GetCharacterSnapshot and self.Compat.CharacterAPI:GetCharacterSnapshot()
        local profile = ll and ll.GetPlayerProfile and ll:GetPlayerProfile(snap) or nil
        if sub == "off" or sub == "disable" then
            self.Config:Set("autoRouteLeyLines", false)
            self:Print("Skyborne Ley Line / Convergence routing disabled.")
            if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("leyline_opt", true) end
        elseif sub == "auto" or sub == "on" or sub == "enable" then
            self.Config:Set("autoRouteLeyLines", true)
            self:Print("Skyborne Ley Line / Convergence routing enabled.")
            if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("leyline_opt", true) end
        elseif sub == "clear" then
            local kind = (profile and profile.nodeKind) or "ley_line"
            self.Config:ClearObservedLeyLines(kind)
            self:Print("Cleared observed " .. kind .. " locations.")
        elseif sub == "add" then
            local pos = snap and snap.position
            if pos and pos.uiMapID and pos.mapX and pos.mapY then
                local kind = (profile and profile.nodeKind) or "ley_line"
                self.Config:RecordObservedLeyLine(kind, pos.uiMapID, pos.mapX, pos.mapY, (profile and profile.label) or "Ley Line", true)
                self:Print(string.format("Saved %s at map %d (%.1f, %.1f).", kind, pos.uiMapID, pos.mapX, pos.mapY))
                if self.EventBus and self.EventBus.MarkDirty then self.EventBus:MarkDirty("leyline_add", true) end
            else
                self:Print("Could not read current player map position.")
            end
        elseif sub == "list" then
            local kind = (profile and profile.nodeKind) or "ley_line"
            local list = self.Config:GetObservedLeyLines(kind)
            self:Print(string.format("Observed %s spots: %d", kind, #list))
            for i = 1, math.min(10, #list) do
                local e = list[i]
                self:Print(string.format("  %d) map %d (%.1f, %.1f)%s", i, e.uiMapID or 0, e.x or 0, e.y or 0, e.confirmed and " [confirmed]" or ""))
            end
        else
            local enabled = self.Config:Get("autoRouteLeyLines") ~= false
            self:Print(string.format("Ley Line routing: %s | profile: %s | Usage: /cr leyline [add|list|auto|off|clear]",
                enabled and "on" or "off", profile and profile.label or "non-Skyborne"))
        end
    elseif cmd == "back" or cmd == "prev" or cmd == "unskip" then
        if arg and arg:lower() == "all" then
            if self:ClearSkippedSteps() then
                self:Print("Restored all skipped steps.")
            else
                self:Print("No skipped steps to restore.")
            end
        else
            local ok, entry = self:UnskipLastStep()
            if ok and entry then
                self:Print("Restored step:", entry.label or entry.nodeId or "step")
            else
                self:Print("No skipped steps to restore.")
            end
        end
    elseif cmd == "prof" then
        local pp = self.Solver and self.Solver.ProfessionPlanner
        if pp and pp.GetPlanSummaryLines then
            local snapshot = self.lastSnapshot or (self.Compat.CharacterAPI and self.Compat.CharacterAPI:GetCharacterSnapshot()) or {}
            for _, line in ipairs(pp:GetPlanSummaryLines(snapshot)) do
                self:Print(line)
            end
        else
            self:Print("ProfessionPlanner module unavailable.")
        end
    elseif cmd == "train" or cmd == "trainer" then
        local ctr = self.Automation and self.Automation.ClassTrainerRouting
        local sub = arg and arg:lower() or ""
        if not ctr then
            self:Print("ClassTrainerRouting module unavailable.")
        elseif sub == "done" then
            local marked = ctr:MarkTrained()
            self:Print("Marked class skills trained through level " .. tostring(marked) .. ".")
        elseif sub == "auto" then
            self.Config:Set("classTrainerRoutingMode", "auto")
            self:Print("Class trainer routing mode set to auto (when near trainer).")
            ctr:ApplyDetourFastPath("class_trainer_mode_auto")
        elseif sub == "notify" then
            self.Config:Set("classTrainerRoutingMode", "notify")
            self:Print("Class trainer routing mode set to notify (banner).")
            ctr:ApplyDetourFastPath("class_trainer_mode_notify")
        elseif ctr:IsDetourActive() then
            ctr:CancelTrainerDetour()
            self:Print("Cancelled class trainer detour; resuming quest route.")
        else
            local node = ctr:EvaluateNeed(self.lastSnapshot, self.currentPlan, nil, self.Navigation and self.Navigation.TravelOracle, { forceRoute = true })
            ctr:RequestTrainerDetour()
            if node then
                self:Print(string.format("Routing to %s (%s) for Lv %d skills; will auto-resume after closing trainer.",
                    tostring(node.trainerName), tostring(node.zoneName), node.dueLevel or 0))
            else
                self:Print("Requested class trainer route (if eligible for training).")
            end
        end
    elseif cmd == "vendor" then
        local vr = self.Automation and self.Automation.VendorRouting
        if vr and vr.IsDetourActive and vr:IsDetourActive() then
            vr:CancelVendorDetour()
            self:Print("Cancelled vendor detour; resuming quest route.")
        elseif vr and vr.RequestVendorDetour then
            vr:RequestVendorDetour()
            self:Print("Routing to nearest vendor/repair; will resume quest route after closing merchant.")
        end
    elseif cmd == "ah" then
        local vr = self.Automation and self.Automation.VendorRouting
        if not vr then
            self:Print("VendorRouting unavailable.")
        elseif arg and arg:lower() == "buy" then
            if vr.IsAHBuyDetourActive and vr:IsAHBuyDetourActive() then
                vr:CancelAHBuyDetour()
                self:Print("Cancelled AH quest-buy detour; resuming quest route.")
            elseif vr.RequestAHBuyDetour then
                local buySum = vr.ScanQuestAHBuyItems and vr:ScanQuestAHBuyItems(self.lastSnapshot, self.currentPlan)
                if not buySum or (buySum.itemCount or 0) == 0 then
                    self:Print("No buyable quest items currently needed.")
                else
                    vr:RequestAHBuyDetour()
                    local parts = {}
                    for i = 1, math.min(5, #buySum.items) do
                        local it = buySum.items[i]
                        if it.totalCopper and it.totalCopper > 0 then
                            parts[#parts + 1] = string.format("%s x%d (~%s)", it.name, it.missing, vr:FormatCopper(it.totalCopper))
                        else
                            parts[#parts + 1] = string.format("%s x%d", it.name, it.missing)
                        end
                    end
                    self:Print("Routing to AH for quest items: " .. table.concat(parts, ", "))
                end
            end
        elseif arg and arg:lower() == "go" then
            if vr.IsAHDetourActive and vr:IsAHDetourActive() then
                vr:CancelAHDetour()
                self:Print("Cancelled AH detour; resuming quest route.")
            elseif vr.RequestAHDetour then
                vr:RequestAHDetour()
                self:Print("Routing to nearest Auctioneer; will resume quest route after closing AH.")
            end
        elseif not vr:IsAuctionatorAvailable() then
            self:Print("Auctionator API not detected. Install/enable Auctionator and scan the AH to appraise bag items.")
        else
            local sum = vr:ScanBagsForAuctionItems()
            if (sum.itemCount or 0) == 0 then
                self:Print("No bag items currently exceed vendor price + AH cut.")
            else
                self:Print(string.format("Auctionator appraisal: %d items, net +%s over vendor (total net %s):",
                    sum.itemCount, vr:FormatCopper(sum.totalGainCopper), vr:FormatCopper(sum.totalNetAHCopper)))
                for i = 1, math.min(5, #sum.items) do
                    local it = sum.items[i]
                    self:Print(string.format("  %dx %s: +%s net over vendor", it.qty or 1, it.itemLink or it.name, vr:FormatCopper(it.netGain)))
                end
                self:Print("Type /cr ah go (or click Auction House banner) to route to the AH.")
            end
        end
    elseif cmd == "cost" then
        if self.Solver and self.Solver.CostModel and self.Solver.CostModel.PrintPlanBreakdown then
            self.Solver.CostModel:PrintPlanBreakdown(self.currentPlan, self.lastSnapshot, self.Navigation.TravelOracle)
        else
            self:Print("CostModel module unavailable.")
        end
    elseif cmd == "policy" then
        local pol = arg and arg:lower() or ""
        if pol == "" then
            local cur = self.Config and self.Config:Get("solverPolicy") or "neural"
            pol = (cur == "classic") and "neural" or "classic"
        end
        if pol ~= "neural" and pol ~= "classic" then
            self:Print("Usage: /cr policy [neural|classic]")
        else
            self.Config:Set("solverPolicy", pol)
            self:Print("Solver policy set to:", pol)
            if self.EventBus and self.EventBus.MarkDirty then
                self.EventBus:MarkDirty("policy_changed", true)
            end
        end
    elseif cmd == "why" then
        local ns = self.Solver and self.Solver.NeuralScorer
        if not ns or not ns.ExplainStep then
            self:Print("NeuralScorer module unavailable.")
        elseif not self.currentPlan or not self.lastSnapshot then
            self:Print("No active route plan to explain.")
        else
            local scored, err = ns:ExplainStep(self.currentPlan, self.lastSnapshot, self.Navigation and self.Navigation.TravelOracle)
            if not scored or #scored == 0 then
                self:Print(err or "No executable steps found.")
            else
                local policyName = (ns:IsEnabled() and "neural") or "classic"
                self:Print(string.format("Route Decision Breakdown (%s policy):", policyName))
                if ns.ExplainMacroClusters and self.currentPlan.clusters and #self.currentPlan.clusters > 0 then
                    local mScored = ns:ExplainMacroClusters(
                        self.currentPlan.clusters,
                        self.lastSnapshot.position,
                        self.lastSnapshot,
                        nil,
                        self.Navigation and self.Navigation.TravelOracle,
                        self.currentPlan.collapsed
                    )
                    if mScored and #mScored > 0 then
                        local topM = mScored[1]
                        local mParts = {}
                        for di = 1, math.min(2, #(topM.drivers or {})) do
                            local d = topM.drivers[di]
                            mParts[#mParts + 1] = string.format("%+.1fs %s", d.delta, d.label)
                        end
                        local mDrv = (#mParts > 0) and (" [" .. table.concat(mParts, ", ") .. "]") or ""
                        self:Print(string.format("  [Macro Cluster] #1 %s (%s %.0fs, macroRegret=%.1fs)%s",
                            tostring(topM.label), tostring(topM.travelMode), topM.travelSec or 0, topM.macroRegret or 0, mDrv))
                    end
                end
                for i = 1, math.min(4, #scored) do
                    local s = scored[i]
                    local parts = {}
                    for di = 1, math.min(3, #(s.drivers or {})) do
                        local d = s.drivers[di]
                        parts[#parts + 1] = string.format("%+.1fs %s", d.delta, d.label)
                    end
                    local drvStr = (#parts > 0) and (" [" .. table.concat(parts, ", ") .. "]") or ""
                    self:Print(string.format("  #%d %s (%s, %.0fs walk, regret=%.1fs)%s",
                        i, tostring(s.title), tostring(s.kind), s.travelSec or 0, s.score or 0, drvStr))
                end
            end
        end
    elseif cmd == "debug" then
        local nextVal = not self.Config:Get("debug")
        self.Config:Set("debug", nextVal)
        self:Print("Debug logging:", tostring(nextVal))
    elseif cmd == "perf" then
        local sub = arg and arg:lower() or ""
        if sub == "reset" then
            if self.Profiler and self.Profiler.Reset then
                self.Profiler:Reset()
            end
            self:Print("Performance log reset.")
        elseif sub == "on" then
            self.Config:Set("perfMonitor", true)
            self:Print("Performance monitor enabled.")
        elseif sub == "off" then
            self.Config:Set("perfMonitor", false)
            self:Print("Performance monitor disabled.")
        elseif sub == "live" then
            local nextVal = not self.Config:Get("perfLiveAlerts")
            self.Config:Set("perfLiveAlerts", nextVal)
            self:Print("Perf live spike alerts:", tostring(nextVal))
        elseif sub == "log" or sub == "ui" then
            if self.UI and self.UI.InfoPopups and self.UI.InfoPopups.TogglePerfLogPopup then
                self.UI.InfoPopups:TogglePerfLogPopup()
            else
                self:Print("Performance Log UI unavailable.")
            end
        elseif self.Profiler and self.Profiler.PrintSummary then
            if self.Profiler.SampleSessionHealth and (sub == "caches" or sub == "mem") then
                self.Profiler:SampleSessionHealth("manual")
            end
            self.Profiler:PrintSummary(function(...) self:Print(...) end, sub ~= "" and sub or "summary")
        else
            self:Print("Profiler module unavailable.")
        end
    elseif cmd == "ineligible" then
        self.Config:Init()
        local charMap = self.Config.GetCharIneligibleQuests and self.Config:GetCharIneligibleQuests() or {}
        local recMap = self.Config.GetRecordedIneligibleQuests and self.Config:GetRecordedIneligibleQuests() or {}
        local charIDs, recIDs = {}, {}
        for qID in pairs(charMap) do charIDs[#charIDs + 1] = qID end
        for qID in pairs(recMap) do recIDs[#recIDs + 1] = qID end
        table.sort(charIDs)
        table.sort(recIDs)
        self:Print(string.format("Ineligible quests: activeCharSuppressed=%d, totalRecordedTelemetry=%d", #charIDs, #recIDs))
        for i = 1, math.min(12, #recIDs) do
            local qID = recIDs[i]
            local r = recMap[qID]
            local charMark = charMap[qID] and "[active]" or "[cleared]"
            local unlockStr = (r.inferredUnlock and r.inferredUnlock.afterQuestID)
                and (" | unlockedAfter=" .. tostring(r.inferredUnlock.afterQuestID))
                or ""
            self:Print(string.format("  %s Q[%d] %s | npc=%s | reason=%s | x%d%s",
                charMark, qID, tostring(r.name or "?"), tostring(r.npcID or "?"),
                tostring(r.reason or "?"), r.missingCount or 1, unlockStr))
        end
        if #recIDs > 12 then
            self:Print(string.format("  ... and %d more (use /cr reset_ineligible to clear per-character suppressions)", #recIDs - 12))
        end
    elseif cmd == "reset_ineligible" then
        self.Config:Init()
        local cleared = self.Config.ResetIneligibleQuests and self.Config:ResetIneligibleQuests() or {}
        if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
            local okC, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
            if okC and type(qc) == "table" and type(qc.UnsuppressRuntimeQuest) == "function" then
                for _, qID in ipairs(cleared) do
                    pcall(qc.UnsuppressRuntimeQuest, qID)
                end
            end
        end
        if self.EventBus and self.EventBus.MarkDirty then
            self.EventBus:MarkDirty("reset_ineligible", true)
        end
        self:Print(string.format("Cleared %d per-character ineligible quest suppressions.", #cleared))
    elseif cmd == "unavailable" or cmd == "suppress" then
        self.Config:Init()
        local targetQID = arg and tonumber(arg) or nil
        if not targetQID then
            local first = self.currentPlan and self.currentPlan.orderedNodes and self.currentPlan.orderedNodes[1]
            if first and first.kind == "pickup" and first.questID then
                targetQID = first.questID
            end
        end
        if targetQID and self.EventBus and self.EventBus.SuppressUnavailableQuest then
            self.EventBus:SuppressUnavailableQuest(targetQID, "manual_unavailable")
        else
            self:Print("Usage: /cr unavailable [questID] (or have a quest pickup as your active step).")
        end
    else
        local mode = self.Config and self.Config:Get("mode") or "auto"
        local isMax = self.Config and self.Config.IsMaxLevel and self.Config:IsMaxLevel(self.lastSnapshot) or false
        local preset = (self.Config and self.Config.GetEffectiveAutoPreset and self.Config:GetEffectiveAutoPreset(self.lastSnapshot))
            or (self.Config and self.Config:Get("autoPreset")) or (isMax and "gold" or "leveling")
        local subMode = self.Config and self.Config:Get("targetSubMode") or "recommended"
        local flavor = self.Compat.Flavor and self.Compat.Flavor:GetProfile() or "unknown"
        local logCap = self.Compat.QuestAPI and self.Compat.QuestAPI:GetMaxQuestLogCap() or "?"
        local planCount = self.currentPlan and self.currentPlan.orderedNodes and #self.currentPlan.orderedNodes or 0
        self:Print(string.format(
            "v%s | flavor=%s | mode=%s (%s / %s) | logCap=%s | planSteps=%d",
            self.version, flavor, mode, preset, subMode, tostring(logCap), planCount
        ))
        local presetHelp = isMax and "gold|dungeons|completionist|reputation|turnins" or "leveling|gold|dungeons|completionist|reputation|turnins"
        self:Print("Commands: /cr routes | mode <auto|target|dungeon_prep> | preset <" .. presetHelp .. "> | turnins | dungeon <name|id> | dungeons | submode <focused|recommended> | target <questID> | skip | skipped | back | unskip all | leyline [add|list|auto|off|clear] | ui | clear | solve | prof | train [done|auto|notify] | vendor | ah [go] | policy [neural|classic] | why | ineligible | unavailable [questID] | reset_ineligible | cost | debug | perf [summary|full|caches|mem|spikes|counters|live|reset|on|off]")
    end
end

if _G.SlashCmdList then
    _G.SLASH_CHRONOROUTE1 = "/cr"
    _G.SLASH_CHRONOROUTE2 = "/chronoroute"
    _G.SlashCmdList["CHRONOROUTE"] = function(msg)
        CR:HandleSlashCommand(msg)
    end
end
