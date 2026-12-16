-- Normalized Quest DAG data structure (QuestRecords, ActionNodes, DependencyEdges).
local _, CR = ...
CR = CR or _G.ChronoRoute

local QuestGraph = {}
QuestGraph.__index = QuestGraph
CR.Graph.QuestGraph = QuestGraph

function QuestGraph:New()
    return setmetatable({
        quests = {},
        nodes = {},
        nodeList = {},
        edges = {},
        outEdges = {},
        inEdges = {},
        repUnlockers = {}, -- [factionID] = { questID = true }
    }, self)
end

local function EnsureList(tbl, key)
    local list = tbl[key]
    if not list then
        list = {}
        tbl[key] = list
    end
    return list
end

function QuestGraph:AddEdge(fromID, toID, kind, meta)
    if not fromID or not toID or fromID == toID then return nil end
    local edge = {
        from = fromID,
        to = toID,
        kind = kind or "prereq",
        meta = meta,
    }
    self.edges[#self.edges + 1] = edge
    local outs = EnsureList(self.outEdges, fromID)
    outs[#outs + 1] = edge
    local ins = EnsureList(self.inEdges, toID)
    ins[#ins + 1] = edge
    return edge
end

function QuestGraph:AddNode(node)
    if not node or not node.id then return nil end
    if not self.nodes[node.id] then
        self.nodeList[#self.nodeList + 1] = node
    end
    self.nodes[node.id] = node
    return node
end

function QuestGraph:AddQuestRecord(rec)
    if type(rec) ~= "table" or type(rec.questID) ~= "number" or rec.questID <= 0 then
        return nil
    end
    local qID = rec.questID
    self.quests[qID] = rec

    -- Reputation unlocker index for smart dependency unblocking (e.g. Timbermaw Hold)
    for _, repEntry in ipairs(rec.rewardRep or {}) do
        if type(repEntry.factionID) == "number" and (repEntry.amount or 0) > 0 then
            local bucket = EnsureList(self.repUnlockers, repEntry.factionID)
            bucket[qID] = true
        end
    end

    local pickupID = "pickup:" .. qID
    local turninID = "turnin:" .. qID

    self:AddNode({
        id = pickupID,
        kind = "pickup",
        questID = qID,
        locations = rec.starters or {},
        estimatedWorkSeconds = 6,
    })

    local objIDs = {}
    for idx, obj in ipairs(rec.objectives or {}) do
        local objIndex = obj.index or idx
        local objNodeID = "obj:" .. qID .. ":" .. objIndex
        self:AddNode({
            id = objNodeID,
            kind = "objective",
            questID = qID,
            objectiveIndex = objIndex,
            objectiveKind = obj.kind,
            itemID = obj.itemID,
            itemCount = obj.itemCount,
            text = obj.text,
            locations = obj.locations or {},
            estimatedWorkSeconds = obj.estimatedWorkSeconds or 45,
        })
        if not rec.isDirectTurnin then
            self:AddEdge(pickupID, objNodeID, "pickup_to_obj")
        end
        self:AddEdge(objNodeID, turninID, "obj_to_turnin")
        objIDs[#objIDs + 1] = objNodeID
    end

    self:AddNode({
        id = turninID,
        kind = "turnin",
        questID = qID,
        locations = rec.finishers or rec.starters or {},
        estimatedWorkSeconds = 6,
    })

    if #objIDs == 0 then
        self:AddEdge(pickupID, turninID, "pickup_to_turnin")
    end

    -- Quest-level prerequisite & gate edges
    local entryIDs = (rec.isDirectTurnin and #objIDs > 0) and objIDs or { pickupID }
    for _, entryID in ipairs(entryIDs) do
        for _, preID in ipairs(rec.prereqAll or {}) do
            self:AddEdge("turnin:" .. preID, entryID, "and_prereq", { preQuestID = preID })
        end
        for _, preID in ipairs(rec.prereqAny or {}) do
            self:AddEdge("turnin:" .. preID, entryID, "or_prereq", { preQuestID = preID })
        end
        if rec.parentQuestID then
            self:AddEdge("pickup:" .. rec.parentQuestID, entryID, "parent_active", { parentQuestID = rec.parentQuestID })
        end
        if rec.minRep and rec.minRep.factionID then
            self:AddEdge("rep:" .. rec.minRep.factionID, entryID, "reputation_gate", rec.minRep)
        end
    end
    if rec.finisherMinRep and rec.finisherMinRep.factionID then
        self:AddEdge("rep:" .. rec.finisherMinRep.factionID, turninID, "reputation_gate", rec.finisherMinRep)
    end

    return qID
end

function QuestGraph:BuildFromRecords(records)
    if type(records) ~= "table" then return self end
    local ids = {}
    for qID in pairs(records) do
        if type(qID) == "number" then
            ids[#ids + 1] = qID
        end
    end
    table.sort(ids)
    for _, qID in ipairs(ids) do
        self:AddQuestRecord(records[qID])
    end
    return self
end
