// Columnar + delta/byte-split binary tile mesh formats (CNV2 legacy + CNV3 compact) for ChronoNav.
// Stores one ADT tile's Recast convex polygon mesh in 1/16 yd integer quantization:
//   X, Y quantized to 1/16 yd (uint16 over 533.33 yd -> max 8533)
//   Z quantized to 1/16 yd relative to zMin (uint16 -> 4096 yd vertical span)

export const AREA_NULL = 0;
export const AREA_GROUND = 1;
export const AREA_ROAD = 2;
export const AREA_ROUGH = 3;
export const AREA_SHALLOW = 4;
export const AREA_SWIM = 5;
export const AREA_LIFT = 6;
export const AREA_INDOOR = 7;

export const QUANT_SCALE = 16; // 1/16 yard = 0.0625 yd precision (32× finer than APR zstep=2!)
export const MAX_VERTS_PER_POLY = 6;
export const NULL_NEIGHBOR = 0xffff;

function zigZagEncode(n) {
    return (n >= 0 ? n * 2 : -n * 2 - 1) & 0xffff;
}

function zigZagDecode(u) {
    return (u & 1) === 0 ? u >>> 1 : -((u >>> 1) + 1);
}

// Neighbor encoding for CNV3:
//   0         = wall / NULL_NEIGHBOR (0xffff)
//   1..4      = Recast border portal (0x8000 | 0..3)
//   5..65535  = internal neighbor polygon encoded as 5 + zigZag(nb - polyIdx)
export function encodeNeighborDelta(nb, polyIdx) {
    if (nb === NULL_NEIGHBOR) return 0;
    if (nb >= 0x8000) return 1 + (nb & 3);
    const zz = zigZagEncode(nb - polyIdx);
    const v = 5 + zz;
    return v <= 0xffff ? v : 0;
}

export function decodeNeighborDelta(code, polyIdx) {
    if (code === 0) return NULL_NEIGHBOR;
    if (code <= 4) return 0x8000 | (code - 1);
    return (polyIdx + zigZagDecode(code - 5)) & 0xffff;
}

function writeSplitU16(buf, pos, arr) {
    const n = arr.length;
    for (let i = 0; i < n; i++) buf[pos + i] = arr[i] & 0xff;
    pos += n;
    for (let i = 0; i < n; i++) buf[pos + i] = (arr[i] >>> 8) & 0xff;
    return pos + n;
}

function readSplitU16(buf, pos, n, out) {
    const hiBase = pos + n;
    for (let i = 0; i < n; i++) out[i] = buf[pos + i] | (buf[hiBase + i] << 8);
    return pos + n * 2;
}

// CNV2 encoder (used by bake_navmesh.mjs intermediate .cnv files)
export function encodeCnv(tile) {
    const nv = tile.verts.length / 3;
    const np = tile.polys.length;
    let totalEdges = 0;
    for (let i = 0; i < np; i++) totalEdges += tile.polys[i].v.length;

    const buf = Buffer.allocUnsafe(28 + nv * 6 + np * 2 + totalEdges * 4);
    buf.write("CNV2", 0, "ascii");
    buf.writeUInt16LE(tile.mapId, 4);
    buf.writeUInt8(tile.tx, 6);
    buf.writeUInt8(tile.ty, 7);
    buf.writeFloatLE(tile.xMin, 8);
    buf.writeFloatLE(tile.yMin, 12);
    buf.writeFloatLE(tile.zMin, 16);
    buf.writeUInt32LE(nv, 20);
    buf.writeUInt32LE(np, 24);

    let px = 28;
    let py = px + nv * 2;
    let pz = py + nv * 2;
    for (let i = 0; i < nv; i++) {
        buf.writeUInt16LE(tile.verts[i * 3], px);
        buf.writeUInt16LE(tile.verts[i * 3 + 1], py);
        buf.writeUInt16LE(tile.verts[i * 3 + 2], pz);
        px += 2; py += 2; pz += 2;
    }

    let pArea = pz;
    let pCnt = pArea + np;
    let pVert = pCnt + np;
    let pNbr = pVert + totalEdges * 2;
    for (let i = 0; i < np; i++) {
        const poly = tile.polys[i];
        const k = poly.v.length;
        buf.writeUInt8(poly.area, pArea++);
        buf.writeUInt8(k, pCnt++);
        for (let j = 0; j < k; j++) {
            buf.writeUInt16LE(poly.v[j], pVert);
            buf.writeUInt16LE(poly.n[j], pNbr);
            pVert += 2; pNbr += 2;
        }
    }
    return buf;
}

// CNV3 encoder: integer-origin header + delta-coded + byte-split columns (fast Lua 5.1 decode & max zlib ratio)
export function encodeCnv3(tile) {
    const nv = tile.verts.length / 3;
    const np = tile.polys.length;
    let totalEdges = 0;
    for (let i = 0; i < np; i++) totalEdges += tile.polys[i].v.length;

    const dx = new Uint16Array(nv);
    const dy = new Uint16Array(nv);
    const dz = new Uint16Array(nv);
    let prevX = 0, prevY = 0, prevZ = 0;
    for (let i = 0; i < nv; i++) {
        const x = tile.verts[i * 3];
        const y = tile.verts[i * 3 + 1];
        const z = tile.verts[i * 3 + 2];
        dx[i] = (x - prevX) & 0xffff;
        dy[i] = (y - prevY) & 0xffff;
        dz[i] = (z - prevZ) & 0xffff;
        prevX = x; prevY = y; prevZ = z;
    }

    const vDelta = new Uint16Array(totalEdges);
    const nDelta = new Uint16Array(totalEdges);
    let ei = 0, prevV = 0;
    for (let i = 0; i < np; i++) {
        const poly = tile.polys[i];
        const k = poly.v.length;
        for (let j = 0; j < k; j++) {
            const v = poly.v[j];
            vDelta[ei] = (v - prevV) & 0xffff;
            prevV = v;
            nDelta[ei] = encodeNeighborDelta(poly.n[j], i);
            ei++;
        }
    }

    // Header (28 bytes): 'CNV3'(4) + mapId(u16) + tx(u8) + ty(u8) + xMin16(i32) + yMin16(i32) + zMin16(i32) + nv(u32) + np(u32)
    const buf = Buffer.allocUnsafe(28 + nv * 6 + np * 2 + totalEdges * 4);
    buf.write("CNV3", 0, "ascii");
    buf.writeUInt16LE(tile.mapId, 4);
    buf.writeUInt8(tile.tx, 6);
    buf.writeUInt8(tile.ty, 7);
    buf.writeInt32LE(Math.round(tile.xMin * QUANT_SCALE), 8);
    buf.writeInt32LE(Math.round(tile.yMin * QUANT_SCALE), 12);
    buf.writeInt32LE(Math.round(tile.zMin * QUANT_SCALE), 16);
    buf.writeUInt32LE(nv, 20);
    buf.writeUInt32LE(np, 24);

    let p = 28;
    p = writeSplitU16(buf, p, dx);
    p = writeSplitU16(buf, p, dy);
    p = writeSplitU16(buf, p, dz);
    for (let i = 0; i < np; i++) buf[p++] = tile.polys[i].area;
    for (let i = 0; i < np; i++) buf[p++] = tile.polys[i].v.length;
    p = writeSplitU16(buf, p, vDelta);
    p = writeSplitU16(buf, p, nDelta);
    return buf;
}

export function decodeCnv(buf) {
    const magic = buf.subarray(0, 4).toString("ascii");
    if (magic === "CNV3") {
        const mapId = buf.readUInt16LE(4);
        const tx = buf.readUInt8(6);
        const ty = buf.readUInt8(7);
        const xMin = buf.readInt32LE(8) / QUANT_SCALE;
        const yMin = buf.readInt32LE(12) / QUANT_SCALE;
        const zMin = buf.readInt32LE(16) / QUANT_SCALE;
        const nv = buf.readUInt32LE(20);
        const np = buf.readUInt32LE(24);
        let p = 28;
        const dx = new Uint16Array(nv), dy = new Uint16Array(nv), dz = new Uint16Array(nv);
        p = readSplitU16(buf, p, nv, dx);
        p = readSplitU16(buf, p, nv, dy);
        p = readSplitU16(buf, p, nv, dz);
        const verts = new Uint16Array(nv * 3);
        let vx = 0, vy = 0, vz = 0;
        for (let i = 0; i < nv; i++) {
            vx = (vx + dx[i]) & 0xffff;
            vy = (vy + dy[i]) & 0xffff;
            vz = (vz + dz[i]) & 0xffff;
            verts[i * 3] = vx; verts[i * 3 + 1] = vy; verts[i * 3 + 2] = vz;
        }
        const areas = buf.subarray(p, p + np); p += np;
        const vCounts = buf.subarray(p, p + np); p += np;
        let totalEdges = 0;
        for (let i = 0; i < np; i++) totalEdges += vCounts[i];
        const vDelta = new Uint16Array(totalEdges), nDelta = new Uint16Array(totalEdges);
        p = readSplitU16(buf, p, totalEdges, vDelta);
        p = readSplitU16(buf, p, totalEdges, nDelta);
        const polys = new Array(np);
        let ei = 0, prevV = 0;
        for (let i = 0; i < np; i++) {
            const k = vCounts[i];
            const v = new Array(k);
            const n = new Array(k);
            for (let j = 0; j < k; j++) {
                prevV = (prevV + vDelta[ei]) & 0xffff;
                v[j] = prevV;
                n[j] = decodeNeighborDelta(nDelta[ei], i);
                ei++;
            }
            polys[i] = { v, n, area: areas[i] };
        }
        return { mapId, tx, ty, xMin, yMin, zMin, verts, polys };
    }
    if (magic !== "CNV2") {
        throw new Error(`Invalid CNV magic: "${magic}"`);
    }
    const mapId = buf.readUInt16LE(4);
    const tx = buf.readUInt8(6);
    const ty = buf.readUInt8(7);
    const xMin = buf.readFloatLE(8);
    const yMin = buf.readFloatLE(12);
    const zMin = buf.readFloatLE(16);
    const nv = buf.readUInt32LE(20);
    const np = buf.readUInt32LE(24);

    let px = 28;
    let py = px + nv * 2;
    let pz = py + nv * 2;
    const verts = new Uint16Array(nv * 3);
    for (let i = 0; i < nv; i++) {
        verts[i * 3] = buf.readUInt16LE(px);
        verts[i * 3 + 1] = buf.readUInt16LE(py);
        verts[i * 3 + 2] = buf.readUInt16LE(pz);
        px += 2; py += 2; pz += 2;
    }

    let pArea = pz;
    let pCnt = pArea + np;
    let totalEdges = 0;
    for (let i = 0; i < np; i++) totalEdges += buf[pCnt + i];
    let pVert = pCnt + np;
    let pNbr = pVert + totalEdges * 2;

    const polys = new Array(np);
    for (let i = 0; i < np; i++) {
        const area = buf[pArea++];
        const k = buf[pCnt++];
        const v = new Array(k);
        const n = new Array(k);
        for (let j = 0; j < k; j++) {
            v[j] = buf.readUInt16LE(pVert);
            n[j] = buf.readUInt16LE(pNbr);
            pVert += 2; pNbr += 2;
        }
        polys[i] = { v, n, area };
    }
    return { mapId, tx, ty, xMin, yMin, zMin, verts, polys };
}

export function getPolyVertWorld(tile, vIdx) {
    return [
        tile.xMin + tile.verts[vIdx * 3] / QUANT_SCALE,
        tile.yMin + tile.verts[vIdx * 3 + 1] / QUANT_SCALE,
        tile.zMin + tile.verts[vIdx * 3 + 2] / QUANT_SCALE,
    ];
}

export function getPolyCenterWorld(tile, poly) {
    let sx = 0, sy = 0, sz = 0;
    const k = poly.v.length;
    for (let i = 0; i < k; i++) {
        const vi = poly.v[i] * 3;
        sx += tile.verts[vi];
        sy += tile.verts[vi + 1];
        sz += tile.verts[vi + 2];
    }
    return [
        tile.xMin + sx / (k * QUANT_SCALE),
        tile.yMin + sy / (k * QUANT_SCALE),
        tile.zMin + sz / (k * QUANT_SCALE),
    ];
}
