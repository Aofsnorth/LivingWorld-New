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

fn xp_to_next_level(level: i32) -> i32 {
    if level < 0 { return 7; }
    if level <= 15 { return 2 * level + 7; }
    if level <= 30 { return 5 * level - 38; }
    return 9 * level - 158;
}

fn total_xp_for_level(level: i32) -> i32 {
    if level <= 0 { return 0; }
    if level <= 16 { return level * level + 6 * level; }
    let lf = level as f64;
    if level <= 31 {
        return round(2.5 * lf * lf - 40.5 * lf + 360.0) as i32;
    }
    return round(4.5 * lf * lf - 162.5 * lf + 2220.0) as i32;
}

fn state_from_total_xp(total: i32) -> State {
    if total <= 0 { return State {}; }
    var lvl: i32 = 0;
    while total_xp_for_level(lvl + 1) <= total {
        lvl++;
    }
    let into_level = total - total_xp_for_level(lvl);
    let needed = xp_to_next_level(lvl);
    var prog: f32 = 0.0;
    if needed > 0 {
        prog = (into_level as f32) / needed;
        if prog < 0.0 { prog = 0.0; }
        else if prog >= 1.0 { prog = 0.9999; }
    }
    return State { total_xp: total, level: lvl, progress: prog };
}

fn add_points(s: State, delta: i32) -> State {
    if delta == 0 { return s; }
    var total = s.total_xp + delta;
    if total < 0 { total = 0; }
    var lvl = s.level;
    var prog: f32 = s.progress + (delta as f32) / xp_to_next_level(lvl);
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
        let rem = (prog - 1.0) * xp_to_next_level(lvl);
        lvl++;
        prog = rem / xp_to_next_level(lvl);
    }
    return State { total_xp: total, level: lvl, progress: prog };
}

fn add_levels(s: State, delta_levels: i32) -> State {
    let target = s.level + delta_levels;
    if target <= 0 { return State {}; }
    let base = total_xp_for_level(target);
    let extra = round((s.progress as f64) * xp_to_next_level(target)) as i32;
    return state_from_total_xp(base + extra);
}

// Vanilla XP orb pickup with optional Mending gear repair (2 durability per 1 XP).
// Returns (updated_xp_state, durability_repaired).
fn pickup_xp(s: State, orb_xp: i32, mending_damage: i32) -> State, i32 {
    if orb_xp <= 0 { return s, 0; }
    if mending_damage > 0 {
        let max_repair = orb_xp * 2;
        let repaired = if max_repair < mending_damage { max_repair } else { mending_damage };
        let xp_used = (repaired + 1) / 2;
        let leftover = orb_xp - xp_used;
        if leftover > 0 {
            return add_points(s, leftover), repaired;
        }
        return s, repaired;
    }
    return add_points(s, orb_xp), 0;
}

// Restore persisted XP state across player reconnects without clobbering exact Java 26.3
// f32 (level, progress) pairs when total_xp alone would round across a level boundary
// (e.g. total_xp=550 -> level=19, progress=0.99999988f from add_points).
fn restore_state(total_xp: i32, level: i32, progress: f32) -> State {
    var clamped_total = if total_xp < 0 { 0 } else { total_xp };
    var clamped_level = if level < 0 { 0 } else if level > 100000 { 100000 } else { level };
    var clamped_prog = progress;
    if clamped_prog < 0.0 { clamped_prog = 0.0; }
    if clamped_prog >= 1.0 { clamped_prog = 0.9999999; }
    if clamped_level > 0 || clamped_prog > 0.0 {
        if clamped_total == 0 {
            let base = total_xp_for_level(clamped_level);
            let extra = round((clamped_prog as f64) * xp_to_next_level(clamped_level)) as i32;
            clamped_total = base + extra;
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
    let drop = level * 7;
    return if drop > 100 { 100 } else { drop };
}
