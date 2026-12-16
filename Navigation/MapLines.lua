-- Real-time curved route polylines on WorldMapFrame and Minimap.
local _, CR = ...
CR = CR or _G.ChronoRoute

local MapLines = {}
CR.Navigation.MapLines = MapLines

MapLines.LINE_COLOR = { 0.18, 0.92, 0.42, 0.9 }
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
            if p1.mapX and p2.mapX then
                pt.mapX = CatmullRomPoint(p0.mapX or p1.mapX, p1.mapX, p2.mapX, p3.mapX or p2.mapX, t)
                pt.mapY = CatmullRomPoint(p0.mapY or p1.mapY, p1.mapY, p2.mapY, p3.mapY or p2.mapY, t)
            end
            out[#out + 1] = pt
        end
    end
    return out
end

function MapLines:SetRoute(points, suppressed)
    self.rawPoints = points or {}
    self.smoothPoints = self:SmoothPolyline(self.rawPoints, 4)
    self.suppressed = suppressed == true
    self._revision = (self._revision or 0) + 1
    self:RefreshNow()
end

function MapLines:Clear()
    self.rawPoints = {}
    self.smoothPoints = {}
    self.suppressed = false
    self:HidePool(self.worldPool)
    self:HidePool(self.minimapPool)
end

function MapLines:HidePool(pool)
    for _, line in ipairs(pool or {}) do
        if line and line.Hide then line:Hide() end
    end
end

local function AcquireLine(pool, parent, idx, thickness)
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
    local ok0, _, v0 = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _G.CreateVector2D(0, 0))
    local ok1, _, v1 = pcall(_G.C_Map.GetWorldPosFromMapPos, mapID, _G.CreateVector2D(1, 1))
    if ok0 and ok1 and v0 and v1 and v0.GetXY and v1.GetXY then
        local x0, y0 = v0:GetXY()
        local x1, y1 = v1:GetXY()
        if type(x0) == "number" and type(x1) == "number" and (x1 - x0) ~= 0 and (y1 - y0) ~= 0 then
            local rect = { x0 = x0, y0 = y0, dx = x1 - x0, dy = y1 - y0 }
            MapRects[mapID] = rect
            return rect
        end
    end
    MapRects[mapID] = false
    return nil
end

local function ProjectToWorldMap(pt, mapID, width, height)
    if not pt or not mapID then return nil, nil end
    if pt.uiMapID == mapID and pt.mapX and pt.mapY then
        return (pt.mapX / 100) * width, -(pt.mapY / 100) * height
    end
    local net = CR.Navigation.TravelNetwork
    local wpt = net and net:ToWorldPos(pt) or pt
    local rect = GetMapRect(mapID)
    if rect and wpt and type(wpt.x) == "number" and type(wpt.y) == "number" then
        -- UnitPosition/GetWorldPos axes: x = North-South (mapY), y = West-East (mapX)
        local mx = (wpt.y - rect.y0) / rect.dy
        local my = (wpt.x - rect.x0) / rect.dx
        if mx >= -0.05 and mx <= 1.05 and my >= -0.05 and my <= 1.05 then
            return mx * width, -my * height
        end
    end
    return nil, nil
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

function MapLines:UpdateWorldMap(pts)
    local wm = _G.WorldMapFrame
    if not wm or not wm.IsShown or not wm:IsShown() then
        self:HidePool(self.worldPool)
        return
    end
    local canvas = (wm.GetCanvas and wm:GetCanvas()) or (wm.ScrollContainer and wm.ScrollContainer.Child)
    local mapID = wm.GetMapID and wm:GetMapID()
    if not canvas or not mapID or #pts < 2 then
        self:HidePool(self.worldPool)
        return
    end
    local w = canvas:GetWidth() or 0
    local h = canvas:GetHeight() or 0
    if w <= 10 or h <= 10 then
        self:HidePool(self.worldPool)
        return
    end
    local scale = (wm.GetCanvasScale and wm:GetCanvasScale()) or 1
    local thickness = self.WORLD_THICKNESS / math.max(0.5, scale)

    local used = 0
    local prevX, prevY = ProjectToWorldMap(pts[1], mapID, w, h)
    for i = 2, #pts do
        local nx, ny = ProjectToWorldMap(pts[i], mapID, w, h)
        if prevX and prevY and nx and ny then
            used = used + 1
            local line = AcquireLine(self.worldPool, canvas, used, thickness)
            if line then
                line:SetStartPoint("TOPLEFT", canvas, prevX, prevY)
                line:SetEndPoint("TOPLEFT", canvas, nx, ny)
                line:Show()
            end
        end
        prevX, prevY = nx, ny
    end
    for i = used + 1, #self.worldPool do
        self.worldPool[i]:Hide()
    end
end

function MapLines:UpdateMinimap(pts, playerPos)
    local mm = _G.Minimap
    if not mm or not mm.IsShown or not mm:IsShown() or not playerPos or #pts < 2 then
        self:HidePool(self.minimapPool)
        return
    end
    local net = CR.Navigation.TravelNetwork
    local wp = net and net:ToWorldPos(playerPos) or playerPos
    if not wp then
        self:HidePool(self.minimapPool)
        return
    end

    local zoom = (mm.GetZoom and mm:GetZoom()) or 0
    local isIndoor = _G.IsIndoors and _G.IsIndoors()
    local radius = ((isIndoor and MINIMAP_SIZES.indoor[zoom]) or MINIMAP_SIZES.outdoor[zoom] or 300) * 0.5
    local mmW = (mm:GetWidth() or 140) * 0.5
    local mmH = (mm:GetHeight() or 140) * 0.5

    local rotate = _G.GetCVar and _G.GetCVar("rotateMinimap") == "1"
    local facing = rotate and _G.GetPlayerFacing and _G.GetPlayerFacing() or 0
    local sinF, cosF = math.sin(facing or 0), math.cos(facing or 0)

    local function projectPt(pt)
        local wpt = net and net:ToWorldPos(pt) or pt
        if not wpt or (wpt.instanceID or 1) ~= (wp.instanceID or 1) then return nil, nil end
        -- WoW world: +X is North, +Y is West. Minimap UI: +X is East (-Y), +Y is North (+X)
        local rx = wp.y - wpt.y
        local ry = wpt.x - wp.x
        if rotate and facing then
            local tx = rx * cosF + ry * sinF
            local ty = -rx * sinF + ry * cosF
            rx, ry = tx, ty
        end
        local nx = rx / radius
        local ny = ry / radius
        local r = math.sqrt(nx * nx + ny * ny)
        if r > 0.94 then
            nx = (nx / r) * 0.94
            ny = (ny / r) * 0.94
        end
        return nx * mmW, ny * mmH
    end

    local used = 0
    local px, py = projectPt(pts[1])
    for i = 2, #pts do
        local nx, ny = projectPt(pts[i])
        if px and py and nx and ny then
            used = used + 1
            local line = AcquireLine(self.minimapPool, mm, used, self.MINIMAP_THICKNESS)
            if line then
                line:SetStartPoint("CENTER", mm, px, py)
                line:SetEndPoint("CENTER", mm, nx, ny)
                line:Show()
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
        return
    end
    local pos = CR.Compat.CharacterAPI and CR.Compat.CharacterAPI:GetPosition()
    local suppressed = self.suppressed
    local first = CR.currentPlan and CR.currentPlan.orderedNodes and CR.currentPlan.orderedNodes[1]
    if first and pos and CR.Navigation.ObjectiveAreaGuidance and CR.Navigation.ObjectiveAreaGuidance.Evaluate then
        local areaRes = CR.Navigation.ObjectiveAreaGuidance:Evaluate(first, pos, CR.currentPlan.graph)
        if areaRes and areaRes.suppress ~= nil then
            suppressed = areaRes.suppress == true
        end
    end
    if suppressed then
        self:HidePool(self.worldPool)
        self:HidePool(self.minimapPool)
        return
    end
    local pts = self.smoothPoints
    if not pts or #pts < 2 then
        self:HidePool(self.worldPool)
        self:HidePool(self.minimapPool)
        return
    end
    local livePts = self:BuildLivePoints(pts, pos)
    self:UpdateWorldMap(livePts)
    self:UpdateMinimap(livePts, pos)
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
    if _G.WorldMapFrame and _G.hooksecurefunc and _G.WorldMapFrame.OnCanvasScaleChanged then
        _G.hooksecurefunc(_G.WorldMapFrame, "OnCanvasScaleChanged", function()
            MapLines:RefreshNow()
        end)
    end
    MapLines.frame = f
end
