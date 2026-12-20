#!/usr/bin/env node
// Decoupled 4-way Lua Multi-Scale Acceptance Gate for ChronoRoute Neural Model Weights.
// Evaluates all 4 (Micro x Macro) combinations on the real Lua 5.1 RouteSolver stack via
// tools/sim_multiscale_loops.lua and optionally promotes the winning combination.
//
// Usage:
//   node tools/ml/gate_model_weights.mjs --baseline=<path> --candidate=<path> [--out-dir=<dir>] [--apply=<targetPath>] [--scale=all]

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CHRONO_ROOT = path.resolve(__dirname, "..", "..");
const LUA_BIN = path.resolve(CHRONO_ROOT, "..", "..", "..", "..", "_addon_manager", "tools", "lua", "lua.exe");

function parseArgs(argv) {
    const out = {
        baseline: path.join(CHRONO_ROOT, "Data", "ModelWeights.lua"),
        candidate: null,
        outDir: path.join(os.tmpdir(), "chronoroute_weight_gate"),
        apply: null,
        scale: "all",
    };
    for (const a of argv) {
        if (a.startsWith("--baseline=")) out.baseline = path.resolve(a.slice(11));
        else if (a.startsWith("--candidate=")) out.candidate = path.resolve(a.slice(12));
        else if (a.startsWith("--out-dir=")) out.outDir = path.resolve(a.slice(10));
        else if (a.startsWith("--apply=")) out.apply = path.resolve(a.slice(8));
        else if (a.startsWith("--scale=")) out.scale = a.slice(8);
    }
    if (!out.candidate) {
        console.error("Missing required --candidate=<path>");
        process.exit(1);
    }
    return out;
}

function splitWeightsLua(filePath) {
    const text = fs.readFileSync(filePath, "utf8").replace(/\r\n/g, "\n");
    if (!text.includes("CR.ModelWeights = {")) {
        throw new Error(`Invalid model weights file (missing CR.ModelWeights = {): ${filePath}`);
    }
    const macroMarker = "    macro = {";
    const macroIdx = text.indexOf(macroMarker);
    if (macroIdx === -1) {
        throw new Error(`Invalid model weights file (missing '    macro = {'): ${filePath}`);
    }
    const closeIdx = text.indexOf("\n    },", macroIdx);
    if (closeIdx === -1) {
        throw new Error(`Invalid model weights file (missing macro closing '    },'): ${filePath}`);
    }
    const microBlock = text.slice(0, macroIdx);
    const macroBlock = text.slice(macroIdx, closeIdx + "\n    },".length);
    const footer = text.slice(closeIdx + "\n    },".length);
    return { microBlock, macroBlock, footer };
}

function composeWeightsLua(microParts, macroParts) {
    return microParts.microBlock + macroParts.macroBlock + microParts.footer;
}

function runSim(weightsPath, jsonOutPath, scale, label) {
    return new Promise((resolve, reject) => {
        const args = [
            "tools/sim_multiscale_loops.lua",
            `--scale=${scale}`,
            "--no-3d",
            `--weights=${weightsPath}`,
            `--json=${jsonOutPath}`,
        ];
        const tStart = Date.now();
        const child = spawn(LUA_BIN, args, {
            cwd: CHRONO_ROOT,
            stdio: ["ignore", "pipe", "pipe"],
        });
        let stdout = "";
        let stderr = "";
        let doneCount = 0;
        let lineBuf = "";
        child.stdout.on("data", (d) => {
            const chunk = d.toString("utf8");
            stdout += chunk;
            lineBuf += chunk;
            const lines = lineBuf.split(/\r?\n/);
            lineBuf = lines.pop() || "";
            for (const line of lines) {
                if (/^\s+\[(micro|meso|macro)/.test(line)) {
                    doneCount++;
                    if (doneCount % 9 === 0) {
                        console.log(`  [${label.trim()}] ${doneCount}/36 done (${((Date.now() - tStart) / 1000).toFixed(0)}s)`);
                    }
                } else if (line.startsWith("SUMMARY:")) {
                    console.log(`  [${label.trim()}] DONE in ${((Date.now() - tStart) / 1000).toFixed(1)}s | ${line.slice(9)}`);
                }
            }
        });
        child.stderr.on("data", (d) => { stderr += d.toString("utf8"); });
        child.on("error", reject);
        child.on("close", (code) => {
            if (code !== 0) {
                reject(new Error(`sim_multiscale_loops.lua exited ${code} for ${weightsPath}\n${stderr}\n${stdout.slice(-1000)}`));
                return;
            }
            try {
                const raw = fs.readFileSync(jsonOutPath, "utf8");
                resolve(JSON.parse(raw));
            } catch (err) {
                reject(err);
            }
        });
    });
}

function aggregateMetrics(data) {
    const s = data.summary || {};
    const list = data.scenarios || [];
    let totTravelSec = 0;
    let totWalkYds = 0;
    let sumXPH = 0;
    let sumGPH = 0;
    for (const r of list) {
        totTravelSec += Number(r.travelSec || 0);
        totWalkYds += Number(r.walkYds || 0);
        sumXPH += Number(r.xpPerHour || 0);
        sumGPH += Number(r.goldPerHour || 0);
    }
    const n = Math.max(1, list.length);
    const meanXPH = sumXPH / n;
    const meanGPH = sumGPH / n;
    const pingPong = Number(s.pingPong || 0);
    const bounce = Number(s.bounce || 0);
    const badHS = Number(s.badHS || 0);
    const zigZag = Number(s.zigZag || 0);
    const stuck = Number(s.stuck || 0);
    const objective = totTravelSec - 1.5 * meanXPH + 450 * pingPong + 300 * bounce + 600 * badHS + 15 * zigZag;
    return {
        scenarios: Number(s.scenarios || list.length),
        steps: Number(s.steps || 0),
        stuck,
        pingPong,
        bounce,
        badHS,
        zigZag,
        totTravelSec: Math.round(totTravelSec),
        totWalkYds: Math.round(totWalkYds),
        meanXPH: Math.round(meanXPH),
        meanGPH: Number(meanGPH.toFixed(2)),
        meanTravelPct: Number(s.meanTravelPct || 0),
        worstP95Ms: Number(s.worstP95Ms || 0),
        objective: Number(objective.toFixed(1)),
    };
}

function passesGates(m, base) {
    const reasons = [];
    if (m.stuck !== 0) reasons.push(`stuck=${m.stuck} (!=0)`);
    if (m.badHS > base.badHS) reasons.push(`badHS=${m.badHS} (>${base.badHS})`);
    if (m.pingPong > base.pingPong) reasons.push(`pingPong=${m.pingPong} (>${base.pingPong})`);
    if (m.bounce > base.bounce + 1) reasons.push(`bounce=${m.bounce} (>${base.bounce + 1})`);
    const improvesEfficiency = (m.totTravelSec < base.totTravelSec) || (m.meanXPH > base.meanXPH && m.totTravelSec <= base.totTravelSec);
    if (!improvesEfficiency) reasons.push(`no efficiency win (trv=${m.totTravelSec} vs ${base.totTravelSec}, xph=${m.meanXPH} vs ${base.meanXPH})`);
    return { ok: reasons.length === 0, reasons };
}

async function main() {
    const args = parseArgs(process.argv.slice(2));
    fs.mkdirSync(args.outDir, { recursive: true });

    const baseParts = splitWeightsLua(args.baseline);
    const candParts = splitWeightsLua(args.candidate);

    const combos = [
        { name: "baseline", label: "PrevMicro + PrevMacro", lua: composeWeightsLua(baseParts, baseParts) },
        { name: "new_micro_prev_macro", label: "NewMicro  + PrevMacro", lua: composeWeightsLua(candParts, baseParts) },
        { name: "prev_micro_new_macro", label: "PrevMicro + NewMacro ", lua: composeWeightsLua(baseParts, candParts) },
        { name: "new_micro_new_macro", label: "NewMicro  + NewMacro ", lua: composeWeightsLua(candParts, candParts) },
    ];

    for (const c of combos) {
        c.weightsPath = path.join(args.outDir, `${c.name}.lua`);
        c.jsonPath = path.join(args.outDir, `${c.name}.json`);
        fs.writeFileSync(c.weightsPath, c.lua, "utf8");
    }

    console.log(`Running 4-way Lua multi-scale gate (scale=${args.scale}) in parallel...`);
    console.log(`  baseline:  ${args.baseline}`);
    console.log(`  candidate: ${args.candidate}`);
    const t0 = Date.now();
    const rawResults = await Promise.all(combos.map((c) => runSim(c.weightsPath, c.jsonPath, args.scale, c.label)));
    console.log(`All 4 runs finished in ${((Date.now() - t0) / 1000).toFixed(1)}s.\n`);

    const rows = combos.map((c, idx) => ({
        name: c.name,
        label: c.label,
        weightsPath: c.weightsPath,
        jsonPath: c.jsonPath,
        metrics: aggregateMetrics(rawResults[idx]),
        raw: rawResults[idx],
    }));

    const baseRow = rows[0];
    for (const r of rows) {
        if (r.name === "baseline") {
            r.gate = { ok: true, reasons: ["baseline"] };
        } else {
            r.gate = passesGates(r.metrics, baseRow.metrics);
        }
    }

    console.log("Combo                  | Stuck |  PP | Bnc | BadHS |  ZZ | TotTrvSec | TotWalkYd | MeanXPH | MeanGPH | WorstP95 |   Objective | Gate");
    console.log("-----------------------+-------+-----+-----+-------+-----+-----------+-----------+---------+---------+----------+-------------+----------------");
    for (const r of rows) {
        const m = r.metrics;
        const gateStr = r.name === "baseline" ? "BASELINE" : (r.gate.ok ? "PASS" : `FAIL (${r.gate.reasons[0]})`);
        console.log(
            `${r.label.padEnd(22)} | ${String(m.stuck).padStart(5)} | ${String(m.pingPong).padStart(3)} | ${String(m.bounce).padStart(3)} | ${String(m.badHS).padStart(5)} | ${String(m.zigZag).padStart(3)} | ${String(m.totTravelSec).padStart(9)} | ${String(m.totWalkYds).padStart(9)} | ${String(m.meanXPH).padStart(7)} | ${m.meanGPH.toFixed(2).padStart(7)} | ${m.worstP95Ms.toFixed(1).padStart(6)}ms | ${m.objective.toFixed(1).padStart(11)} | ${gateStr}`
        );
    }

    // Pick lowest-objective combo among passing non-baseline combos; fall back to baseline
    const passing = rows.slice(1).filter((r) => r.gate.ok && r.metrics.objective < baseRow.metrics.objective);
    passing.sort((a, b) => a.metrics.objective - b.metrics.objective);
    const winner = passing.length > 0 ? passing[0] : baseRow;

    console.log(`\nWINNER: ${winner.name} (${winner.label}) | Objective=${winner.metrics.objective} vs Baseline=${baseRow.metrics.objective} (delta=${(winner.metrics.objective - baseRow.metrics.objective).toFixed(1)})`);

    // Print top improved / regressed scenarios for the winner (or best non-baseline if baseline won)
    const diagRow = winner.name !== "baseline"
        ? winner
        : rows.slice(1).sort((a, b) => a.metrics.objective - b.metrics.objective)[0];
    if (diagRow) {
        const baseMap = new Map((baseRow.raw.scenarios || []).map((s) => [s.name, s]));
        const deltas = [];
        for (const s of (diagRow.raw.scenarios || [])) {
            const b = baseMap.get(s.name);
            if (!b) continue;
            deltas.push({
                name: s.name,
                scale: s.scale,
                dTrv: Math.round((s.travelSec || 0) - (b.travelSec || 0)),
                bTrv: Math.round(b.travelSec || 0),
                nTrv: Math.round(s.travelSec || 0),
                dXPH: Math.round((s.xpPerHour || 0) - (b.xpPerHour || 0)),
                dPP: (s.npcPingPongCount || 0) - (b.npcPingPongCount || 0),
                dBnc: (s.prematureHubBounceCount || 0) - (b.prematureHubBounceCount || 0),
            });
        }
        const improved = deltas.slice().sort((a, b) => a.dTrv - b.dTrv).slice(0, 6);
        const regressed = deltas.slice().sort((a, b) => b.dTrv - a.dTrv).slice(0, 6);
        console.log(`\nTop improved scenarios (${diagRow.name} vs baseline):`);
        for (const d of improved) {
            if (d.dTrv >= 0) break;
            console.log(`  [${d.scale.padEnd(5)}] ${d.name.padEnd(38)} trv: ${d.bTrv}s -> ${d.nTrv}s (${d.dTrv}s), dXPH=${d.dXPH >= 0 ? "+" : ""}${d.dXPH}, dPP=${d.dPP}`);
        }
        console.log(`\nTop regressed scenarios (${diagRow.name} vs baseline):`);
        for (const d of regressed) {
            if (d.dTrv <= 0) break;
            console.log(`  [${d.scale.padEnd(5)}] ${d.name.padEnd(38)} trv: ${d.bTrv}s -> ${d.nTrv}s (+${d.dTrv}s), dXPH=${d.dXPH >= 0 ? "+" : ""}${d.dXPH}, dPP=${d.dPP}`);
        }
    }

    const summaryPath = path.join(args.outDir, "gate_summary.json");
    fs.writeFileSync(summaryPath, JSON.stringify({
        createdAt: new Date().toISOString(),
        baseline: args.baseline,
        candidate: args.candidate,
        scale: args.scale,
        winner: winner.name,
        applied: Boolean(args.apply && winner.name !== "baseline"),
        rows: rows.map((r) => ({ name: r.name, label: r.label, metrics: r.metrics, gate: r.gate, weightsPath: r.weightsPath })),
    }, null, 2), "utf8");
    console.log(`\nWrote gate summary to ${summaryPath}`);

    if (args.apply && winner.name !== "baseline") {
        fs.copyFileSync(winner.weightsPath, args.apply);
        console.log(`APPLIED winning weights (${winner.name}) -> ${args.apply}`);
    } else if (args.apply) {
        console.log(`KEPT baseline weights (no non-baseline combo passed all gates and beat baseline).`);
    }
}

main().catch((err) => {
    console.error(err?.stack || String(err));
    process.exit(1);
});
