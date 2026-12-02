// Vanilla Java 26.3 per-player Advancement state tracking (128-bit bitmask across all 5 tabs),
// parent/child DAG traversal (only/from/through/until/everything), pending toast queue, and gameplay triggers.
//
// Invariants:
// - Each player's earned and pending bits live in a 128-bit pair `(mask_lo, mask_hi)` masked by
//   `adv_all_masks()` so out-of-range bits (`>= ADV_COUNT`) are always zero.
// - `adv_bit_at(idx)` returns `(0, 0)` for out-of-range indices; `AdvancementStore.pending_players`
//   tracks whether any player has un-drained pending toast notifications.
namespace command;

import std;
import world.world;
import command.parser;
import command.advancement_data;

struct PlayerAdvancements {
    username:      u8[..32] = "",
    mask_lo:       u64      = 0,
    mask_hi:       u64      = 0,
    pending_lo:    u64      = 0,
    pending_hi:    u64      = 0,
    trigger_count: i32      = 0,
}

root struct AdvancementStore {
    players:         PlayerAdvancements[>..] = [],
    pending_players: i32                     = 0,
}

var g_advancements = AdvancementStore {};

fn reset_advancements() {
    g_advancements.players.clear();
    g_advancements.pending_players = 0;
}

fn has_pending_notifications(store: AdvancementStore&) -> bool {
    return store.pending_players > 0;
}

fn find_advancement_index(raw_id: const u8[:]) -> i64 {
    let lc = lower_copy96(raw_id);
    let stripped = strip_minecraft_prefix(lc);
    for i in ADV_COUNT {
        let sp = advancement_spec_at(i);
        if sp.id == lc || strip_minecraft_prefix(sp.id) == stripped {
            return i;
        }
    }
    return -1;
}

fn find_adv_player_index(store: AdvancementStore&, username: const u8[:]) -> i64 {
    for i in store.players.len {
        if eq_ci(store.players[i].username, username) { return i; }
    }
    return -1;
}

fn ensure_adv_player(store: AdvancementStore&, username: const u8[:]) -> i64 {
    let idx = find_adv_player_index(store, username);
    if idx >= 0 { return idx; }
    var rec = PlayerAdvancements {};
    rec.username = lower_copy32(username);
    store.players.push(rec);
    return store.players.len - 1;
}

fn popcount_u64(mask: u64) -> i32 {
    var m = mask;
    var c: i32 = 0;
    while m != 0 {
        m = m & (m - 1);
        c++;
    }
    return c;
}

fn adv_bit_at(idx: i64) -> u64, u64 {
    if idx < 0 || idx >= ADV_COUNT { return 0, 0; }
    if idx < 64 {
        return (1 as u64) << (idx as u64), 0;
    }
    return 0, (1 as u64) << ((idx - 64) as u64);
}

fn adv_has_bit(lo: u64, hi: u64, idx: i64) -> bool {
    let blo, bhi = adv_bit_at(idx);
    return (lo & blo) != 0 || (hi & bhi) != 0;
}

fn adv_all_masks() -> u64, u64 {
    if ADV_COUNT <= 0 { return 0, 0; }
    if ADV_COUNT < 64 {
        return ((1 as u64) << (ADV_COUNT as u64)) - 1, 0;
    }
    let lo = ~(0 as u64);
    if ADV_COUNT >= 128 {
        return lo, ~(0 as u64);
    }
    let hi = ((1 as u64) << ((ADV_COUNT - 64) as u64)) - 1;
    return lo, hi;
}

fn adv_popcount(lo: u64, hi: u64) -> i32 {
    return popcount_u64(lo) + popcount_u64(hi);
}

fn adv_get_masks(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0, 0; }
    return store.players[pidx].mask_lo, store.players[pidx].mask_hi;
}

fn adv_set_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64) {
    let pidx = ensure_adv_player(store, username);
    let all_lo, all_hi = adv_all_masks();
    store.players[pidx].mask_lo = lo & all_lo;
    store.players[pidx].mask_hi = hi & all_hi;
}

fn adv_take_pending(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0, 0; }
    let plo = store.players[pidx].pending_lo;
    let phi = store.players[pidx].pending_hi;
    if plo != 0 || phi != 0 {
        store.players[pidx].pending_lo = 0;
        store.players[pidx].pending_hi = 0;
        if store.pending_players > 0 { store.pending_players--; }
    }
    return plo, phi;
}

fn adv_has(store: AdvancementStore&, username: const u8[:], adv_id: const u8[:]) -> bool {
    let aidx = find_advancement_index(adv_id);
    if aidx < 0 { return false; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return false; }
    return adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, aidx);
}

fn adv_completed_count(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0; }
    return adv_popcount(store.players[pidx].mask_lo, store.players[pidx].mask_hi);
}

fn adv_xp_reward_for_masks(lo: u64, hi: u64) -> i32 {
    var total: i32 = 0;
    for i in ADV_COUNT {
        if adv_has_bit(lo, hi, i) {
            total += advancement_spec_at(i).xp_reward;
        }
    }
    return total;
}

fn adv_ancestors_masks(idx: i64) -> u64, u64 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    var cur = idx;
    var steps: i32 = 0;
    while cur >= 0 && cur < ADV_COUNT && steps < 64 {
        let blo, bhi = adv_bit_at(cur);
        lo = lo | blo;
        hi = hi | bhi;
        cur = advancement_spec_at(cur).parent_id;
        steps++;
    }
    return lo, hi;
}

fn adv_descendants_masks(idx: i64) -> u64, u64 {
    var lo, hi = adv_bit_at(idx);
    var changed = true;
    while changed {
        changed = false;
        for i in ADV_COUNT {
            if adv_has_bit(lo, hi, i) { continue; }
            let par = advancement_spec_at(i).parent_id;
            if par >= 0 && adv_has_bit(lo, hi, par) {
                let blo, bhi = adv_bit_at(i);
                lo = lo | blo;
                hi = hi | bhi;
                changed = true;
            }
        }
    }
    return lo, hi;
}

// Compute 128-bit mask for vanilla /advancement mode: "everything", "only", "from", "until", "through".
fn adv_mode_masks(mode: const u8[:], adv_idx: i64) -> u64, u64, bool {
    if mode == "everything" {
        let alo, ahi = adv_all_masks();
        return alo, ahi, true;
    }
    if adv_idx < 0 || adv_idx >= ADV_COUNT { return 0, 0, false; }
    if mode == "only" {
        let blo, bhi = adv_bit_at(adv_idx);
        return blo, bhi, true;
    }
    if mode == "from" {
        let dlo, dhi = adv_descendants_masks(adv_idx);
        return dlo, dhi, true;
    }
    if mode == "until" {
        let alo, ahi = adv_ancestors_masks(adv_idx);
        return alo, ahi, true;
    }
    if mode == "through" {
        let alo, ahi = adv_ancestors_masks(adv_idx);
        let dlo, dhi = adv_descendants_masks(adv_idx);
        return alo | dlo, ahi | dhi, true;
    }
    return 0, 0, false;
}

// Grant or revoke a 128-bit mask of advancements for one player; queues newly granted bits in pending.
fn adv_apply_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64, granting: bool) -> i32 {
    let pidx = ensure_adv_player(store, username);
    let prev_lo = store.players[pidx].mask_lo;
    let prev_hi = store.players[pidx].mask_hi;
    let next_lo = if granting { prev_lo | lo } else { prev_lo & (~lo) };
    let next_hi = if granting { prev_hi | hi } else { prev_hi & (~hi) };
    let diff_lo = prev_lo ^ next_lo;
    let diff_hi = prev_hi ^ next_hi;
    store.players[pidx].mask_lo = next_lo;
    store.players[pidx].mask_hi = next_hi;
    let had_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    if granting {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo | diff_lo;
        store.players[pidx].pending_hi = store.players[pidx].pending_hi | diff_hi;
    } else {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo & (~diff_lo);
        store.players[pidx].pending_hi = store.players[pidx].pending_hi & (~diff_hi);
    }
    let now_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    if !had_pending && now_pending {
        store.pending_players++;
    } else if had_pending && !now_pending && store.pending_players > 0 {
        store.pending_players--;
    }
    return adv_popcount(diff_lo, diff_hi);
}

fn adv_or_bit(lo: u64&, hi: u64&, idx: i64) {
    let blo, bhi = adv_bit_at(idx);
    lo = lo | blo;
    hi = hi | bhi;
}

fn adv_commit_trigger(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64) -> i32 {
    if lo == 0 && hi == 0 { return 0; }
    let pidx = ensure_adv_player(store, username);
    store.players[pidx].trigger_count++;
    return adv_apply_masks(store, username, lo, hi, true);
}

// Generic single-advancement trigger by canonical ID.
fn trigger_grant_id(store: AdvancementStore&, username: const u8[:], adv_id: const u8[:]) -> i32 {
    let idx = find_advancement_index(adv_id);
    if idx < 0 { return 0; }
    let lo, hi = adv_bit_at(idx);
    return adv_commit_trigger(store, username, lo, hi);
}

// =============================================================================
// Backward-Compatible 64-bit Bridge for cmd_player_meta (carries full 128-bit mask)
// =============================================================================

var g_last_mode_lo:    u64  = 0;
var g_last_mode_hi:    u64  = 0;
var g_last_mode_valid: bool = false;

fn adv_mode_mask(mode: const u8[:], adv_idx: i64) -> u64, bool {
    let lo, hi, ok = adv_mode_masks(mode, adv_idx);
    if !ok {
        g_last_mode_valid = false;
        return 0, false;
    }
    g_last_mode_lo = lo;
    g_last_mode_hi = hi;
    g_last_mode_valid = true;
    return lo, true;
}

fn adv_apply_mask(store: AdvancementStore&, username: const u8[:], mask: u64, granting: bool) -> i32 {
    let hi: u64 = if g_last_mode_valid && mask == g_last_mode_lo { g_last_mode_hi } else { 0 };
    return adv_apply_masks(store, username, mask, hi, granting);
}

// =============================================================================
// Vanilla Java 26.3 Per-Player Statistics Tracking (zero-heap-alloc)
// =============================================================================
