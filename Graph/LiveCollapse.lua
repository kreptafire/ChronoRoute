-- Prunes and collapses the full Quest DAG against live character state.
local _, CR = ...
CR = CR or _G.ChronoRoute

local LiveCollapse = {}
CR.Graph.LiveCollapse = LiveCollapse

local PVP_OR_TRANSIT_INSTANCES = {
    [2257] = true, -- Deeprun Tram
    [2597] = true, -- Alterac Valley
    [3277] = true, -- Warsong Gulch
    [3358] = true, -- Arathi Basin
}

local IsCompleted = CR.IsQuestCompleted

LiveCollapse.DIRECT_TURNIN_COUNTS = {
    [8564]  = 1,  -- Hippogryph Egg (The Super Egg-O-Matic)
    [12739] = 1,  -- Key (Locked Away)
    [18250] = 1,  -- Gordok Shackle Key (Free Knot!)
    [11315] = 3,  -- Bloodpetal Sprout
    [11515] = 6,  -- Corrupted Soul Shard (Salve via Hunting)
    [11513] = 4,  -- Tainted Vitriol (Salve via Mining)
    [11514] = 4,  -- Fel Creep (Salve via Gathering)
    [11512] = 5,  -- Patch of Tainted Skin (Salve via Skinning)
    [11174] = 1,  -- Lesser Nether Essence (Salve via Disenchanting)
    [2592]  = 60, -- Wool Cloth (A Donation of Wool)
    [4306]  = 60, -- Silk Cloth (A Donation of Silk)
    [4338]  = 60, -- Mageweave Cloth (A Donation of Mageweave)
    [14047] = 60, -- Runecloth (A Donation of Runecloth)
    [12359] = 20, -- Thorium Bar (Imperial Plate)
    [21377] = 5,  -- Deadwood Headdress Feather (Feathers for Grazle / Nafien)
    [21383] = 5,  -- Winterfall Spirit Beads (Beads for Salfa)
    [263439] = 8, -- Deadwood Tribal Beads (Beads for Brerufa)
    [20404] = 10, -- Encrypted Twilight Text
    [12840] = 20, -- Minion's Scourgestone
    [12841] = 10, -- Invader's Scourgestone
    [12843] = 1,  -- Corruptor's Scourgestone
    [22525] = 30, -- Crypt Fiend Parts
    [22526] = 30, -- Bone Fragments
    [22527] = 30, -- Core of Elements
    [22528] = 30, -- Dark Iron Scraps
    [22529] = 30, -- Savage Frond
}

LiveCollapse.DIRECT_TURNIN_QUEST_COUNTS = {
    [4144]  = 3,  -- Bloodpetal Sprouts (Alliance, Muigin)
    [4148]  = 3,  -- Bloodpetal Zapper (Horde, Larion)
    [5150]  = 15, -- Dadanga is Hungry! (Repeatable, Spraggle Frock)
    [93925] = 8,  -- Beads for Brerufa (Deadwood Tribal Beads)
    -- Additional Runecloth (repeatable turn-in requires 20 Runecloth, not 60)
    [7796]  = 20, [7801]  = 20, [7806]  = 20, [7812]  = 20, [7819]  = 20,
    [7825]  = 20, [7832]  = 20, [7837]  = 20, [99195] = 20, [99200] = 20,
}

LiveCollapse.CLOTH_DONATION_QUEST_IDS = {
    -- Classic capital cloth donation chains (Wool, Silk, Mageweave, Runecloth, Additional Runecloth)
    [7791] = true, [7792] = true, [7793] = true, [7794] = true, [7795] = true, [7796] = true,
    [7798] = true, [7799] = true, [7800] = true, [7801] = true,
    [7802] = true, [7803] = true, [7804] = true, [7805] = true, [7806] = true,
    [7807] = true, [7808] = true, [7809] = true, [7811] = true, [7812] = true,
    [7813] = true, [7814] = true, [7817] = true, [7818] = true, [7819] = true,
    [7820] = true, [7821] = true, [7822] = true, [7823] = true, [7824] = true, [7825] = true,
    [7826] = true, [7827] = true, [7831] = true, [7832] = true,
    [7833] = true, [7834] = true, [7835] = true, [7836] = true, [7837] = true,
    -- WoW: Forever Skyborne cloth donations
    [99191] = true, [99192] = true, [99193] = true, [99194] = true, [99195] = true,
    [99196] = true, [99197] = true, [99198] = true, [99199] = true, [99200] = true,
}

LiveCollapse.PVP_MAP_IDS = {
    [1459] = true, -- Alterac Valley
    [1460] = true, -- Warsong Gulch
    [1461] = true, -- Arathi Basin
}

LiveCollapse.PVP_QUEST_IDS = {
    [7810] = true, -- Arena Master
    [7838] = true, -- Arena Grandmaster
    [8367] = true, -- For Great Honor (Horde)
    [8388] = true, -- For Great Honor (Horde repeatable)
    [8371] = true, -- Concerted Efforts (Alliance)
    [8385] = true, -- Concerted Efforts (Alliance repeatable)
}

LiveCollapse._pvpQuestCache = {}

LiveCollapse.PASSIVE_BAG_TURNIN_QUEST_IDS = {
    -- Argent Dawn Scourgestone turn-ins (passively accumulate in bags; turn in on full stack)
    [5402] = true, [5403] = true, [5404] = true, -- Chillwind Camp
    [5406] = true, [5407] = true, [5408] = true, -- Bulwark
    [5508] = true, [5509] = true, [5510] = true, -- Light's Hope Chapel
    -- Bulk world-drop passive repeatable turn-ins
    [8319] = true, -- Encrypted Twilight Texts (10x 20404)
    [9125] = true, -- Crypt Fiend Parts (30x 22525)
    [9127] = true, -- Bone Fragments (30x 22526)
    [9129] = true, -- Core of Elements (30x 22527)
    [9132] = true, -- Dark Iron Scraps (30x 22528)
    [9137] = true, -- Savage Fronds (30x 22529)
}

LiveCollapse.CAMPING_101_MIN_SKILL = 20
LiveCollapse.MAX_AUTO_PICKUP_OVER_LEVEL = 10

local PROFESSION_NAME_TO_ID = {
    ["Alchemy"] = 171,
    ["Blacksmithing"] = 164,
    ["Cooking"] = 185,
    ["Enchanting"] = 333,
    ["Engineering"] = 202,
    ["First Aid"] = 129,
    ["Fishing"] = 356,
    ["Herbalism"] = 182,
    ["Leatherworking"] = 165,
    ["Mining"] = 186,
    ["Skinning"] = 393,
    ["Tailoring"] = 197,
    ["Jewelcrafting"] = 755,
    ["Inscription"] = 773,
}

local PROFESSION_LOWER_TO_INFO = {
    ["camping"] = { skillID = "Camping", name = "Camping" },
}
for pName, sid in pairs(PROFESSION_NAME_TO_ID) do
    PROFESSION_LOWER_TO_INFO[pName:lower()] = { skillID = sid, name = pName }
end

local function MatchProfessionFromText(rawName)
    if type(rawName) ~= "string" then return nil end
    local trimmed = rawName:gsub("^%s+", ""):gsub("%s+$", ""):gsub("[%.:;!?,]+$", "")
    if trimmed == "" then return nil end
    local lower = trimmed:lower()
    local direct = PROFESSION_LOWER_TO_INFO[lower]
    if direct then return direct end
    local capMap = CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.PROFESSION_NAME_TO_ID
    if type(capMap) == "table" then
        for pName, sid in pairs(capMap) do
            if pName:lower() == lower then
                return { skillID = sid, name = pName }
            end
        end
    end
    return nil
end

local function ParseSkillFromObjectiveText(text)
    if type(text) ~= "string" or text == "" then return nil, nil end
    local lower = text:lower()
    local prof, rank = lower:match("raise your ([%a%s]+) skill to (%d+)")
    if not prof then prof, rank = lower:match("raise ([%a%s]+) skill to (%d+)") end
    if not prof then prof, rank = lower:match("raise your ([%a%s]+) to (%d+)") end
    if not prof then
        local r2, p2 = lower:match("reach (%d+) ([%a%s]+) skill")
        if not r2 then r2, p2 = lower:match("reach (%d+) in ([%a%s]+)") end
        prof, rank = p2, r2
    end
    if not prof then prof, rank = lower:match("([%a%s]+) skill:?%s*%d+%s*/%s*(%d+)") end
    local numRank = tonumber(rank)
    if prof and numRank and numRank > 0 then
        local pInfo = MatchProfessionFromText(prof)
        if pInfo then
            return pInfo, numRank
        end
    end
    return nil, nil
end

function LiveCollapse:GetFinisherMinSkill(rec, activeInfo)
    if type(rec) == "table" and type(rec.finisherMinSkill) == "table" and rec.finisherMinSkill.skillID then
        return rec.finisherMinSkill
    end
    local objLists = {
        activeInfo and activeInfo.objectives,
        rec and rec.objectives,
    }
    for _, objs in ipairs(objLists) do
        if type(objs) == "table" then
            for _, ob in ipairs(objs) do
                if type(ob) == "table" and type(ob.text) == "string" then
                    local pInfo, numRank = ParseSkillFromObjectiveText(ob.text)
                    if pInfo and numRank then
                        local sid = (rec and rec.reqSkill and rec.reqSkill.skillID) or pInfo.skillID
                        return { skillID = sid, skillName = pInfo.name, rank = numRank }
                    end
                end
            end
        end
    end
    local qTitle = (type(rec) == "table" and rec.name) or (type(activeInfo) == "table" and activeInfo.title)
    if type(qTitle) == "string" and qTitle ~= "" then
        local profName = qTitle:match("^Camping 101:%s*(.+)$")
            or qTitle:match("^101:%s*(.+)$")
            or qTitle:match("^(.+)%s+101$")
        if profName then
            local pInfo = MatchProfessionFromText(profName)
            if pInfo then
                local sid = (rec and rec.reqSkill and rec.reqSkill.skillID) or pInfo.skillID
                return { skillID = sid, skillName = pInfo.name, rank = self.CAMPING_101_MIN_SKILL }
            end
        end
    end
    return nil
end

function LiveCollapse:GetPlayerSkillRank(req, snapshot)
    local skills = snapshot and snapshot.skills
    if type(skills) ~= "table" or type(req) ~= "table" then return 0 end
    local val = req.skillID and skills[req.skillID]
    if val == nil and type(req.skillName) == "string" then
        val = skills[req.skillName]
        if val == nil then val = skills[req.skillName:lower()] end
    end
    if val == nil and type(req.skillID) == "number" then
        for pName, sid in pairs(PROFESSION_NAME_TO_ID) do
            if sid == req.skillID then
                val = skills[pName] or skills[pName:lower()]
                break
            end
        end
    end
    return tonumber(val) or 0
end

function LiveCollapse:IsFinisherSkillMet(rec, snapshot, activeInfo)
    local req = self:GetFinisherMinSkill(rec, activeInfo)
    if not req or not req.skillID then
        return true, nil
    end
    local have = self:GetPlayerSkillRank(req, snapshot)
    if have < (req.rank or 1) then
        return false, req
    end
    return true, req
end

function LiveCollapse:NormalizeActiveQuestSkillGates(activeQuests, snapshot, graph)
    if type(activeQuests) ~= "table" then return activeQuests end
    local qMap = (graph and graph.quests) or (CR.currentPlan and CR.currentPlan.graph and CR.currentPlan.graph.quests) or nil
    local skills = (snapshot and snapshot.skills)
    if type(skills) ~= "table" then
        local cap = CR.Compat and CR.Compat.CharacterAPI
        if cap and cap._cachedSkills then
            skills = cap._cachedSkills
        else
            return activeQuests
        end
    end
    local evalSnap = (snapshot and snapshot.skills) and snapshot or { skills = skills }
    for qID, aq in pairs(activeQuests) do
        if type(aq) == "table" then
            local rec = (qMap and qMap[qID]) or nil
            local ok, req = self:IsFinisherSkillMet(rec, evalSnap, aq)
            if not ok then
                aq.isComplete = false
                aq.readyForTurnIn = false
                aq.finisherSkillUnmet = req
            else
                aq.finisherSkillUnmet = nil
            end
        end
    end
    return activeQuests
end

function LiveCollapse:IsClothDonationQuest(qID, rec)
    if type(qID) == "number" and self.CLOTH_DONATION_QUEST_IDS[qID] then
        return true
    end
    if rec and rec.isDirectTurnin == true and type(rec.name) == "string" then
        local nl = rec.name:lower()
        if nl:find("^a donation of ") ~= nil or nl:find("^additional runecloth") ~= nil then
            return true
        end
    end
    return false
end

function LiveCollapse:IsPassiveBagTurninQuest(qID, rec)
    if type(qID) == "number" and self.PASSIVE_BAG_TURNIN_QUEST_IDS[qID] then
        return true
    end
    if rec and rec.isDirectTurnin == true and type(rec.name) == "string" then
        if rec.name:lower():find("scourgestones$") ~= nil then
            return true
        end
    end
    return false
end

function LiveCollapse:IsBagOnlyTurninQuest(qID, rec)
    return self:IsClothDonationQuest(qID, rec) or self:IsPassiveBagTurninQuest(qID, rec)
end

function LiveCollapse:HasAllDirectTurninItemsInBags(rec, snapshot)
    if not rec or #(rec.objectives or {}) == 0 then
        return false
    end
    for _, o in ipairs(rec.objectives or {}) do
        if not (o and o.itemID) then
            return false
        end
        local have = self:GetBagItemCount(o.itemID, snapshot)
        local need = self:GetRequiredItemCount(o, rec)
        if have < need then
            return false
        end
    end
    return true
end

function LiveCollapse:IsPvPQuestRecord(qID, rec, activeInfo)
    if (rec and rec.isPvP == true) or (activeInfo and activeInfo.isPvP == true) then
        return true
    end
    if rec and rec.dungeonID and (rec.dungeonID == 2597 or rec.dungeonID == 3277 or rec.dungeonID == 3358) then
        return true
    end
    if rec and rec.zoneMapID and self.PVP_MAP_IDS[rec.zoneMapID] then
        return true
    end
    if type(qID) == "number" and self.PVP_QUEST_IDS[qID] then
        return true
    end
    if type(qID) == "number" and qID > 0 then
        local cached = self._pvpQuestCache and self._pvpQuestCache[qID]
        if cached ~= nil then
            return cached == true
        end
        local isPvP = nil
        if _G.C_QuestLog and type(_G.C_QuestLog.GetQuestTagInfo) == "function" then
            local ok, tagInfo = pcall(_G.C_QuestLog.GetQuestTagInfo, qID)
            if ok and type(tagInfo) == "table" then
                if tagInfo.tagID == 41 or tagInfo.tagName == "PvP" then
                    isPvP = true
                elseif tagInfo.tagID ~= nil then
                    isPvP = false
                end
            end
        end
        if isPvP == nil and _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
            local okQ, qdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
            if okQ and type(qdb) == "table" then
                if type(qdb.IsPvPQuest) == "function" then
                    local okP, res = pcall(qdb.IsPvPQuest, qID)
                    if okP and res == true then isPvP = true end
                end
                if isPvP == nil and type(qdb.QueryQuestSingle) == "function" then
                    local okZ, z = pcall(qdb.QueryQuestSingle, qID, "zoneOrSort")
                    if okZ and z == -25 then isPvP = true end
                end
            end
        end
        if isPvP ~= nil then
            self._pvpQuestCache = self._pvpQuestCache or {}
            self._pvpQuestCache[qID] = isPvP
            return isPvP
        end
    end
    return false
end

LiveCollapse.NON_ROUTABLE_REPEATABLE_ITEMS = {
    [11516] = true, -- Cenarion Plant Salve (Felwood Corrupted Songflower / Windblossom / Whipper Root / Night Dragon world-object cleansing)
}

function LiveCollapse:GetBagItemCount(itemID, snapshot)
    if type(itemID) ~= "number" or itemID <= 0 then return 0 end
    if snapshot and snapshot.bagItems and snapshot.bagItems[itemID] ~= nil then
        local v = snapshot.bagItems[itemID]
        if type(v) == "number" then return v end
        return v == true and 1 or 0
    end
    local getCount = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
    if type(getCount) == "function" then
        local ok, cnt = pcall(getCount, itemID)
        if ok and type(cnt) == "number" then return cnt end
    end
    return 0
end

function LiveCollapse:GetRequiredItemCount(objOrNode, rec)
    local itemID = nil
    if type(objOrNode) == "table" then
        if type(objOrNode.itemCount) == "number" and objOrNode.itemCount > 0 then
            return objOrNode.itemCount
        end
        itemID = objOrNode.itemID
    elseif type(objOrNode) == "number" then
        itemID = objOrNode
    end
    local qID = (type(rec) == "table" and rec.questID)
        or (type(objOrNode) == "table" and objOrNode.questID)
        or nil
    if type(qID) == "number" and self.DIRECT_TURNIN_QUEST_COUNTS and self.DIRECT_TURNIN_QUEST_COUNTS[qID] then
        return self.DIRECT_TURNIN_QUEST_COUNTS[qID]
    end
    if type(itemID) == "number" and self.DIRECT_TURNIN_COUNTS[itemID] then
        return self.DIRECT_TURNIN_COUNTS[itemID]
    end
    if rec and rec.isRepeatable == false then
        return 1
    elseif rec and rec.isRepeatable == true then
        return 5
    end
    return 1
end

LiveCollapse._entityNameCache = {}

local function IsBlizzardObjDone(o)
    local qapi = CR.Compat and CR.Compat.QuestAPI
    if qapi and qapi.IsObjectiveDone then
        return qapi:IsObjectiveDone(o)
    end
    if type(o) ~= "table" then return false end
    if type(o.numRequired) == "number" and o.numRequired > 0 and type(o.numFulfilled) == "number" then
        return o.numFulfilled >= o.numRequired
    end
    if type(o.text) == "string" then
        local a, b = o.text:match("(%d+)%s*/%s*(%d+)")
        local na, nb = tonumber(a), tonumber(b)
        if na and nb and nb > 0 then
            return na >= nb
        end
    end
    return o.finished == true
end

function LiveCollapse:IsActiveQuestReadyForTurnIn(activeInfo, rec, snapshot)
    if type(activeInfo) ~= "table" then return false end
    if activeInfo.isFailed == true or activeInfo._transientEmptyObjs == true then return false end
    if activeInfo.finisherSkillUnmet ~= nil and snapshot == nil then
        return false
    end
    if snapshot ~= nil and not self:IsFinisherSkillMet(rec, snapshot, activeInfo) then
        return false
    end
    if activeInfo.isComplete == false and activeInfo.readyForTurnIn == false then
        return false
    end
    local objs = activeInfo.objectives
    if type(objs) == "table" and #objs > 0 then
        for i = 1, #objs do
            if not IsBlizzardObjDone(objs[i]) then
                return false
            end
        end
        return true
    end
    if activeInfo.isComplete == true then return true end
    return #(rec and rec.objectives or {}) == 0
end

local function ExtractBlizzardObjProgress(o)
    if type(o) ~= "table" then return 0 end
    if IsBlizzardObjDone(o) then return 1.0 end
    if type(o.numRequired) == "number" and o.numRequired > 0 and type(o.numFulfilled) == "number" then
        return math.min(1, math.max(0, o.numFulfilled / o.numRequired))
    end
    return 0
end

function LiveCollapse:ComputeObjectiveProgress(node, activeInfo, rec, snapshot)
    local baseWork = (node and node.estimatedWorkSeconds) or 45
    local f = 0
    local objs = (type(activeInfo) == "table") and activeInfo.objectives or nil
    if type(objs) == "table" and #objs > 0 then
        if self:IsActiveQuestReadyForTurnIn(activeInfo, rec) then
            f = 1.0
        elseif type(node and node.objectiveIndices) == "table" and #node.objectiveIndices > 0 then
            local sum, cnt = 0, 0
            for _, oi in ipairs(node.objectiveIndices) do
                if objs[oi] then
                    sum = sum + ExtractBlizzardObjProgress(objs[oi])
                    cnt = cnt + 1
                end
            end
            if cnt > 0 then
                f = sum / cnt
            else
                for _, ob in ipairs(objs) do
                    sum = sum + ExtractBlizzardObjProgress(ob)
                end
                f = sum / #objs
            end
        else
            local idx = node and node.objectiveIndex
            if idx and objs[idx] then
                f = ExtractBlizzardObjProgress(objs[idx])
            else
                local sum = 0
                for _, ob in ipairs(objs) do
                    sum = sum + ExtractBlizzardObjProgress(ob)
                end
                f = sum / #objs
            end
        end
    elseif rec and rec.isDirectTurnin and node and node.itemID and snapshot then
        local have = self:GetBagItemCount(node.itemID, snapshot)
        local need = math.max(1, self:GetRequiredItemCount(node, rec))
        f = math.min(1, math.max(0, have / need))
    end
    local remWork = (f >= 1.0) and 0 or math.max(4, baseWork * (1 - f))
    return f, remWork
end

local function ReadEntityNameFromDB(tbl, entityID)
    if type(tbl) ~= "table" or type(entityID) ~= "number" or entityID <= 0 then return nil end
    if type(tbl.Get) == "function" then
        local ok, n = pcall(tbl.Get, entityID, "name")
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    if type(tbl.GetName) == "function" then
        local ok, n = pcall(tbl.GetName, entityID)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return nil
end

function LiveCollapse:ResolveExpectedObjectiveLabel(src)
    if type(src) ~= "table" then return nil end
    if type(src.text) == "string" and #src.text >= 3 then
        return src.text
    end
    if type(src.itemID) == "number" and src.itemID > 0 then
        local itemName = nil
        if _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
            local ok, n = pcall(_G.C_Item.GetItemNameByID, src.itemID)
            if ok and type(n) == "string" and n ~= "" then itemName = n end
        elseif type(_G.GetItemInfo) == "function" then
            local ok, n = pcall(_G.GetItemInfo, src.itemID)
            if ok and type(n) == "string" and n ~= "" then itemName = n end
        end
        if itemName and #itemName >= 3 then return itemName end
    end
    local locs = src.locations
    local loc1 = type(locs) == "table" and locs[1] or nil
    local eid = loc1 and (loc1.objID or loc1.npcID)
    if type(eid) == "number" and eid > 0 then
        local kind = (src.objectiveKind or src.kind)
        local isObj = (kind == "interact" or kind == "object" or loc1.objID ~= nil)
        local cacheKey = (isObj and "obj:" or "npc:") .. tostring(eid)
        local cached = self._entityNameCache[cacheKey]
        if cached ~= nil then
            return cached ~= false and cached or nil
        end
        local name = nil
        if type(self._entityNameOverride) == "function" then
            name = self._entityNameOverride(eid, isObj and "object" or "npc")
        else
            local qdbProvider = CR.Providers and CR.Providers.QuestieDB
            local lib = (qdbProvider and qdbProvider.AcquireLibrary and qdbProvider:AcquireLibrary()) or _G.LibQuestieDB
            local npcTbl = (lib and (lib.Npc or lib.NPC)) or _G.NpcDB
            local objTbl = (lib and lib.Object) or _G.ObjectDB
            if isObj then
                name = ReadEntityNameFromDB(objTbl, eid) or ReadEntityNameFromDB(npcTbl, eid)
            else
                name = ReadEntityNameFromDB(npcTbl, eid) or ReadEntityNameFromDB(objTbl, eid)
            end
        end
        local validName = (type(name) == "string" and #name >= 3) and name or false
        if self._entityNameCache[cacheKey] == nil then
            self._entityNameCacheCount = (self._entityNameCacheCount or 0) + 1
            if self._entityNameCacheCount > 512 then
                for k in pairs(self._entityNameCache) do self._entityNameCache[k] = nil end
                self._entityNameCacheCount = 1
            end
        end
        self._entityNameCache[cacheKey] = validName
        if validName then return name end
    end
    return nil
end

function LiveCollapse:IsQuestObjectiveFinished(nodeOrIdx, objDef, activeInfo, rec)
    if not activeInfo or activeInfo.isFailed == true or activeInfo._transientEmptyObjs == true then
        return false
    end
    local objs = activeInfo.objectives or {}
    if #objs > 0 then
        local allDone = true
        for _, o in ipairs(objs) do
            if not IsBlizzardObjDone(o) then
                allDone = false
                break
            end
        end
        if allDone then return true end
        -- When Blizzard reports more objectives than our static graph has (e.g. dynamic prerequisite steps
        -- such as Saving Sharpbeak: [1] Hexx's Key 1/1 before [2] Open Sharpbeak's Cage 0/1), a single
        -- static objective node represents ALL remaining unfinished work until every live objective is done.
        if rec and type(rec.objectives) == "table" and #rec.objectives <= 1 and #objs >= 2 then
            return false
        end
    else
        return activeInfo.isComplete == true
    end

    local src = type(nodeOrIdx) == "table" and nodeOrIdx or objDef
    local objIdx = type(nodeOrIdx) == "number" and nodeOrIdx or (type(src) == "table" and (src.objectiveIndex or src.index))

    -- Guard against unmapped trailing live objectives (#objs > #rec.objectives): keep the last
    -- static objective node active whenever a trailing live objective is unfinished so the quest
    -- can never vanish from the route with pending work.
    local staticCount = (rec and type(rec.objectives) == "table") and #rec.objectives or 0
    if staticCount >= 1 and #objs > staticCount then
        local trailingUnfinished = false
        for k = staticCount + 1, #objs do
            if not IsBlizzardObjDone(objs[k]) then
                trailingUnfinished = true
                break
            end
        end
        if trailingUnfinished then
            local coversLast = (objIdx == staticCount)
            if not coversLast and type(nodeOrIdx) == "table" and type(nodeOrIdx.objectiveIndices) == "table" then
                for _, idx in ipairs(nodeOrIdx.objectiveIndices) do
                    if idx == staticCount then
                        coversLast = true
                        break
                    end
                end
            end
            if coversLast then
                return false
            end
        end
    end

    if #objs >= 2 and type(src) == "table" then
        local label = self:ResolveExpectedObjectiveLabel(src) or (objDef and self:ResolveExpectedObjectiveLabel(objDef))
        if type(label) == "string" and #label >= 3 then
            local lowerLabel = label:lower()
            local matchObj = nil
            local matchCount = 0
            for _, o in ipairs(objs) do
                if type(o.text) == "string" and o.text:lower():find(lowerLabel, 1, true) then
                    matchObj = o
                    matchCount = matchCount + 1
                end
            end
            if matchCount == 1 and matchObj then
                return IsBlizzardObjDone(matchObj)
            end
        end
    end

    if type(nodeOrIdx) == "table" and type(nodeOrIdx.objectiveIndices) == "table" and #nodeOrIdx.objectiveIndices > 1 then
        for _, idx in ipairs(nodeOrIdx.objectiveIndices) do
            local obInfo = objs[idx]
            if not obInfo or not IsBlizzardObjDone(obInfo) then
                return false
            end
        end
        return true
    end

    local objInfo = objIdx and objs[objIdx]
    return (objInfo ~= nil) and IsBlizzardObjDone(objInfo)
end

local function CheckQuestEligibility(rec, snapshot)
    if IsCompleted(rec.questID, snapshot) then
        return false, "completed"
    end
    if rec.reqFaction and snapshot.faction and rec.reqFaction ~= snapshot.faction then
        return false, "faction"
    end
    local qdb = CR.Providers.QuestieDB
    if rec.reqRaceMask and qdb then
        local playerRace = qdb:GetRaceMask(snapshot.raceID, snapshot.raceFile, snapshot.faction)
        if playerRace and not qdb.MasksOverlap(rec.reqRaceMask, playerRace) then
            return false, "race"
        end
    end
    if rec.reqClassMask and qdb then
        local playerClass = qdb:GetClassMask(snapshot.classFile)
        if playerClass and not qdb.MasksOverlap(rec.reqClassMask, playerClass) then
            return false, "class"
        end
    end
    local isActive = snapshot.activeQuests and rec.questID and snapshot.activeQuests[rec.questID] ~= nil
    if not isActive then
        local pLevel = snapshot.level or 1
        if rec.minLevel and pLevel < rec.minLevel then
            return false, "min_level"
        end
        if rec.maxLevel and pLevel > rec.maxLevel then
            return false, "max_level"
        end
        if rec.reqSkill and rec.reqSkill.skillID then
            local have = LiveCollapse:GetPlayerSkillRank(rec.reqSkill, snapshot)
            if have < (rec.reqSkill.rank or 1) then
                return false, "skill"
            end
        end
    end
    local reps = snapshot.reputations or {}
    if rec.maxRep and rec.maxRep.factionID then
        if (reps[rec.maxRep.factionID] or 0) >= (rec.maxRep.standing or 0) then
            return false, "max_rep"
        end
    end
    local activeQuests = snapshot.activeQuests or {}
    for _, exID in ipairs(rec.exclusiveWith or {}) do
        if activeQuests[exID] or IsCompleted(exID, snapshot) then
            return false, "exclusive"
        end
    end
    for _, blkID in ipairs(rec.blockedAfter or {}) do
        if activeQuests[blkID] or IsCompleted(blkID, snapshot) then
            return false, "superseded"
        end
    end
    return true, nil
end

local FACTIONS_STARTING_BELOW_NEUTRAL = {
    [87] = true,   -- Bloodsail Buccaneers
    [576] = true,  -- Timbermaw Hold
    [910] = true,  -- Brood of Nozdormu
    [941] = true,  -- The Mag'har
    [970] = true,  -- Sporeggar
    [978] = true,  -- Kurenai
    [1015] = true, -- Netherwing
    [1171] = true, -- Therazane
    [2747] = true, -- Barkskin Burrow
}

function LiveCollapse:GetCurrentStanding(factionID, snapshot)
    if type(factionID) ~= "number" or factionID <= 0 then return 0 end
    local current = snapshot and snapshot.reputations and snapshot.reputations[factionID]
    if current == nil then
        current = FACTIONS_STARTING_BELOW_NEUTRAL[factionID] and -36000 or 0
    end
    return current
end

local function IsRepMet(repReq, snapshot)
    if not repReq or not repReq.factionID then return true end
    return LiveCollapse:GetCurrentStanding(repReq.factionID, snapshot) >= (repReq.standing or 0)
end

function LiveCollapse:IsRepMet(repReq, snapshot)
    return IsRepMet(repReq, snapshot)
end

local function HasRoutableUnlockLocation(qID, rec, snapshot)
    if not rec then return false end
    if rec.isDungeon or rec.hasInteriorFinisher or rec.hasMissingFinisher then
        return false
    end
    local active = snapshot and snapshot.activeQuests and snapshot.activeQuests[qID]
    if active then
        if active.isComplete == true then
            return #(rec.finishers or {}) > 0
        end
        local liveObjs = active.objectives
        for idx, ob in ipairs(rec.objectives or {}) do
            local objIdx = ob.index or idx
            local fin = liveObjs and liveObjs[objIdx] and liveObjs[objIdx].finished == true
            if not fin and #(ob.locations or {}) > 0 then
                return true
            end
        end
        return false
    end
    if #(rec.starters or {}) > 0 then
        return true
    end
    if rec.starterItemID and LiveCollapse.GetBagItemCount and LiveCollapse:GetBagItemCount(rec.starterItemID, snapshot) >= 1 then
        return true
    end
    if rec.isDirectTurnin and #(rec.finishers or {}) > 0 then
        return true
    end
    return false
end

local function IsQuestHidden(qID, rec, options)
    if options and options.allowHiddenQuests then
        return false, nil
    end
    local qdb = CR.Providers and CR.Providers.QuestieDB
    if qdb and qdb.IsQuestHiddenByQuestie then
        local hasLive, isHidden, reason = qdb:IsQuestHiddenByQuestie(qID, rec)
        if hasLive then
            return isHidden == true, reason
        end
    end
    if rec and rec.isHidden then
        return true, "hidden_quest"
    end
    return false, nil
end

local function ArePrereqsMet(rec, snapshot)
    local activeQuests = snapshot.activeQuests or {}
    for _, preID in ipairs(rec.prereqAll or {}) do
        if not IsCompleted(preID, snapshot) then
            return false, "prereq_all:" .. preID
        end
    end
    local anyList = rec.prereqAny or {}
    if #anyList > 0 then
        local anyMet = false
        for _, preID in ipairs(anyList) do
            if IsCompleted(preID, snapshot) then
                anyMet = true
                break
            end
        end
        if not anyMet then
            return false, "prereq_any"
        end
    end
    if rec.parentQuestID and not activeQuests[rec.parentQuestID] then
        return false, "parent_quest"
    end
    if not IsRepMet(rec.minRep, snapshot) then
        return false, "min_rep:" .. rec.minRep.factionID
    end
    return true, nil
end

function LiveCollapse:IsEliteQuestRecord(qID, rec, activeInfo)
    if (rec and rec.isDungeon == true) or (activeInfo and activeInfo.isDungeon == true) then
        return false
    end
    if (rec and rec.isElite == true) or (activeInfo and activeInfo.isElite == true) then
        return true
    end
    local qAPI = CR.Compat and CR.Compat.QuestAPI
    if qID and qAPI and type(qAPI.IsEliteQuest) == "function" then
        local okE, isE = pcall(qAPI.IsEliteQuest, qAPI, qID)
        if okE and isE == true then return true end
    end
    local name = (rec and rec.name) or (activeInfo and activeInfo.title) or ""
    if type(name) == "string" and (name:find("%(Elite%)") or name:find("%[Elite%]") or name:find("%(Group%)")) then
        return true
    end
    return false
end

function LiveCollapse:ShouldAutoSkipSoloElite(qID, rec, activeInfo, snapshot, options)
    if not self:IsEliteQuestRecord(qID, rec, activeInfo) then
        return false, nil
    end
    if snapshot and snapshot.inGroup == true then
        return false, nil
    end
    local qLvl = (activeInfo and type(activeInfo.level) == "number" and activeInfo.level > 0 and activeInfo.level)
        or (rec and (rec.questLevel or rec.minLevel))
        or 1
    local pLvl = (snapshot and type(snapshot.level) == "number" and snapshot.level > 0 and snapshot.level) or 1
    if pLvl >= (qLvl + 2) then
        return false, qLvl
    end
    return true, qLvl
end

local function IsEliteQuestRecord(qID, rec, activeInfo)
    return LiveCollapse:IsEliteQuestRecord(qID, rec, activeInfo)
end

local function ShouldAutoSkipSoloElite(qID, rec, activeInfo, snapshot, options)
    return LiveCollapse:ShouldAutoSkipSoloElite(qID, rec, activeInfo, snapshot, options)
end

function LiveCollapse:Collapse(graph, snapshot, options)
    snapshot = snapshot or {}
    options = options or {}
    local yieldFn = options.yieldFn

    local activeQuests = snapshot.activeQuests or {}
    local skippedQuests = options.skippedQuests
    local skippedNodes = options.skippedNodes
    local skippedActiveQuests = options.skippedActiveQuests

    local eligibleQuests = {}
    local prunedReasons = {}
    local unlockByFaction = {}
    local questRepGate = {}
    local gatedFactions = {}

    local qCount = 0
    for _ in pairs(graph.quests) do qCount = qCount + 1 end
    local sortedQIDs = graph._sortedQuestIDs
    if type(sortedQIDs) ~= "table" or #sortedQIDs ~= qCount then
        sortedQIDs = {}
        for qID in pairs(graph.quests) do
            sortedQIDs[#sortedQIDs + 1] = qID
        end
        table.sort(sortedQIDs)
        graph._sortedQuestIDs = sortedQIDs
    end

    for idx, qID in ipairs(sortedQIDs) do
        if yieldFn and idx % 512 == 0 then yieldFn() end
        local rec = graph.quests[qID]
        if skippedQuests and skippedQuests[qID] and not activeQuests[qID] then
            prunedReasons[qID] = "user_skipped"
        else
            local ok, reason = CheckQuestEligibility(rec, snapshot)
            if ok then
                eligibleQuests[qID] = rec
                if IsRepMet(rec.minRep, snapshot) and IsRepMet(rec.finisherMinRep, snapshot)
                    and HasRoutableUnlockLocation(qID, rec, snapshot)
                then
                    for _, repEntry in ipairs(rec.rewardRep or {}) do
                        if type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 then
                            local bucket = unlockByFaction[repEntry.factionID]
                            if not bucket then
                                bucket = {}
                                unlockByFaction[repEntry.factionID] = bucket
                            end
                            bucket[#bucket + 1] = qID
                        end
                    end
                end
                local trackGate = not rec.isRepeatable and not (rec.dungeonID and PVP_OR_TRANSIT_INSTANCES[rec.dungeonID])
                if not IsRepMet(rec.minRep, snapshot) then
                    questRepGate[qID] = rec.minRep
                    if trackGate then gatedFactions[rec.minRep.factionID] = true end
                elseif not IsRepMet(rec.finisherMinRep, snapshot) then
                    questRepGate[qID] = rec.finisherMinRep
                    if trackGate then gatedFactions[rec.finisherMinRep.factionID] = true end
                end
            else
                prunedReasons[qID] = reason
            end
        end
    end

    local function IsRepeatableAlreadyDone(qID)
        if snapshot and snapshot.completedRepeatableQuests and snapshot.completedRepeatableQuests[qID] == true then
            return true
        end
        if CR.Config and CR.Config.IsRepeatableCompleted and CR.Config:IsRepeatableCompleted(qID) == true then
            return true
        end
        return false
    end

    -- Track quests required at least once to unlock an uncompleted non-repeatable, non-bag-only quest
    local requiredForProgression = {}
    for depID, depRec in pairs(eligibleQuests) do
        if depRec
            and not depRec.isRepeatable
            and not self:IsBagOnlyTurninQuest(depID, depRec)
            and not IsQuestHidden(depID, depRec, options)
            and not (depRec.isSeasonalEvent and not options.allowSeasonalEvents)
        then
            for _, preID in ipairs(depRec.prereqAll or {}) do
                if not IsCompleted(preID, snapshot) and not IsRepeatableAlreadyDone(preID) then
                    requiredForProgression[preID] = true
                end
            end
            if depRec.parentQuestID
                and not IsCompleted(depRec.parentQuestID, snapshot)
                and not IsRepeatableAlreadyDone(depRec.parentQuestID)
            then
                requiredForProgression[depRec.parentQuestID] = true
            end
            local anyList = depRec.prereqAny
            if anyList and #anyList > 0 then
                local anyMet = false
                for _, preID in ipairs(anyList) do
                    if IsCompleted(preID, snapshot) or IsRepeatableAlreadyDone(preID) then
                        anyMet = true
                        break
                    end
                end
                if not anyMet then
                    for _, preID in ipairs(anyList) do
                        requiredForProgression[preID] = true
                    end
                end
            end
        end
    end

    local unlocksGatedByQuest = {}
    local function UnlocksGatedFaction(qID, rec)
        local cached = unlocksGatedByQuest[qID]
        if cached ~= nil then return cached end
        local res = false
        if rec and type(rec.rewardRep) == "table" then
            for _, repEntry in ipairs(rec.rewardRep) do
                if type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 and gatedFactions[repEntry.factionID] then
                    res = true
                    break
                end
            end
        end
        unlocksGatedByQuest[qID] = res
        return res
    end

    local function UsesNonRoutableRepeatableItem(rec)
        if not rec or not rec.isRepeatable then return false end
        local blocked = LiveCollapse.NON_ROUTABLE_REPEATABLE_ITEMS
        if not blocked then return false end
        for _, o in ipairs(rec.objectives or {}) do
            if o and o.itemID and blocked[o.itemID] then
                return true
            end
        end
        return false
    end

    local function hasLocalDirectTurninBagProgress(rec)
        if not rec or not rec.isDirectTurnin or #(rec.objectives or {}) == 0 then
            return false
        end
        if UsesNonRoutableRepeatableItem(rec) then
            return false
        end
        local isExplicitCount = (type(rec.questID) == "number"
            and self.DIRECT_TURNIN_QUEST_COUNTS
            and self.DIRECT_TURNIN_QUEST_COUNTS[rec.questID] ~= nil)
        if rec.isRepeatable == true then
            local hasRep = type(rec.rewardRep) == "table" and #rec.rewardRep > 0
            if not hasRep and not isExplicitCount then
                return false
            end
        end
        if self:IsBagOnlyTurninQuest(rec.questID, rec) then
            return self:HasAllDirectTurninItemsInBags(rec, snapshot)
        end
        local pMap = snapshot and snapshot.position and snapshot.position.uiMapID
        if pMap then
            local inZone = (rec.zoneMapID == pMap)
                or (rec.finishers and rec.finishers[1] and rec.finishers[1].uiMapID == pMap)
                or (rec.starters and rec.starters[1] and rec.starters[1].uiMapID == pMap)
            if not inZone then
                for _, o in ipairs(rec.objectives or {}) do
                    if o and o.locations and o.locations[1] and o.locations[1].uiMapID == pMap then
                        inZone = true
                        break
                    end
                end
            end
            if not inZone then return false end
        end
        local allReady = true
        local anyLocatedBagProg = false
        for _, o in ipairs(rec.objectives or {}) do
            local have = (o and o.itemID) and self:GetBagItemCount(o.itemID, snapshot) or 0
            local need = self:GetRequiredItemCount(o, rec)
            if not (o and o.itemID and have >= need) then
                allReady = false
            elseif rec.isRepeatable == true and not isExplicitCount and #(o.locations or {}) == 0 then
                allReady = false
            end
            if o and o.itemID and have > 0 and #(o.locations or {}) > 0 then
                anyLocatedBagProg = true
            end
        end
        return allReady or anyLocatedBagProg
    end

    local function checkDirectTurninGate(qID, rec, isExplicitTarget)
        if rec.isSeasonalEvent and not options.allowSeasonalEvents and not isExplicitTarget then
            return false, "seasonal_event", false
        end
        local hidden, hiddenReason = IsQuestHidden(qID, rec, options)
        if hidden and not isExplicitTarget then
            return false, hiddenReason, false
        end
        if UsesNonRoutableRepeatableItem(rec) and not isExplicitTarget then
            return false, "utility_repeatable_skipped", false
        end
        local isPassiveBag = self:IsPassiveBagTurninQuest(qID, rec)
        local isBagOnly = self:IsBagOnlyTurninQuest(qID, rec)
        local bagProg = hasLocalDirectTurninBagProgress(rec)
        if rec.isRepeatable and IsRepeatableAlreadyDone(qID)
            and not options.allowRepeatable and not isExplicitTarget
            and not (isPassiveBag and bagProg)
        then
            return false, "repeatable_already_completed", false
        end
        if rec.isRepeatable and not options.allowRepeatable and not isExplicitTarget
            and not (isBagOnly and requiredForProgression[qID]) and not UnlocksGatedFaction(qID, rec) and not bagProg
        then
            return false, "repeatable_skipped", false
        end
        local ok, reason = ArePrereqsMet(rec, snapshot)
        return ok, reason, bagProg
    end

    local freeSlots = snapshot.freeLogSlots
    if freeSlots == nil then
        local cap = snapshot.questLogCap or 25
        local count = snapshot.questLogCount or 0
        freeSlots = math.max(0, cap - count)
    end
    local logPressure = freeSlots <= 2

    local nodeStates = {}
    local readyNodes = {}
    local lockedNodes = {}
    local lockedRepFactions = nil
    local skippedEliteQuests = {}
    local seenSkippedElite = {}
    local targetedSoloEliteQuests = {}
    local seenTargetedElite = {}

    for nIdx, node in ipairs(graph.nodeList) do
        if yieldFn and nIdx % 512 == 0 then yieldFn() end
        local qID = node.questID
        local rec = qID and eligibleQuests[qID]
        local activeInfoForElite = rec and activeQuests[qID] or nil
        local isSoloUnderElite, eliteQLvl = false, nil
        if rec then
            isSoloUnderElite, eliteQLvl = ShouldAutoSkipSoloElite(qID, rec, activeInfoForElite, snapshot, options)
        end
        local isExplicitTargetForElite = rec and options.targetSet and options.targetSet[qID]
        local allowPvP = (options.allowPvPQuests == true)
            or (options.allowPvPQuests == nil and CR.Config and CR.Config.Get and CR.Config:Get("includePvPQuests") == true)
        local isPvPBlocked = rec and (not allowPvP) and (not isExplicitTargetForElite)
            and self:IsPvPQuestRecord(qID, rec, activeInfoForElite)
        local isCompletedEliteTurnin = false
        if isSoloUnderElite and activeInfoForElite and node.kind == "turnin" then
            isCompletedEliteTurnin = self:IsActiveQuestReadyForTurnIn(activeInfoForElite, rec, snapshot)
        end
        if isSoloUnderElite and isExplicitTargetForElite then
            if not seenTargetedElite[qID] then
                seenTargetedElite[qID] = true
                targetedSoloEliteQuests[#targetedSoloEliteQuests + 1] = {
                    questID = qID,
                    name = (rec and rec.name) or (activeInfoForElite and activeInfoForElite.title) or ("Quest " .. tostring(qID)),
                    level = eliteQLvl or 1,
                }
            end
        end
        if rec and ((skippedNodes and skippedNodes[node.id]) or (skippedActiveQuests and skippedActiveQuests[qID])) then
            nodeStates[node.id] = {
                node = node,
                quest = rec,
                status = "skipped",
                reason = "user_skipped",
                suppressed = false,
            }
        elseif isPvPBlocked then
            nodeStates[node.id] = {
                node = node,
                quest = rec,
                status = activeInfoForElite and "skipped" or "locked",
                reason = "pvp_quest_disabled",
                suppressed = false,
            }
            if not activeInfoForElite then
                lockedNodes[#lockedNodes + 1] = node
            end
        elseif rec and isSoloUnderElite and not isExplicitTargetForElite and not isCompletedEliteTurnin then
            nodeStates[node.id] = {
                node = node,
                quest = rec,
                status = "skipped",
                reason = "elite_solo_skipped",
                suppressed = false,
            }
            if activeInfoForElite and not seenSkippedElite[qID] then
                seenSkippedElite[qID] = true
                skippedEliteQuests[#skippedEliteQuests + 1] = {
                    questID = qID,
                    name = (rec and rec.name) or activeInfoForElite.title or ("Quest " .. tostring(qID)),
                    level = eliteQLvl or 1,
                }
            end
        elseif rec then
            local activeInfo = activeQuests[qID]
            local state = {
                node = node,
                quest = rec,
                status = "locked",
                reason = nil,
                suppressed = false,
            }
            if activeInfo then
                local isFocusedQuest = (options.targetSet and options.targetSet[qID] == true)
                    or (options.autoPriorityQuestID ~= nil and options.autoPriorityQuestID == qID)
                if node.kind == "pickup" then
                    state.status = "done"
                elseif node.kind == "objective" then
                    local skillOk, reqSkill = self:IsFinisherSkillMet(rec, snapshot, activeInfo)
                    local haveSkill = (not skillOk and reqSkill) and self:GetPlayerSkillRank(reqSkill, snapshot) or 0
                    local hasExplicitSkillTable = (type(snapshot.skills) == "table")
                    if not skillOk then
                        if isFocusedQuest or (hasExplicitSkillTable and haveSkill <= 0) then
                            state.status = "ready"
                            state.skillRequirement = reqSkill
                            state.currentSkillRank = haveSkill
                            local reqRank = math.max(1, (reqSkill and reqSkill.rank) or 20)
                            state.progress = math.min(0.95, haveSkill / reqRank)
                            state.remainingWorkSeconds = (haveSkill <= 0) and 15 or 45
                            if #(node.locations or {}) == 0 and #(rec.finishers or {}) > 0 then
                                node.locations = rec.finishers
                            end
                            if #(node.locations or {}) == 0 and not (options.targetSet and options.targetSet[qID]) then
                                state.unlocatable = true
                            end
                            readyNodes[#readyNodes + 1] = node
                        else
                            state.status = "locked"
                            state.reason = "finisher_skill:" .. tostring(reqSkill.skillID) .. ":" .. tostring(reqSkill.rank or 1)
                            lockedNodes[#lockedNodes + 1] = node
                        end
                    elseif self:IsQuestObjectiveFinished(node, nil, activeInfo, rec) then
                        state.status = "done"
                    else
                        state.status = "ready"
                        local prog, remWork = self:ComputeObjectiveProgress(node, activeInfo, rec, snapshot)
                        state.progress = prog
                        state.remainingWorkSeconds = remWork
                        if #(node.locations or {}) == 0 and not (options.targetSet and options.targetSet[qID]) then
                            state.unlocatable = true
                        end
                        readyNodes[#readyNodes + 1] = node
                    end
                elseif node.kind == "turnin" then
                    local allDone = self:IsActiveQuestReadyForTurnIn(activeInfo, rec, snapshot)
                    local skillOk, reqSkill = self:IsFinisherSkillMet(rec, snapshot, activeInfo)

                    if not IsRepMet(rec.finisherMinRep, snapshot) then
                        state.status = "locked"
                        state.reason = "finisher_rep:" .. rec.finisherMinRep.factionID
                        lockedNodes[#lockedNodes + 1] = node
                    elseif not skillOk then
                        state.status = "locked"
                        state.reason = "finisher_skill:" .. tostring(reqSkill and reqSkill.skillID or 0) .. ":" .. tostring(reqSkill and reqSkill.rank or 1)
                        lockedNodes[#lockedNodes + 1] = node
                    elseif allDone then
                        state.status = "ready"
                        if #(node.locations or {}) == 0 and not (options.targetSet and options.targetSet[qID]) then
                            state.unlocatable = true
                        end
                        readyNodes[#readyNodes + 1] = node
                    else
                        state.status = "pending"
                        state.reason = "objectives_incomplete"
                    end
                end
            else
                local isExplicitTarget = options.targetSet and options.targetSet[qID]
                local isClothDonation = self:IsClothDonationQuest(qID, rec)
                local isBagOnly = self:IsBagOnlyTurninQuest(qID, rec)
                local isProgRequired = requiredForProgression[qID] == true
                local restrictBagOnly = isBagOnly and not isProgRequired and not isExplicitTarget
                    and not options.allowRepeatable
                    and not (isClothDonation and options.allowClothDonations)
                local bagOnlyReason = isClothDonation and "cloth_donation_no_bags" or "bag_only_turnin_no_bags"
                if rec.isDirectTurnin then
                    if node.kind == "pickup" then
                        local ok, gateReason = checkDirectTurninGate(qID, rec, isExplicitTarget)
                        if restrictBagOnly and not self:HasAllDirectTurninItemsInBags(rec, snapshot) then
                            ok, gateReason = false, bagOnlyReason
                        end
                        if not ok then
                            state.status = "locked"
                            state.reason = gateReason
                            lockedNodes[#lockedNodes + 1] = node
                        else
                            state.status = "done"
                            state.reason = "direct_turnin_skipped"
                        end
                    elseif node.kind == "objective" then
                        local ok, gateReason, hasBagProg = checkDirectTurninGate(qID, rec, isExplicitTarget)
                        if restrictBagOnly then
                            -- Never route to farm cloth donations or passive bulk turn-ins in Auto mode
                            state.status = "locked"
                            state.reason = bagOnlyReason
                            lockedNodes[#lockedNodes + 1] = node
                        elseif not ok then
                            state.status = "locked"
                            state.reason = gateReason
                            lockedNodes[#lockedNodes + 1] = node
                        else
                            local need = self:GetRequiredItemCount(node, rec)
                            local have = self:GetBagItemCount(node.itemID, snapshot)
                            if node.itemID and have >= need then
                                state.status = "done"
                                state.reason = "bag_items_ready"
                            else
                                state.status = "ready"
                                local prog, remWork = self:ComputeObjectiveProgress(node, nil, rec, snapshot)
                                state.progress = prog
                                state.remainingWorkSeconds = remWork
                                if hasBagProg == true then state.hasBagProgress = true end
                                if rec.isRepeatable then state.isRepeatable = true end
                                if #(node.locations or {}) == 0 and not isExplicitTarget then
                                    state.unlocatable = true
                                end
                                readyNodes[#readyNodes + 1] = node
                            end
                        end
                    elseif node.kind == "turnin" then
                        local ok, gateReason, hasBagProg = checkDirectTurninGate(qID, rec, isExplicitTarget)
                        if restrictBagOnly and not self:HasAllDirectTurninItemsInBags(rec, snapshot) then
                            ok, gateReason = false, bagOnlyReason
                        end
                        if not ok then
                            state.status = "locked"
                            state.reason = gateReason
                            lockedNodes[#lockedNodes + 1] = node
                        elseif not IsRepMet(rec.finisherMinRep, snapshot) then
                            state.status = "locked"
                            state.reason = "finisher_rep:" .. rec.finisherMinRep.factionID
                            lockedNodes[#lockedNodes + 1] = node
                        else
                            local allBagsReady = #(rec.objectives or {}) > 0
                            for _, o in ipairs(rec.objectives or {}) do
                                if not o.itemID or self:GetBagItemCount(o.itemID, snapshot) < self:GetRequiredItemCount(o, rec) then
                                    allBagsReady = false
                                    break
                                end
                            end
                            if hasBagProg == true then state.hasBagProgress = true end
                            if allBagsReady then
                                state.status = "ready"
                                if rec.isRepeatable then state.isRepeatable = true end
                                readyNodes[#readyNodes + 1] = node
                            else
                                state.status = "pending"
                                state.reason = "objectives_incomplete"
                                if rec.isRepeatable then state.isRepeatable = true end
                            end
                        end
                    end
                elseif node.kind == "pickup" then
                    local hidden, hiddenReason = IsQuestHidden(qID, rec, options)
                    local inelig = CR.Config and CR.Config.charDb and CR.Config.charDb.ineligibleQuests
                        and CR.Config.charDb.ineligibleQuests[qID]
                    local pLvl = (snapshot and snapshot.level) or 1
                    local qLvl = (rec and (rec.questLevel or rec.minLevel)) or pLvl
                    local maxOver = (options and options.maxPickupOverLevel) or self.MAX_AUTO_PICKUP_OVER_LEVEL or 10
                    if inelig and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "verified_ineligible:" .. tostring(inelig.reason or "npc_not_offered")
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.starterItemID and self:GetBagItemCount(rec.starterItemID, snapshot) <= 0 then
                        local hasDrops = (type(rec.starterDrops) == "table" and #rec.starterDrops > 0)
                        local allowDropStart = hasDrops and (
                            isExplicitTarget
                            or (options and options.forDungeonPrep == true)
                            or ((rec.starterDropCount or 99) <= 4)
                        )
                        if allowDropStart then
                            state.status = "ready"
                            state.needsStarterItemDrop = true
                            readyNodes[#readyNodes + 1] = node
                        else
                            state.status = "locked"
                            state.reason = "missing_starter_item:" .. rec.starterItemID
                            lockedNodes[#lockedNodes + 1] = node
                        end
                    elseif #(node.locations or {}) == 0 and not rec.starterItemID and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "no_starter_location"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isSeasonalEvent and not options.allowSeasonalEvents and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "seasonal_event"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif not isExplicitTarget and not rec.starterItemID and qLvl > (pLvl + maxOver) then
                        state.status = "locked"
                        state.reason = "quest_level_too_high:" .. tostring(qLvl)
                        lockedNodes[#lockedNodes + 1] = node
                    elseif restrictCloth and not self:HasAllDirectTurninItemsInBags(rec, snapshot) then
                        state.status = "locked"
                        state.reason = "cloth_donation_no_bags"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif hidden and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = hiddenReason
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isRepeatable and IsRepeatableAlreadyDone(qID) and not options.allowRepeatable and not isExplicitTarget then
                        state.status = "locked"
                        state.reason = "repeatable_already_completed"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isRepeatable and not options.allowRepeatable and not isExplicitTarget and not UnlocksGatedFaction(qID, rec) then
                        state.status = "locked"
                        state.reason = "repeatable_skipped"
                        lockedNodes[#lockedNodes + 1] = node
                    elseif rec.isRepeatable and not rec.isDirectTurnin and #(rec.objectives or {}) == 0 and not rec.starterItemID and not isExplicitTarget and not options.allowRepeatable then
                        state.status = "locked"
                        state.reason = "repeatable_missing_item_data"
                        lockedNodes[#lockedNodes + 1] = node
                    else
                        local prereqOk, prereqReason = ArePrereqsMet(rec, snapshot)
                        if prereqOk then
                            state.status = "ready"
                            if rec.isRepeatable then
                                state.isRepeatable = true
                            end
                            if logPressure and not isExplicitTarget then
                                state.suppressed = true
                                state.reason = "log_pressure"
                            end
                            readyNodes[#readyNodes + 1] = node
                        else
                            state.status = "locked"
                            state.reason = prereqReason
                            if type(prereqReason) == "string" and prereqReason:sub(1, 8) == "min_rep:" then
                                local fid = tonumber(prereqReason:sub(9))
                                if fid then
                                    lockedRepFactions = lockedRepFactions or {}
                                    lockedRepFactions[fid] = true
                                end
                            end
                            lockedNodes[#lockedNodes + 1] = node
                        end
                    end
                else
                    state.status = "pending"
                    state.reason = "not_picked_up"
                end
            end
            nodeStates[node.id] = state
        end
    end

    -- Safety invariant: never orphan an active quest whose turn-in is still pending (objectives_incomplete)
    -- because Blizzard's live objective list has more or differently-ordered rows than the static graph.
    local pendingTurninQ, readyObjQ, reviveObjQ = nil, nil, nil
    for nIdx, node in ipairs(graph.nodeList) do
        if yieldFn and nIdx % 512 == 0 then yieldFn() end
        local qID = node.questID
        local st = qID and activeQuests[qID] and nodeStates[node.id]
        if st then
            if node.kind == "turnin" and st.status == "pending" and st.reason == "objectives_incomplete" then
                pendingTurninQ = pendingTurninQ or {}
                pendingTurninQ[qID] = true
            elseif node.kind == "objective" and st.status ~= "skipped" then
                if st.status == "ready" then
                    readyObjQ = readyObjQ or {}
                    readyObjQ[qID] = true
                elseif st.status == "done" then
                    reviveObjQ = reviveObjQ or {}
                    local prev = reviveObjQ[qID]
                    local isInteract = (node.objectiveKind == "interact" or node.objectiveKind == "object")
                    local prevInteract = prev and (prev.objectiveKind == "interact" or prev.objectiveKind == "object")
                    if (not prev) or (isInteract and not prevInteract) or (isInteract == prevInteract) then
                        reviveObjQ[qID] = node
                    end
                end
            end
        end
    end
    if pendingTurninQ and reviveObjQ then
        for qID in pairs(pendingTurninQ) do
            if not (readyObjQ and readyObjQ[qID]) and reviveObjQ[qID] then
                local rNode = reviveObjQ[qID]
                local st = nodeStates[rNode.id]
                if st then
                    st.status = "ready"
                    local prog, remWork = self:ComputeObjectiveProgress(rNode, activeQuests[qID], eligibleQuests[qID], snapshot)
                    st.progress = prog
                    st.remainingWorkSeconds = remWork
                    st.unlocatable = (#(rNode.locations or {}) == 0 and not (options.targetSet and options.targetSet[qID])) or nil
                    readyNodes[#readyNodes + 1] = rNode
                end
            end
        end
    end

    local questProgress = {}
    for qID, activeInfo in pairs(activeQuests) do
        if type(qID) == "number" and qID > 0 and type(activeInfo) == "table" then
            local qFrac = 0
            if activeInfo.isComplete == true then
                qFrac = 1.0
            elseif type(activeInfo.objectives) == "table" and #activeInfo.objectives > 0 then
                local sum = 0
                for _, ob in ipairs(activeInfo.objectives) do
                    sum = sum + ExtractBlizzardObjProgress(ob)
                end
                qFrac = sum / #activeInfo.objectives
            end
            questProgress[qID] = {
                fraction = qFrac,
                remainingWorkSeconds = 0,
            }
        end
    end
    for _, node in ipairs(readyNodes) do
        local qp = node and node.kind == "objective" and node.questID and questProgress[node.questID]
        if qp then
            local st = nodeStates[node.id]
            local rem = (st and type(st.remainingWorkSeconds) == "number") and st.remainingWorkSeconds or (node.estimatedWorkSeconds or 45)
            qp.remainingWorkSeconds = qp.remainingWorkSeconds + rem
        end
    end

    return {
        graph = graph,
        snapshot = snapshot,
        eligibleQuests = eligibleQuests,
        prunedReasons = prunedReasons,
        nodeStates = nodeStates,
        readyNodes = readyNodes,
        lockedNodes = lockedNodes,
        lockedRepFactions = lockedRepFactions,
        _hasLockedRepCompiled = true,
        unlockByFaction = unlockByFaction,
        questRepGate = questRepGate,
        questProgress = questProgress,
        skippedEliteQuests = skippedEliteQuests,
        targetedSoloEliteQuests = targetedSoloEliteQuests,
        freeLogSlots = freeSlots,
        logPressure = logPressure,
    }
end
