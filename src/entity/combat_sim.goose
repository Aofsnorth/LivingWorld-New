// Authoritative Projectiles (all 7 vanilla kinds with 4-substep slab AABB swept collision,
// per-kind gravity/drag curves, shooter attribution, and hit results) and Ray-Exposure Explosions
// (vanilla 3D AABB ray exposure, blast resistance block rays, and knockback).
// Mirrors LivingWorld internal/mobs/projectile.go and internal/mobs/explosion.go.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.chunk;
import entity.player;
import entity.mob;

// All 7 canonical projectile kinds.
const PROJ_ARROW:          u8 = 0;
const PROJ_SPECTRAL_ARROW: u8 = 1;
const PROJ_SNOWBALL:       u8 = 2;
const PROJ_EGG:            u8 = 3;
const PROJ_TRIDENT:        u8 = 4;
const PROJ_FIREBALL:       u8 = 5;
const PROJ_SPLASH_POTION:  u8 = 6;

const PROJ_KIND_COUNT: i32 = 7;
const PROJ_SUBSTEPS:   i32 = 4;
const PROJ_MAX_AGE:    i32 = 200;

// Inflated player hitbox for arrow/projectile swept collision (mirrors projectile.go).
const PLAYER_HALF_WIDTH: f64 = 0.6;  // 0.3 body + 0.3 tolerance
const PLAYER_INFLATE_Y:  f64 = 0.3;
const PLAYER_HEIGHT:     f64 = 1.8;
const SPLASH_RADIUS:     f64 = 4.0;
const DEG_TO_RAD:        f64 = 0.017453292519943295;

enum HitTargetKind {
    None,
    Block,
    Player,
    Mob,
}

struct Projectile {
    id:             i32,
    shooter:        i32,
    shooter_is_mob: bool = false,
    kind:           u8   = PROJ_ARROW,
    x:              f64  = 0.0,
    y:              f64  = 0.0,
    z:              f64  = 0.0,
    vx:             f64  = 0.0,
    vy:             f64  = 0.0,
    vz:             f64  = 0.0,
    yaw:            f32  = 0.0,
    pitch:          f32  = 0.0,
    damage:         f64  = 4.0,
    blast_power:    f32  = 0.0, // >0 for fireballs
    effect_id:      u8   = player::EFFECT_NONE,
    effect_amp:     u8   = 0,
    effect_ticks:   i32  = 0,
    age_ticks:      i32  = 0,
    alive:          bool = true,
}

struct ProjectileHit {
    proj_id:     i32,
    proj_kind:   u8,
    shooter_id:  i32,
    target_kind: HitTargetKind = HitTargetKind.None,
    target_id:   i32           = -1,
    x:           f64           = 0.0,
    y:           f64           = 0.0,
    z:           f64           = 0.0,
    damage:      f64           = 0.0,
}

root struct ProjectileStore {
    next_id: i32                 = 50000,
    items:   Projectile[>..<]    = [],
    hits:    ProjectileHit[>..<] = [],
}

struct PlayerExplosionHit {
    player_idx: i64,
    entity_id:  i32,
    distance:   f64,
    exposure:   f64,
    damage:     f32,
    knock_x:    f64,
    knock_y:    f64,
    knock_z:    f64,
}

struct MobExplosionHit {
    mob_idx:   i64,
    entity_id: i32,
    distance:  f64,
    exposure:  f64,
    damage:    f32,
    knock_x:   f64,
    knock_y:   f64,
    knock_z:   f64,
}

struct BlockHit {
    x: i32,
    y: i32,
    z: i32,
}

struct ExplosionResult {
    x:         f64                      = 0.0,
    y:         f64                      = 0.0,
    z:         f64                      = 0.0,
    power:     f32                      = 0.0,
    radius:    f64                      = 0.0,
    destroyed: i32                      = 0,
    blocks:    BlockHit[..256]          = [],
    players:   PlayerExplosionHit[..32] = [],
    mobs:      MobExplosionHit[..64]    = [],
}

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

fn drag_for_kind(kind: u8) -> f64 {
    return match kind {
        PROJ_FIREBALL => 1.0,
        _ => 0.99,
    };
}

fn default_speed_for_kind(kind: u8, blast_power: f32) -> f64 {
    return match kind {
        PROJ_ARROW => 1.6,
        PROJ_SPECTRAL_ARROW => 1.6,
        PROJ_SNOWBALL => 1.5,
        PROJ_EGG => 1.5,
        PROJ_TRIDENT => 1.6,
        PROJ_FIREBALL => if blast_power >= 2.0 { 1.6 } else { 0.6 },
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

// Recycles a finished (!alive) projectile slot or pushes a new slot so ProjectileStore.items
// never grows unboundedly over long server uptime.
fn store_projectile_slot(s: ProjectileStore&, pr: Projectile) -> i64 {
    for i in s.items.len {
        if !s.items[i].alive && s.items[i].age_ticks > 0 {
            s.items[i] = pr;
            return i;
        }
    }
    let idx = s.items.len;
    s.items.push(pr);
    return idx;
}

// Backwards-compatible arrow projectile spawner.
fn spawn_projectile(s: ProjectileStore&, shooter: i32, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, damage: f64) -> i32 {
    let id = s.next_id;
    s.next_id++;
    let _ = store_projectile_slot(s, Projectile {
        id:      id,
        shooter: shooter,
        kind:    PROJ_ARROW,
        x:       x,
        y:       y,
        z:       z,
        vx:      vx,
        vy:      vy,
        vz:      vz,
        damage:  damage,
    });
    return id;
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
    let id = s.next_id;
    s.next_id++;
    let _ = store_projectile_slot(s, Projectile {
        id:             id,
        shooter:        shooter,
        shooter_is_mob: shooter_is_mob,
        kind:           kind,
        x:              x,
        y:              y,
        z:              z,
        vx:             vx,
        vy:             vy,
        vz:             vz,
        damage:         damage,
        blast_power:    blast_power,
        effect_id:      effect_id,
        effect_amp:     effect_amp,
        effect_ticks:   effect_ticks,
    });
    return id;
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
    let spd = default_speed_for_kind(kind, blast_power);
    let yr = yaw_deg * DEG_TO_RAD;
    let pr = pitch_deg * DEG_TO_RAD;
    let vx = -sin(yr) * cos(pr) * spd;
    let vy = -sin(pr) * spd;
    let vz = cos(yr) * cos(pr) * spd;
    let id = s.next_id;
    s.next_id++;
    let _ = store_projectile_slot(s, Projectile {
        id:             id,
        shooter:        shooter,
        shooter_is_mob: shooter_is_mob,
        kind:           kind,
        x:              x,
        y:              y,
        z:              z,
        vx:             vx,
        vy:             vy,
        vz:             vz,
        yaw:            yaw_deg as f32,
        pitch:          pitch_deg as f32,
        damage:         damage,
        blast_power:    blast_power,
        effect_id:      effect_id,
        effect_amp:     effect_amp,
        effect_ticks:   effect_ticks,
    });
    return id;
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
        let _ = spawn_projectile_aimed(
            pstore, q.shooter_id, true, pkind,
            q.x, q.y, q.z, q.yaw, q.pitch,
            q.damage, q.blast_power,
            q.effect_id, q.effect_amp, q.effect_ticks,
        );
        spawned++;
    }
    mstore.pending_projectiles.clear();
    return spawned;
}

// --- 4-Substep Slab-Method Swept AABB Intersection (1:1 with projectile.go) ---

fn slab_axis(d_origin: f64, origin_delta: f64, half_extent: f64, t_min: f64&, t_max: f64&) -> bool {
    if abs(d_origin) < 0.000000001 {
        return abs(origin_delta) <= half_extent;
    }
    var t1 = (-origin_delta - half_extent) / d_origin;
    var t2 = (-origin_delta + half_extent) / d_origin;
    if t1 > t2 {
        let tmp = t1;
        t1 = t2;
        t2 = tmp;
    }
    if t1 > t_min { t_min = t1; }
    if t2 < t_max { t_max = t2; }
    return t_min <= t_max;
}

fn segment_hits_aabb(
    x0: f64, y0: f64, z0: f64,
    x1: f64, y1: f64, z1: f64,
    cx: f64, cy: f64, cz: f64,
    ex: f64, ey: f64, ez: f64,
) -> bool {
    if abs(x0 - cx) <= ex && abs(y0 - cy) <= ey && abs(z0 - cz) <= ez {
        return true;
    }
    var t_min: f64 = 0.0;
    var t_max: f64 = 1.0;
    if !slab_axis(x1 - x0, x0 - cx, ex, t_min, t_max) { return false; }
    if !slab_axis(y1 - y0, y0 - cy, ey, t_min, t_max) { return false; }
    if !slab_axis(z1 - z0, z0 - cz, ez, t_min, t_max) { return false; }
    return true;
}

fn apply_splash_potion(pmgr: player::Manager&, cx: f64, cy: f64, cz: f64, eff_id: u8, eff_amp: u8, eff_ticks: i32, dmg: f64) {
    let r2 = SPLASH_RADIUS * SPLASH_RADIUS;
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let dx = p.x - cx;
        let dy = (p.y + 0.9) - cy;
        let dz = p.z - cz;
        let d2 = dx * dx + dy * dy + dz * dz;
        if d2 > r2 { continue; }
        let dist = sqrt(d2);
        let scale = 1.0 - (dist / SPLASH_RADIUS);
        if eff_id != player::EFFECT_NONE {
            let scaled_ticks = if eff_ticks > 0 { (eff_ticks * scale) as i32 } else { 1 };
            let _ = player::apply_effect(p, eff_id, eff_amp, if scaled_ticks > 0 { scaled_ticks } else { 1 });
        }
        if dmg > 0.0 {
            player::record_damage_cause(p, "magic", "");
            let _ = player::apply_damage(p, dmg * scale, false, true);
        }
    }
}

fn tick_projectiles_internal(
    s:          ProjectileStore&,
    w:          world::World&,
    pmgr:       player::Manager&,
    mstore:     mob::Store&,
    check_mobs: bool,
) -> i32 {
    var entity_hits: i32 = 0;
    if s.hits.len >= 512 { s.hits.clear(); }

    for &pr in s.items {
        if !pr.alive { continue; }
        pr.age_ticks++;
        if pr.age_ticks > PROJ_MAX_AGE {
            pr.alive = false;
            continue;
        }

        let grav = gravity_for_kind(pr.kind);
        let drag = drag_for_kind(pr.kind);
        let sub_dx = pr.vx / PROJ_SUBSTEPS;
        let sub_dy = pr.vy / PROJ_SUBSTEPS;
        let sub_dz = pr.vz / PROJ_SUBSTEPS;

        var impacted = false;
        for _ in PROJ_SUBSTEPS {
            let nx = pr.x + sub_dx;
            let ny = pr.y + sub_dy;
            let nz = pr.z + sub_dz;

            // 1. Out-of-bounds check
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y + 1.0 {
                pr.alive = false;
                impacted = true;
                break;
            }

            // 2. Solid block collision
            let blk = world::get_block(w, floor(nx) as i32, floor(ny) as i32, floor(nz) as i32);
            if blocks::is_solid(blk) {
                pr.x = nx;
                pr.y = ny;
                pr.z = nz;
                pr.alive = false;
                impacted = true;
                s.hits.push(ProjectileHit {
                    proj_id:     pr.id,
                    proj_kind:   pr.kind,
                    shooter_id:  pr.shooter,
                    target_kind: HitTargetKind.Block,
                    target_id:   -1,
                    x:           nx,
                    y:           ny,
                    z:           nz,
                    damage:      0.0,
                });
                if pr.kind == PROJ_FIREBALL && pr.blast_power > 0.0 {
                    let _ = explode_internal(w, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
                } else if pr.kind == PROJ_SPLASH_POTION {
                    apply_splash_potion(pmgr, nx, ny, nz, pr.effect_id, pr.effect_amp, pr.effect_ticks, pr.damage);
                }
                break;
            }

            // 3. Swept AABB Player collision
            var hit_player = false;
            for &p in pmgr.players {
                if !p.online || !p.alive || p.gamemode == 3 || p.entity_id == pr.shooter { continue; }
                let hit = segment_hits_aabb(
                    pr.x, pr.y, pr.z, nx, ny, nz,
                    p.x, p.y + 0.9, p.z,
                    PLAYER_HALF_WIDTH, PLAYER_HEIGHT * 0.5 + PLAYER_INFLATE_Y, PLAYER_HALF_WIDTH,
                );
                if hit {
                    var eff_dmg = pr.damage;
                    if pr.kind == PROJ_SPLASH_POTION {
                        apply_splash_potion(pmgr, nx, ny, nz, pr.effect_id, pr.effect_amp, pr.effect_ticks, pr.damage);
                    } else {
                        if eff_dmg > 0.0 {
                            player::record_damage_cause(p, "projectile", "");
                            let _ = player::apply_damage(p, eff_dmg, false, false);
                        }
                        if pr.effect_id != player::EFFECT_NONE {
                            let _ = player::apply_effect(p, pr.effect_id, pr.effect_amp, pr.effect_ticks);
                        }
                        if pr.kind == PROJ_FIREBALL {
                            if !player::has_effect(p, player::EFFECT_FIRE_RESISTANCE) {
                                p.fire_ticks = 100;
                                p.on_fire = true;
                            }
                            if pr.blast_power > 0.0 {
                                let _ = explode_internal(w, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
                            }
                        }
                        // Knockback impulse along projectile travel direction
                        let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                        if hlen > 0.001 {
                            p.push_vx += (pr.vx / hlen) * 0.35;
                            p.push_vy += 0.1;
                            p.push_vz += (pr.vz / hlen) * 0.35;
                        }
                    }
                    pr.x = nx;
                    pr.y = ny;
                    pr.z = nz;
                    pr.alive = false;
                    impacted = true;
                    hit_player = true;
                    entity_hits++;
                    s.hits.push(ProjectileHit {
                        proj_id:     pr.id,
                        proj_kind:   pr.kind,
                        shooter_id:  pr.shooter,
                        target_kind: HitTargetKind.Player,
                        target_id:   p.entity_id,
                        x:           nx,
                        y:           ny,
                        z:           nz,
                        damage:      eff_dmg,
                    });
                    break;
                }
            }
            if hit_player { break; }

            // 4. Swept AABB Mob collision (when tick_projectiles_full is used)
            if check_mobs {
                var hit_mob = false;
                for mi in mstore.mobs.len {
                    if !mstore.mobs[mi].alive || mstore.mobs[mi].entity_id == pr.shooter { continue; }
                    let def = mob::def_by_id(mstore.mobs[mi].species);
                    let mw, mh = mob::mob_hitbox_size(mstore.mobs[mi], def);
                    let hit = segment_hits_aabb(
                        pr.x, pr.y, pr.z, nx, ny, nz,
                        mstore.mobs[mi].x, mstore.mobs[mi].y + mh * 0.5, mstore.mobs[mi].z,
                        mw * 0.5 + 0.3, mh * 0.5 + 0.3, mw * 0.5 + 0.3,
                    );
                    if hit {
                        var kb_x: f64 = 0.0;
                        var kb_z: f64 = 0.0;
                        let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                        if hlen > 0.001 {
                            kb_x = (pr.vx / hlen) * 0.4;
                            kb_z = (pr.vz / hlen) * 0.4;
                        }
                        var dmg = pr.damage;
                        // Vanilla: snowballs deal 3.0 damage to Blazes!
                        if pr.kind == PROJ_SNOWBALL && mstore.mobs[mi].species == mob::MOB_BLAZE {
                            dmg = 3.0;
                        }
                        let _, _, _ = mob::damage_mob_by_attacker(mstore, mi, pr.shooter, dmg as f32, kb_x, kb_z);
                        if pr.kind == PROJ_FIREBALL && pr.blast_power > 0.0 {
                            let _ = explode_internal(w, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
                        }
                        pr.x = nx;
                        pr.y = ny;
                        pr.z = nz;
                        pr.alive = false;
                        impacted = true;
                        hit_mob = true;
                        entity_hits++;
                        s.hits.push(ProjectileHit {
                            proj_id:     pr.id,
                            proj_kind:   pr.kind,
                            shooter_id:  pr.shooter,
                            target_kind: HitTargetKind.Mob,
                            target_id:   mstore.mobs[mi].entity_id,
                            x:           nx,
                            y:           ny,
                            z:           nz,
                            damage:      dmg,
                        });
                        break;
                    }
                }
                if hit_mob { break; }
            }

            pr.x = nx;
            pr.y = ny;
            pr.z = nz;
        }

        if !impacted {
            pr.vy -= grav;
            pr.vx *= drag;
            pr.vz *= drag;
        }
    }

    return entity_hits;
}

// Backwards-compatible projectile tick (blocks + players).
fn tick_projectiles(s: ProjectileStore&, w: world::World&, pmgr: player::Manager&) -> i32 {
    var empty_mobs = mob::Store {};
    return tick_projectiles_internal(s, w, pmgr, empty_mobs, false);
}

// Full projectile tick against blocks, players, and mobs.
fn tick_projectiles_full(s: ProjectileStore&, w: world::World&, pmgr: player::Manager&, mstore: mob::Store&) -> i32 {
    return tick_projectiles_internal(s, w, pmgr, mstore, true);
}

// --- Ray-Exposure & Blast-Resistance Explosions (mirrors explosion.go + vanilla ray exposure) ---

fn compute_explosion_damage(power: f64, distance: f64) -> f32 {
    let radius = power * 2.0;
    if distance >= radius { return 0.0; }
    let falloff = 1.0 - (distance / radius);
    return ceil(falloff * power * 4.0) as f32;
}

// Checks whether the ray from (x0,y0,z0) to (x1,y1,z1) is unobstructed by solid blocks.
fn ray_unobstructed(w: world::World&, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dz = z1 - z0;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if dist < 0.001 { return true; }
    let steps = (ceil(dist * 4.0) as i32) + 1;
    let ox = floor(x0) as i32;
    let oy = floor(y0) as i32;
    let oz = floor(z0) as i32;
    for i in 1..steps {
        let t = (i as f64) / steps;
        let bx = floor(x0 + dx * t) as i32;
        let by = floor(y0 + dy * t) as i32;
        let bz = floor(z0 + dz * t) as i32;
        if bx == ox && by == oy && bz == oz { continue; }
        if blocks::is_solid(world::get_block(w, bx, by, bz)) {
            return false;
        }
    }
    return true;
}

// Vanilla 3D AABB ray-exposure fraction in [0.0, 1.0] from explosion center (cx, cy, cz).
fn calc_aabb_exposure(
    w:     world::World&,
    cx:    f64, cy: f64, cz: f64,
    min_x: f64, min_y: f64, min_z: f64,
    max_x: f64, max_y: f64, max_z: f64,
) -> f64 {
    let dx = max_x - min_x;
    let dy = max_y - min_y;
    let dz = max_z - min_z;
    if dx <= 0.0 || dy <= 0.0 || dz <= 0.0 { return 0.0; }

    let step_x = 1.0 / (dx * 2.0 + 1.0);
    let step_y = 1.0 / (dy * 2.0 + 1.0);
    let step_z = 1.0 / (dz * 2.0 + 1.0);
    let off_x = (1.0 - floor(1.0 / step_x) * step_x) * 0.5;
    let off_z = (1.0 - floor(1.0 / step_z) * step_z) * 0.5;

    var visible: i32 = 0;
    var total:   i32 = 0;
    var rx:      f64 = 0.0;
    while rx <= 1.0001 {
        var ry: f64 = 0.0;
        while ry <= 1.0001 {
            var rz: f64 = 0.0;
            while rz <= 1.0001 {
                let px = min_x + dx * rx + off_x;
                let py = min_y + dy * ry;
                let pz = min_z + dz * rz + off_z;
                if ray_unobstructed(w, cx, cy, cz, px, py, pz) {
                    visible++;
                }
                total++;
                rz += step_z;
            }
            ry += step_y;
        }
        rx += step_x;
    }
    if total == 0 { return 0.0; }
    return (visible as f64) / total;
}

fn explode_internal(
    w:            world::World&,
    pmgr:         player::Manager&,
    mstore:       mob::Store&,
    cx:           f64,
    cy:           f64,
    cz:           f64,
    power:        f32,
    break_blocks: bool,
    hit_mobs:     bool,
) -> ExplosionResult {
    let radius = (power as f64) * 2.0;
    var res = ExplosionResult {
        x:      cx,
        y:      cy,
        z:      cz,
        power:  power,
        radius: radius,
    };
    if power <= 0.0 { return res; }

    // 1. Vanilla 16x16x16 surface ray blast-resistance block destruction
    if break_blocks {
        let bx0 = floor(cx) as i32;
        let by0 = floor(cy) as i32;
        let bz0 = floor(cz) as i32;
        // Destroy origin block if breakable and resistance allows
        let orig_id = world::get_block(w, bx0, by0, bz0);
        if orig_id != blocks::AIR {
            let opr = blocks::props(orig_id);
            if opr.hardness >= 0.0 && opr.resistance <= power * 3.0 {
                world::set_block(w, bx0, by0, bz0, blocks::AIR);
                if res.blocks.len < 256 { res.blocks.push(BlockHit { x: bx0, y: by0, z: bz0 }); }
                res.destroyed++;
            }
        }

        // Cast rays along the 16x16x16 cube surface with step 0.3 blocks
        for gx in 16 {
            for gy in 16 {
                for gz in 16 {
                    if gx != 0 && gx != 15 && gy != 0 && gy != 15 && gz != 0 && gz != 15 {
                        continue;
                    }
                    var rdx = (gx as f64) / 15.0 * 2.0 - 1.0;
                    var rdy = (gy as f64) / 15.0 * 2.0 - 1.0;
                    var rdz = (gz as f64) / 15.0 * 2.0 - 1.0;
                    let rlen = sqrt(rdx * rdx + rdy * rdy + rdz * rdz);
                    rdx = (rdx / rlen) * 0.3;
                    rdy = (rdy / rlen) * 0.3;
                    rdz = (rdz / rlen) * 0.3;

                    var intensity = (power as f64) * 1.0;
                    var px = cx;
                    var py = cy;
                    var pz = cz;
                    while intensity > 0.0 {
                        let tx = floor(px) as i32;
                        let ty = floor(py) as i32;
                        let tz = floor(pz) as i32;
                        if ty < chunk::MIN_Y || ty > chunk::MAX_Y { break; }
                        let bid = world::get_block(w, tx, ty, tz);
                        if bid != blocks::AIR {
                            let bpr = blocks::props(bid);
                            if bpr.hardness < 0.0 {
                                break; // Bedrock / unbreakable stops the ray completely
                            }
                            intensity -= ((bpr.resistance as f64) + 0.3) * 0.3;
                            if intensity > 0.0 && bpr.resistance <= power * 3.0 {
                                world::set_block(w, tx, ty, tz, blocks::AIR);
                                if res.blocks.len < 256 { res.blocks.push(BlockHit { x: tx, y: ty, z: tz }); }
                                res.destroyed++;
                            }
                        }
                        intensity -= 0.225;
                        px += rdx;
                        py += rdy;
                        pz += rdz;
                    }
                }
            }
        }
    }

    // 2. Player damage & knockback with full 3D AABB ray-exposure
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online || !pmgr.players[pi].alive || pmgr.players[pi].gamemode == 3 { continue; }
        let px = pmgr.players[pi].x;
        let py = pmgr.players[pi].y;
        let pz = pmgr.players[pi].z;

        // Closest point on player's AABB (0.6 x 1.8)
        let cdx = if abs(cx - px) > 0.3 { abs(cx - px) - 0.3 } else { 0.0 };
        let cdz = if abs(cz - pz) > 0.3 { abs(cz - pz) - 0.3 } else { 0.0 };
        let cdy = if cy < py { py - cy } else if cy > py + PLAYER_HEIGHT { cy - (py + PLAYER_HEIGHT) } else { 0.0 };
        let dist = sqrt(cdx * cdx + cdy * cdy + cdz * cdz);
        if dist >= radius { continue; }

        let exposure = calc_aabb_exposure(w, cx, cy, cz, px - 0.3, py, pz - 0.3, px + 0.3, py + PLAYER_HEIGHT, pz + 0.3);
        if exposure <= 0.0 { continue; }

        let impact = (1.0 - (dist / radius)) * exposure;
        let raw_dmg = floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0);
        let dir_x = px - cx;
        let dir_y = (py + 0.9) - cy;
        let dir_z = pz - cz;
        let dlen = sqrt(dir_x * dir_x + dir_y * dir_y + dir_z * dir_z);
        let nx = if dlen > 0.0001 { dir_x / dlen } else { 0.0 };
        let ny = if dlen > 0.0001 { dir_y / dlen } else { 1.0 };
        let nz = if dlen > 0.0001 { dir_z / dlen } else { 0.0 };
        let kx = nx * impact;
        let ky = ny * impact + 0.3 * exposure;
        let kz = nz * impact;

        player::record_damage_cause(pmgr.players[pi], "explosion", "");
        let dealt = player::apply_damage(pmgr.players[pi], raw_dmg, false, false);
        pmgr.players[pi].push_vx += kx;
        pmgr.players[pi].push_vy += ky;
        pmgr.players[pi].push_vz += kz;

        if res.players.len < 32 {
            res.players.push(PlayerExplosionHit {
                player_idx: pi,
                entity_id:  pmgr.players[pi].entity_id,
                distance:   dist,
                exposure:   exposure,
                damage:     dealt as f32,
                knock_x:    kx,
                knock_y:    ky,
                knock_z:    kz,
            });
        }
    }

    // Sort player hits closest-first (matching explosion.go)
    if res.players.len > 1 {
        for i in 1..res.players.len {
            var j = i;
            while j > 0 && res.players[j].distance < res.players[j - 1].distance {
                let tmp = res.players[j];
                res.players[j] = res.players[j - 1];
                res.players[j - 1] = tmp;
                j--;
            }
        }
    }

    // 3. Mob damage & knockback with AABB ray-exposure
    if hit_mobs {
        for mi in mstore.mobs.len {
            if !mstore.mobs[mi].alive { continue; }
            let def = mob::def_by_id(mstore.mobs[mi].species);
            let mw, mh = mob::mob_hitbox_size(mstore.mobs[mi], def);
            let mx = mstore.mobs[mi].x;
            let my = mstore.mobs[mi].y;
            let mz = mstore.mobs[mi].z;
            let dx = mx - cx;
            let dy = (my + mh * 0.5) - cy;
            let dz = mz - cz;
            let dist = sqrt(dx * dx + dy * dy + dz * dz);
            if dist >= radius { continue; }

            let hw = mw * 0.5;
            let exposure = calc_aabb_exposure(w, cx, cy, cz, mx - hw, my, mz - hw, mx + hw, my + mh, mz + hw);
            if exposure <= 0.0 { continue; }

            let impact = (1.0 - (dist / radius)) * exposure;
            let raw_dmg = floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0);
            let nx = if dist > 0.0001 { dx / dist } else { 0.0 };
            let ny = if dist > 0.0001 { dy / dist } else { 1.0 };
            let nz = if dist > 0.0001 { dz / dist } else { 0.0 };
            let kx = nx * impact;
            let ky = ny * impact + 0.3 * exposure;
            let kz = nz * impact;

            let _, _, _ = mob::damage_mob_with_kb(mstore, mi, raw_dmg as f32, kx, kz);
            if res.mobs.len < 64 {
                res.mobs.push(MobExplosionHit {
                    mob_idx:   mi,
                    entity_id: mstore.mobs[mi].entity_id,
                    distance:  dist,
                    exposure:  exposure,
                    damage:    raw_dmg as f32,
                    knock_x:   kx,
                    knock_y:   ky,
                    knock_z:   kz,
                });
            }
        }
    }

    return res;
}

// Backwards-compatible explosion entry point returning destroyed block count.
fn explode(w: world::World&, pmgr: player::Manager&, cx: f64, cy: f64, cz: f64, power: f32) -> i32 {
    var empty_mobs = mob::Store {};
    let res = explode_internal(w, pmgr, empty_mobs, cx, cy, cz, power, true, false);
    return res.destroyed;
}

// Detailed explosion with AABB ray-exposure, knockback, and optional block destruction across players & mobs.
fn explode_detailed(
    w:            world::World&,
    pmgr:         player::Manager&,
    mstore:       mob::Store&,
    cx:           f64,
    cy:           f64,
    cz:           f64,
    power:        f32,
    break_blocks: bool,
) -> ExplosionResult {
    return explode_internal(w, pmgr, mstore, cx, cy, cz, power, break_blocks, true);
}

// Executes pending Creeper detonations queued by mob AI.
fn process_mob_explosions(mstore: mob::Store&, w: world::World&, pmgr: player::Manager&, break_blocks: bool) -> i32 {
    var count:   i32                       = 0;
    var pending: mob::QueuedExplosion[>..] = [];
    for q in mstore.pending_explosions { pending.push(q); }
    mstore.pending_explosions.clear();
    for q in pending {
        let _ = explode_detailed(w, pmgr, mstore, q.x, q.y, q.z, q.power, break_blocks);
        count++;
    }
    return count;
}
