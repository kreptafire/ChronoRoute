-- Live in-dungeon progress tracker: boss kill state (CLEU/ENCOUNTER_END/BOSS_KILL/saved lockouts),
-- Encounter Journal fallback for Retail, wing filtering, and corpse-run persistence.
local _, CR = ...
CR = CR or _G.ChronoRoute

local DungeonProgress = {}
CR.Automation = CR.Automation or {}
CR.Automation.DungeonProgress = DungeonProgress

local CORPSE_RUN_TTL_SEC = 1800
local ejBossCache = {}

local function IsSecret(v)
    return type(_G.issecretvalue) == "function" and _G.issecretvalue(v) == true
end

local function NormalizeBossName(s)
    if IsSecret(s) or type(s) ~= "string" or s == "" then return "" end
    local norm = s:lower()
    norm = norm:gsub("%s*<[^>]+>%s*$", "")
    norm = norm:gsub("'", ""):gsub("[%p]", " ")
    norm = norm:gsub("^%s*the%s+", "")
    norm = norm:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return norm
end
DungeonProgress.NormalizeBossName = NormalizeBossName

local function ParseCreatureNpcID(guid)
    if IsSecret(guid) or type(guid) ~= "string" or guid == "" then return nil end
    local prefix = guid:match("^([^%-]+)%-")
    if prefix ~= "Creature" and prefix ~= "Vehicle" then
        return nil
    end
    if type(_G.strsplit) == "function" then
        local ok, _, _, _, _, _, npcStr = pcall(_G.strsplit, "-", guid)
        if ok and npcStr then
            local id = tonumber(npcStr)
            if id and id > 0 then return id end
        end
    end
    local npcStr = guid:match("^[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-[^%-]+%-(%d+)%-")
    local id = npcStr and tonumber(npcStr) or nil
    if id and id > 0 then return id end
    return nil
end
DungeonProgress.ParseCreatureNpcID = ParseCreatureNpcID

local function GetNowSec()
    if type(_G.time) == "function" then
        local ok, t = pcall(_G.time)
        if ok and type(t) == "number" then return t end
    end
    return 0
end

local function MakeInstanceKey(instanceID, instanceName)
    if type(instanceID) == "number" and instanceID > 0 then
        return tostring(instanceID)
    end
    local norm = NormalizeBossName(instanceName or "")
    return (norm ~= "") and norm or nil
end

function DungeonProgress:GetState()
    local charDb = CR.Config and CR.Config.charDb
    if charDb then
        if type(charDb.dungeonBossKills) ~= "table" then
            if type(self._memState) == "table" then
                charDb.dungeonBossKills = self._memState
            else
                return nil
            end
        end
        return charDb.dungeonBossKills
    end
    return self._memState
end

function DungeonProgress:SetState(state)
    local charDb = CR.Config and CR.Config.charDb
    if charDb then
        charDb.dungeonBossKills = state
    end
    self._memState = state
    return state
end

local function GetLiveInstanceContext(snapshot)
    local inDungeon = nil
    if type(snapshot) == "table" and type(snapshot.inDungeonInstance) == "boolean" then
        inDungeon = snapshot.inDungeonInstance
    elseif type(_G.IsInInstance) == "function" then
        local ok, inInst, instType = pcall(_G.IsInInstance)
        inDungeon = (ok and inInst == true and (instType == "party" or instType == "raid")) == true
    else
        inDungeon = false
    end
    if not inDungeon then
        return false, nil, nil, nil, nil
    end

    local instName = (type(snapshot) == "table" and type(snapshot.instanceName) == "string" and snapshot.instanceName ~= "")
        and snapshot.instanceName or nil
    local instID = (type(snapshot) == "table" and type(snapshot.instanceID) == "number" and snapshot.instanceID > 0)
        and snapshot.instanceID or nil

    if (not instName or not instID) and type(_G.GetInstanceInfo) == "function" then
        local ok, n, _, _, _, _, _, _, id = pcall(_G.GetInstanceInfo)
        if ok then
            if not instName and type(n) == "string" and n ~= "" then instName = n end
            if not instID and type(id) == "number" and id > 0 then instID = id end
        end
    end
    if not instName and type(_G.GetRealZoneText) == "function" then
        local ok, zn = pcall(_G.GetRealZoneText)
        if ok and type(zn) == "string" and zn ~= "" then instName = zn end
    end
    if not instName and type(_G.GetZoneText) == "function" then
        local ok, zn = pcall(_G.GetZoneText)
        if ok and type(zn) == "string" and zn ~= "" then instName = zn end
    end

    local uiMapID = nil
    if type(snapshot) == "table" and type(snapshot.position) == "table" and type(snapshot.position.uiMapID) == "number" then
        uiMapID = snapshot.position.uiMapID
    end
    if not uiMapID and _G.C_Map and type(_G.C_Map.GetBestMapForUnit) == "function" then
        local ok, m = pcall(_G.C_Map.GetBestMapForUnit, "player")
        if ok and type(m) == "number" and m > 0 then uiMapID = m end
    end

    local flavor = (type(snapshot) == "table" and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile())
        or "forever"

    return true, instID, instName, uiMapID, flavor
end

local function QueryEncounterJournalBosses(instanceID, uiMapID)
    if _G.EncounterJournal and _G.EncounterJournal.IsShown and _G.EncounterJournal:IsShown() then
        return nil
    end
    if type(_G.EJ_SelectInstance) ~= "function" or type(_G.EJ_GetEncounterInfoByIndex) ~= "function" then
        return nil
    end
    local ejInstID = nil
    if _G.C_EncounterJournal and type(_G.C_EncounterJournal.GetInstanceForGameMap) == "function" and type(instanceID) == "number" then
        local ok, id = pcall(_G.C_EncounterJournal.GetInstanceForGameMap, instanceID)
        if ok and type(id) == "number" and id > 0 then ejInstID = id end
    end
    if not ejInstID and type(_G.EJ_GetInstanceForMap) == "function" and type(uiMapID) == "number" then
        local ok, id = pcall(_G.EJ_GetInstanceForMap, uiMapID)
        if ok and type(id) == "number" and id > 0 then ejInstID = id end
    end
    if not ejInstID then
        return nil
    end
    if ejBossCache[ejInstID] then
        return ejBossCache[ejInstID]
    end
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then
        return nil
    end
    local okSel = pcall(_G.EJ_SelectInstance, ejInstID)
    if not okSel then
        return nil
    end
    local out = {}
    for i = 1, 60 do
        local okE, name, _, journalEncID, _, _, _, dungeonEncID = pcall(_G.EJ_GetEncounterInfoByIndex, i, ejInstID)
        if not okE or not name or IsSecret(name) then break end
        out[#out + 1] = {
            key = "ej:" .. tostring(dungeonEncID or journalEncID or i),
            name = name,
            encID = (type(dungeonEncID) == "number" and dungeonEncID > 0) and dungeonEncID or nil,
        }
    end
    if #out == 0 then return nil end
    ejBossCache[ejInstID] = out
    return out
end

local function QueryStaticBosses(instanceID, instanceName, uiMapID)
    local db = CR.DungeonBossesForever
    if type(db) ~= "table" then return nil end
    local entry = (type(instanceID) == "number" and db[instanceID]) or nil
    if not entry and type(instanceName) == "string" and instanceName ~= "" and type(db.byName) == "table" then
        local norm = NormalizeBossName(instanceName)
        local matchedID = db.byName[norm]
        if matchedID then
            entry = db[matchedID]
        end
    end
    if not entry or type(entry.bosses) ~= "table" or #entry.bosses == 0 then
        return nil
    end

    local hasWingMatch = false
    if type(uiMapID) == "number" and uiMapID > 0 then
        for _, b in ipairs(entry.bosses) do
            if type(b.mapIDs) == "table" then
                for _, mid in ipairs(b.mapIDs) do
                    if mid == uiMapID then
                        hasWingMatch = true
                        break
                    end
                end
            end
            if hasWingMatch then break end
        end
    end

    local out = {}
    for _, b in ipairs(entry.bosses) do
        local include = true
        if hasWingMatch and type(b.mapIDs) == "table" then
            include = false
            for _, mid in ipairs(b.mapIDs) do
                if mid == uiMapID then
                    include = true
                    break
                end
            end
        end
        if include then
            out[#out + 1] = b
        end
    end
    return out
end

function DungeonProgress:GetBossListForInstance(instanceID, instanceName, uiMapID, flavor)
    if flavor == "retail" then
        return QueryEncounterJournalBosses(instanceID, uiMapID)
            or QueryStaticBosses(instanceID, instanceName, uiMapID)
            or {}
    end
    return QueryStaticBosses(instanceID, instanceName, uiMapID)
        or QueryEncounterJournalBosses(instanceID, uiMapID)
        or {}
end

local function DoesBossMatch(boss, encounterID, npcID, normName)
    if type(encounterID) == "number" and encounterID > 0 and boss.encID == encounterID then
        return true, "enc"
    end
    if type(npcID) == "number" and npcID > 0 and type(boss.npcIDs) == "table" then
        for _, id in ipairs(boss.npcIDs) do
            if id == npcID then
                return true, "npc"
            end
        end
    end
    if normName and normName ~= "" then
        if NormalizeBossName(boss.name) == normName then
            return true, "name"
        end
        if type(boss.aliases) == "table" then
            for _, alias in ipairs(boss.aliases) do
                if NormalizeBossName(alias) == normName then
                    return true, "name"
                end
            end
        end
    end
    return false, nil
end

function DungeonProgress:EnsureStateForInstance(instanceID, instanceName, allowCreate)
    local curKey = MakeInstanceKey(instanceID, instanceName)
    if not curKey then return nil end
    local state = self:GetState()
    if state and state.instanceKey == curKey then
        return state
    end
    if not allowCreate then return nil end
    local newState = {
        instanceKey = curKey,
        instanceID = instanceID,
        instanceName = instanceName,
        enteredAt = GetNowSec(),
        leftAt = nil,
        killed = {},
        partialKills = {},
    }
    return self:SetState(newState)
end

function DungeonProgress:RecordBossKill(opts)
    if type(opts) ~= "table" then return false end
    local snap = CR.lastSnapshot
    local instID = opts.instanceID
    local instName = opts.instanceName
    local uiMapID = opts.uiMapID
    local flavor = opts.flavor
    if not instID and not instName then
        local inD, lID, lName, lMap, lFlavor = GetLiveInstanceContext(snap)
        if not inD then return false end
        instID, instName = lID, lName
        uiMapID = uiMapID or lMap
        flavor = flavor or lFlavor
    else
        if not uiMapID and type(snap) == "table" and type(snap.position) == "table" then
            uiMapID = snap.position.uiMapID
        end
        flavor = flavor or (type(snap) == "table" and snap.flavor)
            or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile())
            or "forever"
    end

    local bosses = self:GetBossListForInstance(instID, instName, uiMapID, flavor)
    if #bosses == 0 then return false end

    local state = self:EnsureStateForInstance(instID, instName, true)
    if not state then return false end
    state.killed = state.killed or {}
    state.partialKills = state.partialKills or {}

    local encID = opts.encounterID
    local npcID = opts.npcID
    local normName = NormalizeBossName(opts.encounterName or opts.destName or "")

    local changed = false
    for _, boss in ipairs(bosses) do
        local matched, matchKind = DoesBossMatch(boss, encID, npcID, normName)
        if matched and not state.killed[boss.key] then
            if boss.requireAll == true and matchKind == "npc" and type(npcID) == "number" and type(boss.npcIDs) == "table" and #boss.npcIDs > 1 then
                local pk = state.partialKills[boss.key] or {}
                pk[npcID] = true
                state.partialKills[boss.key] = pk
                local allDead = true
                for _, reqID in ipairs(boss.npcIDs) do
                    if not pk[reqID] then
                        allDead = false
                        break
                    end
                end
                if allDead then
                    state.killed[boss.key] = true
                    changed = true
                end
            else
                state.killed[boss.key] = true
                changed = true
            end
        end
    end
    return changed
end

function DungeonProgress:OnCombatLogEvent()
    if type(_G.CombatLogGetCurrentEventInfo) ~= "function" then return false end
    local ok, _, subEvent, _, _, _, _, _, destGUID, destName = pcall(_G.CombatLogGetCurrentEventInfo)
    if not ok then return false end
    if subEvent ~= "UNIT_DIED" and subEvent ~= "PARTY_KILL" then
        return false
    end
    local npcID = ParseCreatureNpcID(destGUID)
    if not npcID and (type(destName) ~= "string" or destName == "") then
        return false
    end
    return self:RecordBossKill({
        npcID = npcID,
        destName = destName,
    })
end

function DungeonProgress:SyncSavedInstanceKills(instanceID, instanceName, uiMapID, flavor)
    if type(_G.GetNumSavedInstances) ~= "function"
        or type(_G.GetSavedInstanceInfo) ~= "function"
        or type(_G.GetSavedInstanceEncounterInfo) ~= "function"
    then
        return false
    end
    if type(instanceName) ~= "string" or instanceName == "" then
        return false
    end
    local normInst = NormalizeBossName(instanceName)
    if normInst == "" then return false end

    local okN, numSaved = pcall(_G.GetNumSavedInstances)
    if not okN or type(numSaved) ~= "number" or numSaved <= 0 then
        return false
    end

    local anyChanged = false
    for i = 1, numSaved do
        local okI, savedName, _, reset, _, locked, _, _, _, _, _, numEncounters = pcall(_G.GetSavedInstanceInfo, i)
        if okI and type(savedName) == "string" and (locked == true or (type(reset) == "number" and reset > 0)) then
            if NormalizeBossName(savedName) == normInst and type(numEncounters) == "number" and numEncounters > 0 then
                for j = 1, numEncounters do
                    local okE, bossName, _, isKilled = pcall(_G.GetSavedInstanceEncounterInfo, i, j)
                    if okE and isKilled == true and type(bossName) == "string" and bossName ~= "" then
                        if self:RecordBossKill({
                            encounterName = bossName,
                            instanceID = instanceID,
                            instanceName = instanceName,
                            uiMapID = uiMapID,
                            flavor = flavor,
                            silent = true,
                        }) then
                            anyChanged = true
                        end
                    end
                end
            end
        end
    end
    return anyChanged
end

function DungeonProgress:OnInstanceStateChanged(curInDungeon, curInstID, curInstName, prevInDungeon, prevInstName)
    local now = GetNowSec()
    local state = self:GetState()
    if curInDungeon == true then
        local curKey = MakeInstanceKey(curInstID, curInstName)
        if state and curKey and state.instanceKey == curKey
            and (not state.leftAt or now == 0 or (now - state.leftAt) <= CORPSE_RUN_TTL_SEC)
        then
            state.leftAt = nil
            if curInstID then state.instanceID = curInstID end
            if curInstName then state.instanceName = curInstName end
        elseif curKey then
            self:SetState({
                instanceKey = curKey,
                instanceID = curInstID,
                instanceName = curInstName,
                enteredAt = now,
                leftAt = nil,
                killed = {},
                partialKills = {},
            })
        end
        self:SyncSavedInstanceKills(curInstID, curInstName)
    elseif prevInDungeon == true and state then
        state.leftAt = now
    end
end

function DungeonProgress:ResetInstanceKills(resetName)
    local state = self:GetState()
    if not state then return false end
    if type(resetName) == "string" and resetName ~= "" then
        local nr = NormalizeBossName(resetName)
        local ns = NormalizeBossName(state.instanceName or "")
        if nr ~= "" and ns ~= "" and nr ~= ns then
            return false
        end
    end
    self:SetState(nil)
    return true
end

function DungeonProgress:GetInDungeonState(snapshot, graph)
    local inDungeon, instanceID, instanceName, uiMapID, flavor = GetLiveInstanceContext(snapshot)
    if not inDungeon then return nil end

    local dp = CR.Solver and CR.Solver.DungeonPrep
    local dungeonID = (dp and dp.FindDungeonForInstance)
        and dp:FindDungeonForInstance(instanceID, instanceName, snapshot, graph)
        or nil
    local summary = (dp and dp.GetInDungeonQuestSummary)
        and dp:GetInDungeonQuestSummary(dungeonID, instanceName, snapshot, graph)
        or nil

    local rawBosses = self:GetBossListForInstance(instanceID, instanceName, uiMapID, flavor)
    local curKey = MakeInstanceKey(instanceID, instanceName)
    local state = self:GetState()
    local killedMap = (state and curKey and state.instanceKey == curKey and state.killed) or nil

    local bosses = {}
    local bossesDead = 0
    for _, b in ipairs(rawBosses) do
        local isDead = (killedMap and killedMap[b.key] == true) or false
        if isDead then bossesDead = bossesDead + 1 end
        bosses[#bosses + 1] = {
            key = b.key,
            name = b.name,
            dead = isDead,
        }
    end

    local resolvedID = (summary and summary.dungeonID) or nil
    local displayName = (summary and summary.name) or instanceName or "Dungeon"
    return {
        inDungeon = true,
        instanceID = instanceID,
        instanceName = instanceName,
        dungeonID = resolvedID,
        name = displayName,
        minLevel = summary and summary.minLevel,
        maxLevel = summary and summary.maxLevel,
        questsDone = (summary and summary.questsDone) or 0,
        questsTotal = (summary and summary.questsTotal) or 0,
        bosses = bosses,
        bossesDead = bossesDead,
        bossesTotal = #bosses,
        rec = {
            id = resolvedID,
            name = displayName,
            minLevel = summary and summary.minLevel,
            maxLevel = summary and summary.maxLevel,
            fallbackInstance = (resolvedID == nil),
            instanceName = instanceName,
            fallbackItems = summary and summary.fallbackItems,
        },
    }
end
