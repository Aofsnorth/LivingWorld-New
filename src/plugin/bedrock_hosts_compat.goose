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
        if alnum || c == '_' || c == '-' {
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

fn bh_contains_ci(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    let limit = haystack.len - needle.len + 1;
    for i in limit {
        if ext_eq_ci(haystack[i..i + needle.len], needle) { return true; }
    }
    return false;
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
    var section: u8  = 0;
    var pos:     i64 = 0;
    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let line = ext_trim(ext_strip_comment(text[pos..end]));
        pos = if end < text.len { end + 1 } else { text.len };

        if line.len == 0 { continue; }
        if line[0] == '[' && line[line.len - 1] == ']' {
            let hdr = ext_trim(line[1..line.len - 1]);
            if ext_eq_ci(hdr, "project") { section = 1; }
            else if bh_contains_ci(hdr, "entry-points") && bh_contains_ci(hdr, "endstone") { section = 2; }
            else if ext_eq_ci(hdr, "tool.endstone") { section = 3; }
            else { section = 0; }
            continue;
        }

        var eq_idx: i64 = -1;
        for i in line.len {
            if line[i] == '=' { eq_idx = i; break; }
        }
        if eq_idx <= 0 { continue; }
        let key = ext_unquote(line[..eq_idx]);
        let val = ext_unquote(line[eq_idx + 1..]);

        if section == 1 {
            if ext_eq_ci(key, "name") { copy_ext_64(out.name, val); }
            else if ext_eq_ci(key, "version") { copy_ext_32(out.version, val); }
        } else if section == 2 {
            if out.entrypoint.len == 0 && val.len > 0 {
                copy_ext_128(out.entrypoint, val);
                if out.name.len == 0 && key.len > 0 { copy_ext_64(out.name, key); }
            }
        } else if section == 3 {
            if ext_eq_ci(key, "api-version") || ext_eq_ci(key, "api_version") {
                copy_ext_32(out.api_version, val);
            } else if ext_eq_ci(key, "entrypoint") && out.entrypoint.len == 0 {
                copy_ext_128(out.entrypoint, val);
            }
        }
    }

    if ext_ends_with_ci(out.entrypoint, ".so")
        || ext_ends_with_ci(out.entrypoint, ".dll")
        || ext_ends_with_ci(out.entrypoint, ".dylib") {
        out.is_python = false;
    }
    return out.name.len > 0;
}

fn endstone_meta_to_manifest(meta: EndstonePluginMeta&, out: ExtensionManifest&) -> bool {
    bh_reset_manifest(out, PROVIDER_ENDSTONE);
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

fn bh_json_read_quoted(s: const u8[:], start: i64) -> const u8[:], i64, bool {
    if start >= s.len || s[start] != '"' { return "", start, false; }
    var i = start + 1;
    let body_start = i;
    while i < s.len {
        if s[i] == '\\' && i + 1 < s.len { i = i + 2; continue; }
        if s[i] == '"' { return s[body_start..i], i + 1, true; }
        i++;
    }
    return "", s.len, false;
}

fn parse_levilamina_manifest(json_text: const u8[:], out: LeviLaminaMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.entry.clear();
    out.type_str.clear();
    out.uses_bds_hooks = false;

    var depth: i32 = 0;
    var i:     i64 = 0;
    while i < json_text.len {
        let c = json_text[i];
        if c == '{' { depth++; i++; continue; }
        if c == '}' { if depth > 0 { depth--; } i++; continue; }
        if c == '"' {
            let key, next_i, ok = bh_json_read_quoted(json_text, i);
            i = next_i;
            if !ok || depth != 1 { continue; }
            let colon = bh_json_skip_ws(json_text, i);
            if colon >= json_text.len || json_text[colon] != ':' { continue; }
            let val_pos = bh_json_skip_ws(json_text, colon + 1);
            if val_pos >= json_text.len { break; }

            if json_text[val_pos] == '"' {
                let val, after_val, vok = bh_json_read_quoted(json_text, val_pos);
                i = after_val;
                if !vok { continue; }
                if ext_eq_ci(key, "name") { copy_ext_64(out.name, val); }
                else if ext_eq_ci(key, "version") { copy_ext_32(out.version, val); }
                else if ext_eq_ci(key, "entry") { copy_ext_128(out.entry, val); }
                else if ext_eq_ci(key, "type") { copy_ext_32(out.type_str, val); }
            } else if val_pos + 4 <= json_text.len && ext_eq_ci(json_text[val_pos..val_pos + 4], "true") {
                if ext_eq_ci(key, "uses_bds_hooks") || ext_eq_ci(key, "bds_hooks")
                    || ext_eq_ci(key, "binary_patch") || ext_eq_ci(key, "memory_hooks") {
                    out.uses_bds_hooks = true;
                }
                i = val_pos + 4;
            } else {
                i = val_pos + 1;
            }
            continue;
        }
        i++;
    }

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
