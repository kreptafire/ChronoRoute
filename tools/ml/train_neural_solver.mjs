#!/usr/bin/env node
// Whole-World Forever v4 High-Fidelity Multi-Modal Simulator (8 Race/Class Archetypes, Levels 1-60),
// Hierarchical Macro Cluster (22->32->16->1 + DAgger + 24-Worker Long-Horizon ES/RL) & Micro Held-Karp DP/DAgger (28->32->16->1),
// Class Trainers, Class Quests, All 12 Professions, Gold/L40 Mount Economy, Rep Gates & Consolidated Dungeons.
//
// Usage: node tools/ml/train_neural_solver.mjs [--rounds=5] [--epochs=48] [--es-gens=24] [--workers=24] [--hours=0] [--env-in=path] [--progress-out=path] [--metrics-out=path]

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { Worker, isMainThread, parentPort, workerData } from "node:worker_threads";
import { CnhMacroOracle } from "../chrononav/cnh_macro_oracle.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CHRONO_ROOT = path.resolve(__dirname, "..", "..");
const LUA_BIN = path.resolve(CHRONO_ROOT, "..", "..", "..", "..", "_addon_manager", "tools", "lua", "lua.exe");
const EXPORTER_LUA = path.join(__dirname, "export_sim_env.lua");
const WEIGHTS_OUT = path.join(CHRONO_ROOT, "Data", "ModelWeights.lua");
const DEFAULT_METRICS_OUT = path.join(os.tmpdir(), "chronoroute_world_v4_metrics.json");

const N_MICRO_FEATURES = 28;
const MICRO_H1 = 32;
const MICRO_H2 = 16;

const N_MACRO_FEATURES = 26;
const MACRO_H1 = 32;
const MACRO_H2 = 16;

const MICRO_FEATURE_NAMES = [
    "travel_sec_norm",
    "walk_sec_norm",
    "excess_travel_norm",
    "is_pickup",
    "is_objective",
    "is_turnin",
    "is_hearth",
    "is_transport",
    "rem_work_norm",
    "quest_progress",
    "underfoot_65y",
    "hub_prox_195y",
    "in_init_hub_sweep",
    "rem_init_hub_pickups",
    "same_hub_neighbors_85y",
    "pickup_overlap_save_norm",
    "double_farm_risk_norm",
    "hub_holdback_penalty_norm",
    "newly_unlocked_norm",
    "unlock_synergy_norm",
    "active_near_focus",
    "active_mid_focus",
    "slot_pressure",
    "xp_efficiency_ratio",
    "decay_urgency",
    "intra_zone_hearth_blocked",
    "class_quest_urgency",
    "has_local_active_work",
];

const MACRO_FEATURE_NAMES = [
    "travel_sec_norm",
    "work_sec_norm",
    "raw_xps_ratio",
    "downstream_xp_ratio",
    "quest_count_norm",
    "turnin_count_norm",
    "has_active_work",
    "local_loop_density",
    "same_zone",
    "uses_transport_or_flight",
    "uses_hearth",
    "discovers_new_fp",
    "corridor_continuation_ratio",
    "level_delta_norm",
    "decay_urgency",
    "slot_pressure",
    "class_or_trainer_urgency",
    "profession_or_mount_econ",
    "rep_or_dungeon_synergy",
    "mode_is_gold_or_prof",
    "mode_is_dungeon",
    "mode_is_completionist_or_rep",
    "is_cross_continent",
    "in_active_chapter",
    "cur_zone_elig_norm",
    "active_in_cur_zone_norm",
];

// Classic / Forever Level 1..60 XP table
const XP_TO_NEXT = [
    0, 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600,
    8800, 10100, 11400, 12900, 14400, 16000, 17700, 19400, 21300, 23200,
    25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400,
    50800, 54500, 58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700,
    95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100, 141200, 147500,
    153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800,
];

const ARCHETYPES = [
    {
        id: "human_warrior",
        label: "Human Warrior (Elwynn)",
        faction: "Alliance",
        raceBit: 1n,
        classFile: "WARRIOR",
        startZone: 1429,
        startLoc: { m: 1429, i: 0, wx: -8902.7, wy: -162.5, mx: 48.92, my: 41.61 },
        startFPs: [],
        professions: [186, 202, 129], // Mining, Engineering, First Aid
    },
    {
        id: "nightelf_druid",
        label: "Night Elf Druid (Teldrassil)",
        faction: "Alliance",
        raceBit: 8n,
        classFile: "DRUID",
        startZone: 1438,
        startLoc: { m: 1438, i: 1, wx: 10625.8, wy: 829.5, mx: 58.69, my: 44.27 },
        startFPs: [],
        professions: [182, 171, 129], // Herbalism, Alchemy, First Aid
    },
    {
        id: "dwarf_paladin",
        label: "Dwarf Paladin (Ironforge / Tram)",
        faction: "Alliance",
        raceBit: 4n,
        classFile: "PALADIN",
        startZone: 1455,
        startLoc: { m: 1455, i: 0, wx: -4821.1, wy: -1152.4, mx: 55.9, my: 47.9 },
        startFPs: ["6"],
        professions: [186, 164, 129], // Mining, Blacksmithing, First Aid
    },
    {
        id: "human_mage",
        label: "Human Mage (Portals + Elwynn)",
        faction: "Alliance",
        raceBit: 1n,
        classFile: "MAGE",
        startZone: 1429,
        startLoc: { m: 1429, i: 0, wx: -8902.7, wy: -162.5, mx: 48.92, my: 41.61 },
        startFPs: [],
        professions: [197, 333, 129], // Tailoring, Enchanting, First Aid
    },
    {
        id: "skyborne_hunter",
        label: "Skyborne Hunter (Zephras Isle)",
        faction: "Alliance",
        raceBit: 4294967296n,
        classFile: "HUNTER",
        startZone: 2521,
        startLoc: { m: 2521, i: 2521, wx: 799.5, wy: 215.4, mx: 42.82, my: 23.35 },
        startFPs: [],
        exitPortalTo: { m: 1453, i: 0, wx: -8832.5, wy: 484.2, mx: 71.6, my: 72.3, zoneName: "Stormwind City", sec: 95 },
        professions: [393, 165, 129, 185], // Skinning, LW, First Aid, Cooking
    },
    {
        id: "orc_shaman",
        label: "Orc Shaman (Durotar)",
        faction: "Horde",
        raceBit: 2n,
        classFile: "SHAMAN",
        startZone: 1411,
        startLoc: { m: 1411, i: 1, wx: -600.3, wy: -4186.4, mx: 42.06, my: 68.33 },
        startFPs: [],
        professions: [182, 171, 129], // Herbalism, Alchemy, First Aid
    },
    {
        id: "tauren_druid",
        label: "Tauren Druid (Mulgore)",
        faction: "Horde",
        raceBit: 32n,
        classFile: "DRUID",
        startZone: 1412,
        startLoc: { m: 1412, i: 1, wx: -2912.4, wy: -257.6, mx: 44.47, my: 77.50 },
        startFPs: [],
        professions: [393, 165, 129, 185], // Skinning, LW, First Aid, Cooking
    },
    {
        id: "undead_mage",
        label: "Undead Mage (Tirisfal / Portals)",
        faction: "Horde",
        raceBit: 16n,
        classFile: "MAGE",
        startZone: 1420,
        startLoc: { m: 1420, i: 0, wx: 1679.0, wy: 1667.8, mx: 30.22, my: 71.65 },
        startFPs: [],
        professions: [197, 333, 129], // Tailoring, Enchanting, First Aid
    },
];

const COASTAL_WET_ZONES = new Set([1436, 1437, 1440, 1434, 1444, 1445, 1446, 1447, 1419, 1435]);

function parseCliFlags(argv) {
    const cpuCount = os.cpus().length || 8;
    const out = {
        rounds: 5,
        epochs: 48,
        esGens: 40,
        l2Anchor: 0.008,
        workers: Math.min(24, Math.max(2, cpuCount - 4)),
        hours: 0,
        seed: 42,
        unifiedCnh: true,
        envIn: null,
        weightsOut: WEIGHTS_OUT,
        metricsOut: DEFAULT_METRICS_OUT,
        progressOut: path.join(os.tmpdir(), "chronoroute_training_progress.json"),
    };
    for (const a of argv) {
        if (a.startsWith("--rounds=")) out.rounds = Math.max(1, Number(a.slice(9)) || 5);
        else if (a.startsWith("--epochs=")) out.epochs = Math.max(10, Number(a.slice(9)) || 48);
        else if (a.startsWith("--es-gens=")) out.esGens = Math.max(2, Number(a.slice(10)) || 40);
        else if (a.startsWith("--l2-anchor=")) out.l2Anchor = Math.max(0, Number(a.slice(12)) || 0.008);
        else if (a.startsWith("--workers=")) out.workers = Math.max(1, Math.min(32, Number(a.slice(10)) || 24));
        else if (a.startsWith("--hours=")) out.hours = Math.max(0, Number(a.slice(8)) || 0);
        else if (a.startsWith("--seed=")) out.seed = Number(a.slice(7)) || 42;
        else if (a === "--unified-cnh") out.unifiedCnh = true;
        else if (a === "--legacy-geodesic") out.unifiedCnh = false;
        else if (a.startsWith("--env-in=")) out.envIn = a.slice(9);
        else if (a.startsWith("--weights-out=")) out.weightsOut = a.slice(14);
        else if (a.startsWith("--metrics-out=")) out.metricsOut = a.slice(14);
        else if (a.startsWith("--progress-out=")) out.progressOut = a.slice(15);
    }
    return out;
}

function makeRng(seed) {
    let s = (seed >>> 0) || 1;
    return () => {
        s ^= s << 13;
        s ^= s >>> 17;
        s ^= s << 5;
        return (s >>> 0) / 4294967296;
    };
}

function clamp(v, lo, hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

function groundSpeedForState(level, classFile, hasMount40 = (level >= 40)) {
    if (level >= 60 && hasMount40) return 14.0;
    if (hasMount40) return 11.2;
    if (level >= 20 && (classFile === "DRUID" || classFile === "SHAMAN" || classFile === "HUNTER")) {
        return 9.8; // Travel/Cat Form, Ghost Wolf, Aspect of the Cheetah
    }
    if (level >= 20) return 7.6;
    return 7.2;
}

const CLASS_BITS = {
    WARRIOR: 1,
    PALADIN: 2,
    HUNTER: 4,
    ROGUE: 8,
    PRIEST: 16,
    SHAMAN: 64,
    MAGE: 128,
    WARLOCK: 256,
    DRUID: 1024,
};

function classMaskMatches(cm, classFile) {
    if (!cm || cm === 0) return true;
    const bit = CLASS_BITS[classFile] || 0;
    return bit === 0 ? true : (cm & bit) !== 0;
}

function raceMaskMatches(rmBig, raceBit) {
    if (!rmBig || rmBig === 0n) return true;
    return (rmBig & raceBit) !== 0n;
}

function computeQuestCombatAndXP(q, level) {
    const greyDelta = level <= 5 ? 5 : (level <= 39 ? Math.floor(level / 10) + 5 : Math.min(10, Math.floor(level / 5) + 1));
    const delta = (q.ql || level) - level;
    let xpDecay = 1.0;
    if (delta <= -greyDelta) xpDecay = 0.0;
    else if (delta < -5) xpDecay = Math.max(0.15, 1.0 - 0.20 * (-5 - delta));

    let bell = 1.0;
    if (xpDecay === 0) bell = 0.25;
    else if (delta >= -2 && delta <= 1) bell = 1.08;
    else if (delta === -4) bell = 0.94;
    else if (delta === -5) bell = 0.88;
    else if (delta <= -6) bell = 0.80;
    else if (delta === 2) bell = 0.98;
    else if (delta === 3) bell = 0.78;
    else if (delta >= 4) bell = 0.50;

    let ttkMult = 1.0;
    if (delta <= -3) ttkMult = 0.80;
    else if (delta <= 0) ttkMult = 0.94;
    else if (delta === 1) ttkMult = 1.06;
    else if (delta === 2) ttkMult = 1.24;
    else if (delta === 3) ttkMult = 1.55;
    else if (delta >= 4) ttkMult = 2.05;

    const baseXP = q.xp > 0 ? q.xp : Math.max(110, (q.ql || level) * 120);
    const questXP = Math.round(baseXP * xpDecay);
    const objKillXP = q.ob.length > 0 && xpDecay > 0 ? Math.round(q.ob.length * (45 + level * 5) * 6.5 * xpDecay) : 0;
    return {
        questXP,
        effCostXP: Math.round(questXP * bell),
        objKillXP,
        xpDecay,
        ttkMult,
        isGrey: xpDecay === 0,
    };
}

// ---------- Load Whole-World Forever Export ----------
function loadWorldEnv(envInPath = null) {
    let jsonPath = envInPath;
    let shouldDelete = false;
    if (!jsonPath || !fs.existsSync(jsonPath)) {
        if (!fs.existsSync(LUA_BIN)) {
            throw new Error(`Missing Lua binary at ${LUA_BIN}`);
        }
        jsonPath = path.join(os.tmpdir(), `chronoroute_world_v4_sim_${process.pid}.json`);
        shouldDelete = true;
        execFileSync(LUA_BIN, [EXPORTER_LUA, `--out=${jsonPath}`], {
            cwd: CHRONO_ROOT,
            stdio: ["ignore", "ignore", "pipe"],
            maxBuffer: 40 * 1024 * 1024,
        });
    }
    try {
        const env = JSON.parse(fs.readFileSync(jsonPath, "utf8"));
        env.zoneByID = new Map();
        for (const z of env.zones) env.zoneByID.set(z.uiMapID, z);
        env.zoneMobLevels = env.zoneMobLevels || {};
        env.classTrainers = env.classTrainers || {};
        env.professions = env.professions || { list: [], trainers: [], recipes: [] };
        env.dungeons = env.dungeons || [];

        env.questByID = new Map();
        env.questsByZone = new Map();
        env.nodesByID = new Map();
        for (const q of env.quests) {
            try {
                q.rmBig = q.rm && q.rm !== "0" ? BigInt(q.rm) : 0n;
            } catch {
                q.rmBig = 0n;
            }
            q.ex = q.ex || [];
            q.ba = q.ba || [];
            q.rep = q.rep || [];
            env.questByID.set(q.qID, q);
            if (!env.questsByZone.has(q.z)) env.questsByZone.set(q.z, []);
            env.questsByZone.get(q.z).push(q);
            for (const ob of q.ob) {
                env.nodesByID.set(ob.id, { q, ob });
            }
        }

        env.synergyByObjID = new Map();
        env.synergyByPickupQID = new Map();
        for (const s of env.synergies) {
            if (!env.synergyByObjID.has(s.oNodeID)) env.synergyByObjID.set(s.oNodeID, []);
            env.synergyByObjID.get(s.oNodeID).push(s);
            if (!env.synergyByPickupQID.has(s.pQID)) env.synergyByPickupQID.set(s.pQID, []);
            env.synergyByPickupQID.get(s.pQID).push(s);
        }
        return env;
    } finally {
        if (shouldDelete && fs.existsSync(jsonPath)) fs.rmSync(jsonPath, { force: true });
    }
}

// ---------- V8 Multi-Modal World Travel Engine (Fixed wx/wy, Known-FP Subgraph Dijkstra, Boats+Wait, Teleports) ----------
class WorldTravelOracle {
    constructor(env, opts = null) {
        this.env = env;
        this.cnhOracle = (opts && opts.unifiedCnh) ? (opts.cnhInstance || new CnhMacroOracle([0, 1, 2991])) : null;
        this.geoIndex = new Map();
        this.geoMemo = new Map();
        this.fpByID = new Map();
        this.fpList = [];
        this.knownFlightMemo = new Map();

        for (const [instStr, pg] of Object.entries(env.travel.geodesic || {})) {
            const inst = Number(instStr);
            const cellSize = 250;
            const cells = new Map();
            for (let i = 0; i < pg.n; i++) {
                const key = Math.floor(pg.nx[i] / cellSize) * 10000 + Math.floor(pg.ny[i] / cellSize);
                if (!cells.has(key)) cells.set(key, []);
                cells.get(key).push(i + 1);
            }
            this.geoIndex.set(inst, { pg, cellSize, cells });
        }

        for (const fn of env.travel.flightNodes || []) {
            fn.wx = fn.wx ?? fn.x;
            fn.wy = fn.wy ?? fn.y;
            this.fpByID.set(String(fn.id), fn);
            this.fpList.push(fn);
        }

        this.flightAdj = new Map();
        for (const [src, targets] of Object.entries(env.travel.flightEdges || {})) {
            if (!this.flightAdj.has(src)) this.flightAdj.set(src, []);
            for (const [dst, sec] of Object.entries(targets)) {
                this.flightAdj.get(src).push({ dst, sec });
            }
        }
        for (const fn of this.fpList) {
            if (fn.directTargets) {
                const src = String(fn.id);
                if (!this.flightAdj.has(src)) this.flightAdj.set(src, []);
                for (const [dst, sec] of Object.entries(fn.directTargets)) {
                    this.flightAdj.get(src).push({ dst: String(dst), sec });
                }
            }
        }

        this.flightDistAlliance = this._precomputeAllFlights("Alliance", null);
        this.flightDistHorde = this._precomputeAllFlights("Horde", null);
        this.transports = env.travel.transports || [];
        this.teleports = env.travel.teleports || [];
    }

    _precomputeAllFlights(faction, knownSet) {
        const out = new Map();
        const nodes = this.fpList.filter((fn) =>
            !fn.druidOnly && (fn.faction === "Neutral" || fn.faction === faction)
            && (!knownSet || knownSet.has(String(fn.id))));
        for (const srcNode of nodes) {
            const sID = String(srcNode.id);
            const dist = new Map([[sID, 0]]);
            const pq = [{ id: sID, d: 0 }];
            while (pq.length > 0) {
                let bestI = 0;
                for (let i = 1; i < pq.length; i++) if (pq[i].d < pq[bestI].d) bestI = i;
                const cur = pq.splice(bestI, 1)[0];
                if (cur.d > dist.get(cur.id)) continue;
                for (const e of (this.flightAdj.get(cur.id) || [])) {
                    const dstN = this.fpByID.get(e.dst);
                    if (!dstN || dstN.druidOnly || (dstN.faction !== "Neutral" && dstN.faction !== faction)) continue;
                    if (knownSet && !knownSet.has(e.dst)) continue;
                    const nd = cur.d + e.sec;
                    if (nd < (dist.get(e.dst) ?? Infinity)) {
                        dist.set(e.dst, nd);
                        pq.push({ id: e.dst, d: nd });
                    }
                }
            }
            out.set(sID, dist);
        }
        return out;
    }

    _getFlightDistTable(faction, knownFPs, allowAllKnown) {
        if (allowAllKnown || !knownFPs) {
            return faction === "Horde" ? this.flightDistHorde : this.flightDistAlliance;
        }
        if (knownFPs.size < 2) return null;
        const key = `${faction}|${[...knownFPs].sort().join(",")}`;
        if (this.knownFlightMemo.has(key)) return this.knownFlightMemo.get(key);
        if (this.knownFlightMemo.size > 400) this.knownFlightMemo.clear();
        const tbl = this._precomputeAllFlights(faction, knownFPs);
        this.knownFlightMemo.set(key, tbl);
        return tbl;
    }

    planarYards(a, b) {
        if (!a || !b) return Infinity;
        if ((a.i ?? a.instanceID) !== (b.i ?? b.instanceID)) return Infinity;
        const dx = (a.wx ?? a.x) - (b.wx ?? b.x);
        const dy = (a.wy ?? a.y) - (b.wy ?? b.y);
        return Math.hypot(dx, dy);
    }

    _nearestVertices(inst, x, y, radius = 340, limit = 3) {
        const idx = this.geoIndex.get(inst);
        if (!idx) return [];
        const cs = idx.cellSize;
        const span = Math.ceil(radius / cs);
        const cx0 = Math.floor(x / cs);
        const cy0 = Math.floor(y / cs);
        const r2 = radius * radius;
        const cands = [];
        for (let dx = -span; dx <= span; dx++) {
            for (let dy = -span; dy <= span; dy++) {
                const b = idx.cells.get((cx0 + dx) * 10000 + (cy0 + dy));
                if (!b) continue;
                for (const vi of b) {
                    const ox = idx.pg.nx[vi - 1] - x;
                    const oy = idx.pg.ny[vi - 1] - y;
                    const d2 = ox * ox + oy * oy;
                    if (d2 <= r2) cands.push({ vi, d: Math.sqrt(d2) });
                }
            }
        }
        cands.sort((a, b) => a.d - b.d);
        return cands.slice(0, limit);
    }

    geodesicYards(a, b, opts = null) {
        const straight = this.planarYards(a, b);
        if (!Number.isFinite(straight)) return Infinity;
        if (straight < 85 || straight > 9500) return straight;
        const inst = a.i ?? a.instanceID;
        const gInst = (inst === 2521) ? 2991 : inst;
        if (this.cnhOracle && (gInst === 0 || gInst === 1 || gInst === 2991)) {
            const cnhY = this.cnhOracle.estimateDistance(gInst, a, b);
            if (cnhY === false) return Infinity;
            if (typeof cnhY === "number" && cnhY > 0) return cnhY;
        }
        const idx = this.geoIndex.get(gInst);
        if (!idx) return straight * 1.15;

        const starts = this._nearestVertices(gInst, a.wx ?? a.x, a.wy ?? a.y, 350, 1);
        const goals = this._nearestVertices(gInst, b.wx ?? b.x, b.wy ?? b.y, 320, 1);
        if (starts.length === 0 || goals.length === 0) return straight * 1.15;
        const s0 = starts[0], g0 = goals[0];
        if (s0.vi === g0.vi) return Math.max(straight, s0.d + g0.d);

        const timbermawUnlocked = Boolean(opts && opts.timbermawUnlocked);
        const vMin = Math.min(s0.vi, g0.vi), vMax = Math.max(s0.vi, g0.vi);
        const key = `${gInst}:${timbermawUnlocked ? 1 : 0}:${vMin}|${vMax}`;
        let vDist = this.geoMemo.get(key);
        if (vDist === undefined) {
            const pg = idx.pg;
            const gx = pg.nx[vMax - 1], gy = pg.ny[vMax - 1];
            const dist = new Map([[vMin, 0]]);
            const pq = [{ vi: vMin, g: 0, f: Math.hypot(pg.nx[vMin - 1] - gx, pg.ny[vMin - 1] - gy) }];
            let bestAns = Infinity, exp = 0;
            while (pq.length > 0 && exp < 450) {
                let bi = 0;
                for (let i = 1; i < pq.length; i++) if (pq[i].f < pq[bi].f) bi = i;
                const cur = pq.splice(bi, 1)[0];
                if (cur.g >= bestAns) break;
                if (cur.g > (dist.get(cur.vi) ?? Infinity)) continue;
                exp++;
                if (cur.vi === vMax) {
                    if (cur.g < bestAns) bestAns = cur.g;
                    break;
                }
                const edges = pg.adj[cur.vi - 1] || [];
                for (let ei = 0; ei < edges.length; ei += 2) {
                    const rawW = edges[ei + 1];
                    if (rawW < 0 && !timbermawUnlocked) continue;
                    const nv = edges[ei], ng = cur.g + Math.abs(rawW);
                    if (ng < (dist.get(nv) ?? Infinity) && ng < bestAns) {
                        dist.set(nv, ng);
                        pq.push({ vi: nv, g: ng, f: ng + Math.hypot(pg.nx[nv - 1] - gx, pg.ny[nv - 1] - gy) });
                    }
                }
            }
            vDist = bestAns;
            if (this.geoMemo.size > 80000) this.geoMemo.clear();
            this.geoMemo.set(key, vDist);
        }
        return Number.isFinite(vDist) ? Math.max(straight, s0.d + vDist + g0.d) : straight * 1.18;
    }

    _directOrFlight(fromLoc, toLoc, faction, speed, knownFPs, allowAllKnown = false, geoOpts = null) {
        const instA = fromLoc.i ?? fromLoc.instanceID;
        const instB = toLoc.i ?? toLoc.instanceID;
        let bestSec = Infinity;
        let bestMode = "walk";
        let walkSec = 1800;

        if (instA === instB) {
            let gy = this.geodesicYards(fromLoc, toLoc, geoOpts);
            if (geoOpts && geoOpts.waterShortcut) gy *= 0.86;
            walkSec = gy / speed;
            bestSec = walkSec;
            bestMode = "walk";
        }

        const fDistMap = this._getFlightDistTable(faction, knownFPs, allowAllKnown);
        if (fDistMap) {
            const srcFPs = [];
            const dstFPs = [];
            for (const fn of this.fpList) {
                if (fn.druidOnly) continue;
                if (fn.faction !== "Neutral" && fn.faction !== faction) continue;
                const idStr = String(fn.id);
                const isKnown = allowAllKnown || (knownFPs && knownFPs.has(idStr));
                if (!isKnown) continue;
                if (fn.instanceID === instA) {
                    const d = Math.hypot((fromLoc.wx ?? fromLoc.x) - fn.wx, (fromLoc.wy ?? fromLoc.y) - fn.wy);
                    if (d <= 2600) srcFPs.push({ fn, idStr, walk: d / speed });
                }
                if (fn.instanceID === instB) {
                    const d = Math.hypot((toLoc.wx ?? toLoc.x) - fn.wx, (toLoc.wy ?? toLoc.y) - fn.wy);
                    if (d <= 2600) dstFPs.push({ fn, idStr, walk: d / speed });
                }
            }
            srcFPs.sort((a, b) => a.walk - b.walk);
            dstFPs.sort((a, b) => a.walk - b.walk);

            for (const s of srcFPs.slice(0, 2)) {
                const dTable = fDistMap.get(s.idStr);
                if (!dTable) continue;
                for (const d of dstFPs.slice(0, 2)) {
                    if (s.idStr === d.idStr) continue;
                    const fSec = dTable.get(d.idStr);
                    if (fSec !== undefined) {
                        const tot = s.walk + fSec + d.walk + 6;
                        if (tot < bestSec && (instA !== instB || walkSec - tot >= 25)) {
                            bestSec = tot;
                            bestMode = "taxi";
                        }
                    }
                }
            }
        }
        return { sec: bestSec, walkSec, mode: bestMode };
    }

    estimateMultiModalTravel(fromLoc, toLoc, state = {}) {
        const faction = state.faction || "Alliance";
        const raceBit = state.raceBit !== undefined ? state.raceBit : 0n;
        const level = state.level || 50;
        const classFile = state.classFile || "WARRIOR";
        const hasMount40 = state.hasMount40 !== undefined ? state.hasMount40 : (level >= 40);
        const speed = state.speed || groundSpeedForState(level, classFile, hasMount40);
        const knownFPs = state.knownFPs !== undefined ? state.knownFPs : null;
        const allowAllKnown = (knownFPs === null);
        const hearthReady = Boolean(state.hearthReady);
        const hearthLoc = state.hearthLoc || null;
        const timbermawUnlocked = Boolean(state.timbermawUnlocked);
        const toZ = toLoc.m || 0;
        const waterShortcut = COASTAL_WET_ZONES.has(toZ) && ((classFile === "SHAMAN" && level >= 28) || (classFile === "DRUID" && level >= 16));
        const geoOpts = { timbermawUnlocked, waterShortcut };

        const instA = fromLoc.i ?? fromLoc.instanceID;
        const instB = toLoc.i ?? toLoc.instanceID;
        const pDist = this.planarYards(fromLoc, toLoc);

        if (instA === instB && pDist < 2) {
            return { sec: 0, walkSec: 0, mode: "walk", planarYards: 0 };
        }

        let best = this._directOrFlight(fromLoc, toLoc, faction, speed, knownFPs, allowAllKnown, geoOpts);

        // Engineering Item Teleporters (Everlook / Gadgetzan at 200+ skill & Lvl 35+)
        if (instB === 1 && level >= 35 && state.engSkill >= 200) {
            const engTargets = [
                { m: 1446, i: 1, wx: -7177, wy: -3785 }, // Gadgetzan
                { m: 1452, i: 1, wx: 6723, wy: -4649 },  // Everlook
            ];
            for (const et of engTargets) {
                const after = this._directOrFlight(et, toLoc, faction, speed, knownFPs, allowAllKnown, geoOpts).sec;
                const tot = 12 + after;
                if (tot < best.sec && (instA !== instB || best.sec - tot >= 90)) {
                    best = { sec: tot, walkSec: best.walkSec, mode: "teleport" };
                }
            }
        }

        // Boats / Zeppelins / Deeprun Tram (with realistic dock/platform wait)
        if (instA !== instB || best.sec > 180) {
            for (const tr of this.transports) {
                if (tr.faction !== "Neutral" && tr.faction !== faction) continue;
                if ((tr.race === "Skyborne" || (tr.id && tr.id.startsWith("skyship_valanaar"))) && raceBit !== 4294967296n) {
                    continue;
                }
                const waitSec = tr.kind === "tram" ? 25 : (tr.kind === "portal" ? 4 : 55);
                const pairs = tr.bidirectional ? [[tr.from, tr.to], [tr.to, tr.from]] : [[tr.from, tr.to]];
                for (const [fT, tT] of pairs) {
                    if ((fT.i ?? fT.instanceID) !== instA || (tT.i ?? tT.instanceID) !== instB) continue;
                    const leg1 = this._directOrFlight(fromLoc, fT, faction, speed, knownFPs, allowAllKnown, geoOpts);
                    if (!Number.isFinite(leg1.sec)) continue;
                    const leg2 = this._directOrFlight(tT, toLoc, faction, speed, knownFPs, allowAllKnown, geoOpts);
                    if (!Number.isFinite(leg2.sec)) continue;
                    const tot = leg1.sec + tr.seconds + waitSec + leg2.sec;
                    if (tot < best.sec) {
                        best = {
                            sec: tot,
                            walkSec: best.walkSec,
                            mode: tr.kind || "boat",
                            isMultiSegment: true,
                            intermediateLoc: fT,
                            leg1Sec: leg1.sec,
                        };
                    }
                }
            }
        }

        // Class Teleports (Druid Teleport: Moonglade lvl 10+, Mage Capital Portals lvl 20/30/35) with cross-continent chaining
        if ((classFile === "DRUID" && level >= 10) || (classFile === "MAGE" && level >= 20)) {
            for (const tp of this.teleports) {
                if (tp.classFile !== classFile) continue;
                if (tp.faction !== "Neutral" && tp.faction !== faction) continue;
                const reqLvl = tp.classFile === "DRUID" ? 10 : (tp.name.includes("Darnassus") || tp.name.includes("Thunder Bluff") ? 30 : (tp.name.includes("Theramore") || tp.name.includes("Stonard") ? 35 : 20));
                if (level < reqLvl) continue;
                const tInst = tp.to.i ?? tp.to.instanceID;
                let afterSec = Infinity;
                if (tInst === instB) {
                    afterSec = this._directOrFlight(tp.to, toLoc, faction, speed, knownFPs, allowAllKnown, geoOpts).sec;
                    if (classFile === "DRUID") {
                        const hubID = faction === "Alliance" ? "27" : "22";
                        const hubFP = this.fpByID.get(hubID);
                        if (hubFP && hubFP.instanceID === instB) {
                            const druidCost = (faction === "Alliance" ? 140 : 270) + this._directOrFlight(hubFP, toLoc, faction, speed, knownFPs, allowAllKnown, geoOpts).sec;
                            if (druidCost < afterSec) afterSec = druidCost;
                        }
                    }
                } else {
                    const chained = this.estimateMultiModalTravel(tp.to, toLoc, { ...state, classFile: "WARRIOR", hearthReady: false });
                    if (chained && Number.isFinite(chained.sec)) afterSec = chained.sec;
                }
                const castSec = tp.castSeconds || 12;
                const tot = castSec + afterSec;
                if (tot < best.sec && (instA !== instB || best.sec - tot >= 60)) {
                    best = {
                        sec: tot,
                        walkSec: best.walkSec,
                        mode: "teleport",
                        isMultiSegment: true,
                        intermediateLoc: tp.to,
                        leg1Sec: castSec,
                    };
                }
            }
        }

        // Island / disconnected fallback (only allow low ferry cost if Zephras/Skyborne)
        if (!Number.isFinite(best.sec)) {
            const isSkyBridge = (instA === 2521 || instB === 2521) && raceBit === 4294967296n;
            best = { sec: isSkyBridge ? 260 : 1400, walkSec: isSkyBridge ? 260 : 1400, mode: "boat" };
        }

        // Hearthstone shortcut
        if (hearthReady && hearthLoc) {
            const dFromH = this.planarYards(fromLoc, hearthLoc);
            const postH = (hearthLoc.i ?? hearthLoc.instanceID) === instB
                ? this.geodesicYards(hearthLoc, toLoc, geoOpts) / speed
                : this.estimateMultiModalTravel(hearthLoc, toLoc, { ...state, hearthReady: false }).sec;
            const hTot = 10.0 + postH;
            if ((instA !== (hearthLoc.i ?? hearthLoc.instanceID) || dFromH > 500) && (best.sec - hTot >= 90)) {
                return { sec: hTot, walkSec: best.walkSec, mode: "hearth", planarYards: pDist };
            }
        }

        return {
            sec: best.sec,
            walkSec: Number.isFinite(best.walkSec) ? best.walkSec : Math.max(best.sec, 900),
            mode: best.mode,
            planarYards: pDist,
        };
    }

    findDiscoverableFPNear(loc, faction, knownFPs, radius = 450) {
        const inst = loc.i ?? loc.instanceID;
        for (const fn of this.fpList) {
            if (fn.druidOnly || fn.instanceID !== inst) continue;
            if (fn.faction !== "Neutral" && fn.faction !== faction) continue;
            if (knownFPs && knownFPs.has(String(fn.id))) continue;
            if (Math.hypot((loc.wx ?? loc.x) - fn.wx, (loc.wy ?? loc.y) - fn.wy) <= radius) {
                return fn;
            }
        }
        return null;
    }
}

// ---------- Eligibility, Zone Aggro Gate, Rep/Skill Gates & Spatial Clustering ----------
function estimateQuestCopper(q, level) {
    if (q.rc && q.rc > 0) return q.rc;
    return Math.round(((q.ql || level) * 85) + ((q.xp || 0) * 0.35));
}

function isQuestEligibleForState(env, q, faction, raceBit, classFile, level, completedSet, activeSet, curLoc = null, allowStretchLevel = false, repMap = null, skills = null) {
    if (q.f !== "Both" && q.f !== faction) return false;
    if (raceBit && !raceMaskMatches(q.rmBig, raceBit)) return false;
    if (classFile && !classMaskMatches(q.cm, classFile)) return false;
    if (completedSet.has(q.qID)) return false;
    if (q.el) return false;
    if (q.ex.some((eid) => completedSet.has(eid) || activeSet.has(eid))) return false;
    if (q.ba.some((bid) => completedSet.has(bid))) return false;

    const onZephras = (q.z === 2521 || q.p.i === 2521 || q.t.i === 2521);
    if (raceBit && raceBit !== 4294967296n && onZephras) return false;
    if (raceBit === 4294967296n && curLoc && curLoc.i !== 2521 && onZephras && !activeSet.has(q.qID)) return false;

    if (activeSet.has(q.qID)) return true;

    if (q.mrep && q.mrep.f) {
        const curRep = repMap ? (repMap.get(q.mrep.f) || 0) : 0;
        if (curRep < (q.mrep.s || 0)) return false;
    }
    if (q.rsk && q.rsk.sid) {
        const curSk = skills ? (skills.get(q.rsk.sid) || 0) : 0;
        if (curSk < (q.rsk.r || 1)) return false;
    }
    if (q.xp === 0 && q.ob.some((o) => o.l.i !== q.p.i || Math.hypot(o.l.wx - q.p.wx, o.l.wy - q.p.wy) > 2500)) {
        return false;
    }

    const maxQL = level + (allowStretchLevel ? 5 : (level < 10 ? 2 : 3));
    if (q.ml > level || q.ql > maxQL) return false;
    if (q.ql <= level - 7) return false;

    // Zone combat aggro danger gate
    const primaryZ = q.p.m || q.z;
    const zm = env.zoneMobLevels[String(primaryZ)];
    if (zm && zm.min > level + (allowStretchLevel ? 5 : 3) && q.ob.length > 0) return false;

    if (q.pa.length > 0 && !q.pa.every((p) => completedSet.has(p))) return false;
    if (q.po.length > 0 && !q.po.some((p) => completedSet.has(p))) return false;
    return true;
}

function buildMacroClusters(env, oracle, state, opts = {}) {
    const {
        faction, raceBit = 0n, classFile = "WARRIOR", level,
        completedSet, activeSet, activeMap = null, curLoc, hearthLoc, hearthReady,
        knownFPs, freeSlots, allowStretchLevel = false,
        repMap = null, skills = null, skillCaps = null, hasMount40 = (level >= 40),
        lastTrainedLevel = level, copper = 0, engSkill = 0, timbermawUnlocked = false,
        goalMode = "leveling", completedDungeons = null,
    } = state;
    const useInitOverhead = opts.useInitOverhead !== false;
    const travelFn = opts.travelFn || ((a, b, ctx) => oracle.estimateMultiModalTravel(a, b, ctx));
    const speed = groundSpeedForState(level, classFile, hasMount40);
    const travelCtx = {
        faction, raceBit, level, classFile, speed, knownFPs, hearthLoc, hearthReady,
        hasMount40, engSkill, timbermawUnlocked,
    };

    const elig = [];
    for (const q of env.quests) {
        if (isQuestEligibleForState(env, q, faction, raceBit, classFile, level, completedSet, activeSet, curLoc, allowStretchLevel, repMap, skills)) {
            elig.push(q);
        }
    }

    const rawClusters = [];
    const zoneEligCount = new Map();
    let activeInCurZone = 0;
    for (const q of elig) {
        const isAct = activeSet.has(q.qID);
        if (!isAct && freeSlots <= 0) continue;
        const actRec = activeMap ? activeMap.get(q.qID) : null;
        const remObs = actRec ? q.ob.filter((o) => !actRec.doneObj.has(o.id)) : q.ob;
        const isReadyTurnin = isAct && (remObs.length === 0 || (actRec && actRec.readyToTurnIn));
        const primaryLoc = isAct
            ? (isReadyTurnin ? q.t : remObs[0].l)
            : q.p;
        const zone = primaryLoc.m || q.z;
        zoneEligCount.set(zone, (zoneEligCount.get(zone) || 0) + 1);
        if (isAct && zone === curLoc.m) activeInCurZone++;
        let placed = null;
        for (const c of rawClusters) {
            if (!c.isDungeonRun && c.uiMapID === zone && c.quests.length < 7 && oracle.planarYards(c.centroid, primaryLoc) <= 380) {
                placed = c;
                break;
            }
        }
        if (!placed) {
            placed = {
                id: `${zone}_${rawClusters.length}`,
                uiMapID: zone,
                instanceID: primaryLoc.i,
                quests: [],
                centroid: { m: zone, i: primaryLoc.i, wx: primaryLoc.wx, wy: primaryLoc.wy, mx: primaryLoc.mx, my: primaryLoc.my },
                sumX: 0,
                sumY: 0,
                isDungeonRun: false,
            };
            rawClusters.push(placed);
        }
        placed.quests.push(q);
        placed.sumX += primaryLoc.wx;
        placed.sumY += primaryLoc.wy;
        const k = placed.quests.length;
        placed.centroid.wx = placed.sumX / k;
        placed.centroid.wy = placed.sumY / k;
    }

    // Eligible Consolidated Dungeon Runs (4+ quests in speed-leveling, or 1+ in dungeons mode)
    const minDQ = goalMode === "dungeons" ? 1 : 4;
    for (const d of env.dungeons || []) {
        if (!d.ent || d.isRaid) continue;
        if (completedDungeons && completedDungeons.has(d.id)) continue;
        if (level < d.ml - 1 || level > d.xl + 3) continue;
        const eligDQ = (d.qMeta || []).filter((qm) =>
            (qm.f === "Both" || qm.f === faction)
            && !completedSet.has(qm.id)
            && level >= (qm.ml || d.ml) - 1
            && (qm.pa || []).every((p) => completedSet.has(p)));
        if (eligDQ.length >= minDQ) {
            const sumDQXP = eligDQ.reduce((a, qm) => a + (qm.xp > 0 ? qm.xp : d.ml * 150), 0);
            const bossXP = Math.round(d.ml * 920);
            rawClusters.push({
                id: `dng_${d.id}`,
                uiMapID: d.ent.m || d.z,
                instanceID: d.ent.i,
                quests: [],
                centroid: d.ent,
                isDungeonRun: true,
                dungeon: d,
                dungeonQuests: eligDQ,
                dungeonXP: sumDQXP + bossXP,
                dungeonWorkSec: 1850,
            });
        }
    }
    if (rawClusters.length === 0) return [];

    const fShort = faction === "Alliance" ? "A" : "H";
    const cTrainers = (env.classTrainers && env.classTrainers[classFile]) || [];
    const untrainedEvenLevels = Math.max(0, Math.floor((level - lastTrainedLevel) / 2));
    const needMount40Gold = level >= 32 && level <= 44 && !hasMount40 && classFile !== "PALADIN" && classFile !== "WARLOCK";
    let curZoneClusters = 0;
    for (const rc of rawClusters) {
        if (!rc.isDungeonRun && rc.uiMapID === curLoc.m) curZoneClusters++;
    }

    const enriched = [];
    for (const c of rawClusters) {
        let totalXP = 0, downstreamXP = 0, workSec = 0, turninCount = 0;
        let hasActiveWork = false, sumLvl = 0, maxDecay = 0, loopCount = 0;
        let totalCopper = 0, classUrg = 0, profMountScore = 0, repDngScore = 0;

        if (c.isDungeonRun) {
            totalXP = c.dungeonXP;
            downstreamXP = 0;
            workSec = c.dungeonWorkSec;
            sumLvl = c.dungeon.ml;
            totalCopper = Math.round(c.dungeon.ml * 320 * (1 + 0.35 * c.dungeonQuests.length));
            repDngScore = Math.min(1.0, 0.45 + 0.15 * c.dungeonQuests.length);
        } else {
            const clusterQSet = new Set(c.quests.map((q) => q.qID));
            const zm = env.zoneMobLevels[String(c.uiMapID)];
            const aggroMult = (zm && zm.min > level + 1) ? (1.0 + 0.25 * (zm.min - level)) : 1.0;

            for (const q of c.quests) {
                const isAct = activeSet.has(q.qID);
                const actRec = activeMap ? activeMap.get(q.qID) : null;
                const remObs = actRec ? q.ob.filter((o) => !actRec.doneObj.has(o.id)) : q.ob;
                const isReadyTurnin = isAct && (remObs.length === 0 || (actRec && actRec.readyToTurnIn));
                const comb = computeQuestCombatAndXP(q, level);
                totalXP += comb.effCostXP;
                downstreamXP += (q.dx || 0) * comb.xpDecay;
                sumLvl += q.ql || level;
                totalCopper += estimateQuestCopper(q, level);
                const dLvl = (q.ql || level) - level;
                if (dLvl === -6 || dLvl === -5) maxDecay = Math.max(maxDecay, 1.0);
                else if (dLvl === -4) maxDecay = Math.max(maxDecay, 0.5);

                if (q.cq && level >= (q.cq.min || 1) && level <= (q.cq.max || 60)) {
                    const cw = q.cq.t === "critical" ? 1.0 : (q.cq.t === "recommended" ? 0.72 : 0.45);
                    if (cw > classUrg) classUrg = cw;
                }
                if (q.pq && skills && skills.has(q.pq.sid)) {
                    const sk = skills.get(q.pq.sid) || 0;
                    if (sk >= (q.pq.ms || 0)) profMountScore = Math.max(profMountScore, q.pq.t === "major" ? 0.90 : 0.55);
                }
                if (q.rep && q.rep.length > 0) {
                    const isTM = q.rep.some((r) => r.f === 576 && (repMap ? (repMap.get(576) || 0) < 3000 : true));
                    repDngScore = Math.max(repDngScore, isTM ? 0.85 : 0.35);
                }

                let qWork = 0;
                if (!isAct) qWork += q.pw || 3;
                for (const ob of remObs) qWork += (ob.w || 40) * comb.ttkMult * aggroMult;
                qWork += q.tw || 3;
                if (!isAct) {
                    for (const s of (env.synergyByPickupQID.get(q.qID) || [])) {
                        const oRef = env.nodesByID.get(s.oNodeID);
                        if (oRef && clusterQSet.has(oRef.q.qID)) {
                            qWork = Math.max(8, qWork - 0.35 * s.saveSec);
                            loopCount++;
                        }
                    }
                }
                if (isAct) {
                    hasActiveWork = true;
                    turninCount += isReadyTurnin ? 1 : 0.5;
                }
                workSec += qWork + 12;
            }

            if (untrainedEvenLevels >= 1) {
                for (const tr of cTrainers) {
                    if ((tr.faction === "Both" || tr.faction === faction) && tr.loc && oracle.planarYards(c.centroid, tr.loc) <= 550) {
                        classUrg = Math.max(classUrg, Math.min(1.0, untrainedEvenLevels * 0.45));
                        break;
                    }
                }
            }
            if (skills && skillCaps) {
                for (const pt of env.professions.trainers || []) {
                    if (!skills.has(pt.skillID)) continue;
                    if (pt.faction !== "B" && pt.faction !== fShort) continue;
                    const cap = skillCaps.get(pt.skillID) || 75;
                    const sk = skills.get(pt.skillID) || 1;
                    if (pt.maxCap > cap && sk >= cap - 15 && pt.loc && oracle.planarYards(c.centroid, pt.loc) <= 550) {
                        profMountScore = Math.max(profMountScore, 0.85);
                        break;
                    }
                }
            }
        }

        const travel = travelFn(curLoc, c.centroid, travelCtx);
        let switchCostSec = 0;
        if (curZoneClusters >= 2 && c.uiMapID !== curLoc.m && turninCount === 0 && !c.isDungeonRun
            && (travel.mode !== "walk" || travel.sec > 95) && classUrg < 0.7 && profMountScore < 0.85) {
            switchCostSec = 130;
        }
        if (useInitOverhead && !c.isDungeonRun && classUrg < 0.9 && profMountScore < 0.85 && !(freeSlots <= 3 && turninCount > 0)) {
            if (c.instanceID !== curLoc.i && curZoneClusters >= 1) switchCostSec += 180;
            else if (curZoneClusters >= 2 && c.uiMapID !== curLoc.m && (travel.mode === "boat" || travel.mode === "zeppelin" || travel.mode === "portal" || travel.mode === "teleport" || travel.mode === "tram")) switchCostSec += 75;
        }
        const denom = Math.max(8, travel.sec + workSec + switchCostSec);
        const effXPWithChain = totalXP + Math.min(totalXP * 0.35, downstreamXP * 0.10);
        const rawXPS = effXPWithChain / denom;
        const fpDiscover = oracle.findDiscoverableFPNear(c.centroid, faction, knownFPs, 450);

        if (needMount40Gold) {
            const cph = (totalCopper / denom) * 3600;
            profMountScore = Math.max(profMountScore, clamp(cph / 60000, 0, 1.0));
        } else if (goalMode === "gold") {
            const cph = (totalCopper / denom) * 3600;
            profMountScore = Math.max(profMountScore, clamp(cph / 80000, 0, 1.0));
        }

        enriched.push({
            ...c,
            questCount: c.isDungeonRun ? Math.max(1, c.dungeonQuests.length) : c.quests.length,
            turninCount,
            hasActiveWork,
            totalXP,
            downstreamXP,
            effXPWithChain,
            totalCopper,
            workSec,
            travelSec: travel.sec,
            travelMode: travel.mode,
            travelObj: travel,
            switchCostSec,
            denom,
            rawXPS,
            localLoopCount: Math.min(4, loopCount),
            avgQuestLevel: c.isDungeonRun ? c.dungeon.ml : (sumLvl / c.quests.length),
            decayUrgency: maxDecay,
            discoversFP: fpDiscover,
            bestNeighborXPS: 0,
            classOrTrainerUrgency: classUrg,
            profOrMountEcon: profMountScore,
            repOrDungeonSynergy: repDngScore,
            curZoneElig: zoneEligCount.get(curLoc.m) || 0,
            activeInCurZone,
        });
    }

    for (let i = 0; i < enriched.length; i++) {
        // Keep intrinsic single-cluster Macro NN orthogonal to RankClusters' 2-hop Bellman corridor continuation.
        enriched[i].bestNeighborXPS = 0;
    }
    return enriched;
}

function extractMacroFeatures(cluster, state, activeChapterZoneID = null) {
    const { curLoc, level, freeSlots, goalMode = "leveling" } = state;
    const chZone = activeChapterZoneID != null ? activeChapterZoneID : (state.activeChapterZoneID ?? curLoc.m);
    const baselineXPS = Math.max(15, level * 1.4);
    const x = new Float64Array(N_MACRO_FEATURES);
    x[0] = clamp(cluster.travelSec / 180, 0, 4);
    x[1] = clamp(cluster.workSec / 300, 0, 4);
    x[2] = clamp(cluster.rawXPS / baselineXPS, 0, 3);
    x[3] = clamp(cluster.downstreamXP / Math.max(1000, level * 400), 0, 3);
    x[4] = clamp(cluster.questCount / 6, 0, 1.5);
    x[5] = clamp(cluster.turninCount / 4, 0, 1.5);
    x[6] = cluster.hasActiveWork ? 1 : 0;
    x[7] = clamp(cluster.localLoopCount / 4, 0, 1);
    x[8] = cluster.uiMapID === curLoc.m ? 1 : 0;
    x[9] = (cluster.travelMode !== "walk" && cluster.travelMode !== "hearth") ? 1 : 0;
    x[10] = cluster.travelMode === "hearth" ? 1 : 0;
    x[11] = cluster.discoversFP ? 1 : 0;
    x[12] = clamp(cluster.bestNeighborXPS / baselineXPS, 0, 2.5);
    x[13] = clamp((cluster.avgQuestLevel - level) / 5, -1, 1);
    x[14] = clamp(cluster.decayUrgency, 0, 1);
    x[15] = freeSlots < 6 ? clamp((6 - freeSlots) / 6, 0, 1) : 0;
    x[16] = clamp(cluster.classOrTrainerUrgency || 0, 0, 1);
    x[17] = clamp(cluster.profOrMountEcon || 0, 0, 1);
    x[18] = clamp(cluster.repOrDungeonSynergy || 0, 0, 1);
    x[19] = goalMode === "gold" ? 1 : 0;
    x[20] = goalMode === "dungeons" ? 1 : 0;
    x[21] = (goalMode === "completionist" || goalMode === "reputation") ? 1 : 0;
    x[22] = cluster.instanceID !== curLoc.i ? 1 : 0;
    x[23] = (chZone != null && cluster.uiMapID === chZone) ? 1 : 0;
    x[24] = clamp((cluster.curZoneElig || 0) / 8, 0, 1.5);
    x[25] = clamp((cluster.activeInCurZone || 0) / 4, 0, 1.5);
    return x;
}

// ---------- Generic Residual-Linear + MLP ----------
function createModel(rng, nFeat, h1Dim, h2Dim = 0) {
    const initArr = (n, s) => {
        const a = new Float64Array(n);
        for (let i = 0; i < n; i++) a[i] = (rng() * 2 - 1) * s;
        return a;
    };
    const params = {
        wLin: new Float64Array(nFeat),
        W1: initArr(h1Dim * nFeat, Math.sqrt(2 / nFeat)),
        b1: new Float64Array(h1Dim),
    };
    if (h2Dim > 0) {
        params.W2 = initArr(h2Dim * h1Dim, Math.sqrt(2 / h1Dim));
        params.b2 = new Float64Array(h2Dim);
        params.W3 = initArr(h2Dim, Math.sqrt(1 / h2Dim));
        params.b3 = new Float64Array(1);
    } else {
        params.W2 = initArr(h1Dim, Math.sqrt(1 / h1Dim));
        params.b2 = new Float64Array(1);
    }
    const opt = {};
    for (const [k, v] of Object.entries(params)) {
        opt[k] = { m: new Float64Array(v.length), v: new Float64Array(v.length), g: new Float64Array(v.length) };
    }
    return { nFeat, h1Dim, h2Dim, params, opt, step: 0 };
}

function forwardGeneric(model, x, cache = null) {
    const { nFeat, h1Dim, h2Dim, params: p } = model;
    let lin = 0;
    for (let i = 0; i < nFeat; i++) lin += p.wLin[i] * x[i];

    const h1 = cache ? cache.h1 : new Float64Array(h1Dim);
    const z1 = cache ? cache.z1 : null;
    for (let j = 0; j < h1Dim; j++) {
        let s = p.b1[j];
        const off = j * nFeat;
        for (let i = 0; i < nFeat; i++) s += p.W1[off + i] * x[i];
        if (z1) z1[j] = s;
        h1[j] = s > 0 ? s : 0;
    }

    if (h2Dim > 0) {
        const h2 = cache ? cache.h2 : new Float64Array(h2Dim);
        const z2 = cache ? cache.z2 : null;
        for (let k = 0; k < h2Dim; k++) {
            let s = p.b2[k];
            const off = k * h1Dim;
            for (let j = 0; j < h1Dim; j++) s += p.W2[off + j] * h1[j];
            if (z2) z2[k] = s;
            h2[k] = s > 0 ? s : 0;
        }
        let mlpOut = p.b3[0];
        for (let k = 0; k < h2Dim; k++) mlpOut += p.W3[k] * h2[k];
        return lin + mlpOut;
    }

    let mlpOut = p.b2[0];
    for (let j = 0; j < h1Dim; j++) mlpOut += p.W2[j] * h1[j];
    return lin + mlpOut;
}

function zeroGrads(model) {
    for (const o of Object.values(model.opt)) o.g.fill(0);
}

function backwardAddGeneric(model, x, dLossOut) {
    const { nFeat, h1Dim, h2Dim, params: p, opt: g } = model;
    const c = {
        h1: new Float64Array(h1Dim),
        z1: new Float64Array(h1Dim),
        h2: h2Dim > 0 ? new Float64Array(h2Dim) : null,
        z2: h2Dim > 0 ? new Float64Array(h2Dim) : null,
    };
    forwardGeneric(model, x, c);
    for (let i = 0; i < nFeat; i++) g.wLin.g[i] += dLossOut * x[i];

    const dh1 = new Float64Array(h1Dim);
    if (h2Dim > 0) {
        g.b3.g[0] += dLossOut;
        const dh2 = new Float64Array(h2Dim);
        for (let k = 0; k < h2Dim; k++) {
            g.W3.g[k] += dLossOut * c.h2[k];
            dh2[k] = c.z2[k] > 0 ? dLossOut * p.W3[k] : 0;
        }
        for (let k = 0; k < h2Dim; k++) {
            const dk = dh2[k];
            g.b2.g[k] += dk;
            const off = k * h1Dim;
            for (let j = 0; j < h1Dim; j++) {
                g.W2.g[off + j] += dk * c.h1[j];
                dh1[j] += dk * p.W2[off + j];
            }
        }
    } else {
        g.b2.g[0] += dLossOut;
        for (let j = 0; j < h1Dim; j++) {
            g.W2.g[j] += dLossOut * c.h1[j];
            dh1[j] = dLossOut * p.W2[j];
        }
    }

    for (let j = 0; j < h1Dim; j++) {
        if (c.z1[j] > 0) {
            const dj = dh1[j];
            g.b1.g[j] += dj;
            const off = j * nFeat;
            for (let i = 0; i < nFeat; i++) g.W1.g[off + i] += dj * x[i];
        }
    }
}

function adamWStep(model, batchCount, lr, weightDecay = 1.5e-4) {
    model.step++;
    const b1 = 0.9, b2 = 0.999, eps = 1e-8;
    const bc1 = 1 - Math.pow(b1, model.step);
    const bc2 = 1 - Math.pow(b2, model.step);
    const invN = 1 / Math.max(1, batchCount);

    for (const [key, param] of Object.entries(model.params)) {
        const st = model.opt[key];
        const isBias = key.startsWith("b");
        for (let i = 0; i < param.length; i++) {
            const grad = clamp(st.g[i] * invN, -5.0, 5.0);
            st.m[i] = b1 * st.m[i] + (1 - b1) * grad;
            st.v[i] = b2 * st.v[i] + (1 - b2) * grad * grad;
            const mHat = st.m[i] / bc1;
            const vHat = st.v[i] / bc2;
            const wd = isBias ? 0 : weightDecay * param[i];
            param[i] -= lr * (mHat / (Math.sqrt(vHat) + eps) + wd);
        }
    }
}

function huberGrad(err, delta = 10.0) {
    const abs = Math.abs(err);
    if (abs <= delta) return { loss: 0.5 * err * err, grad: err };
    return { loss: delta * (abs - 0.5 * delta), grad: err > 0 ? delta : -delta };
}

function evaluateValidationSet(model, valRecords) {
    let top1 = 0, nearOpt = 0, regretSum = 0, lossSum = 0, candCount = 0;
    for (const st of valRecords) {
        let bestPredIdx = 0, bestPredScore = Infinity;
        for (let i = 0; i < st.cands.length; i++) {
            const pred = forwardGeneric(model, st.cands[i].feat);
            lossSum += huberGrad(pred - st.cands[i].regret, 10.0).loss;
            candCount++;
            if (pred < bestPredScore) {
                bestPredScore = pred;
                bestPredIdx = i;
            }
        }
        const reg = st.cands[bestPredIdx].regret;
        regretSum += reg;
        if (reg <= 1.0) top1++;
        if (reg <= 4.0) nearOpt++;
    }
    return {
        states: valRecords.length,
        top1Acc: Number(((top1 / Math.max(1, valRecords.length)) * 100).toFixed(2)),
        nearOptimalAcc: Number(((nearOpt / Math.max(1, valRecords.length)) * 100).toFixed(2)),
        meanRegretSec: Number((regretSum / Math.max(1, valRecords.length)).toFixed(3)),
        meanHuberLoss: Number((lossSum / Math.max(1, candCount)).toFixed(3)),
    };
}

function trainEpochs(model, trainRecords, valRecords, epochs, lrStart, rng, historyOut, roundLabel, bestTracker) {
    const batchSize = 96;
    const indices = new Int32Array(trainRecords.length);
    for (let i = 0; i < trainRecords.length; i++) indices[i] = i;

    for (let ep = 1; ep <= epochs; ep++) {
        for (let i = indices.length - 1; i > 0; i--) {
            const j = Math.floor(rng() * (i + 1));
            const t = indices[i]; indices[i] = indices[j]; indices[j] = t;
        }
        const lr = lrStart * (0.25 + 0.75 * 0.5 * (1 + Math.cos(Math.PI * (ep / epochs))));

        for (let start = 0; start < indices.length; start += batchSize) {
            zeroGrads(model);
            let bOps = 0;
            const end = Math.min(indices.length, start + batchSize);
            for (let bi = start; bi < end; bi++) {
                const st = trainRecords[indices[bi]];
                const m = st.cands.length;
                let bestGTIdx = 0;
                for (let k = 1; k < m; k++) if (st.cands[k].regret < st.cands[bestGTIdx].regret) bestGTIdx = k;
                const preds = new Float64Array(m);
                const logits = new Float64Array(m);
                let maxLogit = -Infinity;
                const tau = 4.0;
                for (let k = 0; k < m; k++) {
                    const p = forwardGeneric(model, st.cands[k].feat);
                    preds[k] = p;
                    const lg = -p / tau;
                    logits[k] = lg;
                    if (lg > maxLogit) maxLogit = lg;
                }
                let sumExp = 0;
                const probs = new Float64Array(m);
                for (let k = 0; k < m; k++) {
                    const e = Math.exp(clamp(logits[k] - maxLogit, -30, 0));
                    probs[k] = e;
                    sumExp += e;
                }
                const invZ = 1 / Math.max(1e-12, sumExp);
                for (let k = 0; k < m; k++) {
                    const c = st.cands[k];
                    const pred = preds[k];
                    const pk = probs[k] * invZ;
                    const targetP = k === bestGTIdx ? 1.0 : 0.0;
                    const ceGrad = (targetP - pk) * 3.5;
                    const hg = huberGrad(pred - c.regret, 8.0);
                    let gOut = hg.grad * 0.25 + ceGrad;
                    if (k !== bestGTIdx && c.regret > 1.0) {
                        const desiredMargin = Math.min(18.0, 1.2 + 0.30 * c.regret);
                        if ((pred - preds[bestGTIdx]) < desiredMargin) gOut -= 1.2;
                    }
                    if (Math.abs(gOut) > 1e-9) backwardAddGeneric(model, c.feat, gOut);
                    bOps++;
                }
            }
            adamWStep(model, Math.max(1, bOps), lr, 1.5e-4);
            if (model.params.wLin.length === N_MICRO_FEATURES && model.params.wLin[25] < 0.0) {
                model.params.wLin[25] = 0.0; // Keep intra_zone_hearth_blocked non-negative
            }
        }

        if (ep === 1 || ep % 6 === 0 || ep === epochs) {
            const m = evaluateValidationSet(model, valRecords);
            historyOut.push({ round: roundLabel, epoch: ep, trainStates: trainRecords.length, ...m });
            if (bestTracker) {
                const score = m.top1Acc - 0.8 * m.meanRegretSec;
                if (score > bestTracker.score) {
                    bestTracker.score = score;
                    bestTracker.metric = m;
                    bestTracker.params = {};
                    for (const [k, v] of Object.entries(model.params)) bestTracker.params[k] = new Float64Array(v);
                }
            }
        }
    }
}

// ---------- Whole-World Multi-Mode Macro Cluster Teacher Dataset ----------
function computeMacroRolloutRecord(oracle, state, clusters, level, curZoneID) {
    const { faction, raceBit = 0n, classFile, knownFPs, hearthLoc, hearthReady, freeSlots, goalMode = "leveling" } = state;
    const byScore = [...clusters].sort((a, b) => b.rawXPS - a.rawXPS).slice(0, 6);
    const byDist = [...clusters].sort((a, b) => a.travelSec - b.travelSec).slice(0, 4);
    const byFP = clusters.filter((c) => c.discoversFP).slice(0, 2);
    const byDomain = clusters.filter((c) => (c.classOrTrainerUrgency || 0) > 0.3 || (c.profOrMountEcon || 0) > 0.4 || c.isDungeonRun).slice(0, 3);
    const cands = [...new Set([...byScore, ...byDist, ...byFP, ...byDomain])].slice(0, 14);
    if (cands.length < 3) return null;

    const rates = new Float64Array(cands.length);
    let bestRate = -Infinity;
    for (let i = 0; i < cands.length; i++) {
        const c1 = cands[i];
        const fpBonus1 = c1.discoversFP ? Math.max(950, 38 * level) : 0;
        const actBonus1 = c1.hasActiveWork ? Math.max(480, 18 * level) : 0;
        const sameZone1 = (c1.uiMapID === curZoneID) ? (0.14 * c1.effXPWithChain) : 0;
        const chCommit1 = (state.activeChapterZoneID && c1.uiMapID === state.activeChapterZoneID) ? (0.18 * c1.effXPWithChain) : 0;
        const orphanPen1 = (c1.uiMapID !== curZoneID && (c1.activeInCurZone || 0) > 0) ? (c1.activeInCurZone * 420) : 0;
        const turninBonus1 = c1.turninCount * 240;
        const slotRelief1 = (freeSlots <= 3 && c1.turninCount > 0) ? 950 : 0;
        const classBonus1 = (c1.classOrTrainerUrgency || 0) * Math.max(700, 32 * level);
        const econBonus1 = (c1.profOrMountEcon || 0) * (goalMode === "gold" ? 2600 : 850);
        const dngBonus1 = c1.isDungeonRun ? (goalMode === "dungeons" ? 4200 : 650) : ((c1.repOrDungeonSynergy || 0) * (goalMode === "reputation" ? 2200 : 400));
        const compBonus1 = (goalMode === "completionist") ? (c1.questCount * 360) : 0;

        const baseNum1 = Math.max(100, c1.effXPWithChain + fpBonus1 + actBonus1 + sameZone1 + chCommit1 + turninBonus1 + slotRelief1 + classBonus1 + econBonus1 + dngBonus1 + compBonus1 - orphanPen1);
        let best2 = baseNum1 / c1.denom;

        for (let j = 0; j < cands.length; j++) {
            if (i === j) continue;
            const c2 = cands[j];
            const hopKnown = new Set(knownFPs);
            if (c1.discoversFP) hopKnown.add(String(c1.discoversFP.id));
            const hopTravel = oracle.estimateMultiModalTravel(c1.centroid, c2.centroid, {
                faction, raceBit, level, classFile, knownFPs: hopKnown, hearthLoc, hearthReady: hearthReady && c1.travelMode !== "hearth",
            }).sec;
            const fpBonus2 = c2.discoversFP && !c1.discoversFP ? Math.max(450, 16 * level) : 0;
            const num = baseNum1 + 0.58 * (c2.effXPWithChain + fpBonus2);
            const den = c1.denom + 0.58 * (hopTravel + c2.workSec);
            const r = num / Math.max(10, den);
            if (r > best2) best2 = r;
        }
        rates[i] = best2;
        if (best2 > bestRate) bestRate = best2;
    }

    const scaleDenom = Math.max(8, bestRate);
    return {
        cands,
        rates,
        record: {
            cands: cands.map((c, idx) => ({
                feat: extractMacroFeatures(c, state),
                regret: clamp(((bestRate - rates[idx]) / scaleDenom) * 180, 0, 120),
            })),
        },
    };
}

const MACRO_GOAL_MODES = ["leveling", "leveling", "leveling", "gold", "dungeons", "completionist", "reputation"];

function generateMacroDataset(env, oracle, rng, targetTrain = 5800, targetVal = 1200) {
    const trainRecords = [];
    const valRecords = [];
    const outdoorZones = env.zones.filter((z) => z.questCount >= 6 && z.uiMapID !== 1415 && z.uiMapID !== 1414);
    const allFPs = env.travel.flightNodes.filter((f) => !f.druidOnly);

    let attempt = 0;
    while ((trainRecords.length < targetTrain || valRecords.length < targetVal) && attempt < 22000) {
        attempt++;
        const arch = ARCHETYPES[attempt % ARCHETYPES.length];
        const faction = arch.faction;
        const goalMode = MACRO_GOAL_MODES[attempt % MACRO_GOAL_MODES.length];
        const fZones = outdoorZones.filter((z) => (faction === "Alliance" ? z.allianceQuests : z.hordeQuests) >= 5 && (arch.raceBit === 4294967296n || z.uiMapID !== 2521));
        const seedZ = fZones[Math.floor(rng() * fZones.length)];
        const level = clamp(Math.round((seedZ.minLevel + seedZ.maxLevel) * 0.5 + (rng() * 8 - 4)), 2, 60);

        const knownFPs = new Set(arch.startFPs || []);
        for (const fn of allFPs) {
            if ((fn.faction === "Neutral" || fn.faction === faction) && rng() < (0.12 + 0.58 * (level / 60))) {
                knownFPs.add(String(fn.id));
            }
        }
        const zQuests = (env.questsByZone.get(seedZ.uiMapID) || []).filter((q) =>
            (q.f === "Both" || q.f === faction) && raceMaskMatches(q.rmBig, arch.raceBit) && classMaskMatches(q.cm, arch.classFile));
        if (zQuests.length === 0) continue;
        const seedQ = zQuests[Math.floor(rng() * zQuests.length)];
        const curLoc = seedQ.p;
        const hearthLoc = (faction === "Alliance" ? seedZ.hearthA : seedZ.hearthH) || curLoc;
        const hearthReady = rng() < 0.45;
        const freeSlots = rng() < 0.18 ? (1 + Math.floor(rng() * 4)) : (12 + Math.floor(rng() * 22));
        const lastTrainedLevel = rng() < 0.35 ? Math.max(1, level - 4) : level;
        const hasMount40 = level >= 40 && rng() < 0.72;

        const completedSet = new Set();
        const activeSet = new Set();
        for (const q of env.quests) {
            if (q.f !== "Both" && q.f !== faction) continue;
            if (q.ql < level - 5 && rng() < 0.55) completedSet.add(q.qID);
            else if (q.z === seedZ.uiMapID && q.ml <= level && q.ql <= level + 2 && q.pa.length === 0 && rng() < 0.25) activeSet.add(q.qID);
        }

        const skills = new Map();
        const skillCaps = new Map();
        for (const sid of (arch.professions || [129])) {
            const cap = level >= 35 ? 225 : (level >= 15 ? 150 : 75);
            skills.set(sid, Math.min(cap, Math.max(1, Math.round(level * 4.5))));
            skillCaps.set(sid, cap);
        }

        const state = {
            faction, raceBit: arch.raceBit, classFile: arch.classFile,
            level, completedSet, activeSet, curLoc, hearthLoc, hearthReady, knownFPs, freeSlots,
            lastTrainedLevel, hasMount40, skills, skillCaps, goalMode,
        };
        const clusters = buildMacroClusters(env, oracle, state);
        if (clusters.length < 3) continue;
        const res = computeMacroRolloutRecord(oracle, state, clusters, level, seedZ.uiMapID);
        if (!res) continue;

        const dest = (valRecords.length < targetVal && attempt % 6 === 0) ? valRecords : trainRecords;
        dest.push(res.record);
    }
    return { trainRecords, valRecords };
}

function collectMacroDaggerRecords(env, oracle, macroModel, rng, episodes = 320) {
    const out = [];
    const allFPs = env.travel.flightNodes.filter((f) => !f.druidOnly);
    for (let ep = 0; ep < episodes; ep++) {
        const arch = ARCHETYPES[ep % ARCHETYPES.length];
        const goalMode = MACRO_GOAL_MODES[ep % MACRO_GOAL_MODES.length];
        const levelStart = 4 + Math.floor(rng() * 50);
        const completedSet = new Set();
        const activeSet = new Set();
        const knownFPs = new Set(arch.startFPs || []);
        for (const fn of allFPs) {
            if ((fn.faction === "Neutral" || fn.faction === arch.faction) && rng() < (levelStart / 65)) knownFPs.add(String(fn.id));
        }
        for (const q of env.quests) {
            if ((q.f === "Both" || q.f === arch.faction) && q.ql < levelStart - 3 && rng() < 0.5) completedSet.add(q.qID);
        }
        const fZones = env.zones.filter((z) => z.minLevel <= levelStart && z.maxLevel >= levelStart && (arch.faction === "Alliance" ? z.allianceQuests : z.hordeQuests) >= 5);
        const z0 = fZones[Math.floor(rng() * Math.max(1, fZones.length))] || env.zoneByID.get(arch.startZone);
        let curLoc = (arch.faction === "Alliance" ? z0.hearthA : z0.hearthH) || arch.startLoc;
        let hearthLoc = curLoc;
        let curZone = z0.uiMapID;
        let lvl = levelStart;

        for (let step = 0; step < 5; step++) {
            const state = {
                faction: arch.faction, raceBit: arch.raceBit, classFile: arch.classFile,
                level: lvl, completedSet, activeSet, curLoc, hearthLoc, hearthReady: step % 2 === 0,
                knownFPs, freeSlots: 26, goalMode,
            };
            const clusters = buildMacroClusters(env, oracle, state);
            if (clusters.length < 3) break;
            const res = computeMacroRolloutRecord(oracle, state, clusters, lvl, curZone);
            if (!res) break;
            let bestPred = Infinity, chosenIdx = 0;
            for (let i = 0; i < res.record.cands.length; i++) {
                const sc = forwardGeneric(macroModel, res.record.cands[i].feat);
                if (sc < bestPred) { bestPred = sc; chosenIdx = i; }
            }
            if (res.record.cands[chosenIdx].regret > 1.0) out.push(res.record);
            const ch = res.cands[chosenIdx];
            for (const q of ch.quests) completedSet.add(q.qID);
            if (ch.discoversFP) knownFPs.add(String(ch.discoversFP.id));
            curLoc = ch.centroid;
            curZone = ch.uiMapID;
            lvl = Math.min(60, lvl + 1);
        }
    }
    return out;
}

// ---------- Multi-Modal Micro Step Subproblem + Exact Held-Karp DP Teacher ----------
function buildMicroSubproblem(env, oracle, cfg) {
    const {
        quests, faction, raceBit = 0n, classFile = "WARRIOR", playerLevel, startLoc, hearthLoc, hearthReady,
        knownFPs, activeSet, completedBefore, progressMap, freeSlots, xpPct, classUrgentQID,
    } = cfg;

    const qSet = new Set(quests.map((q) => q.qID));
    const items = [];
    const itemByNodeKey = new Map();

    for (const q of quests) {
        const isAct = activeSet.has(q.qID);
        if (!isAct) {
            const idx = items.length;
            const key = `pickup:${q.qID}`;
            itemByNodeKey.set(key, idx);
            items.push({ idx, key, kind: "pickup", qID: q.qID, loc: q.p, workSec: q.pw || 3, progress: 0, qRec: q, prereqBits: 0 });
        }
        for (const ob of q.ob.slice(0, 2)) {
            const prog = isAct ? (progressMap.get(ob.id) || 0) : 0;
            if (prog < 1.0) {
                const comb = computeQuestCombatAndXP(q, playerLevel);
                const idx = items.length;
                itemByNodeKey.set(ob.id, idx);
                items.push({
                    idx, key: ob.id, kind: "objective", qID: q.qID, loc: ob.l,
                    workSec: Math.max(4, (ob.w || 40) * comb.ttkMult * (1 - prog)),
                    progress: prog, qRec: q, prereqBits: 0,
                });
            }
        }
        const tKey = `turnin:${q.qID}`;
        const tIdx = items.length;
        itemByNodeKey.set(tKey, tIdx);
        items.push({ idx: tIdx, key: tKey, kind: "turnin", qID: q.qID, loc: q.t, workSec: q.tw || 3, progress: 0, qRec: q, prereqBits: 0 });
    }

    if (items.length < 2 || items.length > 13) return null;

    for (const it of items) {
        let pre = 0;
        const pIt = itemByNodeKey.get(`pickup:${it.qID}`);
        if (it.kind === "pickup") {
            for (const pid of it.qRec.pa) {
                if (!completedBefore.has(pid)) {
                    const tIt = itemByNodeKey.get(`turnin:${pid}`);
                    if (tIt === undefined) return null;
                    pre |= (1 << tIt);
                }
            }
        } else if (it.kind === "objective") {
            if (pIt !== undefined) pre |= (1 << pIt);
        } else if (it.kind === "turnin") {
            if (pIt !== undefined) pre |= (1 << pIt);
            for (const ob of it.qRec.ob.slice(0, 2)) {
                const oIt = itemByNodeKey.get(ob.id);
                if (oIt !== undefined) pre |= (1 << oIt);
            }
        }
        it.prereqBits = pre;
    }

    const unlocksMap = new Map();
    for (const q of quests) {
        const kids = [];
        for (const it of items) if (it.kind === "pickup" && it.qRec.pa.includes(q.qID)) kids.push(it.idx);
        unlocksMap.set(q.qID, kids);
    }

    const locs = [startLoc, hearthLoc];
    const locKeyMap = new Map();
    const internL = (l) => {
        const k = `${l.i}:${l.wx.toFixed(1)}:${l.wy.toFixed(1)}`;
        if (!locKeyMap.has(k)) {
            locKeyMap.set(k, locs.length);
            locs.push(l);
        }
        return locKeyMap.get(k);
    };
    const startLocIdx = internL(startLoc);
    const hearthLocIdx = internL(hearthLoc);
    for (const it of items) it.locIdx = internL(it.loc);

    const speed = groundSpeedForState(playerLevel, classFile);
    const nL = locs.length;
    const travelNoH = Array.from({ length: nL }, () => new Array(nL));
    const travelWithH = Array.from({ length: nL }, () => new Array(nL));
    const planarMat = Array.from({ length: nL }, () => new Float64Array(nL));

    for (let i = 0; i < nL; i++) {
        for (let j = 0; j < nL; j++) {
            if (i === j) {
                travelNoH[i][j] = { sec: 0, walkSec: 0, mode: "walk" };
                travelWithH[i][j] = { sec: 0, walkSec: 0, mode: "walk" };
                planarMat[i][j] = 0;
            } else {
                const pd = oracle.planarYards(locs[i], locs[j]);
                planarMat[i][j] = Number.isFinite(pd) ? pd : 6000;
                travelNoH[i][j] = oracle.estimateMultiModalTravel(locs[i], locs[j], {
                    faction, raceBit, level: playerLevel, classFile, speed, knownFPs, hearthLoc, hearthReady: false,
                });
                travelWithH[i][j] = hearthReady
                    ? oracle.estimateMultiModalTravel(locs[i], locs[j], {
                        faction, raceBit, level: playerLevel, classFile, speed, knownFPs, hearthLoc, hearthReady: true,
                    })
                    : travelNoH[i][j];
            }
        }
    }

    return {
        env, items, itemByNodeKey, n: items.length, qSet, activeSet, completedBefore,
        locs, startLocIdx, hearthLocIdx, hearthReady, freeSlots, playerLevel, xpPct,
        classUrgentQID, unlocksMap, travelNoH, travelWithH, planarMat,
    };
}

const NOISY_ARCH_INDICES = [0, 1, 5, 7];

function projectMacroParams(vec) {
    // Enforce monotonic/orthogonal linear priors on key MACRO_FEATURE_NAMES (0-based):
    // 0=travel_sec_norm, 2=raw_xps_ratio, 5=turnin_count_norm, 6=has_active_work,
    // 8=same_zone, 12=corridor_continuation_ratio, 22=is_cross_continent, 23=in_active_chapter
    if (vec[0] < 0.0) vec[0] = 0.0;
    if (vec[2] > -0.15) vec[2] = -0.15;
    if (vec[5] > 0.0) vec[5] = 0.0;
    if (vec[6] > 0.0) vec[6] = 0.0;
    if (vec[8] > -0.02) vec[8] = -0.02;
    vec[12] = 0.0;
    if (vec[22] < 0.15) vec[22] = 0.15;
    if (vec[23] > -0.10) vec[23] = -0.10;
    return vec;
}

function scaleMacroHead(base, alpha, dim) {
    const out = Float64Array.from(base);
    for (let d = 0; d < N_MACRO_FEATURES; d++) out[d] *= alpha;
    const headStart = dim - (MACRO_H2 + 1);
    for (let d = headStart; d < dim; d++) out[d] *= alpha;
    return projectMacroParams(out);
}

function computeL2AnchorPenalty(cand, supParams, paramScale, l2Anchor) {
    if (!l2Anchor || l2Anchor <= 0) return 0;
    let sumSq = 0;
    for (let d = 0; d < cand.length; d++) {
        const sc = paramScale[d];
        if (sc <= 0) continue;
        const diff = (cand[d] - supParams[d]) * sc;
        sumSq += diff * diff;
    }
    return l2Anchor * sumSq;
}

function computeIntraZoneHearthOppPen(prob, mask, curLocIdx, candIdx, executableIndices = null) {
    const it = prob.items[candIdx];
    const destLoc = prob.locs[it.locIdx];
    const curLoc = prob.locs[curLocIdx];
    if (!destLoc || !curLoc || destLoc.m == null || curLoc.m !== destLoc.m) {
        return { blocked: false, pen: 0 };
    }
    let blocked = false;
    let maxPen = 0;
    const limit = executableIndices ? executableIndices.length : prob.n;
    for (let idx = 0; idx < limit; idx++) {
        const k = executableIndices ? executableIndices[idx] : idx;
        if (k === candIdx || (mask & (1 << k))) continue;
        const ok = prob.items[k];
        if (!ok || ok.kind === "pickup") continue;
        const oLoc = prob.locs[ok.locIdx];
        if (!oLoc || oLoc.m !== destLoc.m) continue;
        if (prob.planarMat[ok.locIdx][prob.hearthLocIdx] <= 260) continue;
        const tOut = prob.travelNoH[prob.hearthLocIdx][ok.locIdx].sec;
        const tBack = prob.travelNoH[ok.locIdx][prob.hearthLocIdx].sec;
        const tDirect = prob.travelNoH[curLocIdx][ok.locIdx].sec;
        const oppLoss = (tOut + tBack) - tDirect;
        const isTurnin = ok.kind === "turnin";
        if (oppLoss > 20 || isTurnin) {
            blocked = true;
            const baseP = isTurnin ? 95 : 65;
            const pen = Math.min(240, Math.max(baseP, oppLoss));
            if (pen > maxPen) maxPen = pen;
        }
    }
    return { blocked, pen: maxPen };
}

function scoreMacroClustersBellmanDinkelbach(clusters, curLoc, lastZoneID, level, speedCluster, goalMode, oracle, state, activeChapterZoneID, macroModel, isNeural) {
    const GAMMA_1 = 0.38;
    const GAMMA_2 = 0.16;
    const SPEED_YPS = clamp(speedCluster, 7.0, 16.0);
    const entries = new Array(clusters.length);

    for (let i = 0; i < clusters.length; i++) {
        const c = clusters[i];
        const pDist = oracle.planarYards(curLoc, c.centroid);
        const estTr = Number.isFinite(pDist)
            ? (isNeural
                ? (pDist <= 1400 ? c.travelSec : (0.90 * (pDist / speedCluster) + 0.10 * c.travelSec))
                : (pDist / speedCluster))
            : (c.travelSec * 1.18);
        let rawImmXP = c.isDungeonRun ? c.dungeonXP : 0;
        for (const q of c.quests) rawImmXP += computeQuestCombatAndXP(q, level).questXP;
        let objectiveVal = rawImmXP;
        if (goalMode === "gold") {
            objectiveVal = rawImmXP * 0.45 + (c.totalCopper || 0) * 1.25 + (c.profOrMountEcon || 0) * 1800;
        } else if (goalMode === "dungeons") {
            objectiveVal = rawImmXP * (c.isDungeonRun ? 1.55 : 0.90) + (c.repOrDungeonSynergy || 0) * 1200;
        } else if (goalMode === "completionist") {
            objectiveVal = rawImmXP + c.questCount * Math.max(250, 22 * level);
        } else if (goalMode === "reputation") {
            objectiveVal = rawImmXP + (c.repOrDungeonSynergy || 0) * 2600;
        }
        let baseObj = objectiveVal;
        if (c.turninCount > 0) baseObj *= 1.35;
        if (c.uiMapID === lastZoneID) baseObj *= (isNeural ? 1.09 : 1.08);
        if (isNeural && c.localLoopCount > 0) baseObj *= (1 + 0.04 * c.localLoopCount);

        let intrinsicReward = baseObj;
        if (isNeural) {
            const feat = extractMacroFeatures(c, state, activeChapterZoneID);
            const reg = forwardGeneric(macroModel, feat);
            const mult = Math.exp(clamp(-0.015 * reg, -0.55, 0.55));
            intrinsicReward = baseObj * mult;
        }
        const denom = Math.max(10, estTr + c.workSec + (isNeural ? (c.switchCostSec || 0) : 0));
        const workSec = Math.max(1, c.workSec || 1);
        entries[i] = {
            c,
            intrinsicReward,
            denom,
            workSec,
            neighbors: [],
            corridorBonus: 0,
            corridorValue: intrinsicReward,
            corridorRate: intrinsicReward / denom,
            s: intrinsicReward / denom,
        };
    }

    if (entries.length === 0) return entries;

    // Spatial neighbor graph (same instanceID, <= 950 yd, up to 6 nearest)
    for (let i = 0; i < entries.length; i++) {
        const ci = entries[i].c;
        if (!ci.centroid) continue;
        const nbs = [];
        for (let j = 0; j < entries.length; j++) {
            if (i === j) continue;
            const cj = entries[j].c;
            if (cj.instanceID !== ci.instanceID || !cj.centroid) continue;
            const d = oracle.planarYards(ci.centroid, cj.centroid);
            if (Number.isFinite(d) && d <= 950) nbs.push({ idx: j, d });
        }
        if (nbs.length > 6) {
            nbs.sort((a, b) => a.d - b.d);
            nbs.length = 6;
        }
        entries[i].neighbors = nbs;
    }

    // 2-hop non-backtracking discounted Bellman continuation
    for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        let bestCont = 0;
        for (let ni = 0; ni < entry.neighbors.length; ni++) {
            const nb1 = entry.neighbors[ni];
            const e1 = entries[nb1.idx];
            const t1 = nb1.d / SPEED_YPS;
            const v1 = GAMMA_1 * e1.intrinsicReward * (e1.workSec / Math.max(1, t1 + e1.workSec));
            let bestHop2 = 0;
            for (let n2 = 0; n2 < e1.neighbors.length; n2++) {
                const nb2 = e1.neighbors[n2];
                if (nb2.idx === i) continue;
                const e2 = entries[nb2.idx];
                const t2 = nb2.d / SPEED_YPS;
                const v2 = GAMMA_2 * e2.intrinsicReward * (e2.workSec / Math.max(1, t1 + t2 + e2.workSec));
                if (v2 > bestHop2) bestHop2 = v2;
            }
            const branch = v1 + bestHop2;
            if (branch > bestCont) bestCont = branch;
        }
        entry.corridorBonus = Math.min(0.75 * entry.intrinsicReward, bestCont);
        entry.corridorValue = entry.intrinsicReward + entry.corridorBonus;
        entry.corridorRate = entry.corridorValue / entry.denom;
    }

    // Dinkelbach parametric fractional efficiency lambda* over top K corridor rates
    const byRate = entries.slice().sort((a, b) => b.corridorRate - a.corridorRate);
    const kWindow = Math.min(5, byRate.length);
    let sumTopV = 0;
    let sumTopDenom = 0;
    for (let k = 0; k < kWindow; k++) {
        sumTopV += byRate[k].corridorValue;
        sumTopDenom += byRate[k].denom;
    }
    const lambdaStar = sumTopV / Math.max(1, sumTopDenom);
    const normScale = Math.max(1, lambdaStar * 60);

    for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        const surplus = entry.corridorValue - lambdaStar * entry.denom;
        const dinkelbachFactor = 1 + 0.15 * clamp(surplus / normScale, -0.4, 1.0);
        entry.s = entry.corridorRate * dinkelbachFactor;
    }

    entries.sort((a, b) => b.s - a.s);
    return entries;
}

function evaluateMicroStepPhysics(prob, mask, curLocIdx, hearthAvail, candIdx) {
    const it = prob.items[candIdx];
    const tr = hearthAvail ? prob.travelWithH[curLocIdx][it.locIdx] : prob.travelNoH[curLocIdx][it.locIdx];
    const { sec: travelSec, walkSec, mode } = tr;
    let effWork = it.workSec;
    let doubleFarmCost = 0;

    if (it.kind === "objective") {
        const syns = prob.env.synergyByObjID.get(it.key) || [];
        let bestRisk = 0;
        for (const s of syns) {
            if (!prob.qSet.has(s.pQID) || s.pQID === it.qID) continue;
            const bPickIt = prob.itemByNodeKey.get(`pickup:${s.pQID}`);
            const bQ = prob.env.questByID.get(s.pQID);
            const bObjIt = bQ && bQ.ob.length > 0 ? prob.itemByNodeKey.get(bQ.ob[0].id) : undefined;
            const bPicked = prob.activeSet.has(s.pQID) || (bPickIt !== undefined && (mask & (1 << bPickIt)) !== 0);
            const bObjDone = bObjIt !== undefined && (mask & (1 << bObjIt)) !== 0;
            if (!bPicked && !bObjDone && bPickIt !== undefined) {
                const pickBit = prob.items[bPickIt].prereqBits;
                if ((mask & pickBit) === pickBit) {
                    const pLocIdx = prob.items[bPickIt].locIdx;
                    const detour = prob.travelNoH[curLocIdx][pLocIdx].sec + prob.travelNoH[pLocIdx][it.locIdx].sec - travelSec;
                    if (detour <= s.saveSec + 25 && s.saveSec > bestRisk) bestRisk = s.saveSec;
                }
            } else if (bPicked && !bObjDone) {
                effWork = Math.max(4, effWork - 0.48 * s.saveSec);
            }
        }
        doubleFarmCost = bestRisk;
    }

    let hearthTrapPenalty = 0;
    if (mode === "hearth") {
        const opp = computeIntraZoneHearthOppPen(prob, mask, curLocIdx, candIdx, null);
        hearthTrapPenalty = opp.blocked ? opp.pen : -4.5;
    } else if (mode === "taxi" || mode === "boat" || mode === "zeppelin" || mode === "tram" || mode === "teleport") {
        hearthTrapPenalty = -3.5;
    }

    let rewardTie = 0;
    let remOpen = 0;
    for (let k = 0; k < prob.n; k++) if (!(mask & (1 << k))) remOpen++;
    if (it.kind === "turnin") rewardTie -= 1.2 + 0.65 * remOpen;
    else if (it.kind === "objective" && prob.activeSet.has(it.qID) && it.progress >= 0.45) {
        rewardTie -= Math.min(28.0, it.progress * 30.0);
    }
    const dLvl = (it.qRec.ql || prob.playerLevel) - prob.playerLevel;
    if (dLvl === -5 || (dLvl === -4 && prob.xpPct >= 0.75)) {
        if (it.kind === "turnin" || (it.kind === "objective" && prob.activeSet.has(it.qID))) rewardTie -= 3.5;
    }
    if (prob.classUrgentQID && it.qID === prob.classUrgentQID) rewardTie -= 8.0;

    return {
        stepCost: travelSec + effWork + doubleFarmCost + hearthTrapPenalty + rewardTie,
        travelSec,
        walkSec,
        mode,
        nextHearth: hearthAvail && mode !== "hearth",
        nextLocIdx: it.locIdx,
    };
}

function countFreeSlots(prob, mask) {
    let slots = prob.freeSlots;
    for (let i = 0; i < prob.n; i++) {
        if (mask & (1 << i)) {
            if (prob.items[i].kind === "pickup") slots -= 1;
            else if (prob.items[i].kind === "turnin" && !prob.items[i].qRec.dt) slots += 1;
        }
    }
    return slots;
}

function solveExactHeldKarpDP(prob) {
    const N = prob.n;
    const FULL = (1 << N) - 1;
    const memo = new Map();

    function dp(mask, curLocIdx, hearthAvail) {
        if (mask === FULL) return 0;
        const key = (mask * 64 + curLocIdx) * 2 + (hearthAvail ? 1 : 0);
        const cached = memo.get(key);
        if (cached !== undefined) return cached;

        const freeSlots = countFreeSlots(prob, mask);
        let best = Infinity;
        for (let i = 0; i < N; i++) {
            if (mask & (1 << i)) continue;
            const it = prob.items[i];
            if ((mask & it.prereqBits) !== it.prereqBits) continue;
            if (it.kind === "pickup" && freeSlots <= 0) continue;
            const step = evaluateMicroStepPhysics(prob, mask, curLocIdx, hearthAvail, i);
            const total = step.stepCost + dp(mask | (1 << i), step.nextLocIdx, step.nextHearth);
            if (total < best) best = total;
        }
        if (!Number.isFinite(best)) best = 1e6;
        memo.set(key, best);
        return best;
    }

    function qValues(mask, curLocIdx, hearthAvail) {
        const freeSlots = countFreeSlots(prob, mask);
        const qs = [];
        let bestQ = Infinity;
        for (let i = 0; i < N; i++) {
            if (mask & (1 << i)) continue;
            const it = prob.items[i];
            if ((mask & it.prereqBits) !== it.prereqBits) continue;
            if (it.kind === "pickup" && freeSlots <= 0) continue;
            const step = evaluateMicroStepPhysics(prob, mask, curLocIdx, hearthAvail, i);
            const qVal = step.stepCost + dp(mask | (1 << i), step.nextLocIdx, step.nextHearth);
            if (qVal < bestQ) bestQ = qVal;
            qs.push({ candIdx: i, qVal, step });
        }
        for (const q of qs) q.regret = Math.max(0, q.qVal - bestQ);
        return qs;
    }

    return { dp, qValues };
}

function extractMicroFeatures(prob, mask, curLocIdx, hearthAvail, initLocIdx) {
    const N = prob.n;
    const freeSlots = countFreeSlots(prob, mask);
    const executable = [];
    let minExecTravel = Infinity;
    let hasLocalActiveWork = false;
    let minLocalHubPickDist = Infinity;
    let remInitHubPickups = 0;
    const hubSweepR = 195;

    let initNearHubPickup = false;
    if (initLocIdx >= 0) {
        for (let k = 0; k < N; k++) {
            const it = prob.items[k];
            if (it.kind === "pickup" && prob.planarMat[initLocIdx][it.locIdx] <= 110 && prob.travelNoH[initLocIdx][it.locIdx].sec <= 12) {
                initNearHubPickup = true;
                break;
            }
        }
    }
    const nearInitHub = initNearHubPickup && initLocIdx >= 0 && prob.planarMat[initLocIdx][curLocIdx] <= (hubSweepR + 65);

    const execSteps = new Array(N);
    for (let i = 0; i < N; i++) {
        if (mask & (1 << i)) continue;
        const it = prob.items[i];
        if ((mask & it.prereqBits) !== it.prereqBits) continue;
        if (it.kind === "pickup" && freeSlots <= 0) continue;

        const st = hearthAvail ? prob.travelWithH[curLocIdx][it.locIdx] : prob.travelNoH[curLocIdx][it.locIdx];
        execSteps[i] = st;
        executable.push(i);
        if (st.sec < minExecTravel) minExecTravel = st.sec;

        const dCur = prob.planarMat[curLocIdx][it.locIdx];
        if ((it.kind === "objective" && prob.activeSet.has(it.qID)) || it.kind === "turnin") {
            if (dCur <= 450 && st.sec <= 45) hasLocalActiveWork = true;
        } else if (it.kind === "pickup" && freeSlots > 2) {
            if (dCur <= hubSweepR && st.sec <= 20 && dCur < minLocalHubPickDist) minLocalHubPickDist = dCur;
            if (nearInitHub && prob.planarMat[initLocIdx][it.locIdx] <= hubSweepR && st.sec <= 24) remInitHubPickups++;
        }
    }

    const hasRemInitHubPickup = remInitHubPickups > 0;
    const baseLevelXP = Math.max(1000, prob.playerLevel * 120);
    const featsByCand = new Map();

    for (const i of executable) {
        const it = prob.items[i];
        const st = execSteps[i];
        const dCur = prob.planarMat[curLocIdx][it.locIdx];
        const dInit = initLocIdx >= 0 ? prob.planarMat[initLocIdx][it.locIdx] : Infinity;
        const pIt = prob.itemByNodeKey.get(`pickup:${it.qID}`);
        const isAct = prob.activeSet.has(it.qID) || (it.kind !== "pickup" && pIt !== undefined && (mask & (1 << pIt)) !== 0);

        let sameHubN = 0;
        for (const j of executable) {
            if (j === i) continue;
            const jt = prob.items[j];
            if ((jt.kind === "pickup" || jt.kind === "turnin") && prob.planarMat[it.locIdx][jt.locIdx] <= 85) sameHubN++;
        }

        let pickupOvSave = 0, dfRisk = 0;
        if (it.kind === "pickup") {
            for (const s of (prob.env.synergyByPickupQID.get(it.qID) || [])) {
                const oItIdx = prob.itemByNodeKey.get(s.oNodeID);
                if (oItIdx !== undefined && !(mask & (1 << oItIdx))) {
                    const oIt = prob.items[oItIdx];
                    const tCurO = prob.travelNoH[curLocIdx][oIt.locIdx].sec;
                    const tPO = prob.travelNoH[it.locIdx][oIt.locIdx].sec;
                    const detour = st.sec + tPO - tCurO;
                    const maxDetour = (s.kind === "same_mob" || s.kind === "same_item") ? 95 : 70;
                    if (detour <= maxDetour && s.saveSec + 25 > detour && s.saveSec > pickupOvSave) pickupOvSave = s.saveSec;
                }
            }
        } else if (it.kind === "objective") {
            for (const s of (prob.env.synergyByObjID.get(it.key) || [])) {
                const pItIdx = prob.itemByNodeKey.get(`pickup:${s.pQID}`);
                if (pItIdx !== undefined && !(mask & (1 << pItIdx)) && executable.includes(pItIdx)) {
                    const pLocIdx = prob.items[pItIdx].locIdx;
                    const detour = prob.travelNoH[curLocIdx][pLocIdx].sec + prob.travelNoH[pLocIdx][it.locIdx].sec - st.walkSec;
                    if (detour <= s.saveSec + 25 && s.saveSec > dfRisk) dfRisk = s.saveSec;
                }
            }
        }

        let holdbackPen = 0;
        if (it.kind === "turnin" && (st.sec > 3.0 || st.mode === "hearth")) {
            for (let k = 0; k < N; k++) {
                if (mask & (1 << k)) continue;
                const w = prob.items[k];
                if (w.kind === "objective" && w.qID !== it.qID) {
                    const wTurnIdx = prob.itemByNodeKey.get(`turnin:${w.qID}`);
                    if (wTurnIdx !== undefined && prob.planarMat[it.locIdx][prob.items[wTurnIdx].locIdx] <= 260) {
                        const tCurW = prob.travelNoH[curLocIdx][w.locIdx].sec;
                        const tWHub = prob.travelNoH[w.locIdx][it.locIdx].sec;
                        const outbound = st.mode === "hearth" ? prob.travelNoH[it.locIdx][w.locIdx].sec : st.sec;
                        const rtSave = outbound + tWHub - tCurW;
                        if (rtSave > 18 && tCurW <= 120) holdbackPen = Math.max(holdbackPen, Math.min(135, rtSave + w.workSec));
                    }
                }
            }
        }

        let newlyUnlocked = 0, unlockSyn = 0;
        if (it.kind === "turnin") {
            const kids = prob.unlocksMap.get(it.qID) || [];
            newlyUnlocked = kids.length;
            for (const kidIdx of kids) {
                const kIt = prob.items[kidIdx];
                if (prob.planarMat[it.locIdx][kIt.locIdx] <= 45) unlockSyn = Math.max(unlockSyn, 12);
                for (const ks of (prob.env.synergyByPickupQID.get(kIt.qID) || [])) {
                    const oIdx = prob.itemByNodeKey.get(ks.oNodeID);
                    if (oIdx !== undefined && !(mask & (1 << oIdx))) unlockSyn = Math.max(unlockSyn, Math.min(60, ks.saveSec));
                }
            }
        }

        const inInitHubSweep = (hasRemInitHubPickup && it.kind === "pickup" && dInit <= hubSweepR && st.sec <= 24) ? 1 : 0;
        const suppressArea = (hasRemInitHubPickup || minLocalHubPickDist <= 140) && dCur > 220;
        const actNearFocus = (!suppressArea && it.kind === "objective" && holdbackPen === 0 && st.sec <= 35 && (dCur <= 155 || st.sec <= 18)) ? 1 : 0;
        const actMidFocus = (!suppressArea && it.kind === "objective" && holdbackPen === 0 && isAct && st.sec <= 60 && (dCur <= 400 || st.sec <= 40)) ? 1 : 0;
        const slotP = freeSlots < 6 ? clamp((6 - freeSlots) / 6, 0, 1) : 0;
        const dLvl = (it.qRec.ql || prob.playerLevel) - prob.playerLevel;
        const xpEff = clamp((it.qRec.xp || (prob.playerLevel * 110)) / baseLevelXP, 0, 2);
        const decayUrg = (dLvl === -5 || (dLvl === -4 && prob.xpPct >= 0.75)) ? 1 : (dLvl === -4 ? 0.5 : 0);

        let hearthBlocked = 0;
        if (st.mode === "hearth") {
            const opp = computeIntraZoneHearthOppPen(prob, mask, curLocIdx, i, executable);
            if (opp.blocked) hearthBlocked = 1;
        }

        const x = new Float64Array(N_MICRO_FEATURES);
        x[0] = clamp(st.sec / 60, 0, 5);
        x[1] = clamp(st.walkSec / 60, 0, 5);
        x[2] = clamp((st.sec - minExecTravel) / 60, 0, 5);
        x[3] = it.kind === "pickup" ? 1 : 0;
        x[4] = it.kind === "objective" ? 1 : 0;
        x[5] = it.kind === "turnin" ? 1 : 0;
        x[6] = st.mode === "hearth" ? 1 : 0;
        x[7] = (st.mode !== "walk" && st.mode !== "hearth") ? 1 : 0;
        x[8] = clamp(it.workSec / 60, 0, 2.5);
        x[9] = clamp(it.progress, 0, 1);
        x[10] = dCur <= 65 ? 1 : 0;
        x[11] = clamp(1 - dCur / 195, 0, 1);
        x[12] = inInitHubSweep;
        x[13] = hasRemInitHubPickup ? clamp(remInitHubPickups / 5, 0, 1) : 0;
        x[14] = clamp(sameHubN / 5, 0, 1);
        x[15] = clamp(pickupOvSave / 60, 0, 1.5);
        x[16] = clamp(dfRisk / 60, 0, 1.5);
        x[17] = clamp(holdbackPen / 60, 0, 2.5);
        x[18] = clamp(newlyUnlocked / 4, 0, 1);
        x[19] = clamp(unlockSyn / 60, 0, 1.5);
        x[20] = actNearFocus;
        x[21] = actMidFocus;
        x[22] = slotP;
        x[23] = xpEff;
        x[24] = decayUrg;
        x[25] = hearthBlocked;
        x[26] = (prob.classUrgentQID && it.qID === prob.classUrgentQID) ? 1 : 0;
        x[27] = hasLocalActiveWork ? 1 : 0;
        featsByCand.set(i, x);
    }
    return featsByCand;
}

// ---------- Whole-World + Multi-Modal Micro Scenario Sampler ----------
function sampleWorldMicroSubproblem(env, oracle, rng, idxSeed) {
    const arch = ARCHETYPES[idxSeed % ARCHETYPES.length];
    const faction = arch.faction;
    const eligibleZones = env.zones.filter((z) =>
        (faction === "Alliance" ? z.allianceQuests : z.hordeQuests) >= 6
        && z.uiMapID !== 1415
        && (arch.raceBit === 4294967296n || z.uiMapID !== 2521));
    const seedZ = eligibleZones[Math.floor(rng() * eligibleZones.length)];
    const zonePool = (env.questsByZone.get(seedZ.uiMapID) || []).filter((q) =>
        (q.f === "Both" || q.f === faction)
        && raceMaskMatches(q.rmBig, arch.raceBit)
        && classMaskMatches(q.cm, arch.classFile)
        && !q.el && q.ob.length <= 2);
    if (zonePool.length < 4) return null;

    // Orchestrator-conditioned Micro sampler: 85% pure intra-chapter (<=1600y), 15% bounded same-continent corridor (<=2200y)
    const isCorridor = (rng() < 0.15);
    const seedQ = zonePool[Math.floor(rng() * zonePool.length)];
    const chosen = [seedQ];
    const chosenSet = new Set([seedQ.qID]);
    const playerLevel = clamp(Math.round((seedZ.minLevel + seedZ.maxLevel) * 0.5 + (rng() * 6 - 3)), 2, 60);

    for (const p of seedQ.pa) {
        const pq = env.questByID.get(p);
        if (pq && (pq.f === "Both" || pq.f === faction) && !pq.el && pq.ob.length <= 2 && !chosenSet.has(p) && chosen.length < 4) {
            chosen.push(pq); chosenSet.add(p);
        }
    }
    for (const c of seedQ.ul) {
        const cq = env.questByID.get(c);
        if (cq && (cq.f === "Both" || cq.f === faction) && !cq.el && cq.ob.length <= 2 && !chosenSet.has(c) && chosen.length < 4) {
            chosen.push(cq); chosenSet.add(c);
        }
    }

    const cands = isCorridor
        ? env.quests.filter((q) =>
            !chosenSet.has(q.qID) && (q.f === "Both" || q.f === faction)
            && raceMaskMatches(q.rmBig, arch.raceBit)
            && classMaskMatches(q.cm, arch.classFile)
            && (arch.raceBit === 4294967296n || (q.z !== 2521 && q.p.i !== 2521 && q.t.i !== 2521))
            && !q.el && q.ob.length <= 2
            && q.p.i === seedQ.p.i
            && oracle.planarYards(q.p, seedQ.p) <= 2200
            && Math.abs(q.ql - playerLevel) <= 5)
        : zonePool.filter((q) => !chosenSet.has(q.qID) && oracle.planarYards(q.p, seedQ.p) <= 1600);

    cands.sort((a, b) => oracle.planarYards(seedQ.p, a.p) - oracle.planarYards(seedQ.p, b.p));
    const slice = cands.slice(0, Math.min(cands.length, 18));
    while (chosen.length < 4 && slice.length > 0) {
        const pick = slice.splice(Math.floor(rng() * slice.length), 1)[0];
        if (!chosenSet.has(pick.qID)) {
            let ok = true;
            for (const pid of pick.pa) {
                const pq = env.questByID.get(pid);
                if (pq && !chosenSet.has(pid) && chosen.length + 1 <= 4 && !pq.el && pq.ob.length <= 2) {
                    chosen.push(pq); chosenSet.add(pid);
                } else if (pq && !chosenSet.has(pid)) ok = false;
            }
            if (ok && chosen.length < 4) { chosen.push(pick); chosenSet.add(pick.qID); }
        }
    }
    if (chosen.length < 2) return null;

    const activeSet = new Set();
    const completedBefore = new Set();
    for (const q of chosen) {
        for (const p of q.pa) if (!chosenSet.has(p)) completedBefore.add(p);
        if (q.pa.every((p) => !chosenSet.has(p) || completedBefore.has(p)) && rng() < 0.50) {
            activeSet.add(q.qID);
        }
    }

    const progressMap = new Map();
    for (const qID of activeSet) {
        const q = env.questByID.get(qID);
        if (q.ob.length > 0 && rng() < 0.65) {
            progressMap.set(q.ob[0].id, clamp(rng() < 0.38 ? (0.80 + rng() * 0.16) : (0.20 + rng() * 0.55), 0.15, 0.96));
        }
    }

    const hearthLoc = (faction === "Alliance" ? seedZ.hearthA : seedZ.hearthH) || seedQ.t;
    let startLoc = seedQ.p;
    let hearthReady = rng() < 0.35;
    if (idxSeed % 5 === 0) {
        let bestFar = seedQ.p, maxD = -1;
        for (const q of chosen) {
            for (const candL of [q.p, q.t, ...(q.ob.map((o) => o.l))]) {
                const d = oracle.planarYards(candL, hearthLoc);
                if (Number.isFinite(d) && d > maxD) { maxD = d; bestFar = candL; }
            }
        }
        startLoc = bestFar;
        hearthReady = true;
    } else if (rng() < 0.38) {
        startLoc = hearthLoc;
    }

    const knownFPs = new Set();
    for (const fn of env.travel.flightNodes) {
        if (!fn.druidOnly && (fn.faction === "Neutral" || fn.faction === faction) && rng() < 0.78) {
            knownFPs.add(String(fn.id));
        }
    }

    return buildMicroSubproblem(env, oracle, {
        quests: chosen, faction, raceBit: arch.raceBit, classFile: arch.classFile, playerLevel, startLoc, hearthLoc, hearthReady,
        knownFPs, activeSet, completedBefore, progressMap,
        freeSlots: rng() < 0.15 ? (1 + Math.floor(rng() * 4)) : (10 + Math.floor(rng() * 22)),
        xpPct: rng(),
        classUrgentQID: rng() < 0.08 ? chosen[0].qID : null,
    });
}

function collectMicroRecords(prob, solver, dest, maxStates = 4) {
    const states = [{ mask: 0, curLocIdx: prob.startLocIdx, hearthAvail: prob.hearthReady }];
    let curMask = 0, curLoc = prob.startLocIdx, curHearth = prob.hearthReady;
    const full = (1 << prob.n) - 1;
    let guard = 0;
    while (curMask !== full && states.length < maxStates && guard < prob.n) {
        guard++;
        const qs = solver.qValues(curMask, curLoc, curHearth);
        if (qs.length <= 1) break;
        qs.sort((a, b) => a.regret - b.regret);
        const best = qs[0];
        curMask |= (1 << best.candIdx);
        curLoc = best.step.nextLocIdx;
        curHearth = best.step.nextHearth;
        if (curMask !== full) states.push({ mask: curMask, curLocIdx: curLoc, hearthAvail: curHearth });
    }
    for (const s of states) {
        const qs = solver.qValues(s.mask, s.curLocIdx, s.hearthAvail);
        if (qs.length < 2) continue;
        const featMap = extractMicroFeatures(prob, s.mask, s.curLocIdx, s.hearthAvail, prob.startLocIdx);
        const cands = [];
        for (const q of qs) {
            const f = featMap.get(q.candIdx);
            if (f) cands.push({ feat: f, regret: Math.min(250, q.regret) });
        }
        if (cands.length >= 2) dest.push({ cands });
    }
}

// ---------- True Node-by-Node Level 1 -> 60 Archetype Campaign Simulator ----------
function simulateWorldCampaign(env, oracle, arch, policyName, macroModel, microModel, noiseScale = 0, seed = 42, goalMode = "leveling") {
    const rng = makeRng(seed);
    const { faction, raceBit, classFile } = arch;
    const fShort = faction === "Alliance" ? "A" : "H";
    const isNeural = policyName === "neural";

    const completedSet = new Set();
    const activeMap = new Map(); // qID -> { q, doneObj: Set, readyToTurnIn: bool }
    const knownFPs = new Set(arch.startFPs || []);
    const discoveredZones = new Set([arch.startZone]);
    const completedDungeons = new Set();
    const repMap = new Map();

    const skills = new Map();
    const skillCaps = new Map();
    for (const sid of (arch.professions || [129])) {
        skills.set(sid, 1);
        skillCaps.set(sid, 75);
    }

    let level = 1;
    let curXP = 0;
    let lastTrainedLevel = 1;
    let classKitTTKMult = 1.0;
    let copper = 0;
    let totalCopperEarned = 0;
    let hasMount40 = false;
    let mount40Level = null;
    let timbermawUnlocked = false;
    let dungeonsRun = 0;
    let dungeonBuffUntilLevel = 0;
    let classQuestsDone = 0;

    let elapsedSec = 0;
    let totalTravelSec = 0;
    let totalWorkSec = 0;
    let hearthCooldownAt = 0;
    let curLoc = { ...arch.startLoc };
    let hearthLoc = { ...arch.startLoc };
    let lastZoneID = arch.startZone;
    let activeChapterZoneID = arch.startZone;
    let activeChapterInst = arch.startLoc.i;
    let trainerStops = 0;
    let vendorStops = 0;
    let objSinceVendor = 0;
    let flightHops = 0;
    let boatZepHops = 0;
    let teleportUses = 0;
    let hearthUses = 0;
    let fpDiscoveredCount = 0;

    // Bracket XP/hr stats [1-10, 10-20, 20-30, 30-40, 40-50, 50-60]
    const bracketXP = [0, 0, 0, 0, 0, 0];
    const bracketSec = [0, 0, 0, 0, 0, 0];

    const discoverNear = (loc, rad = 380) => {
        const fn = oracle.findDiscoverableFPNear(loc, faction, knownFPs, rad);
        if (fn) {
            knownFPs.add(String(fn.id));
            fpDiscoveredCount++;
            return fn;
        }
        return null;
    };
    discoverNear(curLoc, 380);

    const checkAutoMount40 = () => {
        if (!hasMount40 && level >= 40 && copper >= 900000) {
            copper -= 900000;
            hasMount40 = true;
            mount40Level = level;
        }
    };

    const advanceProfessions = (delta = 1) => {
        for (const [sid, rank] of skills.entries()) {
            const cap = skillCaps.get(sid) || 75;
            if (rank < cap) skills.set(sid, Math.min(cap, rank + delta));
        }
    };

    const applyArrivalServices = (loc) => {
        // Class Trainer visit at even levels when near a friendly trainer
        const evenCap = level - (level % 2);
        if (evenCap >= 2 && evenCap > lastTrainedLevel) {
            const trs = (env.classTrainers && env.classTrainers[classFile]) || [];
            for (const tr of trs) {
                if ((tr.faction === "Both" || tr.faction === faction) && tr.loc && oracle.planarYards(loc, tr.loc) <= 580) {
                    const fee = Math.min(copper, evenCap * 65);
                    copper -= fee;
                    lastTrainedLevel = evenCap;
                    trainerStops++;
                    elapsedSec += 25;
                    totalWorkSec += 25;
                    break;
                }
            }
        }
        // Profession Trainers & Books within 580y
        for (const pt of env.professions.trainers || []) {
            if (!skills.has(pt.skillID)) continue;
            if (pt.faction !== "B" && pt.faction !== fShort) continue;
            const curCap = skillCaps.get(pt.skillID) || 75;
            const sk = skills.get(pt.skillID) || 1;
            if (pt.maxCap > curCap && sk >= curCap - 15 && pt.loc && oracle.planarYards(loc, pt.loc) <= 580) {
                skillCaps.set(pt.skillID, pt.maxCap);
                elapsedSec += 15;
                totalWorkSec += 15;
            }
        }
        for (const recp of env.professions.recipes || []) {
            if (!recp.exactCap || !skills.has(recp.skillID)) continue;
            if (recp.faction !== "B" && recp.faction !== fShort) continue;
            const curCap = skillCaps.get(recp.skillID) || 75;
            const sk = skills.get(recp.skillID) || 1;
            if (curCap === recp.exactCap && sk >= recp.minSkill && recp.loc && oracle.planarYards(loc, recp.loc) <= 580) {
                skillCaps.set(recp.skillID, 225);
            }
        }
    };

    const events = [];
    const pushEvent = (zoneID, loc, enterLvl, mode, trSec, wkSec, xpGain, qCount, extra = null) => {
        const zMeta = env.zoneByID.get(zoneID);
        const zName = (zMeta && zMeta.name) || `Zone ${zoneID}`;
        const cont = loc.i === 0 ? "EK" : (loc.i === 1 ? "KAL" : "ISL");
        const brIdx = Math.min(5, Math.floor((Math.max(1, enterLvl) - 1) / 10));
        bracketXP[brIdx] += xpGain;
        bracketSec[brIdx] += trSec + wkSec;
        events.push([
            zoneID, zName, cont, Math.round(loc.wx), Math.round(loc.wy),
            enterLvl, level, mode, qCount, Math.round(xpGain),
            Number((elapsedSec / 3600).toFixed(2)), Math.round(trSec), Math.round(wkSec),
            extra,
        ]);
    };

    const travelCache = new Map();
    let lastCacheSig = "";
    const cachedTravel = (locA, locB, hr) => {
        const curSpd = groundSpeedForState(level, classFile, hasMount40);
        const curEng = skills.get(202) || 0;
        const sig = `${level}|${knownFPs.size}|${curSpd.toFixed(2)}|${hearthLoc.i}:${hearthLoc.wx | 0}:${hearthLoc.wy | 0}|${timbermawUnlocked ? 1 : 0}|${curEng >= 260 ? 1 : 0}`;
        if (sig !== lastCacheSig) { travelCache.clear(); lastCacheSig = sig; }
        else if (travelCache.size > 30000) travelCache.clear();
        const k = `${locA.i}:${Math.round(locA.wx)}:${Math.round(locA.wy)}>${locB.i}:${Math.round(locB.wx)}:${Math.round(locB.wy)}:${hr ? 1 : 0}`;
        const hit = travelCache.get(k);
        if (hit !== undefined) return hit;
        const res = oracle.estimateMultiModalTravel(locA, locB, { faction, raceBit, level, classFile, speed: curSpd, knownFPs, hearthLoc, hearthReady: hr, hasMount40, engSkill: curEng, timbermawUnlocked });
        travelCache.set(k, res);
        return res;
    };
    const clusterTravelFn = (a, b, ctx) => cachedTravel(a, b, Boolean(ctx && ctx.hearthReady));

    const MAX_CLUSTERS = 1400;
    const cooldownClusters = new Map();
    const clusterKeyOf = (c) => `${c.uiMapID}:${Math.round(c.centroid.wx / 200)}:${Math.round(c.centroid.wy / 200)}`;
    let consecutiveNoProgress = 0;

    const runGrindBridge = () => {
        const needXP = Math.max(100, (XP_TO_NEXT[level] || 50000) - curXP);
        const grindSec = Math.round(needXP / Math.max(12, level * 1.15));
        const enterLvl = level;
        elapsedSec += grindSec;
        totalWorkSec += grindSec;
        curXP = 0;
        level++;
        const lootCopper = Math.round(level * 120);
        copper += lootCopper;
        totalCopperEarned += lootCopper;
        checkAutoMount40();
        pushEvent(lastZoneID, curLoc, enterLvl, "walk", 0, grindSec, needXP, 0);
        consecutiveNoProgress = 0;
    };

    for (let step = 0; step < MAX_CLUSTERS && level < 60; step++) {
        checkAutoMount40();
        const hearthReady = elapsedSec >= hearthCooldownAt;
        const activeIDs = new Set(activeMap.keys());
        const freeSlots = Math.max(0, 40 - activeMap.size);
        const engSkill = skills.get(202) || 0;
        const state = {
            faction, raceBit, classFile, level, completedSet,
            activeSet: activeIDs, activeMap, curLoc, hearthLoc, hearthReady, knownFPs, freeSlots,
            repMap, skills, skillCaps, hasMount40, lastTrainedLevel, copper, engSkill,
            timbermawUnlocked, goalMode, completedDungeons,
        };

        // Zephras Isle mainland bridge once starter island quests run low
        let clusters = buildMacroClusters(env, oracle, state, { useInitOverhead: isNeural, travelFn: clusterTravelFn });
        if (curLoc.i === 2521) {
            const islClusters = clusters.filter((c) => c.instanceID === 2521);
            if (islClusters.length === 0 && arch.exitPortalTo) {
                const ep = arch.exitPortalTo;
                elapsedSec += ep.sec;
                totalTravelSec += ep.sec;
                boatZepHops++;
                curLoc = { m: ep.m, i: ep.i, wx: ep.wx, wy: ep.wy, mx: ep.mx, my: ep.my };
                hearthLoc = { ...curLoc };
                discoverNear(curLoc, 450);
                lastZoneID = ep.m;
                activeChapterZoneID = ep.m;
                activeChapterInst = ep.i;
                discoveredZones.add(ep.m);
                pushEvent(ep.m, curLoc, level, "boat", ep.sec, 0, 0, 0);
                clusters = buildMacroClusters(env, oracle, { ...state, curLoc, hearthLoc }, { useInitOverhead: isNeural, travelFn: clusterTravelFn });
            } else if (islClusters.length > 0) {
                clusters = islClusters;
            }
        }
        if (clusters.length === 0) {
            clusters = buildMacroClusters(env, oracle, { ...state, allowStretchLevel: true }, { useInitOverhead: isNeural, travelFn: clusterTravelFn });
        }
        if (clusters.length === 0) {
            // Brief grind bridge if quest eligibility momentarily runs dry between zone brackets
            runGrindBridge();
            continue;
        }

        const freshClusters = clusters.filter((c) => (cooldownClusters.get(clusterKeyOf(c)) || 0) <= step);
        if (freshClusters.length > 0) clusters = freshClusters;

        const speedCluster = groundSpeedForState(level, classFile, hasMount40);
        let chosenCluster = clusters[0];
        if (isNeural) {
            const scored = scoreMacroClustersBellmanDinkelbach(
                clusters, curLoc, lastZoneID, level, speedCluster, goalMode,
                oracle, state, activeChapterZoneID, macroModel, true
            );
            // Symbolic HorizonOrchestrator chapter retention (1.35x same-cont / 1.65x cross-cont + 1.22x commit bonus)
            if (activeChapterZoneID != null) {
                let bestInCh = null;
                for (const e of scored) if (e.c.uiMapID === activeChapterZoneID && e.c.instanceID === activeChapterInst) { bestInCh = e; break; }
                let retained = false;
                if (scored[0].c.uiMapID === activeChapterZoneID && scored[0].c.instanceID === activeChapterInst) retained = true;
                else if (bestInCh && (scored[0].c.classOrTrainerUrgency || 0) < 0.95 && bestInCh.s > 0) {
                    const margin = (scored[0].c.instanceID !== activeChapterInst) ? 1.65 : 1.35;
                    if (scored[0].s < bestInCh.s * margin) retained = true;
                }
                if (retained) {
                    for (const e of scored) if (e.c.uiMapID === activeChapterZoneID && e.c.instanceID === activeChapterInst) e.s *= 1.22;
                    scored.sort((a, b) => b.s - a.s);
                }
            }
            chosenCluster = scored[0].c;

            // Symbolic HorizonOrchestrator mid-transit shield: weave strictly local <=30s turn-ins at waypoint without reversing
            const trStart = chosenCluster.travelObj || cachedTravel(curLoc, chosenCluster.centroid, hearthReady);
            if (trStart.isMultiSegment && trStart.intermediateLoc && trStart.leg1Sec > 0) {
                elapsedSec += trStart.leg1Sec;
                totalTravelSec += trStart.leg1Sec;
                if (trStart.mode === "teleport") teleportUses++;
                curLoc = { ...trStart.intermediateLoc };
                discoverNear(curLoc, 380);
                for (const [, act] of activeMap) {
                    if (act.readyToTurnIn && act.q.t.m === curLoc.m && oracle.planarYards(curLoc, act.q.t) <= 320) {
                        const wS = oracle.planarYards(curLoc, act.q.t) / speedCluster;
                        if (wS <= 30) {
                            elapsedSec += wS + (act.q.tw || 3);
                            totalTravelSec += wS;
                            totalWorkSec += (act.q.tw || 3);
                            activeMap.delete(act.q.qID);
                            completedSet.add(act.q.qID);
                            const comb = computeQuestCombatAndXP(act.q, level);
                            curXP += comb.questXP;
                            const qc = estimateQuestCopper(act.q, level);
                            copper += qc;
                            totalCopperEarned += qc;
                            while (level < 60 && curXP >= XP_TO_NEXT[level]) { curXP -= XP_TO_NEXT[level]; level++; }
                        }
                    }
                }
            }
        } else {
            const scored = scoreMacroClustersBellmanDinkelbach(
                clusters, curLoc, lastZoneID, level, speedCluster, goalMode,
                oracle, state, activeChapterZoneID, null, false
            );
            chosenCluster = scored[0].c;
        }

        activeChapterZoneID = chosenCluster.uiMapID;
        activeChapterInst = chosenCluster.instanceID;

        // Consolidated Dungeon Run Execution
        if (chosenCluster.isDungeonRun) {
            const dng = chosenCluster.dungeon;
            const tr = cachedTravel(curLoc, dng.ent, hearthReady);
            if (tr.mode === "taxi") flightHops++;
            else if (tr.mode === "boat" || tr.mode === "zeppelin" || tr.mode === "tram") boatZepHops++;
            else if (tr.mode === "teleport") teleportUses++;
            else if (tr.mode === "hearth") { hearthUses++; hearthCooldownAt = elapsedSec + 3600; }

            const dWork = chosenCluster.dungeonWorkSec;
            const dXP = chosenCluster.dungeonXP;
            const dCopper = chosenCluster.totalCopper;
            const enterLvl = level;
            elapsedSec += tr.sec + dWork;
            totalTravelSec += tr.sec;
            totalWorkSec += dWork;
            curLoc = { ...dng.ent };
            discoverNear(curLoc, 450);
            applyArrivalServices(curLoc);

            completedDungeons.add(dng.id);
            dungeonsRun++;
            dungeonBuffUntilLevel = Math.max(dungeonBuffUntilLevel, level + 6);
            for (const qm of chosenCluster.dungeonQuests) completedSet.add(qm.id);
            curXP += dXP;
            copper += dCopper;
            totalCopperEarned += dCopper;
            advanceProfessions(4);
            while (level < 60 && curXP >= XP_TO_NEXT[level]) {
                curXP -= XP_TO_NEXT[level];
                level++;
            }
            checkAutoMount40();
            pushEvent(chosenCluster.uiMapID, curLoc, enterLvl, "dungeon", tr.sec, dWork, dXP, chosenCluster.dungeonQuests.length, { dungeon: dng.name });
            lastZoneID = chosenCluster.uiMapID;
            discoveredZones.add(chosenCluster.uiMapID);
            consecutiveNoProgress = 0;
            continue;
        }

        // Expand cluster + nearby ready turnins/active objectives (<=550y) into concrete nodes
        const localNodes = [];
        const localQIDs = new Set();
        let newPickupsAdded = 0;
        const clusterQSet = new Set(chosenCluster.quests.map((q) => q.qID));
        const addQuestLocalNodes = (q) => {
            if (localQIDs.has(q.qID) || completedSet.has(q.qID)) return;
            const isAct = activeMap.has(q.qID);
            if (!isAct && newPickupsAdded >= freeSlots) return;
            if (!isAct) newPickupsAdded++;
            localQIDs.add(q.qID);
            if (!isAct) {
                localNodes.push({ key: `pickup:${q.qID}`, kind: "pickup", qID: q.qID, loc: q.p, workSec: q.pw || 3, qRec: q });
            }
            const actObj = activeMap.get(q.qID);
            for (const ob of q.ob) {
                if (!actObj || !actObj.doneObj.has(ob.id)) {
                    localNodes.push({ key: ob.id, kind: "objective", qID: q.qID, loc: ob.l, workSec: ob.w || 40, qRec: q });
                }
            }
            const tDist = oracle.planarYards(chosenCluster.centroid, q.t);
            const forceTurnin = actObj && actObj.readyToTurnIn && clusterQSet.has(q.qID);
            if (forceTurnin || ((tDist <= 950 || q.t.m === chosenCluster.uiMapID) && q.t.i === chosenCluster.instanceID)) {
                localNodes.push({ key: `turnin:${q.qID}`, kind: "turnin", qID: q.qID, loc: q.t, workSec: q.tw || 3, qRec: q });
            }
        };
        for (const q of chosenCluster.quests) addQuestLocalNodes(q);
        for (const [, act] of activeMap) {
            const targetL = act.readyToTurnIn ? act.q.t : (act.q.ob.find((o) => !act.doneObj.has(o.id))?.l || act.q.t);
            if (oracle.planarYards(chosenCluster.centroid, targetL) <= 550) {
                addQuestLocalNodes(act.q);
            }
        }
        if (localNodes.length === 0) {
            cooldownClusters.set(clusterKeyOf(chosenCluster), step + 12);
            consecutiveNoProgress++;
            if (consecutiveNoProgress >= 12) runGrindBridge();
            continue;
        }

        const zMeta = env.zoneByID.get(chosenCluster.uiMapID);
        if (chosenCluster.uiMapID !== lastZoneID && zMeta && zMeta.questCount >= 10) {
            const zInn = faction === "Alliance" ? zMeta.hearthA : zMeta.hearthH;
            if (zInn && oracle.planarYards(chosenCluster.centroid, zInn) <= 1600) hearthLoc = zInn;
        }

        // Step node-by-node through localNodes using Micro policy (Neural vs Classic)
        const doneLocal = new Set();
        let clusterTravel = 0, clusterWork = 0, clusterXP = 0, completedInCluster = 0;
        let primaryMode = chosenCluster.travelMode;
        const enterLevel = level;
        const speed = groundSpeedForState(level, classFile, hasMount40);
        const zm = env.zoneMobLevels[String(chosenCluster.uiMapID)];
        const aggroMult = (zm && zm.min > level + 1) ? (1.0 + 0.25 * (zm.min - level)) : 1.0;

        // Domain combat efficiency multipliers (untrained even levels, class quest gear, First Aid, dungeon blue loot)
        const untrainedPairs = Math.max(0, Math.floor((level - lastTrainedLevel) / 2));
        const trainPenalty = 1.0 + Math.min(0.22, untrainedPairs * 0.055);
        const faSkill = skills.get(129) || 0;
        const firstAidMult = faSkill >= 225 ? 0.89 : (faSkill >= 150 ? 0.94 : 1.0);
        const gearMult = level <= dungeonBuffUntilLevel ? 0.95 : 1.0;
        const domainWorkMult = classKitTTKMult * trainPenalty * firstAidMult * gearMult;

        const isNodeReady = (n) => {
            if (doneLocal.has(n.key)) return false;
            if (n.kind === "pickup") {
                return n.qRec.pa.every((pid) => completedSet.has(pid));
            }
            if (n.kind === "objective") return activeMap.has(n.qID);
            if (n.kind === "turnin") {
                const act = activeMap.get(n.qID);
                return act && n.qRec.ob.every((o) => act.doneObj.has(o.id));
            }
            return false;
        };

        let microGuard = 0;
        const maxMicroPerCluster = localNodes.length + 4;
        while (microGuard++ < maxMicroPerCluster) {
            const ready = localNodes.filter(isNodeReady);
            if (ready.length === 0) break;

            let chosenN = ready[0];
            if (isNeural && ready.length > 1) {
                const hearthAvailNow = elapsedSec >= hearthCooldownAt;
                const remLocal = localNodes.filter((n) => !doneLocal.has(n.key));
                const readySorted = [...ready].sort((a, b) => oracle.planarYards(curLoc, a.loc) - oracle.planarYards(curLoc, b.loc));
                chosenN = readySorted[0];
                const winNodes = readySorted.slice(0, 12);
                if (winNodes.length < 12) {
                    const extra = remLocal.filter((n) => !winNodes.includes(n))
                        .sort((a, b) => oracle.planarYards(curLoc, a.loc) - oracle.planarYards(curLoc, b.loc));
                    for (const en of extra) { if (winNodes.length >= 12) break; winNodes.push(en); }
                }
                const locs = [];
                const lMap = new Map();
                const intern = (l) => {
                    const lk = `${l.i}:${l.wx.toFixed(1)}:${l.wy.toFixed(1)}`;
                    if (!lMap.has(lk)) { lMap.set(lk, locs.length); locs.push(l); }
                    return lMap.get(lk);
                };
                const startLocIdx = intern(curLoc);
                const hearthLocIdx = intern(hearthLoc);
                const items = winNodes.map((n, wi) => ({
                    idx: wi, key: n.key, kind: n.kind, qID: n.qID, loc: n.loc, locIdx: intern(n.loc),
                    workSec: n.workSec, progress: 0, qRec: n.qRec, prereqBits: 0,
                }));
                const itemByNodeKey = new Map(items.map((it) => [it.key, it.idx]));
                const readyKeys = new Set(ready.map((r) => r.key));
                for (const it of items) {
                    if (!readyKeys.has(it.key)) {
                        let pre = 0;
                        const pWi = itemByNodeKey.get(`pickup:${it.qID}`);
                        if (it.kind === "objective" && pWi !== undefined) pre |= (1 << pWi);
                        else if (it.kind === "turnin") {
                            if (pWi !== undefined) pre |= (1 << pWi);
                            for (const o of it.qRec.ob) {
                                const oWi = itemByNodeKey.get(o.id);
                                if (oWi !== undefined) pre |= (1 << oWi);
                            }
                        }
                        it.prereqBits = pre || (1 << 29);
                    }
                }
                const nL = locs.length;
                const travelNoH = Array.from({ length: nL }, (_, i) => Array.from({ length: nL }, (__, j) =>
                    i === j ? { sec: 0, walkSec: 0, mode: "walk" } : cachedTravel(locs[i], locs[j], false)));
                const travelWithH = hearthAvailNow
                    ? Array.from({ length: nL }, (_, i) => Array.from({ length: nL }, (__, j) =>
                        i === j ? { sec: 0, walkSec: 0, mode: "walk" } : cachedTravel(locs[i], locs[j], true)))
                    : travelNoH;
                const planarMat = Array.from({ length: nL }, (_, i) => Float64Array.from({ length: nL }, (__, j) => {
                    const pd = oracle.planarYards(locs[i], locs[j]);
                    return Number.isFinite(pd) ? pd : 6000;
                }));
                const unlocksMap = new Map();
                for (const it of items) {
                    if (!unlocksMap.has(it.qID)) {
                        const kids = [];
                        for (const kt of items) if (kt.kind === "pickup" && kt.qRec.pa.includes(it.qID)) kids.push(kt.idx);
                        unlocksMap.set(it.qID, kids);
                    }
                }
                const urgentCq = winNodes.find((n) => n.qRec.cq && (n.qRec.cq.t === "critical" || n.qRec.cq.t === "recommended"));
                const subProb = {
                    env, items, itemByNodeKey, n: items.length, qSet: new Set(winNodes.map((n) => n.qID)),
                    activeSet: new Set(activeMap.keys()), completedBefore: completedSet,
                    locs, startLocIdx, hearthLocIdx, hearthReady: hearthAvailNow,
                    freeSlots: Math.max(0, 40 - activeMap.size), playerLevel: level,
                    xpPct: curXP / Math.max(1, XP_TO_NEXT[level] || 1000),
                    classUrgentQID: urgentCq ? urgentCq.qID : null, unlocksMap,
                    travelNoH, travelWithH, planarMat,
                };
                const feats = extractMicroFeatures(subProb, 0, startLocIdx, hearthAvailNow, startLocIdx);
                let bestSc = Infinity, bestKey = chosenN.key;
                for (const [ci, f] of feats.entries()) {
                    const it = subProb.items[ci];
                    if (readyKeys.has(it.key)) {
                        let sc = forwardGeneric(microModel, f);
                        if (hearthAvailNow && subProb.travelWithH[startLocIdx][it.locIdx].mode === "hearth") {
                            const opp = computeIntraZoneHearthOppPen(subProb, 0, startLocIdx, ci, null);
                            if (opp.blocked) sc += opp.pen;
                        }
                        if (sc < bestSc) { bestSc = sc; bestKey = it.key; }
                    }
                }
                chosenN = ready.find((r) => r.key === bestKey) || chosenN;
            } else if (!isNeural && ready.length > 1) {
                let bestSc = Infinity;
                for (const r of ready) {
                    const pDist = oracle.planarYards(curLoc, r.loc);
                    const sc = (Number.isFinite(pDist) ? pDist / speed : 900) + (r.kind === "turnin" ? -5 : 0);
                    if (sc < bestSc) { bestSc = sc; chosenN = r; }
                }
            }

            const tr = cachedTravel(curLoc, chosenN.loc, elapsedSec >= hearthCooldownAt);
            if (tr.mode === "taxi") flightHops++;
            else if (tr.mode === "boat" || tr.mode === "zeppelin" || tr.mode === "tram") boatZepHops++;
            else if (tr.mode === "teleport") teleportUses++;
            else if (tr.mode === "hearth") {
                hearthUses++;
                hearthCooldownAt = elapsedSec + 3600;
            }
            if (tr.mode !== "walk" && primaryMode === "walk") primaryMode = tr.mode;

            let stepW = chosenN.workSec;
            const comb = computeQuestCombatAndXP(chosenN.qRec, level);
            if (chosenN.kind === "objective") {
                const noise = noiseScale > 0 ? (1 + (rng() * 2 - 1) * noiseScale) : 1.0;
                stepW = stepW * comb.ttkMult * aggroMult * domainWorkMult * noise;
                for (const s of (env.synergyByObjID.get(chosenN.key) || [])) {
                    if (activeMap.has(s.pQID) && s.pQID !== chosenN.qID) {
                        stepW = Math.max(5, stepW - 0.45 * s.saveSec);
                        break;
                    }
                }
            }

            elapsedSec += tr.sec + stepW;
            totalTravelSec += tr.sec;
            totalWorkSec += stepW;
            clusterTravel += tr.sec;
            clusterWork += stepW;

            doneLocal.add(chosenN.key);
            curLoc = { ...chosenN.loc };
            discoverNear(curLoc, 380);
            applyArrivalServices(curLoc);

            if (chosenN.kind === "pickup") {
                activeMap.set(chosenN.qID, { q: chosenN.qRec, doneObj: new Set(), readyToTurnIn: chosenN.qRec.ob.length === 0 });
            } else if (chosenN.kind === "objective") {
                const act = activeMap.get(chosenN.qID);
                if (act) {
                    act.doneObj.add(chosenN.key);
                    if (chosenN.qRec.ob.every((o) => act.doneObj.has(o.id))) act.readyToTurnIn = true;
                }
                const objXP = Math.round((45 + level * 5) * 6.5 * comb.xpDecay);
                curXP += objXP;
                clusterXP += objXP;
                const lootC = Math.round(level * 45 + (chosenN.qRec.ql || level) * 18);
                copper += lootC;
                totalCopperEarned += lootC;
                advanceProfessions(2);
                objSinceVendor++;
                if (objSinceVendor >= 18) {
                    objSinceVendor = 0;
                    vendorStops++;
                    const vendorLoot = Math.round(1200 + level * 320);
                    copper += vendorLoot;
                    totalCopperEarned += vendorLoot;
                    elapsedSec += 30;
                    totalWorkSec += 30;
                    clusterWork += 30;
                }
            } else if (chosenN.kind === "turnin") {
                activeMap.delete(chosenN.qID);
                completedSet.add(chosenN.qID);
                completedInCluster++;
                curXP += comb.questXP;
                clusterXP += comb.questXP;
                const qCopper = estimateQuestCopper(chosenN.qRec, level);
                copper += qCopper;
                totalCopperEarned += qCopper;
                for (const rp of (chosenN.qRec.rep || [])) {
                    const nextR = (repMap.get(rp.f) || 0) + (rp.a || 0);
                    repMap.set(rp.f, nextR);
                    if (rp.f === 576 && nextR >= 3000) timbermawUnlocked = true;
                }
                if (chosenN.qRec.cq) {
                    classQuestsDone++;
                    if (chosenN.qRec.cq.t === "critical" || chosenN.qRec.cq.t === "recommended") {
                        classKitTTKMult = Math.max(0.82, classKitTTKMult * 0.93);
                    }
                    if (level >= 40 && (classFile === "PALADIN" || classFile === "WARLOCK") && !hasMount40) {
                        hasMount40 = true;
                        mount40Level = level;
                    }
                }
                if (chosenN.qRec.pq && chosenN.qRec.pq.t === "major" && skills.has(chosenN.qRec.pq.sid)) {
                    skillCaps.set(chosenN.qRec.pq.sid, 300);
                }
            }

            while (level < 60 && curXP >= XP_TO_NEXT[level]) {
                curXP -= XP_TO_NEXT[level];
                level++;
            }
            checkAutoMount40();
            if (level >= 60) break;
        }

        if (doneLocal.size === 0) {
            cooldownClusters.set(clusterKeyOf(chosenCluster), step + 12);
            consecutiveNoProgress++;
            if (consecutiveNoProgress >= 12) runGrindBridge();
            continue;
        }
        consecutiveNoProgress = 0;
        if (clusterXP > 0 || completedInCluster > 0 || chosenCluster.uiMapID !== lastZoneID) {
            pushEvent(chosenCluster.uiMapID, curLoc, enterLevel, primaryMode, clusterTravel, clusterWork, clusterXP, completedInCluster);
        }
        lastZoneID = chosenCluster.uiMapID;
        discoveredZones.add(chosenCluster.uiMapID);
    }

    // Compact consecutive events in same zone & mode for crisp dashboard rendering
    const timeline = [];
    for (const ev of events) {
        const last = timeline[timeline.length - 1];
        if (last && last[0] === ev[0] && last[7] === ev[7] && ev[6] - last[5] <= 2 && last[7] !== "dungeon") {
            last[6] = ev[6];
            last[8] += ev[8];
            last[9] += ev[9];
            last[10] = ev[10];
            last[11] += ev[11];
            last[12] += ev[12];
        } else {
            timeline.push([...ev]);
        }
    }

    const bracketStats = bracketXP.map((xp, idx) => ({
        bracket: `${idx * 10 + 1}-${idx * 10 + 10}`,
        xpHr: bracketSec[idx] > 60 ? Math.round(xp / (bracketSec[idx] / 3600)) : 0,
        hours: Number((bracketSec[idx] / 3600).toFixed(2)),
    }));
    let profMaxSkill = 0;
    for (const sk of skills.values()) if (sk > profMaxSkill) profMaxSkill = sk;

    return {
        id: arch.id,
        label: arch.label,
        faction,
        classFile,
        policy: policyName,
        goalMode,
        finalLevel: level,
        questsCompleted: completedSet.size,
        zonesVisited: discoveredZones.size,
        totalHours: Number((elapsedSec / 3600).toFixed(2)),
        travelHours: Number((totalTravelSec / 3600).toFixed(2)),
        workHours: Number((totalWorkSec / 3600).toFixed(2)),
        avgXPHr: Math.round(events.reduce((a, e) => a + e[9], 0) / Math.max(0.1, elapsedSec / 3600)),
        goldEarned: Number((totalCopperEarned / 10000).toFixed(1)),
        goldPerHr: Number(((totalCopperEarned / 10000) / Math.max(0.1, elapsedSec / 3600)).toFixed(2)),
        mount40Level: mount40Level || (hasMount40 ? 40 : null),
        profMaxSkill,
        dungeonsRun,
        classQuestsDone,
        repUnlocked: timbermawUnlocked ? 1 : 0,
        flightHops,
        boatZepHops,
        teleportUses,
        hearthUses,
        fpDiscovered: fpDiscoveredCount,
        vendorStops,
        trainerStops,
        bracketStats,
        timeline,
    };
}

// ---------- Single-Zone Micro Route Benchmark (14 Zones Across Levels 1-60) ----------
function simulateFullZoneMicroBenchmark(env, oracle, zMeta, policyName, microModel) {
    const faction = zMeta.allianceQuests >= zMeta.hordeQuests ? "Alliance" : "Horde";
    const pool = (env.questsByZone.get(zMeta.uiMapID) || []).filter((q) =>
        (q.f === "Both" || q.f === faction) && !q.el && q.ob.length <= 2
        && q.p.i === zMeta.instanceID && q.t.i === zMeta.instanceID
        && q.ob.every((o) => o.l.i === zMeta.instanceID));
    const seedLoc = (faction === "Alliance" ? zMeta.hearthA : zMeta.hearthH) || (pool[0] && pool[0].p);
    if (!seedLoc || pool.length < 4) return null;

    const ranked = [...pool].sort((a, b) => oracle.planarYards(seedLoc, a.p) - oracle.planarYards(seedLoc, b.p));
    const chosenQ = [];
    const chosenSet = new Set();
    for (const q of ranked) {
        if (chosenQ.length >= 10) break;
        if (q.pa.every((p) => chosenSet.has(p) || !env.questByID.has(p) || env.questByID.get(p).z !== zMeta.uiMapID)) {
            chosenQ.push(q);
            chosenSet.add(q.qID);
        }
    }
    if (chosenQ.length < 4) return null;

    const level = clamp(Math.round((zMeta.minLevel + zMeta.maxLevel) * 0.5), 1, 60);
    const speed = groundSpeedForState(level, "WARRIOR");
    const activeSet = new Set([chosenQ[0].qID]);
    const allNodes = [];
    const nodeByKey = new Map();
    for (const q of chosenQ) {
        if (!activeSet.has(q.qID)) {
            const key = `pickup:${q.qID}`;
            nodeByKey.set(key, allNodes.length);
            allNodes.push({ idx: allNodes.length, key, kind: "pickup", qID: q.qID, loc: q.p, workSec: q.pw || 3, qRec: q });
        }
        for (const ob of q.ob.slice(0, 2)) {
            nodeByKey.set(ob.id, allNodes.length);
            allNodes.push({ idx: allNodes.length, key: ob.id, kind: "objective", qID: q.qID, loc: ob.l, workSec: ob.w || 40, qRec: q });
        }
        const tKey = `turnin:${q.qID}`;
        nodeByKey.set(tKey, allNodes.length);
        allNodes.push({ idx: allNodes.length, key: tKey, kind: "turnin", qID: q.qID, loc: q.t, workSec: q.tw || 3, qRec: q });
    }

    const doneIdx = new Set();
    const simAct = new Set(activeSet);
    let curLoc = seedLoc;
    let cumTravel = 0, cumWork = 0, cumDist = 0, dfSaved = 0;
    const steps = [];

    const isExec = (n) => {
        if (doneIdx.has(n.idx)) return false;
        if (n.kind === "pickup") return n.qRec.pa.every((p) => !chosenSet.has(p) || doneIdx.has(nodeByKey.get(`turnin:${p}`)));
        if (n.kind === "objective") return simAct.has(n.qID);
        if (n.kind === "turnin") return simAct.has(n.qID) && n.qRec.ob.slice(0, 2).every((o) => doneIdx.has(nodeByKey.get(o.id)));
        return false;
    };

    const locsCache = new Map();
    const getSec = (a, b) => {
        const k = `${a.wx.toFixed(0)}:${a.wy.toFixed(0)}|${b.wx.toFixed(0)}:${b.wy.toFixed(0)}`;
        if (locsCache.has(k)) return locsCache.get(k);
        const s = oracle.estimateMultiModalTravel(a, b, { faction, level, speed }).sec;
        locsCache.set(k, s);
        return s;
    };

    const buildWindowProb = (winNodes) => {
        const locs = [curLoc, seedLoc];
        const lMap = new Map();
        const intern = (l) => {
            const lk = `${l.i}:${l.wx.toFixed(1)}:${l.wy.toFixed(1)}`;
            if (!lMap.has(lk)) { lMap.set(lk, locs.length); locs.push(l); }
            return lMap.get(lk);
        };
        const startLocIdx = intern(curLoc);
        const hearthLocIdx = intern(seedLoc);
        const items = winNodes.map((n, wi) => ({
            idx: wi, key: n.key, kind: n.kind, qID: n.qID, loc: n.loc, locIdx: intern(n.loc),
            workSec: n.workSec, progress: 0, qRec: n.qRec, prereqBits: 0,
        }));
        const itemByNodeKey = new Map(items.map((it) => [it.key, it.idx]));
        for (const it of items) {
            let pre = 0;
            const pWi = itemByNodeKey.get(`pickup:${it.qID}`);
            if (it.kind === "objective" && pWi !== undefined) pre |= (1 << pWi);
            else if (it.kind === "turnin") {
                if (pWi !== undefined) pre |= (1 << pWi);
                for (const o of it.qRec.ob.slice(0, 2)) {
                    const oWi = itemByNodeKey.get(o.id);
                    if (oWi !== undefined) pre |= (1 << oWi);
                }
            }
            it.prereqBits = pre;
        }
        const nL = locs.length;
        const travelNoH = Array.from({ length: nL }, (_, i) => Array.from({ length: nL }, (__, j) => {
            if (i === j) return { sec: 0, walkSec: 0, mode: "walk" };
            const s = getSec(locs[i], locs[j]);
            return { sec: s, walkSec: s, mode: "walk" };
        }));
        const planarMat = Array.from({ length: nL }, (_, i) => Float64Array.from({ length: nL }, (__, j) => {
            const pd = oracle.planarYards(locs[i], locs[j]);
            return Number.isFinite(pd) ? pd : 6000;
        }));
        const unlocksMap = new Map(items.map((it) => [it.qID, []]));
        return {
            env, items, itemByNodeKey, n: items.length, qSet: chosenSet, activeSet: simAct,
            completedBefore: new Set(), locs, startLocIdx, hearthLocIdx, hearthReady: false,
            freeSlots: 24, playerLevel: level, xpPct: 0.25, classUrgentQID: null, unlocksMap,
            travelNoH, travelWithH: travelNoH, planarMat,
        };
    };

    while (steps.length < allNodes.length) {
        const execList = allNodes.filter(isExec);
        if (execList.length === 0) break;
        let chosen = execList[0];

        if (policyName === "neural_beam" || policyName === "neural_greedy") {
            const win = [...execList].slice(0, 11);
            const rem = allNodes.filter((n) => !doneIdx.has(n.idx) && !win.includes(n));
            rem.sort((a, b) => getSec(curLoc, a.loc) - getSec(curLoc, b.loc));
            for (const c of rem) { if (win.length >= 11) break; win.push(c); }
            const subProb = buildWindowProb(win);
            const feats = extractMicroFeatures(subProb, 0, subProb.startLocIdx, false, subProb.startLocIdx);
            let bestSc = Infinity, bestKey = execList[0].key;
            for (const [ci, f] of feats.entries()) {
                const it = subProb.items[ci];
                if (execList.some((e) => e.key === it.key)) {
                    const sc = forwardGeneric(microModel, f);
                    if (sc < bestSc) { bestSc = sc; bestKey = it.key; }
                }
            }
            chosen = execList.find((e) => e.key === bestKey) || execList[0];
        } else if (policyName === "classic_heuristic") {
            let bestSc = Infinity;
            const hasHub = execList.some((c) => c.kind === "pickup" && oracle.planarYards(curLoc, c.loc) <= 195);
            for (const c of execList) {
                const t = getSec(curLoc, c.loc);
                const d = oracle.planarYards(curLoc, c.loc);
                let sc = t + (c.kind === "turnin" ? -14 : (c.kind === "pickup" && t <= 12 ? -4 : 0));
                if (hasHub && c.kind === "pickup" && d <= 195) sc += -20 + 0.05 * d;
                if (c.kind === "pickup") {
                    let maxS = 0;
                    for (const s of (env.synergyByPickupQID.get(c.qID) || [])) if (s.saveSec > maxS) maxS = s.saveSec;
                    sc -= Math.min(60, maxS);
                }
                if (sc < bestSc) { bestSc = sc; chosen = c; }
            }
        } else if (policyName === "teacher_windowed") {
            const slice = [...execList].slice(0, 10);
            const subProb = buildWindowProb(slice);
            const solver = solveExactHeldKarpDP(subProb);
            const qs = solver.qValues(0, subProb.startLocIdx, false);
            qs.sort((a, b) => a.qVal - b.qVal);
            if (qs.length > 0) chosen = execList.find((e) => e.key === subProb.items[qs[0].candIdx].key) || execList[0];
        }

        const stepSec = getSec(curLoc, chosen.loc);
        const stepYds = oracle.planarYards(curLoc, chosen.loc);
        let effW = chosen.workSec;
        if (chosen.kind === "objective") {
            for (const s of (env.synergyByObjID.get(chosen.key) || [])) {
                if (simAct.has(s.pQID) && s.pQID !== chosen.qID) {
                    const save = 0.45 * s.saveSec;
                    effW = Math.max(4, effW - save);
                    dfSaved += save;
                    break;
                }
            }
        }
        cumTravel += stepSec;
        cumWork += effW;
        cumDist += stepYds;
        if (chosen.kind === "pickup") simAct.add(chosen.qID);
        else if (chosen.kind === "turnin") simAct.delete(chosen.qID);
        doneIdx.add(chosen.idx);
        curLoc = chosen.loc;
        steps.push({
            id: chosen.key, kind: chosen.kind, qID: chosen.qID, name: chosen.qRec.name,
            x: chosen.loc.mx, y: chosen.loc.my,
            cumTravelSec: Number(cumTravel.toFixed(1)),
            cumTotalSec: Number((cumTravel + cumWork).toFixed(1)),
            cumYards: Math.round(cumDist),
        });
    }

    if (policyName === "neural_beam" && steps.length >= 4) {
        const nodeByKeyAll = new Map(allNodes.map((n) => [n.key, n]));
        for (let pass = 0; pass < 2; pass++) {
            let imp = false;
            const lim = Math.min(steps.length, 16);
            const isValidPref = (seq) => {
                const seenP = new Set(), seenO = new Set(), stAct = new Set(activeSet);
                for (const s of seq) {
                    const n = nodeByKeyAll.get(s.id);
                    if (n.kind === "pickup") seenP.add(n.qID);
                    else if (n.kind === "objective") { if (!stAct.has(n.qID) && !seenP.has(n.qID)) return false; seenO.add(n.key); }
                    else if (n.kind === "turnin") {
                        if (!stAct.has(n.qID) && !seenP.has(n.qID)) return false;
                        if (!n.qRec.ob.slice(0, 2).every((o) => seenO.has(o.id))) return false;
                    }
                }
                return true;
            };
            const evalSeq = (seq) => {
                let cL = seedLoc, ts = 0;
                for (const s of seq) { const n = nodeByKeyAll.get(s.id); ts += getSec(cL, n.loc); cL = n.loc; }
                return ts;
            };
            let bestT = evalSeq(steps.slice(0, lim));
            for (let i = 0; i < lim - 1; i++) {
                for (let j = i + 1; j < lim; j++) {
                    const cand = steps.slice(0, lim);
                    const seg = cand.slice(i, j + 1).reverse();
                    cand.splice(i, j - i + 1, ...seg);
                    if (isValidPref(cand)) {
                        const ct = evalSeq(cand);
                        if (ct < bestT - 3.0) { for (let k = 0; k < lim; k++) steps[k] = cand[k]; bestT = ct; imp = true; }
                    }
                }
            }
            if (!imp) break;
        }
        const nodeByKeyAll2 = new Map(allNodes.map((n) => [n.key, n]));
        let cL = seedLoc, tC = 0, wC = 0, dC = 0;
        const lAct = new Set(activeSet);
        dfSaved = 0;
        for (const s of steps) {
            const n = nodeByKeyAll2.get(s.id);
            tC += getSec(cL, n.loc);
            dC += oracle.planarYards(cL, n.loc);
            let ew = n.workSec;
            if (n.kind === "objective") {
                for (const syn of (env.synergyByObjID.get(n.key) || [])) {
                    if (lAct.has(syn.pQID) && syn.pQID !== n.qID) {
                        const sv = 0.45 * syn.saveSec; ew = Math.max(4, ew - sv); dfSaved += sv; break;
                    }
                }
            } else if (n.kind === "pickup") lAct.add(n.qID);
            else if (n.kind === "turnin") lAct.delete(n.qID);
            wC += ew;
            cL = n.loc;
            s.cumTravelSec = Number(tC.toFixed(1));
            s.cumTotalSec = Number((tC + wC).toFixed(1));
            s.cumYards = Math.round(dC);
        }
        cumTravel = tC; cumWork = wC; cumDist = dC;
    }

    return {
        policy: policyName, stepCount: steps.length,
        travelSec: Number(cumTravel.toFixed(1)),
        workSec: Number(cumWork.toFixed(1)),
        totalSec: Number((cumTravel + cumWork).toFixed(1)),
        totalYards: Math.round(cumDist),
        doubleFarmSavedSec: Number(dfSaved.toFixed(1)),
        steps,
    };
}

function computeFeatureImportances(model, valRecords, featNames) {
    const nFeat = model.nFeat;
    const sampleN = Math.min(350, valRecords.length);
    const out = [];
    for (let fi = 0; fi < nFeat; fi++) {
        let sumAbs = 0, regretDelta = 0;
        for (let si = 0; si < sampleN; si++) {
            const st = valRecords[si];
            let bScore = Infinity, bIdx = 0, pScore = Infinity, pIdx = 0;
            const altVal = valRecords[(si + 17) % valRecords.length].cands[0].feat[fi];
            for (let k = 0; k < st.cands.length; k++) {
                const f = st.cands[k].feat;
                const sc0 = forwardGeneric(model, f);
                if (sc0 < bScore) { bScore = sc0; bIdx = k; }
                const orig = f[fi];
                f[fi] = altVal;
                const sc1 = forwardGeneric(model, f);
                f[fi] = orig;
                if (sc1 < pScore) { pScore = sc1; pIdx = k; }
            }
            regretDelta += Math.max(0, st.cands[pIdx].regret - st.cands[bIdx].regret);
            sumAbs += Math.abs(model.params.wLin[fi] * st.cands[0].feat[fi]);
        }
        out.push({
            index: fi + 1,
            name: featNames[fi],
            wLin: Number(model.params.wLin[fi].toFixed(3)),
            permRegretSec: Number((regretDelta / Math.max(1, sampleN)).toFixed(3)),
            linMag: Number((sumAbs / Math.max(1, sampleN)).toFixed(3)),
        });
    }
    out.sort((a, b) => (b.permRegretSec * 10 + b.linMag) - (a.permRegretSec * 10 + a.linMag));
    return out;
}

function packParams(model) {
    const p = model.params;
    const keys = model.h2Dim > 0 ? ["wLin", "W1", "b1", "W2", "b2", "W3", "b3"] : ["wLin", "W1", "b1", "W2", "b2"];
    let total = 0;
    for (const k of keys) total += p[k].length;
    const out = new Float64Array(total);
    let off = 0;
    for (const k of keys) {
        out.set(p[k], off);
        off += p[k].length;
    }
    return out;
}

function unpackParams(model, flat) {
    const p = model.params;
    const keys = model.h2Dim > 0 ? ["wLin", "W1", "b1", "W2", "b2", "W3", "b3"] : ["wLin", "W1", "b1", "W2", "b2"];
    let off = 0;
    for (const k of keys) {
        p[k].set(flat.subarray(off, off + p[k].length));
        off += p[k].length;
    }
}

function writeLuaWeights(microModel, microSummary, macroModel, macroSummary, env, esSummary = null, outPath = WEIGHTS_OUT) {
    const round6 = (v) => Number(v.toFixed(6));
    const fmtArr = (arr) => {
        const parts = [];
        for (let i = 0; i < arr.length; i++) parts.push(String(round6(arr[i])));
        return `{ ${parts.join(", ")} }`;
    };
    const p = microModel.params;
    const mp = macroModel.params;
    const lines = [
        "-- Auto-generated by tools/ml/train_neural_solver.mjs (v5 Co-Trained 2-Tier Neuro-Symbolic HRL) — do not hand-edit.",
        "-- Whole-World Hierarchical Neural Scorer: Micro (28->32->16->1) + Option-Critic Macro Cluster (26->32->16->1).",
        "local _, CR = ...",
        "CR = CR or _G.ChronoRoute",
        "",
        "CR.ModelWeights = {",
        `    version = 5,`,
        `    nFeatures = ${N_MICRO_FEATURES},`,
        `    h1Dim = ${MICRO_H1},`,
        `    h2Dim = ${MICRO_H2},`,
        `    trainedAt = ${JSON.stringify(new Date().toISOString())},`,
        `    worldCoverage = { zones = ${env.zones.length}, quests = ${env.quests.length}, synergies = ${env.synergies.length}, dungeons = ${(env.dungeons || []).length}, archetypes = ${ARCHETYPES.length}, factions = { "Alliance", "Horde" }, levelMin = 1, levelMax = 60 },`,
        `    metrics = { top1Acc = ${microSummary.top1Acc}, nearOptimalAcc = ${microSummary.nearOptimalAcc}, meanRegretSec = ${microSummary.meanRegretSec}, valStates = ${microSummary.states} },`,
        `    featureNames = { ${MICRO_FEATURE_NAMES.map((n) => JSON.stringify(n)).join(", ")} },`,
        `    wLin = ${fmtArr(p.wLin)},`,
        `    W1 = ${fmtArr(p.W1)},`,
        `    b1 = ${fmtArr(p.b1)},`,
        `    W2 = ${fmtArr(p.W2)},`,
        `    b2 = ${fmtArr(p.b2)},`,
        `    W3 = ${fmtArr(p.W3)},`,
        `    b3 = ${round6(p.b3[0])},`,
        `    macro = {`,
        `        nFeatures = ${N_MACRO_FEATURES},`,
        `        h1Dim = ${MACRO_H1},`,
        `        h2Dim = ${MACRO_H2},`,
        `        metrics = { top1Acc = ${macroSummary.top1Acc}, nearOptimalAcc = ${macroSummary.nearOptimalAcc}, meanRegretSec = ${macroSummary.meanRegretSec}, valStates = ${macroSummary.states}, esMeanHours = ${esSummary ? esSummary.bestMeanHours : 0} },`,
        `        featureNames = { ${MACRO_FEATURE_NAMES.map((n) => JSON.stringify(n)).join(", ")} },`,
        `        wLin = ${fmtArr(mp.wLin)},`,
        `        W1 = ${fmtArr(mp.W1)},`,
        `        b1 = ${fmtArr(mp.b1)},`,
        `        W2 = ${fmtArr(mp.W2)},`,
        `        b2 = ${fmtArr(mp.b2)},`,
        `        W3 = ${fmtArr(mp.W3)},`,
        `        b3 = ${round6(mp.b3[0])},`,
        `    },`,
        "}",
        "",
    ];
    fs.writeFileSync(outPath, lines.join("\n"), "utf8");
}

// ---------- Worker Thread Pool Engine (24 Workers) ----------
class WorkerPool {
    constructor(workerCount, workerInitData) {
        this.workers = [];
        this.idle = [];
        this.queue = [];
        this.pending = new Map();
        this.nextJobId = 1;

        for (let i = 0; i < workerCount; i++) {
            const w = new Worker(fileURLToPath(import.meta.url), {
                workerData: { ...workerInitData, workerId: i },
            });
            w.on("message", (msg) => {
                const entry = this.pending.get(msg.jobId);
                if (entry) {
                    this.pending.delete(msg.jobId);
                    if (msg.error) entry.reject(new Error(msg.error));
                    else entry.resolve(msg.result);
                }
                this.idle.push(w);
                this._drain();
            });
            w.on("error", (err) => {
                console.error(`Worker ${i} error:`, err);
            });
            this.workers.push(w);
            this.idle.push(w);
        }
    }

    run(payload) {
        return new Promise((resolve, reject) => {
            this.queue.push({ payload, resolve, reject });
            this._drain();
        });
    }

    _drain() {
        while (this.idle.length > 0 && this.queue.length > 0) {
            const w = this.idle.pop();
            const job = this.queue.shift();
            const jobId = this.nextJobId++;
            this.pending.set(jobId, { resolve: job.resolve, reject: job.reject });
            w.postMessage({ jobId, ...job.payload });
        }
    }

    async close() {
        await Promise.all(this.workers.map((w) => w.terminate()));
    }
}

function runWorkerLoop() {
    const env = loadWorldEnv(workerData.envPath);
    const oracle = new WorldTravelOracle(env, { unifiedCnh: workerData.unifiedCnh });
    const rngStub = makeRng(1);
    const macroModel = createModel(rngStub, N_MACRO_FEATURES, MACRO_H1, MACRO_H2);
    const microModel = createModel(rngStub, N_MICRO_FEATURES, MICRO_H1, MICRO_H2);

    parentPort.on("message", (msg) => {
        try {
            if (msg.type === "micro_dp") {
                const rng = makeRng(msg.seed);
                const trainRecords = [];
                const valRecords = [];
                let attempts = 0;
                while ((trainRecords.length < msg.targetTrain || valRecords.length < msg.targetVal) && attempts < msg.maxAttempts) {
                    attempts++;
                    const prob = sampleWorldMicroSubproblem(env, oracle, rng, msg.seedOffset + attempts);
                    if (!prob) continue;
                    const solver = solveExactHeldKarpDP(prob);
                    const dest = (valRecords.length < msg.targetVal && attempts % 7 === 0) ? valRecords : trainRecords;
                    collectMicroRecords(prob, solver, dest, 4);
                }
                parentPort.postMessage({ jobId: msg.jobId, result: { trainRecords, valRecords } });
            } else if (msg.type === "micro_dagger") {
                unpackParams(microModel, Float64Array.from(msg.flatMicroParams));
                const rng = makeRng(msg.seed);
                const addedRecords = [];
                for (let ep = 0; ep < msg.episodes; ep++) {
                    const prob = sampleWorldMicroSubproblem(env, oracle, rng, msg.seedOffset + ep);
                    if (!prob) continue;
                    const solver = solveExactHeldKarpDP(prob);
                    let curMask = 0, curLoc = prob.startLocIdx, curHearth = prob.hearthReady;
                    const full = (1 << prob.n) - 1;
                    let guard = 0;
                    while (curMask !== full && guard < prob.n) {
                        guard++;
                        const feats = extractMicroFeatures(prob, curMask, curLoc, curHearth, prob.startLocIdx);
                        if (feats.size <= 1) break;
                        let bestPred = Infinity, chosenIdx = -1;
                        for (const [ci, f] of feats.entries()) {
                            const sc = forwardGeneric(microModel, f);
                            if (sc < bestPred) { bestPred = sc; chosenIdx = ci; }
                        }
                        const qs = solver.qValues(curMask, curLoc, curHearth);
                        const chosenQ = qs.find((q) => q.candIdx === chosenIdx);
                        if (chosenQ && chosenQ.regret > 1.0 && qs.length >= 2) {
                            const cands = [];
                            for (const q of qs) {
                                const f = feats.get(q.candIdx);
                                if (f) cands.push({ feat: f, regret: Math.min(250, q.regret) });
                            }
                            if (cands.length >= 2) addedRecords.push({ cands });
                        }
                        if (chosenQ) {
                            curMask |= (1 << chosenQ.candIdx);
                            curLoc = chosenQ.step.nextLocIdx;
                            curHearth = chosenQ.step.nextHearth;
                        } else break;
                    }
                }
                parentPort.postMessage({ jobId: msg.jobId, result: { addedRecords } });
            } else if (msg.type === "eval_classic_baselines") {
                const byArch = {};
                for (const arch of ARCHETYPES) {
                    byArch[arch.id] = simulateWorldCampaign(env, oracle, arch, "classic", macroModel, microModel, 0, msg.seed, "leveling");
                }
                const noisyByArch = {};
                for (const ai of NOISY_ARCH_INDICES) {
                    const arch = ARCHETYPES[ai];
                    noisyByArch[arch.id] = simulateWorldCampaign(env, oracle, arch, "classic", macroModel, microModel, 0.05, msg.seed + 1009, "leveling");
                }
                parentPort.postMessage({ jobId: msg.jobId, result: { byArch, noisyByArch } });
            } else if (msg.type === "eval_es_candidate") {
                unpackParams(macroModel, Float64Array.from(msg.flatMacroParams));
                unpackParams(microModel, Float64Array.from(msg.flatMicroParams));
                const hoursByArch = {};
                let sumHours = 0;
                let maxLag = 0;
                let sumLag = 0;
                let winCount = 0;
                let hit60Count = 0;
                let sumGoldHr = 0;
                let sumQuests = 0;
                for (const arch of ARCHETYPES) {
                    const sim = simulateWorldCampaign(env, oracle, arch, "neural", macroModel, microModel, 0, msg.seed, "leveling");
                    const hit60 = sim.finalLevel >= 60;
                    if (hit60) hit60Count++;
                    const effectiveH = hit60 ? sim.totalHours : (sim.totalHours + (60 - sim.finalLevel) * 4.0);
                    hoursByArch[arch.id] = Number(effectiveH.toFixed(2));
                    sumHours += effectiveH;
                    sumGoldHr += sim.goldPerHr;
                    sumQuests += sim.questsCompleted;
                    const classicH = msg.classicHours[arch.id] || 999;
                    const diff = effectiveH - classicH;
                    if (hit60 && diff < 0) winCount++;
                    const lag = Math.max(0, diff + 0.25);
                    sumLag += lag;
                    if (lag > maxLag) maxLag = lag;
                }
                const meanHours = sumHours / ARCHETYPES.length;
                // Multi-seed robustness check on 4 diverse archetypes (noiseScale=0.05, seed+1009)
                let noisySumH = 0;
                let noisyClassicSumH = 0;
                let noisyMaxLag = 0;
                for (const ai of NOISY_ARCH_INDICES) {
                    const arch = ARCHETYPES[ai];
                    const nSim = simulateWorldCampaign(env, oracle, arch, "neural", macroModel, microModel, 0.05, msg.seed + 1009, "leveling");
                    const nHit60 = nSim.finalLevel >= 60;
                    const nEffH = nHit60 ? nSim.totalHours : (nSim.totalHours + (60 - nSim.finalLevel) * 4.0);
                    const nClassicH = (msg.noisyClassicHours && msg.noisyClassicHours[arch.id]) || msg.classicHours[arch.id] || 999;
                    noisySumH += nEffH;
                    noisyClassicSumH += nClassicH;
                    const nLag = Math.max(0, (nEffH - nClassicH) + 0.25);
                    if (nLag > noisyMaxLag) noisyMaxLag = nLag;
                }
                const noisyMeanHours = noisySumH / NOISY_ARCH_INDICES.length;
                const noisyClassicMeanHours = noisyClassicSumH / NOISY_ARCH_INDICES.length;
                // Secondary gold/dungeon mode check on 2 representative archetypes
                const gSim = simulateWorldCampaign(env, oracle, ARCHETYPES[0], "neural", macroModel, microModel, 0, msg.seed, "gold");
                const dSim = simulateWorldCampaign(env, oracle, ARCHETYPES[5], "neural", macroModel, microModel, 0, msg.seed, "dungeons");
                const multiModeBonus = Math.min(2.0, gSim.goldPerHr * 0.08 + dSim.dungeonsRun * 0.25);
                const missPenalty = (ARCHETYPES.length - winCount) * 1.5;
                const incompletePenalty = (ARCHETYPES.length - hit60Count) * 15.0;
                const robustnessPenalty = 0.35 * (noisyMeanHours - noisyClassicMeanHours) + 0.8 * noisyMaxLag;
                const fitness = meanHours + incompletePenalty + missPenalty + 2.8 * sumLag + 1.6 * maxLag + robustnessPenalty - 0.15 * multiModeBonus;
                parentPort.postMessage({
                    jobId: msg.jobId,
                    result: {
                        candidateId: msg.candidateId,
                        meanHours: Number(meanHours.toFixed(3)),
                        noisyMeanHours: Number(noisyMeanHours.toFixed(3)),
                        noisyMaxLag: Number(noisyMaxLag.toFixed(3)),
                        maxLag: Number(maxLag.toFixed(3)),
                        sumLag: Number(sumLag.toFixed(3)),
                        winCount,
                        hit60Count,
                        meanGoldHr: Number((sumGoldHr / ARCHETYPES.length).toFixed(2)),
                        meanQuests: Math.round(sumQuests / ARCHETYPES.length),
                        goldModeGoldHr: gSim.goldPerHr,
                        dngModeRuns: dSim.dungeonsRun,
                        fitness: Number(fitness.toFixed(4)),
                        hoursByArch,
                    },
                });
            }
        } catch (err) {
            parentPort.postMessage({ jobId: msg.jobId, error: err?.stack || String(err) });
        }
    });
}

function writeProgress(progressOut, t0, payload) {
    if (!progressOut) return;
    try {
        fs.mkdirSync(path.dirname(progressOut), { recursive: true });
        fs.writeFileSync(progressOut, JSON.stringify({
            updatedAt: new Date().toISOString(),
            elapsedSec: Math.round((Date.now() - t0) / 1000),
            ...payload,
        }, null, 2), "utf8");
    } catch { /* non-fatal */ }
}

async function main() {
    const flags = parseCliFlags(process.argv.slice(2));
    const rng = makeRng(flags.seed);
    const t0 = Date.now();

    console.log(`Starting Whole-World v4 Multi-Core Trainer (${flags.workers} workers, esGens=${flags.esGens}, rounds=${flags.rounds}, hoursBudget=${flags.hours})...`);
    writeProgress(flags.progressOut, t0, {
        pct: 2, stageIdx: 1, stageName: "Domain & Manifold Export",
        detail: "Loading Azeroth connected graphs, trainers, professions & dungeons",
        workers: flags.workers, cpuHours: 0,
    });

    // Ensure shared env JSON exists on disk for worker threads
    let envFile = flags.envIn;
    let tempEnvFile = null;
    if (!envFile || !fs.existsSync(envFile)) {
        tempEnvFile = path.join(os.tmpdir(), `chronoroute_world_v4_shared_${process.pid}.json`);
        execFileSync(LUA_BIN, [EXPORTER_LUA, `--out=${tempEnvFile}`], {
            cwd: CHRONO_ROOT,
            stdio: ["ignore", "ignore", "pipe"],
            maxBuffer: 40 * 1024 * 1024,
        });
        envFile = tempEnvFile;
    }

    const env = loadWorldEnv(envFile);
    const oracle = new WorldTravelOracle(env, { unifiedCnh: flags.unifiedCnh });
    if (flags.unifiedCnh) console.log("Unified CNH1 macro oracle ENABLED (Maps 0, 1, 2991 + exact walled-city/lift tiles).");
    console.log(`Loaded v4 world (${env.zones.length} zones, ${env.quests.length} quests, ${env.dungeons.length} dungeons, ${env.synergies.length} synergies, ${env.travel.flightNodes.length} FPs) in ${Date.now() - t0} ms.`);

    const pool = new WorkerPool(flags.workers, { envPath: envFile, unifiedCnh: flags.unifiedCnh });

    try {
        // 1. Macro Supervised Warm-Start (22 -> 32 -> 16 -> 1)
        writeProgress(flags.progressOut, t0, {
            pct: 6, stageIdx: 1, stageName: "Domain & Manifold Export",
            detail: "Generating 6,000+ multi-mode Macro cluster states & warm-starting 22->32->16->1",
            workers: flags.workers, cpuHours: 0,
        });
        const tMacro = Date.now();
        const macroData = generateMacroDataset(env, oracle, rng, 5800, 1100);
        const macroModel = createModel(rng, N_MACRO_FEATURES, MACRO_H1, MACRO_H2);
        const macroHistory = [];
        const macroBest = { score: -Infinity, metric: null, params: null };
        trainEpochs(macroModel, macroData.trainRecords, macroData.valRecords, 50, 0.015, rng, macroHistory, "Macro Init", macroBest);
        for (let r = 1; r <= 2; r++) {
            const addedRecs = collectMacroDaggerRecords(env, oracle, macroModel, rng, 320);
            for (const rec of addedRecs) macroData.trainRecords.push(rec);
            trainEpochs(macroModel, macroData.trainRecords, macroData.valRecords, 24, 0.008 / r, rng, macroHistory, `Macro DAgger ${r}`, macroBest);
        }
        if (macroBest.params) macroModel.params = macroBest.params;
        const macroMetric = macroBest.metric || macroHistory[macroHistory.length - 1];
        console.log(`  Macro Warm-Start (${macroData.trainRecords.length} train / ${macroData.valRecords.length} val in ${Date.now() - tMacro} ms): Top1=${macroMetric.top1Acc}%, NearOpt=${macroMetric.nearOptimalAcc}%, MeanRegret=${macroMetric.meanRegretSec}s`);

        // 2. Parallel 24-Worker Exact Held-Karp Micro DP + 5x DAgger
        writeProgress(flags.progressOut, t0, {
            pct: 15, stageIdx: 2, stageName: "24-Worker Micro Held-Karp DP",
            detail: `Solving 24,000+ exact Held-Karp DP trajectories across ${flags.workers} workers`,
            workers: flags.workers, cpuHours: Number((((Date.now() - t0) * flags.workers) / 3600000).toFixed(3)),
        });
        const tMicro = Date.now();
        const perWorkerTrain = Math.ceil(22000 / flags.workers);
        const perWorkerVal = Math.ceil(3400 / flags.workers);
        const dpChunks = await Promise.all(Array.from({ length: flags.workers }, (_, wi) =>
            pool.run({
                type: "micro_dp",
                seed: flags.seed + wi * 7919,
                seedOffset: wi * 100000,
                targetTrain: perWorkerTrain,
                targetVal: perWorkerVal,
                maxAttempts: 2400,
            })));
        const trainRecords = [];
        const valRecords = [];
        for (const ch of dpChunks) {
            trainRecords.push(...ch.trainRecords);
            valRecords.push(...ch.valRecords);
        }
        const dpMs = Date.now() - tMicro;
        console.log(`  24-Worker Micro DP generated ${trainRecords.length} train + ${valRecords.length} val records in ${dpMs} ms.`);

        const microModel = createModel(rng, N_MICRO_FEATURES, MICRO_H1, MICRO_H2);
        const microHistory = [];
        const microBest = { score: -Infinity, metric: null, params: null };
        trainEpochs(microModel, trainRecords, valRecords, flags.epochs, 0.012, rng, microHistory, "Init Imitation", microBest);
        let lastMicro = microHistory[microHistory.length - 1];
        console.log(`  Micro Round 0 Val: Top1=${lastMicro.top1Acc}%, NearOpt=${lastMicro.nearOptimalAcc}%, MeanRegret=${lastMicro.meanRegretSec}s`);

        const daggerStats = [{ round: 0, addedStates: trainRecords.length, ...lastMicro }];
        const epPerWorkerDagger = Math.max(15, Math.ceil(720 / flags.workers));
        for (let r = 1; r <= flags.rounds; r++) {
            writeProgress(flags.progressOut, t0, {
                pct: Math.round(20 + (r / flags.rounds) * 25),
                stageIdx: 2, stageName: "24-Worker Micro Held-Karp DP",
                detail: `Micro DAgger Round ${r}/${flags.rounds} (${trainRecords.length} states, Top1=${lastMicro.top1Acc}%)`,
                workers: flags.workers, cpuHours: Number((((Date.now() - t0) * flags.workers) / 3600000).toFixed(3)),
            });
            const flatMicro = Array.from(packParams(microModel));
            const chunks = await Promise.all(Array.from({ length: flags.workers }, (_, wi) =>
                pool.run({
                    type: "micro_dagger",
                    flatMicroParams: flatMicro,
                    seed: flags.seed + r * 997 + wi * 313,
                    seedOffset: r * 200000 + wi * 5000,
                    episodes: epPerWorkerDagger,
                })));
            let added = 0;
            for (const ch of chunks) {
                for (const rec of ch.addedRecords) {
                    trainRecords.push(rec);
                    added++;
                }
            }
            trainEpochs(microModel, trainRecords, valRecords, 22, 0.008 / r, rng, microHistory, `DAgger Round ${r}`, microBest);
            lastMicro = microHistory[microHistory.length - 1];
            daggerStats.push({ round: r, addedStates: added, totalStates: trainRecords.length, ...lastMicro });
            console.log(`  Micro DAgger Round ${r} (+${added} -> ${trainRecords.length}): Top1=${lastMicro.top1Acc}%, NearOpt=${lastMicro.nearOptimalAcc}%, MeanRegret=${lastMicro.meanRegretSec}s`);
        }
        if (microBest.params) {
            microModel.params = microBest.params;
            lastMicro = microBest.metric;
            console.log(`  Restored peak Micro val checkpoint: Top1=${lastMicro.top1Acc}%, NearOpt=${lastMicro.nearOptimalAcc}%, MeanRegret=${lastMicro.meanRegretSec}s`);
        }

        // 3. 24-Worker Long-Horizon CEM / Evolution Strategies (ES/RL) over 8 L1-60 Campaigns
        writeProgress(flags.progressOut, t0, {
            pct: 48, stageIdx: 3, stageName: "Multi-Core Long-Horizon ES/RL",
            detail: "Evaluating Classic baseline across 8 Race/Class Level 1-60 archetypes",
            workers: flags.workers, cpuHours: Number((((Date.now() - t0) * flags.workers) / 3600000).toFixed(3)),
        });

        const classicRes = await pool.run({ type: "eval_classic_baselines", seed: flags.seed });
        const classicCampaigns = classicRes.byArch || classicRes;
        const noisyClassicCampaigns = classicRes.noisyByArch || {};
        const classicHours = {};
        const noisyClassicHours = {};
        let classicMeanHours = 0;
        for (const arch of ARCHETYPES) {
            classicHours[arch.id] = classicCampaigns[arch.id].totalHours;
            classicMeanHours += classicCampaigns[arch.id].totalHours;
        }
        for (const ai of NOISY_ARCH_INDICES) {
            const arch = ARCHETYPES[ai];
            noisyClassicHours[arch.id] = (noisyClassicCampaigns[arch.id] && noisyClassicCampaigns[arch.id].totalHours) || classicHours[arch.id];
        }
        classicMeanHours = Number((classicMeanHours / ARCHETYPES.length).toFixed(2));
        console.log(`  Classic L1-60 Baseline Mean: ${classicMeanHours}h across 8 Race/Class archetypes (Bellman+Dinkelbach aligned).`);

        const flatMicro = Array.from(packParams(microModel));
        let mu = projectMacroParams(packParams(macroModel));
        const supParams = Float64Array.from(mu);
        const dim = mu.length;
        // Structured high-SNR ES perturbation mask: explore policy head (wLin, W3, b3) + light W2/b2, keep W1 ReLU basis & freeze wLin[12]
        const paramScale = new Float64Array(dim);
        {
            const pKeys = macroModel.h2Dim > 0 ? ["wLin", "W1", "b1", "W2", "b2", "W3", "b3"] : ["wLin", "W1", "b1", "W2", "b2"];
            let off = 0;
            for (const k of pKeys) {
                const len = macroModel.params[k].length;
                const sc = (k === "wLin" || k === "W3" || k === "b3") ? 1.0 : ((k === "W2" || k === "b2") ? 0.08 : 0.0);
                for (let j = 0; j < len; j++) paramScale[off + j] = sc;
                off += len;
            }
            paramScale[12] = 0.0; // Freeze corridor_continuation_ratio orthogonal to 2-hop Bellman
        }
        const damped50 = scaleMacroHead(supParams, 0.50, dim);
        const damped25 = scaleMacroHead(supParams, 0.25, dim);
        const gen0Specs = [
            { label: "Supervised 1.0x", params: supParams },
            { label: "Supervised 0.50x", params: damped50 },
            { label: "Supervised 0.25x", params: damped25 },
        ];
        const gen0Evals = await Promise.all(gen0Specs.map((sp, idx) =>
            pool.run({
                type: "eval_es_candidate",
                candidateId: idx,
                flatMacroParams: Array.from(sp.params),
                flatMicroParams: flatMicro,
                classicHours,
                noisyClassicHours,
                seed: flags.seed,
            })));
        for (let i = 0; i < gen0Evals.length; i++) {
            const l2Pen = computeL2AnchorPenalty(gen0Specs[i].params, supParams, paramScale, flags.l2Anchor);
            gen0Evals[i].l2Pen = Number(l2Pen.toFixed(4));
            gen0Evals[i].rawFitness = gen0Evals[i].fitness;
            gen0Evals[i].fitness = Number((gen0Evals[i].rawFitness + l2Pen).toFixed(4));
            console.log(`    Gen-0 ${gen0Specs[i].label}: mean=${gen0Evals[i].meanHours}h, noisy=${gen0Evals[i].noisyMeanHours}h, L60=${gen0Evals[i].hit60Count}/8, wins=${gen0Evals[i].winCount}/8, l2=${gen0Evals[i].l2Pen}, fit=${gen0Evals[i].fitness}`);
        }
        let bestGen0Idx = 0;
        for (let i = 1; i < gen0Evals.length; i++) {
            if (gen0Evals[i].fitness < gen0Evals[bestGen0Idx].fitness) bestGen0Idx = i;
        }
        mu = Float64Array.from(gen0Specs[bestGen0Idx].params);
        const initEval = gen0Evals[bestGen0Idx];
        let bestParams = Float64Array.from(mu);
        let bestEval = initEval;
        console.log(`  Initial ES Gen-0 (${gen0Specs[bestGen0Idx].label}): NeuralMean=${initEval.meanHours}h vs ClassicMean=${classicMeanHours}h (L60=${initEval.hit60Count}/8, wins=${initEval.winCount}/8, sumLag=${initEval.sumLag}h, l2=${initEval.l2Pen}, fitness=${initEval.fitness})`);

        const esHistory = [{
            gen: 0,
            bestMeanHours: initEval.meanHours,
            classicMeanHours,
            bestFitness: initEval.fitness,
            maxLag: initEval.maxLag,
            sigma: 0.16,
        }];

        let sigma = 0.16;
        const popSize = Math.max(flags.workers, 24);
        const eliteK = Math.max(4, Math.floor(popSize * 0.25));
        const budgetEndMs = flags.hours > 0 ? (t0 + flags.hours * 3600 * 1000) : Infinity;

        for (let gen = 1; gen <= (flags.hours > 0 ? 9999 : flags.esGens); gen++) {
            if (flags.hours > 0 && Date.now() >= budgetEndMs) break;

            // Candidate 0 = bestParams; on Gen 1 Candidate 1 = alternate supervised anchor; remaining slots = projected antithetic Gaussian pairs
            const candidates = [projectMacroParams(Float64Array.from(bestParams))];
            if (gen === 1 && popSize >= 4) {
                const altStart = bestGen0Idx === 0 ? Float64Array.from(damped50) : Float64Array.from(supParams);
                candidates.push(projectMacroParams(altStart));
            }
            const half = Math.floor((popSize - candidates.length) / 2);
            for (let pi = 0; pi < half; pi++) {
                const eps = new Float64Array(dim);
                for (let d = 0; d < dim; d++) {
                    if (paramScale[d] === 0) continue;
                    const u1 = Math.max(1e-7, rng());
                    const u2 = rng();
                    eps[d] = paramScale[d] * Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2);
                }
                const plus = new Float64Array(dim);
                const minus = new Float64Array(dim);
                for (let d = 0; d < dim; d++) {
                    plus[d] = mu[d] + sigma * eps[d];
                    minus[d] = mu[d] - sigma * eps[d];
                }
                candidates.push(projectMacroParams(plus), projectMacroParams(minus));
            }
            while (candidates.length < popSize) {
                const cand = new Float64Array(dim);
                for (let d = 0; d < dim; d++) {
                    const g = paramScale[d] === 0 ? 0 : paramScale[d] * Math.sqrt(-2 * Math.log(Math.max(1e-7, rng()))) * Math.cos(2 * Math.PI * rng());
                    cand[d] = mu[d] + sigma * g;
                }
                candidates.push(projectMacroParams(cand));
            }

            const evals = await Promise.all(candidates.map((cand, ci) =>
                pool.run({
                    type: "eval_es_candidate",
                    candidateId: ci,
                    flatMacroParams: Array.from(cand),
                    flatMicroParams: flatMicro,
                    classicHours,
                    noisyClassicHours,
                    seed: flags.seed,
                })));

            for (const ev of evals) {
                const l2Pen = computeL2AnchorPenalty(candidates[ev.candidateId], supParams, paramScale, flags.l2Anchor);
                ev.l2Pen = Number(l2Pen.toFixed(4));
                ev.rawFitness = ev.fitness;
                ev.fitness = Number((ev.rawFitness + l2Pen).toFixed(4));
            }

            evals.sort((a, b) => a.fitness - b.fitness);
            const top = evals[0];
            if (top.fitness < bestEval.fitness) {
                bestEval = top;
                bestParams = Float64Array.from(candidates[top.candidateId]);
            }

            // CEM elite weighted mean update toward best + top-K elites
            const nextMu = new Float64Array(dim);
            let wSum = 0;
            for (let ei = 0; ei < eliteK; ei++) {
                const w = Math.log(eliteK + 0.5) - Math.log(ei + 1);
                const candArr = candidates[evals[ei].candidateId];
                for (let d = 0; d < dim; d++) nextMu[d] += w * candArr[d];
                wSum += w;
            }
            for (let d = 0; d < dim; d++) mu[d] = 0.25 * mu[d] + 0.75 * (nextMu[d] / wSum);
            projectMacroParams(mu);
            sigma = Math.max(0.04, sigma * 0.95);

            esHistory.push({
                gen,
                bestMeanHours: bestEval.meanHours,
                classicMeanHours,
                genBestHours: top.meanHours,
                bestFitness: bestEval.fitness,
                maxLag: bestEval.maxLag,
                sigma: Number(sigma.toFixed(4)),
            });

            const esFrac = flags.hours > 0
                ? clamp((Date.now() - t0) / (flags.hours * 3600000), 0, 1)
                : (gen / flags.esGens);
            const totalPct = Math.min(89, Math.round(48 + esFrac * 41));
            writeProgress(flags.progressOut, t0, {
                pct: totalPct,
                stageIdx: 3, stageName: "Multi-Core Long-Horizon ES/RL",
                detail: `ES Gen ${gen}/${flags.esGens}: Best=${bestEval.meanHours}h vs Classic=${classicMeanHours}h (wins=${bestEval.winCount}/8, sumLag=${bestEval.sumLag}h)`,
                workers: flags.workers,
                cpuHours: Number((((Date.now() - t0) * flags.workers) / 3600000).toFixed(3)),
                bestMeanHours: bestEval.meanHours,
                classicMeanHours,
            });
            console.log(`  [ES Gen ${gen}/${flags.esGens}] Top=${top.meanHours}h, BestEver=${bestEval.meanHours}h vs Classic=${classicMeanHours}h (L60=${bestEval.hit60Count}/8, wins=${bestEval.winCount}/8, sumLag=${bestEval.sumLag}h, maxLag=${bestEval.maxLag}h, sigma=${sigma.toFixed(3)})`);
        }

        unpackParams(macroModel, projectMacroParams(Float64Array.from(bestParams)));
        {
            const wl = macroModel.params.wLin;
            console.log(`  Final Macro wLin sign checks: travel=${wl[0].toFixed(3)}(>=0), raw_xps=${wl[2].toFixed(3)}(<=-0.15), turnin=${wl[5].toFixed(3)}(<=0), active=${wl[6].toFixed(3)}(<=0), same_zone=${wl[8].toFixed(3)}(<=-0.02), corridor=${wl[12].toFixed(3)}(==0), cross_cont=${wl[22].toFixed(3)}(>=0.15), chapter=${wl[23].toFixed(3)}(<=-0.10)`);
        }
        const esSummary = {
            generations: esHistory.length - 1,
            initMeanHours: initEval.meanHours,
            bestMeanHours: bestEval.meanHours,
            classicMeanHours,
            hit60Count: bestEval.hit60Count,
            maxLagOverClassic: bestEval.maxLag,
            workers: flags.workers,
            campaignsEvaluated: (esHistory.length - 1) * popSize * ARCHETYPES.length,
        };

        // 4. Final 8 L1->60 Campaigns, Multi-Mode Bench, Monte Carlo & 14-Zone Micro Benchmarks
        writeProgress(flags.progressOut, t0, {
            pct: 92, stageIdx: 5, stageName: "8-Archetype Verification & Export",
            detail: "Running final 8 Race/Class L1-60 campaigns, 3-seed Monte Carlo & 14-zone Micro benchmarks",
            workers: flags.workers,
            cpuHours: Number((((Date.now() - t0) * flags.workers) / 3600000).toFixed(3)),
            bestMeanHours: bestEval.meanHours,
            classicMeanHours,
        });

        const microFeatImp = computeFeatureImportances(microModel, valRecords, MICRO_FEATURE_NAMES);
        const macroFeatImp = computeFeatureImportances(macroModel, macroData.valRecords, MACRO_FEATURE_NAMES);

        console.log("Running final 8 Race/Class Level 1-60 Campaigns (Neural v4 vs Classic)...");
        const campaigns = {};
        for (const arch of ARCHETYPES) {
            const neuralC = simulateWorldCampaign(env, oracle, arch, "neural", macroModel, microModel, 0, flags.seed, "leveling");
            const classicC = classicCampaigns[arch.id] || simulateWorldCampaign(env, oracle, arch, "classic", macroModel, microModel, 0, flags.seed, "leveling");
            campaigns[arch.id] = { neural: neuralC, classic: classicC };
            console.log(`  [${arch.label}] Neural=${neuralC.totalHours}h (L${neuralC.finalLevel}, ${neuralC.goldEarned}g, M40=L${neuralC.mount40Level}, Prof=${neuralC.profMaxSkill}, Dng=${neuralC.dungeonsRun}, Tr=${neuralC.trainerStops}, Q=${neuralC.questsCompleted}) vs Classic=${classicC.totalHours}h (L${classicC.finalLevel})`);
        }

        // Multi-mode comparison summary (Gold, Dungeons, Completionist, Reputation)
        const multiModeBench = {
            gold: {
                neural: simulateWorldCampaign(env, oracle, ARCHETYPES[0], "neural", macroModel, microModel, 0, flags.seed, "gold"),
                classic: simulateWorldCampaign(env, oracle, ARCHETYPES[0], "classic", macroModel, microModel, 0, flags.seed, "gold"),
            },
            dungeons: {
                neural: simulateWorldCampaign(env, oracle, ARCHETYPES[5], "neural", macroModel, microModel, 0, flags.seed, "dungeons"),
                classic: simulateWorldCampaign(env, oracle, ARCHETYPES[5], "classic", macroModel, microModel, 0, flags.seed, "dungeons"),
            },
            completionist: {
                neural: simulateWorldCampaign(env, oracle, ARCHETYPES[3], "neural", macroModel, microModel, 0, flags.seed, "completionist"),
                classic: simulateWorldCampaign(env, oracle, ARCHETYPES[3], "classic", macroModel, microModel, 0, flags.seed, "completionist"),
            },
        };
        for (const [mName, pair] of Object.entries(multiModeBench)) {
            console.log(`  [Mode: ${mName}] Neural=${pair.neural.totalHours}h (g/hr=${pair.neural.goldPerHr}, dng=${pair.neural.dungeonsRun}, q=${pair.neural.questsCompleted}) vs Classic=${pair.classic.totalHours}h (g/hr=${pair.classic.goldPerHr}, dng=${pair.classic.dungeonsRun}, q=${pair.classic.questsCompleted})`);
        }

        // Multi-Seed Monte Carlo Check (3 perturbed seeds on Human Warrior, Orc Shaman & Skyborne Hunter)
        const monteCarlo = {};
        for (const baseId of ["human_warrior", "orc_shaman", "skyborne_hunter"]) {
            const arch = ARCHETYPES.find((a) => a.id === baseId);
            const nHrs = [], cHrs = [];
            for (const s of [101, 202, 303]) {
                nHrs.push(simulateWorldCampaign(env, oracle, arch, "neural", macroModel, microModel, 0.12, s, "leveling").totalHours);
                cHrs.push(simulateWorldCampaign(env, oracle, arch, "classic", macroModel, microModel, 0.12, s, "leveling").totalHours);
            }
            const mean = (a) => Number((a.reduce((x, y) => x + y, 0) / a.length).toFixed(2));
            const std = (a, m) => Number(Math.sqrt(a.reduce((x, y) => x + (y - m) ** 2, 0) / a.length).toFixed(2));
            const nm = mean(nHrs), cm = mean(cHrs);
            monteCarlo[baseId] = { neuralMean: nm, neuralStd: std(nHrs, nm), classicMean: cm, classicStd: std(cHrs, cm), runs: 3 };
            console.log(`  Monte Carlo (3x +/-12% noise) [${arch.label}]: Neural=${nm}+/-${monteCarlo[baseId].neuralStd}h vs Classic=${cm}+/-${monteCarlo[baseId].classicStd}h`);
        }

        // Micro Zone Benchmarks across 14 Forever Zones (Lvl 1-60)
        const BENCH_IDS = [1429, 1436, 1413, 1440, 1434, 1446, 1444, 1449, 1448, 1452, 1451, 1423, 2548, 2482];
        const benchmarkZones = [];
        for (const zid of BENCH_IDS) {
            const z = env.zoneByID.get(zid);
            if (!z) continue;
            const teacherSim = simulateFullZoneMicroBenchmark(env, oracle, z, "teacher_windowed", microModel);
            const neuralBeamSim = simulateFullZoneMicroBenchmark(env, oracle, z, "neural_beam", microModel);
            const classicSim = simulateFullZoneMicroBenchmark(env, oracle, z, "classic_heuristic", microModel);
            if (!teacherSim || !neuralBeamSim || !classicSim) continue;
            const hearthPt = (z.hearthA || z.hearthH);
            benchmarkZones.push({
                uiMapID: z.uiMapID,
                name: z.name,
                levelRange: `${z.minLevel}-${z.maxLevel}`,
                questCount: z.questCount,
                hearth: hearthPt ? { x: hearthPt.mx, y: hearthPt.my } : { x: 50, y: 50 },
                results: { teacher: teacherSim, neuralBeam: neuralBeamSim, classic: classicSim },
            });
        }

        writeLuaWeights(microModel, lastMicro, macroModel, macroMetric, env, esSummary, flags.weightsOut);
        const luaSizeKB = Number((fs.statSync(flags.weightsOut).size / 1024).toFixed(2));

        const microParamsCount = N_MICRO_FEATURES + MICRO_H1 * N_MICRO_FEATURES + MICRO_H1 + MICRO_H2 * MICRO_H1 + MICRO_H2 + MICRO_H2 + 1;
        const macroParamsCount = N_MACRO_FEATURES + MACRO_H1 * N_MACRO_FEATURES + MACRO_H1 + MACRO_H2 * MACRO_H1 + MACRO_H2 + MACRO_H2 + 1;
        const totalElapsedSec = Math.round((Date.now() - t0) / 1000);
        const totalCpuHours = Number(((totalElapsedSec * flags.workers) / 3600).toFixed(3));

        const metricsPayload = {
            generatedAt: new Date().toISOString(),
            version: 5,
            architecture: {
                name: "v5 Co-Trained 2-Tier Neuro-Symbolic HRL Solver",
                nFeatures: N_MICRO_FEATURES,
                h1Dim: MICRO_H1,
                h2Dim: MICRO_H2,
                macroFeatures: N_MACRO_FEATURES,
                macroH1Dim: MACRO_H1,
                macroH2Dim: MACRO_H2,
                paramCount: microParamsCount + macroParamsCount,
                microParamCount: microParamsCount,
                macroParamCount: macroParamsCount,
                luaWeightsKB: luaSizeKB,
            },
            trainingMeta: {
                workers: flags.workers,
                elapsedSec: totalElapsedSec,
                cpuHours: totalCpuHours,
                esSummary,
            },
            dataset: {
                zonesCount: env.zones.length,
                totalQuests: env.quests.length,
                totalSynergies: env.synergies.length,
                dungeonsCount: (env.dungeons || []).length,
                flightNodesCount: env.travel.flightNodes.length,
                transportsCount: env.travel.transports.length,
                trainStates: trainRecords.length,
                valStates: valRecords.length,
                macroTrainStates: macroData.trainRecords.length,
                macroValStates: macroData.valRecords.length,
                dpSolveMs: dpMs,
            },
            finalMetrics: lastMicro,
            macroMetrics: macroMetric,
            history: microHistory,
            macroHistory,
            esHistory,
            daggerStats,
            featureImportances: microFeatImp,
            macroFeatureImportances: macroFeatImp,
            campaigns,
            multiModeBench: Object.fromEntries(Object.entries(multiModeBench).map(([k, v]) => [k, {
                neuralHours: v.neural.totalHours,
                classicHours: v.classic.totalHours,
                neuralGoldHr: v.neural.goldPerHr,
                classicGoldHr: v.classic.goldPerHr,
                neuralDungeons: v.neural.dungeonsRun,
                classicDungeons: v.classic.dungeonsRun,
                neuralQuests: v.neural.questsCompleted,
                classicQuests: v.classic.questsCompleted,
            }])),
            monteCarlo,
            benchmarkZones,
        };
        fs.mkdirSync(path.dirname(flags.metricsOut), { recursive: true });
        fs.writeFileSync(flags.metricsOut, JSON.stringify(metricsPayload, null, 2), "utf8");
        writeProgress(flags.progressOut, t0, {
            pct: 100,
            stageIdx: 5,
            stageName: "8-Archetype Verification & Export Complete",
            detail: `Exported ModelWeights.lua v4 (${luaSizeKB} KB); ES Best=${bestEval.meanHours}h vs Classic=${classicMeanHours}h`,
            workers: flags.workers,
            cpuHours: totalCpuHours,
            bestMeanHours: bestEval.meanHours,
            classicMeanHours,
        });
        console.log(`Exported ${flags.weightsOut} (${luaSizeKB} KB) & ${flags.metricsOut} in ${totalElapsedSec}s (${totalCpuHours} CPU-hrs).`);
    } finally {
        await pool.close();
        if (tempEnvFile && fs.existsSync(tempEnvFile)) fs.rmSync(tempEnvFile, { force: true });
    }
}

if (isMainThread) {
    main().catch((err) => {
        console.error(err);
        process.exit(1);
    });
} else {
    runWorkerLoop();
}
