// Head-to-head pure Lua 5.1 A/B benchmark: ChronoNav (CNV3+CNH1) vs LibAPRNavigation-1.0 (ForeverBase)
// Runs BOTH engines unmodified inside D:\Games\World of Warcraft\_addon_manager\tools\lua\lua.exe
// using a two-pass Node zlib bridge:
//   Pass 1 (Discovery, untimed): Records & inflates every zlib blob requested by either engine.
//   Pass 2 (Timed, pure Lua 5.1, zero I/O/subprocess): Preloads exact inflated bytes into an
//          in-memory table keyed by (length + FNV-1a), then benchmarks cold ms, warm ms, GC KB,
//          path length, waypoint count, and captures exact (x, y) polylines for the HTML dashboard.

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ADDON_ROOT = path.resolve(__dirname, "..", "..");
const LUA_EXE = "D:/Games/World of Warcraft/_addon_manager/tools/lua/lua.exe";
const TMP_DIR = path.join(__dirname, "out", "bench_tmp");

fs.mkdirSync(TMP_DIR, { recursive: true });

// 8 real benchmark routes across Eastern Kingdoms (0), Kalimdor (1), and Zephras Isle (2991)
const ROUTES = [
    {
        id: "gs_sw",
        name: "Goldshire -> Stormwind Trade",
        map: 0,
        from: { x: -9465, y: 62, z: 56 },
        to: { x: -8832, y: 625, z: 94 },
    },
    {
        id: "sw_keep",
        name: "Stormwind Trade -> Keep Throne",
        map: 0,
        from: { x: -8832, y: 625, z: 94 },
        to: { x: -8450, y: 330, z: 121.3 },
    },
    {
        id: "gs_inn",
        name: "Goldshire -> Lion's Pride Inn",
        map: 0,
        from: { x: -9465, y: 62, z: 56 },
        to: { x: -9464, y: 16, z: 57 },
    },
    {
        id: "gs_lake",
        name: "Goldshire -> Lakeshire (Redridge)",
        map: 0,
        from: { x: -9465, y: 62, z: 56 },
        to: { x: -9225, y: -2133.3, z: 64.1 },
    },
    {
        id: "sw_if",
        name: "SW Trade -> Ironforge Gates",
        map: 0,
        from: { x: -8832, y: 625, z: 94 },
        to: { x: -4800, y: -1033.3, z: 439.4 },
    },
    {
        id: "org_xr",
        name: "Orgrimmar -> Crossroads",
        map: 1,
        from: { x: 1580, y: -4410, z: 8 },
        to: { x: -440, y: -2650, z: null },
    },
    {
        id: "org_ev",
        name: "Orgrimmar -> Everlook",
        map: 1,
        from: { x: 1580, y: -4410, z: 8 },
        to: { x: 6720, y: -4650, z: null },
    },
    {
        id: "zeph_cross",
        name: "Map 2991: Cross-Island Zephras",
        map: 2991,
        from: { x: 3733.3, y: 2151.7, z: 958.6 },
        to: { x: 1960.1, y: 533.3, z: 641.9 },
    },
];

// Write tiny helper script for Lua Pass-1 cache misses
const INFLATE_HELPER = path.join(TMP_DIR, "inflate_one.mjs");
fs.writeFileSync(
    INFLATE_HELPER,
    `
import fs from "node:fs";
import zlib from "node:zlib";
const mode = process.argv[2];
const inPath = process.argv[3];
const outPath = process.argv[4];
const raw = fs.readFileSync(inPath);
const bin = mode === "b64" ? Buffer.from(raw.toString("ascii"), "base64") : raw;
const out = zlib.inflateSync(bin);
fs.writeFileSync(outPath, out);
`
);

// Helper to build a Lua list of files inside a directory matching a regex
function listLuaFiles(dir, re) {
    if (!fs.existsSync(dir)) return [];
    return fs
        .readdirSync(dir)
        .filter((f) => re.test(f))
        .sort()
        .map((f) => path.join(dir, f).replace(/\\/g, "/"));
}

const aprRoot = path.join(ADDON_ROOT, "Libs/LibAPRNavigation-1.0").replace(/\\/g, "/");
const aprNavRoot = path.join(ADDON_ROOT, "Libs/LibAPRNavigation-1.0/Data/forever/Terrain/Nav");
const cnDataRoot = path.join(ADDON_ROOT, "Data/ChronoNav");

function getAprFilesForMap(mapId) {
    const dir = path.join(aprNavRoot, `Nav${mapId}`);
    return [
        `${aprRoot}/Data/forever/Terrain/Nav/RecordedFloorHints.lua`,
        ...listLuaFiles(dir, /^Nav\d+\.lua$/),
        ...listLuaFiles(dir, /^Pages\d+_\d+\.lua$/),
        ...listLuaFiles(dir, /^Region\d+_\d+\.lua$/),
    ];
}

function getCnFilesForMap(mapId) {
    const dir = path.join(cnDataRoot, `Map${mapId}`);
    return [
        ...listLuaFiles(dir, /^Hierarchy_\d+\.lua$/),
        ...listLuaFiles(dir, /^Tiles_\d+_\d+\.lua$/),
    ];
}

function buildCommonHeader(mapId, tmpPrefix, isDiscover) {
    const addonFwd = ADDON_ROOT.replace(/\\/g, "/");
    const tmpFwd = TMP_DIR.replace(/\\/g, "/");
    const helperFwd = INFLATE_HELPER.replace(/\\/g, "/");
    return `
-- Minimal WoW API shims for pure Lua 5.1 offline benchmarking
_G.Enum = { CompressionMethod = { Zlib = 1, Deflate = 0 } }
_G.InCombatLockdown = function() return false end
_G.GetTime = os.clock
_G.debugprofilestop = function() return os.clock() * 1000 end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.strmatch = string.match
_G.strfind = string.find
_G.strsub = string.sub
_G.strbyte = string.byte
_G.strchar = string.char
_G.format = string.format
_G.tinsert = table.insert
_G.tremove = table.remove
_G.strsplit = function(sep, str, max)
    local out = {}
    local start = 1
    while true do
        local s, e = string.find(str, sep, start, true)
        if not s or (max and #out + 1 >= max) then
            out[#out + 1] = string.sub(str, start)
            break
        end
        out[#out + 1] = string.sub(str, start, s - 1)
        start = e + 1
    end
    return unpack(out)
end

local _b64cache = {}
local _rawcache = {}
local _keySeq = 0
local _manifest = ${isDiscover ? `assert(io.open("${tmpFwd}/${tmpPrefix}_manifest.txt", "w"))` : "nil"}

-- Fast pure-Lua 5.1 string key (length + sampled bytes + rolling hash) to avoid hashing megabytes
local function blobKey(s)
    local len = #s
    local h1, h2 = 2166136261, 5381
    local step = 1
    if len > 256 then step = math.floor(len / 64) end
    for i = 1, len, step do
        local b = string.byte(s, i)
        h1 = (h1 * 16777619 + b) % 4294967296
        h2 = (h2 * 33 + b) % 4294967296
    end
    return len .. "_" .. h1 .. "_" .. h2
end

local function readAll(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local d = f:read("*a")
    f:close()
    return d
end

local function writeAll(p, d)
    local f = assert(io.open(p, "wb"))
    f:write(d)
    f:close()
end

local function inflateViaNode(mode, s)
    local k = blobKey(s)
    local out = _rawcache[k]
    if out ~= nil then return out end
    local inPath = "${tmpFwd}/${tmpPrefix}_in_" .. k .. ".bin"
    local outPath = "${tmpFwd}/${tmpPrefix}_out_" .. k .. ".bin"
    out = readAll(outPath)
    if out ~= nil then
        _rawcache[k] = out
        if _manifest then _manifest:write(k .. "\\n") _manifest:flush() end
        return out
    end
    writeAll(inPath, s)
    local cmd = string.format('node "%s" %s "%s" "%s"', "${helperFwd}", mode, inPath, outPath)
    local ok = os.execute(cmd)
    if ok ~= 0 and ok ~= true then
        error("node inflate failed for " .. mode .. " key=" .. k)
    end
    out = readAll(outPath)
    if not out then error("missing inflated output " .. outPath) end
    _rawcache[k] = out
    if _manifest then _manifest:write(k .. "\\n") _manifest:flush() end
    return out
end

-- Preload table hook for Pass 2 (zero I/O during timing)
local function preloadManifest(mpath)
    local f = io.open(mpath, "r")
    if not f then return 0 end
    local n = 0
    for line in f:lines() do
        local k = line:match("^%s*(%S+)%s*$")
        if k and _rawcache[k] == nil then
            local data = readAll("${tmpFwd}/${tmpPrefix}_out_" .. k .. ".bin")
            if data then _rawcache[k] = data n = n + 1 end
        end
    end
    f:close()
    return n
end

_G.C_EncodingUtil = {
    DecodeBase64 = function(s)
        if type(s) ~= "string" then return nil end
        return { __b64 = s }
    end,
    DecompressString = function(data, method)
        if type(data) == "table" and data.__b64 then
            local k = blobKey(data.__b64)
            local cached = _rawcache[k]
            if cached ~= nil then return cached end
            return inflateViaNode("b64", data.__b64)
        elseif type(data) == "string" then
            local k = blobKey(data)
            local cached = _rawcache[k]
            if cached ~= nil then return cached end
            return inflateViaNode("raw", data)
        end
        return nil
    end,
}

-- Load LibStub
dofile("${addonFwd}/Libs/LibStub/LibStub.lua")
`;
}

function escapeLuaJson(obj) {
    // Simple Lua table serializer for route definitions
    return JSON.stringify(obj);
}

function buildRoutesLua(routes) {
    const lines = ["local ROUTES = {"];
    for (const r of routes) {
        const fz = r.from.z === null ? "nil" : String(r.from.z);
        const tz = r.to.z === null ? "nil" : String(r.to.z);
        lines.push(
            `  { id="${r.id}", name=${JSON.stringify(r.name)}, map=${r.map}, ` +
                `from={ instanceID=${r.map}, x=${r.from.x}, y=${r.from.y}, z=${fz} }, ` +
                `to={ instanceID=${r.map}, x=${r.to.x}, y=${r.to.y}, z=${tz} } },`
        );
    }
    lines.push("}");
    return lines.join("\n");
}

function buildAprLoader(mapId) {
    const files = getAprFilesForMap(mapId);
    const lines = [
        `-- Load LibAPRNavigation-1.0 Forever Terrain stack`,
        `dofile("${aprRoot}/Core.lua")`,
        `dofile("${aprRoot}/Terrain/Namespace.lua")`,
        `dofile("${aprRoot}/Terrain/Costs.lua")`,
        `dofile("${aprRoot}/Terrain/PathGrid.lua")`,
        `dofile("${aprRoot}/Terrain/Buildings.lua")`,
        `dofile("${aprRoot}/Terrain/Path.lua")`,
        `dofile("${aprRoot}/Terrain/Partitions.lua")`,
        `dofile("${aprRoot}/Terrain/ForeverBaseData.lua")`,
        `dofile("${aprRoot}/Terrain/ForeverBaseDetail.lua")`,
        `dofile("${aprRoot}/Terrain/ForeverBase.lua")`,
    ];
    for (const f of files) {
        lines.push(`dofile("${f}")`);
    }
    return lines.join("\n");
}

function buildCnLoader(mapId) {
    const addonFwd = ADDON_ROOT.replace(/\\/g, "/");
    const files = getCnFilesForMap(mapId);
    const lines = [
        `-- Load ChronoNav pure Lua 5.1 engine & data`,
        `local CR = {}`,
        `_G.ChronoRoute = CR`,
        `assert(loadfile("${addonFwd}/Libs/ChronoNav/Decoder.lua"))("ChronoRoute", CR)`,
        `assert(loadfile("${addonFwd}/Libs/ChronoNav/Engine.lua"))("ChronoRoute", CR)`,
        `local ChronoNav = CR.ChronoNav`,
        `ChronoNav._DecompressBase64Zlib = function(b64)`,
        `    return _G.C_EncodingUtil.DecompressString(_G.C_EncodingUtil.DecodeBase64(b64), 1)`,
        `end`,
    ];
    for (const f of files) {
        lines.push(`dofile("${f}")`);
    }
    return lines.join("\n");
}

function runLuaEngine(engine, mapId, routes) {
    const prefix = `${engine}_m${mapId}`;
    const discoverScript = path.join(TMP_DIR, `${prefix}_discover.lua`);
    const benchScript = path.join(TMP_DIR, `${prefix}_bench.lua`);
    const outJsonPath = path.join(TMP_DIR, `${prefix}_out.json`).replace(/\\/g, "/");
    const manifestPath = path.join(TMP_DIR, `${prefix}_manifest.txt`).replace(/\\/g, "/");

    const loader = engine === "apr" ? buildAprLoader(mapId) : buildCnLoader(mapId);
    const callCode =
        engine === "apr"
            ? `local ENG = LibStub("LibAPRNavigation-1.0").ForeverNavigation`
            : `local ENG = _G.ChronoNav`;
    const clearCode =
        engine === "apr"
            ? `if ENG.Data and ENG.Data.State then
                   local st = ENG.Data.State(${mapId})
                   if st then st.regions={} st.grids={} st.graphs={} st.details={} st.spawns={} st.zones={} end
               end`
            : `ENG.ClearCache()`;

    const runnerBody = (isDiscover) => `
${buildCommonHeader(mapId, prefix, isDiscover)}
${loader}
${callCode}
${buildRoutesLua(routes)}

${isDiscover ? "" : `local _preloaded = preloadManifest("${manifestPath}")`}

local function polyLen(pts)
    if type(pts) ~= "table" or #pts < 2 then return 0 end
    local d = 0
    for i = 2, #pts do
        local a, b = pts[i-1], pts[i]
        local dx = (b.x or 0) - (a.x or 0)
        local dy = (b.y or 0) - (a.y or 0)
        local dz = (b.z or 0) - (a.z or 0)
        d = d + math.sqrt(dx*dx + dy*dy + dz*dz)
    end
    return d
end

local function samplePoly(pts, maxN)
    if type(pts) ~= "table" or #pts == 0 then return "[]" end
    local n = #pts
    local out = {}
    if n <= maxN then
        for i = 1, n do
            out[#out+1] = string.format("[%.1f,%.1f]", pts[i].x or 0, pts[i].y or 0)
        end
    else
        for k = 0, maxN - 1 do
            local idx = 1 + math.floor(k * (n - 1) / (maxN - 1) + 0.5)
            out[#out+1] = string.format("[%.1f,%.1f]", pts[idx].x or 0, pts[idx].y or 0)
        end
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function noopWork() end

local results = {}
for _, r in ipairs(ROUTES) do
    -- Clear caches before cold run
    ${clearCode}
    collectgarbage("collect")
    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    local ok, res = pcall(ENG.Route, r.map, r.from, r.to, { style = "balanced" }, noopWork)
    local coldMs = (os.clock() - t0) * 1000
    local memAfter = collectgarbage("count")
    local gcKb = math.max(0, memAfter - memBefore)

    local pts = nil
    local meta = nil
    if ok and type(res) == "table" then
        if type(res.path) == "table" then
            pts = res.path
            meta = res
        elseif type(res.points) == "table" then
            pts = res.points
            meta = res
        elseif #res >= 2 then
            pts = res
        else
            meta = res
        end
    end

    local warmMs = 0
    if ok and type(pts) == "table" and #pts >= 2 then
        local t1 = os.clock()
        pcall(ENG.Route, r.map, r.from, r.to, { style = "balanced" }, noopWork)
        warmMs = (os.clock() - t1) * 1000
    end

    local errStr = (not ok) and tostring(res) or ""
    local okFlag = ok and type(pts) == "table" and #pts >= 2
    local wp = okFlag and #pts or 0
    local len = okFlag and polyLen(pts) or 0
    local exp = 0
    local pExp = 0
    if type(meta) == "table" and type(meta.stats) == "table" then
        exp = (meta.stats.localExp or 0) + (meta.stats.expansions or 0)
        pExp = meta.stats.portalExp or 0
    elseif type(meta) == "table" then
        exp = meta.expansions or 0
        pExp = meta.portalExp or 0
    end
    local reason = ""
    if not okFlag and type(meta) == "table" then
        reason = tostring(meta.state or "tbl") .. (meta.reason and (":" .. tostring(meta.reason)) or "")
    elseif not okFlag and ok then
        reason = "ret=" .. tostring(res)
    end
    if errStr ~= "" then reason = errStr end

    results[#results+1] = string.format(
        '{"id":"%s","ok":%s,"coldMs":%.3f,"warmMs":%.3f,"gcKb":%.1f,"waypoints":%d,"length":%.1f,"expansions":%d,"portalExp":%d,"reason":%q,"pts":%s}',
        r.id, okFlag and "true" or "false", coldMs, warmMs, gcKb, wp, len, exp, pExp, reason,
        okFlag and samplePoly(pts, 120) or "[]"
    )
end

if _manifest then _manifest:close() end
local outF = assert(io.open("${outJsonPath}", "w"))
outF:write("[" .. table.concat(results, ",\\n") .. "]\\n")
outF:close()
`;

    fs.writeFileSync(discoverScript, runnerBody(true));
    execFileSync(LUA_EXE, [discoverScript], { stdio: "inherit", maxBuffer: 50 * 1024 * 1024 });

    fs.writeFileSync(benchScript, runnerBody(false));
    execFileSync(LUA_EXE, [benchScript], { stdio: "inherit", maxBuffer: 50 * 1024 * 1024 });

    return JSON.parse(fs.readFileSync(outJsonPath, "utf8"));
}

// Group routes by mapId so each map's Lua files load only once per engine
const byMap = new Map();
for (const r of ROUTES) {
    if (!byMap.has(r.map)) byMap.set(r.map, []);
    byMap.get(r.map).push(r);
}

console.log("=== Pure Lua 5.1 A/B Benchmark: ChronoNav vs LibAPRNavigation-1.0 ===");
console.log(`Lua Runner: ${LUA_EXE}\n`);

const summary = [];
const cnById = {};
const aprById = {};

for (const [mapId, mRoutes] of byMap) {
    console.log(`--- Map ${mapId} (${mRoutes.length} routes) ---`);
    let cnRes = [];
    let aprRes = [];
    try {
        console.log(`  Running ChronoNav...`);
        cnRes = runLuaEngine("chrononav", mapId, mRoutes);
        for (const x of cnRes) cnById[x.id] = x;
    } catch (e) {
        console.error(`  ChronoNav Map ${mapId} error:`, e.message);
    }
    try {
        console.log(`  Running LibAPRNavigation-1.0...`);
        aprRes = runLuaEngine("apr", mapId, mRoutes);
        for (const x of aprRes) aprById[x.id] = x;
    } catch (e) {
        console.error(`  APR Map ${mapId} error:`, e.message);
    }
}

console.log("\n=== Head-to-Head Results (Lua 5.1) ===");
console.log(
    "Route".padEnd(32) +
        " | CN Cold".padStart(10) +
        " | CN Warm".padStart(10) +
        " | APR Cold".padStart(11) +
        " | Speedup".padStart(9) +
        " | CN Len".padStart(9) +
        " | APR Len".padStart(9) +
        " | CN WP".padStart(7) +
        " | APR WP".padStart(7) +
        " | CN GC".padStart(9) +
        " | APR GC".padStart(9)
);
console.log("-".repeat(138));

for (const r of ROUTES) {
    const c = cnById[r.id] || { ok: false, reason: "no_run" };
    const a = aprById[r.id] || { ok: false, reason: "no_run" };
    const spd = c.ok && a.ok && c.coldMs > 0 ? `${(a.coldMs / c.coldMs).toFixed(2)}x` : "-";
    console.log(
        r.name.padEnd(32) +
            ` | ${(c.ok ? c.coldMs.toFixed(2) + "ms" : "FAIL").padStart(8)}` +
            ` | ${(c.ok ? c.warmMs.toFixed(2) + "ms" : "-").padStart(8)}` +
            ` | ${(a.ok ? a.coldMs.toFixed(2) + "ms" : "FAIL").padStart(9)}` +
            ` | ${spd.padStart(7)}` +
            ` | ${(c.ok ? c.length.toFixed(0) : "-").padStart(7)}` +
            ` | ${(a.ok ? a.length.toFixed(0) : "-").padStart(7)}` +
            ` | ${(c.ok ? String(c.waypoints) : "-").padStart(5)}` +
            ` | ${(a.ok ? String(a.waypoints) : "-").padStart(5)}` +
            ` | ${(c.ok ? c.gcKb.toFixed(0) + "KB" : "-").padStart(7)}` +
            ` | ${(a.ok ? a.gcKb.toFixed(0) + "KB" : "-").padStart(7)}`
    );
    if (!c.ok) console.log(`    [CN FAIL] ${r.id}: ${c.reason}`);
    if (!a.ok) console.log(`    [APR FAIL] ${r.id}: ${a.reason}`);
    summary.push({
        id: r.id,
        name: r.name,
        map: r.map,
        from: r.from,
        to: r.to,
        cn: c,
        apr: a,
    });
}

const outPath = path.join(__dirname, "out", "benchmark_ab.json");
fs.writeFileSync(outPath, JSON.stringify({ generatedAt: new Date().toISOString(), routes: summary }, null, 2));
console.log(`\nSaved full benchmark results & polylines to ${outPath}`);
