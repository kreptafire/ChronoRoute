// Parallel single-tile-per-ADT Recast 3D NavMesh baker for ChronoNav (clean-room, zero GPL).
// Uses recast-navigation WASM (zlib/MIT) at 1024×1024 voxels per 533.33 yd ADT (cs = 0.521 yd, ch = 0.25 yd).
// Single heightfield per ADT eliminates all internal sub-tile seams; Recast produces exact intra-tile adjacency.
//
// Usage:
//   node tools/chrononav/bake_navmesh.mjs --map 0 --tiles 29:31,47:49
//   node tools/chrononav/bake_navmesh.mjs --map 0 --all --workers 20

import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { Worker, isMainThread, parentPort, workerData } from "node:worker_threads";
import { fileURLToPath } from "node:url";
import {
    init as initRecast,
    Raw,
    Recast,
    RecastBuildContext,
    FloatArray,
    IntArray,
    UnsignedCharArray,
    allocHeightfield,
    freeHeightfield,
    createHeightfield,
    rasterizeTriangles,
    filterLowHangingWalkableObstacles,
    filterLedgeSpans,
    filterWalkableLowHeightSpans,
    allocCompactHeightfield,
    freeCompactHeightfield,
    buildCompactHeightfield,
    erodeWalkableArea,
    medianFilterWalkableArea,
    buildDistanceField,
    buildRegions,
    allocContourSet,
    freeContourSet,
    buildContours,
    allocPolyMesh,
    freePolyMesh,
    buildPolyMesh,
} from "recast-navigation";
import { openCasc } from "./casc.mjs";
import { loadMaps, loadGroundEffects } from "./db2.mjs";
import {
    parseWdt,
    extractAdtTile,
    TILE_SIZE,
    WORLD_HALF,
    clearGeometryCaches,
} from "./map_geometry.mjs";
import {
    AREA_NULL,
    AREA_GROUND,
    AREA_ROAD,
    AREA_ROUGH,
    AREA_SHALLOW,
    AREA_SWIM,
    AREA_INDOOR,
    QUANT_SCALE,
    MAX_VERTS_PER_POLY,
    NULL_NEIGHBOR,
    encodeCnv,
} from "./cnv_io.mjs";

// Temporary rasterization marker for exterior WMO surfaces resolved in CHF post-pass:
// covered (span.h <= 64 = 16 yd overhead roof) -> AREA_INDOOR, uncovered -> AREA_GROUND.
const AREA_WMO_EXT = 9;

const __filename = fileURLToPath(import.meta.url);
const OUT_ROOT = path.join(path.dirname(__filename), "out", "tiles");

// Single-tile-per-ADT Recast config (9× finer horizontally, 8× finer vertically than APR)
const TILE_VOXELS = 1536; // 1536×1536 interior voxels per 533.33 yd ADT tile
const CS = TILE_SIZE / TILE_VOXELS; // 0.347222 yd
const CH = 0.25; // 0.25 yd vertical resolution
const BORDER_VOXELS = 6; // 2.083 yd neighbor overlap margin
const BORDER_WORLD = BORDER_VOXELS * CS;
const WALKABLE_SLOPE_DEG = 55;
const WALKABLE_SLOPE_WMO_DEG = 62;
const COS_MAX_SLOPE = Math.cos((WALKABLE_SLOPE_DEG * Math.PI) / 180);
const COS_MAX_SLOPE_WMO = Math.cos((WALKABLE_SLOPE_WMO_DEG * Math.PI) / 180);
const COS_ROUGH_SLOPE = Math.cos((38 * Math.PI) / 180);
const WALKABLE_HEIGHT = 7; // 1.75 yd headroom (keeps spiral staircases open while blocking low gaps)
const WALKABLE_CLIMB = 4; // 1.0 yd step height (blocks low-window/crate climbs while keeping stairs connected)
const WALKABLE_RADIUS = 1; // 0.347 yd agent radius (matches WoW player 0.389 yd!)
const MAX_EDGE_LEN = 128; // ~44.4 yd bounded edges keep wallPoly localized without subdividing mountains/coasts
const MAX_SIMP_ERROR = 2.0; // voxels (~0.69 yd max wall-corner simplification error)
const MIN_REGION_AREA = 36; // 36 cells² (~4.34 yd²)
const MERGE_REGION_AREA = 128; // 128 cells² (~15.4 yd²)

// Detect harmful liquids (magma / slime) via common WoW LiquidType IDs
function isHarmfulLiquid(liquidType) {
    // 1=water, 2=ocean, 3=magma, 4=slime (repeating mod 4)
    const mod = liquidType % 4;
    return mod === 3 || mod === 0;
}

function buildWaterLookup(waterQuads) {
    if (!waterQuads || waterQuads.length === 0) return null;
    const cell = 8;
    const map = new Map();
    for (const q of waterQuads) {
        if (isHarmfulLiquid(q.liquidType)) continue;
        const x0 = Math.min(q.qx0, q.qx1), x1 = Math.max(q.qx0, q.qx1);
        const y0 = Math.min(q.qy0, q.qy1), y1 = Math.max(q.qy0, q.qy1);
        const z = Math.max(q.z00, q.z10, q.z01, q.z11);
        const ix0 = Math.floor(x0 / cell), ix1 = Math.floor(x1 / cell);
        const iy0 = Math.floor(y0 / cell), iy1 = Math.floor(y1 / cell);
        for (let ix = ix0; ix <= ix1; ix++) {
            for (let iy = iy0; iy <= iy1; iy++) {
                const k = (ix + 4096) * 8192 + (iy + 4096);
                let arr = map.get(k);
                if (!arr) { arr = []; map.set(k, arr); }
                arr.push(x0, y0, x1, y1, z);
            }
        }
    }
    return { cell, map };
}

function queryWaterZ(wl, x, y) {
    if (!wl) return null;
    const ix = Math.floor(x / wl.cell), iy = Math.floor(y / wl.cell);
    const arr = wl.map.get((ix + 4096) * 8192 + (iy + 4096));
    if (!arr) return null;
    let best = null;
    for (let i = 0; i < arr.length; i += 5) {
        if (x >= arr[i] && x <= arr[i + 2] && y >= arr[i + 1] && y <= arr[i + 3]) {
            if (best === null || arr[i + 4] > best) best = arr[i + 4];
        }
    }
    return best;
}

// Gather labeled triangles overlapping world rectangle [x0, x1] × [y0, y1]
// Converted to Recast coords: (rx = wy, ry = wz, rz = wx) — cyclic right-handed, det = +1!
function collectTileGeometry(tileList, x0, x1, y0, y1, waterLookup) {
    const verts = [];
    const tris = [];
    const areas = [];
    let zMin = Infinity, zMax = -Infinity;

    function pushTri(ax, ay, az, bx, by, bz, cx, cy, cz, area) {
        const base = verts.length / 3;
        verts.push(ay, az, ax, by, bz, bx, cy, cz, cx); // WoW (x,y,z) -> Recast (y,z,x)
        tris.push(base, base + 1, base + 2);
        areas.push(area);
        if (az < zMin) zMin = az; if (az > zMax) zMax = az;
        if (bz < zMin) zMin = bz; if (bz > zMax) zMax = bz;
        if (cz < zMin) zMin = cz; if (cz > zMax) zMax = cz;
    }

    // kind: "terrain" | "m2" | "wmo_ext" | "wmo_in"
    function processTriArray(arr, kind) {
        if (!arr || arr.length === 0) return;
        const isWmo = kind === "wmo_ext" || kind === "wmo_in";
        const isWmoIn = kind === "wmo_in";
        const cosMax = isWmo ? COS_MAX_SLOPE_WMO : COS_MAX_SLOPE;
        for (let i = 0; i < arr.length; i += 9) {
            const ax = arr[i], ay = arr[i + 1], az = arr[i + 2];
            const bx = arr[i + 3], by = arr[i + 4], bz = arr[i + 5];
            const cx = arr[i + 6], cy = arr[i + 7], cz = arr[i + 8];
            const minX = ax < bx ? (ax < cx ? ax : cx) : (bx < cx ? bx : cx);
            if (minX > x1) continue;
            const maxX = ax > bx ? (ax > cx ? ax : cx) : (bx > cx ? bx : cx);
            if (maxX < x0) continue;
            const minY = ay < by ? (ay < cy ? ay : cy) : (by < cy ? by : cy);
            if (minY > y1) continue;
            const maxY = ay > by ? (ay > cy ? ay : cy) : (by > cy ? by : cy);
            if (maxY < y0) continue;

            const ux = bx - ax, uy = by - ay, uz = bz - az;
            const vx = cx - ax, vy = cy - ay, vz = cz - az;
            const nx = uy * vz - uz * vy;
            const ny = uz * vx - ux * vz;
            const nz = ux * vy - uy * vx;
            const len = Math.hypot(nx, ny, nz);
            if (len < 1e-6) continue;
            const nzu = nz / len;

            let area = AREA_NULL;
            if (nzu >= cosMax) {
                if (nzu < COS_ROUGH_SLOPE) {
                    area = AREA_ROUGH;
                } else if (isWmoIn) {
                    area = AREA_INDOOR;
                } else if (kind === "wmo_ext") {
                    area = AREA_WMO_EXT;
                } else {
                    area = AREA_GROUND;
                }
                if (waterLookup) {
                    const mx = (ax + bx + cx) / 3;
                    const my = (ay + by + cy) / 3;
                    const mz = (az + bz + cz) / 3;
                    const wz = queryWaterZ(waterLookup, mx, my);
                    if (wz !== null) {
                        const depth = wz - mz;
                        if (depth >= 1.4) continue; // deep water bed replaced by swim surface
                        if (depth > 0.05) area = AREA_SHALLOW;
                        else if (kind === "wmo_ext" && mz >= wz - 0.35 && nzu >= COS_ROUGH_SLOPE) {
                            area = AREA_ROAD; // exterior WMO bridge / dock over water
                        }
                    }
                }
            }
            pushTri(ax, ay, az, bx, by, bz, cx, cy, cz, area);
        }
    }

    for (const td of tileList) {
        processTriArray(td.terrainTris, "terrain");
        processTriArray(td.wmoTris, "wmo_ext");
        processTriArray(td.wmoIndoorTris, "wmo_in");
        processTriArray(td.m2Tris, "m2");
        if (td.waterQuads) {
            for (const q of td.waterQuads) {
                if (isHarmfulLiquid(q.liquidType)) continue;
                const qxMin = Math.min(q.qx0, q.qx1), qxMax = Math.max(q.qx0, q.qx1);
                const qyMin = Math.min(q.qy0, q.qy1), qyMax = Math.max(q.qy0, q.qy1);
                if (qxMax < x0 || qxMin > x1 || qyMax < y0 || qyMin > y1) continue;
                pushTri(q.qx0, q.qy0, q.z00, q.qx1, q.qy0, q.z10, q.qx1, q.qy1, q.z11, AREA_SWIM);
                pushTri(q.qx0, q.qy0, q.z00, q.qx1, q.qy1, q.z11, q.qx0, q.qy1, q.z01, AREA_SWIM);
            }
        }
    }

    return { verts, tris, areas, zMin, zMax };
}

function queryRoadAt(tileList, wx, wy, wz) {
    for (let i = 0; i < tileList.length; i++) {
        const td = tileList[i];
        if (!td || !td.roadMask) continue;
        if (wx < td.xTileMin || wx >= td.xTileMax || wy < td.yTileMin || wy >= td.yTileMax) continue;
        const r = Math.min(511, Math.max(0, Math.floor(((td.xTileMax - wx) / TILE_SIZE) * 512)));
        const c = Math.min(511, Math.max(0, Math.floor(((td.yTileMax - wy) / TILE_SIZE) * 512)));
        if (td.roadMask[r * 512 + c] === 0) return false;
        const gr = r >> 2;
        const gc = c >> 2;
        const tz = td.terrainZGrid[gr * 128 + gc];
        if (!Number.isFinite(tz)) return false;
        return Math.abs(wz - tz) <= 1.5;
    }
    return false;
}

// Resolve AREA_WMO_EXT (covered roofed porches/open-plan NE -> AREA_INDOOR, open air -> AREA_GROUND)
// and stamp sub-yard MCAL terrain roads directly onto CompactHeightfield spans.
// Uses direct WASM typed-array views to avoid Emscripten wrapPointer cache overflow & boost speed ~100x.
function applyChfAreaPostPass(chf, width, height, bmin, tileList) {
    const sc = chf.spanCount();
    if (sc <= 0) return;
    const u8 = Raw.Module.HEAPU8;
    const u16 = Raw.Module.HEAPU16;
    const u32 = Raw.Module.HEAPU32;
    const ptr32 = chf.raw.ptr >>> 2;
    // Verified rcCompactHeightfield pointer offsets: cells=15, spans=16, areas=18
    const cellsPtr = u32[ptr32 + 15];
    const spansPtr = u32[ptr32 + 16];
    const areasPtr = u32[ptr32 + 18];
    const hasFastPtr =
        cellsPtr > 0 && spansPtr > 0 && areasPtr > 0 &&
        areasPtr + sc <= u8.length &&
        u8[areasPtr] === chf.areas(0) &&
        u8[areasPtr + sc - 1] === chf.areas(sc - 1);
    if (!hasFastPtr) {
        throw new Error("Unexpected rcCompactHeightfield heap offsets; update bake_navmesh.mjs");
    }

    const cells32Base = cellsPtr >>> 2;
    const spans16Base = spansPtr >>> 1;
    const hasAnyRoadMask = tileList.some((td) => td && td.roadMask);
    const bmin0 = bmin[0], bmin1 = bmin[1], bmin2 = bmin[2];

    for (let cz = 0; cz < height; cz++) {
        const wx = bmin2 + (cz + 0.5) * CS;
        const rowBase = cells32Base + cz * width;
        for (let cx = 0; cx < width; cx++) {
            const packed = u32[rowBase + cx];
            const cnt = packed >>> 24;
            if (cnt === 0) continue;
            const idx0 = packed & 0xffffff;
            const wy = bmin0 + (cx + 0.5) * CS;
            for (let k = 0; k < cnt; k++) {
                const sIdx = idx0 + k;
                const a = u8[areasPtr + sIdx];
                if (a === 0) continue;
                if (a === AREA_WMO_EXT) {
                    const h = u8[spansPtr + sIdx * 8 + 7];
                    // 64 * 0.25 yd = 16.0 yd ceiling height covers porches & open-plan NE buildings
                    u8[areasPtr + sIdx] = h <= 64 ? AREA_INDOOR : AREA_GROUND;
                } else if (a === AREA_GROUND && hasAnyRoadMask) {
                    const y = u16[spans16Base + sIdx * 4];
                    const wz = bmin1 + y * CH;
                    if (queryRoadAt(tileList, wx, wy, wz)) {
                        u8[areasPtr + sIdx] = AREA_ROAD;
                    }
                }
            }
        }
    }
}

function bakeAdtTile(casc, wdt, groundEffects, ctx, mapId, tx, ty, tileCache) {
    const t0 = performance.now();
    const bigAlpha = (wdt.mphdFlags & (0x04 | 0x80)) !== 0;
    const getTile = (ntx, nty) => {
        const k = `${ntx}_${nty}`;
        if (tileCache.has(k)) return tileCache.get(k);
        const wt = wdt.tiles.get(k);
        if (!wt) { tileCache.set(k, null); return null; }
        const td = extractAdtTile(casc, wt, { bigAlpha, groundEffects });
        tileCache.set(k, td);
        return td;
    };

    const center = getTile(tx, ty);
    if (!center) return null;

    const tileList = [center];
    for (let dx = -1; dx <= 1; dx++) {
        for (let dy = -1; dy <= 1; dy++) {
            if (dx === 0 && dy === 0) continue;
            const n = getTile(tx + dx, ty + dy);
            if (n) tileList.push(n);
        }
    }

    const allWater = [];
    for (const td of tileList) {
        if (td.waterQuads && td.waterQuads.length) allWater.push(...td.waterQuads);
    }
    const waterLookup = buildWaterLookup(allWater);

    const xTileMin = WORLD_HALF - (ty + 1) * TILE_SIZE;
    const xTileMax = WORLD_HALF - ty * TILE_SIZE;
    const yTileMin = WORLD_HALF - (tx + 1) * TILE_SIZE;
    const yTileMax = WORLD_HALF - tx * TILE_SIZE;

    const geom = collectTileGeometry(
        tileList,
        xTileMin - BORDER_WORLD,
        xTileMax + BORDER_WORLD,
        yTileMin - BORDER_WORLD,
        yTileMax + BORDER_WORLD,
        waterLookup
    );

    const nt = geom.tris.length / 3;
    const nv = geom.verts.length / 3;
    const outDir = path.join(OUT_ROOT, String(mapId));
    fs.mkdirSync(outDir, { recursive: true });

    let merged = {
        mapId,
        tx,
        ty,
        xMin: xTileMin,
        yMin: yTileMin,
        zMin: 0,
        verts: new Uint16Array(0),
        polys: [],
    };

    if (nt > 0 && Number.isFinite(geom.zMin)) {
        const width = TILE_VOXELS + BORDER_VOXELS * 2;
        const height = TILE_VOXELS + BORDER_VOXELS * 2;
        const bmin = [yTileMin - BORDER_WORLD, geom.zMin - 2, xTileMin - BORDER_WORLD];
        const bmax = [yTileMax + BORDER_WORLD, geom.zMax + 4, xTileMax + BORDER_WORLD];

        const hf = allocHeightfield();
        const chf = allocCompactHeightfield();
        const cset = allocContourSet();
        const pmesh = allocPolyMesh();
        const fVerts = new FloatArray();
        const iTris = new IntArray();
        const uAreas = new UnsignedCharArray();

        try {
            fVerts.copy(geom.verts);
            iTris.copy(geom.tris);
            uAreas.copy(geom.areas);

            if (
                createHeightfield(ctx, hf, width, height, bmin, bmax, CS, CH) &&
                rasterizeTriangles(ctx, fVerts, nv, iTris, uAreas, nt, hf, WALKABLE_CLIMB)
            ) {
                filterLowHangingWalkableObstacles(ctx, WALKABLE_CLIMB, hf);
                filterLedgeSpans(ctx, WALKABLE_HEIGHT, WALKABLE_CLIMB, hf);
                filterWalkableLowHeightSpans(ctx, WALKABLE_HEIGHT, hf);

                if (
                    buildCompactHeightfield(ctx, WALKABLE_HEIGHT, WALKABLE_CLIMB, hf, chf) &&
                    erodeWalkableArea(ctx, WALKABLE_RADIUS, chf)
                ) {
                    medianFilterWalkableArea(ctx, chf);
                    if (buildDistanceField(ctx, chf)) {
                        applyChfAreaPostPass(chf, width, height, bmin, tileList);
                        if (
                            buildRegions(ctx, chf, BORDER_VOXELS, MIN_REGION_AREA, MERGE_REGION_AREA) &&
                            buildContours(ctx, chf, MAX_SIMP_ERROR, MAX_EDGE_LEN, cset, Recast.RC_CONTOUR_TESS_WALL_EDGES) &&
                            buildPolyMesh(ctx, cset, MAX_VERTS_PER_POLY, pmesh)
                        ) {
                        const np = pmesh.npolys();
                        const pmNv = pmesh.nverts();
                        if (np > 0 && pmNv > 0) {
                            const nvp = pmesh.nvp();
                            const pbmin = pmesh.bmin();
                            // Compute world zOrigin for uint16 quantization
                            let zLo = Infinity;
                            const rawVerts = new Float32Array(pmNv * 3);
                            for (let i = 0; i < pmNv; i++) {
                                const rx = pbmin.x + pmesh.verts(i * 3) * CS;
                                const ry = pbmin.y + pmesh.verts(i * 3 + 1) * CH;
                                const rz = pbmin.z + pmesh.verts(i * 3 + 2) * CS;
                                rawVerts[i * 3] = rz;
                                rawVerts[i * 3 + 1] = rx;
                                rawVerts[i * 3 + 2] = ry;
                                if (ry < zLo) zLo = ry;
                            }
                            const zOrigin = Math.floor(zLo) - 4;
                            const qVerts = new Uint16Array(pmNv * 3);
                            for (let i = 0; i < pmNv; i++) {
                                qVerts[i * 3] = Math.max(0, Math.min(65535, Math.round((rawVerts[i * 3] - xTileMin) * QUANT_SCALE)));
                                qVerts[i * 3 + 1] = Math.max(0, Math.min(65535, Math.round((rawVerts[i * 3 + 1] - yTileMin) * QUANT_SCALE)));
                                qVerts[i * 3 + 2] = Math.max(0, Math.min(65535, Math.round((rawVerts[i * 3 + 2] - zOrigin) * QUANT_SCALE)));
                            }
                            const polys = [];
                            for (let i = 0; i < np; i++) {
                                const area = pmesh.areas(i);
                                const v = [];
                                const n = [];
                                const base = i * nvp * 2;
                                for (let j = 0; j < nvp; j++) {
                                    const vi = pmesh.polys(base + j);
                                    if (vi === Recast.RC_MESH_NULL_IDX) break;
                                    v.push(vi);
                                    const ni = pmesh.polys(base + nvp + j);
                                    n.push(ni === Recast.RC_MESH_NULL_IDX ? NULL_NEIGHBOR : ni);
                                }
                                if (v.length >= 3) polys.push({ v, n, area });
                            }
                            merged = {
                                mapId,
                                tx,
                                ty,
                                xMin: xTileMin,
                                yMin: yTileMin,
                                zMin: zOrigin,
                                verts: qVerts,
                                polys,
                            };
                        }
                    }
                    }
                }
            }
        } finally {
            uAreas.destroy();
            iTris.destroy();
            fVerts.destroy();
            freePolyMesh(pmesh);
            freeContourSet(cset);
            freeCompactHeightfield(chf);
            freeHeightfield(hf);
        }
    }

    const bin = encodeCnv(merged);
    fs.writeFileSync(path.join(outDir, `${tx}_${ty}.cnv`), bin);

    if (tileCache.size > 20) {
        const oldest = tileCache.keys().next().value;
        tileCache.delete(oldest);
    }

    return {
        tx,
        ty,
        nverts: merged.verts.length / 3,
        npolys: merged.polys.length,
        bytes: bin.length,
        ms: Math.round(performance.now() - t0),
    };
}

// ---------- Worker thread ----------
async function runWorker() {
    await initRecast();
    const { mapId, wdtFdid, jobs } = workerData;
    const casc = openCasc();
    const wdt = parseWdt(casc.readFDID(wdtFdid));
    const groundEffects = loadGroundEffects(casc);
    const ctx = new RecastBuildContext(false);
    const tileCache = new Map();
    const results = [];
    try {
        for (const [tx, ty] of jobs) {
            const res = bakeAdtTile(casc, wdt, groundEffects, ctx, mapId, tx, ty, tileCache);
            if (res) results.push(res);
            parentPort.postMessage({ type: "progress", res });
        }
    } finally {
        ctx.destroy();
        clearGeometryCaches();
        casc.close();
    }
    parentPort.postMessage({ type: "done", count: results.length });
}

function parseArgs(argv) {
    const out = {
        mapId: 0,
        tiles: null,
        all: false,
        workers: Math.max(1, Math.min(os.cpus().length - 2, 20)),
    };
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === "--map") out.mapId = parseInt(argv[++i], 10);
        else if (argv[i] === "--tiles") out.tiles = argv[++i];
        else if (argv[i] === "--all") out.all = true;
        else if (argv[i] === "--workers") out.workers = Math.max(1, parseInt(argv[++i], 10));
    }
    return out;
}

async function runMain() {
    const args = parseArgs(process.argv.slice(2));
    const casc = openCasc();
    const { maps } = loadMaps(casc);
    const mapInfo = maps.find((m) => m.id === args.mapId);
    if (!mapInfo || !mapInfo.wdtFileDataID) {
        throw new Error(`Map ${args.mapId} not found or has no WDT`);
    }
    const wdt = parseWdt(casc.readFDID(mapInfo.wdtFileDataID));
    const wdtFdid = mapInfo.wdtFileDataID;
    casc.close();

    let jobList = [];
    if (args.all) {
        for (const wt of wdt.tiles.values()) jobList.push([wt.tx, wt.ty]);
    } else if (args.tiles) {
        const [xr, yr] = args.tiles.split(",");
        const [x0, x1] = xr.split(":").map(Number);
        const [y0, y1] = yr.split(":").map(Number);
        for (let tx = x0; tx <= (Number.isFinite(x1) ? x1 : x0); tx++) {
            for (let ty = y0; ty <= (Number.isFinite(y1) ? y1 : y0); ty++) {
                if (wdt.tiles.has(`${tx}_${ty}`)) jobList.push([tx, ty]);
            }
        }
    } else {
        throw new Error("Specify --tiles x0:x1,y0:y1 or --all");
    }

    const t0 = performance.now();
    const numWorkers = Math.min(args.workers, Math.max(1, jobList.length));
    console.log(
        `Baking Map ${args.mapId} (${mapInfo.name}): ${jobList.length} tiles (single-tile ${TILE_VOXELS}x${TILE_VOXELS}, cs=${CS.toFixed(4)} yd) using ${numWorkers} worker(s) (CPU cores=${os.cpus().length})`
    );

    const stats = [];
    const buckets = Array.from({ length: numWorkers }, () => []);
    // Sort jobs spatially so each worker gets warm WMO/M2/tile caches
    jobList.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    const chunkSize = Math.ceil(jobList.length / numWorkers);
    for (let w = 0; w < numWorkers; w++) {
        buckets[w] = jobList.slice(w * chunkSize, (w + 1) * chunkSize);
    }

    let doneTiles = 0;
    await Promise.all(
        buckets
            .filter((jobs) => jobs.length > 0)
            .map(
                (jobs) =>
                    new Promise((resolve, reject) => {
                        const w = new Worker(__filename, { workerData: { mapId: args.mapId, wdtFdid, jobs } });
                        w.on("message", (msg) => {
                            if (msg.type === "progress" && msg.res) {
                                stats.push(msg.res);
                                doneTiles++;
                                if (jobList.length <= 20 || doneTiles % 50 === 0 || doneTiles === jobList.length) {
                                    const elapsed = ((performance.now() - t0) / 1000).toFixed(1);
                                    console.log(
                                        `  [${doneTiles}/${jobList.length}] ${msg.res.tx}_${msg.res.ty}: polys=${msg.res.npolys} bytes=${msg.res.bytes} (${msg.res.ms}ms) elapsed=${elapsed}s`
                                    );
                                }
                            } else if (msg.type === "done") {
                                resolve();
                            }
                        });
                        w.on("error", reject);
                        w.on("exit", (code) => {
                            if (code !== 0) reject(new Error(`Worker exited with ${code}`));
                        });
                    })
            )
    );

    const totalMs = Math.round(performance.now() - t0);
    const totalPolys = stats.reduce((s, r) => s + r.npolys, 0);
    const totalBytes = stats.reduce((s, r) => s + r.bytes, 0);
    console.log(
        `\nDone Map ${args.mapId}: ${stats.length} tiles baked in ${(totalMs / 1000).toFixed(2)}s | ` +
        `totalPolys=${totalPolys} (avg ${stats.length ? Math.round(totalPolys / stats.length) : 0}/tile) | ` +
        `totalCnv=${(totalBytes / 1024).toFixed(1)} KB`
    );
}

if (isMainThread) {
    runMain().catch((err) => {
        console.error(err);
        process.exit(1);
    });
} else {
    runWorker().catch((err) => {
        console.error(err);
        process.exit(1);
    });
}
