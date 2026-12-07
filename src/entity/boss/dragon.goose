// Vanilla 26.3 Boss entities: Ender Dragon (200 HP, 10 End Crystals healing + destruction
// damage, circling/strafing/perch phases, 12000/500 XP, exit portal + dragon egg) and
// Wither (300 HP, 220-tick invuln spawn explosion, blue/black skulls, half-HP wither armor
// projectile immunity, Nether Star drop).
namespace boss;

import std;
import math;
import gameplay.item;

// --- Ender Dragon Constants ---
const DRAGON_MAX_HP:                 f32 = 200.0;
const DRAGON_CRYSTAL_COUNT:          i32 = 10;
const DRAGON_CRYSTAL_RING_RADIUS:    f64 = 42.0; // Vanilla Java 26.3 SpikeFeature (matches nether_end.goose)
const DRAGON_CRYSTAL_HEAL_RANGE_SQ:  f64 = 1024.0; // 32 blocks
const DRAGON_CRYSTAL_HEAL_INTERVAL:  i32 = 10;     // 1 HP every 10 ticks
const DRAGON_CRYSTAL_HEAL_AMOUNT:    f32 = 1.0;
const DRAGON_CRYSTAL_DESTROY_DAMAGE: f32 = 10.0;
const DRAGON_CRYSTAL_EXPLOSION:      f32 = 6.0;
const DRAGON_PERCH_DAMAGE_CAP:       f32 = 50.0;   // 25% max HP triggers takeoff
const DRAGON_PERCH_MAX_TICKS:        i32 = 200;
const DRAGON_CIRCLE_TICKS:           i32 = 240;
const DRAGON_STRAFE_TICKS:           i32 = 60;
const DRAGON_DEATH_TICKS:            i32 = 200;
const DRAGON_XP_FIRST_KILL:          i32 = 12000;
const DRAGON_XP_SUBSEQUENT_KILL:     i32 = 500;
const DRAGON_RESPAWN_CRYSTALS:       i32 = 4;
const EXIT_PORTAL_X:                 i32 = 0;
const EXIT_PORTAL_Y:                 i32 = 64;
const EXIT_PORTAL_Z:                 i32 = 0;
const EXIT_PORTAL_Y_MIN:             i32 = 1;
const EXIT_PORTAL_Y_MAX:             i32 = 222;
const DRAGON_EGG_Y_OFFSET:           i32 = 4;  // top of dy = 0..3 podium pillar
const DRAGON_EGG_Y:                  i32 = 68; // EXIT_PORTAL_Y + 4 (default top of podium pillar)
const DRAGON_CIRCLE_Y_OFFSET:        i32 = 21; // default EXIT_PORTAL_Y + 21 = 85
const DRAGON_SPAWN_Y_OFFSET:         i32 = 26; // default EXIT_PORTAL_Y + 26 = 90
const DRAGON_SPIKE_PI:               f64 = 3.141592653589793;
const DRAGON_SPIKE_ANGLE_STEP:       f64 = 0.3141592653589793; // PI / 10.0
const TWO_PI:                        f64 = 6.283185307179586;

// --- Wither Constants ---
const WITHER_MAX_HP:                f32 = 300.0;
const WITHER_SPAWN_HP:              f32 = 100.0;
const WITHER_ARMOR_HP:              f32 = 150.0; // half HP
const WITHER_INVULN_TICKS:          i32 = 220;
const WITHER_SPAWN_EXPLOSION_POWER: f32 = 7.0;
const WITHER_SKULL_COOLDOWN:        i32 = 40;
const WITHER_REGEN_INTERVAL:        i32 = 20;
const WITHER_XP:                    i32 = 50;
const WITHER_SKULL_DAMAGE:          f32 = 8.0;
const WITHER_MAIN_HEAD_Y_OFFSET:    f64 = 3.0; // Java 26.3 WitherBoss.getHeadY(0); side heads use 2.2

enum DragonPhase {
    Circling,
    Strafing,
    LandingApproach,
    Perching,
    BreathAttack,
    Takeoff,
    Dying,
    Dead,
}

struct EndCrystal {
    index: u8   = 0,
    x:     f64  = 0.0,
    y:     f64  = 80.0,
    z:     f64  = 0.0,
    alive: bool = true,
    caged: bool = false,
    dim:   i32  = 1, // world::DIM_END
}

struct EnderDragon {
    health:              f32            = DRAGON_MAX_HP,
    max_health:          f32            = DRAGON_MAX_HP,
    x:                   f64            = 0.0,
    y:                   f64            = 90.0,
    z:                   f64            = 40.0,
    orbit_angle:         f64            = 0.0,
    phase:               DragonPhase    = DragonPhase.Circling,
    phase_ticks:         i32            = 0,
    crystals:            EndCrystal[10] = [EndCrystal {}; 10],
    healing_crystal_idx: i32            = -1,
    heal_timer:          i32            = 0,
    perch_damage_taken:  f32            = 0.0,
    fireballs_fired:     i32            = 0,
    previously_killed:   bool           = false,
    death_ticks:         i32            = 0,
    alive:               bool           = true,
    xp_dropped:          i32            = 0,
    exit_portal_open:    bool           = false,
    exit_portal_y:       i32            = EXIT_PORTAL_Y,
    dragon_egg_spawned:  bool           = false,
    dragon_egg_x:        i32            = EXIT_PORTAL_X,
    dragon_egg_y:        i32            = DRAGON_EGG_Y,
    dragon_egg_z:        i32            = EXIT_PORTAL_Z,
    dim:                 i32            = 1, // world::DIM_END
}

enum WitherSkullKind {
    Black,
    Blue,
}

struct WitherSkull {
    kind:            WitherSkullKind = WitherSkullKind.Black,
    x:               f64             = 0.0,
    y:               f64             = 0.0,
    z:               f64             = 0.0,
    dx:              f64             = 0.0,
    dy:              f64             = 0.0,
    dz:              f64             = 0.0,
    damage:          f32             = WITHER_SKULL_DAMAGE,
    blast_power:     f32             = 1.0,
    breaks_obsidian: bool            = false,
    dim:             i32             = 0,
}

struct Wither {
    health:              f32  = WITHER_SPAWN_HP,
    max_health:          f32  = WITHER_MAX_HP,
    x:                   f64  = 0.0,
    y:                   f64  = 64.0,
    z:                   f64  = 0.0,
    invuln_ticks:        i32  = WITHER_INVULN_TICKS,
    spawn_exploded:      bool = false,
    skull_cooldown:      i32  = WITHER_SKULL_COOLDOWN,
    regen_timer:         i32  = 0,
    shots_fired:         i32  = 0,
    alive:               bool = true,
    dropped_nether_star: bool = false,
    nether_star_item_id: u16  = 0,
    xp_dropped:          i32  = 0,
    dim:                 i32  = 0,
}

fn resolve_item(bare_name: const u8[:]) -> u16 {
    let id = item::id_by_name(bare_name);
    if id != item::ITEM_AIR {
        return id;
    }
    var full: u8[..64] = "minecraft:";
    for c in bare_name {
        if full.len < 64 {
            full.push(c);
        }
    }
    return item::id_by_name(full);
}

// ============================================================================
// Ender Dragon
// ============================================================================

fn init_end_crystals(d: EnderDragon&) {
    for i in DRAGON_CRYSTAL_COUNT {
        // Matches Java 26.3 EndSpikeFeature.SpikeCacheLoader.load & worldgen::end_spikes_for_seed
        // (notably pillar i=5 floors z to -1, not 0).
        let angle = 2.0 * (-DRAGON_SPIKE_PI + DRAGON_SPIKE_ANGLE_STEP * i);
        let cx = floor(DRAGON_CRYSTAL_RING_RADIUS * cos(angle)) + 0.5;
        let cz = floor(DRAGON_CRYSTAL_RING_RADIUS * sin(angle)) + 0.5;
        let cy = 77.0 + i * 3; // height (76 + i*3) + 1.0, matches end_spike_crystal_pos
        let caged = (i == 1 || i == 2);
        d.crystals[i] = EndCrystal {
            index: i as u8,
            x:     cx,
            y:     cy,
            z:     cz,
            alive: true,
            caged: caged,
            dim:   d.dim,
        };
    }
}

fn bdrg_inc_i32(v: i32) -> i32 {
    if v < 0 { return 1; }
    if v >= 2147483647 { return 2147483647; }
    return v + 1;
}

fn bdrg_wrap_angle(angle: f64) -> f64 {
    if !is_finite(angle) { return 0.0; }
    var a = angle;
    if a >= TWO_PI || a < 0.0 {
        a = a - floor(a / TWO_PI) * TWO_PI;
    }
    if !is_finite(a) || a < 0.0 || a >= TWO_PI { return 0.0; }
    return a;
}

fn bdrg_finite_pos(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn clamp_exit_portal_y(y: i32) -> i32 {
    if y < EXIT_PORTAL_Y_MIN { return EXIT_PORTAL_Y_MIN; }
    if y > EXIT_PORTAL_Y_MAX { return EXIT_PORTAL_Y_MAX; }
    return y;
}

fn dragon_egg_y(fight: EnderDragon&) -> i32 {
    return clamp_exit_portal_y(fight.exit_portal_y) + DRAGON_EGG_Y_OFFSET;
}

fn set_exit_portal_y(fight: EnderDragon&, y: i32) {
    let py = clamp_exit_portal_y(y);
    fight.exit_portal_y = py;
    fight.dragon_egg_x = EXIT_PORTAL_X;
    fight.dragon_egg_y = py + DRAGON_EGG_Y_OFFSET;
    fight.dragon_egg_z = EXIT_PORTAL_Z;
}

fn spawn_ender_dragon_dim(previously_killed: bool, dim: i32) -> EnderDragon {
    let spawn_y: f64 = EXIT_PORTAL_Y + DRAGON_SPAWN_Y_OFFSET;
    var d = EnderDragon {
        health:             DRAGON_MAX_HP,
        max_health:         DRAGON_MAX_HP,
        x:                  DRAGON_CRYSTAL_RING_RADIUS,
        y:                  spawn_y,
        z:                  0.0,
        orbit_angle:        0.0,
        phase:              DragonPhase.Circling,
        previously_killed:  previously_killed,
        alive:              true,
        exit_portal_open:   false,
        exit_portal_y:      EXIT_PORTAL_Y,
        dragon_egg_spawned: false,
        dragon_egg_x:       EXIT_PORTAL_X,
        dragon_egg_y:       EXIT_PORTAL_Y + DRAGON_EGG_Y_OFFSET,
        dragon_egg_z:       EXIT_PORTAL_Z,
        dim:                dim,
    };
    if dim == 1 {
        init_end_crystals(d);
    } else {
        for i in DRAGON_CRYSTAL_COUNT {
            d.crystals[i] = EndCrystal {
                index: i as u8,
                x:     0.0,
                y:     0.0,
                z:     0.0,
                alive: false,
                caged: false,
                dim:   dim,
            };
        }
    }
    return d;
}

fn spawn_ender_dragon(previously_killed: bool) -> EnderDragon {
    return spawn_ender_dragon_dim(previously_killed, 1);
}

fn alive_crystals_count(d: EnderDragon&) -> i32 {
    var c: i32 = 0;
    for i in DRAGON_CRYSTAL_COUNT {
        if d.crystals[i].alive && d.crystals[i].dim == d.dim { c++; }
    }
    return c;
}

fn find_nearest_crystal(d: EnderDragon&) -> i32 {
    var best_idx: i32 = -1;
    var best_dsq: f64 = DRAGON_CRYSTAL_HEAL_RANGE_SQ;
    for i in DRAGON_CRYSTAL_COUNT {
        if !d.crystals[i].alive || d.crystals[i].dim != d.dim { continue; }
        let dx = d.x - d.crystals[i].x;
        let dy = d.y - d.crystals[i].y;
        let dz = d.z - d.crystals[i].z;
        let dsq = dx * dx + dy * dy + dz * dz;
        if is_finite(dsq) && dsq <= DRAGON_CRYSTAL_HEAL_RANGE_SQ && (best_idx < 0 || dsq < best_dsq) {
            best_dsq = dsq;
            best_idx = i;
        }
    }
    return best_idx;
}

fn enter_dragon_dying(d: EnderDragon&) {
    d.health = 0.0;
    d.phase = DragonPhase.Dying;
    d.phase_ticks = 0;
    d.death_ticks = 0;
    d.healing_crystal_idx = -1;
    d.heal_timer = 0;
    d.perch_damage_taken = 0.0;
}

fn damage_dragon(d: EnderDragon&, amount: f32, is_projectile: bool) -> f32 {
    if !d.alive || !is_finite(amount) || !(amount > 0.0) || d.phase == DragonPhase.Dying || d.phase == DragonPhase.Dead {
        return 0.0;
    }
    // Vanilla: arrows/projectiles bounce off a perched dragon.
    if is_projectile && (d.phase == DragonPhase.Perching || d.phase == DragonPhase.BreathAttack) {
        return 0.0;
    }
    if !is_finite(d.health) || !(d.health > 0.0) {
        enter_dragon_dying(d);
        return 0.0;
    }
    let applied = if amount > d.health { d.health } else { amount };
    d.health -= applied;
    if d.phase == DragonPhase.Perching || d.phase == DragonPhase.BreathAttack {
        if !is_finite(d.perch_damage_taken) || d.perch_damage_taken < 0.0 {
            d.perch_damage_taken = 0.0;
        }
        d.perch_damage_taken += applied;
        let perch_cap: f32 = if is_finite(d.max_health) && d.max_health * 0.25 > 0.0 { d.max_health * 0.25 } else { DRAGON_PERCH_DAMAGE_CAP };
        if d.perch_damage_taken >= perch_cap && d.health > 0.0 {
            d.phase = DragonPhase.Takeoff;
            d.phase_ticks = 0;
            d.perch_damage_taken = 0.0;
        }
    }
    if !(d.health > 0.0) {
        enter_dragon_dying(d);
    }
    return applied;
}

// Destroys an End Crystal. Returns explosion power (6.0) if crystal was alive, else 0.0.
// Deals 10.0 damage to the Ender Dragon if it was currently healing from this crystal.
fn destroy_crystal(d: EnderDragon&, crystal_idx: i32) -> f32 {
    if crystal_idx < 0 || crystal_idx >= DRAGON_CRYSTAL_COUNT {
        return 0.0;
    }
    if !d.crystals[crystal_idx].alive || d.crystals[crystal_idx].dim != d.dim {
        return 0.0;
    }
    d.crystals[crystal_idx].alive = false;
    if d.healing_crystal_idx == crystal_idx {
        d.healing_crystal_idx = -1;
        d.heal_timer = 0;
        let _ = damage_dragon(d, DRAGON_CRYSTAL_DESTROY_DAMAGE, false);
    }
    return DRAGON_CRYSTAL_EXPLOSION;
}

fn dragon_xp_reward(previously_killed: bool) -> i32 {
    if previously_killed { return DRAGON_XP_SUBSEQUENT_KILL; }
    return DRAGON_XP_FIRST_KILL;
}

fn can_respawn_dragon(portal_crystals: i32) -> bool {
    return portal_crystals >= DRAGON_RESPAWN_CRYSTALS;
}

fn respawn_ender_dragon_dim(d: EnderDragon&, portal_crystals: i32, dim: i32) -> bool {
    if d.alive || d.phase == DragonPhase.Dying || dim != 1 || !can_respawn_dragon(portal_crystals) {
        return false;
    }
    let py = clamp_exit_portal_y(d.exit_portal_y);
    d.dim = dim;
    d.exit_portal_y = py;
    d.health = DRAGON_MAX_HP;
    d.max_health = DRAGON_MAX_HP;
    d.x = DRAGON_CRYSTAL_RING_RADIUS;
    let spawn_y: f64 = py + DRAGON_SPAWN_Y_OFFSET;
    d.y = spawn_y;
    d.z = 0.0;
    d.orbit_angle = 0.0;
    d.phase = DragonPhase.Circling;
    d.phase_ticks = 0;
    d.healing_crystal_idx = -1;
    d.heal_timer = 0;
    d.perch_damage_taken = 0.0;
    d.fireballs_fired = 0;
    d.previously_killed = true;
    d.death_ticks = 0;
    d.alive = true;
    d.xp_dropped = 0;
    d.exit_portal_open = false;
    d.dragon_egg_spawned = false;
    d.dragon_egg_x = EXIT_PORTAL_X;
    d.dragon_egg_y = dragon_egg_y(d);
    d.dragon_egg_z = EXIT_PORTAL_Z;
    init_end_crystals(d);
    return true;
}

fn respawn_ender_dragon(d: EnderDragon&, portal_crystals: i32) -> bool {
    return respawn_ender_dragon_dim(d, portal_crystals, d.dim);
}

// Advances Ender Dragon AI, crystal healing, phase machine, and death sequence by 1 tick.
// Returns true on ticks where a dragon fireball is fired during Strafing.
fn tick_dragon(d: EnderDragon&, target_x: f64, target_y: f64, target_z: f64, has_target: bool, r: rng&) -> bool {
    if !d.alive || d.phase == DragonPhase.Dead {
        return false;
    }
    if d.phase == DragonPhase.Dying {
        d.death_ticks = bdrg_inc_i32(d.death_ticks);
        if is_finite(d.y) { d.y += 0.1; }
        if d.death_ticks >= DRAGON_DEATH_TICKS {
            d.phase = DragonPhase.Dead;
            d.alive = false;
            d.exit_portal_y = clamp_exit_portal_y(d.exit_portal_y);
            // Java 26.3 EnderDragon.tickDeath: 12000 XP only on first End fight kill; 500 otherwise.
            d.xp_dropped = if d.dim == 1 { dragon_xp_reward(d.previously_killed) } else { DRAGON_XP_SUBSEQUENT_KILL };
            d.exit_portal_open = (d.dim == 1);
            d.dragon_egg_spawned = (d.dim == 1) && !d.previously_killed;
            d.dragon_egg_x = EXIT_PORTAL_X;
            d.dragon_egg_y = dragon_egg_y(d);
            d.dragon_egg_z = EXIT_PORTAL_Z;
            if d.dim == 1 {
                d.previously_killed = true;
            }
        }
        return false;
    }
    if !is_finite(d.health) || !(d.health > 0.0) {
        enter_dragon_dying(d);
        return false;
    }

    // Crystal healing link & 10-tick heal pulse.
    d.healing_crystal_idx = find_nearest_crystal(d);
    if d.healing_crystal_idx >= 0 {
        d.heal_timer = bdrg_inc_i32(d.heal_timer);
        if d.heal_timer >= DRAGON_CRYSTAL_HEAL_INTERVAL {
            d.heal_timer = 0;
            let max_hp: f32 = if is_finite(d.max_health) && d.max_health > 0.0 { d.max_health } else { DRAGON_MAX_HP };
            if d.health < max_hp {
                d.health += DRAGON_CRYSTAL_HEAL_AMOUNT;
                if !is_finite(d.health) || d.health > max_hp { d.health = max_hp; }
            }
        }
    } else {
        d.heal_timer = 0;
    }

    d.phase_ticks = bdrg_inc_i32(d.phase_ticks);
    var fired_fireball = false;
    let target_valid = has_target && bdrg_finite_pos(target_x, target_y, target_z);

    match d.phase {
        Circling => {
            d.orbit_angle = bdrg_wrap_angle(d.orbit_angle + 0.04);
            let circle_y: f64 = clamp_exit_portal_y(d.exit_portal_y) + DRAGON_CIRCLE_Y_OFFSET;
            d.x = cos(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            d.y = circle_y;
            d.z = sin(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            if d.phase_ticks >= DRAGON_CIRCLE_TICKS {
                d.phase_ticks = 0;
                if target_valid && (r.rand_int(2) == 0) {
                    d.phase = DragonPhase.Strafing;
                } else if d.dim == 1 {
                    d.phase = DragonPhase.LandingApproach;
                }
            }
        },
        Strafing => {
            if d.phase_ticks == 30 && target_valid && bdrg_finite_pos(d.x, d.y, d.z) {
                d.fireballs_fired = bdrg_inc_i32(d.fireballs_fired);
                fired_fireball = true;
            }
            if d.phase_ticks >= DRAGON_STRAFE_TICKS {
                d.phase_ticks = 0;
                d.phase = DragonPhase.Circling;
            }
        },
        LandingApproach => {
            // Move smoothly toward top of exit portal podium at (0, exit_portal_y + 4, 0).
            let perch_x: f64 = EXIT_PORTAL_X;
            let perch_y: f64 = dragon_egg_y(d);
            let perch_z: f64 = EXIT_PORTAL_Z;
            if !is_finite(d.x) { d.x = perch_x; }
            if !is_finite(d.y) { d.y = perch_y; }
            if !is_finite(d.z) { d.z = perch_z; }
            d.x = perch_x * 0.15 + d.x * 0.85;
            d.z = perch_z * 0.15 + d.z * 0.85;
            d.y = perch_y * 0.15 + d.y * 0.85;
            if d.phase_ticks >= 40 {
                d.x = perch_x;
                d.y = perch_y;
                d.z = perch_z;
                d.phase = DragonPhase.Perching;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
            }
        },
        Perching => {
            if d.phase_ticks >= DRAGON_PERCH_MAX_TICKS {
                d.phase = DragonPhase.Takeoff;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
            } else if d.phase_ticks >= 60 {
                d.phase = DragonPhase.BreathAttack;
                d.phase_ticks = 0;
            }
        },
        BreathAttack => {
            if d.phase_ticks >= DRAGON_PERCH_MAX_TICKS {
                d.phase = DragonPhase.Takeoff;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
            }
        },
        Takeoff => {
            let perch_x: f64 = EXIT_PORTAL_X;
            let perch_y: f64 = dragon_egg_y(d);
            let perch_z: f64 = EXIT_PORTAL_Z;
            d.orbit_angle = bdrg_wrap_angle(d.orbit_angle);
            if !is_finite(d.x) { d.x = perch_x; }
            if !is_finite(d.y) { d.y = perch_y; }
            if !is_finite(d.z) { d.z = perch_z; }
            let ring_x = cos(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            let ring_z = sin(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            d.x = d.x * 0.85 + ring_x * 0.15;
            d.z = d.z * 0.85 + ring_z * 0.15;
            d.y += 1.0;
            if d.phase_ticks >= 20 {
                d.phase = DragonPhase.Circling;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
            }
        },
        _ => {},
    }

    return fired_fireball;
}

fn tick_dragon_dim(d: EnderDragon&, target_x: f64, target_y: f64, target_z: f64, has_target: bool, r: rng&, target_dim: i32) -> bool {
    return tick_dragon(d, target_x, target_y, target_z, has_target && target_dim == d.dim, r);
}
