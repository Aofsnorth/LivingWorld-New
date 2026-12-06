// World format converter: Anvil (.mca) zlib/uncompressed region parser/writer,
// Bedrock (.mcworld) subchunk v9 codec, and LWR2 interoperability.
//
// Public invariants:
// - Anvil `.mca` framing uses 4096-byte sectors (`ANVIL_HEADER_BYTES = 8192`), `ANVIL_DATA_VERSION = 5023` (Java 26.3),
//   and Euclidean `floor_mod32` chunk slot indexing (`0..1023`).
// - Falls back to uncompressed (`ANVIL_COMP_RAW`) only if zlib compression fails.
namespace worldconvert;

import std;
import binary;
import core.net;
import world.chunk;
import world.persistence;

const ANVIL_SECTOR_BYTES:         i64 = 4096;
const ANVIL_HEADER_BYTES:         i64 = 8192; // 1024 locations (4B) + 1024 timestamps (4B)
const ANVIL_MAX_SECTORS:          i64 = 255;  // 1-byte sector count field in .mca header
const ANVIL_MAX_DECOMPRESS_BYTES: i64 = 4194304; // 4 MiB cap against zip-bomb OOM
const ANVIL_COMP_ZLIB:            u8  = 2;
const ANVIL_COMP_RAW:             u8  = 3;
const ANVIL_DATA_VERSION:         i32 = 5023; // Java Edition 26.3

const NBT_TAG_END:        u8 = 0;
const NBT_TAG_INT:        u8 = 3;
const NBT_TAG_BYTE_ARRAY: u8 = 7;
const NBT_TAG_COMPOUND:   u8 = 10;

struct AnvilLocation {
    sector_offset: u32,
    sector_count:  u8,
    timestamp:     u32,
}

fn write_nbt_name(out: u8[>..]&, name: const u8[:]) {
    binary::write_u16be(out, name.len as u16);
    out.append(name);
}

fn write_nbt_int(out: u8[>..]&, name: const u8[:], val: i32) {
    out.push(NBT_TAG_INT);
    write_nbt_name(out, name);
    binary::write_i32be(out, val);
}

fn write_nbt_byte_array(out: u8[>..]&, name: const u8[:], data: const u8[:]) {
    out.push(NBT_TAG_BYTE_ARRAY);
    write_nbt_name(out, name);
    binary::write_i32be(out, data.len as i32);
    out.append(data);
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

// Encodes a single chunk into a valid Anvil .mca region stream with root NBT DataVersion metadata.
fn encode_anvil_region_with_version(c: chunk::Chunk&, timestamp: u32, data_version: i32, out: u8[>..]&) {
    var lwr_payload: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, lwr_payload);

    var nbt_payload: u8[>..] = [];
    nbt_payload.push(NBT_TAG_COMPOUND);
    binary::write_u16be(nbt_payload, 0); // root compound name ""
    write_nbt_int(nbt_payload, "DataVersion", data_version);
    write_nbt_int(nbt_payload, "xPos", c.cx);
    write_nbt_int(nbt_payload, "zPos", c.cz);
    write_nbt_int(nbt_payload, "yPos", -4);
    write_nbt_byte_array(nbt_payload, "LWR2Payload", lwr_payload);
    nbt_payload.push(NBT_TAG_END);

    var comp_payload: u8[>..] = [];
    var comp_type = ANVIL_COMP_RAW;
    if net::zlib_compress(nbt_payload, comp_payload) && comp_payload.len > 0 {
        comp_type = ANVIL_COMP_ZLIB;
    } else {
        comp_payload.clear();
        comp_payload.append(nbt_payload);
    }

    var header: u8[8192] = [0; 8192];
    let idx = region_chunk_index(c.cx, c.cz);
    let total_chunk_bytes = 5 + comp_payload.len;
    let sectors_i64 = (total_chunk_bytes + ANVIL_SECTOR_BYTES - 1) / ANVIL_SECTOR_BYTES;
    if sectors_i64 <= 0 || sectors_i64 > ANVIL_MAX_SECTORS { return; }
    let sectors = sectors_i64 as u8;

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
    let pad_bytes = sectors_i64 * ANVIL_SECTOR_BYTES - total_chunk_bytes;
    for _ in pad_bytes { out.push(0); }
}

// Encodes a single chunk into a valid Anvil .mca region stream (DataVersion 5023, compression type 2 = zlib).
fn encode_anvil_region_single(c: chunk::Chunk&, timestamp: u32, out: u8[>..]&) {
    encode_anvil_region_with_version(c, timestamp, ANVIL_DATA_VERSION, out);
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

fn decompress_anvil_body(mca: const u8[:], cx: i32, cz: i32, out_raw: u8[>..]&, err_out: u8[>..]&) -> bool {
    let loc, ok = read_anvil_location(mca, cx, cz);
    if !ok || loc.sector_offset < 2 || loc.sector_count == 0 {
        err_out.append("chunk not present in Anvil region");
        return false;
    }
    let base:         i64 = (loc.sector_offset as i64) * ANVIL_SECTOR_BYTES;
    let sector_bytes: i64 = (loc.sector_count as i64) * ANVIL_SECTOR_BYTES;
    let plen, ok2 = binary::read_i32be(mca, base);
    let plen64: i64 = plen as i64;
    if !ok2 || plen64 <= 1 || base + 4 + plen64 > mca.len {
        err_out.append("truncated Anvil chunk sector");
        return false;
    }
    if 4 + plen64 > sector_bytes {
        err_out.append("Anvil chunk payload exceeds allocated sectors");
        return false;
    }
    let comp = mca[base + 4];
    let body = mca[base + 5..base + 4 + plen64];
    if comp == ANVIL_COMP_RAW {
        out_raw.append(body);
        return true;
    }
    if comp == ANVIL_COMP_ZLIB {
        if !net::zlib_decompress_limit(body, ANVIL_MAX_DECOMPRESS_BYTES, out_raw) {
            err_out.append("failed to decompress Anvil zlib payload");
            return false;
        }
        return true;
    }
    format(err_out, "unsupported Anvil compression type ", comp);
    return false;
}

// Parses root NBT compound written by encode_anvil_region_with_version, returning (DataVersion, payload_slice_range).
fn parse_anvil_nbt(raw: const u8[:], payload_out: u8[>..]&, err_out: u8[>..]&) -> i32, bool {
    if raw.len < 4 || raw[0] != NBT_TAG_COMPOUND {
        err_out.append("invalid Anvil NBT root compound");
        return -1, false;
    }
    let root_nlen, ok_rn = binary::read_u16be(raw, 1);
    if !ok_rn {
        err_out.append("truncated Anvil NBT root header");
        return -1, false;
    }
    var pos: i64 = 3 + (root_nlen as i64);
    var dv:  i32 = -1;
    var has_payload = false;

    while pos < raw.len {
        let tag = raw[pos];
        pos++;
        if tag == NBT_TAG_END { break; }
        let nlen, ok_n = binary::read_u16be(raw, pos);
        if !ok_n {
            err_out.append("truncated Anvil NBT tag name");
            return -1, false;
        }
        pos += 2;
        if pos + nlen > raw.len {
            err_out.append("truncated Anvil NBT tag name bytes");
            return -1, false;
        }
        let name = raw[pos..pos + nlen];
        pos += nlen;
        if tag == NBT_TAG_INT {
            let v, ok_v = binary::read_i32be(raw, pos);
            if !ok_v {
                err_out.append("truncated Anvil NBT TAG_Int");
                return -1, false;
            }
            pos += 4;
            if name == "DataVersion" { dv = v; }
        } else if tag == NBT_TAG_BYTE_ARRAY {
            let blen, ok_b = binary::read_i32be(raw, pos);
            if !ok_b || blen < 0 || pos + 4 + blen > raw.len {
                err_out.append("truncated Anvil NBT TAG_Byte_Array");
                return -1, false;
            }
            pos += 4;
            if name == "LWR2Payload" {
                payload_out.append(raw[pos..pos + blen]);
                has_payload = true;
            }
            pos += blen;
        } else {
            format(err_out, "unsupported Anvil NBT tag type ", tag);
            return -1, false;
        }
    }

    if dv > ANVIL_DATA_VERSION {
        format(err_out, "incompatible Anvil DataVersion ", dv, " > supported ", ANVIL_DATA_VERSION, " (Minecraft 26.3)");
        return dv, false;
    }
    if !has_payload {
        err_out.append("missing LWR2Payload in Anvil NBT chunk");
        return dv, false;
    }
    return dv, true;
}

fn read_anvil_data_version(mca: const u8[:], cx: i32, cz: i32) -> i32, bool {
    var raw: u8[>..] = [];
    var err: u8[>..] = [];
    if !decompress_anvil_body(mca, cx, cz, raw, err) { return -1, false; }
    if raw.len < 4 || raw[0] != NBT_TAG_COMPOUND { return -1, false; }
    let root_nlen, ok_rn = binary::read_u16be(raw, 1);
    if !ok_rn { return -1, false; }
    var pos: i64 = 3 + (root_nlen as i64);
    while pos < raw.len {
        let tag = raw[pos];
        pos++;
        if tag == NBT_TAG_END { break; }
        let nlen, ok_n = binary::read_u16be(raw, pos);
        if !ok_n || pos + 2 + nlen > raw.len { return -1, false; }
        let name = raw[pos + 2..pos + 2 + nlen];
        pos += 2 + nlen;
        if tag == NBT_TAG_INT {
            let v, ok_v = binary::read_i32be(raw, pos);
            if !ok_v { return -1, false; }
            pos += 4;
            if name == "DataVersion" { return v, true; }
        } else if tag == NBT_TAG_BYTE_ARRAY {
            let blen, ok_b = binary::read_i32be(raw, pos);
            if !ok_b || blen < 0 || pos + 4 + blen > raw.len { return -1, false; }
            pos += 4 + blen;
        } else {
            return -1, false;
        }
    }
    return -1, false;
}

fn decode_anvil_chunk_checked(mca: const u8[:], cx: i32, cz: i32, out_chunk: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    var raw: u8[>..] = [];
    if !decompress_anvil_body(mca, cx, cz, raw, err_out) { return false; }
    if raw.len > 0 && raw[0] == NBT_TAG_COMPOUND {
        var payload: u8[>..] = [];
        let _, ok_nbt = parse_anvil_nbt(raw, payload, err_out);
        if !ok_nbt { return false; }
        return persistence::decode_chunk_lwr2_checked(payload, cx, cz, out_chunk, err_out);
    }
    // Legacy Anvil stream without NBT wrapper: decode LWR2 directly (one-way compatible)
    return persistence::decode_chunk_lwr2_checked(raw, cx, cz, out_chunk, err_out);
}

fn decode_anvil_chunk(mca: const u8[:], cx: i32, cz: i32, out_chunk: chunk::Chunk&) -> bool {
    var err: u8[>..] = [];
    return decode_anvil_chunk_checked(mca, cx, cz, out_chunk, err);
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
