// Zero-heap deterministic extension auto-discovery and serverMode compatibility gating.
//
// Public invariants:
// - Hard DAG rule: zero cross-layer `src/` imports (`std`, `os`, + sibling `plugin.types` only).
// - All structures use fixed-capacity inline storage (`DISCOVERY_MAX_ENTRIES = 64`).
// - `is_provider_allowed_in_mode` enforces M1 edition isolation (`java`, `bedrock`, `crossplay`).
// - `discovery_sort_by_id` produces a deterministic lexicographic ordering by extension `id`.
// - `discovery_scan_dir` reads bounded disk manifests (`extension.yml`, `pack.mcmeta`, `manifest.json`,
//   and standard plugin/mod folder & archive descriptors) without loading large binary archives.
namespace plugin;

import std;
import os;
import plugin.types;

// ==================== Constants & Error Codes ====================

const DISCOVERY_MAX_ENTRIES:   i64 = 64;
const DISC_MAX_MANIFEST_BYTES: i64 = 16384;
const DISC_MAX_JSON_DEPTH:     i32 = 16;

const DISC_DIR_EXTENSIONS: u8 = 0;
const DISC_DIR_PLUGINS:    u8 = 1;
const DISC_DIR_MODS:       u8 = 2;
const DISC_DIR_ADDONS:     u8 = 3;
const DISC_DIR_DATAPACKS:  u8 = 4;

const DISC_KIND_NATIVE:        u8 = 0;
const DISC_KIND_SIDECAR:       u8 = 1;
const DISC_KIND_JAVA_DATAPACK: u8 = 2;
const DISC_KIND_BEDROCK_ADDON: u8 = 3;
const DISC_KIND_PLUGIN_FOLDER: u8 = 4;
const DISC_KIND_ARCHIVE:       u8 = 5;

const DISC_PROV_BITS: u32[11] = [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024];

const DISC_MODE_CROSSPLAY: u8 = 0;
const DISC_MODE_JAVA:      u8 = 1;
const DISC_MODE_BEDROCK:   u8 = 2;
const DISC_MODE_INVALID:   u8 = 255;

const DISC_ERR_INVALID_ARG:  i32 = -1;
const DISC_ERR_UNKNOWN_PROV: i32 = -2;
const DISC_ERR_MODE_BLOCKED: i32 = -3;
const DISC_ERR_DUPLICATE:    i32 = -4;
const DISC_ERR_FULL:         i32 = -5;

// ==================== Fixed-Capacity Value Structs ====================

struct DiscoveryEntry {
    id:       u8[..64]  = "",
    path:     u8[..128] = "",
    filename: u8[..64]  = "",
    provider: u8        = PROVIDER_UNKNOWN,
    allowed:  bool      = false,
    active:   bool      = false,
}

struct DiscoveryTable {
    entries:                DiscoveryEntry[..64] = [],
    rejected_mode_count:    u32                  = 0,
    rejected_unknown_count: u32                  = 0,
    overflow_count:         u32                  = 0,
}

struct DiskExtensionMeta {
    id:              u8[..64]  = "",
    name:            u8[..64]  = "",
    version:         u8[..32]  = "",
    api_version:     u8[..32]  = "",
    source_dir:      u8[..128] = "",
    root_path:       u8[..128] = "",
    manifest_path:   u8[..128] = "",
    entry:           u8[..128] = "",
    data_file:       u8[..128] = "",
    ipc_runtime:     u8[..32]  = "",
    ipc_protocol:    u8[..64]  = "",
    provider:        u8        = PROVIDER_UNKNOWN,
    kind:            u8        = DISC_KIND_NATIVE,
    capability_mask: u32       = 0,
    has_cap_mask:    bool      = false,
    is_sidecar:      bool      = false,
    is_archive:      bool      = false,
    active:          bool      = false,
}

struct DiskScanResult {
    items:           DiskExtensionMeta[..64] = [],
    dirs_scanned:    u32                     = 0,
    skipped_dup:     u32                     = 0,
    skipped_mode:    u32                     = 0,
    skipped_invalid: u32                     = 0,
    overflow_count:  u32                     = 0,
}

// ==================== Zero-Heap ASCII Helpers ====================

fn disc_ascii_lower(c: u8) -> u8 {
    if c >= 65 && c <= 90 { return c + 32; }
    return c;
}

fn disc_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if disc_ascii_lower(a[i]) != disc_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn disc_ends_with_ci(s: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || s.len < suffix.len { return false; }
    let start = s.len - suffix.len;
    for i in suffix.len {
        if disc_ascii_lower(s[start + i]) != disc_ascii_lower(suffix[i]) { return false; }
    }
    return true;
}

fn disc_contains_ci(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || haystack.len < needle.len { return false; }
    let limit = haystack.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if disc_ascii_lower(haystack[i + j]) != disc_ascii_lower(needle[j]) {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn disc_lex_cmp(a: const u8[:], b: const u8[:]) -> i32 {
    let min_len = if a.len < b.len { a.len } else { b.len };
    for i in min_len {
        if a[i] < b[i] { return -1; }
        if a[i] > b[i] { return 1; }
    }
    if a.len < b.len { return -1; }
    if a.len > b.len { return 1; }
    return 0;
}

fn disc_has_dotdot(path: const u8[:]) -> bool {
    var seg_start: i64 = 0;
    for i in path.len + 1 {
        if i == path.len || path[i] == 47 || path[i] == 92 {
            let seg_len = i - seg_start;
            if seg_len == 2 && path[seg_start] == 46 && path[seg_start + 1] == 46 {
                return true;
            }
            seg_start = i + 1;
        }
    }
    return false;
}

fn disc_is_valid_ext_id(id: const u8[:]) -> bool {
    if id.len == 0 || id.len > MAX_EXT_ID_LEN { return false; }
    let first = id[0];
    if !((first >= 97 && first <= 122) || (first >= 48 && first <= 57)) { return false; }
    for i in id.len {
        let c = id[i];
        let ok = (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 46 || c == 95 || c == 45;
        if !ok { return false; }
        if c == 46 && i + 1 < id.len && id[i + 1] == 46 { return false; }
    }
    return true;
}

// ==================== 1. Provider Auto-Detection ====================

// Detects extension provider kind from a manifest filename or path (case-insensitive).
fn discovery_detect_provider(filename: const u8[:]) -> u8 {
    if filename.len == 0 || disc_has_dotdot(filename) { return PROVIDER_UNKNOWN; }
    var start: i64 = 0;
    for i in filename.len {
        if filename[i] == 47 || filename[i] == 92 { start = i + 1; }
    }
    let base = filename[start..];
    if base.len == 0 { return PROVIDER_UNKNOWN; }

    if disc_eq_ci(base, "plugin.yml") || disc_eq_ci(base, "paper-plugin.yml") || disc_eq_ci(base, "sponge_plugins.json") {
        return PROVIDER_BUKKIT;
    }
    if disc_eq_ci(base, "fabric.mod.json") || disc_eq_ci(base, "quilt.mod.json") { return PROVIDER_FABRIC; }
    if disc_eq_ci(base, "mods.toml") || disc_eq_ci(base, "neoforge.mods.toml") { return PROVIDER_FORGE; }
    if disc_eq_ci(base, "pack.mcmeta") { return PROVIDER_JAVA_DATAPACK; }
    if disc_eq_ci(base, "nukkit.yml") { return PROVIDER_NUKKIT; }
    if disc_eq_ci(base, "manifest.json")
        || (base.len > 7 && disc_ends_with_ci(base, ".mcpack"))
        || (base.len > 8 && disc_ends_with_ci(base, ".mcaddon")) {
        return PROVIDER_BEDROCK_ADDON;
    }
    if disc_eq_ci(base, "pocketmine.yml") || (base.len > 5 && disc_ends_with_ci(base, ".phar")) {
        return PROVIDER_POCKETMINE;
    }
    if disc_eq_ci(base, "dragonfly.toml") { return PROVIDER_DRAGONFLY; }
    if disc_eq_ci(base, "livingworld.ext.json")
        || disc_eq_ci(base, "lw_plugin.json")
        || disc_eq_ci(base, "extension.yml")
        || disc_eq_ci(base, "extension.yaml") {
        return PROVIDER_NATIVE;
    }
    if disc_contains_ci(base, "endstone") { return PROVIDER_ENDSTONE; }
    if disc_contains_ci(base, "levilamina") { return PROVIDER_LEVILAMINA; }
    return PROVIDER_UNKNOWN;
}

// ==================== 2. Server Mode Compatibility (M1 Isolation) ====================

fn parse_discovery_mode(server_mode: const u8[:]) -> u8 {
    if disc_eq_ci(server_mode, "crossplay") { return DISC_MODE_CROSSPLAY; }
    if disc_eq_ci(server_mode, "java") { return DISC_MODE_JAVA; }
    if disc_eq_ci(server_mode, "bedrock") { return DISC_MODE_BEDROCK; }
    return DISC_MODE_INVALID;
}

fn is_java_only_provider(provider: u8) -> bool {
    return provider == PROVIDER_BUKKIT
        || provider == PROVIDER_FABRIC
        || provider == PROVIDER_FORGE
        || provider == PROVIDER_JAVA_DATAPACK;
}

fn is_bedrock_only_provider(provider: u8) -> bool {
    return provider == PROVIDER_NUKKIT
        || provider == PROVIDER_POCKETMINE
        || provider == PROVIDER_DRAGONFLY
        || provider == PROVIDER_ENDSTONE
        || provider == PROVIDER_LEVILAMINA
        || provider == PROVIDER_BEDROCK_ADDON;
}

fn is_known_provider(provider: u8) -> bool {
    return provider == PROVIDER_NATIVE || is_java_only_provider(provider) || is_bedrock_only_provider(provider);
}

fn is_provider_allowed_in_mode_code(provider: u8, mode_code: u8) -> bool {
    if !is_known_provider(provider) { return false; }
    if mode_code == DISC_MODE_CROSSPLAY { return true; }
    if mode_code == DISC_MODE_JAVA { return !is_bedrock_only_provider(provider); }
    if mode_code == DISC_MODE_BEDROCK { return !is_java_only_provider(provider); }
    return false;
}

fn is_provider_allowed_in_mode(provider: u8, server_mode: const u8[:]) -> bool {
    return is_provider_allowed_in_mode_code(provider, parse_discovery_mode(server_mode));
}

// ==================== 3. Bounded Discovery Table & Deterministic Sort ====================

fn discovery_table_reset(t: DiscoveryTable&) {
    t.entries.clear();
    t.rejected_mode_count = 0;
    t.rejected_unknown_count = 0;
    t.overflow_count = 0;
}

fn discovery_find_by_id(t: const DiscoveryTable&, id: const u8[:]) -> i32 {
    if id.len == 0 { return -1; }
    for i in t.entries.len {
        if t.entries[i].active && disc_lex_cmp(t.entries[i].id, id) == 0 { return i as i32; }
    }
    return -1;
}

fn discovery_register(
    t:           DiscoveryTable&,
    id:          const u8[:],
    path:        const u8[:],
    filename:    const u8[:],
    server_mode: const u8[:],
) -> i32 {
    if !disc_is_valid_ext_id(id) || filename.len == 0 || filename.len > 64 || path.len > 128
        || disc_has_dotdot(filename) || disc_has_dotdot(path) {
        return DISC_ERR_INVALID_ARG;
    }
    if discovery_find_by_id(t, id) >= 0 { return DISC_ERR_DUPLICATE; }
    let provider = discovery_detect_provider(filename);
    if provider == PROVIDER_UNKNOWN {
        if t.rejected_unknown_count < 0xFFFFFFFF { t.rejected_unknown_count++; }
        return DISC_ERR_UNKNOWN_PROV;
    }
    if !is_provider_allowed_in_mode(provider, server_mode) {
        if t.rejected_mode_count < 0xFFFFFFFF { t.rejected_mode_count++; }
        return DISC_ERR_MODE_BLOCKED;
    }
    var free_idx: i64 = -1;
    for i in t.entries.len {
        if !t.entries[i].active { free_idx = i; break; }
    }
    if free_idx < 0 && t.entries.len >= DISCOVERY_MAX_ENTRIES {
        if t.overflow_count < 0xFFFFFFFF { t.overflow_count++; }
        return DISC_ERR_FULL;
    }
    var entry = DiscoveryEntry {};
    copy_ext_64(entry.id, id);
    copy_ext_128(entry.path, path);
    copy_ext_64(entry.filename, filename);
    entry.provider = provider;
    entry.allowed = true;
    entry.active = true;
    if free_idx >= 0 {
        t.entries[free_idx] = entry;
        return free_idx as i32;
    }
    let idx = t.entries.len as i32;
    t.entries.push(entry);
    return idx;
}

fn discovery_sort_by_id(t: DiscoveryTable&) {
    let n = t.entries.len;
    if n <= 1 { return; }
    var i: i64 = 1;
    while i < n {
        let key = t.entries[i];
        var j: i64 = i - 1;
        while j >= 0 && disc_lex_cmp(t.entries[j].id, key.id) > 0 {
            t.entries[j + 1] = t.entries[j];
            j--;
        }
        t.entries[j + 1] = key;
        i++;
    }
}

fn discovery_allowed_count(t: const DiscoveryTable&) -> i32 {
    var count: i32 = 0;
    for i in t.entries.len {
        if t.entries[i].active && t.entries[i].allowed { count++; }
    }
    return count;
}

// ==================== 4. Disk Auto-Discovery & Manifest Scanning ====================

fn disc_provider_bit(provider: u8) -> u32 {
    if provider > PROVIDER_JAVA_DATAPACK { return 0; }
    let idx: i64 = provider;
    return DISC_PROV_BITS[idx];
}

fn disc_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == 32 || s[a] == 9 || s[a] == 13 || s[a] == 10) { a++; }
    while b > a && (s[b - 1] == 32 || s[b - 1] == 9 || s[b - 1] == 13 || s[b - 1] == 10) { b--; }
    return s[a..b];
}

fn disc_next_line(src: const u8[:], pos: i64&) -> const u8[:] {
    let start = pos;
    while pos < src.len && src[pos] != 10 { pos++; }
    let line = src[start..pos];
    if pos < src.len { pos++; }
    return line;
}

fn disc_strip_hash_comment(line: const u8[:]) -> const u8[:] {
    var in_double = false;
    var in_single = false;
    for i in line.len {
        let c = line[i];
        if c == 34 && !in_single { in_double = !in_double; }
        else if c == 39 && !in_double { in_single = !in_single; }
        else if c == 35 && !in_double && !in_single { return line[..i]; }
    }
    return line;
}

fn disc_unquote(s: const u8[:]) -> const u8[:] {
    let t = disc_trim(s);
    if t.len >= 2 && ((t[0] == 34 && t[t.len - 1] == 34) || (t[0] == 39 && t[t.len - 1] == 39)) {
        return t[1..t.len - 1];
    }
    return t;
}

fn disc_is_safe_entry_name(name: const u8[:]) -> bool {
    if name.len == 0 || (name.len == 1 && name[0] == 46) || (name.len == 2 && name[0] == 46 && name[1] == 46) { return false; }
    for i in name.len { if name[i] < 32 || name[i] == 47 || name[i] == 92 { return false; } }
    return true;
}

fn disc_is_safe_rel_field(path: const u8[:]) -> bool {
    if path.len == 0 || path.len > 128 || path[0] == 47 || path[0] == 92 || disc_has_dotdot(path) { return false; }
    for i in path.len { if path[i] < 32 || path[i] == 92 || path[i] == 58 { return false; } }
    return true;
}

fn disc_join_path(base: const u8[:], child: const u8[:], out: u8[>..]&) {
    out.clear();
    var end = base.len;
    while end > 1 && (base[end - 1] == 47 || base[end - 1] == 92) {
        if end == 3 && base[1] == 58 { break; }
        end--;
    }
    if end == 0 { out.append(child); return; }
    out.append(base[..end]);
    let last = base[end - 1];
    if last != 47 && last != 92 { out.push(47); }
    out.append(child);
}

fn disc_sanitize_id(raw: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    for i in raw.len {
        if out.len >= MAX_EXT_ID_LEN { break; }
        let c = disc_ascii_lower(raw[i]);
        let alnum = (c >= 97 && c <= 122) || (c >= 48 && c <= 57);
        if out.len == 0 { if alnum { out.push(c); } continue; }
        if alnum || c == 95 || c == 45 { out.push(c); }
        else if c == 46 { out.push(if out[out.len - 1] == 46 { 95 } else { 46 }); }
        else if out[out.len - 1] != 95 { out.push(95); }
    }
    return disc_is_valid_ext_id(out);
}

fn disc_append_uint_32(dst: u8[..32]&, val: i64) {
    if val < 0 || dst.len >= 32 { return; }
    if val == 0 { dst.push(48); return; }
    var rev: u8[..24] = [];
    var n = val;
    while n > 0 && rev.len < 24 { rev.push(48 + (n % 10) as u8); n = n / 10; }
    var i = rev.len;
    while i > 0 && dst.len < 32 { i--; dst.push(rev[i]); }
}

fn disc_parse_u32(s: const u8[:], out_val: u32&) -> bool {
    let t = disc_trim(s);
    if t.len == 0 { return false; }
    var acc:  i64 = 0;
    var pos:  i64 = 0;
    var base: i64 = 10;
    if t.len >= 3 && t[0] == 48 && (t[1] == 120 || t[1] == 88) { base = 16; pos = 2; }
    while pos < t.len {
        let c = t[pos];
        var d: i64 = -1;
        if c >= 48 && c <= 57 { d = c - 48; }
        else if base == 16 && c >= 97 && c <= 102 { d = c - 87; }
        else if base == 16 && c >= 65 && c <= 70 { d = c - 55; }
        else { return false; }
        acc = acc * base + d;
        if acc > 4294967295 { return false; }
        pos++;
    }
    out_val = acc as u32;
    return true;
}

fn disc_parse_provider_token(val: const u8[:], is_sidecar_out: bool&) -> u8 {
    let t = disc_unquote(val);
    if disc_eq_ci(t, "native") { return PROVIDER_NATIVE; }
    if disc_eq_ci(t, "sidecar") { is_sidecar_out = true; return PROVIDER_NATIVE; }
    if disc_eq_ci(t, "bukkit") || disc_eq_ci(t, "paper") || disc_eq_ci(t, "spigot") || disc_eq_ci(t, "sponge") { return PROVIDER_BUKKIT; }
    if disc_eq_ci(t, "fabric") || disc_eq_ci(t, "quilt") { return PROVIDER_FABRIC; }
    if disc_eq_ci(t, "forge") || disc_eq_ci(t, "neoforge") { return PROVIDER_FORGE; }
    if disc_eq_ci(t, "nukkit") { return PROVIDER_NUKKIT; }
    if disc_eq_ci(t, "pocketmine") || disc_eq_ci(t, "pmmp") { return PROVIDER_POCKETMINE; }
    if disc_eq_ci(t, "dragonfly") { return PROVIDER_DRAGONFLY; }
    if disc_eq_ci(t, "endstone") { return PROVIDER_ENDSTONE; }
    if disc_eq_ci(t, "levilamina") { return PROVIDER_LEVILAMINA; }
    if disc_eq_ci(t, "bedrock_addon") || disc_eq_ci(t, "bedrock-addon") || disc_eq_ci(t, "bedrockaddons") { return PROVIDER_BEDROCK_ADDON; }
    if disc_eq_ci(t, "java_datapack") || disc_eq_ci(t, "java-datapack") || disc_eq_ci(t, "javadatapacks") || disc_eq_ci(t, "datapack") { return PROVIDER_JAVA_DATAPACK; }
    return PROVIDER_UNKNOWN;
}

fn disc_apply_ext_str_field(key: const u8[:], uval: const u8[:], out: DiskExtensionMeta&, unsafe_path: bool&) -> bool {
    if disc_eq_ci(key, "id") { copy_ext_64(out.id, uval); return true; }
    if disc_eq_ci(key, "name") { copy_ext_64(out.name, uval); return true; }
    if disc_eq_ci(key, "version") { copy_ext_32(out.version, uval); return true; }
    if disc_eq_ci(key, "apiVersion") || disc_eq_ci(key, "api_version") { copy_ext_32(out.api_version, uval); return true; }
    if disc_eq_ci(key, "provider") { out.provider = disc_parse_provider_token(uval, out.is_sidecar); return true; }
    if disc_eq_ci(key, "entry") || disc_eq_ci(key, "entrypoint") || disc_eq_ci(key, "main") {
        if uval.len > 0 && !disc_is_safe_rel_field(uval) { unsafe_path = true; return false; }
        copy_ext_128(out.entry, uval);
        return true;
    }
    if disc_eq_ci(key, "dataFile") || disc_eq_ci(key, "data_file") {
        if uval.len > 0 && !disc_is_safe_rel_field(uval) { unsafe_path = true; return false; }
        copy_ext_128(out.data_file, uval);
        return true;
    }
    if disc_eq_ci(key, "ipc.runtime") { copy_ext_32(out.ipc_runtime, uval); return true; }
    if disc_eq_ci(key, "ipc.protocol") { copy_ext_64(out.ipc_protocol, uval); return true; }
    return false;
}

// Parses `extension.yml` / `extension.yaml` including nested `ipc.runtime` and `ipc.protocol`.
fn disc_parse_extension_yml(text: const u8[:], out: DiskExtensionMeta&) -> bool {
    var saw_kv = false;
    var unsafe_path = false;
    var section:    i32 = 0; // 0 = top-level, 1 = ipc, 2 = other nested map/list
    var ipc_indent: i64 = 0;
    var pos:        i64 = 0;

    while pos < text.len {
        let raw_line = disc_strip_hash_comment(disc_next_line(text, pos));
        var indent: i64 = 0;
        var start:  i64 = 0;
        while start < raw_line.len && (raw_line[start] == 32 || raw_line[start] == 9) {
            indent += if raw_line[start] == 9 { 2 } else { 1 };
            start++;
        }
        let line = disc_trim(raw_line[start..]);
        if line.len == 0 { continue; }
        if indent == 0 { section = 0; ipc_indent = 0; }
        if line[0] == 45 && (line.len == 1 || line[1] == 32 || line[1] == 9) { continue; }
        var colon: i64 = -1;
        for i in line.len { if line[i] == 58 { colon = i; break; } }
        if colon <= 0 { continue; }
        let key = disc_trim(line[..colon]);
        let val = disc_trim(line[colon + 1..]);

        if indent == 0 {
            if val.len == 0 { section = if disc_eq_ci(key, "ipc") { 1 } else { 2 }; ipc_indent = 0; continue; }
            let uval = disc_unquote(val);
            if disc_eq_ci(key, "capabilityMask") || disc_eq_ci(key, "capability_mask") {
                var mask: u32 = 0;
                if disc_parse_u32(uval, mask) { out.capability_mask = mask; out.has_cap_mask = true; saw_kv = true; }
            } else if disc_apply_ext_str_field(key, uval, out, unsafe_path) { saw_kv = true; }
            else if unsafe_path { return false; }
        } else if section == 1 {
            if ipc_indent == 0 { ipc_indent = indent; }
            if indent == ipc_indent && val.len > 0 {
                let uval = disc_unquote(val);
                if disc_eq_ci(key, "runtime") { copy_ext_32(out.ipc_runtime, uval); saw_kv = true; }
                else if disc_eq_ci(key, "protocol") { copy_ext_64(out.ipc_protocol, uval); saw_kv = true; }
            }
        }
    }
    if !saw_kv { return false; }
    if out.provider == PROVIDER_UNKNOWN { out.provider = PROVIDER_NATIVE; }
    if out.ipc_runtime.len > 0 || out.ipc_protocol.len > 0 { out.is_sidecar = true; }
    out.kind = if out.is_sidecar { DISC_KIND_SIDECAR } else if out.provider == PROVIDER_NATIVE { DISC_KIND_NATIVE } else { DISC_KIND_PLUGIN_FOLDER };
    return true;
}

// ==================== Compact Iterative JSON & KV Helpers ====================

fn disc_json_skip_ws(src: const u8[:], pos: i64&) {
    while pos < src.len && (src[pos] == 32 || src[pos] == 9 || src[pos] == 10 || src[pos] == 13) { pos++; }
}

fn disc_json_read_str(src: const u8[:], pos: i64&, out: u8[..128]&, capture: bool) -> bool {
    if capture { out.clear(); }
    disc_json_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 34 { return false; }
    pos++;
    while pos < src.len {
        let c = src[pos];
        pos++;
        if c == 34 { return true; }
        if c == 92 {
            if pos >= src.len { return false; }
            let esc = src[pos];
            pos++;
            if esc == 117 { if pos + 4 > src.len { return false; } pos += 4; continue; }
            if capture && out.len < 128 { out.push(if esc == 110 || esc == 114 || esc == 116 { 32 } else { esc }); }
            continue;
        }
        if capture && out.len < 128 { out.push(c); }
    }
    return false;
}

fn disc_json_read_int(src: const u8[:], pos: i64&, out_val: i64&) -> bool {
    disc_json_skip_ws(src, pos);
    let saved = pos;
    var neg = false;
    if pos < src.len && src[pos] == 45 { neg = true; pos++; }
    if pos >= src.len || src[pos] < 48 || src[pos] > 57 { pos = saved; return false; }
    var acc: i64 = 0;
    while pos < src.len && src[pos] >= 48 && src[pos] <= 57 {
        let digit: i64 = src[pos] - 48;
        if acc <= 4294967295 { acc = acc * 10 + digit; }
        pos++;
    }
    if pos < src.len {
        let next = src[pos];
        if next != 32 && next != 9 && next != 10 && next != 13 && next != 44 && next != 125 && next != 93 {
            pos = saved;
            return false;
        }
    }
    out_val = if neg { -acc } else { acc };
    return true;
}

fn disc_json_skip_value(src: const u8[:], pos: i64&) -> bool {
    disc_json_skip_ws(src, pos);
    if pos >= src.len { return false; }
    var dummy: u8[..128] = "";
    let first = src[pos];
    if first == 34 { return disc_json_read_str(src, pos, dummy, false); }
    if first == 123 || first == 91 {
        var depth: i32 = 0;
        while pos < src.len {
            let c = src[pos];
            if c == 34 { if !disc_json_read_str(src, pos, dummy, false) { return false; } continue; }
            if c == 123 || c == 91 { depth++; if depth > DISC_MAX_JSON_DEPTH { return false; } }
            else if c == 125 || c == 93 { depth--; if depth == 0 { pos++; return true; } }
            pos++;
        }
        return false;
    }
    let start = pos;
    while pos < src.len {
        let c = src[pos];
        if c == 32 || c == 9 || c == 10 || c == 13 || c == 44 || c == 125 || c == 93 { break; }
        pos++;
    }
    return pos > start;
}

fn disc_json_next_kv(src: const u8[:], pos: i64&, key: u8[..128]&) -> bool {
    disc_json_skip_ws(src, pos);
    if pos < src.len && src[pos] == 44 { pos++; disc_json_skip_ws(src, pos); }
    if pos >= src.len || src[pos] == 125 { if pos < src.len { pos++; } return false; }
    if !disc_json_read_str(src, pos, key, true) { return false; }
    disc_json_skip_ws(src, pos);
    if pos >= src.len || src[pos] != 58 { return false; }
    pos++;
    disc_json_skip_ws(src, pos);
    return true;
}

// Parses Java `pack.mcmeta` (`is_bedrock=false`) or Bedrock `manifest.json` (`is_bedrock=true`).
fn disc_parse_pack_json(text: const u8[:], is_bedrock: bool, out: DiskExtensionMeta&) -> bool {
    var pos: i64 = 0;
    disc_json_skip_ws(text, pos);
    if pos >= text.len || text[pos] != 123 { return false; }
    pos++;
    var found = false;
    var key: u8[..128] = "";
    var val: u8[..128] = "";
    let section_key: const u8[:] = if is_bedrock { "header" } else { "pack" };
    while disc_json_next_kv(text, pos, key) {
        var iv: i64 = 0;
        if is_bedrock && disc_eq_ci(key, "format_version") {
            if disc_json_read_int(text, pos, iv) {
                if iv > 0 {
                    out.api_version.clear();
                    disc_append_uint_32(out.api_version, iv);
                }
            } else if !disc_json_skip_value(text, pos) { break; }
        } else if disc_eq_ci(key, section_key) && pos < text.len && text[pos] == 123 {
            found = true;
            pos++;
            while disc_json_next_kv(text, pos, key) {
                var pf: i64 = 0;
                if !is_bedrock && disc_eq_ci(key, "pack_format") {
                    if disc_json_read_int(text, pos, pf) {
                        if pf > 0 {
                            out.api_version.clear();
                            disc_append_uint_32(out.api_version, pf);
                        }
                    } else if !disc_json_skip_value(text, pos) { break; }
                } else if ((is_bedrock && disc_eq_ci(key, "name")) || (!is_bedrock && disc_eq_ci(key, "description")))
                    && pos < text.len && text[pos] == 34 {
                    if disc_json_read_str(text, pos, val, true) && val.len > 0 { copy_ext_64(out.name, val); }
                } else if is_bedrock && disc_eq_ci(key, "version") && pos < text.len && text[pos] == 91 {
                    pos++;
                    var parts: i64[..4] = [];
                    while pos < text.len {
                        disc_json_skip_ws(text, pos);
                        if pos < text.len && text[pos] == 44 { pos++; continue; }
                        if pos >= text.len || text[pos] == 93 { if pos < text.len { pos++; } break; }
                        var v: i64 = 0;
                        if disc_json_read_int(text, pos, v) {
                            if v >= 0 && parts.len < 4 { parts.push(v); }
                        } else if !disc_json_skip_value(text, pos) { break; }
                    }
                    if parts.len >= 3 {
                        out.version.clear();
                        disc_append_uint_32(out.version, parts[0]);
                        if out.version.len < 32 { out.version.push(46); }
                        disc_append_uint_32(out.version, parts[1]);
                        if out.version.len < 32 { out.version.push(46); }
                        disc_append_uint_32(out.version, parts[2]);
                    }
                } else if is_bedrock && disc_eq_ci(key, "version") && pos < text.len && text[pos] == 34 {
                    if disc_json_read_str(text, pos, val, true) && val.len > 0 { copy_ext_32(out.version, val); }
                } else if !disc_json_skip_value(text, pos) { break; }
            }
        } else if !disc_json_skip_value(text, pos) { break; }
    }
    return found;
}

fn disc_parse_json_ext_meta(text: const u8[:], out: DiskExtensionMeta&) -> bool {
    var pos: i64 = 0;
    disc_json_skip_ws(text, pos);
    if pos >= text.len || text[pos] != 123 { return false; }
    pos++;
    var saw = false;
    var unsafe_path = false;
    var key: u8[..128] = "";
    var val: u8[..128] = "";
    while disc_json_next_kv(text, pos, key) {
        if pos < text.len && text[pos] == 34 {
            if !disc_json_read_str(text, pos, val, true) { break; }
            if disc_apply_ext_str_field(key, val, out, unsafe_path) { saw = true; }
            else if unsafe_path { return false; }
        } else if disc_eq_ci(key, "capabilityMask") || disc_eq_ci(key, "capability_mask") {
            var iv: i64 = 0;
            if disc_json_read_int(text, pos, iv) {
                if iv >= 0 && iv <= 4294967295 {
                    out.capability_mask = iv as u32;
                    out.has_cap_mask = true;
                    saw = true;
                }
            } else if !disc_json_skip_value(text, pos) { break; }
        } else if disc_eq_ci(key, "ipc") && pos < text.len && text[pos] == 123 {
            pos++;
            while disc_json_next_kv(text, pos, key) {
                if pos < text.len && text[pos] == 34 && disc_json_read_str(text, pos, val, true) {
                    if disc_eq_ci(key, "runtime") { copy_ext_32(out.ipc_runtime, val); saw = true; }
                    else if disc_eq_ci(key, "protocol") { copy_ext_64(out.ipc_protocol, val); saw = true; }
                } else if !disc_json_skip_value(text, pos) { break; }
            }
        } else if !disc_json_skip_value(text, pos) { break; }
    }
    if out.ipc_runtime.len > 0 || out.ipc_protocol.len > 0 { out.is_sidecar = true; }
    return saw;
}

fn disc_parse_simple_kv_meta(text: const u8[:], sep: u8, out: DiskExtensionMeta&) {
    var pos: i64 = 0;
    while pos < text.len {
        let line = disc_trim(disc_strip_hash_comment(disc_next_line(text, pos)));
        if line.len == 0 || line[0] == 91 || line[0] == 45 { continue; }
        var idx: i64 = -1;
        for i in line.len { if line[i] == sep { idx = i; break; } }
        if idx <= 0 { continue; }
        let key = disc_trim(line[..idx]);
        let val = disc_unquote(line[idx + 1..]);
        if val.len == 0 { continue; }
        if (disc_eq_ci(key, "id") || disc_eq_ci(key, "modId")) && out.id.len == 0 { let _ = disc_sanitize_id(val, out.id); }
        else if (disc_eq_ci(key, "name") || disc_eq_ci(key, "displayName")) && out.name.len == 0 { copy_ext_64(out.name, val); }
        else if disc_eq_ci(key, "version") && out.version.len == 0 { copy_ext_32(out.version, val); }
        else if (disc_eq_ci(key, "api-version") || disc_eq_ci(key, "apiVersion") || disc_eq_ci(key, "api")) && out.api_version.len == 0 { copy_ext_32(out.api_version, val); }
    }
}

// ==================== Directory Scan & Result Management ====================

fn disk_scan_reset(res: DiskScanResult&) {
    res.items.clear();
    res.dirs_scanned = 0;
    res.skipped_dup = 0;
    res.skipped_mode = 0;
    res.skipped_invalid = 0;
    res.overflow_count = 0;
}

fn disk_scan_find_by_id(res: const DiskScanResult&, id: const u8[:]) -> i32 {
    if id.len == 0 { return -1; }
    for i in res.items.len {
        if res.items[i].active && disc_lex_cmp(res.items[i].id, id) == 0 { return i as i32; }
    }
    return -1;
}

fn disk_scan_sort_range(res: DiskScanResult&, start: i64, end: i64) {
    let hi = if end < res.items.len { end } else { res.items.len };
    let lo = if start > 0 { start } else { 0 };
    var i = lo + 1;
    while i < hi {
        let key = res.items[i];
        var j = i - 1;
        while j >= lo && disc_lex_cmp(res.items[j].id, key.id) > 0 {
            res.items[j + 1] = res.items[j];
            j--;
        }
        res.items[j + 1] = key;
        i++;
    }
}

fn disc_read_bounded(path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    return file_exists(path) && read_file(path, 0, DISC_MAX_MANIFEST_BYTES, out) > 0;
}

fn disc_add_scanned_item(res: DiskScanResult&, item: DiskExtensionMeta, server_mode: const u8[:]) -> bool {
    if !disc_is_valid_ext_id(item.id) || item.provider == PROVIDER_UNKNOWN { res.skipped_invalid++; return false; }
    if disk_scan_find_by_id(res, item.id) >= 0 { res.skipped_dup++; return false; }
    if !is_provider_allowed_in_mode(item.provider, server_mode) { res.skipped_mode++; return false; }
    if res.items.len >= DISCOVERY_MAX_ENTRIES { res.overflow_count++; return false; }
    res.items.push(item);
    return true;
}

fn disc_probe_file(sub_path: const u8[:], rel: const u8[:], out_path: u8[>..]&) -> bool {
    disc_join_path(sub_path, rel, out_path);
    return out_path.len <= 128 && file_exists(out_path);
}

fn disc_probe_std_manifest(sub_path: const u8[:], mpath: u8[>..]&, sep: u8&) -> u8 {
    sep = 58;
    if disc_probe_file(sub_path, "plugin.yml", mpath) || disc_probe_file(sub_path, "paper-plugin.yml", mpath) { return PROVIDER_BUKKIT; }
    if disc_probe_file(sub_path, "nukkit.yml", mpath) { return PROVIDER_NUKKIT; }
    if disc_probe_file(sub_path, "pocketmine.yml", mpath) { return PROVIDER_POCKETMINE; }
    sep = 61;
    if disc_probe_file(sub_path, "mods.toml", mpath) || disc_probe_file(sub_path, "neoforge.mods.toml", mpath)
        || disc_probe_file(sub_path, "META-INF/mods.toml", mpath) || disc_probe_file(sub_path, "META-INF/neoforge.mods.toml", mpath) { return PROVIDER_FORGE; }
    if disc_probe_file(sub_path, "dragonfly.toml", mpath) { return PROVIDER_DRAGONFLY; }
    sep = 0;
    if disc_probe_file(sub_path, "sponge_plugins.json", mpath) || disc_probe_file(sub_path, "META-INF/sponge_plugins.json", mpath) { return PROVIDER_BUKKIT; }
    return PROVIDER_UNKNOWN;
}

fn disc_finalize_folder(
    meta:     DiskExtensionMeta&, dir_path: const u8[:], subname: const u8[:],
    sub_path: const u8[:], manifest_path: const u8[:], server_mode: const u8[:], res: DiskScanResult&,
) -> bool {
    if meta.id.len == 0 && meta.name.len > 0 { let _ = disc_sanitize_id(meta.name, meta.id); }
    if meta.id.len == 0 { let _ = disc_sanitize_id(subname, meta.id); }
    if meta.name.len == 0 {
        if meta.id.len > 0 { copy_ext_64(meta.name, meta.id); }
        else { copy_ext_64(meta.name, subname); }
    }
    if meta.version.len == 0 { copy_ext_32(meta.version, "1.0.0"); }
    copy_ext_128(meta.source_dir, dir_path);
    copy_ext_128(meta.root_path, sub_path);
    copy_ext_128(meta.manifest_path, manifest_path);
    meta.active = true;
    return disc_add_scanned_item(res, meta, server_mode);
}

fn disc_probe_subdir(
    dir_path:    const u8[:], subname: const u8[:], sub_path: const u8[:],
    server_mode: const u8[:], res: DiskScanResult&, mpath: u8[>..]&, raw: u8[>..]&,
) -> bool {
    var meta = DiskExtensionMeta {};
    // 1. Native / sidecar `extension.yml` or `extension.yaml` (checked BEFORE `manifest.json`!)
    if disc_probe_file(sub_path, "extension.yml", mpath) || disc_probe_file(sub_path, "extension.yaml", mpath) {
        if !disc_read_bounded(mpath, raw) || !disc_parse_extension_yml(raw, meta) { res.skipped_invalid++; return false; }
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    // 2. Native JSON descriptor
    if disc_probe_file(sub_path, "livingworld.ext.json", mpath) || disc_probe_file(sub_path, "lw_plugin.json", mpath) {
        meta.provider = PROVIDER_NATIVE;
        if !disc_read_bounded(mpath, raw) || !disc_parse_json_ext_meta(raw, meta) { res.skipped_invalid++; return false; }
        if meta.provider == PROVIDER_UNKNOWN { meta.provider = PROVIDER_NATIVE; }
        meta.kind = if meta.is_sidecar { DISC_KIND_SIDECAR } else { DISC_KIND_NATIVE };
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    // 3. Fabric / Quilt JSON descriptors
    if disc_probe_file(sub_path, "fabric.mod.json", mpath) || disc_probe_file(sub_path, "quilt.mod.json", mpath) {
        meta.kind = DISC_KIND_PLUGIN_FOLDER;
        if disc_read_bounded(mpath, raw) { let _ = disc_parse_json_ext_meta(raw, meta); }
        meta.provider = PROVIDER_FABRIC;
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    // 4. Standard YAML/TOML/Sponge plugin & mod folder descriptors
    var sep: u8 = 0;
    let std_prov = disc_probe_std_manifest(sub_path, mpath, sep);
    if std_prov != PROVIDER_UNKNOWN {
        meta.provider = std_prov;
        meta.kind = DISC_KIND_PLUGIN_FOLDER;
        if sep != 0 && disc_read_bounded(mpath, raw) { disc_parse_simple_kv_meta(raw, sep, meta); }
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    // 5. Java Data Pack (`pack.mcmeta`)
    if disc_probe_file(sub_path, "pack.mcmeta", mpath) {
        meta.provider = PROVIDER_JAVA_DATAPACK;
        meta.kind = DISC_KIND_JAVA_DATAPACK;
        let _ = disc_sanitize_id(subname, meta.id);
        if disc_read_bounded(mpath, raw) { let _ = disc_parse_pack_json(raw, false, meta); }
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    // 6. Bedrock Add-on (`manifest.json` or bundle `behavior_pack/` / `resource_pack/`)
    if disc_probe_file(sub_path, "manifest.json", mpath)
        || disc_probe_file(sub_path, "behavior_pack/manifest.json", mpath)
        || disc_probe_file(sub_path, "resource_pack/manifest.json", mpath) {
        meta.provider = PROVIDER_BEDROCK_ADDON;
        meta.kind = DISC_KIND_BEDROCK_ADDON;
        let _ = disc_sanitize_id(subname, meta.id);
        if disc_read_bounded(mpath, raw) { let _ = disc_parse_pack_json(raw, true, meta); }
        return disc_finalize_folder(meta, dir_path, subname, sub_path, mpath, server_mode, res);
    }
    return false;
}

fn disc_detect_archive_provider(filename: const u8[:], dir_kind: u8, enabled_provider_mask: u32) -> u8 {
    if (filename.len > 7 && disc_ends_with_ci(filename, ".mcpack")) || (filename.len > 8 && disc_ends_with_ci(filename, ".mcaddon")) {
        return if dir_kind == DISC_DIR_EXTENSIONS || dir_kind == DISC_DIR_ADDONS { PROVIDER_BEDROCK_ADDON } else { PROVIDER_UNKNOWN };
    }
    if filename.len > 5 && disc_ends_with_ci(filename, ".phar") {
        return if dir_kind == DISC_DIR_EXTENSIONS || dir_kind == DISC_DIR_PLUGINS { PROVIDER_POCKETMINE } else { PROVIDER_UNKNOWN };
    }
    if filename.len > 4 && disc_ends_with_ci(filename, ".jar") {
        if dir_kind == DISC_DIR_MODS {
            let forge_only = (enabled_provider_mask & disc_provider_bit(PROVIDER_FORGE)) != 0 && (enabled_provider_mask & disc_provider_bit(PROVIDER_FABRIC)) == 0;
            return if forge_only { PROVIDER_FORGE } else { PROVIDER_FABRIC };
        }
        if dir_kind == DISC_DIR_PLUGINS {
            let nukkit_only = (enabled_provider_mask & disc_provider_bit(PROVIDER_NUKKIT)) != 0 && (enabled_provider_mask & disc_provider_bit(PROVIDER_BUKKIT)) == 0;
            return if nukkit_only { PROVIDER_NUKKIT } else { PROVIDER_BUKKIT };
        }
        return if dir_kind == DISC_DIR_EXTENSIONS { PROVIDER_BUKKIT } else { PROVIDER_UNKNOWN };
    }
    if filename.len > 4 && disc_ends_with_ci(filename, ".zip") {
        if dir_kind == DISC_DIR_DATAPACKS { return PROVIDER_JAVA_DATAPACK; }
        if dir_kind == DISC_DIR_ADDONS { return PROVIDER_BEDROCK_ADDON; }
        if dir_kind == DISC_DIR_EXTENSIONS && disc_contains_ci(filename, "datapack") { return PROVIDER_JAVA_DATAPACK; }
    }
    return PROVIDER_UNKNOWN;
}

// Scans one directory in two deterministic passes (subdirectories before archives so unpacked
// folders win on ID collision). Skips gracefully and returns 0 if `dir_path` is absent.
fn discovery_scan_dir(
    dir_path:              const u8[:], dir_kind: u8, server_mode: const u8[:],
    enabled_provider_mask: u32, res: DiskScanResult&,
) -> u32 {
    if dir_path.len == 0 || dir_path.len > 128 || disc_has_dotdot(dir_path) || !is_dir(dir_path) { return 0; }
    var listing: u8[>..] = [];
    if !list_dir(dir_path, listing) { return 0; }
    res.dirs_scanned++;
    var added:    u32     = 0;
    var sub_path: u8[>..] = [];
    var mpath:    u8[>..] = [];
    var raw:      u8[>..] = [];
    for pass in 2 {
        var pos: i64 = 0;
        while pos < listing.len {
            let name = disc_trim(disc_next_line(listing, pos));
            if !disc_is_safe_entry_name(name) { continue; }
            disc_join_path(dir_path, name, sub_path);
            if sub_path.len > 128 { continue; }
            let entry_is_dir = is_dir(sub_path);
            if pass == 0 {
                if entry_is_dir && disc_probe_subdir(dir_path, name, sub_path, server_mode, res, mpath, raw) { added++; }
            } else if !entry_is_dir {
                let prov = disc_detect_archive_provider(name, dir_kind, enabled_provider_mask);
                if prov == PROVIDER_UNKNOWN { continue; }
                var dot: i64 = -1;
                for i in name.len { if name[i] == 46 { dot = i; } }
                let stem = if dot <= 0 { name } else { name[..dot] };
                var meta = DiskExtensionMeta {};
                if !disc_sanitize_id(stem, meta.id) { res.skipped_invalid++; continue; }
                copy_ext_64(meta.name, stem);
                copy_ext_32(meta.version, "1.0.0");
                copy_ext_128(meta.source_dir, dir_path);
                copy_ext_128(meta.root_path, sub_path);
                copy_ext_128(meta.manifest_path, sub_path);
                meta.provider = prov;
                meta.kind = DISC_KIND_ARCHIVE;
                meta.is_archive = true;
                meta.active = true;
                if disc_add_scanned_item(res, meta, server_mode) { added++; }
            }
        }
    }
    return added;
}
