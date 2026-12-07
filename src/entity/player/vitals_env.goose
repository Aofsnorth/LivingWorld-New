// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
namespace player;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.fire;
import world.world;
import entity.player.types;
import entity.player.effects;
import entity.player.vitals_damage;

import entity.player.vitals_spawn;

const PLVE_COORD_LIMIT: f64 = 1000000000.0;
const PLVE_I32_MAX:     i32 = 2147483647;

fn plve_coords_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn plve_floor_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    if v > PLVE_COORD_LIMIT { return 1000000000; }
    if v < -PLVE_COORD_LIMIT { return -1000000000; }
    return floor(v) as i32;
}

fn plve_body_height(p: Player&) -> f64 {
    return if p.sleeping { 0.2 } else if p.swimming || p.elytra_flying { 0.6 } else if p.sneaking { 1.5 } else { 1.8 };
}

// Returns true when Overworld rain/thunder reaches the player's sky-exposed column
// in a rain-precipitating biome (never true in Nether/End, indoors, or in dry/snowy biomes).
fn is_player_extinguished_by_rain(w: world::World&, p: Player&) -> bool {
    if p.dim != world::DIM_OVERWORLD || !plve_coords_finite(p.x, p.y, p.z) { return false; }
    let bx = plve_floor_i32(p.x);
    let bz = plve_floor_i32(p.z);
    let feet_y = plve_floor_i32(p.y);
    if fire::is_raining_at(w, p.dim, bx, feet_y, bz) { return true; }
    let head_height = plve_body_height(p);
    let top_y = plve_floor_i32(p.y + head_height);
    return top_y != feet_y && fire::is_raining_at(w, p.dim, bx, top_y, bz);
}

fn tick_player_motion_and_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    if uses_java_player_mechanics() && p.online && p.alive && is_finite(p.health) && p.health > 0.0
        && plve_coords_finite(p.x, p.y, p.z) {
        let bx = plve_floor_i32(p.x);
        let by = plve_floor_i32(p.y);
        let bz = plve_floor_i32(p.z);
        let mid_y = plve_floor_i32(p.y + 0.9);
        let head_y = plve_floor_i32(p.y + 1.62);
        let cx = world::floor_div16(bx);
        let cz = world::floor_div16(bz);
        let cidx = world::find_chunk_dim(w, p.dim, cx, cz);
        let min_y = chunk::dim_min_y(p.dim);
        let max_y = chunk::dim_max_y(p.dim);
        var feet_id: u16 = blocks::AIR;
        var mid_id:  u16 = blocks::AIR;
        var head_id: u16 = blocks::AIR;
        if cidx >= 0 && cidx < w.chunks.len && w.chunks[cidx].dim == p.dim {
            let c .= w.chunks[cidx];
            let lx = bx - cx * 16;
            let lz = bz - cz * 16;
            if by >= min_y && by <= max_y {
                feet_id = chunk::get_block(c, lx, by, lz);
            }
            mid_id = if mid_y == by {
                feet_id
            } else if mid_y >= min_y && mid_y <= max_y {
                chunk::get_block(c, lx, mid_y, lz)
            } else {
                blocks::AIR
            };
            head_id = if head_y == mid_y {
                mid_id
            } else if head_y == by {
                feet_id
            } else if head_y >= min_y && head_y <= max_y {
                chunk::get_block(c, lx, head_y, lz)
            } else {
                blocks::AIR
            };
        }
        apply_player_motion_from_column(p, feet_id, mid_id, head_id);
        return tick_player_environment_cached_chunk(
            p, w, true, by, feet_id, mid_y, mid_id, head_y, head_id, true, cidx, cx, cz);
    }
    return tick_player_environment_cached_chunk(p, w, false, 0, 0, 0, 0, 0, 0, false, -1, 0, 0);
}

// Per-dimension void damage threshold (min_y - 64): Overworld -128.0, Nether/End -64.0.
fn void_damage_y_for_dim(dim: i32) -> f64 {
    if dim == world::DIM_OVERWORLD {
        return VOID_DAMAGE_Y - 64.0;
    }
    return VOID_DAMAGE_Y_NON_OVERWORLD - 64.0;
}

// Per-player environment tick: swimming AABB, air supply/drowning, fire/lava, cactus/magma, and void damage.
// Mirrors internal/player/effects.go TickEnvironment + vanilla void damage.
fn tick_player_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    return tick_player_environment_cached_chunk(p, w, false, 0, 0, 0, 0, 0, 0, false, -1, 0, 0);
}

fn env_get_block_fast(
    w:         world::World&,
    dim:       i32,
    has_chunk: bool,
    cidx:      i64,
    cx0:       i32,
    cx1:       i32,
    cz0:       i32,
    cz1:       i32,
    sx:        i32,
    sy:        i32,
    sz:        i32,
) -> u16 {
    if sy < chunk::dim_min_y(dim) || sy > chunk::dim_max_y(dim) { return blocks::AIR; }
    if has_chunk && sx >= cx0 && sx <= cx1 && sz >= cz0 && sz <= cz1 {
        return chunk::get_block(w.chunks[cidx], sx - cx0, sy, sz - cz0);
    }
    return world::get_block_or_air_dim(w, dim, sx, sy, sz);
}

fn tick_player_environment_cached(
    p:              Player&,
    w:              world::World&,
    has_col_cache:  bool,
    cached_feet_y:  i32,
    cached_feet_id: u16,
    cached_mid_y:   i32,
    cached_mid_id:  u16,
    cached_head_y:  i32,
    cached_head_id: u16,
) -> EnvTickOutcome {
    return tick_player_environment_cached_chunk(
        p, w, has_col_cache, cached_feet_y, cached_feet_id, cached_mid_y, cached_mid_id,
        cached_head_y, cached_head_id, false, -1, 0, 0);
}

fn tick_player_environment_cached_chunk(
    p:               Player&,
    w:               world::World&,
    has_col_cache:   bool,
    cached_feet_y:   i32,
    cached_feet_id:  u16,
    cached_mid_y:    i32,
    cached_mid_id:   u16,
    cached_head_y:   i32,
    cached_head_id:  u16,
    has_chunk_cache: bool,
    cached_cidx:     i64,
    cached_cx:       i32,
    cached_cz:       i32,
) -> EnvTickOutcome {
    var out = EnvTickOutcome {};
    if !p.online || !p.alive || !is_finite(p.health) || p.health <= 0.0
        || !plve_coords_finite(p.x, p.y, p.z) {
        return out;
    }
    if !is_finite(p.fall_distance) || p.fall_distance < 0.0 {
        p.fall_distance = 0.0;
    }

    // 0. Void damage (below dimension min_y - 64: -128 Overworld, -64 Nether/End; 4 HP every 10 ticks except spectator).
    if p.y < void_damage_y_for_dim(p.dim) && p.gamemode != 3 {
        if p.void_tick_cooldown > 0 { p.void_tick_cooldown--; }
        if p.void_tick_cooldown <= 0 {
            out.damage += 4.0;
            copy_cause(out.damage_cause, "void");
            p.void_tick_cooldown = 10;
            out.died = apply_env_damage(p, 4.0, "void", true);
            out.meta_changed = true;
            if out.died { return out; }
        }
    } else {
        p.void_tick_cooldown = 0;
    }

    // Creative / Spectator do not drown or burn.
    if p.gamemode == 1 || p.gamemode == 3 {
        let cleared_fire_ticks: i32 = cleared_fire_ticks_for();
        if p.air_supply != MAX_AIR_SUPPLY || !p.breathing || p.on_fire || p.fire_ticks != cleared_fire_ticks {
            p.air_supply = MAX_AIR_SUPPLY;
            p.breathing = true;
            p.on_fire = false;
            p.fire_ticks = cleared_fire_ticks;
            p.lava_tick_cooldown = 0;
            out.meta_changed = true;
        }
        let want_swim = resolve_swim_state_dim(w, p.dim, p.x, p.y, p.z, p.sprinting, p.swimming);
        if p.swimming != want_swim {
            p.swimming = want_swim;
            out.meta_changed = true;
        }
        return out;
    }

    // Java zero is a valid intermediate recovery value, not an uninitialized
    // supply. Preserve the existing Bedrock path until its oracle is available.
    if !uses_java_player_mechanics() && p.air_supply == 0 && p.breathing {
        p.air_supply = MAX_AIR_SUPPLY;
    }

    let bx = plve_floor_i32(p.x);
    let bz = plve_floor_i32(p.z);
    let cx = if has_chunk_cache { cached_cx } else { world::floor_div16(bx) };
    let cz = if has_chunk_cache { cached_cz } else { world::floor_div16(bz) };
    let cidx = if has_chunk_cache { cached_cidx } else { world::find_chunk_dim(w, p.dim, cx, cz) };
    let has_chunk = cidx >= 0 && cidx < w.chunks.len && w.chunks[cidx].dim == p.dim;
    let cx0 = cx * 16;
    let cx1 = cx0 + 15;
    let cz0 = cz * 16;
    let cz1 = cz0 + 15;

    let feet_y = plve_floor_i32(p.y);
    let body_y = plve_floor_i32(p.y + 0.4);
    let eye_offset = if p.sleeping { 0.2 } else if p.swimming || p.elytra_flying { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = plve_floor_i32(p.y + eye_offset);

    let feet_id = if has_col_cache && feet_y == cached_feet_y {
        cached_feet_id
    } else {
        env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, bx, feet_y, bz)
    };
    let body_id = if body_y == feet_y {
        feet_id
    } else if has_col_cache && body_y == cached_mid_y {
        cached_mid_id
    } else if has_col_cache && body_y == cached_head_y {
        cached_head_id
    } else {
        env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, bx, body_y, bz)
    };
    let eye_id = if eye_y == body_y {
        body_id
    } else if eye_y == feet_y {
        feet_id
    } else if has_col_cache && eye_y == cached_head_y {
        cached_head_id
    } else if has_col_cache && eye_y == cached_mid_y {
        cached_mid_id
    } else {
        env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, bx, eye_y, bz)
    };

    var in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);
    let eye_in_water = blocks::is_water(eye_id);
    let has_fire_res = has_effect(p, EFFECT_FIRE_RESISTANCE);
    let java_mech = uses_java_player_mechanics();
    let check_cactus = p.invuln_ticks <= 0;

    // Single-pass fused AABB scan for water (±0.29), Java fire (±0.30), and cactus (±0.35),
    // reusing already-fetched center-column blocks (feet_id, body_id, eye_id, cached_*).
    var in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || eye_in_water;
    var in_fire = false;
    var touching_cactus = false;

    let w_min_x = plve_floor_i32(p.x - 0.29);
    let w_max_x = plve_floor_i32(p.x + 0.29);
    let w_min_z = plve_floor_i32(p.z - 0.29);
    let w_max_z = plve_floor_i32(p.z + 0.29);
    let wy0 = feet_y;
    let wy1 = body_y;
    let wy2 = plve_floor_i32(p.y + 1.2);
    let wy3 = plve_floor_i32(p.y + 1.62);

    let body_h = plve_body_height(p);
    let f_min_x = plve_floor_i32(p.x - 0.3);
    let f_max_x = plve_floor_i32(p.x + 0.3);
    let f_min_y = feet_y;
    let f_max_y = plve_floor_i32(p.y + body_h - 0.001);
    let f_min_z = plve_floor_i32(p.z - 0.3);
    let f_max_z = plve_floor_i32(p.z + 0.3);

    let c_max_h = if body_h < 1.8 { body_h } else { 1.75 };
    let c_min_x = if check_cactus { plve_floor_i32(p.x - 0.35) } else { f_min_x };
    let c_max_x = if check_cactus { plve_floor_i32(p.x + 0.35) } else { f_max_x };
    let c_min_y = if check_cactus { plve_floor_i32(p.y - 0.08) } else { feet_y };
    let c_max_y_raw = if check_cactus { plve_floor_i32(p.y + c_max_h) } else { f_max_y };
    var scan_max_y = if c_max_y_raw > f_max_y { c_max_y_raw } else { f_max_y };
    if wy3 > scan_max_y { scan_max_y = wy3; }
    let c_min_z = if check_cactus { plve_floor_i32(p.z - 0.35) } else { f_min_z };
    let c_max_z = if check_cactus { plve_floor_i32(p.z + 0.35) } else { f_max_z };

    var sx = c_min_x;
    while sx <= c_max_x {
        let in_wx = sx >= w_min_x && sx <= w_max_x;
        let in_fx = sx >= f_min_x && sx <= f_max_x;
        var sy = c_min_y;
        while sy <= scan_max_y {
            let in_wy = sy == wy0 || sy == wy1 || sy == wy2 || sy == wy3;
            let in_fy = sy >= f_min_y && sy <= f_max_y;
            let in_cy = check_cactus && sy <= c_max_y_raw;
            if (in_wx && in_wy && !in_water) || (in_fx && in_fy && !in_lava) || (in_cy && !touching_cactus) {
                var sz = c_min_z;
                while sz <= c_max_z {
                    let in_fz = sz >= f_min_z && sz <= f_max_z;
                    let need_w = !in_water && in_wx && in_wy && sz >= w_min_z && sz <= w_max_z;
                    let need_l = !in_lava && in_fx && in_fy && in_fz;
                    let need_f = !in_fire && !in_lava && in_fx && in_fy && in_fz;
                    let need_c = !touching_cactus && in_cy;
                    if need_w || need_l || need_f || need_c {
                        var blk: u16 = 0;
                        if sx == bx && sz == bz {
                            if sy == feet_y {
                                blk = feet_id;
                            } else if sy == body_y {
                                blk = body_id;
                            } else if sy == eye_y {
                                blk = eye_id;
                            } else if has_col_cache && sy == cached_mid_y {
                                blk = cached_mid_id;
                            } else if has_col_cache && sy == cached_head_y {
                                blk = cached_head_id;
                            } else {
                                blk = env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, sx, sy, sz);
                            }
                        } else {
                            blk = env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, sx, sy, sz);
                        }
                        if blk != blocks::AIR {
                            if need_w && blocks::is_water(blk) { in_water = true; }
                            if need_l && blocks::is_lava(blk) { in_lava = true; in_fire = false; }
                            if need_f && !in_lava && is_fire_state(blk) { in_fire = true; }
                            if need_c && is_cactus_state(blk) { touching_cactus = true; }
                        }
                    }
                    sz++;
                }
            }
            sy++;
        }
        sx++;
    }
    if in_water || eye_in_water || in_lava { in_fire = false; }

    if in_water {
        p.fall_distance = 0.0;
    } else if in_lava {
        p.fall_distance *= 0.5;
    }

    // 1. Water swimming state transition (skip world lookups when not in water)
    let want_swim = if in_water {
        resolve_swim_state_dim(w, p.dim, p.x, p.y, p.z, p.sprinting, p.swimming)
    } else {
        false
    };
    if p.swimming != want_swim {
        p.swimming = want_swim;
        out.meta_changed = true;
    }

    // 2. Underwater air supply & drowning (bubble columns refill air)
    let can_breathe_underwater = eye_in_water && (
        has_effect(p, EFFECT_WATER_BREATHING)
        || has_effect(p, EFFECT_CONDUIT_POWER)
        || has_effect(p, EFFECT_BREATH_OF_THE_NAUTILUS)
        || blocks::is_bubble_column(eye_id)
    );
    if eye_in_water && !can_breathe_underwater {
        if p.breathing {
            p.breathing = false;
            out.meta_changed = true;
        }
        if p.air_supply > -20 { p.air_supply--; }
        if p.air_supply <= -20 {
            p.air_supply = 0;
            if w.drowning_damage && p.alive {
                let had_damage = out.damage > 0.0;
                let dealt = apply_damage_with_epf_cause(p, 2.0, false, true, 0, "drown");
                if dealt > 0.0 {
                    out.drowning_only = !had_damage;
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "drown");
                    out.died = out.died || !p.alive;
                }
            }
            out.meta_changed = true;
        } else if p.air_supply >= 0 && (p.air_supply % 10) == 0 {
            out.meta_changed = true;
        }
    } else {
        if !p.breathing {
            p.breathing = true;
            out.meta_changed = true;
        }
        if p.air_supply < MAX_AIR_SUPPLY {
            p.air_supply += 4;
            if p.air_supply >= MAX_AIR_SUPPLY {
                p.air_supply = MAX_AIR_SUPPLY;
                out.meta_changed = true;
            } else if (p.air_supply % 12) == 0 {
                out.meta_changed = true;
            }
        } else if p.air_supply > MAX_AIR_SUPPLY {
            p.air_supply = MAX_AIR_SUPPLY;
            out.meta_changed = true;
        }
    }

    // 3. Water or sky-exposed Overworld rain extinguishes fire immediately
    let cleared_fire_ticks: i32 = cleared_fire_ticks_for();
    if in_water || eye_in_water {
        if p.fire_ticks != cleared_fire_ticks || p.on_fire {
            if p.on_fire {
                out.fire_extinguished = true;
                out.meta_changed = true;
            }
            p.fire_ticks = cleared_fire_ticks;
            p.on_fire = false;
        }
    } else if !in_lava && (p.fire_ticks > 0 || p.on_fire) && is_player_extinguished_by_rain(w, p) {
        if p.on_fire {
            out.fire_extinguished = true;
            out.meta_changed = true;
        }
        p.fire_ticks = cleared_fire_ticks;
        p.on_fire = false;
    }

    // 4. Lava contact damage & fire ignition (4 HP per 10 ticks + 15s fire)
    if in_lava {
        if !has_fire_res {
            if !in_water && !eye_in_water {
                if p.fire_ticks < 300 { p.fire_ticks = 300; }
                if !p.on_fire {
                    p.on_fire = true;
                    out.meta_changed = true;
                }
            }
            if p.lava_tick_cooldown > 0 { p.lava_tick_cooldown--; }
            if p.lava_tick_cooldown <= 0 {
                p.lava_tick_cooldown = 10;
                if w.fire_damage && p.alive {
                    let dealt = apply_damage_with_epf_cause(p, 4.0, false, false, 0, "lava");
                    if dealt > 0.0 {
                        out.drowning_only = false;
                        out.damage += dealt as f32;
                        copy_cause(out.damage_cause, "lava");
                        out.died = out.died || !p.alive;
                    }
                }
            }
        } else {
            p.lava_tick_cooldown = 0;
        }
    } else {
        p.lava_tick_cooldown = 0;
    }

    // 5. Java physical fire contact and residual burning. The oracle shows
    // one in_fire attempt per inside-block tick, a -20..-1 contact timer,
    // 8-second ignition at zero, and on_fire attempts on 20-tick boundaries.
    // in_fire respects armor; on_fire is tagged to bypass armor. Both share
    // the normal 10-tick hurt immunity rather than aggregate environmental damage.
    // Fire Resistance rejects fire damage, not the physical ignition effect.
    // The 26.3 resistant-contact oracle still reaches 160 ticks at ignition
    // and burns visually until water extinguishes it.
    if java_mech {
        if p.fire_ticks > 0 && (!in_lava || has_fire_res) {
            if w.fire_damage && p.alive && !has_fire_res && p.on_fire && (p.fire_ticks % 20) == 0 {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, true, 0, "on_fire");
                if dealt > 0.0 {
                    out.drowning_only = false;
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "on_fire");
                    out.died = out.died || !p.alive;
                }
            }
            p.fire_ticks--;
            if p.fire_ticks == 0 && p.on_fire {
                p.on_fire = false;
                out.meta_changed = true;
            }
        }
        if in_fire {
            if p.fire_ticks < 0 {
                if p.fire_ticks < -20 { p.fire_ticks = -20; }
                p.fire_ticks++;
                if p.fire_ticks == 0 {
                    p.fire_ticks = 160;
                    p.on_fire = true;
                    out.meta_changed = true;
                }
            } else if !p.on_fire {
                p.fire_ticks = 160;
                p.on_fire = true;
                out.meta_changed = true;
            } else {
                // Java 26.3 BaseFireBlock draws an increment in [1, 2]
                // from the level RNG after the normal burn decrement.
                // The subsequent 8-second ignition extends, never shortens.
                let fire_inc = 1 + w.rng_state.rand_int(2) as i32;
                if p.fire_ticks > PLVE_I32_MAX - fire_inc {
                    p.fire_ticks = PLVE_I32_MAX;
                } else {
                    p.fire_ticks += fire_inc;
                }
                if p.fire_ticks < 160 { p.fire_ticks = 160; }
            }
            if w.fire_damage && !has_fire_res && out.damage == 0.0 && p.alive {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, false, 0, "in_fire");
                if dealt > 0.0 {
                    out.drowning_only = false;
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "in_fire");
                    out.died = out.died || !p.alive;
                }
            }
        } else {
            // Interrupted dry contact does not accumulate toward ignition.
            // Keep a positive residual burn until it naturally expires.
            if !in_lava && p.fire_ticks <= 0 {
                p.fire_ticks = -20;
            }
        }
    } else {
        // Preserve the unverified Bedrock residual burn arithmetic while scanning physical fire contact.
        if in_fire {
            p.fire_ticks = 160;
            if !p.on_fire {
                p.on_fire = true;
                out.meta_changed = true;
            }
            if w.fire_damage && !has_fire_res && p.alive {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, false, 0, "in_fire");
                if dealt > 0.0 {
                    out.drowning_only = false;
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "in_fire");
                    out.died = out.died || !p.alive;
                }
            }
        } else if p.fire_ticks > 0 {
            if !in_lava || has_fire_res { p.fire_ticks--; }
            if w.fire_damage && !in_lava && (p.fire_ticks % 20) == 0 && !has_fire_res && p.alive {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, true, 0, "fire");
                if dealt > 0.0 {
                    out.drowning_only = false;
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "fire");
                    out.died = out.died || !p.alive;
                }
            }
            if p.fire_ticks == 0 && p.on_fire {
                p.on_fire = false;
                out.meta_changed = true;
            }
        }
    }

    // 6. Cactus contact damage (1.0 HP every 10 ticks, vanilla 1:1)
    if p.alive && check_cactus && touching_cactus {
        let dealt = apply_damage_with_epf_cause(p, 1.0, false, false, 0, "cactus");
        if dealt > 0.0 {
            out.drowning_only = false;
            out.damage += dealt as f32;
            copy_cause(out.damage_cause, "cactus");
            p.pending_hurt = true;
            p.pending_hurt_yaw = 0.0;
            out.died = out.died || !p.alive;
        }
    }

    // 7. Magma block floor damage (1.0 HP every 10 ticks unless sneaking, Fire Resistance, or fire_damage disabled)
    if w.fire_damage && p.alive && p.invuln_ticks <= 0 && p.on_ground && !p.sneaking && !has_fire_res {
        let under_y = plve_floor_i32(p.y - 0.08);
        var on_magma = false;
        var mx = f_min_x;
        while mx <= f_max_x && !on_magma {
            var mz = f_min_z;
            while mz <= f_max_z {
                let under_blk = if mx == bx && mz == bz && under_y == feet_y {
                    feet_id
                } else {
                    env_get_block_fast(w, p.dim, has_chunk, cidx, cx0, cx1, cz0, cz1, mx, under_y, mz)
                };
                if under_blk == blocks::MAGMA_BLOCK {
                    on_magma = true;
                    break;
                }
                mz++;
            }
            mx++;
        }
        if on_magma {
            let dealt = apply_damage_with_epf_cause(p, 1.0, false, false, 0, "hotFloor");
            if dealt > 0.0 {
                out.drowning_only = false;
                out.damage += dealt as f32;
                copy_cause(out.damage_cause, "hotFloor");
                p.pending_hurt = true;
                p.pending_hurt_yaw = 0.0;
                out.died = out.died || !p.alive;
            }
        }
    }
    return out;
}
