-- Multi-modal travel cost oracle wrapping LibAPRNavigation-1.0 when loaded, with clean offline fallback.
local _, CR = ...
CR = CR or _G.ChronoRoute

local TravelOracle = {}
CR.Navigation.TravelOracle = TravelOracle

TravelOracle.MOONGLADE_SPELL_ID = 18960
TravelOracle.MOONGLADE_MAP_ID = 1450
TravelOracle.MOONGLADE_POS = { uiMapID = 1450, instanceID = 1, x = 7950, y = -2600 }
TravelOracle.GROUND_SPEED_YPS = 11.2

local function EuclideanDist(a, b)
    if not a or not b then return math.huge end
    if (a.instanceID or 1) ~= (b.instanceID or 1) then return math.huge end
    if (a.x == 0 and a.y == 0) or (b.x == 0 and b.y == 0) then
        if a.uiMapID and b.uiMapID and a.uiMapID == b.uiMapID then
            return 250
        end
        return 1800
    end
    return math.sqrt(((a.x or 0) - (b.x or 0)) ^ 2 + ((a.y or 0) - (b.y or 0)) ^ 2)
end

function TravelOracle:RegisterFlightNetwork(network)
    self._flightNetwork = network
end

function TravelOracle:EstimateTravelSeconds(fromPos, toPos, snapshot)
    if not fromPos or not toPos then
        return 300, "unknown"
    end
    local speed = (snapshot and snapshot.travelSpeedYPS) or self.GROUND_SPEED_YPS
    local directDist = EuclideanDist(fromPos, toPos)
    local bestTime = directDist < math.huge and (directDist / speed) or 1200
    local bestMode = "walk"

    -- Delegate to LibAPRNavigation-1.0 estimate if registered
    local navData = _G.APR and _G.APR.NavigationData
    if navData and type(navData.EstimateTravelSeconds) == "function" then
        local ok, aprTime, aprMode = pcall(navData.EstimateTravelSeconds, navData, fromPos, toPos, snapshot)
        if ok and type(aprTime) == "number" and aprTime > 0 and aprTime < bestTime then
            bestTime = aprTime
            bestMode = aprMode or "apr_nav"
        end
    end

    -- Multi-modal flight comparison if flight nodes are available
    if self._flightNetwork and type(self._flightNetwork.EstimateFlightSeconds) == "function" then
        local ok, flightSec = pcall(self._flightNetwork.EstimateFlightSeconds, self._flightNetwork, fromPos, toPos, snapshot)
        if ok and type(flightSec) == "number" and flightSec < bestTime then
            bestTime = flightSec
            bestMode = "taxi"
        end
    end

    -- Druid Teleport: Moonglade shortcut + walk/taxi leg
    local isDruid = snapshot and snapshot.classFile == "DRUID"
    local knowsMoonglade = snapshot and snapshot.knownSpells and snapshot.knownSpells[self.MOONGLADE_SPELL_ID]
    if isDruid and (knowsMoonglade or (snapshot and snapshot.level or 0) >= 10) and (fromPos.instanceID or 1) == 1 and (toPos.instanceID or 1) == 1 then
        local moonDist = EuclideanDist(self.MOONGLADE_POS, toPos)
        local moonSec = 15 + (moonDist / speed)
        if self._flightNetwork and type(self._flightNetwork.EstimateFlightSeconds) == "function" then
            local ok, fl = pcall(self._flightNetwork.EstimateFlightSeconds, self._flightNetwork, self.MOONGLADE_POS, toPos, snapshot)
            if ok and type(fl) == "number" then
                moonSec = math.min(moonSec, 15 + fl)
            end
        end
        if moonSec < bestTime then
            bestTime = moonSec
            bestMode = "teleport_moonglade"
        end
    end

    -- Hearthstone check if bound to destination zone and off cooldown
    if snapshot and snapshot.hearthReady and snapshot.hearthBindMapID and toPos.uiMapID
        and snapshot.hearthBindMapID == toPos.uiMapID
    then
        local hsSec = 10 + 120 / speed
        if hsSec < bestTime then
            bestTime = hsSec
            bestMode = "hearth"
        end
    end

    return bestTime, bestMode
end
