-- Real-time curved route polylines and APR-style green circle objective markers on WorldMapFrame, BattlefieldMapFrame, and Minimap.
local _, CR = ...
CR = CR or _G.ChronoRoute

local MapLines = {}
CR.Navigation.MapLines = MapLines

local function IsSafeNumber(v)
    if CR and CR.IsSafeNumber then
        return CR.IsSafeNumber(v)
    end
    if type(v) ~= "number" then return false end
    if _G.issecretvalue and _G.issecretvalue(v) then return false end
    return v == v
end

MapLines.LINE_COLOR = { 0.18, 0.92, 0.42, 0.9 }
MapLines.MARKER_COLOR = { 0.18, 0.92, 0.42, 1.0 }
MapLines.MARKER_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga"
MapLines.CAP_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\route-line-cap.tga"
MapLines.WORLD_THICKNESS = 2.6
MapLines.BATTLEFIELD_THICKNESS = 2.0
MapLines.MINIMAP_THICKNESS = 2.2
MapLines.WORLD_MARKER_SIZE = 18
MapLines.BATTLEFIELD_MARKER_SIZE = 14
MapLines.UPDATE_INTERVAL = 0.033 -- ~30 Hz for lag-free real-time guidance

MapLines.ROUTE_STYLES = {
    walk        = { color = { 0.18, 0.92, 0.42, 0.90 }, markerColor = { 0.18, 0.92, 0.42, 1.0 }, dashed = false, badge = "1" },
    discover_fp = { color = { 0.18, 0.92, 0.42, 0.90 }, markerColor = { 0.18, 0.92, 0.42, 1.0 }, dashed = false, badge = "1" },
    taxi        = { color = { 0.25, 0.80, 1.00, 0.92 }, markerColor = { 0.25, 0.80, 1.00, 1.0 }, dashed = true,  dashPx = 12, badge = "FP" },
    boat        = { color = { 0.10, 0.88, 0.92, 0.92 }, markerColor = { 0.10, 0.88, 0.92, 1.0 }, dashed = true,  dashPx = 12, badge = "B" },
    zeppelin    = { color = { 1.00, 0.68, 0.20, 0.92 }, markerColor = { 1.00, 0.68, 0.20, 1.0 }, dashed = true,  dashPx = 12, badge = "Z" },
    spell       = { color = { 0.78, 0.48, 1.00, 0.92 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "TP" },
    hearth      = { color = { 0.78, 0.48, 1.00, 0.92 }, markerColor = { 0.78, 0.48, 1.00, 1.0 }, dashed = true,  dashPx = 10, badge = "TP" },
}

function MapLines:GetRouteStyle(kind)
    return self.ROUTE_STYLES[kind] or self.ROUTE_STYLES.walk
end

local MINIMAP_SIZES = {
    indoor  = { [0] = 300, 240, 180, 120, 80, 50 },
    outdoor = { [0] = 466.67, 400, 333.33, 266.67, 200, 133.33 },
}

MapLines.worldPool = {}
MapLines.battlefieldPool = {}
MapLines.minimapPool = {}
MapLines.rawPoints = {}
MapLines.smoothPoints = {}
MapLines.suppressed = false
MapLines.isTravelPhase = false
MapLines.routeKind = "walk"
MapLines.targetMarker = nil
MapLines._worldHooked = false
MapLines._bfmHooked = false

local function CatmullRomPoint(p0, p1, p2, p3, t)
    local t2 = t * t
    local t3 = t2 * t
    return 0.5 * (
        (2 * p1)
        + (-p0 + p2) * t
        + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
        + (-p0 + 3 * p1 - 3 * p2 + p3) * t3
    )
end

--- Produces a smooth Catmull-Rom curve through polyline points.
function MapLines:SmoothPolyline(points, subdivisions)
    if type(points) ~= "table" or #points <= 2 then
        return points or {}
    end
    subdivisions = subdivisions or 4
    if subdivisions <= 1 then
        return points
    end
    local out = {}
    local n = #points
    for i = 1, n - 1 do
        local p0 = points[math.max(1, i - 1)]
        local p1 = points[i]
        local p2 = points[i + 1]
        local p3 = points[math.min(n, i + 2)]
        local steps = (i == n - 1) and subdivisions or (subdivisions - 1)
        for s = 0, steps do
            local t = s / subdivisions
            local pt = {
                x = CatmullRomPoint(p0.x, p1.x, p2.x, p3.x, t),
                y = CatmullRomPoint(p0.y, p1.y, p2.y, p3.y, t),
                uiMapID = t < 0.5 and p1.uiMapID or p2.uiMapID,
                instanceID = p1.instanceID or 1,
            }
            if p1.uiMapID and p2.uiMapID and p1.uiMapID == p2.uiMapID and p1.mapX and p2.mapX then
                pt.mapX = CatmullRomPoint(p0.mapX or p1.mapX, p1.mapX, p2.mapX, p3.mapX or p2.mapX, t)
                pt.mapY = CatmullRomPoint(p0.mapY or p1.mapY, p1.mapY, p2.mapY, p3.mapY or p2.mapY, t)
            end
            out[#out + 1] = pt
        end
    end
    return out
end

function MapLines:SetRoute(points, suppressed, isTravelPhase, routeKind)
    self.rawPoints = points or {}
    self.routeKind = routeKind or "walk"
    local n = #self.rawPoints
    local isDashed = self:GetRouteStyle(self.routeKind).dashed == true
    local sub = (isDashed or n >= 60) and 1 or (n >= 15 and 2 or 4)
    self.smoothPoints = self:SmoothPolyline(self.rawPoints, sub)
    self.suppressed = suppressed == true
    if isTravelPhase ~= nil then
        self.isTravelPhase = isTravelPhase == true
    end
    self._revision = (self._revision or 0) + 1
    self:RefreshNow()
end

function MapLines:SetTargetMarker(marker)
    self.targetMarker = marker
    self:RefreshNow()
end

function MapLines:HideMarkers()
    if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
    if self.battlefieldMarker and self.battlefieldMarker.Hide then self.battlefieldMarker:Hide() end
    if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
end

function MapLines:Clear()
    self.rawPoints = {}
    self.smoothPoints = {}
    self.suppressed = false
    self.isTravelPhase = false
    self.routeKind = "walk"
    self.targetMarker = nil
    self:HidePool(self.worldPool)
    self:HidePool(self.battlefieldPool)
    self:HidePool(self.minimapPool)
    self:HideMarkers()
end

function MapLines:HidePool(pool)
    for _, entry in ipairs(pool or {}) do
        if entry then
            if entry.line and entry.line.Hide then entry.line:Hide() end
            if entry.cap and entry.cap.Hide then entry.cap:Hide() end
            if entry.Hide then entry:Hide() end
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
        local canvasLevel = canvas.GetFrameLevel and canvas:GetFrameLevel()
        local level = (IsSafeNumber(canvasLevel) and canvasLevel or 1) + 20
        local pHighlight = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
        local pPoi = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_AREA_POI")
        local pActive = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_ACTIVE_QUEST")
        if pHighlight and pHighlight > level then level = pHighlight end
        if pPoi and pPoi > level then level = pPoi end
        if pActive and pActive > level then level = pActive end
        level = math.max(level, 2020)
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

local function ConfigureMarkerButton(btn, title, subtitle)
    btn.markerTitle = title
    btn.markerSubtitle = subtitle
end

local function EnsureMarkerFrame(existing, parent, size, level, badgeText, color)
    local mc = color or MapLines.MARKER_COLOR
    if not existing and parent and _G.CreateFrame then
        local btn = _G.CreateFrame("Button", nil, parent)
        btn:SetSize(size, size)
        if level and btn.SetFrameLevel then
            btn:SetFrameLevel(level)
        end
        btn:EnableMouse(true)
        local tex = btn:CreateTexture(nil, "OVERLAY")
        tex:SetTexture(MapLines.MARKER_TEXTURE)
        tex:SetAllPoints(btn)
        tex:SetVertexColor(mc[1], mc[2], mc[3], mc[4])
        btn.icon = tex
        if badgeText then
            local text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            text:SetPoint("CENTER", btn, "CENTER", 0, 0)
            text:SetTextColor(1, 1, 1, 1)
            text:SetText(badgeText)
            btn.text = text
        end
        btn:SetScript("OnEnter", function(selfBtn)
            if not _G.GameTooltip or not selfBtn.markerTitle or selfBtn.markerTitle == "" then return end
            _G.GameTooltip:SetOwner(selfBtn, "ANCHOR_BOTTOM")
            _G.GameTooltip:SetText(selfBtn.markerTitle, 0.2, 0.95, 0.45)
            if selfBtn.markerSubtitle and selfBtn.markerSubtitle ~= "" then
                _G.GameTooltip:AddLine(selfBtn.markerSubtitle, 1, 0.92, 0.72, true)
            end
            _G.GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function()
            if _G.GameTooltip then _G.GameTooltip:Hide() end
        end)
        btn:Hide()
        return btn
    end
    if existing then
        if existing.GetParent and existing:GetParent() ~= parent and existing.SetParent then
            existing:SetParent(parent)
        end
        if level and existing.SetFrameLevel then
            existing:SetFrameLevel(level)
        end
        existing:SetSize(size, size)
        if existing.icon and existing.icon.SetVertexColor then
            existing.icon:SetVertexColor(mc[1], mc[2], mc[3], mc[4])
        end
        if existing.text and badgeText ~= nil then
            existing.text:SetText(badgeText)
        end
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

local function AcquireWorldSegment(pool, parent, idx, thickness, color)
    local c = color or MapLines.LINE_COLOR
    local seg = pool[idx]
    if not seg and parent and parent.CreateLine then
        local line = parent:CreateLine(nil, "OVERLAY")
        ApplySegmentColor(line, c)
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
        if seg.line then
            ApplySegmentColor(seg.line, c)
            if seg.line.SetThickness then seg.line:SetThickness(thickness) end
        end
        if seg.cap then
            ApplySegmentColor(seg.cap, c)
            if seg.cap.SetSize then seg.cap:SetSize(thickness, thickness) end
        end
    end
    return seg
end

local function AcquireMinimapLine(pool, parent, idx, thickness, color)
    local c = color or MapLines.LINE_COLOR
    local line = pool[idx]
    if not line and parent and parent.CreateLine then
        line = parent:CreateLine(nil, "OVERLAY")
        pool[idx] = line
    end
    if line then
        ApplySegmentColor(line, c)
        if line.SetThickness then line:SetThickness(thickness) end
    end
    return line
end

local MapRects = {}

local function ProbeMapRectCorner(mapID, px, py)
    local ok, inst, vec = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _G.CreateVector2D(px, py))
    if not ok or not vec or not vec.GetXY then return nil end
    local okXY, wx, wy = pcall(vec.GetXY, vec)
    if not okXY or not IsSafeNumber(wx) or not IsSafeNumber(wy) then return nil end
    return wx, wy, (IsSafeNumber(inst) and inst or nil)
end

local function GetMapRect(mapID)
    if not IsSafeNumber(mapID) then return nil end
    if MapRects[mapID] ~= nil then
        return MapRects[mapID]
    end
    if not _G.C_Map or type(_G.C_Map.GetWorldPosFromMapPos) ~= "function" or not _G.CreateVector2D then
        return nil
    end

    local x0, y0, inst0 = ProbeMapRectCorner(mapID, 0, 0)
    if not x0 then return nil end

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

    return nil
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
        local ok, _, pos = pcall(_G.C_Map.GetMapPosFromWorldPos, wpt.instanceID, _G.CreateVector2D(wpt.x, wpt.y), mapID)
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

--- Liang-Barsky segment clipping against [0, 1] x [0, 1] map viewport.
function MapLines:ClipSegmentRect(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t0, t1 = 0, 1
    local checks = {
        { -dx, ax },
        { dx, 1 - ax },
        { -dy, ay },
        { dy, 1 - ay },
    }
    for i = 1, 4 do
        local p, q = checks[i][1], checks[i][2]
        if p == 0 then
            if q < 0 then return nil end
        else
            local r = q / p
            if p < 0 then
                if r > t1 then return nil end
                if r > t0 then t0 = r end
            else
                if r < t0 then return nil end
                if r < t1 then t1 = r end
            end
        end
    end
    if t0 > t1 then return nil end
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

--- Anchors vertex 1 at playerPos and trims segments already passed behind the player.
function MapLines:BuildLivePoints(pts, playerPos)
    if type(pts) ~= "table" or #pts < 2 then return pts or {} end
    if not playerPos then return pts end

    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    if not wp or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) then return pts end

    local wPts = {}
    for i, pt in ipairs(pts) do
        wPts[i] = net and net:ToWorldPos(pt) or pt
    end

    local bestSeg = 1
    local bestDistSq = math.huge
    for i = 1, #wPts - 1 do
        local a, b = wPts[i], wPts[i + 1]
        if a and b and IsSafeNumber(a.x) and IsSafeNumber(a.y) and IsSafeNumber(b.x) and IsSafeNumber(b.y)
            and (a.instanceID or 1) == (wp.instanceID or 1)
        then
            local dx = (b.x or 0) - (a.x or 0)
            local dy = (b.y or 0) - (a.y or 0)
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and ((((wp.x or 0) - (a.x or 0)) * dx + ((wp.y or 0) - (a.y or 0)) * dy) / len2) or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local px = (a.x or 0) + t * dx
            local py = (a.y or 0) + t * dy
            local ox = (wp.x or 0) - px
            local oy = (wp.y or 0) - py
            local d2 = ox * ox + oy * oy
            if d2 < bestDistSq then
                bestDistSq = d2
                bestSeg = i
            end
        end
    end

    local live = {
        {
            x = wp.x,
            y = wp.y,
            mapX = wp.mapX or playerPos.mapX,
            mapY = wp.mapY or playerPos.mapY,
            uiMapID = playerPos.uiMapID or wp.uiMapID,
            instanceID = wp.instanceID or 1,
        },
    }
    for i = bestSeg + 1, #wPts do
        live[#live + 1] = wPts[i]
    end
    return live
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

function MapLines:UpdateMapMarker(mapFrame, markerField, container, mapID, width, height, scale, baseSize)
    local m = self.targetMarker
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
    local mSize = (baseSize or self.WORLD_MARKER_SIZE) / math.max(0.5, scale or 1)
    local baseLevel = container.GetFrameLevel and container:GetFrameLevel()
    local level = (IsSafeNumber(baseLevel) and baseLevel or 2020) + 30
    local superStart = QueryPinLevelStart(mapFrame, "PIN_FRAME_LEVEL_SUPER_TRACKED_QUEST")
    if superStart and (superStart + 5) > level then
        level = superStart + 5
    end
    local style = self:GetRouteStyle((m and m.kind) or self.routeKind)
    marker = EnsureMarkerFrame(marker, container, mSize, level, m.badge or style.badge or "1", style.markerColor)
    self[markerField] = marker
    if marker then
        ConfigureMarkerButton(marker, m.title, m.subtitle)
        marker:ClearAllPoints()
        marker:SetPoint("CENTER", container, "TOPLEFT", mx * width, -my * height)
        marker:Show()
    end
end

function MapLines:UpdateWorldMarker(container, mapID, width, height, scale)
    self:UpdateMapMarker(_G.WorldMapFrame, "worldMarker", container, mapID, width, height, scale, self.WORLD_MARKER_SIZE)
end

function MapLines:UpdateMapSurface(mapFrame, lineField, pool, markerField, baseThickness, baseMarkerSize, pts, suppressed)
    local marker = self[markerField]
    if not mapFrame or not mapFrame.IsShown or not mapFrame:IsShown() then
        self:HidePool(pool)
        if marker and marker.Hide then marker:Hide() end
        return
    end
    local canvas = (mapFrame.GetCanvas and mapFrame:GetCanvas()) or (mapFrame.ScrollContainer and mapFrame.ScrollContainer.Child)
    local mapID = mapFrame.GetMapID and mapFrame:GetMapID()
    if not canvas or not IsSafeNumber(mapID) then
        self:HidePool(pool)
        if marker and marker.Hide then marker:Hide() end
        return
    end
    local w = canvas.GetWidth and canvas:GetWidth() or 0
    local h = canvas.GetHeight and canvas:GetHeight() or 0
    if not IsSafeNumber(w) or not IsSafeNumber(h) or w <= 10 or h <= 10 then
        self:HidePool(pool)
        if marker and marker.Hide then marker:Hide() end
        return
    end
    local scale = GetEffectiveCanvasScale(mapFrame, canvas)
    local container = self:EnsureMapLineFrame(mapFrame, lineField, canvas)
    self:UpdateMapMarker(mapFrame, markerField, container, mapID, w, h, scale, baseMarkerSize)

    if suppressed or not pts or #pts < 2 then
        self:HidePool(pool)
        return
    end

    local style = self:GetRouteStyle(self.routeKind)
    local color = style.color
    local thickness = baseThickness / math.max(0.25, scale)
    local used = 0
    local prevX, prevY = ProjectToWorldMapNormalized(pts[1], mapID)
    for i = 2, #pts do
        local nx, ny = ProjectToWorldMapNormalized(pts[i], mapID)
        if prevX and prevY and nx and ny then
            local cax, cay, cbx, cby = self:ClipSegmentRect(prevX, prevY, nx, ny)
            if cax then
                local axPx, ayPx = cax * w, -cay * h
                local bxPx, byPx = cbx * w, -cby * h
                if style.dashed then
                    local dxPx, dyPx = bxPx - axPx, byPx - ayPx
                    local segLen = math.sqrt(dxPx * dxPx + dyPx * dyPx)
                    local dashStep = (style.dashPx or 12) / math.max(0.25, scale)
                    local count = math.min(24, math.max(1, math.ceil(segLen / math.max(1, dashStep))))
                    for d = 0, count - 1 do
                        local t0 = d / count
                        local t1 = (d + 0.55) / count
                        used = used + 1
                        local seg = AcquireWorldSegment(pool, container, used, thickness, color)
                        if seg and seg.line then
                            seg.line:SetStartPoint("TOPLEFT", container, axPx + dxPx * t0, ayPx + dyPx * t0)
                            seg.line:SetEndPoint("TOPLEFT", container, axPx + dxPx * t1, ayPx + dyPx * t1)
                            seg.line:Show()
                            if seg.cap and seg.cap.Hide then seg.cap:Hide() end
                        end
                    end
                else
                    used = used + 1
                    local seg = AcquireWorldSegment(pool, container, used, thickness, color)
                    if seg and seg.line then
                        seg.line:SetStartPoint("TOPLEFT", container, axPx, ayPx)
                        seg.line:SetEndPoint("TOPLEFT", container, bxPx, byPx)
                        seg.line:Show()
                        if seg.cap then
                            seg.cap:ClearAllPoints()
                            seg.cap:SetPoint("CENTER", container, "TOPLEFT", bxPx, byPx)
                            seg.cap:Show()
                        end
                    end
                end
            end
        end
        prevX, prevY = nx, ny
    end
    for i = used + 1, #pool do
        local seg = pool[i]
        if seg then
            if seg.line and seg.line.Hide then seg.line:Hide() end
            if seg.cap and seg.cap.Hide then seg.cap:Hide() end
        end
    end
end

function MapLines:UpdateWorldMap(pts, suppressed)
    self:UpdateMapSurface(
        _G.WorldMapFrame, "worldLineFrame", self.worldPool, "worldMarker",
        self.WORLD_THICKNESS, self.WORLD_MARKER_SIZE, pts, suppressed
    )
end

function MapLines:UpdateBattlefieldMap(pts, suppressed)
    self:UpdateMapSurface(
        _G.BattlefieldMapFrame, "battlefieldLineFrame", self.battlefieldPool, "battlefieldMarker",
        self.BATTLEFIELD_THICKNESS, self.BATTLEFIELD_MARKER_SIZE, pts, suppressed
    )
end

local function ProjectMinimapNormalized(pt, wp, net, radius, rotate, sinF, cosF)
    local wpt = net and net:ToWorldPos(pt) or pt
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

function MapLines:UpdateMinimap(pts, playerPos, suppressed)
    local mm = _G.Minimap
    if not mm or not mm.IsShown or not mm:IsShown() or not playerPos then
        self:HidePool(self.minimapPool)
        if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
        return
    end
    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    if not wp or not IsSafeNumber(wp.x) or not IsSafeNumber(wp.y) then
        self:HidePool(self.minimapPool)
        if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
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

    -- Minimap objective marker (always visible when target exists, clamped at 0.94 rim)
    local style = self:GetRouteStyle(self.routeKind)
    local m = self.targetMarker
    if m and m.pos then
        local mStyle = m.kind and self:GetRouteStyle(m.kind) or style
        local mx, my = ProjectMinimapNormalized(m.pos, wp, net, radius, rotate, sinF, cosF)
        if mx and my then
            local r = math.sqrt(mx * mx + my * my)
            if r > 0.94 then
                mx = (mx / r) * 0.94
                my = (my / r) * 0.94
            end
            local mLevel = ((mm.GetFrameLevel and mm:GetFrameLevel()) or 5) + 15
            self.minimapMarker = EnsureMarkerFrame(self.minimapMarker, mm, 14, mLevel, nil, mStyle.markerColor)
            if self.minimapMarker then
                ConfigureMarkerButton(self.minimapMarker, m.title, m.subtitle)
                self.minimapMarker:ClearAllPoints()
                self.minimapMarker:SetPoint("CENTER", mm, "CENTER", mx * mmW, my * mmH)
                self.minimapMarker:Show()
            end
        elseif self.minimapMarker and self.minimapMarker.Hide then
            self.minimapMarker:Hide()
        end
    elseif self.minimapMarker and self.minimapMarker.Hide then
        self.minimapMarker:Hide()
    end

    if suppressed or not pts or #pts < 2 then
        self:HidePool(self.minimapPool)
        return
    end

    local color = style.color
    local used = 0
    local px, py = ProjectMinimapNormalized(pts[1], wp, net, radius, rotate, sinF, cosF)
    for i = 2, #pts do
        local nx, ny = ProjectMinimapNormalized(pts[i], wp, net, radius, rotate, sinF, cosF)
        if px and py and nx and ny then
            local cax, cay, cbx, cby = self:ClipSegmentCircle(px, py, nx, ny, 0.94)
            if cax then
                local axPx, ayPx = cax * mmW, cay * mmH
                local bxPx, byPx = cbx * mmW, cby * mmH
                if style.dashed then
                    local dxPx, dyPx = bxPx - axPx, byPx - ayPx
                    local segLen = math.sqrt(dxPx * dxPx + dyPx * dyPx)
                    local count = math.min(16, math.max(1, math.ceil(segLen / 10)))
                    for d = 0, count - 1 do
                        local t0 = d / count
                        local t1 = (d + 0.55) / count
                        used = used + 1
                        local line = AcquireMinimapLine(self.minimapPool, mm, used, self.MINIMAP_THICKNESS, color)
                        if line then
                            line:SetStartPoint("CENTER", mm, axPx + dxPx * t0, ayPx + dyPx * t0)
                            line:SetEndPoint("CENTER", mm, axPx + dxPx * t1, ayPx + dyPx * t1)
                            line:Show()
                        end
                    end
                else
                    used = used + 1
                    local line = AcquireMinimapLine(self.minimapPool, mm, used, self.MINIMAP_THICKNESS, color)
                    if line then
                        line:SetStartPoint("CENTER", mm, axPx, ayPx)
                        line:SetEndPoint("CENTER", mm, bxPx, byPx)
                        line:Show()
                    end
                end
            end
        end
        px, py = nx, ny
    end
    for i = used + 1, #self.minimapPool do
        self.minimapPool[i]:Hide()
    end
end

local function HookSingleMapFrame(mapFrame)
    if not mapFrame or not _G.hooksecurefunc then return false end
    if type(mapFrame.OnCanvasScaleChanged) == "function" then
        _G.hooksecurefunc(mapFrame, "OnCanvasScaleChanged", function()
            MapLines:RefreshNow()
        end)
    end
    if type(mapFrame.SetMapID) == "function" then
        _G.hooksecurefunc(mapFrame, "SetMapID", function()
            MapLines:RefreshNow()
        end)
    end
    if type(mapFrame.HookScript) == "function" then
        pcall(mapFrame.HookScript, mapFrame, "OnShow", function()
            MapLines:RefreshNow()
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

function MapLines:RefreshNow()
    self:EnsureMapHooks()
    if CR.Config and CR.Config.Get and CR.Config:Get("showMapLines") == false then
        self:HidePool(self.worldPool)
        self:HidePool(self.battlefieldPool)
        self:HidePool(self.minimapPool)
        self:HideMarkers()
        return
    end
    local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
    local suppressed = self.suppressed
    if not self.isTravelPhase then
        local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
        if first and pos and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate then
            local areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, pos, CR.currentPlan.graph)
            if areaRes and areaRes.suppress ~= nil then
                suppressed = areaRes.suppress == true
            end
        end
    end
    local pts = self.smoothPoints
    local livePts = (pts and #pts >= 2) and self:BuildLivePoints(pts, pos) or {}
    self:UpdateWorldMap(livePts, suppressed)
    self:UpdateBattlefieldMap(livePts, suppressed)
    self:UpdateMinimap(livePts, pos, suppressed)
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    local accum = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        accum = accum + (elapsed or 0)
        if accum < MapLines.UPDATE_INTERVAL then return end
        accum = 0
        MapLines:RefreshNow()
    end)
    MapLines:EnsureMapHooks()
    MapLines.frame = f
end
