-- Automatic Trash Selling & Gear Repair routing (opportunistic vicinity stop + urgent full-bag / low-durability detour).
local _, CR = ...
CR = CR or _G.ChronoRoute

local VendorRouting = {}
CR.Automation.VendorRouting = VendorRouting

local blizzBagBadges = setmetatable({}, { __mode = "k" })

VendorRouting.VICINITY_ENTER_YARDS = 180
VendorRouting.VICINITY_EXIT_YARDS = 240
VendorRouting.HUB_INTERLEAVE_MAX_YARDS = 80
VendorRouting.CRITICAL_DURABILITY_PCT = 25
VendorRouting.PRE_DUNGEON_REPAIR_PCT = 90
VendorRouting.MERCHANT_COOLDOWN_SEC = 15

local function IsPreDungeonContext(plan, cleanedNodes)
    local steps = cleanedNodes or (plan and plan.orderedNodes)
    local qMap = plan and plan.graph and plan.graph.quests
    local checked = 0
    if type(steps) == "table" then
        for _, st in ipairs(steps) do
            if st then
                local k = st.kind
                local isEphemeral = (k == "vendor" or k == "auction" or k == "bank"
                    or k == "bind_hearth" or k == "dead_release" or k == "corpse_run"
                    or k == "spirit_healer" or k == "prof_trainer" or k == "prof_recipe")
                if not isEphemeral then
                    checked = checked + 1
                    local loc1 = st.locations and st.locations[1]
                    local qRec = st.questID and qMap and qMap[st.questID]
                    local isDungEntry = (k == "dungeon")
                        or (loc1 and loc1.isDungeonEntrance == true)
                        or (qRec and qRec.isDungeon == true and k ~= "pickup")
                    if isDungEntry then
                        return true, (checked == 1)
                    end
                    if checked >= 4 then
                        break
                    end
                end
            end
        end
    end
    if plan and plan.mode == "dungeon_prep" then
        return true, (checked == 0)
    end
    return false, false
end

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
    { faction = "A", mapID = 1457, mapName = "Darnassus", name = "Ariyell Skyshadow", npcID = 4203, service = "repair", x = 58.6, y = 44.6 },
    { faction = "H", mapID = 1454, mapName = "Orgrimmar", name = "Borstan", npcID = 3356, service = "repair", x = 45.0, y = 68.4 },
    { faction = "H", mapID = 1456, mapName = "Thunder Bluff", name = "Taur Stonehoof", npcID = 3009, service = "repair", x = 40.0, y = 55.6 },
    { faction = "H", mapID = 1458, mapName = "Undercity", name = "Charles Seaton", npcID = 4555, service = "repair", x = 77.2, y = 49.4 },
    { faction = "A", mapID = 1429, mapName = "Elwynn Forest", name = "Godric Rothgar", npcID = 1213, service = "repair", x = 47.7, y = 41.4 },
    { faction = "A", mapID = 1429, mapName = "Elwynn Forest", name = "Corina Steele", npcID = 54, service = "repair", x = 41.5, y = 65.9 },
    { faction = "A", mapID = 1436, mapName = "Westfall", name = "Quartermaster Lewis", npcID = 491, service = "repair", x = 57.0, y = 47.2 },
    { faction = "A", mapID = 1433, mapName = "Redridge Mountains", name = "Kara Adams", npcID = 3093, service = "repair", x = 29.9, y = 44.5 },
    { faction = "A", mapID = 1431, mapName = "Duskwood", name = "Morgus", npcID = 229, service = "repair", x = 73.6, y = 47.6 },
    { faction = "A", mapID = 1426, mapName = "Dun Morogh", name = "Kreg Bilmn", npcID = 1682, service = "repair", x = 47.2, y = 52.4 },
    { faction = "A", mapID = 1432, mapName = "Loch Modan", name = "Cliff Hadin", npcID = 1686, service = "repair", x = 35.6, y = 49.0 },
    { faction = "A", mapID = 1437, mapName = "Wetlands", name = "Wenna Silkbeard", npcID = 2679, service = "repair", x = 10.6, y = 60.5 },
    { faction = "A", mapID = 1424, mapName = "Hillsbrad Foothills", name = "Brannock", npcID = 2382, service = "repair", x = 51.0, y = 57.8 },
    { faction = "H", mapID = 1424, mapName = "Hillsbrad Foothills", name = "Ott", npcID = 2401, service = "repair", x = 60.4, y = 26.2 },
    { faction = "A", mapID = 1417, mapName = "Arathi Highlands", name = "Jannos Ironwill", npcID = 2816, service = "repair", x = 46.0, y = 47.6 },
    { faction = "H", mapID = 1417, mapName = "Arathi Highlands", name = "Mu'uta", npcID = 2848, service = "repair", x = 74.2, y = 33.8 },
    { faction = "A", mapID = 1425, mapName = "The Hinterlands", name = "Harggan", npcID = 8160, service = "repair", x = 13.4, y = 44.0 },
    { faction = "A", mapID = 1438, mapName = "Teldrassil", name = "Keina", npcID = 3608, service = "repair", x = 59.3, y = 41.1 },
    { faction = "A", mapID = 1438, mapName = "Teldrassil", name = "Aldia", npcID = 3610, service = "repair", x = 55.6, y = 59.9 },
    { faction = "H", mapID = 1420, mapName = "Tirisfal Glades", name = "Archibald Kava", npcID = 2117, service = "repair", x = 31.8, y = 66.2 },
    { faction = "H", mapID = 1420, mapName = "Tirisfal Glades", name = "Oliver Dwor", npcID = 2119, service = "repair", x = 60.2, y = 53.0 },
    { faction = "H", mapID = 1421, mapName = "Silverpine Forest", name = "Wallie", npcID = 3541, service = "repair", x = 44.8, y = 39.6 },
    { faction = "H", mapID = 1411, mapName = "Durotar", name = "Rarc", npcID = 3161, service = "repair", x = 42.6, y = 67.2 },
    { faction = "H", mapID = 1411, mapName = "Durotar", name = "Wuark", npcID = 3166, service = "repair", x = 52.0, y = 40.6 },
    { faction = "H", mapID = 1412, mapName = "Mulgore", name = "Kawnie Softbreeze", npcID = 3076, service = "repair", x = 45.4, y = 76.2 },
    { faction = "H", mapID = 1412, mapName = "Mulgore", name = "Mahnott Roughwound", npcID = 3079, service = "repair", x = 45.8, y = 58.6 },
    { faction = "H", mapID = 1413, mapName = "The Barrens", name = "Nargal Deatheye", npcID = 3485, service = "repair", x = 51.2, y = 29.2 },
    { faction = "B", mapID = 1413, mapName = "The Barrens", name = "Jazzik", npcID = 3499, service = "repair", x = 62.6, y = 38.4 },
    { faction = "H", mapID = 1413, mapName = "The Barrens", name = "Sanuye Runetotem", npcID = 10378, service = "repair", x = 45.0, y = 58.8 },
    { faction = "H", mapID = 1442, mapName = "Stonetalon Mountains", name = "Brawn", npcID = 4082, service = "repair", x = 45.0, y = 59.8 },
    { faction = "H", mapID = 1441, mapName = "Thousand Needles", name = "Starn", npcID = 4878, service = "repair", x = 45.8, y = 50.6 },
    { faction = "A", mapID = 1443, mapName = "Desolace", name = "Ullanna", npcID = 8158, service = "repair", x = 66.2, y = 7.4 },
    { faction = "H", mapID = 1443, mapName = "Desolace", name = "Tukk", npcID = 12043, service = "repair", x = 25.4, y = 68.4 },
    { faction = "A", mapID = 1445, mapName = "Dustwallow Marsh", name = "Caz Twosprocket", npcID = 4899, service = "repair", x = 64.6, y = 50.4 },
    { faction = "H", mapID = 1445, mapName = "Dustwallow Marsh", name = "Gruul Darkblade", npcID = 4880, service = "repair", x = 35.6, y = 31.8 },
    { faction = "B", mapID = 1434, mapName = "Stranglethorn Vale", name = "Kelsey Yance", npcID = 2838, service = "repair", x = 28.2, y = 74.4 },
    { faction = "H", mapID = 1434, mapName = "Stranglethorn Vale", name = "Uthok", npcID = 1147, service = "repair", x = 31.6, y = 28.0 },
    { faction = "H", mapID = 1435, mapName = "Swamp of Sorrows", name = "Banalash", npcID = 984, service = "repair", x = 44.8, y = 56.6 },
    { faction = "H", mapID = 1418, mapName = "Badlands", name = "Jazzrik", npcID = 2806, service = "repair", x = 42.4, y = 52.6 },
    { faction = "B", mapID = 1449, mapName = "Un'Goro Crater", name = "Nergal", npcID = 10360, service = "repair", x = 43.2, y = 7.8 },
    { faction = "B", mapID = 1451, mapName = "Silithus", name = "Vargus", npcID = 15176, service = "repair", x = 51.2, y = 38.2 },
    { faction = "B", mapID = 1423, mapName = "Eastern Plaguelands", name = "Quartermaster Miranda Breechlock", npcID = 11536, service = "repair", x = 75.8, y = 54.0 },
}

VendorRouting._indexByFlavor = {}
VendorRouting._bankIndexByFlavor = {}
VendorRouting._userRequestedDetour = false
VendorRouting._dismissedSig = nil
VendorRouting._userRequestedAHDetour = false
VendorRouting._dismissedAHSig = nil
VendorRouting._userRequestedAHBuyDetour = false
VendorRouting._dismissedAHBuySig = nil
VendorRouting._recentAHVisitUntil = 0
VendorRouting._userRequestedBankDetour = false

VendorRouting.FALLBACK_BANKERS = {
    { faction = "A", mapID = 1453, mapName = "Stormwind City",     name = "Olivia Burnside",    npcID = 2455,  service = "bank", x = 64.1, y = 80.5 },
    { faction = "A", mapID = 1455, mapName = "Ironforge",          name = "Barnum Stonemantle", npcID = 2460,  service = "bank", x = 35.0, y = 58.4 },
    { faction = "A", mapID = 1457, mapName = "Darnassus",          name = "Idriana",            npcID = 4155,  service = "bank", x = 39.6, y = 42.6 },
    { faction = "H", mapID = 1454, mapName = "Orgrimmar",          name = "Karus",              npcID = 3309,  service = "bank", x = 49.6, y = 69.1 },
    { faction = "H", mapID = 1456, mapName = "Thunder Bluff",      name = "Torn",               npcID = 2996,  service = "bank", x = 47.6, y = 58.6 },
    { faction = "H", mapID = 1458, mapName = "Undercity",          name = "Randolph Montague",  npcID = 2458,  service = "bank", x = 65.9, y = 43.4 },
    { faction = "B", mapID = 1434, mapName = "Stranglethorn Vale", name = "Viznik Goldgrubber", npcID = 2625,  service = "bank", x = 26.5, y = 76.6 },
    { faction = "B", mapID = 1446, mapName = "Tanaris",            name = "Qizzik",             npcID = 8124,  service = "bank", x = 52.4, y = 29.0 },
    { faction = "B", mapID = 1452, mapName = "Winterspring",       name = "Izzy Coppergrab",    npcID = 13917, service = "bank", x = 61.5, y = 37.0 },
}

VendorRouting.AUCTIONEERS = {
    { faction = "A", mapID = 1453, mapName = "Stormwind City",     name = "Auctioneer Fitch",    npcID = 8719,  x = 61.4, y = 71.2 },
    { faction = "A", mapID = 1455, mapName = "Ironforge",          name = "Auctioneer Buckler",  npcID = 8670,  x = 25.8, y = 75.5 },
    { faction = "A", mapID = 1457, mapName = "Darnassus",          name = "Auctioneer Golothas", npcID = 8723,  x = 56.6, y = 52.8 },
    { faction = "H", mapID = 1454, mapName = "Orgrimmar",          name = "Auctioneer Wabang",   npcID = 8724,  x = 55.8, y = 64.0 },
    { faction = "H", mapID = 1456, mapName = "Thunder Bluff",      name = "Auctioneer Stampi",   npcID = 8672,  x = 40.2, y = 51.8 },
    { faction = "H", mapID = 1458, mapName = "Undercity",          name = "Auctioneer Stockton", npcID = 8721,  x = 60.8, y = 48.2 },
    { faction = "B", mapID = 1446, mapName = "Tanaris",            name = "Auctioneer Beardo",   npcID = 9859,  x = 52.4, y = 28.0, neutral = true },
    { faction = "B", mapID = 1452, mapName = "Winterspring",       name = "Auctioneer Grizzlin", npcID = 15678, x = 61.2, y = 38.4, neutral = true },
    { faction = "B", mapID = 1434, mapName = "Stranglethorn Vale", name = "Auctioneer Graves",   npcID = 9858,  x = 27.0, y = 76.9, neutral = true },
}

function VendorRouting:FormatCopper(copper)
    local c = math.floor(math.max(0, tonumber(copper) or 0) + 0.5)
    local g = math.floor(c / 10000)
    local s = math.floor((c % 10000) / 100)
    local remC = c % 100
    if g > 0 then
        return s > 0 and string.format("%dg %ds", g, s) or string.format("%dg", g)
    elseif s > 0 then
        return string.format("%ds", s)
    end
    return string.format("%dc", remC)
end

function VendorRouting:IsAuctionatorAvailable()
    if CR.Config and CR.Config.Get and CR.Config:Get("enableAuctionatorPricing") == false then
        return false
    end
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    return type(api) == "table" and (type(api.GetAuctionPriceByItemID) == "function" or type(api.GetAuctionPriceByItemLink) == "function")
end

function VendorRouting:GetAuctionatorPrices(itemID, itemLink)
    if not self:IsAuctionatorAvailable() then
        return nil, nil
    end
    local api = _G.Auctionator.API.v1
    local ahUnit = nil
    if type(itemLink) == "string" and itemLink ~= "" and type(api.GetAuctionPriceByItemLink) == "function" then
        local ok, p = pcall(api.GetAuctionPriceByItemLink, "ChronoRoute", itemLink)
        if ok and type(p) == "number" and p > 0 then ahUnit = p end
    end
    if not ahUnit and type(itemID) == "number" and itemID > 0 and type(api.GetAuctionPriceByItemID) == "function" then
        local ok, p = pcall(api.GetAuctionPriceByItemID, "ChronoRoute", itemID)
        if ok and type(p) == "number" and p > 0 then ahUnit = p end
    end

    local vendorUnit = nil
    if type(itemLink) == "string" and itemLink ~= "" and type(api.GetVendorPriceByItemLink) == "function" then
        local ok, vp = pcall(api.GetVendorPriceByItemLink, "ChronoRoute", itemLink)
        if ok and type(vp) == "number" and vp >= 0 then vendorUnit = vp end
    end
    if vendorUnit == nil and type(itemID) == "number" and itemID > 0 and type(api.GetVendorPriceByItemID) == "function" then
        local ok, vp = pcall(api.GetVendorPriceByItemID, "ChronoRoute", itemID)
        if ok and type(vp) == "number" and vp >= 0 then vendorUnit = vp end
    end
    if vendorUnit == nil then
        local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
        if type(getInfo) == "function" and (itemLink or itemID) then
            local ok, _, _, _, _, _, _, _, _, _, _, sellPrice = pcall(getInfo, itemLink or itemID)
            if ok and type(sellPrice) == "number" and sellPrice >= 0 then
                vendorUnit = sellPrice
            end
        end
    end
    return ahUnit, vendorUnit
end

function VendorRouting:GetAuctionatorPriceAge(itemID, itemLink)
    if not self:IsAuctionatorAvailable() then
        return nil
    end
    local api = _G.Auctionator.API.v1
    if type(itemLink) == "string" and itemLink ~= "" and type(api.GetAuctionAgeByItemLink) == "function" then
        local ok, age = pcall(api.GetAuctionAgeByItemLink, "ChronoRoute", itemLink)
        if ok and type(age) == "number" and age >= 0 then
            return math.floor(age)
        end
    end
    if type(itemID) == "number" and itemID > 0 and type(api.GetAuctionAgeByItemID) == "function" then
        local ok, age = pcall(api.GetAuctionAgeByItemID, "ChronoRoute", itemID)
        if ok and type(age) == "number" and age >= 0 then
            return math.floor(age)
        end
    end
    return nil
end

function VendorRouting:FormatPriceAge(ageDays)
    if type(ageDays) ~= "number" or ageDays < 0 then return nil end
    local d = math.floor(ageDays)
    if d == 0 then return "today" end
    return string.format("%dd ago", d)
end

function VendorRouting:SearchItemInAuctionator(itemName)
    if type(itemName) ~= "string" or itemName == "" then return false end
    local ahOpen = (_G.AuctionHouseFrame and _G.AuctionHouseFrame.IsShown and _G.AuctionHouseFrame:IsShown())
        or (_G.AuctionFrame and _G.AuctionFrame.IsShown and _G.AuctionFrame:IsShown())
    if not ahOpen then return false end
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    if type(api) ~= "table" or type(api.MultiSearchExact) ~= "function" then
        return false
    end
    local ok = pcall(api.MultiSearchExact, "ChronoRoute", { itemName })
    return ok == true
end

function VendorRouting:EvaluateItemAuctionProfit(itemID, itemLink, stackCount, quality, isBound, classID, subClassID, ahCutPct)
    if isBound == true or itemID == 6948 then
        return nil
    end
    if classID == 12 or classID == 6 or (classID == 0 and subClassID == 5) then
        return nil
    end
    local ahUnit, vendorUnit = self:GetAuctionatorPrices(itemID, itemLink)
    if type(ahUnit) ~= "number" or ahUnit <= 0 then
        return nil
    end

    local cut = ahCutPct or (CR.Config and CR.Config.Get and CR.Config:Get("ahCutPct")) or 0.05
    local depPct = (CR.Config and CR.Config.Get and CR.Config:Get("ahDepositPct")) or 0.15
    local qty = math.max(1, tonumber(stackCount) or 1)
    local vUnit = math.max(0, tonumber(vendorUnit) or 0)
    local vendorTotal = math.floor(vUnit * qty)
    local grossAH = math.floor(ahUnit * qty)
    local ahCutCopper = math.floor(grossAH * cut)
    local depositCopper = math.floor(vendorTotal * depPct)
    local netAH = grossAH - ahCutCopper - depositCopper
    local netGain = netAH - vendorTotal
    local minGain = (CR.Config and CR.Config.Get and CR.Config:Get("ahMinItemProfitCopper")) or 5000

    return {
        isWorthAH = (netAH > vendorTotal) and (netGain >= minGain),
        ahUnit = ahUnit,
        vendorUnit = vUnit,
        vendorTotal = vendorTotal,
        netAH = netAH,
        netGain = netGain,
        qty = qty,
    }
end

local function ReadSlotDetails(bag, slot)
    local cInfo = _G.C_Container and _G.C_Container.GetContainerItemInfo
    local legInfo = _G.GetContainerItemInfo
    local itemID, itemLink, stackCount, quality, isBound, noValue, iconTex
    if type(cInfo) == "function" then
        local ok, info = pcall(cInfo, bag, slot)
        if ok and type(info) == "table" then
            itemID = info.itemID
            itemLink = info.hyperlink
            stackCount = info.stackCount
            quality = info.quality
            isBound = info.isBound
            noValue = info.hasNoValue
            iconTex = info.iconFileID
        end
    elseif type(legInfo) == "function" then
        local ok, tex, cnt, _, q, _, _, link, _, nv, id, bound = pcall(legInfo, bag, slot)
        if ok then
            iconTex, stackCount, quality, itemLink, noValue, itemID, isBound = tex, cnt, q, link, nv, id, bound
        end
    end
    if not itemID and type(itemLink) == "string" then
        itemID = tonumber(itemLink:match("item:(%d+)"))
    end
    return itemID, itemLink, stackCount or 1, quality, isBound == true, noValue == true, iconTex
end

local function IsSlotQuestItem(bag, slot)
    local cQuest = _G.C_Container and _G.C_Container.GetContainerItemQuestInfo
    if type(cQuest) == "function" then
        local ok, qInfo = pcall(cQuest, bag, slot)
        if ok and type(qInfo) == "table" and qInfo.isQuestItem == true then
            return true
        end
    elseif type(_G.GetContainerItemQuestInfo) == "function" then
        local ok, isQuest = pcall(_G.GetContainerItemQuestInfo, bag, slot)
        if ok and isQuest == true then
            return true
        end
    end
    return false
end

function VendorRouting:ScanBagsForAuctionItems(ahCutPct)
    local summary = {
        items = {},
        slotMap = {},
        itemIDMap = {},
        itemCount = 0,
        totalVendorCopper = 0,
        totalNetAHCopper = 0,
        totalGainCopper = 0,
        heldGreyCount = 0,
    }
    if not self:IsAuctionatorAvailable() then
        self._lastAHSummary = summary
        return summary
    end
    local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    if type(getNumSlots) ~= "function" then
        self._lastAHSummary = summary
        return summary
    end
    local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local maxBag = _G.NUM_BAG_SLOTS or 4
    for bag = 0, maxBag do
        local okN, numSlots = pcall(getNumSlots, bag)
        if okN and type(numSlots) == "number" and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID, itemLink, stackCount, quality, isBound, _, slotIcon = ReadSlotDetails(bag, slot)
                if itemID and not IsSlotQuestItem(bag, slot) then
                    local itemName, classID, subClassID, bindType, infoIcon
                    if type(getInfo) == "function" then
                        local okG, n, _, q2, _, _, _, _, _, _, tex, _, cid, scid, bt = pcall(getInfo, itemLink or itemID)
                        if okG then
                            itemName = n
                            if quality == nil then quality = q2 end
                            infoIcon = tex
                            classID, subClassID, bindType = cid, scid, bt
                        end
                    end
                    local effectiveBound = isBound or (bindType == 1)
                    if not effectiveBound then
                        local res = self:EvaluateItemAuctionProfit(itemID, itemLink, stackCount, quality, false, classID, subClassID, ahCutPct)
                        if res and res.isWorthAH then
                            summary.itemCount = summary.itemCount + 1
                            summary.totalVendorCopper = summary.totalVendorCopper + res.vendorTotal
                            summary.totalNetAHCopper = summary.totalNetAHCopper + res.netAH
                            summary.totalGainCopper = summary.totalGainCopper + res.netGain
                            if quality == 0 then
                                summary.heldGreyCount = summary.heldGreyCount + 1
                            end
                            local iconID = slotIcon or infoIcon or (_G.GetItemIcon and _G.GetItemIcon(itemID))
                            local entry = {
                                bag = bag,
                                slot = slot,
                                itemID = itemID,
                                itemLink = itemLink,
                                icon = iconID,
                                name = itemName or ("Item #" .. tostring(itemID)),
                                quality = quality,
                                qty = res.qty,
                                vendorTotal = res.vendorTotal,
                                netAH = res.netAH,
                                netGain = res.netGain,
                                isWorthAH = true,
                            }
                            summary.items[#summary.items + 1] = entry
                            summary.slotMap[bag .. ":" .. slot] = entry
                            local prevByID = summary.itemIDMap[itemID]
                            if not prevByID or (entry.netGain or 0) > (prevByID.netGain or 0) then
                                summary.itemIDMap[itemID] = entry
                            end
                        end
                    end
                end
            end
        end
    end
    table.sort(summary.items, function(a, b)
        if a.netGain ~= b.netGain then return a.netGain > b.netGain end
        return (a.itemID or 0) < (b.itemID or 0)
    end)
    self._lastAHSummary = summary
    self._ahScanDirty = nil
    return summary
end

local DURABILITY_SLOT_NAMES = {
    [1] = "Head",
    [3] = "Shoulder",
    [5] = "Chest",
    [6] = "Waist",
    [7] = "Legs",
    [8] = "Feet",
    [9] = "Wrist",
    [10] = "Hands",
    [16] = "Main Hand",
    [17] = "Off Hand",
    [18] = "Ranged",
}

function VendorRouting:GetTrashAndDurabilityBreakdown()
    local trashItems = {}
    local totalTrashCopper = 0
    local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if type(getNumSlots) == "function" then
        local maxBag = _G.NUM_BAG_SLOTS or 4
        for bag = 0, maxBag do
            local okN, numSlots = pcall(getNumSlots, bag)
            if okN and type(numSlots) == "number" and numSlots > 0 then
                for slot = 1, numSlots do
                    local itemID, itemLink, stackCount, quality, _, noValue, slotIcon = ReadSlotDetails(bag, slot)
                    if itemID and quality == 0 and not noValue and not IsSlotQuestItem(bag, slot) then
                        local itemName, unitPrice, infoIcon
                        if type(getInfo) == "function" then
                            local okG, n, _, _, _, _, _, _, _, _, tex, sellPrice = pcall(getInfo, itemLink or itemID)
                            if okG then
                                itemName = n
                                infoIcon = tex
                                unitPrice = type(sellPrice) == "number" and sellPrice or 0
                            end
                        end
                        unitPrice = unitPrice or 0
                        local totalPrice = unitPrice * (stackCount or 1)
                        totalTrashCopper = totalTrashCopper + totalPrice
                        trashItems[#trashItems + 1] = {
                            bag = bag,
                            slot = slot,
                            itemID = itemID,
                            itemLink = itemLink,
                            name = itemName or ("Trash #" .. tostring(itemID)),
                            icon = slotIcon or infoIcon or (_G.GetItemIcon and _G.GetItemIcon(itemID)),
                            count = stackCount or 1,
                            unitPrice = unitPrice,
                            totalPrice = totalPrice,
                        }
                    end
                end
            end
        end
    end
    table.sort(trashItems, function(a, b)
        if a.totalPrice ~= b.totalPrice then return a.totalPrice > b.totalPrice end
        return (a.itemID or 0) < (b.itemID or 0)
    end)

    local durItems = {}
    local lowestPct = 100
    local damagedSlots = 0
    if type(_G.GetInventoryItemDurability) == "function" then
        for slot = 1, 18 do
            local okD, cur, maxD = pcall(_G.GetInventoryItemDurability, slot)
            if okD and type(cur) == "number" and type(maxD) == "number" and maxD > 0 then
                if cur < maxD then
                    damagedSlots = damagedSlots + 1
                    local pct = math.floor((cur / maxD) * 100 + 0.5)
                    if pct < lowestPct then lowestPct = pct end
                    durItems[#durItems + 1] = {
                        slot = slot,
                        slotName = DURABILITY_SLOT_NAMES[slot] or ("Slot " .. tostring(slot)),
                        cur = cur,
                        max = maxD,
                        pct = pct,
                    }
                end
            end
        end
    end
    table.sort(durItems, function(a, b)
        if a.pct ~= b.pct then return a.pct < b.pct end
        return a.slot < b.slot
    end)

    local cap = CR.Compat and CR.Compat.CharacterAPI
    local freeBags = cap and cap.GetFreeBagSlots and cap:GetFreeBagSlots() or nil

    return {
        trashItems = trashItems,
        trashStacks = #trashItems,
        totalTrashCopper = totalTrashCopper,
        freeBagSlots = freeBags,
        durability = {
            lowestPct = lowestPct,
            damagedSlots = damagedSlots,
            items = durItems,
        },
    }
end

function VendorRouting:GetCachedAHSummary()
    if not self:IsAuctionatorAvailable() then
        return nil
    end
    local inCombat = _G.InCombatLockdown and _G.InCombatLockdown() == true
    if not self._lastAHSummary or (self._ahScanDirty and not inCombat) then
        self._ahScanDirty = nil
        return self:ScanBagsForAuctionItems()
    end
    return self._lastAHSummary
end

function VendorRouting:IsItemRecommendedForAH(bag, slot, itemID, itemLink, stackCount, quality, isBound)
    if CR.Config and CR.Config.Get and CR.Config:Get("showAHBagMarkers") == false then
        return nil
    end
    local summary = self:GetCachedAHSummary()
    if not summary then
        return nil
    end
    if type(bag) == "number" and type(slot) == "number" then
        return summary and summary.slotMap and summary.slotMap[bag .. ":" .. slot] or nil
    end
    if summary and summary.itemIDMap and type(itemID) == "number" and summary.itemIDMap[itemID] then
        return summary.itemIDMap[itemID]
    end
    if (type(itemID) == "number" and itemID > 0) or (type(itemLink) == "string" and itemLink ~= "") then
        if isBound == true then
            return nil
        end
        local classID, subClassID, bindType
        local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
        if type(getInfo) == "function" then
            local okG, _, _, q2, _, _, _, _, _, _, _, _, cid, scid, bt = pcall(getInfo, itemLink or itemID)
            if okG then
                if quality == nil then quality = q2 end
                classID, subClassID, bindType = cid, scid, bt
            end
        end
        if bindType == 1 then
            return nil
        end
        local res = self:EvaluateItemAuctionProfit(itemID, itemLink, stackCount or 1, quality, false, classID, subClassID)
        if res and res.isWorthAH then
            return res
        end
    end
    return nil
end

local function CreateAHBadgeFrame(parent)
    if not _G.CreateFrame or not parent then return nil end
    local badge = _G.CreateFrame("Frame", nil, parent)
    if not badge then return nil end
    if badge.SetSize then badge:SetSize(22, 12) end
    if badge.EnableMouse then badge:EnableMouse(false) end
    if badge.SetFrameLevel and parent.GetFrameLevel then
        badge:SetFrameLevel((parent:GetFrameLevel() or 1) + 4)
    end
    local bg = badge.CreateTexture and badge:CreateTexture(nil, "BACKGROUND") or nil
    if bg then
        if bg.SetAllPoints then bg:SetAllPoints(badge) end
        if bg.SetColorTexture then
            bg:SetColorTexture(0.10, 0.08, 0.02, 0.88)
        elseif bg.SetVertexColor then
            bg:SetVertexColor(0.10, 0.08, 0.02, 0.88)
        end
        badge.bg = bg
    end
    local txt = badge.CreateFontString and badge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") or nil
    if txt then
        if txt.SetAllPoints then txt:SetAllPoints(badge) end
        if txt.SetJustifyH then txt:SetJustifyH("CENTER") end
        if txt.SetJustifyV then txt:SetJustifyV("MIDDLE") end
        if txt.GetFont and txt.SetFont then
            local path = txt:GetFont()
            if path then txt:SetFont(path, 9, "OUTLINE") end
        end
        if txt.SetTextColor then txt:SetTextColor(1.0, 0.84, 0.18, 1.0) end
        if txt.SetText then txt:SetText("AH") end
        badge.text = txt
    end
    badge.padding = 0
    return badge
end

local function SetBlizzBadgeVisible(btn, visible)
    if not btn then return end
    local badge = blizzBagBadges[btn]
    local target = visible and 1 or 0
    if not badge then
        if not visible then return end
        badge = CreateAHBadgeFrame(btn)
        if not badge then return end
        if badge.SetPoint then badge:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -1, -1) end
        if badge.Show then badge:Show() end
        if badge.SetAlpha then badge:SetAlpha(1) end
        badge._crAlpha = 1
        blizzBagBadges[btn] = badge
        return
    end
    if badge._crAlpha ~= target then
        if badge.SetAlpha then badge:SetAlpha(target) end
        badge._crAlpha = target
    end
end

function VendorRouting:GetBlizzBadgeForTest(btn)
    return btn and blizzBagBadges[btn] or nil
end

function VendorRouting:RegisterBaganatorWidget()
    if self._baganatorRegistered then return true end
    local bagApi = _G.Baganator and _G.Baganator.API
    if not bagApi or type(bagApi.RegisterCornerWidget) ~= "function" then
        return false
    end
    local function onInit(itemButton)
        local badge = CreateAHBadgeFrame(itemButton)
        if badge and badge.Hide then badge:Hide() end
        return badge
    end
    local function onUpdate(_, itemDetails)
        if not itemDetails or (CR.Config and CR.Config.Get and CR.Config:Get("showAHBagMarkers") == false) then
            return false
        end
        local bag, slot = nil, nil
        local loc = itemDetails.itemLocation
        if loc and type(loc.GetBagAndSlot) == "function" then
            local okLoc, b, s = pcall(loc.GetBagAndSlot, loc)
            if okLoc and type(b) == "number" and type(s) == "number" then
                bag, slot = b, s
            end
        end
        local match = VendorRouting:IsItemRecommendedForAH(
            bag, slot, itemDetails.itemID, itemDetails.itemLink,
            itemDetails.stackCount, itemDetails.quality, itemDetails.isBound
        )
        return match ~= nil
    end
    local ok = pcall(bagApi.RegisterCornerWidget,
        "ChronoRoute AH",
        "chronoroute_ah",
        onUpdate,
        onInit,
        { corner = "top_right", priority = 1 },
        true
    )
    if ok then
        self._baganatorRegistered = true
        self._baganatorCallbacks = { onInit = onInit, onUpdate = onUpdate }
    end
    return ok
end

function VendorRouting:RefreshBlizzardBagMarkers()
    local showMarkers = not (CR.Config and CR.Config.Get and CR.Config:Get("showAHBagMarkers") == false)
        and self:IsAuctionatorAvailable()
    local summary = showMarkers and self:GetCachedAHSummary() or nil
    local slotMap = (summary and summary.slotMap) or {}

    local combined = _G.ContainerFrameCombinedBags
    if combined and (not combined.IsShown or combined:IsShown() == true) and type(combined.EnumerateValidItems) == "function" then
        for _, btn in combined:EnumerateValidItems() do
            if btn then
                local bag = btn.GetBagID and btn:GetBagID()
                local slot = btn.GetID and btn:GetID()
                if type(bag) == "number" and type(slot) == "number" then
                    SetBlizzBadgeVisible(btn, showMarkers and slotMap[bag .. ":" .. slot] ~= nil)
                end
            end
        end
    end

    local numBagFrames = _G.NUM_CONTAINER_FRAMES or 13
    for i = 1, numBagFrames do
        local cf = _G["ContainerFrame" .. i]
        if cf and (not cf.IsShown or cf:IsShown() == true) then
            local bag = cf.GetID and cf:GetID()
            if type(bag) == "number" then
                local cfName = (cf.GetName and cf:GetName()) or ("ContainerFrame" .. i)
                local size = cf.size or (_G.MAX_CONTAINER_ITEMS or 36)
                for j = 1, size do
                    local btn = _G[cfName .. "Item" .. j]
                    if not btn then break end
                    local slot = btn.GetID and btn:GetID()
                    if type(slot) == "number" and (not btn.IsShown or btn:IsShown() == true) then
                        SetBlizzBadgeVisible(btn, showMarkers and slotMap[bag .. ":" .. slot] ~= nil)
                    end
                end
            end
        end
    end

    -- Ensure any previously created badge whose button closed is faded out cleanly
    if not showMarkers then
        for _, badge in pairs(blizzBagBadges) do
            if badge and badge._crAlpha ~= 0 then
                if badge.SetAlpha then badge:SetAlpha(0) end
                badge._crAlpha = 0
            end
        end
    end
end

function VendorRouting:InstallBlizzardBagHooks()
    if self._blizzBagHooked or not _G.hooksecurefunc then return false end
    local hooked = false
    if type(_G.ContainerFrame_Update) == "function" then
        _G.hooksecurefunc("ContainerFrame_Update", function()
            VendorRouting:RefreshBlizzardBagMarkers()
        end)
        hooked = true
    end
    local combined = _G.ContainerFrameCombinedBags
    if combined and type(combined.UpdateItems) == "function" then
        _G.hooksecurefunc(combined, "UpdateItems", function()
            VendorRouting:RefreshBlizzardBagMarkers()
        end)
        hooked = true
    end
    if hooked then
        self._blizzBagHooked = true
    end
    return hooked
end

local function AddTooltipAHWarning(tooltip, itemLink, itemID)
    if not tooltip or type(tooltip.AddLine) ~= "function" then return end
    if CR.Config and CR.Config.Get and CR.Config:Get("showAHBagMarkers") == false then return end
    local entry = VendorRouting:IsItemRecommendedForAH(nil, nil, itemID, itemLink)
    if not entry or not entry.netGain then return end
    tooltip:AddLine(
        string.format("|cffffd42eChronoRoute: Save for AH|r (+%s over vendor)", VendorRouting:FormatCopper(entry.netGain)),
        1, 0.9, 0.5, true
    )
end

function VendorRouting:InstallTooltipHook()
    if self._tooltipHooked then return true end
    local tdp = _G.TooltipDataProcessor
    local itemType = _G.Enum and _G.Enum.TooltipDataType and _G.Enum.TooltipDataType.Item
    if tdp and type(tdp.AddTooltipPostCall) == "function" and itemType ~= nil then
        local ok = pcall(tdp.AddTooltipPostCall, itemType, function(tooltip, data)
            if tooltip ~= _G.GameTooltip then return end
            local link = nil
            if type(tooltip.GetItem) == "function" then
                local _, l = tooltip:GetItem()
                link = l
            end
            local itemID = (data and data.id) or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
            AddTooltipAHWarning(tooltip, link, itemID)
        end)
        if ok then
            self._tooltipHooked = true
            return true
        end
    end
    local gt = _G.GameTooltip
    if gt and type(gt.HookScript) == "function" then
        local ok = pcall(gt.HookScript, gt, "OnTooltipSetItem", function(tooltip)
            local link = nil
            if type(tooltip.GetItem) == "function" then
                local _, l = tooltip:GetItem()
                link = l
            end
            local itemID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
            AddTooltipAHWarning(tooltip, link, itemID)
        end)
        if ok then
            self._tooltipHooked = true
            return true
        end
    end
    return false
end

function VendorRouting:InitBagMarkers()
    self:RegisterBaganatorWidget()
    self:InstallBlizzardBagHooks()
    self:InstallTooltipHook()
end

function VendorRouting:RefreshBagMarkers(rescan)
    self:InitBagMarkers()
    if rescan == true or (rescan ~= false and self._lastAHSummary == nil) then
        self:ScanBagsForAuctionItems()
    end
    if self._baganatorRegistered and _G.Baganator and _G.Baganator.API
        and type(_G.Baganator.API.RequestItemButtonsRefresh) == "function"
    then
        local reason = nil
        local widgetConst = _G.Baganator.Constants and _G.Baganator.Constants.RefreshReason and _G.Baganator.Constants.RefreshReason.ItemWidgets
        if widgetConst ~= nil then
            reason = { [widgetConst] = true }
        else
            reason = {}
        end
        pcall(_G.Baganator.API.RequestItemButtonsRefresh, reason)
    end
    self:RefreshBlizzardBagMarkers()
end

function VendorRouting:ApplyDetourFastPath(reason)
    if type(CR.lastSnapshot) == "table" and CR.lastSnapshot.position == nil
        and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition
    then
        CR.lastSnapshot.position = CR.Compat.CharacterAPI:GetPosition()
    end
    local applied = false
    if type(CR.currentPlan) == "table"
        and type(CR.currentPlan.orderedNodes) == "table"
        and type(CR.lastSnapshot) == "table"
        and CR.lastSnapshot.position ~= nil
        and CR.EventBus
        and type(CR.EventBus.DispatchPlan) == "function"
    then
        local skippedNodes = nil
        if CR.Config and CR.Config.GetSkippedLookup then
            local _, sn = CR.Config:GetSkippedLookup(CR.lastSnapshot.activeQuests)
            skippedNodes = sn
        end
        local updated = self:InjectVendorStep(CR.currentPlan, CR.lastSnapshot, skippedNodes)
        CR.EventBus:DispatchPlan(updated, CR.lastSnapshot, { skipWatchSync = true, reason = reason or "vendor_detour" })
        applied = true
    elseif CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(reason or "vendor_detour", true)
    end
    if CR.UI and CR.UI.VendorAlertBar and CR.UI.VendorAlertBar.Refresh then
        CR.UI.VendorAlertBar:Refresh(nil, CR.lastSnapshot, CR.currentPlan)
    end
    return applied
end

function VendorRouting:IsBankDetourActive()
    return self._userRequestedBankDetour == true
end

function VendorRouting:RequestBankDetour()
    self._userRequestedBankDetour = true
    self._userRequestedDetour = false
    self._userRequestedAHDetour = false
    self._userRequestedAHBuyDetour = false
    self:ApplyDetourFastPath("bank_quick_click")
    return true
end

function VendorRouting:CancelBankDetour()
    self._userRequestedBankDetour = false
    self:ApplyDetourFastPath("bank_quick_cancel")
    return true
end

function VendorRouting:IsAHDetourActive()
    return self._userRequestedAHDetour == true
end

function VendorRouting:RequestAHDetour()
    self._userRequestedAHDetour = true
    self._userRequestedDetour = false
    self._userRequestedBankDetour = false
    self._userRequestedAHBuyDetour = false
    self._dismissedAHSig = nil
    self._recentAHVisitUntil = 0
    self:ApplyDetourFastPath("ah_banner_click")
    return true
end

function VendorRouting:CancelAHDetour()
    self._userRequestedAHDetour = false
    self:ApplyDetourFastPath("ah_banner_cancel")
    return true
end

function VendorRouting:DismissCurrentAHBanner(sig)
    self._dismissedAHSig = sig
end

function VendorRouting:IsAHBuyDetourActive()
    return self._userRequestedAHBuyDetour == true
end

function VendorRouting:RequestAHBuyDetour()
    self._userRequestedAHBuyDetour = true
    self._userRequestedDetour = false
    self._userRequestedAHDetour = false
    self._userRequestedBankDetour = false
    self._dismissedAHBuySig = nil
    self._recentAHVisitUntil = 0
    self:ApplyDetourFastPath("ah_buy_banner_click")
    return true
end

function VendorRouting:CancelAHBuyDetour()
    self._userRequestedAHBuyDetour = false
    self:ApplyDetourFastPath("ah_buy_banner_cancel")
    return true
end

function VendorRouting:DismissCurrentAHBuyBanner(sig)
    self._dismissedAHBuySig = sig
end

function VendorRouting:IsDetourActive()
    return self._userRequestedDetour == true
end

function VendorRouting:IsVendorRouteActive(currentPlan)
    if self._userRequestedDetour == true then
        return true
    end
    local plan = currentPlan or CR.currentPlan
    local head = plan and type(plan.orderedNodes) == "table" and plan.orderedNodes[1] or nil
    return (head ~= nil and head.kind == "vendor") == true
end

function VendorRouting:RequestVendorDetour()
    self._userRequestedDetour = true
    self._userRequestedAHDetour = false
    self._userRequestedBankDetour = false
    self._userRequestedAHBuyDetour = false
    self._dismissedSig = nil
    self._skippedVendorState = nil
    self._recentMerchantVisitUntil = 0
    self:ApplyDetourFastPath("vendor_banner_click")
    return true
end

function VendorRouting:SkipCurrentVendorStop(node, snapshot)
    self._userRequestedDetour = false
    self._skippedVendorState = {
        nodeId = node and node.id,
        trashCount = (snapshot and snapshot.trashCount) or 0,
        freeBagSlots = snapshot and snapshot.freeBagSlots,
        lowestDur = (snapshot and snapshot.lowestDurability) or 100,
        at = (_G.GetTime and _G.GetTime()) or 0,
    }
    return true
end

function VendorRouting:ClearVendorSkip()
    self._skippedVendorState = nil
end

function VendorRouting:IsCurrentNeedSkipped(snapshot)
    local sk = self._skippedVendorState
    if not sk then return false end
    if not snapshot then return true end
    local freeSlots = snapshot.freeBagSlots
    local prevFree = sk.freeBagSlots
    local trashCount = snapshot.trashCount or 0
    local lowestDur = snapshot.lowestDurability or 100
    local prevDur = sk.lowestDur or 100
    local critDurPct = (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairCriticalPct")) or self.CRITICAL_DURABILITY_PCT
    if type(freeSlots) == "number" and freeSlots <= 2 and (prevFree == nil or prevFree > 2) then
        self._skippedVendorState = nil
        return false
    end
    if trashCount >= ((sk.trashCount or 0) + 3) then
        self._skippedVendorState = nil
        return false
    end
    if lowestDur <= (prevDur - 15) or (lowestDur <= critDurPct and prevDur > critDurPct) then
        self._skippedVendorState = nil
        return false
    end
    return true
end

function VendorRouting:CancelVendorDetour()
    local head = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
    self._userRequestedDetour = false
    if head and head.kind == "vendor" and self.SkipCurrentVendorStop then
        self:SkipCurrentVendorStop(head, CR.lastSnapshot)
    end
    self:ApplyDetourFastPath("vendor_banner_cancel")
    return true
end

function VendorRouting:DismissCurrentBanner(sig)
    self._dismissedSig = sig
end

local IsFactionCompatible = CR.IsFactionCompatible
local NormalizeFlavorKey = CR.NormalizeFlavorKey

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

local NormalizeFactionTag = CR.NormalizeFactionTag

local VENDOR_SERVICES = { repair = true, vendor = true }
local BANK_SERVICES = { bank = true }

local function BuildMergedServiceRecords(listA, listB, allowedServices)
    allowedServices = allowedServices or VENDOR_SERVICES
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
        if not allowedServices[rec.service] then return end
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

local function BuildFlavorServiceIndex(cacheTbl, flavor, fallbackList, allowedServices)
    local key = NormalizeFlavorKey(flavor)
    local aprNav = nil
    if _G.LibStub then
        local ok, l = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
        if ok and type(l) == "table" then aprNav = l end
    end
    local rawList = aprNav and aprNav.serviceLocations and aprNav.serviceLocations[key]
    local rawLen = type(rawList) == "table" and #rawList or 0

    local cached = cacheTbl[key]
    if cached and cached.rawLen == rawLen then
        return cached
    end

    local all = BuildMergedServiceRecords(rawList, fallbackList, allowedServices)

    local byMap = {}
    local byInst = {}
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local hasExactBounds = net and type(net.ExactMapToWorld) == "function"
    for _, rec in ipairs(all) do
        local mID = rec.mapID
        local mBucket = byMap[mID]
        if not mBucket then
            mBucket = {}
            byMap[mID] = mBucket
        end
        mBucket[#mBucket + 1] = rec
        local instID = rec.instanceID or (mID and net and net.GetInstanceForMap and net:GetInstanceForMap(mID)) or 1
        rec._instID = instID
        local iBucket = byInst[rec._instID]
        if not iBucket then
            iBucket = {}
            byInst[rec._instID] = iBucket
        end
        iBucket[#iBucket + 1] = rec
    end

    local built = { rawLen = rawLen, all = all, byMap = byMap, byInst = byInst }
    cacheTbl[key] = built
    return built
end

function VendorRouting:GetVendorIndexForFlavor(flavor)
    return BuildFlavorServiceIndex(self._indexByFlavor, flavor, self.FALLBACK_VENDORS, VENDOR_SERVICES)
end

function VendorRouting:GetBankIndexForFlavor(flavor)
    self._bankIndexByFlavor = self._bankIndexByFlavor or {}
    return BuildFlavorServiceIndex(self._bankIndexByFlavor, flavor, self.FALLBACK_BANKERS, BANK_SERVICES)
end

function VendorRouting:GetVendorsForFlavor(flavor)
    if type(self._serviceOverride) == "table" then
        return BuildMergedServiceRecords(self._serviceOverride, nil, VENDOR_SERVICES)
    end
    return self:GetVendorIndexForFlavor(flavor).all
end

local function ComputeServiceDistSq(rec, pos, wPos, hasWorldPos, posInst, posMapX, posMapY, net)
    local recInst = rec._instID or rec.instanceID
        or (rec.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(rec.mapID))
    if posInst and recInst and posInst ~= recInst then
        return math.huge
    end
    if hasWorldPos then
        local wx, wy = rec._wx, rec._wy
        if not (wx and wy) then
            wx, wy = ResolveVendorWorld(rec, net)
        end
        if wx and wy then
            local dx, dy = wPos.x - wx, wPos.y - wy
            return dx * dx + dy * dy
        end
    end
    if pos.uiMapID and rec.mapID and pos.uiMapID == rec.mapID and posMapX and posMapY then
        local dx = (posMapX - rec.x) * 40
        local dy = (posMapY - rec.y) * 40
        return dx * dx + dy * dy
    end
    return math.huge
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

    local index = nil
    local cacheKey = nil
    if type(self._serviceOverride) ~= "table" then
        index = self:GetVendorIndexForFlavor(flavor)
        if hasWorldPos then
            cacheKey = string.format("%s:%s:%d:%d:%s:%s:%s",
                tostring(posInst), tostring(pos.uiMapID),
                math.floor(wPos.x / 24), math.floor(wPos.y / 24),
                tostring(faction), tostring(flavor), tostring(maxYards or ""))
            local vCache = self._nearestVendorCache
            local hit = vCache and vCache[cacheKey]
            if hit and hit.idxRef == index then
                self._lastScanCount = hit.scanCount
                if prof and t0 then prof:End("VendorRouting:FindNearestVendor", t0, m0) end
                if requireRepair then
                    return hit.bestRepair, hit.bestRepairDist
                end
                if hit.bestRepair and (not hit.bestAny or hit.bestRepairDist <= (hit.bestAnyDist + 60) or (repairBonusSq and hit.bestRepairDist <= maxYards)) then
                    return hit.bestRepair, hit.bestRepairDist
                end
                return hit.bestAny, hit.bestAnyDist
            end
        end
    end

    local function scanList(list)
        if type(list) ~= "table" or #list == 0 then return end
        for i = 1, #list do
            local rec = list[i]
            scanCount = scanCount + 1
            if (rec.service == "repair" or rec.service == "vendor")
                and IsFactionCompatible(rec.faction, faction)
            then
                local dSq = ComputeServiceDistSq(rec, pos, wPos, hasWorldPos, posInst, posMapX, posMapY, net)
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

    if type(self._serviceOverride) == "table" then
        scanList(BuildMergedServiceRecords(self._serviceOverride, nil, VENDOR_SERVICES))
    else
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
    if cacheKey then
        self._nearestVendorCache = self._nearestVendorCache or {}
        self._nearestVendorCount = self._nearestVendorCount or 0
        if self._nearestVendorCount >= 64 then
            self._nearestVendorCache = {}
            self._nearestVendorCount = 0
        end
        self._nearestVendorCache[cacheKey] = {
            idxRef = index,
            bestAny = bestAny,
            bestAnyDist = bestAnyDist,
            bestRepair = bestRepair,
            bestRepairDist = bestRepairDist,
            scanCount = scanCount,
        }
        self._nearestVendorCount = self._nearestVendorCount + 1
    end
    if prof and t0 then prof:End("VendorRouting:FindNearestVendor", t0, m0) end

    if requireRepair then
        return bestRepair, bestRepairDist
    end
    if bestRepair and (not bestAny or bestRepairDist <= (bestAnyDist + 60) or (repairBonusSq and bestRepairDist <= maxYards)) then
        return bestRepair, bestRepairDist
    end
    return bestAny, bestAnyDist
end

function VendorRouting:BuildVendorNodeFromRecord(vendor, dist, snapshot, reason, isUrgent, extra)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local nid = "vendor:" .. tostring(vendor.npcID or vendor.name or "npc")
    local instID = vendor.instanceID or (vendor.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(vendor.mapID)) or 1
    local hasTrash = (extra and extra.hasTrash ~= nil) and (extra.hasTrash == true) or ((snapshot and (snapshot.hasTrash == true or (snapshot.trashCount or 0) > 0)) == true)
    local lowestDur = (snapshot and snapshot.lowestDurability) or 100
    local preDungeonPct = self.PRE_DUNGEON_REPAIR_PCT or 90
    local hasDamagedGear = (extra and extra.hasDamagedGear ~= nil) and (extra.hasDamagedGear == true) or ((snapshot and (snapshot.hasDamagedGear == true or (snapshot.damagedSlots or 0) > 0 or lowestDur < 100)) == true)
    local showRepair
    if extra and extra.needsRepair ~= nil then
        showRepair = (extra.needsRepair == true)
    else
        showRepair = hasDamagedGear and (lowestDur < preDungeonPct or reason == "manual_repair" or self._userRequestedDetour == true)
    end
    local node = {
        id = nid,
        kind = "vendor",
        urgent = isUrgent == true,
        interleaved = (extra and extra.interleaved == true) or nil,
        reason = reason or "vicinity",
        vendorName = vendor.name or "Vendor",
        npcID = vendor.npcID,
        canRepair = (vendor.service == "repair"),
        needsRepair = showRepair and (vendor.service == "repair"),
        hasTrash = hasTrash,
        trashCount = (snapshot and snapshot.trashCount) or 0,
        lowestDurability = lowestDur,
        freeBagSlots = snapshot and snapshot.freeBagSlots,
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
    return node
end

function VendorRouting:EvaluateNeed(snapshot, currentPlan, skippedNodes, opts)
    local forceRoute = (self._userRequestedDetour == true) or (opts and opts.forceRoute == true)
    if not forceRoute and CR.Config and CR.Config.Get and CR.Config:Get("autoVendorRouting") == false then
        return nil
    end
    if not forceRoute and self:IsCurrentNeedSkipped(snapshot) then
        return nil
    end
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end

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
    local anyGearDamage = (snapshot.hasDamagedGear == true) or (damagedSlots > 0) or (lowestDur < 100)

    local sellTrashEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoSellTrash") == false)
    local repairEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairGear") == false)
    if not sellTrashEnabled then hasTrash = false end
    if not repairEnabled then anyGearDamage = false end

    local freeThreshold = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorFreeSlots")) or 3
    local critDurPct = (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairCriticalPct")) or self.CRITICAL_DURABILITY_PCT
    local preDungeonPct = self.PRE_DUNGEON_REPAIR_PCT or 90
    local enterYards = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorVicinityYards")) or self.VICINITY_ENTER_YARDS
    local exitYards = math.max(enterYards + 60, self.VICINITY_EXIT_YARDS)

    local isPreDungeon, isImmediateDungeonEntry = IsPreDungeonContext(currentPlan, nil)
    local urgentBags = (type(freeSlots) == "number") and (freeSlots <= freeThreshold) and (hasTrash or freeSlots <= 2)
    local urgentRepair = anyGearDamage and ((lowestDur <= critDurPct) or (isImmediateDungeonEntry and lowestDur < preDungeonPct))
    local preDungeonRepair = anyGearDamage and isPreDungeon and (lowestDur < preDungeonPct)
    local opportunisticTrashRepair = anyGearDamage and hasTrash and (lowestDur < preDungeonPct)
    local wantsRepair = urgentRepair or preDungeonRepair
    local isUrgent = urgentBags or urgentRepair
    local wantsStop = urgentBags or wantsRepair

    if not isUrgent and not wantsStop and not forceRoute then
        return nil
    end

    local head = currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
    local alreadyActive = (head and head.kind == "vendor" and not head.urgent) == true
    local maxYards = nil
    if not isUrgent and not forceRoute then
        maxYards = alreadyActive and exitYards or enterYards
    end

    local needRepair = wantsRepair or opportunisticTrashRepair or (forceRoute and anyGearDamage)
    local vendor, dist = self:FindNearestVendor(
        snapshot.position, snapshot.faction, snapshot.flavor, needRepair, maxYards
    )
    if not vendor and needRepair and (hasTrash or forceRoute) then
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
        and (not needRepair or head.canRepair or vendor.service ~= "repair")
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
    if skippedNodes and skippedNodes[nid] and not forceRoute then
        return nil
    end

    local reason = urgentBags and "bags_full"
        or ((lowestDur <= critDurPct and anyGearDamage) and "low_durability")
        or ((preDungeonRepair and not hasTrash) and "pre_dungeon_repair")
        or (forceRoute and not hasTrash and anyGearDamage and "manual_repair")
        or (forceRoute and not wantsStop and "manual_repair")
        or "vicinity"

    return self:BuildVendorNodeFromRecord(vendor, dist, snapshot, reason, isUrgent, {
        hasTrash = hasTrash,
        hasDamagedGear = needRepair,
        needsRepair = needRepair,
    })
end

function VendorRouting:FindNearestBanker(pos, faction, flavor)
    if not pos then return nil, math.huge end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local hasWorldPos = wPos and type(wPos.x) == "number" and type(wPos.y) == "number"
        and (math.abs(wPos.x) > 100 or math.abs(wPos.y) > 100)
    local posInst = (wPos and wPos.instanceID) or pos.instanceID
        or (pos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pos.uiMapID))
    local posMapX = pos.mapX or ((pos.coordSpace == "map") and pos.x)
    local posMapY = pos.mapY or ((pos.coordSpace == "map") and pos.y)

    local best, bestDistSq = nil, math.huge
    local index, cacheKey = nil, nil
    if type(self._bankServiceOverride) ~= "table" then
        index = self:GetBankIndexForFlavor(flavor)
        if hasWorldPos then
            cacheKey = string.format("%s:%s:%d:%d:%s:%s",
                tostring(posInst), tostring(pos.uiMapID),
                math.floor(wPos.x / 24), math.floor(wPos.y / 24),
                tostring(faction), tostring(flavor))
            local bCache = self._nearestBankerCache
            local hit = bCache and bCache[cacheKey]
            if hit and hit.idxRef == index then
                return hit.best, hit.dist
            end
        end
    end
    local function scanList(list)
        if type(list) ~= "table" or #list == 0 then return end
        for i = 1, #list do
            local rec = list[i]
            if rec.service == "bank" and IsFactionCompatible(rec.faction, faction) then
                local dSq = ComputeServiceDistSq(rec, pos, wPos, hasWorldPos, posInst, posMapX, posMapY, net)
                if dSq < bestDistSq then
                    bestDistSq = dSq
                    best = rec
                end
            end
        end
    end

    if type(self._bankServiceOverride) == "table" then
        scanList(BuildMergedServiceRecords(self._bankServiceOverride, nil, BANK_SERVICES))
    else
        scanList(pos.uiMapID and index.byMap and index.byMap[pos.uiMapID])
        if not best and posInst and index.byInst and index.byInst[posInst] then
            scanList(index.byInst[posInst])
        end
        if not best then
            for i = 1, #(index.all or {}) do
                local rec = index.all[i]
                if IsFactionCompatible(rec.faction, faction) then
                    best = rec
                    break
                end
            end
        end
    end
    local dist = (bestDistSq < math.huge) and math.sqrt(bestDistSq) or math.huge
    if cacheKey then
        self._nearestBankerCache = self._nearestBankerCache or {}
        self._nearestBankerCount = self._nearestBankerCount or 0
        if self._nearestBankerCount >= 64 then
            self._nearestBankerCache = {}
            self._nearestBankerCount = 0
        end
        self._nearestBankerCache[cacheKey] = {
            idxRef = index,
            best = best,
            dist = dist,
        }
        self._nearestBankerCount = self._nearestBankerCount + 1
    end
    return best, dist
end

function VendorRouting:EvaluateBankNeed(snapshot, currentPlan, skippedNodes, opts)
    local forceRoute = (self._userRequestedBankDetour == true) or (opts and opts.forceRoute == true)
    if not forceRoute then
        return nil
    end
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end
    local banker, dist = self:FindNearestBanker(snapshot.position, snapshot.faction, snapshot.flavor)
    if not banker then
        return nil
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local instID = banker.instanceID or (banker.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(banker.mapID)) or 1
    return {
        id = "bank:" .. tostring(banker.npcID or banker.name or "npc"),
        kind = "bank",
        bankerName = banker.name or "Banker",
        mapName = banker.mapName,
        npcID = banker.npcID,
        distanceYards = dist,
        estimatedWorkSeconds = 15,
        locations = {
            {
                uiMapID = banker.mapID,
                instanceID = instID,
                x = banker.x,
                y = banker.y,
                z = (type(banker.z) == "number") and banker.z or nil,
                mapX = banker.x,
                mapY = banker.y,
                coordSpace = "map",
                npcID = banker.npcID,
            },
        },
    }
end

function VendorRouting:FindNearestAuctioneer(pos, faction)
    if not pos then return nil, math.huge end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wPos = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local hasWorldPos = wPos and type(wPos.x) == "number" and type(wPos.y) == "number"
        and (math.abs(wPos.x) > 100 or math.abs(wPos.y) > 100)
    local posInst = (wPos and wPos.instanceID) or pos.instanceID
        or (pos.uiMapID and net and net.GetInstanceForMap and net:GetInstanceForMap(pos.uiMapID))
    local posMapX = pos.mapX or ((pos.coordSpace == "map") and pos.x)
    local posMapY = pos.mapY or ((pos.coordSpace == "map") and pos.y)

    local best, bestDistSq = nil, math.huge
    for _, rec in ipairs(self.AUCTIONEERS) do
        if IsFactionCompatible(rec.faction, faction) then
            -- Neutral Goblin AHs charge 15% cut: only pick them if inside or right next to that neutral hub
            local neutralAllowed = (not rec.neutral) or (pos.uiMapID == rec.mapID)
            if neutralAllowed then
                local dSq = ComputeServiceDistSq(rec, pos, wPos, hasWorldPos, posInst, posMapX, posMapY, net)
                if dSq < bestDistSq then
                    bestDistSq = dSq
                    best = rec
                end
            end
        end
    end
    if not best then
        for _, rec in ipairs(self.AUCTIONEERS) do
            if not rec.neutral and IsFactionCompatible(rec.faction, faction) then
                return rec, math.huge
            end
        end
    end
    local dist = (bestDistSq < math.huge) and math.sqrt(bestDistSq) or math.huge
    return best, dist
end

function VendorRouting:EvaluateAuctionNeed(snapshot, currentPlan, skippedNodes, opts)
    if not self:IsAuctionatorAvailable() then
        return nil
    end
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end
    local forceRoute = (self._userRequestedAHDetour == true) or (opts and opts.forceRoute == true)
    local now = _G.GetTime and _G.GetTime() or 0
    if not forceRoute and (self._recentAHVisitUntil or 0) > now then
        return nil
    end

    local ahSummary = snapshot.ahSummary or self:ScanBagsForAuctionItems()
    if not ahSummary or (ahSummary.itemCount or 0) <= 0 then
        return nil
    end

    local auc, dist = self:FindNearestAuctioneer(snapshot.position, snapshot.faction)
    if not auc then
        return nil
    end
    local nid = "auction:" .. tostring(auc.npcID or auc.name)
    if skippedNodes and skippedNodes[nid] and not forceRoute then
        return nil
    end

    local totalGain = ahSummary.totalGainCopper or 0
    local minTotalGain = (CR.Config and CR.Config.Get and CR.Config:Get("ahNotifyMinTotalGainCopper")) or 50000
    local ahVicinity = (CR.Config and CR.Config.Get and CR.Config:Get("ahVicinityYards")) or 450
    local nearAH = (dist <= ahVicinity) and (totalGain >= 10000)
    local autoFree = math.max(4, (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorFreeSlots")) or 3)
    local lowBagThreshold = math.max(6, autoFree + 2)
    local bagsFilling = (type(snapshot.freeBagSlots) == "number" and snapshot.freeBagSlots <= lowBagThreshold)
    local bagsCritical = (type(snapshot.freeBagSlots) == "number" and snapshot.freeBagSlots <= autoFree)
    local minItemProfit = (CR.Config and CR.Config.Get and CR.Config:Get("ahMinItemProfitCopper")) or 2500
    local lowSlotsAH = bagsFilling and (ahSummary.itemCount or 0) >= 1 and totalGain >= math.min(10000, minItemProfit)
    if not forceRoute and totalGain < minTotalGain and not nearAH and not lowSlotsAH then
        return nil
    end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local instID = (auc.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(auc.mapID)) or 1
    local topItem = ahSummary.items and ahSummary.items[1]
    return {
        id = nid,
        kind = "auction",
        auctioneerName = auc.name,
        npcID = auc.npcID,
        isNeutralAH = auc.neutral == true,
        urgent = bagsCritical,
        reason = lowSlotsAH and "bags_full" or (nearAH and "near_ah" or nil),
        freeBagSlots = snapshot.freeBagSlots,
        itemCount = ahSummary.itemCount,
        totalVendorCopper = ahSummary.totalVendorCopper,
        totalNetAHCopper = ahSummary.totalNetAHCopper,
        totalGainCopper = totalGain,
        heldGreyCount = ahSummary.heldGreyCount or 0,
        topItemName = topItem and topItem.name or nil,
        topItemGainCopper = topItem and topItem.netGain or 0,
        distanceYards = dist,
        estimatedWorkSeconds = 20,
        locations = {
            {
                uiMapID = auc.mapID,
                instanceID = instID,
                x = auc.x,
                y = auc.y,
                mapX = auc.x,
                mapY = auc.y,
                coordSpace = "map",
                npcID = auc.npcID,
            },
        },
    }
end

local function BuildBannerSig(node)
    if not node then return nil end
    if node.kind == "auction" and node.isQuestBuy then
        local costSilver = math.floor(((node.totalCostCopper or 0) + 50) / 100)
        return string.format("buy:%s:%s:%d:%d", tostring(node.id), tostring(node.itemCount or 0), node.pricedCount or 0, costSilver)
    end
    if node.kind == "auction" then
        local gainSilver = math.floor(((node.totalGainCopper or 0) + 50) / 100)
        return string.format("%s:%s:%s:%s:%d", tostring(node.id), node.urgent and "1" or "0", tostring(node.reason or ""), tostring(node.itemCount or ""), gainSilver)
    end
    return string.format("%s:%s:%s:%s", tostring(node.id), node.urgent and "1" or "0", tostring(node.reason or ""), tostring(node.itemCount or ""))
end

local function LookupItemMeta(itemID)
    local name, link, quality, icon, classID, subClassID, bindType
    local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if type(getInfo) == "function" then
        local ok, n, l, q, _, _, _, _, _, _, tex, _, cid, scid, bt = pcall(getInfo, itemID)
        if ok then
            name, link, quality, icon, classID, subClassID, bindType = n, l, q, tex, cid, scid, bt
        end
    end
    if (not name or name == "") and _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
        local ok, n = pcall(_G.C_Item.GetItemNameByID, itemID)
        if ok and type(n) == "string" and n ~= "" then name = n end
    end
    if not icon and _G.C_Item and type(_G.C_Item.GetItemIconByID) == "function" then
        local ok, tex = pcall(_G.C_Item.GetItemIconByID, itemID)
        if ok then icon = tex end
    end
    return name, link, quality, icon, classID, subClassID, bindType
end

function VendorRouting:ScanQuestAHBuyItems(snapshot, plan)
    local snap = snapshot or CR.lastSnapshot or {}
    local curPlan = plan or CR.currentPlan
    local graph = curPlan and curPlan.graph
    local lc = CR.Graph and CR.Graph.LiveCollapse
    local byItem = {}
    local orderedItemIDs = {}

    local function getBagCount(itemID)
        if lc and lc.GetBagItemCount then
            return lc:GetBagItemCount(itemID, snap) or 0
        end
        if snap.bagItems and snap.bagItems[itemID] ~= nil then
            return tonumber(snap.bagItems[itemID]) or 0
        end
        local gc = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
        if type(gc) == "function" then
            local ok, cnt = pcall(gc, itemID)
            if ok and type(cnt) == "number" then return cnt end
        end
        return 0
    end

    local function addCandidate(itemID, need, have, questID, questName, isCraftOrBuy, isImmediate)
        if type(itemID) ~= "number" or itemID <= 0 then return end
        local req = math.max(1, tonumber(need) or 1)
        local cur = math.max(0, tonumber(have) or 0)
        local missing = req - cur
        if missing <= 0 then return end

        local name, link, quality, icon, classID, subClassID, bindType = LookupItemMeta(itemID)
        local ahUnit = self:GetAuctionatorPrices(itemID, link)
        local hasPrice = (type(ahUnit) == "number" and ahUnit > 0)
        -- Exclude soulbound/quest-only items unless Auctionator has a real market price or it is marked craft/buy
        if (classID == 12 or bindType == 1) and not hasPrice and not isCraftOrBuy then
            return
        end
        if not hasPrice and not isCraftOrBuy then
            return
        end

        local ex = byItem[itemID]
        if not ex then
            local ageDays = hasPrice and self:GetAuctionatorPriceAge(itemID, link) or nil
            ex = {
                itemID = itemID,
                name = name or ("Item #" .. tostring(itemID)),
                itemLink = link,
                quality = quality,
                icon = icon,
                need = req,
                have = cur,
                missing = missing,
                unitCopper = hasPrice and ahUnit or nil,
                totalCopper = hasPrice and (ahUnit * missing) or nil,
                ageDays = ageDays,
                isCraftOrBuy = (isCraftOrBuy == true),
                isImmediate = (isImmediate == true),
                questNames = {},
                _seenQ = {},
            }
            byItem[itemID] = ex
            orderedItemIDs[#orderedItemIDs + 1] = itemID
        else
            if isCraftOrBuy then ex.isCraftOrBuy = true end
            if isImmediate then ex.isImmediate = true end
            if ex.need < req then ex.need = req end
            if missing > ex.missing then
                ex.missing = missing
                ex.have = cur
                if ex.unitCopper then ex.totalCopper = ex.unitCopper * ex.missing end
            end
        end
        local qLabel = (type(questName) == "string" and questName ~= "") and questName
            or (questID and ("Quest #" .. tostring(questID)))
        if qLabel and not ex._seenQ[qLabel] then
            ex._seenQ[qLabel] = true
            ex.questNames[#ex.questNames + 1] = qLabel
        end
    end

    -- 1. Upcoming objective nodes in the active route (first 12 steps)
    if curPlan and type(curPlan.orderedNodes) == "table" then
        local limit = math.min(#curPlan.orderedNodes, 12)
        for i = 1, limit do
            local node = curPlan.orderedNodes[i]
            if node and node.kind == "objective" and type(node.itemID) == "number" and node.itemID > 0 then
                local rec = graph and graph.quests and node.questID and graph.quests[node.questID]
                local qName = (rec and rec.name) or (snap.activeQuests and node.questID and snap.activeQuests[node.questID] and snap.activeQuests[node.questID].title) or nil
                local need = (node.itemCount and node.itemCount > 0 and node.itemCount)
                    or (lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(node, rec))
                    or 1
                local have = getBagCount(node.itemID)
                addCandidate(node.itemID, need, have, node.questID, qName, node.isCraftOrBuyItem == true, i <= 2)
            end
        end
    end

    -- 2. Incomplete active quests in the player's quest log
    if type(snap.activeQuests) == "table" then
        for qID, aq in pairs(snap.activeQuests) do
            if type(qID) == "number" and type(aq) == "table" and aq.isComplete ~= true then
                local rec = graph and graph.quests and graph.quests[qID]
                if rec and type(rec.objectives) == "table" then
                    local liveObjs = aq.objectives
                    for idx, ob in ipairs(rec.objectives) do
                        local objIdx = ob.index or idx
                        local liveOb = liveObjs and liveObjs[objIdx]
                        local finished = liveOb and liveOb.finished == true
                        if not finished and type(ob.itemID) == "number" and ob.itemID > 0 then
                            local need = (liveOb and type(liveOb.numRequired) == "number" and liveOb.numRequired > 0 and liveOb.numRequired)
                                or (ob.itemCount and ob.itemCount > 0 and ob.itemCount)
                                or (lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(ob, rec))
                                or 1
                            local have = (liveOb and type(liveOb.numFulfilled) == "number" and liveOb.numFulfilled)
                                or getBagCount(ob.itemID)
                            local isCraft = (#(ob.locations or {}) == 0 and not rec.isDungeon)
                            addCandidate(ob.itemID, need, have, qID, aq.title or rec.name, isCraft, false)
                        end
                    end
                end
            end
        end
    end

    local items = {}
    local totalCostCopper, pricedCount = 0, 0
    for _, id in ipairs(orderedItemIDs) do
        local e = byItem[id]
        e._seenQ = nil
        e.questName = (#e.questNames > 0) and table.concat(e.questNames, ", ") or ""
        if type(e.totalCopper) == "number" and e.totalCopper > 0 then
            totalCostCopper = totalCostCopper + e.totalCopper
            pricedCount = pricedCount + 1
        end
        items[#items + 1] = e
    end

    table.sort(items, function(a, b)
        local pa = (a.isImmediate and 2 or 0) + (a.isCraftOrBuy and 1 or 0)
        local pb = (b.isImmediate and 2 or 0) + (b.isCraftOrBuy and 1 or 0)
        if pa ~= pb then return pa > pb end
        local ap = (a.totalCopper and a.totalCopper > 0) and 1 or 0
        local bp = (b.totalCopper and b.totalCopper > 0) and 1 or 0
        if ap ~= bp then return ap > bp end
        if ap == 1 and a.totalCopper ~= b.totalCopper then
            return a.totalCopper < b.totalCopper
        end
        return a.itemID < b.itemID
    end)

    return {
        items = items,
        itemCount = #items,
        pricedCount = pricedCount,
        totalCostCopper = totalCostCopper,
        topItem = items[1],
    }
end

function VendorRouting:EvaluateQuestAHBuyNeed(snapshot, currentPlan, skippedNodes, opts)
    if not snapshot or not snapshot.position or snapshot.onTaxi
        or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil
    end
    local buySummary = self:ScanQuestAHBuyItems(snapshot, currentPlan)
    if not buySummary or (buySummary.itemCount or 0) <= 0 then
        return nil
    end
    local auc, dist = self:FindNearestAuctioneer(snapshot.position, snapshot.faction)
    if not auc then
        return nil
    end
    local nid = "auction_buy:" .. tostring(auc.npcID or auc.name)
    local forceRoute = (self._userRequestedAHBuyDetour == true) or (opts and opts.forceRoute == true)
    if skippedNodes and skippedNodes[nid] and not forceRoute then
        return nil
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local instID = (auc.mapID and net and net.GetInstanceForMap and net:GetInstanceForMap(auc.mapID)) or 1
    local top = buySummary.topItem
    return {
        id = nid,
        kind = "auction",
        isQuestBuy = true,
        reason = "quest_buy",
        auctioneerName = auc.name,
        mapName = auc.mapName,
        npcID = auc.npcID,
        isNeutralAH = auc.neutral == true,
        itemCount = buySummary.itemCount,
        pricedCount = buySummary.pricedCount,
        totalCostCopper = buySummary.totalCostCopper,
        topItemName = top and top.name or nil,
        topItemMissing = top and top.missing or 0,
        topItemUnitCopper = top and top.unitCopper or nil,
        topItemTotalCopper = top and top.totalCopper or nil,
        topItemAgeDays = top and top.ageDays or nil,
        buySummary = buySummary,
        distanceYards = dist,
        estimatedWorkSeconds = 20,
        locations = {
            {
                uiMapID = auc.mapID,
                instanceID = instID,
                x = auc.x,
                y = auc.y,
                mapX = auc.x,
                mapY = auc.y,
                coordSpace = "map",
                npcID = auc.npcID,
            },
        },
    }
end

VendorRouting._bagEvalRev = 0
function VendorRouting:BumpBagEvalRevision()
    self._bagEvalRev = (self._bagEvalRev or 0) + 1
end

function VendorRouting:GetAHBuyBannerRecommendation(snapshot, currentPlan, skippedNodes)
    if self._userRequestedAHBuyDetour == true then
        local activeNode = (currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
            and currentPlan.orderedNodes[1].kind == "auction" and currentPlan.orderedNodes[1].isQuestBuy and currentPlan.orderedNodes[1])
            or self:EvaluateQuestAHBuyNeed(snapshot, currentPlan, skippedNodes, { forceRoute = true })
        if activeNode then
            return activeNode, BuildBannerSig(activeNode), true
        end
        return nil, nil, false
    end
    local bagRev = self._bagEvalRev or 0
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local node
    if type(currentPlan) == "table" and currentPlan.ahBuyRecommendation ~= nil then
        node = currentPlan.ahBuyRecommendation
    elseif type(currentPlan) == "table" and currentPlan._ahBuyEvalDone == true
        and currentPlan._ahBuyEvalSnap == snapshot
        and currentPlan._ahBuyEvalBagRev == bagRev
        and currentPlan._ahBuyEvalSkipRev == skipRev
    then
        node = nil
    else
        node = self:EvaluateQuestAHBuyNeed(snapshot, currentPlan, skippedNodes)
        if type(currentPlan) == "table" then
            currentPlan.ahBuyRecommendation = node
            currentPlan._ahBuyEvalDone = true
            currentPlan._ahBuyEvalSnap = snapshot
            currentPlan._ahBuyEvalBagRev = bagRev
            currentPlan._ahBuyEvalSkipRev = skipRev
        end
    end
    if not node then
        return nil, nil, false
    end
    local sig = BuildBannerSig(node)
    if self._dismissedAHBuySig and self._dismissedAHBuySig == sig then
        return nil, sig, false
    end
    return node, sig, false
end

function VendorRouting:OnAuctionHouseShow()
    local isBuyDetour = (self._userRequestedAHBuyDetour == true)
        or (CR.currentPlan and CR.currentPlan.ahBuyStepActive == true)
    if not isBuyDetour then return end
    local buySum = self:ScanQuestAHBuyItems(CR.lastSnapshot, CR.currentPlan)
    if buySum and (buySum.itemCount or 0) > 0 and CR.Print then
        local parts = {}
        for i = 1, math.min(4, #buySum.items) do
            local e = buySum.items[i]
            if e.totalCopper and e.totalCopper > 0 then
                parts[#parts + 1] = string.format("%s x%d (~%s)", e.name, e.missing, self:FormatCopper(e.totalCopper))
            else
                parts[#parts + 1] = string.format("%s x%d", e.name, e.missing)
            end
        end
        CR:Print("AH Quest Buy List: " .. table.concat(parts, ", "))
    end
end

function VendorRouting:GetAHBannerRecommendation(snapshot, currentPlan, skippedNodes)
    if self._userRequestedAHDetour == true then
        local activeNode = (currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
            and currentPlan.orderedNodes[1].kind == "auction" and currentPlan.orderedNodes[1])
            or self:EvaluateAuctionNeed(snapshot, currentPlan, skippedNodes, { forceRoute = true })
        if activeNode then
            return activeNode, BuildBannerSig(activeNode), true
        end
        return nil, nil, false
    end
    local bagRev = self._bagEvalRev or 0
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local node
    if type(currentPlan) == "table" and currentPlan.ahRecommendation ~= nil then
        node = currentPlan.ahRecommendation
    elseif type(currentPlan) == "table" and currentPlan._ahEvalDone == true
        and currentPlan._ahEvalSnap == snapshot
        and currentPlan._ahEvalBagRev == bagRev
        and currentPlan._ahEvalSkipRev == skipRev
    then
        node = nil
    else
        node = self:EvaluateAuctionNeed(snapshot, currentPlan, skippedNodes)
        if type(currentPlan) == "table" then
            currentPlan.ahRecommendation = node
            currentPlan._ahEvalDone = true
            currentPlan._ahEvalSnap = snapshot
            currentPlan._ahEvalBagRev = bagRev
            currentPlan._ahEvalSkipRev = skipRev
        end
    end
    if not node then
        return nil, nil, false
    end
    local sig = BuildBannerSig(node)
    if self._dismissedAHSig and self._dismissedAHSig == sig then
        return nil, sig, false
    end
    return node, sig, false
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

    local headNode = currentPlan and type(currentPlan.orderedNodes) == "table" and currentPlan.orderedNodes[1] or nil
    if headNode and headNode.kind == "vendor" then
        return headNode, BuildBannerSig(headNode), true
    end

    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    if vendorMode == "auto" then
        return nil, nil, false
    end

    local bagRev = self._bagEvalRev or 0
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local node
    if type(currentPlan) == "table" and currentPlan.vendorRecommendation ~= nil then
        node = currentPlan.vendorRecommendation
    elseif type(currentPlan) == "table" and currentPlan._vendorEvalDone == true
        and currentPlan._vendorEvalSnap == snapshot
        and currentPlan._vendorEvalBagRev == bagRev
        and currentPlan._vendorEvalSkipRev == skipRev
    then
        node = nil
    else
        node = self:EvaluateNeed(snapshot, currentPlan, skippedNodes)
        if type(currentPlan) == "table" then
            currentPlan.vendorRecommendation = node
            currentPlan._vendorEvalDone = true
            currentPlan._vendorEvalSnap = snapshot
            currentPlan._vendorEvalBagRev = bagRev
            currentPlan._vendorEvalSkipRev = skipRev
        end
    end
    if not node then
        return nil, nil, false
    end
    local sig = BuildBannerSig(node)
    if self._dismissedSig and self._dismissedSig == sig then
        return nil, sig, false
    end
    return node, sig, false
end

local function VendorLocDistYards(a, b)
    if not a or not b then return math.huge end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        local d = net:PlanarDistance(a, b)
        if type(d) == "number" and d < math.huge then
            return d
        end
    end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or ((a.coordSpace == "map") and a.x)
        local ay = a.mapY or ((a.coordSpace == "map") and a.y)
        local bx = b.mapX or ((b.coordSpace == "map") and b.x)
        local by = b.mapY or ((b.coordSpace == "map") and b.y)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * 40
        end
    end
    return math.huge
end

function VendorRouting:FindInterleavedVendorPlacement(cleaned, snapshot, vendorNode, skippedNodes)
    if not snapshot or not snapshot.position or type(cleaned) ~= "table" or #cleaned == 0 then
        return vendorNode, 1
    end
    local critDurPct = (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairCriticalPct")) or self.CRITICAL_DURABILITY_PCT
    local preDungeonPct = self.PRE_DUNGEON_REPAIR_PCT or 90
    local freeThreshold = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorFreeSlots")) or 3
    local freeSlots = snapshot.freeBagSlots
    local lowestDur = snapshot.lowestDurability or 100
    local repairEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoRepairGear") == false)
    local isPreDungeon, isImmediateDungeonEntry = IsPreDungeonContext(CR.currentPlan, cleaned)
    local isCritical = (self._userRequestedDetour == true)
        or (type(freeSlots) == "number" and freeSlots <= freeThreshold)
        or (repairEnabled and lowestDur <= critDurPct)
        or (repairEnabled and isImmediateDungeonEntry and lowestDur < preDungeonPct)

    if vendorNode then
        if isCritical then
            return vendorNode, 1
        end
        local step1 = cleaned[1]
        local vLoc = vendorNode.locations and vendorNode.locations[1]
        local s1Loc = step1 and step1.locations and step1.locations[1]
        if step1 and (step1.kind == "turnin" or step1.kind == "pickup") and vLoc and s1Loc then
            local dStep1 = VendorLocDistYards(snapshot.position, s1Loc)
            local dVendor = VendorLocDistYards(snapshot.position, vLoc)
            local dBetween = VendorLocDistYards(s1Loc, vLoc)
            if dStep1 <= 80 and dBetween <= 120 and (dVendor + 25) >= dStep1 then
                local insertIdx = 2
                local maxWalk = math.min(#cleaned, 4)
                for i = 2, maxWalk do
                    local ni = cleaned[i]
                    local nLoc = ni and ni.locations and ni.locations[1]
                    if ni and (ni.kind == "turnin" or ni.kind == "pickup") and nLoc
                        and VendorLocDistYards(nLoc, vLoc) <= 120
                    then
                        insertIdx = i + 1
                    else
                        break
                    end
                end
                return vendorNode, insertIdx
            end
        end
        return vendorNode, 1
    end

    if CR.Config and CR.Config.Get and CR.Config:Get("autoVendorRouting") == false then
        return nil, nil
    end
    if self:IsCurrentNeedSkipped(snapshot) then
        return nil, nil
    end
    if snapshot.onTaxi or snapshot.isDeadOrGhost or snapshot.isDead or snapshot.isGhost
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player") == true)
    then
        return nil, nil
    end
    local now = (_G.GetTime and _G.GetTime()) or 0
    if (self._recentMerchantVisitUntil or 0) > now then
        return nil, nil
    end
    local sellTrashEnabled = not (CR.Config and CR.Config.Get and CR.Config:Get("autoSellTrash") == false)
    local trashCount = snapshot.trashCount or 0
    local hasTrash = sellTrashEnabled and (trashCount >= 2) and (type(freeSlots) == "number" and freeSlots <= (freeThreshold + 1))
    local anyGearDamage = repairEnabled and ((snapshot.hasDamagedGear == true) or (snapshot.damagedSlots or 0) > 0 or lowestDur < 100)
    local wantsCritRepair = anyGearDamage and (lowestDur <= critDurPct)
    local wantsPreDungeonRepair = anyGearDamage and isPreDungeon and (lowestDur < preDungeonPct)
    local wantsRepairStop = wantsCritRepair or wantsPreDungeonRepair
    if not hasTrash and not wantsRepairStop then
        return nil, nil
    end
    local preferRepairVendor = wantsRepairStop or (anyGearDamage and hasTrash and lowestDur < preDungeonPct)
    local enterYards = (CR.Config and CR.Config.Get and CR.Config:Get("autoVendorVicinityYards")) or self.VICINITY_ENTER_YARDS
    local hubSearchYards = wantsRepairStop and enterYards or (self.HUB_INTERLEAVE_MAX_YARDS or 80)
    local maxScan = math.min(#cleaned, 6)
    for idx = 1, maxScan do
        local st = cleaned[idx]
        local sLoc = st and st.locations and st.locations[1]
        if st and (st.kind == "turnin" or st.kind == "pickup") and sLoc then
            local vendor, dist = self:FindNearestVendor(sLoc, snapshot.faction, snapshot.flavor, preferRepairVendor, hubSearchYards)
            if not vendor and preferRepairVendor and hasTrash and not wantsRepairStop then
                vendor, dist = self:FindNearestVendor(sLoc, snapshot.faction, snapshot.flavor, false, hubSearchYards)
            end
            if vendor then
                local nid = "vendor:" .. tostring(vendor.npcID or vendor.name or "npc")
                if not (skippedNodes and skippedNodes[nid]) then
                    local hubReason = (wantsPreDungeonRepair and not hasTrash) and "pre_dungeon_repair" or "hub_interleave"
                    local hubNode = self:BuildVendorNodeFromRecord(vendor, dist, snapshot, hubReason, wantsCritRepair, {
                        interleaved = true,
                        hasTrash = sellTrashEnabled and (snapshot.hasTrash == true or trashCount > 0),
                        hasDamagedGear = preferRepairVendor,
                        needsRepair = preferRepairVendor,
                    })
                    local vLoc = hubNode.locations and hubNode.locations[1]
                    local insertIdx = idx + 1
                    local maxWalk = math.min(#cleaned, idx + 4)
                    for j = idx + 1, maxWalk do
                        local nj = cleaned[j]
                        local nLoc = nj and nj.locations and nj.locations[1]
                        if nj and (nj.kind == "turnin" or nj.kind == "pickup") and nLoc and vLoc
                            and VendorLocDistYards(nLoc, vLoc) <= 120
                        then
                            insertIdx = j + 1
                        else
                            break
                        end
                    end
                    return hubNode, insertIdx
                end
            end
        end
    end
    return nil, nil
end

function VendorRouting:InjectVendorStep(plan, snapshot, skippedNodes)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end

    local vendorNode = self:EvaluateNeed(snapshot, plan, skippedNodes)
    local ahNode = self:EvaluateAuctionNeed(snapshot, plan, skippedNodes)
    local ahBuyNode = self:EvaluateQuestAHBuyNeed(snapshot, plan, skippedNodes)
    local bankNode = self:EvaluateBankNeed(snapshot, plan, skippedNodes)
    local cleaned = CR.StripPlanSteps(plan.orderedNodes, "vendor", "auction", "bank")

    plan.vendorRecommendation = vendorNode
    plan.ahRecommendation = ahNode
    plan.ahBuyRecommendation = ahBuyNode
    local bagRev = self._bagEvalRev or 0
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    plan._vendorEvalDone, plan._ahEvalDone, plan._ahBuyEvalDone = true, true, true
    plan._vendorEvalSnap, plan._ahEvalSnap, plan._ahBuyEvalSnap = snapshot, snapshot, snapshot
    plan._vendorEvalBagRev, plan._ahEvalBagRev, plan._ahBuyEvalBagRev = bagRev, bagRev, bagRev
    plan._vendorEvalSkipRev, plan._ahEvalSkipRev, plan._ahBuyEvalSkipRev = skipRev, skipRev, skipRev
    plan.vendorStepActive = nil
    plan.vendorInterleaved = nil
    plan.ahStepActive = nil
    plan.ahBuyStepActive = nil
    plan.bankStepActive = nil

    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "auto"
    local stepToInsert = nil
    local insertIdx = 1
    if self._userRequestedBankDetour == true and bankNode then
        stepToInsert = bankNode
        plan.bankStepActive = true
    elseif self._userRequestedAHBuyDetour == true and ahBuyNode then
        stepToInsert = ahBuyNode
        plan.ahBuyStepActive = true
    elseif self._userRequestedAHDetour == true and ahNode then
        stepToInsert = ahNode
        plan.ahStepActive = true
    elseif self._userRequestedDetour == true and vendorNode then
        stepToInsert = vendorNode
        plan.vendorStepActive = true
    elseif vendorMode == "auto" then
        local placedNode, placedIdx = self:FindInterleavedVendorPlacement(cleaned, snapshot, vendorNode, skippedNodes)
        if placedNode then
            stepToInsert = placedNode
            insertIdx = placedIdx or 1
            if insertIdx == 1 then
                plan.vendorStepActive = true
            else
                plan.vendorInterleaved = true
            end
            if not plan.vendorRecommendation then
                plan.vendorRecommendation = placedNode
            end
        end
    end
    if stepToInsert then
        if cleaned == plan.orderedNodes then
            local copy = {}
            for i = 1, #cleaned do copy[i] = cleaned[i] end
            cleaned = copy
        end
        if insertIdx < 1 then insertIdx = 1 end
        if insertIdx > (#cleaned + 1) then insertIdx = #cleaned + 1 end
        table.insert(cleaned, insertIdx, stepToInsert)
    end
    plan.orderedNodes = cleaned
    return plan
end

function VendorRouting:ShouldRefreshBanner(currentPlan, pos, snapshot)
    if CR.Config and CR.Config.Get and CR.Config:Get("showVendorBanner") == false then
        return false
    end
    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "auto"
    local checkVendor = (vendorMode ~= "auto") or (self._userRequestedDetour == true)
    local evalSnap = {}
    if type(snapshot) == "table" then
        for k, v in pairs(snapshot) do evalSnap[k] = v end
    end
    evalSnap.position = pos or evalSnap.position

    local changed = false
    if checkVendor then
        local oldV = currentPlan and currentPlan.vendorRecommendation
        local newV = self:EvaluateNeed(evalSnap, currentPlan, nil)
        if BuildBannerSig(oldV) ~= BuildBannerSig(newV) then
            if currentPlan then
                currentPlan.vendorRecommendation = newV
                currentPlan._vendorEvalDone = true
                currentPlan._vendorEvalSnap = snapshot
                currentPlan._vendorEvalBagRev = self._bagEvalRev or 0
                currentPlan._vendorEvalSkipRev = (CR.Config and CR.Config._skipRevision) or 0
            end
            changed = true
        end
    else
        local head = currentPlan and currentPlan.orderedNodes and currentPlan.orderedNodes[1]
        if head and head.kind == "vendor" and head.locations and head.locations[1] and evalSnap.position then
            local newDist = VendorLocDistYards(evalSnap.position, head.locations[1])
            if type(newDist) == "number" and newDist < math.huge then
                local oldDist = head.distanceYards
                if type(oldDist) ~= "number" or math.abs(newDist - oldDist) >= 5 then
                    head.distanceYards = newDist
                    changed = true
                end
            end
        end
    end

    local oldA = currentPlan and currentPlan.ahRecommendation
    local newA = self:EvaluateAuctionNeed(evalSnap, currentPlan, nil)
    local freeChanged = (newA ~= nil and oldA ~= nil and newA.reason == "bags_full" and oldA.freeBagSlots ~= newA.freeBagSlots)
    if BuildBannerSig(oldA) ~= BuildBannerSig(newA) or freeChanged then
        if currentPlan then
            currentPlan.ahRecommendation = newA
            currentPlan._ahEvalDone = true
            currentPlan._ahEvalSnap = snapshot
            currentPlan._ahEvalBagRev = self._bagEvalRev or 0
            currentPlan._ahEvalSkipRev = (CR.Config and CR.Config._skipRevision) or 0
        end
        changed = true
    end
    return changed
end

function VendorRouting:ShouldTriggerLiveUpdate(currentPlan, pos, snapshot, useSnapshotCache)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoVendorRouting") == false then
        return false
    end
    local vendorMode = (CR.Config and CR.Config.Get and CR.Config:Get("vendorRoutingMode")) or "notify"
    if vendorMode ~= "auto" and self._userRequestedDetour ~= true and self._userRequestedAHDetour ~= true and self._userRequestedAHBuyDetour ~= true then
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
        local protectedCount = 0
        local ahAvailable = self:IsAuctionatorAvailable()
        local getNumSlots = (_G.C_Container and _G.C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
        local useItem = (_G.C_Container and _G.C_Container.UseContainerItem) or _G.UseContainerItem
        local getInfo = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
        local hasProtectedGrey = false

        if ahAvailable and type(getNumSlots) == "function" then
            local maxBag = _G.NUM_BAG_SLOTS or 4
            for bag = 0, maxBag do
                local okN, numSlots = pcall(getNumSlots, bag)
                if okN and type(numSlots) == "number" and numSlots > 0 then
                    for slot = 1, numSlots do
                        local itemID, itemLink, stackCount, quality, isBound, noValue = ReadSlotDetails(bag, slot)
                        if quality == 0 and not noValue and itemID then
                            local classID, subClassID, bindType
                            if type(getInfo) == "function" then
                                local okG, _, _, _, _, _, _, _, _, _, _, _, cid, scid, bt = pcall(getInfo, itemLink or itemID)
                                if okG then classID, subClassID, bindType = cid, scid, bt end
                            end
                            local res = self:EvaluateItemAuctionProfit(itemID, itemLink, stackCount, 0, isBound or (bindType == 1), classID, subClassID)
                            if res and res.isWorthAH then
                                hasProtectedGrey = true
                                break
                            end
                        end
                    end
                end
                if hasProtectedGrey then break end
            end
        end

        if not hasProtectedGrey and _G.C_MerchantFrame and type(_G.C_MerchantFrame.SellAllJunkItems) == "function" then
            pcall(_G.C_MerchantFrame.SellAllJunkItems)
        elseif type(getNumSlots) == "function" and type(useItem) == "function" then
            local maxBag = _G.NUM_BAG_SLOTS or 4
            for bag = 0, maxBag do
                local okN, numSlots = pcall(getNumSlots, bag)
                if okN and type(numSlots) == "number" and numSlots > 0 then
                    for slot = 1, numSlots do
                        local itemID, itemLink, stackCount, quality, isBound, noValue = ReadSlotDetails(bag, slot)
                        if quality == 0 and not noValue then
                            local skipForAH = false
                            if ahAvailable and itemID then
                                local itemName, classID, subClassID, bindType
                                if type(getInfo) == "function" then
                                    local okG, n, _, _, _, _, _, _, _, _, _, _, cid, scid, bt = pcall(getInfo, itemLink or itemID)
                                    if okG then itemName, classID, subClassID, bindType = n, cid, scid, bt end
                                end
                                local res = self:EvaluateItemAuctionProfit(itemID, itemLink, stackCount, 0, isBound or (bindType == 1), classID, subClassID)
                                if res and res.isWorthAH then
                                    skipForAH = true
                                    protectedCount = protectedCount + 1
                                    if CR.Print then
                                        CR:Print(string.format("Kept %s for AH (+%s over vendor)",
                                            tostring(itemLink or itemName or ("item #" .. itemID)), self:FormatCopper(res.netGain)))
                                    end
                                end
                            end
                            if not skipForAH then
                                pcall(useItem, bag, slot)
                            end
                        end
                    end
                end
            end
        end
        self._lastProtectedGreyCount = protectedCount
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

    if (not CR.Config or not CR.Config.Get or CR.Config:Get("showAHBagMarkers") ~= false) and self:IsAuctionatorAvailable() then
        local ahSum = self:ScanBagsForAuctionItems()
        if ahSum and (ahSum.itemCount or 0) > 0 and CR.Print then
            CR:Print(string.format("AH Reminder: %d bag item(s) marked [AH] (+%s over vendor) — do not vendor!",
                ahSum.itemCount, self:FormatCopper(ahSum.totalGainCopper)))
        end
        self:RefreshBagMarkers(false)
    end
end

function VendorRouting:OnMerchantClosed()
    local wasDetour = (self._userRequestedDetour == true)
    local hadActiveVendorHead = (CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
        and CR.currentPlan.orderedNodes[1].kind == "vendor") == true
    self._userRequestedDetour = false
    self._dismissedSig = nil
    self._skippedVendorState = nil
    local now = _G.GetTime and _G.GetTime() or 0
    self._recentMerchantVisitUntil = now + self.MERCHANT_COOLDOWN_SEC
    self:RefreshBagMarkers(false)
    if wasDetour or hadActiveVendorHead then
        self:ApplyDetourFastPath("merchant_detour_resumed")
    elseif CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("merchant_closed", true)
    end
end

function VendorRouting:OnAuctionHouseClosed()
    local wasDetour = (self._userRequestedAHDetour == true) or (self._userRequestedAHBuyDetour == true)
    self._userRequestedAHDetour = false
    self._userRequestedAHBuyDetour = false
    self._dismissedAHSig = nil
    self._dismissedAHBuySig = nil
    local now = _G.GetTime and _G.GetTime() or 0
    self._recentAHVisitUntil = now + self.MERCHANT_COOLDOWN_SEC
    self:RefreshBagMarkers(false)
    if wasDetour then
        self:ApplyDetourFastPath("ah_detour_resumed")
    elseif CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("ah_closed", true)
    end
end

function VendorRouting:OnBankClosed()
    local wasDetour = (self._userRequestedBankDetour == true)
    self._userRequestedBankDetour = false
    if wasDetour then
        self:ApplyDetourFastPath("bank_detour_resumed")
    end
end
