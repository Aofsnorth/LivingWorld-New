// Deterministic unit tests for Java 26.3 vanilla combat damage pipeline formulas
// in src/gameplay/combat/damage.goose.

import std;
import math;
import lw from "../src";
import lw.gameplay.combat;

fn approx_f64(a: f64, b: f64) -> bool {
    return abs(a - b) < 0.000001;
}

fn test_critical_hit_multiplier() {
    assert(approx_f64(combat::critical(8.0), 12.0));
    assert(approx_f64(combat::critical(7.0), 10.5));
    assert(approx_f64(combat::critical(0.0), 0.0));
    assert(approx_f64(combat::critical(-4.0), 0.0));
    assert(combat::is_critical_hit(true, false, false, false));
    assert(!combat::is_critical_hit(false, false, false, false));
    assert(!combat::is_critical_hit(true, true, false, false));
    assert(!combat::is_critical_hit(true, false, true, false));
    assert(!combat::is_critical_hit(true, false, false, true));
}

fn test_armor_and_toughness_formula() {
    // Zero armor
    assert(approx_f64(combat::after_armor(10.0, 0.0, 0.0), 10.0));
    // Non-positive damage returns 0.0
    assert(approx_f64(combat::after_armor(0.0, 20.0, 8.0), 0.0));
    assert(approx_f64(combat::after_armor(-5.0, 20.0, 8.0), 0.0));

    // Full Iron (def=15, tough=0): dmg=10 -> max(3, 15 - 40/8) = 10 -> 10 * (1 - 10/25) = 6.0
    assert(approx_f64(combat::after_armor(10.0, 15.0, 0.0), 6.0));
    // Full Iron high damage (floor defense/5 = 3.0): dmg=40 -> 40 * (1 - 3/25) = 35.2
    assert(approx_f64(combat::after_armor(40.0, 15.0, 0.0), 35.2));

    // Full Diamond (def=20, tough=8): dmg=10 -> max(4, 20 - 40/16) = 17.5 -> 10 * (1 - 17.5/25) = 3.0
    assert(approx_f64(combat::after_armor(10.0, 20.0, 8.0), 3.0));
    // Full Diamond high damage (floor defense/5 = 4.0): dmg=100 -> 100 * (1 - 4/25) = 84.0
    assert(approx_f64(combat::after_armor(100.0, 20.0, 8.0), 84.0));

    // Full Netherite (def=20, tough=12): dmg=10 -> max(4, 20 - 40/20) = 18.0 -> 10 * (1 - 18/25) = 2.8
    assert(approx_f64(combat::after_armor(10.0, 20.0, 12.0), 2.8));

    // Over-capped defense (def=30, tough=20): min(20, max(6, 30 - 4*5/28)) = 20 -> 5 * (1 - 20/25) = 1.0
    assert(approx_f64(combat::after_armor(5.0, 30.0, 20.0), 1.0));

    // Negative toughness is clamped to 0.0 (avoids divide-by-zero at -8.0)
    assert(approx_f64(combat::after_armor(10.0, 15.0, -8.0), 6.0));
}

fn test_resistance_formula() {
    assert(approx_f64(combat::after_resistance(10.0, 0), 10.0));
    assert(approx_f64(combat::after_resistance(10.0, 1), 8.0));
    assert(approx_f64(combat::after_resistance(10.0, 2), 6.0));
    assert(approx_f64(combat::after_resistance(10.0, 3), 4.0));
    assert(approx_f64(combat::after_resistance(10.0, 4), 2.0));
    assert(approx_f64(combat::after_resistance(10.0, 5), 0.0));
    assert(approx_f64(combat::after_resistance(10.0, 6), 0.0));
    // Non-positive damage guard
    assert(approx_f64(combat::after_resistance(0.0, 0), 0.0));
    assert(approx_f64(combat::after_resistance(-5.0, 0), 0.0));
    assert(approx_f64(combat::after_resistance(-5.0, 1), 0.0));
}

fn test_protection_epf_formula() {
    assert(approx_f64(combat::after_protection(10.0, -2), 10.0));
    assert(approx_f64(combat::after_protection(10.0, 0), 10.0));
    assert(approx_f64(combat::after_protection(10.0, 4), 8.4));
    assert(approx_f64(combat::after_protection(10.0, 16), 3.6));
    assert(approx_f64(combat::after_protection(10.0, 20), 2.0));
    // Capped at EPF 20 (80% max reduction)
    assert(approx_f64(combat::after_protection(10.0, 25), 2.0));
    assert(approx_f64(combat::after_protection(-3.0, 10), 0.0));
}

fn test_full_java263_damage_pipeline() {
    // 1. Critical hit (1.5x) MUST apply BEFORE armor (nonlinear toughness formula):
    //    base=10, crit -> 15; Diamond (def=20, tough=8):
    //    eff_def = max(4, 20 - 4*15/16) = 16.25 -> 15 * (1 - 16.25/25) = 15 * 0.35 = 5.25
    //    (If crit were applied after armor: 3.0 * 1.5 = 4.5 != 5.25)
    let crit_diamond = combat::resolve_damage(10.0, true, 20.0, 8.0, 0);
    assert(approx_f64(crit_diamond, 5.25));

    // 2. Full pipeline: crit -> armor -> Resistance II (0.6x) -> Protection EPF 16 (1 - 16/25 = 0.36x)
    //    5.25 * 0.6 * 0.36 = 1.134
    let full_epf16 = combat::resolve_damage_with_epf(10.0, true, 20.0, 8.0, 16, 2);
    assert(approx_f64(full_epf16, 1.134));

    // 3. Protection EPF cap at 20 inside full pipeline: EPF 24 == EPF 20 (0.2x)
    //    5.25 * 0.6 * 0.20 = 0.63
    let full_epf24 = combat::resolve_damage_with_epf(10.0, true, 20.0, 8.0, 24, 2);
    assert(approx_f64(full_epf24, 0.63));

    // 4. Resistance V yields total immunity regardless of crit/armor/EPF
    assert(approx_f64(combat::resolve_damage_with_epf(20.0, true, 0.0, 0.0, 0, 5), 0.0));

    // 5. swing_final_damage applies crit -> armor (player only) -> resistance
    let sw = combat::AttackSwing { base_damage: 10.0, is_critical: true };
    assert(approx_f64(combat::swing_final_damage(sw, 20.0, 8.0, 1, true), 4.2));
    assert(approx_f64(combat::swing_final_damage(sw, 20.0, 8.0, 1, false), 12.0));
}

fn main() {
    test_critical_hit_multiplier();
    test_armor_and_toughness_formula();
    test_resistance_formula();
    test_protection_epf_formula();
    test_full_java263_damage_pipeline();
    print("[PASS] test_area09_combat");
}
