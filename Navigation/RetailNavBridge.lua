-- Retail multi-modal travel bridge wrapping bundled LibAPRNavigation-1.0 (profile = "retail").
-- Unlocks Druid Dreamwalk/Emerald Dreamway, Mage/M+ Teleports, Toys, Dalaran/Garrison HS, and exact
-- portal-room coordinates, with Blizzard GetNextWaypointText transit hints as seamless fallback.
local _, CR = ...
CR = CR or _G.ChronoRoute

local RetailNavBridge = {}
CR.Navigation = CR.Navigation or {}
CR.Navigation.RetailNavBridge = RetailNavBridge

RetailNavBridge.EDGE_CACHE_TTL_SEC = 20.0
RetailNavBridge.ROUTE_CACHE_TTL_SEC = 10.0
RetailNavBridge.MAX_ROUTE_CACHE = 48
RetailNavBridge.SEARCH_BUDGET_MS = 12.0
RetailNavBridge.SEARCH_MAX_OPS = 60000
RetailNavBridge.LONG_QUERY_YARDS = 1200

RetailNavBridge._mapInfoCache = {}
RetailNavBridge._routeCache = {}
RetailNavBridge._routeCacheOrder = {}
RetailNavBridge._edgeCache = nil
RetailNavBridge._edgeCacheKey = nil
RetailNavBridge._edgeCacheAt = -999

local function GetNowSec()
    if type(_G.GetTime) == "function" then
        local ok, t = pcall(_G.GetTime)
        if ok and type(t) == "number" then return t end
    end
    return 0
end

local function ClockMs()
    if type(_G.debugprofilestop) == "function" then
        local ok, ms = pcall(_G.debugprofilestop)
        if ok and type(ms) == "number" then return ms end
    end
    return GetNowSec() * 1000
end

local function SafeNumber(v)
    if type(v) ~= "number" or v ~= v or math.abs(v) == math.huge then return false end
    return true
end

local function GetCachedMapInfo(mapID)
    if type(mapID) ~= "number" or mapID <= 0 then return nil end
    if RetailNavBridge._mapInfoCache[mapID] ~= nil then
        local c = RetailNavBridge._mapInfoCache[mapID]
        return (c ~= false) and c or nil
    end
    local info = nil
    if _G.C_Map and type(_G.C_Map.GetMapInfo) == "function" then
        local ok, res = pcall(_G.C_Map.GetMapInfo, mapID)
        if ok and type(res) == "table" then
            info = res
        end
    end
    RetailNavBridge._mapInfoCache[mapID] = info or false
    return info
end

local function ConvertMapToWorld(uiMapID, nx, ny)
    if type(uiMapID) ~= "number" or not SafeNumber(nx) or not SafeNumber(ny) then return nil end
    if _G.C_Map and type(_G.C_Map.GetWorldPosFromMapPos) == "function" then
        local vec = (type(_G.CreateVector2D) == "function") and _G.CreateVector2D(nx, ny) or { x = nx, y = ny }
        local ok, contID, wp = pcall(_G.C_Map.GetWorldPosFromMapPos, uiMapID, vec)
        if ok and type(contID) == "number" and wp and SafeNumber(wp.x) and SafeNumber(wp.y) then
            return contID, wp.x, wp.y
        end
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if net and net.ToWorldPos then
        local w = net:ToWorldPos({ uiMapID = uiMapID, mapX = nx * 100, mapY = ny * 100, coordSpace = "map" })
        if w and SafeNumber(w.x) and SafeNumber(w.y) then
            return w.instanceID or 1, w.x, w.y
        end
    end
    return nil
end

local function ConvertWorldToMap(instanceID, wx, wy, hintMapID)
    if not SafeNumber(instanceID) or not SafeNumber(wx) or not SafeNumber(wy) then return nil end
    if _G.C_Map and type(_G.C_Map.GetMapPosFromWorldPos) == "function" then
        local pos = (type(_G.CreateVector2D) == "function") and _G.CreateVector2D(wx, wy) or { x = wx, y = wy }
        local ok, mID, mp = pcall(_G.C_Map.GetMapPosFromWorldPos, instanceID, pos, hintMapID)
        if ok and type(mID) == "number" and mID > 0 and mp and SafeNumber(mp.x) and SafeNumber(mp.y) then
            return mID, mp.x, mp.y
        end
    end
    return hintMapID, nil, nil
end

local function BuildEnvironment()
    local function getSnap() return CR.lastSnapshot or {} end
    return {
        clock = ClockMs,
        getLocale = function()
            if type(_G.GetLocale) == "function" then
                local ok, loc = pcall(_G.GetLocale)
                if ok and type(loc) == "string" then return loc end
            end
            return "enUS"
        end,
        getCharacter = function()
            local s = getSnap()
            local pos = s.position
            return {
                faction = s.faction or (_G.UnitFactionGroup and _G.UnitFactionGroup("player")) or "Alliance",
                class = s.classFile or s.class or (select(2, _G.UnitClass and _G.UnitClass("player") or nil)),
                race = s.raceFile or s.race or (select(2, _G.UnitRace and _G.UnitRace("player") or nil)),
                level = tonumber(s.level) or (_G.UnitLevel and tonumber(_G.UnitLevel("player"))) or 1,
                mapID = (pos and pos.uiMapID) or (_G.C_Map and _G.C_Map.GetBestMapForUnit and _G.C_Map.GetBestMapForUnit("player")) or nil,
                inGroup = s.inGroup == true,
            }
        end,
        getCurrentMapID = function()
            local s = getSnap()
            if s.position and type(s.position.uiMapID) == "number" then return s.position.uiMapID end
            if _G.C_Map and type(_G.C_Map.GetBestMapForUnit) == "function" then
                local ok, m = pcall(_G.C_Map.GetBestMapForUnit, "player")
                if ok and type(m) == "number" then return m end
            end
            return nil
        end,
        getMapInfo = GetCachedMapInfo,
        mapToWorld = ConvertMapToWorld,
        worldToMap = ConvertWorldToMap,
        getAreaName = function(areaID)
            if _G.C_Map and type(_G.C_Map.GetAreaInfo) == "function" and type(areaID) == "number" then
                local ok, n = pcall(_G.C_Map.GetAreaInfo, areaID)
                if ok and type(n) == "string" then return n end
            end
            return nil
        end,
        isSpellKnown = function(spellID)
            local s = getSnap()
            if type(s.knownSpells) == "table" and s.knownSpells[spellID] ~= nil then
                return s.knownSpells[spellID] == true
            end
            if _G.C_SpellBook and type(_G.C_SpellBook.IsSpellKnown) == "function" then
                local ok, k = pcall(_G.C_SpellBook.IsSpellKnown, spellID)
                if ok then return k == true end
            end
            if type(_G.IsSpellKnown) == "function" then
                local ok, k = pcall(_G.IsSpellKnown, spellID)
                if ok then return k == true end
            end
            if type(_G.IsPlayerSpell) == "function" then
                local ok, k = pcall(_G.IsPlayerSpell, spellID)
                if ok then return k == true end
            end
            return false
        end,
        hasToy = function(itemID)
            if type(_G.PlayerHasToy) == "function" then
                local ok, h = pcall(_G.PlayerHasToy, itemID)
                if ok then return h == true end
            end
            return false
        end,
        getItemCount = function(itemID)
            if _G.C_Item and type(_G.C_Item.GetItemCount) == "function" then
                local ok, c = pcall(_G.C_Item.GetItemCount, itemID)
                if ok and type(c) == "number" then return c end
            elseif type(_G.GetItemCount) == "function" then
                local ok, c = pcall(_G.GetItemCount, itemID)
                if ok and type(c) == "number" then return c end
            end
            return 0
        end,
        isQuestCompleted = function(qID)
            local qapi = CR.Compat and CR.Compat.QuestAPI
            if qapi and qapi.IsQuestCompleted then
                return qapi:IsQuestCompleted(qID) == true
            end
            if _G.C_QuestLog and type(_G.C_QuestLog.IsQuestFlaggedCompleted) == "function" then
                local ok, d = pcall(_G.C_QuestLog.IsQuestFlaggedCompleted, qID)
                if ok then return d == true end
            end
            return false
        end,
        isQuestActive = function(qID)
            local s = getSnap()
            return type(s.activeQuests) == "table" and s.activeQuests[qID] ~= nil
        end,
        isAchievementCompleted = function(achID)
            if type(_G.GetAchievementInfo) == "function" then
                local ok, _, _, _, completed = pcall(_G.GetAchievementInfo, achID)
                if ok then return completed == true end
            end
            return false
        end,
        getReputationStanding = function(factionID)
            local s = getSnap()
            if type(s.reputations) == "table" and s.reputations[factionID] ~= nil then
                return s.reputations[factionID]
            end
            return nil
        end,
        getActionUsability = function(kind, id)
            local s = getSnap()
            if kind == "spell" then
                local known = (type(s.knownSpells) == "table" and s.knownSpells[id] == true)
                if not known and _G.IsPlayerSpell then
                    local ok, k = pcall(_G.IsPlayerSpell, id)
                    known = (ok and k == true)
                end
                if not known then return false, "unknown" end
                if _G.C_Spell and type(_G.C_Spell.GetSpellCooldown) == "function" then
                    local ok, cd = pcall(_G.C_Spell.GetSpellCooldown, id)
                    if ok and type(cd) == "table" and (cd.duration or 0) > 1.5 and (cd.startTime or 0) > 0 then
                        local rem = (cd.startTime + cd.duration) - GetNowSec()
                        if rem > 0 then return false, "cooldown" end
                    end
                end
                return true
            elseif kind == "item" then
                if id == 6948 then
                    return s.hearthReady == true
                end
                if type(s.readyTeleportItems) == "table" and s.readyTeleportItems[id] ~= nil then
                    return s.readyTeleportItems[id] == true
                end
                local owned = false
                if type(_G.PlayerHasToy) == "function" then
                    local okT, h = pcall(_G.PlayerHasToy, id)
                    if okT and h == true then owned = true end
                end
                if not owned and _G.C_Item and type(_G.C_Item.GetItemCount) == "function" then
                    local okC, c = pcall(_G.C_Item.GetItemCount, id)
                    if okC and type(c) == "number" and c > 0 then owned = true end
                end
                if not owned then return false, "missing" end
                if _G.C_Item and type(_G.C_Item.GetItemCooldown) == "function" then
                    local ok, st, dur = pcall(_G.C_Item.GetItemCooldown, id)
                    if ok and type(dur) == "number" and dur > 1.5 and (st or 0) > 0 then
                        if ((st + dur) - GetNowSec()) > 0 then return false, "cooldown" end
                    end
                end
                return true
            end
            return false, "unsupported"
        end,
        getActionUsabilityIgnoringCooldown = function(kind, id)
            local s = getSnap()
            if kind == "spell" then
                if type(s.knownSpells) == "table" and s.knownSpells[id] ~= nil then
                    return s.knownSpells[id] == true
                end
                if type(_G.IsPlayerSpell) == "function" then
                    local ok, k = pcall(_G.IsPlayerSpell, id)
                    if ok then return k == true end
                end
                return false
            elseif kind == "item" then
                if id == 6948 then return true end
                if type(_G.PlayerHasToy) == "function" then
                    local okT, h = pcall(_G.PlayerHasToy, id)
                    if okT and h == true then return true end
                end
                if _G.C_Item and type(_G.C_Item.GetItemCount) == "function" then
                    local okC, c = pcall(_G.C_Item.GetItemCount, id)
                    if okC and type(c) == "number" and c > 0 then return true end
                end
                return false
            end
            return false
        end,
        getSpellName = function(spellID)
            if _G.C_Spell and type(_G.C_Spell.GetSpellInfo) == "function" then
                local ok, info = pcall(_G.C_Spell.GetSpellInfo, spellID)
                if ok and type(info) == "table" and info.name then return info.name end
            elseif type(_G.GetSpellInfo) == "function" then
                local ok, name = pcall(_G.GetSpellInfo, spellID)
                if ok and type(name) == "string" then return name end
            end
            return "Spell " .. tostring(spellID)
        end,
        getItemName = function(itemID)
            if _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
                local ok, n = pcall(_G.C_Item.GetItemNameByID, itemID)
                if ok and type(n) == "string" then return n end
            elseif type(_G.GetItemInfo) == "function" then
                local ok, n = pcall(_G.GetItemInfo, itemID)
                if ok and type(n) == "string" then return n end
            end
            return "Item " .. tostring(itemID)
        end,
        getItemSpellID = function(itemID)
            if _G.C_Item and type(_G.C_Item.GetItemSpell) == "function" then
                local ok, _, spID = pcall(_G.C_Item.GetItemSpell, itemID)
                if ok and type(spID) == "number" then return spID end
            elseif type(_G.GetItemSpell) == "function" then
                local ok, _, spID = pcall(_G.GetItemSpell, itemID)
                if ok and type(spID) == "number" then return spID end
            end
            return nil
        end,
        getDynamicPosition = function(key)
            local s = getSnap()
            if key == "player" then
                local p = s.position
                if not p then return nil end
                if p.coordSpace == "map" and p.uiMapID and SafeNumber(p.mapX or p.x) and SafeNumber(p.mapY or p.y) then
                    return {
                        space = "map",
                        uiMapID = p.uiMapID,
                        x = (p.mapX or p.x) > 1 and ((p.mapX or p.x) / 100) or (p.mapX or p.x),
                        y = (p.mapY or p.y) > 1 and ((p.mapY or p.y) / 100) or (p.mapY or p.y),
                    }
                end
                if SafeNumber(p.x) and SafeNumber(p.y) then
                    return { space = "world", instanceID = p.instanceID or 0, x = p.x, y = p.y, uiMapID = p.uiMapID }
                end
            elseif key == "bind" then
                local bp = s.hearthBindPos
                if bp and bp.uiMapID and SafeNumber(bp.mapX or bp.x) and SafeNumber(bp.mapY or bp.y) then
                    local nx = (bp.mapX or bp.x) > 1 and ((bp.mapX or bp.x) / 100) or (bp.mapX or bp.x)
                    local ny = (bp.mapY or bp.y) > 1 and ((bp.mapY or bp.y) / 100) or (bp.mapY or bp.y)
                    return { space = "map", uiMapID = bp.uiMapID, x = nx, y = ny }
                end
            end
            return nil
        end,
    }
end

function RetailNavBridge:GetNavInstance()
    if self._navOverride then return self._navOverride end
    if self._navInstance then return self._navInstance end
    if not _G.LibStub then return nil end
    local ok, lib = pcall(_G.LibStub, "LibAPRNavigation-1.0", true)
    if not ok or not lib or type(lib.New) ~= "function" then
        return nil
    end
    local okNew, inst = pcall(lib.New, lib, {
        profile = "retail",
        environment = BuildEnvironment(),
    })
    if not okNew or not inst then
        return nil
    end
    self._navInstance = inst
    return inst
end

function RetailNavBridge:InvalidateCaches()
    self._edgeCache = nil
    self._edgeCacheKey = nil
    self._edgeCacheAt = -999
    self._routeCache = {}
    self._routeCacheOrder = {}
end

local function ComputeEdgeCacheKey(snapshot)
    snapshot = snapshot or {}
    local hs = snapshot.hearthReady and "H1" or "H0"
    local spCount = 0
    if type(snapshot.knownSpells) == "table" then
        for _, v in pairs(snapshot.knownSpells) do if v then spCount = spCount + 1 end end
    end
    local itCount = 0
    if type(snapshot.readyTeleportItems) == "table" then
        for _, v in pairs(snapshot.readyTeleportItems) do if v then itCount = itCount + 1 end end
    end
    return string.format("%s|%s|%s|%s|%d|%d",
        tostring(snapshot.faction or ""),
        tostring(snapshot.classFile or ""),
        tostring(snapshot.level or 1),
        hs, spCount, itCount)
end

function RetailNavBridge:GetBuiltEdges(nav, snapshot)
    local now = GetNowSec()
    local key = ComputeEdgeCacheKey(snapshot)
    if self._edgeCache and self._edgeCacheKey == key and (now - (self._edgeCacheAt or 0)) < self.EDGE_CACHE_TTL_SEC then
        return self._edgeCache.edges, self._edgeCache.meta
    end
    if type(nav.BuildEdges) ~= "function" then
        return {}, { resources = {} }
    end
    local ok, status, edges, meta = pcall(nav.BuildEdges, nav, { profile = "retail" })
    if not ok or type(edges) ~= "table" then
        return nil, nil
    end
    meta = (type(meta) == "table") and meta or { resources = {} }
    self._edgeCache = { edges = edges, meta = meta, status = status }
    self._edgeCacheKey = key
    self._edgeCacheAt = now
    return edges, meta
end

local function ToNavPos(pos, nav)
    if type(pos) ~= "table" then return nil end
    if pos.uiMapID and SafeNumber(pos.mapX or (pos.coordSpace == "map" and pos.x)) and SafeNumber(pos.mapY or (pos.coordSpace == "map" and pos.y)) then
        local mx = pos.mapX or pos.x
        local my = pos.mapY or pos.y
        local raw = {
            space = "map",
            uiMapID = pos.uiMapID,
            x = (mx > 1) and (mx / 100) or mx,
            y = (my > 1) and (my / 100) or my,
        }
        if nav and type(nav.NormalizeLocation) == "function" then
            local ok, norm = pcall(nav.NormalizeLocation, nav, raw)
            if ok and norm then return norm end
        end
        return raw
    end
    if SafeNumber(pos.x) and SafeNumber(pos.y) then
        local raw = {
            space = "world",
            instanceID = pos.instanceID or 0,
            x = pos.x,
            y = pos.y,
            uiMapID = pos.uiMapID,
        }
        if nav and type(nav.NormalizeLocation) == "function" then
            local ok, norm = pcall(nav.NormalizeLocation, nav, raw)
            if ok and norm then return norm end
        end
        return raw
    end
    return nil
end

local function ConvertNavPosToCR(p)
    if type(p) ~= "table" then return nil end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    if p.space == "map" and p.uiMapID and SafeNumber(p.x) and SafeNumber(p.y) then
        local crPos = {
            uiMapID = p.uiMapID,
            instanceID = p.instanceID or (net and net.GetInstanceForMap and net:GetInstanceForMap(p.uiMapID)) or 0,
            x = p.x * 100,
            y = p.y * 100,
            mapX = p.x * 100,
            mapY = p.y * 100,
            coordSpace = "map",
        }
        if net and net.ToWorldPos then
            local w = net:ToWorldPos(crPos)
            if w and SafeNumber(w.x) and SafeNumber(w.y) then
                crPos.x, crPos.y = w.x, w.y
                crPos.instanceID = w.instanceID or crPos.instanceID
                crPos._isWorld = true
            end
        end
        return crPos
    end
    return {
        uiMapID = p.uiMapID,
        instanceID = p.instanceID or 0,
        x = p.x,
        y = p.y,
        _isWorld = true,
    }
end

local function ConvertSegmentToLeg(seg, nav)
    if type(seg) ~= "table" then return nil end
    local rawKind = seg.kind or "walk"
    local kind = "walk"
    local spellID, itemID = nil, nil
    if rawKind == "portal" then
        kind = "portal"
    elseif rawKind == "boat" then
        kind = "boat"
    elseif rawKind == "zeppelin" then
        kind = "zeppelin"
    elseif rawKind == "tram" then
        kind = "tram"
    elseif rawKind == "flight" then
        kind = "taxi"
    elseif rawKind == "spell" then
        if seg.to and seg.to.dynamic == "bind" then
            kind = "hearth"
        else
            kind = "spell"
        end
        spellID = seg.action and seg.action.data or nil
    elseif rawKind == "item" then
        if seg.routeAction == "UseHS" or (seg.to and seg.to.dynamic == "bind") then
            kind = "hearth"
        else
            kind = "item_teleport"
        end
        itemID = seg.action and seg.action.data or nil
    end

    local label = nil
    if nav and type(nav.GetEdgeInstruction) == "function" then
        local okL, txt = pcall(nav.GetEdgeInstruction, nav, seg)
        if okL and type(txt) == "string" and txt ~= "" then
            label = txt
        end
    end
    if not label then
        label = (kind == "portal" and "Take Portal")
            or (kind == "spell" and "Cast Teleport")
            or (kind == "hearth" and "Use Hearthstone")
            or (kind == "item_teleport" and "Use Teleport Item")
            or (kind == "boat" and "Take Boat")
            or (kind == "zeppelin" and "Take Zeppelin")
            or (kind == "tram" and "Take Tram")
            or (kind == "taxi" and "Take Flight Path")
            or "Follow route"
    end

    return {
        kind = kind,
        label = label,
        from = ConvertNavPosToCR(seg.from),
        to = ConvertNavPosToCR(seg.to),
        seconds = seg.seconds or 5,
        spellID = spellID,
        itemID = itemID,
        source = "libapr_retail",
    }
end

function RetailNavBridge:BuildBlizzardTransitJourney(fromPos, toPos, transitHint, snapshot)
    local hint = transitHint
    if not hint and toPos and toPos.isTransitWaypoint == true then
        hint = {
            pos = toPos,
            text = toPos.transitText or "Take Portal",
            kind = toPos.transitKind or "portal",
        }
    end
    if not hint or not hint.pos then return nil end

    local kind = hint.kind or "portal"
    local text = (type(hint.text) == "string" and hint.text ~= "") and hint.text or "Take Portal"
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wFrom = (fromPos and net and net.ToWorldPos and net:ToWorldPos(fromPos)) or fromPos
    local wHint = (net and net.ToWorldPos and net:ToWorldPos(hint.pos)) or hint.pos

    local dist = math.huge
    if wFrom and wHint and (wFrom.instanceID or 0) == (wHint.instanceID or 0)
        and SafeNumber(wFrom.x) and SafeNumber(wFrom.y) and SafeNumber(wHint.x) and SafeNumber(wHint.y)
    then
        dist = math.sqrt((wHint.x - wFrom.x) ^ 2 + (wHint.y - wFrom.y) ^ 2)
    end

    local legs = {}
    local walkSec = 0
    if dist > 18 and dist < math.huge then
        walkSec = math.max(2, dist / 12.5)
        legs[#legs + 1] = {
            kind = "walk",
            label = "Go to: " .. text,
            from = fromPos,
            to = hint.pos,
            seconds = walkSec,
            isTransitApproach = true,
        }
    end
    local destTarget = (toPos and not toPos.isTransitWaypoint) and toPos or hint.pos
    legs[#legs + 1] = {
        kind = kind,
        label = text,
        from = hint.pos,
        to = destTarget,
        originMapID = hint.pos.uiMapID,
        originInstanceID = hint.pos.instanceID,
        seconds = 10,
        isBlizzardTransit = true,
    }

    return {
        legs = legs,
        seconds = walkSec + 10,
        effectiveSeconds = walkSec + 10,
        totalSeconds = walkSec + 10,
        mode = (legs[1] and legs[1].kind) or kind,
        source = "blizzard_transit",
    }
end

function RetailNavBridge:PlanJourney(fromPos, toPos, snapshot, blizzardTransitHint)
    if not fromPos or not toPos then return nil end

    -- Direct fallback when destination itself is an unresolved Blizzard transit hop
    if toPos.isTransitWaypoint == true then
        return self:BuildBlizzardTransitJourney(fromPos, toPos, blizzardTransitHint, snapshot)
    end

    local nav = self:GetNavInstance()
    if nav and type(nav.CreateSearch) == "function" then
        local edgeKey = ComputeEdgeCacheKey(snapshot)
        local fKey = string.format("%s:%d:%d", tostring(fromPos.uiMapID or fromPos.instanceID or 0), math.floor((fromPos.mapX or fromPos.x or 0) / 2), math.floor((fromPos.mapY or fromPos.y or 0) / 2))
        local tKey = string.format("%s:%d:%d", tostring(toPos.uiMapID or toPos.instanceID or 0), math.floor((toPos.mapX or toPos.x or 0) / 2), math.floor((toPos.mapY or toPos.y or 0) / 2))
        local routeKey = fKey .. "->" .. tKey .. "|" .. edgeKey
        local now = GetNowSec()
        local cached = self._routeCache[routeKey]
        if cached and (now - cached.at) < self.ROUTE_CACHE_TTL_SEC then
            return cached.journey
        end

        local edges, meta = self:GetBuiltEdges(nav, snapshot)
        local sLoc = ToNavPos(fromPos, nav)
        local gLoc = ToNavPos(toPos, nav)
        if edges and sLoc and gLoc then
            local okC, search = pcall(nav.CreateSearch, nav, {
                start = sLoc,
                goal = gLoc,
                edges = edges,
                resources = (meta and meta.resources) or {},
                walkSpeed = (snapshot and snapshot.travelSpeedYPS) or 12.5,
                budget = self.SEARCH_MAX_OPS,
            })
            if okC and search and type(search.Step) == "function" then
                local startMs = ClockMs()
                local status = search.status
                while status == "planning" do
                    local elapsed = ClockMs() - startMs
                    if elapsed >= self.SEARCH_BUDGET_MS then
                        break
                    end
                    local okS = pcall(search.Step, search, 256, math.max(1, self.SEARCH_BUDGET_MS - elapsed))
                    if not okS then break end
                    status = search.status
                end
                if status == "ready" and type(search.GetResult) == "function" then
                    local okR, result = pcall(search.GetResult, search)
                    if okR and result and type(result.segments) == "table" and #result.segments > 0 then
                        local legs = {}
                        for _, seg in ipairs(result.segments) do
                            local leg = ConvertSegmentToLeg(seg, nav)
                            if leg then
                                legs[#legs + 1] = leg
                            end
                        end
                        if #legs > 0 then
                            local tot = result.totalSeconds or 0
                            local journey = {
                                legs = legs,
                                seconds = tot,
                                effectiveSeconds = tot,
                                totalSeconds = tot,
                                mode = legs[1].kind,
                                source = "libapr_retail",
                            }
                            if #self._routeCacheOrder >= self.MAX_ROUTE_CACHE then
                                local oldest = table.remove(self._routeCacheOrder, 1)
                                if oldest then self._routeCache[oldest] = nil end
                            end
                            self._routeCache[routeKey] = { at = now, journey = journey }
                            self._routeCacheOrder[#self._routeCacheOrder + 1] = routeKey
                            return journey
                        end
                    end
                end
            end
        end
    end

    if blizzardTransitHint then
        return self:BuildBlizzardTransitJourney(fromPos, toPos, blizzardTransitHint, snapshot)
    end
    return nil
end
