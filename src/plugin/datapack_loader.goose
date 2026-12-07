// Java 26.3 Data Pack parser, mcfunction loader, and content registry mapper.
// Zero-heap, fixed-capacity, panic-free.

namespace plugin;

import std;
import os;
import plugin.types;
import plugin.registry;

const DATAPACK_FORMAT_26_3: i32 = 121;
const MAX_MCFUNC_LINES:     i64 = 64;
const MAX_MCFUNC_LINE_LEN:  i64 = 128;
const DP_MAX_JSON_DEPTH:    i32 = 32;

struct DataPackMeta {
    pack_format: i32       = 0,
    min_format:  i32       = 0,
    max_format:  i32       = 0,
    description: u8[..128] = "",
    valid:       bool      = false,
}

struct McFunctionLine {
    text: u8[..128] = "",
}

struct McFunctionScript {
    lines:      McFunctionLine[..64] = [],
    line_count: u16                  = 0,
    truncated:  bool                 = false,
}

fn dp_is_ws(b: u8) -> bool {
    return b == 32 || b == 9 || b == 10 || b == 13;
}

fn dp_skip_ws(src: const u8[:], pos: i64) -> i64 {
    var i: i64 = pos;
    let n: i64 = src.len;
    while i < n && dp_is_ws(src[i]) { i += 1; }
    return i;
}

fn dp_parse_i32(src: const u8[:], pos: i64, out_val: i32&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n { return false; }
    var neg: bool = false;
    if src[i] == 45 { neg = true; i += 1; }
    if i >= n || src[i] < 48 || src[i] > 57 { return false; }
    let limit: i64 = if neg { 2147483648 } else { 2147483647 };
    var acc: i64 = 0;
    while i < n && src[i] >= 48 && src[i] <= 57 {
        let digit: i64 = src[i] - 48;
        if acc > (limit - digit) / 10 { return false; }
        acc = acc * 10 + digit;
        i += 1;
    }
    if neg { acc = -acc; }
    out_val = acc as i32;
    out_next = i;
    return true;
}

fn dp_parse_json_str(src: const u8[:], pos: i64, out_buf: u8[..128]&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n || src[i] != 34 { return false; }
    i += 1;
    out_buf.clear();
    while i < n {
        let b: u8 = src[i];
        if b == 34 { out_next = i + 1; return true; }
        if b == 92 {
            i += 1;
            if i >= n { return false; }
            var dec: u8 = src[i];
            if dec == 110 { dec = 10; } else if dec == 116 { dec = 9; } else if dec == 114 { dec = 13; }
            if out_buf.len < 128 { out_buf.push(dec); }
            i += 1;
            continue;
        }
        if out_buf.len < 128 { out_buf.push(b); }
        i += 1;
    }
    return false;
}

fn dp_skip_json_val_checked(src: const u8[:], pos: i64, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n { out_next = n; return false; }
    if src[i] == 34 {
        var dummy:  u8[..128] = "";
        var next_i: i64       = i;
        if dp_parse_json_str(src, i, dummy, next_i) { out_next = next_i; return true; }
        out_next = n;
        return false;
    }
    if src[i] == 123 || src[i] == 91 {
        var depth:  i32  = 0;
        var in_str: bool = false;
        while i < n {
            let c: u8 = src[i];
            if in_str {
                if c == 92 {
                    if i + 1 >= n { out_next = n; return false; }
                    i += 2;
                    continue;
                }
                if c == 34 { in_str = false; }
            } else if c == 34 {
                in_str = true;
            } else if c == 123 || c == 91 {
                depth += 1;
                if depth > DP_MAX_JSON_DEPTH { out_next = n; return false; }
            } else if c == 125 || c == 93 {
                depth -= 1;
                if depth < 0 { out_next = n; return false; }
                if depth == 0 { out_next = i + 1; return true; }
            }
            i += 1;
        }
        out_next = n;
        return false;
    }
    let start: i64 = i;
    while i < n && src[i] != 44 && src[i] != 125 && src[i] != 93 && !dp_is_ws(src[i]) { i += 1; }
    out_next = i;
    return i > start;
}

fn dp_skip_json_val(src: const u8[:], pos: i64) -> i64 {
    var next_i: i64 = pos;
    let _ = dp_skip_json_val_checked(src, pos, next_i);
    return next_i;
}

fn dp_parse_format_ver(src: const u8[:], pos: i64, out_major: i32&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n { return false; }
    var next_i: i64 = i;
    if src[i] == 91 {
        var major: i32 = 0;
        var minor: i32 = 0;
        if !dp_parse_i32(src, i + 1, major, next_i) || major < 0 { return false; }
        i = dp_skip_ws(src, next_i);
        if i < n && src[i] == 44 {
            if !dp_parse_i32(src, i + 1, minor, next_i) || minor < 0 { return false; }
            i = dp_skip_ws(src, next_i);
        }
        if i >= n || src[i] != 93 { return false; }
        out_major = major;
        out_next = i + 1;
        return true;
    }
    var val: i32 = 0;
    if !dp_parse_i32(src, i, val, next_i) || val < 0 { return false; }
    out_major = val;
    out_next = next_i;
    return true;
}

fn dp_parse_supported(src: const u8[:], pos: i64, out: DataPackMeta&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n { return false; }
    var lo:     i32 = 0;
    var hi:     i32 = 0;
    var next_i: i64 = i;
    if src[i] == 91 {
        i += 1;
        if !dp_parse_i32(src, i, lo, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
        i = dp_skip_ws(src, next_i);
        if i < n && src[i] == 44 {
            if !dp_parse_i32(src, i + 1, hi, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
            i = dp_skip_ws(src, next_i);
        } else {
            hi = lo;
        }
        if i >= n || src[i] != 93 { out_next = dp_skip_json_val(src, pos); return false; }
        out_next = i + 1;
        if lo <= 0 || hi < lo { return false; }
        out.min_format = lo;
        out.max_format = hi;
        return true;
    }
    if src[i] == 123 {
        i += 1;
        var has_min: bool = false;
        var has_max: bool = false;
        while i < n {
            i = dp_skip_ws(src, i);
            if i >= n { out_next = n; return false; }
            if src[i] == 125 {
                out_next = i + 1;
                if !has_min || !has_max || lo <= 0 || hi < lo { return false; }
                out.min_format = lo;
                out.max_format = hi;
                return true;
            }
            var key: u8[..128] = "";
            if !dp_parse_json_str(src, i, key, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
            i = dp_skip_ws(src, next_i);
            if i >= n || src[i] != 58 { out_next = dp_skip_json_val(src, pos); return false; }
            i = dp_skip_ws(src, i + 1);
            if bytes_eq(key, "min_inclusive") {
                if !dp_parse_i32(src, i, lo, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
                has_min = true; i = next_i;
            } else if bytes_eq(key, "max_inclusive") {
                if !dp_parse_i32(src, i, hi, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
                has_max = true; i = next_i;
            } else {
                if !dp_skip_json_val_checked(src, i, next_i) { out_next = n; return false; }
                i = next_i;
            }
            i = dp_skip_ws(src, i);
            if i < n && src[i] == 44 {
                i = dp_skip_ws(src, i + 1);
                if i >= n || src[i] == 125 { out_next = dp_skip_json_val(src, pos); return false; }
            } else if i >= n || src[i] != 125 {
                out_next = dp_skip_json_val(src, pos);
                return false;
            }
        }
        out_next = n;
        return false;
    }
    if dp_parse_i32(src, i, lo, next_i) {
        out_next = next_i;
        if lo <= 0 { return false; }
        out.min_format = lo;
        out.max_format = lo;
        return true;
    }
    out_next = dp_skip_json_val(src, pos);
    return false;
}

fn dp_parse_pack_obj(src: const u8[:], pos: i64, out: DataPackMeta&) -> bool {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n || src[i] != 123 { return false; }
    i += 1;
    while i < n {
        i = dp_skip_ws(src, i);
        if i >= n { return false; }
        if src[i] == 125 { return true; }
        var key:    u8[..128] = "";
        var next_i: i64       = i;
        if !dp_parse_json_str(src, i, key, next_i) { return false; }
        i = dp_skip_ws(src, next_i);
        if i >= n || src[i] != 58 { return false; }
        i = dp_skip_ws(src, i + 1);
        var num_val: i32 = 0;
        if bytes_eq(key, "pack_format") {
            if !dp_parse_i32(src, i, num_val, next_i) { return false; }
            out.pack_format = num_val; i = next_i;
        } else if bytes_eq(key, "min_format") {
            if !dp_parse_format_ver(src, i, num_val, next_i) { return false; }
            out.min_format = num_val; i = next_i;
        } else if bytes_eq(key, "max_format") {
            if !dp_parse_format_ver(src, i, num_val, next_i) { return false; }
            out.max_format = num_val; i = next_i;
        } else if bytes_eq(key, "supported_formats") {
            if !dp_parse_supported(src, i, out, next_i) { return false; }
            i = next_i;
        } else if bytes_eq(key, "description") && i < n && src[i] == 34 {
            var desc: u8[..128] = "";
            if !dp_parse_json_str(src, i, desc, next_i) { return false; }
            copy_ext_128(out.description, desc);
            i = next_i;
        } else {
            if !dp_skip_json_val_checked(src, i, next_i) { return false; }
            i = next_i;
        }
        i = dp_skip_ws(src, i);
        if i < n && src[i] == 44 {
            i = dp_skip_ws(src, i + 1);
            if i >= n || src[i] == 125 { return false; }
        } else if i >= n || src[i] != 125 {
            return false;
        }
    }
    return false;
}

fn parse_pack_mcmeta(json_text: const u8[:], out: DataPackMeta&) -> bool {
    out.pack_format = 0;
    out.min_format = 0;
    out.max_format = 0;
    out.description.clear();
    out.valid = false;

    let n: i64 = json_text.len;
    var i: i64 = dp_skip_ws(json_text, 0);
    if i >= n || json_text[i] != 123 { return false; }
    i += 1;
    var found_pack: bool = false;
    var closed:     bool = false;
    while i < n {
        i = dp_skip_ws(json_text, i);
        if i >= n { return false; }
        if json_text[i] == 125 {
            i += 1;
            closed = true;
            break;
        }
        var key:    u8[..128] = "";
        var next_i: i64       = i;
        if !dp_parse_json_str(json_text, i, key, next_i) { return false; }
        i = dp_skip_ws(json_text, next_i);
        if i >= n || json_text[i] != 58 { return false; }
        i = dp_skip_ws(json_text, i + 1);
        if bytes_eq(key, "pack") {
            if !dp_parse_pack_obj(json_text, i, out) { return false; }
            found_pack = true;
        }
        var skip_next: i64 = i;
        if !dp_skip_json_val_checked(json_text, i, skip_next) { return false; }
        i = dp_skip_ws(json_text, skip_next);
        if i < n && json_text[i] == 44 {
            i = dp_skip_ws(json_text, i + 1);
            if i >= n || json_text[i] == 125 { return false; }
        } else if i >= n || json_text[i] != 125 {
            return false;
        }
    }
    if !closed || !found_pack { return false; }
    i = dp_skip_ws(json_text, i);
    if i != n { return false; }
    let exact_ok: bool = out.pack_format == DATAPACK_FORMAT_26_3;
    let range_ok: bool = out.min_format > 0 && out.max_format >= out.min_format
        && DATAPACK_FORMAT_26_3 >= out.min_format && DATAPACK_FORMAT_26_3 <= out.max_format;
    out.valid = exact_ok || range_ok;
    return out.valid;
}

fn parse_mcfunction(text: const u8[:], out: McFunctionScript&) -> u16 {
    out.lines.clear();
    out.line_count = 0;
    out.truncated = false;

    let n: i64 = text.len;
    var pos: i64 = 0;
    while pos < n {
        var end: i64 = pos;
        while end < n && text[end] != 10 { end += 1; }
        var s: i64 = pos;
        var e: i64 = end;
        while s < e && (text[s] == 32 || text[s] == 9 || text[s] == 13) { s += 1; }
        while e > s && (text[e - 1] == 32 || text[e - 1] == 9 || text[e - 1] == 13) { e -= 1; }
        pos = end + 1;
        if s >= e || text[s] == 35 { continue; }
        if text[s] == 47 {
            s += 1;
            if s >= e { continue; }
        }
        var ok: bool = true;
        var k:  i64  = s;
        while k < e {
            if text[k] < 32 { ok = false; break; }
            k += 1;
        }
        if !ok { continue; }
        if e - s > MAX_MCFUNC_LINE_LEN { out.truncated = true; continue; }
        if out.lines.len >= MAX_MCFUNC_LINES { out.truncated = true; continue; }
        var line: McFunctionLine = McFunctionLine {};
        copy_ext_128(line.text, text[s..e]);
        out.lines.push(line);
    }
    out.line_count = out.lines.len as u16;
    return out.line_count;
}

fn dp_has_prefix(s: const u8[:], p: const u8[:]) -> bool {
    return s.len >= p.len && bytes_eq(s[0..p.len], p);
}

fn dp_has_suffix(s: const u8[:], suf: const u8[:]) -> bool {
    return s.len >= suf.len && bytes_eq(s[s.len - suf.len..s.len], suf);
}

fn dp_has_traversal(s: const u8[:]) -> bool {
    let n: i64 = s.len;
    var i: i64 = 0;
    while i < n {
        if s[i] == 92 || (i + 1 < n && s[i] == 46 && s[i + 1] == 46) { return true; }
        i += 1;
    }
    return false;
}

fn register_datapack_entry(reg: ContentRegistry&, owner_idx: u16, rel_path: const u8[:]) -> i32 {
    let n: i64 = rel_path.len;
    if n < 8 || rel_path[0] == 47 || dp_has_traversal(rel_path) || !dp_has_prefix(rel_path, "data/") {
        return REG_ERR_INVALID_ARG;
    }
    var ns_end: i64 = 5;
    while ns_end < n && rel_path[ns_end] != 47 { ns_end += 1; }
    if ns_end <= 5 || ns_end + 1 >= n { return REG_ERR_INVALID_ARG; }

    let cat_start: i64 = ns_end + 1;
    var cat_end: i64 = cat_start;
    while cat_end < n && rel_path[cat_end] != 47 { cat_end += 1; }
    if cat_end <= cat_start || cat_end + 1 >= n { return REG_ERR_INVALID_ARG; }

    let ns:   const u8[:] = rel_path[5..ns_end];
    let cat:  const u8[:] = rel_path[cat_start..cat_end];
    let rest: const u8[:] = rel_path[cat_end + 1..n];

    var kind:    u8  = 255;
    var ext_len: i64 = 0;
    if bytes_eq(cat, "recipes") || bytes_eq(cat, "recipe") {
        if !dp_has_suffix(rest, ".json") { return REG_ERR_INVALID_ARG; }
        kind = CONTENT_RECIPE; ext_len = 5;
    } else if bytes_eq(cat, "loot_table") {
        if !dp_has_suffix(rest, ".json") { return REG_ERR_INVALID_ARG; }
        kind = CONTENT_LOOT_TABLE; ext_len = 5;
    } else if bytes_eq(cat, "function") {
        if !dp_has_suffix(rest, ".mcfunction") { return REG_ERR_INVALID_ARG; }
        kind = CONTENT_COMMAND; ext_len = 11;
    } else {
        return REG_ERR_INVALID_ARG;
    }

    if rest.len <= ext_len { return REG_ERR_INVALID_ARG; }
    let key: const u8[:] = rest[0..rest.len - ext_len];
    if key.len == 0 || key[0] == 47 || key[key.len - 1] == 47 { return REG_ERR_INVALID_ARG; }
    return register_content(reg, owner_idx, kind, ns, key);
}

// ==================== Custom Multi-Dimension Registry ====================

const MAX_CUSTOM_DIM_TYPES:    i64 = 64;
const MAX_CUSTOM_DIMENSIONS:   i64 = 64;
const MAX_CUSTOM_PORTAL_EDGES: i64 = 64;
const CUSTOM_DIM_ID_BASE:      i32 = 100;
const DP_MAX_DIM_FILE_BYTES:   i64 = 65536;

const PROXY_DIM_OVERWORLD: i32 = 0;
const PROXY_DIM_NETHER:    i32 = -1;
const PROXY_DIM_END:       i32 = 1;

struct CustomDimensionType {
    id:                         u8[..128] = "",
    min_y:                      i32       = 0,
    height:                     i32       = 256,
    logical_height:             i32       = 256,
    has_skylight:               bool      = true,
    has_ceiling:                bool      = false,
    ultrawarm:                  bool      = false,
    natural:                    bool      = true,
    coordinate_scale:           f64       = 1.0,
    ambient_light:              f32       = 0.0,
    fixed_time:                 i64       = 0,
    has_fixed_time:             bool      = false,
    effects:                    u8[..64]  = "",
    timelines_default:          u8[..64]  = "",
    timelines_fallback_applied: bool      = false,
}

struct CustomDimensionEntry {
    id:                u8[..128] = "",
    dim_type_id:       u8[..128] = "",
    numeric_id:        i32       = 0,
    vanilla_proxy_dim: i32       = PROXY_DIM_OVERWORLD,
}

struct CustomPortalEdge {
    src_dim:      u8[..128] = "",
    dst_dim:      u8[..128] = "",
    frame_block:  u8[..64]  = "",
    igniter_item: u8[..64]  = "",
    spawn_x:      f64       = 0.0,
    spawn_y:      f64       = 64.0,
    spawn_z:      f64       = 0.0,
}

struct CustomDimensionRegistry {
    dim_types:       CustomDimensionType[..64]  = [],
    dimensions:      CustomDimensionEntry[..64] = [],
    portal_edges:    CustomPortalEdge[..64]     = [],
    next_numeric_id: i32                        = CUSTOM_DIM_ID_BASE,
}

struct DpScanName {
    text: u8[..64] = "",
}

fn dp_is_finite(v: f64) -> bool { return v == v && (v - v) == 0.0; }

fn dp_is_json_delim(b: u8) -> bool { return dp_is_ws(b) || b == 44 || b == 125 || b == 93; }

fn dp_parse_bool(src: const u8[:], pos: i64, out_val: bool&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    let i: i64 = dp_skip_ws(src, pos);
    if i + 4 <= n && bytes_eq(src[i..i + 4], "true") && (i + 4 == n || dp_is_json_delim(src[i + 4])) {
        out_val = true; out_next = i + 4; return true;
    }
    if i + 5 <= n && bytes_eq(src[i..i + 5], "false") && (i + 5 == n || dp_is_json_delim(src[i + 5])) {
        out_val = false; out_next = i + 5; return true;
    }
    return false;
}

fn dp_parse_i64(src: const u8[:], pos: i64, out_val: i64&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i:   i64  = dp_skip_ws(src, pos);
    var neg: bool = false;
    if i < n && src[i] == 45 { neg = true; i += 1; }
    if i >= n || src[i] < 48 || src[i] > 57 { return false; }
    var acc: i64 = 0;
    while i < n && src[i] >= 48 && src[i] <= 57 {
        let digit: i64 = src[i] - 48;
        if acc > (9223372036854775807 - digit) / 10 { return false; }
        acc = acc * 10 + digit;
        i += 1;
    }
    out_val = if neg { -acc } else { acc };
    out_next = i;
    return true;
}

fn dp_parse_f64(src: const u8[:], pos: i64, out_val: f64&, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i:   i64  = dp_skip_ws(src, pos);
    var neg: bool = false;
    if i < n && src[i] == 45 { neg = true; i += 1; }
    var int_part: f64 = 0.0;
    var digits:   i32 = 0;
    while i < n && src[i] >= 48 && src[i] <= 57 {
        int_part = int_part * 10.0 + (src[i] - 48);
        if !dp_is_finite(int_part) { return false; }
        digits += 1; i += 1;
    }
    var frac_part:   f64 = 0.0;
    var frac_scale:  f64 = 1.0;
    var frac_digits: i32 = 0;
    if i < n && src[i] == 46 {
        i += 1;
        let fstart = i;
        while i < n && src[i] >= 48 && src[i] <= 57 {
            if frac_digits < 15 {
                frac_part = frac_part * 10.0 + (src[i] - 48);
                frac_scale *= 10.0;
                frac_digits += 1;
            }
            digits += 1; i += 1;
        }
        if i == fstart { return false; }
    }
    if digits == 0 { return false; }
    var val: f64 = int_part + frac_part / frac_scale;
    if i < n && (src[i] == 101 || src[i] == 69) {
        i += 1;
        var eneg: bool = false;
        if i < n && src[i] == 45 { eneg = true; i += 1; } else if i < n && src[i] == 43 { i += 1; }
        let estart = i;
        var exp_val: i32 = 0;
        while i < n && src[i] >= 48 && src[i] <= 57 {
            if exp_val < 400 { exp_val = exp_val * 10 + (src[i] - 48); }
            i += 1;
        }
        if i == estart { return false; }
        if !eneg && exp_val > 308 { if val != 0.0 { return false; } }
        else if eneg && exp_val > 324 { val = 0.0; }
        else {
            var k: i32 = 0;
            while k < exp_val { val = if eneg { val / 10.0 } else { val * 10.0 }; k += 1; }
        }
    }
    if !dp_is_finite(val) { return false; }
    out_val = if neg { -val } else { val };
    out_next = i;
    return true;
}

fn dp_obj_advance_sep(src: const u8[:], pos: i64, out_next: i64&) -> bool {
    let n: i64 = src.len;
    var i = dp_skip_ws(src, pos);
    if i < n && src[i] == 44 {
        i = dp_skip_ws(src, i + 1);
        if i >= n || src[i] == 125 { return false; }
        out_next = i;
        return true;
    }
    if i < n && src[i] == 125 { out_next = i; return true; }
    return false;
}

fn dp_bytes_lt(a: const u8[:], b: const u8[:]) -> bool {
    let lim = if a.len < b.len { a.len } else { b.len };
    for i in lim { if a[i] != b[i] { return a[i] < b[i]; } }
    return a.len < b.len;
}

fn dp_sort_scan_names(names: DpScanName[..64]&) {
    var i: i64 = 1;
    while i < names.len {
        let cur = names[i];
        var j: i64 = i - 1;
        while j >= 0 && dp_bytes_lt(cur.text, names[j].text) { names[j + 1] = names[j]; j -= 1; }
        names[j + 1] = cur;
        i += 1;
    }
}

fn reset_custom_dimension_registry(reg: CustomDimensionRegistry&) {
    reg.dim_types.clear(); reg.dimensions.clear(); reg.portal_edges.clear();
    reg.next_numeric_id = CUSTOM_DIM_ID_BASE;
}

fn find_custom_dim_type(reg: const CustomDimensionRegistry&, id: const u8[:]) -> i64 {
    for i in reg.dim_types.len { if bytes_eq(reg.dim_types[i].id, id) { return i; } }
    return -1;
}

fn find_custom_dimension(reg: const CustomDimensionRegistry&, id: const u8[:]) -> i64 {
    for i in reg.dimensions.len { if bytes_eq(reg.dimensions[i].id, id) { return i; } }
    return -1;
}

fn find_custom_dimension_by_numeric_id(reg: const CustomDimensionRegistry&, numeric_id: i32) -> i64 {
    for i in reg.dimensions.len { if reg.dimensions[i].numeric_id == numeric_id { return i; } }
    return -1;
}

fn infer_vanilla_proxy_dim(dt: const CustomDimensionType&) -> i32 {
    if bytes_eq(dt.effects, "minecraft:the_end") || bytes_eq(dt.timelines_default, "#minecraft:in_end") { return PROXY_DIM_END; }
    if dt.has_ceiling && !dt.has_skylight { return PROXY_DIM_NETHER; }
    if !dt.has_skylight { return PROXY_DIM_END; }
    return PROXY_DIM_OVERWORLD;
}

// Parses a Java 26.3 `dimension_type/*.json` object with deterministic `timelines` fallback
// when the datapack omits `"timelines"` (common when `has_fixed_time: true`).
fn parse_dimension_type_json(id: const u8[:], json_text: const u8[:], out: CustomDimensionType&) -> bool {
    out = CustomDimensionType {};
    if id.len == 0 || id.len > 128 { return false; }
    copy_ext_128(out.id, id);
    let n: i64 = json_text.len;
    var i: i64 = dp_skip_ws(json_text, 0);
    if i >= n || json_text[i] != 123 { return false; }
    i += 1;

    var closed:        bool     = false;
    var has_logical_h: bool     = false;
    var has_effects:   bool     = false;
    var has_timelines: bool     = false;
    var skybox:        u8[..64] = "";

    while i < n {
        i = dp_skip_ws(json_text, i);
        if i >= n { return false; }
        if json_text[i] == 125 { i += 1; closed = true; break; }
        var key:    u8[..128] = "";
        var next_i: i64       = i;
        if !dp_parse_json_str(json_text, i, key, next_i) { return false; }
        i = dp_skip_ws(json_text, next_i);
        if i >= n || json_text[i] != 58 { return false; }
        i = dp_skip_ws(json_text, i + 1);
        var fv: f64       = 0.0;
        var sv: u8[..128] = "";
        if bytes_eq(key, "min_y") {
            if !dp_parse_i32(json_text, i, out.min_y, next_i) { return false; }
        } else if bytes_eq(key, "height") {
            if !dp_parse_i32(json_text, i, out.height, next_i) { return false; }
        } else if bytes_eq(key, "logical_height") {
            if !dp_parse_i32(json_text, i, out.logical_height, next_i) { return false; }
            has_logical_h = true;
        } else if bytes_eq(key, "has_skylight") {
            if !dp_parse_bool(json_text, i, out.has_skylight, next_i) { return false; }
        } else if bytes_eq(key, "has_ceiling") {
            if !dp_parse_bool(json_text, i, out.has_ceiling, next_i) { return false; }
        } else if bytes_eq(key, "ultrawarm") {
            if !dp_parse_bool(json_text, i, out.ultrawarm, next_i) { return false; }
        } else if bytes_eq(key, "natural") {
            if !dp_parse_bool(json_text, i, out.natural, next_i) { return false; }
        } else if bytes_eq(key, "coordinate_scale") {
            if !dp_parse_f64(json_text, i, fv, next_i) || fv <= 0.0 { return false; }
            out.coordinate_scale = fv;
        } else if bytes_eq(key, "ambient_light") {
            if !dp_parse_f64(json_text, i, fv, next_i) || fv < -1000.0 || fv > 1000.0 { return false; }
            out.ambient_light = fv as f32;
        } else if bytes_eq(key, "fixed_time") {
            if !dp_parse_i64(json_text, i, out.fixed_time, next_i) { return false; }
            out.has_fixed_time = true;
        } else if bytes_eq(key, "has_fixed_time") {
            if !dp_parse_bool(json_text, i, out.has_fixed_time, next_i) { return false; }
        } else if bytes_eq(key, "effects") {
            if !dp_parse_json_str(json_text, i, sv, next_i) { return false; }
            copy_ext_64(out.effects, sv); has_effects = out.effects.len > 0;
        } else if bytes_eq(key, "skybox") {
            if !dp_parse_json_str(json_text, i, sv, next_i) { return false; }
            copy_ext_64(skybox, sv);
        } else if bytes_eq(key, "timelines") {
            if i < n && json_text[i] == 34 {
                if !dp_parse_json_str(json_text, i, sv, next_i) { return false; }
                copy_ext_64(out.timelines_default, sv); has_timelines = out.timelines_default.len > 0;
            } else if i < n && json_text[i] == 91 {
                let first_i = dp_skip_ws(json_text, i + 1);
                var elem_next: i64 = first_i;
                if first_i < n && json_text[first_i] == 34 && dp_parse_json_str(json_text, first_i, sv, elem_next) {
                    copy_ext_64(out.timelines_default, sv); has_timelines = out.timelines_default.len > 0;
                }
                if !dp_skip_json_val_checked(json_text, i, next_i) { return false; }
            } else { return false; }
        } else if !dp_skip_json_val_checked(json_text, i, next_i) { return false; }
        if !dp_obj_advance_sep(json_text, next_i, i) { return false; }
    }
    if !closed || dp_skip_ws(json_text, i) != n { return false; }
    if !has_logical_h { out.logical_height = out.height; }
    if out.height <= 0 || out.logical_height < 0 || out.logical_height > out.height { return false; }
    if !has_effects {
        let def_eff = if bytes_eq(skybox, "end") { "minecraft:the_end" } else if bytes_eq(skybox, "none") { "minecraft:the_nether" } else { "minecraft:overworld" };
        copy_ext_64(out.effects, def_eff);
    }
    if !has_timelines {
        out.timelines_fallback_applied = true;
        let def_tl = if bytes_eq(out.effects, "minecraft:the_end") || bytes_eq(skybox, "end") {
            "#minecraft:in_end"
        } else if bytes_eq(out.effects, "minecraft:the_nether") || bytes_eq(skybox, "none") || (out.has_ceiling && !out.has_skylight) {
            "#minecraft:in_nether"
        } else { "#minecraft:in_overworld" };
        copy_ext_64(out.timelines_default, def_tl);
    }
    return true;
}

// Parses a Java 26.3 `dimension/*.json` object and extracts its referenced `type` identifier.
fn parse_dimension_json(id: const u8[:], json_text: const u8[:], out: CustomDimensionEntry&) -> bool {
    out = CustomDimensionEntry {};
    if id.len == 0 || id.len > 128 { return false; }
    copy_ext_128(out.id, id);
    let n: i64 = json_text.len;
    var i: i64 = dp_skip_ws(json_text, 0);
    if i >= n || json_text[i] != 123 { return false; }
    i += 1;
    var closed:   bool = false;
    var has_type: bool = false;
    while i < n {
        i = dp_skip_ws(json_text, i);
        if i >= n { return false; }
        if json_text[i] == 125 { i += 1; closed = true; break; }
        var key:    u8[..128] = "";
        var next_i: i64       = i;
        if !dp_parse_json_str(json_text, i, key, next_i) { return false; }
        i = dp_skip_ws(json_text, next_i);
        if i >= n || json_text[i] != 58 { return false; }
        i = dp_skip_ws(json_text, i + 1);
        if bytes_eq(key, "type") {
            var tv: u8[..128] = "";
            if !dp_parse_json_str(json_text, i, tv, next_i) || tv.len == 0 { return false; }
            copy_ext_128(out.dim_type_id, tv); has_type = true;
        } else if !dp_skip_json_val_checked(json_text, i, next_i) { return false; }
        if !dp_obj_advance_sep(json_text, next_i, i) { return false; }
    }
    return closed && has_type && dp_skip_ws(json_text, i) == n;
}

fn register_custom_dim_type(reg: CustomDimensionRegistry&, dt: const CustomDimensionType&) -> i32 {
    if dt.id.len == 0 || dt.height <= 0 || dt.logical_height < 0 || dt.logical_height > dt.height { return REG_ERR_INVALID_ARG; }
    if find_custom_dim_type(reg, dt.id) >= 0 { return REG_ERR_DUPLICATE; }
    if reg.dim_types.len >= MAX_CUSTOM_DIM_TYPES { return REG_ERR_FULL; }
    let idx = reg.dim_types.len as i32;
    reg.dim_types.push(dt);
    return idx;
}

fn register_custom_dimension(reg: CustomDimensionRegistry&, id: const u8[:], dim_type_id: const u8[:], vanilla_proxy_dim: i32) -> i32 {
    if id.len == 0 || id.len > 128 || dim_type_id.len == 0 || dim_type_id.len > 128 { return REG_ERR_INVALID_ARG; }
    if vanilla_proxy_dim != PROXY_DIM_OVERWORLD && vanilla_proxy_dim != PROXY_DIM_NETHER && vanilla_proxy_dim != PROXY_DIM_END {
        return REG_ERR_INVALID_ARG;
    }
    if find_custom_dimension(reg, id) >= 0 { return REG_ERR_DUPLICATE; }
    if reg.dimensions.len >= MAX_CUSTOM_DIMENSIONS { return REG_ERR_FULL; }
    if reg.next_numeric_id < CUSTOM_DIM_ID_BASE { reg.next_numeric_id = CUSTOM_DIM_ID_BASE; }
    let assigned_id = reg.next_numeric_id;
    reg.next_numeric_id += 1;
    var entry = CustomDimensionEntry {};
    copy_ext_128(entry.id, id); copy_ext_128(entry.dim_type_id, dim_type_id);
    entry.numeric_id = assigned_id; entry.vanilla_proxy_dim = vanilla_proxy_dim;
    reg.dimensions.push(entry);
    return assigned_id;
}

fn register_custom_portal_edge(reg: CustomDimensionRegistry&, edge: const CustomPortalEdge&) -> i32 {
    if edge.src_dim.len == 0 || edge.dst_dim.len == 0 { return REG_ERR_INVALID_ARG; }
    if !dp_is_finite(edge.spawn_x) || !dp_is_finite(edge.spawn_y) || !dp_is_finite(edge.spawn_z) { return REG_ERR_INVALID_ARG; }
    if reg.portal_edges.len >= MAX_CUSTOM_PORTAL_EDGES { return REG_ERR_FULL; }
    let idx = reg.portal_edges.len as i32;
    reg.portal_edges.push(edge);
    return idx;
}

fn find_custom_portal_edge(reg: const CustomDimensionRegistry&, src_dim: const u8[:], frame_block: const u8[:], igniter_item: const u8[:]) -> i64 {
    for i in reg.portal_edges.len {
        if bytes_eq(reg.portal_edges[i].src_dim, src_dim)
            && bytes_eq(reg.portal_edges[i].frame_block, frame_block)
            && bytes_eq(reg.portal_edges[i].igniter_item, igniter_item) { return i; }
    }
    return -1;
}

fn dp_valid_entry_name(name: const u8[:], ns_only: bool) -> bool {
    if name.len == 0 || name.len > 64 || dp_has_traversal(name) || bytes_eq(name, ".") || bytes_eq(name, "..") { return false; }
    for i in name.len {
        let c = name[i];
        if c == 47 || c == 92 || (ns_only && !is_valid_ns_char(c)) { return false; }
    }
    return true;
}

fn dp_collect_dir_names(dir_path: const u8[:], want_dirs: bool, suffix: const u8[:], ns_only: bool, listing: u8[>..]&, full_buf: u8[>..]&, out_names: DpScanName[..64]&) {
    out_names.clear(); listing.clear();
    if !is_dir(dir_path) || !list_dir(dir_path, listing) { return; }
    var start: i64 = 0;
    for i in listing.len + 1 {
        if i == listing.len || listing[i] == 10 {
            var end = i;
            if end > start && listing[end - 1] == 13 { end -= 1; }
            if end > start && out_names.len < 64 {
                let name = listing[start..end];
                if dp_valid_entry_name(name, ns_only) && (suffix.len == 0 || (name.len > suffix.len && dp_has_suffix(name, suffix))) {
                    full_buf.clear();
                    format(full_buf, dir_path, "/", name);
                    if is_dir(full_buf) == want_dirs {
                        var item = DpScanName {};
                        copy_ext_64(item.text, name);
                        out_names.push(item);
                    }
                }
            }
            start = i + 1;
        }
    }
    dp_sort_scan_names(out_names);
}

// Walks `<pack_root>/data/<ns>/dimension_type/*.json` and `<pack_root>/data/<ns>/dimension/*.json`,
// loading bounded custom dimension definitions into `reg` in deterministic lexicographical order.
// Returns total entries newly registered (`dim_types + dimensions`), or `REG_ERR_INVALID_ARG` if missing.
fn scan_datapack_dimensions_dir(pack_root: const u8[:], reg: CustomDimensionRegistry&) -> i32 {
    var root_len = pack_root.len;
    while root_len > 0 && (pack_root[root_len - 1] == 47 || pack_root[root_len - 1] == 92) { root_len -= 1; }
    if root_len == 0 { return REG_ERR_INVALID_ARG; }
    var data_dir: u8[>..] = [];
    format(data_dir, pack_root[0..root_len], "/data");
    if !is_dir(data_dir) { return REG_ERR_INVALID_ARG; }

    var listing:    u8[>..]          = [];
    var path_buf:   u8[>..]          = [];
    var sub_dir:    u8[>..]          = [];
    var file_buf:   u8[>..]          = [];
    var probe:      u8[>..]          = [];
    var id_buf:     u8[>..]          = [];
    var namespaces: DpScanName[..64] = [];
    var files:      DpScanName[..64] = [];
    dp_collect_dir_names(data_dir, true, "", true, listing, path_buf, namespaces);

    var added: i32 = 0;
    // Pass 0: `dimension_type/*.json` across all namespaces; Pass 1: `dimension/*.json` with proxy inference.
    for pass in 2 {
        let cat = if pass == 0 { "/dimension_type" } else { "/dimension" };
        for ni in namespaces.len {
            sub_dir.clear();
            format(sub_dir, data_dir, "/", namespaces[ni].text, cat);
            dp_collect_dir_names(sub_dir, false, ".json", false, listing, path_buf, files);
            for fi in files.len {
                let fname = files[fi].text;
                let stem = fname[0..fname.len - 5];
                if namespaces[ni].text.len + 1 + stem.len > 128 { continue; }
                path_buf.clear();
                format(path_buf, sub_dir, "/", fname);
                file_buf.clear(); probe.clear();
                if read_file(path_buf, DP_MAX_DIM_FILE_BYTES, 1, probe) > 0 { continue; }
                let nread = read_file(path_buf, 0, DP_MAX_DIM_FILE_BYTES, file_buf);
                if nread <= 0 || file_buf.len == 0 || file_buf.len > DP_MAX_DIM_FILE_BYTES { continue; }
                id_buf.clear();
                format(id_buf, namespaces[ni].text, ":", stem);
                if pass == 0 {
                    var dt = CustomDimensionType {};
                    if parse_dimension_type_json(id_buf, file_buf, dt) && register_custom_dim_type(reg, dt) >= 0 { added += 1; }
                } else {
                    var dim = CustomDimensionEntry {};
                    if !parse_dimension_json(id_buf, file_buf, dim) { continue; }
                    let dt_idx = find_custom_dim_type(reg, dim.dim_type_id);
                    let proxy = if dt_idx >= 0 { infer_vanilla_proxy_dim(reg.dim_types[dt_idx]) } else { PROXY_DIM_OVERWORLD };
                    if register_custom_dimension(reg, dim.id, dim.dim_type_id, proxy) >= CUSTOM_DIM_ID_BASE { added += 1; }
                }
            }
        }
    }
    return added;
}
