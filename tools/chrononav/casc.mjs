// Clean-room CASC reader for local World of Warcraft installations (Node.js ESM, zero deps).
// Supports modern CASC v7 .idx, BLTE ('N'/'Z'/'F'), Encoding ('EN'), and Root ('TSFM' v1/v2).

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const DEFAULT_WOW_DIR = "d:/Games/World of Warcraft";
const DEFAULT_PRODUCT = "wowf";
const LOCALE_EN_US = 0x00000002;
const LOCALE_ALL = 0xffffffff;
const CONTENT_LOW_VIOLENCE = 0x00000080;
const CONTENT_NO_NAME_HASH = 0x10000000;

function readUint40BE(buf, off) {
    return (
        buf[off] * 0x100000000 +
        buf[off + 1] * 0x1000000 +
        buf[off + 2] * 0x10000 +
        buf[off + 3] * 0x100 +
        buf[off + 4]
    );
}

function readUint24BE(buf, off) {
    return (buf[off] << 16) | (buf[off + 1] << 8) | buf[off + 2];
}

function compareBytes(a, aOff, b, bOff, len) {
    for (let i = 0; i < len; i++) {
        const d = a[aOff + i] - b[bOff + i];
        if (d !== 0) return d;
    }
    return 0;
}

function parseBuildInfo(wowDir, product) {
    const infoPath = path.join(wowDir, ".build.info");
    const text = fs.readFileSync(infoPath, "utf8");
    const lines = text.split(/\r?\n/).filter((l) => l.length > 0);
    if (lines.length < 2) throw new Error("Invalid .build.info");
    const cols = lines[0].split("|").map((c) => c.split("!")[0]);
    for (let i = 1; i < lines.length; i++) {
        const vals = lines[i].split("|");
        const row = {};
        for (let c = 0; c < cols.length; c++) row[cols[c]] = vals[c] ?? "";
        if (row.Product === product && row.Active === "1") {
            return row;
        }
    }
    throw new Error(`Active product "${product}" not found in ${infoPath}`);
}

function parseBuildConfig(wowDir, buildKey) {
    const cfgPath = path.join(
        wowDir,
        "Data",
        "config",
        buildKey.slice(0, 2),
        buildKey.slice(2, 4),
        buildKey
    );
    const text = fs.readFileSync(cfgPath, "utf8");
    const cfg = {};
    for (const line of text.split(/\r?\n/)) {
        if (!line || line.startsWith("#")) continue;
        const eq = line.indexOf("=");
        if (eq < 0) continue;
        const k = line.slice(0, eq).trim();
        const v = line.slice(eq + 1).trim();
        cfg[k] = v;
    }
    return cfg;
}

function loadIdxBuckets(dataDir) {
    const files = fs.readdirSync(dataDir).filter((f) => /^[0-9a-f]{10}\.idx$/i.test(f));
    const latest = new Map();
    for (const f of files) {
        const bucket = parseInt(f.slice(0, 2), 16);
        const ver = parseInt(f.slice(2, 10), 16);
        const prev = latest.get(bucket);
        if (!prev || ver > prev.ver) latest.set(bucket, { file: f, ver });
    }
    if (latest.size === 0) throw new Error(`No CASC .idx files found in ${dataDir}`);

    const buckets = new Array(16).fill(null);
    let totalEntries = 0;
    let ekeyLength = 9;
    let fileOffsetBits = 30;

    for (let b = 0; b < 16; b++) {
        const info = latest.get(b);
        if (!info) continue;
        const buf = fs.readFileSync(path.join(dataDir, info.file));
        const headerSize = buf.readUInt32LE(0);
        // Header payload starts at offset 8 (4B size + 4B Jenkins hash)
        const version = buf.readUInt16LE(8);
        if (version !== 7) {
            throw new Error(`Unsupported .idx version ${version} in ${info.file}`);
        }
        const bucketIdx = buf[10];
        const extraBytes = buf[11];
        const encSizeLen = buf[12];
        const storageOffLen = buf[13];
        const keyLen = buf[14];
        const offBits = buf[15];
        ekeyLength = keyLen;
        fileOffsetBits = offBits;

        // Entry block starts at next 16-byte aligned boundary after header block
        const entryBlockOff = (8 + headerSize + 15) & ~15;
        const entriesSize = buf.readUInt32LE(entryBlockOff);
        // entryBlockOff + 4 is entriesHash, entries start at entryBlockOff + 8
        const entriesStart = entryBlockOff + 8;
        const stride = keyLen + storageOffLen + encSizeLen + extraBytes;
        const count = Math.floor(entriesSize / stride);

        // Build compact hash map keyed by BigInt of 9-byte EKey (last entry wins if duplicate)
        // Wait: 16-bit prefix buckets + sorted buffer OR Map<string, number>.
        // Map of hex->entryOff isn't tiny; better: flat Buffer + open-addressed hash table!
        let cap = 1;
        while (cap < count * 2) cap <<= 1;
        const mask = cap - 1;
        const table = new Int32Array(cap);
        table.fill(-1);

        const offShift = BigInt(offBits);
        const offMask = (1n << offShift) - 1n;

        // Extract into flat typed arrays for low RAM + O(1) lookup
        const keys = Buffer.allocUnsafe(count * keyLen);
        const archives = new Uint16Array(count);
        const offsets = new Uint32Array(count);
        const sizes = new Uint32Array(count);

        let uniqueCount = 0;
        for (let i = 0; i < count; i++) {
            const p = entriesStart + i * stride;
            // FNV-1a 32-bit hash over keyLen bytes
            let h = 0x811c9dc5;
            for (let k = 0; k < keyLen; k++) {
                h ^= buf[p + k];
                h = Math.imul(h, 0x01000193);
            }
            let slot = h & mask;
            let existing = -1;
            while (table[slot] !== -1) {
                const idx = table[slot];
                if (compareBytes(keys, idx * keyLen, buf, p, keyLen) === 0) {
                    existing = idx;
                    break;
                }
                slot = (slot + 1) & mask;
            }
            let storageOff = 0n;
            for (let s = 0; s < storageOffLen; s++) {
                storageOff = (storageOff << 8n) | BigInt(buf[p + keyLen + s]);
            }
            const archive = Number(storageOff >> offShift);
            const offset = Number(storageOff & offMask);
            const size = buf.readUInt32LE(p + keyLen + storageOffLen);

            if (existing !== -1) {
                // In .idx, later entries supersede earlier ones
                archives[existing] = archive;
                offsets[existing] = offset;
                sizes[existing] = size;
            } else {
                const idx = uniqueCount++;
                buf.copy(keys, idx * keyLen, p, p + keyLen);
                archives[idx] = archive;
                offsets[idx] = offset;
                sizes[idx] = size;
                table[slot] = idx;
            }
        }

        buckets[bucketIdx] = { table, mask, keys, archives, offsets, sizes, keyLen, count: uniqueCount };
        totalEntries += uniqueCount;
    }

    return { buckets, totalEntries, ekeyLength, fileOffsetBits };
}

function getBucketIndex(keyBuf, keyOff, keyLen) {
    let x = 0;
    for (let i = 0; i < keyLen; i++) x ^= keyBuf[keyOff + i];
    return ((x >> 4) ^ x) & 0x0f;
}

function lookupIdx(idxState, keyBuf, keyOff = 0) {
    const bucketIdx = getBucketIndex(keyBuf, keyOff, idxState.ekeyLength);
    const b = idxState.buckets[bucketIdx];
    if (!b) return null;
    const keyLen = b.keyLen;
    let h = 0x811c9dc5;
    for (let k = 0; k < keyLen; k++) {
        h ^= keyBuf[keyOff + k];
        h = Math.imul(h, 0x01000193);
    }
    let slot = h & b.mask;
    while (b.table[slot] !== -1) {
        const idx = b.table[slot];
        if (compareBytes(b.keys, idx * keyLen, keyBuf, keyOff, keyLen) === 0) {
            return { archive: b.archives[idx], offset: b.offsets[idx], size: b.sizes[idx] };
        }
        slot = (slot + 1) & b.mask;
    }
    return null;
}

function decodeBLTE(buf, start = 0, end = buf.length, opts = null) {
    if (end - start < 8) throw new Error("BLTE buffer too short");
    if (
        buf[start] !== 0x42 || // 'B'
        buf[start + 1] !== 0x4c || // 'L'
        buf[start + 2] !== 0x54 || // 'T'
        buf[start + 3] !== 0x45 // 'E'
    ) {
        throw new Error(`Invalid BLTE magic at ${start}: ${buf.subarray(start, start + 4).toString("hex")}`);
    }
    const headerSize = buf.readUInt32BE(start + 4);
    if (headerSize === 0) {
        return decodeBLTEChunk(buf, start + 8, end, 0, opts);
    }
    const flags = buf[start + 8];
    if (flags !== 0x0f) {
        throw new Error(`Unsupported BLTE flags: 0x${flags.toString(16)}`);
    }
    const chunkCount = readUint24BE(buf, start + 9);
    const out = [];
    let dataPos = start + headerSize;
    let descPos = start + 12;
    let hadEncrypted = false;
    for (let i = 0; i < chunkCount; i++) {
        const compSize = buf.readUInt32BE(descPos);
        const decompSize = buf.readUInt32BE(descPos + 4);
        descPos += 24;
        const decoded = decodeBLTEChunk(buf, dataPos, dataPos + compSize, decompSize, opts);
        if (decoded === null) return null; // Encrypted chunk rejected
        if (decoded.__encrypted) hadEncrypted = true;
        out.push(decoded);
        dataPos += compSize;
    }
    const result = out.length === 1 ? out[0] : Buffer.concat(out);
    if (hadEncrypted && opts && opts.allowEncrypted) {
        result.hadEncrypted = true;
    }
    return result;
}

function decodeBLTEChunk(buf, start, end, decompSize, opts) {
    if (end <= start) return Buffer.alloc(0);
    const mode = buf[start];
    if (mode === 0x4e) {
        // 'N' - uncompressed
        return buf.subarray(start + 1, end);
    }
    if (mode === 0x5a) {
        // 'Z' - zlib
        return zlib.inflateSync(buf.subarray(start + 1, end));
    }
    if (mode === 0x46) {
        // 'F' - recursive BLTE frame
        return decodeBLTE(buf, start + 1, end, opts);
    }
    if (mode === 0x45) {
        // 'E' - encrypted
        if (opts && opts.allowEncrypted && decompSize > 0) {
            const pad = Buffer.alloc(decompSize);
            pad.__encrypted = true;
            return pad;
        }
        return null;
    }
    throw new Error(`Unsupported BLTE chunk mode: 0x${mode.toString(16)} ('${String.fromCharCode(mode)}')`);
}

function parseEncoding(buf) {
    if (buf[0] !== 0x45 || buf[1] !== 0x4e) {
        throw new Error(`Invalid encoding magic: ${buf.subarray(0, 2).toString("hex")}`);
    }
    const version = buf[2];
    const ckeyLen = buf[3];
    const ekeyLen = buf[4];
    const ckeyPageSize = buf.readUInt16BE(5) * 1024;
    const ekeyPageSize = buf.readUInt16BE(7) * 1024;
    const ckeyPageCount = buf.readUInt32BE(9);
    const ekeyPageCount = buf.readUInt32BE(13);
    // byte 17 = unk (0)
    const especSize = buf.readUInt32BE(18);
    const indexOff = 22 + especSize;
    const indexStride = ckeyLen + 16; // firstCKey + pageMD5
    const pagesOff = indexOff + ckeyPageCount * indexStride;

    return {
        buf,
        version,
        ckeyLen,
        ekeyLen,
        ckeyPageSize,
        ekeyPageSize,
        ckeyPageCount,
        ekeyPageCount,
        indexOff,
        indexStride,
        pagesOff,
    };
}

function findEKeyInEncoding(enc, ckeyBuf, ckeyOff = 0) {
    const { buf, ckeyLen, ekeyLen, ckeyPageSize, ckeyPageCount, indexOff, indexStride, pagesOff } = enc;
    // Binary search CEKey page headers for last page whose firstCKey <= ckeyBuf
    let lo = 0;
    let hi = ckeyPageCount - 1;
    let page = -1;
    while (lo <= hi) {
        const mid = (lo + hi) >> 1;
        const cmp = compareBytes(buf, indexOff + mid * indexStride, ckeyBuf, ckeyOff, ckeyLen);
        if (cmp <= 0) {
            page = mid;
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    if (page < 0) return null;

    const pStart = pagesOff + page * ckeyPageSize;
    const pEnd = pStart + ckeyPageSize;
    let pos = pStart;
    while (pos + 6 + ckeyLen <= pEnd) {
        const keyCount = buf[pos];
        if (keyCount === 0) break;
        // uint40BE fileSize = readUint40BE(buf, pos + 1);
        const cmp = compareBytes(buf, pos + 6, ckeyBuf, ckeyOff, ckeyLen);
        if (cmp === 0) {
            // Return first EKey
            return buf.subarray(pos + 6 + ckeyLen, pos + 6 + ckeyLen + ekeyLen);
        }
        if (cmp > 0) return null;
        pos += 6 + ckeyLen + keyCount * ekeyLen;
    }
    return null;
}

function parseRoot(buf) {
    let pos = 0;
    let formatVersion = 0;
    let totalFileCount = 0;
    let namedFileCount = 0;
    let blockV2 = false;

    const magic = buf.readUInt32LE(0);
    if (magic === 0x4d465354) {
        // 'TSFM' (MFST)
        const f1 = buf.readUInt32LE(4);
        const f2 = buf.readUInt32LE(8);
        // Heuristic distinguishing pre-10.1.7 v1 header vs v2 header (headerSize/version)
        if (f1 >= 16 && f1 <= 64 && f2 >= 1 && f2 <= 4) {
            const headerSize = f1;
            formatVersion = f2;
            totalFileCount = buf.readUInt32LE(12);
            namedFileCount = buf.readUInt32LE(16);
            pos = headerSize;
            blockV2 = formatVersion >= 2;
        } else {
            formatVersion = 1;
            totalFileCount = f1;
            namedFileCount = f2;
            pos = 12;
        }
    } else {
        throw new Error(`Legacy/unsupported root format (magic 0x${magic.toString(16)})`);
    }

    const allowNonNamed = true;
    // Map<fdid, { ckeyOff, score }> stored compactly as typed arrays?
    // With ~2-4M files in wowf, we only store one 16-byte offset into `buf` (no per-entry Buffer allocs!).
    // Store candidate CKeys per FDID only when duplicates exist (rare) or keep best-scoring local variant.
    const fdidToOffset = new Map();
    const fdidToScore = new Map();
    const fdidToAll = new Map();

    let blocks = 0;
    let totalRecords = 0;
    while (pos + 12 <= buf.length) {
        const numRecords = buf.readUInt32LE(pos);
        pos += 4;
        if (numRecords === 0 || numRecords > 10_000_000) break;

        let contentFlags = 0;
        let localeFlags = 0;
        if (blockV2) {
            localeFlags = buf.readUInt32LE(pos);
            const c1 = buf.readUInt32LE(pos + 4);
            const c2 = buf.readUInt32LE(pos + 8);
            const c3 = buf[pos + 12];
            pos += 13;
            contentFlags = (c1 | c2 | (c3 << 17)) >>> 0;
        } else {
            contentFlags = buf.readUInt32LE(pos);
            localeFlags = buf.readUInt32LE(pos + 4);
            pos += 8;
        }

        const localeOk = (localeFlags & LOCALE_EN_US) !== 0 || localeFlags === LOCALE_ALL;
        const lowViolence = (contentFlags & CONTENT_LOW_VIOLENCE) !== 0;
        const hasNameHashes = (contentFlags & CONTENT_NO_NAME_HASH) === 0;

        // Higher score wins when an FDID appears in multiple blocks
        const score = (localeOk ? 10 : 0) + (lowViolence ? 0 : 4) + (localeFlags === LOCALE_ALL ? 1 : 2);

        const deltasStart = pos;
        const ckeysStart = deltasStart + numRecords * 4;
        const blockEnd = ckeysStart + numRecords * 16 + (hasNameHashes ? numRecords * 8 : 0);
        if (blockEnd > buf.length) {
            throw new Error(
                `Root block ${blocks} overflows buffer (version=${formatVersion}, blockV2=${blockV2}, numRecords=${numRecords}, blockEnd=${blockEnd}, len=${buf.length})`
            );
        }

        let fdid = -1;
        for (let i = 0; i < numRecords; i++) {
            const delta = buf.readInt32LE(deltasStart + i * 4);
            fdid = fdid + delta + 1;
            const ckeyOff = ckeysStart + i * 16;
            const prevOff = fdidToOffset.get(fdid);
            if (prevOff === undefined) {
                fdidToScore.set(fdid, score);
                fdidToOffset.set(fdid, ckeyOff);
            } else {
                const prevScore = fdidToScore.get(fdid);
                let arr = fdidToAll.get(fdid);
                if (!arr) {
                    arr = [{ ckeyOff: prevOff, score: prevScore }];
                    fdidToAll.set(fdid, arr);
                }
                arr.push({ ckeyOff, score, contentFlags, localeFlags });
                if (score > prevScore) {
                    fdidToScore.set(fdid, score);
                    fdidToOffset.set(fdid, ckeyOff);
                }
            }
        }
        pos = blockEnd;
        blocks++;
        totalRecords += numRecords;
    }

    return {
        buf,
        formatVersion,
        blockV2,
        totalFileCount,
        namedFileCount,
        blocks,
        totalRecords,
        fdidToOffset,
        fdidToAll,
        uniqueFDIDs: fdidToOffset.size,
        allowNonNamed,
    };
}

export function openCasc({ wowDir = DEFAULT_WOW_DIR, product = DEFAULT_PRODUCT } = {}) {
    const t0 = performance.now();
    const buildInfo = parseBuildInfo(wowDir, product);
    const buildConfig = parseBuildConfig(wowDir, buildInfo["Build Key"]);
    const dataDir = path.join(wowDir, "Data", "data");

    const idx = loadIdxBuckets(dataDir);
    const archiveFds = new Map();

    function getArchiveFd(archiveNum) {
        let fd = archiveFds.get(archiveNum);
        if (fd === undefined) {
            const name = `data.${String(archiveNum).padStart(3, "0")}`;
            fd = fs.openSync(path.join(dataDir, name), "r");
            archiveFds.set(archiveNum, fd);
        }
        return fd;
    }

    function readByEKey(ekeyBuf, ekeyOff = 0, opts = null) {
        const loc = lookupIdx(idx, ekeyBuf, ekeyOff);
        if (!loc) return null;
        const fd = getArchiveFd(loc.archive);
        const raw = Buffer.allocUnsafe(loc.size);
        const bytesRead = fs.readSync(fd, raw, 0, loc.size, loc.offset);
        if (bytesRead !== loc.size) {
            throw new Error(`Short read on archive data.${String(loc.archive).padStart(3, "0")} @ ${loc.offset}`);
        }
        // Local data.* entries begin with a 30-byte header before 'BLTE'
        const blteOff =
            raw.length >= 34 &&
            raw[30] === 0x42 &&
            raw[31] === 0x4c &&
            raw[32] === 0x54 &&
            raw[33] === 0x45
                ? 30
                : 0;
        return decodeBLTE(raw, blteOff, raw.length, opts);
    }

    const encKeys = (buildConfig.encoding || "").split(/\s+/);
    if (encKeys.length < 2) throw new Error("Build config missing encoding keys");
    const encodingEKey = Buffer.from(encKeys[1], "hex");
    const encodingBuf = readByEKey(encodingEKey);
    if (!encodingBuf) throw new Error("Failed to read/decode CASC encoding file");
    const encoding = parseEncoding(encodingBuf);

    const rootCKey = Buffer.from(buildConfig.root, "hex");
    const rootEKey = findEKeyInEncoding(encoding, rootCKey);
    if (!rootEKey) throw new Error("Root CKey not found in encoding table");
    const rootBuf = readByEKey(rootEKey);
    if (!rootBuf) throw new Error("Failed to read/decode CASC root file");
    const root = parseRoot(rootBuf);

    const loadMs = Math.round(performance.now() - t0);

    function hasFDID(fdid) {
        return root.fdidToOffset.has(fdid);
    }

    function readFDID(fdid, opts = null) {
        const ckeyOff = root.fdidToOffset.get(fdid);
        if (ckeyOff === undefined) return null;
        const ekey = findEKeyInEncoding(encoding, root.buf, ckeyOff);
        if (ekey) {
            const data = readByEKey(ekey, 0, opts);
            if (data) return data;
        }
        const alts = root.fdidToAll.get(fdid);
        if (alts) {
            for (const alt of alts) {
                if (alt.ckeyOff === ckeyOff) continue;
                const ae = findEKeyInEncoding(encoding, root.buf, alt.ckeyOff);
                if (!ae) continue;
                const data = readByEKey(ae, 0, opts);
                if (data) return data;
            }
        }
        return null;
    }

    function getStats() {
        return {
            product,
            version: buildInfo.Version,
            buildName: buildConfig["build-name"],
            buildKey: buildInfo["Build Key"],
            idxEntries: idx.totalEntries,
            encodingPages: encoding.ckeyPageCount,
            rootVersion: root.formatVersion,
            rootBlockV2: root.blockV2,
            rootTotalFileCount: root.totalFileCount,
            rootNamedFileCount: root.namedFileCount,
            rootBlocks: root.blocks,
            uniqueFDIDs: root.uniqueFDIDs,
            loadMs,
        };
    }

    function close() {
        for (const fd of archiveFds.values()) {
            try {
                fs.closeSync(fd);
            } catch {}
        }
        archiveFds.clear();
    }

    function inspectFDID(fdid) {
        const ckeyOff = root.fdidToOffset.get(fdid);
        if (ckeyOff === undefined) return { found: false, reason: "not_in_root" };
        const ckey = root.buf.subarray(ckeyOff, ckeyOff + 16);
        const ekey = findEKeyInEncoding(encoding, root.buf, ckeyOff);
        if (!ekey) return { found: false, reason: "not_in_encoding", ckey: ckey.toString("hex") };
        const loc = lookupIdx(idx, ekey);
        if (!loc) return { found: false, reason: "not_in_idx", ckey: ckey.toString("hex"), ekey: ekey.toString("hex"), alts: root.fdidToAll.get(fdid)?.length || 0 };
        return { found: true, loc, ckey: ckey.toString("hex"), ekey: ekey.toString("hex") };
    }

    return { hasFDID, readFDID, readByEKey, inspectFDID, getStats, close };
}

// CLI self-test
const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
    const product = process.argv[2] || DEFAULT_PRODUCT;
    const casc = openCasc({ product });
    console.log("CASC stats:", JSON.stringify(casc.getStats(), null, 2));
    const mapDb2 = casc.readFDID(1349477, { allowEncrypted: true });
    console.log(
        "Map.db2 (1349477):",
        mapDb2 ? `${mapDb2.length} bytes, magic="${mapDb2.subarray(0, 4).toString("ascii")}", hadEncrypted=${Boolean(mapDb2.hadEncrypted)}` : "NOT FOUND"
    );
    const areaDb2 = casc.readFDID(1353545, { allowEncrypted: true });
    console.log(
        "AreaTable.db2 (1353545):",
        areaDb2 ? `${areaDb2.length} bytes, magic="${areaDb2.subarray(0, 4).toString("ascii")}", hadEncrypted=${Boolean(areaDb2.hadEncrypted)}` : "NOT FOUND"
    );
    casc.close();
}
