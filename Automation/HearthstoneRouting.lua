-- Strategic Hearthstone binding recommender & opportunity-cost evaluator.
local _, CR = ...
CR = CR or _G.ChronoRoute

local HearthstoneRouting = {}
CR.Automation.HearthstoneRouting = HearthstoneRouting

HearthstoneRouting.INN_VICINITY_YARDS = 220
HearthstoneRouting.INN_HIGH_VALUE_VICINITY_YARDS = 280
HearthstoneRouting.ALREADY_BOUND_YARDS = 200
HearthstoneRouting.HUB_RETURN_RADIUS_YARDS = 220
HearthstoneRouting.FIELD_OUTBOUND_MIN_YARDS = 550
HearthstoneRouting.MIN_BIND_SAVINGS_SEC = 90
HearthstoneRouting.MIN_BIND_SAVINGS_RETAIL_SEC = 60
HearthstoneRouting.MIN_OVERWRITE_MARGIN_SEC = 60

local MAP_PCT_TO_YARDS = 40

-- Curated innkeepers for reliable hub detection & bind-name recovery when LibAPRNavigation is unavailable
HearthstoneRouting.FALLBACK_INNS = {
    { faction = "B", mapID = 1452, mapName = "Winterspring",       hubName = "Everlook",             name = "Innkeeper Vizzie",     npcID = 11118, service = "inn", x = 61.3, y = 38.8 },
    { faction = "A", mapID = 1439, mapName = "Darkshore",          hubName = "Auberdine",            name = "Innkeeper Shaussiy",   npcID = 6737,  service = "inn", x = 37.0, y = 44.1 },
    { faction = "A", mapID = 1440, mapName = "Ashenvale",          hubName = "Astranaar",            name = "Innkeeper Kimlya",     npcID = 6738,  service = "inn", x = 37.0, y = 49.2 },
    { faction = "B", mapID = 1446, mapName = "Tanaris",            hubName = "Gadgetzan",            name = "Innkeeper Fizzgrimble",npcID = 7733,  service = "inn", x = 52.5, y = 27.9 },
    { faction = "A", mapID = 1444, mapName = "Feralas",            hubName = "Feathermoon Stronghold",name = "Innkeeper Shyria",     npcID = 7736,  service = "inn", x = 30.9, y = 43.5 },
    { faction = "H", mapID = 1444, mapName = "Feralas",            hubName = "Camp Mojache",         name = "Innkeeper Greul",      npcID = 7737,  service = "inn", x = 74.8, y = 45.1 },
    { faction = "B", mapID = 1413, mapName = "The Barrens",        hubName = "Ratchet",              name = "Innkeeper Wiley",      npcID = 6791,  service = "inn", x = 62.0, y = 39.4 },
    { faction = "H", mapID = 1413, mapName = "The Barrens",        hubName = "Crossroads",           name = "Innkeeper Boorand",    npcID = 3934,  service = "inn", x = 52.0, y = 29.9 },
    { faction = "A", mapID = 1453, mapName = "Stormwind City",     hubName = "Stormwind City",       name = "Innkeeper Allison",    npcID = 6740,  service = "inn", x = 52.6, y = 65.7 },
    { faction = "A", mapID = 1455, mapName = "Ironforge",          hubName = "Ironforge",            name = "Innkeeper Firebrew",   npcID = 5111,  service = "inn", x = 18.6, y = 51.6 },
    { faction = "H", mapID = 1454, mapName = "Orgrimmar",          hubName = "Orgrimmar",            name = "Innkeeper Gryshka",    npcID = 6929,  service = "inn", x = 54.1, y = 68.4 },
    { faction = "H", mapID = 1456, mapName = "Thunder Bluff",      hubName = "Thunder Bluff",        name = "Innkeeper Pala",       npcID = 6746,  service = "inn", x = 45.8, y = 64.7 },
    { faction = "A", mapID = 1424, mapName = "Hillsbrad Foothills",hubName = "Southshore",           name = "Innkeeper Anderson",   npcID = 2352,  service = "inn", x = 51.2, y = 58.9 },
    { faction = "H", mapID = 1424, mapName = "Hillsbrad Foothills",hubName = "Tarren Mill",          name = "Innkeeper Shay",       npcID = 2388,  service = "inn", x = 62.8, y = 19.0 },
    { faction = "A", mapID = 1437, mapName = "Wetlands",           hubName = "Menethil Harbor",      name = "Innkeeper Helbrek",    npcID = 1464,  service = "inn", x = 10.7, y = 61.0 },
    { faction = "B", mapID = 1434, mapName = "Stranglethorn Vale", hubName = "Booty Bay",            name = "Innkeeper Skindle",    npcID = 6807,  service = "inn", x = 27.0, y = 77.3 },
    { faction = "B", mapID = 1451, mapName = "Silithus",           hubName = "Cenarion Hold",        name = "Calandrath",           npcID = 15174, service = "inn", x = 51.8, y = 39.2 },
    { faction = "A", mapID = 1433, mapName = "Redridge Mountains", hubName = "Lakeshire",            name = "Innkeeper Brianna",    npcID = 6727,  service = "inn", x = 27.0, y = 44.9 },
    { faction = "A", mapID = 1431, mapName = "Duskwood",           hubName = "Darkshire",            name = "Innkeeper Trelayne",   npcID = 6790,  service = "inn", x = 73.8, y = 44.4 },
    { faction = "A", mapID = 1429, mapName = "Elwynn Forest",      hubName = "Goldshire",            name = "Innkeeper Farley",     npcID = 295,   service = "inn", x = 43.8, y = 65.8 },
    { faction = "A", mapID = 1436, mapName = "Westfall",           hubName = "Sentinel Hill",        name = "Innkeeper Heather",    npcID = 8931,  service = "inn", x = 52.9, y = 53.7 },
    { faction = "A", mapID = 1426, mapName = "Dun Morogh",         hubName = "Kharanos",             name = "Innkeeper Belm",       npcID = 1247,  service = "inn", x = 47.4, y = 52.5 },
    { faction = "A", mapID = 1432, mapName = "Loch Modan",         hubName = "Thelsamar",            name = "Innkeeper Hearthstove",npcID = 6734,  service = "inn", x = 35.5, y = 48.4 },
    { faction = "A", mapID = 1438, mapName = "Teldrassil",         hubName = "Dolanaar",             name = "Innkeeper Keldamyr",   npcID = 6736,  service = "inn", x = 55.6, y = 59.8 },
    { faction = "A", mapID = 1457, mapName = "Darnassus",          hubName = "Darnassus",            name = "Innkeeper Saelienne",  npcID = 6735,  service = "inn", x = 67.4, y = 15.6 },
    { faction = "H", mapID = 1417, mapName = "Arathi Highlands",   hubName = "Hammerfall",           name = "Innkeeper Adegwa",     npcID = 9501,  service = "inn", x = 73.8, y = 32.6 },
    { faction = "A", mapID = 1425, mapName = "The Hinterlands",    hubName = "Aerie Peak",           name = "Innkeeper Thulfram",   npcID = 7744,  service = "inn", x = 14.2, y = 41.6 },
    { faction = "H", mapID = 1420, mapName = "Tirisfal Glades",    hubName = "Brill",                name = "Innkeeper Renee",      npcID = 5688,  service = "inn", x = 61.7, y = 52.1 },
    { faction = "H", mapID = 1458, mapName = "Undercity",          hubName = "Undercity",            name = "Innkeeper Norman",     npcID = 6741,  service = "inn", x = 67.7, y = 38.4 },
    { faction = "H", mapID = 1421, mapName = "Silverpine Forest",  hubName = "The Sepulcher",        name = "Innkeeper Bates",      npcID = 6739,  service = "inn", x = 43.1, y = 41.2 },
    { faction = "H", mapID = 1411, mapName = "Durotar",            hubName = "Razor Hill",           name = "Innkeeper Grosk",      npcID = 6928,  service = "inn", x = 51.5, y = 41.6 },
    { faction = "H", mapID = 1412, mapName = "Mulgore",            hubName = "Bloodhoof Village",    name = "Innkeeper Kauth",      npcID = 6747,  service = "inn", x = 46.6, y = 61.0 },
    { faction = "H", mapID = 1413, mapName = "The Barrens",        hubName = "Camp Taurajo",         name = "Innkeeper Byula",      npcID = 7714,  service = "inn", x = 45.6, y = 59.0 },
    { faction = "H", mapID = 1440, mapName = "Ashenvale",          hubName = "Splintertree Post",    name = "Innkeeper Kaylisk",    npcID = 12196, service = "inn", x = 74.0, y = 60.6 },
    { faction = "H", mapID = 1442, mapName = "Stonetalon Mountains",hubName = "Sun Rock Retreat",    name = "Innkeeper Jayka",      npcID = 7731,  service = "inn", x = 47.4, y = 62.2 },
    { faction = "H", mapID = 1441, mapName = "Thousand Needles",   hubName = "Freewind Post",        name = "Innkeeper Abeqwa",     npcID = 11106, service = "inn", x = 46.1, y = 51.5 },
    { faction = "A", mapID = 1443, mapName = "Desolace",           hubName = "Nijel's Point",        name = "Innkeeper Lyshaerya",  npcID = 11103, service = "inn", x = 66.3, y = 6.6 },
    { faction = "H", mapID = 1443, mapName = "Desolace",           hubName = "Shadowprey Village",   name = "Innkeeper Sikewa",     npcID = 11116, service = "inn", x = 24.1, y = 68.2 },
    { faction = "A", mapID = 1445, mapName = "Dustwallow Marsh",   hubName = "Theramore Isle",       name = "Innkeeper Janene",     npcID = 6272,  service = "inn", x = 66.6, y = 45.2 },
    { faction = "H", mapID = 1445, mapName = "Dustwallow Marsh",   hubName = "Brackenwall Village",  name = "Innkeeper Brolok",     npcID = nil,   service = "inn", x = 35.6, y = 31.2 },
    { faction = "H", mapID = 1434, mapName = "Stranglethorn Vale", hubName = "Grom'gol Base Camp",   name = "Innkeeper Thulbek",    npcID = 5814,  service = "inn", x = 31.5, y = 29.7 },
    { faction = "H", mapID = 1435, mapName = "Swamp of Sorrows",   hubName = "Stonard",              name = "Innkeeper Karakul",    npcID = 6930,  service = "inn", x = 45.2, y = 56.8 },
    { faction = "H", mapID = 1418, mapName = "Badlands",           hubName = "Kargath",              name = "Innkeeper Shul'kar",   npcID = 9356,  service = "inn", x = 2.8,  y = 45.8 },
}

HearthstoneRouting._indexByFlavor = {}

local IsFactionCompatible = CR.IsFactionCompatible
local NormalizeFlavorKey = CR.NormalizeFlavorKey

local function NormalizeName(str)
    if type(str) ~= "string" then return nil end
    local s = str:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    return s
end

local function PlanarDistYards(a, b)
    if not a or not b then return math.huge end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x) or a.x
        local ay = a.mapY or (a.coordSpace == "map" and a.y) or a.y
        local bx = b.mapX or (b.coordSpace == "map" and b.x) or b.x
        local by = b.mapY or (b.coordSpace == "map" and b.y) or b.y
        if ax and ay and bx and by and (ax ~= 0 or ay ~= 0) and (bx ~= 0 or by ~= 0) then
            local scale = (a.coordSpace == "map" or b.coordSpace == "map"
                or (math.abs(ax) <= 100 and math.abs(ay) <= 100 and math.abs(bx) <= 100 and math.abs(by) <= 100))
                and MAP_PCT_TO_YARDS or 1
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * scale
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        return net:PlanarDistance(a, b)
    end
    return math.huge
end

local function MakeInnPos(rec)
    if not rec or type(rec.x) ~= "number" or type(rec.y) ~= "number" or type(rec.mapID) ~= "number" then
        return nil
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local instID = rec._instID or rec.instanceID or (net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID)) or 1
    return {
        uiMapID = rec.mapID,
        instanceID = instID,
        x = rec.x,
        y = rec.y,
        z = (type(rec.z) == "number") and rec.z or nil,
        mapX = rec.x,
        mapY = rec.y,
        coordSpace = "map",
        npcID = rec.npcID,
        innName = rec.name,
        hubName = rec.hubName or rec.mapName,
    }
end

local NormalizeFactionTag = CR.NormalizeFactionTag

local function BuildMergedInnRecords(listA, listB)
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
        if type(rec) ~= "table" or rec.service ~= "inn" then return end
        if type(rec.x) ~= "number" or type(rec.y) ~= "number" or type(rec.mapID) ~= "number" then return end
        local dKey = tostring(rec.npcID or rec.name or "") .. ":" .. tostring(rec.mapID)
        local resolvedFaction
        if npcHasA[dKey] and not npcHasH[dKey] then
            resolvedFaction = "A"
        elseif npcHasH[dKey] and not npcHasA[dKey] then
            resolvedFaction = "H"
        elseif npcHasA[dKey] and npcHasH[dKey] then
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
        else
            local cur = all[idx]
            if cur.z == nil and type(rec.z) == "number" then
                local merged = {}
                for k, v in pairs(rec) do merged[k] = v end
                merged.faction = resolvedFaction
                if not merged.hubName and cur.hubName then
                    merged.hubName = cur.hubName
                end
                all[idx] = merged
            elseif rec.hubName and not cur.hubName then
                cur.hubName = rec.hubName
            end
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

local function BuildInnIndexTables(all)
    local byMap, byInst, byName = {}, {}, {}
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    for _, rec in ipairs(all) do
        local mb = byMap[rec.mapID]
        if not mb then mb = {}; byMap[rec.mapID] = mb end
        mb[#mb + 1] = rec

        local instID = rec._instID or rec.instanceID or (net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID)) or 1
        rec._instID = instID
        local ib = byInst[instID]
        if not ib then ib = {}; byInst[instID] = ib end
        ib[#ib + 1] = rec

        for pass = 1, 3 do
            local candName = (pass == 1 and rec.hubName) or (pass == 2 and rec.mapName) or (pass == 3 and rec.name)
            local nk = NormalizeName(candName)
            if nk then
                local nb = byName[nk]
                if not nb then nb = {}; byName[nk] = nb end
                nb[#nb + 1] = rec
            end
        end
    end
    return byMap, byInst, byName
end

function HearthstoneRouting:GetInnIndexForFlavor(flavor)
    if type(self._serviceOverride) == "table" then
        local all = BuildMergedInnRecords(self._serviceOverride, nil)
        local byMap, byInst, byName = BuildInnIndexTables(all)
        return { rawLen = #all, all = all, byMap = byMap, byInst = byInst, byName = byName }
    end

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

    local all = BuildMergedInnRecords(rawList, self.FALLBACK_INNS)
    local byMap, byInst, byName = BuildInnIndexTables(all)
    local built = { rawLen = rawLen, all = all, byMap = byMap, byInst = byInst, byName = byName }
    self._indexByFlavor[key] = built
    return built
end

function HearthstoneRouting:ResolveBindPosByName(bindLocation, faction, flavor)
    local norm = NormalizeName(bindLocation)
    if not norm then return nil end

    local idx = self:GetInnIndexForFlavor(flavor)
    local shortName = norm:match("^([^,]+)") or norm

    local function firstMatch(list)
        if type(list) ~= "table" then return nil end
        for _, rec in ipairs(list) do
            if IsFactionCompatible(rec.faction, faction) then
                return MakeInnPos(rec)
            end
        end
        return nil
    end

    local hit = firstMatch(idx.byName[norm]) or firstMatch(idx.byName[shortName])
    if hit then return hit end

    -- Prefix / substring match across innkeeper hubs and flight node hub prefixes
    for _, rec in ipairs(idx.all) do
        if IsFactionCompatible(rec.faction, faction) then
            local hn = NormalizeName(rec.hubName)
            local mn = NormalizeName(rec.mapName)
            local nn = NormalizeName(rec.name)
            if (hn and (norm:find(hn, 1, true) or hn:find(shortName, 1, true)))
                or (mn and (norm == mn or norm:find(mn, 1, true)))
                or (nn and norm == nn)
            then
                return MakeInnPos(rec)
            end
        end
    end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.FLIGHT_NODES) == "table" then
        for _, fn in pairs(net.FLIGHT_NODES) do
            if net:IsFactionMatch(fn.faction, faction) and type(fn.name) == "string" then
                local fnShort = NormalizeName(fn.name:match("^([^,]+)") or fn.name)
                if fnShort and (fnShort == shortName or norm:find(fnShort, 1, true)) then
                    local mapInns = idx.byMap[fn.uiMapID]
                    if mapInns then
                        local best, bestD = nil, math.huge
                        for _, rec in ipairs(mapInns) do
                            if IsFactionCompatible(rec.faction, faction) then
                                local d = PlanarDistYards(fn, MakeInnPos(rec))
                                if d < bestD then
                                    best, bestD = rec, d
                                end
                            end
                        end
                        if best and bestD <= 450 then
                            return MakeInnPos(best)
                        end
                    end
                    return {
                        uiMapID = fn.uiMapID,
                        instanceID = fn.instanceID,
                        x = fn.mapX or fn.x,
                        y = fn.mapY or fn.y,
                        mapX = fn.mapX,
                        mapY = fn.mapY,
                        coordSpace = fn.mapX and "map" or nil,
                        hubName = fn.name,
                    }
                end
            end
        end
    end

    return nil
end

function HearthstoneRouting:FindNearestInn(pos, faction, flavor, maxYards)
    if not pos then return nil, math.huge end
    local idx = self:GetInnIndexForFlavor(flavor)
    local best, bestDist = nil, math.huge

    local function scanList(list)
        if type(list) ~= "table" then return end
        for _, rec in ipairs(list) do
            if IsFactionCompatible(rec.faction, faction) then
                local innPos = MakeInnPos(rec)
                local d = PlanarDistYards(pos, innPos)
                if d < bestDist and (not maxYards or d <= maxYards) then
                    best, bestDist = rec, d
                end
            end
        end
    end

    if pos.uiMapID and idx.byMap[pos.uiMapID] then
        scanList(idx.byMap[pos.uiMapID])
    end
    if not best and (not maxYards or maxYards > 350) then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        local instID = pos.instanceID or (pos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pos.uiMapID)) or 1
        scanList(idx.byInst[instID])
    end

    return best, bestDist
end

local function NodeFirstLoc(node)
    return node and node.locations and node.locations[1] or nil
end

local function MakeWalkOnlySnapshot(snapshot)
    local copy = {}
    if type(snapshot) == "table" then
        for k, v in pairs(snapshot) do
            copy[k] = v
        end
    end
    copy.hearthReady = false
    copy.hearthCooldownRemaining = nil
    return copy
end

function HearthstoneRouting:EstimateBindSavingsForPos(bindPos, plan, snapshot, oracle)
    if not bindPos or type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return 0, 0, 0
    end
    oracle = oracle or (CR.Navigation and CR.Navigation.TravelOracle)
    local walkSnap = MakeWalkOnlySnapshot(snapshot)
    local speed = (snapshot and snapshot.travelSpeedYPS) or 11.2

    local bestReturnSaveSec = 0
    local returningQuests = {}
    local returningCount = 0
    local estimatedLoopSec = 0

    local function estimateNonHearthSec(a, b)
        if not a or not b then return 0 end
        if oracle and oracle.EstimateTravelSeconds then
            return oracle:EstimateTravelSeconds(a, b, walkSnap)
        end
        local d = PlanarDistYards(a, b)
        return (d < math.huge) and (d / speed) or 0
    end

    -- 1. Simulate forward across planned route legs (up to 16 steps)
    local prevPos = (snapshot and snapshot.position) or bindPos
    local cumWorkSec = 0
    local limit = math.min(#plan.orderedNodes, 16)
    for i = 1, limit do
        local node = plan.orderedNodes[i]
        if node and node.kind ~= "vendor" and node.kind ~= "bind_hearth" then
            local loc = NodeFirstLoc(node)
            if loc then
                local legTravel = estimateNonHearthSec(prevPos, loc)
                cumWorkSec = cumWorkSec + legTravel
                if PlanarDistYards(bindPos, loc) <= self.HUB_RETURN_RADIUS_YARDS
                    and PlanarDistYards(prevPos, bindPos) >= self.FIELD_OUTBOUND_MIN_YARDS
                then
                    local hsCost = 10 + (PlanarDistYards(bindPos, loc) / speed)
                    local save = legTravel - hsCost
                    if save > bestReturnSaveSec then
                        bestReturnSaveSec = save
                        estimatedLoopSec = math.max(estimatedLoopSec, cumWorkSec)
                    end
                    if node.questID and not returningQuests[node.questID] then
                        returningQuests[node.questID] = true
                        returningCount = returningCount + 1
                    end
                end
                cumWorkSec = cumWorkSec + (node.estimatedWorkSeconds or 15)
                prevPos = loc
            end
        end
    end

    -- 2. Inspect active quests & planned local pickups whose finishers return to bindPos after far field work
    local graph = plan.graph
    if graph and graph.quests then
        local inspectQuests = {}
        for qID in pairs((snapshot and snapshot.activeQuests) or {}) do
            inspectQuests[qID] = true
        end
        for _, node in ipairs(plan.orderedNodes) do
            if node and node.kind == "pickup" and node.questID then
                local pLoc = NodeFirstLoc(node)
                if pLoc and PlanarDistYards(bindPos, pLoc) <= 200 then
                    inspectQuests[node.questID] = true
                end
            end
        end

        for qID in pairs(inspectQuests) do
            local rec = graph.quests[qID]
            if rec then
                local finLoc = nil
                for _, fl in ipairs(rec.finishers or rec.starters or {}) do
                    if PlanarDistYards(bindPos, fl) <= self.HUB_RETURN_RADIUS_YARDS then
                        finLoc = fl
                        break
                    end
                end
                if finLoc then
                    local farthestObjLoc = nil
                    local farthestDist = 0
                    local qWorkSec = 0
                    for _, obj in ipairs(rec.objectives or {}) do
                        qWorkSec = qWorkSec + (obj.estimatedWorkSeconds or 45)
                        for _, oLoc in ipairs(obj.locations or {}) do
                            local d = PlanarDistYards(bindPos, oLoc)
                            if d < math.huge and d > farthestDist then
                                farthestDist = d
                                farthestObjLoc = oLoc
                            end
                        end
                    end
                    if farthestObjLoc and farthestDist >= self.FIELD_OUTBOUND_MIN_YARDS then
                        local retTravel = estimateNonHearthSec(farthestObjLoc, finLoc)
                        local hsCost = 10 + (PlanarDistYards(bindPos, finLoc) / speed)
                        local save = retTravel - hsCost
                        if save > bestReturnSaveSec then
                            bestReturnSaveSec = save
                        end
                        local outSec = estimateNonHearthSec(bindPos, farthestObjLoc)
                        estimatedLoopSec = math.max(estimatedLoopSec, outSec + qWorkSec)
                        if not returningQuests[qID] then
                            returningQuests[qID] = true
                            returningCount = returningCount + 1
                        end
                    end
                end
            end
        end
    end

    return bestReturnSaveSec, returningCount, estimatedLoopSec
end

function HearthstoneRouting:EvaluateBindNeed(snapshot, plan, skippedNodes, oracle)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoHearthRouting") == false then
        return nil
    end
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" or #plan.orderedNodes == 0 then
        return nil
    end

    local pos = snapshot.position
    local faction = snapshot.faction or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance"
    local flavor = snapshot.flavor or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"

    local inn, distToInn = self:FindNearestInn(pos, faction, flavor, self.INN_HIGH_VALUE_VICINITY_YARDS)
    if not inn then
        return nil
    end
    local innPos = MakeInnPos(inn)
    if not innPos then
        return nil
    end

    -- Skip if player is already bound to this inn / hub
    local curBindPos = snapshot.hearthBindPos
    if curBindPos and PlanarDistYards(curBindPos, innPos) <= self.ALREADY_BOUND_YARDS then
        return nil
    end
    local bindLocNorm = NormalizeName(snapshot.hearthBindLocation)
    if bindLocNorm then
        local hubNorm = NormalizeName(inn.hubName)
        local mapNorm = NormalizeName(inn.mapName)
        local innNorm = NormalizeName(inn.name)
        local sameMap = (curBindPos and curBindPos.uiMapID == inn.mapID) or (pos.uiMapID == inn.mapID)
        if (hubNorm and (bindLocNorm == hubNorm or bindLocNorm:find(hubNorm, 1, true)))
            or (sameMap and mapNorm and bindLocNorm:find(mapNorm, 1, true))
            or (sameMap and innNorm and bindLocNorm == innNorm)
        then
            return nil
        end
    end

    local nid = "bind_hearth:" .. tostring(inn.npcID or inn.name or inn.mapID)
    if skippedNodes and (skippedNodes[nid] or skippedNodes["bind:" .. tostring(inn.npcID or "")]) then
        return nil
    end

    local newSaveSec, returningCount, loopSec = self:EstimateBindSavingsForPos(innPos, plan, snapshot, oracle)
    if distToInn > self.INN_VICINITY_YARDS and newSaveSec < 180 then
        return nil
    end

    local minSave = (flavor == "retail") and self.MIN_BIND_SAVINGS_RETAIL_SEC or self.MIN_BIND_SAVINGS_SEC
    if newSaveSec < minSave and not (returningCount >= 2 and newSaveSec >= 65) then
        return nil
    end

    -- Do not tell player to overwrite bind if Hearthstone cooldown won't be ready in time for the loop
    local hsRem = snapshot.hearthCooldownRemaining
    if hsRem == nil then
        hsRem = (snapshot.hearthReady == false) and 3600 or 0
    end
    if hsRem > math.max(600, loopSec + 300) then
        return nil
    end

    -- Opportunity cost protection: do not overwrite an existing bind that saves comparable or more time soon
    if curBindPos then
        local curSaveSec = self:EstimateBindSavingsForPos(curBindPos, plan, snapshot, oracle)
        if newSaveSec < (curSaveSec + self.MIN_OVERWRITE_MARGIN_SEC) then
            return nil
        end
    end

    local savedRounded = math.floor(newSaveSec + 0.5)
    return {
        id = nid,
        kind = "bind_hearth",
        innName = inn.name or "Innkeeper",
        hubName = inn.hubName or inn.mapName or "Inn",
        npcID = inn.npcID,
        savedSeconds = savedRounded,
        returningQuestCount = returningCount,
        distanceYards = distToInn,
        estimatedWorkSeconds = 8,
        locations = { innPos },
    }
end

function HearthstoneRouting:InjectBindStep(plan, snapshot, skippedNodes, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    plan.orderedNodes = CR.StripPlanSteps(plan.orderedNodes, "bind_hearth")

    local node = self:EvaluateBindNeed(snapshot, plan, skippedNodes, oracle)
    if node then
        CR.InjectPlanStep(plan, "bind_hearth", node, function(cleaned)
            return (cleaned[1] and cleaned[1].kind == "vendor") and 2 or 1
        end)
        plan.hearthBindRecommended = true
    else
        plan.hearthBindRecommended = nil
    end
    return plan
end
