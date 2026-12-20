// ChronoNav cross-tile portal stitcher (with contiguous-seam merging),
// 4-style intra-tile portal graph, 16-landmark ALT heuristic table & CCH contraction order.
//
// Usage:
//   node tools/chrononav/build_hierarchy.mjs --map 0

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { TILE_SIZE } from "./map_geometry.mjs";
import {
    AREA_GROUND,
    AREA_ROAD,
    AREA_ROUGH,
    AREA_SHALLOW,
    AREA_SWIM,
    QUANT_SCALE,
    NULL_NEIGHBOR,
    decodeCnv,
    getPolyCenterWorld,
} from "./cnv_io.mjs";

const __filename = fileURLToPath(import.meta.url);
const TILES_ROOT = path.join(path.dirname(__filename), "out", "tiles");
const HIER_ROOT = path.join(path.dirname(__filename), "out", "hierarchy");

export const AREA_LIFT = 6;
export const STYLE_NAMES = ["balanced", "roads", "fastest", "waterWalk"];
export const STYLE_COSTS = {
    balanced: { [AREA_GROUND]: 1.0, [AREA_ROAD]: 0.8, [AREA_ROUGH]: 1.8, [AREA_SHALLOW]: 1.6, [AREA_SWIM]: 9.0 },
    roads:    { [AREA_GROUND]: 1.3, [AREA_ROAD]: 0.5, [AREA_ROUGH]: 3.0, [AREA_SHALLOW]: 1.9, [AREA_SWIM]: 11.0 },
    fastest:  { [AREA_GROUND]: 1.0, [AREA_ROAD]: 1.0, [AREA_ROUGH]: 1.15, [AREA_SHALLOW]: 1.2, [AREA_SWIM]: 8.0 },
    waterWalk:{ [AREA_GROUND]: 1.0, [AREA_ROAD]: 0.8, [AREA_ROUGH]: 1.8, [AREA_SHALLOW]: 1.0, [AREA_SWIM]: 1.0 },
};

// Clean-room Forever off-mesh lift connections (probed directly from our CNV3 tiles).
// Tagged with AREA_LIFT (6) so Engine.lua emits mode="lift" waypoints with zero CNH1 format break.
const OFF_MESH_LINKS = {
    0: [
        { name: "Undercity Courtyard -> Lower Ring", tileA: "31_28", a: [1866.2, 272.4, 61.9], tileB: "31_28", b: [1649.3, 243.8, -61.8], rideSec: 18, cost: 140 },
        { name: "Undercity Lift Lobby -> Lower Ring", tileA: "31_28", a: [1627.8, 234.4, 63.4], tileB: "31_28", b: [1649.3, 243.8, -61.8], rideSec: 18, cost: 140 },
    ],
    1: [
        { name: "Thunder Bluff East Lift", tileA: "32_33", a: [-980.8, -175.8, 32.3], tileB: "32_33", b: [-1025.9, -199.3, 159.2], rideSec: 20, cost: 150 },
        { name: "Thunder Bluff South Lift", tileA: "31_34", a: [-1360.0, 1.1, 47.1], tileB: "31_34", b: [-1239.3, 28.7, 128.5], rideSec: 20, cost: 150 },
        { name: "Thousand Needles Great Lift", tileA: "35_40", a: [-4643.8, -1835.1, 85.7], tileB: "35_40", b: [-4669.7, -1817.9, -44.3], rideSec: 22, cost: 160 },
    ],
};

function findClosestPoly3D(tile, centers, hx, hy, hz, maxZDiff = 18) {
    let best = -1;
    let bestScore = Infinity;
    for (let pi = 0; pi < tile.polys.length; pi++) {
        const cx = centers[pi * 3];
        const cy = centers[pi * 3 + 1];
        const cz = centers[pi * 3 + 2];
        const dz = Math.abs(cz - hz);
        if (dz > maxZDiff) continue;
        const score = Math.hypot(cx - hx, cy - hy) + dz * 2.0;
        if (score < bestScore) {
            bestScore = score;
            best = pi;
        }
    }
    return best;
}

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
        const topK = k[0], topV = v[0];
        const lastK = k.pop(), lastV = v.pop();
        if (k.length > 0) {
            k[0] = lastK; v[0] = lastV;
            let i = 0, n = k.length;
            while (true) {
                const l = i * 2 + 1, r = l + 1;
                let s = i;
                if (l < n && k[l] < k[s]) s = l;
                if (r < n && k[r] < k[s]) s = r;
                if (s === i) break;
                [k[i], k[s]] = [k[s], k[i]]; [v[i], v[s]] = [v[s], v[i]]; i = s;
            }
        }
        return [topK, topV];
    }
}

function extractBorderEdges(tile) {
    // Side indices: 0 = xMax (North), 1 = xMin (South), 2 = yMax (West), 3 = yMin (East)
    const { verts, polys } = tile;
    const maxQ = Math.round(TILE_SIZE * QUANT_SCALE);
    const eps = 6; // ~0.375 yd tolerance for border alignment
    const sides = [[], [], [], []];

    for (let pi = 0; pi < polys.length; pi++) {
        const p = polys[pi];
        const k = p.v.length;
        for (let ei = 0; ei < k; ei++) {
            // In Recast rcPolyMesh, tile-border portal edges are explicitly tagged 0x8000 | dir (32768..32771).
            // Internal wall edges are NULL_NEIGHBOR (0xffff).
            const nb = p.n[ei];
            if (nb !== NULL_NEIGHBOR && nb < 0x8000) continue;
            const a = p.v[ei] * 3, b = p.v[(ei + 1) % k] * 3;
            const ax = verts[a], ay = verts[a + 1], az = verts[a + 2];
            const bx = verts[b], by = verts[b + 1], bz = verts[b + 2];
            const wx0 = tile.xMin + ax / QUANT_SCALE, wy0 = tile.yMin + ay / QUANT_SCALE, wz0 = tile.zMin + az / QUANT_SCALE;
            const wx1 = tile.xMin + bx / QUANT_SCALE, wy1 = tile.yMin + by / QUANT_SCALE, wz1 = tile.zMin + bz / QUANT_SCALE;
            if (Math.abs(ax - maxQ) <= eps && Math.abs(bx - maxQ) <= eps) {
                sides[0].push({ pi, ei, t0: Math.min(wy0, wy1), t1: Math.max(wy0, wy1), z0: (wz0 + wz1) * 0.5, x: (wx0 + wx1) * 0.5, area: p.area });
            } else if (Math.abs(ax) <= eps && Math.abs(bx) <= eps) {
                sides[1].push({ pi, ei, t0: Math.min(wy0, wy1), t1: Math.max(wy0, wy1), z0: (wz0 + wz1) * 0.5, x: (wx0 + wx1) * 0.5, area: p.area });
            } else if (Math.abs(ay - maxQ) <= eps && Math.abs(by - maxQ) <= eps) {
                sides[2].push({ pi, ei, t0: Math.min(wx0, wx1), t1: Math.max(wx0, wx1), z0: (wz0 + wz1) * 0.5, y: (wy0 + wy1) * 0.5, area: p.area });
            } else if (Math.abs(ay) <= eps && Math.abs(by) <= eps) {
                sides[3].push({ pi, ei, t0: Math.min(wx0, wx1), t1: Math.max(wx0, wx1), z0: (wz0 + wz1) * 0.5, y: (wy0 + wy1) * 0.5, area: p.area });
            }
        }
    }
    return sides;
}

function buildTileGeomMeta(tile, centers) {
    const { verts, polys } = tile;
    const np = polys.length;
    const polyRadius = new Float32Array(np);
    const edgeMids = new Array(np);
    for (let pi = 0; pi < np; pi++) {
        const p = polys[pi];
        const k = p.v.length;
        const cx = centers[pi * 3];
        const cy = centers[pi * 3 + 1];
        let maxR = 0;
        for (let ei = 0; ei < k; ei++) {
            const vi = p.v[ei] * 3;
            const wx = tile.xMin + verts[vi] / QUANT_SCALE;
            const wy = tile.yMin + verts[vi + 1] / QUANT_SCALE;
            const r = Math.hypot(wx - cx, wy - cy);
            if (r > maxR) maxR = r;
        }
        polyRadius[pi] = maxR;

        const mids = new Array(k);
        for (let ei = 0; ei < k; ei++) {
            const v = p.n[ei];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const a = p.v[ei] * 3;
            const b = p.v[(ei + 1) % k] * 3;
            mids[ei] = [
                tile.xMin + (verts[a] + verts[b]) * 0.5 / QUANT_SCALE,
                tile.yMin + (verts[a + 1] + verts[b + 1]) * 0.5 / QUANT_SCALE,
                tile.zMin + (verts[a + 2] + verts[b + 2]) * 0.5 / QUANT_SCALE,
            ];
        }
        edgeMids[pi] = mids;
    }
    // Compute shared-vertex pinch bridges between disconnected initial components
    let pinchNbrs = null;
    if (np > 1) {
        const comp = new Int32Array(np);
        comp.fill(-1);
        let cid = 0;
        const q = [];
        for (let pi = 0; pi < np; pi++) {
            if (comp[pi] !== -1) continue;
            comp[pi] = cid;
            q.length = 0;
            q.push(pi);
            let qi = 0;
            while (qi < q.length) {
                const u = q[qi++];
                const un = polys[u].n;
                for (let ei = 0; ei < un.length; ei++) {
                    const v = un[ei];
                    if (v === NULL_NEIGHBOR || v >= 0x8000 || comp[v] !== -1) continue;
                    comp[v] = cid;
                    q.push(v);
                }
            }
            cid++;
        }
        if (cid > 1) {
            const v2p = new Map();
            for (let pi = 0; pi < np; pi++) {
                const pv = polys[pi].v;
                for (let ei = 0; ei < pv.length; ei++) {
                    const vi = pv[ei];
                    const cur = v2p.get(vi);
                    if (cur === undefined) {
                        v2p.set(vi, pi);
                    } else if (typeof cur === "number") {
                        v2p.set(vi, [cur, pi]);
                    } else {
                        cur.push(pi);
                    }
                }
            }
            const addPinch = (a, b, mid) => {
                if (!pinchNbrs) pinchNbrs = new Array(np).fill(null);
                let list = pinchNbrs[a];
                if (!list) {
                    pinchNbrs[a] = [{ to: b, mid }];
                    return;
                }
                for (let idx = 0; idx < list.length; idx++) {
                    if (list[idx].to === b) return;
                }
                list.push({ to: b, mid });
            };
            for (const [vi, list] of v2p) {
                if (typeof list === "number") continue;
                let mid = null;
                for (let i = 0; i < list.length - 1; i++) {
                    const pA = list[i];
                    const cA = comp[pA];
                    for (let j = i + 1; j < list.length; j++) {
                        const pB = list[j];
                        if (cA !== comp[pB] && Math.abs(centers[pA * 3 + 2] - centers[pB * 3 + 2]) <= 2.5) {
                            if (!mid) {
                                const vo = vi * 3;
                                mid = [
                                    tile.xMin + verts[vo] / QUANT_SCALE,
                                    tile.yMin + verts[vo + 1] / QUANT_SCALE,
                                    tile.zMin + verts[vo + 2] / QUANT_SCALE,
                                ];
                            }
                            addPinch(pA, pB, mid);
                            addPinch(pB, pA, mid);
                        }
                    }
                }
            }
        }
    }
    return { polyRadius, edgeMids, pinchNbrs };
}

function intraTileDijkstra(tile, centers, edgeMids, pinchNbrs, srcPoly, weights) {
    const np = tile.polys.length;
    const dist = new Float64Array(np);
    dist.fill(Infinity);
    dist[srcPoly] = 0;
    const heap = new MinHeap();
    heap.push(0, srcPoly);
    while (heap.size > 0) {
        const [d, u] = heap.pop();
        if (d > dist[u]) continue;
        const p = tile.polys[u];
        const mids = edgeMids[u];
        const ux = centers[u * 3], uy = centers[u * 3 + 1], uz = centers[u * 3 + 2];
        const wu = weights[p.area] ?? 1.0;
        for (let i = 0; i < p.n.length; i++) {
            const v = p.n[i];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const vp = tile.polys[v];
            const wv = weights[vp.area] ?? 1.0;
            const mid = mids[i];
            const d1 = Math.hypot(mid[0] - ux, mid[1] - uy, (mid[2] - uz) * 0.5);
            const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
            const nd = d + d1 * wu + d2 * wv;
            if (nd < dist[v]) {
                dist[v] = nd;
                heap.push(nd, v);
            }
        }
        const pn = pinchNbrs && pinchNbrs[u];
        if (pn) {
            for (let i = 0; i < pn.length; i++) {
                const { to: v, mid } = pn[i];
                const vp = tile.polys[v];
                const wv = weights[vp.area] ?? 1.0;
                const d1 = Math.hypot(mid[0] - ux, mid[1] - uy, (mid[2] - uz) * 0.5);
                const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
                const nd = d + d1 * wu + d2 * wv;
                if (nd < dist[v]) {
                    dist[v] = nd;
                    heap.push(nd, v);
                }
            }
        }
    }
    return dist;
}

function intraTileDijkstraFromPoint(tile, centers, edgeMids, pinchNbrs, srcPoly, sx, sy, sz, weights) {
    const np = tile.polys.length;
    const dist = new Float64Array(np);
    dist.fill(Infinity);
    dist[srcPoly] = 0;
    const heap = new MinHeap();
    const sp = tile.polys[srcPoly];
    const sMids = edgeMids[srcPoly];
    const wSrc = weights[sp.area] ?? 1.0;
    for (let i = 0; i < sp.n.length; i++) {
        const v = sp.n[i];
        if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
        const vp = tile.polys[v];
        const wv = weights[vp.area] ?? 1.0;
        const mid = sMids[i];
        const d1 = Math.hypot(mid[0] - sx, mid[1] - sy, (mid[2] - sz) * 0.5);
        const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
        const nd = d1 * wSrc + d2 * wv;
        if (nd < dist[v]) {
            dist[v] = nd;
            heap.push(nd, v);
        }
    }
    const srcPn = pinchNbrs && pinchNbrs[srcPoly];
    if (srcPn) {
        for (let i = 0; i < srcPn.length; i++) {
            const { to: v, mid } = srcPn[i];
            const vp = tile.polys[v];
            const wv = weights[vp.area] ?? 1.0;
            const d1 = Math.hypot(mid[0] - sx, mid[1] - sy, (mid[2] - sz) * 0.5);
            const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
            const nd = d1 * wSrc + d2 * wv;
            if (nd < dist[v]) {
                dist[v] = nd;
                heap.push(nd, v);
            }
        }
    }
    while (heap.size > 0) {
        const [d, u] = heap.pop();
        if (d > dist[u]) continue;
        const p = tile.polys[u];
        const mids = edgeMids[u];
        const ux = centers[u * 3], uy = centers[u * 3 + 1], uz = centers[u * 3 + 2];
        const wu = weights[p.area] ?? 1.0;
        for (let i = 0; i < p.n.length; i++) {
            const v = p.n[i];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const vp = tile.polys[v];
            const wv = weights[vp.area] ?? 1.0;
            const mid = mids[i];
            const d1 = Math.hypot(mid[0] - ux, mid[1] - uy, (mid[2] - uz) * 0.5);
            const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
            const nd = d + d1 * wu + d2 * wv;
            if (nd < dist[v]) {
                dist[v] = nd;
                heap.push(nd, v);
            }
        }
        const pn = pinchNbrs && pinchNbrs[u];
        if (pn) {
            for (let i = 0; i < pn.length; i++) {
                const { to: v, mid } = pn[i];
                const vp = tile.polys[v];
                const wv = weights[vp.area] ?? 1.0;
                const d1 = Math.hypot(mid[0] - ux, mid[1] - uy, (mid[2] - uz) * 0.5);
                const d2 = Math.hypot(centers[v * 3] - mid[0], centers[v * 3 + 1] - mid[1], (centers[v * 3 + 2] - mid[2]) * 0.5);
                const nd = d + d1 * wu + d2 * wv;
                if (nd < dist[v]) {
                    dist[v] = nd;
                    heap.push(nd, v);
                }
            }
        }
    }
    return dist;
}

function buildHierarchy(mapId) {
    const t0 = performance.now();
    const mapDir = path.join(TILES_ROOT, String(mapId));
    const files = fs.readdirSync(mapDir).filter((f) => f.endsWith(".cnv"));
    const tiles = new Map();
    const borderEdges = new Map();
    const tileCenters = new Map();

    for (const f of files) {
        const tile = decodeCnv(fs.readFileSync(path.join(mapDir, f)));
        const tk = `${tile.tx}_${tile.ty}`;
        tiles.set(tk, tile);
        borderEdges.set(tk, extractBorderEdges(tile));
        const centers = new Float32Array(tile.polys.length * 3);
        for (let i = 0; i < tile.polys.length; i++) {
            const [cx, cy, cz] = getPolyCenterWorld(tile, tile.polys[i]);
            centers[i * 3] = cx; centers[i * 3 + 1] = cy; centers[i * 3 + 2] = cz;
        }
        tileCenters.set(tk, centers);
    }

    // 1. Cross-tile portal stitching with contiguous-seam merging
    const portals = []; // { id, tileKey, poly, x, y, z, area }
    const tilePortals = new Map();
    for (const tk of tiles.keys()) tilePortals.set(tk, []);
    const seamEdges = [];
    let rawOverlapCount = 0;

    function stitchSeam(tkA, listA, tkB, listB, isXBoundary) {
        const overlaps = [];
        for (const eA of listA) {
            for (const eB of listB) {
                const ov0 = Math.max(eA.t0, eB.t0);
                const ov1 = Math.min(eA.t1, eB.t1);
                if (ov1 - ov0 < 0.25) continue;
                if (Math.abs(eA.z0 - eB.z0) > 1.0) continue;
                rawOverlapCount++;
                overlaps.push({
                    t0: ov0,
                    t1: ov1,
                    zA: eA.z0,
                    zB: eB.z0,
                    coord: isXBoundary ? (eA.x + eB.x) * 0.5 : (eA.y + eB.y) * 0.5,
                    pA: eA.pi,
                    pB: eB.pi,
                    areaA: eA.area,
                    areaB: eB.area,
                });
            }
        }
        if (overlaps.length === 0) return;

        // Sort along seam axis t, then merge contiguous segments (gap <= 1.5 yd, |Δz| <= 1.0 yd, same area, max width <= 64 yd)
        overlaps.sort((a, b) => a.t0 - b.t0 || a.zA - b.zA);
        const groups = [];
        for (const ov of overlaps) {
            const zMid = (ov.zA + ov.zB) * 0.5;
            let merged = false;
            for (let g = groups.length - 1; g >= Math.max(0, groups.length - 8); g--) {
                const grp = groups[g];
                const newT1 = Math.max(grp.t1, ov.t1);
                if (
                    ov.t0 <= grp.t1 + 1.5 &&
                    newT1 - grp.t0 <= 64 &&
                    Math.abs(zMid - grp.zMid) <= 1.0 &&
                    ov.areaA === grp.areaA
                ) {
                    const prevW = grp.t1 - grp.t0;
                    const curW = ov.t1 - ov.t0;
                    grp.t1 = newT1;
                    grp.zMid = (grp.zMid * prevW + zMid * curW) / (prevW + curW);
                    grp.members.push(ov);
                    merged = true;
                    break;
                }
            }
            if (!merged) {
                groups.push({
                    t0: ov.t0,
                    t1: ov.t1,
                    zMid,
                    coord: ov.coord,
                    areaA: ov.areaA,
                    areaB: ov.areaB,
                    members: [ov],
                });
            }
        }

        // Emit one portal pair at the midpoint of each merged contiguous opening
        for (const grp of groups) {
            const midT = (grp.t0 + grp.t1) * 0.5;
            // Pick the member segment closest to midT so the portal binds directly to its exact polygon
            let best = grp.members[0], bestDist = Infinity;
            for (const m of grp.members) {
                const md = Math.abs((m.t0 + m.t1) * 0.5 - midT);
                if (md < bestDist) { bestDist = md; best = m; }
            }
            const x = isXBoundary ? best.coord : midT;
            const y = isXBoundary ? midT : best.coord;
            const z = (best.zA + best.zB) * 0.5;
            const idA = portals.length;
            portals.push({ id: idA, tileKey: tkA, poly: best.pA, x, y, z, area: best.areaA });
            tilePortals.get(tkA).push(idA);
            const idB = portals.length;
            portals.push({ id: idB, tileKey: tkB, poly: best.pB, x, y, z, area: best.areaB });
            tilePortals.get(tkB).push(idB);
            seamEdges.push([idA, idB, Math.max(0.05, Math.abs(best.zA - best.zB) * 0.25)]);
        }
    }

    for (const [tk, tile] of tiles) {
        const sidesA = borderEdges.get(tk);
        const tkN = `${tile.tx}_${tile.ty - 1}`;
        if (tiles.has(tkN)) stitchSeam(tk, sidesA[0], tkN, borderEdges.get(tkN)[1], true);
        const tkW = `${tile.tx - 1}_${tile.ty}`;
        if (tiles.has(tkW)) stitchSeam(tk, sidesA[2], tkW, borderEdges.get(tkW)[3], false);
    }

    // 1b. Inject clean-room off-mesh lift links BEFORE intra-tile Dijkstra so lifts connect to tile portals
    const liftLinks = OFF_MESH_LINKS[mapId] || [];
    const liftEdges = [];
    for (const link of liftLinks) {
        const tileA = tiles.get(link.tileA);
        const tileB = tiles.get(link.tileB);
        if (!tileA || !tileB) continue;
        const cA = tileCenters.get(link.tileA);
        const cB = tileCenters.get(link.tileB);
        const pA = findClosestPoly3D(tileA, cA, link.a[0], link.a[1], link.a[2], 18);
        const pB = findClosestPoly3D(tileB, cB, link.b[0], link.b[1], link.b[2], 18);
        if (pA < 0 || pB < 0) {
            console.warn(`WARNING: Could not resolve lift link "${link.name}" on Map ${mapId}`);
            continue;
        }
        const idA = portals.length;
        portals.push({ id: idA, tileKey: link.tileA, poly: pA, x: cA[pA * 3], y: cA[pA * 3 + 1], z: cA[pA * 3 + 2], area: AREA_LIFT });
        tilePortals.get(link.tileA).push(idA);
        const idB = portals.length;
        portals.push({ id: idB, tileKey: link.tileB, poly: pB, x: cB[pB * 3], y: cB[pB * 3 + 1], z: cB[pB * 3 + 2], area: AREA_LIFT });
        tilePortals.get(link.tileB).push(idB);
        liftEdges.push([idA, idB, link.cost]);
    }

    // Build adjacency list: seam edges + lift edges + 4-style intra-tile portal edges
    let adj = Array.from({ length: portals.length }, () => []);
    for (const [a, b, w] of seamEdges) {
        const ws = [w, w, w, w];
        adj[a].push({ to: b, ws, seam: true });
        adj[b].push({ to: a, ws, seam: true });
    }
    for (const [a, b, w] of liftEdges) {
        const ws = [w, w, w, w];
        adj[a].push({ to: b, ws, lift: true });
        adj[b].push({ to: a, ws, lift: true });
    }

    const LARGE_POLY_R = 25;
    const minStyleW = STYLE_NAMES.map((name) => Math.min(...Object.values(STYLE_COSTS[name])));
    let intraEdgeCount = 0;
    let zeroWeightAnomalies = 0;
    for (const [tk, pList] of tilePortals) {
        if (pList.length < 2) continue;
        const tile = tiles.get(tk);
        const centers = tileCenters.get(tk);
        const { polyRadius, edgeMids, pinchNbrs } = buildTileGeomMeta(tile, centers);
        const uniqPolys = [...new Set(pList.map((pid) => portals[pid].poly))];
        const smallPolys = uniqPolys.filter((sp) => polyRadius[sp] <= LARGE_POLY_R);
        const largePortals = pList.filter((pid) => polyRadius[portals[pid].poly] > LARGE_POLY_R);
        const distByStyle = new Array(STYLE_NAMES.length);
        const portalDistByStyle = new Array(STYLE_NAMES.length);
        for (let si = 0; si < STYLE_NAMES.length; si++) {
            const weights = STYLE_COSTS[STYLE_NAMES[si]];
            const pMap = new Map();
            for (const sp of smallPolys) pMap.set(sp, intraTileDijkstra(tile, centers, edgeMids, pinchNbrs, sp, weights));
            distByStyle[si] = pMap;
            const ptMap = new Map();
            for (const pid of largePortals) {
                const pt = portals[pid];
                ptMap.set(pid, intraTileDijkstraFromPoint(tile, centers, edgeMids, pinchNbrs, pt.poly, pt.x, pt.y, pt.z, weights));
            }
            portalDistByStyle[si] = ptMap;
        }
        const computePairCost = (si, pA, pB) => {
            const weights = STYLE_COSTS[STYLE_NAMES[si]];
            const euclid3D = Math.hypot(pA.x - pB.x, pA.y - pB.y, (pA.z - pB.z) * 0.5);
            if (pA.poly === pB.poly) {
                const paArea = tile.polys[pA.poly].area;
                return Math.max(euclid3D * (weights[paArea] ?? 1.0), euclid3D * minStyleW[si]);
            }
            const distVec = polyRadius[pA.poly] > LARGE_POLY_R
                ? portalDistByStyle[si].get(pA.id)
                : distByStyle[si].get(pA.poly);
            let d = distVec[pB.poly];
            if (!Number.isFinite(d)) return Infinity;
            if (polyRadius[pB.poly] > LARGE_POLY_R) {
                const pb = tile.polys[pB.poly];
                const bMids = edgeMids[pB.poly];
                const wb = weights[pb.area] ?? 1.0;
                const wa = weights[tile.polys[pA.poly].area] ?? 1.0;
                let refined = Infinity;
                for (let ei = 0; ei < pb.n.length; ei++) {
                    const u = pb.n[ei];
                    if (u === NULL_NEIGHBOR || u >= 0x8000) continue;
                    const mid = bMids[ei];
                    const dMidB = Math.hypot(pB.x - mid[0], pB.y - mid[1], (pB.z - mid[2]) * 0.5) * wb;
                    if (u === pA.poly) {
                        const cand = Math.hypot(mid[0] - pA.x, mid[1] - pA.y, (mid[2] - pA.z) * 0.5) * wa + dMidB;
                        if (cand < refined) refined = cand;
                    } else if (Number.isFinite(distVec[u])) {
                        const wu = weights[tile.polys[u].area] ?? 1.0;
                        const cand = distVec[u]
                            + Math.hypot(mid[0] - centers[u * 3], mid[1] - centers[u * 3 + 1], (mid[2] - centers[u * 3 + 2]) * 0.5) * wu
                            + dMidB;
                        if (cand < refined) refined = cand;
                    }
                }
                if (Number.isFinite(refined)) d = refined;
            }
            const floorW = euclid3D * minStyleW[si];
            return d < floorW ? floorW : d;
        };
        for (let i = 0; i < pList.length; i++) {
            const pA = portals[pList[i]];
            for (let j = i + 1; j < pList.length; j++) {
                const pB = portals[pList[j]];
                const d0 = computePairCost(0, pA, pB);
                if (!Number.isFinite(d0)) continue;
                const ws = [
                    Number(d0.toFixed(1)),
                    Number(computePairCost(1, pA, pB).toFixed(1)),
                    Number(computePairCost(2, pA, pB).toFixed(1)),
                    Number(computePairCost(3, pA, pB).toFixed(1)),
                ];
                const e3 = Math.hypot(pA.x - pB.x, pA.y - pB.y, (pA.z - pB.z) * 0.5);
                if (e3 > 0.5 && (ws[0] <= 0 || ws[1] <= 0 || ws[2] <= 0 || ws[3] <= 0)) zeroWeightAnomalies++;
                adj[pA.id].push({ to: pB.id, ws });
                adj[pB.id].push({ to: pA.id, ws });
                intraEdgeCount++;
            }
        }
    }
    if (zeroWeightAnomalies > 0) {
        console.warn(`WARNING: Map ${mapId} has ${zeroWeightAnomalies} zero-weight intra-tile portal edges!`);
    }

    // 2b. Prune tiny isolated cliff/roof portal components (size < 6 with no lift portals)
    let prunedIsolatedPortals = 0;
    {
        const rawN = portals.length;
        const compOf = new Int32Array(rawN);
        compOf.fill(-1);
        const keepComp = [];
        let cid = 0;
        for (let i = 0; i < rawN; i++) {
            if (compOf[i] !== -1) continue;
            compOf[i] = cid;
            const q = [i];
            let hasLift = portals[i].area === AREA_LIFT;
            for (let qi = 0; qi < q.length; qi++) {
                const u = q[qi];
                for (const e of adj[u]) {
                    const v = e.to;
                    if (compOf[v] === -1) {
                        compOf[v] = cid;
                        q.push(v);
                        if (portals[v].area === AREA_LIFT) hasLift = true;
                    }
                }
            }
            keepComp.push(q.length >= 6 || hasLift);
            cid++;
        }
        const oldToNew = new Int32Array(rawN);
        oldToNew.fill(-1);
        const keptPortals = [];
        for (let i = 0; i < rawN; i++) {
            if (keepComp[compOf[i]]) {
                oldToNew[i] = keptPortals.length;
                keptPortals.push({ ...portals[i], id: keptPortals.length });
            } else {
                prunedIsolatedPortals++;
            }
        }
        const keptAdj = Array.from({ length: keptPortals.length }, () => []);
        for (let i = 0; i < rawN; i++) {
            const ni = oldToNew[i];
            if (ni === -1) continue;
            for (const e of adj[i]) {
                const nv = oldToNew[e.to];
                if (nv !== -1) keptAdj[ni].push({ ...e, to: nv });
            }
        }
        portals.length = 0;
        for (const p of keptPortals) portals.push(p);
        adj = keptAdj;
    }

    // 3. 16-landmark Farthest-Point ALT table baked using `balanced` (style 0) weights!
    // Engine.lua scales by provably admissible area-weight ratio alpha: balanced=1.0, roads=0.625, fastest=0.638.
    const nP = portals.length;
    const balAdj = adj.map((list) => list.map((e) => [e.to, e.ws[0]]));
    function portalDijkstra(src) {
        const dist = new Float64Array(nP);
        dist.fill(Infinity);
        if (src < 0 || src >= nP) return dist;
        dist[src] = 0;
        const h = new MinHeap();
        h.push(0, src);
        while (h.size > 0) {
            const [d, u] = h.pop();
            if (d > dist[u]) continue;
            for (const [v, w] of balAdj[u]) {
                const nd = d + w;
                if (nd < dist[v]) { dist[v] = nd; h.push(nd, v); }
            }
        }
        return dist;
    }

    const numLandmarks = Math.min(16, nP);
    const landmarks = [];
    const landmarkDists = [];
    if (nP > 0) {
        // Pick seed in the LARGEST connected component so landmarks always span the main continent
        const seen = new Uint8Array(nP);
        let mainCompNodes = [];
        for (let i = 0; i < nP; i++) {
            if (seen[i]) continue;
            seen[i] = 1;
            const q = [i];
            for (let qi = 0; qi < q.length; qi++) {
                for (const [v] of balAdj[q[qi]]) {
                    if (!seen[v]) { seen[v] = 1; q.push(v); }
                }
            }
            if (q.length > mainCompNodes.length) mainCompNodes = q;
        }
        const mainLandNodes = mainCompNodes.filter((u) => {
            const a = portals[u].area;
            return a === AREA_GROUND || a === AREA_ROAD;
        });
        const lmPool = mainLandNodes.length >= numLandmarks ? mainLandNodes : mainCompNodes;
        let seed = lmPool[0] ?? 0;
        let bestDeg = -1;
        for (const u of lmPool) {
            if (balAdj[u].length > bestDeg) { bestDeg = balAdj[u].length; seed = u; }
        }
        const minDistToLM = new Float32Array(nP);
        minDistToLM.fill(Infinity);
        for (let li = 0; li < numLandmarks; li++) {
            let pick = seed;
            if (li > 0) {
                let farD = -1;
                for (const i of lmPool) {
                    if (Number.isFinite(minDistToLM[i]) && minDistToLM[i] > farD) {
                        farD = minDistToLM[i]; pick = i;
                    }
                }
                if (farD <= 0) break;
            }
            landmarks.push(pick);
            const dArr = portalDijkstra(pick);
            landmarkDists.push(Array.from(dArr, (v) => (Number.isFinite(v) ? Number(v.toFixed(1)) : -1)));
            for (let i = 0; i < nP; i++) {
                if (dArr[i] < minDistToLM[i]) minDistToLM[i] = dArr[i];
            }
        }
    }

    // 4. Greedy min-degree CCH contraction order (for Phase 3 CCH upward search)
    let shortcuts = 0;
    const MAX_CCH_NODES = 16000;
    if (nP <= MAX_CCH_NODES) {
        const cchSets = balAdj.map((list, i) => {
            const s = new Set();
            for (const [v] of list) if (v !== i) s.add(v);
            return s;
        });
        const removed = new Uint8Array(nP);
        const orderHeap = new MinHeap();
        for (let i = 0; i < nP; i++) orderHeap.push(cchSets[i].size, i);
        while (orderHeap.size > 0) {
            const [d, u] = orderHeap.pop();
            if (removed[u] || d !== cchSets[u].size) continue;
            removed[u] = 1;
            const nbrs = [...cchSets[u]];
            for (let i = 0; i < nbrs.length; i++) {
                const a = nbrs[i];
                cchSets[a].delete(u);
                for (let j = i + 1; j < nbrs.length; j++) {
                    const b = nbrs[j];
                    if (!cchSets[a].has(b)) {
                        cchSets[a].add(b);
                        cchSets[b].add(a);
                        shortcuts++;
                    }
                }
                orderHeap.push(cchSets[a].size, a);
            }
        }
    }

    const ms = Math.round(performance.now() - t0);
    const out = {
        mapId,
        styles: STYLE_NAMES,
        tileCount: tiles.size,
        portalCount: nP,
        rawOverlapCount,
        seamEdges: seamEdges.length,
        intraEdges: intraEdgeCount,
        landmarks,
        landmarkDists,
        cchShortcuts: shortcuts,
        buildMs: ms,
        portals,
        adj,
    };

    fs.mkdirSync(HIER_ROOT, { recursive: true });
    fs.writeFileSync(path.join(HIER_ROOT, `${mapId}.json`), JSON.stringify(out));

    console.log(
        `Hierarchy Map ${mapId}: tiles=${tiles.size} rawOverlaps=${rawOverlapCount} -> mergedPortals=${nP} ` +
        `(prunedIsolated=${prunedIsolatedPortals}, lifts=${liftEdges.length}) ` +
        `seamEdges=${seamEdges.length} intraEdges=${intraEdgeCount} landmarks=${landmarks.length} cchShortcuts=${shortcuts} (${ms}ms)`
    );
    return out;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
    let mapId = 0;
    const args = process.argv.slice(2);
    for (let i = 0; i < args.length; i++) {
        if (args[i] === "--map") mapId = parseInt(args[++i], 10);
    }
    buildHierarchy(mapId);
}
