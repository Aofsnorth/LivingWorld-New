// VP-WG03: Vanilla Java 26.3 Multi-Noise Overworld Biome Placement & Climate Parameters.
// Matches net.minecraft.world.level.biome.OverworldBiomeBuilder, NoiseRouterData.peaksAndValleys,
// and canonical Minecraft Java 26.3 biome IDs (67 biomes, 0..66, including dappled_forest & sulfur_caves).
//
// Public invariants:
// - Pure deterministic 6D climate math and table lookups (zero global mutable state).
// - Every returned biome ID is strictly in `0..terrain::BIOME_COUNT - 1` (`0..66`).
// - Complements `world.worldgen.climate` (`ClimateParam`, `ClimateTarget`, `climate_quantize`,
//   `nether_biome_points`, `biome_zoom_quart_coord`) without symbol duplication.
namespace worldgen;

import std;
import world.terrain.biomes;
import world.worldgen.climate;

const BIOME_NONE: u8 = 255;

// Exact Vanilla Java OverworldBiomeBuilder quantized climate thresholds (scale = 10000).
const Q_TEMP_0_MAX: i64 = -4500;
const Q_TEMP_1_MAX: i64 = -1500;
const Q_TEMP_2_MAX: i64 = 2000;
const Q_TEMP_3_MAX: i64 = 5500;

const Q_HUM_0_MAX: i64 = -3500;
const Q_HUM_1_MAX: i64 = -1000;
const Q_HUM_2_MAX: i64 = 1000;
const Q_HUM_3_MAX: i64 = 3000;

const Q_EROS_0_MAX: i64 = -7800;
const Q_EROS_1_MAX: i64 = -3750;
const Q_EROS_2_MAX: i64 = -2225;
const Q_EROS_3_MAX: i64 = 500;
const Q_EROS_4_MAX: i64 = 4500;
const Q_EROS_5_MAX: i64 = 5500;

const Q_CONT_MUSHROOM_MAX:    i64 = -10500;
const Q_CONT_DEEP_OCEAN_MAX:  i64 = -4550;
const Q_CONT_OCEAN_MAX:       i64 = -1900;
const Q_CONT_COAST_MAX:       i64 = -1100;
const Q_CONT_NEAR_INLAND_MAX: i64 = 300;
const Q_CONT_MID_INLAND_MAX:  i64 = 3000;

const Q_DEPTH_UNDERGROUND_MIN: i64 = 2000;
const Q_DEPTH_UNDERGROUND_MAX: i64 = 9000;
const Q_DEPTH_DEEP_DARK_MIN:   i64 = 10000;

const Q_DRIPSTONE_CONT_MIN: i64 = 8000;
const Q_LUSH_HUM_MIN:       i64 = 7000;
const Q_SULFUR_TEMP_MIN:    i64 = 5500;

fn biome_f32_abs(x: f32) -> f32 {
    if x < 0.0 { return -x; }
    return x;
}

// Exact Vanilla NoiseRouterData.peaksAndValleys(float weirdness):
// -(| |w| - 2/3 | - 1/3) * 3.0 == 1.0 - |3.0 * |w| - 2.0|
fn biome_peaks_and_valleys(weirdness: f32) -> f32 {
    let aw = biome_f32_abs(weirdness);
    return -(biome_f32_abs(aw - 0.6666667) - 0.33333334) * 3.0;
}

// Canonical Vanilla OverworldBiomeBuilder 1D parameter spans.
fn overworld_temperature_spans() -> ClimateParam[5] {
    return [
        climate_param_span(-1.0, -0.45),
        climate_param_span(-0.45, -0.15),
        climate_param_span(-0.15, 0.2),
        climate_param_span(0.2, 0.55),
        climate_param_span(0.55, 1.0),
    ];
}

fn overworld_humidity_spans() -> ClimateParam[5] {
    return [
        climate_param_span(-1.0, -0.35),
        climate_param_span(-0.35, -0.1),
        climate_param_span(-0.1, 0.1),
        climate_param_span(0.1, 0.3),
        climate_param_span(0.3, 1.0),
    ];
}

fn overworld_erosion_spans() -> ClimateParam[7] {
    return [
        climate_param_span(-1.0, -0.78),
        climate_param_span(-0.78, -0.375),
        climate_param_span(-0.375, -0.2225),
        climate_param_span(-0.2225, 0.05),
        climate_param_span(0.05, 0.45),
        climate_param_span(0.45, 0.55),
        climate_param_span(0.55, 1.0),
    ];
}

fn biome_temp_band(q_temp: i64) -> i32 {
    if q_temp < Q_TEMP_0_MAX { return 0; }
    if q_temp < Q_TEMP_1_MAX { return 1; }
    if q_temp < Q_TEMP_2_MAX { return 2; }
    if q_temp < Q_TEMP_3_MAX { return 3; }
    return 4;
}

fn biome_humidity_band(q_hum: i64) -> i32 {
    if q_hum < Q_HUM_0_MAX { return 0; }
    if q_hum < Q_HUM_1_MAX { return 1; }
    if q_hum < Q_HUM_2_MAX { return 2; }
    if q_hum < Q_HUM_3_MAX { return 3; }
    return 4;
}

fn biome_erosion_band(q_eros: i64) -> i32 {
    if q_eros < Q_EROS_0_MAX { return 0; }
    if q_eros < Q_EROS_1_MAX { return 1; }
    if q_eros < Q_EROS_2_MAX { return 2; }
    if q_eros < Q_EROS_3_MAX { return 3; }
    if q_eros < Q_EROS_4_MAX { return 4; }
    if q_eros < Q_EROS_5_MAX { return 5; }
    return 6;
}

// Dimension & category predicates over canonical Java 26.3 biome IDs (0..66).
fn biome_is_nether(biome_id: u8) -> bool {
    return biome_id == terrain::BIOME_NETHER_WASTES
        || biome_id == terrain::BIOME_SOUL_SAND_VALLEY
        || biome_id == terrain::BIOME_CRIMSON_FOREST
        || biome_id == terrain::BIOME_WARPED_FOREST
        || biome_id == terrain::BIOME_BASALT_DELTAS;
}

fn biome_is_end(biome_id: u8) -> bool {
    return biome_id == terrain::BIOME_THE_END
        || biome_id == terrain::BIOME_SMALL_END_ISLANDS
        || biome_id == terrain::BIOME_END_MIDLANDS
        || biome_id == terrain::BIOME_END_HIGHLANDS
        || biome_id == terrain::BIOME_END_BARRENS;
}

fn biome_is_cave(biome_id: u8) -> bool {
    return biome_id == terrain::BIOME_DRIPSTONE_CAVES
        || biome_id == terrain::BIOME_LUSH_CAVES
        || biome_id == terrain::BIOME_DEEP_DARK
        || biome_id == terrain::BIOME_SULFUR_CAVES;
}

fn biome_is_ocean(biome_id: u8) -> bool {
    return biome_id == terrain::BIOME_OCEAN
        || biome_id == terrain::BIOME_DEEP_OCEAN
        || biome_id == terrain::BIOME_FROZEN_OCEAN
        || biome_id == terrain::BIOME_DEEP_FROZEN_OCEAN
        || biome_id == terrain::BIOME_COLD_OCEAN
        || biome_id == terrain::BIOME_DEEP_COLD_OCEAN
        || biome_id == terrain::BIOME_LUKEWARM_OCEAN
        || biome_id == terrain::BIOME_DEEP_LUKEWARM_OCEAN
        || biome_id == terrain::BIOME_WARM_OCEAN;
}

fn biome_is_overworld(biome_id: u8) -> bool {
    if !is_valid_263_biome(biome_id) { return false; }
    if biome_id == terrain::BIOME_THE_VOID { return false; }
    return !biome_is_nether(biome_id) && !biome_is_end(biome_id);
}

// Vanilla OverworldBiomeBuilder ocean table (deep: 0, shallow: 1) x temp [0..4].
const OVERWORLD_OCEANS_DEEP: u8[5] = [
    terrain::BIOME_DEEP_FROZEN_OCEAN,
    terrain::BIOME_DEEP_COLD_OCEAN,
    terrain::BIOME_DEEP_OCEAN,
    terrain::BIOME_DEEP_LUKEWARM_OCEAN,
    terrain::BIOME_WARM_OCEAN,
];

const OVERWORLD_OCEANS_SHALLOW: u8[5] = [
    terrain::BIOME_FROZEN_OCEAN,
    terrain::BIOME_COLD_OCEAN,
    terrain::BIOME_OCEAN,
    terrain::BIOME_LUKEWARM_OCEAN,
    terrain::BIOME_WARM_OCEAN,
];

// Vanilla OverworldBiomeBuilder MIDDLE_BIOMES[temp * 5 + hum].
const OVERWORLD_MIDDLE_BIOMES: u8[25] = [
    terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_TAIGA, terrain::BIOME_TAIGA,
    terrain::BIOME_PLAINS, terrain::BIOME_PLAINS, terrain::BIOME_FOREST, terrain::BIOME_TAIGA, terrain::BIOME_OLD_GROWTH_SPRUCE_TAIGA,
    terrain::BIOME_FLOWER_FOREST, terrain::BIOME_PLAINS, terrain::BIOME_FOREST, terrain::BIOME_BIRCH_FOREST, terrain::BIOME_DARK_FOREST,
    terrain::BIOME_SAVANNA, terrain::BIOME_SAVANNA, terrain::BIOME_FOREST, terrain::BIOME_JUNGLE, terrain::BIOME_JUNGLE,
    terrain::BIOME_DESERT, terrain::BIOME_DESERT, terrain::BIOME_DESERT, terrain::BIOME_DESERT, terrain::BIOME_DESERT,
];

// Vanilla OverworldBiomeBuilder MIDDLE_BIOMES_VARIANT[temp * 5 + hum] (weirdness >= 0; includes dappled_forest at T2,H2).
const OVERWORLD_MIDDLE_BIOMES_VARIANT: u8[25] = [
    terrain::BIOME_ICE_SPIKES, BIOME_NONE, terrain::BIOME_SNOWY_TAIGA, BIOME_NONE, BIOME_NONE,
    BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE, terrain::BIOME_OLD_GROWTH_PINE_TAIGA,
    terrain::BIOME_SUNFLOWER_PLAINS, BIOME_NONE, terrain::BIOME_DAPPLED_FOREST, terrain::BIOME_OLD_GROWTH_BIRCH_FOREST, BIOME_NONE,
    BIOME_NONE, BIOME_NONE, terrain::BIOME_PLAINS, terrain::BIOME_SPARSE_JUNGLE, terrain::BIOME_BAMBOO_JUNGLE,
    BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE,
];

// Vanilla OverworldBiomeBuilder PLATEAU_BIOMES[temp * 5 + hum].
const OVERWORLD_PLATEAU_BIOMES: u8[25] = [
    terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_PLAINS, terrain::BIOME_SNOWY_TAIGA, terrain::BIOME_SNOWY_TAIGA,
    terrain::BIOME_MEADOW, terrain::BIOME_MEADOW, terrain::BIOME_FOREST, terrain::BIOME_TAIGA, terrain::BIOME_OLD_GROWTH_SPRUCE_TAIGA,
    terrain::BIOME_MEADOW, terrain::BIOME_MEADOW, terrain::BIOME_MEADOW, terrain::BIOME_MEADOW, terrain::BIOME_DARK_FOREST,
    terrain::BIOME_SAVANNA_PLATEAU, terrain::BIOME_SAVANNA_PLATEAU, terrain::BIOME_FOREST, terrain::BIOME_FOREST, terrain::BIOME_JUNGLE,
    terrain::BIOME_BADLANDS, terrain::BIOME_BADLANDS, terrain::BIOME_BADLANDS, terrain::BIOME_WOODED_BADLANDS, terrain::BIOME_WOODED_BADLANDS,
];

// Vanilla OverworldBiomeBuilder PLATEAU_BIOMES_VARIANT[temp * 5 + hum] (includes pale_garden at T2,H4).
const OVERWORLD_PLATEAU_BIOMES_VARIANT: u8[25] = [
    terrain::BIOME_ICE_SPIKES, BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE,
    terrain::BIOME_CHERRY_GROVE, BIOME_NONE, terrain::BIOME_MEADOW, terrain::BIOME_MEADOW, terrain::BIOME_OLD_GROWTH_PINE_TAIGA,
    terrain::BIOME_CHERRY_GROVE, terrain::BIOME_CHERRY_GROVE, terrain::BIOME_FOREST, terrain::BIOME_BIRCH_FOREST, terrain::BIOME_PALE_GARDEN,
    BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE,
    terrain::BIOME_ERODED_BADLANDS, terrain::BIOME_ERODED_BADLANDS, BIOME_NONE, BIOME_NONE, BIOME_NONE,
];

// Vanilla OverworldBiomeBuilder SHATTERED_BIOMES[temp * 5 + hum].
const OVERWORLD_SHATTERED_BIOMES: u8[25] = [
    terrain::BIOME_WINDSWEPT_GRAVELLY_HILLS, terrain::BIOME_WINDSWEPT_GRAVELLY_HILLS, terrain::BIOME_WINDSWEPT_HILLS, terrain::BIOME_WINDSWEPT_FOREST, terrain::BIOME_WINDSWEPT_FOREST,
    terrain::BIOME_WINDSWEPT_GRAVELLY_HILLS, terrain::BIOME_WINDSWEPT_GRAVELLY_HILLS, terrain::BIOME_WINDSWEPT_HILLS, terrain::BIOME_WINDSWEPT_FOREST, terrain::BIOME_WINDSWEPT_FOREST,
    terrain::BIOME_WINDSWEPT_HILLS, terrain::BIOME_WINDSWEPT_HILLS, terrain::BIOME_WINDSWEPT_HILLS, terrain::BIOME_WINDSWEPT_FOREST, terrain::BIOME_WINDSWEPT_FOREST,
    BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE,
    BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE, BIOME_NONE,
];

fn pick_middle_biome(t: i32, h: i32, weird_pos: bool) -> u8 {
    let idx = t * 5 + h;
    if weird_pos {
        let v = OVERWORLD_MIDDLE_BIOMES_VARIANT[idx];
        if v != BIOME_NONE { return v; }
    }
    return OVERWORLD_MIDDLE_BIOMES[idx];
}

fn pick_badlands_biome(h: i32, weird_pos: bool) -> u8 {
    if h < 2 {
        return if weird_pos { terrain::BIOME_ERODED_BADLANDS } else { terrain::BIOME_BADLANDS };
    }
    if h < 3 { return terrain::BIOME_BADLANDS; }
    return terrain::BIOME_WOODED_BADLANDS;
}

fn pick_middle_biome_or_badlands(t: i32, h: i32, weird_pos: bool) -> u8 {
    if t == 4 { return pick_badlands_biome(h, weird_pos); }
    return pick_middle_biome(t, h, weird_pos);
}

fn pick_plateau_biome(t: i32, h: i32, weird_pos: bool) -> u8 {
    let idx = t * 5 + h;
    if weird_pos {
        let v = OVERWORLD_PLATEAU_BIOMES_VARIANT[idx];
        if v != BIOME_NONE { return v; }
    }
    return OVERWORLD_PLATEAU_BIOMES[idx];
}

fn pick_shattered_biome(t: i32, h: i32, weird_pos: bool) -> u8 {
    let idx = t * 5 + h;
    let s = OVERWORLD_SHATTERED_BIOMES[idx];
    if s != BIOME_NONE { return s; }
    return pick_middle_biome(t, h, weird_pos);
}

fn pick_slope_biome(t: i32, h: i32, weird_pos: bool) -> u8 {
    if t >= 3 { return pick_plateau_biome(t, h, weird_pos); }
    if h <= 1 { return terrain::BIOME_SNOWY_SLOPES; }
    return terrain::BIOME_GROVE;
}

fn pick_peak_biome(t: i32, h: i32, weird_pos: bool) -> u8 {
    if t <= 2 {
        return if weird_pos { terrain::BIOME_FROZEN_PEAKS } else { terrain::BIOME_JAGGED_PEAKS };
    }
    if t == 3 { return terrain::BIOME_STONY_PEAKS; }
    return pick_badlands_biome(h, weird_pos);
}

fn pick_beach_biome(t: i32) -> u8 {
    if t == 0 { return terrain::BIOME_SNOWY_BEACH; }
    if t == 4 { return terrain::BIOME_DESERT; }
    return terrain::BIOME_BEACH;
}

fn pick_swamp_biome(t: i32) -> u8 {
    if t == 1 || t == 2 { return terrain::BIOME_SWAMP; }
    if t >= 3 { return terrain::BIOME_MANGROVE_SWAMP; }
    return terrain::BIOME_SNOWY_PLAINS;
}

fn pick_middle_or_shattered_savanna(t: i32, h: i32, weird_pos: bool) -> u8 {
    if t > 1 && h < 4 && weird_pos {
        return terrain::BIOME_WINDSWEPT_SAVANNA;
    }
    return pick_middle_biome(t, h, weird_pos);
}

// Vanilla OverworldBiomeBuilder 6D climate selector (surface + underground cave layers).
// Evaluates exact quantized 6D ClimateTarget produced by worldgen::climate_target(...).
fn select_overworld_biome_climate(target: ClimateTarget) -> u8 {
    let t = biome_temp_band(target.temperature);
    let h = biome_humidity_band(target.humidity);
    let e = biome_erosion_band(target.erosion);
    let c = target.continentalness;
    let d = target.depth;
    let w = climate_unquantize(target.weirdness);
    let weird_pos = target.weirdness >= 0;

    // 1. Underground & bottom cave biomes (OverworldBiomeBuilder.addUndergroundBiomes)
    if d >= Q_DEPTH_DEEP_DARK_MIN && e <= 1 {
        return terrain::BIOME_DEEP_DARK;
    }
    if d >= Q_DEPTH_UNDERGROUND_MIN && d <= Q_DEPTH_UNDERGROUND_MAX {
        if c >= Q_DRIPSTONE_CONT_MIN {
            return terrain::BIOME_DRIPSTONE_CAVES;
        }
        if target.humidity >= Q_LUSH_HUM_MIN {
            return terrain::BIOME_LUSH_CAVES;
        }
        if target.temperature >= Q_SULFUR_TEMP_MIN {
            return terrain::BIOME_SULFUR_CAVES;
        }
    }

    // 2. Off-coast biomes (OverworldBiomeBuilder.addOffCoastBiomes)
    if c < Q_CONT_MUSHROOM_MAX {
        return terrain::BIOME_MUSHROOM_FIELDS;
    }
    if c < Q_CONT_DEEP_OCEAN_MAX {
        return OVERWORLD_OCEANS_DEEP[t];
    }
    if c < Q_CONT_OCEAN_MAX {
        return OVERWORLD_OCEANS_SHALLOW[t];
    }

    let is_coast = c < Q_CONT_COAST_MAX;
    let is_near_inland = c >= Q_CONT_COAST_MAX && c < Q_CONT_NEAR_INLAND_MAX;
    let is_mid_inland = c >= Q_CONT_NEAR_INLAND_MAX && c < Q_CONT_MID_INLAND_MAX;
    let is_far_inland = c >= Q_CONT_MID_INLAND_MAX;

    // 3. Inland biomes partitioned by PV slice (weirdness -> peaksAndValleys)
    let pv = biome_peaks_and_valleys(w);

    // Valleys (|w| < 0.05 -> pv < -0.85)
    if pv < -0.85 {
        if e == 6 {
            if t == 0 { return terrain::BIOME_FROZEN_RIVER; }
            if t == 1 || t == 2 { return terrain::BIOME_SWAMP; }
            return terrain::BIOME_MANGROVE_SWAMP;
        }
        if t == 0 { return terrain::BIOME_FROZEN_RIVER; }
        return terrain::BIOME_RIVER;
    }

    // Low slice (-0.85 <= pv < -0.2)
    if pv < -0.2 {
        if is_coast {
            if e <= 2 { return terrain::BIOME_STONY_SHORE; }
            if e == 3 || e == 4 { return pick_beach_biome(t); }
            if e == 5 { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_beach_biome(t);
        }
        if e <= 1 {
            return pick_middle_biome_or_badlands(t, h, weird_pos);
        }
        if e == 2 || e == 3 {
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 4 {
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 5 {
            if is_near_inland { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_middle_biome(t, h, weird_pos);
        }
        // e == 6
        if t == 0 { return pick_middle_biome(t, h, weird_pos); }
        return pick_swamp_biome(t);
    }

    // Mid slice (-0.2 <= pv < 0.2)
    if pv < 0.2 {
        if is_coast {
            if e <= 2 { return terrain::BIOME_STONY_SHORE; }
            if e == 3 || e == 4 { return pick_beach_biome(t); }
            if e == 5 { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_beach_biome(t);
        }
        if e == 0 {
            if is_far_inland { return pick_slope_biome(t, h, weird_pos); }
            return pick_slope_biome(t, h, weird_pos);
        }
        if e == 1 {
            if is_near_inland { return pick_middle_biome_or_badlands(t, h, weird_pos); }
            if is_mid_inland { return pick_slope_biome(t, h, weird_pos); }
            return pick_plateau_biome(t, h, weird_pos);
        }
        if e == 2 {
            if is_far_inland { return pick_plateau_biome(t, h, weird_pos); }
            if is_mid_inland { return pick_middle_biome_or_badlands(t, h, weird_pos); }
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 3 {
            if is_far_inland { return pick_plateau_biome(t, h, weird_pos); }
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 4 {
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 5 {
            if is_near_inland { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_shattered_biome(t, h, weird_pos);
        }
        // e == 6
        if t == 0 { return pick_middle_biome(t, h, weird_pos); }
        return pick_swamp_biome(t);
    }

    // High slice (0.2 <= pv < 0.7)
    if pv < 0.7 {
        if is_coast {
            if e <= 2 { return pick_middle_biome(t, h, weird_pos); }
            if e == 3 || e == 4 { return pick_middle_biome(t, h, weird_pos); }
            if e == 5 { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 0 {
            if is_near_inland { return pick_slope_biome(t, h, weird_pos); }
            return pick_peak_biome(t, h, weird_pos);
        }
        if e == 1 {
            if is_near_inland { return pick_slope_biome(t, h, weird_pos); }
            if is_mid_inland { return pick_slope_biome(t, h, weird_pos); }
            return pick_plateau_biome(t, h, weird_pos);
        }
        if e == 2 {
            if is_near_inland { return pick_middle_biome(t, h, weird_pos); }
            return pick_plateau_biome(t, h, weird_pos);
        }
        if e == 3 {
            if is_far_inland { return pick_plateau_biome(t, h, weird_pos); }
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 4 {
            return pick_middle_biome(t, h, weird_pos);
        }
        if e == 5 {
            if is_near_inland { return pick_middle_or_shattered_savanna(t, h, weird_pos); }
            return pick_shattered_biome(t, h, weird_pos);
        }
        // e == 6
        return pick_middle_biome(t, h, weird_pos);
    }

    // Peaks (pv >= 0.7)
    if e == 0 {
        return pick_peak_biome(t, h, weird_pos);
    }
    if e == 1 {
        if is_coast || is_near_inland { return pick_slope_biome(t, h, weird_pos); }
        return pick_peak_biome(t, h, weird_pos);
    }
    if e == 2 {
        if is_coast || is_near_inland { return pick_middle_biome_or_badlands(t, h, weird_pos); }
        return pick_plateau_biome(t, h, weird_pos);
    }
    if e == 3 {
        if is_far_inland { return pick_plateau_biome(t, h, weird_pos); }
        return pick_middle_biome(t, h, weird_pos);
    }
    if e == 4 {
        return pick_middle_biome(t, h, weird_pos);
    }
    if e == 5 {
        return pick_shattered_biome(t, h, weird_pos);
    }
    return pick_middle_biome(t, h, weird_pos);
}
