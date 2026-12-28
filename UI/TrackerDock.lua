-- Seamless route dock matched to ObjectiveTrackerFrame Edit Mode position and width, with height budgeting.
local _, CR = ...
CR = CR or _G.ChronoRoute

local TrackerDock = {}
CR.UI.TrackerDock = TrackerDock

TrackerDock.SCREEN_MARGIN = 12
TrackerDock.MIN_TRACKER_HEIGHT = 180
TrackerDock.GAP = 4
TrackerDock.OVERLAP_AREA_RADIUS_YARDS = 260
TrackerDock.PLAYER_IN_AREA_RADIUS_YARDS = 320
TrackerDock.PLAYER_LIVE_SPAWN_RADIUS_YARDS = 240
TrackerDock.MAX_OVERLAP_GROUP_QUESTS = 4
TrackerDock.NEARBY_PICKUP_AREA_MARGIN_YARDS = 220
TrackerDock.NEARBY_PICKUP_OVERLAP_RADIUS_YARDS = 260
TrackerDock.NEARBY_PICKUP_RELATED_MAX_YARDS = 450
TrackerDock.MAX_NEARBY_AREA_PICKUPS = 2
TrackerDock.MEDIUM_TERM_PICKUP_MAX_YARDS = 1500
TrackerDock.MEDIUM_TERM_CLOSE_PLAYER_YARDS = 220
TrackerDock.MEDIUM_TERM_CLOSE_PRIMARY_YARDS = 180
TrackerDock.MEDIUM_TERM_MIN_HEADING_COS = 0.38
TrackerDock.MEDIUM_TERM_PICKUP_MAX_SCAN = 10
TrackerDock.SPINNER_TRACK_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\SpinnerTrack.tga"
TrackerDock.SPINNER_ARC_PATH = "Interface\\AddOns\\ChronoRoute\\Assets\\SpinnerArc.tga"

local function LocDistYards(a, b)
    if not a or not b then return math.huge end
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x)
        local ay = a.mapY or (a.coordSpace == "map" and a.y)
        local bx = b.mapX or (b.coordSpace == "map" and b.x)
        local by = b.mapY or (b.coordSpace == "map" and b.y)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * 40
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.PlanarDistance then
        return net:PlanarDistance(a, b)
    end
    if (a.instanceID or 1) ~= (b.instanceID or 1) then return math.huge end
    return math.sqrt(((a.x or 0) - (b.x or 0)) ^ 2 + ((a.y or 0) - (b.y or 0)) ^ 2)
end

local function MinLocToListDist(pos, locs)
    if not pos or type(locs) ~= "table" or #locs == 0 then return math.huge end
    local best = math.huge
    for _, l in ipairs(locs) do
        local d = LocDistYards(pos, l)
        if d < best then best = d end
    end
    return best
end

local function ListsOverlapDist(locsA, locsB)
    if type(locsA) ~= "table" or #locsA == 0 or type(locsB) ~= "table" or #locsB == 0 then
        return math.huge
    end
    local best = math.huge
    local limA = math.min(#locsA, 16)
    local limB = math.min(#locsB, 16)
    for ia = 1, limA do
        for ib = 1, limB do
            local d = LocDistYards(locsA[ia], locsB[ib])
            if d < best then best = d end
        end
    end
    return best
end

local function IsEditModeActive()
    local em = _G.EditModeManagerFrame
    return em and em.editModeActive == true
end

local function DetectHostTracker()
    local candidates = {
        _G.ObjectiveTrackerFrame,
        _G.QuestWatchFrame,
        _G["!KalielsTrackerFrame"],
        _G.KalielsTrackerFrame,
        _G.Questie_BaseFrame,
    }
    for _, f in ipairs(candidates) do
        if f and f.IsShown and f:IsShown() then
            return f
        end
    end
    return _G.ObjectiveTrackerFrame or _G.QuestWatchFrame
end

local function ReadPoints(frame)
    if not frame or not frame.GetNumPoints or not frame.GetPoint then return nil end
    local n = frame:GetNumPoints() or 0
    if n == 0 then return nil end
    local pts = {}
    for i = 1, n do
        local p, rel, rp, x, y = frame:GetPoint(i)
        if p then
            pts[#pts + 1] = { p = p, rel = rel, rp = rp, x = x or 0, y = y or 0 }
        end
    end
    return #pts > 0 and pts or nil
end

local function RestorePoints(frame, pts)
    if not frame or not pts or #pts == 0 then return end
    frame:ClearAllPoints()
    for _, pt in ipairs(pts) do
        frame:SetPoint(pt.p, pt.rel, pt.rp, pt.x, pt.y)
    end
end

local function GetScreenGeometry(frame)
    if not frame or not _G.UIParent then return nil end
    local cx = frame.GetCenter and frame:GetCenter()
    local top = frame.GetTop and frame:GetTop()
    local fScale = frame.GetEffectiveScale and frame:GetEffectiveScale()
    local uScale = _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale()
    if type(cx) ~= "number" or type(top) ~= "number" or type(fScale) ~= "number" or type(uScale) ~= "number" or uScale <= 0 then
        return nil
    end
    local ratio = fScale / uScale
    if ratio <= 0 then return nil end
    return cx * ratio, top * ratio, ratio
end

local function GetVisualBounds(host)
    if not host or not _G.UIParent then return 240, 0 end
    local uScale = _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale() or 1
    local fScale = (host.GetEffectiveScale and host:GetEffectiveScale()) or uScale
    local ratio = (uScale > 0 and fScale / uScale) or 1
    local rawW = host.GetWidth and host:GetWidth()
    local rawCenter = host.GetCenter and host:GetCenter()
    local frameW = type(rawW) == "number" and (rawW * ratio) or 240
    local frameCenter = type(rawCenter) == "number" and (rawCenter * ratio) or nil

    local header = host.Header
    local bg = header and header.Background
    if bg and (not bg.IsShown or bg:IsShown()) and bg.GetLeft and bg.GetRight and uScale > 0 then
        local l, r = bg:GetLeft(), bg:GetRight()
        local bScale = (bg.GetEffectiveScale and bg:GetEffectiveScale()) or fScale
        if type(l) == "number" and type(r) == "number" and type(bScale) == "number" then
            local s = bScale / uScale
            local sl, sr = l * s, r * s
            local bgSpan = sr - sl
            if frameW > 0 and bgSpan >= frameW * 0.95 and bgSpan <= frameW * 1.35 then
                local w = math.floor((bgSpan / 1.10) + 0.5)
                local c = sl + 0.54 * (bgSpan / 1.10)
                local xOff = frameCenter and (c - frameCenter) or 0
                return math.max(180, math.min(420, w)), xOff
            end
        end
    end
    return math.max(180, math.min(420, math.floor(frameW + 0.5))), 0
end

local function FormatModeLabel()
    local mode = CR.Config and CR.Config:Get("mode") or "auto"
    if CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled() then
        local nodes = CR.currentPlan and CR.currentPlan.orderedNodes
        if type(nodes) == "table" and #nodes > 0 then
            return "Manual Route (Auto: Off)"
        end
        return "Auto: Off"
    end
    local sub = CR.Config and CR.Config:Get("targetSubMode") or "recommended"
    if mode == "dungeon_prep" then
        local plan = CR.currentPlan
        local selID = CR.Config and CR.Config.Get and CR.Config:Get("selectedDungeonID")
        if not selID or (plan and (plan.dungeonCompleted or plan.noDungeonSelected)) then
            local doneName = (plan and plan.completedDungeonName)
                or (CR.Config and CR.Config.charDb and CR.Config.charDb.lastCompletedDungeonName)
            return doneName and "Dungeon Prep: Complete" or "Dungeon Prep: Select Dungeon"
        end
        local dName = (plan and plan.dungeonName) or "Dungeon"
        if plan and plan.postDungeonTurnin then
            return "Dungeon Turn-Ins: " .. dName
        end
        return string.format("Dungeon (%s): %s", sub == "focused" and "Focused" or "Rec", dName)
    elseif mode == "target" then
        local cLabel = CR.Config and CR.Config.charDb and CR.Config.charDb.activeCampaignLabel
        if type(cLabel) == "string" and cLabel ~= "" then
            local cMeta = CR.Config.charDb.activeCampaignMeta
            local prefix = (cMeta and cMeta.kind == "category") and "Zone: " or "Campaign: "
            return prefix .. cLabel
        end
        return "Target (" .. (sub == "focused" and "Focused" or "Recommended") .. ")"
    end
    local isMax = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(CR.lastSnapshot) == true) or false
    local rawPreset = CR.Config and CR.Config:Get("autoPreset") or (isMax and "gold" or "leveling")
    local preset = (CR.Config and CR.Config.GetEffectiveAutoPreset and CR.Config:GetEffectiveAutoPreset(CR.lastSnapshot, rawPreset)) or rawPreset
    if preset ~= "turnins" and CR.Config and CR.Config.GetPreferredStartZone then
        local prefZoneID, prefZoneName = CR.Config:GetPreferredStartZone()
        if prefZoneID then
            local zName = prefZoneName
            if not zName and CR.Solver and CR.Solver.RouteOptions and CR.Solver.RouteOptions.ResolveZoneName then
                zName = CR.Solver.RouteOptions:ResolveZoneName(prefZoneID, CR.lastSnapshot)
            end
            return "Route: " .. tostring(zName or ("Zone " .. tostring(prefZoneID)))
        end
    end
    if preset == "reputation" and CR.Config and CR.Config.Get then
        local repFID = CR.Config:Get("reputationFactionID")
        if repFID then
            local cap = CR.Compat and CR.Compat.CharacterAPI
            local goal = CR.Config.charDb and CR.Config.charDb.repFarmGoal
            local fName = (goal and goal.factionID == repFID and goal.factionName)
                or (cap and cap.GetFactionName and cap:GetFactionName(repFID))
                or ("Faction " .. tostring(repFID))
            if goal and goal.factionID == repFID and goal.targetStanding ~= nil and cap and cap.GetStandingLabel then
                return string.format("Auto: Rep — %s (%s)", fName, cap:GetStandingLabel(goal.targetStanding))
            end
            return "Auto: Rep — " .. fName
        end
    end
    local labels = {
        leveling = isMax and "Auto: Gold/hr" or "Auto: Leveling",
        gold = "Auto: Gold/hr",
        dungeons = isMax and "Auto: Gold+Dungeons" or "Auto: Lvling+Dungeons",
        completionist = "Auto: Completionist",
        reputation = "Auto: Reputation",
        turnins = "Auto: Turn In All",
    }
    return labels[preset] or ("Auto: " .. tostring(preset))
end

function TrackerDock:GetModeLabel()
    return FormatModeLabel()
end

function TrackerDock:FormatModeLabel(plan)
    return FormatModeLabel(plan)
end

local function AcquireQuestieDB()
    if _G.QuestieDB and (type(_G.QuestieDB.QueryNPCSingle) == "function" or type(_G.QuestieDB.QueryObjectSingle) == "function") then
        return _G.QuestieDB
    end
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, mod = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
        if ok and mod then return mod end
    end
    return nil
end

local function QueryEntityName(entityID, kind)
    if type(entityID) ~= "number" or entityID <= 0 then return nil end
    local qdb = AcquireQuestieDB()
    if qdb then
        if kind ~= "object" and type(qdb.QueryNPCSingle) == "function" then
            local ok, name = pcall(qdb.QueryNPCSingle, entityID, "name")
            if ok and type(name) == "string" and name ~= "" then return name end
        elseif kind == "object" and type(qdb.QueryObjectSingle) == "function" then
            local ok, name = pcall(qdb.QueryObjectSingle, entityID, "name")
            if ok and type(name) == "string" and name ~= "" then return name end
        end
    end
    if CR.Config and CR.Config.GetObservedEntity then
        local obs = CR.Config:GetObservedEntity(entityID, kind == "object")
        if obs and type(obs.name) == "string" and obs.name ~= "" then
            return obs.name
        end
    end
    return nil
end

local function FormatDurationShort(sec)
    if type(sec) ~= "number" or sec <= 0 then return nil end
    local r = math.floor(sec + 0.5)
    local m = math.floor(r / 60)
    local s = r % 60
    if m > 0 and s > 0 then
        return string.format("%dm %ds", m, s)
    elseif m > 0 then
        return string.format("%dm", m)
    end
    return string.format("%ds", s)
end

local function QueryZoneName(uiMapID)
    if type(uiMapID) ~= "number" or uiMapID <= 0 then return nil end
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(_G.C_Map.GetMapInfo, uiMapID)
        if ok and info and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.ZONE_NAMES) == "table" and net.ZONE_NAMES[uiMapID] then
        return net.ZONE_NAMES[uiMapID]
    end
    local prebuilt = CR.Providers and CR.Providers.PrebuiltGraph
    if prebuilt and type(prebuilt.GetDataset) == "function" then
        local flavor = (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile())
            or "forever"
        local ds = prebuilt:GetDataset(flavor)
        if ds and type(ds.zones) == "table" and ds.zones[uiMapID] then
            local z = ds.zones[uiMapID]
            if type(z) == "string" and z ~= "" then return z end
            if type(z) == "table" and type(z.n) == "string" and z.n ~= "" then return z.n end
        end
    end
    return nil
end

local function ResolveLiveObjectiveText(node, active)
    local objs = (active and type(active.objectives) == "table" and #active.objectives > 0) and active.objectives or nil
    if not objs and active and node and node.questID and CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.GetQuestObjectives then
        local fetched = CR.Compat.QuestAPI:GetQuestObjectives(node.questID)
        if type(fetched) == "table" and #fetched > 0 then
            objs = fetched
        end
    end
    if objs then
        local o = objs[node and node.objectiveIndex or 1]
        if not o or o.finished then
            for _, cand in ipairs(objs) do
                if cand and not cand.finished and type(cand.text) == "string" and cand.text ~= "" then
                    o = cand
                    break
                end
            end
        end
        if o and type(o.text) == "string" and o.text ~= "" then
            return o.text
        end
    end
    return node and node.text or nil
end

function TrackerDock:ResolveLocationDetails(node, graph, snapshot)
    if not node then return nil end
    local rec = graph and graph.quests and node.questID and graph.quests[node.questID]
    if node.kind == "pickup" and rec and rec.starterItemID then
        local itemName = nil
        if _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
            local ok, n = pcall(_G.C_Item.GetItemNameByID, rec.starterItemID)
            if ok and type(n) == "string" and n ~= "" then itemName = n end
        elseif type(_G.GetItemInfo) == "function" then
            local ok, n = pcall(_G.GetItemInfo, rec.starterItemID)
            if ok and type(n) == "string" and n ~= "" then itemName = n end
        end
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local haveItem = (lc and lc.GetBagItemCount and lc:GetBagItemCount(rec.starterItemID, snapshot) >= 1) or false
        local dropLoc = (not haveItem) and ((node.locations and node.locations[1]) or (rec.starterDrops and rec.starterDrops[1])) or nil
        if dropLoc and not haveItem then
            local dropNpc = QueryEntityName(dropLoc.npcID, "loot")
            local dropZone = QueryZoneName(dropLoc.uiMapID)
            local itemLabel = itemName or ("item #" .. rec.starterItemID)
            if dropNpc and dropZone then
                return "Loot " .. itemLabel .. " from " .. dropNpc .. " — " .. dropZone
            elseif dropNpc then
                return "Loot " .. itemLabel .. " from " .. dropNpc
            elseif dropZone then
                return "Loot " .. itemLabel .. " — " .. dropZone
            end
        end
        return "Use " .. (itemName or ("item #" .. rec.starterItemID)) .. " in bags to accept"
    end

    local loc = node.locations and node.locations[1]
    local npcName = loc and QueryEntityName(loc.npcID, node.objectiveKind)
    local zoneName = loc and QueryZoneName(loc.uiMapID)
    local placePart = zoneName

    if node.kind == "pickup" then
        if npcName and placePart then
            return "From: " .. npcName .. " — " .. placePart
        elseif npcName then
            return "From: " .. npcName
        elseif placePart then
            return "At: " .. placePart
        end
    elseif node.kind == "turnin" then
        if node.isInteriorFinisher or (rec and rec.hasInteriorFinisher) then
            local dName = node.dungeonName or (loc and loc.dungeonName) or (rec and rec.dungeonName) or "Dungeon"
            local line1 = "Complete inside " .. dName
            return placePart and (line1 .. "\nEntrance: " .. placePart) or line1
        end
        if npcName and placePart then
            return "To: " .. npcName .. " — " .. placePart
        elseif npcName then
            return "To: " .. npcName
        elseif placePart then
            return "At: " .. placePart
        end
    elseif node.kind == "objective" then
        local vr = CR.Automation and CR.Automation.VendorRouting
        local lc = CR.Graph and CR.Graph.LiveCollapse
        local ahLine = nil
        if node.itemID and vr and vr.GetAuctionatorPrices and vr.FormatCopper then
            local ahUnit = vr:GetAuctionatorPrices(node.itemID)
            if type(ahUnit) == "number" and ahUnit > 0 then
                local need = (node.itemCount and node.itemCount > 0 and node.itemCount) or (lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(node, rec)) or 1
                local have = (lc and lc.GetBagItemCount and lc:GetBagItemCount(node.itemID, snapshot)) or 0
                local missing = math.max(0, need - have)
                if missing > 0 then
                    ahLine = string.format("~%s · %s ea", vr:FormatCopper(ahUnit * missing), vr:FormatCopper(ahUnit))
                end
            end
        end
        if node.isCraftOrBuyItem == true then
            local itemName = nil
            if node.itemID then
                if _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
                    local ok, n = pcall(_G.C_Item.GetItemNameByID, node.itemID)
                    if ok and type(n) == "string" and n ~= "" then itemName = n end
                end
                if not itemName and type(_G.GetItemInfo) == "function" then
                    local ok, n = pcall(_G.GetItemInfo, node.itemID)
                    if ok and type(n) == "string" and n ~= "" then itemName = n end
                end
            end
            local ahSuffix = ahLine and (" (craft or AH: " .. ahLine .. ")") or " (craft or Auction House)"
            local hint = itemName and ("Obtain " .. itemName .. ahSuffix) or ("Obtain required item" .. ahSuffix)
            return placePart and (hint .. "\nAt: " .. placePart) or hint
        end
        if ahLine then
            return placePart and ("Area: " .. placePart .. "\nAH option: " .. ahLine) or ("AH option: " .. ahLine)
        end
        if placePart then
            return "Area: " .. placePart
        end
    elseif node.kind == "dungeon" then
        if placePart then
            return "Entrance: " .. placePart
        end
    elseif node.kind == "vendor" then
        local summary = {}
        if type(node.trashCount) == "number" and node.trashCount > 0 then
            summary[#summary + 1] = string.format("%d trash", node.trashCount)
        elseif node.hasTrash then
            summary[#summary + 1] = "Sell trash"
        end
        if node.needsRepair and type(node.lowestDurability) == "number" and node.lowestDurability < 100 then
            summary[#summary + 1] = string.format("Gear %d%%", node.lowestDurability)
        end
        if type(node.freeBagSlots) == "number" and (node.reason == "bags_full" or node.freeBagSlots <= 6) then
            summary[#summary + 1] = string.format("%d free slots", node.freeBagSlots)
        end
        local detailLine = #summary > 0 and table.concat(summary, " · ") or nil
        if detailLine and placePart then
            return detailLine .. "\nAt: " .. placePart
        elseif placePart then
            return "At: " .. placePart
        elseif detailLine then
            return detailLine
        end
    elseif node.kind == "bind_hearth" then
        local saveTxt = FormatDurationShort(node.savedSeconds)
        local detail = "Set home at " .. tostring(node.hubName or "Inn")
        if saveTxt then
            detail = detail .. " (saves ~" .. saveTxt .. " return)"
        end
        return placePart and (detail .. "\nAt: " .. placePart) or detail
    elseif node.kind == "ley_line" then
        local detail = node.tip or ("Stand on the " .. tostring(node.label or "Ley Line") .. " and cast " .. tostring(node.spellName or "Read Ley Line"))
        return placePart and (detail .. "\nAt: " .. placePart) or detail
    elseif node.kind == "dead_release" then
        return node.detail or "Click Release Spirit to evaluate Corpse Run vs Spirit Healer"
    elseif node.kind == "corpse_run" then
        if node.reason == "at_corpse" then
            return placePart and ("Standing at your corpse — resurrect now\nAt: " .. placePart)
                or "Standing at your corpse — resurrect now"
        end
        local runTxt = FormatDurationShort(node.corpseRunSeconds)
        local sickTxt = (type(node.sicknessSeconds) == "number" and node.sicknessSeconds > 0)
            and FormatDurationShort(node.sicknessSeconds)
            or nil
        local detail = runTxt and ("~" .. runTxt .. " run") or "Run to corpse"
        if sickTxt then
            detail = detail .. " (avoids " .. sickTxt .. " sickness)"
        end
        return placePart and (detail .. "\nAt: " .. placePart) or detail
    elseif node.kind == "spirit_healer" then
        local reasonTxt
        if node.reason == "no_sickness_faster" then
            reasonTxt = "No Rez Sickness (<= lvl 10)"
        elseif node.reason == "corpse_unreachable" then
            reasonTxt = "Corpse unreachable"
        else
            reasonTxt = "Faster than corpse run"
        end
        local saveTxt = FormatDurationShort(node.savedSeconds)
        if saveTxt then
            reasonTxt = reasonTxt .. " (saves ~" .. saveTxt .. ")"
        end
        return placePart and (reasonTxt .. "\nAt: " .. placePart) or reasonTxt
    elseif node.kind == "prof_trainer" then
        local capTxt = node.nextCap and ("Unlock cap " .. tostring(node.nextCap)) or "Train profession cap"
        return placePart and (capTxt .. "\nAt: " .. placePart) or capTxt
    elseif node.kind == "prof_recipe" then
        local line1 = "From: " .. tostring(node.vendorName or "Vendor")
        if type(node.note) == "string" and node.note ~= "" then
            line1 = line1 .. " — " .. node.note
        end
        return placePart and (line1 .. "\nAt: " .. placePart) or line1
    elseif node.kind == "auction" then
        local vr = CR.Automation and CR.Automation.VendorRouting
        if node.isQuestBuy == true then
            local lines = {}
            if node.topItemName then
                local costStr = (node.topItemTotalCopper and node.topItemTotalCopper > 0 and vr and vr.FormatCopper)
                    and (" (~" .. vr:FormatCopper(node.topItemTotalCopper) .. ")")
                    or ""
                lines[#lines + 1] = string.format("Buy: %s x%d%s", node.topItemName, node.topItemMissing or 1, costStr)
            end
            if (node.itemCount or 0) > 1 and (node.totalCostCopper or 0) > 0 and vr and vr.FormatCopper then
                lines[#lines + 1] = string.format("Est. total: ~%s (%d items)", vr:FormatCopper(node.totalCostCopper), node.itemCount)
            end
            if placePart then lines[#lines + 1] = "At: " .. placePart end
            return (#lines > 0) and table.concat(lines, "\n") or "Buy required quest items at the Auction House"
        end
        local gainStr = (vr and vr.FormatCopper and vr:FormatCopper(node.totalGainCopper)) or "profit"
        local line1 = string.format("%d item%s (+%s over vendor)",
            node.itemCount or 0, (node.itemCount or 0) == 1 and "" or "s", gainStr)
        if node.topItemName then
            line1 = line1 .. "\nTop: " .. node.topItemName
        end
        return placePart and (line1 .. "\nAt: " .. placePart) or line1
    elseif node.kind == "bank" then
        return placePart and ("At: " .. placePart) or "Deposit or withdraw items"
    elseif node.kind == "map_poi" then
        local sub = (type(node.poiSubtitle) == "string" and node.poiSubtitle ~= "") and node.poiSubtitle or nil
        if sub and placePart then
            return sub .. "\nAt: " .. placePart
        elseif placePart then
            return "At: " .. placePart
        elseif sub then
            return sub
        end
        return "Click POI again or Skip to cancel"
    elseif node.kind == "discover_fp" then
        return placePart and ("At: " .. placePart) or nil
    end
    return placePart
end

local GENERIC_TRAVEL_LABELS = {
    ["travel to waypoint"] = true,
    ["travel to destination"] = true,
    ["run to destination"] = true,
    ["fly to destination"] = true,
    ["follow route"] = true,
    ["walk to flight master"] = true,
    ["use hearthstone"] = true,
    ["cast astral recall"] = true,
}

--- Returns true only for generic travel labels that do not already name a hub/destination.
function TrackerDock:ShouldShowTravelPlace(leg)
    if not leg or type(leg.label) ~= "string" or leg.label == "" then
        return true
    end
    local lbl = leg.label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$"):lower()
    return GENERIC_TRAVEL_LABELS[lbl] == true
end

--- Strips redundant "At: <zone>" or "To: <zone>" detail lines when primaryText already names that destination.
function TrackerDock:FilterRedundantDetail(primaryText, detailText)
    if type(detailText) ~= "string" or detailText == "" then
        return nil
    end
    if type(primaryText) ~= "string" or primaryText == "" then
        return detailText
    end
    local cleanPrimary = primaryText:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower()
    local kept = {}
    for line in detailText:gmatch("([^\n]+)") do
        local drop = false
        local payload = line:match("^%s*At:%s*(.+)$") or line:match("^%s*To:%s*(.+)$")
        if payload and not payload:find(" — ", 1, true) then
            local pLow = payload:match("^%s*(.-)%s*$"):lower()
            local core = pLow:gsub("^the%s+", ""):gsub("%s+city$", "")
            local stem = core
            for _, suf in ipairs({
                "%s+forest$", "%s+vale$", "%s+mountains$", "%s+highlands$", "%s+foothills$",
                "%s+marsh$", "%s+harbor$", "%s+isle$", "%s+island$", "%s+plains$",
                "%s+valley$", "%s+steppes$", "%s+coast$", "%s+basin$", "%s+woods$",
            }) do
                stem = stem:gsub(suf, "")
            end
            if (pLow ~= "" and cleanPrimary:find(pLow, 1, true) ~= nil)
                or (#core >= 4 and cleanPrimary:find(core, 1, true) ~= nil)
                or (#stem >= 5 and cleanPrimary:find(stem, 1, true) ~= nil)
            then
                drop = true
            end
        end
        if not drop then
            kept[#kept + 1] = line
        end
    end
    return #kept > 0 and table.concat(kept, "\n") or nil
end

local function QueryItemNameCompat(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return nil end
    if _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
        local ok, n = pcall(_G.C_Item.GetItemNameByID, itemID)
        if ok and type(n) == "string" and n ~= "" then return n end
    elseif type(_G.GetItemInfo) == "function" then
        local ok, n = pcall(_G.GetItemInfo, itemID)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return nil
end

function TrackerDock:GetDungeonPrepRole(node, rec, plan)
    local activePlan = plan or CR.currentPlan
    if not activePlan or activePlan.mode ~= "dungeon_prep" or not node then
        return nil
    end
    if node.kind == "dungeon" then
        return "dungeon"
    end
    local qID = node.questID
    if type(qID) ~= "number" or qID <= 0 then
        return nil
    end
    if activePlan.postDungeonTurnin == true then
        if (activePlan.completedDungeonTurninSet and activePlan.completedDungeonTurninSet[qID])
            or (rec and rec.isDungeon)
        then
            return "dungeon"
        end
        return nil
    end
    if (activePlan.dungeonPickupOnlySet and activePlan.dungeonPickupOnlySet[qID])
        or (rec and rec.isDungeon and (not activePlan.dungeonID or rec.dungeonID == activePlan.dungeonID))
    then
        return "dungeon"
    end
    if (activePlan.outsidePrereqSet and activePlan.outsidePrereqSet[qID])
        or (activePlan.closureSet and activePlan.closureSet[qID])
    then
        return "prereq"
    end
    return "optional"
end

local function GetDungeonPrepTag(node, rec, plan, plain)
    local role = TrackerDock:GetDungeonPrepRole(node, rec, plan)
    if role == "dungeon" then
        return plain and "[Dungeon] " or "|cffcc88ff[Dungeon]|r "
    elseif role == "prereq" then
        return plain and "[Prereq] " or "|cffffaa44[Prereq]|r "
    elseif role == "optional" then
        return plain and "[Optional] " or "|cffaaaaaa[Optional]|r "
    end
    return ""
end

local function FormatTimerCompact(sec)
    local s = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
    if s >= 3600 then
        local h = math.floor(s / 3600)
        local m = math.floor((s % 3600) / 60)
        return string.format("%dh %dm", h, m)
    elseif s >= 600 then
        return string.format("%dm", math.floor(s / 60 + 0.5))
    elseif s >= 60 then
        return string.format("%dm %ds", math.floor(s / 60), s % 60)
    end
    return string.format("%ds", s)
end

local function FormatQuestTimerSuffix(node, activeInfo)
    local qapi = CR.Compat and CR.Compat.QuestAPI
    local rem = nil
    if activeInfo and qapi and type(qapi.GetRemainingQuestTime) == "function" then
        rem = qapi:GetRemainingQuestTime(activeInfo)
    elseif activeInfo and type(activeInfo.timeLeft) == "number" then
        rem = math.max(0, activeInfo.timeLeft)
    elseif node and type(node.timeLeftSeconds) == "number" then
        rem = math.max(0, node.timeLeftSeconds)
    end
    if type(rem) ~= "number" or rem <= 0 then
        return ""
    end
    local color
    if (node and node.timedUrgent) or rem <= 300 then
        color = "|cffff5555"
    elseif rem <= 900 then
        color = "|cffffaa33"
    else
        color = "|cffaaaaaa"
    end
    return " " .. color .. "[" .. FormatTimerCompact(rem) .. "]|r"
end

function TrackerDock:FormatNodeLine(node, graph, snapshot, plan)
    if not node then return "All route objectives complete" end
    if node.kind == "dungeon" then
        return "|cffffd200Dungeon:|r " .. (node.label or "Enter Dungeon")
    elseif node.kind == "vendor" then
        local vName = node.vendorName or "Vendor"
        local prefix
        if node.needsRepair and node.hasTrash then
            prefix = "|cffffd200Sell Trash & Repair:|r "
        elseif node.needsRepair or node.reason == "manual_repair" then
            prefix = "|cffffd200Repair Gear:|r "
        else
            prefix = "|cffffd200Sell Trash:|r "
        end
        local suffix = ""
        if node.urgent and node.reason == "bags_full" then
            suffix = " |cffff5555(Bags Full)|r"
        elseif node.urgent and node.reason == "low_durability" then
            suffix = " |cffff5555(Low Gear)|r"
        end
        return prefix .. vName .. suffix
    elseif node.kind == "bind_hearth" then
        return "|cff33ccffBind Hearthstone:|r " .. tostring(node.innName or "Innkeeper")
    elseif node.kind == "ley_line" then
        local prefix = (node.nodeKind == "elemental_convergence") and "|cffc084ffConvergence:|r " or "|cffc084ffLey Line:|r "
        return prefix .. tostring(node.title or node.label or "Ley Line")
    elseif node.kind == "dead_release" then
        return "|cffff5555You Died:|r Release Spirit"
    elseif node.kind == "corpse_run" then
        if node.reason == "at_corpse" then
            return "|cff88ccffResurrect:|r Click Accept at Corpse"
        end
        return "|cff88ccffRetrieve Corpse:|r Run to Body"
    elseif node.kind == "spirit_healer" then
        return "|cffffd200Resurrect:|r Talk to Spirit Healer"
    elseif node.kind == "prof_trainer" then
        return string.format("|cff66ee99Train %s:|r %s (%d -> %d)",
            tostring(node.profName or "Profession"), tostring(node.trainerName or "Trainer"), node.rank or 0, node.nextCap or 150)
    elseif node.kind == "class_trainer" then
        return string.format("|cff66ccffTrain Class Skills (Lv %d):|r %s (%s)",
            node.dueLevel or 0, tostring(node.trainerName or "Class Trainer"), tostring(node.zoneName or "City"))
    elseif node.kind == "prof_recipe" then
        return "|cff66ee99Buy Recipe:|r " .. tostring(node.recipeName or "Pattern")
    elseif node.kind == "auction" then
        local vr = CR.Automation and CR.Automation.VendorRouting
        if node.isQuestBuy == true then
            local cnt = node.itemCount or 0
            local costPart = ((node.pricedCount or 0) > 0 and (node.totalCostCopper or 0) > 0 and vr and vr.FormatCopper)
                and (", ~" .. vr:FormatCopper(node.totalCostCopper))
                or ""
            return string.format("|cff66ddffBuy at AH:|r %s (%d quest item%s%s)",
                tostring(node.auctioneerName or "Auctioneer"), cnt, cnt == 1 and "" or "s", costPart)
        end
        local gainStr = (vr and vr.FormatCopper and vr:FormatCopper(node.totalGainCopper)) or "profit"
        return string.format("|cffffd200Auction House:|r %s (%d items, +%s)",
            tostring(node.auctioneerName or "Auctioneer"), node.itemCount or 0, gainStr)
    elseif node.kind == "bank" then
        return "|cff70d8ffBank:|r " .. tostring(node.bankerName or "Banker")
    elseif node.kind == "map_poi" then
        local cat = node.poiCategory or "map_poi"
        local pName = tostring(node.poiName or "Map POI")
        local prefixes = {
            mailbox = "|cffffd200Mailbox:|r ",
            bank = "|cff70d8ffBank:|r ",
            auction = "|cffffd200Auction House:|r ",
            innkeeper = "|cff33ccffInnkeeper:|r ",
            vendor = "|cffffd200Vendor:|r ",
            taxi = "|cff40ccffFlight Master:|r ",
            boat = "|cff1ae0eaBoat:|r ",
            zeppelin = "|cffffad33Zeppelin:|r ",
            tram = "|cff59dbf2Tram:|r ",
            portal = "|cffc77affPortal:|r ",
            dungeon = "|cff73d1ffDungeon:|r ",
            class_trainer = "|cff66ccffClass Trainer:|r ",
            prof_trainer = "|cff66ee99Trainer:|r ",
            spirit_healer = "|cffffd200Spirit Healer:|r ",
            quest_pickup = "|cffffd200Pick up:|r ",
            map_poi = "|cffffd200POI:|r ",
        }
        local plain = {
            mailbox = "mailbox", bank = "bank", auction = "auction house",
            innkeeper = "innkeeper", vendor = "vendor", taxi = "flight master",
            boat = "boat", zeppelin = "zeppelin", tram = "tram",
            portal = "portal", dungeon = "dungeon", class_trainer = "class trainer",
            prof_trainer = "trainer", spirit_healer = "spirit healer", quest_pickup = "quest pickup", map_poi = "map poi",
        }
        local pfx = prefixes[cat] or prefixes.map_poi
        if pName:lower() == (plain[cat] or "") then
            return (pfx:gsub(":|r $", "|r"))
        end
        return pfx .. pName
    elseif node.kind == "discover_fp" then
        return "|cffffd200Discover Flight Point:|r " .. tostring(node.fpName or (node.flightNode and node.flightNode.name) or "Flight Master")
    end
    local rec = graph and graph.quests and node.questID and graph.quests[node.questID]
    local qName = (rec and rec.name) or ("Quest " .. tostring(node.questID or ""))
    local activePlan = plan or CR.currentPlan
    local dTag = GetDungeonPrepTag(node, rec, activePlan, false)
    local tagged = false
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    if rec and cqp and cqp:IsEnabled() then
        local cMeta = cqp:ClassifyQuest(rec, node.questID)
        if cMeta and (cMeta.tier == "critical" or cMeta.tier == "recommended") then
            qName = "|cff66ccff[Class]|r " .. qName
            tagged = true
        end
    end
    local pp = not tagged and CR.Solver and CR.Solver.ProfessionPlanner
    if rec and pp and pp:IsEnabled() then
        local pMeta = pp:ClassifyQuest(rec, node.questID)
        if pMeta and (pMeta.tier == "starter" or pMeta.tier == "major" or pMeta.tier == "recommended") then
            qName = "|cff66ee99[Prof]|r " .. qName
        end
    end
    if dTag ~= "" then
        qName = dTag .. qName
    end
    if node.kind == "pickup" then
        return "|cffffd200Pick up:|r " .. qName
    elseif node.kind == "turnin" then
        snapshot = snapshot or CR.lastSnapshot
        local active = snapshot and snapshot.activeQuests and node.questID and snapshot.activeQuests[node.questID]
        local tSuffix = FormatQuestTimerSuffix(node, active)
        if node.isInteriorFinisher or (rec and rec.hasInteriorFinisher) then
            return "|cffffd200Dungeon:|r " .. qName .. tSuffix
        end
        if rec and rec.isDirectTurnin then
            if not active then
                return "|cffffd200Deliver:|r " .. qName
            end
        end
        return "|cffffd200Turn in:|r " .. qName .. tSuffix
    elseif node.kind == "objective" then
        snapshot = snapshot or CR.lastSnapshot
        local active = snapshot and snapshot.activeQuests and node.questID and snapshot.activeQuests[node.questID]
        local tSuffix = FormatQuestTimerSuffix(node, active)
        local lcObj = CR.Graph and CR.Graph.LiveCollapse
        if active and lcObj and lcObj.IsFinisherSkillMet then
            local skillOk, reqSkill = lcObj:IsFinisherSkillMet(rec, snapshot, active)
            if not skillOk and reqSkill and reqSkill.skillID then
                local haveSkill = (lcObj.GetPlayerSkillRank and lcObj:GetPlayerSkillRank(reqSkill, snapshot)) or 0
                local pLabel = reqSkill.skillName or tostring(reqSkill.skillID)
                local reqRank = reqSkill.rank or 20
                if haveSkill <= 0 then
                    return string.format("|cff66ee99Train %s (0/%d):|r %s%s", pLabel, reqRank, qName, tSuffix)
                end
                return string.format("|cff66ee99Raise %s (%d/%d):|r %s%s", pLabel, haveSkill, reqRank, qName, tSuffix)
            end
        end
        if rec and rec.isDirectTurnin and not active and node.itemID then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local have = lc and lc.GetBagItemCount and lc:GetBagItemCount(node.itemID, snapshot) or 0
            local need = lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(node, rec) or 1
            local itemName = QueryItemNameCompat(node.itemID)
            if itemName then
                return string.format("|cffffd200Collect:|r %s%s (%d/%d)", dTag, itemName, have, need)
            end
            return string.format("|cffffd200Collect for %s:|r (%d/%d)", qName, have, need)
        end
        return "|cffffd200Objective:|r " .. qName .. tSuffix
    end
    return qName
end

local function CreateTrackerHeader(parent, name, titleText, showOptions)
    local ok, header = pcall(_G.CreateFrame, "Frame", name, parent, "ObjectiveTrackerContainerHeaderTemplate")
    local usedTemplate = ok and header ~= nil
    if not usedTemplate then
        header = _G.CreateFrame("Frame", name, parent)
        header:SetHeight(25)
        local bgLine = header:CreateTexture(nil, "ARTWORK")
        bgLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 1)
        bgLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 1)
        bgLine:SetHeight(1)
        bgLine:SetColorTexture(0.78, 0.62, 0.24, 0.7)

        local text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:SetPoint("LEFT", header, "LEFT", 8, 0)
        text:SetTextColor(1, 0.82, 0)
        header.Text = text

        local minBtn = _G.CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
        minBtn:SetSize(18, 16)
        minBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
        minBtn:SetText("-")
        header.MinimizeButton = minBtn
    end

    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    header:SetHeight(25)

    if header.Text then
        header.Text:SetText(titleText)
        header.Text:SetJustifyH("LEFT")
        if showOptions and header.MinimizeButton then
            header.Text:ClearAllPoints()
            header.Text:SetPoint("LEFT", header, "LEFT", 10, 0)
            header.Text:SetPoint("RIGHT", header.MinimizeButton, "LEFT", -28, 0)
        end
    end

    if showOptions and header.MinimizeButton then
        local gear = _G.CreateFrame("Button", name .. "SettingsButton", header)
        gear:SetSize(22, 22)
        gear:SetPoint("RIGHT", header.MinimizeButton, "LEFT", -3, 0)
        gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
        local norm = gear:GetNormalTexture()
        if norm then
            norm:ClearAllPoints()
            norm:SetPoint("CENTER", gear, "CENTER", 0, 0)
            norm:SetSize(16, 16)
        end
        gear:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        gear:SetScript("OnClick", function()
            if CR.UI.ModePanel and CR.UI.ModePanel.Toggle then
                CR.UI.ModePanel:Toggle()
            end
        end)
        gear:SetScript("OnEnter", function(btn)
            if _G.GameTooltip then
                _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
                _G.GameTooltip:SetText("ChronoRoute Modes & Dungeon Prep")
                _G.GameTooltip:Show()
            end
        end)
        gear:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.SettingsButton = gear

        local nextBtn = _G.CreateFrame("Button", name .. "NextButton", header)
        nextBtn:SetSize(18, 18)
        nextBtn:SetPoint("RIGHT", gear, "LEFT", -2, 0)
        nextBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
        nextBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
        nextBtn:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Disabled")
        nextBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        nextBtn:SetScript("OnClick", function()
            if CR.SkipCurrentStep then
                CR:SkipCurrentStep()
            end
        end)
        nextBtn:SetScript("OnEnter", function(btn)
            if not _G.GameTooltip then return end
            _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Next Step (Skip Current)")
            local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
            if first and TrackerDock.FormatNodeLine then
                local line = TrackerDock:FormatNodeLine(first, CR.currentPlan.graph, CR.lastSnapshot)
                _G.GameTooltip:AddLine("Current: " .. line, 1, 0.92, 0.72, true)
                _G.GameTooltip:AddLine("Left-click to skip this step (use Back to restore).", 0.8, 0.8, 0.8, true)
            else
                _G.GameTooltip:AddLine("No active step to skip.", 0.7, 0.7, 0.7, true)
            end
            _G.GameTooltip:Show()
        end)
        nextBtn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.NextButton = nextBtn

        local prevBtn = _G.CreateFrame("Button", name .. "PrevButton", header)
        prevBtn:SetSize(18, 18)
        prevBtn:SetPoint("RIGHT", nextBtn, "LEFT", -1, 0)
        if prevBtn.RegisterForClicks then
            prevBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        end
        prevBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
        prevBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
        prevBtn:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
        prevBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        prevBtn:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                if CR.ClearSkippedSteps then CR:ClearSkippedSteps() end
            elseif _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
                if CR.UnskipLastStep then CR:UnskipLastStep() end
            elseif CR.UI and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleSkippedPopup then
                CR.UI.InfoPopups:ToggleSkippedPopup()
            else
                if CR.UnskipLastStep then CR:UnskipLastStep() end
            end
        end)
        prevBtn:SetScript("OnEnter", function(btn)
            if not _G.GameTooltip then return end
            _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Previous Step (Restore Skipped)")
            local skipped = CR.Config and CR.Config.GetSkippedSteps and CR.Config:GetSkippedSteps() or {}
            if #skipped > 0 then
                local last = skipped[#skipped]
                local lbl = (last and last.label) or (last and last.nodeId) or "step"
                _G.GameTooltip:AddLine("Left-click: View & unskip skipped list", 0.4, 0.95, 0.5, true)
                _G.GameTooltip:AddLine("Shift+Left-click: Restore " .. lbl, 0.85, 0.9, 1.0, true)
                _G.GameTooltip:AddLine(string.format("Right-click: Restore all (%d skipped)", #skipped), 0.8, 0.8, 0.8, true)
            else
                _G.GameTooltip:AddLine("No skipped steps.", 0.7, 0.7, 0.7, true)
            end
            _G.GameTooltip:Show()
        end)
        prevBtn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.PrevButton = prevBtn

        local routesBtn = _G.CreateFrame("Button", name .. "RoutesButton", header, "UIPanelButtonTemplate")
        routesBtn:SetSize(42, 16)
        routesBtn:SetPoint("RIGHT", prevBtn, "LEFT", -3, 0)
        routesBtn:SetText("Routes")
        routesBtn:SetScript("OnClick", function()
            if CR.UI.RoutePickerPanel and CR.UI.RoutePickerPanel.Toggle then
                CR.UI.RoutePickerPanel:Toggle()
            end
        end)
        routesBtn:SetScript("OnEnter", function(btn)
            if not _G.GameTooltip then return end
            _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText("Choose Starting Route")
            local isMax = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(CR.lastSnapshot) == true) or false
            _G.GameTooltip:AddLine(
                isMax and "Compare quest zones by Gold/hr, quests, and travel time (/cr routes)."
                    or "Compare quest zones by XP/hr, Gold/hr, and travel time (/cr routes).",
                1, 0.92, 0.72, true
            )
            _G.GameTooltip:Show()
        end)
        routesBtn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.RoutesButton = routesBtn

        local autoToggleBtn = _G.CreateFrame("Button", name .. "AutoToggleButton", header, "UIPanelButtonTemplate")
        autoToggleBtn:SetSize(28, 16)
        autoToggleBtn:SetPoint("RIGHT", routesBtn, "LEFT", -3, 0)
        autoToggleBtn:SetText("|cff55ee66On|r")
        autoToggleBtn:SetScript("OnClick", function()
            if CR.ToggleAutoEnabled then
                CR:ToggleAutoEnabled()
            end
        end)
        autoToggleBtn:SetScript("OnEnter", function(btn)
            if not _G.GameTooltip then return end
            local isOn = not (CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled())
            _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            _G.GameTooltip:SetText(isOn and "Full Auto: ON" or "Full Auto: OFF")
            _G.GameTooltip:AddLine(
                isOn and "Click to turn off Full Auto. Clicking a quest or map pin will still smart-route to it (/cr off)."
                    or "Click to turn on Full Auto optimization (/cr on). While Off, click any quest or map pin to route.",
                1, 0.92, 0.72, true
            )
            _G.GameTooltip:Show()
        end)
        autoToggleBtn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        header.AutoToggleButton = autoToggleBtn

        if header.Text then
            header.Text:ClearAllPoints()
            header.Text:SetPoint("LEFT", header, "LEFT", 10, 0)
            header.Text:SetPoint("RIGHT", autoToggleBtn, "LEFT", -4, 0)
        end
    end

    return header, usedTemplate
end

function TrackerDock:EnsureFrame()
    if self.frame or not _G.CreateFrame or not _G.UIParent then return self.frame end

    local f = _G.CreateFrame("Frame", "ChronoRouteTrackerDock", _G.UIParent)
    f:SetSize(240, 92)
    f:SetClampedToScreen(true)

    local header = CreateTrackerHeader(f, "ChronoRouteTrackerHeader", "ChronoRoute", true)
    f.header = header
    if header.MinimizeButton then
        header.MinimizeButton:SetScript("OnClick", function()
            local cur = CR.Config:Get("trackerDockCollapsed")
            CR.Config:Set("trackerDockCollapsed", not cur)
            TrackerDock:Refresh()
        end)
        f.collapseBtn = header.MinimizeButton
    end
    f.prevBtn = header.PrevButton
    f.nextBtn = header.NextButton
    f.routesBtn = header.RoutesButton
    f.autoToggleBtn = header.AutoToggleButton
    if self.UpdateAutoToggleButton then self:UpdateAutoToggleButton() end

    -- Borderless translucent backdrop matching Blizzard's ObjectiveTracker block style
    local body = _G.CreateFrame("Frame", "ChronoRouteTrackerBody", f, "BackdropTemplate")
    body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    body:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    body:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    body:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    body:SetBackdropColor(0, 0, 0, 0.42)
    f.body = body

    local divider = body:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 4, 0)
    divider:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 0)
    divider:SetHeight(1)
    divider:SetColorTexture(0.55, 0.44, 0.20, 0.45)

    local modeTag = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    modeTag:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -6)
    modeTag:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -6)
    modeTag:SetJustifyH("LEFT")
    modeTag:SetWordWrap(false)
    modeTag:SetTextColor(0.95, 0.82, 0.35)
    f.modeText = modeTag

    local returnBtn = _G.CreateFrame("Button", "ChronoRouteReturnAutoBtn", body, "UIPanelButtonTemplate")
    returnBtn:SetSize(48, 18)
    returnBtn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -6, -3)
    if returnBtn.SetFrameLevel then returnBtn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    returnBtn:SetText("Auto")
    returnBtn:SetScript("OnClick", function()
        if CR.ReturnToAutoMode then
            CR:ReturnToAutoMode()
        end
    end)
    returnBtn:Hide()
    f.returnBtn = returnBtn

    local skippedBtn = _G.CreateFrame("Button", "ChronoRouteSkippedBtn", body)
    if skippedBtn then
        if skippedBtn.SetSize then skippedBtn:SetSize(72, 16) end
        if skippedBtn.SetPoint then skippedBtn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -4) end
        if skippedBtn.EnableMouse then skippedBtn:EnableMouse(true) end
        if skippedBtn.RegisterForClicks then skippedBtn:RegisterForClicks("LeftButtonUp") end
        if skippedBtn.SetFrameLevel then skippedBtn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
        local sLbl = skippedBtn.CreateFontString and skippedBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") or nil
        if sLbl then
            if sLbl.SetAllPoints then sLbl:SetAllPoints(skippedBtn) end
            if sLbl.SetJustifyH then sLbl:SetJustifyH("RIGHT") end
            if sLbl.SetWordWrap then sLbl:SetWordWrap(false) end
            skippedBtn.label = sLbl
        end
        if skippedBtn.SetScript then
            skippedBtn:SetScript("OnClick", function()
                if CR.UI and CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleSkippedPopup then
                    CR.UI.InfoPopups:ToggleSkippedPopup()
                end
            end)
            skippedBtn:SetScript("OnEnter", function(btn)
                local cnt = (CR.Config and CR.Config.GetSkippedSteps and #CR.Config:GetSkippedSteps()) or 0
                if btn.label and btn.label.SetText and cnt > 0 then
                    btn.label:SetText(string.format("|cffffd200(%d skipped)|r", cnt))
                end
                if _G.GameTooltip then
                    _G.GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
                    _G.GameTooltip:SetText(string.format("Skipped Quests & Steps (%d)", cnt), 1.0, 0.85, 0.25)
                    _G.GameTooltip:AddLine("Click to view list and unskip individual items or all.", 1, 1, 1, true)
                    _G.GameTooltip:Show()
                end
            end)
            skippedBtn:SetScript("OnLeave", function(btn)
                local cnt = (CR.Config and CR.Config.GetSkippedSteps and #CR.Config:GetSkippedSteps()) or 0
                if btn.label and btn.label.SetText and cnt > 0 then
                    btn.label:SetText(string.format("|cffcccccc(%d skipped)|r", cnt))
                end
                if _G.GameTooltip then _G.GameTooltip:Hide() end
            end)
        end
        if skippedBtn.Hide then skippedBtn:Hide() end
        f.skippedBtn = skippedBtn
    end

    local bodyClickBtn = _G.CreateFrame("Button", "ChronoRouteTrackerBodyClickBtn", body)
    bodyClickBtn:SetPoint("TOPLEFT", body, "TOPLEFT", 2, -2)
    bodyClickBtn:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -2, 2)
    if bodyClickBtn.EnableMouse then bodyClickBtn:EnableMouse(true) end
    if bodyClickBtn.RegisterForClicks then bodyClickBtn:RegisterForClicks("LeftButtonUp") end
    if bodyClickBtn.SetFrameLevel then bodyClickBtn:SetFrameLevel((body:GetFrameLevel() or 1) + 1) end
    if bodyClickBtn.SetHighlightTexture then
        local hl = bodyClickBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        if hl and hl.SetAlpha then hl:SetAlpha(0.22) end
    end
    bodyClickBtn:SetScript("OnClick", function()
        if TrackerDock._emptyDungeonState then
            if CR.UI and CR.UI.RoutePickerPanel and CR.UI.RoutePickerPanel.ShowDungeons then
                CR.UI.RoutePickerPanel:ShowDungeons()
            elseif CR.UI and CR.UI.ModePanel and CR.UI.ModePanel.Toggle then
                CR.UI.ModePanel:Toggle()
            end
            return
        end
        if CR.UI.InfoPopups and CR.UI.InfoPopups.ToggleRouteOverview then
            CR.UI.InfoPopups:ToggleRouteOverview()
        end
    end)
    bodyClickBtn:SetScript("OnEnter", function(selfBtn)
        if _G.GameTooltip then
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            if TrackerDock._emptyDungeonState then
                _G.GameTooltip:SetText("Select a New Dungeon", 1.0, 0.85, 0.25)
                local isMax = (CR.Config and CR.Config.IsMaxLevel and CR.Config:IsMaxLevel(CR.lastSnapshot) == true) or false
                _G.GameTooltip:AddLine(
                    isMax and "Click to open the Dungeons picker and choose your next dungeon, or click 'Auto' to resume Gold/hr routing."
                        or "Click to open the Dungeons picker and choose your next dungeon, or click 'Auto' to resume leveling.",
                    1, 1, 1, true
                )
            else
                _G.GameTooltip:SetText("ChronoRoute — Route Details", 1.0, 0.85, 0.25)
                _G.GameTooltip:AddLine("Click to open the step-by-step route dropdown with expected leg times and 2nd-best route comparison.", 1, 1, 1, true)
            end
            _G.GameTooltip:Show()
        end
    end)
    bodyClickBtn:SetScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    f.bodyClickBtn = bodyClickBtn

    local stepText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    stepText:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -24)
    stepText:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -24)
    stepText:SetJustifyH("LEFT")
    stepText:SetWordWrap(true)
    f.stepText = stepText

    local dirText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dirText:SetPoint("TOPLEFT", stepText, "BOTTOMLEFT", 0, -2)
    dirText:SetPoint("TOPRIGHT", stepText, "BOTTOMRIGHT", 0, -2)
    dirText:SetJustifyH("LEFT")
    dirText:SetWordWrap(true)
    dirText:SetTextColor(0.55, 0.85, 1.0)
    f.dirText = dirText

    local tipText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    tipText:SetPoint("TOPLEFT", dirText, "BOTTOMLEFT", 0, -2)
    tipText:SetPoint("TOPRIGHT", dirText, "BOTTOMRIGHT", 0, -2)
    tipText:SetJustifyH("LEFT")
    tipText:SetWordWrap(true)
    tipText:SetTextColor(0.95, 0.85, 0.55)
    f.tipText = tipText

    local subText = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subText:SetPoint("TOPLEFT", tipText, "BOTTOMLEFT", 0, -5)
    subText:SetPoint("TOPRIGHT", tipText, "BOTTOMRIGHT", 0, -5)
    subText:SetJustifyH("LEFT")
    subText:SetWordWrap(true)
    subText:SetTextColor(0.80, 0.80, 0.80)
    f.subText = subText

    local warnText = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    warnText:SetPoint("TOPLEFT", subText, "BOTTOMLEFT", 0, -4)
    warnText:SetPoint("TOPRIGHT", subText, "BOTTOMRIGHT", 0, -4)
    warnText:SetJustifyH("LEFT")
    warnText:SetWordWrap(true)
    warnText:SetTextColor(1, 0.45, 0.35)
    f.warnText = warnText

    local calcFrame = _G.CreateFrame("Frame", "ChronoRouteCalcIndicator", body)
    if calcFrame then
        if calcFrame.SetSize then calcFrame:SetSize(62, 18) end
        if calcFrame.SetPoint then calcFrame:SetPoint("TOPRIGHT", body, "TOPRIGHT", -6, -4) end
        if calcFrame.EnableMouse then calcFrame:EnableMouse(false) end

        local ringFrame = _G.CreateFrame("Frame", nil, calcFrame)
        if ringFrame then
            if ringFrame.SetSize then ringFrame:SetSize(15, 15) end
            if ringFrame.SetPoint then ringFrame:SetPoint("RIGHT", calcFrame, "RIGHT", 0, 0) end

            local track = ringFrame.CreateTexture and ringFrame:CreateTexture(nil, "BACKGROUND") or nil
            if track then
                if track.SetAllPoints then track:SetAllPoints(ringFrame) end
                if track.SetTexture then track:SetTexture(self.SPINNER_TRACK_PATH) end
                if track.SetVertexColor then track:SetVertexColor(1.0, 0.82, 0.18, 0.22) end
                ringFrame.track = track
            end

            local spinner = ringFrame.CreateTexture and ringFrame:CreateTexture(nil, "OVERLAY") or nil
            if spinner then
                if spinner.SetAllPoints then spinner:SetAllPoints(ringFrame) end
                if spinner.SetTexture then spinner:SetTexture(self.SPINNER_ARC_PATH) end
                if spinner.SetVertexColor then spinner:SetVertexColor(1.0, 0.82, 0.18, 1.0) end
                ringFrame.spinner = spinner
            end
        end

        local calcLabel = calcFrame.CreateFontString and calcFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") or nil
        if calcLabel then
            if calcLabel.SetPoint and ringFrame then calcLabel:SetPoint("RIGHT", ringFrame, "LEFT", -4, 0) end
            if calcLabel.SetJustifyH then calcLabel:SetJustifyH("RIGHT") end
            if calcLabel.SetWordWrap then calcLabel:SetWordWrap(false) end
            if calcLabel.SetTextColor then calcLabel:SetTextColor(1.0, 0.86, 0.30) end
            if calcLabel.SetText then calcLabel:SetText("") end
        end

        calcFrame.ring = ringFrame
        calcFrame.track = ringFrame and ringFrame.track or nil
        calcFrame.spinner = ringFrame and ringFrame.spinner or nil
        calcFrame.label = calcLabel
        if calcFrame.Show then calcFrame:Show() end
        if calcFrame.SetAlpha then calcFrame:SetAlpha(0) end
        calcFrame._crAlpha = 0
        f.calcFrame = calcFrame
    end

    self.frame = f
    self:InstallTrackerHooks()
    return f
end

function TrackerDock:ReleaseHost(skipAnchorRestore)
    local st = self._hostState
    if not st then return end
    self._hostState = nil
    local host = st.frame
    if not host then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingRelease = true
        return
    end

    self._isRepositioningHost = true
    if st.editModeHeight ~= nil then
        host.editModeHeight = st.editModeHeight
    end
    if st.clamped ~= nil and host.SetClampedToScreen then
        host:SetClampedToScreen(st.clamped)
    end
    if st.rootHeight and host.SetHeight then
        host:SetHeight(st.rootHeight)
    end
    if not skipAnchorRestore then
        if st.managed and st.manager and host.SetParent then
            if st.parent then host:SetParent(st.parent) end
            if st.localScale and host.SetScale then host:SetScale(st.localScale) end
            host.ignoreFramePositionManager = st.ignoreManager
            if type(st.manager.AddManagedFrame) == "function" then
                pcall(st.manager.AddManagedFrame, st.manager, host)
            end
        elseif st.originalPoints then
            RestorePoints(host, st.originalPoints)
        end
    elseif st.managed then
        host.ignoreFramePositionManager = st.ignoreManager
    end
    if host.UpdateHeight then
        pcall(host.UpdateHeight, host)
    end
    self._isRepositioningHost = false
end

local HostMovedExternally

function TrackerDock:InstallTrackerHooks()
    if self._hooksInstalled or not _G.hooksecurefunc then return end
    local tracker = _G.ObjectiveTrackerFrame
    if tracker then
        if type(tracker.UpdateHeight) == "function" then
            _G.hooksecurefunc(tracker, "UpdateHeight", function(target)
                if self._isRepositioningHost or IsEditModeActive() or (_G.InCombatLockdown and _G.InCombatLockdown()) then
                    return
                end
                local st = self._hostState
                if st and st.frame == target and st.targetHeight and target.SetHeight then
                    if math.abs((target:GetHeight() or 0) - st.targetHeight) > 0.5 then
                        self._isRepositioningHost = true
                        if st.editModeHeight ~= nil then target.editModeHeight = st.targetHeight end
                        target:SetHeight(st.targetHeight)
                        self._isRepositioningHost = false
                    end
                end
            end)
        end
        if type(tracker.Update) == "function" then
            _G.hooksecurefunc(tracker, "Update", function()
                if not self._isRepositioningHost and not IsEditModeActive() then
                    local st = self._hostState
                    if not st or HostMovedExternally(tracker, st)
                        or (st.targetHeight and math.abs((tracker:GetHeight() or 0) - st.targetHeight) > 1)
                    then
                        TrackerDock:ScheduleRelayout(0.1)
                    end
                end
            end)
        end
    end

    local em = _G.EditModeManagerFrame
    if em and not self._editModeHooked then
        if type(em.EnterEditMode) == "function" then
            _G.hooksecurefunc(em, "EnterEditMode", function()
                TrackerDock:ReleaseHost(false)
            end)
        end
        if type(em.ExitEditMode) == "function" then
            _G.hooksecurefunc(em, "ExitEditMode", function()
                TrackerDock:ReleaseHost(false)
                if _G.C_Timer and _G.C_Timer.After then
                    _G.C_Timer.After(0.15, function() TrackerDock:Relayout() end)
                else
                    TrackerDock:Relayout()
                end
            end)
        end
        if type(em.UpdateLayoutInfo) == "function" then
            _G.hooksecurefunc(em, "UpdateLayoutInfo", function()
                if not IsEditModeActive() then
                    TrackerDock:ReleaseHost(false)
                    if _G.C_Timer and _G.C_Timer.After then
                        _G.C_Timer.After(0.15, function() TrackerDock:Relayout() end)
                    else
                        TrackerDock:Relayout()
                    end
                end
            end)
        end
        self._editModeHooked = true
    end

    if tracker then
        self._hooksInstalled = true
    end
end

HostMovedExternally = function(host, st)
    if not host or not st or not st.appliedX or not st.appliedY then return false end
    local pts = ReadPoints(host)
    if not pts or #pts ~= 1 then return true end
    local p = pts[1]
    if p.p ~= "TOP" or p.rel ~= _G.UIParent or p.rp ~= "TOPLEFT" then return true end
    return math.abs((p.x or 0) - st.appliedX) > 1 or math.abs((p.y or 0) - st.appliedY) > 1
end

function TrackerDock:ScheduleRelayout(delay)
    if self._relayoutPending then return end
    if _G.C_Timer and type(_G.C_Timer.After) == "function" then
        self._relayoutPending = true
        _G.C_Timer.After(delay or 0.15, function()
            self._relayoutPending = nil
            self:Relayout()
        end)
    else
        self:Relayout()
    end
end

local function IsBarShown(bar)
    return bar and bar.frame and bar.frame.IsShown and bar.frame:IsShown() == true
end

local function LayoutAlertBars(anchorFrame, width, anchorXPFirst)
    local pb = CR.UI.POIAlertBar
    local poiH = (pb and pb.Refresh and pb:Refresh(anchorFrame, CR.lastSnapshot, width)) or 0
    local xpAnchor = (poiH > 0 and IsBarShown(pb)) and pb.frame or anchorFrame
    local xp = CR.UI.XPBuffBar
    local xpH = 0
    if xp then
        if xp.AnchorBelow then
            xp:AnchorBelow(xpAnchor, width)
        end
        if xp.RefreshIfChanged then
            xp:RefreshIfChanged(xpAnchor, width)
            xpH = (xp.GetActiveHeight and xp:GetActiveHeight()) or 0
        elseif xp.Refresh then
            xpH = xp:Refresh(xpAnchor, nil, nil, width) or 0
        end
    end
    local xpVisible = (xpH > 0 and IsBarShown(xp)) == true
    local xpFrameH = (xpVisible and xp.frame and xp.frame.GetHeight and xp.frame:GetHeight()) or 0
    local dungeonYOffset = (xpVisible and xpFrameH > 0) and -(xpFrameH + 6) or -3
    local db = CR.UI.DungeonRecommendBar
    local dungeonH = (db and db.Refresh and db:Refresh(xpAnchor, CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph, width, dungeonYOffset)) or 0
    local dungeonShown = (dungeonH > 0 and IsBarShown(db)) == true
    local profAnchor = dungeonShown and db.frame or xpAnchor
    local profYOffset = dungeonShown and -3 or dungeonYOffset
    local prb = CR.UI.ProfessionRecommendBar
    local profH = (prb and prb.Refresh and prb:Refresh(profAnchor, CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph, width, profYOffset)) or 0
    local profShown = (profH > 0 and IsBarShown(prb)) == true
    local classAnchor = profShown and prb.frame or profAnchor
    local classYOffset = profShown and -3 or profYOffset
    local cqb = CR.UI.ClassQuestBar
    local classH = (cqb and cqb.Refresh and cqb:Refresh(classAnchor, CR.lastSnapshot, CR.currentPlan and CR.currentPlan.graph, width, classYOffset)) or 0
    local classShown = (classH > 0 and IsBarShown(cqb)) == true
    local vendorAnchor = classShown and cqb.frame or classAnchor
    local vendorYOffset = classShown and -3 or classYOffset
    local vb = CR.UI.VendorAlertBar
    local vendorH = (vb and vb.Refresh and vb:Refresh(vendorAnchor, CR.lastSnapshot, CR.currentPlan, width, vendorYOffset)) or 0
    local vendorShown = (vendorH > 0 and IsBarShown(vb)) == true
    local trainerAnchor = vendorShown and vb.frame or vendorAnchor
    local trainerYOffset = vendorShown and -3 or vendorYOffset
    local tb = CR.UI.ClassTrainerAlertBar
    local trainerH = (tb and tb.Refresh and tb:Refresh(trainerAnchor, CR.lastSnapshot, CR.currentPlan, width, trainerYOffset)) or 0
    return poiH + xpH + dungeonH + profH + classH + vendorH + trainerH
end

function TrackerDock:Relayout()
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("TrackerDock:Relayout")
    local f = self:EnsureFrame()
    if not f then
        if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "no_frame") end
        return
    end

    if _G.InCombatLockdown and _G.InCombatLockdown() then
        self._pendingRelayout = true
        if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "combat") end
        return
    end
    self._pendingRelayout = nil
    if self._pendingCombatHeight ~= nil then
        local pendingH = self._pendingCombatHeight
        self._pendingCombatHeight = nil
        if f.SetHeight then f:SetHeight(pendingH) end
        if f.Show then f:Show() end
        self._lastDockHeight = pendingH
    end
    if IsEditModeActive() then
        self:ReleaseHost(false)
        if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "edit_mode") end
        return
    end

    local host = DetectHostTracker()
    local uiParent = _G.UIParent
    local screenH = uiParent and uiParent.GetHeight and uiParent:GetHeight()
    local screenW = uiParent and uiParent.GetWidth and uiParent:GetWidth()

    if host and type(screenH) == "number" and screenH > 0 then
        local st = self._hostState
        if st and st.frame ~= host then
            self:ReleaseHost(false)
            st = nil
        end

        local hx, hTop, hScale = GetScreenGeometry(host)
        if not hx or not hTop or not hScale then
            -- Host hasn't completed layout pass yet; wait briefly instead of placing at top-left
            if not self._retryPending and _G.C_Timer and _G.C_Timer.After then
                self._retryPending = true
                _G.C_Timer.After(0.15, function()
                    self._retryPending = nil
                    self:Relayout()
                end)
            end
            if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "no_geom") end
            return
        end

        if st then
            local displayChanged = (st.screenHeight and math.abs(st.screenHeight - screenH) > 0.5)
                or (st.scale and math.abs(st.scale - hScale) > 0.001)
            local moved = HostMovedExternally(host, st)
            if displayChanged or moved then
                self:ReleaseHost(moved and not displayChanged)
                st = nil
                hx, hTop, hScale = GetScreenGeometry(host)
                if not hx or not hTop or not hScale then
                    if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "released_no_geom") end
                    return
                end
            end
        end

        if not st then
            local origPts = ReadPoints(host)
            local rootH = (host.GetHeight and host:GetHeight()) or 450
            if rootH < self.MIN_TRACKER_HEIGHT then
                rootH = math.max(rootH, 450)
            end
            st = {
                frame = host,
                originalPoints = origPts,
                baseX = hx,
                baseTop = hTop,
                rootHeight = rootH,
                editModeHeight = host.editModeHeight,
                screenHeight = screenH,
                screenWidth = screenW,
                scale = hScale,
                clamped = host.IsClampedToScreen and host:IsClampedToScreen() or false,
            }
            local manager = host.GetManagedFrameContainer and host:GetManagedFrameContainer()
            if manager and host.IsInDefaultPosition and host:IsInDefaultPosition() and not host.ignoreFramePositionManager then
                st.managed = true
                st.manager = manager
                st.parent = host.GetParent and host:GetParent()
                st.localScale = host.GetScale and host:GetScale()
                st.ignoreManager = host.ignoreFramePositionManager
                host.ignoreFramePositionManager = true
                if type(manager.RemoveManagedFrame) == "function" then
                    pcall(manager.RemoveManagedFrame, manager, host)
                end
                if host.SetParent then host:SetParent(uiParent) end
                if host.SetScale then host:SetScale(hScale) end
            end
            self._hostState = st
        end

        local visualWidth, visualXOffset = GetVisualBounds(host)
        local dockScale = (f.GetEffectiveScale and uiParent.GetEffectiveScale and (f:GetEffectiveScale() / uiParent:GetEffectiveScale())) or 1
        if dockScale <= 0 then dockScale = 1 end

        local dockX = (st.baseX + visualXOffset) / dockScale
        local dockY = (st.baseTop - screenH) / dockScale
        local dockMoved = not (st.lastDockW and math.abs(st.lastDockW - visualWidth) <= 0.5
            and st.lastDockX and math.abs(st.lastDockX - dockX) <= 0.5
            and st.lastDockY and math.abs(st.lastDockY - dockY) <= 0.5)
        if dockMoved then
            f:SetWidth(visualWidth)
            if f.header and f.header.SetWidth then
                f.header:SetWidth(visualWidth)
            end
            f:ClearAllPoints()
            f:SetPoint("TOP", uiParent, "TOPLEFT", dockX, dockY)
            st.lastDockW = visualWidth
            st.lastDockX = dockX
            st.lastDockY = dockY
        end

        local barsH = LayoutAlertBars(f, visualWidth, dockMoved)
        local dockH = f:GetHeight() or 88
        local reserved = dockH + barsH + self.GAP

        local minVisible = math.min(st.rootHeight, self.MIN_TRACKER_HEIGHT)
        local minTop = self.SCREEN_MARGIN + minVisible * st.scale
        local maxTop = math.max(minTop, screenH - self.SCREEN_MARGIN)
        local trackerTop = math.max(minTop, math.min(maxTop, st.baseTop - reserved))

        local budgetH = st.rootHeight - (reserved / st.scale)
        local screenLim = (trackerTop - self.SCREEN_MARGIN) / st.scale
        local targetH = math.max(minVisible, math.min(st.rootHeight, budgetH, screenLim))
        st.targetHeight = targetH

        local appliedX = st.baseX / st.scale
        local appliedY = (trackerTop - screenH) / st.scale
        local hostChanged = dockMoved
            or HostMovedExternally(host, st)
            or not st.lastReserved or math.abs(st.lastReserved - reserved) > 0.5
            or not st.appliedX or math.abs(st.appliedX - appliedX) > 0.5
            or not st.appliedY or math.abs(st.appliedY - appliedY) > 0.5
            or not st.lastAppliedH or math.abs(st.lastAppliedH - targetH) > 0.5
            or (host.GetHeight and math.abs((host:GetHeight() or 0) - targetH) > 0.5)
        if hostChanged then
            self._isRepositioningHost = true
            if host.SetClampedToScreen then
                host:SetClampedToScreen(false)
            end
            if st.editModeHeight ~= nil then
                host.editModeHeight = targetH
            end
            if host.SetHeight then
                host:SetHeight(targetH)
            end
            host:ClearAllPoints()
            host:SetPoint("TOP", uiParent, "TOPLEFT", appliedX, appliedY)
            st.appliedX = appliedX
            st.appliedY = appliedY
            st.lastAppliedH = targetH
            self._isRepositioningHost = false
        end
        st.lastReserved = reserved
        if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, hostChanged and "moved" or "skip") end
        return
    end

    -- Fallback standalone placement only when no host tracker exists
    f:SetWidth(240)
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", uiParent, "TOPRIGHT", -28, -220)
    LayoutAlertBars(f, 240, false)
    if prof and t0 then prof:End("TrackerDock:Relayout", t0, m0, "standalone") end
end

function TrackerDock:ResolveQuestTip(node)
    if CR.Config and CR.Config.Get and CR.Config:Get("showQuestTips") == false then
        return nil
    end
    if not node or not node.questID then return nil end
    local tipsAll = CR.QuestTips
    if type(tipsAll) == "table" then
        local flavor = (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile()) or "forever"
        local bucket = tipsAll[flavor] or tipsAll.forever
        if type(bucket) == "table" and type(bucket[node.questID]) == "string" and bucket[node.questID] ~= "" then
            return bucket[node.questID]
        end
    end
    local cqp = CR.Solver and CR.Solver.ClassQuestPlanner
    if cqp and cqp:IsEnabled() then
        local graph = CR.currentPlan and CR.currentPlan.graph
        local rec = graph and graph.quests and graph.quests[node.questID]
        local cTip = (rec and cqp:GetQuestTip(rec, node.questID))
            or (cqp.RULES_BY_ID and cqp.RULES_BY_ID[node.questID] and cqp.RULES_BY_ID[node.questID].tip)
        if type(cTip) == "string" and cTip ~= "" then
            return cTip
        end
    end
    local pp = CR.Solver and CR.Solver.ProfessionPlanner
    if pp and pp:IsEnabled() then
        local graph = CR.currentPlan and CR.currentPlan.graph
        local rec = graph and graph.quests and graph.quests[node.questID]
        local pTip = (rec and pp:GetQuestTip(rec, node.questID))
            or (pp.PROF_QUEST_RULES and pp.PROF_QUEST_RULES[node.questID] and pp.PROF_QUEST_RULES[node.questID].tip)
        if type(pTip) == "string" and pTip ~= "" then
            return pTip
        end
    end
    return nil
end

function TrackerDock:FormatPosPlace(pos)
    if not pos then return nil end
    return QueryZoneName(pos.uiMapID)
end

function TrackerDock:CollectOverlappingAreaQuests(plan, snapshot, areaRes)
    local nodes = plan and plan.orderedNodes
    local first = nodes and nodes[1]
    if not first or first.kind ~= "objective" or not first.questID then
        return nil
    end
    local playerPos = snapshot and snapshot.position
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local nowT = _G.GetTime and _G.GetTime() or 0
    local isMapPos = playerPos and (playerPos.coordSpace == "map" and math.abs(playerPos.x or 0) <= 100 and math.abs(playerPos.y or 0) <= 100)
    local pxB = playerPos and (isMapPos and math.floor((playerPos.x or 0) * 5 + 0.5) or math.floor((playerPos.x or 0) / 8 + 0.5)) or -1
    local pyB = playerPos and (isMapPos and math.floor((playerPos.y or 0) * 5 + 0.5) or math.floor((playerPos.y or 0) / 8 + 0.5)) or -1
    local qLogCount = (snapshot and snapshot.questLogCount) or 0
    if nowT > 0 and self._overlapCache then
        local oc = self._overlapCache
        if (nowT - (oc.at or 0)) <= 2.0
            and oc.plan == plan
            and oc.firstId == first.id
            and oc.skipRev == skipRev
            and oc.qLogCount == qLogCount
            and oc.pxB == pxB and oc.pyB == pyB
        then
            return oc.result
        end
    end
    local firstMapID = first.locations and first.locations[1] and first.locations[1].uiMapID
    local guidance = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    local graph = plan and plan.graph
    local maxScan = math.min(#nodes, 24)
    local maxQuests = self.MAX_OVERLAP_GROUP_QUESTS or 4
    local overlapRadius = self.OVERLAP_AREA_RADIUS_YARDS or 260
    local playerRadius = self.PLAYER_IN_AREA_RADIUS_YARDS or 320
    local liveSpawnRadius = self.PLAYER_LIVE_SPAWN_RADIUS_YARDS or 240

    local nodesByQuest = {}
    for i = 1, maxScan do
        local cand = nodes[i]
        local cState = cand and cand.id and plan.collapsed and plan.collapsed.nodeStates and plan.collapsed.nodeStates[cand.id]
        if cand and cand.kind == "objective" and cand.questID and not (cState and cState.status == "skipped") then
            local qList = nodesByQuest[cand.questID]
            if not qList then
                qList = {}
                nodesByQuest[cand.questID] = qList
            end
            qList[#qList + 1] = cand
        end
    end

    local spawnsByQuest = {}
    local function getSpawns(qID)
        local cached = spawnsByQuest[qID]
        if cached ~= nil then
            return cached
        end
        if guidance and type(guidance.GetQuestSpawnPoints) == "function" then
            cached = guidance:GetQuestSpawnPoints(qID, nodesByQuest[qID], graph, firstMapID, snapshot) or {}
        else
            cached = {}
        end
        spawnsByQuest[qID] = cached
        return cached
    end

    local inOrNearArea = (areaRes and areaRes.mode == "in_area")
        or (playerPos ~= nil and MinLocToListDist(playerPos, first.locations) <= playerRadius)
    if not inOrNearArea and playerPos ~= nil then
        inOrNearArea = (MinLocToListDist(playerPos, getSpawns(first.questID)) <= playerRadius)
    end
    if not inOrNearArea then
        return nil
    end

    local groups = {}
    local byQuest = {}
    local questSet = {}
    local nodeSet = {}
    local activeQuests = snapshot and snapshot.activeQuests
    local eb = CR.EventBus
    local rs = CR.Solver and CR.Solver.RouteSolver

    for i = 1, maxScan do
        local cand = nodes[i]
        local cState = cand and cand.id and plan.collapsed and plan.collapsed.nodeStates and plan.collapsed.nodeStates[cand.id]
        if cand and cand.kind == "objective" and cand.questID and not (cState and cState.status == "skipped") then
            local candAQ = activeQuests and activeQuests[cand.questID]
            local candRec = graph and graph.quests and graph.quests[cand.questID]
            local isDirectGather = (candAQ == nil)
                and candRec ~= nil and candRec.isDirectTurnin == true
                and (not rs or not rs.IsNodeExecutableNow or rs:IsNodeExecutableNow(cand, graph, snapshot, plan.collapsed))
            local isEligible = (i == 1)
                or (cand.questID == first.questID)
                or (candAQ ~= nil and candAQ.isComplete ~= true)
                or isDirectGather
            if isEligible then
                local candMapID = cand.locations and cand.locations[1] and cand.locations[1].uiMapID
                local sameZone = (not firstMapID or not candMapID or firstMapID == candMapID)
                if sameZone then
                    local matches = (i == 1)
                        or (cand.questID == first.questID)
                        or (ListsOverlapDist(first.locations, cand.locations) <= overlapRadius)
                        or (playerPos ~= nil and MinLocToListDist(playerPos, cand.locations) <= playerRadius)
                        or (playerPos ~= nil and MinLocToListDist(playerPos, getSpawns(cand.questID)) <= liveSpawnRadius)
                        or (eb and eb.IsQuestRecentlyProgressedNear and eb:IsQuestRecentlyProgressedNear(cand.questID, playerPos))
                    if matches then
                        local grp = byQuest[cand.questID]
                        if not grp then
                            if #groups < maxQuests then
                                grp = { questID = cand.questID, nodes = {} }
                                groups[#groups + 1] = grp
                                byQuest[cand.questID] = grp
                                questSet[cand.questID] = true
                            end
                        end
                        if grp then
                            grp.nodes[#grp.nodes + 1] = cand
                            if cand.id then nodeSet[cand.id] = true end
                        end
                    end
                end
            end
        end
    end

    local allowFallback = not ((plan.mode == "target" and plan.subMode == "focused") or plan.mode == "dungeon_prep")
    if allowFallback and type(activeQuests) == "table" and #groups < maxQuests then
        local inPlanLater = {}
        for i = maxScan + 1, #nodes do
            local ln = nodes[i]
            if ln and ln.kind == "objective" and ln.questID then
                inPlanLater[ln.questID] = true
            end
        end
        local function hasStaticObjLocs(qID)
            local qRec = graph and graph.quests and graph.quests[qID]
            if not (qRec and type(qRec.objectives) == "table") then
                return false
            end
            for _, ob in ipairs(qRec.objectives) do
                if type(ob) == "table" and type(ob.locations) == "table" and #ob.locations > 0 then
                    return true
                end
            end
            return false
        end
        local sq, sn, saq
        if CR.Config and CR.Config.GetSkippedLookup then
            sq, sn, saq = CR.Config:GetSkippedLookup(activeQuests)
        end
        local activeIDs = {}
        for qID, aq in pairs(activeQuests) do
            if type(qID) == "number" and qID > 0 and not byQuest[qID] and type(aq) == "table" and aq.isComplete ~= true
                and not (sq and sq[qID] == true)
                and not (saq and saq[qID] == true)
                and (inPlanLater[qID] == true or not hasStaticObjLocs(qID))
            then
                activeIDs[#activeIDs + 1] = qID
            end
        end
        table.sort(activeIDs)
        for _, qID in ipairs(activeIDs) do
            if #groups >= maxQuests then break end
            local spawns = getSpawns(qID)
            if type(spawns) == "table" and #spawns > 0 then
                local matches = (playerPos ~= nil and MinLocToListDist(playerPos, spawns) <= liveSpawnRadius)
                    or (ListsOverlapDist(first.locations, spawns) <= overlapRadius)
                if matches then
                    local qNodes = nodesByQuest[qID]
                    if not qNodes or #qNodes == 0 then
                        qNodes = { { kind = "objective", questID = qID, locations = spawns } }
                    end
                    local grp = { questID = qID, nodes = qNodes }
                    groups[#groups + 1] = grp
                    byQuest[qID] = grp
                    questSet[qID] = true
                    for _, n in ipairs(qNodes) do
                        if n and n.id then nodeSet[n.id] = true end
                    end
                end
            end
        end
    end

    local res = (#groups >= 2) and {
        quests = groups,
        questSet = questSet,
        nodeSet = nodeSet,
    } or nil
    if nowT > 0 then
        self._overlapCache = {
            at = nowT,
            plan = plan,
            firstId = first.id,
            skipRev = skipRev,
            qLogCount = qLogCount,
            pxB = pxB,
            pyB = pyB,
            result = res,
        }
    end
    return res
end

local function IsLocInOrNearObjectiveAreas(loc, objectiveAreas, guidance, ml, marginYards)
    if not loc or type(objectiveAreas) ~= "table" or #objectiveAreas == 0 then
        return false, math.huge
    end
    local bestDist = math.huge
    for _, area in ipairs(objectiveAreas) do
        if area then
            if guidance and guidance.IsPointInArea and guidance:IsPointInArea(loc, area) then
                return true, 0
            end
            local edgePt = (ml and ml.FindClosestOutlinePoint and ml:FindClosestOutlinePoint(area, loc)) or nil
            if edgePt then
                local ed = LocDistYards(loc, edgePt)
                if ed < bestDist then bestDist = ed end
                if ed <= marginYards then
                    return true, ed
                end
            elseif area.center then
                local cd = LocDistYards(loc, area.center)
                local limit = (area.radiusYards or 95) + marginYards
                local over = math.max(0, cd - (area.radiusYards or 95))
                if over < bestDist then bestDist = over end
                if cd <= limit then
                    return true, over
                end
            end
        end
    end
    return false, bestDist
end

local function BuildWalkOnlySnapshot(snapshot)
    if type(snapshot) ~= "table" then
        return snapshot
    end
    local copy = {}
    for k, v in pairs(snapshot) do
        copy[k] = v
    end
    copy.hearthReady = false
    copy.readyTeleportItems = nil
    copy.knownFlightNodes = {}
    copy.classFile = nil
    copy._walkOnly = true
    copy._liveUiFast = true
    return copy
end

local function IsPickupReadyForDisplay(node, qID, rec, collapsed, snapshot)
    if collapsed and collapsed.nodeStates and node and node.id then
        local st = collapsed.nodeStates[node.id]
        if st and st.status == "locked" then
            return false
        end
    end
    if rec then
        local comp = snapshot and snapshot.completedQuests
        local act = snapshot and snapshot.activeQuests
        local isComp = CR.IsQuestCompleted
        local function doneQ(id)
            return (comp and comp[id] == true) or (isComp and isComp(id, snapshot) == true) or false
        end
        for _, preID in ipairs(rec.prereqAll or {}) do
            if not doneQ(preID) then return false end
        end
        local anyList = rec.prereqAny or {}
        if #anyList > 0 then
            local anyOk = false
            for _, preID in ipairs(anyList) do
                if doneQ(preID) then anyOk = true; break end
            end
            if not anyOk then return false end
        end
        if rec.parentQuestID and not (act and act[rec.parentQuestID]) then
            return false
        end
    end
    return true
end

local function ResolveConsistent2DVectorYards(fromPos, toPos)
    if not fromPos or not toPos then return nil, nil, nil, nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and type(net.ToWorldPos) == "function" then
        local wa = net:ToWorldPos(fromPos)
        local wb = net:ToWorldPos(toPos)
        if wa and wb and wa._isWorld == true and wb._isWorld == true
            and (wa.instanceID or 1) == (wb.instanceID or 1)
            and type(wa.x) == "number" and type(wa.y) == "number"
            and type(wb.x) == "number" and type(wb.y) == "number"
        then
            local dx = wb.x - wa.x
            local dy = wb.y - wa.y
            return dx, dy, math.sqrt(dx * dx + dy * dy), "world"
        end
    end
    if fromPos.uiMapID and toPos.uiMapID and fromPos.uiMapID == toPos.uiMapID then
        local ax = fromPos.mapX or (fromPos.coordSpace == "map" and fromPos.x)
        local ay = fromPos.mapY or (fromPos.coordSpace == "map" and fromPos.y)
        local bx = toPos.mapX or (toPos.coordSpace == "map" and toPos.x)
        local by = toPos.mapY or (toPos.coordSpace == "map" and toPos.y)
        if type(ax) == "number" and type(ay) == "number" and type(bx) == "number" and type(by) == "number" then
            local dx = (bx - ax) * 40
            local dy = (by - ay) * 40
            return dx, dy, math.sqrt(dx * dx + dy * dy), "map"
        end
    end
    return nil, nil, nil, nil
end

local function ResolvePrimaryTargetLoc(first, playerPos, primaryArea, guidance, getLiveSpawnFn)
    if not first then return nil end
    local firstLoc = first.locations and first.locations[1]
    if playerPos and type(first.locations) == "table" and #first.locations > 1 then
        local bestD = firstLoc and LocDistYards(playerPos, firstLoc) or math.huge
        for i = 2, #first.locations do
            local candL = first.locations[i]
            local d = candL and LocDistYards(playerPos, candL) or math.huge
            if d < bestD then
                bestD = d
                firstLoc = candL
            end
        end
    end
    if first.kind == "objective" then
        if playerPos and guidance and guidance.FindNearestLiveSpawn and playerPos.uiMapID and getLiveSpawnFn then
            local liveLoc, liveDist = getLiveSpawnFn(first)
            if liveLoc and type(liveDist) == "number" and liveDist < math.huge then
                if not firstLoc or liveDist + 15 < LocDistYards(playerPos, firstLoc) then
                    return liveLoc
                end
            end
        end
        if primaryArea and primaryArea.center then
            return primaryArea.center
        end
    end
    return firstLoc
end

function TrackerDock:CollectNearbyAreaPickups(plan, snapshot, areaRes, objectiveAreas)
    local nodes = plan and plan.orderedNodes
    local first = nodes and nodes[1]
    if not first or first.kind ~= "objective" or not first.questID then
        return nil
    end
    if snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
        and snapshot.questLogCount >= snapshot.questLogCap
    then
        return nil
    end

    local playerPos = snapshot and snapshot.position
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local nowT = _G.GetTime and _G.GetTime() or 0
    local isMapPos = playerPos and (playerPos.coordSpace == "map" and math.abs(playerPos.x or 0) <= 100 and math.abs(playerPos.y or 0) <= 100)
    local pxB = playerPos and (isMapPos and math.floor((playerPos.x or 0) * 2.5 + 0.5) or math.floor((playerPos.x or 0) / 16 + 0.5)) or -1
    local pyB = playerPos and (isMapPos and math.floor((playerPos.y or 0) * 2.5 + 0.5) or math.floor((playerPos.y or 0) / 16 + 0.5)) or -1
    local qLogCount = (snapshot and snapshot.questLogCount) or 0
    if nowT > 0 and self._nearbyPickupCache then
        local nc = self._nearbyPickupCache
        if (nowT - (nc.at or 0)) <= 3.0
            and nc.plan == plan
            and nc.firstId == first.id
            and nc.areas == objectiveAreas
            and nc.skipRev == skipRev
            and nc.qLogCount == qLogCount
            and nc.pxB == pxB and nc.pyB == pyB
        then
            return nc.result or nil
        end
    end

    local graph = plan and plan.graph
    local collapsed = plan and plan.collapsed
    local firstLoc = first.locations and first.locations[1]
    local firstMapID = (firstLoc and firstLoc.uiMapID) or (playerPos and playerPos.uiMapID)
    local firstInst = (firstLoc and firstLoc.instanceID) or (playerPos and playerPos.instanceID) or 1
    local guidance = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    local ml = CR.Navigation and CR.Navigation.MapLines
    local activeQuests = snapshot and snapshot.activeQuests
    local completedQuests = snapshot and snapshot.completedQuests
    local sq, sn, saq
    if CR.Config and CR.Config.GetSkippedLookup then
        sq, sn, saq = CR.Config:GetSkippedLookup(activeQuests)
    end

    local allowCollapsedScan = (plan.mode ~= "dungeon_prep")
        and not (plan.mode == "target" and plan.subMode == "focused")
        and not (plan.mode == "auto" and plan.preset == "turnins")

    local candNodes = {}
    local seenCandQID = {}
    local function pushCand(node)
        if not node or node.kind ~= "pickup" or type(node.questID) ~= "number" or node.questID <= 0 then
            return
        end
        local qID = node.questID
        if seenCandQID[qID] then return end
        if qID == first.questID then return end
        if activeQuests and activeQuests[qID] ~= nil then return end
        if completedQuests and completedQuests[qID] == true then return end
        if (sq and sq[qID] == true) or (saq and saq[qID] == true) or (sn and node.id and sn[node.id] == true) then return end
        local rec = graph and graph.quests and graph.quests[qID]
        if not IsPickupReadyForDisplay(node, qID, rec, collapsed, snapshot) then return end
        local loc = node.locations and node.locations[1]
        if not loc then return end
        local candInst = loc.instanceID or 1
        if firstInst and candInst ~= firstInst then return end
        local candMapID = loc.uiMapID
        if firstMapID and candMapID and firstMapID ~= candMapID then return end
        seenCandQID[qID] = true
        candNodes[#candNodes + 1] = node
    end

    for i = 2, #(nodes or {}) do
        pushCand(nodes[i])
    end
    if allowCollapsedScan and collapsed and type(collapsed.nodeStates) == "table" and graph and type(graph.nodes) == "table" then
        for nid, st in pairs(collapsed.nodeStates) do
            if st and st.status == "available" then
                pushCand(graph.nodes[nid])
            end
        end
    end
    if #candNodes == 0 then
        return nil
    end

    local areaMargin = self.NEARBY_PICKUP_AREA_MARGIN_YARDS or 220
    local overlapRad = self.NEARBY_PICKUP_OVERLAP_RADIUS_YARDS or 260
    local relatedMax = self.NEARBY_PICKUP_RELATED_MAX_YARDS or 450
    local playerInArea = (areaRes and areaRes.mode == "in_area")
        or (playerPos ~= nil and MinLocToListDist(playerPos, first.locations) <= (self.PLAYER_IN_AREA_RADIUS_YARDS or 320))
        or (playerPos ~= nil and IsLocInOrNearObjectiveAreas(playerPos, objectiveAreas, guidance, ml, 60))

    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    local walkSnap = BuildWalkOnlySnapshot(snapshot)
    local primaryArea = objectiveAreas and objectiveAreas[1] or nil
    local primaryLoc = ResolvePrimaryTargetLoc(first, playerPos, primaryArea, guidance, nil)
    local pdx, pdy, dPrimary, pMode = ResolveConsistent2DVectorYards(playerPos, primaryLoc)
    local closePlayerMax = self.MEDIUM_TERM_CLOSE_PLAYER_YARDS or 220
    local minHeadingCos = self.MEDIUM_TERM_MIN_HEADING_COS or 0.38
    local matches = {}
    for _, cand in ipairs(candNodes) do
        local loc = cand.locations[1]
        local qID = cand.questID
        local rec = graph and graph.quests and graph.quests[qID]
        local inArea = IsLocInOrNearObjectiveAreas(loc, objectiveAreas, guidance, ml, areaMargin)
        if not inArea then
            if MinLocToListDist(loc, first.locations) <= overlapRad then
                inArea = true
            elseif playerInArea and playerPos ~= nil and LocDistYards(playerPos, loc) <= overlapRad then
                inArea = true
            end
        end

        local isRelated = false
        if rec and type(rec.objectives) == "table" then
            local objOverlaps = false
            for _, ob in ipairs(rec.objectives) do
                if type(ob) == "table" and type(ob.locations) == "table" and #ob.locations > 0 then
                    if ListsOverlapDist(ob.locations, first.locations) <= overlapRad then
                        objOverlaps = true
                        break
                    end
                    for _, ol in ipairs(ob.locations) do
                        if IsLocInOrNearObjectiveAreas(ol, objectiveAreas, guidance, ml, areaMargin) then
                            objOverlaps = true
                            break
                        end
                    end
                    if objOverlaps then break end
                end
            end
            if objOverlaps then
                local _, areaEdgeDist = IsLocInOrNearObjectiveAreas(loc, objectiveAreas, guidance, ml, relatedMax)
                local dToFirst = MinLocToListDist(loc, first.locations)
                local dToPlayer = playerPos and LocDistYards(playerPos, loc) or math.huge
                if math.min(areaEdgeDist or math.huge, dToFirst, dToPlayer) <= relatedMax then
                    isRelated = true
                end
            end
        end

        if inArea or isRelated then
            local headingOk = true
            if not playerInArea and dPrimary and dPrimary >= 85 and playerPos then
                local dToPlayer = LocDistYards(playerPos, loc)
                local dToFirst = MinLocToListDist(loc, first.locations)
                local cdx, cdy, dCand, cMode = ResolveConsistent2DVectorYards(playerPos, loc)
                local cosTheta = nil
                if pMode and cMode and pMode == cMode and dCand and dCand > 1e-3 then
                    cosTheta = (pdx * cdx + pdy * cdy) / (dPrimary * dCand)
                end
                local effToPlayer = (type(dCand) == "number" and dCand < math.huge) and math.min(dToPlayer, dCand) or dToPlayer
                if effToPlayer > closePlayerMax and dToFirst > 240 and (cosTheta == nil or cosTheta < minHeadingCos) then
                    headingOk = false
                end
            end
            local estSec = headingOk and (playerPos and oracle and oracle.EstimateTravelSeconds)
                and oracle:EstimateTravelSeconds(playerPos, loc, walkSnap)
                or nil
            if headingOk and (type(estSec) ~= "number" or estSec <= 120) then
                local sortDist = (playerPos and LocDistYards(playerPos, loc)) or MinLocToListDist(loc, first.locations)
                local giverName = (loc and QueryEntityName(loc.npcID, cand.objectiveKind)) or nil
                matches[#matches + 1] = {
                    questID = qID,
                    node = cand,
                    name = (rec and rec.name) or ("Quest " .. tostring(qID)),
                    giverName = giverName,
                    loc = loc,
                    dist = sortDist or math.huge,
                    isRelated = isRelated,
                }
            end
        end
    end

    if #matches == 0 then
        if nowT > 0 then
            self._nearbyPickupCache = { at = nowT, plan = plan, firstId = first.id, areas = objectiveAreas, skipRev = skipRev, qLogCount = qLogCount, pxB = pxB, pyB = pyB, result = false }
        end
        return nil
    end

    table.sort(matches, function(a, b)
        if math.abs((a.dist or 0) - (b.dist or 0)) > 1e-3 then
            return a.dist < b.dist
        end
        if (a.isRelated == true) ~= (b.isRelated == true) then
            return a.isRelated == true
        end
        return a.questID < b.questID
    end)

    local maxPickups = self.MAX_NEARBY_AREA_PICKUPS or 2
    local out = {}
    local outSet = {}
    for i = 1, math.min(#matches, maxPickups) do
        out[i] = matches[i]
        outSet[matches[i].questID] = true
    end
    local result = {
        pickups = out,
        primary = out[1],
        questSet = outSet,
    }
    if nowT > 0 then
        self._nearbyPickupCache = { at = nowT, plan = plan, firstId = first.id, areas = objectiveAreas, skipRev = skipRev, qLogCount = qLogCount, pxB = pxB, pyB = pyB, result = result }
    end
    return result
end

local function IsTurninReadyForCorridor(cand, qID, rec, activeQuests, collapsed, snapshot)
    if not cand or cand.isInteriorFinisher or cand.isMissingFinisher then
        return false
    end
    if not activeQuests then
        return true
    end
    local aq = activeQuests[qID]
    if aq ~= nil then
        if aq.isComplete == true then
            return true
        end
        if type(aq.objectives) == "table" and #aq.objectives > 0 then
            for _, o in ipairs(aq.objectives) do
                local done = o and (o.finished == true or (type(o.numRequired) == "number" and o.numRequired > 0 and (o.numFulfilled or 0) >= o.numRequired))
                if not done then return false end
            end
            return true
        end
        return false
    end
    if rec and rec.isDirectTurnin == true then
        local st = collapsed and collapsed.nodeStates and cand.id and collapsed.nodeStates[cand.id]
        if st and st.status == "ready" then
            return true
        end
        local objs = rec.objectives
        local lc = CR.Graph and CR.Graph.LiveCollapse
        if type(objs) == "table" and #objs > 0 and lc and lc.GetBagItemCount then
            for _, o in ipairs(objs) do
                local need = (lc.GetRequiredItemCount and lc:GetRequiredItemCount(o, rec)) or tonumber(o and o.itemCount) or 1
                if not (o and o.itemID and (lc:GetBagItemCount(o.itemID, snapshot) or 0) >= need) then
                    return false
                end
            end
            return true
        end
    end
    return false
end

function TrackerDock:FindMediumTermPickup(plan, snapshot, objectiveAreas, areaRes)
    local nodes = plan and plan.orderedNodes
    local first = nodes and nodes[1]
    if not first or (first.kind ~= "objective" and first.kind ~= "pickup" and first.kind ~= "turnin") or not first.questID then
        return nil
    end
    local logFull = snapshot and type(snapshot.questLogCount) == "number" and type(snapshot.questLogCap) == "number"
        and snapshot.questLogCount >= snapshot.questLogCap
    local effAreaRes = areaRes
    if effAreaRes == nil and CR._lastPickupScanPlan == plan and CR._lastPickupScanFirstId == first.id then
        effAreaRes = CR.lastAreaRes
    end
    local isSuppressedInArea = (effAreaRes ~= nil and effAreaRes.suppress == true)

    local playerPos = snapshot and snapshot.position
    local skipRev = (CR.Config and CR.Config._skipRevision) or 0
    local nowT = _G.GetTime and _G.GetTime() or 0
    local isMapPos = playerPos and (playerPos.coordSpace == "map" and math.abs(playerPos.x or 0) <= 100 and math.abs(playerPos.y or 0) <= 100)
    local pxB = playerPos and (isMapPos and math.floor((playerPos.x or 0) * 2.5 + 0.5) or math.floor((playerPos.x or 0) / 16 + 0.5)) or -1
    local pyB = playerPos and (isMapPos and math.floor((playerPos.y or 0) * 2.5 + 0.5) or math.floor((playerPos.y or 0) / 16 + 0.5)) or -1
    local qLogCount = (snapshot and snapshot.questLogCount) or 0
    if nowT > 0 and self._mediumTermCache then
        local mc = self._mediumTermCache
        if (nowT - (mc.at or 0)) <= 3.0
            and mc.plan == plan
            and mc.firstId == first.id
            and mc.areas == objectiveAreas
            and mc.suppressed == isSuppressedInArea
            and mc.skipRev == skipRev
            and mc.qLogCount == qLogCount
            and mc.pxB == pxB and mc.pyB == pyB
        then
            return mc.result or nil
        end
    end

    local graph = plan and plan.graph
    local firstLoc = first.locations and first.locations[1]
    local firstMapID = (firstLoc and firstLoc.uiMapID) or (playerPos and playerPos.uiMapID)
    local firstInst = (firstLoc and firstLoc.instanceID) or (playerPos and playerPos.instanceID) or 1
    local activeQuests = snapshot and snapshot.activeQuests
    local completedQuests = snapshot and snapshot.completedQuests
    local sq, sn, saq
    if CR.Config and CR.Config.GetSkippedLookup then
        sq, sn, saq = CR.Config:GetSkippedLookup(activeQuests)
    end
    local oracle = CR.Navigation and CR.Navigation.TravelOracle
    local walkSnap = BuildWalkOnlySnapshot(snapshot)
    local guidance = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
    local maxScan = math.min(#nodes, self.MEDIUM_TERM_PICKUP_MAX_SCAN or 10)
    local maxDist = self.MEDIUM_TERM_PICKUP_MAX_YARDS or 1500
    local closePlayerMax = self.MEDIUM_TERM_CLOSE_PLAYER_YARDS or 220
    local closePrimaryMax = self.MEDIUM_TERM_CLOSE_PRIMARY_YARDS or 180
    local minHeadingCos = self.MEDIUM_TERM_MIN_HEADING_COS or 0.38
    local primaryArea = objectiveAreas and objectiveAreas[1] or nil
    local function isOverlappingCurrentArea(candLoc)
        if not candLoc or not primaryArea or primaryArea.isFocalPOI then return false end
        if type(primaryArea.outline) ~= "table" or #primaryArea.outline < 3 then return false end
        return (guidance and guidance.IsPointInArea and guidance:IsPointInArea(candLoc, primaryArea) == true) or false
    end

    local liveSpawnCache = {}
    local function getNearestLiveSpawnCached(node)
        local qID = node and node.questID
        if not qID then return nil, nil end
        local cached = liveSpawnCache[qID]
        if cached == nil then
            local liveLoc, liveDist = guidance:FindNearestLiveSpawn(playerPos, node, graph, snapshot)
            cached = liveLoc and { loc = liveLoc, dist = liveDist } or false
            liveSpawnCache[qID] = cached
        end
        if cached then
            return cached.loc, cached.dist
        end
        return nil, nil
    end

    local primaryLoc = ResolvePrimaryTargetLoc(first, playerPos, primaryArea, guidance, getNearestLiveSpawnCached)
    local pdx, pdy, dPrimary, pMode = ResolveConsistent2DVectorYards(playerPos, primaryLoc)
    local hasPrimaryHeading = (not isSuppressedInArea) and (pMode ~= nil) and (dPrimary ~= nil) and (dPrimary >= 85)

    local nextPlannedObj, nextPlannedObjIdx, nextObjLoc, tPlayerToNextObj = nil, nil, nil, nil
    if playerPos then
        for i = 2, maxScan do
            local n = nodes[i]
            if n and n.kind == "objective" and type(n.questID) == "number" and n.questID > 0
                and n.questID ~= first.questID
                and activeQuests and activeQuests[n.questID] ~= nil
                and activeQuests[n.questID].isComplete ~= true
                and not (sq and sq[n.questID] == true)
                and not (saq and saq[n.questID] == true)
                and not (sn and n.id and sn[n.id] == true)
                and (not completedQuests or completedQuests[n.questID] ~= true)
            then
                local nLoc = n.locations and n.locations[1]
                if nLoc and (not firstInst or (nLoc.instanceID or 1) == firstInst)
                    and (not firstMapID or not nLoc.uiMapID or nLoc.uiMapID == firstMapID)
                then
                    if guidance and guidance.FindNearestLiveSpawn and playerPos.uiMapID then
                        local liveLoc, liveDist = getNearestLiveSpawnCached(n)
                        if liveLoc and type(liveDist) == "number" and liveDist < math.huge then
                            local baseDist = LocDistYards(playerPos, nLoc)
                            if liveDist + 15 < baseDist then
                                nLoc = liveLoc
                            end
                        end
                    end
                    if not isOverlappingCurrentArea(nLoc) then
                        local dNext = LocDistYards(playerPos, nLoc)
                        if dNext <= maxDist then
                            local estNext = (oracle and oracle.EstimateTravelSeconds)
                                and oracle:EstimateTravelSeconds(playerPos, nLoc, walkSnap)
                                or nil
                            if not estNext or estNext <= 360 then
                                nextPlannedObj = n
                                nextPlannedObjIdx = i
                                nextObjLoc = nLoc
                                tPlayerToNextObj = estNext or (dNext / 11.2)
                                break
                            end
                        end
                    end
                end
            end
        end
    end

    local nextPlannedTurnin, nextPlannedTurninIdx, nextTurninLoc, tPlayerToNextTurnin = nil, nil, nil, nil
    if not nextPlannedObj and playerPos then
        for i = 2, maxScan do
            local n = nodes[i]
            if n and n.kind == "turnin" and type(n.questID) == "number" and n.questID > 0
                and n.questID ~= first.questID
                and not (sq and sq[n.questID] == true)
                and not (saq and saq[n.questID] == true)
                and not (sn and n.id and sn[n.id] == true)
                and (not completedQuests or completedQuests[n.questID] ~= true)
                and IsTurninReadyForCorridor(n, n.questID, graph and graph.quests and graph.quests[n.questID], activeQuests, plan.collapsed, snapshot)
            then
                local nLoc = n.locations and n.locations[1]
                if nLoc and (not firstInst or (nLoc.instanceID or 1) == firstInst)
                    and (not firstMapID or not nLoc.uiMapID or nLoc.uiMapID == firstMapID)
                then
                    local dTurn = LocDistYards(playerPos, nLoc)
                    if dTurn <= maxDist then
                        local estTurn = (oracle and oracle.EstimateTravelSeconds)
                            and oracle:EstimateTravelSeconds(playerPos, nLoc, walkSnap)
                            or nil
                        if not estTurn or estTurn <= 240 then
                            nextPlannedTurnin = n
                            nextPlannedTurninIdx = i
                            nextTurninLoc = nLoc
                            tPlayerToNextTurnin = estTurn or (dTurn / 11.2)
                            break
                        end
                    end
                end
            end
        end
    end

    local seenCand = {}
    local bestCandidate, bestScore = nil, math.huge
    local function considerCandidate(cand, orderIdx, rawIdx)
        rawIdx = rawIdx or orderIdx
        if not cand or (cand.kind ~= "pickup" and cand.kind ~= "turnin" and cand.kind ~= "objective")
            or type(cand.questID) ~= "number" or cand.questID <= 0 or cand.questID == first.questID
        then
            return
        end
        local qID = cand.questID
        local seenKey = cand.kind .. ":" .. tostring(qID)
        if seenCand[seenKey] then return end
        seenCand[seenKey] = true

        local rec = graph and graph.quests and graph.quests[qID]
        local eligible = false
        local loc = nil
        if cand.kind == "pickup" then
            eligible = (not logFull)
                and (not activeQuests or activeQuests[qID] == nil)
                and (not completedQuests or completedQuests[qID] ~= true)
                and not (sq and sq[qID] == true)
                and not (saq and saq[qID] == true)
                and not (sn and cand.id and sn[cand.id] == true)
                and IsPickupReadyForDisplay(cand, qID, rec, plan.collapsed, snapshot)
            loc = eligible and cand.locations and cand.locations[1] or nil
        elseif cand.kind == "turnin" then
            eligible = not (sq and sq[qID] == true)
                and not (saq and saq[qID] == true)
                and not (sn and cand.id and sn[cand.id] == true)
                and (not completedQuests or completedQuests[qID] ~= true)
                and IsTurninReadyForCorridor(cand, qID, rec, activeQuests, plan.collapsed, snapshot)
            loc = eligible and cand.locations and cand.locations[1] or nil
        elseif cand.kind == "objective" then
            eligible = (activeQuests and activeQuests[qID] ~= nil and activeQuests[qID].isComplete ~= true)
                and not (sq and sq[qID] == true)
                and not (saq and saq[qID] == true)
                and not (sn and cand.id and sn[cand.id] == true)
                and (not completedQuests or completedQuests[qID] ~= true)
            loc = eligible and cand.locations and cand.locations[1] or nil
            if loc and playerPos and guidance and guidance.FindNearestLiveSpawn and playerPos.uiMapID then
                local liveLoc, liveDist = getNearestLiveSpawnCached(cand)
                if liveLoc and type(liveDist) == "number" and liveDist < math.huge then
                    local baseDist = LocDistYards(playerPos, loc)
                    if liveDist + 15 < baseDist then
                        loc = liveLoc
                    end
                end
            end
            if loc and isOverlappingCurrentArea(loc) then
                return
            end
        end
        if not loc then return end

        local candInst = loc.instanceID or 1
        local candMapID = loc.uiMapID
        if (firstInst and candInst ~= firstInst) or (firstMapID and candMapID and firstMapID ~= candMapID) then
            return
        end
        local dPlayer = playerPos and LocDistYards(playerPos, loc) or math.huge
        local dFirst = MinLocToListDist(loc, first.locations)
        local dMin = math.min(dPlayer, dFirst)
        if dMin > maxDist then return end

        local dToPrimary = primaryLoc and LocDistYards(loc, primaryLoc) or dFirst
        local cosTheta = nil
        local isCloseByGeom = false
        local isSameDirection = false
        local closePlayer = (playerPos ~= nil and dPlayer <= closePlayerMax)
        local closePrimary = (playerPos ~= nil and dToPrimary <= closePrimaryMax and (not dPrimary or dPlayer <= (dPrimary + 160)))
        if hasPrimaryHeading then
            local cdx, cdy, dCand, cMode = ResolveConsistent2DVectorYards(playerPos, loc)
            if type(dCand) == "number" and dCand < math.huge then
                if math.min(dPlayer, dCand) <= closePlayerMax then
                    closePlayer = true
                end
            end
            if cMode == pMode and dCand and dCand > 1e-3 then
                cosTheta = (pdx * cdx + pdy * cdy) / (dPrimary * dCand)
            end
            isCloseByGeom = closePlayer or closePrimary
            isSameDirection = (cosTheta ~= nil) and (cosTheta >= minHeadingCos)
            if not isCloseByGeom and not isSameDirection then
                return
            end
        end

        local estSec = (oracle and playerPos and oracle.EstimateTravelSeconds)
            and oracle:EstimateTravelSeconds(playerPos, loc, walkSnap)
            or nil
        local maxEstSec = (cand.kind == "objective") and 360 or 240
        if estSec and estSec > maxEstSec then return end
        if hasPrimaryHeading and not isSameDirection and closePlayer and not closePrimary and estSec and estSec > 48 then
            return
        end

        local headingPen = 0
        if hasPrimaryHeading and cosTheta ~= nil then
            local penWeight = (closePlayer or closePrimary) and 9 or 45
            headingPen = math.max(0, 1 - cosTheta) * penWeight
        end

        local baseSec = estSec or (((playerPos and dPlayer < math.huge) and dPlayer or dMin) / 11.2)
        if cand.kind == "objective" and first.kind == "objective" and baseSec <= 15 then
            return
        end
        local corridorPen = 0
        if nextPlannedObj and nextObjLoc and tPlayerToNextObj and tPlayerToNextObj > 15
            and cand.kind == "pickup" and rawIdx > nextPlannedObjIdx
        then
            local tNextToCand = (oracle and oracle.EstimateTravelSeconds)
                and oracle:EstimateTravelSeconds(nextObjLoc, loc, walkSnap)
                or (LocDistYards(nextObjLoc, loc) / 11.2)
            local tCandToNext = (oracle and oracle.EstimateTravelSeconds)
                and oracle:EstimateTravelSeconds(loc, nextObjLoc, walkSnap)
                or (LocDistYards(loc, nextObjLoc) / 11.2)
            local detourBefore = math.max(0, (baseSec + tCandToNext) - tPlayerToNextObj)
            local detourAfter = math.max(0, (tPlayerToNextObj + tNextToCand) - baseSec)
            corridorPen = 0.65 * math.min(detourBefore, detourAfter)
            if baseSec > 110 and tPlayerToNextObj < (baseSec - 20) then
                corridorPen = corridorPen + 25
            end
        elseif nextPlannedTurnin and nextTurninLoc and tPlayerToNextTurnin and tPlayerToNextTurnin > 15
            and cand.kind == "pickup" and rawIdx > nextPlannedTurninIdx
        then
            local tCandToTurnin = (oracle and oracle.EstimateTravelSeconds)
                and oracle:EstimateTravelSeconds(loc, nextTurninLoc, walkSnap)
                or (LocDistYards(loc, nextTurninLoc) / 11.2)
            local detourBefore = math.max(0, (baseSec + tCandToTurnin) - tPlayerToNextTurnin)
            if detourBefore > 12 then
                corridorPen = corridorPen + 0.85 * detourBefore + 45
            end
        end

        local score
        if cand.kind == "turnin" then
            score = baseSec + math.min(math.max(0, orderIdx - 2), 4) * 2 - 8 + headingPen
        elseif cand.kind == "objective" then
            local longPen = (baseSec > 240) and 18 or 0
            score = baseSec + math.max(0, orderIdx - 2) * 2.5 + longPen + headingPen
        else
            score = baseSec + math.max(0, orderIdx - 2) * 3 + corridorPen + headingPen
        end
        if score < bestScore then
            bestScore = score
            local badge = (cand.kind == "turnin") and "?"
                or ((cand.kind == "objective") and "•" or "!")
            local giverName = (cand.kind == "pickup" and loc and QueryEntityName(loc.npcID, cand.objectiveKind)) or nil
            bestCandidate = {
                questID = qID,
                kind = cand.kind,
                badge = badge,
                node = cand,
                name = (rec and rec.name) or ("Quest " .. tostring(qID)),
                giverName = giverName,
                loc = loc,
                dist = (playerPos and dPlayer < math.huge) and dPlayer or dFirst,
                isCorridorGoal = true,
            }
        end
    end

    local actionableRank = 1
    for i = 2, #nodes do
        local cand = nodes[i]
        local isActionable = false
        if cand and cand.questID then
            if cand.kind == "objective" then
                isActionable = (activeQuests and activeQuests[cand.questID] ~= nil and activeQuests[cand.questID].isComplete ~= true) or false
            elseif cand.kind == "turnin" then
                isActionable = IsTurninReadyForCorridor(cand, cand.questID, graph and graph.quests and graph.quests[cand.questID], activeQuests, plan.collapsed, snapshot)
            elseif cand.kind == "pickup" then
                local cRec = graph and graph.quests and graph.quests[cand.questID]
                isActionable = (not activeQuests or activeQuests[cand.questID] == nil)
                    and (not completedQuests or completedQuests[cand.questID] ~= true)
                    and IsPickupReadyForDisplay(cand, cand.questID, cRec, plan.collapsed, snapshot)
            end
        end
        if isActionable then
            actionableRank = actionableRank + 1
            if cand.kind == "turnin" or actionableRank <= maxScan then
                considerCandidate(cand, actionableRank, i)
            end
        end
    end
    if nowT > 0 then
        self._mediumTermCache = { at = nowT, plan = plan, firstId = first.id, areas = objectiveAreas, suppressed = isSuppressedInArea, skipRev = skipRev, qLogCount = qLogCount, pxB = pxB, pyB = pyB, result = bestCandidate or false }
    end
    return bestCandidate
end

function TrackerDock:ResolveGroupedObjectivesForQuest(groupEntry, graph, snapshot)
    local lines = {}
    local seen = {}
    local qID = groupEntry.questID
    local rec = graph and graph.quests and qID and graph.quests[qID]
    local active = snapshot and snapshot.activeQuests and qID and snapshot.activeQuests[qID]
    local liveObjs = (active and type(active.objectives) == "table" and #active.objectives > 0) and active.objectives or nil
    if not liveObjs and active and qID and CR.Compat and CR.Compat.QuestAPI and CR.Compat.QuestAPI.GetQuestObjectives then
        local fetched = CR.Compat.QuestAPI:GetQuestObjectives(qID)
        if type(fetched) == "table" and #fetched > 0 then
            liveObjs = fetched
        end
    end

    local function pushLine(txt)
        if type(txt) == "string" and txt ~= "" and not seen[txt] then
            seen[txt] = true
            lines[#lines + 1] = txt
        end
    end

    if liveObjs then
        local indices = {}
        for _, n in ipairs(groupEntry.nodes or {}) do
            if type(n.objectiveIndices) == "table" then
                for _, oi in ipairs(n.objectiveIndices) do indices[oi] = true end
            elseif n.objectiveIndex then
                indices[n.objectiveIndex] = true
            end
        end
        for idx, o in ipairs(liveObjs) do
            if (next(indices) == nil or indices[idx]) and o and not o.finished and type(o.text) == "string" and o.text ~= "" then
                pushLine(o.text)
            end
        end
    end

    if #lines == 0 then
        for _, n in ipairs(groupEntry.nodes or {}) do
            if rec and rec.isDirectTurnin and not active and n.itemID then
                local lc = CR.Graph and CR.Graph.LiveCollapse
                local have = lc and lc.GetBagItemCount and lc:GetBagItemCount(n.itemID, snapshot) or 0
                local need = lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(n, rec) or 1
                local itemName = QueryItemNameCompat(n.itemID) or ("Item #" .. tostring(n.itemID))
                pushLine(string.format("%s (%d/%d)", itemName, have, need))
            else
                pushLine(ResolveLiveObjectiveText(n, active))
            end
        end
    end
    return lines
end

local function FormatPickupCueLines(nearbyPickups, mediumTermPickup, colored)
    local out = {}
    if nearbyPickups and type(nearbyPickups.pickups) == "table" and #nearbyPickups.pickups > 0 then
        for _, p in ipairs(nearbyPickups.pickups) do
            if p and p.name then
                local giverSuffix = (type(p.giverName) == "string" and p.giverName ~= "") and (" from " .. p.giverName) or ""
                out[#out + 1] = colored
                    and ("|cff66ddff! Pickup:|r " .. tostring(p.name) .. giverSuffix)
                    or ("! Pickup: " .. tostring(p.name) .. giverSuffix)
            end
        end
    elseif mediumTermPickup and mediumTermPickup.name then
        if mediumTermPickup.kind == "objective" then
            out[#out + 1] = colored
                and ("|cff66ddffOn the way:|r " .. tostring(mediumTermPickup.name))
                or ("On the way: " .. tostring(mediumTermPickup.name))
        elseif mediumTermPickup.kind == "turnin" then
            out[#out + 1] = colored
                and ("|cff66ddffOn way to ?:|r " .. tostring(mediumTermPickup.name))
                or ("On way to ?: " .. tostring(mediumTermPickup.name))
        else
            local giverSuffix = (type(mediumTermPickup.giverName) == "string" and mediumTermPickup.giverName ~= "") and (" from " .. mediumTermPickup.giverName) or ""
            out[#out + 1] = colored
                and ("|cff66ddffOn way to ! Pickup:|r " .. tostring(mediumTermPickup.name) .. giverSuffix)
                or ("On way to ! Pickup: " .. tostring(mediumTermPickup.name) .. giverSuffix)
        end
    end
    return out
end

function TrackerDock:FormatOverlayArrowLine(nearbyPickups, mediumTermPickup)
    local cues = FormatPickupCueLines(nearbyPickups, mediumTermPickup, false)
    return cues[1] and ("|cff66ddff" .. cues[1] .. "|r") or nil
end

function TrackerDock:BuildAreaGroupDisplay(plan, snapshot, areaRes, nearbyPickups, mediumTermPickup)
    local grouped = self:CollectOverlappingAreaQuests(plan, snapshot, areaRes)
    if not grouped then return nil end

    local graph = plan and plan.graph
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local areas = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.objectiveAreas
    if nearbyPickups == false then
        nearbyPickups = nil
    elseif nearbyPickups == nil then
        nearbyPickups = self:CollectNearbyAreaPickups(plan, snapshot, areaRes, areas)
    end
    if mediumTermPickup == false then
        mediumTermPickup = nil
    elseif not nearbyPickups and mediumTermPickup == nil then
        mediumTermPickup = self:FindMediumTermPickup(plan, snapshot, areas, areaRes)
    end

    local detailLines = {}
    local arrowLines = {}
    local anyObjLines = false

    for _, grp in ipairs(grouped.quests) do
        local rec = graph and graph.quests and grp.questID and graph.quests[grp.questID]
        local qName = (rec and rec.name) or ("Quest " .. tostring(grp.questID))
        local refNode = (grp.nodes and grp.nodes[1]) or { questID = grp.questID }
        local dTagCol = GetDungeonPrepTag(refNode, rec, plan, false)
        local dTagPlain = GetDungeonPrepTag(refNode, rec, plan, true)
        detailLines[#detailLines + 1] = "|cffffd200•|r " .. dTagCol .. qName
        arrowLines[#arrowLines + 1] = "• " .. dTagPlain .. qName

        local objLines = self:ResolveGroupedObjectivesForQuest(grp, graph, snapshot)
        for k = 1, math.min(#objLines, 3) do
            anyObjLines = true
            detailLines[#detailLines + 1] = "|cffdddddd  - " .. objLines[k] .. "|r"
        end
        if #objLines > 3 then
            detailLines[#detailLines + 1] = string.format("|cffaaaaaa  +%d more|r", #objLines - 3)
        end
    end

    for _, pLine in ipairs(FormatPickupCueLines(nearbyPickups, mediumTermPickup, true)) do
        detailLines[#detailLines + 1] = pLine
    end

    if not anyObjLines then
        local loc = first and first.locations and first.locations[1]
        local placePart = loc and QueryZoneName(loc.uiMapID)
        if placePart then
            detailLines[#detailLines + 1] = "Area: " .. placePart
        end
    end

    local count = #grouped.quests
    return {
        title = string.format("|cffffd200Area Objectives (%d quests):|r", count),
        cleanTitle = string.format("Area Objectives (%d quests)", count),
        details = table.concat(detailLines, "\n"),
        arrowSummary = table.concat(arrowLines, "\n"),
        questSet = grouped.questSet,
        nodeSet = grouped.nodeSet,
        questCount = count,
    }
end

function TrackerDock:BuildTrackerObjectiveDetails(first, plan, snapshot, areaRes, nearbyPickups, mediumTermPickup)
    if not first then return nil end
    local graph = plan and plan.graph
    if first.kind ~= "objective" then
        return self:ResolveLocationDetails(first, graph, snapshot)
    end
    local areas = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.objectiveAreas
    if nearbyPickups == false then
        nearbyPickups = nil
    elseif nearbyPickups == nil then
        nearbyPickups = self:CollectNearbyAreaPickups(plan, snapshot, areaRes, areas)
    end
    if mediumTermPickup == false then
        mediumTermPickup = nil
    elseif not nearbyPickups and mediumTermPickup == nil then
        mediumTermPickup = self:FindMediumTermPickup(plan, snapshot, areas, areaRes)
    end

    local lines = {}
    local rec = graph and graph.quests and first.questID and graph.quests[first.questID]
    local active = snapshot and snapshot.activeQuests and first.questID and snapshot.activeQuests[first.questID]
    if rec and rec.isDirectTurnin and not active then
        if type(rec.name) == "string" and rec.name ~= "" then
            lines[#lines + 1] = "|cffddddddFor: " .. rec.name .. "|r"
        end
        if first.itemID then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local have = lc and lc.GetBagItemCount and lc:GetBagItemCount(first.itemID, snapshot) or 0
            local need = lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(first, rec) or 1
            local itemName = QueryItemNameCompat(first.itemID) or ("Item #" .. tostring(first.itemID))
            lines[#lines + 1] = string.format("|cffdddddd- %s (%d/%d)|r", itemName, have, need)
        end
    else
        local lcDet = CR.Graph and CR.Graph.LiveCollapse
        local skillDetLine = nil
        if active and lcDet and lcDet.IsFinisherSkillMet then
            local skillOk, reqSkill = lcDet:IsFinisherSkillMet(rec, snapshot, active)
            if not skillOk and reqSkill and reqSkill.skillID then
                local haveSkill = (lcDet.GetPlayerSkillRank and lcDet:GetPlayerSkillRank(reqSkill, snapshot)) or 0
                local pLabel = reqSkill.skillName or tostring(reqSkill.skillID)
                local reqRank = reqSkill.rank or 20
                if haveSkill <= 0 then
                    skillDetLine = string.format("Train %s at trainer, then raise skill to %d (0/%d)", pLabel, reqRank, reqRank)
                else
                    skillDetLine = string.format("Raise %s skill to %d (%d/%d)", pLabel, reqRank, haveSkill, reqRank)
                end
            end
        end
        if skillDetLine then
            lines[#lines + 1] = "|cff66ee99- " .. skillDetLine .. "|r"
        end
        local objLines = self:ResolveGroupedObjectivesForQuest({ questID = first.questID, nodes = { first } }, graph, snapshot)
        for k = 1, math.min(#objLines, 4) do
            lines[#lines + 1] = "|cffdddddd- " .. objLines[k] .. "|r"
        end
    end

    if #lines == 0 then
        local placeDetails = self:ResolveLocationDetails(first, graph, snapshot)
        if placeDetails and placeDetails ~= "" then
            lines[#lines + 1] = placeDetails
        end
    end

    for _, pLine in ipairs(FormatPickupCueLines(nearbyPickups, mediumTermPickup, true)) do
        lines[#lines + 1] = pLine
    end

    return #lines > 0 and table.concat(lines, "\n") or nil
end

function TrackerDock:BuildArrowObjectiveText(first, plan, snapshot, areaRes, nearbyPickups, mediumTermPickup)
    if not first or first.kind ~= "objective" then
        return nil, nil, nil
    end
    local graph = plan and plan.graph
    local areas = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.objectiveAreas
    if nearbyPickups == false then
        nearbyPickups = nil
    elseif nearbyPickups == nil then
        nearbyPickups = self:CollectNearbyAreaPickups(plan, snapshot, areaRes, areas)
    end
    if mediumTermPickup == false then
        mediumTermPickup = nil
    elseif not nearbyPickups and mediumTermPickup == nil then
        mediumTermPickup = self:FindMediumTermPickup(plan, snapshot, areas, areaRes)
    end
    local overlayLine = self:FormatOverlayArrowLine(nearbyPickups, mediumTermPickup)

    local detailLines = {}
    local rec = graph and graph.quests and first.questID and graph.quests[first.questID]
    local active = snapshot and snapshot.activeQuests and first.questID and snapshot.activeQuests[first.questID]
    if rec and rec.isDirectTurnin and not active then
        if first.itemID then
            local lc = CR.Graph and CR.Graph.LiveCollapse
            local have = lc and lc.GetBagItemCount and lc:GetBagItemCount(first.itemID, snapshot) or 0
            local need = lc and lc.GetRequiredItemCount and lc:GetRequiredItemCount(first, rec) or 1
            local itemName = QueryItemNameCompat(first.itemID) or ("Item #" .. tostring(first.itemID))
            detailLines[#detailLines + 1] = string.format("|cffdddddd- %s (%d/%d)|r", itemName, have, need)
        end
    else
        local lcArr = CR.Graph and CR.Graph.LiveCollapse
        local skillArrLine = nil
        if active and lcArr and lcArr.IsFinisherSkillMet then
            local skillOk, reqSkill = lcArr:IsFinisherSkillMet(rec, snapshot, active)
            if not skillOk and reqSkill and reqSkill.skillID then
                local haveSkill = (lcArr.GetPlayerSkillRank and lcArr:GetPlayerSkillRank(reqSkill, snapshot)) or 0
                local pLabel = reqSkill.skillName or tostring(reqSkill.skillID)
                local reqRank = reqSkill.rank or 20
                if haveSkill <= 0 then
                    skillArrLine = string.format("Train %s at trainer, then raise skill to %d (0/%d)", pLabel, reqRank, reqRank)
                else
                    skillArrLine = string.format("Raise %s skill to %d (%d/%d)", pLabel, reqRank, haveSkill, reqRank)
                end
            end
        end
        if skillArrLine then
            detailLines[#detailLines + 1] = "|cff66ee99- " .. skillArrLine .. "|r"
        end
        local objLines = self:ResolveGroupedObjectivesForQuest({ questID = first.questID, nodes = { first } }, graph, snapshot)
        for k = 1, math.min(#objLines, 3) do
            detailLines[#detailLines + 1] = "|cffdddddd- " .. objLines[k] .. "|r"
        end
        if #objLines > 3 then
            detailLines[#detailLines + 1] = string.format("|cffaaaaaa+%d more|r", #objLines - 3)
        end
    end

    local grouped = self:CollectOverlappingAreaQuests(plan, snapshot, areaRes)
    local cleanTitle
    local subParts = {}
    if grouped then
        cleanTitle = string.format("Area Objectives (%d quests)", #grouped.quests)
        local primaryQ = grouped.quests and grouped.quests[1]
        local primaryName = (primaryQ and primaryQ.name)
            or (rec and rec.name)
            or (active and active.title)
            or nil
        if primaryName and primaryName ~= "" then
            subParts[#subParts + 1] = "|cffffd200" .. primaryName .. "|r"
        end
    else
        if rec and rec.isDirectTurnin and not active then
            cleanTitle = "Collect: " .. ((type(rec.name) == "string" and rec.name ~= "") and rec.name or ("Quest " .. tostring(first.questID)))
        else
            local title = self:FormatNodeLine(first, graph, snapshot, plan) or first.id
            cleanTitle = title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        end
    end
    for _, dl in ipairs(detailLines) do
        subParts[#subParts + 1] = dl
    end
    if overlayLine then
        subParts[#subParts + 1] = overlayLine
    end
    local subLine = (#subParts > 0) and table.concat(subParts, "\n") or nil
    local inAreaText = subLine and (cleanTitle .. "\n" .. subLine) or cleanTitle
    return cleanTitle, subLine, inAreaText
end

function TrackerDock:BuildPreviewLines(plan, journey, activeLegIdx, maxLines, excludeQuestSet)
    maxLines = maxLines or 3
    local graph = plan and plan.graph
    local nodes = (plan and plan.orderedNodes) or {}
    local legs = journey and journey.legs
    activeLegIdx = activeLegIdx or 1
    local hasMultiLeg = type(legs) == "table" and (#legs > 1 or (legs[1] and legs[1].kind ~= "walk"))

    -- Count remaining objective nodes per quest so collapsed lines show (N objectives)
    local objCountByQuest = {}
    for _, n in ipairs(nodes) do
        if n.kind == "objective" and n.questID then
            local weight = (n.objectiveIndices and #n.objectiveIndices) or 1
            objCountByQuest[n.questID] = (objCountByQuest[n.questID] or 0) + weight
        end
    end

    local preview = {}
    if type(legs) == "table" and activeLegIdx < #legs then
        for li = activeLegIdx + 1, #legs do
            local leg = legs[li]
            if leg and leg.kind ~= "walk" and #preview < maxLines then
                preview[#preview + 1] = "|cffffd200Travel:|r " .. (leg.label or "Follow route")
            end
        end
    end

    local startIdx = hasMultiLeg and 1 or 2
    local seenObjQuest = {}
    for i = startIdx, #nodes do
        if #preview >= maxLines then break end
        local n = nodes[i]
        if excludeQuestSet and n.kind == "objective" and n.questID and excludeQuestSet[n.questID] then
            -- Already collapsed into the grouped area objective header
        elseif n.kind == "objective" and n.questID then
            if not seenObjQuest[n.questID] then
                seenObjQuest[n.questID] = true
                local rec = graph and graph.quests and graph.quests[n.questID]
                local qName = (rec and rec.name) or ("Quest " .. tostring(n.questID))
                local cnt = objCountByQuest[n.questID] or 1
                if cnt > 1 then
                    local dTag = GetDungeonPrepTag(n, rec, plan, false)
                    preview[#preview + 1] = string.format("|cffffd200Objective:|r %s%s (%d objectives)", dTag, qName, cnt)
                else
                    preview[#preview + 1] = self:FormatNodeLine(n, graph, CR.lastSnapshot, plan)
                end
            end
        else
            preview[#preview + 1] = self:FormatNodeLine(n, graph, CR.lastSnapshot, plan)
        end
    end

    local out = {}
    for idx, line in ipairs(preview) do
        out[idx] = string.format("%d. %s", idx + 1, line)
    end
    return out
end

local function SetButtonEnabledState(btn, enabled)
    if not btn then return end
    if type(btn.SetEnabled) == "function" then
        btn:SetEnabled(enabled == true)
    elseif enabled and type(btn.Enable) == "function" then
        btn:Enable()
    elseif not enabled and type(btn.Disable) == "function" then
        btn:Disable()
    end
end

local function FormatCalcLabelText(pct)
    if pct >= 1 then
        return string.format("%d%%", pct)
    end
    return "..."
end

local function UpdateModeTextRightAnchor(self, f)
    if not f or not f.body or not f.modeText or not f.modeText.ClearAllPoints or not f.modeText.SetPoint then
        return
    end
    local showReturn = (f.returnBtn and f.returnBtn.IsShown and f.returnBtn:IsShown() == true) and true or false
    local showCalc = (self._calcActive == true) or (self._smartCalcActive == true)
    local showSkipped = (f.skippedBtn and f.skippedBtn.IsShown and f.skippedBtn:IsShown() == true) and true or false
    local rightOff = -10
    if showReturn and showCalc then
        rightOff = -122
    elseif showCalc then
        rightOff = -72
    elseif showReturn then
        rightOff = -58
    end
    local skippedW = showSkipped and ((f.skippedBtn.GetWidth and f.skippedBtn:GetWidth()) or 72) or 0
    if self._lastModeRightOff == rightOff and self._lastModeShowSkipped == showSkipped and self._lastModeSkippedW == skippedW then
        return
    end
    self._lastModeRightOff = rightOff
    self._lastModeShowSkipped = showSkipped
    self._lastModeSkippedW = skippedW
    local modeRightOff = rightOff
    if showSkipped and f.skippedBtn then
        if f.skippedBtn.ClearAllPoints then f.skippedBtn:ClearAllPoints() end
        if f.skippedBtn.SetPoint then
            f.skippedBtn:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", rightOff, -4)
        end
        modeRightOff = rightOff - skippedW - 4
    end
    f.modeText:ClearAllPoints()
    f.modeText:SetPoint("TOPLEFT", f.body, "TOPLEFT", 10, -6)
    f.modeText:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", modeRightOff, -6)
end

local function UpdateCalcIndicatorAnchor(self, f, cf)
    if not cf or not f or not f.body then return end
    local returnShown = (f.returnBtn and f.returnBtn.IsShown and f.returnBtn:IsShown() == true) and true or false
    if self._calcAnchorReturnShown == returnShown then return end
    self._calcAnchorReturnShown = returnShown
    if cf.ClearAllPoints then cf:ClearAllPoints() end
    if cf.SetPoint then
        if returnShown and f.returnBtn then
            cf:SetPoint("RIGHT", f.returnBtn, "LEFT", -4, 0)
        else
            cf:SetPoint("TOPRIGHT", f.body, "TOPRIGHT", -6, -4)
        end
    end
end

local CALC_TWO_PI = 2 * math.pi

local function OnCalcSpinnerUpdate(cf, elapsed)
    local dt = math.min(0.05, math.max(0.001, tonumber(elapsed) or 0.016))
    cf._spinPhase = ((cf._spinPhase or 0) + dt * 3.1) % CALC_TWO_PI
    local vel = 4.6 + 1.6 * math.sin(cf._spinPhase)
    cf._spinAngle = ((cf._spinAngle or 0) + dt * vel) % CALC_TWO_PI
    if cf.spinner and type(cf.spinner.SetRotation) == "function" then
        cf.spinner:SetRotation(-cf._spinAngle)
    end
end

local function RefreshCalcIndicator(self)
    local f = self.frame
    if not f then return end
    local cf = f.calcFrame
    local isActive = (self._calcActive == true) or (self._smartCalcActive == true)
    UpdateModeTextRightAnchor(self, f)
    if not cf then return end
    if isActive then
        UpdateCalcIndicatorAnchor(self, f, cf)
        if cf._crAlpha ~= 1 then
            if cf.SetAlpha then cf:SetAlpha(1) end
            cf._crAlpha = 1
        end
        local prog = self._calcActive and (self._calcProgress or 0) or (self._smartCalcProgress or 0)
        local pct = math.max(0, math.min(100, math.floor(prog * 100 + 0.5)))
        local txt = FormatCalcLabelText(pct)
        if cf.label and cf.label.SetText and cf._lastLabelText ~= txt then
            cf._lastLabelText = txt
            cf.label:SetText(txt)
        end
        if not cf._crSpinHooked and type(cf.SetScript) == "function" then
            cf:SetScript("OnUpdate", OnCalcSpinnerUpdate)
            cf._crSpinHooked = true
        end
    else
        if cf._crAlpha ~= 0 then
            if cf.SetAlpha then cf:SetAlpha(0) end
            cf._crAlpha = 0
        end
        cf._lastLabelText = nil
        if cf.label and cf.label.SetText then
            cf.label:SetText("")
        end
        if cf._crSpinHooked and type(cf.SetScript) == "function" then
            cf:SetScript("OnUpdate", nil)
            cf._crSpinHooked = false
        end
    end
end

function TrackerDock:SetCalculatingState(active, progress, stageLabel)
    self._calcActive = (active == true)
    self._calcProgress = math.max(0, math.min(1, tonumber(progress) or 0))
    self._calcStage = stageLabel
    if active == true then
        self:EnsureFrame()
    end
    RefreshCalcIndicator(self)
end

function TrackerDock:SetSmartCalculatingState(active, progress)
    local nextActive = (active == true)
    local nextProg = math.max(0, math.min(1, tonumber(progress) or 0))
    if self._smartCalcActive == nextActive and (not nextActive or math.abs((self._smartCalcProgress or 0) - nextProg) < 0.01) then
        return
    end
    self._smartCalcActive = nextActive
    self._smartCalcProgress = nextProg
    if nextActive then
        self:EnsureFrame()
    end
    RefreshCalcIndicator(self)
end

local function GetCombinedWarningText(plan)
    local parts = {}
    if plan and plan.timedQuestAlert and plan.timedQuestAlert ~= "" then
        parts[#parts + 1] = plan.timedQuestAlert
    end
    if plan and plan.logWarning and plan.logWarning ~= "" then
        parts[#parts + 1] = plan.logWarning
    end
    if plan and plan.eliteWarning and plan.eliteWarning ~= "" then
        parts[#parts + 1] = plan.eliteWarning
    end
    if #parts > 0 then
        return table.concat(parts, "\n")
    end
    return nil
end

local function ComputeDockBodyHeight(f, dirStr, tipStr, plan)
    local warnStr = GetCombinedWarningText(plan)
    local h = 36
        + ((f.modeText and f.modeText.GetStringHeight and f.modeText:GetStringHeight()) or 12) + 4
        + ((f.stepText and f.stepText.GetStringHeight and f.stepText:GetStringHeight()) or 16) + 4
        + (dirStr and dirStr ~= "" and (((f.dirText and f.dirText.GetStringHeight and f.dirText:GetStringHeight()) or 12) + 4) or 0)
        + (tipStr and tipStr ~= "" and (((f.tipText and f.tipText.GetStringHeight and f.tipText:GetStringHeight()) or 12) + 4) or 0)
        + ((f.subText and f.subText.GetStringHeight and f.subText:GetStringHeight()) or 14) + 8
        + (warnStr and (((f.warnText and f.warnText.GetStringHeight and f.warnText:GetStringHeight()) or 14) + 6) or 0)
    return math.max(80, math.ceil(h))
end

function TrackerDock:RefreshObjectiveDetailsOnly(plan, snapshot)
    local f = self.frame
    if not f or (f.IsShown and f:IsShown() ~= true) then
        return false
    end
    local collapsed = CR.Config and CR.Config.Get and CR.Config:Get("trackerDockCollapsed")
    if collapsed then
        return false
    end
    plan = plan or CR.currentPlan
    snapshot = snapshot or CR.lastSnapshot
    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    local inTravel = CR.Navigation and CR.Navigation.MapLines and CR.Navigation.MapLines.isTravelPhase
    if not first or first.kind ~= "objective" or inTravel then
        return false
    end

    local graph = plan and plan.graph
    local primaryLine, dirStr
    local passNearby, passMedium = nil, nil
    if CR._lastPickupScanPlan == plan and CR._lastPickupScanFirstId == first.id then
        passNearby = CR.lastNearbyPickups or false
        passMedium = CR.lastMediumTermPickup or false
    end
    local groupDisplay = self:BuildAreaGroupDisplay(plan, snapshot, CR.lastAreaRes, passNearby, passMedium)
    if groupDisplay then
        primaryLine = groupDisplay.title
        dirStr = groupDisplay.details
    else
        primaryLine = self:FormatNodeLine(first, graph, snapshot, plan)
        dirStr = self:BuildTrackerObjectiveDetails(first, plan, snapshot, CR.lastAreaRes, passNearby, passMedium)
    end
    dirStr = self:FilterRedundantDetail(primaryLine, dirStr)

    local changed = false
    if f.stepText and f.stepText.SetText and self._lastObjStepText ~= primaryLine then
        self._lastObjStepText = primaryLine
        f.stepText:SetText(primaryLine)
        changed = true
    end
    if f.dirText and f.dirText.SetText then
        local normDir = (dirStr and dirStr ~= "") and dirStr or ""
        if self._lastObjDirText ~= normDir then
            self._lastObjDirText = normDir
            f.dirText:SetText(normDir)
            if normDir ~= "" then
                if f.dirText.Show then f.dirText:Show() end
            else
                if f.dirText.Hide then f.dirText:Hide() end
            end
            changed = true
        end
    end
    if not changed then
        return false
    end

    local tipStr = self:ResolveQuestTip(first)
    local newH = ComputeDockBodyHeight(f, dirStr, tipStr, plan)
    if newH ~= self._lastDockHeight then
        if _G.InCombatLockdown and _G.InCombatLockdown() == true then
            self._pendingCombatHeight = newH
            self._pendingRelayout = true
        else
            self._lastDockHeight = newH
            if f.SetHeight then f:SetHeight(newH) end
            self:Relayout()
        end
    end
    return true
end

function TrackerDock:UpdateAutoToggleButton()
    local f = self.frame
    if not f or not f.autoToggleBtn or not f.autoToggleBtn.SetText then return end
    local isOn = not (CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled())
    f.autoToggleBtn:SetText(isOn and "|cff55ee66On|r" or "|cffbbbbbbOff|r")
end

function TrackerDock:Refresh(plan, journey, activeLegIdx)
    local prof = CR.Profiler
    local t0, m0 = prof and prof:Begin("TrackerDock:Refresh")
    local f = self:EnsureFrame()
    if not f then
        if prof and t0 then prof:End("TrackerDock:Refresh", t0, m0) end
        return
    end

    plan = plan or CR.currentPlan
    local nodes = (plan and plan.orderedNodes) or {}
    local skipped = CR.Config and CR.Config.GetSkippedSteps and CR.Config:GetSkippedSteps() or {}
    local skippedCount = #skipped

    SetButtonEnabledState(f.prevBtn, skippedCount > 0)
    SetButtonEnabledState(f.nextBtn, #nodes >= 1)
    self:UpdateAutoToggleButton()

    local isAutoOff = (CR.Config and CR.Config.IsAutoEnabled and not CR.Config:IsAutoEnabled()) == true
    local mode = CR.Config and CR.Config.Get and CR.Config:Get("mode") or "auto"
    local preset = CR.Config and CR.Config.Get and CR.Config:Get("autoPreset") or "leveling"
    local collapsed = CR.Config and CR.Config.Get and CR.Config:Get("trackerDockCollapsed")
    local modeStr = FormatModeLabel()
    if f.skippedBtn then
        if skippedCount > 0 and not collapsed then
            if f.skippedBtn.label and f.skippedBtn.label.SetText then
                f.skippedBtn.label:SetText(string.format("|cffcccccc(%d skipped)|r", skippedCount))
            end
            if f.skippedBtn.SetWidth then
                local w = (f.skippedBtn.label and f.skippedBtn.label.GetStringWidth and f.skippedBtn.label:GetStringWidth()) or 72
                f.skippedBtn:SetWidth(math.max(66, math.min(96, w + 8)))
            end
            if f.skippedBtn.Show then f.skippedBtn:Show() end
        elseif f.skippedBtn.Hide then
            f.skippedBtn:Hide()
        end
    elseif skippedCount > 0 then
        modeStr = modeStr .. string.format(" |cffaaaaaa(%d skipped)|r", skippedCount)
    end
    f.modeText:SetText(modeStr)
    if f.returnBtn then
        local prefZoneID = (CR.Config and CR.Config.GetPreferredStartZone and CR.Config:GetPreferredStartZone()) or nil
        local showReturn = (not collapsed) and (not isAutoOff) and (mode == "target" or mode == "dungeon_prep" or (mode == "auto" and (preset == "turnins" or prefZoneID ~= nil)))
        if f.returnBtn.SetText then
            f.returnBtn:SetText("Auto")
        end
        f.returnBtn:SetShown(showReturn)
        if f.calcFrame and (self._calcActive or self._smartCalcActive) then
            UpdateCalcIndicatorAnchor(self, f, f.calcFrame)
        end
        UpdateModeTextRightAnchor(self, f)
    else
        UpdateModeTextRightAnchor(self, f)
    end
    if f.collapseBtn then
        if type(f.collapseBtn.SetCollapsed) == "function" then
            f.collapseBtn:SetCollapsed(collapsed == true)
        elseif type(f.collapseBtn.SetText) == "function" then
            f.collapseBtn:SetText(collapsed and "+" or "-")
        end
    end

    if collapsed then
        if f.body then f.body:Hide() end
        if f.skippedBtn and f.skippedBtn.Hide then f.skippedBtn:Hide() end
        f.stepText:Hide()
        if f.dirText then f.dirText:Hide() end
        if f.tipText then f.tipText:Hide() end
        f.subText:Hide()
        f.warnText:Hide()
        if _G.InCombatLockdown and _G.InCombatLockdown() == true then
            self._pendingCombatHeight = 25
            self._pendingRelayout = true
        else
            f:SetHeight(25)
            f:Show()
            self:Relayout()
        end
        if prof and t0 then prof:End("TrackerDock:Refresh", t0, m0) end
        return
    end

    if f.body then f.body:Show() end
    f.stepText:Show()
    f.subText:Show()

    local graph = plan and plan.graph
    local first = nodes[1]
    activeLegIdx = activeLegIdx or CR.activeLegIdx or 1
    local legs = journey and journey.legs
    local activeLeg = legs and legs[activeLegIdx]
    local isTravelPhase = activeLeg and ((legs and #legs > 1) or activeLeg.kind ~= "walk")

    local primaryLine
    local dirStr
    local tipStr
    local excludePreviewQuests = nil
    self._emptyDungeonState = nil
    if isTravelPhase then
        primaryLine = "|cffffd200Travel:|r " .. (activeLeg.label or "Follow route")
        if self:ShouldShowTravelPlace(activeLeg) then
            dirStr = self:FormatPosPlace(activeLeg.to)
            if dirStr then dirStr = "To: " .. dirStr end
        else
            dirStr = nil
        end
    else
        if not first and isAutoOff then
            primaryLine = "|cffbbbbbbClick any quest or map pin to route|r"
            dirStr = nil
        elseif not first and mode == "auto" and preset == "turnins" then
            primaryLine = "|cffffd200All completed quests turned in!|r"
            dirStr = nil
        elseif not first and mode == "dungeon_prep" then
            local completedName = (plan and plan.completedDungeonName)
                or (CR.Config and CR.Config.charDb and CR.Config.charDb.lastCompletedDungeonName)
            local drb = CR.UI and CR.UI.DungeonRecommendBar
            local suggested = (drb and drb.FindNextSuggestedDungeon)
                and drb:FindNextSuggestedDungeon(CR.lastSnapshot, graph, true)
                or nil
            self._emptyDungeonState = {
                suggested = suggested,
                completedName = completedName,
            }
            primaryLine = completedName
                and ("|cff55ee66" .. tostring(completedName) .. " quests complete!|r")
                or "|cffffd200No dungeon selected|r"
            dirStr = suggested
                and string.format("Suggested: %s (%d-%d)", tostring(suggested.name), suggested.minLevel or 1, suggested.maxLevel or 60)
                or nil
        else
            local passNearby, passMedium = nil, nil
            if first and CR._lastPickupScanPlan == plan and CR._lastPickupScanFirstId == first.id then
                passNearby = CR.lastNearbyPickups or false
                passMedium = CR.lastMediumTermPickup or false
            end
            local groupDisplay = first and first.kind == "objective"
                and self:BuildAreaGroupDisplay(plan, CR.lastSnapshot, CR.lastAreaRes, passNearby, passMedium)
                or nil
            if groupDisplay then
                primaryLine = groupDisplay.title
                dirStr = groupDisplay.details
                tipStr = first and self:ResolveQuestTip(first) or nil
                excludePreviewQuests = groupDisplay.questSet
            else
                primaryLine = self:FormatNodeLine(first, graph, CR.lastSnapshot, plan)
                if first and first.kind == "objective" then
                    dirStr = self:BuildTrackerObjectiveDetails(first, plan, CR.lastSnapshot, CR.lastAreaRes, passNearby, passMedium)
                else
                    dirStr = first and self:ResolveLocationDetails(first, graph, CR.lastSnapshot) or nil
                    if first and (first.kind == "pickup" or first.kind == "turnin") and CR.lastMediumTermPickup then
                        local mtpLines = FormatPickupCueLines(nil, CR.lastMediumTermPickup, true)
                        if mtpLines[1] then
                            dirStr = (dirStr and dirStr ~= "") and (dirStr .. "\n" .. mtpLines[1]) or mtpLines[1]
                        end
                    end
                end
                tipStr = first and self:ResolveQuestTip(first) or nil
            end
        end
    end
    f.stepText:SetText(primaryLine)
    dirStr = self:FilterRedundantDetail(primaryLine, dirStr)
    self._lastObjStepText = primaryLine
    self._lastObjDirText = (dirStr and dirStr ~= "") and dirStr or ""

    if f.dirText then
        if dirStr and dirStr ~= "" then
            f.dirText:SetText(dirStr)
            f.dirText:Show()
        else
            f.dirText:SetText("")
            f.dirText:Hide()
        end
    end

    local tipAnchor = (dirStr and dirStr ~= "" and f.dirText) or f.stepText
    if f.tipText then
        if tipStr and tipStr ~= "" then
            if f.tipText.ClearAllPoints then
                f.tipText:ClearAllPoints()
                f.tipText:SetPoint("TOPLEFT", tipAnchor, "BOTTOMLEFT", 0, -2)
                f.tipText:SetPoint("TOPRIGHT", tipAnchor, "BOTTOMRIGHT", 0, -2)
            end
            f.tipText:SetText("|cffffd200Tip:|r " .. tipStr)
            f.tipText:Show()
        else
            f.tipText:SetText("")
            f.tipText:Hide()
        end
    end

    local subAnchor = (tipStr and tipStr ~= "" and f.tipText) or tipAnchor
    if f.subText.ClearAllPoints then
        f.subText:ClearAllPoints()
        f.subText:SetPoint("TOPLEFT", subAnchor, "BOTTOMLEFT", 0, -5)
        f.subText:SetPoint("TOPRIGHT", subAnchor, "BOTTOMRIGHT", 0, -5)
    end

    local preview = self:BuildPreviewLines(plan, journey, activeLegIdx, 3, excludePreviewQuests)
    if #preview > 0 then
        f.subText:SetText(table.concat(preview, "\n"))
    elseif not first and mode == "auto" and preset == "turnins" then
        f.subText:SetText("Click 'Auto' to resume")
    elseif self._emptyDungeonState then
        f.subText:SetText("|cff55ee66Click to select new dungeon|r")
    else
        f.subText:SetText(first and "Final step in queue" or "Click gear icon for Modes & Dungeons")
    end

    local warnStr = GetCombinedWarningText(plan)
    if warnStr then
        f.warnText:SetText(warnStr)
        f.warnText:Show()
    else
        f.warnText:SetText("")
        f.warnText:Hide()
    end

    local newH = ComputeDockBodyHeight(f, dirStr, tipStr, plan)
    self._lastCollapsedState = (collapsed == true)
    local inCombat = (_G.InCombatLockdown and _G.InCombatLockdown() == true) or false
    if inCombat then
        self._pendingCombatHeight = newH
        self._pendingRelayout = true
    else
        self._lastDockHeight = newH
        f:SetHeight(newH)
        f:Show()
    end
    if CR.UI and CR.UI.InfoPopups and CR.UI.InfoPopups.routeFrame
        and CR.UI.InfoPopups.routeFrame.IsShown and CR.UI.InfoPopups.routeFrame:IsShown()
    then
        CR.UI.InfoPopups:RefreshRouteOverview()
    end
    if not inCombat then
        self:Relayout()
    end
    if prof and t0 then prof:End("TrackerDock:Refresh", t0, m0) end
end
