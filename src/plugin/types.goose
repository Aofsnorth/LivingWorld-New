// Edition-agnostic extension lifecycle types, provider kinds, capability bitmasks,
// and zero-heap fixed-capacity manifest/record value structs.
//
// Public invariants:
// - Hard DAG rule: zero imports from any other `src/` package (stdlib only).
// - All structs use fixed-capacity inline storage with zero heap allocations.
// - `ext_state_name` and `provider_name` are total and return `"unknown"` for out-of-range values.
namespace plugin;

import std;

// ==================== Extension Lifecycle States ====================

const EXT_STATE_DISCOVERED: u8 = 0;
const EXT_STATE_VALIDATED:  u8 = 1;
const EXT_STATE_RESOLVED:   u8 = 2;
const EXT_STATE_LOADED:     u8 = 3;
const EXT_STATE_ENABLED:    u8 = 4;
const EXT_STATE_DISABLED:   u8 = 5;
const EXT_STATE_FAILED:     u8 = 6;
const EXT_STATE_UNLOADED:   u8 = 7;

fn ext_state_name(state: u8) -> const u8[:] {
    if state == EXT_STATE_DISCOVERED { return "discovered"; }
    if state == EXT_STATE_VALIDATED { return "validated"; }
    if state == EXT_STATE_RESOLVED { return "resolved"; }
    if state == EXT_STATE_LOADED { return "loaded"; }
    if state == EXT_STATE_ENABLED { return "enabled"; }
    if state == EXT_STATE_DISABLED { return "disabled"; }
    if state == EXT_STATE_FAILED { return "failed"; }
    if state == EXT_STATE_UNLOADED { return "unloaded"; }
    return "unknown";
}

// ==================== Extension Provider Kinds ====================

const PROVIDER_NATIVE:        u8 = 0;
const PROVIDER_BUKKIT:        u8 = 1;
const PROVIDER_FABRIC:        u8 = 2;
const PROVIDER_FORGE:         u8 = 3;
const PROVIDER_NUKKIT:        u8 = 4;
const PROVIDER_POCKETMINE:    u8 = 5;
const PROVIDER_DRAGONFLY:     u8 = 6;
const PROVIDER_ENDSTONE:      u8 = 7;
const PROVIDER_LEVILAMINA:    u8 = 8;
const PROVIDER_BEDROCK_ADDON: u8 = 9;
const PROVIDER_JAVA_DATAPACK: u8 = 10;
const PROVIDER_UNKNOWN:       u8 = 255;

fn provider_name(kind: u8) -> const u8[:] {
    if kind == PROVIDER_NATIVE { return "native"; }
    if kind == PROVIDER_BUKKIT { return "bukkit"; }
    if kind == PROVIDER_FABRIC { return "fabric"; }
    if kind == PROVIDER_FORGE { return "forge"; }
    if kind == PROVIDER_NUKKIT { return "nukkit"; }
    if kind == PROVIDER_POCKETMINE { return "pocketmine"; }
    if kind == PROVIDER_DRAGONFLY { return "dragonfly"; }
    if kind == PROVIDER_ENDSTONE { return "endstone"; }
    if kind == PROVIDER_LEVILAMINA { return "levilamina"; }
    if kind == PROVIDER_BEDROCK_ADDON { return "bedrock_addon"; }
    if kind == PROVIDER_JAVA_DATAPACK { return "java_datapack"; }
    return "unknown";
}

// ==================== Capability Bitmask Flags ====================

const CAP_COMMANDS:       u32 = 1;
const CAP_EVENTS:         u32 = 2;
const CAP_WORLD_READ:     u32 = 4;
const CAP_WORLD_WRITE:    u32 = 8;
const CAP_ENTITIES:       u32 = 16;
const CAP_INVENTORY:      u32 = 32;
const CAP_PACKETS:        u32 = 64;
const CAP_CUSTOM_CONTENT: u32 = 128;
const CAP_FILESYSTEM:     u32 = 256;
const CAP_NETWORK:        u32 = 512;
const CAP_SCHEDULER:      u32 = 1024;
const CAP_ALL_MASK:       u32 = 2047;

fn has_capability(mask: u32, cap: u32) -> bool {
    if cap == 0 || (cap & (~CAP_ALL_MASK)) != 0 {
        return false;
    }
    return (mask & cap) == cap;
}

// ==================== Fixed-Capacity Value Structs ====================

const MAX_EXT_ID_LEN:    i64 = 63;
const MAX_EXT_DEPS:      i64 = 16;
const MAX_EXT_CONFLICTS: i64 = 8;

struct DependencySpec {
    id:       u8[..64] = "",
    optional: bool     = false,
}

struct ExtensionManifest {
    id:             u8[..64]             = "",
    name:           u8[..64]             = "",
    version:        u8[..32]             = "",
    api_version:    u8[..32]             = "",
    provider:       u8                   = PROVIDER_NATIVE,
    capabilities:   u32                  = 0,
    deps:           DependencySpec[..16] = [],
    dep_count:      u8                   = 0,
    conflicts:      u8[..64][..8]        = [],
    conflict_count: u8                   = 0,
}

struct ExtensionRecord {
    manifest:     ExtensionManifest = ExtensionManifest {},
    state:        u8                = EXT_STATE_DISCOVERED,
    granted_caps: u32               = 0,
    fault_count:  u16               = 0,
    last_error:   u8[..128]         = "",
}

// ==================== Bounded Copy Helpers ====================

fn utf8_safe_prefix_len(src: const u8[:], max_bytes: i64) -> i64 {
    if max_bytes <= 0 { return 0; }
    if src.len <= max_bytes { return src.len; }
    var end = max_bytes;
    if ((src[end] as u32) & 0xC0) == 0x80 {
        var back: i64 = 0;
        while end > 0 && back < 3 && ((src[end - 1] as u32) & 0xC0) == 0x80 {
            end--;
            back++;
        }
        if end > 0 {
            let lead = src[end - 1] as u32;
            var seq_len: i64 = 1;
            if (lead & 0xE0) == 0xC0 { seq_len = 2; }
            else if (lead & 0xF0) == 0xE0 { seq_len = 3; }
            else if (lead & 0xF8) == 0xF0 { seq_len = 4; }
            if seq_len > 1 && (end - 1 + seq_len) > max_bytes {
                return end - 1;
            }
        }
    }
    return max_bytes;
}

fn copy_ext_32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = utf8_safe_prefix_len(src, 32);
    for i in n { dst.push(src[i]); }
}

fn copy_ext_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = utf8_safe_prefix_len(src, 64);
    for i in n { dst.push(src[i]); }
}

fn copy_ext_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = utf8_safe_prefix_len(src, 128);
    for i in n { dst.push(src[i]); }
}
