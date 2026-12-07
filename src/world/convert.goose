// World format converter: Anvil (.mca) gzip/zlib/uncompressed/LZ4Block region parser/writer,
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
const ANVIL_COMP_GZIP:            u8  = 1; // RFC 1952 GZip
const ANVIL_COMP_ZLIB:            u8  = 2; // RFC 1950 Zlib
const ANVIL_COMP_RAW:             u8  = 3; // Uncompressed
const ANVIL_COMP_LZ4:             u8  = 4; // Minecraft 1.20.5+ net.jpountz.lz4 LZ4Block
const ANVIL_DATA_VERSION:         i32 = 5023; // Java Edition 26.3
const ANVIL_MIN_DATA_VERSION:     i32 = 1451; // Java Edition 1.13 (Flattening minimum)
const ANVIL_NBT_MAX_DEPTH:        i32 = 512;

const GZIP_ID1:          u8  = 0x1F;
const GZIP_ID2:          u8  = 0x8B;
const GZIP_CM_DEFLATE:   u8  = 8;
const GZIP_FLG_FHCRC:    u8  = 0x02;
const GZIP_FLG_FEXTRA:   u8  = 0x04;
const GZIP_FLG_FNAME:    u8  = 0x08;
const GZIP_FLG_FCOMMENT: u8  = 0x10;
const GZIP_FLG_RESERVED: u8  = 0xE0;
const GZIP_MIN_BYTES:    i64 = 18; // 10-byte fixed header + 8-byte trailer (CRC32 + ISIZE)

const LZ4_HEADER_BYTES:    i64 = 21; // 8B magic + 1B token + 4B comp + 4B dec + 4B checksum
const LZ4_METHOD_RAW:      u8  = 0x10;
const LZ4_METHOD_LZ4:      u8  = 0x20;
const LZ4_COMP_LEVEL_BASE: u32 = 10;
const LZ4_XXH32_SEED:      u32 = 0x9747B28C;
const LZ4_XXH32_MASK:      u32 = 0x0FFFFFFF; // jpountz StreamingXXHash32.asChecksum() 28-bit mask
const XXH32_PRIME1:        u32 = 0x9E3779B1;
const XXH32_PRIME2:        u32 = 0x85EBCA77;
const XXH32_PRIME3:        u32 = 0xC2B2AE3D;
const XXH32_PRIME4:        u32 = 0x27D4EB2F;
const XXH32_PRIME5:        u32 = 0x165667B1;

const NBT_TAG_END:        u8 = 0;
const NBT_TAG_BYTE:       u8 = 1;
const NBT_TAG_SHORT:      u8 = 2;
const NBT_TAG_INT:        u8 = 3;
const NBT_TAG_LONG:       u8 = 4;
const NBT_TAG_FLOAT:      u8 = 5;
const NBT_TAG_DOUBLE:     u8 = 6;
const NBT_TAG_BYTE_ARRAY: u8 = 7;
const NBT_TAG_STRING:     u8 = 8;
const NBT_TAG_LIST:       u8 = 9;
const NBT_TAG_COMPOUND:   u8 = 10;
const NBT_TAG_INT_ARRAY:  u8 = 11;
const NBT_TAG_LONG_ARRAY: u8 = 12;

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
// Returns false on sector overflow (> 255 sectors) without emitting partial output.
fn try_encode_anvil_region_with_version(c: chunk::Chunk&, timestamp: u32, data_version: i32, out: u8[>..]&) -> bool {
    var lwr_payload: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, lwr_payload);

    let min_sec_y: i32 = if c.dim == 0 { -4 } else { 0 };
    var nbt_payload: u8[>..] = [];
    nbt_payload.push(NBT_TAG_COMPOUND);
    binary::write_u16be(nbt_payload, 0); // root compound name ""
    write_nbt_int(nbt_payload, "DataVersion", data_version);
    write_nbt_int(nbt_payload, "xPos", c.cx);
    write_nbt_int(nbt_payload, "zPos", c.cz);
    write_nbt_int(nbt_payload, "yPos", min_sec_y);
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
    if sectors_i64 <= 0 || sectors_i64 > ANVIL_MAX_SECTORS { return false; }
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
    return true;
}

fn try_encode_anvil_region_single(c: chunk::Chunk&, timestamp: u32, out: u8[>..]&) -> bool {
    return try_encode_anvil_region_with_version(c, timestamp, ANVIL_DATA_VERSION, out);
}

fn encode_anvil_region_with_version(c: chunk::Chunk&, timestamp: u32, data_version: i32, out: u8[>..]&) {
    let _ = try_encode_anvil_region_with_version(c, timestamp, data_version, out);
}

// Encodes a single chunk into a valid Anvil .mca region stream (DataVersion 5023, compression type 2 = zlib).
fn encode_anvil_region_single(c: chunk::Chunk&, timestamp: u32, out: u8[>..]&) {
    let _ = try_encode_anvil_region_with_version(c, timestamp, ANVIL_DATA_VERSION, out);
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

fn xxh32_add(a: u32, b: u32) -> u32 {
    let a64: u64 = a;
    let b64: u64 = b;
    return ((a64 + b64) & 0xFFFFFFFF) as u32;
}

fn xxh32_sub(a: u32, b: u32) -> u32 {
    let base64: u64 = 0x100000000;
    let a64:    u64 = a;
    let b64:    u64 = b;
    return ((base64 + a64 - b64) & 0xFFFFFFFF) as u32;
}

fn xxh32_mul(a: u32, b: u32) -> u32 {
    let a64: u64 = a;
    let b64: u64 = b;
    return ((a64 * b64) & 0xFFFFFFFF) as u32;
}

fn xxh32_rotl(v: u32, n: u32) -> u32 {
    return (v << n) | (v >> (32 - n));
}

fn xxh32_round(acc: u32, lane: u32) -> u32 {
    return xxh32_mul(xxh32_rotl(xxh32_add(acc, xxh32_mul(lane, XXH32_PRIME2)), 13), XXH32_PRIME1);
}

// Pure-Goose XXHash32 (Cyan4973 spec) with overflow-free u64 modular wrapping.
fn xxhash32(data: const u8[:], seed: u32) -> u32 {
    var p: i64 = 0;
    var h: u32 = 0;
    if data.len >= 16 {
        var v1 = xxh32_add(xxh32_add(seed, XXH32_PRIME1), XXH32_PRIME2);
        var v2 = xxh32_add(seed, XXH32_PRIME2);
        var v3 = seed;
        var v4 = xxh32_sub(seed, XXH32_PRIME1);
        let limit = data.len - 16;
        while p <= limit {
            let l1, _ = binary::read_u32le(data, p);
            let l2, _ = binary::read_u32le(data, p + 4);
            let l3, _ = binary::read_u32le(data, p + 8);
            let l4, _ = binary::read_u32le(data, p + 12);
            v1 = xxh32_round(v1, l1);
            v2 = xxh32_round(v2, l2);
            v3 = xxh32_round(v3, l3);
            v4 = xxh32_round(v4, l4);
            p += 16;
        }
        let s1 = xxh32_add(xxh32_rotl(v1, 1), xxh32_rotl(v2, 7));
        let s2 = xxh32_add(xxh32_rotl(v3, 12), xxh32_rotl(v4, 18));
        h = xxh32_add(s1, s2);
    } else {
        h = xxh32_add(seed, XXH32_PRIME5);
    }
    let len32 = (data.len & 0xFFFFFFFF) as u32;
    h = xxh32_add(h, len32);
    while p + 4 <= data.len {
        let lane, _ = binary::read_u32le(data, p);
        h = xxh32_mul(xxh32_rotl(xxh32_add(h, xxh32_mul(lane, XXH32_PRIME3)), 17), XXH32_PRIME4);
        p += 4;
    }
    while p < data.len {
        let b32: u32 = data[p];
        h = xxh32_mul(xxh32_rotl(xxh32_add(h, xxh32_mul(b32, XXH32_PRIME5)), 11), XXH32_PRIME1);
        p++;
    }
    h = xxh32_mul(h ^ (h >> 15), XXH32_PRIME2);
    h = xxh32_mul(h ^ (h >> 13), XXH32_PRIME3);
    return h ^ (h >> 16);
}

fn anvil_fail(err_out: u8[>..]&, msg: const u8[:]) -> bool {
    err_out.append(msg);
    return false;
}

// Decompresses a single RFC 1952 GZip member with strict header, FHCRC, CRC-32, ISIZE, and output-cap checks.
fn decompress_gzip_limit(data: const u8[:], max_out: i64, out_raw: u8[>..]&, err_out: u8[>..]&) -> bool {
    if max_out <= 0 { return anvil_fail(err_out, "Anvil GZip decompressed output exceeds limit"); }
    if data.len < GZIP_MIN_BYTES { return anvil_fail(err_out, "truncated Anvil GZip payload"); }
    if data[0] != GZIP_ID1 || data[1] != GZIP_ID2 { return anvil_fail(err_out, "invalid Anvil GZip magic"); }
    if data[2] != GZIP_CM_DEFLATE {
        format(err_out, "unsupported Anvil GZip compression method ", data[2]);
        return false;
    }
    let flg = data[3];
    if (flg & GZIP_FLG_RESERVED) != 0 { return anvil_fail(err_out, "invalid Anvil GZip reserved flags"); }
    var pos: i64 = 10;
    let trailer_off = data.len - 8;
    if (flg & GZIP_FLG_FEXTRA) != 0 {
        if pos + 2 > trailer_off { return anvil_fail(err_out, "truncated Anvil GZip FEXTRA length"); }
        let xlen, ok_x = binary::read_u16le(data, pos);
        let xlen64: i64 = xlen;
        pos += 2;
        if !ok_x || xlen64 > trailer_off - pos { return anvil_fail(err_out, "truncated Anvil GZip FEXTRA payload"); }
        pos += xlen64;
    }
    if (flg & GZIP_FLG_FNAME) != 0 {
        while pos < trailer_off && data[pos] != 0 { pos++; }
        if pos >= trailer_off { return anvil_fail(err_out, "unterminated Anvil GZip FNAME"); }
        pos++;
    }
    if (flg & GZIP_FLG_FCOMMENT) != 0 {
        while pos < trailer_off && data[pos] != 0 { pos++; }
        if pos >= trailer_off { return anvil_fail(err_out, "unterminated Anvil GZip FCOMMENT"); }
        pos++;
    }
    if (flg & GZIP_FLG_FHCRC) != 0 {
        if pos + 2 > trailer_off { return anvil_fail(err_out, "truncated Anvil GZip FHCRC"); }
        let want_hcrc, ok_h = binary::read_u16le(data, pos);
        let want_hcrc32: u32 = want_hcrc;
        if !ok_h || (net::crc32(data[..pos]) & 0xFFFF) != want_hcrc32 {
            return anvil_fail(err_out, "Anvil GZip FHCRC mismatch");
        }
        pos += 2;
    }
    if pos >= trailer_off { return anvil_fail(err_out, "truncated Anvil GZip deflate payload"); }
    var tmp: u8[>..] = [];
    if !net::flate_decompress_limit(data[pos..trailer_off], max_out, tmp) || tmp.len > max_out {
        return anvil_fail(err_out, "failed to decompress Anvil GZip deflate payload");
    }
    let want_crc, ok_c = binary::read_u32le(data, trailer_off);
    let want_isize, ok_s = binary::read_u32le(data, trailer_off + 4);
    if !ok_c || !ok_s { return anvil_fail(err_out, "truncated Anvil GZip trailer"); }
    if net::crc32(tmp) != want_crc { return anvil_fail(err_out, "Anvil GZip CRC-32 mismatch"); }
    let got_isize = (tmp.len & 0xFFFFFFFF) as u32;
    if got_isize != want_isize { return anvil_fail(err_out, "Anvil GZip ISIZE mismatch"); }
    out_raw.append(tmp);
    return true;
}

fn lz4_read_ext_len(
    src:       const u8[:],
    sp:        i64&,
    len:       i64&,
    rem_out:   i64,
    trunc_msg: const u8[:],
    ovf_msg:   const u8[:],
    err_out:   u8[>..]&,
) -> bool {
    while true {
        if sp >= src.len { return anvil_fail(err_out, trunc_msg); }
        let extra: i64 = src[sp];
        sp++;
        if extra > rem_out - len { return anvil_fail(err_out, ovf_msg); }
        len += extra;
        if extra != 255 { break; }
    }
    return true;
}

fn lz4_decode_raw_block_into(src: const u8[:], expected_len: i64, out_buf: u8[>..]&, err_out: u8[>..]&) -> bool {
    let block_start = out_buf.len;
    var sp: i64 = 0;
    while sp < src.len {
        let token = src[sp];
        sp++;
        var lit_len: i64 = (token >> 4) & 0x0F;
        let produced = out_buf.len - block_start;
        let rem_out = expected_len - produced;
        if lit_len > rem_out { return anvil_fail(err_out, "Anvil LZ4Block literal length exceeds block size"); }
        if lit_len == 15 {
            if !lz4_read_ext_len(
                src,
                sp,
                lit_len,
                rem_out,
                "truncated Anvil LZ4Block literal length",
                "Anvil LZ4Block literal length overflow",
                err_out,
            ) {
                return false;
            }
        }
        if lit_len > src.len - sp { return anvil_fail(err_out, "truncated Anvil LZ4Block literals"); }
        if lit_len > 0 {
            out_buf.append(src[sp..sp + lit_len]);
            sp += lit_len;
        }
        let match_nib: i64 = token & 0x0F;
        if sp == src.len {
            if match_nib != 0 { return anvil_fail(err_out, "truncated Anvil LZ4Block match offset"); }
            break;
        }
        if sp + 2 > src.len { return anvil_fail(err_out, "truncated Anvil LZ4Block match offset"); }
        let off_u, ok_off = binary::read_u16le(src, sp);
        if !ok_off { return anvil_fail(err_out, "truncated Anvil LZ4Block match offset"); }
        sp += 2;
        let offset: i64 = off_u;
        let produced_after_lit = out_buf.len - block_start;
        if offset == 0 || offset > produced_after_lit { return anvil_fail(err_out, "invalid Anvil LZ4Block match offset"); }
        var match_len: i64 = match_nib + 4;
        let rem_after_lit = expected_len - produced_after_lit;
        if match_len > rem_after_lit { return anvil_fail(err_out, "Anvil LZ4Block match length exceeds block size"); }
        if match_nib == 15 {
            if !lz4_read_ext_len(
                src,
                sp,
                match_len,
                rem_after_lit,
                "truncated Anvil LZ4Block match length",
                "Anvil LZ4Block match length overflow",
                err_out,
            ) {
                return false;
            }
        }
        // Byte-by-byte copy handles overlapping matches (e.g. offset == 1 RLE) safely.
        var copy_pos = out_buf.len - offset;
        for _ in match_len {
            let b = out_buf[copy_pos];
            out_buf.push(b);
            copy_pos++;
        }
    }
    if out_buf.len - block_start != expected_len { return anvil_fail(err_out, "Anvil LZ4Block decompressed length mismatch"); }
    return true;
}

// Decompresses a Minecraft 1.20.5+ Anvil LZ4Block stream (net.jpountz.lz4.LZ4BlockInputStream format).
// Enforces 21-byte header invariants, RAW (0x10) & LZ4 (0x20), 28-bit masked XXHash32 (seed 0x9747B28C),
// RAW EOF marker, no trailing bytes, and cumulative output cap against zip-bombs without 3x buffer copies.
fn decompress_lz4_block_limit(data: const u8[:], max_out: i64, out_raw: u8[>..]&, err_out: u8[>..]&) -> bool {
    if max_out <= 0 { return anvil_fail(err_out, "Anvil LZ4Block decompressed output exceeds limit"); }
    if data.len < LZ4_HEADER_BYTES { return anvil_fail(err_out, "truncated Anvil LZ4Block header"); }
    let orig_len = out_raw.len;
    var pos:     i64  = 0;
    var saw_eof: bool = false;

    while pos < data.len {
        if data.len - pos < LZ4_HEADER_BYTES {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "truncated Anvil LZ4Block header");
        }
        if data[pos..pos + 8] != "LZ4Block" {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "invalid Anvil LZ4Block magic");
        }
        let token = data[pos + 8];
        let method = token & 0xF0;
        if method != LZ4_METHOD_RAW && method != LZ4_METHOD_LZ4 {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            format(err_out, "unsupported Anvil LZ4Block compression method ", method);
            return false;
        }
        let comp_u, ok_cl = binary::read_u32le(data, pos + 9);
        let dec_u, ok_dl = binary::read_u32le(data, pos + 13);
        let want_chk, ok_ck = binary::read_u32le(data, pos + 17);
        if !ok_cl || !ok_dl || !ok_ck {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "truncated Anvil LZ4Block header");
        }
        if comp_u > 0x7FFFFFFF || dec_u > 0x7FFFFFFF {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "invalid Anvil LZ4Block length");
        }
        let comp_len:      i64 = comp_u;
        let dec_len:       i64 = dec_u;
        let lvl_bits:      u32 = token & 0x0F;
        let one32:         u32 = 1;
        let max_block_u32: u32 = one32 << (LZ4_COMP_LEVEL_BASE + lvl_bits);
        let max_block_len: i64 = max_block_u32;
        if dec_len > max_block_len {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "Anvil LZ4Block decompressed length exceeds block level cap");
        }
        if (dec_len == 0 && comp_len != 0) || (dec_len != 0 && comp_len == 0) {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "invalid Anvil LZ4Block zero length pair");
        }
        pos += LZ4_HEADER_BYTES;
        if dec_len == 0 && comp_len == 0 {
            if method != LZ4_METHOD_RAW {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return anvil_fail(err_out, "invalid Anvil LZ4Block EOF compression method");
            }
            if want_chk != 0 {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return anvil_fail(err_out, "invalid Anvil LZ4Block EOF checksum");
            }
            saw_eof = true;
            break;
        }
        if comp_len > data.len - pos {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "truncated Anvil LZ4Block payload");
        }
        if dec_len > max_out - (out_raw.len - orig_len) {
            while out_raw.len > orig_len { let _ = out_raw.pop(); }
            return anvil_fail(err_out, "Anvil LZ4Block decompressed output exceeds limit");
        }
        let block_src = data[pos..pos + comp_len];
        pos += comp_len;
        if method == LZ4_METHOD_RAW {
            if comp_len != dec_len {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return anvil_fail(err_out, "invalid Anvil LZ4Block RAW length mismatch");
            }
            if (xxhash32(block_src, LZ4_XXH32_SEED) & LZ4_XXH32_MASK) != want_chk {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return anvil_fail(err_out, "Anvil LZ4Block checksum mismatch");
            }
            out_raw.append(block_src);
        } else {
            let block_start = out_raw.len;
            if !lz4_decode_raw_block_into(block_src, dec_len, out_raw, err_out) {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return false;
            }
            if (xxhash32(out_raw[block_start..out_raw.len], LZ4_XXH32_SEED) & LZ4_XXH32_MASK) != want_chk {
                while out_raw.len > orig_len { let _ = out_raw.pop(); }
                return anvil_fail(err_out, "Anvil LZ4Block checksum mismatch");
            }
        }
    }
    if !saw_eof {
        while out_raw.len > orig_len { let _ = out_raw.pop(); }
        return anvil_fail(err_out, "truncated Anvil LZ4Block stream (missing EOF block)");
    }
    if pos != data.len {
        while out_raw.len > orig_len { let _ = out_raw.pop(); }
        return anvil_fail(err_out, "trailing bytes after Anvil LZ4Block EOF");
    }
    return true;
}

fn decompress_anvil_body(mca: const u8[:], cx: i32, cz: i32, out_raw: u8[>..]&, err_out: u8[>..]&) -> bool {
    let loc, ok = read_anvil_location(mca, cx, cz);
    if !ok || loc.sector_offset < 2 || loc.sector_count == 0 {
        err_out.append("chunk not present in Anvil region");
        return false;
    }
    let base:         i64 = loc.sector_offset * ANVIL_SECTOR_BYTES;
    let sector_bytes: i64 = loc.sector_count * ANVIL_SECTOR_BYTES;
    let plen, ok2 = binary::read_i32be(mca, base);
    let plen64: i64 = plen;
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
    if comp == ANVIL_COMP_GZIP {
        return decompress_gzip_limit(body, ANVIL_MAX_DECOMPRESS_BYTES, out_raw, err_out);
    }
    if comp == ANVIL_COMP_LZ4 {
        return decompress_lz4_block_limit(body, ANVIL_MAX_DECOMPRESS_BYTES, out_raw, err_out);
    }
    if (comp & 0x80) != 0 {
        format(err_out, "unsupported external Anvil chunk compression flag ", comp, " (.mcc sidecar not supported)");
        return false;
    }
    format(err_out, "unsupported Anvil compression type ", comp);
    return false;
}

fn skip_anvil_bytes(data: const u8[:], pos: i64&, count: i64, err_msg: const u8[:], err_out: u8[>..]&) -> bool {
    if pos < 0 || pos > data.len || count < 0 || count > data.len - pos {
        err_out.append(err_msg);
        return false;
    }
    pos += count;
    return true;
}

fn skip_anvil_scaled(
    data:      const u8[:],
    pos:       i64&,
    count:     i32,
    elem_size: i64,
    err_msg:   const u8[:],
    err_out:   u8[>..]&,
) -> bool {
    if pos < 0 || pos > data.len || count < 0 || elem_size <= 0 {
        err_out.append(err_msg);
        return false;
    }
    let count64: i64 = count;
    if count64 > (data.len - pos) / elem_size {
        err_out.append(err_msg);
        return false;
    }
    pos += count64 * elem_size;
    return true;
}

recursive fn skip_anvil_nbt_payload(
    data:    const u8[:],
    pos:     i64&,
    tag:     u8,
    depth:   i32,
    err_out: u8[>..]&,
) -> bool {
    if depth > ANVIL_NBT_MAX_DEPTH {
        format(err_out, "Anvil NBT nesting depth limit exceeded (> ", ANVIL_NBT_MAX_DEPTH, ")");
        return false;
    }
    if tag == NBT_TAG_BYTE {
        return skip_anvil_bytes(data, pos, 1, "truncated Anvil NBT TAG_Byte", err_out);
    }
    if tag == NBT_TAG_SHORT {
        return skip_anvil_bytes(data, pos, 2, "truncated Anvil NBT TAG_Short", err_out);
    }
    if tag == NBT_TAG_INT {
        return skip_anvil_bytes(data, pos, 4, "truncated Anvil NBT TAG_Int", err_out);
    }
    if tag == NBT_TAG_LONG {
        return skip_anvil_bytes(data, pos, 8, "truncated Anvil NBT TAG_Long", err_out);
    }
    if tag == NBT_TAG_FLOAT {
        return skip_anvil_bytes(data, pos, 4, "truncated Anvil NBT TAG_Float", err_out);
    }
    if tag == NBT_TAG_DOUBLE {
        return skip_anvil_bytes(data, pos, 8, "truncated Anvil NBT TAG_Double", err_out);
    }
    if tag == NBT_TAG_BYTE_ARRAY {
        let blen, ok = binary::read_i32be(data, pos);
        if !ok {
            err_out.append("truncated Anvil NBT TAG_Byte_Array");
            return false;
        }
        pos += 4;
        return skip_anvil_scaled(data, pos, blen, 1, "truncated Anvil NBT TAG_Byte_Array", err_out);
    }
    if tag == NBT_TAG_STRING {
        let slen, ok = binary::read_u16be(data, pos);
        if !ok {
            err_out.append("truncated Anvil NBT TAG_String");
            return false;
        }
        pos += 2;
        let slen64: i64 = slen;
        return skip_anvil_bytes(data, pos, slen64, "truncated Anvil NBT TAG_String", err_out);
    }
    if tag == NBT_TAG_LIST {
        if pos < 0 || pos >= data.len {
            err_out.append("truncated Anvil NBT TAG_List elem_tag");
            return false;
        }
        let etag = data[pos];
        pos++;
        let llen, ok = binary::read_i32be(data, pos);
        if !ok || llen < 0 {
            err_out.append("invalid or truncated Anvil NBT TAG_List length");
            return false;
        }
        pos += 4;
        if etag > NBT_TAG_LONG_ARRAY {
            format(err_out, "unsupported Anvil NBT TAG_List element type ", etag);
            return false;
        }
        if etag == NBT_TAG_END {
            if llen > 0 {
                err_out.append("illegal Anvil NBT TAG_List with TAG_End elements and positive length");
                return false;
            }
            return true;
        }
        if etag == NBT_TAG_BYTE {
            return skip_anvil_scaled(data, pos, llen, 1, "truncated Anvil NBT TAG_List", err_out);
        }
        if etag == NBT_TAG_SHORT {
            return skip_anvil_scaled(data, pos, llen, 2, "truncated Anvil NBT TAG_List", err_out);
        }
        if etag == NBT_TAG_INT || etag == NBT_TAG_FLOAT {
            return skip_anvil_scaled(data, pos, llen, 4, "truncated Anvil NBT TAG_List", err_out);
        }
        if etag == NBT_TAG_LONG || etag == NBT_TAG_DOUBLE {
            return skip_anvil_scaled(data, pos, llen, 8, "truncated Anvil NBT TAG_List", err_out);
        }
        let llen64: i64 = llen;
        if llen64 > data.len - pos {
            err_out.append("truncated Anvil NBT TAG_List");
            return false;
        }
        let child_depth = if etag == NBT_TAG_COMPOUND || etag == NBT_TAG_LIST { depth + 1 } else { depth };
        for _ in llen {
            if !skip_anvil_nbt_payload(data, pos, etag, child_depth, err_out) {
                return false;
            }
        }
        return true;
    }
    if tag == NBT_TAG_COMPOUND {
        while true {
            if pos < 0 || pos >= data.len {
                err_out.append("unterminated Anvil NBT TAG_Compound");
                return false;
            }
            let ctag = data[pos];
            pos++;
            if ctag == NBT_TAG_END { break; }
            if ctag > NBT_TAG_LONG_ARRAY {
                format(err_out, "unsupported Anvil NBT tag type ", ctag);
                return false;
            }
            let nlen, ok_n = binary::read_u16be(data, pos);
            if !ok_n {
                err_out.append("truncated Anvil NBT tag name");
                return false;
            }
            pos += 2;
            let nlen64: i64 = nlen;
            if !skip_anvil_bytes(data, pos, nlen64, "truncated Anvil NBT tag name bytes", err_out) {
                return false;
            }
            let child_depth = if ctag == NBT_TAG_COMPOUND || ctag == NBT_TAG_LIST { depth + 1 } else { depth };
            if !skip_anvil_nbt_payload(data, pos, ctag, child_depth, err_out) {
                return false;
            }
        }
        return true;
    }
    if tag == NBT_TAG_INT_ARRAY {
        let ilen, ok = binary::read_i32be(data, pos);
        if !ok {
            err_out.append("truncated Anvil NBT TAG_Int_Array");
            return false;
        }
        pos += 4;
        return skip_anvil_scaled(data, pos, ilen, 4, "truncated Anvil NBT TAG_Int_Array", err_out);
    }
    if tag == NBT_TAG_LONG_ARRAY {
        let llen, ok = binary::read_i32be(data, pos);
        if !ok {
            err_out.append("truncated Anvil NBT TAG_Long_Array");
            return false;
        }
        pos += 4;
        return skip_anvil_scaled(data, pos, llen, 8, "truncated Anvil NBT TAG_Long_Array", err_out);
    }
    format(err_out, "unsupported Anvil NBT tag type ", tag);
    return false;
}

// Scans a Java Disk BE Anvil root NBT compound, skipping tags 1..12 up to depth 512.
// Returns (data_version, has_data_version, has_lwr2_payload, ok_syntax).
fn scan_anvil_nbt_root(
    raw:          const u8[:],
    want_payload: bool,
    payload_out:  u8[>..]&,
    err_out:      u8[>..]&,
) -> i32, bool, bool, bool {
    if raw.len < 4 || raw[0] != NBT_TAG_COMPOUND {
        err_out.append("invalid Anvil NBT root compound");
        return -1, false, false, false;
    }
    let root_nlen, ok_rn = binary::read_u16be(raw, 1);
    if !ok_rn {
        err_out.append("truncated Anvil NBT root header");
        return -1, false, false, false;
    }
    var pos: i64 = 3;
    let root_nlen64: i64 = root_nlen;
    if !skip_anvil_bytes(raw, pos, root_nlen64, "truncated Anvil NBT root name", err_out) {
        return -1, false, false, false;
    }
    var dv:          i32  = -1;
    var has_dv:      bool = false;
    var has_payload: bool = false;
    var found_end:   bool = false;

    while pos < raw.len {
        let tag = raw[pos];
        pos++;
        if tag == NBT_TAG_END {
            found_end = true;
            break;
        }
        if tag > NBT_TAG_LONG_ARRAY {
            if want_payload { payload_out.clear(); }
            format(err_out, "unsupported Anvil NBT tag type ", tag);
            return -1, false, false, false;
        }
        let nlen, ok_n = binary::read_u16be(raw, pos);
        if !ok_n {
            if want_payload { payload_out.clear(); }
            err_out.append("truncated Anvil NBT tag name");
            return -1, false, false, false;
        }
        pos += 2;
        let nlen64: i64 = nlen;
        if nlen64 > raw.len - pos {
            if want_payload { payload_out.clear(); }
            err_out.append("truncated Anvil NBT tag name bytes");
            return -1, false, false, false;
        }
        let name = raw[pos..pos + nlen64];
        pos += nlen64;
        if tag == NBT_TAG_INT && name == "DataVersion" {
            let v, ok_v = binary::read_i32be(raw, pos);
            if !ok_v {
                if want_payload { payload_out.clear(); }
                err_out.append("truncated Anvil NBT TAG_Int");
                return -1, false, false, false;
            }
            pos += 4;
            dv = v;
            has_dv = true;
        } else if want_payload && tag == NBT_TAG_BYTE_ARRAY && name == "LWR2Payload" {
            let blen, ok_b = binary::read_i32be(raw, pos);
            if !ok_b || blen < 0 {
                payload_out.clear();
                err_out.append("truncated Anvil NBT TAG_Byte_Array");
                return -1, false, false, false;
            }
            pos += 4;
            let blen64: i64 = blen;
            if blen64 > raw.len - pos {
                payload_out.clear();
                err_out.append("truncated Anvil NBT TAG_Byte_Array");
                return -1, false, false, false;
            }
            payload_out.clear();
            payload_out.append(raw[pos..pos + blen64]);
            has_payload = true;
            pos += blen64;
        } else {
            let child_depth: i32 = if tag == NBT_TAG_COMPOUND || tag == NBT_TAG_LIST { 2 } else { 1 };
            if !skip_anvil_nbt_payload(raw, pos, tag, child_depth, err_out) {
                if want_payload { payload_out.clear(); }
                return -1, false, false, false;
            }
        }
    }

    if !found_end {
        if want_payload { payload_out.clear(); }
        err_out.append("unterminated Anvil NBT root compound");
        return -1, false, false, false;
    }
    if pos != raw.len {
        if want_payload { payload_out.clear(); }
        err_out.append("trailing bytes after Anvil NBT root compound");
        return -1, false, false, false;
    }
    return dv, has_dv, has_payload, true;
}

// Extracts root xPos/zPos integer tags if present (used to cross-check chunk slot coordinates).
fn scan_anvil_nbt_coords(raw: const u8[:], cx: i32, cz: i32, err_out: u8[>..]&) -> bool {
    if raw.len < 3 || raw[0] != NBT_TAG_COMPOUND { return true; }
    let rlen, ok_r = binary::read_u16be(raw, 1);
    if !ok_r { return true; }
    var pos:       i64     = 3 + (rlen as i64);
    var dummy_err: u8[>..] = [];
    while pos < raw.len {
        let tag = raw[pos];
        pos++;
        if tag == NBT_TAG_END { break; }
        if tag > NBT_TAG_LONG_ARRAY { return true; }
        let nlen, ok_n = binary::read_u16be(raw, pos);
        if !ok_n { return true; }
        pos += 2;
        let nlen64: i64 = nlen;
        if nlen64 > raw.len - pos { return true; }
        let name = raw[pos..pos + nlen64];
        pos += nlen64;
        if tag == NBT_TAG_INT && name == "xPos" {
            let v, ok_v = binary::read_i32be(raw, pos);
            if !ok_v { return true; }
            pos += 4;
            if v != cx {
                format(err_out, "Anvil NBT xPos ", v, " mismatches slot cx ", cx);
                return false;
            }
        } else if tag == NBT_TAG_INT && name == "zPos" {
            let v, ok_v = binary::read_i32be(raw, pos);
            if !ok_v { return true; }
            pos += 4;
            if v != cz {
                format(err_out, "Anvil NBT zPos ", v, " mismatches slot cz ", cz);
                return false;
            }
        } else {
            let child_depth: i32 = if tag == NBT_TAG_COMPOUND || tag == NBT_TAG_LIST { 2 } else { 1 };
            if !skip_anvil_nbt_payload(raw, pos, tag, child_depth, dummy_err) { return true; }
        }
    }
    return true;
}

// Parses root NBT compound written by encode_anvil_region_with_version (or Vanilla .mca compounds),
// extracting DataVersion while depth-boundedly skipping tags 1..12, and returning LWR2Payload when present.
fn parse_anvil_nbt(raw: const u8[:], payload_out: u8[>..]&, err_out: u8[>..]&) -> i32, bool {
    payload_out.clear();
    let dv, has_dv, has_payload, ok_syntax = scan_anvil_nbt_root(raw, true, payload_out, err_out);
    if !ok_syntax { return -1, false; }
    if !has_dv {
        payload_out.clear();
        err_out.append("missing DataVersion in Anvil NBT chunk");
        return -1, false;
    }
    if dv < ANVIL_MIN_DATA_VERSION {
        payload_out.clear();
        format(err_out, "unsupported Anvil DataVersion ", dv, " < minimum ", ANVIL_MIN_DATA_VERSION, " (Minecraft 1.13)");
        return dv, false;
    }
    if dv > ANVIL_DATA_VERSION {
        payload_out.clear();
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
    var raw:    u8[>..] = [];
    var err:    u8[>..] = [];
    var unused: u8[>..] = [];
    if !decompress_anvil_body(mca, cx, cz, raw, err) { return -1, false; }
    let dv, has_dv, _, ok_syntax = scan_anvil_nbt_root(raw, false, unused, err);
    if !ok_syntax || !has_dv { return -1, false; }
    return dv, true;
}

fn decode_anvil_chunk_checked_compat(
    mca:              const u8[:],
    cx:               i32,
    cz:               i32,
    allow_legacy_raw: bool,
    out_chunk:        chunk::Chunk&,
    err_out:          u8[>..]&,
) -> bool {
    var raw: u8[>..] = [];
    if !decompress_anvil_body(mca, cx, cz, raw, err_out) { return false; }
    if raw.len > 0 && raw[0] == NBT_TAG_COMPOUND {
        var payload: u8[>..] = [];
        let _, ok_nbt = parse_anvil_nbt(raw, payload, err_out);
        if !ok_nbt { return false; }
        if !scan_anvil_nbt_coords(raw, cx, cz, err_out) { return false; }
        return persistence::decode_chunk_lwr2_checked(payload, cx, cz, out_chunk, err_out);
    }
    if !allow_legacy_raw {
        err_out.append("Anvil chunk payload missing root NBT TAG_Compound");
        return false;
    }
    // Explicit legacy compatibility path: raw unversioned LWR2 stream without NBT wrapper.
    return persistence::decode_chunk_lwr2_checked(raw, cx, cz, out_chunk, err_out);
}

fn decode_anvil_chunk_checked(mca: const u8[:], cx: i32, cz: i32, out_chunk: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    return decode_anvil_chunk_checked_compat(mca, cx, cz, false, out_chunk, err_out);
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
    if data.len < 5 || data[0] != 9 || data[1] != 1 { return false; }
    let sy_idx = data[2] as! i8;
    let sec = (sy_idx as i32) + 4;
    if sec < 0 || sec >= chunk::SECTIONS { return false; }
    let base_y = chunk::MIN_Y + sec * 16;
    if c.dim != 0 && (base_y < 0 || base_y + 16 > 256) { return false; }
    let pal_len, ok1 = binary::read_u16le(data, 3);
    if !ok1 || pal_len == 0 { return false; }
    let idx_off: i64 = 5 + (pal_len as i64) * 2;
    if data.len != idx_off + 4096 * 2 { return false; }

    var pal: u16[>..] = [];
    for pi in pal_len {
        let st, _ = binary::read_u16le(data, 5 + (pi as i64) * 2);
        pal.push(st);
    }
    // Pre-validate all 4096 palette indices before mutating the destination chunk.
    for k in 4096 {
        let pi, _ = binary::read_u16le(data, idx_off + k * 2);
        if pi >= pal.len { return false; }
    }
    var k: i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for ly in 16 {
                let pi, _ = binary::read_u16le(data, idx_off + k * 2);
                chunk::set_block_idx(c, chunk::block_index(lx as i32, base_y + (ly as i32), lz as i32), pal[pi]);
                k++;
            }
        }
    }
    chunk::recompute_heightmap(c);
    return true;
}
