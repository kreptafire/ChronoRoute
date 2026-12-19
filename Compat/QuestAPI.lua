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

function QuestAPI:MarkQuestCompleted(questID)
    if type(questID) == "number" and questID > 0 then
        self._recentlyCompleted[questID] = (type(_G.GetTime) == "function" and (_G.GetTime() + 15)) or true
    end
end

function QuestAPI:ClearRecentlyCompleted()
    self._recentlyCompleted = {}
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

function QuestAPI:GetQuestObjectives(questID)
    if type(questID) ~= "number" or questID <= 0 then return {} end
    if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestObjectives) == "function" then
        local ok, objs = pcall(_G.C_QuestLog.GetQuestObjectives, questID)
        if ok and type(objs) == "table" then
            return objs
        end
    end
    return {}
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

function QuestAPI:GetActiveQuests()
    local active = {}
    local count = 0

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
                local isComplete = (_G.C_QuestLog.IsComplete and _G.C_QuestLog.IsComplete(info.questID))
                    or info.isComplete == true
                local isDung = IsDungeonTagCompat(info.questID)
                local objs = self:GetQuestObjectives(info.questID)
                active[info.questID] = {
                    questID = info.questID,
                    title = info.title,
                    header = currentHeader,
                    level = info.level or info.questLevel,
                    isComplete = isComplete == true,
                    isDungeon = isDung,
                    isElite = IsEliteTagCompat(info.questID, nil, info.suggestedGroup, isDung, info.title),
                    objectives = objs,
                }
                count = count + 1
            end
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
                local isDung = (questTag == "Dungeon" or questTag == "Raid") or IsDungeonTagCompat(questID)
                local objs = self:GetQuestObjectives(questID)
                active[questID] = {
                    questID = questID,
                    title = title,
                    header = currentHeader,
                    level = level,
                    isComplete = (isComplete == 1 or isComplete == true),
                    isDungeon = isDung,
                    isElite = IsEliteTagCompat(questID, questTag, nil, isDung, title),
                    objectives = objs,
                }
                count = count + 1
            end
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
