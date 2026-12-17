-- Registry and priority merger for pluggable quest graph providers.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Registry = {}
CR.Providers.Registry = Registry
Registry.providers = {}

function Registry:Register(provider)
    if type(provider) ~= "table" or type(provider.name) ~= "string" then return end
    for i, existing in ipairs(self.providers) do
        if existing.name == provider.name then
            self.providers[i] = provider
            table.sort(self.providers, function(a, b) return (a.priority or 0) > (b.priority or 0) end)
            return
        end
    end
    self.providers[#self.providers + 1] = provider
    table.sort(self.providers, function(a, b) return (a.priority or 0) > (b.priority or 0) end)
end

local function MergeListUnique(dst, src, immutable)
    if type(src) ~= "table" or #src == 0 then return dst end
    dst = dst or {}
    local seen = {}
    for _, v in ipairs(dst) do seen[v] = true end
    local cloned = nil
    for _, v in ipairs(src) do
        if not seen[v] then
            seen[v] = true
            if immutable and not cloned then
                cloned = {}
                for i, dv in ipairs(dst) do cloned[i] = dv end
                dst = cloned
            end
            dst[#dst + 1] = v
        end
    end
    return dst
end

local function MergeRecord(existing, incoming)
    if not existing then return incoming end
    local wasImmutable = existing._immutable == true
    if wasImmutable then
        local clone = {}
        for k, v in pairs(existing) do
            clone[k] = v
        end
        clone._immutable = nil
        if type(existing.objectives) == "table" and #existing.objectives > 0 and incoming.objectives and #incoming.objectives > 0 then
            local objs = {}
            for i, ob in ipairs(existing.objectives) do
                local oc = {}
                for ok, ov in pairs(ob) do oc[ok] = ov end
                objs[i] = oc
            end
            clone.objectives = objs
        end
        existing = clone
    end
    if (not existing.name or existing.name == "") and incoming.name then existing.name = incoming.name end
    if (not existing.minLevel or existing.minLevel <= 1) and incoming.minLevel then existing.minLevel = incoming.minLevel end
    if (not existing.questLevel or existing.questLevel <= 0) and incoming.questLevel then existing.questLevel = incoming.questLevel end
    if not existing.maxLevel and incoming.maxLevel then existing.maxLevel = incoming.maxLevel end
    if not existing.zoneMapID and incoming.zoneMapID then existing.zoneMapID = incoming.zoneMapID end
    if not existing.instanceID and incoming.instanceID then existing.instanceID = incoming.instanceID end
    if incoming.isDungeon then existing.isDungeon = true end
    if not existing.dungeonID and incoming.dungeonID then existing.dungeonID = incoming.dungeonID end
    if not existing.dungeonName and incoming.dungeonName then existing.dungeonName = incoming.dungeonName end
    if incoming.hasInteriorFinisher then existing.hasInteriorFinisher = true end
    if incoming.hasMissingFinisher and not (existing.finishers and #existing.finishers > 0) then existing.hasMissingFinisher = true end
    if not existing.dungeonMinLevel and incoming.dungeonMinLevel then existing.dungeonMinLevel = incoming.dungeonMinLevel end
    if not existing.dungeonMaxLevel and incoming.dungeonMaxLevel then existing.dungeonMaxLevel = incoming.dungeonMaxLevel end
    if (existing.rewardXP or 0) <= 0 and (incoming.rewardXP or 0) > 0 then existing.rewardXP = incoming.rewardXP end
    if not existing.minRep and incoming.minRep then existing.minRep = incoming.minRep end
    if not existing.finisherMinRep and incoming.finisherMinRep then existing.finisherMinRep = incoming.finisherMinRep end
    if not existing.maxRep and incoming.maxRep then existing.maxRep = incoming.maxRep end
    if not existing.reqSkill and incoming.reqSkill then existing.reqSkill = incoming.reqSkill end
    if not existing.reqRaceMask and incoming.reqRaceMask then existing.reqRaceMask = incoming.reqRaceMask end
    if not existing.reqClassMask and incoming.reqClassMask then existing.reqClassMask = incoming.reqClassMask end
    if not existing.reqFaction and incoming.reqFaction then existing.reqFaction = incoming.reqFaction end
    if not existing.parentQuestID and incoming.parentQuestID then existing.parentQuestID = incoming.parentQuestID end
    if not existing.requiredSourceItems and type(incoming.requiredSourceItems) == "table" and #incoming.requiredSourceItems > 0 then
        existing.requiredSourceItems = incoming.requiredSourceItems
    end
    if not existing.sourceItemId and type(incoming.sourceItemId) == "number" and incoming.sourceItemId > 0 then
        existing.sourceItemId = incoming.sourceItemId
    end

    existing.prereqAll = MergeListUnique(existing.prereqAll, incoming.prereqAll, wasImmutable)
    existing.prereqAny = MergeListUnique(existing.prereqAny, incoming.prereqAny, wasImmutable)
    existing.exclusiveWith = MergeListUnique(existing.exclusiveWith, incoming.exclusiveWith, wasImmutable)
    existing.blockedAfter = MergeListUnique(existing.blockedAfter, incoming.blockedAfter, wasImmutable)
    if (not existing.rewardRep or #existing.rewardRep == 0) and incoming.rewardRep then
        existing.rewardRep = incoming.rewardRep
    end
    if (not existing.starters or #existing.starters == 0) and incoming.starters and #incoming.starters > 0 then
        existing.starters = incoming.starters
    end
    if (not existing.finishers or #existing.finishers == 0) and incoming.finishers and #incoming.finishers > 0 then
        existing.finishers = incoming.finishers
        if not incoming.finishers[1].isDungeonEntrance then
            existing.hasMissingFinisher = false
        end
    end
    if (not existing.objectives or #existing.objectives == 0) and incoming.objectives and #incoming.objectives > 0 then
        existing.objectives = incoming.objectives
    elseif existing.objectives and incoming.objectives and #incoming.objectives > 0 then
        for idx, incObj in ipairs(incoming.objectives) do
            local objIdx = incObj.index or idx
            local exObj = existing.objectives[objIdx] or existing.objectives[idx]
            if exObj then
                if (not exObj.text or exObj.text == "") and incObj.text then
                    exObj.text = incObj.text
                end
                if (not exObj.locations or #exObj.locations == 0) and incObj.locations and #incObj.locations > 0 then
                    exObj.locations = incObj.locations
                end
            else
                existing.objectives[#existing.objectives + 1] = incObj
            end
        end
    end
    return existing
end

function Registry:CollectQuests(snapshot, options)
    local records = {}
    local activeSources = {}
    for _, provider in ipairs(self.providers) do
        if provider:IsAvailable(snapshot, options) then
            activeSources[#activeSources + 1] = provider.name
            local contributed = provider:CollectQuests(snapshot, options) or {}
            for qID, rec in pairs(contributed) do
                if type(qID) == "number" and type(rec) == "table" then
                    rec.questID = rec.questID or qID
                    records[qID] = MergeRecord(records[qID], rec)
                end
            end
        end
    end
    return records, activeSources
end
