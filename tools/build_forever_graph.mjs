#!/usr/bin/env node
// Offline Quest Graph compiler for WoW Forever (reads QuestieDB_Forever.toc + support files).
// Usage: node tools/build_forever_graph.mjs

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CHRONO_ROOT = path.resolve(__dirname, "..");
const ADDONS_ROOT = path.resolve(CHRONO_ROOT, "..");
const QUESTIE_ROOT = path.join(ADDONS_ROOT, "Questie");
const QUESTIEDB_ROOT = path.resolve(CHRONO_ROOT, "..", "QuestieDB");
const TOC_PATH = path.join(QUESTIEDB_ROOT, "QuestieDB_Forever.toc");
const OUT_PATH = path.join(CHRONO_ROOT, "Data", "Graph_Forever.lua");
const LUA_BIN = path.resolve(CHRONO_ROOT, "..", "..", "..", "..", "_addon_manager", "tools", "lua", "lua.exe");

function loadForeverBlacklists() {
    const hiddenQuests = new Set();
    const hiddenNPCs = new Set();
    const corrDir = path.join(QUESTIE_ROOT, "Database", "Corrections");
    if (!fs.existsSync(path.join(corrDir, "QuestieQuestBlacklist.lua"))) {
        throw new Error(`Missing Questie blacklist at ${corrDir}`);
    }
    if (!fs.existsSync(LUA_BIN)) {
        throw new Error(`Missing Lua binary at ${LUA_BIN}`);
    }
    const luaScript = `
local qRoot = [[${QUESTIE_ROOT.replace(/\\/g, "/")}]]
_G.Questie = { IsForever = true, IsEra = false, IsClassic = true, IsSoD = false, IsTBC = false, IsWotlk = false, IsCata = false, IsMoP = false, Debug = function() end }
local mods = {}
mods.Expansions = { Era = 1, Tbc = 2, Wotlk = 3, Cata = 4, MoP = 5, Current = 1 }
mods.ContentPhases = {}
_G.QuestieLoader = {
    CreateModule = function(_, n) mods[n] = mods[n] or {}; return mods[n] end,
    ImportModule = function(_, n) mods[n] = mods[n] or {}; return mods[n] end,
}
local function run(rel)
    local fn = assert(loadfile(qRoot .. "/" .. rel))
    fn("Questie")
end
run("Database/Corrections/BlacklistFilter.lua")
run("Database/Corrections/ContentPhases/ContentPhases.lua")
run("Database/Corrections/ContentPhases/Forever.lua")
run("Database/Corrections/QuestieQuestBlacklist.lua")
run("Database/Corrections/QuestieNPCBlacklist.lua")
local hiddenQ = mods.BlacklistFilter.filterExpansion(mods.QuestieQuestBlacklist:Load())
for id in pairs(mods.QuestieQuestBlacklist.AQWarEffortQuests or {}) do hiddenQ[id] = true end
for id, flag in pairs(hiddenQ) do
    if flag == true then io.write("HQ:" .. tostring(id) .. "\\n") end
end
local hiddenN = mods.BlacklistFilter.filterExpansion(mods.QuestieNPCBlacklist:Load())
for id, flag in pairs(hiddenN) do
    if flag == true then io.write("HN:" .. tostring(id) .. "\\n") end
end
`;
    const stdout = execFileSync(LUA_BIN, ["-e", luaScript], { encoding: "utf8", maxBuffer: 8 * 1024 * 1024 });
    for (const line of stdout.split(/\r?\n/)) {
        if (line.startsWith("HQ:")) hiddenQuests.add(Number(line.slice(3)));
        else if (line.startsWith("HN:")) hiddenNPCs.add(Number(line.slice(3)));
    }
    console.log(`Loaded Forever Questie blacklists: ${hiddenQuests.size} hidden quests, ${hiddenNPCs.size} hidden NPCs.`);
    return { hiddenQuests, hiddenNPCs };
}

// Minimal RFC 8949 CBOR decoder supporting major types 0-7
function decodeCBOR(buf) {
    let offset = 0;

    function readUInt(n) {
        let val = 0;
        for (let i = 0; i < n; i++) {
            val = val * 256 + buf[offset++];
        }
        return val;
    }

    function readBigUInt64() {
        const hi = buf.readUInt32BE(offset);
        const lo = buf.readUInt32BE(offset + 4);
        offset += 8;
        const combined = hi * 4294967296 + lo;
        return Number.isSafeInteger(combined) ? combined : Number(BigInt(hi) * 4294967296n + BigInt(lo));
    }

    function readArg(info) {
        if (info < 24) return info;
        if (info === 24) return buf[offset++];
        if (info === 25) return readUInt(2);
        if (info === 26) {
            const v = buf.readUInt32BE(offset);
            offset += 4;
            return v;
        }
        if (info === 27) return readBigUInt64();
        throw new Error(`Unsupported CBOR length info: ${info} at ${offset}`);
    }

    function decodeFloat16(u16) {
        const exp = (u16 & 0x7c00) >> 10;
        const frac = u16 & 0x03ff;
        const sign = (u16 & 0x8000) ? -1 : 1;
        if (exp === 0) return sign * Math.pow(2, -14) * (frac / 1024);
        if (exp === 0x1f) return frac ? NaN : sign * Infinity;
        return sign * Math.pow(2, exp - 15) * (1 + frac / 1024);
    }

    function readValue() {
        const initial = buf[offset++];
        const major = initial >> 5;
        const info = initial & 0x1f;

        if (major === 0) {
            return readArg(info);
        }
        if (major === 1) {
            return -1 - readArg(info);
        }
        if (major === 2 || major === 3) {
            if (info === 31) {
                const chunks = [];
                while (buf[offset] !== 0xff) {
                    chunks.push(Buffer.from(readValue()));
                }
                offset++;
                return Buffer.concat(chunks).toString("utf8");
            }
            const len = readArg(info);
            const str = buf.subarray(offset, offset + len).toString("utf8");
            offset += len;
            return str;
        }
        if (major === 4) {
            const arr = [];
            if (info === 31) {
                while (buf[offset] !== 0xff) arr.push(readValue());
                offset++;
                return arr;
            }
            const len = readArg(info);
            for (let i = 0; i < len; i++) arr.push(readValue());
            return arr;
        }
        if (major === 5) {
            const obj = {};
            if (info === 31) {
                while (buf[offset] !== 0xff) {
                    const k = readValue();
                    obj[k] = readValue();
                }
                offset++;
                return obj;
            }
            const len = readArg(info);
            for (let i = 0; i < len; i++) {
                const k = readValue();
                obj[k] = readValue();
            }
            return obj;
        }
        if (major === 6) {
            readArg(info); // tag
            return readValue();
        }
        if (major === 7) {
            if (info === 20) return false;
            if (info === 21) return true;
            if (info === 22) return null;
            if (info === 23) return undefined;
            if (info === 24) {
                const v = buf[offset++];
                return v;
            }
            if (info === 25) {
                const u16 = buf.readUInt16BE(offset);
                offset += 2;
                return decodeFloat16(u16);
            }
            if (info === 26) {
                const v = buf.readFloatBE(offset);
                offset += 4;
                return v;
            }
            if (info === 27) {
                const v = buf.readDoubleBE(offset);
                offset += 8;
                return v;
            }
        }
        throw new Error(`Unsupported CBOR major=${major} info=${info} at ${offset}`);
    }

    return readValue();
}

function parseTocMetadata(tocPath) {
    const raw = fs.readFileSync(tocPath, "utf8");
    const kv = Object.create(null);
    for (const line of raw.split(/\r?\n/)) {
        if (!line.startsWith("## X-")) continue;
        const sep = line.indexOf(": ", 3);
        if (sep === -1) continue;
        const key = line.slice(3, sep);
        const val = line.slice(sep + 2);
        kv[key] = val;
    }

    function getStored(key) {
        const val = kv[key];
        if (!val) return null;
        if (val.charCodeAt(0) !== 126) return val; // '~'
        const m = val.match(/^~(\d+)~$/);
        if (!m) return val;
        const parts = Number(m[1]);
        let acc = "";
        for (let i = 1; i <= parts; i++) {
            const p = kv[`${key}-${i}`];
            if (!p) throw new Error(`Missing chunk ${key}-${i}`);
            acc += p;
        }
        return acc;
    }

    function decodeField(key, compressed = false) {
        const stored = getStored(key);
        if (!stored) return null;
        let bytes = Buffer.from(stored, "base64");
        if (compressed) {
            bytes = zlib.inflateSync(bytes);
        }
        return decodeCBOR(bytes);
    }

    return { kv, getStored, decodeField };
}

function parseAreaToUiMap(questieDbRoot) {
    const p = path.join(questieDbRoot, "support", "Forever", "Zones", "areaIdToUiMapId.lua");
    const content = fs.readFileSync(p, "utf8");
    const map = new Map();
    const overrideMap = new Map();
    let inBase = false;
    for (const line of content.split(/\r?\n/)) {
        if (line.includes("ZoneDB.private.areaIdToUiMapId =")) {
            inBase = true;
            continue;
        }
        const m = line.match(/^\s*\[(\d+)\]\s*=\s*(\d+)/);
        if (m) {
            const areaId = Number(m[1]);
            const uiMapId = Number(m[2]);
            if (uiMapId > 0) {
                if (inBase) map.set(areaId, uiMapId);
                else overrideMap.set(areaId, uiMapId);
            }
        }
    }
    for (const [k, v] of overrideMap.entries()) map.set(k, v);
    return map;
}

function parseDungeons(questieDbRoot) {
    const p = path.join(questieDbRoot, "support", "Forever", "Zones", "dungeons.lua");
    const content = fs.readFileSync(p, "utf8");
    const dungeonInfo = new Map(); // anyAreaId -> { canonicalId, name, parentArea }
    const canonicalDungeons = new Map(); // canonicalId -> { id, name, parentArea, rawEntrances: [{ areaId, x, y }] }
    let inBase = true;
    for (const line of content.split(/\r?\n/)) {
        if (line.includes("if Expansions.Current >=") && line.includes("Cata")) {
            inBase = false;
        }
        if (!inBase) continue;
        const m = line.match(/^\s*\[(\d+)\]\s*=\s*\{"([^"]+)",\s*(nil|\{[^}]*\}),\s*(\d+),\s*(.+)$/);
        if (m) {
            const areaId = Number(m[1]);
            const name = m[2];
            const parentArea = Number(m[4]);
            const rest = m[5];
            const rawEntrances = [];
            const entRegex = /\{(\d+),\s*([\d.]+),\s*([\d.]+)\}/g;
            let em;
            while ((em = entRegex.exec(rest)) !== null) {
                rawEntrances.push({
                    areaId: Number(em[1]),
                    x: Number(em[2]),
                    y: Number(em[3]),
                });
            }
            canonicalDungeons.set(areaId, {
                id: areaId,
                name,
                parentArea,
                rawEntrances,
            });
            dungeonInfo.set(areaId, { canonicalId: areaId, name, parentArea });
            const altMatch = m[3].match(/\{([^}]+)\}/);
            if (altMatch) {
                for (const alt of altMatch[1].split(",")) {
                    const altId = Number(alt.trim());
                    if (altId > 0) {
                        dungeonInfo.set(altId, { canonicalId: areaId, name, parentArea });
                    }
                }
            }
        }
    }
    return { dungeonInfo, canonicalDungeons };
}

function parseQuestXP(questieDbRoot) {
    const xpMap = new Map();
    for (const fname of ["xpDB-classic.lua", "xpDB-traces.lua"]) {
        const p = path.join(questieDbRoot, "support", "Forever", "QuestXP", fname);
        if (!fs.existsSync(p)) continue;
        const content = fs.readFileSync(p, "utf8");
        for (const line of content.split(/\r?\n/)) {
            const m = line.match(/^\s*\[(\d+)\]\s*=\s*\{(-?\d+),\s*(\d+)\}/);
            if (m) {
                const qid = Number(m[1]);
                const lvl = Number(m[2]);
                const xp = Number(m[3]);
                if (xp > 0) xpMap.set(qid, { level: lvl, xp });
            }
        }
    }
    return xpMap;
}

function luaString(s) {
    return `"${String(s)
        .replace(/\\/g, "\\\\")
        .replace(/"/g, '\\"')
        .replace(/\r/g, "")
        .replace(/\n/g, "\\n")}"`;
}

function round2(n) {
    return Math.round(n * 100) / 100;
}

function clusterSpawnCoords(coords, maxClusters = 2, distThresh = 12) {
    if (!Array.isArray(coords) || coords.length === 0) return [];
    const pts = [];
    for (const pt of coords) {
        if (Array.isArray(pt) && typeof pt[0] === "number" && typeof pt[1] === "number" && pt[0] >= 0 && pt[1] >= 0) {
            pts.push(pt);
        }
    }
    if (pts.length === 0) return [];
    if (pts.length === 1) return [{ x: round2(pts[0][0]), y: round2(pts[0][1]) }];

    const d2Max = distThresh * distThresh;
    const visited = new Uint8Array(pts.length);
    const clusters = [];
    for (let i = 0; i < pts.length; i++) {
        if (visited[i]) continue;
        visited[i] = 1;
        const cluster = [pts[i]];
        const queue = [i];
        let qi = 0;
        while (qi < queue.length) {
            const cur = pts[queue[qi++]];
            const cx = cur[0], cy = cur[1];
            for (let j = 0; j < pts.length; j++) {
                if (!visited[j]) {
                    const dx = pts[j][0] - cx;
                    const dy = pts[j][1] - cy;
                    if (dx * dx + dy * dy <= d2Max) {
                        visited[j] = 1;
                        queue.push(j);
                        cluster.push(pts[j]);
                    }
                }
            }
        }
        clusters.push(cluster);
    }
    clusters.sort((a, b) => b.length - a.length);

    const out = [];
    const take = Math.min(maxClusters, clusters.length);
    for (let k = 0; k < take; k++) {
        const cl = clusters[k];
        let sx = 0, sy = 0;
        for (const p of cl) { sx += p[0]; sy += p[1]; }
        const mx = sx / cl.length;
        const my = sy / cl.length;
        let best = cl[0];
        let bestD2 = Infinity;
        for (const p of cl) {
            const dx = p[0] - mx;
            const dy = p[1] - my;
            const d2 = dx * dx + dy * dy;
            if (d2 < bestD2) {
                bestD2 = d2;
                best = p;
            }
        }
        out.push({ x: round2(best[0]), y: round2(best[1]) });
    }
    return out;
}

function resolveSpawnsMap(spawnsMap, eid, areaToMap, maxLocs = 2) {
    if (!spawnsMap || typeof spawnsMap !== "object") return [];
    const out = [];
    const seen = new Set();
    const entries = Array.isArray(spawnsMap)
        ? spawnsMap.map((coords, idx) => [idx + 1, coords])
        : Object.entries(spawnsMap);
    for (const [areaStr, coords] of entries) {
        const areaId = Number(areaStr);
        const uiMapID = areaToMap.get(areaId);
        if (!uiMapID || !Array.isArray(coords) || coords.length === 0) continue;
        const medoids = clusterSpawnCoords(coords, maxLocs, 12);
        for (const c of medoids) {
            const key = `${uiMapID}:${c.x}:${c.y}`;
            if (!seen.has(key)) {
                seen.add(key);
                out.push({ m: uiMapID, x: c.x, y: c.y, id: eid || 0 });
                if (out.length >= maxLocs) return out;
            }
        }
    }
    return out;
}

function resolveEntityLocations(idList, kind, decodeField, areaToMap, cache, maxLocs = 2, dungeonAreas = null, foundDungeons = null) {
    if (!Array.isArray(idList) || idList.length === 0) return [];
    const prefix = kind === "npc" ? "X-Npc-" : "X-Object-";
    const spawnField = kind === "npc" ? 7 : 4;
    const out = [];
    const seenZoneNpc = new Set();

    for (const rawId of idList) {
        const eid = Number(rawId);
        if (!(eid > 0)) continue;
        const cKey = `${kind}:${eid}`;
        let spawns = cache.get(cKey);
        if (spawns === undefined) {
            spawns = decodeField(`${prefix}${eid}-${spawnField}`, false) || null;
            cache.set(cKey, spawns);
        }
        if (!spawns || typeof spawns !== "object") continue;
        const entries = Array.isArray(spawns)
            ? spawns.map((coords, idx) => [idx + 1, coords])
            : Object.entries(spawns);
        for (const [areaStr, coords] of entries) {
            const areaId = Number(areaStr);
            if (foundDungeons && dungeonAreas && dungeonAreas.has(areaId)) {
                foundDungeons.add(dungeonAreas.get(areaId).canonicalId);
            }
            const uiMapID = areaToMap.get(areaId);
            if (!uiMapID || !Array.isArray(coords) || coords.length === 0) continue;
            const medoids = clusterSpawnCoords(coords, maxLocs, 12);
            for (const c of medoids) {
                const dedupeKey = `${uiMapID}:${eid}:${c.x}:${c.y}`;
                if (!seenZoneNpc.has(dedupeKey)) {
                    seenZoneNpc.add(dedupeKey);
                    out.push({
                        m: uiMapID,
                        x: c.x,
                        y: c.y,
                        id: eid,
                    });
                }
            }
        }
    }
    return out.slice(0, maxLocs);
}

function resolveItemLocations(itemId, decodeField, areaToMap, cache, maxLocs = 2, dungeonAreas = null, foundDungeons = null) {
    const cKey = `itemLocs:${itemId}:d=${foundDungeons ? 1 : 0}`;
    const itemDungeons = foundDungeons ? new Set() : null;
    const cached = cache.get(cKey);
    if (cached !== undefined) {
        if (foundDungeons && cached.dungeons) {
            for (const did of cached.dungeons) foundDungeons.add(did);
        }
        return cached.locs;
    }
    const out = [];
    const seen = new Set();
    const npcDrops = decodeField(`X-Item-${itemId}-2`, false);
    if (Array.isArray(npcDrops) && npcDrops.length > 0) {
        for (const l of resolveEntityLocations(npcDrops.slice(0, 6), "npc", decodeField, areaToMap, cache, maxLocs, dungeonAreas, itemDungeons)) {
            const k = `${l.m}:${l.id}`;
            if (!seen.has(k) && out.length < maxLocs) { seen.add(k); out.push(l); }
        }
    }
    if (out.length < maxLocs || itemDungeons) {
        const objDrops = decodeField(`X-Item-${itemId}-3`, false);
        if (Array.isArray(objDrops) && objDrops.length > 0) {
            for (const l of resolveEntityLocations(objDrops.slice(0, 6), "object", decodeField, areaToMap, cache, maxLocs, dungeonAreas, itemDungeons)) {
                const k = `${l.m}:${l.id}`;
                if (!seen.has(k) && out.length < maxLocs) { seen.add(k); out.push(l); }
            }
        }
    }
    const dArr = itemDungeons ? Array.from(itemDungeons) : [];
    if (foundDungeons) {
        for (const did of dArr) foundDungeons.add(did);
    }
    cache.set(cKey, { locs: out, dungeons: dArr });
    return out;
}

const SEASONAL_SORTS = new Set([
    -641, // Nightmare Incursions
    -369, // Midsummer
    -368, // Scourge Invasion
    -367, // AQ Commendation
    -366, // Lunar Festival
    -365, // AQ War Effort
    -364, // Darkmoon Faire
    -284, // Children's Week / Holiday
    -22,  // Seasonal (Hallow's End / Winter Veil)
]);

function serializeNumArray(arr) {
    return `{${arr.filter((n) => typeof n === "number" && n > 0).join(",")}}`;
}

function serializeLocs(locs) {
    const parts = locs.map((l) => `{m=${l.m},x=${l.x},y=${l.y},id=${l.id}}`);
    return `{${parts.join(",")}}`;
}

function main() {
    console.log("Reading QuestieDB_Forever.toc...");
    const { hiddenQuests, hiddenNPCs } = loadForeverBlacklists();
    const { decodeField } = parseTocMetadata(TOC_PATH);
    const areaToMap = parseAreaToUiMap(QUESTIEDB_ROOT);
    const { dungeonInfo: dungeonAreas, canonicalDungeons } = parseDungeons(QUESTIEDB_ROOT);
    const dungeonQuestBuckets = new Map(); // canonicalId -> Set<qID>
    const xpMap = parseQuestXP(QUESTIEDB_ROOT);

    const questIds = decodeField("X-Quest-IDS", true);
    if (!Array.isArray(questIds)) throw new Error("Failed to decode X-Quest-IDS");
    console.log(`Decoded ${questIds.length} Quest IDs, ${areaToMap.size} zone mappings, ${xpMap.size} XP entries.`);

    const entityCache = new Map();
    const quests = new Map();
    const children = new Map(); // preQuestID -> Set<childQuestID>
    const repUnlockers = new Map(); // factionID -> Set<qID>
    const byZone = new Map(); // uiMapID -> Set<qID>

    let coordCount = 0;
    let prereqEdgeCount = 0;
    let repGatedCount = 0;
    let dungeonQuestCount = 0;

    for (const rawId of questIds) {
        const qid = Number(rawId);
        if (!(qid > 0)) continue;
        const s = decodeField(`X-Quest-${qid}-S`, false);
        if (!s || typeof s !== "object") continue;

        const name = typeof s[1] === "string" && s[1].length > 0 ? s[1] : `Quest ${qid}`;
        const minLevel = typeof s[4] === "number" ? s[4] : 1;
        const questLevel = typeof s[5] === "number" ? s[5] : minLevel;
        const maxLevel = typeof s[32] === "number" && s[32] > 0 ? s[32] : null;
        const reqRaces = typeof s[6] === "number" && s[6] > 0 ? s[6] : null;
        const reqClasses = typeof s[7] === "number" && s[7] > 0 ? s[7] : null;
        const zoneOrSort = typeof s[17] === "number" ? s[17] : 0;
        const specialFlags = typeof s[24] === "number" ? s[24] : 0;
        const parentQuest = typeof s[25] === "number" && s[25] > 0 ? s[25] : null;
        const nextInChain = typeof s[22] === "number" && s[22] > 0 ? s[22] : null;
        const untilCompleted = typeof s[33] === "number" && s[33] > 0 ? s[33] : null;

        const startedBy = decodeField(`X-Quest-${qid}-2`, false);
        const finishedBy = decodeField(`X-Quest-${qid}-3`, false);
        const objText = decodeField(`X-Quest-${qid}-8`, false);
        const hasObjText = Array.isArray(objText) && objText.some((t) => typeof t === "string" && t.trim().length > 0);
        const triggerEnd = decodeField(`X-Quest-${qid}-9`, false);
        const rawObjectives = decodeField(`X-Quest-${qid}-10`, false);
        const preGroup = decodeField(`X-Quest-${qid}-12`, false);
        const preSingle = decodeField(`X-Quest-${qid}-13`, false);
        const exclusiveTo = decodeField(`X-Quest-${qid}-16`, false);
        const reqSkill = decodeField(`X-Quest-${qid}-18`, false);
        const minRep = decodeField(`X-Quest-${qid}-19`, false);
        const maxRep = decodeField(`X-Quest-${qid}-20`, false);
        const repReward = decodeField(`X-Quest-${qid}-26`, false);
        const extraObjectives = decodeField(`X-Quest-${qid}-29`, false);

        const starters = [];
        let starterItemID = null;
        let starterDrops = [];
        let starterDropCount = 0;
        const starterEntityIDs = new Set();
        if (startedBy && typeof startedBy === "object") {
            const npcIds = Array.isArray(startedBy) ? startedBy[0] : startedBy[1];
            const objIds = Array.isArray(startedBy) ? startedBy[1] : startedBy[2];
            const itemIds = Array.isArray(startedBy) ? startedBy[2] : startedBy[3];
            for (const eid of [...(Array.isArray(npcIds) ? npcIds : []), ...(Array.isArray(objIds) ? objIds : [])]) {
                const n = Number(eid);
                if (n > 0) starterEntityIDs.add(n);
            }
            starters.push(...resolveEntityLocations(npcIds, "npc", decodeField, areaToMap, entityCache));
            starters.push(...resolveEntityLocations(objIds, "object", decodeField, areaToMap, entityCache));
            if (starters.length === 0 && Array.isArray(itemIds)) {
                for (const iid of itemIds) {
                    const num = Number(iid);
                    if (num > 0) {
                        starterItemID = num;
                        break;
                    }
                }
                if (starterItemID) {
                    const npcDrops = decodeField(`X-Item-${starterItemID}-2`, false);
                    const objDrops = decodeField(`X-Item-${starterItemID}-3`, false);
                    const nList = Array.isArray(npcDrops) ? npcDrops : [];
                    const oList = Array.isArray(objDrops) ? objDrops : [];
                    starterDropCount = nList.length + oList.length;
                    if (starterDropCount > 0 && starterDropCount <= 12) {
                        const sdLocs = [];
                        const sdSeen = new Set();
                        if (nList.length > 0) {
                            for (const l of resolveEntityLocations(nList, "npc", decodeField, areaToMap, entityCache, 4)) {
                                const k = `${l.m}:${l.id}:${l.x}:${l.y}`;
                                if (!sdSeen.has(k) && sdLocs.length < 4) { sdSeen.add(k); sdLocs.push(l); }
                            }
                        }
                        if (oList.length > 0 && sdLocs.length < 4) {
                            for (const l of resolveEntityLocations(oList, "object", decodeField, areaToMap, entityCache, 4)) {
                                const k = `${l.m}:${l.id}:${l.x}:${l.y}`;
                                if (!sdSeen.has(k) && sdLocs.length < 4) { sdSeen.add(k); sdLocs.push(l); }
                            }
                        }
                        starterDrops = sdLocs;
                    }
                }
            }
        }
        const finishers = [];
        const finisherEntityIDs = new Set();
        if (finishedBy && typeof finishedBy === "object") {
            const npcIds = Array.isArray(finishedBy) ? finishedBy[0] : finishedBy[1];
            const objIds = Array.isArray(finishedBy) ? finishedBy[1] : finishedBy[2];
            for (const eid of [...(Array.isArray(npcIds) ? npcIds : []), ...(Array.isArray(objIds) ? objIds : [])]) {
                const n = Number(eid);
                if (n > 0) finisherEntityIDs.add(n);
            }
            finishers.push(...resolveEntityLocations(npcIds, "npc", decodeField, areaToMap, entityCache));
            finishers.push(...resolveEntityLocations(objIds, "object", decodeField, areaToMap, entityCache));
        }

        const objectives = [];
        const foundObjDungeons = new Set();
        if (rawObjectives && typeof rawObjectives === "object") {
            const isArr = Array.isArray(rawObjectives);
            const creatures = isArr ? rawObjectives[0] : (rawObjectives[1] || rawObjectives["1"]);
            const objects = isArr ? rawObjectives[1] : (rawObjectives[2] || rawObjectives["2"]);
            const items = isArr ? rawObjectives[2] : (rawObjectives[3] || rawObjectives["3"]);
            const killCredit = isArr ? rawObjectives[4] : (rawObjectives[5] || rawObjectives["5"]);

            if (Array.isArray(creatures)) {
                for (const entry of creatures) {
                    const eid = Array.isArray(entry) ? Number(entry[0]) : Number(entry);
                    if (eid > 0) {
                        const locs = resolveEntityLocations([eid], "npc", decodeField, areaToMap, entityCache, 2, dungeonAreas, foundObjDungeons);
                        objectives.push({ kind: "kill", locs });
                    }
                }
            }
            if (Array.isArray(objects)) {
                for (const entry of objects) {
                    const eid = Array.isArray(entry) ? Number(entry[0]) : Number(entry);
                    if (eid > 0) {
                        const locs = resolveEntityLocations([eid], "object", decodeField, areaToMap, entityCache, 2, dungeonAreas, foundObjDungeons);
                        objectives.push({ kind: "interact", locs });
                    }
                }
            }
            if (Array.isArray(items)) {
                for (const entry of items) {
                    const iid = Array.isArray(entry) ? Number(entry[0]) : Number(entry);
                    if (iid > 0) {
                        const locs = resolveItemLocations(iid, decodeField, areaToMap, entityCache, 2, dungeonAreas, foundObjDungeons);
                        objectives.push({ kind: "loot", itemID: iid, locs });
                    }
                }
            }
            if (Array.isArray(killCredit)) {
                for (const entry of killCredit) {
                    const idList = Array.isArray(entry) && Array.isArray(entry[0]) ? entry[0] : null;
                    if (idList && idList.length > 0) {
                        const locs = resolveEntityLocations(idList.slice(0, 4), "npc", decodeField, areaToMap, entityCache, 2, dungeonAreas, foundObjDungeons);
                        objectives.push({ kind: "kill", locs });
                    }
                }
            }
        }
        if (Array.isArray(triggerEnd) && triggerEnd[1] && typeof triggerEnd[1] === "object") {
            const locs = resolveSpawnsMap(triggerEnd[1], 0, areaToMap, 2);
            if (locs.length > 0) objectives.push({ kind: "explore", locs });
        }
        if ((objectives.length === 0 || objectives.every((o) => o.locs.length === 0)) && Array.isArray(extraObjectives)) {
            let emptyIdx = 0;
            const applyExtraLocs = (locs) => {
                if (emptyIdx < objectives.length) {
                    while (emptyIdx < objectives.length && objectives[emptyIdx].locs.length > 0) {
                        emptyIdx++;
                    }
                    if (emptyIdx < objectives.length) {
                        objectives[emptyIdx].locs = locs;
                        emptyIdx++;
                        return;
                    }
                }
                objectives.push({ kind: "interact", locs });
            };
            for (const eo of extraObjectives) {
                if (!Array.isArray(eo)) continue;
                let addedEo = false;
                if (eo[0] && typeof eo[0] === "object" && !Array.isArray(eo[0])) {
                    const locs = resolveSpawnsMap(eo[0], 0, areaToMap, 2);
                    if (locs.length > 0) {
                        applyExtraLocs(locs);
                        addedEo = true;
                    }
                }
                if (!addedEo && Array.isArray(eo[4])) {
                    const npcIds = [];
                    const objIds = [];
                    for (const ref of eo[4]) {
                        if (Array.isArray(ref) && Number(ref[1]) > 0) {
                            if (ref[0] === "npc" || ref[0] === "monster") npcIds.push(Number(ref[1]));
                            else if (ref[0] === "object") objIds.push(Number(ref[1]));
                        }
                    }
                    const locs = [];
                    if (npcIds.length > 0) locs.push(...resolveEntityLocations(npcIds, "npc", decodeField, areaToMap, entityCache, 2));
                    if (objIds.length > 0) locs.push(...resolveEntityLocations(objIds, "object", decodeField, areaToMap, entityCache, 2));
                    if (locs.length > 0) {
                        applyExtraLocs(locs.slice(0, 2));
                    }
                }
            }
        }

        let zoneMapID = zoneOrSort > 0 ? areaToMap.get(zoneOrSort) || null : null;
        const dInfo = zoneOrSort > 0 ? dungeonAreas.get(zoneOrSort) : null;
        let isDungeon = dInfo != null;
        let dungeonID = dInfo ? dInfo.canonicalId : null;
        if (!isDungeon && objectives.length > 0 && objectives.every((o) => o.locs.length === 0) && foundObjDungeons.size > 0) {
            const nonPvp = Array.from(foundObjDungeons).filter((id) => id !== 2257 && id !== 2597 && id !== 3277 && id !== 3358);
            if (nonPvp.length > 0) {
                isDungeon = true;
                dungeonID = nonPvp[0];
            }
        }
        if (!zoneMapID && dInfo) {
            zoneMapID = areaToMap.get(dInfo.parentArea) || null;
        }
        if (!zoneMapID && starters[0]) zoneMapID = starters[0].m;
        if (!zoneMapID && finishers[0]) zoneMapID = finishers[0].m;
        if (!zoneMapID && objectives[0] && objectives[0].locs[0]) zoneMapID = objectives[0].locs[0].m;

        if (starters.length > 0 || finishers.length > 0 || objectives.some((o) => o.locs.length > 0)) {
            coordCount++;
        }

        const prereqAll = Array.isArray(preGroup) ? preGroup.filter((n) => typeof n === "number" && n > 0) : [];
        const prereqAny = Array.isArray(preSingle) ? preSingle.filter((n) => typeof n === "number" && n > 0) : [];
        prereqEdgeCount += prereqAll.length + prereqAny.length;

        for (const p of [...prereqAll, ...prereqAny]) {
            if (!children.has(p)) children.set(p, new Set());
            children.get(p).add(qid);
        }

        const blockedAfter = [];
        if (nextInChain) blockedAfter.push(nextInChain);
        if (untilCompleted && untilCompleted !== nextInChain) blockedAfter.push(untilCompleted);

        const parsedRepReward = [];
        if (Array.isArray(repReward)) {
            for (const pair of repReward) {
                if (Array.isArray(pair) && typeof pair[0] === "number" && typeof pair[1] === "number" && pair[1] > 0) {
                    parsedRepReward.push([pair[0], pair[1]]);
                    if (!repUnlockers.has(pair[0])) repUnlockers.set(pair[0], new Set());
                    repUnlockers.get(pair[0]).add(qid);
                }
            }
        }

        let parsedMinRep = null;
        if (Array.isArray(minRep) && typeof minRep[0] === "number") {
            parsedMinRep = [minRep[0], typeof minRep[1] === "number" ? minRep[1] : 0];
            repGatedCount++;
        }

        let parsedMaxRep = null;
        if (Array.isArray(maxRep) && typeof maxRep[0] === "number") {
            parsedMaxRep = [maxRep[0], typeof maxRep[1] === "number" ? maxRep[1] : 0];
        }

        const xpEntry = xpMap.get(qid);
        const rewardXP = xpEntry ? xpEntry.xp : 0;

        const EXTRA_DUNGEON_QUEST_MAP = {
            92401: 16611, // Ruins of Lordaeron: A Frightened Request
            97288: 16611, // Ruins of Lordaeron: Unending Torment
            95204: 16611, // Ruins of Lordaeron: Crest of Lordaeron
            92415: 16611, // Ruins of Lordaeron: Remember That I Love You
            98423: 16919, // The Hall of Thanes: The Treaty of Understanding
        };
        if (!dungeonID && EXTRA_DUNGEON_QUEST_MAP[qid]) {
            dungeonID = EXTRA_DUNGEON_QUEST_MAP[qid];
            isDungeon = true;
        }
        if (isDungeon && dungeonID) {
            dungeonQuestCount++;
            if (!dungeonQuestBuckets.has(dungeonID)) dungeonQuestBuckets.set(dungeonID, new Set());
            dungeonQuestBuckets.get(dungeonID).add(qid);
        }
        if (zoneMapID) {
            if (!byZone.has(zoneMapID)) byZone.set(zoneMapID, new Set());
            byZone.get(zoneMapID).add(qid);
        }
        for (const l of starters) {
            if (!byZone.has(l.m)) byZone.set(l.m, new Set());
            byZone.get(l.m).add(qid);
        }
        if (starterDrops.length > 0 && starterDropCount <= 4) {
            for (const l of starterDrops) {
                if (!byZone.has(l.m)) byZone.set(l.m, new Set());
                byZone.get(l.m).add(qid);
            }
        }

        const isRepeatable = (specialFlags % 2) === 1;
        const sharesStarterFinisher = starterEntityIDs.size > 0 && (
            finisherEntityIDs.size === 0
            || Array.from(starterEntityIDs).some((id) => finisherEntityIDs.has(id))
        );
        const hasLootObj = objectives.some((o) => o.kind === "loot");
        const onlyLootObjs = objectives.length > 0 && objectives.every((o) => o.kind === "loot");
        const isDirectTurnin = sharesStarterFinisher && (
            (isRepeatable && hasLootObj)
            || (!hasObjText && onlyLootObjs)
        );
        const isSeasonalEvent = SEASONAL_SORTS.has(zoneOrSort);
        const isHidden = hiddenQuests.has(qid) || (starterEntityIDs.size > 0 && Array.from(starterEntityIDs).every((id) => hiddenNPCs.has(id)));

        if (isDirectTurnin && !isRepeatable && !isDungeon && !isSeasonalEvent) {
            const BULK_DONATION_ITEMS = new Set([2592, 4306, 4338, 14047, 12359, 3577, 6037, 7910]);
            for (const o of objectives) {
                if (o.kind === "loot" && (!o.itemID || !BULK_DONATION_ITEMS.has(o.itemID))) {
                    for (const l of o.locs || []) {
                        if (l && l.m > 0) {
                            if (!byZone.has(l.m)) byZone.set(l.m, new Set());
                            byZone.get(l.m).add(qid);
                        }
                    }
                }
            }
        }

        quests.set(qid, {
            qid,
            name,
            minLevel,
            questLevel,
            maxLevel,
            zoneMapID,
            isDungeon,
            dungeonID,
            dungeonMinLevel: isDungeon ? Math.max(1, questLevel - 4) : null,
            dungeonMaxLevel: isDungeon ? questLevel + 3 : null,
            rewardXP,
            prereqAll,
            prereqAny,
            parentQuest,
            exclusiveTo: Array.isArray(exclusiveTo) ? exclusiveTo.filter((n) => typeof n === "number" && n > 0) : [],
            blockedAfter,
            reqRaces,
            reqClasses,
            reqSkill: Array.isArray(reqSkill) && typeof reqSkill[0] === "number" ? [reqSkill[0], reqSkill[1] || 1] : null,
            minRep: parsedMinRep,
            maxRep: parsedMaxRep,
            repReward: parsedRepReward,
            isRepeatable,
            isDirectTurnin,
            isSeasonalEvent,
            isHidden,
            starters,
            starterItemID,
            starterDrops,
            starterDropCount,
            finishers,
            objectives: objectives.slice(0, 4),
        });
    }

    // Memoized cycle-safe chainDepth & downstreamXP computation
    const depthMemo = new Map();
    const downXPMemo = new Map();
    function computeChainStats(qid, stack = new Set()) {
        if (depthMemo.has(qid)) return { depth: depthMemo.get(qid), dxp: downXPMemo.get(qid) };
        if (stack.has(qid)) return { depth: 0, dxp: 0 };
        stack.add(qid);
        let maxChildDepth = 0;
        let childXP = 0;
        const cSet = children.get(qid);
        if (cSet) {
            for (const cid of cSet) {
                const cRec = quests.get(cid);
                const sub = computeChainStats(cid, stack);
                if (sub.depth + 1 > maxChildDepth) maxChildDepth = sub.depth + 1;
                if (cRec) {
                    childXP += (cRec.rewardXP || 0) + 0.6 * sub.dxp;
                }
            }
        }
        stack.delete(qid);
        depthMemo.set(qid, maxChildDepth);
        downXPMemo.set(qid, Math.round(childXP));
        return { depth: maxChildDepth, dxp: Math.round(childXP) };
    }
    for (const qid of quests.keys()) computeChainStats(qid);

    // Emit chunked Lua 5.1 module
    fs.mkdirSync(path.dirname(OUT_PATH), { recursive: true });
    const lines = [];
    lines.push("-- AUTO-GENERATED OFFLINE BY tools/build_forever_graph.mjs. DO NOT EDIT BY HAND.");
    lines.push("local _, CR = ...");
    lines.push("CR = CR or _G.ChronoRoute");
    lines.push("CR.PrebuiltGraphs = CR.PrebuiltGraphs or {}");
    lines.push("local Q, Z, R, D = {}, {}, {}, {}");

    const sortedIds = Array.from(quests.keys()).sort((a, b) => a - b);
    const CHUNK_SIZE = 250;
    for (let start = 0; start < sortedIds.length; start += CHUNK_SIZE) {
        lines.push("do");
        const end = Math.min(sortedIds.length, start + CHUNK_SIZE);
        for (let i = start; i < end; i++) {
            const q = quests.get(sortedIds[i]);
            const fields = [
                `n=${luaString(q.name)}`,
                `ml=${q.minLevel}`,
                `ql=${q.questLevel}`,
            ];
            if (q.maxLevel) fields.push(`xl=${q.maxLevel}`);
            if (q.zoneMapID) fields.push(`z=${q.zoneMapID}`);
            if (q.isDungeon) {
                fields.push("d=true");
                if (q.dungeonID) fields.push(`di=${q.dungeonID}`);
                fields.push(`dl={${q.dungeonMinLevel},${q.dungeonMaxLevel}}`);
            }
            if (q.rewardXP > 0) fields.push(`xp=${q.rewardXP}`);
            if (q.prereqAll.length > 0) fields.push(`pa=${serializeNumArray(q.prereqAll)}`);
            if (q.prereqAny.length > 0) fields.push(`po=${serializeNumArray(q.prereqAny)}`);
            if (q.parentQuest) fields.push(`pq=${q.parentQuest}`);
            if (q.exclusiveTo.length > 0) fields.push(`ex=${serializeNumArray(q.exclusiveTo)}`);
            if (q.blockedAfter.length > 0) fields.push(`ba=${serializeNumArray(q.blockedAfter)}`);
            if (q.reqRaces) fields.push(`rm=${q.reqRaces}`);
            if (q.reqClasses) fields.push(`cm=${q.reqClasses}`);
            if (q.reqSkill) fields.push(`sk={${q.reqSkill[0]},${q.reqSkill[1]}}`);
            if (q.minRep) fields.push(`mr={${q.minRep[0]},${q.minRep[1]}}`);
            if (q.maxRep) fields.push(`xr={${q.maxRep[0]},${q.maxRep[1]}}`);
            if (q.repReward.length > 0) {
                fields.push(`rr={${q.repReward.map(([fid, amt]) => `{${fid},${amt}}`).join(",")}}`);
            }
            if (q.isRepeatable) fields.push("rp=true");
            if (q.isDirectTurnin) fields.push("dt=true");
            if (q.isSeasonalEvent) fields.push("ev=true");
            if (q.isHidden) fields.push("hd=true");
            const cd = depthMemo.get(q.qid) || 0;
            const dx = downXPMemo.get(q.qid) || 0;
            if (cd > 0) fields.push(`cd=${cd}`);
            if (dx > 0) fields.push(`dx=${dx}`);
            if (q.starters.length > 0) fields.push(`st=${serializeLocs(q.starters)}`);
            if (q.starterItemID) fields.push(`si=${q.starterItemID}`);
            if (Array.isArray(q.starterDrops) && q.starterDrops.length > 0) {
                fields.push(`sd=${serializeLocs(q.starterDrops)}`);
                fields.push(`sc=${q.starterDropCount || q.starterDrops.length}`);
            }
            if (q.finishers.length > 0) fields.push(`fn=${serializeLocs(q.finishers)}`);
            if (q.objectives.length > 0) {
                const obParts = q.objectives.map((o) => {
                    const itemPart = o.itemID ? `,i=${o.itemID}` : "";
                    return `{k=${luaString(o.kind)}${itemPart},l=${serializeLocs(o.locs)}}`;
                });
                fields.push(`ob={${obParts.join(",")}}`);
            }
            lines.push(`Q[${q.qid}]={${fields.join(",")}}`);
        }
        lines.push("end");
    }

    const sortedZones = Array.from(byZone.keys()).sort((a, b) => a - b);
    for (let start = 0; start < sortedZones.length; start += 50) {
        lines.push("do");
        for (let i = start; i < Math.min(sortedZones.length, start + 50); i++) {
            const z = sortedZones[i];
            const list = Array.from(byZone.get(z)).sort((a, b) => a - b);
            lines.push(`Z[${z}]={${list.join(",")}}`);
        }
        lines.push("end");
    }

    lines.push("do");
    for (const fid of Array.from(repUnlockers.keys()).sort((a, b) => a - b)) {
        const list = Array.from(repUnlockers.get(fid)).sort((a, b) => a - b);
        lines.push(`R[${fid}]={${list.join(",")}}`);
    }
    lines.push("end");

    const sortedDungeonIds = Array.from(dungeonQuestBuckets.keys()).sort((a, b) => a - b);
    for (let start = 0; start < sortedDungeonIds.length; start += 40) {
        lines.push("do");
        for (let i = start; i < Math.min(sortedDungeonIds.length, start + 40); i++) {
            const did = sortedDungeonIds[i];
            const dMeta = canonicalDungeons.get(did);
            const qList = Array.from(dungeonQuestBuckets.get(did)).sort((a, b) => a - b);
            let minLvl = 999;
            let maxLvl = 0;
            for (const qid of qList) {
                const q = quests.get(qid);
                if (q && !q.isRepeatable) {
                    const ql = q.questLevel > 0 ? q.questLevel : q.minLevel;
                    if (ql > 0 && ql < minLvl) minLvl = ql;
                    if (ql > maxLvl) maxLvl = ql;
                }
            }
            if (minLvl === 999) {
                for (const qid of qList) {
                    const q = quests.get(qid);
                    if (q) {
                        const ql = q.questLevel > 0 ? q.questLevel : q.minLevel;
                        if (ql > 0 && ql < minLvl) minLvl = ql;
                        if (ql > maxLvl) maxLvl = ql;
                    }
                }
            }
            if (minLvl === 999) minLvl = 1;
            if (maxLvl === 0) maxLvl = 60;
            const ml = Math.max(1, minLvl - 3);
            const xl = Math.min(60, maxLvl + 3);
            const parentUiMapID = (dMeta && areaToMap.get(dMeta.parentArea)) || 0;
            let entField = "";
            if (dMeta && dMeta.rawEntrances && dMeta.rawEntrances.length > 0) {
                for (const re of dMeta.rawEntrances) {
                    const mId = areaToMap.get(re.areaId) || parentUiMapID;
                    if (mId > 0) {
                        entField = `,ent={m=${mId},x=${round2(re.x)},y=${round2(re.y)}}`;
                        break;
                    }
                }
            }
            const dName = (dMeta && dMeta.name) || `Dungeon ${did}`;
            lines.push(`D[${did}]={n=${luaString(dName)},ml=${ml},xl=${xl},z=${parentUiMapID}${entField},q={${qList.join(",")}}}`);
        }
        lines.push("end");
    }

    lines.push("CR.PrebuiltGraphs.forever = {");
    lines.push(`    meta = { flavor = "forever", questCount = ${quests.size}, prereqEdges = ${prereqEdgeCount}, zones = ${sortedZones.length}, dungeons = ${sortedDungeonIds.length} },`);
    lines.push("    quests = Q,");
    lines.push("    byZone = Z,");
    lines.push("    repUnlockers = R,");
    lines.push("    dungeons = D,");
    lines.push("}");

    fs.writeFileSync(OUT_PATH, lines.join("\n") + "\n", "utf8");
    const sizeKB = Math.round(fs.statSync(OUT_PATH).size / 1024);
    console.log(
        `Built Data/Graph_Forever.lua (${sizeKB} KB): ${quests.size} quests (${coordCount} with coords), ` +
        `${prereqEdgeCount} prereq edges, ${dungeonQuestCount} dungeon quests, ` +
        `${repGatedCount} rep-gated quests, ${repUnlockers.size} rep factions, ${sortedZones.length} zones.`
    );
}

main();
