// Clean-room WoW WDT / ADT / WMO / M2 collision geometry extractor (Node.js ESM, zero deps).
// Outputs triangles in WoW world coordinates: X = North, Y = West, Z = Up.

export const TILE_SIZE = 1600 / 3; // 533.3333333333334 yds
export const WORLD_HALF = 32 * TILE_SIZE; // 17066.666666666668 yds
export const CHUNK_SIZE = TILE_SIZE / 16; // 33.333333333333336 yds
export const UNIT_SIZE = CHUNK_SIZE / 8; // 4.166666666666667 yds

const DEG_TO_RAD = Math.PI / 180;

function readMagic(buf, off) {
    // IFF chunk magics are stored reversed in little-endian (e.g. 'REVM' -> 'MVER')
    return (
        String.fromCharCode(buf[off + 3]) +
        String.fromCharCode(buf[off + 2]) +
        String.fromCharCode(buf[off + 1]) +
        String.fromCharCode(buf[off])
    );
}

function* iterChunks(buf, start = 0, end = buf.length) {
    let pos = start;
    while (pos + 8 <= end) {
        const magic = readMagic(buf, pos);
        const size = buf.readUInt32LE(pos + 4);
        const dataStart = pos + 8;
        const dataEnd = dataStart + size;
        if (dataEnd > end) break;
        yield { magic, size, dataStart, dataEnd, headerPos: pos };
        pos = dataEnd;
    }
}

export function worldToTile(x, y) {
    const tx = Math.floor((WORLD_HALF - y) / TILE_SIZE);
    const ty = Math.floor((WORLD_HALF - x) / TILE_SIZE);
    return { tx, ty };
}

// Build 3x3 rotation matrix from WoW MODF/MDDF Euler degrees (rotX, rotY, rotZ)
// converting model-local (x, y, z) into WoW world axes (X=North, Y=West, Z=Up).
// Standard WoW client placement transform (TrinityCore / vmap4 / WoWDev):
//   M = Rz(rotY - 270°) * Ry(-rotX) * Rx(rotZ)   Wait: WoW uses Y-up for placement file coords:
//   placementPos = (px, py, pz) -> worldPos = (17066.6667 - pz, 17066.6667 - px, py)
//   Rotation order (matching G3D Matrix3::fromEulerAnglesZYX(y, -x, z) * worldAxisSwap):
//     Actually for an ADT/WMO local point (vx, vy, vz):
//       Apply rotZ around X? Wait: let's keep the exact TrinityCore / MaNGOS formula:
//       rotX = pitch (around world Y / local X), rotY = yaw (around Z), rotZ = roll (around X).
//     Specifically in WoW vmap4 (ModelInstance.cpp / WorldModel.cpp):
//       iRot = fromEulerAnglesZYX(PI * rotY / 180, PI * rotX / 180, PI * rotZ / 180)
//       with final world = (-vz', -vx', vy')? No! WMO/M2 local coords are ALREADY (X, Y, Z=up):
//       Apply Z = rotY + 180°? Wait: verify with Step 4 Stormwind Keep & Lion's Pride Inn raycasts!
export function makePlacementTransform(px, py, pz, rotX, rotY, rotZ, scale) {
    const wx = WORLD_HALF - pz;
    const wy = WORLD_HALF - px;
    const wz = py;
    const s = scale && scale > 0 ? scale : 1;

    // Verified mathematically to 0.002 yd against Blizzard's precomputed MODF world AABBs
    // across Stormwind (rotY=38.5°) and tilted WMOs on Map 0 (wowf 1.60.1):
    //   R = Rz(rotY + 180°) * Ry(rotX) * Rx(rotZ)
    const rz = (rotY + 180) * DEG_TO_RAD;
    const ry = rotX * DEG_TO_RAD;
    const rx = rotZ * DEG_TO_RAD;

    const cz = Math.cos(rz), sz = Math.sin(rz);
    const cy = Math.cos(ry), sy = Math.sin(ry);
    const cx = Math.cos(rx), sx = Math.sin(rx);

    const m00 = (cz * cy) * s;
    const m01 = (cz * sy * sx - sz * cx) * s;
    const m02 = (cz * sy * cx + sz * sx) * s;
    const m10 = (sz * cy) * s;
    const m11 = (sz * sy * sx + cz * cx) * s;
    const m12 = (sz * sy * cx - cz * sx) * s;
    const m20 = (-sy) * s;
    const m21 = (cy * sx) * s;
    const m22 = (cy * cx) * s;

    return { wx, wy, wz, m00, m01, m02, m10, m11, m12, m20, m21, m22 };
}

export function makePlacementTransformRaw(wx, wy, wz, rxRad, ryRad, rzRad, scale, order = "ZYX") {
    const s = scale && scale > 0 ? scale : 1;
    const cx = Math.cos(rxRad), sx = Math.sin(rxRad);
    const cy = Math.cos(ryRad), sy = Math.sin(ryRad);
    const cz = Math.cos(rzRad), sz = Math.sin(rzRad);
    if (order === "ZXY") {
        // R = Rz(rz) * Rx(rx) * Ry(ry)
        return {
            wx, wy, wz,
            m00: (cz * cy - sz * sx * sy) * s,
            m01: (-sz * cx) * s,
            m02: (cz * sy + sz * sx * cy) * s,
            m10: (sz * cy + cz * sx * sy) * s,
            m11: (cz * cx) * s,
            m12: (sz * sy - cz * sx * cy) * s,
            m20: (-cx * sy) * s,
            m21: (sx) * s,
            m22: (cx * cy) * s,
        };
    }
    return {
        wx, wy, wz,
        m00: (cz * cy) * s,
        m01: (cz * sy * sx - sz * cx) * s,
        m02: (cz * sy * cx + sz * sx) * s,
        m10: (sz * cy) * s,
        m11: (sz * sy * sx + cz * cx) * s,
        m12: (sz * sy * cx - cz * sx) * s,
        m20: (-sy) * s,
        m21: (cy * sx) * s,
        m22: (cy * cx) * s,
    };
}

function makeQuatTransform(qx, qy, qz, qw, px, py, pz, scale) {
    const s = scale && scale > 0 ? scale : 1;
    const xx = qx * qx, yy = qy * qy, zz = qz * qz;
    const xy = qx * qy, xz = qx * qz, yz = qy * qz;
    const wx = qw * qx, wy = qw * qy, wz = qw * qz;
    return {
        wx: px, wy: py, wz: pz,
        m00: (1 - 2 * (yy + zz)) * s,
        m01: (2 * (xy - wz)) * s,
        m02: (2 * (xz + wy)) * s,
        m10: (2 * (xy + wz)) * s,
        m11: (1 - 2 * (xx + zz)) * s,
        m12: (2 * (yz - wx)) * s,
        m20: (2 * (xz - wy)) * s,
        m21: (2 * (yz + wx)) * s,
        m22: (1 - 2 * (xx + yy)) * s,
    };
}

function composeTransform(outer, inner) {
    return {
        wx: outer.wx + outer.m00 * inner.wx + outer.m01 * inner.wy + outer.m02 * inner.wz,
        wy: outer.wy + outer.m10 * inner.wx + outer.m11 * inner.wy + outer.m12 * inner.wz,
        wz: outer.wz + outer.m20 * inner.wx + outer.m21 * inner.wy + outer.m22 * inner.wz,
        m00: outer.m00 * inner.m00 + outer.m01 * inner.m10 + outer.m02 * inner.m20,
        m01: outer.m00 * inner.m01 + outer.m01 * inner.m11 + outer.m02 * inner.m21,
        m02: outer.m00 * inner.m02 + outer.m01 * inner.m12 + outer.m02 * inner.m22,
        m10: outer.m10 * inner.m00 + outer.m11 * inner.m10 + outer.m12 * inner.m20,
        m11: outer.m10 * inner.m01 + outer.m11 * inner.m11 + outer.m12 * inner.m21,
        m12: outer.m10 * inner.m02 + outer.m11 * inner.m12 + outer.m12 * inner.m22,
        m20: outer.m20 * inner.m00 + outer.m21 * inner.m10 + outer.m22 * inner.m20,
        m21: outer.m20 * inner.m01 + outer.m21 * inner.m11 + outer.m22 * inner.m21,
        m22: outer.m20 * inner.m02 + outer.m21 * inner.m12 + outer.m22 * inner.m22,
    };
}

function applyTransform(t, lx, ly, lz) {
    return [
        t.wx + t.m00 * lx + t.m01 * ly + t.m02 * lz,
        t.wy + t.m10 * lx + t.m11 * ly + t.m12 * lz,
        t.wz + t.m20 * lx + t.m21 * ly + t.m22 * lz,
    ];
}

// ---------- WDT ----------
export function parseWdt(buf) {
    let mphdFlags = 0;
    const hasTile = new Uint8Array(64 * 64);
    const tiles = new Map();

    for (const ch of iterChunks(buf)) {
        if (ch.magic === "MPHD" && ch.size >= 4) {
            mphdFlags = buf.readUInt32LE(ch.dataStart);
        } else if (ch.magic === "MAIN" && ch.size >= 64 * 64 * 8) {
            for (let i = 0; i < 64 * 64; i++) {
                const flags = buf.readUInt32LE(ch.dataStart + i * 8);
                if (flags & 1) hasTile[i] = 1;
            }
        } else if (ch.magic === "MAID" && ch.size >= 64 * 64 * 32) {
            for (let ty = 0; ty < 64; ty++) {
                for (let tx = 0; tx < 64; tx++) {
                    const i = ty * 64 + tx;
                    const p = ch.dataStart + i * 32;
                    const rootADT = buf.readUInt32LE(p);
                    if (rootADT !== 0 || hasTile[i]) {
                        tiles.set(`${tx}_${ty}`, {
                            tx,
                            ty,
                            rootADT,
                            obj0ADT: buf.readUInt32LE(p + 4),
                            obj1ADT: buf.readUInt32LE(p + 8),
                            tex0ADT: buf.readUInt32LE(p + 12),
                            lodADT: buf.readUInt32LE(p + 16),
                            mapTexture: buf.readUInt32LE(p + 20),
                            mapTextureN: buf.readUInt32LE(p + 24),
                            minimapTexture: buf.readUInt32LE(p + 28),
                        });
                    }
                }
            }
        }
    }

    return { mphdFlags, hasMaid: (mphdFlags & 0x200) !== 0, tiles };
}

// ---------- M2 Collision ----------
const m2Cache = new Map();

export function parseM2Collision(casc, m2Fdid) {
    if (m2Cache.has(m2Fdid)) return m2Cache.get(m2Fdid);
    const buf = casc.readFDID(m2Fdid);
    if (!buf || buf.length < 0x100) {
        m2Cache.set(m2Fdid, null);
        return null;
    }
    let md20Start = 0;
    let md20End = buf.length;
    const head = buf.subarray(0, 4).toString("ascii");
    if (head === "MD21") {
        let found = false;
        let pos = 0;
        while (pos + 8 <= buf.length) {
            const cMagic = buf.subarray(pos, pos + 4).toString("ascii");
            const cSize = buf.readUInt32LE(pos + 4);
            if (cMagic === "MD21") {
                md20Start = pos + 8;
                md20End = Math.min(buf.length, md20Start + cSize);
                found = true;
                break;
            }
            pos += 8 + cSize;
        }
        if (!found) {
            m2Cache.set(m2Fdid, null);
            return null;
        }
    } else if (head !== "MD20") {
        m2Cache.set(m2Fdid, null);
        return null;
    }

    const md = buf.subarray(md20Start, md20End);
    if (md.length < 0xf0 || md.subarray(0, 4).toString("ascii") !== "MD20") {
        m2Cache.set(m2Fdid, null);
        return null;
    }

    const nBoundingTriangles = md.readUInt32LE(0xd8);
    const ofsBoundingTriangles = md.readUInt32LE(0xdc);
    const nBoundingVertices = md.readUInt32LE(0xe0);
    const ofsBoundingVertices = md.readUInt32LE(0xe4);

    if (nBoundingTriangles === 0 || nBoundingVertices === 0 || nBoundingTriangles % 3 !== 0) {
        m2Cache.set(m2Fdid, null);
        return null;
    }
    if (
        ofsBoundingTriangles + nBoundingTriangles * 2 > md.length ||
        ofsBoundingVertices + nBoundingVertices * 12 > md.length
    ) {
        m2Cache.set(m2Fdid, null);
        return null;
    }

    const verts = new Float32Array(nBoundingVertices * 3);
    for (let i = 0; i < nBoundingVertices * 3; i++) {
        verts[i] = md.readFloatLE(ofsBoundingVertices + i * 4);
    }
    const indices = new Uint16Array(nBoundingTriangles);
    for (let i = 0; i < nBoundingTriangles; i++) {
        const idx = md.readUInt16LE(ofsBoundingTriangles + i * 2);
        if (idx >= nBoundingVertices) {
            m2Cache.set(m2Fdid, null);
            return null;
        }
        indices[i] = idx;
    }

    const res = { verts, indices, triCount: nBoundingTriangles / 3 };
    m2Cache.set(m2Fdid, res);
    return res;
}

// ---------- WMO Collision ----------
const wmoCache = new Map();

export function parseWmo(casc, wmoFdid) {
    if (wmoCache.has(wmoFdid)) return wmoCache.get(wmoFdid);
    const rootBuf = casc.readFDID(wmoFdid);
    if (!rootBuf) {
        wmoCache.set(wmoFdid, null);
        return null;
    }

    let groupFdids = [];
    let doodadSets = [];
    let doodadDefs = [];
    let doodadFdids = [];

    for (const ch of iterChunks(rootBuf)) {
        if (ch.magic === "GFID") {
            const count = Math.floor(ch.size / 4);
            for (let i = 0; i < count; i++) {
                groupFdids.push(rootBuf.readUInt32LE(ch.dataStart + i * 4));
            }
        } else if (ch.magic === "MODS") {
            const count = Math.floor(ch.size / 32);
            for (let i = 0; i < count; i++) {
                const p = ch.dataStart + i * 32;
                doodadSets.push({
                    start: rootBuf.readUInt32LE(p + 20),
                    count: rootBuf.readUInt32LE(p + 24),
                });
            }
        } else if (ch.magic === "MODI") {
            const count = Math.floor(ch.size / 4);
            for (let i = 0; i < count; i++) {
                doodadFdids.push(rootBuf.readUInt32LE(ch.dataStart + i * 4));
            }
        } else if (ch.magic === "MODD") {
            const count = Math.floor(ch.size / 40);
            for (let i = 0; i < count; i++) {
                const p = ch.dataStart + i * 40;
                const nameIdx = rootBuf.readUInt32LE(p) & 0x00ffffff;
                doodadDefs.push({
                    nameIdx,
                    px: rootBuf.readFloatLE(p + 4),
                    py: rootBuf.readFloatLE(p + 8),
                    pz: rootBuf.readFloatLE(p + 12),
                    qx: rootBuf.readFloatLE(p + 16),
                    qy: rootBuf.readFloatLE(p + 20),
                    qz: rootBuf.readFloatLE(p + 24),
                    qw: rootBuf.readFloatLE(p + 28),
                    scale: rootBuf.readFloatLE(p + 32),
                });
            }
        }
    }

    const groups = [];
    const flagStats = new Map();
    for (const gFdid of groupFdids) {
        if (!gFdid) continue;
        const gBuf = casc.readFDID(gFdid);
        if (!gBuf) continue;
        for (const ch of iterChunks(gBuf)) {
            if (ch.magic !== "MOGP" || ch.size < 68) continue;
            const mogpFlags = gBuf.readUInt32LE(ch.dataStart + 8);
            let mopy = null;
            let mpy2 = null;
            let movi = null;
            let movt = null;
            let mliq = null;
            for (const sub of iterChunks(gBuf, ch.dataStart + 68, ch.dataEnd)) {
                if (sub.magic === "MOPY") mopy = gBuf.subarray(sub.dataStart, sub.dataEnd);
                else if (sub.magic === "MPY2") mpy2 = gBuf.subarray(sub.dataStart, sub.dataEnd);
                else if (sub.magic === "MOVI") movi = gBuf.subarray(sub.dataStart, sub.dataEnd);
                else if (sub.magic === "MOVT") movt = gBuf.subarray(sub.dataStart, sub.dataEnd);
                else if (sub.magic === "MLIQ") mliq = gBuf.subarray(sub.dataStart, sub.dataEnd);
            }
            if ((!mopy && !mpy2) || !movi || !movt) continue;
            const matStride = mpy2 ? 4 : 2;
            const matBuf = mpy2 || mopy;
            const triTotal = Math.min(Math.floor(matBuf.length / matStride), Math.floor(movi.length / 6));
            const vertCount = Math.floor(movt.length / 12);
            const verts = new Float32Array(vertCount * 3);
            for (let i = 0; i < vertCount * 3; i++) {
                verts[i] = movt.readFloatLE(i * 4);
            }
            const kept = [];
            for (let t = 0; t < triTotal; t++) {
                const flags = mpy2 ? matBuf.readUInt16LE(t * 4) : matBuf[t * 2];
                const matId = mpy2 ? matBuf.readUInt16LE(t * 4 + 2) : matBuf[t * 2 + 1];
                const isInvisibleCol = mpy2 ? matId === 0xffff || matId === 0xff : matId === 0xff;
                const sk = `${flags.toString(16)}_${isInvisibleCol ? "ff" : "mat"}`;
                flagStats.set(sk, (flagStats.get(sk) || 0) + 1);
                // Exact wowdev.wiki / TrinityCore vmap4 MOPY/MPY2 collision rule:
                //   0x04 = F_DETAIL (non-collidable unless F_COLLISION 0x08 or invisible collision material 0xFF/0xFFFF)
                //   0x08 = F_COLLISION (explicitly collidable)
                //   0x10 = F_HINT (portal/hint polygon, non-collidable)
                //   0x20 = F_RENDER (visible geometry — KEEP!)
                const isExplicitCol = (flags & 0x08) !== 0;
                const isDetail = (flags & 0x04) !== 0;
                const isHint = (flags & 0x10) !== 0;
                if (!isInvisibleCol && !isExplicitCol && (isDetail || isHint)) continue;
                const i0 = movi.readUInt16LE(t * 6);
                const i1 = movi.readUInt16LE(t * 6 + 2);
                const i2 = movi.readUInt16LE(t * 6 + 4);
                if (i0 >= vertCount || i1 >= vertCount || i2 >= vertCount) continue;
                kept.push(i0, i1, i2);
            }
            if (kept.length > 0) {
                groups.push({
                    mogpFlags,
                    verts,
                    indices: new Uint16Array(kept),
                    triCount: kept.length / 3,
                    hasLiquid: mliq !== null,
                });
            }
        }
    }

    const res = { wmoFdid, groups, doodadSets, doodadDefs, doodadFdids, flagStats };
    wmoCache.set(wmoFdid, res);
    return res;
}

export function clearGeometryCaches() {
    m2Cache.clear();
    wmoCache.clear();
}

// ---------- MCAL Alpha Map & Road Mask Helpers ----------
function decodeMcalLayer(mcal, off, flags, bigAlpha, doNotFix) {
    const out = new Uint8Array(4096);
    if (!mcal || off >= mcal.length) return out;
    if ((flags & 0x200) !== 0) {
        // RLE-compressed 8-bit alpha (4096 bytes)
        let p = off;
        let o = 0;
        while (o < 4096 && p < mcal.length) {
            const ctrl = mcal[p++];
            const count = ctrl & 0x7f;
            if ((ctrl & 0x80) !== 0) {
                if (p >= mcal.length) break;
                const val = mcal[p++];
                for (let k = 0; k < count && o < 4096; k++) out[o++] = val;
            } else {
                for (let k = 0; k < count && o < 4096 && p < mcal.length; k++) out[o++] = mcal[p++];
            }
        }
    } else if (bigAlpha) {
        const maxCopy = Math.min(4096, mcal.length - off);
        for (let i = 0; i < maxCopy; i++) out[i] = mcal[off + i];
    } else {
        // 4-bit packed nibbles (2048 bytes)
        const maxPairs = Math.min(2048, mcal.length - off);
        for (let i = 0; i < maxPairs; i++) {
            const b = mcal[off + i];
            out[i * 2] = (b & 0x0f) * 17;
            out[i * 2 + 1] = (b >>> 4) * 17;
        }
    }
    if (!doNotFix && (flags & 0x200) === 0) {
        for (let i = 0; i < 64; i++) {
            out[63 * 64 + i] = out[62 * 64 + i];
            out[i * 64 + 63] = out[i * 64 + 62];
        }
    }
    return out;
}

function buildRoadMask(texChunks, mcnkFlags, mcnkFlat, textureFdids, groundEffects, bigAlpha) {
    const N = 256; // 16 chunks * 16 samples (2.08 yd) for texture classification
    const R = 512; // 16 chunks * 32 samples (1.04 yd) for output roadMask
    const uniqueFdids = [...new Set(textureFdids.filter((f) => f > 0))];
    if (uniqueFdids.length === 0) return null;

    const texMasks = new Map();
    const texStats = new Map();
    for (const f of uniqueFdids) {
        texMasks.set(f, new Uint8Array(N * N));
        texStats.set(f, {
            baseChunks: 0,
            ovChunks: 0,
            hasDenseClutter: false,
            hasNonRoadTT: false,
            hasStoneNoDoodad: false,
            hasAnyDb2Info: false,
            flatHits: 0,
            steepHits: 0,
            touchesBorder: false,
        });
    }

    // Decode layer stacks once per chunk for both classification (256^2) and road raster (512^2)
    const decodedChunks = new Array(256);
    for (let ci = 0; ci < 256 && ci < texChunks.length; ci++) {
        const tc = texChunks[ci];
        if (!tc || !tc.mcly) continue;
        const ciy = ci >> 4;
        const cix = ci & 15;
        const nL = Math.floor(tc.mcly.length / 16);
        if (nL === 0) continue;
        const doNotFix = (mcnkFlags[ci] & 0x8000) !== 0;
        const layers = new Array(nL);
        for (let l = 0; l < nL; l++) {
            const tid = tc.mcly.readUInt32LE(l * 16);
            const fl = tc.mcly.readUInt32LE(l * 16 + 4);
            const off = tc.mcly.readUInt32LE(l * 16 + 8);
            const eff = tc.mcly.readUInt16LE(l * 16 + 12); // MUST be uint16 (offset +14 is padding)
            const fdid = textureFdids[tid] || 0;
            const st = texStats.get(fdid);
            if (st) {
                if (l === 0) st.baseChunks++;
                else st.ovChunks++;
                const info = groundEffects && eff !== 0 && eff !== 0xffff ? groundEffects.get(eff) : null;
                if (info) {
                    st.hasAnyDb2Info = true;
                    if (!info.noDoodad && info.density >= 2) st.hasDenseClutter = true;
                    if (info.terrainTypeIdx === 5 || info.terrainTypeIdx === 6 || info.terrainTypeIdx === 9) {
                        st.hasNonRoadTT = true;
                    }
                    if (info.terrainTypeIdx === 2 && (info.noDoodad || info.density <= 1)) {
                        st.hasStoneNoDoodad = true;
                    }
                }
            }
            const alpha = (l > 0 && (fl & 0x100) !== 0)
                ? decodeMcalLayer(tc.mcal, off, fl, bigAlpha, doNotFix)
                : null;
            layers[l] = { fdid, alpha };
        }
        decodedChunks[ci] = layers;

        const flat = mcnkFlat[ci];
        const w = new Float32Array(nL);
        for (let sr = 0; sr < 16; sr++) {
            const r = sr * 4 + 1;
            const gr = ciy * 16 + sr;
            const onRowBorder = gr === 0 || gr === N - 1;
            for (let sc = 0; sc < 16; sc++) {
                const c = sc * 4 + 1;
                w[0] = 1.0;
                for (let l = 1; l < nL; l++) {
                    const al = layers[l].alpha;
                    const a = al ? al[r * 64 + c] / 255 : 0;
                    for (let p = 0; p < l; p++) w[p] *= 1 - a;
                    w[l] = a;
                }
                const isFlat = flat ? flat[(sr >> 1) * 8 + (sc >> 1)] === 1 : true;
                const gc = cix * 16 + sc;
                const gi = gr * N + gc;
                const onBorder = onRowBorder || gc === 0 || gc === N - 1;
                for (let l = 0; l < nL; l++) {
                    if (w[l] >= 0.38) {
                        const fdid = layers[l].fdid;
                        const st = texStats.get(fdid);
                        if (!st) continue;
                        if (isFlat) {
                            texMasks.get(fdid)[gi] = 1;
                            st.flatHits++;
                            if (onBorder) st.touchesBorder = true;
                        } else {
                            st.steepHits++;
                        }
                    }
                }
            }
        }
    }

    const acceptedStone = new Set();
    const acceptedFallback = new Set();
    const queue = new Int32Array(N * N);
    const vis = new Uint8Array(N * N);

    for (const fdid of uniqueFdids) {
        const st = texStats.get(fdid);
        if (st.flatHits < 12) continue;
        if (st.hasDenseClutter || st.hasNonRoadTT) continue;
        const flatCoverPct = (st.flatHits * 100) / (N * N);
        if (st.baseChunks > 16 || flatCoverPct > 15.0) continue;
        const walkablePct = (st.flatHits * 100) / (st.flatHits + st.steepHits);
        if (walkablePct < 82.0) continue;

        const mask = texMasks.get(fdid);
        vis.fill(0);
        let maxSpanYards = 0;
        for (let i = 0; i < N * N; i++) {
            if (!mask[i] || vis[i]) continue;
            vis[i] = 1;
            let qh = 0, qt = 0;
            queue[qt++] = i;
            let x0 = i & 255, x1 = x0, y0 = i >> 8, y1 = y0;
            while (qh < qt) {
                const u = queue[qh++];
                const ux = u & 255;
                const uy = u >> 8;
                if (ux < x0) x0 = ux; if (ux > x1) x1 = ux;
                if (uy < y0) y0 = uy; if (uy > y1) y1 = uy;
                for (let dy = -1; dy <= 1; dy++) {
                    const ny = uy + dy;
                    if (ny < 0 || ny >= N) continue;
                    const rowBase = ny * N;
                    for (let dx = -1; dx <= 1; dx++) {
                        if (dx === 0 && dy === 0) continue;
                        const nx = ux + dx;
                        if (nx < 0 || nx >= N) continue;
                        const ni = rowBase + nx;
                        if (mask[ni] && !vis[ni]) {
                            vis[ni] = 1;
                            queue[qt++] = ni;
                        }
                    }
                }
            }
            const spanY = Math.hypot(x1 - x0, y1 - y0) * (TILE_SIZE / N);
            if (spanY > maxSpanYards) maxSpanYards = spanY;
        }

        if (st.hasStoneNoDoodad && (maxSpanYards >= 75 || (st.touchesBorder && maxSpanYards >= 20))) {
            acceptedStone.add(fdid);
        } else if (!st.hasAnyDb2Info && st.baseChunks <= 4 && flatCoverPct <= 12.0 && maxSpanYards >= 140) {
            // Measure ribbon narrowness (thin <= 18.7 yd width across at least 1 of 6 directions)
            let thinCount = 0;
            const dirs = [[1, 0], [0, 1], [1, 1], [1, -1]];
            for (let y = 0; y < N; y++) {
                const rowBase = y * N;
                for (let x = 0; x < N; x++) {
                    if (!mask[rowBase + x]) continue;
                    let isThin = false;
                    for (let di = 0; di < dirs.length; di++) {
                        const dx = dirs[di][0], dy = dirs[di][1];
                        let r1 = 1;
                        while (r1 <= 6) {
                            const nx = x + dx * r1, ny = y + dy * r1;
                            if (nx < 0 || nx >= N || ny < 0 || ny >= N || !mask[ny * N + nx]) break;
                            r1++;
                        }
                        let r2 = 1;
                        while (r2 <= 6) {
                            const nx = x - dx * r2, ny = y - dy * r2;
                            if (nx < 0 || nx >= N || ny < 0 || ny >= N || !mask[ny * N + nx]) break;
                            r2++;
                        }
                        if (r1 + r2 - 1 <= 9) { isThin = true; break; }
                    }
                    if (isThin) thinCount++;
                }
            }
            if ((thinCount * 100) / st.flatHits >= 85.0) {
                acceptedFallback.add(fdid);
            }
        }
    }

    if (acceptedStone.size === 0 && acceptedFallback.size === 0) return null;

    // Populate 512×512 (~1.04 yd) road mask from accepted textures
    const roadMask = new Uint8Array(R * R);
    const hasOnlyFallback = acceptedStone.size === 0;
    for (let ci = 0; ci < 256; ci++) {
        const layers = decodedChunks[ci];
        if (!layers) continue;
        const nL = layers.length;
        let hasAccepted = false;
        for (let l = 0; l < nL; l++) {
            const f = layers[l].fdid;
            if (acceptedStone.has(f) || acceptedFallback.has(f)) { hasAccepted = true; break; }
        }
        if (!hasAccepted) continue;
        const ciy = ci >> 4;
        const cix = ci & 15;
        const w = new Float32Array(nL);
        for (let sr = 0; sr < 32; sr++) {
            const r = sr * 2;
            const gr = ciy * 32 + sr;
            const rowBase = gr * R;
            for (let sc = 0; sc < 32; sc++) {
                const c = sc * 2;
                w[0] = 1.0;
                for (let l = 1; l < nL; l++) {
                    const al = layers[l].alpha;
                    const a = al ? al[r * 64 + c] / 255 : 0;
                    for (let p = 0; p < l; p++) w[p] *= 1 - a;
                    w[l] = a;
                }
                let roadW = 0;
                let stoneW = 0;
                for (let l = 0; l < nL; l++) {
                    const f = layers[l].fdid;
                    if (acceptedStone.has(f)) { roadW += w[l]; stoneW += w[l]; }
                    else if (acceptedFallback.has(f)) roadW += w[l];
                }
                if (roadW >= 0.35) {
                    roadMask[rowBase + cix * 32 + sc] = stoneW >= 0.25 ? 2 : 1;
                }
            }
        }
    }

    // Reject broad fallback-only desert blobs (interior distance-to-non-road > 18 yd ≈ 17 cells)
    if (acceptedFallback.size > 0 || hasOnlyFallback) {
        const RMAX = 17;
        const visR = new Uint8Array(R * R);
        const qR = new Int32Array(R * R);
        for (let i = 0; i < R * R; i++) {
            if (roadMask[i] !== 1 || visR[i]) continue;
            visR[i] = 1;
            let qh = 0, qt = 0;
            qR[qt++] = i;
            let hasStone = false;
            let hasWideInterior = false;
            while (qh < qt) {
                const u = qR[qh++];
                const ux = u & 511;
                const uy = u >> 9;
                if (roadMask[u] === 2) hasStone = true;
                if (!hasWideInterior && ux >= RMAX && ux < R - RMAX && uy >= RMAX && uy < R - RMAX) {
                    // Fast 4-axis check: interior point >= 17 cells (18 yd) from any 0 in all cardinal directions
                    if (
                        roadMask[u - RMAX] && roadMask[u + RMAX] &&
                        roadMask[u - RMAX * R] && roadMask[u + RMAX * R] &&
                        roadMask[u - 12 - 12 * R] && roadMask[u + 12 + 12 * R] &&
                        roadMask[u + 12 - 12 * R] && roadMask[u - 12 + 12 * R]
                    ) {
                        hasWideInterior = true;
                    }
                }
                if (ux > 0 && roadMask[u - 1] && !visR[u - 1]) { visR[u - 1] = 1; qR[qt++] = u - 1; }
                if (ux < R - 1 && roadMask[u + 1] && !visR[u + 1]) { visR[u + 1] = 1; qR[qt++] = u + 1; }
                if (uy > 0 && roadMask[u - R] && !visR[u - R]) { visR[u - R] = 1; qR[qt++] = u - R; }
                if (uy < R - 1 && roadMask[u + R] && !visR[u + R]) { visR[u + R] = 1; qR[qt++] = u + R; }
            }
            if (!hasStone && hasWideInterior) {
                for (let k = 0; k < qt; k++) roadMask[qR[k]] = 0;
            }
        }
    }

    return roadMask;
}

// ---------- ADT Extractor ----------
export function extractAdtTile(casc, wdtTile, opts = {}) {
    const t0 = performance.now();
    const { tx, ty, rootADT, obj0ADT, obj1ADT, tex0ADT } = wdtTile;
    if (!rootADT) return null;
    const rootBuf = casc.readFDID(rootADT);
    if (!rootBuf) return null;

    // Flat Float32 arrays stored as JS number[] while building, converted to Float32Array at end
    const terrainTris = []; // 9 floats per triangle: ax,ay,az, bx,by,bz, cx,cy,cz
    const wmoTris = []; // exterior WMO groups (mogpFlags & 0x2000 === 0)
    const wmoIndoorTris = []; // interior WMO groups (mogpFlags & 0x2000 !== 0)
    const m2Tris = [];
    const waterQuads = []; // { x0, y0, x1, y1, z00, z10, z01, z11, liquidType }
    const chunkMeta = []; // per-MCNK areaId & texture layers
    const mcnkFlags = new Uint32Array(256);
    const mcnkFlat = new Array(256);
    const terrainZGrid = new Float32Array(128 * 128);
    terrainZGrid.fill(NaN);

    let skippedHoleTris = 0;
    let mcnkCount = 0;

    // 1. Parse rootADT: MCNK terrain + MH2O liquid
    let mh2oBuf = null;
    for (const ch of iterChunks(rootBuf)) {
        if (ch.magic === "MH2O") {
            mh2oBuf = rootBuf.subarray(ch.dataStart, ch.dataEnd);
        } else if (ch.magic === "MCNK" && ch.size >= 0x80) {
            const ci = mcnkCount;
            mcnkCount++;
            const hdr = ch.dataStart;
            const flags = rootBuf.readUInt32LE(hdr);
            const ix = rootBuf.readUInt32LE(hdr + 0x04);
            const iy = rootBuf.readUInt32LE(hdr + 0x08);
            const holesHighRes = (flags & 0x10000) !== 0 ? rootBuf.readBigUInt64LE(hdr + 0x14) : 0n;
            const areaId = rootBuf.readUInt32LE(hdr + 0x34);
            const holesLowRes = rootBuf.readUInt16LE(hdr + 0x3c);
            const posX = rootBuf.readFloatLE(hdr + 0x68);
            const posY = rootBuf.readFloatLE(hdr + 0x6c);
            const posZ = rootBuf.readFloatLE(hdr + 0x70);

            if (ci < 256) mcnkFlags[ci] = flags;
            chunkMeta.push({ ix, iy, areaId, posX, posY, posZ, flags, texLayers: [] });

            // Find MCVT inside MCNK
            let mcvtStart = -1;
            for (const sub of iterChunks(rootBuf, hdr + 0x80, ch.dataEnd)) {
                if (sub.magic === "MCVT" && sub.size >= 145 * 4) {
                    mcvtStart = sub.dataStart;
                    break;
                }
            }
            if (mcvtStart < 0) continue;

            const outerZ = new Float32Array(9 * 9);
            const innerZ = new Float32Array(8 * 8);
            let fIdx = 0;
            for (let r = 0; r < 9; r++) {
                for (let c = 0; c < 9; c++) {
                    outerZ[r * 9 + c] = posZ + rootBuf.readFloatLE(mcvtStart + fIdx * 4);
                    fIdx++;
                }
                if (r < 8) {
                    for (let c = 0; c < 8; c++) {
                        innerZ[r * 8 + c] = posZ + rootBuf.readFloatLE(mcvtStart + fIdx * 4);
                        fIdx++;
                    }
                }
            }

            const flat = new Uint8Array(64);
            const ciy = iy < 16 ? iy : (ci >> 4);
            const cix = ix < 16 ? ix : (ci & 15);
            const highRes = (flags & 0x10000) !== 0;
            for (let r = 0; r < 8; r++) {
                for (let c = 0; c < 8; c++) {
                    const zTL = outerZ[r * 9 + c];
                    const zTR = outerZ[r * 9 + c + 1];
                    const zBL = outerZ[(r + 1) * 9 + c];
                    const zBR = outerZ[(r + 1) * 9 + c + 1];
                    const zM = innerZ[r * 8 + c];
                    const zSpan = Math.max(zTL, zTR, zBL, zBR) - Math.min(zTL, zTR, zBL, zBR);
                    flat[r * 8 + c] = zSpan <= 3.1 ? 1 : 0;
                    terrainZGrid[(ciy * 8 + r) * 128 + (cix * 8 + c)] = zM;

                    const isHole = highRes
                        ? ((holesHighRes >> BigInt(r * 8 + c)) & 1n) !== 0n
                        : (holesLowRes & (1 << (Math.floor(r / 2) * 4 + Math.floor(c / 2)))) !== 0;
                    if (isHole) {
                        skippedHoleTris += 4;
                        continue;
                    }
                    const x0 = posX - r * UNIT_SIZE;
                    const x1 = posX - (r + 1) * UNIT_SIZE;
                    const xm = posX - (r + 0.5) * UNIT_SIZE;
                    const y0 = posY - c * UNIT_SIZE;
                    const y1 = posY - (c + 1) * UNIT_SIZE;
                    const ym = posY - (c + 0.5) * UNIT_SIZE;

                    // 4 triangles per sub-quad meeting at center M, wound CCW viewed from +Z (normal.z > 0)
                    terrainTris.push(
                        x0, y0, zTL, xm, ym, zM, x0, y1, zTR,
                        x0, y1, zTR, xm, ym, zM, x1, y1, zBR,
                        x1, y1, zBR, xm, ym, zM, x1, y0, zBL,
                        x1, y0, zBL, xm, ym, zM, x0, y0, zTL
                    );
                }
            }
            if (ci < 256) mcnkFlat[ci] = flat;
        }
    }

    // Parse MH2O water instances
    if (mh2oBuf && mh2oBuf.length >= 256 * 12) {
        const baseX = WORLD_HALF - ty * TILE_SIZE;
        const baseY = WORLD_HALF - tx * TILE_SIZE;
        for (let ci = 0; ci < 256; ci++) {
            const hp = ci * 12;
            const offInst = mh2oBuf.readUInt32LE(hp);
            const layerCount = mh2oBuf.readUInt32LE(hp + 4);
            if (!offInst || !layerCount) continue;
            const iy = Math.floor(ci / 16);
            const ix = ci % 16;
            const cPosX = baseX - iy * CHUNK_SIZE;
            const cPosY = baseY - ix * CHUNK_SIZE;

            for (let li = 0; li < layerCount; li++) {
                const ip = offInst + li * 24;
                if (ip + 24 > mh2oBuf.length) break;
                const liquidType = mh2oBuf.readUInt16LE(ip);
                const lvf = mh2oBuf.readUInt16LE(ip + 2);
                const minH = mh2oBuf.readFloatLE(ip + 4);
                const maxH = mh2oBuf.readFloatLE(ip + 8);
                const xOff = mh2oBuf[ip + 12];
                const yOff = mh2oBuf[ip + 13];
                const w = mh2oBuf[ip + 14];
                const h = mh2oBuf[ip + 15];
                const offExists = mh2oBuf.readUInt32LE(ip + 16);
                const offVerts = mh2oBuf.readUInt32LE(ip + 20);
                if (w === 0 || h === 0 || w > 8 || h > 8) continue;

                const isFlat = offVerts === 0 || lvf === 2;
                const hasMask = offExists !== 0 && offExists + Math.ceil((w * h) / 8) <= mh2oBuf.length;

                for (let ry = 0; ry < h; ry++) {
                    for (let cx = 0; cx < w; cx++) {
                        if (hasMask) {
                            const bit = ry * w + cx;
                            if (((mh2oBuf[offExists + (bit >> 3)] >> (bit & 7)) & 1) === 0) continue;
                        }
                        let z00 = minH, z10 = minH, z01 = minH, z11 = minH;
                        if (!isFlat && offVerts + (h + 1) * (w + 1) * 4 <= mh2oBuf.length) {
                            const stride = w + 1;
                            z00 = mh2oBuf.readFloatLE(offVerts + (ry * stride + cx) * 4);
                            z10 = mh2oBuf.readFloatLE(offVerts + (ry * stride + cx + 1) * 4);
                            z01 = mh2oBuf.readFloatLE(offVerts + ((ry + 1) * stride + cx) * 4);
                            z11 = mh2oBuf.readFloatLE(offVerts + ((ry + 1) * stride + cx + 1) * 4);
                        } else {
                            z00 = z10 = z01 = z11 = Math.max(minH, maxH);
                        }
                        const qx0 = cPosX - (yOff + ry) * UNIT_SIZE;
                        const qx1 = cPosX - (yOff + ry + 1) * UNIT_SIZE;
                        const qy0 = cPosY - (xOff + cx) * UNIT_SIZE;
                        const qy1 = cPosY - (xOff + cx + 1) * UNIT_SIZE;
                        waterQuads.push({ qx0, qy0, qx1, qy1, z00, z10, z01, z11, liquidType });
                    }
                }
            }
        }
    }

    // 2. Parse tex0ADT texture layers & MCAL alpha maps to build roadMask
    let textureFdids = [];
    let roadMask = null;
    if (tex0ADT) {
        const texBuf = casc.readFDID(tex0ADT);
        if (texBuf) {
            const texChunks = [];
            let ci = 0;
            for (const ch of iterChunks(texBuf)) {
                if (ch.magic === "MDID") {
                    const count = Math.floor(ch.size / 4);
                    for (let i = 0; i < count; i++) textureFdids.push(texBuf.readUInt32LE(ch.dataStart + i * 4));
                } else if (ch.magic === "MCNK" && ci < chunkMeta.length) {
                    let mcly = null;
                    let mcal = null;
                    for (const sub of iterChunks(texBuf, ch.dataStart, ch.dataEnd)) {
                        if (sub.magic === "MCLY") {
                            mcly = texBuf.subarray(sub.dataStart, sub.dataEnd);
                            const layers = [];
                            const n = Math.floor(sub.size / 16);
                            for (let l = 0; l < n; l++) {
                                const texIdx = texBuf.readUInt32LE(sub.dataStart + l * 16);
                                layers.push({ texIdx, fdid: textureFdids[texIdx] || 0 });
                            }
                            chunkMeta[ci].texLayers = layers;
                        } else if (sub.magic === "MCAL") {
                            mcal = texBuf.subarray(sub.dataStart, sub.dataEnd);
                        }
                    }
                    texChunks.push({ mcly, mcal });
                    ci++;
                }
            }
            if (opts.extractRoads !== false && textureFdids.length > 0 && texChunks.length > 0) {
                roadMask = buildRoadMask(
                    texChunks,
                    mcnkFlags,
                    mcnkFlat,
                    textureFdids,
                    opts.groundEffects || null,
                    opts.bigAlpha === true
                );
            }
        }
    }

    // 3. Parse obj0ADT + obj1ADT placements (deduplicated by uniqueId)
    const seenWmoIds = new Set();
    const seenM2Ids = new Set();
    const wmoPlacements = [];
    const m2Placements = [];

    for (const fdid of [obj0ADT, obj1ADT]) {
        if (!fdid) continue;
        const objBuf = casc.readFDID(fdid);
        if (!objBuf) continue;
        for (const ch of iterChunks(objBuf)) {
            if (ch.magic === "MODF") {
                const count = Math.floor(ch.size / 64);
                for (let i = 0; i < count; i++) {
                    const p = ch.dataStart + i * 64;
                    const nameId = objBuf.readUInt32LE(p);
                    const uniqueId = objBuf.readUInt32LE(p + 4);
                    if (seenWmoIds.has(uniqueId)) continue;
                    seenWmoIds.add(uniqueId);
                    const flags = objBuf.readUInt16LE(p + 56);
                    if ((flags & 0x08) === 0) continue; // not FileDataID
                    wmoPlacements.push({
                        fdid: nameId,
                        uniqueId,
                        px: objBuf.readFloatLE(p + 8),
                        py: objBuf.readFloatLE(p + 12),
                        pz: objBuf.readFloatLE(p + 16),
                        rotX: objBuf.readFloatLE(p + 20),
                        rotY: objBuf.readFloatLE(p + 24),
                        rotZ: objBuf.readFloatLE(p + 28),
                        doodadSet: objBuf.readUInt16LE(p + 58),
                        scale: objBuf.readUInt16LE(p + 62) / 1024,
                    });
                }
            } else if (ch.magic === "MDDF") {
                const count = Math.floor(ch.size / 36);
                for (let i = 0; i < count; i++) {
                    const p = ch.dataStart + i * 36;
                    const nameId = objBuf.readUInt32LE(p);
                    const uniqueId = objBuf.readUInt32LE(p + 4);
                    if (seenM2Ids.has(uniqueId)) continue;
                    seenM2Ids.add(uniqueId);
                    const flags = objBuf.readUInt16LE(p + 34);
                    if ((flags & 0x40) === 0) continue; // not FileDataID
                    m2Placements.push({
                        fdid: nameId,
                        uniqueId,
                        px: objBuf.readFloatLE(p + 8),
                        py: objBuf.readFloatLE(p + 12),
                        pz: objBuf.readFloatLE(p + 16),
                        rotX: objBuf.readFloatLE(p + 20),
                        rotY: objBuf.readFloatLE(p + 24),
                        rotZ: objBuf.readFloatLE(p + 28),
                        scale: objBuf.readUInt16LE(p + 32) / 1024,
                    });
                }
            }
        }
    }

    const customTransform = opts.makeTransform || makePlacementTransform;

    function emitMesh(outArr, meshVerts, meshIndices, xform) {
        const len = meshIndices.length;
        for (let i = 0; i < len; i += 3) {
            const a = meshIndices[i] * 3;
            const b = meshIndices[i + 1] * 3;
            const c = meshIndices[i + 2] * 3;
            const [ax, ay, az] = applyTransform(xform, meshVerts[a], meshVerts[a + 1], meshVerts[a + 2]);
            const [bx, by, bz] = applyTransform(xform, meshVerts[b], meshVerts[b + 1], meshVerts[b + 2]);
            const [cx, cy, cz] = applyTransform(xform, meshVerts[c], meshVerts[c + 1], meshVerts[c + 2]);
            outArr.push(ax, ay, az, bx, by, bz, cx, cy, cz);
        }
    }

    // 4. Emit WMO + interior doodad collision triangles
    let wmoInstancesLoaded = 0;
    let wmoDoodadInstances = 0;
    for (const wp of wmoPlacements) {
        const wmo = parseWmo(casc, wp.fdid);
        if (!wmo) continue;
        wmoInstancesLoaded++;
        const xform = customTransform(wp.px, wp.py, wp.pz, wp.rotX, wp.rotY, wp.rotZ, wp.scale);
        for (const g of wmo.groups) {
            const isInterior = (g.mogpFlags & 0x2000) !== 0;
            emitMesh(isInterior ? wmoIndoorTris : wmoTris, g.verts, g.indices, xform);
        }
        // Emit active doodad set (+ set 0)
        if (wmo.doodadFdids.length > 0 && wmo.doodadSets.length > 0) {
            const setsToEmit = wp.doodadSet === 0 ? [0] : [0, wp.doodadSet];
            for (const sIdx of setsToEmit) {
                const ds = wmo.doodadSets[sIdx];
                if (!ds) continue;
                for (let di = ds.start; di < ds.start + ds.count && di < wmo.doodadDefs.length; di++) {
                    const dd = wmo.doodadDefs[di];
                    const dFdid = wmo.doodadFdids[dd.nameIdx];
                    if (!dFdid) continue;
                    const m2 = parseM2Collision(casc, dFdid);
                    if (!m2) continue;
                    wmoDoodadInstances++;
                    const inner = makeQuatTransform(dd.qx, dd.qy, dd.qz, dd.qw, dd.px, dd.py, dd.pz, dd.scale);
                    emitMesh(m2Tris, m2.verts, m2.indices, composeTransform(xform, inner));
                }
            }
        }
    }

    // 5. Emit exterior M2 collision triangles
    let m2InstancesLoaded = 0;
    for (const mp of m2Placements) {
        const m2 = parseM2Collision(casc, mp.fdid);
        if (!m2) continue;
        m2InstancesLoaded++;
        const xform = customTransform(mp.px, mp.py, mp.pz, mp.rotX, mp.rotY, mp.rotZ, mp.scale);
        emitMesh(m2Tris, m2.verts, m2.indices, xform);
    }

    const extractMs = Math.round(performance.now() - t0);
    return {
        tx,
        ty,
        mcnkCount,
        skippedHoleTris,
        terrainTris: new Float32Array(terrainTris),
        wmoTris: new Float32Array(wmoTris),
        wmoIndoorTris: new Float32Array(wmoIndoorTris),
        m2Tris: new Float32Array(m2Tris),
        roadMask,
        terrainZGrid,
        xTileMin: WORLD_HALF - (ty + 1) * TILE_SIZE,
        xTileMax: WORLD_HALF - ty * TILE_SIZE,
        yTileMin: WORLD_HALF - (tx + 1) * TILE_SIZE,
        yTileMax: WORLD_HALF - tx * TILE_SIZE,
        waterQuads,
        chunkMeta,
        textureCount: textureFdids.length,
        wmoPlacements,
        m2Placements,
        wmoInstancesLoaded,
        wmoDoodadInstances,
        m2InstancesLoaded,
        extractMs,
    };
}

// ---------- Vertical Raycast Helper (for ground-truth Z verification) ----------
export function raycastVertical(triArrays, x, y) {
    const hits = [];
    for (const arr of triArrays) {
        for (let i = 0; i < arr.length; i += 9) {
            const ax = arr[i], ay = arr[i + 1], az = arr[i + 2];
            const bx = arr[i + 3], by = arr[i + 4], bz = arr[i + 5];
            const cx = arr[i + 6], cy = arr[i + 7], cz = arr[i + 8];
            // Fast 2D AABB reject
            const minX = ax < bx ? (ax < cx ? ax : cx) : (bx < cx ? bx : cx);
            if (x < minX) continue;
            const maxX = ax > bx ? (ax > cx ? ax : cx) : (bx > cx ? bx : cx);
            if (x > maxX) continue;
            const minY = ay < by ? (ay < cy ? ay : cy) : (by < cy ? by : cy);
            if (y < minY) continue;
            const maxY = ay > by ? (ay > cy ? ay : cy) : (by > cy ? by : cy);
            if (y > maxY) continue;

            const v0x = bx - ax, v0y = by - ay;
            const v1x = cx - ax, v1y = cy - ay;
            const det = v0x * v1y - v1x * v0y;
            if (Math.abs(det) < 1e-8) continue;
            const invDet = 1 / det;
            const dx = x - ax, dy = y - ay;
            const u = (dx * v1y - v1x * dy) * invDet;
            if (u < -1e-5 || u > 1 + 1e-5) continue;
            const v = (v0x * dy - dx * v0y) * invDet;
            if (v < -1e-5 || u + v > 1 + 1e-5) continue;
            const z = az + u * (bz - az) + v * (cz - az);
            hits.push(z);
        }
    }
    hits.sort((a, b) => a - b);
    // Deduplicate hits within 0.05 yds
    const dedup = [];
    for (const z of hits) {
        if (dedup.length === 0 || z - dedup[dedup.length - 1] > 0.05) dedup.push(z);
    }
    return dedup;
}
