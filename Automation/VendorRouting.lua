-- Automatic Trash Selling & Gear Repair routing (opportunistic vicinity stop + urgent full-bag / low-durability detour).
local _, CR = ...
CR = CR or _G.ChronoRoute

local VendorRouting = {}
CR.Automation.VendorRouting = VendorRouting

VendorRouting.VICINITY_ENTER_YARDS = 180
VendorRouting.VICINITY_EXIT_YARDS = 240
VendorRouting.CRITICAL_DURABILITY_PCT = 25
VendorRouting.MERCHANT_COOLDOWN_SEC = 15

-- Curated hub fallback in case LibAPRNavigation serviceLocations is not loaded
VendorRouting.FALLBACK_VENDORS = {
    { faction = "B", mapID = 1452, mapName = "Winterspring", name = "Wixxrak", npcID = 11184, service = "repair", x = 60.2, y = 38.6 },
    { faction = "B", mapID = 1452, mapName = "Winterspring", name = "Himmik", npcID = 11187, service = "vendor", x = 61.3, y = 39.1 },
    { faction = "A", mapID = 1448, mapName = "Felwood", name = "Trull", npcID = 11104, service = "repair", x = 62.5, y = 24.4 },
    { faction = "A", mapID = 1448, mapName = "Felwood", name = "Glenn", npcID = 11103, service = "vendor", x = 62.4, y = 24.3 },
    { faction = "H", mapID = 1448, mapName = "Felwood", name = "Worb Strongbranch", npcID = 11105, service = "repair", x = 34.8, y = 53.1 },
    { faction = "B", mapID = 1450, mapName = "Moonglade", name = "Lorelae Wintersong", npcID = 12022, service = "vendor", x = 48.3, y = 40.1 },
    { faction = "A", mapID = 1440, mapName = "Ashenvale", name = "Haljan Oakheart", npcID = 3959, service = "repair", x = 37.3, y = 51.8 },
    { faction = "H", mapID = 1440, mapName = "Ashenvale", name = "Burkrum", npcID = 4195, service = "repair", x = 73.1, y = 60.6 },
    { faction = "A", mapID = 1439, mapName = "Darkshore", name = "Dalmond", npcID = 3958, service = "repair", x = 37.5, y = 41.8 },
    { faction = "B", mapID = 1446, mapName = "Tanaris", name = "Krinkle Goodsteel", npcID = 8125, service = "repair", x = 51.5, y = 28.8 },
    { faction = "A", mapID = 1444, mapName = "Feralas", name = "Brannik", npcID = 7944, service = "repair", x = 31.8, y = 45.2 },
    { faction = "H", mapID = 1444, mapName = "Feralas", name = "Lard", npcID = 8154, service = "repair", x = 74.5, y = 43.4 },
    { faction = "A", mapID = 1453, mapName = "Stormwind City", name = "Aldric Moore", npcID = 1285, service = "repair", x = 56.6, y = 61.5 },
    { faction = "A", mapID = 1455, mapName = "Ironforge", name = "Brenwyn Wintersteel", npcID = 5120, service = "repair", x = 60.2, y = 89.2 },
    { faction = "H", mapID = 1454, mapName = "Orgrimmar", name = "Borstan", npcID = 3356, service = "repair", x = 45.0, y = 68.4 },
    { faction = "H", mapID = 1456, mapName = "Thunder Bluff", name = "Taur Stonehoof", npcID = 3009, service = "repair", x = 40.0, y = 55.6 },
}

VendorRouting._indexByFlavor = {}
VendorRouting._userRequestedDetour = false
VendorRouting._dismissedSig = nil

function VendorRouting:IsDetourActive()
    return self._userRequestedDetour == true
end

function VendorRouting:RequestVendorDetour()
    self._userRequestedDetour = true
    self._dismissedSig = nil
    self._recentMerchantVisitUntil = 0
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("vendor_banner_click", true)
    end
    return true
end

function VendorRouting:CancelVendorDetour()
    self._userRequestedDetour = false
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("vendor_banner_cancel", true)
    end
    return true
end

function VendorRouting:DismissCurrentBanner(sig)
    self._dismissedSig = sig
end

local function IsFactionCompatible(recFaction, playerFaction)
    if not recFaction or recFaction == "B" or recFaction == "Neutral" or not playerFaction then
        return true
    end
    if recFaction == "A" or recFaction == "Alliance" then
        return playerFaction == "Alliance"
    end
    if recFaction == "H" or recFaction == "Horde" then
        return playerFaction == "Horde"
    end
    return true
end

local function NormalizeFlavorKey(flavor)
    if flavor == "retail" then return "retail" end
    return "forever"
end

local function ResolveVendorWorld(rec, net)
    if rec._wx and rec._wy then
        return rec._wx, rec._wy, rec._instID
    end
    if net and net.ToWorldPos then
        local w = net:ToWorldPos({
            uiMapID = rec.mapID,
            instanceID = rec._instID or rec.instanceID,
            x = rec.x,
            y = rec.y,
            mapX = rec.x,
            mapY = rec.y,
            coordSpace = "map",
        })
        if w and type(w.x) == "number" and type(w.y) == "number" and (math.abs(w.x) > 100 or math.abs(w.y) > 100) then
            rec._wx = w.x
            rec._wy = w.y
            rec._instID = w.instanceID or rec._instID or rec.instanceID or 1
            return rec._wx, rec._wy, rec._instID
        end
    end
    return nil, nil, rec._instID or rec.instanceID
end

local function NormalizeFactionTag(f)
    if f == "A" or f == "Alliance" then return "A" end
    if f == "H" or f == "Horde" then return "H" end
    return "B"
end

local function BuildMergedVendorRecords(listA, listB)
    local npcHasA, npcHasH = {}, {}
    for pass = 1, 2 do
        local list = (pass == 1) and listA or listB
        if type(list) == "table" then
            for _, rec in ipairs(list) do
                if type(rec) == "table" and type(rec.mapID) == "number" and type(rec.x) == "number" and type(rec.y) == "number" then
                    local npcKey = tostring(rec.npcID or rec.name or "") .. ":" .. tostring(rec.mapID)
                    local fTag = NormalizeFactionTag(rec.faction)
                    if fTag == "A" then
                        npcHasA[npcKey] = true
                    elseif fTag == "H" then
                        npcHasH[npcKey] = true
                    end
                end
            end
        end
    end

    local all = {}
    local seen = {}
    local function addRec(rec)
        if type(rec) ~= "table" then return end
        if rec.service ~= "repair" and rec.service ~= "vendor" then return end
        if type(rec.x) ~= "number" or type(rec.y) ~= "number" or type(rec.mapID) ~= "number" then return end
        local npcKey = tostring(rec.npcID or rec.name or "") .. ":" .. tostring(rec.mapID)
        local dKey = npcKey .. ":" .. tostring(rec.service)
        local resolvedFaction
        if npcHasA[npcKey] and not npcHasH[npcKey] then
            resolvedFaction = "A"
        elseif npcHasH[npcKey] and not npcHasA[npcKey] then
            resolvedFaction = "H"
        elseif npcHasA[npcKey] and npcHasH[npcKey] then
            resolvedFaction = "B"
        else
            resolvedFaction = NormalizeFactionTag(rec.faction)
        end
        local idx = seen[dKey]
        if not idx then
            local copy = {}
            for k, v in pairs(rec) do copy[k] = v end
            copy.faction = resolvedFaction
            all[#all + 1] = copy
            seen[dKey] = #all
        elseif all[idx].z == nil and type(rec.z) == "number" then
            local copy = {}
            for k, v in pairs(rec) do copy[k] = v end
            copy.faction = resolvedFaction
            all[idx] = copy
        end
    end

    for pass = 1, 2 do
        local list = (pass == 1) and listA or listB
        if type(list) == "table" then
            for _, rec in ipairs(list) do
                addRec(rec)
            end
        end
    end
    return all
end

function VendorRouting:GetVendorIndexForFlavor(flavor)
    local key = NormalizeFlavorKey(flavor)
    local aprNav = nil
    if _G.LibStub then
        local ok, l = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
        if ok and type(l) == "table" then aprNav = l end
    end
    local rawList = aprNav and aprNav.serviceLocations and aprNav.serviceLocations[key]
    local rawLen = type(rawList) == "table" and #rawList or 0

    local cached = self._indexByFlavor[key]
    if cached and cached.rawLen == rawLen then
        return cached
    end

    local all = BuildMergedVendorRecords(rawList, self.FALLBACK_VENDORS)

    local byMap = {}
    local byInst = {}
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    for _, rec in ipairs(all) do
        local mBucket = byMap[rec.mapID]
        if not mBucket then
            mBucket = {}
            byMap[rec.mapID] = mBucket
        end
        mBucket[#mBucket + 1] = rec
        local instID = rec.instanceID or (rec.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID)) or 1
        rec._instID = instID
        local iBucket = byInst[instID]
        if not iBucket then
            iBucket = {}
            byInst[instID] = iBucket
        end
        iBucket[#iBucket + 1] = rec
    end

    local built = { rawLen = rawLen, all = all, byMap = byMap, byInst = byInst }
    self._indexByFlavor[key] = built
    return built
end

function VendorRouting:GetVendorsForFlavor(flavor)
    if type(self._serviceOverride) == "table" then
        return BuildMergedVendorRecords(self._serviceOverride, nil)
    end
    return self:GetVendorIndexForFlavor(flavor).all
end

function VendorRouting:FindNearestVendor(pos, faction, flavor, requireRepair, maxYards)
    if not pos then return nil, math.huge end
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("VendorRouting:FindNearestVendor")

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local hasWorldPos = wPos and type(wPos.x) == "number" and type(wPos.y) == "number"
        and (math.abs(wPos.x) > 100 or math.abs(wPos.y) > 100)
    local posInst = (wPos and wPos.instanceID) or pos.instanceID
        or (pos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pos.uiMapID))
    local posMapX = pos.mapX or ((pos.coordSpace == "map") and pos.x)
    local posMapY = pos.mapY or ((pos.coordSpace == "map") and pos.y)

    local bestAny, bestAnyDistSq = nil, math.huge
    local bestRepair, bestRepairDistSq = nil, math.huge
    local maxSq = maxYards and (maxYards * maxYards) or nil
    local repairBonusSq = maxSq
    local scanCount = 0

    local function scanList(list)
        if type(list) ~= "table" or #list == 0 then return end
        for i = 1, #list do
            local rec = list[i]
            scanCount = scanCount + 1
            if (rec.service == "repair" or rec.service == "vendor")
                and IsFactionCompatible(rec.faction, faction)
            then
                local recInst = rec._instID or rec.instanceID
                    or (rec.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID))
                if not posInst or not recInst or posInst == recInst then
                    local dSq = math.huge
                    if hasWorldPos then
                        local wx, wy = ResolveVendorWorld(rec, net)
                        if wx and wy then
                            local dx, dy = wPos.x - wx, wPos.y - wy
                            dSq = dx * dx + dy * dy
                        end
                    end
                    if dSq == math.huge and pos.uiMapID and rec.mapID and pos.uiMapID == rec.mapID and posMapX and posMapY then
                        local dx = (posMapX - rec.x) * 40
                        local dy = (posMapY - rec.y) * 40
                        dSq = dx * dx + dy * dy
                    end
                    if dSq < math.huge and (not maxSq or dSq <= maxSq) then
                        if dSq < bestAnyDistSq then
                            bestAnyDistSq = dSq
                            bestAny = rec
                        end
                        if rec.service == "repair" and dSq < bestRepairDistSq then
                            bestRepairDistSq = dSq
                            bestRepair = rec
                        end
                    end
                end
            end
        end
    end

    if type(self._serviceOverride) == "table" then
        scanList(BuildMergedVendorRecords(self._serviceOverride, nil))
    else
        local index = self:GetVendorIndexForFlavor(flavor)
        local mapList = pos.uiMapID and index.byMap and index.byMap[pos.uiMapID]
        if maxYards then
            scanList(mapList)
        else
            scanList(mapList)
            if not bestAny or (requireRepair and not bestRepair) then
                local instList = (posInst and index.byInst and index.byInst[posInst]) or index.all
                scanList(instList)
            end
        end
    end
    self._lastScanCount = scanCount

    local bestAnyDist = (bestAnyDistSq < math.huge) and math.sqrt(bestAnyDistSq) or math.huge
    local bestRepairDist = (bestRepairDistSq < math.huge) and math.sqrt(bestRepairDistSq) or math.huge
    if prof and t0 then prof:End("VendorRouting:FindNearestVendor", t0, m0) end

    if requireRepair then
        return bestRepair, bestRepairDist
    end
    if bestRepair and (not bestAny or bestRepairDist <= (bestAnyDist + 60) or (repairBonusSq and bestRepairDist <= maxYards)) then
        return bestRepair, bestRepairDist
    end
    return bestAny, bestAnyDist
end

function VendorRouting:EvaluateNeed(snapshot, currentPlan, skippedNodes, opts)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoVendorRouting") == false then
        return nil
    end
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end

    local forceRoute = (self._userRequestedDetour == true) or (opts and opts.forceRoute == true)
    local freeSlots = snapshot.freeBagSlots
    local lowestDur = snapshot.lowestDurability or 100
    local now = _G.GetTime and _G.GetTime() or 0
    if not forceRoute and (self._recentMerchantVisitUntil or 0) > now then
        local stillCritical = (type(freeSlots) == "number" and freeSlots <= 2) or (lowestDur <= 15)
        if not stillCritical then
            return nil
        end
    end

    local trashCount = snapshot.trashCount or 0
    local hasTrash = (snapshot.hasTrash == true) or (trashCount > 0)
    local damagedSlots = snapshot.damagedSlots or 0
    local hasDamagedGear = (snapshot.hasDamagedGear == true) or (damagedSlots > 0) or (lowestDur < 100)

    local sellTrashEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoSellTrash") == false)
    local repairEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairGear") == false)
    if not sellTrashEnabled then hasTrash = false end
    if not repairEnabled then hasDamagedGear = false end

    local freeThreshold = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorFreeSlots")) or 4
    local critDurPct = (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairCriticalPct")) or self.CRITICAL_DURABILITY_PCT
    local enterYards = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorVicinityYards")) or self.VICINITY_ENTER_YARDS
    local exitYards = math.max(enterYards + 60, self.VICINITY_EXIT_YARDS)

    local urgentBags = (type(freeSlots) == "number") and (freeSlots <= freeThreshold) and (hasTrash or freeSlots <= 2)
    local urgentRepair = (lowestDur <= critDurPct) and hasDamagedGear
    local isUrgent = urgentBags or urgentRepair
    local wantsStop = hasTrash or hasDamagedGear

    if not isUrgent and not wantsStop then
        return nil
    end

    local head = currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
    local alreadyActive = (head and head.kind == "vendor" and not head.urgent) == true
    local maxYards = nil
    if not isUrgent and not forceRoute then
        maxYards = alreadyActive and exitYards or enterYards
    end

    local vendor, dist = self:FindNearestVendor(
        snapshot.position, snapshot.faction, snapshot.flavor, hasDamagedGear, maxYards
    )
    if not vendor and hasDamagedGear and hasTrash then
        vendor, dist = self:FindNearestVendor(
            snapshot.position, snapshot.faction, snapshot.flavor, false, maxYards
        )
    end
    if not vendor then
        return nil
    end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    -- Keep the active vendor when a co-located shopkeeper is negligibly closer to avoid A* thrashing
    if head and head.kind == "vendor" and head.locations and head.locations[1]
        and not (skippedNodes and skippedNodes[head.id])
        and (not hasDamagedGear or head.canRepair or vendor.service ~= "repair")
    then
        local hLoc = head.locations[1]
        local headDist = (net and net.PlanarDistance) and net:PlanarDistance(snapshot.position, hLoc) or math.huge
        if headDist == math.huge and snapshot.position.uiMapID and hLoc.uiMapID and snapshot.position.uiMapID == hLoc.uiMapID then
            local ax = snapshot.position.mapX or ((snapshot.position.coordSpace == "map") and snapshot.position.x)
            local ay = snapshot.position.mapY or ((snapshot.position.coordSpace == "map") and snapshot.position.y)
            local hx = hLoc.mapX or hLoc.x
            local hy = hLoc.mapY or hLoc.y
            if ax and ay and hx and hy then
                headDist = math.sqrt((ax - hx) ^ 2 + (ay - hy) ^ 2) * 40
            end
        end
        if headDist < math.huge and (not maxYards or headDist <= maxYards) and headDist <= (dist + 40) then
            vendor = {
                npcID = head.npcID,
                name = head.vendorName,
                service = head.canRepair and "repair" or "vendor",
                mapID = hLoc.uiMapID,
                instanceID = hLoc.instanceID,
                x = hLoc.mapX or hLoc.x,
                y = hLoc.mapY or hLoc.y,
                z = hLoc.z,
            }
            dist = headDist
        end
    end

    local nid = "vendor:" .. tostring(vendor.npcID or vendor.name or "npc")
    if skippedNodes and skippedNodes[nid] then
        return nil
    end

    local instID = vendor.instanceID or (vendor.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(vendor.mapID)) or 1
    local reason = urgentBags and "bags_full"
        or (urgentRepair and "low_durability")
        or "vicinity"

    return {
        id = nid,
        kind = "vendor",
        urgent = isUrgent,
        reason = reason,
        vendorName = vendor.name or "Vendor",
        npcID = vendor.npcID,
        canRepair = (vendor.service == "repair"),
        needsRepair = hasDamagedGear and (vendor.service == "repair"),
        hasTrash = hasTrash,
        trashCount = trashCount,
        lowestDurability = lowestDur,
        freeBagSlots = freeSlots,
        distanceYards = dist,
        estimatedWorkSeconds = 10,
        locations = {
            {
                uiMapID = vendor.mapID,
                instanceID = instID,
                x = vendor.x,
                y = vendor.y,
                z = (type(vendor.z) == "number") and vendor.z or nil,
                mapX = vendor.x,
                mapY = vendor.y,
                coordSpace = "map",
                npcID = vendor.npcID,
            },
        },
    }
end

local function BuildBannerSig(node)
    if not node then return nil end
    return string.format("%s:%s:%s", tostring(node.id), node.urgent and "1" or "0", tostring(node.reason or ""))
end

function VendorRouting:GetBannerRecommendation(snapshot, currentPlan, skippedNodes)
    if self._userRequestedDetour == true then
        local activeNode = (currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
            and currentPlan.orderedNodes[1].kind == "vendor" and currentPlan.orderedNodes[1])
            or self:EvaluateNeed(snapshot, currentPlan, skippedNodes, { forceRoute = true })
        if activeNode then
            return activeNode, BuildBannerSig(activeNode), true
        end
        return nil, nil, false
    end

    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    if vendorMode == "auto" then
        return nil, nil, false
    end

    local node = (currentPlan and currentPlan.vendorRecommendation)
        or self:EvaluateNeed(snapshot, currentPlan, skippedNodes)
    if not node then
        return nil, nil, false
    end
    local sig = BuildBannerSig(node)
    if self._dismissedSig and self._dismissedSig == sig then
        return nil, sig, false
    end
    return node, sig, false
end

function VendorRouting:InjectVendorStep(plan, snapshot, skippedNodes)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    local node = self:EvaluateNeed(snapshot, plan, skippedNodes)
    local cleaned = {}
    for _, existing in ipairs(plan.orderedNodes) do
        if existing and existing.kind ~= "vendor" then
            cleaned[#cleaned + 1] = existing
        end
    end

    plan.vendorRecommendation = node
    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    local shouldInject = (node ~= nil) and (vendorMode == "auto" or self._userRequestedDetour == true)
    if shouldInject then
        table.insert(cleaned, 1, node)
        plan.vendorStepActive = true
    else
        plan.vendorStepActive = nil
    end
    plan.orderedNodes = cleaned
    return plan
end

function VendorRouting:ShouldRefreshBanner(currentPlan, pos, snapshot)
    if CR.Config and CR.Config.Get and CR.Config:Get("showVendorBanner") == false then
        return false
    end
    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    if vendorMode == "auto" and self._userRequestedDetour ~= true then
        return false
    end
    local oldRec = currentPlan and currentPlan.vendorRecommendation
    local oldSig = BuildBannerSig(oldRec)
    local evalSnap = {}
    if type(snapshot) == "table" then
        for k, v in pairs(snapshot) do evalSnap[k] = v end
    end
    evalSnap.position = pos or evalSnap.position
    local newRec = self:EvaluateNeed(evalSnap, currentPlan, nil)
    local newSig = BuildBannerSig(newRec)
    if oldSig ~= newSig then
        if currentPlan then currentPlan.vendorRecommendation = newRec end
        return true
    end
    return false
end

function VendorRouting:ShouldTriggerLiveUpdate(currentPlan, pos, snapshot, useSnapshotCache)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoVendorRouting") == false then
        return false
    end
    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    if vendorMode ~= "auto" and self._userRequestedDetour ~= true then
        return false
    end
    if (snapshot and (snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost))
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return false
    end
    if not pos or type(currentPlan) ~= "table" or type(currentPlan.orderedNodes) ~= "table" then
        return false
    end

    local head = currentPlan.orderedNodes[1]
    local second = currentPlan.orderedNodes[2]
    local hasVendor = (head ~= nil and head.kind == "vendor") or (second ~= nil and second.kind == "vendor")

    local trashCount, lowestDur, damagedSlots, freeSlots
    if useSnapshotCache and type(snapshot) == "table" and snapshot.trashCount ~= nil then
        trashCount = snapshot.trashCount or 0
        lowestDur = snapshot.lowestDurability or 100
        damagedSlots = snapshot.damagedSlots or 0
        freeSlots = snapshot.freeBagSlots
    else
        local cap = CR.Compat and CR.Compat.CharacterAPI
        local hasLiveBags = (_G.C_Container and type(_G.C_Container.GetContainerNumSlots) == "function")
            or type(_G.GetContainerNumSlots) == "function"
        local hasLiveDur = type(_G.GetInventoryItemDurability) == "function"

        if hasLiveBags and cap and cap.GetTrashInfo then
            trashCount = cap:GetTrashInfo()
        else
            trashCount = (snapshot and snapshot.trashCount) or 0
        end

        if hasLiveDur and cap and cap.GetDurabilityInfo then
            lowestDur, damagedSlots = cap:GetDurabilityInfo()
        else
            lowestDur = (snapshot and snapshot.lowestDurability) or 100
            damagedSlots = (snapshot and snapshot.damagedSlots) or 0
        end

        freeSlots = (hasLiveBags and cap and cap.GetFreeBagSlots and cap:GetFreeBagSlots()) or nil
        if freeSlots == nil then
            freeSlots = snapshot and snapshot.freeBagSlots
        end
    end

    local evalSnap = {
        flavor = (snapshot and snapshot.flavor) or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever",
        faction = (snapshot and snapshot.faction) or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance",
        position = pos,
        onTaxi = snapshot and snapshot.onTaxi or false,
        freeBagSlots = freeSlots,
        trashCount = trashCount,
        hasTrash = trashCount > 0,
        lowestDurability = lowestDur,
        damagedSlots = damagedSlots,
        hasDamagedGear = (damagedSlots or 0) > 0 or (lowestDur or 100) < 100,
    }

    local skippedNodes = nil
    if CR.Config and CR.Config.GetSkippedLookup then
        local _, sn = CR.Config:GetSkippedLookup(snapshot and snapshot.activeQuests)
        skippedNodes = sn
    end

    local wantNode = self:EvaluateNeed(evalSnap, currentPlan, skippedNodes)
    if hasVendor ~= (wantNode ~= nil) then
        return true
    end
    return false
end

function VendorRouting:OnMerchantShow()
    local sellTrash = not (CR.Config and CR.Config.Get and CR.Config:Get("autoSellTrash") == false)
    local repairGear = not (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairGear") == false)

    if sellTrash then
        if _G.C_MerchantFrame and type(_G.C_MerchantFrame.SellAllJunkItems) == "function" then
            pcall(_G.C_MerchantFrame.SellAllJunkItems)
        else
            local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
            local cInfo = _G.C_Container and _G.C_Container.GetContainerItemInfo
            local useItem = (_G.C_Container and _G.C_Container.UseContainerItem) or _G.UseContainerItem
            if type(getNumSlots) == "function" and type(useItem) == "function" then
                local maxBag = _G.NUM_BAG_SLOTS or 4
                for bag = 0, maxBag do
                    local okN, numSlots = pcall(getNumSlots, bag)
                    if okN and type(numSlots) == "number" and numSlots > 0 then
                        for slot = 1, numSlots do
                            local quality, noValue
                            if type(cInfo) == "function" then
                                local okI, info = pcall(cInfo, bag, slot)
                                if okI and type(info) == "table" then
                                    quality = info.quality
                                    noValue = info.hasNoValue
                                end
                            elseif type(_G.GetContainerItemInfo) == "function" then
                                local okI, _, _, _, q, _, _, _, _, nv = pcall(_G.GetContainerItemInfo, bag, slot)
                                if okI then
                                    quality = q
                                    noValue = nv
                                end
                            end
                            if quality == 0 and not noValue then
                                pcall(useItem, bag, slot)
                            end
                        end
                    end
                end
            end
        end
    end

    if repairGear and type(_G.CanMerchantRepair) == "function" and _G.CanMerchantRepair() then
        local getCost = _G.GetRepairAllCost
        local getMoney = _G.GetMoney
        local repairAll = _G.RepairAllItems
        if type(getCost) == "function" and type(repairAll) == "function" then
            local okC, cost, canRepair = pcall(getCost)
            local money = type(getMoney) == "function" and getMoney() or 0
            if okC and canRepair and type(cost) == "number" and cost > 0 and money >= cost then
                pcall(repairAll, false)
            end
        end
    end

    local now = _G.GetTime and _G.GetTime() or 0
    self._recentMerchantVisitUntil = now + self.MERCHANT_COOLDOWN_SEC
end

function VendorRouting:OnMerchantClosed()
    local wasDetour = (self._userRequestedDetour == true)
    self._userRequestedDetour = false
    self._dismissedSig = nil
    local now = _G.GetTime and _G.GetTime() or 0
    self._recentMerchantVisitUntil = now + self.MERCHANT_COOLDOWN_SEC
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(wasDetour and "merchant_detour_resumed" or "merchant_closed", true)
    end
end
