// Columnar binary tile mesh format (CNV2) for ChronoNav offline pipeline.
// Stores one ADT tile's Recast convex polygon mesh in compression-friendly columnar layout:
//   X, Y quantized to 1/16 yd (uint16 over 533.33 yd -> max 8533)
//   Z quantized to 1/16 yd relative to zMin (uint16 -> 4096 yd vertical span)

export const AREA_NULL = 0;
export const AREA_GROUND = 1;
export const AREA_ROAD = 2;
export const AREA_ROUGH = 3;
export const AREA_SHALLOW = 4;
export const AREA_SWIM = 5;

export const QUANT_SCALE = 16; // 1/16 yard = 0.0625 yd precision (32× finer than APR zstep=2!)
export const MAX_VERTS_PER_POLY = 6;
export const NULL_NEIGHBOR = 0xffff;

export function encodeCnv(tile) {
    // tile: { mapId, tx, ty, xMin, yMin, zMin, verts: Uint16Array (3*nv), polys: [{ v: number[], n: number[], area: number }] }
    const nv = tile.verts.length / 3;
    const np = tile.polys.length;
    let totalEdges = 0;
    for (let i = 0; i < np; i++) totalEdges += tile.polys[i].v.length;

    // Header (28B): 'CNV2'(4) + mapId(u16) + tx(u8) + ty(u8) + xMin(f32) + yMin(f32) + zMin(f32) + nv(u32) + np(u32)
    // Columns: vx[nv](u16) + vy[nv](u16) + vz[nv](u16) + areas[np](u8) + vCounts[np](u8) + polyVerts[totalEdges](u16) + polyNeighbors[totalEdges](u16)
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

export function decodeCnv(buf) {
    const magic = buf.subarray(0, 4).toString("ascii");
    if (magic !== "CNV2") {
        throw new Error(`Invalid CNV2 magic: "${magic}"`);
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
