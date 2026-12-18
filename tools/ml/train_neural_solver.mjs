#!/usr/bin/env node
// Offline Connected-Graph Simulator, Exact Held-Karp DP Teacher, DAgger Trainer & Lua Weight Exporter.
// Usage: node tools/ml/train_neural_solver.mjs [--rounds=3] [--epochs=45] [--seed=42]

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CHRONO_ROOT = path.resolve(__dirname, "..", "..");
const LUA_BIN = path.resolve(CHRONO_ROOT, "..", "..", "..", "..", "_addon_manager", "tools", "lua", "lua.exe");
const EXPORTER_LUA = path.join(__dirname, "export_sim_env.lua");
const WEIGHTS_OUT = path.join(CHRONO_ROOT, "Data", "ModelWeights.lua");
const DEFAULT_METRICS_OUT = path.join(os.tmpdir(), "chronoroute_ml_metrics.json");

const N_FEATURES = 28;
const H1_DIM = 32;
const H2_DIM = 16;

const FEATURE_NAMES = [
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

function parseCliFlags(argv) {
    const out = { rounds: 3, epochs: 45, seed: 42, metricsOut: DEFAULT_METRICS_OUT };
    for (const a of argv) {
        if (a.startsWith("--rounds=")) out.rounds = Math.max(1, Number(a.slice(9)) || 3);
        else if (a.startsWith("--epochs=")) out.epochs = Math.max(10, Number(a.slice(9)) || 45);
        else if (a.startsWith("--seed=")) out.seed = Number(a.slice(7)) || 42;
        else if (a.startsWith("--metrics-out=")) out.metricsOut = a.slice(14);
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

// ---------- Load Real QuestieDB / GeodesicGraph Simulation Environment ----------
function loadSimEnv() {
    if (!fs.existsSync(LUA_BIN)) {
        throw new Error(`Missing Lua binary at ${LUA_BIN}`);
    }
    const tmpJson = path.join(os.tmpdir(), `chronoroute_sim_env_${process.pid}.json`);
    try {
        execFileSync(LUA_BIN, [EXPORTER_LUA, `--out=${tmpJson}`], {
            cwd: CHRONO_ROOT,
            stdio: ["ignore", "ignore", "pipe"],
            maxBuffer: 16 * 1024 * 1024,
        });
        const env = JSON.parse(fs.readFileSync(tmpJson, "utf8"));
        // Index fast lookups per zone
        for (const z of env.zones) {
            z.questByID = new Map();
            for (const q of z.quests) z.questByID.set(q.qID, q);
            z.nodeByID = new Map();
            for (let i = 0; i < z.nodes.length; i++) {
                z.nodes[i].idx = i;
                z.nodeByID.set(z.nodes[i].id, z.nodes[i]);
            }
            // Synergy map: "pQID|oNodeIdx" -> { kind, saveSec }
            z.synergyByPair = new Map();
            z.synergyByObjIdx = new Map();
            z.synergyByPickupQID = new Map();
            for (const s of z.synergies) {
                const oNode = z.nodeByID.get(s.oNodeID);
                if (!oNode) continue;
                z.synergyByPair.set(`${s.pQID}|${oNode.idx}`, s);
                if (!z.synergyByObjIdx.has(oNode.idx)) z.synergyByObjIdx.set(oNode.idx, []);
                z.synergyByObjIdx.get(oNode.idx).push(s);
                if (!z.synergyByPickupQID.has(s.pQID)) z.synergyByPickupQID.set(s.pQID, []);
                z.synergyByPickupQID.get(s.pQID).push({ oIdx: oNode.idx, saveSec: s.saveSec, kind: s.kind });
            }
        }
        return env;
    } finally {
        if (fs.existsSync(tmpJson)) fs.rmSync(tmpJson, { force: true });
    }
}

// ---------- Exact Physical Action Travel + Co-Progress Simulation ----------
function getTravelSecAndMode(zone, fromLocIdx, toLocIdx, hearthReady, hearthLocIdx) {
    if (fromLocIdx === toLocIdx) return { sec: 0, walkSec: 0, mode: "walk" };
    const walkSec = zone.walkSec[fromLocIdx][toLocIdx];
    const distY = zone.planarDist[fromLocIdx][toLocIdx];
    if (hearthReady && hearthLocIdx >= 0 && toLocIdx === hearthLocIdx && distY > 500) {
        const hearthCost = 10.0;
        if (walkSec - hearthCost >= 90) {
            return { sec: hearthCost, walkSec, mode: "hearth" };
        }
    }
    return { sec: walkSec, walkSec, mode: "walk" };
}

function buildScenarioSubproblem(zone, scenarioCfg) {
    // Nodes: ordered subset of zone.nodes with closed quest prerequisites inside subset
    // Each quest selected has (optional pickupNode if not already active), objNodes, turninNode
    const {
        questIDs,
        activeSet = new Set(),
        completedBefore = new Set(),
        progressMap = new Map(), // nodeIdx -> fraction 0..1
        startLocIdx,
        hearthReady = false,
        freeSlots = 20,
        playerLevel = zone.level,
        xpPct = 0.25,
        classUrgentQID = null,
    } = scenarioCfg;

    const qSet = new Set(questIDs);
    const items = []; // { gIdx, zoneNode, kind, qID, locIdx, workSec, progress, qRec, prereqBits }
    const itemByZoneIdx = new Map();

    for (const qID of questIDs) {
        const q = zone.questByID.get(qID);
        if (!q) continue;
        const isAct = activeSet.has(qID);
        if (!isAct) {
            const zn = zone.nodes[q.pickupNode];
            const idx = items.length;
            itemByZoneIdx.set(zn.idx, idx);
            items.push({
                idx, zn, kind: "pickup", qID, locIdx: zn.locIdx, workSec: zn.workSec,
                progress: 0, qRec: q, prereqBits: 0,
            });
        }
        for (const oZoneIdx of q.objNodes) {
            const zn = zone.nodes[oZoneIdx];
            const prog = isAct ? (progressMap.get(zn.idx) || 0) : 0;
            if (prog < 1.0) {
                const idx = items.length;
                itemByZoneIdx.set(zn.idx, idx);
                items.push({
                    idx, zn, kind: "objective", qID, locIdx: zn.locIdx,
                    workSec: Math.max(4, zn.workSec * (1 - prog)),
                    progress: prog, qRec: q, prereqBits: 0,
                });
            }
        }
        const tn = zone.nodes[q.turninNode];
        const tIdx = items.length;
        itemByZoneIdx.set(tn.idx, tIdx);
        items.push({
            idx: tIdx, zn: tn, kind: "turnin", qID, locIdx: tn.locIdx, workSec: tn.workSec,
            progress: 0, qRec: q, prereqBits: 0,
        });
    }

    if (items.length === 0 || items.length > 14) return null;

    // Build exact DAG prereq bitmasks + log deltas
    for (const it of items) {
        let pre = 0;
        const q = it.qRec;
        const pItem = itemByZoneIdx.get(q.pickupNode);
        if (it.kind === "pickup") {
            for (const preQ of q.prereqAll) {
                if (!completedBefore.has(preQ)) {
                    const pq = zone.questByID.get(preQ);
                    const tIt = pq ? itemByZoneIdx.get(pq.turninNode) : undefined;
                    if (tIt === undefined) return null; // unresolvable prereq
                    pre |= (1 << tIt);
                }
            }
        } else if (it.kind === "objective") {
            if (pItem !== undefined) pre |= (1 << pItem);
        } else if (it.kind === "turnin") {
            if (pItem !== undefined) pre |= (1 << pItem);
            for (const oZoneIdx of q.objNodes) {
                const oIt = itemByZoneIdx.get(oZoneIdx);
                if (oIt !== undefined) pre |= (1 << oIt);
            }
        }
        it.prereqBits = pre;
    }

    // Map unlock edges inside subproblem: qID -> unlocked child item indices
    const unlocksMap = new Map();
    for (const qID of questIDs) {
        const children = [];
        for (const it of items) {
            if (it.kind === "pickup" && it.qRec.prereqAll.includes(qID)) {
                children.push(it.idx);
            }
        }
        unlocksMap.set(qID, children);
    }

    return {
        zone,
        items,
        itemByZoneIdx,
        n: items.length,
        qSet,
        activeSet,
        completedBefore,
        startLocIdx,
        hearthReady,
        freeSlots,
        playerLevel,
        xpPct,
        classUrgentQID,
        unlocksMap,
    };
}

// Physical step work & synergy cost given current state
function evaluateStepPhysics(prob, mask, curLocIdx, hearthAvail, candIdx) {
    const it = prob.items[candIdx];
    const zone = prob.zone;
    const { sec: travelSec, walkSec, mode } = getTravelSecAndMode(zone, curLocIdx, it.locIdx, hearthAvail, zone.hearthLocIdx);

    let effWork = it.workSec;
    let doubleFarmCost = 0;

    // Shared-mob / area physical simulation:
    // If doing an objective, check all other quests in subproblem that overlap this objective:
    // - If quest B is active or picked up in mask (and B's obj not done yet), completing this objective simultaneously advances B (discounting effWork or later B's work cleanly without double counting).
    // - If quest B is executable pickup right now (prereqs met, pickup not in mask) and overlaps this obj with detour feasible, skipping B's pickup before farming wastes doubleFarm seconds!
    if (it.kind === "objective") {
        const syns = zone.synergyByObjIdx.get(it.zn.idx) || [];
        let bestRisk = 0;
        for (const s of syns) {
            if (!prob.qSet.has(s.pQID) || s.pQID === it.qID) continue;
            const bQ = zone.questByID.get(s.pQID);
            const bPickIt = bQ ? prob.itemByZoneIdx.get(bQ.pickupNode) : undefined;
            const bObjAny = bQ ? bQ.objNodes.find((oi) => prob.itemByZoneIdx.has(oi)) : undefined;
            const bObjIt = bObjAny !== undefined ? prob.itemByZoneIdx.get(bObjAny) : undefined;
            const bPicked = prob.activeSet.has(s.pQID) || (bPickIt !== undefined && (mask & (1 << bPickIt)) !== 0);
            const bObjDone = bObjIt !== undefined && (mask & (1 << bObjIt)) !== 0;
            if (!bPicked && !bObjDone && bPickIt !== undefined) {
                // Can pickup B right now or soon?
                const pickBit = prob.items[bPickIt].prereqBits;
                if ((mask & pickBit) === pickBit) {
                    const pLoc = prob.items[bPickIt].locIdx;
                    const detour = zone.walkSec[curLocIdx][pLoc] + zone.walkSec[pLoc][it.locIdx] - walkSec;
                    if (detour <= s.saveSec + 25 && s.saveSec > bestRisk) {
                        bestRisk = s.saveSec;
                    }
                }
            } else if (bPicked && !bObjDone) {
                // Both in log simultaneously -> physical co-progress savings!
                effWork = Math.max(4, effWork - 0.48 * s.saveSec);
            }
        }
        doubleFarmCost = bestRisk;
    }

    // Intra-zone Hearthstone trap cost if field objectives/turnins remain out of hub
    let hearthTrapPenalty = 0;
    if (mode === "hearth") {
        let remField = false;
        for (let k = 0; k < prob.n; k++) {
            if (k !== candIdx && !(mask & (1 << k))) {
                const ok = prob.items[k];
                if (ok.kind !== "pickup" && zone.planarDist[ok.locIdx][zone.hearthLocIdx] > 260) {
                    remField = true;
                    break;
                }
            }
        }
        if (remField) hearthTrapPenalty = 35.0; // additional return trip / opportunity penalty
    }

    // WSPT holding-time reward (Weighted Shortest Processing Time): finishing nearly-complete objectives
    // and turning in ready quests earlier accelerates XP/slot liquidity across remaining steps in the horizon.
    let rewardTie = 0;
    let remOpen = 0;
    for (let k = 0; k < prob.n; k++) {
        if (!(mask & (1 << k))) remOpen++;
    }
    if (it.kind === "turnin") {
        rewardTie -= 1.2 + 0.65 * remOpen;
    } else if (it.kind === "objective" && prob.activeSet.has(it.qID) && it.progress >= 0.45) {
        rewardTie -= Math.min(28.0, it.progress * 30.0);
    }
    const dLvl = (it.qRec.questLevel || prob.playerLevel) - prob.playerLevel;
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

// Track current free quest log slots accurately at bitmask
function countFreeSlotsAtMask(prob, mask) {
    let slots = prob.freeSlots;
    for (let i = 0; i < prob.n; i++) {
        if (mask & (1 << i)) {
            if (prob.items[i].kind === "pickup") slots -= 1;
            else if (prob.items[i].kind === "turnin" && !prob.items[i].qRec.isDirectTurnin) slots += 1;
        }
    }
    return slots;
}

// Exact Held-Karp Bitmask DP Solver: V*(mask, curLocIdx, hearthAvail) -> exact cost-to-go
function solveExactHeldKarpDP(prob) {
    const N = prob.n;
    const FULL = (1 << N) - 1;
    const memo = new Map();

    function dp(mask, curLocIdx, hearthAvail) {
        if (mask === FULL) return 0;
        const key = (mask * 512 + curLocIdx) * 2 + (hearthAvail ? 1 : 0);
        const cached = memo.get(key);
        if (cached !== undefined) return cached;

        const freeSlots = countFreeSlotsAtMask(prob, mask);
        let best = Infinity;
        for (let i = 0; i < N; i++) {
            if (mask & (1 << i)) continue;
            const it = prob.items[i];
            if ((mask & it.prereqBits) !== it.prereqBits) continue;
            if (it.kind === "pickup" && freeSlots <= 0) continue;

            const step = evaluateStepPhysics(prob, mask, curLocIdx, hearthAvail, i);
            const sub = dp(mask | (1 << i), step.nextLocIdx, step.nextHearth);
            const total = step.stepCost + sub;
            if (total < best) best = total;
        }
        if (!Number.isFinite(best)) best = 1e6;
        memo.set(key, best);
        return best;
    }

    function qValues(mask, curLocIdx, hearthAvail) {
        const freeSlots = countFreeSlotsAtMask(prob, mask);
        const qs = [];
        let bestQ = Infinity;
        for (let i = 0; i < N; i++) {
            if (mask & (1 << i)) continue;
            const it = prob.items[i];
            if ((mask & it.prereqBits) !== it.prereqBits) continue;
            if (it.kind === "pickup" && freeSlots <= 0) continue;
            const step = evaluateStepPhysics(prob, mask, curLocIdx, hearthAvail, i);
            const qVal = step.stepCost + dp(mask | (1 << i), step.nextLocIdx, step.nextHearth);
            if (qVal < bestQ) bestQ = qVal;
            qs.push({ candIdx: i, qVal, step });
        }
        for (const q of qs) q.regret = Math.max(0, q.qVal - bestQ);
        return qs;
    }

    return { dp, qValues };
}

// ---------- Exact 28-Feature Extractor (1:1 Parity with Solver/NeuralScorer.lua) ----------
function extractFeatures(prob, mask, curLocIdx, hearthAvail, initLocIdx, minInitHubPickupDistOpt) {
    const N = prob.n;
    const zone = prob.zone;
    const freeSlots = countFreeSlotsAtMask(prob, mask);
    const executable = [];
    let minExecTravel = Infinity;
    let hasLocalActiveWork = false;
    let minLocalHubPickDist = Infinity;
    let remInitHubPickups = 0;

    const hubSweepR = 195;
    // Check if player started in a pickup hub (<=110y & <=12s) and is still near initial hub
    let initNearHubPickup = false;
    if (initLocIdx >= 0) {
        for (let k = 0; k < N; k++) {
            const it = prob.items[k];
            if (it.kind === "pickup" && prob.zone.planarDist[initLocIdx][it.locIdx] <= 110 && zone.walkSec[initLocIdx][it.locIdx] <= 12) {
                initNearHubPickup = true;
                break;
            }
        }
    }
    const nearInitHub = initNearHubPickup && initLocIdx >= 0 && zone.planarDist[initLocIdx][curLocIdx] <= (hubSweepR + 65);

    const execSteps = new Array(N);
    for (let i = 0; i < N; i++) {
        if (mask & (1 << i)) continue;
        const it = prob.items[i];
        if ((mask & it.prereqBits) !== it.prereqBits) continue;
        if (it.kind === "pickup" && freeSlots <= 0) continue;

        const st = getTravelSecAndMode(zone, curLocIdx, it.locIdx, hearthAvail, zone.hearthLocIdx);
        execSteps[i] = st;
        executable.push(i);
        if (st.sec < minExecTravel) minExecTravel = st.sec;

        const dCur = zone.planarDist[curLocIdx][it.locIdx];
        if ((it.kind === "objective" && prob.activeSet.has(it.qID)) || it.kind === "turnin") {
            if (dCur <= 450 && st.sec <= 45) hasLocalActiveWork = true;
        } else if (it.kind === "pickup" && freeSlots > 2) {
            if (dCur <= hubSweepR && st.sec <= 20 && dCur < minLocalHubPickDist) minLocalHubPickDist = dCur;
            if (nearInitHub && zone.planarDist[initLocIdx][it.locIdx] <= hubSweepR && st.sec <= 24) {
                remInitHubPickups++;
            }
        }
    }
    const hasRemInitHubPickup = remInitHubPickups > 0;
    const baseLevelXP = Math.max(1000, prob.playerLevel * 120);

    const featsByCand = new Map();
    for (const i of executable) {
        const it = prob.items[i];
        const st = execSteps[i];
        const dCur = zone.planarDist[curLocIdx][it.locIdx];
        const dInit = initLocIdx >= 0 ? zone.planarDist[initLocIdx][it.locIdx] : Infinity;
        const isAct = prob.activeSet.has(it.qID) || (it.kind !== "pickup" && prob.itemByZoneIdx.get(it.qRec.pickupNode) !== undefined && (mask & (1 << prob.itemByZoneIdx.get(it.qRec.pickupNode))) !== 0);

        // Same-hub neighbors within 85y
        let sameHubN = 0;
        for (const j of executable) {
            if (j === i) continue;
            const jt = prob.items[j];
            if ((jt.kind === "pickup" || jt.kind === "turnin") && zone.planarDist[it.locIdx][jt.locIdx] <= 85) {
                sameHubN++;
            }
        }

        // Overlap save (pickup) & double-farm risk (objective)
        let pickupOvSave = 0;
        let dfRisk = 0;
        if (it.kind === "pickup") {
            const pSyns = zone.synergyByPickupQID.get(it.qID) || [];
            for (const s of pSyns) {
                const oItIdx = prob.itemByZoneIdx.get(s.oIdx);
                if (oItIdx !== undefined && !(mask & (1 << oItIdx))) {
                    const oIt = prob.items[oItIdx];
                    const tCurO = zone.walkSec[curLocIdx][oIt.locIdx];
                    const tPO = zone.walkSec[it.locIdx][oIt.locIdx];
                    const detour = st.sec + tPO - tCurO;
                    const maxDetour = (s.kind === "same_mob" || s.kind === "same_item") ? 95 : 70;
                    if (detour <= maxDetour && s.saveSec + 25 > detour && s.saveSec > pickupOvSave) {
                        pickupOvSave = s.saveSec;
                    }
                }
            }
        } else if (it.kind === "objective") {
            const oSyns = zone.synergyByObjIdx.get(it.zn.idx) || [];
            for (const s of oSyns) {
                const pQ = zone.questByID.get(s.pQID);
                const pItIdx = pQ ? prob.itemByZoneIdx.get(pQ.pickupNode) : undefined;
                if (pItIdx !== undefined && !(mask & (1 << pItIdx)) && executable.includes(pItIdx)) {
                    const pLoc = prob.items[pItIdx].locIdx;
                    const detour = zone.walkSec[curLocIdx][pLoc] + zone.walkSec[pLoc][it.locIdx] - st.walkSec;
                    if (detour <= s.saveSec + 25 && s.saveSec > dfRisk) dfRisk = s.saveSec;
                }
            }
        }

        // Same-hub turnin/pickup holdback penalty
        let holdbackPen = 0;
        if (it.kind === "turnin" && (st.sec > 3.0 || st.mode === "hearth")) {
            for (let k = 0; k < N; k++) {
                if (mask & (1 << k)) continue;
                const w = prob.items[k];
                if (w.kind === "objective" && w.qID !== it.qID) {
                    const wTurnLoc = zone.nodes[w.qRec.turninNode].locIdx;
                    if (zone.planarDist[it.locIdx][wTurnLoc] <= 260) {
                        const tCurW = zone.walkSec[curLocIdx][w.locIdx];
                        const tWHub = zone.walkSec[w.locIdx][it.locIdx];
                        const outbound = st.mode === "hearth" ? zone.walkSec[it.locIdx][w.locIdx] : st.sec;
                        const rtSave = outbound + tWHub - tCurW;
                        if (rtSave > 18 && tCurW <= 120) {
                            holdbackPen = Math.max(holdbackPen, Math.min(135, rtSave + w.workSec));
                        }
                    }
                }
            }
        }

        // Unlock synergy on turnin
        let newlyUnlocked = 0;
        let unlockSyn = 0;
        if (it.kind === "turnin") {
            const kids = prob.unlocksMap.get(it.qID) || [];
            newlyUnlocked = kids.length;
            for (const kidIdx of kids) {
                const kIt = prob.items[kidIdx];
                if (zone.planarDist[it.locIdx][kIt.locIdx] <= 45) unlockSyn = Math.max(unlockSyn, 12);
                const kSyns = zone.synergyByPickupQID.get(kIt.qID) || [];
                for (const ks of kSyns) {
                    const oIdx = prob.itemByZoneIdx.get(ks.oIdx);
                    if (oIdx !== undefined && !(mask & (1 << oIdx))) {
                        unlockSyn = Math.max(unlockSyn, Math.min(60, ks.saveSec));
                    }
                }
            }
        }

        const inInitHubSweep = (hasRemInitHubPickup && it.kind === "pickup" && dInit <= hubSweepR && st.sec <= 24) ? 1 : 0;
        const suppressArea = (hasRemInitHubPickup || minLocalHubPickDist <= 140) && dCur > 220;
        const actNearFocus = (!suppressArea && it.kind === "objective" && holdbackPen === 0 && st.sec <= 35 && (dCur <= 155 || st.sec <= 18)) ? 1 : 0;
        const actMidFocus = (!suppressArea && it.kind === "objective" && holdbackPen === 0 && isAct && st.sec <= 60 && (dCur <= 400 || st.sec <= 40)) ? 1 : 0;

        let slotP = 0;
        if (freeSlots < 6) slotP = clamp((6 - freeSlots) / 6, 0, 1);

        const dLvl = (it.qRec.questLevel || prob.playerLevel) - prob.playerLevel;
        const xpEff = clamp((it.qRec.rewardXP || (zone.level * 110)) / baseLevelXP, 0, 2);
        const decayUrg = (dLvl === -5 || (dLvl === -4 && prob.xpPct >= 0.75)) ? 1 : (dLvl === -4 ? 0.5 : 0);

        let hearthBlocked = 0;
        if (st.mode === "hearth") {
            for (const j of executable) {
                if (j === i) continue;
                const jt = prob.items[j];
                if (jt.kind !== "pickup" && zone.planarDist[jt.locIdx][zone.hearthLocIdx] > 260) {
                    hearthBlocked = 1;
                    break;
                }
            }
        }

        const x = new Float64Array(N_FEATURES);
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

// ---------- Scenario Sampler across All 8 Real Zones ----------
function sampleSubproblem(env, rng, idxSeed) {
    // 25% structured Elderwild-style / archetype samples on Hyjal + Felwood; 75% broad zone cuts
    const zone = (idxSeed % 5 === 0) ? env.zones[0] : env.zones[Math.floor(rng() * env.zones.length)];
    const validQuests = zone.quests.filter((q) => !q.isElite && q.objNodes.length <= 2);
    if (validQuests.length < 4) return null;

    // Pick a seed quest and pull nearby + overlapping + chained quests until 3..5 quests (~8..12 nodes)
    const seedQ = validQuests[Math.floor(rng() * validQuests.length)];
    const chosen = [seedQ.qID];
    const chosenSet = new Set(chosen);
    const seedLoc = zone.nodes[seedQ.pickupNode].locIdx;

    // Add prereq parent/child if present
    for (const p of seedQ.prereqAll) {
        if (zone.questByID.has(p) && !chosenSet.has(p) && chosen.length < 4) {
            chosen.push(p);
            chosenSet.add(p);
        }
    }
    for (const c of seedQ.unlocks) {
        const cq = zone.questByID.get(c);
        if (cq && cq.objNodes.length <= 2 && !chosenSet.has(c) && chosen.length < 4) {
            chosen.push(c);
            chosenSet.add(c);
        }
    }

    // Score remaining quests by proximity/synergy to seed
    const candidates = validQuests.filter((q) => !chosenSet.has(q.qID));
    candidates.sort((a, b) => {
        const da = zone.planarDist[seedLoc][zone.nodes[a.pickupNode].locIdx];
        const db = zone.planarDist[seedLoc][zone.nodes[b.pickupNode].locIdx];
        return da - db;
    });
    const poolSlice = candidates.slice(0, Math.min(candidates.length, 14));
    while (chosen.length < 4 && poolSlice.length > 0) {
        const pickIdx = Math.floor(rng() * poolSlice.length);
        const q = poolSlice.splice(pickIdx, 1)[0];
        if (!chosenSet.has(q.qID)) {
            let prereqsOk = true;
            for (const p of q.prereqAll) {
                if (!chosenSet.has(p) && zone.questByID.has(p)) {
                    if (chosen.length + 1 <= 5) {
                        chosen.push(p);
                        chosenSet.add(p);
                    } else {
                        prereqsOk = false;
                    }
                }
            }
            if (prereqsOk) {
                chosen.push(q.qID);
                chosenSet.add(q.qID);
            }
        }
    }

    // Determine active subset (make sure prereqs are satisfied for active quests)
    const activeSet = new Set();
    const completedBefore = new Set();
    for (const qID of chosen) {
        const q = zone.questByID.get(qID);
        for (const p of q.prereqAll) {
            if (!chosenSet.has(p)) completedBefore.add(p);
        }
        const prereqDone = q.prereqAll.every((p) => !chosenSet.has(p) || completedBefore.has(p));
        if (prereqDone && rng() < 0.45) {
            activeSet.add(qID);
        }
    }

    const progressMap = new Map();
    for (const qID of activeSet) {
        const q = zone.questByID.get(qID);
        if (q.objNodes.length > 0 && rng() < 0.65) {
            const frac = rng() < 0.35 ? (0.80 + rng() * 0.16) : (0.20 + rng() * 0.55);
            progressMap.set(q.objNodes[0], Math.min(0.96, frac));
        }
    }

    let startLocIdx = (rng() < 0.42) ? zone.nodes[seedQ.pickupNode].locIdx
        : (rng() < 0.45 && zone.hearthLocIdx >= 0 ? zone.hearthLocIdx : Math.floor(rng() * zone.locs.length));
    let forceFarHearth = false;
    if (idxSeed % 7 === 0 && zone.hearthLocIdx >= 0) {
        // Long-distance / cave-hearthstone regime (>550y from hearth)
        let bestFar = startLocIdx, maxD = -1;
        for (let li = 0; li < zone.locs.length; li++) {
            const dH = zone.planarDist[li][zone.hearthLocIdx];
            if (dH > maxD) { maxD = dH; bestFar = li; }
        }
        startLocIdx = bestFar;
        forceFarHearth = true;
    }

    return buildScenarioSubproblem(zone, {
        questIDs: chosen,
        activeSet,
        completedBefore,
        progressMap,
        startLocIdx,
        hearthReady: forceFarHearth || (rng() < 0.40),
        freeSlots: rng() < 0.15 ? (1 + Math.floor(rng() * 4)) : (10 + Math.floor(rng() * 20)),
        playerLevel: zone.level + Math.floor(rng() * 5) - 1,
        xpPct: rng(),
        classUrgentQID: rng() < 0.08 ? chosen[0] : null,
    });
}

// ---------- Residual-Linear + 2-Hidden-Layer MLP Model + AdamW ----------
function createModel(rng) {
    const scale1 = Math.sqrt(2 / N_FEATURES);
    const scale2 = Math.sqrt(2 / H1_DIM);
    const scale3 = Math.sqrt(1 / H2_DIM);
    const initArr = (n, s) => {
        const a = new Float64Array(n);
        for (let i = 0; i < n; i++) a[i] = (rng() * 2 - 1) * s;
        return a;
    };
    const params = {
        wLin: new Float64Array(N_FEATURES),
        W1: initArr(H1_DIM * N_FEATURES, scale1),
        b1: new Float64Array(H1_DIM),
        W2: initArr(H2_DIM * H1_DIM, scale2),
        b2: new Float64Array(H2_DIM),
        W3: initArr(H2_DIM, scale3),
        b3: new Float64Array(1),
    };
    const opt = {};
    for (const [k, v] of Object.entries(params)) {
        opt[k] = { m: new Float64Array(v.length), v: new Float64Array(v.length), g: new Float64Array(v.length) };
    }
    return { params, opt, step: 0 };
}

function forwardOne(params, x, cache) {
    let lin = 0;
    for (let i = 0; i < N_FEATURES; i++) lin += params.wLin[i] * x[i];

    const h1 = cache ? cache.h1 : new Float64Array(H1_DIM);
    const z1 = cache ? cache.z1 : null;
    for (let j = 0; j < H1_DIM; j++) {
        let s = params.b1[j];
        const off = j * N_FEATURES;
        for (let i = 0; i < N_FEATURES; i++) s += params.W1[off + i] * x[i];
        if (z1) z1[j] = s;
        h1[j] = s > 0 ? s : 0;
    }

    const h2 = cache ? cache.h2 : new Float64Array(H2_DIM);
    const z2 = cache ? cache.z2 : null;
    for (let k = 0; k < H2_DIM; k++) {
        let s = params.b2[k];
        const off = k * H1_DIM;
        for (let j = 0; j < H1_DIM; j++) s += params.W2[off + j] * h1[j];
        if (z2) z2[k] = s;
        h2[k] = s > 0 ? s : 0;
    }

    let mlpOut = params.b3[0];
    for (let k = 0; k < H2_DIM; k++) mlpOut += params.W3[k] * h2[k];
    return lin + mlpOut;
}

function zeroGrads(model) {
    for (const o of Object.values(model.opt)) o.g.fill(0);
}

function backwardAdd(model, x, dLossOut) {
    const p = model.params;
    const g = model.opt;
    const c = {
        h1: new Float64Array(H1_DIM),
        z1: new Float64Array(H1_DIM),
        h2: new Float64Array(H2_DIM),
        z2: new Float64Array(H2_DIM),
    };
    forwardOne(p, x, c);

    for (let i = 0; i < N_FEATURES; i++) g.wLin.g[i] += dLossOut * x[i];
    g.b3.g[0] += dLossOut;

    const dh2 = new Float64Array(H2_DIM);
    for (let k = 0; k < H2_DIM; k++) {
        g.W3.g[k] += dLossOut * c.h2[k];
        dh2[k] = c.z2[k] > 0 ? dLossOut * p.W3[k] : 0;
    }

    const dh1 = new Float64Array(H1_DIM);
    for (let k = 0; k < H2_DIM; k++) {
        const dk = dh2[k];
        g.b2.g[k] += dk;
        const off = k * H1_DIM;
        for (let j = 0; j < H1_DIM; j++) {
            g.W2.g[off + j] += dk * c.h1[j];
            dh1[j] += dk * p.W2[off + j];
        }
    }

    for (let j = 0; j < H1_DIM; j++) {
        if (c.z1[j] > 0) {
            const dj = dh1[j];
            g.b1.g[j] += dj;
            const off = j * N_FEATURES;
            for (let i = 0; i < N_FEATURES; i++) {
                g.W1.g[off + i] += dj * x[i];
            }
        }
    }
}

function adamWStep(model, batchCount, lr, weightDecay = 1e-4) {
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

function collectStateRecordsFromSubproblem(prob, solver, recordsOut, maxStatesPerProb = 4) {
    // Follow Teacher from initial mask + 1 random branch state
    const states = [{ mask: 0, curLocIdx: prob.startLocIdx, hearthAvail: prob.hearthReady }];
    let curMask = 0;
    let curLoc = prob.startLocIdx;
    let curHearth = prob.hearthReady;
    const full = (1 << prob.n) - 1;
    let guard = 0;
    while (curMask !== full && states.length < maxStatesPerProb && guard < prob.n) {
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
        const featMap = extractFeatures(prob, s.mask, s.curLocIdx, s.hearthAvail, prob.startLocIdx);
        const cands = [];
        for (const q of qs) {
            const f = featMap.get(q.candIdx);
            if (f) cands.push({ feat: f, regret: Math.min(250, q.regret), isBest: q.regret <= 0.25 });
        }
        if (cands.length >= 2) recordsOut.push({ cands });
    }
}

function evaluateValidationSet(model, valRecords) {
    let top1 = 0;
    let top2 = 0;
    let regretSum = 0;
    let lossSum = 0;
    let candCount = 0;

    for (const st of valRecords) {
        let bestPredIdx = 0;
        let bestPredScore = Infinity;
        for (let i = 0; i < st.cands.length; i++) {
            const pred = forwardOne(model.params, st.cands[i].feat, null);
            const hg = huberGrad(pred - st.cands[i].regret, 10.0);
            lossSum += hg.loss;
            candCount++;
            if (pred < bestPredScore) {
                bestPredScore = pred;
                bestPredIdx = i;
            }
        }
        const chosenRegret = st.cands[bestPredIdx].regret;
        regretSum += chosenRegret;
        if (chosenRegret <= 1.0) top1++;
        if (chosenRegret <= 4.0) top2++;
    }
    return {
        states: valRecords.length,
        top1Acc: Number(((top1 / Math.max(1, valRecords.length)) * 100).toFixed(2)),
        nearOptimalAcc: Number(((top2 / Math.max(1, valRecords.length)) * 100).toFixed(2)),
        meanRegretSec: Number((regretSum / Math.max(1, valRecords.length)).toFixed(3)),
        meanHuberLoss: Number((lossSum / Math.max(1, candCount)).toFixed(3)),
    };
}

function trainEpochs(model, trainRecords, valRecords, epochs, lrStart, rng, historyOut, roundLabel, bestTracker) {
    const batchSize = 64;
    const indices = new Int32Array(trainRecords.length);
    for (let i = 0; i < trainRecords.length; i++) indices[i] = i;

    for (let ep = 1; ep <= epochs; ep++) {
        // Fisher-Yates shuffle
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
                for (let k = 1; k < m; k++) {
                    if (st.cands[k].regret < st.cands[bestGTIdx].regret) bestGTIdx = k;
                }
                const preds = new Float64Array(m);
                const logits = new Float64Array(m);
                let maxLogit = -Infinity;
                const tau = 4.0;
                for (let k = 0; k < m; k++) {
                    const p = forwardOne(model.params, st.cands[k].feat, null);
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
                    const targetP = (k === bestGTIdx) ? 1.0 : 0.0;
                    // Gradient of tau * CE(-pred/tau) wrt pred is (targetP - pk)
                    const ceGrad = (targetP - pk) * 3.5;
                    const hg = huberGrad(pred - c.regret, 8.0);
                    let gOut = hg.grad * 0.25 + ceGrad;
                    if (k !== bestGTIdx && c.regret > 1.0) {
                        const desiredMargin = Math.min(18.0, 1.2 + 0.30 * c.regret);
                        if ((pred - preds[bestGTIdx]) < desiredMargin) {
                            gOut -= 1.2;
                        }
                    }
                    if (Math.abs(gOut) > 1e-9) {
                        backwardAdd(model, c.feat, gOut);
                    }
                    bOps++;
                }
            }
            adamWStep(model, Math.max(1, bOps), lr, 1.5e-4);
        }

        if (ep === 1 || ep % 5 === 0 || ep === epochs) {
            const m = evaluateValidationSet(model, valRecords);
            historyOut.push({ round: roundLabel, epoch: ep, trainStates: trainRecords.length, ...m });
            if (bestTracker) {
                const score = m.top1Acc - 0.8 * m.meanRegretSec;
                if (score > bestTracker.score) {
                    bestTracker.score = score;
                    bestTracker.metric = m;
                    bestTracker.params = {};
                    for (const [k, v] of Object.entries(model.params)) {
                        bestTracker.params[k] = new Float64Array(v);
                    }
                }
            }
        }
    }
}

// ---------- Full-Zone Connected-Graph Simulation Benchmarks (for Dashboard + Validation) ----------
function simulateFullZoneRoute(zone, policyName, model, opts = {}) {
    // Select 10 interconnected level-appropriate non-elite quests around the zone hub
    const eligible = zone.quests.filter((q) => !q.isElite && q.objNodes.length <= 2);
    const seedLoc = zone.hearthLocIdx;
    const ranked = [...eligible].sort((a, b) => {
        const da = zone.planarDist[seedLoc][zone.nodes[a.pickupNode].locIdx];
        const db = zone.planarDist[seedLoc][zone.nodes[b.pickupNode].locIdx];
        return da - db;
    });
    const chosenQuests = [];
    const chosenQSet = new Set();
    for (const q of ranked) {
        if (chosenQuests.length >= 10) break;
        let ok = true;
        for (const p of q.prereqAll) {
            if (!chosenQSet.has(p) && zone.questByID.has(p)) ok = false;
        }
        if (ok) {
            chosenQuests.push(q);
            chosenQSet.add(q.qID);
        }
    }

    // Subproblem over top 4 quests for Exact Teacher vs Neural vs Classic comparison, plus full 10-quest tour
    // Build full node list for the 10 chosen quests (up to ~30 steps), seed quest 0 active!
    const activeQ = new Set(chosenQuests.length > 0 ? [chosenQuests[0].qID] : []);
    const allNodes = [];
    const nodeByZIdx = new Map();
    for (const q of chosenQuests) {
        if (!activeQ.has(q.qID)) {
            const pn = zone.nodes[q.pickupNode];
            const idx = allNodes.length;
            nodeByZIdx.set(pn.idx, idx);
            allNodes.push({ idx, zn: pn, kind: "pickup", qID: q.qID, locIdx: pn.locIdx, workSec: pn.workSec, qRec: q });
        }
        for (const oi of q.objNodes) {
            const on = zone.nodes[oi];
            const idx = allNodes.length;
            nodeByZIdx.set(on.idx, idx);
            allNodes.push({ idx, zn: on, kind: "objective", qID: q.qID, locIdx: on.locIdx, workSec: on.workSec, qRec: q });
        }
        const tn = zone.nodes[q.turninNode];
        const ti = allNodes.length;
        nodeByZIdx.set(tn.idx, ti);
        allNodes.push({ idx: ti, zn: tn, kind: "turnin", qID: q.qID, locIdx: tn.locIdx, workSec: tn.workSec, qRec: q });
    }

    const doneZ = new Set();
    const simActive = new Set(activeQ);
    let curLoc = seedLoc;
    let hearthReady = false;
    let cumTravel = 0;
    let cumWork = 0;
    let cumDist = 0;
    let doubleFarmSaved = 0;
    const steps = [];

    const isExec = (n) => {
        if (doneZ.has(n.idx)) return false;
        if (n.kind === "pickup") return n.qRec.prereqAll.every((p) => !chosenQSet.has(p) || doneZ.has(nodeByZIdx.get(zone.questByID.get(p).turninNode)));
        if (n.kind === "objective") return simActive.has(n.qID);
        if (n.kind === "turnin") {
            return simActive.has(n.qID) && n.qRec.objNodes.every((oi) => doneZ.has(nodeByZIdx.get(oi)));
        }
        return false;
    };

    // Build rolling feature probe over remaining executable + immediate successor slice (<=12 nodes)
    while (steps.length < allNodes.length) {
        const execList = allNodes.filter(isExec);
        if (execList.length === 0) break;

        let chosenNode = execList[0];
        if (policyName === "neural_beam" || policyName === "neural_greedy") {
            // Build local window problem prioritizing executable nodes + closest remaining steps (<=12 nodes)
            const windowNodes = [...execList];
            const remOthers = allNodes.filter((c) => !doneZ.has(c.idx) && !windowNodes.includes(c));
            remOthers.sort((a, b) => zone.walkSec[curLoc][a.locIdx] - zone.walkSec[curLoc][b.locIdx]);
            for (const cand of remOthers) {
                if (windowNodes.length >= 12) break;
                windowNodes.push(cand);
            }
            const subProb = {
                zone,
                items: windowNodes.map((n, wi) => ({
                    idx: wi, zn: n.zn, kind: n.kind, qID: n.qID, locIdx: n.locIdx, workSec: n.workSec,
                    progress: 0, qRec: n.qRec, prereqBits: 0, origIdx: n.idx,
                })),
                itemByZoneIdx: new Map(),
                n: windowNodes.length,
                qSet: chosenQSet,
                activeSet: simActive,
                completedBefore: new Set(),
                startLocIdx: seedLoc,
                hearthReady,
                freeSlots: 24,
                playerLevel: zone.level,
                xpPct: 0.25,
                classUrgentQID: null,
                unlocksMap: new Map(),
            };
            for (let wi = 0; wi < subProb.items.length; wi++) {
                subProb.itemByZoneIdx.set(subProb.items[wi].zn.idx, wi);
                subProb.unlocksMap.set(subProb.items[wi].qID, []);
            }
            for (let wi = 0; wi < subProb.items.length; wi++) {
                const it = subProb.items[wi];
                if (it.kind !== "pickup") {
                    const pWi = subProb.itemByZoneIdx.get(it.qRec.pickupNode);
                    if (pWi !== undefined) it.prereqBits |= (1 << pWi);
                }
                if (it.kind === "turnin") {
                    for (const oi of it.qRec.objNodes) {
                        const oWi = subProb.itemByZoneIdx.get(oi);
                        if (oWi !== undefined) it.prereqBits |= (1 << oWi);
                    }
                }
            }
            const feats = extractFeatures(subProb, 0, curLoc, hearthReady, seedLoc);
            let bestScore = Infinity;
            let bestWi = 0;
            for (const [wi, f] of feats.entries()) {
                const sc = forwardOne(model.params, f, null);
                if (sc < bestScore) { bestScore = sc; bestWi = wi; }
            }
            chosenNode = windowNodes[bestWi];
        } else if (policyName === "classic_heuristic") {
            let bestScore = Infinity;
            const hasHubPick = execList.some((c) => c.kind === "pickup" && zone.planarDist[curLoc][c.locIdx] <= 195 && zone.walkSec[curLoc][c.locIdx] <= 20);
            for (const c of execList) {
                const t = zone.walkSec[curLoc][c.locIdx];
                const d = zone.planarDist[curLoc][c.locIdx];
                let sc = t + (c.kind === "turnin" ? -14 : (c.kind === "pickup" && t <= 12 ? -4 : 0));
                if (hasHubPick && c.kind === "pickup" && d <= 195) sc += -20 + 0.05 * d;
                if (c.kind === "pickup") {
                    const pSyns = zone.synergyByPickupQID.get(c.qID) || [];
                    let maxS = 0;
                    for (const s of pSyns) if (s.saveSec > maxS) maxS = s.saveSec;
                    sc -= Math.min(60, maxS);
                }
                if (sc < bestScore) { bestScore = sc; chosenNode = c; }
            }
        } else if (policyName === "teacher_windowed") {
            // 10-step exact Held-Karp DP lookahead over nearest ready/active subset
            const slice = [...execList].slice(0, 10);
            const sliceMap = new Map(slice.map((n, wi) => [n.zn.idx, wi]));
            const subProb = {
                zone,
                items: slice.map((n, wi) => ({
                    idx: wi, zn: n.zn, kind: n.kind, qID: n.qID, locIdx: n.locIdx, workSec: n.workSec,
                    progress: 0, qRec: n.qRec, prereqBits: 0,
                })),
                itemByZoneIdx: sliceMap,
                n: slice.length,
                qSet: chosenQSet,
                activeSet: simActive,
                completedBefore: new Set(),
                startLocIdx: seedLoc,
                hearthReady,
                freeSlots: 24,
                playerLevel: zone.level,
                xpPct: 0.25,
                classUrgentQID: null,
                unlocksMap: new Map(slice.map((n) => [n.qID, []])),
            };
            const teacher = solveExactHeldKarpDP(subProb);
            const qs = teacher.qValues(0, curLoc, hearthReady);
            qs.sort((a, b) => a.qVal - b.qVal);
            if (qs.length > 0) chosenNode = slice[qs[0].candIdx];
        }

        // Physical transition update
        const tr = getTravelSecAndMode(zone, curLoc, chosenNode.locIdx, hearthReady, zone.hearthLocIdx);
        const distStep = zone.planarDist[curLoc][chosenNode.locIdx];
        let effW = chosenNode.workSec;
        if (chosenNode.kind === "objective") {
            const syns = zone.synergyByObjIdx.get(chosenNode.zn.idx) || [];
            for (const s of syns) {
                if (simActive.has(s.pQID) && s.pQID !== chosenNode.qID) {
                    const bQ = zone.questByID.get(s.pQID);
                    const bObjDone = bQ && bQ.objNodes.every((oi) => doneZ.has(nodeByZIdx.get(oi)));
                    if (!bObjDone) {
                        const save = 0.45 * s.saveSec;
                        effW = Math.max(4, effW - save);
                        doubleFarmSaved += save;
                        break;
                    }
                }
            }
        }
        cumTravel += tr.sec;
        cumWork += effW;
        cumDist += distStep;
        if (chosenNode.kind === "pickup") simActive.add(chosenNode.qID);
        else if (chosenNode.kind === "turnin") simActive.delete(chosenNode.qID);
        doneZ.add(chosenNode.idx);
        curLoc = chosenNode.locIdx;
        if (tr.mode === "hearth") hearthReady = false;

        const pt = zone.locs[chosenNode.locIdx];
        steps.push({
            id: chosenNode.zn.id,
            kind: chosenNode.kind,
            qID: chosenNode.qID,
            name: chosenNode.qRec.name,
            x: pt.x,
            y: pt.y,
            cumTravelSec: Number(cumTravel.toFixed(1)),
            cumTotalSec: Number((cumTravel + cumWork).toFixed(1)),
            cumYards: Math.round(cumDist),
        });
    }

    // Optional precedence-safe 2-opt window polish on neural_beam using same exact simulator travel cost
    if (policyName === "neural_beam" && steps.length >= 4) {
        const nodeByID = new Map(allNodes.map((n) => [n.zn.id, n]));
        for (let pass = 0; pass < 2; pass++) {
            let improved = false;
            const lim = Math.min(steps.length, 16);
            const isValidPref = (seq) => {
                const seenPick = new Set();
                const seenObj = new Set();
                const startedAct = new Set(activeQ);
                for (const s of seq) {
                    const n = nodeByID.get(s.id);
                    if (n.kind === "pickup") seenPick.add(n.qID);
                    else if (n.kind === "objective") {
                        if (!startedAct.has(n.qID) && !seenPick.has(n.qID)) return false;
                        seenObj.add(n.zn.id);
                    } else if (n.kind === "turnin") {
                        if (!startedAct.has(n.qID) && !seenPick.has(n.qID)) return false;
                        for (const oi of n.qRec.objNodes) {
                            if (!seenObj.has(zone.nodes[oi].id)) return false;
                        }
                    }
                }
                return true;
            };
            const evalSeq = (seq) => {
                let cL = seedLoc, tSum = 0;
                for (const s of seq) {
                    const n = nodeByID.get(s.id);
                    tSum += zone.walkSec[cL][n.locIdx];
                    cL = n.locIdx;
                }
                return tSum;
            };
            let bestT = evalSeq(steps.slice(0, lim));
            for (let i = 0; i < lim - 1; i++) {
                for (let j = i + 1; j < lim; j++) {
                    const cand = steps.slice(0, lim);
                    const seg = cand.slice(i, j + 1).reverse();
                    cand.splice(i, j - i + 1, ...seg);
                    if (isValidPref(cand)) {
                        const ct = evalSeq(cand);
                        if (ct < bestT - 3.0) {
                            for (let k = 0; k < lim; k++) steps[k] = cand[k];
                            bestT = ct;
                            improved = true;
                        }
                    }
                }
            }
            if (!improved) break;
        }
        // Recompute cumulative times cleanly after polish
        const nodeByID2 = new Map(allNodes.map((n) => [n.zn.id, n]));
        let cL = seedLoc, tC = 0, wC = 0, dC = 0;
        const logAct = new Set(activeQ);
        const doneO = new Set();
        doubleFarmSaved = 0;
        for (const s of steps) {
            const n = nodeByID2.get(s.id);
            tC += zone.walkSec[cL][n.locIdx];
            dC += zone.planarDist[cL][n.locIdx];
            let ew = n.workSec;
            if (n.kind === "objective") {
                for (const syn of (zone.synergyByObjIdx.get(n.zn.idx) || [])) {
                    if (logAct.has(syn.pQID) && syn.pQID !== n.qID) {
                        const save = 0.45 * syn.saveSec;
                        ew = Math.max(4, ew - save);
                        doubleFarmSaved += save;
                        break;
                    }
                }
                doneO.add(n.zn.idx);
            } else if (n.kind === "pickup") logAct.add(n.qID);
            else if (n.kind === "turnin") logAct.delete(n.qID);
            wC += ew;
            cL = n.locIdx;
            s.cumTravelSec = Number(tC.toFixed(1));
            s.cumTotalSec = Number((tC + wC).toFixed(1));
            s.cumYards = Math.round(dC);
        }
        cumTravel = tC;
        cumWork = wC;
        cumDist = dC;
    }

    return {
        policy: policyName,
        stepCount: steps.length,
        travelSec: Number(cumTravel.toFixed(1)),
        workSec: Number(cumWork.toFixed(1)),
        totalSec: Number((cumTravel + cumWork).toFixed(1)),
        totalYards: Math.round(cumDist),
        doubleFarmSavedSec: Number(doubleFarmSaved.toFixed(1)),
        steps,
    };
}

// ---------- Export Data/ModelWeights.lua ----------
function writeLuaWeights(model, summary) {
    const round6 = (v) => Number(v.toFixed(6));
    const fmtArr = (arr) => {
        const parts = [];
        for (let i = 0; i < arr.length; i++) parts.push(String(round6(arr[i])));
        return `{ ${parts.join(", ")} }`;
    };
    const p = model.params;
    const lines = [
        "-- Auto-generated by tools/ml/train_neural_solver.mjs — do not hand-edit.",
        "-- Residual-Linear + MLP (28 -> 32 ReLU -> 16 ReLU -> 1) predicting Held-Karp DP regret seconds.",
        "local _, CR = ...",
        "CR = CR or _G.ChronoRoute",
        "",
        "CR.ModelWeights = {",
        `    version = 1,`,
        `    nFeatures = ${N_FEATURES},`,
        `    h1Dim = ${H1_DIM},`,
        `    h2Dim = ${H2_DIM},`,
        `    trainedAt = ${JSON.stringify(new Date().toISOString())},`,
        `    metrics = { top1Acc = ${summary.top1Acc}, nearOptimalAcc = ${summary.nearOptimalAcc}, meanRegretSec = ${summary.meanRegretSec}, valStates = ${summary.states} },`,
        `    featureNames = { ${FEATURE_NAMES.map((n) => JSON.stringify(n)).join(", ")} },`,
        `    wLin = ${fmtArr(p.wLin)},`,
        `    W1 = ${fmtArr(p.W1)},`,
        `    b1 = ${fmtArr(p.b1)},`,
        `    W2 = ${fmtArr(p.W2)},`,
        `    b2 = ${fmtArr(p.b2)},`,
        `    W3 = ${fmtArr(p.W3)},`,
        `    b3 = ${round6(p.b3[0])},`,
        "}",
        "",
    ];
    fs.writeFileSync(WEIGHTS_OUT, lines.join("\n"), "utf8");
}

function main() {
    const flags = parseCliFlags(process.argv.slice(2));
    const rng = makeRng(flags.seed);
    console.log("Exporting real Forever Connected-Graph physics environment...");
    const env = loadSimEnv();

    console.log("Sampling training & validation episodes and running Exact Held-Karp Bitmask DP Teacher...");
    const t0 = Date.now();
    const trainRecords = [];
    const valRecords = [];

    let attempts = 0;
    while ((trainRecords.length < 2800 || valRecords.length < 450) && attempts < 5000) {
        attempts++;
        const prob = sampleSubproblem(env, rng, attempts);
        if (!prob) continue;
        const solver = solveExactHeldKarpDP(prob);
        const dest = (valRecords.length < 450 && attempts % 6 === 0) ? valRecords : trainRecords;
        collectStateRecordsFromSubproblem(prob, solver, dest, 4);
    }
    const dpMs = Date.now() - t0;
    console.log(`Generated ${trainRecords.length} train + ${valRecords.length} val state-action records in ${dpMs} ms.`);

    const model = createModel(rng);
    const history = [];
    const bestTracker = { score: -Infinity, metric: null, params: null };

    console.log("Training Round 0 (Imitation on Exact Held-Karp DP Teacher)...");
    trainEpochs(model, trainRecords, valRecords, flags.epochs, 0.012, rng, history, "Init Imitation", bestTracker);
    let lastMetric = history[history.length - 1];
    console.log(`  Round 0 Val: Top1=${lastMetric.top1Acc}%, NearOpt(<=4s)=${lastMetric.nearOptimalAcc}%, MeanRegret=${lastMetric.meanRegretSec}s`);

    // DAgger Rounds 1..rounds
    const daggerStats = [{ round: 0, addedStates: trainRecords.length, ...lastMetric }];
    for (let r = 1; r <= flags.rounds; r++) {
        let added = 0;
        for (let ep = 0; ep < 260; ep++) {
            const prob = sampleSubproblem(env, rng, r * 10000 + ep);
            if (!prob) continue;
            const solver = solveExactHeldKarpDP(prob);
            let curMask = 0, curLoc = prob.startLocIdx, curHearth = prob.hearthReady;
            const full = (1 << prob.n) - 1;
            let guard = 0;
            while (curMask !== full && guard < prob.n) {
                guard++;
                const feats = extractFeatures(prob, curMask, curLoc, curHearth, prob.startLocIdx);
                if (feats.size <= 1) break;
                let bestPred = Infinity, chosenIdx = -1;
                for (const [ci, f] of feats.entries()) {
                    const sc = forwardOne(model.params, f, null);
                    if (sc < bestPred) { bestPred = sc; chosenIdx = ci; }
                }
                const qs = solver.qValues(curMask, curLoc, curHearth);
                const chosenQ = qs.find((q) => q.candIdx === chosenIdx);
                if (chosenQ && chosenQ.regret > 1.0 && qs.length >= 2) {
                    const cands = [];
                    for (const q of qs) {
                        const f = feats.get(q.candIdx);
                        if (f) cands.push({ feat: f, regret: Math.min(250, q.regret), isBest: q.regret <= 0.25 });
                    }
                    if (cands.length >= 2) {
                        trainRecords.push({ cands });
                        added++;
                    }
                }
                if (chosenQ) {
                    curMask |= (1 << chosenQ.candIdx);
                    curLoc = chosenQ.step.nextLocIdx;
                    curHearth = chosenQ.step.nextHearth;
                } else break;
            }
        }
        trainEpochs(model, trainRecords, valRecords, Math.max(15, Math.round(flags.epochs * 0.65)), 0.008 / r, rng, history, `DAgger Round ${r}`, bestTracker);
        lastMetric = history[history.length - 1];
        daggerStats.push({ round: r, addedStates: added, totalStates: trainRecords.length, ...lastMetric });
        console.log(`  DAgger Round ${r} (+${added} states -> ${trainRecords.length}): Top1=${lastMetric.top1Acc}%, NearOpt=${lastMetric.nearOptimalAcc}%, MeanRegret=${lastMetric.meanRegretSec}s`);
    }

    if (bestTracker.params) {
        model.params = bestTracker.params;
        lastMetric = bestTracker.metric;
        console.log(`  Restored peak validation checkpoint: Top1=${lastMetric.top1Acc}%, NearOpt=${lastMetric.nearOptimalAcc}%, MeanRegret=${lastMetric.meanRegretSec}s`);
    }

    // Compute Feature Importances (|wLin| + average validation permutation regret delta)
    const baseRegret = evaluateValidationSet(model, valRecords).meanRegretSec;
    const featImp = [];
    for (let fi = 0; fi < N_FEATURES; fi++) {
        // Compute std * |wLin| + permutation impact
        let sumAbs = 0;
        let regretDelta = 0;
        for (let si = 0; si < Math.min(200, valRecords.length); si++) {
            const st = valRecords[si];
            let bScore = Infinity, bIdx = 0;
            let pScore = Infinity, pIdx = 0;
            const otherFeat = valRecords[(si + 17) % valRecords.length].cands[0].feat[fi];
            for (let k = 0; k < st.cands.length; k++) {
                const f = st.cands[k].feat;
                const sc0 = forwardOne(model.params, f, null);
                if (sc0 < bScore) { bScore = sc0; bIdx = k; }
                const orig = f[fi];
                f[fi] = otherFeat;
                const sc1 = forwardOne(model.params, f, null);
                f[fi] = orig;
                if (sc1 < pScore) { pScore = sc1; pIdx = k; }
            }
            regretDelta += Math.max(0, st.cands[pIdx].regret - st.cands[bIdx].regret);
            sumAbs += Math.abs(model.params.wLin[fi] * st.cands[0].feat[fi]);
        }
        featImp.push({
            index: fi + 1,
            name: FEATURE_NAMES[fi],
            wLin: Number(model.params.wLin[fi].toFixed(3)),
            permRegretSec: Number((regretDelta / Math.max(1, Math.min(200, valRecords.length))).toFixed(3)),
            linMag: Number((sumAbs / Math.max(1, Math.min(200, valRecords.length))).toFixed(3)),
        });
    }
    featImp.sort((a, b) => (b.permRegretSec * 10 + b.linMag) - (a.permRegretSec * 10 + a.linMag));

    // Benchmark full-zone playthroughs on 5 key Forever zones
    const benchmarkZones = [];
    for (const zi of [0, 1, 2, 3, 4]) {
        const z = env.zones[zi];
        const hearthPt = z.locs[z.hearthLocIdx] || { x: 50, y: 50 };
        const teacherSim = simulateFullZoneRoute(z, "teacher_windowed", model);
        const neuralBeamSim = simulateFullZoneRoute(z, "neural_beam", model);
        const neuralGreedySim = simulateFullZoneRoute(z, "neural_greedy", model);
        const classicSim = simulateFullZoneRoute(z, "classic_heuristic", model);
        benchmarkZones.push({
            uiMapID: z.uiMapID,
            name: z.name,
            level: z.level,
            questCount: z.quests.length,
            synergyCount: z.synergies.length,
            hearth: hearthPt,
            results: {
                teacher: teacherSim,
                neuralBeam: neuralBeamSim,
                neuralGreedy: neuralGreedySim,
                classic: classicSim,
            },
        });
        console.log(
            `  Zone Benchmark [${z.name}]: Teacher=${teacherSim.totalSec}s | Neural+SOP=${neuralBeamSim.totalSec}s | GreedyNeural=${neuralGreedySim.totalSec}s | Classic=${classicSim.totalSec}s`
        );
    }

    writeLuaWeights(model, lastMetric);
    const luaSizeKB = Number((fs.statSync(WEIGHTS_OUT).size / 1024).toFixed(2));

    const metricsPayload = {
        generatedAt: new Date().toISOString(),
        architecture: {
            name: "Residual-Linear + 2-Hidden-Layer MLP (DAG + SOP Hybrid)",
            nFeatures: N_FEATURES,
            h1Dim: H1_DIM,
            h2Dim: H2_DIM,
            paramCount: N_FEATURES + H1_DIM * N_FEATURES + H1_DIM + H2_DIM * H1_DIM + H2_DIM + H2_DIM + 1,
            luaWeightsKB: luaSizeKB,
        },
        dataset: {
            zonesCount: env.zones.length,
            totalQuests: env.zones.reduce((a, z) => a + z.quests.length, 0),
            totalNodes: env.zones.reduce((a, z) => a + z.nodes.length, 0),
            totalSynergies: env.zones.reduce((a, z) => a + z.synergies.length, 0),
            trainStates: trainRecords.length,
            valStates: valRecords.length,
            dpSolveMs: dpMs,
        },
        finalMetrics: lastMetric,
        history,
        daggerStats,
        featureImportances: featImp,
        benchmarkZones,
    };
    fs.mkdirSync(path.dirname(flags.metricsOut), { recursive: true });
    fs.writeFileSync(flags.metricsOut, JSON.stringify(metricsPayload, null, 2), "utf8");
    console.log(`Exported ${WEIGHTS_OUT} (${luaSizeKB} KB) & ${flags.metricsOut}`);
}

main();
