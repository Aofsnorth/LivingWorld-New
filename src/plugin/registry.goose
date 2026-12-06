// Fixed-capacity extension content registry for blocks, items, entities, recipes,
// loot tables, commands, and custom messaging channels.
//
// Public invariants:
// - Leaf plugin-layer module: zero imports from other `src/` packages.
// - Zero heap allocation: all entries reside in fixed-capacity inline storage (`MAX_CONTENT_ENTRIES = 256`).
// - Rejects `"minecraft"` namespace unless `allow_minecraft_override` is explicitly enabled.
// - Rejects duplicate active `(kind, namespace, key)` registrations to prevent ownership conflicts.
namespace plugin;

import std;

const CONTENT_BLOCK:      u8 = 0;
const CONTENT_ITEM:       u8 = 1;
const CONTENT_ENTITY:     u8 = 2;
const CONTENT_RECIPE:     u8 = 3;
const CONTENT_LOOT_TABLE: u8 = 4;
const CONTENT_COMMAND:    u8 = 5;
const CONTENT_CHANNEL:    u8 = 6;
const CONTENT_KIND_MAX:   u8 = 6;

const MAX_CONTENT_ENTRIES: i64 = 256;

const REG_ERR_INVALID_ARG:        i32 = -1;
const REG_ERR_RESERVED_NAMESPACE: i32 = -2;
const REG_ERR_DUPLICATE:          i32 = -3;
const REG_ERR_FULL:               i32 = -4;

struct ContentEntry {
    ns:        u8[..32] = "",
    key:       u8[..64] = "",
    kind:      u8       = 0,
    owner_idx: u16      = 0,
    active:    bool     = false,
}

struct ContentRegistry {
    entries:                  ContentEntry[..256] = [],
    allow_minecraft_override: bool                = false,
}

fn ascii_lower(b: u8) -> u8 {
    if b >= 65 && b <= 90 {
        return b + 32;
    }
    return b;
}

fn bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len {
        return false;
    }
    for i in a.len {
        if a[i] != b[i] {
            return false;
        }
    }
    return true;
}

fn bytes_eq_ignore_case(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len {
        return false;
    }
    for i in a.len {
        if ascii_lower(a[i]) != ascii_lower(b[i]) {
            return false;
        }
    }
    return true;
}

fn is_valid_ns_char(b: u8) -> bool {
    return (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95 || b == 45 || b == 46;
}

fn is_valid_key_char(b: u8) -> bool {
    return is_valid_ns_char(b) || b == 47;
}

fn is_valid_namespace(ns: const u8[:]) -> bool {
    if ns.len == 0 || ns.len > 32 {
        return false;
    }
    if ns[0] == 46 || ns[ns.len - 1] == 46 {
        return false;
    }
    for i in ns.len {
        if !is_valid_ns_char(ns[i]) {
            return false;
        }
        if ns[i] == 46 && i + 1 < ns.len && ns[i + 1] == 46 {
            return false;
        }
    }
    return true;
}

fn is_valid_key(key: const u8[:]) -> bool {
    if key.len == 0 || key.len > 64 {
        return false;
    }
    if key[0] == 47 || key[key.len - 1] == 47 {
        return false;
    }
    var seg_start: i64 = 0;
    for i in key.len {
        let b = key[i];
        if !is_valid_key_char(b) {
            return false;
        }
        if b == 46 && i + 1 < key.len && key[i + 1] == 46 {
            return false;
        }
        if b == 47 {
            let seg_len = i - seg_start;
            if seg_len == 0 || (seg_len == 1 && key[seg_start] == 46) {
                return false;
            }
            seg_start = i + 1;
        }
    }
    let tail_len = key.len - seg_start;
    if tail_len == 0 || (tail_len == 1 && key[seg_start] == 46) {
        return false;
    }
    return true;
}

// Finds an active entry matching `(kind, ns, key)`.
// Returns the slot index (>= 0) if found, or `-1` otherwise.
fn find_content(reg: ContentRegistry&, kind: u8, ns: const u8[:], key: const u8[:]) -> i32 {
    if kind > CONTENT_KIND_MAX || ns.len == 0 || key.len == 0 {
        return -1;
    }
    for i in reg.entries.len {
        if reg.entries[i].active && reg.entries[i].kind == kind {
            if bytes_eq(reg.entries[i].ns, ns) && bytes_eq(reg.entries[i].key, key) {
                return i as i32;
            }
        }
    }
    return -1;
}

// Registers a namespaced content entry for `owner_idx`.
// Returns the assigned slot index (>= 0) on success, or a negative `REG_ERR_*` code:
// - `-1`: invalid kind, empty/oversized/illegal namespace or key
// - `-2`: `"minecraft"` namespace rejected when `allow_minecraft_override == false`
// - `-3`: duplicate active `(kind, ns, key)` ownership conflict
// - `-4`: registry full (`MAX_CONTENT_ENTRIES = 256`)
fn register_content(
    reg:       ContentRegistry&,
    owner_idx: u16,
    kind:      u8,
    ns:        const u8[:],
    key:       const u8[:],
) -> i32 {
    if kind > CONTENT_KIND_MAX || !is_valid_namespace(ns) || !is_valid_key(key) {
        return REG_ERR_INVALID_ARG;
    }
    if !reg.allow_minecraft_override && bytes_eq_ignore_case(ns, "minecraft") {
        return REG_ERR_RESERVED_NAMESPACE;
    }
    if find_content(reg, kind, ns, key) >= 0 {
        return REG_ERR_DUPLICATE;
    }

    var slot: i64 = -1;
    for i in reg.entries.len {
        if !reg.entries[i].active {
            slot = i;
            break;
        }
    }
    if slot < 0 && reg.entries.len >= MAX_CONTENT_ENTRIES {
        return REG_ERR_FULL;
    }

    var entry = ContentEntry {
        ns:        "",
        key:       "",
        kind:      kind,
        owner_idx: owner_idx,
        active:    true,
    };
    for i in ns.len {
        entry.ns.push(ns[i]);
    }
    for i in key.len {
        entry.key.push(key[i]);
    }

    if slot >= 0 {
        reg.entries[slot] = entry;
        return slot as i32;
    }
    let idx = reg.entries.len;
    reg.entries.push(entry);
    return idx as i32;
}

// Unregisters all active content entries owned by `owner_idx`.
// Returns the number of entries removed.
fn unregister_by_owner(reg: ContentRegistry&, owner_idx: u16) -> u32 {
    var removed: u32 = 0;
    for i in reg.entries.len {
        if reg.entries[i].active && reg.entries[i].owner_idx == owner_idx {
            reg.entries[i].active = false;
            removed++;
        }
    }
    return removed;
}

// Returns the number of currently active content entries.
fn active_content_count(reg: ContentRegistry&) -> u32 {
    var count: u32 = 0;
    for i in reg.entries.len {
        if reg.entries[i].active {
            count++;
        }
    }
    return count;
}
