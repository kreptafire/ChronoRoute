-- Real-time curved route polylines and APR-style green circle objective markers on WorldMapFrame, BattlefieldMapFrame, and Minimap.
local _, CR = ...
CR = CR or _G.ChronoRoute

local MapLines = {}
CR.Navigation.MapLines = MapLines

local IsSafeNumber = CR.IsSafeNumber

MapLines.LINE_COLOR = { 1.00, 0.82, 0.16, 0.94 }
MapLines.MARKER_COLOR = { 1.00, 0.84, 0.18, 1.00 }
MapLines.MARKER_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga"
MapLines.MINIMAP_CHEVRON_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\MinimapChevron.tga"
MapLines.CAP_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\route-line-cap.tga"
MapLines.WORLD_THICKNESS = 2.6
MapLines.BATTLEFIELD_THICKNESS = 2.0
MapLines.MINIMAP_THICKNESS = 2.6
MapLines.WORLD_MARKER_SIZE = 18
MapLines.BATTLEFIELD_MARKER_SIZE = 14
MapLines.WORLD_RING_SIZE = 24
MapLines.BATTLEFIELD_RING_SIZE = 18
MapLines.UPDATE_INTERVAL = 0.066 -- ~15 Hz for smooth, low-overhead real-time guidance

MapLines.ROUTE_STYLES = {
    walk           = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "1", iconTexture = "Interface\\Icons\\INV_Boots_05", iconCrop = true },
    pickup         = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "!", ringOnly = true },
    quest_pickup   = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "!", ringOnly = true },
    turnin         = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "?", ringOnly = true },
    objective      = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "",  ringOnly = true },
    pickup_overlay = { color = { 0.32, 0.92, 1.00, 0.95 }, markerColor = { 0.32, 0.92, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "!", ringOnly = true },
    discover_fp    = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "1", iconTexture = "Interface\\Minimap\\Tracking\\FlightMaster" },
    vendor         = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "$", iconTexture = "Interface\\Minimap\\Tracking\\Repair" },
    auction        = { color = { 1.00, 0.78, 0.12, 0.94 }, markerColor = { 1.00, 0.85, 0.15, 1.0 }, dashed = false, badge = "AH", iconTexture = "Interface\\Minimap\\Tracking\\Auctioneer" },
    bank           = { color = { 0.45, 0.85, 1.00, 0.94 }, markerColor = { 0.55, 0.90, 1.00, 1.0 }, dashed = false, badge = "B", iconTexture = "Interface\\Minimap\\Tracking\\Banker" },
    prof_trainer   = { color = { 0.40, 0.92, 0.72, 0.94 }, markerColor = { 0.40, 0.92, 0.72, 1.0 }, dashed = false, badge = "TR", iconTexture = "Interface\\Minimap\\Tracking\\Profession" },
    class_trainer  = { color = { 0.45, 0.78, 1.00, 0.94 }, markerColor = { 0.45, 0.78, 1.00, 1.0 }, dashed = false, badge = "TR", iconTexture = "Interface\\Minimap\\Tracking\\Class" },
    prof_recipe    = { color = { 0.40, 0.92, 0.72, 0.94 }, markerColor = { 0.40, 0.92, 0.72, 1.0 }, dashed = false, badge = "RX", iconTexture = "Interface\\Icons\\INV_Scroll_03", iconCrop = true },
    bind_hearth    = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 0.35, 0.85, 1.00, 1.0 }, dashed = false, badge = "HS", iconTexture = "Interface\\Icons\\INV_Misc_Rune_01", iconCrop = true },
    ley_line       = { color = { 0.72, 0.46, 1.00, 0.94 }, markerColor = { 0.78, 0.52, 1.00, 1.0 }, dashed = false, badge = "LL", iconTexture = "Interface\\Icons\\Spell_Arcane_Arcane04", iconCrop = true, minimapIcon = true },
    corpse_run     = { color = { 0.65, 0.82, 1.00, 0.92 }, markerColor = { 0.65, 0.82, 1.00, 1.0 }, dashed = false, badge = "RIP", iconTexture = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", iconCrop = true },
    spirit_healer  = { color = { 0.85, 0.92, 1.00, 0.92 }, markerColor = { 0.95, 0.85, 0.45, 1.0 }, dashed = false, badge = "GY", iconTexture = "Interface\\Icons\\Spell_Holy_Resurrection", iconCrop = true },
    dead_release   = { color = { 0.85, 0.40, 0.40, 0.90 }, markerColor = { 0.95, 0.35, 0.35, 1.0 }, dashed = false, badge = "RIP", iconTexture = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", iconCrop = true },
    taxi           = { color = { 0.25, 0.80, 1.00, 0.92 }, markerColor = { 0.25, 0.80, 1.00, 1.0 }, dashed = true,  dashPx = 12, badge = "FP", iconTexture = "Interface\\Minimap\\Tracking\\FlightMaster" },
    boat           = { color = { 0.10, 0.88, 0.92, 0.92 }, markerColor = { 0.10, 0.88, 0.92, 1.0 }, dashed = true,  dashPx = 12, badge = "B", iconTexture = "Interface\\AddOns\\ChronoRoute\\Assets\\BoatIcon.tga", iconCrop = false, minimapIcon = true },
    mailbox        = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "M",  iconTexture = "Interface\\Minimap\\Tracking\\Mailbox" },
    innkeeper      = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "IN", iconTexture = "Interface\\Minimap\\Tracking\\Innkeeper" },
    dungeon        = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 0.45, 0.82, 1.00, 1.0 }, dashed = false, badge = "D",  iconTexture = "Interface\\Icons\\INV_Misc_Key_14", iconCrop = true },
    map_poi        = { color = { 1.00, 0.82, 0.16, 0.94 }, markerColor = { 1.00, 0.84, 0.18, 1.0 }, dashed = false, badge = "P",  iconTexture = "Interface\\Icons\\INV_Misc_Map_01", iconCrop = true },
    zeppelin       = { color = { 1.00, 0.68, 0.20, 0.92 }, markerColor = { 1.00, 0.68, 0.20, 1.0 }, dashed = true,  dashPx = 12, badge = "Z", iconTexture = "Interface\\Icons\\Trade_Engineering", iconCrop = true },
    tram           = { color = { 0.35, 0.86, 0.95, 0.92 }, markerColor = { 0.35, 0.86, 0.95, 1.0 }, dashed = true,  dashPx = 12, badge = "T", iconTexture = "Interface\\Icons\\Trade_Engineering", iconCrop = true },
    spell          = { color = { 0.78, 0.48, 1.00, 0.92 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "TP", iconTexture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", iconCrop = true },
    portal         = { color = { 0.78, 0.48, 1.00, 0.94 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "TP", iconTexture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", iconCrop = true },
    item_teleport  = { color = { 0.78, 0.48, 1.00, 0.92 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "TP", iconTexture = "Interface\\Icons\\Spell_Arcane_PortalStormWind", iconCrop = true },
    hearth         = { color = { 0.78, 0.48, 1.00, 0.92 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "HS", iconTexture = "Interface\\Icons\\INV_Misc_Rune_01", iconCrop = true },
}

function MapLines:GetRouteStyle(kind)
    return self.ROUTE_STYLES[kind] or self.ROUTE_STYLES.walk
end

local MINIMAP_SIZES = {
    indoor  = { [0] = 300, 240, 180, 120, 80, 50 },
    outdoor = { [0] = 466.67, 400, 333.33, 266.67, 200, 133.33 },
}

MapLines.AREA_OUTLINE_PRIMARY_GLOW = { 0.88, 0.58, 0.04, 0.38 }
MapLines.AREA_OUTLINE_PRIMARY_COLOR = { 1.00, 0.86, 0.22, 0.98 }
MapLines.AREA_OUTLINE_SECONDARY_GLOW = { 0.82, 0.54, 0.05, 0.24 }
MapLines.AREA_OUTLINE_SECONDARY_COLOR = { 0.96, 0.78, 0.22, 0.78 }
MapLines.AREA_FILL_PRIMARY_COLOR = { 1.00, 0.74, 0.04, 0.28 }
MapLines.AREA_FILL_SECONDARY_COLOR = { 0.96, 0.72, 0.06, 0.18 }
MapLines.AREA_FILL_MINIMAP_PRIMARY_COLOR = { 1.00, 0.74, 0.04, 0.16 }
MapLines.AREA_FILL_MINIMAP_SECONDARY_COLOR = { 0.96, 0.72, 0.06, 0.10 }
MapLines.AREA_OUTLINE_OVERLAY_COLOR = { 0.32, 0.92, 1.00, 0.95 }
MapLines.AREA_FILL_OVERLAY_COLOR = { 0.24, 0.80, 1.00, 0.12 }
MapLines.AREA_FILL_MINIMAP_OVERLAY_COLOR = { 0.24, 0.80, 1.00, 0.08 }
MapLines.FILL_SCANLINES_WORLD = 32
MapLines.FILL_SCANLINES_BATTLEFIELD = 14
MapLines.FILL_SCANLINES_MINIMAP = 16
MapLines.AREA_BRANCH_COLOR = { 1.00, 0.82, 0.20, 0.65 }
MapLines.PREVIEW_LEG_COLOR = { 0.98, 0.84, 0.36, 0.56 }
local _projX, _projY = {}, {}
local _mapPtsX, _mapPtsY, _mapSimpX, _mapSimpY = {}, {}, {}, {}
local _mmPtsX, _mmPtsY, _mmSimpX, _mmSimpY = {}, {}, {}, {}
local _clipAX, _clipAY, _clipBX, _clipBY = {}, {}, {}, {}
local MAX_MAP_DASHES = 160
local MAX_MINIMAP_DASHES = 96
local MAX_BRANCH_MAP_DASHES = 320
local MAX_BRANCH_MINIMAP_DASHES = 160
local MAX_PREVIEW_MAP_DASHES = 320
MapLines.worldPool = {}
MapLines.worldAreaPool = {}
MapLines.worldFillPool = {}
MapLines.worldBranchPool = {}
MapLines.worldPreviewPool = {}
MapLines.worldOverlayPool = {}
MapLines.worldOverlayAreaPool = {}
MapLines.worldOverlayFillPool = {}
MapLines.battlefieldPool = {}
MapLines.battlefieldAreaPool = {}
MapLines.battlefieldFillPool = {}
MapLines.battlefieldBranchPool = {}
MapLines.battlefieldPreviewPool = {}
MapLines.battlefieldOverlayPool = {}
MapLines.battlefieldOverlayAreaPool = {}
MapLines.battlefieldOverlayFillPool = {}
MapLines.minimapPool = {}
MapLines.minimapAreaPool = {}
MapLines.minimapFillPool = {}
MapLines.minimapBranchPool = {}
MapLines.minimapOverlayPool = {}
MapLines.minimapOverlayAreaPool = {}
MapLines.minimapOverlayFillPool = {}
MapLines._staticAreaKeys = {}
MapLines.rawPoints = {}
MapLines.smoothPoints = {}
MapLines.previewLegs = nil
MapLines.overlayPoints = nil
MapLines.overlayKind = "pickup_overlay"
MapLines.overlayMarker = nil
MapLines.overlayArea = nil
MapLines.suppressed = false
MapLines.isTravelPhase = false
MapLines.routeKind = "walk"
MapLines.targetMarker = nil
MapLines.objectiveAreas = nil
MapLines._worldHooked = false
MapLines._bfmHooked = false
MapLines._batchDepth = 0
MapLines._batchDirty = false
local _fastPosScratch = { _isWorld = true }

function MapLines:BeginBatch()
    self._batchDepth = (self._batchDepth or 0) + 1
end

function MapLines:EndBatch(deferIfBusy)
    local d = (self._batchDepth or 0) - 1
    if d < 0 then d = 0 end
    self._batchDepth = d
    if d == 0 and self._batchDirty then
        self._batchDirty = false
        if deferIfBusy == true and _G.C_Timer and type(_G.C_Timer.After) == "function"
            and CR.BackgroundScheduler and CR.BackgroundScheduler._onUpdateActive
        then
            if not self._deferredRefreshPending then
                self._deferredRefreshPending = true
                _G.C_Timer.After(0, function()
                    self._deferredRefreshPending = nil
                    self:RefreshNow()
                end)
            end
        else
            self:RefreshNow()
        end
    end
end

function MapLines:RequestRefresh(coalesceDelay)
    if (self._batchDepth or 0) > 0 then
        self:RefreshNow()
        return
    end
    local delay = (type(coalesceDelay) == "number" and coalesceDelay > 0) and coalesceDelay or 0
    local sched = CR.BackgroundScheduler
    if _G.C_Timer and type(_G.C_Timer.After) == "function" then
        local busyFrame = sched and sched._onUpdateActive == true and sched.frameSeq ~= nil
            and ((self._lastExecutedFrameSeq ~= nil and self._lastExecutedFrameSeq == sched.frameSeq)
                or (sched.usedFrameSeq ~= nil and sched.usedFrameSeq == sched.frameSeq))
        if delay > 0 or busyFrame then
            if self._deferredRefreshPending then
                return
            end
            self._deferredRefreshPending = true
            _G.C_Timer.After(delay, function()
                self._deferredRefreshPending = nil
                self:RefreshNow()
            end)
            if CR.Profiler and CR.Profiler.IncCounter then
                CR.Profiler:IncCounter("maplines.refreshCoalesced")
            end
            return
        end
    end
    self:RefreshNow()
end

local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

--- Produces a geometry-safe smoothed polyline using sagitta- and chord-clamped quadratic Bezier corner rounding.
function MapLines:SmoothPolyline(points, subdivisions)
    if type(points) ~= "table" or #points <= 2 then
        return points or {}
    end
    subdivisions = subdivisions or 4
    if subdivisions <= 1 then
        return points
    end
    local n = #points
    local out = { points[1] }
    for i = 2, n - 1 do
        local p0 = points[i - 1]
        local p1 = points[i]
        local p2 = points[i + 1]
        if type(p0) ~= "table" or type(p1) ~= "table" or type(p2) ~= "table"
            or type(p0.x) ~= "number" or type(p0.y) ~= "number"
            or type(p1.x) ~= "number" or type(p1.y) ~= "number"
            or type(p2.x) ~= "number" or type(p2.y) ~= "number"
            or p0.instanceID ~= p1.instanceID or p2.instanceID ~= p1.instanceID
        then
            out[#out + 1] = p1
        else
            local isMapPct = (p1.coordSpace == "map")
                or (p1.uiMapID ~= nil and math.abs(p1.x or 0) <= 100 and math.abs(p1.y or 0) <= 100 and p1.mapX == nil)
            local minSeg = isMapPct and 0.15 or 3.0
            local tightThresh = isMapPct and 0.45 or 9.0
            local maxCut = isMapPct and 0.60 or 8.5
            local tightMaxCut = isMapPct and 0.25 or 3.5
            local maxSag = isMapPct and 0.10 or 1.35
            local tightSag = isMapPct and 0.05 or 0.60
            local minCut = isMapPct and 0.04 or 0.8

            local dx1 = p1.x - p0.x
            local dy1 = p1.y - p0.y
            local L1 = math.sqrt(dx1 * dx1 + dy1 * dy1)
            local dx2 = p2.x - p1.x
            local dy2 = p2.y - p1.y
            local L2 = math.sqrt(dx2 * dx2 + dy2 * dy2)
            if L1 < minSeg or L2 < minSeg then
                out[#out + 1] = p1
            else
                local u1x, u1y = dx1 / L1, dy1 / L1
                local u2x, u2y = dx2 / L2, dy2 / L2
                local dot = Clamp(u1x * u2x + u1y * u2y, -1.0, 1.0)
                if dot > 0.996 or dot < -0.55 then
                    out[#out + 1] = p1
                else
                    local sinHalf = math.sqrt(math.max(0, (1.0 - dot) * 0.5))
                    local isTight = (math.min(L1, L2) < tightThresh)
                        or (type(p0.z) == "number" and type(p1.z) == "number" and math.abs(p1.z - p0.z) > 2.5)
                        or (type(p1.z) == "number" and type(p2.z) == "number" and math.abs(p2.z - p1.z) > 2.5)
                    local sagCap = isTight and tightSag or maxSag
                    local cutCap = isTight and tightMaxCut or maxCut
                    local dSag = (2.0 * sagCap) / math.max(0.12, sinHalf)
                    local d = math.min(cutCap, 0.32 * L1, 0.32 * L2, dSag)
                    if d < minCut then
                        out[#out + 1] = p1
                    else
                        local f1 = d / L1
                        local f2 = d / L2
                        local q1x = p1.x - u1x * d
                        local q1y = p1.y - u1y * d
                        local q2x = p1.x + u2x * d
                        local q2y = p1.y + u2y * d
                        local hasZ = (type(p0.z) == "number" and type(p1.z) == "number" and type(p2.z) == "number")
                        local q1z = hasZ and (p1.z + (p0.z - p1.z) * f1) or p1.z
                        local q2z = hasZ and (p1.z + (p2.z - p1.z) * f2) or p1.z
                        local hasMap = (p1.uiMapID ~= nil and p0.uiMapID == p1.uiMapID and p2.uiMapID == p1.uiMapID
                            and type(p0.mapX) == "number" and type(p1.mapX) == "number" and type(p2.mapX) == "number"
                            and type(p0.mapY) == "number" and type(p1.mapY) == "number" and type(p2.mapY) == "number")
                        local q1mx, q1my, q2mx, q2my
                        if hasMap then
                            q1mx = p1.mapX + (p0.mapX - p1.mapX) * f1
                            q1my = p1.mapY + (p0.mapY - p1.mapY) * f1
                            q2mx = p1.mapX + (p2.mapX - p1.mapX) * f2
                            q2my = p1.mapY + (p2.mapY - p1.mapY) * f2
                        end
                        local steps = math.min(subdivisions, (d >= (isMapPct and 0.30 or 5.0)) and 4 or ((d >= (isMapPct and 0.14 or 2.2)) and 3 or 2))
                        for s = 0, steps do
                            local t = s / steps
                            local om = 1.0 - t
                            local w0 = om * om
                            local w1 = 2.0 * om * t
                            local w2 = t * t
                            local pt = {
                                x = w0 * q1x + w1 * p1.x + w2 * q2x,
                                y = w0 * q1y + w1 * p1.y + w2 * q2y,
                                z = hasZ and (w0 * q1z + w1 * p1.z + w2 * q2z) or p1.z,
                                uiMapID = p1.uiMapID,
                                instanceID = p1.instanceID or 1,
                                coordSpace = p1.coordSpace,
                            }
                            if hasMap then
                                pt.mapX = w0 * q1mx + w1 * p1.mapX + w2 * q2mx
                                pt.mapY = w0 * q1my + w1 * p1.mapY + w2 * q2my
                            end
                            out[#out + 1] = pt
                        end
                    end
                end
            end
        end
    end
    out[#out + 1] = points[n]
    return out
end

function MapLines:GetEffectiveUpdateInterval()
    if _G.InCombatLockdown and _G.InCombatLockdown() == true then
        return 0.10
    end
    local lastMs = self._lastRefreshMs or 0
    if lastMs >= 4.0 then
        return 0.12
    end
    local sched = CR.BackgroundScheduler
    if sched and sched.GetHeadroomFactor and sched:GetHeadroomFactor() >= 0.5 and lastMs < 2.5 then
        return 0.05
    end
    return 0.08
end

local function ComputeWorldBBox(verts)
    if type(verts) ~= "table" or #verts == 0 then return nil end
    local minX, maxX = math.huge, -math.huge
    local minY, maxY = math.huge, -math.huge
    for i = 1, #verts do
        local v = verts[i]
        if v and type(v.x) == "number" and type(v.y) == "number" then
            if v.x < minX then minX = v.x end
            if v.x > maxX then maxX = v.x end
            if v.y < minY then minY = v.y end
            if v.y > maxY then maxY = v.y end
        end
    end
    if minX > maxX then return nil end
    return { minX = minX, maxX = maxX, minY = minY, maxY = maxY }
end

local function PreResolveWorldList(pts)
    if type(pts) ~= "table" or #pts == 0 then return {} end
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local out = {}
    local allWorld = true
    for i, pt in ipairs(pts) do
        local wp = (net and net.ToWorldPos and net:ToWorldPos(pt)) or pt
        out[i] = wp
        if not (wp and wp._isWorld == true) then
            allWorld = false
        end
    end
    out._crAllWorld = allWorld
    return out
end

function MapLines:SetRoute(points, suppressed, isTravelPhase, routeKind)
    self.rawPoints = points or {}
    self.routeKind = routeKind or "walk"
    local n = #self.rawPoints
    local isDashed = self:GetRouteStyle(self.routeKind).dashed == true
    local sub = isDashed and 1 or (n >= 80 and 2 or (n >= 40 and 3 or 4))
    self.smoothPoints = self:SmoothPolyline(self.rawPoints, sub)
    self.smoothWorldPoints = PreResolveWorldList(self.smoothPoints)
    self.suppressed = suppressed == true
    if isTravelPhase ~= nil then
        self.isTravelPhase = isTravelPhase == true
    end
    self._revision = (self._revision or 0) + 1
    self._lastRefreshKey = nil
    self._liveMainSeg = nil
    self:RequestRefresh()
end

function MapLines:SetObjectiveAreas(areas, skipRefresh)
    local normalized = (type(areas) == "table" and #areas > 0) and areas or nil
    if self.objectiveAreas == normalized then
        if not skipRefresh then
            self:RequestRefresh()
        end
        return
    end
    self.objectiveAreas = normalized
    if self.objectiveAreas then
        local net = CR.Navigation and CR.Navigation.TravelNetwork
        for _, area in ipairs(self.objectiveAreas) do
            if type(area.outline) == "table" and not area._worldOutline then
                area._worldOutline = PreResolveWorldList(area.outline)
            end
            if area.center and net and net.ToWorldPos and not area._worldCenter then
                area._worldCenter = net:ToWorldPos(area.center) or area.center
            end
        end
    end
    self._revision = (self._revision or 0) + 1
    self._areasRev = (self._areasRev or 0) + 1
    self._lastRefreshKey = nil
    self._liveMainSeg = nil
    self._liveOverlaySeg = nil
    self._wmRenderState = nil
    self._bfmRenderState = nil
    self._staticAreaKeys = {}
    self._staticAreaStates = nil
    if not self.objectiveAreas then
        self:HideAreaTooltip()
    end
    if not skipRefresh then
        self:RequestRefresh()
    end
end

function MapLines:SetTargetMarker(marker)
    self.targetMarker = marker
    self._lastRefreshKey = nil
    self:RequestRefresh()
end

function MapLines:SetOverlayRoute(points, marker, styleKind, skipRefresh, overlayArea)
    local hasPts = (type(points) == "table" and #points >= 2)
    self.overlayKind = styleKind or "pickup_overlay"
    local ovPts = (hasPts and #points >= 3) and self:SmoothPolyline(points, (#points >= 60) and 2 or 3) or points
    self.overlayPoints = hasPts and PreResolveWorldList(ovPts) or nil
    self.overlayWorldPoints = self.overlayPoints
    self.overlayMarker = marker
    if type(overlayArea) == "table" and type(overlayArea.outline) == "table" and #overlayArea.outline >= 3 then
        overlayArea._worldOutline = PreResolveWorldList(overlayArea.outline)
        overlayArea._worldBBox = ComputeWorldBBox(overlayArea._worldOutline)
        self.overlayArea = overlayArea
    else
        self.overlayArea = nil
        self:HidePool(self.worldOverlayAreaPool)
        self:HidePool(self.worldOverlayFillPool)
        self:HidePool(self.battlefieldOverlayAreaPool)
        self:HidePool(self.battlefieldOverlayFillPool)
        self:HidePool(self.minimapOverlayAreaPool)
        self:HidePool(self.minimapOverlayFillPool)
    end
    self._revision = (self._revision or 0) + 1
    self._overlayAreaRev = (self._overlayAreaRev or 0) + 1
    self._lastRefreshKey = nil
    self._liveOverlaySeg = nil
    self._staticOverlayAreaStates = nil
    if not skipRefresh then
        self:RequestRefresh()
    end
end

function MapLines:SetPreviewLegs(legs, skipRefresh)
    if type(legs) ~= "table" then
        self:ClearPreviewLegs(skipRefresh)
        return
    end
    local clean = {}
    for _, leg in pairs(legs) do
        local pts = leg and leg.points
        if type(pts) == "table" and #pts >= 2 then
            clean[#clean + 1] = { points = PreResolveWorldList(pts) }
        end
    end
    self.previewLegs = (#clean > 0) and clean or nil
    self._previewRev = (self._previewRev or 0) + 1
    self._staticPreviewStates = nil
    if not self.previewLegs then
        self:HidePool(self.worldPreviewPool)
        self:HidePool(self.battlefieldPreviewPool)
    end
    self._lastRefreshKey = nil
    if not skipRefresh then
        self:RequestRefresh(0.10)
    end
end

function MapLines:ClearPreviewLegs(skipRefresh)
    local had = (self.previewLegs ~= nil)
    self.previewLegs = nil
    self._previewRev = (self._previewRev or 0) + 1
    self._staticPreviewStates = nil
    self:HidePool(self.worldPreviewPool)
    self:HidePool(self.battlefieldPreviewPool)
    if had then
        self._lastRefreshKey = nil
        if not skipRefresh then
            self:RequestRefresh()
        end
    end
end

function MapLines:ClearOverlayRoute(skipRefresh)
    local had = (self.overlayPoints ~= nil or self.overlayMarker ~= nil or self.overlayArea ~= nil)
    self.overlayPoints = nil
    self.overlayWorldPoints = nil
    self.overlayMarker = nil
    self.overlayArea = nil
    self.overlayKind = "pickup_overlay"
    self:HidePool(self.worldOverlayPool)
    self:HidePool(self.worldOverlayAreaPool)
    self:HidePool(self.worldOverlayFillPool)
    self:HidePool(self.battlefieldOverlayPool)
    self:HidePool(self.battlefieldOverlayAreaPool)
    self:HidePool(self.battlefieldOverlayFillPool)
    self:HidePool(self.minimapOverlayPool)
    self:HidePool(self.minimapOverlayAreaPool)
    self:HidePool(self.minimapOverlayFillPool)
    if self.worldOverlayMarker and self.worldOverlayMarker.Hide then self.worldOverlayMarker:Hide() end
    if self.battlefieldOverlayMarker and self.battlefieldOverlayMarker.Hide then self.battlefieldOverlayMarker:Hide() end
    if self.minimapOverlayMarker and self.minimapOverlayMarker.Hide then self.minimapOverlayMarker:Hide() end
    self._liveOverlaySeg = nil
    self._overlayAreaRev = (self._overlayAreaRev or 0) + 1
    self._staticOverlayAreaStates = nil
    if had then
        self._revision = (self._revision or 0) + 1
        self._lastRefreshKey = nil
        if not skipRefresh then
            self:RequestRefresh()
        end
    end
end

function MapLines:HideMarkers()
    if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
    if self.battlefieldMarker and self.battlefieldMarker.Hide then self.battlefieldMarker:Hide() end
    if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
    if self.worldOverlayMarker and self.worldOverlayMarker.Hide then self.worldOverlayMarker:Hide() end
    if self.battlefieldOverlayMarker and self.battlefieldOverlayMarker.Hide then self.battlefieldOverlayMarker:Hide() end
    if self.minimapOverlayMarker and self.minimapOverlayMarker.Hide then self.minimapOverlayMarker:Hide() end
    self:HideAreaTooltip()
end

function MapLines:Clear()
    self.rawPoints = {}
    self.smoothPoints = {}
    self.smoothWorldPoints = {}
    self.suppressed = false
    self.isTravelPhase = false
    self.routeKind = "walk"
    self.targetMarker = nil
    self.objectiveAreas = nil
    self._lastRefreshKey = nil
    self._liveMainSeg = nil
    self._liveOverlaySeg = nil
    self._wmRenderState = nil
    self._bfmRenderState = nil
    self._staticAreaKeys = {}
    self._areasRev = (self._areasRev or 0) + 1
    self._overlayAreaRev = (self._overlayAreaRev or 0) + 1
    self._staticAreaStates = nil
    self._staticOverlayAreaStates = nil
    self._staticPreviewStates = nil
    self._lastStaticAreaRedraw = nil
    self._lastAreaSuppressed = nil
    self._lastAreaEvalX = nil
    self._lastAreaEvalY = nil
    self._lastAreaEvalRev = nil
    self:HidePool(self.worldPool)
    self:HidePool(self.worldAreaPool)
    self:HidePool(self.worldFillPool)
    self:HidePool(self.worldBranchPool)
    self:HidePool(self.battlefieldPool)
    self:HidePool(self.battlefieldAreaPool)
    self:HidePool(self.battlefieldFillPool)
    self:HidePool(self.battlefieldBranchPool)
    self:HidePool(self.minimapPool)
    self:HidePool(self.minimapAreaPool)
    self:HidePool(self.minimapFillPool)
    self:HidePool(self.minimapBranchPool)
    self:ClearPreviewLegs(true)
    self:ClearOverlayRoute(true)
    self:HideMarkers()
end

function MapLines:HidePool(pool)
    for _, entry in ipairs(pool or {}) do
        if entry and entry._crHidden ~= true then
            if entry.line and entry.line.Hide then entry.line:Hide() end
            if entry.cap and entry.cap.Hide then entry.cap:Hide() end
            if entry.Hide then entry:Hide() end
            entry._crHidden = true
            entry._crLineShown = false
            entry._crCapShown = false
            entry._crTexShown = false
        end
    end
end

local function QueryPinLevelStart(mapFrame, levelType)
    if not mapFrame or type(mapFrame.GetPinFrameLevelsManager) ~= "function" then return nil end
    local okM, mgr = pcall(mapFrame.GetPinFrameLevelsManager, mapFrame)
    if not okM or not mgr or type(mgr.GetFrameLevelStart) ~= "function" then return nil end
    local okL, val = pcall(mgr.GetFrameLevelStart, mgr, levelType)
    if okL and IsSafeNumber(val) then
        return val
    end
    return nil
end

function MapLines:EnsureMapLineFrame(mapFrame, fieldName, canvas)
    if not canvas then return nil end
    local frame = self[fieldName]
    if not frame and _G.CreateFrame then
        frame = _G.CreateFrame("Frame", nil, canvas)
        frame:SetAllPoints(canvas)
        if frame.EnableMouse then frame:EnableMouse(false) end
        self[fieldName] = frame
    elseif frame then
        if frame.GetParent and frame:GetParent() ~= canvas and frame.SetParent then
            frame:SetParent(canvas)
            if frame.ClearAllPoints then frame:ClearAllPoints() end
            frame:SetAllPoints(canvas)
        end
        if frame.EnableMouse then frame:EnableMouse(false) end
    end
    if frame and frame.SetFrameLevel then
        local curMapID = (mapFrame and mapFrame.GetMapID and mapFrame:GetMapID()) or 0
        local canvasLevel = canvas.GetFrameLevel and canvas:GetFrameLevel()
        local cLvl = IsSafeNumber(canvasLevel) and canvasLevel or 1
        local level
        if frame._pinLevelMapID == curMapID and frame._pinCanvasLevel == cLvl and frame._pinResolvedLevel then
            level = frame._pinResolvedLevel
        else
            level = cLvl + 20
            local pHighlight = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
            local pPoi = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_AREA_POI")
            local pActive = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_ACTIVE_QUEST")
            if pHighlight and pHighlight > level then level = pHighlight end
            if pPoi and pPoi > level then level = pPoi end
            if pActive and pActive > level then level = pActive end
            level = math.max(level, 2020)
            frame._pinLevelMapID = curMapID
            frame._pinCanvasLevel = cLvl
            frame._pinResolvedLevel = level
        end
        local curLevel = frame.GetFrameLevel and frame:GetFrameLevel()
        if curLevel ~= level then
            frame:SetFrameLevel(level)
        end
    end
    if frame and frame.Show then frame:Show() end
    return frame or canvas
end

function MapLines:EnsureWorldLineFrame(canvas)
    return self:EnsureMapLineFrame(_G.WorldMapFrame, "worldLineFrame", canvas)
end

function MapLines:EnsureMinimapLineFrame(mm)
    if not mm then return nil end
    local frame = self.minimapLineFrame
    if not frame and _G.CreateFrame then
        frame = _G.CreateFrame("Frame", nil, mm)
        if frame then
            if frame.SetAllPoints then frame:SetAllPoints(mm) end
            if frame.EnableMouse then frame:EnableMouse(false) end
            if frame.Show then frame:Show() end
            frame._crInitParent = mm
            frame._crShown = true
            self.minimapLineFrame = frame
        end
    elseif frame then
        if frame.GetParent and frame:GetParent() ~= mm and frame.SetParent then
            frame:SetParent(mm)
            if frame.ClearAllPoints then frame:ClearAllPoints() end
            if frame.SetAllPoints then frame:SetAllPoints(mm) end
            if frame.EnableMouse then frame:EnableMouse(false) end
            frame._crInitParent = mm
            frame._crShown = false
        elseif frame._crInitParent ~= mm then
            if frame.EnableMouse then frame:EnableMouse(false) end
            frame._crInitParent = mm
        end
    end
    if frame and frame.SetFrameStrata and mm.GetFrameStrata then
        local mmStrata = mm:GetFrameStrata()
        if type(mmStrata) == "string" and mmStrata ~= "" and frame._lastStrata ~= mmStrata then
            frame._lastStrata = mmStrata
            pcall(frame.SetFrameStrata, frame, mmStrata)
        end
    end
    if frame and frame.SetFrameLevel then
        local mmLevel = (mm.GetFrameLevel and mm:GetFrameLevel()) or 1
        local level = math.max(1, (IsSafeNumber(mmLevel) and mmLevel or 1) + 1)
        local curLevel = frame.GetFrameLevel and frame:GetFrameLevel()
        if curLevel ~= level then
            frame:SetFrameLevel(level)
        end
    end
    if frame and not frame._crShown and frame.Show then
        frame:Show()
        frame._crShown = true
    end
    return frame or mm
end

local function ConfigureMarkerButton(btn, title, subtitle, dropLines)
    btn.markerTitle = title
    btn.markerSubtitle = subtitle
    btn.markerDropLines = dropLines
end

local function SetSinglePointFast(obj, point, relTo, relPoint, x, y)
    if not obj or not obj.SetPoint then return end
    local qx = math.floor((x or 0) * 4 + 0.5)
    local qy = math.floor((y or 0) * 4 + 0.5)
    if obj._crAnchorInit == true
        and obj._crPt == point and obj._crRel == relTo and obj._crRelPt == relPoint
        and obj._crQX == qx and obj._crQY == qy
    then
        return
    end
    if obj._crAnchorInit == true and (obj._crPt ~= point or obj._crRel ~= relTo or obj._crRelPt ~= relPoint) then
        if obj.ClearAllPoints then obj:ClearAllPoints() end
    end
    obj._crAnchorInit = true
    obj._crPt = point
    obj._crRel = relTo
    obj._crRelPt = relPoint
    obj._crQX = qx
    obj._crQY = qy
    obj:SetPoint(point, relTo, relPoint, x, y)
end

local function SetSizeFast(obj, w, h)
    if not obj or not obj.SetSize then return end
    local qw = math.floor((w or 0) * 4 + 0.5)
    local qh = math.floor((h or 0) * 4 + 0.5)
    if obj._crQW == qw and obj._crQH == qh then return end
    obj._crQW = qw
    obj._crQH = qh
    obj:SetSize(w, h)
end

local function SetThicknessFast(line, t)
    if not line or not line.SetThickness then return end
    local qt = math.floor((t or 0) * 20 + 0.5)
    if line._crQT == qt then return end
    line._crQT = qt
    line:SetThickness(t)
end

local function SetLineEndpointsFast(line, point, relTo, sx, sy, ex, ey)
    if not line then return end
    local qsx = math.floor((sx or 0) * 4 + 0.5)
    local qsy = math.floor((sy or 0) * 4 + 0.5)
    local qex = math.floor((ex or 0) * 4 + 0.5)
    local qey = math.floor((ey or 0) * 4 + 0.5)
    local baseChanged = (line._crPt ~= point or line._crRel ~= relTo)
    if baseChanged or line._crQSX ~= qsx or line._crQSY ~= qsy then
        line._crQSX = qsx
        line._crQSY = qsy
        if line.SetStartPoint then line:SetStartPoint(point, relTo, sx, sy) end
    end
    if baseChanged or line._crQEX ~= qex or line._crQEY ~= qey then
        line._crQEX = qex
        line._crQEY = qey
        if line.SetEndPoint then line:SetEndPoint(point, relTo, ex, ey) end
    end
    line._crPt = point
    line._crRel = relTo
end

local RING_SEGMENTS = 16
local function ApplyRingGeometry(btn, size, color)
    if not btn or not btn.CreateLine then return false end
    local sizeQ = math.floor((size or 0) * 20 + 0.5)
    local c1, c2, c3, c4 = color[1], color[2], color[3], color[4] or 1.0
    if btn._ringShown == true and btn._ringSizeQ == sizeQ
        and btn._ringR == c1 and btn._ringG == c2 and btn._ringB == c3 and btn._ringA == c4
        and btn.ringSegs and #btn.ringSegs >= RING_SEGMENTS
    then
        return true
    end
    if not btn.ringSegs then
        btn.ringSegs = {}
        for i = 1, RING_SEGMENTS do
            local line = btn:CreateLine(nil, "ARTWORK")
            if line then
                btn.ringSegs[i] = line
            end
        end
    end
    if #btn.ringSegs < RING_SEGMENTS then return false end
    local rad = math.max(8, size * 0.54)
    local thick = math.max(1.8, math.min(3.0, size * 0.11))
    local step = (2 * math.pi) / RING_SEGMENTS
    for i = 1, RING_SEGMENTS do
        local a0 = (i - 1) * step
        local a1 = i * step
        local line = btn.ringSegs[i]
        SetThicknessFast(line, thick)
        if line.SetColorTexture then
            line:SetColorTexture(c1, c2, c3, c4)
        elseif line.SetVertexColor then
            line:SetVertexColor(c1, c2, c3, c4)
        end
        SetLineEndpointsFast(line, "CENTER", btn, math.cos(a0) * rad, math.sin(a0) * rad, math.cos(a1) * rad, math.sin(a1) * rad)
        line:Show()
    end
    btn._ringShown = true
    btn._ringSizeQ = sizeQ
    btn._ringR, btn._ringG, btn._ringB, btn._ringA = c1, c2, c3, c4
    return true
end

local function UpdateMarkerElevation(marker, elevDir, elevDz, markerSize, color)
    if not marker then return end
    if elevDir ~= "up" and elevDir ~= "down" then
        if marker._elevDir ~= nil then
            if marker.elevArrow and marker.elevArrow.Hide then
                marker.elevArrow:Hide()
            end
            marker._elevDir = nil
            marker._elevDz = nil
            marker._elevShown = false
        end
        return
    end
    local aSize = math.max(8, math.min(13, math.floor((markerSize or 14) * 0.58 + 0.5)))
    local mc = color or { 1.0, 0.90, 0.28, 1.0 }
    local c1, c2, c3 = mc[1] or 1.0, mc[2] or 0.90, mc[3] or 0.28
    if marker._elevShown == true and marker._elevDir == elevDir and marker._elevSizeQ == aSize
        and marker._elevColR == c1 and marker._elevColG == c2 and marker._elevColB == c3
    then
        marker._elevDz = elevDz
        return
    end
    if not marker.elevArrow and marker.CreateTexture then
        local ea = marker:CreateTexture(nil, "OVERLAY", nil, 3)
        if ea and ea.SetTexture then
            ea:SetTexture(MapLines.MINIMAP_CHEVRON_TEXTURE)
        end
        marker.elevArrow = ea
    end
    local ea = marker.elevArrow
    if not ea then return end
    SetSizeFast(ea, aSize, aSize)
    if ea.SetVertexColor and (marker._elevColR ~= c1 or marker._elevColG ~= c2 or marker._elevColB ~= c3) then
        ea:SetVertexColor(c1, c2, c3, 1.0)
    end
    if elevDir == "up" then
        SetSinglePointFast(ea, "BOTTOM", marker, "TOP", 0, 1)
        if ea.SetRotation and ea._crRot ~= 0 then ea._crRot = 0; ea:SetRotation(0) end
    else
        SetSinglePointFast(ea, "TOP", marker, "BOTTOM", 0, -1)
        if ea.SetRotation and ea._crRot ~= math.pi then ea._crRot = math.pi; ea:SetRotation(math.pi) end
    end
    if not marker._elevShown and ea.Show then ea:Show() end
    marker._elevDir = elevDir
    marker._elevDz = elevDz
    marker._elevSizeQ = aSize
    marker._elevColR, marker._elevColG, marker._elevColB = c1, c2, c3
    marker._elevShown = true
end

local function HideRingGeometry(btn)
    if btn then
        btn._ringShown = false
        if type(btn.ringSegs) == "table" then
            for i = 1, #btn.ringSegs do
                if btn.ringSegs[i] and btn.ringSegs[i].Hide then
                    btn.ringSegs[i]:Hide()
                end
            end
        end
    end
end

local function ApplyBadgeIcon(btn, size, iconTexture, iconCrop)
    if not btn then return false end
    if type(iconTexture) ~= "string" or iconTexture == "" then
        if btn.badgeIcon and btn.badgeIcon.Hide then
            btn.badgeIcon:Hide()
        end
        btn._badgeIconTex = nil
        return false
    end
    if not btn.badgeIcon and btn.CreateTexture then
        btn.badgeIcon = btn:CreateTexture(nil, "OVERLAY", nil, 1)
    end
    local bi = btn.badgeIcon
    if not bi then return false end
    local iSize = math.max(10, math.floor((size or 18) * 0.78 + 0.5))
    SetSizeFast(bi, iSize, iSize)
    SetSinglePointFast(bi, "CENTER", btn, "CENTER", 0, 0)
    if btn._badgeIconTex ~= iconTexture and bi.SetTexture then
        bi:SetTexture(iconTexture)
        btn._badgeIconTex = iconTexture
    end
    if bi.SetTexCoord then
        if iconCrop == true then
            bi:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        else
            bi:SetTexCoord(0, 1, 0, 1)
        end
    end
    if iconCrop == true and btn.CreateMaskTexture and bi.AddMaskTexture then
        if not btn.badgeIconMask then
            local m = btn:CreateMaskTexture()
            if m then
                if m.SetTexture then m:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE") end
                if m.SetAllPoints then m:SetAllPoints(bi) end
                btn.badgeIconMask = m
            end
        end
        if btn.badgeIconMask and not btn._badgeIconMasked then
            bi:AddMaskTexture(btn.badgeIconMask)
            btn._badgeIconMasked = true
        end
    elseif btn.badgeIconMask and btn._badgeIconMasked and bi.RemoveMaskTexture then
        bi:RemoveMaskTexture(btn.badgeIconMask)
        btn._badgeIconMasked = false
    end
    if bi.Show then bi:Show() end
    return true
end

local function EnsureMarkerFrame(existing, parent, size, level, badgeText, color, ringOnly, iconTexture, iconCrop)
    local mc = color or MapLines.MARKER_COLOR
    local hasIcon = (not ringOnly) and (type(iconTexture) == "string" and iconTexture ~= "")
    if not existing and parent and _G.CreateFrame then
        local btn = _G.CreateFrame("Button", nil, parent)
        btn:SetSize(size, size)
        if level and btn.SetFrameLevel then
            btn:SetFrameLevel(level)
        end
        btn:EnableMouse(not ringOnly)
        local tex = btn:CreateTexture(nil, "OVERLAY")
        tex:SetTexture(MapLines.MARKER_TEXTURE)
        tex:SetAllPoints(btn)
        tex:SetVertexColor(mc[1], mc[2], mc[3], mc[4])
        btn.icon = tex
        if badgeText ~= nil then
            local text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            text:SetPoint("CENTER", btn, "CENTER", 0, 0)
            text:SetTextColor(1, 1, 1, 1)
            text:SetText(badgeText)
            btn.text = text
        end
        btn:SetScript("OnEnter", function(selfBtn)
            if not _G.GameTooltip or not selfBtn.markerTitle or selfBtn.markerTitle == "" then return end
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_BOTTOM")
            _G.GameTooltip:SetText(selfBtn.markerTitle, 1.00, 0.84, 0.20)
            if selfBtn.markerSubtitle and selfBtn.markerSubtitle ~= "" then
                _G.GameTooltip:AddLine(selfBtn.markerSubtitle, 1, 0.92, 0.72, true)
            end
            if type(selfBtn.markerDropLines) == "table" then
                for _, dLine in ipairs(selfBtn.markerDropLines) do
                    if type(dLine) == "string" and dLine ~= "" then
                        _G.GameTooltip:AddLine(dLine, 0.72, 0.88, 1.0, true)
                    end
                end
            end
            if selfBtn._elevDir == "up" and type(selfBtn._elevDz) == "number" then
                _G.GameTooltip:AddLine(string.format("Elevation: %d yds above you", math.floor(math.abs(selfBtn._elevDz) + 0.5)), 0.65, 0.95, 1.0, true)
            elseif selfBtn._elevDir == "down" and type(selfBtn._elevDz) == "number" then
                _G.GameTooltip:AddLine(string.format("Elevation: %d yds below you", math.floor(math.abs(selfBtn._elevDz) + 0.5)), 0.65, 0.95, 1.0, true)
            end
            _G.GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        if ringOnly then
            local drewRing = ApplyRingGeometry(btn, size, mc)
            if drewRing and btn.icon and btn.icon.Hide then btn.icon:Hide() end
            ApplyBadgeIcon(btn, size, nil)
            if btn.text and btn.text.Hide then btn.text:Hide() end
            btn._iconMode = false
        elseif hasIcon then
            ApplyRingGeometry(btn, size, MapLines.MARKER_COLOR)
            if btn.icon then
                if btn.icon.SetVertexColor then btn.icon:SetVertexColor(0.08, 0.07, 0.05, 0.78) end
                if btn.icon.Show then btn.icon:Show() end
            end
            ApplyBadgeIcon(btn, size, iconTexture, iconCrop)
            if btn.text and btn.text.Hide then btn.text:Hide() end
            btn._iconMode = true
        else
            ApplyBadgeIcon(btn, size, nil)
            btn._iconMode = false
        end
        btn._ringOnly = (ringOnly == true)
        btn:Hide()
        return btn
    end
    if existing then
        if existing.GetParent and existing:GetParent() ~= parent and existing.SetParent then
            existing:SetParent(parent)
        end
        if level and existing.SetFrameLevel then
            local curLvl = existing.GetFrameLevel and existing:GetFrameLevel()
            if curLvl ~= level then
                existing:SetFrameLevel(level)
            end
        end
        SetSizeFast(existing, size, size)
        local c1, c2, c3, c4 = mc[1], mc[2], mc[3], mc[4]
        local roFlag = (ringOnly == true)
        local szQ = math.floor((size or 0) * 20 + 0.5)
        if existing._crRingOnly == roFlag and existing._crHasIcon == hasIcon
            and existing._crIconTex == iconTexture and existing._crIconCrop == iconCrop
            and existing._crBadge == badgeText and existing._crSizeQ == szQ
            and existing._crColR == c1 and existing._crColG == c2 and existing._crColB == c3 and existing._crColA == c4
        then
            return existing
        end
        if existing.EnableMouse and existing._crRingOnly ~= roFlag then
            existing:EnableMouse(not roFlag)
        end
        if ringOnly then
            local drewRing = ApplyRingGeometry(existing, size, mc)
            if drewRing and existing.icon and existing.icon.Hide then
                existing.icon:Hide()
            elseif existing.icon then
                if existing.icon.SetVertexColor then existing.icon:SetVertexColor(c1, c2, c3, c4) end
                if existing.icon.Show then existing.icon:Show() end
            end
            ApplyBadgeIcon(existing, size, nil)
            if existing.text and existing.text.Hide then existing.text:Hide() end
            existing._iconMode = false
        elseif hasIcon then
            ApplyRingGeometry(existing, size, MapLines.MARKER_COLOR)
            if existing.icon then
                if existing.icon.SetVertexColor then existing.icon:SetVertexColor(0.08, 0.07, 0.05, 0.78) end
                if existing.icon.Show then existing.icon:Show() end
            end
            ApplyBadgeIcon(existing, size, iconTexture, iconCrop)
            if existing.text and existing.text.Hide then existing.text:Hide() end
            existing._iconMode = true
        else
            HideRingGeometry(existing)
            ApplyBadgeIcon(existing, size, nil)
            if existing.icon then
                if existing.icon.SetVertexColor then existing.icon:SetVertexColor(c1, c2, c3, c4) end
                if existing.icon.Show then existing.icon:Show() end
            end
            if existing.text then
                if badgeText ~= nil then existing.text:SetText(badgeText) end
                if existing.text.Show then existing.text:Show() end
            end
            existing._iconMode = false
        end
        existing._ringOnly = roFlag
        existing._crRingOnly = roFlag
        existing._crHasIcon = hasIcon
        existing._crIconTex = iconTexture
        existing._crIconCrop = iconCrop
        existing._crBadge = badgeText
        existing._crSizeQ = szQ
        existing._crColR, existing._crColG, existing._crColB, existing._crColA = c1, c2, c3, c4
    end
    return existing
end

local lineColorCache = setmetatable({}, { __mode = "k" })

local function ApplySegmentColor(obj, c)
    local cached = lineColorCache[obj]
    if cached and cached[1] == c[1] and cached[2] == c[2] and cached[3] == c[3] and cached[4] == c[4] then
        return
    end
    if obj.SetColorTexture then
        obj:SetColorTexture(c[1], c[2], c[3], c[4])
    elseif obj.SetVertexColor then
        obj:SetVertexColor(c[1], c[2], c[3], c[4])
    end
    lineColorCache[obj] = c
end

local function HideSegment(seg)
    if not seg or seg._crHidden == true then return end
    if seg.line and seg.line.Hide then seg.line:Hide() end
    if seg.cap and seg.cap.Hide then seg.cap:Hide() end
    if seg.Hide then seg:Hide() end
    seg._crHidden = true
    seg._crLineShown = false
    seg._crCapShown = false
end

local function ShowSegmentLine(seg)
    if not seg then return end
    seg._crHidden = false
    if seg.line and seg._crLineShown ~= true and seg.line.Show then
        seg.line:Show()
        seg._crLineShown = true
    end
end

local function ShowSegmentCap(seg)
    if not seg then return end
    if seg.cap and seg._crCapShown ~= true and seg.cap.Show then
        seg.cap:Show()
        seg._crCapShown = true
    end
end

local function HideSegmentCap(seg)
    if not seg then return end
    if seg.cap and seg._crCapShown ~= false and seg.cap.Hide then
        seg.cap:Hide()
        seg._crCapShown = false
    end
end

local function HideFillTexture(tex)
    if not tex or tex._crHidden == true then return end
    if tex.Hide then tex:Hide() end
    tex._crHidden = true
    tex._crTexShown = false
end

local function ShowFillTexture(tex)
    if not tex then return end
    tex._crHidden = false
    if tex._crTexShown ~= true and tex.Show then
        tex:Show()
        tex._crTexShown = true
    end
end

local function AcquireWorldSegment(pool, parent, idx, thickness, color)
    local c = color or MapLines.LINE_COLOR
    local seg = pool[idx]
    if not seg and parent and parent.CreateLine then
        local line = parent:CreateLine(nil, "OVERLAY")
        if line then
            ApplySegmentColor(line, c)
            if line.SetSnapToPixelGrid then line:SetSnapToPixelGrid(false) end
            if line.SetTexelSnappingBias then line:SetTexelSnappingBias(0) end
        end
        local cap = parent.CreateTexture and parent:CreateTexture(nil, "OVERLAY") or nil
        if cap then
            cap:SetTexture(MapLines.CAP_TEXTURE)
            ApplySegmentColor(cap, c)
            if cap.SetSnapToPixelGrid then cap:SetSnapToPixelGrid(false) end
            if cap.SetTexelSnappingBias then cap:SetTexelSnappingBias(0) end
        end
        seg = { line = line, cap = cap }
        pool[idx] = seg
    end
    if seg then
        seg._crHidden = false
        if seg.line then
            ApplySegmentColor(seg.line, c)
            SetThicknessFast(seg.line, thickness)
        end
        if seg.cap then
            ApplySegmentColor(seg.cap, c)
            SetSizeFast(seg.cap, thickness, thickness)
        end
    end
    return seg
end

local function AcquireMinimapLine(pool, parent, idx, thickness, color)
    local c = color or MapLines.LINE_COLOR
    local seg = pool[idx]
    if not seg and parent and parent.CreateLine then
        local line = parent:CreateLine(nil, "OVERLAY")
        if line then
            ApplySegmentColor(line, c)
            if line.SetSnapToPixelGrid then line:SetSnapToPixelGrid(false) end
            if line.SetTexelSnappingBias then line:SetTexelSnappingBias(0) end
        end
        local cap = parent.CreateTexture and parent:CreateTexture(nil, "OVERLAY") or nil
        if cap then
            cap:SetTexture(MapLines.CAP_TEXTURE)
            ApplySegmentColor(cap, c)
            if cap.SetSnapToPixelGrid then cap:SetSnapToPixelGrid(false) end
            if cap.SetTexelSnappingBias then cap:SetTexelSnappingBias(0) end
        end
        seg = { line = line, cap = cap }
        pool[idx] = seg
    end
    if seg then
        seg._crHidden = false
        if seg.line then
            ApplySegmentColor(seg.line, c)
            SetThicknessFast(seg.line, thickness)
        elseif seg.SetColorTexture or seg.SetVertexColor then
            ApplySegmentColor(seg, c)
            SetThicknessFast(seg, thickness)
        end
        if seg.cap then
            ApplySegmentColor(seg.cap, c)
            SetSizeFast(seg.cap, thickness, thickness)
        end
    end
    return seg
end

local function AcquireFillTexture(pool, parent, idx, color, layer, subLevel)
    local c = color or MapLines.AREA_FILL_PRIMARY_COLOR
    local tex = pool[idx]
    if not tex and parent and parent.CreateTexture then
        tex = parent:CreateTexture(nil, layer or "ARTWORK", nil, subLevel or -2)
        if tex then
            if tex.SetSnapToPixelGrid then tex:SetSnapToPixelGrid(false) end
            if tex.SetTexelSnappingBias then tex:SetTexelSnappingBias(0) end
        end
        pool[idx] = tex
    end
    if tex then
        tex._crHidden = false
        ApplySegmentColor(tex, c)
    end
    return tex
end

local scanXs = {}

local function SortScanXs(count)
    for i = 2, count do
        local key = scanXs[i]
        local j = i - 1
        while j >= 1 and scanXs[j] > key do
            scanXs[j + 1] = scanXs[j]
            j = j - 1
        end
        scanXs[j + 1] = key
    end
end

local function FillPolygonRect(pool, container, usedFill, projX, projY, n, w, h, color, maxScanlines)
    if not pool or not container or n < 3 then return usedFill end
    local minY, maxY = math.huge, -math.huge
    for i = 1, n do
        local px, py = projX[i], projY[i]
        if not px or not py then return usedFill end
        if py < minY then minY = py end
        if py > maxY then maxY = py end
    end
    minY = math.max(0, minY)
    maxY = math.min(1, maxY)
    if maxY <= minY + 1e-4 then return usedFill end

    local pxHeight = (maxY - minY) * h
    local numStrips = math.min(maxScanlines or 36, math.max(4, math.ceil(pxHeight / 2.5)))
    local spanY = maxY - minY
    local stepNorm = spanY / numStrips
    local stripPx = (pxHeight / numStrips) + 0.2

    for s = 0, numStrips - 1 do
        local yMid = minY + (s + 0.5) * stepNorm
        local yTopPx = (minY + s * stepNorm) * h
        local count = 0
        local j = n
        for i = 1, n do
            local yi, yj = projY[i], projY[j]
            if (yi > yMid) ~= (yj > yMid) then
                count = count + 1
                scanXs[count] = projX[i] + (yMid - yi) * (projX[j] - projX[i]) / (yj - yi)
            end
            j = i
        end
        if count >= 2 then
            SortScanXs(count)
            for k = 1, count - 1, 2 do
                local x1 = math.max(0, scanXs[k])
                local x2 = math.min(1, scanXs[k + 1])
                if x2 > x1 + 1e-4 then
                    usedFill = usedFill + 1
                    local tex = AcquireFillTexture(pool, container, usedFill, color)
                    if tex then
                        SetSinglePointFast(tex, "TOPLEFT", container, "TOPLEFT", x1 * w, -yTopPx)
                        SetSizeFast(tex, (x2 - x1) * w, stripPx)
                        ShowFillTexture(tex)
                    end
                end
            end
        end
    end
    return usedFill
end

local function FillPolygonCircle(pool, mm, usedFill, projX, projY, n, mmW, mmH, color, maxScanlines, maxR, layer, subLevel)
    if not pool or not mm or n < 3 then return usedFill end
    maxR = maxR or 0.94
    local minY, maxY = math.huge, -math.huge
    for i = 1, n do
        local px, py = projX[i], projY[i]
        if not px or not py then return usedFill end
        if py < minY then minY = py end
        if py > maxY then maxY = py end
    end
    minY = math.max(-maxR, minY)
    maxY = math.min(maxR, maxY)
    if maxY <= minY + 1e-4 then return usedFill end

    local pxHeight = (maxY - minY) * mmH
    local numStrips = math.min(maxScanlines or 24, math.max(4, math.ceil(pxHeight / 2.5)))
    local stepNorm = (maxY - minY) / numStrips
    local stripPx = pxHeight / numStrips
    local maxR2 = maxR * maxR

    for s = 0, numStrips - 1 do
        local yMid = minY + (s + 0.5) * stepNorm
        local maxAbsX = math.sqrt(math.max(0, maxR2 - yMid * yMid))
        if maxAbsX > 1e-4 then
            local count = 0
            local j = n
            for i = 1, n do
                local yi, yj = projY[i], projY[j]
                if (yi > yMid) ~= (yj > yMid) then
                    count = count + 1
                    scanXs[count] = projX[i] + (yMid - yi) * (projX[j] - projX[i]) / (yj - yi)
                end
                j = i
            end
            if count >= 2 then
                SortScanXs(count)
                for k = 1, count - 1, 2 do
                    local x1 = math.max(-maxAbsX, scanXs[k])
                    local x2 = math.min(maxAbsX, scanXs[k + 1])
                    if x2 > x1 + 1e-4 then
                        usedFill = usedFill + 1
                        local tex = AcquireFillTexture(pool, mm, usedFill, color, layer, subLevel)
                        if tex then
                            SetSinglePointFast(tex, "LEFT", mm, "CENTER", x1 * mmW, yMid * mmH)
                            SetSizeFast(tex, (x2 - x1) * mmW, stripPx)
                            ShowFillTexture(tex)
                        end
                    end
                end
            end
        end
    end
    return usedFill
end

local MapRects = {}
local _probeVec2D = nil

local function ProbeMapRectCorner(mapID, px, py)
    if not _probeVec2D then
        _probeVec2D = _G.CreateVector2D(px, py)
    elseif _probeVec2D.SetXY then
        _probeVec2D:SetXY(px, py)
    else
        _probeVec2D = _G.CreateVector2D(px, py)
    end
    local ok, inst, vec = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _probeVec2D)
    if not ok or not vec or not vec.GetXY then return nil end
    local okXY, wx, wy = pcall(vec.GetXY, vec)
    if not okXY or not IsSafeNumber(wx) or not IsSafeNumber(wy) then return nil end
    return wx, wy, (IsSafeNumber(inst) and inst or nil)
end

local function FallbackMapRect(mapID)
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local b = net and net.ZONE_BOUNDS and net.ZONE_BOUNDS[mapID]
    if b and type(b.top) == "number" and type(b.bottom) == "number" and type(b.left) == "number" and type(b.right) == "number" then
        local dx = b.bottom - b.top
        local dy = b.right - b.left
        if dx ~= 0 and dy ~= 0 then
            local rect = { instanceID = b.c, x0 = b.top, y0 = b.left, dx = dx, dy = dy }
            MapRects[mapID] = rect
            return rect
        end
    end
    MapRects[mapID] = false
    return nil
end

local function GetMapRect(mapID)
    if not IsSafeNumber(mapID) then return nil end
    local cached = MapRects[mapID]
    if cached ~= nil then
        return cached or nil
    end
    if not _G.C_Map or type(_G.C_Map.GetWorldPosFromMapPos) ~= "function" or not _G.CreateVector2D then
        return FallbackMapRect(mapID)
    end

    local x0, y0, inst0 = ProbeMapRectCorner(mapID, 0, 0)
    if not x0 then return FallbackMapRect(mapID) end

    -- Probe (0.5, 0.5) first (twice half-width/height) as in HereBeDragons-2.0 to avoid edge clamping
    local xHalf, yHalf = ProbeMapRectCorner(mapID, 0.5, 0.5)
    if xHalf then
        local dx = (xHalf - x0) * 2
        local dy = (yHalf - y0) * 2
        if dx ~= 0 and dy ~= 0 then
            local rect = { instanceID = inst0, x0 = x0, y0 = y0, dx = dx, dy = dy }
            MapRects[mapID] = rect
            return rect
        end
    end

    local x1, y1 = ProbeMapRectCorner(mapID, 1, 1)
    if x1 then
        local dx = x1 - x0
        local dy = y1 - y0
        if dx ~= 0 and dy ~= 0 then
            local rect = { instanceID = inst0, x0 = x0, y0 = y0, dx = dx, dy = dy }
            MapRects[mapID] = rect
            return rect
        end
    end

    return FallbackMapRect(mapID)
end

local _hbdCache
local function GetHBD()
    if _hbdCache ~= nil then return _hbdCache or nil end
    if _G.LibStub then
        local ok, lib = pcall(_G.LibStub, "HereBeDragons-2.0", true)
        if ok and lib then
            _hbdCache = lib
            return lib
        end
    end
    return nil
end

local function ProjectToWorldMapNormalized(pt, mapID)
    if not pt or not IsSafeNumber(mapID) then return nil, nil end
    local net = CR.Navigation.TravelNetwork
    local wpt = net and net:ToWorldPos(pt) or pt
    local hasWorldXY = wpt and IsSafeNumber(wpt.x) and IsSafeNumber(wpt.y)

    -- Step 1: Zone rect transform (same instance)
    local rect = GetMapRect(mapID)
    if rect and hasWorldXY then
        if rect.instanceID == nil or wpt.instanceID == nil or rect.instanceID == wpt.instanceID then
            -- UnitPosition/GetWorldPos axes: x = North-South (mapY), y = West-East (mapX)
            local mx = (wpt.y - rect.y0) / rect.dy
            local my = (wpt.x - rect.x0) / rect.dx
            if IsSafeNumber(mx) and IsSafeNumber(my) then
                return mx, my
            end
        end
    end

    -- Step 2: C_Map.GetMapPosFromWorldPos fallback (handles Continent / World maps)
    if hasWorldXY and IsSafeNumber(wpt.instanceID) and _G.C_Map
        and type(_G.C_Map.GetMapPosFromWorldPos) == "function" and _G.CreateVector2D
    then
        if not _probeVec2D then
            _probeVec2D = _G.CreateVector2D(wpt.x, wpt.y)
        elseif _probeVec2D.SetXY then
            _probeVec2D:SetXY(wpt.x, wpt.y)
        else
            _probeVec2D = _G.CreateVector2D(wpt.x, wpt.y)
        end
        local ok, _, pos = pcall(_G.C_Map.GetMapPosFromWorldPos, wpt.instanceID, _probeVec2D, mapID)
        if ok and pos and pos.GetXY then
            local okXY, mx, my = pcall(pos.GetXY, pos)
            if okXY and IsSafeNumber(mx) and IsSafeNumber(my) then
                return mx, my
            end
        end
    end

    -- Step 3: HereBeDragons-2.0 fallback (handles World / Continent / cross-zone translation)
    local hbd = GetHBD()
    if hbd then
        if hasWorldXY and IsSafeNumber(wpt.instanceID) and type(hbd.GetZoneCoordinatesFromWorld) == "function" then
            local ok, mx, my = pcall(hbd.GetZoneCoordinatesFromWorld, hbd, wpt.y, wpt.x, mapID, true)
            if ok and IsSafeNumber(mx) and IsSafeNumber(my) then
                return mx, my
            end
        end
        if IsSafeNumber(pt.uiMapID) and IsSafeNumber(pt.mapX) and IsSafeNumber(pt.mapY)
            and type(hbd.TranslateZoneCoordinates) == "function"
        then
            local ok, mx, my = pcall(hbd.TranslateZoneCoordinates, hbd, pt.mapX / 100, pt.mapY / 100, pt.uiMapID, mapID, true)
            if ok and IsSafeNumber(mx) and IsSafeNumber(my) then
                return mx, my
            end
        end
    end

    -- Step 4: Direct same-map percentage coordinates
    if pt.uiMapID == mapID and IsSafeNumber(pt.mapX) and IsSafeNumber(pt.mapY) then
        return pt.mapX / 100, pt.mapY / 100
    end
    return nil, nil
end

local EMPTY_PTS = {}

local function ClipEdge(p, q, t0, t1)
    if p == 0 then
        if q < 0 then return false, t0, t1 end
        return true, t0, t1
    end
    local r = q / p
    if p < 0 then
        if r > t1 then return false, t0, t1 end
        if r > t0 then t0 = r end
    else
        if r < t0 then return false, t0, t1 end
        if r < t1 then t1 = r end
    end
    return true, t0, t1
end

--- Liang-Barsky segment clipping against [0, 1] x [0, 1] map viewport.
function MapLines:ClipSegmentRect(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local ok, t0, t1 = ClipEdge(-dx, ax, 0, 1)
    if not ok then return nil end
    ok, t0, t1 = ClipEdge(dx, 1 - ax, t0, t1)
    if not ok then return nil end
    ok, t0, t1 = ClipEdge(-dy, ay, t0, t1)
    if not ok then return nil end
    ok, t0, t1 = ClipEdge(dy, 1 - ay, t0, t1)
    if not ok or t0 > t1 then return nil end
    return ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy
end

--- Analytic segment clipping against unit disk ||P|| <= maxR.
function MapLines:ClipSegmentCircle(ax, ay, bx, by, maxR)
    maxR = maxR or 0.94
    local dx, dy = bx - ax, by - ay
    local a = dx * dx + dy * dy
    local r2 = maxR * maxR
    if a <= 1e-9 then
        if (ax * ax + ay * ay) <= r2 then
            return ax, ay, bx, by
        end
        return nil
    end
    local b = ax * dx + ay * dy
    local c = (ax * ax + ay * ay) - r2
    local disc = b * b - a * c
    if disc < 0 then return nil end
    local s = math.sqrt(disc)
    local t0 = math.max(0, (-b - s) / a)
    local t1 = math.min(1, (-b + s) / a)
    if t0 > t1 then return nil end
    return ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy
end

local function segDistSq(a, b, wx, wy, inst)
    if a and b and IsSafeNumber(a.x) and IsSafeNumber(a.y) and IsSafeNumber(b.x) and IsSafeNumber(b.y)
        and (a.instanceID or 1) == inst
    then
        local dx = (b.x or 0) - (a.x or 0)
        local dy = (b.y or 0) - (a.y or 0)
        local len2 = dx * dx + dy * dy
        local t = len2 > 0 and (((wx - (a.x or 0)) * dx + (wy - (a.y or 0)) * dy) / len2) or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local px = (a.x or 0) + t * dx
        local py = (a.y or 0) + t * dy
        local ox = wx - px
        local oy = wy - py
        return ox * ox + oy * oy
    end
    return nil
end

--- Anchors vertex 1 at playerPos and trims segments already passed behind the player (reuses scratch tables for 0 GC churn).
function MapLines:BuildLivePoints(pts, playerPos, outScratch, originScratch)
    if type(pts) ~= "table" or #pts < 2 then return pts or {} end
    if not playerPos then return pts end

    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    if not wp or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) then return pts end

    local wPts
    if pts == self.smoothPoints and type(self.smoothWorldPoints) == "table" and #self.smoothWorldPoints == #pts then
        wPts = self.smoothWorldPoints
    elseif pts == self.overlayPoints and type(self.overlayWorldPoints) == "table" and #self.overlayWorldPoints == #pts then
        wPts = self.overlayWorldPoints
    elseif pts._crAllWorld == true then
        wPts = pts
    elseif type(pts._crWorldPts) == "table" and #pts._crWorldPts == #pts then
        wPts = pts._crWorldPts
    else
        wPts = self._wPtsScratch
        if not wPts then
            wPts = {}
            self._wPtsScratch = wPts
        end
        local n = #pts
        local allW = true
        for i = 1, n do
            local pt = pts[i]
            local wp = (pt and pt._isWorld == true) and pt or ((net and net:ToWorldPos(pt)) or pt)
            wPts[i] = wp
            if not (wp and wp._isWorld == true) then
                allW = false
            end
        end
        for i = n + 1, #wPts do wPts[i] = nil end
        if allW and n >= 2 then
            local cached = {}
            for i = 1, n do cached[i] = wPts[i] end
            cached._crAllWorld = true
            pts._crWorldPts = cached
            wPts = cached
        end
    end

    local nSeg = #wPts - 1
    local wx, wy = wp.x or 0, wp.y or 0
    local inst = wp.instanceID or 1
    local isMain = (pts == self.smoothPoints)
    local isOverlay = (not isMain) and (pts == self.overlayPoints)
    local prevSeg
    if isMain then
        prevSeg = self._liveMainSeg
    elseif isOverlay then
        prevSeg = self._liveOverlaySeg
    elseif type(pts._crLiveSeg) == "number" then
        prevSeg = pts._crLiveSeg
    end

    local bestSeg = nil
    if type(prevSeg) == "number" and prevSeg >= 1 and prevSeg <= nSeg then
        local lo = math.max(1, prevSeg - 2)
        local hi = math.min(nSeg, prevSeg + 8)
        local bestLocalSeg = prevSeg
        local bestLocalDistSq = math.huge
        for i = lo, hi do
            local d2 = segDistSq(wPts[i], wPts[i + 1], wx, wy, inst)
            if d2 and d2 < bestLocalDistSq then
                bestLocalDistSq = d2
                bestLocalSeg = i
            end
        end
        if bestLocalDistSq <= 225 then
            bestSeg = bestLocalSeg
        end
    end

    if not bestSeg then
        local globalSeg = 1
        local globalDistSq = math.huge
        local clusterSeg = 1
        local clusterDistSq = math.huge
        local enteredCluster = false
        local clusterClosed = false
        for i = 1, nSeg do
            local d2 = segDistSq(wPts[i], wPts[i + 1], wx, wy, inst)
            if d2 then
                if d2 < globalDistSq then
                    globalDistSq = d2
                    globalSeg = i
                end
                if not clusterClosed then
                    if not enteredCluster then
                        if d2 <= 100 then
                            enteredCluster = true
                            clusterDistSq = d2
                            clusterSeg = i
                        end
                    else
                        if d2 <= 225 then
                            if d2 < clusterDistSq then
                                clusterDistSq = d2
                                clusterSeg = i
                            end
                        else
                            clusterClosed = true
                        end
                    end
                end
            end
        end
        bestSeg = enteredCluster and clusterSeg or globalSeg
    end

    if isMain then
        self._liveMainSeg = bestSeg
    elseif isOverlay then
        self._liveOverlaySeg = bestSeg
    else
        pts._crLiveSeg = bestSeg
    end

    local origin = originScratch or self._liveOriginPt
    if not origin then
        origin = {}
        if not originScratch then
            self._liveOriginPt = origin
        end
    end
    origin.x = wp.x
    origin.y = wp.y
    origin.mapX = wp.mapX or playerPos.mapX
    origin.mapY = wp.mapY or playerPos.mapY
    origin.uiMapID = playerPos.uiMapID or wp.uiMapID
    origin.instanceID = wp.instanceID or 1
    origin._isWorld = wp._isWorld

    local live = outScratch or self._livePtsScratch
    if not live then
        live = {}
        if not outScratch then
            self._livePtsScratch = live
        end
    end
    live[1] = origin
    local writeIdx = 1
    for i = bestSeg + 1, #wPts do
        writeIdx = writeIdx + 1
        live[writeIdx] = wPts[i]
    end
    for i = writeIdx + 1, #live do
        live[i] = nil
    end
    return live
end

local function ResolvePos2D(pt, net)
    if not pt then return nil end
    local w = net and net.ToWorldPos and net:ToWorldPos(pt) or pt
    if w and IsSafeNumber(w.x) and IsSafeNumber(w.y) then
        return w
    end
    if IsSafeNumber(pt.x) and IsSafeNumber(pt.y) then
        return pt
    end
    return nil
end

local function SegmentIntersectionT(ax, ay, bx, by, cx, cy, dx, dy)
    local rX, rY = bx - ax, by - ay
    local sX, sY = dx - cx, dy - cy
    local denom = rX * sY - rY * sX
    if math.abs(denom) <= 1e-9 then return nil end
    local qpx, qpy = cx - ax, cy - ay
    local t = (qpx * sY - qpy * sX) / denom
    local u = (qpx * rY - qpy * rX) / denom
    if t >= 0 and t <= 1 and u >= 0 and u <= 1 then
        return t
    end
    return nil
end

local function IsPointInsidePolygon(px, py, verts)
    local inside = false
    local n = #verts
    local j = n
    for i = 1, n do
        local xi, yi = verts[i].x, verts[i].y
        local xj, yj = verts[j].x, verts[j].y
        if ((yi > py) ~= (yj > py)) and (px < (xj - xi) * (py - yi) / ((yj - yi) ~= 0 and (yj - yi) or 1e-9) + xi) then
            inside = not inside
        end
        j = i
    end
    return inside
end

function MapLines:FindClosestOutlinePoint(area, fromPos)
    if not area or type(area.outline) ~= "table" or #area.outline == 0 then
        return area and area.center or nil
    end
    local net = CR.Navigation.TravelNetwork
    local wp = ResolvePos2D(fromPos, net)
    if not wp then return area.center or area.outline[1] end

    local outline = area.outline
    local n = #outline
    local bestDistSq = math.huge
    local bestPt = outline[1]
    for i = 1, n do
        local va = ResolvePos2D(outline[i], net)
        local vb = ResolvePos2D(outline[(i % n) + 1], net)
        if va and vb then
            local dx, dy = vb.x - va.x, vb.y - va.y
            local len2 = dx * dx + dy * dy
            local t = len2 > 1e-9 and (((wp.x - va.x) * dx + (wp.y - va.y) * dy) / len2) or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local cx = va.x + t * dx
            local cy = va.y + t * dy
            local ox, oy = wp.x - cx, wp.y - cy
            local d2 = ox * ox + oy * oy
            if d2 < bestDistSq then
                bestDistSq = d2
                local oA = outline[i]
                local oB = outline[(i % n) + 1]
                local isWorld = (va._isWorld == true) or (math.abs(cx) > 100 or math.abs(cy) > 100)
                local inst = (va.instanceID ~= nil and va.instanceID)
                    or (oA.instanceID ~= nil and oA.instanceID)
                    or (area.instanceID ~= nil and area.instanceID)
                    or 1
                local bmX = (oA.mapX and oB.mapX) and (oA.mapX + t * (oB.mapX - oA.mapX)) or nil
                local bmY = (oA.mapY and oB.mapY) and (oA.mapY + t * (oB.mapY - oA.mapY)) or nil
                bestPt = {
                    x = cx,
                    y = cy,
                    mapX = bmX,
                    mapY = bmY,
                    uiMapID = oA.uiMapID or area.uiMapID,
                    instanceID = inst,
                    coordSpace = (not isWorld) and oA.coordSpace or nil,
                    _isWorld = isWorld or nil,
                }
            end
        end
    end
    return bestPt
end

function MapLines:BuildBranchPolyline(fromPos, toEdgePt)
    if not fromPos or not toEdgePt then return {} end
    local net = CR.Navigation.TravelNetwork
    local wa = ResolvePos2D(fromPos, net)
    local wb = ResolvePos2D(toEdgePt, net)
    if not wa or not wb then return { fromPos, toEdgePt } end

    local dx, dy = wb.x - wa.x, wb.y - wa.y
    local dist = math.sqrt(dx * dx + dy * dy)
    local mapSpace = (fromPos.coordSpace == "map" or toEdgePt.coordSpace == "map")
        and (math.abs(wa.x) <= 100 and math.abs(wb.x) <= 100)
    local minCurveThreshold = mapSpace and 3.0 or 120
    if dist < minCurveThreshold then
        return { fromPos, toEdgePt }
    end

    local bend = math.min(dist * 0.08, mapSpace and 1.1 or 45)
    local nx, ny = -dy / dist, dx / dist
    local ctrlX = (wa.x + wb.x) * 0.5 + nx * bend
    local ctrlY = (wa.y + wb.y) * 0.5 + ny * bend
    local steps = 10
    local out = {}
    local hasMapPct = IsSafeNumber(wa.mapX) and IsSafeNumber(wa.mapY) and IsSafeNumber(wb.mapX) and IsSafeNumber(wb.mapY)
    for i = 0, steps do
        local t = i / steps
        local u = 1 - t
        local pt = {
            x = u * u * wa.x + 2 * u * t * ctrlX + t * t * wb.x,
            y = u * u * wa.y + 2 * u * t * ctrlY + t * t * wb.y,
            uiMapID = t < 0.5 and (fromPos.uiMapID or toEdgePt.uiMapID) or (toEdgePt.uiMapID or fromPos.uiMapID),
            instanceID = wa.instanceID or wb.instanceID or 1,
            coordSpace = mapSpace and "map" or nil,
        }
        if hasMapPct then
            local cmx = (wa.mapX + wb.mapX) * 0.5
            local cmy = (wa.mapY + wb.mapY) * 0.5
            pt.mapX = u * u * wa.mapX + 2 * u * t * cmx + t * t * wb.mapX
            pt.mapY = u * u * wa.mapY + 2 * u * t * cmy + t * t * wb.mapY
        end
        out[#out + 1] = pt
    end
    return out
end

function MapLines:GetSecondaryBranchPoints(area, playerPos)
    if not area or not playerPos then return {} end
    if type(area._smartBranchPath) == "table" and #area._smartBranchPath >= 2 then
        self._branchLivePtsScratch = self._branchLivePtsScratch or {}
        self._branchOriginPt = self._branchOriginPt or {}
        local liveBranch = self:BuildLivePoints(area._smartBranchPath, playerPos, self._branchLivePtsScratch, self._branchOriginPt)
        self._trimBranchScratch = self._trimBranchScratch or {}
        self._trimBranchPt = self._trimBranchPt or {}
        return self:TrimPolylineAtArea(liveBranch, area, self._trimBranchScratch, self._trimBranchPt)
    end
    local rev = self._revision or 0
    local net = CR.Navigation and CR.Navigation.TravelNetwork
    local wp = ResolvePos2D(playerPos, net)
    local isMap = wp and (wp.coordSpace == "map" and math.abs(wp.x or 0) <= 100 and math.abs(wp.y or 0) <= 100)
    local bx = wp and (isMap and math.floor((wp.x or 0) * 10 + 0.5) or math.floor((wp.x or 0) / 4 + 0.5)) or nil
    local by = wp and (isMap and math.floor((wp.y or 0) * 10 + 0.5) or math.floor((wp.y or 0) / 4 + 0.5)) or nil
    if area._cachedBranchPts and area._cachedBranchRev == rev and bx ~= nil and area._cachedBranchBX == bx and area._cachedBranchBY == by then
        return area._cachedBranchPts
    end
    local edgePt = self:FindClosestOutlinePoint(area, playerPos)
    local pts = self:BuildBranchPolyline(playerPos, edgePt)
    if bx ~= nil then
        area._cachedBranchPts = pts
        area._cachedBranchRev = rev
        area._cachedBranchBX = bx
        area._cachedBranchBY = by
    end
    return pts
end

function MapLines:TrimPolylineAtArea(pts, primaryArea, outScratch, ptScratch)
    if type(pts) ~= "table" or #pts < 2 or not primaryArea or type(primaryArea.outline) ~= "table" or #primaryArea.outline < 3 then
        return pts
    end
    local net = CR.Navigation.TravelNetwork
    local verts = primaryArea._worldOutline
    local bbox = primaryArea._worldBBox
    if not verts or #verts ~= #primaryArea.outline then
        verts = {}
        for i, v in ipairs(primaryArea.outline) do
            local wv = (v and v._isWorld == true and IsSafeNumber(v.x) and IsSafeNumber(v.y)) and v or ResolvePos2D(v, net)
            if not wv then return pts end
            verts[i] = wv
        end
        primaryArea._worldOutline = verts
        bbox = ComputeWorldBBox(verts)
        primaryArea._worldBBox = bbox
    elseif not bbox then
        bbox = ComputeWorldBBox(verts)
        primaryArea._worldBBox = bbox
    end

    local firstPt = pts[1]
    local firstW = (firstPt and firstPt._isWorld == true and IsSafeNumber(firstPt.x) and IsSafeNumber(firstPt.y)) and firstPt or ResolvePos2D(firstPt, net)
    if not firstW then return pts end
    if (not bbox or (firstW.x >= bbox.minX and firstW.x <= bbox.maxX and firstW.y >= bbox.minY and firstW.y <= bbox.maxY))
        and IsPointInsidePolygon(firstW.x, firstW.y, verts)
    then
        if outScratch then
            for k = 1, #outScratch do outScratch[k] = nil end
            return outScratch
        end
        return {}
    end

    local centerW = primaryArea._worldCenter or (primaryArea.center and ResolvePos2D(primaryArea.center, net))
    local fallbackRadius = (primaryArea.radiusYards or 80) * 0.85
    if (firstW.coordSpace == "map" or math.abs(firstW.x) <= 100) and verts[1] and math.abs(verts[1].x) <= 100 then
        fallbackRadius = fallbackRadius / 40
    end
    local fbR2 = fallbackRadius * fallbackRadius

    local out = outScratch or {}
    local outN = 1
    out[1] = firstPt
    local vn = #verts
    local bMinX, bMaxX, bMinY, bMaxY
    if bbox then
        bMinX, bMaxX, bMinY, bMaxY = bbox.minX - 1e-6, bbox.maxX + 1e-6, bbox.minY - 1e-6, bbox.maxY + 1e-6
    end
    local prevW = firstW
    for i = 1, #pts - 1 do
        local a = pts[i]
        local b = pts[i + 1]
        local wa = prevW
        local wb = (b and b._isWorld == true and IsSafeNumber(b.x) and IsSafeNumber(b.y)) and b or ResolvePos2D(b, net)
        if not wa or not wb then
            outN = outN + 1
            out[outN] = b
        else
            local ax, ay, bx, by = wa.x, wa.y, wb.x, wb.y
            local bestT = nil
            local segOverlap = true
            if bbox then
                local sMinX = (ax < bx) and ax or bx
                local sMaxX = (ax > bx) and ax or bx
                local sMinY = (ay < by) and ay or by
                local sMaxY = (ay > by) and ay or by
                if sMaxX < bMinX or sMinX > bMaxX or sMaxY < bMinY or sMinY > bMaxY then
                    segOverlap = false
                end
            end
            if segOverlap then
                for k = 1, vn do
                    local va = verts[k]
                    local vb = verts[(k % vn) + 1]
                    local t = SegmentIntersectionT(ax, ay, bx, by, va.x, va.y, vb.x, vb.y)
                    if t and (not bestT or t < bestT) then
                        bestT = t
                    end
                end
            end
            if not bestT and centerW then
                local dx, dy = bx - centerW.x, by - centerW.y
                if (dx * dx + dy * dy) <= fbR2 then
                    local edgePt = self:FindClosestOutlinePoint(primaryArea, a)
                    if edgePt then
                        outN = outN + 1
                        out[outN] = edgePt
                    end
                    for k = outN + 1, #out do out[k] = nil end
                    return out
                end
            end
            if bestT then
                local ix = ax + bestT * (bx - ax)
                local iy = ay + bestT * (by - ay)
                local imx = (a.mapX and b.mapX) and (a.mapX + bestT * (b.mapX - a.mapX)) or nil
                local imy = (a.mapY and b.mapY) and (a.mapY + bestT * (b.mapY - a.mapY)) or nil
                local ip = ptScratch or {}
                ip.x = ix
                ip.y = iy
                ip.mapX = imx
                ip.mapY = imy
                ip.uiMapID = a.uiMapID or b.uiMapID or primaryArea.uiMapID
                ip.instanceID = wa.instanceID or primaryArea.instanceID or 1
                ip.coordSpace = a.coordSpace
                outN = outN + 1
                out[outN] = ip
                for k = outN + 1, #out do out[k] = nil end
                return out
            end
            outN = outN + 1
            out[outN] = b
        end
        prevW = wb
    end
    -- Bridge short navmesh-snap gaps to the golden border; never draw long straight cuts across cliffs
    local lastPt = out[outN]
    local lastW = lastPt and ResolvePos2D(lastPt, net) or nil
    if lastW and not IsPointInsidePolygon(lastW.x, lastW.y, verts) then
        local edgePt = self:FindClosestOutlinePoint(primaryArea, lastPt)
        local edgeW = edgePt and ResolvePos2D(edgePt, net) or nil
        if edgeW then
            local dx = edgeW.x - lastW.x
            local dy = edgeW.y - lastW.y
            local dSq = dx * dx + dy * dy
            local isMap = (lastW.coordSpace == "map" or math.abs(lastW.x) <= 100) and verts[1] and math.abs(verts[1].x) <= 100
            local minGapSq = isMap and (0.02 * 0.02) or (1.0 * 1.0)
            local maxSnapSq = isMap and ((65 / 40) * (65 / 40)) or (65 * 65)
            if dSq > minGapSq and dSq <= maxSnapSq then
                outN = outN + 1
                out[outN] = edgePt
            end
        end
    end
    for k = outN + 1, #out do out[k] = nil end
    return out
end

local function GetEffectiveCanvasScale(mapFrame, canvas)
    local uiScale = _G.UIParent and _G.UIParent.GetEffectiveScale and _G.UIParent:GetEffectiveScale()
    local cScale = canvas and canvas.GetEffectiveScale and canvas:GetEffectiveScale()
    if IsSafeNumber(uiScale) and IsSafeNumber(cScale) and uiScale > 0 and cScale > 0 then
        local ratio = cScale / uiScale
        return math.max(0.25, math.min(4.0, ratio))
    end
    local raw = mapFrame and mapFrame.GetCanvasScale and mapFrame:GetCanvasScale()
    if IsSafeNumber(raw) and raw > 0 then
        return math.max(0.25, math.min(4.0, raw))
    end
    return 1
end

local function RenderSingleMapMarker(self, mapFrame, markerField, m, container, mapID, width, height, scale, baseSize, defaultKind)
    local marker = self[markerField]
    if not m or not m.pos or not container or not IsSafeNumber(mapID)
        or not IsSafeNumber(width) or not IsSafeNumber(height) or width <= 10 or height <= 10
    then
        if marker and marker.Hide then marker:Hide() end
        return
    end
    local mx, my = ProjectToWorldMapNormalized(m.pos, mapID)
    if not IsSafeNumber(mx) or not IsSafeNumber(my) or mx < -0.02 or mx > 1.02 or my < -0.02 or my > 1.02 then
        if marker and marker.Hide then marker:Hide() end
        return
    end
    mx = math.max(0, math.min(1, mx))
    my = math.max(0, math.min(1, my))
    local style = self:GetRouteStyle((m and m.kind) or defaultKind or self.routeKind)
    local ringOnly = (m and m.ringOnly == true) or (style.ringOnly == true)
    local iconTexture = (not ringOnly) and ((m and m.iconTexture) or style.iconTexture) or nil
    local iconCrop = (m and m.iconCrop ~= nil) and (m.iconCrop == true) or (style.iconCrop == true)
    local baseLevel = container.GetFrameLevel and container:GetFrameLevel()
    local safeBase = IsSafeNumber(baseLevel) and baseLevel or 2020
    local level
    if ringOnly then
        -- Keep hollow CR gold circle strictly BELOW default Blizzard ! / ? quest pins
        local minQuestLevel
        if container._cachedMinQuestMapID == mapID then
            minQuestLevel = container._cachedMinQuestLevel
        else
            local pOffer = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_QUEST_OFFER")
            local pActive = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_ACTIVE_QUEST")
            local pSuper = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_SUPER_TRACKED_QUEST")
            for _, cand in ipairs({ pOffer, pActive, pSuper }) do
                if IsSafeNumber(cand) and (not minQuestLevel or cand < minQuestLevel) then
                    minQuestLevel = cand
                end
            end
            container._cachedMinQuestMapID = mapID
            container._cachedMinQuestLevel = minQuestLevel
        end
        level = minQuestLevel and math.max(safeBase + 1, minQuestLevel - 1) or (safeBase + 1)
    else
        level = safeBase + 30
        local superStart
        if container._cachedSuperMapID == mapID then
            superStart = container._cachedSuperLevel
        else
            superStart = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_SUPER_TRACKED_QUEST")
            container._cachedSuperMapID = mapID
            container._cachedSuperLevel = superStart
        end
        if superStart and (superStart + 5) > level then
            level = superStart + 5
        end
    end
    local effectiveBase = (ringOnly or iconTexture ~= nil)
        and ((baseSize == self.BATTLEFIELD_MARKER_SIZE) and self.BATTLEFIELD_RING_SIZE or self.WORLD_RING_SIZE)
        or (baseSize or self.WORLD_MARKER_SIZE)
    local mSize = effectiveBase / math.max(0.5, scale or 1)
    marker = EnsureMarkerFrame(marker, container, mSize, level, (m and m.badge) or style.badge or "", style.markerColor, ringOnly, iconTexture, iconCrop)
    self[markerField] = marker
    if marker then
        local dropLines = m.dropLines
        if not dropLines then
            if not m._dropLinesResolved then
                m._cachedDropLines = self.ResolveMarkerDropLines and self:ResolveMarkerDropLines(m) or nil
                m._dropLinesResolved = true
            end
            dropLines = m._cachedDropLines
        end
        ConfigureMarkerButton(marker, m.title, m.subtitle, dropLines)
        local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
        local pPos = self._lastRenderPlayerPos or (CR.lastSnapshot and CR.lastSnapshot.position)
        local pts = (m == self.overlayMarker) and self.overlayPoints or self.rawPoints
        local elevDir, elevDz = nil, nil
        if tp and tp.ResolveElevationDelta and pPos then
            local px, py = pPos.x or 0, pPos.y or 0
            local sameElevPos = m._elevPosX and m._elevPosY and ((px - m._elevPosX) * (px - m._elevPosX) + (py - m._elevPosY) * (py - m._elevPosY)) < 16 and m._elevPts == pts
            if sameElevPos then
                elevDir, elevDz = m._elevDir, m._elevDz
            else
                elevDir, elevDz = tp:ResolveElevationDelta(pPos, m.pos, pts, true)
                m._elevPosX, m._elevPosY, m._elevPts, m._elevDir, m._elevDz = px, py, pts, elevDir, elevDz
            end
        end
        UpdateMarkerElevation(marker, elevDir, elevDz, mSize, style.markerColor)
        SetSinglePointFast(marker, "CENTER", container, "TOPLEFT", mx * width, -my * height)
        marker:Show()
    end
end

function MapLines:UpdateMapMarker(mapFrame, markerField, container, mapID, width, height, scale, baseSize)
    RenderSingleMapMarker(self, mapFrame, markerField, self.targetMarker, container, mapID, width, height, scale, baseSize, self.routeKind)
end

local function HideSurface(self, pool, areaPool, fillPool, branchPool, lineField, marker, overlayPool, overlayMarker, previewPool, overlayAreaPool, overlayFillPool)
    self:HidePool(pool)
    self:HidePool(areaPool)
    self:HidePool(fillPool)
    self:HidePool(branchPool)
    self:HidePool(previewPool)
    self:HidePool(overlayPool)
    self:HidePool(overlayAreaPool)
    self:HidePool(overlayFillPool)
    self._staticAreaKeys[lineField] = nil
    if marker and marker.Hide then marker:Hide() end
    if overlayMarker and overlayMarker.Hide then overlayMarker:Hide() end
end

local function EmitContinuousDashes(clipCount, acquireFn, pool, container, anchorPt, used, thickness, color, baseDashStep, maxDashes)
    if clipCount == 0 then return used end
    local totalLen = 0
    for i = 1, clipCount do
        local dx = _clipBX[i] - _clipAX[i]
        local dy = _clipBY[i] - _clipAY[i]
        totalLen = totalLen + math.sqrt(dx * dx + dy * dy)
    end
    if totalLen < 1e-3 then return used end
    local dashStep = math.max(6, baseDashStep or 12)
    if totalLen > maxDashes * dashStep then
        dashStep = totalLen / maxDashes
    end
    local dashOn = dashStep * 0.55
    local phase = 0
    local emitted = 0
    for i = 1, clipCount do
        if emitted >= maxDashes then break end
        local ax, ay = _clipAX[i], _clipAY[i]
        local dx = _clipBX[i] - ax
        local dy = _clipBY[i] - ay
        local segLen = math.sqrt(dx * dx + dy * dy)
        if segLen > 0.25 then
            local s = 0
            while s < segLen and emitted < maxDashes do
                if phase < dashOn then
                    local run = math.min(dashOn - phase, segLen - s)
                    if run >= 0.5 or emitted == 0 then
                        local t0 = s / segLen
                        local t1 = (s + run) / segLen
                        used = used + 1
                        emitted = emitted + 1
                        local seg = acquireFn(pool, container, used, thickness, color)
                        if seg and seg.line then
                            SetLineEndpointsFast(seg.line, anchorPt, container, ax + dx * t0, ay + dy * t0, ax + dx * t1, ay + dy * t1)
                            ShowSegmentLine(seg)
                            HideSegmentCap(seg)
                        end
                    end
                    s = s + run
                    phase = phase + run
                else
                    local skip = math.min(dashStep - phase, segLen - s)
                    s = s + skip
                    phase = phase + skip
                end
                if phase >= dashStep - 1e-4 then
                    phase = 0
                end
            end
        end
    end
    return used
end

local function RenderMapPolylineSegments(self, pool, container, mapID, w, h, scale, pts, thickness, style)
    local used = 0
    if not pool or not pts or #pts < 2 then
        self:HidePool(pool)
        return
    end
    local color = style.color
    local pCount = 0
    for i = 1, #pts do
        local nx, ny = ProjectToWorldMapNormalized(pts[i], mapID)
        if nx and ny then
            pCount = pCount + 1
            _mapPtsX[pCount] = nx
            _mapPtsY[pCount] = ny
        end
    end
    if pCount >= 2 then
        -- Coalesce sub-pixel micro-segments (< 3.5px) so curved prebuilt routes stay lean
        local simpCount = 1
        _mapSimpX[1] = _mapPtsX[1]
        _mapSimpY[1] = _mapPtsY[1]
        local lastX, lastY = _mapPtsX[1], _mapPtsY[1]
        for i = 2, pCount - 1 do
            local cx, cy = _mapPtsX[i], _mapPtsY[i]
            local dxPx = (cx - lastX) * w
            local dyPx = (cy - lastY) * h
            if (dxPx * dxPx + dyPx * dyPx) >= 12.25 then
                simpCount = simpCount + 1
                _mapSimpX[simpCount] = cx
                _mapSimpY[simpCount] = cy
                lastX, lastY = cx, cy
            end
        end
        local endX, endY = _mapPtsX[pCount], _mapPtsY[pCount]
        local endDx = (endX - lastX) * w
        local endDy = (endY - lastY) * h
        if simpCount == 1 or (endDx * endDx + endDy * endDy) > 0.25 then
            simpCount = simpCount + 1
        end
        _mapSimpX[simpCount] = endX
        _mapSimpY[simpCount] = endY

        if style.dashed then
            local clipCount = 0
            for i = 1, simpCount - 1 do
                local cax, cay, cbx, cby = self:ClipSegmentRect(_mapSimpX[i], _mapSimpY[i], _mapSimpX[i + 1], _mapSimpY[i + 1])
                if cax then
                    clipCount = clipCount + 1
                    _clipAX[clipCount] = cax * w
                    _clipAY[clipCount] = -cay * h
                    _clipBX[clipCount] = cbx * w
                    _clipBY[clipCount] = -cby * h
                end
            end
            local dashStep = math.max(6, (style.dashPx or 12) / math.max(0.25, scale))
            used = EmitContinuousDashes(clipCount, AcquireWorldSegment, pool, container, "TOPLEFT", used, thickness, color, dashStep, MAX_MAP_DASHES)
        else
            for i = 1, simpCount - 1 do
                local cax, cay, cbx, cby = self:ClipSegmentRect(_mapSimpX[i], _mapSimpY[i], _mapSimpX[i + 1], _mapSimpY[i + 1])
                if cax then
                    local bxPx, byPx = cbx * w, -cby * h
                    used = used + 1
                    local seg = AcquireWorldSegment(pool, container, used, thickness, color)
                    if seg and seg.line then
                        SetLineEndpointsFast(seg.line, "TOPLEFT", container, cax * w, -cay * h, bxPx, byPx)
                        ShowSegmentLine(seg)
                        if seg.cap then
                            SetSinglePointFast(seg.cap, "CENTER", container, "TOPLEFT", bxPx, byPx)
                            ShowSegmentCap(seg)
                        end
                    end
                end
            end
        end
    end
    for i = used + 1, #pool do
        HideSegment(pool[i])
    end
end

function MapLines:UpdateMapSurface(mapFrame, lineField, pool, areaPool, fillPool, branchPool, markerField, baseThickness, baseMarkerSize, pts, suppressed, playerPos, overlayPool, overlayMarkerField, previewPool, overlayAreaPool, overlayFillPool)
    if playerPos then
        self._lastRenderPlayerPos = playerPos
    end
    local marker = self[markerField]
    local overlayMarker = overlayMarkerField and self[overlayMarkerField] or nil
    if not mapFrame or not mapFrame.IsShown or not mapFrame:IsShown() then
        HideSurface(self, pool, areaPool, fillPool, branchPool, lineField, marker, overlayPool, overlayMarker, previewPool, overlayAreaPool, overlayFillPool)
        return
    end
    local canvas = (mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)
    local mapID = mapFrame.GetMapID and mapFrame:GetMapID()
    if not canvas or not IsSafeNumber(mapID) then
        HideSurface(self, pool, areaPool, fillPool, branchPool, lineField, marker, overlayPool, overlayMarker, previewPool, overlayAreaPool, overlayFillPool)
        return
    end
    local w = canvas.GetWidth and canvas:GetWidth() or 0
    local h = canvas.GetHeight and canvas:GetHeight() or 0
    if not IsSafeNumber(w) or not IsSafeNumber(h) or w <= 10 or h <= 10 then
        HideSurface(self, pool, areaPool, fillPool, branchPool, lineField, marker, overlayPool, overlayMarker, previewPool, overlayAreaPool, overlayFillPool)
        return
    end
    local scale = GetEffectiveCanvasScale(mapFrame, canvas)
    mapFrame._crLastHookScaleQ = math.floor(scale * 100 + 0.5)
    mapFrame._crLastHookMapID = mapID
    local invScale = 1 / math.max(0.25, scale)
    local container = self:EnsureMapLineFrame(mapFrame, lineField, canvas)
    local hasAreas = (not self.isTravelPhase) and type(self.objectiveAreas) == "table" and #self.objectiveAreas > 0

    if hasAreas and not (self.objectiveAreas[1] and self.objectiveAreas[1].isFocalPOI) then
        if marker and marker.Hide then marker:Hide() end
    else
        self:UpdateMapMarker(mapFrame, markerField, container, mapID, w, h, scale, baseMarkerSize)
    end
    if overlayMarkerField then
        RenderSingleMapMarker(self, mapFrame, overlayMarkerField, self.overlayMarker, container, mapID, w, h, scale, baseMarkerSize, self.overlayKind)
    end

    if hasAreas and areaPool then
        local rev = self._areasRev or 0
        local wQ = math.floor(w * 10 + 0.5)
        local hQ = math.floor(h * 10 + 0.5)
        local sQ = math.floor(scale * 100 + 0.5)
        local areaStates = self._staticAreaStates
        if not areaStates then
            areaStates = {}
            self._staticAreaStates = areaStates
        end
        local st = areaStates[lineField]
        local areaCached = (self._staticAreaKeys[lineField] ~= nil) and st
            and st.rev == rev and st.mapID == mapID and st.wQ == wQ and st.hQ == hQ and st.sQ == sQ
        if not areaCached then
            self._staticAreaKeys[lineField] = true
            if not st then
                st = {}
                areaStates[lineField] = st
            end
            st.rev, st.mapID, st.wQ, st.hQ, st.sQ = rev, mapID, wQ, hQ, sQ
            self._lastStaticAreaRedraw = true
            local usedArea = 0
            local usedFill = 0
            for _, area in ipairs(self.objectiveAreas) do
                if not area.isFocalPOI and type(area.outline) == "table" and #area.outline >= 3 then
                    local outlineSrc = area._worldOutline or area.outline
                    local n = #area.outline
                    for i = 1, n do
                        _projX[i], _projY[i] = ProjectToWorldMapNormalized(outlineSrc[i] or area.outline[i], mapID)
                    end

                    -- Pass 0: Light translucent gold interior fill (ARTWORK sublayer -2 underneath OVERLAY borders)
                    if fillPool then
                        local fillColor = area.isPrimary and self.AREA_FILL_PRIMARY_COLOR or self.AREA_FILL_SECONDARY_COLOR
                        local fillLines = (lineField == "battlefieldLineFrame") and (self.FILL_SCANLINES_BATTLEFIELD or 14) or self.FILL_SCANLINES_WORLD
                        usedFill = FillPolygonRect(fillPool, container, usedFill, _projX, _projY, n, w, h, fillColor, fillLines)
                    end

                    -- Pass 1: Soft outer gold halo
                    local glowColor = area.isPrimary and self.AREA_OUTLINE_PRIMARY_GLOW or self.AREA_OUTLINE_SECONDARY_GLOW
                    local glowThick = baseThickness * (area.isPrimary and 2.3 or 1.8) * invScale
                    for i = 1, n do
                        local ni = (i % n) + 1
                        local ax, ay, bx, by = _projX[i], _projY[i], _projX[ni], _projY[ni]
                        if ax and ay and bx and by then
                            local cax, cay, cbx, cby = self:ClipSegmentRect(ax, ay, bx, by)
                            if cax then
                                usedArea = usedArea + 1
                                local seg = AcquireWorldSegment(areaPool, container, usedArea, glowThick, glowColor)
                                if seg and seg.line then
                                    SetLineEndpointsFast(seg.line, "TOPLEFT", container, cax * w, -cay * h, cbx * w, -cby * h)
                                    ShowSegmentLine(seg)
                                    HideSegmentCap(seg)
                                end
                            end
                        end
                    end

                    -- Pass 2: Crisp gold perimeter outline
                    local coreColor = area.isPrimary and self.AREA_OUTLINE_PRIMARY_COLOR or self.AREA_OUTLINE_SECONDARY_COLOR
                    local coreThick = baseThickness * (area.isPrimary and 1.05 or 0.82) * invScale
                    for i = 1, n do
                        local ni = (i % n) + 1
                        local ax, ay, bx, by = _projX[i], _projY[i], _projX[ni], _projY[ni]
                        if ax and ay and bx and by then
                            local cax, cay, cbx, cby = self:ClipSegmentRect(ax, ay, bx, by)
                            if cax then
                                usedArea = usedArea + 1
                                local seg = AcquireWorldSegment(areaPool, container, usedArea, coreThick, coreColor)
                                if seg and seg.line then
                                    SetLineEndpointsFast(seg.line, "TOPLEFT", container, cax * w, -cay * h, cbx * w, -cby * h)
                                    ShowSegmentLine(seg)
                                    HideSegmentCap(seg)
                                end
                            end
                        end
                    end
                end
            end
            for i = usedArea + 1, #areaPool do
                HideSegment(areaPool[i])
            end
            if fillPool then
                for i = usedFill + 1, #fillPool do
                    HideFillTexture(fillPool[i])
                end
            end
        else
            self._lastStaticAreaRedraw = false
        end

        -- Dynamic player-to-secondary-area curved dashed branches (hidden once player is inside area)
        local usedBranch = 0
        if branchPool and not suppressed and playerPos then
            local branchThick = baseThickness * 0.72 * invScale
            local dashStep = math.max(6, 9 * invScale)
            local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
            for _, area in ipairs(self.objectiveAreas) do
                if not area.isPrimary and area.center and type(area.outline) == "table" and #area.outline >= 3 then
                    local insideArea = guid and guid.IsPointInArea and guid:IsPointInArea(playerPos, area)
                    if not insideArea then
                        local branchPts = self:GetSecondaryBranchPoints(area, playerPos)
                        if branchPts and #branchPts >= 2 then
                            local pCount = 0
                            for bi = 1, #branchPts do
                                local nbx, nby = ProjectToWorldMapNormalized(branchPts[bi], mapID)
                                if nbx and nby then
                                    pCount = pCount + 1
                                    _mapPtsX[pCount] = nbx
                                    _mapPtsY[pCount] = nby
                                end
                            end
                            if pCount >= 2 then
                                local simpCount = 1
                                _mapSimpX[1] = _mapPtsX[1]
                                _mapSimpY[1] = _mapPtsY[1]
                                local lastX, lastY = _mapPtsX[1], _mapPtsY[1]
                                for bi = 2, pCount - 1 do
                                    local cx, cy = _mapPtsX[bi], _mapPtsY[bi]
                                    local dxPx = (cx - lastX) * w
                                    local dyPx = (cy - lastY) * h
                                    if (dxPx * dxPx + dyPx * dyPx) >= 12.25 then
                                        simpCount = simpCount + 1
                                        _mapSimpX[simpCount] = cx
                                        _mapSimpY[simpCount] = cy
                                        lastX, lastY = cx, cy
                                    end
                                end
                                local endX, endY = _mapPtsX[pCount], _mapPtsY[pCount]
                                local endDx = (endX - lastX) * w
                                local endDy = (endY - lastY) * h
                                if simpCount == 1 or (endDx * endDx + endDy * endDy) > 0.25 then
                                    simpCount = simpCount + 1
                                end
                                _mapSimpX[simpCount] = endX
                                _mapSimpY[simpCount] = endY
                                local clipCount = 0
                                for bi = 1, simpCount - 1 do
                                    local cax, cay, cbx, cby = self:ClipSegmentRect(_mapSimpX[bi], _mapSimpY[bi], _mapSimpX[bi + 1], _mapSimpY[bi + 1])
                                    if cax then
                                        clipCount = clipCount + 1
                                        _clipAX[clipCount] = cax * w
                                        _clipAY[clipCount] = -cay * h
                                        _clipBX[clipCount] = cbx * w
                                        _clipBY[clipCount] = -cby * h
                                    end
                                end
                                usedBranch = EmitContinuousDashes(clipCount, AcquireWorldSegment, branchPool, container, "TOPLEFT", usedBranch, branchThick, self.AREA_BRANCH_COLOR, dashStep, MAX_BRANCH_MAP_DASHES)
                            end
                        end
                    end
                end
            end
        end
        if branchPool then
            for i = usedBranch + 1, #branchPool do
                HideSegment(branchPool[i])
            end
        end
    else
        self._staticAreaKeys[lineField] = nil
        if areaPool then self:HidePool(areaPool) end
        if fillPool then self:HidePool(fillPool) end
        if branchPool then self:HidePool(branchPool) end
    end

    local thickness = baseThickness * invScale
    if previewPool then
        local hasPrev = type(self.previewLegs) == "table" and #self.previewLegs > 0
        local pRev = self._previewRev or 0
        local pWQ = math.floor(w * 10 + 0.5)
        local pHQ = math.floor(h * 10 + 0.5)
        local pSQ = math.floor(scale * 100 + 0.5)
        local prevStates = self._staticPreviewStates
        if not prevStates then
            prevStates = {}
            self._staticPreviewStates = prevStates
        end
        local pSt = prevStates[lineField]
        local prevCached = pSt and pSt.pRev == pRev and pSt.hasPrev == hasPrev
            and pSt.mapID == mapID and pSt.wQ == pWQ and pSt.hQ == pHQ and pSt.sQ == pSQ
        if not prevCached then
            if not pSt then
                pSt = {}
                prevStates[lineField] = pSt
            end
            pSt.pRev, pSt.hasPrev, pSt.mapID, pSt.wQ, pSt.hQ, pSt.sQ = pRev, hasPrev, mapID, pWQ, pHQ, pSQ
            local usedPrev = 0
            if hasPrev then
                local prevThick = thickness * 0.68
                local prevDash = math.max(6, 10 * invScale)
                for _, leg in ipairs(self.previewLegs) do
                    local lPts = leg and leg.points
                    if type(lPts) == "table" and #lPts >= 2 then
                        local pCount = 0
                        for li = 1, #lPts do
                            local nx, ny = ProjectToWorldMapNormalized(lPts[li], mapID)
                            if nx and ny then
                                pCount = pCount + 1
                                _mapPtsX[pCount] = nx
                                _mapPtsY[pCount] = ny
                            end
                        end
                        if pCount >= 2 then
                            local simpCount = 1
                            _mapSimpX[1] = _mapPtsX[1]
                            _mapSimpY[1] = _mapPtsY[1]
                            local lastX, lastY = _mapPtsX[1], _mapPtsY[1]
                            for li = 2, pCount - 1 do
                                local cx, cy = _mapPtsX[li], _mapPtsY[li]
                                local dxPx = (cx - lastX) * w
                                local dyPx = (cy - lastY) * h
                                if (dxPx * dxPx + dyPx * dyPx) >= 12.25 then
                                    simpCount = simpCount + 1
                                    _mapSimpX[simpCount] = cx
                                    _mapSimpY[simpCount] = cy
                                    lastX, lastY = cx, cy
                                end
                            end
                            local endX, endY = _mapPtsX[pCount], _mapPtsY[pCount]
                            local endDx = (endX - lastX) * w
                            local endDy = (endY - lastY) * h
                            if simpCount == 1 or (endDx * endDx + endDy * endDy) > 0.25 then
                                simpCount = simpCount + 1
                            end
                            _mapSimpX[simpCount] = endX
                            _mapSimpY[simpCount] = endY
                            local clipCount = 0
                            for li = 1, simpCount - 1 do
                                local cax, cay, cbx, cby = self:ClipSegmentRect(_mapSimpX[li], _mapSimpY[li], _mapSimpX[li + 1], _mapSimpY[li + 1])
                                if cax then
                                    clipCount = clipCount + 1
                                    _clipAX[clipCount] = cax * w
                                    _clipAY[clipCount] = -cay * h
                                    _clipBX[clipCount] = cbx * w
                                    _clipBY[clipCount] = -cby * h
                                end
                            end
                            usedPrev = EmitContinuousDashes(clipCount, AcquireWorldSegment, previewPool, container, "TOPLEFT", usedPrev, prevThick, self.PREVIEW_LEG_COLOR, prevDash, MAX_PREVIEW_MAP_DASHES)
                        end
                    end
                end
            end
            for i = usedPrev + 1, #previewPool do
                HideSegment(previewPool[i])
            end
        end
    end
    if overlayAreaPool then
        local ovArea = self.overlayArea
        if ovArea and not ovArea.isFocalPOI and type(ovArea.outline) == "table" and #ovArea.outline >= 3 then
            local ovRev = self._overlayAreaRev or 0
            local ovWQ = math.floor(w * 10 + 0.5)
            local ovHQ = math.floor(h * 10 + 0.5)
            local ovSQ = math.floor(scale * 100 + 0.5)
            local ovStates = self._staticOverlayAreaStates
            if not ovStates then
                ovStates = {}
                self._staticOverlayAreaStates = ovStates
            end
            local ovSt = ovStates[lineField]
            local ovCached = ovSt and ovSt.rev == ovRev and ovSt.ovArea == ovArea
                and ovSt.mapID == mapID and ovSt.wQ == ovWQ and ovSt.hQ == ovHQ and ovSt.sQ == ovSQ
            if not ovCached then
                if not ovSt then
                    ovSt = {}
                    ovStates[lineField] = ovSt
                end
                ovSt.rev, ovSt.ovArea, ovSt.mapID, ovSt.wQ, ovSt.hQ, ovSt.sQ = ovRev, ovArea, mapID, ovWQ, ovHQ, ovSQ
                local outlineSrc = ovArea._worldOutline or ovArea.outline
                local n = #ovArea.outline
                for i = 1, n do
                    _projX[i], _projY[i] = ProjectToWorldMapNormalized(outlineSrc[i] or ovArea.outline[i], mapID)
                end
                if overlayFillPool then
                    local fillLines = (lineField == "battlefieldLineFrame") and (self.FILL_SCANLINES_BATTLEFIELD or 14) or self.FILL_SCANLINES_WORLD
                    local usedOvFill = FillPolygonRect(overlayFillPool, container, 0, _projX, _projY, n, w, h, self.AREA_FILL_OVERLAY_COLOR, fillLines)
                    for i = usedOvFill + 1, #overlayFillPool do
                        HideFillTexture(overlayFillPool[i])
                    end
                end
                local clipCount = 0
                for i = 1, n do
                    local ni = (i % n) + 1
                    local ax, ay, bx, by = _projX[i], _projY[i], _projX[ni], _projY[ni]
                    if ax and ay and bx and by then
                        local cax, cay, cbx, cby = self:ClipSegmentRect(ax, ay, bx, by)
                        if cax then
                            clipCount = clipCount + 1
                            _clipAX[clipCount] = cax * w
                            _clipAY[clipCount] = -cay * h
                            _clipBX[clipCount] = cbx * w
                            _clipBY[clipCount] = -cby * h
                        end
                    end
                end
                local ovDash = math.max(5, 8 * invScale)
                local usedOvArea = EmitContinuousDashes(clipCount, AcquireWorldSegment, overlayAreaPool, container, "TOPLEFT", 0, baseThickness * 0.95 * invScale, self.AREA_OUTLINE_OVERLAY_COLOR, ovDash, MAX_MAP_DASHES)
                for i = usedOvArea + 1, #overlayAreaPool do
                    HideSegment(overlayAreaPool[i])
                end
            end
        else
            if self._staticOverlayAreaStates then
                self._staticOverlayAreaStates[lineField] = nil
            end
            self:HidePool(overlayAreaPool)
            if overlayFillPool then self:HidePool(overlayFillPool) end
        end
    end
    if overlayPool then
        local overlayPts = self._frameTrimmedOverlayPts
        if overlayPts == false then
            overlayPts = nil
        elseif overlayPts == nil then
            overlayPts = (self.overlayPoints and #self.overlayPoints >= 2) and self.overlayPoints or nil
            if overlayPts and playerPos then
                self._overlayLiveScratch = self._overlayLiveScratch or {}
                self._overlayOriginScratch = self._overlayOriginScratch or {}
                overlayPts = self:BuildLivePoints(overlayPts, playerPos, self._overlayLiveScratch, self._overlayOriginScratch)
            end
            if overlayPts and #overlayPts >= 2 and self.overlayArea and not self.overlayArea.isFocalPOI then
                self._trimOvScratch = self._trimOvScratch or {}
                self._trimOvPt = self._trimOvPt or {}
                overlayPts = self:TrimPolylineAtArea(overlayPts, self.overlayArea, self._trimOvScratch, self._trimOvPt)
            end
        end
        if overlayPts and #overlayPts >= 2 then
            local oStyle = self:GetRouteStyle(self.overlayKind)
            RenderMapPolylineSegments(self, overlayPool, container, mapID, w, h, scale, overlayPts, thickness * 0.88, oStyle)
        else
            self:HidePool(overlayPool)
        end
    end

    if self._frameTrimmedMainPts ~= nil then
        pts = self._frameTrimmedMainPts or nil
    elseif hasAreas and self.objectiveAreas[1] and not self.objectiveAreas[1].isFocalPOI and pts and #pts >= 2 then
        self._trimMainScratch = self._trimMainScratch or {}
        self._trimMainPt = self._trimMainPt or {}
        pts = self:TrimPolylineAtArea(pts, self.objectiveAreas[1], self._trimMainScratch, self._trimMainPt)
    end

    if suppressed or not pts or #pts < 2 then
        self:HidePool(pool)
        return
    end

    local style = self:GetRouteStyle(self.routeKind)
    RenderMapPolylineSegments(self, pool, container, mapID, w, h, scale, pts, thickness, style)
end

function MapLines:UpdateWorldMap(pts, suppressed, playerPos)
    self:UpdateMapSurface(
        _G.WorldMapFrame, "worldLineFrame", self.worldPool, self.worldAreaPool, self.worldFillPool, self.worldBranchPool, "worldMarker",
        self.WORLD_THICKNESS, self.WORLD_MARKER_SIZE, pts, suppressed, playerPos, self.worldOverlayPool, "worldOverlayMarker", self.worldPreviewPool,
        self.worldOverlayAreaPool, self.worldOverlayFillPool
    )
end

function MapLines:UpdateBattlefieldMap(pts, suppressed, playerPos)
    self:UpdateMapSurface(
        _G.BattlefieldMapFrame, "battlefieldLineFrame", self.battlefieldPool, self.battlefieldAreaPool, self.battlefieldFillPool, self.battlefieldBranchPool, "battlefieldMarker",
        self.BATTLEFIELD_THICKNESS, self.BATTLEFIELD_MARKER_SIZE, pts, suppressed, playerPos, self.battlefieldOverlayPool, "battlefieldOverlayMarker", self.battlefieldPreviewPool,
        self.battlefieldOverlayAreaPool, self.battlefieldOverlayFillPool
    )
end

local function ProjectMinimapNormalized(pt, wp, net, radius, rotate, sinF, cosF)
    local wpt = (pt and pt._isWorld == true and IsSafeNumber(pt.x) and IsSafeNumber(pt.y)) and pt or (net and net:ToWorldPos(pt) or pt)
    if not wpt or (wpt.instanceID or 1) ~= (wp.instanceID or 1) then return nil, nil end
    -- WoW world: +X is North, +Y is West. Minimap UI: +X is East (-Y), +Y is North (+X)
    local rx = (wp.y or 0) - (wpt.y or 0)
    local ry = (wpt.x or 0) - (wp.x or 0)
    if rotate and (sinF ~= 0 or cosF ~= 1) then
        local tx = rx * cosF + ry * sinF
        local ty = -rx * sinF + ry * cosF
        rx, ry = tx, ty
    end
    return rx / radius, ry / radius
end

function MapLines:ComputeEdgeChevronRotation(mx, my)
    if not IsSafeNumber(mx) or not IsSafeNumber(my) or (mx == 0 and my == 0) then
        return 0
    end
    return math.atan2(my, mx) - (math.pi * 0.5)
end

local function UpdateSingleMinimapMarker(self, mm, markerField, m, wp, net, radius, rotate, sinF, cosF, mmW, mmH, defaultKind)
    local cur = self[markerField]
    if not m or not m.pos then
        if cur and cur.Hide then cur:Hide() end
        return
    end
    local baseStyle = self:GetRouteStyle(defaultKind or self.routeKind)
    local mStyle = m.kind and self:GetRouteStyle(m.kind) or baseStyle
    local mx, my = ProjectMinimapNormalized(m.pos, wp, net, radius, rotate, sinF, cosF)
    if not mx or not my then
        if cur and cur.Hide then cur:Hide() end
        return
    end
    local r = math.sqrt(mx * mx + my * my)
    local isOutside = r > 0.94
    if isOutside then
        mx = (mx / r) * 0.94
        my = (my / r) * 0.94
    end
    local useMinimapIcon = (not isOutside) and (m.minimapIcon == true or mStyle.minimapIcon == true)
    local ringOnly = (not isOutside) and (not useMinimapIcon) and ((m.ringOnly == true) or (mStyle.ringOnly == true))
    local iconTex = useMinimapIcon and (m.iconTexture or mStyle.iconTexture) or nil
    local iconCrop = useMinimapIcon and ((m.iconCrop ~= nil) and (m.iconCrop == true) or (mStyle.iconCrop == true)) or false
    local mSize = (isOutside or useMinimapIcon) and 16 or (ringOnly and 18 or 14)
    local mmBaseLevel = (mm.GetFrameLevel and mm:GetFrameLevel()) or 5
    local mLevel = ringOnly and math.max(1, mmBaseLevel + 1) or (mmBaseLevel + 15)
    cur = EnsureMarkerFrame(cur, mm, mSize, mLevel, nil, mStyle.markerColor, ringOnly, iconTex, iconCrop)
    self[markerField] = cur
    if cur then
        if cur.icon then
            local rot = isOutside and self:ComputeEdgeChevronRotation(mx, my) or 0
            if not ringOnly then
                local targetTex = isOutside and self.MINIMAP_CHEVRON_TEXTURE or self.MARKER_TEXTURE
                if cur._activeTexture ~= targetTex and cur.icon.SetTexture then
                    cur.icon:SetTexture(targetTex)
                    cur._activeTexture = targetTex
                end
                if cur.icon.SetRotation and cur._edgeRotation ~= rot then
                    cur.icon:SetRotation(rot)
                end
            end
            cur._isEdgeChevron = isOutside
            cur._edgeRotation = rot
        end
        local dropLines = m.dropLines
        if not dropLines then
            if not m._dropLinesResolved then
                m._cachedDropLines = self.ResolveMarkerDropLines and self:ResolveMarkerDropLines(m) or nil
                m._dropLinesResolved = true
            end
            dropLines = m._cachedDropLines
        end
        ConfigureMarkerButton(cur, m.title, m.subtitle, dropLines)
        local elevDir, elevDz = nil, nil
        if not isOutside then
            local tp = CR.Navigation and CR.Navigation.TerrainPathfinder
            local pts = (m == self.overlayMarker) and self.overlayPoints or self.rawPoints
            if tp and tp.ResolveElevationDelta and wp then
                local px, py = wp.x or 0, wp.y or 0
                local sameElevPos = m._elevPosX and m._elevPosY and ((px - m._elevPosX) * (px - m._elevPosX) + (py - m._elevPosY) * (py - m._elevPosY)) < 16 and m._elevPts == pts
                if sameElevPos then
                    elevDir, elevDz = m._elevDir, m._elevDz
                else
                    elevDir, elevDz = tp:ResolveElevationDelta(wp, m.pos, pts, true)
                    m._elevPosX, m._elevPosY, m._elevPts, m._elevDir, m._elevDz = px, py, pts, elevDir, elevDz
                end
            end
        end
        UpdateMarkerElevation(cur, elevDir, elevDz, mSize, mStyle.markerColor)
        SetSinglePointFast(cur, "CENTER", mm, "CENTER", mx * mmW, my * mmH)
        cur:Show()
    end
end

local function RenderMinimapPolyline(self, pool, mmCanvas, wp, net, radius, rotate, sinF, cosF, mmW, mmH, pts, style, thickness)
    local color = style.color
    local used = 0
    if not pool or not pts or #pts < 2 then
        self:HidePool(pool)
        return
    end
    -- Project all valid same-instance points without breaking the chain on isolated nil vertices
    local pCount = 0
    for i = 1, #pts do
        local nx, ny = ProjectMinimapNormalized(pts[i], wp, net, radius, rotate, sinF, cosF)
        if nx and ny then
            pCount = pCount + 1
            _mmPtsX[pCount] = nx
            _mmPtsY[pCount] = ny
        end
    end
    if pCount >= 2 then
        -- Coalesce sub-pixel curved micro-segments (< 3px) so WoW Line shaders never drop segments on Minimap
        local simpCount = 1
        _mmSimpX[1] = _mmPtsX[1]
        _mmSimpY[1] = _mmPtsY[1]
        local lastX, lastY = _mmPtsX[1], _mmPtsY[1]
        local lastInside = (lastX * lastX + lastY * lastY) <= 0.8836 -- 0.94^2
        for i = 2, pCount - 1 do
            local cx, cy = _mmPtsX[i], _mmPtsY[i]
            local curInside = (cx * cx + cy * cy) <= 0.8836
            local dxPx = (cx - lastX) * mmW
            local dyPx = (cy - lastY) * mmH
            if (dxPx * dxPx + dyPx * dyPx) >= 9.0 or curInside ~= lastInside then
                simpCount = simpCount + 1
                _mmSimpX[simpCount] = cx
                _mmSimpY[simpCount] = cy
                lastX, lastY = cx, cy
                lastInside = curInside
            end
        end
        local endX, endY = _mmPtsX[pCount], _mmPtsY[pCount]
        local endDx = (endX - lastX) * mmW
        local endDy = (endY - lastY) * mmH
        if simpCount == 1 or (endDx * endDx + endDy * endDy) > 0.25 then
            simpCount = simpCount + 1
        end
        _mmSimpX[simpCount] = endX
        _mmSimpY[simpCount] = endY

        if style.dashed then
            local clipCount = 0
            for i = 1, simpCount - 1 do
                local cax, cay, cbx, cby = self:ClipSegmentCircle(_mmSimpX[i], _mmSimpY[i], _mmSimpX[i + 1], _mmSimpY[i + 1], 0.94)
                if cax then
                    clipCount = clipCount + 1
                    _clipAX[clipCount] = cax * mmW
                    _clipAY[clipCount] = cay * mmH
                    _clipBX[clipCount] = cbx * mmW
                    _clipBY[clipCount] = cby * mmH
                end
            end
            used = EmitContinuousDashes(clipCount, AcquireMinimapLine, pool, mmCanvas, "CENTER", used, thickness, color, 10, MAX_MINIMAP_DASHES)
        else
            for i = 1, simpCount - 1 do
                local cax, cay, cbx, cby = self:ClipSegmentCircle(_mmSimpX[i], _mmSimpY[i], _mmSimpX[i + 1], _mmSimpY[i + 1], 0.94)
                if cax then
                    local axPx, ayPx = cax * mmW, cay * mmH
                    local bxPx, byPx = cbx * mmW, cby * mmH
                    used = used + 1
                    local seg = AcquireMinimapLine(pool, mmCanvas, used, thickness, color)
                    local line = seg and seg.line
                    if line then
                        SetLineEndpointsFast(line, "CENTER", mmCanvas, axPx, ayPx, bxPx, byPx)
                        ShowSegmentLine(seg)
                        if seg.cap then
                            SetSinglePointFast(seg.cap, "CENTER", mmCanvas, "CENTER", bxPx, byPx)
                            ShowSegmentCap(seg)
                        end
                    end
                end
            end
        end
    end
    for i = used + 1, #pool do
        HideSegment(pool[i])
    end
end

function MapLines:UpdateMinimap(pts, playerPos, suppressed)
    local mm = _G.Minimap
    if not mm or not mm.IsShown or not mm:IsShown() or not playerPos then
        self:HidePool(self.minimapPool)
        self:HidePool(self.minimapAreaPool)
        self:HidePool(self.minimapFillPool)
        self:HidePool(self.minimapBranchPool)
        self:HidePool(self.minimapOverlayPool)
        self:HidePool(self.minimapOverlayAreaPool)
        self:HidePool(self.minimapOverlayFillPool)
        if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
        if self.minimapOverlayMarker and self.minimapOverlayMarker.Hide then self.minimapOverlayMarker:Hide() end
        return
    end
    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    if not wp or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) then
        self:HidePool(self.minimapPool)
        self:HidePool(self.minimapAreaPool)
        self:HidePool(self.minimapFillPool)
        self:HidePool(self.minimapBranchPool)
        self:HidePool(self.minimapOverlayPool)
        self:HidePool(self.minimapOverlayAreaPool)
        self:HidePool(self.minimapOverlayFillPool)
        if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
        if self.minimapOverlayMarker and self.minimapOverlayMarker.Hide then self.minimapOverlayMarker:Hide() end
        return
    end

    local radius
    if _G.C_Minimap and type(_G.C_Minimap.GetViewRadius) == "function" then
        local okR, vr = pcall(_G.C_Minimap.GetViewRadius)
        if okR and IsSafeNumber(vr) and vr > 0 then
            radius = vr
        end
    end
    if not radius then
        local zoom = (mm.GetZoom and mm:GetZoom()) or 0
        if not IsSafeNumber(zoom) then zoom = 0 end
        local isIndoor = _G.IsIndoors and _G.IsIndoors()
        radius = ((isIndoor and MINIMAP_SIZES.indoor[zoom]) or MINIMAP_SIZES.outdoor[zoom] or 300) * 0.5
    end
    local rawW = mm.GetWidth and mm:GetWidth()
    local rawH = mm.GetHeight and mm:GetHeight()
    local mmW = (IsSafeNumber(rawW) and rawW or 140) * 0.5
    local mmH = (IsSafeNumber(rawH) and rawH or 140) * 0.5

    local rotate = _G.GetCVar and _G.GetCVar("rotateMinimap") == "1"
    local facing = 0
    if rotate and _G.GetPlayerFacing then
        local okF, rawFacing = pcall(_G.GetPlayerFacing)
        if okF and IsSafeNumber(rawFacing) then
            facing = rawFacing
        end
    end
    local sinF, cosF = math.sin(facing), math.cos(facing)

    local hasAreas = (not self.isTravelPhase) and type(self.objectiveAreas) == "table" and #self.objectiveAreas > 0
    local primaryArea = hasAreas and self.objectiveAreas[1] or nil
    local hideMarkerForArea = false
    if primaryArea and not primaryArea.isFocalPOI and primaryArea.center and net and net.PlanarDistance then
        local cDist = net:PlanarDistance(playerPos, primaryArea.center)
        if cDist <= (radius + (primaryArea.radiusYards or 95)) then
            hideMarkerForArea = true
        end
    end

    -- Minimap objective marker (hidden once the primary green area outline is visible inside minimap)
    UpdateSingleMinimapMarker(self, mm, "minimapMarker", (not hideMarkerForArea) and self.targetMarker or nil, wp, net, radius, rotate, sinF, cosF, mmW, mmH, self.routeKind)
    UpdateSingleMinimapMarker(self, mm, "minimapOverlayMarker", self.overlayMarker, wp, net, radius, rotate, sinF, cosF, mmW, mmH, self.overlayKind)

    local mmCanvas = self:EnsureMinimapLineFrame(mm) or mm
    local usedArea = 0
    local usedFill = 0
    local usedBranch = 0
    if hasAreas then
        local branchCands = nil
        local guid = CR.Navigation and CR.Navigation.ObjectiveAreaGuidance
        for _, area in ipairs(self.objectiveAreas) do
            local cDist = (area.center and net and net.PlanarDistance) and net:PlanarDistance(playerPos, area.center) or 0
            if not area.isFocalPOI and type(area.outline) == "table" and #area.outline >= 3 then
                local areaR = area.radiusYards or 95
                if cDist <= (radius + areaR + 40) then
                    local outlineSrc = area._worldOutline or area.outline
                    local n = #area.outline
                    for i = 1, n do
                        _projX[i], _projY[i] = ProjectMinimapNormalized(outlineSrc[i] or area.outline[i], wp, net, radius, rotate, sinF, cosF)
                    end

                    local fillParent = (mm and mm.CreateTexture) and mm or mmCanvas
                    local fillColor = area.isPrimary and self.AREA_FILL_MINIMAP_PRIMARY_COLOR or self.AREA_FILL_MINIMAP_SECONDARY_COLOR
                    usedFill = FillPolygonCircle(self.minimapFillPool, fillParent, usedFill, _projX, _projY, n, mmW, mmH, fillColor, self.FILL_SCANLINES_MINIMAP, 0.90, "BORDER", -8)

                    local borderColor = area.isPrimary and self.AREA_OUTLINE_PRIMARY_COLOR or self.AREA_OUTLINE_SECONDARY_COLOR
                    local borderThick = self.MINIMAP_THICKNESS * (area.isPrimary and 1.15 or 0.85)
                    for i = 1, n do
                        local ni = (i % n) + 1
                        local ax, ay, bx, by = _projX[i], _projY[i], _projX[ni], _projY[ni]
                        if ax and ay and bx and by then
                            local cax, cay, cbx, cby = self:ClipSegmentCircle(ax, ay, bx, by, 0.94)
                            if cax then
                                usedArea = usedArea + 1
                                local seg = AcquireMinimapLine(self.minimapAreaPool, mmCanvas, usedArea, borderThick, borderColor)
                                local line = seg and seg.line
                                if line then
                                    local bxPx, byPx = cbx * mmW, cby * mmH
                                    SetLineEndpointsFast(line, "CENTER", mmCanvas, cax * mmW, cay * mmH, bxPx, byPx)
                                    ShowSegmentLine(seg)
                                    if seg.cap then
                                        SetSinglePointFast(seg.cap, "CENTER", mmCanvas, "CENTER", bxPx, byPx)
                                        ShowSegmentCap(seg)
                                    end
                                end
                            end
                        end
                    end
                end
            end

            if not suppressed and not area.isPrimary and area.center and not area.isFocalPOI and type(area.outline) == "table" and #area.outline >= 3 then
                local insideArea = guid and guid.IsPointInArea and guid:IsPointInArea(playerPos, area)
                if not insideArea then
                    if not branchCands then branchCands = {} end
                    branchCands[#branchCands + 1] = { area = area, dist = cDist }
                end
            end
        end
        if branchCands then
            if #branchCands > 2 then
                table.sort(branchCands, function(a, b) return a.dist < b.dist end)
            end
            local maxMmBranches = math.min(2, #branchCands)
            for bci = 1, maxMmBranches do
                local area = branchCands[bci].area
                local branchPts = self:GetSecondaryBranchPoints(area, playerPos)
                if branchPts and #branchPts >= 2 then
                    local pCount = 0
                    local prevR2 = 0
                    local nBP = #branchPts
                    for bi = 1, nBP do
                        local nbx, nby = ProjectMinimapNormalized(branchPts[bi], wp, net, radius, rotate, sinF, cosF)
                        if nbx and nby then
                            pCount = pCount + 1
                            _mmPtsX[pCount] = nbx
                            _mmPtsY[pCount] = nby
                            local r2 = nbx * nbx + nby * nby
                            if bi >= 3 and r2 > 1.25 and r2 > prevR2 then
                                break
                            end
                            prevR2 = r2
                        end
                    end
                    if pCount >= 2 then
                        local simpCount = 1
                        _mmSimpX[1] = _mmPtsX[1]
                        _mmSimpY[1] = _mmPtsY[1]
                        local lastX, lastY = _mmPtsX[1], _mmPtsY[1]
                        local lastInside = (lastX * lastX + lastY * lastY) <= 0.8836
                        for bi = 2, pCount - 1 do
                            local cx, cy = _mmPtsX[bi], _mmPtsY[bi]
                            local curInside = (cx * cx + cy * cy) <= 0.8836
                            local dxPx = (cx - lastX) * mmW
                            local dyPx = (cy - lastY) * mmH
                            if (dxPx * dxPx + dyPx * dyPx) >= 9.0 or curInside ~= lastInside then
                                simpCount = simpCount + 1
                                _mmSimpX[simpCount] = cx
                                _mmSimpY[simpCount] = cy
                                lastX, lastY = cx, cy
                                lastInside = curInside
                            end
                        end
                        local endX, endY = _mmPtsX[pCount], _mmPtsY[pCount]
                        local endDx = (endX - lastX) * mmW
                        local endDy = (endY - lastY) * mmH
                        if simpCount == 1 or (endDx * endDx + endDy * endDy) > 0.25 then
                            simpCount = simpCount + 1
                        end
                        _mmSimpX[simpCount] = endX
                        _mmSimpY[simpCount] = endY
                        local clipCount = 0
                        for bi = 1, simpCount - 1 do
                            local cax, cay, cbx, cby = self:ClipSegmentCircle(_mmSimpX[bi], _mmSimpY[bi], _mmSimpX[bi + 1], _mmSimpY[bi + 1], 0.94)
                            if cax then
                                clipCount = clipCount + 1
                                _clipAX[clipCount] = cax * mmW
                                _clipAY[clipCount] = cay * mmH
                                _clipBX[clipCount] = cbx * mmW
                                _clipBY[clipCount] = cby * mmH
                            end
                        end
                        usedBranch = EmitContinuousDashes(clipCount, AcquireMinimapLine, self.minimapBranchPool, mmCanvas, "CENTER", usedBranch, self.MINIMAP_THICKNESS * 0.72, self.AREA_BRANCH_COLOR, 8, MAX_BRANCH_MINIMAP_DASHES)
                    end
                end
            end
        end
        for i = usedArea + 1, #self.minimapAreaPool do
            HideSegment(self.minimapAreaPool[i])
        end
        for i = usedFill + 1, #self.minimapFillPool do
            HideFillTexture(self.minimapFillPool[i])
        end
        for i = usedBranch + 1, #self.minimapBranchPool do
            HideSegment(self.minimapBranchPool[i])
        end
    else
        self:HidePool(self.minimapAreaPool)
        self:HidePool(self.minimapFillPool)
        self:HidePool(self.minimapBranchPool)
    end

    local ovArea = self.overlayArea
    if ovArea and not ovArea.isFocalPOI and type(ovArea.outline) == "table" and #ovArea.outline >= 3 then
        local cDist = (ovArea.center and net and net.PlanarDistance) and net:PlanarDistance(playerPos, ovArea.center) or 0
        local areaR = ovArea.radiusYards or 95
        if cDist <= (radius + areaR + 40) then
            local outlineSrc = ovArea._worldOutline or ovArea.outline
            local n = #ovArea.outline
            for i = 1, n do
                _projX[i], _projY[i] = ProjectMinimapNormalized(outlineSrc[i] or ovArea.outline[i], wp, net, radius, rotate, sinF, cosF)
            end
            local fillParent = (mm and mm.CreateTexture) and mm or mmCanvas
            local usedOvFill = FillPolygonCircle(self.minimapOverlayFillPool, fillParent, 0, _projX, _projY, n, mmW, mmH, self.AREA_FILL_MINIMAP_OVERLAY_COLOR, self.FILL_SCANLINES_MINIMAP, 0.90, "BORDER", -8)
            for i = usedOvFill + 1, #self.minimapOverlayFillPool do
                HideFillTexture(self.minimapOverlayFillPool[i])
            end
            local clipCount = 0
            for i = 1, n do
                local ni = (i % n) + 1
                local ax, ay, bx, by = _projX[i], _projY[i], _projX[ni], _projY[ni]
                if ax and ay and bx and by then
                    local cax, cay, cbx, cby = self:ClipSegmentCircle(ax, ay, bx, by, 0.94)
                    if cax then
                        clipCount = clipCount + 1
                        _clipAX[clipCount] = cax * mmW
                        _clipAY[clipCount] = cay * mmH
                        _clipBX[clipCount] = cbx * mmW
                        _clipBY[clipCount] = cby * mmH
                    end
                end
            end
            local usedOvArea = EmitContinuousDashes(clipCount, AcquireMinimapLine, self.minimapOverlayAreaPool, mmCanvas, "CENTER", 0, self.MINIMAP_THICKNESS * 0.95, self.AREA_OUTLINE_OVERLAY_COLOR, 7, MAX_MINIMAP_DASHES)
            for i = usedOvArea + 1, #self.minimapOverlayAreaPool do
                HideSegment(self.minimapOverlayAreaPool[i])
            end
        else
            self:HidePool(self.minimapOverlayAreaPool)
            self:HidePool(self.minimapOverlayFillPool)
        end
    else
        self:HidePool(self.minimapOverlayAreaPool)
        self:HidePool(self.minimapOverlayFillPool)
    end

    local overlayPts = self._frameTrimmedOverlayPts
    if overlayPts == false then
        overlayPts = nil
    elseif overlayPts == nil then
        overlayPts = (self.overlayPoints and #self.overlayPoints >= 2) and self.overlayPoints or nil
        if overlayPts and playerPos then
            self._overlayLiveScratch = self._overlayLiveScratch or {}
            self._overlayOriginScratch = self._overlayOriginScratch or {}
            overlayPts = self:BuildLivePoints(overlayPts, playerPos, self._overlayLiveScratch, self._overlayOriginScratch)
        end
        if overlayPts and #overlayPts >= 2 and ovArea and not ovArea.isFocalPOI then
            self._trimOvScratch = self._trimOvScratch or {}
            self._trimOvPt = self._trimOvPt or {}
            overlayPts = self:TrimPolylineAtArea(overlayPts, ovArea, self._trimOvScratch, self._trimOvPt)
        end
    end
    if overlayPts and #overlayPts >= 2 then
        RenderMinimapPolyline(self, self.minimapOverlayPool, mmCanvas, wp, net, radius, rotate, sinF, cosF, mmW, mmH, overlayPts, self:GetRouteStyle(self.overlayKind), self.MINIMAP_THICKNESS * 0.85)
    else
        self:HidePool(self.minimapOverlayPool)
    end

    if self._frameTrimmedMainPts ~= nil then
        pts = self._frameTrimmedMainPts or nil
    elseif primaryArea and not primaryArea.isFocalPOI and pts and #pts >= 2 then
        self._trimMainScratch = self._trimMainScratch or {}
        self._trimMainPt = self._trimMainPt or {}
        pts = self:TrimPolylineAtArea(pts, primaryArea, self._trimMainScratch, self._trimMainPt)
    end

    if suppressed or not pts or #pts < 2 then
        self:HidePool(self.minimapPool)
        return
    end

    RenderMinimapPolyline(self, self.minimapPool, mmCanvas, wp, net, radius, rotate, sinF, cosF, mmW, mmH, pts, self:GetRouteStyle(self.routeKind), self.MINIMAP_THICKNESS)
end

local function InvalidateSurface(mapFrame)
    MapLines._lastRefreshKey = nil
    local isBfm = (mapFrame == _G.BattlefieldMapFrame)
    local lineField = isBfm and "battlefieldLineFrame" or "worldLineFrame"
    if isBfm then
        MapLines._bfmRenderState = nil
    else
        MapLines._wmRenderState = nil
    end
    if MapLines._staticAreaKeys then
        MapLines._staticAreaKeys[lineField] = nil
    end
    if MapLines._staticOverlayAreaStates then
        MapLines._staticOverlayAreaStates[lineField] = nil
    end
    if MapLines._staticPreviewStates then
        MapLines._staticPreviewStates[lineField] = nil
    end
end

local function HookSingleMapFrame(mapFrame)
    if not mapFrame or not _G.hooksecurefunc then return false end
    if type(mapFrame.OnCanvasScaleChanged) == "function" then
        _G.hooksecurefunc(mapFrame, "OnCanvasScaleChanged", function()
            local canvas = (mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)
            local sQ = math.floor(GetEffectiveCanvasScale(mapFrame, canvas) * 100 + 0.5)
            if mapFrame._crLastHookScaleQ == sQ then
                return
            end
            mapFrame._crLastHookScaleQ = sQ
            InvalidateSurface(mapFrame)
            MapLines._lastRefreshKey = nil
            local sched = CR.BackgroundScheduler
            if sched and sched._onUpdateActive and _G.C_Timer and type(_G.C_Timer.After) == "function" then
                if not MapLines._scaleRefreshPending then
                    MapLines._scaleRefreshPending = true
                    _G.C_Timer.After(0.025, function()
                        MapLines._scaleRefreshPending = nil
                        MapLines:RefreshNow()
                    end)
                end
            else
                MapLines:RefreshNow()
            end
        end)
    end
    if type(mapFrame.SetMapID) == "function" then
        _G.hooksecurefunc(mapFrame, "SetMapID", function()
            local curMapID = mapFrame.GetMapID and mapFrame:GetMapID()
            if curMapID ~= nil and mapFrame._crLastHookMapID == curMapID then
                return
            end
            mapFrame._crLastHookMapID = curMapID
            InvalidateSurface(mapFrame)
            MapLines._lastRefreshKey = nil
            MapLines:RequestRefresh()
        end)
    end
    if type(mapFrame.HookScript) == "function" then
        pcall(mapFrame.HookScript, mapFrame, "OnShow", function()
            mapFrame._crLastHookScaleQ = nil
            mapFrame._crLastHookMapID = nil
            InvalidateSurface(mapFrame)
            MapLines:RefreshNow()
        end)
        pcall(mapFrame.HookScript, mapFrame, "OnHide", function()
            MapLines:HideAreaTooltip()
        end)
    end
    return true
end

function MapLines:EnsureMapHooks()
    if not self._worldHooked and _G.WorldMapFrame then
        if HookSingleMapFrame(_G.WorldMapFrame) then
            self._worldHooked = true
        end
    end
    if not self._bfmHooked and _G.BattlefieldMapFrame then
        if HookSingleMapFrame(_G.BattlefieldMapFrame) then
            self._bfmHooked = true
        end
    end
end

function MapLines:PrewarmPools(counts)
    if not counts and self._poolsPrewarmed then return end
    local c = counts or {}
    local didAny = false

    local wm = _G.WorldMapFrame
    local canvas = wm and ((wm.GetCanvas and wm:GetCanvas()) or wm.ScrollContainer) or nil
    if canvas then
        local wc = self:EnsureWorldLineFrame(canvas)
        if wc then
            for i = 1, (c.worldLines or 24) do
                if not self.worldPool[i] then
                    local seg = AcquireWorldSegment(self.worldPool, wc, i, self.WORLD_THICKNESS, self.LINE_COLOR)
                    HideSegment(seg)
                end
            end
            for i = 1, (c.worldAreas or 24) do
                if not self.worldAreaPool[i] then
                    local seg = AcquireWorldSegment(self.worldAreaPool, wc, i, self.WORLD_THICKNESS, self.AREA_PRIMARY_COLOR)
                    HideSegment(seg)
                end
            end
            for i = 1, (c.worldFills or 32) do
                if not self.worldFillPool[i] then
                    local tex = AcquireFillTexture(self.worldFillPool, wc, i, self.AREA_FILL_PRIMARY_COLOR)
                    if tex and tex.Hide then tex:Hide() end
                    if tex then tex._crHidden = true end
                end
            end
            didAny = true
        end
    end

    local mm = _G.Minimap
    if mm then
        local mc = self:EnsureMinimapLineFrame(mm)
        if mc then
            for i = 1, (c.minimapLines or 24) do
                if not self.minimapPool[i] then
                    local seg = AcquireMinimapLine(self.minimapPool, mc, i, self.MINIMAP_THICKNESS, self.LINE_COLOR)
                    HideSegment(seg)
                end
            end
            for i = 1, (c.minimapAreas or 16) do
                if not self.minimapAreaPool[i] then
                    local seg = AcquireMinimapLine(self.minimapAreaPool, mc, i, self.MINIMAP_THICKNESS, self.AREA_PRIMARY_COLOR)
                    HideSegment(seg)
                end
            end
            local fillParent = (mm and mm.CreateTexture) and mm or mc
            for i = 1, (c.minimapFills or 28) do
                if not self.minimapFillPool[i] then
                    local tex = AcquireFillTexture(self.minimapFillPool, fillParent, i, self.AREA_FILL_MINIMAP_PRIMARY_COLOR, "BORDER", -8)
                    if tex and tex.Hide then tex:Hide() end
                    if tex then tex._crHidden = true end
                end
            end
            didAny = true
        end
    end

    if didAny or counts then
        self._poolsPrewarmed = true
    end
end

function MapLines:RefreshNow()
    if (self._batchDepth or 0) > 0 then
        self._batchDirty = true
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter("maplines.refreshBatchedSkip")
        end
        return
    end
    self:EnsureMapHooks()
    local showLines = not (CR.Config and CR.Config.Get and CR.Config:Get("showMapLines") == false)
    local hideForDungeon = (CR.EventBus and CR.EventBus.ShouldHideDungeonNavigation and CR.EventBus:ShouldHideDungeonNavigation(CR.lastSnapshot) == true) or false
    if not showLines or hideForDungeon then
        if self._lastRefreshKey == "hidden" then return end
        self._lastRefreshKey = "hidden"
        if self._staticAreaKeys then
            for k in pairs(self._staticAreaKeys) do self._staticAreaKeys[k] = nil end
        else
            self._staticAreaKeys = {}
        end
        self:HidePool(self.worldPool)
        self:HidePool(self.worldAreaPool)
        self:HidePool(self.worldFillPool)
        self:HidePool(self.worldBranchPool)
        self:HidePool(self.battlefieldPool)
        self:HidePool(self.battlefieldAreaPool)
        self:HidePool(self.battlefieldFillPool)
        self:HidePool(self.battlefieldBranchPool)
        self:HidePool(self.minimapPool)
        self:HidePool(self.minimapAreaPool)
        self:HidePool(self.minimapFillPool)
        self:HidePool(self.minimapBranchPool)
        self:HidePool(self.worldPreviewPool)
        self:HidePool(self.battlefieldPreviewPool)
        self:HidePool(self.worldOverlayPool)
        self:HidePool(self.worldOverlayAreaPool)
        self:HidePool(self.worldOverlayFillPool)
        self:HidePool(self.battlefieldOverlayPool)
        self:HidePool(self.battlefieldOverlayAreaPool)
        self:HidePool(self.battlefieldOverlayFillPool)
        self:HidePool(self.minimapOverlayPool)
        self:HidePool(self.minimapOverlayAreaPool)
        self:HidePool(self.minimapOverlayFillPool)
        self:HideMarkers()
        return
    end
    local wm = _G.WorldMapFrame
    local wmShown = wm and wm.IsShown and wm:IsShown() == true or false
    local wmMap = (wmShown and wm.GetMapID and wm:GetMapID()) or 0
    local wmScaleQ = math.floor(((wmShown and wm.GetCanvasScale and tonumber(wm:GetCanvasScale())) or 0) * 100 + 0.5)
    local bfm = _G.BattlefieldMapFrame
    local bfmShown = bfm and bfm.IsShown and bfm:IsShown() == true or false
    local bfmMap = (bfmShown and bfm.GetMapID and bfm:GetMapID()) or 0
    local pos = nil
    local lastSnapPos = CR.lastSnapshot and CR.lastSnapshot.position
    if type(_G.UnitPosition) == "function" and lastSnapPos and lastSnapPos.uiMapID then
        local okU, wy, wx, _, instID = pcall(_G.UnitPosition, "player")
        if okU and IsSafeNumber(wy) and IsSafeNumber(wx) and (wy ~= 0 or wx ~= 0)
            and (not lastSnapPos.instanceID or instID == lastSnapPos.instanceID)
        then
            _fastPosScratch.x = wy
            _fastPosScratch.y = wx
            _fastPosScratch.instanceID = instID or lastSnapPos.instanceID or 1
            _fastPosScratch.uiMapID = lastSnapPos.uiMapID
            pos = _fastPosScratch
        end
    end
    if not pos then
        pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
    end
    local mm = _G.Minimap
    local mmShown = mm and mm.IsShown and mm:IsShown() == true or false
    local mmZoom = (mmShown and mm.GetZoom and mm:GetZoom()) or -1
    local rotate = mmShown and _G.GetCVar and _G.GetCVar("rotateMinimap") == "1"
    local facing = 0
    if rotate and _G.GetPlayerFacing then
        local okF, rf = pcall(_G.GetPlayerFacing)
        if okF and IsSafeNumber(rf) then
            local mult = (_G.InCombatLockdown and _G.InCombatLockdown() == true) and 16 or 28
            facing = math.floor(rf * mult + 0.5)
        end
    end
    local rev = self._revision or 0
    local quant = (self.GetEffectiveUpdateInterval and self:GetEffectiveUpdateInterval() <= 0.055) and 1.5 or 2.5
    local pxKey = pos and IsSafeNumber(pos.x) and math.floor(pos.x / quant + 0.5) or 0
    local pyKey = pos and IsSafeNumber(pos.y) and math.floor(pos.y / quant + 0.5) or 0
    if self._lastRefreshKey == true
        and self._lkRev == rev and self._lkPx == pxKey and self._lkPy == pyKey and self._lkFacing == facing
        and self._lkWmShown == wmShown and self._lkWmMap == wmMap and self._lkWmScaleQ == wmScaleQ
        and self._lkBfmShown == bfmShown and self._lkBfmMap == bfmMap
        and self._lkMmShown == mmShown and self._lkMmZoom == mmZoom
    then
        self._lastRefreshSkipped = true
        if CR.Profiler and CR.Profiler.IncCounter then
            CR.Profiler:IncCounter("maplines.refreshKeySkip")
        end
        return
    end
    if self._lastRefreshKey == nil then
        self._wmRenderState = nil
        self._bfmRenderState = nil
    end
    self._lastRefreshKey = true
    self._lkRev, self._lkPx, self._lkPy, self._lkFacing = rev, pxKey, pyKey, facing
    self._lkWmShown, self._lkWmMap, self._lkWmScaleQ = wmShown, wmMap, wmScaleQ
    self._lkBfmShown, self._lkBfmMap = bfmShown, bfmMap
    self._lkMmShown, self._lkMmZoom = mmShown, mmZoom
    self._lastRefreshSkipped = false
    self._accum = 0
    local schedNow = CR.BackgroundScheduler
    if schedNow and schedNow._onUpdateActive == true and schedNow.frameSeq ~= nil then
        self._lastExecutedFrameSeq = schedNow.frameSeq
    end
    local prof = CR.Profiler
    if prof and prof.IncCounter then
        prof:IncCounter("maplines.refreshExecuted")
    end
    local t0, m0 = prof and prof:Begin("MapLines:RefreshNow")

    local suppressed = self.suppressed
    if not self.isTravelPhase then
        local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
        if first and pos and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate then
            local evalDx = self._lastAreaEvalX and IsSafeNumber(pos.x) and (pos.x - self._lastAreaEvalX) or 999
            local evalDy = self._lastAreaEvalY and IsSafeNumber(pos.y) and (pos.y - self._lastAreaEvalY) or 999
            local evalThreshSq = (pos.coordSpace == "map" and math.abs(pos.x or 0) <= 100 and math.abs(pos.y or 0) <= 100) and 0.0225 or 36
            if self._lastAreaEvalRev ~= rev or self._lastAreaSuppressed == nil or (evalDx * evalDx + evalDy * evalDy) >= evalThreshSq then
                local areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, pos, CR.currentPlan.graph, self.objectiveAreas)
                if areaRes and areaRes.suppress ~= nil then
                    self._lastAreaSuppressed = (areaRes.suppress == true)
                else
                    self._lastAreaSuppressed = self.suppressed
                end
                self._lastAreaEvalRev = rev
                self._lastAreaEvalX = pos.x
                self._lastAreaEvalY = pos.y
            end
            if self._lastAreaSuppressed ~= nil then
                suppressed = self._lastAreaSuppressed
            end
        end
    end
    local pts = self.smoothPoints
    local livePts = (pts and #pts >= 2) and self:BuildLivePoints(pts, pos) or EMPTY_PTS
    local hasAreas = (not self.isTravelPhase) and type(self.objectiveAreas) == "table" and #self.objectiveAreas > 0
    if hasAreas and self.objectiveAreas[1] and not self.objectiveAreas[1].isFocalPOI and livePts and #livePts >= 2 then
        self._trimMainScratch = self._trimMainScratch or {}
        self._trimMainPt = self._trimMainPt or {}
        self._frameTrimmedMainPts = self:TrimPolylineAtArea(livePts, self.objectiveAreas[1], self._trimMainScratch, self._trimMainPt) or false
    else
        self._frameTrimmedMainPts = livePts
    end
    local ovPts = (self.overlayPoints and #self.overlayPoints >= 2) and self.overlayPoints or nil
    if ovPts then
        if pos then
            self._overlayLiveScratch = self._overlayLiveScratch or {}
            self._overlayOriginScratch = self._overlayOriginScratch or {}
            ovPts = self:BuildLivePoints(ovPts, pos, self._overlayLiveScratch, self._overlayOriginScratch)
        end
        if ovPts and #ovPts >= 2 and self.overlayArea and not self.overlayArea.isFocalPOI then
            self._trimOvScratch = self._trimOvScratch or {}
            self._trimOvPt = self._trimOvPt or {}
            ovPts = self:TrimPolylineAtArea(ovPts, self.overlayArea, self._trimOvScratch, self._trimOvPt)
        end
        self._frameTrimmedOverlayPts = (ovPts and #ovPts >= 2) and ovPts or false
    else
        self._frameTrimmedOverlayPts = false
    end
    local posX = (pos and IsSafeNumber(pos.x)) and pos.x or nil
    local posY = (pos and IsSafeNumber(pos.y)) and pos.y or nil
    local isMapPct = pos and (pos.coordSpace == "map" and posX and posY and math.abs(posX) <= 100 and math.abs(posY) <= 100)
    local wmState = self._wmRenderState
    local wmMoved = true
    if wmState and wmState.shown == wmShown and wmState.rev == rev and wmState.mapID == wmMap
        and wmState.scaleQ == wmScaleQ and wmState.sup == suppressed
    then
        if not wmShown then
            wmMoved = false
        elseif posX and posY and wmState.px and wmState.py and wmState.isMapPct == isMapPct then
            local dx, dy = posX - wmState.px, posY - wmState.py
            local threshSq = isMapPct and (0.4 * 0.4) or 196
            wmMoved = (dx * dx + dy * dy) >= threshSq
        end
    end
    if wmMoved then
        self:UpdateWorldMap(livePts, suppressed, pos)
        if not wmState then wmState = {}; self._wmRenderState = wmState end
        wmState.shown, wmState.rev, wmState.mapID, wmState.scaleQ, wmState.sup = wmShown, rev, wmMap, wmScaleQ, suppressed
        wmState.px, wmState.py, wmState.isMapPct = posX, posY, isMapPct
    end

    local bfmState = self._bfmRenderState
    local bfmMoved = true
    if bfmState and bfmState.shown == bfmShown and bfmState.rev == rev and bfmState.mapID == bfmMap
        and bfmState.sup == suppressed
    then
        if not bfmShown then
            bfmMoved = false
        elseif posX and posY and bfmState.px and bfmState.py and bfmState.isMapPct == isMapPct then
            local dx, dy = posX - bfmState.px, posY - bfmState.py
            local threshSq = isMapPct and (0.4 * 0.4) or 196
            bfmMoved = (dx * dx + dy * dy) >= threshSq
            if not bfmMoved and prof and prof.IncCounter then
                prof:IncCounter("maplines.bfmMoveSkip")
            end
        end
    end
    if bfmMoved then
        self:UpdateBattlefieldMap(livePts, suppressed, pos)
        if not bfmState then bfmState = {}; self._bfmRenderState = bfmState end
        bfmState.shown, bfmState.rev, bfmState.mapID, bfmState.sup = bfmShown, rev, bfmMap, suppressed
        bfmState.px, bfmState.py, bfmState.isMapPct = posX, posY, isMapPct
    end
    self:UpdateMinimap(livePts, pos, suppressed)
    self._frameTrimmedMainPts = nil
    self._frameTrimmedOverlayPts = nil
    local elapsedMs = nil
    if prof and t0 then
        elapsedMs = prof:End("MapLines:RefreshNow", t0, m0)
    end
    if type(elapsedMs) == "number" then
        self._lastRefreshMs = elapsedMs
        if elapsedMs >= 3.5 and CR.BackgroundScheduler and CR.BackgroundScheduler.frameSeq then
            CR.BackgroundScheduler.usedFrameSeq = CR.BackgroundScheduler.frameSeq
        end
    end
end

local function PointInOrNearPolygonPx(px, py, projX, projY, n, scaleX, scaleY, marginPx)
    if n < 3 then return false end
    local inside = false
    local marginSq = (marginPx or 6.0) ^ 2
    local j = n
    for i = 1, n do
        local axNorm, ayNorm = projX[i], projY[i]
        local bxNorm, byNorm = projX[j], projY[j]
        if not axNorm or not ayNorm or not bxNorm or not byNorm then
            return false
        end
        local ax, ay = axNorm * scaleX, ayNorm * scaleY
        local bx, by = bxNorm * scaleX, byNorm * scaleY
        if ((ay > py) ~= (by > py)) then
            local dy = by - ay
            if dy == 0 then dy = 1e-9 end
            if px < (bx - ax) * (py - ay) / dy + ax then
                inside = not inside
            end
        end
        local dx, dy = bx - ax, by - ay
        local len2 = dx * dx + dy * dy
        local t = len2 > 1e-9 and (((px - ax) * dx + (py - ay) * dy) / len2) or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local cx, cy = ax + t * dx, ay + t * dy
        local ox, oy = px - cx, py - cy
        if (ox * ox + oy * oy) <= marginSq then
            return true
        end
        j = i
    end
    return inside
end

function MapLines:EnsureAreaTooltipOwner()
    if self._areaTooltipOwnerFrame then
        return self._areaTooltipOwnerFrame
    end
    local owner = nil
    if _G.CreateFrame then
        local ok, f = pcall(_G.CreateFrame, "Frame", nil, _G.UIParent)
        if ok and f then
            if f.EnableMouse then f:EnableMouse(false) end
            owner = f
        end
    end
    self._areaTooltipOwnerFrame = owner or {}
    return self._areaTooltipOwnerFrame
end

function MapLines:HideAreaTooltip()
    if not self._areaTooltipActive then
        return
    end
    local tt = _G.GameTooltip
    local owner = self._areaTooltipOwnerFrame
    if tt and tt.Hide and (not tt.GetOwner or tt:GetOwner() == owner) then
        tt:Hide()
    end
    self._areaTooltipActive = false
    self._areaTooltipKey = nil
    self._areaTooltipShownAt = nil
end

function MapLines:IsCursorOverSurface(targetFrame, altFrame)
    if not targetFrame then return false end
    local focus = nil
    if type(_G.GetMouseFoci) == "function" then
        local ok, foci = pcall(_G.GetMouseFoci)
        if ok and type(foci) == "table" and foci[1] then
            focus = foci[1]
        end
    elseif type(_G.GetMouseFocus) == "function" then
        local ok, mf = pcall(_G.GetMouseFocus)
        if ok and mf then
            focus = mf
        end
    else
        return true
    end
    if not focus then
        return true
    end
    local cur = focus
    for _ = 1, 8 do
        if not cur then break end
        if cur == targetFrame or (altFrame and cur == altFrame) then
            return true
        end
        if type(cur.GetParent) == "function" then
            cur = cur:GetParent()
        else
            break
        end
    end
    return false
end

local function AcquireTooltipQuestieDBLib()
    local qdbProvider = CR.Providers and CR.Providers.QuestieDB
    if qdbProvider and type(qdbProvider.AcquireLibrary) == "function" then
        local ok, lib = pcall(qdbProvider.AcquireLibrary, qdbProvider)
        if ok and type(lib) == "table" then return lib end
    end
    if type(_G.LibQuestieDB) == "table" then return _G.LibQuestieDB end
    return nil
end

local function AcquireTooltipQuestieLegacyDB()
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, mod = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
        if ok and type(mod) == "table" then return mod end
    end
    return nil
end

local function ReadTooltipDBField(tbl, id, fieldName, methodName)
    if type(tbl) ~= "table" or type(id) ~= "number" or id <= 0 then return nil end
    if methodName and type(tbl[methodName]) == "function" then
        local ok, val = pcall(tbl[methodName], id)
        if ok and val ~= nil then return val end
    end
    if type(tbl.Get) == "function" then
        local ok, val = pcall(tbl.Get, id, fieldName)
        if ok and val ~= nil then return val end
    end
    return nil
end

local function ResolveTooltipNPCName(self, npcID)
    if type(npcID) ~= "number" or npcID <= 0 then return nil end
    self._npcNameCache = self._npcNameCache or {}
    local cached = self._npcNameCache[npcID]
    if cached ~= nil then return cached ~= false and cached or nil end
    local name = nil
    local lib = AcquireTooltipQuestieDBLib()
    local npcTbl = (lib and (lib.Npc or lib.NPC)) or _G.NpcDB
    if npcTbl then
        name = ReadTooltipDBField(npcTbl, npcID, "name", "GetName")
    end
    if (not name or name == "") then
        local qdb = AcquireTooltipQuestieLegacyDB()
        if qdb and type(qdb.QueryNPCSingle) == "function" then
            local ok, v = pcall(qdb.QueryNPCSingle, npcID, "name")
            if ok and type(v) == "string" and v ~= "" then name = v end
        end
    end
    if (not name or name == "") and CR.Config and CR.Config.GetObservedEntity then
        local obs = CR.Config:GetObservedEntity(npcID, false)
        if obs and type(obs.name) == "string" and obs.name ~= "" then
            name = obs.name
        end
    end
    if type(name) == "string" and name ~= "" then
        self._npcNameCache[npcID] = name
        return name
    end
    self._npcNameCache[npcID] = false
    return nil
end

local function ResolveTooltipObjectName(self, objID)
    if type(objID) ~= "number" or objID <= 0 then return nil end
    self._objNameCache = self._objNameCache or {}
    local cached = self._objNameCache[objID]
    if cached ~= nil then return cached ~= false and cached or nil end
    local name = nil
    local lib = AcquireTooltipQuestieDBLib()
    local objTbl = (lib and lib.Object) or _G.ObjectDB
    if objTbl then
        name = ReadTooltipDBField(objTbl, objID, "name", "GetName")
    end
    if (not name or name == "") then
        local qdb = AcquireTooltipQuestieLegacyDB()
        if qdb and type(qdb.QueryObjectSingle) == "function" then
            local ok, v = pcall(qdb.QueryObjectSingle, objID, "name")
            if ok and type(v) == "string" and v ~= "" then name = v end
        end
    end
    if (not name or name == "") and CR.Config and CR.Config.GetObservedEntity then
        local obs = CR.Config:GetObservedEntity(objID, true)
        if obs and type(obs.name) == "string" and obs.name ~= "" then
            name = obs.name
        end
    end
    if type(name) == "string" and name ~= "" then
        self._objNameCache[objID] = name
        return name
    end
    self._objNameCache[objID] = false
    return nil
end

local function ResolveTooltipItemMeta(self, itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return nil end
    self._itemMetaCache = self._itemMetaCache or {}
    local cached = self._itemMetaCache[itemID]
    if cached ~= nil then return cached ~= false and cached or nil end
    local lib = AcquireTooltipQuestieDBLib()
    local idb = (lib and lib.Item) or _G.ItemDB
    local iName = ReadTooltipDBField(idb, itemID, "name", "GetName")
    local npcDrops = ReadTooltipDBField(idb, itemID, "npcDrops", "GetNpcDrops")
    local objDrops = ReadTooltipDBField(idb, itemID, "objectDrops", "GetObjectDrops")
    if (not iName or iName == "") and _G.C_Item and type(_G.C_Item.GetItemNameByID) == "function" then
        local ok, n = pcall(_G.C_Item.GetItemNameByID, itemID)
        if ok and type(n) == "string" and n ~= "" then iName = n end
    end
    if (not iName or iName == "") and type(_G.GetItemInfo) == "function" then
        local ok, n = pcall(_G.GetItemInfo, itemID)
        if ok and type(n) == "string" and n ~= "" then iName = n end
    end
    if (not npcDrops or not objDrops) then
        local qdb = AcquireTooltipQuestieLegacyDB()
        if qdb and type(qdb.QueryItemSingle) == "function" then
            if not iName or iName == "" then
                local ok, v = pcall(qdb.QueryItemSingle, itemID, "name")
                if ok and type(v) == "string" and v ~= "" then iName = v end
            end
            if not npcDrops then
                local ok, v = pcall(qdb.QueryItemSingle, itemID, "npcDrops")
                if ok and type(v) == "table" then npcDrops = v end
            end
            if not objDrops then
                local ok, v = pcall(qdb.QueryItemSingle, itemID, "objectDrops")
                if ok and type(v) == "table" then objDrops = v end
            end
        end
    end
    if iName or npcDrops or objDrops then
        local meta = { name = iName, npcDrops = npcDrops, objectDrops = objDrops }
        self._itemMetaCache[itemID] = meta
        return meta
    end
    self._itemMetaCache[itemID] = false
    return nil
end

local function LookupTooltipQuestRecord(qID, plan)
    if type(qID) ~= "number" or qID <= 0 then return nil end
    local rec = plan and plan.graph and plan.graph.quests and plan.graph.quests[qID]
    if rec then return rec end
    local pg = CR.Providers and CR.Providers.PrebuiltGraph
    if pg and type(pg.GetDataset) == "function" then
        local flavor = (CR.lastSnapshot and CR.lastSnapshot.flavor)
            or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor.GetProfile and CR.Compat.Flavor:GetProfile())
            or "forever"
        local ds = pg:GetDataset(flavor)
        return ds and ds.quests and ds.quests[qID] or nil
    end
    return nil
end

local function GetNormalizedObjectives(rec)
    if type(rec) ~= "table" then return nil end
    if type(rec.objectives) == "table" and #rec.objectives > 0 then
        return rec.objectives
    end
    if type(rec.ob) == "table" and #rec.ob > 0 then
        local out = {}
        for idx, raw in ipairs(rec.ob) do
            local locs = {}
            if type(raw.l) == "table" then
                for _, l in ipairs(raw.l) do
                    locs[#locs + 1] = { uiMapID = l.m, x = l.x, y = l.y, npcID = l.id }
                end
            end
            out[idx] = { kind = raw.k, itemID = raw.i, locations = locs }
        end
        return out
    end
    return nil
end

function MapLines:ResolveItemDropNames(itemID, fallbackLocations)
    local names = {}
    local seen = {}
    local function pushName(nm)
        if type(nm) == "string" and nm ~= "" and not seen[nm] then
            seen[nm] = true
            names[#names + 1] = nm
        end
    end
    if type(fallbackLocations) == "table" then
        for _, loc in ipairs(fallbackLocations) do
            local id = loc and (loc.npcID or loc.id)
            if type(id) == "number" and id > 0 then
                pushName(ResolveTooltipNPCName(self, id))
            end
        end
    end
    if type(itemID) == "number" and itemID > 0 then
        local meta = ResolveTooltipItemMeta(self, itemID)
        if meta and type(meta.npcDrops) == "table" then
            for _, npcID in ipairs(meta.npcDrops) do
                if type(npcID) == "number" and npcID > 0 then
                    pushName(ResolveTooltipNPCName(self, npcID))
                end
            end
        end
        local obsItem = (CR.Config and CR.Config.GetObservedItemDrops) and CR.Config:GetObservedItemDrops(itemID) or nil
        if obsItem and type(obsItem.npcs) == "table" then
            for sid, srec in pairs(obsItem.npcs) do
                local nm = (type(srec) == "table" and srec.name) or ResolveTooltipNPCName(self, tonumber(sid))
                pushName(nm)
            end
        end
        if #names == 0 and meta and type(meta.objectDrops) == "table" then
            for _, objID in ipairs(meta.objectDrops) do
                if type(objID) == "number" and objID > 0 then
                    pushName(ResolveTooltipObjectName(self, objID))
                end
            end
        end
        if #names == 0 and obsItem and type(obsItem.objs) == "table" then
            for sid, srec in pairs(obsItem.objs) do
                local nm = (type(srec) == "table" and srec.name) or ResolveTooltipObjectName(self, tonumber(sid))
                pushName(nm)
            end
        end
    end
    return names
end

local function FormatDropList(names, maxShow)
    if type(names) ~= "table" or #names == 0 then return nil end
    local cap = (type(maxShow) == "number" and maxShow > 0) and maxShow or 3
    local shown = {}
    local limit = math.min(#names, cap)
    for i = 1, limit do
        shown[i] = names[i]
    end
    local extra = #names - limit
    if extra > 0 then
        return "   Dropped by: " .. table.concat(shown, ", ") .. string.format(" (+%d more)", extra)
    end
    return "   Dropped by: " .. table.concat(shown, ", ")
end

function MapLines:ResolveMarkerDropLines(marker)
    if type(marker) ~= "table" or marker.kind ~= "objective" or type(marker.questID) ~= "number" then
        return nil
    end
    local rec = LookupTooltipQuestRecord(marker.questID, CR.currentPlan)
    local normObjs = GetNormalizedObjectives(rec)
    if not normObjs then return nil end
    local out = {}
    local seen = {}
    for _, ob in ipairs(normObjs) do
        if ob and (ob.kind == "loot" or type(ob.itemID) == "number") then
            local dropNames = self:ResolveItemDropNames(ob.itemID, ob.locations)
            local line = FormatDropList(dropNames, 3)
            if line and not seen[line] then
                seen[line] = true
                out[#out + 1] = line
            end
        end
    end
    return (#out > 0) and out or nil
end

function MapLines:BuildAreaTooltipLines(matchedAreas, surfaceTag)
    local quests = {}
    local seen = {}
    local hasPrimary = false
    local sigParts = { tostring(surfaceTag or "map") }
    local qAPI = CR.Compat and CR.Compat.QuestAPI
    local snap = CR.lastSnapshot
    local plan = CR.currentPlan

    local function pushQuest(qID, qName, qLevel, isPrereq, prereqName, fallbackObjText, prereqItemID)
        if not qID and (not qName or qName == "") then return end
        local key = qID and tostring(qID) or tostring(qName)
        if seen[key] then return end
        seen[key] = true

        local qState = qID and snap and snap.activeQuests and snap.activeQuests[qID]
        local rec = LookupTooltipQuestRecord(qID, plan)
        local normObjs = GetNormalizedObjectives(rec)
        local lootObjs = {}
        if normObjs then
            for idx, ob in ipairs(normObjs) do
                if ob and (ob.kind == "loot" or type(ob.itemID) == "number") then
                    local meta = ob.itemID and ResolveTooltipItemMeta(self, ob.itemID) or nil
                    local dropNames = self:ResolveItemDropNames(ob.itemID, ob.locations)
                    if #dropNames > 0 then
                        lootObjs[#lootObjs + 1] = {
                            recIdx = idx,
                            itemID = ob.itemID,
                            itemNameLower = (meta and type(meta.name) == "string" and meta.name ~= "") and meta.name:lower() or nil,
                            dropLine = FormatDropList(dropNames, 3),
                        }
                    end
                end
            end
        end

        local obsQD = (qID and CR.Config and CR.Config.GetObservedQuestData) and CR.Config:GetObservedQuestData(qID) or nil
        if obsQD and type(obsQD.objectives) == "table" then
            for oKey, oa in pairs(obsQD.objectives) do
                if type(oa) == "table" then
                    local oItemID = oa.itemID or (type(oKey) == "number" and oKey > 100 and oKey or nil)
                    local obsNames = {}
                    local seenON = {}
                    local function pushON(nm)
                        if type(nm) == "string" and nm ~= "" and not seenON[nm] then
                            seenON[nm] = true
                            obsNames[#obsNames + 1] = nm
                        end
                    end
                    if type(oa.npcIDs) == "table" then
                        for nid in pairs(oa.npcIDs) do
                            pushON(ResolveTooltipNPCName(self, tonumber(nid)))
                        end
                    elseif oa.npcID then
                        pushON(ResolveTooltipNPCName(self, oa.npcID) or oa.name)
                    end
                    if oItemID then
                        for _, nm in ipairs(self:ResolveItemDropNames(oItemID, nil)) do
                            pushON(nm)
                        end
                    end
                    if #obsNames > 0 then
                        local oMeta = oItemID and ResolveTooltipItemMeta(self, oItemID) or nil
                        local oName = (oMeta and oMeta.name) or (oItemID and CR.Config.GetObservedItemDrops and (CR.Config:GetObservedItemDrops(oItemID) or {}).name) or nil
                        local already = false
                        for _, lo in ipairs(lootObjs) do
                            if (oItemID and lo.itemID == oItemID) or (type(oKey) == "number" and lo.recIdx == oKey) then
                                already = true
                                break
                            end
                        end
                        if not already then
                            lootObjs[#lootObjs + 1] = {
                                recIdx = (type(oKey) == "number" and oKey <= 20) and oKey or nil,
                                itemID = oItemID,
                                itemNameLower = (type(oName) == "string" and oName ~= "") and oName:lower() or nil,
                                dropLine = FormatDropList(obsNames, 3),
                            }
                        end
                    end
                end
            end
        end

        local name = qName
            or (rec and (rec.name or rec.n))
            or (qState and qState.title)
            or (qID and qAPI and qAPI.GetQuestName and qAPI:GetQuestName(qID))
            or (qID and ("Quest #" .. tostring(qID)))
            or "Objective Area"
        local level = qLevel or (qState and qState.level) or (rec and (rec.questLevel or rec.ql))
        local header = (type(level) == "number" and level > 0) and string.format("[%d] %s", level, name) or name

        local objs = {}
        local liveObjs = nil
        if qID and qAPI and type(qAPI.GetQuestObjectives) == "function" then
            local okO, resO = pcall(qAPI.GetQuestObjectives, qAPI, qID)
            if okO and type(resO) == "table" and #resO > 0 then
                liveObjs = resO
            end
        end
        if not liveObjs and qState and type(qState.objectives) == "table" and #qState.objectives > 0 then
            liveObjs = qState.objectives
        end
        if liveObjs then
            for idx, ob in ipairs(liveObjs) do
                local txt = ob and (ob.text or ob.description)
                if txt and txt ~= "" then
                    local fin = (ob.finished == true)
                    objs[#objs + 1] = { text = " - " .. txt, finished = fin }
                    if not fin and #lootObjs > 0 then
                        local txtLower = tostring(txt):lower()
                        local matchedLoot = nil
                        for _, lo in ipairs(lootObjs) do
                            if lo.itemNameLower and txtLower:find(lo.itemNameLower, 1, true) then
                                matchedLoot = lo
                                break
                            end
                        end
                        if not matchedLoot and (ob.type == "item" or ob.type == nil) then
                            for _, lo in ipairs(lootObjs) do
                                if lo.recIdx == idx then
                                    matchedLoot = lo
                                    break
                                end
                            end
                        end
                        if not matchedLoot and #lootObjs == 1 and ob.type == "item" then
                            matchedLoot = lootObjs[1]
                        end
                        if matchedLoot and matchedLoot.dropLine then
                            objs[#objs + 1] = { text = matchedLoot.dropLine, finished = false, isDropHint = true }
                        end
                    end
                end
            end
        elseif fallbackObjText and fallbackObjText ~= "" then
            objs[#objs + 1] = { text = " - " .. fallbackObjText, finished = false }
            if #lootObjs > 0 then
                local fbLower = tostring(fallbackObjText):lower()
                local matchedLoot = nil
                for _, lo in ipairs(lootObjs) do
                    if lo.itemNameLower and fbLower:find(lo.itemNameLower, 1, true) then
                        matchedLoot = lo
                        break
                    end
                end
                if not matchedLoot and #lootObjs == 1 then matchedLoot = lootObjs[1] end
                if matchedLoot and matchedLoot.dropLine then
                    objs[#objs + 1] = { text = matchedLoot.dropLine, finished = false, isDropHint = true }
                end
            end
        end

        local requiresText = (isPrereq and prereqName and prereqName ~= "") and ("Requires: " .. tostring(prereqName)) or nil
        local requiresDropText = nil
        if isPrereq and type(prereqItemID) == "number" and prereqItemID > 0 then
            requiresDropText = FormatDropList(self:ResolveItemDropNames(prereqItemID, nil), 3)
        end

        sigParts[#sigParts + 1] = key .. ":" .. tostring(header) .. ":" .. tostring(isPrereq and prereqName or "") .. ":" .. tostring(requiresDropText or "")
        for _, ol in ipairs(objs) do
            sigParts[#sigParts + 1] = ol.text .. (ol.finished and "|1" or (ol.isDropHint and "|D" or "|0"))
        end

        quests[#quests + 1] = {
            questID = qID,
            header = header,
            requiresText = requiresText,
            requiresDropText = requiresDropText,
            objectives = objs,
        }
    end

    for _, area in ipairs(matchedAreas or {}) do
        if area.isPrimary then hasPrimary = true end
        pushQuest(area.questID, area.questName, area.questLevel, area.isPrereqItemArea, area.prereqItemName, area.objectiveText, area.prereqItemID)
        if area.isPrimary and CR.UI and CR.UI.TrackerDock and CR.UI.TrackerDock.CollectOverlappingAreaQuests then
            local okOv, ovList = pcall(CR.UI.TrackerDock.CollectOverlappingAreaQuests, CR.UI.TrackerDock, plan, snap, CR.lastAreaRes)
            if okOv and type(ovList) == "table" then
                for _, ov in ipairs(ovList) do
                    if ov and ov.questID then
                        pushQuest(ov.questID, ov.name or ov.questName, ov.level, false, nil, ov.objectiveText, nil)
                    end
                end
            end
        end
    end

    local footer = hasPrimary
        and "ChronoRoute \226\128\162 Primary Objective Area"
        or "ChronoRoute \226\128\162 Secondary Objective Area"
    sigParts[#sigParts + 1] = hasPrimary and "P" or "S"

    return {
        quests = quests,
        footer = footer,
        sig = table.concat(sigParts, "\n"),
    }
end

function MapLines:UpdateAreaTooltip()
    local showLines = not (CR.Config and CR.Config.Get and CR.Config:Get("showMapLines") == false)
    local areas = self.objectiveAreas
    local tt = _G.GameTooltip
    if self.isTravelPhase or not showLines or type(areas) ~= "table" or #areas == 0
        or not tt or type(_G.GetCursorPosition) ~= "function"
    then
        self:HideAreaTooltip()
        return
    end

    local owner = self:EnsureAreaTooltipOwner()
    local ttShown = tt.IsShown and tt:IsShown() == true
    local ttOwner = tt.GetOwner and tt:GetOwner() or nil
    if ttShown and ttOwner ~= nil and ttOwner ~= owner then
        self._areaTooltipActive = false
        self._areaTooltipKey = nil
        return
    end

    local okCur, rawCX, rawCY = pcall(_G.GetCursorPosition)
    if not okCur or not IsSafeNumber(rawCX) or not IsSafeNumber(rawCY) then
        self:HideAreaTooltip()
        return
    end
    local curRev = self._revision or 0
    if not self._areaTooltipActive
        and self._idleTipCX and math.abs(rawCX - self._idleTipCX) < 1.5 and math.abs(rawCY - self._idleTipCY) < 1.5
        and self._idleTipRev == curRev and self._idleTipPx == self._lkPx and self._idleTipPy == self._lkPy
    then
        return
    end

    local matched = nil
    local surfaceTag = nil

    local function probeRectSurface(mapFrame, tag)
        if not mapFrame or not mapFrame.IsShown or mapFrame:IsShown() ~= true then return false end
        local canvas = (mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)
        local mapID = mapFrame.GetMapID and mapFrame:GetMapID()
        if not canvas or not IsSafeNumber(mapID) then return false end
        if not self:IsCursorOverSurface(mapFrame, canvas) then return false end
        local w = canvas.GetWidth and canvas:GetWidth() or 0
        local h = canvas.GetHeight and canvas:GetHeight() or 0
        local left = canvas.GetLeft and canvas:GetLeft()
        local top = canvas.GetTop and canvas:GetTop()
        if not IsSafeNumber(w) or not IsSafeNumber(h) or w <= 10 or h <= 10
            or not IsSafeNumber(left) or not IsSafeNumber(top)
        then
            return false
        end
        local eff = (canvas.GetEffectiveScale and canvas:GetEffectiveScale()) or 1
        if not IsSafeNumber(eff) or eff <= 0 then eff = 1 end
        local cx, cy = rawCX / eff, rawCY / eff
        local mx = (cx - left) / w
        local my = (top - cy) / h
        if mx < 0 or mx > 1 or my < 0 or my > 1 then return false end
        local px, py = mx * w, my * h
        for _, area in ipairs(areas) do
            if type(area.outline) == "table" and #area.outline >= 3 then
                local outlineSrc = area._worldOutline or area.outline
                local n = #area.outline
                for i = 1, n do
                    _projX[i], _projY[i] = ProjectToWorldMapNormalized(outlineSrc[i] or area.outline[i], mapID)
                end
                if PointInOrNearPolygonPx(px, py, _projX, _projY, n, w, h, 6.0) then
                    if not matched then matched = {} end
                    matched[#matched + 1] = area
                end
            end
        end
        if matched and #matched > 0 then
            surfaceTag = tag
            return true
        end
        return false
    end

    if not probeRectSurface(_G.WorldMapFrame, "wm") then
        if not probeRectSurface(_G.BattlefieldMapFrame, "bfm") then
            local mm = _G.Minimap
            if mm and mm.IsShown and mm:IsShown() == true and self:IsCursorOverSurface(mm) then
                local rawW = mm.GetWidth and mm:GetWidth()
                local rawH = mm.GetHeight and mm:GetHeight()
                local mmW = (IsSafeNumber(rawW) and rawW or 140) * 0.5
                local mmH = (IsSafeNumber(rawH) and rawH or 140) * 0.5
                local eff = (mm.GetEffectiveScale and mm:GetEffectiveScale()) or 1
                if not IsSafeNumber(eff) or eff <= 0 then eff = 1 end
                local cx, cy = rawCX / eff, rawCY / eff
                local centerX, centerY
                if mm.GetCenter then centerX, centerY = mm:GetCenter() end
                if (not IsSafeNumber(centerX) or not IsSafeNumber(centerY)) and mm.GetLeft and mm.GetTop then
                    local ml, mt = mm:GetLeft(), mm:GetTop()
                    if IsSafeNumber(ml) and IsSafeNumber(mt) then
                        centerX = ml + mmW
                        centerY = mt - mmH
                    end
                end
                if IsSafeNumber(centerX) and IsSafeNumber(centerY) and mmW > 10 and mmH > 10 then
                    local px, py = cx - centerX, cy - centerY
                    local mx, my = px / mmW, py / mmH
                    if (mx * mx + my * my) <= 0.8836 then
                        local pos = self._lastRenderPlayerPos or (CR.lastSnapshot and CR.lastSnapshot.position)
                        local net = CR.Navigation and CR.Navigation.TravelNetwork
                        local wp = pos and (net and net:ToWorldPos(pos) or pos) or nil
                        if wp and IsSafeNumber(wp.x) and IsSafeNumber(wp.y) then
                            local radius
                            if _G.C_Minimap and type(_G.C_Minimap.GetViewRadius) == "function" then
                                local okR, vr = pcall(_G.C_Minimap.GetViewRadius)
                                if okR and IsSafeNumber(vr) and vr > 0 then radius = vr end
                            end
                            if not radius then
                                local zoom = (mm.GetZoom and mm:GetZoom()) or 0
                                if not IsSafeNumber(zoom) then zoom = 0 end
                                local isIndoor = _G.IsIndoors and _G.IsIndoors()
                                radius = ((isIndoor and MINIMAP_SIZES.indoor[zoom]) or MINIMAP_SIZES.outdoor[zoom] or 300) * 0.5
                            end
                            local rotate = _G.GetCVar and _G.GetCVar("rotateMinimap") == "1"
                            local facing = 0
                            if rotate and _G.GetPlayerFacing then
                                local okF, rf = pcall(_G.GetPlayerFacing)
                                if okF and IsSafeNumber(rf) then facing = rf end
                            end
                            local sinF, cosF = math.sin(facing), math.cos(facing)
                            for _, area in ipairs(areas) do
                                if type(area.outline) == "table" and #area.outline >= 3 then
                                    local cDist = (area.center and net and net.PlanarDistance) and net:PlanarDistance(pos, area.center) or 0
                                    if cDist <= (radius + (area.radiusYards or 95) + 40) then
                                        local outlineSrc = area._worldOutline or area.outline
                                        local n = #area.outline
                                        for i = 1, n do
                                            _projX[i], _projY[i] = ProjectMinimapNormalized(outlineSrc[i] or area.outline[i], wp, net, radius, rotate, sinF, cosF)
                                        end
                                        if PointInOrNearPolygonPx(px, py, _projX, _projY, n, mmW, mmH, 6.0) then
                                            if not matched then matched = {} end
                                            matched[#matched + 1] = area
                                        end
                                    end
                                end
                            end
                            if matched and #matched > 0 then
                                surfaceTag = "mm"
                            end
                        end
                    end
                end
            end
        end
    end

    if not matched or #matched == 0 then
        self._idleTipCX, self._idleTipCY = rawCX, rawCY
        self._idleTipRev, self._idleTipPx, self._idleTipPy = curRev, self._lkPx, self._lkPy
        self:HideAreaTooltip()
        return
    end
    self._idleTipCX = nil

    local data = self:BuildAreaTooltipLines(matched, surfaceTag)
    if not data.quests or #data.quests == 0 then
        self:HideAreaTooltip()
        return
    end

    local now = (_G.GetTime and _G.GetTime()) or 0
    if not self._areaTooltipActive or self._areaTooltipKey ~= data.sig or (now - (self._areaTooltipShownAt or 0)) >= 0.5 then
        if tt.SetOwner then tt:SetOwner(owner, "ANCHOR_CURSOR") end
        if tt.ClearLines then tt:ClearLines() end
        for qi, q in ipairs(data.quests) do
            if qi > 1 and tt.AddLine then
                tt:AddLine(" ")
            end
            if tt.AddLine then
                tt:AddLine(q.header, 1.00, 0.84, 0.20)
                if q.requiresText then
                    tt:AddLine(q.requiresText, 1.00, 0.92, 0.72, true)
                end
                if q.requiresDropText then
                    tt:AddLine(q.requiresDropText, 0.72, 0.88, 1.0, true)
                end
                for _, ob in ipairs(q.objectives) do
                    if ob.finished then
                        tt:AddLine(ob.text, 0.45, 0.95, 0.45, true)
                    elseif ob.isDropHint then
                        tt:AddLine(ob.text, 0.72, 0.88, 1.0, true)
                    else
                        tt:AddLine(ob.text, 0.95, 0.95, 0.95, true)
                    end
                end
            end
        end
        if tt.AddLine then
            tt:AddLine(data.footer, 0.85, 0.72, 0.35)
        end
        if tt.Show then tt:Show() end
        self._areaTooltipActive = true
        self._areaTooltipKey = data.sig
        self._areaTooltipShownAt = now
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    MapLines._accum = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        MapLines._accum = (MapLines._accum or 0) + (elapsed or 0)
        local interval = MapLines.GetEffectiveUpdateInterval and MapLines:GetEffectiveUpdateInterval() or MapLines.UPDATE_INTERVAL
        if MapLines._accum < interval then return end
        MapLines._accum = 0
        MapLines:RefreshNow()
        MapLines:UpdateAreaTooltip()
    end)
    MapLines:EnsureMapHooks()
    MapLines.frame = f
end
