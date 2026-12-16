-- Real-time curved route polylines and APR-style green circle objective markers on WorldMapFrame and Minimap.
local _, CR = ...
CR = CR or _G.ChronoRoute

local MapLines = {}
CR.Navigation.MapLines = MapLines

MapLines.LINE_COLOR = { 0.18, 0.92, 0.42, 0.9 }
MapLines.MARKER_COLOR = { 0.18, 0.92, 0.42, 1.0 }
MapLines.MARKER_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga"
MapLines.CAP_TEXTURE = "Interface\\AddOns\\ChronoRoute\\Assets\\route-line-cap.tga"
MapLines.WORLD_THICKNESS = 2.6
MapLines.MINIMAP_THICKNESS = 2.2
MapLines.UPDATE_INTERVAL = 0.033 -- ~30 Hz for lag-free real-time guidance

local MINIMAP_SIZES = {
    indoor  = { [0] = 300, 240, 180, 120, 80, 50 },
    outdoor = { [0] = 466.67, 400, 333.33, 266.67, 200, 133.33 },
}

MapLines.worldPool = {}
MapLines.minimapPool = {}
MapLines.rawPoints = {}
MapLines.smoothPoints = {}
MapLines.suppressed = false
MapLines.isTravelPhase = false
MapLines.targetMarker = nil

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

function MapLines:SetRoute(points, suppressed, isTravelPhase)
    self.rawPoints = points or {}
    local n = #self.rawPoints
    local sub = n >= 60 and 1 or (n >= 15 and 2 or 4)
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
    if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
end

function MapLines:Clear()
    self.rawPoints = {}
    self.smoothPoints = {}
    self.suppressed = false
    self.isTravelPhase = false
    self.targetMarker = nil
    self:HidePool(self.worldPool)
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

function MapLines:EnsureWorldLineFrame(canvas)
    if not canvas then return nil end
    if not self.worldLineFrame and _G.CreateFrame then
        local frame = _G.CreateFrame("Frame", nil, canvas)
        frame:SetAllPoints(canvas)
        self.worldLineFrame = frame
    elseif self.worldLineFrame then
        if self.worldLineFrame.GetParent and self.worldLineFrame:GetParent() ~= canvas then
            self.worldLineFrame:SetParent(canvas)
            self.worldLineFrame:SetAllPoints(canvas)
        end
    end
    if self.worldLineFrame and self.worldLineFrame.SetFrameLevel then
        local level = (canvas.GetFrameLevel and canvas:GetFrameLevel() or 1) + 20
        local wm = _G.WorldMapFrame
        if wm and wm.GetPinFrameLevelsManager then
            local mgr = wm:GetPinFrameLevelsManager()
            if mgr and mgr.GetFrameLevelStart then
                local pinStart = mgr:GetFrameLevelStart("PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
                if type(pinStart) == "number" and pinStart > level then
                    level = pinStart
                end
            end
        end
        if self.worldLineFrame:GetFrameLevel() ~= level then
            self.worldLineFrame:SetFrameLevel(level)
        end
    end
    return self.worldLineFrame or canvas
end

local function ConfigureMarkerButton(btn, title, subtitle)
    btn.markerTitle = title
    btn.markerSubtitle = subtitle
end

local function EnsureMarkerFrame(existing, parent, size, level, badgeText)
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
        tex:SetVertexColor(MapLines.MARKER_COLOR[1], MapLines.MARKER_COLOR[2], MapLines.MARKER_COLOR[3], MapLines.MARKER_COLOR[4])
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
        if existing.text and badgeText ~= nil then
            existing.text:SetText(badgeText)
        end
    end
    return existing
end

local function AcquireWorldSegment(pool, parent, idx, thickness)
    local seg = pool[idx]
    if not seg and parent and parent.CreateLine then
        local line = parent:CreateLine(nil, "OVERLAY")
        line:SetColorTexture(MapLines.LINE_COLOR[1], MapLines.LINE_COLOR[2], MapLines.LINE_COLOR[3], MapLines.LINE_COLOR[4])
        local cap = parent.CreateTexture and parent:CreateTexture(nil, "OVERLAY") or nil
        if cap then
            cap:SetTexture(MapLines.CAP_TEXTURE)
            cap:SetVertexColor(MapLines.LINE_COLOR[1], MapLines.LINE_COLOR[2], MapLines.LINE_COLOR[3], MapLines.LINE_COLOR[4])
            if cap.SetSnapToPixelGrid then cap:SetSnapToPixelGrid(false) end
            if cap.SetTexelSnappingBias then cap:SetTexelSnappingBias(0) end
        end
        seg = { line = line, cap = cap }
        pool[idx] = seg
    end
    if seg then
        if seg.line and seg.line.SetThickness then
            seg.line:SetThickness(thickness)
        end
        if seg.cap and seg.cap.SetSize then
            seg.cap:SetSize(thickness, thickness)
        end
    end
    return seg
end

local function AcquireMinimapLine(pool, parent, idx, thickness)
    local line = pool[idx]
    if not line and parent and parent.CreateLine then
        line = parent:CreateLine(nil, "OVERLAY")
        line:SetColorTexture(MapLines.LINE_COLOR[1], MapLines.LINE_COLOR[2], MapLines.LINE_COLOR[3], MapLines.LINE_COLOR[4])
        pool[idx] = line
    end
    if line and line.SetThickness then
        line:SetThickness(thickness)
    end
    return line
end

local MapRects = {}

local function GetMapRect(mapID)
    if MapRects[mapID] ~= nil then
        return MapRects[mapID] or nil
    end
    if not _G.C_Map or type(_G.C_Map.GetWorldPosFromMapPos) ~= "function" or not _G.CreateVector2D then
        MapRects[mapID] = false
        return nil
    end
    local ok0, inst0, v0 = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _G.CreateVector2D(0, 0))
    local ok1, _, v1 = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _G.CreateVector2D(1, 1))
    if ok0 and ok1 and v0 and v1 and v0.GetXY and v1.GetXY then
        local x0, y0 = v0:GetXY()
        local x1, y1 = v1:GetXY()
        if type(x0) == "number" and type(x1) == "number" and (x1 - x0) ~= 0 and (y1 - y0) ~= 0 then
            local rect = {
                instanceID = type(inst0) == "number" and inst0 or nil,
                x0 = x0,
                y0 = y0,
                dx = x1 - x0,
                dy = y1 - y0,
            }
            MapRects[mapID] = rect
            return rect
        end
    end
    MapRects[mapID] = false
    return nil
end

local function ProjectToWorldMapNormalized(pt, mapID)
    if not pt or not mapID then return nil, nil end
    local net = CR.Navigation.TravelNetwork
    local wpt = net and net:ToWorldPos(pt) or pt
    local rect = GetMapRect(mapID)
    if rect and wpt and type(wpt.x) == "number" and type(wpt.y) == "number" then
        if rect.instanceID ~= nil and wpt.instanceID ~= nil and rect.instanceID ~= wpt.instanceID then
            return nil, nil
        end
        -- UnitPosition/GetWorldPos axes: x = North-South (mapY), y = West-East (mapX)
        local mx = (wpt.y - rect.y0) / rect.dy
        local my = (wpt.x - rect.x0) / rect.dx
        return mx, my
    end
    if pt.uiMapID == mapID and pt.mapX and pt.mapY then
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
    if not wp then return pts end

    local wPts = {}
    for i, pt in ipairs(pts) do
        wPts[i] = net and net:ToWorldPos(pt) or pt
    end

    local bestSeg = 1
    local bestDistSq = math.huge
    for i = 1, #wPts - 1 do
        local a, b = wPts[i], wPts[i + 1]
        if a and b and (a.instanceID or 1) == (wp.instanceID or 1) then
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

function MapLines:UpdateWorldMarker(container, mapID, width, height, scale)
    local m = self.targetMarker
    if not m or not m.pos or not container or not mapID or width <= 10 or height <= 10 then
        if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
        return
    end
    local mx, my = ProjectToWorldMapNormalized(m.pos, mapID)
    if not mx or not my or mx < -0.02 or mx > 1.02 or my < -0.02 or my > 1.02 then
        if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
        return
    end
    mx = math.max(0, math.min(1, mx))
    my = math.max(0, math.min(1, my))
    local mSize = 18 / math.max(0.5, scale or 1)
    local level = (container.GetFrameLevel and container:GetFrameLevel() or 20) + 15
    self.worldMarker = EnsureMarkerFrame(self.worldMarker, container, mSize, level, m.badge or "1")
    if self.worldMarker then
        ConfigureMarkerButton(self.worldMarker, m.title, m.subtitle)
        self.worldMarker:ClearAllPoints()
        self.worldMarker:SetPoint("CENTER", container, "TOPLEFT", mx * width, -my * height)
        self.worldMarker:Show()
    end
end

function MapLines:UpdateWorldMap(pts, suppressed)
    local wm = _G.WorldMapFrame
    if not wm or not wm.IsShown or not wm:IsShown() then
        self:HidePool(self.worldPool)
        if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
        return
    end
    local canvas = (wm.GetCanvas and wm:GetCanvas()) or (wm.ScrollContainer and wm.ScrollContainer.Child)
    local mapID = wm.GetMapID and wm:GetMapID()
    if not canvas or not mapID then
        self:HidePool(self.worldPool)
        if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
        return
    end
    local w = canvas:GetWidth() or 0
    local h = canvas:GetHeight() or 0
    if w <= 10 or h <= 10 then
        self:HidePool(self.worldPool)
        if self.worldMarker and self.worldMarker.Hide then self.worldMarker:Hide() end
        return
    end
    local scale = (wm.GetCanvasScale and wm:GetCanvasScale()) or 1
    local container = self:EnsureWorldLineFrame(canvas)
    self:UpdateWorldMarker(container, mapID, w, h, scale)

    if suppressed or not pts or #pts < 2 then
        self:HidePool(self.worldPool)
        return
    end

    local thickness = self.WORLD_THICKNESS / math.max(0.5, scale)
    local used = 0
    local prevX, prevY = ProjectToWorldMapNormalized(pts[1], mapID)
    for i = 2, #pts do
        local nx, ny = ProjectToWorldMapNormalized(pts[i], mapID)
        if prevX and prevY and nx and ny then
            local cax, cay, cbx, cby = self:ClipSegmentRect(prevX, prevY, nx, ny)
            if cax then
                used = used + 1
                local seg = AcquireWorldSegment(self.worldPool, container, used, thickness)
                if seg and seg.line then
                    seg.line:SetStartPoint("TOPLEFT", container, cax * w, -cay * h)
                    seg.line:SetEndPoint("TOPLEFT", container, cbx * w, -cby * h)
                    seg.line:Show()
                    if seg.cap then
                        seg.cap:ClearAllPoints()
                        seg.cap:SetPoint("CENTER", container, "TOPLEFT", cbx * w, -cby * h)
                        seg.cap:Show()
                    end
                end
            end
        end
        prevX, prevY = nx, ny
    end
    for i = used + 1, #self.worldPool do
        local seg = self.worldPool[i]
        if seg then
            if seg.line and seg.line.Hide then seg.line:Hide() end
            if seg.cap and seg.cap.Hide then seg.cap:Hide() end
        end
    end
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
    if not wp then
        self:HidePool(self.minimapPool)
        if self.minimapMarker and self.minimapMarker.Hide then self.minimapMarker:Hide() end
        return
    end

    local radius
    if _G.C_Minimap and type(_G.C_Minimap.GetViewRadius) == "function" then
        local okR, vr = pcall(_G.C_Minimap.GetViewRadius)
        if okR and type(vr) == "number" and vr > 0 then
            radius = vr
        end
    end
    if not radius then
        local zoom = (mm.GetZoom and mm:GetZoom()) or 0
        local isIndoor = _G.IsIndoors and _G.IsIndoors()
        radius = ((isIndoor and MINIMAP_SIZES.indoor[zoom]) or MINIMAP_SIZES.outdoor[zoom] or 300) * 0.5
    end
    local mmW = (mm:GetWidth() or 140) * 0.5
    local mmH = (mm:GetHeight() or 140) * 0.5

    local rotate = _G.GetCVar and _G.GetCVar("rotateMinimap") == "1"
    local facing = rotate and _G.GetPlayerFacing and _G.GetPlayerFacing() or 0
    local sinF, cosF = math.sin(facing or 0), math.cos(facing or 0)

    -- Minimap objective marker (always visible when target exists, clamped at 0.94 rim)
    local m = self.targetMarker
    if m and m.pos then
        local mx, my = ProjectMinimapNormalized(m.pos, wp, net, radius, rotate, sinF, cosF)
        if mx and my then
            local r = math.sqrt(mx * mx + my * my)
            if r > 0.94 then
                mx = (mx / r) * 0.94
                my = (my / r) * 0.94
            end
            local mLevel = ((mm.GetFrameLevel and mm:GetFrameLevel()) or 5) + 15
            self.minimapMarker = EnsureMarkerFrame(self.minimapMarker, mm, 14, mLevel, nil)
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

    local used = 0
    local px, py = ProjectMinimapNormalized(pts[1], wp, net, radius, rotate, sinF, cosF)
    for i = 2, #pts do
        local nx, ny = ProjectMinimapNormalized(pts[i], wp, net, radius, rotate, sinF, cosF)
        if px and py and nx and ny then
            local cax, cay, cbx, cby = self:ClipSegmentCircle(px, py, nx, ny, 0.94)
            if cax then
                used = used + 1
                local line = AcquireMinimapLine(self.minimapPool, mm, used, self.MINIMAP_THICKNESS)
                if line then
                    line:SetStartPoint("CENTER", mm, cax * mmW, cay * mmH)
                    line:SetEndPoint("CENTER", mm, cbx * mmW, cby * mmH)
                    line:Show()
                end
            end
        end
        px, py = nx, ny
    end
    for i = used + 1, #self.minimapPool do
        self.minimapPool[i]:Hide()
    end
end

function MapLines:RefreshNow()
    if CR.Config and CR.Config.Get and CR.Config:Get("showMapLines") == false then
        self:HidePool(self.worldPool)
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
    if _G.WorldMapFrame and _G.hooksecurefunc then
        if _G.WorldMapFrame.OnCanvasScaleChanged then
            _G.hooksecurefunc(_G.WorldMapFrame, "OnCanvasScaleChanged", function()
                MapLines:RefreshNow()
            end)
        end
        if _G.WorldMapFrame.SetMapID then
            _G.hooksecurefunc(_G.WorldMapFrame, "SetMapID", function()
                MapLines:RefreshNow()
            end)
        end
    end
    MapLines.frame = f
end
