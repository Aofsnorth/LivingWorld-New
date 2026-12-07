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
import core.logging;
import core.net;

const REGION_MAGIC:                      const u8[:] = "LWR2";
const CHUNK_FORMAT_VER_V5:               u8          = 5;
const CHUNK_FORMAT_VER_V6:               u8          = 6;
const CHUNK_SEC_MODE_UNIFORM:            u8          = 0;
const CHUNK_SEC_MODE_PALETTED:           u8          = 1;
const CHUNK_SEC_MODE_DIRECT:             u8          = 2;
const CHUNK_BIOME_MODE_UNIFORM:          u8          = 0;
const CHUNK_BIOME_MODE_MIXED:            u8          = 1;
const REGION_SLOTS:                      i64         = 1024; // 32 * 32 chunks per region
const JAVA_26_3_DATA_VERSION:            i64         = 5023;
const JAVA_MIN_UPGRADEABLE_DATA_VERSION: i64         = 1451; // Java 1.13 "The Flattening"
const JAVA_26_3_MC_VERSION:              const u8[:] = "26.3";

const META_JSON_MISSING:      i32 = 0;
const META_JSON_OK:           i32 = 1;
const META_JSON_OVERFLOW_POS: i32 = 2;
const META_JSON_OVERFLOW_NEG: i32 = 3;
const META_JSON_MALFORMED:    i32 = 4;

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
    return if v >= 0 { v / 32 } else { ((v + 1) / 32) - 1 };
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

fn meta_is_json_ws(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn meta_is_json_delim(b: u8) -> bool {
    return meta_is_json_ws(b) || b == ',' || b == '}' || b == ']';
}

fn meta_is_plausible_json_object(raw: const u8[:]) -> bool {
    var start: i64 = 0;
    var end:   i64 = raw.len;
    while start < end && meta_is_json_ws(raw[start]) { start++; }
    while end > start && meta_is_json_ws(raw[end - 1]) { end--; }
    return (end - start) >= 2 && raw[start] == '{' && raw[end - 1] == '}';
}

fn meta_find_json_key_pos(text: const u8[:], key: const u8[:]) -> i64 {
    if key.len == 0 || text.len < key.len + 3 { return -1; }
    var i: i64 = 0;
    while i < text.len {
        if text[i] != '"' {
            i++;
            continue;
        }
        let str_start = i + 1;
        i++;
        var escaped = false;
        while i < text.len {
            let b = text[i];
            if escaped {
                escaped = false;
            } else if b == '\\' {
                escaped = true;
            } else if b == '"' {
                break;
            }
            i++;
        }
        if i >= text.len { return -1; }
        let str_end = i;
        i++;
        var pos = i;
        while pos < text.len && meta_is_json_ws(text[pos]) { pos++; }
        if pos < text.len && text[pos] == ':' {
            if (str_end - str_start) == key.len && text[str_start..str_end] == key {
                pos++;
                while pos < text.len && meta_is_json_ws(text[pos]) { pos++; }
                return pos;
            }
        }
    }
    return -1;
}

fn extract_json_i64_checked(text: const u8[:], key: const u8[:]) -> i64, i32 {
    var pos = meta_find_json_key_pos(text, key);
    if pos < 0 { return 0, META_JSON_MISSING; }
    var neg = false;
    if pos < text.len && text[pos] == '-' {
        neg = true;
        pos++;
    }
    var acc: u64 = 0;
    let limit: u64 = if neg { 9223372036854775808 } else { 9223372036854775807 };
    var digits:   i64  = 0;
    var overflow: bool = false;
    while pos < text.len && text[pos] >= '0' && text[pos] <= '9' {
        let c = text[pos];
        let digit: u64 = c - '0';
        if !overflow {
            if acc > (limit - digit) / 10 {
                overflow = true;
            } else {
                acc = acc * 10 + digit;
            }
        }
        digits++;
        pos++;
    }
    if digits == 0 { return 0, META_JSON_MALFORMED; }
    if pos < text.len && !meta_is_json_delim(text[pos]) { return 0, META_JSON_MALFORMED; }
    if overflow {
        if neg { return (-9223372036854775807) - 1, META_JSON_OVERFLOW_NEG; }
        return 9223372036854775807, META_JSON_OVERFLOW_POS;
    }
    if neg {
        if acc == 9223372036854775808 { return (-9223372036854775807) - 1, META_JSON_OK; }
        return -(acc as! i64), META_JSON_OK;
    }
    return acc as! i64, META_JSON_OK;
}

fn extract_json_i64(text: const u8[:], key: const u8[:], fallback: i64) -> i64 {
    let val, status = extract_json_i64_checked(text, key);
    if status != META_JSON_OK { return fallback; }
    return val;
}

fn extract_json_bool_checked(text: const u8[:], key: const u8[:]) -> bool, i32 {
    let pos = meta_find_json_key_pos(text, key);
    if pos < 0 { return false, META_JSON_MISSING; }
    if pos + 4 <= text.len && text[pos..pos + 4] == "true" && (pos + 4 == text.len || meta_is_json_delim(text[pos + 4])) {
        return true, META_JSON_OK;
    }
    if pos + 5 <= text.len && text[pos..pos + 5] == "false" && (pos + 5 == text.len || meta_is_json_delim(text[pos + 5])) {
        return false, META_JSON_OK;
    }
    return false, META_JSON_MALFORMED;
}

fn extract_json_bool(text: const u8[:], key: const u8[:], fallback: bool) -> bool {
    let val, status = extract_json_bool_checked(text, key);
    if status != META_JSON_OK { return fallback; }
    return val;
}

fn copy_to_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i < 128 { dst.push(src[i]); }
    }
}

fn reject_level_meta(dv: i64, msg: const u8[:]) -> LevelMeta, bool {
    var rej = LevelMeta {};
    rej.data_version = dv;
    copy_to_128(rej.error_msg, msg);
    return rej, false;
}

fn extract_json_array(text: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    var pos = meta_find_json_key_pos(text, key);
    if pos < 0 || pos >= text.len || text[pos] != '[' { return false; }
    let start = pos;
    pos++;
    var in_str = false;
    var escaped = false;
    while pos < text.len {
        let b = text[pos];
        if in_str {
            if escaped {
                escaped = false;
            } else if b == '\\' {
                escaped = true;
            } else if b == '"' {
                in_str = false;
            }
        } else if b == '"' {
            in_str = true;
        } else if b == ']' {
            out.append(text[start..pos + 1]);
            return true;
        }
        pos++;
    }
    return false;
}

fn persist_legacy_level_meta_upgrade(save_path: const u8[:], m: LevelMeta&) -> bool {
    if save_level_meta(save_path, m) {
        return true;
    }
    m.upgraded_from_legacy = false;
    var wmsg: u8[>..] = [];
    format(wmsg, "failed to persist upgraded level.json metadata: ", save_path);
    copy_to_128(m.error_msg, wmsg);
    logging::err("persistence", wmsg);
    return false;
}

fn load_level_meta(path: const u8[:]) -> LevelMeta, bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return LevelMeta {}, false; }
    if !meta_is_plausible_json_object(raw) {
        return reject_level_meta(0, "corrupt or empty level.json");
    }
    let dv, dv_status = extract_json_i64_checked(raw, "dataVersion");
    if dv_status == META_JSON_OVERFLOW_POS {
        var msg: u8[>..] = [];
        format(msg, "incompatible save dataVersion overflow > supported ", JAVA_26_3_DATA_VERSION, " (Minecraft 26.3)");
        return reject_level_meta(dv, msg);
    }
    if dv_status == META_JSON_OVERFLOW_NEG || dv_status == META_JSON_MALFORMED {
        return reject_level_meta(0, "corrupt save dataVersion in level.json");
    }
    if dv_status == META_JSON_OK && dv > JAVA_26_3_DATA_VERSION {
        var msg: u8[>..] = [];
        format(msg, "incompatible save dataVersion ", dv, " > supported ", JAVA_26_3_DATA_VERSION, " (Minecraft 26.3)");
        return reject_level_meta(dv, msg);
    }
    if dv_status == META_JSON_OK && dv < JAVA_MIN_UPGRADEABLE_DATA_VERSION {
        var msg: u8[>..] = [];
        format(msg, "unsupported ancient save dataVersion ", dv, " < minimum ", JAVA_MIN_UPGRADEABLE_DATA_VERSION, " (Minecraft 26.3)");
        return reject_level_meta(dv, msg);
    }

    let seed_val, seed_status = extract_json_i64_checked(raw, "seed");
    if seed_status != META_JSON_MISSING && seed_status != META_JSON_OK {
        return reject_level_meta(dv, "corrupt seed in level.json");
    }
    let dt_val, dt_status = extract_json_i64_checked(raw, "dayTime");
    if dt_status != META_JSON_MISSING && dt_status != META_JSON_OK {
        return reject_level_meta(dv, "corrupt dayTime in level.json");
    }
    let dt_lo_val, dt_lo_status = extract_json_i64_checked(raw, "daytime");
    if dt_lo_status != META_JSON_MISSING && dt_lo_status != META_JSON_OK {
        return reject_level_meta(dv, "corrupt daytime in level.json");
    }
    let raining_val, raining_status = extract_json_bool_checked(raw, "raining");
    if raining_status != META_JSON_MISSING && raining_status != META_JSON_OK {
        return reject_level_meta(dv, "corrupt raining flag in level.json");
    }
    let thundering_val, thundering_status = extract_json_bool_checked(raw, "thundering");
    if thundering_status != META_JSON_MISSING && thundering_status != META_JSON_OK {
        return reject_level_meta(dv, "corrupt thundering flag in level.json");
    }

    let has_legacy_field = seed_status == META_JSON_OK
        || dt_status == META_JSON_OK
        || dt_lo_status == META_JSON_OK
        || raining_status == META_JSON_OK
        || thundering_status == META_JSON_OK;
    if dv_status == META_JSON_MISSING && !has_legacy_field {
        return reject_level_meta(0, "corrupt or empty level.json metadata");
    }

    var m = LevelMeta {};
    m.seed = if seed_status == META_JSON_OK { seed_val } else { 0 };
    if dt_status == META_JSON_OK && dt_val >= 0 {
        m.daytime = dt_val;
    } else if dt_lo_status == META_JSON_OK {
        m.daytime = dt_lo_val;
    } else {
        m.daytime = 6000;
    }
    m.raining = if raining_status == META_JSON_OK { raining_val } else { false };
    m.thundering = if thundering_status == META_JSON_OK { thundering_val } else { false };
    m.data_version = JAVA_26_3_DATA_VERSION;
    m.minecraft_version = "26.3";

    var hist: u8[>..] = [];
    let has_hist = extract_json_array(raw, "versionHistory", hist);
    if dv_status == META_JSON_MISSING || dv < JAVA_26_3_DATA_VERSION {
        // One-way metadata upgrade from legacy pre-5023 save to Java 26.3 (5023).
        m.upgraded_from_legacy = true;
        var new_hist: u8[>..] = [];
        if dv_status == META_JSON_MISSING {
            new_hist.append("[\"pre-5023\",\"26.3\"]");
        } else {
            format(new_hist, "[\"dv-", dv, "\",\"26.3\"]");
        }
        copy_to_128(m.version_history, new_hist);
        if !persist_legacy_level_meta_upgrade(path, m) {
            if has_hist {
                copy_to_128(m.version_history, hist);
            } else {
                m.version_history.clear();
            }
            m.data_version = if dv_status == META_JSON_OK { dv } else { 0 };
            return m, false;
        }
    } else if has_hist {
        copy_to_128(m.version_history, hist);
    } else {
        copy_to_128(m.version_history, "[\"26.3\"]");
    }
    return m, true;
}
