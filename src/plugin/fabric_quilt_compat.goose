// Milestone 6 Fabric & Quilt server-side mod compatibility layer.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package only (`std` + intra-package `plugin.types`);
//   zero imports from other `src/` packages.
// - Zero heap allocation: all metadata, dependencies, and JSON parser state use fixed-capacity storage.
// - `parse_fabric_mod_json` resets `out`, enforces bounded JSON depth, and supports both
//   Fabric (`fabric.mod.json`) and Quilt (`quilt.mod.json`) schemas.
// - `fabric_classify_compat_tier` returns 1 (pure server/API), 2 (mixed/partial),
//   or 0 (unsupported client-only or vanilla-Mixin-dependent).
// - `fabric_meta_to_manifest` maps supported metadata to `ExtensionManifest` with `PROVIDER_FABRIC`.
namespace plugin;

import std;
import plugin.types;

const FABRIC_ENV_BOTH:           u8  = 0;
const FABRIC_ENV_SERVER:         u8  = 1;
const FABRIC_ENV_CLIENT:         u8  = 2;
const FABRIC_TIER_UNSUPPORTED:   u8  = 0;
const FABRIC_TIER_SERVER_API:    u8  = 1;
const FABRIC_TIER_MIXED_PARTIAL: u8  = 2;
const FQ_MAX_JSON_DEPTH:         i32 = 16;
const FQ_MAX_DEPS:               i64 = MAX_EXT_DEPS;

struct FabricModMeta {
    schema_version:   i32            = 0,
    id:               u8[..64]       = "",
    version:          u8[..32]       = "",
    name:             u8[..64]       = "",
    env_mode:         u8             = FABRIC_ENV_BOTH,
    has_server_entry: bool           = false,
    has_mixins:       bool           = false,
    is_quilt:         bool           = false,
    dep_count:        u8             = 0,
    depends:          u8[..64][..16] = [],
}

fn fq_is_ws(b: u8) -> bool { return b == 32 || b == 9 || b == 10 || b == 13; }
fn fq_skip_ws(src: const u8[:], pos: i64&) { while pos < src.len && fq_is_ws(src[pos]) { pos++; } }

fn fq_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if a[i] != b[i] { return false; } }
    return true;
}

fn fq_expect_colon(src: const u8[:], pos: i64&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 58 { return false; }
    pos++;
    return true;
}

fn fq_hex_val(c: u8) -> i32 {
    if c >= 48 && c <= 57 { return c - 48; }
    if c >= 97 && c <= 102 { return c - 87; }
    if c >= 65 && c <= 70 { return c - 55; }
    return -1;
}

fn fq_parse_hex4(src: const u8[:], pos: i64) -> i32 {
    if pos + 4 > src.len { return -1; }
    let d0 = fq_hex_val(src[pos]);
    let d1 = fq_hex_val(src[pos + 1]);
    let d2 = fq_hex_val(src[pos + 2]);
    let d3 = fq_hex_val(src[pos + 3]);
    if d0 < 0 || d1 < 0 || d2 < 0 || d3 < 0 { return -1; }
    return (d0 << 12) | (d1 << 8) | (d2 << 4) | d3;
}

fn fq_push_utf8(dst: u8[..128]&, cp: i32) {
    if cp <= 0x7F {
        if dst.len < 128 { dst.push(cp as u8); }
    } else if cp <= 0x7FF {
        if dst.len + 2 <= 128 {
            dst.push((0xC0 | (cp >> 6)) as u8);
            dst.push((0x80 | (cp & 0x3F)) as u8);
        }
    } else if cp <= 0xFFFF {
        if dst.len + 3 <= 128 {
            dst.push((0xE0 | (cp >> 12)) as u8);
            dst.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
            dst.push((0x80 | (cp & 0x3F)) as u8);
        }
    } else if cp <= 0x10FFFF {
        if dst.len + 4 <= 128 {
            dst.push((0xF0 | (cp >> 18)) as u8);
            dst.push((0x80 | ((cp >> 12) & 0x3F)) as u8);
            dst.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
            dst.push((0x80 | (cp & 0x3F)) as u8);
        }
    }
}

fn fq_is_delim(b: u8) -> bool {
    return fq_is_ws(b) || b == 44 || b == 125 || b == 93;
}

fn fq_parse_str(src: const u8[:], pos: i64&, dst: u8[..128]&) -> bool {
    dst.clear();
    fq_skip_ws(src, pos);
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
                if dst.len < 128 { dst.push(esc); }
            } else if esc == 98 {
                if dst.len < 128 { dst.push(8); }
            } else if esc == 102 {
                if dst.len < 128 { dst.push(12); }
            } else if esc == 110 {
                if dst.len < 128 { dst.push(10); }
            } else if esc == 114 {
                if dst.len < 128 { dst.push(13); }
            } else if esc == 116 {
                if dst.len < 128 { dst.push(9); }
            } else if esc == 117 {
                let u1 = fq_parse_hex4(src, pos);
                if u1 < 0 { return false; }
                pos += 4;
                var cp = u1;
                if u1 >= 0xD800 && u1 <= 0xDBFF {
                    if pos + 6 > src.len || src[pos] != 92 || src[pos + 1] != 117 { return false; }
                    let u2 = fq_parse_hex4(src, pos + 2);
                    if u2 < 0xDC00 || u2 > 0xDFFF { return false; }
                    pos += 6;
                    cp = 0x10000 + ((u1 - 0xD800) << 10) + (u2 - 0xDC00);
                } else if u1 >= 0xDC00 && u1 <= 0xDFFF {
                    return false;
                }
                fq_push_utf8(dst, cp);
            } else {
                return false;
            }
            continue;
        }
        if dst.len < 128 { dst.push(ch); }
        pos++;
    }
    return false;
}

fn fq_parse_int(src: const u8[:], pos: i64&, out_val: i32&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len { return false; }
    var neg = false;
    if src[pos] == 45 { neg = true; pos++; }
    if pos >= src.len || src[pos] < 48 || src[pos] > 57 { return false; }
    let max_mag: i64 = if neg { 2147483648 } else { 2147483647 };
    var val: i64 = 0;
    while pos < src.len && src[pos] >= 48 && src[pos] <= 57 {
        let digit: i64 = src[pos] - 48;
        if val > (max_mag - digit) / 10 { return false; }
        val = val * 10 + digit;
        pos++;
    }
    if pos < src.len && !fq_is_delim(src[pos]) { return false; }
    out_val = (if neg { -val } else { val }) as i32;
    return true;
}

fn fq_parse_bool(src: const u8[:], pos: i64&, out_val: bool&) -> bool {
    fq_skip_ws(src, pos);
    if pos + 4 <= src.len && fq_eq(src[pos..pos + 4], "true")
        && (pos + 4 == src.len || fq_is_delim(src[pos + 4]))
    {
        pos += 4;
        out_val = true;
        return true;
    }
    if pos + 5 <= src.len && fq_eq(src[pos..pos + 5], "false")
        && (pos + 5 == src.len || fq_is_delim(src[pos + 5]))
    {
        pos += 5;
        out_val = false;
        return true;
    }
    return false;
}

fn fq_skip_value(src: const u8[:], pos: i64&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len { return false; }
    let ch = src[pos];
    if ch == 34 { var tmp: u8[..128] = ""; return fq_parse_str(src, pos, tmp); }
    if ch == 123 || ch == 91 {
        var stack: u8[..16] = [];
        var in_str = false;
        while pos < src.len {
            let c = src[pos];
            pos++;
            if in_str {
                if c == 92 { if pos >= src.len { return false; } pos++; }
                else if c == 34 { in_str = false; }
            } else if c == 34 { in_str = true; }
            else if c == 123 || c == 91 {
                if stack.len >= FQ_MAX_JSON_DEPTH { return false; }
                stack.push(if c == 123 { 125 } else { 93 });
            } else if c == 125 || c == 93 {
                if stack.len == 0 || stack[stack.len - 1] != c { return false; }
                stack.pop();
                if stack.len == 0 { return true; }
            }
        }
        return false;
    }
    let start = pos;
    while pos < src.len && !fq_is_delim(src[pos]) { pos++; }
    return pos > start;
}

fn fq_parse_env_mode(val: const u8[:], out_mode: u8&) {
    if fq_eq(val, "server") || fq_eq(val, "dedicated_server") { out_mode = FABRIC_ENV_SERVER; }
    else if fq_eq(val, "client") { out_mode = FABRIC_ENV_CLIENT; }
    else if fq_eq(val, "*") || fq_eq(val, "both") { out_mode = FABRIC_ENV_BOTH; }
}

fn fq_push_dep(out: FabricModMeta&, dep_str: const u8[:]) {
    if dep_str.len == 0 || dep_str.len > MAX_EXT_ID_LEN || out.depends.len >= FQ_MAX_DEPS { return; }
    var dep_id: u8[..64] = "";
    copy_ext_64(dep_id, dep_str);
    out.depends.push(dep_id);
    out.dep_count = out.depends.len as u8;
}

fn fq_parse_quilt_dep_obj(
    src:         const u8[:],
    pos:         i64&,
    out_id:      u8[..128]&,
    found:       bool&,
    is_optional: bool&,
) -> bool {
    found = false;
    is_optional = false;
    out_id.clear();
    fq_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 123 { return fq_skip_value(src, pos); }
    pos++;
    fq_skip_ws(src, pos);
    if pos < src.len && src[pos] == 125 { pos++; return true; }
    var k: u8[..128] = "";
    while pos < src.len {
        if !fq_parse_str(src, pos, k) || !fq_expect_colon(src, pos) { return false; }
        if fq_eq(k, "id") {
            if !fq_parse_str(src, pos, out_id) { return false; }
            found = true;
        } else if fq_eq(k, "optional") {
            if !fq_parse_bool(src, pos, is_optional) { return false; }
        } else if !fq_skip_value(src, pos) {
            return false;
        }
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        if pos < src.len && src[pos] == 125 { pos++; return true; }
        return false;
    }
    return false;
}

fn fq_extract_obj_str(src: const u8[:], pos: i64&, target: const u8[:], out_val: u8[..128]&, found: bool&) -> bool {
    found = false;
    out_val.clear();
    fq_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 123 { return fq_skip_value(src, pos); }
    pos++;
    fq_skip_ws(src, pos);
    if pos < src.len && src[pos] == 125 { pos++; return true; }
    var k: u8[..128] = "";
    while pos < src.len {
        if !fq_parse_str(src, pos, k) || !fq_expect_colon(src, pos) { return false; }
        if fq_eq(k, target) { if !fq_parse_str(src, pos, out_val) { return false; } found = true; }
        else if !fq_skip_value(src, pos) { return false; }
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        if pos < src.len && src[pos] == 125 { pos++; return true; }
        return false;
    }
    return false;
}

fn fq_value_is_nonempty(src: const u8[:], pos: i64&, nonempty: bool&) -> bool {
    nonempty = false;
    fq_skip_ws(src, pos);
    if pos >= src.len { return false; }
    let ch = src[pos];
    if ch == 34 {
        var tmp: u8[..128] = "";
        if !fq_parse_str(src, pos, tmp) { return false; }
        nonempty = tmp.len > 0;
        return true;
    }
    if ch == 91 || ch == 123 {
        let close_ch: u8 = if ch == 91 { 93 } else { 125 };
        var probe = pos + 1;
        fq_skip_ws(src, probe);
        let is_empty = probe < src.len && src[probe] == close_ch;
        if !fq_skip_value(src, pos) { return false; }
        nonempty = !is_empty;
        return true;
    }
    return fq_skip_value(src, pos);
}

fn fq_parse_entrypoints(src: const u8[:], pos: i64&, out: FabricModMeta&, has_client_entry: bool&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 123 { return fq_skip_value(src, pos); }
    pos++;
    fq_skip_ws(src, pos);
    if pos < src.len && src[pos] == 125 { pos++; return true; }
    var key: u8[..128] = "";
    while pos < src.len {
        if !fq_parse_str(src, pos, key) || !fq_expect_colon(src, pos) { return false; }
        var has_val = false;
        if !fq_value_is_nonempty(src, pos, has_val) { return false; }
        if has_val {
            if fq_eq(key, "server") || fq_eq(key, "main") || fq_eq(key, "init") || fq_eq(key, "server_init") {
                out.has_server_entry = true;
            } else if fq_eq(key, "client") || fq_eq(key, "client_init") || fq_eq(key, "modmenu") {
                has_client_entry = true;
            }
        }
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        if pos < src.len && src[pos] == 125 { pos++; return true; }
        return false;
    }
    return false;
}

fn fq_parse_depends(src: const u8[:], pos: i64&, out: FabricModMeta&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len { return false; }
    var tmp: u8[..128] = "";
    if src[pos] == 123 {
        pos++;
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 125 { pos++; return true; }
        while pos < src.len {
            if !fq_parse_str(src, pos, tmp) || !fq_expect_colon(src, pos) || !fq_skip_value(src, pos) { return false; }
            fq_push_dep(out, tmp);
            fq_skip_ws(src, pos);
            if pos < src.len && src[pos] == 44 { pos++; continue; }
            if pos < src.len && src[pos] == 125 { pos++; return true; }
            return false;
        }
        return false;
    }
    if src[pos] == 91 {
        pos++;
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 93 { pos++; return true; }
        while pos < src.len {
            fq_skip_ws(src, pos);
            if pos < src.len && src[pos] == 34 {
                if !fq_parse_str(src, pos, tmp) { return false; }
                fq_push_dep(out, tmp);
            } else if pos < src.len && src[pos] == 123 {
                var found = false;
                var is_optional = false;
                if !fq_parse_quilt_dep_obj(src, pos, tmp, found, is_optional) { return false; }
                if found && !is_optional { fq_push_dep(out, tmp); }
            } else if !fq_skip_value(src, pos) { return false; }
            fq_skip_ws(src, pos);
            if pos < src.len && src[pos] == 44 { pos++; continue; }
            if pos < src.len && src[pos] == 93 { pos++; return true; }
            return false;
        }
        return false;
    }
    return fq_skip_value(src, pos);
}

fn fq_parse_quilt_loader(src: const u8[:], pos: i64&, out: FabricModMeta&, has_client_entry: bool&) -> bool {
    fq_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 123 { return fq_skip_value(src, pos); }
    pos++;
    fq_skip_ws(src, pos);
    if pos < src.len && src[pos] == 125 { pos++; return true; }
    var key: u8[..128] = "";
    var val: u8[..128] = "";
    while pos < src.len {
        if !fq_parse_str(src, pos, key) || !fq_expect_colon(src, pos) { return false; }
        if fq_eq(key, "id") {
            if !fq_parse_str(src, pos, val) { return false; }
            if val.len > MAX_EXT_ID_LEN { return false; }
            copy_ext_64(out.id, val);
        }
        else if fq_eq(key, "version") { if !fq_parse_str(src, pos, val) { return false; } copy_ext_32(out.version, val); }
        else if fq_eq(key, "entrypoints") { if !fq_parse_entrypoints(src, pos, out, has_client_entry) { return false; } }
        else if fq_eq(key, "depends") { if !fq_parse_depends(src, pos, out) { return false; } }
        else if fq_eq(key, "metadata") {
            var found = false;
            if !fq_extract_obj_str(src, pos, "name", val, found) { return false; }
            if found { copy_ext_64(out.name, val); }
        } else if !fq_skip_value(src, pos) { return false; }
        fq_skip_ws(src, pos);
        if pos < src.len && src[pos] == 44 { pos++; continue; }
        if pos < src.len && src[pos] == 125 { pos++; return true; }
        return false;
    }
    return false;
}

// ==================== Public Compatibility API ====================

fn parse_fabric_mod_json(json_text: const u8[:], out: FabricModMeta&) -> bool {
    out = FabricModMeta {};
    var pos: i64 = 0;
    fq_skip_ws(json_text, pos);
    if pos >= json_text.len || json_text[pos] != 123 { return false; }
    pos++;
    fq_skip_ws(json_text, pos);
    if pos < json_text.len && json_text[pos] == 125 { return false; }

    var closed = false;
    var has_client_entry = false;
    var key: u8[..128] = "";
    var val: u8[..128] = "";
    while pos < json_text.len {
        if !fq_parse_str(json_text, pos, key) || !fq_expect_colon(json_text, pos) { return false; }
        if fq_eq(key, "schemaVersion") { if !fq_parse_int(json_text, pos, out.schema_version) { return false; } }
        else if fq_eq(key, "schema_version") { if !fq_parse_int(json_text, pos, out.schema_version) { return false; } out.is_quilt = true; }
        else if fq_eq(key, "id") {
            if !fq_parse_str(json_text, pos, val) { return false; }
            if val.len > MAX_EXT_ID_LEN { return false; }
            copy_ext_64(out.id, val);
        }
        else if fq_eq(key, "version") { if !fq_parse_str(json_text, pos, val) { return false; } copy_ext_32(out.version, val); }
        else if fq_eq(key, "name") { if !fq_parse_str(json_text, pos, val) { return false; } copy_ext_64(out.name, val); }
        else if fq_eq(key, "environment") { if !fq_parse_str(json_text, pos, val) { return false; } fq_parse_env_mode(val, out.env_mode); }
        else if fq_eq(key, "entrypoints") { if !fq_parse_entrypoints(json_text, pos, out, has_client_entry) { return false; } }
        else if fq_eq(key, "mixins") || fq_eq(key, "mixin") {
            if fq_eq(key, "mixin") { out.is_quilt = true; }
            var non_empty = false;
            if !fq_value_is_nonempty(json_text, pos, non_empty) { return false; }
            if non_empty { out.has_mixins = true; }
        } else if fq_eq(key, "depends") { if !fq_parse_depends(json_text, pos, out) { return false; } }
        else if fq_eq(key, "quilt_loader") { out.is_quilt = true; if !fq_parse_quilt_loader(json_text, pos, out, has_client_entry) { return false; } }
        else if fq_eq(key, "minecraft") {
            var found = false;
            if !fq_extract_obj_str(json_text, pos, "environment", val, found) { return false; }
            if found { fq_parse_env_mode(val, out.env_mode); }
        } else if !fq_skip_value(json_text, pos) { return false; }

        fq_skip_ws(json_text, pos);
        if pos < json_text.len && json_text[pos] == 44 { pos++; continue; }
        if pos < json_text.len && json_text[pos] == 125 { pos++; closed = true; break; }
        return false;
    }
    if !closed { return false; }
    fq_skip_ws(json_text, pos);
    if pos != json_text.len { return false; }
    if has_client_entry && !out.has_server_entry {
        out.env_mode = FABRIC_ENV_CLIENT;
    }
    return out.schema_version >= 1 && out.id.len > 0 && out.id.len <= MAX_EXT_ID_LEN && out.version.len > 0;
}

fn fabric_classify_compat_tier(meta: FabricModMeta&) -> u8 {
    if meta.id.len == 0 || meta.id.len > MAX_EXT_ID_LEN || meta.env_mode == FABRIC_ENV_CLIENT || meta.has_mixins { return FABRIC_TIER_UNSUPPORTED; }
    if meta.env_mode == FABRIC_ENV_SERVER { return FABRIC_TIER_SERVER_API; }
    if meta.env_mode == FABRIC_ENV_BOTH { return FABRIC_TIER_MIXED_PARTIAL; }
    return FABRIC_TIER_UNSUPPORTED;
}

fn fabric_meta_to_manifest(meta: FabricModMeta&, out: ExtensionManifest&) -> bool {
    out = ExtensionManifest {};
    if meta.id.len == 0 || meta.id.len > MAX_EXT_ID_LEN || meta.version.len == 0 { return false; }
    if fabric_classify_compat_tier(meta) == FABRIC_TIER_UNSUPPORTED { return false; }

    copy_ext_64(out.id, meta.id);
    if meta.name.len > 0 { copy_ext_64(out.name, meta.name); } else { copy_ext_64(out.name, meta.id); }
    copy_ext_32(out.version, meta.version);
    copy_ext_32(out.api_version, if meta.is_quilt { "quilt-1" } else { "fabric-1" });
    out.provider = PROVIDER_FABRIC;
    out.capabilities = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE | CAP_ENTITIES | CAP_SCHEDULER;

    let count = if meta.depends.len < MAX_EXT_DEPS { meta.depends.len } else { MAX_EXT_DEPS };
    for i in count {
        if meta.depends[i].len == 0 || meta.depends[i].len > MAX_EXT_ID_LEN { continue; }
        var dep = DependencySpec {};
        copy_ext_64(dep.id, meta.depends[i]);
        dep.optional = false;
        out.deps.push(dep);
    }
    out.dep_count = out.deps.len as u8;
    return true;
}
