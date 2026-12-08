// Milestone 5 Bedrock extension host compatibility contracts:
// Endstone (Python/C++), Dragonfly (Go module handlers), and LeviLamina (manifest + BDS-hook feasibility gate).
// Hard DAG rule: imports ONLY `std`, `plugin.types`, and `plugin.manifest` (zero external `src/` deps).
// Zero heap allocations; all parsers are total and panic-free on malformed input.
namespace plugin;

import std;
import plugin.types;
import plugin.manifest;

// ==================== Dragonfly Handler Bitmask Flags ====================

const DF_HANDLER_CHAT:        u32 = 1;
const DF_HANDLER_MOVE:        u32 = 2;
const DF_HANDLER_BLOCK_BREAK: u32 = 4;
const DF_HANDLER_BLOCK_PLACE: u32 = 8;
const DF_HANDLER_ATTACK:      u32 = 16;
const DF_HANDLER_COMMAND:     u32 = 32;
const DF_HANDLER_INVENTORY:   u32 = 64;
const DF_HANDLER_SCHEDULER:   u32 = 128;

// ==================== Bedrock Host Metadata Structs ====================

struct EndstonePluginMeta {
    name:        u8[..64]  = "",
    version:     u8[..32]  = "",
    api_version: u8[..32]  = "",
    entrypoint:  u8[..128] = "",
    is_python:   bool      = true,
}

struct DragonflyModuleMeta {
    name:         u8[..64]  = "",
    version:      u8[..32]  = "",
    go_module:    u8[..128] = "",
    handler_mask: u32       = 0,
}

struct LeviLaminaMeta {
    name:           u8[..64]  = "",
    version:        u8[..32]  = "",
    entry:          u8[..128] = "",
    type_str:       u8[..32]  = "",
    uses_bds_hooks: bool      = false,
}

// ==================== Internal Helpers ====================

fn bh_normalize_id(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    var prev_dot = false;
    for i in src.len {
        if dst.len >= MAX_EXT_ID_LEN { break; }
        let c = ext_ascii_lower(src[i]);
        let alnum = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if alnum || ((c == '_' || c == '-') && dst.len > 0) {
            dst.push(c);
            prev_dot = false;
        } else if c == '.' && dst.len > 0 && !prev_dot {
            dst.push('.');
            prev_dot = true;
        } else if (c == ' ' || c == '/' || c == ':') && dst.len > 0 {
            dst.push('-');
            prev_dot = false;
        }
    }
    while dst.len > 0 && (dst[dst.len - 1] == '.' || dst[dst.len - 1] == '-') {
        let _ = dst.pop();
    }
}

fn bh_reset_manifest(out: ExtensionManifest&, provider: u8) {
    out.id.clear();
    out.name.clear();
    out.version.clear();
    out.api_version.clear();
    out.provider = provider;
    out.capabilities = 0;
    out.deps.clear();
    out.dep_count = 0;
    out.conflicts.clear();
    out.conflict_count = 0;
}

fn bh_copy_version_or_default(dst: u8[..32]&, ver: const u8[:]) {
    if ver.len > 0 { copy_ext_32(dst, ver); } else { copy_ext_32(dst, "0.1.0"); }
}

fn bh_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn bh_is_endstone_ep_header(hdr: const u8[:]) -> bool {
    // Match exact dotted header `project.entry-points.endstone` (last segment optionally quoted).
    var seg: i32 = 0;
    var i:   i64 = 0;
    while i <= hdr.len {
        var in_dq = false;
        var in_sq = false;
        let start = i;
        while i < hdr.len {
            let c = hdr[i];
            if in_dq {
                if c == '\\' && i + 1 < hdr.len { i += 2; continue; }
                if c == '"' { in_dq = false; }
            } else if in_sq {
                if c == '\'' { in_sq = false; }
            } else if c == '"' {
                in_dq = true;
            } else if c == '\'' {
                in_sq = true;
            } else if c == '.' {
                break;
            }
            i++;
        }
        if in_dq || in_sq { return false; }
        let part = ext_unquote(hdr[start..i]);
        if seg == 0 && !bh_eq(part, "project") { return false; }
        if seg == 1 && !bh_eq(part, "entry-points") { return false; }
        if seg == 2 && !bh_eq(part, "endstone") { return false; }
        seg++;
        if i == hdr.len { break; }
        i++;
    }
    return seg == 3;
}

fn bh_toml_strip_comment(line: const u8[:]) -> const u8[:] {
    var in_dq = false;
    var in_sq = false;
    var i: i64 = 0;
    while i < line.len {
        let c = line[i];
        if in_dq {
            if c == '\\' && i + 1 < line.len { i += 2; continue; }
            if c == '"' { in_dq = false; }
        } else if in_sq {
            if c == '\'' { in_sq = false; }
        } else if c == '"' {
            in_dq = true;
        } else if c == '\'' {
            in_sq = true;
        } else if c == '#' {
            return line[..i];
        }
        i++;
    }
    return line;
}

fn bh_toml_has_triple(s: const u8[:], pos: i64, q: u8) -> bool {
    return pos + 3 <= s.len && s[pos] == q && s[pos + 1] == q && s[pos + 2] == q;
}

fn bh_toml_find_ml_close(s: const u8[:], start: i64, q: u8) -> i64 {
    var i = start;
    while i < s.len {
        if q == '"' && s[i] == '\\' && i + 1 < s.len { i += 2; continue; }
        if bh_toml_has_triple(s, i, q) { return i + 3; }
        i++;
    }
    return -1;
}

fn bh_toml_find_eq(line: const u8[:]) -> i64 {
    var in_dq = false;
    var in_sq = false;
    var i: i64 = 0;
    while i < line.len {
        let c = line[i];
        if in_dq {
            if c == '\\' && i + 1 < line.len { i += 2; continue; }
            if c == '"' { in_dq = false; }
        } else if in_sq {
            if c == '\'' { in_sq = false; }
        } else if c == '"' {
            in_dq = true;
        } else if c == '\'' {
            in_sq = true;
        } else if c == '#' {
            return -1;
        } else if c == '=' {
            return i;
        }
        i++;
    }
    return -1;
}

fn bh_is_native_entrypoint(ep: const u8[:]) -> bool {
    return ext_ends_with_ci(ep, ".so")
        || ext_ends_with_ci(ep, ".dll")
        || ext_ends_with_ci(ep, ".dylib");
}

fn bh_is_bds_hook_type(t: const u8[:]) -> bool {
    return ext_eq_ci(t, "preload-native")
        || ext_eq_ci(t, "native-hook")
        || ext_eq_ci(t, "bds-hook");
}

// ==================== 1. Endstone (pyproject.toml) ====================

fn parse_endstone_pyproject(text: const u8[:], out: EndstonePluginMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.api_version.clear();
    out.entrypoint.clear();
    out.is_python = true;

    // Sections: 0=other, 1=[project], 2=[project.entry-points."endstone"], 3=[tool.endstone]
    var section:  u8  = 0;
    var ml_quote: u8  = 0;
    var pos:      i64 = 0;
    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let raw_line = text[pos..end];
        pos = if end < text.len { end + 1 } else { text.len };

        if ml_quote != 0 {
            let close_pos = bh_toml_find_ml_close(raw_line, 0, ml_quote);
            if close_pos >= 0 { ml_quote = 0; }
            continue;
        }

        let trimmed_raw = ext_trim(raw_line);
        if trimmed_raw.len == 0 || trimmed_raw[0] == '#' { continue; }

        let eq_raw = bh_toml_find_eq(raw_line);
        if eq_raw > 0 {
            let rhs_raw = ext_trim(raw_line[eq_raw + 1..]);
            if bh_toml_has_triple(rhs_raw, 0, '"') || bh_toml_has_triple(rhs_raw, 0, '\'') {
                let q = rhs_raw[0];
                let close_pos = bh_toml_find_ml_close(rhs_raw, 3, q);
                if close_pos < 0 {
                    ml_quote = q;
                    continue;
                }
                let key = ext_unquote(raw_line[..eq_raw]);
                let val = rhs_raw[3..close_pos - 3];
                if section == 1 {
                    if bh_eq(key, "name") { copy_ext_64(out.name, val); }
                    else if bh_eq(key, "version") { copy_ext_32(out.version, val); }
                } else if section == 2 {
                    if out.entrypoint.len == 0 && val.len > 0 {
                        copy_ext_128(out.entrypoint, val);
                        if out.name.len == 0 && key.len > 0 { copy_ext_64(out.name, key); }
                    }
                } else if section == 3 {
                    if bh_eq(key, "api-version") || bh_eq(key, "api_version") {
                        copy_ext_32(out.api_version, val);
                    } else if bh_eq(key, "entrypoint") && out.entrypoint.len == 0 {
                        copy_ext_128(out.entrypoint, val);
                    }
                }
                continue;
            }
        }

        let line = ext_trim(bh_toml_strip_comment(raw_line));
        if line.len == 0 { continue; }
        if line[0] == '[' && line[line.len - 1] == ']' {
            if line.len >= 2 && line[1] == '[' {
                section = 0;
                continue;
            }
            let hdr = ext_trim(line[1..line.len - 1]);
            if bh_eq(hdr, "project") { section = 1; }
            else if bh_is_endstone_ep_header(hdr) { section = 2; }
            else if bh_eq(hdr, "tool.endstone") { section = 3; }
            else { section = 0; }
            continue;
        }

        let eq_idx = bh_toml_find_eq(line);
        if eq_idx <= 0 { continue; }
        let key_raw = ext_trim(line[..eq_idx]);
        let val_raw = ext_trim(line[eq_idx + 1..]);
        if key_raw.len == 0 || val_raw.len == 0 { continue; }
        // Reject unclosed single-line string values.
        if (val_raw[0] == '"' && (val_raw.len < 2 || val_raw[val_raw.len - 1] != '"'))
            || (val_raw[0] == '\'' && (val_raw.len < 2 || val_raw[val_raw.len - 1] != '\''))
        {
            continue;
        }
        let key = ext_unquote(key_raw);
        let val = ext_unquote(val_raw);

        if section == 1 {
            if bh_eq(key, "name") { copy_ext_64(out.name, val); }
            else if bh_eq(key, "version") { copy_ext_32(out.version, val); }
        } else if section == 2 {
            if out.entrypoint.len == 0 && val.len > 0 {
                copy_ext_128(out.entrypoint, val);
                if out.name.len == 0 && key.len > 0 { copy_ext_64(out.name, key); }
            }
        } else if section == 3 {
            if bh_eq(key, "api-version") || bh_eq(key, "api_version") {
                copy_ext_32(out.api_version, val);
            } else if bh_eq(key, "entrypoint") && out.entrypoint.len == 0 {
                copy_ext_128(out.entrypoint, val);
            }
        }
    }

    if ml_quote != 0 { return false; }
    if bh_is_native_entrypoint(out.entrypoint) {
        out.is_python = false;
    }
    return out.name.len > 0;
}

fn endstone_meta_to_manifest(meta: EndstonePluginMeta&, out: ExtensionManifest&) -> bool {
    bh_reset_manifest(out, PROVIDER_ENDSTONE);
    if !meta.is_python || bh_is_native_entrypoint(meta.entrypoint) { return false; }
    bh_normalize_id(out.id, meta.name);
    if out.id.len == 0 { return false; }
    copy_ext_64(out.name, meta.name);
    bh_copy_version_or_default(out.version, meta.version);
    copy_ext_32(out.api_version, meta.api_version);
    out.capabilities = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE
        | CAP_ENTITIES | CAP_INVENTORY | CAP_SCHEDULER;
    return true;
}

// ==================== 2. Dragonfly (Go Module Handlers) ====================

fn dragonfly_meta_to_manifest(meta: DragonflyModuleMeta&, out: ExtensionManifest&) -> bool {
    bh_reset_manifest(out, PROVIDER_DRAGONFLY);
    if meta.name.len > 0 {
        bh_normalize_id(out.id, meta.name);
        copy_ext_64(out.name, meta.name);
    } else if meta.go_module.len > 0 {
        var slash: i64 = -1;
        for i in meta.go_module.len {
            if meta.go_module[i] == '/' { slash = i; }
        }
        let base = if slash >= 0 && slash + 1 < meta.go_module.len {
            meta.go_module[slash + 1..]
        } else {
            meta.go_module[..]
        };
        bh_normalize_id(out.id, base);
        copy_ext_64(out.name, base);
    }
    if out.id.len == 0 { return false; }

    bh_copy_version_or_default(out.version, meta.version);
    copy_ext_32(out.api_version, "dragonfly-v0.10");

    var caps: u32 = CAP_EVENTS;
    if meta.handler_mask == 0 {
        caps = caps | CAP_COMMANDS | CAP_WORLD_READ;
    } else {
        if (meta.handler_mask & DF_HANDLER_COMMAND) != 0 { caps = caps | CAP_COMMANDS; }
        if (meta.handler_mask & (DF_HANDLER_BLOCK_BREAK | DF_HANDLER_BLOCK_PLACE)) != 0 {
            caps = caps | CAP_WORLD_READ | CAP_WORLD_WRITE;
        }
        if (meta.handler_mask & (DF_HANDLER_ATTACK | DF_HANDLER_MOVE)) != 0 {
            caps = caps | CAP_ENTITIES;
        }
        if (meta.handler_mask & DF_HANDLER_INVENTORY) != 0 { caps = caps | CAP_INVENTORY; }
        if (meta.handler_mask & DF_HANDLER_SCHEDULER) != 0 { caps = caps | CAP_SCHEDULER; }
    }
    out.capabilities = caps;
    return true;
}

// ==================== 3. LeviLamina (manifest.json + Feasibility Gate) ====================

fn bh_json_skip_ws(s: const u8[:], pos: i64) -> i64 {
    var i = pos;
    while i < s.len && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n') { i++; }
    return i;
}

fn bh_hex_val(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return c - '0'; }
    if c >= 'a' && c <= 'f' { return c - 'a' + 10; }
    if c >= 'A' && c <= 'F' { return c - 'A' + 10; }
    return -1;
}

fn bh_parse_hex4(s: const u8[:], pos: i64) -> i32 {
    if pos + 4 > s.len { return -1; }
    let d0 = bh_hex_val(s[pos]);
    let d1 = bh_hex_val(s[pos + 1]);
    let d2 = bh_hex_val(s[pos + 2]);
    let d3 = bh_hex_val(s[pos + 3]);
    if d0 < 0 || d1 < 0 || d2 < 0 || d3 < 0 { return -1; }
    return (d0 << 12) | (d1 << 8) | (d2 << 4) | d3;
}

fn bh_push_utf8_128(dst: u8[..128]&, cp: i32) {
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

fn bh_json_read_quoted(s: const u8[:], start: i64, dst: u8[..128]&) -> i64, bool {
    dst.clear();
    if start >= s.len || s[start] != '"' { return start, false; }
    var i = start + 1;
    while i < s.len {
        let c = s[i];
        if c == '"' { return i + 1, true; }
        if c < 0x20 { return s.len, false; }
        if c == '\\' {
            i++;
            if i >= s.len { return s.len, false; }
            let esc = s[i];
            i++;
            if esc == '"' || esc == '\\' || esc == '/' {
                if dst.len < 128 { dst.push(esc); }
            } else if esc == 'b' {
                if dst.len < 128 { dst.push(8); }
            } else if esc == 'f' {
                if dst.len < 128 { dst.push(12); }
            } else if esc == 'n' {
                if dst.len < 128 { dst.push(10); }
            } else if esc == 'r' {
                if dst.len < 128 { dst.push(13); }
            } else if esc == 't' {
                if dst.len < 128 { dst.push(9); }
            } else if esc == 'u' {
                let u1 = bh_parse_hex4(s, i);
                if u1 < 0 { return s.len, false; }
                i += 4;
                var cp = u1;
                if u1 >= 0xD800 && u1 <= 0xDBFF {
                    if i + 6 > s.len || s[i] != '\\' || s[i + 1] != 'u' { return s.len, false; }
                    let u2 = bh_parse_hex4(s, i + 2);
                    if u2 < 0xDC00 || u2 > 0xDFFF { return s.len, false; }
                    i += 6;
                    cp = 0x10000 + ((u1 - 0xD800) << 10) + (u2 - 0xDC00);
                } else if u1 >= 0xDC00 && u1 <= 0xDFFF {
                    return s.len, false;
                }
                bh_push_utf8_128(dst, cp);
            } else {
                return s.len, false;
            }
            continue;
        }
        if dst.len < 128 { dst.push(c); }
        i++;
    }
    return s.len, false;
}

fn bh_json_is_delim(c: u8) -> bool {
    return c == ',' || c == '}' || c == ']' || c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

fn parse_levilamina_manifest(json_text: const u8[:], out: LeviLaminaMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.entry.clear();
    out.type_str.clear();
    out.uses_bds_hooks = false;

    var depth:     i32       = 0;
    var arr_depth: i32       = 0;
    var saw_root:  bool      = false;
    var key:       u8[..128] = "";
    var val:       u8[..128] = "";
    var i:         i64       = 0;
    while i < json_text.len {
        let c = json_text[i];
        if c == '{' {
            depth++;
            saw_root = true;
            i++;
            continue;
        }
        if c == '}' {
            if depth <= 0 { return false; }
            depth--;
            i++;
            continue;
        }
        if c == '[' { arr_depth++; i++; continue; }
        if c == ']' {
            if arr_depth <= 0 { return false; }
            arr_depth--;
            i++;
            continue;
        }
        if c == '"' {
            let next_i, ok = bh_json_read_quoted(json_text, i, key);
            i = next_i;
            if !ok { return false; }
            if depth != 1 || arr_depth != 0 { continue; }
            let colon = bh_json_skip_ws(json_text, i);
            if colon >= json_text.len || json_text[colon] != ':' { continue; }
            let val_pos = bh_json_skip_ws(json_text, colon + 1);
            if val_pos >= json_text.len { return false; }

            let vc = json_text[val_pos];
            if vc == '"' {
                let after_val, vok = bh_json_read_quoted(json_text, val_pos, val);
                i = after_val;
                if !vok { return false; }
                if ext_eq_ci(key, "name") { copy_ext_64(out.name, val); }
                else if ext_eq_ci(key, "version") { copy_ext_32(out.version, val); }
                else if ext_eq_ci(key, "entry") { copy_ext_128(out.entry, val); }
                else if ext_eq_ci(key, "type") {
                    copy_ext_32(out.type_str, val);
                    if bh_is_bds_hook_type(val) { out.uses_bds_hooks = true; }
                }
            } else if vc == '{' || vc == '[' || vc == '}' || vc == ']' {
                // Re-enter main loop so nesting depth stays accurate on nested objects/arrays.
                i = val_pos;
            } else if val_pos + 4 <= json_text.len
                && bh_eq(json_text[val_pos..val_pos + 4], "true")
                && (val_pos + 4 == json_text.len || bh_json_is_delim(json_text[val_pos + 4]))
            {
                if ext_eq_ci(key, "uses_bds_hooks") || ext_eq_ci(key, "bds_hooks")
                    || ext_eq_ci(key, "binary_patch") || ext_eq_ci(key, "memory_hooks") {
                    out.uses_bds_hooks = true;
                }
                i = val_pos + 4;
            } else {
                i = val_pos;
                while i < json_text.len && !bh_json_is_delim(json_text[i]) { i++; }
            }
            continue;
        }
        i++;
    }

    if !saw_root || depth != 0 || arr_depth != 0 { return false; }
    if bh_is_bds_hook_type(out.type_str) { out.uses_bds_hooks = true; }
    return out.name.len > 0;
}

fn levilamina_check_feasibility(meta: LeviLaminaMeta&, reason_out: u8[..128]&) -> bool {
    reason_out.clear();
    if meta.name.len == 0 {
        copy_ext_128(reason_out, "rejected: missing LeviLamina plugin name");
        return false;
    }
    if meta.uses_bds_hooks || bh_is_bds_hook_type(meta.type_str) {
        copy_ext_128(
            reason_out,
            "rejected: BDS memory-hook/binary-patch plugins require native BDS symbols and are unsupported on LivingWorld",
        );
        return false;
    }
    copy_ext_128(reason_out, "compatible: pure event/command API plugin accepted under PROVIDER_LEVILAMINA");
    return true;
}

fn levilamina_meta_to_manifest(meta: LeviLaminaMeta&, out: ExtensionManifest&, reason_out: u8[..128]&) -> bool {
    bh_reset_manifest(out, PROVIDER_LEVILAMINA);
    if !levilamina_check_feasibility(meta, reason_out) { return false; }
    bh_normalize_id(out.id, meta.name);
    if out.id.len == 0 {
        copy_ext_128(reason_out, "rejected: LeviLamina plugin name produced empty extension id");
        return false;
    }
    copy_ext_64(out.name, meta.name);
    bh_copy_version_or_default(out.version, meta.version);
    copy_ext_32(out.api_version, "levilamina-event-api");
    out.capabilities = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE
        | CAP_ENTITIES | CAP_SCHEDULER;
    return true;
}
