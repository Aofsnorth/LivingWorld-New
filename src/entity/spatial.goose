// O(N) Cache-Friendly Spatial Hash Grid (CSR) for collision pushing and interest-management queries.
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
    return floor(pos * INV_CELL_SIZE) as i32;
}

checkfree inline fn cell_coord_scaled(pos: f64, inv_cell: f64) -> i32 {
    return floor(pos * inv_cell) as i32;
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

    // Pass 1: count bodies per bucket and populate occupancy bitmask.
    for i in n {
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
                            let oy = abs(by - bodies[j].y);
                            if oy < 1.8 {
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
                            if abs(compact[j].y - ay) < PUSH_VERTICAL {
                                let pdx = compact[j].x - ax;
                                let pdz = compact[j].z - az;
                                let dist_sq = pdx * pdx + pdz * pdz;
                                if dist_sq < rad2 && dist_sq >= 0.000001 {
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
        if !p.online || !p.alive || p.entity_id == 0 || p.health <= 0.0 || p.gamemode == 3 {
            continue;
        }
        scratch.compact.push(PushPlayerCompact {
            idx:       i as i32,
            entity_id: p.entity_id,
            on_ground: p.on_ground,
            x:         p.x,
            y:         p.y,
            z:         p.z,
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
fn grid_clear(g: SpatialGrid&) {
    g.count = 0;
    for b in GRID_BUCKETS {
        g.counts[b] = 0;
        g.starts[b] = 0;
        g.ends[b] = 0;
    }
    for w in OCC_WORDS {
        g.occ[w] = 0;
    }
    g.entries.clear();
}

// Rebuilds a SpatialGrid in O(N) over a slice of bodies with configurable cell size (e.g. 2.0 collision, 16.0 interest).
fn grid_build_bodies(g: SpatialGrid&, bodies: const Body[:], cell_size: f64) {
    let cs = if cell_size > 0.0 { cell_size } else { CELL_SIZE };
    g.cell_size = cs;
    g.inv_cell_size = 1.0 / cs;
    let n = bodies.len;
    g.count = n;
    g.entries.clear();
    if n == 0 {
        for b in GRID_BUCKETS {
            g.counts[b] = 0;
            g.starts[b] = 0;
            g.ends[b] = 0;
        }
        for w in OCC_WORDS {
            g.occ[w] = 0;
        }
        return;
    }
    for _ in n {
        g.entries.push(GridEntry { index: 0, x: 0.0, y: 0.0, z: 0.0 });
    }
    grid_build_bodies_csr(bodies, g.inv_cell_size, g.counts, g.starts, g.ends, g.occ, g.entries);
}

// Zero-allocation XZ radius query (e.g. interest management / entity tracking) into caller-provided scratch buffer.
// Automatically deduplicates buckets via a 256-bit visited mask and falls back to linear scan when span >= GRID_BUCKETS.
fn grid_query_radius_xz(g: const SpatialGrid&, cx: f64, cz: f64, radius: f64, out: i32[>..<]&) {
    out.clear();
    let n = g.entries.len;
    if n == 0 || radius < 0.0 { return; }

    let r2 = radius * radius;
    let min_cx = cell_coord_scaled(cx - radius, g.inv_cell_size);
    let max_cx = cell_coord_scaled(cx + radius, g.inv_cell_size);
    let min_cz = cell_coord_scaled(cz - radius, g.inv_cell_size);
    let max_cz = cell_coord_scaled(cz + radius, g.inv_cell_size);
    let span_x: i64 = (max_cx as i64) - min_cx + 1;
    let span_z: i64 = (max_cz as i64) - min_cz + 1;

    if span_x <= 0 || span_z <= 0 { return; }

    // If the query covers >= GRID_BUCKETS cells, a single contiguous linear scan visits every entry once with zero hashing.
    if span_x >= GRID_BUCKETS || span_z >= GRID_BUCKETS || span_x * span_z >= GRID_BUCKETS {
        for k in n {
            let dx = g.entries[k].x - cx;
            let dz = g.entries[k].z - cz;
            if dx * dx + dz * dz <= r2 {
                out.push(g.entries[k].index);
            }
        }
        return;
    }

    var visited: u64[OCC_WORDS] = [0; OCC_WORDS];
    let rx0 = (min_cx as! u32) * HASH_P1;
    var rz = (min_cz as! u32) * HASH_P2;

    for _ in span_z {
        var h = rx0 + rz;
        for _ in span_x {
            let b = (h & GRID_MASK) as i64;
            h += HASH_P1;
            if !occ_has(g.occ, b) || occ_has(visited, b) { continue; }
            occ_set(visited, b);
            let lo = g.starts[b] as i64;
            let hi = g.ends[b] as i64;
            if lo >= 0 && hi <= n {
                for k in lo..hi {
                    let dx = g.entries[k].x - cx;
                    let dz = g.entries[k].z - cz;
                    if dx * dx + dz * dz <= r2 {
                        out.push(g.entries[k].index);
                    }
                }
            }
        }
        rz += HASH_P2;
    }
}

// Zero-allocation XZ AABB query (e.g. broadphase collision / chunk-region lookup) into caller-provided scratch buffer.
fn grid_query_aabb_xz(
    g:     const SpatialGrid&,
    min_x: f64,
    max_x: f64,
    min_z: f64,
    max_z: f64,
    out:   i32[>..<]&,
) {
    out.clear();
    let n = g.entries.len;
    if n == 0 || max_x < min_x || max_z < min_z { return; }

    let min_cx = cell_coord_scaled(min_x, g.inv_cell_size);
    let max_cx = cell_coord_scaled(max_x, g.inv_cell_size);
    let min_cz = cell_coord_scaled(min_z, g.inv_cell_size);
    let max_cz = cell_coord_scaled(max_z, g.inv_cell_size);
    let span_x: i64 = (max_cx as i64) - min_cx + 1;
    let span_z: i64 = (max_cz as i64) - min_cz + 1;

    if span_x <= 0 || span_z <= 0 { return; }

    if span_x >= GRID_BUCKETS || span_z >= GRID_BUCKETS || span_x * span_z >= GRID_BUCKETS {
        for k in n {
            let ex = g.entries[k].x;
            let ez = g.entries[k].z;
            if ex >= min_x && ex <= max_x && ez >= min_z && ez <= max_z {
                out.push(g.entries[k].index);
            }
        }
        return;
    }

    var visited: u64[OCC_WORDS] = [0; OCC_WORDS];
    let rx0 = (min_cx as! u32) * HASH_P1;
    var rz = (min_cz as! u32) * HASH_P2;

    for _ in span_z {
        var h = rx0 + rz;
        for _ in span_x {
            let b = (h & GRID_MASK) as i64;
            h += HASH_P1;
            if !occ_has(g.occ, b) || occ_has(visited, b) { continue; }
            occ_set(visited, b);
            let lo = g.starts[b] as i64;
            let hi = g.ends[b] as i64;
            if lo >= 0 && hi <= n {
                for k in lo..hi {
                    let ex = g.entries[k].x;
                    let ez = g.entries[k].z;
                    if ex >= min_x && ex <= max_x && ez >= min_z && ez <= max_z {
                        out.push(g.entries[k].index);
                    }
                }
            }
        }
        rz += HASH_P2;
    }
}
