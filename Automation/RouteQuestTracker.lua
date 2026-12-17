-- Auto-tracks quests along the active ChronoRoute plan and sorts Blizzard's QuestObjectiveTracker in exact route order (no taint).
local _, CR = ...
CR = CR or _G.ChronoRoute

local RouteQuestTracker = {}
CR.Automation.RouteQuestTracker = RouteQuestTracker

RouteQuestTracker._isSorting = false
RouteQuestTracker._sortPending = false
RouteQuestTracker._hooksInstalled = false
RouteQuestTracker._campaignHooked = false
RouteQuestTracker._isSortingQuestLog = false
RouteQuestTracker._questLogSortPending = false
RouteQuestTracker._questLogHooksInstalled = false
RouteQuestTracker._syncingWatches = false
RouteQuestTracker._ignoreWatchUpdateUntil = 0
RouteQuestTracker._adaptiveMaxWatches = nil
RouteQuestTracker._lastTrackerHeight = nil
RouteQuestTracker._clipTrimAttempts = 0
RouteQuestTracker._hasCompletedInitialPlan = false

RouteQuestTracker.HIGHLIGHT_BG_COLOR = { 0.96, 0.72, 0.06, 0.18 }
RouteQuestTracker.HIGHLIGHT_BAR_COLOR = { 1.00, 0.84, 0.18, 0.95 }
RouteQuestTracker.HIGHLIGHT_BORDER_COLOR = { 0.96, 0.78, 0.22, 0.50 }
RouteQuestTracker.HIGHLIGHT_HEADER_TEXT_COLOR = { 1.00, 0.90, 0.35, 1.00 }

local blockHighlights = setmetatable({}, { __mode = "k" })
local highlightedBlocks = setmetatable({}, { __mode = "k" })
local blockFontState = setmetatable({}, { __mode = "k" })

local function AddOutlineFlag(flags)
    local f = (type(flags) == "string") and flags or ""
    if f:find("OUTLINE", 1, true) then
        return f
    elseif f ~= "" then
        return f .. ",OUTLINE"
    end
    return "OUTLINE"
end

local function ApplyFontBold(fs, isHeader, styledList)
    if not fs or type(fs.GetFont) ~= "function" or type(fs.SetFont) ~= "function" then
        return
    end
    local okF, path, size, flags = pcall(fs.GetFont, fs)
    if not okF or not path then
        return
    end
    local st = blockFontState[fs]
    if not st then
        local r, g, b, a
        if isHeader and type(fs.GetTextColor) == "function" then
            local okC, cr, cg, cb, ca = pcall(fs.GetTextColor, fs)
            if okC then r, g, b, a = cr, cg, cb, ca end
        end
        local sx, sy, sr, sg, sb, sa
        if type(fs.GetShadowOffset) == "function" then
            local okS, ox, oy = pcall(fs.GetShadowOffset, fs)
            if okS then sx, sy = ox, oy end
        end
        if type(fs.GetShadowColor) == "function" then
            local okSC, cr, cg, cb, ca = pcall(fs.GetShadowColor, fs)
            if okSC then sr, sg, sb, sa = cr, cg, cb, ca end
        end
        st = {
            path = path,
            size = size or 12,
            flags = flags or "",
            isHeader = isHeader == true,
            r = r, g = g, b = b, a = a,
            sx = sx, sy = sy,
            sr = sr, sg = sg, sb = sb, sa = sa,
        }
        blockFontState[fs] = st
    end
    local targetSize = st.isHeader and ((st.size or 12) + 1) or (st.size or 12)
    local targetFlags = AddOutlineFlag(st.flags)
    local fontChanged = (size ~= targetSize or (flags or "") ~= targetFlags)
    if styledList and styledList[fs] == true and not fontChanged then
        return
    end
    if fontChanged then
        pcall(fs.SetFont, fs, st.path, targetSize, targetFlags)
    end
    if type(fs.SetShadowOffset) == "function" then
        pcall(fs.SetShadowOffset, fs, 1, -1)
    end
    if type(fs.SetShadowColor) == "function" then
        pcall(fs.SetShadowColor, fs, 0, 0, 0, 0.95)
    end
    if st.isHeader and type(fs.SetTextColor) == "function" then
        local c = RouteQuestTracker.HIGHLIGHT_HEADER_TEXT_COLOR
        pcall(fs.SetTextColor, fs, c[1], c[2], c[3], c[4])
    end
    styledList[fs] = true
end

local function RestoreBlockFonts(hl)
    if not hl or not hl.styledFonts then return end
    for fs in pairs(hl.styledFonts) do
        local st = blockFontState[fs]
        if st and fs then
            if type(fs.SetFont) == "function" and st.path then
                pcall(fs.SetFont, fs, st.path, st.size, st.flags)
            end
            if type(fs.SetShadowOffset) == "function" then
                pcall(fs.SetShadowOffset, fs, st.sx or 1, st.sy or -1)
            end
            if type(fs.SetShadowColor) == "function" and st.sr then
                pcall(fs.SetShadowColor, fs, st.sr, st.sg, st.sb, st.sa or 1)
            end
            if st.isHeader and st.r and type(fs.SetTextColor) == "function" then
                pcall(fs.SetTextColor, fs, st.r, st.g, st.b, st.a or 1)
            end
        end
        blockFontState[fs] = nil
    end
    hl.styledFonts = nil
    hl.boldApplied = false
end

local function ApplyBlockBoldStyle(block, hl)
    if not block or not hl then return end
    hl.styledFonts = hl.styledFonts or {}
    local headerFS = block.HeaderText or block.headerText or block.Text
    if headerFS then
        ApplyFontBold(headerFS, true, hl.styledFonts)
    end
    if type(block.lines) == "table" then
        for _, line in pairs(block.lines) do
            if type(line) == "table" and line.Text then
                ApplyFontBold(line.Text, false, hl.styledFonts)
            end
        end
    end
    hl.boldApplied = true
end

local function ApplyTexColor(tex, c)
    if not tex or not c then return end
    if type(tex.SetColorTexture) == "function" then
        tex:SetColorTexture(c[1], c[2], c[3], c[4])
    elseif type(tex.SetVertexColor) == "function" then
        tex:SetVertexColor(c[1], c[2], c[3], c[4])
    end
end

local function EnsureBlockHighlight(block)
    if not block or type(block.CreateTexture) ~= "function" then
        return nil
    end
    local hl = blockHighlights[block]
    if hl then
        return hl
    end
    local bg = block:CreateTexture(nil, "BACKGROUND")
    if bg then
        ApplyTexColor(bg, RouteQuestTracker.HIGHLIGHT_BG_COLOR)
        if bg.SetPoint then
            bg:SetPoint("TOPLEFT", block, "TOPLEFT", -6, 3)
            bg:SetPoint("BOTTOMRIGHT", block, "BOTTOMRIGHT", 4, -3)
        end
    end
    local bar = block:CreateTexture(nil, "BORDER")
    if bar then
        ApplyTexColor(bar, RouteQuestTracker.HIGHLIGHT_BAR_COLOR)
        if bar.SetWidth then bar:SetWidth(3) end
        if bar.SetPoint then
            bar:SetPoint("TOPLEFT", block, "TOPLEFT", -6, 3)
            bar:SetPoint("BOTTOMLEFT", block, "BOTTOMLEFT", -6, -3)
        end
    end
    local top = block:CreateTexture(nil, "BORDER")
    if top then
        ApplyTexColor(top, RouteQuestTracker.HIGHLIGHT_BORDER_COLOR)
        if top.SetHeight then top:SetHeight(1) end
        if top.SetPoint then
            top:SetPoint("TOPLEFT", block, "TOPLEFT", -6, 3)
            top:SetPoint("TOPRIGHT", block, "TOPRIGHT", 4, 3)
        end
    end
    local bottom = block:CreateTexture(nil, "BORDER")
    if bottom then
        ApplyTexColor(bottom, RouteQuestTracker.HIGHLIGHT_BORDER_COLOR)
        if bottom.SetHeight then bottom:SetHeight(1) end
        if bottom.SetPoint then
            bottom:SetPoint("BOTTOMLEFT", block, "BOTTOMLEFT", -6, -3)
            bottom:SetPoint("BOTTOMRIGHT", block, "BOTTOMRIGHT", 4, -3)
        end
    end
    hl = { bg = bg, bar = bar, top = top, bottom = bottom, visible = false, boldApplied = false }
    blockHighlights[block] = hl
    return hl
end

local function SetBlockHighlightShown(block, shown)
    if not block then return end
    local hl = blockHighlights[block]
    if shown then
        hl = hl or EnsureBlockHighlight(block)
        if not hl then return end
        if not hl.visible then
            if hl.bg and hl.bg.Show then hl.bg:Show() end
            if hl.bar and hl.bar.Show then hl.bar:Show() end
            if hl.top and hl.top.Show then hl.top:Show() end
            if hl.bottom and hl.bottom.Show then hl.bottom:Show() end
            hl.visible = true
            highlightedBlocks[block] = true
        end
        ApplyBlockBoldStyle(block, hl)
    else
        if not hl or hl.visible == false then
            highlightedBlocks[block] = nil
            return
        end
        if hl.bg and hl.bg.Hide then hl.bg:Hide() end
        if hl.bar and hl.bar.Hide then hl.bar:Hide() end
        if hl.top and hl.top.Hide then hl.top:Hide() end
        if hl.bottom and hl.bottom.Hide then hl.bottom:Hide() end
        RestoreBlockFonts(hl)
        hl.visible = false
        highlightedBlocks[block] = nil
    end
end

function RouteQuestTracker:GetBlockHighlightState(block)
    return block and blockHighlights[block] or nil
end

function RouteQuestTracker:ComputeActiveHighlightSet(plan, snapshot)
    local out = {}
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if not first then
        return out
    end
    local td = CR.UI and CR.UI.TrackerDock
    if first.kind == "objective" and td and td.CollectOverlappingAreaQuests then
        local grouped = td:CollectOverlappingAreaQuests(plan, snapshot, CR.lastAreaRes)
        if grouped and type(grouped.questSet) == "table" and next(grouped.questSet) ~= nil then
            return grouped.questSet
        end
    end
    local activeQuests = snapshot and snapshot.activeQuests
    if type(first.questID) == "number" and first.questID > 0 and activeQuests and activeQuests[first.questID] then
        out[first.questID] = true
    end
    return out
end

function RouteQuestTracker:UpdateActiveHighlights(plan, snapshot, trackerOverride)
    if plan ~= nil then
        self.activeHighlightSet = self:ComputeActiveHighlightSet(plan, snapshot or CR.lastSnapshot)
    end
    local activeSet = self.activeHighlightSet or {}
    local desiredBlocks = {}
    local trackers = trackerOverride and { trackerOverride } or { _G.QuestObjectiveTracker, _G.CampaignQuestObjectiveTracker }
    for _, trk in ipairs(trackers) do
        if trk and type(trk.GetExistingBlock) == "function" then
            for qID in pairs(activeSet) do
                local blk = trk:GetExistingBlock(qID)
                if blk and (not blk.IsShown or blk:IsShown() == true) then
                    desiredBlocks[blk] = true
                end
            end
        end
    end
    local toHide = {}
    for blk in pairs(highlightedBlocks) do
        if not desiredBlocks[blk] then
            toHide[#toHide + 1] = blk
        end
    end
    for _, blk in ipairs(toHide) do
        SetBlockHighlightShown(blk, false)
    end
    for blk in pairs(desiredBlocks) do
        SetBlockHighlightShown(blk, true)
    end
end

function RouteQuestTracker:IsSyncingWatches()
    if self._syncingWatches then return true end
    local now = (_G.GetTime and _G.GetTime()) or 0
    return now > 0 and now <= (self._ignoreWatchUpdateUntil or 0)
end

local function EstimateQuestBlockHeight(qID, activeQuests, tracker)
    if tracker and type(tracker.GetExistingBlock) == "function" then
        local blk = tracker:GetExistingBlock(qID)
        if blk and (not blk.IsShown or blk:IsShown() == true) and type(blk.GetHeight) == "function" then
            local bh = blk:GetHeight()
            if type(bh) == "number" and bh >= 24 then
                return bh + 10
            end
        end
    end
    local aq = activeQuests and activeQuests[qID]
    if aq and aq.isComplete then
        return 66
    end
    local unfinished = 0
    if aq and type(aq.objectives) == "table" then
        for _, o in ipairs(aq.objectives) do
            if o and not o.finished then
                unfinished = unfinished + 1
            end
        end
    end
    if unfinished < 1 then
        unfinished = 1
    end
    return 48 + unfinished * 18
end

local function ComputeDesiredWatchBudget(self, orderedCandidates, activeQuests)
    local host = _G.ObjectiveTrackerFrame or _G.QuestWatchFrame
    local h = host and host.GetHeight and host:GetHeight()
    if type(h) == "number" and self._lastTrackerHeight and math.abs(h - self._lastTrackerHeight) > 20 then
        self._adaptiveMaxWatches = nil
    end
    if type(h) == "number" and h >= 120 then
        self._lastTrackerHeight = h
    end
    local availableH = (type(h) == "number" and h >= 120) and math.max(140, (h - 44) * 0.88) or 420
    local maxCount = math.min(10, self._adaptiveMaxWatches or 10)
    local tracker = _G.QuestObjectiveTracker
    local out = {}
    local usedH = 0
    for _, qID in ipairs(orderedCandidates) do
        local estH = EstimateQuestBlockHeight(qID, activeQuests, tracker)
        if #out >= maxCount or (#out >= 3 and (usedH + estH) > availableH) then
            break
        end
        out[#out + 1] = qID
        usedH = usedH + estH
    end
    return out
end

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
    local prof = CR.Profiler
    local p0, pm0 = prof and prof:Begin("RouteQuestTracker:SyncWatches")
    local untracked, tracked, superChanged = 0, 0, false

    local activeQuests = (snapshot and snapshot.activeQuests)
        or (CR.Compat.QuestAPI and CR.Compat.QuestAPI:GetActiveQuests())
        or {}
    local order, firstActive = self:BuildRouteOrder(plan, activeQuests)

    if CR.Config and CR.Config.Get and CR.Config:Get("autoTrackRouteQuests") == false then
        if prof and p0 then prof:End("RouteQuestTracker:SyncWatches", p0, pm0, "disabled") end
        return order, firstActive
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingSync = true
        if prof and p0 then prof:End("RouteQuestTracker:SyncWatches", p0, pm0, "combat") end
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

    local canQueryWatches = _G.C_QuestLog
        and type(_G.C_QuestLog.GetNumQuestWatches) == "function"
        and type(_G.C_QuestLog.GetQuestIDForQuestWatchIndex) == "function"
    local currentWatches = {}
    local currentSet = {}
    if canQueryWatches then
        local numW = _G.C_QuestLog.GetNumQuestWatches() or 0
        for i = 1, numW do
            local qID = _G.C_QuestLog.GetQuestIDForQuestWatchIndex(i)
            if type(qID) == "number" and qID > 0 then
                currentWatches[#currentWatches + 1] = qID
                currentSet[qID] = true
            end
        end
    end

    local candidateList = {}
    local candidateSet = {}
    for _, item in ipairs(trackList) do
        if not candidateSet[item.questID] then
            candidateSet[item.questID] = true
            candidateList[#candidateList + 1] = item.questID
        end
    end
    for _, qID in ipairs(currentWatches) do
        if activeQuests[qID] and not candidateSet[qID] then
            candidateSet[qID] = true
            candidateList[#candidateList + 1] = qID
        end
    end

    local desiredList = (#trackList > 0) and ComputeDesiredWatchBudget(self, candidateList, activeQuests) or {}
    self._clipTrimAttempts = 0

    local qapi = CR.Compat.QuestAPI
    if qapi then
        if #desiredList > 0 then
            local desiredSet = {}
            for i = 1, #desiredList do
                desiredSet[desiredList[i]] = true
            end
            local canReorder = (_G.C_QuestLog and type(_G.C_QuestLog.RemoveQuestWatch) == "function") == true
            if canReorder then
                local sameSet = (#currentWatches == #desiredList)
                if sameSet then
                    for i = 1, #desiredList do
                        if not currentSet[desiredList[i]] then
                            sameSet = false
                            break
                        end
                    end
                end
                local sigParts = {}
                for i = 1, #desiredList do
                    sigParts[i] = tostring(desiredList[i])
                end
                local desiredSig = table.concat(sigParts, ",")

                if sameSet then
                    self._lastSyncedWatchSig = desiredSig
                else
                    local toRemove = {}
                    for i = #currentWatches, 1, -1 do
                        local qID = currentWatches[i]
                        if not desiredSet[qID] then
                            toRemove[#toRemove + 1] = qID
                        end
                    end
                    local toAdd = {}
                    for i = 1, #desiredList do
                        local qID = desiredList[i]
                        if not currentSet[qID] then
                            toAdd[#toAdd + 1] = qID
                        end
                    end
                    if #toRemove > 0 or #toAdd > 0 then
                        self._syncingWatches = true
                        local now = (_G.GetTime and _G.GetTime()) or 0
                        self._ignoreWatchUpdateUntil = now + 0.5
                        for _, qID in ipairs(toRemove) do
                            qapi:UntrackQuest(qID)
                            untracked = untracked + 1
                        end
                        for _, qID in ipairs(toAdd) do
                            qapi:TrackQuest(qID)
                            tracked = tracked + 1
                        end
                        self._syncingWatches = false
                        if untracked > 0 or tracked > 0 then
                            if _G.QuestObjectiveTracker and type(_G.QuestObjectiveTracker.MarkDirty) == "function" then
                                pcall(_G.QuestObjectiveTracker.MarkDirty, _G.QuestObjectiveTracker)
                            end
                            if _G.CampaignQuestObjectiveTracker and type(_G.CampaignQuestObjectiveTracker.MarkDirty) == "function" then
                                pcall(_G.CampaignQuestObjectiveTracker.MarkDirty, _G.CampaignQuestObjectiveTracker)
                            end
                        end
                    end
                    self._lastSyncedWatchSig = desiredSig
                end
            else
                for _, qID in ipairs(desiredList) do
                    qapi:TrackQuest(qID)
                    tracked = tracked + 1
                end
            end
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
            local curSuper = (_G.C_SuperTrack and type(_G.C_SuperTrack.GetSuperTrackedQuestID) == "function")
                and _G.C_SuperTrack.GetSuperTrackedQuestID() or nil
            if curSuper ~= superTrackID then
                self._lastAutoSuperTrackID = superTrackID
                local now = (_G.GetTime and _G.GetTime()) or 0
                self._internalSuperTrackUntil = now + 1.5
                qapi:SuperTrackQuest(superTrackID)
                superChanged = true
            end
        end
    end
    if prof and p0 then
        prof:End("RouteQuestTracker:SyncWatches", p0, pm0, string.format("u=%d,t=%d,st=%d", untracked, tracked, superChanged and 1 or 0))
    end
    self._hasCompletedInitialPlan = true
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

local function ApproxEqual(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= 0.1
end

local function IsBlockChainAlreadySorted(entries, parent)
    local prevBlock = nil
    for _, entry in ipairs(entries) do
        local blk = entry.block
        if type(blk.GetNumPoints) ~= "function" or type(blk.GetPoint) ~= "function" then
            return false
        end
        local n = blk:GetNumPoints()
        if n ~= 3 then
            return false
        end
        local matchedLeft, matchedRight, matchedTop = false, false, false
        local expectedRel = prevBlock or parent
        local expectedRelPt = prevBlock and "BOTTOM" or "TOP"
        for i = 1, n do
            local pt, rel, relPt, ox, oy = blk:GetPoint(i)
            if pt == "LEFT" and rel == parent and relPt == "LEFT" and ApproxEqual(ox, 20) and ApproxEqual(oy, 0) then
                matchedLeft = true
            elseif pt == "RIGHT" and rel == parent and relPt == "RIGHT" and ApproxEqual(ox, 0) and ApproxEqual(oy, 0) then
                matchedRight = true
            elseif pt == "TOP" and rel == expectedRel and relPt == expectedRelPt and ApproxEqual(ox, 0) and ApproxEqual(oy, -10) then
                matchedTop = true
            else
                return false
            end
        end
        if not (matchedLeft and matchedRight and matchedTop) then
            return false
        end
        prevBlock = blk
    end
    return true
end

local function SortSingleTracker(self, tracker, routeOrder, manualPrio)
    if not tracker or type(tracker.GetExistingBlock) ~= "function" then return end
    local numWatches = _G.C_QuestLog.GetNumQuestWatches() or 0
    if numWatches <= 1 then return end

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

    if #entries <= 1 then return end

    table.sort(entries, function(a, b)
        if a.manualRank ~= b.manualRank then return a.manualRank < b.manualRank end
        if a.routeRank ~= b.routeRank then return a.routeRank < b.routeRank end
        if a.level ~= b.level then return a.level < b.level end
        return a.watchIndex < b.watchIndex
    end)

    local parent = entries[1].block.GetParent and entries[1].block:GetParent()
    if not parent then return end

    if IsBlockChainAlreadySorted(entries, parent) then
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
end

local function IsBlockShownOnTracker(trk, qID)
    if not trk or type(trk.GetExistingBlock) ~= "function" then return false end
    local blk = trk:GetExistingBlock(qID)
    return blk ~= nil and (not blk.IsShown or blk:IsShown() == true)
end

function RouteQuestTracker:SortQuestBlocks(trackerOverride)
    if self._isSorting then return end
    if CR.Config and CR.Config.Get and CR.Config:Get("routeSortTracker") == false then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._sortAfterCombat = true
        return
    end
    if not _G.C_QuestLog or type(_G.C_QuestLog.GetNumQuestWatches) ~= "function" then return end

    self._isSorting = true
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("RouteQuestTracker:SortQuestBlocks")
    local routeOrder = self.routeOrder or {}
    local manualPrio = GetManualPriorityMap()

    -- Self-healing clip guard: if Step #1 is watched yet clipped out of the tracker, trim the bottommost off-route quest
    local primaryTracker = trackerOverride or _G.QuestObjectiveTracker
    local numWatches = _G.C_QuestLog.GetNumQuestWatches() or 0
    if primaryTracker and numWatches > 2 and type(_G.C_QuestLog.GetQuestIDForQuestWatchIndex) == "function" then
        local watchedList = {}
        local watchedSet = {}
        local anyShown = false
        for i = 1, numWatches do
            local qID = _G.C_QuestLog.GetQuestIDForQuestWatchIndex(i)
            if type(qID) == "number" and qID > 0 then
                watchedList[#watchedList + 1] = { questID = qID, watchIndex = i }
                watchedSet[qID] = true
                if IsBlockShownOnTracker(primaryTracker, qID)
                    or (trackerOverride == nil and IsBlockShownOnTracker(_G.CampaignQuestObjectiveTracker, qID))
                then
                    anyShown = true
                end
            end
        end

        local topQuestID = nil
        local bestManualRank = 0
        for qID, mRank in pairs(manualPrio) do
            if mRank < bestManualRank and watchedSet[qID] then
                bestManualRank = mRank
                topQuestID = qID
            end
        end
        if not topQuestID then
            topQuestID = self.firstActiveQuestID
        end

        if topQuestID and watchedSet[topQuestID] then
            local topShown = IsBlockShownOnTracker(primaryTracker, topQuestID)
                or (trackerOverride == nil and IsBlockShownOnTracker(_G.CampaignQuestObjectiveTracker, topQuestID))
            if topShown then
                self._clipTrimAttempts = 0
            elseif anyShown
                and CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.UntrackQuest
                and type(_G.C_QuestLog.RemoveQuestWatch) == "function"
                and (self._clipTrimAttempts or 0) < 6
            then
                local dropQID = nil
                local dropManual, dropRoute, dropIdx = -999999, -1, -1
                for _, item in ipairs(watchedList) do
                    if item.questID ~= topQuestID then
                        local mRank = manualPrio[item.questID] or 0
                        local rRank = routeOrder[item.questID] or 999999
                        if mRank > dropManual
                            or (mRank == dropManual and (rRank > dropRoute or (rRank == dropRoute and item.watchIndex > dropIdx)))
                        then
                            dropQID = item.questID
                            dropManual, dropRoute, dropIdx = mRank, rRank, item.watchIndex
                        end
                    end
                end
                if dropQID then
                    self._syncingWatches = true
                    local now = (_G.GetTime and _G.GetTime()) or 0
                    self._ignoreWatchUpdateUntil = now + 0.5
                    CR.Compat.QuestAPI:UntrackQuest(dropQID)
                    self._syncingWatches = false
                    self._adaptiveMaxWatches = numWatches - 1
                    self._clipTrimAttempts = (self._clipTrimAttempts or 0) + 1
                    if type(primaryTracker.MarkDirty) == "function" then
                        pcall(primaryTracker.MarkDirty, primaryTracker)
                    end
                    self._isSorting = false
                    if prof and t0 then prof:End("RouteQuestTracker:SortQuestBlocks", t0, m0, "clip_trim") end
                    return
                end
            end
        end
    end

    if trackerOverride then
        SortSingleTracker(self, trackerOverride, routeOrder, manualPrio)
    else
        if _G.QuestObjectiveTracker then
            SortSingleTracker(self, _G.QuestObjectiveTracker, routeOrder, manualPrio)
        end
        if _G.CampaignQuestObjectiveTracker then
            SortSingleTracker(self, _G.CampaignQuestObjectiveTracker, routeOrder, manualPrio)
        end
    end
    self:UpdateActiveHighlights(nil, nil, trackerOverride)
    self._isSorting = false
    if prof and t0 then prof:End("RouteQuestTracker:SortQuestBlocks", t0, m0) end
end

function RouteQuestTracker:ScheduleSort()
    if not self._sortPending then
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
    self:ScheduleQuestLogSort()
end

function RouteQuestTracker:EnsureQuestLogSectionHeader(parent, fieldName, titleText)
    if not parent then return nil end
    local hdr = self[fieldName]
    if not hdr and _G.CreateFrame then
        hdr = _G.CreateFrame("Frame", nil, parent)
        if hdr then
            hdr:SetSize(240, 22)
            local text = hdr.CreateFontString and hdr:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            if text then
                if text.SetPoint then text:SetPoint("LEFT", hdr, "LEFT", 6, 0) end
                if text.SetJustifyH then text:SetJustifyH("LEFT") end
                if text.SetTextColor then text:SetTextColor(1, 0.82, 0) end
                hdr.Text = text
            end
            local line = hdr.CreateTexture and hdr:CreateTexture(nil, "ARTWORK")
            if line then
                if line.SetPoint then
                    line:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 4, 1)
                    line:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", -4, 1)
                end
                if line.SetHeight then line:SetHeight(1) end
                if line.SetColorTexture then line:SetColorTexture(0.78, 0.62, 0.24, 0.45) end
                hdr.Divider = line
            end
            hdr.isChronoRouteHeader = true
            self[fieldName] = hdr
        end
    elseif hdr then
        if hdr.GetParent and hdr:GetParent() ~= parent and hdr.SetParent then
            hdr:SetParent(parent)
        end
    end
    if hdr then
        local pw = parent.GetWidth and parent:GetWidth()
        if type(pw) == "number" and pw > 50 and hdr.SetWidth then
            hdr:SetWidth(pw - 16)
        end
        if hdr.SetHeight then hdr:SetHeight(22) end
        if hdr.Text and hdr.Text.SetText then
            hdr.Text:SetText(titleText)
        end
    end
    return hdr
end

function RouteQuestTracker:HideQuestLogSectionHeaders()
    if self._questLogHeader then
        self._questLogHeader.layoutIndex = nil
        if self._questLogHeader.Hide then self._questLogHeader:Hide() end
    end
    if self._questLogOtherHeader then
        self._questLogOtherHeader.layoutIndex = nil
        if self._questLogOtherHeader.Hide then self._questLogOtherHeader:Hide() end
    end
end

local function ResolveQuestLogButtonQuestID(btn)
    if type(btn) ~= "table" then return nil end
    if type(btn.questID) == "number" and btn.questID > 0 then
        return btn.questID
    end
    local logIdx = btn.questLogIndex
    if type(logIdx) == "number" and logIdx > 0 and _G.C_QuestLog then
        if type(_G.C_QuestLog.GetQuestIDForLogIndex) == "function" then
            local qID = _G.C_QuestLog.GetQuestIDForLogIndex(logIdx)
            if type(qID) == "number" and qID > 0 then return qID end
        end
        if type(_G.C_QuestLog.GetInfo) == "function" then
            local info = _G.C_QuestLog.GetInfo(logIdx)
            if info and type(info.questID) == "number" and info.questID > 0 then return info.questID end
        end
    end
    return nil
end

local function CollectQuestLogButtons(scrollFrame)
    local out = {}
    local seen = {}
    local function tryAdd(btn)
        if type(btn) ~= "table" or seen[btn] or btn.isHeader or btn.isChronoRouteHeader then return end
        if btn.IsShown and not btn:IsShown() then return end
        local qID = ResolveQuestLogButtonQuestID(btn)
        if type(qID) == "number" and qID > 0 then
            seen[btn] = true
            out[#out + 1] = { questID = qID, button = btn }
        end
    end

    local pools = {}
    if scrollFrame.titleFramePool and type(scrollFrame.titleFramePool.EnumerateActive) == "function" then
        pools[#pools + 1] = scrollFrame.titleFramePool
    end
    local contents = scrollFrame.Contents
    if contents and contents.buttonPool and type(contents.buttonPool.EnumerateActive) == "function" then
        pools[#pools + 1] = contents.buttonPool
    end
    for _, pool in ipairs(pools) do
        for frame in pool:EnumerateActive() do
            tryAdd(frame)
        end
    end

    if #out == 0 and contents and type(contents.GetChildren) == "function" then
        for _, child in ipairs({ contents:GetChildren() }) do
            tryAdd(child)
        end
    end
    return out
end

local function CollectQuestLogHeaders(scrollFrame)
    local out = {}
    local seen = {}
    local contents = scrollFrame.Contents
    local pools = {
        scrollFrame.headerFramePool,
        contents and contents.headerPool,
        scrollFrame.campaignHeaderFramePool,
        scrollFrame.campaignHeaderMinimalFramePool,
        scrollFrame.covenantCallingsHeaderFramePool,
    }
    for _, pool in ipairs(pools) do
        if pool and type(pool.EnumerateActive) == "function" then
            for frame in pool:EnumerateActive() do
                if type(frame) == "table" and not seen[frame] and not frame.isChronoRouteHeader then
                    if not frame.IsShown or frame:IsShown() then
                        seen[frame] = true
                        out[#out + 1] = frame
                    end
                end
            end
        end
    end
    return out
end

function RouteQuestTracker:SortQuestLog(scrollFrameOverride)
    if self._isSortingQuestLog then return end
    if not scrollFrameOverride and not (CR.Config and CR.Config.Get and CR.Config:Get("routeSortQuestLog") == true) then
        self:HideQuestLogSectionHeaders()
        return
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._sortQuestLogAfterCombat = true
        return
    end

    local scrollFrame = scrollFrameOverride or _G.QuestScrollFrame
    if not scrollFrame or not scrollFrame.Contents then return end
    if scrollFrame.IsShown and not scrollFrame:IsShown() then return end

    if scrollFrame.SearchBox and type(scrollFrame.SearchBox.GetText) == "function" then
        local search = scrollFrame.SearchBox:GetText()
        local trimmed = type(search) == "string" and search:match("^%s*(.-)%s*$") or ""
        if trimmed ~= "" then
            self:HideQuestLogSectionHeaders()
            return
        end
    end

    local rawButtons = CollectQuestLogButtons(scrollFrame)
    if #rawButtons == 0 then
        self:HideQuestLogSectionHeaders()
        return
    end

    local routeOrder = self.routeOrder or {}
    local manualPrio = GetManualPriorityMap()
    local routedEntries = {}
    local otherEntries = {}

    for idx, item in ipairs(rawButtons) do
        local qID = item.questID
        local mRank = manualPrio[qID] or 0
        local rRank = routeOrder[qID] or 999999
        local entry = {
            questID = qID,
            button = item.button,
            manualRank = mRank,
            routeRank = rRank,
            level = GetQuestLevelCompat(qID),
            origIdx = idx,
        }
        if mRank < 0 or rRank < 999999 then
            routedEntries[#routedEntries + 1] = entry
        else
            otherEntries[#otherEntries + 1] = entry
        end
    end

    if #routedEntries == 0 then
        self:HideQuestLogSectionHeaders()
        return
    end

    table.sort(routedEntries, function(a, b)
        if a.manualRank ~= b.manualRank then return a.manualRank < b.manualRank end
        if a.routeRank ~= b.routeRank then return a.routeRank < b.routeRank end
        if a.level ~= b.level then return a.level < b.level end
        return a.origIdx < b.origIdx
    end)
    table.sort(otherEntries, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.origIdx < b.origIdx
    end)

    self._isSortingQuestLog = true
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("RouteQuestTracker:SortQuestLog")

    for _, hdr in ipairs(CollectQuestLogHeaders(scrollFrame)) do
        hdr.layoutIndex = nil
        if hdr.Hide then hdr:Hide() end
    end

    local contents = scrollFrame.Contents
    local orderedFrames = {}
    if contents.StoryHeader and (not contents.StoryHeader.IsShown or contents.StoryHeader:IsShown()) then
        orderedFrames[#orderedFrames + 1] = contents.StoryHeader
    end

    local routeHdr = self:EnsureQuestLogSectionHeader(contents, "_questLogHeader", "ChronoRoute Order")
    if routeHdr then
        if routeHdr.Show then routeHdr:Show() end
        orderedFrames[#orderedFrames + 1] = routeHdr
    end
    for _, entry in ipairs(routedEntries) do
        orderedFrames[#orderedFrames + 1] = entry.button
    end

    if #otherEntries > 0 then
        local otherHdr = self:EnsureQuestLogSectionHeader(contents, "_questLogOtherHeader", "Other Quests")
        if otherHdr then
            if otherHdr.Show then otherHdr:Show() end
            orderedFrames[#orderedFrames + 1] = otherHdr
        end
        for _, entry in ipairs(otherEntries) do
            orderedFrames[#orderedFrames + 1] = entry.button
        end
    elseif self._questLogOtherHeader then
        self._questLogOtherHeader.layoutIndex = nil
        if self._questLogOtherHeader.Hide then self._questLogOtherHeader:Hide() end
    end

    if type(contents.Layout) == "function" then
        for idx, frame in ipairs(orderedFrames) do
            frame.layoutIndex = idx
        end
        pcall(contents.Layout, contents)
        if type(scrollFrame.UpdateScrollChildRect) == "function" then
            pcall(scrollFrame.UpdateScrollChildRect, scrollFrame)
        end
    else
        for _, frame in ipairs(orderedFrames) do
            if frame.ClearAllPoints then frame:ClearAllPoints() end
        end
        local prevFrame = nil
        for _, frame in ipairs(orderedFrames) do
            if frame.SetPoint then
                if not prevFrame then
                    frame:SetPoint("TOPLEFT", contents, "TOPLEFT", 6, -6)
                else
                    frame:SetPoint("TOPLEFT", prevFrame, "BOTTOMLEFT", 0, -2)
                end
            end
            prevFrame = frame
        end
    end

    self._isSortingQuestLog = false
    if prof and t0 then prof:End("RouteQuestTracker:SortQuestLog", t0, m0) end
    return routedEntries, otherEntries
end

function RouteQuestTracker:ScheduleQuestLogSort()
    if not (CR.Config and CR.Config.Get and CR.Config:Get("routeSortQuestLog") == true) then
        return
    end
    if self._questLogSortPending then return end
    self._questLogSortPending = true
    local function run()
        self._questLogSortPending = false
        self:SortQuestLog()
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

function RouteQuestTracker:OnEnteringWorld()
    local now = (_G.GetTime and _G.GetTime()) or 0
    self._internalSuperTrackUntil = now + 3.0
    local curSuper = (_G.C_SuperTrack and type(_G.C_SuperTrack.GetSuperTrackedQuestID) == "function")
        and _G.C_SuperTrack.GetSuperTrackedQuestID() or nil
    if type(curSuper) == "number" and curSuper > 0 then
        self._lastAutoSuperTrackID = curSuper
    elseif CR.Config and CR.Config.GetCommittedPlan then
        local committed = CR.Config:GetCommittedPlan()
        local firstNode = committed and committed.orderedNodes and committed.orderedNodes[1]
        if firstNode and type(firstNode.questID) == "number" and firstNode.questID > 0 then
            self._lastAutoSuperTrackID = firstNode.questID
        end
    end
end

function RouteQuestTracker:OnSuperTrackingChanged()
    if not self._hasCompletedInitialPlan and CR.currentPlan == nil then
        return false
    end
    if not _G.C_SuperTrack or type(_G.C_SuperTrack.GetSuperTrackedQuestID) ~= "function" then return false end
    local qID = _G.C_SuperTrack.GetSuperTrackedQuestID()
    if type(qID) ~= "number" or qID <= 0 then return false end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if (now > 0 and now <= (self._internalSuperTrackUntil or 0)) or qID == self._lastAutoSuperTrackID or qID == self.firstActiveQuestID then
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
    if not self._hooksInstalled then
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
        end
    end

    if not self._campaignHooked and _G.CampaignQuestObjectiveTracker and _G.hooksecurefunc then
        if type(_G.CampaignQuestObjectiveTracker.LayoutContents) == "function" then
            _G.hooksecurefunc(_G.CampaignQuestObjectiveTracker, "LayoutContents", function()
                RouteQuestTracker:ScheduleSort()
            end)
            self._campaignHooked = true
        end
    end

    if not self._questLogHooksInstalled and _G.hooksecurefunc and CR.Config and CR.Config.Get and CR.Config:Get("routeSortQuestLog") == true then
        local attached = false
        if type(_G.QuestLogQuests_Update) == "function" then
            _G.hooksecurefunc("QuestLogQuests_Update", function()
                RouteQuestTracker:ScheduleQuestLogSort()
            end)
            attached = true
        end
        if type(_G.QuestMapFrame_UpdateAll) == "function" then
            _G.hooksecurefunc("QuestMapFrame_UpdateAll", function()
                RouteQuestTracker:ScheduleQuestLogSort()
            end)
            attached = true
        end
        if _G.QuestScrollFrame and type(_G.QuestScrollFrame.HookScript) == "function" then
            pcall(_G.QuestScrollFrame.HookScript, _G.QuestScrollFrame, "OnShow", function()
                RouteQuestTracker:ScheduleQuestLogSort()
            end)
            attached = true
        end
        if _G.QuestMapFrame and type(_G.QuestMapFrame.HookScript) == "function" then
            pcall(_G.QuestMapFrame.HookScript, _G.QuestMapFrame, "OnShow", function()
                RouteQuestTracker:ScheduleQuestLogSort()
            end)
            attached = true
        end
        if attached then
            self._questLogHooksInstalled = true
        end
    end

    return self._hooksInstalled == true
end

function RouteQuestTracker:OnPlanUpdated(plan, snapshot)
    self:SyncWatches(plan, snapshot)
    self:UpdateActiveHighlights(plan, snapshot)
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
    if self._sortQuestLogAfterCombat then
        self._sortQuestLogAfterCombat = nil
        self:ScheduleQuestLogSort()
    end
end

RouteQuestTracker:InstallHooks()
