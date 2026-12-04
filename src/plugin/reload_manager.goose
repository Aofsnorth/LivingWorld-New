// Milestone 2+8: Safe Hot-Reload Transaction Manager with capability privilege
// escalation guard and deterministic rollback restoration.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` (zero cross-layer `src/` deps).
// - Zero-heap fixed-capacity inline storage (`RELOAD_MAX_ENTRIES = 64`).
// - Staging rejects capability escalation `(next_cap_mask & ~prev_cap_mask) != 0`
//   unless explicitly approved, and rollback restores `enabled_before` + `prev_cap_mask`.
namespace plugin;

import std;

// ==================== ReloadPhase Constants & Error Codes ====================

const RELOAD_MAX_ENTRIES: i64 = 64;

const RELOAD_PHASE_IDLE:        u8 = 0;
const RELOAD_PHASE_VALIDATING:  u8 = 1;
const RELOAD_PHASE_DISABLING:   u8 = 2;
const RELOAD_PHASE_ENABLING:    u8 = 3;
const RELOAD_PHASE_COMMITTED:   u8 = 4;
const RELOAD_PHASE_ROLLED_BACK: u8 = 5;

const RELOAD_OK:                i32 = 0;
const RELOAD_ERR_INVALID_PHASE: i32 = -1;
const RELOAD_ERR_INVALID_ID:    i32 = -2;
const RELOAD_ERR_FULL:          i32 = -3;
const RELOAD_ERR_DUPLICATE:     i32 = -4;
const RELOAD_ERR_ESCALATION:    i32 = -5;
const RELOAD_ERR_NOT_FOUND:     i32 = -6;

fn reload_phase_name(phase: u8) -> const u8[:] {
    if phase == RELOAD_PHASE_IDLE { return "idle"; }
    if phase == RELOAD_PHASE_VALIDATING { return "validating"; }
    if phase == RELOAD_PHASE_DISABLING { return "disabling"; }
    if phase == RELOAD_PHASE_ENABLING { return "enabling"; }
    if phase == RELOAD_PHASE_COMMITTED { return "committed"; }
    if phase == RELOAD_PHASE_ROLLED_BACK { return "rolled_back"; }
    return "unknown";
}

// ==================== Fixed-Capacity Transaction Structs ====================

struct ReloadEntry {
    extension_id:        u8[..64] = "",
    prev_cap_mask:       u32      = 0,
    next_cap_mask:       u32      = 0,
    enabled_before:      bool     = false,
    enabled_after:       bool     = false,
    escalation_approved: bool     = false,
    active:              bool     = false,
}

struct ReloadTransaction {
    entries:              ReloadEntry[..64] = [],
    phase:                u8                = RELOAD_PHASE_IDLE,
    tx_id:                u64               = 0,
    rollback_count:       u64               = 0,
    commit_count:         u64               = 0,
    rejected_escalations: u64               = 0,
}

// ==================== Internal Helpers ====================

fn rl_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn rl_copy_id(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

// Returns true when `next_cap_mask` requests any capability bit absent from `prev_cap_mask`.
fn reload_has_escalation(prev_cap_mask: u32, next_cap_mask: u32) -> bool {
    return (next_cap_mask & (~prev_cap_mask)) != 0;
}

fn reload_tx_find(tx: ReloadTransaction&, extension_id: const u8[:]) -> i32 {
    if extension_id.len == 0 { return RELOAD_ERR_NOT_FOUND; }
    for i in tx.entries.len {
        if tx.entries[i].active && rl_bytes_eq(tx.entries[i].extension_id, extension_id) {
            return i as i32;
        }
    }
    return RELOAD_ERR_NOT_FOUND;
}

// ==================== Transaction Lifecycle API ====================

// Starts a new hot-reload transaction from `IDLE`, `COMMITTED`, or `ROLLED_BACK`.
fn reload_tx_begin(tx: ReloadTransaction&) -> bool {
    let can_start = tx.phase == RELOAD_PHASE_IDLE
        || tx.phase == RELOAD_PHASE_COMMITTED
        || tx.phase == RELOAD_PHASE_ROLLED_BACK;
    if !can_start { return false; }
    tx.entries.clear();
    tx.tx_id++;
    tx.phase = RELOAD_PHASE_VALIDATING;
    return true;
}

// Stages an extension reload entry during `VALIDATING`.
// Rejects capability privilege escalation `(next_cap_mask & ~prev_cap_mask) != 0`
// unless `approve_escalation` is explicitly true.
fn reload_tx_stage(
    tx:                 ReloadTransaction&,
    extension_id:       const u8[:],
    prev_cap_mask:      u32,
    next_cap_mask:      u32,
    enabled_before:     bool,
    enabled_after:      bool,
    approve_escalation: bool,
) -> i32 {
    if tx.phase != RELOAD_PHASE_VALIDATING { return RELOAD_ERR_INVALID_PHASE; }
    if extension_id.len == 0 || extension_id.len > 64 { return RELOAD_ERR_INVALID_ID; }
    if reload_tx_find(tx, extension_id) >= 0 { return RELOAD_ERR_DUPLICATE; }
    if reload_has_escalation(prev_cap_mask, next_cap_mask) && !approve_escalation {
        tx.rejected_escalations++;
        return RELOAD_ERR_ESCALATION;
    }
    if tx.entries.len >= RELOAD_MAX_ENTRIES { return RELOAD_ERR_FULL; }

    var entry = ReloadEntry {
        prev_cap_mask:       prev_cap_mask,
        next_cap_mask:       next_cap_mask,
        enabled_before:      enabled_before,
        enabled_after:       enabled_after,
        escalation_approved: approve_escalation,
        active:              true,
    };
    rl_copy_id(entry.extension_id, extension_id);
    let idx = tx.entries.len;
    tx.entries.push(entry);
    return idx as i32;
}

// Advances an active transaction from `VALIDATING` to `DISABLING`.
fn reload_tx_begin_disable(tx: ReloadTransaction&) -> bool {
    if tx.phase != RELOAD_PHASE_VALIDATING { return false; }
    tx.phase = RELOAD_PHASE_DISABLING;
    return true;
}

// Advances an active transaction from `DISABLING` to `ENABLING`.
fn reload_tx_begin_enable(tx: ReloadTransaction&) -> bool {
    if tx.phase != RELOAD_PHASE_DISABLING { return false; }
    tx.phase = RELOAD_PHASE_ENABLING;
    return true;
}

// Commits all staged entries after re-verifying no unapproved privilege escalations exist.
// Returns the number of committed entries, or a negative `RELOAD_ERR_*` code.
fn reload_tx_commit(tx: ReloadTransaction&) -> i32 {
    let active_phase = tx.phase == RELOAD_PHASE_VALIDATING
        || tx.phase == RELOAD_PHASE_DISABLING
        || tx.phase == RELOAD_PHASE_ENABLING;
    if !active_phase { return RELOAD_ERR_INVALID_PHASE; }

    var committed: i32 = 0;
    for i in tx.entries.len {
        if !tx.entries[i].active { continue; }
        if reload_has_escalation(tx.entries[i].prev_cap_mask, tx.entries[i].next_cap_mask)
            && !tx.entries[i].escalation_approved
        {
            tx.rejected_escalations++;
            return RELOAD_ERR_ESCALATION;
        }
        committed++;
    }
    tx.phase = RELOAD_PHASE_COMMITTED;
    tx.commit_count++;
    return committed;
}

// Rolls back an in-flight transaction and restores every staged entry's prior
// `enabled_before` state and `prev_cap_mask` cleanly.
fn reload_tx_rollback(tx: ReloadTransaction&) -> i32 {
    let active_phase = tx.phase == RELOAD_PHASE_VALIDATING
        || tx.phase == RELOAD_PHASE_DISABLING
        || tx.phase == RELOAD_PHASE_ENABLING;
    if !active_phase { return RELOAD_ERR_INVALID_PHASE; }

    var restored: i32 = 0;
    for i in tx.entries.len {
        if !tx.entries[i].active { continue; }
        tx.entries[i].enabled_after = tx.entries[i].enabled_before;
        tx.entries[i].next_cap_mask = tx.entries[i].prev_cap_mask;
        restored++;
    }
    tx.phase = RELOAD_PHASE_ROLLED_BACK;
    tx.rollback_count++;
    return restored;
}

// Returns a completed or rolled-back transaction to `IDLE` and clears staged entries.
fn reload_tx_reset(tx: ReloadTransaction&) {
    tx.entries.clear();
    tx.phase = RELOAD_PHASE_IDLE;
}
