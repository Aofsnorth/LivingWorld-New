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

// Bounded compatibility lookup for legacy ID-only callers (`crossplay::sync_*_primed_tnt_dim`
// and `test_vanilla_parity.goose:2299,2305,2310`). Authoritative dimension lives strictly on
// `PrimedTnt.dim`; `tick_primed_tnt` reads `t.dim` directly and never lets this cache override it.
const TNT_DIM_CACHE_MAX: i64 = 512;

struct TntDimEntry {
    id:  i32,
    dim: i32,
}

var g_tnt_dims: TntDimEntry[>..] = [];

fn primed_tnt_dim(tnt_id: i32) -> i32 {
    for e in g_tnt_dims {
        if e.id == tnt_id { return e.dim; }
    }
    for t in g_primed_tnt.items {
        if (t.alive || (t.spawned_net && !t.despawn_notified)) && t.id == tnt_id {
            return t.dim;
        }
    }
    return world::DIM_OVERWORLD;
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
    if g_tnt_dims.len >= TNT_DIM_CACHE_MAX {
        var j: i64 = 1;
        while j < g_tnt_dims.len {
            g_tnt_dims[j - 1] = g_tnt_dims[j];
            j++;
        }
        g_tnt_dims[g_tnt_dims.len - 1] = TntDimEntry { id: tnt_id, dim: dim };
        return;
    }
    g_tnt_dims.push(TntDimEntry { id: tnt_id, dim: dim });
}

fn is_tnt_id_in_use(store: PrimedTntStore&, id: i32) -> bool {
    for t in store.items {
        if (t.alive || (t.spawned_net && !t.despawn_notified)) && t.id == id {
            return true;
        }
    }
    return false;
}

fn alloc_tnt_id(store: PrimedTntStore&) -> i32 {
    let span = TNT_EID_MAX - TNT_EID_MIN + 1;
    var tries: i32 = 0;
    while tries < span {
        if store.next_id < TNT_EID_MIN || store.next_id > TNT_EID_MAX {
            store.next_id = TNT_EID_MIN;
        }
        let id = store.next_id;
        store.next_id = if id >= TNT_EID_MAX { TNT_EID_MIN } else { id + 1 };
        if !is_tnt_id_in_use(store, id) {
            return id;
        }
        tries++;
    }
    let fallback = if store.next_id >= TNT_EID_MIN && store.next_id <= TNT_EID_MAX {
        store.next_id
    } else {
        TNT_EID_MIN
    };
    store.next_id = if fallback >= TNT_EID_MAX { TNT_EID_MIN } else { fallback + 1 };
    return fallback;
}

// Removes the TNT block at (bx, by, bz) in `dim` and spawns a PrimedTnt entity with vanilla
// upward/random pop velocity and the requested fuse (defaults to 80 ticks if <= 0).
// Returns -1 without removing the block if `TNT_MAX_ACTIVE` is already reached.
fn spawn_primed_tnt_dim(
    store:      PrimedTntStore&,
    w:          world::World&,
    dim:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    fuse_ticks: i32,
) -> i32 {
    if active_tnt_count(store) >= TNT_MAX_ACTIVE {
        return -1;
    }
    let d_min_y = combat_dim_min_y(dim);
    let d_max_y = combat_dim_max_y(dim);
    if by >= d_min_y && by <= d_max_y {
        if world::get_block_dim(w, dim, bx, by, bz) == blocks::TNT {
            world::set_block_dim(w, dim, bx, by, bz, blocks::AIR);
        }
    }
    let id = alloc_tnt_id(store);
    set_primed_tnt_dim(id, dim);
    let angle = tnt_rand_unit(store.rng_state) * 6.283185307179586;
    let vx = -sin(angle) * TNT_POP_HORIZ;
    let vz = -cos(angle) * TNT_POP_HORIZ;
    let fuse = if fuse_ticks > 0 {
        if fuse_ticks > 32767 { 32767 } else { fuse_ticks }
    } else {
        TNT_DEFAULT_FUSE
    };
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

// Primed TNT chain-ignited by another explosion in `dim`: random 10..29 tick fuse (vanilla: nextInt(20) + 10).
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

// Primed TNT chain-ignited by another explosion: random 10..29 tick fuse (vanilla: nextInt(20) + 10).
fn spawn_primed_tnt_chain(store: PrimedTntStore&, w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return spawn_primed_tnt_chain_dim(store, w, world::DIM_OVERWORLD, bx, by, bz);
}

fn tnt_aabb_hits_solid_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    let min_x = safe_floor_i32(x - TNT_HALF_WIDTH);
    let max_x = safe_floor_i32(x + TNT_HALF_WIDTH);
    let min_y = safe_floor_i32(y);
    let max_y = safe_floor_i32(y + TNT_HEIGHT - 0.001);
    let min_z = safe_floor_i32(z - TNT_HALF_WIDTH);
    let max_z = safe_floor_i32(z + TNT_HALF_WIDTH);
    if (max_x as i64) - min_x > 4
        || (max_y as i64) - min_y > 4
        || (max_z as i64) - min_z > 4 {
        return false;
    }
    let d_min_y = combat_dim_min_y(dim);
    let d_max_y = combat_dim_max_y(dim);
    var by = min_y;
    while by <= max_y {
        if by >= d_min_y && by <= d_max_y {
            var bz = min_z;
            while bz <= max_z {
                var bx = min_x;
                while bx <= max_x {
                    if blocks::is_solid(world::get_block_dim(w, dim, bx, by, bz)) {
                        return true;
                    }
                    if bx == COMBAT_I32_MAX { break; }
                    bx++;
                }
                if bz == COMBAT_I32_MAX { break; }
                bz++;
            }
        }
        if by == COMBAT_I32_MAX { break; }
        by++;
    }
    return false;
}

// Applies vanilla Java 26.3 explosion ray-exposure knockback to other live PrimedTnt entities
// in `dim` (enabling TNT cannons). Must run before Phase 3 breaks shielding blocks.
fn apply_explosion_tnt_knockback_dim(
    store:   PrimedTntStore&,
    w:       world::World&,
    dim:     i32,
    skip_id: i32,
    cx:      f64,
    cy:      f64,
    cz:      f64,
    power:   f32,
) {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz)
        || !is_finite(power as f64) || !(power > 0.0) {
        return;
    }
    let clamped_power: f32 = if power > EXPLOSION_MAX_POWER { EXPLOSION_MAX_POWER } else { power };
    let radius = (clamped_power as f64) * 2.0;
    if !is_finite(radius) || !(radius > 0.0) { return; }
    for j in store.items.len {
        if j >= store.items.len { break; }
        let other .= store.items[j];
        if !other.alive || other.id == skip_id || other.dim != dim { continue; }
        if !is_finite(other.x) || !is_finite(other.y) || !is_finite(other.z) { continue; }
        let fdx = other.x - cx;
        let fdy = other.y - cy;
        let fdz = other.z - cz;
        let dist = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
        if !is_finite(dist) || !(dist < radius) { continue; }
        let exposure = calc_aabb_exposure_dim(
            w, dim, cx, cy, cz,
            other.x - TNT_HALF_WIDTH, other.y, other.z - TNT_HALF_WIDTH,
            other.x + TNT_HALF_WIDTH, other.y + TNT_HEIGHT, other.z + TNT_HALF_WIDTH,
        );
        if !is_finite(exposure) || !(exposure > 0.0) { continue; }
        let impact = (1.0 - (dist / radius)) * exposure;
        if !is_finite(impact) || !(impact > 0.0) { continue; }
        // Vanilla ServerExplosion.hurtEntities: PrimedTnt uses feet Y rather than LivingEntity eye Y.
        let dlen = dist;
        let nx = if dlen > 0.0001 { fdx / dlen } else { 0.0 };
        let ny = if dlen > 0.0001 { fdy / dlen } else { 1.0 };
        let nz = if dlen > 0.0001 { fdz / dlen } else { 0.0 };
        let kx = nx * impact;
        let ky = ny * impact;
        let kz = nz * impact;
        if is_finite(kx) && is_finite(ky) && is_finite(kz) {
            let nvx = (if is_finite(other.vx) { other.vx } else { 0.0 }) + kx;
            let nvy = (if is_finite(other.vy) { other.vy } else { 0.0 }) + ky;
            let nvz = (if is_finite(other.vz) { other.vz } else { 0.0 }) + kz;
            if is_finite(nvx) && is_finite(nvy) && is_finite(nvz) {
                other.vx = nvx;
                other.vy = nvy;
                other.vz = nvz;
                if ky > 0.0 { other.on_ground = false; }
            }
        }
    }
}

fn tnt_aabb_hits_solid(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return tnt_aabb_hits_solid_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Advances all live Primed TNT entities by 1 tick (gravity, block collision, drag, fuse countdown).
// Detonated TNT executes a power=4.0 explosion, chain-ignites any hit TNT blocks with 10..29t fuses,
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
        let t_dim = t.dim;
        if !is_finite(t.x) || !is_finite(t.y) || !is_finite(t.z)
            || !is_finite(t.vx) || !is_finite(t.vy) || !is_finite(t.vz)
            || t.y < combat_dim_min_y(t_dim) - 64.0 {
            let tid_bad = t.id;
            let needs_despawn = t.spawned_net && !t.despawn_notified;
            t.alive = false;
            if !needs_despawn {
                clear_primed_tnt_dim(tid_bad);
            }
            i++;
            continue;
        }
        // 1. Gravity
        t.vy -= TNT_GRAVITY;

        // 2. Axis-separated solid-block AABB collision (Y, X, Z)
        let ny = t.y + t.vy;
        if !is_finite(ny) {
            t.vy = 0.0;
            t.on_ground = false;
        } else if tnt_aabb_hits_solid_dim(w, t_dim, t.x, ny, t.z) {
            if t.vy < 0.0 {
                let landed_y = floor(ny) + 1.0;
                if is_finite(landed_y) && !tnt_aabb_hits_solid_dim(w, t_dim, t.x, landed_y, t.z) {
                    t.y = landed_y;
                }
                t.on_ground = true;
            } else {
                t.on_ground = false;
            }
            t.vy = 0.0;
        } else {
            t.y = ny;
            t.on_ground = false;
        }

        let nx = t.x + t.vx;
        if !is_finite(nx) || tnt_aabb_hits_solid_dim(w, t_dim, nx, t.y, t.z) {
            t.vx = 0.0;
        } else {
            t.x = nx;
        }

        let nz = t.z + t.vz;
        if !is_finite(nz) || tnt_aabb_hits_solid_dim(w, t_dim, t.x, t.y, nz) {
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

        // 4. Fuse countdown & detonation (bounded by TNT_MAX_DETONATIONS_TICK per tick)
        t.fuse_ticks--;
        if t.fuse_ticks <= 0 {
            if detonated >= TNT_MAX_DETONATIONS_TICK {
                t.fuse_ticks = 1;
                i++;
                continue;
            }
            let tid = t.id;
            let needs_net_despawn = t.spawned_net && !t.despawn_notified;
            let ex = t.x;
            let ey = t.y + TNT_HEIGHT * 0.0625;
            let ez = t.z;
            t.alive = false;
            apply_explosion_tnt_knockback_dim(store, w, t_dim, tid, ex, ey, ez, TNT_POWER);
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
