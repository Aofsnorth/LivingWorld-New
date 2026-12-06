// Exact Java 26.3 CubicSpline evaluator (constant, multipoint cubic Hermite, linear extrapolation, arbitrary nesting).
//
// Public invariants:
// - Fixed-capacity inline arena (`nodes[..128]`, `points[..512]`); `spline_add_multipoint` asserts non-empty
//   equal-length `(locs, val_nodes, derivs)` slices with `locs` sorted strictly ascending.
// - `spline_eval` is pure and deterministic, using linear extrapolation outside `[locs[0], locs[n-1]]`.
namespace worldgen;

import std;

const SPLINE_CONSTANT:   i32 = 0;
const SPLINE_MULTIPOINT: i32 = 1;

struct SplinePoint {
    location:   f32 = 0.0,
    value_node: i32 = 0,
    derivative: f32 = 0.0,
}

struct SplineNode {
    kind:        i32 = 0,
    const_val:   f32 = 0.0,
    coord_id:    i32 = 0,
    point_start: i32 = 0,
    point_count: i32 = 0,
}

struct SplineArena {
    nodes:  SplineNode[..128]  = [],
    points: SplinePoint[..512] = [],
}

fn spline_add_constant(a: SplineArena&, v: f32) -> i32 {
    assert(a.nodes.len < 128);
    let id = a.nodes.len as i32;
    a.nodes.push(SplineNode { kind: SPLINE_CONSTANT, const_val: v });
    return id;
}

fn spline_add_multipoint(
    a:         SplineArena&,
    coord_id:  i32,
    locs:      const f32[:],
    val_nodes: const i32[:],
    derivs:    const f32[:],
) -> i32 {
    assert(locs.len > 0 && locs.len == val_nodes.len && locs.len == derivs.len);
    assert(a.nodes.len < 128);
    assert(locs.len <= 512 - a.points.len);
    for i in locs.len {
        let loc = locs[i];
        assert(loc == loc);
        if i > 0 {
            assert(loc > locs[i - 1]);
        }
    }
    let start = a.points.len as i32;
    for i in locs.len {
        a.points.push(SplinePoint {
            location:   locs[i],
            value_node: val_nodes[i],
            derivative: derivs[i],
        });
    }
    let id = a.nodes.len as i32;
    a.nodes.push(SplineNode {
        kind:        SPLINE_MULTIPOINT,
        coord_id:    coord_id,
        point_start: start,
        point_count: locs.len as i32,
    });
    return id;
}

fn spline_lerp(t: f32, a: f32, b: f32) -> f32 {
    return a + t * (b - a);
}

const SPLINE_MAX_DEPTH: i32 = 32;

recursive fn spline_eval_depth(a: const SplineArena&, root: i32, coords: const f32[:], depth: i32) -> f32 {
    if depth > SPLINE_MAX_DEPTH || root < 0 || root >= a.nodes.len {
        return 0.0;
    }
    let node = a.nodes[root as i64];
    if node.kind == SPLINE_CONSTANT {
        return node.const_val;
    }

    if node.coord_id < 0 || node.coord_id >= coords.len {
        return 0.0;
    }
    let c = coords[node.coord_id as i64];
    let n = node.point_count;
    let base = node.point_start as i64;
    if n <= 0 || base < 0 || base + n > a.points.len {
        return 0.0;
    }
    let p_first = a.points[base];
    if c != c {
        return spline_eval_depth(a, p_first.value_node, coords, depth + 1);
    }
    if n == 1 || c < p_first.location {
        let v0 = spline_eval_depth(a, p_first.value_node, coords, depth + 1);
        if p_first.derivative == 0.0 {
            return v0;
        }
        return v0 + p_first.derivative * (c - p_first.location);
    }
    let p_last = a.points[base + n - 1];
    if c >= p_last.location {
        let vn = spline_eval_depth(a, p_last.value_node, coords, depth + 1);
        if p_last.derivative == 0.0 {
            return vn;
        }
        return vn + p_last.derivative * (c - p_last.location);
    }

    // Binary search for segment [i, i+1] where locs[i] <= c < locs[i+1]
    var lo: i32 = 0;
    var hi: i32 = n - 1;
    while lo + 1 < hi {
        let mid = lo + (hi - lo) / 2;
        if a.points[base + mid].location <= c {
            lo = mid;
        } else {
            hi = mid;
        }
    }

    let p0 = a.points[base + lo];
    let p1 = a.points[base + lo + 1];
    let dx = p1.location - p0.location;
    if dx <= 0.0 || dx != dx {
        return spline_eval_depth(a, p0.value_node, coords, depth + 1);
    }
    let t = (c - p0.location) / dx;
    let v0 = spline_eval_depth(a, p0.value_node, coords, depth + 1);
    let v1 = spline_eval_depth(a, p1.value_node, coords, depth + 1);
    let ka = p0.derivative * dx - (v1 - v0);
    let kb = -p1.derivative * dx + (v1 - v0);
    return spline_lerp(t, v0, v1) + t * (1.0 - t) * spline_lerp(t, ka, kb);
}

fn spline_eval(a: const SplineArena&, root: i32, coords: const f32[:]) -> f32 {
    return spline_eval_depth(a, root, coords, 0);
}
