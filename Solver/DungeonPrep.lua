-- Dungeon Prep Mode: collects all missing eligible quests (plus outside prerequisites) before entering a dungeon.
local _, CR = ...
CR = CR or _G.ChronoRoute

local DungeonPrep = {}
CR.Solver.DungeonPrep = DungeonPrep

-- Exclude pure PvP battlegrounds and non-dungeon transit zones from default listings unless requested
local NON_DUNGEON_IDS = {
    [2257] = true, -- Deeprun Tram
    [2597] = true, -- Alterac Valley
    [3277] = true, -- Warsong Gulch
    [3358] = true, -- Arathi Basin
}

local IsCompleted = CR.IsQuestCompleted

local function IsQuestEligibleBasic(rawOrRec, snapshot)
    if not rawOrRec or not snapshot then return true end
    local minLvl = rawOrRec.ml or rawOrRec.minLevel or 1
    if (snapshot.level or 1) < minLvl then return false end
    local maxLvl = rawOrRec.xl or rawOrRec.maxLevel
    if maxLvl and (snapshot.level or 1) > maxLvl then return false end
    local reqFaction = rawOrRec.fc or rawOrRec.reqFaction
    if reqFaction and snapshot.faction and reqFaction ~= snapshot.faction then return false end
    local qdb = CR.Providers and CR.Providers.QuestieDB
    local rm = rawOrRec.rm or rawOrRec.reqRaceMask
    if rm and qdb then
        local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
        if playerRace and not qdb.MasksOverlap(rm, playerRace) then
            return false
        end
    end
    local cm = rawOrRec.cm or rawOrRec.reqClassMask
    if cm and qdb then
        local playerClass = qdb:GetClassMask(snapshot.classFile)
        if playerClass and not qdb.MasksOverlap(cm, playerClass) then
            return false
        end
    end
    return true
end

local function IsHardLockedPickupReason(reason)
    if type(reason) ~= "string" or reason == "" then return false end
    if reason:sub(1, 11) == "prereq_all:" or reason == "prereq_any" or reason == "parent_quest" or reason:sub(1, 8) == "min_rep:" then
        return false
    end
    return true
end

local function IsUnpickableForPrep(qID, rawOrRec, snapshot, collapsed, options)
    if not rawOrRec then return true, "missing_record" end

    if collapsed and collapsed.nodeStates then
        local st = collapsed.nodeStates["pickup:" .. tostring(qID)]
        if st and st.status == "locked" and IsHardLockedPickupReason(st.reason) then
            return true, st.reason
        end
    end

    local si = rawOrRec.starterItemID or rawOrRec.si
    if type(si) == "number" and si > 0 then
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local have = (lc and lc.GetBagItemCount and lc:GetBagItemCount(si, snapshot)) or 0
        if have < 1 then
            return true, "missing_starter_item:" .. tostring(si)
        end
    end

    local starters = rawOrRec.starters or rawOrRec.st
    if (not si or si <= 0) and (type(starters) ~= "table" or #starters == 0) then
        return true, "no_starter_location"
    end

    if (rawOrRec.isSeasonalEvent or rawOrRec.ev) and not (options and options.allowSeasonalEvents) then
        return true, "seasonal_event"
    end

    if not (options and options.allowHiddenQuests) then
        local qdb = CR.Providers and CR.Providers.QuestieDB
        if qdb and qdb.IsQuestHiddenByQuestie then
            local hasLive, isHidden, reason = qdb:IsQuestHiddenByQuestie(qID, rawOrRec)
            if hasLive then
                if isHidden then
                    return true, reason or "hidden_quest"
                end
            elseif rawOrRec.isHidden or rawOrRec.hd then
                return true, "hidden_quest"
            end
        elseif rawOrRec.isHidden or rawOrRec.hd then
            return true, "hidden_quest"
        end
    end

    if (rawOrRec.isRepeatable or rawOrRec.rp) and not (options and options.allowRepeatable) then
        return true, "repeatable_skipped"
    end

    return false, nil
end

function DungeonPrep:GetCatalog(snapshot)
    local pg = CR.Providers and CR.Providers.PrebuiltGraph
    local flavor = (snapshot and snapshot.flavor) or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    if pg and pg.GetDungeonCatalog then
        return pg:GetDungeonCatalog(flavor)
    end
    return {}
end

local function GetSkippedSets(snapshot, collapsed, options)
    options = options or {}
    local skippedQuests, skippedNodes = {}, {}
    if type(options.skippedQuests) == "table" then
        for qID, v in pairs(options.skippedQuests) do
            if v then skippedQuests[qID] = true end
        end
    end
    if type(options.skippedNodes) == "table" then
        for nID, v in pairs(options.skippedNodes) do
            if v then skippedNodes[nID] = true end
        end
    end
    if collapsed then
        for qID, reason in pairs(collapsed.prunedReasons or {}) do
            if reason == "user_skipped" then skippedQuests[qID] = true end
        end
        for nID, st in pairs(collapsed.nodeStates or {}) do
            if st and st.status == "skipped" then skippedNodes[nID] = true end
        end
    elseif not options.skippedQuests and not options.skippedNodes and CR.Config and CR.Config.GetSkippedLookup then
        local sq, sn = CR.Config:GetSkippedLookup(snapshot and snapshot.activeQuests)
        for qID, v in pairs(sq or {}) do if v then skippedQuests[qID] = true end end
        for nID, v in pairs(sn or {}) do if v then skippedNodes[nID] = true end end
    end
    return skippedQuests, skippedNodes
end

local function IsQuestOrPrereqSkipped(qID, graph, snapshot, skippedQuests, skippedNodes, visited)
    if type(qID) ~= "number" or qID <= 0 or IsCompleted(qID, snapshot) then return false end
    visited = visited or {}
    if visited[qID] then return false end
    visited[qID] = true

    local active = snapshot and snapshot.activeQuests and snapshot.activeQuests[qID]
    if not active and (skippedQuests[qID] or skippedNodes["pickup:" .. tostring(qID)]) then
        return true
    end
    if skippedNodes["turnin:" .. tostring(qID)] then
        return true
    end

    local rec = graph and graph.quests and graph.quests[qID]
    if rec and not rec.isDungeon then
        local liveObjs = active and active.objectives
        for idx, o in ipairs(rec.objectives or {}) do
            local objIdx = o.index or idx
            local liveDone = liveObjs and liveObjs[objIdx] and liveObjs[objIdx].finished == true
            if not liveDone and skippedNodes["obj:" .. tostring(qID) .. ":" .. tostring(objIdx)] then
                return true
            end
        end
    end

    if rec then
        for _, preID in ipairs(rec.prereqAll or {}) do
            if not IsCompleted(preID, snapshot) and IsQuestOrPrereqSkipped(preID, graph, snapshot, skippedQuests, skippedNodes, visited) then
                return true
            end
        end
        if rec.parentQuestID and not IsCompleted(rec.parentQuestID, snapshot)
            and IsQuestOrPrereqSkipped(rec.parentQuestID, graph, snapshot, skippedQuests, skippedNodes, visited)
        then
            return true
        end
        local anyList = rec.prereqAny or {}
        if #anyList > 0 then
            local anyViable = false
            for _, preID in ipairs(anyList) do
                if IsCompleted(preID, snapshot)
                    or (snapshot and snapshot.activeQuests and snapshot.activeQuests[preID])
                    or not IsQuestOrPrereqSkipped(preID, graph, snapshot, skippedQuests, skippedNodes, visited)
                then
                    anyViable = true
                    break
                end
            end
            if not anyViable then
                return true
            end
        end
    end
    return false
end

function DungeonPrep:ListDungeons(snapshot, graph, options)
    snapshot = snapshot or {}
    options = options or {}
    local includeAll = options.includeAll == true
    local playerLevel = snapshot.level or 1
    local activeQuests = snapshot.activeQuests or {}
    local skippedQuests, skippedNodes = GetSkippedSets(snapshot, options.collapsed, options)
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pbg and pbg:GetDataset(snapshot.flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever")
    local catalog = (ds and ds.dungeons) or {}
    local rawQuests = (ds and ds.quests) or {}

    local out = {}
    for did, meta in pairs(catalog) do
        if not NON_DUNGEON_IDS[did] then
            local ml = meta.ml or 1
            local xl = meta.xl or 60
            local totalEligible, missingCount, activeCount, completedCount, skippedCount = 0, 0, 0, 0, 0
            for _, qID in ipairs(meta.q or {}) do
                local qObj = (graph and graph.quests and graph.quests[qID]) or rawQuests[qID]
                if qObj and IsQuestEligibleBasic(qObj, snapshot) then
                    if IsCompleted(qID, snapshot) then
                        totalEligible = totalEligible + 1
                        completedCount = completedCount + 1
                    elseif activeQuests[qID] then
                        totalEligible = totalEligible + 1
                        activeCount = activeCount + 1
                    elseif not IsUnpickableForPrep(qID, qObj, snapshot, options.collapsed, options) then
                        totalEligible = totalEligible + 1
                        if skippedQuests[qID] or skippedNodes["pickup:" .. tostring(qID)] then
                            skippedCount = skippedCount + 1
                        else
                            missingCount = missingCount + 1
                        end
                    end
                end
            end

            local relevant = playerLevel >= (ml - 4) and playerLevel <= (xl + 5)
            if includeAll or (relevant and totalEligible > 0) then
                local ent = meta.ent and {
                    uiMapID = meta.ent.m,
                    instanceID = 1,
                    x = meta.ent.x,
                    y = meta.ent.y,
                    coordSpace = "map",
                } or nil
                out[#out + 1] = {
                    id = did,
                    name = meta.n or ("Dungeon " .. did),
                    minLevel = ml,
                    maxLevel = xl,
                    zoneMapID = meta.z,
                    entrance = ent,
                    relevant = relevant,
                    totalEligible = totalEligible,
                    missingCount = missingCount,
                    activeCount = activeCount,
                    completedCount = completedCount,
                    skippedCount = skippedCount,
                }
            end
        end
    end

    table.sort(out, function(a, b)
        if a.relevant ~= b.relevant then return a.relevant end
        if a.minLevel ~= b.minLevel then return a.minLevel < b.minLevel end
        return a.name < b.name
    end)
    return out
end

local function ResolveQuestZoneName(recOrLoc, snapshot)
    local mID = nil
    if type(recOrLoc) == "table" then
        mID = recOrLoc.m or recOrLoc.uiMapID or recOrLoc.z or recOrLoc.zoneMapID
        if not mID then
            local sts = recOrLoc.starters or recOrLoc.st
            if type(sts) == "table" and sts[1] then
                mID = sts[1].m or sts[1].uiMapID
            end
        end
    elseif type(recOrLoc) == "number" then
        mID = recOrLoc
    end
    if type(mID) ~= "number" or mID <= 0 then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.ZONE_NAMES) == "table" and net.ZONE_NAMES[mID] then
        return net.ZONE_NAMES[mID]
    end
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(_G.C_Map.GetMapInfo, mID)
        if ok and info and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    return nil
end

function DungeonPrep:GetDungeonBreakdown(dungeonID, snapshot, graph, options)
    if not dungeonID then return nil end
    snapshot = snapshot or CR.lastSnapshot or {}
    options = options or {}
    local activeQuests = snapshot.activeQuests or {}
    local skippedQuests, skippedNodes = GetSkippedSets(snapshot, options.collapsed, options)
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pbg and pbg:GetDataset(snapshot.flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever")
    local dMeta = ds and ds.dungeons and ds.dungeons[dungeonID]
    if not dMeta then return nil end
    local rawQuests = (ds and ds.quests) or {}

    local items = {}
    local activeCount, missingCount, completedCount, skippedCount = 0, 0, 0, 0
    for _, qID in ipairs(dMeta.q or {}) do
        local qObj = (graph and graph.quests and graph.quests[qID]) or rawQuests[qID]
        if qObj and IsQuestEligibleBasic(qObj, snapshot) then
            local qName = qObj.name or qObj.n or ("Quest " .. tostring(qID))
            local qLvl = qObj.questLevel or qObj.ql or qObj.minLevel or qObj.ml or (dMeta.ml or 1)
            local zName = ResolveQuestZoneName(qObj, snapshot)
            if IsCompleted(qID, snapshot) then
                completedCount = completedCount + 1
                items[#items + 1] = {
                    questID = qID,
                    name = qName,
                    level = qLvl,
                    status = "completed",
                    statusText = "Completed",
                    zoneName = zName,
                    isComplete = true,
                }
            elseif activeQuests[qID] then
                activeCount = activeCount + 1
                local aq = activeQuests[qID]
                local stText = "In quest log"
                if aq.isComplete then
                    stText = "Ready to turn in"
                elseif type(aq.objectives) == "table" and #aq.objectives > 0 then
                    local doneCnt = 0
                    for _, ob in ipairs(aq.objectives) do
                        if ob and ob.finished then doneCnt = doneCnt + 1 end
                    end
                    stText = string.format("%d/%d objectives", doneCnt, #aq.objectives)
                end
                items[#items + 1] = {
                    questID = qID,
                    name = qName,
                    level = qLvl,
                    status = "active",
                    statusText = stText,
                    zoneName = zName,
                    isComplete = aq.isComplete == true,
                }
            elseif not IsUnpickableForPrep(qID, qObj, snapshot, options.collapsed, options) then
                if IsQuestOrPrereqSkipped(qID, graph, snapshot, skippedQuests, skippedNodes) then
                    skippedCount = skippedCount + 1
                    items[#items + 1] = {
                        questID = qID,
                        name = qName,
                        level = qLvl,
                        status = "skipped",
                        statusText = zName and ("Skipped (" .. zName .. ")") or "Skipped",
                        zoneName = zName,
                    }
                else
                    missingCount = missingCount + 1
                    local stText = zName and ("Pick up in " .. zName) or "Available to pick up"
                    local hasPrereq = (type(qObj.prereqAll or qObj.pr) == "table" and #(qObj.prereqAll or qObj.pr) > 0)
                        or (qObj.parentQuestID or qObj.pq) ~= nil
                    if hasPrereq then
                        stText = stText .. " (chain)"
                    end
                    items[#items + 1] = {
                        questID = qID,
                        name = qName,
                        level = qLvl,
                        status = "missing",
                        statusText = stText,
                        zoneName = zName,
                    }
                end
            end
        end
    end

    local statusRank = { active = 1, missing = 2, skipped = 3, completed = 4 }
    table.sort(items, function(a, b)
        local ra, rb = statusRank[a.status] or 9, statusRank[b.status] or 9
        if ra ~= rb then return ra < rb end
        if a.level ~= b.level then return a.level < b.level end
        return a.questID < b.questID
    end)

    return {
        id = dungeonID,
        name = dMeta.n or ("Dungeon " .. tostring(dungeonID)),
        minLevel = dMeta.ml or 1,
        maxLevel = dMeta.xl or 60,
        zoneMapID = dMeta.z,
        zoneName = ResolveQuestZoneName(dMeta, snapshot),
        activeCount = activeCount,
        missingCount = missingCount,
        completedCount = completedCount,
        skippedCount = skippedCount,
        totalEligible = activeCount + missingCount + completedCount + skippedCount,
        items = items,
    }
end

local DUNGEON_NAME_ALIASES = {
    ["sunken temple"] = "temple of atalhakkar",
    ["temple of atalhakkar"] = "sunken temple",
}

local function NormalizeDungeonName(s)
    if type(s) ~= "string" or s == "" then return "" end
    local norm = s:lower()
    norm = norm:gsub("'", ""):gsub("[%p]", " ")
    norm = norm:gsub("^%s*the%s+", "")
    norm = norm:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return norm
end

local function DungeonNamesMatch(a, b)
    local na = NormalizeDungeonName(a)
    local nb = NormalizeDungeonName(b)
    if na == "" or nb == "" then return false end
    if na == nb or DUNGEON_NAME_ALIASES[na] == nb then
        return true
    end
    local shorter = (#na <= #nb) and na or nb
    if #shorter >= 5 and (na:find(nb, 1, true) ~= nil or nb:find(na, 1, true) ~= nil) then
        return true
    end
    local alt = DUNGEON_NAME_ALIASES[na]
    if alt and #alt >= 5 and (alt:find(nb, 1, true) ~= nil or nb:find(alt, 1, true) ~= nil) then
        return true
    end
    return false
end

function DungeonPrep:DoesInstanceMatchDungeon(instanceName, dungeonID, snapshot)
    if type(instanceName) ~= "string" or instanceName == "" or not dungeonID then
        return false
    end
    local catalog = self:GetCatalog(snapshot)
    local dMeta = catalog and catalog[dungeonID] or nil
    if not dMeta or not dMeta.n then
        return false
    end
    return DungeonNamesMatch(instanceName, dMeta.n)
end

--- Builds pickup-only nodes for missing dungeon quests plus full pickup->obj->turnin chains for outside prereqs,
--- ending with a synthetic "Enter <Dungeon>" entrance node (or switches to outdoor turn-in tour after exiting).
function DungeonPrep:BuildPlanSpec(graph, collapsed, dungeonID, snapshot, options)
    snapshot = snapshot or {}
    local cap = snapshot.questLogCap or 25
    local count = snapshot.questLogCount or 0
    local freeSlots = snapshot.freeLogSlots ~= nil and snapshot.freeLogSlots or math.max(0, cap - count)
    if not dungeonID then
        return {
            dungeonID = nil,
            dungeonName = nil,
            noDungeonSelected = true,
            dungeonCompleted = false,
            postDungeonTurnin = false,
            completedDungeonTurnins = {},
            completedDungeonTurninSet = {},
            missingDungeonQuests = {},
            skippedDungeonCount = 0,
            turnedInDungeonCount = 0,
            dungeonPickupOnlySet = {},
            outsidePrereqSet = {},
            closure = {},
            entranceNode = nil,
            freeSlots = freeSlots,
            logWarning = nil,
        }
    end
    local activeQuests = snapshot.activeQuests or {}
    local eligible = (collapsed and collapsed.eligibleQuests) or (graph and graph.quests) or {}
    local skippedQuests, skippedNodes = GetSkippedSets(snapshot, collapsed, options)
    local catalog = self:GetCatalog(snapshot)
    local dMeta = dungeonID and catalog[dungeonID] or nil
    local graphQuests = (graph and graph.quests) or {}
    local graphNodes = (graph and graph.nodes) or {}

    local function isOutdoorTurninReady(qID, aq)
        if not aq or aq.isComplete ~= true then return false end
        local tNode = graphNodes["turnin:" .. tostring(qID)]
        local rec = graphQuests[qID] or eligible[qID]
        if tNode then
            if tNode.isInteriorFinisher or tNode.isMissingFinisher then return false end
            if rec and (rec.hasInteriorFinisher or rec.hasMissingFinisher) then return false end
            return #(tNode.locations or {}) > 0
        elseif rec then
            if rec.hasInteriorFinisher or rec.hasMissingFinisher then return false end
            return #(rec.finishers or {}) > 0
        end
        return false
    end

    local dungeonQuestIDs = {}
    if dMeta and type(dMeta.q) == "table" then
        for _, qID in ipairs(dMeta.q) do
            dungeonQuestIDs[qID] = true
        end
    end
    if dMeta and dMeta.n and catalog then
        for altID, altMeta in pairs(catalog) do
            if altID ~= dungeonID and altMeta and altMeta.n and DungeonNamesMatch(altMeta.n, dMeta.n) then
                for _, qID in ipairs(altMeta.q or {}) do
                    dungeonQuestIDs[qID] = true
                end
            end
        end
    end

    local completedDungeonTurnins = {}
    local completedDungeonTurninSet = {}
    local incompleteDungeonCount = 0
    local hasAnyCompletedOutdoor = false
    for qID, aq in pairs(activeQuests) do
        if type(qID) == "number" and qID > 0 and type(aq) == "table" then
            local rec = graphQuests[qID] or eligible[qID]
            local belongsToDungeon = dungeonQuestIDs[qID] == true
                or (rec and rec.isDungeon == true and (rec.dungeonID == dungeonID
                    or (not dMeta and (rec.instanceID == dungeonID or rec.zoneMapID == dungeonID))))
                or (dMeta and dMeta.n and aq.header and DungeonNamesMatch(aq.header, dMeta.n))
            local outdoorReady = isOutdoorTurninReady(qID, aq)
            if outdoorReady then
                hasAnyCompletedOutdoor = true
            end
            if belongsToDungeon then
                if aq.isComplete == true and outdoorReady then
                    completedDungeonTurnins[#completedDungeonTurnins + 1] = qID
                    completedDungeonTurninSet[qID] = true
                else
                    -- Incomplete quests OR interior-finisher quests (e.g. 3447) still require entering the dungeon
                    incompleteDungeonCount = incompleteDungeonCount + 1
                end
            end
        end
    end
    table.sort(completedDungeonTurnins)

    local missingDungeonQuests = {}
    local dungeonPickupOnlySet = {}
    local seenCandidate = {}
    local skippedDungeonCount = 0

    local function considerDungeonQuest(qID, rec)
        if not qID or seenCandidate[qID] or not rec then return end
        seenCandidate[qID] = true
        if not IsCompleted(qID, snapshot) and not activeQuests[qID] then
            if IsUnpickableForPrep(qID, rec, snapshot, collapsed, options) then
                return
            end
            if IsQuestOrPrereqSkipped(qID, graph, snapshot, skippedQuests, skippedNodes) then
                skippedDungeonCount = skippedDungeonCount + 1
            else
                missingDungeonQuests[#missingDungeonQuests + 1] = qID
                dungeonPickupOnlySet[qID] = true
            end
        end
    end

    if dMeta and type(dMeta.q) == "table" then
        for _, qID in ipairs(dMeta.q) do
            considerDungeonQuest(qID, eligible[qID])
        end
    end
    for qID, rec in pairs(eligible) do
        if not seenCandidate[qID] and rec.isDungeon and (
            rec.dungeonID == dungeonID
            or (not dMeta and (rec.instanceID == dungeonID or rec.zoneMapID == dungeonID))
        ) then
            considerDungeonQuest(qID, rec)
        end
    end

    table.sort(missingDungeonQuests)

    local turnedInDungeonCount = 0
    local seenTurnedInQ = {}
    for qID in pairs(dungeonQuestIDs) do
        seenTurnedInQ[qID] = true
        if IsCompleted(qID, snapshot) then
            turnedInDungeonCount = turnedInDungeonCount + 1
        end
    end
    for qID, rec in pairs(graphQuests) do
        if not seenTurnedInQ[qID] and type(rec) == "table" and rec.isDungeon and (
            rec.dungeonID == dungeonID
            or (not dMeta and (rec.instanceID == dungeonID or rec.zoneMapID == dungeonID))
        ) then
            seenTurnedInQ[qID] = true
            if IsCompleted(qID, snapshot) then
                turnedInDungeonCount = turnedInDungeonCount + 1
            end
        end
    end

    local inDungeon = (snapshot.inDungeonInstance == true)
    local exitedThisDungeon = (snapshot.exitedDungeonID == dungeonID)
        or (CR.Config and CR.Config.charDb and CR.Config.charDb.exitedDungeonID == dungeonID)
    local postDungeonTurnin = (not inDungeon) and (
        (#completedDungeonTurnins > 0 and incompleteDungeonCount == 0)
        or (exitedThisDungeon and (#completedDungeonTurnins > 0 or (incompleteDungeonCount == 0 and turnedInDungeonCount == 0 and hasAnyCompletedOutdoor)))
    )

    if postDungeonTurnin then
        return {
            dungeonID = dungeonID,
            dungeonName = (dMeta and dMeta.n) or ("Dungeon " .. tostring(dungeonID or "")),
            noDungeonSelected = false,
            dungeonCompleted = false,
            postDungeonTurnin = true,
            completedDungeonTurnins = completedDungeonTurnins,
            completedDungeonTurninSet = completedDungeonTurninSet,
            missingDungeonQuests = {},
            skippedDungeonCount = skippedDungeonCount,
            turnedInDungeonCount = turnedInDungeonCount,
            dungeonPickupOnlySet = {},
            outsidePrereqSet = {},
            closure = {},
            entranceNode = nil,
            freeSlots = freeSlots,
            logWarning = nil,
        }
    end

    local dungeonCompleted = (not inDungeon)
        and (incompleteDungeonCount == 0)
        and (#completedDungeonTurnins == 0)
        and (#missingDungeonQuests == 0)
        and (turnedInDungeonCount > 0 or skippedDungeonCount == 0)
    if dungeonCompleted then
        return {
            dungeonID = dungeonID,
            dungeonName = (dMeta and dMeta.n) or ("Dungeon " .. tostring(dungeonID or "")),
            noDungeonSelected = false,
            dungeonCompleted = true,
            postDungeonTurnin = false,
            completedDungeonTurnins = {},
            completedDungeonTurninSet = {},
            missingDungeonQuests = {},
            skippedDungeonCount = skippedDungeonCount,
            turnedInDungeonCount = turnedInDungeonCount,
            dungeonPickupOnlySet = {},
            outsidePrereqSet = {},
            closure = {},
            entranceNode = nil,
            freeSlots = freeSlots,
            logWarning = nil,
        }
    end

    local closure = {}
    if CR.Solver.TargetSlicer and CR.Solver.TargetSlicer.ComputePrerequisiteClosure then
        closure = CR.Solver.TargetSlicer:ComputePrerequisiteClosure(graph, collapsed, missingDungeonQuests, snapshot)
    end

    -- Partition closure into pickup-only dungeon quests vs full outside prerequisites
    local outsidePrereqSet = {}
    for qID in pairs(closure) do
        if not dungeonPickupOnlySet[qID] then
            outsidePrereqSet[qID] = true
        end
    end

    local entranceLoc = dMeta and dMeta.ent and {
        uiMapID = dMeta.ent.m,
        instanceID = 1,
        x = dMeta.ent.x,
        y = dMeta.ent.y,
        coordSpace = "map",
    } or nil

    local entranceNode = {
        id = "dungeon:" .. tostring(dungeonID or 0),
        kind = "dungeon",
        dungeonID = dungeonID,
        label = "Enter " .. ((dMeta and dMeta.n) or ("Dungeon " .. tostring(dungeonID or ""))),
        locations = entranceLoc and { entranceLoc } or {},
        estimatedWorkSeconds = 5,
        requiredPickups = dungeonPickupOnlySet,
    }

    local logWarning
    if #missingDungeonQuests > freeSlots then
        logWarning = string.format(
            "Need %d free quest log slots (%d free) — turn in quests first",
            #missingDungeonQuests, freeSlots
        )
    end

    return {
        dungeonID = dungeonID,
        dungeonName = (dMeta and dMeta.n) or ("Dungeon " .. tostring(dungeonID or "")),
        noDungeonSelected = false,
        dungeonCompleted = false,
        postDungeonTurnin = false,
        completedDungeonTurnins = completedDungeonTurnins,
        completedDungeonTurninSet = completedDungeonTurninSet,
        missingDungeonQuests = missingDungeonQuests,
        skippedDungeonCount = skippedDungeonCount,
        turnedInDungeonCount = turnedInDungeonCount,
        dungeonPickupOnlySet = dungeonPickupOnlySet,
        outsidePrereqSet = outsidePrereqSet,
        closure = closure,
        entranceNode = entranceNode,
        freeSlots = freeSlots,
        logWarning = logWarning,
    }
end
