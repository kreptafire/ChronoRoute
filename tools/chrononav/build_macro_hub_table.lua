-- Offline generator for Data/ChronoNav/MacroHubTable.lua
-- Pre-bakes static transit hub-to-hub macro walk distances (across all styles) and exact
-- walled-city / multi-floor lift endpoint-to-portal vectors so runtime BuildTransitGraph
-- and PlanJourney never decode city tiles or recompute unchanged hub pairs.
--
-- Run from ChronoRoute addon root:
--   & 'D:\Games\World of Warcraft\_addon_manager\tools\lua\lua.exe' tools\chrononav\build_macro_hub_table.lua

local function round1(v)
    return math.floor(v * 10 + 0.5) / 10
end

-- Minimal globals for loading TravelNetwork + ChronoNav + LibDeflate
_G.ChronoRoute = {
    VERSION = "baker",
    Compat = {},
    Core = {},
    Data = {},
    Graph = {},
    Providers = {},
    Navigation = {},
    Solver = {},
    Automation = {},
    UI = {},
    Config = {},
    EventBus = {},
    IsSafeNumber = function(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end,
}
_G.ChronoNavData = {}
_G.ChronoNavMacroHubs = nil -- Ensure clean bake with zero prior cached values
_G.strmatch = string.match
_G.strfind = string.find
_G.strsub = string.sub

local function load(path)
    local fn, err = loadfile(path)
    if not fn then error("Failed to load " .. path .. ": " .. tostring(err)) end
    fn("ChronoRoute", _G.ChronoRoute)
end

load("Libs/LibStub/LibStub.lua")
load("../LiteMount/Libs/LibDeflate/LibDeflate.lua")
load("Libs/ChronoNav/Decoder.lua")
load("Libs/ChronoNav/Engine.lua")
load("Navigation/TravelNetwork.lua")

local cn = _G.ChronoRoute.ChronoNav
local net = _G.ChronoRoute.Navigation.TravelNetwork
local libDef = _G.LibStub("LibDeflate")
assert(cn and libDef and net, "Required modules failed to load")

-- Wire offline base64+zlib decompression
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64dec = {}
for i = 1, #b64chars do b64dec[b64chars:byte(i)] = i - 1 end
local function dec64(s)
    local out, n, i = {}, #s, 1
    while i <= n do
        local a = b64dec[s:byte(i)] or 0
        local b = b64dec[s:byte(i + 1)] or 0
        local c = s:byte(i + 2)
        local d = s:byte(i + 3)
        out[#out + 1] = string.char(a * 4 + math.floor(b / 16))
        if c and c ~= 61 then
            local cv = b64dec[c] or 0
            out[#out + 1] = string.char((b % 16) * 16 + math.floor(cv / 4))
            if d and d ~= 61 then
                local dv = b64dec[d] or 0
                out[#out + 1] = string.char((cv % 4) * 64 + dv)
            end
        end
        i = i + 4
    end
    return table.concat(out)
end
cn._DecompressBase64Zlib = function(b64)
    local raw = dec64(b64)
    return raw and libDef:DecompressZlib(raw)
end

-- Load Map 0 & Map 1 hierarchies + all tile chunks so every exact city/lift tile is available
local toc = assert(io.open("ChronoRoute.toc", "r")):read("*a")
for line in toc:gmatch("[^\r\n]+") do
    local t = line:match("^%s*(.-)%s*$")
    if t ~= "" and t:sub(1, 1) ~= "#" then
        local norm = t:gsub("\\", "/")
        if norm:match("^Data/ChronoNav/Map[01]/") then
            load(norm)
        end
    end
end

-- Collect unique static transit hub coordinates per continent (Map 0 & 1)
local hubsByMap = { [0] = {}, [1] = {} }
local seenHub = {}
local function addHub(pos, kind)
    if not pos then return end
    local w = net:ToWorldPos(pos)
    if not w or type(w.x) ~= "number" or type(w.y) ~= "number" then return end
    local inst = w.instanceID
    if inst ~= 0 and inst ~= 1 then return end
    local hk = inst .. ":" .. math.floor(w.x / 12 + 0.5) .. "," .. math.floor(w.y / 12 + 0.5) .. "," .. (w.z and math.floor(w.z / 20 + 0.5) or 0)
    local prev = seenHub[hk]
    if prev then
        if kind ~= "fp" then prev.kind = kind end
        return
    end
    local rec = { instanceID = inst, x = w.x, y = w.y, z = w.z, kind = kind or "transport" }
    seenHub[hk] = rec
    local arr = hubsByMap[inst]
    arr[#arr + 1] = rec
end

for _, node in pairs(net.FLIGHT_NODES or {}) do
    if node then addHub(node, "fp") end
end
for _, tr in ipairs(net.TRANSPORTS or {}) do
    if tr then
        if tr.from then addHub(tr.from, tr.kind or "transport") end
        if tr.to then addHub(tr.to, tr.kind or "transport") end
    end
end
for mapId, list in pairs(cn.Lifts or {}) do
    for _, lf in ipairs(list) do
        addHub({ instanceID = mapId, x = lf.from.x, y = lf.from.y, z = lf.from.z }, "lift")
        addHub({ instanceID = mapId, x = lf.to.x, y = lf.to.y, z = lf.to.z }, "lift")
    end
end

-- Style specs covering Direct, Balanced, Roads, Aquatic Form, Water Walking
local STYLE_SPECS = {
    { tag = "1N", opts = { pathSafety = 0.5 } },
    { tag = "2N", opts = { pathSafety = 1.0 } },
    { tag = "3N", opts = { pathSafety = 0.0 } },
    { tag = "1A", opts = { pathSafety = 0.5, hasAquaticForm = true } },
    { tag = "4W", opts = { pathSafety = 0.5, waterWalking = true } },
}

-- 1. Bake static hub-to-hub macro pair distances (matches BuildTransitGraph 3C caps + lift pairs)
local pairsOut = {}
local pairCount = 0
local pairKeys = {}

local function recordPair(inst, a, b, spec)
    local key = cn._MakeMacroPairKey(inst, spec.opts, a, b)
    if not key or pairsOut[key] ~= nil then return end
    local d, meta = cn.EstimateDistance(inst, a, b, spec.opts)
    if d == false then
        pairsOut[key] = false
        pairKeys[#pairKeys + 1] = key
        pairCount = pairCount + 1
    elseif type(d) == "number" and d >= 0 then
        local g = (meta and type(meta.geomYards) == "number") and meta.geomYards or d
        pairsOut[key] = { round1(d), round1(g) }
        pairKeys[#pairKeys + 1] = key
        pairCount = pairCount + 1
    end
end

local t0 = os.clock()
for _, inst in ipairs({ 0, 1 }) do
    local hubs = hubsByMap[inst]
    print(string.format("Baking Map %d: %d unique transit hubs...", inst, #hubs))
    for i = 1, #hubs - 1 do
        local a = hubs[i]
        for j = i + 1, #hubs do
            local b = hubs[j]
            local cap = (a.kind == "fp" and b.kind == "fp") and 2600 or 3600
            local dx, dy = a.x - b.x, a.y - b.y
            if dx * dx + dy * dy <= cap * cap then
                for _, spec in ipairs(STYLE_SPECS) do
                    recordPair(inst, a, b, spec)
                end
            end
        end
    end
    for _, lf in ipairs(cn.Lifts[inst] or {}) do
        local a = { instanceID = inst, x = lf.from.x, y = lf.from.y, z = lf.from.z }
        local b = { instanceID = inst, x = lf.to.x, y = lf.to.y, z = lf.to.z }
        for _, spec in ipairs(STYLE_SPECS) do
            recordPair(inst, a, b, spec)
        end
    end
end

-- 2. Bake exact endpoint-to-portal vectors for every hub & lift endpoint on the 13 EXACT_CONNECT_TILES
local epOut = {}
local epKeys = {}
local epCount = 0

for _, inst in ipairs({ 0, 1 }) do
    for _, h in ipairs(hubsByMap[inst]) do
        local tx, ty = cn.WorldToTile(h.x, h.y)
        if cn._IsExactConnectTile(inst, tx, ty) then
            for styleIdx = 1, 4 do
                local ek = cn._MakeMacroEpKey(inst, tx, ty, styleIdx, h.x, h.y, h.z)
                if ek and epOut[ek] == nil then
                    local vec = cn.BakeEndpointPortals(inst, tx, ty, h.x, h.y, h.z, styleIdx)
                    if vec and next(vec) then
                        local pids = {}
                        for pid in pairs(vec) do pids[#pids + 1] = pid end
                        table.sort(pids)
                        local flat = {}
                        for _, pid in ipairs(pids) do
                            flat[#flat + 1] = tostring(pid)
                            flat[#flat + 1] = string.format("%.1f", vec[pid])
                        end
                        epOut[ek] = flat
                        epKeys[#epKeys + 1] = ek
                        epCount = epCount + 1
                    end
                end
            end
        end
    end
end

table.sort(pairKeys)
table.sort(epKeys)

-- Emit chunked pure-Lua-5.1 file (safe against constant limits)
local lines = {}
lines[#lines + 1] = "-- AUTO-GENERATED OFFLINE BY tools/chrononav/build_macro_hub_table.lua. DO NOT EDIT BY HAND."
lines[#lines + 1] = "-- Pre-baked static CNH1 hub-to-hub distances & exact walled-city/lift portal vectors."
lines[#lines + 1] = "local p, ep = {}, {}"

local CHUNK = 500
for i = 1, #pairKeys, CHUNK do
    lines[#lines + 1] = ";(function()"
    for j = i, math.min(#pairKeys, i + CHUNK - 1) do
        local k = pairKeys[j]
        local v = pairsOut[k]
        if v == false then
            lines[#lines + 1] = string.format("p[%q]=false", k)
        else
            lines[#lines + 1] = string.format("p[%q]={%.1f,%.1f}", k, v[1], v[2])
        end
    end
    lines[#lines + 1] = "end)()"
end

for i = 1, #epKeys, 200 do
    lines[#lines + 1] = ";(function()"
    for j = i, math.min(#epKeys, i + 200 - 1) do
        local k = epKeys[j]
        lines[#lines + 1] = string.format("ep[%q]={%s}", k, table.concat(epOut[k], ","))
    end
    lines[#lines + 1] = "end)()"
end

lines[#lines + 1] = "ChronoNavMacroHubs = { version = 1, pairs = p, ep = ep }"

local outPath = "Data/ChronoNav/MacroHubTable.lua"
local f = assert(io.open(outPath, "w"))
local content = table.concat(lines, "\n") .. "\n"
f:write(content)
f:close()

print(string.format("Wrote %s: %d pairs, %d ep vectors, %.1f KB in %.2fs",
    outPath, pairCount, epCount, #content / 1024, os.clock() - t0))
