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
    let r2 = SPLASH_RADIUS * SPLASH_RADIUS;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        let dx = p.x - cx;
        let dy = (p.y + 0.9) - cy;
        let dz = p.z - cz;
        let d2 = dx * dx + dy * dy + dz * dz;
        if d2 > r2 { continue; }
        let scale = if direct_target_id >= 0 && p.entity_id == direct_target_id {
            1.0
        } else {
            1.0 - (sqrt(d2) / SPLASH_RADIUS)
        };
        if eff_id != player::EFFECT_NONE {
            let scaled_ticks = if eff_ticks > 0 { (eff_ticks * scale) as i32 } else { 1 };
            if eff_ticks <= 1 || scaled_ticks >= 20 {
                let _ = player::apply_effect(p, eff_id, eff_amp, if scaled_ticks > 0 { scaled_ticks } else { 1 });
            }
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
        let dx = p.x - cx;
        let dy = (p.y + 0.9) - cy;
        let dz = p.z - cz;
        let d2 = dx * dx + dy * dy + dz * dz;
        if d2 > r2 { continue; }
        let scale = if direct_target_id >= 0 && p.entity_id == direct_target_id {
            1.0
        } else {
            1.0 - (sqrt(d2) / SPLASH_RADIUS)
        };
        if eid1 != player::EFFECT_NONE {
            let scaled = if spec.is_instant { 1 } else { (base_dur * scale) as i32 };
            if spec.is_instant || scaled >= 20 {
                let _ = player::apply_effect(p, eid1, spec.amplifier1, if scaled > 0 { scaled } else { 1 });
            }
        }
        if eid2 != player::EFFECT_NONE {
            let scaled = if spec.is_instant { 1 } else { (base_dur * scale) as i32 };
            if spec.is_instant || scaled >= 20 {
                let _ = player::apply_effect(p, eid2, spec.amplifier2, if scaled > 0 { scaled } else { 1 });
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
    if pr.pierced_ids.len < 8 {
        pr.pierced_ids.push(entity_id);
    }
    pr.pierced_count++;
    return pr.pierce_level > 0 && pr.pierced_count <= pr.pierce_level;
}

// Side-table tracking explicit non-Overworld dimensions per Projectile.id for legacy ID-only
// callers (`set_projectile_dim`); authoritative dimension is also stored/latched in `pr.dim`.
struct ProjDimEntry {
    id:  i32,
    dim: i32,
}

var g_proj_dims: ProjDimEntry[>..] = [];

fn clear_projectile_dim(proj_id: i32) {
    var i: i64 = 0;
    while i < g_proj_dims.len {
        if g_proj_dims[i].id == proj_id {
            let last = g_proj_dims.len - 1;
            if i != last {
                g_proj_dims[i] = g_proj_dims[last];
            }
            let _ = g_proj_dims.pop();
            return;
        }
        i++;
    }
}

fn set_projectile_dim(proj_id: i32, dim: i32) {
    if dim == world::DIM_OVERWORLD {
        clear_projectile_dim(proj_id);
        return;
    }
    for &e in g_proj_dims {
        if e.id == proj_id {
            e.dim = dim;
            return;
        }
    }
    g_proj_dims.push(ProjDimEntry { id: proj_id, dim: dim });
}

fn projectile_side_dim(proj_id: i32, fallback_dim: i32) -> i32 {
    for e in g_proj_dims {
        if e.id == proj_id { return e.dim; }
    }
    return fallback_dim;
}

fn projectile_dim(pr: const Projectile&, pmgr: player::Manager&, mstore: mob::Store&, check_mobs: bool) -> i32 {
    for e in g_proj_dims {
        if e.id == pr.id { return e.dim; }
    }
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
            clear_projectile_dim(pr.id);
            continue;
        }

        // Resolve and latch dimension on the first simulation tick so later shooter
        // portal travel, respawn, disconnect, or despawn cannot pull projectiles across dims.
        let pr_dim = if pr.age_ticks == 1 {
            projectile_dim(pr, pmgr, mstore, check_mobs)
        } else {
            projectile_side_dim(pr.id, pr.dim)
        };
        pr.dim = pr_dim;
        let grav = gravity_for_kind(pr.kind);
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
            let blk = world::get_block_dim(w, pr_dim, floor(nx) as i32, floor(ny) as i32, floor(nz) as i32);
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
                    dim:         pr_dim,
                });
                if pr.kind == PROJ_FIREBALL && pr.blast_power > 0.0 {
                    let _ = explode_internal_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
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
                if !p.online || !p.alive || p.gamemode == 3 || p.dim != pr_dim || p.entity_id == pr.shooter { continue; }
                if projectile_already_pierced(pr, p.entity_id) { continue; }
                let hit = segment_hits_aabb(
                    pr.x, pr.y, pr.z, nx, ny, nz,
                    p.x, p.y + 0.9, p.z,
                    PLAYER_HALF_WIDTH, PLAYER_HEIGHT * 0.5 + PLAYER_INFLATE_Y, PLAYER_HALF_WIDTH,
                );
                if hit {
                    var eff_dmg = pr.damage + (if pr.is_crit { pr.crit_bonus } else { 0.0 });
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
                            && p.shield_disable_ticks == 0;
                        let has_shield = combat::is_shield_item(player::offhand_item(p).item_id)
                            || combat::is_shield_item(player::held_item(p).item_id);
                        let rem, blocked = combat::apply_shield_block(eff_dmg, has_shield && blockable, p.sneaking);
                        if blocked {
                            eff_dmg = rem;
                            p.pending_shield_block = true;
                        } else {
                            let hlen = sqrt(pr.vx * pr.vx + pr.vz * pr.vz);
                            let punch_h = if pr.punch_level > 0 { pr.punch_level * PUNCH_KB_PER_LEVEL } else { 0.0 };
                            let kb_h = BASE_PROJ_KB_HORIZ + punch_h;
                            let kb_y = if pr.punch_level > 0 { 0.4 + PUNCH_KB_UPWARD } else { 0.4 };
                            if eff_dmg > 0.0 {
                                player::record_damage_cause(p, "projectile", "");
                                let dealt = player::apply_damage_with_epf(p, eff_dmg, false, false, p.projectile_protection_epf);
                                if dealt > 0.0 {
                                    p.pending_hurt = true;
                                    p.pending_hurt_yaw = 0.0;
                                    if hlen > 0.001 {
                                        p.pending_kb = true;
                                        p.pending_kb_x = (pr.vx / hlen) * kb_h;
                                        p.pending_kb_y = kb_y;
                                        p.pending_kb_z = (pr.vz / hlen) * kb_h;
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
                                    p.fire_ticks = FLAME_BURN_TICKS;
                                    p.on_fire = true;
                                }
                            }
                            if pr.kind == PROJ_FIREBALL && pr.blast_power > 0.0 {
                                let _ = explode_internal_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
                            }
                            // Knockback impulse along projectile travel direction
                            if hlen > 0.001 {
                                p.push_vx += (pr.vx / hlen) * kb_h;
                                p.push_vy += if pr.punch_level > 0 { PUNCH_KB_UPWARD } else { 0.1 };
                                p.push_vz += (pr.vz / hlen) * kb_h;
                            }
                        }
                    } else {
                        eff_dmg = 0.0;
                    }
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
                    if !m.alive || m.dim != pr_dim || m.entity_id == pr.shooter { continue; }
                    if projectile_already_pierced(pr, m.entity_id) { continue; }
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
                        let kb_h = BASE_PROJ_KB_HORIZ
                            + (if pr.punch_level > 0 { pr.punch_level * PUNCH_KB_PER_LEVEL } else { 0.0 });
                        if hlen > 0.001 {
                            kb_x = (pr.vx / hlen) * kb_h;
                            kb_z = (pr.vz / hlen) * kb_h;
                        }
                        var dmg = pr.damage + (if pr.is_crit { pr.crit_bonus } else { 0.0 });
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
                        }
                        let _, _, _ = mob::damage_mob_by_attacker(mstore, mi, pr.shooter, dmg as f32, kb_x, kb_z);
                        if pr.kind == PROJ_FIREBALL && pr.blast_power > 0.0 {
                            let _ = explode_internal_dim(w, pr_dim, pmgr, mstore, nx, ny, nz, pr.blast_power, true, check_mobs);
                        }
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
            let in_water = world::get_block_dim(w, pr_dim, floor(pr.x) as i32, floor(pr.y) as i32, floor(pr.z) as i32) == blocks::WATER;
            let drag = if in_water { water_drag_for_kind(pr.kind) } else { drag_for_kind(pr.kind) };
            pr.vx *= drag;
            pr.vy *= drag;
            pr.vz *= drag;
            pr.vy -= grav;
        }
        if !pr.alive {
            clear_projectile_dim(pr.id);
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

// Vanilla Java 26.3 arrow impact damage bounds [min_dmg, max_dmg] for a given base_damage and speed.
// Base int = ceil(max(0.0, speed * base_damage)); crit adds random.nextInt(base_int / 2 + 2) -> [0, base_int/2 + 1].
fn arrow_crit_damage_bounds(base_damage: f64, speed: f64) -> i32, i32 {
    let raw = if speed * base_damage > 0.0 { speed * base_damage } else { 0.0 };
    let lo = ceil(raw) as i32;
    let hi = lo + (lo / 2) + 1;
    return lo, hi;
}

// Deterministic vanilla Java 26.3 arrow impact damage with explicit crit_roll in [0, base/2 + 1].
fn arrow_impact_damage(base_damage: f64, speed: f64, is_crit: bool, crit_roll: i32) -> f64 {
    let raw = if speed * base_damage > 0.0 { speed * base_damage } else { 0.0 };
    var dmg = ceil(raw) as i32;
    if is_crit {
        let max_bonus = (dmg / 2) + 1;
        let bonus = if crit_roll < 0 { 0 } else if crit_roll > max_bonus { max_bonus } else { crit_roll };
        dmg += bonus;
    }
    return dmg;
}

// RNG-driven vanilla Java 26.3 arrow impact damage: crit adds r.rand_int(dmg / 2 + 2).
fn arrow_impact_damage_rng(base_damage: f64, speed: f64, is_crit: bool, r: rng&) -> f64 {
    let raw = if speed * base_damage > 0.0 { speed * base_damage } else { 0.0 };
    var dmg = ceil(raw) as i32;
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
