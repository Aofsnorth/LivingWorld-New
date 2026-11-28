// Atomic level.json metadata persistence and 32x32 LWR2 zlib region storage
// (100% binary & JSON compatible with LivingWorld internal/world/region_loader.go,
// chunk_encoding.go v5, and weather.go level.json).
namespace persistence;

import std;
import os;
import binary;
import core.net;
import world.chunk;

const REGION_MAGIC:           const u8[:] = "LWR2";
const CHUNK_FORMAT_VER_V5:    u8          = 5;
const REGION_SLOTS:           i64         = 1024; // 32 * 32 chunks per region
const JAVA_26_3_DATA_VERSION: i64         = 5023;
const JAVA_26_3_MC_VERSION:   const u8[:] = "26.3";

struct LevelMeta {
    seed:                 i64       = 0,
    daytime:              i64       = 6000,
    raining:              bool      = false,
    thundering:           bool      = false,
    data_version:         i64       = 5023,
    minecraft_version:    u8[..16]  = "26.3",
    version_history:      u8[..128] = "",
    upgraded_from_legacy: bool      = false,
    error_msg:            u8[..128] = "",
}

fn floor_div32(v: i32) -> i32 {
    return if v >= 0 { v / 32 } else { (v - 31) / 32 };
}

fn floor_mod32(v: i32) -> i32 {
    let m = v % 32;
    return if m < 0 { m + 32 } else { m };
}

fn region_slot(cx: i32, cz: i32) -> u16 {
    return ((floor_mod32(cz) * 32) + floor_mod32(cx)) as u16;
}

// Writes exact LivingWorld 26.3 level.json schema:
// {"dataVersion":5023,"minecraftVersion":"26.3","versionHistory":["26.3"],"raining":false,"thundering":false,"dayTime":6000,"seed":...}
fn save_level_meta(path: const u8[:], meta: LevelMeta) -> bool {
    let dv = if meta.data_version > 0 { meta.data_version } else { JAVA_26_3_DATA_VERSION };
    let mc_ver: const u8[:] = if meta.minecraft_version.len > 0 { meta.minecraft_version } else { JAVA_26_3_MC_VERSION };
    var out: u8[>..] = [];
    format(out, "{\"dataVersion\":", dv, ",\"minecraftVersion\":\"", mc_ver, "\",\"versionHistory\":");
    if meta.version_history.len > 0 {
        out.append(meta.version_history);
    } else if meta.upgraded_from_legacy {
        out.append("[\"pre-5023\",\"26.3\"]");
    } else {
        out.append("[\"26.3\"]");
    }
    out.append(",\"raining\":");
    out.append(if meta.raining { "true" } else { "false" });
    out.append(",\"thundering\":");
    out.append(if meta.thundering { "true" } else { "false" });
    format(out, ",\"dayTime\":", meta.daytime);
    if meta.seed != 0 {
        format(out, ",\"seed\":", meta.seed);
    }
    out.push('}');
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

fn extract_json_bool(text: const u8[:], key: const u8[:], fallback: bool) -> bool {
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
    if pos + 4 <= text.len && text[pos..pos + 4] == "true" { return true; }
    if pos + 5 <= text.len && text[pos..pos + 5] == "false" { return false; }
    return fallback;
}

fn copy_to_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i < 128 { dst.push(src[i]); }
    }
}

fn extract_json_array(text: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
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
    if pos >= text.len || text[pos] != '[' { return false; }
    let start = pos;
    while pos < text.len && text[pos] != ']' { pos++; }
    if pos >= text.len { return false; }
    out.append(text[start..pos + 1]);
    return true;
}

fn load_level_meta(path: const u8[:]) -> LevelMeta, bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return LevelMeta {}, false; }
    let dv = extract_json_i64(raw, "dataVersion", -1);
    if dv > JAVA_26_3_DATA_VERSION {
        var rej = LevelMeta {};
        rej.data_version = dv;
        var msg: u8[>..] = [];
        format(msg, "incompatible save dataVersion ", dv, " > supported ", JAVA_26_3_DATA_VERSION, " (Minecraft 26.3)");
        copy_to_128(rej.error_msg, msg);
        return rej, false;
    }
    var m = LevelMeta {};
    m.seed = extract_json_i64(raw, "seed", 0);
    let dt = extract_json_i64(raw, "dayTime", -1);
    m.daytime = if dt >= 0 { dt } else { extract_json_i64(raw, "daytime", 6000) };
    m.raining = extract_json_bool(raw, "raining", false);
    m.thundering = extract_json_bool(raw, "thundering", false);
    m.data_version = JAVA_26_3_DATA_VERSION;
    m.minecraft_version = "26.3";

    var hist: u8[>..] = [];
    let has_hist = extract_json_array(raw, "versionHistory", hist);
    if dv < 0 || dv < JAVA_26_3_DATA_VERSION {
        // One-way metadata upgrade from legacy pre-5023 save to Java 26.3 (5023).
        m.upgraded_from_legacy = true;
        var new_hist: u8[>..] = [];
        if dv < 0 {
            new_hist.append("[\"pre-5023\",\"26.3\"]");
        } else {
            format(new_hist, "[\"dv-", dv, "\",\"26.3\"]");
        }
        copy_to_128(m.version_history, new_hist);
        let _ = save_level_meta(path, m);
    } else if has_hist {
        copy_to_128(m.version_history, hist);
    } else {
        copy_to_128(m.version_history, "[\"26.3\"]");
    }
    return m, true;
}

fn is_zlib_blob(blob: const u8[:]) -> bool {
    if blob.len < 2 || blob[0] != 0x78 { return false; }
    let hdr: u32 = ((blob[0] as u32) << 8) | blob[1];
    return (hdr % 31) == 0;
}

// LivingWorld Chunk v5 binary format (internal/world/chunk_encoding.go):
//   byte     version (5)
//   uint32le section bitmask (bit s set => section s is non-empty and follows)
//   []int32le 4096 block state IDs per non-empty section (ascending section order)
//   uint32le biome bitmask (bit s set => section s has 64 uint16le biome IDs following)
//   []uint16le 64 biome IDs per present biome section (ascending section order)
fn encode_chunk_v5(c: chunk::Chunk&, out: u8[>..]&) {
    var sec_mask: u32 = 0;
    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(c, s);
        if uni {
            if ublk != 0 { sec_mask |= (1 as u32) << (s as u32); }
            continue;
        }
        let base = (s as i64) * 4096;
        var non_empty = false;
        for j in 4096 {
            if chunk::get_block_idx(c, base + j) != 0 {
                non_empty = true;
                break;
            }
        }
        if non_empty {
            sec_mask |= (1 as u32) << (s as u32);
        }
    }

    out.push(CHUNK_FORMAT_VER_V5);
    binary::write_u32le(out, sec_mask);

    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        let base = (s as i64) * 4096;
        for j in 4096 {
            binary::write_u32le(out, chunk::get_block_idx(c, base + j));
        }
    }

    let biome_mask: u32 = 0x00FFFFFF; // all 24 sections
    binary::write_u32le(out, biome_mask);
    for s in chunk::SECTIONS {
        let bbase = (s as i64) * 64;
        for j in 64 {
            binary::write_u16le(out, c.biomes[bbase + j]);
        }
    }
}

fn decode_chunk_v5_checked(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if raw.len < 5 {
        err_out.append("truncated chunk payload (< 5 bytes)");
        return false;
    }
    if raw[0] != CHUNK_FORMAT_VER_V5 {
        format(err_out, "unknown chunk format version ", raw[0], " (expected v5)");
        return false;
    }
    let sec_mask, ok_m = binary::read_u32le(raw, 1);
    if !ok_m {
        err_out.append("corrupt chunk v5 section bitmask");
        return false;
    }
    var pos: i64 = 5;

    chunk::clear_blocks(c);
    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        if pos + 4096 * 4 > raw.len {
            err_out.append("truncated chunk v5 block section");
            return false;
        }
        let base = (s as i64) * 4096;
        for j in 4096 {
            let id, _ = binary::read_u32le(raw, pos);
            pos += 4;
            let st = (id & 0xFFFF) as u16;
            if st != 0 { chunk::set_block_idx(c, base + j, st); }
        }
    }
    chunk::compact_block_sections(c);

    chunk::fill_biomes(c, chunk::BIOME_PLAINS);
    if pos + 4 <= raw.len {
        let biome_mask, _ = binary::read_u32le(raw, pos);
        pos += 4;
        for s in chunk::SECTIONS {
            if (biome_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
            if pos + 64 * 2 > raw.len {
                err_out.append("truncated chunk v5 biome section");
                return false;
            }
            let bbase = (s as i64) * 64;
            for j in 64 {
                let bid, _ = binary::read_u16le(raw, pos);
                pos += 2;
                c.biomes[bbase + j] = (bid & 0xFF) as u8;
            }
        }
    }

    c.cx = cx;
    c.cz = cz;
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
    return true;
}

fn decode_chunk_v5(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    var err: u8[>..] = [];
    return decode_chunk_v5_checked(raw, cx, cz, c, err);
}

// Encodes a single chunk as a zlib-compressed v5 blob (matching LivingWorld compressChunkBlob(c.Encode())).
fn encode_chunk_lwr2(c: chunk::Chunk&, out: u8[>..]&) {
    var raw: u8[>..] = [];
    encode_chunk_v5(c, raw);
    var comp: u8[>..] = [];
    if net::zlib_compress(raw, comp) && comp.len > 0 {
        out.append(comp);
    } else {
        out.append(raw);
    }
}

fn decode_chunk_lwr2_checked(blob: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if is_zlib_blob(blob) {
        var raw: u8[>..] = [];
        if !net::zlib_decompress(blob, raw) {
            err_out.append("failed to decompress LWR2 zlib chunk blob");
            return false;
        }
        return decode_chunk_v5_checked(raw, cx, cz, c, err_out);
    }
    return decode_chunk_v5_checked(blob, cx, cz, c, err_out);
}

fn decode_chunk_lwr2_at(blob: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    var err: u8[>..] = [];
    return decode_chunk_lwr2_checked(blob, cx, cz, c, err);
}

fn decode_chunk_lwr2(blob: const u8[:], c: chunk::Chunk&) -> bool {
    return decode_chunk_lwr2_at(blob, c.cx, c.cz, c);
}

fn region_dir_path(dim_dir: const u8[:], out: u8[>..]&) {
    format(out, dim_dir, "/region");
}

fn region_file_path(dim_dir: const u8[:], rx: i32, rz: i32, out: u8[>..]&) {
    format(out, dim_dir, "/region/r.", rx, ".", rz, ".lwr");
}

fn quarantine_region(dim_dir: const u8[:], rx: i32, rz: i32) {
    var rdir: u8[>..] = [];
    region_dir_path(dim_dir, rdir);
    var orig: u8[>..] = [];
    region_file_path(dim_dir, rx, rz, orig);
    if !file_exists(orig) { return; }
    var qdir: u8[>..] = [];
    format(qdir, rdir, "/quarantine");
    let _ = make_dir(qdir);
    let stamp = time_ns();
    var qpath: u8[>..] = [];
    format(qpath, qdir, "/", stamp, ".r.", rx, ".", rz, ".lwr.bad");
    let _ = rename_file(orig, qpath);
}

struct RegionEntry {
    li:  u16 = 0,
    off: i64 = 0,
    len: i64 = 0,
}

// Parses LivingWorld LWR2 region index table:
//   "LWR2" (4) | count: u32le | count * (li: u16le, len: u32le) | count * blob
fn parse_lwr2_index(raw: const u8[:], entries: RegionEntry[>..]&) -> bool {
    if raw.len < 8 || raw[0..4] != REGION_MAGIC { return false; }
    let count, ok_c = binary::read_u32le(raw, 4);
    if !ok_c || count > 1024 { return false; }
    let idx_end = 8 + (count as i64) * 6;
    if idx_end > raw.len { return false; }

    var data_pos = idx_end;
    for i in count {
        let ipos = 8 + (i as i64) * 6;
        let li, ok1 = binary::read_u16le(raw, ipos);
        let blen, ok2 = binary::read_u32le(raw, ipos + 2);
        if !ok1 || !ok2 || li >= 1024 { return false; }
        let bl = blen as i64;
        if data_pos + bl > raw.len { return false; }
        entries.push(RegionEntry { li: li, off: data_pos, len: bl });
        data_pos += bl;
    }
    return true;
}

// Saves a chunk into `<dim_dir>/region/r.<rx>.<rz>.lwr` using exact LivingWorld LWR2 layout.
// Untouched chunks in the same region are copied verbatim without decompressing/recompressing.
fn save_region_chunk(dim_dir: const u8[:], c: chunk::Chunk&) -> bool {
    let _ = make_dir(dim_dir);
    var rdir: u8[>..] = [];
    region_dir_path(dim_dir, rdir);
    let _ = make_dir(rdir);

    let rx = floor_div32(c.cx);
    let rz = floor_div32(c.cz);
    let target_li = region_slot(c.cx, c.cz);

    var path: u8[>..] = [];
    region_file_path(dim_dir, rx, rz, path);

    var existing:    u8[>..]          = [];
    var old_entries: RegionEntry[>..] = [];
    if read_file(path, existing) {
        if !parse_lwr2_index(existing, old_entries) {
            old_entries.clear();
            quarantine_region(dim_dir, rx, rz);
        }
    }

    var new_blob: u8[>..] = [];
    encode_chunk_lwr2(c, new_blob);

    // Build sorted merged list (ascending by local index `li`, exact LivingWorld order)
    var out_lis:  u16[>..] = [];
    var out_refs: i64[>..] = []; // -1 = new_blob, >= 0 = index into old_entries
    var inserted = false;
    for i in old_entries.len {
        let e = old_entries[i];
        if e.li == target_li {
            out_lis.push(target_li);
            out_refs.push(-1);
            inserted = true;
        } else {
            if !inserted && target_li < e.li {
                out_lis.push(target_li);
                out_refs.push(-1);
                inserted = true;
            }
            out_lis.push(e.li);
            out_refs.push(i);
        }
    }
    if !inserted {
        out_lis.push(target_li);
        out_refs.push(-1);
    }

    var out: u8[>..] = [];
    out.append(REGION_MAGIC);
    binary::write_u32le(out, out_lis.len as u32);
    for i in out_lis.len {
        binary::write_u16le(out, out_lis[i]);
        let r = out_refs[i];
        let blen: u32 = if r < 0 { new_blob.len as u32 } else { old_entries[r].len as u32 };
        binary::write_u32le(out, blen);
    }
    for i in out_lis.len {
        let r = out_refs[i];
        if r < 0 {
            out.append(new_blob);
        } else {
            let e = old_entries[r];
            out.append(existing[e.off..e.off + e.len]);
        }
    }

    let ok = write_file_atomic(path, out);
    if ok { c.dirty = false; }
    return ok;
}

fn load_region_chunk_checked(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    let rx = floor_div32(cx);
    let rz = floor_div32(cz);
    let target_li = region_slot(cx, cz);

    var path: u8[>..] = [];
    region_file_path(dim_dir, rx, rz, path);

    var raw: u8[>..] = [];
    if !read_file(path, raw) {
        err_out.append("region file not found");
        return false;
    }

    var entries: RegionEntry[>..] = [];
    if !parse_lwr2_index(raw, entries) {
        quarantine_region(dim_dir, rx, rz);
        err_out.append("corrupt LWR2 region index (quarantined)");
        return false;
    }

    for e in entries {
        if e.li == target_li {
            return decode_chunk_lwr2_checked(raw[e.off..e.off + e.len], cx, cz, c, err_out);
        }
    }
    err_out.append("chunk not present in region");
    return false;
}

fn load_region_chunk(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    var err: u8[>..] = [];
    return load_region_chunk_checked(dim_dir, cx, cz, c, err);
}

fn save_chunk_file(dim_dir: const u8[:], c: chunk::Chunk&) -> bool {
    return save_region_chunk(dim_dir, c);
}

fn load_chunk_file(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    return load_region_chunk(dim_dir, cx, cz, c);
}
