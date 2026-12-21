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
    local sd = rawOrRec.starterDrops or rawOrRec.sd
    local hasDropStarters = (type(sd) == "table" and #sd > 0)
    if type(si) == "number" and si > 0 then
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local have = (lc and lc.GetBagItemCount and lc:GetBagItemCount(si, snapshot)) or 0
        if have < 1 and not hasDropStarters then
            return true, "missing_starter_item:" .. tostring(si)
        end
    end

    local starters = rawOrRec.starters or rawOrRec.st
    if (not si or si <= 0) and (type(starters) ~= "table" or #starters == 0) and not hasDropStarters then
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

local function MakeRepGateInfo(repReq, snapshot)
    if not repReq or type(repReq.factionID) ~= "number" or repReq.factionID <= 0 then
        return nil
    end
    local lc = CR.Graph and CR.Graph.LiveCollapse
    if lc and lc.IsRepMet and lc:IsRepMet(repReq, snapshot) then
        return nil
    end
    local cap = CR.Compat and CR.Compat.CharacterAPI
    local fid = repReq.factionID
    local reqStanding = repReq.standing or 0
    local curStanding = (lc and lc.GetCurrentStanding and lc:GetCurrentStanding(fid, snapshot))
        or (snapshot and snapshot.reputations and snapshot.reputations[fid])
        or 0
    if curStanding >= reqStanding then
        return nil
    end
    local fName = (cap and cap.GetFactionName and cap:GetFactionName(fid)) or ("Faction " .. tostring(fid))
    local reqLabel = (cap and cap.GetStandingLabel and cap:GetStandingLabel(reqStanding)) or tostring(reqStanding)
    local curLabel = (cap and cap.GetStandingLabel and cap:GetStandingLabel(curStanding)) or tostring(curStanding)
    return {
        factionID = fid,
        factionName = fName,
        requiredStanding = reqStanding,
        requiredLabel = reqLabel,
        currentStanding = curStanding,
        currentLabel = curLabel,
    }
end

local function FindUnmetRepGate(qID, graph, rawQuests, snapshot, flavor, visited)
    if type(qID) ~= "number" or qID <= 0 then return nil end
    visited = visited or {}
    if visited[qID] then return nil end
    visited[qID] = true

    local qObj = (graph and graph.quests and graph.quests[qID]) or (rawQuests and rawQuests[qID])
    if not qObj then return nil end

    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local minRep = (pbg and pbg.GetEffectiveMinRep and pbg:GetEffectiveMinRep(qID, qObj, flavor))
        or qObj.minRep
        or (type(qObj.mr) == "table" and { factionID = qObj.mr[1], standing = qObj.mr[2] or 0 })
        or nil
    local directGate = MakeRepGateInfo(minRep, snapshot)
    if directGate then
        return directGate
    end

    local activeQuests = snapshot and snapshot.activeQuests or {}
    local reqAll = qObj.prereqAll or qObj.pa
    if type(reqAll) == "table" then
        for _, preID in ipairs(reqAll) do
            if not IsCompleted(preID, snapshot) and not activeQuests[preID] then
                local g = FindUnmetRepGate(preID, graph, rawQuests, snapshot, flavor, visited)
                if g then return g end
            end
        end
    end

    local parentID = qObj.parentQuestID or qObj.pq
    if type(parentID) == "number" and parentID > 0 and not IsCompleted(parentID, snapshot) and not activeQuests[parentID] then
        local g = FindUnmetRepGate(parentID, graph, rawQuests, snapshot, flavor, visited)
        if g then return g end
    end

    local reqAny = qObj.prereqAny or qObj.po
    if type(reqAny) == "table" and #reqAny > 0 then
        local anySatisfied = false
        local firstGate = nil
        local allGated = true
        for _, preID in ipairs(reqAny) do
            if IsCompleted(preID, snapshot) or activeQuests[preID] then
                anySatisfied = true
                break
            end
            local g = FindUnmetRepGate(preID, graph, rawQuests, snapshot, flavor, visited)
            if g then
                if not firstGate then firstGate = g end
            else
                allGated = false
            end
        end
        if not anySatisfied and allGated and firstGate then
            return firstGate
        end
    end

    return nil
end

local function IsHardUnpickableExceptStarter(qID, rawOrRec, snapshot, collapsed, options)
    if not rawOrRec then return true, "missing_record" end
    if collapsed and collapsed.nodeStates then
        local st = collapsed.nodeStates["pickup:" .. tostring(qID)]
        if st and st.status == "locked" and IsHardLockedPickupReason(st.reason) then
            return true, st.reason
        end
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

local function HasMissingStarterOutside(rawOrRec, snapshot)
    local si = rawOrRec.starterItemID or rawOrRec.si
    if type(si) == "number" and si > 0 then
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local have = (lc and lc.GetBagItemCount and lc:GetBagItemCount(si, snapshot)) or 0
        if have < 1 then
            return true, "dropped"
        end
        return false, nil
    end
    local starters = rawOrRec.starters or rawOrRec.st
    if type(starters) ~= "table" or #starters == 0 then
        return true, "inside"
    end
    return false, nil
end

local function HasPrereqChain(qObj)
    if type(qObj) ~= "table" then return false end
    local pa = qObj.prereqAll or qObj.pa or qObj.pr
    if type(pa) == "table" and #pa > 0 then return true end
    local po = qObj.prereqAny or qObj.po
    if type(po) == "table" and #po > 0 then return true end
    if (qObj.parentQuestID or qObj.pq) ~= nil then return true end
    return false
end

function DungeonPrep:ListDungeons(snapshot, graph, options)
    snapshot = snapshot or {}
    options = options or {}
    local includeAll = options.includeAll == true
    local playerLevel = snapshot.level or 1
    local activeQuests = snapshot.activeQuests or {}
    local skippedQuests, skippedNodes = GetSkippedSets(snapshot, options.collapsed, options)
    local flavor = snapshot.flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pbg and pbg:GetDataset(flavor)
    local catalog = (ds and ds.dungeons) or {}
    local rawQuests = (ds and ds.quests) or {}

    local out = {}
    for did, meta in pairs(catalog) do
        if not NON_DUNGEON_IDS[did] then
            local ml = meta.ml or 1
            local xl = meta.xl or 60
            local totalEligible, missingCount, activeCount, completedCount, skippedCount, repLockedCount = 0, 0, 0, 0, 0, 0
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
                        if FindUnmetRepGate(qID, graph, rawQuests, snapshot, flavor) then
                            repLockedCount = repLockedCount + 1
                        elseif skippedQuests[qID] or skippedNodes["pickup:" .. tostring(qID)] then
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
                    repLockedCount = repLockedCount,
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
        local sts = recOrLoc.starters or recOrLoc.st
        if type(sts) == "table" and sts[1] then
            mID = sts[1].m or sts[1].uiMapID
        end
        if not mID then
            mID = recOrLoc.m or recOrLoc.uiMapID or recOrLoc.z or recOrLoc.zoneMapID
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
    local flavor = snapshot.flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pbg and pbg:GetDataset(flavor)
    if ds and pbg.GetDungeonCatalog then
        pbg:GetDungeonCatalog(flavor)
    end
    local dMeta = ds and ds.dungeons and ds.dungeons[dungeonID]
    if not dMeta then return nil end
    local rawQuests = (ds and ds.quests) or {}

    local items = {}
    local activeCount, missingCount, repLockedCount, insideCount, completedCount, skippedCount = 0, 0, 0, 0, 0, 0
    local repGateFactionsByID = {}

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
            elseif not IsHardUnpickableExceptStarter(qID, qObj, snapshot, options.collapsed, options) then
                local missingOutside, insideKind = HasMissingStarterOutside(qObj, snapshot)
                local hasPrereq = HasPrereqChain(qObj)
                if missingOutside then
                    insideCount = insideCount + 1
                    local stText = (insideKind == "dropped") and "Dropped inside dungeon" or "Pick up inside dungeon"
                    local fMinRep = (pbg and pbg.GetEffectiveFinisherMinRep and pbg:GetEffectiveFinisherMinRep(qID, qObj, flavor))
                        or qObj.finisherMinRep
                        or (type(qObj.fmr) == "table" and { factionID = qObj.fmr[1], standing = qObj.fmr[2] or 0 })
                        or nil
                    local fGate = MakeRepGateInfo(fMinRep, snapshot)
                    if fGate then
                        stText = stText .. string.format(" (turn-in: %s %s)", fGate.factionName, fGate.requiredLabel)
                    end
                    items[#items + 1] = {
                        questID = qID,
                        name = qName,
                        level = qLvl,
                        status = "inside",
                        statusText = stText,
                        zoneName = zName,
                        turninRepGate = fGate,
                    }
                else
                    local repGate = FindUnmetRepGate(qID, graph, rawQuests, snapshot, flavor)
                    if repGate then
                        repLockedCount = repLockedCount + 1
                        local stText = string.format("Not enough reputation (%s: %s)", repGate.factionName, repGate.requiredLabel)
                        if hasPrereq then
                            stText = stText .. " · chain"
                        end
                        items[#items + 1] = {
                            questID = qID,
                            name = qName,
                            level = qLvl,
                            status = "rep_locked",
                            statusText = stText,
                            zoneName = zName,
                            repGate = repGate,
                        }
                        local fEntry = repGateFactionsByID[repGate.factionID]
                        if not fEntry then
                            fEntry = {
                                factionID = repGate.factionID,
                                factionName = repGate.factionName,
                                requiredStanding = repGate.requiredStanding,
                                requiredLabel = repGate.requiredLabel,
                                currentStanding = repGate.currentStanding,
                                currentLabel = repGate.currentLabel,
                                gatedCount = 0,
                            }
                            repGateFactionsByID[repGate.factionID] = fEntry
                        elseif repGate.requiredStanding > fEntry.requiredStanding then
                            fEntry.requiredStanding = repGate.requiredStanding
                            fEntry.requiredLabel = repGate.requiredLabel
                        end
                        fEntry.gatedCount = fEntry.gatedCount + 1
                    elseif IsQuestOrPrereqSkipped(qID, graph, snapshot, skippedQuests, skippedNodes) then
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
    end

    local repGateFactions = {}
    for _, entry in pairs(repGateFactionsByID) do
        repGateFactions[#repGateFactions + 1] = entry
    end
    table.sort(repGateFactions, function(a, b)
        if a.gatedCount ~= b.gatedCount then return a.gatedCount > b.gatedCount end
        return a.factionID < b.factionID
    end)

    local statusRank = { active = 1, missing = 2, rep_locked = 3, inside = 4, skipped = 5, completed = 6 }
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
        repLockedCount = repLockedCount,
        insideCount = insideCount,
        completedCount = completedCount,
        skippedCount = skippedCount,
        totalEligible = activeCount + missingCount + repLockedCount + completedCount + skippedCount,
        repGateFactions = repGateFactions,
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

function DungeonPrep:FindDungeonForInstance(instanceID, instanceName, snapshot, graph)
    local catalog = self:GetCatalog(snapshot)
    local bossDb = CR.DungeonBossesForever
    if bossDb and type(instanceID) == "number" and bossDb[instanceID] then
        local catID = bossDb[instanceID].catalogID
        if catID and catalog and catalog[catID] then
            return catID
        end
    end
    if type(instanceName) ~= "string" or instanceName == "" or type(catalog) ~= "table" then
        return nil
    end
    local bestID, bestCount = nil, -1
    for dID, dMeta in pairs(catalog) do
        if dMeta and dMeta.n and DungeonNamesMatch(instanceName, dMeta.n) then
            local qCount = (type(dMeta.q) == "table") and #dMeta.q or 0
            if qCount > bestCount or (qCount == bestCount and (bestID == nil or dID < bestID)) then
                bestID = dID
                bestCount = qCount
            end
        end
    end
    return bestID
end

local function IsActiveQuestReady(aq)
    if type(aq) ~= "table" then return false end
    if aq.isComplete == true then return true end
    if type(aq.objectives) == "table" and #aq.objectives > 0 then
        for _, ob in ipairs(aq.objectives) do
            if not (ob and ob.finished == true) then
                return false
            end
        end
        return true
    end
    return false
end

function DungeonPrep:GetInDungeonQuestSummary(dungeonID, instanceName, snapshot, graph)
    snapshot = snapshot or CR.lastSnapshot or {}
    local activeQuests = snapshot.activeQuests or {}
    if dungeonID then
        local breakdown = self:GetDungeonBreakdown(dungeonID, snapshot, graph)
        if breakdown and #(breakdown.items or {}) > 0 then
            local activeReadyCount = 0
            for _, item in ipairs(breakdown.items or {}) do
                if item.status == "active" then
                    if item.isComplete == true or IsActiveQuestReady(activeQuests[item.questID]) then
                        activeReadyCount = activeReadyCount + 1
                    end
                end
            end
            return {
                dungeonID = breakdown.id,
                name = breakdown.name,
                minLevel = breakdown.minLevel,
                maxLevel = breakdown.maxLevel,
                questsDone = (breakdown.completedCount or 0) + activeReadyCount,
                questsTotal = #(breakdown.items or {}),
                breakdown = breakdown,
            }
        end
    end

    local items = {}
    local questsDone = 0
    if type(instanceName) == "string" and instanceName ~= "" then
        for qID, aq in pairs(activeQuests) do
            if type(aq) == "table" and aq.header and DungeonNamesMatch(aq.header, instanceName) then
                local ready = IsActiveQuestReady(aq)
                if ready then questsDone = questsDone + 1 end
                local stText = "In quest log"
                if ready then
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
                    name = aq.title or aq.name or ("Quest " .. tostring(qID)),
                    level = aq.level or aq.questLevel or 0,
                    status = "active",
                    statusText = stText,
                    zoneName = aq.header,
                    isComplete = ready,
                }
            end
        end
        table.sort(items, function(a, b)
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return (a.questID or 0) < (b.questID or 0)
        end)
    end
    return {
        dungeonID = nil,
        name = instanceName,
        questsDone = questsDone,
        questsTotal = #items,
        fallbackItems = items,
    }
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
    local repLockedQuests = {}
    local dungeonPickupOnlySet = {}
    local seenCandidate = {}
    local skippedDungeonCount = 0
    local flavor = snapshot.flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    local ds = pbg and pbg:GetDataset(flavor)
    local rawQuests = (ds and ds.quests) or {}

    local function isPrereqQuestUnroutable(preID, depthVisited)
        if type(preID) ~= "number" or preID <= 0 or IsCompleted(preID, snapshot) then
            return false
        end
        depthVisited = depthVisited or {}
        if depthVisited[preID] then return false end
        depthVisited[preID] = true

        local preRec = graphQuests[preID]
        if not preRec then return false end
        if preRec.hasInteriorFinisher or preRec.hasMissingFinisher then
            return true
        end
        local active = activeQuests[preID]
        if not active then
            local hasStarter = #(preRec.starters or {}) > 0
                or (type(preRec.starterDrops) == "table" and #preRec.starterDrops > 0)
            local hasBagStarter = false
            if preRec.starterItemID then
                local lc = CR.Graph and CR.Graph.LiveCollapse
                hasBagStarter = (lc and lc.GetBagItemCount and lc:GetBagItemCount(preRec.starterItemID, snapshot) >= 1) or false
            end
            if not hasStarter and not preRec.isDirectTurnin and not hasBagStarter then
                return true
            end
        end
        if not (active and active.isComplete == true) then
            local hasValidFinisher = #(preRec.finishers or {}) > 0 and not preRec.hasInteriorFinisher and not preRec.hasMissingFinisher
            local liveObjs = active and active.objectives
            for idx, ob in ipairs(preRec.objectives or {}) do
                local objIdx = ob.index or idx
                local fin = liveObjs and liveObjs[objIdx] and liveObjs[objIdx].finished == true
                if not fin and #(ob.locations or {}) == 0 then
                    -- Allow craftable/buyable item objectives (e.g. Rough Dynamite on 92749 A Dynamite Plan)
                    -- when the outdoor quest has valid starter and finisher NPCs.
                    local allowCraftOrBuy = (not preRec.isDungeon) and hasValidFinisher and (ob.itemID ~= nil)
                    if not allowCraftOrBuy then
                        return true
                    end
                end
            end
        end
        for _, subID in ipairs(preRec.prereqAll or {}) do
            if isPrereqQuestUnroutable(subID, depthVisited) then
                return true
            end
        end
        if preRec.parentQuestID and isPrereqQuestUnroutable(preRec.parentQuestID, depthVisited) then
            return true
        end
        local anyList = preRec.prereqAny or {}
        if #anyList > 0 then
            local anyViable = false
            for _, subID in ipairs(anyList) do
                if IsCompleted(subID, snapshot) or activeQuests[subID] or not isPrereqQuestUnroutable(subID, depthVisited) then
                    anyViable = true
                    break
                end
            end
            if not anyViable then
                return true
            end
        end
        return false
    end

    local function hasUnroutableOutsidePrereq(qID)
        local rec = graphQuests[qID]
        if not rec then return false end
        for _, preID in ipairs(rec.prereqAll or {}) do
            if isPrereqQuestUnroutable(preID, {}) then
                return true
            end
        end
        if rec.parentQuestID and isPrereqQuestUnroutable(rec.parentQuestID, {}) then
            return true
        end
        local anyList = rec.prereqAny or {}
        if #anyList > 0 then
            local anyViable = false
            for _, preID in ipairs(anyList) do
                if IsCompleted(preID, snapshot) or activeQuests[preID] or not isPrereqQuestUnroutable(preID, {}) then
                    anyViable = true
                    break
                end
            end
            if not anyViable then
                return true
            end
        end
        return false
    end

    local function considerDungeonQuest(qID, rec)
        if not qID or seenCandidate[qID] or not rec then return end
        seenCandidate[qID] = true
        if not IsCompleted(qID, snapshot) and not activeQuests[qID] then
            if IsUnpickableForPrep(qID, rec, snapshot, collapsed, options) then
                return
            end
            if FindUnmetRepGate(qID, graph, rawQuests, snapshot, flavor) then
                repLockedQuests[#repLockedQuests + 1] = qID
                return
            end
            if hasUnroutableOutsidePrereq(qID) then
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
        and (turnedInDungeonCount > 0 or (skippedDungeonCount == 0 and #repLockedQuests == 0))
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
            repLockedQuests = repLockedQuests,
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
        closure = CR.Solver.TargetSlicer:ComputePrerequisiteClosure(graph, collapsed, missingDungeonQuests, snapshot, { includeRepUnlockers = false })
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
        repLockedQuests = repLockedQuests,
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
