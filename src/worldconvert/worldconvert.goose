// World format converter: Anvil (.mca) region header parser/writer & LWR2 interoperability.
namespace worldconvert;

import std;
import binary;
import world.chunk;
import world.persistence;

const ANVIL_SECTOR_BYTES: i64 = 4096;
const ANVIL_HEADER_BYTES: i64 = 8192; // 1024 locations (4B) + 1024 timestamps (4B)

struct AnvilLocation {
    sector_offset: u32,
    sector_count:  u8,
    timestamp:     u32,
}

fn region_chunk_index(cx: i32, cz: i32) -> i64 {
    let lx = cx % 32;
    let lz = cz % 32;
    return (lz * 32 + lx);
}

// Encodes a single chunk into a minimal valid Anvil .mca region byte stream (compression type 3 = uncompressed).
fn encode_anvil_region_single(c: chunk::Chunk&, timestamp: u32, out: u8[>..]&) {
    var payload: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, payload);

    // Build 8192-byte header (locations + timestamps)
    var header: u8[8192] = [0; 8192];
    let idx = region_chunk_index(c.cx, c.cz);
    let total_chunk_bytes = 5 + payload.len;
    let sectors = ((total_chunk_bytes + ANVIL_SECTOR_BYTES - 1) / ANVIL_SECTOR_BYTES) as u8;
    // Offset = 2 (right after 2 header sectors)
    let loc_off = idx * 4;
    header[loc_off] = 0;
    header[loc_off + 1] = 0;
    header[loc_off + 2] = 2;
    header[loc_off + 3] = sectors;

    let ts_off = 4096 + idx * 4;
    header[ts_off] = ((timestamp >> 24) & 0xFF) as u8;
    header[ts_off + 1] = ((timestamp >> 16) & 0xFF) as u8;
    header[ts_off + 2] = ((timestamp >> 8) & 0xFF) as u8;
    header[ts_off + 3] = (timestamp & 0xFF) as u8;

    for b in header { out.push(b); }
    // Chunk length (i32be) + compression type (3 = uncompressed) + payload + sector padding
    binary::write_i32be(out, (payload.len + 1) as i32);
    out.push(3);
    out.append(payload);
    let pad_bytes = sectors * ANVIL_SECTOR_BYTES - total_chunk_bytes;
    for _ in pad_bytes { out.push(0); }
}

fn read_anvil_location(mca: const u8[:], cx: i32, cz: i32) -> AnvilLocation, bool {
    if mca.len < ANVIL_HEADER_BYTES { return AnvilLocation { sector_offset: 0, sector_count: 0, timestamp: 0 }, false; }
    let idx = region_chunk_index(cx, cz);
    let loc_raw, ok1 = binary::read_u32be(mca, idx * 4);
    let ts, ok2 = binary::read_u32be(mca, 4096 + idx * 4);
    if !ok1 || !ok2 { return AnvilLocation { sector_offset: 0, sector_count: 0, timestamp: 0 }, false; }
    return AnvilLocation {
        sector_offset: loc_raw >> 8,
        sector_count:  (loc_raw & 0xFF) as u8,
        timestamp:     ts,
    }, true;
}

fn decode_anvil_chunk(mca: const u8[:], cx: i32, cz: i32, out_chunk: chunk::Chunk&) -> bool {
    let loc, ok = read_anvil_location(mca, cx, cz);
    if !ok || loc.sector_offset < 2 || loc.sector_count == 0 { return false; }
    let base = loc.sector_offset * ANVIL_SECTOR_BYTES;
    let plen, ok2 = binary::read_i32be(mca, base);
    if !ok2 || plen <= 1 || base + 4 + plen > mca.len { return false; }
    let comp = mca[base + 4];
    if comp != 3 { return false; }
    return persistence::decode_chunk_lwr2(mca[base + 5..base + 4 + plen], out_chunk);
}
