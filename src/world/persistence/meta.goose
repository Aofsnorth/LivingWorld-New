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
const MAX_LEVEL_META_BYTES:              i64         = 65536;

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

fn meta_append_json_escaped(out: u8[>..]&, s: const u8[:]) {
    let hex = "0123456789abcdef";
    for i in s.len {
        let b = s[i];
        if b == '"' {
            out.append("\\\"");
        } else if b == '\\' {
            out.append("\\\\");
        } else if b == '\n' {
            out.append("\\n");
        } else if b == '\r' {
            out.append("\\r");
        } else if b == '\t' {
            out.append("\\t");
        } else if b == 0x08 {
            out.append("\\b");
        } else if b == 0x0C {
            out.append("\\f");
        } else if b < 0x20 {
            out.append("\\u00");
            out.push(hex[(b >> 4) & 0x0F]);
            out.push(hex[b & 0x0F]);
        } else {
            out.push(b);
        }
    }
}

// Writes exact LivingWorld 26.3 level.json schema:
// {"dataVersion":5023,"minecraftVersion":"26.3","versionHistory":["26.3"],"raining":false,"thundering":false,"dayTime":6000,"seed":...}
fn save_level_meta(path: const u8[:], meta: LevelMeta) -> bool {
    if path.len == 0 { return false; }
    if meta.data_version != 0 && meta.data_version != JAVA_26_3_DATA_VERSION {
        return false;
    }
    let dv = JAVA_26_3_DATA_VERSION;
    let mc_ver:        const u8[:] = if meta.minecraft_version.len > 0 { meta.minecraft_version } else { JAVA_26_3_MC_VERSION };
    let fallback_hist: const u8[:] = if meta.upgraded_from_legacy { "[\"pre-5023\",\"26.3\"]" } else { "[\"26.3\"]" };
    var out: u8[>..] = [];
    format(out, "{\"dataVersion\":", dv, ",\"minecraftVersion\":\"");
    meta_append_json_escaped(out, mc_ver);
    out.append("\",\"versionHistory\":");
    if meta.version_history.len > 0 && meta_is_nonempty_json_array(meta.version_history) {
        out.append(meta.version_history);
    } else {
        out.append(fallback_hist);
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
    if (end - start) < 2 || raw[start] != '{' || raw[end - 1] != '}' {
        return false;
    }
    return meta_scan_json_value_end(raw, start, end) == end;
}

fn meta_find_json_key_pos(text: const u8[:], key: const u8[:]) -> i64 {
    if key.len == 0 || text.len < key.len + 3 { return -1; }
    var obj_depth: i64 = 0;
    var arr_depth: i64 = 0;
    var i:         i64 = 0;
    while i < text.len {
        let ch = text[i];
        if ch == '{' {
            obj_depth++;
            i++;
            continue;
        }
        if ch == '}' {
            if obj_depth > 0 { obj_depth--; }
            if obj_depth == 0 { return -1; }
            i++;
            continue;
        }
        if ch == '[' {
            arr_depth++;
            i++;
            continue;
        }
        if ch == ']' {
            if arr_depth > 0 { arr_depth--; }
            i++;
            continue;
        }
        if ch != '"' {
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
        if obj_depth == 1 && arr_depth == 0 {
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

fn meta_is_valid_json_primitive(tok: const u8[:]) -> bool {
    if tok.len == 0 { return false; }
    if tok == "true" || tok == "false" || tok == "null" { return true; }
    var pos: i64 = 0;
    if tok[pos] == '-' {
        pos++;
        if pos >= tok.len { return false; }
    }
    let int_start = pos;
    while pos < tok.len && tok[pos] >= '0' && tok[pos] <= '9' { pos++; }
    if pos == int_start { return false; }
    if pos < tok.len && tok[pos] == '.' {
        pos++;
        let frac_start = pos;
        while pos < tok.len && tok[pos] >= '0' && tok[pos] <= '9' { pos++; }
        if pos == frac_start { return false; }
    }
    if pos < tok.len && (tok[pos] == 'e' || tok[pos] == 'E') {
        pos++;
        if pos < tok.len && (tok[pos] == '+' || tok[pos] == '-') { pos++; }
        let exp_start = pos;
        while pos < tok.len && tok[pos] >= '0' && tok[pos] <= '9' { pos++; }
        if pos == exp_start { return false; }
    }
    return pos == tok.len;
}

fn meta_scan_json_value_end(text: const u8[:], start: i64, limit: i64) -> i64 {
    if start < 0 || start >= limit { return -1; }
    let first = text[start];
    if first == '"' {
        var pos = start + 1;
        var escaped = false;
        while pos < limit {
            let b = text[pos];
            if b < 0x20 { return -1; }
            if escaped {
                escaped = false;
            } else if b == '\\' {
                escaped = true;
            } else if b == '"' {
                return pos + 1;
            }
            pos++;
        }
        return -1;
    }
    if first == '[' || first == '{' {
        var arr_depth: i64 = if first == '[' { 1 } else { 0 };
        var obj_depth: i64 = if first == '{' { 1 } else { 0 };
        var pos = start + 1;
        var in_str = false;
        var escaped = false;
        while pos < limit {
            let b = text[pos];
            if in_str {
                if b < 0x20 { return -1; }
                if escaped {
                    escaped = false;
                } else if b == '\\' {
                    escaped = true;
                } else if b == '"' {
                    in_str = false;
                }
            } else if b == '"' {
                in_str = true;
            } else if b == '[' {
                arr_depth++;
            } else if b == ']' {
                if arr_depth == 0 { return -1; }
                arr_depth--;
                if arr_depth == 0 && obj_depth == 0 { return pos + 1; }
            } else if b == '{' {
                obj_depth++;
            } else if b == '}' {
                if obj_depth == 0 { return -1; }
                obj_depth--;
                if arr_depth == 0 && obj_depth == 0 { return pos + 1; }
            }
            pos++;
        }
        return -1;
    }
    var pos = start;
    while pos < limit && !meta_is_json_delim(text[pos]) {
        pos++;
    }
    if pos == start || !meta_is_valid_json_primitive(text[start..pos]) { return -1; }
    return pos;
}

fn meta_is_valid_json_array(src: const u8[:]) -> bool {
    var start: i64 = 0;
    var end:   i64 = src.len;
    while start < end && meta_is_json_ws(src[start]) { start++; }
    while end > start && meta_is_json_ws(src[end - 1]) { end--; }
    if (end - start) < 2 || src[start] != '[' || src[end - 1] != ']' { return false; }
    var pos = start + 1;
    let inner_end = end - 1;
    while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
    if pos == inner_end { return true; }
    while pos < inner_end {
        let val_end = meta_scan_json_value_end(src, pos, inner_end);
        if val_end < 0 { return false; }
        pos = val_end;
        while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
        if pos == inner_end { return true; }
        if src[pos] != ',' { return false; }
        pos++;
        while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
        if pos == inner_end { return false; }
    }
    return false;
}

fn meta_is_nonempty_json_array(src: const u8[:]) -> bool {
    if !meta_is_valid_json_array(src) { return false; }
    var start: i64 = 0;
    var end:   i64 = src.len;
    while start < end && meta_is_json_ws(src[start]) { start++; }
    while end > start && meta_is_json_ws(src[end - 1]) { end--; }
    var pos = start + 1;
    let inner_end = end - 1;
    while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
    return pos < inner_end;
}

fn meta_copy_version_history_128(dst: u8[..128]&, src: const u8[:], fallback: const u8[:]) {
    var s_start: i64 = 0;
    var s_end:   i64 = src.len;
    while s_start < s_end && meta_is_json_ws(src[s_start]) { s_start++; }
    while s_end > s_start && meta_is_json_ws(src[s_end - 1]) { s_end--; }
    if !meta_is_nonempty_json_array(src[s_start..s_end]) {
        copy_to_128(dst, fallback);
        return;
    }
    if (s_end - s_start) <= 128 {
        copy_to_128(dst, src[s_start..s_end]);
        return;
    }
    var starts: i64[>..] = [];
    var ends:   i64[>..] = [];
    var pos = s_start + 1;
    let inner_end = s_end - 1;
    while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
    while pos < inner_end {
        let val_end = meta_scan_json_value_end(src, pos, inner_end);
        if val_end < 0 {
            copy_to_128(dst, fallback);
            return;
        }
        starts.push(pos);
        ends.push(val_end);
        pos = val_end;
        while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
        if pos < inner_end && src[pos] == ',' {
            pos++;
            while pos < inner_end && meta_is_json_ws(src[pos]) { pos++; }
        }
    }
    var keep_from: i64 = starts.len;
    var total_len: i64 = 2;
    var idx = starts.len - 1;
    while idx >= 0 {
        let elem_len = ends[idx] - starts[idx];
        let sep_len: i64 = if keep_from < starts.len { 1 } else { 0 };
        if total_len + sep_len + elem_len > 128 {
            break;
        }
        total_len += sep_len + elem_len;
        keep_from = idx;
        idx--;
    }
    if keep_from == starts.len {
        copy_to_128(dst, fallback);
        return;
    }
    dst.clear();
    dst.push('[');
    var k = keep_from;
    while k < starts.len {
        if k > keep_from { dst.push(','); }
        var p = starts[k];
        while p < ends[k] {
            dst.push(src[p]);
            p++;
        }
        k++;
    }
    dst.push(']');
}

fn meta_build_upgraded_history(hist: const u8[:], has_hist: bool, default_hist: const u8[:], out: u8[>..]&) {
    out.clear();
    if !has_hist || !meta_is_valid_json_array(hist) {
        out.append(default_hist);
        return;
    }
    var h_start: i64 = 0;
    var h_end:   i64 = hist.len;
    while h_start < h_end && meta_is_json_ws(hist[h_start]) { h_start++; }
    while h_end > h_start && meta_is_json_ws(hist[h_end - 1]) { h_end--; }
    var starts: i64[>..] = [];
    var ends:   i64[>..] = [];
    var pos = h_start + 1;
    let inner_end = h_end - 1;
    while pos < inner_end && meta_is_json_ws(hist[pos]) { pos++; }
    if pos == inner_end {
        out.append(default_hist);
        return;
    }
    var has_target = false;
    while pos < inner_end {
        let val_end = meta_scan_json_value_end(hist, pos, inner_end);
        if val_end < 0 {
            out.append(default_hist);
            return;
        }
        if hist[pos..val_end] == "\"26.3\"" {
            has_target = true;
        }
        starts.push(pos);
        ends.push(val_end);
        pos = val_end;
        while pos < inner_end && meta_is_json_ws(hist[pos]) { pos++; }
        if pos < inner_end && hist[pos] == ',' {
            pos++;
            while pos < inner_end && meta_is_json_ws(hist[pos]) { pos++; }
        }
    }
    out.push('[');
    for k in starts.len {
        if k > 0 { out.push(','); }
        out.append(hist[starts[k]..ends[k]]);
    }
    if !has_target {
        out.append(",\"26.3\"");
    }
    out.push(']');
}

fn extract_json_array(text: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let pos = meta_find_json_key_pos(text, key);
    if pos < 0 || pos >= text.len || text[pos] != '[' { return false; }
    let end = meta_scan_json_value_end(text, pos, text.len);
    if end < 0 { return false; }
    if end < text.len && !meta_is_json_delim(text[end]) { return false; }
    out.append(text[pos..end]);
    return true;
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
    if path.len == 0 { return LevelMeta {}, false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return LevelMeta {}, false; }
    if raw.len > MAX_LEVEL_META_BYTES {
        return reject_level_meta(0, "level.json exceeds maximum metadata size");
    }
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
    if dt_status == META_JSON_OK {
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
        var bak_path: u8[>..] = [];
        format(bak_path, path, ".bak");
        if !write_file_atomic(bak_path, raw) {
            var bmsg: u8[>..] = [];
            format(bmsg, "failed to write pre-upgrade level.json backup: ", bak_path);
            logging::err("persistence", bmsg);
            if has_hist {
                meta_copy_version_history_128(m.version_history, hist, "[\"26.3\"]");
            }
            m.data_version = if dv_status == META_JSON_OK { dv } else { 0 };
            copy_to_128(m.error_msg, bmsg);
            return m, false;
        }
        m.upgraded_from_legacy = true;
        var default_hist: u8[>..] = [];
        if dv_status == META_JSON_MISSING {
            default_hist.append("[\"pre-5023\",\"26.3\"]");
        } else {
            format(default_hist, "[\"dv-", dv, "\",\"26.3\"]");
        }
        var new_hist: u8[>..] = [];
        meta_build_upgraded_history(hist, has_hist, default_hist, new_hist);
        meta_copy_version_history_128(m.version_history, new_hist, default_hist);
        if !persist_legacy_level_meta_upgrade(path, m) {
            if has_hist {
                meta_copy_version_history_128(m.version_history, hist, "[\"26.3\"]");
            } else {
                m.version_history.clear();
            }
            m.data_version = if dv_status == META_JSON_OK { dv } else { 0 };
            return m, false;
        }
    } else if has_hist {
        meta_copy_version_history_128(m.version_history, hist, "[\"26.3\"]");
    } else {
        copy_to_128(m.version_history, "[\"26.3\"]");
    }
    return m, true;
}
