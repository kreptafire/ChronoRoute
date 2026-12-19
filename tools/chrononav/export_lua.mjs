// Clean-room chunked Lua page exporter for ChronoNav (CNV2 -> Zlib level 9 + Base64).
// Splits tile pages into ~1.5 MB chunks for smooth WoW client loading.
// Writes ONLY under tools/chrononav/out/lua/ (does not touch live addon files in Phase 2).
//
// Usage:
//   node tools/chrononav/export_lua.mjs --map 0

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const TILES_ROOT = path.join(path.dirname(__filename), "out", "tiles");
const HIER_ROOT = path.join(path.dirname(__filename), "out", "hierarchy");
const LUA_OUT = path.join(path.dirname(__filename), "out", "lua");
const CHUNK_MAX_BYTES = 1500 * 1024; // ~1.5 MB per Lua file

export function exportMapLua(mapId) {
    const t0 = performance.now();
    const mapDir = path.join(TILES_ROOT, String(mapId));
    const files = fs.readdirSync(mapDir).filter((f) => f.endsWith(".cnv")).sort();
    const outDir = path.join(LUA_OUT, `Map${mapId}`);
    fs.rmSync(outDir, { recursive: true, force: true });
    fs.mkdirSync(outDir, { recursive: true });

    let rawTotal = 0;
    let tilesLuaTotal = 0;
    let chunkIdx = 0;
    let chunkBytes = 0;
    const header = [
        `-- Clean-room ChronoNav navmesh pages for Map ${mapId} (generated from wowf CASC via Recast).`,
        `ChronoNavData = ChronoNavData or {}`,
        `ChronoNavData[${mapId}] = ChronoNavData[${mapId}] or { format = "cnv2", tiles = {} }`,
        `local T = ChronoNavData[${mapId}].tiles`,
    ];
    let lines = [...header];

    const flush = () => {
        if (lines.length <= header.length) return;
        const txt = lines.join("\n") + "\n";
        const fname = `Tiles_${mapId}_${chunkIdx}.lua`;
        fs.writeFileSync(path.join(outDir, fname), txt);
        tilesLuaTotal += Buffer.byteLength(txt);
        chunkIdx++;
        lines = [...header];
        chunkBytes = 0;
    };

    for (const f of files) {
        const key = f.replace(/\.cnv$/, "");
        const raw = fs.readFileSync(path.join(mapDir, f));
        rawTotal += raw.length;
        const compressed = zlib.deflateSync(raw, { level: 9 });
        const b64 = compressed.toString("base64");
        const entry = `T["${key}"]="${b64}"`;
        if (chunkBytes > 0 && chunkBytes + entry.length > CHUNK_MAX_BYTES) flush();
        lines.push(entry);
        chunkBytes += entry.length + 1;
    }
    flush();

    const hierPath = path.join(HIER_ROOT, `${mapId}.json`);
    let hierBytes = 0;
    if (fs.existsSync(hierPath)) {
        const hRaw = fs.readFileSync(hierPath);
        const hComp = zlib.deflateSync(hRaw, { level: 9 }).toString("base64");
        const hLua = `ChronoNavData = ChronoNavData or {}\nChronoNavData[${mapId}] = ChronoNavData[${mapId}] or { format = "cnv2", tiles = {} }\nChronoNavData[${mapId}].hierarchy="${hComp}"\n`;
        fs.writeFileSync(path.join(outDir, `Hierarchy_${mapId}.lua`), hLua);
        hierBytes = Buffer.byteLength(hLua);
    }

    const totalLua = tilesLuaTotal + hierBytes;
    const ms = Math.round(performance.now() - t0);
    console.log(
        `Exported Map ${mapId} Lua: tiles=${files.length} chunks=${chunkIdx} raw=${(rawTotal / 1024).toFixed(1)} KB ` +
        `compressedLua=${(totalLua / 1024).toFixed(1)} KB (tiles=${(tilesLuaTotal / 1024).toFixed(1)} KB, ` +
        `hier=${(hierBytes / 1024).toFixed(1)} KB, ${(totalLua / Math.max(1, files.length) / 1024).toFixed(1)} KB/tile, ` +
        `ratio=${rawTotal ? (totalLua / rawTotal).toFixed(2) : 0}x) in ${ms}ms`
    );
    return { mapId, tiles: files.length, chunks: chunkIdx, rawBytes: rawTotal, tilesLuaBytes: tilesLuaTotal, hierBytes, totalLuaBytes: totalLua };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
    let mapId = 0;
    const args = process.argv.slice(2);
    for (let i = 0; i < args.length; i++) {
        if (args[i] === "--map") mapId = parseInt(args[++i], 10);
    }
    exportMapLua(mapId);
}
