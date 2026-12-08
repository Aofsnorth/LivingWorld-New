// Vanilla 26.3 Boss entities: Ender Dragon (200 HP, 10 End Crystals healing + destruction
// damage, circling/strafing/perch phases, 12000/500 XP, exit portal + dragon egg) and
// Wither (300 HP, 220-tick invuln spawn explosion, blue/black skulls, half-HP wither armor
// projectile immunity, Nether Star drop).
namespace boss;

import std;
import math;

import entity.boss.dragon;

fn spawn_wither_dim(x: f64, y: f64, z: f64, dim: i32) -> Wither {
    let sx = if is_finite(x) { x } else { 0.0 };
    let sy = if is_finite(y) { y } else { 64.0 };
    let sz = if is_finite(z) { z } else { 0.0 };
    return Wither {
        health:         WITHER_SPAWN_HP,
        max_health:     WITHER_MAX_HP,
        x:              sx,
        y:              sy,
        z:              sz,
        invuln_ticks:   WITHER_INVULN_TICKS,
        spawn_exploded: false,
        skull_cooldown: WITHER_SKULL_COOLDOWN,
        alive:          true,
        dim:            dim,
    };
}

fn spawn_wither(x: f64, y: f64, z: f64) -> Wither {
    return spawn_wither_dim(x, y, z, 0);
}

// Vanilla Java 26.3 `/summon minecraft:wither` spawns at full 300.0 HP with invuln_ticks = 0
// (unlike soul-sand construction via spawn_wither which charges 100 -> 300 HP over 220 ticks).
fn spawn_wither_summoned_dim(x: f64, y: f64, z: f64, dim: i32) -> Wither {
    let sx = if is_finite(x) { x } else { 0.0 };
    let sy = if is_finite(y) { y } else { 64.0 };
    let sz = if is_finite(z) { z } else { 0.0 };
    return Wither {
        health:         WITHER_MAX_HP,
        max_health:     WITHER_MAX_HP,
        x:              sx,
        y:              sy,
        z:              sz,
        invuln_ticks:   0,
        spawn_exploded: true,
        skull_cooldown: WITHER_SKULL_COOLDOWN,
        alive:          true,
        dim:            dim,
    };
}

fn spawn_wither_summoned(x: f64, y: f64, z: f64) -> Wither {
    return spawn_wither_summoned_dim(x, y, z, 0);
}

fn is_wither_invulnerable(w: Wither&) -> bool {
    return w.alive && w.invuln_ticks > 0;
}

// Vanilla Wither Armor activates at <= half HP (150 Java / 300 Bedrock) once spawn invuln ends:
// deflects arrows/projectiles, forcing melee combat.
fn is_wither_armored(w: Wither&) -> bool {
    return w.alive && w.invuln_ticks <= 0 && is_finite(w.health) && w.health > 0.0 && is_finite(w.max_health) && w.max_health > 0.0 && w.health <= (w.max_health * 0.5);
}

fn finalize_wither_death(w: Wither&) {
    w.health = 0.0;
    w.alive = false;
    w.dropped_nether_star = true;
    w.nether_star_item_id = resolve_item("nether_star");
    w.xp_dropped = WITHER_XP;
}

fn damage_wither(w: Wither&, amount: f32, is_projectile: bool) -> f32 {
    if !w.alive || !is_finite(amount) || !(amount > 0.0) || w.invuln_ticks > 0 {
        return 0.0;
    }
    if !is_finite(w.health) || !(w.health > 0.0) {
        finalize_wither_death(w);
        return 0.0;
    }
    if !is_finite(w.max_health) || !(w.max_health > 0.0) {
        w.max_health = WITHER_MAX_HP;
    }
    if is_projectile && is_wither_armored(w) {
        return 0.0;
    }
    let applied = if amount > w.health { w.health } else { amount };
    w.health -= applied;
    if !(w.health > 0.0) {
        finalize_wither_death(w);
    }
    return applied;
}

fn fire_wither_skull(w: Wither&, target_x: f64, target_y: f64, target_z: f64, is_blue: bool) -> WitherSkull {
    let raw_origin_y = if is_finite(w.y) { w.y + WITHER_MAIN_HEAD_Y_OFFSET } else { WITHER_MAIN_HEAD_Y_OFFSET };
    let origin_valid = is_finite(w.x) && is_finite(w.y) && is_finite(raw_origin_y) && is_finite(w.z);
    let origin_x = if is_finite(w.x) { w.x } else { 0.0 };
    let origin_y = if is_finite(raw_origin_y) { raw_origin_y } else { WITHER_MAIN_HEAD_Y_OFFSET };
    let origin_z = if is_finite(w.z) { w.z } else { 0.0 };
    let dx = target_x - origin_x;
    let dy = target_y - origin_y;
    let dz = target_z - origin_z;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    let valid_dir = origin_valid && is_finite(dx) && is_finite(dy) && is_finite(dz) && is_finite(dist) && dist > 0.0001;
    let ndx = if valid_dir { dx / dist } else { 0.0 };
    let ndy = if valid_dir { dy / dist } else { 0.0 };
    let ndz = if valid_dir { dz / dist } else { 1.0 };
    if w.shots_fired < 0 {
        w.shots_fired = 0;
    }
    if w.shots_fired < 2147483647 {
        w.shots_fired++;
    }
    return WitherSkull {
        kind:            if is_blue { WitherSkullKind.Blue } else { WitherSkullKind.Black },
        x:               origin_x,
        y:               origin_y,
        z:               origin_z,
        dx:              ndx,
        dy:              ndy,
        dz:              ndz,
        damage:          WITHER_SKULL_DAMAGE,
        blast_power:     1.0,
        breaks_obsidian: is_blue,
        dim:             w.dim,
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

    // 220-tick spawn invulnerability charging health (100->300 Java, 200->600 Bedrock), ending in power 7 explosion.
    if w.invuln_ticks > 0 {
        if !is_finite(w.max_health) || !(w.max_health > 0.0) {
            w.max_health = WITHER_MAX_HP;
        }
        w.invuln_ticks--;
        if (w.invuln_ticks % 10) == 0 && is_finite(w.health) && w.health < w.max_health {
            let heal_step: f32 = if w.max_health > 400.0 { 20.0 } else { 10.0 };
            w.health += heal_step;
            if w.health > w.max_health { w.health = w.max_health; }
        }
        if w.invuln_ticks == 0 {
            if is_finite(w.max_health) && w.max_health > 0.0 {
                w.health = w.max_health;
            } else {
                w.max_health = WITHER_MAX_HP;
                w.health = WITHER_MAX_HP;
            }
            w.spawn_exploded = true;
            return WitherSkull {}, false, true;
        }
        return WitherSkull {}, false, false;
    }

    // Normalize negative invuln_ticks before normal combat ticks.
    if w.invuln_ticks < 0 {
        w.invuln_ticks = 0;
    }
    if !is_finite(w.health) || !(w.health > 0.0) {
        finalize_wither_death(w);
        return WitherSkull {}, false, false;
    }
    if !is_finite(w.max_health) || !(w.max_health > 0.0) {
        w.max_health = WITHER_MAX_HP;
    }

    // Passive 1 HP / 20 ticks regeneration.
    if w.regen_timer < 0 { w.regen_timer = 0; }
    w.regen_timer++;
    if w.regen_timer >= WITHER_REGEN_INTERVAL {
        w.regen_timer = 0;
        if is_finite(w.health) && is_finite(w.max_health) && w.health > 0.0 && w.health < w.max_health {
            w.health += 1.0;
            if w.health > w.max_health { w.health = w.max_health; }
        }
    }

    // Skull firing cooldown.
    if w.skull_cooldown < 0 {
        w.skull_cooldown = 0;
    } else if w.skull_cooldown > 0 {
        w.skull_cooldown--;
    }
    let target_valid = has_target && is_finite(target_x) && is_finite(target_y) && is_finite(target_z);
    if target_valid && w.skull_cooldown <= 0 {
        w.skull_cooldown = WITHER_SKULL_COOLDOWN;
        let is_blue = target_obstructed || (r.rand_int(1000) == 0);
        let sk = fire_wither_skull(w, target_x, target_y, target_z, is_blue);
        return sk, true, false;
    }

    return WitherSkull {}, false, false;
}

fn tick_wither_dim(
    w:                 Wither&,
    target_x:          f64,
    target_y:          f64,
    target_z:          f64,
    has_target:        bool,
    target_obstructed: bool,
    r:                 rng&,
    target_dim:        i32,
) -> WitherSkull, bool, bool {
    return tick_wither(w, target_x, target_y, target_z, has_target && target_dim == w.dim, target_obstructed, r);
}
