// Native zero-heap Bedrock Behavior/Resource Pack Add-on engine foundation.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package only (`std` + intra-package `plugin.registry`);
//   zero imports from other `src/` packages.
// - Zero heap allocation: all manifest strings and parser state live in fixed-capacity storage.
// - `parse_bedrock_manifest_json` resets `out`, enforces bounded JSON nesting depth, and sets
//   `out.valid` iff format_version (1..2), header name/uuid, and at least one module are valid.
// - `validate_bedrock_addon_pair` verifies distinct pack UUIDs, BP/RP module roles, and an
//   ASCII case-insensitive UUID dependency link between the Behavior Pack and Resource Pack.
// - `register_bedrock_addon_content` splits `ns:key` and delegates to `register_content`.
namespace plugin;

import std;
import plugin.registry;

const BA_MAX_JSON_DEPTH: i32 = 16;
const BA_MAX_DEPS:       i64 = 16;
const BA_UUID_MAX_LEN:   i64 = 40;

struct BedrockAddonManifest {
    format_version:       i32            = 0,
    name:                 u8[..64]       = "",
    uuid:                 u8[..40]       = "",
    version_major:        u16            = 0,
    version_minor:        u16            = 0,
    version_patch:        u16            = 0,
    has_data_module:      bool           = false,
    has_resources_module: bool           = false,
    has_script_module:    bool           = false,
    script_entry:         u8[..128]      = "",
    dep_uuid:             u8[..40]       = "",
    dep_uuids:            u8[..40][..16] = [],
    has_dep:              bool           = false,
    valid:                bool           = false,
}

fn ba_is_ws(b: u8) -> bool {
    return b == 32 || b == 9 || b == 10 || b == 13;
}

fn ba_skip_ws(src: const u8[:], pos: i64&) {
    while pos < src.len && ba_is_ws(src[pos]) { pos++; }
}

fn ba_hex_val(c: u8) -> i32 {
    if c >= 48 && c <= 57 { let v: i32 = c - 48; return v; }
    if c >= 65 && c <= 70 { let v: i32 = c - 55; return v; }
    if c >= 97 && c <= 102 { let v: i32 = c - 87; return v; }
    return -1;
}

fn ba_is_valid_uuid(s: const u8[:]) -> bool {
    if s.len != 36 { return false; }
    for i in s.len {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if s[i] != 45 { return false; }
        } else if ba_hex_val(s[i]) < 0 {
            return false;
        }
    }
    return true;
}

fn ba_push_str_byte(dst: u8[..128]&, b: u8, max_len: i64, reject_overlong: bool) -> bool {
    if dst.len >= max_len || dst.len >= 128 {
        return !reject_overlong;
    }
    dst.push(b);
    return true;
}

fn ba_parse_hex4(src: const u8[:], pos: i64&, out_cp: i32&) -> bool {
    if pos + 4 > src.len { return false; }
    var acc: i32 = 0;
    for i in 4 {
        let d = ba_hex_val(src[pos + i]);
        if d < 0 { return false; }
        acc = (acc << 4) | d;
    }
    pos += 4;
    out_cp = acc;
    return true;
}

fn ba_push_utf8(dst: u8[..128]&, cp: i32, max_len: i64, reject_overlong: bool) -> bool {
    if cp <= 0x7F {
        return ba_push_str_byte(dst, cp as u8, max_len, reject_overlong);
    }
    if cp <= 0x7FF {
        if !ba_push_str_byte(dst, (0xC0 | (cp >> 6)) as u8, max_len, reject_overlong) { return false; }
        return ba_push_str_byte(dst, (0x80 | (cp & 0x3F)) as u8, max_len, reject_overlong);
    }
    if cp <= 0xFFFF {
        if !ba_push_str_byte(dst, (0xE0 | (cp >> 12)) as u8, max_len, reject_overlong) { return false; }
        if !ba_push_str_byte(dst, (0x80 | ((cp >> 6) & 0x3F)) as u8, max_len, reject_overlong) { return false; }
        return ba_push_str_byte(dst, (0x80 | (cp & 0x3F)) as u8, max_len, reject_overlong);
    }
    if !ba_push_str_byte(dst, (0xF0 | (cp >> 18)) as u8, max_len, reject_overlong) { return false; }
    if !ba_push_str_byte(dst, (0x80 | ((cp >> 12) & 0x3F)) as u8, max_len, reject_overlong) { return false; }
    if !ba_push_str_byte(dst, (0x80 | ((cp >> 6) & 0x3F)) as u8, max_len, reject_overlong) { return false; }
    return ba_push_str_byte(dst, (0x80 | (cp & 0x3F)) as u8, max_len, reject_overlong);
}

fn ba_parse_str_ex(
    src:             const u8[:],
    pos:             i64&,
    dst:             u8[..128]&,
    max_len:         i64,
    reject_overlong: bool,
) -> bool {
    dst.clear();
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 34 { return false; }
    pos++;
    while pos < src.len {
        let ch = src[pos];
        if ch == 34 { pos++; return true; }
        if ch < 32 { return false; }
        if ch == 92 {
            pos++;
            if pos >= src.len { return false; }
            let esc = src[pos];
            pos++;
            if esc == 34 || esc == 92 || esc == 47 {
                if !ba_push_str_byte(dst, esc, max_len, reject_overlong) { return false; }
            } else if esc == 98 {
                if !ba_push_str_byte(dst, 8, max_len, reject_overlong) { return false; }
            } else if esc == 102 {
                if !ba_push_str_byte(dst, 12, max_len, reject_overlong) { return false; }
            } else if esc == 110 {
                if !ba_push_str_byte(dst, 10, max_len, reject_overlong) { return false; }
            } else if esc == 114 {
                if !ba_push_str_byte(dst, 13, max_len, reject_overlong) { return false; }
            } else if esc == 116 {
                if !ba_push_str_byte(dst, 9, max_len, reject_overlong) { return false; }
            } else if esc == 117 {
                var cp: i32 = 0;
                if !ba_parse_hex4(src, pos, cp) { return false; }
                if cp >= 0xDC00 && cp <= 0xDFFF { return false; }
                if cp >= 0xD800 && cp <= 0xDBFF {
                    if pos + 2 > src.len || src[pos] != 92 || src[pos + 1] != 117 { return false; }
                    pos += 2;
                    var lo: i32 = 0;
                    if !ba_parse_hex4(src, pos, lo) { return false; }
                    if lo < 0xDC00 || lo > 0xDFFF { return false; }
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                }
                if !ba_push_utf8(dst, cp, max_len, reject_overlong) { return false; }
            } else {
                return false;
            }
            continue;
        }
        if !ba_push_str_byte(dst, ch, max_len, reject_overlong) { return false; }
        pos++;
    }
    return false;
}

fn ba_parse_str(src: const u8[:], pos: i64&, dst: u8[..128]&) -> bool {
    return ba_parse_str_ex(src, pos, dst, 128, true);
}

fn ba_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn ba_copy_40(dst: u8[..40]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 40 { src.len } else { 40 };
    for i in n { dst.push(src[i]); }
}

fn ba_expect_colon(src: const u8[:], pos: i64&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 58 { return false; }
    pos++;
    return true;
}

fn ba_parse_int(src: const u8[:], pos: i64&, out_val: i32&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len { return false; }
    var neg = false;
    if src[pos] == 45 { neg = true; pos++; }
    if pos >= src.len || src[pos] < 48 || src[pos] > 57 { return false; }
    let limit: i64 = if neg { 2147483648 } else { 2147483647 };
    var val: i64 = 0;
    while pos < src.len && src[pos] >= 48 && src[pos] <= 57 {
        let digit: i64 = src[pos] - 48;
        if val > (limit - digit) / 10 { return false; }
        val = val * 10 + digit;
        pos++;
    }
    out_val = (if neg { -val } else { val }) as i32;
    return true;
}

fn plba_advance_comma(src: const u8[:], pos: i64&, close_ch: u8) -> i32 {
    ba_skip_ws(src, pos);
    if pos < src.len && src[pos] == 44 {
        pos++;
        ba_skip_ws(src, pos);
        if pos >= src.len || src[pos] == close_ch { return -1; }
        return 1;
    }
    return 0;
}

fn plba_is_safe_script_entry(path: const u8[:]) -> bool {
    if path.len == 0 || path[0] == 47 || path[0] == 92 || path[path.len - 1] == 47 { return false; }
    for i in path.len {
        let c = path[i];
        if c < 32 || c == 92 || c == 58 { return false; }
        if (c == 46 || c == 47) && i + 1 < path.len && path[i + 1] == c { return false; }
    }
    return true;
}

fn ba_skip_value(src: const u8[:], pos: i64&, depth: i32) -> bool {
    if depth > BA_MAX_JSON_DEPTH { return false; }
    ba_skip_ws(src, pos);
    if pos >= src.len { return false; }
    let first = src[pos];
    if first == 34 {
        var dummy: u8[..128] = "";
        return ba_parse_str_ex(src, pos, dummy, 128, false);
    }
    if first != 123 && first != 91 {
        if first == 44 || first == 125 || first == 93 || first == 58 { return false; }
        while pos < src.len {
            let c = src[pos];
            if ba_is_ws(c) || c == 44 || c == 125 || c == 93 { return true; }
            pos++;
        }
        return true;
    }
    var stack: u8[16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    var nest:  i64    = 0;
    let limit: i64 = BA_MAX_JSON_DEPTH - depth;
    while pos < src.len {
        let c = src[pos];
        if c == 34 {
            var dummy: u8[..128] = "";
            if !ba_parse_str_ex(src, pos, dummy, 128, false) { return false; }
            continue;
        }
        if c == 123 || c == 91 {
            if nest >= limit || nest >= 16 { return false; }
            stack[nest] = if c == 123 { 125 } else { 93 };
            nest++;
        } else if c == 125 || c == 93 {
            if nest <= 0 || stack[nest - 1] != c { return false; }
            nest--;
            if nest == 0 { pos++; return true; }
        }
        pos++;
    }
    return false;
}

fn ba_parse_version_array(src: const u8[:], pos: i64&, out: BedrockAddonManifest&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 91 { return false; }
    pos++;
    var parts: i32[3] = [0, 0, 0];
    var idx:   i64    = 0;
    ba_skip_ws(src, pos);
    while pos < src.len && src[pos] != 93 {
        var v: i32 = 0;
        if !ba_parse_int(src, pos, v) { return false; }
        if idx >= 3 || v < 0 || v > 65535 { return false; }
        parts[idx] = v;
        idx++;
        let sep = plba_advance_comma(src, pos, 93);
        if sep < 0 { return false; }
        if sep == 0 { break; }
    }
    if pos >= src.len || src[pos] != 93 || idx != 3 { return false; }
    pos++;
    out.version_major = parts[0] as u16;
    out.version_minor = parts[1] as u16;
    out.version_patch = parts[2] as u16;
    return true;
}

fn ba_parse_header(src: const u8[:], pos: i64&, out: BedrockAddonManifest&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 123 { return false; }
    pos++;
    ba_skip_ws(src, pos);
    while pos < src.len && src[pos] != 125 {
        var key: u8[..128] = "";
        var val: u8[..128] = "";
        if !ba_parse_str(src, pos, key) || !ba_expect_colon(src, pos) { return false; }
        if bytes_eq(key, "name") {
            if !ba_parse_str_ex(src, pos, val, 128, false) { return false; }
            ba_copy_64(out.name, val);
        } else if bytes_eq(key, "uuid") {
            if !ba_parse_str_ex(src, pos, val, BA_UUID_MAX_LEN, true) { return false; }
            if !ba_is_valid_uuid(val) { return false; }
            ba_copy_40(out.uuid, val);
        } else if bytes_eq(key, "version") {
            if !ba_parse_version_array(src, pos, out) { return false; }
        } else {
            if !ba_skip_value(src, pos, 2) { return false; }
        }
        let sep = plba_advance_comma(src, pos, 125);
        if sep < 0 { return false; }
        if sep == 0 { break; }
    }
    if pos >= src.len || src[pos] != 125 { return false; }
    pos++;
    return true;
}

fn ba_parse_modules(src: const u8[:], pos: i64&, out: BedrockAddonManifest&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 91 { return false; }
    pos++;
    ba_skip_ws(src, pos);
    while pos < src.len && src[pos] != 93 {
        ba_skip_ws(src, pos);
        if pos >= src.len || src[pos] != 123 { return false; }
        pos++;
        var mod_type:  u8[..128] = "";
        var mod_entry: u8[..128] = "";
        ba_skip_ws(src, pos);
        while pos < src.len && src[pos] != 125 {
            var key: u8[..128] = "";
            if !ba_parse_str(src, pos, key) || !ba_expect_colon(src, pos) { return false; }
            if bytes_eq(key, "type") {
                if !ba_parse_str(src, pos, mod_type) { return false; }
            } else if bytes_eq(key, "entry") {
                if !ba_parse_str(src, pos, mod_entry) { return false; }
            } else {
                if !ba_skip_value(src, pos, 3) { return false; }
            }
            let inner_sep = plba_advance_comma(src, pos, 125);
            if inner_sep < 0 { return false; }
            if inner_sep == 0 { break; }
        }
        if pos >= src.len || src[pos] != 125 { return false; }
        pos++;
        if bytes_eq_ignore_case(mod_type, "data") {
            out.has_data_module = true;
        } else if bytes_eq_ignore_case(mod_type, "resources") {
            out.has_resources_module = true;
        } else if bytes_eq_ignore_case(mod_type, "script") || bytes_eq_ignore_case(mod_type, "javascript") {
            out.has_script_module = true;
            if mod_entry.len > 0 {
                if !plba_is_safe_script_entry(mod_entry) { return false; }
                out.script_entry.clear();
                for i in mod_entry.len { out.script_entry.push(mod_entry[i]); }
            }
        }
        let outer_sep = plba_advance_comma(src, pos, 93);
        if outer_sep < 0 { return false; }
        if outer_sep == 0 { break; }
    }
    if pos >= src.len || src[pos] != 93 { return false; }
    pos++;
    return true;
}

fn ba_parse_dependencies(src: const u8[:], pos: i64&, out: BedrockAddonManifest&) -> bool {
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 91 { return false; }
    pos++;
    ba_skip_ws(src, pos);
    while pos < src.len && src[pos] != 93 {
        ba_skip_ws(src, pos);
        if pos >= src.len || src[pos] != 123 { return false; }
        pos++;
        ba_skip_ws(src, pos);
        while pos < src.len && src[pos] != 125 {
            var key: u8[..128] = "";
            if !ba_parse_str(src, pos, key) || !ba_expect_colon(src, pos) { return false; }
            if bytes_eq(key, "uuid") {
                var dep: u8[..128] = "";
                if !ba_parse_str_ex(src, pos, dep, BA_UUID_MAX_LEN, true) { return false; }
                if !ba_is_valid_uuid(dep) { return false; }
                var dep_buf: u8[..40] = "";
                ba_copy_40(dep_buf, dep);
                if !out.has_dep {
                    ba_copy_40(out.dep_uuid, dep_buf);
                    out.has_dep = true;
                }
                var seen = false;
                for i in out.dep_uuids.len {
                    if bytes_eq_ignore_case(out.dep_uuids[i], dep_buf) { seen = true; break; }
                }
                if !seen && out.dep_uuids.len < BA_MAX_DEPS {
                    out.dep_uuids.push(dep_buf);
                }
            } else {
                if !ba_skip_value(src, pos, 3) { return false; }
            }
            let inner_sep = plba_advance_comma(src, pos, 125);
            if inner_sep < 0 { return false; }
            if inner_sep == 0 { break; }
        }
        if pos >= src.len || src[pos] != 125 { return false; }
        pos++;
        let outer_sep = plba_advance_comma(src, pos, 93);
        if outer_sep < 0 { return false; }
        if outer_sep == 0 { break; }
    }
    if pos >= src.len || src[pos] != 93 { return false; }
    pos++;
    return true;
}

// Parses a Bedrock `manifest.json` into `out`.
fn parse_bedrock_manifest_json(json_text: const u8[:], out: BedrockAddonManifest&) -> bool {
    out = BedrockAddonManifest {};
    var pos: i64 = 0;
    ba_skip_ws(json_text, pos);
    if pos >= json_text.len || json_text[pos] != 123 { return false; }
    pos++;
    ba_skip_ws(json_text, pos);
    while pos < json_text.len && json_text[pos] != 125 {
        var key: u8[..128] = "";
        if !ba_parse_str(json_text, pos, key) || !ba_expect_colon(json_text, pos) { return false; }
        if bytes_eq(key, "format_version") {
            if !ba_parse_int(json_text, pos, out.format_version) { return false; }
        } else if bytes_eq(key, "header") {
            if !ba_parse_header(json_text, pos, out) { return false; }
        } else if bytes_eq(key, "modules") {
            if !ba_parse_modules(json_text, pos, out) { return false; }
        } else if bytes_eq(key, "dependencies") {
            if !ba_parse_dependencies(json_text, pos, out) { return false; }
        } else {
            if !ba_skip_value(json_text, pos, 1) { return false; }
        }
        let sep = plba_advance_comma(json_text, pos, 125);
        if sep < 0 { return false; }
        if sep == 0 { break; }
    }
    if pos >= json_text.len || json_text[pos] != 125 { return false; }
    pos++;
    ba_skip_ws(json_text, pos);
    if pos != json_text.len { return false; }
    let has_mod = out.has_data_module || out.has_resources_module || out.has_script_module;
    if out.format_version >= 1 && out.format_version <= 2 && out.name.len > 0 && ba_is_valid_uuid(out.uuid) && has_mod {
        out.valid = true;
        return true;
    }
    return false;
}

fn ba_manifest_has_dep(m: BedrockAddonManifest&, target_uuid: const u8[:]) -> bool {
    if m.has_dep && bytes_eq_ignore_case(m.dep_uuid, target_uuid) { return true; }
    for i in m.dep_uuids.len {
        if bytes_eq_ignore_case(m.dep_uuids[i], target_uuid) { return true; }
    }
    return false;
}

// Verifies Behavior Pack + Resource Pack UUID dependency linkage and distinct pack roles.
fn validate_bedrock_addon_pair(bp: BedrockAddonManifest&, rp: BedrockAddonManifest&) -> bool {
    if !bp.valid || !rp.valid { return false; }
    if !(bp.has_data_module || bp.has_script_module) || !rp.has_resources_module { return false; }
    if bp.uuid.len == 0 || rp.uuid.len == 0 || bytes_eq_ignore_case(bp.uuid, rp.uuid) { return false; }
    if ba_manifest_has_dep(bp, rp.uuid) { return true; }
    if ba_manifest_has_dep(rp, bp.uuid) { return true; }
    return false;
}

// Splits a Bedrock namespaced identifier (`ns:key`) and registers it in `reg`.
fn register_bedrock_addon_content(
    reg:       ContentRegistry&,
    owner_idx: u16,
    kind:      u8,
    full_id:   const u8[:],
) -> i32 {
    var colon: i64 = -1;
    for i in full_id.len {
        if full_id[i] == 58 {
            if colon >= 0 { return REG_ERR_INVALID_ARG; }
            colon = i;
        }
    }
    if colon <= 0 || colon >= full_id.len - 1 { return REG_ERR_INVALID_ARG; }
    let key_len = full_id.len - colon - 1;
    if colon > 32 || key_len > 64 { return REG_ERR_INVALID_ARG; }
    var ns_buf: u8[..32] = "";
    for i in colon { ns_buf.push(full_id[i]); }
    var key_buf: u8[..64] = "";
    for i in key_len { key_buf.push(full_id[colon + 1 + i]); }
    return register_content(reg, owner_idx, kind, ns_buf, key_buf);
}
