// Atomic level.json metadata persistence and 32x32 LWR2 zlib region storage
// with 3D biomes, IEEE CRC-32 integrity checks, and corrupt-file quarantine.
namespace persistence;

import std;
import os;
import binary;
import core.net;
import world.chunk;

const REGION_MAGIC:      const u8[:] = "LWR2";
const REGION_SLOTS:      i64         = 1024; // 32 * 32 chunks per region
const REGION_HEADER_LEN: i64         = 8 + 1024 * 8; // magic(4) + ver(4) + 1024*(off:u32, len:u32)

struct LevelMeta {
    seed:    i64      = 0,
    daytime: i64      = 1000,
    age:     i64      = 0,
    weather: u8[..16] = "clear",
}

fn floor_div32(v: i32) -> i32 {
    return if v >= 0 { v / 32 } else { (v - 31) / 32 };
}

fn floor_mod32(v: i32) -> i32 {
    let m = v % 32;
    return if m < 0 { m + 32 } else { m };
}

fn region_slot(cx: i32, cz: i32) -> i64 {
    return floor_mod32(cz) * 32 + floor_mod32(cx);
}

fn save_level_meta(path: const u8[:], meta: LevelMeta) -> bool {
    var out: u8[>..] = [];
    format(out, "{\n  \"seed\": ", meta.seed, ",\n  \"daytime\": ", meta.daytime, ",\n  \"age\": ", meta.age, ",\n  \"weather\": \"", meta.weather, "\"\n}\n");
    return write_file_atomic(path, out);
}

fn extract_json_i64(text: const u8[:], key: const u8[:], fallback: i64) -> i64 {
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":");
    if text.len < needle.len { return fallback; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= text.len {
        if text[i..i + needle.len] == needle {
            pos = i + needle.len;
            break;
        }
        i++;
    }
    if pos < 0 { return fallback; }
    while pos < text.len && (text[pos] == ' ' || text[pos] == '\t') { pos++; }
    var neg = false;
    if pos < text.len && text[pos] == '-' { neg = true; pos++; }
    var acc: i64 = 0;
    var digits = 0;
    while pos < text.len && text[pos] >= '0' && text[pos] <= '9' {
        acc = acc * 10 + (text[pos] - '0');
        digits++;
        pos++;
    }
    if digits == 0 { return fallback; }
    return if neg { -acc } else { acc };
}

fn extract_json_str(text: const u8[:], key: const u8[:], dst: u8[..16]&) -> bool {
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":");
    if text.len < needle.len { return false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= text.len {
        if text[i..i + needle.len] == needle {
            pos = i + needle.len;
            break;
        }
        i++;
    }
    if pos < 0 { return false; }
    while pos < text.len && (text[pos] == ' ' || text[pos] == '\t') { pos++; }
    if pos >= text.len || text[pos] != '"' { return false; }
    pos++;
    let start = pos;
    while pos < text.len && text[pos] != '"' { pos++; }
    if pos >= text.len { return false; }
    dst.clear();
    let val = text[start..pos];
    let n = if val.len < 16 { val.len } else { 16 };
    for k in n { dst.push(val[k]); }
    return true;
}

fn load_level_meta(path: const u8[:]) -> LevelMeta, bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return LevelMeta {}, false; }
    var m = LevelMeta {};
    m.seed = extract_json_i64(raw, "seed", 0);
    m.daytime = extract_json_i64(raw, "daytime", 1000);
    m.age = extract_json_i64(raw, "age", 0);
    let _ = extract_json_str(raw, "weather", m.weather);
    return m, true;
}

// LWR2 chunk blob format (v3 with 3D biomes + zlib compression):
// Raw inner payload:
//   "LWC3" (4) | cx: i32le | cz: i32le | run_count: u32le | biomes[1536] | (state: u16le, count: u16le) * run_count
// Outer wire blob:
//   "LWR2" (4) | flags: u8 (1=zlib) | crc32_of_inner: u32le | compressed_or_raw_inner
fn encode_chunk_lwr2(c: chunk::Chunk&, out: u8[>..]&) {
    var inner: u8[>..] = [];
    inner.append("LWC3");
    binary::write_i32le(inner, c.cx);
    binary::write_i32le(inner, c.cz);
    let run_count_off = inner.len;
    binary::write_u32le(inner, 0);
    for i in chunk::BIOME_COUNT {
        inner.push(c.biomes[i]);
    }
    var run_count: u32 = 0;
    var idx:       i64 = 0;
    while idx < chunk::CHUNK_VOLUME {
        let state = c.blocks[idx];
        var cnt: i32 = 1;
        while idx + cnt < chunk::CHUNK_VOLUME && cnt < 65535 && c.blocks[idx + cnt] == state {
            cnt++;
        }
        binary::write_u16le(inner, state);
        binary::write_u16le(inner, cnt as u16);
        run_count++;
        idx += cnt;
    }
    // Patch run_count little-endian
    inner[run_count_off] = (run_count & 0xFF) as u8;
    inner[run_count_off + 1] = ((run_count >> 8) & 0xFF) as u8;
    inner[run_count_off + 2] = ((run_count >> 16) & 0xFF) as u8;
    inner[run_count_off + 3] = ((run_count >> 24) & 0xFF) as u8;

    let crc = net::crc32(inner);
    var comp: u8[>..] = [];
    let zok = net::zlib_compress(inner, comp);

    out.append("LWR2");
    if zok && comp.len > 0 && comp.len < inner.len {
        out.push(1); // zlib compressed
        binary::write_u32le(out, crc);
        out.append(comp);
    } else {
        out.push(0); // raw uncompressed
        binary::write_u32le(out, crc);
        out.append(inner);
    }
}

fn decode_chunk_lwr2(data: const u8[:], c: chunk::Chunk&) -> bool {
    if data.len < 9 { return false; }
    if data[0..4] != "LWR2" { return false; }
    let flags = data[4];
    let expected_crc, ok_crc = binary::read_u32le(data, 5);
    if !ok_crc { return false; }

    var inner: u8[>..] = [];
    if flags == 1 {
        if !net::zlib_decompress(data[9..], inner) { return false; }
    } else if flags == 0 {
        inner.append(data[9..]);
    } else {
        return false;
    }

    if net::crc32(inner) != expected_crc { return false; }
    if inner.len < 16 + chunk::BIOME_COUNT { return false; }
    if inner[0..4] != "LWC3" { return false; }

    let cx, ok1 = binary::read_i32le(inner, 4);
    let cz, ok2 = binary::read_i32le(inner, 8);
    let run_count, ok3 = binary::read_u32le(inner, 12);
    if !ok1 || !ok2 || !ok3 { return false; }

    let biome_off: i64 = 16;
    let runs_off = biome_off + chunk::BIOME_COUNT;
    if inner.len != runs_off + (run_count as i64) * 4 { return false; }

    c.cx = cx;
    c.cz = cz;
    for i in chunk::BIOME_COUNT {
        c.biomes[i] = inner[biome_off + i];
    }

    var out_idx: i64 = 0;
    for r in run_count {
        let off = runs_off + (r as i64) * 4;
        let state, _ = binary::read_u16le(inner, off);
        let cnt, _ = binary::read_u16le(inner, off + 2);
        for _ in cnt {
            if out_idx < chunk::CHUNK_VOLUME {
                c.blocks[out_idx] = state;
                out_idx++;
            }
        }
    }
    if out_idx != chunk::CHUNK_VOLUME { return false; }
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
    return true;
}

fn region_file_path(dir: const u8[:], rx: i32, rz: i32, out: u8[>..]&) {
    format(out, dir, "/r.", rx, ".", rz, ".lwr");
}

fn quarantine_region(dir: const u8[:], rx: i32, rz: i32, raw: const u8[:]) {
    var qdir: u8[>..] = [];
    format(qdir, dir, "/quarantine");
    make_dir(qdir);
    var qpath: u8[>..] = [];
    format(qpath, qdir, "/r.", rx, ".", rz, ".lwr.corrupt");
    let _ = write_file_atomic(qpath, raw);
    var orig: u8[>..] = [];
    region_file_path(dir, rx, rz, orig);
    let _ = delete_file(orig);
}

// Saves a chunk into its 32x32 LWR2 region file (`<dir>/r.<rx>.<rz>.lwr`).
// Existing untouched chunks in the same region are preserved verbatim without re-compressing.
fn save_region_chunk(dir: const u8[:], c: chunk::Chunk&) -> bool {
    make_dir(dir);
    let rx = floor_div32(c.cx);
    let rz = floor_div32(c.cz);
    let target_slot = region_slot(c.cx, c.cz);

    var path: u8[>..] = [];
    region_file_path(dir, rx, rz, path);

    var existing: u8[>..] = [];
    let has_existing = read_file(path, existing);
    var valid_existing = false;
    if has_existing {
        if existing.len >= REGION_HEADER_LEN && existing[0..4] == REGION_MAGIC {
            valid_existing = true;
        } else {
            quarantine_region(dir, rx, rz, existing);
        }
    }

    var new_blob: u8[>..] = [];
    encode_chunk_lwr2(c, new_blob);

    var out: u8[>..] = [];
    // Reserve header
    for _ in REGION_HEADER_LEN { out.push(0); }
    out[0] = 'L';
    out[1] = 'W';
    out[2] = 'R';
    out[3] = '2';
    out[4] = 2; // version 2

    for s in REGION_SLOTS {
        var blob_off: u32 = 0;
        var blob_len: u32 = 0;
        if s == target_slot {
            blob_off = out.len as u32;
            blob_len = new_blob.len as u32;
            out.append(new_blob);
        } else if valid_existing {
            let hdr_pos = 8 + s * 8;
            let old_off, ok1 = binary::read_u32le(existing, hdr_pos);
            let old_len, ok2 = binary::read_u32le(existing, hdr_pos + 4);
            if ok1 && ok2 && old_len > 0 && old_off >= REGION_HEADER_LEN && (old_off as i64) + old_len <= existing.len {
                blob_off = out.len as u32;
                blob_len = old_len;
                out.append(existing[old_off..(old_off as i64) + old_len]);
            }
        }
        let hpos = 8 + s * 8;
        out[hpos] = (blob_off & 0xFF) as u8;
        out[hpos + 1] = ((blob_off >> 8) & 0xFF) as u8;
        out[hpos + 2] = ((blob_off >> 16) & 0xFF) as u8;
        out[hpos + 3] = ((blob_off >> 24) & 0xFF) as u8;
        out[hpos + 4] = (blob_len & 0xFF) as u8;
        out[hpos + 5] = ((blob_len >> 8) & 0xFF) as u8;
        out[hpos + 6] = ((blob_len >> 16) & 0xFF) as u8;
        out[hpos + 7] = ((blob_len >> 24) & 0xFF) as u8;
    }

    let ok = write_file_atomic(path, out);
    if ok { c.dirty = false; }
    return ok;
}

fn load_region_chunk(dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    let rx = floor_div32(cx);
    let rz = floor_div32(cz);
    let slot = region_slot(cx, cz);

    var path: u8[>..] = [];
    region_file_path(dir, rx, rz, path);

    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    if raw.len < REGION_HEADER_LEN || raw[0..4] != REGION_MAGIC {
        quarantine_region(dir, rx, rz, raw);
        return false;
    }
    let hpos = 8 + slot * 8;
    let off, ok1 = binary::read_u32le(raw, hpos);
    let blen, ok2 = binary::read_u32le(raw, hpos + 4);
    if !ok1 || !ok2 || blen == 0 { return false; }
    if off < REGION_HEADER_LEN || (off as i64) + blen > raw.len {
        quarantine_region(dir, rx, rz, raw);
        return false;
    }
    if !decode_chunk_lwr2(raw[off..(off as i64) + blen], c) {
        quarantine_region(dir, rx, rz, raw);
        return false;
    }
    return true;
}

fn save_chunk_file(dir: const u8[:], c: chunk::Chunk&) -> bool {
    return save_region_chunk(dir, c);
}

fn load_chunk_file(dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    return load_region_chunk(dir, cx, cz, c);
}
