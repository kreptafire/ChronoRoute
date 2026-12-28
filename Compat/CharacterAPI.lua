-- Live character snapshot normalization across Classic/Forever and Retail.
local _, CR = ...
CR = CR or _G.ChronoRoute

local CharacterAPI = {}
CR.Compat.CharacterAPI = CharacterAPI

local IsSafeNumber = CR.IsSafeNumber

function CharacterAPI:InvalidateReputations()
    self._cachedReps = nil
end

function CharacterAPI:InvalidateSkills()
    self._cachedSkills = nil
    self._cachedSkillCaps = nil
end

CharacterAPI.TRACKED_REP_FACTIONS = {
    576,  -- Timbermaw Hold
    2747, -- Barkskin Burrow
}

CharacterAPI.FACTION_NAMES = {
    [21]   = "Booty Bay",
    [47]   = "Ironforge",
    [54]   = "Gnomeregan Exiles",
    [59]   = "Thorium Brotherhood",
    [67]   = "Horde",
    [68]   = "Undercity",
    [69]   = "Darnassus",
    [72]   = "Stormwind",
    [76]   = "Orgrimmar",
    [81]   = "Thunder Bluff",
    [87]   = "Bloodsail Buccaneers",
    [92]   = "Gelkis Clan Centaur",
    [93]   = "Magram Clan Centaur",
    [169]  = "Steamwheedle Cartel",
    [270]  = "Zandalar Tribe",
    [349]  = "Ravenholdt",
    [369]  = "Gadgetzan",
    [469]  = "Alliance",
    [470]  = "Ratchet",
    [471]  = "Wildhammer Clan",
    [509]  = "The League of Arathor",
    [510]  = "The Defilers",
    [529]  = "Argent Dawn",
    [530]  = "Darkspear Trolls",
    [576]  = "Timbermaw Hold",
    [577]  = "Everlook",
    [589]  = "Wintersaber Trainers",
    [609]  = "Cenarion Circle",
    [729]  = "Frostwolf Clan",
    [730]  = "Stormpike Guard",
    [749]  = "Hydraxian Waterlords",
    [809]  = "Shen'dralar",
    [889]  = "Warsong Outriders",
    [890]  = "Silverwing Sentinels",
    [909]  = "Darkmoon Faire",
    [910]  = "Brood of Nozdormu",
    [2740] = "Kirin Tor",
    [2747] = "Barkskin Burrow",
    [2787] = "Silvermoon Remnant",
}

CharacterAPI.FACTION_SIDES = {
    [47]  = "Alliance",
    [54]  = "Alliance",
    [69]  = "Alliance",
    [72]  = "Alliance",
    [469] = "Alliance",
    [471] = "Alliance",
    [509] = "Alliance",
    [589] = "Alliance",
    [730] = "Alliance",
    [890] = "Alliance",
    [67]  = "Horde",
    [68]  = "Horde",
    [76]  = "Horde",
    [81]  = "Horde",
    [510] = "Horde",
    [530] = "Horde",
    [729] = "Horde",
    [889] = "Horde",
}

function CharacterAPI:GetAllKnownFactions()
    local out = {}
    if _G.C_Reputation and type(_G.C_Reputation.GetNumFactions) == "function"
        and type(_G.C_Reputation.GetFactionDataByIndex) == "function"
    then
        local num = _G.C_Reputation.GetNumFactions() or 0
        for i = 1, num do
            local okD, data = pcall(_G.C_Reputation.GetFactionDataByIndex, i)
            if okD and type(data) == "table" and type(data.factionID) == "number" and data.factionID > 0 then
                if not data.isHeader or data.isHeaderWithRep then
                    out[data.factionID] = {
                        factionID = data.factionID,
                        name = (type(data.name) == "string" and data.name ~= "") and data.name or self:GetFactionName(data.factionID),
                        standing = tonumber(data.currentStanding) or 0,
                        reaction = tonumber(data.reaction) or 4,
                        isLive = true,
                    }
                end
            end
        end
    elseif type(_G.GetNumFactions) == "function" and type(_G.GetFactionInfo) == "function" then
        local num = _G.GetNumFactions() or 0
        for i = 1, num do
            local okD, name, _, standingId, _, _, earnedValue, _, _, isHeader, _, hasRep, _, _, factionID = pcall(_G.GetFactionInfo, i)
            if okD and type(factionID) == "number" and factionID > 0 then
                if not isHeader or hasRep then
                    out[factionID] = {
                        factionID = factionID,
                        name = (type(name) == "string" and name ~= "") and name or self:GetFactionName(factionID),
                        standing = tonumber(earnedValue) or 0,
                        reaction = tonumber(standingId) or 4,
                        isLive = true,
                    }
                end
            end
        end
    end
    return out
end

function CharacterAPI:GetFactionName(factionID)
    local fid = tonumber(factionID)
    if not fid or fid <= 0 then return "Unknown Faction" end
    if _G.C_Reputation and type(_G.C_Reputation.GetFactionDataByID) == "function" then
        local okD, data = pcall(_G.C_Reputation.GetFactionDataByID, fid)
        if okD and type(data) == "table" and type(data.name) == "string" and data.name ~= "" then
            return data.name
        end
    elseif type(_G.GetFactionInfoByID) == "function" then
        local okD, name = pcall(_G.GetFactionInfoByID, fid)
        if okD and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return self.FACTION_NAMES[fid] or ("Faction " .. tostring(fid))
end

function CharacterAPI:GetStandingLabel(standing)
    local v = tonumber(standing) or 0
    if v >= 42000 then return "Exalted" end
    if v >= 21000 then return "Revered" end
    if v >= 9000 then return "Honored" end
    if v >= 3000 then return "Friendly" end
    if v >= 0 then return "Neutral" end
    if v >= -3000 then return "Unfriendly" end
    if v >= -6000 then return "Hostile" end
    return "Hated"
end

function CharacterAPI:GetReputations()
    if self._cachedReps then
        return self._cachedReps
    end
    local reps = {}
    local hasAPI = false
    if _G.C_Reputation and type(_G.C_Reputation.GetNumFactions) == "function"
        and type(_G.C_Reputation.GetFactionDataByIndex) == "function"
    then
        hasAPI = true
        local num = _G.C_Reputation.GetNumFactions() or 0
        for i = 1, num do
            local data = _G.C_Reputation.GetFactionDataByIndex(i)
            if data and type(data.factionID) == "number" and data.factionID > 0 then
                reps[data.factionID] = data.currentStanding or 0
            end
        end
    elseif type(_G.GetNumFactions) == "function" and type(_G.GetFactionInfo) == "function" then
        hasAPI = true
        local num = _G.GetNumFactions() or 0
        for i = 1, num do
            local _, _, _, _, _, earnedValue, _, _, isHeader, _, _, _, _, factionID = _G.GetFactionInfo(i)
            if not isHeader and type(factionID) == "number" and factionID > 0 then
                reps[factionID] = earnedValue or 0
            end
        end
    end
    if hasAPI then
        for _, fid in ipairs(self.TRACKED_REP_FACTIONS) do
            if reps[fid] == nil then
                if _G.C_Reputation and type(_G.C_Reputation.GetFactionDataByID) == "function" then
                    local okD, data = pcall(_G.C_Reputation.GetFactionDataByID, fid)
                    if okD and type(data) == "table" and (data.reaction or 0) > 0 and type(data.currentStanding) == "number" then
                        reps[fid] = data.currentStanding
                    end
                elseif type(_G.GetFactionInfoByID) == "function" then
                    local okD, _, _, standingId, _, _, earnedValue = pcall(_G.GetFactionInfoByID, fid)
                    if okD and type(standingId) == "number" and standingId > 0 and type(earnedValue) == "number" then
                        reps[fid] = earnedValue
                    end
                end
            end
        end
        self._cachedReps = reps
    end
    return reps
end

CharacterAPI.PROFESSION_NAME_TO_ID = {
    ["First Aid"] = 129,
    ["Blacksmithing"] = 164,
    ["Leatherworking"] = 165,
    ["Alchemy"] = 171,
    ["Herbalism"] = 182,
    ["Cooking"] = 185,
    ["Mining"] = 186,
    ["Tailoring"] = 197,
    ["Engineering"] = 202,
    ["Enchanting"] = 333,
    ["Fishing"] = 356,
    ["Skinning"] = 393,
    ["Jewelcrafting"] = 755,
    ["Inscription"] = 773,
}

CharacterAPI.PROFESSION_LOWER_TO_ID = {
    ["camping"] = "Camping",
}
for pName, pID in pairs(CharacterAPI.PROFESSION_NAME_TO_ID) do
    CharacterAPI.PROFESSION_LOWER_TO_ID[pName:lower()] = pID
end

function CharacterAPI:GetSkills()
    if self._cachedSkills then
        return self._cachedSkills, self._cachedSkillCaps or {}
    end
    local skills = {}
    local skillCaps = {}
    local hasData = false
    local function recordSkill(name, rank, maxRank, extraID)
        if type(name) ~= "string" or name == "" then return end
        hasData = true
        local numRank = tonumber(rank) or 0
        local numMax = tonumber(maxRank) or 0
        local prev = skills[name]
        if prev == nil or numRank > prev then
            skills[name] = numRank
            skills[name:lower()] = numRank
        end
        if numMax > 0 and (skillCaps[name] == nil or numMax > skillCaps[name]) then
            skillCaps[name] = numMax
            skillCaps[name:lower()] = numMax
        end
        local sid = (type(extraID) == "number" and extraID > 0 and extraID)
            or self.PROFESSION_NAME_TO_ID[name]
            or self.PROFESSION_LOWER_TO_ID[name:lower()]
        if sid and sid ~= name then
            local prevS = skills[sid]
            if prevS == nil or numRank > prevS then
                skills[sid] = numRank
            end
            if numMax > 0 and (skillCaps[sid] == nil or numMax > skillCaps[sid]) then
                skillCaps[sid] = numMax
            end
        end
    end
    if type(_G.GetNumSkillLines) == "function" and type(_G.GetSkillLineInfo) == "function" then
        local num = _G.GetNumSkillLines() or 0
        for i = 1, num do
            local name, isHeader, _, rank, _, _, maxRank, _, _, _, _, _, extraID = _G.GetSkillLineInfo(i)
            if not isHeader and type(name) == "string" and name ~= "" then
                recordSkill(name, rank, maxRank, extraID)
            end
        end
    end
    if type(_G.GetProfessions) == "function" and type(_G.GetProfessionInfo) == "function" then
        local nSlots = select("#", _G.GetProfessions())
        local slots = { _G.GetProfessions() }
        for slot = 1, math.max(6, nSlots) do
            local idx = slots[slot]
            if type(idx) == "number" then
                local ok, name, _, skillLevel, maxSkillLevel, _, _, skillLine = pcall(_G.GetProfessionInfo, idx)
                if ok and type(name) == "string" and name ~= "" then
                    recordSkill(name, skillLevel, maxSkillLevel, skillLine)
                end
            end
        end
    end
    if hasData then
        self._cachedSkills = skills
        self._cachedSkillCaps = skillCaps
    end
    return skills, skillCaps
end

function CharacterAPI:GetFreeBagSlots()
    local getFree = (_G.C_Container and _G.C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    if type(getFree) ~= "function" then return nil end
    local maxBag = _G.NUM_BAG_SLOTS or 4
    local free = 0
    for bag = 0, maxBag do
        local slots, bagType = getFree(bag)
        if type(slots) == "number" and (bagType == nil or bagType == 0) then
            free = free + slots
        end
    end
    return free
end

function CharacterAPI:GetTrashInfo()
    local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    if type(getNumSlots) ~= "function" then return 0 end
    local cInfo = _G.C_Container and _G.C_Container.GetContainerItemInfo
    local legInfo = _G.GetContainerItemInfo
    local maxBag = _G.NUM_BAG_SLOTS or 4
    local trashCount = 0
    for bag = 0, maxBag do
        local okN, numSlots = pcall(getNumSlots, bag)
        if okN and IsSafeNumber(numSlots) and numSlots > 0 then
            for slot = 1, numSlots do
                local quality, noValue
                if type(cInfo) == "function" then
                    local okI, info = pcall(cInfo, bag, slot)
                    if okI and type(info) == "table" then
                        quality = info.quality
                        noValue = info.hasNoValue
                    end
                elseif type(legInfo) == "function" then
                    local okI, _, _, _, q, _, _, _, _, nv = pcall(legInfo, bag, slot)
                    if okI then
                        quality = q
                        noValue = nv
                    end
                end
                if IsSafeNumber(quality) and quality == 0 and not noValue then
                    trashCount = trashCount + 1
                end
            end
        end
    end
    return trashCount
end

function CharacterAPI:GetDurabilityInfo()
    if type(_G.GetInventoryItemDurability) ~= "function" then
        return 100, 0
    end
    local lowestPct = 100
    local damagedSlots = 0
    for slot = 1, 18 do
        local ok, cur, max = pcall(_G.GetInventoryItemDurability, slot)
        if ok and IsSafeNumber(cur) and IsSafeNumber(max) and max > 0 then
            if cur < max then
                damagedSlots = damagedSlots + 1
                local pct = math.floor((cur / max) * 100 + 0.5)
                if pct < lowestPct then
                    lowestPct = pct
                end
            end
        end
    end
    return lowestPct, damagedSlots
end

function CharacterAPI:GetPosition()
    local rawMapID = _G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetBestMapForUnit("player")
    local safeMapID = IsSafeNumber(rawMapID) and rawMapID or nil
    local mapX, mapY
    if safeMapID and _G.C_Map and _G.C_Map.GetPlayerMapPosition then
        local ok, vec = pcall(_G.C_Map.GetPlayerMapPosition, safeMapID, "player")
        if ok and vec and vec.GetXY then
            local okXY, px, py = pcall(vec.GetXY, vec)
            if okXY and IsSafeNumber(px) and IsSafeNumber(py) then
                mapX = px * 100
                mapY = py * 100
            end
        end
    end

    local safeWy, safeWx, safeWz, safeInst
    if _G.UnitPosition then
        local okPos, wy, wx, wz, instanceID = pcall(_G.UnitPosition, "player")
        if okPos and IsSafeNumber(wy) and IsSafeNumber(wx) then
            safeWy, safeWx = wy, wx
            if IsSafeNumber(wz) and math.abs(wz) > 1e-4 then
                safeWz = wz
            end
            safeInst = IsSafeNumber(instanceID) and instanceID or 1
        elseif okPos and IsSafeNumber(instanceID) then
            safeInst = instanceID
        end
    end

    if safeWy and safeWx then
        if not safeMapID and self._lastSafePos and self._lastSafePos.uiMapID
            and (self._lastSafePos.instanceID or 1) == (safeInst or 1)
            and type(self._lastSafePos.x) == "number" and type(self._lastSafePos.y) == "number"
        then
            local dx = safeWy - self._lastSafePos.x
            local dy = safeWx - self._lastSafePos.y
            if (dx * dx + dy * dy) <= (250 * 250) then
                safeMapID = self._lastSafePos.uiMapID
            end
        end
        local pos = {
            uiMapID = safeMapID,
            instanceID = safeInst or 1,
            x = safeWy,
            y = safeWx,
            z = safeWz,
            mapX = mapX,
            mapY = mapY,
        }
        self._lastSafePos = pos
        return pos
    elseif mapX and mapY and safeMapID then
        local pos = {
            uiMapID = safeMapID,
            instanceID = safeInst or 1,
            x = mapX,
            y = mapY,
            mapX = mapX,
            mapY = mapY,
            coordSpace = "map",
        }
        self._lastSafePos = pos
        return pos
    end

    return self._lastSafePos
end

local TRACKED_TRAVEL_SPELLS = {
    3561, 3562, 3565, 3567, 3563, 3566, 49359, 49358, -- Mage teleports (Capitals + Theramore/Stonard)
    32271, 32272, 33690, 35715, 53140, -- Exodar/Silvermoon/Shattrath/Dalaran teleports
    18960, -- Druid Teleport: Moonglade
    193753, -- Druid Dreamwalk
    50977, -- Death Knight Death Gate
    126892, -- Monk Zen Pilgrimage
    556,   -- Shaman Astral Recall
}

function CharacterAPI:GetReadyTeleportItems()
    local ready = {}
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local itemTPs = net and net.ITEM_TELEPORTS
    if type(itemTPs) ~= "table" then
        return ready
    end
    local getCount = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
    if type(getCount) ~= "function" then
        return ready
    end
    local getCD = (_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown
    local now = _G.GetTime and _G.GetTime() or 0
    for _, tp in ipairs(itemTPs) do
        local itemID = tp and tp.itemID
        if itemID then
            local okCnt, count = pcall(getCount, itemID)
            if okCnt and IsSafeNumber(count) and count > 0 then
                local isReady = true
                if type(getCD) == "function" then
                    local okCD, start, duration = pcall(getCD, itemID)
                    if okCD and IsSafeNumber(start) and IsSafeNumber(duration) and duration > 1.5 and start > 0 and IsSafeNumber(now) then
                        if (start + duration) > now then
                            isReady = false
                        end
                    end
                end
                if isReady then
                    ready[itemID] = true
                end
            end
        end
    end
    return ready
end

local function IsSpellKnownCompat(spellID)
    if _G.C_SpellBook and type(_G.C_SpellBook.IsSpellKnown) == "function" then
        local ok, res = pcall(_G.C_SpellBook.IsSpellKnown, spellID)
        if ok and res ~= nil then return res == true end
    end
    if type(_G.IsPlayerSpell) == "function" then
        local ok, res = pcall(_G.IsPlayerSpell, spellID)
        if ok and res == true then return true end
    end
    if type(_G.IsSpellKnown) == "function" then
        local ok, res = pcall(_G.IsSpellKnown, spellID)
        if ok and res == true then return true end
    end
    return false
end

local APPRENTICE_RIDING_SPELLS = { 33388, 13819, 34769, 5784 }
local JOURNEYMAN_RIDING_SPELLS = { 33391, 34090, 34091, 90265, 23214, 34767, 23161 }
local CLASSIC_RIDING_SKILLS = {
    "Horse Riding", "Ram Riding", "Tiger Riding", "Mechanostrider Piloting",
    "Wolf Riding", "Raptor Riding", "Undead Horsemanship", "Kodo Riding",
}

function CharacterAPI:GetTravelSpeedYPS(level, classFile, flavor, skills)
    local hasSpellAPI = (_G.C_SpellBook and type(_G.C_SpellBook.IsSpellKnown) == "function")
        or type(_G.IsPlayerSpell) == "function"
        or type(_G.IsSpellKnown) == "function"
    local hasMountAPI = type(_G.IsMounted) == "function" and type(_G.GetUnitSpeed) == "function"
    local hasSkillData = type(skills) == "table" and next(skills) ~= nil
    local charDb = CR.Config and CR.Config.charDb
    local obsSpeed = charDb and tonumber(charDb.observedMountSpeedYPS) or nil
    if not hasSpellAPI and not hasMountAPI and not hasSkillData and not obsSpeed then
        return nil
    end

    local bestYps = 7.0
    if IsSpellKnownCompat(783) or IsSpellKnownCompat(2645) then
        bestYps = math.max(bestYps, 9.8)
    end
    if IsSpellKnownCompat(5118) or IsSpellKnownCompat(13159) then
        bestYps = math.max(bestYps, 9.1)
    end

    local ridingSkill = type(skills) == "table" and (tonumber(skills["Riding"]) or tonumber(skills[762]) or 0) or 0
    if ridingSkill >= 75 then
        bestYps = math.max(bestYps, 11.2)
    end
    if ridingSkill >= 150 then
        bestYps = math.max(bestYps, 14.0)
    end
    if type(skills) == "table" then
        for _, skName in ipairs(CLASSIC_RIDING_SKILLS) do
            if (tonumber(skills[skName]) or 0) >= 1 then
                bestYps = math.max(bestYps, 11.2)
                break
            end
        end
    end
    for _, spID in ipairs(APPRENTICE_RIDING_SPELLS) do
        if IsSpellKnownCompat(spID) then
            bestYps = math.max(bestYps, 11.2)
            break
        end
    end
    for _, spID in ipairs(JOURNEYMAN_RIDING_SPELLS) do
        if IsSpellKnownCompat(spID) then
            bestYps = math.max(bestYps, 14.0)
            break
        end
    end

    if type(_G.IsMounted) == "function" and _G.IsMounted() == true and type(_G.GetUnitSpeed) == "function" then
        local okSp, _, runSp = pcall(_G.GetUnitSpeed, "player")
        if okSp and IsSafeNumber(runSp) and runSp >= 10.5 and runSp <= 18.0 then
            if charDb then
                charDb.observedMountSpeedYPS = math.max(tonumber(charDb.observedMountSpeedYPS) or 0, runSp)
            end
            bestYps = math.max(bestYps, runSp)
        end
    end
    if obsSpeed and obsSpeed >= 10.5 and obsSpeed <= 18.0 then
        bestYps = math.max(bestYps, obsSpeed)
    end
    return bestYps
end

local function IsSpellUsableOrOOM(spellID)
    local fn = (_G.C_Spell and type(_G.C_Spell.IsSpellUsable) == "function" and _G.C_Spell.IsSpellUsable)
        or (type(_G.IsUsableSpell) == "function" and _G.IsUsableSpell)
        or nil
    if not fn then
        return true
    end
    local ok, usable, nomana = pcall(fn, spellID)
    if not ok then
        return true
    end
    return (usable == true) or (nomana == true)
end

function CharacterAPI:GetWaterTravelProfile(classFile, flavor, travelSpeedYPS)
    local canWaterWalk = (IsSpellKnownCompat(546) and IsSpellUsableOrOOM(546))
        or (IsSpellKnownCompat(3714) and IsSpellUsableOrOOM(3714))
        or false
    local hasAquaticForm = IsSpellKnownCompat(1066)
        or (classFile == "DRUID" and flavor == "retail" and IsSpellKnownCompat(783))
        or false
    local waterSwimFactor = nil
    if canWaterWalk then
        waterSwimFactor = 1.0
    elseif hasAquaticForm then
        local landSpeed = (type(travelSpeedYPS) == "number" and travelSpeedYPS > 1) and travelSpeedYPS or 11.2
        local aquaticSpeed = (flavor == "retail") and 9.45 or 7.08
        waterSwimFactor = math.max(1.0, math.floor((landSpeed / aquaticSpeed) * 100 + 0.5) / 100)
    end
    return canWaterWalk, hasAquaticForm, waterSwimFactor
end

function CharacterAPI:InvalidateSpells()
    self._cachedSpellProfile = nil
end

function CharacterAPI:GetCachedSpellProfile(level, classFile, flavor, skills)
    local ridingSkill = type(skills) == "table" and (tonumber(skills["Riding"]) or tonumber(skills[762]) or 0) or 0
    local cached = self._cachedSpellProfile
    if cached
        and cached.level == level
        and cached.classFile == classFile
        and cached.flavor == flavor
        and cached.ridingSkill == ridingSkill
        and cached.isSpellKnownRef == _G.IsSpellKnown
        and cached.cSpellKnownRef == (_G.C_SpellBook and _G.C_SpellBook.IsSpellKnown)
    then
        return cached
    end
    local knownSpells = {}
    for _, spellID in ipairs(TRACKED_TRAVEL_SPELLS) do
        if IsSpellKnownCompat(spellID) then
            knownSpells[spellID] = true
        end
    end
    local baseSpeed = self:GetTravelSpeedYPS(level, classFile, flavor, skills)
    local canWaterWalk, hasAquaticForm, waterSwimFactor = self:GetWaterTravelProfile(classFile, flavor, baseSpeed)
    local prof = {
        level = level,
        classFile = classFile,
        flavor = flavor,
        ridingSkill = ridingSkill,
        isSpellKnownRef = _G.IsSpellKnown,
        cSpellKnownRef = (_G.C_SpellBook and _G.C_SpellBook.IsSpellKnown),
        knownSpells = knownSpells,
        baseSpeed = baseSpeed,
        canWaterWalk = canWaterWalk,
        hasAquaticForm = hasAquaticForm,
        waterSwimFactor = waterSwimFactor,
    }
    self._cachedSpellProfile = prof
    return prof
end

function CharacterAPI:GetHearthstoneCooldown()
    local flavor = CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()
    local defaultDur = (flavor == "retail") and 1800 or 3600
    local getCD = (_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown
    local hsReady, hsRem, hsDur = true, 0, defaultDur
    if type(getCD) == "function" then
        local ok, start, duration = pcall(getCD, 6948)
        if ok and IsSafeNumber(start) and IsSafeNumber(duration) and duration > 10 then
            hsDur = duration
            if start > 0 then
                local now = _G.GetTime and _G.GetTime() or 0
                if IsSafeNumber(now) and (start + duration) > now then
                    hsReady = false
                    hsRem = math.max(0, (start + duration) - now)
                end
            end
        end
    end

    if not hsReady and IsSpellKnownCompat(556) then
        local arReady, arRem, arDur = false, math.huge, 900
        if _G.C_Spell and type(_G.C_Spell.GetSpellCooldown) == "function" then
            local ok, info = pcall(_G.C_Spell.GetSpellCooldown, 556)
            if ok and type(info) == "table" and IsSafeNumber(info.duration) then
                if info.duration > 10 and IsSafeNumber(info.startTime) and info.startTime > 0 then
                    arDur = info.duration
                    local now = _G.GetTime and _G.GetTime() or 0
                    if IsSafeNumber(now) and (info.startTime + info.duration) > now then
                        arRem = math.max(0, (info.startTime + info.duration) - now)
                    else
                        arReady, arRem = true, 0
                    end
                else
                    arReady, arRem = true, 0
                end
            end
        elseif type(_G.GetSpellCooldown) == "function" then
            local ok, start, duration = pcall(_G.GetSpellCooldown, 556)
            if ok and IsSafeNumber(duration) then
                if duration > 10 and IsSafeNumber(start) and start > 0 then
                    arDur = duration
                    local now = _G.GetTime and _G.GetTime() or 0
                    if IsSafeNumber(now) and (start + duration) > now then
                        arRem = math.max(0, (start + duration) - now)
                    else
                        arReady, arRem = true, 0
                    end
                else
                    arReady, arRem = true, 0
                end
            end
        end
        if arReady or arRem < hsRem then
            return arReady, arRem, arDur, "spell", 556
        end
    end

    return hsReady, hsRem, hsDur, "item", 6948
end

function CharacterAPI:GetHearthstoneReady()
    local ready = self:GetHearthstoneCooldown()
    return ready
end

function CharacterAPI:GetCorpsePosition(uiMapID, playerPos)
    local deathPos = self._lastDeathPos
        or (CR.Config and CR.Config.charDb and CR.Config.charDb.lastDeathPos)
        or nil
    local di = _G.C_DeathInfo
    if di and type(di.GetCorpseMapPosition) == "function" then
        local candidates = {}
        local seen = {}
        local function addCand(m)
            if IsSafeNumber(m) and m > 0 and not seen[m] then
                seen[m] = true
                candidates[#candidates + 1] = m
            end
        end
        addCand(uiMapID)
        addCand(self._lastAliveMapID)
        addCand(deathPos and deathPos.uiMapID)
        if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
            for i = 1, #candidates do
                local okI, info = pcall(_G.C_Map.GetMapInfo, candidates[i])
                if okI and type(info) == "table" and IsSafeNumber(info.parentMapID) then
                    addCand(info.parentMapID)
                end
            end
        end

        for _, candMapID in ipairs(candidates) do
            local ok, vec = pcall(di.GetCorpseMapPosition, candMapID)
            if ok and vec and type(vec.GetXY) == "function" then
                local okXY, cx, cy = pcall(vec.GetXY, vec)
                if okXY and IsSafeNumber(cx) and IsSafeNumber(cy) and (cx > 0 or cy > 0) then
                    local net = CR.Navigation and CR.Navigation.TravelNetwork
                    local instID = nil
                    if playerPos and playerPos.uiMapID == candMapID and IsSafeNumber(playerPos.instanceID) then
                        instID = playerPos.instanceID
                    elseif deathPos and deathPos.uiMapID == candMapID and IsSafeNumber(deathPos.instanceID) then
                        instID = deathPos.instanceID
                    else
                        instID = (net and net.GetInstanceForMap and net:GetInstanceForMap(candMapID))
                            or (playerPos and playerPos.instanceID)
                            or 1
                    end
                    local out = {
                        uiMapID = candMapID,
                        instanceID = instID,
                        x = cx * 100,
                        y = cy * 100,
                        mapX = cx * 100,
                        mapY = cy * 100,
                        coordSpace = "map",
                    }
                    if deathPos then
                        local matchMap = (deathPos.uiMapID == candMapID)
                        local matchNear = false
                        if not matchMap and deathPos.instanceID == instID and net and net.ToWorldPos then
                            local wd = net:ToWorldPos(deathPos)
                            local wo = net:ToWorldPos(out)
                            if wd and wo and IsSafeNumber(wd.x) and IsSafeNumber(wo.x) then
                                local dx, dy = wd.x - wo.x, wd.y - wo.y
                                matchNear = (dx * dx + dy * dy) <= (60 * 60)
                            end
                        end
                        if matchMap or matchNear then
                            if deathPos.coordSpace ~= "map" and IsSafeNumber(deathPos.x) and IsSafeNumber(deathPos.y) then
                                out.worldX = deathPos.x
                                out.worldY = deathPos.y
                            elseif IsSafeNumber(deathPos.worldX) and IsSafeNumber(deathPos.worldY) then
                                out.worldX = deathPos.worldX
                                out.worldY = deathPos.worldY
                            end
                            if IsSafeNumber(deathPos.z) then out.z = deathPos.z end
                            if type(deathPos.indoors) == "boolean" then out.indoors = deathPos.indoors end
                            if type(deathPos.preferUnderground) == "boolean" then out.preferUnderground = deathPos.preferUnderground end
                            if type(deathPos.subZone) == "string" and deathPos.subZone ~= "" then out.subZone = deathPos.subZone end
                        end
                    end
                    return out
                end
            end
        end
    end

    if deathPos then
        return deathPos
    end
    local popupVisible = _G.StaticPopup_Visible and _G.StaticPopup_Visible("RECOVER_CORPSE") ~= nil
    if (self._corpseInRange == true or popupVisible) and playerPos then
        return playerPos
    end
    return nil
end

function CharacterAPI:GetMaxPlayerLevel(snapshot)
    local flavor = (type(snapshot) == "table" and snapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    if flavor == "forever" or flavor == "vanilla" then
        return 60
    end
    if type(_G.GetMaxPlayerLevel) == "function" then
        local ok, m = pcall(_G.GetMaxPlayerLevel)
        if ok and type(m) == "number" and m > 0 then
            return m
        end
    end
    if flavor == "retail" then
        return 80
    end
    return 90
end

function CharacterAPI:IsMaxLevel(snapshot)
    local pLevel = (type(snapshot) == "table" and tonumber(snapshot.level))
        or (CR.lastSnapshot and tonumber(CR.lastSnapshot.level))
        or (type(_G.UnitLevel) == "function" and tonumber(_G.UnitLevel("player")))
        or 1
    return pLevel >= self:GetMaxPlayerLevel(snapshot)
end

function CharacterAPI:GetCharacterSnapshot()
    local QuestAPI = CR.Compat.QuestAPI
    local Flavor = CR.Compat.Flavor
    local rawLevel = _G.UnitLevel and _G.UnitLevel("player")
    local level = IsSafeNumber(rawLevel) and rawLevel or 1
    local faction = (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance"
    local _, raceFile, raceID = nil, nil, nil
    if _G.UnitRace then _, raceFile, raceID = _G.UnitRace("player") end
    local _, classFile, classID = nil, nil, nil
    if _G.UnitClass then _, classFile, classID = _G.UnitClass("player") end
    local activeQuests, activeCount = QuestAPI:GetActiveQuests()
    activeCount = tonumber(activeCount) or 0
    local logCap = QuestAPI:GetMaxQuestLogCap()
    local pos = self:GetPosition()

    local flavor = Flavor:GetProfile()
    local skills, skillCaps = self:GetSkills()
    if activeQuests and CR.Graph and CR.Graph.LiveCollapse and CR.Graph.LiveCollapse.NormalizeActiveQuestSkillGates then
        CR.Graph.LiveCollapse:NormalizeActiveQuestSkillGates(activeQuests, { skills = skills })
    end
    local spellProf = self:GetCachedSpellProfile(level, classFile, flavor, skills)
    local knownSpells = spellProf.knownSpells

    local charDb = CR.Config and CR.Config.charDb
    local knownFlightNodes = (charDb and charDb.knownFlightNodes) or {}
    local bindLocation = (_G.GetBindLocation and _G.GetBindLocation()) or (charDb and charDb.hearthBindLocation) or nil
    local bindPos = charDb and charDb.hearthBindPos or nil
    if bindPos and bindLocation and charDb and charDb.hearthBindLocation and charDb.hearthBindLocation ~= bindLocation then
        bindPos = nil
    end
    if not bindPos and bindLocation and CR.Automation and CR.Automation.HearthstoneRouting
        and CR.Automation.HearthstoneRouting.ResolveBindPosByName
    then
        bindPos = CR.Automation.HearthstoneRouting:ResolveBindPosByName(bindLocation, faction, Flavor:GetProfile())
    end
    local hsReady, hsRem, hsDur, hsSource, hsID = self:GetHearthstoneCooldown()
    local isDead = (_G.UnitIsDead and _G.UnitIsDead("player") == true) or false
    local isGhost = (_G.UnitIsGhost and _G.UnitIsGhost("player") == true) or false
    local isDeadOrGhost = (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true) or isDead or isGhost
    if not isDeadOrGhost then
        if pos and IsSafeNumber(pos.uiMapID) then
            self._lastAliveMapID = pos.uiMapID
        end
        self._lastDeathPos = nil
        self._lastGraveyardPos = nil
        self._corpseInRange = false
        if CR.Config and CR.Config.charDb and CR.Config.charDb.lastDeathPos ~= nil then
            CR.Config.charDb.lastDeathPos = nil
        end
    elseif isDead and not isGhost and pos then
        if not self._lastDeathPos then
            local copy = {}
            for k, v in pairs(pos) do copy[k] = v end
            local ind = (_G.IsIndoors and _G.IsIndoors() == true) or false
            copy.indoors = ind
            copy.preferUnderground = ind
            if _G.GetSubZoneText then
                local sz = _G.GetSubZoneText()
                if type(sz) == "string" and sz ~= "" then copy.subZone = sz end
            end
            local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
            if not IsSafeNumber(copy.z) and tp and tp.GetTrackedPlayerZ then
                local net = CR.Navigation and CR.Navigation.TravelNetwork
                local wp = (net and net.ToWorldPos and net:ToWorldPos(copy)) or copy
                local dz = tp:GetTrackedPlayerZ(wp, (wp and wp.instanceID) or copy.instanceID or 1)
                if IsSafeNumber(dz) then copy.z = dz end
            end
            self._lastDeathPos = copy
            if CR.Config and CR.Config.charDb then
                CR.Config.charDb.lastDeathPos = copy
            end
        end
    end
    local corpsePos = isGhost and self:GetCorpsePosition(pos and pos.uiMapID, pos) or nil
    local corpseInRange = (isGhost and ((self._corpseInRange == true) or (_G.StaticPopup_Visible and _G.StaticPopup_Visible("RECOVER_CORPSE") ~= nil))) or false
    local graveyardPos = isGhost and self._lastGraveyardPos or nil
    local trashCount = self:GetTrashInfo()
    local lowestDurability, damagedSlots = self:GetDurabilityInfo()
    local vr = CR.Automation and CR.Automation.VendorRouting
    local ahSummary = nil
    local inCombatNow = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    local nowT = (_G.GetTime and _G.GetTime()) or 0
    local bagRev = CR.EventBus and CR.EventBus._bagScanRev or 0
    if inCombatNow then
        ahSummary = CR.lastSnapshot and CR.lastSnapshot.ahSummary or nil
    elseif self._lastAHSummary ~= nil and self._lastAHSummaryRev == bagRev then
        ahSummary = self._lastAHSummary
    elseif self._lastAHSummary ~= nil
        and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive == true
        and _G.C_Timer and type(_G.C_Timer.After) == "function"
    then
        ahSummary = self._lastAHSummary
        if not self._ahScanTimerPending and vr and vr.ScanBagsForAuctionItems then
            self._ahScanTimerPending = true
            _G.C_Timer.After(0.15, function()
                self._ahScanTimerPending = nil
                if _G.InCombatLockdown and _G.InCombatLockdown() == true then return end
                local curBagRev = CR.EventBus and CR.EventBus._bagScanRev or 0
                local curVr = CR.Automation and CR.Automation.VendorRouting
                if curVr and curVr.ScanBagsForAuctionItems then
                    local nextSum = curVr:ScanBagsForAuctionItems()
                    self._lastAHSummary = nextSum
                    self._lastAHSummaryRev = curBagRev
                    self._lastAHScanAt = (_G.GetTime and _G.GetTime()) or 0
                    if CR.lastSnapshot then
                        CR.lastSnapshot.ahSummary = nextSum
                    end
                end
            end)
        end
    elseif vr and vr.ScanBagsForAuctionItems then
        ahSummary = vr:ScanBagsForAuctionItems()
        self._lastAHSummary = ahSummary
        self._lastAHSummaryRev = bagRev
        self._lastAHScanAt = nowT
    end
    local readyTeleportItems = self:GetReadyTeleportItems()
    local inGroup = ((_G.IsInGroup and _G.IsInGroup() == true)
        or (_G.GetNumGroupMembers and (_G.GetNumGroupMembers() or 0) > 1)) == true
    local rawXP = _G.UnitXP and _G.UnitXP("player")
    local rawXPMax = _G.UnitXPMax and _G.UnitXPMax("player")
    local xp = IsSafeNumber(rawXP) and rawXP or nil
    local xpMax = (IsSafeNumber(rawXPMax) and rawXPMax > 0) and rawXPMax or nil
    local xpPct = (xp and xpMax) and math.min(1, math.max(0, xp / xpMax)) or 0
    local inInst, instType = nil, nil
    if type(_G.IsInInstance) == "function" then
        local okI, a, b = pcall(_G.IsInInstance)
        if okI then inInst, instType = a, b end
    end
    local inDungeonInstance = (inInst == true and (instType == "party" or instType == "raid")) == true
    local instanceName = nil
    local instanceID = nil
    if inDungeonInstance then
        if type(_G.GetInstanceInfo) == "function" then
            local okN, name, _, _, _, _, _, _, instID = pcall(_G.GetInstanceInfo)
            if okN then
                if type(name) == "string" and name ~= "" then
                    instanceName = name
                end
                if type(instID) == "number" and instID > 0 then
                    instanceID = instID
                end
            end
        end
        if not instanceName and type(_G.GetRealZoneText) == "function" then
            local okZ, zName = pcall(_G.GetRealZoneText)
            if okZ and type(zName) == "string" and zName ~= "" then
                instanceName = zName
            end
        end
    end

    local travelSpeedYPS = spellProf.baseSpeed
    local canWaterWalk, hasAquaticForm, waterSwimFactor = spellProf.canWaterWalk, spellProf.hasAquaticForm, spellProf.waterSwimFactor

    return {
        flavor = flavor,
        level = level,
        travelSpeedYPS = travelSpeedYPS,
        canWaterWalk = canWaterWalk,
        hasAquaticForm = hasAquaticForm,
        waterSwimFactor = waterSwimFactor,
        xp = xp,
        xpMax = xpMax,
        xpPct = xpPct,
        inGroup = inGroup,
        inDungeonInstance = inDungeonInstance,
        instanceName = instanceName,
        instanceID = instanceID,
        faction = faction,
        raceID = raceID,
        raceFile = raceFile,
        classFile = classFile,
        classID = classID,
        position = pos,
        onTaxi = _G.UnitOnTaxi and _G.UnitOnTaxi("player") == true or false,
        isDead = isDead,
        isGhost = isGhost,
        isDeadOrGhost = isDeadOrGhost,
        corpsePos = corpsePos,
        corpseInRange = corpseInRange,
        graveyardPos = graveyardPos,
        questLogCount = activeCount,
        questLogCap = logCap,
        freeLogSlots = math.max(0, logCap - activeCount),
        activeQuests = activeQuests,
        reputations = self:GetReputations(),
        skills = skills,
        skillCaps = skillCaps,
        freeBagSlots = self:GetFreeBagSlots(),
        trashCount = trashCount,
        hasTrash = trashCount > 0,
        ahSummary = ahSummary,
        lowestDurability = lowestDurability,
        damagedSlots = damagedSlots,
        hasDamagedGear = damagedSlots > 0,
        hearthBindLocation = bindLocation,
        hearthBindMapID = bindPos and bindPos.uiMapID or nil,
        hearthBindPos = bindPos,
        hearthReady = hsReady,
        hearthCooldownRemaining = hsRem,
        hearthCooldownDuration = hsDur,
        hearthSourceKind = hsSource,
        hearthSourceID = hsID,
        knownSpells = knownSpells,
        readyTeleportItems = readyTeleportItems,
        knownFlightNodes = knownFlightNodes,
        allowCapitalFlightFallback = (type(level) == "number" and level >= 15),
    }
end
