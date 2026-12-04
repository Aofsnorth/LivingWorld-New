// Zero-heap deterministic extension auto-discovery and serverMode compatibility gating.
//
// Public invariants:
// - Hard DAG rule: zero cross-layer `src/` imports (`std` + sibling `plugin.types` only).
// - All structures use fixed-capacity inline storage (`DISCOVERY_MAX_ENTRIES = 64`), zero heap.
// - `is_provider_allowed_in_mode` enforces M1 edition isolation (`java`, `bedrock`, `crossplay`).
// - `discovery_sort_by_id` produces a deterministic lexicographic ordering by extension `id`.
namespace plugin;

import std;
import plugin.types;

// ==================== Constants & Error Codes ====================

const DISCOVERY_MAX_ENTRIES: i64 = 64;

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

fn disc_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn disc_copy_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn disc_basename(path: const u8[:], out: u8[..64]&) {
    out.clear();
    if path.len == 0 { return; }
    var start: i64 = 0;
    for i in path.len {
        if path[i] == 47 || path[i] == 92 {
            start = i + 1;
        }
    }
    let rem = path.len - start;
    let n = if rem < 64 { rem } else { 64 };
    for i in n { out.push(path[start + i]); }
}

// ==================== 1. Provider Auto-Detection ====================

// Detects extension provider kind from a manifest filename or path (case-insensitive).
fn discovery_detect_provider(filename: const u8[:]) -> u8 {
    if filename.len == 0 { return PROVIDER_UNKNOWN; }
    var base: u8[..64] = "";
    disc_basename(filename, base);
    if base.len == 0 { return PROVIDER_UNKNOWN; }

    // Java plugin & mod descriptors
    if disc_eq_ci(base, "plugin.yml") || disc_eq_ci(base, "paper-plugin.yml") || disc_eq_ci(base, "sponge_plugins.json") {
        return PROVIDER_BUKKIT;
    }
    if disc_eq_ci(base, "fabric.mod.json") || disc_eq_ci(base, "quilt.mod.json") {
        return PROVIDER_FABRIC;
    }
    if disc_eq_ci(base, "mods.toml") || disc_eq_ci(base, "neoforge.mods.toml") {
        return PROVIDER_FORGE;
    }
    if disc_eq_ci(base, "pack.mcmeta") {
        return PROVIDER_JAVA_DATAPACK;
    }

    // Bedrock plugin, host & addon descriptors
    if disc_eq_ci(base, "nukkit.yml") {
        return PROVIDER_NUKKIT;
    }
    if disc_eq_ci(base, "manifest.json") || disc_ends_with_ci(base, ".mcpack") || disc_ends_with_ci(base, ".mcaddon") {
        return PROVIDER_BEDROCK_ADDON;
    }
    if disc_contains_ci(base, "endstone") || disc_contains_ci(filename, "endstone") {
        return PROVIDER_ENDSTONE;
    }
    if disc_contains_ci(base, "levilamina") || disc_contains_ci(filename, "levilamina") {
        return PROVIDER_LEVILAMINA;
    }
    if disc_eq_ci(base, "pocketmine.yml") || disc_ends_with_ci(base, ".phar") {
        return PROVIDER_POCKETMINE;
    }
    if disc_eq_ci(base, "dragonfly.toml") {
        return PROVIDER_DRAGONFLY;
    }
    if disc_eq_ci(base, "livingworld.ext.json") || disc_eq_ci(base, "lw_plugin.json") {
        return PROVIDER_NATIVE;
    }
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
    return provider == PROVIDER_NATIVE
        || is_java_only_provider(provider)
        || is_bedrock_only_provider(provider);
}

fn is_provider_allowed_in_mode_code(provider: u8, mode_code: u8) -> bool {
    if !is_known_provider(provider) { return false; }
    if mode_code == DISC_MODE_CROSSPLAY { return true; }
    if mode_code == DISC_MODE_JAVA {
        return !is_bedrock_only_provider(provider);
    }
    if mode_code == DISC_MODE_BEDROCK {
        return !is_java_only_provider(provider);
    }
    return false;
}

// Enforces M1 serverMode isolation:
// - `java`: allows native + Java providers, rejects Bedrock-only providers.
// - `bedrock`: allows native + Bedrock providers, rejects Java-only providers.
// - `crossplay`: allows all known providers.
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
        if t.entries[i].active && disc_lex_cmp(t.entries[i].id, id) == 0 {
            return i as i32;
        }
    }
    return -1;
}

// Registers a discovered extension candidate after auto-detecting its provider
// and checking `server_mode` compatibility. Returns index >= 0 or negative `DISC_ERR_*`.
fn discovery_register(
    t:           DiscoveryTable&,
    id:          const u8[:],
    path:        const u8[:],
    filename:    const u8[:],
    server_mode: const u8[:],
) -> i32 {
    if id.len == 0 || id.len > MAX_EXT_ID_LEN || filename.len == 0 {
        return DISC_ERR_INVALID_ARG;
    }
    if discovery_find_by_id(t, id) >= 0 {
        return DISC_ERR_DUPLICATE;
    }
    let provider = discovery_detect_provider(filename);
    if provider == PROVIDER_UNKNOWN {
        t.rejected_unknown_count++;
        return DISC_ERR_UNKNOWN_PROV;
    }
    if !is_provider_allowed_in_mode(provider, server_mode) {
        t.rejected_mode_count++;
        return DISC_ERR_MODE_BLOCKED;
    }
    if t.entries.len >= DISCOVERY_MAX_ENTRIES {
        t.overflow_count++;
        return DISC_ERR_FULL;
    }
    var entry = DiscoveryEntry {};
    disc_copy_64(entry.id, id);
    disc_copy_128(entry.path, path);
    disc_copy_64(entry.filename, filename);
    entry.provider = provider;
    entry.allowed = true;
    entry.active = true;
    let idx = t.entries.len as i32;
    t.entries.push(entry);
    return idx;
}

// In-place deterministic lexicographic insertion sort by `entry.id`.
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
        if t.entries[i].active && t.entries[i].allowed {
            count++;
        }
    }
    return count;
}
