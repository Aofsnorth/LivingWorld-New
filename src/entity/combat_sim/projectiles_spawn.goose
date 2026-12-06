// Projectile properties, spawning, 4-substep swept AABB collision, and tick simulation.
namespace combat_sim;

import std;
import math;
import entity.mob;
import entity.combat_sim.types;

// --- Per-Kind Projectile Properties & Naming ---

fn projectile_kind_name(kind: u8) -> const u8[:] {
    return match kind {
        PROJ_ARROW => "arrow",
        PROJ_SPECTRAL_ARROW => "spectral_arrow",
        PROJ_SNOWBALL => "snowball",
        PROJ_EGG => "egg",
        PROJ_TRIDENT => "trident",
        PROJ_FIREBALL => "fireball",
        PROJ_SPLASH_POTION => "splash_potion",
        _ => "arrow",
    };
}

fn projectile_kind_from_name(name: const u8[:]) -> u8 {
    if name == "arrow" || name == "arrow_slowness" || name == "arrow_poison" { return PROJ_ARROW; }
    if name == "spectral_arrow" { return PROJ_SPECTRAL_ARROW; }
    if name == "snowball" { return PROJ_SNOWBALL; }
    if name == "egg" { return PROJ_EGG; }
    if name == "trident" { return PROJ_TRIDENT; }
    if name == "fireball" || name == "small_fireball" || name == "large_fireball" { return PROJ_FIREBALL; }
    if name == "splash_potion" || name == "potion" { return PROJ_SPLASH_POTION; }
    return PROJ_ARROW;
}

fn gravity_for_kind(kind: u8) -> f64 {
    return match kind {
        PROJ_ARROW => 0.05,
        PROJ_SPECTRAL_ARROW => 0.05,
        PROJ_SNOWBALL => 0.03,
        PROJ_EGG => 0.03,
        PROJ_TRIDENT => 0.05,
        PROJ_FIREBALL => 0.0,
        PROJ_SPLASH_POTION => 0.05,
        _ => 0.05,
    };
}

// Vanilla air drag: arrows & throwables = 0.99; fireballs keep 1.0 here because `Projectile`
// has no separate thruster acceleration vector (vanilla uses 0.95 inertia + 0.1 acceleration).
fn drag_for_kind(kind: u8) -> f64 {
    return match kind {
        PROJ_FIREBALL => 1.0,
        _ => PROJ_AIR_DRAG,
    };
}

// Vanilla Java 26.3 underwater inertia per projectile kind:
// Arrow/SpectralArrow = 0.6, Trident = 0.99, Snowball/Egg/SplashPotion/Fireball = 0.8.
fn water_drag_for_kind(kind: u8) -> f64 {
    return match kind {
        PROJ_ARROW => ARROW_WATER_DRAG,
        PROJ_SPECTRAL_ARROW => ARROW_WATER_DRAG,
        PROJ_TRIDENT => TRIDENT_WATER_DRAG,
        PROJ_SNOWBALL => THROWABLE_WATER_DRAG,
        PROJ_EGG => THROWABLE_WATER_DRAG,
        PROJ_SPLASH_POTION => THROWABLE_WATER_DRAG,
        PROJ_FIREBALL => THROWABLE_WATER_DRAG,
        _ => ARROW_WATER_DRAG,
    };
}

fn default_speed_for_kind(kind: u8, blast_power: f32) -> f64 {
    let strong_fireball = is_finite(blast_power as f64) && blast_power >= 2.0;
    return match kind {
        PROJ_ARROW => 1.6,
        PROJ_SPECTRAL_ARROW => 1.6,
        PROJ_SNOWBALL => 1.5,
        PROJ_EGG => 1.5,
        PROJ_TRIDENT => 1.6,
        PROJ_FIREBALL => if strong_fireball { 1.6 } else { 0.6 },
        PROJ_SPLASH_POTION => 0.75,
        _ => 1.6,
    };
}

fn default_damage_for_kind(kind: u8) -> f64 {
    return match kind {
        PROJ_ARROW => 4.0,
        PROJ_SPECTRAL_ARROW => 4.0,
        PROJ_SNOWBALL => 0.0,
        PROJ_EGG => 0.0,
        PROJ_TRIDENT => 8.0,
        PROJ_FIREBALL => 6.0,
        PROJ_SPLASH_POTION => 0.0,
        _ => 4.0,
    };
}

// --- Spawning ---

const THROWN_POTION_PLAYER_SPEED: f64 = 0.5; // Vanilla ThrowablePotionItem.PROJECTILE_SHOOT_POWER

fn sanitize_proj_kind(kind: u8) -> u8 {
    return if kind < PROJ_KIND_COUNT { kind } else { PROJ_ARROW };
}

fn sanitize_proj_damage(damage: f64) -> f64 {
    return if is_finite(damage) && damage > 0.0 { damage } else { 0.0 };
}

fn sanitize_proj_blast(blast_power: f32) -> f32 {
    if !is_finite(blast_power as f64) || !(blast_power > 0.0) { return 0.0; }
    return if blast_power > EXPLOSION_MAX_POWER { EXPLOSION_MAX_POWER } else { blast_power };
}

fn is_proj_id_in_use(s: ProjectileStore&, id: i32) -> bool {
    for pr in s.items {
        if pr.alive && pr.id == id { return true; }
    }
    return false;
}

fn alloc_proj_id(s: ProjectileStore&) -> i32 {
    let span = PROJ_EID_MAX - PROJ_EID_MIN + 1;
    var tries: i32 = 0;
    while tries < span {
        if s.next_id < PROJ_EID_MIN || s.next_id > PROJ_EID_MAX {
            s.next_id = PROJ_EID_MIN;
        }
        let id = s.next_id;
        s.next_id = if id >= PROJ_EID_MAX { PROJ_EID_MIN } else { id + 1 };
        if !is_proj_id_in_use(s, id) {
            return id;
        }
        tries++;
    }
    let fallback = if s.next_id >= PROJ_EID_MIN && s.next_id <= PROJ_EID_MAX {
        s.next_id
    } else {
        PROJ_EID_MIN
    };
    s.next_id = if fallback >= PROJ_EID_MAX { PROJ_EID_MIN } else { fallback + 1 };
    return fallback;
}

fn has_projectile_slot(s: ProjectileStore&) -> bool {
    if s.items.len < PROJ_MAX_ACTIVE { return true; }
    for pr in s.items {
        if !pr.alive { return true; }
    }
    return false;
}

// Recycles any finished (!alive, including age_ticks == 0) projectile slot or pushes a new slot
// up to `PROJ_MAX_ACTIVE`, returning -1 when full so `ProjectileStore.items` stays bounded.
fn store_projectile_slot(s: ProjectileStore&, pr: Projectile) -> i64 {
    for i in s.items.len {
        if !s.items[i].alive {
            s.items[i] = pr;
            return i;
        }
    }
    if s.items.len >= PROJ_MAX_ACTIVE {
        return -1;
    }
    let idx = s.items.len;
    s.items.push(pr);
    return idx;
}

// Dimension-aware arrow projectile spawner. Returns -1 on non-finite input or store cap.
fn spawn_projectile_dim(s: ProjectileStore&, shooter: i32, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, damage: f64, dim: i32) -> i32 {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(vx) || !is_finite(vy) || !is_finite(vz) {
        return -1;
    }
    if !has_projectile_slot(s) { return -1; }
    let id = alloc_proj_id(s);
    let slot = store_projectile_slot(s, Projectile {
        id:      id,
        shooter: shooter,
        kind:    PROJ_ARROW,
        x:       x,
        y:       y,
        z:       z,
        vx:      vx,
        vy:      vy,
        vz:      vz,
        damage:  sanitize_proj_damage(damage),
        dim:     dim,
    });
    return if slot >= 0 { id } else { -1 };
}

// Backwards-compatible arrow projectile spawner.
fn spawn_projectile(s: ProjectileStore&, shooter: i32, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, damage: f64) -> i32 {
    return spawn_projectile_dim(s, shooter, x, y, z, vx, vy, vz, damage, 0);
}

fn spawn_projectile_kind_dim(
    s:              ProjectileStore&,
    shooter:        i32,
    shooter_is_mob: bool,
    kind:           u8,
    x:              f64,
    y:              f64,
    z:              f64,
    vx:             f64,
    vy:             f64,
    vz:             f64,
    damage:         f64,
    blast_power:    f32,
    effect_id:      u8,
    effect_amp:     u8,
    effect_ticks:   i32,
    dim:            i32,
) -> i32 {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(vx) || !is_finite(vy) || !is_finite(vz) {
        return -1;
    }
    if !has_projectile_slot(s) { return -1; }
    let id = alloc_proj_id(s);
    let safe_ticks = if effect_ticks > 0 { effect_ticks } else { 0 };
    let slot = store_projectile_slot(s, Projectile {
        id:             id,
        shooter:        shooter,
        shooter_is_mob: shooter_is_mob,
        kind:           sanitize_proj_kind(kind),
        x:              x,
        y:              y,
        z:              z,
        vx:             vx,
        vy:             vy,
        vz:             vz,
        damage:         sanitize_proj_damage(damage),
        blast_power:    sanitize_proj_blast(blast_power),
        effect_id:      effect_id,
        effect_amp:     effect_amp,
        effect_ticks:   safe_ticks,
        dim:            dim,
    });
    return if slot >= 0 { id } else { -1 };
}

fn spawn_projectile_kind(
    s:              ProjectileStore&,
    shooter:        i32,
    shooter_is_mob: bool,
    kind:           u8,
    x:              f64,
    y:              f64,
    z:              f64,
    vx:             f64,
    vy:             f64,
    vz:             f64,
    damage:         f64,
    blast_power:    f32,
    effect_id:      u8,
    effect_amp:     u8,
    effect_ticks:   i32,
) -> i32 {
    return spawn_projectile_kind_dim(
        s, shooter, shooter_is_mob, kind,
        x, y, z, vx, vy, vz,
        damage, blast_power, effect_id, effect_amp, effect_ticks,
        0,
    );
}

fn spawn_projectile_aimed_dim(
    s:              ProjectileStore&,
    shooter:        i32,
    shooter_is_mob: bool,
    kind:           u8,
    x:              f64,
    y:              f64,
    z:              f64,
    yaw_deg:        f64,
    pitch_deg:      f64,
    damage:         f64,
    blast_power:    f32,
    effect_id:      u8,
    effect_amp:     u8,
    effect_ticks:   i32,
    dim:            i32,
) -> i32 {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(yaw_deg) || !is_finite(pitch_deg) {
        return -1;
    }
    let safe_kind = sanitize_proj_kind(kind);
    let safe_blast = sanitize_proj_blast(blast_power);
    let spd = default_speed_for_kind(safe_kind, safe_blast);
    let yr = yaw_deg * DEG_TO_RAD;
    let pr = pitch_deg * DEG_TO_RAD;
    let vx = -sin(yr) * cos(pr) * spd;
    let vy = -sin(pr) * spd;
    let vz = cos(yr) * cos(pr) * spd;
    if !is_finite(vx) || !is_finite(vy) || !is_finite(vz) { return -1; }
    if !has_projectile_slot(s) { return -1; }
    let id = alloc_proj_id(s);
    let safe_ticks = if effect_ticks > 0 { effect_ticks } else { 0 };
    let slot = store_projectile_slot(s, Projectile {
        id:             id,
        shooter:        shooter,
        shooter_is_mob: shooter_is_mob,
        kind:           safe_kind,
        x:              x,
        y:              y,
        z:              z,
        vx:             vx,
        vy:             vy,
        vz:             vz,
        yaw:            yaw_deg as f32,
        pitch:          pitch_deg as f32,
        damage:         sanitize_proj_damage(damage),
        blast_power:    safe_blast,
        effect_id:      effect_id,
        effect_amp:     effect_amp,
        effect_ticks:   safe_ticks,
        dim:            dim,
    });
    return if slot >= 0 { id } else { -1 };
}

fn spawn_projectile_aimed(
    s:              ProjectileStore&,
    shooter:        i32,
    shooter_is_mob: bool,
    kind:           u8,
    x:              f64,
    y:              f64,
    z:              f64,
    yaw_deg:        f64,
    pitch_deg:      f64,
    damage:         f64,
    blast_power:    f32,
    effect_id:      u8,
    effect_amp:     u8,
    effect_ticks:   i32,
) -> i32 {
    return spawn_projectile_aimed_dim(
        s, shooter, shooter_is_mob, kind,
        x, y, z, yaw_deg, pitch_deg,
        damage, blast_power, effect_id, effect_amp, effect_ticks,
        0,
    );
}

// Spawn a thrown splash or lingering potion in `dim` carrying a structured Java 26.3 potion_id (0..45).
fn spawn_thrown_potion_dim(
    s:            ProjectileStore&,
    shooter:      i32,
    x:            f64,
    y:            f64,
    z:            f64,
    yaw_deg:      f64,
    pitch_deg:    f64,
    potion_id:    i16,
    is_lingering: bool,
    dim:          i32,
) -> i32 {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(yaw_deg) || !is_finite(pitch_deg) {
        return -1;
    }
    let spd = THROWN_POTION_PLAYER_SPEED;
    let yr = yaw_deg * DEG_TO_RAD;
    let pr = pitch_deg * DEG_TO_RAD;
    let vx = -sin(yr) * cos(pr) * spd;
    let vy = -sin(pr) * spd;
    let vz = cos(yr) * cos(pr) * spd;
    if !is_finite(vx) || !is_finite(vy) || !is_finite(vz) { return -1; }
    if !has_projectile_slot(s) { return -1; }
    let id = alloc_proj_id(s);
    let slot = store_projectile_slot(s, Projectile {
        id:           id,
        shooter:      shooter,
        kind:         PROJ_SPLASH_POTION,
        x:            x,
        y:            y,
        z:            z,
        vx:           vx,
        vy:           vy,
        vz:           vz,
        yaw:          yaw_deg as f32,
        pitch:        pitch_deg as f32,
        damage:       0.0,
        potion_id:    potion_id,
        is_lingering: is_lingering,
        dim:          dim,
    });
    return if slot >= 0 { id } else { -1 };
}

// Spawn a thrown splash or lingering potion carrying a structured Java 26.3 potion_id (0..45).
fn spawn_thrown_potion(
    s:            ProjectileStore&,
    shooter:      i32,
    x:            f64,
    y:            f64,
    z:            f64,
    yaw_deg:      f64,
    pitch_deg:    f64,
    potion_id:    i16,
    is_lingering: bool,
) -> i32 {
    return spawn_thrown_potion_dim(s, shooter, x, y, z, yaw_deg, pitch_deg, potion_id, is_lingering, 0);
}

// Spawn a tipped arrow in `dim` carrying a structured Java 26.3 potion_id (0..45, 1/8 duration scaling on hit).
fn spawn_tipped_arrow_dim(
    s:         ProjectileStore&,
    shooter:   i32,
    x:         f64,
    y:         f64,
    z:         f64,
    vx:        f64,
    vy:        f64,
    vz:        f64,
    damage:    f64,
    potion_id: i16,
    dim:       i32,
) -> i32 {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(vx) || !is_finite(vy) || !is_finite(vz) {
        return -1;
    }
    if !has_projectile_slot(s) { return -1; }
    let id = alloc_proj_id(s);
    let slot = store_projectile_slot(s, Projectile {
        id:        id,
        shooter:   shooter,
        kind:      PROJ_ARROW,
        x:         x,
        y:         y,
        z:         z,
        vx:        vx,
        vy:        vy,
        vz:        vz,
        damage:    sanitize_proj_damage(damage),
        potion_id: potion_id,
        dim:       dim,
    });
    return if slot >= 0 { id } else { -1 };
}

// Spawn a tipped arrow carrying a structured Java 26.3 potion_id (0..45, 1/8 duration scaling on hit).
fn spawn_tipped_arrow(
    s:         ProjectileStore&,
    shooter:   i32,
    x:         f64,
    y:         f64,
    z:         f64,
    vx:        f64,
    vy:        f64,
    vz:        f64,
    damage:    f64,
    potion_id: i16,
) -> i32 {
    return spawn_tipped_arrow_dim(s, shooter, x, y, z, vx, vy, vz, damage, potion_id, 0);
}

// Drains ranged shots queued by mob AI into live combat_sim projectiles.
fn drain_mob_projectiles(mstore: mob::Store&, pstore: ProjectileStore&) -> i32 {
    var spawned: i32 = 0;
    for q in mstore.pending_projectiles {
        let pkind = match q.ranged_kind {
            mob::RANGED_ARROW => PROJ_ARROW,
            mob::RANGED_ARROW_SLOWNESS => PROJ_ARROW,
            mob::RANGED_ARROW_POISON => PROJ_ARROW,
            mob::RANGED_TRIDENT => PROJ_TRIDENT,
            mob::RANGED_SMALL_FIREBALL => PROJ_FIREBALL,
            mob::RANGED_LARGE_FIREBALL => PROJ_FIREBALL,
            mob::RANGED_SPLASH_POTION => PROJ_SPLASH_POTION,
            _ => PROJ_ARROW,
        };
        let pid = spawn_projectile_aimed_dim(
            pstore, q.shooter_id, true, pkind,
            q.x, q.y, q.z, q.yaw, q.pitch,
            q.damage, q.blast_power,
            q.effect_id, q.effect_amp, q.effect_ticks,
            q.dim,
        );
        if pid >= 0 { spawned++; }
    }
    mstore.pending_projectiles.clear();
    return spawned;
}

// --- 4-Substep Slab-Method Swept AABB Intersection (1:1 with projectile.go) ---
