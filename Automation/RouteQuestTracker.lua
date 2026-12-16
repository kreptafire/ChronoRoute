-- Auto-tracks quests along the active ChronoRoute plan and sorts Blizzard's QuestObjectiveTracker in exact route order (no taint).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RouteQuestTracker = {}
CR.Automation.RouteQuestTracker = RouteQuestTracker

RouteQuestTracker._isSorting = false
RouteQuestTracker._sortPending = false
RouteQuestTracker._hooksInstalled = false

function RouteQuestTracker:BuildRouteOrder(plan, activeQuests)
    local order = {}
    local firstActiveQuestID = nil
    local rank = 0
    if plan and type(plan.orderedNodes) == "table" then
        for _, node in ipairs(plan.orderedNodes) do
            local qID = node.questID
            if type(qID) == "number" and qID > 0 then
                if not order[qID] then
                    rank = rank + 1
                    order[qID] = rank
                end
                if not firstActiveQuestID and activeQuests and activeQuests[qID] then
                    firstActiveQuestID = qID
                end
            end
        end
    end
    self.routeOrder = order
    self.firstActiveQuestID = firstActiveQuestID
    return order, firstActiveQuestID
end

local function GetManualPriorityMap()
    local prio = {}
    if not CR.Config or not CR.Config.Get then return prio end
    local pinned = CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
    local mode = CR.Config:Get("mode")
    if pinned or mode == "target" then
        if CR.Config.GetTargetQuests then
            for idx, qID in ipairs(CR.Config:GetTargetQuests() or {}) do
                if type(qID) == "number" and qID > 0 and not prio[qID] then
                    prio[qID] = -500 + idx
                end
            end
        end
        if type(pinned) == "number" and pinned > 0 then
            prio[pinned] = -1000
        end
    end
    return prio
end

function RouteQuestTracker:SyncWatches(plan, snapshot)
    local activeQuests = (snapshot and snapshot.activeQuests)
        or (CR.Compat.QuestAPI and CR.Compat.QuestAPI:GetActiveQuests())
        or {}
    local order, firstActive = self:BuildRouteOrder(plan, activeQuests)

    if CR.Config and CR.Config.Get and CR.Config:Get("autoTrackRouteQuests") == false then
        return order, firstActive
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingSync = true
        return order, firstActive
    end

    local manualPrio = GetManualPriorityMap()
    local trackList = {}
    local seenTrack = {}
    for qID, mRank in pairs(manualPrio) do
        if activeQuests[qID] and not seenTrack[qID] then
            seenTrack[qID] = true
            trackList[#trackList + 1] = { questID = qID, rank = mRank }
        end
    end
    for qID, rank in pairs(order) do
        if activeQuests[qID] and not seenTrack[qID] then
            seenTrack[qID] = true
            trackList[#trackList + 1] = { questID = qID, rank = rank }
        end
    end
    table.sort(trackList, function(a, b) return a.rank < b.rank end)

    local qapi = CR.Compat.QuestAPI
    if qapi then
        for _, item in ipairs(trackList) do
            qapi:TrackQuest(item.questID)
        end
        local superTrackID = firstActive
        if CR.Config and CR.Config.Get and CR.Config:Get("mode") == "target" then
            local pinned = CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
            if not pinned and CR.Config.GetTargetQuests then
                local targets = CR.Config:GetTargetQuests()
                pinned = targets and targets[1]
            end
            if pinned and activeQuests[pinned] then
                superTrackID = pinned
            end
        end
        if superTrackID then
            self._lastAutoSuperTrackID = superTrackID
            local now = (_G.GetTime and _G.GetTime()) or 0
            self._internalSuperTrackUntil = now + 1.5
            qapi:SuperTrackQuest(superTrackID)
        end
    end
    return order, firstActive
end

local function GetQuestLevelCompat(qID)
    if _G.C_QuestLog and type(_G.C_QuestLog.GetLogIndexForQuestID) == "function"
        and type(_G.C_QuestLog.GetInfo) == "function"
    then
        local idx = _G.C_QuestLog.GetLogIndexForQuestID(qID)
        if idx then
            local info = _G.C_QuestLog.GetInfo(idx)
            if info and type(info.level) == "number" then return info.level end
        end
    end
    return 0
end

function RouteQuestTracker:SortQuestBlocks(trackerOverride)
    if self._isSorting then return end
    if CR.Config and CR.Config.Get and CR.Config:Get("routeSortTracker") == false then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._sortAfterCombat = true
        return
    end

    local tracker = trackerOverride or _G.QuestObjectiveTracker
    if not tracker or type(tracker.GetExistingBlock) ~= "function" then return end
    if not _G.C_QuestLog or type(_G.C_QuestLog.GetNumQuestWatches) ~= "function" then return end

    self._isSorting = true
    local numWatches = _G.C_QuestLog.GetNumQuestWatches() or 0
    if numWatches <= 1 then
        self._isSorting = false
        return
    end

    local routeOrder = self.routeOrder or {}
    local manualPrio = GetManualPriorityMap()
    local entries = {}
    for i = 1, numWatches do
        local qID = _G.C_QuestLog.GetQuestIDForQuestWatchIndex(i)
        if type(qID) == "number" and qID > 0 then
            local block = tracker:GetExistingBlock(qID)
            if block and (not block.IsShown or block:IsShown()) then
                entries[#entries + 1] = {
                    questID = qID,
                    block = block,
                    manualRank = manualPrio[qID] or 0,
                    routeRank = routeOrder[qID] or 999999,
                    level = GetQuestLevelCompat(qID),
                    watchIndex = i,
                }
            end
        end
    end

    if #entries <= 1 then
        self._isSorting = false
        return
    end

    table.sort(entries, function(a, b)
        if a.manualRank ~= b.manualRank then return a.manualRank < b.manualRank end
        if a.routeRank ~= b.routeRank then return a.routeRank < b.routeRank end
        if a.level ~= b.level then return a.level < b.level end
        return a.watchIndex < b.watchIndex
    end)

    local parent = entries[1].block.GetParent and entries[1].block:GetParent()
    if not parent then
        self._isSorting = false
        return
    end

    -- Clear all points first to avoid cyclic anchors when reordering blocks
    for _, entry in ipairs(entries) do
        entry.block:ClearAllPoints()
    end

    local prevBlock = nil
    for _, entry in ipairs(entries) do
        local blk = entry.block
        blk:SetPoint("LEFT", parent, "LEFT", 20, 0)
        blk:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
        if not prevBlock then
            blk:SetPoint("TOP", parent, "TOP", 0, -10)
        else
            blk:SetPoint("TOP", prevBlock, "BOTTOM", 0, -10)
        end
        prevBlock = blk
    end

    self._isSorting = false
end

function RouteQuestTracker:ScheduleSort()
    if self._sortPending then return end
    self._sortPending = true
    local function run()
        self._sortPending = false
        self:SortQuestBlocks()
    end
    if _G.C_Timer and type(_G.C_Timer.After) == "function" then
        _G.C_Timer.After(0, run)
    else
        run()
    end
end

function RouteQuestTracker:OnUserQuestClicked(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if now > 0 and now <= (self._internalSuperTrackUntil or 0) and questID == self._lastAutoSuperTrackID then
        return false
    end
    if CR.Config and CR.Config.Get and CR.Config:Get("mode") == "target" then
        local targets = CR.Config:GetTargetQuests()
        if targets and #targets == 1 and targets[1] == questID then
            return false
        end
    end
    if CR.SelectManualTargetQuest then
        return CR:SelectManualTargetQuest(questID)
    end
    return false
end

function RouteQuestTracker:OnSuperTrackingChanged()
    if not _G.C_SuperTrack or type(_G.C_SuperTrack.GetSuperTrackedQuestID) ~= "function" then return false end
    local qID = _G.C_SuperTrack.GetSuperTrackedQuestID()
    if type(qID) ~= "number" or qID <= 0 then return false end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if (now > 0 and now <= (self._internalSuperTrackUntil or 0)) or qID == self._lastAutoSuperTrackID then
        return false
    end
    local active = CR.Compat.QuestAPI and CR.Compat.QuestAPI:GetActiveQuests() or {}
    if CR.Config and CR.Config.Get and CR.Config:Get("mode") == "target" then
        local pinned = CR.Config.charDb and CR.Config.charDb.manualPinnedQuestID
        if pinned and active[pinned] and qID ~= pinned then
            -- Never let passive SUPER_TRACKING_CHANGED events hijack a manually pinned quest
            return false
        end
    end
    -- Only auto-switch on quests present in the player's active quest log
    if active[qID] then
        return self:OnUserQuestClicked(qID)
    end
    return false
end

function RouteQuestTracker:InstallHooks()
    if self._hooksInstalled then return true end
    local tracker = _G.QuestObjectiveTracker
    if tracker and _G.hooksecurefunc then
        if type(tracker.LayoutContents) == "function" then
            _G.hooksecurefunc(tracker, "LayoutContents", function()
                RouteQuestTracker:ScheduleSort()
            end)
        end
        if type(tracker.OnBlockHeaderClick) == "function" then
            _G.hooksecurefunc(tracker, "OnBlockHeaderClick", function(_, block, mouseButton)
                if mouseButton == "LeftButton" and not (_G.IsShiftKeyDown and _G.IsShiftKeyDown()) then
                    local qID = block and (block.id or block.questID)
                    RouteQuestTracker:OnUserQuestClicked(qID)
                end
            end)
        end
        if type(_G.ObjectiveTracker_OnBlockHeaderClick) == "function" and not self._hookedGlobalClick then
            self._hookedGlobalClick = true
            _G.hooksecurefunc("ObjectiveTracker_OnBlockHeaderClick", function(block, mouseButton)
                if mouseButton == "LeftButton" and not (_G.IsShiftKeyDown and _G.IsShiftKeyDown()) then
                    local qID = block and (block.id or block.questID)
                    RouteQuestTracker:OnUserQuestClicked(qID)
                end
            end)
        end
        self._hooksInstalled = true
        return true
    end
    return false
end

function RouteQuestTracker:OnPlanUpdated(plan, snapshot)
    self:SyncWatches(plan, snapshot)
    self:InstallHooks()
    self:ScheduleSort()
end

function RouteQuestTracker:OnCombatEnd()
    if self._pendingSync then
        self._pendingSync = nil
        if CR.currentPlan then
            self:SyncWatches(CR.currentPlan)
        end
    end
    if self._sortAfterCombat then
        self._sortAfterCombat = nil
        self:ScheduleSort()
    end
end

RouteQuestTracker:InstallHooks()
