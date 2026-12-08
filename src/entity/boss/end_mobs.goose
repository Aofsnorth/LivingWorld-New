// MB8: End Mobs & Bosses extensions (Bedrock Wither 600 HP, Elder Guardian,
// Shulker peek/armor/bullet/duplication, Endermite lifetime).
namespace boss;

import std;
import math;
import entity.boss.dragon;
import entity.boss.wither;

// --- Bedrock vs Java Wither ---
const WITHER_BEDROCK_MAX_HP: f32 = 600.0;

fn spawn_wither_edition_dim(x: f64, y: f64, z: f64, is_bedrock: bool, dim: i32) -> Wither {
    var w = spawn_wither_dim(x, y, z, dim);
    if is_bedrock {
        w.max_health = WITHER_BEDROCK_MAX_HP;
        w.health = 200.0;
    }
    return w;
}

fn spawn_wither_edition(x: f64, y: f64, z: f64, is_bedrock: bool) -> Wither {
    return spawn_wither_edition_dim(x, y, z, is_bedrock, 0);
}

// Vanilla Wither skull Wither effect duration: Easy=0, Normal=200t (10s), Hard=800t (40s).
fn wither_skull_effect_ticks(difficulty: i32) -> i32 {
    if difficulty <= 1 { return 0; }
    if difficulty == 2 { return 200; }
    return 800;
}

// --- Elder Guardian ---
const ELDER_GUARDIAN_MAX_HP:         f32 = 80.0;
const ELDER_GUARDIAN_CURSE_INTERVAL: i32 = 1200; // 60 seconds
const ELDER_GUARDIAN_CURSE_RANGE_SQ: f64 = 2500.0; // 50 blocks
const ELDER_GUARDIAN_FATIGUE_TICKS:  i32 = 6000;  // 5 minutes
const ELDER_GUARDIAN_FATIGUE_AMP:    u8  = 2;     // Mining Fatigue III

struct ElderGuardian {
    x:           f64  = 0.0,
    y:           f64  = 48.0,
    z:           f64  = 0.0,
    health:      f32  = ELDER_GUARDIAN_MAX_HP,
    curse_timer: i32  = 0,
    alive:       bool = true,
    dim:         i32  = 0,
}

// Returns true when Mining Fatigue III (6000t) should be inflicted on a Survival/Adventure player.
fn tick_elder_guardian_curse_dim(eg: ElderGuardian&, px: f64, py: f64, pz: f64, is_survival_or_adv: bool, player_dim: i32) -> bool {
    if !eg.alive { return false; }
    if !is_finite(eg.health) || !(eg.health > 0.0) {
        eg.health = 0.0;
        eg.alive = false;
        return false;
    }
    if player_dim != eg.dim { return false; }
    if eg.curse_timer < 0 { eg.curse_timer = 0; }
    if eg.curse_timer < ELDER_GUARDIAN_CURSE_INTERVAL - 1 {
        eg.curse_timer++;
        return false;
    }
    eg.curse_timer = 0;
    if !is_survival_or_adv { return false; }
    if !is_finite(eg.x) || !is_finite(eg.y) || !is_finite(eg.z) || !is_finite(px) || !is_finite(py) || !is_finite(pz) {
        return false;
    }
    let dx = eg.x - px;
    let dy = eg.y - py;
    let dz = eg.z - pz;
    let dsq = dx * dx + dy * dy + dz * dz;
    return is_finite(dsq) && dsq <= ELDER_GUARDIAN_CURSE_RANGE_SQ;
}

fn tick_elder_guardian_curse(eg: ElderGuardian&, px: f64, py: f64, pz: f64, is_survival_or_adv: bool) -> bool {
    return tick_elder_guardian_curse_dim(eg, px, py, pz, is_survival_or_adv, eg.dim);
}

// --- Shulker ---
const SHULKER_MAX_HP:           f32 = 30.0;
const SHULKER_CLOSED_ARMOR:     f32 = 20.0;
const SHULKER_BULLET_DAMAGE:    f32 = 4.0;
const SHULKER_LEVITATION_TICKS: i32 = 200; // 10 seconds

struct Shulker {
    x:              f64  = 0.0,
    y:              f64  = 64.0,
    z:              f64  = 0.0,
    health:         f32  = SHULKER_MAX_HP,
    peek:           u8   = 0, // 0=closed, 30=peek, 100=open
    shoot_cooldown: i32  = 40,
    alive:          bool = true,
    dim:            i32  = 1, // world::DIM_END
}

fn shulker_armor(s: Shulker&) -> f32 {
    return if s.peek == 0 { SHULKER_CLOSED_ARMOR } else { 0.0 };
}

// Shulker closed shell deflects arrows completely and applies 20 armor points (0 toughness);
// open/peeking shell has 0 armor and takes full damage.
// Returns (applied_damage, should_duplicate).
fn damage_shulker(s: Shulker&, amount: f32, is_arrow: bool, is_shulker_bullet: bool, nearby_shulkers: i32, r: rng&) -> f32, bool {
    if !s.alive || !is_finite(amount) || !(amount > 0.0) { return 0.0, false; }
    if is_arrow && s.peek == 0 { return 0.0, false; }
    if !is_finite(s.health) || !(s.health > 0.0) {
        s.health = 0.0;
        s.alive = false;
        return 0.0, false;
    }
    var effective = amount;
    let armor = shulker_armor(s);
    if armor > 0.0 {
        // Vanilla Java 26.3 armor formula (toughness = 0):
        // reduced = dmg * (1 - min(20, max(def/5, def - 4*dmg/8)) / 25)
        let dmg_d:   f64 = amount;
        let armor_d: f64 = armor;
        let a = armor_d / 5.0;
        let b = armor_d - (4.0 * dmg_d) / 8.0;
        var m = if a > b { a } else { b };
        if m < 0.0 { m = 0.0; }
        if m > 20.0 { m = 20.0; }
        effective = (dmg_d * (1.0 - m / 25.0)) as f32;
    }
    if !is_finite(effective) || !(effective > 0.0) { return 0.0, false; }
    let applied = if effective > s.health { s.health } else { effective };
    s.health -= applied;
    if !(s.health > 0.0) {
        s.health = 0.0;
        s.alive = false;
        return applied, false;
    }
    // Vanilla 1.17+ / 26.3 Shulker.hurtServer: below 50% HP, 25% chance to teleport away
    // instead of entering hitByShulkerBullet() duplication.
    var dup = false;
    if is_shulker_bullet {
        if s.health < SHULKER_MAX_HP * 0.5 && r.rand_int(4) == 0 {
            return applied, false;
        }
        if s.peek > 0 && nearby_shulkers < 5 {
            let clamped_nearby = if nearby_shulkers < 0 { 0 } else { nearby_shulkers };
            let chance = 1.0 - (clamped_nearby as f32) * 0.2;
            if r.rand_f32() < chance {
                dup = true;
            }
        }
    }
    return applied, dup;
}

// --- Endermite ---
const ENDERMITE_MAX_HP:         f32 = 8.0;
const ENDERMITE_LIFETIME_TICKS: i32 = 2400; // 2 minutes

struct Endermite {
    health:     f32  = ENDERMITE_MAX_HP,
    life_ticks: i32  = 0,
    persistent: bool = false,
    alive:      bool = true,
    dim:        i32  = 0,
}

// Returns true when Endermite despawns from 2400-tick lifetime expiration.
fn tick_endermite(em: Endermite&) -> bool {
    if !em.alive { return false; }
    if !is_finite(em.health) || !(em.health > 0.0) {
        em.health = 0.0;
        em.alive = false;
        return false;
    }
    if em.persistent { return false; }
    if em.life_ticks < 0 { em.life_ticks = 0; }
    if em.life_ticks < ENDERMITE_LIFETIME_TICKS - 1 {
        em.life_ticks++;
        return false;
    }
    em.life_ticks = ENDERMITE_LIFETIME_TICKS;
    em.alive = false;
    return true;
}
