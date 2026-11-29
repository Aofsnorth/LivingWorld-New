// Vanilla 3D AABB ray-exposure & blast-resistance explosions.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.mob;
import entity.combat_sim.types;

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
        var ray_rng: u64 = ((bx0 as! u64) * 73856093) ^ ((by0 as! u64) * 19349663) ^ ((bz0 as! u64) * 83492791) ^ 0x9E3779B97F4A7C15;
        // Destroy origin block if breakable and resistance allows
        let orig_id = world::get_block(w, bx0, by0, bz0);
        if !blocks::is_air_like(orig_id) {
            let opr = blocks::props(orig_id);
            if opr.hardness >= 0.0 && !opr.liquid && ((opr.resistance as f64) + 0.3) * 0.3 < power {
                world::set_block(w, bx0, by0, bz0, blocks::AIR);
                if orig_id == blocks::TNT && res.tnt_ignitions.len < 64 {
                    res.tnt_ignitions.push(BlockHit { x: bx0, y: by0, z: bz0 });
                }
                if res.blocks.len < 512 { res.blocks.push(BlockHit { x: bx0, y: by0, z: bz0 }); }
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
                        let bid = world::get_block(w, tx, ty, tz);
                        if !blocks::is_air_like(bid) {
                            let bpr = blocks::props(bid);
                            if bpr.hardness < 0.0 {
                                break; // Bedrock / barrier / unbreakable stops the ray completely
                            }
                            intensity -= ((bpr.resistance as f64) + 0.3) * 0.3;
                            if intensity > 0.0 && !bpr.liquid {
                                world::set_block(w, tx, ty, tz, blocks::AIR);
                                if bid == blocks::TNT && res.tnt_ignitions.len < 64 {
                                    res.tnt_ignitions.push(BlockHit { x: tx, y: ty, z: tz });
                                }
                                if res.blocks.len < 512 { res.blocks.push(BlockHit { x: tx, y: ty, z: tz }); }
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
        let bp_epf = pmgr.players[pi].blast_protection_epf;
        let bp_lvl = if bp_epf > 0 { bp_epf / 2 } else { 0 };
        var kb_scale = 1.0 - (bp_lvl as f64) * 0.15;
        if kb_scale < 0.2 { kb_scale = 0.2; }
        let kx = nx * impact * kb_scale;
        let ky = (ny * impact + 0.3 * exposure) * kb_scale;
        let kz = nz * impact * kb_scale;

        player::record_damage_cause(pmgr.players[pi], "explosion", "");
        let dealt = player::apply_damage_with_epf(pmgr.players[pi], raw_dmg, false, false, bp_epf);
        pmgr.players[pi].push_vx += kx;
        pmgr.players[pi].push_vy += ky;
        pmgr.players[pi].push_vz += kz;
        if dealt > 0.0 {
            pmgr.players[pi].pending_hurt = true;
            pmgr.players[pi].pending_hurt_yaw = 0.0;
            pmgr.players[pi].pending_kb = true;
            pmgr.players[pi].pending_kb_x = kx;
            pmgr.players[pi].pending_kb_y = ky;
            pmgr.players[pi].pending_kb_z = kz;
        }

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
        let _ = explode_detailed(w, pmgr, mstore, q.x, q.y, q.z, q.power, break_blocks);
        out.push(q);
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

fn tnt_next_rng(state: u64&) -> u64 {
    state = state * 6364136223846793005 + 1442695040888963407;
    return state;
}

fn tnt_rand_unit(state: u64&) -> f64 {
    let v = (tnt_next_rng(state) >> 11) & 0x1FFFFF;
    return v / 2097152.0;
}

// Removes the TNT block at (bx, by, bz) and spawns a PrimedTnt entity with vanilla
// upward/random pop velocity and the requested fuse (defaults to 80 ticks if <= 0).
fn spawn_primed_tnt(
    store:      PrimedTntStore&,
    w:          world::World&,
    bx:         i32,
    by:         i32,
    bz:         i32,
    fuse_ticks: i32,
) -> i32 {
    if world::get_block(w, bx, by, bz) == blocks::TNT {
        world::set_block(w, bx, by, bz, blocks::AIR);
    }
    let id = store.next_id;
    store.next_id++;
    let angle = tnt_rand_unit(store.rng_state) * 6.283185307179586;
    let vx = -sin(angle) * TNT_POP_HORIZ;
    let vz = -cos(angle) * TNT_POP_HORIZ;
    let fuse = if fuse_ticks > 0 { fuse_ticks } else { TNT_DEFAULT_FUSE };
    store.items.push(PrimedTnt {
        id:         id,
        x:          bx + 0.5,
        y:          by,
        z:          bz + 0.5,
        vx:         vx,
        vy:         TNT_POP_VY,
        vz:         vz,
        fuse_ticks: fuse,
        on_ground:  false,
        alive:      true,
    });
    return id;
}

// Primed TNT spawned by player (Flint & Steel / Fire Charge) or redstone: 80-tick (4.0s) fuse.
fn spawn_primed_tnt_default(store: PrimedTntStore&, w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return spawn_primed_tnt(store, w, bx, by, bz, TNT_DEFAULT_FUSE);
}

// Primed TNT chain-ignited by another explosion: random 10..30 tick fuse (vanilla).
fn spawn_primed_tnt_chain(store: PrimedTntStore&, w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    let span = (TNT_CHAIN_MAX_FUSE - TNT_CHAIN_MIN_FUSE + 1) as u64;
    let r = (tnt_next_rng(store.rng_state) >> 16) % span;
    let fuse = TNT_CHAIN_MIN_FUSE + (r as i32);
    return spawn_primed_tnt(store, w, bx, by, bz, fuse);
}

fn tnt_aabb_hits_solid(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - TNT_HALF_WIDTH) as i32;
    let max_x = floor(x + TNT_HALF_WIDTH) as i32;
    let min_y = floor(y) as i32;
    let max_y = floor(y + TNT_HEIGHT - 0.001) as i32;
    let min_z = floor(z - TNT_HALF_WIDTH) as i32;
    let max_z = floor(z + TNT_HALF_WIDTH) as i32;
    var by = min_y;
    while by <= max_y {
        var bz = min_z;
        while bz <= max_z {
            var bx = min_x;
            while bx <= max_x {
                if by >= chunk::MIN_Y && by <= chunk::MAX_Y {
                    if blocks::is_solid(world::get_block(w, bx, by, bz)) {
                        return true;
                    }
                }
                bx++;
            }
            bz++;
        }
        by++;
    }
    return false;
}

// Advances all live Primed TNT entities by 1 tick (gravity, block collision, drag, fuse countdown).
// Detonated TNT executes a power=4.0 explosion, chain-ignites any hit TNT blocks with 10..30t fuses,
// and appends each ExplosionResult to `out_explosions`. Returns number of detonations this tick.
fn tick_primed_tnt(
    store:          PrimedTntStore&,
    w:              world::World&,
    pmgr:           player::Manager&,
    mstore:         mob::Store&,
    out_explosions: ExplosionResult[>..]&,
) -> i32 {
    var detonated: i32 = 0;
    let initial_len = store.items.len;
    var i: i64 = 0;
    while i < initial_len {
        if !store.items[i].alive {
            i++;
            continue;
        }
        // 1. Gravity
        store.items[i].vy -= TNT_GRAVITY;

        // 2. Axis-separated solid-block AABB collision (Y, X, Z)
        let ny = store.items[i].y + store.items[i].vy;
        if tnt_aabb_hits_solid(w, store.items[i].x, ny, store.items[i].z) {
            if store.items[i].vy < 0.0 {
                let landed_y = floor(ny) + 1.0;
                if !tnt_aabb_hits_solid(w, store.items[i].x, landed_y, store.items[i].z) {
                    store.items[i].y = landed_y;
                }
                store.items[i].on_ground = true;
            }
            store.items[i].vy = 0.0;
        } else {
            store.items[i].y = ny;
            store.items[i].on_ground = false;
        }

        let nx = store.items[i].x + store.items[i].vx;
        if tnt_aabb_hits_solid(w, nx, store.items[i].y, store.items[i].z) {
            store.items[i].vx = 0.0;
        } else {
            store.items[i].x = nx;
        }

        let nz = store.items[i].z + store.items[i].vz;
        if tnt_aabb_hits_solid(w, store.items[i].x, store.items[i].y, nz) {
            store.items[i].vz = 0.0;
        } else {
            store.items[i].z = nz;
        }

        // 3. Air drag & ground friction
        store.items[i].vx *= TNT_AIR_DRAG;
        store.items[i].vy *= TNT_AIR_DRAG;
        store.items[i].vz *= TNT_AIR_DRAG;
        if store.items[i].on_ground {
            store.items[i].vx *= TNT_GROUND_FRICTION;
            store.items[i].vz *= TNT_GROUND_FRICTION;
            store.items[i].vy *= -0.5;
        }

        // 4. Fuse countdown & detonation
        store.items[i].fuse_ticks--;
        if store.items[i].fuse_ticks <= 0 {
            let ex = store.items[i].x;
            let ey = store.items[i].y + 0.0625;
            let ez = store.items[i].z;
            store.items[i].alive = false;
            let res = explode_detailed(w, pmgr, mstore, ex, ey, ez, TNT_POWER, true);
            for tnt_hit in res.tnt_ignitions {
                let _ = spawn_primed_tnt_chain(store, w, tnt_hit.x, tnt_hit.y, tnt_hit.z);
            }
            out_explosions.push(res);
            detonated++;
        }
        i++;
    }
    return detonated;
}

// Returns count of Primed TNT entries that are still alive or awaiting despawn sync.
fn active_tnt_count(store: PrimedTntStore&) -> i32 {
    var cnt: i32 = 0;
    for t in store.items {
        if t.alive || (t.spawned_net && !t.despawn_notified) {
            cnt++;
        }
    }
    return cnt;
}

// Removes finished & despawn-notified Primed TNT entries from the store.
fn compact_primed_tnt(store: PrimedTntStore&) {
    var widx: i64 = 0;
    for i in store.items.len {
        let keep = store.items[i].alive || (store.items[i].spawned_net && !store.items[i].despawn_notified);
        if keep {
            if widx != i {
                store.items[widx] = store.items[i];
            }
            widx++;
        }
    }
    while store.items.len > widx {
        let _ = store.items.pop();
    }
}
