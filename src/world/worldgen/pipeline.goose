// WG11 + WG12+WG13: Java 26.3 ChunkStatus Pipeline, Exact Heightmaps, Per-Section Counters,
// Chunk Order-Invariance, and Bedrock 26.66 Structural/Statistical Worldgen Parity Helpers.
//
// Public invariants:
// - `ChunkStatus` advances strictly one stage at a time (`0..11`, `STATUS_EMPTY`..`STATUS_FULL`).
// - `compute_section_counts` returns zeroed counts for out-of-range `sec` (`< 0 || >= 24`); heightmap helpers
//   return `y + 1` of the highest matching block or `chunk::MIN_Y` (`-64`) when empty.
namespace worldgen;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;

// Exact Java 26.3 ChunkStatus progression (12 stages, 0..11).
const STATUS_EMPTY:                i32 = 0;
const STATUS_STRUCTURE_STARTS:     i32 = 1;
const STATUS_STRUCTURE_REFERENCES: i32 = 2;
const STATUS_BIOMES:               i32 = 3;
const STATUS_NOISE:                i32 = 4;
const STATUS_SURFACE:              i32 = 5;
const STATUS_CARVERS:              i32 = 6;
const STATUS_FEATURES:             i32 = 7;
const STATUS_INITIALIZE_LIGHT:     i32 = 8;
const STATUS_LIGHT:                i32 = 9;
const STATUS_SPAWN:                i32 = 10;
const STATUS_FULL:                 i32 = 11;

fn status_can_advance(current: i32, next: i32) -> bool {
    return current >= STATUS_EMPTY && next == current + 1 && next <= STATUS_FULL;
}

// Per-section header counts (addresses Squad 10 ICR-1 & WORLDGEN_PARITY_REPORT non_air/fluid parity).
struct SectionBlockCounts {
    non_air:  i32 = 0,
    fluids:   i32 = 0,
    tickable: i32 = 0,
}

fn compute_section_counts(c: chunk::Chunk&, sec: i32) -> SectionBlockCounts {
    var out = SectionBlockCounts {};
    if sec < 0 || sec >= chunk::SECTIONS { return out; }
    let base_y = chunk::MIN_Y + sec * 16;
    for ly in 16 {
        let y = base_y + (ly as i32);
        for lz in 16 {
            for lx in 16 {
                let st = chunk::get_block(c, lx as i32, y, lz as i32);
                if !blocks::is_air_like(st) {
                    out.non_air++;
                }
                if blocks::is_water(st) || blocks::is_lava(st) {
                    out.fluids++;
                }
                if blocks::is_leaves(st) || st == blocks::GRASS_BLOCK || st == blocks::FARMLAND {
                    out.tickable++;
                }
            }
        }
    }
    return out;
}

// Exact Java 26.3 Heightmap predicates (returns y + 1 of highest matching block, or MIN_Y).
fn heightmap_world_surface(c: chunk::Chunk&, lx: i32, lz: i32) -> i32 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if !blocks::is_air_like(st) {
            return y + 1;
        }
        y--;
    }
    return chunk::MIN_Y;
}

fn heightmap_motion_blocking(c: chunk::Chunk&, lx: i32, lz: i32) -> i32 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if blocks::is_solid(st) || blocks::is_water(st) || blocks::is_lava(st) {
            return y + 1;
        }
        y--;
    }
    return chunk::MIN_Y;
}

fn heightmap_motion_blocking_no_leaves(c: chunk::Chunk&, lx: i32, lz: i32) -> i32 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if !blocks::is_leaves(st) && (blocks::is_solid(st) || blocks::is_water(st) || blocks::is_lava(st)) {
            return y + 1;
        }
        y--;
    }
    return chunk::MIN_Y;
}

fn heightmap_ocean_floor(c: chunk::Chunk&, lx: i32, lz: i32) -> i32 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if blocks::is_solid(st) {
            return y + 1;
        }
        y--;
    }
    return chunk::MIN_Y;
}

// Deterministic FNV-1a 64-bit hash of a chunk's full 98,304 block states + 1,536 3D biome cells.
fn hash_chunk_contents(c: chunk::Chunk&) -> u64 {
    var h: u64 = 14695981039346656037;
    var y = chunk::MIN_Y;
    while y <= chunk::MAX_Y {
        for z in 16 {
            for x in 16 {
                let st = chunk::get_block(c, x as i32, y, z as i32) as u64;
                h = (h ^ (st & 0xFF)) * 1099511628211;
                h = (h ^ ((st >> 8) & 0xFF)) * 1099511628211;
            }
        }
        y++;
    }
    for i in chunk::BIOME_COUNT {
        h = (h ^ chunk::get_biome_cell(c, i)) * 1099511628211;
    }
    return h;
}

// WG12+WG13: Bedrock 26.66 (Protocol 2225) structural & statistical worldgen invariants.
struct DimensionParityBounds {
    min_y:         i32 = -64,
    max_y:         i32 = 319,
    subchunks:     i32 = 24,
    sea_level:     i32 = 63,
    bedrock_floor: i32 = -64,
}

fn bedrock_2666_bounds_overworld() -> DimensionParityBounds {
    return DimensionParityBounds { min_y: -64, max_y: 319, subchunks: 24, sea_level: 63, bedrock_floor: -64 };
}

fn bedrock_2666_bounds_nether() -> DimensionParityBounds {
    return DimensionParityBounds { min_y: 0, max_y: 127, subchunks: 8, sea_level: 31, bedrock_floor: 0 };
}

fn bedrock_2666_bounds_end() -> DimensionParityBounds {
    return DimensionParityBounds { min_y: 0, max_y: 255, subchunks: 16, sea_level: 0, bedrock_floor: 0 };
}

fn verify_chunk_bedrock_invariants(c: chunk::Chunk&, bounds: DimensionParityBounds) -> bool {
    // 1. All 1,536 biome IDs must be valid Java 26.3 / Bedrock 26.66 canonical IDs (< 67).
    for i in chunk::BIOME_COUNT {
        if chunk::get_biome_cell(c, i) >= terrain::BIOME_COUNT {
            return false;
        }
    }
    // 2. For Overworld/Nether, bedrock floor layer must contain at least 1 bedrock block.
    if bounds.sea_level > 0 {
        var found_bedrock = false;
        for z in 16 {
            for x in 16 {
                if chunk::get_block(c, x as i32, bounds.bedrock_floor, z as i32) == blocks::BEDROCK {
                    found_bedrock = true;
                    break;
                }
            }
            if found_bedrock { break; }
        }
        if !found_bedrock { return false; }
    }
    return true;
}
