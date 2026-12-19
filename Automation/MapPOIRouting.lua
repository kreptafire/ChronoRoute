-- Retail-style clickable non-quest POI routing on WorldMapFrame and BattlefieldMapFrame (Shift+M).
local _, CR = ...
CR = CR or _G.ChronoRoute

CR.Automation = CR.Automation or {}
local MapPOIRouting = {}
CR.Automation.MapPOIRouting = MapPOIRouting

MapPOIRouting.WORLD_HIT_RADIUS_PX = 16
MapPOIRouting.BFM_HIT_RADIUS_PX = 13
MapPOIRouting.QUEST_EXCLUSION_RADIUS_PX = 10
MapPOIRouting.ARRIVAL_RADIUS_YARDS = 14
MapPOIRouting.SERVICE_ARRIVAL_RADIUS_YARDS = 35
MapPOIRouting.TOGGLE_SAME_YARDS = 25
MapPOIRouting.MAX_CLICK_DRAG_PX = 6
MapPOIRouting.MAX_CLICK_HOLD_SEC = 0.6

MapPOIRouting._activePOI = nil
MapPOIRouting._hooksInstalled = false
MapPOIRouting._extraPOISources = nil

local IsSafeNumber = CR.IsSafeNumber or function(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function StripColors(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):match("^%s*(.-)%s*$") or "")
end

local function IsFactionCompatible(tag, playerFaction)
    if not tag or tag == "" or tag == "B" or tag == "Neutral" or tag == "AH" or tag == "Both" then
        return true
    end
    local pf = playerFaction or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance"
    if tag == "A" or tag == "Alliance" then
        return pf == "Alliance"
    elseif tag == "H" or tag == "Horde" then
        return pf == "Horde"
    end
    return true
end

local function MatchAny(hay, words)
    if not hay or hay == "" then return false end
    for i = 1, #words do
        if hay:find(words[i], 1, true) then
            return true
        end
    end
    return false
end

function MapPOIRouting:ClassifyPOICategory(rawType, title, iconTex)
    local rt = StripColors(tostring(rawType or "")):lower()
    local tt = StripColors(tostring(title or "")):lower()
    local it = tostring(iconTex or ""):lower()
    local combined = rt .. " " .. tt .. " " .. it

    if MatchAny(combined, { "mailbox", "mail box", "postbox" }) or rt == "mail" then
        return "mailbox"
    end
    if MatchAny(combined, { "banker", "bank", "vault" }) then
        return "bank"
    end
    if MatchAny(combined, { "auction" }) then
        return "auction"
    end
    if MatchAny(combined, { "innkeeper", "hearthstone" }) or tt:find("%f[%a]inn%f[%A]") or rt == "inn" then
        return "innkeeper"
    end
    if MatchAny(combined, { "flight", "taxi", "gryphon", "wind rider", "hippogryph", "bat handler" }) then
        return "taxi"
    end
    if MatchAny(combined, { "boat", "ship", "ferry", "harbor", "pier", "travela", "travelh", "traveln" }) then
        return "boat"
    end
    if MatchAny(combined, { "zeppelin" }) then
        return "zeppelin"
    end
    if MatchAny(combined, { "tram" }) then
        return "tram"
    end
    if MatchAny(combined, { "portal" }) then
        return "portal"
    end
    if MatchAny(combined, { "dungeon", "raid", "instance", "meeting stone", "delve" }) then
        return "dungeon"
    end
    if MatchAny(combined, { "class trainer", "weapon master" }) then
        return "class_trainer"
    end
    if MatchAny(combined, { "repair", "vendor", "merchant", "trade goods", "reagent", "ammo", "food", "drink", "blacksmith", "stable", "supplies", "clothier", "armorer", "weaponsmith" }) then
        return "vendor"
    end
    if MatchAny(combined, { "trainer", "profession", "anvil", "forge", "alchemy", "enchant", "herb", "mining", "skinning", "tailor", "leather", "engineer", "cooking", "fishing", "first aid" }) then
        return "prof_trainer"
    end
    if MatchAny(combined, { "spirit healer", "spirit", "healer", "graveyard" }) then
        return "spirit_healer"
    end
    return "map_poi"
end

function MapPOIRouting:BuildPOIRecord(spec)
    if type(spec) ~= "table" or not IsSafeNumber(spec.mapID) or not IsSafeNumber(spec.nx) or not IsSafeNumber(spec.ny) then
        return nil
    end
    if spec.nx < 0 or spec.nx > 1 or spec.ny < 0 or spec.ny > 1 then
        return nil
    end
    local mapID = spec.mapID
    local mapX = spec.nx * 100
    local mapY = spec.ny * 100
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local loc = {
        uiMapID = mapID,
        instanceID = spec.instanceID,
        x = mapX,
        y = mapY,
        mapX = mapX,
        mapY = mapY,
        npcID = spec.npcID,
        coordSpace = "map",
    }
    if net and net.ToWorldPos then
        local w = net:ToWorldPos(loc)
        if w and IsSafeNumber(w.x) and IsSafeNumber(w.y) then
            loc = {
                uiMapID = mapID,
                instanceID = w.instanceID or spec.instanceID or 1,
                x = w.x,
                y = w.y,
                mapX = mapX,
                mapY = mapY,
                npcID = spec.npcID,
                _isWorld = true,
            }
        end
    end
    local cleanName = StripColors(spec.name)
    local cleanSub = StripColors(spec.subtitle)
    local category = spec.category or self:ClassifyPOICategory(spec.rawType, cleanName, spec.iconTexture)
    if cleanName == "" then
        local fallbacks = {
            mailbox = "Mailbox",
            bank = "Bank",
            auction = "Auction House",
            innkeeper = "Innkeeper",
            taxi = "Flight Master",
            boat = "Boat Pier",
            zeppelin = "Zeppelin Tower",
            tram = "Deeprun Tram",
            portal = "Portal",
            dungeon = "Dungeon",
            class_trainer = "Class Trainer",
            prof_trainer = "Profession Trainer",
            vendor = "Vendor",
            spirit_healer = "Spirit Healer",
            quest_pickup = "Quest Pickup",
            map_poi = "Map POI",
        }
        cleanName = fallbacks[category] or "Map POI"
    end
    return {
        id = spec.id or string.format("poi:%d:%d:%d", mapID, math.floor(mapX * 10 + 0.5), math.floor(mapY * 10 + 0.5)),
        mapID = mapID,
        nx = spec.nx,
        ny = spec.ny,
        mapX = mapX,
        mapY = mapY,
        loc = loc,
        name = cleanName,
        subtitle = (cleanSub ~= "") and cleanSub or nil,
        category = category,
        questID = (type(spec.questID) == "number" and spec.questID > 0) and spec.questID or nil,
        iconTexture = (type(spec.iconTexture) == "string" and spec.iconTexture ~= "") and spec.iconTexture or nil,
        npcID = spec.npcID,
        source = spec.source or "map",
        requiresShift = (spec.requiresShift == true),
    }
end

local function GetQuestieModules()
    local hbdPins, questieMap
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local okH, modH = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "HBDPins")
        if okH and type(modH) == "table" then hbdPins = modH end
        local okM, modM = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieMap")
        if okM and type(modM) == "table" then questieMap = modM end
    end
    if not hbdPins and _G.LibStub then
        local okH, modH = pcall(_G.LibStub, "HereBeDragonsQuestie-Pins-2.0", true)
        if okH and type(modH) == "table" then hbdPins = modH end
    end
    return hbdPins, questieMap
end

local function ExtractPinNormXY(pin)
    if not pin then return nil, nil end
    local nx, ny = pin.normalizedX, pin.normalizedY
    if (not IsSafeNumber(nx) or not IsSafeNumber(ny)) and type(pin.GetPosition) == "function" then
        local ok, gx, gy = pcall(pin.GetPosition, pin)
        if ok and IsSafeNumber(gx) and IsSafeNumber(gy) then
            nx, ny = gx, gy
        end
    end
    if IsSafeNumber(nx) and IsSafeNumber(ny) then
        return nx, ny
    end
    return nil, nil
end

local function IsFrameVisibleSafe(f)
    if not f then return false end
    if type(f.IsShown) == "function" then
        local ok, shown = pcall(f.IsShown, f)
        if not ok or shown ~= true then return false end
    end
    return true
end

local function IsChronoRouteMarker(pin)
    local ml = CR.Navigation and CR.Navigation.MapLines
    if not ml then return false end
    return pin == ml.worldMarker or pin == ml.battlefieldMarker
        or pin == ml.worldOverlayMarker or pin == ml.battlefieldOverlayMarker
end

local function IsPlayerOnOrDoneQuest(questID)
    if type(questID) ~= "number" or questID <= 0 then return false end
    local snap = CR.lastSnapshot
    if snap then
        if type(snap.activeQuests) == "table" and snap.activeQuests[questID] ~= nil then
            return true
        end
        if type(snap.completedQuests) == "table" and snap.completedQuests[questID] == true then
            return true
        end
    end
    if _G.C_QuestLog then
        if type(_G.C_QuestLog.IsOnQuest) == "function" then
            local ok, onQ = pcall(_G.C_QuestLog.IsOnQuest, questID)
            if ok and onQ == true then return true end
        end
        if type(_G.C_QuestLog.IsQuestFlaggedCompleted) == "function" then
            local ok, done = pcall(_G.C_QuestLog.IsQuestFlaggedCompleted, questID)
            if ok and done == true then return true end
        end
    end
    return false
end

local function ResolveQuestTitle(questID, fallbackName)
    if type(questID) == "number" and questID > 0 then
        if _G.C_QuestLog and type(_G.C_QuestLog.GetTitleForQuestID) == "function" then
            local ok, t = pcall(_G.C_QuestLog.GetTitleForQuestID, questID)
            if ok and type(t) == "string" and t ~= "" then
                return t
            end
        end
        local qRec = CR.currentPlan and CR.currentPlan.graph and CR.currentPlan.graph.quests and CR.currentPlan.graph.quests[questID]
        if qRec and type(qRec.name) == "string" and qRec.name ~= "" then
            return qRec.name
        end
        local prov = CR.Providers and CR.Providers.PrebuiltGraph
        if prov and type(prov.GetDataset) == "function" then
            local flavor = (CR.lastSnapshot and CR.lastSnapshot.flavor) or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
            local okD, ds = pcall(prov.GetDataset, prov, flavor)
            local raw = okD and ds and ds.quests and ds.quests[questID] or nil
            if raw and type(raw.n) == "string" and raw.n ~= "" then
                return raw.n
            end
        end
    end
    if type(fallbackName) == "string" and fallbackName ~= "" then
        return fallbackName
    end
    if type(questID) == "number" and questID > 0 then
        return "Quest #" .. tostring(questID)
    end
    return nil
end

local function IsBlizzQuestOfferPin(pin)
    if not pin or IsChronoRouteMarker(pin) then return false end
    local tmpl = (type(pin.pinTemplate) == "string" and pin.pinTemplate)
        or (type(pin.GetPinTemplate) == "function" and select(2, pcall(pin.GetPinTemplate, pin)))
        or nil
    local isOfferTemplate = (type(tmpl) == "string") and (tmpl:find("QuestOffer", 1, true) ~= nil or tmpl:find("AvailableQuest", 1, true) ~= nil)
    local hasOfferObj = (pin.questOffer ~= nil)
    local qID = (type(pin.questID) == "number" and pin.questID > 0 and pin.questID)
        or (type(pin.pinData) == "table" and type(pin.pinData.questID) == "number" and pin.pinData.questID > 0 and pin.pinData.questID)
        or (type(pin.questOffer) == "table" and type(pin.questOffer.questID) == "number" and pin.questOffer.questID > 0 and pin.questOffer.questID)
        or nil
    local isBlizzQuestPin = (type(tmpl) == "string") and (tmpl:find("Quest", 1, true) ~= nil) and (tmpl:find("Questie", 1, true) == nil)
    local qualifies = isOfferTemplate or hasOfferObj or (qID ~= nil and isBlizzQuestPin and not IsPlayerOnOrDoneQuest(qID))
    if not qualifies then
        return false
    end
    if qID and IsPlayerOnOrDoneQuest(qID) then
        return false
    end
    local qTitle = (type(pin.questTitle) == "string" and pin.questTitle ~= "" and pin.questTitle)
        or (type(pin.pinData) == "table" and type(pin.pinData.title) == "string" and pin.pinData.title ~= "" and pin.pinData.title)
        or (type(pin.pinData) == "table" and type(pin.pinData.questName) == "string" and pin.pinData.questName ~= "" and pin.pinData.questName)
        or (type(pin.questOffer) == "table" and type(pin.questOffer.questName) == "string" and pin.questOffer.questName ~= "" and pin.questOffer.questName)
        or (type(pin.name) == "string" and pin.name ~= "" and pin.name)
        or ResolveQuestTitle(qID)
        or "Quest Pickup"
    local qSub = (type(pin.description) == "string" and pin.description ~= "" and pin.description)
        or (type(pin.pinData) == "table" and type(pin.pinData.description) == "string" and pin.pinData.description ~= "" and pin.pinData.description)
        or nil
    return true, qID, qTitle, qSub
end

local function ExtractQuestieAvailableSpec(icon, mapID)
    if not icon or icon.UiMapID ~= mapID or icon.miniMapIcon == true then return nil end
    local data = icon.data
    if type(data) ~= "table" or data.Type ~= "available" then return nil end
    if not IsSafeNumber(icon.x) or not IsSafeNumber(icon.y) then return nil end
    local qID = (type(data.Id) == "number" and data.Id > 0 and data.Id)
        or (type(data.QuestData) == "table" and type(data.QuestData.Id) == "number" and data.QuestData.Id > 0 and data.QuestData.Id)
        or nil
    if qID and IsPlayerOnOrDoneQuest(qID) then
        return nil
    end
    local qTitle = (type(data.QuestData) == "table" and type(data.QuestData.name) == "string" and data.QuestData.name ~= "" and data.QuestData.name) or nil
    local starterName = (type(data.Name) == "string" and data.Name ~= "" and data.Name) or nil
    if not qTitle and qID then
        local resolved = ResolveQuestTitle(qID, nil)
        if resolved and resolved ~= ("Quest #" .. tostring(qID)) then
            qTitle = resolved
        end
    end
    local name = qTitle or starterName or (qID and ("Quest #" .. tostring(qID))) or "Quest Pickup"
    local subtitle = (qTitle and starterName and starterName ~= qTitle) and starterName or nil
    return {
        id = qID and ("quest_pickup:" .. tostring(qID)) or nil,
        mapID = mapID,
        nx = icon.x / 100,
        ny = icon.y / 100,
        name = name,
        subtitle = subtitle,
        category = "quest_pickup",
        questID = qID,
        iconTexture = "Interface\\GossipFrame\\AvailableQuestIcon",
        source = "questie_available",
    }
end

local function IsQuestPinObject(pin)
    if not pin or IsChronoRouteMarker(pin) then return false end
    if IsBlizzQuestOfferPin(pin) then
        return false
    end
    if pin.questID ~= nil and type(pin.questID) == "number" and pin.questID > 0 then
        return true
    end
    if pin.sourceIcon then
        local si = pin.sourceIcon
        if not si.isManualIcon and si.data and si.data.Type ~= "manual" and si.data.Type ~= "available" then
            return true
        end
    end
    local tmpl = (type(pin.pinTemplate) == "string" and pin.pinTemplate)
        or (type(pin.GetPinTemplate) == "function" and select(2, pcall(pin.GetPinTemplate, pin)))
        or nil
    if type(tmpl) == "string" and tmpl:find("Quest", 1, true) and not tmpl:find("Questie", 1, true) then
        return true
    end
    return false
end

local function PixelDistSq(ax, ay, bx, by, w, h)
    local dx = (ax - bx) * w
    local dy = (ay - by) * h
    return dx * dx + dy * dy
end

function MapPOIRouting:IsQuestPinUnderCursor(mapFrame, mapID, nx, ny, w, h, questRadiusPx)
    local r = questRadiusPx or self.QUEST_EXCLUSION_RADIUS_PX
    local rSq = r * r
    if mapFrame and type(mapFrame.EnumerateAllPins) == "function" then
        local okE, iter, s, v = pcall(mapFrame.EnumerateAllPins, mapFrame)
        if okE and type(iter) == "function" then
            for pin in iter, s, v do
                if IsFrameVisibleSafe(pin) and IsQuestPinObject(pin) then
                    local px, py = ExtractPinNormXY(pin)
                    if px and py and PixelDistSq(nx, ny, px, py, w, h) <= rSq then
                        return true
                    end
                end
            end
        end
    end
    local hbdPins = GetQuestieModules()
    if hbdPins and type(hbdPins.EnumerateWorldMapIcons) == "function" then
        local isWorld = (mapFrame == _G.WorldMapFrame)
        local okI, iter, s, v = pcall(hbdPins.EnumerateWorldMapIcons, hbdPins)
        if not okI then
            okI, iter, s, v = pcall(hbdPins.EnumerateWorldMapIcons)
        end
        if okI and type(iter) == "function" then
            for icon in iter, s, v do
                if icon and icon.UiMapID == mapID and not icon.miniMapIcon and (not isWorld or IsFrameVisibleSafe(icon)) then
                    local data = icon.data
                    local isManual = (icon.isManualIcon == true) or (type(data) == "table" and data.Type == "manual")
                    local isAvailable = (type(data) == "table" and data.Type == "available")
                    if not isManual and not isAvailable and type(data) == "table" and IsSafeNumber(icon.x) and IsSafeNumber(icon.y) then
                        local px, py = icon.x / 100, icon.y / 100
                        if PixelDistSq(nx, ny, px, py, w, h) <= rSq then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

local function ExtractQuestieManualSpec(icon, mapID)
    if not icon or icon.UiMapID ~= mapID then return nil end
    local data = icon.data
    local isManual = (icon.isManualIcon == true) or (type(data) == "table" and data.Type == "manual")
    if not isManual then return nil end
    if not IsSafeNumber(icon.x) or not IsSafeNumber(icon.y) then return nil end
    local mtd = type(data) == "table" and data.ManualTooltipData or nil
    local title = (mtd and mtd.Title) or (type(data) == "table" and data.Name) or icon.manualType or ""
    local body = ""
    if mtd and type(mtd.Body) == "table" then
        local parts = {}
        for _, line in ipairs(mtd.Body) do
            if type(line) == "string" and line ~= "" then
                parts[#parts + 1] = StripColors(line)
            end
        end
        body = table.concat(parts, " ")
    elseif mtd and type(mtd.Body) == "string" then
        body = mtd.Body
    end
    local iconTex = (type(data) == "table" and data.Icon)
        or (icon.texture and icon.texture.GetTexture and icon.texture:GetTexture())
        or nil
    local npcID = (type(data) == "table" and type(data.id) == "number" and data.id > 0 and data.id) or nil
    return {
        mapID = mapID,
        nx = icon.x / 100,
        ny = icon.y / 100,
        name = title,
        subtitle = body,
        rawType = icon.manualType or "",
        iconTexture = (type(iconTex) == "string") and iconTex or nil,
        npcID = npcID,
        source = "questie",
    }
end

local function DecodeHandyNotesCoord(coord)
    if type(coord) ~= "number" or coord <= 0 then return nil, nil end
    if _G.HandyNotes and type(_G.HandyNotes.getXY) == "function" then
        local ok, x, y = pcall(_G.HandyNotes.getXY, _G.HandyNotes, coord)
        if ok and IsSafeNumber(x) and IsSafeNumber(y) then
            return x, y
        end
    end
    local x = math.floor(coord / 10000) / 10000
    local y = (coord % 10000) / 10000
    if IsSafeNumber(x) and IsSafeNumber(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
    return nil, nil
end

local function ProjectWorldToMapNorm(pt, mapID)
    if not pt or not IsSafeNumber(mapID) then return nil, nil end
    if pt.uiMapID == mapID and IsSafeNumber(pt.mapX) and IsSafeNumber(pt.mapY) then
        return pt.mapX / 100, pt.mapY / 100
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local b = net and net.ZONE_BOUNDS and net.ZONE_BOUNDS[mapID]
    if b and IsSafeNumber(pt.x) and IsSafeNumber(pt.y) then
        local dx = b.bottom - b.top
        local dy = b.right - b.left
        if dx ~= 0 and dy ~= 0 and (b.c == nil or pt.instanceID == nil or b.c == pt.instanceID) then
            local mx = (pt.y - b.left) / dy
            local my = (pt.x - b.top) / dx
            if IsSafeNumber(mx) and IsSafeNumber(my) and mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then
                return mx, my
            end
        end
    end
    if _G.C_Map and type(_G.C_Map.GetMapPosFromWorldPos) == "function" and _G.CreateVector2D and IsSafeNumber(pt.x) and IsSafeNumber(pt.y) then
        local ok, _, pos = pcall(_G.C_Map.GetMapPosFromWorldPos, pt.instanceID or 1, _G.CreateVector2D(pt.x, pt.y), mapID)
        if ok and pos and pos.GetXY then
            local okXY, mx, my = pcall(pos.GetXY, pos)
            if okXY and IsSafeNumber(mx) and IsSafeNumber(my) and mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then
                return mx, my
            end
        end
    end
    return nil, nil
end

function MapPOIRouting:CollectMapPOIs(mapFrame, mapID)
    local out = {}
    if not IsSafeNumber(mapID) then return out end
    local playerFaction = (CR.lastSnapshot and CR.lastSnapshot.faction)
        or (_G.UnitFactionGroup and _G.UnitFactionGroup("player"))
        or "Alliance"

    local function pushSpec(spec)
        local rec = self:BuildPOIRecord(spec)
        if rec then
            out[#out + 1] = rec
        end
    end

    -- 1. Questie townsfolk / manual pins (HBDPins + QuestieMap.manualFrames)
    local hbdPins, questieMap = GetQuestieModules()
    local isWorld = (mapFrame == _G.WorldMapFrame)
    local seenQuestieIcons = {}
    if questieMap and type(questieMap.manualFrames) == "table" then
        for _, grp in pairs(questieMap.manualFrames) do
            if type(grp) == "table" then
                for _, frameList in pairs(grp) do
                    if type(frameList) == "table" then
                        for _, icon in ipairs(frameList) do
                            if icon and not seenQuestieIcons[icon] and (not isWorld or IsFrameVisibleSafe(icon)) then
                                seenQuestieIcons[icon] = true
                                local spec = ExtractQuestieManualSpec(icon, mapID)
                                if spec then pushSpec(spec) end
                            end
                        end
                    end
                end
            end
        end
    end
    if questieMap and type(questieMap.questIdFrames) == "table" then
        for _, frameList in pairs(questieMap.questIdFrames) do
            if type(frameList) == "table" then
                for _, entry in pairs(frameList) do
                    local icon = (type(entry) == "string" and _G[entry]) or (type(entry) == "table" and entry) or nil
                    if icon and not seenQuestieIcons[icon] and not icon.miniMapIcon and (not isWorld or IsFrameVisibleSafe(icon)) then
                        seenQuestieIcons[icon] = true
                        local spec = ExtractQuestieAvailableSpec(icon, mapID)
                        if spec then pushSpec(spec) end
                    end
                end
            end
        end
    end
    if hbdPins and type(hbdPins.EnumerateWorldMapIcons) == "function" then
        local okI, iter, s, v = pcall(hbdPins.EnumerateWorldMapIcons, hbdPins)
        if not okI then
            okI, iter, s, v = pcall(hbdPins.EnumerateWorldMapIcons)
        end
        if okI and type(iter) == "function" then
            for icon in iter, s, v do
                if icon and not seenQuestieIcons[icon] and (not isWorld or IsFrameVisibleSafe(icon)) then
                    seenQuestieIcons[icon] = true
                    local spec = ExtractQuestieManualSpec(icon, mapID) or ExtractQuestieAvailableSpec(icon, mapID)
                    if spec then pushSpec(spec) end
                end
            end
        end
    end

    -- 2. Blizzard C_AreaPoiInfo
    if _G.C_AreaPoiInfo and type(_G.C_AreaPoiInfo.GetAreaPOIForMap) == "function"
        and type(_G.C_AreaPoiInfo.GetAreaPOIInfo) == "function"
    then
        local okIds, poiIDs = pcall(_G.C_AreaPoiInfo.GetAreaPOIForMap, mapID)
        if okIds and type(poiIDs) == "table" then
            for _, poiID in ipairs(poiIDs) do
                local okInfo, info = pcall(_G.C_AreaPoiInfo.GetAreaPOIInfo, mapID, poiID)
                if okInfo and type(info) == "table" and info.position and type(info.position.GetXY) == "function" then
                    local okXY, px, py = pcall(info.position.GetXY, info.position)
                    if okXY and IsSafeNumber(px) and IsSafeNumber(py) then
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = info.name,
                            subtitle = info.description,
                            rawType = info.atlasName or "",
                            iconTexture = (type(info.textureIndex) == "string") and info.textureIndex or nil,
                            source = "blizz_poi",
                        })
                    end
                end
            end
        end
    end

    -- 3. Blizzard / Addon non-quest & undiscovered quest-offer (!) pins via mapFrame:EnumerateAllPins()
    if mapFrame and type(mapFrame.EnumerateAllPins) == "function" then
        local okE, iter, s, v = pcall(mapFrame.EnumerateAllPins, mapFrame)
        if okE and type(iter) == "function" then
            for pin in iter, s, v do
                if IsFrameVisibleSafe(pin) and not IsChronoRouteMarker(pin) then
                    local px, py = ExtractPinNormXY(pin)
                    local handledOffer = false
                    if pin.sourceIcon and type(pin.sourceIcon.data) == "table" and pin.sourceIcon.data.Type == "available" then
                        local spec = ExtractQuestieAvailableSpec(pin.sourceIcon, mapID)
                        if spec then
                            spec.nx = px or spec.nx
                            spec.ny = py or spec.ny
                            spec.source = "ebfm_questie_available"
                            pushSpec(spec)
                        end
                        handledOffer = true
                    else
                        local isOffer, qID, qTitle, qSub = IsBlizzQuestOfferPin(pin)
                        if isOffer and px and py then
                            pushSpec({
                                id = qID and ("quest_pickup:" .. tostring(qID)) or nil,
                                mapID = mapID,
                                nx = px,
                                ny = py,
                                name = qTitle,
                                subtitle = qSub,
                                category = "quest_pickup",
                                questID = qID,
                                iconTexture = "Interface\\GossipFrame\\AvailableQuestIcon",
                                source = "blizz_quest_offer",
                            })
                            handledOffer = true
                        end
                    end
                    if not handledOffer and not IsQuestPinObject(pin) then
                    if pin.sourceIcon then
                        local spec = ExtractQuestieManualSpec(pin.sourceIcon, mapID)
                        if spec then
                            spec.nx = px or spec.nx
                            spec.ny = py or spec.ny
                            spec.source = "ebfm_questie"
                            pushSpec(spec)
                        end
                    elseif pin.poiInfo and type(pin.poiInfo) == "table" and px and py then
                        local pi = pin.poiInfo
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = pi.name,
                            subtitle = pi.description,
                            rawType = pi.atlasName or "",
                            source = "pin_poi",
                        })
                    elseif pin.vignetteInfo and type(pin.vignetteInfo) == "table" and px and py then
                        local vi = pin.vignetteInfo
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = vi.name,
                            rawType = vi.atlasName or "",
                            source = "vignette",
                        })
                    elseif (pin.journalInstanceID or pin.dungeonID) and px and py then
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = pin.name or pin.title or "Dungeon",
                            subtitle = pin.description,
                            rawType = "dungeon",
                            source = "dungeon_pin",
                        })
                    elseif pin.taxiNodeData and type(pin.taxiNodeData) == "table" and px and py then
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = pin.taxiNodeData.name or "Flight Master",
                            rawType = "flight",
                            source = "taxi_pin",
                        })
                    elseif pin.gossipPoiID and px and py then
                        pushSpec({
                            mapID = mapID,
                            nx = px,
                            ny = py,
                            name = pin.name or "Point of Interest",
                            rawType = "map_poi",
                            source = "gossip_poi",
                        })
                    elseif pin.pluginName and pin.coord then
                        local hx, hy = DecodeHandyNotesCoord(pin.coord)
                        if hx and hy then
                            pushSpec({
                                mapID = mapID,
                                nx = px or hx,
                                ny = py or hy,
                                name = pin.name or pin.title or tostring(pin.pluginName),
                                subtitle = pin.desc or pin.description,
                                rawType = tostring(pin.pluginName),
                                source = "handynotes",
                            })
                        end
                    end
                    end
                end
            end
        end
    end

    -- 3b. Retail Blizzard C_QuestLine available quest lines (!)
    if _G.C_QuestLine and type(_G.C_QuestLine.GetAvailableQuestLines) == "function" then
        local okQL, qlList = pcall(_G.C_QuestLine.GetAvailableQuestLines, mapID)
        if okQL and type(qlList) == "table" then
            for _, entry in ipairs(qlList) do
                if type(entry) == "table" and not entry.isHidden
                    and type(entry.questID) == "number" and entry.questID > 0
                    and IsSafeNumber(entry.x) and IsSafeNumber(entry.y)
                    and not IsPlayerOnOrDoneQuest(entry.questID)
                then
                    pushSpec({
                        id = "quest_pickup:" .. tostring(entry.questID),
                        mapID = mapID,
                        nx = entry.x,
                        ny = entry.y,
                        name = (type(entry.questName) == "string" and entry.questName ~= "" and entry.questName) or ResolveQuestTitle(entry.questID) or ("Quest #" .. tostring(entry.questID)),
                        category = "quest_pickup",
                        questID = entry.questID,
                        iconTexture = "Interface\\GossipFrame\\AvailableQuestIcon",
                        source = "blizz_questline",
                    })
                end
            end
        end
    end

    -- 4. Leatrix Maps & EBFM Leatrix icon frames on canvas
    local function isClickableLeatrixPin(pin, d)
        if pin and pin.DungeonMaps ~= nil then
            return true
        end
        if type(d[13]) == "number" and d[13] > 0 then
            return true
        end
        local dType = d[1]
        if dType == "Dungeon" or dType == "Raid" or dType == "Dunraid" or dType == "Arrow" then
            return true
        end
        return false
    end

    local function scanLeatrixPin(pin)
        if not pin or not IsFrameVisibleSafe(pin) or type(pin.data) ~= "table" then
            return false
        end
        if pin.isLeaMapsPin ~= true and pin.shownIcon == nil then
            return false
        end
        local d = pin.data
        if type(d[1]) ~= "string" then
            return false
        end
        local dType = d[1]
        local facTag = dType:sub(-1)
        local facOK = true
        if dType:match("^Flight[AH]$") or dType:match("^Travel[AH]$") or dType:match("^Portal[AH]$") then
            facOK = IsFactionCompatible(facTag, playerFaction)
        end
        if facOK and IsSafeNumber(d[2]) and IsSafeNumber(d[3]) then
            local reqShift = isWorld and isClickableLeatrixPin(pin, d) or false
            pushSpec({
                mapID = mapID,
                nx = d[2] / 100,
                ny = d[3] / 100,
                name = d[4],
                subtitle = d[5],
                rawType = dType,
                source = "leatrix",
                requiresShift = reqShift,
            })
        end
        return true
    end

    local canvas = mapFrame and ((mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)) or nil
    if canvas and type(canvas.GetChildren) == "function" then
        local okC, children = pcall(function() return { canvas:GetChildren() } end)
        if okC and type(children) == "table" then
            for _, child in ipairs(children) do
                if child and not scanLeatrixPin(child) and type(child.GetChildren) == "function" and not IsChronoRouteMarker(child) then
                    local okSub, subChildren = pcall(function() return { child:GetChildren() } end)
                    if okSub and type(subChildren) == "table" then
                        for _, sub in ipairs(subChildren) do
                            scanLeatrixPin(sub)
                        end
                    end
                end
            end
        end
    end

    -- Optional extra sources hook (used by integrations & tests)
    if type(self._extraPOISources) == "table" then
        for _, fn in ipairs(self._extraPOISources) do
            if type(fn) == "function" then
                local okX, list = pcall(fn, mapFrame, mapID, playerFaction)
                if okX and type(list) == "table" then
                    for _, spec in ipairs(list) do
                        pushSpec(spec)
                    end
                end
            end
        end
    end

    -- 5. TravelNetwork.FLIGHT_NODES fallback on this map
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.FLIGHT_NODES) == "table" then
        for nodeID, node in pairs(net.FLIGHT_NODES) do
            if type(nodeID) == "number" and type(node) == "table" and node.uiMapID == mapID
                and (not net.IsFactionMatch or net:IsFactionMatch(node.faction, playerFaction))
            then
                local fx, fy = ProjectWorldToMapNorm(node, mapID)
                if fx and fy then
                    pushSpec({
                        mapID = mapID,
                        nx = fx,
                        ny = fy,
                        name = node.name or "Flight Master",
                        rawType = "flight",
                        source = "flight_network",
                    })
                end
            end
        end
    end

    -- 6. Include currently active POI on this map so clicking it again toggles/cancels cleanly
    if self._activePOI and self._activePOI.mapID == mapID and IsSafeNumber(self._activePOI.nx) and IsSafeNumber(self._activePOI.ny) then
        out[#out + 1] = self._activePOI
    end

    return out
end

function MapPOIRouting:FindPOIAtCursor(mapFrame, mapID, nx, ny, w, h, hitRadiusPx, clickOpts)
    if not IsSafeNumber(mapID) or not IsSafeNumber(nx) or not IsSafeNumber(ny)
        or not IsSafeNumber(w) or not IsSafeNumber(h) or w <= 10 or h <= 10
    then
        return nil, "invalid"
    end
    if self:IsQuestPinUnderCursor(mapFrame, mapID, nx, ny, w, h, self.QUEST_EXCLUSION_RADIUS_PX) then
        return nil, "quest_pin"
    end
    local shiftDown = (type(clickOpts) == "table" and clickOpts.shiftDown == true) or false
    local r = hitRadiusPx or ((mapFrame == _G.BattlefieldMapFrame) and self.BFM_HIT_RADIUS_PX or self.WORLD_HIT_RADIUS_PX)
    local bestDistSq = r * r
    local best = nil
    local skippedShiftDistSq = r * r
    local sawRequiresShift = false
    local candidates = self:CollectMapPOIs(mapFrame, mapID)
    for i = 1, #candidates do
        local c = candidates[i]
        local dSq = PixelDistSq(nx, ny, c.nx, c.ny, w, h)
        if shiftDown then
            if (c.requiresShift == true or c.source == "leatrix") and dSq <= bestDistSq then
                bestDistSq = dSq
                best = c
            end
        else
            if c.requiresShift == true then
                if dSq <= skippedShiftDistSq then
                    skippedShiftDistSq = dSq
                    sawRequiresShift = true
                end
            elseif dSq <= bestDistSq then
                bestDistSq = dSq
                best = c
            end
        end
    end
    if best then
        return best, "ok"
    end
    if (not shiftDown) and sawRequiresShift then
        return nil, "requires_shift"
    end
    return nil, "none"
end

function MapPOIRouting:HasActivePOI()
    return self._activePOI ~= nil
end

function MapPOIRouting:GetActivePOI()
    return self._activePOI
end

function MapPOIRouting:RestorePersistedPOI()
    if CR.Config and CR.Config.Init then CR.Config:Init() end
    local saved = CR.Config and CR.Config.charDb and CR.Config.charDb.activeMapPOI or nil
    if type(saved) == "table" and saved.id and saved.loc then
        self._activePOI = saved
        return saved
    end
    return nil
end

local function StripPOINodes(plan)
    if not plan or type(plan.orderedNodes) ~= "table" then return end
    local kept = {}
    for i = 1, #plan.orderedNodes do
        local n = plan.orderedNodes[i]
        if not (n and n.kind == "map_poi") then
            kept[#kept + 1] = n
        end
    end
    plan.orderedNodes = kept
end

local function BuildPOINode(poi)
    return {
        id = poi.id or "map_poi",
        kind = "map_poi",
        poiCategory = poi.category or "map_poi",
        poiName = poi.name or "Map POI",
        poiSubtitle = poi.subtitle,
        questID = (type(poi.questID) == "number" and poi.questID > 0) and poi.questID or nil,
        iconTexture = poi.iconTexture,
        npcID = poi.npcID,
        locations = { poi.loc },
        label = poi.name or "Map POI",
    }
end

function MapPOIRouting:ApplyPOIFastPath(reason)
    if type(CR.currentPlan) == "table"
        and type(CR.currentPlan.orderedNodes) == "table"
        and type(CR.lastSnapshot) == "table"
        and CR.lastSnapshot.position ~= nil
        and CR.EventBus
        and type(CR.EventBus.DispatchPlan) == "function"
    then
        local updated = self:InjectPOIStep(CR.currentPlan, CR.lastSnapshot)
        CR.EventBus:DispatchPlan(updated, CR.lastSnapshot, { skipWatchSync = true })
        return true
    end
    if CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(reason or "map_poi_click", true)
    end
    return false
end

function MapPOIRouting:SetTargetPOI(poi)
    if type(poi) ~= "table" or not poi.loc then return false end
    if CR.Config and CR.Config.Init then CR.Config:Init() end
    self._activePOI = poi
    if CR.Config and CR.Config.charDb then
        CR.Config.charDb.activeMapPOI = poi
    end
    if CR.Navigation and CR.Navigation.TravelOracle then
        CR.Navigation.TravelOracle._committedJourney = nil
    end
    if CR.EventBus then
        CR.EventBus._lastSteerKey = nil
    end
    if CR.Print then
        CR:Print("Routing to: " .. tostring(poi.name or "POI") .. " (click again or Skip to cancel)")
    end
    self:ApplyPOIFastPath("map_poi_click")
    if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
    return true
end

function MapPOIRouting:ClearTargetPOI(reason, silent)
    local had = (self._activePOI ~= nil)
    self._activePOI = nil
    if CR.Config and CR.Config.charDb then
        CR.Config.charDb.activeMapPOI = nil
    end
    if CR.currentPlan then
        StripPOINodes(CR.currentPlan)
    end
    if CR.Navigation and CR.Navigation.TravelOracle then
        CR.Navigation.TravelOracle._committedJourney = nil
    end
    if CR.EventBus then
        CR.EventBus._lastSteerKey = nil
    end
    if not had or silent then
        return had
    end
    if type(CR.currentPlan) == "table" and type(CR.lastSnapshot) == "table"
        and CR.EventBus and type(CR.EventBus.DispatchPlan) == "function"
    then
        CR.EventBus:DispatchPlan(CR.currentPlan, CR.lastSnapshot, { skipWatchSync = true })
    elseif CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty(reason or "map_poi_clear", true)
    end
    if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
    return true
end

function MapPOIRouting:ToggleTargetPOI(poi)
    if type(poi) ~= "table" or not poi.loc then return false, "invalid" end
    local cur = self._activePOI
    if cur then
        local sameID = (cur.id ~= nil and poi.id ~= nil and cur.id == poi.id)
        local sameSpot = false
        if not sameID and cur.mapID == poi.mapID and cur.loc and poi.loc then
            local net = CR.Navigation and CR.Navigation.TravelNetwork
            if net and net.PlanarDistance then
                local d = net:PlanarDistance(cur.loc, poi.loc)
                sameSpot = (type(d) == "number" and d <= self.TOGGLE_SAME_YARDS)
            end
        end
        if sameID or sameSpot then
            self:ClearTargetPOI("map_poi_toggle", false)
            return false, "cleared"
        end
    end
    self:SetTargetPOI(poi)
    return true, "set"
end

local SERVICE_EVENT_CATEGORIES = {
    MAIL_SHOW = { mailbox = true },
    BANKFRAME_OPENED = { bank = true },
    AUCTION_HOUSE_SHOW = { auction = true },
    MERCHANT_SHOW = { vendor = true },
    TRAINER_SHOW = { class_trainer = true, prof_trainer = true },
    TAXIMAP_OPENED = { taxi = true },
    GOSSIP_SHOW = { innkeeper = true, map_poi = true },
}

function MapPOIRouting:CheckArrival(pos, serviceEvent, skipDispatch)
    local poi = self._activePOI
    if not poi or not poi.loc or not pos then return false end
    if poi.category == "quest_pickup" then
        return false
    end
    if (_G.UnitOnTaxi and _G.UnitOnTaxi("player") == true) or (CR.lastSnapshot and CR.lastSnapshot.onTaxi == true) then
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wp = (net and net.ToWorldPos and net:ToWorldPos(pos)) or pos
    local wPoi = (net and net.ToWorldPos and net:ToWorldPos(poi.loc)) or poi.loc
    if (wp.instanceID or 1) ~= (wPoi.instanceID or 1) then
        return false
    end
    local d = (net and net.PlanarDistance and net:PlanarDistance(wp, wPoi)) or math.huge
    local catMatch = serviceEvent and SERVICE_EVENT_CATEGORIES[serviceEvent] and SERVICE_EVENT_CATEGORIES[serviceEvent][poi.category] == true
    local arrived = (d <= self.ARRIVAL_RADIUS_YARDS) or (catMatch and d <= self.SERVICE_ARRIVAL_RADIUS_YARDS)
    if not arrived then return false end

    local name = tostring(poi.name or "POI")
    self._activePOI = nil
    if CR.Config and CR.Config.charDb then
        CR.Config.charDb.activeMapPOI = nil
    end
    if CR.currentPlan then
        StripPOINodes(CR.currentPlan)
    end
    if CR.Navigation and CR.Navigation.TravelOracle then
        CR.Navigation.TravelOracle._committedJourney = nil
    end
    if CR.EventBus then
        CR.EventBus._lastSteerKey = nil
    end
    if CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
        if CR.Print then
            CR:Print("Arrived at " .. name .. " — Auto is Off.")
        end
        if not skipDispatch and CR.EventBus and CR.EventBus.EnterAutoOffIdle then
            CR.EventBus:EnterAutoOffIdle(CR.lastSnapshot)
        end
        if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
        return true
    end
    if CR.Print then
        CR:Print("Arrived at " .. name .. " — resuming route.")
    end
    if not skipDispatch then
        self:ApplyPOIFastPath("poi_arrived")
        if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
    end
    return true
end

function MapPOIRouting:OnQuestAccepted(questID)
    local poi = self._activePOI
    if not poi or poi.category ~= "quest_pickup" or type(questID) ~= "number" or poi.questID ~= questID then
        return false
    end
    local name = tostring(poi.name or ("Quest #" .. tostring(questID)))
    self._activePOI = nil
    if CR.Config and CR.Config.charDb then
        CR.Config.charDb.activeMapPOI = nil
    end
    if CR.Config and CR.Config.RemoveSkippedForQuest then
        CR.Config:RemoveSkippedForQuest(questID)
    end
    if CR.currentPlan then
        StripPOINodes(CR.currentPlan)
    end
    if CR.Navigation and CR.Navigation.TravelOracle then
        CR.Navigation.TravelOracle._committedJourney = nil
    end
    if CR.EventBus then
        CR.EventBus._lastSteerKey = nil
    end
    if CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
        if CR.Print then
            CR:Print("Accepted " .. name .. " — Auto is Off.")
        end
        if CR.EventBus and CR.EventBus.EnterAutoOffIdle then
            CR.EventBus:EnterAutoOffIdle(CR.lastSnapshot)
        end
        if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
            CR.UI.TrackerDock:Relayout()
        end
        return true
    end
    if CR.Print then
        CR:Print("Accepted " .. name .. " — resuming route.")
    end
    if CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.Relayout then
        CR.UI.TrackerDock:Relayout()
    end
    return true
end

function MapPOIRouting:InjectPOIStep(plan, snapshot)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    StripPOINodes(plan)
    local poi = self._activePOI
    if not poi or not poi.loc then
        return plan
    end
    if poi.category == "quest_pickup" and type(poi.questID) == "number" and poi.questID > 0 and snapshot then
        local onQ = type(snapshot.activeQuests) == "table" and snapshot.activeQuests[poi.questID] ~= nil
        local doneQ = type(snapshot.completedQuests) == "table" and snapshot.completedQuests[poi.questID] == true
        if onQ or doneQ then
            self._activePOI = nil
            if CR.Config and CR.Config.charDb then
                CR.Config.charDb.activeMapPOI = nil
            end
            return plan
        end
    end
    local dr = CR.Automation and CR.Automation.DeathRouting
    if dr and dr.IsPlayerDeadOrGhost and dr:IsPlayerDeadOrGhost(snapshot) then
        return plan
    end
    if snapshot and snapshot.position then
        if self:CheckArrival(snapshot.position, nil, true) then
            return plan
        end
    end
    table.insert(plan.orderedNodes, 1, BuildPOINode(poi))
    return plan
end

function MapPOIRouting:HandleMapClick(mapFrame, mapID, nx, ny, w, h, clickOpts)
    local poi, reason = self:FindPOIAtCursor(mapFrame, mapID, nx, ny, w, h, nil, clickOpts)
    if not poi then
        return false, reason
    end
    local active, status = self:ToggleTargetPOI(poi)
    return true, status, poi, active
end

local function ProbeSurfaceCursor(mapFrame)
    if not mapFrame or not IsFrameVisibleSafe(mapFrame) then return nil end
    local canvas = (mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)
    local mapID = mapFrame.GetMapID and mapFrame:GetMapID()
    if not canvas or not IsSafeNumber(mapID) then return nil end
    if type(_G.GetCursorPosition) ~= "function" then return nil end
    local okC, rawX, rawY = pcall(_G.GetCursorPosition)
    if not okC or not IsSafeNumber(rawX) or not IsSafeNumber(rawY) then return nil end
    local w = canvas.GetWidth and canvas:GetWidth() or 0
    local h = canvas.GetHeight and canvas:GetHeight() or 0
    local left = canvas.GetLeft and canvas:GetLeft()
    local top = canvas.GetTop and canvas:GetTop()
    if not IsSafeNumber(w) or not IsSafeNumber(h) or w <= 10 or h <= 10
        or not IsSafeNumber(left) or not IsSafeNumber(top)
    then
        return nil
    end
    local eff = (canvas.GetEffectiveScale and canvas:GetEffectiveScale()) or 1
    if not IsSafeNumber(eff) or eff <= 0 then eff = 1 end
    local cx, cy = rawX / eff, rawY / eff
    local nx = (cx - left) / w
    local ny = (top - cy) / h
    if nx < 0 or nx > 1 or ny < 0 or ny > 1 then return nil end
    return mapFrame, mapID, nx, ny, w, h
end

function MapPOIRouting:InstallHooks()
    if self._hooksInstalled or not _G.CreateFrame then
        return self._hooksInstalled
    end
    local f = _G.CreateFrame("Frame")
    if not f or type(f.RegisterEvent) ~= "function" or type(f.SetScript) ~= "function" then
        return false
    end
    self._hooksInstalled = true
    self._hookFrame = f
    pcall(f.RegisterEvent, f, "GLOBAL_MOUSE_DOWN")
    pcall(f.RegisterEvent, f, "GLOBAL_MOUSE_UP")
    local downX, downY, downAt, downShift, downShiftPOI = nil, nil, nil, false, nil
    f:SetScript("OnEvent", function(_, event, button)
        if button ~= "LeftButton" then return end
        if event == "GLOBAL_MOUSE_DOWN" then
            downShift = false
            downShiftPOI = nil
            if _G.ChatEdit_GetActiveWindow and _G.ChatEdit_GetActiveWindow() then
                downX, downY, downAt = nil, nil, nil
                return
            end
            if IsFrameVisibleSafe(_G.WorldMapFrame) or IsFrameVisibleSafe(_G.BattlefieldMapFrame) then
                if (_G.IsControlKeyDown and _G.IsControlKeyDown())
                    or (_G.IsAltKeyDown and _G.IsAltKeyDown())
                then
                    downX, downY, downAt = nil, nil, nil
                    return
                end
                if type(_G.GetCursorPosition) == "function" then
                    local ok, x, y = pcall(_G.GetCursorPosition)
                    if ok and IsSafeNumber(x) and IsSafeNumber(y) then
                        downX, downY = x, y
                        downAt = (_G.GetTime and _G.GetTime()) or 0
                        downShift = (_G.IsShiftKeyDown and _G.IsShiftKeyDown() == true) or false
                        if downShift then
                            local mf, mID, nx, ny, w, h = ProbeSurfaceCursor(_G.WorldMapFrame)
                            if not mf then
                                mf, mID, nx, ny, w, h = ProbeSurfaceCursor(_G.BattlefieldMapFrame)
                            end
                            if mf and mID then
                                downShiftPOI = MapPOIRouting:FindPOIAtCursor(mf, mID, nx, ny, w, h, nil, { shiftDown = true })
                            end
                        end
                    end
                end
            else
                downX, downY, downAt = nil, nil, nil
            end
        elseif event == "GLOBAL_MOUSE_UP" then
            local sx, sy, st, wasShift, capturedPOI = downX, downY, downAt, downShift, downShiftPOI
            downX, downY, downAt, downShift, downShiftPOI = nil, nil, nil, false, nil
            if not sx or not sy then return end
            if _G.ChatEdit_GetActiveWindow and _G.ChatEdit_GetActiveWindow() then
                return
            end
            if (_G.IsControlKeyDown and _G.IsControlKeyDown())
                or (_G.IsAltKeyDown and _G.IsAltKeyDown())
            then
                return
            end
            local now = (_G.GetTime and _G.GetTime()) or 0
            if st and (now - st) > MapPOIRouting.MAX_CLICK_HOLD_SEC then
                return
            end
            if type(_G.GetCursorPosition) == "function" then
                local ok, ux, uy = pcall(_G.GetCursorPosition)
                if ok and IsSafeNumber(ux) and IsSafeNumber(uy) then
                    local dx, dy = ux - sx, uy - sy
                    if (dx * dx + dy * dy) > (MapPOIRouting.MAX_CLICK_DRAG_PX * MapPOIRouting.MAX_CLICK_DRAG_PX) then
                        return
                    end
                end
            end
            local isShift = (wasShift == true) or (_G.IsShiftKeyDown and _G.IsShiftKeyDown() == true) or false
            if isShift and capturedPOI then
                MapPOIRouting:ToggleTargetPOI(capturedPOI)
                return
            end
            local mapFrame, mapID, nx, ny, w, h = ProbeSurfaceCursor(_G.WorldMapFrame)
            if not mapFrame then
                mapFrame, mapID, nx, ny, w, h = ProbeSurfaceCursor(_G.BattlefieldMapFrame)
            end
            if mapFrame and mapID then
                MapPOIRouting:HandleMapClick(mapFrame, mapID, nx, ny, w, h, { shiftDown = isShift })
            end
        end
    end)
    return true
end
