// VP-WG07: Vanilla Java 26.3 The End Worldgen Primitives.
// - Main & outer End islands (`EndIslandDensityFunction` + `TheEndBiomeSource` thresholds).
// - Obsidian pillar exact geometry (`EndSpikeFeature.placeSpike`: `r^2 + 1`, `minY=0..height-1`, guarded cage `height..height+3`).
// - End Gateway 20-slot ring (`EndDragonFight`: radius 96, Y=75, shuffled via LegacyRandom(seed)),
//   3x5x3 `EndGatewayFeature` layout, and outer End return gateway (`rarity=700`, `surface_y + 3..9`).
// - Exit portal fountain (`EndPodiumFeature`: radius 4, rim `2.5 < d <= 3.5`, inactive until dragon defeat).
//
// Public invariants:
// - Pure deterministic Vanilla Java 26.3 math (zero global mutable state); identical `(seed, coords)`
//   always yields identical density, biome, spike geometry, and gateway coordinates.
// - Complements `world.worldgen.nether_end` (`EndSpike`, `end_spikes_for_seed`, `SimplexNoise2D`) without duplication.
namespace worldgen;

import std;
import math;
import gameplay.blocks;
import world.terrain.biomes;
import world.worldgen.rng;
import world.worldgen.nether_end;

const END_ISLAND_CONSUME_COUNT:   i32 = 17292;
const END_MAIN_ISLAND_SECTION_R2: i64 = 4096;

const END_SPIKE_RING_RADIUS:     f64 = 42.0;
const END_SPIKE_MIN_Y:           i32 = 0;
const END_SPIKE_AIR_CLEAR_MIN_Y: i32 = 66;

const END_GATEWAY_COUNT:         i32 = 20;
const END_GATEWAY_RING_RADIUS:   f64 = 96.0;
const END_GATEWAY_RING_Y:        i32 = 75;
const END_GATEWAY_RETURN_RARITY: i32 = 700;

const END_SPAWN_PLATFORM_X: i32 = 100;
const END_SPAWN_PLATFORM_Y: i32 = 48;
const END_SPAWN_PLATFORM_Z: i32 = 0;

struct EndBlockPos {
    x: i32 = 0,
    y: i32 = 0,
    z: i32 = 0,
}

struct EndCrystalPos {
    x: f64 = 0.0,
    y: f64 = 0.0,
    z: f64 = 0.0,
}

fn end_clamp_f32(v: f32, lo: f32, hi: f32) -> f32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// --- 1. Main & Outer End Islands (EndIslandDensityFunction + TheEndBiomeSource) ---

// Exact Java 26.3 EndIslandDensityFunction(long seed): LegacyRandom(seed) -> consumeCount(17292) -> SimplexNoise.
fn end_island_simplex(world_seed: i64) -> SimplexNoise2D {
    var r = legacy_from_seed(world_seed);
    legacy_consume(r, END_ISLAND_CONSUME_COUNT);
    return simplex_from_legacy(r);
}

// Exact Java 26.3 EndIslandDensityFunction.getHeightValue(SimplexNoise, int x, int z),
// where x = blockX / 8 and z = blockZ / 8 (Java truncating integer division).
fn end_island_height_value(sn: SimplexNoise2D&, x: i32, z: i32) -> f32 {
    let i = x / 2;
    let j = z / 2;
    let k = x % 2;
    let l = z % 2;

    let fx: f64 = x;
    let fz: f64 = z;
    var f: f32 = (100.0 - sqrt(fx * fx + fz * fz) * 8.0) as f32;
    f = end_clamp_f32(f, -100.0, 80.0);

    let i64_i: i64 = i;
    let i64_j: i64 = j;
    var m: i32 = -12;
    while m <= 12 {
        var n: i32 = -12;
        while n <= 12 {
            let o: i64 = i64_i + m;
            let p: i64 = i64_j + n;
            if o * o + p * p > END_MAIN_ISLAND_SECTION_R2 && simplex_sample_2d(sn, o, p) < -0.9 {
                let ao = (if o < 0 { -o } else { o }) as f64;
                let ap = (if p < 0 { -p } else { p }) as f64;
                let raw = ao * 3439.0 + ap * 147.0;
                let g = (raw - floor(raw / 13.0) * 13.0) + 9.0;
                let h: f64 = k - m * 2;
                let q: f64 = l - n * 2;
                let r = end_clamp_f32((100.0 - sqrt(h * h + q * q) * g) as f32, -100.0, 80.0);
                if r > f {
                    f = r;
                }
            }
            n++;
        }
        m++;
    }
    return f;
}

// Exact Java 26.3 EndIslandDensityFunction.compute(FunctionContext).
fn end_island_density(sn: SimplexNoise2D&, block_x: i32, block_z: i32) -> f64 {
    let hv: f64 = end_island_height_value(sn, block_x / 8, block_z / 8);
    return (hv - 8.0) / 128.0;
}

// Exact Java 26.3 TheEndBiomeSource central island radius check (section^2 <= 4096 -> 1024 blocks).
fn end_is_main_island_section(sec_x: i32, sec_z: i32) -> bool {
    let sx: i64 = sec_x;
    let sz: i64 = sec_z;
    return (sx * sx + sz * sz) <= END_MAIN_ISLAND_SECTION_R2;
}

// Exact Java 26.3 TheEndBiomeSource.getNoiseBiome(quartX, quartY, quartZ) erosion thresholds.
fn end_select_biome(sn: SimplexNoise2D&, quart_x: i32, quart_z: i32) -> u8 {
    let block_x = quart_x * 4;
    let block_z = quart_z * 4;
    let sec_x = block_x >> 4;
    let sec_z = block_z >> 4;
    if end_is_main_island_section(sec_x, sec_z) {
        return terrain::BIOME_THE_END;
    }
    let sample_x = (sec_x * 2 + 1) * 8;
    let sample_z = (sec_z * 2 + 1) * 8;
    let erosion = end_island_density(sn, sample_x, sample_z);
    if erosion > 0.25 {
        return terrain::BIOME_END_HIGHLANDS;
    }
    if erosion >= -0.0625 {
        return terrain::BIOME_END_MIDLANDS;
    }
    if erosion < -0.21875 {
        return terrain::BIOME_SMALL_END_ISLANDS;
    }
    return terrain::BIOME_END_BARRENS;
}

// --- 2. Obsidian Pillars (EndSpikeFeature.placeSpike) ---

// Exact Java 26.3 column inclusion test: distToLowCornerSqr <= radius^2 + 1.
fn end_spike_contains_column(sp: EndSpike, wx: i32, wz: i32) -> bool {
    let dx = wx - sp.center_x;
    let dz = wz - sp.center_z;
    return (dx * dx + dz * dz) <= (sp.radius * sp.radius + 1);
}

// Returns the Vanilla Java 26.3 block ID for `(wx, wy, wz)` belonging to `sp`,
// or `-1` if this coordinate is outside the spike & cage footprint.
// - Obsidian fills `0 <= wy < sp.height` inside `dx^2 + dz^2 <= radius^2 + 1`.
// - Air clears `wy >= 66` inside `|dx| <= radius && |dz| <= radius` outside the obsidian column.
// - Bedrock pedestal sits at `(center_x, sp.height, center_z)`.
// - Guarded iron-bars cage wraps `|dx| <= 2, |dz| <= 2, wy in [sp.height .. sp.height + 3]`
//   (walls on `|dx| == 2 || |dz| == 2`, roof on `wy == sp.height + 3`).
fn end_spike_block_at(sp: EndSpike, wx: i32, wy: i32, wz: i32, iron_bars_id: u16) -> i32 {
    if wy < END_SPIKE_MIN_Y { return -1; }
    let dx = wx - sp.center_x;
    let dz = wz - sp.center_z;
    let adx = if dx < 0 { -dx } else { dx };
    let adz = if dz < 0 { -dz } else { dz };

    if sp.guarded && iron_bars_id != blocks::AIR && adx <= 2 && adz <= 2 {
        let dy = wy - sp.height;
        if dy >= 0 && dy <= 3 {
            if adx == 2 || adz == 2 || dy == 3 {
                return iron_bars_id;
            }
        }
    }

    if dx == 0 && dz == 0 && wy == sp.height {
        return blocks::BEDROCK;
    }

    if adx <= sp.radius && adz <= sp.radius && wy <= sp.height {
        if end_spike_contains_column(sp, wx, wz) && wy < sp.height {
            return blocks::OBSIDIAN;
        }
        if wy >= END_SPIKE_AIR_CLEAR_MIN_Y {
            return blocks::AIR;
        }
    }
    return -1;
}

// Exact Java 26.3 EndCrystal spawn position atop a pillar: (centerX + 0.5, height + 1.0, centerZ + 0.5).
fn end_spike_crystal_pos(sp: EndSpike) -> EndCrystalPos {
    return EndCrystalPos {
        x: sp.center_x + 0.5,
        y: sp.height + 1.0,
        z: sp.center_z + 0.5,
    };
}

// --- 3. End Gateway Placement (EndDragonFight + EndGatewayFeature) ---

// Exact Java 26.3 EndDragonFight gateway unlock order: LegacyRandom(world_seed) Fisher-Yates shuffle of 0..19.
fn end_gateway_ring_order(world_seed: i64) -> i32[20] {
    var rng = legacy_from_seed(world_seed);
    var order: i32[20] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19];
    var i:     i32     = END_GATEWAY_COUNT;
    while i > 1 {
        let j = legacy_next_int_bound(rng, i);
        let tmp = order[i - 1];
        order[i - 1] = order[j];
        order[j] = tmp;
        i--;
    }
    return order;
}

// Exact Java 26.3 EndDragonFight.spawnNewGateway(): 20 gateways on radius 96 at Y = 75.
fn end_gateway_ring_pos(gateway_index: i32) -> EndBlockPos {
    let idx = ((gateway_index % END_GATEWAY_COUNT) + END_GATEWAY_COUNT) % END_GATEWAY_COUNT;
    let angle = 2.0 * (-3.141592653589793 + 0.15707963267948966 * idx);
    let gx = floor(END_GATEWAY_RING_RADIUS * cos(angle)) as i32;
    let gz = floor(END_GATEWAY_RING_RADIUS * sin(angle)) as i32;
    return EndBlockPos { x: gx, y: END_GATEWAY_RING_Y, z: gz };
}

// Exact Java 26.3 EndGatewayFeature.place() 3x5x3 block layout for dx,dz in [-1..1], dy in [-2..2].
// Produces 1 end_gateway at (0,0,0), 12 bedrock (5-block '+' at dy=+-1, single cap at dy=+-2), else AIR.
fn end_gateway_block_at(dx: i32, dy: i32, dz: i32, gateway_blk: u16) -> u16 {
    let is_x = dx == 0;
    let is_y = dy == 0;
    let is_z = dz == 0;
    let is_cap = dy == 2 || dy == -2;
    if is_x && is_y && is_z {
        return gateway_blk;
    }
    if is_y {
        return blocks::AIR;
    }
    if is_cap && is_x && is_z {
        return blocks::BEDROCK;
    }
    if (is_x || is_z) && !is_cap {
        return blocks::BEDROCK;
    }
    return blocks::AIR;
}

// Exact Java 26.3 `end_gateway_return` placed feature rarity filter (1 in 700 chunks in end_highlands).
fn end_outer_gateway_passes_rarity(r: LegacyRandom&) -> bool {
    return legacy_next_int_bound(r, END_GATEWAY_RETURN_RARITY) == 0;
}

// Exact Java 26.3 `end_gateway_return` Y placement: heightmap + UniformInt(3, 9).
fn end_outer_gateway_height(surface_y: i32, r: LegacyRandom&) -> i32 {
    return surface_y + 3 + legacy_next_int_bound(r, 7);
}

// --- 4. Exit Portal Fountain (EndPodiumFeature) ---

// Exact Java 26.3 EndPodiumFeature geometry for dx,dz in [-4..4], dy in [-1..32].
// Returns block ID or `-1` outside the radius-3.5 podium footprint.
fn end_podium_block_at(dx: i32, dy: i32, dz: i32, active: bool, end_portal_blk: u16) -> i32 {
    if dy < -1 || dy > 32 { return -1; }
    let r2 = dx * dx + dz * dz;
    // dist <= 3.5 <=> r2 <= 12.25 <=> r2 <= 12; dist <= 2.5 <=> r2 <= 6.25 <=> r2 <= 6
    if r2 > 12 { return -1; }
    if dx == 0 && dz == 0 && dy >= 0 && dy <= 3 {
        return blocks::BEDROCK;
    }
    if dy < 0 {
        if r2 <= 6 { return blocks::BEDROCK; }
        return blocks::END_STONE;
    }
    if dy > 0 {
        return blocks::AIR;
    }
    // dy == 0
    if r2 > 6 {
        return blocks::BEDROCK;
    }
    if active && end_portal_blk != blocks::AIR {
        return end_portal_blk;
    }
    return blocks::AIR;
}
