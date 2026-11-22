// Atomic level.json metadata persistence and LWR2 binary chunk save/load with CRC-32.
namespace persistence;

import std;
import os;
import binary;
import core.net;
import world.chunk;

struct LevelMeta {
    seed:    i64      = 0,
    daytime: i64      = 1000,
    age:     i64      = 0,
    weather: u8[..16] = "clear",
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

fn load_level_meta(path: const u8[:]) -> LevelMeta, bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return LevelMeta {}, false; }
    var m = LevelMeta {};
    m.seed = extract_json_i64(raw, "seed", 0);
    m.daytime = extract_json_i64(raw, "daytime", 1000);
    m.age = extract_json_i64(raw, "age", 0);
    return m, true;
}

// LWR2 compact run-length-encoded chunk format:
// Header: "LWR2" (4) | cx: i32le | cz: i32le | run_count: u32le | payload_crc32: u32le
// Runs:   (state: u16le, count: u16le) * run_count
fn encode_chunk_lwr2(c: chunk::Chunk&, out: u8[>..]&) {
    var payload:   u8[>..] = [];
    var run_count: u32     = 0;
    var idx:       i64     = 0;
    while idx < chunk::CHUNK_VOLUME {
        let state = c.blocks[idx];
        var cnt: i32 = 1;
        while idx + cnt < chunk::CHUNK_VOLUME && cnt < 65535 && c.blocks[idx + cnt] == state {
            cnt++;
        }
        binary::write_u16le(payload, state);
        binary::write_u16le(payload, cnt as u16);
        run_count++;
        idx += cnt;
    }
    let crc = net::crc32(payload);
    out.append("LWR2");
    binary::write_i32le(out, c.cx);
    binary::write_i32le(out, c.cz);
    binary::write_u32le(out, run_count);
    binary::write_u32le(out, crc);
    out.append(payload);
}

fn decode_chunk_lwr2(data: const u8[:], c: chunk::Chunk&) -> bool {
    if data.len < 20 { return false; }
    if data[0..4] != "LWR2" { return false; }
    let cx, ok1 = binary::read_i32le(data, 4);
    let cz, ok2 = binary::read_i32le(data, 8);
    let run_count, ok3 = binary::read_u32le(data, 12);
    let expected_crc, ok4 = binary::read_u32le(data, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 { return false; }

    let payload = data[20..];
    if payload.len != (run_count as i64) * 4 { return false; }
    if net::crc32(payload) != expected_crc { return false; }

    c.cx = cx;
    c.cz = cz;
    var out_idx: i64 = 0;
    for r in run_count {
        let off = (r as i64) * 4;
        let state, _ = binary::read_u16le(payload, off);
        let cnt, _ = binary::read_u16le(payload, off + 2);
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
    return true;
}

fn save_chunk_file(dir: const u8[:], c: chunk::Chunk&) -> bool {
    make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/c.", c.cx, ".", c.cz, ".lwr2");
    var buf: u8[>..] = [];
    encode_chunk_lwr2(c, buf);
    let ok = write_file_atomic(path, buf);
    if ok { c.dirty = false; }
    return ok;
}

fn load_chunk_file(dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/c.", cx, ".", cz, ".lwr2");
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    return decode_chunk_lwr2(raw, c);
}
