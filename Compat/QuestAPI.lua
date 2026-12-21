-- Version-agnostic quest log, completion, objective, and tracking shims.
local _, CR = ...
CR = CR or _G.ChronoRoute

local QuestAPI = {}
CR.Compat.QuestAPI = QuestAPI

--- Queries the client dynamically so Forever (40), Retail (35), Cata/MoP (25), and Era (20) are always exact.
function QuestAPI:GetMaxQuestLogCap()
    if _G.C_QuestLog and type(_G.C_QuestLog.GetMaxNumQuestsCanAccept) == "function" then
        local cap = _G.C_QuestLog.GetMaxNumQuestsCanAccept()
        if type(cap) == "number" and cap > 0 then return cap end
    end
    if type(_G.MAX_QUESTS) == "number" and _G.MAX_QUESTS > 0 then return _G.MAX_QUESTS end
    if type(_G.MAX_QUESTLOG_QUESTS) == "number" and _G.MAX_QUESTLOG_QUESTS > 0 then return _G.MAX_QUESTLOG_QUESTS end
    return 25
end

QuestAPI._recentlyCompleted = {}
QuestAPI._lastKnownObjectives = {}

function QuestAPI:ClearQuestObjectiveCache(questID)
    if type(questID) == "number" and questID > 0 then
        self._lastKnownObjectives[questID] = nil
    elseif questID == nil then
        self._lastKnownObjectives = {}
    end
end

function QuestAPI:ClearQuestCompleted(questID)
    if type(questID) == "number" and questID > 0 then
        self._recentlyCompleted[questID] = nil
        self._lastKnownObjectives[questID] = nil
    end
end

function QuestAPI:MarkQuestCompleted(questID)
    if type(questID) == "number" and questID > 0 then
        self._recentlyCompleted[questID] = (type(_G.GetTime) == "function" and (_G.GetTime() + 15)) or true
        self._lastKnownObjectives[questID] = nil
    end
end

function QuestAPI:ClearRecentlyCompleted()
    self._recentlyCompleted = {}
end

local function ShallowCopyObjectives(objs)
    local copy = {}
    for i = 1, #objs do
        local o = objs[i]
        if type(o) == "table" then
            copy[i] = {
                text = o.text,
                type = o.type,
                finished = o.finished,
                numFulfilled = o.numFulfilled,
                numRequired = o.numRequired,
            }
        end
    end
    return copy
end

function QuestAPI:IsObjectiveDone(o)
    if type(o) ~= "table" then return false end
    if type(o.numRequired) == "number" and o.numRequired > 0 and type(o.numFulfilled) == "number" then
        return o.numFulfilled >= o.numRequired
    end
    if type(o.text) == "string" then
        local a, b = o.text:match("(%d+)%s*/%s*(%d+)")
        local na, nb = tonumber(a), tonumber(b)
        if na and nb and nb > 0 then
            return na >= nb
        end
    end
    return o.finished == true
end

function QuestAPI:IsQuestCompleted(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local recent = self._recentlyCompleted and self._recentlyCompleted[questID]
    if recent == true then
        return true
    elseif type(recent) == "number" then
        if type(_G.GetTime) == "function" and _G.GetTime() <= recent then
            return true
        end
        self._recentlyCompleted[questID] = nil
    end
    if _G.C_QuestLog and type(_G.C_QuestLog.IsQuestFlaggedCompleted) == "function" then
        return _G.C_QuestLog.IsQuestFlaggedCompleted(questID) == true
    end
    if type(_G.IsQuestFlaggedCompleted) == "function" then
        return _G.IsQuestFlaggedCompleted(questID) == true
    end
    return false
end

function QuestAPI:GetQuestObjectives(questID, logIndex)
    if type(questID) ~= "number" or questID <= 0 then return {} end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestObjectives) == "function" then
        local ok, objs = pcall(_G.C_QuestLog.GetQuestObjectives, questID)
        if ok and type(objs) == "table" and #objs > 0 then
            return objs
        end
    end
    if type(logIndex) == "number" and logIndex > 0
        and type(_G.GetNumQuestLeaderBoards) == "function"
        and type(_G.GetQuestLogLeaderBoard) == "function"
    then
        local okN, nLB = pcall(_G.GetNumQuestLeaderBoards, logIndex)
        if okN and type(nLB) == "number" and nLB > 0 then
            local fallback = {}
            for j = 1, nLB do
                local okLB, text, objType, finished = pcall(_G.GetQuestLogLeaderBoard, j, logIndex)
                if okLB and (text ~= nil or objType ~= nil or finished ~= nil) then
                    local cur, req = nil, nil
                    if type(text) == "string" then
                        local a, b = text:match("(%d+)%s*/%s*(%d+)")
                        local na, nb = tonumber(a), tonumber(b)
                        if na and nb and nb > 0 then
                            cur, req = na, nb
                        end
                    end
                    fallback[#fallback + 1] = {
                        text = text,
                        type = objType,
                        finished = (finished == true or finished == 1),
                        numFulfilled = cur,
                        numRequired = req,
                    }
                end
            end
            if #fallback > 0 then
                return fallback
            end
        end
    end
    return {}
end

function QuestAPI:ComputeRobustQuestComplete(questID, rawIsComplete, objs, readyForTurnIn, isFailed)
    if isFailed == true or rawIsComplete == -1 then
        return false, objs or {}, false
    end
    if isFailed == nil and type(questID) == "number" and questID > 0
        and _G.C_QuestLog and type(_G.C_QuestLog.IsFailed) == "function"
    then
        local okF, fRes = pcall(_G.C_QuestLog.IsFailed, questID)
        if okF and fRes == true then
            return false, objs or {}, false
        end
    end
    local ready = readyForTurnIn
    local hasReadyApi = (type(ready) == "boolean")
    if ready == nil and type(questID) == "number" and questID > 0
        and _G.C_QuestLog and type(_G.C_QuestLog.ReadyForTurnIn) == "function"
    then
        local okR, rRes = pcall(_G.C_QuestLog.ReadyForTurnIn, questID)
        if okR and type(rRes) == "boolean" then
            ready = rRes
            hasReadyApi = true
        end
    end
    objs = (type(objs) == "table") and objs or {}
    if #objs > 0 then
        if type(questID) == "number" and questID > 0 then
            self._lastKnownObjectives[questID] = ShallowCopyObjectives(objs)
        end
        for i = 1, #objs do
            if not self:IsObjectiveDone(objs[i]) then
                return false, objs, false
            end
        end
        if rawIsComplete == false and hasReadyApi and ready == false then
            return false, objs, false
        end
        return true, objs, false
    end
    local cached = (type(questID) == "number" and questID > 0) and self._lastKnownObjectives[questID] or nil
    if type(cached) == "table" and #cached > 0 then
        local hasUnfinished = false
        for i = 1, #cached do
            if not self:IsObjectiveDone(cached[i]) then
                hasUnfinished = true
                break
            end
        end
        if hasUnfinished and ready ~= true then
            return false, cached, true
        end
    end
    return (rawIsComplete == true or rawIsComplete == 1 or ready == true), objs, false
end

function QuestAPI:GetQuestRewardXP(questID)
    if type(_G.GetQuestLogRewardXP) == "function" and questID then
        local ok, xp = pcall(_G.GetQuestLogRewardXP, questID)
        if ok and type(xp) == "number" and xp > 0 then
            return xp
        end
    end
    return 0
end

local function IsDungeonTagCompat(questID)
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestTagInfo) == "function" then
        local ok, tag = pcall(_G.C_QuestLog.GetQuestTagInfo, questID)
        if ok and type(tag) == "table" then
            if tag.tagID == 81 or tag.tagID == 62 or tag.tagID == 88 or tag.tagID == 89
                or tag.tagName == "Dungeon" or tag.tagName == "Raid"
            then
                return true
            end
        end
    end
    return false
end

local function IsEliteTagCompat(questID, rawTag, suggestedGroup, isDungeon, title)
    if isDungeon == true then return false end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestTagInfo) == "function" then
        local ok, tag = pcall(_G.C_QuestLog.GetQuestTagInfo, questID)
        if ok and type(tag) == "table" then
            if tag.tagID == 81 or tag.tagID == 62 or tag.tagID == 88 or tag.tagID == 89
                or tag.tagName == "Dungeon" or tag.tagName == "Raid"
            then
                return false
            end
            if tag.tagID == 1 or tag.tagName == "Elite" or tag.tagName == "Group" then
                return true
            end
        end
    end
    if rawTag == "Elite" or rawTag == "Group" then
        return true
    end
    if type(suggestedGroup) == "number" and suggestedGroup > 0 then
        return true
    end
    if type(title) == "string" and (title:find("%(Elite%)") or title:find("%[Elite%]") or title:find("%(Group%)")) then
        return true
    end
    return false
end

function QuestAPI:IsEliteQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if IsDungeonTagCompat(questID) then return false end
    if IsEliteTagCompat(questID, nil, nil, false) then
        return true
    end
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local okL, qdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
        if okL and type(qdb) == "table" then
            if type(qdb.IsDungeonQuest) == "function" then
                local okD, isD = pcall(qdb.IsDungeonQuest, questID)
                if okD and isD == true then return false end
            end
            if type(qdb.IsRaidQuest) == "function" then
                local okR, isR = pcall(qdb.IsRaidQuest, questID)
                if okR and isR == true then return false end
            end
            if type(qdb.IsGroupQuest) == "function" then
                local okG, isG = pcall(qdb.IsGroupQuest, questID)
                if okG and isG == true then return true end
            elseif type(qdb.GetQuestTagInfo) == "function" then
                local okT, tagId = pcall(qdb.GetQuestTagInfo, questID)
                if okT and tagId == 1 then return true end
            end
        end
    end
    return false
end

function QuestAPI:GetQuestTimeLeft(questID, logIndex, hasActiveTimers)
    if type(questID) == "number" and questID > 0 and _G.C_QuestLog and type(_G.C_QuestLog.GetTimeAllowed) == "function" then
        local ok, totalTime, elapsedTime = pcall(_G.C_QuestLog.GetTimeAllowed, questID)
        if ok and type(totalTime) == "number" and totalTime > 0 then
            local rem = math.max(0, totalTime - (tonumber(elapsedTime) or 0))
            return rem, totalTime
        end
    end
    if hasActiveTimers == true and type(logIndex) == "number"
        and type(_G.GetQuestLogTimeLeft) == "function"
        and type(_G.SelectQuestLogEntry) == "function"
    then
        local prevSel = (_G.GetQuestLogSelection and _G.GetQuestLogSelection()) or nil
        pcall(_G.SelectQuestLogEntry, logIndex)
        local okT, rem = pcall(_G.GetQuestLogTimeLeft)
        if type(prevSel) == "number" and prevSel > 0 then
            pcall(_G.SelectQuestLogEntry, prevSel)
        end
        if okT and type(rem) == "number" and rem > 0 then
            return rem, nil
        end
    end
    return nil, nil
end

function QuestAPI:GetRemainingQuestTime(activeInfo, nowMono, nowEpoch)
    if type(activeInfo) ~= "table" then return nil end
    if type(activeInfo.deadlineMono) == "number" then
        local nm = nowMono or (_G.GetTime and _G.GetTime())
        if type(nm) == "number" then
            return math.max(0, activeInfo.deadlineMono - nm)
        end
    end
    if type(activeInfo.deadlineEpoch) == "number" then
        local ne = nowEpoch or (_G.time and _G.time())
        if type(ne) == "number" then
            return math.max(0, activeInfo.deadlineEpoch - ne)
        end
    end
    if type(activeInfo.timeLeft) == "number" then
        return math.max(0, activeInfo.timeLeft)
    end
    return nil
end

function QuestAPI:GetActiveQuests()
    local active = {}
    local count = 0
    local hasActiveTimers = false
    if type(_G.GetQuestTimers) == "function" then
        local okGT, t1 = pcall(_G.GetQuestTimers)
        hasActiveTimers = okGT and type(t1) == "number" and t1 > 0
    end
    local nowMono = (_G.GetTime and _G.GetTime()) or nil
    local nowEpoch = (_G.time and _G.time()) or nil

    local function attachTimer(entry, qID, logIndex)
        local rem, totalT = self:GetQuestTimeLeft(qID, logIndex, hasActiveTimers)
        if type(rem) == "number" and rem > 0 then
            entry.timeLeft = rem
            entry.timeTotal = totalT
            entry.deadlineMono = (type(nowMono) == "number") and (nowMono + rem) or nil
            entry.deadlineEpoch = (type(nowEpoch) == "number") and (nowEpoch + rem) or nil
        end
    end

    local function pruneObjectiveCache()
        if count > 0 and type(self._lastKnownObjectives) == "table" then
            for qID in pairs(self._lastKnownObjectives) do
                if not active[qID] then
                    self._lastKnownObjectives[qID] = nil
                end
            end
        end
    end

    if _G.C_QuestLog and type(_G.C_QuestLog.GetNumQuestLogEntries) == "function"
        and type(_G.C_QuestLog.GetInfo) == "function"
    then
        local numEntries = _G.C_QuestLog.GetNumQuestLogEntries() or 0
        local currentHeader = nil
        for i = 1, numEntries do
            local info = _G.C_QuestLog.GetInfo(i)
            if info and info.isHeader then
                currentHeader = info.title
            elseif info and not info.isHidden and type(info.questID) == "number" and info.questID > 0 then
                local rawComplete = (_G.C_QuestLog.IsComplete and _G.C_QuestLog.IsComplete(info.questID))
                    or info.isComplete
                local isFailed = (info.isFailed == true or rawComplete == -1)
                if not isFailed and type(_G.C_QuestLog.IsFailed) == "function" then
                    local okF, fRes = pcall(_G.C_QuestLog.IsFailed, info.questID)
                    if okF and fRes == true then isFailed = true end
                end
                local readyForTurnIn = nil
                if type(_G.C_QuestLog.ReadyForTurnIn) == "function" then
                    local okR, rRes = pcall(_G.C_QuestLog.ReadyForTurnIn, info.questID)
                    if okR and type(rRes) == "boolean" then
                        readyForTurnIn = rRes
                    end
                end
                local isDung = IsDungeonTagCompat(info.questID)
                local objs = self:GetQuestObjectives(info.questID, i)
                local robustComplete, finalObjs, transientEmpty = self:ComputeRobustQuestComplete(
                    info.questID, rawComplete, objs, readyForTurnIn, isFailed
                )
                local entry = {
                    questID = info.questID,
                    title = info.title,
                    header = currentHeader,
                    level = info.level or info.questLevel,
                    isComplete = robustComplete == true,
                    isFailed = isFailed == true,
                    readyForTurnIn = readyForTurnIn,
                    _transientEmptyObjs = transientEmpty == true,
                    isDungeon = isDung,
                    isElite = IsEliteTagCompat(info.questID, nil, info.suggestedGroup, isDung, info.title),
                    objectives = finalObjs,
                }
                attachTimer(entry, info.questID, i)
                active[info.questID] = entry
                count = count + 1
            end
        end
        pruneObjectiveCache()
        do
            local cap = CR.Compat and CR.Compat.CharacterAPI
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local hasLiveSkills = cap and (cap._cachedSkills ~= nil or type(_G.GetNumSkillLines) == "function" or type(_G.GetProfessions) == "function")
            if hasLiveSkills and count > 0 and lc and lc.NormalizeActiveQuestSkillGates then
                local skills = cap:GetSkills()
                lc:NormalizeActiveQuestSkillGates(active, { skills = skills })
            end
        end
        if CR.Config and CR.Config.SyncTimedQuests then
            CR.Config:SyncTimedQuests(active, nowEpoch)
        end
        return active, count
    end

    if type(_G.GetNumQuestLogEntries) == "function" and type(_G.GetQuestLogTitle) == "function" then
        local numEntries = _G.GetNumQuestLogEntries() or 0
        local currentHeader = nil
        for i = 1, numEntries do
            local title, level, questTag, isHeader, _, isComplete, _, questID = _G.GetQuestLogTitle(i)
            if isHeader then
                currentHeader = title
            elseif type(questID) == "number" and questID > 0 then
                local isFailed = (isComplete == -1)
                if not isFailed and _G.C_QuestLog and type(_G.C_QuestLog.IsFailed) == "function" then
                    local okF, fRes = pcall(_G.C_QuestLog.IsFailed, questID)
                    if okF and fRes == true then isFailed = true end
                end
                local readyForTurnIn = nil
                if _G.C_QuestLog and type(_G.C_QuestLog.ReadyForTurnIn) == "function" then
                    local okR, rRes = pcall(_G.C_QuestLog.ReadyForTurnIn, questID)
                    if okR and type(rRes) == "boolean" then
                        readyForTurnIn = rRes
                    end
                end
                local isDung = (questTag == "Dungeon" or questTag == "Raid") or IsDungeonTagCompat(questID)
                local objs = self:GetQuestObjectives(questID, i)
                local robustComplete, finalObjs, transientEmpty = self:ComputeRobustQuestComplete(
                    questID, isComplete, objs, readyForTurnIn, isFailed
                )
                local entry = {
                    questID = questID,
                    title = title,
                    header = currentHeader,
                    level = level,
                    isComplete = robustComplete == true,
                    isFailed = isFailed == true,
                    readyForTurnIn = readyForTurnIn,
                    _transientEmptyObjs = transientEmpty == true,
                    isDungeon = isDung,
                    isElite = IsEliteTagCompat(questID, questTag, nil, isDung, title),
                    objectives = finalObjs,
                }
                attachTimer(entry, questID, i)
                active[questID] = entry
                count = count + 1
            end
        end
        pruneObjectiveCache()
        do
            local cap = CR.Compat and CR.Compat.CharacterAPI
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local hasLiveSkills = cap and (cap._cachedSkills ~= nil or type(_G.GetNumSkillLines) == "function" or type(_G.GetProfessions) == "function")
            if hasLiveSkills and count > 0 and lc and lc.NormalizeActiveQuestSkillGates then
                local skills = cap:GetSkills()
                lc:NormalizeActiveQuestSkillGates(active, { skills = skills })
            end
        end
        if CR.Config and CR.Config.SyncTimedQuests then
            CR.Config:SyncTimedQuests(active, nowEpoch)
        end
    end

    return active, count
end

function QuestAPI:TrackQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if _G.C_QuestLog and type(_G.C_QuestLog.AddQuestWatch) == "function" then
        local ok = pcall(_G.C_QuestLog.AddQuestWatch, questID)
        return ok
    end
    return false
end

function QuestAPI:UntrackQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if _G.C_QuestLog and type(_G.C_QuestLog.RemoveQuestWatch) == "function" then
        local ok = pcall(_G.C_QuestLog.RemoveQuestWatch, questID)
        return ok
    end
    return false
end

function QuestAPI:SuperTrackQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    if _G.C_SuperTrack and type(_G.C_SuperTrack.SetSuperTrackedQuestID) == "function" then
        local ok = pcall(_G.C_SuperTrack.SetSuperTrackedQuestID, questID)
        return ok
    end
    return false
end

function QuestAPI:GetQuestTitle(questID)
    if type(questID) ~= "number" or questID <= 0 then return nil end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetTitleForQuestID) == "function" then
        local ok, title = pcall(_G.C_QuestLog.GetTitleForQuestID, questID)
        if ok and type(title) == "string" and title ~= "" then return title end
    end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestInfo) == "function" then
        local ok, info = pcall(_G.C_QuestLog.GetQuestInfo, questID)
        if ok and type(info) == "table" and type(info.title) == "string" and info.title ~= "" then
            return info.title
        elseif ok and type(info) == "string" and info ~= "" then
            return info
        end
    end
    if type(_G.QuestUtils_GetQuestName) == "function" then
        local ok, title = pcall(_G.QuestUtils_GetQuestName, questID)
        if ok and type(title) == "string" and title ~= "" then return title end
    end
    local snap = CR.lastSnapshot
    local aq = snap and snap.activeQuests and snap.activeQuests[questID]
    if aq and type(aq.title) == "string" and aq.title ~= "" then return aq.title end
    local plan = CR.currentPlan
    local gq = plan and plan.graph and plan.graph.quests and plan.graph.quests[questID]
    if gq and type(gq.name) == "string" and gq.name ~= "" then return gq.name end
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    if pbg and type(pbg.GetDataset) == "function" then
        local flavor = (snap and snap.flavor)
            or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
            or "forever"
        local ds = pbg:GetDataset(flavor)
        local raw = ds and ds.quests and ds.quests[questID]
        if raw and type(raw.n) == "string" and raw.n ~= "" then return raw.n end
    end
    local qdb = CR.Providers and CR.Providers.QuestieDB
    if qdb and type(qdb.GetQuestName) == "function" then
        local ok, title = pcall(qdb.GetQuestName, qdb, questID)
        if ok and type(title) == "string" and title ~= "" then return title end
    end
    return nil
end

QuestAPI.GetQuestName = QuestAPI.GetQuestTitle
