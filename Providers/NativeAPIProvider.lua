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
        isNativePOI = true,
    }
end

local function ShallowCopyLocs(locs)
    if type(locs) ~= "table" or #locs == 0 then
        return {}
    end
    local out = {}
    for i, loc in ipairs(locs) do
        out[i] = loc
    end
    return out
end

local function ClassifyTransitText(text)
    if type(text) ~= "string" or text == "" then return "portal" end
    local l = text:lower()
    if l:find("portal", 1, true) or l:find("sanctum", 1, true) or l:find("waystone", 1, true)
        or l:find("teleporter", 1, true) or l:find("gate", 1, true)
    then
        return "portal"
    elseif l:find("zeppelin", 1, true) or l:find("airship", 1, true) then
        return "zeppelin"
    elseif l:find("boat", 1, true) or l:find("ship", 1, true) or l:find("ferry", 1, true) or l:find("dock", 1, true) then
        return "boat"
    elseif l:find("tram", 1, true) then
        return "tram"
    elseif l:find("flight", 1, true) or l:find("fly", 1, true) or l:find("gryphon", 1, true)
        or l:find("wyvern", 1, true) or l:find("hippogryph", 1, true)
    then
        return "taxi"
    elseif l:find("hearth", 1, true) then
        return "hearth"
    end
    return "portal"
end

local function ResolveMapInstanceID(uiMapID, sx, sy, fallbackInstID)
    local navNet = CR.Navigation and CR.Navigation.TravelNetwork
    if navNet and navNet.GetInstanceForMap then
        local inst = navNet:GetInstanceForMap(uiMapID)
        if type(inst) == "number" and inst >= 0 then
            return inst, nil, nil
        end
    end
    if _G.C_Map and type(_G.C_Map.GetWorldPosFromMapPos) == "function" and type(uiMapID) == "number" then
        local nx = (sx and sx > 1) and (sx / 100) or (sx or 0.5)
        local ny = (sy and sy > 1) and (sy / 100) or (sy or 0.5)
        local vec = (type(_G.CreateVector2D) == "function") and _G.CreateVector2D(nx, ny) or { x = nx, y = ny }
        local okW, contID, worldPos = pcall(_G.C_Map.GetWorldPosFromMapPos, uiMapID, vec)
        if okW and type(contID) == "number" and contID >= 0 then
            local wx = worldPos and worldPos.x
            local wy = worldPos and worldPos.y
            return contID, wx, wy
        end
    end
    return fallbackInstID or 1, nil, nil
end

local function GetMapPOIsCached(targetMapID, mapPOICache, cql, fallbackInstID)
    if not targetMapID or targetMapID <= 0 or not cql or type(cql.GetQuestsOnMap) ~= "function" then
        return nil
    end
    if mapPOICache and mapPOICache[targetMapID] ~= nil then
        return mapPOICache[targetMapID]
    end
    local byQ = {}
    local okMap, mapQuests = pcall(cql.GetQuestsOnMap, targetMapID)
    if okMap and type(mapQuests) == "table" then
        for _, info in ipairs(mapQuests) do
            if type(info) == "table" and type(info.questID) == "number" and info.questID > 0 then
                local norm = NormalizeNativeMapLoc(info.x, info.y, targetMapID, fallbackInstID)
                if norm then
                    local tInst = ResolveMapInstanceID(targetMapID, norm.x, norm.y, fallbackInstID)
                    norm.instanceID = tInst
                    local list = byQ[info.questID]
                    if not list then
                        list = {}
                        byQ[info.questID] = list
                    end
                    list[#list + 1] = norm
                end
            end
        end
    end
    if mapPOICache then mapPOICache[targetMapID] = byQ end
    return byQ
end

local function ResolveTrueQuestMapID(qID)
    if type(_G.GetQuestUiMapID) == "function" then
        local ok, mID = pcall(_G.GetQuestUiMapID, qID)
        if ok and type(mID) == "number" and mID > 0 then
            return mID
        end
    end
    if _G.C_TaskQuest and type(_G.C_TaskQuest.GetQuestZoneID) == "function" then
        local ok, mID = pcall(_G.C_TaskQuest.GetQuestZoneID, qID)
        if ok and type(mID) == "number" and mID > 0 then
            return mID
        end
    end
    return nil
end

local function CollectQuestLivePOIs(qID, mapID, instID, cql, poiByQuest, mapPOICache)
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

    local wpText = nil
    local isTransit = false
    if cql and type(cql.GetNextWaypointText) == "function" then
        local okT, txt = pcall(cql.GetNextWaypointText, qID)
        if okT and type(txt) == "string" and txt ~= "" then
            wpText = txt
            isTransit = true
        end
    end

    local nextWpLoc = nil
    if cql and type(cql.GetNextWaypoint) == "function" then
        local okW, r1, r2, r3 = pcall(cql.GetNextWaypoint, qID)
        if okW then
            if type(r3) == "number" then
                if type(r1) == "number" and r1 > 0 then
                    local norm = NormalizeNativeMapLoc(r2, r3, r1, instID)
                    if norm then
                        norm.instanceID = (r1 == mapID) and instID or ResolveMapInstanceID(r1, norm.x, norm.y, instID)
                        nextWpLoc = norm
                    end
                end
            elseif mapID and type(r1) == "number" and type(r2) == "number" then
                nextWpLoc = NormalizeNativeMapLoc(r1, r2, mapID, instID)
            end
        end
    end

    local transitHint = nil
    if isTransit and nextWpLoc then
        transitHint = {
            pos = nextWpLoc,
            text = wpText,
            kind = ClassifyTransitText(wpText),
        }
    end

    local trueMapID = ResolveTrueQuestMapID(qID)
    if trueMapID and trueMapID > 0 and trueMapID ~= mapID then
        local trueMapPOIs = GetMapPOIsCached(trueMapID, mapPOICache, cql, instID)
        if trueMapPOIs and trueMapPOIs[qID] then
            for _, pt in ipairs(trueMapPOIs[qID]) do
                pushLoc(pt)
            end
        end
        if #locs == 0 and cql and type(cql.GetNextWaypointForMap) == "function" then
            local okWM, wx, wy = pcall(cql.GetNextWaypointForMap, qID, trueMapID)
            if okWM then
                local norm = NormalizeNativeMapLoc(wx, wy, trueMapID, instID)
                if norm then
                    norm.instanceID = ResolveMapInstanceID(trueMapID, norm.x, norm.y, instID)
                    pushLoc(norm)
                end
            end
        end
    end

    local knownOtherMap = (trueMapID ~= nil and trueMapID > 0 and trueMapID ~= mapID and #locs > 0)
    if not isTransit then
        if nextWpLoc then
            pushLoc(nextWpLoc)
            if mapID and nextWpLoc.uiMapID ~= mapID then
                knownOtherMap = true
                trueMapID = trueMapID or nextWpLoc.uiMapID
            end
        end
        if not knownOtherMap then
            if mapID and cql and type(cql.GetNextWaypointForMap) == "function" then
                local okWM, wx, wy = pcall(cql.GetNextWaypointForMap, qID, mapID)
                if okWM then
                    pushLoc(NormalizeNativeMapLoc(wx, wy, mapID, instID))
                end
            end
            if #locs == 0 and poiByQuest[qID] then
                for _, pt in ipairs(poiByQuest[qID]) do
                    pushLoc(pt)
                end
            end
            if #locs == 0 and mapID and type(_G.QuestPOIGetIconInfo) == "function" then
                local okP, _, px, py = pcall(_G.QuestPOIGetIconInfo, qID)
                if okP then
                    pushLoc(NormalizeNativeMapLoc(px, py, mapID, instID))
                end
            end
        end
    elseif #locs == 0 and transitHint then
        local fb = {}
        for k, v in pairs(transitHint.pos) do fb[k] = v end
        fb.isTransitWaypoint = true
        fb.transitText = transitHint.text
        fb.transitKind = transitHint.kind
        pushLoc(fb)
    end

    return locs, transitHint, trueMapID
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

    local mapPOICache = {}
    if mapID then mapPOICache[mapID] = poiByQuest end

    -- 1. Live active Quest Log entries (exact objectives + XP on all WoW versions)
    for qID, info in pairs(activeQuests) do
        local xp = QuestAPI and QuestAPI:GetQuestRewardXP(qID) or 0
        local livePOIs, transitHint, trueMapID = CollectQuestLivePOIs(qID, mapID, instID, cql, poiByQuest, mapPOICache)
        local objs = {}
        for idx, obj in ipairs(info.objectives or {}) do
            if not obj.finished then
                objs[#objs + 1] = {
                    index = idx,
                    kind = obj.type or "objective",
                    text = obj.text,
                    locations = ShallowCopyLocs(livePOIs),
                }
            end
        end
        local finishers = (info.isComplete == true and #livePOIs > 0) and ShallowCopyLocs(livePOIs) or {}
        records[qID] = {
            questID = qID,
            name = info.title or ("Quest " .. qID),
            source = "NativeAPI",
            minLevel = 1,
            questLevel = info.level or (snapshot and snapshot.level) or 1,
            zoneMapID = trueMapID or mapID,
            blizzardTransitHint = transitHint,
            isDungeon = info.isDungeon == true,
            isElite = info.isElite == true,
            rewardXP = xp,
            prereqAll = {},
            prereqAny = {},
            exclusiveWith = {},
            blockedAfter = {},
            rewardRep = {},
            starters = {},
            finishers = finishers,
            objectives = objs,
        }
    end

    -- 2. Retail C_QuestLine available quest pins on current map
    if mapID and _G.C_QuestLine and type(_G.C_QuestLine.GetAvailableQuestLines) == "function" then
        local ok, lines = pcall(_G.C_QuestLine.GetAvailableQuestLines, mapID)
        if ok and type(lines) == "table" then
            for _, line in ipairs(lines) do
                if type(line.questID) == "number" and line.questID > 0 and not records[line.questID] then
                    local normPt = NormalizeNativeMapLoc(line.x, line.y, mapID, instID)
                    local pt = normPt and { normPt } or {}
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
                        finishers = {},
                        objectives = {},
                    }
                end
            end
        end
    end

    return records
end

CR.Providers.Registry:Register(Provider)
