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

// Side-table tracking non-Overworld dimensions per PrimedTnt.id for legacy ID-only callers
// (`primed_tnt_dim`/`set_primed_tnt_dim`); authoritative dimension is also stored in `t.dim`.
struct TntDimEntry {
    id:  i32,
    dim: i32,
}

var g_tnt_dims: TntDimEntry[>..] = [];

fn primed_tnt_dim_or(tnt_id: i32, fallback_dim: i32) -> i32 {
    for e in g_tnt_dims {
        if e.id == tnt_id { return e.dim; }
    }
    return fallback_dim;
}

fn primed_tnt_dim(tnt_id: i32) -> i32 {
    return primed_tnt_dim_or(tnt_id, world::DIM_OVERWORLD);
}

fn clear_primed_tnt_dim(tnt_id: i32) {
    var i: i64 = 0;
    while i < g_tnt_dims.len {
        if g_tnt_dims[i].id == tnt_id {
            let last = g_tnt_dims.len - 1;
            if i != last {
                g_tnt_dims[i] = g_tnt_dims[last];
            }
            let _ = g_tnt_dims.pop();
            return;
        }
        i++;
    }
}

fn set_primed_tnt_dim(tnt_id: i32, dim: i32) {
    if dim == world::DIM_OVERWORLD {
        clear_primed_tnt_dim(tnt_id);
        return;
    }
    for &e in g_tnt_dims {
        if e.id == tnt_id {
            e.dim = dim;
            return;
        }
    }
    g_tnt_dims.push(TntDimEntry { id: tnt_id, dim: dim });
}

// Removes the TNT block at (bx, by, bz) in `dim` and spawns a PrimedTnt entity with vanilla
// upward/random pop velocity and the requested fuse (defaults to 80 ticks if <= 0).
fn spawn_primed_tnt_dim(
    store:      PrimedTntStore&,
    w:          world::World&,
    dim:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    fuse_ticks: i32,
) -> i32 {
    if world::get_block_dim(w, dim, bx, by, bz) == blocks::TNT {
        world::set_block_dim(w, dim, bx, by, bz, blocks::AIR);
    }
    let id = store.next_id;
    store.next_id++;
    set_primed_tnt_dim(id, dim);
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
        dim:        dim,
    });
    return id;
}

// Removes the TNT block at (bx, by, bz) and spawns a PrimedTnt entity (Overworld default).
fn spawn_primed_tnt(
    store:      PrimedTntStore&,
    w:          world::World&,
    bx:         i32,
    by:         i32,
    bz:         i32,
    fuse_ticks: i32,
) -> i32 {
    return spawn_primed_tnt_dim(store, w, world::DIM_OVERWORLD, bx, by, bz, fuse_ticks);
}

// Primed TNT spawned by player (Flint & Steel / Fire Charge) or redstone in `dim`: 80-tick (4.0s) fuse.
fn spawn_primed_tnt_default_dim(
    store: PrimedTntStore&,
    w:     world::World&,
    dim:   i32,
    bx:    i32,
    by:    i32,
    bz:    i32,
) -> i32 {
    return spawn_primed_tnt_dim(store, w, dim, bx, by, bz, TNT_DEFAULT_FUSE);
}

// Primed TNT spawned by player (Flint & Steel / Fire Charge) or redstone: 80-tick (4.0s) fuse.
fn spawn_primed_tnt_default(store: PrimedTntStore&, w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return spawn_primed_tnt_default_dim(store, w, world::DIM_OVERWORLD, bx, by, bz);
}

// Primed TNT chain-ignited by another explosion in `dim`: random 10..30 tick fuse (vanilla).
fn spawn_primed_tnt_chain_dim(
    store: PrimedTntStore&,
    w:     world::World&,
    dim:   i32,
    bx:    i32,
    by:    i32,
    bz:    i32,
) -> i32 {
    let span = (TNT_CHAIN_MAX_FUSE - TNT_CHAIN_MIN_FUSE + 1) as u64;
    let r = (tnt_next_rng(store.rng_state) >> 16) % span;
    let fuse = TNT_CHAIN_MIN_FUSE + (r as i32);
    return spawn_primed_tnt_dim(store, w, dim, bx, by, bz, fuse);
}

// Primed TNT chain-ignited by another explosion: random 10..30 tick fuse (vanilla).
fn spawn_primed_tnt_chain(store: PrimedTntStore&, w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return spawn_primed_tnt_chain_dim(store, w, world::DIM_OVERWORLD, bx, by, bz);
}

fn tnt_aabb_hits_solid_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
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
                    if blocks::is_solid(world::get_block_dim(w, dim, bx, by, bz)) {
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

fn tnt_aabb_hits_solid(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return tnt_aabb_hits_solid_dim(w, world::DIM_OVERWORLD, x, y, z);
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
    while i < initial_len && i < store.items.len {
        let t .= store.items[i];
        if !t.alive {
            i++;
            continue;
        }
        let t_dim = primed_tnt_dim_or(t.id, t.dim);
        t.dim = t_dim;
        // 1. Gravity
        t.vy -= TNT_GRAVITY;

        // 2. Axis-separated solid-block AABB collision (Y, X, Z)
        let ny = t.y + t.vy;
        if tnt_aabb_hits_solid_dim(w, t_dim, t.x, ny, t.z) {
            if t.vy < 0.0 {
                let landed_y = floor(ny) + 1.0;
                if !tnt_aabb_hits_solid_dim(w, t_dim, t.x, landed_y, t.z) {
                    t.y = landed_y;
                }
                t.on_ground = true;
            }
            t.vy = 0.0;
        } else {
            t.y = ny;
            t.on_ground = false;
        }

        let nx = t.x + t.vx;
        if tnt_aabb_hits_solid_dim(w, t_dim, nx, t.y, t.z) {
            t.vx = 0.0;
        } else {
            t.x = nx;
        }

        let nz = t.z + t.vz;
        if tnt_aabb_hits_solid_dim(w, t_dim, t.x, t.y, nz) {
            t.vz = 0.0;
        } else {
            t.z = nz;
        }

        // 3. Air drag & ground friction
        t.vx *= TNT_AIR_DRAG;
        t.vy *= TNT_AIR_DRAG;
        t.vz *= TNT_AIR_DRAG;
        if t.on_ground {
            t.vx *= TNT_GROUND_FRICTION;
            t.vz *= TNT_GROUND_FRICTION;
            t.vy *= -0.5;
        }

        // 4. Fuse countdown & detonation
        t.fuse_ticks--;
        if t.fuse_ticks <= 0 {
            let tid = t.id;
            let needs_net_despawn = t.spawned_net && !t.despawn_notified;
            let ex = t.x;
            let ey = t.y + TNT_HEIGHT * 0.0625;
            let ez = t.z;
            t.alive = false;
            var res = explode_detailed_dim(w, t_dim, pmgr, mstore, ex, ey, ez, TNT_POWER, true);
            res.dim = t_dim;
            for tnt_hit in res.tnt_ignitions {
                let _ = spawn_primed_tnt_chain_dim(store, w, t_dim, tnt_hit.x, tnt_hit.y, tnt_hit.z);
            }
            if !needs_net_despawn {
                clear_primed_tnt_dim(tid);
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
        } else {
            clear_primed_tnt_dim(store.items[i].id);
        }
    }
    while store.items.len > widx {
        let _ = store.items.pop();
    }
}
