// Atomic level.json metadata persistence and 32x32 LWR2 zlib region storage
// (100% binary & JSON compatible with LivingWorld internal/world/region_loader.go,
// chunk_encoding.go v5, and weather.go level.json).
//
// Public invariants:
// - Region coordinates use Euclidean `floor_div32`/`floor_mod32` mapping `(cx, cz)` to `REGION_SLOTS = 1024` (`0..1023`).
// - `save_level_meta` persists DataVersion `5023` (`"26.3"`) atomically via `write_file_atomic`.
namespace persistence;

import std;
import os;
import binary;
import core.net;
import world.chunk;

const REGION_MAGIC:             const u8[:] = "LWR2";
const CHUNK_FORMAT_VER_V5:      u8          = 5;
const CHUNK_FORMAT_VER_V6:      u8          = 6;
const CHUNK_SEC_MODE_UNIFORM:   u8          = 0;
const CHUNK_SEC_MODE_PALETTED:  u8          = 1;
const CHUNK_SEC_MODE_DIRECT:    u8          = 2;
const CHUNK_BIOME_MODE_UNIFORM: u8          = 0;
const CHUNK_BIOME_MODE_MIXED:   u8          = 1;
const REGION_SLOTS:             i64         = 1024; // 32 * 32 chunks per region
const JAVA_26_3_DATA_VERSION:   i64         = 5023;
const JAVA_26_3_MC_VERSION:     const u8[:] = "26.3";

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
