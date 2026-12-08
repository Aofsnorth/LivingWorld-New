// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
//
// Invariants:
// - Per-tick vitals and motion updates (`tick_player_motion`, `tick_elytra_motion`) are no-ops
//   for offline or dead players and drive mechanics from server `mechanics.mode`, never edition.
// - Elytra glide requires alive, airborne, non-swimming, non-spectator, non-levitating state
//   with chestplate durability < 431 (1 durability remaining out of 432).
namespace player;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.effects;
import entity.player.vitals_combat;
import entity.player.vitals_damage;

import entity.player.vitals_spawn;
import entity.player.vitals_env;

fn block_slipperiness(id: u16) -> f32 {
    if id == blocks::ICE { return 0.98; }
    if blocks::is_air_like(id) { return 0.6; }
    let name = blocks::props(id).name;
    if name == "minecraft:packed_ice" || name == "minecraft:frosted_ice" { return 0.98; }
    if name == "minecraft:blue_ice" { return 0.989; }
    if name == "minecraft:slime_block" { return 0.8; }
    return 0.6;
}

fn is_climbable_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    let name = blocks::props(id).name;
    return name == "minecraft:ladder"
        || name == "minecraft:vine"
        || name == "minecraft:scaffolding"
        || name == "minecraft:weeping_vines"
        || name == "minecraft:weeping_vines_plant"
        || name == "minecraft:twisting_vines"
        || name == "minecraft:twisting_vines_plant"
        || name == "minecraft:cave_vines"
        || name == "minecraft:cave_vines_plant";
}

fn is_wearing_usable_elytra(p: Player&) -> bool {
    let chest = p.inventory[SLOT_CHESTPLATE];
    if item::is_empty(chest) { return false; }
    let pr = item::props(chest.item_id);
    if pr.name != "minecraft:elytra" { return false; }
    // Elytra breaks at durability 1 remaining (432 max durability -> 431 damage).
    if chest.durability >= 431 {
        return false;
    }
    return true;
}

fn can_start_elytra_glide(p: Player&, w: world::World&) -> bool {
    if !p.alive || p.on_ground || p.flying || p.swimming || p.gamemode == 3 {
        return false;
    }
    if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { return false; }
    if has_effect(p, EFFECT_LEVITATION) { return false; }
    if !is_wearing_usable_elytra(p) { return false; }
    if is_player_in_water_dim(w, p.dim, p.x, p.y, p.z) { return false; }
    return true;
}

// Vanilla Java 26.3 Elytra fall-flying velocity step (LivingEntity.updateFallFlyingMovement).
fn tick_elytra_motion(p: Player&) {
    if !is_finite(p.motion_x) { p.motion_x = 0.0; }
    if !is_finite(p.motion_y) { p.motion_y = 0.0; }
    if !is_finite(p.motion_z) { p.motion_z = 0.0; }
    let pitch_deg: f64 = if is_finite(p.pitch) { p.pitch } else { 0.0 };
    let yaw_deg:   f64 = if is_finite(p.yaw) { p.yaw } else { 0.0 };
    let pitch_rad = pitch_deg * 3.141592653589793 / 180.0;
    let yaw_rad = yaw_deg * 3.141592653589793 / 180.0;
    let look_x = -sin(yaw_rad) * cos(pitch_rad);
    let look_y = -sin(pitch_rad);
    let look_z = cos(yaw_rad) * cos(pitch_rad);
    let horiz_look = sqrt(look_x * look_x + look_z * look_z);
    let horiz_vel = sqrt(p.motion_x * p.motion_x + p.motion_z * p.motion_z);
    let cos_p = cos(pitch_rad);
    let cos_p2 = cos_p * cos_p;
    let gravity: f64 = if has_effect(p, EFFECT_SLOW_FALLING) && p.motion_y <= 0.0 { 0.01 } else { 0.08 };

    var vx = p.motion_x;
    var vy = p.motion_y + gravity * (-1.0 + cos_p2 * 0.75);
    var vz = p.motion_z;

    if vy < 0.0 && horiz_look > 0.0 {
        let lift = vy * -0.1 * cos_p2;
        vx += look_x * lift / horiz_look;
        vy += lift;
        vz += look_z * lift / horiz_look;
    }
    if pitch_rad < 0.0 && horiz_look > 0.0 {
        let dive = horiz_vel * (-sin(pitch_rad)) * 0.04;
        vx += -look_x * dive / horiz_look;
        vy += dive * 3.2;
        vz += -look_z * dive / horiz_look;
    }
    if horiz_look > 0.0 {
        vx += (look_x / horiz_look * horiz_vel - vx) * 0.1;
        vz += (look_z / horiz_look * horiz_vel - vz) * 0.1;
    }

    let nx = vx * 0.99;
    let ny = vy * 0.98;
    let nz = vz * 0.99;
    p.motion_x = if is_finite(nx) { nx } else { 0.0 };
    p.motion_y = if is_finite(ny) { ny } else { 0.0 };
    p.motion_z = if is_finite(nz) { nz } else { 0.0 };
    if p.motion_y > -0.5 { p.fall_distance = 0.0; }
}

// Effective horizontal move speed factor for sneaking (0.3x) and sprinting (1.3x).
fn effective_move_speed_factor(p: Player&) -> f64 {
    var factor = movement_speed_multiplier(p);
    if !is_finite(factor) || factor < 0.0 { return 0.0; }
    let can_sprint_hunger = (p.gamemode != 0 && p.gamemode != 2) || hunger::can_sprint(p.hunger_state);
    if p.sneaking {
        factor *= 0.3;
    } else if p.sprinting && can_sprint_hunger && !has_effect(p, EFFECT_BLINDNESS) {
        factor *= 1.3;
    }
    return factor;
}

// Tick authoritative Java 26.3 player deltaMovement & T+1 motion_dirty tracking.
fn tick_player_motion(p: Player&, w: world::World&) {
    if !p.online || !p.alive { return; }
    if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { return; }
    if !is_finite(p.motion_x) { p.motion_x = 0.0; }
    if !is_finite(p.motion_y) { p.motion_y = 0.0; }
    if !is_finite(p.motion_z) { p.motion_z = 0.0; }
    let prev_x = p.motion_x;
    let prev_y = p.motion_y;
    let prev_z = p.motion_z;

    let bx = floor(p.x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(p.z) as i32;
    let feet_id = world::get_block_or_air_dim(w, p.dim, bx, by, bz);
    let body_y = floor(p.y + player_pose_height(p) * 0.5) as i32;
    let body_id = if body_y == by { feet_id } else { world::get_block_or_air_dim(w, p.dim, bx, body_y, bz) };
    let eye_y = floor(p.y + player_eye_height(p)) as i32;
    let eye_id = if eye_y == body_y {
        body_id
    } else if eye_y == by {
        feet_id
    } else {
        world::get_block_or_air_dim(w, p.dim, bx, eye_y, bz)
    };

    if p.elytra_flying {
        if p.on_ground || p.flying || p.gamemode == 3 || has_effect(p, EFFECT_LEVITATION) || is_player_in_water_dim(w, p.dim, p.x, p.y, p.z) || !is_wearing_usable_elytra(p) {
            p.elytra_flying = false;
            p.meta_dirty = true;
        } else {
            tick_elytra_motion(p);
            if p.motion_x != prev_x || p.motion_y != prev_y || p.motion_z != prev_z {
                p.motion_dirty = true;
            }
            return;
        }
    }

    let in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);
    let in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || blocks::is_water(eye_id);

    if in_lava {
        p.climbing = false;
        p.motion_x *= 0.5;
        p.motion_z *= 0.5;
        p.motion_y = -0.02;
    } else if in_water {
        p.climbing = false;
        let drag: f64 = if p.sprinting || p.swimming { 0.9 } else { 0.8 };
        p.motion_x *= drag;
        p.motion_z *= drag;
        p.motion_y = -0.005;
    } else if is_climbable_block(feet_id) {
        p.climbing = true;
        p.fall_distance = 0.0;
        if p.motion_x < -0.15 { p.motion_x = -0.15; }
        if p.motion_x > 0.15 { p.motion_x = 0.15; }
        if p.motion_z < -0.15 { p.motion_z = -0.15; }
        if p.motion_z > 0.15 { p.motion_z = 0.15; }
        if p.sneaking && blocks::props(feet_id).name != "minecraft:scaffolding" {
            if p.motion_y < 0.0 { p.motion_y = 0.0; }
        } else if p.motion_y < -0.15 {
            p.motion_y = -0.15;
        }
    } else {
        p.climbing = false;
        let drag_f32: f32 = 0.98;
        let drag:     f64 = drag_f32;
        let gravity:  f64 = if has_effect(p, EFFECT_SLOW_FALLING) && p.motion_y <= 0.0 { 0.01 } else { 0.08 };
        if p.on_ground {
            let under_id = world::get_block_or_air_dim(w, p.dim, bx, floor(p.y - 0.500001) as i32, bz);
            let slip: f64 = block_slipperiness(under_id);
            let hdrag = slip * 0.91;
            p.motion_x *= hdrag;
            p.motion_z *= hdrag;
            p.motion_y = -gravity * drag;
        } else {
            p.motion_x *= 0.91;
            p.motion_z *= 0.91;
            p.motion_y = (p.motion_y - gravity) * drag;
        }
    }

    if !is_finite(p.motion_x) || abs(p.motion_x) < 0.003 { p.motion_x = 0.0; }
    if !is_finite(p.motion_y) { p.motion_y = 0.0; }
    if !is_finite(p.motion_z) || abs(p.motion_z) < 0.003 { p.motion_z = 0.0; }
    if p.motion_x != prev_x || p.motion_y != prev_y || p.motion_z != prev_z {
        p.motion_dirty = true;
    }
}

fn tick_environment(mgr: Manager&, w: world::World&) -> i32 {
    var affected: i32 = 0;
    for &p in mgr.players {
        let res = tick_player_environment(p, w);
        if res.meta_changed || res.damage > 0.0 || res.died {
            affected++;
        }
    }
    return affected;
}

fn tick_all(mgr: Manager&, difficulty: i32) {
    tick_all_with_rules(mgr, difficulty, true);
}

// --- PL5: Player Action Exhaustion Helpers (Survival & Adventure) ---

fn exhaust_player_move(p: Player&, dist: f32) {
    if !p.online || !p.alive || p.flying { return; }
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    if !is_finite(dist) || dist <= 0.0 { return; }
    hunger::exhaust_move(p.hunger_state, dist, p.sprinting, p.swimming);
}

fn exhaust_player_jump(p: Player&) {
    if !p.online || !p.alive || p.flying { return; }
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_jump(p.hunger_state, p.sprinting);
}

fn exhaust_player_attack(p: Player&) {
    if !p.online || !p.alive { return; }
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_attack(p.hunger_state);
}

fn exhaust_player_break_block(p: Player&) {
    if !p.online || !p.alive { return; }
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_break_block(p.hunger_state);
}

fn tick_all_with_rules(mgr: Manager&, difficulty: i32, natural_regeneration: bool) {
    mgr.tick_count++;
    let diff:         i32 = if difficulty < 0 { 0 } else if difficulty > 3 { 3 } else { difficulty };
    let starve_floor: f32 = if diff == 1 { 10.0 } else if diff == 2 { 1.0 } else { 0.0 };
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if !is_finite(p.max_health) || p.max_health <= 0.0 { p.max_health = 20.0; }
        if !is_finite(p.health) {
            p.health = p.max_health;
            p.meta_dirty = true;
        } else if p.health > p.max_health {
            p.health = p.max_health;
            p.meta_dirty = true;
        }
        if !is_finite(p.absorption) || p.absorption < 0.0 { p.absorption = 0.0; }
        if p.hunger_state.food < 0 {
            p.hunger_state.food = 0;
        } else if p.hunger_state.food > 20 {
            p.hunger_state.food = 20;
        }
        let max_sat = p.hunger_state.food as f32;
        if !is_finite(p.hunger_state.saturation) || p.hunger_state.saturation < 0.0 {
            p.hunger_state.saturation = 0.0;
        } else if p.hunger_state.saturation > max_sat {
            p.hunger_state.saturation = max_sat;
        }
        if !is_finite(p.hunger_state.exhaustion) || p.hunger_state.exhaustion < 0.0 {
            p.hunger_state.exhaustion = 0.0;
        } else if p.hunger_state.exhaustion > 40.0 {
            p.hunger_state.exhaustion = 40.0;
        }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }
        if p.hurt_time > 0 { p.hurt_time--; }
        if p.kb_grace_ticks > 0 { p.kb_grace_ticks--; }
        if p.shield_disable_ticks > 0 { p.shield_disable_ticks--; }
        if p.gamemode != 3 && p.attack_ticks < 1000 { p.attack_ticks++; }
        if p.sleeping {
            if p.dim != world::DIM_OVERWORLD {
                wake_up(p);
            } else {
                if p.sleep_ticks < MAX_SLEEP_TICKS {
                    p.sleep_ticks++;
                } else if p.sleep_ticks > MAX_SLEEP_TICKS {
                    p.sleep_ticks = MAX_SLEEP_TICKS;
                }
                p.time_since_rest = 0;
            }
        } else if p.time_since_rest < 2147483647 {
            p.time_since_rest++;
        }

        let can_hunger = p.gamemode == 0 || p.gamemode == 2;
        var any_expired = false;
        for &eff in p.effects {
            if !eff.infinite && eff.duration_ticks <= 0 {
                any_expired = true;
                continue;
            }
            let amp:   i32 = eff.amplifier;
            let shift: i32 = if amp > 5 { 5 } else { amp };
            if eff.effect_id == EFFECT_REGEN {
                var iv = 50 >> shift;
                if iv < 1 { iv = 1; }
                let due = if eff.infinite { (mgr.tick_count % (iv as u64)) == 0 } else { (eff.duration_ticks % iv) == 0 };
                if due && p.health > 0.0 && p.health < p.max_health {
                    p.health += 1.0;
                    if p.health > p.max_health { p.health = p.max_health; }
                    p.last_damage_absorbed_only = false;
                    p.meta_dirty = true;
                }
            } else if eff.effect_id == EFFECT_POISON {
                var iv = 25 >> shift;
                if iv < 1 { iv = 1; }
                let due = if eff.infinite { (mgr.tick_count % (iv as u64)) == 0 } else { (eff.duration_ticks % iv) == 0 };
                if due && p.health > 1.0 && p.gamemode != 1 && p.gamemode != 3
                    && p.invuln_ticks <= 0 {
                    let pdmg = combat::after_protection(
                        combat::after_resistance(1.0, resistance_level(p)),
                        p.protection_epf,
                    ) as f32;
                    if pdmg > 0.0 {
                        if p.absorption > 0.0 {
                            let _ = apply_absorbed_health_loss(p, pdmg);
                            if p.health < 1.0 { p.health = 1.0; }
                        } else {
                            p.health -= pdmg;
                            if p.health < 1.0 { p.health = 1.0; }
                            p.last_damage_absorbed_only = false;
                        }
                        p.meta_dirty = true;
                        last_hurt_set(p.entity_id, 1.0);
                        p.invuln_ticks = combat::INVULN_TICKS;
                        p.hurt_time = combat::HURT_TIME_TICKS;
                        p.pending_hurt = true;
                    }
                }
            } else if eff.effect_id == EFFECT_ABSORPTION {
                if p.absorption <= 0.0 {
                    eff.duration_ticks = 0;
                    eff.infinite = false;
                    any_expired = true;
                    continue;
                }
            } else if eff.effect_id == EFFECT_WITHER {
                var iv = 40 >> shift;
                if iv < 1 { iv = 1; }
                let due = if eff.infinite { (mgr.tick_count % (iv as u64)) == 0 } else { (eff.duration_ticks % iv) == 0 };
                if due && p.gamemode != 1 && p.gamemode != 3 && p.invuln_ticks <= 0 {
                    let wdmg = combat::after_protection(
                        combat::after_resistance(1.0, resistance_level(p)),
                        p.protection_epf,
                    ) as f32;
                    if wdmg > 0.0 {
                        let died = apply_env_damage(p, wdmg, "wither", false);
                        if !died {
                            last_hurt_set(p.entity_id, 1.0);
                            p.invuln_ticks = combat::INVULN_TICKS;
                            p.hurt_time = combat::HURT_TIME_TICKS;
                            p.pending_hurt = true;
                        }
                    }
                }
            } else if eff.effect_id == EFFECT_HUNGER {
                if can_hunger {
                    let lvl: i32 = amp + 1;
                    hunger::add_exhaustion(p.hunger_state, 0.005 * lvl);
                }
            } else if eff.effect_id == EFFECT_SATURATION {
                if p.gamemode != 3 {
                    let lvl: i32 = amp + 1;
                    hunger::eat(p.hunger_state, lvl, 2.0 * lvl);
                }
            }
            if !eff.infinite {
                eff.duration_ticks--;
                if eff.duration_ticks <= 0 { any_expired = true; }
            }
            if !p.alive { break; }
        }
        if any_expired {
            compact_expired_effects(p);
        }

        if p.alive && p.gamemode != 3 {
            if p.sprinting && ((can_hunger && !hunger::can_sprint(p.hunger_state)) || has_effect(p, EFFECT_BLINDNESS)) {
                p.sprinting = false;
                p.swimming = false;
                p.meta_dirty = true;
            }
            let hres = hunger::tick_with_rules(
                p.hunger_state,
                p.health,
                p.max_health,
                diff,
                combat::is_bedrock_mechanics(),
                natural_regeneration,
            );
            if is_finite(hres.health_delta) && hres.health_delta != 0.0 {
                if hres.health_delta < 0.0 {
                    if diff > 0 && can_hunger && p.invuln_ticks <= 0 && p.health > starve_floor {
                        // Vanilla Java 26.3: minecraft:starve is in #minecraft:bypasses_resistance.
                        let sdmg = -hres.health_delta;
                        if is_finite(sdmg) && sdmg > 0.0 {
                            record_damage_cause(p, "starve", "");
                            let _ = apply_absorbed_health_loss(p, sdmg);
                            if starve_floor > 0.0 && p.health < starve_floor {
                                p.health = starve_floor;
                            }
                            p.meta_dirty = true;
                            if p.health <= 0.0 {
                                if !try_consume_totem_of_undying(p, "starve") {
                                    last_hurt_clear(p.entity_id);
                                    finalize_player_death(p);
                                } else {
                                    last_hurt_set(p.entity_id, sdmg);
                                    p.invuln_ticks = combat::INVULN_TICKS;
                                    p.hurt_time = combat::HURT_TIME_TICKS;
                                    p.pending_hurt = true;
                                }
                            } else {
                                last_hurt_set(p.entity_id, sdmg);
                                p.invuln_ticks = combat::INVULN_TICKS;
                                p.hurt_time = combat::HURT_TIME_TICKS;
                                p.pending_hurt = true;
                            }
                        }
                    }
                } else if p.health > 0.0 && p.health < p.max_health {
                    p.health += hres.health_delta;
                    if p.health > p.max_health { p.health = p.max_health; }
                    p.last_damage_absorbed_only = false;
                    p.meta_dirty = true;
                }
            }
            if p.health <= 0.0 && p.alive {
                finalize_player_death(p);
            }
        }
    }
}
