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

// Vanilla Java 26.3 explosion damage formula (ExplosionDamageCalculator.getEntityDamageAmount):
// radius = power * 2.0
// impact = (1.0 - distance / radius) * exposure
// damage = floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0)
fn compute_explosion_damage_with_exposure(power: f64, distance: f64, exposure: f64) -> f32 {
    if power <= 0.0 || exposure <= 0.0 { return 0.0; }
    let radius = power * 2.0;
    if distance >= radius { return 0.0; }
    let d = if distance < 0.0 { 0.0 } else { distance };
    let impact = (1.0 - (d / radius)) * exposure;
    return floor((impact * impact + impact) * 0.5 * 7.0 * radius + 1.0) as f32;
}

fn compute_explosion_damage(power: f64, distance: f64) -> f32 {
    return compute_explosion_damage_with_exposure(power, distance, 1.0);
}

// Vanilla Java 26.3 difficulty scaling for explosion damage to players:
// Peaceful (0) = 0, Easy (1) = min(dmg/2 + 1, dmg), Normal (2) = dmg, Hard (3) = dmg * 1.5.
fn scale_explosion_damage_for_difficulty(raw_dmg: f64, difficulty: i32) -> f64 {
    if raw_dmg <= 0.0 { return 0.0; }
    return match difficulty {
        0 => 0.0,
        1 => min(raw_dmg * 0.5 + 1.0, raw_dmg),
        3 => raw_dmg * 1.5,
        _ => raw_dmg,
    };
}

// Vanilla Java 26.3 Blast Protection explosion knockback resistance:
// Each level reduces explosion knockback by 15% (clamped to [0.0, 1.0]).
fn explosion_knockback_scale(blast_protection_epf: i32) -> f64 {
    let bp_lvl = if blast_protection_epf > 0 { blast_protection_epf / 2 } else { 0 };
    let scale = 1.0 - (bp_lvl as f64) * 0.15;
    return if scale < 0.0 { 0.0 } else { scale };
}

// Checks whether the ray from (x0,y0,z0) to (x1,y1,z1) is unobstructed by solid blocks in `dim`.
fn ray_unobstructed_dim(
    w:   world::World&,
    dim: i32,
    x0:  f64, y0: f64, z0: f64,
    x1:  f64, y1: f64, z1: f64,
) -> bool {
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
    let dx = tx - bx0;
    let dy = ty - by0;
    let dz = tz - bz0;
    if dx >= -15 && dx <= 15 && dy >= -15 && dy <= 15 && dz >= -15 && dz <= 15 {
        let bit_idx = ((dx + 15) * 31 + (dy + 15)) * 31 + (dz + 15);
        let byte_idx = (bit_idx >> 3) as i64;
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
    let radius = (power as f64) * 2.0;
    var res = ExplosionResult {
        x:      cx,
        y:      cy,
        z:      cz,
        power:  power,
        radius: radius,
        dim:    dim,
    };
    if power <= 0.0 { return res; }

    // Phase 1 (Vanilla ServerExplosion.calculateExplodedPositions):
    // Cast all 1,352 rays on the 16x16x16 cube surface against the immutable pre-explosion world,
    // collecting unique destructible block positions without mutating blocks yet.
    var to_destroy: BlockHit[>..] = [];
    if break_blocks {
        let bx0 = floor(cx) as i32;
        let by0 = floor(cy) as i32;
        let bz0 = floor(cz) as i32;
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
                    var intensity = power * (0.7 + tnt_rand_unit(ray_rng) * 0.6);
                    var px = cx;
                    var py = cy;
                    var pz = cz;
                    while intensity > 0.0 {
                        let tx = floor(px) as i32;
                        let ty = floor(py) as i32;
                        let tz = floor(pz) as i32;
                        if ty < chunk::MIN_Y || ty > chunk::MAX_Y { break; }
                        let bid = world::get_block_dim(w, dim, tx, ty, tz);
                        if !blocks::is_air_like(bid) {
                            let bpr = blocks::props(bid);
                            if bpr.hardness < 0.0 {
                                break; // Bedrock / barrier / unbreakable stops the ray completely
                            }
                            intensity -= ((bpr.resistance as f64) + 0.3) * 0.3;
                            if intensity > 0.0 && !bpr.liquid {
                                record_explosion_block_hit(to_destroy, seen, bx0, by0, bz0, tx, ty, tz);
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

        let fdx = px - cx;
        let fdy = py - cy;
        let fdz = pz - cz;
        let dist = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
        if dist >= radius { continue; }

        let exposure = calc_aabb_exposure_dim(w, dim, cx, cy, cz, px - 0.3, py, pz - 0.3, px + 0.3, py + PLAYER_HEIGHT, pz + 0.3);
        if exposure <= 0.0 { continue; }

        let impact = (1.0 - (dist / radius)) * exposure;
        let raw_dmg: f64 = compute_explosion_damage_with_exposure(power, dist, exposure);
        let eye_h = if p.sneaking { PLAYER_SNEAK_EYE_Y } else { PLAYER_EYE_HEIGHT };
        let dir_x = px - cx;
        let dir_y = (py + eye_h) - cy;
        let dir_z = pz - cz;
        let dlen = sqrt(dir_x * dir_x + dir_y * dir_y + dir_z * dir_z);
        let nx = if dlen > 0.0001 { dir_x / dlen } else { 0.0 };
        let ny = if dlen > 0.0001 { dir_y / dlen } else { 1.0 };
        let nz = if dlen > 0.0001 { dir_z / dlen } else { 0.0 };
        let bp_epf = p.blast_protection_epf;
        let kb_scale = explosion_knockback_scale(bp_epf);
        let kx = nx * impact * kb_scale;
        let ky = ny * impact * kb_scale;
        let kz = nz * impact * kb_scale;

        player::record_damage_cause(p, "explosion", "");
        let dealt = player::apply_damage_with_epf(p, raw_dmg, false, false, bp_epf);
        if !(p.gamemode == 1 && p.flying) {
            p.push_vx += kx;
            p.push_vy += ky;
            p.push_vz += kz;
        }
        if dealt > 0.0 {
            p.pending_hurt = true;
            p.pending_hurt_yaw = 0.0;
            p.pending_kb = true;
            p.pending_kb_x = kx;
            p.pending_kb_y = ky;
            p.pending_kb_z = kz;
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
            let mob_eid = m.entity_id;
            let fdx = mx - cx;
            let fdy = my - cy;
            let fdz = mz - cz;
            let dist = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
            if dist >= radius { continue; }

            let hw = mw * 0.5;
            let exposure = calc_aabb_exposure_dim(w, dim, cx, cy, cz, mx - hw, my, mz - hw, mx + hw, my + mh, mz + hw);
            if exposure <= 0.0 { continue; }

            let impact = (1.0 - (dist / radius)) * exposure;
            let raw_dmg: f64 = compute_explosion_damage_with_exposure(power, dist, exposure);
            let dir_x = mx - cx;
            let dir_y = (my + mh * 0.85) - cy;
            let dir_z = mz - cz;
            let dlen = sqrt(dir_x * dir_x + dir_y * dir_y + dir_z * dir_z);
            let nx = if dlen > 0.0001 { dir_x / dlen } else { 0.0 };
            let ny = if dlen > 0.0001 { dir_y / dlen } else { 1.0 };
            let nz = if dlen > 0.0001 { dir_z / dlen } else { 0.0 };
            let kx = nx * impact;
            let ky = ny * impact;
            let kz = nz * impact;

            let _, _, _ = mob::damage_mob_with_kb(mstore, mi, raw_dmg as f32, kx, kz);
            if res.mobs.len < 64 {
                res.mobs.push(MobExplosionHit {
                    mob_idx:   mi,
                    entity_id: mob_eid,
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

    // Phase 3 (Vanilla ServerExplosion.interactWithBlocks):
    // Apply collected block destructions and chain-ignite hit TNT blocks.
    for b in to_destroy {
        let bid = world::get_block_dim(w, dim, b.x, b.y, b.z);
        if blocks::is_air_like(bid) { continue; }
        world::set_block_dim(w, dim, b.x, b.y, b.z, blocks::AIR);
        if bid == blocks::TNT && res.tnt_ignitions.len < 64 {
            res.tnt_ignitions.push(b);
        }
        if res.blocks.len < 512 {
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
        let q_dim = if q.dim != world::DIM_OVERWORLD { q.dim } else { queued_explosion_dim(mstore, q.mob_id) };
        let _ = explode_detailed_dim(w, q_dim, pmgr, mstore, q.x, q.y, q.z, q.power, break_blocks);
        var q_out = q;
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
