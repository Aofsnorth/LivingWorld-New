// World format converter: Anvil (.mca) zlib/uncompressed region parser/writer,
// Bedrock (.mcworld) subchunk v9 codec, and LWR2 interoperability.
namespace worldconvert;

import std;
import binary;
import core.net;
import world.chunk;
import world.persistence;

const ANVIL_SECTOR_BYTES: i64 = 4096;
const ANVIL_HEADER_BYTES: i64 = 8192; // 1024 locations (4B) + 1024 timestamps (4B)
const ANVIL_COMP_ZLIB:    u8  = 2;
const ANVIL_COMP_RAW:     u8  = 3;

struct AnvilLocation {
    sector_offset: u32,
    sector_count:  u8,
    timestamp:     u32,
}

fn floor_mod32(v: i32) -> i32 {
    let m = v % 32;
    return if m < 0 { m + 32 } else { m };
}

fn region_chunk_index(cx: i32, cz: i32) -> i64 {
    let lx = floor_mod32(cx);
    let lz = floor_mod32(cz);
    return lz * 32 + lx;
}

// Encodes a single chunk into a valid Anvil .mca region stream (compression type 2 = zlib).
fn encode_anvil_region_single(c: chunk::Chunk&, timestamp: u32, out: u8[>..]&) {
    var raw_payload: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, raw_payload);

    var comp_payload: u8[>..] = [];
    var comp_type = ANVIL_COMP_RAW;
    if net::zlib_compress(raw_payload, comp_payload) && comp_payload.len > 0 {
        comp_type = ANVIL_COMP_ZLIB;
    } else {
        comp_payload.clear();
        comp_payload.append(raw_payload);
    }

    var header: u8[8192] = [0; 8192];
    let idx = region_chunk_index(c.cx, c.cz);
    let total_chunk_bytes = 5 + comp_payload.len;
    let sectors = ((total_chunk_bytes + ANVIL_SECTOR_BYTES - 1) / ANVIL_SECTOR_BYTES) as u8;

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
    binary::write_i32be(out, (comp_payload.len + 1) as i32);
    out.push(comp_type);
    out.append(comp_payload);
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
    let body = mca[base + 5..base + 4 + plen];
    if comp == ANVIL_COMP_RAW {
        return persistence::decode_chunk_lwr2(body, out_chunk);
    }
    if comp == ANVIL_COMP_ZLIB {
        var dec: u8[>..] = [];
        if !net::zlib_decompress(body, dec) { return false; }
        return persistence::decode_chunk_lwr2(dec, out_chunk);
    }
    return false;
}

// Bedrock .mcworld subchunk v9 canonical storage serializer/deserializer (edition-agnostic).
// Format: [version=9][num_layers=1][subchunk_y:i8][palette_len:u16le][palette_u16le...][4096 x u16le indices]
fn encode_bedrock_subchunk(c: chunk::Chunk&, sec: i32, out: u8[>..]&) {
    if sec < 0 || sec >= chunk::SECTIONS { return; }
    let sy_idx: i8 = (sec - 4) as i8; // section 0 = Y -64..-49 -> subchunk index -4
    out.push(9);
    out.push(1);
    out.push(sy_idx as! u8);

    var pal:     u16[>..]  = [];
    var indices: u16[4096] = [0; 4096];
    let base_y = chunk::MIN_Y + sec * 16;
    var k: i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for ly in 16 {
                let st = chunk::get_block(c, lx as i32, base_y + (ly as i32), lz as i32);
                var found: i64 = -1;
                for pi in pal.len {
                    if pal[pi] == st {
                        found = pi;
                        break;
                    }
                }
                if found < 0 {
                    found = pal.len;
                    pal.push(st);
                }
                indices[k] = found as u16;
                k++;
            }
        }
    }
    binary::write_u16le(out, pal.len as u16);
    for p in pal { binary::write_u16le(out, p); }
    for i in 4096 { binary::write_u16le(out, indices[i]); }
}

fn decode_bedrock_subchunk(data: const u8[:], c: chunk::Chunk&) -> bool {
    if data.len < 5 || data[0] != 9 || data[1] < 1 { return false; }
    let sy_idx = data[2] as! i8;
    let sec = (sy_idx as i32) + 4;
    if sec < 0 || sec >= chunk::SECTIONS { return false; }
    let pal_len, ok1 = binary::read_u16le(data, 3);
    if !ok1 || pal_len == 0 { return false; }
    let idx_off: i64 = 5 + (pal_len as i64) * 2;
    if data.len < idx_off + 4096 * 2 { return false; }

    var pal: u16[>..] = [];
    for pi in pal_len {
        let st, _ = binary::read_u16le(data, 5 + (pi as i64) * 2);
        pal.push(st);
    }
    let base_y = chunk::MIN_Y + sec * 16;
    var k: i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for ly in 16 {
                let pi, _ = binary::read_u16le(data, idx_off + k * 2);
                let st = if pi < pal.len { pal[pi] } else { 0 as u16 };
                chunk::set_block_idx(c, chunk::block_index(lx as i32, base_y + (ly as i32), lz as i32), st);
                k++;
            }
        }
    }
    chunk::recompute_heightmap(c);
    return true;
}
