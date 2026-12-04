// Java 26.3 Data Pack parser, mcfunction loader, and content registry mapper.
// Zero-heap, fixed-capacity, panic-free.

namespace plugin;

import std;
import plugin.types;
import plugin.registry;

const DATAPACK_FORMAT_26_3: i32 = 121;
const MAX_MCFUNC_LINES:     i64 = 64;
const MAX_MCFUNC_LINE_LEN:  i64 = 128;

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
    var acc: i64 = 0;
    while i < n && src[i] >= 48 && src[i] <= 57 {
        if acc < 200000000 { acc = acc * 10 + (src[i] - 48); }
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

fn dp_skip_json_val(src: const u8[:], pos: i64) -> i64 {
    let n: i64 = src.len;
    var i: i64 = dp_skip_ws(src, pos);
    if i >= n { return n; }
    if src[i] == 34 {
        var dummy:  u8[..128] = "";
        var next_i: i64       = i;
        if dp_parse_json_str(src, i, dummy, next_i) { return next_i; }
        return n;
    }
    if src[i] == 123 || src[i] == 91 {
        var depth:  i32  = 0;
        var in_str: bool = false;
        while i < n {
            let c: u8 = src[i];
            if in_str {
                if c == 92 { i += 2; continue; }
                if c == 34 { in_str = false; }
            } else if c == 34 {
                in_str = true;
            } else if c == 123 || c == 91 {
                depth += 1;
            } else if c == 125 || c == 93 {
                depth -= 1;
                if depth == 0 { return i + 1; }
            }
            i += 1;
        }
        return n;
    }
    while i < n && src[i] != 44 && src[i] != 125 && src[i] != 93 && !dp_is_ws(src[i]) { i += 1; }
    return i;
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
        if i < n && src[i] == 44 && dp_parse_i32(src, i + 1, hi, next_i) {
            out.min_format = lo; out.max_format = hi; i = dp_skip_ws(src, next_i);
        } else {
            out.min_format = lo; out.max_format = lo;
        }
        while i < n && src[i] != 93 { i += 1; }
        if i < n { i += 1; }
        out_next = i;
        return true;
    }
    if src[i] == 123 {
        i += 1;
        while i < n {
            i = dp_skip_ws(src, i);
            if i >= n || src[i] == 125 { if i < n { i += 1; } out_next = i; return true; }
            var key: u8[..128] = "";
            if !dp_parse_json_str(src, i, key, next_i) { out_next = dp_skip_json_val(src, pos); return false; }
            i = dp_skip_ws(src, next_i);
            if i >= n || src[i] != 58 { out_next = dp_skip_json_val(src, pos); return false; }
            i = dp_skip_ws(src, i + 1);
            if bytes_eq(key, "min_inclusive") && dp_parse_i32(src, i, lo, next_i) {
                out.min_format = lo; i = next_i;
            } else if bytes_eq(key, "max_inclusive") && dp_parse_i32(src, i, hi, next_i) {
                out.max_format = hi; i = next_i;
            } else {
                i = dp_skip_json_val(src, i);
            }
            i = dp_skip_ws(src, i);
            if i < n && src[i] == 44 { i += 1; }
        }
        out_next = n;
        return true;
    }
    if dp_parse_i32(src, i, lo, next_i) {
        out.min_format = lo; out.max_format = lo; out_next = next_i; return true;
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
        if bytes_eq(key, "pack_format") && dp_parse_i32(src, i, num_val, next_i) {
            out.pack_format = num_val; i = next_i;
        } else if bytes_eq(key, "min_format") && dp_parse_i32(src, i, num_val, next_i) {
            out.min_format = num_val; i = next_i;
        } else if bytes_eq(key, "max_format") && dp_parse_i32(src, i, num_val, next_i) {
            out.max_format = num_val; i = next_i;
        } else if bytes_eq(key, "supported_formats") {
            let _ok: bool = dp_parse_supported(src, i, out, next_i);
            i = next_i;
        } else if bytes_eq(key, "description") && i < n && src[i] == 34 {
            var desc: u8[..128] = "";
            if !dp_parse_json_str(src, i, desc, next_i) { return false; }
            copy_ext_128(out.description, desc);
            i = next_i;
        } else {
            i = dp_skip_json_val(src, i);
        }
        i = dp_skip_ws(src, i);
        if i < n && src[i] == 44 { i += 1; }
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
    while i < n {
        i = dp_skip_ws(json_text, i);
        if i >= n || json_text[i] == 125 { break; }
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
        i = dp_skip_ws(json_text, dp_skip_json_val(json_text, i));
        if i < n && json_text[i] == 44 { i += 1; }
    }
    if !found_pack { return false; }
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
        if out.lines.len >= MAX_MCFUNC_LINES { out.truncated = true; continue; }
        var line:     McFunctionLine = McFunctionLine {};
        var copy_end: i64            = e;
        if copy_end - s > MAX_MCFUNC_LINE_LEN { copy_end = s + MAX_MCFUNC_LINE_LEN; }
        copy_ext_128(line.text, text[s..copy_end]);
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
