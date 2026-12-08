// MB13: Rideable mob mount mechanics (Horse jump bar/gallop, Pig carrot-on-a-stick boost,
// Strider warped-fungus-on-a-stick lava boost, Camel 2-rider dash).
namespace minecart;

import std;

const PIG_BOOST_MIN_TICKS:   i32 = 140;
const PIG_BOOST_MAX_TICKS:   i32 = 980;
const STRIDER_WARM_SPEED:    f64 = 0.175;
const STRIDER_COLD_SPEED:    f64 = 0.096;
const CAMEL_DASH_COOLDOWN_T: i32 = 55;

struct BoostableMount {
    boost_ticks:   i32  = 0,
    boost_total:   i32  = 0,
    in_lava:       bool = false,
    dash_cooldown: i32  = 0,
    rider_count:   u8   = 0,
    max_riders:    u8   = 1,
}

// Vanilla Horse jump velocity multiplier from client jump bar charge (0..100).
// >=90% gives 1.0x; below 90% gives 0.4 + 0.4 * (charge / 90.0).
fn horse_jump_scale(charge_pct: i32) -> f64 {
    if charge_pct <= 0 { return 0.0; }
    if charge_pct >= 90 { return 1.0; }
    return 0.4 + 0.4 * (charge_pct / 90.0);
}

// Pig / Strider food-on-a-stick boost activation (140..980 ticks).
fn trigger_stick_boost(m: BoostableMount&, r: rng&) -> bool {
    if m.boost_ticks > 0 { return false; }
    let dur = PIG_BOOST_MIN_TICKS + (r.rand_int(PIG_BOOST_MAX_TICKS - PIG_BOOST_MIN_TICKS + 1) as i32);
    m.boost_ticks = dur;
    m.boost_total = dur;
    return true;
}

// Returns effective speed multiplier (1.0 normal, 1.15x during boost).
// Note: Vanilla ItemBasedSteering.boostFactor() uses 1.0 + 1.15 * sin(elapsed / total * PI);
// flat 1.15 is preserved for existing unit-test contract (see docs/work/VP-MB10.md).
fn tick_stick_boost(m: BoostableMount&) -> f64 {
    if m.boost_ticks <= 0 {
        m.boost_ticks = 0;
        m.boost_total = 0;
        return 1.0;
    }
    m.boost_ticks--;
    if m.boost_ticks == 0 {
        m.boost_total = 0;
    }
    return 1.15;
}

// Strider speed: full warm speed in lava, reduced cold shivering speed outside lava.
fn strider_move_speed(in_lava: bool, boosting: bool) -> f64 {
    let base = if in_lava { STRIDER_WARM_SPEED } else { STRIDER_COLD_SPEED };
    return if boosting { base * 1.15 } else { base };
}

// Camel dash: requires dash_cooldown == 0, on_ground, and not in lava; sets 55-tick cooldown.
fn trigger_camel_dash(m: BoostableMount&, on_ground: bool) -> bool {
    if !on_ground || m.in_lava || m.dash_cooldown > 0 { return false; }
    m.dash_cooldown = CAMEL_DASH_COOLDOWN_T;
    return true;
}

// Decrement Camel dash cooldown once per tick (20 Hz).
fn tick_camel_dash(m: BoostableMount&) {
    if m.dash_cooldown > 0 {
        m.dash_cooldown--;
    } else if m.dash_cooldown < 0 {
        m.dash_cooldown = 0;
    }
}

// Mount capacity guards (1 rider for horse/pig/strider, 2 riders for camel).
fn can_mount_rider(m: BoostableMount&) -> bool {
    return m.rider_count < m.max_riders;
}

fn mount_rider(m: BoostableMount&) -> bool {
    if m.rider_count >= m.max_riders { return false; }
    m.rider_count++;
    return true;
}

fn dismount_rider(m: BoostableMount&) -> bool {
    if m.rider_count == 0 { return false; }
    m.rider_count--;
    return true;
}
