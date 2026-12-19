// Clean-room CNV3 + CNH1 chunked Lua page exporter for ChronoNav (Zlib level 9 + Base64).
// Transcodes existing CNV2 tiles directly to delta+byte-split CNV3 and JSON hierarchy to binary CNH1.
// Writes ONLY under tools/chrononav/out/lua/ (pure integer arithmetic for fast Lua 5.1 decoding).
//
// Usage:
//   node tools/chrononav/export_lua.mjs --map 0
//   node tools/chrononav/export_lua.mjs --all

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";
import { decodeCnv, encodeCnv3, QUANT_SCALE } from "./cnv_io.mjs";
import { WORLD_HALF, TILE_SIZE } from "./map_geometry.mjs";

const __filename = fileURLToPath(import.meta.url);
const TILES_ROOT = path.join(path.dirname(__filename), "out", "tiles");
const HIER_ROOT = path.join(path.dirname(__filename), "out", "hierarchy");
const LUA_OUT = path.join(path.dirname(__filename), "out", "lua");
const CHUNK_MAX_BYTES = 1800 * 1024; // ~1.8 MB per Lua file

function zigZag32(n) {
    return n >= 0 ? n * 2 : -n * 2 - 1;
}

function writeSplitU16(buf, pos, arr) {
    const n = arr.length;
    for (let i = 0; i < n; i++) buf[pos + i] = arr[i] & 0xff;
    pos += n;
    for (let i = 0; i < n; i++) buf[pos + i] = (arr[i] >>> 8) & 0xff;
    return pos + n;
}

function writeSplitU32(buf, pos, arr) {
    const n = arr.length;
    for (let shift = 0; shift < 32; shift += 8) {
        for (let i = 0; i < n; i++) buf[pos + i] = (arr[i] >>> shift) & 0xff;
        pos += n;
    }
    return pos;
}

// Binary CNH1 hierarchy encoder:
//   Header (16 bytes): 'CNH1'(4) + mapId(u16) + nP(u32) + nE(u32) + nLM(u8) + nStyles(u8=4)
//   Portals:
//     tx[nP](u8), ty[nP](u8), area[nP](u8), poly[nP](u16 split),
//     lx16[nP](u16 split), ly16[nP](u16 split), z16[nP](u16 split, zigZag(round(z*16)))
//   Adjacency CSR:
//     deg[nP](u16 split),
//     edgeToZZ[nE](u32 split, zigZag(to - u)),
//     edgeW[4][nE](u16 split, clamped round(w * 2) in 0.5 yd units)
//   Landmarks:
//     lm[nLM * nP](u16 split, rounded 1 yd units, 0xffff = unreachable)
export function encodeCnh1(hier) {
    const nP = hier.portalCount;
    const nLM = hier.landmarks ? hier.landmarks.length : 0;
    const nStyles = 4;
    let nE = 0;
    for (let u = 0; u < nP; u++) nE += hier.adj[u].length;

    const poly = new Uint16Array(nP);
    const lx16 = new Uint16Array(nP);
    const ly16 = new Uint16Array(nP);
    const z16 = new Uint16Array(nP);
    const txArr = new Uint8Array(nP);
    const tyArr = new Uint8Array(nP);
    const areaArr = new Uint8Array(nP);

    for (let i = 0; i < nP; i++) {
        const pt = hier.portals[i];
        const [txs, tys] = pt.tileKey.split("_");
        const tx = parseInt(txs, 10);
        const ty = parseInt(tys, 10);
        const xMin = WORLD_HALF - (ty + 1) * TILE_SIZE;
        const yMin = WORLD_HALF - (tx + 1) * TILE_SIZE;
        txArr[i] = tx;
        tyArr[i] = ty;
        areaArr[i] = pt.area & 0xff;
        poly[i] = pt.poly & 0xffff;
        lx16[i] = Math.max(0, Math.min(65535, Math.round((pt.x - xMin) * QUANT_SCALE)));
        ly16[i] = Math.max(0, Math.min(65535, Math.round((pt.y - yMin) * QUANT_SCALE)));
        z16[i] = zigZag32(Math.round(pt.z * QUANT_SCALE)) & 0xffff;
    }

    const deg = new Uint16Array(nP);
    const edgeToZZ = new Uint32Array(nE);
    const edgeW = [new Uint16Array(nE), new Uint16Array(nE), new Uint16Array(nE), new Uint16Array(nE)];
    let ei = 0;
    for (let u = 0; u < nP; u++) {
        const list = hier.adj[u];
        deg[u] = list.length;
        for (let j = 0; j < list.length; j++) {
            const e = list[j];
            edgeToZZ[ei] = zigZag32(e.to - u) >>> 0;
            for (let s = 0; s < nStyles; s++) {
                const v = Math.round((e.ws[s] ?? 0) * 2);
                edgeW[s][ei] = v < 0 ? 0 : v > 65535 ? 65535 : v;
            }
            ei++;
        }
    }

    const lmData = new Uint16Array(nLM * nP);
    for (let l = 0; l < nLM; l++) {
        const src = hier.landmarkDists[l];
        const base = l * nP;
        for (let i = 0; i < nP; i++) {
            const d = src[i];
            if (d == null || d < 0) lmData[base + i] = 0xffff;
            else {
                // Store in 2-yd units (range 0..131,068) so balanced distances never saturate uint16
                const r = Math.round(d * 0.5);
                lmData[base + i] = r >= 0xffff ? 0xfffe : r;
            }
        }
    }

    const totalBytes =
        16 +
        nP * 3 + nP * 8 + // tx,ty,area + poly,lx16,ly16,z16
        nP * 2 + // deg
        nE * 4 + // edgeToZZ
        nE * 2 * nStyles + // edgeW[4]
        nLM * nP * 2; // landmarks

    const buf = Buffer.allocUnsafe(totalBytes);
    buf.write("CNH1", 0, "ascii");
    buf.writeUInt16LE(hier.mapId, 4);
    buf.writeUInt32LE(nP, 6);
    buf.writeUInt32LE(nE, 10);
    buf.writeUInt8(nLM, 14);
    buf.writeUInt8(nStyles, 15);

    let p = 16;
    buf.set(txArr, p); p += nP;
    buf.set(tyArr, p); p += nP;
    buf.set(areaArr, p); p += nP;
    p = writeSplitU16(buf, p, poly);
    p = writeSplitU16(buf, p, lx16);
    p = writeSplitU16(buf, p, ly16);
    p = writeSplitU16(buf, p, z16);
    p = writeSplitU16(buf, p, deg);
    p = writeSplitU32(buf, p, edgeToZZ);
    for (let s = 0; s < nStyles; s++) p = writeSplitU16(buf, p, edgeW[s]);
    if (nLM > 0) p = writeSplitU16(buf, p, lmData);
    return buf;
}

export function exportMapLua(mapId) {
    const t0 = performance.now();
    const mapDir = path.join(TILES_ROOT, String(mapId));
    const files = fs.readdirSync(mapDir).filter((f) => f.endsWith(".cnv")).sort();
    const outDir = path.join(LUA_OUT, `Map${mapId}`);
    fs.rmSync(outDir, { recursive: true, force: true });
    fs.mkdirSync(outDir, { recursive: true });

    let rawTotal = 0;
    let skippedEmpty = 0;
    let tilesLuaTotal = 0;
    let chunkIdx = 0;
    let chunkBytes = 0;
    const header = [
        `-- Clean-room ChronoNav CNV3 navmesh pages for Map ${mapId} (generated from wowf CASC via Recast).`,
        `ChronoNavData = ChronoNavData or {}`,
        `ChronoNavData[${mapId}] = ChronoNavData[${mapId}] or { format = "cnv3", tiles = {} }`,
        `local T = ChronoNavData[${mapId}].tiles`,
    ];
    let lines = [...header];

    const flush = () => {
        if (lines.length <= header.length) return;
        const txt = lines.join("\n") + "\n";
        fs.writeFileSync(path.join(outDir, `Tiles_${mapId}_${chunkIdx}.lua`), txt);
        tilesLuaTotal += Buffer.byteLength(txt);
        chunkIdx++;
        lines = [...header];
        chunkBytes = 0;
    };

    let exportedTiles = 0;
    for (const f of files) {
        const key = f.replace(/\.cnv$/, "");
        const decoded = decodeCnv(fs.readFileSync(path.join(mapDir, f)));
        if (decoded.polys.length === 0) {
            skippedEmpty++;
            continue;
        }
        const cnv3 = encodeCnv3(decoded);
        rawTotal += cnv3.length;
        const compressed = zlib.deflateSync(cnv3, { level: 9 });
        const b64 = compressed.toString("base64");
        const entry = `T["${key}"]="${b64}"`;
        if (chunkBytes > 0 && chunkBytes + entry.length > CHUNK_MAX_BYTES) flush();
        lines.push(entry);
        chunkBytes += entry.length + 1;
        exportedTiles++;
    }
    flush();

    const hierPath = path.join(HIER_ROOT, `${mapId}.json`);
    let hierBytes = 0;
    let hierRawBytes = 0;
    if (fs.existsSync(hierPath)) {
        const hierObj = JSON.parse(fs.readFileSync(hierPath, "utf8"));
        const cnh1 = encodeCnh1(hierObj);
        hierRawBytes = cnh1.length;
        const hComp = zlib.deflateSync(cnh1, { level: 9 }).toString("base64");
        const hLua =
            `-- Clean-room ChronoNav CNH1 hierarchy for Map ${mapId}.\n` +
            `ChronoNavData = ChronoNavData or {}\n` +
            `ChronoNavData[${mapId}] = ChronoNavData[${mapId}] or { format = "cnv3", tiles = {} }\n` +
            `ChronoNavData[${mapId}].hierarchy="${hComp}"\n`;
        fs.writeFileSync(path.join(outDir, `Hierarchy_${mapId}.lua`), hLua);
        hierBytes = Buffer.byteLength(hLua);
    }

    const totalLua = tilesLuaTotal + hierBytes;
    const ms = Math.round(performance.now() - t0);
    console.log(
        `Exported Map ${mapId} CNV3+CNH1: tiles=${exportedTiles} (skippedEmpty=${skippedEmpty}) chunks=${chunkIdx} ` +
        `raw=${((rawTotal + hierRawBytes) / 1048576).toFixed(2)} MB ` +
        `compressedLua=${(totalLua / 1048576).toFixed(2)} MB (tiles=${(tilesLuaTotal / 1048576).toFixed(2)} MB, ` +
        `hier=${(hierBytes / 1048576).toFixed(2)} MB, ratio=${(rawTotal + hierRawBytes) ? (totalLua / (rawTotal + hierRawBytes)).toFixed(2) : 0}x) in ${ms}ms`
    );
    return {
        mapId,
        tiles: exportedTiles,
        skippedEmpty,
        chunks: chunkIdx,
        rawBytes: rawTotal + hierRawBytes,
        tilesLuaBytes: tilesLuaTotal,
        hierBytes,
        totalLuaBytes: totalLua,
    };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
    const args = process.argv.slice(2);
    if (args.includes("--all")) {
        let sum = 0;
        for (const m of [0, 1, 2991]) sum += exportMapLua(m).totalLuaBytes;
        console.log(`TOTAL CNV3+CNH1 Lua (Maps 0, 1, 2991): ${(sum / 1048576).toFixed(2)} MB (vs APR 82.35 MB)`);
    } else {
        let mapId = 0;
        for (let i = 0; i < args.length; i++) if (args[i] === "--map") mapId = parseInt(args[++i], 10);
        exportMapLua(mapId);
    }
}
