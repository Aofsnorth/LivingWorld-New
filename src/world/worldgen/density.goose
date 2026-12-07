// Exact Java 26.3 DensityFunction graph and evaluator.
// Core nodes: constant, add, sub, mul, div, min, max, clamp, abs, square, cube,
// half_negative, quarter_negative, squeeze, y_clamped_gradient, noise,
// shift_a, shift_b, shifted_noise, spline, weird_scaled_sampler.
//
// Public invariants:
// - Fixed-capacity inline DAG arena (`nodes[..128]`, `noises[..16]`, `spline_coord_nodes[..32]`) with zero heap allocation.
// - Node references (`a`, `b`, `c`) must form an acyclic graph referencing valid previously pushed node indices.
namespace worldgen;

import std;
import math;
import world.worldgen.rng;
import world.worldgen.noise;
import world.worldgen.spline;

const DF_CONSTANT:             i32 = 0;
const DF_ADD:                  i32 = 1;
const DF_SUB:                  i32 = 2;
const DF_MUL:                  i32 = 3;
const DF_DIV:                  i32 = 4;
const DF_MIN:                  i32 = 5;
const DF_MAX:                  i32 = 6;
const DF_CLAMP:                i32 = 7;
const DF_ABS:                  i32 = 8;
const DF_SQUARE:               i32 = 9;
const DF_CUBE:                 i32 = 10;
const DF_HALF_NEGATIVE:        i32 = 11;
const DF_QUARTER_NEGATIVE:     i32 = 12;
const DF_SQUEEZE:              i32 = 13;
const DF_Y_CLAMPED_GRADIENT:   i32 = 14;
const DF_NOISE:                i32 = 15;
const DF_SHIFT_A:              i32 = 16;
const DF_SHIFT_B:              i32 = 17;
const DF_SHIFTED_NOISE:        i32 = 18;
const DF_SPLINE:               i32 = 19;
const DF_WEIRD_SCALED_SAMPLER: i32 = 20;
const DF_RANGE_CHOICE:         i32 = 21;
const DF_SHIFT:                i32 = 22;
const DF_NEGATE:               i32 = 23;
const DF_INVERT:               i32 = 24;

const RARITY_TYPE1: i32 = 1;
const RARITY_TYPE2: i32 = 2;
const DF_MAX_DEPTH: i32 = 128;

struct DensityNode {
    kind:     i32 = 0,
    a:        i32 = 0,
    b:        i32 = 0,
    c:        i32 = 0,
    noise_id: i32 = 0,
    f0:       f32 = 0.0,
    f1:       f32 = 0.0,
    d0:       f64 = 0.0,
    d1:       f64 = 0.0,
    i0:       i32 = 0,
    i1:       i32 = 0,
}

struct DensityGraph {
    nodes:              DensityNode[..128] = [],
    noises:             NormalNoise[..16]  = [],
    splines:            SplineArena        = SplineArena {},
    spline_coord_nodes: i32[..32]          = [],
}

fn df_add_noise_source(g: DensityGraph&, n: NormalNoise) -> i32 {
    assert(g.noises.len < 16);
    let id = g.noises.len as i32;
    g.noises.push(n);
    return id;
}

fn df_push(g: DensityGraph&, node: DensityNode) -> i32 {
    assert(g.nodes.len < 128);
    let id = g.nodes.len as i32;
    g.nodes.push(node);
    return id;
}

fn df_constant(g: DensityGraph&, v: f32) -> i32 {
    return df_push(g, DensityNode { kind: DF_CONSTANT, f0: v });
}

fn df_add(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_ADD, a: a, b: b });
}

fn df_sub(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SUB, a: a, b: b });
}

fn df_mul(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_MUL, a: a, b: b });
}

fn df_div(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_DIV, a: a, b: b });
}

fn df_min(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_MIN, a: a, b: b });
}

fn df_max(g: DensityGraph&, a: i32, b: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_MAX, a: a, b: b });
}

fn df_clamp(g: DensityGraph&, a: i32, lo: f32, hi: f32) -> i32 {
    return df_push(g, DensityNode { kind: DF_CLAMP, a: a, f0: lo, f1: hi });
}

fn df_abs(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_ABS, a: a });
}

fn df_square(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SQUARE, a: a });
}

fn df_cube(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_CUBE, a: a });
}

fn df_half_negative(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_HALF_NEGATIVE, a: a });
}

fn df_quarter_negative(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_QUARTER_NEGATIVE, a: a });
}

fn df_squeeze(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SQUEEZE, a: a });
}

fn df_y_clamped_gradient(g: DensityGraph&, from_y: i32, to_y: i32, from_val: f32, to_val: f32) -> i32 {
    return df_push(g, DensityNode {
        kind: DF_Y_CLAMPED_GRADIENT,
        i0:   from_y,
        i1:   to_y,
        f0:   from_val,
        f1:   to_val,
    });
}

fn df_noise(g: DensityGraph&, noise_id: i32, xz_scale: f64, y_scale: f64) -> i32 {
    return df_push(g, DensityNode {
        kind:     DF_NOISE,
        noise_id: noise_id,
        d0:       xz_scale,
        d1:       y_scale,
    });
}

fn df_shift(g: DensityGraph&, noise_id: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SHIFT, noise_id: noise_id });
}

fn df_shift_a(g: DensityGraph&, noise_id: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SHIFT_A, noise_id: noise_id });
}

fn df_shift_b(g: DensityGraph&, noise_id: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SHIFT_B, noise_id: noise_id });
}

fn df_negate(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_NEGATE, a: a });
}

fn df_invert(g: DensityGraph&, a: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_INVERT, a: a });
}

fn df_shifted_noise(
    g:        DensityGraph&,
    shift_x:  i32,
    shift_y:  i32,
    shift_z:  i32,
    xz_scale: f64,
    y_scale:  f64,
    noise_id: i32,
) -> i32 {
    return df_push(g, DensityNode {
        kind:     DF_SHIFTED_NOISE,
        a:        shift_x,
        b:        shift_y,
        c:        shift_z,
        noise_id: noise_id,
        d0:       xz_scale,
        d1:       y_scale,
    });
}

fn df_register_spline_coord(g: DensityGraph&, df_node: i32) -> i32 {
    assert(g.spline_coord_nodes.len < 32);
    let cid = g.spline_coord_nodes.len as i32;
    g.spline_coord_nodes.push(df_node);
    return cid;
}

fn df_spline(g: DensityGraph&, spline_root: i32) -> i32 {
    return df_push(g, DensityNode { kind: DF_SPLINE, a: spline_root });
}

fn df_weird_scaled_sampler(g: DensityGraph&, input_node: i32, noise_id: i32, rarity_type: i32) -> i32 {
    return df_push(g, DensityNode {
        kind:     DF_WEIRD_SCALED_SAMPLER,
        a:        input_node,
        noise_id: noise_id,
        i0:       rarity_type,
    });
}

fn df_range_choice(
    g:             DensityGraph&,
    input_node:    i32,
    min_inclusive: f32,
    max_exclusive: f32,
    when_in_range: i32,
    when_out:      i32,
) -> i32 {
    return df_push(g, DensityNode {
        kind: DF_RANGE_CHOICE,
        a:    input_node,
        b:    when_in_range,
        c:    when_out,
        f0:   min_inclusive,
        f1:   max_exclusive,
    });
}

fn rarity_mapper(rarity_type: i32, v: f32) -> f64 {
    if rarity_type == RARITY_TYPE1 {
        if v < -0.5 { return 0.75; }
        if v < 0.0 { return 1.0; }
        if v < 0.5 { return 1.5; }
        return 2.0;
    }
    if v < -0.75 { return 0.5; }
    if v < -0.5 { return 0.75; }
    if v < 0.5 { return 1.0; }
    if v < 0.75 { return 2.0; }
    return 3.0;
}

recursive fn df_sample_ref(
    g:       const DensityGraph&,
    node_id: i32,
    x:       i32,
    y:       i32,
    z:       i32,
    depth:   i32,
    vis_lo:  u64,
    vis_hi:  u64,
) -> f32 {
    if node_id < 0 || node_id >= g.nodes.len { return 0.0; }
    if depth >= DF_MAX_DEPTH { return 0.0; }

    var next_lo = vis_lo;
    var next_hi = vis_hi;
    let one: u64 = 1;
    if node_id < 64 {
        let bit: u64 = one << (node_id as u64);
        if (vis_lo & bit) != 0 { return 0.0; }
        next_lo = vis_lo | bit;
    } else if node_id < 128 {
        let bit: u64 = one << ((node_id - 64) as u64);
        if (vis_hi & bit) != 0 { return 0.0; }
        next_hi = vis_hi | bit;
    }
    let next_depth = depth + 1;

    let n = g.nodes[node_id];
    let k = n.kind;

    if k == DF_CONSTANT { return n.f0; }

    if k == DF_ADD {
        return df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi)
            + df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
    }
    if k == DF_SUB {
        return df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi)
            - df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
    }
    if k == DF_MUL {
        return df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi)
            * df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
    }
    if k == DF_DIV {
        let va = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        let vb = df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
        if vb == 0.0 || vb != vb { return 0.0; }
        return va / vb;
    }
    if k == DF_MIN {
        let va = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        let vb = df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
        return if va < vb { va } else { vb };
    }
    if k == DF_MAX {
        let va = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        let vb = df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
        return if va > vb { va } else { vb };
    }
    if k == DF_CLAMP {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        if v != v { return n.f0; }
        if v < n.f0 { return n.f0; }
        if v > n.f1 { return n.f1; }
        return v;
    }
    if k == DF_ABS {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        return if v < 0.0 { -v } else { v };
    }
    if k == DF_SQUARE {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        return v * v;
    }
    if k == DF_CUBE {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        return v * v * v;
    }
    if k == DF_HALF_NEGATIVE {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        return if v > 0.0 { v } else { v * 0.5 };
    }
    if k == DF_QUARTER_NEGATIVE {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        return if v > 0.0 { v } else { v * 0.25 };
    }
    if k == DF_SQUEEZE {
        var c = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        if c != c { return 0.0; }
        if c < -1.0 { c = -1.0; }
        if c > 1.0 { c = 1.0; }
        return c / 2.0 - c * c * c / 24.0;
    }
    if k == DF_Y_CLAMPED_GRADIENT {
        if n.i0 == n.i1 {
            return if y <= n.i0 { n.f0 } else { n.f1 };
        }
        if n.i0 < n.i1 {
            if y <= n.i0 { return n.f0; }
            if y >= n.i1 { return n.f1; }
        } else {
            if y >= n.i0 { return n.f0; }
            if y <= n.i1 { return n.f1; }
        }
        let num: f32 = y - n.i0;
        let t = num / (n.i1 - n.i0);
        return n.f0 + t * (n.f1 - n.f0);
    }
    if k == DF_NOISE {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        return normal_noise_sample(
            g.noises[n.noise_id],
            x * n.d0,
            y * n.d1,
            z * n.d0,
        );
    }
    if k == DF_SHIFT_A {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        return normal_noise_sample(
            g.noises[n.noise_id],
            x * 0.25,
            0.0,
            z * 0.25,
        ) * 4.0;
    }
    if k == DF_SHIFT_B {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        return normal_noise_sample(
            g.noises[n.noise_id],
            z * 0.25,
            x * 0.25,
            0.0,
        ) * 4.0;
    }
    if k == DF_SHIFTED_NOISE {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        let sx = x * n.d0 + df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        let sy = y * n.d1 + df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
        let sz = z * n.d0 + df_sample_ref(g, n.c, x, y, z, next_depth, next_lo, next_hi);
        return normal_noise_sample(g.noises[n.noise_id], sx, sy, sz);
    }
    if k == DF_SPLINE {
        var coords: f32[32] = [0.0; 32];
        let coord_len = if g.spline_coord_nodes.len < 32 { g.spline_coord_nodes.len } else { 32 };
        for i in coord_len {
            coords[i] = df_sample_ref(g, g.spline_coord_nodes[i], x, y, z, next_depth, next_lo, next_hi);
        }
        return spline_eval(g.splines, n.a, coords);
    }
    if k == DF_WEIRD_SCALED_SAMPLER {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        let r = rarity_mapper(n.i0, v);
        let nv = normal_noise_sample(
            g.noises[n.noise_id],
            x / r,
            y / r,
            z / r,
        );
        let av = if nv < 0.0 { -nv } else { nv };
        return (r as f32) * av;
    }
    if k == DF_RANGE_CHOICE {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        if v >= n.f0 && v < n.f1 {
            return df_sample_ref(g, n.b, x, y, z, next_depth, next_lo, next_hi);
        }
        return df_sample_ref(g, n.c, x, y, z, next_depth, next_lo, next_hi);
    }
    if k == DF_SHIFT {
        if n.noise_id < 0 || n.noise_id >= g.noises.len { return 0.0; }
        return normal_noise_sample(
            g.noises[n.noise_id],
            x * 0.25,
            y * 0.25,
            z * 0.25,
        ) * 4.0;
    }
    if k == DF_NEGATE {
        return -df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
    }
    if k == DF_INVERT {
        let v = df_sample_ref(g, n.a, x, y, z, next_depth, next_lo, next_hi);
        if v == 0.0 || v != v { return 0.0; }
        return 1.0 / v;
    }
    return 0.0;
}

fn df_sample(g: const DensityGraph&, node_id: i32, x: i32, y: i32, z: i32) -> f32 {
    return df_sample_ref(g, node_id, x, y, z, 0, 0, 0);
}
