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

import entity.combat_sim.projectiles_spawn;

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
                    if mi >= mstore.mobs.len { break; }
                    let m .= mstore.mobs[mi];
                    if !m.alive || m.entity_id == pr.shooter { continue; }
                    let def = mob::def_by_id(m.species);
                    let mw, mh = mob::mob_hitbox_size(m, def);
                    let hit = segment_hits_aabb(
                        pr.x, pr.y, pr.z, nx, ny, nz,
                        m.x, m.y + mh * 0.5, m.z,
                        mw * 0.5 + 0.3, mh * 0.5 + 0.3, mw * 0.5 + 0.3,
                    );
                    if hit {
                        let mob_eid = m.entity_id;
                        var kb_x: f64 = 0.0;
                        var kb_z: f64 = 0.0;
                        let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                        if hlen > 0.001 {
                            kb_x = (pr.vx / hlen) * 0.4;
                            kb_z = (pr.vz / hlen) * 0.4;
                        }
                        var dmg = pr.damage;
                        // Vanilla: snowballs deal 3.0 damage to Blazes!
                        if pr.kind == PROJ_SNOWBALL && m.species == mob::MOB_BLAZE {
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
                            target_id:   mob_eid,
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

// Vanilla Java 26.3 bow power curve: f = charge_ticks/20; f = (f*f + f*2)/3; min(f, 1.0).
fn bow_power_for_ticks(charge_ticks: i32) -> f64 {
    if charge_ticks <= 0 { return 0.0; }
    let f = (charge_ticks as f64) / 20.0;
    let p = (f * f + f * 2.0) / 3.0;
    return if p > 1.0 { 1.0 } else { p };
}

// Vanilla Java 26.3 fishing bobber base wait range in ticks (100..600 reduced by 100*lure).
fn fishing_wait_bounds(lure_level: i32) -> i32, i32 {
    let lure = if lure_level < 0 { 0 } else if lure_level > 5 { 5 } else { lure_level };
    var lo = 100 - lure * 100;
    if lo < 20 { lo = 20; }
    var hi = 600 - lure * 100;
    if hi < lo { hi = lo; }
    return lo, hi;
}

// Vanilla Java 26.3 ender pearl teleport damage (5.0 HP fall damage) & 5% endermite spawn roll.
const ENDER_PEARL_TELEPORT_DAMAGE: f64 = 5.0;

fn ender_pearl_spawns_endermite(r: rng&) -> bool {
    return r.rand_int(100) < 5;
}
