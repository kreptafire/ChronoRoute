// Automated 3D Ground-Truth Indoor/Outdoor Pathing Validator for ChronoNav.
// Extracts real POIs (trainers, vendors, bankers, questgivers, turn-ins, objectives) across all
// 6 race/architecture styles including Night Elf open-plan buildings, caves, mines, barrow dens,
// towers, keeps, and capitals; runs the real Lua ChronoNav.Route engine; and validates every
// returned path against exact raw CASC 3D collision triangles (terrain + WMO + M2).
//
// Usage (run from ChronoRoute addon root):
//   node tools/chrononav/validate_indoor_pois.mjs

import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { openCasc } from "./casc.mjs";
import { loadMaps } from "./db2.mjs";
import { parseWdt, extractAdtTile, clearGeometryCaches } from "./map_geometry.mjs";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ADDON_ROOT = path.resolve(__dirname, "..", "..");
const OUT_DIR = path.join(__dirname, "out");
const LUA_EXE = "D:\\Games\\World of Warcraft\\_addon_manager\\tools\\lua\\lua.exe";
const BATCH_LUA = path.join("tools", "chrononav", "run_route_batch.lua");

fs.mkdirSync(OUT_DIR, { recursive: true });

// Curated iconic multi-story / open-plan / cave landmarks guaranteed to be included
// alongside the QuestieDB/Graph_Forever/Trainer/Vendor dump.
const CURATED_LANDMARKS = [
    // Human (Map 0)
    { id: "cur:inn_bsmt", category: "Human_Buildings", label: "Goldshire Lion's Pride Inn Basement (Maximillian Crowe)", mapId: 0, uiMapID: 1429, wx: -9469.6, wy: -9.8, hintZ: 50.5 },
    { id: "cur:inn_up", category: "Human_Buildings", label: "Goldshire Lion's Pride Inn Upstairs", mapId: 0, uiMapID: 1429, wx: -9466.0, wy: 9.0, hintZ: 63.8 },
    { id: "cur:abbey_nw", category: "Human_Buildings", label: "Northshire Abbey North Wing", mapId: 0, uiMapID: 1429, wx: -8873.5, wy: -184.4, hintZ: 82.0 },
    { id: "cur:abbey_far", category: "Human_Buildings", label: "Northshire Abbey Far North Hall", mapId: 0, uiMapID: 1429, wx: -8858.0, wy: -187.0, hintZ: 82.0 },
    { id: "cur:echo_mine", category: "Caves_Mines_Barrows", label: "Echo Ridge Mine Deep Chamber", mapId: 0, uiMapID: 1429, wx: -8627.0, wy: -165.3, hintZ: 87.0 },
    { id: "cur:fargodeep", category: "Caves_Mines_Barrows", label: "Fargodeep Mine Lower Level", mapId: 0, uiMapID: 1429, wx: -9858.0, wy: 170.0, hintZ: 28.0 },
    { id: "cur:jasperlode", category: "Caves_Mines_Barrows", label: "Jasperlode Mine Interior", mapId: 0, uiMapID: 1429, wx: -9116.0, wy: -592.0, hintZ: 45.0 },
    { id: "cur:frostmane", category: "Caves_Mines_Barrows", label: "Frostmane Hold Cave", mapId: 0, uiMapID: 1426, wx: -5905.0, wy: -575.0, hintZ: 385.0 },
    { id: "cur:azora_top", category: "Human_Buildings", label: "Tower of Azora Top Study", mapId: 0, uiMapID: 1429, wx: -9550.8, wy: -706.5, hintZ: 100.3 },
    { id: "cur:sent_top", category: "Human_Buildings", label: "Sentinel Hill Tower Top", mapId: 0, uiMapID: 1436, wx: -10501.6, wy: 1026.6, hintZ: 93.0 },
    { id: "cur:sw_bank", category: "Human_Buildings", label: "Stormwind Bank Interior", mapId: 0, uiMapID: 1453, wx: -8918.0, wy: 624.0, hintZ: 99.5 },
    { id: "cur:sw_ah", category: "Human_Buildings", label: "Stormwind Auction House Interior", mapId: 0, uiMapID: 1453, wx: -8812.0, wy: 659.0, hintZ: 95.4 },
    { id: "cur:sw_mage", category: "Human_Buildings", label: "Stormwind Mage Tower Portal Room", mapId: 0, uiMapID: 1453, wx: -9010.0, wy: 870.0, hintZ: 148.3 },
    { id: "cur:sw_lamb", category: "Human_Buildings", label: "Stormwind Slaughtered Lamb Basement", mapId: 0, uiMapID: 1453, wx: -8977.0, wy: 1031.0, hintZ: 101.0 },
    // Undead (Map 0)
    { id: "cur:brill_inn", category: "Undead_Structures", label: "Brill Gallows' End Tavern", mapId: 0, uiMapID: 1420, wx: 2248.0, wy: 242.0, hintZ: 34.0 },
    // Night Elf (Map 1)
    { id: "cur:aldrassil", category: "NightElf_OpenPlan", label: "Shadowglen Aldrassil Treehouse", mapId: 1, uiMapID: 1438, wx: 10388.0, wy: 765.0, hintZ: 1320.0 },
    { id: "cur:dolanaar_inn", category: "NightElf_OpenPlan", label: "Dolanaar Inn (Open-Plan NE Building)", mapId: 1, uiMapID: 1438, wx: 9803.0, wy: 944.0, hintZ: 1309.0 },
    { id: "cur:banethil", category: "Caves_Mines_Barrows", label: "Ban'ethil Barrow Den Interior", mapId: 1, uiMapID: 1438, wx: 9975.0, wy: 1038.0, hintZ: 1295.0 },
    { id: "cur:darn_temple", category: "NightElf_OpenPlan", label: "Darnassus Temple of the Moon", mapId: 1, uiMapID: 1457, wx: 9662.0, wy: 2515.0, hintZ: 1360.0 },
    { id: "cur:auberdine_inn", category: "NightElf_OpenPlan", label: "Auberdine Inn (Open-Plan NE)", mapId: 1, uiMapID: 1439, wx: 6412.0, wy: 530.0, hintZ: 9.0 },
    { id: "cur:astranaar_pav", category: "NightElf_OpenPlan", label: "Astranaar Inn / Pavilion", mapId: 1, uiMapID: 1440, wx: 2816.0, wy: -328.0, hintZ: 107.0 },
    // Orc/Troll (Map 1)
    { id: "cur:rh_barracks", category: "Orc_Troll", label: "Razor Hill Barracks", mapId: 1, uiMapID: 1411, wx: 292.0, wy: -4740.0, hintZ: 10.0 },
    { id: "cur:bb_coven", category: "Caves_Mines_Barrows", label: "Burning Blade Coven (Durotar)", mapId: 1, uiMapID: 1411, wx: -255.0, wy: -4510.0, hintZ: 30.0 },
    { id: "cur:skull_rock", category: "Caves_Mines_Barrows", label: "Skull Rock Cave (Durotar)", mapId: 1, uiMapID: 1411, wx: 952.0, wy: -4750.0, hintZ: 25.0 },
    { id: "cur:org_cleft", category: "Caves_Mines_Barrows", label: "Orgrimmar Cleft of Shadow", mapId: 1, uiMapID: 1454, wx: 1806.0, wy: -4355.0, hintZ: -15.0 },
    { id: "cur:venture_mine", category: "Caves_Mines_Barrows", label: "Venture Co. Mine (Mulgore)", mapId: 1, uiMapID: 1412, wx: -1835.0, wy: -395.0, hintZ: -10.0 },
];

const TILE_SIZE = 533.3333333333334;
const WORLD_HALF = 32 * TILE_SIZE;
function worldToTile(x, y) {
    return [
        Math.floor((WORLD_HALF - y) / TILE_SIZE),
        Math.floor((WORLD_HALF - x) / TILE_SIZE),
    ];
}

// Vertical raycast returning hits { z, nzu, src } sorted ascending, deduped within 0.1 yd
function raycastVerticalWithNormals(tileDataList, x, y) {
    const hits = [];
    for (const td of tileDataList) {
        if (!td) continue;
        for (const [arr, src] of [
            [td.terrainTris, "terrain"],
            [td.wmoTris, "wmo"],
            [td.m2Tris, "m2"],
        ]) {
            if (!arr) continue;
            for (let i = 0; i < arr.length; i += 9) {
                const ax = arr[i], ay = arr[i + 1], az = arr[i + 2];
                const bx = arr[i + 3], by = arr[i + 4], bz = arr[i + 5];
                const cx = arr[i + 6], cy = arr[i + 7], cz = arr[i + 8];
                const minX = ax < bx ? (ax < cx ? ax : cx) : (bx < cx ? bx : cx);
                if (x < minX) continue;
                const maxX = ax > bx ? (ax > cx ? ax : cx) : (bx > cx ? bx : cx);
                if (x > maxX) continue;
                const minY = ay < by ? (ay < cy ? ay : cy) : (by < cy ? by : cy);
                if (y < minY) continue;
                const maxY = ay > by ? (ay > cy ? ay : cy) : (by > cy ? by : cy);
                if (y > maxY) continue;

                const v0x = bx - ax, v0y = by - ay;
                const v1x = cx - ax, v1y = cy - ay;
                const det = v0x * v1y - v1x * v0y;
                if (Math.abs(det) < 1e-8) continue;
                const invDet = 1 / det;
                const dx = x - ax, dy = y - ay;
                const u = (dx * v1y - v1x * dy) * invDet;
                if (u < -1e-4 || u > 1 + 1e-4) continue;
                const v = (v0x * dy - dx * v0y) * invDet;
                if (v < -1e-4 || u + v > 1 + 1e-4) continue;
                const z = az + u * (bz - az) + v * (cz - az);

                const v0z = bz - az, v1z = cz - az;
                const nx = v0y * v1z - v0z * v1y;
                const ny = v0z * v1x - v0x * v1z;
                const nz = v0x * v1y - v0y * v1x;
                const len = Math.hypot(nx, ny, nz);
                if (len < 1e-6) continue;
                hits.push({ z, nzu: nz / len, src });
            }
        }
    }
    hits.sort((a, b) => a.z - b.z);
    const dedup = [];
    for (const h of hits) {
        if (dedup.length === 0 || h.z - dedup[dedup.length - 1].z > 0.1 || Math.abs(h.nzu - dedup[dedup.length - 1].nzu) > 0.3) {
            dedup.push(h);
        }
    }
    return dedup;
}

// Classify whether (x, y) has an indoor/covered floor with a ceiling >= 2.2 yd above it.
function inspectColumn(tileDataList, x, y, hintZ) {
    const hits = raycastVerticalWithNormals(tileDataList, x, y);
    if (hits.length === 0) return null;
    const walkableFloors = [];
    let roofSrc = null;
    let roofZ = -Infinity;
    for (let i = 0; i < hits.length; i++) {
        const h = hits[i];
        if (h.nzu < 0.45) continue;
        // Check if there is any solid surface >= 2.2 yd above this floor (any normal — underside or roof top!)
        // Ignore raw ADT dirt buried directly under elevated open-air WMO stone terraces (e.g. Darnassus)
        // unless there is an actual downward-facing ceiling underside between them.
        let ceilingAbove = null;
        for (let j = i + 1; j < hits.length; j++) {
            const top = hits[j];
            if (top.z >= h.z + 2.2 && top.z <= h.z + 120) {
                if (h.src === "terrain" && top.src === "wmo") {
                    let hasUnderside = false;
                    for (let k = i + 1; k <= j; k++) {
                        const mid = hits[k];
                        if (mid.z >= h.z + 2.0 && mid.z <= top.z + 0.5 && mid.nzu <= -0.45) {
                            hasUnderside = true;
                            break;
                        }
                    }
                    if (!hasUnderside) continue;
                }
                ceilingAbove = top;
                break;
            }
        }
        if (ceilingAbove) {
            // Avoid counting tiny overhanging trim or duplicate hits within 1.5 yd
            if (walkableFloors.length === 0 || h.z - walkableFloors[walkableFloors.length - 1].z >= 1.5) {
                walkableFloors.push({ z: h.z, src: h.src, ceilZ: ceilingAbove.z, ceilSrc: ceilingAbove.src });
            }
        }
        if (h.z > roofZ) {
            roofZ = h.z;
            roofSrc = h.src;
        }
    }
    if (walkableFloors.length === 0) {
        // Outdoor column
        return { isIndoor: false, topWalkZ: roofZ > -Infinity ? roofZ : hits[hits.length - 1].z, topSrc: roofSrc, hits };
    }
    // Pick primaryFloor: if hintZ is provided pick closest; otherwise skip buried terrain/canal floor
    // when a higher WMO building floor exists >= 10 yd above it (e.g. Stormwind/Orgrimmar under-city terrain).
    let primaryFloor = walkableFloors[0];
    if (Number.isFinite(hintZ)) {
        let bestD = Infinity;
        for (const f of walkableFloors) {
            const d = Math.abs(f.z - hintZ);
            if (d < bestD) { bestD = d; primaryFloor = f; }
        }
    } else if (walkableFloors.length > 1 && walkableFloors[0].src === "terrain") {
        for (let fi = 1; fi < walkableFloors.length; fi++) {
            const f = walkableFloors[fi];
            if (f.src === "wmo" && f.z - walkableFloors[0].z >= 10.0) {
                primaryFloor = f;
                break;
            }
        }
    }
    const highestTop = hits[hits.length - 1];
    return {
        isIndoor: true,
        floors: walkableFloors,
        primaryFloor,
        roofZ: highestTop.z,
        roofSrc: highestTop.src,
        hasTerrainRoof: walkableFloors.some((f) => f.ceilSrc === "terrain"),
        hits,
    };
}

// Fast 2D spatial hash of solid non-walkable wall triangles (|nzu| < 0.48) for Möller-Trumbore segment tests
const CELL_SIZE = 4;
function buildWallIndex(tileDataList) {
    const cells = new Map();
    const tris = []; // flat array of objects { ax,ay,az, bx,by,bz, cx,cy,cz, minZ, maxZ, src }
    let skippedTiny = 0;

    function addArray(arr, src) {
        if (!arr) return;
        for (let i = 0; i < arr.length; i += 9) {
            const ax = arr[i], ay = arr[i + 1], az = arr[i + 2];
            const bx = arr[i + 3], by = arr[i + 4], bz = arr[i + 5];
            const cx = arr[i + 6], cy = arr[i + 7], cz = arr[i + 8];
            const ux = bx - ax, uy = by - ay, uz = bz - az;
            const vx = cx - ax, vy = cy - ay, vz = cz - az;
            const nx = uy * vz - uz * vy;
            const ny = uz * vx - ux * vz;
            const nz = ux * vy - uy * vx;
            const twiceArea = Math.hypot(nx, ny, nz);
            if (twiceArea < 0.16) { skippedTiny++; continue; } // < 0.08 yd² decorative sliver
            const nzu = Math.abs(nz / twiceArea);
            if (nzu >= 0.48) continue; // walkable floor or gentle slope, not a wall
            const minZ = Math.min(az, bz, cz);
            const maxZ = Math.max(az, bz, cz);
            if (maxZ - minZ < 0.35) continue; // curb / low trim
            const tid = tris.length;
            tris.push({ ax, ay, az, bx, by, bz, cx, cy, cz, minZ, maxZ, src });
            const ix0 = Math.floor(Math.min(ax, bx, cx) / CELL_SIZE);
            const ix1 = Math.floor(Math.max(ax, bx, cx) / CELL_SIZE);
            const iy0 = Math.floor(Math.min(ay, by, cy) / CELL_SIZE);
            const iy1 = Math.floor(Math.max(ay, by, cy) / CELL_SIZE);
            if ((ix1 - ix0 + 1) * (iy1 - iy0 + 1) > 400) continue; // skip absurd giant proxy planes
            for (let ix = ix0; ix <= ix1; ix++) {
                for (let iy = iy0; iy <= iy1; iy++) {
                    const k = (ix + 8192) * 16384 + (iy + 8192);
                    let arrCell = cells.get(k);
                    if (!arrCell) { arrCell = []; cells.set(k, arrCell); }
                    arrCell.push(tid);
                }
            }
        }
    }

    for (const td of tileDataList) {
        if (!td) continue;
        addArray(td.wmoTris, "wmo");
        addArray(td.m2Tris, "m2");
        addArray(td.terrainTris, "terrain");
    }
    return { cells, tris, skippedTiny };
}

// Double-sided Möller-Trumbore segment-triangle intersection (t in [tMin, tMax])
function segmentHitsWall(wallIdx, x0, y0, z0, x1, y1, z1, tMin = 0.0, tMax = 1.0, minClearTop = 1.65) {
    const dx = x1 - x0, dy = y1 - y0, dz = z1 - z0;
    const len = Math.hypot(dx, dy, dz);
    if (len < 1e-4) return null;
    const segMinZ = Math.min(z0, z1);
    const segMaxZ = Math.max(z0, z1);
    const ix0 = Math.floor(Math.min(x0, x1) / CELL_SIZE);
    const ix1 = Math.floor(Math.max(x0, x1) / CELL_SIZE);
    const iy0 = Math.floor(Math.min(y0, y1) / CELL_SIZE);
    const iy1 = Math.floor(Math.max(y0, y1) / CELL_SIZE);

    const { cells, tris } = wallIdx;
    const seen = new Set();
    let bestHit = null;

    // March 2D DDA cells along segment so long segments don't scan huge bounding boxes
    const steps = Math.max(1, Math.ceil(Math.hypot(x1 - x0, y1 - y0) / (CELL_SIZE * 0.75)));
    const visitedCells = new Set();
    for (let s = 0; s <= steps; s++) {
        const u = s / steps;
        const cx = x0 + dx * u;
        const cy = y0 + dy * u;
        const cix = Math.floor(cx / CELL_SIZE);
        const ciy = Math.floor(cy / CELL_SIZE);
        for (let ox = 0; ox <= 0; ox++) {
            const k = (cix + 8192) * 16384 + (ciy + 8192);
            if (visitedCells.has(k)) continue;
            visitedCells.add(k);
            const list = cells.get(k);
            if (!list) continue;
            for (let li = 0; li < list.length; li++) {
                const tid = list[li];
                if (seen.has(tid)) continue;
                seen.add(tid);
                const tr = tris[tid];
                // Ignore low jumpable walls/fences/ledges whose top is below segZ + minClearTop - 1.1
                if (tr.maxZ < segMinZ + (minClearTop - 1.1) || tr.minZ > segMaxZ + 0.1) continue;

                const e1x = tr.bx - tr.ax, e1y = tr.by - tr.ay, e1z = tr.bz - tr.az;
                const e2x = tr.cx - tr.ax, e2y = tr.cy - tr.ay, e2z = tr.cz - tr.az;
                const hx = dy * e2z - dz * e2y;
                const hy = dz * e2x - dx * e2z;
                const hz = dx * e2y - dy * e2x;
                const a = e1x * hx + e1y * hy + e1z * hz;
                if (a > -1e-7 && a < 1e-7) continue;
                const f = 1 / a;
                const sx = x0 - tr.ax, sy = y0 - tr.ay, sz = z0 - tr.az;
                const uu = f * (sx * hx + sy * hy + sz * hz);
                if (uu < 0 || uu > 1) continue;
                const qx = sy * e1z - sz * e1y;
                const qy = sz * e1x - sx * e1z;
                const qz = sx * e1y - sy * e1x;
                const vv = f * (dx * qx + dy * qy + dz * qz);
                if (vv < 0 || uu + vv > 1) continue;
                const t = f * (e2x * qx + e2y * qy + e2z * qz);
                if (t >= tMin && t <= tMax) {
                    const hitZ = z0 + dz * t;
                    // Double-check jumpable clearance at the exact hit point
                    if (tr.maxZ < hitZ + (minClearTop - 1.1)) continue;
                    if (!bestHit || t < bestHit.t) {
                        bestHit = {
                            t,
                            x: x0 + dx * t,
                            y: y0 + dy * t,
                            z: hitZ,
                            src: tr.src,
                            dist: t * len,
                        };
                    }
                }
            }
        }
    }
    return bestHit;
}

function main() {
    const tStart = performance.now();
    const poisTsv = path.join(OUT_DIR, "tmp_pois.tsv");
    const casesTsv = path.join(OUT_DIR, "tmp_cases.tsv");
    const resultsTsv = path.join(OUT_DIR, "tmp_results.tsv");
    const reportJson = path.join(OUT_DIR, "indoor_validation_report.json");

    console.log("1) Dumping real POIs from QuestieDB/Graph_Forever/Trainers/Vendors...");
    execFileSync(LUA_EXE, [BATCH_LUA, "--dump-pois", poisTsv], { cwd: ADDON_ROOT, stdio: "inherit" });

    // Parse POIs + merge curated landmarks
    const rawLines = fs.readFileSync(poisTsv, "utf8").split(/\r?\n/).slice(1).filter(Boolean);
    const allPois = [];
    for (const lm of CURATED_LANDMARKS) {
        const [tx, ty] = worldToTile(lm.wx, lm.wy);
        allPois.push({ ...lm, tx, ty, curated: true });
    }
    for (const line of rawLines) {
        const [id, category, label, mapId, uiMapID, tx, ty, wx, wy, hintZ] = line.split("\t");
        allPois.push({
            id, category, label,
            mapId: parseInt(mapId, 10),
            uiMapID: parseInt(uiMapID, 10),
            tx: parseInt(tx, 10),
            ty: parseInt(ty, 10),
            wx: parseFloat(wx),
            wy: parseFloat(wy),
            hintZ: hintZ === "nil" ? NaN : parseFloat(hintZ),
            curated: false,
        });
    }
    console.log(`   Total candidate POIs (curated + dumped): ${allPois.length}`);

    // Group POIs by tile and pick the top diverse tiles covering ALL 6 race/architecture styles
    const byTile = new Map();
    for (const p of allPois) {
        const k = `${p.mapId}:${p.tx}_${p.ty}`;
        if (!byTile.has(k)) byTile.set(k, { mapId: p.mapId, tx: p.tx, ty: p.ty, pois: [], categories: new Set(), hasCurated: false });
        const g = byTile.get(k);
        g.pois.push(p);
        g.categories.add(p.category);
        if (p.curated) g.hasCurated = true;
    }

    // Always include tiles with curated landmarks + richest tiles per category (cap 24 tiles for speed)
    const selectedTileKeys = new Set();
    const sortedTiles = [...byTile.entries()].sort((a, b) => {
        if (a[1].hasCurated !== b[1].hasCurated) return a[1].hasCurated ? -1 : 1;
        return b[1].pois.length - a[1].pois.length;
    });
    const catTileCount = new Map();
    for (const [k, g] of sortedTiles) {
        if (g.hasCurated) {
            selectedTileKeys.add(k);
            for (const c of g.categories) catTileCount.set(c, (catTileCount.get(c) || 0) + 1);
        }
    }
    for (const [k, g] of sortedTiles) {
        if (selectedTileKeys.size >= 24) break;
        if (selectedTileKeys.has(k)) continue;
        const primaryCat = [...g.categories][0];
        if ((catTileCount.get(primaryCat) || 0) < 5) {
            selectedTileKeys.add(k);
            catTileCount.set(primaryCat, (catTileCount.get(primaryCat) || 0) + 1);
        }
    }
    console.log(`2) Extracting raw CASC geometry for ${selectedTileKeys.size} representative tiles...`);

    const casc = openCasc();
    const { maps } = loadMaps(casc);
    const wdts = {};
    for (const mid of [0, 1]) {
        const info = maps.find((m) => m.id === mid);
        wdts[mid] = parseWdt(casc.readFDID(info.wdtFileDataID));
    }

    // Extract each needed tile + cache (plus adjacent tiles on demand for seam-crossing probes)
    const tileCache = new Map();
    function getTileData(mapId, tx, ty) {
        const k = `${mapId}:${tx}_${ty}`;
        if (tileCache.has(k)) return tileCache.get(k);
        const wt = wdts[mapId]?.tiles.get(`${tx}_${ty}`);
        if (!wt) { tileCache.set(k, null); return null; }
        const td = extractAdtTile(casc, wt);
        tileCache.set(k, td);
        return td;
    }

    // Pre-extract selected tiles
    for (const k of selectedTileKeys) {
        const g = byTile.get(k);
        getTileData(g.mapId, g.tx, g.ty);
    }

    // Build wall spatial indices per tile on demand
    const wallIdxCache = new Map();
    function getWallIdxForRegion(mapId, x, y, pad = 45) {
        const [tx0, ty0] = worldToTile(x - pad, y - pad);
        const [tx1, ty1] = worldToTile(x + pad, y + pad);
        const keys = [];
        for (let tx = Math.min(tx0, tx1); tx <= Math.max(tx0, tx1); tx++) {
            for (let ty = Math.min(ty0, ty1); ty <= Math.max(ty0, ty1); ty++) {
                keys.push(`${mapId}:${tx}_${ty}`);
            }
        }
        keys.sort();
        const ck = keys.join("|");
        if (wallIdxCache.has(ck)) return wallIdxCache.get(ck);
        const tds = [];
        for (const k of keys) {
            const [m, txy] = k.split(":");
            const [tx, ty] = txy.split("_").map(Number);
            const td = getTileData(Number(m), tx, ty);
            if (td) tds.push(td);
        }
        const idx = buildWallIndex(tds);
        wallIdxCache.set(ck, { tds, idx });
        return { tds, idx };
    }

    // Filter to verified indoor/covered POIs, capped per category for balanced coverage
    console.log("3) Verifying indoor/covered POIs against raw CASC roofs & ceilings...");
    const indoorByCat = new Map();
    const MAX_PER_CAT = {
        NightElf_OpenPlan: 35,
        Human_Buildings: 25,
        Dwarf_Cavern: 18,
        Undead_Structures: 18,
        Orc_Troll: 18,
        Tauren: 15,
        Caves_Mines_Barrows: 20,
    };

    for (const k of selectedTileKeys) {
        const g = byTile.get(k);
        for (const p of g.pois) {
            const catBucket = indoorByCat.get(p.category) || [];
            const maxCat = MAX_PER_CAT[p.category] || 20;
            if (!p.curated && catBucket.length >= maxCat) continue;

            const td = getTileData(p.mapId, p.tx, p.ty);
            if (!td) continue;
            const col = inspectColumn([td], p.wx, p.wy, p.hintZ);
            if (!col || !col.isIndoor) continue;

            // Classify cave/mine/barrow if terrain roof covers it and not already categorized
            let cat = p.category;
            if (col.hasTerrainRoof && cat !== "Caves_Mines_Barrows" && cat !== "Dwarf_Cavern") {
                cat = "Caves_Mines_Barrows";
            }
            const bucket = indoorByCat.get(cat) || [];
            if (!p.curated && bucket.length >= (MAX_PER_CAT[cat] || 20)) continue;
            bucket.push({ ...p, category: cat, col });
            indoorByCat.set(cat, bucket);
        }
    }

    const verifiedPois = [];
    for (const [cat, list] of indoorByCat.entries()) {
        console.log(`   ${cat.padEnd(22)}: ${list.length} verified indoor POIs`);
        for (const item of list) verifiedPois.push(item);
    }

    // 4) Generate outdoor -> indoor scenarios (up to 2 behind-wall + 1 open-approach per POI)
    console.log("4) Generating outdoor -> indoor scenarios...");
    const cases = [];
    const caseMeta = new Map();
    const angles = [0, 45, 90, 135, 180, 225, 270, 315].map((d) => (d * Math.PI) / 180);

    for (const p of verifiedPois) {
        const { tds, idx } = getWallIdxForRegion(p.mapId, p.wx, p.wy, 42);
        const targetZ = p.col.primaryFloor.z;
        const behindWall = [];
        const openApproach = [];

        for (const r of [24, 34]) {
            for (const ang of angles) {
                const sx = p.wx + Math.cos(ang) * r;
                const sy = p.wy + Math.sin(ang) * r;
                const scol = inspectColumn(tds, sx, sy, targetZ);
                if (!scol || scol.isIndoor) continue; // must be genuinely outdoors (open sky)
                const sz = scol.topWalkZ;
                if (!Number.isFinite(sz) || Math.abs(sz - targetZ) > 18) continue;
                const hit = segmentHitsWall(idx, sx, sy, sz + 1.1, p.wx, p.wy, targetZ + 1.1, 0.02, 0.98, 1.65);
                if (hit) {
                    if (behindWall.length < 2) behindWall.push({ sx, sy, sz, kind: "behind_wall" });
                } else {
                    if (openApproach.length < 1) openApproach.push({ sx, sy, sz, kind: "open_approach" });
                }
                if (behindWall.length >= 2 && openApproach.length >= 1) break;
            }
            if (behindWall.length >= 2 && openApproach.length >= 1) break;
        }

        const picked = [...behindWall, ...openApproach];
        if (picked.length === 0) continue;

        for (let si = 0; si < picked.length; si++) {
            const st = picked[si];
            for (const mode of ["live_2d", "exact_3d"]) {
                const cid = `${p.id}#${si}:${mode}`;
                cases.push({
                    id: cid,
                    mapId: p.mapId,
                    sx: st.sx,
                    sy: st.sy,
                    sz: mode === "exact_3d" ? st.sz : null,
                    sInd: false,
                    gx: p.wx,
                    gy: p.wy,
                    gz: mode === "exact_3d" ? targetZ : null,
                });
                caseMeta.set(cid, {
                    poiId: p.id,
                    label: p.label,
                    category: p.category,
                    uiMapID: p.uiMapID,
                    mode,
                    approach: st.kind,
                    mapId: p.mapId,
                    sx: st.sx, sy: st.sy, sz: st.sz,
                    gx: p.wx, gy: p.wy, targetZ,
                    validFloors: p.col.floors.map((f) => f.z),
                    roofZ: p.col.roofZ,
                });
            }
        }
    }

    const caseLines = ["caseId\tmapId\tsx\tsy\tsz\tsIndoors\tgx\tgy\tgz"];
    for (const c of cases) {
        caseLines.push([
            c.id, c.mapId,
            c.sx.toFixed(2), c.sy.toFixed(2), c.sz === null ? "nil" : c.sz.toFixed(2),
            String(c.sInd),
            c.gx.toFixed(2), c.gy.toFixed(2), c.gz === null ? "nil" : c.gz.toFixed(2),
        ].join("\t"));
    }
    fs.writeFileSync(casesTsv, caseLines.join("\n") + "\n");
    console.log(`   Generated ${cases.length} route scenarios (${cases.length / 2} starts x 2 modes).`);

    // 5) Run real Lua ChronoNav.Route engine
    console.log("5) Running real Lua ChronoNav.Route engine...");
    execFileSync(LUA_EXE, [BATCH_LUA, "--run-routes", casesTsv, resultsTsv], { cwd: ADDON_ROOT, stdio: "inherit" });

    // 6) Exact 3D Möller-Trumbore collision validation
    console.log("6) Validating every returned path against raw CASC 3D triangles...");
    const resLines = fs.readFileSync(resultsTsv, "utf8").split(/\r?\n/).slice(1).filter(Boolean);
    const stats = {}; // key: `${category}|${mode}`
    const failures = [];

    function getStat(cat, mode) {
        const k = `${cat}|${mode}`;
        if (!stats[k]) {
            stats[k] = {
                category: cat, mode, total: 0, pass: 0,
                NO_PATH: 0, WALL_CLIP: 0, STOPPED_OUTSIDE_WALL: 0,
                ROOF_SNAP: 0, ENDPOINT_TOO_FAR: 0, VERTICAL_TELEPORT: 0,
            };
        }
        return stats[k];
    }

    for (const line of resLines) {
        const [caseId, state, yardsStr, nPtsStr, ptsEncoded] = line.split("\t");
        const meta = caseMeta.get(caseId);
        if (!meta) continue;
        const st = getStat(meta.category, meta.mode);
        st.total++;

        const yards = parseFloat(yardsStr);
        const pts = ptsEncoded
            ? ptsEncoded.split(";").map((s) => {
                  const [x, y, z, mode] = s.split(",");
                  return { x: parseFloat(x), y: parseFloat(y), z: parseFloat(z), mode: mode || "walk" };
              })
            : [];

        const errs = [];
        let detail = {};

        if (state !== "ready" || pts.length < 2) {
            errs.push("NO_PATH");
            detail.state = state;
        } else {
            // Compute bounding pad for wall lookup covering full route
            let minX = meta.gx, maxX = meta.gx, minY = meta.gy, maxY = meta.gy;
            for (const p of pts) {
                if (p.x < minX) minX = p.x; if (p.x > maxX) maxX = p.x;
                if (p.y < minY) minY = p.y; if (p.y > maxY) maxY = p.y;
            }
            const midX = (minX + maxX) * 0.5;
            const midY = (minY + maxY) * 0.5;
            const pad = Math.min(80, Math.max(42, Math.hypot(maxX - minX, maxY - minY) * 0.6 + 8));
            const { idx } = getWallIdxForRegion(meta.mapId, midX, midY, pad);

            // Check every segment for wall clips & vertical teleports
            let wallHit = null;
            let vertTele = null;
            for (let i = 0; i < pts.length - 1; i++) {
                const a = pts[i], b = pts[i + 1];
                if (a.mode === "lift" || b.mode === "lift") continue;
                const d2d = Math.hypot(b.x - a.x, b.y - a.y);
                const dz = Math.abs(b.z - a.z);
                if (dz > 3.5 && d2d < 3.0 && !vertTele) {
                    vertTele = { seg: i, d2d: +d2d.toFixed(2), dz: +dz.toFixed(2), a, b };
                }
                if (d2d < 0.35) continue;
                // Inset slightly from endpoints to avoid touching corner vertices
                const inset = Math.min(0.2, 0.15 / Math.max(0.35, d2d));
                const hitChest = segmentHitsWall(idx, a.x, a.y, a.z + 1.1, b.x, b.y, b.z + 1.1, inset, 1 - inset, 1.65);
                const hitHead = hitChest || segmentHitsWall(idx, a.x, a.y, a.z + 1.6, b.x, b.y, b.z + 1.6, inset, 1 - inset, 1.65);
                if (hitHead && (!wallHit || hitHead.dist < wallHit.dist)) {
                    wallHit = { seg: i, height: hitChest ? "chest" : "head", ...hitHead };
                }
            }

            if (wallHit) {
                errs.push("WALL_CLIP");
                detail.wallHit = wallHit;
            }
            if (vertTele) {
                errs.push("VERTICAL_TELEPORT");
                detail.vertTele = vertTele;
            }

            const last = pts[pts.length - 1];
            const endDist = Math.hypot(last.x - meta.gx, last.y - meta.gy);
            detail.endDist = +endDist.toFixed(2);
            detail.endZ = +last.z.toFixed(2);
            detail.validFloors = meta.validFloors.map((z) => +z.toFixed(1));
            detail.roofZ = +meta.roofZ.toFixed(1);
            detail.yards = yards;

            // Check STOPPED_OUTSIDE_WALL
            if (endDist > 1.5) {
                const closeHit = segmentHitsWall(idx, last.x, last.y, last.z + 1.1, meta.gx, meta.gy, meta.targetZ + 1.1, 0.05, 0.95, 1.65);
                if (closeHit) {
                    errs.push("STOPPED_OUTSIDE_WALL");
                    detail.closeWallHit = closeHit;
                } else if (endDist > 6.0) {
                    errs.push("ENDPOINT_TOO_FAR");
                }
            }

            // Check ROOF_SNAP
            const nearValidFloor = meta.validFloors.some((fz) => Math.abs(last.z - fz) <= 3.5);
            if (!nearValidFloor && last.z >= meta.roofZ - 2.0 && meta.roofZ - Math.max(...meta.validFloors) >= 2.5) {
                errs.push("ROOF_SNAP");
            }
        }

        if (errs.length === 0) {
            st.pass++;
        } else {
            for (const e of errs) st[e]++;
            failures.push({
                caseId,
                category: meta.category,
                mode: meta.mode,
                approach: meta.approach,
                label: meta.label,
                errors: errs,
                start: [meta.sx, meta.sy, meta.sz].map((n) => +n.toFixed(1)),
                goal: [meta.gx, meta.gy, meta.targetZ].map((n) => +n.toFixed(1)),
                detail,
            });
        }
    }

    casc.close();
    clearGeometryCaches();

    // Clean summary printout
    console.log("\n=== 3D INDOOR/OUTDOOR PATH VALIDATION SCORECARD ===");
    const header =
        "Category".padEnd(22) + "Mode".padEnd(10) + "Pass/Tot".padEnd(12) +
        "Rate".padEnd(8) + "NOP".padStart(4) + "CLIP".padStart(5) + "STOP".padStart(5) +
        "ROOF".padStart(5) + "FAR".padStart(5) + "TELE".padStart(5);
    console.log(header);
    console.log("-".repeat(header.length));
    const statRows = Object.values(stats).sort((a, b) => a.category.localeCompare(b.category) || a.mode.localeCompare(b.mode));
    for (const r of statRows) {
        const rate = r.total ? `${((r.pass / r.total) * 100).toFixed(1)}%` : "n/a";
        console.log(
            r.category.padEnd(22) + r.mode.padEnd(10) + `${r.pass}/${r.total}`.padEnd(12) +
            rate.padEnd(8) + String(r.NO_PATH).padStart(4) + String(r.WALL_CLIP).padStart(5) +
            String(r.STOPPED_OUTSIDE_WALL).padStart(5) + String(r.ROOF_SNAP).padStart(5) +
            String(r.ENDPOINT_TOO_FAR).padStart(5) + String(r.VERTICAL_TELEPORT).padStart(5)
        );
    }

    console.log(`\nTotal failures: ${failures.length} / ${resLines.length} (elapsed ${((performance.now() - tStart) / 1000).toFixed(1)}s)`);
    const clipSrcCounts = { wmo: 0, m2: 0, terrain: 0 };
    for (const f of failures) {
        if (f.detail && f.detail.wallHit && f.detail.wallHit.src) {
            clipSrcCounts[f.detail.wallHit.src] = (clipSrcCounts[f.detail.wallHit.src] || 0) + 1;
        }
    }
    console.log(`WALL_CLIP by source: wmo=${clipSrcCounts.wmo} m2=${clipSrcCounts.m2} terrain=${clipSrcCounts.terrain}`);
    console.log("\n--- Sample Failures (top 30) ---");
    for (const f of failures.slice(0, 30)) {
        console.log(
            `[${f.category}|${f.mode}|${f.approach}] ${f.errors.join(",")} | ${f.label} | ` +
            `endZ=${f.detail.endZ} floors=${JSON.stringify(f.detail.validFloors)} roof=${f.detail.roofZ} ` +
            `endD=${f.detail.endDist} yd=${f.detail.yards} ` +
            (f.detail.wallHit ? `wall=${f.detail.wallHit.src}@(${f.detail.wallHit.x.toFixed(1)},${f.detail.wallHit.y.toFixed(1)},${f.detail.wallHit.z.toFixed(1)})` : "") +
            (f.detail.closeWallHit ? ` closeWall=${f.detail.closeWallHit.src}@(${f.detail.closeWallHit.x.toFixed(1)},${f.detail.closeWallHit.y.toFixed(1)},${f.detail.closeWallHit.z.toFixed(1)})` : "")
        );
    }

    fs.writeFileSync(reportJson, JSON.stringify({ stats: statRows, totalCases: resLines.length, totalFailures: failures.length, failures }, null, 2));
    console.log(`\nFull JSON report written to ${reportJson}`);
}

main();
