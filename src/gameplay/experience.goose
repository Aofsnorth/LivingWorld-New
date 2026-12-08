// Vanilla edition-agnostic Experience (XP) progression and orb splitting.
//
// Public invariants:
// - Pure deterministic XP curves: `split_into_orbs` greedily partitions any positive `total` using `ORB_THRESHOLDS`
//   into vanilla orb sizes summing exactly to `total` (empty for `total <= 0`).
// - `state_from_total_xp` and `add_points` clamp `total_xp >= 0`, `level >= 0`, and `progress` to `[0.0, 1.0)`.
namespace experience;

import std;
import math;

const ORB_THRESHOLDS: i32[11] = [2477, 1237, 617, 307, 149, 73, 37, 17, 7, 3, 1];
const MAX_XP_I32:     i32     = 2147483647;
const MAX_XP_I64:     i64     = 2147483647;
const MAX_LEVEL_I32:  i32     = 21863; // Highest level with total_xp_for_level(level) <= MAX_XP_I32 (2147407943)

struct State {
    total_xp: i32 = 0,
    level:    i32 = 0,
    progress: f32 = 0.0,
}

fn round_to_orb_size(value: i32) -> i32 {
    for t in ORB_THRESHOLDS {
        if value >= t { return t; }
    }
    return 1;
}

fn split_into_orbs(total: i32) -> i32[>..] {
    var orbs: i32[>..] = [];
    if total <= 0 { return orbs; }
    var rem = total;
    while rem > 0 {
        let sz = round_to_orb_size(rem);
        orbs.push(sz);
        rem -= sz;
    }
    return orbs;
}

fn count_orbs(total: i32) -> i64 {
    if total <= 0 { return 0; }
    var count: i64 = 0;
    var rem:   i32 = total;
    for t in ORB_THRESHOLDS {
        if rem >= t {
            let q = rem / t;
            count += q;
            rem -= q * t;
        }
    }
    return count;
}

fn xp_to_next_level(level: i32) -> i32 {
    if level < 0 { return 7; }
    if level <= 15 { return 2 * level + 7; }
    if level <= 30 { return 5 * level - 38; }
    let li: i64 = level;
    let v = 9 * li - 158;
    return if v > MAX_XP_I64 { MAX_XP_I32 } else { v as i32 };
}

fn total_xp_for_level_i64(level: i32) -> i64 {
    if level <= 0 { return 0; }
    let li: i64 = level;
    if level <= 16 { return li * li + 6 * li; }
    if level <= 31 { return (5 * li * li - 81 * li + 720) / 2; }
    if level > MAX_LEVEL_I32 { return MAX_XP_I64 + 1; }
    return (9 * li * li - 325 * li + 4440) / 2;
}

fn total_xp_for_level(level: i32) -> i32 {
    if level <= 0 { return 0; }
    if level > MAX_LEVEL_I32 { return MAX_XP_I32; }
    let v = total_xp_for_level_i64(level);
    return if v > MAX_XP_I64 { MAX_XP_I32 } else { v as i32 };
}

fn state_from_total_xp(total: i32) -> State {
    if total <= 0 { return State {}; }
    let total64: i64 = total;
    var lo: i32 = 0;
    var hi: i32 = MAX_LEVEL_I32;
    while lo < hi {
        let mid = lo + (hi - lo + 1) / 2;
        if total_xp_for_level_i64(mid) <= total64 {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    let lvl = lo;
    let into_level = total64 - total_xp_for_level_i64(lvl);
    let needed = xp_to_next_level(lvl);
    var prog: f32 = 0.0;
    if needed > 0 {
        prog = (into_level as f32) / needed;
        if !(prog >= 0.0) { prog = 0.0; }
        else if prog >= 1.0 { prog = 0.9999999; }
    }
    return State { total_xp: total, level: lvl, progress: prog };
}

fn add_points(s: State, delta: i32) -> State {
    if delta == 0 {
        if s.total_xp >= 0 && s.level >= 0 && s.level <= MAX_LEVEL_I32 && s.progress >= 0.0 && s.progress < 1.0 {
            return s;
        }
        return restore_state(s.total_xp, s.level, s.progress);
    }
    let cur_total64: i64 = if s.total_xp < 0 { 0 } else { s.total_xp };
    let total64 = cur_total64 + delta;
    if total64 <= 0 { return State {}; }
    if total64 >= MAX_XP_I64 { return state_from_total_xp(MAX_XP_I32); }
    let total = total64 as i32;
    var lvl = if s.level < 0 { 0 } else if s.level > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { s.level };
    var base_prog: f32 = s.progress;
    if !(base_prog >= 0.0) { base_prog = 0.0; }
    else if base_prog >= 1.0 { base_prog = 0.9999999; }
    var prog: f32 = base_prog + (delta as f32) / xp_to_next_level(lvl);
    while prog < 0.0 {
        let rem = prog * xp_to_next_level(lvl);
        if lvl <= 0 {
            prog = 0.0;
            break;
        }
        lvl--;
        prog = 1.0 + rem / xp_to_next_level(lvl);
    }
    while prog >= 1.0 {
        if lvl >= MAX_LEVEL_I32 {
            return state_from_total_xp(total);
        }
        let rem = (prog - 1.0) * xp_to_next_level(lvl);
        lvl++;
        prog = rem / xp_to_next_level(lvl);
    }
    if !(prog >= 0.0) { prog = 0.0; }
    else if prog >= 1.0 { prog = 0.9999999; }
    return State { total_xp: total, level: lvl, progress: prog };
}

// Vanilla Java 26.3 ServerPlayer.setExperienceLevels: updates `level` without mutating `total_xp` or `progress`.
fn set_levels(s: State, level: i32) -> State {
    let cur_total = if s.total_xp < 0 { 0 } else { s.total_xp };
    let lvl = if level < 0 { 0 } else if level > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { level };
    var prog: f32 = s.progress;
    if !(prog >= 0.0) { prog = 0.0; }
    else if prog >= 1.0 { prog = 0.9999999; }
    return State { total_xp: cur_total, level: lvl, progress: prog };
}

// Vanilla Java 26.3 ServerPlayer.setExperiencePoints / ExperienceCommand.Type.POINTS.set:
// updates `progress` within the current level without mutating `total_xp` or `level`.
// Returns false when `points > xp_to_next_level(level)` (matching Vanilla ERROR_SET_POINTS_INVALID).
fn set_points(s: State, points: i32) -> State, bool {
    let cur_total = if s.total_xp < 0 { 0 } else { s.total_xp };
    let cur_lvl = if s.level < 0 { 0 } else if s.level > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { s.level };
    let needed = xp_to_next_level(cur_lvl);
    if points < 0 || points > needed {
        return s, false;
    }
    var prog: f32 = 0.0;
    if needed > 0 {
        let max_prog: f32 = ((needed - 1) as f32) / needed;
        prog = (points as f32) / needed;
        if !(prog >= 0.0) { prog = 0.0; }
        else if prog > max_prog { prog = max_prog; }
    }
    return State { total_xp: cur_total, level: cur_lvl, progress: prog }, true;
}

fn add_levels(s: State, delta_levels: i32) -> State {
    let cur_lvl64: i64 = if s.level < 0 { 0 } else if s.level > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { s.level };
    let target64 = cur_lvl64 + delta_levels;
    if target64 < 0 { return State {}; }
    let target: i32 = if target64 > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { target64 as i32 };
    let base64 = total_xp_for_level_i64(target);
    let clamped_prog: f64 = if !(s.progress >= 0.0) { 0.0 } else if s.progress >= 1.0 { 0.9999999 } else { s.progress };
    let needed = xp_to_next_level(target);
    let needed64: i64 = needed;
    var extra64 = round(clamped_prog * needed) as i64;
    if extra64 < 0 { extra64 = 0; }
    else if extra64 >= needed64 { extra64 = needed64 - 1; }
    let sum64 = base64 + extra64;
    let total: i32 = if sum64 <= 0 { 0 } else if sum64 > MAX_XP_I64 { MAX_XP_I32 } else { sum64 as i32 };
    return state_from_total_xp(total);
}

// Vanilla XP orb pickup with optional Mending gear repair (2 durability per 1 XP).
// Matches Vanilla ExperienceOrb.repairPlayerItems: floor division (repaired / 2) for XP consumed,
// so odd durability repair (e.g. 1 damage from 1 XP) leaves 1 - (1 / 2) = 1 leftover XP.
// Returns (updated_xp_state, durability_repaired).
fn pickup_xp(s: State, orb_xp: i32, mending_damage: i32) -> State, i32 {
    if orb_xp <= 0 { return s, 0; }
    if mending_damage > 0 {
        let orb64: i64 = orb_xp;
        let max_repair64 = orb64 * 2;
        let dmg64: i64 = mending_damage;
        let repaired = if max_repair64 < dmg64 { max_repair64 as i32 } else { mending_damage };
        let xp_used = repaired / 2;
        let leftover = orb_xp - xp_used;
        if leftover > 0 {
            return add_points(s, leftover), repaired;
        }
        return s, repaired;
    }
    return add_points(s, orb_xp), 0;
}

// Vanilla ExperienceOrb.repairPlayerItems multi-slot Mending repair:
// Repeatedly selects a random damaged Mending slot (slot_damages[i] > 0), repairs
// min(rem_xp * 2, damage), consumes (repaired / 2) XP (floor division), and continues
// with any leftover XP until XP is exhausted or all Mending slots are fully repaired.
// Remaining XP is awarded to the player via add_points. Returns (updated_state, total_repaired).
fn pickup_xp_mending_slots(s: State, orb_xp: i32, slot_damages: i32[>..]&, seed: u64) -> State, i32 {
    if orb_xp <= 0 { return s, 0; }
    var rem = orb_xp;
    var total_repaired64: i64 = 0;
    var rng = seed;
    while rem > 0 {
        var cand_count: u64 = 0;
        for i in slot_damages.len {
            if slot_damages[i] > 0 { cand_count++; }
        }
        if cand_count == 0 { break; }
        rng = rng * 6364136223846793005 + 1442695040888963407;
        let target_ord = (rng >> 33) % cand_count;
        var seen: u64 = 0;
        var pick: i64 = -1;
        for i in slot_damages.len {
            if slot_damages[i] > 0 {
                if seen == target_ord {
                    pick = i;
                    break;
                }
                seen++;
            }
        }
        if pick < 0 { break; }
        let rem64: i64 = rem;
        let max_repair64 = rem64 * 2;
        let dmg64: i64 = slot_damages[pick];
        let repaired = if max_repair64 < dmg64 { max_repair64 as i32 } else { slot_damages[pick] };
        slot_damages[pick] -= repaired;
        total_repaired64 += repaired;
        if repaired <= 0 { break; }
        let xp_used = repaired / 2;
        rem -= xp_used;
    }
    let total_repaired: i32 = if total_repaired64 > MAX_XP_I64 { MAX_XP_I32 } else { total_repaired64 as i32 };
    if rem > 0 {
        return add_points(s, rem), total_repaired;
    }
    return s, total_repaired;
}

// Restore persisted XP state across player reconnects without clobbering exact Java 26.3
// f32 (level, progress) pairs when total_xp alone would round across a level boundary
// (e.g. total_xp=550 -> level=19, progress=0.99999988f from add_points).
fn restore_state(total_xp: i32, level: i32, progress: f32) -> State {
    var clamped_total = if total_xp < 0 { 0 } else { total_xp };
    var clamped_level = if level < 0 { 0 } else if level > MAX_LEVEL_I32 { MAX_LEVEL_I32 } else { level };
    var clamped_prog = progress;
    if !(clamped_prog >= 0.0) { clamped_prog = 0.0; }
    else if clamped_prog >= 1.0 { clamped_prog = 0.9999999; }
    if clamped_level > 0 || clamped_prog > 0.0 {
        if clamped_total == 0 {
            let base64 = total_xp_for_level_i64(clamped_level);
            let clamped_prog64: f64 = clamped_prog;
            let needed = xp_to_next_level(clamped_level);
            let needed64: i64 = needed;
            var extra64 = round(clamped_prog64 * needed) as i64;
            if extra64 < 0 { extra64 = 0; }
            else if extra64 >= needed64 { extra64 = needed64 - 1; }
            let sum64 = base64 + extra64;
            clamped_total = if sum64 <= 0 { 0 } else if sum64 > MAX_XP_I64 { MAX_XP_I32 } else { sum64 as i32 };
        }
        return State { total_xp: clamped_total, level: clamped_level, progress: clamped_prog };
    }
    if clamped_total > 0 {
        return state_from_total_xp(clamped_total);
    }
    return State {};
}

// Vanilla player death XP drop: min(level * 7, 100).
fn death_xp_drop(level: i32) -> i32 {
    if level <= 0 { return 0; }
    if level >= 15 { return 100; }
    return level * 7;
}
