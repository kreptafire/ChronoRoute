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

local function NormalizeNativeMapLoc(wx, wy, uiMapID, instanceID)
    if type(wx) ~= "number" or type(wy) ~= "number" or type(uiMapID) ~= "number" or uiMapID <= 0 then
        return nil
    end
    local sx = (wx >= 0 and wx <= 1 and wy >= 0 and wy <= 1) and (wx * 100) or wx
    local sy = (wx >= 0 and wx <= 1 and wy >= 0 and wy <= 1) and (wy * 100) or wy
    if sx < 0 or sx > 100 or sy < 0 or sy > 100 then
        return nil
    end
    return {
        uiMapID = uiMapID,
        instanceID = instanceID or 1,
        x = sx,
        y = sy,
        mapX = sx,
        mapY = sy,
        coordSpace = "map",
    }
end

function Provider:CollectQuests(snapshot)
    local records = {}
    local activeQuests = snapshot and snapshot.activeQuests or {}
    local QuestAPI = CR.Compat.QuestAPI
    local curPos = snapshot and snapshot.position or {}
    local mapID = curPos.uiMapID
    local instID = curPos.instanceID or 1
    local cql = _G.C_QuestLog

    local poiByQuest = {}
    if mapID and cql and type(cql.GetQuestsOnMap) == "function" then
        local okMap, mapQuests = pcall(cql.GetQuestsOnMap, mapID)
        if okMap and type(mapQuests) == "table" then
            for _, info in ipairs(mapQuests) do
                if type(info) == "table" and type(info.questID) == "number" and info.questID > 0 then
                    local loc = NormalizeNativeMapLoc(info.x, info.y, mapID, instID)
                    if loc then
                        local list = poiByQuest[info.questID]
                        if not list then
                            list = {}
                            poiByQuest[info.questID] = list
                        end
                        list[#list + 1] = loc
                    end
                end
            end
        end
    end

    -- 1. Live active Quest Log entries (exact objectives + XP on all WoW versions)
    for qID, info in pairs(activeQuests) do
        local xp = QuestAPI and QuestAPI:GetQuestRewardXP(qID) or 0
        local objs = {}
        for idx, obj in ipairs(info.objectives or {}) do
            if not obj.finished then
                local locs = {}
                local seenLoc = {}
                local function pushLoc(loc)
                    if not loc then return end
                    local key = string.format("%d:%.2f:%.2f", loc.uiMapID, loc.x, loc.y)
                    if not seenLoc[key] then
                        seenLoc[key] = true
                        locs[#locs + 1] = loc
                    end
                end
                if mapID and cql and type(cql.GetNextWaypointForMap) == "function" then
                    local okWM, wx, wy = pcall(cql.GetNextWaypointForMap, qID, mapID)
                    if okWM then
                        pushLoc(NormalizeNativeMapLoc(wx, wy, mapID, instID))
                    end
                end
                if cql and type(cql.GetNextWaypoint) == "function" then
                    local okW, r1, r2, r3 = pcall(cql.GetNextWaypoint, qID)
                    if okW then
                        if type(r3) == "number" then
                            if type(r1) == "number" and r1 > 0 and (not mapID or r1 == mapID) then
                                pushLoc(NormalizeNativeMapLoc(r2, r3, r1, instID))
                            end
                        elseif mapID and type(r1) == "number" and type(r2) == "number" then
                            pushLoc(NormalizeNativeMapLoc(r1, r2, mapID, instID))
                        end
                    end
                end
                if #locs == 0 and poiByQuest[qID] then
                    for _, pt in ipairs(poiByQuest[qID]) do
                        pushLoc(pt)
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
