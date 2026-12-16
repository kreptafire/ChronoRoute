-- Native WoW API graph provider (Retail primary alongside BtWQuests + live state overlay everywhere).
local _, CR = ...
CR = CR or _G.ChronoRoute

local Provider = {
    name = "NativeAPI",
    priority = 50,
}
CR.Providers.NativeAPI = Provider

function Provider:IsAvailable()
    return true
end

function Provider:CollectQuests(snapshot)
    local records = {}
    local activeQuests = snapshot and snapshot.activeQuests or {}
    local QuestAPI = CR.Compat.QuestAPI
    local curPos = snapshot and snapshot.position or {}
    local mapID = curPos.uiMapID

    -- 1. Live active Quest Log entries (exact objectives + XP on all WoW versions)
    for qID, info in pairs(activeQuests) do
        local xp = QuestAPI and QuestAPI:GetQuestRewardXP(qID) or 0
        local objs = {}
        for idx, obj in ipairs(info.objectives or {}) do
            if not obj.finished then
                local locs = {}
                if mapID and _G.C_QuestLog and _G.C_QuestLog.GetNextWaypoint then
                    local ok, wx, wy = pcall(_G.C_QuestLog.GetNextWaypoint, qID)
                    if ok and type(wx) == "number" and type(wy) == "number" then
                        local sx = (wx <= 1 and wy <= 1) and (wx * 100) or wx
                        local sy = (wx <= 1 and wy <= 1) and (wy * 100) or wy
                        locs[#locs + 1] = { uiMapID = mapID, instanceID = curPos.instanceID or 1, x = sx, y = sy, coordSpace = "map" }
                    end
                end
                objs[#objs + 1] = {
                    index = idx,
                    kind = obj.type or "objective",
                    text = obj.text,
                    locations = locs,
                }
            end
        end
        records[qID] = {
            questID = qID,
            name = info.title or ("Quest " .. qID),
            source = "NativeAPI",
            minLevel = 1,
            questLevel = info.level or (snapshot and snapshot.level) or 1,
            zoneMapID = mapID,
            isDungeon = info.isDungeon == true,
            rewardXP = xp,
            prereqAll = {},
            prereqAny = {},
            exclusiveWith = {},
            blockedAfter = {},
            rewardRep = {},
            starters = {},
            finishers = {},
            objectives = objs,
        }
    end

    -- 2. Retail C_QuestLine available quest pins on current map
    if mapID and _G.C_QuestLine and type(_G.C_QuestLine.GetAvailableQuestLines) == "function" then
        local ok, lines = pcall(_G.C_QuestLine.GetAvailableQuestLines, mapID)
        if ok and type(lines) == "table" then
            for _, line in ipairs(lines) do
                if type(line.questID) == "number" and line.questID > 0 and not records[line.questID] then
                    local pt = (type(line.x) == "number" and type(line.y) == "number")
                        and { { uiMapID = mapID, instanceID = curPos.instanceID or 1, x = line.x, y = line.y } }
                        or {}
                    records[line.questID] = {
                        questID = line.questID,
                        name = line.questName or ("Quest " .. line.questID),
                        source = "NativeAPI",
                        minLevel = 1,
                        questLevel = snapshot and snapshot.level or 1,
                        zoneMapID = mapID,
                        rewardXP = 0,
                        prereqAll = {},
                        prereqAny = {},
                        exclusiveWith = {},
                        blockedAfter = {},
                        rewardRep = {},
                        starters = pt,
                        finishers = pt,
                        objectives = {},
                    }
                end
            end
        end
    end

    return records
end

CR.Providers.Registry:Register(Provider)
