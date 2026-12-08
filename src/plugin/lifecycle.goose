// Fixed-capacity extension lifecycle state machine, capability gating,
// and fault-quarantine manager for LivingWorld.
//
// Public invariants:
// - Fixed capacity (`MAX_EXTENSIONS = 64`), zero heap allocations.
// - Hard layer DAG: imports only `std`, `plugin.types`, `plugin.manifest`, and `plugin.resolver`.
// - Lifecycle transitions follow `DISCOVERED -> VALIDATED -> RESOLVED ->
//   LOADED -> ENABLED <-> DISABLED -> UNLOADED`, with fault quarantine
//   transitioning any active extension cleanly to `EXT_STATE_FAILED` without
//   crashing the core server.
// - Failed and unloaded extensions automatically have all capabilities revoked.
namespace plugin;

import std;
import plugin.types;
import plugin.manifest;
import plugin.resolver;

const MAX_EXTENSIONS:          i64 = 64;
const DEFAULT_FAULT_THRESHOLD: u16 = 3;

struct ExtensionManager {
    records:         ExtensionRecord[..64] = [],
    load_order:      ResolveResult         = ResolveResult {},
    fault_threshold: u16                   = DEFAULT_FAULT_THRESHOLD,
    resolved:        bool                  = false,
}

fn manager_init(mgr: ExtensionManager&, fault_threshold: u16) {
    mgr.records.clear();
    reset_resolve_result(mgr.load_order);
    mgr.fault_threshold = if fault_threshold > 0 { fault_threshold } else { DEFAULT_FAULT_THRESHOLD };
    mgr.resolved = false;
}

fn valid_ext_idx(mgr: ExtensionManager&, idx: i64) -> bool {
    return idx >= 0 && idx < mgr.records.len;
}

fn find_extension(mgr: ExtensionManager&, ext_id: const u8[:]) -> i64 {
    if ext_id.len == 0 { return -1; }
    for i in mgr.records.len {
        if ext_id_eq(mgr.records[i].manifest.id, ext_id) {
            return i;
        }
    }
    return -1;
}

// Registers a newly discovered extension manifest in `EXT_STATE_DISCOVERED`.
// Returns the assigned record index, or -1 if capacity is full, ID is empty,
// or an extension with the same ID is already registered.
fn register_discovered(mgr: ExtensionManager&, manifest: ExtensionManifest) -> i64 {
    if mgr.records.len >= MAX_EXTENSIONS { return -1; }
    if manifest.id.len == 0 || manifest.id.len > MAX_EXT_ID_LEN { return -1; }
    if find_extension(mgr, manifest.id) >= 0 { return -1; }

    var rec = ExtensionRecord {
        manifest:     manifest,
        state:        EXT_STATE_DISCOVERED,
        granted_caps: 0,
        fault_count:  0,
    };
    let idx = mgr.records.len;
    mgr.records.push(rec);
    mgr.resolved = false;
    return idx;
}

// Validates a single discovered extension record (`DISCOVERED -> VALIDATED`).
// Marks the record `EXT_STATE_FAILED` on invalid manifest metadata.
fn validate_extension(mgr: ExtensionManager&, idx: i64) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    if mgr.records[idx].state != EXT_STATE_DISCOVERED { return false; }

    var err: u8[..128] = "";
    if !validate_manifest(mgr.records[idx].manifest, err) {
        mgr.records[idx].state = EXT_STATE_FAILED;
        mgr.records[idx].granted_caps = 0;
        copy_ext_128(mgr.records[idx].last_error, err);
        return false;
    }

    let dep_count = mgr.records[idx].manifest.deps.len;
    for d in dep_count {
        let dep_id = mgr.records[idx].manifest.deps[d].id;
        if dep_id.len > 0 && ext_id_eq(dep_id, mgr.records[idx].manifest.id) {
            mgr.records[idx].state = EXT_STATE_FAILED;
            mgr.records[idx].granted_caps = 0;
            copy_ext_128(mgr.records[idx].last_error, "extension depends on itself");
            return false;
        }
    }

    mgr.records[idx].state = EXT_STATE_VALIDATED;
    return true;
}

fn validate_all(mgr: ExtensionManager&) -> u32 {
    var count: u32 = 0;
    for i in mgr.records.len {
        if mgr.records[i].state == EXT_STATE_DISCOVERED {
            if validate_extension(mgr, i) {
                count = count + 1;
            }
        }
    }
    return count;
}

// Resolves deterministic load order across all registered extensions and
// transitions validated records to `EXT_STATE_RESOLVED`.
fn ext_state_is_active_dep(st: u8) -> bool {
    return st == EXT_STATE_VALIDATED
        || st == EXT_STATE_RESOLVED
        || st == EXT_STATE_LOADED
        || st == EXT_STATE_ENABLED;
}

fn resolve_all(mgr: ExtensionManager&) -> bool {
    for i in mgr.records.len {
        let st_i = mgr.records[i].state;
        if st_i == EXT_STATE_FAILED || st_i == EXT_STATE_UNLOADED { continue; }
        let c_len = mgr.records[i].manifest.conflicts.len;
        for c in c_len {
            let cid = mgr.records[i].manifest.conflicts[c];
            if cid.len == 0 { continue; }
            let other = find_extension(mgr, cid);
            if other >= 0 && other != i {
                let st_o = mgr.records[other].state;
                if st_o != EXT_STATE_FAILED && st_o != EXT_STATE_UNLOADED {
                    mgr.records[i].state = EXT_STATE_FAILED;
                    mgr.records[i].granted_caps = 0;
                    copy_ext_128(mgr.records[i].last_error, "extension conflict detected");
                    mgr.resolved = false;
                    return false;
                }
            }
        }
    }

    let ok = resolve_load_order(mgr.records, mgr.records.len, mgr.load_order);
    if !ok {
        mgr.resolved = false;
        if mgr.load_order.missing_dep_idx >= 0 {
            let mi = mgr.load_order.missing_dep_idx as i64;
            if valid_ext_idx(mgr, mi) {
                mgr.records[mi].granted_caps = 0;
                copy_ext_128(mgr.records[mi].last_error, "missing hard dependency");
            }
        }
        return false;
    }

    let n = mgr.load_order.order.len;
    for i in n {
        let idx = mgr.load_order.order[i] as i64;
        if !valid_ext_idx(mgr, idx) || mgr.records[idx].state != EXT_STATE_VALIDATED {
            continue;
        }
        let d_len = mgr.records[idx].manifest.deps.len;
        for d in d_len {
            if mgr.records[idx].manifest.deps[d].optional { continue; }
            let dep_id = mgr.records[idx].manifest.deps[d].id;
            let dep_idx = find_extension(mgr, dep_id);
            if dep_idx < 0 || !ext_state_is_active_dep(mgr.records[dep_idx].state) {
                mgr.records[idx].state = EXT_STATE_FAILED;
                mgr.records[idx].granted_caps = 0;
                copy_ext_128(mgr.records[idx].last_error, "hard dependency not validated");
                mgr.resolved = false;
                return false;
            }
        }
    }
    for i in n {
        let idx = mgr.load_order.order[i] as i64;
        if valid_ext_idx(mgr, idx) && mgr.records[idx].state == EXT_STATE_VALIDATED {
            mgr.records[idx].state = EXT_STATE_RESOLVED;
        }
    }
    mgr.resolved = true;
    return true;
}

fn load_extension(mgr: ExtensionManager&, idx: i64) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    if mgr.records[idx].state != EXT_STATE_RESOLVED { return false; }
    mgr.records[idx].state = EXT_STATE_LOADED;
    return true;
}

fn enable_extension(mgr: ExtensionManager&, idx: i64) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    let st = mgr.records[idx].state;
    if st != EXT_STATE_LOADED && st != EXT_STATE_DISABLED { return false; }
    mgr.records[idx].state = EXT_STATE_ENABLED;
    return true;
}

fn disable_extension(mgr: ExtensionManager&, idx: i64) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    if mgr.records[idx].state != EXT_STATE_ENABLED { return false; }
    mgr.records[idx].state = EXT_STATE_DISABLED;
    return true;
}

fn unload_extension(mgr: ExtensionManager&, idx: i64) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    let st = mgr.records[idx].state;
    if st == EXT_STATE_UNLOADED { return false; }
    if st == EXT_STATE_ENABLED {
        mgr.records[idx].state = EXT_STATE_DISABLED;
    }
    mgr.records[idx].granted_caps = 0;
    mgr.records[idx].state = EXT_STATE_UNLOADED;
    return true;
}

fn load_all_in_order(mgr: ExtensionManager&) -> u32 {
    if !mgr.resolved { return 0; }
    var loaded: u32 = 0;
    for i in mgr.load_order.order.len {
        let idx = mgr.load_order.order[i] as i64;
        if load_extension(mgr, idx) {
            loaded = loaded + 1;
        }
    }
    return loaded;
}

fn enable_all_in_order(mgr: ExtensionManager&) -> u32 {
    if !mgr.resolved { return 0; }
    var enabled: u32 = 0;
    for i in mgr.load_order.order.len {
        let idx = mgr.load_order.order[i] as i64;
        if enable_extension(mgr, idx) {
            enabled = enabled + 1;
        }
    }
    return enabled;
}

fn unload_all_reverse(mgr: ExtensionManager&) -> u32 {
    var unloaded: u32 = 0;
    if mgr.resolved && mgr.load_order.order.len > 0 {
        var pos = mgr.load_order.order.len;
        while pos > 0 {
            pos = pos - 1;
            let idx = mgr.load_order.order[pos] as i64;
            if unload_extension(mgr, idx) {
                unloaded = unloaded + 1;
            }
        }
    }
    var pos = mgr.records.len;
    while pos > 0 {
        pos = pos - 1;
        if unload_extension(mgr, pos) {
            unloaded = unloaded + 1;
        }
    }
    mgr.resolved = false;
    reset_resolve_result(mgr.load_order);
    return unloaded;
}

// Records a runtime fault against an extension. When `fault_count` reaches
// `mgr.fault_threshold`, quarantines the extension into `EXT_STATE_FAILED`
// and revokes its capabilities without crashing the core server.
// Returns `true` if the extension is now quarantined (`EXT_STATE_FAILED`).
fn record_fault(mgr: ExtensionManager&, idx: i64, err: const u8[:]) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    if mgr.records[idx].state == EXT_STATE_UNLOADED { return false; }
    if mgr.records[idx].fault_count < 0xFFFF {
        mgr.records[idx].fault_count = mgr.records[idx].fault_count + 1;
    }
    copy_ext_128(mgr.records[idx].last_error, err);
    if mgr.records[idx].state == EXT_STATE_FAILED {
        mgr.records[idx].granted_caps = 0;
        return true;
    }

    let limit = if mgr.fault_threshold > 0 { mgr.fault_threshold } else { DEFAULT_FAULT_THRESHOLD };
    if mgr.records[idx].fault_count >= limit {
        mgr.records[idx].state = EXT_STATE_FAILED;
        mgr.records[idx].granted_caps = 0;
        return true;
    }
    return false;
}

fn ext_has_capability(mgr: ExtensionManager&, idx: i64, cap_bit: u32) -> bool {
    if !valid_ext_idx(mgr, idx) || cap_bit == 0 { return false; }
    if mgr.records[idx].state != EXT_STATE_ENABLED { return false; }
    return has_capability(mgr.records[idx].granted_caps, cap_bit);
}

fn grant_capabilities(mgr: ExtensionManager&, idx: i64, mask: u32) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    let st = mgr.records[idx].state;
    if st == EXT_STATE_FAILED || st == EXT_STATE_UNLOADED { return false; }
    mgr.records[idx].granted_caps = mgr.records[idx].granted_caps | (mask & CAP_ALL_MASK);
    return true;
}

fn revoke_capabilities(mgr: ExtensionManager&, idx: i64, mask: u32) -> bool {
    if !valid_ext_idx(mgr, idx) { return false; }
    mgr.records[idx].granted_caps = mgr.records[idx].granted_caps & (~mask);
    return true;
}

fn count_by_state(mgr: ExtensionManager&, state: u8) -> u32 {
    var total: u32 = 0;
    for i in mgr.records.len {
        if mgr.records[i].state == state {
            total = total + 1;
        }
    }
    return total;
}
