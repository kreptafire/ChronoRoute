-- Reactive event bus that incrementally re-collapses, re-solves, and updates Navigation & UI outputs.
local _, CR = ...
CR = CR or _G.ChronoRoute

local EventBus = CR.EventBus
local NotifyCalculatingProgress
local FlushPostBootRefreshIfNeeded

local BackgroundScheduler = {
    frameSeq = 0,
    usedFrameSeq = -1,
    lastFrameMs = 16.6,
    emaFrameMs = 16.6,
    _onUpdateActive = false,
    _stableFrames = 0,
    _skipStreak = {},
    _lastRunAt = {},
    HEAVY_FRAME_MS = 42.0,
    HEAVY_EMA_MS = 45.0,
    REL_SPIKE_RATIO = 1.65,
    REL_SPIKE_MIN_MS = 14.0,
    MAX_CONSECUTIVE_SKIPS = 2,
    NORMAL_MIN_INTERVAL = 0.012,
    HEADROOM_MIN_INTERVAL = 0.006,
    COMBAT_MIN_INTERVAL = 0.090,
    HEADROOM_STABLE_FRAMES = 6,
    HEADROOM_VSYNC_FRAMES = 10,
    BUDGET_CAPS = {
        solver = 2.4,
        solver_boot = 3.2,
        terrain = 1.6,
        terrain_branch = 0.9,
    },
    HEADROOM_BUDGET_CAPS = {
        solver = 3.4,
        solver_boot = 4.0,
        terrain = 2.2,
        terrain_branch = 1.2,
    },
    COMBAT_BUDGET_CAPS = {
        solver = 0.25,
        solver_boot = 0.4,
        terrain = 0.25,
        terrain_branch = 0.15,
    },
}
CR.BackgroundScheduler = BackgroundScheduler

function BackgroundScheduler:Reset()
    self.frameSeq = 0
    self.usedFrameSeq = -1
    self.lastFrameMs = 16.6
    self.emaFrameMs = 16.6
    self._onUpdateActive = false
    self._stableFrames = 0
    self._skipStreak = {}
    self._lastRunAt = {}
end

function BackgroundScheduler:OnFrame(dt)
    self._onUpdateActive = true
    self.frameSeq = self.frameSeq + 1
    local ms = math.max(1, math.min(250, (tonumber(dt) or 0.0166) * 1000))
    self.lastFrameMs = ms
    self.emaFrameMs = self.emaFrameMs * 0.85 + ms * 0.15
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    if inCombat or self:IsFrameSpiking() or ms > 18.0 then
        self._stableFrames = 0
    else
        self._stableFrames = math.min(60, (self._stableFrames or 0) + 1)
    end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if now > 0 and (now - (self._lastHealthSampleAt or 0)) >= 60.0 then
        self._lastHealthSampleAt = now
        if CR.Profiler and CR.Profiler.SampleSessionHealth then
            CR.Profiler:SampleSessionHealth("periodic")
        end
    end
    if now > 0 and (now - (self._lastTimerCheckAt or 0)) >= 10.0 then
        self._lastTimerCheckAt = now
        if CR.EventBus and CR.EventBus.CheckTimedQuestUrgency then
            CR.EventBus:CheckTimedQuestUrgency()
        end
    end
end

function BackgroundScheduler:IsFrameSpiking()
    return (self.lastFrameMs > self.HEAVY_FRAME_MS)
        or (self.emaFrameMs > self.HEAVY_EMA_MS)
        or (self.lastFrameMs > math.max(self.REL_SPIKE_MIN_MS or 9.5, (self.emaFrameMs or 16.6) * (self.REL_SPIKE_RATIO or 1.35)))
end

function BackgroundScheduler:GetHeadroomFactor()
    if not self._onUpdateActive then return 0 end
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then return 0 end
    if self:IsFrameSpiking() then return 0 end
    if (self._stableFrames or 0) < (self.HEADROOM_STABLE_FRAMES or 6) then return 0 end
    if self.emaFrameMs <= 14.0 and self.lastFrameMs <= 15.0 then
        return math.max(0.25, math.min(1.0, (14.5 - self.emaFrameMs) / 6.5))
    end
    if self.emaFrameMs <= 17.2 and self.lastFrameMs <= 17.8
        and (self._stableFrames or 0) >= (self.HEADROOM_VSYNC_FRAMES or 10)
    then
        return 0.35
    end
    return 0
end

function BackgroundScheduler:GetAdaptiveCap(kind, inCombat)
    kind = kind or "solver"
    if inCombat == nil then
        inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    end
    if inCombat then
        return self.COMBAT_BUDGET_CAPS[kind] or 0.25
    end
    local baseCap = self.BUDGET_CAPS[kind] or 0.60
    local hf = self:GetHeadroomFactor()
    if hf <= 0 then
        return baseCap
    end
    local hiCap = (self.HEADROOM_BUDGET_CAPS and self.HEADROOM_BUDGET_CAPS[kind]) or baseCap
    local effCap = baseCap + (hiCap - baseCap) * hf
    if self.emaFrameMs < 11.0 then
        effCap = math.min(effCap, math.max(baseCap, self.emaFrameMs * 0.45))
    elseif self.emaFrameMs <= 14.0 then
        effCap = math.min(effCap, math.max(baseCap, 13.5 - self.emaFrameMs))
    end
    return effCap
end

function BackgroundScheduler:GetAdaptiveBudgetMs(kind, baseRequestedMs)
    kind = kind or "solver"
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    local effCap = self:GetAdaptiveCap(kind, inCombat)
    local baseCap = (inCombat and self.COMBAT_BUDGET_CAPS[kind] or self.BUDGET_CAPS[kind]) or 0.60
    if not inCombat and effCap > baseCap and type(baseRequestedMs) == "number" and baseRequestedMs > 0 then
        return math.min(effCap, baseRequestedMs * (effCap / math.max(0.1, baseCap)))
    end
    return (type(baseRequestedMs) == "number" and baseRequestedMs > 0)
        and math.min(baseRequestedMs, effCap)
        or effCap
end

function BackgroundScheduler:GetNextDelay()
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    if inCombat then
        return self.COMBAT_MIN_INTERVAL
    end
    if self._onUpdateActive and self:IsFrameSpiking() then
        return 0.025
    end
    if self._onUpdateActive and self:GetHeadroomFactor() >= 0.25 and self.emaFrameMs <= 13.5 then
        return self.HEADROOM_MIN_INTERVAL
    end
    return self.NORMAL_MIN_INTERVAL
end

function BackgroundScheduler:GetBudgetMs(kind, requestedBudgetMs)
    kind = kind or "solver"
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    local cap = self:GetAdaptiveCap(kind, inCombat)
    local effBudget = (type(requestedBudgetMs) == "number" and requestedBudgetMs > 0)
        and math.min(requestedBudgetMs, cap)
        or cap
    if self._onUpdateActive and self:IsFrameSpiking() then
        effBudget = math.min(effBudget, 0.25)
    end
    return effBudget
end

function BackgroundScheduler:AcquireSlice(kind, requestedBudgetMs, nowOverride)
    kind = kind or "solver"
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    local cap = self:GetAdaptiveCap(kind, inCombat)
    local effBudget = (type(requestedBudgetMs) == "number" and requestedBudgetMs > 0)
        and math.min(requestedBudgetMs, cap)
        or cap

    if not self._onUpdateActive then
        return true, effBudget
    end
    if self.usedFrameSeq == self.frameSeq then
        return false, 0
    end
    if self:IsFrameSpiking() then
        local sk = (self._skipStreak[kind] or 0) + 1
        if sk <= self.MAX_CONSECUTIVE_SKIPS then
            self._skipStreak[kind] = sk
            return false, 0
        end
        effBudget = math.min(effBudget, (kind == "solver_boot" and not inCombat) and 1.0 or 0.25)
    end
    local now = nowOverride or (_G.GetTime and _G.GetTime()) or 0
    local minGap
    if kind == "solver_boot" and not inCombat then
        minGap = 0
    elseif inCombat then
        minGap = self.COMBAT_MIN_INTERVAL
    elseif self:GetHeadroomFactor() >= 0.25 and self.emaFrameMs <= 13.5 then
        minGap = self.HEADROOM_MIN_INTERVAL
    else
        minGap = self.NORMAL_MIN_INTERVAL
    end
    local lastAt = self._lastRunAt[kind] or -10
    if minGap > 0 and now > 0 and (now - lastAt) < minGap then
        return false, 0
    end

    self._skipStreak[kind] = 0
    self.usedFrameSeq = self.frameSeq
    self._lastRunAt[kind] = now
    return true, effBudget
end

local FORCE_REPLAN_REASONS = {
    TIMED_QUEST_URGENT = true,
    slash_mode = true,
    slash_preset = true,
    slash_submode = true,
    slash_dungeon = true,
    slash_target = true,
    slash_clear = true,
    manual_target = true,
    manual_yellow_priority = true,
    class_quest_mode_focus = true,
    prof_popup_focus = true,
    unpin_target = true,
    unpin_supertrack = true,
    clear_auto_priority = true,
    return_to_auto = true,
    route_picker_select = true,
    skip_step = true,
    unskip_step = true,
    clear_skips = true,
    dungeon_banner = true,
    verified_ineligible = true,
    reset_ineligible = true,
}

local USER_INITIATED_REASONS = {
    skip_step = true,
    route_picker_dungeon = true,
    dungeon_banner_click = true,
    manual_dungeon_target = true,
    vendor_banner_click = true,
    ah_banner_click = true,
    class_trainer_detour = true,
}

local function IsForceReplanReason(reason)
    if type(reason) ~= "string" then return false end
    if FORCE_REPLAN_REASONS[reason] then return true end
    return reason:sub(1, 3) == "ui_"
end

local function IsUserInitiatedReason(reason)
    return IsForceReplanReason(reason) or (type(reason) == "string" and USER_INITIATED_REASONS[reason] == true)
end

local COMBAT_IMMEDIATE_REASONS = {
    PLAYER_DEAD = true,
    PLAYER_ALIVE = true,
    PLAYER_ALIVE_SETTLED = true,
    PLAYER_UNGHOST = true,
    CORPSE_IN_RANGE = true,
    CORPSE_OUT_OF_RANGE = true,
}

local function IsCombatImmediateReason(reason)
    return IsUserInitiatedReason(reason) or (type(reason) == "string" and COMBAT_IMMEDIATE_REASONS[reason] == true)
end

EventBus.EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "PLAYER_LOGOUT",
    "QUEST_LOG_UPDATE",
    "QUEST_WATCH_UPDATE",
    "UNIT_QUEST_LOG_CHANGED",
    "QUEST_ACCEPTED",
    "QUEST_TURNED_IN",
    "QUEST_REMOVED",
    "PLAYER_LEVEL_UP",
    "GROUP_ROSTER_UPDATE",
    "UPDATE_FACTION",
    "BAG_UPDATE_DELAYED",
    "UPDATE_INVENTORY_DURABILITY",
    "MERCHANT_SHOW",
    "MERCHANT_CLOSED",
    "AUCTION_HOUSE_SHOW",
    "AUCTION_HOUSE_CLOSED",
    "TRAINER_SHOW",
    "TRAINER_UPDATE",
    "TRAINER_CLOSED",
    "ZONE_CHANGED_NEW_AREA",
    "HEARTHSTONE_BOUND",
    "SKILL_LINES_CHANGED",
    "CHAT_MSG_SKILL",
    "TRADE_SKILL_UPDATE",
    "LEARNED_SPELL_IN_TAB",
    "TAXIMAP_OPENED",
    "TAXIMAP_CLOSED",
    "PLAYER_REGEN_ENABLED",
    "PLAYER_DEAD",
    "PLAYER_ALIVE",
    "PLAYER_UNGHOST",
    "CORPSE_IN_RANGE",
    "CORPSE_OUT_OF_RANGE",
    "UNIT_AURA",
    "BAG_UPDATE_COOLDOWN",
    "SPELL_UPDATE_COOLDOWN",
    "PLAYER_CONTROL_GAINED",
    "PLAYER_CONTROL_LOST",
    "ADDON_LOADED",
    "EDIT_MODE_LAYOUTS_UPDATED",
    "SUPER_TRACKING_CHANGED",
    "GOSSIP_SHOW",
    "QUEST_GREETING",
    "QUEST_DETAIL",
    "QUEST_PROGRESS",
    "QUEST_COMPLETE",
    "BANKFRAME_OPENED",
    "BANKFRAME_CLOSED",
    "MAIL_SHOW",
    "MAIL_CLOSED",
    "UI_ERROR_MESSAGE",
    "QUEST_POI_UPDATE",
    "WAYPOINT_UPDATE",
    "VIGNETTES_UPDATED",
    "VIGNETTE_MINIMAP_UPDATED",
    "UNIT_SPELLCAST_SUCCEEDED",
    "ENCOUNTER_END",
    "BOSS_KILL",
    "UPDATE_INSTANCE_INFO",
    "CHAT_MSG_SYSTEM",
    "LOOT_OPENED",
    "PLAYER_TARGET_CHANGED",
    "AREA_POIS_UPDATED",
}

local ApplyQuestieRuntimeUnsuppress

local function NodeLocationsOnlyNativeOrEmpty(node)
    local locs = node and node.locations
    if type(locs) ~= "table" or #locs == 0 then
        return true
    end
    for _, l in ipairs(locs) do
        if not (type(l) == "table" and l.isNativePOI == true) then
            return false
        end
    end
    return true
end

local function ComputeNativePOISig(qID, mapID)
    if type(qID) ~= "number" or qID <= 0 then
        return "", nil
    end
    local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    if not guid or type(guid.QueryNativeQuestPOI) ~= "function" then
        return "", nil
    end
    local pts = guid:QueryNativeQuestPOI(qID, mapID)
    local pt = pts and pts[1]
    if not pt then
        return "", nil
    end
    local mx = pt.mapX or pt.x or 0
    local my = pt.mapY or pt.y or 0
    local m = pt.uiMapID or mapID or 0
    return string.format("%d:%.1f:%.1f", m, mx, my), pt
end

local CONTINENT_OR_WORLD_MAPS = {
    [946] = true,  -- Cosmic / World
    [947] = true,  -- Azeroth
    [1414] = true, -- Kalimdor
    [1415] = true, -- Eastern Kingdoms
}

local function PrimaryLoc(node, plan, snapshot)
    if node and node.kind == "objective" and node.questID and NodeLocationsOnlyNativeOrEmpty(node) then
        local existingMap = node.locations and node.locations[1] and node.locations[1].uiMapID
        local targetMap = existingMap or (snapshot and snapshot.position and snapshot.position.uiMapID)
        local _, livePt = ComputeNativePOISig(node.questID, targetMap)
        if livePt then
            return livePt
        end
    elseif node and node.kind == "turnin" and node.questID then
        local activeInfo = snapshot and snapshot.activeQuests and snapshot.activeQuests[node.questID]
        if activeInfo and activeInfo.isComplete == true then
            local existingLoc = node.locations and node.locations[1]
            if not (existingLoc and existingLoc.isDungeonEntrance == true) then
                local existingMap = existingLoc and existingLoc.uiMapID
                local _, livePt = nil, nil
                if existingMap and not CONTINENT_OR_WORLD_MAPS[existingMap] then
                    _, livePt = ComputeNativePOISig(node.questID, existingMap)
                end
                if not livePt then
                    _, livePt = ComputeNativePOISig(node.questID, nil)
                end
                if not livePt then
                    local targetMap = existingMap or (snapshot and snapshot.position and snapshot.position.uiMapID)
                    _, livePt = ComputeNativePOISig(node.questID, targetMap)
                end
                if livePt then
                    if existingLoc and livePt.uiMapID and CONTINENT_OR_WORLD_MAPS[livePt.uiMapID] then
                        livePt = nil
                    elseif not existingLoc then
                        if livePt.uiMapID and CONTINENT_OR_WORLD_MAPS[livePt.uiMapID] then
                            local net = CR.Navigation and CR.Navigation.TravelNetwork
                            local wLive = net and net.ToWorldPos and net:ToWorldPos(livePt) or livePt
                            if wLive and type(wLive.x) == "number" and type(wLive.y) == "number" then
                                local inferredMap = nil
                                if net and net.InferZoneForWorldPos then
                                    inferredMap = net:InferZoneForWorldPos(wLive.instanceID or 1, wLive.x, wLive.y, 450)
                                end
                                if not inferredMap and CR.Navigation and CR.Navigation.GeodesicGraph
                                    and CR.Navigation.GeodesicGraph.InferZoneForWorldPos
                                then
                                    inferredMap = CR.Navigation.GeodesicGraph:InferZoneForWorldPos(wLive.instanceID or 1, wLive.x, wLive.y, 450)
                                end
                                if inferredMap then
                                    livePt.uiMapID = inferredMap
                                end
                            end
                        end
                        return livePt
                    end
                end
                if livePt and existingLoc then
                    local d
                    if livePt.uiMapID and existingLoc.uiMapID and livePt.uiMapID ~= existingLoc.uiMapID then
                        local net = CR.Navigation and CR.Navigation.TravelNetwork
                        d = (net and net.PlanarDistance and net:PlanarDistance(existingLoc, livePt)) or math.huge
                    elseif livePt.uiMapID and existingLoc.uiMapID and livePt.uiMapID == existingLoc.uiMapID then
                        local ex = existingLoc.mapX or ((existingLoc.coordSpace == "map" or ((existingLoc.x or 999) <= 100 and (existingLoc.y or 999) <= 100)) and existingLoc.x)
                        local ey = existingLoc.mapY or ((existingLoc.coordSpace == "map" or ((existingLoc.x or 999) <= 100 and (existingLoc.y or 999) <= 100)) and existingLoc.y)
                        local lx = livePt.mapX or ((livePt.coordSpace == "map" or ((livePt.x or 999) <= 100 and (livePt.y or 999) <= 100)) and livePt.x)
                        local ly = livePt.mapY or ((livePt.coordSpace == "map" or ((livePt.x or 999) <= 100 and (livePt.y or 999) <= 100)) and livePt.y)
                        if ex and ey and lx and ly then
                            d = math.sqrt((ex - lx) ^ 2 + (ey - ly) ^ 2) * 40
                        end
                    end
                    if d == nil then
                        local net = CR.Navigation and CR.Navigation.TravelNetwork
                        d = (net and net.PlanarDistance and net:PlanarDistance(existingLoc, livePt)) or 0
                    end
                    local threshold = ((livePt.uiMapID or 0) >= 2000 or (existingLoc.uiMapID or 0) >= 2000) and 40 or 60
                    if d > threshold then
                        return livePt
                    end
                end
            end
        end
    end
    if node and node.kind == "pickup" and plan and plan.graph and plan.graph.quests and node.questID then
        local rec = plan.graph.quests[node.questID]
        if rec and rec.starterItemID then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local haveItem = (lc and lc.GetBagItemCount and lc:GetBagItemCount(rec.starterItemID, snapshot) >= 1) or false
            if haveItem and snapshot and snapshot.position then
                return snapshot.position
            end
        end
    end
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

EventBus.RECENT_PROGRESS_WINDOW_SEC = 90
EventBus.RECENT_PROGRESS_RADIUS_YARDS = 300
EventBus._recentActiveProgress = {}

local function ComputeOverlapGroupSignature(plan, snapshot, areaRes)
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first or first.kind ~= "objective" or not first.questID then
        return ""
    end
    local td = CR.UI and CR.UI.TrackerDock
    if td and td.CollectOverlappingAreaQuests then
        local grouped = td:CollectOverlappingAreaQuests(plan, snapshot, areaRes)
        if grouped and type(grouped.quests) == "table" and #grouped.quests >= 2 then
            local ids = {}
            for _, g in ipairs(grouped.quests) do
                if g and g.questID then
                    ids[#ids + 1] = g.questID
                end
            end
            table.sort(ids)
            return table.concat(ids, ",")
        end
    end
    return tostring(first.questID)
end

function EventBus:RecordRecentQuestProgress(questID, pos)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if CR.Config and CR.Config.IsQuestOrNodeSkipped and CR.Config:IsQuestOrNodeSkipped(questID, nil) then
        return false
    end
    self._recentActiveProgress = self._recentActiveProgress or {}
    local now = (_G.GetTime and _G.GetTime()) or 0
    local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
    local isPrimary = (first ~= nil and first.questID == questID)
    local prevRec = self._recentActiveProgress[questID]
    local alreadyRecent = (prevRec ~= nil) and (now <= 0 or (now - (prevRec.at or 0)) <= 15.0)
    local invalidatedOverlap = false
    if not isPrimary and not alreadyRecent then
        if CR.UI and CR.UI.TrackerDock then
            CR.UI.TrackerDock._overlapCache = nil
        end
        invalidatedOverlap = true
    end
    local posCopy = nil
    if type(pos) == "table" then
        posCopy = {
            uiMapID = pos.uiMapID,
            instanceID = pos.instanceID or 1,
            x = pos.x,
            y = pos.y,
            mapX = pos.mapX,
            mapY = pos.mapY,
            coordSpace = pos.coordSpace,
        }
    end
    self._recentActiveProgress[questID] = { at = now, pos = posCopy }
    return invalidatedOverlap
end

function EventBus:IsQuestRecentlyProgressedNear(questID, pos)
    local rec = self._recentActiveProgress and self._recentActiveProgress[questID]
    if not rec then return false end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if now > 0 and (rec.at or 0) > 0 and (now - rec.at) > (self.RECENT_PROGRESS_WINDOW_SEC or 90) then
        return false
    end
    if not pos or not rec.pos then
        return true
    end
    local maxDist = self.RECENT_PROGRESS_RADIUS_YARDS or 300
    if rec.pos.uiMapID and pos.uiMapID and rec.pos.uiMapID == pos.uiMapID then
        local ax = rec.pos.mapX or (rec.pos.coordSpace == "map" and rec.pos.x)
        local ay = rec.pos.mapY or (rec.pos.coordSpace == "map" and rec.pos.y)
        local bx = pos.mapX or (pos.coordSpace == "map" and pos.x)
        local by = pos.mapY or (pos.coordSpace == "map" and pos.y)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * 40 <= maxDist
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        return net:PlanarDistance(rec.pos, pos) <= maxDist
    end
    return true
end

local function MinPosToNodeLocations(pos, node)
    if not pos or not node or type(node.locations) ~= "table" then return math.huge end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local best = math.huge
    for _, loc in ipairs(node.locations) do
        if loc then
            local d
            if pos.uiMapID and loc.uiMapID and pos.uiMapID == loc.uiMapID then
                local ax = pos.mapX or (pos.coordSpace == "map" and pos.x)
                local ay = pos.mapY or (pos.coordSpace == "map" and pos.y)
                local bx = loc.mapX or (loc.coordSpace == "map" and loc.x)
                local by = loc.mapY or (loc.coordSpace == "map" and loc.y)
                if ax and ay and bx and by then
                    d = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * 40
                end
            end
            if not d and net and net.PlanarDistance then
                d = net:PlanarDistance(pos, loc)
            end
            if type(d) == "number" and d < best then
                best = d
            end
        end
    end
    return best
end

local function NodesCloseEnough(nodeA, nodeB, maxDist)
    if not nodeA or type(nodeA.locations) ~= "table" then return false end
    for _, loc in ipairs(nodeA.locations) do
        if MinPosToNodeLocations(loc, nodeB) <= maxDist then
            return true
        end
    end
    return false
end

local function TurninUnlocksSynergisticPickup(turninNode, enteredNode, graph, snapshot)
    if not turninNode or not enteredNode or not graph or not turninNode.questID then
        return false
    end
    local rs = CR.Solver and CR.Solver.RouteSolver
    if not rs or not rs.ComputePickupObjectiveOverlap then
        return false
    end
    local turninLoc = turninNode.locations and turninNode.locations[1]
    if rs.GetImmediateTurninUnlocks then
        local unlocks = rs:GetImmediateTurninUnlocks(turninNode.questID, turninLoc, graph, nil, snapshot, nil)
        for _, u in ipairs(unlocks or {}) do
            if u and u.rec then
                if rs:ComputePickupObjectiveOverlap(u.rec, enteredNode, graph) ~= nil then
                    return true
                end
                if type(u.rec.objectives) ~= "table" or #u.rec.objectives == 0 then
                    local uFin = u.rec.finishers and u.rec.finishers[1]
                    if uFin and enteredNode.locations and MinPosToNodeLocations(uFin, enteredNode) <= (rs.SYNERGY_OVERLAP_YARDS or 260) then
                        return true
                    end
                end
            end
        end
        return false
    end
    local unlocks = graph.unlocks and graph.unlocks[turninNode.questID]
    if type(unlocks) ~= "table" or #unlocks == 0 then
        return false
    end
    local act = snapshot and snapshot.activeQuests
    local comp = snapshot and snapshot.completedQuests
    for _, childQID in ipairs(unlocks) do
        if not (act and act[childQID]) and not (comp and comp[childQID]) then
            local childRec = graph.quests and graph.quests[childQID]
            local childPick = graph.nodes and graph.nodes["pickup:" .. tostring(childQID)]
            if childRec and rs:ComputePickupObjectiveOverlap(childRec, enteredNode, graph) ~= nil then
                if not childPick or NodesCloseEnough(turninNode, childPick, 120) then
                    return true
                end
            end
        end
    end
    return false
end

local function IsGhostLocked(plan, snap)
    local dr = CR.Automation and CR.Automation.DeathRouting
    if dr and dr.IsGhostRecoveryLocked and dr:IsGhostRecoveryLocked(plan, snap) then
        return true
    end
    local head = plan and plan.orderedNodes and plan.orderedNodes[1]
    if head and (head.kind == "dead_release" or head.kind == "corpse_run" or head.kind == "spirit_healer") then
        return true
    end
    return false
end

function EventBus:TrySwitchToEnteredQuestArea(plan, snap, areaRes)
    if not plan or not snap or not snap.position or snap.onTaxi or self:IsInTransit() then
        return false
    end
    if IsGhostLocked(plan, snap) then
        return false
    end
    if plan.preset == "turnins" or plan.mode == "dungeon_prep" then
        return false
    end
    local first = plan.orderedNodes and plan.orderedNodes[1]
    if not first or (first.kind ~= "objective" and first.kind ~= "pickup" and first.kind ~= "turnin") then
        return false
    end
    local pinnedID = (CR.Config and CR.Config.GetEffectivePinnedQuestID and CR.Config:GetEffectivePinnedQuestID(snap))
        or (CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID)
    if pinnedID and first.questID == pinnedID then
        return false
    end
    local now = (_G.GetTime and _G.GetTime()) or nil
    if now and self._lastAreaSwitchAt and (now - self._lastAreaSwitchAt) < 4.0 then
        return false
    end

    local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    if not guid or not guid.FindActiveQuestAtPosition or not guid.MinDistanceToQuestSpawns then
        return false
    end

    if first.kind == "objective" then
        if areaRes and (areaRes.mode == "in_area" or areaRes.suppress == true) then
            return false
        end
        local firstDist = first.questID
            and guid:MinDistanceToQuestSpawns(snap.position, first.questID, { first }, plan.graph, snap.position.uiMapID, snap)
            or math.huge
        if firstDist <= (guid.ENTERED_AREA_RADIUS or 115) then
            return false
        end
    elseif first.kind == "pickup" then
        if MinPosToNodeLocations(snap.position, first) <= 160 then
            return false
        end
    elseif first.kind == "turnin" then
        if MinPosToNodeLocations(snap.position, first) <= 120 then
            return false
        end
    end

    local entered = guid:FindActiveQuestAtPosition(snap.position, plan, snap, first.questID)
    if not entered or not entered.node then
        return false
    end

    if first.kind == "pickup" and first.questID and plan.graph and plan.graph.quests then
        local firstRec = plan.graph.quests[first.questID]
        local rs = CR.Solver and CR.Solver.RouteSolver
        if firstRec and rs and rs.ComputePickupObjectiveOverlap then
            if rs:ComputePickupObjectiveOverlap(firstRec, entered.node, plan.graph) ~= nil then
                return false
            end
        end
    elseif first.kind == "turnin" then
        if TurninUnlocksSynergisticPickup(first, entered.node, plan.graph, snap) then
            return false
        end
    end

    if entered.planIndex and entered.planIndex >= 2 and plan.orderedNodes[entered.planIndex] == entered.node then
        table.remove(plan.orderedNodes, entered.planIndex)
        table.insert(plan.orderedNodes, 1, entered.node)
    else
        table.insert(plan.orderedNodes, 1, entered.node)
    end

    plan.proximityPromoted = true
    self._lastAreasKey = nil
    self._lastAreasResult = nil
    self._lastOverlayAreaKey = nil
    self._lastOverlayAreaResult = nil
    guid._lastTargetKey = nil
    guid._lastQuestID = nil
    if now then
        self._lastAreaSwitchAt = now
    end
    self:DispatchPlan(plan, snap, { reason = "entered_quest_area" })
    return true
end

function EventBus:ApplyAreaSuppressFlip(plan, snap, areaRes, nextSuppress)
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local ml = CR.Navigation and CR.Navigation.MapLines
    local arr = CR.Navigation and CR.Navigation.Arrow
    local td = CR.UI and CR.UI.TrackerDock
    if not plan or not snap or not first or not ml or not arr or not arr.target then
        return false
    end
    if ml.isTravelPhase == true or self._lastSteerKey == nil then
        return false
    end
    if nextSuppress == false and (type(ml.rawPoints) ~= "table" or #ml.rawPoints < 2 or not arr.target.pos) then
        return false
    end
    CR.lastAreaRes = areaRes
    ml.suppressed = (nextSuppress == true)
    ml._lastAreaSuppressed = (nextSuppress == true)
    ml._lastAreaEvalRev = (ml._revision or 0)
    ml._lastRefreshKey = nil
    if snap.position then
        ml._lastAreaEvalX = snap.position.x
        ml._lastAreaEvalY = snap.position.y
    end
    if ml.RequestRefresh then
        ml:RequestRefresh()
    end
    arr.target.suppressed = (nextSuppress == true)
    arr._lastAreaSuppressed = (nextSuppress == true)
    if arr.UpdateLabels and td and td.BuildArrowObjectiveText and first.kind == "objective" then
        local passNearby, passMedium = nil, nil
        if CR._lastPickupScanPlan == plan and CR._lastPickupScanFirstId == first.id then
            passNearby = CR.lastNearbyPickups or false
            passMedium = CR.lastMediumTermPickup or false
        end
        local aTitle, aSub, aInArea = td:BuildArrowObjectiveText(first, plan, snap, areaRes, passNearby, passMedium)
        if aTitle then
            arr:UpdateLabels(aTitle, aSub, aInArea)
        end
    end
    if td and td.RefreshObjectiveDetailsOnly then
        td:RefreshObjectiveDetailsOnly(plan, snap)
    end
    if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.UpdateActiveHighlights then
        CR.Automation.RouteQuestTracker:UpdateActiveHighlights(plan, snap)
    end
    if nextSuppress == false and snap.position and CR.Navigation and CR.Navigation.TerrainPathfinder
        and CR.Navigation.TerrainPathfinder.CheckOffPath and _G.C_Timer and type(_G.C_Timer.After) == "function"
    then
        local posRef = snap.position
        local snapRef = snap
        local keyRef = self._lastSteerKey
        _G.C_Timer.After(0, function()
            if EventBus._lastSteerKey == keyRef and CR.Navigation and CR.Navigation.TerrainPathfinder
                and CR.Navigation.TerrainPathfinder.CheckOffPath
            then
                CR.Navigation.TerrainPathfinder:CheckOffPath(posRef, snapRef)
            end
        end)
    end
    if CR.Profiler and CR.Profiler.IncCounter then
        CR.Profiler:IncCounter("eventbus.areaSuppressFlipFast")
    end
    return true
end

function EventBus:ShouldHideDungeonNavigation(snapshot)
    local inDungeon = false
    local instID = nil
    if type(snapshot) == "table" and type(snapshot.inDungeonInstance) == "boolean" then
        inDungeon = snapshot.inDungeonInstance
        if inDungeon and type(snapshot.instanceID) == "number" and snapshot.instanceID > 0 then
            instID = snapshot.instanceID
        end
    elseif type(_G.IsInInstance) == "function" then
        local okI, inInst, instType = pcall(_G.IsInInstance)
        if okI and inInst == true and (instType == "party" or instType == "raid") then
            inDungeon = true
        end
    end
    if not inDungeon then
        return false
    end
    if not instID and type(_G.GetInstanceInfo) == "function" then
        local okN, _, _, _, _, _, _, _, id = pcall(_G.GetInstanceInfo)
        if okN and type(id) == "number" and id > 0 then
            instID = id
        end
    end
    if not instID and type(snapshot) == "table" and type(snapshot.position) == "table" then
        local pInst = snapshot.position.instanceID
        if type(pInst) == "number" and pInst > 0 and pInst ~= 1 then
            instID = pInst
        end
    end
    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    if type(instID) == "number" and tp and type(tp.IsAvailable) == "function" and tp:IsAvailable(instID) == true then
        return false
    end
    return true
end

function EventBus:SyncLiveAreaOverlap(pos, opts)
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("EventBus:SyncLiveAreaOverlap")
    local function finishSync(ret)
        if prof and t0 then
            prof:End("EventBus:SyncLiveAreaOverlap", t0, m0)
        end
        return ret
    end
    local plan = CR.currentPlan
    local snap = CR.lastSnapshot
    if self:ShouldHideDungeonNavigation(snap) then
        return finishSync(false)
    end
    local inTravel = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.isTravelPhase
    if pos and not inTravel and CR.Config and CR.Config.RevalidatePendingNearPosition and not self:IsInTransit(pos, snap) then
        local shouldReval = (self._lastRevalidatePlan ~= plan) or (not self._lastRevalidatePos)
        if not shouldReval then
            local prevP = self._lastRevalidatePos
            if prevP.uiMapID ~= pos.uiMapID or prevP.coordSpace ~= pos.coordSpace then
                shouldReval = true
            else
                local dx = (pos.x or 0) - (prevP.x or 0)
                local dy = (pos.y or 0) - (prevP.y or 0)
                local dSq = dx * dx + dy * dy
                local threshSq = (pos.coordSpace == "map" and math.abs(pos.x or 0) <= 100 and math.abs(pos.y or 0) <= 100) and 0.390625 or 625
                shouldReval = (dSq >= threshSq)
            end
        end
        if shouldReval then
            self._lastRevalidatePlan = plan
            self._lastRevalidatePos = { x = pos.x, y = pos.y, uiMapID = pos.uiMapID, coordSpace = pos.coordSpace }
            local cleared = CR.Config:RevalidatePendingNearPosition(pos, 160)
            if #cleared > 0 then
                for _, cqID in ipairs(cleared) do
                    ApplyQuestieRuntimeUnsuppress(cqID)
                end
                self:MarkDirty("recheck_nearby_npc", false, 0.25)
            end
        end
    end
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first or (first.kind ~= "objective" and first.kind ~= "pickup" and first.kind ~= "turnin") or inTravel or not snap then
        return finishSync(false)
    end
    if pos then
        snap.position = pos
    end
    local liveAreas = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.objectiveAreas
    local prevSuppress = (CR.lastAreaRes and CR.lastAreaRes.suppress)
    local areaRes = CR.lastAreaRes
    if first.kind == "objective" and CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
        and CR.Navigation.ObjectiveAreaGuidance.Evaluate and snap.position
    then
        areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snap.position, plan.graph, liveAreas, snap)
        CR.lastAreaRes = areaRes
        local nextSuppress = (areaRes and areaRes.suppress == true)
        if prevSuppress ~= nil and prevSuppress ~= nextSuppress then
            self._lastOverlapPlan = plan
            self._lastOverlapGroupSig = ComputeOverlapGroupSignature(plan, snap, areaRes)
            if not self:ApplyAreaSuppressFlip(plan, snap, areaRes, nextSuppress) then
                self:DispatchPlan(plan, snap, { skipWatchSync = true, reason = "area_suppress_flip" })
            end
            return finishSync(true)
        end
    end
    if self:TrySwitchToEnteredQuestArea(plan, snap, areaRes) then
        return finishSync(true)
    end
    if first.kind ~= "objective" then
        return finishSync(false)
    end
    local newSig = ComputeOverlapGroupSignature(plan, snap, areaRes)
    if not (areaRes and areaRes.suppress)
        and type(liveAreas) == "table" and #liveAreas >= 2
        and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.ReRankAreasForPlayer
    then
        local nowRR = (_G.GetTime and _G.GetTime()) or 0
        if (nowRR <= 0 or (nowRR - (self._lastAreaRerankAt or -999)) >= 3.0)
            and CR.Navigation.ObjectiveAreaGuidance:ReRankAreasForPlayer(liveAreas, snap.position)
        then
            self._lastAreaRerankAt = nowRR
            CR.Navigation.MapLines._lastRefreshKey = nil
            CR.Navigation.MapLines._staticAreaKeys = {}
            CR.Navigation.MapLines._areasRev = (CR.Navigation.MapLines._areasRev or 0) + 1
            self._lastOverlapPlan = plan
            self._lastOverlapGroupSig = newSig
            self:DispatchPlan(plan, snap, { skipWatchSync = true, reason = "area_rerank" })
            return true
        end
    end
    if self._lastOverlapPlan ~= plan then
        local hadPrev = (self._lastOverlapGroupSig ~= nil)
        self._lastOverlapPlan = plan
        self._lastOverlapGroupSig = newSig
        if not (opts and opts.allowInitialTransition) and not hadPrev then
            return false
        end
    end
    if newSig ~= self._lastOverlapGroupSig then
        self._lastOverlapGroupSig = newSig
        self:RefreshArrowProgressOnly(plan, snap)
        if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.UpdateActiveHighlights then
            CR.Automation.RouteQuestTracker:UpdateActiveHighlights(plan, snap)
        end
        if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
            CR.UI.TrackerDock:Refresh(plan, CR.activeJourney, CR.activeLegIdx)
        end
        return true
    end
    return false
end

function EventBus:DispatchPlan(plan, snapshot, opts)
    self._inDispatchPlan = true
    local prof = CR.Profiler
    local dispatchStartMs = (CR.ClockMs and CR.ClockMs()) or 0
    local dt0, dm0 = prof and prof:Begin("EventBus:DispatchPlan")
    local dr = CR.Automation and CR.Automation.DeathRouting
    if dr and dr.IsPlayerDeadOrGhost and dr:IsPlayerDeadOrGhost(snapshot)
        and type(plan) == "table" and type(plan.orderedNodes) == "table"
    then
        local head0 = plan.orderedNodes[1]
        if not (dr.IsDeathNode and dr:IsDeathNode(head0))
            and not (dr.IsGhostRequiredNode and dr:IsGhostRequiredNode(head0))
        then
            local evalSnap = snapshot
            if not evalSnap or not (evalSnap.isDeadOrGhost or evalSnap.isDead or evalSnap.isGhost) then
                local copy = {}
                if type(snapshot) == "table" then
                    for k, v in pairs(snapshot) do copy[k] = v end
                end
                local liveGhost = (_G.UnitIsGhost and _G.UnitIsGhost("player") == true) == true
                local liveDead = (_G.UnitIsDead and _G.UnitIsDead("player") == true) == true
                copy.isDeadOrGhost = true
                copy.isGhost = liveGhost
                copy.isDead = liveDead and not liveGhost
                if not copy.corpsePos and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI._lastDeathPos then
                    copy.corpsePos = CR.Compat.CharacterAPI._lastDeathPos
                end
                evalSnap = copy
            end
            plan = dr:InjectDeathStep(plan, evalSnap, CR.Navigation and CR.Navigation.TravelOracle)
        end
    end
    local prevPlanRef = CR.currentPlan
    if CR.UI and CR.UI.TrackerDock then
        CR.UI.TrackerDock._overlapCache = nil
        if prevPlanRef ~= plan then
            CR.UI.TrackerDock._nearbyPickupCache = nil
            CR.UI.TrackerDock._mediumTermCache = nil
        end
    end
    if not (opts and opts.skipWatchSync) and not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
        self._inFlightStructSig = nil
    end
    if prevPlanRef and prevPlanRef ~= plan and type(prevPlanRef) == "table" and prevPlanRef.collapsed ~= nil then
        prevPlanRef.collapsed = nil
    end
    if prevPlanRef and prevPlanRef ~= plan and not prevPlanRef._isJitHead and plan and plan._isJitHead then
        self._preJitPlan = prevPlanRef
    elseif plan and not plan._isJitHead then
        self._preJitPlan = nil
    end
    CR.currentPlan = plan
    CR.lastSnapshot = snapshot
    if plan and plan.mode == "dungeon_prep" and plan.dungeonCompleted == true then
        if CR.Config then
            if CR.Config.Get and CR.Config:Get("selectedDungeonID") ~= nil and CR.Config.Set then
                CR.Config:Set("selectedDungeonID", nil)
            end
            if CR.Config.charDb then
                CR.Config.charDb.exitedDungeonID = nil
                CR.Config.charDb.lastCompletedDungeonID = plan.completedDungeonID
                CR.Config.charDb.lastCompletedDungeonName = plan.completedDungeonName
            end
            if CR.Config.ClearCommittedPlan then
                CR.Config:ClearCommittedPlan()
            end
        end
        if CR.UI and CR.UI.DungeonRecommendBar then
            CR.UI.DungeonRecommendBar._dismissed = false
        end
        plan.noDungeonSelected = true
        plan.orderedNodes = {}
        if CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.ComputeModeSignature and CR.Config and CR.Config.GetAll then
            plan.modeSignature = CR.Solver.RouteSolver:ComputeModeSignature(CR.Config:GetAll())
        end
    elseif plan and plan.mode == "dungeon_prep" and plan.postDungeonTurnin ~= true
        and CR.Config and CR.Config.charDb and CR.Config.charDb.exitedDungeonID == plan.dungeonID
        and not (snapshot and snapshot.inDungeonInstance)
    then
        CR.Config.charDb.exitedDungeonID = nil
    end

    local skipWatchSync = type(opts) == "table" and opts.skipWatchSync == true
    local deferBatch = false

    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local targetLoc = PrimaryLoc(first, plan, snapshot)
    local areaRes = nil
    if CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate and first then
        areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snapshot and snapshot.position, plan and plan.graph, nil, snapshot)
        if areaRes and areaRes.target then
            targetLoc = areaRes.target
        end
    end

    local journey = nil
    local activeLeg, activeLegIdx = nil, 1
    local polyline = {}
    local details = first and CR.UI.TrackerDock and CR.UI.TrackerDock.ResolveLocationDetails
        and CR.UI.TrackerDock:ResolveLocationDetails(first, plan and plan.graph, snapshot) or nil

    local hideDungeonNav = self:ShouldHideDungeonNavigation(snapshot)
    if not hideDungeonNav and first and targetLoc and snapshot and snapshot.position and CR.Navigation.TravelOracle then
        local function resolveObjectiveAreas(locForKey)
            if not (CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.BuildObjectiveAreas) then
                return nil
            end
            local qState = first.questID and snapshot and snapshot.activeQuests and snapshot.activeQuests[first.questID]
            local finParts = {}
            if qState and type(qState.objectives) == "table" then
                for oi, ob in ipairs(qState.objectives) do
                    local isDone = ob and (ob.finished == true or (type(ob.numRequired) == "number" and ob.numRequired > 0 and (ob.numFulfilled or 0) >= ob.numRequired))
                    finParts[oi] = isDone and "1" or "0"
                end
            end
            local poiMapID = (locForKey and locForKey.uiMapID) or (snapshot.position and snapshot.position.uiMapID)
            local poiSig = ComputeNativePOISig(first.questID, poiMapID)
            self._lastActiveNativePOISig = self._lastActiveNativePOISig or {}
            if first.questID then
                self._lastActiveNativePOISig[first.questID] = poiSig
            end
            local areasKey = string.format("%s:%s:%s:%s:%s:%s",
                tostring(first.id),
                tostring(first.questID or 0),
                tostring(poiMapID or 0),
                table.concat(finParts, ","),
                tostring((areaRes and areaRes.prereqItemID) or 0),
                poiSig
            )
            local areas
            if self._lastAreasKey == areasKey and self._lastAreasResult ~= nil then
                areas = self._lastAreasResult
                if type(areas) == "table" and CR.Navigation.ObjectiveAreaGuidance.ReRankAreasForPlayer then
                    if CR.Navigation.ObjectiveAreaGuidance:ReRankAreasForPlayer(areas, snapshot.position) and CR.Navigation.MapLines then
                        CR.Navigation.MapLines._lastRefreshKey = nil
                        CR.Navigation.MapLines._staticAreaKeys = {}
                        CR.Navigation.MapLines._areasRev = (CR.Navigation.MapLines._areasRev or 0) + 1
                        CR.Navigation.MapLines._revision = (CR.Navigation.MapLines._revision or 0) + 1
                    end
                end
            else
                local prevPrimaryCenter = (type(self._lastAreasResult) == "table" and self._lastAreasResult[1]
                    and self._lastAreasResult[1].questID == first.questID)
                    and self._lastAreasResult[1].center or nil
                local bt0, bm0 = prof and prof:Begin("ObjectiveAreaGuidance:BuildObjectiveAreas")
                areas = CR.Navigation.ObjectiveAreaGuidance:BuildObjectiveAreas(
                    first, plan, snapshot.position, snapshot,
                    { steerPos = locForKey, prevPrimaryCenter = prevPrimaryCenter }
                )
                if prof and bt0 then prof:End("ObjectiveAreaGuidance:BuildObjectiveAreas", bt0, bm0) end
                self._lastAreasKey = areasKey
                self._lastAreasResult = areas or false
            end
            if areas == false then
                areas = nil
            end
            return areas
        end

        local net = CR.Navigation.TravelNetwork
        local posInst = (snapshot.position.instanceID ~= nil) and snapshot.position.instanceID or 1
        local objectiveAreas = nil
        local builtPreAreas = false
        local isTravelPhase = false
        local steerPos = targetLoc
        local isOnTaxi = (not (type(opts) == "table" and opts.landed == true)) and (
            (snapshot and snapshot.onTaxi == true)
            or (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true)
            or false
        )
        if isOnTaxi and snapshot then
            snapshot.onTaxi = true
        end

        local isStarterDropPickup = (first.kind == "pickup" and targetLoc and targetLoc.isStarterItemDrop == true)
        if not isOnTaxi and (first.kind == "objective" or isStarterDropPickup) and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.BuildObjectiveAreas then
            local targetInst = (targetLoc.instanceID ~= nil) and targetLoc.instanceID or 1
            local sameInst = (targetInst == posInst)
            local nearOrSameZone = sameInst and (
                (targetLoc.uiMapID and snapshot.position.uiMapID and targetLoc.uiMapID == snapshot.position.uiMapID)
                or ((net and net.PlanarDistance and net:PlanarDistance(snapshot.position, targetLoc) or math.huge) <= 1500)
            )
            if nearOrSameZone then
                builtPreAreas = true
                objectiveAreas = resolveObjectiveAreas(targetLoc)
                local areaInst = type(objectiveAreas) == "table" and objectiveAreas[1]
                    and (objectiveAreas[1].instanceID ~= nil and objectiveAreas[1].instanceID or 1)
                if type(objectiveAreas) == "table" and objectiveAreas[1] and areaInst == posInst then
                    if CR.Navigation.ObjectiveAreaGuidance.Evaluate then
                        areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snapshot.position, plan and plan.graph, objectiveAreas, snapshot)
                    end
                    if areaRes and areaRes.suppress == true then
                        journey = {
                            mode = "walk",
                            seconds = 0,
                            legs = {
                                {
                                    kind = "walk",
                                    label = "In quest area",
                                    from = snapshot.position,
                                    to = targetLoc,
                                    seconds = 0,
                                },
                            },
                        }
                        activeLeg = journey.legs[1]
                        activeLegIdx = 1
                        isTravelPhase = false
                        steerPos = targetLoc
                    elseif objectiveAreas[1].steerTarget or objectiveAreas[1].center then
                        targetLoc = objectiveAreas[1].steerTarget or objectiveAreas[1].center
                        steerPos = targetLoc
                    end
                end
            end
        end

        if not journey then
            if isOnTaxi then
                self:EnsureActiveFlightRecording(snapshot.position)
                self._wasInTransit = true
                self._flightDisplayActive = true
                objectiveAreas = nil
                areaRes = nil
                self._lastAreasKey = nil
                self._lastAreasResult = nil
                isTravelPhase = true
                local activeFlightLeg = self:BuildActiveFlightLeg(snapshot.position, snapshot)
                if activeFlightLeg then
                    local reused = nil
                    local reusedIdx = nil
                    if CR.activeJourney and type(CR.activeJourney.legs) == "table" then
                        local fDestID = activeFlightLeg.destNode and activeFlightLeg.destNode.nodeID or nil
                        for li, lg in ipairs(CR.activeJourney.legs) do
                            if lg and lg.kind == "taxi" then
                                local lDestID = lg.destNode and lg.destNode.nodeID or nil
                                if lg == activeFlightLeg or (fDestID ~= nil and lDestID == fDestID) then
                                    reused = CR.activeJourney
                                    reusedIdx = li
                                    if type(activeFlightLeg.hops) == "table" and #activeFlightLeg.hops > 0 then
                                        lg.hops = activeFlightLeg.hops
                                    end
                                    break
                                end
                            end
                        end
                    end
                    if reused then
                        journey = reused
                        activeLeg = reused.legs[reusedIdx]
                        activeLegIdx = reusedIdx
                    else
                        journey = {
                            mode = "taxi",
                            seconds = activeFlightLeg.seconds or 60,
                            legs = { activeFlightLeg },
                        }
                        activeLeg = activeFlightLeg
                        activeLegIdx = 1
                    end
                    steerPos = (activeLeg and activeLeg.to) or targetLoc
                    local wTgt = (net and net.ToWorldPos and targetLoc and net:ToWorldPos(targetLoc)) or targetLoc
                    local tgtKey = wTgt and string.format("%d:%d:%d", wTgt.instanceID or 1, math.floor((wTgt.x or 0) + 0.5), math.floor((wTgt.y or 0) + 0.5)) or nil
                    if tgtKey and CR.Navigation.TravelOracle then
                        CR.Navigation.TravelOracle._lockedItinerary = { targetKey = tgtKey, plan = journey }
                    end
                else
                    journey = {
                        mode = "taxi",
                        seconds = 0,
                        legs = {
                            {
                                kind = "taxi",
                                label = "In flight",
                                from = snapshot.position,
                                to = targetLoc,
                                seconds = 0,
                                _unknownDest = true,
                            },
                        },
                    }
                    activeLeg = journey.legs[1]
                    activeLegIdx = 1
                    steerPos = targetLoc
                end
            else
                local journeySnap = snapshot
                if plan and plan.hearthReservation and plan.hearthReservation.conserveStep1 == true and snapshot.hearthReady then
                    journeySnap = {}
                    for k, v in pairs(snapshot) do journeySnap[k] = v end
                    journeySnap.hearthReady = false
                end
                local firstQuestRec = first.questID and plan and plan.graph and plan.graph.quests and plan.graph.quests[first.questID] or nil
                journey = CR.Navigation.TravelOracle:PlanJourney(snapshot.position, targetLoc, journeySnap, {
                    blizzardTransitHint = firstQuestRec and firstQuestRec.blizzardTransitHint or nil,
                })
                activeLeg, activeLegIdx = CR.Navigation.TravelOracle:GetActiveLeg(journey, snapshot.position, journeySnap)
                isTravelPhase = journey and ((journey.legs and #journey.legs > 1) or (activeLeg and activeLeg.kind ~= "walk") or (targetLoc and targetLoc.isTransitWaypoint == true))
                steerPos = (isTravelPhase and activeLeg and activeLeg.to) or targetLoc

                if isTravelPhase then
                    objectiveAreas = nil
                    self._lastAreasKey = nil
                    self._lastAreasResult = nil
                elseif (first.kind == "objective" or isStarterDropPickup) and not builtPreAreas then
                    objectiveAreas = resolveObjectiveAreas(targetLoc)
                    local areaInst = type(objectiveAreas) == "table" and objectiveAreas[1]
                        and (objectiveAreas[1].instanceID ~= nil and objectiveAreas[1].instanceID or 1)
                    if type(objectiveAreas) == "table" and objectiveAreas[1] and areaInst == posInst then
                        if CR.Navigation.ObjectiveAreaGuidance.Evaluate then
                            areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snapshot.position, plan and plan.graph, objectiveAreas, snapshot)
                        end
                        if not (areaRes and areaRes.suppress) and (objectiveAreas[1].steerTarget or objectiveAreas[1].center) then
                            steerPos = objectiveAreas[1].steerTarget or objectiveAreas[1].center
                        end
                    end
                elseif first.kind ~= "objective" and not isStarterDropPickup then
                    self._lastAreasKey = nil
                    self._lastAreasResult = nil
                end
            end
        end

        local wSteer = (net and net.ToWorldPos and net:ToWorldPos(steerPos)) or steerPos
        local steerKey = string.format("%s:%d:%.1f:%.1f",
            tostring(first.id),
            (wSteer and wSteer.instanceID) or 1,
            tonumber(wSteer and wSteer.x) or 0,
            tonumber(wSteer and wSteer.y) or 0
        )
        local prevSteerNodeID = self._lastSteerNodeID
        local destChanged = (self._lastSteerKey ~= steerKey)
        if destChanged then
            if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
                CR.Navigation.TerrainPathfinder:Cancel()
            end
            self._lastSteerKey = steerKey
        end
        self._lastSteerNodeID = first.id

        local legKind = isOnTaxi and "taxi" or ((activeLeg and activeLeg.kind) or (journey and journey.mode) or "walk")
        local isTransportLeg = isOnTaxi or (legKind == "taxi" or legKind == "boat" or legKind == "zeppelin" or legKind == "tram" or legKind == "portal" or legKind == "spell" or legKind == "item_teleport" or legKind == "hearth")
        local inQuestArea = (not isOnTaxi) and ((areaRes and areaRes.mode == "in_area") == true)
        local hasRealFlightPath = false
        local hasSmartPath = false
        local tpNav = CR.Navigation.TerrainPathfinder
        local curInst = (wSteer and wSteer.instanceID) or (snapshot.position and snapshot.position.instanceID) or 1

        if isTransportLeg then
            if tpNav and tpNav.Cancel then
                tpNav:Cancel()
            end
            if activeLeg and activeLeg._unknownDest == true then
                polyline = {}
                hasRealFlightPath = false
            elseif legKind == "taxi" and CR.Navigation.TravelOracle.GetFlightPathPolyline then
                local fpFrom = (activeLeg and activeLeg.from) or snapshot.position
                local fpTo = (activeLeg and activeLeg.to) or steerPos
                polyline, hasRealFlightPath = CR.Navigation.TravelOracle:GetFlightPathPolyline(fpFrom, fpTo, activeLeg, snapshot)
            elseif (legKind == "boat" or legKind == "zeppelin") and CR.Navigation.TravelOracle.GetBoatPathPolyline then
                polyline, hasRealFlightPath = CR.Navigation.TravelOracle:GetBoatPathPolyline(snapshot.position, steerPos, activeLeg)
            elseif CR.Navigation.TravelOracle.GetTransportArcPolyline then
                polyline = CR.Navigation.TravelOracle:GetTransportArcPolyline(snapshot.position, steerPos, legKind)
            else
                polyline = CR.Navigation.TravelOracle:GetGroundPolyline(snapshot.position, steerPos, snapshot)
            end
        else
            local reusable = tpNav and tpNav.GetReusablePath
                and tpNav:GetReusablePath(snapshot.position, steerPos, snapshot, { inQuestArea = inQuestArea })
                or nil
            if reusable and #reusable >= 2 then
                polyline = reusable
                hasSmartPath = true
            elseif (not destChanged or prevSteerNodeID == first.id)
                and CR.Navigation.MapLines and CR.Navigation.MapLines.rawPoints and #CR.Navigation.MapLines.rawPoints >= 3
                and tpNav and tpNav.activePath and tpNav.IsAvailable and tpNav:IsAvailable(curInst)
            then
                polyline = CR.Navigation.MapLines.rawPoints
                hasSmartPath = true
            else
                polyline = CR.Navigation.TravelOracle:GetGroundPolyline(snapshot.position, steerPos, snapshot)
            end
        end

        local title
        local subtitle
        local inAreaText = nil
        local nearbyPickups = nil
        local mediumTermPickup = nil
        CR.lastAreaRes = areaRes
        if isTravelPhase and activeLeg then
            title = activeLeg.label or "Follow route"
            local td = CR.UI.TrackerDock
            local wantPlace = not (td and td.ShouldShowTravelPlace) or td:ShouldShowTravelPlace(activeLeg)
            if wantPlace and td and td.FormatPosPlace and activeLeg.to then
                local legPlace = td:FormatPosPlace(activeLeg.to)
                subtitle = legPlace and ("At: " .. legPlace) or nil
            else
                subtitle = nil
            end
        else
            local td = CR.UI.TrackerDock
            if first.kind == "objective" and td and td.CollectNearbyAreaPickups then
                nearbyPickups = td:CollectNearbyAreaPickups(plan, snapshot, areaRes, objectiveAreas)
            end
            if (first.kind == "objective" or first.kind == "pickup" or first.kind == "turnin") and not nearbyPickups and td and td.FindMediumTermPickup then
                mediumTermPickup = td:FindMediumTermPickup(plan, snapshot, objectiveAreas, areaRes)
            end
            if first.kind == "objective" and td and td.BuildArrowObjectiveText then
                local aTitle, aSub, aInArea = td:BuildArrowObjectiveText(first, plan, snapshot, areaRes, nearbyPickups or false, mediumTermPickup or false)
                title = aTitle or first.id
                subtitle = aSub
                inAreaText = aInArea
            else
                title = (td and td.FormatNodeLine and td:FormatNodeLine(first, plan.graph, snapshot, plan))
                    or (td and td.FormatNodeLine and td:FormatNodeLine(first, plan.graph))
                    or first.id
                subtitle = (areaRes and areaRes.label) and (details and (areaRes.label .. "\n" .. details) or areaRes.label) or details
                local ovArrowLine = (first.kind == "pickup" or first.kind == "turnin")
                    and td and td.FormatOverlayArrowLine
                    and td:FormatOverlayArrowLine(nearbyPickups, mediumTermPickup)
                    or nil
                if ovArrowLine then
                    subtitle = (subtitle and subtitle ~= "") and (subtitle .. "\n" .. ovArrowLine) or ovArrowLine
                end
            end
        end
        CR.lastNearbyPickups = nearbyPickups
        CR.lastMediumTermPickup = mediumTermPickup
        CR._lastPickupScanPlan = plan
        CR._lastPickupScanFirstId = first and first.id

        local cleanTitle = title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if CR.UI.TrackerDock and CR.UI.TrackerDock.FilterRedundantDetail then
            subtitle = CR.UI.TrackerDock:FilterRedundantDetail(cleanTitle, subtitle)
        end
        local suppress = (not isTravelPhase) and (areaRes and areaRes.suppress == true)
        local markerKind = legKind
        if isTravelPhase and legKind == "walk" then
            local nextLeg = journey and journey.legs and journey.legs[(activeLegIdx or 1) + 1]
            if (activeLeg and activeLeg.flightNode ~= nil) or (nextLeg and nextLeg.kind == "taxi") then
                markerKind = "taxi"
            elseif nextLeg and (nextLeg.kind == "boat" or nextLeg.kind == "zeppelin" or nextLeg.kind == "tram" or nextLeg.kind == "portal") then
                markerKind = nextLeg.kind
            end
        elseif not isTravelPhase then
            if first.kind == "bind_hearth" or first.kind == "corpse_run" or first.kind == "spirit_healer"
                or first.kind == "dead_release" or first.kind == "vendor" or first.kind == "auction" or first.kind == "bank"
                or first.kind == "prof_trainer" or first.kind == "prof_recipe" or first.kind == "class_trainer"
                or first.kind == "discover_fp" or first.kind == "pickup" or first.kind == "turnin" or first.kind == "objective"
            then
                markerKind = first.kind
            elseif first.kind == "map_poi" then
                markerKind = first.poiCategory or "map_poi"
            end
        end
        local mStyle = (CR.Navigation.MapLines and CR.Navigation.MapLines.GetRouteStyle and CR.Navigation.MapLines:GetRouteStyle(markerKind)) or nil
        local badge = (mStyle and mStyle.badge) or "1"
        local markerRingOnly = (markerKind == "pickup" or markerKind == "turnin" or markerKind == "objective")
        local markerPos = steerPos
        if isTravelPhase and (legKind == "boat" or legKind == "zeppelin" or legKind == "tram" or legKind == "portal") and activeLeg and activeLeg.from then
            local wFromLeg = (net and net.ToWorldPos and net:ToWorldPos(activeLeg.from)) or activeLeg.from
            local wToLeg = (net and net.ToWorldPos and activeLeg.to and net:ToWorldPos(activeLeg.to)) or activeLeg.to
            local fromInst = (wFromLeg and wFromLeg.instanceID) or posInst
            local toInst = (wToLeg and wToLeg.instanceID) or fromInst
            if fromInst == posInst and toInst ~= posInst then
                markerPos = activeLeg.from
            end
        end
        local markerIconTex = nil
        if (not isTravelPhase) and first.kind == "map_poi" and first.iconTexture then
            if markerKind == "map_poi" or not (mStyle and mStyle.iconTexture) then
                markerIconTex = first.iconTexture
            end
        end
        local mlBatch = CR.Navigation.MapLines
        if mlBatch and mlBatch.BeginBatch then mlBatch:BeginBatch() end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetObjectiveAreas then
            CR.Navigation.MapLines:SetObjectiveAreas(objectiveAreas, true)
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetRoute then
            CR.Navigation.MapLines:SetRoute(polyline, suppress, isTravelPhase, legKind)
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetTargetMarker then
            CR.Navigation.MapLines:SetTargetMarker({
                pos = markerPos,
                title = cleanTitle,
                subtitle = subtitle,
                kind = markerKind,
                badge = badge,
                ringOnly = markerRingOnly,
                iconTexture = markerIconTex,
            })
        end
        local function formatOverlayPrefix(tgt)
            if not tgt or not tgt.isCorridorGoal then
                return "Pickup: "
            end
            if tgt.kind == "turnin" then
                return "Next Turn-in: "
            elseif tgt.kind == "objective" then
                return "Next Objective: "
            end
            return "Next Pickup: "
        end

        local function formatOverlayTitle(tgt)
            local base = formatOverlayPrefix(tgt) .. tostring(tgt.name or ("Quest " .. tostring(tgt.questID)))
            if (tgt.kind == "pickup" or not tgt.isCorridorGoal) and type(tgt.giverName) == "string" and tgt.giverName ~= "" then
                return base .. " from " .. tgt.giverName
            end
            return base
        end

        local function buildOverlayArea(tgt)
            if not tgt or tgt.kind ~= "objective" or not tgt.node then return nil end
            local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
            if not (guid and guid.BuildObjectiveAreas) then return nil end
            local qState = tgt.questID and snapshot and snapshot.activeQuests and snapshot.activeQuests[tgt.questID]
            local finParts = {}
            if qState and type(qState.objectives) == "table" then
                for oi, ob in ipairs(qState.objectives) do
                    local isDone = ob and (ob.finished == true or (type(ob.numRequired) == "number" and ob.numRequired > 0 and (ob.numFulfilled or 0) >= ob.numRequired))
                    finParts[oi] = isDone and "1" or "0"
                end
            end
            local ovMapID = (tgt.loc and tgt.loc.uiMapID) or (snapshot.position and snapshot.position.uiMapID) or 0
            local ovKey = string.format("%s:%s:%s", tostring(tgt.questID or 0), tostring(ovMapID), table.concat(finParts, ","))
            if EventBus._lastOverlayAreaKey == ovKey and EventBus._lastOverlayAreaResult ~= nil then
                return EventBus._lastOverlayAreaResult or nil
            end
            local obt0, obm0 = prof and prof:Begin("ObjectiveAreaGuidance:BuildObjectiveAreas")
            local ovAreas = guid:BuildObjectiveAreas(tgt.node, plan, snapshot.position, snapshot, { title = tgt.name })
            if prof and obt0 then prof:End("ObjectiveAreaGuidance:BuildObjectiveAreas", obt0, obm0) end
            local ovArea = ovAreas and ovAreas[1] or nil
            if ovArea and not ovArea.isFocalPOI and type(ovArea.outline) == "table" and #ovArea.outline >= 3 then
                ovArea.isOverlayArea = true
                EventBus._lastOverlayAreaKey = ovKey
                EventBus._lastOverlayAreaResult = ovArea
                return ovArea
            end
            EventBus._lastOverlayAreaKey = ovKey
            EventBus._lastOverlayAreaResult = false
            return nil
        end

        local overlayTarget = (not isOnTaxi and not isTravelPhase) and ((nearbyPickups and nearbyPickups.primary) or mediumTermPickup) or nil
        local initialOvArea = nil
        if CR.Navigation.MapLines then
            if overlayTarget and overlayTarget.loc then
                local overlayPts = CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.GetGroundPolyline
                    and CR.Navigation.TravelOracle:GetGroundPolyline(snapshot.position, overlayTarget.loc, snapshot)
                    or { snapshot.position, overlayTarget.loc }
                local prefix = formatOverlayPrefix(overlayTarget)
                local ovBadge = overlayTarget.badge or ((overlayTarget.kind == "turnin") and "?" or "!")
                initialOvArea = buildOverlayArea(overlayTarget)
                local overlayMarker = (not initialOvArea) and {
                    pos = overlayTarget.loc,
                    title = formatOverlayTitle(overlayTarget),
                    kind = "pickup_overlay",
                    badge = ovBadge,
                    ringOnly = true,
                } or nil
                if CR.Navigation.MapLines.SetOverlayRoute then
                    CR.Navigation.MapLines:SetOverlayRoute(overlayPts, overlayMarker, "pickup_overlay", nil, initialOvArea)
                end
                if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
                    CR.Navigation.Arrow:SetOverlayTarget({ pos = overlayTarget.loc, polyline = overlayPts })
                end
            else
                if CR.Navigation.MapLines.ClearOverlayRoute then
                    CR.Navigation.MapLines:ClearOverlayRoute()
                end
                if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
                    CR.Navigation.Arrow:SetOverlayTarget(nil)
                end
            end
        end
        if (isOnTaxi or not (overlayTarget and overlayTarget.loc)) and tpNav and tpNav.ClearOverlayState then
            tpNav:ClearOverlayState()
        end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.SetTarget then
            local canSmartCalc = (not isTransportLeg) and (not suppress) and (not hasSmartPath)
                and (tpNav ~= nil and tpNav.IsAvailable and tpNav:IsAvailable(curInst) == true)
            CR.Navigation.Arrow:SetTarget({
                pos = steerPos,
                polyline = polyline,
                title = cleanTitle,
                subtitle = (not isTravelPhase and (first.kind == "objective" or first.kind == "pickup" or first.kind == "turnin")) and subtitle or nil,
                inAreaText = inAreaText,
                travelMode = legKind,
                hasRealFlightPath = hasRealFlightPath,
                spellID = activeLeg and activeLeg.spellID or nil,
                itemID = activeLeg and activeLeg.itemID or nil,
                nodeKind = (not isTravelPhase) and first and first.kind or nil,
                suppressed = suppress,
                isSmartPath = hasSmartPath,
                awaitingSmartPath = canSmartCalc,
            })
        end
        if not isTransportLeg and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.RequestPath then
            if suppress then
                -- Inside a suppressed multi-spawn quest area, clear main yellow A* job so the blue overlay runs immediately
                if tpNav then
                    tpNav.activeJob = nil
                    tpNav.activePath = nil
                    tpNav.activeTo = nil
                end
            else
                local isPrimaryFocal = (objectiveAreas and objectiveAreas[1] and objectiveAreas[1].isFocalPOI == true) == true
                local primaryEdge = (not isPrimaryFocal and objectiveAreas and objectiveAreas[1]
                    and CR.Navigation.MapLines and CR.Navigation.MapLines.FindClosestOutlinePoint)
                    and CR.Navigation.MapLines:FindClosestOutlinePoint(objectiveAreas[1], snapshot.position)
                    or nil
                local rqNpcID = (steerPos and steerPos.npcID)
                    or (first and first.locations and first.locations[1] and first.locations[1].npcID)
                    or nil
                CR.Navigation.TerrainPathfinder:RequestPath(
                    snapshot.position,
                    steerPos,
                    snapshot,
                    {
                        inQuestArea = inQuestArea,
                        fallbackGoal = primaryEdge,
                        isFocalPOI = isPrimaryFocal,
                        npcID = rqNpcID,
                        questID = first and first.questID or nil,
                        questName = cleanTitle,
                    },
                    function(smartPoints, isFinal)
                    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (CR.lastSnapshot and CR.lastSnapshot.onTaxi == true) then
                        return
                    end
                    if EventBus._lastSteerKey ~= steerKey or type(smartPoints) ~= "table" or #smartPoints < 2 then
                        return
                    end
                    if CR.activeJourney and CR.activeJourney.legs then
                        local curLeg = CR.activeJourney.legs[CR.activeLegIdx or 1]
                        if curLeg and (curLeg.kind == "walk" or curLeg.kind == "discover_fp")
                            and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ComputePolylineLength
                        then
                            local pathLen = CR.Navigation.TerrainPathfinder:ComputePolylineLength(smartPoints)
                            if pathLen and pathLen > 0 then
                                local cityMaps = {
                                    [1453] = true, [1454] = true, [1455] = true,
                                    [1456] = true, [1457] = true, [1458] = true,
                                    [84] = true, [85] = true, [87] = true,
                                    [88] = true, [89] = true, [90] = true,
                                }
                                local straightSteerDist = (net and net.PlanarDistance and net:PlanarDistance(snapshot.position, steerPos)) or math.huge
                                local isIndoorsNow = (_G.IsIndoors and _G.IsIndoors() == true) == true
                                local inCompactCity = ((snapshot.position and snapshot.position.uiMapID and cityMaps[snapshot.position.uiMapID])
                                    or (steerPos and steerPos.uiMapID and cityMaps[steerPos.uiMapID]))
                                    and straightSteerDist < 500
                                local suppressCityIndoorDetour = inCompactCity
                                    or (isIndoorsNow and straightSteerDist <= 300)
                                    or (first and (first.kind == "turnin" or first.kind == "pickup") and straightSteerDist <= 180)
                                if isFinal ~= false and not inQuestArea and not suppressCityIndoorDetour and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.RecordGeodesicWalkYards then
                                    CR.Navigation.TravelOracle:RecordGeodesicWalkYards(snapshot.position, steerPos, pathLen)
                                    local pNodeLoc = first and PrimaryLoc(first, plan, snapshot) or nil
                                    if pNodeLoc and net and net.PlanarDistance then
                                        local wNode = net.ToWorldPos and net:ToWorldPos(pNodeLoc) or pNodeLoc
                                        local pInst = (wNode and wNode.instanceID) or pNodeLoc.instanceID or curInst
                                        local dSteerNode = net:PlanarDistance(steerPos, pNodeLoc)
                                        if pInst == curInst and dSteerNode and dSteerNode <= 350 then
                                            CR.Navigation.TravelOracle:RecordGeodesicWalkYards(snapshot.position, pNodeLoc, pathLen)
                                        end
                                    end
                                end
                                local sp = (snapshot and snapshot.travelSpeedYPS)
                                    or (CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.GROUND_SPEED_YPS)
                                    or 11.2
                                if curLeg._origPlannedSeconds == nil and type(curLeg.seconds) == "number" then
                                    curLeg._origPlannedSeconds = curLeg.seconds
                                end
                                local prevSec = curLeg._origPlannedSeconds or curLeg.seconds
                                local newSec = pathLen / math.max(1, sp)
                                curLeg.pathLengthYards = pathLen
                                curLeg.seconds = newSec
                                local pinnedID = (CR.Config and CR.Config.GetEffectivePinnedQuestID and CR.Config:GetEffectivePinnedQuestID(snapshot))
                                    or (CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID)
                                local isPinnedStep = (pinnedID ~= nil) and (first ~= nil) and (first.questID == pinnedID)
                                local fpDetour = (curLeg.flightNode ~= nil) and newSec >= 300 and type(prevSec) == "number" and (newSec - prevSec) >= 180
                                local walkDetour = (not inQuestArea) and (not suppressCityIndoorDetour) and (not isPinnedStep) and type(prevSec) == "number" and newSec >= 90 and (newSec - prevSec) >= 45 and newSec >= (prevSec * 1.45)
                                if EventBus._geodesicReplanKey == nil then
                                    EventBus._geodesicReplanSeen = {}
                                    EventBus._lastGeodesicReplanAt = nil
                                end
                                local now = (_G.GetTime and _G.GetTime()) or 0
                                local wPos = (net and net.ToWorldPos and net:ToWorldPos(snapshot.position)) or snapshot.position
                                local replanCellKey = string.format("%d:%d:%d|%s",
                                    curInst,
                                    math.floor(((wPos and wPos.x) or 0) / 48 + 0.5),
                                    math.floor(((wPos and wPos.y) or 0) / 48 + 0.5),
                                    steerKey
                                )
                                local seenTbl = EventBus._geodesicReplanSeen
                                if isFinal ~= false and (fpDetour or walkDetour)
                                    and not IsGhostLocked(plan, snapshot)
                                    and EventBus._geodesicReplanKey ~= steerKey
                                    and not (seenTbl and seenTbl[replanCellKey])
                                    and (now <= 0 or (now - (EventBus._lastGeodesicReplanAt or -999)) >= 15.0)
                                then
                                    EventBus._geodesicReplanKey = steerKey
                                    EventBus._lastGeodesicReplanAt = now
                                    seenTbl = seenTbl or {}
                                    EventBus._geodesicReplanSeen = seenTbl
                                    EventBus._geodesicReplanOrder = EventBus._geodesicReplanOrder or {}
                                    seenTbl[replanCellKey] = true
                                    EventBus._geodesicReplanOrder[#EventBus._geodesicReplanOrder + 1] = replanCellKey
                                    if #EventBus._geodesicReplanOrder > 64 then
                                        local oldest = table.remove(EventBus._geodesicReplanOrder, 1)
                                        if oldest then seenTbl[oldest] = nil end
                                    end
                                    if CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
                                        CR.Navigation.TravelOracle:ClearCache(false, true)
                                    elseif CR.Navigation.TravelOracle then
                                        CR.Navigation.TravelOracle._committedJourney = nil
                                    end
                                    EventBus:MarkDirty("geodesic_walk_replan", false, 0.25)
                                end
                            end
                        end
                    end
                    if isFinal ~= false and not isTravelPhase and not isTransportLeg and not inQuestArea
                        and not IsGhostLocked(plan, snapshot)
                        and plan and type(plan.orderedNodes) == "table" and #plan.orderedNodes >= 2
                        and CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.FindGroundPathEnRouteIndex
                    then
                        local enIdx = CR.Solver.RouteSolver:FindGroundPathEnRouteIndex(plan.orderedNodes, smartPoints, snapshot, plan)
                        local enCand = enIdx and plan.orderedNodes[enIdx]
                        local enSkipped = enCand and CR.Config and CR.Config.IsQuestOrNodeSkipped
                            and CR.Config:IsQuestOrNodeSkipped(enCand.questID, enCand.id, snapshot and snapshot.activeQuests)
                        if enIdx and enIdx >= 2 and enCand and not enSkipped then
                            local enSig = tostring(plan.orderedNodes[1] and plan.orderedNodes[1].id)
                                .. ">" .. tostring(plan.orderedNodes[enIdx].id)
                            local nowEn = (_G.GetTime and _G.GetTime()) or 0
                            if EventBus._lastEnRoutePromoteSig ~= enSig
                                or (nowEn > 0 and (nowEn - (EventBus._lastEnRoutePromoteAt or -999)) >= 15.0)
                            then
                                EventBus._lastEnRoutePromoteSig = enSig
                                EventBus._lastEnRoutePromoteAt = nowEn
                                local promoted = table.remove(plan.orderedNodes, enIdx)
                                table.insert(plan.orderedNodes, 1, promoted)
                                plan.proximityPromoted = true
                                if CR.Navigation.TravelOracle then
                                    CR.Navigation.TravelOracle._committedJourney = nil
                                end
                                EventBus:DispatchPlan(plan, snapshot, { reason = "enroute_promote" })
                                return
                            end
                        end
                    end
                    if CR.Navigation.MapLines and CR.Navigation.MapLines.SetRoute then
                        CR.Navigation.MapLines:SetRoute(smartPoints, suppress, isTravelPhase, legKind)
                    end
                    if CR.Navigation.Arrow and CR.Navigation.Arrow.UpdatePolyline then
                        CR.Navigation.Arrow:UpdatePolyline(smartPoints, true)
                    end
                end
                )
            end
            if CR.Navigation.Arrow and CR.Navigation.Arrow.SetSmartPathState then
                local tpCalc = tpNav and tpNav.IsCalculating and tpNav:IsCalculating() == true or false
                local tpHasSmart = hasSmartPath or (not tpCalc and tpNav and tpNav.activePath ~= nil)
                CR.Navigation.Arrow:SetSmartPathState(tpHasSmart, tpCalc)
            end
            if not suppress and type(objectiveAreas) == "table" and #objectiveAreas >= 2
                and CR.Navigation.TerrainPathfinder.RequestSecondaryBranchPaths
            then
                local brSigParts = {}
                local allHaveBranch = true
                local maxBrAreas = math.min(4, #objectiveAreas)
                for bi = 2, maxBrAreas do
                    local ba = objectiveAreas[bi]
                    if ba then
                        brSigParts[#brSigParts + 1] = tostring(ba.questID or ba.label or bi)
                        if type(ba._smartBranchPath) ~= "table" or #ba._smartBranchPath < 2 then
                            allHaveBranch = false
                        end
                    end
                end
                local brSig = table.concat(brSigParts, ",")
                local skipBr = false
                if (not destChanged) and allHaveBranch and EventBus._lastBranchAreaSig == brSig
                    and tpNav._lastBranchFrom and snapshot.position
                then
                    local wPB = (net and net.ToWorldPos and net:ToWorldPos(snapshot.position)) or snapshot.position
                    local dxB = (wPB.x or 0) - (tpNav._lastBranchFrom.x or 0)
                    local dyB = (wPB.y or 0) - (tpNav._lastBranchFrom.y or 0)
                    if (wPB.instanceID or 1) == (tpNav._lastBranchFrom.instanceID or 1) and (dxB * dxB + dyB * dyB) < (75 * 75) then
                        skipBr = true
                    end
                end
                if not skipBr then
                    EventBus._lastBranchAreaSig = brSig
                    CR.Navigation.TerrainPathfinder:RequestSecondaryBranchPaths(
                        snapshot.position,
                        objectiveAreas,
                        snapshot,
                        function(area, smartBranch)
                            if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (CR.lastSnapshot and CR.lastSnapshot.onTaxi == true) then
                                return
                            end
                            if EventBus._lastSteerKey ~= steerKey or type(smartBranch) ~= "table" or #smartBranch < 2 then
                                return
                            end
                            area._smartBranchPath = smartBranch
                            if CR.Navigation.MapLines then
                                CR.Navigation.MapLines._revision = (CR.Navigation.MapLines._revision or 0) + 1
                                if CR.Navigation.MapLines.RequestRefresh then
                                    CR.Navigation.MapLines:RequestRefresh(0.10)
                                end
                            end
                        end
                    )
                end
            end
            if overlayTarget and overlayTarget.loc and CR.Navigation.TerrainPathfinder.RequestOverlayPath then
                if destChanged then
                    self._overlayRecheckCount = 0
                end
                local function requestOverlay(target, depth, prebuiltArea)
                    if not target or not target.loc or depth > 2 then return end
                    local overlayPrefix = formatOverlayPrefix(target)
                    local overlayBadge = target.badge or ((target.kind == "turnin") and "?" or "!")
                    local overlayTitle = overlayPrefix .. tostring(target.name or ("Quest " .. tostring(target.questID)))
                    local overlayDest = target.loc
                    CR.Navigation.TerrainPathfinder:RequestOverlayPath(
                        snapshot.position,
                        overlayDest,
                        snapshot,
                        function(smartOverlay)
                            if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (CR.lastSnapshot and CR.lastSnapshot.onTaxi == true) then
                                return
                            end
                            if EventBus._lastSteerKey ~= steerKey or type(smartOverlay) ~= "table" or #smartOverlay < 2 then
                                return
                            end
                            local tpOver = CR.Navigation and CR.Navigation.TerrainPathfinder
                            local oraOver = CR.Navigation and CR.Navigation.TravelOracle
                            local netOver = CR.Navigation and CR.Navigation.TravelNetwork
                            local overlayLen = tpOver and tpOver.ComputePolylineLength and tpOver:ComputePolylineLength(smartOverlay)
                            if overlayLen and overlayLen > 0 and oraOver then
                                if oraOver.RecordGeodesicWalkYards then
                                    oraOver:RecordGeodesicWalkYards(snapshot.position, overlayDest, overlayLen)
                                end
                                local sp = (snapshot and snapshot.travelSpeedYPS) or oraOver.GROUND_SPEED_YPS or 11.2
                                local overlaySec = overlayLen / math.max(1, sp)
                                local straightYards = (netOver and netOver.PlanarDistance and netOver:PlanarDistance(snapshot.position, overlayDest)) or 0
                                local straightSec = straightYards / math.max(1, sp)
                                local tdOver = CR.UI and CR.UI.TrackerDock
                                local maxCorrSec = (target.kind == "objective") and 360 or 240
                                local exceedLimit = (target.isCorridorGoal and overlaySec > maxCorrSec)
                                    or (not target.isCorridorGoal and overlaySec > 120)
                                local severeDetour = target.isCorridorGoal and straightSec > 0
                                    and overlaySec > 75 and overlaySec > (straightSec * 1.35)
                                if (exceedLimit or severeDetour) and depth < 2 and tdOver and tdOver.FindMediumTermPickup then
                                    EventBus._overlayRecheckCount = (EventBus._overlayRecheckCount or 0) + 1
                                    if oraOver.ClearCache then
                                        oraOver:ClearCache(true, true)
                                    end
                                    if not target.isCorridorGoal then
                                        nearbyPickups = tdOver.CollectNearbyAreaPickups
                                            and tdOver:CollectNearbyAreaPickups(plan, snapshot, areaRes, objectiveAreas)
                                            or nil
                                        CR.lastNearbyPickups = nearbyPickups
                                    end
                                    local nextMtp = (not (nearbyPickups and nearbyPickups.primary))
                                        and tdOver:FindMediumTermPickup(plan, snapshot, objectiveAreas, areaRes)
                                        or nil
                                    CR.lastMediumTermPickup = nextMtp
                                    local nextTarget = (nearbyPickups and nearbyPickups.primary) or nextMtp
                                    if CR.Navigation.Arrow and CR.Navigation.Arrow.SetTarget and tdOver then
                                        local cleanTitle2 = cleanTitle
                                        local aSub2, aInArea2 = subtitle, inAreaText
                                        if first and first.kind == "objective" and tdOver.BuildArrowObjectiveText then
                                            local aTitle2
                                            aTitle2, aSub2, aInArea2 = tdOver:BuildArrowObjectiveText(first, plan, snapshot, areaRes, nearbyPickups, nextMtp)
                                            cleanTitle2 = tostring(aTitle2 or cleanTitle):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
                                        elseif first and (first.kind == "pickup" or first.kind == "turnin") then
                                            local baseSub2 = (areaRes and areaRes.label) and (details and (areaRes.label .. "\n" .. details) or areaRes.label) or details
                                            local ovArrowLine2 = tdOver.FormatOverlayArrowLine and tdOver:FormatOverlayArrowLine(nearbyPickups, nextMtp) or nil
                                            if ovArrowLine2 then
                                                aSub2 = (baseSub2 and baseSub2 ~= "") and (baseSub2 .. "\n" .. ovArrowLine2) or ovArrowLine2
                                            else
                                                aSub2 = baseSub2
                                            end
                                            if tdOver.FilterRedundantDetail then
                                                aSub2 = tdOver:FilterRedundantDetail(cleanTitle2, aSub2)
                                            end
                                        end
                                        local curPoly = (CR.Navigation.MapLines and CR.Navigation.MapLines.rawPoints and #CR.Navigation.MapLines.rawPoints >= 3)
                                            and CR.Navigation.MapLines.rawPoints or polyline
                                        CR.Navigation.Arrow:SetTarget({
                                            pos = steerPos,
                                            polyline = curPoly,
                                            title = cleanTitle2,
                                            subtitle = aSub2,
                                            inAreaText = aInArea2,
                                            travelMode = legKind,
                                            hasRealFlightPath = hasRealFlightPath,
                                            spellID = activeLeg and activeLeg.spellID or nil,
                                            itemID = activeLeg and activeLeg.itemID or nil,
                                            nodeKind = (not isTravelPhase) and first and first.kind or nil,
                                            suppressed = suppress,
                                            isSmartPath = (curPoly ~= polyline) or hasSmartPath,
                                            awaitingSmartPath = false,
                                        })
                                    end
                                    if tdOver.RefreshObjectiveDetailsOnly then
                                        tdOver:RefreshObjectiveDetailsOnly(plan, snapshot)
                                    end
                                    if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.UpdateActiveHighlights then
                                        CR.Automation.RouteQuestTracker:UpdateActiveHighlights(plan, snapshot)
                                    end
                                    if nextTarget and nextTarget.loc and nextTarget.questID ~= target.questID then
                                        local nextBadge = nextTarget.badge or ((nextTarget.kind == "turnin") and "?" or "!")
                                        local nextTitle = formatOverlayTitle(nextTarget)
                                        local nextPts = (oraOver.GetGroundPolyline and oraOver:GetGroundPolyline(snapshot.position, nextTarget.loc, snapshot))
                                            or { snapshot.position, nextTarget.loc }
                                        if CR.Navigation.MapLines and CR.Navigation.MapLines.SetOverlayRoute then
                                            local nextArea = buildOverlayArea(nextTarget)
                                            local nextMarker = (not nextArea) and {
                                                pos = nextTarget.loc,
                                                title = nextTitle,
                                                kind = "pickup_overlay",
                                                badge = nextBadge,
                                                ringOnly = true,
                                            } or nil
                                            CR.Navigation.MapLines:SetOverlayRoute(nextPts, nextMarker, "pickup_overlay", nil, nextArea)
                                            if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
                                                CR.Navigation.Arrow:SetOverlayTarget({ pos = nextTarget.loc, polyline = nextPts })
                                            end
                                            requestOverlay(nextTarget, depth + 1, nextArea or false)
                                        else
                                            if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
                                                CR.Navigation.Arrow:SetOverlayTarget({ pos = nextTarget.loc, polyline = nextPts })
                                            end
                                            requestOverlay(nextTarget, depth + 1)
                                        end
                                        return
                                    elseif not nextTarget then
                                        if CR.Navigation.MapLines and CR.Navigation.MapLines.ClearOverlayRoute then
                                            CR.Navigation.MapLines:ClearOverlayRoute()
                                        end
                                        if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
                                            CR.Navigation.Arrow:SetOverlayTarget(nil)
                                        end
                                        return
                                    end
                                end
                            end
                            if CR.Navigation.MapLines and CR.Navigation.MapLines.SetOverlayRoute then
                                local ovArea = (prebuiltArea == nil) and buildOverlayArea(target) or (prebuiltArea or nil)
                                local ovMarker = (not ovArea) and {
                                    pos = overlayDest,
                                    title = overlayTitle,
                                    kind = "pickup_overlay",
                                    badge = overlayBadge,
                                    ringOnly = true,
                                } or nil
                                CR.Navigation.MapLines:SetOverlayRoute(smartOverlay, ovMarker, "pickup_overlay", nil, ovArea)
                            end
                            if CR.Navigation.Arrow then
                                if CR.Navigation.Arrow.overlayTarget and CR.Navigation.Arrow.UpdateOverlayPolyline then
                                    CR.Navigation.Arrow:UpdateOverlayPolyline(smartOverlay)
                                elseif CR.Navigation.Arrow.SetOverlayTarget then
                                    CR.Navigation.Arrow:SetOverlayTarget({ pos = overlayDest, polyline = smartOverlay })
                                end
                            end
                        end
                    )
                end
                requestOverlay(overlayTarget, 0, initialOvArea or false)
            end
        end
        if (not isOnTaxi) and tpNav and tpNav.RequestPreviewChainPaths and tpNav.GetActiveEngineName
            and tpNav:GetActiveEngineName(curInst) == "chrononav"
            and (not CR.Config or CR.Config:Get("showPreviewChain") ~= false)
            and type(plan.orderedNodes) == "table" and #plan.orderedNodes >= 2
        then
            local previewReqs = {}
            local prevPos = steerPos
            local wPlayerPrev = (net and net.ToWorldPos and net:ToWorldPos(snapshot.position)) or snapshot.position
            local maxScan = math.min(#plan.orderedNodes, 12)
            for idx = 2, maxScan do
                if #previewReqs >= 3 then break end
                local node = plan.orderedNodes[idx]
                local loc = node and PrimaryLoc(node, plan, snapshot) or nil
                if loc then
                    local wPrev = (net and net.ToWorldPos and net:ToWorldPos(prevPos)) or prevPos
                    local wLoc = (net and net.ToWorldPos and net:ToWorldPos(loc)) or loc
                    if wPrev and wLoc and type(wPrev.x) == "number" and type(wLoc.x) == "number" then
                        local pInst = wPrev.instanceID or curInst
                        local lInst = wLoc.instanceID or curInst
                        local withinPlayerCap = true
                        if wPlayerPrev and type(wPlayerPrev.x) == "number" and type(wPlayerPrev.y) == "number" then
                            local dxP = wLoc.x - wPlayerPrev.x
                            local dyP = wLoc.y - wPlayerPrev.y
                            withinPlayerCap = (dxP * dxP + dyP * dyP) <= (900 * 900)
                        end
                        if pInst == curInst and lInst == curInst and withinPlayerCap then
                            local dx = wLoc.x - wPrev.x
                            local dy = wLoc.y - wPrev.y
                            if (dx * dx + dy * dy) >= 625 then
                                previewReqs[#previewReqs + 1] = {
                                    idx = #previewReqs + 1,
                                    fromPos = prevPos,
                                    toPos = loc,
                                    instanceID = curInst,
                                }
                                prevPos = loc
                            end
                        end
                    end
                end
            end
            if #previewReqs > 0 then
                local previewLegs = {}
                local inSyncPreviewSetup = true
                tpNav:RequestPreviewChainPaths(previewReqs, snapshot, function(legIdx, smartPts)
                    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (CR.lastSnapshot and CR.lastSnapshot.onTaxi == true) then
                        return
                    end
                    if EventBus._lastSteerKey ~= steerKey or type(smartPts) ~= "table" or #smartPts < 2 then
                        return
                    end
                    previewLegs[legIdx] = { points = smartPts }
                    if not inSyncPreviewSetup and CR.Navigation.MapLines and CR.Navigation.MapLines.SetPreviewLegs then
                        CR.Navigation.MapLines:SetPreviewLegs(previewLegs)
                    end
                end)
                inSyncPreviewSetup = false
                if next(previewLegs) ~= nil and CR.Navigation.MapLines and CR.Navigation.MapLines.SetPreviewLegs then
                    CR.Navigation.MapLines:SetPreviewLegs(previewLegs, true)
                end
            elseif CR.Navigation.MapLines and CR.Navigation.MapLines.ClearPreviewLegs then
                CR.Navigation.MapLines:ClearPreviewLegs(true)
            end
        elseif CR.Navigation.MapLines and CR.Navigation.MapLines.ClearPreviewLegs then
            CR.Navigation.MapLines:ClearPreviewLegs(true)
        end
        deferBatch = (((CR.ClockMs and CR.ClockMs()) or 0) - dispatchStartMs) >= 1.5
        if mlBatch and mlBatch.EndBatch then mlBatch:EndBatch(deferBatch) end
    else
        CR.lastAreaRes = nil
        CR.lastNearbyPickups = nil
        CR.lastMediumTermPickup = nil
        self._lastSteerKey = nil
        self._lastSteerNodeID = nil
        self._lastAreasKey = nil
        self._lastAreasResult = nil
        self._lastOverlayAreaKey = nil
        self._lastOverlayAreaResult = nil
        if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
            CR.Navigation.TerrainPathfinder:Cancel()
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.ClearPreviewLegs then CR.Navigation.MapLines:ClearPreviewLegs(true) end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.Clear then CR.Navigation.MapLines:Clear() end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.Clear then CR.Navigation.Arrow:Clear() end
    end

    if first and journey and CR.Solver and CR.Solver.HorizonOrchestrator and CR.Solver.HorizonOrchestrator.UpdateTransitArc then
        CR.Solver.HorizonOrchestrator:UpdateTransitArc(plan, first, targetLoc, snapshot, journey, CR.Navigation and CR.Navigation.TravelOracle)
    elseif type(plan) == "table" and not first then
        plan.activeJourneyCommitment = nil
    end
    CR.activeJourney = journey
    CR.activeLegIdx = activeLegIdx
    if CR.Config and CR.Config.SaveCommittedPlan and plan and plan.modeSignature and not plan.noDungeonSelected and not plan._isJitHead then
        if self.ScheduleSessionSave then
            self:ScheduleSessionSave(1.5)
        elseif self.SaveSessionState then
            self:SaveSessionState()
        else
            CR.Config:SaveCommittedPlan(plan)
        end
    end
    self._dispatchTailSeq = (self._dispatchTailSeq or 0) + 1
    local tailSeq = self._dispatchTailSeq
    local function runUITail()
        if not skipWatchSync and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnPlanUpdated then
            local rt0, rm0 = prof and prof:Begin("RouteQuestTracker:OnPlanUpdated")
            CR.Automation.RouteQuestTracker:OnPlanUpdated(plan, snapshot)
            if prof and rt0 then prof:End("RouteQuestTracker:OnPlanUpdated", rt0, rm0) end
        elseif CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.UpdateActiveHighlights then
            CR.Automation.RouteQuestTracker:UpdateActiveHighlights(plan, snapshot)
        end
        if CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
            CR.UI.TrackerDock:Refresh(plan, journey, activeLegIdx)
        end
        if CR.UI and CR.UI.TaxiHighlight and CR.UI.TaxiHighlight.Refresh then
            local taxiShown = (_G.TaxiFrame and _G.TaxiFrame.IsShown and _G.TaxiFrame:IsShown() == true)
            local fmShown = (_G.FlightMapFrame and _G.FlightMapFrame.IsShown and _G.FlightMapFrame:IsShown() == true)
            if taxiShown or fmShown then
                CR.UI.TaxiHighlight:Refresh()
            end
        end
    end
    local elapsedDispatch = ((CR.ClockMs and CR.ClockMs()) or 0) - dispatchStartMs
    if CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive
        and _G.C_Timer and type(_G.C_Timer.After) == "function"
        and elapsedDispatch >= 1.5
    then
        _G.C_Timer.After(deferBatch and 0.016 or 0, function()
            if tailSeq == EventBus._dispatchTailSeq and CR.currentPlan == plan then
                runUITail()
            end
        end)
    else
        runUITail()
    end
    self._lastOverlapPlan = plan
    self._lastOverlapGroupSig = ComputeOverlapGroupSignature(plan, snapshot, areaRes)
    if self.activeJob == nil and not self._stageInFlight and not self._finishPlanPending and self._calcInFlight and NotifyCalculatingProgress then
        NotifyCalculatingProgress(false, 1.0)
    end
    self._inDispatchPlan = false
    if prof and dt0 then
        prof:End("EventBus:DispatchPlan", dt0, dm0, (opts and opts.reason) or self.lastReason)
    end
end

local FinalizeSolvedPlan

function EventBus:ScheduleSessionSave(delay)
    local sched = CR.BackgroundScheduler
    if sched and sched._onUpdateActive and _G.C_Timer and type(_G.C_Timer.After) == "function" then
        if self._sessionSavePending then return end
        self._sessionSavePending = true
        _G.C_Timer.After(delay or 1.5, function()
            if not self._sessionSavePending then return end
            self._sessionSavePending = nil
            self:SaveSessionState()
        end)
        return
    end
    self._sessionSavePending = nil
    self:SaveSessionState()
end

function EventBus:SaveSessionState()
    self._sessionSavePending = nil
    if not CR.Config or not CR.Config.SaveSessionState then return end
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("EventBus:SaveSessionState")
    CR.Config:Init()
    local plan = CR.currentPlan
    if plan and plan.modeSignature and not plan.noDungeonSelected and not plan._isJitHead and CR.Config.SaveCommittedPlan then
        CR.Config:SaveCommittedPlan(plan)
    end
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    local cj = oracle and oracle._committedJourney or nil
    local cjCopy = nil
    if type(cj) == "table" and cj.targetKey then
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
    CR.Config:SaveSessionState({
        savedAt = (_G.time and _G.time()) or 0,
        modeSignature = plan and plan.modeSignature or nil,
        originInstanceID = plan and plan.originInstanceID or nil,
        committedJourney = cjCopy,
        lastSteerNodeID = self._lastSteerNodeID,
        lastQuestBagSig = self._lastQuestBagSig,
        lastQuestObjSig = self._lastQuestObjSig,
        lastQuestObjFinSig = self._lastQuestObjFinSig,
        uiState = {
            dungeonBannerDismissed = (CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar._dismissed == true) or false,
            vendorBannerDismissed = (CR.UI and CR.UI.VendorAlertBar and CR.UI.VendorAlertBar._dismissed == true) or false,
        },
    })
    if CR.Config.SyncTimedQuests and CR.lastSnapshot and CR.lastSnapshot.activeQuests then
        CR.Config:SyncTimedQuests(CR.lastSnapshot.activeQuests)
    end
    if prof and t0 then
        prof:End("EventBus:SaveSessionState", t0, m0)
    end
end

function EventBus:TryRestoreSavedState(snapshot)
    if not CR.Config or not CR.Config.GetCommittedPlan then return false end
    CR.Config:Init()
    local sess = CR.Config.GetSessionState and CR.Config:GetSessionState() or nil
    local savedPlan = CR.Config:GetCommittedPlan()

    -- Restore UI banner dismissals regardless of whether plan itself can be restored
    if sess and type(sess.uiState) == "table" then
        if CR.UI and CR.UI.DungeonRecommendBar and sess.uiState.dungeonBannerDismissed ~= nil then
            CR.UI.DungeonRecommendBar._dismissed = sess.uiState.dungeonBannerDismissed == true
        end
        if CR.UI and CR.UI.VendorAlertBar and sess.uiState.vendorBannerDismissed ~= nil then
            CR.UI.VendorAlertBar._dismissed = sess.uiState.vendorBannerDismissed == true
        end
    end

    -- Hydrate persisted quest timers if live snapshot didn't carry them yet
    local nowEpoch = (_G.time and _G.time()) or nil
    local nowMono = (_G.GetTime and _G.GetTime()) or nil
    local persistedTimers = CR.Config.charDb and CR.Config.charDb.timedQuests
    if type(persistedTimers) == "table" and snapshot and type(snapshot.activeQuests) == "table" and nowEpoch then
        for qID, tInfo in pairs(persistedTimers) do
            local aq = snapshot.activeQuests[qID]
            if aq and type(tInfo) == "table" and type(tInfo.deadlineEpoch) == "number" and tInfo.deadlineEpoch > nowEpoch then
                if type(aq.deadlineEpoch) ~= "number" and type(aq.timeLeft) ~= "number" then
                    local rem = math.max(0, tInfo.deadlineEpoch - nowEpoch)
                    aq.timeLeft = rem
                    aq.timeTotal = tInfo.totalSeconds
                    aq.deadlineEpoch = tInfo.deadlineEpoch
                    aq.deadlineMono = (type(nowMono) == "number") and (nowMono + rem) or nil
                end
            end
        end
    end

    -- Restore committed travel journey if same continent instance
    local posInst = (snapshot and snapshot.position and snapshot.position.instanceID) or 1
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    if sess and type(sess.committedJourney) == "table" and oracle and oracle._committedJourney == nil then
        local cj = sess.committedJourney
        local cjInst = cj.lastFromPos and cj.lastFromPos.instanceID
        if cjInst == nil or cjInst == posInst then
            oracle._committedJourney = cj
        end
    end

    if not savedPlan or type(savedPlan.orderedNodes) ~= "table" or #savedPlan.orderedNodes == 0 then
        return false
    end
    if snapshot and snapshot.isDeadOrGhost then
        return false
    end
    if savedPlan.originInstanceID and savedPlan.originInstanceID ~= posInst then
        return false
    end
    local rs = CR.Solver and CR.Solver.RouteSolver
    if not rs or type(rs.ComputeModeSignature) ~= "function" then
        return false
    end
    local pMode = CR.Config:Get("mode")
    local pAutoID, pAutoKind = nil, nil
    if pMode == "auto" and CR.Config.GetAutoPriorityQuestID then
        pAutoID, pAutoKind = CR.Config:GetAutoPriorityQuestID(snapshot)
    end
    local cfg = {
        mode = pMode,
        autoPreset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, CR.Config:Get("autoPreset"))) or CR.Config:Get("autoPreset"),
        targetSubMode = CR.Config:Get("targetSubMode"),
        selectedDungeonID = CR.Config:Get("selectedDungeonID"),
        reputationFactionID = CR.Config:Get("reputationFactionID"),
        preferredStartZoneID = (CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone()) or nil,
        targetQuests = CR.Config:GetTargetQuests(),
        autoPriorityQuestID = pAutoID,
        autoPriorityKind = pAutoKind,
        detourRatio = CR.Config:Get("detourRatio"),
        solverBudgetMs = CR.Config:Get("solverBudgetMs"),
        solverPolicy = CR.Config:Get("solverPolicy"),
        includeProfessions = CR.Config:Get("includeProfessions") == true,
        classQuestRouteMode = (CR.Config.charDb and CR.Config.charDb.classQuestRouteMode) or "interleave",
    }
    local curModeSig = rs:ComputeModeSignature(cfg)
    if savedPlan.modeSignature ~= curModeSig then
        return false
    end

    -- Reject instant restore if player picked up a quest that wasn't in the saved activeQuestIDs
    if type(savedPlan.activeQuestIDs) == "table" and snapshot and type(snapshot.activeQuests) == "table" then
        local savedActSet = {}
        for _, qID in ipairs(savedPlan.activeQuestIDs) do
            if type(qID) == "number" then savedActSet[qID] = true end
        end
        for qID in pairs(snapshot.activeQuests) do
            if type(qID) == "number" and qID > 0 and not savedActSet[qID] then
                return false
            end
        end
    end

    local graph = self:GetOrBuildGraph(snapshot)
    if not graph or type(graph.nodes) ~= "table" then
        return false
    end
    local lc = CR.Graph and CR.Graph.LiveCollapse
    if not lc then return false end
    local skippedQuests, skippedNodes, skippedActiveQuests = CR.Config:GetSkippedLookup(snapshot and snapshot.activeQuests)
    local collapsed = lc:Collapse(graph, snapshot, {
        autoPriorityQuestID = pAutoID,
        allowRepeatable = (pMode == "auto" and cfg.autoPreset == "reputation"),
        allowPvPQuests = (cfg and cfg.includePvPQuests == true) or false,
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
        skippedActiveQuests = skippedActiveQuests,
    })
    local nodeStates = collapsed and collapsed.nodeStates or {}
    local function isSkipped(id, qID)
        return (id and skippedNodes[id] == true)
            or (qID and (skippedQuests[qID] == true or skippedActiveQuests[qID] == true))
    end

    local hydrated = {}
    for _, sn in ipairs(savedPlan.orderedNodes) do
        if sn and sn.id and not isSkipped(sn.id, sn.questID) then
            if sn.kind == "objective" and type(sn.objectiveIndices) == "table" and #sn.objectiveIndices > 1 then
                local remIndices = {}
                local mergedLocs = {}
                local seenLoc = {}
                local baseNode = nil
                for _, idx in ipairs(sn.objectiveIndices) do
                    local nid = "obj:" .. tostring(sn.questID) .. ":" .. tostring(idx)
                    local gn = graph.nodes[nid]
                    local st = nodeStates[nid]
                    if gn and not isSkipped(nid, sn.questID) and st and st.status ~= "done" and st.status ~= "skipped" then
                        remIndices[#remIndices + 1] = idx
                        if not baseNode then baseNode = gn end
                        for _, loc in ipairs(gn.locations or {}) do
                            local lk = tostring(loc.uiMapID or 0) .. ":" .. tostring(loc.x or 0) .. ":" .. tostring(loc.y or 0)
                            if not seenLoc[lk] then
                                seenLoc[lk] = true
                                mergedLocs[#mergedLocs + 1] = loc
                            end
                        end
                    end
                end
                if #remIndices > 0 and baseNode then
                    local clone = {}
                    for k, v in pairs(baseNode) do clone[k] = v end
                    clone.objectiveIndices = remIndices
                    clone.locations = mergedLocs
                    clone.mergedCount = #remIndices
                    hydrated[#hydrated + 1] = clone
                end
            else
                local gn = graph.nodes[sn.id]
                local st = nodeStates[sn.id]
                if gn and st and st.status ~= "done" and st.status ~= "skipped" then
                    hydrated[#hydrated + 1] = gn
                end
            end
        end
    end

    if #hydrated == 0 then
        return false
    end

    local timedAlert = nil
    if rs.EnforceTimedQuestDeadlines then
        hydrated, timedAlert = rs:EnforceTimedQuestDeadlines(hydrated, snapshot and snapshot.position, collapsed, snapshot, oracle, {
            skippedQuests = skippedQuests,
            skippedNodes = skippedNodes,
            skippedActiveQuests = skippedActiveQuests,
        })
    end

    local activeList = {}
    if snapshot and type(snapshot.activeQuests) == "table" then
        for qID in pairs(snapshot.activeQuests) do
            if type(qID) == "number" and qID > 0 then activeList[#activeList + 1] = qID end
        end
        table.sort(activeList)
    end
    local ho = CR.Solver and CR.Solver.HorizonOrchestrator
    local restoredPlan = {
        mode = pMode,
        preset = cfg.autoPreset,
        subMode = cfg.targetSubMode,
        modeSignature = curModeSig,
        originInstanceID = savedPlan.originInstanceID or posInst,
        graph = graph,
        collapsed = collapsed,
        orderedNodes = hydrated,
        activeQuestIDs = activeList,
        activeChapter = (ho and ho.CloneChapter and savedPlan.activeChapter) and ho:CloneChapter(savedPlan.activeChapter) or savedPlan.activeChapter,
        activeJourneyCommitment = (ho and ho.CloneTransitArc and savedPlan.activeJourneyCommitment) and ho:CloneTransitArc(savedPlan.activeJourneyCommitment) or savedPlan.activeJourneyCommitment,
        timedQuestAlert = timedAlert,
        restoredFromSave = true,
    }
    restoredPlan = FinalizeSolvedPlan(self, restoredPlan, snapshot, skippedNodes, cfg)
    self:SyncQuestieEligibilitySuppressions(restoredPlan.collapsed, snapshot)
    self:DispatchPlan(restoredPlan, snapshot)
    FlushPostBootRefreshIfNeeded(self, snapshot)
    return true
end

function EventBus:CheckTimedQuestUrgency()
    local plan = CR.currentPlan
    local snap = CR.lastSnapshot
    if not plan or not snap or type(snap.activeQuests) ~= "table" then return false end
    if self.activeJob ~= nil then return false end
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then return false end
    local qapi = CR.Compat and CR.Compat.QuestAPI
    local anyTimed = false
    for _, aq in pairs(snap.activeQuests) do
        local rem = (qapi and qapi.GetRemainingQuestTime and qapi:GetRemainingQuestTime(aq)) or (type(aq) == "table" and aq.timeLeft)
        if type(rem) == "number" and rem > 0 then
            anyTimed = true
            break
        end
    end
    if not anyTimed then return false end
    local rs = CR.Solver and CR.Solver.RouteSolver
    local ordered = plan.orderedNodes or {}
    local headQID = ordered[1] and ordered[1].questID
    if rs and rs.EnforceTimedQuestDeadlines and plan.collapsed then
        local oracle = CR.Navigation and CR.Navigation.TravelOracle
        local checked, alert = rs:EnforceTimedQuestDeadlines(ordered, snap.position, plan.collapsed, snap, oracle, nil)
        if alert and checked and checked[1] and checked[1].questID ~= headQID and checked[1].timedUrgent then
            self:MarkDirty("TIMED_QUEST_URGENT", false, 0.25)
            return true
        end
    end
    if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
        local f = CR.UI.TrackerDock.frame
        if not f or not f.IsShown or f:IsShown() then
            CR.UI.TrackerDock:Refresh(plan, CR.activeJourney, CR.activeLegIdx)
        end
    end
    return false
end

function EventBus:RefreshArrowProgressOnly(plan, snapshot)
    CR.lastSnapshot = snapshot
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local inTravel = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.isTravelPhase
    local arr = CR.Navigation and CR.Navigation.Arrow
    local td = CR.UI and CR.UI.TrackerDock
    if not first or first.kind ~= "objective" or inTravel then
        return
    end
    if td and td.RefreshObjectiveDetailsOnly then
        td:RefreshObjectiveDetailsOnly(plan, snapshot)
    end
    if arr and arr.target and arr.UpdateLabels and td and td.BuildArrowObjectiveText then
        local passNearby, passMedium = nil, nil
        if CR._lastPickupScanPlan == plan and CR._lastPickupScanFirstId == first.id then
            passNearby = CR.lastNearbyPickups or false
            passMedium = CR.lastMediumTermPickup or false
        end
        local aTitle, aSub, aInArea = td:BuildArrowObjectiveText(first, plan, snapshot, CR.lastAreaRes, passNearby, passMedium)
        if aTitle then
            arr:UpdateLabels(aTitle, aSub, aInArea)
        end
    end
end

local function FilterSkippedPlanNodes(plan, skippedNodes, skippedQuests, skippedActiveQuests)
    if not plan or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    local hasNodes = skippedNodes and next(skippedNodes) ~= nil
    local hasQuests = skippedQuests and next(skippedQuests) ~= nil
    local hasActiveQuests = skippedActiveQuests and next(skippedActiveQuests) ~= nil
    if not hasNodes and not hasQuests and not hasActiveQuests then
        return plan
    end
    local filtered = {}
    for _, node in ipairs(plan.orderedNodes) do
        local dropNode = hasNodes and skippedNodes[node.id]
        local dropQuest = (hasQuests and node.questID and skippedQuests[node.questID])
            or (hasActiveQuests and node.questID and skippedActiveQuests[node.questID])
        if node and not dropNode and not dropQuest then
            filtered[#filtered + 1] = node
        end
    end
    plan.orderedNodes = filtered
    return plan
end

function EventBus:InvalidateGraphCache()
    self._cachedGraphKey = nil
    self._cachedGraphBaseKey = nil
    self._cachedGraph = nil
    self._lastAreasKey = nil
    self._lastAreasResult = nil
    self._lastOverlayAreaKey = nil
    self._lastOverlayAreaResult = nil
    if not (opts and opts.skipWatchSync) and not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
        self._inFlightStructSig = nil
    end
end

local function ComputeProviderKey(snapshot, options)
    local parts = {}
    if CR.Providers and CR.Providers.Registry and type(CR.Providers.Registry.providers) == "table" then
        for _, p in ipairs(CR.Providers.Registry.providers) do
            if p and p.IsAvailable and p:IsAvailable(snapshot, options) then
                parts[#parts + 1] = tostring(p.name)
            end
        end
    end
    return table.concat(parts, ",")
end

local function ComputeQuestBagSignature(plan, snapshot, collectLiveObjs)
    if not plan or not plan.graph or not plan.graph.quests then
        return "", "", "", nil
    end
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local sigParts = {}
    local sigSeen = {}
    local objParts = {}
    local dtProgSeen = {}
    local questIDs = {}
    local seenQuests = {}
    local activeQuests = snapshot and snapshot.activeQuests
    local function recordDirectTurninItems(rec)
        if not (rec and rec.isDirectTurnin and lc and lc.GetBagItemCount) then return end
        local isBagOnly = lc.IsBagOnlyTurninQuest and lc:IsBagOnlyTurninQuest(rec.questID, rec)
        for _, ob in ipairs(rec.objectives or {}) do
            if type(ob.itemID) == "number" and ob.itemID > 0 then
                local have = lc:GetBagItemCount(ob.itemID, snapshot) or 0
                local need = (lc.GetRequiredItemCount and lc:GetRequiredItemCount(ob, rec)) or tonumber(ob.itemCount) or 1
                if isBagOnly then
                    local key = "db:" .. tostring(ob.itemID) .. ":" .. tostring(need)
                    if not sigSeen[key] then
                        sigSeen[key] = true
                        sigParts[#sigParts + 1] = key .. ":" .. (have >= need and "1" or "0")
                    end
                else
                    local key = "d:" .. tostring(ob.itemID) .. ":" .. tostring(need)
                    if not sigSeen[key] then
                        sigSeen[key] = true
                        local bucket = (have <= 0) and "0" or ((have >= need) and "1" or "p")
                        sigParts[#sigParts + 1] = key .. ":" .. bucket
                    end
                    local pKey = "dp:" .. tostring(ob.itemID)
                    if not dtProgSeen[pKey] then
                        dtProgSeen[pKey] = true
                        objParts[#objParts + 1] = pKey .. ":" .. tostring(math.min(have, need)) .. "/" .. tostring(need)
                    end
                end
            end
        end
    end

    for _, node in ipairs(plan.orderedNodes or {}) do
        local qID = node.questID
        if type(qID) == "number" and qID > 0 and not seenQuests[qID] then
            seenQuests[qID] = true
            questIDs[#questIDs + 1] = qID
            local rec = plan.graph.quests[qID]
            if rec and lc and lc.GetBagItemCount then
                if type(rec.starterItemID) == "number" and rec.starterItemID > 0 then
                    local key = "s:" .. tostring(rec.starterItemID)
                    if not sigSeen[key] then
                        sigSeen[key] = true
                        local have = lc:GetBagItemCount(rec.starterItemID, snapshot) or 0
                        sigParts[#sigParts + 1] = key .. ":" .. (have >= 1 and "1" or "0")
                    end
                end
                if rec.isDirectTurnin and not (activeQuests and activeQuests[qID]) then
                    recordDirectTurninItems(rec)
                elseif activeQuests and activeQuests[qID] and CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
                    and CR.Navigation.ObjectiveAreaGuidance.GetQuestRequiredSourceItems
                then
                    local reqItems, srcItemId = CR.Navigation.ObjectiveAreaGuidance:GetQuestRequiredSourceItems(qID, rec)
                    if type(reqItems) == "table" then
                        for _, rItemID in ipairs(reqItems) do
                            if type(rItemID) == "number" and rItemID > 0 and rItemID ~= srcItemId then
                                local key = "r:" .. tostring(rItemID)
                                if not sigSeen[key] then
                                    sigSeen[key] = true
                                    local have = lc:GetBagItemCount(rItemID, snapshot) or 0
                                    sigParts[#sigParts + 1] = key .. ":" .. (have >= 1 and "1" or "0")
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local pMap = snapshot and snapshot.position and snapshot.position.uiMapID
    if pMap and type(plan.graph.quests) == "table" then
        local byMap = plan.graph._directTurninsByMap
        if not byMap then
            byMap = {}
            for qID, rec in pairs(plan.graph.quests) do
                if rec and rec.isDirectTurnin then
                    local seenM = {}
                    local function addM(m)
                        if m and not seenM[m] then
                            seenM[m] = true
                            local list = byMap[m]
                            if not list then list = {}; byMap[m] = list end
                            list[#list + 1] = qID
                        end
                    end
                    addM(rec.zoneMapID)
                    if rec.finishers and rec.finishers[1] then addM(rec.finishers[1].uiMapID) end
                    if rec.starters and rec.starters[1] then addM(rec.starters[1].uiMapID) end
                    for _, ob in ipairs(rec.objectives or {}) do
                        if ob and ob.locations and ob.locations[1] then addM(ob.locations[1].uiMapID) end
                    end
                end
            end
            plan.graph._directTurninsByMap = byMap
        end
        local zoneList = byMap[pMap]
        if zoneList then
            local allowRepWatch = (CR.Config and CR.Config.Get and CR.Config:Get("autoPreset") == "reputation")
            for i = 1, #zoneList do
                local qID = zoneList[i]
                if not seenQuests[qID] and not (activeQuests and activeQuests[qID]) then
                    local rec = plan.graph.quests[qID]
                    local isPassiveBag = lc and lc.IsPassiveBagTurninQuest and lc:IsPassiveBagTurninQuest(qID, rec)
                    local skipDoneRep = rec and rec.isRepeatable == true
                        and not allowRepWatch
                        and not isPassiveBag
                        and CR.Config and CR.Config.IsRepeatableCompleted
                        and CR.Config:IsRepeatableCompleted(qID) == true
                    if rec and not skipDoneRep then
                        seenQuests[qID] = true
                        recordDirectTurninItems(rec)
                    end
                end
            end
        end
    end

    local itemSig = ""
    if #sigParts > 0 then
        table.sort(sigParts)
        itemSig = table.concat(sigParts, ",")
    end

    local finParts = {}
    local liveObjsMap = collectLiveObjs and {} or nil
    local hasLiveObjAPI = _G.C_QuestLog and type(_G.C_QuestLog.GetQuestObjectives) == "function"
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if #questIDs > 0 and snapshot and snapshot.activeQuests then
        table.sort(questIDs)
        for _, qID in ipairs(questIDs) do
            local active = snapshot.activeQuests[qID]
            if active then
                local objs = nil
                if hasLiveObjAPI and qapi and qapi.GetQuestObjectives then
                    objs = qapi:GetQuestObjectives(qID)
                    if type(objs) == "table" and #objs > 0 then
                        if liveObjsMap then
                            liveObjsMap[qID] = objs
                        end
                    else
                        objs = active.objectives
                    end
                else
                    objs = active.objectives
                end
                if type(objs) == "table" then
                    for idx, o in ipairs(objs) do
                        local f = o and o.numFulfilled or 0
                        local r = o and o.numRequired or 0
                        local done = (o and (o.finished == true or (type(r) == "number" and r > 0 and (f or 0) >= r))) == true
                        objParts[#objParts + 1] = string.format("%d:%d:%s/%s:%d",
                            qID, idx, tostring(f), tostring(r), done and 1 or 0
                        )
                        if done then
                            finParts[#finParts + 1] = tostring(qID) .. ":" .. tostring(idx)
                        end
                    end
                end
            end
        end
    end

    return itemSig, table.concat(objParts, ","), table.concat(finParts, ","), liveObjsMap
end

function EventBus:ComputeQuestBagSignature(plan, snapshot, collectLiveObjs)
    return ComputeQuestBagSignature(plan, snapshot, collectLiveObjs)
end

function EventBus:GetOrBuildGraph(snapshot, options)
    options = options or {}
    local useCache = not (options.zones or options.questIDs or options.forceRuntimeDB)
    local targets = (CR.Config and CR.Config.GetTargetQuests and CR.Config:GetTargetQuests()) or {}
    local mode = (CR.Config and CR.Config.Get and CR.Config:Get("mode")) or "auto"
    local rawPreset = (CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")) or "leveling"
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, rawPreset)) or rawPreset
    local dungeonID = (mode == "dungeon_prep" and CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")) or ""

    if useCache then
        local activeIDs = {}
        for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
            if type(qID) == "number" then activeIDs[#activeIDs + 1] = qID end
        end
        table.sort(activeIDs)
        local targetIDs = {}
        for _, qID in ipairs(targets) do
            if type(qID) == "number" then targetIDs[#targetIDs + 1] = qID end
        end
        table.sort(targetIDs)

        local isFull = (options.fullGraph == true)
            or (mode == "auto" and (preset == "completionist" or preset == "reputation" or preset == "dungeons"))
        local mapPart = isFull and "FULL" or tostring(snapshot and snapshot.position and snapshot.position.uiMapID or 0)
        local profParts = {}
        local pp = CR.Solver and CR.Solver.ProfessionPlanner
        if pp and pp.PROFESSIONS and snapshot and type(snapshot.skills) == "table" then
            for sid, pInfo in pairs(pp.PROFESSIONS) do
                local rk = snapshot.skills[sid] or snapshot.skills[pInfo.name]
                if type(rk) == "number" and rk > 0 then
                    profParts[#profParts + 1] = tostring(sid) .. ":" .. tostring(rk)
                end
            end
            table.sort(profParts)
        end
        local prefZoneID = (CR.Config and CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone()) or ""
        local baseKey = table.concat({
            tostring(snapshot and snapshot.flavor or "forever"),
            tostring(mode),
            tostring(preset),
            tostring(dungeonID),
            tostring(prefZoneID),
            mapPart,
            tostring(snapshot and snapshot.level or 1),
            tostring(snapshot and snapshot.classFile or ""),
            tostring((CR.Config and CR.Config.Get and CR.Config:Get("includeClassQuests")) ~= false),
            tostring((CR.Config and CR.Config.Get and CR.Config:Get("includeProfessions")) ~= false),
            table.concat(profParts, ","),
            ComputeProviderKey(snapshot, options),
            table.concat(targetIDs, ","),
        }, "|")
        local key = baseKey .. "|" .. table.concat(activeIDs, ",")

        local canReuse = (self._cachedGraph ~= nil)
            and (self._cachedGraphKey == key or self._cachedGraphBaseKey == baseKey)
        if canReuse and self._cachedGraphKey ~= key then
            local qs = self._cachedGraph.quests
            for _, qID in ipairs(activeIDs) do
                if not qs or not qs[qID] then
                    canReuse = false
                    break
                end
            end
        end
        if canReuse then
            self._cachedGraphKey = key
            self._lastGraphCacheHit = true
            self._lastQuestBagSig = self._lastQuestBagSig or ""
            return self._cachedGraph
        end
        local records = CR.Providers.Registry:CollectQuests(snapshot, options)
        local graph = CR.Graph.QuestGraph:New():BuildFromRecords(records)
        self._cachedGraphKey = key
        self._cachedGraphBaseKey = baseKey
        self._cachedGraph = graph
        self._lastGraphCacheHit = false
        return graph
    end

    self._lastGraphCacheHit = false
    local records = CR.Providers.Registry:CollectQuests(snapshot, options)
    return CR.Graph.QuestGraph:New():BuildFromRecords(records)
end

local function ScheduleDockRelayout(delay)
    local td = CR.UI and CR.UI.TrackerDock
    if not td then return end
    if td.ScheduleRelayout then
        td:ScheduleRelayout(delay or 0.05)
    elseif td.Relayout then
        td:Relayout()
    end
end

function EventBus:FlushDeferredAHBagScan()
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then
        self._ahBagScanDeferred = true
        return false
    end
    self._ahBagScanDeferred = nil
    self._ahDeferredTimerPending = nil
    local vr = CR.Automation and CR.Automation.VendorRouting
    if not vr or not vr.ScanBagsForAuctionItems then
        return false
    end

    local cap = CR.Compat and CR.Compat.CharacterAPI
    local hasLiveBags = (_G.C_Container and type(_G.C_Container.GetContainerNumSlots) == "function")
        or type(_G.GetContainerNumSlots) == "function"

    local snap = CR.lastSnapshot
    if snap and hasLiveBags and cap then
        if cap.GetFreeBagSlots then
            snap.freeBagSlots = cap:GetFreeBagSlots()
        end
        if cap.GetTrashInfo then
            local tc = cap:GetTrashInfo()
            snap.trashCount = tc
            snap.hasTrash = tc > 0
        end
    end

    local summary = vr:ScanBagsForAuctionItems()
    self._lastAHBagScanAt = (_G.GetTime and _G.GetTime()) or 0
    if snap then
        snap.ahSummary = summary
    end
    if vr.RefreshBagMarkers then
        vr:RefreshBagMarkers(false)
    end

    local plan = CR.currentPlan
    if plan and snap then
        local isDeadNow = snap.isDeadOrGhost or snap.isDead or snap.isGhost
            or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
        local pos = (cap and cap.GetPosition and cap:GetPosition()) or snap.position
        if not isDeadNow and vr.ShouldRefreshBanner and vr:ShouldRefreshBanner(plan, pos, snap) then
            ScheduleDockRelayout(0.05)
        end
    end
    return true
end

function EventBus:HandleBagOrDurabilityUpdate(event)
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("HandleBagOrDurabilityUpdate", true)
    local plan = CR.currentPlan
    if not plan or type(plan.orderedNodes) ~= "table" then
        self:MarkDirty(event or "BAG_UPDATE_DELAYED", false)
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "no_plan")
            prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "full_solve", ms, kb)
        end
        return "full_solve"
    end

    local cap = CR.Compat and CR.Compat.CharacterAPI
    local prevSnap = CR.lastSnapshot
    local hasLiveDur = type(_G.GetInventoryItemDurability) == "function"

    -- Combat durability fast path: avoid full 5-bag scans & signature hashing on melee hits
    if event == "UPDATE_INVENTORY_DURABILITY" and prevSnap then
        local ld, ds = prevSnap.lowestDurability, prevSnap.damagedSlots
        if hasLiveDur and cap and cap.GetDurabilityInfo then
            ld, ds = cap:GetDurabilityInfo()
        end
        local durChanged = (ld ~= prevSnap.lowestDurability) or (ds ~= prevSnap.damagedSlots)
        prevSnap.lowestDurability = ld
        prevSnap.damagedSlots = ds
        prevSnap.hasDamagedGear = (ds or 0) > 0 or (ld or 100) < 100
        if not durChanged then
            if prof and t0 then
                local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "dur_noop")
                prof:RecordEvent(event, "noop", ms, kb)
            end
            return "noop"
        end
        local vrDur = CR.Automation and CR.Automation.VendorRouting
        local critPct = (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairCriticalPct")) or 25
        local barVisible = CR.UI and CR.UI.VendorAlertBar and CR.UI.VendorAlertBar._lastVisible == true
        local detourActive = vrDur and vrDur.IsDetourActive and vrDur:IsDetourActive()
        local isDeadDur = prevSnap.isDeadOrGhost or prevSnap.isDead or prevSnap.isGhost
            or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
        if not isDeadDur and vrDur and ((ld or 100) <= math.max(50, critPct + 15) or barVisible or detourActive) then
            local pos = (cap and cap.GetPosition and cap:GetPosition()) or prevSnap.position
            prevSnap.position = pos or prevSnap.position
            if vrDur.ShouldTriggerLiveUpdate and vrDur:ShouldTriggerLiveUpdate(plan, pos, prevSnap, true) then
                local sq, sn = nil, nil
                if CR.Config and CR.Config.GetSkippedLookup then
                    sq, sn = CR.Config:GetSkippedLookup(prevSnap.activeQuests)
                end
                vrDur:InjectVendorStep(plan, prevSnap, sn)
                self.lastReason = "active_kill_promoted"
                self:DispatchPlan(plan, prevSnap, { skipWatchSync = true, reason = "vendor_fast" })
                if prof and t0 then
                    local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "vendor_fast")
                    prof:RecordEvent(event, "vendor_fast", ms, kb)
                end
                return "vendor_fast"
            elseif vrDur.ShouldRefreshBanner and vrDur:ShouldRefreshBanner(plan, pos, prevSnap) then
                ScheduleDockRelayout(0.05)
                if prof and t0 then
                    local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "vendor_banner")
                    prof:RecordEvent(event, "vendor_banner", ms, kb)
                end
                return "vendor_banner"
            end
        end
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "dur_noop")
            prof:RecordEvent(event, "noop", ms, kb)
        end
        return "noop"
    end

    local hasLiveBags = (_G.C_Container and type(_G.C_Container.GetContainerNumSlots) == "function")
        or type(_G.GetContainerNumSlots) == "function"

    if event == "BAG_UPDATE_DELAYED" and _G.InCombatLockdown and _G.InCombatLockdown() == true then
        self._combatDeferredBagCheck = true
        self._ahBagScanDeferred = true
        if CR.Automation and CR.Automation.VendorRouting then
            CR.Automation.VendorRouting._ahScanDirty = true
        end
        if prof and prof.IncCounter then prof:IncCounter("combat.deferredBagCheck") end
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "combat_deferred")
            prof:RecordEvent(event, "combat_deferred", ms, kb)
        end
        return "combat_deferred"
    end

    if event ~= "UPDATE_INVENTORY_DURABILITY" and CR.Automation and CR.Automation.VendorRouting
        and CR.Automation.VendorRouting.BumpBagEvalRevision
    then
        CR.Automation.VendorRouting:BumpBagEvalRevision()
    end

    if event == "BAG_UPDATE_DELAYED" and CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1] then
        local firstN = CR.currentPlan.orderedNodes[1]
        local rec1 = firstN.kind == "pickup" and firstN.questID and CR.currentPlan.graph and CR.currentPlan.graph.quests and CR.currentPlan.graph.quests[firstN.questID]
        if rec1 and rec1.starterItemID then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            if lc and lc.GetBagItemCount then
                local prevHave = (lc:GetBagItemCount(rec1.starterItemID, prevSnap) or 0) >= 1
                local nowHave = (lc:GetBagItemCount(rec1.starterItemID, nil) or 0) >= 1
                if (not prevHave) and nowHave then
                    local nextSnap = {}
                    if type(prevSnap) == "table" then
                        for k, v in pairs(prevSnap) do nextSnap[k] = v end
                    end
                    if type(nextSnap.bagItems) == "table" then
                        local bi = {}
                        for k, v in pairs(nextSnap.bagItems) do bi[k] = v end
                        bi[rec1.starterItemID] = 1
                        nextSnap.bagItems = bi
                    end
                    CR.lastSnapshot = nextSnap
                    self:DispatchPlan(CR.currentPlan, nextSnap, "starter_item_looted")
                end
            end
        end
    end

    local evalSnap = {}
    if type(prevSnap) == "table" then
        for k, v in pairs(prevSnap) do evalSnap[k] = v end
    end
    evalSnap.position = (cap and cap.GetPosition and cap:GetPosition()) or evalSnap.position
    if hasLiveBags and cap then
        if cap.GetTrashInfo then
            local tc = cap:GetTrashInfo()
            evalSnap.trashCount = tc
            evalSnap.hasTrash = tc > 0
        end
        if cap.GetFreeBagSlots then
            evalSnap.freeBagSlots = cap:GetFreeBagSlots()
        end
        if CR.Automation and CR.Automation.VendorRouting and CR.Automation.VendorRouting.ScanBagsForAuctionItems then
            local vrBag = CR.Automation.VendorRouting
            local inCombat = _G.InCombatLockdown and _G.InCombatLockdown() == true
            local now = (_G.GetTime and _G.GetTime()) or 0
            local autoFree = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorFreeSlots")) or 4
            local lowBagThreshold = math.max(6, autoFree + 2)
            local bagsFillingChanged = type(evalSnap.freeBagSlots) == "number"
                and evalSnap.freeBagSlots <= lowBagThreshold
                and evalSnap.freeBagSlots ~= (prevSnap and prevSnap.freeBagSlots)
            local isLiveBg = CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
            if not inCombat and (not isLiveBg or bagsFillingChanged)
                and (now == 0 or (now - (self._lastAHBagScanAt or 0)) >= 2.0 or bagsFillingChanged)
            then
                evalSnap.ahSummary = vrBag:ScanBagsForAuctionItems()
                self._lastAHBagScanAt = now
                self._ahBagScanDeferred = nil
                if vrBag.RefreshBagMarkers then
                    vrBag:RefreshBagMarkers(false)
                end
            else
                self._ahBagScanDeferred = true
                vrBag._ahScanDirty = true
                if prevSnap and prevSnap.ahSummary then
                    evalSnap.ahSummary = prevSnap.ahSummary
                end
                if not inCombat and not self._ahDeferredTimerPending and _G.C_Timer and _G.C_Timer.After then
                    self._ahDeferredTimerPending = true
                    local delay = math.max(0.25, 2.0 - (now - (self._lastAHBagScanAt or 0)))
                    _G.C_Timer.After(delay, function()
                        EventBus._ahDeferredTimerPending = nil
                        if EventBus._ahBagScanDeferred then
                            EventBus:FlushDeferredAHBagScan()
                        end
                    end)
                end
            end
        end
    end
    if hasLiveDur and cap and cap.GetDurabilityInfo then
        local ld, ds = cap:GetDurabilityInfo()
        evalSnap.lowestDurability = ld
        evalSnap.damagedSlots = ds
        evalSnap.hasDamagedGear = (ds or 0) > 0 or (ld or 100) < 100
    end

    -- Check if any quest-related item or active quest objective changed count/completion
    local newBagSig, newObjSig, newFinSig, liveObjsMap = ComputeQuestBagSignature(plan, evalSnap, true)
    local samePlanSig = (self._lastQuestSigPlan == nil or self._lastQuestSigPlan == plan)
    if samePlanSig and ((self._lastQuestBagSig ~= nil and newBagSig ~= self._lastQuestBagSig)
        or (self._lastQuestObjFinSig ~= nil and newFinSig ~= self._lastQuestObjFinSig))
    then
        self._lastQuestSigPlan = plan
        self._lastQuestBagSig = newBagSig
        self._lastQuestObjSig = newObjSig
        self._lastQuestObjFinSig = newFinSig
        self._lastAreasKey = nil
        self._lastAreasResult = nil
        if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
            CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
        end
        self:MarkDirty("bag_quest_item", false)
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "quest_item")
            prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "full_solve", ms, kb)
        end
        return "full_solve"
    end
    if samePlanSig and self._lastQuestObjSig ~= nil and newObjSig ~= self._lastQuestObjSig then
        if prevSnap and type(prevSnap.activeQuests) == "table" and type(evalSnap.activeQuests) == "table" then
            for qID, eq in pairs(evalSnap.activeQuests) do
                if prevSnap.activeQuests[qID] and eq then
                    local nextObjs = (liveObjsMap and liveObjsMap[qID]) or eq.objectives
                    if nextObjs then
                        prevSnap.activeQuests[qID].objectives = nextObjs
                        eq.objectives = nextObjs
                    end
                end
            end
        end
        if prevSnap then
            prevSnap.trashCount = evalSnap.trashCount
            prevSnap.hasTrash = evalSnap.hasTrash
            prevSnap.freeBagSlots = evalSnap.freeBagSlots
            prevSnap.ahSummary = evalSnap.ahSummary
            prevSnap.lowestDurability = evalSnap.lowestDurability
            prevSnap.damagedSlots = evalSnap.damagedSlots
            prevSnap.hasDamagedGear = evalSnap.hasDamagedGear
            if evalSnap.bagItems ~= nil then
                prevSnap.bagItems = evalSnap.bagItems
            end
        end
        local vrProg = CR.Automation and CR.Automation.VendorRouting
        local isDeadProg = evalSnap.isDeadOrGhost or evalSnap.isDead or evalSnap.isGhost
            or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
        if not isDeadProg and vrProg and vrProg.ShouldRefreshBanner and vrProg:ShouldRefreshBanner(plan, evalSnap.position, evalSnap) then
            ScheduleDockRelayout(0.05)
        end
        self._lastQuestSigPlan = plan
        self._lastQuestBagSig = newBagSig
        self._lastQuestObjSig = newObjSig
        self._lastQuestObjFinSig = newFinSig
        self:RefreshArrowProgressOnly(plan, evalSnap)
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "obj_prog")
            prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "objective_progress", ms, kb)
        end
        return "objective_progress"
    end
    self._lastQuestSigPlan = plan
    self._lastQuestBagSig = newBagSig
    self._lastQuestObjSig = newObjSig
    self._lastQuestObjFinSig = newFinSig

    if prevSnap then
        prevSnap.trashCount = evalSnap.trashCount
        prevSnap.hasTrash = evalSnap.hasTrash
        prevSnap.freeBagSlots = evalSnap.freeBagSlots
        prevSnap.ahSummary = evalSnap.ahSummary
        prevSnap.lowestDurability = evalSnap.lowestDurability
        prevSnap.damagedSlots = evalSnap.damagedSlots
        prevSnap.hasDamagedGear = evalSnap.hasDamagedGear
    end

    local vr = CR.Automation and CR.Automation.VendorRouting
    local isDeadNow = evalSnap.isDeadOrGhost or evalSnap.isDead or evalSnap.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    if not isDeadNow and vr and vr.ShouldTriggerLiveUpdate and vr:ShouldTriggerLiveUpdate(plan, evalSnap.position, evalSnap) then
        local sq, sn = nil, nil
        if CR.Config and CR.Config.GetSkippedLookup then
            sq, sn = CR.Config:GetSkippedLookup(evalSnap.activeQuests)
        end
        vr:InjectVendorStep(plan, evalSnap, sn)
        self:DispatchPlan(plan, evalSnap, { skipWatchSync = true, reason = "vendor_fast" })
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "vendor_fast")
            prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "vendor_fast", ms, kb)
        end
        return "vendor_fast"
    elseif not isDeadNow and vr and vr.ShouldRefreshBanner and vr:ShouldRefreshBanner(plan, evalSnap.position, evalSnap) then
        ScheduleDockRelayout(0.05)
        if prof and t0 then
            local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "vendor_banner")
            prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "vendor_banner", ms, kb)
        end
        return "vendor_banner"
    end

    if prof and t0 then
        local ms, kb = prof:End("HandleBagOrDurabilityUpdate", t0, m0, "noop")
        prof:RecordEvent(event or "BAG_UPDATE_DELAYED", "noop", ms, kb)
    end
    return "noop"
end

local function IsObjFinished(ob)
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if qapi and qapi.IsObjectiveDone then
        return qapi:IsObjectiveDone(ob)
    end
    if type(ob) ~= "table" then return false end
    if type(ob.numRequired) == "number" and ob.numRequired > 0 and type(ob.numFulfilled) == "number" then
        return ob.numFulfilled >= ob.numRequired
    end
    if type(ob.text) == "string" then
        local a, b = ob.text:match("(%d+)%s*/%s*(%d+)")
        local na, nb = tonumber(a), tonumber(b)
        if na and nb and nb > 0 then
            return na >= nb
        end
    end
    return ob.finished == true
end

local function ComputeStructuralQuestSig(activeQuests)
    if type(activeQuests) ~= "table" then return "" end
    local qIDs = {}
    for qID in pairs(activeQuests) do
        if type(qID) == "number" and qID > 0 then
            qIDs[#qIDs + 1] = qID
        end
    end
    table.sort(qIDs)
    local parts = {}
    for i = 1, #qIDs do
        local qID = qIDs[i]
        local q = activeQuests[qID]
        local mask = 0
        local bitVal = 1
        for _, ob in ipairs((q and q.objectives) or {}) do
            if IsObjFinished(ob) then mask = mask + bitVal end
            bitVal = bitVal * 2
        end
        parts[i] = string.format("%d:%d:%d", qID, (q and q.isComplete == true) and 1 or 0, mask)
    end
    return table.concat(parts, ";")
end

function EventBus:RefreshStepAreaBorders(plan, snapshot)
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first or first.kind ~= "objective" or not snapshot or not snapshot.position then
        return
    end
    if not (CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.BuildObjectiveAreas) then
        return
    end
    local td = CR.UI and CR.UI.TrackerDock
    local areaRes = CR.Navigation.ObjectiveAreaGuidance.Evaluate
        and CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, snapshot.position, plan.graph)
        or CR.lastAreaRes
    local steerPos = (areaRes and areaRes.target) or PrimaryLoc(first, plan) or snapshot.position
    local aTitle, aSub = nil, nil
    if td and td.BuildArrowObjectiveText then
        aTitle, aSub = td:BuildArrowObjectiveText(first, plan, snapshot, areaRes)
    end
    local cleanTitle = tostring(aTitle or first.id):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local areas = CR.Navigation.ObjectiveAreaGuidance:BuildObjectiveAreas(
        first, plan, snapshot.position, snapshot,
        { steerPos = steerPos, title = cleanTitle, subtitle = aSub }
    )
    self._lastAreasKey = nil
    self._lastAreasResult = areas or false
    if CR.Navigation.MapLines and CR.Navigation.MapLines.SetObjectiveAreas then
        CR.Navigation.MapLines:SetObjectiveAreas(areas, true)
    end
end

local function NodePairMinDistYards(nodeA, nodeB)
    if not nodeA or not nodeB then return math.huge end
    local la = nodeA.locations
    local lb = nodeB.locations
    if type(la) ~= "table" or #la == 0 or type(lb) ~= "table" or #lb == 0 then
        return math.huge
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local best = math.huge
    for _, a in ipairs(la) do
        local wa = (net and net.ToWorldPos and net:ToWorldPos(a)) or a
        local ax, ay = wa and (wa.worldX or wa.x), wa and (wa.worldY or wa.y)
        local aInst = (wa and wa.instanceID) or (a and a.instanceID) or 1
        local aMap = a and a.uiMapID
        if type(ax) == "number" and type(ay) == "number" then
            for _, b in ipairs(lb) do
                local wb = (net and net.ToWorldPos and net:ToWorldPos(b)) or b
                local bx, by = wb and (wb.worldX or wb.x), wb and (wb.worldY or wb.y)
                local bInst = (wb and wb.instanceID) or (b and b.instanceID) or 1
                local bMap = b and b.uiMapID
                if type(bx) == "number" and type(by) == "number" and aInst == bInst then
                    local sameSpace = not (wa.coordSpace == "map" or wb.coordSpace == "map") or not aMap or not bMap or aMap == bMap
                    if sameSpace then
                        local dx, dy = bx - ax, by - ay
                        if wa.coordSpace == "map" or wb.coordSpace == "map" then
                            dx, dy = dx * 50, dy * 50
                        end
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d < best then best = d end
                    end
                end
            end
        end
    end
    return best
end

function EventBus:TryIncrementalPlanAdvance(event, questID, liveActive)
    local plan = CR.currentPlan
    local snap = CR.lastSnapshot
    if not plan or not snap or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes < 2 then
        return false
    end
    if IsGhostLocked(plan, snap) then
        return false
    end
    local head = plan.orderedNodes[1]
    local nextNode = plan.orderedNodes[2]
    if not head or not nextNode or head.id == nextNode.id then
        return false
    end
    local pinnedID = (CR.Config and CR.Config.GetEffectivePinnedQuestID and CR.Config:GetEffectivePinnedQuestID(snap))
        or (CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID)
    local solver = CR.Solver and CR.Solver.RouteSolver

    -- Case A: Quest turned in or accepted at Step #1 when next step is already known and executable
    if event == "QUEST_TURNED_IN" or event == "QUEST_ACCEPTED" then
        if type(questID) ~= "number" or questID <= 0 or (pinnedID and head.questID == pinnedID) then
            return false
        end
        if event == "QUEST_TURNED_IN" and nextNode.questID == head.questID then
            return false
        end
        local matchedHead = (event == "QUEST_TURNED_IN" and head.kind == "turnin" and head.questID == questID)
            or (event == "QUEST_ACCEPTED" and head.kind == "pickup" and head.questID == questID)
        if not matchedHead then
            return false
        end
        snap.activeQuests = snap.activeQuests or {}
        snap.completedQuests = snap.completedQuests or {}
        if event ~= "UPDATE_INVENTORY_DURABILITY" and CR.Automation and CR.Automation.VendorRouting
        and CR.Automation.VendorRouting.BumpBagEvalRevision
    then
        CR.Automation.VendorRouting:BumpBagEvalRevision()
    end

    local evalSnap = {}
        for k, v in pairs(snap) do evalSnap[k] = v end
        local evalActive = {}
        for k, v in pairs(snap.activeQuests) do evalActive[k] = v end
        local evalComp = {}
        for k, v in pairs(snap.completedQuests) do evalComp[k] = v end
        evalSnap.activeQuests = evalActive
        evalSnap.completedQuests = evalComp

        if event == "QUEST_TURNED_IN" then
            if evalActive[questID] then
                evalActive[questID] = nil
                if type(evalSnap.questLogCount) == "number" and evalSnap.questLogCount > 0 then
                    evalSnap.questLogCount = evalSnap.questLogCount - 1
                end
                if type(evalSnap.freeLogSlots) == "number" then
                    evalSnap.freeLogSlots = evalSnap.freeLogSlots + 1
                end
            end
            evalComp[questID] = true
        else
            if not evalActive[questID] then
                evalActive[questID] = { questID = questID, isComplete = false, objectives = {} }
                if type(evalSnap.questLogCount) == "number" then
                    evalSnap.questLogCount = evalSnap.questLogCount + 1
                end
                if type(evalSnap.freeLogSlots) == "number" and evalSnap.freeLogSlots > 0 then
                    evalSnap.freeLogSlots = evalSnap.freeLogSlots - 1
                end
            end
        end

        local presentQuestSet = {}
        for i = 2, #plan.orderedNodes do
            local n = plan.orderedNodes[i]
            if n and n.questID then presentQuestSet[n.questID] = true end
        end

        if event == "QUEST_TURNED_IN" and solver and solver.HasUnmodeledTurninUnlocks then
            if solver:HasUnmodeledTurninUnlocks(questID, presentQuestSet, plan.graph, evalSnap, plan.collapsed) then
                return false
            end
        elseif event == "QUEST_ACCEPTED" and not presentQuestSet[questID] then
            -- If accepted quest's work isn't modeled ahead yet, only defer when continuing another <85y hub pickup/turnin
            if (nextNode.kind ~= "pickup" and nextNode.kind ~= "turnin") or NodePairMinDistYards(head, nextNode) > 85 then
                return false
            end
        end

        if solver and solver.IsNodeExecutableNow then
            if not solver:IsNodeExecutableNow(nextNode, plan.graph, evalSnap, plan.collapsed) then
                return false
            end
        else
            if nextNode.kind == "turnin" then
                local nAct = nextNode.questID and evalActive[nextNode.questID]
                if not (nAct and nAct.isComplete == true) then return false end
            elseif nextNode.kind == "pickup" then
                if not nextNode.questID or evalActive[nextNode.questID] or evalComp[nextNode.questID] then return false end
                if type(evalSnap.freeLogSlots) == "number" and evalSnap.freeLogSlots <= 0 then return false end
            else
                return false
            end
        end

        snap.activeQuests = evalActive
        snap.completedQuests = evalComp
        snap.questLogCount = evalSnap.questLogCount
        snap.freeLogSlots = evalSnap.freeLogSlots
        table.remove(plan.orderedNodes, 1)
        self._lastAreasKey = nil
        self._lastAreasResult = nil
        if not (opts and opts.skipWatchSync) and not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
        self._inFlightStructSig = nil
    end
        if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
            CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
        end
        self:DispatchPlan(plan, snap, { reason = "incremental_advance" })
        self:MarkDirty("hub_batch_consistency", false, 1.8, true)
        return true
    end

    -- Case B: Completed Step #1 objective advances directly to pre-planned Step #2 (turnin or next area objective)
    if type(liveActive) == "table" and head.kind == "objective" and head.questID then
        if pinnedID and head.questID == pinnedID then
            return false
        end
        local headLive = liveActive[head.questID]
        if not headLive or headLive.isFailed == true or headLive._transientEmptyObjs == true then
            return false
        end
        local prevHead = snap.activeQuests and snap.activeQuests[head.questID]
        if prevHead and type(prevHead.objectives) == "table" and #prevHead.objectives > 0
            and type(headLive.objectives) == "table" and #headLive.objectives == 0
            and headLive.readyForTurnIn ~= true
        then
            for _, po in ipairs(prevHead.objectives) do
                if not IsObjFinished(po) then
                    return false
                end
            end
        end
        local headDone = false
        if CR.Graph and CR.Graph.LiveCollapse and CR.Graph.LiveCollapse.IsQuestObjectiveFinished then
            local rec = plan.graph and plan.graph.quests and plan.graph.quests[head.questID]
            headDone = CR.Graph.LiveCollapse:IsQuestObjectiveFinished(head, nil, headLive, rec)
        elseif type(headLive.objectives) == "table" and #headLive.objectives > 0 then
            headDone = true
            for _, lo in ipairs(headLive.objectives) do
                if not IsObjFinished(lo) then
                    headDone = false
                    break
                end
            end
        else
            headDone = headLive.isComplete == true
        end
        if not headDone then
            return false
        end

        if event ~= "UPDATE_INVENTORY_DURABILITY" and CR.Automation and CR.Automation.VendorRouting
        and CR.Automation.VendorRouting.BumpBagEvalRevision
    then
        CR.Automation.VendorRouting:BumpBagEvalRevision()
    end

    local evalSnap = {}
        for k, v in pairs(snap) do evalSnap[k] = v end
        evalSnap.activeQuests = liveActive
        if solver and solver.IsNodeExecutableNow then
            if not solver:IsNodeExecutableNow(nextNode, plan.graph, evalSnap, plan.collapsed) then
                return false
            end
        elseif nextNode.kind ~= "objective" then
            return false
        end

        if nextNode.kind == "objective" then
            if NodePairMinDistYards(head, nextNode) > 260 then
                return false
            end
            local turninNode = plan.graph and plan.graph.nodes and plan.graph.nodes["turnin:" .. tostring(head.questID)]
            if turninNode and snap.position then
                local tDummy = { locations = { snap.position } }
                local distToTurnin = NodePairMinDistYards(turninNode, tDummy)
                if distToTurnin <= 160 then
                    local nextTurnin = plan.graph.nodes["turnin:" .. tostring(nextNode.questID)]
                    local sameHubSibling = nextTurnin ~= nil and NodesCloseEnough(turninNode, nextTurnin, 85)
                    local hasUnlockSynergy = TurninUnlocksSynergisticPickup(turninNode, nextNode, plan.graph, snap)
                    if distToTurnin <= 30 or not sameHubSibling or hasUnlockSynergy then
                        return false
                    end
                end
            end
        end

        table.remove(plan.orderedNodes, 1)
        snap.activeQuests = liveActive
        self._lastAreasKey = nil
        self._lastAreasResult = nil
        if not (opts and opts.skipWatchSync) and not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
        self._inFlightStructSig = nil
    end
        if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
            CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
        end
        self:DispatchPlan(plan, snap, { reason = "incremental_advance" })
        self:MarkDirty("area_step_consistency", false, 2.0, true)
        return true
    end

    return false
end

function EventBus:HandleQuestProgressUpdate(event)
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("HandleQuestProgressUpdate", true)
    local plan = CR.currentPlan
    local prevSnap = CR.lastSnapshot
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if not plan or not prevSnap or type(prevSnap.activeQuests) ~= "table"
        or not qapi or type(qapi.GetActiveQuests) ~= "function"
    then
        if self.timerPending or self.activeJob ~= nil or self._stageInFlight == true or self._finishPlanPending == true then
            if self.activeJob ~= nil or self._stageInFlight == true or self._finishPlanPending == true then
                self._pendingPostBootRefresh = true
                self._pendingPostBootQuestUpdate = true
            end
            if prof and t0 then
                local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "coalesced_boot")
                prof:RecordEvent(event or "QUEST_LOG_UPDATE", "noop", ms, kb)
            end
            return "noop"
        end
        self._lastAreasKey = nil
        self._lastAreasResult = nil
        if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
            CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
        end
        self:MarkDirty(event or "QUEST_LOG_UPDATE", false)
        if prof and t0 then
            local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "no_plan")
            prof:RecordEvent(event or "QUEST_LOG_UPDATE", "full_solve", ms, kb)
        end
        return "full_solve"
    end

    local liveActive = qapi:GetActiveQuests() or {}
    local prevActive = prevSnap.activeQuests
    local liveCount, prevCount = 0, 0
    for _ in pairs(liveActive) do liveCount = liveCount + 1 end
    for _ in pairs(prevActive) do prevCount = prevCount + 1 end
    if prevCount >= 2 and liveCount == 0 then
        self:MarkDirty("quest_log_transient_empty", false, 0.35)
        if prof and t0 then
            local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "deferred_empty_log")
            prof:RecordEvent(event or "QUEST_LOG_UPDATE", "deferred", ms, kb)
        end
        return "deferred"
    end
    local structuralChange = false
    local questSetChanged = false
    local questCompletedChanged = false
    local objDoneChanged = false
    local progressChange = false
    local objDoneQuests = {}
    local progressedQuestIDs = {}

    for qID in pairs(prevActive) do
        if not liveActive[qID] then
            structuralChange = true
            questSetChanged = true
            if qapi.IsQuestCompleted and qapi:IsQuestCompleted(qID) then
                self._pendingTurnedInQuests = self._pendingTurnedInQuests or {}
                self._pendingTurnedInQuests[qID] = true
            end
        end
    end
    for qID, lq in pairs(liveActive) do
        local pq = prevActive[qID]
        if not pq then
            structuralChange = true
            questSetChanged = true
            self._pendingAcceptedQuests = self._pendingAcceptedQuests or {}
            self._pendingAcceptedQuests[qID] = true
        else
            if (lq.isComplete == true) ~= (pq.isComplete == true) then
                questCompletedChanged = true
                structuralChange = true
            else
                local lobjs = lq.objectives or {}
                local pobjs = pq.objectives or {}
                if #lobjs ~= #pobjs then
                    structuralChange = true
                else
                    for oi, lo in ipairs(lobjs) do
                        local po = pobjs[oi]
                        local lDone = IsObjFinished(lo)
                        local pDone = IsObjFinished(po)
                        if lDone ~= pDone then
                            objDoneChanged = true
                            objDoneQuests[qID] = true
                        end
                        if (lo and lo.numFulfilled or 0) > (po and po.numFulfilled or 0) then
                            progressedQuestIDs[qID] = true
                        end
                        if (lo and lo.numFulfilled) ~= (po and po.numFulfilled) or (lo and lo.text) ~= (po and po.text) then
                            progressChange = true
                        end
                    end
                end
            end
        end
    end

    -- Evaluate whether a sub-objective completion still leaves Step #1 active & valid without re-solving.
    local step1ObjSubcompleted = false
    if not structuralChange and objDoneChanged then
        local first = plan.orderedNodes and plan.orderedNodes[1]
        if not first then
            structuralChange = true
        else
            for qID in pairs(objDoneQuests) do
                if first.kind == "objective" and first.questID == qID then
                    local liveQ = liveActive[qID]
                    local hasRemainingInStep = false
                    local lc = CR.Graph and CR.Graph.LiveCollapse
                    if liveQ and lc and lc.IsQuestObjectiveFinished then
                        local rec = plan.graph and plan.graph.quests and plan.graph.quests[qID]
                        hasRemainingInStep = not lc:IsQuestObjectiveFinished(first, nil, liveQ, rec)
                    else
                        local liveObjs = liveQ and liveQ.objectives or {}
                        if type(first.objectiveIndices) == "table" and #first.objectiveIndices > 0 then
                            for _, idx in ipairs(first.objectiveIndices) do
                                if liveObjs[idx] and not IsObjFinished(liveObjs[idx]) then
                                    hasRemainingInStep = true
                                    break
                                end
                            end
                        else
                            local idx = first.objectiveIndex or 1
                            if liveObjs[idx] and not IsObjFinished(liveObjs[idx]) then
                                hasRemainingInStep = true
                            end
                        end
                    end
                    if not hasRemainingInStep then
                        structuralChange = true
                        break
                    else
                        step1ObjSubcompleted = true
                    end
                end
            end
        end
    end

    if structuralChange then
        if prevSnap.inDungeonInstance == true and (questCompletedChanged or questSetChanged or objDoneChanged)
            and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
        then
            local liveSnap = {}
            for k, v in pairs(prevSnap) do liveSnap[k] = v end
            liveSnap.activeQuests = liveActive
            CR.UI.DungeonRecommendBar:RefreshInDungeonStatus(liveSnap, plan.graph)
        end
        if questCompletedChanged and not questSetChanged and self:TryIncrementalPlanAdvance(event or "QUEST_LOG_UPDATE", nil, liveActive) then
            local bagSig, objSig, finSig = ComputeQuestBagSignature(plan, prevSnap)
            self._lastQuestSigPlan = plan
            self._lastQuestBagSig = bagSig
            self._lastQuestObjSig = objSig
            self._lastQuestObjFinSig = finSig
            if prof and t0 then
                local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "incremental_advance")
                prof:RecordEvent(event or "QUEST_LOG_UPDATE", "incremental_advance", ms, kb)
            end
            return "incremental_advance"
        end
        local structSig = ComputeStructuralQuestSig(liveActive)
        local sigEvalSnap = {}
        for k, v in pairs(prevSnap) do sigEvalSnap[k] = v end
        sigEvalSnap.activeQuests = liveActive
        local bagSig, objSig, finSig = ComputeQuestBagSignature(plan, sigEvalSnap)
        self._lastQuestSigPlan = plan
        self._lastQuestBagSig = bagSig
        self._lastQuestObjSig = objSig
        self._lastQuestObjFinSig = finSig

        if structSig ~= "" and self._inFlightStructSig == structSig
            and (self.timerPending or self._stageInFlight or self.activeJob or self._finishPlanPending)
        then
            if prof and t0 then
                local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "coalesced")
                prof:RecordEvent(event or "QUEST_LOG_UPDATE", "noop", ms, kb)
            end
            return "noop"
        end
        self._inFlightStructSig = structSig

        local missingInCachedGraph = not (self._cachedGraph and self._cachedGraph.quests)
        if questSetChanged and not missingInCachedGraph then
            local qs = self._cachedGraph.quests
            for qID in pairs(liveActive) do
                if not qs[qID] then
                    missingInCachedGraph = true
                    break
                end
            end
        end
        if questSetChanged and missingInCachedGraph then
            self:InvalidateGraphCache()
            self._inFlightStructSig = structSig
        else
            self._lastAreasKey = nil
            self._lastAreasResult = nil
            if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
                CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
            end
        end
        self:MarkDirty(event or "QUEST_LOG_UPDATE", false, 0.15)
        if prof and t0 then
            local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, questCompletedChanged and "quest_complete" or "structural")
            prof:RecordEvent(event or "QUEST_LOG_UPDATE", "full_solve", ms, kb)
        end
        return "full_solve"
    end

    if progressChange or objDoneChanged then
        local prevOverlapSig = (self._lastOverlapPlan == plan and self._lastOverlapGroupSig) or ComputeOverlapGroupSignature(plan, prevSnap, CR.lastAreaRes)
        prevSnap.activeQuests = liveActive
        if objDoneChanged and prevSnap.inDungeonInstance == true
            and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
        then
            CR.UI.DungeonRecommendBar:RefreshInDungeonStatus(prevSnap, plan.graph)
        end
        local cap = CR.Compat and CR.Compat.CharacterAPI
        local livePos = (cap and cap.GetPosition and cap:GetPosition()) or prevSnap.position
        if livePos then
            prevSnap.position = livePos
        end
        local overlapInvalidated = objDoneChanged == true
        for qID in pairs(progressedQuestIDs) do
            if self:RecordRecentQuestProgress(qID, livePos) then
                overlapInvalidated = true
            end
        end

        -- Active-kill promotion: if player is actively progressing an incomplete quest in the field
        -- while Step #1 is a distant unrelated pickup (> 160y), promote that active quest immediately
        -- so the golden boundary + cyan dotted corridor activate right away.
        local first = plan.orderedNodes and plan.orderedNodes[1]
        local pinnedID = (CR.Config and CR.Config.GetEffectivePinnedQuestID and CR.Config:GetEffectivePinnedQuestID(prevSnap))
            or (CR.Config and CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID)
        if first and first.kind == "pickup"
            and plan.preset ~= "turnins" and plan.mode ~= "dungeon_prep"
            and not IsGhostLocked(plan, prevSnap)
            and not (pinnedID and first.questID == pinnedID)
            and livePos
            and MinPosToNodeLocations(livePos, first) > 160
        then
            local firstRec = first.questID and plan.graph and plan.graph.quests and plan.graph.quests[first.questID]
            local rs = CR.Solver and CR.Solver.RouteSolver
            local promoted = false
            for qID in pairs(progressedQuestIDs) do
                local lq = liveActive[qID]
                local isSkippedQ = CR.Config and CR.Config.IsQuestOrNodeSkipped
                    and CR.Config:IsQuestOrNodeSkipped(qID, nil, liveActive)
                if lq and lq.isComplete ~= true and qID ~= first.questID and not isSkippedQ then
                    local objNode, objIdx = nil, nil
                    for idx = 2, #(plan.orderedNodes or {}) do
                        local n = plan.orderedNodes[idx]
                        if n and n.kind == "objective" and n.questID == qID then
                            objNode = n
                            objIdx = idx
                            break
                        end
                    end
                    if not objNode and plan.graph and plan.graph.nodes then
                        for _, n in pairs(plan.graph.nodes) do
                            if n and n.kind == "objective" and n.questID == qID then
                                objNode = n
                                break
                            end
                        end
                    end
                    local hasOverlap = firstRec and rs and rs.ComputePickupObjectiveOverlap
                        and (rs:ComputePickupObjectiveOverlap(firstRec, objNode or { questID = qID, kind = "objective" }, plan.graph) ~= nil)
                    if not hasOverlap then
                        if not objNode then
                            local recQ = plan.graph and plan.graph.quests and plan.graph.quests[qID]
                            local objRec = recQ and recQ.objectives and recQ.objectives[1]
                            objNode = {
                                key = "obj:" .. tostring(qID) .. ":1",
                                kind = "objective",
                                questID = qID,
                                objectiveIndex = 1,
                                locations = (objRec and objRec.locations) or {},
                                label = (recQ and recQ.name) or ("Quest " .. tostring(qID)),
                            }
                        end
                        if objIdx and objIdx >= 2 and plan.orderedNodes[objIdx] == objNode then
                            table.remove(plan.orderedNodes, objIdx)
                        end
                        table.insert(plan.orderedNodes, 1, objNode)
                        promoted = true
                        break
                    end
                end
            end
            if promoted then
                self._lastAreasKey = nil
                self._lastAreasResult = nil
                local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
                if guid then
                    if guid.InvalidateCache then guid:InvalidateCache() end
                    guid._lastTargetKey = nil
                    guid._lastQuestID = nil
                end
                local bagSig, objSig, finSig = ComputeQuestBagSignature(plan, prevSnap)
                self._lastQuestSigPlan = plan
                self._lastQuestBagSig = bagSig
                self._lastQuestObjSig = objSig
                self._lastQuestObjFinSig = finSig
                self.lastReason = "active_kill_promoted"
                self:DispatchPlan(plan, prevSnap)
                if prof and t0 then
                    local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "active_kill_promoted")
                    prof:RecordEvent(event or "QUEST_LOG_UPDATE", "objective_progress_promoted", ms, kb)
                end
                return "objective_progress_promoted"
            end
        end

        local newOverlapSig = (not overlapInvalidated and self._lastOverlapPlan == plan and self._lastOverlapGroupSig ~= nil)
            and self._lastOverlapGroupSig
            or ComputeOverlapGroupSignature(plan, prevSnap, CR.lastAreaRes)
        self._lastOverlapPlan = plan
        self._lastOverlapGroupSig = newOverlapSig

        local bagSig, objSig, finSig = ComputeQuestBagSignature(plan, prevSnap)
        self._lastQuestSigPlan = plan
        self._lastQuestBagSig = bagSig
        self._lastQuestObjSig = objSig
        self._lastQuestObjFinSig = finSig
        self:RefreshArrowProgressOnly(plan, prevSnap)
        if step1ObjSubcompleted then
            local first = plan and plan.orderedNodes and plan.orderedNodes[1]
            local tMap = (first and first.locations and first.locations[1] and first.locations[1].uiMapID)
                or (prevSnap.position and prevSnap.position.uiMapID)
            if first and first.kind == "objective" and first.questID then
                local poiSig, poiPt = ComputeNativePOISig(first.questID, tMap)
                self._lastActiveNativePOISig = self._lastActiveNativePOISig or {}
                if poiSig ~= "" and NodeLocationsOnlyNativeOrEmpty(first) and poiPt then
                    first.locations = { poiPt }
                    self._lastActiveNativePOISig[first.questID] = poiSig
                end
                if CR.Navigation and CR.Navigation.MapLines
                    and type(CR.Navigation.MapLines.objectiveAreas) == "table"
                    and CR.Navigation.MapLines.objectiveAreas[1]
                    and CR.Navigation.MapLines.objectiveAreas[1].questID == first.questID
                then
                    CR.Navigation.MapLines.objectiveAreas = nil
                end
            end
            self._lastAreasKey = nil
            self._lastAreasResult = nil
            if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
                CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
            end
            if _G.C_Timer and _G.C_Timer.After then
                local snapRef, planRef = prevSnap, plan
                self._poiSubcheckSeq = (self._poiSubcheckSeq or 0) + 1
                local subSeq = self._poiSubcheckSeq
                _G.C_Timer.After(0, function()
                    if CR.currentPlan == planRef then
                        local capNow = CR.Compat and CR.Compat.CharacterAPI
                        local curPos = (capNow and capNow.GetPosition and capNow:GetPosition()) or nil
                        if curPos then snapRef.position = curPos end
                        EventBus:DispatchPlan(planRef, snapRef, { skipWatchSync = true, reason = "subcomplete_dispatch" })
                    end
                end)
                _G.C_Timer.After(0.30, function()
                    if subSeq == EventBus._poiSubcheckSeq and CR.currentPlan == planRef then
                        EventBus:HandleQuestPOIUpdate("subcomplete_poi_check", true)
                    end
                end)
            else
                if livePos then prevSnap.position = livePos end
                self:DispatchPlan(plan, prevSnap, { skipWatchSync = true, reason = "subcomplete_dispatch" })
            end
        end
        if newOverlapSig ~= prevOverlapSig then
            if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.UpdateActiveHighlights then
                CR.Automation.RouteQuestTracker:UpdateActiveHighlights(plan, prevSnap)
            end
            if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
                CR.UI.TrackerDock:Refresh(plan, CR.activeJourney, CR.activeLegIdx)
            end
        end
        if prof and t0 then
            local actDetail = objDoneChanged and "objective_subcomplete" or "progress"
            local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, actDetail)
            prof:RecordEvent(event or "QUEST_LOG_UPDATE", objDoneChanged and "objective_subcomplete" or "objective_progress", ms, kb)
        end
        return "objective_progress"
    end

    if prof and t0 then
        local ms, kb = prof:End("HandleQuestProgressUpdate", t0, m0, "noop")
        prof:RecordEvent(event or "QUEST_LOG_UPDATE", "noop", ms, kb)
    end
    return "noop"
end

function EventBus:HandleQuestPOIUpdate(event, forceCheck)
    local plan = CR.currentPlan
    local snap = CR.lastSnapshot
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first or first.kind ~= "objective" or not first.questID then
        return "noop"
    end
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local livePos = (cap and cap.GetPosition and cap:GetPosition()) or (snap and snap.position)
    local targetMap = (first.locations and first.locations[1] and first.locations[1].uiMapID)
        or (livePos and livePos.uiMapID)
    local poiSig, poiPt = ComputeNativePOISig(first.questID, targetMap)
    self._lastActiveNativePOISig = self._lastActiveNativePOISig or {}
    local prevSig = self._lastActiveNativePOISig[first.questID]
    if poiSig == "" or (poiSig == prevSig and not forceCheck) then
        return "noop"
    end
    if poiSig == prevSig then
        return "noop"
    end

    self._lastActiveNativePOISig[first.questID] = poiSig
    if poiPt and NodeLocationsOnlyNativeOrEmpty(first) then
        first.locations = { poiPt }
    end
    if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
        CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
    end
    if CR.Navigation and CR.Navigation.MapLines
        and type(CR.Navigation.MapLines.objectiveAreas) == "table"
        and CR.Navigation.MapLines.objectiveAreas[1]
        and CR.Navigation.MapLines.objectiveAreas[1].questID == first.questID
    then
        CR.Navigation.MapLines.objectiveAreas = nil
    end
    self._lastAreasKey = nil
    self._lastAreasResult = nil
    self._lastOverlayAreaKey = nil
    self._lastOverlayAreaResult = nil
    if snap and livePos then
        snap.position = livePos
    end
    if plan and snap then
        self:DispatchPlan(plan, snap, { skipWatchSync = true })
    end
    return "poi_moved"
end

local function HandleZoneExhaustion(self, plan, config)
    if not (plan and plan.preferredStartZoneExhausted == true and CR.Config and CR.Config.GetPreferredStartZone) then
        return
    end
    local oldID, oldName = CR.Config:GetPreferredStartZone()
    if not oldID then return end
    CR.Config:ClearPreferredStartZone()
    if CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.ComputeModeSignature then
        local autoCfg
        if type(config) == "table" then
            autoCfg = {}
            for k, v in pairs(config) do autoCfg[k] = v end
            autoCfg.preferredStartZoneID = nil
        else
            autoCfg = {
                mode = plan.mode or CR.Config:Get("mode"),
                autoPreset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, plan.preset or CR.Config:Get("autoPreset"))) or plan.preset or CR.Config:Get("autoPreset"),
                targetSubMode = plan.subMode or CR.Config:Get("targetSubMode"),
                selectedDungeonID = CR.Config:Get("selectedDungeonID"),
                reputationFactionID = CR.Config:Get("reputationFactionID"),
                targetQuests = CR.Config:GetTargetQuests(),
                preferredStartZoneID = nil,
            }
        end
        plan.modeSignature = CR.Solver.RouteSolver:ComputeModeSignature(autoCfg)
    end
    CR:Print("Finished quests in " .. tostring(oldName or ("zone " .. tostring(oldID))) .. " — resuming full Auto routing.")
end

local QUESTIE_LOCK_REASON_PREFIXES = {
    "prereq_all:", "prereq_any", "min_rep:", "faction", "race",
    "class", "min_level", "max_level", "exclusive", "superseded", "verified_ineligible:",
}

local function IsQuestieEligibilityLockReason(reason)
    if type(reason) ~= "string" then return false end
    for _, pref in ipairs(QUESTIE_LOCK_REASON_PREFIXES) do
        if reason == pref or reason:sub(1, #pref) == pref then
            return true
        end
    end
    return false
end

local function ApplyQuestieRuntimeSuppress(questID, reason)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return false
    end
    local okC, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
    if not okC or type(qc) ~= "table" then return false end
    if type(qc.SuppressRuntimeQuest) == "function" then
        local okS, res = pcall(qc.SuppressRuntimeQuest, questID, reason)
        return okS and res == true
    end
    if type(qc.hiddenQuests) == "table" then
        if qc.hiddenQuests[questID] == true and not (qc.runtimeHiddenQuests and qc.runtimeHiddenQuests[questID]) then
            return false
        end
        qc.runtimeHiddenQuests = qc.runtimeHiddenQuests or {}
        qc.hiddenQuests[questID] = true
        qc.runtimeHiddenQuests[questID] = tostring(reason or "runtime_suppressed")
        local okA, avail = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "AvailableQuests")
        if okA and type(avail) == "table" and type(avail.RemoveQuest) == "function" then
            pcall(avail.RemoveQuest, questID)
        else
            local okM, qMap = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieMap")
            if okM and type(qMap) == "table" and type(qMap.UnloadQuestFrames) == "function" then
                if coroutine and coroutine.running and not coroutine.running() then
                    local co = coroutine.create(function() qMap:UnloadQuestFrames(questID) end)
                    pcall(coroutine.resume, co)
                else
                    pcall(qMap.UnloadQuestFrames, qMap, questID)
                end
            end
        end
        return true
    end
    return false
end

ApplyQuestieRuntimeUnsuppress = function(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return false
    end
    local okC, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
    if not okC or type(qc) ~= "table" then return false end
    if type(qc.UnsuppressRuntimeQuest) == "function" then
        local okU, res = pcall(qc.UnsuppressRuntimeQuest, questID)
        return okU and res == true
    end
    if type(qc.runtimeHiddenQuests) == "table" and qc.runtimeHiddenQuests[questID] ~= nil then
        qc.runtimeHiddenQuests[questID] = nil
        if type(qc.hiddenQuests) == "table" then
            qc.hiddenQuests[questID] = nil
        end
        return true
    end
    return false
end

local function ClearCollapsedIneligibleLock(cqID)
    if type(cqID) ~= "number" or cqID <= 0 then return end
    local key = "pickup:" .. tostring(cqID)
    local function clearIn(col)
        local ns = col and col.nodeStates
        local st = ns and ns[key]
        if st and (st.suppressed == true or (type(st.reason) == "string" and st.reason:find("verified_ineligible", 1, true) ~= nil)) then
            ns[key] = nil
        end
    end
    if CR.currentPlan and CR.currentPlan.collapsed then
        clearIn(CR.currentPlan.collapsed)
    end
    if EventBus._lastCollapsed and EventBus._lastCollapsed ~= (CR.currentPlan and CR.currentPlan.collapsed) then
        clearIn(EventBus._lastCollapsed)
    end
end

local function ExtractNpcIDFromGUID(guid)
    if type(guid) ~= "string" then return nil end
    local npcStr = guid:match("^Creature%-[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-(%d+)%-")
        or guid:match("^Vehicle%-[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-(%d+)%-")
    return npcStr and tonumber(npcStr) or nil
end

local function CollectTrackedReps(snapshot)
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local reps = (snapshot and snapshot.reputations) or (cap and cap.GetReputations and cap:GetReputations())
    if type(reps) ~= "table" then return nil end
    local trackedList = (cap and cap.TRACKED_REP_FACTIONS) or { 576, 2747 }
    local out, hasAny = {}, false
    for _, fid in ipairs(trackedList) do
        if type(reps[fid]) == "number" then
            out[fid] = reps[fid]
            hasAny = true
        end
    end
    return hasAny and out or nil
end

local function QuestieHasAvailablePin(questID)
    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return false
    end
    local okM, qMap = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieMap")
    if not okM or type(qMap) ~= "table" or type(qMap.questIdFrames) ~= "table" then
        return false
    end
    local frames = qMap.questIdFrames[questID]
    if type(frames) ~= "table" then return false end
    for _, val in pairs(frames) do
        local f = (type(val) == "string" and _G[val]) or val
        if type(f) == "table" and type(f.data) == "table" and f.data.Type == "available" then
            return true
        end
    end
    return false
end

local function PruneSuppressedPickupsFromPlan(self, questSet)
    local plan = CR.currentPlan
    if not plan or type(plan.orderedNodes) ~= "table" or not next(questSet) then
        return false
    end
    local oldHead = plan.orderedNodes[1]
    local kept, pruned = {}, false
    for _, n in ipairs(plan.orderedNodes) do
        if n and n.kind == "pickup" and n.questID and questSet[n.questID] then
            pruned = true
        else
            kept[#kept + 1] = n
        end
    end
    if not pruned then return false end
    plan.orderedNodes = kept
    self._lastAreasKey = nil
    self._lastAreasResult = nil
    self._lastOverlayAreaKey = nil
    self._lastOverlayAreaResult = nil
    self._lastSteerKey = nil
    if CR.Navigation and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.InvalidateCache then
        CR.Navigation.ObjectiveAreaGuidance:InvalidateCache()
    end
    if CR.Config and CR.Config.SaveCommittedPlan and plan.modeSignature then
        CR.Config:SaveCommittedPlan(plan)
    end
    if oldHead ~= kept[1] and CR.lastSnapshot then
        self:DispatchPlan(plan, CR.lastSnapshot)
    elseif CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Refresh then
        CR.UI.TrackerDock:Refresh(plan, CR.activeJourney, CR.activeLegIdx)
    end
    return true
end

function EventBus:SuppressUnavailableQuest(questID, reason, npcID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    CR.Config:Init()
    local graph = (CR.currentPlan and CR.currentPlan.graph) or self._cachedGraph
    local rec = graph and graph.quests and graph.quests[questID]
    if not rec and CR.Providers and CR.Providers.PrebuiltGraph and CR.Providers.PrebuiltGraph.GetQuestRecord then
        rec = CR.Providers.PrebuiltGraph:GetQuestRecord(questID)
    end
    local snap = CR.lastSnapshot or {}
    local starterLoc = rec and rec.starters and rec.starters[1]
    local effNpcID = npcID or (starterLoc and starterLoc.npcID) or ExtractNpcIDFromGUID(_G.UnitGUID and _G.UnitGUID("npc"))
    local activeQuests = snap.activeQuests or {}
    local activeZoneQuests = {}
    local qZone = (rec and rec.zoneMapID) or (snap.position and snap.position.uiMapID)
    for aqID in pairs(activeQuests) do
        local aqRec = graph and graph.quests and graph.quests[aqID]
        if not qZone or (aqRec and aqRec.zoneMapID == qZone) then
            activeZoneQuests[#activeZoneQuests + 1] = aqID
        end
    end
    table.sort(activeZoneQuests)

    local effReason = reason or "npc_not_offered"
    if CR.Config.RecordIneligibleQuest then
        CR.Config:RecordIneligibleQuest(questID, {
            name = rec and rec.name,
            npcID = effNpcID,
            zoneMapID = qZone,
            starterPos = starterLoc,
            level = snap.level,
            race = snap.raceFile,
            classFile = snap.classFile,
            faction = snap.faction,
            reason = effReason,
            activeZoneQuests = #activeZoneQuests > 0 and activeZoneQuests or nil,
            reps = CollectTrackedReps(snap),
        })
    end
    ApplyQuestieRuntimeSuppress(questID, effReason)
    PruneSuppressedPickupsFromPlan(self, { [questID] = true })
    local qName = (rec and rec.name) or ("Quest " .. tostring(questID))
    CR:Print("Suppressed unavailable quest: " .. tostring(qName) .. " (not offered by NPC)")
    self:MarkDirty("verified_ineligible", true)
    return true
end

function EventBus:CancelPendingSilentNpcCheck()
    self._silentNpcSeq = (self._silentNpcSeq or 0) + 1
    self._pendingSilentNpc = nil
end

function EventBus:NpcHasExpectedAvailableQuest(npcID, maxDistYards)
    if type(npcID) ~= "number" or npcID <= 0 then return false end
    local graph = (CR.currentPlan and CR.currentPlan.graph) or self._cachedGraph
    if not graph or type(graph.quests) ~= "table" then return false end
    local snap = CR.lastSnapshot or {}
    local activeQuests = snap.activeQuests or {}
    local charInelig = CR.Config and CR.Config.GetCharIneligibleQuests and CR.Config:GetCharIneligibleQuests() or {}
    local lastCollapsed = self._lastCollapsed
    local planPickups = {}
    if CR.currentPlan and type(CR.currentPlan.orderedNodes) == "table" then
        for _, n in ipairs(CR.currentPlan.orderedNodes) do
            if n and n.kind == "pickup" and n.questID then
                planPickups[n.questID] = true
            end
        end
    end
    local useDist = type(maxDistYards) == "number" and maxDistYards > 0
    local playerPos = useDist and (
        (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
        or snap.position
    ) or nil
    local net = useDist and CR.Navigation and CR.Navigation.TravelNetwork or nil
    for qID, rec in pairs(graph.quests) do
        local startsAtNpc = false
        for _, loc in ipairs((type(rec) == "table" and rec.starters) or {}) do
            if loc and loc.npcID == npcID then
                local inRange = true
                if useDist and playerPos then
                    local dist = (net and net.PlanarDistance) and net:PlanarDistance(playerPos, loc) or nil
                    if type(dist) == "number" then
                        inRange = dist <= maxDistYards
                    elseif loc.uiMapID and playerPos.uiMapID and loc.uiMapID ~= playerPos.uiMapID then
                        inRange = false
                    end
                end
                if inRange then
                    startsAtNpc = true
                    break
                end
            end
        end
        if startsAtNpc and not rec.isDirectTurnin and not CR.IsQuestCompleted(qID, snap) and not activeQuests[qID] and not charInelig[qID] then
            local st = lastCollapsed and lastCollapsed.nodeStates and lastCollapsed.nodeStates["pickup:" .. tostring(qID)]
            if (st ~= nil and st.status == "ready") or planPickups[qID] == true or QuestieHasAvailablePin(qID) then
                return true
            end
        end
    end
    return false
end

local function IsAnyNpcDialogShown()
    if _G.GossipFrame and _G.GossipFrame.IsShown and _G.GossipFrame:IsShown() == true then return true end
    if _G.QuestFrame and _G.QuestFrame.IsShown and _G.QuestFrame:IsShown() == true then return true end
    if _G.MerchantFrame and _G.MerchantFrame.IsShown and _G.MerchantFrame:IsShown() == true then return true end
    if _G.ClassTrainerFrame and _G.ClassTrainerFrame.IsShown and _G.ClassTrainerFrame:IsShown() == true then return true end
    if _G.TaxiFrame and _G.TaxiFrame.IsShown and _G.TaxiFrame:IsShown() == true then return true end
    if _G.BankFrame and _G.BankFrame.IsShown and _G.BankFrame:IsShown() == true then return true end
    return false
end

function EventBus:OnSilentNpcRightClick(clickedGuid, npcID, opts)
    if type(npcID) ~= "number" or npcID <= 0 or type(clickedGuid) ~= "string" then
        return false
    end
    local qapi = CR.Compat and CR.Compat.QuestAPI
    local activeQuests = (qapi and qapi.GetActiveQuests and qapi:GetActiveQuests())
        or (CR.lastSnapshot and CR.lastSnapshot.activeQuests)
        or {}
    local activeCount = 0
    for _ in pairs(activeQuests) do activeCount = activeCount + 1 end
    local maxCap = (qapi and qapi.GetMaxQuestLogCap and qapi:GetMaxQuestLogCap()) or 40
    if activeCount >= maxCap then
        return false
    end

    self._silentNpcSeq = (self._silentNpcSeq or 0) + 1
    local seq = self._silentNpcSeq
    self._pendingSilentNpc = { seq = seq, guid = clickedGuid, npcID = npcID }

    local function evaluateSilentClick()
        if not self._pendingSilentNpc or self._pendingSilentNpc.seq ~= seq then
            return 0
        end
        self._pendingSilentNpc = nil
        if _G.InCombatLockdown and _G.InCombatLockdown() == true then
            return 0
        end
        local curTargetGuid = _G.UnitGUID and _G.UnitGUID("target")
        if curTargetGuid ~= clickedGuid then
            return 0
        end
        if IsAnyNpcDialogShown() then
            return 0
        end

        local graph = (CR.currentPlan and CR.currentPlan.graph) or self._cachedGraph
        if not graph or type(graph.quests) ~= "table" then return 0 end
        CR.Config:Init()
        local charInelig = CR.Config.GetCharIneligibleQuests and CR.Config:GetCharIneligibleQuests() or {}
        local snap = CR.lastSnapshot or {}
        local lastCollapsed = self._lastCollapsed
        local planPickups = {}
        if CR.currentPlan and type(CR.currentPlan.orderedNodes) == "table" then
            for _, n in ipairs(CR.currentPlan.orderedNodes) do
                if n and n.kind == "pickup" and n.questID then
                    planPickups[n.questID] = true
                end
            end
        end
        local liveAct = (qapi and qapi.GetActiveQuests and qapi:GetActiveQuests()) or snap.activeQuests or {}
        local suppressedSet, suppressedCount, activeZoneQuests = {}, 0, nil
        for qID, rec in pairs(graph.quests) do
            local starterLoc = nil
            for _, loc in ipairs((type(rec) == "table" and rec.starters) or {}) do
                if loc and loc.npcID == npcID then
                    starterLoc = loc
                    break
                end
            end
            if starterLoc and not rec.isDirectTurnin and not CR.IsQuestCompleted(qID, snap) and not liveAct[qID] and not charInelig[qID] then
                local st = lastCollapsed and lastCollapsed.nodeStates and lastCollapsed.nodeStates["pickup:" .. tostring(qID)]
                local crLocked = (st ~= nil and st.status == "locked")
                if not crLocked and ((st ~= nil and st.status == "ready") or planPickups[qID] == true or QuestieHasAvailablePin(qID)) then
                    if not activeZoneQuests then
                        activeZoneQuests = {}
                        local qZone = rec.zoneMapID or (snap.position and snap.position.uiMapID)
                        for aqID in pairs(liveAct) do
                            local aqRec = graph.quests[aqID]
                            if not qZone or (aqRec and aqRec.zoneMapID == qZone) then
                                activeZoneQuests[#activeZoneQuests + 1] = aqID
                            end
                        end
                        table.sort(activeZoneQuests)
                    end
                    CR.Config:RecordIneligibleQuest(qID, {
                        name = rec.name,
                        npcID = npcID,
                        zoneMapID = rec.zoneMapID or (snap.position and snap.position.uiMapID),
                        starterPos = starterLoc,
                        level = snap.level,
                        race = snap.raceFile,
                        classFile = snap.classFile,
                        faction = snap.faction,
                        reason = "npc_silent_no_quests",
                        activeZoneQuests = activeZoneQuests,
                        reps = CollectTrackedReps(snap),
                    })
                    ApplyQuestieRuntimeSuppress(qID, "npc_silent_no_quests")
                    suppressedSet[qID] = true
                    suppressedCount = suppressedCount + 1
                    CR:Print("Suppressed unavailable quest: " .. tostring(rec.name or ("Quest " .. qID)) .. " (NPC had no quests)")
                end
            end
        end
        if suppressedCount > 0 then
            PruneSuppressedPickupsFromPlan(self, suppressedSet)
            self:MarkDirty("verified_ineligible", true)
        end
        return suppressedCount
    end

    if opts and opts.immediate == true then
        return evaluateSilentClick()
    elseif _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(0.65, evaluateSilentClick)
        return true
    end
    return false
end

local function ResolveInteractNpcUnit(unit)
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        return nil, nil
    end
    if not (_G.UnitExists and _G.UnitExists(unit)) then
        return nil, nil
    end
    if _G.UnitIsDead and _G.UnitIsDead(unit) then
        return nil, nil
    end
    if (_G.UnitIsEnemy and _G.UnitIsEnemy("player", unit))
        or (_G.UnitCanAttack and _G.UnitCanAttack("player", unit))
    then
        return nil, nil
    end
    local guid = _G.UnitGUID and _G.UnitGUID(unit)
    local npcID = ExtractNpcIDFromGUID(guid)
    if not npcID then
        return nil, nil
    end
    return guid, npcID
end

function EventBus:InstallWorldInteractHook()
    local hookedAny = false
    if not self._interactUnitHooked
        and type(_G.hooksecurefunc) == "function"
        and type(_G.InteractUnit) == "function"
    then
        self._interactUnitHooked = true
        hookedAny = true
        _G.hooksecurefunc("InteractUnit", function(unit)
            local u = (type(unit) == "string" and unit ~= "") and unit or "target"
            local guid, npcID = ResolveInteractNpcUnit(u)
            if npcID and EventBus:NpcHasExpectedAvailableQuest(npcID, 35) then
                EventBus:OnSilentNpcRightClick(guid, npcID)
            end
        end)
    end
    if self._worldInteractHooked then return hookedAny end
    local wf = _G.WorldFrame
    if not wf or type(wf.HookScript) ~= "function" then
        return hookedAny
    end
    self._worldInteractHooked = true
    wf:HookScript("OnMouseDown", function(_, button)
        if button ~= "RightButton" then return end
        local guid, npcID = ResolveInteractNpcUnit("mouseover")
        if not guid then
            EventBus._rClickGuid = nil
            return
        end
        EventBus._rClickGuid = guid
        EventBus._rClickNpcID = npcID
        EventBus._rClickAt = (_G.GetTime and _G.GetTime()) or 0
        if _G.GetCursorPosition then
            EventBus._rClickX, EventBus._rClickY = _G.GetCursorPosition()
        else
            EventBus._rClickX, EventBus._rClickY = 0, 0
        end
    end)
    wf:HookScript("OnMouseUp", function(_, button)
        if button ~= "RightButton" then return end
        local guid = EventBus._rClickGuid
        local npcID = EventBus._rClickNpcID
        local startAt = EventBus._rClickAt
        local startX, startY = EventBus._rClickX or 0, EventBus._rClickY or 0
        EventBus._rClickGuid = nil
        EventBus._rClickNpcID = nil
        if not guid or not npcID or not startAt then return end
        local now = (_G.GetTime and _G.GetTime()) or 0
        if (now - startAt) > 0.45 then return end
        if _G.GetCursorPosition then
            local cx, cy = _G.GetCursorPosition()
            if math.abs((cx or 0) - startX) > 6 or math.abs((cy or 0) - startY) > 6 then
                return
            end
        end
        if EventBus:NpcHasExpectedAvailableQuest(npcID, 35) then
            EventBus:OnSilentNpcRightClick(guid, npcID)
        end
    end)
    return true
end

local function ExtractEntityFromGUID(guid)
    if type(guid) ~= "string" then return nil, nil end
    local gType, idStr
    if type(_G.strsplit) == "function" then
        gType, _, _, _, _, idStr = _G.strsplit("-", guid)
    else
        gType, idStr = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    end
    local id = tonumber(idStr)
    if not id or id <= 0 then return nil, nil end
    if gType == "Creature" or gType == "Vehicle" then
        return id, "npc"
    elseif gType == "GameObject" then
        return id, "object"
    end
    return nil, nil
end

local function IsObservedQuestItem(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return false, nil, nil end
    local snap = CR.lastSnapshot
    local plan = CR.currentPlan
    local qMap = plan and plan.graph and plan.graph.quests or nil
    if snap and type(snap.activeQuests) == "table" and qMap then
        for qID in pairs(snap.activeQuests) do
            local rec = qMap[qID]
            if rec then
                if type(rec.objectives) == "table" then
                    for idx, ob in ipairs(rec.objectives) do
                        if ob and ob.itemID == itemID then
                            return true, qID, idx
                        end
                    end
                end
                if type(rec.requiredSourceItems) == "table" then
                    for _, ri in ipairs(rec.requiredSourceItems) do
                        if ri == itemID then
                            return true, qID, nil
                        end
                    end
                end
            end
        end
    end
    if _G.C_Item and type(_G.C_Item.GetItemInfoInstant) == "function" then
        local ok, _, _, _, _, _, classID = pcall(_G.C_Item.GetItemInfoInstant, itemID)
        if ok and classID == 12 then
            return true, nil, nil
        end
    end
    if type(_G.GetItemInfo) == "function" then
        local ok, _, _, _, _, _, itemType, _, _, _, _, _, classID = pcall(_G.GetItemInfo, itemID)
        if ok and (classID == 12 or itemType == "Quest") then
            return true, nil, nil
        end
    end
    return false, nil, nil
end

local function InvalidateObservedCaches(itemID)
    local ml = CR.Navigation and CR.Navigation.MapLines
    if ml then
        if itemID and ml._itemMetaCache then ml._itemMetaCache[itemID] = nil end
        if ml._npcNameCache then ml._npcNameCache = {} end
        if ml._objNameCache then ml._objNameCache = {} end
    end
    local og = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    if og then
        if itemID and og._itemSourceCache then og._itemSourceCache[itemID] = nil end
        if og._entitySpawnCache then og._entitySpawnCache = {} end
    end
end

function EventBus:RecordTargetInteraction(sourceEvent, opts)
    local cfg = CR.Config
    if not cfg or not cfg.RecordObservedEntity then return false end
    cfg:Init()

    local cap = CR.Compat and CR.Compat.CharacterAPI
    local pos = (cap and cap.GetPosition and cap:GetPosition()) or (CR.lastSnapshot and CR.lastSnapshot.position) or nil
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (pos and net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local inst = (wPos and wPos.instanceID) or (pos and pos.instanceID) or nil
    local indoors = (_G.IsIndoors and _G.IsIndoors() == true) or false
    local subZone = (_G.GetSubZoneText and _G.GetSubZoneText()) or nil
    if type(subZone) ~= "string" or subZone == "" then subZone = nil end
    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
    local playerZ = nil
    if tp and pos and tp.UpdateTrackedPlayerZ then
        playerZ = tp:UpdateTrackedPlayerZ(pos)
    end
    if type(playerZ) ~= "number" and tp and wPos and inst and tp.GetTrackedPlayerZ then
        playerZ = tp:GetTrackedPlayerZ(wPos, inst)
    end
    local mapID = pos and pos.uiMapID or nil
    local mapX = pos and pos.mapX or (pos and pos.coordSpace == "map" and pos.x or nil)
    local mapY = pos and pos.mapY or (pos and pos.coordSpace == "map" and pos.y or nil)
    local now = (_G.GetTime and _G.GetTime()) or 0

    local anyChanged, anyZChanged = false, false

    local function recordEntityAtPlayer(eID, eKind, eName, nameOnly)
        if not eID then return false, false end
        local c, zc = cfg:RecordObservedEntity(eID, {
            isObject = (eKind == "object"),
            name = eName,
            nameOnly = nameOnly == true,
            inst = inst,
            uiMapID = mapID,
            x = wPos and wPos.x or nil,
            y = wPos and wPos.y or nil,
            mapX = mapX,
            mapY = mapY,
            z = playerZ,
            indoors = indoors,
            subZone = subZone,
        })
        if c then anyChanged = true end
        if zc then anyZChanged = true end
        return c, zc
    end

    if sourceEvent == "PLAYER_TARGET_CHANGED" then
        if not (_G.UnitExists and _G.UnitExists("target") == true) then return false end
        if _G.UnitIsPlayer and _G.UnitIsPlayer("target") == true then return false end
        local guid = _G.UnitGUID and _G.UnitGUID("target") or nil
        local eID, eKind = ExtractEntityFromGUID(guid)
        if not eID then return false end
        local tName = _G.UnitName and _G.UnitName("target") or nil
        local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
        local close = (not inCombat and _G.CheckInteractDistance and _G.CheckInteractDistance("target", 3) == true) or false
        if close then
            recordEntityAtPlayer(eID, eKind, tName, false)
        elseif type(tName) == "string" and tName ~= "" then
            local existing = cfg.GetObservedEntity and cfg:GetObservedEntity(eID, eKind == "object")
            if not existing or not existing.name then
                recordEntityAtPlayer(eID, eKind, tName, true)
            end
        end
    elseif sourceEvent == "LOOT_OPENED" then
        local num = (_G.GetNumLootItems and _G.GetNumLootItems()) or 0
        local targetGuid = _G.UnitGUID and _G.UnitGUID("target") or nil
        local targetName = _G.UnitName and _G.UnitName("target") or nil
        local recordedSrc = {}
        local learnedItems = {}
        for slot = 1, num do
            local link = _G.GetLootSlotLink and _G.GetLootSlotLink(slot) or nil
            local itemID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
            local itemName = type(link) == "string" and link:match("%[([^%]]+)%]") or nil
            local sources = {}
            if _G.GetLootSourceInfo then
                local raw = { _G.GetLootSourceInfo(slot) }
                for i = 1, #raw, 2 do
                    local sGuid = raw[i]
                    if type(sGuid) == "string" then
                        sources[#sources + 1] = sGuid
                    end
                end
            end
            if #sources == 0 and type(targetGuid) == "string" then
                sources[1] = targetGuid
            end
            local isQItem, qID, objIdx = false, nil, nil
            if itemID then
                isQItem, qID, objIdx = IsObservedQuestItem(itemID)
            end
            for _, sGuid in ipairs(sources) do
                local sID, sKind = ExtractEntityFromGUID(sGuid)
                if sID then
                    local sName = (sGuid == targetGuid and type(targetName) == "string" and targetName ~= "") and targetName or nil
                    local sKey = tostring(sKind) .. ":" .. tostring(sID)
                    if not recordedSrc[sKey] then
                        recordedSrc[sKey] = true
                        recordEntityAtPlayer(sID, sKind, sName, false)
                    end
                    if isQItem and itemID and cfg.RecordObservedItemDrop then
                        local ch = cfg:RecordObservedItemDrop(itemID, itemName, sID, sName, sKind)
                        if ch then
                            anyChanged = true
                            learnedItems[itemID] = true
                        end
                        if qID and cfg.RecordObservedQuestAnchor then
                            local qc, qzc = cfg:RecordObservedQuestAnchor(qID, "objective", {
                                objIdx = objIdx,
                                itemID = itemID,
                                npcID = (sKind == "npc" and sID or nil),
                                name = sName,
                                inst = inst,
                                m = mapID,
                                x = wPos and wPos.x or nil,
                                y = wPos and wPos.y or nil,
                                mx = mapX,
                                my = mapY,
                                z = playerZ,
                                ind = indoors,
                                subZone = subZone,
                            })
                            if qc then anyChanged = true; learnedItems[itemID] = true end
                            if qzc then anyZChanged = true end
                        end
                    end
                end
            end
        end
        for itemID in pairs(learnedItems) do
            InvalidateObservedCaches(itemID)
        end
    elseif sourceEvent == "QUEST_ACCEPTED" or sourceEvent == "QUEST_TURNED_IN" then
        local qID = opts and opts.questID
        local last = self._lastQuestNpcInfo
        if type(qID) == "number" and qID > 0 and last and (now - (last.at or -999)) <= 15 and cfg.RecordObservedQuestAnchor then
            local role = (sourceEvent == "QUEST_ACCEPTED") and "starter" or "finisher"
            local qc, qzc = cfg:RecordObservedQuestAnchor(qID, role, last)
            if qc then anyChanged = true end
            if qzc then anyZChanged = true end
        end
    else
        -- NPC interaction events: GOSSIP_SHOW, QUEST_GREETING, QUEST_DETAIL, QUEST_PROGRESS, QUEST_COMPLETE, MERCHANT_SHOW, TRAINER_SHOW, TAXIMAP_OPENED, BANKFRAME_OPENED
        local unit = nil
        local guid = nil
        if _G.UnitGUID then
            for _, u in ipairs({ "questnpc", "npc", "target" }) do
                local g = _G.UnitGUID(u)
                if type(g) == "string" and g ~= "" then
                    unit = u
                    guid = g
                    break
                end
            end
        end
        local eID, eKind = ExtractEntityFromGUID(guid)
        if eID then
            local eName = (unit and _G.UnitName and _G.UnitName(unit)) or nil
            recordEntityAtPlayer(eID, eKind, eName, false)
            local anchor = {
                npcID = (eKind == "npc" and eID or nil),
                name = eName,
                inst = inst,
                m = mapID,
                x = wPos and wPos.x or nil,
                y = wPos and wPos.y or nil,
                mx = mapX,
                my = mapY,
                z = playerZ,
                ind = indoors,
                subZone = subZone,
                at = now,
            }
            if sourceEvent == "QUEST_DETAIL" or sourceEvent == "QUEST_COMPLETE" or sourceEvent == "QUEST_GREETING" or sourceEvent == "GOSSIP_SHOW" or sourceEvent == "QUEST_PROGRESS" then
                self._lastQuestNpcInfo = anchor
            end
            if sourceEvent == "QUEST_DETAIL" and cfg.RecordObservedQuestAnchor then
                local qID = _G.GetQuestID and _G.GetQuestID()
                if type(qID) == "number" and qID > 0 then
                    local qc, qzc = cfg:RecordObservedQuestAnchor(qID, "starter", anchor)
                    if qc then anyChanged = true end
                    if qzc then anyZChanged = true end
                end
            elseif sourceEvent == "QUEST_COMPLETE" and cfg.RecordObservedQuestAnchor then
                local qID = _G.GetQuestID and _G.GetQuestID()
                if type(qID) == "number" and qID > 0 then
                    local qc, qzc = cfg:RecordObservedQuestAnchor(qID, "finisher", anchor)
                    if qc then anyChanged = true end
                    if qzc then anyZChanged = true end
                end
            end
        end
    end

    if anyChanged then
        InvalidateObservedCaches(nil)
    end
    if anyZChanged and tp and tp.ClearCache then
        tp:ClearCache()
    end
    return anyChanged
end

function EventBus:VerifyNpcQuestEligibility(event)
    self:CancelPendingSilentNpcCheck()
    local guid
    if event == "QUEST_DETAIL" or event == "QUEST_GREETING" or event == "QUEST_PROGRESS" then
        guid = (_G.UnitGUID and (_G.UnitGUID("questnpc") or _G.UnitGUID("npc") or _G.UnitGUID("target"))) or nil
    else
        guid = (_G.UnitGUID and (_G.UnitGUID("npc") or _G.UnitGUID("target"))) or nil
    end
    local npcID = ExtractNpcIDFromGUID(guid)
    if not npcID then
        return 0, 0
    end

    local now = (_G.GetTime and _G.GetTime()) or 0
    if event == "GOSSIP_SHOW" or event == "QUEST_GREETING" then
        self._lastNpcMenuNpcID = npcID
        self._lastNpcMenuAt = now
    elseif (event == "QUEST_DETAIL" or event == "QUEST_PROGRESS" or event == "MERCHANT_SHOW"
        or event == "TRAINER_SHOW" or event == "TAXIMAP_OPENED" or event == "BANKFRAME_OPENED")
        and self._lastNpcMenuNpcID == npcID and (now - (self._lastNpcMenuAt or -999)) <= 15
    then
        if event == "QUEST_DETAIL" then
            local qid = _G.GetQuestID and _G.GetQuestID()
            if type(qid) == "number" and qid > 0 and CR.Config and CR.Config.ClearIneligibleQuestForChar then
                local snap = CR.lastSnapshot or {}
                local had = CR.Config:ClearIneligibleQuestForChar(qid, {
                    lastTurnedInQuestID = self._lastTurnedInQuestID,
                    level = snap.level,
                    reason = "npc_offered_after_change",
                    reps = CollectTrackedReps(snap),
                })
                if had then
                    ApplyQuestieRuntimeUnsuppress(qid)
                    ClearCollapsedIneligibleLock(qid)
                    self:MarkDirty("verified_ineligible", true)
                    return 0, 1
                end
            end
        end
        return 0, 0
    end

    local qapi = CR.Compat and CR.Compat.QuestAPI
    local activeQuests = (qapi and qapi.GetActiveQuests and qapi:GetActiveQuests())
        or (CR.lastSnapshot and CR.lastSnapshot.activeQuests)
        or {}
    local activeCount = 0
    for _ in pairs(activeQuests) do activeCount = activeCount + 1 end
    local maxCap = (qapi and qapi.GetMaxQuestLogCap and qapi:GetMaxQuestLogCap()) or 40
    local logFull = activeCount >= maxCap

    local offeredByID, offeredByTitle = {}, {}
    local function addOffered(qid, title)
        if type(qid) == "number" and qid > 0 then
            offeredByID[qid] = true
        end
        if type(title) == "string" and title ~= "" then
            offeredByTitle[title:lower()] = true
        end
    end

    if event == "GOSSIP_SHOW" then
        if _G.C_GossipInfo and type(_G.C_GossipInfo.GetAvailableQuests) == "function" then
            local okG, list = pcall(_G.C_GossipInfo.GetAvailableQuests)
            if okG and type(list) == "table" then
                for _, entry in ipairs(list) do
                    if type(entry) == "table" then
                        addOffered(entry.questID or entry.questId, entry.title)
                    end
                end
            end
        elseif type(_G.GetGossipAvailableQuests) == "function" then
            local okG, res = pcall(function() return { _G.GetGossipAvailableQuests() } end)
            if okG and type(res) == "table" then
                for i = 1, #res do
                    if type(res[i]) == "string" and i % 7 == 1 then
                        addOffered(nil, res[i])
                    end
                end
            end
        end
        if _G.C_GossipInfo and type(_G.C_GossipInfo.GetActiveQuests) == "function" then
            local okA, listA = pcall(_G.C_GossipInfo.GetActiveQuests)
            if okA and type(listA) == "table" then
                for _, entry in ipairs(listA) do
                    if type(entry) == "table" then
                        addOffered(entry.questID or entry.questId, entry.title)
                    end
                end
            end
        elseif type(_G.GetGossipActiveQuests) == "function" then
            local okA, resA = pcall(function() return { _G.GetGossipActiveQuests() } end)
            if okA and type(resA) == "table" then
                for i = 1, #resA do
                    if type(resA[i]) == "string" and i % 6 == 1 then
                        addOffered(nil, resA[i])
                    end
                end
            end
        end
    elseif event == "QUEST_GREETING" then
        local num = (type(_G.GetNumAvailableQuests) == "function" and _G.GetNumAvailableQuests()) or 0
        for i = 1, num do
            local title = _G.GetAvailableTitle and _G.GetAvailableTitle(i)
            local qid = nil
            if type(_G.GetAvailableQuestInfo) == "function" then
                local okI, _, _, _, _, r5 = pcall(_G.GetAvailableQuestInfo, i)
                if okI and type(r5) == "number" and r5 > 0 then qid = r5 end
            end
            addOffered(qid, title)
        end
        local numAct = (type(_G.GetNumActiveQuests) == "function" and _G.GetNumActiveQuests()) or 0
        for i = 1, numAct do
            local title = _G.GetActiveTitle and _G.GetActiveTitle(i)
            local qid = (type(_G.GetActiveQuestID) == "function" and _G.GetActiveQuestID(i)) or nil
            addOffered(qid, title)
        end
    elseif event == "QUEST_DETAIL" or event == "QUEST_PROGRESS" then
        local qid = _G.GetQuestID and _G.GetQuestID()
        local title = _G.GetTitleText and _G.GetTitleText()
        addOffered(qid, title)
    end
    -- MERCHANT_SHOW, TRAINER_SHOW, TAXIMAP_OPENED, BANKFRAME_OPENED opened directly
    -- (not via GOSSIP_SHOW) mean the NPC currently offers zero available quests (empty offeredByID).

    local graph = (CR.currentPlan and CR.currentPlan.graph) or self._cachedGraph
    if not graph or type(graph.quests) ~= "table" then
        return 0, 0
    end

    CR.Config:Init()
    local charInelig = CR.Config.GetCharIneligibleQuests and CR.Config:GetCharIneligibleQuests() or {}
    local snap = CR.lastSnapshot or {}
    local lastCollapsed = self._lastCollapsed
    local planPickups = {}
    if CR.currentPlan and type(CR.currentPlan.orderedNodes) == "table" then
        for _, n in ipairs(CR.currentPlan.orderedNodes) do
            if n and n.kind == "pickup" and n.questID then
                planPickups[n.questID] = true
            end
        end
    end
    local activeZoneQuests = nil
    local readyTurninsAtNpc = {}
    for aqID, aqInfo in pairs(activeQuests) do
        if type(aqID) == "number" and aqID > 0 and ((type(aqInfo) == "table" and aqInfo.isComplete == true) or offeredByID[aqID] == true) then
            local aqRec = graph.quests[aqID]
            if aqRec and type(aqRec.finishers) == "table" then
                for _, floc in ipairs(aqRec.finishers) do
                    if floc and floc.npcID == npcID then
                        readyTurninsAtNpc[aqID] = true
                        break
                    end
                end
            end
        end
    end
    local function isPrereqGatedByReadyTurnin(candRec, candQID)
        if not candRec or next(readyTurninsAtNpc) == nil then return false end
        if type(candRec.prereqAll) == "table" then
            for _, pid in ipairs(candRec.prereqAll) do
                if readyTurninsAtNpc[pid] then return true end
            end
        end
        if type(candRec.prereqAny) == "table" then
            for _, pid in ipairs(candRec.prereqAny) do
                if readyTurninsAtNpc[pid] then return true end
            end
        end
        for tqID in pairs(readyTurninsAtNpc) do
            local tRec = graph.quests[tqID]
            if tRec and tRec.nextQuestID == candQID then return true end
            local unl = graph.unlocks and graph.unlocks[tqID]
            if type(unl) == "table" then
                for _, uid in ipairs(unl) do
                    if uid == candQID then return true end
                end
            end
        end
        return false
    end

    local suppressedCount, unsuppressedCount = 0, 0
    local suppressedSet = {}
    for qID, rec in pairs(graph.quests) do
        local startsAtNpc = false
        for _, loc in ipairs((type(rec) == "table" and rec.starters) or {}) do
            if loc and loc.npcID == npcID then
                startsAtNpc = true
                break
            end
        end
        if startsAtNpc and not CR.IsQuestCompleted(qID, snap) and not activeQuests[qID] then
            local isOffered = offeredByID[qID] == true
                or (type(rec.name) == "string" and offeredByTitle[rec.name:lower()] == true)
            if isOffered then
                if charInelig[qID] then
                    CR.Config:ClearIneligibleQuestForChar(qID, {
                        lastTurnedInQuestID = self._lastTurnedInQuestID,
                        level = snap.level,
                        reason = "npc_offered_after_change",
                        reps = CollectTrackedReps(snap),
                    })
                    ApplyQuestieRuntimeUnsuppress(qID)
                    ClearCollapsedIneligibleLock(qID)
                    unsuppressedCount = unsuppressedCount + 1
                end
            elseif not logFull and not charInelig[qID] and not rec.isDirectTurnin then
                local st = lastCollapsed and lastCollapsed.nodeStates and lastCollapsed.nodeStates["pickup:" .. tostring(qID)]
                local crLocked = (st ~= nil and st.status == "locked")
                local crThoughtEligible = (st ~= nil and st.status == "ready") or (planPickups[qID] == true)
                if not crLocked and not isPrereqGatedByReadyTurnin(rec, qID) and (crThoughtEligible or QuestieHasAvailablePin(qID)) then
                    if not activeZoneQuests then
                        activeZoneQuests = {}
                        local qZone = rec.zoneMapID or (snap.position and snap.position.uiMapID)
                        for aqID in pairs(activeQuests) do
                            local aqRec = graph.quests[aqID]
                            if not qZone or (aqRec and aqRec.zoneMapID == qZone) then
                                activeZoneQuests[#activeZoneQuests + 1] = aqID
                            end
                        end
                        table.sort(activeZoneQuests)
                    end
                    local matchedLoc = nil
                    for _, loc in ipairs((type(rec) == "table" and rec.starters) or {}) do
                        if loc and loc.npcID == npcID then
                            matchedLoc = loc
                            break
                        end
                    end
                    CR.Config:RecordIneligibleQuest(qID, {
                        name = rec.name,
                        npcID = npcID,
                        zoneMapID = rec.zoneMapID or (snap.position and snap.position.uiMapID),
                        starterPos = matchedLoc or (rec.starters and rec.starters[1]),
                        level = snap.level,
                        race = snap.raceFile,
                        classFile = snap.classFile,
                        faction = snap.faction,
                        reason = "npc_not_offered",
                        activeZoneQuests = activeZoneQuests,
                        reps = CollectTrackedReps(snap),
                    })
                    ApplyQuestieRuntimeSuppress(qID, "npc_not_offered")
                    suppressedSet[qID] = true
                    suppressedCount = suppressedCount + 1
                    CR:Print("Suppressed unavailable quest: " .. tostring(rec.name or ("Quest " .. qID)) .. " (not offered by NPC)")
                end
            end
        end
    end

    if suppressedCount > 0 then
        PruneSuppressedPickupsFromPlan(self, suppressedSet)
    end
    if suppressedCount > 0 or unsuppressedCount > 0 then
        self:MarkDirty("verified_ineligible", true)
        CR:Debug("NPC eligibility check on NPC", npcID, "suppressed=", suppressedCount, "unsuppressed=", unsuppressedCount)
    end
    return suppressedCount, unsuppressedCount
end

function EventBus:SyncQuestieEligibilitySuppressions(collapsed, snapshot)
    self._lastCollapsed = collapsed
    CR.Config:Init()
    local charInelig = CR.Config.GetCharIneligibleQuests and CR.Config:GetCharIneligibleQuests() or {}
    local quests = (collapsed and collapsed.graph and collapsed.graph.quests) or {}
    local suppressedCount, unsuppressedCount = 0, 0

    local staleDirectIDs = {}
    for qID, entry in pairs(charInelig) do
        local qRec = type(qID) == "number" and quests[qID] or nil
        local rsn = type(entry) == "table" and entry.reason or entry
        if qRec and qRec.isDirectTurnin == true and (rsn == "npc_not_offered" or rsn == "npc_silent_no_quests") then
            staleDirectIDs[#staleDirectIDs + 1] = qID
        end
    end
    for _, qID in ipairs(staleDirectIDs) do
        if CR.Config.ClearIneligibleQuestForChar then
            CR.Config:ClearIneligibleQuestForChar(qID, { reason = "direct_turnin_cleanup" })
        else
            charInelig[qID] = nil
        end
        local recDb = CR.Config.db and CR.Config.db.recordedIneligibleQuests
        if type(recDb) == "table" and type(recDb[qID]) == "table"
            and (recDb[qID].reason == "npc_not_offered" or recDb[qID].reason == "npc_silent_no_quests")
        then
            recDb[qID] = nil
        end
        ApplyQuestieRuntimeUnsuppress(qID)
        unsuppressedCount = unsuppressedCount + 1
    end

    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return 0, unsuppressedCount
    end

    for qID, entry in pairs(charInelig) do
        if type(qID) == "number" and ApplyQuestieRuntimeSuppress(qID, type(entry) == "table" and entry.reason or "npc_not_offered") then
            suppressedCount = suppressedCount + 1
        end
    end

    local okM, qMap = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieMap")
    local nodeStates = collapsed and collapsed.nodeStates
    if okM and type(qMap) == "table" and type(qMap.questIdFrames) == "table" and type(nodeStates) == "table" then
        local toSuppress = {}
        for qID, frames in pairs(qMap.questIdFrames) do
            if type(qID) == "number" and type(frames) == "table" and not charInelig[qID] then
                local hasAvailablePin = false
                for _, val in pairs(frames) do
                    local f = (type(val) == "string" and _G[val]) or val
                    if type(f) == "table" and type(f.data) == "table" and f.data.Type == "available" then
                        hasAvailablePin = true
                        break
                    end
                end
                if hasAvailablePin then
                    local st = nodeStates["pickup:" .. tostring(qID)]
                    if st and st.status == "locked" and IsQuestieEligibilityLockReason(st.reason) then
                        toSuppress[#toSuppress + 1] = { qID = qID, reason = st.reason }
                    end
                end
            end
        end
        for _, item in ipairs(toSuppress) do
            if ApplyQuestieRuntimeSuppress(item.qID, "questie_mismatch:" .. item.reason) then
                suppressedCount = suppressedCount + 1
            end
            if CR.Config.RecordQuestieMismatchTelemetry then
                local rec = quests[item.qID]
                local starterLoc = rec and rec.starters and rec.starters[1]
                CR.Config:RecordQuestieMismatchTelemetry(item.qID, {
                    name = rec and rec.name,
                    npcID = starterLoc and starterLoc.npcID,
                    zoneMapID = rec and rec.zoneMapID or (snapshot and snapshot.position and snapshot.position.uiMapID),
                    level = snapshot and snapshot.level,
                    race = snapshot and snapshot.raceFile,
                    classFile = snapshot and snapshot.classFile,
                    faction = snapshot and snapshot.faction,
                    reason = "questie_mismatch:" .. item.reason,
                    reps = CollectTrackedReps(snapshot),
                })
            end
        end
    end

    local okC, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
    if okC and type(qc) == "table" and type(qc.runtimeHiddenQuests) == "table" and type(nodeStates) == "table" then
        local toUnsuppress = {}
        for qID in pairs(qc.runtimeHiddenQuests) do
            if type(qID) == "number" and not charInelig[qID] then
                local st = nodeStates["pickup:" .. tostring(qID)]
                if st and st.status == "ready" then
                    toUnsuppress[#toUnsuppress + 1] = qID
                end
            end
        end
        for _, qID in ipairs(toUnsuppress) do
            if ApplyQuestieRuntimeUnsuppress(qID) then
                unsuppressedCount = unsuppressedCount + 1
            end
        end
    end

    return suppressedCount, unsuppressedCount
end

FinalizeSolvedPlan = function(self, plan, snapshot, skippedNodes, config)
    HandleZoneExhaustion(self, plan, config)
    local auto = CR.Automation
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    if auto and auto.VendorRouting and auto.VendorRouting.InjectVendorStep then
        plan = auto.VendorRouting:InjectVendorStep(plan, snapshot, skippedNodes)
    end
    if auto and auto.ClassTrainerRouting and auto.ClassTrainerRouting.InjectTrainerStep then
        plan = auto.ClassTrainerRouting:InjectTrainerStep(plan, snapshot, skippedNodes, oracle)
    end
    if auto and auto.HearthstoneRouting and auto.HearthstoneRouting.InjectBindStep then
        plan = auto.HearthstoneRouting:InjectBindStep(plan, snapshot, skippedNodes, oracle)
    end
    if auto and auto.LeyLineRouting and auto.LeyLineRouting.InjectLeyLineStep then
        plan = auto.LeyLineRouting:InjectLeyLineStep(plan, snapshot, skippedNodes, oracle)
    end
    if CR.Solver and CR.Solver.ProfessionPlanner and CR.Solver.ProfessionPlanner.InjectOpportunisticStep then
        plan = CR.Solver.ProfessionPlanner:InjectOpportunisticStep(plan, snapshot, skippedNodes)
    end
    if auto and auto.MapPOIRouting and auto.MapPOIRouting.InjectPOIStep then
        plan = auto.MapPOIRouting:InjectPOIStep(plan, snapshot)
    end
    if auto and auto.DeathRouting and auto.DeathRouting.InjectDeathStep then
        plan = auto.DeathRouting:InjectDeathStep(plan, snapshot, oracle)
    end
    if type(plan) == "table" and plan._partialChainCount == nil then
        plan._partialChainCount = 0
    end
    local bagSig, objSig, finSig = ComputeQuestBagSignature(plan, snapshot)
    EventBus._lastQuestSigPlan = plan
    EventBus._lastQuestBagSig = bagSig
    EventBus._lastQuestObjSig = objSig
    EventBus._lastQuestObjFinSig = finSig
    return plan
end

function EventBus:HasManualTargetWhileAutoOff(snapshot)
    local poiMod = CR.Automation and CR.Automation.MapPOIRouting
    if poiMod and poiMod.HasActivePOI and poiMod:HasActivePOI() then
        return true, "poi"
    end
    local cfg = CR.Config
    if not cfg then return false, nil end
    local mode = cfg.Get and cfg:Get("mode") or "auto"
    if mode == "target" or mode == "dungeon_prep" then
        return true, mode
    end
    local prioID = cfg.GetAutoPriorityQuestID and cfg:GetAutoPriorityQuestID(snapshot) or nil
    if prioID and snapshot and type(snapshot.activeQuests) == "table" and snapshot.activeQuests[prioID] then
        return true, "quest", prioID
    end
    return false, nil
end

function EventBus:EnterAutoOffIdle(snapshot)
    self._solvePipelineSeq = (self._solvePipelineSeq or 0) + 1
    self.activeJob = nil
    self._stageInFlight = false
    self._finishPlanPending = nil
    if NotifyCalculatingProgress then
        NotifyCalculatingProgress(false, 0)
    end
    self._lastSteerKey = nil
    self._lastSteerNodeID = nil
    if CR.Navigation then
        if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
            CR.Navigation.TerrainPathfinder:Cancel()
        end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.Clear then
            CR.Navigation.Arrow:Clear()
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.Clear then
            CR.Navigation.MapLines:Clear()
        end
        if CR.Navigation.TravelOracle then
            CR.Navigation.TravelOracle._committedJourney = nil
        end
    end
    CR.activeJourney = nil
    CR.activeLegIdx = nil
    local idlePlan = {
        mode = "auto",
        autoOff = true,
        orderedNodes = {},
        graph = self._cachedGraph,
    }
    self._preJitPlan = nil
    CR.currentPlan = idlePlan
    if snapshot then CR.lastSnapshot = snapshot end
    if CR.UI and CR.UI.TrackerDock then
        if CR.UI.TrackerDock.Refresh then
            CR.UI.TrackerDock:Refresh(idlePlan, nil, 1)
        end
        if CR.UI.TrackerDock.UpdateAutoToggleButton then
            CR.UI.TrackerDock:UpdateAutoToggleButton()
        end
    end
    return idlePlan
end

function CR:RunSolveNow(options)
    local prof = self.Profiler
    self.Config:Init()
    local st0, sm0 = prof and prof:Begin("CharacterAPI:GetCharacterSnapshot")
    local snapshot = self.Compat.CharacterAPI:GetCharacterSnapshot()
    if prof and st0 then prof:End("CharacterAPI:GetCharacterSnapshot", st0, sm0) end
    if self.Navigation.TravelNetwork and snapshot.position and snapshot.position.uiMapID then
        self.Navigation.TravelNetwork:HydrateFromClient(snapshot.position.uiMapID)
    end
    if self.Config.IsAutoEnabled and not self.Config:IsAutoEnabled() then
        local hasManual, manualKind, manualQID = EventBus:HasManualTargetWhileAutoOff(snapshot)
        if not hasManual then
            return EventBus:EnterAutoOffIdle(snapshot)
        end
        if manualKind == "poi" then
            local poiPlan = { mode = "auto", autoOff = true, manualOnly = true, orderedNodes = {}, graph = EventBus._cachedGraph }
            local autoMod = self.Automation and self.Automation.MapPOIRouting
            if autoMod and autoMod.InjectPOIStep then
                poiPlan = autoMod:InjectPOIStep(poiPlan, snapshot)
            end
            EventBus:DispatchPlan(poiPlan, snapshot)
            return poiPlan
        end
        if manualKind == "quest" and manualQID then
            local gtQ, gmQ = prof and prof:Begin("EventBus:GetOrBuildGraph")
            local graphQ = EventBus:GetOrBuildGraph(snapshot, options)
            if prof and gtQ then prof:End("EventBus:GetOrBuildGraph", gtQ, gmQ) end
            local colQ = self.Graph.LiveCollapse:Collapse(graphQ, snapshot, { targetSet = { [manualQID] = true } })
            local cluQ = self.Graph.SpatialCluster:Build(colQ, true)
            local cfgQ = {
                mode = "target",
                autoPreset = "leveling",
                targetSubMode = "focused",
                targetQuests = { manualQID },
                detourRatio = self.Config:Get("detourRatio"),
                solverBudgetMs = self.Config:Get("solverBudgetMs"),
                solverPolicy = self.Config:Get("solverPolicy"),
            }
            local planQ = self.Solver.RouteSolver:Solve(colQ, cluQ, snapshot, cfgQ, self.Navigation.TravelOracle)
            planQ.autoOff = true
            planQ.autoOffManualQuest = manualQID
            EventBus:DispatchPlan(planQ, snapshot)
            return planQ
        end
    end
    self.Config:PruneResolvedSkips(snapshot)
    local skippedQuests, skippedNodes, skippedActiveQuests = self.Config:GetSkippedLookup(snapshot.activeQuests)
    local gt0, gm0 = prof and prof:Begin("EventBus:GetOrBuildGraph")
    local graph = EventBus:GetOrBuildGraph(snapshot, options)
    if prof and gt0 then prof:End("EventBus:GetOrBuildGraph", gt0, gm0) end
    local targets = self.Config:GetTargetQuests()
    local targetSet = {}
    for _, qID in ipairs(targets) do targetSet[qID] = true end

    local mode = self.Config:Get("mode")
    local preset = (self.Config.GetEffectiveAutoPreset and self.Config:GetEffectiveAutoPreset(snapshot, self.Config:Get("autoPreset"))) or self.Config:Get("autoPreset")
    local pinnedID = self.Config.charDb and self.Config.charDb.manualPinnedQuestID
    local autoPrioID, autoPrioKind = nil, nil
    if mode == "auto" and self.Config.GetAutoPriorityQuestID then
        autoPrioID, autoPrioKind = self.Config:GetAutoPriorityQuestID(snapshot)
        if autoPrioID then
            targetSet[autoPrioID] = true
        end
    end
    local subMode = self.Config:Get("targetSubMode")
    if mode == "target" and pinnedID and targets[1] == pinnedID then
        subMode = "focused"
    end
    local ct0, cm0 = prof and prof:Begin("LiveCollapse:Collapse")
    local collapsed = self.Graph.LiveCollapse:Collapse(graph, snapshot, {
        targetSet = targetSet,
        autoPriorityQuestID = autoPrioID,
        forDungeonPrep = (mode == "dungeon_prep"),
        allowRepeatable = (mode == "auto" and preset == "reputation"),
        allowPvPQuests = (self.Config and self.Config.Get and self.Config:Get("includePvPQuests") == true) or false,
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
        skippedActiveQuests = skippedActiveQuests,
    })
    if prof and ct0 then prof:End("LiveCollapse:Collapse", ct0, cm0) end
    local includeAll = mode == "target" or mode == "dungeon_prep"
    local clt0, clm0 = prof and prof:Begin("SpatialCluster:Build")
    local clusters = self.Graph.SpatialCluster:Build(collapsed, includeAll)
    if prof and clt0 then prof:End("SpatialCluster:Build", clt0, clm0) end
    local config = {
        mode = mode,
        autoPreset = preset,
        targetSubMode = subMode,
        selectedDungeonID = self.Config:Get("selectedDungeonID"),
        reputationFactionID = self.Config:Get("reputationFactionID"),
        preferredStartZoneID = (self.Config.GetPreferredStartZone and self.Config:GetPreferredStartZone()) or nil,
        targetQuests = targets,
        autoPriorityQuestID = autoPrioID,
        autoPriorityKind = autoPrioKind,
        detourRatio = self.Config:Get("detourRatio"),
        solverBudgetMs = self.Config:Get("solverBudgetMs"),
    }
    local job = self.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, config, self.Navigation.TravelOracle)
    self.currentJob = job
    local plan = job:RunToCompletion()
    FilterSkippedPlanNodes(plan, skippedNodes, skippedQuests, skippedActiveQuests)
    local modeSig = self.Solver.RouteSolver.ComputeModeSignature and self.Solver.RouteSolver:ComputeModeSignature(config) or nil
    local acceptedQuests = (options and options.acceptedQuests) or EventBus._pendingAcceptedQuests
    local turnedInQuests = (options and options.turnedInQuests) or EventBus._pendingTurnedInQuests
    EventBus._pendingAcceptedQuests = nil
    EventBus._pendingTurnedInQuests = nil
    if self.Solver.RouteSolver.StabilizePlan then
        local sz0, szm0 = prof and prof:Begin("RouteSolver:StabilizePlan")
        local prevCommitted = (self.EventBus and self.EventBus._preJitPlan)
            or ((self.currentPlan and not self.currentPlan._isJitHead) and self.currentPlan)
            or ((options and options.preservePlan) and self.Config and self.Config.GetCommittedPlan and self.Config:GetCommittedPlan())
            or nil
        plan = self.Solver.RouteSolver:StabilizePlan(prevCommitted, plan, collapsed, snapshot, {
            forceReplan = not (options and options.preservePlan == true),
            modeSignature = modeSig,
            skippedNodes = skippedNodes,
            skippedQuests = skippedQuests,
            skippedActiveQuests = skippedActiveQuests,
            acceptedQuests = acceptedQuests,
            turnedInQuests = turnedInQuests,
            oracle = self.Navigation and self.Navigation.TravelOracle,
        })
        if prof and sz0 then prof:End("RouteSolver:StabilizePlan", sz0, szm0) end
    end
    plan = FinalizeSolvedPlan(self, plan, snapshot, skippedNodes, config)
    EventBus:SyncQuestieEligibilitySuppressions(collapsed, snapshot)
    EventBus:DispatchPlan(plan, snapshot)
    EventBus._finishPlanPending = nil
    if EventBus._calcInFlight and NotifyCalculatingProgress then
        NotifyCalculatingProgress(false, 1.0)
    end
    return plan, collapsed, clusters
end

NotifyCalculatingProgress = function(active, progress, stageLabel)
    EventBus._calcInFlight = (active == true)
    local p = 0
    if active == true then
        p = math.max(0, math.min(1, tonumber(progress) or 0))
        p = math.max(EventBus._lastCalcProgress or 0, p)
        EventBus._lastCalcProgress = p
    else
        EventBus._lastCalcProgress = 0
        p = math.max(0, math.min(1, tonumber(progress) or 0))
    end
    local td = CR.UI and CR.UI.TrackerDock
    if td and type(td.SetCalculatingState) == "function" then
        td:SetCalculatingState(active == true, p, stageLabel)
    end
    local arr = CR.Navigation and CR.Navigation.Arrow
    if arr and type(arr.SetCalculatingState) == "function" then
        arr:SetCalculatingState(active == true, p, stageLabel)
    end
end

local function OnPumpTimer()
    if EventBus.activeJob ~= nil and EventBus.activeJob == EventBus._pumpJobRef then
        EventBus:PumpJob()
    elseif EventBus.activeJob == nil then
        EventBus._pumpJobRef = nil
        if EventBus._calcInFlight and not EventBus._stageInFlight then
            NotifyCalculatingProgress(false, 0)
        end
    end
end

function EventBus:PumpJob()
    local job = self.activeJob
    if not job or job.status ~= "running" then
        self.activeJob = nil
        self._pumpJobRef = nil
        NotifyCalculatingProgress(false, 0)
        return
    end
    local sched = CR.BackgroundScheduler
    local isInitialBoot = (CR.currentPlan == nil)
    local isUrgentInteractive = isInitialBoot
        or (CR.currentPlan and CR.currentPlan._isJitHead == true)
        or (self._pendingForceReplanRun == true)
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    local sliceKind = isUrgentInteractive and "solver_boot" or "solver"
    local reqBudget = CR.Config and CR.Config.Get and CR.Config:Get("solverBudgetMs") or 2.5
    if isUrgentInteractive and not inCombat then
        reqBudget = math.max(reqBudget, 3.5)
    end
    local canRun, effBudget = true, reqBudget
    if sched and sched.AcquireSlice then
        canRun, effBudget = sched:AcquireSlice(sliceKind, reqBudget)
    end
    if not canRun then
        if _G.C_Timer and _G.C_Timer.After then
            self._pumpJobRef = job
            local nextDelay = (isUrgentInteractive and not inCombat and not (sched and sched.IsFrameSpiking and sched:IsFrameSpiking()))
                and 0
                or ((sched and sched.GetNextDelay and sched:GetNextDelay()) or 0.032)
            _G.C_Timer.After(nextDelay, OnPumpTimer)
        end
        return
    end
    local prof = CR.Profiler
    local stepT0 = CR.ClockMs and CR.ClockMs() or 0
    local status, plan, stepErr = job:Step(effBudget)
    local stepDt = CR.ClockMs and math.max(0, CR.ClockMs() - stepT0) or 0
    self._solveSlices = (self._solveSlices or 0) + 1
    self._solveCpuMs = (self._solveCpuMs or 0) + stepDt
    if status == "ready" then
        NotifyCalculatingProgress(true, 0.97, "Finalizing")
        self.activeJob = nil
        self._pumpJobRef = nil
        local readyWallMs = self._solveStartedWallAt and CR.ClockMs and math.max(0, CR.ClockMs() - self._solveStartedWallAt) or 0
        local readyCpuMs = self._solveCpuMs or 0
        local readySlices = self._solveSlices or 0
        local readyIsInit = (self._solveIsInitial == true)
        local readyGraphMs = self._stageGraphMs or 0
        local readyCollapseMs = self._stageCollapseMs or 0
        local readyClusterMs = self._stageClusterMs or 0
        self._solveStartedWallAt = nil
        self._solveCpuMs = nil
        self._solveSlices = nil
        self._solveIsInitial = nil
        self._stageGraphMs = nil
        self._stageCollapseMs = nil
        self._stageClusterMs = nil
        local readyPipeSeq = self._solvePipelineSeq
        local readySnap = self._pendingSnapshot
        local readySkippedNodes = self._pendingSkippedNodes
        local readySkippedActiveQuests = self._pendingSkippedActiveQuests
        local readyCollapsed = self._pendingCollapsed
        local readyForceRun = self._pendingForceReplanRun == true
        local readyModeSig = self._pendingModeSig
        local readyAccepted = self._runAcceptedQuests
        local readyTurnedIn = self._runTurnedInQuests
        local readyAutoOffManualQuest = self._pendingAutoOffManualQuest
        self._pendingSkippedNodes = nil
        self._pendingSkippedActiveQuests = nil
        self._pendingCollapsed = nil
        self._pendingForceReplanRun = nil
        self._pendingAutoOffManualQuest = nil
        self._runAcceptedQuests = nil
        self._runTurnedInQuests = nil

        local function finishReadyPlan()
            EventBus._finishPlanPending = nil
            if readyPipeSeq ~= self._solvePipelineSeq then
                if self.activeJob == nil and not self._stageInFlight and not self._finishPlanPending and self._calcInFlight then
                    NotifyCalculatingProgress(false, 0)
                end
                return
            end
            local ok, err = pcall(function()
                local active = readySnap and readySnap.activeQuests
                local sq, sn, saq
                if CR.Config and CR.Config.GetSkippedLookup then
                    sq, sn, saq = CR.Config:GetSkippedLookup(active)
                end
                local finalSkippedNodes = sn or readySkippedNodes
                local finalSkippedActiveQuests = saq or readySkippedActiveQuests
                if not (plan and plan._stabilizedByJob == true) then
                    FilterSkippedPlanNodes(plan, finalSkippedNodes, sq, finalSkippedActiveQuests)
                    if CR.Solver and CR.Solver.RouteSolver and CR.Solver.RouteSolver.StabilizePlan then
                        local sz0, szm0 = prof and prof:Begin("RouteSolver:StabilizePlan")
                        local prevCommitted = self._preJitPlan
                            or ((CR.currentPlan and not CR.currentPlan._isJitHead) and CR.currentPlan)
                            or (CR.Config and CR.Config.GetCommittedPlan and CR.Config:GetCommittedPlan())
                        plan = CR.Solver.RouteSolver:StabilizePlan(prevCommitted, plan, readyCollapsed, readySnap, {
                            forceReplan = readyForceRun,
                            modeSignature = readyModeSig,
                            skippedNodes = finalSkippedNodes,
                            skippedQuests = sq,
                            skippedActiveQuests = finalSkippedActiveQuests,
                            acceptedQuests = readyAccepted,
                            turnedInQuests = readyTurnedIn,
                            oracle = CR.Navigation and CR.Navigation.TravelOracle,
                        })
                        if prof and sz0 then prof:End("RouteSolver:StabilizePlan", sz0, szm0) end
                    end
                end
                plan = FinalizeSolvedPlan(self, plan, readySnap, finalSkippedNodes, nil)
                if readyAutoOffManualQuest then
                    plan.autoOff = true
                    plan.autoOffManualQuest = readyAutoOffManualQuest
                end
                self:SyncQuestieEligibilitySuppressions(readyCollapsed, readySnap)
                local dispatchSnap = readySnap
                local capNow = CR.Compat and CR.Compat.CharacterAPI
                if dispatchSnap and capNow and capNow.GetPosition then
                    local curPos = capNow:GetPosition()
                    if curPos and (curPos.uiMapID or (curPos.x and curPos.x ~= 0) or (curPos.y and curPos.y ~= 0)) then
                        dispatchSnap.position = curPos
                    end
                end
                self:DispatchPlan(plan, dispatchSnap)
                FlushPostBootRefreshIfNeeded(self, dispatchSnap)
                if prof and prof.RecordSolveSummary then
                    prof:RecordSolveSummary({
                        isInitial = readyIsInit,
                        wallMs = readyWallMs,
                        cpuMs = readyCpuMs,
                        slices = readySlices,
                        steps = plan and plan.orderedNodes and #plan.orderedNodes or 0,
                        graphMs = readyGraphMs,
                        collapseMs = readyCollapseMs,
                        clusterMs = readyClusterMs,
                        frameEmaMs = (sched and sched.emaFrameMs) or 0,
                    })
                end
            end)
            if self.activeJob == nil and not self._stageInFlight and not self._finishPlanPending then
                NotifyCalculatingProgress(false, ok and 1.0 or 0)
            end
            if not ok then
                if _G.geterrorhandler then
                    _G.geterrorhandler()(err)
                end
            else
                CR:Debug("Solve complete. Steps:", plan and #plan.orderedNodes or 0)
            end
        end

        if sched and sched._onUpdateActive == true and _G.C_Timer and _G.C_Timer.After then
            EventBus._finishPlanPending = true
            _G.C_Timer.After(0, finishReadyPlan)
        else
            finishReadyPlan()
        end
    elseif status == "running" and _G.C_Timer and _G.C_Timer.After then
        local pct = 0.12 + 0.83 * math.max(0, math.min(1, tonumber(job.progress) or 0))
        NotifyCalculatingProgress(true, pct, "Calculating")
        self._pumpJobRef = job
        local nextDelay
        if isUrgentInteractive and not inCombat and not (sched and sched.IsFrameSpiking and sched:IsFrameSpiking()) then
            nextDelay = 0
        else
            nextDelay = (sched and sched._onUpdateActive and sched.GetNextDelay and sched:GetNextDelay()) or 0
        end
        _G.C_Timer.After(nextDelay, OnPumpTimer)
    else
        if status == "error" and stepErr then
            if CR and CR.Debug then
                CR:Debug("PumpJob solve error:", tostring(stepErr))
            end
            if prof and prof.RecordEvent then
                prof:RecordEvent("RouteSolver:Error", tostring(stepErr):sub(1, 120), stepDt, 0)
            end
        end
        self.activeJob = nil
        self._pumpJobRef = nil
        NotifyCalculatingProgress(false, 0)
    end
end

function EventBus:IsInTransit(pos, snapshot)
    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (snapshot and snapshot.onTaxi == true) then
        return true, "taxi"
    end
    pos = pos or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
        or (CR.lastSnapshot and CR.lastSnapshot.position)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if CR.currentPlan ~= nil and pos and net and net.IsTransitSubInstance then
        local wCheck = (net.ToWorldPos and net:ToWorldPos(pos)) or pos
        if net:IsTransitSubInstance(pos.instanceID or (wCheck and wCheck.instanceID), pos.uiMapID or (wCheck and wCheck.uiMapID)) then
            return true, "tram"
        end
    end
    local journey = CR.activeJourney
    local leg = journey and journey.legs and journey.legs[CR.activeLegIdx or 1]
    if CR.currentPlan ~= nil and leg and (leg.kind == "boat" or leg.kind == "zeppelin" or leg.kind == "tram") then
        if not pos or not leg.to then
            return true, leg.kind
        end
        local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
        local wFrom = (leg.from and net and net.ToWorldPos and net:ToWorldPos(leg.from)) or leg.from
        local wTo = (net and net.ToWorldPos and net:ToWorldPos(leg.to)) or leg.to
        if wFrom and wTo and wPos then
            if wFrom.instanceID ~= wTo.instanceID then
                if wPos.instanceID ~= wTo.instanceID then
                    return true, leg.kind
                end
                return false, nil
            else
                if wPos.instanceID ~= wTo.instanceID then
                    return true, leg.kind
                end
                local dTo = (net and net.PlanarDistance and net:PlanarDistance(wPos, wTo)) or math.huge
                local dFrom = (net and net.PlanarDistance and net:PlanarDistance(wPos, wFrom)) or 0
                local dTotal = (net and net.PlanarDistance and net:PlanarDistance(wFrom, wTo)) or 0
                if dTo > 60 and not (dFrom > 400 and dTo > (dTotal + 100)) then
                    return true, leg.kind
                end
            end
        end
    end
    return false, nil
end

function EventBus:InstallTaxiTakeHook()
    if self._taxiHookInstalled then return true end
    if _G.hooksecurefunc and type(_G.TakeTaxiNode) == "function" then
        self._taxiHookInstalled = true
        pcall(_G.hooksecurefunc, "TakeTaxiNode", function(slot)
            EventBus:OnTakeTaxiNode(slot)
        end)
        return true
    end
    return false
end

function EventBus:OnTakeTaxiNode(slot)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local now = (_G.GetTime and _G.GetTime()) or 0
    local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
        or (CR.lastSnapshot and CR.lastSnapshot.position)
    local wStart = pos and ((net and net.ToWorldPos and net:ToWorldPos(pos)) or pos) or nil
    local faction = (CR.lastSnapshot and CR.lastSnapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or nil
    local slotMap = net and net._lastTaxiSlotNodeID or nil
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    local originNodeID = (net and net._lastTaxiOriginNodeID)
        or (self._lastTaxiMapOrigin and self._lastTaxiMapOrigin.nodeID)
        or (oracle and oracle._activeTaxiOriginNodeID)
        or nil
    if not originNodeID and net and net.FindNearestFlightNode and pos then
        local near = net:FindNearestFlightNode(pos, faction, 140)
        originNodeID = near and near.nodeID or nil
    end
    local destNodeID = (slot and slotMap and slotMap[slot]) or nil
    local hops = nil
    if slot and slotMap and type(_G.GetNumRoutes) == "function" and type(_G.TaxiGetNodeSlot) == "function" then
        local okN, numRoutes = pcall(_G.GetNumRoutes, slot)
        numRoutes = okN and tonumber(numRoutes) or 0
        if numRoutes >= 1 then
            local parsed = {}
            local valid = true
            for h = 1, numRoutes do
                local okS, srcSlot = pcall(_G.TaxiGetNodeSlot, slot, h, true)
                local okD, dstSlot = pcall(_G.TaxiGetNodeSlot, slot, h, false)
                local srcID = okS and srcSlot and slotMap[srcSlot] or nil
                local dstID = okD and dstSlot and slotMap[dstSlot] or nil
                if srcID and dstID and srcID ~= dstID then
                    parsed[#parsed + 1] = { src = srcID, dst = dstID }
                else
                    valid = false
                    break
                end
            end
            if valid and #parsed >= 1 then
                hops = parsed
                originNodeID = originNodeID or parsed[1].src
                destNodeID = destNodeID or parsed[#parsed].dst
            end
        end
    end
    self._activeFlightStart = nil
    self._pendingTaxiFlight = {
        at = now,
        originNodeID = originNodeID,
        destNodeID = destNodeID,
        hops = hops,
        startPos = (wStart and type(wStart.x) == "number" and type(wStart.y) == "number")
            and { x = wStart.x, y = wStart.y, instanceID = wStart.instanceID or 1 }
            or nil,
    }
    if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
        CR.Navigation.TerrainPathfinder:Cancel()
    end
    return true
end

function EventBus:BuildActiveFlightLeg(pos, snapshot)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local now = (_G.GetTime and _G.GetTime()) or 0
    local flightStart = self._activeFlightStart
    if not flightStart then
        if self._pendingTaxiFlight and (now - (self._pendingTaxiFlight.at or 0)) <= 12 then
            flightStart = self._pendingTaxiFlight
        elseif self._awaitingTaxiStart and (now - (self._awaitingTaxiStart.at or 0)) <= 12 then
            flightStart = self._awaitingTaxiStart
        end
    end
    local originNode = flightStart and flightStart.originNodeID and net and net.FLIGHT_NODES and net.FLIGHT_NODES[flightStart.originNodeID] or nil
    local destNode = flightStart and flightStart.destNodeID and net and net.FLIGHT_NODES and net.FLIGHT_NODES[flightStart.destNodeID] or nil
    if destNode then
        local estSec = (originNode and net and net.EstimateFlightDuration and net:EstimateFlightDuration(originNode, destNode, snapshot)) or 60
        return {
            kind = "taxi",
            label = "Fly to " .. tostring(destNode.name or "destination"),
            from = originNode or pos,
            to = destNode,
            originNode = originNode,
            destNode = destNode,
            hops = flightStart and flightStart.hops or nil,
            seconds = estSec,
        }
    end
    if CR.activeJourney and type(CR.activeJourney.legs) == "table" then
        for _, lg in ipairs(CR.activeJourney.legs) do
            if lg and lg.kind == "taxi" then
                return lg
            end
        end
    end
    local locked = CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle._lockedItinerary
    if locked and locked.plan and type(locked.plan.legs) == "table" then
        for _, lg in ipairs(locked.plan.legs) do
            if lg and lg.kind == "taxi" then
                return lg
            end
        end
    end
    return nil
end

function EventBus:EnterActiveFlightDisplay(pos)
    self._wasInTransit = true
    self._flightDisplayActive = true
    local tpNav = CR.Navigation and CR.Navigation.TerrainPathfinder
    if tpNav then
        if tpNav.Cancel then tpNav:Cancel() end
        if tpNav.ClearOverlayState then tpNav:ClearOverlayState() end
    end
    local ml = CR.Navigation and CR.Navigation.MapLines
    if ml then
        if ml.ClearPreviewLegs then ml:ClearPreviewLegs(true) end
        if ml.ClearOverlayRoute then ml:ClearOverlayRoute(true) end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.SetOverlayTarget then
            CR.Navigation.Arrow:SetOverlayTarget(nil)
        end
        if ml.SetObjectiveAreas then ml:SetObjectiveAreas(nil, true) end
    end
    self:EnsureActiveFlightRecording(pos)
    if CR.lastSnapshot then
        CR.lastSnapshot.onTaxi = true
        if pos then
            CR.lastSnapshot.position = pos
        end
    end
    if CR.currentPlan and CR.lastSnapshot then
        self:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
        return true
    end
    local fLeg = self:BuildActiveFlightLeg(pos, CR.lastSnapshot)
    if fLeg then
        local poly, isReal = {}, false
        local oracle = CR.Navigation and CR.Navigation.TravelOracle
        if oracle and oracle.GetFlightPathPolyline then
            poly, isReal = oracle:GetFlightPathPolyline(fLeg.from or pos, fLeg.to, fLeg, CR.lastSnapshot)
        end
        local fTitle = tostring(fLeg.label or "In flight")
        if ml then
            if ml.SetRoute then ml:SetRoute(poly, false, true, "taxi") end
            if ml.SetTargetMarker and fLeg.to then
                local badge = (ml.GetRouteStyle and ml:GetRouteStyle("taxi").badge) or "FP"
                ml:SetTargetMarker({
                    pos = fLeg.to,
                    title = fTitle,
                    kind = "taxi",
                    badge = badge,
                    ringOnly = false,
                })
            end
        end
        if CR.Navigation.Arrow and CR.Navigation.Arrow.SetTarget and fLeg.to then
            CR.Navigation.Arrow:SetTarget({
                pos = fLeg.to,
                polyline = poly,
                title = fTitle,
                travelMode = "taxi",
                hasRealFlightPath = isReal,
                suppressed = false,
                isSmartPath = false,
                awaitingSmartPath = false,
            })
        end
        return true
    end
    if ml and ml.Clear then
        ml:Clear()
    end
    return false
end

function EventBus:EnsureActiveFlightRecording(pos, forcedPending)
    if self._activeFlightStart and self._activeFlightStart.originNodeID ~= nil then
        return self._activeFlightStart
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local now = (_G.GetTime and _G.GetTime()) or 0
    local pending = forcedPending
    if not pending then
        if self._pendingTaxiFlight and (now - (self._pendingTaxiFlight.at or 0)) <= 12 then
            pending = self._pendingTaxiFlight
        elseif self._awaitingTaxiStart and (now - (self._awaitingTaxiStart.at or 0)) <= 12 then
            pending = self._awaitingTaxiStart
        elseif self._lastTaxiMapOrigin and (now - (self._lastTaxiMapOrigin.at or 0)) <= 25 then
            pending = {
                at = now,
                originNodeID = self._lastTaxiMapOrigin.nodeID,
                startPos = self._lastTaxiMapOrigin.pos,
            }
        end
    end
    local originNodeID = pending and pending.originNodeID or nil
    local startPos = (pending and pending.startPos) or pos
    if not originNodeID and net and net.FindNearestFlightNode and startPos then
        local faction = (CR.lastSnapshot and CR.lastSnapshot.faction)
            or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or nil
        local near = net:FindNearestFlightNode(startPos, faction, 180)
        originNodeID = near and near.nodeID or nil
    end
    if not originNodeID then
        local activeLeg = CR.activeJourney and CR.activeJourney.legs and CR.activeJourney.legs[CR.activeLegIdx or 1]
        originNodeID = activeLeg and activeLeg.kind == "taxi" and activeLeg.originNode and activeLeg.originNode.nodeID or nil
    end
    if originNodeID == nil then
        return nil
    end
    local wStart = startPos and ((net and net.ToWorldPos and net:ToWorldPos(startPos)) or startPos) or nil
    local startAt = (pending and pending.at) or now
    local hops = (pending and type(pending.hops) == "table" and #pending.hops > 0) and pending.hops or nil
    local firstPt = (wStart and type(wStart.x) == "number" and type(wStart.y) == "number")
        and { x = wStart.x, y = wStart.y, instanceID = wStart.instanceID or 1 }
        or nil
    local firstSamples = firstPt and { firstPt } or {}
    local firstHopSamples = firstPt and { { x = firstPt.x, y = firstPt.y, instanceID = firstPt.instanceID } } or {}
    self._activeFlightStart = {
        at = startAt,
        lastSampleAt = now,
        originNodeID = originNodeID,
        destNodeID = pending and pending.destNodeID or nil,
        hops = hops,
        hopIdx = 1,
        hopStartAt = startAt,
        hopOriginID = (hops and hops[1] and hops[1].src) or originNodeID,
        hopSamples = firstHopSamples,
        hopBestDist = math.huge,
        samples = firstSamples,
    }
    self._pendingTaxiFlight = nil
    self._awaitingTaxiStart = nil
    return self._activeFlightStart
end

function EventBus:SampleActiveFlightPosition(pos)
    if not pos then return false end
    local wasMissing = (self._activeFlightStart == nil)
    local flightStart = self._activeFlightStart or self:EnsureActiveFlightRecording(pos)
    if not flightStart or not flightStart.originNodeID then
        return false
    end
    local samples = flightStart.samples
    if type(samples) ~= "table" then
        samples = {}
        flightStart.samples = samples
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wp = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    if not wp or type(wp.x) ~= "number" or type(wp.y) ~= "number" then
        return false
    end
    local now = (_G.GetTime and _G.GetTime()) or flightStart.lastSampleAt or 0
    local inst = wp.instanceID or 1
    local appended = false
    if #samples < 400 then
        local last = samples[#samples]
        if last then
            if (last.instanceID or 1) == inst and ((wp.x - last.x) ^ 2 + (wp.y - last.y) ^ 2) >= 3600 then
                samples[#samples + 1] = { x = wp.x, y = wp.y, instanceID = inst }
                appended = true
            end
        else
            samples[#samples + 1] = { x = wp.x, y = wp.y, instanceID = inst }
            appended = true
        end
    end
    local hopSamples = flightStart.hopSamples
    if type(hopSamples) ~= "table" then
        hopSamples = {}
        flightStart.hopSamples = hopSamples
    end
    if hopSamples ~= samples and #hopSamples < 400 then
        local lastH = hopSamples[#hopSamples]
        if not lastH then
            hopSamples[#hopSamples + 1] = { x = wp.x, y = wp.y, instanceID = inst }
        elseif (lastH.instanceID or 1) == inst and ((wp.x - lastH.x) ^ 2 + (wp.y - lastH.y) ^ 2) >= 3600 then
            hopSamples[#hopSamples + 1] = { x = wp.x, y = wp.y, instanceID = inst }
        end
    end

    -- Split multi-hop flights into direct node-to-node splines when passing each intermediate flight master
    local hops = flightStart.hops
    if type(hops) == "table" and #hops >= 2 and (flightStart.hopIdx or 1) < #hops and net and net.FLIGHT_NODES then
        local curHopIdx = flightStart.hopIdx or 1
        local curHop = hops[curHopIdx]
        local midID = curHop and curHop.dst
        local midNode = midID and net.FLIGHT_NODES[midID]
        if midNode and (midNode.instanceID or 1) == inst then
            local dMid = math.sqrt((wp.x - (midNode.x or 0)) ^ 2 + (wp.y - (midNode.y or 0)) ^ 2)
            local bestD = math.min(flightStart.hopBestDist or math.huge, dMid)
            flightStart.hopBestDist = bestD
            if bestD <= 130 and (dMid <= 50 or dMid > bestD + 20) then
                local hopSrc = flightStart.hopOriginID or curHop.src or flightStart.originNodeID
                local midPt = { x = midNode.x, y = midNode.y, instanceID = midNode.instanceID or inst }
                local prevH = hopSamples[#hopSamples]
                if not prevH or ((midPt.x - prevH.x) ^ 2 + (midPt.y - prevH.y) ^ 2) >= 25 then
                    hopSamples[#hopSamples + 1] = midPt
                end
                local hopElapsed = now - (flightStart.hopStartAt or flightStart.at or now)
                if hopSrc and midID and hopSrc ~= midID and hopElapsed > 0 then
                    if net.RecordObservedFlightDuration then
                        net:RecordObservedFlightDuration(hopSrc, midID, hopElapsed)
                    end
                    if #hopSamples >= 2 and net.RecordObservedFlightPath then
                        net:RecordObservedFlightPath(hopSrc, midID, hopSamples, hopElapsed)
                    end
                end
                flightStart.hopIdx = curHopIdx + 1
                flightStart.hopStartAt = now
                flightStart.hopOriginID = midID
                flightStart.hopBestDist = math.huge
                flightStart.hopSamples = { { x = midPt.x, y = midPt.y, instanceID = midPt.instanceID } }
                appended = true
            end
        end
    end

    if appended then
        flightStart.lastSampleAt = now
    end
    return appended or (wasMissing and #samples >= 1)
end

function EventBus:SampleBoatTransit(pos, opts)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if not net or not net.FindNearestBoatPiers or not net.RecordObservedBoatPath then
        return false
    end
    pos = pos or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
        or (CR.lastSnapshot and CR.lastSnapshot.position)
    if not pos then return false end
    local wPos = (net.ToWorldPos and net:ToWorldPos(pos)) or pos
    if not wPos or type(wPos.x) ~= "number" or type(wPos.y) ~= "number" then
        return false
    end
    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true)
        or (CR.lastSnapshot and (CR.lastSnapshot.onTaxi == true or CR.lastSnapshot.isDeadOrGhost == true))
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        self._activeBoatRide = nil
        return false
    end

    local now = (opts and opts.now) or (_G.GetTime and _G.GetTime()) or 0
    local pInst = wPos.instanceID or 1
    local faction = (opts and opts.faction)
        or (CR.lastSnapshot and CR.lastSnapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or nil

    local ride = self._activeBoatRide
    if not ride then
        local piers = net:FindNearestBoatPiers(wPos, faction, 90)
        if #piers > 0 then
            self._boatWatch = {
                piers = piers,
                pierPos = { x = wPos.x, y = wPos.y, instanceID = pInst },
                seenAt = now,
            }
            return false
        end
        local bw = self._boatWatch
        if bw then
            if (now - (bw.seenAt or 0)) > 600 then
                self._boatWatch = nil
                return false
            end
            local instChanged = (bw.pierPos.instanceID ~= pInst)
            local dFromPier = instChanged and math.huge or math.sqrt((wPos.x - bw.pierPos.x) ^ 2 + (wPos.y - bw.pierPos.y) ^ 2)
            if (not instChanged) and dFromPier > 600 then
                -- Teleport / hearth away from dock
                self._boatWatch = nil
                return false
            end
            if instChanged or (dFromPier > 25 and dFromPier <= 350) then
                local segs = {
                    {
                        instanceID = bw.pierPos.instanceID,
                        points = { { x = bw.pierPos.x, y = bw.pierPos.y, instanceID = bw.pierPos.instanceID } },
                    },
                }
                local curSeg = segs[1]
                if instChanged then
                    curSeg = {
                        instanceID = pInst,
                        points = { { x = wPos.x, y = wPos.y, instanceID = pInst } },
                    }
                    segs[#segs + 1] = curSeg
                else
                    curSeg.points[#curSeg.points + 1] = { x = wPos.x, y = wPos.y, instanceID = pInst }
                end
                self._activeBoatRide = {
                    candidates = bw.piers,
                    originPos = bw.pierPos,
                    departedAt = now,
                    lastPos = { x = wPos.x, y = wPos.y, instanceID = pInst },
                    lastSampleAt = now,
                    segments = segs,
                }
                self._boatWatch = nil
                return false
            end
        end
        return false
    end

    local elapsed = now - (ride.departedAt or now)
    if elapsed > 900 then
        self._activeBoatRide = nil
        return false
    end
    local prevInst = ride.lastPos and ride.lastPos.instanceID or pInst
    local dt = math.max(0, now - (ride.lastSampleAt or now))
    if prevInst == pInst then
        local jumpSq = (wPos.x - ride.lastPos.x) ^ 2 + (wPos.y - ride.lastPos.y) ^ 2
        if dt < 15 and jumpSq > (600 * 600) then
            -- Teleport / hearth mid-ride
            self._activeBoatRide = nil
            return false
        end
        -- If player is still pacing right by origin pier early on, keep resetting departure clock
        if #ride.segments == 1 and elapsed < 20 and ride.originPos and ride.originPos.instanceID == pInst then
            local oDx, oDy = wPos.x - ride.originPos.x, wPos.y - ride.originPos.y
            if (oDx * oDx + oDy * oDy) <= (25 * 25) then
                ride.departedAt = now
                ride.segments[1].points = { { x = wPos.x, y = wPos.y, instanceID = pInst } }
                ride.lastPos = { x = wPos.x, y = wPos.y, instanceID = pInst }
                ride.lastSampleAt = now
                return false
            end
        end
    end

    local curSeg = ride.segments[#ride.segments]
    if not curSeg or curSeg.instanceID ~= pInst then
        curSeg = { instanceID = pInst, points = { { x = wPos.x, y = wPos.y, instanceID = pInst } } }
        ride.segments[#ride.segments + 1] = curSeg
    else
        local lastPt = curSeg.points[#curSeg.points]
        if not lastPt or ((wPos.x - lastPt.x) ^ 2 + (wPos.y - lastPt.y) ^ 2) >= (18 * 18) then
            if #curSeg.points < 160 then
                curSeg.points[#curSeg.points + 1] = { x = wPos.x, y = wPos.y, instanceID = pInst }
            end
        end
    end
    ride.lastPos = { x = wPos.x, y = wPos.y, instanceID = pInst }
    ride.lastSampleAt = now

    for _, cand in ipairs(ride.candidates or {}) do
        local dest = cand and cand.toPos
        if dest and (dest.instanceID or 1) == pInst then
            local dDestSq = (wPos.x - dest.x) ^ 2 + (wPos.y - dest.y) ^ 2
            if dDestSq <= (95 * 95) then
                local totalLen = 0
                for _, seg in ipairs(ride.segments) do
                    for i = 2, #seg.points do
                        local a, b = seg.points[i - 1], seg.points[i]
                        totalLen = totalLen + math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
                    end
                end
                local crossInst = (#ride.segments >= 2)
                if elapsed >= 20 and elapsed <= 900 and (crossInst or totalLen >= 200) then
                    local lastPt = curSeg.points[#curSeg.points]
                    if not lastPt or ((dest.x - lastPt.x) ^ 2 + (dest.y - lastPt.y) ^ 2) >= (5 * 5) then
                        curSeg.points[#curSeg.points + 1] = { x = dest.x, y = dest.y, instanceID = pInst }
                    end
                    local okRec = net:RecordObservedBoatPath(cand.id, cand.dir, ride.segments, elapsed)
                    self._activeBoatRide = nil
                    if okRec and CR.Debug then
                        CR:Debug("Recorded boat spline:", cand.id, cand.dir, string.format("%.0fs", elapsed))
                    end
                    return okRec == true, cand.id, cand.dir
                end
            end
        end
    end
    return false
end

function EventBus:OnTransitEnded(pos)
    self._wasInTransit = nil
    self._flightDisplayActive = nil
    local flightStart = self._activeFlightStart
    self._activeFlightStart = nil
    self._pendingTaxiFlight = nil
    self._awaitingTaxiStart = nil
    if not (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true)
        and (self._activeBoatRide or self._boatWatch)
        and pos and self.SampleBoatTransit
    then
        self:SampleBoatTransit(pos)
    end
    if flightStart and flightStart.originNodeID and CR.Navigation and CR.Navigation.TravelNetwork then
        local now = (_G.GetTime and _G.GetTime()) or 0
        if now > (flightStart.at or 0) then
            local net = CR.Navigation.TravelNetwork
            local landPos = pos or (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
                or (CR.lastSnapshot and CR.lastSnapshot.position)
            local faction = (CR.lastSnapshot and CR.lastSnapshot.faction)
                or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or nil
            local landNode = landPos and net.FindNearestFlightNode and net:FindNearestFlightNode(landPos, faction, 160) or nil
            if not landNode and flightStart.destNodeID ~= nil and net.FLIGHT_NODES then
                local dNode = net.FLIGHT_NODES[flightStart.destNodeID]
                local wLandCheck = landPos and ((net.ToWorldPos and net:ToWorldPos(landPos)) or landPos) or nil
                if dNode and wLandCheck and (dNode.instanceID or 1) == (wLandCheck.instanceID or 1)
                    and math.sqrt(((wLandCheck.x or 0) - (dNode.x or 0)) ^ 2 + ((wLandCheck.y or 0) - (dNode.y or 0)) ^ 2) <= 220
                then
                    landNode = dNode
                end
            end
            if landNode and landNode.nodeID ~= nil then
                local isMultiHop = type(flightStart.hops) == "table" and #flightStart.hops >= 2
                local canRecord = (not isMultiHop) or ((flightStart.hopIdx or 1) == #flightStart.hops)
                if canRecord then
                    local recOrigin = isMultiHop and (flightStart.hopOriginID or flightStart.originNodeID) or flightStart.originNodeID
                    local recStartAt = isMultiHop and (flightStart.hopStartAt or flightStart.at) or flightStart.at
                    local recSamples = isMultiHop and flightStart.hopSamples or flightStart.samples
                    if recOrigin and recOrigin ~= landNode.nodeID and now > (recStartAt or 0) then
                        local elapsedSec = now - recStartAt
                        if net.RecordObservedFlightDuration then
                            net:RecordObservedFlightDuration(recOrigin, landNode.nodeID, elapsedSec)
                        end
                        if type(recSamples) == "table" and net.RecordObservedFlightPath then
                            local wLand = (net.ToWorldPos and net:ToWorldPos(landPos)) or landPos
                            if wLand and type(wLand.x) == "number" and type(wLand.y) == "number" then
                                local prev = recSamples[#recSamples]
                                if not prev or ((wLand.x - prev.x) ^ 2 + (wLand.y - prev.y) ^ 2) >= 25 then
                                    recSamples[#recSamples + 1] = { x = wLand.x, y = wLand.y, instanceID = wLand.instanceID or 1 }
                                end
                            end
                            if #recSamples >= 2 then
                                net:RecordObservedFlightPath(recOrigin, landNode.nodeID, recSamples, elapsedSec)
                            end
                        end
                    end
                end
            end
        end
    end
    if CR.Navigation and CR.Navigation.TravelOracle then
        if CR.Navigation.TravelOracle.OnTransitEnded then
            CR.Navigation.TravelOracle:OnTransitEnded(pos)
        else
            CR.Navigation.TravelOracle._lockedItinerary = nil
        end
    end
    if CR.lastSnapshot then
        CR.lastSnapshot.onTaxi = false
        if pos then
            CR.lastSnapshot.position = pos
        end
    end
    if self._deferredTransitReason then
        local reason = self._deferredTransitReason
        self._deferredTransitReason = nil
        self:MarkDirty(reason, true)
        return true
    elseif CR.currentPlan and CR.lastSnapshot then
        self:DispatchPlan(CR.currentPlan, CR.lastSnapshot, { landed = true })
        return true
    end
    return false
end

local PARTIAL_RECALC_REASONS = {
    hub_batch_consistency = true,
    area_step_consistency = true,
    bag_quest_item = true,
    QUEST_TURNED_IN = true,
    QUEST_ACCEPTED = true,
    QUEST_LOG_UPDATE = true,
    QUEST_WATCH_UPDATE = true,
    UNIT_QUEST_LOG_CHANGED = true,
}

function EventBus:BuildPartialRecalcConfig(snapshot)
    local pMode = CR.Config:Get("mode")
    local pAutoID, pAutoKind = nil, nil
    if pMode == "auto" and CR.Config.GetAutoPriorityQuestID then
        pAutoID, pAutoKind = CR.Config:GetAutoPriorityQuestID(snapshot)
    end
    return {
        mode = pMode,
        autoPreset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, CR.Config:Get("autoPreset"))) or CR.Config:Get("autoPreset"),
        targetSubMode = CR.Config:Get("targetSubMode"),
        selectedDungeonID = CR.Config:Get("selectedDungeonID"),
        reputationFactionID = CR.Config:Get("reputationFactionID"),
        preferredStartZoneID = (CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone()) or nil,
        targetQuests = CR.Config:GetTargetQuests(),
        autoPriorityQuestID = pAutoID,
        autoPriorityKind = pAutoKind,
        detourRatio = CR.Config:Get("detourRatio"),
        solverBudgetMs = CR.Config:Get("solverBudgetMs"),
        solverPolicy = CR.Config:Get("solverPolicy"),
        includeProfessions = CR.Config:Get("includeProfessions") == true,
        classQuestRouteMode = (CR.Config.charDb and CR.Config.charDb.classQuestRouteMode) or "interleave",
    }
end

function EventBus:TryExecutePartialRecalc(reason, forceThisRun, snapshot, skippedQuests, skippedNodes, skippedActiveQuests)
    if forceThisRun or not PARTIAL_RECALC_REASONS[reason] then return nil end
    local prevPlan = CR.currentPlan
    local graph = self._cachedGraph
    local rs = CR.Solver and CR.Solver.RouteSolver
    if not prevPlan or prevPlan._isJitHead == true or not graph or not rs or type(rs.TryPartialRecalculate) ~= "function" then
        return nil
    end
    local cfg = self:BuildPartialRecalcConfig(snapshot)
    local repaired, status = rs:TryPartialRecalculate(prevPlan, graph, snapshot, cfg, CR.Navigation and CR.Navigation.TravelOracle, {
        forceReplan = false,
        acceptedQuests = self._runAcceptedQuests,
        turnedInQuests = self._runTurnedInQuests,
        skippedQuests = skippedQuests,
        skippedNodes = skippedNodes,
        skippedActiveQuests = skippedActiveQuests,
    })
    if status == "consistent_noop" and repaired then
        self._runAcceptedQuests = nil
        self._runTurnedInQuests = nil
        if not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
            self._inFlightStructSig = nil
        end
        CR.lastSnapshot = snapshot
        return "consistent_noop", repaired
    elseif status == "partial_repaired" and repaired then
        self._runAcceptedQuests = nil
        self._runTurnedInQuests = nil
        if not self.activeJob and not self._stageInFlight and not self._finishPlanPending then
            self._inFlightStructSig = nil
        end
        repaired = FinalizeSolvedPlan(self, repaired, snapshot, skippedNodes, cfg)
        self:SyncQuestieEligibilitySuppressions(repaired.collapsed, snapshot)
        self:DispatchPlan(repaired, snapshot)
        return "partial_repaired", repaired
    end
    return nil
end

EventBus._defaultTryExecutePartialRecalc = EventBus.TryExecutePartialRecalc

FlushPostBootRefreshIfNeeded = function(eb, baseSnap)
    if not eb or not eb._pendingPostBootRefresh then return end
    eb._pendingPostBootRefresh = nil
    local hadQuest = eb._pendingPostBootQuestUpdate == true
    eb._pendingPostBootQuestUpdate = nil
    local pbReason = eb._pendingPostBootReason
    eb._pendingPostBootReason = nil
    if CR.currentPlan == nil then return end
    if hadQuest then
        local qapi = CR.Compat and CR.Compat.QuestAPI
        if qapi and type(qapi.GetActiveQuests) == "function" then
            local liveSig = ComputeStructuralQuestSig(qapi:GetActiveQuests() or {})
            local baseSig = ComputeStructuralQuestSig(baseSnap and baseSnap.activeQuests or {})
            if liveSig ~= baseSig then
                eb:MarkDirty("post_boot_quest_sync", false, 0.35)
            end
        end
    elseif pbReason == "PLAYER_LEVEL_UP" or pbReason == "ZONE_CHANGED_NEW_AREA" or pbReason == "GROUP_ROSTER_UPDATE" then
        eb:MarkDirty(pbReason, false, 0.35)
    end
end

local JIT_QUEST_CLICK_REASONS = {
    manual_yellow_priority = true,
    manual_target = true,
    class_quest_mode_focus = true,
    prof_popup_focus = true,
    slash_target = true,
}

local function JitNodeHasLocation(node)
    return type(node) == "table" and type(node.locations) == "table" and #node.locations > 0
end

local function JitNodeMinDistSq(node, pos)
    if not JitNodeHasLocation(node) or type(pos) ~= "table" then
        return math.huge
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local best = math.huge
    for _, loc in ipairs(node.locations) do
        if type(loc) == "table" then
            local d
            if net and type(net.PlanarDistance) == "function" then
                d = net:PlanarDistance(pos, loc)
            elseif loc.uiMapID == pos.uiMapID and type(loc.x) == "number" and type(loc.y) == "number"
                and type(pos.x) == "number" and type(pos.y) == "number"
            then
                local dx = loc.x - pos.x
                local dy = loc.y - pos.y
                d = math.sqrt(dx * dx + dy * dy)
            end
            if type(d) == "number" and d < best then
                best = d
            end
        end
    end
    return best
end

function EventBus:ResolveImmediateQuestStep(questID, targetKind, snapshot, graph)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    if type(snapshot) ~= "table" or type(graph) ~= "table" or type(graph.quests) ~= "table" or type(graph.nodes) ~= "table" then
        return nil
    end
    if snapshot.isDeadOrGhost == true or snapshot.isDead == true or snapshot.isGhost == true then
        return nil
    end
    local qMap = graph.quests
    local nMap = graph.nodes
    local activeMap = snapshot.activeQuests or {}
    local compMap = snapshot.completedQuests or {}
    local pPos = snapshot.position
    local lc = CR.Graph and CR.Graph.LiveCollapse

    local function resolveActive(qID, tKind)
        local rec = qMap[qID]
        local aq = activeMap[qID]
        if not rec or not aq then return nil end
        local skillOk = true
        if lc and type(lc.IsFinisherSkillMet) == "function" then
            skillOk = lc:IsFinisherSkillMet(rec, snapshot, aq) ~= false
        end
        local turninNode = nMap["turnin:" .. qID]
        local turninOk = JitNodeHasLocation(turninNode)
            and not turninNode.isMissingFinisher
            and not (rec.hasMissingFinisher == true)
        if aq.isComplete == true and skillOk then
            if turninOk then
                return { turninNode }, turninNode
            end
            return nil
        end
        local objNodes = {}
        local seenIdx = {}
        local recObjs = type(rec.objectives) == "table" and rec.objectives or {}
        local aqObjs = type(aq.objectives) == "table" and aq.objectives or {}
        local maxIdx = math.max(#recObjs, #aqObjs)
        for idx = 1, maxIdx do
            local ao = aqObjs[idx]
            local isDone = (ao and ao.finished == true) or false
            if not isDone then
                local oNode = nMap["obj:" .. qID .. ":" .. idx]
                if JitNodeHasLocation(oNode) then
                    seenIdx[idx] = true
                    objNodes[#objNodes + 1] = oNode
                end
            end
        end
        if #objNodes == 0 then
            for idx = 1, 16 do
                if not seenIdx[idx] then
                    local oNode = nMap["obj:" .. qID .. ":" .. idx]
                    if not oNode then break end
                    local ao = aqObjs[idx]
                    if not (ao and ao.finished == true) and JitNodeHasLocation(oNode) then
                        objNodes[#objNodes + 1] = oNode
                    end
                end
            end
        end
        if #objNodes > 1 and pPos then
            table.sort(objNodes, function(a, b)
                return JitNodeMinDistSq(a, pPos) < JitNodeMinDistSq(b, pPos)
            end)
        end
        if tKind == "turnin" and #objNodes == 0 and turninOk then
            return { turninNode }, turninNode
        end
        local head = {}
        for i = 1, #objNodes do
            head[#head + 1] = objNodes[i]
        end
        if turninOk then
            head[#head + 1] = turninNode
        end
        if #head > 0 then
            return head, head[1]
        end
        return nil
    end

    if activeMap[questID] then
        return resolveActive(questID, targetKind)
    end
    if compMap[questID] then
        return nil
    end
    local rootRec = qMap[questID]
    if not rootRec then
        return nil
    end

    -- Bounded BFS (<= 24 quests) for an active prerequisite or the deepest unmet prerequisite pickup.
    local visited = { [questID] = true }
    local queue = { { id = questID, depth = 0 } }
    local qi = 1
    local count = 1
    local activeCandidate = nil
    local deepestPickup = nil
    local deepestDepth = -1

    while qi <= #queue do
        local item = queue[qi]
        qi = qi + 1
        local rec = qMap[item.id]
        if rec then
            local unmetPrereqs = {}
            if type(rec.parentQuestID) == "number" and rec.parentQuestID > 0 then
                unmetPrereqs[#unmetPrereqs + 1] = rec.parentQuestID
            end
            for _, preID in ipairs(rec.preQuestGroup or {}) do
                if type(preID) == "number" and not compMap[preID] then
                    unmetPrereqs[#unmetPrereqs + 1] = preID
                end
            end
            local orList = rec.preQuestSingle
            if type(orList) == "table" and #orList > 0 then
                local anyDone = false
                for _, preID in ipairs(orList) do
                    if compMap[preID] then
                        anyDone = true
                        break
                    end
                end
                if not anyDone then
                    for _, preID in ipairs(orList) do
                        if activeMap[preID] then
                            unmetPrereqs[#unmetPrereqs + 1] = preID
                            break
                        end
                    end
                    if #unmetPrereqs == 0 or not activeMap[unmetPrereqs[#unmetPrereqs]] then
                        unmetPrereqs[#unmetPrereqs + 1] = orList[1]
                    end
                end
            end

            local hasUnmetWithNode = false
            for _, preID in ipairs(unmetPrereqs) do
                if activeMap[preID] then
                    activeCandidate = preID
                    hasUnmetWithNode = true
                    break
                end
                if not compMap[preID] and qMap[preID] and not visited[preID] and count < 24 then
                    visited[preID] = true
                    count = count + 1
                    queue[#queue + 1] = { id = preID, depth = item.depth + 1 }
                    hasUnmetWithNode = true
                end
            end
            if activeCandidate then break end
            if not hasUnmetWithNode then
                local pNode = nMap["pickup:" .. item.id]
                if JitNodeHasLocation(pNode) and item.depth > deepestDepth then
                    deepestDepth = item.depth
                    deepestPickup = item.id
                end
            end
        end
    end

    if activeCandidate then
        return resolveActive(activeCandidate, nil)
    end
    local targetID = deepestPickup
    if not targetID then
        local rootPickup = nMap["pickup:" .. questID]
        if JitNodeHasLocation(rootPickup) then
            targetID = questID
        else
            return nil
        end
    end
    local pickupNode = nMap["pickup:" .. targetID]
    if not JitNodeHasLocation(pickupNode) then
        return nil
    end
    local head = { pickupNode }
    local refPos = pickupNode.locations[1]
    local targetRec = qMap[targetID]
    local objNodes = {}
    for idx = 1, math.max(1, #((targetRec and targetRec.objectives) or {})) do
        local oNode = nMap["obj:" .. targetID .. ":" .. idx]
        if JitNodeHasLocation(oNode) then
            objNodes[#objNodes + 1] = oNode
        end
    end
    if #objNodes > 1 and refPos then
        table.sort(objNodes, function(a, b)
            return JitNodeMinDistSq(a, refPos) < JitNodeMinDistSq(b, refPos)
        end)
    end
    for i = 1, #objNodes do
        head[#head + 1] = objNodes[i]
    end
    local turninNode = nMap["turnin:" .. targetID]
    if JitNodeHasLocation(turninNode) and not turninNode.isMissingFinisher
        and not (targetRec and targetRec.hasMissingFinisher == true)
    then
        head[#head + 1] = turninNode
    end
    return head, pickupNode
end

function EventBus:DispatchImmediateQuestHead(questID, opts)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local graph = self._cachedGraph
    if not graph or type(graph.quests) ~= "table" or type(graph.nodes) ~= "table" then
        return false
    end
    local baseSnap = CR.lastSnapshot
    if type(baseSnap) ~= "table" then
        return false
    end
    local snap = {}
    for k, v in pairs(baseSnap) do snap[k] = v end
    local cap = CR.Compat and CR.Compat.CharacterAPI
    if cap and type(cap.GetPosition) == "function" then
        local livePos = cap:GetPosition()
        if livePos and (livePos.uiMapID or (livePos.x and livePos.x ~= 0) or (livePos.y and livePos.y ~= 0)) then
            snap.position = livePos
        end
    end
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if qapi and type(qapi.GetActiveQuests) == "function" then
        local liveAct = qapi:GetActiveQuests()
        if type(liveAct) == "table" then
            snap.activeQuests = liveAct
        end
    end
    if _G.UnitIsGhost and _G.UnitIsGhost("player") == true then
        snap.isDeadOrGhost = true
        snap.isGhost = true
    elseif _G.UnitIsDead and _G.UnitIsDead("player") == true then
        snap.isDeadOrGhost = true
        snap.isDead = true
    end
    if snap.isDeadOrGhost == true or snap.isDead == true or snap.isGhost == true then
        return false
    end
    local headNodes, firstNode = self:ResolveImmediateQuestStep(questID, opts and opts.targetKind, snap, graph)
    if not firstNode or not headNodes or #headNodes == 0 then
        return false
    end

    local curMode = (CR.Config and CR.Config.Get and CR.Config:Get("mode")) or "auto"
    local curPreset = (CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")) or nil
    local isAutoOff = (CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled()) or false
    local prevPlan = self._preJitPlan or ((CR.currentPlan and not CR.currentPlan._isJitHead) and CR.currentPlan) or nil
    local headIdSet = {}
    local orderedNodes = {}
    for i = 1, #headNodes do
        local n = headNodes[i]
        if n and n.id and not headIdSet[n.id] then
            headIdSet[n.id] = true
            orderedNodes[#orderedNodes + 1] = n
        end
    end
    if not isAutoOff and curMode == "auto" and prevPlan and prevPlan.mode == "auto" and type(prevPlan.orderedNodes) == "table" then
        for i = 1, #prevPlan.orderedNodes do
            local n = prevPlan.orderedNodes[i]
            if n and n.id and not headIdSet[n.id] and n.synthetic ~= true
                and (n.kind == "pickup" or n.kind == "objective" or n.kind == "turnin")
            then
                headIdSet[n.id] = true
                orderedNodes[#orderedNodes + 1] = n
            end
        end
    end
    local modeSig = nil
    if CR.Solver and CR.Solver.RouteSolver and type(CR.Solver.RouteSolver.ComputeModeSignature) == "function" then
        modeSig = CR.Solver.RouteSolver:ComputeModeSignature({
            mode = curMode,
            autoPreset = curPreset,
            targetSubMode = CR.Config and CR.Config.Get and CR.Config:Get("targetSubMode"),
            selectedDungeonID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID"),
            reputationFactionID = CR.Config and CR.Config.Get and CR.Config:Get("reputationFactionID"),
            targetQuests = CR.Config and CR.Config.GetTargetQuests and CR.Config:GetTargetQuests() or {},
        })
    end
    local jitPlan = {
        mode = curMode,
        autoPreset = curPreset,
        modeSignature = modeSig,
        orderedNodes = orderedNodes,
        graph = graph,
        _isJitHead = true,
        _jitQuestID = questID,
        _jitReason = opts and opts.reason or nil,
    }
    if isAutoOff then
        jitPlan.autoOff = true
        jitPlan.autoOffManualQuest = questID
    end
    if CR.currentPlan and not CR.currentPlan._isJitHead then
        self._preJitPlan = CR.currentPlan
    end
    self:DispatchPlan(jitPlan, snap, { reason = (opts and opts.reason) or "jit_quest_head" })
    if NotifyCalculatingProgress then
        NotifyCalculatingProgress(true, 0.05, "Optimizing route")
    end
    return true
end

function EventBus:MarkDirty(reason, immediate, customDelay, pushForward)
    if CR.currentPlan ~= nil and not IsUserInitiatedReason(reason) and self:IsInTransit() then
        self._wasInTransit = true
        self._deferredTransitReason = reason or self._deferredTransitReason or "transit_deferred"
        return
    end
    if CR.currentPlan ~= nil and not IsCombatImmediateReason(reason)
        and _G.InCombatLockdown and _G.InCombatLockdown() == true
    then
        self._deferredCombatDirtyReason = reason or self._deferredCombatDirtyReason or "combat_deferred"
        if IsForceReplanReason(reason) then
            self._deferredCombatForce = true
        end
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter("combat.deferredMarkDirty")
        end
        return
    end
    if CR.currentPlan == nil and not IsUserInitiatedReason(reason) and reason ~= "PLAYER_ENTERING_WORLD" then
        if self.activeJob ~= nil or self._stageInFlight == true or self._finishPlanPending == true then
            self._pendingPostBootRefresh = true
            if reason == "QUEST_LOG_UPDATE" or reason == "UNIT_QUEST_LOG_CHANGED"
                or reason == "QUEST_ACCEPTED" or reason == "QUEST_TURNED_IN"
            then
                self._pendingPostBootQuestUpdate = true
            end
            self._pendingPostBootReason = self._pendingPostBootReason or reason
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("boot.coalescedMarkDirty")
            end
            return
        end
        if self.timerPending and self.lastReason == "PLAYER_ENTERING_WORLD" then
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("boot.coalescedLoginTimer")
            end
            return
        end
    end
    self.dirty = true
    self.lastReason = reason
    if IsForceReplanReason(reason) then
        self._pendingForceReplan = true
    end
    if immediate == true and JIT_QUEST_CLICK_REASONS[reason] then
        local qID, tKind = nil, nil
        if reason == "manual_yellow_priority" or reason == "class_quest_mode_focus" then
            if CR.Config and type(CR.Config.GetAutoPriorityQuestID) == "function" then
                qID, tKind = CR.Config:GetAutoPriorityQuestID(CR.lastSnapshot)
            elseif CR.Config and CR.Config.charDb then
                qID = CR.Config.charDb.autoPriorityQuestID
                tKind = CR.Config.charDb.autoPriorityKind
            end
        elseif CR.Config and type(CR.Config.GetTargetQuests) == "function" then
            local tqs = CR.Config:GetTargetQuests()
            qID = type(tqs) == "table" and tqs[1] or nil
        end
        if type(qID) == "number" and qID > 0 then
            pcall(self.DispatchImmediateQuestHead, self, qID, { reason = reason, targetKind = tKind })
        end
    end
    local delay = customDelay or (immediate and 0 or 0.35)
    if self.timerPending then
        if pushForward and not self._pendingForceReplan then
            -- Allow debounced batch consistency checks to extend their timer cleanly
        elseif not self._pendingDelay or delay >= self._pendingDelay then
            return
        end
    end
    if _G.C_Timer and _G.C_Timer.After then
        self._timerSeq = (self._timerSeq or 0) + 1
        local mySeq = self._timerSeq
        self._pendingDelay = delay
        self.timerPending = true
        _G.C_Timer.After(delay, function()
            if mySeq ~= EventBus._timerSeq then return end
            EventBus.timerPending = nil
            EventBus._pendingDelay = nil
            if not EventBus.dirty then
                if EventBus.activeJob == nil and not EventBus._stageInFlight and EventBus._calcInFlight then
                    NotifyCalculatingProgress(false, 0)
                end
                return
            end
            EventBus.dirty = nil
            local wasSolveInFlight = (EventBus.activeJob ~= nil) or (EventBus._stageInFlight == true)
            local inheritedForce = wasSolveInFlight and (EventBus._pendingForceReplanRun == true) or false
            EventBus.activeJob = nil
            EventBus._pumpJobRef = nil
            EventBus._stageInFlight = false
            EventBus._finishPlanPending = nil
            EventBus._solvePipelineSeq = (EventBus._solvePipelineSeq or 0) + 1
            local pipeSeq = EventBus._solvePipelineSeq

            local reasonThisRun = EventBus.lastReason
            local forceThisRun = (EventBus._pendingForceReplan == true) or inheritedForce
            if CR.currentPlan ~= nil and not IsCombatImmediateReason(reasonThisRun)
                and not forceThisRun and _G.InCombatLockdown and _G.InCombatLockdown() == true
            then
                EventBus._deferredCombatDirtyReason = reasonThisRun or EventBus._deferredCombatDirtyReason or "combat_deferred"
                if CR.Profiler and CR.Profiler.IncCounter then
                    CR.Profiler:IncCounter("combat.deferredMarkDirty")
                end
                if EventBus._calcInFlight then
                    NotifyCalculatingProgress(false, 0)
                end
                return
            end
            EventBus._pendingForceReplan = nil
            if EventBus._pendingAcceptedQuests then
                EventBus._runAcceptedQuests = EventBus._runAcceptedQuests or {}
                for qID in pairs(EventBus._pendingAcceptedQuests) do
                    EventBus._runAcceptedQuests[qID] = true
                end
                EventBus._pendingAcceptedQuests = nil
            end
            if EventBus._pendingTurnedInQuests then
                EventBus._runTurnedInQuests = EventBus._runTurnedInQuests or {}
                for qID in pairs(EventBus._pendingTurnedInQuests) do
                    EventBus._runTurnedInQuests[qID] = true
                end
                EventBus._pendingTurnedInQuests = nil
            end

            -- Single-snapshot capture shared by partial recalc fast path and Stage 1
            local prof = CR.Profiler
            local sn0, snm0 = prof and prof:Begin("MarkDirty:Snapshot")
            CR.Config:Init()
            local snapshot = CR.Compat.CharacterAPI:GetCharacterSnapshot()
            if CR.Navigation.TravelNetwork and snapshot.position and snapshot.position.uiMapID then
                CR.Navigation.TravelNetwork:HydrateFromClient(snapshot.position.uiMapID)
            end
            CR.Config:PruneResolvedSkips(snapshot)
            local skippedQuests, skippedNodes, skippedActiveQuests = CR.Config:GetSkippedLookup(snapshot.activeQuests)
            if prof and sn0 then prof:End("MarkDirty:Snapshot", sn0, snm0, tostring(reasonThisRun)) end

            if CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
                local hasManual, manualKind, manualQID = EventBus:HasManualTargetWhileAutoOff(snapshot)
                if not hasManual then
                    EventBus:EnterAutoOffIdle(snapshot)
                    if EventBus._calcInFlight then NotifyCalculatingProgress(false, 0) end
                    return
                end
                if manualKind == "poi" then
                    local poiPlan = { mode = "auto", autoOff = true, manualOnly = true, orderedNodes = {}, graph = EventBus._cachedGraph }
                    local autoMod = CR.Automation and CR.Automation.MapPOIRouting
                    if autoMod and autoMod.InjectPOIStep then
                        poiPlan = autoMod:InjectPOIStep(poiPlan, snapshot)
                    end
                    EventBus:DispatchPlan(poiPlan, snapshot)
                    if EventBus._calcInFlight then NotifyCalculatingProgress(false, 0) end
                    return
                end
                if manualKind == "quest" and manualQID then
                    local graphQ = EventBus:GetOrBuildGraph(snapshot)
                    local colQ = CR.Graph.LiveCollapse:Collapse(graphQ, snapshot, { targetSet = { [manualQID] = true } })
                    local cluQ = CR.Graph.SpatialCluster:Build(colQ, true)
                    local cfgQ = {
                        mode = "target",
                        autoPreset = "leveling",
                        targetSubMode = "focused",
                        targetQuests = { manualQID },
                        detourRatio = CR.Config:Get("detourRatio"),
                        solverBudgetMs = CR.Config:Get("solverBudgetMs"),
                        solverPolicy = CR.Config:Get("solverPolicy"),
                    }
                    if _G.C_Timer and type(_G.C_Timer.After) == "function" and CR.Solver.RouteSolver.CreateSolveJob then
                        local jobQ = CR.Solver.RouteSolver:CreateSolveJob(colQ, cluQ, snapshot, cfgQ, CR.Navigation.TravelOracle)
                        EventBus._pendingSnapshot = snapshot
                        EventBus._pendingSkippedNodes = skippedNodes
                        EventBus._pendingSkippedActiveQuests = skippedActiveQuests
                        EventBus._pendingCollapsed = colQ
                        EventBus._pendingModeSig = CR.Solver.RouteSolver.ComputeModeSignature and CR.Solver.RouteSolver:ComputeModeSignature(cfgQ) or nil
                        EventBus._pendingForceReplanRun = true
                        EventBus._pendingAutoOffManualQuest = manualQID
                        EventBus._stageInFlight = false
                        EventBus.activeJob = jobQ
                        local schedQ = CR.BackgroundScheduler
                        local stageDelayQ = (schedQ and schedQ._onUpdateActive and schedQ.GetNextDelay and schedQ:GetNextDelay()) or 0
                        _G.C_Timer.After(stageDelayQ, function()
                            if pipeSeq == EventBus._solvePipelineSeq and EventBus.activeJob == jobQ then
                                EventBus:PumpJob()
                            end
                        end)
                        return
                    end
                    local planQ = CR.Solver.RouteSolver:Solve(colQ, cluQ, snapshot, cfgQ, CR.Navigation.TravelOracle)
                    planQ.autoOff = true
                    planQ.autoOffManualQuest = manualQID
                    EventBus:DispatchPlan(planQ, snapshot)
                    if EventBus._calcInFlight then NotifyCalculatingProgress(false, 0) end
                    return
                end
            end

            -- Instant restore on login/reload without triggering a full solve
            local tryLoginRestore = (reasonThisRun == "PLAYER_ENTERING_WORLD" or EventBus._awaitingLoginRestore == true)
            EventBus._awaitingLoginRestore = nil
            if tryLoginRestore and not forceThisRun and CR.currentPlan == nil then
                if EventBus:TryRestoreSavedState(snapshot) then
                    if EventBus._calcInFlight then
                        NotifyCalculatingProgress(false, 0)
                    end
                    return
                end
            end

            -- Parsimonious partial recalc fast path: time-sliced via BackgroundScheduler when live to avoid frame stutter
            EventBus._activePartialJob = nil
            local function startFullSolveStages()
                if pipeSeq ~= EventBus._solvePipelineSeq then return end
                EventBus._lastCalcProgress = 0
                EventBus._stageInFlight = true
                EventBus._solveStartedWallAt = CR.ClockMs and CR.ClockMs() or nil
                EventBus._solveCpuMs = 0
                EventBus._solveSlices = 0
                EventBus._solveIsInitial = (CR.currentPlan == nil)
                EventBus._stageGraphMs = 0
                EventBus._stageCollapseMs = 0
                EventBus._stageClusterMs = 0
                NotifyCalculatingProgress(true, 0.03, "Reading quests")

                local function runStage3b(graph, collapsed, targets, targetSet, mode, preset, autoPrioID, autoPrioKind, subMode)
                    if pipeSeq ~= EventBus._solvePipelineSeq then
                        if EventBus.activeJob == nil and not EventBus._stageInFlight and EventBus._calcInFlight then
                            NotifyCalculatingProgress(false, 0)
                        end
                        return
                    end
                    local scStart = CR.ClockMs and CR.ClockMs() or 0
                    local sc0, scm0 = prof and prof:Begin("SpatialCluster:Build")
                    local clusters = CR.Graph.SpatialCluster:Build(collapsed, mode == "target" or mode == "dungeon_prep")
                    if prof and sc0 then prof:End("SpatialCluster:Build", sc0, scm0) end
                    EventBus._stageClusterMs = CR.ClockMs and math.max(0, CR.ClockMs() - scStart) or 0
                    local cfg = {
                        mode = mode,
                        autoPreset = preset,
                        targetSubMode = subMode,
                        selectedDungeonID = CR.Config:Get("selectedDungeonID"),
                        reputationFactionID = CR.Config:Get("reputationFactionID"),
                        preferredStartZoneID = (CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone()) or nil,
                        targetQuests = targets,
                        autoPriorityQuestID = autoPrioID,
                        autoPriorityKind = autoPrioKind,
                        detourRatio = CR.Config:Get("detourRatio"),
                        solverBudgetMs = CR.Config:Get("solverBudgetMs"),
                        solverPolicy = CR.Config:Get("solverPolicy"),
                    }
                    local modeSig = CR.Solver.RouteSolver.ComputeModeSignature and CR.Solver.RouteSolver:ComputeModeSignature(cfg) or nil
                    local prevCommitted = EventBus._preJitPlan
                        or ((CR.currentPlan and not CR.currentPlan._isJitHead) and CR.currentPlan)
                        or (CR.Config and CR.Config.GetCommittedPlan and CR.Config:GetCommittedPlan())
                    cfg.stabilize = {
                        prevPlan = prevCommitted,
                        forceReplan = forceThisRun,
                        modeSignature = modeSig,
                        skippedNodes = skippedNodes,
                        skippedQuests = skippedQuests,
                        skippedActiveQuests = skippedActiveQuests,
                        acceptedQuests = EventBus._runAcceptedQuests,
                        turnedInQuests = EventBus._runTurnedInQuests,
                        filterSkippedFn = function(p)
                            FilterSkippedPlanNodes(p, skippedNodes, skippedQuests, skippedActiveQuests)
                        end,
                    }
                    EventBus._pendingSnapshot = snapshot
                    EventBus._pendingSkippedNodes = skippedNodes
                    EventBus._pendingSkippedActiveQuests = skippedActiveQuests
                    EventBus._pendingCollapsed = collapsed
                    EventBus._pendingModeSig = modeSig
                    EventBus._pendingForceReplanRun = forceThisRun
                    local job = CR.Solver.RouteSolver:CreateSolveJob(collapsed, clusters, snapshot, cfg, CR.Navigation.TravelOracle)
                    EventBus._stageInFlight = false
                    EventBus.activeJob = job
                    local sched = CR.BackgroundScheduler
                    local isInit = (CR.currentPlan == nil)
                    local stageDelay = (isInit and 0) or ((sched and sched._onUpdateActive and sched.GetNextDelay and sched:GetNextDelay()) or 0)
                    if _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(stageDelay, function()
                            if pipeSeq == EventBus._solvePipelineSeq and EventBus.activeJob == job then
                                EventBus:PumpJob()
                            end
                        end)
                    else
                        EventBus:PumpJob()
                    end
                end

                local function runStage3(graph)
                    if pipeSeq ~= EventBus._solvePipelineSeq then
                        if EventBus.activeJob == nil and not EventBus._stageInFlight and EventBus._calcInFlight then
                            NotifyCalculatingProgress(false, 0)
                        end
                        return
                    end
                    NotifyCalculatingProgress(true, 0.12, "Clustering")
                    local targets = CR.Config:GetTargetQuests()
                    local targetSet = {}
                    for _, qID in ipairs(targets) do targetSet[qID] = true end
                    local mode = CR.Config:Get("mode")
                    local preset = (CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(snapshot, CR.Config:Get("autoPreset"))) or CR.Config:Get("autoPreset")
                    local pinnedID = CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
                    local autoPrioID, autoPrioKind = nil, nil
                    if mode == "auto" and CR.Config.GetAutoPriorityQuestID then
                        autoPrioID, autoPrioKind = CR.Config:GetAutoPriorityQuestID(snapshot)
                        if autoPrioID then
                            targetSet[autoPrioID] = true
                        end
                    end
                    local subMode = CR.Config:Get("targetSubMode")
                    if mode == "target" and pinnedID and targets[1] == pinnedID then
                        subMode = "focused"
                    end
                    local lcStart = CR.ClockMs and CR.ClockMs() or 0
                    local lc0, lcm0 = prof and prof:Begin("LiveCollapse:Collapse")
                    local collapsed = CR.Graph.LiveCollapse:Collapse(graph, snapshot, {
                        targetSet = targetSet,
                        autoPriorityQuestID = autoPrioID,
                        allowRepeatable = (mode == "auto" and preset == "reputation"),
                        allowPvPQuests = (CR.Config and CR.Config.Get and CR.Config:Get("includePvPQuests") == true) or false,
                        skippedQuests = skippedQuests,
                        skippedNodes = skippedNodes,
                        skippedActiveQuests = skippedActiveQuests,
                    })
                    if prof and lc0 then prof:End("LiveCollapse:Collapse", lc0, lcm0) end
                    EventBus._stageCollapseMs = CR.ClockMs and math.max(0, CR.ClockMs() - lcStart) or 0
                    local sched = CR.BackgroundScheduler
                    if sched and sched._onUpdateActive and _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(0, function()
                            runStage3b(graph, collapsed, targets, targetSet, mode, preset, autoPrioID, autoPrioKind, subMode)
                        end)
                    else
                        runStage3b(graph, collapsed, targets, targetSet, mode, preset, autoPrioID, autoPrioKind, subMode)
                    end
                end

                local function runStage2()
                    if pipeSeq ~= EventBus._solvePipelineSeq then
                        if EventBus.activeJob == nil and not EventBus._stageInFlight and EventBus._calcInFlight then
                            NotifyCalculatingProgress(false, 0)
                        end
                        return
                    end
                    NotifyCalculatingProgress(true, 0.06, "Loading graph")
                    local gStart = CR.ClockMs and CR.ClockMs() or 0
                    local graph = EventBus:GetOrBuildGraph(snapshot)
                    EventBus._stageGraphMs = CR.ClockMs and math.max(0, CR.ClockMs() - gStart) or 0
                    local sched = CR.BackgroundScheduler
                    local isInit = (CR.currentPlan == nil)
                    local stageDelay = (isInit and 0) or ((sched and sched._onUpdateActive and sched.GetNextDelay and sched:GetNextDelay()) or 0)
                    if _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(stageDelay, function()
                            runStage3(graph)
                        end)
                    else
                        runStage3(graph)
                    end
                end

                local sched = CR.BackgroundScheduler
                local isInit = (CR.currentPlan == nil)
                local stageDelay = (isInit and 0) or ((sched and sched._onUpdateActive and sched.GetNextDelay and sched:GetNextDelay()) or 0)
                _G.C_Timer.After(stageDelay, runStage2)
            end

            if not forceThisRun and not wasSolveInFlight and PARTIAL_RECALC_REASONS[reasonThisRun] and CR.currentPlan and CR.currentPlan._isJitHead ~= true and EventBus._cachedGraph then
                local schedP = CR.BackgroundScheduler
                local rsP = CR.Solver and CR.Solver.RouteSolver
                if schedP and _G.C_Timer and type(_G.C_Timer.After) == "function"
                    and rsP and type(rsP.CreatePartialRecalcJob) == "function"
                    and EventBus.TryExecutePartialRecalc == EventBus._defaultTryExecutePartialRecalc
                then
                    local pCfg = EventBus:BuildPartialRecalcConfig(snapshot)
                    local pOpts = {
                        forceReplan = false,
                        acceptedQuests = EventBus._runAcceptedQuests,
                        turnedInQuests = EventBus._runTurnedInQuests,
                        skippedQuests = skippedQuests,
                        skippedNodes = skippedNodes,
                        skippedActiveQuests = skippedActiveQuests,
                    }
                    local pJob = rsP:CreatePartialRecalcJob(CR.currentPlan, EventBus._cachedGraph, snapshot, pCfg, CR.Navigation and CR.Navigation.TravelOracle, pOpts)
                    EventBus._activePartialJob = pJob
                    local function pumpPartial()
                        if pipeSeq ~= EventBus._solvePipelineSeq or EventBus._activePartialJob ~= pJob then
                            return
                        end
                        local baseBudget = pCfg.solverBudgetMs or 2.5
                        local canRun, sliceBudget = true, baseBudget
                        if schedP.AcquireSlice then
                            canRun, sliceBudget = schedP:AcquireSlice("solver", baseBudget)
                        elseif schedP.GetBudgetMs then
                            sliceBudget = schedP:GetBudgetMs("solver", baseBudget)
                        end
                        if not canRun then
                            local retryDelay = (schedP.GetNextDelay and schedP:GetNextDelay()) or 0.016
                            _G.C_Timer.After(retryDelay, pumpPartial)
                            return
                        end
                        local sliceT0 = (_G.debugprofilestop and _G.debugprofilestop()) or 0
                        local ps0, psm0 = prof and prof:Begin("MarkDirty:PartialRecalcSlice")
                        local st, repaired, pStatus = pJob:Step(sliceBudget)
                        if prof and ps0 then prof:End("MarkDirty:PartialRecalcSlice", ps0, psm0, tostring(st == "ready" and pStatus or st)) end
                        local sliceElapsed = (_G.debugprofilestop and (_G.debugprofilestop() - sliceT0)) or 0
                        if st == "running" then
                            local nextDelay = (schedP._onUpdateActive and schedP.GetNextDelay and schedP:GetNextDelay()) or 0
                            _G.C_Timer.After(nextDelay, pumpPartial)
                            return
                        end
                        if pipeSeq ~= EventBus._solvePipelineSeq or EventBus._activePartialJob ~= pJob then
                            return
                        end
                        EventBus._activePartialJob = nil
                        if st == "ready" and pStatus == "consistent_noop" and repaired then
                            EventBus._runAcceptedQuests = nil
                            EventBus._runTurnedInQuests = nil
                            if not EventBus.activeJob and not EventBus._stageInFlight and not EventBus._finishPlanPending then
                                EventBus._inFlightStructSig = nil
                            end
                            CR.lastSnapshot = snapshot
                            if EventBus._calcInFlight then
                                NotifyCalculatingProgress(false, 0)
                            end
                            return
                        elseif st == "ready" and pStatus == "partial_repaired" and repaired then
                            EventBus._runAcceptedQuests = nil
                            EventBus._runTurnedInQuests = nil
                            if not EventBus.activeJob and not EventBus._stageInFlight and not EventBus._finishPlanPending then
                                EventBus._inFlightStructSig = nil
                            end
                            local function finishPartialDispatch()
                                if pipeSeq ~= EventBus._solvePipelineSeq then return end
                                EventBus:DispatchPlan(repaired, snapshot)
                                if EventBus._calcInFlight then
                                    NotifyCalculatingProgress(false, 0)
                                end
                            end
                            local function finishPartialFinalize()
                                if pipeSeq ~= EventBus._solvePipelineSeq then return end
                                local finT0 = (_G.debugprofilestop and _G.debugprofilestop()) or 0
                                repaired = FinalizeSolvedPlan(EventBus, repaired, snapshot, skippedNodes, pCfg)
                                EventBus:SyncQuestieEligibilitySuppressions(repaired.collapsed, snapshot)
                                local finElapsed = (_G.debugprofilestop and (_G.debugprofilestop() - finT0)) or 0
                                if (schedP.IsFrameSpiking and schedP:IsFrameSpiking()) or finElapsed >= 2.0 then
                                    _G.C_Timer.After(0, finishPartialDispatch)
                                else
                                    finishPartialDispatch()
                                end
                            end
                            if (schedP.IsFrameSpiking and schedP:IsFrameSpiking()) or sliceElapsed >= 2.0 then
                                _G.C_Timer.After(0, finishPartialFinalize)
                            else
                                finishPartialFinalize()
                            end
                            return
                        end
                        startFullSolveStages()
                    end
                    local initDelay = (schedP._onUpdateActive and schedP.GetNextDelay and schedP:GetNextDelay()) or 0
                    _G.C_Timer.After(initDelay, pumpPartial)
                    return
                else
                    local pr0, prm0 = prof and prof:Begin("MarkDirty:PartialRecalc")
                    local pStatus = EventBus:TryExecutePartialRecalc(reasonThisRun, forceThisRun, snapshot, skippedQuests, skippedNodes, skippedActiveQuests)
                    if prof and pr0 then prof:End("MarkDirty:PartialRecalc", pr0, prm0, tostring(pStatus)) end
                    if pStatus ~= nil then
                        if EventBus._calcInFlight then
                            NotifyCalculatingProgress(false, 0)
                        end
                        return
                    end
                end
            end

            startFullSolveStages()
        end)
    end
end

function EventBus:PrewarmUI()
    if self._uiPrewarmed then return false end
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then return false end
    self._uiPrewarmed = true
    if CR.UI then
        if CR.UI.VendorAlertBar and CR.UI.VendorAlertBar.EnsureFrame then
            local vf = CR.UI.VendorAlertBar:EnsureFrame()
            if vf and vf.Hide and not (vf.IsShown and vf:IsShown() == true) then vf:Hide() end
        end
        if CR.UI.ClassTrainerAlertBar and CR.UI.ClassTrainerAlertBar.EnsureFrame then
            local tf = CR.UI.ClassTrainerAlertBar:EnsureFrame()
            if tf and tf.Hide and not (tf.IsShown and tf:IsShown() == true) then tf:Hide() end
        end
        if CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.EnsureFrame then
            local df = CR.UI.DungeonRecommendBar:EnsureFrame()
            if df and df.Hide and not (df.IsShown and df:IsShown() == true) then df:Hide() end
        end
        if CR.UI.ProfessionRecommendBar and CR.UI.ProfessionRecommendBar.EnsureFrame then
            local pf = CR.UI.ProfessionRecommendBar:EnsureFrame()
            if pf and pf.Hide and not (pf.IsShown and pf:IsShown() == true) then pf:Hide() end
        end
        if CR.UI.ClassQuestBar and CR.UI.ClassQuestBar.EnsureFrame then
            local cf = CR.UI.ClassQuestBar:EnsureFrame()
            if cf and cf.Hide and not (cf.IsShown and cf:IsShown() == true) then cf:Hide() end
        end
        if CR.UI.TrackerDock and CR.UI.TrackerDock.EnsureFrame then
            CR.UI.TrackerDock:EnsureFrame()
        end
    end
    if CR.Navigation then
        if CR.Navigation.Arrow and CR.Navigation.Arrow.EnsureFrame then
            CR.Navigation.Arrow:EnsureFrame()
        end
        if CR.Navigation.MapLines and CR.Navigation.MapLines.PrewarmPools then
            CR.Navigation.MapLines:PrewarmPools()
        end
    end
    return true
end

local function OnBagDebounceTimer()
    EventBus._bagCheckPending = nil
    local ev = EventBus._bagDirtyFlag and "BAG_UPDATE_DELAYED" or EventBus._bagCheckEvent
    EventBus._bagDirtyFlag = nil
    EventBus:HandleBagOrDurabilityUpdate(ev)
end

local function OnQuestDebounceTimer()
    EventBus._questProgPending = nil
    EventBus:HandleQuestProgressUpdate(EventBus._questProgEvent)
end

local function OnQuestPOIDebounceTimer()
    EventBus._questPoiPending = nil
    EventBus:HandleQuestPOIUpdate(EventBus._questPoiEvent)
end

local function OnBuffCooldownTimer()
    EventBus._buffCheckPending = nil
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then
        EventBus._combatDeferredBuffCheck = true
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter("combat.deferredBuffCheck")
        end
        return
    end
    local prof = CR.Profiler
    local bt0, bm0 = prof and prof:Begin("OnBuffCooldownTimer")
    local xpChanged = CR.UI.XPBuffBar and CR.UI.XPBuffBar.RefreshIfChanged
        and CR.UI.XPBuffBar:RefreshIfChanged(CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
    if xpChanged then
        ScheduleDockRelayout(0.05)
    end
    if CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetHearthstoneReady
        and CR.lastSnapshot and CR.lastSnapshot.hearthReady ~= nil
    then
        local nowReady = CR.Compat.CharacterAPI:GetHearthstoneReady()
        if nowReady ~= CR.lastSnapshot.hearthReady then
            CR.lastSnapshot.hearthReady = nowReady
            if CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
                CR.Navigation.TravelOracle:ClearCache(true, true)
            end
            EventBus:MarkDirty("hearth_cooldown_changed", false)
        end
    end
    if prof and bt0 then prof:End("OnBuffCooldownTimer", bt0, bm0) end
end

function EventBus:IsCombatLogRestricted()
    if type(_G.issecretvalue) == "function" or type(_G.C_Secrets) == "table" then
        return true
    end
    if type(_G.CombatLogGetCurrentEventInfo) ~= "function" then
        return true
    end
    local toc = CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetTOCVersion
        and CR.Compat.Flavor:GetTOCVersion() or 0
    if type(toc) == "number" and (toc >= 120000 or toc == 16001) then
        return true
    end
    return false
end

function EventBus:UpdateCombatLogRegistration(inDungeon)
    local frame = self.frame
    if not frame then return end
    if inDungeon == true then
        if self:IsCombatLogRestricted() then
            self._cleuRegistered = false
            return
        end
        if not self._cleuRegistered and type(frame.RegisterEvent) == "function" then
            local ok = pcall(frame.RegisterEvent, frame, "COMBAT_LOG_EVENT_UNFILTERED")
            if ok then self._cleuRegistered = true end
        end
    else
        if self._cleuRegistered and type(frame.UnregisterEvent) == "function" then
            pcall(frame.UnregisterEvent, frame, "COMBAT_LOG_EVENT_UNFILTERED")
            self._cleuRegistered = false
        end
    end
end

function EventBus:InstallResetInstancesHook()
    if self._resetInstancesHooked then return end
    if type(_G.hooksecurefunc) == "function" and type(_G.ResetInstances) == "function" then
        self._resetInstancesHooked = true
        pcall(_G.hooksecurefunc, "ResetInstances", function()
            local dpProg = CR.Automation and CR.Automation.DungeonProgress
            if dpProg and dpProg.ResetInstanceKills then
                dpProg:ResetInstanceKills()
            end
            if CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus then
                CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
            end
        end)
    end
end

--- Detects party/raid instance enter/exit transitions, persisting activeDungeonInstanceName across reloads and setting exitedDungeonID on exit.
function EventBus:HandleDungeonInstanceTransition()
    local inInst, instType = nil, nil
    if type(_G.IsInInstance) == "function" then
        local okI, a, b = pcall(_G.IsInInstance)
        if okI then inInst, instType = a, b end
    end
    local curInDungeon = (inInst == true and (instType == "party" or instType == "raid")) == true
    local charDb = CR.Config and CR.Config.charDb
    local prevInDungeon = (CR.lastSnapshot and CR.lastSnapshot.inDungeonInstance == true)
        or (charDb ~= nil and charDb.activeDungeonInstanceName ~= nil)
        or false
    local prevInstName = (CR.lastSnapshot and CR.lastSnapshot.instanceName)
        or (charDb and charDb.activeDungeonInstanceName)
        or nil

    local curInstName = nil
    local curInstID = nil
    if curInDungeon then
        if type(_G.GetInstanceInfo) == "function" then
            local okN, n, _, _, _, _, _, _, id = pcall(_G.GetInstanceInfo)
            if okN then
                if type(n) == "string" and n ~= "" then curInstName = n end
                if type(id) == "number" and id > 0 then curInstID = id end
            end
        end
        if not curInstName and type(_G.GetRealZoneText) == "function" then
            local okZ, zn = pcall(_G.GetRealZoneText)
            if okZ and type(zn) == "string" and zn ~= "" then curInstName = zn end
        end
        if not curInstName and type(_G.GetZoneText) == "function" then
            local okZ, zn = pcall(_G.GetZoneText)
            if okZ and type(zn) == "string" and zn ~= "" then curInstName = zn end
        end
    end

    if charDb then
        if curInDungeon then
            charDb.activeDungeonInstanceName = curInstName or true
            charDb.exitedDungeonID = nil
        elseif prevInDungeon then
            charDb.activeDungeonInstanceName = nil
            local curMode = CR.Config.Get and CR.Config:Get("mode")
            local selID = (curMode == "dungeon_prep") and CR.Config:Get("selectedDungeonID") or nil
            local dp = CR.Solver and CR.Solver.DungeonPrep
            if selID and (type(prevInstName) ~= "string" or not dp or not dp.DoesInstanceMatchDungeon
                or dp:DoesInstanceMatchDungeon(prevInstName, selID, CR.lastSnapshot))
            then
                charDb.exitedDungeonID = selID
                if CR.Config.ClearCommittedPlan then
                    CR.Config:ClearCommittedPlan()
                end
            end
        end
    end

    self:UpdateCombatLogRegistration(curInDungeon)

    local dpProg = CR.Automation and CR.Automation.DungeonProgress
    if dpProg and dpProg.OnInstanceStateChanged then
        dpProg:OnInstanceStateChanged(curInDungeon, curInstID, curInstName, prevInDungeon, prevInstName)
    end

    if CR.lastSnapshot then
        CR.lastSnapshot.inDungeonInstance = curInDungeon
        CR.lastSnapshot.instanceName = curInstName
        CR.lastSnapshot.instanceID = curInstID
    end
    if curInDungeon and self:ShouldHideDungeonNavigation(CR.lastSnapshot) then
        self._lastSteerKey = nil
        self._lastSteerNodeID = nil
        CR.lastAreaRes = nil
        CR.lastNearbyPickups = nil
        CR.lastMediumTermPickup = nil
        if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
            CR.Navigation.TerrainPathfinder:Cancel()
        end
        if CR.Navigation and CR.Navigation.MapLines then
            if CR.Navigation.MapLines.ClearPreviewLegs then CR.Navigation.MapLines:ClearPreviewLegs(true) end
            if CR.Navigation.MapLines.Clear then CR.Navigation.MapLines:Clear() end
        end
        if CR.Navigation and CR.Navigation.Arrow and CR.Navigation.Arrow.Clear then
            CR.Navigation.Arrow:Clear()
        end
    end

    if curInDungeon ~= prevInDungeon then
        if curInDungeon then
            if CR.UI and CR.UI.DungeonRecommendBar then
                CR.UI.DungeonRecommendBar._dismissed = false
            end
            if type(_G.RequestRaidInfo) == "function" then
                pcall(_G.RequestRaidInfo)
            end
        end
        if CR.lastSnapshot then
            if CR.currentPlan and CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnPlanUpdated then
                CR.Automation.RouteQuestTracker:OnPlanUpdated(CR.currentPlan, CR.lastSnapshot)
            end
        end
        if CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus then
            CR.UI.DungeonRecommendBar:RefreshInDungeonStatus(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
        end
        return true
    end
    return false
end

function EventBus:DetectCompletedRepeatableOnNpc()
    local qID = _G.GetQuestID and _G.GetQuestID()
    if type(qID) ~= "number" or qID <= 0 then return false end
    local g = (CR.currentPlan and CR.currentPlan.graph) or self._cachedGraph
    local qRec = g and g.quests and g.quests[qID]
    local isRep = (qRec and qRec.isRepeatable == true)
    if not isRep and CR.PrebuiltGraphs then
        local profName = CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile()
        local ds = profName and CR.PrebuiltGraphs[profName]
        local raw = ds and ds.quests and ds.quests[qID]
        isRep = (raw and raw.rp == true) or false
    end
    if isRep and type(_G.GetRewardXP) == "function" then
        local ok, xp = pcall(_G.GetRewardXP)
        if ok and type(xp) == "number" and xp == 0 and CR.Config and CR.Config.MarkRepeatableCompleted then
            CR.Config:MarkRepeatableCompleted(qID)
            return true
        end
    end
    return false
end

function EventBus:EnsureEventFrame()
    if self.frame or not _G.CreateFrame then
        return self.frame
    end
    local frame = _G.CreateFrame("Frame")
    if not frame then return nil end
    local unitFrame = nil
    local unitEvents = { UNIT_AURA = true, UNIT_QUEST_LOG_CHANGED = true, UNIT_SPELLCAST_SUCCEEDED = true }
    for _, ev in ipairs(EventBus.EVENTS) do
        if unitEvents[ev] and type(frame.RegisterUnitEvent) == "function" then
            if not unitFrame then
                unitFrame = _G.CreateFrame("Frame")
            end
            if unitFrame and type(unitFrame.RegisterUnitEvent) == "function" then
                pcall(unitFrame.RegisterUnitEvent, unitFrame, ev, "player")
            else
                pcall(frame.RegisterEvent, frame, ev)
            end
        else
            pcall(frame.RegisterEvent, frame, ev)
        end
    end
    local onEventFn = function(_, event, arg1, arg2, arg3, arg4, arg5)
        if event == "PLAYER_ENTERING_WORLD" then
            CR.Config:Init()
            if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ResetTrackedPlayerZ then
                CR.Navigation.TerrainPathfinder:ResetTrackedPlayerZ()
            end
            if CR.Config.PromoteMaxLevelPreset then
                CR.Config:PromoteMaxLevelPreset(CR.lastSnapshot)
            end
            if CR.Navigation and CR.Navigation.RetailNavBridge and CR.Navigation.RetailNavBridge.InvalidateCaches then
                CR.Navigation.RetailNavBridge:InvalidateCaches()
            end
            EventBus:InstallResetInstancesHook()
            EventBus:HandleDungeonInstanceTransition()
            if CR.lastSnapshot and CR.lastSnapshot.inDungeonInstance and type(_G.RequestRaidInfo) == "function" then
                pcall(_G.RequestRaidInfo)
            end
            EventBus._wasInTransit = nil
            EventBus._flightDisplayActive = nil
            EventBus._deferredTransitReason = nil
            EventBus._activeFlightStart = nil
            EventBus._pendingTaxiFlight = nil
            EventBus._awaitingTaxiStart = nil
            if CR.Navigation.TravelNetwork and CR.Navigation.TravelNetwork.RestorePersistedNodes then
                CR.Navigation.TravelNetwork:RestorePersistedNodes()
            end
            if CR.Navigation.TravelNetwork and CR.Navigation.TravelNetwork.InvalidateEplTowerControlCache then
                CR.Navigation.TravelNetwork:InvalidateEplTowerControlCache()
            end
            if (EventBus._activeBoatRide or EventBus._boatWatch) and EventBus.SampleBoatTransit then
                local capB = CR.Compat and CR.Compat.CharacterAPI
                local posB = capB and capB.GetPosition and capB:GetPosition()
                if posB then EventBus:SampleBoatTransit(posB) end
            end
            if CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnEnteringWorld then
                CR.Automation.RouteQuestTracker:OnEnteringWorld()
            end
            EventBus:InvalidateGraphCache()
            if CR.Compat.QuestAPI and CR.Compat.QuestAPI.ClearRecentlyCompleted then
                CR.Compat.QuestAPI:ClearRecentlyCompleted()
            end
            if CR.Compat.CharacterAPI then
                if CR.Compat.CharacterAPI.InvalidateReputations then CR.Compat.CharacterAPI:InvalidateReputations() end
                if CR.Compat.CharacterAPI.InvalidateSkills then CR.Compat.CharacterAPI:InvalidateSkills() end
                if CR.Compat.CharacterAPI.InvalidateSpells then CR.Compat.CharacterAPI:InvalidateSpells() end
            end
            if CR.Navigation.TravelNetwork and CR.Navigation.TravelNetwork.HydrateContinents then
                local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
                CR.Navigation.TravelNetwork:HydrateContinents(pos and pos.uiMapID)
            end
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:InstallHooks() end
            if CR.UI.TrackerDock then CR.UI.TrackerDock:InstallTrackerHooks() end
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.InitBagMarkers then
                CR.Automation.VendorRouting:InitBagMarkers()
            end
            EventBus:InstallWorldInteractHook()
            if CR.Automation.MapPOIRouting then
                if CR.Automation.MapPOIRouting.InstallHooks then CR.Automation.MapPOIRouting:InstallHooks() end
                if CR.Automation.MapPOIRouting.RestorePersistedPOI then CR.Automation.MapPOIRouting:RestorePersistedPOI() end
            end
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(1.0, function()
                    EventBus:PrewarmUI()
                end)
            end
            -- Give Edit Mode a moment after login/reload to finish placing ObjectiveTrackerFrame
            if CR.currentPlan == nil then
                EventBus._awaitingLoginRestore = true
            end
            EventBus:MarkDirty(event, false, 0.65)
            return
        elseif event == "PLAYER_LOGOUT" then
            EventBus:SaveSessionState()
            return
        elseif event == "EDIT_MODE_LAYOUTS_UPDATED" then
            if CR.UI.TrackerDock then
                CR.UI.TrackerDock:ReleaseHost(false)
                if CR.UI.TrackerDock.ScheduleRelayout then
                    CR.UI.TrackerDock:ScheduleRelayout(0.2)
                else
                    CR.UI.TrackerDock:Relayout()
                end
            end
            return
        elseif event == "ADDON_LOADED" then
            EventBus:InvalidateGraphCache()
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:InstallHooks() end
            if CR.UI.TrackerDock then CR.UI.TrackerDock:InstallTrackerHooks() end
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.InitBagMarkers then
                CR.Automation.VendorRouting:InitBagMarkers()
            end
            EventBus:InstallWorldInteractHook()
            EventBus:InstallTaxiTakeHook()
            return
        elseif event == "TAXIMAP_OPENED" then
            EventBus:RecordTargetInteraction("TAXIMAP_OPENED")
            EventBus:InstallTaxiTakeHook()
            local newlyLearned, curNodeID = 0, nil
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            if net and net.ObserveTaxiMap then
                local _, learned, detectedID = net:ObserveTaxiMap()
                newlyLearned = learned or 0
                curNodeID = detectedID
            end
            local charKnown = CR.Config and CR.Config.charDb and CR.Config.charDb.knownFlightNodes
            if CR.lastSnapshot and charKnown then
                CR.lastSnapshot.knownFlightNodes = CR.lastSnapshot.knownFlightNodes or {}
                for k, v in pairs(charKnown) do
                    if v == true then CR.lastSnapshot.knownFlightNodes[k] = true end
                end
            end
            local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                or (CR.lastSnapshot and CR.lastSnapshot.position)
            EventBus._lastTaxiMapOrigin = curNodeID and {
                nodeID = curNodeID,
                at = (_G.GetTime and _G.GetTime()) or 0,
                pos = pos,
            } or nil
            if pos and CR.lastSnapshot then
                CR.lastSnapshot.position = pos
            end
            if not curNodeID and net and pos then
                local wPos = (net.ToWorldPos and net:ToWorldPos(pos)) or pos
                local bestD = 85
                local pFac = (CR.lastSnapshot and CR.lastSnapshot.faction)
                    or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
                    or "Alliance"
                for nid, fpNode in pairs(net.FLIGHT_NODES or {}) do
                    if type(nid) == "number" and fpNode and (fpNode.instanceID or 1) == (wPos.instanceID or 1)
                        and (not net.IsFactionMatch or net:IsFactionMatch(fpNode.faction, pFac))
                    then
                        local d = net:PlanarDistance(wPos, fpNode)
                        if d <= bestD then
                            bestD = d
                            curNodeID = nid
                        end
                    end
                end
            end
            local pruned = 0
            if net and CR.currentPlan and type(CR.currentPlan.orderedNodes) == "table" then
                local kept = {}
                for _, n in ipairs(CR.currentPlan.orderedNodes) do
                    if n and n.kind == "discover_fp" and n.flightNode and net.IsFlightNodeKnown and net:IsFlightNodeKnown(n.flightNode, CR.lastSnapshot) then
                        pruned = pruned + 1
                    else
                        kept[#kept + 1] = n
                    end
                end
                if pruned > 0 then
                    CR.currentPlan.orderedNodes = kept
                end
            end
            local dispatched = false
            local oracle = CR.Navigation and CR.Navigation.TravelOracle
            if curNodeID and oracle and oracle.SetActiveTaxiMapOrigin then
                oracle:SetActiveTaxiMapOrigin(curNodeID, pos)
                oracle._committedJourney = nil
                if oracle.ClearCache then
                    oracle:ClearCache(true)
                end
                if CR.currentPlan and type(CR.currentPlan.orderedNodes) == "table" and #CR.currentPlan.orderedNodes > 0 and CR.lastSnapshot then
                    EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
                    dispatched = true
                end
            end
            if newlyLearned > 0 or pruned > 0 then
                if not dispatched and oracle and oracle.ClearCache then
                    oracle:ClearCache(true)
                end
                local activeLeg = CR.activeJourney and CR.activeJourney.legs and CR.activeJourney.legs[CR.activeLegIdx or 1]
                if not dispatched and (pruned > 0 or (activeLeg and activeLeg.kind == "discover_fp")) and CR.currentPlan and CR.lastSnapshot then
                    EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
                end
                if pruned > 0 then
                    EventBus:MarkDirty("fp_discovered")
                end
            end
            if CR.Automation and CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                CR.Automation.MapPOIRouting:CheckArrival(pos, "TAXIMAP_OPENED")
            end
            EventBus:VerifyNpcQuestEligibility("TAXIMAP_OPENED")
            if CR.UI and CR.UI.TaxiHighlight and CR.UI.TaxiHighlight.Refresh then
                CR.UI.TaxiHighlight:Refresh(curNodeID)
                if _G.C_Timer and _G.C_Timer.After then
                    local hlOrig = curNodeID
                    _G.C_Timer.After(0, function()
                        if CR.UI and CR.UI.TaxiHighlight and CR.UI.TaxiHighlight.Refresh then
                            CR.UI.TaxiHighlight:Refresh(hlOrig)
                        end
                    end)
                end
            end
            return
        elseif event == "TAXIMAP_CLOSED" then
            if CR.UI and CR.UI.TaxiHighlight and CR.UI.TaxiHighlight.Hide then
                CR.UI.TaxiHighlight:Hide()
            end
            local oracle = CR.Navigation and CR.Navigation.TravelOracle
            if oracle and oracle.ClearActiveTaxiMapOrigin then
                oracle:ClearActiveTaxiMapOrigin()
            end
            local now = (_G.GetTime and _G.GetTime()) or 0
            local onTaxiNow = (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or false
            local pendingTakeoff = (EventBus._pendingTaxiFlight and (now - (EventBus._pendingTaxiFlight.at or 0)) <= 5)
                or (EventBus._awaitingTaxiStart and (now - (EventBus._awaitingTaxiStart.at or 0)) <= 5)
                or false
            if onTaxiNow then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                EventBus:EnterActiveFlightDisplay(pos)
            elseif not pendingTakeoff and CR.activeJourney and CR.activeJourney.taxiIntentPromoted == true
                and CR.currentPlan and CR.lastSnapshot
            then
                if oracle then
                    oracle._committedJourney = nil
                    if oracle.ClearCache then
                        oracle:ClearCache(true)
                    end
                end
                EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot)
            end
            return
        elseif event == "MERCHANT_SHOW" then
            EventBus:RecordTargetInteraction("MERCHANT_SHOW")
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnMerchantShow then
                CR.Automation.VendorRouting:OnMerchantShow()
            end
            if CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                CR.Automation.MapPOIRouting:CheckArrival(pos, "MERCHANT_SHOW")
            end
            EventBus:VerifyNpcQuestEligibility("MERCHANT_SHOW")
            return
        elseif event == "AUCTION_HOUSE_SHOW" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnAuctionHouseShow then
                CR.Automation.VendorRouting:OnAuctionHouseShow()
            end
            if CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                CR.Automation.MapPOIRouting:CheckArrival(pos, "AUCTION_HOUSE_SHOW")
            end
            return
        elseif event == "MAIL_SHOW" then
            if CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                CR.Automation.MapPOIRouting:CheckArrival(pos, "MAIL_SHOW")
            end
            return
        elseif event == "MAIL_CLOSED" then
            return
        elseif event == "MERCHANT_CLOSED" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnMerchantClosed then
                CR.Automation.VendorRouting:OnMerchantClosed()
            end
            return
        elseif event == "AUCTION_HOUSE_CLOSED" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnAuctionHouseClosed then
                CR.Automation.VendorRouting:OnAuctionHouseClosed()
            end
            return
        elseif event == "BANKFRAME_CLOSED" then
            if CR.Automation.VendorRouting and CR.Automation.VendorRouting.OnBankClosed then
                CR.Automation.VendorRouting:OnBankClosed()
            end
            return
        elseif event == "TRAINER_SHOW" then
            EventBus:RecordTargetInteraction("TRAINER_SHOW")
            if CR.Automation.ClassTrainerRouting and CR.Automation.ClassTrainerRouting.OnTrainerShow then
                CR.Automation.ClassTrainerRouting:OnTrainerShow()
            end
            if CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                CR.Automation.MapPOIRouting:CheckArrival(pos, "TRAINER_SHOW")
            end
            EventBus:VerifyNpcQuestEligibility("TRAINER_SHOW")
            return
        elseif event == "LEARNED_SPELL_IN_TAB" then
            if CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.InvalidateSpells then
                CR.Compat.CharacterAPI:InvalidateSpells()
            end
            if CR.Navigation and CR.Navigation.RetailNavBridge and CR.Navigation.RetailNavBridge.InvalidateCaches then
                CR.Navigation.RetailNavBridge:InvalidateCaches()
            end
            return
        elseif event == "TRAINER_UPDATE" then
            if CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.InvalidateSpells then
                CR.Compat.CharacterAPI:InvalidateSpells()
            end
            if CR.Automation.ClassTrainerRouting and CR.Automation.ClassTrainerRouting.OnTrainerUpdate then
                CR.Automation.ClassTrainerRouting:OnTrainerUpdate()
            end
            return
        elseif event == "TRAINER_CLOSED" then
            if CR.Automation.ClassTrainerRouting and CR.Automation.ClassTrainerRouting.OnTrainerClosed then
                CR.Automation.ClassTrainerRouting:OnTrainerClosed()
            end
            return
        elseif event == "BAG_UPDATE_DELAYED" or event == "UPDATE_INVENTORY_DURABILITY" then
            if event == "BAG_UPDATE_DELAYED" then
                EventBus._bagDirtyFlag = true
                EventBus._bagScanRev = (EventBus._bagScanRev or 0) + 1
            end
            EventBus._bagCheckEvent = EventBus._bagDirtyFlag and "BAG_UPDATE_DELAYED" or event
            if not EventBus._bagCheckPending and _G.C_Timer and _G.C_Timer.After then
                EventBus._bagCheckPending = true
                _G.C_Timer.After(0.35, OnBagDebounceTimer)
            elseif not (_G.C_Timer and _G.C_Timer.After) then
                local ev = EventBus._bagDirtyFlag and "BAG_UPDATE_DELAYED" or event
                EventBus._bagDirtyFlag = nil
                EventBus:HandleBagOrDurabilityUpdate(ev)
            end
            return
        elseif event == "PLAYER_DEAD" then
            if CR.Compat and CR.Compat.CharacterAPI then
                local pos = CR.Compat.CharacterAPI:GetPosition()
                if pos then
                    local copy = {}
                    for k, v in pairs(pos) do copy[k] = v end
                    local ind = (_G.IsIndoors and _G.IsIndoors() == true) or false
                    copy.indoors = ind
                    copy.preferUnderground = ind
                    if _G.GetSubZoneText then
                        local sz = _G.GetSubZoneText()
                        if type(sz) == "string" and sz ~= "" then copy.subZone = sz end
                    end
                    local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
                    if tp then
                        local pz = nil
                        if tp.UpdateTrackedPlayerZ then pz = tp:UpdateTrackedPlayerZ(copy) end
                        if type(pz) ~= "number" and tp.GetTrackedPlayerZ then
                            local net = CR.Navigation and CR.Navigation.TravelNetwork
                            local wp = (net and net.ToWorldPos and net:ToWorldPos(copy)) or copy
                            pz = tp:GetTrackedPlayerZ(wp, (wp and wp.instanceID) or copy.instanceID or 1)
                        end
                        if type(pz) == "number" then copy.z = pz end
                    end
                    CR.Compat.CharacterAPI._lastDeathPos = copy
                    if CR.Config and CR.Config.Init then CR.Config:Init() end
                    if CR.Config and CR.Config.charDb then
                        CR.Config.charDb.lastDeathPos = copy
                    end
                end
                CR.Compat.CharacterAPI._corpseInRange = false
            end
            EventBus:MarkDirty(event, true)
            return
        elseif event == "PLAYER_ALIVE" then
            if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ResetTrackedPlayerZ then
                CR.Navigation.TerrainPathfinder:ResetTrackedPlayerZ()
            end
            if CR.Compat and CR.Compat.CharacterAPI then
                if _G.UnitIsGhost and _G.UnitIsGhost("player") == true then
                    CR.Compat.CharacterAPI._lastGraveyardPos = CR.Compat.CharacterAPI:GetPosition()
                    EventBus._ghostSettleSeq = (EventBus._ghostSettleSeq or 0) + 1
                    local seq = EventBus._ghostSettleSeq
                    if _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(0.55, function()
                            if seq ~= EventBus._ghostSettleSeq then return end
                            if _G.UnitIsGhost and _G.UnitIsGhost("player") == true then
                                CR.Compat.CharacterAPI._lastGraveyardPos = CR.Compat.CharacterAPI:GetPosition()
                                EventBus:MarkDirty("PLAYER_ALIVE_SETTLED", false, 0.05)
                            end
                        end)
                    end
                else
                    EventBus._ghostSettleSeq = (EventBus._ghostSettleSeq or 0) + 1
                    CR.Compat.CharacterAPI._lastDeathPos = nil
                    CR.Compat.CharacterAPI._lastGraveyardPos = nil
                    CR.Compat.CharacterAPI._corpseInRange = false
                    if CR.Config and CR.Config.charDb then
                        CR.Config.charDb.lastDeathPos = nil
                    end
                end
            end
            EventBus:MarkDirty(event, true)
            return
        elseif event == "PLAYER_UNGHOST" then
            EventBus._ghostSettleSeq = (EventBus._ghostSettleSeq or 0) + 1
            if CR.Navigation and CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.ResetTrackedPlayerZ then
                CR.Navigation.TerrainPathfinder:ResetTrackedPlayerZ()
            end
            if CR.Compat and CR.Compat.CharacterAPI then
                CR.Compat.CharacterAPI._lastDeathPos = nil
                CR.Compat.CharacterAPI._lastGraveyardPos = nil
                CR.Compat.CharacterAPI._corpseInRange = false
            end
            if CR.Config and CR.Config.charDb then
                CR.Config.charDb.lastDeathPos = nil
            end
            EventBus:MarkDirty(event, true)
            return
        elseif event == "CORPSE_IN_RANGE" then
            local hasDeadAPI = (type(_G.UnitIsDeadOrGhost) == "function")
                or (type(_G.UnitIsGhost) == "function")
                or (type(_G.UnitIsDead) == "function")
            local liveDeadOrGhost = (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
                or (_G.UnitIsGhost and _G.UnitIsGhost("player") == true)
                or (_G.UnitIsDead and _G.UnitIsDead("player") == true)
            local isConfirmedAlive = hasDeadAPI and not liveDeadOrGhost
            if isConfirmedAlive then
                if CR.Compat and CR.Compat.CharacterAPI then
                    CR.Compat.CharacterAPI._corpseInRange = false
                end
                return
            end
            local head = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
            local wasInRange = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI._corpseInRange == true) or false
            if CR.Compat and CR.Compat.CharacterAPI then
                CR.Compat.CharacterAPI._corpseInRange = true
            end
            if wasInRange and head and head.reason == "at_corpse" then
                return
            end
            EventBus:MarkDirty(event, true)
            return
        elseif event == "CORPSE_OUT_OF_RANGE" then
            local hasDeadAPI = (type(_G.UnitIsDeadOrGhost) == "function")
                or (type(_G.UnitIsGhost) == "function")
                or (type(_G.UnitIsDead) == "function")
            local liveDeadOrGhost = (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
                or (_G.UnitIsGhost and _G.UnitIsGhost("player") == true)
                or (_G.UnitIsDead and _G.UnitIsDead("player") == true)
            local isConfirmedAlive = hasDeadAPI and not liveDeadOrGhost
            local head = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
            local dr = CR.Automation and CR.Automation.DeathRouting
            local headIsDeath = (head ~= nil and dr and dr.IsDeathNode and dr:IsDeathNode(head)) == true
            local wasInRange = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI._corpseInRange == true) or false
            if CR.Compat and CR.Compat.CharacterAPI then
                CR.Compat.CharacterAPI._corpseInRange = false
            end
            if isConfirmedAlive and not headIsDeath then
                if CR.Compat and CR.Compat.CharacterAPI then
                    CR.Compat.CharacterAPI._lastDeathPos = nil
                    CR.Compat.CharacterAPI._lastGraveyardPos = nil
                end
                if CR.Config and CR.Config.charDb then
                    CR.Config.charDb.lastDeathPos = nil
                end
                return
            end
            if not isConfirmedAlive and not wasInRange and headIsDeath and head.reason ~= "at_corpse" then
                return
            end
            EventBus:MarkDirty(event, false)
            return
        elseif event == "HEARTHSTONE_BOUND" then
            CR.Config:Init()
            if CR.Compat.CharacterAPI and CR.Config.charDb then
                CR.Config.charDb.hearthBindPos = CR.Compat.CharacterAPI:GetPosition()
                CR.Config.charDb.hearthBindLocation = (_G.GetBindLocation and _G.GetBindLocation()) or CR.Config.charDb.hearthBindLocation
            end
            if CR.Navigation and CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
                CR.Navigation.TravelOracle:ClearCache()
            end
            EventBus:MarkDirty(event, true)
            return
        elseif event == "PLAYER_REGEN_ENABLED" then
            if CR.Automation.RouteQuestTracker then CR.Automation.RouteQuestTracker:OnCombatEnd() end
            if CR.Navigation.TerrainPathfinder then
                if CR.Navigation.TerrainPathfinder.OnCombatEnd then
                    local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
                    CR.Navigation.TerrainPathfinder:OnCombatEnd(pos, CR.lastSnapshot)
                end
                if CR.Navigation.TerrainPathfinder.TrimIdleEngineCaches then
                    CR.Navigation.TerrainPathfinder:TrimIdleEngineCaches()
                end
            end
            if EventBus._combatDeferredBuffCheck then
                EventBus._combatDeferredBuffCheck = nil
                OnBuffCooldownTimer()
            end
            if EventBus._combatDeferredBagCheck then
                EventBus._combatDeferredBagCheck = nil
                EventBus:HandleBagOrDurabilityUpdate("BAG_UPDATE_DELAYED")
            end
            if EventBus._ahBagScanDeferred or (CR.Automation.VendorRouting and CR.Automation.VendorRouting._ahScanDirty) then
                EventBus:FlushDeferredAHBagScan()
            end
            if EventBus._deferredCombatDirtyReason then
                local defReason = EventBus._deferredCombatDirtyReason
                local defForce = EventBus._deferredCombatForce == true
                EventBus._deferredCombatDirtyReason = nil
                EventBus._deferredCombatForce = nil
                if defForce then EventBus._pendingForceReplan = true end
                EventBus:MarkDirty(defReason, false, 0.15)
            end
            local xpChanged = CR.UI.XPBuffBar and CR.UI.XPBuffBar.RefreshIfChanged
                and CR.UI.XPBuffBar:RefreshIfChanged(CR.UI.TrackerDock and CR.UI.TrackerDock.frame)
            local alertBarsPending = false
            for _, barName in ipairs({ "DungeonRecommendBar", "ProfessionRecommendBar", "ClassQuestBar", "POIAlertBar", "VendorAlertBar", "ClassTrainerAlertBar" }) do
                local bar = CR.UI and CR.UI[barName]
                if bar and bar._pendingCombatRefresh == true then
                    bar._pendingCombatRefresh = nil
                    alertBarsPending = true
                end
            end
            if CR.UI.TrackerDock and (xpChanged or alertBarsPending or CR.UI.TrackerDock._pendingRelayout or CR.UI.TrackerDock._pendingCombatHeight ~= nil) then
                if CR.UI.TrackerDock.ScheduleRelayout then
                    CR.UI.TrackerDock:ScheduleRelayout(0.1)
                else
                    CR.UI.TrackerDock:Relayout()
                end
            end
            return
        elseif event == "UNIT_QUEST_LOG_CHANGED" and arg1 ~= "player" then
            return
        elseif event == "UNIT_AURA" and arg1 ~= "player" then
            return
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            if arg1 == "player" and CR.Automation and CR.Automation.LeyLineRouting and CR.Automation.LeyLineRouting.OnSpellCastOrAura then
                CR.Automation.LeyLineRouting:OnSpellCastOrAura(arg3, CR.lastSnapshot)
            end
            return
        elseif event == "VIGNETTES_UPDATED" or event == "VIGNETTE_MINIMAP_UPDATED" then
            if CR.Automation and CR.Automation.LeyLineRouting and CR.Automation.LeyLineRouting.OnVignettesUpdated then
                CR.Automation.LeyLineRouting:OnVignettesUpdated()
            end
            return
        elseif event == "AREA_POIS_UPDATED" then
            local curMap = CR.lastSnapshot and CR.lastSnapshot.position and CR.lastSnapshot.position.uiMapID
            if curMap == 1423 or curMap == 1422 then
                local net = CR.Navigation and CR.Navigation.TravelNetwork
                if net and net.RefreshEplTowerControl and net:RefreshEplTowerControl(CR.lastSnapshot) then
                    if CR.Navigation.TravelOracle and CR.Navigation.TravelOracle.ClearCache then
                        CR.Navigation.TravelOracle:ClearCache(false, true)
                    end
                    EventBus:MarkDirty("AREA_POIS_UPDATED", false, 0.5)
                end
            end
            return
        elseif event == "UNIT_AURA" or event == "BAG_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_COOLDOWN" then
            if event == "SPELL_UPDATE_COOLDOWN" and CR.Navigation and CR.Navigation.RetailNavBridge and CR.Navigation.RetailNavBridge.InvalidateCaches then
                CR.Navigation.RetailNavBridge:InvalidateCaches()
            end
            if event == "UNIT_AURA" and CR.Automation and CR.Automation.LeyLineRouting and CR.Automation.LeyLineRouting.OnSpellCastOrAura then
                CR.Automation.LeyLineRouting:OnSpellCastOrAura(nil, CR.lastSnapshot)
            end
            if not EventBus._buffCheckPending and _G.C_Timer and _G.C_Timer.After then
                EventBus._buffCheckPending = true
                _G.C_Timer.After(0.25, OnBuffCooldownTimer)
            end
            return
        elseif event == "SUPER_TRACKING_CHANGED" then
            if CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.OnSuperTrackingChanged then
                CR.Automation.RouteQuestTracker:OnSuperTrackingChanged()
            end
            return
        elseif event == "QUEST_WATCH_UPDATE" then
            if CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.IsSyncingWatches
                and CR.Automation.RouteQuestTracker:IsSyncingWatches()
            then
                return
            end
            EventBus._questProgEvent = event
            if not EventBus._questProgPending and _G.C_Timer and _G.C_Timer.After then
                EventBus._questProgPending = true
                _G.C_Timer.After(0.15, OnQuestDebounceTimer)
            elseif not (_G.C_Timer and _G.C_Timer.After) then
                EventBus:HandleQuestProgressUpdate(event)
            end
            return
        elseif event == "UI_ERROR_MESSAGE" then
            EventBus:CancelPendingSilentNpcCheck()
            return
        elseif event == "LOOT_OPENED" or event == "PLAYER_TARGET_CHANGED" then
            EventBus:RecordTargetInteraction(event)
            return
        elseif event == "GOSSIP_SHOW" or event == "QUEST_GREETING" or event == "QUEST_DETAIL"
            or event == "QUEST_PROGRESS" or event == "BANKFRAME_OPENED"
        then
            EventBus:RecordTargetInteraction(event)
            if event == "QUEST_DETAIL" or event == "QUEST_PROGRESS" then
                EventBus:DetectCompletedRepeatableOnNpc()
            end
            if (event == "GOSSIP_SHOW" or event == "BANKFRAME_OPENED") and CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.CheckArrival then
                local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition())
                    or (CR.lastSnapshot and CR.lastSnapshot.position)
                CR.Automation.MapPOIRouting:CheckArrival(pos, event)
            end
            EventBus:VerifyNpcQuestEligibility(event)
            return
        elseif event == "QUEST_COMPLETE" then
            EventBus:RecordTargetInteraction("QUEST_COMPLETE")
            EventBus:DetectCompletedRepeatableOnNpc()
            return
        elseif event == "QUEST_TURNED_IN" then
            if type(arg1) == "number" and arg1 > 0 then
                EventBus:RecordTargetInteraction("QUEST_TURNED_IN", { questID = arg1 })
            end
            if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.MarkPassiveSuperTrackWindow then
                CR.Automation.RouteQuestTracker:MarkPassiveSuperTrackWindow(0.6)
            end
            EventBus:CancelPendingSilentNpcCheck()
            CR.Config:Init()
            if type(arg1) == "number" and arg1 > 0 then
                EventBus._lastTurnedInQuestID = arg1
                local gRep = (CR.currentPlan and CR.currentPlan.graph) or EventBus._cachedGraph
                local qRecRep = gRep and gRep.quests and gRep.quests[arg1]
                local isRepDone = (qRecRep and qRecRep.isRepeatable == true)
                if not isRepDone and CR.PrebuiltGraphs then
                    local profName = CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile()
                    local ds = profName and CR.PrebuiltGraphs[profName]
                    local raw = ds and ds.quests and ds.quests[arg1]
                    isRepDone = (raw and raw.rp == true) or false
                end
                if isRepDone and CR.Config.MarkRepeatableCompleted then
                    CR.Config:MarkRepeatableCompleted(arg1)
                end
                if CR.Compat.QuestAPI and CR.Compat.QuestAPI.MarkQuestCompleted then
                    CR.Compat.QuestAPI:MarkQuestCompleted(arg1)
                end
                if CR.Compat.QuestAPI and CR.Compat.QuestAPI.ClearQuestObjectiveCache then
                    CR.Compat.QuestAPI:ClearQuestObjectiveCache(arg1)
                end
                EventBus._pendingTurnedInQuests = EventBus._pendingTurnedInQuests or {}
                EventBus._pendingTurnedInQuests[arg1] = true
                if CR.Config.RevalidateIneligibleQuestsForZone then
                    local g = (CR.currentPlan and CR.currentPlan.graph) or EventBus._cachedGraph
                    local qRec = g and g.quests and g.quests[arg1]
                    local zID = (qRec and qRec.zoneMapID)
                        or (CR.lastSnapshot and CR.lastSnapshot.position and CR.lastSnapshot.position.uiMapID)
                    local capPos = CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition and CR.Compat.CharacterAPI:GetPosition()
                    local turninPos = (qRec and qRec.finishers and qRec.finishers[1])
                        or capPos
                        or (CR.lastSnapshot and CR.lastSnapshot.position)
                    local cleared = CR.Config:RevalidateIneligibleQuestsForZone(zID, "QUEST_TURNED_IN", turninPos)
                    for _, cqID in ipairs(cleared or {}) do
                        ApplyQuestieRuntimeUnsuppress(cqID)
                        ClearCollapsedIneligibleLock(cqID)
                    end
                end
            end
            EventBus._lastAreasKey = nil
            EventBus._lastAreasResult = nil
            EventBus._inFlightStructSig = nil
            if CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID and arg1 == CR.Config.charDb.manualPinnedQuestID then
                CR.Config:ClearTargets()
                CR.Config:Set("mode", "auto")
            elseif CR.Config.Get and CR.Config:Get("mode") == "target"
                and CR.Config.charDb and CR.Config.charDb.activeCampaignLabel
                and type(CR.Config.charDb.targetQuests) == "table" and #CR.Config.charDb.targetQuests > 0
            then
                local campSnap = CR.lastSnapshot or {}
                local allDone = true
                for _, tqID in ipairs(CR.Config.charDb.targetQuests) do
                    if tqID ~= arg1 and not (CR.IsQuestCompleted and CR.IsQuestCompleted(tqID, campSnap)) then
                        allDone = false
                        break
                    end
                end
                if allDone then
                    local cLabel = CR.Config.charDb.activeCampaignLabel
                    CR:Print("Completed " .. tostring(cLabel) .. " — returning to Auto.")
                    CR.Config:ClearTargets()
                    CR.Config:Set("mode", "auto")
                end
            end
            if CR.Config.charDb and CR.Config.charDb.autoPriorityQuestID and arg1 == CR.Config.charDb.autoPriorityQuestID and CR.Config.ClearAutoPriorityQuestID then
                CR.Config:ClearAutoPriorityQuestID()
            end
            if CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
                if CR.Config.charDb and CR.Config.charDb.autoOffQuestTarget == arg1 then
                    CR.Config.charDb.autoOffQuestTarget = nil
                    EventBus:EnterAutoOffIdle(CR.lastSnapshot)
                    return
                end
            end
            if not EventBus:TryIncrementalPlanAdvance("QUEST_TURNED_IN", arg1) then
                EventBus:MarkDirty(event, false, 0.05)
            end
            return
        elseif event == "QUEST_ACCEPTED" then
            if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.MarkPassiveSuperTrackWindow then
                CR.Automation.RouteQuestTracker:MarkPassiveSuperTrackWindow(0.6)
            end
            EventBus:CancelPendingSilentNpcCheck()
            CR.Config:Init()
            local acceptedID = (type(arg2) == "number" and arg2 > 0 and arg2)
                or (type(arg1) == "number" and arg1 > 0 and arg1)
                or nil
            if acceptedID then
                EventBus:RecordTargetInteraction("QUEST_ACCEPTED", { questID = acceptedID })
                if CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.ClearQuestCompleted then
                    CR.Compat.QuestAPI:ClearQuestCompleted(acceptedID)
                end
                if CR.Automation and CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.OnQuestAccepted then
                    CR.Automation.MapPOIRouting:OnQuestAccepted(acceptedID)
                end
                EventBus._pendingAcceptedQuests = EventBus._pendingAcceptedQuests or {}
                EventBus._pendingAcceptedQuests[acceptedID] = true
                if CR.Config and CR.Config.RemoveSkippedForQuest then
                    CR.Config:RemoveSkippedForQuest(acceptedID)
                end
                if CR.Config and CR.Config.ClearIneligibleQuestForChar then
                    local snap = CR.lastSnapshot
                    CR.Config:ClearIneligibleQuestForChar(acceptedID, {
                        lastTurnedInQuestID = EventBus._lastTurnedInQuestID,
                        level = snap and snap.level,
                        reason = "quest_accepted",
                        reps = CollectTrackedReps(snap),
                    })
                    ApplyQuestieRuntimeUnsuppress(acceptedID)
                end
            end
            if not EventBus._cachedGraph or not EventBus._cachedGraph.quests
                or (acceptedID and not EventBus._cachedGraph.quests[acceptedID])
            then
                EventBus:InvalidateGraphCache()
            else
                EventBus._lastAreasKey = nil
                EventBus._lastAreasResult = nil
                EventBus._inFlightStructSig = nil
            end
            if not EventBus:TryIncrementalPlanAdvance("QUEST_ACCEPTED", acceptedID) then
                EventBus:MarkDirty(event, false, 0.05)
            end
            return
        elseif event == "QUEST_REMOVED" then
            if type(arg1) == "number" and CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.ClearQuestObjectiveCache then
                CR.Compat.QuestAPI:ClearQuestObjectiveCache(arg1)
            end
            if CR.Automation and CR.Automation.RouteQuestTracker and CR.Automation.RouteQuestTracker.MarkPassiveSuperTrackWindow then
                CR.Automation.RouteQuestTracker:MarkPassiveSuperTrackWindow(0.6)
            end
            if CR.Config and CR.Config.charDb and CR.Config.charDb.autoPriorityQuestID and arg1 == CR.Config.charDb.autoPriorityQuestID and CR.Config.ClearAutoPriorityQuestID then
                CR.Config:ClearAutoPriorityQuestID()
            end
            if CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
                if CR.Config.charDb and CR.Config.charDb.autoOffQuestTarget == arg1 then
                    CR.Config.charDb.autoOffQuestTarget = nil
                    EventBus:EnterAutoOffIdle(CR.lastSnapshot)
                    return
                end
            end
            if not EventBus._cachedGraph then
                EventBus:InvalidateGraphCache()
            else
                EventBus._lastAreasKey = nil
                EventBus._lastAreasResult = nil
                EventBus._inFlightStructSig = nil
            end
        elseif event == "PLAYER_LEVEL_UP" then
            if CR.Config and CR.Config.PromoteMaxLevelPreset then
                local newLvl = tonumber(arg1) or (_G.UnitLevel and tonumber(_G.UnitLevel("player"))) or 1
                CR.Config:PromoteMaxLevelPreset({ level = newLvl })
            end
            if CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.InvalidateSpells then
                CR.Compat.CharacterAPI:InvalidateSpells()
            end
            if CR.Automation.ClassTrainerRouting and CR.Automation.ClassTrainerRouting.OnLevelUp then
                CR.Automation.ClassTrainerRouting:OnLevelUp(arg1)
            end
            if CR.Config and CR.Config.RevalidateIneligibleQuestsForZone then
                local cleared = CR.Config:RevalidateIneligibleQuestsForZone(nil, "PLAYER_LEVEL_UP")
                for _, cqID in ipairs(cleared or {}) do
                    ApplyQuestieRuntimeUnsuppress(cqID)
                    ClearCollapsedIneligibleLock(cqID)
                end
            end
            if CR.UI and CR.UI.ModePanel and CR.UI.ModePanel.frame and CR.UI.ModePanel.frame.IsShown and CR.UI.ModePanel.frame:IsShown() then
                CR.UI.ModePanel:Refresh()
            end
            EventBus:InvalidateGraphCache()
        elseif event == "GROUP_ROSTER_UPDATE" then
            local inGroup = ((_G.IsInGroup and _G.IsInGroup() == true) or (_G.IsInRaid and _G.IsInRaid() == true)) == true
            local prevInGroup = (CR.lastSnapshot and CR.lastSnapshot.inGroup == true) == true
            if inGroup ~= prevInGroup then
                EventBus:MarkDirty("GROUP_ROSTER_UPDATE", false, 0.5)
            end
            return
        elseif event == "UPDATE_FACTION" then
            local cap = CR.Compat and CR.Compat.CharacterAPI
            local prevReps = cap and cap._cachedReps
            local trackedList = (cap and cap.TRACKED_REP_FACTIONS) or { 576, 2747 }
            local prevVals = {}
            for _, fid in ipairs(trackedList) do
                prevVals[fid] = prevReps and prevReps[fid] or nil
            end
            if cap and cap.InvalidateReputations then
                cap:InvalidateReputations()
            end
            if CR.currentPlan ~= nil and cap and cap.GetReputations then
                local newReps = cap:GetReputations() or {}
                local anyChanged = false
                for _, fid in ipairs(trackedList) do
                    if newReps[fid] ~= prevVals[fid] then
                        anyChanged = true
                        break
                    end
                end
                if not anyChanged then
                    return
                end
            end
            if CR.Config and CR.Config.RevalidateIneligibleQuestsForZone then
                local cleared = CR.Config:RevalidateIneligibleQuestsForZone(nil, "UPDATE_FACTION")
                for _, cqID in ipairs(cleared or {}) do
                    ApplyQuestieRuntimeUnsuppress(cqID)
                    ClearCollapsedIneligibleLock(cqID)
                end
            end
            local repGoal = CR.Config and CR.Config.charDb and CR.Config.charDb.repFarmGoal
            if repGoal and type(repGoal.factionID) == "number" then
                local lc = CR.Graph and CR.Graph.LiveCollapse
                local snapNow = { reputations = (cap and cap.GetReputations and cap:GetReputations()) or {} }
                local curStanding = (lc and lc.GetCurrentStanding and lc:GetCurrentStanding(repGoal.factionID, snapNow))
                    or snapNow.reputations[repGoal.factionID]
                if type(curStanding) == "number" and curStanding >= (repGoal.targetStanding or 0) then
                    local stLabel = (cap and cap.GetStandingLabel and cap:GetStandingLabel(repGoal.targetStanding or 0)) or tostring(repGoal.targetStanding or 0)
                    local fName = repGoal.factionName or (cap and cap.GetFactionName and cap:GetFactionName(repGoal.factionID)) or ("Faction " .. tostring(repGoal.factionID))
                    CR:Print(string.format("Reached %s with %s! Returning to Dungeon Prep.", stLabel, fName))
                    if CR.StopFactionRepRoute then
                        CR:StopFactionRepRoute(true)
                        return
                    end
                end
            end
            EventBus:MarkDirty("UPDATE_FACTION", false, 0.5)
            return
        elseif event == "SKILL_LINES_CHANGED" or event == "CHAT_MSG_SKILL" or event == "TRADE_SKILL_UPDATE" then
            local cap = CR.Compat and CR.Compat.CharacterAPI
            if cap and cap.InvalidateSpells then cap:InvalidateSpells() end
            local function buildProfSig(skillsTbl)
                if type(skillsTbl) ~= "table" or not (cap and cap.PROFESSION_NAME_TO_ID) then
                    return ""
                end
                local parts = {}
                local lcSig = CR.Graph and CR.Graph.LiveCollapse
                local activeQ = CR.lastSnapshot and CR.lastSnapshot.activeQuests
                local qReqsByKey = {}
                if lcSig and lcSig.GetFinisherMinSkill and type(activeQ) == "table" then
                    local qMap = CR.currentPlan and CR.currentPlan.graph and CR.currentPlan.graph.quests
                    for qID, aq in pairs(activeQ) do
                        local rec = qMap and qMap[qID]
                        local req = lcSig:GetFinisherMinSkill(rec, aq)
                        if req and req.skillID and req.rank then
                            local k1 = req.skillName or tostring(req.skillID)
                            qReqsByKey[k1] = qReqsByKey[k1] or {}
                            qReqsByKey[k1][#qReqsByKey[k1] + 1] = req.rank
                            if req.skillID then
                                qReqsByKey[req.skillID] = qReqsByKey[req.skillID] or {}
                                qReqsByKey[req.skillID][#qReqsByKey[req.skillID] + 1] = req.rank
                            end
                        end
                    end
                end
                local function addSigEntry(label, rank, extraKey)
                    if type(rank) ~= "number" or rank <= 0 then return end
                    local bucket = (rank >= 20 and "1" or "0") .. ":" .. tostring(math.floor(rank / 25))
                    local reqs = qReqsByKey[label] or (extraKey and qReqsByKey[extraKey])
                    if reqs then
                        for _, rr in ipairs(reqs) do
                            bucket = bucket .. ":q" .. tostring(rr) .. "=" .. ((rank >= rr) and "1" or "0")
                        end
                    end
                    parts[#parts + 1] = label .. ":" .. bucket
                end
                for pName, pID in pairs(cap.PROFESSION_NAME_TO_ID) do
                    local rank = skillsTbl[pName]
                    if rank == nil then rank = skillsTbl[pID] end
                    addSigEntry(pName, rank, pID)
                end
                if skillsTbl["Camping"] ~= nil or skillsTbl["camping"] ~= nil then
                    addSigEntry("Camping", skillsTbl["Camping"] or skillsTbl["camping"], "Camping")
                end
                table.sort(parts)
                return table.concat(parts, "|")
            end
            local prevSig = cap and cap._cachedSkills and buildProfSig(cap._cachedSkills) or nil
            if cap and cap.InvalidateSkills then
                cap:InvalidateSkills()
            end
            if CR.currentPlan ~= nil and prevSig ~= nil and cap and cap.GetSkills then
                local newSkills = cap:GetSkills()
                if buildProfSig(newSkills) == prevSig then
                    return
                end
            end
            if CR.Config and CR.Config.RevalidateIneligibleQuestsForZone then
                local cleared = CR.Config:RevalidateIneligibleQuestsForZone(nil, "SKILL_LINES_CHANGED")
                for _, cqID in ipairs(cleared or {}) do
                    ApplyQuestieRuntimeUnsuppress(cqID)
                    ClearCollapsedIneligibleLock(cqID)
                end
            end
            EventBus:MarkDirty("SKILL_LINES_CHANGED", false, 1.0)
            return
        elseif event == "PLAYER_CONTROL_LOST" then
            local onTaxiNow = (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or false
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            local pos = (CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition())
                or (CR.lastSnapshot and CR.lastSnapshot.position)
            local now = (_G.GetTime and _G.GetTime()) or 0
            if onTaxiNow then
                EventBus:EnterActiveFlightDisplay(pos)
            else
                -- Classic fires PLAYER_CONTROL_LOST before UnitOnTaxi("player") flips true.
                local pending = nil
                if EventBus._pendingTaxiFlight and (now - (EventBus._pendingTaxiFlight.at or 0)) <= 8 then
                    pending = EventBus._pendingTaxiFlight
                elseif EventBus._lastTaxiMapOrigin and (now - (EventBus._lastTaxiMapOrigin.at or 0)) <= 15 and net and pos then
                    local oNode = net.FLIGHT_NODES and net.FLIGHT_NODES[EventBus._lastTaxiMapOrigin.nodeID]
                    local wPos = (net.ToWorldPos and net:ToWorldPos(pos)) or pos
                    if oNode and wPos and (oNode.instanceID or 1) == (wPos.instanceID or 1)
                        and math.sqrt(((wPos.x or 0) - (oNode.x or 0)) ^ 2 + ((wPos.y or 0) - (oNode.y or 0)) ^ 2) <= 180
                    then
                        pending = {
                            at = now,
                            originNodeID = oNode.nodeID,
                            startPos = { x = wPos.x, y = wPos.y, instanceID = wPos.instanceID or 1 },
                        }
                    end
                end
                if pending then
                    local wStart = pos and ((net and net.ToWorldPos and net:ToWorldPos(pos)) or pos) or nil
                    EventBus._awaitingTaxiStart = {
                        at = pending.at or now,
                        originNodeID = pending.originNodeID,
                        destNodeID = pending.destNodeID,
                        hops = pending.hops,
                        startPos = pending.startPos or ((wStart and type(wStart.x) == "number" and type(wStart.y) == "number")
                            and { x = wStart.x, y = wStart.y, instanceID = wStart.instanceID or 1 } or nil),
                    }
                    if CR.Navigation.TerrainPathfinder and CR.Navigation.TerrainPathfinder.Cancel then
                        CR.Navigation.TerrainPathfinder:Cancel()
                    end
                end
                if EventBus:IsInTransit() then
                    EventBus._wasInTransit = true
                    if CR.lastSnapshot then
                        CR.lastSnapshot.onTaxi = false
                    end
                end
            end
            return
        elseif event == "PLAYER_CONTROL_GAINED" then
            if EventBus._wasInTransit and not EventBus:IsInTransit() then
                EventBus:OnTransitEnded()
            end
            return
        elseif event == "ZONE_CHANGED_NEW_AREA" then
            if CR.Navigation.TravelNetwork and CR.Navigation.TravelNetwork.InvalidateEplTowerControlCache then
                CR.Navigation.TravelNetwork:InvalidateEplTowerControlCache()
            end
            if CR.currentPlan ~= nil and EventBus:IsInTransit() then
                EventBus._wasInTransit = true
                EventBus._deferredTransitReason = "ZONE_CHANGED_NEW_AREA"
                return
            end
            if EventBus:HandleDungeonInstanceTransition() then
                EventBus:MarkDirty("ZONE_CHANGED_NEW_AREA", false, 0.5)
                return
            end
            if CR.lastSnapshot and CR.lastSnapshot.inDungeonInstance
                and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
            then
                CR.UI.DungeonRecommendBar:RefreshInDungeonStatus(CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph)
            end
            if CR.currentPlan ~= nil and CR.lastSnapshot and CR.lastSnapshot.position then
                local cap = CR.Compat and CR.Compat.CharacterAPI
                local pos = cap and cap.GetPosition and cap:GetPosition()
                if pos and EventBus.SampleBoatTransit then
                    EventBus:SampleBoatTransit(pos)
                end
                if pos and (pos.instanceID or 1) == (CR.lastSnapshot.position.instanceID or 1) then
                    if pos.uiMapID ~= CR.lastSnapshot.position.uiMapID then
                        CR.lastSnapshot.position = pos
                        if CR.UI and CR.UI.ModePanel and CR.UI.ModePanel.frame and CR.UI.ModePanel.frame.IsShown and CR.UI.ModePanel.frame:IsShown() then
                            CR.UI.ModePanel:Refresh()
                        end
                        EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot, { skipWatchSync = true })
                    end
                    return
                end
            end
            EventBus:MarkDirty("ZONE_CHANGED_NEW_AREA", false, 1.0)
            return
        elseif event == "QUEST_LOG_UPDATE" or event == "UNIT_QUEST_LOG_CHANGED" then
            EventBus._questProgEvent = event
            if not EventBus._questProgPending and _G.C_Timer and _G.C_Timer.After then
                EventBus._questProgPending = true
                _G.C_Timer.After(0.15, OnQuestDebounceTimer)
            elseif not (_G.C_Timer and _G.C_Timer.After) then
                EventBus:HandleQuestProgressUpdate(event)
            end
            return
        elseif event == "QUEST_POI_UPDATE" or event == "WAYPOINT_UPDATE" then
            EventBus._questPoiEvent = event
            if not EventBus._questPoiPending and _G.C_Timer and _G.C_Timer.After then
                EventBus._questPoiPending = true
                _G.C_Timer.After(0.15, OnQuestPOIDebounceTimer)
            elseif not (_G.C_Timer and _G.C_Timer.After) then
                EventBus:HandleQuestPOIUpdate(event)
            end
            return
        elseif event == "ENCOUNTER_END" then
            if arg5 == 1 then
                local dpProg = CR.Automation and CR.Automation.DungeonProgress
                if dpProg and dpProg.RecordBossKill
                    and dpProg:RecordBossKill({ encounterID = arg1, encounterName = arg2 })
                    and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
                then
                    CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
                end
            end
            return
        elseif event == "BOSS_KILL" then
            local dpProg = CR.Automation and CR.Automation.DungeonProgress
            if dpProg and dpProg.RecordBossKill
                and dpProg:RecordBossKill({ encounterID = arg1, encounterName = arg2 })
                and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
            then
                CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
            end
            return
        elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
            local dpProg = CR.Automation and CR.Automation.DungeonProgress
            if dpProg and dpProg.OnCombatLogEvent
                and dpProg:OnCombatLogEvent()
                and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
            then
                CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
            end
            return
        elseif event == "UPDATE_INSTANCE_INFO" then
            local snap = CR.lastSnapshot
            if snap and snap.inDungeonInstance then
                local dpProg = CR.Automation and CR.Automation.DungeonProgress
                if dpProg and dpProg.SyncSavedInstanceKills
                    and dpProg:SyncSavedInstanceKills(snap.instanceID, snap.instanceName)
                    and CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus
                then
                    CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
                end
            end
            return
        elseif event == "CHAT_MSG_SYSTEM" then
            if type(arg1) == "string" then
                local resetName = arg1:match("^(.+) has been reset%.$")
                if not resetName and type(_G.INSTANCE_RESET_SUCCESS) == "string" and _G.INSTANCE_RESET_SUCCESS ~= "" then
                    local pat = "^" .. _G.INSTANCE_RESET_SUCCESS:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
                    resetName = arg1:match(pat)
                end
                if resetName then
                    local dpProg = CR.Automation and CR.Automation.DungeonProgress
                    if dpProg and dpProg.ResetInstanceKills and dpProg:ResetInstanceKills(resetName) then
                        if CR.UI and CR.UI.DungeonRecommendBar and CR.UI.DungeonRecommendBar.RefreshInDungeonStatus then
                            CR.UI.DungeonRecommendBar:RefreshInDungeonStatus()
                        end
                    end
                end
            end
            return
        end
        EventBus:MarkDirty(event, false)
    end
    frame:SetScript("OnEvent", onEventFn)
    if unitFrame and unitFrame.SetScript then
        unitFrame:SetScript("OnEvent", onEventFn)
    end
    EventBus.unitFrame = unitFrame
    if frame.SetScript then
        local llAccum = 0
        frame:SetScript("OnUpdate", function(_, dt)
            if CR.BackgroundScheduler and CR.BackgroundScheduler.OnFrame then
                CR.BackgroundScheduler:OnFrame(dt)
            end
            llAccum = llAccum + (dt or 0)
            if llAccum >= 1.5 then
                llAccum = 0
                local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
                if first and first.kind == "ley_line" and CR.Automation and CR.Automation.LeyLineRouting
                    and CR.Automation.LeyLineRouting.TrackUnspawnedVisit
                then
                    CR.Automation.LeyLineRouting:TrackUnspawnedVisit(CR.lastSnapshot, CR.currentPlan)
                end
            end
        end)
    end
    EventBus.frame = frame
    EventBus:InstallWorldInteractHook()
    return frame
end
EventBus:EnsureEventFrame()
