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
import command.parser.parser;
import command.data.advancement_data;

const ADV_MAX_TRACKED_PLAYERS:  i64 = 4096;
const ADV_MAX_CRITERIA_ENTRIES: i64 = 16384;

struct PlayerAdvancements {
    username:          u8[..32] = "",
    mask_lo:           u64      = 0,
    mask_hi:           u64      = 0,
    pending_lo:        u64      = 0,
    pending_hi:        u64      = 0,
    pending_revoke_lo: u64      = 0,
    pending_revoke_hi: u64      = 0,
    trigger_count:     i32      = 0,
    last_access_seq:   u64      = 0,
}

struct CriterionProgress {
    username:  u8[..32] = "",
    adv_idx:   i32      = -1,
    criterion: u8[..48] = "",
}

root struct AdvancementStore {
    players:         PlayerAdvancements[>..] = [],
    criteria:        CriterionProgress[>..]  = [],
    pending_players: i32                     = 0,
    access_seq:      u64                     = 0,
}

var g_advancements = AdvancementStore {};

var g_last_mode_lo:    u64  = 0;
var g_last_mode_hi:    u64  = 0;
var g_last_mode_valid: bool = false;

fn reset_advancements() {
    g_advancements.players.clear();
    g_advancements.criteria.clear();
    g_advancements.pending_players = 0;
    g_advancements.access_seq = 0;
    g_last_mode_lo = 0;
    g_last_mode_hi = 0;
    g_last_mode_valid = false;
}

fn has_pending_notifications(store: AdvancementStore&) -> bool {
    return store.pending_players > 0;
}

fn has_pending_revokes(store: AdvancementStore&) -> bool {
    for i in store.players.len {
        if store.players[i].pending_revoke_lo != 0 || store.players[i].pending_revoke_hi != 0 {
            return true;
        }
    }
    return false;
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

fn adv_clear_all_criteria_for_user(store: AdvancementStore&, username: const u8[:]) {
    var i: i64 = 0;
    while i < store.criteria.len {
        if eq_ci(store.criteria[i].username, username) {
            let last = store.criteria.len - 1;
            if i != last {
                store.criteria[i] = store.criteria[last];
            }
            let _ = store.criteria.pop();
        } else {
            i++;
        }
    }
}

fn adv_push_criterion_bounded(store: AdvancementStore&, row: CriterionProgress) {
    if store.criteria.len >= ADV_MAX_CRITERIA_ENTRIES {
        store.criteria[0] = row;
        return;
    }
    store.criteria.push(row);
}

fn find_adv_player_index(store: AdvancementStore&, username: const u8[:]) -> i64 {
    for i in store.players.len {
        if eq_ci(store.players[i].username, username) {
            store.access_seq++;
            store.players[i].last_access_seq = store.access_seq;
            return i;
        }
    }
    return -1;
}

fn ensure_adv_player(store: AdvancementStore&, username: const u8[:]) -> i64 {
    let idx = find_adv_player_index(store, username);
    if idx >= 0 { return idx; }
    store.access_seq++;
    var rec = PlayerAdvancements {};
    rec.username = lower_copy32(username);
    rec.last_access_seq = store.access_seq;
    if store.players.len >= ADV_MAX_TRACKED_PLAYERS {
        // LRU eviction (VP-PF07 P1): prefer evicting an entry with no pending toasts.
        var victim: i64 = 0;
        var victim_has_pending = store.players[0].pending_lo != 0 || store.players[0].pending_hi != 0;
        var victim_seq = store.players[0].last_access_seq;
        var i: i64 = 1;
        while i < store.players.len {
            let p_pend = store.players[i].pending_lo != 0 || store.players[i].pending_hi != 0;
            let p_seq = store.players[i].last_access_seq;
            if (victim_has_pending && !p_pend) || (victim_has_pending == p_pend && p_seq < victim_seq) {
                victim = i;
                victim_has_pending = p_pend;
                victim_seq = p_seq;
            }
            i++;
        }
        if victim_has_pending && store.pending_players > 0 {
            store.pending_players--;
        }
        let evicted_name = store.players[victim].username;
        adv_clear_all_criteria_for_user(store, evicted_name);
        store.players[victim] = rec;
        return victim;
    }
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
    if idx < 0 || idx >= ADV_COUNT || idx >= 128 { return 0, 0; }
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

fn adv_take_pending_revokes(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0, 0; }
    let rlo = store.players[pidx].pending_revoke_lo;
    let rhi = store.players[pidx].pending_revoke_hi;
    if rlo != 0 || rhi != 0 {
        store.players[pidx].pending_revoke_lo = 0;
        store.players[pidx].pending_revoke_hi = 0;
    }
    return rlo, rhi;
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

// Return number of advancements targeted by a vanilla /advancement mode.
fn adv_mode_count(mode: const u8[:], adv_idx: i64) -> i32 {
    let lo, hi, ok = adv_mode_masks(mode, adv_idx);
    if !ok { return 0; }
    return adv_popcount(lo, hi);
}

fn copy_crit_48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 48 { src.len } else { 48 };
    for i in n { dst.push(src[i]); }
}

fn adv_clear_criteria_for_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64) -> u64, u64 {
    if lo == 0 && hi == 0 { return 0, 0; }
    var cleared_lo: u64 = 0;
    var cleared_hi: u64 = 0;
    let uname = lower_copy32(username);
    var i: i64 = 0;
    while i < store.criteria.len {
        let idx = store.criteria[i].adv_idx as i64;
        if eq_ci(store.criteria[i].username, uname) && adv_has_bit(lo, hi, idx) {
            let blo, bhi = adv_bit_at(idx);
            cleared_lo = cleared_lo | blo;
            cleared_hi = cleared_hi | bhi;
            let last = store.criteria.len - 1;
            if i != last {
                store.criteria[i] = store.criteria[last];
            }
            let _ = store.criteria.pop();
        } else {
            i++;
        }
    }
    return cleared_lo, cleared_hi;
}

// Grant or revoke a 128-bit mask of advancements for one player; queues newly granted bits in pending
// and newly revoked bits in pending_revoke, clamping to valid 0..ADV_COUNT-1 bits.
fn adv_apply_masks_internal(
    store:                   AdvancementStore&,
    username:                const u8[:],
    lo:                      u64,
    hi:                      u64,
    granting:                bool,
    clear_criteria_on_grant: bool,
) -> i32 {
    let pidx = if granting { ensure_adv_player(store, username) } else { find_adv_player_index(store, username) };
    if pidx < 0 { return 0; }
    let all_lo, all_hi = adv_all_masks();
    let clo = lo & all_lo;
    let chi = hi & all_hi;
    let prev_lo = store.players[pidx].mask_lo;
    let prev_hi = store.players[pidx].mask_hi;
    let next_lo = if granting { prev_lo | clo } else { prev_lo & (~clo) };
    let next_hi = if granting { prev_hi | chi } else { prev_hi & (~chi) };
    let diff_lo = prev_lo ^ next_lo;
    let diff_hi = prev_hi ^ next_hi;
    store.players[pidx].mask_lo = next_lo;
    store.players[pidx].mask_hi = next_hi;
    let had_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    var partial_lo: u64 = 0;
    var partial_hi: u64 = 0;
    if granting {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo | diff_lo;
        store.players[pidx].pending_hi = store.players[pidx].pending_hi | diff_hi;
        store.players[pidx].pending_revoke_lo = store.players[pidx].pending_revoke_lo & (~diff_lo);
        store.players[pidx].pending_revoke_hi = store.players[pidx].pending_revoke_hi & (~diff_hi);
        // Remove stale partial criterion rows on whole-advancement grant so all criteria report granted.
        if clear_criteria_on_grant {
            let _, _ = adv_clear_criteria_for_masks(store, username, clo, chi);
        }
    } else {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo & (~diff_lo);
        store.players[pidx].pending_hi = store.players[pidx].pending_hi & (~diff_hi);
        store.players[pidx].pending_revoke_lo = store.players[pidx].pending_revoke_lo | diff_lo;
        store.players[pidx].pending_revoke_hi = store.players[pidx].pending_revoke_hi | diff_hi;
        // Also clear partial/stored criterion progress on all targeted revoked advancements.
        let p_lo, p_hi = adv_clear_criteria_for_masks(store, username, clo, chi);
        partial_lo = p_lo;
        partial_hi = p_hi;
    }
    let now_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    if !had_pending && now_pending {
        store.pending_players++;
    } else if had_pending && !now_pending && store.pending_players > 0 {
        store.pending_players--;
    }
    return adv_popcount(diff_lo | partial_lo, diff_hi | partial_hi);
}

fn adv_apply_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64, granting: bool) -> i32 {
    return adv_apply_masks_internal(store, username, lo, hi, granting, true);
}

// =============================================================================
// Per-Criterion Progress Tracking (Java 26.3 /advancement ... only <adv> <criterion>)
// =============================================================================

// Number of criteria defined for an advancement in Java 26.3.
fn adv_criterion_count(adv_idx: i64) -> i32 {
    if adv_idx < 0 || adv_idx >= ADV_COUNT { return 0; }
    if adv_idx == 4 || adv_idx == 11 { return 4; } // story/obtain_armor, story/shiny_gear (any_of 4 pieces)
    if adv_idx == 32 { return 5; }                 // nether/explore_nether (all_of 5 nether biomes)
    if adv_idx == 27 { return 4; }                 // nether/netherite_armor (all_of 4 netherite pieces)
    if adv_idx == 48 { return 2; }                 // adventure/root (any_of killed_something / killed_by_something)
    if adv_idx == 121 { return 3; }                // husbandry/froglights (all_of 3 froglight variants)
    return 1;
}

// Whether all criteria must be granted to complete the advancement (false = any_of).
fn adv_requires_all_criteria(adv_idx: i64) -> bool {
    if adv_idx == 4 || adv_idx == 11 || adv_idx == 48 { return false; }
    return true;
}

// Canonical Java 26.3 criterion name for (adv_idx, crit_idx).
fn adv_criterion_name(adv_idx: i64, crit_idx: i32) -> const u8[:] {
    if adv_idx < 0 || adv_idx >= ADV_COUNT || crit_idx < 0 { return ""; }
    if adv_idx == 0 && crit_idx == 0 { return "crafting_table"; }
    if adv_idx == 1 && crit_idx == 0 { return "get_stone"; }
    if adv_idx == 3 && crit_idx == 0 { return "iron"; }
    if adv_idx == 4 {
        if crit_idx == 0 { return "iron_helmet"; }
        if crit_idx == 1 { return "iron_chestplate"; }
        if crit_idx == 2 { return "iron_leggings"; }
        if crit_idx == 3 { return "iron_boots"; }
        return "";
    }
    if adv_idx == 9 && crit_idx == 0 { return "diamond"; }
    if adv_idx == 11 {
        if crit_idx == 0 { return "diamond_helmet"; }
        if crit_idx == 1 { return "diamond_chestplate"; }
        if crit_idx == 2 { return "diamond_leggings"; }
        if crit_idx == 3 { return "diamond_boots"; }
        return "";
    }
    if adv_idx == 32 {
        if crit_idx == 0 { return "minecraft:nether_wastes"; }
        if crit_idx == 1 { return "minecraft:soul_sand_valley"; }
        if crit_idx == 2 { return "minecraft:crimson_forest"; }
        if crit_idx == 3 { return "minecraft:warped_forest"; }
        if crit_idx == 4 { return "minecraft:basalt_deltas"; }
        return "";
    }
    if adv_idx == 27 {
        if crit_idx == 0 { return "netherite_helmet"; }
        if crit_idx == 1 { return "netherite_chestplate"; }
        if crit_idx == 2 { return "netherite_leggings"; }
        if crit_idx == 3 { return "netherite_boots"; }
        return "";
    }
    if adv_idx == 40 && crit_idx == 0 { return "killed_dragon"; }
    if adv_idx == 48 {
        if crit_idx == 0 { return "killed_something"; }
        if crit_idx == 1 { return "killed_by_something"; }
        return "";
    }
    if adv_idx == 121 {
        if crit_idx == 0 { return "ochre_froglight"; }
        if crit_idx == 1 { return "pearlescent_froglight"; }
        if crit_idx == 2 { return "verdant_froglight"; }
        return "";
    }
    if crit_idx == 0 { return "completed"; }
    return "";
}

fn adv_is_valid_criterion(adv_idx: i64, criterion: const u8[:]) -> bool {
    let cnt = adv_criterion_count(adv_idx);
    for i in cnt {
        if adv_criterion_name(adv_idx, i) == criterion {
            return true;
        }
    }
    return false;
}

fn adv_find_criterion_row(store: AdvancementStore&, username: const u8[:], adv_idx: i64, criterion: const u8[:]) -> i64 {
    let uname = lower_copy32(username);
    for i in store.criteria.len {
        if store.criteria[i].adv_idx == adv_idx as i32
            && eq_ci(store.criteria[i].username, uname)
            && store.criteria[i].criterion == criterion
        {
            return i;
        }
    }
    return -1;
}

fn adv_granted_criteria_count(store: AdvancementStore&, username: const u8[:], adv_idx: i64) -> i32 {
    if adv_idx < 0 || adv_idx >= ADV_COUNT { return 0; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0; }
    let uname = lower_copy32(username);
    var rows: i32 = 0;
    for i in store.criteria.len {
        if store.criteria[i].adv_idx == adv_idx as i32 && eq_ci(store.criteria[i].username, uname) {
            rows++;
        }
    }
    if rows > 0 { return rows; }
    if adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, adv_idx) {
        return adv_criterion_count(adv_idx);
    }
    return 0;
}

fn adv_has_criterion(store: AdvancementStore&, username: const u8[:], adv_idx: i64, criterion: const u8[:]) -> bool {
    if !adv_is_valid_criterion(adv_idx, criterion) { return false; }
    if adv_find_criterion_row(store, username, adv_idx, criterion) >= 0 { return true; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return false; }
    if !adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, adv_idx) { return false; }
    // Completed via whole-advancement grant without individual rows -> all criteria granted.
    let uname = lower_copy32(username);
    for i in store.criteria.len {
        if store.criteria[i].adv_idx == adv_idx as i32 && eq_ci(store.criteria[i].username, uname) {
            return false;
        }
    }
    return true;
}

fn adv_grant_criterion(store: AdvancementStore&, username: const u8[:], adv_idx: i64, criterion: const u8[:]) -> bool {
    if !adv_is_valid_criterion(adv_idx, criterion) { return false; }
    let _ = ensure_adv_player(store, username);
    if adv_has_criterion(store, username, adv_idx, criterion) { return false; }
    var row = CriterionProgress {};
    row.username = lower_copy32(username);
    row.adv_idx = adv_idx as i32;
    copy_crit_48(row.criterion, criterion);
    adv_push_criterion_bounded(store, row);

    let granted = adv_granted_criteria_count(store, username, adv_idx);
    let need = if adv_requires_all_criteria(adv_idx) { adv_criterion_count(adv_idx) } else { 1 };
    if granted >= need {
        let blo, bhi = adv_bit_at(adv_idx);
        // Preserve explicit criterion rows so any_of advancements track remaining ungranted criteria.
        let _ = adv_apply_masks_internal(store, username, blo, bhi, true, false);
    }
    return true;
}

fn adv_revoke_criterion(store: AdvancementStore&, username: const u8[:], adv_idx: i64, criterion: const u8[:]) -> bool {
    if !adv_is_valid_criterion(adv_idx, criterion) { return false; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return false; }
    let uname = lower_copy32(username);
    var row_idx = adv_find_criterion_row(store, username, adv_idx, criterion);
    if row_idx < 0 {
        // If completed as a whole advancement with no explicit criterion rows, materialize remaining criteria.
        if !adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, adv_idx) {
            return false;
        }
        var has_any_row = false;
        for i in store.criteria.len {
            if store.criteria[i].adv_idx == adv_idx as i32 && eq_ci(store.criteria[i].username, uname) {
                has_any_row = true;
                break;
            }
        }
        if has_any_row { return false; }
        let cnt = adv_criterion_count(adv_idx);
        for ci in cnt {
            let cname = adv_criterion_name(adv_idx, ci);
            if cname != criterion {
                var row = CriterionProgress {};
                row.username = lower_copy32(username);
                row.adv_idx = adv_idx as i32;
                copy_crit_48(row.criterion, cname);
                adv_push_criterion_bounded(store, row);
            }
        }
    } else {
        let last = store.criteria.len - 1;
        if row_idx != last {
            store.criteria[row_idx] = store.criteria[last];
        }
        let _ = store.criteria.pop();
    }

    // Re-evaluate completion bit without wiping remaining criterion rows.
    var remaining: i32 = 0;
    for i in store.criteria.len {
        if store.criteria[i].adv_idx == adv_idx as i32 && eq_ci(store.criteria[i].username, uname) {
            remaining++;
        }
    }
    let need = if adv_requires_all_criteria(adv_idx) { adv_criterion_count(adv_idx) } else { 1 };
    if remaining < need && adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, adv_idx) {
        let blo, bhi = adv_bit_at(adv_idx);
        store.players[pidx].mask_lo = store.players[pidx].mask_lo & (~blo);
        store.players[pidx].mask_hi = store.players[pidx].mask_hi & (~bhi);
        let had_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
        store.players[pidx].pending_lo = store.players[pidx].pending_lo & (~blo);
        store.players[pidx].pending_hi = store.players[pidx].pending_hi & (~bhi);
        store.players[pidx].pending_revoke_lo = store.players[pidx].pending_revoke_lo | blo;
        store.players[pidx].pending_revoke_hi = store.players[pidx].pending_revoke_hi | bhi;
        let now_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
        if had_pending && !now_pending && store.pending_players > 0 {
            store.pending_players--;
        }
    }
    return true;
}

// =============================================================================
// Vanilla Java 26.3 /advancement Feedback Formatting (en_us.json parity)
// =============================================================================

// Formats vanilla Java 26.3 /advancement feedback into `out`.
// Returns true on success (changed > 0), false when 0 changes occurred (vanilla command error).
fn adv_format_feedback(
    out:          u8[>..]&,
    granting:     bool,
    mode:         const u8[:],
    adv_idx:      i64,
    criterion:    const u8[:],
    changed:      i32,
    target_count: i32,
    first_target: const u8[:],
) -> bool {
    out.clear();
    let verb_ok:  const u8[:] = if granting { "Granted" } else { "Revoked" };
    let verb_err: const u8[:] = if granting { "Couldn't grant" } else { "Couldn't revoke" };
    let prep:     const u8[:] = if granting { "to" } else { "from" };
    let reason:   const u8[:] = if granting { "as they already have" } else { "as they don't have" };
    let title:    const u8[:] = if adv_idx >= 0 && adv_idx < ADV_COUNT { advancement_spec_at(adv_idx).title } else { "" };
    let mode_cnt = adv_mode_count(mode, adv_idx);

    if criterion.len > 0 {
        if changed > 0 {
            if target_count == 1 {
                format(out, verb_ok, " criterion '", criterion, "' of advancement [", title, "] ", prep, " ", first_target);
            } else {
                format(out, verb_ok, " criterion '", criterion, "' of advancement [", title, "] ", prep, " ", target_count, " players");
            }
            return true;
        }
        if target_count == 1 {
            format(out, verb_err, " criterion '", criterion, "' of advancement [", title, "] ", prep, " ", first_target, " ", reason, " it");
        } else {
            format(out, verb_err, " criterion '", criterion, "' of advancement [", title, "] ", prep, " ", target_count, " players ", reason, " it");
        }
        return false;
    }

    let is_single = mode == "only" || mode_cnt == 1;
    if is_single {
        if changed > 0 {
            if target_count == 1 {
                format(out, verb_ok, " the advancement [", title, "] ", prep, " ", first_target);
            } else {
                format(out, verb_ok, " the advancement [", title, "] ", prep, " ", target_count, " players");
            }
            return true;
        }
        if target_count == 1 {
            format(out, verb_err, " advancement [", title, "] ", prep, " ", first_target, " ", reason, " it");
        } else {
            format(out, verb_err, " advancement [", title, "] ", prep, " ", target_count, " players ", reason, " it");
        }
        return false;
    }

    if changed > 0 {
        if target_count == 1 {
            format(out, verb_ok, " ", changed, " advancements ", prep, " ", first_target);
        } else {
            format(out, verb_ok, " ", mode_cnt, " advancements ", prep, " ", target_count, " players");
        }
        return true;
    }
    if target_count == 1 {
        format(out, verb_err, " ", mode_cnt, " advancements ", prep, " ", first_target, " ", reason, " them");
    } else {
        format(out, verb_err, " ", mode_cnt, " advancements ", prep, " ", target_count, " players ", reason, " them");
    }
    return false;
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

fn adv_mode_mask(mode: const u8[:], adv_idx: i64) -> u64, bool {
    let lo, hi, ok = adv_mode_masks(mode, adv_idx);
    if !ok || (lo == 0 && hi == 0) {
        g_last_mode_lo = 0;
        g_last_mode_hi = 0;
        g_last_mode_valid = false;
        return 0, ok;
    }
    g_last_mode_lo = lo;
    g_last_mode_hi = hi;
    g_last_mode_valid = true;
    return lo, true;
}

fn adv_apply_mask(store: AdvancementStore&, username: const u8[:], mask: u64, granting: bool) -> i32 {
    let use_cached = g_last_mode_valid && mask == g_last_mode_lo && (mask != 0 || g_last_mode_hi != 0);
    let hi: u64 = if use_cached { g_last_mode_hi } else { 0 };
    g_last_mode_lo = 0;
    g_last_mode_hi = 0;
    g_last_mode_valid = false;
    return adv_apply_masks(store, username, mask, hi, granting);
}

// =============================================================================
// Vanilla Java 26.3 Per-Player Statistics Tracking (zero-heap-alloc)
// =============================================================================
