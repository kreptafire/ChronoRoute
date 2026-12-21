-- Offline-compiled Quest Graph provider (Forever QuestieDB + Retail BtWQuests).
-- Priority 120: eliminates expensive runtime DB scanning on login/reload.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Provider = {
    name = "PrebuiltGraph",
    priority = 120,
}
CR.Providers.PrebuiltGraph = Provider

local function InferInstanceID(uiMapID)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if uiMapID and net and net.GetInstanceForMap then
        local inst = net:GetInstanceForMap(uiMapID)
        if inst ~= nil then return inst end
    end
    return 1
end

local function ExpandLocations(compactLocs, kind)
    if type(compactLocs) ~= "table" or #compactLocs == 0 then return {} end
    local isObj = (kind == "interact" or kind == "object")
    local out = {}
    for _, l in ipairs(compactLocs) do
        out[#out + 1] = {
            uiMapID = l.m,
            instanceID = InferInstanceID(l.m),
            x = l.x,
            y = l.y,
            npcID = l.id,
            objID = isObj and l.id or nil,
            coordSpace = "map",
        }
    end
    return out
end

local FOREVER_PREQUEST_ANY_FIXES = {
    [91698] = { 93952 }, -- Barkskin Breakout requires Balance Through Strength
    [93828] = { 93952 }, -- Herbs of the Hollow
    [93830] = { 93952 }, -- Water of Hyjal
    [93832] = { 93952 }, -- Shatter the Stonewatchers
    [93833] = { 93952 }, -- Wicked Wisdom
    [93834] = { 93952 }, -- Burrow Beetles
    [95107] = { 93952 }, -- Deeproar Down
    [95108] = { 93952 }, -- Mystic Mix
    [96666] = { 93952 }, -- Burrow Bonding
}

local FOREVER_MIN_REP_FIXES = {
    [93828] = { 2747, 0 }, -- Barkskin Burrow Neutral
    [93830] = { 2747, 0 },
    [93832] = { 2747, 0 },
    [93833] = { 2747, 0 },
    [93834] = { 2747, 0 },
    [95107] = { 2747, 0 },
    [95108] = { 2747, 0 },
    [96666] = { 2747, 0 },
    -- Timbermaw Hold Neutral (Azshara / Blackmaw Hold questline; 92069 Ogtinc is offered at Unfriendly)
    [86746] = { 576, 0 },
    [86747] = { 576, 0 },
    [86752] = { 576, 0 },
    [86777] = { 576, 0 },
    [86791] = { 576, 0 },
    [86792] = { 576, 0 },
    [86796] = { 576, 0 },
    [86797] = { 576, 0 },
    [86798] = { 576, 0 },
    [86799] = { 576, 0 },
    [86804] = { 576, 0 },
    [86812] = { 576, 0 },
    [86813] = { 576, 0 },
    [86814] = { 576, 0 },
    [86925] = { 576, 0 },
    [86926] = { 576, 0 },
    [86927] = { 576, 0 },
    [87346] = { 576, 0 },
    [92065] = { 576, 0 },
    [92066] = { 576, 0 },
    [96246] = { 576, 0 },
    [97327] = { 576, 0 },
}

local FOREVER_FINISHER_MIN_REP_FIXES = {
    [8470]  = { 576, 0 }, -- Deadwood Ritual Totem (turn-in inside Timbermaw Hold)
    [8471]  = { 576, 0 }, -- Winterfall Ritual Totem (turn-in inside Timbermaw Hold)
    [92070] = { 576, 0 }, -- A Lost Memento (dropped in Blackmaw Hold, turn-in to Unele in Timbermaw Hold)
}

local FOREVER_DUNGEON_EXTRA_QUESTS = {
    [16611] = { 92401, 97288, 95204, 92415 }, -- Ruins of Lordaeron
    [16919] = { 98423 },                      -- The Hall of Thanes
}

local FOREVER_DUNGEON_ENTRANCE_FIXES = {
    [2557] = { m = 1444, x = 60.3, y = 30.2 },             -- Dire Maul (Leatrix West/Main courtyard entrance vs 59.2,45.1)
    [2017] = { m = 1423, x = 27.8, y = 11.6, serviceEnt = { m = 1423, x = 43.6, y = 19.5 } }, -- Stratholme Main + Service Gate
    [3456] = { m = 1423, x = 33.7, y = 20.7, z = 1423 },   -- Naxxramas
}

local FOREVER_EXTRA_DUNGEONS = {
    [3606] = { n = "Hyjal Summit",     ml = 60, xl = 60, z = 2482, ent = { m = 2482, x = 89.8, y = 32.7 }, isRaid = true, q = {} },
    [16998] = { n = "The Barrow Deeps", ml = 60, xl = 60, z = 2482, ent = { m = 2482, x = 68.9, y = 62.5 }, isRaid = true, q = {} },
}

local function ApplyForeverDungeonFixes(ds, flavor)
    if type(ds) ~= "table" or ds._dungeonFixesApplied or flavor == "retail" then return end
    ds._dungeonFixesApplied = true
    ds.dungeons = ds.dungeons or {}
    for did, fix in pairs(FOREVER_DUNGEON_ENTRANCE_FIXES) do
        local meta = ds.dungeons[did]
        if meta then
            meta.ent = { m = fix.m, x = fix.x, y = fix.y }
            if fix.z then meta.z = fix.z end
            if fix.serviceEnt then meta.serviceEnt = { m = fix.serviceEnt.m, x = fix.serviceEnt.x, y = fix.serviceEnt.y } end
        end
    end
    for did, extra in pairs(FOREVER_EXTRA_DUNGEONS) do
        if not ds.dungeons[did] then
            ds.dungeons[did] = {
                n = extra.n,
                ml = extra.ml,
                xl = extra.xl,
                z = extra.z,
                ent = { m = extra.ent.m, x = extra.ent.x, y = extra.ent.y },
                isRaid = extra.isRaid,
                q = extra.q,
            }
        end
    end
    for did, extraQIDs in pairs(FOREVER_DUNGEON_EXTRA_QUESTS) do
        local meta = ds.dungeons[did]
        if meta then
            meta.q = meta.q or {}
            local seen = {}
            for _, qID in ipairs(meta.q) do seen[qID] = true end
            for _, qID in ipairs(extraQIDs) do
                if not seen[qID] then
                    seen[qID] = true
                    meta.q[#meta.q + 1] = qID
                end
                local qRaw = ds.quests and ds.quests[qID]
                if type(qRaw) == "table" then
                    qRaw.d = true
                    qRaw.di = did
                end
            end
        end
    end
end

local FOREVER_DIRECT_TURNIN_FIXES = {
    -- Beads for Brerufa (QuestieDB missing turn-in item 263439 Deadwood Tribal Beads x8)
    [93925] = {
        zoneMapID = 2482,
        itemID = 263439,
        itemCount = 8,
        locations = {
            { m = 2482, x = 30.69, y = 68.74, id = 252063 }, -- Deadwood Den Guardian
            { m = 2482, x = 30.71, y = 68.40, id = 252096 }, -- Deadwood mob
            { m = 2482, x = 30.55, y = 68.68, id = 252116 }, -- Deadwood mob
            { m = 2482, x = 30.16, y = 57.97, id = 259874 }, -- Deadwood mob
            { m = 2482, x = 27.59, y = 60.00, id = 259875 }, -- Deadwood mob
        },
    },
}

local function ResolveLiveQuestiePrereqs(qID)
    if not _G.QuestieLoader or type(_G.QuestieLoader.ImportModule) ~= "function" then
        return nil, nil, nil
    end
    local okQ, qdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
    if not okQ or type(qdb) ~= "table" or type(qdb.QueryQuestSingle) ~= "function" then
        return nil, nil, nil
    end
    local okG, preGroup = pcall(qdb.QueryQuestSingle, qID, "preQuestGroup")
    local okS, preSingle = pcall(qdb.QueryQuestSingle, qID, "preQuestSingle")
    local okR, liveMinRep = pcall(qdb.QueryQuestSingle, qID, "requiredMinRep")
    local liveIsElite = false
    if type(qdb.IsGroupQuest) == "function" then
        local okE, isE = pcall(qdb.IsGroupQuest, qID)
        liveIsElite = (okE and isE == true) or false
    elseif type(qdb.GetQuestTagInfo) == "function" then
        local okT, tagId = pcall(qdb.GetQuestTagInfo, qID)
        liveIsElite = (okT and tagId == 1) or false
    end
    local pa = (okG and type(preGroup) == "table" and #preGroup > 0) and preGroup or nil
    local po = (okS and type(preSingle) == "table" and #preSingle > 0) and preSingle or nil
    local mr = (okR and type(liveMinRep) == "table" and type(liveMinRep[1]) == "number") and liveMinRep or nil
    return pa, po, mr, liveIsElite
end

local function ExpandQuest(qID, raw, ds, flavor)
    local starters = ExpandLocations(raw.st)
    local isRetail = (flavor == "retail")
    local finishers
    local hasInteriorFinisher = false
    local hasMissingFinisher = false
    local dungeonName = nil

    if type(raw.fn) == "table" and #raw.fn > 0 then
        finishers = ExpandLocations(raw.fn)
    elseif raw.d == true then
        hasInteriorFinisher = true
        ApplyForeverDungeonFixes(ds, flavor)
        local dMeta = ds and ds.dungeons and raw.di and ds.dungeons[raw.di]
        dungeonName = dMeta and dMeta.n or nil
        local entFix = (not isRetail) and raw.di and FOREVER_DUNGEON_ENTRANCE_FIXES[raw.di] or nil
        local ent = entFix or (dMeta and dMeta.ent) or nil
        if ent then
            finishers = {
                {
                    uiMapID = ent.m,
                    instanceID = InferInstanceID(ent.m),
                    x = ent.x,
                    y = ent.y,
                    coordSpace = "map",
                    isDungeonEntrance = true,
                    dungeonID = raw.di,
                    dungeonName = dMeta and dMeta.n or nil,
                },
            }
        else
            finishers = {}
        end
    elseif not isRetail and raw.dt ~= true then
        finishers = {}
        hasMissingFinisher = true
    else
        finishers = starters
    end

    local objectives = {}
    if type(raw.ob) == "table" then
        for idx, ob in ipairs(raw.ob) do
            objectives[#objectives + 1] = {
                index = idx,
                kind = ob.k or "kill",
                itemID = ob.i,
                itemCount = ob.c,
                locations = ExpandLocations(ob.l, ob.k),
            }
        end
    end
    local isDirectTurnin = raw.dt == true
    local directFix = (not isRetail) and FOREVER_DIRECT_TURNIN_FIXES[qID] or nil
    if directFix and #objectives == 0 then
        isDirectTurnin = true
        objectives[1] = {
            index = 1,
            kind = "loot",
            itemID = directFix.itemID,
            itemCount = directFix.itemCount or 5,
            locations = ExpandLocations(directFix.locations, "loot"),
        }
    end
    local rewardRep = {}
    if type(raw.rr) == "table" then
        for _, pair in ipairs(raw.rr) do
            rewardRep[#rewardRep + 1] = { factionID = pair[1], amount = pair[2] }
        end
    end
    local prereqAll = raw.pa or {}
    local prereqAny = raw.po or {}
    local minRepRaw = raw.mr
    local finisherMinRepRaw = raw.fmr or ((not isRetail) and FOREVER_FINISHER_MIN_REP_FIXES[qID] or nil)
    local liveIsElite = false
    if not isRetail then
        local liveAll, liveAny, liveMinRep, qIsElite = ResolveLiveQuestiePrereqs(qID)
        liveIsElite = (qIsElite == true)
        if (#prereqAll == 0 and #prereqAny == 0) then
            if liveAll then
                prereqAll = liveAll
            end
            if liveAny then
                prereqAny = liveAny
            elseif not liveAll and FOREVER_PREQUEST_ANY_FIXES[qID] then
                prereqAny = FOREVER_PREQUEST_ANY_FIXES[qID]
            end
        end
        if minRepRaw == nil then
            minRepRaw = liveMinRep or FOREVER_MIN_REP_FIXES[qID]
        end
    end

    local starterDrops = nil
    if type(raw.sd) == "table" and #raw.sd > 0 then
        starterDrops = ExpandLocations(raw.sd, "loot")
        for _, loc in ipairs(starterDrops) do
            loc.isStarterItemDrop = true
            loc.starterItemID = raw.si
        end
        if #starters == 0 then
            starters = starterDrops
        end
    end

    return {
        questID = qID,
        name = raw.n or ("Quest " .. qID),
        source = "PrebuiltGraph",
        minLevel = raw.ml or 1,
        questLevel = raw.ql or raw.ml or 1,
        maxLevel = raw.xl,
        zoneMapID = (directFix and directFix.zoneMapID) or raw.z,
        isDungeon = raw.d == true,
        isElite = (raw.e == true) or (not (raw.d == true) and liveIsElite == true),
        dungeonID = raw.di,
        dungeonName = dungeonName,
        dungeonMinLevel = raw.dl and raw.dl[1] or nil,
        dungeonMaxLevel = raw.dl and raw.dl[2] or nil,
        hasInteriorFinisher = hasInteriorFinisher,
        hasMissingFinisher = hasMissingFinisher,
        rewardXP = raw.xp or 0,
        prereqAll = prereqAll,
        prereqAny = prereqAny,
        parentQuestID = raw.pq,
        exclusiveWith = raw.ex or {},
        blockedAfter = raw.ba or {},
        reqRaceMask = raw.rm,
        reqClassMask = raw.cm,
        reqFaction = raw.fc,
        reqSkill = raw.sk and { skillID = raw.sk[1], rank = raw.sk[2] } or nil,
        minRep = minRepRaw and { factionID = minRepRaw[1], standing = minRepRaw[2] or 0 } or nil,
        finisherMinRep = finisherMinRepRaw and { factionID = finisherMinRepRaw[1], standing = finisherMinRepRaw[2] or 0 } or nil,
        maxRep = raw.xr and { factionID = raw.xr[1], standing = raw.xr[2] } or nil,
        rewardRep = rewardRep,
        isRepeatable = raw.rp == true,
        isDirectTurnin = isDirectTurnin,
        isSeasonalEvent = raw.ev == true,
        isHidden = raw.hd == true,
        chainDepth = raw.cd or 0,
        downstreamXP = raw.dx or 0,
        starters = starters,
        starterItemID = raw.si,
        starterDrops = starterDrops,
        starterDropCount = raw.sc,
        finishers = finishers,
        objectives = objectives,
    }
end

function Provider:GetDataset(flavor)
    local graphs = CR.PrebuiltGraphs
    if type(graphs) ~= "table" then return nil end
    if graphs[flavor] then return graphs[flavor] end
    if (flavor == "vanilla" or flavor == "classic") and graphs.forever then
        return graphs.forever
    end
    return nil
end

function Provider:GetEffectiveMinRep(qID, qObj, flavor)
    if type(qObj) == "table" then
        if type(qObj.minRep) == "table" and type(qObj.minRep.factionID) == "number" then
            return { factionID = qObj.minRep.factionID, standing = qObj.minRep.standing or 0 }
        end
        if type(qObj.mr) == "table" and type(qObj.mr[1]) == "number" then
            return { factionID = qObj.mr[1], standing = qObj.mr[2] or 0 }
        end
    end
    local effFlavor = flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    if effFlavor == "retail" then return nil end
    if type(qID) == "number" then
        local _, _, liveMinRep = ResolveLiveQuestiePrereqs(qID)
        if type(liveMinRep) == "table" and type(liveMinRep[1]) == "number" then
            return { factionID = liveMinRep[1], standing = liveMinRep[2] or 0 }
        end
        local fix = FOREVER_MIN_REP_FIXES[qID]
        if fix then
            return { factionID = fix[1], standing = fix[2] or 0 }
        end
    end
    return nil
end

function Provider:GetEffectiveFinisherMinRep(qID, qObj, flavor)
    if type(qObj) == "table" then
        if type(qObj.finisherMinRep) == "table" and type(qObj.finisherMinRep.factionID) == "number" then
            return { factionID = qObj.finisherMinRep.factionID, standing = qObj.finisherMinRep.standing or 0 }
        end
        if type(qObj.fmr) == "table" and type(qObj.fmr[1]) == "number" then
            return { factionID = qObj.fmr[1], standing = qObj.fmr[2] or 0 }
        end
    end
    local effFlavor = flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    if effFlavor == "retail" then return nil end
    if type(qID) == "number" then
        local fix = FOREVER_FINISHER_MIN_REP_FIXES[qID]
        if fix then
            return { factionID = fix[1], standing = fix[2] or 0 }
        end
    end
    return nil
end

function Provider:GetDungeonCatalog(flavor)
    local effFlavor = flavor or (CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = self:GetDataset(effFlavor)
    if ds then
        ApplyForeverDungeonFixes(ds, effFlavor)
    end
    return (ds and ds.dungeons) or {}
end

function Provider:IsAvailable(snapshot)
    local flavor = snapshot and snapshot.flavor or "forever"
    return self:GetDataset(flavor) ~= nil
end

local function EnsureUnlocksIndex(ds)
    if type(ds) ~= "table" then return {} end
    if ds._unlocksIndex then return ds._unlocksIndex end
    local idx = {}
    local seen = {}
    local function link(preID, childID)
        if type(preID) ~= "number" or preID <= 0 or preID == childID then return end
        local bucket = idx[preID]
        local bSeen = seen[preID]
        if not bucket then
            bucket = {}
            bSeen = {}
            idx[preID] = bucket
            seen[preID] = bSeen
        end
        if not bSeen[childID] then
            bSeen[childID] = true
            bucket[#bucket + 1] = childID
        end
    end
    for qID, raw in pairs(ds.quests or {}) do
        if type(qID) == "number" and type(raw) == "table" then
            for _, p in ipairs(raw.pa or {}) do link(p, qID) end
            for _, p in ipairs(raw.po or {}) do link(p, qID) end
            if raw.pq then link(raw.pq, qID) end
        end
    end
    for childID, preList in pairs(FOREVER_PREQUEST_ANY_FIXES) do
        if ds.quests and ds.quests[childID] then
            for _, p in ipairs(preList) do
                link(p, childID)
            end
        end
    end
    for _, bucket in pairs(idx) do
        table.sort(bucket)
    end
    ds._unlocksIndex = idx
    return idx
end

function Provider:GetUnlocksIndex(flavor)
    local ds = self:GetDataset(flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever")
    if not ds then return {}, nil end
    return EnsureUnlocksIndex(ds), ds.quests
end

function Provider:GetQuestRecord(qID, flavor)
    local f = flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = self:GetDataset(f)
    local raw = ds and ds.quests and ds.quests[qID]
    if type(raw) ~= "table" then return nil end
    return ExpandQuest(qID, raw, ds, f)
end

local CLASS_BITS = { 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024 }
local function EnsureClassIndex(ds)
    if ds._byClassMask then return ds._byClassMask end
    local idx = {}
    for _, b in ipairs(CLASS_BITS) do idx[b] = {} end
    for qID, raw in pairs(ds.quests or {}) do
        local cm = type(raw) == "table" and raw.cm
        if type(cm) == "number" and cm > 0 then
            for _, b in ipairs(CLASS_BITS) do
                if math.floor(cm / b) % 2 == 1 then
                    idx[b][#idx[b] + 1] = qID
                end
            end
        end
    end
    ds._byClassMask = idx
    return idx
end

local function EnsureSkillIndex(ds)
    if ds._bySkillID then return ds._bySkillID end
    local idx = {}
    for qID, raw in pairs(ds.quests or {}) do
        local sk = type(raw) == "table" and raw.sk
        local sid = type(sk) == "table" and sk[1]
        if type(sid) == "number" and sid > 0 then
            local bucket = idx[sid]
            if not bucket then
                bucket = {}
                idx[sid] = bucket
            end
            bucket[#bucket + 1] = qID
        end
    end
    ds._bySkillID = idx
    return idx
end

function Provider:GetClassIndex(flavor)
    local f = flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = self:GetDataset(f)
    return ds and EnsureClassIndex(ds) or nil
end

function Provider:GetSkillIndex(flavor)
    local f = flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = self:GetDataset(f)
    return ds and EnsureSkillIndex(ds) or nil
end

local function EnsureBreadcrumbsByTargetZone(ds)
    if type(ds) ~= "table" then return {} end
    if ds._breadcrumbsByTarget then return ds._breadcrumbsByTarget end
    local idx = {}
    for qID, raw in pairs(ds.quests or {}) do
        if type(qID) == "number" and type(raw) == "table"
            and not raw.d and not raw.rp and not raw.hd and not raw.ev
            and (type(raw.ob) ~= "table" or #raw.ob == 0)
            and type(raw.st) == "table" and raw.st[1]
            and type(raw.fn) == "table" and raw.fn[1]
        then
            local sm = raw.st[1].m
            local fm = raw.fn[1].m
            if type(sm) == "number" and sm > 0 and type(fm) == "number" and fm > 0 and sm ~= fm then
                local bucket = idx[fm]
                if not bucket then
                    bucket = {}
                    idx[fm] = bucket
                end
                bucket[#bucket + 1] = qID
            end
        end
    end
    for _, bucket in pairs(idx) do
        table.sort(bucket)
    end
    ds._breadcrumbsByTarget = idx
    return idx
end

function Provider:GetBreadcrumbQuestsForZone(targetMapID, flavor)
    if type(targetMapID) ~= "number" or targetMapID <= 0 then return {} end
    local f = flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
    local ds = self:GetDataset(f)
    if not ds then return {} end
    local idx = EnsureBreadcrumbsByTargetZone(ds)
    return idx[targetMapID] or {}
end

function Provider:CollectQuests(snapshot, options)
    options = options or {}
    local flavor = snapshot and snapshot.flavor or "forever"
    local ds = self:GetDataset(flavor)
    if not ds or type(ds.quests) ~= "table" then return {} end

    local wanted = {}
    local function addQuestWithPrereqs(qID, depth)
        if type(qID) ~= "number" or qID <= 0 or wanted[qID] or (depth or 0) > 12 then return end
        local raw = ds.quests[qID]
        if not raw then return end
        wanted[qID] = true
        for _, p in ipairs(raw.pa or {}) do addQuestWithPrereqs(p, (depth or 0) + 1) end
        for _, p in ipairs(raw.po or {}) do addQuestWithPrereqs(p, (depth or 0) + 1) end
        if flavor ~= "retail" and FOREVER_PREQUEST_ANY_FIXES[qID] then
            for _, p in ipairs(FOREVER_PREQUEST_ANY_FIXES[qID]) do addQuestWithPrereqs(p, (depth or 0) + 1) end
        end
        if raw.pq then addQuestWithPrereqs(raw.pq, (depth or 0) + 1) end
        -- Pull in reputation unlockers if quest is rep-gated
        local effMr = raw.mr or (flavor ~= "retail" and FOREVER_MIN_REP_FIXES[qID]) or nil
        if effMr and ds.repUnlockers and ds.repUnlockers[effMr[1]] then
            for _, uqID in ipairs(ds.repUnlockers[effMr[1]]) do
                addQuestWithPrereqs(uqID, (depth or 0) + 1)
            end
        end
    end

    local useFull = options.fullGraph == true
    local configMode = CR.Config and CR.Config.Get and CR.Config:Get("mode")
    local configPreset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset")
    local dungeonID = options.dungeonID or (configMode == "dungeon_prep" and CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID"))
    if not useFull and configMode == "auto" and (configPreset == "completionist" or configPreset == "reputation" or configPreset == "dungeons") then
        useFull = true
    end

    if useFull then
        for qID, raw in pairs(ds.quests) do
            wanted[qID] = true
        end
    else
        -- Scope fast working set: dungeon quests, current zone, explicit zones, active quest log, and targets (+ transitive prereqs & rep unlockers)
        if dungeonID and ds.dungeons and ds.dungeons[dungeonID] then
            for _, qID in ipairs(ds.dungeons[dungeonID].q or {}) do
                addQuestWithPrereqs(qID, 0)
            end
        end
        local zones = {}
        if options.zones then
            for _, z in ipairs(options.zones) do zones[z] = true end
        elseif snapshot and snapshot.position and snapshot.position.uiMapID then
            zones[snapshot.position.uiMapID] = true
        end
        local prefZoneID = options.preferredStartZoneID
            or (CR.Config and CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone())
            or nil
        if type(prefZoneID) == "number" and prefZoneID > 0 then
            zones[prefZoneID] = true
            local bcIdx = EnsureBreadcrumbsByTargetZone(ds)
            for _, bcID in ipairs(bcIdx[prefZoneID] or {}) do
                addQuestWithPrereqs(bcID, 0)
            end
        end
        for z in pairs(zones) do
            for _, qID in ipairs((ds.byZone and ds.byZone[z]) or {}) do
                addQuestWithPrereqs(qID, 0)
            end
        end
        for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
            addQuestWithPrereqs(qID, 0)
        end
        for _, qID in ipairs(options.questIDs or (CR.Config and CR.Config.GetTargetQuests and CR.Config:GetTargetQuests()) or {}) do
            addQuestWithPrereqs(qID, 0)
        end
        local localEligibleCount = 0
        if next(wanted) then
            local pLevel = (snapshot and snapshot.level) or 1
            for qID in pairs(wanted) do
                local raw = ds.quests[qID]
                if raw and not raw.rp and not raw.ev and not raw.d and not raw.hd
                    and (raw.ml or 1) <= pLevel
                    and (raw.ql or raw.ml or 1) >= (pLevel - 7)
                    and (raw.ql or raw.ml or 1) <= (pLevel + 5)
                    and not (CR.IsQuestCompleted and CR.IsQuestCompleted(qID, snapshot))
                then
                    localEligibleCount = localEligibleCount + 1
                    if localEligibleCount >= 5 then break end
                end
            end
        end
        if not next(wanted) or localEligibleCount < 5 then
            local pLevel = (snapshot and snapshot.level) or 1
            local curMapID = snapshot and snapshot.position and snapshot.position.uiMapID
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            local curInst = (snapshot and snapshot.position and snapshot.position.instanceID)
                or (curMapID and net and net:GetInstanceForMap(curMapID))
            if curInst ~= nil and net and type(ds.byZone) == "table" then
                for z, zQuests in pairs(ds.byZone) do
                    if net:GetInstanceForMap(z) == curInst then
                        for _, qID in ipairs(zQuests) do
                            local raw = ds.quests[qID]
                            if raw and not raw.rp and not raw.ev and not raw.hd
                                and (raw.ml or 1) <= pLevel
                                and (raw.ql or raw.ml or 1) >= (pLevel - 7)
                                and (raw.ql or raw.ml or 1) <= (pLevel + 5)
                            then
                                addQuestWithPrereqs(qID, 0)
                            end
                        end
                    end
                end
            end
            if not next(wanted) then
                for qID in pairs(ds.quests) do wanted[qID] = true end
            end
        end
        -- Always pull eligible active-window class quests across zones/hubs for player's class
        local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
        local qdb = CR.Providers and CR.Providers.QuestieDB
        local classBit = snapshot and snapshot.classFile and qdb and qdb:GetClassMask(snapshot.classFile)
        if cqp and cqp:IsEnabled() and classBit then
            local byClass = EnsureClassIndex(ds)
            for _, qID in ipairs(byClass[classBit] or {}) do
                local raw = ds.quests[qID]
                if raw and cqp:ShouldIncludeInGraph(raw, snapshot, nil, qID) then
                    addQuestWithPrereqs(qID, 0)
                end
            end
        end
        -- Pull eligible active-window profession & specialization quests for player's trained professions
        local pp = CR.Solver and CR.Solver.ProfessionPlanner
        if pp and pp:IsEnabled() and snapshot then
            if type(snapshot.skills) == "table" then
                local bySkill = EnsureSkillIndex(ds)
                for sid in pairs(pp.PROFESSIONS or {}) do
                    local rank = snapshot.skills[sid] or snapshot.skills[pp.PROFESSIONS[sid].name]
                    if type(rank) == "number" and rank > 0 then
                        for _, qID in ipairs(bySkill[sid] or {}) do
                            local raw = ds.quests[qID]
                            if raw and pp:ShouldIncludeInGraph(raw, snapshot, nil, qID) then
                                addQuestWithPrereqs(qID, 0)
                            end
                        end
                    end
                end
            end
            if (snapshot.level or 1) <= 25 and type(pp.STARTER_NO_SKILL_QUEST_IDS) == "table" then
                for _, qID in ipairs(pp.STARTER_NO_SKILL_QUEST_IDS) do
                    local raw = ds.quests[qID]
                    if raw and pp:ShouldIncludeInGraph(raw, snapshot, nil, qID) then
                        addQuestWithPrereqs(qID, 0)
                    end
                end
            end
        end
    end

    local expandedCache = ds._expandedCache
    if not expandedCache then
        expandedCache = {}
        ds._expandedCache = expandedCache
        ds._expandedCacheCount = 0
    end

    local records = {}
    for qID in pairs(wanted) do
        local rec = expandedCache[qID]
        if not rec then
            local raw = ds.quests[qID]
            if raw then
                rec = ExpandQuest(qID, raw, ds, flavor)
                rec._immutable = true
                ds._expandedCacheCount = (ds._expandedCacheCount or 0) + 1
                if ds._expandedCacheCount > 1500 then
                    for k in pairs(expandedCache) do expandedCache[k] = nil end
                    ds._expandedCacheCount = 1
                end
                expandedCache[qID] = rec
            end
        end
        if rec then
            records[qID] = rec
        end
    end
    return records
end

CR.Providers.Registry:Register(Provider)
