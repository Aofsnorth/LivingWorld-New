// Deterministic 2D/3D value noise, Xoroshiro PRNG, climate/biome sampling, and structure locators.
//
// Public invariants:
// - Pure deterministic math with zero global mutable state: `noise_unit`/`noise_unit3`/`value_noise_2d`/`value_noise_3d`
//   produce values strictly in `[0.0, 1.0]` for any `(seed, x, y, z)`.
namespace terrain;

import std;
import math;
import world.terrain.biomes;
import world.worldgen.structures;
import world.worldgen.mc263_content;

fn hash2d(seed: i64, x: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn hash3d(seed: i64, x: i64, y: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((y as! u64) * 0x94D049BB133111EB) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn noise_unit(seed: i64, ix: i64, iz: i64) -> f64 {
    let h = hash2d(seed, ix, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn noise_unit3(seed: i64, ix: i64, iy: i64, iz: i64) -> f64 {
    let h = hash3d(seed, ix, iy, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn smoothstep(t: f64) -> f64 {
    return t * t * (3.0 - 2.0 * t);
}

fn value_noise_2d(seed: i64, x: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fz = smoothstep(z - iz);

    let v00 = noise_unit(seed, ix, iz);
    let v10 = noise_unit(seed, ix + 1, iz);
    let v01 = noise_unit(seed, ix, iz + 1);
    let v11 = noise_unit(seed, ix + 1, iz + 1);

    let a = v00 + (v10 - v00) * fx;
    let b = v01 + (v11 - v01) * fx;
    return a + (b - a) * fz;
}

fn value_noise_3d(seed: i64, x: f64, y: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iy = floor(y) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fy = smoothstep(y - iy);
    let fz = smoothstep(z - iz);

    let c000 = noise_unit3(seed, ix, iy, iz);
    let c100 = noise_unit3(seed, ix + 1, iy, iz);
    let c010 = noise_unit3(seed, ix, iy + 1, iz);
    let c110 = noise_unit3(seed, ix + 1, iy + 1, iz);
    let c001 = noise_unit3(seed, ix, iy, iz + 1);
    let c101 = noise_unit3(seed, ix + 1, iy, iz + 1);
    let c011 = noise_unit3(seed, ix, iy + 1, iz + 1);
    let c111 = noise_unit3(seed, ix + 1, iy + 1, iz + 1);

    let x00 = c000 + (c100 - c000) * fx;
    let x10 = c010 + (c110 - c010) * fx;
    let x01 = c001 + (c101 - c001) * fx;
    let x11 = c011 + (c111 - c011) * fx;
    let y0 = x00 + (x10 - x00) * fy;
    let y1 = x01 + (x11 - x01) * fy;
    return y0 + (y1 - y0) * fz;
}

fn sample_climate(seed: i64, wx: i32, wz: i32) -> f64, f64, f64, f64, f64 {
    let x = wx as f64;
    let z = wz as f64;
    let cont = (value_noise_2d(seed + 101, x * 0.0022, z * 0.0022) * 0.72 +
                value_noise_2d(seed + 109, x * 0.006, z * 0.006) * 0.28) * 2.0 - 1.0;
    let eros = (value_noise_2d(seed + 211, x * 0.003, z * 0.003) * 0.65 +
                value_noise_2d(seed + 223, x * 0.01, z * 0.01) * 0.35) * 2.0 - 1.0;
    let temp = value_noise_2d(seed + 307, x * 0.0018, z * 0.0018) * 2.0 - 1.0;
    let hum = value_noise_2d(seed + 409, x * 0.002, z * 0.002) * 2.0 - 1.0;
    let weird = value_noise_2d(seed + 503, x * 0.007, z * 0.007) * 2.0 - 1.0;
    return cont, eros, temp, hum, weird;
}

fn pick_biome(cont: f64, eros: f64, temp: f64, hum: f64, h: i32) -> u8 {
    if cont < -0.22 || h < SEA_LEVEL - 2 { return BIOME_OCEAN; }
    if h <= SEA_LEVEL + 2 && cont < 0.05 { return BIOME_BEACH; }
    if h >= 112 || (cont > 0.45 && eros < -0.25) { return BIOME_JAGGED_PEAKS; }
    if temp < -0.35 { return if hum > 0.0 { BIOME_TAIGA } else { BIOME_SNOWY_PLAINS }; }
    if temp > 0.38 && hum < -0.15 { return BIOME_DESERT; }
    if hum > 0.25 && temp >= -0.20 && temp <= 0.25 { return BIOME_DAPPLED_FOREST; }
    if hum > 0.15 { return BIOME_FOREST; }
    return BIOME_PLAINS;
}

fn column_height_and_biome(seed: i64, wx: i32, wz: i32) -> i32, u8 {
    let cont, eros, temp, hum, weird = sample_climate(seed, wx, wz);
    let x = wx as f64;
    let z = wz as f64;

    var base = 64.0;
    if cont < -0.25 {
        base = 44.0 + (cont + 1.0) * 24.0;
    } else if cont < 0.0 {
        base = 61.0 + (cont + 0.25) * 20.0;
    } else {
        base = 66.0 + cont * 30.0;
    }

    let ridge = 1.0 - abs(weird);
    let amp = if eros < 0.0 { 16.0 + (-eros) * 34.0 } else { 14.0 * (1.0 - eros * 0.55) };
    let detail = (value_noise_2d(seed + 1013, x * 0.018, z * 0.018) - 0.5) * amp +
                 (value_noise_2d(seed + 2027, x * 0.055, z * 0.055) - 0.5) * 4.5 +
                 (if cont > 0.25 && eros < -0.1 { ridge * ridge * 26.0 } else { 0.0 });

    var h = (base + detail) as i32;
    if h < 12 { h = 12; }
    if h > 220 { h = 220; }
    let biome = pick_biome(cont, eros, temp, hum, h);
    return h, biome;
}

fn fbm_height(seed: i64, wx: i32, wz: i32) -> i32 {
    let h, _ = column_height_and_biome(seed, wx, wz);
    return h;
}

// Exact Java 26.3 `abandoned_camp` region placement (spacing=37, separation=8, salt=91231127).
fn abandoned_camp_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let cand = worldgen::random_spread_potential_chunk(
        seed,
        reg_x * ABANDONED_CAMP_SPACING,
        reg_z * ABANDONED_CAMP_SPACING,
        worldgen::spec_abandoned_camp(),
    );
    let cx = cand.cx;
    let cz = cand.cz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let _, biome = column_height_and_biome(seed, bx, bz);
    let valid_biome = worldgen::is_abandoned_camp_biome(biome);
    return StructureLocation { found: valid_biome, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: biome };
}

// Locates the nearest `abandoned_camp` candidate within `max_radius_chunks` of (origin_x, origin_z).
fn locate_nearest_abandoned_camp(seed: i64, origin_x: i32, origin_z: i32, max_radius_chunks: i32) -> StructureLocation {
    if max_radius_chunks <= 0 { return StructureLocation {}; }
    let clamped_rad: i32 = if max_radius_chunks > 1000000 { 1000000 } else { max_radius_chunks };
    let ocx = origin_x >> 4;
    let ocz = origin_z >> 4;
    let max_reg = (clamped_rad / ABANDONED_CAMP_SPACING) + 1;
    let base_rx = if ocx >= 0 { ocx / ABANDONED_CAMP_SPACING } else { (ocx - ABANDONED_CAMP_SPACING + 1) / ABANDONED_CAMP_SPACING };
    let base_rz = if ocz >= 0 { ocz / ABANDONED_CAMP_SPACING } else { (ocz - ABANDONED_CAMP_SPACING + 1) / ABANDONED_CAMP_SPACING };
    let max_b = (clamped_rad as i64) * 16;
    let max_d2 = max_b * max_b;
    var best = StructureLocation {};
    var best_d2: i64 = 9223372036854775807;
    var r:       i32 = 0;
    while r <= max_reg {
        var drz = -r;
        while drz <= r {
            var drx = -r;
            while drx <= r {
                if r == 0 || drx == -r || drx == r || drz == -r || drz == r {
                    let loc = abandoned_camp_in_region(seed, base_rx + drx, base_rz + drz);
                    if loc.found {
                        let dx = (loc.block_x as i64) - origin_x;
                        let dz = (loc.block_z as i64) - origin_z;
                        let d2 = dx * dx + dz * dz;
                        if d2 <= max_d2 && d2 < best_d2 {
                            best_d2 = d2;
                            best = loc;
                        }
                    }
                }
                drx++;
            }
            drz++;
        }
        if best.found { return best; }
        r++;
    }
    return best;
}

struct Xoroshiro {
    lo: u64,
    hi: u64,
}

fn rotl64(x: u64, k: u64) -> u64 {
    return (x << k) | (x >> (64 - k));
}

fn xoroshiro_seed(seed: i64, salt: u64) -> Xoroshiro {
    var s = (seed as! u64) ^ salt;
    s = (s ^ (s >> 30)) * 0xBF58476D1CE4E5B9;
    let lo = (s ^ (s >> 27)) * 0x94D049BB133111EB;
    var s2 = lo + 0x9E3779B97F4A7C15;
    s2 = (s2 ^ (s2 >> 30)) * 0xBF58476D1CE4E5B9;
    let hi = (s2 ^ (s2 >> 27)) * 0x94D049BB133111EB;
    var rlo = lo ^ (lo >> 31);
    var rhi = hi ^ (hi >> 31);
    if rlo == 0 && rhi == 0 {
        rlo = 0x9E3779B97F4A7C15;
        rhi = 0x6A09E667F3BCC909;
    }
    return Xoroshiro { lo: rlo, hi: rhi };
}

fn xoroshiro_next(x: Xoroshiro&) -> u64 {
    let s0 = x.lo;
    var s1 = x.hi;
    let res = rotl64(s0 + s1, 17) + s0;
    s1 = s1 ^ s0;
    x.lo = rotl64(s0, 49) ^ s1 ^ (s1 << 21);
    x.hi = rotl64(s1, 28);
    return res;
}
