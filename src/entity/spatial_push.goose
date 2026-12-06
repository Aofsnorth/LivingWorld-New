// O(N) Cache-Friendly Spatial Hash Grid (CSR) for collision pushing and interest-management queries.
//
// Invariants:
// - `GRID_BUCKETS` (256) is a power of two (`GRID_MASK = 255`, `OCC_WORDS = 4`), so `cell_hash`
//   always maps any signed (cx, cz) into [0, GRID_BUCKETS) with zero 3x3 neighborhood collisions.
// - `resolve_pushes_csr` requires `sorted.len == bodies.len` and resolves each unordered pair
//   (i < j) symmetrically once; `PlayerPushScratch` is reused across ticks without allocation.
namespace spatial;

import std;
import math;
import entity.player;

const GRID_BUCKETS:  i64 = 256;
const GRID_MASK:     u64 = 255;
const OCC_WORDS:     i64 = 4;
const CELL_SIZE:     f64 = 2.0;
const INV_CELL_SIZE: f64 = 0.5;
const HASH_P1:       u64 = 73856093;
const HASH_P2:       u64 = 19349663;

// Player-to-player push tuning (1:1 with LivingWorld internal/shared/constants/gameplay/physics.go).
const PUSH_TICK_HZ:      i32 = 10;
const PUSH_RADIUS:       f64 = 0.6;
const PUSH_VERTICAL:     f64 = 1.0;
const PUSH_STRENGTH:     f64 = 0.08;
const PUSH_MAX_PER_TICK: f64 = 0.4;

struct Body {
    id:     i32,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f64 = 0.3,
    push_x: f64 = 0.0,
    push_z: f64 = 0.0,
    dim:    i32 = 0,
}

struct PlayerPush {
    player_idx: i64,
    entity_id:  i32,
    vx:         f64 = 0.0,
    vy:         f64 = 0.0,
    vz:         f64 = 0.0,
}

// Compact 32-byte inline entry for contiguous CSR spatial queries (avoids random-accessing entity arrays).
struct GridEntry {
    index: i32,
    x:     f64,
    y:     f64,
    z:     f64,
}

// Compact player kinematics snapshot so inner push loops never copy full Player structs.
struct PushPlayerCompact {
    idx:       i32,
    entity_id: i32,
    on_ground: bool,
    x:         f64,
    y:         f64,
    z:         f64,
    dim:       i32 = 0,
}

// Reusable zero-allocation scratch state for hot-path player-to-player push resolution.
root struct PlayerPushScratch {
    sorted:  i32[>..<]               = [],
    compact: PushPlayerCompact[>..<] = [],
    acc_x:   f64[>..<]               = [],
    acc_z:   f64[>..<]               = [],
    touched: bool[>..<]              = [],
}

// Reusable cache-friendly CSR spatial hash grid for collision lookups and interest-management radius queries.
root struct SpatialGrid {
    cell_size:     f64               = CELL_SIZE,
    inv_cell_size: f64               = INV_CELL_SIZE,
    count:         i64               = 0,
    counts:        i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    starts:        i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    ends:          i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    occ:           u64[OCC_WORDS]    = [0; OCC_WORDS],
    entries:       GridEntry[>..<]   = [],
}

// Linear prime bitmask hash: always in [0, GRID_BUCKETS - 1] for any positive or negative cell coordinates.
// Additive mixing guarantees zero self-collisions within any 3x3 cell neighborhood and supports incremental stepping.
checkfree inline fn cell_hash(cx: i32, cz: i32) -> i64 {
    let ux = (cx as! u32) as u64;
    let uz = (cz as! u32) as u64;
    return ((ux * HASH_P1 + uz * HASH_P2) & GRID_MASK) as i64;
}

checkfree inline fn cell_coord(pos: f64) -> i32 {
    let s = pos * INV_CELL_SIZE;
    if s != s { return 0; }
    if s <= -2147483646.0 { return -2147483646; }
    if s >= 2147483646.0 { return 2147483646; }
    return floor(s) as i32;
}

checkfree inline fn cell_coord_scaled(pos: f64, inv_cell: f64) -> i32 {
    let s = pos * inv_cell;
    if s != s { return 0; }
    if s <= -2147483646.0 { return -2147483646; }
    if s >= 2147483646.0 { return 2147483646; }
    return floor(s) as i32;
}

checkfree inline fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

checkfree inline fn occ_set(occ: u64[OCC_WORDS]&, b: i64) {
    let w = (b >> 6) & 3;
    occ[w] |= (1 as u64) << ((b & 63) as u64);
}

checkfree inline fn occ_has(occ: const u64[OCC_WORDS]&, b: i64) -> bool {
    let w = (b >> 6) & 3;
    return (occ[w] & ((1 as u64) << ((b & 63) as u64))) != 0;
}

// Check-free CSR soft-collision solver: contiguous bucketed indices, 256-bit occupancy early-out,
// incremental 3x3 hash stepping, and symmetric (j > i) pair resolution (2x fewer distance checks & sqrts).
checkfree fn resolve_pushes_csr(bodies: Body[:], sorted: i32[:]) {
    let n = bodies.len;
    assert(sorted.len == n);

    var counts: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var starts: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var cursor: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var occ:    u64[OCC_WORDS]    = [0; OCC_WORDS];

    // Pass 1: reset push outputs, count bodies per bucket, and populate occupancy bitmask.
    for i in n {
        bodies[i].push_x = 0.0;
        bodies[i].push_z = 0.0;
        let b = cell_hash(cell_coord(bodies[i].x), cell_coord(bodies[i].z));
        counts[b] += 1;
        occ_set(occ, b);
    }

    // Prefix sum into contiguous bucket ranges [starts[b], cursor[b]).
    var acc: i32 = 0;
    for b in GRID_BUCKETS {
        starts[b] = acc;
        cursor[b] = acc;
        acc += counts[b];
    }

    // Pass 2: scatter body indices into contiguous CSR buckets.
    for i in n {
        let b = cell_hash(cell_coord(bodies[i].x), cell_coord(bodies[i].z));
        let dst = cursor[b] as i64;
        if dst >= 0 && dst < n {
            sorted[dst] = i as i32;
        }
        cursor[b] = (dst + 1) as i32;
    }

    // Pass 3: resolve symmetric pairs (j > i) across 3x3 neighborhood with O(1) empty-cell skip.
    for i in n {
        let bx = bodies[i].x;
        let by = bodies[i].y;
        let bz = bodies[i].z;
        let bdim = bodies[i].dim;
        let br = bodies[i].radius;
        let bid = bodies[i].id;
        var px = bodies[i].push_x;
        var pz = bodies[i].push_z;

        let cx = cell_coord(bx);
        let cz = cell_coord(bz);
        let rx0 = ((cx - 1) as! u32) * HASH_P1;
        var rz = ((cz - 1) as! u32) * HASH_P2;

        for _ in 3 {
            var h = rx0 + rz;
            for _ in 3 {
                let b = (h & GRID_MASK) as i64;
                h += HASH_P1;
                if !occ_has(occ, b) { continue; }
                let lo = starts[b] as i64;
                let hi = cursor[b] as i64;
                if lo >= 0 && hi <= n {
                    for k in lo..hi {
                        let j = sorted[k] as i64;
                        if j > i && j < n {
                            if bodies[j].dim == bdim && abs(by - bodies[j].y) < 1.8 {
                                let ox = bx - bodies[j].x;
                                let oz = bz - bodies[j].z;
                                let min_d = br + bodies[j].radius;
                                let d2 = ox * ox + oz * oz;
                                if d2 < min_d * min_d {
                                    if d2 <= 0.0001 {
                                        // Deterministic separation when two bodies overlap at the same XZ point.
                                        let bjd = bodies[j].id;
                                        let ox_i = if bid < bjd { -0.01 } else { 0.01 };
                                        let ox_j = if bjd < bid { -0.01 } else { 0.01 };
                                        let strength = (min_d - 0.01) * 0.25 / 0.01;
                                        px += ox_i * strength;
                                        bodies[j].push_x += ox_j * strength;
                                    } else {
                                        let d = sqrt(d2);
                                        let strength = (min_d - d) * 0.25 / d;
                                        let fx = ox * strength;
                                        let fz = oz * strength;
                                        px += fx;
                                        pz += fz;
                                        bodies[j].push_x -= fx;
                                        bodies[j].push_z -= fz;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            rz += HASH_P2;
        }

        bodies[i].push_x = px;
        bodies[i].push_z = pz;
    }
}

// Resolves soft collision pushes across all bodies in O(N) average time using a reusable scratch buffer.
fn resolve_pushes_with_scratch(bodies: Body[:], next: i32[>..<]&) {
    let n = bodies.len;
    next.clear();
    if n == 0 { return; }
    for _ in n { next.push(0); }
    if n < 2 { return; }
    resolve_pushes_csr(bodies, next);
}

// Resolves soft collision pushes across all bodies in O(N) average time using a flat spatial hash.
fn resolve_pushes(bodies: Body[:]) {
    var next: i32[>..<] = [];
    resolve_pushes_with_scratch(bodies, next);
}

// Check-free CSR player-to-player push core operating on compact 32-byte snapshots.
checkfree fn resolve_player_pushes_csr(
    compact: const PushPlayerCompact[:],
    sorted:  i32[:],
    acc_x:   f64[:],
    acc_z:   f64[:],
    touched: bool[:],
) {
    let m = compact.len;
    assert(sorted.len == m && acc_x.len == m && acc_z.len == m && touched.len == m);

    var counts: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var starts: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var cursor: i32[GRID_BUCKETS] = [0; GRID_BUCKETS];
    var occ:    u64[OCC_WORDS]    = [0; OCC_WORDS];

    for i in m {
        let b = cell_hash(cell_coord(compact[i].x), cell_coord(compact[i].z));
        counts[b] += 1;
        occ_set(occ, b);
    }

    var acc: i32 = 0;
    for b in GRID_BUCKETS {
        starts[b] = acc;
        cursor[b] = acc;
        acc += counts[b];
    }

    for i in m {
        let b = cell_hash(cell_coord(compact[i].x), cell_coord(compact[i].z));
        let dst = cursor[b] as i64;
        if dst >= 0 && dst < m {
            sorted[dst] = i as i32;
        }
        cursor[b] = (dst + 1) as i32;
    }

    let rad2 = PUSH_RADIUS * PUSH_RADIUS;
    for i in m {
        let ax = compact[i].x;
        let ay = compact[i].y;
        let az = compact[i].z;
        let a_ground = compact[i].on_ground;
        let a_dim = compact[i].dim;
        let a_eid = compact[i].entity_id;
        var lx = acc_x[i];
        var lz = acc_z[i];
        var lt = touched[i];

        let cx = cell_coord(ax);
        let cz = cell_coord(az);
        let rx0 = ((cx - 1) as! u32) * HASH_P1;
        var rz = ((cz - 1) as! u32) * HASH_P2;

        for _ in 3 {
            var h = rx0 + rz;
            for _ in 3 {
                let b = (h & GRID_MASK) as i64;
                h += HASH_P1;
                if !occ_has(occ, b) { continue; }
                let lo = starts[b] as i64;
                let hi = cursor[b] as i64;
                if lo >= 0 && hi <= m {
                    for k in lo..hi {
                        let j = sorted[k] as i64;
                        if j > i && j < m {
                            if compact[j].dim == a_dim && abs(compact[j].y - ay) < PUSH_VERTICAL {
                                let pdx = compact[j].x - ax;
                                let pdz = compact[j].z - az;
                                let dist_sq = pdx * pdx + pdz * pdz;
                                if dist_sq < 0.000001 {
                                    let dir = if a_eid < compact[j].entity_id { 1.0 } else { -1.0 };
                                    let vx = clamp_f64(dir * PUSH_STRENGTH, -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
                                    if a_ground {
                                        lx -= vx;
                                        lt = true;
                                    }
                                    if compact[j].on_ground {
                                        acc_x[j] += vx;
                                        touched[j] = true;
                                    }
                                } else if dist_sq < rad2 {
                                    let dist = sqrt(dist_sq);
                                    let f = PUSH_STRENGTH * (1.0 - dist / PUSH_RADIUS);
                                    if f > 0.0 {
                                        let vx = clamp_f64((pdx / dist) * f, -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
                                        let vz = clamp_f64((pdz / dist) * f, -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
                                        if a_ground {
                                            lx -= vx;
                                            lz -= vz;
                                            lt = true;
                                        }
                                        if compact[j].on_ground {
                                            acc_x[j] += vx;
                                            acc_z[j] += vz;
                                            touched[j] = true;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            rz += HASH_P2;
        }

        acc_x[i] = lx;
        acc_z[i] = lz;
        touched[i] = lt;
    }
}

// Zero-allocation hot-path player push resolver reusing caller-owned scratch and output buffers.
fn resolve_player_pushes_with_scratch(
    pmgr:    player::Manager&,
    scratch: PlayerPushScratch&,
    out:     PlayerPush[>..<]&,
) {
    out.clear();
    let n = pmgr.players.len;
    if n < 2 { return; }

    scratch.compact.clear();
    for i in n {
        let p .= pmgr.players[i];
        if !p.online || !p.alive || p.entity_id == 0 || p.health <= 0.0 || p.gamemode == 3
            || p.sleeping || p.riding_entity_id > 0 || p.pending_kb || p.hurt_time > 0 || p.kb_grace_ticks > 0 {
            continue;
        }
        scratch.compact.push(PushPlayerCompact {
            idx:       i as i32,
            entity_id: p.entity_id,
            on_ground: p.on_ground,
            x:         p.x,
            y:         p.y,
            z:         p.z,
            dim:       p.dim,
        });
    }

    let m = scratch.compact.len;
    if m < 2 { return; }

    scratch.sorted.clear();
    scratch.acc_x.clear();
    scratch.acc_z.clear();
    scratch.touched.clear();
    for _ in m {
        scratch.sorted.push(0);
        scratch.acc_x.push(0.0);
        scratch.acc_z.push(0.0);
        scratch.touched.push(false);
    }

    resolve_player_pushes_csr(scratch.compact, scratch.sorted, scratch.acc_x, scratch.acc_z, scratch.touched);

    assert(scratch.acc_x.len == m && scratch.acc_z.len == m && scratch.touched.len == m);
    for i in m {
        if scratch.touched[i] {
            let vx = clamp_f64(scratch.acc_x[i], -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
            let vz = clamp_f64(scratch.acc_z[i], -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
            out.push(PlayerPush {
                player_idx: scratch.compact[i].idx,
                entity_id:  scratch.compact[i].entity_id,
                vx:         vx,
                vy:         0.0,
                vz:         vz,
            });
        }
    }
}

// Resolves cross-edition player-to-player collision pushes matching internal/player/push.go.
// Only pushes grounded players so airborne players descending onto another player never stall mid-air.
fn resolve_player_pushes(pmgr: player::Manager&) -> PlayerPush[>..] {
    var pushes: PlayerPush[>..] = [];
    let n = pmgr.players.len;
    if n < 2 { return pushes; }

    var scratch = PlayerPushScratch {};
    var out_buf: PlayerPush[>..<] = [];
    resolve_player_pushes_with_scratch(pmgr, scratch, out_buf);
    for i in out_buf.len {
        pushes.push(out_buf[i]);
    }
    return pushes;
}

// Check-free CSR builder for SpatialGrid over Body slices.
checkfree fn grid_build_bodies_csr(
    bodies:   const Body[:],
    inv_cell: f64,
    counts:   i32[GRID_BUCKETS]&,
    starts:   i32[GRID_BUCKETS]&,
    ends:     i32[GRID_BUCKETS]&,
    occ:      u64[OCC_WORDS]&,
    entries:  GridEntry[:],
) {
    let n = bodies.len;
    assert(entries.len == n);

    for b in GRID_BUCKETS {
        counts[b] = 0;
        starts[b] = 0;
        ends[b] = 0;
    }
    for w in OCC_WORDS {
        occ[w] = 0;
    }

    for i in n {
        let b = cell_hash(cell_coord_scaled(bodies[i].x, inv_cell), cell_coord_scaled(bodies[i].z, inv_cell));
        counts[b] += 1;
        occ_set(occ, b);
    }

    var acc: i32 = 0;
    for b in GRID_BUCKETS {
        starts[b] = acc;
        ends[b] = acc;
        acc += counts[b];
    }

    for i in n {
        let b = cell_hash(cell_coord_scaled(bodies[i].x, inv_cell), cell_coord_scaled(bodies[i].z, inv_cell));
        let dst = ends[b] as i64;
        if dst >= 0 && dst < n {
            entries[dst] = GridEntry {
                index: i as i32,
                x:     bodies[i].x,
                y:     bodies[i].y,
                z:     bodies[i].z,
            };
        }
        ends[b] = (dst + 1) as i32;
    }
}

// Resets a SpatialGrid for zero-allocation reuse across ticks.
