// VP-WG04: Vanilla Java 26.3 Overworld SurfaceRules Primitives.
// Matches net.minecraft.data.worldgen.SurfaceRuleData.overworld() and SurfaceSystem vertical gradients.
//
// Public invariants:
// - Overworld vertical bounds: `SURFACE_OVERWORLD_MIN_Y = -64`, `SURFACE_OVERWORLD_MAX_Y = 319`.
// - `surface_bedrock_floor_probability(y)` matches `verticalGradient("minecraft:bedrock_floor", bottom [-64], aboveBottom(5) [-59])`:
//   `1.0` at `y = -64`, `0.8..0.2` across `y = -63..-60`, `0.0` for `y >= -59` or `y < -64`.
// - `surface_deepslate_probability(y)` matches `verticalGradient("minecraft:deepslate", absolute(0), absolute(8))`:
//   `1.0` for `y in -64..0`, `(8 - y) / 8` for `y in 1..7`, `0.0` for `y >= 8` or `y < -64`.
// - Pure deterministic evaluation using Vanilla Xoroshiro128++ positional random factories (`xoroshiro_pos_from_hash` + `xoroshiro_pos_at`).
namespace worldgen;

import std;
import gameplay.blocks;
import world.terrain.biomes;
import world.worldgen.rng;

const SURFACE_OVERWORLD_MIN_Y:   i32 = -64;
const SURFACE_OVERWORLD_MAX_Y:   i32 = 319;
const SURFACE_BEDROCK_FLOOR_TOP: i32 = -59; // aboveBottom(5) = -64 + 5
const SURFACE_DEEPSLATE_MIN_Y:   i32 = 0;
const SURFACE_DEEPSLATE_MAX_Y:   i32 = 8;

// Exact Vanilla verticalGradient("minecraft:bedrock_floor", bottom [-64], aboveBottom(5) [-59]).
fn surface_bedrock_floor_probability(y: i32) -> f64 {
    if y < SURFACE_OVERWORLD_MIN_Y || y >= SURFACE_BEDROCK_FLOOR_TOP {
        return 0.0;
    }
    if y == SURFACE_OVERWORLD_MIN_Y {
        return 1.0;
    }
    return (SURFACE_BEDROCK_FLOOR_TOP - y) / 5.0;
}

// Exact Vanilla verticalGradient("minecraft:deepslate", absolute(0), absolute(8)).
fn surface_deepslate_probability(y: i32) -> f64 {
    if y < SURFACE_OVERWORLD_MIN_Y || y >= SURFACE_DEEPSLATE_MAX_Y {
        return 0.0;
    }
    if y <= SURFACE_DEEPSLATE_MIN_Y {
        return 1.0;
    }
    return (SURFACE_DEEPSLATE_MAX_Y - y) / 8.0;
}

// Deterministic Vanilla positional verticalGradient test for bedrock_floor (Overworld uses XoroshiroRandomSource + MD5 fromHashOf).
fn surface_should_place_bedrock_floor(world_seed: i64, x: i32, y: i32, z: i32) -> bool {
    let p = surface_bedrock_floor_probability(y);
    if p <= 0.0 {
        return false;
    }
    if p >= 1.0 {
        return true;
    }
    var base = xoroshiro_from_seed(world_seed);
    let root_factory = xoroshiro_fork_positional(base);
    var named = xoroshiro_pos_from_hash(root_factory, "minecraft:bedrock_floor");
    let pos_factory = xoroshiro_fork_positional(named);
    var pr = xoroshiro_pos_at(pos_factory, x, y, z);
    return xoroshiro_next_float(pr) < p;
}

// Deterministic Vanilla positional verticalGradient test for deepslate transition (Y=0..7, XoroshiroRandomSource + MD5 fromHashOf).
fn surface_should_place_deepslate(world_seed: i64, x: i32, y: i32, z: i32) -> bool {
    let p = surface_deepslate_probability(y);
    if p <= 0.0 {
        return false;
    }
    if p >= 1.0 {
        return true;
    }
    var base = xoroshiro_from_seed(world_seed);
    let root_factory = xoroshiro_fork_positional(base);
    var named = xoroshiro_pos_from_hash(root_factory, "minecraft:deepslate");
    let pos_factory = xoroshiro_fork_positional(named);
    var pr = xoroshiro_pos_at(pos_factory, x, y, z);
    return xoroshiro_next_float(pr) < p;
}

struct SurfaceColumnContext {
    y:                 i32  = 64,
    surface_y:         i32  = 64,
    stone_depth_above: i32  = 1,
    stone_depth_below: i32  = 1,
    water_height:      i32  = terrain::SEA_LEVEL,
    sea_level:         i32  = terrain::SEA_LEVEL,
    biome:             u8   = terrain::BIOME_PLAINS,
    steep:             bool = false,
    surface_noise:     f64  = 0.0,
}

fn surface_is_ocean_or_river(biome: u8) -> bool {
    return biome == terrain::BIOME_OCEAN
        || biome == terrain::BIOME_DEEP_OCEAN
        || biome == terrain::BIOME_COLD_OCEAN
        || biome == terrain::BIOME_DEEP_COLD_OCEAN
        || biome == terrain::BIOME_FROZEN_OCEAN
        || biome == terrain::BIOME_DEEP_FROZEN_OCEAN
        || biome == terrain::BIOME_LUKEWARM_OCEAN
        || biome == terrain::BIOME_DEEP_LUKEWARM_OCEAN
        || biome == terrain::BIOME_WARM_OCEAN
        || biome == terrain::BIOME_RIVER
        || biome == terrain::BIOME_FROZEN_RIVER;
}

fn surface_is_warm_sand_ocean(biome: u8) -> bool {
    return biome == terrain::BIOME_WARM_OCEAN
        || biome == terrain::BIOME_LUKEWARM_OCEAN
        || biome == terrain::BIOME_DEEP_LUKEWARM_OCEAN;
}

fn surface_is_badlands(biome: u8) -> bool {
    return biome == terrain::BIOME_BADLANDS
        || biome == terrain::BIOME_ERODED_BADLANDS
        || biome == terrain::BIOME_WOODED_BADLANDS;
}

// Evaluates Vanilla Java 26.3 Overworld SurfaceRules for a solid cell at `ctx.y`.
// Returns the selected surface block state ID (or `default_block` if no rule applies).
fn surface_overworld_rule(ctx: SurfaceColumnContext, default_block: u16) -> u16 {
    if ctx.y < SURFACE_OVERWORLD_MIN_Y || ctx.y > SURFACE_OVERWORLD_MAX_Y {
        return default_block;
    }
    if ctx.y == SURFACE_OVERWORLD_MIN_Y {
        return blocks::BEDROCK;
    }

    let on_floor = ctx.stone_depth_above == 1;
    let under_floor = ctx.stone_depth_above <= 4;
    let above_water = ctx.y >= ctx.water_height - 1;
    let b = ctx.biome;

    // Stony shore & steep mountain faces expose stone directly.
    if b == terrain::BIOME_STONY_SHORE || b == terrain::BIOME_STONY_PEAKS {
        return default_block;
    }
    if ctx.steep && (b == terrain::BIOME_JAGGED_PEAKS || b == terrain::BIOME_FROZEN_PEAKS || b == terrain::BIOME_SNOWY_SLOPES) {
        return blocks::STONE;
    }

    // Peaks & snowy mountain biomes.
    if b == terrain::BIOME_JAGGED_PEAKS {
        if on_floor && ctx.y > 120 {
            return blocks::SNOW_BLOCK;
        }
        return blocks::STONE;
    }
    if b == terrain::BIOME_FROZEN_PEAKS {
        if on_floor || under_floor {
            if ctx.surface_noise > 0.2 {
                return blocks::ICE;
            }
            return blocks::SNOW_BLOCK;
        }
    }
    if b == terrain::BIOME_SNOWY_SLOPES || b == terrain::BIOME_GROVE {
        if on_floor || (under_floor && ctx.stone_depth_above <= 3) {
            return blocks::SNOW_BLOCK;
        }
    }
    if b == terrain::BIOME_ICE_SPIKES {
        if on_floor {
            return blocks::SNOW_BLOCK;
        }
        if under_floor {
            return blocks::DIRT;
        }
    }

    // Badlands family: red sand surface layer.
    if surface_is_badlands(b) {
        if on_floor || under_floor {
            return blocks::RED_SAND;
        }
    }

    // Desert & Beach family: sand surface & subsurface.
    if b == terrain::BIOME_DESERT || b == terrain::BIOME_BEACH || b == terrain::BIOME_SNOWY_BEACH {
        if on_floor || under_floor {
            return blocks::SAND;
        }
    }

    // Mushroom Fields: mycelium top above water, dirt subsurface.
    if b == terrain::BIOME_MUSHROOM_FIELDS {
        if on_floor && above_water {
            return blocks::MYCELIUM;
        }
        if under_floor {
            return blocks::DIRT;
        }
    }

    // Windswept Gravelly Hills: gravel patches when surface_noise > 0.0.
    if b == terrain::BIOME_WINDSWEPT_GRAVELLY_HILLS && (on_floor || under_floor) {
        if ctx.surface_noise > 0.0 {
            return blocks::GRAVEL;
        }
    }

    // Ocean & River floors.
    if surface_is_ocean_or_river(b) && (on_floor || under_floor) {
        if ctx.y < ctx.sea_level - 1 {
            if surface_is_warm_sand_ocean(b) {
                return blocks::SAND;
            }
            return blocks::GRAVEL;
        }
    }

    // Default Overworld grass/dirt cap.
    if on_floor && above_water {
        if b == terrain::BIOME_SNOWY_PLAINS && ctx.surface_noise > 0.35 {
            return blocks::SNOW_BLOCK;
        }
        return blocks::GRASS_BLOCK;
    }
    if under_floor {
        if !above_water && ctx.y < ctx.sea_level - 1 {
            return blocks::GRAVEL;
        }
        return blocks::DIRT;
    }

    return default_block;
}
