-- Offline generator: converts Wago.tools Classic Era Taxi DB2 CSVs (or existing FlightPaths_Forever.lua)
-- and merges recorded observedFlightPaths from SavedVariables into Data/FlightPaths_Forever.lua.
-- Run from ChronoRoute root: lua.exe tools/build_flightpaths.lua [--csv-dir=...] [--savedvars=...] [--out=...] [--override-existing] [--no-savedvars]

local DEFAULT_SCRATCH_DIR = [[C:\Users\mithun\.gemini\antigravity\brain\48afbd30-8bb3-405a-9f6e-c4fc85a85758\scratch]]
local DEFAULT_OUT_PATH = "Data/FlightPaths_Forever.lua"
local DEFAULT_SAVEDVARS_PATH = "../../WTF/Account/KREPTA/SavedVariables/ChronoRoute.lua"
local RDP_TOLERANCE_YARDS = 30.0
local FLIGHT_SPEED_YPS = 32.0

local SCRATCH_DIR = DEFAULT_SCRATCH_DIR
local OUT_PATH = DEFAULT_OUT_PATH
local savedVarsPaths = {}
local noSavedVars = false
local overrideExisting = false
for i = 1, (arg and #arg or 0) do
    local a = arg[i]
    if type(a) == "string" then
        if a:sub(1, 10) == "--csv-dir=" then
            SCRATCH_DIR = a:sub(11)
        elseif a:sub(1, 12) == "--savedvars=" then
            savedVarsPaths[#savedVarsPaths + 1] = a:sub(13)
        elseif a:sub(1, 6) == "--out=" then
            OUT_PATH = a:sub(7)
        elseif a == "--override-existing" then
            overrideExisting = true
        elseif a == "--no-savedvars" then
            noSavedVars = true
        end
    end
end
if not noSavedVars and #savedVarsPaths == 0 then
    savedVarsPaths[1] = DEFAULT_SAVEDVARS_PATH
end

local function FileExists(path)
    if type(path) ~= "string" or path == "" then return false end
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local function LoadLuaSandboxed(path, env)
    if type(loadfile) ~= "function" then return nil, "no_loadfile" end
    local okLoad, chunk, err = pcall(function()
        if _VERSION == "Lua 5.1" or type(setfenv) == "function" then
            local fn, e = loadfile(path)
            if not fn then return nil, e end
            setfenv(fn, env)
            return fn
        end
        return loadfile(path, "t", env)
    end)
    if not okLoad then return nil, tostring(chunk) end
    if not chunk then return nil, tostring(err) end
    local okRun, runErr = pcall(chunk)
    if not okRun then return nil, tostring(runErr) end
    return env
end

-- ChronoRoute TravelNetwork swaps Silithus 72 (Alliance) / 73 (Horde) vs raw DB2 and keys Nighthaven as strings.
local NODE_ID_REMAP = {
    [62] = "druid_moonglade_alliance",
    [63] = "druid_moonglade_horde",
    [72] = 73,
    [73] = 72,
}

local function RemapNodeID(id)
    return NODE_ID_REMAP[id] or id
end

local function FormatLuaKey(k)
    if type(k) == "number" then
        return string.format("[%d]", k)
    end
    return string.format("[%q]", tostring(k))
end

local function CompareNodeKeys(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta == "number" end
    return a < b
end

local function ParseCSVLine(line)
    local fields = {}
    local i = 1
    local n = #line
    while i <= n do
        if line:sub(i, i) == '"' then
            local val = {}
            i = i + 1
            while i <= n do
                local ch = line:sub(i, i)
                if ch == '"' then
                    if line:sub(i + 1, i + 1) == '"' then
                        val[#val + 1] = '"'
                        i = i + 2
                    else
                        i = i + 1
                        break
                    end
                else
                    val[#val + 1] = ch
                    i = i + 1
                end
            end
            fields[#fields + 1] = table.concat(val)
            if line:sub(i, i) == "," then i = i + 1 end
        else
            local comma = line:find(",", i, true)
            if comma then
                fields[#fields + 1] = line:sub(i, comma - 1)
                i = comma + 1
                if i > n then
                    fields[#fields + 1] = ""
                end
            else
                fields[#fields + 1] = line:sub(i)
                break
            end
        end
    end
    return fields
end

-- Iterative Ramer-Douglas-Peucker polyline simplification on 2D planar coords
local function PerpendicularDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    if len2 <= 1e-6 then
        return math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
    end
    local num = math.abs(dy * px - dx * py + bx * ay - by * ax)
    return num / math.sqrt(len2)
end

local function SimplifyRDP(pts, tol)
    local n = #pts
    if n <= 2 then return pts end
    local keep = { [1] = true, [n] = true }
    local stack = { { 1, n } }
    while #stack > 0 do
        local seg = table.remove(stack)
        local sIdx, eIdx = seg[1], seg[2]
        if eIdx - sIdx > 1 then
            local a, b = pts[sIdx], pts[eIdx]
            local maxD, maxI = -1, nil
            for i = sIdx + 1, eIdx - 1 do
                local d = PerpendicularDist(pts[i].x, pts[i].y, a.x, a.y, b.x, b.y)
                if d > maxD then
                    maxD = d
                    maxI = i
                end
            end
            if maxI and maxD > tol then
                keep[maxI] = true
                stack[#stack + 1] = { sIdx, maxI }
                stack[#stack + 1] = { maxI, eIdx }
            end
        end
    end
    local out = {}
    for i = 1, n do
        if keep[i] then out[#out + 1] = pts[i] end
    end
    return out
end

local dbNodes = {}
local dbPaths = {}
local pathNodes = {}
local flightGraph = {}
local edgeCount = 0
local baseEdgeCount = 0
local mergedObserved = 0
local totalVerts = 0
local skipped = 0

local function LoadTravelNetworkNames()
    local f = io.open("Navigation/TravelNetwork.lua", "r")
    if not f then return end
    for line in f:lines() do
        local idStr, name = line:match('Node%(%s*(%d+)%s*,%s*"([^"]+)"')
        local id = idStr and tonumber(idStr)
        if id and name and (not dbNodes[id] or not dbNodes[id].name) then
            dbNodes[id] = dbNodes[id] or { id = id }
            dbNodes[id].name = name
        end
    end
    f:close()
end

local function IsValidTaxiNode(node)
    if not node then return false end
    if node.continentID ~= 0 and node.continentID ~= 1 then return false end
    -- Exclude non-player transports/scripts (Flags == 0 or name contains Transport/Generic/Quest Path/Naxxramas)
    if (node.flags or 0) <= 0 then return false end
    if type(node.name) == "string" and (
        node.name:find("Transport,", 1, true)
        or node.name:find("Generic,", 1, true)
        or node.name:find("Quest Path", 1, true)
    ) then
        return false
    end
    return true
end

if FileExists(SCRATCH_DIR .. "/TaxiNodes.csv")
    and FileExists(SCRATCH_DIR .. "/TaxiPath.csv")
    and FileExists(SCRATCH_DIR .. "/TaxiPathNode.csv")
then
    -- 1. Load TaxiNodes.csv
    do
        local f = assert(io.open(SCRATCH_DIR .. "/TaxiNodes.csv", "r"))
        local header = ParseCSVLine(f:read("*l"))
        local col = {}
        for i, name in ipairs(header) do col[name] = i end
        for line in f:lines() do
            if line ~= "" then
                local row = ParseCSVLine(line)
                local id = tonumber(row[col["ID"]])
                if id then
                    dbNodes[id] = {
                        id = id,
                        name = row[col["Name_lang"]],
                        continentID = tonumber(row[col["ContinentID"]]) or -1,
                        flags = tonumber(row[col["Flags"]]) or 0,
                    }
                end
            end
        end
        f:close()
    end

    -- 2. Load TaxiPath.csv
    do
        local f = assert(io.open(SCRATCH_DIR .. "/TaxiPath.csv", "r"))
        local header = ParseCSVLine(f:read("*l"))
        local col = {}
        for i, name in ipairs(header) do col[name] = i end
        for line in f:lines() do
            if line ~= "" then
                local row = ParseCSVLine(line)
                local pid = tonumber(row[col["ID"]])
                local fromID = tonumber(row[col["FromTaxiNode"]])
                local toID = tonumber(row[col["ToTaxiNode"]])
                if pid and fromID and toID then
                    dbPaths[pid] = {
                        id = pid,
                        fromID = fromID,
                        toID = toID,
                    }
                end
            end
        end
        f:close()
    end

    -- 3. Load TaxiPathNode.csv
    do
        local f = assert(io.open(SCRATCH_DIR .. "/TaxiPathNode.csv", "r"))
        local header = ParseCSVLine(f:read("*l"))
        local col = {}
        for i, name in ipairs(header) do col[name] = i end
        for line in f:lines() do
            if line ~= "" then
                local row = ParseCSVLine(line)
                local pid = tonumber(row[col["PathID"]])
                local idx = tonumber(row[col["NodeIndex"]])
                local cont = tonumber(row[col["ContinentID"]])
                local x = tonumber(row[col["Loc_0"]])
                local y = tonumber(row[col["Loc_1"]])
                local z = tonumber(row[col["Loc_2"]])
                local delay = tonumber(row[col["Delay"]]) or 0
                if pid and dbPaths[pid] and idx and x and y and z then
                    pathNodes[pid] = pathNodes[pid] or {}
                    pathNodes[pid][#pathNodes[pid] + 1] = {
                        idx = idx,
                        cont = cont,
                        x = x,
                        y = y,
                        z = z,
                        delay = delay,
                    }
                end
            end
        end
        f:close()
    end

    -- 4. Build simplified edges for Eastern Kingdoms (0) and Kalimdor (1)
    for pid, pinfo in pairs(dbPaths) do
        local na = dbNodes[pinfo.fromID]
        local nb = dbNodes[pinfo.toID]
        local raw = pathNodes[pid]
        if IsValidTaxiNode(na) and IsValidTaxiNode(nb) and na.continentID == nb.continentID and raw and #raw >= 2 then
            table.sort(raw, function(a, b) return a.idx < b.idx end)
            local validContinent = true
            local len3d = 0
            local delaySum = 0
            local pts2d = {}
            for i = 1, #raw do
                local cur = raw[i]
                if cur.cont ~= na.continentID then
                    validContinent = false
                    break
                end
                delaySum = delaySum + (cur.delay or 0)
                if i > 1 then
                    local prev = raw[i - 1]
                    local dx = cur.x - prev.x
                    local dy = cur.y - prev.y
                    local dz = cur.z - prev.z
                    len3d = len3d + math.sqrt(dx * dx + dy * dy + dz * dz)
                end
                pts2d[#pts2d + 1] = { x = cur.x, y = cur.y }
            end
            if validContinent and #pts2d >= 2 and len3d > 10 then
                local sec = math.max(12, math.floor((len3d / FLIGHT_SPEED_YPS) + delaySum + 0.5))
                local simp = SimplifyRDP(pts2d, RDP_TOLERANCE_YARDS)
                local fromKey = RemapNodeID(pinfo.fromID)
                local toKey = RemapNodeID(pinfo.toID)
                flightGraph[fromKey] = flightGraph[fromKey] or {}
                -- Avoid overwriting if duplicate PathID exists; keep shorter valid record
                local existing = flightGraph[fromKey][toKey]
                if not existing or sec < existing.s then
                    if not existing then edgeCount = edgeCount + 1 end
                    flightGraph[fromKey][toKey] = {
                        s = sec,
                        l = math.floor(len3d + 0.5),
                        i = na.continentID,
                        simp = simp,
                    }
                end
            else
                skipped = skipped + 1
            end
        else
            skipped = skipped + 1
        end
    end
elseif FileExists(DEFAULT_OUT_PATH) then
    -- Standalone merge mode: seed from existing FlightPaths_Forever.lua when DB2 CSVs are absent
    local fakeCR = { Data = {} }
    local env = { _G = { ChronoRoute = fakeCR } }
    env.ChronoRoute = fakeCR
    local _, loadErr = LoadLuaSandboxed(DEFAULT_OUT_PATH, env)
    if loadErr then
        error("Failed to load base " .. DEFAULT_OUT_PATH .. ": " .. loadErr)
    end
    for fk, targets in pairs(fakeCR.Data.FlightPaths or {}) do
        if type(targets) == "table" then
            flightGraph[fk] = flightGraph[fk] or {}
            for tk, rec in pairs(targets) do
                if type(rec) == "table" and type(rec.p) == "table" and #rec.p >= 4 then
                    local simp = {}
                    for pi = 1, #rec.p - 1, 2 do
                        simp[#simp + 1] = { x = rec.p[pi], y = rec.p[pi + 1] }
                    end
                    if not flightGraph[fk][tk] then edgeCount = edgeCount + 1 end
                    flightGraph[fk][tk] = {
                        s = rec.s or 15,
                        l = rec.l or 0,
                        i = rec.i or 1,
                        simp = simp,
                    }
                end
            end
        end
    end
else
    error("Neither DB2 CSVs in " .. SCRATCH_DIR .. " nor base " .. DEFAULT_OUT_PATH .. " found")
end
baseEdgeCount = edgeCount
LoadTravelNetworkNames()

-- 4b. Merge recorded observedFlightPaths from SavedVariables
local function MergeObservedTable(obsTable)
    if type(obsTable) ~= "table" then return end
    for key, rec in pairs(obsTable) do
        if type(key) == "string" and type(rec) == "table" then
            local a, b = key:match("^([^%-]+)->(.+)$")
            local flat = rec.p
            local sec = tonumber(rec.s)
            local len = tonumber(rec.l)
            local inst = tonumber(rec.i)
            if a and b and type(flat) == "table" and #flat >= 4 and (#flat % 2 == 0)
                and sec and sec >= 10 and sec <= 900
                and len and len >= 10
                and (inst == 0 or inst == 1)
            then
                local fromKey = tonumber(a) or a
                local toKey = tonumber(b) or b
                flightGraph[fromKey] = flightGraph[fromKey] or {}
                local existing = flightGraph[fromKey][toKey]
                local missingSpline = (not existing) or (not existing.simp) or (#existing.simp < 2)
                if missingSpline or overrideExisting then
                    local pts = {}
                    for pi = 1, #flat, 2 do
                        local px, py = tonumber(flat[pi]), tonumber(flat[pi + 1])
                        if px and py then
                            pts[#pts + 1] = { x = px, y = py }
                        end
                    end
                    if #pts >= 2 then
                        local simp = SimplifyRDP(pts, RDP_TOLERANCE_YARDS)
                        if not existing then edgeCount = edgeCount + 1 end
                        flightGraph[fromKey][toKey] = {
                            s = math.floor(sec + 0.5),
                            l = math.floor(len + 0.5),
                            i = inst,
                            simp = simp,
                        }
                        mergedObserved = mergedObserved + 1
                    end
                end
            end
        end
    end
end

if not noSavedVars then
    for _, svPath in ipairs(savedVarsPaths) do
        if FileExists(svPath) then
            local env = {}
            local loaded, svErr = LoadLuaSandboxed(svPath, env)
            if loaded then
                if type(env.ChronoRouteDB) == "table" then
                    MergeObservedTable(env.ChronoRouteDB.observedFlightPaths)
                end
                if type(env.ChronoRouteCharDB) == "table" then
                    MergeObservedTable(env.ChronoRouteCharDB.observedFlightPaths)
                end
            else
                print(string.format("Warning: failed to load SavedVariables %s: %s", svPath, tostring(svErr)))
            end
        end
    end
end

-- 5. Emit deterministic Lua data file
local out = {}
out[#out + 1] = "-- Official WoW Classic/Forever flight path splines and durations (auto-generated by tools/build_flightpaths.lua)."
out[#out + 1] = "-- Each entry: { s = seconds, l = 3D length (yards), i = instanceID (0=EK, 1=Kalimdor), p = { x1, y1, ... } }."
out[#out + 1] = "local _, CR = ..."
out[#out + 1] = "CR = CR or _G.ChronoRoute"
out[#out + 1] = "CR.Data = CR.Data or {}"
out[#out + 1] = ""
out[#out + 1] = "CR.Data.FlightPaths = {"

local fromKeys = {}
for fk in pairs(flightGraph) do fromKeys[#fromKeys + 1] = fk end
table.sort(fromKeys, CompareNodeKeys)

for _, fk in ipairs(fromKeys) do
    local targets = flightGraph[fk]
    local nInfo = type(fk) == "number" and (dbNodes[fk == 72 and 73 or (fk == 73 and 72 or fk)]) or nil
    local comment = nInfo and nInfo.name and (" -- " .. nInfo.name) or ""
    out[#out + 1] = string.format("    %s = {%s", FormatLuaKey(fk), comment)
    local toKeys = {}
    for tk in pairs(targets) do toKeys[#toKeys + 1] = tk end
    table.sort(toKeys, CompareNodeKeys)
    for _, tk in ipairs(toKeys) do
        local rec = targets[tk]
        local flat = {}
        for _, pt in ipairs(rec.simp) do
            flat[#flat + 1] = tostring(math.floor(pt.x + 0.5))
            flat[#flat + 1] = tostring(math.floor(pt.y + 0.5))
        end
        totalVerts = totalVerts + #rec.simp
        out[#out + 1] = string.format(
            "        %s = { s = %d, l = %d, i = %d, p = { %s } },",
            FormatLuaKey(tk), rec.s, rec.l, rec.i, table.concat(flat, ",")
        )
    end
    out[#out + 1] = "    },"
end
out[#out + 1] = "}"

local content = table.concat(out, "\n") .. "\n"
local wf = assert(io.open(OUT_PATH, "w"))
wf:write(content)
wf:close()

print(string.format("Generated %s: baseEdges=%d mergedObserved=%d totalEdges=%d skipped=%d vertices=%d bytes=%d", OUT_PATH, baseEdgeCount, mergedObserved, edgeCount, skipped, totalVerts, #content))
local samples = {
    { 2, 6, "Stormwind -> Ironforge" },
    { 19, 2, "Booty Bay -> Stormwind" },
    { 26, 27, "Auberdine -> Rut'theran" },
    { "druid_moonglade_alliance", 27, "Nighthaven (A) -> Rut'theran" },
}
for _, sm in ipairs(samples) do
    local rec = flightGraph[sm[1]] and flightGraph[sm[1]][sm[2]]
    if rec then
        print(string.format("  Sample %-30s: sec=%d len3d=%d verts=%d", sm[3], rec.s, rec.l, #rec.simp))
    else
        print(string.format("  Sample %-30s: MISSING", sm[3]))
    end
end
