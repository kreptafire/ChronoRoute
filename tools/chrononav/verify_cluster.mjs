// Phase 2 verification & benchmark for the 3x3 Stormwind + Goldshire/Elwynn cluster (or any map).
// Runs:
//   1. Polygon & compression ratio stats vs LibAPRNavigation-1.0
//   2. Multi-story WMO interior polygon checks (Goldshire Inn + Stormwind Keep Throne)
//   3. Bidirectional/ALT + NavMesh A* + Simple Stupid Funnel on 3 real routes:
//        a) Goldshire Road -> Stormwind Trade District
//        b) Stormwind Trade District -> Stormwind Keep Throne Floor
//        c) Goldshire Road -> Goldshire Lion's Pride Inn Interior

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { decodeCnv, getPolyVertWorld, getPolyCenterWorld, NULL_NEIGHBOR } from "./cnv_io.mjs";
import { STYLE_COSTS } from "./build_hierarchy.mjs";

const __filename = fileURLToPath(import.meta.url);
const TILES_DIR = path.join(path.dirname(__filename), "out", "tiles", "0");
const HIER_PATH = path.join(path.dirname(__filename), "out", "hierarchy", "0.json");
const LUA_DIR = path.join(path.dirname(__filename), "out", "lua", "Map0");

class MinHeap {
    constructor() { this.k = []; this.v = []; }
    get size() { return this.k.length; }
    push(key, val) {
        const k = this.k, v = this.v;
        let i = k.length; k.push(key); v.push(val);
        while (i > 0) {
            const p = (i - 1) >> 1;
            if (k[p] <= k[i]) break;
            [k[p], k[i]] = [k[i], k[p]]; [v[p], v[i]] = [v[i], v[p]]; i = p;
        }
    }
    pop() {
        const k = this.k, v = this.v;
        const tk = k[0], tv = v[0], lk = k.pop(), lv = v.pop();
        if (k.length > 0) {
            k[0] = lk; v[0] = lv;
            let i = 0, n = k.length;
            while (true) {
                let l = i * 2 + 1, r = l + 1, s = i;
                if (l < n && k[l] < k[s]) s = l;
                if (r < n && k[r] < k[s]) s = r;
                if (s === i) break;
                [k[i], k[s]] = [k[s], k[i]]; [v[i], v[s]] = [v[s], v[i]]; i = s;
            }
        }
        return [tk, tv];
    }
}

function pointInPoly2D(tile, poly, x, y) {
    const k = poly.v.length;
    let inside = false;
    for (let i = 0, j = k - 1; i < k; j = i++) {
        const [xi, yi] = getPolyVertWorld(tile, poly.v[i]);
        const [xj, yj] = getPolyVertWorld(tile, poly.v[j]);
        const intersect = (yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi + 1e-12) + xi;
        if (intersect) inside = !inside;
    }
    return inside;
}

function findNearestPoly(tile, x, y, z, maxZDist = 3.5) {
    let best = -1, bestScore = Infinity;
    for (let i = 0; i < tile.polys.length; i++) {
        const p = tile.polys[i];
        const [cx, cy, cz] = getPolyCenterWorld(tile, p);
        const dz = Math.abs(cz - z);
        if (dz > maxZDist) continue;
        const inside = pointInPoly2D(tile, p, x, y);
        const dxy = Math.hypot(cx - x, cy - y);
        const score = (inside ? 0 : dxy + 2.0) + dz * 0.5;
        if (score < bestScore) { bestScore = score; best = i; }
    }
    return best;
}

function findAllPolysAtXY(tile, x, y, pad = 2.5) {
    const hits = [];
    for (let i = 0; i < tile.polys.length; i++) {
        const p = tile.polys[i];
        const [cx, cy, cz] = getPolyCenterWorld(tile, p);
        if (Math.hypot(cx - x, cy - y) <= 45 && (pointInPoly2D(tile, p, x, y) || Math.hypot(cx - x, cy - y) <= pad)) {
            hits.push({ poly: i, z: Number(cz.toFixed(2)), area: p.area });
        }
    }
    hits.sort((a, b) => a.z - b.z);
    const out = [];
    for (const h of hits) {
        if (out.length === 0 || h.z - out[out.length - 1].z > 1.5) out.push(h);
    }
    return out;
}

// Signed 2D triangle area (positive when C is left of A->B)
function triArea2(ax, ay, bx, by, cx, cy) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

// Properly oriented portal segment: left is strictly LEFT of centerA -> edgeMid
function getSharedPortalSegment(tile, centers, polyA, polyB) {
    const pA = tile.polys[polyA];
    const k = pA.v.length;
    for (let ei = 0; ei < k; ei++) {
        if (pA.n[ei] === polyB) {
            const [ax, ay, az] = getPolyVertWorld(tile, pA.v[ei]);
            const [bx, by, bz] = getPolyVertWorld(tile, pA.v[(ei + 1) % k]);
            const mx = (ax + bx) * 0.5, my = (ay + by) * 0.5;
            const cax = centers[polyA * 3], cay = centers[polyA * 3 + 1];
            // If A is on the left of cA -> mid, keep (A=left, B=right); else swap
            if (triArea2(cax, cay, mx, my, ax, ay) >= 0) {
                return { lx: ax, ly: ay, lz: az, rx: bx, ry: by, rz: bz };
            }
            return { lx: bx, ly: by, lz: bz, rx: ax, ry: ay, rz: az };
        }
    }
    const [cx, cy, cz] = getPolyCenterWorld(tile, tile.polys[polyB]);
    return { lx: cx, ly: cy, lz: cz, rx: cx, ry: cy, rz: cz };
}

// Loop-safe Simple Stupid Funnel (Mikko Mononen)
function funnelSmooth(portals, start, goal) {
    const pts = [start];
    if (portals.length === 0) { pts.push(goal); return pts; }
    const plist = [
        { lx: start.x, ly: start.y, lz: start.z, rx: start.x, ry: start.y, rz: start.z },
        ...portals,
        { lx: goal.x, ly: goal.y, lz: goal.z, rx: goal.x, ry: goal.y, rz: goal.z },
    ];
    let apexX = start.x, apexY = start.y, apexZ = start.z, apexIdx = 0;
    let leftX = apexX, leftY = apexY, leftZ = apexZ, leftIdx = 0;
    let rightX = apexX, rightY = apexY, rightZ = apexZ, rightIdx = 0;

    const maxSteps = plist.length * 8 + 32;
    let steps = 0;
    for (let i = 1; i < plist.length && steps < maxSteps; i++) {
        steps++;
        const p = plist[i];
        // Update right vertex
        if (triArea2(apexX, apexY, rightX, rightY, p.rx, p.ry) >= 0) {
            if ((apexX === rightX && apexY === rightY) || triArea2(apexX, apexY, leftX, leftY, p.rx, p.ry) < 0) {
                rightX = p.rx; rightY = p.ry; rightZ = p.rz; rightIdx = i;
            } else {
                pts.push({ x: leftX, y: leftY, z: leftZ });
                if (leftIdx <= apexIdx) break;
                apexX = leftX; apexY = leftY; apexZ = leftZ; apexIdx = leftIdx;
                leftIdx = apexIdx; rightIdx = apexIdx;
                leftX = apexX; leftY = apexY; leftZ = apexZ;
                rightX = apexX; rightY = apexY; rightZ = apexZ;
                i = apexIdx;
                continue;
            }
        }
        // Update left vertex
        if (triArea2(apexX, apexY, leftX, leftY, p.lx, p.ly) <= 0) {
            if ((apexX === leftX && apexY === leftY) || triArea2(apexX, apexY, rightX, rightY, p.lx, p.ly) > 0) {
                leftX = p.lx; leftY = p.ly; leftZ = p.lz; leftIdx = i;
            } else {
                pts.push({ x: rightX, y: rightY, z: rightZ });
                if (rightIdx <= apexIdx) break;
                apexX = rightX; apexY = rightY; apexZ = rightZ; apexIdx = rightIdx;
                leftIdx = apexIdx; rightIdx = apexIdx;
                leftX = apexX; leftY = apexY; leftZ = apexZ;
                rightX = apexX; rightY = apexY; rightZ = apexZ;
                i = apexIdx;
                continue;
            }
        }
    }
    const last = pts[pts.length - 1];
    if (Math.hypot(last.x - goal.x, last.y - goal.y) > 0.1) pts.push(goal);
    return pts;
}

function solveLocalAStar(tile, centers, srcPoly, dstPoly, weights) {
    const g = new Map([[srcPoly, 0]]);
    const parent = new Map();
    const heap = new MinHeap();
    const gx = centers[dstPoly * 3], gy = centers[dstPoly * 3 + 1];
    let expansions = 0;
    heap.push(Math.hypot(centers[srcPoly * 3] - gx, centers[srcPoly * 3 + 1] - gy) * 0.8, srcPoly);
    while (heap.size > 0) {
        const [, u] = heap.pop();
        expansions++;
        if (u === dstPoly) {
            const path = [];
            let cur = u;
            while (cur !== undefined) { path.push(cur); cur = parent.get(cur); }
            path.reverse();
            return { path, cost: g.get(u), expansions };
        }
        const gu = g.get(u);
        const p = tile.polys[u];
        const wu = weights[p.area] ?? 1.0;
        const ux = centers[u * 3], uy = centers[u * 3 + 1], uz = centers[u * 3 + 2];
        for (let i = 0; i < p.n.length; i++) {
            const v = p.n[i];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const wv = weights[tile.polys[v].area] ?? 1.0;
            const nd = gu + Math.hypot(centers[v * 3] - ux, centers[v * 3 + 1] - uy, (centers[v * 3 + 2] - uz) * 0.5) * (wu + wv) * 0.5;
            if (!g.has(v) || nd < g.get(v)) {
                g.set(v, nd);
                parent.set(v, u);
                const h = Math.hypot(centers[v * 3] - gx, centers[v * 3 + 1] - gy) * 0.8;
                heap.push(nd + h, v);
            }
        }
    }
    return { path: null, cost: Infinity, expansions };
}

function altHeuristic(hier, u, v) {
    let best = Math.hypot(hier.portals[u].x - hier.portals[v].x, hier.portals[u].y - hier.portals[v].y) * 0.5;
    for (const dArr of hier.landmarkDists) {
        const du = dArr[u], dv = dArr[v];
        if (du >= 0 && dv >= 0) {
            const diff = Math.abs(du - dv);
            if (diff > best) best = diff;
        }
    }
    return best;
}

const tLoad = performance.now();
const tiles = new Map();
const centersMap = new Map();
let totalPolys = 0;
for (const f of fs.readdirSync(TILES_DIR).filter((x) => x.endsWith(".cnv"))) {
    const t = decodeCnv(fs.readFileSync(path.join(TILES_DIR, f)));
    const tk = `${t.tx}_${t.ty}`;
    tiles.set(tk, t);
    totalPolys += t.polys.length;
    const c = new Float32Array(t.polys.length * 3);
    for (let i = 0; i < t.polys.length; i++) {
        const [x, y, z] = getPolyCenterWorld(t, t.polys[i]);
        c[i * 3] = x; c[i * 3 + 1] = y; c[i * 3 + 2] = z;
    }
    centersMap.set(tk, c);
}
const hier = JSON.parse(fs.readFileSync(HIER_PATH, "utf8"));
let tilesLuaBytes = 0, hierLuaBytes = 0;
if (fs.existsSync(LUA_DIR)) {
    for (const f of fs.readdirSync(LUA_DIR)) {
        const sz = fs.statSync(path.join(LUA_DIR, f)).size;
        if (f.startsWith("Tiles_")) tilesLuaBytes += sz;
        else if (f.startsWith("Hierarchy_")) hierLuaBytes += sz;
    }
}

console.log("=== ChronoNav 9-Tile Stormwind/Goldshire Cluster Verification (CNV2, 768x768) ===");
console.log(
    `Loaded ${tiles.size} tiles (${totalPolys} polys, avg ${Math.round(totalPolys / tiles.size)}/tile vs APR 16,384 cells/tile = ` +
    `${(16384 / (totalPolys / tiles.size)).toFixed(2)}× fewer nodes) in ${Math.round(performance.now() - tLoad)}ms`
);
console.log(
    `Compressed Lua: tiles=${(tilesLuaBytes / 1024).toFixed(1)} KB (${(tilesLuaBytes / tiles.size / 1024).toFixed(1)} KB/tile), ` +
    `hierarchy=${(hierLuaBytes / 1024).toFixed(1)} KB`
);

console.log("\n=== Multi-Story WMO Interior Check ===");
const gsHits = findAllPolysAtXY(tiles.get("31_49"), -9464, 16, 3.0);
const keepHits = findAllPolysAtXY(tiles.get("31_47"), -8450, 330, 3.5);
console.log(`  Goldshire Lion's Pride Inn (-9464, 16): ${gsHits.length} walkable floor(s) ->`, gsHits);
console.log(`  Stormwind Keep Throne Floor (-8450, 330): ${keepHits.length} walkable floor(s) ->`, keepHits);

const weights = STYLE_COSTS.balanced;
const styleIdx = 0;

function routeCluster(name, from, to) {
    const t0 = performance.now();
    const sTile = tiles.get(from.tile), gTile = tiles.get(to.tile);
    const sPoly = findNearestPoly(sTile, from.x, from.y, from.z, 4.5);
    const gPoly = findNearestPoly(gTile, to.x, to.y, to.z, 4.5);
    if (sPoly < 0 || gPoly < 0) {
        console.log(`  [FAIL] ${name}: endpoint poly not found (sPoly=${sPoly}, gPoly=${gPoly})`);
        return { ok: false };
    }
    if (from.tile === to.tile) {
        const centers = centersMap.get(from.tile);
        const res = solveLocalAStar(sTile, centers, sPoly, gPoly, weights);
        if (!res.path) {
            console.log(`  [FAIL] ${name}: no local path (expansions=${res.expansions})`);
            return { ok: false };
        }
        const portals = [];
        for (let i = 0; i < res.path.length - 1; i++) {
            portals.push(getSharedPortalSegment(sTile, centers, res.path[i], res.path[i + 1]));
        }
        const smooth = funnelSmooth(portals, from, to);
        let len = 0;
        for (let i = 1; i < smooth.length; i++) len += Math.hypot(smooth[i].x - smooth[i - 1].x, smooth[i].y - smooth[i - 1].y, smooth[i].z - smooth[i - 1].z);
        const ms = (performance.now() - t0).toFixed(2);
        console.log(`  [PASS] ${name}: len=${len.toFixed(1)} yd | rawPolys=${res.path.length} -> funnelPts=${smooth.length} | exp=${res.expansions} | ${ms}ms`);
        return { ok: true, len, rawPolys: res.path.length, funnelPts: smooth.length, expansions: res.expansions, ms: Number(ms) };
    }

    const sPortals = hier.portals.filter((p) => p.tileKey === from.tile);
    const gPortals = hier.portals.filter((p) => p.tileKey === to.tile);
    const sCosts = new Map();
    const gCosts = new Map();
    let totalExp = 0;
    for (const sp of sPortals) {
        const r = solveLocalAStar(sTile, centersMap.get(from.tile), sPoly, sp.poly, weights);
        totalExp += r.expansions;
        if (Number.isFinite(r.cost)) sCosts.set(sp.id, r.cost);
    }
    for (const gp of gPortals) {
        const r = solveLocalAStar(gTile, centersMap.get(to.tile), gp.poly, gPoly, weights);
        totalExp += r.expansions;
        if (Number.isFinite(r.cost)) gCosts.set(gp.id, r.cost);
    }
    if (sCosts.size === 0 || gCosts.size === 0) {
        console.log(`  [FAIL] ${name}: isolated endpoint tile (sReach=${sCosts.size}/${sPortals.length}, gReach=${gCosts.size}/${gPortals.length})`);
        return { ok: false };
    }

    const gScore = new Map();
    const parent = new Map();
    const heap = new MinHeap();
    const goalIds = [...gCosts.keys()];
    const hGoal = (pid) => {
        let m = Infinity;
        for (const gid of goalIds) {
            const h = altHeuristic(hier, pid, gid) + gCosts.get(gid);
            if (h < m) m = h;
        }
        return m;
    };
    for (const [spid, sc] of sCosts) {
        gScore.set(spid, sc);
        heap.push(sc + hGoal(spid), spid);
    }
    let bestEnd = -1, bestCost = Infinity, portalExp = 0;
    while (heap.size > 0) {
        const [f, u] = heap.pop();
        if (f >= bestCost) break;
        portalExp++;
        if (gCosts.has(u)) {
            const tot = gScore.get(u) + gCosts.get(u);
            if (tot < bestCost) { bestCost = tot; bestEnd = u; }
        }
        const gu = gScore.get(u);
        for (const e of hier.adj[u]) {
            const nd = gu + e.ws[styleIdx];
            if (!gScore.has(e.to) || nd < gScore.get(e.to)) {
                gScore.set(e.to, nd);
                parent.set(e.to, u);
                heap.push(nd + hGoal(e.to), e.to);
            }
        }
    }
    if (bestEnd < 0) {
        console.log(`  [FAIL] ${name}: no cross-tile portal path (portalExp=${portalExp})`);
        return { ok: false };
    }
    const chain = [];
    for (let cur = bestEnd; cur !== undefined; cur = parent.get(cur)) chain.push(cur);
    chain.reverse();

    let allPts = [from];
    let rawPolys = 0;
    const addSmoothLeg = (tile, pStart, pEnd, ptA, ptB) => {
        const centers = centersMap.get(`${tile.tx}_${tile.ty}`);
        const r = solveLocalAStar(tile, centers, pStart, pEnd, weights);
        totalExp += r.expansions;
        if (!r.path) return;
        rawPolys += r.path.length;
        const ps = [];
        for (let i = 0; i < r.path.length - 1; i++) ps.push(getSharedPortalSegment(tile, centers, r.path[i], r.path[i + 1]));
        const sm = funnelSmooth(ps, ptA, ptB);
        for (let i = 1; i < sm.length; i++) allPts.push(sm[i]);
    };

    const firstP = hier.portals[chain[0]];
    addSmoothLeg(sTile, sPoly, firstP.poly, from, { x: firstP.x, y: firstP.y, z: firstP.z });
    for (let i = 0; i < chain.length - 1; i++) {
        const a = hier.portals[chain[i]], b = hier.portals[chain[i + 1]];
        if (a.tileKey === b.tileKey) {
            addSmoothLeg(tiles.get(a.tileKey), a.poly, b.poly, { x: a.x, y: a.y, z: a.z }, { x: b.x, y: b.y, z: b.z });
        }
    }
    const lastP = hier.portals[chain[chain.length - 1]];
    addSmoothLeg(gTile, lastP.poly, gPoly, { x: lastP.x, y: lastP.y, z: lastP.z }, to);

    let len = 0;
    for (let i = 1; i < allPts.length; i++) len += Math.hypot(allPts[i].x - allPts[i - 1].x, allPts[i].y - allPts[i - 1].y, allPts[i].z - allPts[i - 1].z);
    const ms = (performance.now() - t0).toFixed(2);
    console.log(
        `  [PASS] ${name}: len=${len.toFixed(1)} yd | portals=${chain.length} (portalExp=${portalExp}) | ` +
        `rawPolys=${rawPolys} -> funnelPts=${allPts.length} | totalExp=${totalExp} | ${ms}ms`
    );
    return { ok: true, len, portals: chain.length, portalExp, rawPolys, funnelPts: allPts.length, totalExp, ms: Number(ms) };
}

console.log("\n=== 3 Real Cross-Tile & Interior Route Checks ===");
const r1 = routeCluster(
    "Goldshire Road -> Stormwind Trade District",
    { tile: "31_49", x: -9465, y: 62, z: 56 },
    { tile: "30_48", x: -8832, y: 625, z: 94 }
);
const r2 = routeCluster(
    "Stormwind Trade District -> SW Keep Throne",
    { tile: "30_48", x: -8832, y: 625, z: 94 },
    { tile: "31_47", x: -8450, y: 330, z: 121.3 }
);
const r3 = routeCluster(
    "Goldshire Road -> Lion's Pride Inn Interior",
    { tile: "31_49", x: -9465, y: 62, z: 56 },
    { tile: "31_49", x: -9464, y: 16, z: 57 }
);

const passed = [r1, r2, r3].filter((r) => r.ok).length;
console.log(`\nCluster Result: ${passed}/3 routes PASS`);
if (passed !== 3) process.exit(1);
