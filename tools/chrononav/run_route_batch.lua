-- Batch POI dumper and ChronoNav.Route runner for automated 3D indoor/outdoor validation.
-- Usage (run from ChronoRoute addon root):
--   lua.exe tools/chrononav/run_route_batch.lua --dump-pois <out_tsv>
--   lua.exe tools/chrononav/run_route_batch.lua --run-routes <in_tsv> <out_tsv>

_G.ChronoRoute = {
    VERSION = "validator",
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
    PrebuiltGraphs = {},
    IsSafeNumber = function(v)
        return type(v) == "number" and v == v and v > -math.huge and v < math.huge
    end,
}
_G.ChronoNavData = {}
_G.ChronoNavMacroHubs = nil
_G.strmatch = string.match
_G.strfind = string.find
_G.strsub = string.sub
_G.strbyte = string.byte
_G.strchar = string.char
_G.strlen = string.len
_G.strgsub = string.gsub
_G.tinsert = table.insert
_G.tremove = table.remove
_G.tconcat = table.concat
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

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

local cn = _G.ChronoRoute.ChronoNav or _G.ChronoNav
local net = _G.ChronoRoute.Navigation.TravelNetwork
local libDef = _G.LibStub("LibDeflate")
assert(cn and net and libDef, "Required modules failed to load")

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

local ZONE_CATEGORY = {
    -- Night Elf (Map 1)
    [1438] = "NightElf_OpenPlan",
    [1457] = "NightElf_OpenPlan",
    [1439] = "NightElf_OpenPlan",
    [1440] = "NightElf_OpenPlan",
    -- Human (Map 0)
    [1429] = "Human_Buildings",
    [1453] = "Human_Buildings",
    [1436] = "Human_Buildings",
    [1433] = "Human_Buildings",
    [1431] = "Human_Buildings",
    -- Dwarf/Gnome (Map 0)
    [1426] = "Dwarf_Cavern",
    [1455] = "Dwarf_Cavern",
    -- Undead (Map 0)
    [1420] = "Undead_Structures",
    [1458] = "Undead_Structures",
    -- Orc/Troll (Map 1)
    [1411] = "Orc_Troll",
    [1454] = "Orc_Troll",
    -- Tauren (Map 1)
    [1412] = "Tauren",
    [1456] = "Tauren",
}

local function sanitize(s)
    if s == nil then return "" end
    return tostring(s):gsub("[\t\r\n]", " ")
end

local function dumpPois(outPath)
    load("Data/Graph_Forever.lua")
    load("Automation/ClassTrainerRouting.lua")
    load("Automation/VendorRouting.lua")

    local out = assert(io.open(outPath, "w"))
    out:write("id\tcategory\tlabel\tmapId\tuiMapID\ttx\tty\twx\twy\thintZ\n")

    local buckets = {}
    local count = 0
    local function addPoi(id, category, label, uiMapID, mx, my, hintZ)
        local cat = ZONE_CATEGORY[uiMapID]
        if not cat then return end
        if type(mx) ~= "number" or type(my) ~= "number" then return end
        if mx < 0 or mx > 100 or my < 0 or my > 100 then return end
        local w = net:ToWorldPos({ uiMapID = uiMapID, mapX = mx, mapY = my, x = mx, y = my, coordSpace = "map" })
        if not w or (w.instanceID ~= 0 and w.instanceID ~= 1) then return end
        if type(w.x) ~= "number" or type(w.y) ~= "number" then return end
        -- Deduplicate within ~6 yd per map
        local mapId = w.instanceID
        local bx = math.floor(w.x / 6)
        local by = math.floor(w.y / 6)
        local key = mapId .. ":" .. bx .. ":" .. by
        if buckets[key] then return end
        -- Check immediate neighbors too so adjacent cells don't emit duplicates
        for dx = -1, 1 do
            for dy = -1, 1 do
                local prev = buckets[mapId .. ":" .. (bx + dx) .. ":" .. (by + dy)]
                if prev then
                    local ox, oy = w.x - prev[1], w.y - prev[2]
                    if ox * ox + oy * oy < 36 then return end
                end
            end
        end
        buckets[key] = { w.x, w.y }
        local tx, ty = cn.WorldToTile(w.x, w.y)
        local zStr = (type(hintZ) == "number") and string.format("%.2f", hintZ) or ((type(w.z) == "number") and string.format("%.2f", w.z) or "nil")
        out:write(string.format("%s\t%s\t%s\t%d\t%d\t%d\t%d\t%.2f\t%.2f\t%s\n",
            sanitize(id), category or cat, sanitize(label), mapId, uiMapID, tx, ty, w.x, w.y, zStr))
        count = count + 1
    end

    -- 1. Class Trainers (high probability of being inside iconic buildings/pavilions/caverns!)
    local ctr = _G.ChronoRoute.Automation.ClassTrainerRouting
    for cls, list in pairs((ctr and ctr.TRAINERS_BY_CLASS) or {}) do
        for _, t in ipairs(list) do
            if t.mapID and ZONE_CATEGORY[t.mapID] then
                addPoi("trainer:" .. tostring(t.npcID), ZONE_CATEGORY[t.mapID],
                    cls .. " Trainer: " .. tostring(t.name) .. " (" .. tostring(t.zoneName) .. ")",
                    t.mapID, t.x, t.y, t.z)
            end
        end
    end

    -- 2. Vendors & Bankers
    local vr = _G.ChronoRoute.Automation.VendorRouting
    for _, v in ipairs((vr and vr.FALLBACK_VENDORS) or {}) do
        if v.mapID and ZONE_CATEGORY[v.mapID] then
            addPoi("vendor:" .. tostring(v.npcID), ZONE_CATEGORY[v.mapID],
                "Vendor: " .. tostring(v.name) .. " (" .. tostring(v.mapName) .. ")",
                v.mapID, v.x, v.y, v.z)
        end
    end
    for _, b in ipairs((vr and vr.FALLBACK_BANKERS) or {}) do
        if b.mapID and ZONE_CATEGORY[b.mapID] then
            addPoi("bank:" .. tostring(b.npcID), ZONE_CATEGORY[b.mapID],
                "Banker: " .. tostring(b.name) .. " (" .. tostring(b.mapName) .. ")",
                b.mapID, b.x, b.y, b.z)
        end
    end

    -- 3. Prebuilt Forever quest givers, turn-ins, and objectives
    local pg = _G.ChronoRoute.PrebuiltGraphs and _G.ChronoRoute.PrebuiltGraphs.forever
    if pg and pg.quests then
        local qids = {}
        for qid in pairs(pg.quests) do qids[#qids + 1] = qid end
        table.sort(qids)
        for _, qid in ipairs(qids) do
            local q = pg.quests[qid]
            if q and not q.d then
                local qName = tostring(q.n or ("Q" .. qid))
                if q.st then
                    for i, loc in ipairs(q.st) do
                        if loc.m and ZONE_CATEGORY[loc.m] then
                            addPoi("qst:" .. qid .. ":" .. i, ZONE_CATEGORY[loc.m],
                                "QG: " .. qName .. " (npc " .. tostring(loc.id) .. ")",
                                loc.m, loc.x, loc.y, nil)
                        end
                    end
                end
                if q.fn then
                    for i, loc in ipairs(q.fn) do
                        if loc.m and ZONE_CATEGORY[loc.m] then
                            addPoi("qfn:" .. qid .. ":" .. i, ZONE_CATEGORY[loc.m],
                                "TI: " .. qName .. " (npc " .. tostring(loc.id) .. ")",
                                loc.m, loc.x, loc.y, nil)
                        end
                    end
                end
                if q.ob then
                    for oi, ob in ipairs(q.ob) do
                        if ob.l then
                            for li, loc in ipairs(ob.l) do
                                if loc.m and ZONE_CATEGORY[loc.m] then
                                    addPoi("qob:" .. qid .. ":" .. oi .. ":" .. li, ZONE_CATEGORY[loc.m],
                                        "OBJ(" .. tostring(ob.k) .. "): " .. qName .. " (" .. tostring(loc.id) .. ")",
                                        loc.m, loc.x, loc.y, nil)
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    out:close()
    print("Dumped " .. count .. " deduplicated POIs to " .. outPath)
end

local function loadNeededMapChunks(neededByMap)
    local toc = assert(io.open("ChronoRoute.toc", "r"))
    local paths = {}
    for line in toc:lines() do
        local p = line:match("^%s*(Data\\ChronoNav\\Map(%d+)\\Tiles_%d+_%d+%.lua)%s*$")
        if p then
            local mStr = line:match("Data\\ChronoNav\\Map(%d+)\\")
            local mId = tonumber(mStr)
            if neededByMap[mId] and next(neededByMap[mId]) then
                paths[#paths + 1] = { mapId = mId, path = (p:gsub("\\", "/")) }
            end
        end
    end
    toc:close()

    for mapId, keys in pairs(neededByMap) do
        if next(keys) then
            local hp = "Data/ChronoNav/Map" .. mapId .. "/Hierarchy_" .. mapId .. ".lua"
            local fn, err = loadfile(hp)
            if fn then fn() else print("WARN: could not load " .. hp .. ": " .. tostring(err)) end
        end
    end

    local loaded = 0
    for _, item in ipairs(paths) do
        local needed = neededByMap[item.mapId]
        local rem = false
        local tRoot = _G.ChronoNavData and _G.ChronoNavData[item.mapId] and _G.ChronoNavData[item.mapId].tiles
        for k in pairs(needed) do
            if not (tRoot and tRoot[k]) then
                rem = true
                break
            end
        end
        if rem then
            assert(loadfile(item.path))()
            loaded = loaded + 1
        end
    end
    print("Loaded " .. loaded .. " ChronoNav tile chunk(s)")
end

local function parseNumOrNil(s)
    if not s or s == "" or s == "nil" then return nil end
    return tonumber(s)
end

local function parseBoolOrNil(s)
    if s == "true" then return true end
    if s == "false" then return false end
    return nil
end

local function runRoutes(inPath, outPath)
    local cases = {}
    local neededByMap = {}
    local f = assert(io.open(inPath, "r"))
    local header = true
    for line in f:lines() do
        if header then
            header = false
        elseif line ~= "" then
            local parts = {}
            for tok in (line .. "\t"):gmatch("([^\t]*)\t") do parts[#parts + 1] = tok end
            local caseId = parts[1]
            local mapId = tonumber(parts[2])
            local sx, sy, sz = tonumber(parts[3]), tonumber(parts[4]), parseNumOrNil(parts[5])
            local sInd = parseBoolOrNil(parts[6])
            local gx, gy, gz = tonumber(parts[7]), tonumber(parts[8]), parseNumOrNil(parts[9])
            if caseId and mapId and sx and sy and gx and gy then
                cases[#cases + 1] = {
                    id = caseId, mapId = mapId,
                    sx = sx, sy = sy, sz = sz, sInd = sInd,
                    gx = gx, gy = gy, gz = gz,
                }
                neededByMap[mapId] = neededByMap[mapId] or {}
                local ftx, fty = cn.WorldToTile(sx, sy)
                local ttx, tty = cn.WorldToTile(gx, gy)
                neededByMap[mapId][ftx .. "_" .. fty] = true
                neededByMap[mapId][ttx .. "_" .. tty] = true
                -- Include 1-tile ring around endpoints in case a building/cave straddles an ADT seam
                for dx = -1, 1 do
                    for dy = -1, 1 do
                        neededByMap[mapId][(ftx + dx) .. "_" .. (fty + dy)] = true
                        neededByMap[mapId][(ttx + dx) .. "_" .. (tty + dy)] = true
                    end
                end
            end
        end
    end
    f:close()

    loadNeededMapChunks(neededByMap)

    local out = assert(io.open(outPath, "w"))
    out:write("caseId\tstate\tyards\tnPts\tptsEncoded\n")
    local t0 = os.clock()
    for i = 1, #cases do
        local c = cases[i]
        local from = { x = c.sx, y = c.sy, z = c.sz, indoors = c.sInd }
        local to = { x = c.gx, y = c.gy, z = c.gz }
        local r = cn.Route(c.mapId, from, to, { pathSafety = 0.5 })
        local state = (r and r.state) or "nil"
        local yards = (r and type(r.yards) == "number") and r.yards or -1
        local pts = (r and r.path) or {}
        local enc = {}
        for pi = 1, #pts do
            local p = pts[pi]
            enc[#enc + 1] = string.format("%.2f,%.2f,%.2f,%s", p.x or 0, p.y or 0, p.z or 0, tostring(p.mode or "walk"))
        end
        out:write(string.format("%s\t%s\t%.2f\t%d\t%s\n", c.id, state, yards, #pts, table.concat(enc, ";")))
    end
    out:close()
    print(string.format("Ran %d routes in %.2fs -> %s", #cases, os.clock() - t0, outPath))
end

local mode = arg[1]
if mode == "--dump-pois" then
    assert(arg[2], "Missing output TSV path")
    dumpPois(arg[2])
elseif mode == "--run-routes" then
    assert(arg[2] and arg[3], "Missing input/output TSV paths")
    runRoutes(arg[2], arg[3])
else
    error("Unknown mode: " .. tostring(mode))
end
