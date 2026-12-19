-- Skyborne (Sky Elf) Ley Line & Elemental Convergence buff routing for WoW: Forever.
-- Routes Alliance High Order Skyborne to Ley Lines ("Attuned" 1h buff for Read Ley Line)
-- and Horde Windshaper Skyborne to Elemental Convergences ("Charged" 1h buff for Skysight).
local _, CR = ...
CR = CR or _G.ChronoRoute

local LeyLineRouting = {}
CR.Automation = CR.Automation or {}
CR.Automation.LeyLineRouting = LeyLineRouting

LeyLineRouting.RACE_ID_SKYBORNE_ALLIANCE = 95
LeyLineRouting.RACE_ID_SKYBORNE_HORDE = 96

LeyLineRouting.SPELL_READ_LEY_LINE = 1259705
LeyLineRouting.SPELL_SKYSIGHT = 1259686

LeyLineRouting.REFRESH_LEAD_SECONDS = 600       -- Refresh when < 10m remain on 1h buff
LeyLineRouting.LIVE_MAX_DIRECT_YARDS = 700
LeyLineRouting.LIVE_MAX_DETOUR_YARDS = 500
LeyLineRouting.KNOWN_MAX_DIRECT_YARDS = 450
LeyLineRouting.KNOWN_MAX_DETOUR_YARDS = 320
LeyLineRouting.ARRIVAL_RADIUS_YARDS = 24
LeyLineRouting.UNSPAWNED_DWELL_SECONDS = 12
LeyLineRouting.UNSPAWNED_BACKOFF_SECONDS = 600
LeyLineRouting.DEDUP_RADIUS_YARDS = 30
LeyLineRouting.DEDUP_PCT_SQ = 0.6 * 0.6
LeyLineRouting.ACTION_BAR_PROMPT_YARDS = 28

LeyLineRouting.SEED_NODES = {
    { nodeKind = "ley_line", uiMapID = 2521, x = 46.3, y = 17.9, name = "Thendal Grove Ley Line" },
}

LeyLineRouting._liveNodes = { ley_line = {}, elemental_convergence = {} }
LeyLineRouting._visitedUnspawned = {}
LeyLineRouting._dwellState = nil
LeyLineRouting._lastAuraRemaining = 0
LeyLineRouting._lastVignetteScanAt = 0

local RESTRICTED_INSTANCE_TYPES = {
    raid = true,
    party = true,
    pvp = true,
    arena = true,
    scenario = true,
}

local function IsSafeNum(v)
    if CR.IsSafeNumber then return CR.IsSafeNumber(v) end
    return type(v) == "number" and not (_G.issecretvalue and _G.issecretvalue(v)) and v == v
end

local function NowSeconds()
    local t = _G.GetTime and _G.GetTime()
    if IsSafeNum(t) then return t end
    return 0
end

local function IsSpellKnownCompat(spellID)
    if _G.IsPlayerSpell and _G.IsPlayerSpell(spellID) then
        return true
    end
    if _G.C_SpellBook and type(_G.C_SpellBook.IsSpellKnown) == "function" then
        local ok, known = pcall(_G.C_SpellBook.IsSpellKnown, spellID)
        if ok and known == true then return true end
    end
    if _G.IsSpellKnown and _G.IsSpellKnown(spellID) then
        return true
    end
    return false
end

local function MakeProfile(faction)
    if faction == "Horde" then
        return {
            faction = "Horde",
            nodeKind = "elemental_convergence",
            spellID = LeyLineRouting.SPELL_SKYSIGHT,
            spellName = "Skysight",
            buffName = "Charged",
            label = "Elemental Convergence",
        }
    end
    return {
        faction = "Alliance",
        nodeKind = "ley_line",
        spellID = LeyLineRouting.SPELL_READ_LEY_LINE,
        spellName = "Read Ley Line",
        buffName = "Attuned",
        label = "Ley Line",
    }
end

function LeyLineRouting:GetPlayerProfile(snapshot)
    local snap = snapshot or CR.lastSnapshot
    local raceID = snap and snap.raceID
    local raceFile = snap and snap.raceFile
    local faction = snap and snap.faction
    if not raceID and _G.UnitRace then
        local _, rf, rid = _G.UnitRace("player")
        raceFile = raceFile or rf
        raceID = rid
    end
    if not faction and _G.UnitFactionGroup then
        faction = _G.UnitFactionGroup("player")
    end

    if raceID == self.RACE_ID_SKYBORNE_ALLIANCE then
        return MakeProfile("Alliance")
    elseif raceID == self.RACE_ID_SKYBORNE_HORDE then
        return MakeProfile("Horde")
    end

    if type(raceFile) == "string" and raceFile ~= "" then
        local rl = raceFile:lower()
        if rl:find("skyborne", 1, true) or rl:find("skyelf", 1, true) then
            return MakeProfile(faction == "Horde" and "Horde" or "Alliance")
        end
    end

    if IsSpellKnownCompat(self.SPELL_READ_LEY_LINE) then
        return MakeProfile("Alliance")
    elseif IsSpellKnownCompat(self.SPELL_SKYSIGHT) then
        return MakeProfile("Horde")
    end
    return nil
end

function LeyLineRouting:GetBuffStatus(buffName)
    if type(buffName) ~= "string" or buffName == "" then return false, 0 end
    local wanted = buffName:lower()
    local now = NowSeconds()
    if _G.C_UnitAuras and type(_G.C_UnitAuras.GetAuraDataByIndex) == "function" then
        for idx = 1, 40 do
            local ok, aura = pcall(_G.C_UnitAuras.GetAuraDataByIndex, "player", idx, "HELPFUL")
            if not ok or not aura then break end
            if type(aura.name) == "string" and aura.name:lower() == wanted then
                local exp = aura.expirationTime
                if IsSafeNum(exp) and exp > 0 then
                    return true, math.max(0, exp - now)
                end
                return true, math.huge
            end
        end
        return false, 0
    end
    if _G.AuraUtil and type(_G.AuraUtil.FindAuraByName) == "function" then
        local ok, foundName, _, _, _, _, exp = pcall(_G.AuraUtil.FindAuraByName, buffName, "player", "HELPFUL")
        if ok and foundName ~= nil then
            if IsSafeNum(exp) and exp > 0 then
                return true, math.max(0, exp - now)
            end
            return true, math.huge
        end
    end
    return false, 0
end

function LeyLineRouting:GetSpellCooldownRemaining(spellID)
    if type(spellID) ~= "number" or spellID <= 0 then return 0 end
    local now = NowSeconds()
    if _G.C_Spell and type(_G.C_Spell.GetSpellCooldown) == "function" then
        local ok, info = pcall(_G.C_Spell.GetSpellCooldown, spellID)
        if ok and type(info) == "table" and IsSafeNum(info.startTime) and IsSafeNum(info.duration) then
            if info.startTime > 0 and info.duration > 1.5 then
                return math.max(0, (info.startTime + info.duration) - now)
            end
        end
        return 0
    end
    if type(_G.GetSpellCooldown) == "function" then
        local ok, start, duration = pcall(_G.GetSpellCooldown, spellID)
        if ok and IsSafeNum(start) and IsSafeNum(duration) and start > 0 and duration > 1.5 then
            return math.max(0, (start + duration) - now)
        end
    end
    return 0
end

function LeyLineRouting:IsInRestrictedInstance()
    if type(_G.IsInInstance) ~= "function" then return false end
    local ok, inInst, instType = pcall(_G.IsInInstance)
    if not ok or not inInst then return false end
    return RESTRICTED_INSTANCE_TYPES[instType] == true
end

local function MatchesNodeName(name, nodeKind)
    if type(name) ~= "string" or name == "" then return false end
    local nl = name:lower()
    if nodeKind == "elemental_convergence" then
        return nl:find("elemental convergence", 1, true) ~= nil or nl:find("convergence", 1, true) ~= nil
    end
    return nl:find("ley line", 1, true) ~= nil or nl:find("leyline", 1, true) ~= nil
end

local function SpotKey(nodeKind, uiMapID, x, y)
    return string.format("%s:%d:%d:%d",
        tostring(nodeKind or "ley_line"),
        tonumber(uiMapID) or 0,
        math.floor((tonumber(x) or 0) * 10 + 0.5),
        math.floor((tonumber(y) or 0) * 10 + 0.5)
    )
end

local function SpotNodeID(uiMapID, x, y)
    return string.format("ley_line:%d:%d:%d",
        tonumber(uiMapID) or 0,
        math.floor((tonumber(x) or 0) * 10 + 0.5),
        math.floor((tonumber(y) or 0) * 10 + 0.5)
    )
end

local function DistanceBetweenSpots(net, a, b)
    if not a or not b then return math.huge end
    if net and net.ToWorldPos and a.uiMapID and b.uiMapID then
        local wa = net:ToWorldPos({ uiMapID = a.uiMapID, mapX = a.x, mapY = a.y })
        local wb = net:ToWorldPos({ uiMapID = b.uiMapID, mapX = b.x, mapY = b.y })
        if wa and wb and (wa.instanceID or 1) == (wb.instanceID or 1) then
            local dx = (wa.x or 0) - (wb.x or 0)
            local dy = (wa.y or 0) - (wb.y or 0)
            return math.sqrt(dx * dx + dy * dy)
        end
    end
    if a.uiMapID == b.uiMapID then
        local dx = (a.x or 0) - (b.x or 0)
        local dy = (a.y or 0) - (b.y or 0)
        return math.sqrt(dx * dx + dy * dy) * 40
    end
    return math.huge
end

function LeyLineRouting:ScanLiveVignettes(uiMapID, profile)
    if not profile or type(uiMapID) ~= "number" or uiMapID <= 0 then return {} end
    local found = {}
    local function addLive(xPct, yPct, name)
        if not IsSafeNum(xPct) or not IsSafeNum(yPct) then return end
        local rx = (xPct <= 1.0 and yPct <= 1.0) and (xPct * 100) or xPct
        local ry = (xPct <= 1.0 and yPct <= 1.0) and (yPct * 100) or yPct
        found[#found + 1] = {
            nodeKind = profile.nodeKind,
            uiMapID = uiMapID,
            x = rx,
            y = ry,
            name = (type(name) == "string" and name ~= "") and name or profile.label,
            isLive = true,
            confirmed = true,
            source = "live_vignette",
        }
        if CR.Config and CR.Config.RecordObservedLeyLine then
            CR.Config:RecordObservedLeyLine(profile.nodeKind, uiMapID, rx, ry, name, false)
        end
    end

    if _G.C_VignetteInfo and type(_G.C_VignetteInfo.GetVignettes) == "function" then
        local okV, guids = pcall(_G.C_VignetteInfo.GetVignettes)
        if okV and type(guids) == "table" then
            for _, guid in ipairs(guids) do
                local okI, info = pcall(_G.C_VignetteInfo.GetVignetteInfo, guid)
                if okI and type(info) == "table" and MatchesNodeName(info.name, profile.nodeKind) then
                    if type(_G.C_VignetteInfo.GetVignettePosition) == "function" then
                        local okP, pos = pcall(_G.C_VignetteInfo.GetVignettePosition, guid, uiMapID)
                        if okP and pos then
                            local vx, vy
                            if type(pos.GetXY) == "function" then
                                vx, vy = pos:GetXY()
                            else
                                vx, vy = pos.x, pos.y
                            end
                            addLive(vx, vy, info.name)
                        end
                    end
                end
            end
        end
    end

    if _G.C_AreaPoiInfo and type(_G.C_AreaPoiInfo.GetAreaPOIForMap) == "function"
        and type(_G.C_AreaPoiInfo.GetAreaPOIInfo) == "function"
    then
        local okP, ids = pcall(_G.C_AreaPoiInfo.GetAreaPOIForMap, uiMapID)
        if okP and type(ids) == "table" then
            for _, poiID in ipairs(ids) do
                local okI, info = pcall(_G.C_AreaPoiInfo.GetAreaPOIInfo, uiMapID, poiID)
                if okI and type(info) == "table" and MatchesNodeName(info.name, profile.nodeKind) and info.position then
                    local vx, vy
                    if type(info.position.GetXY) == "function" then
                        vx, vy = info.position:GetXY()
                    else
                        vx, vy = info.position.x, info.position.y
                    end
                    addLive(vx, vy, info.name)
                end
            end
        end
    end

    self._liveNodes[profile.nodeKind] = self._liveNodes[profile.nodeKind] or {}
    self._liveNodes[profile.nodeKind][uiMapID] = found
    return found
end

local function NormalizeCoordPair(x, y)
    if not IsSafeNum(x) or not IsSafeNum(y) then return nil, nil end
    if x <= 1.0 and y <= 1.0 and x >= 0 and y >= 0 then
        return x * 100, y * 100
    end
    if x >= 0 and x <= 100 and y >= 0 and y <= 100 then
        return x, y
    end
    return nil, nil
end

function LeyLineRouting:CollectCompanionAddonNodes(nodeKind, uiMapID)
    local out = {}
    local dbNames = { "SkyborneLeylineDB", "SLLCM_DB", "SkyborneCompassDB", "LeyLinesDB" }
    for _, globalName in ipairs(dbNames) do
        local db = _G[globalName]
        if type(db) == "table" then
            pcall(function()
                local mapList = db[uiMapID]
                if type(mapList) == "table" then
                    for _, entry in ipairs(mapList) do
                        if type(entry) == "table" then
                            local x, y = NormalizeCoordPair(entry.x or entry[1], entry.y or entry[2])
                            if x and y then
                                out[#out + 1] = {
                                    nodeKind = nodeKind,
                                    uiMapID = uiMapID,
                                    x = x,
                                    y = y,
                                    name = entry.name,
                                    confirmed = entry.confirmed == true,
                                    source = globalName,
                                }
                            end
                        end
                    end
                end
                local nodesTbl = db.nodes or db.spots or db.locations
                if type(nodesTbl) == "table" then
                    for _, entry in ipairs(nodesTbl) do
                        if type(entry) == "table" and (entry.uiMapID == uiMapID or entry.mapID == uiMapID) then
                            local x, y = NormalizeCoordPair(entry.x, entry.y)
                            if x and y then
                                out[#out + 1] = {
                                    nodeKind = nodeKind,
                                    uiMapID = uiMapID,
                                    x = x,
                                    y = y,
                                    name = entry.name,
                                    confirmed = entry.confirmed == true,
                                    source = globalName,
                                }
                            end
                        end
                    end
                end
            end)
        end
    end
    return out
end

function LeyLineRouting:GetCandidateNodes(profile, uiMapID)
    if not profile then return {} end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local merged = {}

    local function pushUnique(c)
        if not c or type(c.uiMapID) ~= "number" or type(c.x) ~= "number" or type(c.y) ~= "number" then
            return
        end
        for _, ex in ipairs(merged) do
            if ex.uiMapID == c.uiMapID then
                local d = DistanceBetweenSpots(net, ex, c)
                if d <= self.DEDUP_RADIUS_YARDS then
                    if c.isLive then ex.isLive = true end
                    if c.confirmed then ex.confirmed = true end
                    if (not ex.name or ex.name == "") and c.name then ex.name = c.name end
                    return
                end
            end
        end
        merged[#merged + 1] = {
            nodeKind = profile.nodeKind,
            uiMapID = c.uiMapID,
            x = c.x,
            y = c.y,
            name = c.name or profile.label,
            isLive = c.isLive == true,
            confirmed = c.confirmed == true,
            source = c.source or "known",
        }
    end

    -- 1. Live vignettes (highest priority)
    if type(uiMapID) == "number" and uiMapID > 0 then
        local live = self:ScanLiveVignettes(uiMapID, profile)
        for _, c in ipairs(live) do pushUnique(c) end
    end

    -- 2. Account-wide persisted spots
    if CR.Config and CR.Config.GetObservedLeyLines then
        local saved = CR.Config:GetObservedLeyLines(profile.nodeKind, uiMapID)
        for _, c in ipairs(saved) do
            pushUnique({
                uiMapID = c.uiMapID or uiMapID,
                x = c.x,
                y = c.y,
                name = c.name,
                confirmed = c.confirmed == true,
                source = "observed",
            })
        end
    end

    -- 3. Optional companion addon bridge
    if type(uiMapID) == "number" and uiMapID > 0 then
        local ext = self:CollectCompanionAddonNodes(profile.nodeKind, uiMapID)
        for _, c in ipairs(ext) do pushUnique(c) end
    end

    -- 4. Curated seed spots
    for _, s in ipairs(self.SEED_NODES) do
        if s.nodeKind == profile.nodeKind and (not uiMapID or s.uiMapID == uiMapID) then
            pushUnique({
                uiMapID = s.uiMapID,
                x = s.x,
                y = s.y,
                name = s.name,
                confirmed = true,
                source = "seed",
            })
        end
    end

    return merged
end

function LeyLineRouting:OnVignettesUpdated()
    local now = NowSeconds()
    if (now - (self._lastVignetteScanAt or 0)) < 2.0 then return end
    self._lastVignetteScanAt = now
    local snap = CR.lastSnapshot
    local profile = self:GetPlayerProfile(snap)
    if not profile then return end
    local uiMapID = snap and snap.position and snap.position.uiMapID
    if type(uiMapID) ~= "number" or uiMapID <= 0 then return end
    local prevCount = (self._liveNodes[profile.nodeKind] and self._liveNodes[profile.nodeKind][uiMapID] and #self._liveNodes[profile.nodeKind][uiMapID]) or 0
    local found = self:ScanLiveVignettes(uiMapID, profile)
    if #found > prevCount then
        local hasBuff, rem = self:GetBuffStatus(profile.buffName)
        if (not hasBuff) or rem < self.REFRESH_LEAD_SECONDS then
            if CR.EventBus and CR.EventBus.MarkDirty then
                CR.EventBus:MarkDirty("ley_line_vignette", false)
            end
        end
    end
end

function LeyLineRouting:OnSpellCastOrAura(spellID, snapshot)
    local snap = snapshot or CR.lastSnapshot
    local profile = self:GetPlayerProfile(snap)
    if not profile then return false end
    local hasBuff, rem = self:GetBuffStatus(profile.buffName)
    local prevRem = self._lastAuraRemaining or 0
    self._lastAuraRemaining = hasBuff and rem or 0

    local castMatched = (type(spellID) == "number" and spellID == profile.spellID)
    local freshBuff = hasBuff and rem > 1800 and (prevRem <= 1800 or castMatched)
    if not (freshBuff or (castMatched and hasBuff and rem > 1800)) then
        return false
    end

    local pos = snap and snap.position
    if (not pos or not pos.uiMapID) and CR.Compat and CR.Compat.CharacterAPI and CR.Compat.CharacterAPI.GetPosition then
        pos = CR.Compat.CharacterAPI:GetPosition()
    end
    if pos and type(pos.uiMapID) == "number" and type(pos.mapX) == "number" and type(pos.mapY) == "number" then
        if CR.Config and CR.Config.RecordObservedLeyLine then
            CR.Config:RecordObservedLeyLine(profile.nodeKind, pos.uiMapID, pos.mapX, pos.mapY, profile.label, true)
        end
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        local curSpot = { uiMapID = pos.uiMapID, x = pos.mapX, y = pos.mapY }
        for key in pairs(self._visitedUnspawned) do
            local kMap, kx10, ky10 = key:match(":(%d+):(%d+):(%d+)$")
            if kMap and tonumber(kMap) == pos.uiMapID then
                local d = DistanceBetweenSpots(net, curSpot, { uiMapID = pos.uiMapID, x = tonumber(kx10) / 10, y = tonumber(ky10) / 10 })
                if d <= 40 then
                    self._visitedUnspawned[key] = nil
                end
            end
        end
    end

    self._dwellState = nil
    local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
    if first and first.kind == "ley_line" and CR.EventBus and CR.EventBus.MarkDirty then
        CR.EventBus:MarkDirty("ley_line_attuned", true)
    end
    return true
end

function LeyLineRouting:TrackUnspawnedVisit(snapshot, plan)
    local curPlan = plan or CR.currentPlan
    local first = curPlan and curPlan.orderedNodes and curPlan.orderedNodes[1]
    if not first or first.kind ~= "ley_line" or first.isLive == true then
        self._dwellState = nil
        return false
    end
    local snap = snapshot or CR.lastSnapshot
    local profile = self:GetPlayerProfile(snap)
    if not profile then return false end
    local pos = snap and snap.position
    local loc = first.locations and first.locations[1]
    if not pos or not loc or pos.uiMapID ~= loc.uiMapID then
        self._dwellState = nil
        return false
    end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local dist = DistanceBetweenSpots(net, { uiMapID = pos.uiMapID, x = pos.mapX, y = pos.mapY }, { uiMapID = loc.uiMapID, x = loc.mapX or loc.x, y = loc.mapY or loc.y })
    if dist > self.ARRIVAL_RADIUS_YARDS then
        self._dwellState = nil
        return false
    end
    local hasBuff, rem = self:GetBuffStatus(profile.buffName)
    if hasBuff and rem >= self.REFRESH_LEAD_SECONDS then
        self._dwellState = nil
        return false
    end
    local cdRem = self:GetSpellCooldownRemaining(profile.spellID)
    if cdRem > 0 then
        return false
    end
    local now = NowSeconds()
    local key = SpotKey(profile.nodeKind, loc.uiMapID, loc.mapX or loc.x, loc.mapY or loc.y)
    if not self._dwellState or self._dwellState.key ~= key then
        self._dwellState = { key = key, since = now }
        return false
    end
    if (now - self._dwellState.since) >= self.UNSPAWNED_DWELL_SECONDS then
        self._visitedUnspawned[key] = now + self.UNSPAWNED_BACKOFF_SECONDS
        self._dwellState = nil
        if CR.EventBus and CR.EventBus.MarkDirty then
            CR.EventBus:MarkDirty("ley_line_unspawned", true)
        end
        return true
    end
    return false
end

function LeyLineRouting:GetActionBarPrompt(snapshot, plan)
    local snap = snapshot or CR.lastSnapshot
    local profile = self:GetPlayerProfile(snap)
    if not profile then return nil end
    if snap and snap.isDeadOrGhost then return nil end
    if self:IsInRestrictedInstance() then return nil end
    local hasBuff, rem = self:GetBuffStatus(profile.buffName)
    if hasBuff and rem >= self.REFRESH_LEAD_SECONDS then return nil end
    local cdRem = self:GetSpellCooldownRemaining(profile.spellID)
    if cdRem > 0 then return nil, cdRem end
    local pos = snap and snap.position
    if not pos or not pos.uiMapID or not pos.mapX or not pos.mapY then return nil end
    local curPlan = plan or CR.currentPlan
    local first = curPlan and curPlan.orderedNodes and curPlan.orderedNodes[1]
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local pSpot = { uiMapID = pos.uiMapID, x = pos.mapX, y = pos.mapY }

    if first and first.kind == "ley_line" and first.locations and first.locations[1] then
        local loc = first.locations[1]
        if DistanceBetweenSpots(net, pSpot, { uiMapID = loc.uiMapID, x = loc.mapX or loc.x, y = loc.mapY or loc.y }) <= self.ACTION_BAR_PROMPT_YARDS then
            return {
                kind = "spell",
                spellID = profile.spellID,
                spellName = profile.spellName,
                buffName = profile.buffName,
                label = string.format("Cast %s (%s)", profile.spellName, profile.buffName),
                icon = 135730,
            }
        end
    end

    local cands = self:GetCandidateNodes(profile, pos.uiMapID)
    for _, c in ipairs(cands) do
        if DistanceBetweenSpots(net, pSpot, c) <= self.ACTION_BAR_PROMPT_YARDS then
            return {
                kind = "spell",
                spellID = profile.spellID,
                spellName = profile.spellName,
                buffName = profile.buffName,
                label = string.format("Cast %s (%s)", profile.spellName, profile.buffName),
                icon = 135730,
            }
        end
    end
    return nil
end

function LeyLineRouting:EvaluateNeed(snapshot, plan, skippedNodes, oracle)
    if CR.Config and CR.Config.Get and CR.Config:Get("autoRouteLeyLines") == false then
        return nil
    end
    local snap = snapshot or CR.lastSnapshot
    local profile = self:GetPlayerProfile(snap)
    if not profile then return nil end
    if snap and snap.isDeadOrGhost then return nil end
    if self:IsInRestrictedInstance() then return nil end

    local hasBuff, rem = self:GetBuffStatus(profile.buffName)
    if hasBuff and rem >= self.REFRESH_LEAD_SECONDS then
        return nil
    end

    local first = plan and plan.orderedNodes and plan.orderedNodes[1]
    if first and (first.kind == "dead_release" or first.kind == "corpse_run" or first.kind == "spirit_healer" or first.kind == "map_poi" or first.isTimedUrgent == true) then
        return nil
    end
    if CR.Automation and CR.Automation.MapPOIRouting and CR.Automation.MapPOIRouting.HasActivePOI
        and CR.Automation.MapPOIRouting:HasActivePOI()
    then
        return nil
    end

    local pos = snap and snap.position
    if not pos or type(pos.uiMapID) ~= "number" or not pos.mapX or not pos.mapY then
        return nil
    end

    local candidates = self:GetCandidateNodes(profile, pos.uiMapID)
    if #candidates == 0 then return nil end

    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local playerWorld = (pos.x and pos.y and { instanceID = pos.instanceID or 1, x = pos.x, y = pos.y, uiMapID = pos.uiMapID, mapX = pos.mapX, mapY = pos.mapY })
        or (net and net.ToWorldPos and net:ToWorldPos(pos))
    local nextLoc = first and first.locations and first.locations[1]
    local nextWorld = nextLoc and ((nextLoc.x and nextLoc.y and nextLoc) or (net and net.ToWorldPos and net:ToWorldPos(nextLoc)))
    local dDirect = (playerWorld and nextWorld and (playerWorld.instanceID or 1) == (nextWorld.instanceID or 1))
        and math.sqrt(((nextWorld.x or 0) - (playerWorld.x or 0))^2 + ((nextWorld.y or 0) - (playerWorld.y or 0))^2)
        or nil

    local cdRem = self:GetSpellCooldownRemaining(profile.spellID)
    local now = NowSeconds()

    local bestNode, bestScore = nil, math.huge
    for _, c in ipairs(candidates) do
        local nid = SpotNodeID(c.uiMapID, c.x, c.y)
        local skey = SpotKey(profile.nodeKind, c.uiMapID, c.x, c.y)
        local backoffUntil = self._visitedUnspawned[skey]
        if backoffUntil and backoffUntil <= now then
            self._visitedUnspawned[skey] = nil
            backoffUntil = nil
        end
        if not (skippedNodes and skippedNodes[nid]) and not backoffUntil then
            local cLoc = { uiMapID = c.uiMapID, mapX = c.x, mapY = c.y, name = c.name }
            local cWorld = net and net.ToWorldPos and net:ToWorldPos(cLoc)
            local dPlayer = math.huge
            if playerWorld and cWorld and (playerWorld.instanceID or 1) == (cWorld.instanceID or 1) then
                dPlayer = math.sqrt(((cWorld.x or 0) - (playerWorld.x or 0))^2 + ((cWorld.y or 0) - (playerWorld.y or 0))^2)
            elseif c.uiMapID == pos.uiMapID then
                dPlayer = math.sqrt((c.x - pos.mapX)^2 + (c.y - pos.mapY)^2) * 40
            end
            if dPlayer < math.huge and cdRem <= (dPlayer / 7.0) + 20 then
                local detourYards = dPlayer
                if dDirect and cWorld and nextWorld and (cWorld.instanceID or 1) == (nextWorld.instanceID or 1) then
                    local dAfter = math.sqrt(((nextWorld.x or 0) - (cWorld.x or 0))^2 + ((nextWorld.y or 0) - (cWorld.y or 0))^2)
                    detourYards = math.max(0, (dPlayer + dAfter) - dDirect)
                end
                local maxDirect = c.isLive and self.LIVE_MAX_DIRECT_YARDS or self.KNOWN_MAX_DIRECT_YARDS
                local maxDetour = c.isLive and self.LIVE_MAX_DETOUR_YARDS or self.KNOWN_MAX_DETOUR_YARDS
                if dPlayer <= maxDirect and detourYards <= maxDetour then
                    local prioBonus = c.isLive and -10000 or (c.confirmed and -500 or 0)
                    local score = prioBonus + detourYards
                    if score < bestScore then
                        bestScore = score
                        bestNode = {
                            id = nid,
                            kind = "ley_line",
                            nodeKind = profile.nodeKind,
                            title = c.name or profile.label,
                            label = profile.label,
                            spellID = profile.spellID,
                            spellName = profile.spellName,
                            buffName = profile.buffName,
                            isLive = c.isLive == true,
                            confirmed = c.confirmed == true,
                            tip = string.format("Stand on the %s and cast %s for 1h %s buff", profile.label, profile.spellName, profile.buffName),
                            detourYards = detourYards,
                            locations = {
                                {
                                    uiMapID = c.uiMapID,
                                    mapX = c.x,
                                    mapY = c.y,
                                    x = cWorld and cWorld.x or nil,
                                    y = cWorld and cWorld.y or nil,
                                    instanceID = cWorld and cWorld.instanceID or (playerWorld and playerWorld.instanceID) or 1,
                                    name = c.name or profile.label,
                                },
                            },
                        }
                    end
                end
            end
        end
    end

    return bestNode
end

function LeyLineRouting:InjectLeyLineStep(plan, snapshot, skippedNodes, oracle)
    if type(plan) ~= "table" or type(plan.orderedNodes) ~= "table" then
        return plan
    end
    local existingFirst = plan.orderedNodes[1]
    if existingFirst and existingFirst.kind == "ley_line" then
        table.remove(plan.orderedNodes, 1)
    end
    local node = self:EvaluateNeed(snapshot, plan, skippedNodes, oracle)
    if not node then
        return plan
    end
    table.insert(plan.orderedNodes, 1, node)
    return plan
end
