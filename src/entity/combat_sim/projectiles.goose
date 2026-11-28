// Projectile properties, spawning, 4-substep swept AABB collision, and tick simulation.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import gameplay.combat;
import world.world;
import entity.player;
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
            let dealt = player::apply_damage(p, dmg * scale, false, true);
            if dealt > 0.0 {
                p.pending_hurt = true;
                p.pending_hurt_yaw = 0.0;
            }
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
                        let blockable = pr.kind == PROJ_ARROW || pr.kind == PROJ_SPECTRAL_ARROW || pr.kind == PROJ_TRIDENT;
                        let has_shield = combat::is_shield_item(player::offhand_item(p).item_id)
                            || combat::is_shield_item(player::held_item(p).item_id);
                        let rem, blocked = combat::apply_shield_block(eff_dmg, has_shield && blockable, p.sneaking);
                        if blocked {
                            eff_dmg = rem;
                            p.pending_shield_block = true;
                        } else {
                            if eff_dmg > 0.0 {
                                player::record_damage_cause(p, "projectile", "");
                                let dealt = player::apply_damage_with_epf(p, eff_dmg, false, false, p.projectile_protection_epf);
                                if dealt > 0.0 {
                                    p.pending_hurt = true;
                                    p.pending_hurt_yaw = 0.0;
                                    let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                                    if hlen > 0.001 {
                                        p.pending_kb = true;
                                        p.pending_kb_x = (pr.vx / hlen) * 0.35;
                                        p.pending_kb_y = 0.25;
                                        p.pending_kb_z = (pr.vz / hlen) * 0.35;
                                    }
                                }
                            }
                            if pr.kind == PROJ_SPECTRAL_ARROW {
                                let _ = player::apply_effect(p, player::EFFECT_GLOWING, 0, 200);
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
