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

import entity.combat_sim.explosions_core;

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
            let ey = store.items[i].y + TNT_HEIGHT * 0.0625;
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
