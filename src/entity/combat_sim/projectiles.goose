// Projectile properties, spawning, 4-substep swept AABB collision, and tick simulation.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import gameplay.combat;
import gameplay.container;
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
    if !is_finite(x0) || !is_finite(y0) || !is_finite(z0)
        || !is_finite(x1) || !is_finite(y1) || !is_finite(z1)
        || !is_finite(cx) || !is_finite(cy) || !is_finite(cz)
        || !is_finite(ex) || !is_finite(ey) || !is_finite(ez)
        || ex < 0.0 || ey < 0.0 || ez < 0.0 {
        return false;
    }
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

fn apply_splash_instant_effect(p: player::Player&, eff_id: u8, amp: u8, scale: f64) {
    if !is_finite(scale) || !(scale > 0.0) { return; }
    let shift = if amp > 20 { 20 } else { amp as i32 };
    if eff_id == player::EFFECT_INSTANT_HEALTH {
        if !p.alive || p.health <= 0.0 { return; }
        let heal = floor(scale * (4 << shift) + 0.5);
        if is_finite(heal) && heal > 0.0 {
            p.health += heal as f32;
            if p.health > p.max_health { p.health = p.max_health; }
            p.last_damage_absorbed_only = false;
        }
        return;
    }
    if eff_id == player::EFFECT_INSTANT_DAMAGE {
        if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return; }
        let inst_dmg = floor(scale * (6 << shift) + 0.5);
        if is_finite(inst_dmg) && inst_dmg > 0.0 {
            let dealt = player::apply_damage_with_epf_cause(p, inst_dmg, false, true, 0, "magic");
            if is_finite(dealt) && dealt > 0.0 {
                p.pending_hurt = true;
                p.pending_hurt_yaw = 0.0;
            }
        }
        return;
    }
    let _ = player::apply_effect(p, eff_id, amp, 1);
}

fn apply_splash_potion_dim(
    pmgr:             player::Manager&,
    dim:              i32,
    cx:               f64,
    cy:               f64,
    cz:               f64,
    eff_id:           u8,
    eff_amp:          u8,
    eff_ticks:        i32,
    dmg:              f64,
    direct_target_id: i32,
) {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz) { return; }
    let safe_dmg = if is_finite(dmg) && dmg > 0.0 { dmg } else { 0.0 };
    let r2 = SPLASH_RADIUS * SPLASH_RADIUS;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { continue; }
        let half_h = if p.sneaking { PLAYER_SNEAK_HEIGHT * 0.5 } else { PLAYER_HEIGHT * 0.5 };
        let dx = p.x - cx;
        let dy = (p.y + half_h) - cy;
        let dz = p.z - cz;
        let d2 = dx * dx + dy * dy + dz * dz;
        if !is_finite(d2) || !(d2 <= r2) { continue; }
        let raw_scale = if direct_target_id >= 0 && p.entity_id == direct_target_id {
            1.0
        } else {
            1.0 - (sqrt(d2) / SPLASH_RADIUS)
        };
        if !is_finite(raw_scale) || !(raw_scale > 0.0) { continue; }
        let scale = if raw_scale > 1.0 { 1.0 } else { raw_scale };
        if eff_id != player::EFFECT_NONE {
            if eff_id == player::EFFECT_INSTANT_DAMAGE && safe_dmg > 0.0 {
                // Explicit `dmg` below carries the scaled instant damage; skip duplicate hit.
            } else if eff_id == player::EFFECT_INSTANT_HEALTH || eff_id == player::EFFECT_INSTANT_DAMAGE {
                apply_splash_instant_effect(p, eff_id, eff_amp, scale);
            } else {
                let scaled_ticks = if eff_ticks > 0 { (eff_ticks * scale) as i32 } else { 1 };
                if eff_ticks <= 1 || scaled_ticks >= 20 {
                    let _ = player::apply_effect(p, eff_id, eff_amp, if scaled_ticks > 0 { scaled_ticks } else { 1 });
                }
            }
        }
        if safe_dmg > 0.0 {
            let dealt = player::apply_damage_with_epf_cause(p, safe_dmg * scale, false, true, 0, "magic");
            if is_finite(dealt) && dealt > 0.0 {
                p.pending_hurt = true;
                p.pending_hurt_yaw = 0.0;
            }
        }
    }
}

fn apply_splash_potion(
    pmgr:             player::Manager&,
    cx:               f64,
    cy:               f64,
    cz:               f64,
    eff_id:           u8,
    eff_amp:          u8,
    eff_ticks:        i32,
    dmg:              f64,
    direct_target_id: i32,
) {
    apply_splash_potion_dim(pmgr, world::DIM_OVERWORLD, cx, cy, cz, eff_id, eff_amp, eff_ticks, dmg, direct_target_id);
}

fn apply_splash_potion_by_id_dim(
    pmgr:             player::Manager&,
    dim:              i32,
    cx:               f64,
    cy:               f64,
    cz:               f64,
    potion_id:        i16,
    is_lingering:     bool,
    direct_target_id: i32,
) {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz) { return; }
    if potion_id < 0 || potion_id >= container::POTION_REGISTRY_COUNT { return; }
    let slot = container::potion_slot_from_protocol_id(potion_id);
    let spec = container::potion_effect_spec(slot);
    if spec.count <= 0 { return; }
    let base_dur = container::potion_duration_scaled(spec.duration_ticks, spec.is_instant, is_lingering, false);
    let eid1 = player::effect_id_by_name(spec.effect1);
    let eid2 = if spec.count >= 2 { player::effect_id_by_name(spec.effect2) } else { player::EFFECT_NONE };
    let r2 = SPLASH_RADIUS * SPLASH_RADIUS;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { continue; }
        let half_h = if p.sneaking { PLAYER_SNEAK_HEIGHT * 0.5 } else { PLAYER_HEIGHT * 0.5 };
        let dx = p.x - cx;
        let dy = (p.y + half_h) - cy;
        let dz = p.z - cz;
        let d2 = dx * dx + dy * dy + dz * dz;
        if !is_finite(d2) || !(d2 <= r2) { continue; }
        let raw_scale = if direct_target_id >= 0 && p.entity_id == direct_target_id {
            1.0
        } else {
            1.0 - (sqrt(d2) / SPLASH_RADIUS)
        };
        if !is_finite(raw_scale) || !(raw_scale > 0.0) { continue; }
        let scale = if raw_scale > 1.0 { 1.0 } else { raw_scale };
        let inst_scale = if is_lingering { scale * 0.5 } else { scale };
        if eid1 != player::EFFECT_NONE {
            if spec.is_instant || eid1 == player::EFFECT_INSTANT_HEALTH || eid1 == player::EFFECT_INSTANT_DAMAGE {
                apply_splash_instant_effect(p, eid1, spec.amplifier1, inst_scale);
            } else {
                let scaled = (base_dur * scale) as i32;
                if scaled >= 20 {
                    let _ = player::apply_effect(p, eid1, spec.amplifier1, scaled);
                }
            }
        }
        if eid2 != player::EFFECT_NONE {
            if spec.is_instant || eid2 == player::EFFECT_INSTANT_HEALTH || eid2 == player::EFFECT_INSTANT_DAMAGE {
                apply_splash_instant_effect(p, eid2, spec.amplifier2, inst_scale);
            } else {
                let scaled = (base_dur * scale) as i32;
                if scaled >= 20 {
                    let _ = player::apply_effect(p, eid2, spec.amplifier2, scaled);
                }
            }
        }
    }
}

fn apply_splash_potion_by_id(
    pmgr:             player::Manager&,
    cx:               f64,
    cy:               f64,
    cz:               f64,
    potion_id:        i16,
    is_lingering:     bool,
    direct_target_id: i32,
) {
    apply_splash_potion_by_id_dim(pmgr, world::DIM_OVERWORLD, cx, cy, cz, potion_id, is_lingering, direct_target_id);
}

fn projectile_already_pierced(pr: const Projectile&, entity_id: i32) -> bool {
    for pid in pr.pierced_ids {
        if pid == entity_id { return true; }
    }
    return false;
}

fn projectile_record_pierce(pr: Projectile&, entity_id: i32) -> bool {
    if !projectile_already_pierced(pr, entity_id) && pr.pierced_ids.len < 8 {
        pr.pierced_ids.push(entity_id);
    }
    if pr.pierced_count < 255 {
        pr.pierced_count++;
    }
    // Cap effective pierce at 7 (8 total unique hits) matching `pierced_ids: i32[..8]`.
    let max_pierce: u8 = if pr.pierce_level > 7 { 7 } else { pr.pierce_level };
    return max_pierce > 0 && pr.pierced_count <= max_pierce && pr.pierced_ids.len < 8;
}

fn projectile_dim(pr: const Projectile&, pmgr: player::Manager&, mstore: mob::Store&, check_mobs: bool) -> i32 {
    if pr.dim != world::DIM_OVERWORLD {
        return pr.dim;
    }
    if pr.shooter_is_mob {
        if check_mobs {
            for mi in mstore.mobs.len {
                if mi >= mstore.mobs.len { break; }
                let m .= mstore.mobs[mi];
                if m.entity_id == pr.shooter { return m.dim; }
            }
        }
        return world::DIM_OVERWORLD;
    }
    for &p in pmgr.players {
        if p.entity_id == pr.shooter { return p.dim; }
    }
    return world::DIM_OVERWORLD;
}

// Appends a projectile hit while preserving the newest `PROJ_MAX_HITS` entries (never wipes all hits).
fn push_projectile_hit(s: ProjectileStore&, hit: ProjectileHit) {
    if s.hits.len >= PROJ_MAX_HITS {
        var i: i64 = 1;
        while i < s.hits.len {
            s.hits[i - 1] = s.hits[i];
            i++;
        }
        s.hits[s.hits.len - 1] = hit;
        return;
    }
    s.hits.push(hit);
}

fn fireball_explode_dim(
    w:           world::World&,
    dim:         i32,
    pmgr:        player::Manager&,
    mstore:      mob::Store&,
    x:           f64,
    y:           f64,
    z:           f64,
    blast_power: f32,
    check_mobs:  bool,
) {
    if !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(blast_power as f64) || !(blast_power > 0.0) {
        return;
    }
    let clamped: f32 = if blast_power > EXPLOSION_MAX_POWER { EXPLOSION_MAX_POWER } else { blast_power };
    apply_explosion_tnt_knockback_dim(g_primed_tnt, w, dim, -1, x, y, z, clamped);
    let res = explode_internal_dim(w, dim, pmgr, mstore, x, y, z, clamped, true, check_mobs);
    for tnt_hit in res.tnt_ignitions {
        let _ = spawn_primed_tnt_chain_dim(g_primed_tnt, w, dim, tnt_hit.x, tnt_hit.y, tnt_hit.z);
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

    for &pr in s.items {
        if !pr.alive { continue; }
        if !is_finite(pr.x) || !is_finite(pr.y) || !is_finite(pr.z)
            || !is_finite(pr.vx) || !is_finite(pr.vy) || !is_finite(pr.vz) {
            pr.alive = false;
            continue;
        }
        pr.age_ticks++;
        if pr.age_ticks > PROJ_MAX_AGE {
            pr.alive = false;
            continue;
        }

        // Resolve and latch dimension on the first simulation tick so later shooter
        // portal travel, respawn, disconnect, or despawn cannot pull projectiles across dims.
        let pr_dim = if pr.age_ticks == 1 {
            projectile_dim(pr, pmgr, mstore, check_mobs)
        } else {
            pr.dim
        };
        pr.dim = pr_dim;
        let d_min_y = combat_dim_min_y(pr_dim);
        let d_max_y = combat_dim_max_y(pr_dim);
        let d_min_yf = d_min_y as f64;
        let d_max_yf = (d_max_y as f64) + 1.0;
        let grav = gravity_for_kind(pr.kind);
        let sub_dx = pr.vx / PROJ_SUBSTEPS;
        let sub_dy = pr.vy / PROJ_SUBSTEPS;
        let sub_dz = pr.vz / PROJ_SUBSTEPS;

        var impacted = false;
        for _ in PROJ_SUBSTEPS {
            let nx = pr.x + sub_dx;
            let ny = pr.y + sub_dy;
            let nz = pr.z + sub_dz;

            // 1. Out-of-bounds & non-finite check (dimension-aware Y bounds)
            if !is_finite(nx) || !is_finite(ny) || !is_finite(nz)
                || ny < d_min_yf || ny > d_max_yf {
                pr.alive = false;
                impacted = true;
                break;
            }

            // 2. Solid block collision
            let bx = safe_floor_i32(nx);
            let by = safe_floor_i32(ny);
            let bz = safe_floor_i32(nz);
            let blk = if by >= d_min_y && by <= d_max_y {
                world::get_block_dim(w, pr_dim, bx, by, bz)
            } else {
                blocks::AIR
            };
            if blocks::is_solid(blk) {
                pr.x = nx;
                pr.y = ny;
                pr.z = nz;
                pr.alive = false;
                impacted = true;
                push_projectile_hit(s, ProjectileHit {
                    proj_id:     pr.id,
                    proj_kind:   pr.kind,
                    shooter_id:  pr.shooter,
                    target_kind: HitTargetKind.Block,
                    target_id:   -1,
                    x:           nx,
                    y:           ny,
                    z:           nz,
                    damage:      0.0,
                    dim:         pr_dim,
                });
                if pr.kind == PROJ_FIREBALL && is_finite(pr.blast_power as f64) && pr.blast_power > 0.0 {
                    fireball_explode_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, check_mobs);
                } else if pr.kind == PROJ_SPLASH_POTION {
                    if pr.potion_id >= 0 {
                        apply_splash_potion_by_id_dim(pmgr, pr_dim, nx, ny, nz, pr.potion_id, pr.is_lingering, -1);
                    } else {
                        apply_splash_potion_dim(pmgr, pr_dim, nx, ny, nz, pr.effect_id, pr.effect_amp, pr.effect_ticks, pr.damage, -1);
                    }
                }
                break;
            }

            // 3. Swept AABB Player collision
            var stopped_on_player = false;
            for &p in pmgr.players {
                if !p.online || !p.alive || p.gamemode == 3 || p.dim != pr_dim { continue; }
                if !pr.shooter_is_mob && p.entity_id == pr.shooter && pr.age_ticks < PROJ_SELF_HIT_TICKS { continue; }
                if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { continue; }
                if projectile_already_pierced(pr, p.entity_id) { continue; }
                let p_h = if p.sneaking { PLAYER_SNEAK_HEIGHT } else { PLAYER_HEIGHT };
                let hit = segment_hits_aabb(
                    pr.x, pr.y, pr.z, nx, ny, nz,
                    p.x, p.y + p_h * 0.5, p.z,
                    PLAYER_HALF_WIDTH, p_h * 0.5 + PLAYER_INFLATE_Y, PLAYER_HALF_WIDTH,
                );
                if hit {
                    let base_d = if is_finite(pr.damage) && pr.damage > 0.0 { pr.damage } else { 0.0 };
                    let crit_d = if pr.is_crit && is_finite(pr.crit_bonus) && pr.crit_bonus > 0.0 { pr.crit_bonus } else { 0.0 };
                    var eff_dmg = base_d + crit_d;
                    if !is_finite(eff_dmg) { eff_dmg = 0.0; }
                    if pr.kind == PROJ_SPLASH_POTION {
                        if pr.potion_id >= 0 {
                            apply_splash_potion_by_id_dim(pmgr, pr_dim, nx, ny, nz, pr.potion_id, pr.is_lingering, p.entity_id);
                        } else {
                            apply_splash_potion_dim(pmgr, pr_dim, nx, ny, nz, pr.effect_id, pr.effect_amp, pr.effect_ticks, eff_dmg, p.entity_id);
                        }
                    } else if p.gamemode != 1 {
                        // Vanilla Java 26.3: Piercing (>0) bypasses shields; axe-disabled shields cannot block.
                        let blockable = (pr.kind == PROJ_ARROW || pr.kind == PROJ_SPECTRAL_ARROW || pr.kind == PROJ_TRIDENT)
                            && pr.pierce_level == 0
                            && p.shield_disable_ticks <= 0;
                        let off_it = player::offhand_item(p);
                        let main_it = player::held_item(p);
                        let has_shield = (off_it.count > 0 && combat::is_shield_item(off_it.item_id))
                            || (main_it.count > 0 && combat::is_shield_item(main_it.item_id));
                        let rem, blocked = combat::apply_shield_block(eff_dmg, has_shield && blockable, p.sneaking);
                        if blocked {
                            eff_dmg = rem;
                            p.pending_shield_block = true;
                        } else {
                            let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                            let punch_h = if pr.punch_level > 0 { pr.punch_level * PUNCH_KB_PER_LEVEL } else { 0.0 };
                            let kb_h = BASE_PROJ_KB_HORIZ + punch_h;
                            let kb_y = if pr.punch_level > 0 { 0.4 + PUNCH_KB_UPWARD } else { 0.4 };
                            let has_dir = is_finite(hlen) && hlen > 0.001;
                            let kbx = if has_dir { (pr.vx / hlen) * kb_h } else { 0.0 };
                            let kbz = if has_dir { (pr.vz / hlen) * kb_h } else { 0.0 };
                            if eff_dmg > 0.0 {
                                let dealt = player::apply_damage_with_epf_cause(p, eff_dmg, false, false, p.projectile_protection_epf, "projectile");
                                if is_finite(dealt) && dealt > 0.0 {
                                    p.pending_hurt = true;
                                    p.pending_hurt_yaw = 0.0;
                                    if has_dir && is_finite(kbx) && is_finite(kbz) {
                                        if p.pending_kb {
                                            p.pending_kb_x = (if is_finite(p.pending_kb_x) { p.pending_kb_x } else { 0.0 }) + kbx;
                                            p.pending_kb_y = (if is_finite(p.pending_kb_y) { p.pending_kb_y } else { 0.0 }) + kb_y;
                                            p.pending_kb_z = (if is_finite(p.pending_kb_z) { p.pending_kb_z } else { 0.0 }) + kbz;
                                        } else {
                                            p.pending_kb = true;
                                            p.pending_kb_x = kbx;
                                            p.pending_kb_y = kb_y;
                                            p.pending_kb_z = kbz;
                                        }
                                    }
                                }
                            }
                            if pr.kind == PROJ_SPECTRAL_ARROW {
                                let _ = player::apply_effect(p, player::EFFECT_GLOWING, 0, 200);
                            }
                            if pr.effect_id != player::EFFECT_NONE {
                                let _ = player::apply_effect(p, pr.effect_id, pr.effect_amp, pr.effect_ticks);
                            }
                            if pr.potion_id >= 0 {
                                let _ = player::apply_potion_effects(p, pr.potion_id, false, true);
                            }
                            if pr.flame || pr.kind == PROJ_FIREBALL {
                                if !player::has_effect(p, player::EFFECT_FIRE_RESISTANCE) {
                                    if p.fire_ticks < FLAME_BURN_TICKS {
                                        p.fire_ticks = FLAME_BURN_TICKS;
                                    }
                                    p.on_fire = true;
                                }
                            }
                            if pr.kind == PROJ_FIREBALL && is_finite(pr.blast_power as f64) && pr.blast_power > 0.0 {
                                fireball_explode_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, check_mobs);
                            }
                            // Knockback impulse along projectile travel direction
                            if has_dir && is_finite(kbx) && is_finite(kbz) {
                                let push_y = if pr.punch_level > 0 { PUNCH_KB_UPWARD } else { 0.1 };
                                p.push_vx = (if is_finite(p.push_vx) { p.push_vx } else { 0.0 }) + kbx;
                                p.push_vy = (if is_finite(p.push_vy) { p.push_vy } else { 0.0 }) + push_y;
                                p.push_vz = (if is_finite(p.push_vz) { p.push_vz } else { 0.0 }) + kbz;
                            }
                        }
                    } else {
                        eff_dmg = 0.0;
                    }
                    entity_hits++;
                    push_projectile_hit(s, ProjectileHit {
                        proj_id:     pr.id,
                        proj_kind:   pr.kind,
                        shooter_id:  pr.shooter,
                        target_kind: HitTargetKind.Player,
                        target_id:   p.entity_id,
                        x:           nx,
                        y:           ny,
                        z:           nz,
                        damage:      eff_dmg,
                        dim:         pr_dim,
                    });
                    let keep_piercing = (pr.kind == PROJ_ARROW || pr.kind == PROJ_SPECTRAL_ARROW)
                        && projectile_record_pierce(pr, p.entity_id);
                    if !keep_piercing {
                        pr.x = nx;
                        pr.y = ny;
                        pr.z = nz;
                        pr.alive = false;
                        impacted = true;
                        stopped_on_player = true;
                        break;
                    }
                }
            }
            if stopped_on_player { break; }

            // 4. Swept AABB Mob collision (when tick_projectiles_full is used)
            if check_mobs {
                var stopped_on_mob = false;
                for mi in mstore.mobs.len {
                    if mi >= mstore.mobs.len { break; }
                    let m .= mstore.mobs[mi];
                    if !m.alive || m.dim != pr_dim { continue; }
                    if pr.shooter_is_mob && m.entity_id == pr.shooter && pr.age_ticks < PROJ_SELF_HIT_TICKS { continue; }
                    if projectile_already_pierced(pr, m.entity_id) { continue; }
                    let def = mob::def_by_id(m.species);
                    let mw, mh = mob::mob_hitbox_size(m, def);
                    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z)
                        || !is_finite(mw) || !is_finite(mh) {
                        continue;
                    }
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
                        let kb_h = BASE_PROJ_KB_HORIZ
                            + (if pr.punch_level > 0 { pr.punch_level * PUNCH_KB_PER_LEVEL } else { 0.0 });
                        if is_finite(hlen) && hlen > 0.001 {
                            let ckx = (pr.vx / hlen) * kb_h;
                            let ckz = (pr.vz / hlen) * kb_h;
                            if is_finite(ckx) && is_finite(ckz) {
                                kb_x = ckx;
                                kb_z = ckz;
                            }
                        }
                        let base_d = if is_finite(pr.damage) && pr.damage > 0.0 { pr.damage } else { 0.0 };
                        let crit_d = if pr.is_crit && is_finite(pr.crit_bonus) && pr.crit_bonus > 0.0 { pr.crit_bonus } else { 0.0 };
                        var dmg = base_d + crit_d;
                        if !is_finite(dmg) { dmg = 0.0; }
                        // Vanilla: snowballs deal 3.0 damage to Blazes!
                        if pr.kind == PROJ_SNOWBALL && m.species == mob::MOB_BLAZE {
                            dmg = 3.0;
                        }
                        if pr.kind == PROJ_SPLASH_POTION {
                            if pr.potion_id >= 0 {
                                apply_splash_potion_by_id_dim(pmgr, pr_dim, nx, ny, nz, pr.potion_id, pr.is_lingering, -1);
                            } else {
                                apply_splash_potion_dim(pmgr, pr_dim, nx, ny, nz, pr.effect_id, pr.effect_amp, pr.effect_ticks, dmg, -1);
                            }
                            if dmg > 0.0 {
                                let _, _, _ = mob::damage_mob_by_attacker(mstore, mi, pr.shooter, dmg as f32, 0.0, 0.0);
                            }
                        } else {
                            let _, _, _ = mob::damage_mob_by_attacker(mstore, mi, pr.shooter, dmg as f32, kb_x, kb_z);
                            if (pr.flame || pr.kind == PROJ_FIREBALL) && !def.fire_immune {
                                if mi < mstore.mobs.len && mstore.mobs[mi].entity_id == mob_eid && mstore.mobs[mi].alive {
                                    if mstore.mobs[mi].fire_ticks < FLAME_BURN_TICKS {
                                        mstore.mobs[mi].fire_ticks = FLAME_BURN_TICKS;
                                    }
                                }
                            }
                        }
                        if pr.kind == PROJ_FIREBALL && is_finite(pr.blast_power as f64) && pr.blast_power > 0.0 {
                            fireball_explode_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, check_mobs);
                        }
                        entity_hits++;
                        push_projectile_hit(s, ProjectileHit {
                            proj_id:     pr.id,
                            proj_kind:   pr.kind,
                            shooter_id:  pr.shooter,
                            target_kind: HitTargetKind.Mob,
                            target_id:   mob_eid,
                            x:           nx,
                            y:           ny,
                            z:           nz,
                            damage:      dmg,
                            dim:         pr_dim,
                        });
                        let keep_piercing = (pr.kind == PROJ_ARROW || pr.kind == PROJ_SPECTRAL_ARROW)
                            && projectile_record_pierce(pr, mob_eid);
                        if !keep_piercing {
                            pr.x = nx;
                            pr.y = ny;
                            pr.z = nz;
                            pr.alive = false;
                            impacted = true;
                            stopped_on_mob = true;
                            break;
                        }
                    }
                }
                if stopped_on_mob { break; }
            }

            pr.x = nx;
            pr.y = ny;
            pr.z = nz;
        }

        if !impacted {
            // Vanilla Java 26.3 order: scale all 3 axes by air/water drag, THEN apply gravity.
            let wy = safe_floor_i32(pr.y);
            let in_water = wy >= d_min_y && wy <= d_max_y
                && world::get_block_dim(w, pr_dim, safe_floor_i32(pr.x), wy, safe_floor_i32(pr.z)) == blocks::WATER;
            let drag = if in_water { water_drag_for_kind(pr.kind) } else { drag_for_kind(pr.kind) };
            pr.vx *= drag;
            pr.vy *= drag;
            pr.vz *= drag;
            pr.vy -= grav;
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

// Vanilla Java 26.3 bow launch speed: power * 3.0 blocks/tick (0.0 if power < 0.1).
fn bow_launch_speed(charge_ticks: i32) -> f64 {
    let p = bow_power_for_ticks(charge_ticks);
    if p < BOW_MIN_POWER { return 0.0; }
    return p * BOW_MAX_SPEED;
}

// Vanilla Java 26.3 arrow base damage with Power enchantment:
// base = 2.0; if power > 0 -> 2.0 + power * 0.5 + 0.5 (Power I=3.0, Power V=5.0).
fn arrow_base_damage(power_level: i32) -> f64 {
    if power_level <= 0 { return ARROW_BASE_DAMAGE; }
    return ARROW_BASE_DAMAGE + power_level * 0.5 + 0.5;
}

fn arrow_base_int_damage(base_damage: f64, speed: f64) -> i32 {
    if !is_finite(base_damage) || !is_finite(speed)
        || !(base_damage > 0.0) || !(speed > 0.0) {
        return 0;
    }
    let prod = speed * base_damage;
    if !is_finite(prod) || prod >= ARROW_MAX_INT_DMG {
        return ARROW_MAX_INT_DMG as i32;
    }
    let c = ceil(prod);
    if !is_finite(c) || !(c > 0.0) { return 0; }
    if c >= ARROW_MAX_INT_DMG { return ARROW_MAX_INT_DMG as i32; }
    return c as i32;
}

// Vanilla Java 26.3 arrow impact damage bounds [min_dmg, max_dmg] for a given base_damage and speed.
// Base int = ceil(max(0.0, speed * base_damage)); crit adds random.nextInt(base_int / 2 + 2) -> [0, base_int/2 + 1].
fn arrow_crit_damage_bounds(base_damage: f64, speed: f64) -> i32, i32 {
    let lo = arrow_base_int_damage(base_damage, speed);
    let hi = lo + (lo / 2) + 1;
    return lo, hi;
}

// Deterministic vanilla Java 26.3 arrow impact damage with explicit crit_roll in [0, base/2 + 1].
fn arrow_impact_damage(base_damage: f64, speed: f64, is_crit: bool, crit_roll: i32) -> f64 {
    var dmg = arrow_base_int_damage(base_damage, speed);
    if is_crit {
        let max_bonus = (dmg / 2) + 1;
        let bonus = if crit_roll < 0 { 0 } else if crit_roll > max_bonus { max_bonus } else { crit_roll };
        dmg += bonus;
    }
    return dmg;
}

// RNG-driven vanilla Java 26.3 arrow impact damage: crit adds r.rand_int(dmg / 2 + 2).
fn arrow_impact_damage_rng(base_damage: f64, speed: f64, is_crit: bool, r: rng&) -> f64 {
    var dmg = arrow_base_int_damage(base_damage, speed);
    if is_crit {
        let span = (dmg / 2) + 2;
        dmg += r.rand_int(span) as i32;
    }
    return dmg;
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
