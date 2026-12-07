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

// Player-to-player push tuning & Vanilla Java 26.3 hitbox/cramming constants.
const PUSH_TICK_HZ:                i32 = 10;
const PUSH_RADIUS:                 f64 = 0.6;
const PUSH_VERTICAL:               f64 = 1.8; // Vanilla standing player height (was 1.0)
const PUSH_STRENGTH:               f64 = 0.08;
const PUSH_MAX_PER_TICK:           f64 = 0.4;
const PLAYER_HITBOX_WIDTH:         f64 = 0.6;
const PLAYER_HEIGHT_STANDING:      f64 = 1.8;
const PLAYER_HEIGHT_SNEAKING:      f64 = 1.5;
const PLAYER_HEIGHT_SWIMMING:      f64 = 0.6; // swimming, crawling, fall-flying, spin-attack
const PLAYER_HEIGHT_SLEEPING:      f64 = 0.2;
const DEFAULT_MAX_ENTITY_CRAMMING: i32 = 24;  // GameRules.RULE_MAX_ENTITY_CRAMMING default
const CRAMMING_DAMAGE:             f64 = 6.0; // 3 hearts per trigger (armor-bypassing)
const CRAMMING_CHANCE_DENOM:       i32 = 4;   // 1-in-4 chance per tick (nextInt(4) == 0)
const CRAMMING_CELL_SIZE:          f64 = 4.0; // 3x3 covers radius <= 3.7 (all living mobs incl. Ghasts + players)
const CRAMMING_INV_CELL_SIZE:      f64 = 0.25;

struct Body {
    id:       i32,
    x:        f64,
    y:        f64,
    z:        f64,
    radius:   f64 = 0.3,
    height:   f64 = 1.8,
    push_x:   f64 = 0.0,
    push_z:   f64 = 0.0,
    overlaps: i32 = 0, // count of other same-dim bodies overlapping this AABB (for maxEntityCramming)
    dim:      i32 = 0,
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
    height:    f64 = 1.8,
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

// Reusable zero-allocation CSR scratch for O(P + M) player cramming overlap queries (VP-PF06).
root struct CrammingScratch {
    bodies:  Body[>..]         = [],
    sorted:  i32[>..]          = [],
    buckets: u8[>..]           = [],
    counts:  i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    starts:  i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    ends:    i32[GRID_BUCKETS] = [0; GRID_BUCKETS],
    occ:     u64[OCC_WORDS]    = [0; OCC_WORDS],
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

checkfree inline fn spps_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

checkfree inline fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v != v { return 0.0; }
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

    // Pass 1: reset push/overlap outputs, count bodies per bucket, and populate occupancy bitmask.
    for i in n {
        bodies[i].push_x = 0.0;
        bodies[i].push_z = 0.0;
        bodies[i].overlaps = 0;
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
        let bh = bodies[i].height;
        if !spps_is_finite(bx) || !spps_is_finite(by) || !spps_is_finite(bz)
            || !spps_is_finite(br) || !spps_is_finite(bh) || br <= 0.0 || bh <= 0.0
        {
            continue;
        }
        let bid = bodies[i].id;
        var px = bodies[i].push_x;
        var pz = bodies[i].push_z;
        var ov = bodies[i].overlaps;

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
                            let jx = bodies[j].x;
                            let jy = bodies[j].y;
                            let jz = bodies[j].z;
                            let jr = bodies[j].radius;
                            let jh = bodies[j].height;
                            if bodies[j].dim == bdim
                                && spps_is_finite(jx) && spps_is_finite(jy) && spps_is_finite(jz)
                                && spps_is_finite(jr) && spps_is_finite(jh) && jr > 0.0 && jh > 0.0
                                && by < jy + jh
                                && jy < by + bh
                            {
                                let ox = bx - jx;
                                let oz = bz - jz;
                                let min_d = br + jr;
                                if abs(ox) < min_d && abs(oz) < min_d {
                                    if ov < 2147483647 { ov += 1; }
                                    if bodies[j].overlaps < 2147483647 { bodies[j].overlaps += 1; }
                                    let d2 = ox * ox + oz * oz;
                                    if d2 < min_d * min_d {
                                        if d2 <= 0.0001 {
                                            // Deterministic separation when two bodies overlap at the same XZ point.
                                            if min_d > 0.01 {
                                                let bjd = bodies[j].id;
                                                let push_mag = (min_d - 0.01) * 0.25;
                                                if spps_is_finite(push_mag) {
                                                    if bid <= bjd {
                                                        px -= push_mag;
                                                        bodies[j].push_x += push_mag;
                                                    } else {
                                                        px += push_mag;
                                                        bodies[j].push_x -= push_mag;
                                                    }
                                                }
                                            }
                                        } else {
                                            let d = sqrt(d2);
                                            if spps_is_finite(d) && d > 0.0 {
                                                let strength = (min_d - d) * 0.25 / d;
                                                let fx = ox * strength;
                                                let fz = oz * strength;
                                                if spps_is_finite(fx) && spps_is_finite(fz) {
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
                    }
                }
            }
            rz += HASH_P2;
        }

        bodies[i].push_x = px;
        bodies[i].push_z = pz;
        bodies[i].overlaps = ov;
    }
}

// Resolves soft collision pushes across all bodies in O(N) average time using a reusable scratch buffer.
fn resolve_pushes_with_scratch(bodies: Body[:], next: i32[>..<]&) {
    let n = bodies.len;
    next.clear();
    if n == 0 { return; }
    for _ in n { next.push(0); }
    if n < 2 {
        bodies[0].push_x = 0.0;
        bodies[0].push_z = 0.0;
        bodies[0].overlaps = 0;
        return;
    }
    resolve_pushes_csr(bodies, next);
}

// Returns Vanilla Java 26.3 player hitbox height for pose flags.
fn player_pose_height(sneaking: bool, swimming: bool, elytra_flying: bool, sleeping: bool) -> f64 {
    if sleeping { return PLAYER_HEIGHT_SLEEPING; }
    if swimming || elytra_flying { return PLAYER_HEIGHT_SWIMMING; }
    if sneaking { return PLAYER_HEIGHT_SNEAKING; }
    return PLAYER_HEIGHT_STANDING;
}

// Vanilla Java 26.3 LivingEntity.pushEntities entity cramming predicate:
// returns true when max_cramming > 0, at least max_cramming other non-passenger pushable entities
// overlap this entity's AABB (overlap_count > max_cramming - 1, i.e. 25 total at default 24),
// and the 1-in-4 per-tick RNG roll hits (rand_mod4 == 0).
fn should_apply_cramming(overlap_count: i32, max_cramming: i32, rand_mod4: i32) -> bool {
    return max_cramming > 0 && overlap_count >= max_cramming && rand_mod4 == 0;
}

// Returns Vanilla entity cramming damage (6.0 HP / 3 hearts, armor-bypassing) when triggered, else 0.0.
fn cramming_damage(overlap_count: i32, max_cramming: i32, rand_mod4: i32) -> f64 {
    return if should_apply_cramming(overlap_count, max_cramming, rand_mod4) { CRAMMING_DAMAGE } else { 0.0 };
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
        let a_height = compact[i].height;
        if !spps_is_finite(ax) || !spps_is_finite(ay) || !spps_is_finite(az)
            || !spps_is_finite(a_height) || a_height <= 0.0
        {
            continue;
        }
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
                            let jx = compact[j].x;
                            let jy = compact[j].y;
                            let jz = compact[j].z;
                            let jh = compact[j].height;
                            if compact[j].dim == a_dim
                                && spps_is_finite(jx) && spps_is_finite(jy) && spps_is_finite(jz)
                                && spps_is_finite(jh) && jh > 0.0
                                && ay < jy + jh
                                && jy < ay + a_height
                            {
                                let pdx = jx - ax;
                                let pdz = jz - az;
                                let dist_sq = pdx * pdx + pdz * pdz;
                                if dist_sq < 0.000001 {
                                    let dir = if a_eid <= compact[j].entity_id { 1.0 } else { -1.0 };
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
                                    if spps_is_finite(dist) && dist > 0.0 {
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
        if !p.online || !p.alive || p.entity_id == 0 || !(p.health > 0.0) || p.gamemode == 3
            || p.sleeping || p.climbing || p.riding_entity_id > 0 || p.pending_kb || p.hurt_time > 0 || p.kb_grace_ticks > 0
            || !spps_is_finite(p.x) || !spps_is_finite(p.y) || !spps_is_finite(p.z) {
            continue;
        }
        scratch.compact.push(PushPlayerCompact {
            idx:       i as i32,
            entity_id: p.entity_id,
            on_ground: p.on_ground,
            x:         p.x,
            y:         p.y,
            z:         p.z,
            height:    player_pose_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping),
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

// Resets a CrammingScratch for zero-allocation reuse across ticks.
fn cramming_scratch_clear(sc: CrammingScratch&) {
    sc.bodies.clear();
    sc.sorted.clear();
    sc.buckets.clear();
}

// Builds a single-hash CSR spatial index over `sc.bodies` at CRAMMING_CELL_SIZE (4.0b).
fn cramming_build_csr(sc: CrammingScratch&) {
    let n = sc.bodies.len;
    sc.sorted.clear();
    sc.buckets.clear();
    for b in GRID_BUCKETS {
        sc.counts[b] = 0;
        sc.starts[b] = 0;
        sc.ends[b] = 0;
    }
    for w in OCC_WORDS {
        sc.occ[w] = 0;
    }
    if n == 0 { return; }

    for i in n {
        let b = cell_hash(
            cell_coord_scaled(sc.bodies[i].x, CRAMMING_INV_CELL_SIZE),
            cell_coord_scaled(sc.bodies[i].z, CRAMMING_INV_CELL_SIZE),
        );
        sc.buckets.push(b as u8);
        sc.counts[b] += 1;
        occ_set(sc.occ, b);
        sc.sorted.push(0);
    }

    var acc: i32 = 0;
    for b in GRID_BUCKETS {
        sc.starts[b] = acc;
        sc.ends[b] = acc;
        acc += sc.counts[b];
    }

    for i in n {
        let b = sc.buckets[i] as i64;
        let dst = sc.ends[b] as i64;
        if dst >= 0 && dst < n {
            sc.sorted[dst] = i as i32;
        }
        sc.ends[b] = (dst + 1) as i32;
    }
}

// Counts exact Vanilla AABB overlaps for a player at (dim, px, py, pz, pr, ph) using the 4-block CSR grid.
// Early-exits once `overlaps >= max_needed` (exact Vanilla maxEntityCramming semantics).
fn cramming_count_overlaps(
    sc:         const CrammingScratch&,
    self_idx:   i32,
    dim:        i32,
    px:         f64,
    py:         f64,
    pz:         f64,
    pr:         f64,
    ph:         f64,
    max_needed: i32,
) -> i32 {
    let n = sc.bodies.len;
    if n == 0 || max_needed <= 0
        || !spps_is_finite(px) || !spps_is_finite(py) || !spps_is_finite(pz)
        || !spps_is_finite(pr) || !spps_is_finite(ph) || pr <= 0.0 || ph <= 0.0
    {
        return 0;
    }

    let cx = cell_coord_scaled(px, CRAMMING_INV_CELL_SIZE);
    let cz = cell_coord_scaled(pz, CRAMMING_INV_CELL_SIZE);
    let rx0 = ((cx - 1) as! u32) * HASH_P1;
    var rz = ((cz - 1) as! u32) * HASH_P2;
    var overlaps: i32 = 0;

    for _ in 3 {
        var h = rx0 + rz;
        for _ in 3 {
            let b = (h & GRID_MASK) as i64;
            h += HASH_P1;
            if !occ_has(sc.occ, b) { continue; }
            let lo = sc.starts[b] as i64;
            let hi = sc.ends[b] as i64;
            if lo >= 0 && hi <= n {
                for k in lo..hi {
                    let j_i32 = sc.sorted[k];
                    if j_i32 == self_idx { continue; }
                    let j = j_i32 as i64;
                    if j >= 0 && j < n {
                        let eb = sc.bodies[j];
                        if eb.dim == dim
                            && spps_is_finite(eb.x) && spps_is_finite(eb.y) && spps_is_finite(eb.z)
                            && spps_is_finite(eb.radius) && spps_is_finite(eb.height)
                            && eb.radius > 0.0 && eb.height > 0.0
                            && px - pr < eb.x + eb.radius && eb.x - eb.radius < px + pr
                            && pz - pr < eb.z + eb.radius && eb.z - eb.radius < pz + pr
                            && py < eb.y + eb.height && eb.y < py + ph {
                            overlaps++;
                            if overlaps >= max_needed {
                                return overlaps;
                            }
                        }
                    }
                }
            }
        }
        rz += HASH_P2;
    }
    return overlaps;
}
