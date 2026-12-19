-- QuestieDB (X-Contract-Version: 6 / Forever & Classic) graph provider.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Provider = {
    name = "QuestieDB",
    priority = 100,
}
CR.Providers.QuestieDB = Provider

Provider.RACE_MASKS = {
    Human = 1,
    Orc = 2,
    Dwarf = 4,
    NightElf = 8,
    Scourge = 16,
    Undead = 16,
    Tauren = 32,
    Gnome = 64,
    Troll = 128,
    Goblin = 256,
    BloodElf = 512,
    Draenei = 1024,
    Worgen = 2097152,
    Pandaren = 8388608,
    SkyborneAlliance = 4294967296,
    SkyborneHorde = 8589934592,
}

Provider.CLASS_MASKS = {
    WARRIOR = 1,
    PALADIN = 2,
    HUNTER = 4,
    ROGUE = 8,
    PRIEST = 16,
    DEATHKNIGHT = 32,
    DEATH_KNIGHT = 32,
    SHAMAN = 64,
    MAGE = 128,
    WARLOCK = 256,
    MONK = 512,
    DRUID = 1024,
}

--- 64-bit safe bitwise overlap (preserves Forever Skyborne bits >= 32 without bit.band truncation).
function Provider.MasksOverlap(a, b)
    a = tonumber(a) or 0
    b = tonumber(b) or 0
    if a <= 0 or b <= 0 then return false end
    while a > 0 and b > 0 do
        if (a % 2 == 1) and (b % 2 == 1) then
            return true
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
    end
    return false
end

function Provider:GetRaceMask(raceID, raceFile, faction)
    local lib = self._lib
    local byId = lib and lib.Enum and lib.Enum.raceMaskById
    if byId and raceID and byId[raceID] then return byId[raceID] end
    if raceFile == "Skyborne" then
        if faction == "Alliance" then return self.RACE_MASKS.SkyborneAlliance end
        if faction == "Horde" then return self.RACE_MASKS.SkyborneHorde end
    end
    return raceFile and self.RACE_MASKS[raceFile] or nil
end

function Provider:GetClassMask(classFile)
    if not classFile then return nil end
    local normalized = classFile == "DEATHKNIGHT" and "DEATH_KNIGHT" or classFile
    local lib = self._lib
    local keys = lib and lib.Enum and lib.Enum.classKeys
    if keys and keys[normalized] then return keys[normalized] end
    return self.CLASS_MASKS[normalized] or self.CLASS_MASKS[classFile]
end

function Provider:SetProvider(lib)
    self._resolved = true
    self._lib = lib
end

function Provider:AcquireLibrary()
    if self._resolved then return self._lib end
    self._resolved = true
    if type(_G.GetLibQuestieDB) == "function" then
        local ok, lib = pcall(_G.GetLibQuestieDB, 6, "ChronoRoute", function() end)
        if ok and type(lib) == "table" and type(lib.Quest) == "table" then
            self._lib = lib
            return self._lib
        end
    end
    if type(_G.QuestDB) == "table" then
        local enum = type(_G.LibQuestieDB) == "table" and _G.LibQuestieDB.Enum or nil
        self._lib = { Quest = _G.QuestDB, Enum = enum }
        return self._lib
    end
    return nil
end

function Provider:IsAvailable(snapshot, options)
    local flavor = snapshot and snapshot.flavor
    if flavor == "retail" then return false end
    -- Skip slow runtime full-DB scan if the offline prebuilt graph is loaded
    if not (options and options.forceRuntimeDB) and CR.Providers.PrebuiltGraph and CR.Providers.PrebuiltGraph:IsAvailable(snapshot) then
        return false
    end
    local lib = self:AcquireLibrary()
    return lib ~= nil and type(lib.Quest) == "table"
end

local function InferInstanceID(uiMapID)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if uiMapID and net and net.GetInstanceForMap then
        local inst = net:GetInstanceForMap(uiMapID)
        if inst ~= nil then return inst end
    end
    return 1
end

local function ExtractSpawns(spawnsMap, npcID, objID)
    local locations = {}
    if type(spawnsMap) ~= "table" then return locations end
    for uiMapID, coords in pairs(spawnsMap) do
        if type(uiMapID) == "number" and type(coords) == "table" then
            for _, pt in ipairs(coords) do
                if type(pt) == "table" and type(pt[1]) == "number" and type(pt[2]) == "number" then
                    locations[#locations + 1] = {
                        uiMapID = uiMapID,
                        instanceID = InferInstanceID(uiMapID),
                        x = pt[1],
                        y = pt[2],
                        npcID = npcID,
                        objID = objID,
                    }
                end
            end
        end
    end
    return locations
end

function Provider:ResolveEntityLocations(idList, kind)
    local lib = self._lib
    local tbl = lib and (kind == "npc" and lib.NPC or lib.Object)
    if type(idList) ~= "table" or not tbl or type(tbl.GetSpawns) ~= "function" then
        return {}
    end
    local out = {}
    for _, entityID in ipairs(idList) do
        local ok, spawns = pcall(tbl.GetSpawns, entityID)
        if ok and type(spawns) == "table" then
            for _, loc in ipairs(ExtractSpawns(spawns, kind == "npc" and entityID or nil, kind == "object" and entityID or nil)) do
                out[#out + 1] = loc
            end
        end
    end
    return out
end

local function SafeRead(tbl, fnName, qID)
    if not tbl or type(tbl[fnName]) ~= "function" then return nil end
    local ok, val = pcall(tbl[fnName], qID)
    return ok and val or nil
end

function Provider:BuildRecord(qID)
    local lib = self._lib
    local qdb = lib and lib.Quest
    if not qdb then return nil end

    local name = SafeRead(qdb, "GetName", qID)
    local startedBy = SafeRead(qdb, "GetStartedBy", qID)
    local finishedBy = SafeRead(qdb, "GetFinishedBy", qID)
    local reqLevel = SafeRead(qdb, "GetRequiredLevel", qID)
    local qLevel = SafeRead(qdb, "GetQuestLevel", qID)
    local reqMaxLevel = SafeRead(qdb, "GetRequiredMaxLevel", qID)
    local reqRaces = SafeRead(qdb, "GetRequiredRaces", qID)
    local reqClasses = SafeRead(qdb, "GetRequiredClasses", qID)
    local preGroup = SafeRead(qdb, "GetPreQuestGroup", qID)
    local preSingle = SafeRead(qdb, "GetPreQuestSingle", qID)
    local parentQuest = SafeRead(qdb, "GetParentQuest", qID)
    local exclusiveTo = SafeRead(qdb, "GetExclusiveTo", qID)
    local nextInChain = SafeRead(qdb, "GetNextQuestInChain", qID)
    local untilCompleted = SafeRead(qdb, "GetAvailableUntilCompleted", qID)
    local reqMinRep = SafeRead(qdb, "GetRequiredMinRep", qID)
    local reqMaxRep = SafeRead(qdb, "GetRequiredMaxRep", qID)
    local reqSkill = SafeRead(qdb, "GetRequiredSkill", qID)
    local repReward = SafeRead(qdb, "GetReputationReward", qID)
    local zoneOrSort = SafeRead(qdb, "GetZoneOrSort", qID)
    local specialFlags = SafeRead(qdb, "GetSpecialFlags", qID)
    local isDung = SafeRead(qdb, "IsDungeonQuest", qID) == true
    local isRaid = SafeRead(qdb, "IsRaidQuest", qID) == true
    local isEliteTag = false
    if not isDung and not isRaid then
        if type(qdb.IsGroupQuest) == "function" then
            isEliteTag = SafeRead(qdb, "IsGroupQuest", qID) == true
        elseif type(qdb.GetQuestTagInfo) == "function" then
            local okT, tagId = pcall(qdb.GetQuestTagInfo, qID)
            isEliteTag = (okT and tagId == 1) or false
        end
    end
    local objText = SafeRead(qdb, "GetObjectivesText", qID)
    local rawObjectives = SafeRead(qdb, "GetObjectives", qID)
    local requiredSourceItems = SafeRead(qdb, "GetRequiredSourceItems", qID)
    if requiredSourceItems == nil and type(qdb.Get) == "function" then
        local okR, vR = pcall(qdb.Get, qID, "requiredSourceItems")
        if okR then requiredSourceItems = vR end
    end
    local sourceItemId = SafeRead(qdb, "GetSourceItemId", qID)
    if sourceItemId == nil and type(qdb.Get) == "function" then
        local okS, vS = pcall(qdb.Get, qID, "sourceItemId")
        if okS then sourceItemId = vS end
    end

    local starterIDs = {}
    local starterCount = 0
    if type(startedBy) == "table" then
        for _, grp in ipairs({ startedBy[1] or startedBy.npcIds, startedBy[2] or startedBy.objectIds }) do
            if type(grp) == "table" then
                for _, eid in ipairs(grp) do
                    local n = tonumber(eid)
                    if n and n > 0 and not starterIDs[n] then
                        starterIDs[n] = true
                        starterCount = starterCount + 1
                    end
                end
            end
        end
    end
    local finisherCount = 0
    local sharesStarterFinisher = starterCount > 0
    if type(finishedBy) == "table" then
        local matched = false
        for _, grp in ipairs({ finishedBy[1] or finishedBy.npcIds, finishedBy[2] or finishedBy.objectIds }) do
            if type(grp) == "table" then
                for _, eid in ipairs(grp) do
                    local n = tonumber(eid)
                    if n and n > 0 then
                        finisherCount = finisherCount + 1
                        if starterIDs[n] then matched = true end
                    end
                end
            end
        end
        if finisherCount > 0 then
            sharesStarterFinisher = matched
        end
    end
    local hasObjText = false
    if type(objText) == "table" then
        for _, t in ipairs(objText) do
            if type(t) == "string" and t:match("%S") then
                hasObjText = true
                break
            end
        end
    elseif type(objText) == "string" and objText:match("%S") then
        hasObjText = true
    end
    local hasLootObj = type(rawObjectives) == "table"
        and type(rawObjectives[3] or rawObjectives["3"]) == "table"
        and #(rawObjectives[3] or rawObjectives["3"]) > 0
    local hasNonLootObj = type(rawObjectives) == "table" and (
        (type(rawObjectives[1] or rawObjectives["1"]) == "table" and #(rawObjectives[1] or rawObjectives["1"]) > 0)
        or (type(rawObjectives[2] or rawObjectives["2"]) == "table" and #(rawObjectives[2] or rawObjectives["2"]) > 0)
        or (type(rawObjectives[5] or rawObjectives["5"]) == "table" and #(rawObjectives[5] or rawObjectives["5"]) > 0)
    )
    local isRepeatable = type(specialFlags) == "number" and (specialFlags % 2 == 1) or false
    local isDirectTurnin = sharesStarterFinisher and (
        (isRepeatable and hasLootObj)
        or (not hasObjText and hasLootObj and not hasNonLootObj)
    )

    local starters = {}
    if type(startedBy) == "table" then
        for _, loc in ipairs(self:ResolveEntityLocations(startedBy[1] or startedBy.npcIds, "npc")) do
            starters[#starters + 1] = loc
        end
        for _, loc in ipairs(self:ResolveEntityLocations(startedBy[2] or startedBy.objectIds, "object")) do
            starters[#starters + 1] = loc
        end
    end

    local finishers = {}
    local hasDeclaredFinisher = false
    if type(finishedBy) == "table" then
        local npcIds = finishedBy[1] or finishedBy.npcIds
        local objIds = finishedBy[2] or finishedBy.objectIds
        hasDeclaredFinisher = (type(npcIds) == "table" and #npcIds > 0) or (type(objIds) == "table" and #objIds > 0)
        for _, loc in ipairs(self:ResolveEntityLocations(npcIds, "npc")) do
            finishers[#finishers + 1] = loc
        end
        for _, loc in ipairs(self:ResolveEntityLocations(objIds, "object")) do
            finishers[#finishers + 1] = loc
        end
    end
    local hasMissingFinisher = hasDeclaredFinisher and (#finishers == 0)

    local objectives = {}
    if type(rawObjectives) == "table" then
        -- QuestieDB objectives format: { creatureObjectives, objectObjectives, itemObjectives, ... }
        local idx = 0
        for groupIndex, group in ipairs(rawObjectives) do
            if type(group) == "table" then
                for _, entry in ipairs(group) do
                    idx = idx + 1
                    local entityID = type(entry) == "table" and entry[1] or entry
                    local kind = (groupIndex == 2 and "object") or "npc"
                    local locs = type(entityID) == "number" and self:ResolveEntityLocations({ entityID }, kind) or {}
                    objectives[#objectives + 1] = {
                        index = idx,
                        kind = groupIndex == 2 and "interact" or "kill",
                        locations = locs,
                    }
                end
            end
        end
    end

    local rewardRep = {}
    if type(repReward) == "table" then
        for _, pair in ipairs(repReward) do
            if type(pair) == "table" and type(pair[1]) == "number" then
                rewardRep[#rewardRep + 1] = { factionID = pair[1], amount = pair[2] or 0 }
            end
        end
    end

    local blockedAfter = {}
    if type(nextInChain) == "number" and nextInChain > 0 then
        blockedAfter[#blockedAfter + 1] = nextInChain
    end
    if type(untilCompleted) == "number" and untilCompleted > 0 then
        blockedAfter[#blockedAfter + 1] = untilCompleted
    end

    return {
        questID = qID,
        name = name or ("Quest " .. qID),
        source = "QuestieDB",
        minLevel = reqLevel or 1,
        questLevel = qLevel or reqLevel or 1,
        maxLevel = reqMaxLevel,
        zoneMapID = type(zoneOrSort) == "number" and zoneOrSort > 0 and zoneOrSort or nil,
        isDungeon = isDung or isRaid,
        isElite = (not isDung and not isRaid) and isEliteTag or false,
        isRepeatable = isRepeatable,
        isDirectTurnin = isDirectTurnin,
        prereqAll = type(preGroup) == "table" and preGroup or {},
        prereqAny = type(preSingle) == "table" and preSingle or {},
        parentQuestID = type(parentQuest) == "number" and parentQuest > 0 and parentQuest or nil,
        exclusiveWith = type(exclusiveTo) == "table" and exclusiveTo or {},
        blockedAfter = blockedAfter,
        minRep = type(reqMinRep) == "table" and type(reqMinRep[1]) == "number"
            and { factionID = reqMinRep[1], standing = reqMinRep[2] or 0 } or nil,
        maxRep = type(reqMaxRep) == "table" and type(reqMaxRep[1]) == "number"
            and { factionID = reqMaxRep[1], standing = reqMaxRep[2] or 0 } or nil,
        reqSkill = type(reqSkill) == "table" and type(reqSkill[1]) == "number"
            and { skillID = reqSkill[1], rank = reqSkill[2] or 1 } or nil,
        reqRaceMask = type(reqRaces) == "number" and reqRaces > 0 and reqRaces or nil,
        reqClassMask = type(reqClasses) == "number" and reqClasses > 0 and reqClasses or nil,
        rewardXP = 0,
        rewardRep = rewardRep,
        starters = starters,
        finishers = finishers,
        hasMissingFinisher = hasMissingFinisher,
        objectives = objectives,
        requiredSourceItems = (type(requiredSourceItems) == "table" and #requiredSourceItems > 0) and requiredSourceItems or nil,
        sourceItemId = (type(sourceItemId) == "number" and sourceItemId > 0) and sourceItemId or nil,
    }
end

local function ImportQuestieModule(name)
    local ql = _G.QuestieLoader
    if not ql or type(ql.ImportModule) ~= "function" then return nil end
    local ok, mod = pcall(ql.ImportModule, ql, name)
    if ok and type(mod) == "table" then return mod end
    return nil
end

function Provider:IsQuestHiddenByQuestie(questID, rec)
    if type(questID) ~= "number" or questID <= 0 then
        return false, false, nil
    end
    local qc = ImportQuestieModule("QuestieCorrections")
    if not qc or type(qc.hiddenQuests) ~= "table" or next(qc.hiddenQuests) == nil then
        return false, false, nil
    end
    local qEvt = ImportQuestieModule("QuestieEvent")
    if qEvt and type(qEvt.activeQuests) == "table" and qEvt.activeQuests[questID] then
        return true, false, nil
    end
    local hiddenFlag = qc.hiddenQuests[questID]
    if type(qc.runtimeHiddenQuests) == "table" and qc.runtimeHiddenQuests[questID] ~= nil then
        return true, false, nil
    end
    if hiddenFlag == true then
        return true, true, "hidden_by_questie"
    end
    local qbl = ImportQuestieModule("QuestieQuestBlacklist")
    if qbl and type(qbl.AQWarEffortQuests) == "table" and qbl.AQWarEffortQuests[questID] then
        local showAQ = _G.Questie and _G.Questie.db and _G.Questie.db.profile and _G.Questie.db.profile.showAQWarEffortQuests
        if not showAQ then
            return true, true, "aq_war_effort"
        end
    end
    if type(qc.questNPCBlacklist) == "table" and rec and type(rec.starters) == "table" and #rec.starters > 0 then
        local hasStarterNPC = false
        local allBlacklisted = true
        for _, st in ipairs(rec.starters) do
            if st and type(st.npcID) == "number" and st.npcID > 0 then
                hasStarterNPC = true
                if qc.questNPCBlacklist[st.npcID] ~= true then
                    allBlacklisted = false
                    break
                end
            else
                allBlacklisted = false
                break
            end
        end
        if hasStarterNPC and allBlacklisted then
            return true, true, "npc_blacklisted"
        end
    end
    return true, false, nil
end

function Provider:CollectQuests(snapshot, options)
    local lib = self:AcquireLibrary()
    local qdb = lib and lib.Quest
    if not qdb then return {} end

    local ids
    if options and type(options.questIDs) == "table" then
        ids = options.questIDs
    elseif type(qdb.GetAllIds) == "function" then
        local ok, all = pcall(qdb.GetAllIds)
        if ok and type(all) == "table" then ids = all end
    end
    if not ids then return {} end

    local limit = (options and options.maxQuests) or #ids
    local records = {}
    for i = 1, math.min(#ids, limit) do
        local qID = ids[i]
        if type(qID) == "number" and qID > 0 then
            local rec = self:BuildRecord(qID)
            if rec then records[qID] = rec end
        end
    end
    return records
end

CR.Providers.Registry:Register(Provider)
