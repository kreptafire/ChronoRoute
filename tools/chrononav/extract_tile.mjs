// Phase 1 CLI extractor & ground-truth Z verification against LibAPRNavigation-1.0.
// Side-by-side comparison ONLY (never modifies Libs/LibAPRNavigation-1.0).
// Usage:
//   node tools/chrononav/extract_tile.mjs --verify
//   node tools/chrononav/extract_tile.mjs --verify --export-obj

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { openCasc } from "./casc.mjs";
import { loadMaps } from "./db2.mjs";
import {
    parseWdt,
    extractAdtTile,
    worldToTile,
    raycastVertical,
    WORLD_HALF,
    TILE_SIZE,
    clearGeometryCaches,
} from "./map_geometry.mjs";

const CR_ROOT = "d:/Games/World of Warcraft/_forever_/Interface/AddOns/ChronoRoute";
const SCRATCH_DIR = "C:/Users/mithun/.gemini/antigravity/brain/48afbd30-8bb3-405a-9f6e-c4fc85a85758/scratch";

// Landmarks spanning open terrain, WMO buildings, Stormwind canals/bridges, Mount Hyjal (Map 1), and Orgrimmar
const LANDMARKS = [
    { name: "Elwynn / Goldshire Road", mapId: 0, x: -9465, y: 62 },
    { name: "Elwynn Open Field East", mapId: 0, x: -9400, y: 60 },
    { name: "Elwynn Open Field North", mapId: 0, x: -9350, y: 100 },
    { name: "Elwynn Open Field West", mapId: 0, x: -9500, y: 120 },
    { name: "Goldshire Lion's Pride Inn (roof/floors)", mapId: 0, x: -9464, y: 16 },
    { name: "Stormwind Trade District", mapId: 0, x: -8832, y: 625 },
    { name: "Stormwind Keep Throne Floor", mapId: 0, x: -8450, y: 330 },
    { name: "Stormwind Canal / Bridge", mapId: 0, x: -8760, y: 580 },
    { name: "Stormwind Mage Quarter Tower", mapId: 0, x: -9010, y: 868 },
    { name: "Mount Hyjal Summit (Map 1)", mapId: 1, x: 5510, y: -3630 },
    { name: "Orgrimmar Plaza (Map 1)", mapId: 1, x: 1580, y: -4410 },
    { name: "Orgrimmar Bank/AH (Map 1)", mapId: 1, x: 1629, y: -4373 },
];

// ---------- Pure-Node APRForeverNavigationData Reader (for ground-truth Z cross-check) ----------
const B64_ALPH = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const B64_DIG = new Int16Array(128).fill(-1);
for (let i = 0; i < B64_ALPH.length; i++) B64_DIG[B64_ALPH.charCodeAt(i)] = i;

function aprNumber(buf, pos, width) {
    let val = 0;
    for (let i = pos; i < pos + width; i++) val = 64 * val + B64_DIG[buf[i]];
    return val;
}
function aprSigned(v) {
    return v % 2 === 0 ? v / 2 : -(v + 1) / 2;
}
function aprColumn(buf, pos) {
    let val = 0, place = 1;
    while (true) {
        const code = B64_DIG[buf[pos++]];
        val += (code % 32) * place;
        if (code < 32) return [val, pos];
        place *= 32;
    }
}
function aprRuns(buf, size) {
    const out = new Uint8Array(size);
    let len = 0, val = 0;
    for (let i = 0; i < buf.length; i++) {
        const sym = B64_DIG[buf[i]];
        let count = 1;
        if (sym < 48) val = sym;
        else count = sym - 47;
        for (let n = 0; n < count && len < size; n++) out[len++] = val;
    }
    return out;
}
function unescapeLuaString(s) {
    const bytes = [];
    for (let i = 0; i < s.length; i++) {
        const ch = s.charCodeAt(i);
        if (ch === 92) { // '\\'
            const nxt = s[++i];
            if (nxt >= "0" && nxt <= "9") {
                let num = nxt;
                if (s[i + 1] >= "0" && s[i + 1] <= "9") num += s[++i];
                if (s[i + 1] >= "0" && s[i + 1] <= "9") num += s[++i];
                bytes.push(parseInt(num, 10));
            } else if (nxt === "n") bytes.push(10);
            else if (nxt === "r") bytes.push(13);
            else if (nxt === "t") bytes.push(9);
            else if (nxt === "\\") bytes.push(92);
            else if (nxt === '"') bytes.push(34);
            else if (nxt === "'") bytes.push(39);
            else if (nxt === "a") bytes.push(7);
            else if (nxt === "b") bytes.push(8);
            else if (nxt === "f") bytes.push(12);
            else if (nxt === "v") bytes.push(11);
            else bytes.push(nxt.charCodeAt(0));
        } else {
            bytes.push(ch & 0xff);
        }
    }
    return Buffer.from(bytes);
}

const aprMetaCache = new Map();
const aprRegionCache = new Map();
const aprTileCache = new Map();

function loadAprMapMeta(mapId) {
    if (aprMetaCache.has(mapId)) return aprMetaCache.get(mapId);
    const navDir = path.join(CR_ROOT, "Libs/LibAPRNavigation-1.0/Data/forever/Terrain/Nav", `Nav${mapId}`);
    const navLuaPath = path.join(navDir, `Nav${mapId}.lua`);
    if (!fs.existsSync(navLuaPath)) {
        aprMetaCache.set(mapId, null);
        return null;
    }
    const txt = fs.readFileSync(navLuaPath, "utf8");
    const getNum = (k) => {
        const m = txt.match(new RegExp(`\\["?${k}"?\\]\\s*=\\s*(-?\\d+(?:\\.\\d+)?)`));
        return m ? parseFloat(m[1]) : null;
    };
    const meta = {
        navDir,
        cells: getNum("cells"),
        cx0: getNum("cx0"),
        cy0: getNum("cy0"),
        nx: getNum("nx"),
        ny: getNum("ny"),
        zstep: getNum("zstep") ?? 0.5,
        unit: TILE_SIZE / getNum("cells"),
        x0: TILE_SIZE * getNum("cx0"),
        y0: TILE_SIZE * getNum("cy0"),
        // Build key -> region file map lazily by reading region headers once
        keyToRegion: null,
    };
    aprMetaCache.set(mapId, meta);
    return meta;
}

function getAprPageField(mapId, meta, fieldName, key1) {
    if (!meta.pagesIndex) {
        const pagesIndex = { grid: new Map(), height: new Map(), floor: new Map() };
        // Parse packed.floor / packed.grid / packed.height region pointers stored in Nav<id>.lua
        const navLuaPath = path.join(meta.navDir, `Nav${mapId}.lua`);
        if (fs.existsSync(navLuaPath)) {
            const navRaw = fs.readFileSync(navLuaPath, "utf8");
            for (const fn of ["grid", "height", "floor"]) {
                const startRe = new RegExp(`\\["${fn}"\\]=\\{`);
                const sm = startRe.exec(navRaw);
                if (!sm) continue;
                const braceStart = sm.index + sm[0].length;
                const braceEnd = navRaw.indexOf("}", braceStart);
                if (braceEnd < 0) continue;
                const body = navRaw.slice(braceStart, braceEnd);
                const ptrRe = /\[(\d+)\]=(\d+)/g;
                let pm;
                while ((pm = ptrRe.exec(body)) !== null) {
                    pagesIndex[fn].set(parseInt(pm[1], 10), pm[2]);
                }
            }
        }
        // Parse inline blocks and additional pointers in Pages<id>_*.lua
        const pageFiles = fs.readdirSync(meta.navDir).filter((f) => f.startsWith(`Pages${mapId}_`) && f.endsWith(".lua"));
        const re = /D\.packed\.(grid|height|floor)\[(\d+)\]=(\{[^}]*\}|\d+)/g;
        for (const f of pageFiles) {
            const raw = fs.readFileSync(path.join(meta.navDir, f), "utf8");
            re.lastIndex = 0;
            let m;
            while ((m = re.exec(raw)) !== null) {
                pagesIndex[m[1]].set(parseInt(m[2], 10), m[3]);
            }
        }
        meta.pagesIndex = pagesIndex;
    }
    const spec = meta.pagesIndex[fieldName]?.get(key1);
    if (!spec) return null;
    if (spec[0] === "{") {
        // Inline base64-zlib blocks
        const out = [];
        for (const bm of spec.matchAll(/"([^"]+)"/g)) {
            out.push(zlib.inflateSync(Buffer.from(bm[1], "base64")));
        }
        return out.length > 0 ? Buffer.concat(out) : Buffer.alloc(0);
    }
    // Numeric region id pointer -> Region<mapId>_<id>.lua
    const regionId = parseInt(spec, 10);
    const rk = `${mapId}_${regionId}`;
    let reg = aprRegionCache.get(rk);
    if (!reg) {
        const rPath = path.join(meta.navDir, `Region${mapId}_${regionId}.lua`);
        if (!fs.existsSync(rPath)) return null;
        const raw = fs.readFileSync(rPath, "utf8");
        const m = raw.match(/\]\s*=\s*"([\s\S]*)"\s*$/);
        if (!m) return null;
        const buf = unescapeLuaString(m[1]);
        const split = buf.indexOf(0x3a);
        if (split < 0) return null;
        const names = buf.subarray(0, split).toString("ascii").split(",");
        const entries = {};
        let cur = split + 1;
        while (cur < buf.length) {
            const field = buf[cur];
            const k = (buf[cur + 1] << 16) | (buf[cur + 2] << 8) | buf[cur + 3];
            const blocks = buf[cur + 4];
            cur += 5;
            const fn = names[field - 1];
            if (!entries[fn]) entries[fn] = new Map();
            entries[fn].set(k, { cur, blocks });
            const nb = Math.max(1, blocks);
            for (let b = 0; b < nb; b++) {
                const len = (buf[cur] << 16) | (buf[cur + 1] << 8) | buf[cur + 2];
                cur += 3 + len;
            }
        }
        reg = { buf, entries };
        aprRegionCache.set(rk, reg);
    }
    const fp = reg.entries[`packed.${fieldName}`]?.get(key1);
    if (!fp) return null;
    const out = [];
    let p = fp.cur;
    for (let b = 0; b < Math.max(1, fp.blocks); b++) {
        const len = (reg.buf[p] << 16) | (reg.buf[p + 1] << 8) | reg.buf[p + 2];
        if (len > 0) {
            const raw = reg.buf.subarray(p + 3, p + 3 + len).toString("ascii");
            out.push(zlib.inflateSync(Buffer.from(raw, "base64")));
        }
        p += 3 + len;
    }
    return out.length > 0 ? Buffer.concat(out) : Buffer.alloc(0);
}

function getAprSurfaceHeights(mapId, x, y) {
    const meta = loadAprMapMeta(mapId);
    if (!meta) return null;
    const gx = Math.floor((x - meta.x0) / meta.unit);
    const gy = Math.floor((y - meta.y0) / meta.unit);
    const cells = meta.cells;
    if (gx < 0 || gy < 0 || gx >= meta.nx * cells || gy >= meta.ny * cells) return null;
    const key = Math.floor(gx / cells) * meta.ny + Math.floor(gy / cells);
    const cell = (gx % cells) * cells + (gy % cells);

    const tk = `${mapId}_${key}`;
    let tile = aprTileCache.get(tk);
    if (tile === undefined) {
        const gridBuf = getAprPageField(mapId, meta, "grid", key + 1);
        const heightBuf = getAprPageField(mapId, meta, "height", key + 1);
        if (!gridBuf || !heightBuf) {
            aprTileCache.set(tk, null);
            return null;
        }
        const floorBuf = getAprPageField(mapId, meta, "floor", key + 1);
        const count = cells * cells;
        const bits = aprRuns(gridBuf, count);
        const z = new Float32Array(count);
        z.fill(NaN);
        let p = 0, remaining = 0, delta = 0, last = 0;
        for (let c = 0; c < count; c++) {
            if (bits[c] >= 16) {
                const pred = (c % cells > 0 && !Number.isNaN(z[c - 1])) ? z[c - 1]
                    : (c >= cells && !Number.isNaN(z[c - cells])) ? z[c - cells]
                    : last;
                if (remaining === 0) {
                    const code = B64_DIG[heightBuf[p++]];
                    if (code === 47) {
                        const raw = aprNumber(heightBuf, p, 2);
                        p += 2;
                        last = (raw - 2048) * meta.zstep;
                        delta = 0;
                    } else {
                        delta = (code - 23) * meta.zstep;
                        while (p < heightBuf.length && B64_DIG[heightBuf[p]] >= 48) {
                            remaining += B64_DIG[heightBuf[p++]] - 47;
                        }
                        last = pred + delta;
                    }
                } else {
                    remaining--;
                    last = pred + delta;
                }
                z[c] = last;
            }
        }
        if (p !== heightBuf.length || remaining !== 0) {
            throw new Error(`APR height decode mismatch on map ${mapId} key ${key}: p=${p}/${heightBuf.length} rem=${remaining}`);
        }
        const layers = new Map();
        if (floorBuf && floorBuf.length > 0) {
            let [fCount, cursor] = aprColumn(floorBuf, 0);
            const fCells = new Int32Array(fCount);
            let fCell = -1;
            for (let i = 0; i < fCount; i++) {
                const [gap, c1] = aprColumn(floorBuf, cursor);
                cursor = c1;
                fCell += gap + 1;
                fCells[i] = fCell;
            }
            const countsStart = cursor;
            let totalLayers = 0;
            for (let i = 0; i < fCount; i++) totalLayers += B64_DIG[floorBuf[countsStart + i]];
            cursor = countsStart + fCount + totalLayers;
            let firstH = 0;
            for (let i = 0; i < fCount; i++) {
                const base = fCells[i];
                const len = B64_DIG[floorBuf[countsStart + i]];
                let curZ = firstH;
                const arr = [];
                for (let l = 0; l < len; l++) {
                    const [d, c1] = aprColumn(floorBuf, cursor);
                    cursor = c1;
                    curZ += aprSigned(d);
                    if (l === 0) firstH = curZ;
                    arr.push(curZ);
                }
                layers.set(base, arr);
            }
        }
        tile = { z, layers, bits };
        aprTileCache.set(tk, tile);
    }
    if (!tile) return null;
    const out = [];
    const baseZ = Number.isNaN(tile.z[cell]) ? null : tile.z[cell];
    if (baseZ !== null) out.push(baseZ);
    const extra = tile.layers.get(cell);
    if (extra) for (const lz of extra) out.push(lz);
    out.sort((a, b) => a - b);
    // Exact center of the APR grid cell containing (x, y)
    const cx = meta.x0 + (gx + 0.5) * meta.unit;
    const cy = meta.y0 + (gy + 0.5) * meta.unit;
    return { zs: out, baseZ, layers: extra || [], bits: tile.bits[cell], key, cell, cx, cy, zstep: meta.zstep };
}

function computeAABB(triArrays) {
    let minX = Infinity, minY = Infinity, minZ = Infinity;
    let maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
    for (const arr of triArrays) {
        for (let i = 0; i < arr.length; i += 3) {
            const x = arr[i], y = arr[i + 1], z = arr[i + 2];
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            if (z < minZ) minZ = z;
            if (z > maxZ) maxZ = z;
        }
    }
    return { minX, minY, minZ, maxX, maxY, maxZ };
}

function writeObj(filePath, triArrays) {
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    const lines = [];
    let vIdx = 1;
    for (const { label, arr } of triArrays) {
        lines.push(`o ${label}`);
        for (let i = 0; i < arr.length; i += 9) {
            lines.push(`v ${arr[i].toFixed(3)} ${arr[i + 1].toFixed(3)} ${arr[i + 2].toFixed(3)}`);
            lines.push(`v ${arr[i + 3].toFixed(3)} ${arr[i + 4].toFixed(3)} ${arr[i + 5].toFixed(3)}`);
            lines.push(`v ${arr[i + 6].toFixed(3)} ${arr[i + 7].toFixed(3)} ${arr[i + 8].toFixed(3)}`);
            lines.push(`f ${vIdx} ${vIdx + 1} ${vIdx + 2}`);
            vIdx += 3;
        }
    }
    fs.writeFileSync(filePath, lines.join("\n"));
}

const args = new Set(process.argv.slice(2));
const exportObj = args.has("--export-obj");
const verify = args.has("--verify");

const casc = openCasc();
const { maps } = loadMaps(casc);
const mapById = new Map(maps.map((m) => [m.id, m]));

const wdtCache = new Map();
function getWdt(mapId) {
    if (wdtCache.has(mapId)) return wdtCache.get(mapId);
    const m = mapById.get(mapId);
    if (!m || !m.wdtFileDataID) return null;
    const buf = casc.readFDID(m.wdtFileDataID);
    if (!buf) return null;
    const wdt = parseWdt(buf);
    wdtCache.set(mapId, wdt);
    return wdt;
}

console.log("=== Phase 1 Tile Extraction & Ground-Truth Verification ===");

const allPoints = [...LANDMARKS];
const extractedTiles = new Map();

// Find a populated (non-all-holes) tile on Map 2991 (Zephras Isle) and pick a triangle inside Nav2991's walkable grid
const wdt2991 = getWdt(2991);
if (wdt2991) {
    console.log(`Map 2991 (Zephras Isle): ${wdt2991.tiles.size} active ADT tiles (hasMaid=${wdt2991.hasMaid})`);
    let picked = null;
    for (const wt of wdt2991.tiles.values()) {
        const td = extractAdtTile(casc, wt);
        if (!td || (td.terrainTris.length === 0 && td.wmoTris.length === 0)) continue;
        const tk = `2991_${wt.tx}_${wt.ty}`;
        extractedTiles.set(tk, td);
        const sampleArr = td.terrainTris.length > 0 ? td.terrainTris : td.wmoTris;
        // Sample triangles across the tile until we find one where APR Nav2991 also has a walkable surface
        const totalTris = sampleArr.length / 9;
        const stride = Math.max(1, Math.floor(totalTris / 200));
        for (let ti = 0; ti < totalTris; ti += stride) {
            const idx = ti * 9;
            const sx = (sampleArr[idx] + sampleArr[idx + 3] + sampleArr[idx + 6]) / 3;
            const sy = (sampleArr[idx + 1] + sampleArr[idx + 4] + sampleArr[idx + 7]) / 3;
            const apr = getAprSurfaceHeights(2991, sx, sy);
            if (apr && apr.zs.length > 0) {
                picked = {
                    name: `Zephras Isle (Map 2991 tile ${wt.tx}_${wt.ty})`,
                    mapId: 2991,
                    x: Number(sx.toFixed(2)),
                    y: Number(sy.toFixed(2)),
                };
                break;
            }
        }
        if (picked) break;
    }
    if (picked) allPoints.push(picked);
}

for (const pt of allPoints) {
    const wdt = getWdt(pt.mapId);
    if (!wdt) {
        console.log(`WARN: No WDT for map ${pt.mapId}`);
        continue;
    }
    const { tx, ty } = worldToTile(pt.x, pt.y);
    const tk = `${pt.mapId}_${tx}_${ty}`;
    if (!extractedTiles.has(tk)) {
        const wdtTile = wdt.tiles.get(`${tx}_${ty}`);
        if (!wdtTile) {
            console.log(`WARN: Tile (${tx}, ${ty}) not in WDT for map ${pt.mapId} (${pt.name})`);
            continue;
        }
        const tileData = extractAdtTile(casc, wdtTile);
        if (!tileData) {
            console.log(`WARN: Failed to extract ADT ${tk}`);
            continue;
        }
        extractedTiles.set(tk, tileData);
    }
    const tileData = extractedTiles.get(tk);
    if (!tileData.__printed) {
        tileData.__printed = true;
        const aabb = computeAABB([tileData.terrainTris, tileData.wmoTris, tileData.m2Tris]);
        console.log(
            `\n[Tile ${tk}] (${pt.name}) extracted in ${tileData.extractMs}ms:\n` +
            `  MCNK=${tileData.mcnkCount}  terrainTris=${tileData.terrainTris.length / 9} (skippedHoles=${tileData.skippedHoleTris})  waterQuads=${tileData.waterQuads.length}\n` +
            `  wmoPlacements=${tileData.wmoPlacements.length} (loaded=${tileData.wmoInstancesLoaded}, tris=${tileData.wmoTris.length / 9}, interiorDoodads=${tileData.wmoDoodadInstances})\n` +
            `  m2Placements=${tileData.m2Placements.length} (colLoaded=${tileData.m2InstancesLoaded}, tris=${tileData.m2Tris.length / 9})  textures=${tileData.textureCount}\n` +
            `  AABB: X[${aabb.minX.toFixed(1)}, ${aabb.maxX.toFixed(1)}] Y[${aabb.minY.toFixed(1)}, ${aabb.maxY.toFixed(1)}] Z[${aabb.minZ.toFixed(1)}, ${aabb.maxZ.toFixed(1)}]`
        );
        if (exportObj && pt.mapId === 0 && tx === 30 && ty === 48) {
            const objPath = path.join(SCRATCH_DIR, `stormwind_${tx}_${ty}.obj`);
            writeObj(objPath, [
                { label: "terrain", arr: tileData.terrainTris },
                { label: "wmo", arr: tileData.wmoTris },
                { label: "m2", arr: tileData.m2Tris },
            ]);
            console.log(`  Exported OBJ -> ${objPath}`);
        }
    }
}

console.log("\n=== Ground-Truth Z Cross-Check (ChronoNav Float32 vs LibAPRNavigation-1.0 zstep=2) ===");
const fmt = (arr) => arr.map((z) => z.toFixed(2)).join(", ") || "none";
let flatCompared = 0;
let flatPassed = 0;
let flatMaxDelta = 0;
let flatSumDelta = 0;
let cellCompared = 0;
let cellPassed = 0;
const failures = [];

for (const pt of allPoints) {
    const { tx, ty } = worldToTile(pt.x, pt.y);
    const tk = `${pt.mapId}_${tx}_${ty}`;
    const td = extractedTiles.get(tk);
    if (!td) continue;
    const tHits = raycastVertical([td.terrainTris], pt.x, pt.y);
    const wHits = raycastVertical([td.wmoTris], pt.x, pt.y);
    const mHits = raycastVertical([td.m2Tris], pt.x, pt.y);
    const ourAll = [...tHits, ...wHits, ...mHits].sort((a, b) => a - b);

    const waterHits = [];
    for (const wq of td.waterQuads) {
        const minX = Math.min(wq.qx0, wq.qx1), maxX = Math.max(wq.qx0, wq.qx1);
        const minY = Math.min(wq.qy0, wq.qy1), maxY = Math.max(wq.qy0, wq.qy1);
        if (pt.x >= minX && pt.x <= maxX && pt.y >= minY && pt.y <= maxY) {
            waterHits.push(Number(((wq.z00 + wq.z10 + wq.z01 + wq.z11) / 4).toFixed(2)));
        }
    }

    const apr = getAprSurfaceHeights(pt.mapId, pt.x, pt.y);
    let status = "NO_APR";
    let extraNote = "";
    if (apr && apr.zs.length > 0) {
        const tCC = raycastVertical([td.terrainTris], apr.cx, apr.cy);
        const wCC = raycastVertical([td.wmoTris], apr.cx, apr.cy);
        const mCC = raycastVertical([td.m2Tris], apr.cx, apr.cy);
        const ccHits = [...tCC, ...wCC, ...mCC].sort((a, b) => a - b);
        const az = apr.zs[0];

        // Exact cell-center delta
        let ccDelta = Infinity;
        for (const oz of ccHits) {
            const d = Math.abs(oz - az);
            if (d < ccDelta) ccDelta = d;
        }
        // Sample the 4.17x4.17 yd APR cell footprint to detect steep slopes / roof ridges
        const half = (TILE_SIZE / 128) * 0.5;
        let cellMin = Infinity, cellMax = -Infinity, cellDelta = Infinity;
        for (const dx of [-half, -half * 0.5, 0, half * 0.5, half]) {
            for (const dy of [-half, -half * 0.5, 0, half * 0.5, half]) {
                const hs = raycastVertical([td.terrainTris, td.wmoTris, td.m2Tris], apr.cx + dx, apr.cy + dy);
                for (const oz of hs) {
                    if (oz < cellMin) cellMin = oz;
                    if (oz > cellMax) cellMax = oz;
                    const d = Math.abs(oz - az);
                    if (d < cellDelta) cellDelta = d;
                }
            }
        }
        const tol = Math.max(0.5, (apr.zstep || 2) * 0.5 + 0.05); // ±1.05 yd for APR zstep=2
        const isFlat = (cellMax - cellMin) <= 3.0 && wHits.length <= 1;
        if (isFlat) {
            flatCompared++;
            flatSumDelta += ccDelta;
            if (ccDelta > flatMaxDelta) flatMaxDelta = ccDelta;
            if (ccDelta <= tol) {
                flatPassed++;
                status = `PASS [flat] (Δcc=${ccDelta.toFixed(3)} yd, round2=${Math.round(ccHits.reduce((b, z) => Math.abs(z - az) < Math.abs(b - az) ? z : b, Infinity) / 2) * 2})`;
            } else {
                status = `FAIL [flat] (Δcc=${ccDelta.toFixed(3)} yd, tol=${tol.toFixed(2)})`;
                failures.push({ name: pt.name, bestDelta: ccDelta, apr: apr.zs, ours: ccHits });
            }
        } else {
            cellCompared++;
            const cellTol = (apr.zstep || 2) + 0.05;
            extraNote = ` | cellZ=[${cellMin.toFixed(2)}..${cellMax.toFixed(2)}] Δcell=${cellDelta.toFixed(3)} yd`;
            if (cellDelta <= cellTol) {
                cellPassed++;
                status = `PASS [slope/roof] (Δcell=${cellDelta.toFixed(3)} yd)`;
            } else {
                status = `FAIL [slope/roof] (Δcell=${cellDelta.toFixed(3)} yd, tol=${cellTol.toFixed(2)})`;
                failures.push({ name: pt.name, bestDelta: cellDelta, apr: apr.zs, ours: ccHits });
            }
        }
    }

    console.log(
        `  ${pt.name} (${pt.mapId}: ${pt.x}, ${pt.y}) [tile ${tx}_${ty}] -> ${status}\n` +
        `    ours terrain=[${fmt(tHits)}]  WMO=[${fmt(wHits)}]  M2=[${fmt(mHits)}]` +
        (waterHits.length ? `  water=[${waterHits.join(", ")}]` : "") + "\n" +
        `    APR  surfaces=[${apr ? fmt(apr.zs) : "n/a"}]` +
        (apr ? ` (base=${apr.baseZ ?? "none"}, layers=[${fmt(apr.layers)}], bits=${apr.bits})${extraNote}` : "")
    );
}

const meanFlat = flatCompared > 0 ? flatSumDelta / flatCompared : 0;
console.log(
    `\nSummary:\n` +
    `  Flat/outdoor/primary-WMO exact cell-center: ${flatPassed}/${flatCompared} PASS (mean |Δ|=${meanFlat.toFixed(3)} yd, max |Δ|=${flatMaxDelta.toFixed(3)} yd; APR zstep=2 half-bin=1.00 yd)\n` +
    `  Steep/multi-story WMO cell-footprint:       ${cellPassed}/${cellCompared} PASS (within 1 zstep=2 yd of APR quantized cell)`
);
clearGeometryCaches();
casc.close();

if (verify && (flatCompared === 0 || failures.length > 0)) {
    console.error("Verification FAILED:", failures.map((f) => `${f.name} (Δ=${f.bestDelta.toFixed(3)})`).join(", "));
    process.exit(1);
}
