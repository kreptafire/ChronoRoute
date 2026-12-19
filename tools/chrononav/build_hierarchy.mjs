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

export const STYLE_NAMES = ["balanced", "roads", "fastest", "waterWalk"];
export const STYLE_COSTS = {
    balanced: { [AREA_GROUND]: 1.0, [AREA_ROAD]: 0.8, [AREA_ROUGH]: 1.8, [AREA_SHALLOW]: 1.3, [AREA_SWIM]: 3.0 },
    roads:    { [AREA_GROUND]: 1.3, [AREA_ROAD]: 0.5, [AREA_ROUGH]: 3.0, [AREA_SHALLOW]: 1.6, [AREA_SWIM]: 3.5 },
    fastest:  { [AREA_GROUND]: 1.0, [AREA_ROAD]: 1.0, [AREA_ROUGH]: 1.15, [AREA_SHALLOW]: 1.05, [AREA_SWIM]: 3.0 },
    waterWalk:{ [AREA_GROUND]: 1.0, [AREA_ROAD]: 0.8, [AREA_ROUGH]: 1.8, [AREA_SHALLOW]: 1.0, [AREA_SWIM]: 1.0 },
};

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

function intraTileDijkstra(tile, centers, srcPoly, weights) {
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
        const ux = centers[u * 3], uy = centers[u * 3 + 1], uz = centers[u * 3 + 2];
        const wu = weights[p.area] ?? 1.0;
        for (let i = 0; i < p.n.length; i++) {
            const v = p.n[i];
            if (v === NULL_NEIGHBOR || v >= 0x8000) continue;
            const vp = tile.polys[v];
            const wv = weights[vp.area] ?? 1.0;
            const stepLen = Math.hypot(centers[v * 3] - ux, centers[v * 3 + 1] - uy, (centers[v * 3 + 2] - uz) * 0.5);
            const nd = d + stepLen * (wu + wv) * 0.5;
            if (nd < dist[v]) {
                dist[v] = nd;
                heap.push(nd, v);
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

    // Build adjacency list: seam edges + 4-style intra-tile portal edges
    const adj = Array.from({ length: portals.length }, () => []);
    for (const [a, b, w] of seamEdges) {
        const ws = [w, w, w, w];
        adj[a].push({ to: b, ws, seam: true });
        adj[b].push({ to: a, ws, seam: true });
    }

    let intraEdgeCount = 0;
    for (const [tk, pList] of tilePortals) {
        if (pList.length < 2) continue;
        const tile = tiles.get(tk);
        const centers = tileCenters.get(tk);
        const uniqPolys = [...new Set(pList.map((pid) => portals[pid].poly))];
        const distByStyle = new Map();
        for (let si = 0; si < STYLE_NAMES.length; si++) {
            const weights = STYLE_COSTS[STYLE_NAMES[si]];
            const map = new Map();
            for (const sp of uniqPolys) map.set(sp, intraTileDijkstra(tile, centers, sp, weights));
            distByStyle.set(si, map);
        }
        for (let i = 0; i < pList.length; i++) {
            const pA = portals[pList[i]];
            for (let j = i + 1; j < pList.length; j++) {
                const pB = portals[pList[j]];
                const d0 = distByStyle.get(0).get(pA.poly)[pB.poly];
                if (!Number.isFinite(d0)) continue;
                const ws = [
                    Number(d0.toFixed(1)),
                    Number(distByStyle.get(1).get(pA.poly)[pB.poly].toFixed(1)),
                    Number(distByStyle.get(2).get(pA.poly)[pB.poly].toFixed(1)),
                    Number(distByStyle.get(3).get(pA.poly)[pB.poly].toFixed(1)),
                ];
                adj[pA.id].push({ to: pB.id, ws });
                adj[pB.id].push({ to: pA.id, ws });
                intraEdgeCount++;
            }
        }
    }

    // 3. 16-landmark Farthest-Point ALT table (provably admissible: min weight across all 4 styles!)
    const nP = portals.length;
    const minAdj = adj.map((list) => list.map((e) => [e.to, Math.min(...e.ws)]));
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
            for (const [v, w] of minAdj[u]) {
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
        let seed = 0, bestDeg = -1;
        for (let i = 0; i < nP; i++) {
            if (minAdj[i].length > bestDeg) { bestDeg = minAdj[i].length; seed = i; }
        }
        const minDistToLM = new Float32Array(nP);
        minDistToLM.fill(Infinity);
        for (let li = 0; li < numLandmarks; li++) {
            let pick = seed;
            if (li > 0) {
                let farD = -1;
                for (let i = 0; i < nP; i++) {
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
        const cchSets = minAdj.map((list, i) => {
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
