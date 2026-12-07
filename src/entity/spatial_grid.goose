// O(N) Cache-Friendly Spatial Hash Grid (CSR) for collision pushing and interest-management queries.
//
// Invariants:
// - `grid_build_bodies` rebuilds CSR ranges in O(N); for every bucket b in [0, GRID_BUCKETS),
//   0 <= starts[b] <= ends[b] <= entries.len and `occ` has bit b set iff starts[b] < ends[b].
// - `grid_query_radius_xz` and `grid_query_aabb_xz` clear `out` first, allocate zero heap/stack
//   memory, deduplicate hashed buckets via a 256-bit visited mask, and fall back to a linear
//   scan when cell span >= GRID_BUCKETS.
namespace spatial;

import std;
import math;

import entity.spatial_push;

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
    let cs = if cell_size >= 1.0e-300 && cell_size <= 1.0e300 { cell_size } else { CELL_SIZE };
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
    if n == 0 || !(radius >= 0.0) || cx != cx || cz != cz { return; }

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
            if lo >= 0 && lo <= hi && hi <= n {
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
    if n == 0 || !(min_x <= max_x) || !(min_z <= max_z) { return; }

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
            if lo >= 0 && lo <= hi && hi <= n {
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
