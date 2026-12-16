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
        unlocks = {}, -- [prereqQuestID] = { childQuestID, ... }
        repUnlockers = {}, -- [factionID] = { questID = true }
        componentStats = {},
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

    local turninLocs = (rec.hasInteriorFinisher or rec.hasMissingFinisher)
        and (rec.finishers or {})
        or (rec.finishers or rec.starters or {})

    self:AddNode({
        id = turninID,
        kind = "turnin",
        questID = qID,
        locations = turninLocs,
        estimatedWorkSeconds = rec.hasInteriorFinisher and 600 or 6,
        isInteriorFinisher = rec.hasInteriorFinisher == true,
        isMissingFinisher = rec.hasMissingFinisher == true,
        dungeonID = rec.dungeonID,
        dungeonName = rec.dungeonName,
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

local function EstimateQuestBaseXP(r)
    if not r or r.isRepeatable then return 0 end
    if (r.rewardXP or 0) > 0 then return r.rewardXP end
    local ql = r.questLevel or r.minLevel or 1
    return math.max(100, ql * 120)
end

local function AddAdjacency(tbl, k, v)
    if not k or not v or k == v then return end
    local list = tbl[k]
    if not list then
        tbl[k] = { v }
        return
    end
    for i = 1, #list do
        if list[i] == v then return end
    end
    list[#list + 1] = v
end

function QuestGraph:AnalyzeConnectivity()
    local ids = {}
    for qID in pairs(self.quests) do
        if type(qID) == "number" then
            ids[#ids + 1] = qID
        end
    end
    table.sort(ids)

    local undirected = {}
    local unlocks = {}
    for _, qID in ipairs(ids) do
        local rec = self.quests[qID]
        for _, preID in ipairs(rec.prereqAll or {}) do
            if self.quests[preID] and preID ~= qID then
                AddAdjacency(undirected, qID, preID)
                AddAdjacency(undirected, preID, qID)
                AddAdjacency(unlocks, preID, qID)
            end
        end
        for _, preID in ipairs(rec.prereqAny or {}) do
            if self.quests[preID] and preID ~= qID then
                AddAdjacency(undirected, qID, preID)
                AddAdjacency(undirected, preID, qID)
                AddAdjacency(unlocks, preID, qID)
            end
        end
        if rec.parentQuestID and self.quests[rec.parentQuestID] and rec.parentQuestID ~= qID then
            local pID = rec.parentQuestID
            AddAdjacency(undirected, qID, pID)
            AddAdjacency(undirected, pID, qID)
            AddAdjacency(unlocks, pID, qID)
        end
    end

    for _, list in pairs(unlocks) do
        table.sort(list)
    end
    self.unlocks = unlocks

    self.componentStats = {}
    local visitedComp = {}
    local CHAIN_DISCOUNT = 0.75

    for _, rootID in ipairs(ids) do
        if not visitedComp[rootID] then
            visitedComp[rootID] = true
            local compMembers = { rootID }
            local head = 1
            while head <= #compMembers do
                local curr = compMembers[head]
                head = head + 1
                for _, nb in ipairs(undirected[curr] or {}) do
                    if not visitedComp[nb] then
                        visitedComp[nb] = true
                        compMembers[#compMembers + 1] = nb
                    end
                end
            end
            table.sort(compMembers)
            local compID = compMembers[1]
            local compSize = #compMembers
            local compTotalXP = 0
            local compMaxDepth = 1

            for _, qID in ipairs(compMembers) do
                local rec = self.quests[qID]
                rec.componentID = compID
                rec.componentSize = compSize
                compTotalXP = compTotalXP + EstimateQuestBaseXP(rec)

                local outs = unlocks[qID]
                if compSize <= 1 or not outs or #outs == 0 then
                    rec.chainDepth = 1
                    rec.downstreamCount = 0
                    rec.isChainBottleneck = false
                    rec.downstreamXP = rec.downstreamXP or 0
                else
                    -- Cycle-safe BFS over forward unlock edges so diamond DAG nodes count once at min hop
                    local hop = { [qID] = 0 }
                    local queue = { qID }
                    local qHead = 1
                    local maxHop = 0
                    local descCount = 0
                    local downXP = 0
                    local downRep = {}

                    while qHead <= #queue do
                        local u = queue[qHead]
                        qHead = qHead + 1
                        local uHop = hop[u]
                        for _, v in ipairs(unlocks[u] or {}) do
                            if hop[v] == nil then
                                local h = uHop + 1
                                hop[v] = h
                                queue[#queue + 1] = v
                                descCount = descCount + 1
                                if h > maxHop then maxHop = h end
                                local weight = CHAIN_DISCOUNT ^ (h - 1)
                                local vRec = self.quests[v]
                                downXP = downXP + weight * EstimateQuestBaseXP(vRec)
                                for _, repEntry in ipairs((vRec and vRec.rewardRep) or {}) do
                                    if type(repEntry.factionID) == "number" and (repEntry.amount or 0) ~= 0 then
                                        downRep[repEntry.factionID] = (downRep[repEntry.factionID] or 0)
                                            + math.floor(weight * repEntry.amount)
                                    end
                                end
                            end
                        end
                    end

                    rec.chainDepth = 1 + maxHop
                    rec.downstreamCount = descCount
                    rec.isChainBottleneck = (descCount >= 2)
                    rec.downstreamXP = math.max(rec.downstreamXP or 0, math.floor(downXP + 0.5))
                    rec.downstreamRep = next(downRep) and downRep or rec.downstreamRep
                    if rec.chainDepth > compMaxDepth then
                        compMaxDepth = rec.chainDepth
                    end
                end
            end

            self.componentStats[compID] = {
                id = compID,
                size = compSize,
                totalXP = compTotalXP,
                maxDepth = compMaxDepth,
            }
        end
    end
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
    self:AnalyzeConnectivity()
    return self
end
