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
const DRAGON_CRYSTAL_RING_RADIUS:    f64 = 43.0;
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
const DRAGON_EGG_Y:                  i32 = 68;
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
    dragon_egg_spawned:  bool           = false,
    dragon_egg_x:        i32            = EXIT_PORTAL_X,
    dragon_egg_y:        i32            = DRAGON_EGG_Y,
    dragon_egg_z:        i32            = EXIT_PORTAL_Z,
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
        let angle = i * TWO_PI / DRAGON_CRYSTAL_COUNT;
        let cx = cos(angle) * DRAGON_CRYSTAL_RING_RADIUS;
        let cz = sin(angle) * DRAGON_CRYSTAL_RING_RADIUS;
        let cy = 76.0 + (i * 3) as f64;
        let caged = (i == 1 || i == 2);
        d.crystals[i] = EndCrystal {
            index: i as u8,
            x:     cx,
            y:     cy,
            z:     cz,
            alive: true,
            caged: caged,
        };
    }
}

fn spawn_ender_dragon(previously_killed: bool) -> EnderDragon {
    var d = EnderDragon {
        health:             DRAGON_MAX_HP,
        max_health:         DRAGON_MAX_HP,
        x:                  DRAGON_CRYSTAL_RING_RADIUS,
        y:                  90.0,
        z:                  0.0,
        orbit_angle:        0.0,
        phase:              DragonPhase.Circling,
        previously_killed:  previously_killed,
        alive:              true,
        exit_portal_open:   false,
        dragon_egg_spawned: false,
    };
    init_end_crystals(d);
    return d;
}

fn alive_crystals_count(d: EnderDragon&) -> i32 {
    var c: i32 = 0;
    for i in DRAGON_CRYSTAL_COUNT {
        if d.crystals[i].alive { c++; }
    }
    return c;
}

fn find_nearest_crystal(d: EnderDragon&) -> i32 {
    var best_idx: i32 = -1;
    var best_dsq: f64 = DRAGON_CRYSTAL_HEAL_RANGE_SQ;
    for i in DRAGON_CRYSTAL_COUNT {
        if !d.crystals[i].alive { continue; }
        let dx = d.x - d.crystals[i].x;
        let dy = d.y - d.crystals[i].y;
        let dz = d.z - d.crystals[i].z;
        let dsq = dx * dx + dy * dy + dz * dz;
        if dsq <= best_dsq {
            best_dsq = dsq;
            best_idx = i;
        }
    }
    return best_idx;
}

fn enter_dragon_dying(d: EnderDragon&) {
    d.health = 0.0;
    d.phase = DragonPhase.Dying;
    d.death_ticks = 0;
    d.healing_crystal_idx = -1;
}

fn damage_dragon(d: EnderDragon&, amount: f32, is_projectile: bool) -> f32 {
    if !d.alive || amount <= 0.0 || d.phase == DragonPhase.Dying || d.phase == DragonPhase.Dead {
        return 0.0;
    }
    // Vanilla: arrows/projectiles bounce off a perched dragon.
    if is_projectile && (d.phase == DragonPhase.Perching || d.phase == DragonPhase.BreathAttack) {
        return 0.0;
    }
    let applied = if amount > d.health { d.health } else { amount };
    d.health -= applied;
    if d.phase == DragonPhase.Perching || d.phase == DragonPhase.BreathAttack {
        d.perch_damage_taken += applied;
        if d.perch_damage_taken >= DRAGON_PERCH_DAMAGE_CAP && d.health > 0.0 {
            d.phase = DragonPhase.Takeoff;
            d.phase_ticks = 0;
            d.perch_damage_taken = 0.0;
        }
    }
    if d.health <= 0.0 {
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
    if !d.crystals[crystal_idx].alive {
        return 0.0;
    }
    d.crystals[crystal_idx].alive = false;
    if d.healing_crystal_idx == crystal_idx {
        d.healing_crystal_idx = -1;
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

fn respawn_ender_dragon(d: EnderDragon&, portal_crystals: i32) -> bool {
    if d.alive || !can_respawn_dragon(portal_crystals) {
        return false;
    }
    d.health = DRAGON_MAX_HP;
    d.max_health = DRAGON_MAX_HP;
    d.x = DRAGON_CRYSTAL_RING_RADIUS;
    d.y = 90.0;
    d.z = 0.0;
    d.orbit_angle = 0.0;
    d.phase = DragonPhase.Circling;
    d.phase_ticks = 0;
    d.healing_crystal_idx = -1;
    d.heal_timer = 0;
    d.perch_damage_taken = 0.0;
    d.previously_killed = true;
    d.death_ticks = 0;
    d.alive = true;
    d.xp_dropped = 0;
    d.exit_portal_open = false;
    d.dragon_egg_spawned = false;
    init_end_crystals(d);
    return true;
}

// Advances Ender Dragon AI, crystal healing, phase machine, and death sequence by 1 tick.
// Returns true on ticks where a dragon fireball is fired during Strafing.
fn tick_dragon(d: EnderDragon&, target_x: f64, target_y: f64, target_z: f64, has_target: bool, r: rng&) -> bool {
    if !d.alive || d.phase == DragonPhase.Dead {
        return false;
    }
    if d.phase == DragonPhase.Dying {
        d.death_ticks++;
        if d.death_ticks >= DRAGON_DEATH_TICKS {
            d.phase = DragonPhase.Dead;
            d.alive = false;
            d.xp_dropped = dragon_xp_reward(d.previously_killed);
            d.exit_portal_open = true;
            d.dragon_egg_spawned = !d.previously_killed;
        }
        return false;
    }

    // Crystal healing link & 10-tick heal pulse.
    d.healing_crystal_idx = find_nearest_crystal(d);
    if d.healing_crystal_idx >= 0 {
        d.heal_timer++;
        if d.heal_timer >= DRAGON_CRYSTAL_HEAL_INTERVAL {
            d.heal_timer = 0;
            if d.health < d.max_health {
                d.health += DRAGON_CRYSTAL_HEAL_AMOUNT;
                if d.health > d.max_health { d.health = d.max_health; }
            }
        }
    } else {
        d.heal_timer = 0;
    }

    d.phase_ticks++;
    var fired_fireball = false;

    match d.phase {
        Circling => {
            d.orbit_angle += 0.04;
            if d.orbit_angle >= TWO_PI { d.orbit_angle -= TWO_PI; }
            d.x = cos(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            d.y = 85.0;
            d.z = sin(d.orbit_angle) * DRAGON_CRYSTAL_RING_RADIUS;
            if d.phase_ticks >= DRAGON_CIRCLE_TICKS {
                d.phase_ticks = 0;
                if has_target && (r.rand_int(2) == 0) {
                    d.phase = DragonPhase.Strafing;
                } else {
                    d.phase = DragonPhase.LandingApproach;
                }
            }
        },
        Strafing => {
            let _ = target_x + target_y + target_z;
            if d.phase_ticks == 30 && has_target {
                d.fireballs_fired++;
                fired_fireball = true;
            }
            if d.phase_ticks >= DRAGON_STRAFE_TICKS {
                d.phase_ticks = 0;
                d.phase = DragonPhase.Circling;
            }
        },
        LandingApproach => {
            // Move smoothly toward exit portal at (0, 65, 0).
            d.x *= 0.85;
            d.z *= 0.85;
            d.y = 65.0 + (d.y - 65.0) * 0.85;
            if d.phase_ticks >= 40 {
                d.x = 0.0;
                d.y = 65.0;
                d.z = 0.0;
                d.phase = DragonPhase.Perching;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
            }
        },
        Perching => {
            if d.phase_ticks == 60 {
                d.phase = DragonPhase.BreathAttack;
            } else if d.phase_ticks >= DRAGON_PERCH_MAX_TICKS {
                d.phase = DragonPhase.Takeoff;
                d.phase_ticks = 0;
                d.perch_damage_taken = 0.0;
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
            d.y += 1.0;
            if d.phase_ticks >= 20 {
                d.phase = DragonPhase.Circling;
                d.phase_ticks = 0;
            }
        },
        _ => {},
    }

    return fired_fireball;
}

// ============================================================================
// Wither
// ============================================================================

fn spawn_wither(x: f64, y: f64, z: f64) -> Wither {
    return Wither {
        health:         WITHER_SPAWN_HP,
        max_health:     WITHER_MAX_HP,
        x:              x,
        y:              y,
        z:              z,
        invuln_ticks:   WITHER_INVULN_TICKS,
        spawn_exploded: false,
        skull_cooldown: WITHER_SKULL_COOLDOWN,
        alive:          true,
    };
}

fn is_wither_invulnerable(w: Wither&) -> bool {
    return w.alive && w.invuln_ticks > 0;
}

// Vanilla Wither Armor activates at <= half HP (150.0) once spawn invuln ends:
// deflects arrows/projectiles, forcing melee combat.
fn is_wither_armored(w: Wither&) -> bool {
    return w.alive && w.invuln_ticks == 0 && w.health <= WITHER_ARMOR_HP;
}

fn damage_wither(w: Wither&, amount: f32, is_projectile: bool) -> f32 {
    if !w.alive || amount <= 0.0 || w.invuln_ticks > 0 {
        return 0.0;
    }
    if is_projectile && is_wither_armored(w) {
        return 0.0;
    }
    let applied = if amount > w.health { w.health } else { amount };
    w.health -= applied;
    if w.health <= 0.0 {
        w.health = 0.0;
        w.alive = false;
        w.dropped_nether_star = true;
        w.nether_star_item_id = resolve_item("nether_star");
        w.xp_dropped = WITHER_XP;
    }
    return applied;
}

fn fire_wither_skull(w: Wither&, target_x: f64, target_y: f64, target_z: f64, is_blue: bool) -> WitherSkull {
    let dx = target_x - w.x;
    let dy = target_y - (w.y + 2.0);
    let dz = target_z - w.z;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    let ndx = if dist > 0.0001 { dx / dist } else { 0.0 };
    let ndy = if dist > 0.0001 { dy / dist } else { 0.0 };
    let ndz = if dist > 0.0001 { dz / dist } else { 1.0 };
    w.shots_fired++;
    return WitherSkull {
        kind:            if is_blue { WitherSkullKind.Blue } else { WitherSkullKind.Black },
        x:               w.x,
        y:               w.y + 2.0,
        z:               w.z,
        dx:              ndx,
        dy:              ndy,
        dz:              ndz,
        damage:          WITHER_SKULL_DAMAGE,
        blast_power:     1.0,
        breaks_obsidian: is_blue,
    };
}

// Advances Wither by 1 tick.
// Returns (skull, fired_skull, did_spawn_explosion).
fn tick_wither(
    w:                 Wither&,
    target_x:          f64,
    target_y:          f64,
    target_z:          f64,
    has_target:        bool,
    target_obstructed: bool,
    r:                 rng&,
) -> WitherSkull, bool, bool {
    if !w.alive {
        return WitherSkull {}, false, false;
    }

    // 220-tick spawn invulnerability charging health from 100 -> 300, ending in power 7 explosion.
    if w.invuln_ticks > 0 {
        w.invuln_ticks--;
        if (w.invuln_ticks % 10) == 0 && w.health < w.max_health {
            w.health += 10.0;
            if w.health > w.max_health { w.health = w.max_health; }
        }
        if w.invuln_ticks == 0 {
            w.health = w.max_health;
            w.spawn_exploded = true;
            return WitherSkull {}, false, true;
        }
        return WitherSkull {}, false, false;
    }

    // Passive 1 HP / 20 ticks regeneration.
    w.regen_timer++;
    if w.regen_timer >= WITHER_REGEN_INTERVAL {
        w.regen_timer = 0;
        if w.health < w.max_health {
            w.health += 1.0;
            if w.health > w.max_health { w.health = w.max_health; }
        }
    }

    // Skull firing cooldown.
    if w.skull_cooldown > 0 {
        w.skull_cooldown--;
    }
    if has_target && w.skull_cooldown <= 0 {
        w.skull_cooldown = WITHER_SKULL_COOLDOWN;
        let is_blue = target_obstructed || (r.rand_int(1000) == 0);
        let sk = fire_wither_skull(w, target_x, target_y, target_z, is_blue);
        return sk, true, false;
    }

    return WitherSkull {}, false, false;
}
