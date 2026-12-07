// Exact Java 26.3 Noise primitives:
// - ImprovedNoise / PerlinNoise (single-octave gradient Perlin with 2^25 wrap)
// - PerlinNoise / NoiseStack (multi-octave Perlin stack)
// - NormalNoise (double-Perlin parity & Java 26.3 builder normalization)
//
// Public invariants:
// - Fixed-capacity inline octave stacks (`MAX_NOISE_OCTAVES = 32`, `NoiseLayer[..32]`) with zero dynamic allocation.
// - Coordinates wrap modulo `WRAP_PERIOD = 2^25` (`33554432.0`) before lattice sampling.
// - Internal fade/lerp/grad_dot and octave accumulation execute in `f64` (VP-WG02.md:20) while preserving
//   all exported `f32` signatures. Note: Java 26.3 `PerlinNoise.sampleAndLerp` / `NoiseStack$Perlin.get`
//   evaluate in `f32` after `f64` coordinate wrapping; `f64` evaluation remains within `4.7e-7` (`<< 1e-5`).
namespace worldgen;

import std;
import math;
import world.worldgen.rng;

const MAX_NOISE_OCTAVES: i32 = 32;
const NORM_DISABLED:     i32 = 0;
const NORM_ENABLED:      i32 = 1;
const NORM_LEGACY:       i32 = 2;

const INPUT_FACTOR:     f64 = 1.0181268882175227;
const TARGET_DEVIATION: f64 = 0.3333333333333333;
const PERLIN_STD_DEV:   f64 = 0.2702247831245211;
const WRAP_PERIOD:      f64 = 33554432.0;

struct ImprovedNoise {
    p:  u8[256] = [0; 256],
    xo: f64     = 0.0,
    yo: f64     = 0.0,
    zo: f64     = 0.0,
}

struct NoiseLayer {
    noise: ImprovedNoise = ImprovedNoise {},
    freq:  f64           = 0.0,
    amp:   f64           = 0.0,
}

struct PerlinNoise {
    layers: NoiseLayer[..32] = [],
}

struct NormalNoise {
    first:  PerlinNoise = PerlinNoise {},
    second: PerlinNoise = PerlinNoise {},
}

fn noise_wrap(v: f64) -> f64 {
    return v - floor(v / WRAP_PERIOD + 0.5) * WRAP_PERIOD;
}

fn fade_f64(t: f64) -> f64 {
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

fn lerp_f64(t: f64, a: f64, b: f64) -> f64 {
    return a + t * (b - a);
}

fn grad_dot_f64(hash: i32, x: f64, y: f64, z: f64) -> f64 {
    let h = hash & 15;
    if h == 0 { return x + y; }
    if h == 1 { return -x + y; }
    if h == 2 { return x - y; }
    if h == 3 { return -x - y; }
    if h == 4 { return x + z; }
    if h == 5 { return -x + z; }
    if h == 6 { return x - z; }
    if h == 7 { return -x - z; }
    if h == 8 { return y + z; }
    if h == 9 { return -y + z; }
    if h == 10 { return y - z; }
    if h == 11 { return -y - z; }
    if h == 12 { return x + y; }
    if h == 13 { return -y + z; }
    if h == 14 { return -x + y; }
    return -y - z;
}

fn fade_f32(t: f32) -> f32 {
    let td: f64 = t;
    return fade_f64(td) as f32;
}

fn lerp_f32(t: f32, a: f32, b: f32) -> f32 {
    let td: f64 = t;
    let ad: f64 = a;
    let bd: f64 = b;
    return lerp_f64(td, ad, bd) as f32;
}

fn grad_dot(hash: i32, x: f32, y: f32, z: f32) -> f32 {
    let xd: f64 = x;
    let yd: f64 = y;
    let zd: f64 = z;
    return grad_dot_f64(hash, xd, yd, zd) as f32;
}

fn improved_noise_from_xoroshiro(r: XoroshiroRandom&) -> ImprovedNoise {
    var n = ImprovedNoise {};
    n.xo = xoroshiro_next_double(r) * 256.0;
    n.yo = xoroshiro_next_double(r) * 256.0;
    n.zo = xoroshiro_next_double(r) * 256.0;
    for i in 256 {
        n.p[i] = i as u8;
    }
    for i in 256 {
        let j = xoroshiro_next_int_bound(r, 256 - (i as i32)) as i64;
        let tmp = n.p[i];
        n.p[i] = n.p[i + j];
        n.p[i + j] = tmp;
    }
    return n;
}

fn improved_noise_from_legacy(r: LegacyRandom&) -> ImprovedNoise {
    var n = ImprovedNoise {};
    n.xo = legacy_next_double(r) * 256.0;
    n.yo = legacy_next_double(r) * 256.0;
    n.zo = legacy_next_double(r) * 256.0;
    for i in 256 {
        n.p[i] = i as u8;
    }
    for i in 256 {
        let j = legacy_next_int_bound(r, 256 - (i as i32)) as i64;
        let tmp = n.p[i];
        n.p[i] = n.p[i + j];
        n.p[i + j] = tmp;
    }
    return n;
}

fn permute(n: const ImprovedNoise&, i: i32) -> i32 {
    return n.p[(i & 255) as i64];
}

fn sample_and_lerp_f64(n: const ImprovedNoise&, ix: i32, iy: i32, iz: i32, fx: f64, fy: f64, fz: f64) -> f64 {
    let a = permute(n, ix);
    let b = permute(n, ix + 1);
    let aa = permute(n, a + iy);
    let ab = permute(n, a + iy + 1);
    let ba = permute(n, b + iy);
    let bb = permute(n, b + iy + 1);

    let g000 = grad_dot_f64(permute(n, aa + iz), fx, fy, fz);
    let g100 = grad_dot_f64(permute(n, ba + iz), fx - 1.0, fy, fz);
    let g010 = grad_dot_f64(permute(n, ab + iz), fx, fy - 1.0, fz);
    let g110 = grad_dot_f64(permute(n, bb + iz), fx - 1.0, fy - 1.0, fz);
    let g001 = grad_dot_f64(permute(n, aa + iz + 1), fx, fy, fz - 1.0);
    let g101 = grad_dot_f64(permute(n, ba + iz + 1), fx - 1.0, fy, fz - 1.0);
    let g011 = grad_dot_f64(permute(n, ab + iz + 1), fx, fy - 1.0, fz - 1.0);
    let g111 = grad_dot_f64(permute(n, bb + iz + 1), fx - 1.0, fy - 1.0, fz - 1.0);

    let u = fade_f64(fx);
    let v = fade_f64(fy);
    let w = fade_f64(fz);

    let x00 = lerp_f64(u, g000, g100);
    let x10 = lerp_f64(u, g010, g110);
    let x01 = lerp_f64(u, g001, g101);
    let x11 = lerp_f64(u, g011, g111);
    let y0 = lerp_f64(v, x00, x10);
    let y1 = lerp_f64(v, x01, x11);
    return lerp_f64(w, y0, y1);
}

fn sample_and_lerp(n: const ImprovedNoise&, ix: i32, iy: i32, iz: i32, fx: f32, fy: f32, fz: f32) -> f32 {
    let fxd: f64 = fx;
    let fyd: f64 = fy;
    let fzd: f64 = fz;
    return sample_and_lerp_f64(n, ix, iy, iz, fxd, fyd, fzd) as f32;
}

fn improved_noise_sample_f64(n: const ImprovedNoise&, x: f64, y: f64, z: f64) -> f64 {
    let dx = noise_wrap(x) + n.xo;
    let dy = noise_wrap(y) + n.yo;
    let dz = noise_wrap(z) + n.zo;
    let flx = floor(dx);
    let fly = floor(dy);
    let flz = floor(dz);
    if flx != flx || fly != fly || flz != flz
        || flx < -2147483648.0 || flx > 2147483647.0
        || fly < -2147483648.0 || fly > 2147483647.0
        || flz < -2147483648.0 || flz > 2147483647.0
    {
        return 0.0;
    }
    let ix = flx as i32;
    let iy = fly as i32;
    let iz = flz as i32;
    return sample_and_lerp_f64(n, ix, iy, iz, dx - flx, dy - fly, dz - flz);
}

fn improved_noise_sample(n: const ImprovedNoise&, x: f64, y: f64, z: f64) -> f32 {
    return improved_noise_sample_f64(n, x, y, z) as f32;
}

fn improved_noise_sample_2d(n: const ImprovedNoise&, x: f64, z: f64) -> f32 {
    return improved_noise_sample(n, x, 0.0, z);
}

// --- Multi-Octave PerlinNoise / NoiseStack ---

fn perlin_noise_empty() -> PerlinNoise {
    return PerlinNoise {};
}

fn perlin_noise_add_layer_f64(p: PerlinNoise&, n: ImprovedNoise, freq: f64, amp: f64) {
    assert(p.layers.len < 32);
    p.layers.push(NoiseLayer { noise: n, freq: freq, amp: amp });
}

fn perlin_noise_add_layer(p: PerlinNoise&, n: ImprovedNoise, freq: f64, amp: f32) {
    let amp_d: f64 = amp;
    perlin_noise_add_layer_f64(p, n, freq, amp_d);
}

fn perlin_noise_sample_f64(p: const PerlinNoise&, x: f64, y: f64, z: f64) -> f64 {
    var acc: f64 = 0.0;
    for i in p.layers.len {
        let freq = p.layers[i].freq;
        let v = improved_noise_sample_f64(p.layers[i].noise, x * freq, y * freq, z * freq);
        acc += v * p.layers[i].amp;
    }
    return acc;
}

fn perlin_noise_sample(p: const PerlinNoise&, x: f64, y: f64, z: f64) -> f32 {
    return perlin_noise_sample_f64(p, x, y, z) as f32;
}

// --- NormalNoise (Double-Perlin Parity & Java 26.3 Builder) ---

fn expected_deviation_legacy(span: i32) -> f64 {
    if span < 0 { return 0.1; }
    return 0.1 * (1.0 + 1.0 / (span + 1.0));
}

fn build_parity_perlin(r: XoroshiroRandom&, first_octave: i32, amplitudes: const f64[:], value_scale: f64) -> PerlinNoise {
    var stack = perlin_noise_empty();
    let pos = xoroshiro_fork_positional(r);
    let count = amplitudes.len as i32;
    if count <= 0 {
        return stack;
    }
    let lowest_freq = pow(2.0, first_octave as f64);
    let denom = pow(2.0, count as f64) - 1.0;
    let lowest_val_factor = pow(2.0, (count - 1) as f64) / denom;

    var freq = lowest_freq;
    var val_factor = lowest_val_factor;
    for i in amplitudes.len {
        let a = amplitudes[i];
        if a != 0.0 {
            let oct_name = str("octave_", first_octave + (i as i32));
            var oct_rng = xoroshiro_pos_from_hash(pos, oct_name);
            let pn = improved_noise_from_xoroshiro(oct_rng);
            let amp = a * val_factor * value_scale;
            perlin_noise_add_layer_f64(stack, pn, freq, amp);
        }
        freq *= 2.0;
        val_factor *= 0.5;
    }
    return stack;
}

fn normal_noise_create_parity(r: XoroshiroRandom&, first_octave: i32, amplitudes: const f64[:]) -> NormalNoise {
    var min_nz: i32 = 2147483647;
    var max_nz: i32 = -2147483647;
    for i in amplitudes.len {
        if amplitudes[i] != 0.0 {
            let idx = i as i32;
            if idx < min_nz { min_nz = idx; }
            if idx > max_nz { max_nz = idx; }
        }
    }
    let span = if max_nz >= min_nz { max_nz - min_nz } else { 0 };
    let vf = (TARGET_DEVIATION * 0.5) / expected_deviation_legacy(span);
    let first = build_parity_perlin(r, first_octave, amplitudes, vf);
    let second = build_parity_perlin(r, first_octave, amplitudes, vf);
    return NormalNoise { first: first, second: second };
}

fn normal_noise_create_263(
    r:              XoroshiroRandom&,
    base_amplitude: f64,
    base_octave:    i32,
    octave_count:   i32,
    amp_modifiers:  const f64[:],
    normalize_mode: i32,
) -> NormalNoise {
    if octave_count <= 0 {
        return NormalNoise {};
    }
    assert(octave_count <= MAX_NOISE_OCTAVES);
    var amps:   f64[..32] = [];
    var sum_w:  f64       = 0.0;
    var sum_sq: f64       = 0.0;
    var min_nz: i32       = 2147483647;
    var max_nz: i32       = -2147483647;
    var i:      i32       = 0;
    while i < octave_count {
        let mod_val = if i < amp_modifiers.len { amp_modifiers[i as i64] } else { 1.0 };
        if mod_val != 0.0 {
            if i < min_nz { min_nz = i; }
            if i > max_nz { max_nz = i; }
        }
        let w = mod_val * pow(2.0, (octave_count - 1 - i) as f64);
        amps.push(w);
        sum_w += w;
        sum_sq += w * w;
        i++;
    }

    let denom = pow(2.0, octave_count as f64) - 1.0;
    let top_pow = pow(2.0, (octave_count - 1) as f64);
    var scale: f64 = base_amplitude;
    if normalize_mode == NORM_ENABLED && sum_sq > 0.0 && denom > 0.0 {
        let combined_std = sqrt(2.0 * sum_sq) * PERLIN_STD_DEV;
        scale = base_amplitude * (TARGET_DEVIATION / combined_std) * (sum_w / denom);
    } else if normalize_mode == NORM_DISABLED && sum_sq > 0.0 && top_pow > 0.0 {
        let combined_std = sqrt(2.0 * sum_sq) * PERLIN_STD_DEV;
        scale = base_amplitude * (TARGET_DEVIATION / combined_std) * (sum_w / top_pow);
    } else if normalize_mode == NORM_LEGACY && denom > 0.0 {
        let span = if max_nz >= min_nz { max_nz - min_nz } else { 0 };
        let vf = (TARGET_DEVIATION * 0.5) / expected_deviation_legacy(span);
        scale = base_amplitude * vf / denom;
    }

    let pos1 = xoroshiro_fork_positional(r);
    var first = perlin_noise_empty();
    var freq = pow(2.0, base_octave as f64);
    var k: i32 = 0;
    while k < octave_count {
        let w = amps[k as i64];
        if w != 0.0 {
            let oct_name = str("octave_", base_octave + k);
            var oct_rng = xoroshiro_pos_from_hash(pos1, oct_name);
            let pn = improved_noise_from_xoroshiro(oct_rng);
            perlin_noise_add_layer_f64(first, pn, freq, w * scale);
        }
        freq *= 2.0;
        k++;
    }

    let pos2 = xoroshiro_fork_positional(r);
    var second = perlin_noise_empty();
    freq = pow(2.0, base_octave as f64);
    k = 0;
    while k < octave_count {
        let w = amps[k as i64];
        if w != 0.0 {
            let oct_name = str("octave_", base_octave + k);
            var oct_rng = xoroshiro_pos_from_hash(pos2, oct_name);
            let pn = improved_noise_from_xoroshiro(oct_rng);
            perlin_noise_add_layer_f64(second, pn, freq, w * scale);
        }
        freq *= 2.0;
        k++;
    }

    return NormalNoise { first: first, second: second };
}

fn normal_noise_sample_f64(n: const NormalNoise&, x: f64, y: f64, z: f64) -> f64 {
    let x2 = x * INPUT_FACTOR;
    let y2 = y * INPUT_FACTOR;
    let z2 = z * INPUT_FACTOR;
    return perlin_noise_sample_f64(n.first, x, y, z) + perlin_noise_sample_f64(n.second, x2, y2, z2);
}

fn normal_noise_sample(n: const NormalNoise&, x: f64, y: f64, z: f64) -> f32 {
    return normal_noise_sample_f64(n, x, y, z) as f32;
}
