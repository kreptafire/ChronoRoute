// Compact flat TypedArray JS mirror of ChronoNav's CNH1 G_portal macro distance engine.
// Used by tools/ml/train_neural_solver.mjs --unified-cnh to benchmark the full 1-60 simulation
// directly on the unified ChronoNav CNH1 + walled-city/lift metric.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { decodeCnv, getPolyCenterWorld, QUANT_SCALE, NULL_NEIGHBOR, AREA_GROUND } from "./cnv_io.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const TILE_SIZE = 1600 / 3;
const WORLD_HALF = 32 * TILE_SIZE;
const AREA_LIFT = 6;
const MAX_ACTIVE_LMS = 8;
const MAX_MACRO_CACHE = 80000;

const BALANCED_W = [0, 1.0, 0.8, 1.8, 1.6, 9.0, 1.0];

const EXACT_CONNECT_TILES = {
    0: new Set(["31_48", "30_48", "31_47", "34_41", "33_41", "31_28", "31_29"]),
    1: new Set(["40_28", "40_29", "31_34", "32_33", "27_13", "35_40"]),
};

function worldToTile(x, y) {
    return [Math.floor((WORLD_HALF - y) / TILE_SIZE), Math.floor((WORLD_HALF - x) / TILE_SIZE)];
}

function pointInPoly(tile, pi, x, y) {
    const verts = tile.polys[pi].v;
    const n = verts.length;
    let inside = false;
    for (let i = 0, j = n - 1; i < n; j = i++) {
        const vi = verts[i], vj = verts[j];
        const xi = tile.worldVerts[vi * 3], yi = tile.worldVerts[vi * 3 + 1];
        const xj = tile.worldVerts[vj * 3], yj = tile.worldVerts[vj * 3 + 1];
        const intersect = ((yi > y) !== (yj > y)) && (x < (xj - xi) * (y - yi) / ((yj - yi) || 1e-9) + xi);
        if (intersect) inside = !inside;
    }
    return inside;
}

function buildCompactTile(buf) {
    const tile = decodeCnv(buf);
    const nV = tile.verts.length / 3;
    const worldVerts = new Float32Array(nV * 3);
    for (let i = 0; i < nV; i++) {
        worldVerts[i * 3] = tile.xMin + tile.verts[i * 3] / QUANT_SCALE;
        worldVerts[i * 3 + 1] = tile.yMin + tile.verts[i * 3 + 1] / QUANT_SCALE;
        worldVerts[i * 3 + 2] = tile.zMin + tile.verts[i * 3 + 2] / QUANT_SCALE;
    }
    const nP = tile.polys.length;
    const cx = new Float32Array(nP);
    const cy = new Float32Array(nP);
    const cz = new Float32Array(nP);
    const pArea = new Uint8Array(nP);
    for (let i = 0; i < nP; i++) {
        const c = getPolyCenterWorld(tile, tile.polys[i]);
        cx[i] = c[0]; cy[i] = c[1]; cz[i] = c[2];
        pArea[i] = tile.polys[i].area || AREA_GROUND;
    }
    tile.worldVerts = worldVerts;
    tile.cx = cx; tile.cy = cy; tile.cz = cz; tile.pArea = pArea;
    return tile;
}

function findNearestPoly(tile, x, y, z) {
    const nP = tile.polys.length;
    const hasZ = (typeof z === "number" && Number.isFinite(z));
    let bestIn = -1, bestInDz = Infinity;
    let bestOut = -1, bestOutD2 = Infinity;
    for (let pi = 0; pi < nP; pi++) {
        const dx = tile.cx[pi] - x;
        const dy = tile.cy[pi] - y;
        const d2 = dx * dx + dy * dy;
        const dz = hasZ ? Math.abs(tile.cz[pi] - z) : 0;
        if (d2 <= 100 * 100 && pointInPoly(tile, pi, x, y)) {
            if (dz < bestInDz && (!hasZ || dz <= 18)) {
                bestInDz = dz;
                bestIn = pi;
            }
        }
        const score = d2 + dz * dz * (hasZ ? 9 : 0);
        if (score < bestOutD2) {
            bestOutD2 = score;
            bestOut = pi;
        }
    }
    return bestIn >= 0 ? bestIn : bestOut;
}

function buildCompactHier(mapId) {
    const jsonPath = path.join(__dirname, "out", "hierarchy", `${mapId}.json`);
    if (!fs.existsSync(jsonPath)) return null;
    const raw = JSON.parse(fs.readFileSync(jsonPath, "utf8"));
    const nP = raw.portals.length;
    const px = new Float32Array(nP);
    const py = new Float32Array(nP);
    const pz = new Float32Array(nP);
    const pPoly = new Int32Array(nP);
    const pArea = new Uint8Array(nP);
    const tilePortals = new Map();
    const tileHasLift = new Set();

    for (let i = 0; i < nP; i++) {
        const p = raw.portals[i];
        px[i] = p.x; py[i] = p.y; pz[i] = p.z;
        pPoly[i] = p.poly;
        pArea[i] = p.area || AREA_GROUND;
        let arr = tilePortals.get(p.tileKey);
        if (!arr) { arr = []; tilePortals.set(p.tileKey, arr); }
        arr.push(i);
        if (pArea[i] === AREA_LIFT) tileHasLift.add(p.tileKey);
    }

    let nE = 0;
    for (let i = 0; i < nP; i++) nE += (raw.adj[i]?.length || 0);
    const eStart = new Int32Array(nP);
    const eEnd = new Int32Array(nP);
    const eTo = new Int32Array(nE);
    const eW0 = new Float32Array(nE); // balanced
    const eW2 = new Float32Array(nE); // fastest (phys)
    let ptr = 0;
    for (let i = 0; i < nP; i++) {
        eStart[i] = ptr;
        const list = raw.adj[i] || [];
        for (let j = 0; j < list.length; j++) {
            const e = list[j];
            eTo[ptr] = e.to;
            eW0[ptr] = e.ws[0];
            eW2[ptr] = e.ws[2];
            ptr++;
        }
        eEnd[i] = ptr;
    }

    // Connected components
    const pComp = new Int32Array(nP);
    let cid = 0, mainComp = 0, mainSize = -1;
    const q = new Int32Array(nP);
    for (let i = 0; i < nP; i++) {
        if (pComp[i] !== 0) continue;
        cid++;
        pComp[i] = cid;
        let qh = 0, qt = 1;
        q[0] = i;
        while (qh < qt) {
            const u = q[qh++];
            for (let ei = eStart[u]; ei < eEnd[u]; ei++) {
                const v = eTo[ei];
                if (pComp[v] === 0) {
                    pComp[v] = cid;
                    q[qt++] = v;
                }
            }
        }
        if (qt > mainSize) { mainSize = qt; mainComp = cid; }
    }

    // Landmarks (quantized 2-yd uint16, exact match with CNH1)
    const nLM = raw.landmarkDists ? raw.landmarkDists.length : 0;
    const lm = new Float32Array(nLM * nP);
    for (let l = 0; l < nLM; l++) {
        const row = raw.landmarkDists[l];
        const base = l * nP;
        for (let i = 0; i < nP; i++) {
            const v = row[i];
            lm[base + i] = (Number.isFinite(v) && v >= 0 && v < 1e9) ? v : -1;
        }
    }

    // Load exact walled-city / lift CNV tiles for this map
    const exactSet = EXACT_CONNECT_TILES[mapId];
    const exactTiles = new Map();
    if (exactSet) {
        const tileDir = path.join(__dirname, "out", "tiles", String(mapId));
        for (const tk of exactSet) {
            const fp = path.join(tileDir, `${tk}.cnv`);
            if (fs.existsSync(fp)) {
                exactTiles.set(tk, buildCompactTile(fs.readFileSync(fp)));
            }
        }
    }

    // Stamped scratch arrays for zero-GC ALT & tile Dijkstra
    const seen = new Int32Array(nP);
    const closed = new Int32Array(nP);
    const gScore = new Float32Array(nP);
    const parent = new Int32Array(nP);
    const hVal = new Float32Array(nP);
    const hSt = new Int32Array(nP);
    const hk = new Float32Array(Math.max(4096, nP));
    const hv = new Int32Array(Math.max(4096, nP));

    return {
        mapId, nP, nLM, px, py, pz, pPoly, pArea,
        tilePortals, tileHasLift, eStart, eEnd, eTo, eW0, eW2,
        pComp, mainComp, lm, exactTiles,
        seen, closed, gScore, parent, hVal, hSt, hk, hv, stamp: 0,
        epCache: new Map(),
    };
}

export class CnhMacroOracle {
    constructor(mapIds = [0, 1, 2991]) {
        this.hiers = new Map();
        this.macroCache = new Map();
        for (const id of mapIds) {
            const h = buildCompactHier(id);
            if (h) this.hiers.set(id, h);
        }
    }

    _connectExact(h, tk, portals, x, y, z) {
        const tile = h.exactTiles.get(tk);
        if (!tile) return null;
        const isLift = h.tileHasLift.has(tk);
        const runFromPoly = (poly) => {
            const ek = `${tk}:${poly}`;
            let vec = h.epCache.get(ek);
            if (!vec) {
                const byPoly = new Map();
                let nUnique = 0;
                for (const pid of portals) {
                    const p = h.pPoly[pid];
                    if (p < 0 || p >= tile.polys.length) continue;
                    let arr = byPoly.get(p);
                    if (!arr) { arr = []; byPoly.set(p, arr); nUnique++; }
                    arr.push(pid);
                }
                if (nUnique === 0) return null;

                const nTP = tile.polys.length;
                const dist = new Float32Array(nTP);
                dist.fill(Infinity);
                const closed = new Uint8Array(nTP);
                const pqK = [], pqV = [];
                const push = (k, v) => {
                    pqK.push(k); pqV.push(v);
                    let i = pqK.length - 1;
                    while (i > 0) {
                        const p = (i - 1) >> 1;
                        if (pqK[p] <= pqK[i]) break;
                        let t = pqK[p]; pqK[p] = pqK[i]; pqK[i] = t;
                        t = pqV[p]; pqV[p] = pqV[i]; pqV[i] = t;
                        i = p;
                    }
                };
                const pop = () => {
                    const topV = pqV[0], topK = pqK[0];
                    const lastK = pqK.pop(), lastV = pqV.pop();
                    if (pqK.length > 0) {
                        pqK[0] = lastK; pqV[0] = lastV;
                        let i = 0; const len = pqK.length;
                        while (true) {
                            const l = i * 2 + 1, r = l + 1;
                            let s = i;
                            if (l < len && pqK[l] < pqK[s]) s = l;
                            if (r < len && pqK[r] < pqK[s]) s = r;
                            if (s === i) break;
                            let t = pqK[s]; pqK[s] = pqK[i]; pqK[i] = t;
                            t = pqV[s]; pqV[s] = pqV[i]; pqV[i] = t;
                            i = s;
                        }
                    }
                    return [topK, topV];
                };

                dist[poly] = 0;
                push(0, poly);
                const out = [];
                let found = 0;
                while (pqK.length > 0) {
                    const [d, u] = pop();
                    if (closed[u]) continue;
                    closed[u] = 1;
                    const ux = (u === poly) ? x : tile.cx[u];
                    const uy = (u === poly) ? y : tile.cy[u];
                    const uz = (u === poly) ? (typeof z === "number" ? z : tile.cz[u]) : tile.cz[u];
                    const wu = BALANCED_W[tile.pArea[u]] || 1.0;
                    const pids = byPoly.get(u);
                    if (pids) {
                        for (const pid of pids) {
                            const dx = h.px[pid] - ux, dy = h.py[pid] - uy, dz = (h.pz[pid] - uz) * 0.5;
                            out.push(pid, d + Math.sqrt(dx * dx + dy * dy + dz * dz) * wu);
                        }
                        found++;
                        if (found >= nUnique) break;
                    }
                    const nbs = tile.polys[u].n;
                    for (let j = 0; j < nbs.length; j++) {
                        const v = nbs[j];
                        if (v === NULL_NEIGHBOR || v < 0 || v >= nTP || closed[v]) continue;
                        const wv = BALANCED_W[tile.pArea[v]] || 1.0;
                        const dx = tile.cx[v] - ux, dy = tile.cy[v] - uy, dz = (tile.cz[v] - uz) * 0.5;
                        const nd = d + Math.sqrt(dx * dx + dy * dy + dz * dz) * (wu + wv) * 0.5;
                        if (nd < dist[v]) { dist[v] = nd; push(nd, v); }
                    }
                }
                if (out.length === 0) return null;
                if (h.epCache.size > 4096) h.epCache.clear();
                vec = Float32Array.from(out);
                h.epCache.set(ek, vec);
            }
            return vec;
        };

        const poly = findNearestPoly(tile, x, y, z);
        if (poly < 0) return null;
        let vec = runFromPoly(poly);
        if (!vec) return null;

        let hasMain = false;
        for (let i = 0; i < vec.length; i += 2) {
            if (h.pComp[vec[i] | 0] === h.mainComp) { hasMain = true; break; }
        }
        // Mirror Engine.lua:1697 — if a coordinate landed on a tiny isolated island/ledge polygon
        // inside a walled city tile (e.g. Undercity), snap to the nearest mainComp portal within 48 yd.
        if (!hasMain && !(isLift && typeof z === "number")) {
            let bestPid = -1, bestD2 = 48 * 48;
            for (const pid of portals) {
                if (h.pComp[pid] !== h.mainComp) continue;
                const d2 = (h.px[pid] - x) ** 2 + (h.py[pid] - y) ** 2;
                if (d2 < bestD2) { bestD2 = d2; bestPid = pid; }
            }
            if (bestPid >= 0) {
                const snapPoly = h.pPoly[bestPid];
                const vec2 = (snapPoly >= 0 && snapPoly < tile.polys.length) ? runFromPoly(snapPoly) : null;
                if (vec2) vec = vec2;
            }
        }

        const costs = new Map(), rawDist = new Map(), compSet = new Set();
        for (let i = 0; i < vec.length; i += 2) {
            const pid = vec[i] | 0;
            const wCost = vec[i + 1];
            costs.set(pid, wCost);
            const eu = Math.hypot(h.px[pid] - x, h.py[pid] - y);
            rawDist.set(pid, Math.max(eu, wCost * 0.82));
            compSet.add(h.pComp[pid]);
        }
        return { costs, rawDist, compSet };
    }

    _connectMacro(h, tx, ty, x, y, z) {
        const tk = `${tx}_${ty}`;
        const portals = h.tilePortals.get(tk);
        if (portals && portals.length > 0 && h.exactTiles.has(tk)) {
            const ex = this._connectExact(h, tk, portals, x, y, z);
            if (ex) return ex;
        }
        const costs = new Map(), rawDist = new Map(), compSet = new Set();
        if (!portals || portals.length === 0) {
            const maxD2 = 180 * 180;
            for (let dx = -1; dx <= 1; dx++) {
                for (let dy = -1; dy <= 1; dy++) {
                    if (dx === 0 && dy === 0) continue;
                    const np = h.tilePortals.get(`${tx + dx}_${ty + dy}`);
                    if (!np) continue;
                    for (const pid of np) {
                        const d2 = (h.px[pid] - x) ** 2 + (h.py[pid] - y) ** 2;
                        if (d2 <= maxD2) {
                            const d = Math.sqrt(d2);
                            rawDist.set(pid, d);
                            costs.set(pid, d);
                            compSet.add(h.pComp[pid]);
                        }
                    }
                }
            }
            return costs.size > 0 ? { costs, rawDist, compSet } : null;
        }
        const isLift = h.tileHasLift.has(tk);
        if (isLift && typeof z === "number") {
            for (const pid of portals) {
                if (Math.abs(h.pz[pid] - z) <= 35) {
                    const d = Math.hypot(h.px[pid] - x, h.py[pid] - y);
                    rawDist.set(pid, d); costs.set(pid, d); compSet.add(h.pComp[pid]);
                }
            }
            if (costs.size === 0) {
                let bestPid = -1, bestD3 = Infinity, bestD2 = 0;
                for (const pid of portals) {
                    const ex = h.px[pid] - x, ey = h.py[pid] - y, ez = h.pz[pid] - z;
                    const d3 = ex * ex + ey * ey + ez * ez;
                    if (d3 < bestD3) { bestD3 = d3; bestD2 = ex * ex + ey * ey; bestPid = pid; }
                }
                if (bestPid >= 0) {
                    const d = Math.sqrt(bestD2);
                    rawDist.set(bestPid, d); costs.set(bestPid, d); compSet.add(h.pComp[bestPid]);
                }
            }
        } else {
            for (const pid of portals) {
                if (h.pComp[pid] === h.mainComp) {
                    const d = Math.hypot(h.px[pid] - x, h.py[pid] - y);
                    rawDist.set(pid, d); costs.set(pid, d); compSet.add(h.pComp[pid]);
                }
            }
            if (costs.size === 0) {
                for (const pid of portals) {
                    const d = Math.hypot(h.px[pid] - x, h.py[pid] - y);
                    rawDist.set(pid, d); costs.set(pid, d); compSet.add(h.pComp[pid]);
                }
            }
        }
        return costs.size > 0 ? { costs, rawDist, compSet } : null;
    }

    _runALT(h, sCosts, gCosts, gx, gy, maxExp = 4000) {
        const nP = h.nP;
        const activeBases = [], gPlus = [], gMinus = [];
        if (h.nLM > 0) {
            const cands = [];
            for (let l = 0; l < h.nLM; l++) {
                const base = l * nP;
                let pMin = Infinity, mMin = Infinity, gotG = false;
                for (const [gid, gc] of gCosts) {
                    const dg = h.lm[base + gid];
                    if (dg >= 0) {
                        gotG = true;
                        const v1 = gc - dg, v2 = gc + dg;
                        if (v1 < pMin) pMin = v1;
                        if (v2 < mMin) mMin = v2;
                    }
                }
                if (gotG) {
                    let score = 0;
                    for (const sid of sCosts.keys()) {
                        const ds = h.lm[base + sid];
                        if (ds >= 0) {
                            const b = Math.max(ds + pMin, mMin - ds);
                            if (b > score) score = b;
                        }
                    }
                    cands.push({ base, pMin, mMin, score });
                }
            }
            if (cands.length > MAX_ACTIVE_LMS) {
                cands.sort((a, b) => b.score - a.score);
                cands.length = MAX_ACTIVE_LMS;
            }
            for (const c of cands) {
                activeBases.push(c.base);
                gPlus.push(c.pMin);
                gMinus.push(c.mMin);
            }
        }

        const stamp = ++h.stamp;
        const { seen, closed, gScore, parent, hVal, hSt, hk, hv, px, py, eStart, eEnd, eTo, eW0, lm } = h;
        const nAct = activeBases.length;

        const hGoal = (u) => {
            if (hSt[u] === stamp) return hVal[u];
            let best = Math.hypot(px[u] - gx, py[u] - gy) * 0.8;
            for (let k = 0; k < nAct; k++) {
                const du = lm[activeBases[k] + u];
                if (du >= 0) {
                    const v1 = du + gPlus[k];
                    if (v1 > best) best = v1;
                    const v2 = gMinus[k] - du;
                    if (v2 > best) best = v2;
                }
            }
            hSt[u] = stamp;
            hVal[u] = best;
            return best;
        };

        let hn = 0, bestEnd = -1, bestCost = Infinity;
        for (const [sid, sc] of sCosts) {
            seen[sid] = stamp;
            gScore[sid] = sc;
            parent[sid] = -1;
            const gc = gCosts.get(sid);
            if (gc !== undefined && sc + gc < bestCost) {
                bestCost = sc + gc;
                bestEnd = sid;
            }
            const fk = sc + hGoal(sid);
            if (fk < bestCost) {
                let n = hn++;
                while (n > 0) {
                    const p = (n - 1) >> 1;
                    if (hk[p] <= fk) break;
                    hk[n] = hk[p]; hv[n] = hv[p]; n = p;
                }
                hk[n] = fk; hv[n] = sid;
            }
        }

        let exp = 0;
        while (hn > 0) {
            const topF = hk[0];
            if (topF >= bestCost) break;
            const u = hv[0];
            hn--;
            if (hn > 0) {
                const lk = hk[hn], lv = hv[hn];
                hk[0] = lk; hv[0] = lv;
                let i = 0;
                while (true) {
                    const l = i * 2 + 1, r = l + 1;
                    if (l >= hn) break;
                    const s = (r < hn && hk[r] < hk[l]) ? r : l;
                    if (lk <= hk[s]) break;
                    hk[i] = hk[s]; hv[i] = hv[s]; i = s;
                }
                hk[i] = lk; hv[i] = lv;
            }
            if (closed[u] === stamp) continue;
            closed[u] = stamp;
            exp++;
            if (exp > maxExp) return { chain: null, capped: true, exp };
            const gu = gScore[u];
            const gc = gCosts.get(u);
            if (gc !== undefined && gu + gc < bestCost) {
                bestCost = gu + gc;
                bestEnd = u;
            }
            const es = eStart[u], ee = eEnd[u];
            for (let ei = es; ei < ee; ei++) {
                const v = eTo[ei];
                if (closed[v] === stamp) continue;
                const nd = gu + eW0[ei];
                if (seen[v] !== stamp || nd < gScore[v]) {
                    seen[v] = stamp;
                    gScore[v] = nd;
                    parent[v] = u;
                    const fk = nd + hGoal(v);
                    if (fk < bestCost) {
                        let n = hn++;
                        while (n > 0) {
                            const p = (n - 1) >> 1;
                            if (hk[p] <= fk) break;
                            hk[n] = hk[p]; hv[n] = hv[p]; n = p;
                        }
                        hk[n] = fk; hv[n] = v;
                    }
                }
            }
        }
        if (bestEnd < 0) return { chain: null, capped: false, exp };
        const rev = [];
        for (let cur = bestEnd; cur >= 0; cur = parent[cur]) rev.push(cur);
        rev.reverse();
        return { chain: rev, capped: false, exp };
    }

    _measureTravelYards(h, chain, sRaw, gRaw) {
        let total = (sRaw.get(chain[0]) || 0) + (gRaw.get(chain[chain.length - 1]) || 0);
        for (let i = 0; i < chain.length - 1; i++) {
            const u = chain[i], v = chain[i + 1];
            const dx = h.px[v] - h.px[u], dy = h.py[v] - h.py[u], dz = h.pz[v] - h.pz[u];
            const eu = Math.sqrt(dx * dx + dy * dy + dz * dz);
            let hopW = Infinity;
            for (let ei = h.eStart[u]; ei < h.eEnd[u]; ei++) {
                if (h.eTo[ei] === v && h.eW2[ei] < hopW) hopW = h.eW2[ei];
            }
            if (!Number.isFinite(hopW)) {
                total += eu;
            } else if (h.pArea[u] === AREA_LIFT && h.pArea[v] === AREA_LIFT && Math.abs(h.pz[u] - h.pz[v]) > 15) {
                total += hopW;
            } else if (eu > 1 && hopW > eu * 4.0) {
                total += Math.max(eu, hopW * 0.125) * 2.4;
            } else {
                total += Math.max(eu, hopW * 0.80);
            }
        }
        return total;
    }

    estimateDistance(mapId, a, b) {
        const h = this.hiers.get(mapId);
        if (!h) return null;
        const sx = a.wx ?? a.x, sy = a.wy ?? a.y, sz = a.wz ?? a.z;
        const gx = b.wx ?? b.x, gy = b.wy ?? b.y, gz = b.wz ?? b.z;
        if (!Number.isFinite(sx) || !Number.isFinite(sy) || !Number.isFinite(gx) || !Number.isFinite(gy)) return null;

        const [ftx, fty] = worldToTile(sx, sy);
        const [ttx, tty] = worldToTile(gx, gy);
        const sTk = `${ftx}_${fty}`, gTk = `${ttx}_${tty}`;
        const sLift = h.tileHasLift.has(sTk), gLift = h.tileHasLift.has(gTk);

        if (sTk === gTk && !(sLift && typeof sz === "number" && typeof gz === "number" && Math.abs(sz - gz) > 20)) {
            return Math.hypot(gx - sx, gy - sy);
        }

        let bxA = Math.round(sx / 48), byA = Math.round(sy / 48);
        let bxB = Math.round(gx / 48), byB = Math.round(gy / 48);
        let zA = (sLift && typeof sz === "number") ? Math.round(sz / 25) : 0;
        let zB = (gLift && typeof gz === "number") ? Math.round(gz / 25) : 0;
        if (bxB < bxA || (bxB === bxA && (byB < byA || (byB === byA && zB < zA)))) {
            [bxA, bxB] = [bxB, bxA]; [byA, byB] = [byB, byA]; [zA, zB] = [zB, zA];
        }
        const key = `${mapId}:${bxA},${byA},${zA}:${bxB},${byB},${zB}`;
        const hit = this.macroCache.get(key);
        if (hit !== undefined) return hit;

        const sc = this._connectMacro(h, ftx, fty, sx, sy, sz);
        const gc = this._connectMacro(h, ttx, tty, gx, gy, gz);
        if (!sc || !gc) return null;

        if (sTk !== gTk) {
            let shared = false;
            for (const c of sc.compSet) if (gc.compSet.has(c)) { shared = true; break; }
            if (!shared) {
                if (this.macroCache.size > MAX_MACRO_CACHE) this.macroCache.clear();
                this.macroCache.set(key, false);
                return false;
            }
        }

        const res = this._runALT(h, sc.costs, gc.costs, gx, gy, 4000);
        let ans = null;
        if (res.chain) {
            ans = this._measureTravelYards(h, res.chain, sc.rawDist, gc.rawDist);
        } else if (!res.capped) {
            ans = false;
        }
        if (ans !== null) {
            if (this.macroCache.size > MAX_MACRO_CACHE) this.macroCache.clear();
            this.macroCache.set(key, ans);
        }
        return ans;
    }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
    const t0 = Date.now();
    const o = new CnhMacroOracle([0, 1, 2991]);
    console.log(`Loaded CnhMacroOracle (Maps 0, 1, 2991) in ${Date.now() - t0} ms`);
    const checks = [
        [0, "SW -> Goldshire", { x: -8835, y: 490, z: 109 }, { x: -9465, y: 62, z: 56 }],
        [0, "SW -> Ironforge", { x: -8835, y: 490, z: 109 }, { x: -4820, y: -1152, z: 502 }],
        [0, "Tarren Mill -> UC", { x: -31, y: -932, z: 55 }, { x: 1568, y: 262, z: -43 }],
        [0, "UC Lift", { x: 1866.2, y: 272.4, z: 61.9 }, { x: 1649.3, y: 243.8, z: -61.8 }],
        [1, "Org -> Everlook", { x: 1676, y: -4313, z: 61 }, { x: 6724, y: -4689, z: 721 }],
        [1, "Camp Mojache -> FM", { x: -4418, y: 224, z: 24 }, { x: -4370, y: 3340, z: 12 }],
        [1, "Teldrassil -> DS", { x: 9946, y: 2612, z: 1316 }, { x: 6343, y: 561, z: 15 }],
    ];
    for (const [m, name, a, b] of checks) {
        const ts = performance.now();
        const v = o.estimateDistance(m, a, b);
        console.log(`  ${name.padEnd(20)} : ${typeof v === "number" ? v.toFixed(1) + "y" : v} (${(performance.now() - ts).toFixed(2)} ms)`);
    }
}
