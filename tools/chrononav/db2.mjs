// Clean-room WDC3/WDC4/WDC5 DB2 reader (Node.js ESM, zero deps).
// Automatically skips encrypted sections (tactKeyHash !== 0n) and reads all plaintext records.

import path from "node:path";
import { fileURLToPath } from "node:url";
import { openCasc } from "./casc.mjs";

const COMP = {
    NONE: 0,
    BITPACKED: 1,
    COMMON_DATA: 2,
    BITPACKED_INDEXED: 3,
    BITPACKED_INDEXED_ARRAY: 4,
    BITPACKED_SIGNED: 5,
};

function readBitsLE(buf, bitOffset, bitCount) {
    if (bitCount <= 0) return 0;
    let val = 0n;
    const byteStart = bitOffset >> 3;
    const shift = bitOffset & 7;
    const bytesNeeded = Math.ceil((shift + bitCount) / 8);
    for (let i = 0; i < bytesNeeded; i++) {
        val |= BigInt(buf[byteStart + i] || 0) << BigInt(i * 8);
    }
    const mask = (1n << BigInt(bitCount)) - 1n;
    return Number((val >> BigInt(shift)) & mask);
}

function signExtend(val, bits) {
    if (bits <= 0 || bits >= 32) return val | 0;
    const sign = 1 << (bits - 1);
    return (val & sign) ? (val | ~(sign - 1)) : val;
}

function readCString(buf, pos, maxEnd) {
    let end = pos;
    while (end < maxEnd && buf[end] !== 0) end++;
    return buf.subarray(pos, end).toString("utf8");
}

export function parseDb2(buf) {
    const magic = buf.subarray(0, 4).toString("ascii");
    if (magic !== "WDC3" && magic !== "WDC4" && magic !== "WDC5") {
        throw new Error(`Unsupported DB2 magic: "${magic}"`);
    }
    let pos = 4;
    let schemaVersion = 0;
    let schemaString = "";
    if (magic === "WDC5") {
        schemaVersion = buf.readUInt32LE(pos);
        pos += 4;
        schemaString = buf.subarray(pos, pos + 128).toString("ascii").replace(/\0.*$/s, "");
        pos += 128;
    }

    const recordCount = buf.readUInt32LE(pos);
    const fieldCount = buf.readUInt32LE(pos + 4);
    const recordSize = buf.readUInt32LE(pos + 8);
    const stringTableSize = buf.readUInt32LE(pos + 12);
    const tableHash = buf.readUInt32LE(pos + 16);
    const layoutHash = buf.readUInt32LE(pos + 20);
    const minId = buf.readUInt32LE(pos + 24);
    const maxId = buf.readUInt32LE(pos + 28);
    const locale = buf.readUInt32LE(pos + 32);
    const flags = buf.readUInt16LE(pos + 36);
    const idIndex = buf.readUInt16LE(pos + 38);
    const totalFieldCount = buf.readUInt32LE(pos + 40);
    const bitpackedDataOffset = buf.readUInt32LE(pos + 44);
    const lookupColumnCount = buf.readUInt32LE(pos + 48);
    const fieldStorageInfoSize = buf.readUInt32LE(pos + 52);
    const commonDataSize = buf.readUInt32LE(pos + 56);
    const palletDataSize = buf.readUInt32LE(pos + 60);
    const sectionCount = buf.readUInt32LE(pos + 64);
    pos += 68;

    const sections = [];
    for (let s = 0; s < sectionCount; s++) {
        sections.push({
            tactKeyHash: buf.readBigUInt64LE(pos),
            fileOffset: buf.readUInt32LE(pos + 8),
            recordCount: buf.readUInt32LE(pos + 12),
            stringTableSize: buf.readUInt32LE(pos + 16),
            offsetRecordsEnd: buf.readUInt32LE(pos + 20),
            idListSize: buf.readUInt32LE(pos + 24),
            relationshipDataSize: buf.readUInt32LE(pos + 28),
            offsetMapIdCount: buf.readUInt32LE(pos + 32),
            copyTableCount: buf.readUInt32LE(pos + 36),
        });
        pos += 40;
    }

    // Field metadata (4 bytes per field: int16 unusedBits, uint16 offset)
    const fieldMeta = [];
    for (let i = 0; i < totalFieldCount; i++) {
        fieldMeta.push({
            size: buf.readInt16LE(pos),
            position: buf.readUInt16LE(pos + 2),
        });
        pos += 4;
    }

    // Field storage info (24 bytes per column)
    const storageCount = Math.floor(fieldStorageInfoSize / 24);
    const storageInfo = [];
    const storageStart = pos;
    for (let i = 0; i < storageCount; i++) {
        const sp = storageStart + i * 24;
        storageInfo.push({
            fieldOffsetBits: buf.readUInt16LE(sp),
            fieldSizeBits: buf.readUInt16LE(sp + 2),
            additionalDataSize: buf.readUInt32LE(sp + 4),
            compressionType: buf.readUInt32LE(sp + 8),
            p0: buf.readUInt32LE(sp + 12),
            p1: buf.readUInt32LE(sp + 16),
            p2: buf.readUInt32LE(sp + 20),
        });
    }
    pos += fieldStorageInfoSize;

    // Pallet data slices per column
    const palletStart = pos;
    const palletOffsets = new Array(storageCount).fill(0);
    {
        let pOff = palletStart;
        for (let i = 0; i < storageCount; i++) {
            const st = storageInfo[i];
            if (
                st.compressionType === COMP.BITPACKED_INDEXED ||
                st.compressionType === COMP.BITPACKED_INDEXED_ARRAY
            ) {
                palletOffsets[i] = pOff;
                pOff += st.additionalDataSize;
            }
        }
    }
    pos += palletDataSize;

    // Common data maps per column
    const commonStart = pos;
    const commonMaps = new Array(storageCount).fill(null);
    {
        let cOff = commonStart;
        for (let i = 0; i < storageCount; i++) {
            const st = storageInfo[i];
            if (st.compressionType === COMP.COMMON_DATA && st.additionalDataSize > 0) {
                const map = new Map();
                const entries = Math.floor(st.additionalDataSize / 8);
                for (let e = 0; e < entries; e++) {
                    const id = buf.readUInt32LE(cOff + e * 8);
                    const val = buf.readUInt32LE(cOff + e * 8 + 4);
                    map.set(id, val);
                }
                commonMaps[i] = map;
                cOff += st.additionalDataSize;
            }
        }
    }
    pos += commonDataSize;

    // Precompute string-table base offsets across sections (for WDC3+ global string offsets)
    // For fixed-size records, string offsets are relative to the position of the offset field itself!
    const isOffsetMap = (flags & 0x01) !== 0;
    const hasNonInlineIds = (flags & 0x04) !== 0;

    const records = [];
    const skippedEncryptedSections = [];

    for (let sIdx = 0; sIdx < sections.length; sIdx++) {
        const sec = sections[sIdx];
        if (sec.tactKeyHash !== 0n) {
            skippedEncryptedSections.push({ index: sIdx, recordCount: sec.recordCount, tactKeyHash: sec.tactKeyHash.toString(16) });
            continue;
        }
        if (sec.recordCount === 0) continue;

        let sp = sec.fileOffset;
        const recordsStart = sp;
        let stringTableStart = 0;
        let idListStart = 0;
        let copyTableStart = 0;

        if (!isOffsetMap) {
            sp += sec.recordCount * recordSize;
            stringTableStart = sp;
            sp += sec.stringTableSize;
        } else {
            sp = sec.offsetRecordsEnd;
        }
        idListStart = sp;
        sp += sec.idListSize;
        copyTableStart = sp;
        // copyTable: copyTableCount * 8 bytes (newId, oldId)

        function readField(recPos, id, colIdx, asString = false) {
            const st = storageInfo[colIdx];
            if (!st) return 0;
            const ct = st.compressionType;
            if (ct === COMP.NONE) {
                const byteOff = st.fieldOffsetBits >> 3;
                const fieldPos = recPos + byteOff;
                const byteSize = Math.ceil(st.fieldSizeBits / 8);
                if (asString && !isOffsetMap) {
                    const relOff = buf.readInt32LE(fieldPos);
                    if (relOff === 0) return "";
                    // In WDC3+, string offsets in fixed-size records are relative to the field's
                    // position within a virtual contiguous record table of size (global recordCount * recordSize).
                    const strOff = (recPos - recordsStart) + byteOff + relOff - recordCount * recordSize;
                    const strPos = stringTableStart + strOff;
                    if (strPos >= stringTableStart && strPos < stringTableStart + sec.stringTableSize) {
                        return readCString(buf, strPos, stringTableStart + sec.stringTableSize);
                    }
                    return "";
                }
                if (byteSize === 1) return buf[fieldPos];
                if (byteSize === 2) return buf.readUInt16LE(fieldPos);
                if (byteSize === 4) return buf.readUInt32LE(fieldPos);
                const arr = [];
                for (let k = 0; k < Math.floor(byteSize / 4); k++) {
                    arr.push(buf.readUInt32LE(fieldPos + k * 4));
                }
                return arr;
            }
            if (ct === COMP.BITPACKED) {
                return readBitsLE(buf, recPos * 8 + st.fieldOffsetBits, st.fieldSizeBits);
            }
            if (ct === COMP.BITPACKED_SIGNED) {
                const raw = readBitsLE(buf, recPos * 8 + st.fieldOffsetBits, st.fieldSizeBits);
                return signExtend(raw, st.fieldSizeBits);
            }
            if (ct === COMP.COMMON_DATA) {
                const map = commonMaps[colIdx];
                return map && map.has(id) ? map.get(id) : st.p0;
            }
            if (ct === COMP.BITPACKED_INDEXED) {
                const idxVal = readBitsLE(buf, recPos * 8 + st.fieldOffsetBits, st.fieldSizeBits);
                const pOff = palletOffsets[colIdx] + idxVal * 4;
                return buf.readUInt32LE(pOff);
            }
            if (ct === COMP.BITPACKED_INDEXED_ARRAY) {
                const idxVal = readBitsLE(buf, recPos * 8 + st.fieldOffsetBits, st.fieldSizeBits);
                const count = st.p2 || 1;
                const pOff = palletOffsets[colIdx] + idxVal * count * 4;
                const arr = [];
                for (let k = 0; k < count; k++) arr.push(buf.readUInt32LE(pOff + k * 4));
                return arr;
            }
            return 0;
        }

        if (!isOffsetMap) {
            const byId = new Map();
            for (let r = 0; r < sec.recordCount; r++) {
                const recPos = recordsStart + r * recordSize;
                const id = hasNonInlineIds
                    ? buf.readUInt32LE(idListStart + r * 4)
                    : readField(recPos, 0, idIndex);
                const row = {
                    id,
                    recPos,
                    readField: (colIdx, asString = false) => readField(recPos, id, colIdx, asString),
                };
                records.push(row);
                byId.set(id, row);
            }
            for (let c = 0; c < sec.copyTableCount; c++) {
                const newId = buf.readUInt32LE(copyTableStart + c * 8);
                const oldId = buf.readUInt32LE(copyTableStart + c * 8 + 4);
                const src = byId.get(oldId);
                if (src) {
                    const row = {
                        id: newId,
                        recPos: src.recPos,
                        readField: (colIdx, asString = false) => readField(src.recPos, newId, colIdx, asString),
                    };
                    records.push(row);
                    byId.set(newId, row);
                }
            }
        }
    }

    return {
        magic,
        schemaVersion,
        schemaString,
        recordCount,
        fieldCount,
        totalFieldCount,
        recordSize,
        flags,
        idIndex,
        storageInfo,
        sectionCount,
        skippedEncryptedSections,
        records,
    };
}

export function loadMaps(casc) {
    const buf = casc.readFDID(1349477, { allowEncrypted: true });
    if (!buf) throw new Error("Failed to load Map.db2 (1349477)");
    const db = parseDb2(buf);

    // On WDC5 Map.db2 (1.60.1): inspect columns once if needed; WdtFileDataID is a valid FDID present in CASC.
    // Standard column layout (verify via CLI self-test):
    //   0: Directory (string), 1: MapName_lang (string), ..., WdtFileDataID (uint32)
    let wdtCol = -1;
    let instanceTypeCol = -1;
    // Detect WdtFileDataID column dynamically by matching Azeroth (775971) & Kalimdor (782779) on Map 0 & 1!
    const m0 = db.records.find((r) => r.id === 0);
    const m1 = db.records.find((r) => r.id === 1);
    if (m0 && m1) {
        for (let col = 0; col < db.totalFieldCount; col++) {
            const v0 = m0.readField(col, false);
            const v1 = m1.readField(col, false);
            if (v0 === 775971 && v1 === 782779) {
                wdtCol = col;
                break;
            }
        }
    }

    const maps = [];
    for (const r of db.records) {
        const directory = r.readField(0, true);
        const name = r.readField(1, true);
        const wdtFileDataID = wdtCol >= 0 ? r.readField(wdtCol, false) : 0;
        const wdtExists = wdtFileDataID > 0 ? casc.hasFDID(wdtFileDataID) : false;
        maps.push({
            id: r.id,
            directory,
            name,
            wdtFileDataID,
            wdtExists,
            rawFields: () => {
                const out = [];
                for (let c = 0; c < db.totalFieldCount; c++) out.push(r.readField(c, false));
                return out;
            },
        });
    }
    maps.sort((a, b) => a.id - b.id);
    return { maps, meta: { schemaString: db.schemaString, wdtCol, instanceTypeCol, skippedEncryptedSections: db.skippedEncryptedSections, totalFieldCount: db.totalFieldCount, storageInfo: db.storageInfo } };
}

// Verified wowf 1.60.1 GroundEffectTexture.db2 FDID = 1308499
// Columns: 0=Density, 1=TerrainTypeIdx (2=Stone/Cobble, 5=Grass, 6=Leaves, 8=Sand/Dirt, 9=Soggy), 2=DoodadId[4]
export function loadGroundEffects(casc, fdid = 1308499) {
    const buf = casc.readFDID(fdid, { allowEncrypted: true });
    if (!buf) return new Map();
    const db = parseDb2(buf);
    const out = new Map();
    for (const r of db.records) {
        const density = r.readField(0, false) || 0;
        const terrainTypeIdx = r.readField(1, false) || 0;
        const doodads = r.readField(2, false);
        const noDoodad = !Array.isArray(doodads) || doodads.every((x) => x === 0);
        out.set(r.id, { density, terrainTypeIdx, noDoodad });
    }
    return out;
}

// CLI self-test
const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url));
if (isMain) {
    const casc = openCasc();
    const { maps, meta } = loadMaps(casc);
    console.log("Map.db2 schema:", meta.schemaString, "wdtCol:", meta.wdtCol, "totalFieldCount:", meta.totalFieldCount);
    console.log("Skipped encrypted sections:", meta.skippedEncryptedSections);
    console.log(`Decoded ${maps.length} maps. Continent / key maps:`);
    for (const m of maps) {
        if (m.id === 0 || m.id === 1 || m.id === 2991 || m.id >= 2500 || (m.wdtExists && /azeroth|kalimdor|river|hyjal|north|outland|forever|classic/i.test(m.directory + " " + m.name))) {
            console.log(`  [${m.id}] dir="${m.directory}" name="${m.name}" wdt=${m.wdtFileDataID} exists=${m.wdtExists}`);
        }
    }
    casc.close();
}
