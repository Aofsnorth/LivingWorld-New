// Vanilla 3D AABB ray-exposure & blast-resistance explosions.
//
// Invariants:
// - `compute_explosion_damage` returns 0.0 for `distance >= power * 2.0`; `explode_internal_dim` is
//   a no-op when `power <= 0.0`.
// - `calc_aabb_exposure_dim` returns a deterministic visibility ratio in [0.0, 1.0] (0.0 for
//   degenerate AABBs) and uses a coordinate-seeded PRNG for deterministic block-ray destruction.
// - `*_dim` variants scope block reads/writes and entity damage/knockback (`p.dim == dim`,
//   `m.dim == dim`) to `dim`; non-`_dim` wrappers delegate to `world::DIM_OVERWORLD`.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.mob;
import entity.combat_sim.types;

// --- Ray-Exposure & Blast-Resistance Explosions (mirrors explosion.go + vanilla ray exposure) ---

const COMBAT_I32_MIN:     i32 = -2147483647 - 1;
const COMBAT_I32_MAX:     i32 = 2147483647;
const COMBAT_I32_MIN_F64: f64 = -2147483648.0;
const COMBAT_I32_MAX_F64: f64 = 2147483647.0;

fn combat_dim_min_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER || dim == world::DIM_END { return 0; }
    return chunk::MIN_Y;
}

fn combat_dim_max_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER { return 127; }
    if dim == world::DIM_END { return 255; }
    return chunk::MAX_Y;
}

fn safe_floor_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    let fv = floor(v);
    if !is_finite(fv) { return 0; }
    if fv >= COMBAT_I32_MAX_F64 { return COMBAT_I32_MAX; }
    if fv <= COMBAT_I32_MIN_F64 { return COMBAT_I32_MIN; }
    return fv as i32;
}

// Vanilla Java 26.3 explosion damage formula (ExplosionDamageCalculator.getEntityDamageAmount):
// radius = power * 2.0
// impact = (1.0 - distance / radius) * exposure
// damage = floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0)
fn compute_explosion_damage_with_exposure(power: f64, distance: f64, exposure: f64) -> f32 {
    if !is_finite(power) || !is_finite(distance) || !is_finite(exposure) { return 0.0; }
    if !(power > 0.0) || !(exposure > 0.0) { return 0.0; }
    let max_p = EXPLOSION_MAX_POWER as f64;
    let eff_power = if power > max_p { max_p } else { power };
    let exp_clamped = if exposure > 1.0 { 1.0 } else { exposure };
    let radius = eff_power * 2.0;
    if !is_finite(radius) || !(distance < radius) { return 0.0; }
    let d = if distance < 0.0 { 0.0 } else { distance };
    let impact = (1.0 - (d / radius)) * exp_clamped;
    if !is_finite(impact) || !(impact > 0.0) { return 0.0; }
    let dmg = floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0);
    if !is_finite(dmg) || !(dmg > 0.0) { return 0.0; }
    return dmg as f32;
}

fn compute_explosion_damage(power: f64, distance: f64) -> f32 {
    return compute_explosion_damage_with_exposure(power, distance, 1.0);
}

// Vanilla Java 26.3 difficulty scaling for explosion damage to players:
// Peaceful (0) = 0, Easy (1) = min(dmg/2 + 1, dmg), Normal (2) = dmg, Hard (3) = dmg * 1.5.
fn scale_explosion_damage_for_difficulty(raw_dmg: f64, difficulty: i32) -> f64 {
    if !is_finite(raw_dmg) || !(raw_dmg > 0.0) { return 0.0; }
    let scaled = match difficulty {
        0 => 0.0,
        1 => min(raw_dmg * 0.5 + 1.0, raw_dmg),
        3 => raw_dmg * 1.5,
        _ => raw_dmg,
    };
    if !is_finite(scaled) || !(scaled > 0.0) { return 0.0; }
    return scaled;
}

// Vanilla Java 26.3 Blast Protection explosion knockback resistance:
// Each level reduces explosion knockback by 15% (clamped to [0.0, 1.0]).
fn explosion_knockback_scale(blast_protection_epf: i32) -> f64 {
    let bp_lvl = if blast_protection_epf > 0 { blast_protection_epf / 2 } else { 0 };
    if bp_lvl >= 7 { return 0.0; }
    let scale = 1.0 - (bp_lvl as f64) * 0.15;
    if scale < 0.0 { return 0.0; }
    if scale > 1.0 { return 1.0; }
    return scale;
}

// Checks whether the ray from (x0,y0,z0) to (x1,y1,z1) is unobstructed by solid blocks in `dim`.
fn ray_unobstructed_dim(
    w:   world::World&,
    dim: i32,
    x0:  f64, y0: f64, z0: f64,
    x1:  f64, y1: f64, z1: f64,
) -> bool {
    if !is_finite(x0) || !is_finite(y0) || !is_finite(z0)
        || !is_finite(x1) || !is_finite(y1) || !is_finite(z1) {
        return false;
    }
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dz = z1 - z0;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if !is_finite(dist) { return false; }
    if dist < 0.001 { return true; }
    let raw_steps = ceil(dist * 4.0) + 1.0;
    let steps = if !is_finite(raw_steps) || raw_steps > EXPLOSION_MAX_RAY_STEPS {
        EXPLOSION_MAX_RAY_STEPS
    } else if raw_steps < 2.0 {
        2
    } else {
        raw_steps as i32
    };
    let d_min_y = combat_dim_min_y(dim);
    let d_max_y = combat_dim_max_y(dim);
    let ox = safe_floor_i32(x0);
    let oy = safe_floor_i32(y0);
    let oz = safe_floor_i32(z0);
    for i in 1..steps {
        let t = (i as f64) / steps;
        let bx = safe_floor_i32(x0 + dx * t);
        let by = safe_floor_i32(y0 + dy * t);
        let bz = safe_floor_i32(z0 + dz * t);
        if bx == ox && by == oy && bz == oz { continue; }
        if by < d_min_y || by > d_max_y { continue; }
        if blocks::is_solid(world::get_block_dim(w, dim, bx, by, bz)) {
            return false;
        }
    }
    return true;
}

// Checks whether the ray from (x0,y0,z0) to (x1,y1,z1) is unobstructed by solid blocks (Overworld).
fn ray_unobstructed(w: world::World&, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    return ray_unobstructed_dim(w, world::DIM_OVERWORLD, x0, y0, z0, x1, y1, z1);
}

// Vanilla 3D AABB ray-exposure fraction in [0.0, 1.0] from explosion center (cx, cy, cz) in `dim`.
fn calc_aabb_exposure_dim(
    w:     world::World&,
    dim:   i32,
    cx:    f64, cy: f64, cz: f64,
    min_x: f64, min_y: f64, min_z: f64,
    max_x: f64, max_y: f64, max_z: f64,
) -> f64 {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz)
        || !is_finite(min_x) || !is_finite(min_y) || !is_finite(min_z)
        || !is_finite(max_x) || !is_finite(max_y) || !is_finite(max_z) {
        return 0.0;
    }
    let dx = max_x - min_x;
    let dy = max_y - min_y;
    let dz = max_z - min_z;
    if !is_finite(dx) || !is_finite(dy) || !is_finite(dz)
        || !(dx > 0.0) || !(dy > 0.0) || !(dz > 0.0) {
        return 0.0;
    }

    let raw_sx = 1.0 / (dx * 2.0 + 1.0);
    let raw_sy = 1.0 / (dy * 2.0 + 1.0);
    let raw_sz = 1.0 / (dz * 2.0 + 1.0);
    if !is_finite(raw_sx) || !is_finite(raw_sy) || !is_finite(raw_sz)
        || !(raw_sx > 0.0) || !(raw_sy > 0.0) || !(raw_sz > 0.0) {
        return 0.0;
    }
    let min_step = 1.0 / EXPLOSION_MAX_AXIS_DIVS;
    let step_x = if raw_sx < min_step { min_step } else { raw_sx };
    let step_y = if raw_sy < min_step { min_step } else { raw_sy };
    let step_z = if raw_sz < min_step { min_step } else { raw_sz };
    let off_x = (1.0 - floor(1.0 / step_x) * step_x) * 0.5;
    let off_z = (1.0 - floor(1.0 / step_z) * step_z) * 0.5;
    if !is_finite(off_x) || !is_finite(off_z) { return 0.0; }

    var visible: i32 = 0;
    var total:   i32 = 0;
    var rx:      f64 = 0.0;
    while rx <= 1.0001 && total < EXPLOSION_MAX_EXPOSURE_SAMPLES {
        var ry: f64 = 0.0;
        while ry <= 1.0001 && total < EXPLOSION_MAX_EXPOSURE_SAMPLES {
            var rz: f64 = 0.0;
            while rz <= 1.0001 && total < EXPLOSION_MAX_EXPOSURE_SAMPLES {
                let px = min_x + dx * rx + off_x;
                let py = min_y + dy * ry;
                let pz = min_z + dz * rz + off_z;
                if ray_unobstructed_dim(w, dim, cx, cy, cz, px, py, pz) {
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

// Vanilla 3D AABB ray-exposure fraction in [0.0, 1.0] from explosion center (cx, cy, cz) (Overworld).
fn calc_aabb_exposure(
    w:     world::World&,
    cx:    f64, cy: f64, cz: f64,
    min_x: f64, min_y: f64, min_z: f64,
    max_x: f64, max_y: f64, max_z: f64,
) -> f64 {
    return calc_aabb_exposure_dim(w, world::DIM_OVERWORLD, cx, cy, cz, min_x, min_y, min_z, max_x, max_y, max_z);
}

struct ExplSeen {
    bits: u8[3724],
}

fn record_explosion_block_hit(
    to_destroy: BlockHit[>..]&,
    seen:       ExplSeen&,
    bx0:        i32,
    by0:        i32,
    bz0:        i32,
    tx:         i32,
    ty:         i32,
    tz:         i32,
) {
    if to_destroy.len >= EXPLOSION_MAX_TO_DESTROY { return; }
    let dx = (tx as i64) - bx0;
    let dy = (ty as i64) - by0;
    let dz = (tz as i64) - bz0;
    if dx >= -15 && dx <= 15 && dy >= -15 && dy <= 15 && dz >= -15 && dz <= 15 {
        let bit_idx = ((dx + 15) * 31 + (dy + 15)) * 31 + (dz + 15);
        let byte_idx = bit_idx >> 3;
        let mask = (1 << (bit_idx & 7)) as u8;
        if (seen.bits[byte_idx] & mask) != 0 { return; }
        seen.bits[byte_idx] = seen.bits[byte_idx] | mask;
    } else {
        for b in to_destroy {
            if b.x == tx && b.y == ty && b.z == tz { return; }
        }
    }
    to_destroy.push(BlockHit { x: tx, y: ty, z: tz });
}

fn explode_internal_dim(
    w:            world::World&,
    dim:          i32,
    pmgr:         player::Manager&,
    mstore:       mob::Store&,
    cx:           f64,
    cy:           f64,
    cz:           f64,
    power:        f32,
    break_blocks: bool,
    hit_mobs:     bool,
) -> ExplosionResult {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz)
        || !is_finite(power as f64) || !(power > 0.0) {
        return ExplosionResult {
            x:      if is_finite(cx) { cx } else { 0.0 },
            y:      if is_finite(cy) { cy } else { 0.0 },
            z:      if is_finite(cz) { cz } else { 0.0 },
            power:  0.0,
            radius: 0.0,
            dim:    dim,
        };
    }
    let clamped_power: f32 = if power > EXPLOSION_MAX_POWER { EXPLOSION_MAX_POWER } else { power };
    let radius = (clamped_power as f64) * 2.0;
    var res = ExplosionResult {
        x:      cx,
        y:      cy,
        z:      cz,
        power:  clamped_power,
        radius: radius,
        dim:    dim,
    };
    let d_min_y = combat_dim_min_y(dim);
    let d_max_y = combat_dim_max_y(dim);

    // Phase 1 (Vanilla ServerExplosion.calculateExplodedPositions):
    // Cast all 1,352 rays on the 16x16x16 cube surface against the immutable pre-explosion world,
    // collecting unique destructible block positions without mutating blocks yet.
    var to_destroy: BlockHit[>..] = [];
    if break_blocks {
        let bx0 = safe_floor_i32(cx);
        let by0 = safe_floor_i32(cy);
        let bz0 = safe_floor_i32(cz);
        var ray_rng: u64 = ((bx0 as! u64) * 73856093) ^ ((by0 as! u64) * 19349663) ^ ((bz0 as! u64) * 83492791) ^ 0x9E3779B97F4A7C15;
        var seen = ExplSeen { .. };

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

                    // Vanilla per-ray intensity: power * (0.7 + rand(0.0..0.6))
                    var intensity: f64 = clamped_power * (0.7 + tnt_rand_unit(ray_rng) * 0.6);
                    var px = cx;
                    var py = cy;
                    var pz = cz;
                    var ray_steps: i32 = 0;
                    while is_finite(intensity) && intensity > 0.0 && ray_steps < EXPLOSION_MAX_RAY_STEPS {
                        if !is_finite(px) || !is_finite(py) || !is_finite(pz) { break; }
                        let tx = safe_floor_i32(px);
                        let ty = safe_floor_i32(py);
                        let tz = safe_floor_i32(pz);
                        if ty < d_min_y || ty > d_max_y { break; }
                        let bid = world::get_block_dim(w, dim, tx, ty, tz);
                        if !blocks::is_air_like(bid) {
                            let bpr = blocks::props(bid);
                            if bpr.hardness < 0.0 {
                                break; // Bedrock / barrier / unbreakable stops the ray completely
                            }
                            let resist = if is_finite(bpr.resistance as f64) && bpr.resistance > 0.0 {
                                bpr.resistance as f64
                            } else {
                                0.0
                            };
                            intensity -= (resist + 0.3) * 0.3;
                            if intensity > 0.0 && !bpr.liquid {
                                record_explosion_block_hit(to_destroy, seen, bx0, by0, bz0, tx, ty, tz);
                            }
                        }
                        intensity -= 0.225;
                        px += rdx;
                        py += rdy;
                        pz += rdz;
                        ray_steps++;
                    }
                }
            }
        }
    }

    // Phase 2 (Vanilla ServerExplosion.hurtEntities):
    // Evaluate 3D AABB ray-exposure against the pre-explosion world so destructible walls
    // still shield entities behind them, using feet distance and eye-height knockback direction.
    for pi in pmgr.players.len {
        if pi >= pmgr.players.len { break; }
        let p .= pmgr.players[pi];
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        let px = p.x;
        let py = p.y;
        let pz = p.z;
        if !is_finite(px) || !is_finite(py) || !is_finite(pz) { continue; }

        let fdx = px - cx;
        let fdy = py - cy;
        let fdz = pz - cz;
        let dist = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
        if !is_finite(dist) || !(dist < radius) { continue; }

        let p_height = if p.sneaking { PLAYER_SNEAK_HEIGHT } else { PLAYER_HEIGHT };
        let exposure = calc_aabb_exposure_dim(w, dim, cx, cy, cz, px - 0.3, py, pz - 0.3, px + 0.3, py + p_height, pz + 0.3);
        if !is_finite(exposure) || !(exposure > 0.0) { continue; }

        let impact = (1.0 - (dist / radius)) * exposure;
        if !is_finite(impact) || !(impact > 0.0) { continue; }
        let raw_dmg: f64 = compute_explosion_damage_with_exposure(clamped_power, dist, exposure);
        let eye_h = if p.sneaking { PLAYER_SNEAK_EYE_Y } else { PLAYER_EYE_HEIGHT };
        let dir_x = px - cx;
        let dir_y = (py + eye_h) - cy;
        let dir_z = pz - cz;
        let dlen = sqrt(dir_x * dir_x + dir_y * dir_y + dir_z * dir_z);
        if !is_finite(dlen) { continue; }
        let nx = if dlen > 0.0001 { dir_x / dlen } else { 0.0 };
        let ny = if dlen > 0.0001 { dir_y / dlen } else { 1.0 };
        let nz = if dlen > 0.0001 { dir_z / dlen } else { 0.0 };
        let bp_epf = p.blast_protection_epf;
        let kb_scale = explosion_knockback_scale(bp_epf);
        let kx = nx * impact * kb_scale;
        let ky = ny * impact * kb_scale;
        let kz = nz * impact * kb_scale;
        if !is_finite(kx) || !is_finite(ky) || !is_finite(kz) { continue; }

        let dealt = if is_finite(raw_dmg) && raw_dmg > 0.0 {
            player::apply_damage_with_epf_cause(p, raw_dmg, false, false, bp_epf, "explosion")
        } else {
            0.0
        };
        if !(p.gamemode == 1 && p.flying) {
            p.push_vx = (if is_finite(p.push_vx) { p.push_vx } else { 0.0 }) + kx;
            p.push_vy = (if is_finite(p.push_vy) { p.push_vy } else { 0.0 }) + ky;
            p.push_vz = (if is_finite(p.push_vz) { p.push_vz } else { 0.0 }) + kz;
            if p.pending_kb {
                p.pending_kb_x = (if is_finite(p.pending_kb_x) { p.pending_kb_x } else { 0.0 }) + kx;
                p.pending_kb_y = (if is_finite(p.pending_kb_y) { p.pending_kb_y } else { 0.0 }) + ky;
                p.pending_kb_z = (if is_finite(p.pending_kb_z) { p.pending_kb_z } else { 0.0 }) + kz;
            } else {
                p.pending_kb = true;
                p.pending_kb_x = kx;
                p.pending_kb_y = ky;
                p.pending_kb_z = kz;
            }
        }
        if is_finite(dealt) && dealt > 0.0 {
            p.pending_hurt = true;
            p.pending_hurt_yaw = 0.0;
        }

        if res.players.len < 32 {
            res.players.push(PlayerExplosionHit {
                player_idx: pi,
                entity_id:  p.entity_id,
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
            while j > 0 && j < res.players.len && res.players[j].distance < res.players[j - 1].distance {
                let tmp = res.players[j];
                res.players[j] = res.players[j - 1];
                res.players[j - 1] = tmp;
                j--;
            }
        }
    }

    // Mob damage & knockback with AABB ray-exposure (feet distance, eye-height knockback vector)
    if hit_mobs {
        for mi in mstore.mobs.len {
            if mi >= mstore.mobs.len { break; }
            let m .= mstore.mobs[mi];
            if !m.alive || m.dim != dim { continue; }
            let def = mob::def_by_id(m.species);
            let mw, mh = mob::mob_hitbox_size(m, def);
            let mx = m.x;
            let my = m.y;
            let mz = m.z;
            if !is_finite(mx) || !is_finite(my) || !is_finite(mz)
                || !is_finite(mw) || !is_finite(mh) {
                continue;
            }
            let mob_eid = m.entity_id;
            let fdx = mx - cx;
            let fdy = my - cy;
            let fdz = mz - cz;
            let dist = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
            if !is_finite(dist) || !(dist < radius) { continue; }

            let hw = mw * 0.5;
            let exposure = calc_aabb_exposure_dim(w, dim, cx, cy, cz, mx - hw, my, mz - hw, mx + hw, my + mh, mz + hw);
            if !is_finite(exposure) || !(exposure > 0.0) { continue; }

            let impact = (1.0 - (dist / radius)) * exposure;
            if !is_finite(impact) || !(impact > 0.0) { continue; }
            let raw_dmg: f64 = compute_explosion_damage_with_exposure(clamped_power, dist, exposure);
            let dir_x = mx - cx;
            let dir_y = (my + mh * 0.85) - cy;
            let dir_z = mz - cz;
            let dlen = sqrt(dir_x * dir_x + dir_y * dir_y + dir_z * dir_z);
            if !is_finite(dlen) { continue; }
            let nx = if dlen > 0.0001 { dir_x / dlen } else { 0.0 };
            let ny = if dlen > 0.0001 { dir_y / dlen } else { 1.0 };
            let nz = if dlen > 0.0001 { dir_z / dlen } else { 0.0 };
            let kx = nx * impact;
            let ky = ny * impact;
            let kz = nz * impact;
            if !is_finite(kx) || !is_finite(ky) || !is_finite(kz) { continue; }

            let was_in_iframe = m.invuln_ticks > 0;
            let prev_kb_vy = if is_finite(m.kb_vy) { m.kb_vy } else { 0.0 };
            let _, dealt_m, _ = mob::damage_mob_with_kb(mstore, mi, raw_dmg as f32, kx, kz);
            if mi < mstore.mobs.len && mstore.mobs[mi].entity_id == mob_eid && mstore.mobs[mi].alive && !def.no_knockback {
                let ma .= mstore.mobs[mi];
                if was_in_iframe {
                    ma.kb_vx = (if is_finite(ma.kb_vx) { ma.kb_vx } else { 0.0 }) + kx;
                    ma.kb_vz = (if is_finite(ma.kb_vz) { ma.kb_vz } else { 0.0 }) + kz;
                    ma.vx = (if is_finite(ma.vx) { ma.vx } else { 0.0 }) + kx;
                    ma.vz = (if is_finite(ma.vz) { ma.vz } else { 0.0 }) + kz;
                }
                ma.kb_vy = prev_kb_vy + ky;
            }
            if res.mobs.len < 64 {
                res.mobs.push(MobExplosionHit {
                    mob_idx:   mi,
                    entity_id: mob_eid,
                    distance:  dist,
                    exposure:  exposure,
                    damage:    if dealt_m { raw_dmg as f32 } else { 0.0 },
                    knock_x:   kx,
                    knock_y:   ky,
                    knock_z:   kz,
                });
            }
        }
    }

    // Phase 3 (Vanilla ServerExplosion.interactWithBlocks):
    // Apply collected block destructions and chain-ignite hit TNT blocks.
    for b in to_destroy {
        if b.y < d_min_y || b.y > d_max_y { continue; }
        let bid = world::get_block_dim(w, dim, b.x, b.y, b.z);
        if blocks::is_air_like(bid) { continue; }
        let bpr = blocks::props(bid);
        if bpr.hardness < 0.0 || bpr.liquid { continue; }
        world::set_block_dim(w, dim, b.x, b.y, b.z, blocks::AIR);
        if bid == blocks::TNT {
            if res.tnt_ignitions.len < 64 {
                res.tnt_ignitions.push(b);
            }
        } else if res.blocks.len < 512 {
            res.blocks.push(b);
        }
        res.destroyed++;
    }

    return res;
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
    return explode_internal_dim(w, world::DIM_OVERWORLD, pmgr, mstore, cx, cy, cz, power, break_blocks, hit_mobs);
}

// Multi-dimension explosion entry point returning destroyed block count.
fn explode_dim(w: world::World&, dim: i32, pmgr: player::Manager&, cx: f64, cy: f64, cz: f64, power: f32) -> i32 {
    var empty_mobs = mob::Store {};
    let res = explode_internal_dim(w, dim, pmgr, empty_mobs, cx, cy, cz, power, true, false);
    return res.destroyed;
}

// Backwards-compatible explosion entry point returning destroyed block count (Overworld).
fn explode(w: world::World&, pmgr: player::Manager&, cx: f64, cy: f64, cz: f64, power: f32) -> i32 {
    return explode_dim(w, world::DIM_OVERWORLD, pmgr, cx, cy, cz, power);
}

// Detailed explosion in `dim` with AABB ray-exposure, knockback, and optional block destruction across players & mobs.
fn explode_detailed_dim(
    w:            world::World&,
    dim:          i32,
    pmgr:         player::Manager&,
    mstore:       mob::Store&,
    cx:           f64,
    cy:           f64,
    cz:           f64,
    power:        f32,
    break_blocks: bool,
) -> ExplosionResult {
    return explode_internal_dim(w, dim, pmgr, mstore, cx, cy, cz, power, break_blocks, true);
}

// Detailed explosion with AABB ray-exposure, knockback, and optional block destruction across players & mobs (Overworld).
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
    return explode_detailed_dim(w, world::DIM_OVERWORLD, pmgr, mstore, cx, cy, cz, power, break_blocks);
}

// Resolves a queued mob explosion's dimension from the still-resident mob slot (defaults to Overworld).
fn queued_explosion_dim(mstore: mob::Store&, mob_id: i32) -> i32 {
    for mi in mstore.mobs.len {
        if mi >= mstore.mobs.len { break; }
        let m .= mstore.mobs[mi];
        if m.entity_id == mob_id { return m.dim; }
    }
    return world::DIM_OVERWORLD;
}

// Executes pending Creeper detonations queued by mob AI and appends each
// detonated explosion to `out` so the server can broadcast explosion FX & craters.
fn process_mob_explosions_collect(
    mstore:       mob::Store&,
    w:            world::World&,
    pmgr:         player::Manager&,
    break_blocks: bool,
    out:          mob::QueuedExplosion[>..]&,
) -> i32 {
    var count:   i32                       = 0;
    var pending: mob::QueuedExplosion[>..] = [];
    for q in mstore.pending_explosions { pending.push(q); }
    mstore.pending_explosions.clear();
    for q in pending {
        if !is_finite(q.x) || !is_finite(q.y) || !is_finite(q.z)
            || !is_finite(q.power as f64) || !(q.power > 0.0) {
            continue;
        }
        if count >= TNT_MAX_DETONATIONS_TICK {
            mstore.pending_explosions.push(q);
            continue;
        }
        let q_dim = if q.dim != world::DIM_OVERWORLD { q.dim } else { queued_explosion_dim(mstore, q.mob_id) };
        apply_explosion_tnt_knockback_dim(g_primed_tnt, w, q_dim, -1, q.x, q.y, q.z, q.power);
        let res = explode_detailed_dim(w, q_dim, pmgr, mstore, q.x, q.y, q.z, q.power, break_blocks);
        for tnt_hit in res.tnt_ignitions {
            let _ = spawn_primed_tnt_chain_dim(g_primed_tnt, w, q_dim, tnt_hit.x, tnt_hit.y, tnt_hit.z);
        }
        var q_out = q;
        q_out.power = res.power;
        q_out.dim = q_dim;
        out.push(q_out);
        count++;
    }
    return count;
}

// Executes pending Creeper detonations queued by mob AI.
fn process_mob_explosions(mstore: mob::Store&, w: world::World&, pmgr: player::Manager&, break_blocks: bool) -> i32 {
    var detonated: mob::QueuedExplosion[>..] = [];
    return process_mob_explosions_collect(mstore, w, pmgr, break_blocks, detonated);
}

// --- Primed TNT Entity Store, Physics, Fuse Countdown & Chain-Ignition ---
