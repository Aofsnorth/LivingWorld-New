// WG9: Exact Java 26.3 Nether & The End Generation Primitives.
// - EndSpikeFeature.getSpikesForLevel(seed): 10 obsidian pillars (exact center, radius, height, guarded).
// - SimplexNoise (2D float32) for End Island DensityFunction.
// - Nether vertical bedrock floor/roof gradient & 5-biome climate integration.
//
// Public invariants:
// - `end_spikes_for_seed` is bit-exact with Java 26.3 `EndSpikeFeature`, returning 10 deterministic pillars
//   arranged on radius `42` with `height = 76 + sz * 3` and `guarded == (sz == 1 || sz == 2)`.
namespace worldgen;

import std;
import math;
import gameplay.blocks;

struct EndSpike {
    center_x: i32  = 0,
    center_z: i32  = 0,
    radius:   i32  = 2,
    height:   i32  = 76,
    guarded:  bool = false,
}

// Exact Java 26.3 EndSpikeFeature.SpikeCacheLoader.load(seed):
// Uses LegacyRandom(seed) -> nextLong() & 65535 -> LegacyRandom(spikeSeed) -> Collections.shuffle(0..9).
fn end_spikes_for_seed(world_seed: i64) -> EndSpike[10] {
    var seed_rng = legacy_from_seed(world_seed);
    let spike_seed = ((legacy_next_long(seed_rng) as! u64) & 65535) as! i64;
    var rng = legacy_from_seed(spike_seed);

    var sizes: i32[10] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
    // Java Collections.shuffle(list, rng): for (int i = size; i > 1; i--) swap(i-1, nextInt(i))
    var i: i32 = 10;
    while i > 1 {
        let j = legacy_next_int_bound(rng, i);
        let tmp = sizes[i - 1];
        sizes[i - 1] = sizes[j];
        sizes[j] = tmp;
        i--;
    }

    var spikes: EndSpike[10] = [EndSpike {}; 10];
    for idx in 10 {
        let angle = 2.0 * (-3.141592653589793 + 0.3141592653589793 * (idx as f64));
        let cx = floor(42.0 * cos(angle)) as i32;
        let cz = floor(42.0 * sin(angle)) as i32;
        let sz = sizes[idx];
        let radius = 2 + sz / 3;
        let height = 76 + sz * 3;
        let guarded = (sz == 1 || sz == 2);
        spikes[idx] = EndSpike {
            center_x: cx,
            center_z: cz,
            radius:   radius,
            height:   height,
            guarded:  guarded,
        };
    }
    return spikes;
}

// Exact Java 26.3 SimplexNoise (2D, used by EndIslandDensityFunction after consumeCount(17292)).
const SIMPLEX_F2: f64 = 0.3660254037844386;  // 0.5 * (sqrt(3) - 1)
const SIMPLEX_G2: f64 = 0.21132486540518713; // (3 - sqrt(3)) / 6

const SIMPLEX_GRAD: i32[48] = [
    1, 1, 0, -1, 1, 0, 1, -1, 0, -1, -1, 0,
    1, 0, 1, -1, 0, 1, 1, 0, -1, -1, 0, -1,
    0, 1, 1, 0, -1, 1, 0, 1, -1, 0, -1, -1,
    1, 1, 0, 0, -1, 1, -1, 1, 0, 0, -1, -1,
];

struct SimplexNoise2D {
    p:  u8[256] = [0; 256],
    xo: f64     = 0.0,
    yo: f64     = 0.0,
    zo: f64     = 0.0,
}

fn simplex_from_legacy(r: LegacyRandom&) -> SimplexNoise2D {
    var sn = SimplexNoise2D {};
    sn.xo = legacy_next_double(r) * 256.0;
    sn.yo = legacy_next_double(r) * 256.0;
    sn.zo = legacy_next_double(r) * 256.0;
    for i in 256 {
        sn.p[i] = i as u8;
    }
    for i in 256 {
        let j = legacy_next_int_bound(r, 256 - (i as i32));
        let tmp = sn.p[i];
        sn.p[i] = sn.p[(i as i32) + j];
        sn.p[(i as i32) + j] = tmp;
    }
    return sn;
}

fn simplex_dot2(gi: i32, x: f64, y: f64) -> f64 {
    let base = (((gi as! u32) % 12) as i32) * 3;
    return SIMPLEX_GRAD[base] * x + SIMPLEX_GRAD[base + 1] * y;
}

fn simplex_corner(gi: i32, x: f64, y: f64) -> f64 {
    let t = 0.5 - x * x - y * y;
    if t < 0.0 { return 0.0; }
    let t2 = t * t;
    return t2 * t2 * simplex_dot2(gi, x, y);
}

fn simplex_sample_2d(sn: SimplexNoise2D&, x_in: f64, y_in: f64) -> f32 {
    let x = x_in + sn.xo;
    let y = y_in + sn.yo;
    let s = (x + y) * SIMPLEX_F2;
    let i = floor(x + s) as i32;
    let j = floor(y + s) as i32;
    let t = (i + j) * SIMPLEX_G2;
    let x0 = x - (i - t);
    let y0 = y - (j - t);
    var i1: i32 = 0;
    var j1: i32 = 1;
    if x0 > y0 {
        i1 = 1;
        j1 = 0;
    }
    let x1 = x0 - i1 + SIMPLEX_G2;
    let y1 = y0 - j1 + SIMPLEX_G2;
    let x2 = x0 - 1.0 + 2.0 * SIMPLEX_G2;
    let y2 = y0 - 1.0 + 2.0 * SIMPLEX_G2;

    let ii = i & 255;
    let jj = j & 255;
    let gi0 = (sn.p[(ii + sn.p[jj]) & 255] as i32) % 12;
    let gi1 = (sn.p[(ii + i1 + sn.p[(jj + j1) & 255]) & 255] as i32) % 12;
    let gi2 = (sn.p[(ii + 1 + sn.p[(jj + 1) & 255]) & 255] as i32) % 12;

    let n0 = simplex_corner(gi0, x0, y0);
    let n1 = simplex_corner(gi1, x1, y1);
    let n2 = simplex_corner(gi2, x2, y2);
    return (70.0 * (n0 + n1 + n2)) as f32;
}

// Vanilla Java 26.3 Nether dimension & noise_settings/nether.json constants:
// - dimension_type: min_y=0, height=256, logical_height=128
// - noise_settings: min_y=0, height=128, sea_level=32 (lava occupies y < 32, surface at Y=31)
// - bedrock_floor: verticalGradient(bottom [0], aboveBottom(5) [5]) -> solid at y=0, gradient y=1..4
// - bedrock_roof:  not(verticalGradient(belowTop(5) [122], top [127])) -> gradient y=123..126, solid at y=127
const NETHER_MIN_Y:             i32 = 0;
const NETHER_GEN_HEIGHT:        i32 = 128;
const NETHER_DIM_HEIGHT:        i32 = 256;
const NETHER_SEA_LEVEL:         i32 = 32;
const NETHER_LAVA_SURFACE_Y:    i32 = 31;
const NETHER_BEDROCK_FLOOR_MAX: i32 = 4;
const NETHER_BEDROCK_ROOF_MIN:  i32 = 123;
const NETHER_BEDROCK_ROOF_Y:    i32 = 127;

// Nether bedrock roof (y=123..127) and floor (y=0..4) vertical gradient probability.
// Out-of-bounds y (< 0 or >= 128, including open air above the Nether roof) returns 0.0.
fn nether_bedrock_probability(y: i32) -> f64 {
    if y < NETHER_MIN_Y || y >= NETHER_GEN_HEIGHT { return 0.0; }
    if y == NETHER_MIN_Y || y == NETHER_BEDROCK_ROOF_Y { return 1.0; }
    if y <= NETHER_BEDROCK_FLOOR_MAX {
        return (5.0 - y) / 5.0;
    }
    if y >= NETHER_BEDROCK_ROOF_MIN {
        return (y - 122.0) / 5.0;
    }
    return 0.0;
}

fn nether_default_block_for_y(y: i32) -> u16 {
    if y < NETHER_MIN_Y || y >= NETHER_GEN_HEIGHT { return blocks::AIR; }
    if y == NETHER_MIN_Y || y == NETHER_BEDROCK_ROOF_Y { return blocks::BEDROCK; }
    if y < NETHER_SEA_LEVEL { return blocks::LAVA; }
    return blocks::AIR;
}
