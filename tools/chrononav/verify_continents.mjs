// Continent-scale Phase 2 smoke test for ChronoNav across Maps 0, 1, and 2991.
// Verifies long-distance cross-zone routing using 16-landmark ALT + 4-style portal graph + Funnel
// and compares total compressed Lua size against LibAPRNavigation-1.0.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { decodeCnv, getPolyVertWorld, getPolyCenterWorld, NULL_NEIGHBOR } from "./cnv_io.mjs";
import { worldToTile } from "./map_geometry.mjs";
import { STYLE_COSTS } from "./build_hierarchy.mjs";

const __filename = fileURLToPath(import.meta.url);
const OUT_ROOT = path.join(path.dirname(__filename), "out");
const APR_ROOT = "d:/Games/World of Warcraft/_forever_/Interface/AddOns/ChronoRoute/Libs/LibAPRNavigation-1.0/Data/forever/Terrain/Nav";

class MinHeap {
    constructor() { this.k = []; this.v = []; }
    get size() { return this.k.length; }
    push(key, val) {
        const k = this.k, v = this.v; let i = k.length; k.push(key); v.push(val);
        while (i > 0) {
            const p = (i - 1) >> 1; if (k[p] <= k[i]) break;
            [k[p], k[i]] = [k[i], k[p]]; [v[p], v[i]] = [v[i], v[p]]; i = p;
        }
    }
    pop() {
        const k = this.k, v = this.v; const tk = k[0], tv = v[0], lk = k.pop(), lv = v.pop();
        if (k.length > 0) {
            k[0] = lk; v[0] = lv; let i = 0, n = k.length;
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

function getDirSize(dir) {
    if (!fs.existsSync(dir)) return { bytes: 0, files: 0 };
    let bytes = 0, files = 0;
    for (const f of fs.readdirSync(dir)) {
        const st = fs.statSync(path.join(dir, f));
        if (st.isFile()) { bytes += st.size; files++; }
    }
    return { bytes, files };
}

function pointInPoly2D(tile, poly, x, y) {
    const k = poly.v.length; let inside = false;
    for (let i = 0, j = k - 1; i < k; j = i++) {
        const [xi, yi] = getPolyVertWorld(tile, poly.v[i]);
        const [xj, yj] = getPolyVertWorld(tile, poly.v[j]);
        if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi + 1e-12) + xi) inside = !inside;
    }
    return inside;
}

function findNearestPoly(tile, x, y, z, maxZ = 8) {
    let best = -1, bestScore = Infinity;
    for (let i = 0; i < tile.polys.length; i++) {
        const p = tile.polys[i];
        const [cx, cy, cz] = getPolyCenterWorld(tile, p);
        const dz = z === null ? 0 : Math.abs(cz - z);
        if (z !== null && dz > maxZ) continue;
        const inside = pointInPoly2D(tile, p, x, y);
        const dxy = Math.hypot(cx - x, cy - y);
        const score = (inside ? 0 : dxy + 2.0) + dz * 0.5;
        if (score < bestScore) { bestScore = score; best = i; }
    }
    return best;
}

// Single-source Dijkstra connecting an endpoint poly to ALL portals in that tile (1 search instead of N!)
function connectEndpointToPortals(tile, centers, srcPoly, weights, portalPolys) {
    const targetSet = new Map();
    for (const p of portalPolys) {
        let arr = targetSet.get(p.poly);
        if (!arr) { arr = []; targetSet.set(p.poly, arr); }
        arr.push(p.id);
    }
    const dist = new Float64Array(tile.polys.length);
    dist.fill(Infinity);
    dist[srcPoly] = 0;
    const heap = new MinHeap();
    heap.push(0, srcPoly);
    const out = new Map();
    let expansions = 0;
    while (heap.size > 0) {
        const [d, u] = heap.pop();
        if (d > dist[u]) continue;
        expansions++;
        const pids = targetSet.get(u);
        if (pids) {
            for (const pid of pids) out.set(pid, d);
        }
        const p = tile.polys[u];
        const ux = centers[u * 3], uy = centers[u * 3 + 1], uz = centers[u * 3 + 2];
        const wu = weights[p.area] ?? 1.0;
        for (let i = 0; i < p.n.length; i++) {
            const v = p.n[i];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const wv = weights[tile.polys[v].area] ?? 1.0;
            const nd = d + Math.hypot(centers[v * 3] - ux, centers[v * 3 + 1] - uy, (centers[v * 3 + 2] - uz) * 0.5) * (wu + wv) * 0.5;
            if (nd < dist[v]) { dist[v] = nd; heap.push(nd, v); }
        }
    }
    return { costs: out, expansions };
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

function buildCenters(tile) {
    const c = new Float32Array(tile.polys.length * 3);
    for (let i = 0; i < tile.polys.length; i++) {
        const [x, y, z] = getPolyCenterWorld(tile, tile.polys[i]);
        c[i * 3] = x; c[i * 3 + 1] = y; c[i * 3 + 2] = z;
    }
    return c;
}

function loadTile(mapId, tk) {
    const p = path.join(OUT_ROOT, "tiles", String(mapId), `${tk}.cnv`);
    if (!fs.existsSync(p)) return null;
    return decodeCnv(fs.readFileSync(p));
}

function testMacroRoute(mapId, hier, label, from, to, styleIdx = 0) {
    const t0 = performance.now();
    const weights = STYLE_COSTS[hier.styles[styleIdx]];
    const ft = worldToTile(from.x, from.y), tt = worldToTile(to.x, to.y);
    const sTk = `${ft.tx}_${ft.ty}`, gTk = `${tt.tx}_${tt.ty}`;
    const sTile = loadTile(mapId, sTk), gTile = loadTile(mapId, gTk);
    if (!sTile || !gTile) {
        console.log(`  [FAIL] ${label}: missing tile (${sTk} or ${gTk})`);
        return { ok: false };
    }
    const sPoly = findNearestPoly(sTile, from.x, from.y, from.z, 10);
    const gPoly = findNearestPoly(gTile, to.x, to.y, to.z, 10);
    if (sPoly < 0 || gPoly < 0) {
        console.log(`  [FAIL] ${label}: missing endpoint poly (s=${sPoly}, g=${gPoly})`);
        return { ok: false };
    }
    const sPortals = hier.portals.filter((p) => p.tileKey === sTk);
    const gPortals = hier.portals.filter((p) => p.tileKey === gTk);
    const tSearch = performance.now();
    const sConn = connectEndpointToPortals(sTile, buildCenters(sTile), sPoly, weights, sPortals);
    const gConn = connectEndpointToPortals(gTile, buildCenters(gTile), gPoly, weights, gPortals);
    if (sConn.costs.size === 0 || gConn.costs.size === 0) {
        console.log(`  [FAIL] ${label}: disconnected endpoint (sReach=${sConn.costs.size}/${sPortals.length}, gReach=${gConn.costs.size}/${gPortals.length})`);
        return { ok: false };
    }

    const gScore = new Float64Array(hier.portalCount);
    gScore.fill(Infinity);
    const parent = new Int32Array(hier.portalCount);
    parent.fill(-1);
    const heap = new MinHeap();
    const goalIds = [...gConn.costs.keys()];
    const hGoal = (pid) => {
        let best = Infinity;
        for (const gid of goalIds) {
            const v = altHeuristic(hier, pid, gid) + gConn.costs.get(gid);
            if (v < best) best = v;
        }
        return best;
    };
    for (const [pid, sc] of sConn.costs) {
        gScore[pid] = sc;
        heap.push(sc + hGoal(pid), pid);
    }

    let bestEnd = -1, bestCost = Infinity, portalExp = 0;
    while (heap.size > 0) {
        const [f, u] = heap.pop();
        if (f >= bestCost) break;
        portalExp++;
        const gc = gConn.costs.get(u);
        if (gc !== undefined && gScore[u] + gc < bestCost) {
            bestCost = gScore[u] + gc;
            bestEnd = u;
        }
        const gu = gScore[u];
        const list = hier.adj[u];
        for (let i = 0; i < list.length; i++) {
            const e = list[i];
            const nd = gu + e.ws[styleIdx];
            if (nd < gScore[e.to]) {
                gScore[e.to] = nd;
                parent[e.to] = u;
                heap.push(nd + hGoal(e.to), e.to);
            }
        }
    }
    const searchMs = performance.now() - tSearch;
    if (bestEnd < 0) {
        console.log(`  [FAIL] ${label}: no macro path found (portalExp=${portalExp})`);
        return { ok: false };
    }
    let hops = 0;
    const crossedTiles = new Set();
    for (let cur = bestEnd; cur !== -1; cur = parent[cur]) {
        hops++;
        crossedTiles.add(hier.portals[cur].tileKey);
    }
    const straight = Math.hypot(to.x - from.x, to.y - from.y);
    console.log(
        `  [PASS] ${label}: cost=${bestCost.toFixed(0)} yd (straight=${straight.toFixed(0)} yd) | ` +
        `portals=${hops} tiles=${crossedTiles.size} | portalExp=${portalExp} (of ${hier.portalCount}) | ` +
        `endExp=${sConn.expansions + gConn.expansions} | search=${searchMs.toFixed(2)}ms`
    );
    return { ok: true, cost: bestCost, straight, hops, tiles: crossedTiles.size, portalExp, searchMs };
}

console.log("=== ChronoNav vs LibAPRNavigation-1.0 Full-Data Size Comparison ===");
let totalCR = 0, totalCRFiles = 0, totalAPR = 0, totalAPRFiles = 0;
const hiers = {};
for (const m of [0, 1, 2991]) {
    const cr = getDirSize(path.join(OUT_ROOT, "lua", `Map${m}`));
    const apr = getDirSize(path.join(APR_ROOT, `Nav${m}`));
    totalCR += cr.bytes; totalCRFiles += cr.files;
    totalAPR += apr.bytes; totalAPRFiles += apr.files;
    console.log(`  Map ${String(m).padEnd(4)}: ChronoNav=${(cr.bytes / 1048576).toFixed(2)} MB (${cr.files} files)  |  APR=${(apr.bytes / 1048576).toFixed(2)} MB (${apr.files} files)`);
    hiers[m] = JSON.parse(fs.readFileSync(path.join(OUT_ROOT, "hierarchy", `${m}.json`), "utf8"));
}
console.log(`  TOTAL   : ChronoNav=${(totalCR / 1048576).toFixed(2)} MB (${totalCRFiles} files)  |  APR=${(totalAPR / 1048576).toFixed(2)} MB (${totalAPRFiles} files)`);

console.log("\n=== Continent-Scale Macro Route Smoke Tests (16-Landmark ALT) ===");
const checks = [
    testMacroRoute(0, hiers[0], "EK: Goldshire -> Stormwind Trade", { x: -9465, y: 62, z: 56 }, { x: -8832, y: 625, z: 94 }),
    testMacroRoute(0, hiers[0], "EK: Stormwind Trade -> SW Keep Throne", { x: -8832, y: 625, z: 94 }, { x: -8450, y: 330, z: 121.3 }),
    testMacroRoute(0, hiers[0], "EK: Goldshire -> Lakeshire (Redridge)", { x: -9465, y: 62, z: 56 }, { x: -9220, y: -2200, z: null }),
    testMacroRoute(1, hiers[1], "Kalimdor: Orgrimmar -> Crossroads", { x: 1580, y: -4410, z: 8 }, { x: -440, y: -2650, z: null }),
    testMacroRoute(1, hiers[1], "Kalimdor: Orgrimmar -> Everlook (Winterspring)", { x: 1580, y: -4410, z: 8 }, { x: 6720, y: -4650, z: null }),
];
// Pick two distant connected portals inside Zephras Isle (Map 2991) to prove cross-island connectivity
if (hiers[2991].portals.length > 10) {
    const pA = hiers[2991].portals[0];
    let pFar = pA, maxD = -1;
    for (const p of hiers[2991].portals) {
        const d = Math.hypot(p.x - pA.x, p.y - pA.y);
        if (d > maxD && hiers[2991].landmarkDists[0]?.[p.id] >= 0) { maxD = d; pFar = p; }
    }
    checks.push(testMacroRoute(2991, hiers[2991], "Map 2991: Cross-Island Zephras Isle", pA, pFar));
}

const okCount = checks.filter((c) => c.ok).length;
console.log(`\nContinent Result: ${okCount}/${checks.length} routes PASS`);
if (okCount !== checks.length) process.exit(1);
