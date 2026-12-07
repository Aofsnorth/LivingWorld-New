// MB4: Hostile Overworld B vanilla 26.3 mechanics (Enderman, Witch, Phantom,
// Silverfish, Breeze, Warden, Guardian, Illagers).
namespace mob;

import std;
import math;

// --- Enderman ---
const ENDERMAN_TELEPORT_ATTEMPTS: i32 = 64;
const ENDERMAN_TELEPORT_HORIZ:    i32 = 32;
const ENDERMAN_TELEPORT_VERT:     i32 = 32; // Enderman.teleport(): nextInt(64) - 32 ([-32, +31])

// Vanilla Enderman gaze check: player wearing carved pumpkin never aggravates Enderman.
fn enderman_is_stared_at(wearing_carved_pumpkin: bool, look_dot: f64, dist: f64, has_los: bool) -> bool {
    if wearing_carved_pumpkin || !has_los || !is_finite(look_dot) || !is_finite(dist) || dist <= 0.0 || dist > 64.0 {
        return false;
    }
    // Vanilla threshold: dot > 1.0 - 0.025 / dist
    return look_dot > (1.0 - 0.025 / dist);
}

// --- Witch ---
enum WitchPotionKind {
    None,
    WaterBreathing,
    FireResistance,
    Healing,
    Swiftness,
    Slowness,
    Poison,
    Weakness,
    Harming,
}

// Vanilla Witch self-drinking priority (Water Breathing > Fire Resistance > Healing > Swiftness).
fn witch_choose_self_potion(
    underwater:     bool,
    on_fire:        bool,
    health:         f32,
    max_health:     f32,
    target_dist_sq: f64,
    has_speed:      bool,
    r:              rng&,
) -> WitchPotionKind {
    if underwater && r.rand_f32() < 0.15 { return WitchPotionKind.WaterBreathing; }
    if on_fire && r.rand_f32() < 0.15 { return WitchPotionKind.FireResistance; }
    if health < max_health && r.rand_f32() < 0.05 { return WitchPotionKind.Healing; }
    if target_dist_sq > 121.0 && !has_speed && r.rand_f32() < 0.50 { return WitchPotionKind.Swiftness; }
    return WitchPotionKind.None;
}

// Vanilla Witch offensive splash potion selection.
fn witch_choose_attack_potion(
    target_dist_sq:  f64,
    target_hp:       f32,
    target_slowed:   bool,
    target_poisoned: bool,
    target_weakened: bool,
    r:               rng&,
) -> WitchPotionKind {
    if target_dist_sq >= 64.0 && !target_slowed { return WitchPotionKind.Slowness; }
    if target_hp >= 8.0 && !target_poisoned { return WitchPotionKind.Poison; }
    if target_dist_sq <= 9.0 && !target_weakened && r.rand_f32() < 0.25 { return WitchPotionKind.Weakness; }
    return WitchPotionKind.Harming;
}

// --- Phantom ---
const PHANTOM_INSOMNIA_TICKS: i64 = 72000; // 3 in-game days without sleep

enum PhantomPhase {
    Circle,
    Swoop,
}

fn phantom_can_spawn_for_player(ticks_since_sleep: i64, is_night: bool, sky_exposed: bool) -> bool {
    return is_night && sky_exposed && ticks_since_sleep >= PHANTOM_INSOMNIA_TICKS;
}

// --- Silverfish ---
const SILVERFISH_CALL_HORIZ: i32 = 10;
const SILVERFISH_CALL_VERT:  i32 = 5;

fn silverfish_in_call_range(dx: i32, dy: i32, dz: i32) -> bool {
    return dx >= -SILVERFISH_CALL_HORIZ && dx <= SILVERFISH_CALL_HORIZ
        && dy >= -SILVERFISH_CALL_VERT && dy <= SILVERFISH_CALL_VERT
        && dz >= -SILVERFISH_CALL_HORIZ && dz <= SILVERFISH_CALL_HORIZ;
}

// --- Breeze (Java 26.3) ---
const BREEZE_MAX_HP:          f32 = 30.0;
const BREEZE_WIND_CHARGE_DMG: f32 = 1.0;
const BREEZE_LEAP_COOLDOWN:   i32 = 10; // LongJump.JUMP_COOLDOWN_TICKS (2 when hurt)
const BREEZE_SHOOT_COOLDOWN:  i32 = 10; // Shoot.SHOOT_COOLDOWN_TICKS (+15t charge, +4t recover)

fn breeze_deflects_projectile(is_arrow_or_trident_or_fireball: bool) -> bool {
    return is_arrow_or_trident_or_fireball;
}

// --- Warden ---
const WARDEN_MAX_HP:            f32 = 500.0;
const WARDEN_ANGER_MAX:         i32 = 150;
const WARDEN_ANGER_AGITATED:    i32 = 80; // AngerLevel.ANGRY threshold (AngerLevel.AGITATED is 40)
const WARDEN_ANGER_VIBRATION:   i32 = 35;
const WARDEN_ANGER_HURT:        i32 = 100;
const WARDEN_SONIC_RANGE_H:     f64 = 15.0;
const WARDEN_SONIC_RANGE_V:     f64 = 20.0;
const WARDEN_SONIC_CHARGE:      i32 = 34;
const WARDEN_SONIC_COOLDOWN:    i32 = 40;
const WARDEN_SONIC_DAMAGE:      f32 = 10.0; // Normal difficulty; bypasses armor & shields
const WARDEN_ANGER_DECAY_TICKS: i32 = 20;   // -1 anger per second
const WARDEN_DARKNESS_INTERVAL: i32 = 120;  // 6 seconds
const WARDEN_DARKNESS_DURATION: i32 = 260;  // 13 seconds
const WARDEN_DARKNESS_RANGE_SQ: f64 = 400.0; // 20 blocks

struct WardenAnger {
    anger:          i32 = 0,
    decay_timer:    i32 = 0,
    sonic_cooldown: i32 = 0,
    sonic_charge:   i32 = 0,
}

fn warden_add_anger(w: WardenAnger&, delta: i32) {
    let next = (w.anger as i64) + delta;
    if next > WARDEN_ANGER_MAX {
        w.anger = WARDEN_ANGER_MAX;
    } else if next < 0 {
        w.anger = 0;
    } else {
        w.anger = next as i32;
    }
}

fn tick_warden_anger(w: WardenAnger&) {
    if w.sonic_cooldown > 0 {
        w.sonic_cooldown--;
    }
    if w.anger > 0 {
        w.decay_timer++;
        if w.decay_timer >= WARDEN_ANGER_DECAY_TICKS {
            w.decay_timer = 0;
            w.anger--;
        }
    } else {
        w.decay_timer = 0;
    }
}

fn warden_is_agitated(w: WardenAnger&) -> bool {
    return w.anger >= WARDEN_ANGER_AGITATED;
}

fn warden_can_sonic_boom(w: WardenAnger&, dx: f64, dy: f64, dz: f64) -> bool {
    if !warden_is_agitated(w) || w.sonic_cooldown > 0 { return false; }
    let ady = if dy < 0.0 { -dy } else { dy };
    // Java 26.3 Entity.closerThan(target, 15.0, 20.0) uses strict '<' on both XZ and Y.
    return (dx * dx + dz * dz) < (WARDEN_SONIC_RANGE_H * WARDEN_SONIC_RANGE_H) && ady < WARDEN_SONIC_RANGE_V;
}

// --- Guardian ---
const GUARDIAN_MAX_HP:        f32 = 30.0;
const GUARDIAN_LASER_TICKS:   i32 = 80;
const GUARDIAN_SPIKES_THORNS: f32 = 2.0;

fn guardian_laser_damage(difficulty: i32) -> f32, f32 {
    // Returns (normal_damage, magic_damage): Peaceful=0, Easy=4+1, Normal=6+2 (kept for test_area08_mobs:1187), Hard=9+3.
    if difficulty <= 0 { return 0.0, 0.0; }
    if difficulty == 1 { return 4.0, 1.0; }
    if difficulty == 2 { return 6.0, 2.0; }
    return 9.0, 3.0;
}

// --- Illagers & Ravager ---
const RAVAGER_MAX_HP:          f32 = 100.0;
const RAVAGER_MELEE_DAMAGE:    f32 = 12.0;
const RAVAGER_STUN_TICKS:      i32 = 40;
const RAVAGER_ROAR_DELAY:      i32 = 20;
const RAVAGER_ROAR_DAMAGE:     f32 = 6.0;
const VINDICATOR_AXE_DAMAGE:   f32 = 13.0; // Normal difficulty
const PILLAGER_CROSSBOW_TICKS: i32 = 25;

struct RavagerState {
    stun_ticks: i32 = 0,
    roar_ticks: i32 = 0,
}

// Shield block against Ravager has 50% chance to stun for 40 ticks (only when roarTick == 0), followed by roar.
fn ravager_on_shield_block(st: RavagerState&, r: rng&) -> bool {
    if st.roar_ticks != 0 { return false; }
    if r.rand_int(2) == 0 {
        st.stun_ticks = RAVAGER_STUN_TICKS;
        return true;
    }
    return false;
}

// Returns true on the tick the Ravager unleashes its roar (6 dmg + knockback, vanilla roarTick == 10).
fn tick_ravager_stun(st: RavagerState&) -> bool {
    if st.stun_ticks > 0 {
        st.stun_ticks--;
        if st.stun_ticks == 0 && st.roar_ticks <= 0 {
            st.roar_ticks = RAVAGER_ROAR_DELAY;
        }
        return false;
    }
    if st.roar_ticks > 0 {
        st.roar_ticks--;
        if st.roar_ticks == 10 {
            return true;
        }
    }
    return false;
}
