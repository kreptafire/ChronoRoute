-- Suppresses main route line/arrow inside kill/loot quest areas and targets sub-objects or next camp.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Guidance = {}
CR.Navigation.ObjectiveAreaGuidance = Guidance

Guidance.AREA_SPAWN_RADIUS = 95
Guidance.FALLBACK_AREA_RADIUS = 120
Guidance.OBJECT_NEARBY_RADIUS = 200
Guidance.OBJECT_ARRIVAL_RADIUS = 12
Guidance.RETARGET_HYSTERESIS = 35

local MAP_PCT_TO_YARDS = 40

local function PlanarDist(a, b)
    if not a or not b then return math.huge end
    local net = CR.Navigation.TravelNetwork
    if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
        local ax = a.mapX or (a.coordSpace == "map" and a.x)
        local ay = a.mapY or (a.coordSpace == "map" and a.y)
        local bx = b.mapX or (b.coordSpace == "map" and b.x)
        local by = b.mapY or (b.coordSpace == "map" and b.y)
        if ax and ay and bx and by then
            return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) * MAP_PCT_TO_YARDS
        end
    end
    if net and net.PlanarDistance then
        return net:PlanarDistance(a, b)
    end
    if (a.instanceID or 1) ~= (b.instanceID or 1) then return math.huge end
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

local function LocKey(loc)
    if not loc then return "" end
    return string.format("%s:%.2f:%.2f:%s", tostring(loc.uiMapID or 0), tonumber(loc.x or 0) or 0, tonumber(loc.y or 0) or 0, tostring(loc.npcID or 0))
end

function Guidance:InvalidateCache()
    self._lastTargetKey = nil
    self._lastQuestID = nil
end

function Guidance:Evaluate(activeNode, playerPos, graph)
    if not activeNode or activeNode.kind ~= "objective" or not playerPos then
        self._lastTargetKey = nil
        return { mode = "normal", suppress = false }
    end

    local qID = activeNode.questID
    local rec = graph and graph.quests and qID and graph.quests[qID] or nil
    local qName = (rec and rec.name) or ("Quest " .. tostring(qID or ""))
    local locs = activeNode.locations or {}

    if #locs == 0 then
        return { mode = "normal", suppress = false }
    end

    local isInteract = (activeNode.objectiveKind == "interact" or activeNode.objectiveKind == "object")
    local nearestDist = math.huge
    local nearestLoc = nil
    local stickyLoc = nil
    local stickyDist = math.huge

    for _, loc in ipairs(locs) do
        local d = PlanarDist(playerPos, loc)
        if d < nearestDist then
            nearestDist = d
            nearestLoc = loc
        end
        if self._lastQuestID == qID and self._lastTargetKey == LocKey(loc) then
            stickyLoc = loc
            stickyDist = d
        end
    end

    -- Apply hysteresis so spawns do not flicker back and forth on boundaries
    local chosenLoc = nearestLoc
    local chosenDist = nearestDist
    if stickyLoc and stickyDist <= (nearestDist + self.RETARGET_HYSTERESIS) then
        chosenLoc = stickyLoc
        chosenDist = stickyDist
    end

    self._lastQuestID = qID
    self._lastTargetKey = LocKey(chosenLoc)

    if isInteract and chosenLoc then
        if chosenDist <= self.OBJECT_ARRIVAL_RADIUS then
            return {
                mode = "in_area",
                suppress = true,
                target = chosenLoc,
                questName = qName,
                label = "Interact here: " .. qName,
            }
        elseif chosenDist <= self.OBJECT_NEARBY_RADIUS or #locs > 1 then
            return {
                mode = "direct_object",
                suppress = false,
                target = chosenLoc,
                questName = qName,
                label = "Pick up / Interact: " .. qName,
            }
        end
    end

    local areaRadius = (#locs == 1) and self.FALLBACK_AREA_RADIUS or self.AREA_SPAWN_RADIUS
    if chosenDist <= areaRadius then
        return {
            mode = "in_area",
            suppress = true,
            target = chosenLoc,
            questName = qName,
            label = "In quest area: " .. qName,
        }
    end

    return {
        mode = "move_to_area",
        suppress = false,
        target = chosenLoc,
        questName = qName,
        label = "Next Area: " .. qName,
    }
end
