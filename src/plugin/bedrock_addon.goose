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

struct BedrockAddonManifest {
    format_version:       i32       = 0,
    name:                 u8[..64]  = "",
    uuid:                 u8[..40]  = "",
    version_major:        u16       = 0,
    version_minor:        u16       = 0,
    version_patch:        u16       = 0,
    has_data_module:      bool      = false,
    has_resources_module: bool      = false,
    has_script_module:    bool      = false,
    script_entry:         u8[..128] = "",
    dep_uuid:             u8[..40]  = "",
    has_dep:              bool      = false,
    valid:                bool      = false,
}

fn ba_is_ws(b: u8) -> bool {
    return b == 32 || b == 9 || b == 10 || b == 13;
}

fn ba_skip_ws(src: const u8[:], pos: i64&) {
    while pos < src.len && ba_is_ws(src[pos]) { pos++; }
}

fn ba_parse_str(src: const u8[:], pos: i64&, dst: u8[..128]&) -> bool {
    dst.clear();
    ba_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 34 { return false; }
    pos++;
    while pos < src.len {
        let ch = src[pos];
        if ch == 34 { pos++; return true; }
        if ch == 92 {
            pos++;
            if pos >= src.len { return false; }
            if dst.len < 128 { dst.push(src[pos]); }
            pos++;
            continue;
        }
        if dst.len < 128 { dst.push(ch); }
        pos++;
    }
    return false;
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
    var val: i64 = 0;
    while pos < src.len && src[pos] >= 48 && src[pos] <= 57 {
        val = val * 10 + (src[pos] - 48);
        pos++;
    }
    out_val = (if neg { -val } else { val }) as i32;
    return true;
}

fn ba_skip_value(src: const u8[:], pos: i64&, depth: i32) -> bool {
    if depth > BA_MAX_JSON_DEPTH { return false; }
    ba_skip_ws(src, pos);
    if pos >= src.len { return false; }
    let first = src[pos];
    if first == 34 {
        var dummy: u8[..128] = "";
        return ba_parse_str(src, pos, dummy);
    }
    if first != 123 && first != 91 {
        while pos < src.len {
            let c = src[pos];
            if ba_is_ws(c) || c == 44 || c == 125 || c == 93 { return true; }
            pos++;
        }
        return true;
    }
    var nest: i32 = 0;
    while pos < src.len {
        let c = src[pos];
        if c == 34 {
            var dummy: u8[..128] = "";
            if !ba_parse_str(src, pos, dummy) { return false; }
            continue;
        }
        if c == 123 || c == 91 {
            nest++;
            if depth + nest > BA_MAX_JSON_DEPTH { return false; }
        } else if c == 125 || c == 93 {
            nest--;
            if nest < 0 { return false; }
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
        if idx < 3 && v >= 0 { parts[idx] = v; }
        idx++;
        ba_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        break;
    }
    if pos >= src.len || src[pos] != 93 { return false; }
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
            if !ba_parse_str(src, pos, val) { return false; }
            ba_copy_64(out.name, val);
        } else if bytes_eq(key, "uuid") {
            if !ba_parse_str(src, pos, val) { return false; }
            ba_copy_40(out.uuid, val);
        } else if bytes_eq(key, "version") {
            if !ba_parse_version_array(src, pos, out) { return false; }
        } else {
            if !ba_skip_value(src, pos, 2) { return false; }
        }
        ba_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        break;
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
            ba_skip_ws(src, pos);
            if pos < src.len && src[pos] == 44 { pos++; continue; }
            break;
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
                out.script_entry.clear();
                for i in mod_entry.len { out.script_entry.push(mod_entry[i]); }
            }
        }
        ba_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        break;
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
                if !ba_parse_str(src, pos, dep) { return false; }
                if !out.has_dep && dep.len > 0 {
                    ba_copy_40(out.dep_uuid, dep);
                    out.has_dep = true;
                }
            } else {
                if !ba_skip_value(src, pos, 3) { return false; }
            }
            ba_skip_ws(src, pos);
            if pos < src.len && src[pos] == 44 { pos++; continue; }
            break;
        }
        if pos >= src.len || src[pos] != 125 { return false; }
        pos++;
        ba_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        break;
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
        ba_skip_ws(json_text, pos);
        if pos < json_text.len && json_text[pos] == 44 { pos++; continue; }
        break;
    }
    if pos >= json_text.len || json_text[pos] != 125 { return false; }
    let has_mod = out.has_data_module || out.has_resources_module || out.has_script_module;
    if out.format_version >= 1 && out.format_version <= 2 && out.name.len > 0 && out.uuid.len > 0 && has_mod {
        out.valid = true;
        return true;
    }
    return false;
}

// Verifies Behavior Pack + Resource Pack UUID dependency linkage and distinct pack roles.
fn validate_bedrock_addon_pair(bp: BedrockAddonManifest&, rp: BedrockAddonManifest&) -> bool {
    if !bp.valid || !rp.valid { return false; }
    if !(bp.has_data_module || bp.has_script_module) || !rp.has_resources_module { return false; }
    if bp.uuid.len == 0 || rp.uuid.len == 0 || bytes_eq_ignore_case(bp.uuid, rp.uuid) { return false; }
    if bp.has_dep && bytes_eq_ignore_case(bp.dep_uuid, rp.uuid) { return true; }
    if rp.has_dep && bytes_eq_ignore_case(rp.dep_uuid, bp.uuid) { return true; }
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
