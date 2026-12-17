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
        synergyEdges = {},
        synergyByObj = {},
        synergyByPickup = {},
        synergyBuilt = false,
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

    self:BuildSynergyEdges()
end

local function ExtractSynergyTargetID(loc)
    if type(loc) ~= "table" then return nil end
    local id = loc.npcID or loc.objectID or loc.objID or loc.id
    if type(id) == "number" and id > 0 then return id end
    return nil
end

local function ToSynergyWorld(loc, net)
    if type(loc) ~= "table" then return nil end
    local w = (net and net.ToWorldPos and net:ToWorldPos(loc)) or loc
    local wx = w and (w.worldX or w.x)
    local wy = w and (w.worldY or w.y)
    if type(wx) ~= "number" or type(wy) ~= "number" then return nil end
    local isMapFallback = (w.coordSpace == "map")
    if isMapFallback and math.abs(wx) <= 105 and math.abs(wy) <= 105 and wx >= 0 and wy >= 0 then
        wx = wx * 50
        wy = wy * 50
    end
    return wx, wy, (w.instanceID or loc.instanceID or 1), (loc.uiMapID or w.uiMapID or 0), isMapFallback
end

local function PairWorldDist(ax, ay, aInst, aMap, aFallback, bx, by, bInst, bMap, bFallback)
    if (aInst or 1) ~= (bInst or 1) then return math.huge end
    if (aFallback or bFallback) and aMap and bMap and aMap ~= 0 and bMap ~= 0 and aMap ~= bMap then
        return math.huge
    end
    local dx, dy = bx - ax, by - ay
    return math.sqrt(dx * dx + dy * dy)
end

--- Precomputes weighted pickup<->objective synergy edges for same_mob, same_item, and same_area overlaps.
function QuestGraph:BuildSynergyEdges()
    self.synergyEdges = {}
    self.synergyByObj = {}
    self.synergyByPickup = {}

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local byMobID = {}
    local byItemID = {}
    local byCell = {}
    local nodePoints = {}
    local CELL_YARDS = 260

    local function appendTo(tbl, k, v)
        local list = tbl[k]
        if not list then
            list = {}
            tbl[k] = list
        end
        list[#list + 1] = v
    end

    for _, node in ipairs(self.nodeList) do
        if node and node.kind == "objective" and type(node.questID) == "number" then
            if type(node.itemID) == "number" and node.itemID > 0 then
                appendTo(byItemID, node.itemID, node)
            end
            local pts = {}
            local seenCell = {}
            local seenMob = {}
            for _, loc in ipairs(node.locations or {}) do
                local tid = ExtractSynergyTargetID(loc)
                if tid and not seenMob[tid] then
                    seenMob[tid] = true
                    appendTo(byMobID, tid, node)
                end
                local wx, wy, inst, mapID, isFallback = ToSynergyWorld(loc, net)
                if wx then
                    pts[#pts + 1] = { wx, wy, inst, mapID, isFallback }
                    local cx = math.floor(wx / CELL_YARDS)
                    local cy = math.floor(wy / CELL_YARDS)
                    local cKey = string.format("%d:%d:%d", inst, cx, cy)
                    if not seenCell[cKey] then
                        seenCell[cKey] = true
                        appendTo(byCell, cKey, node)
                    end
                end
            end
            if #pts > 0 then
                nodePoints[node.id] = pts
            end
        end
    end

    local function recordSynergy(pickupQID, objNode, overlapKind, weight, workSave, sharedMobID, sharedItemID)
        if not pickupQID or not objNode or not objNode.id or pickupQID == objNode.questID then
            return
        end
        local byQ = self.synergyByObj[objNode.id]
        if not byQ then
            byQ = {}
            self.synergyByObj[objNode.id] = byQ
        end
        local existing = byQ[pickupQID]
        if existing then
            if weight > existing.weight or (weight == existing.weight and workSave > existing.workSavingsSec) then
                existing.overlapKind = overlapKind
                existing.weight = weight
                existing.workSavingsSec = workSave
                existing.sharedMobID = sharedMobID or existing.sharedMobID
                existing.sharedItemID = sharedItemID or existing.sharedItemID
            end
            return
        end
        local edge = {
            pickupQuestID = pickupQID,
            objNodeID = objNode.id,
            objQuestID = objNode.questID,
            overlapKind = overlapKind,
            weight = weight,
            workSavingsSec = workSave,
            sharedMobID = sharedMobID,
            sharedItemID = sharedItemID,
        }
        byQ[pickupQID] = edge
        local byP = self.synergyByPickup[pickupQID]
        if not byP then
            byP = {}
            self.synergyByPickup[pickupQID] = byP
        end
        byP[objNode.id] = edge
        self.synergyEdges[#self.synergyEdges + 1] = edge
    end

    local function nodesWithinDist(a, b, maxYards)
        local pa = nodePoints[a.id]
        local pb = nodePoints[b.id]
        if not pa or not pb then return false end
        for i = 1, #pa do
            local ai = pa[i]
            for j = 1, #pb do
                local bj = pb[j]
                if PairWorldDist(ai[1], ai[2], ai[3], ai[4], ai[5], bj[1], bj[2], bj[3], bj[4], bj[5]) <= maxYards then
                    return true
                end
            end
        end
        return false
    end

    -- 1. Same mob/object NPC IDs (weight 1.0)
    for mobID, list in pairs(byMobID) do
        local n = #list
        if n >= 2 and n <= 50 then
            for i = 1, n - 1 do
                local a = list[i]
                local aWork = a.estimatedWorkSeconds or 55
                for j = i + 1, n do
                    local b = list[j]
                    if a.questID ~= b.questID then
                        local save = math.max(30, math.min(90, math.floor(math.min(aWork, b.estimatedWorkSeconds or 55) * 0.90 + 0.5)))
                        recordSynergy(a.questID, b, "same_mob", 1.0, save, mobID, nil)
                        recordSynergy(b.questID, a, "same_mob", 1.0, save, mobID, nil)
                    end
                end
            end
        end
    end

    -- 2. Same quest/drop itemID within 450 yards (weight 0.95)
    for itemID, list in pairs(byItemID) do
        local n = #list
        if n >= 2 and n <= 50 then
            for i = 1, n - 1 do
                local a = list[i]
                local aWork = a.estimatedWorkSeconds or 55
                for j = i + 1, n do
                    local b = list[j]
                    if a.questID ~= b.questID and nodesWithinDist(a, b, 450) then
                        local save = math.max(30, math.min(90, math.floor(math.min(aWork, b.estimatedWorkSeconds or 55) * 0.85 + 0.5)))
                        recordSynergy(a.questID, b, "same_item", 0.95, save, nil, itemID)
                        recordSynergy(b.questID, a, "same_item", 0.95, save, nil, itemID)
                    end
                end
            end
        end
    end

    -- 3. Same spatial spawn area within 260 yards (weight 0.65)
    for cKey, list in pairs(byCell) do
        if #list <= 40 then
            local instS, cxS, cyS = cKey:match("^([^:]+):([^:]+):([^:]+)$")
            local inst = tonumber(instS) or 1
            local cx = tonumber(cxS) or 0
            local cy = tonumber(cyS) or 0
            for dx = -1, 1 do
                for dy = -1, 1 do
                    local nbKey = string.format("%d:%d:%d", inst, cx + dx, cy + dy)
                    local nbList = byCell[nbKey]
                    if nbList and #nbList <= 40 and (cKey <= nbKey) then
                        for i = 1, #list do
                            local a = list[i]
                            local aWork = a.estimatedWorkSeconds or 55
                            local startJ = (cKey == nbKey) and (i + 1) or 1
                            for j = startJ, #nbList do
                                local b = nbList[j]
                                if a.questID ~= b.questID and nodesWithinDist(a, b, CELL_YARDS) then
                                    local save = math.max(20, math.min(70, math.floor(math.min(aWork, b.estimatedWorkSeconds or 55) * 0.60 + 0.5)))
                                    recordSynergy(a.questID, b, "same_area", 0.65, save, nil, nil)
                                    recordSynergy(b.questID, a, "same_area", 0.65, save, nil, nil)
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    self.synergyBuilt = true
end

function QuestGraph:GetPickupObjectiveSynergy(pickupQuestID, objNode)
    if not self.synergyBuilt or type(pickupQuestID) ~= "number" or not objNode then
        return nil, 0, 0, nil
    end
    local best = nil
    local direct = objNode.id and self.synergyByObj[objNode.id] and self.synergyByObj[objNode.id][pickupQuestID]
    if direct then
        best = direct
    end
    if type(objNode.objectiveIndices) == "table" and objNode.questID then
        for _, idx in ipairs(objNode.objectiveIndices) do
            local nid = "obj:" .. tostring(objNode.questID) .. ":" .. tostring(idx)
            local edge = self.synergyByObj[nid] and self.synergyByObj[nid][pickupQuestID]
            if edge and (not best or edge.weight > best.weight or (edge.weight == best.weight and edge.workSavingsSec > best.workSavingsSec)) then
                best = edge
            end
        end
    end
    if best then
        return best.overlapKind, best.workSavingsSec, best.weight, best
    end
    return nil, 0, 0, nil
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
