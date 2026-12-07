// WG6 + WG7+WG8: Exact Java 26.3 Structure Placement (RandomSpread & ConcentricRings).
// Parameters verified verbatim from official Java 26.3 server-26.3.jar
// (`data/minecraft/worldgen/structure_set/*.json`, Data Pack 121.0).
//
// Public invariants:
// - Pure deterministic placement math matching Java 26.3 `structure_set` JSONs (`spacing > separation >= 0`).
// - Identical `(world_seed, rx, rz, spec)` always resolves to the exact same candidate `ChunkCoord`.
namespace worldgen;

import std;
import math;

const SPREAD_LINEAR:     i32 = 0;
const SPREAD_TRIANGULAR: i32 = 1;

const FREQ_DEFAULT:       i32 = 0;
const FREQ_LEGACY_TYPE_1: i32 = 1;
const FREQ_LEGACY_TYPE_2: i32 = 2;
const FREQ_LEGACY_TYPE_3: i32 = 3;

struct RandomSpreadSpec {
    spacing:     i32 = 32,
    separation:  i32 = 8,
    spread_type: i32 = SPREAD_LINEAR,
    salt:        i32 = 0,
    frequency:   f32 = 1.0,
    freq_method: i32 = FREQ_DEFAULT,
}

struct ChunkCoord {
    cx: i32 = 0,
    cz: i32 = 0,
}

// WG6 — Structures A (Official Java 26.3 structure_set JSONs)
fn spec_villages() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 34, separation: 8, spread_type: SPREAD_LINEAR, salt: 10387312 };
}

fn spec_abandoned_camp() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 37, separation: 8, spread_type: SPREAD_LINEAR, salt: 91231127 };
}

fn spec_pillager_outposts() -> RandomSpreadSpec {
    return RandomSpreadSpec {
        spacing:     32,
        separation:  8,
        spread_type: SPREAD_LINEAR,
        salt:        165745296,
        frequency:   0.2,
        freq_method: FREQ_LEGACY_TYPE_1,
    };
}

fn spec_desert_pyramids() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 32, separation: 8, spread_type: SPREAD_LINEAR, salt: 14357617 };
}

fn spec_igloos() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 32, separation: 8, spread_type: SPREAD_LINEAR, salt: 14357618 };
}

fn spec_jungle_temples() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 32, separation: 8, spread_type: SPREAD_LINEAR, salt: 14357619 };
}

fn spec_swamp_huts() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 32, separation: 8, spread_type: SPREAD_LINEAR, salt: 14357620 };
}

fn spec_trail_ruins() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 34, separation: 8, spread_type: SPREAD_LINEAR, salt: 83469867 };
}

// WG7+WG8 — Structures B (Official Java 26.3 structure_set JSONs)
fn spec_ancient_cities() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 24, separation: 8, spread_type: SPREAD_LINEAR, salt: 20083232 };
}

fn spec_trial_chambers() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 34, separation: 12, spread_type: SPREAD_LINEAR, salt: 94251327 };
}

fn spec_nether_complexes() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 27, separation: 4, spread_type: SPREAD_LINEAR, salt: 30084232 };
}

fn spec_ocean_monuments() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 32, separation: 5, spread_type: SPREAD_TRIANGULAR, salt: 10387313 };
}

fn spec_woodland_mansions() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 80, separation: 20, spread_type: SPREAD_TRIANGULAR, salt: 10387319 };
}

fn spec_end_cities() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 20, separation: 11, spread_type: SPREAD_TRIANGULAR, salt: 10387313 };
}

fn spec_ruined_portals() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 40, separation: 15, spread_type: SPREAD_LINEAR, salt: 34222645 };
}

fn spec_shipwrecks() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 24, separation: 4, spread_type: SPREAD_LINEAR, salt: 165745295 };
}

fn spec_ocean_ruins() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 20, separation: 8, spread_type: SPREAD_LINEAR, salt: 14357621 };
}

fn spec_nether_fossils() -> RandomSpreadSpec {
    return RandomSpreadSpec { spacing: 2, separation: 1, spread_type: SPREAD_LINEAR, salt: 14357921 };
}

fn spec_buried_treasures() -> RandomSpreadSpec {
    return RandomSpreadSpec {
        spacing:     1,
        separation:  0,
        spread_type: SPREAD_LINEAR,
        salt:        0,
        frequency:   0.01,
        freq_method: FREQ_LEGACY_TYPE_2,
    };
}

fn spec_mineshafts() -> RandomSpreadSpec {
    return RandomSpreadSpec {
        spacing:     1,
        separation:  0,
        spread_type: SPREAD_LINEAR,
        salt:        0,
        frequency:   0.004,
        freq_method: FREQ_LEGACY_TYPE_3,
    };
}

fn floor_div_i32(a: i32, b: i32) -> i32 {
    if b <= 0 { return 0; }
    var q = a / b;
    let r = a - q * b;
    if r < 0 {
        q = q - 1;
    }
    return q;
}

// Exact Java RandomSpreadStructurePlacement.getPotentialStructureChunk(seed, cx, cz)
fn random_spread_potential_chunk(world_seed: i64, cx: i32, cz: i32, spec: RandomSpreadSpec) -> ChunkCoord {
    if spec.spacing <= 0 {
        return ChunkCoord { cx: cx, cz: cz };
    }
    let rx = floor_div_i32(cx, spec.spacing);
    let rz = floor_div_i32(cz, spec.spacing);
    let bound = spec.spacing - spec.separation;
    if bound <= 0 {
        return ChunkCoord { cx: rx * spec.spacing, cz: rz * spec.spacing };
    }
    var r = legacy_from_seed(0);
    wg_set_large_feature_with_salt(r, world_seed, rx, rz, spec.salt);
    var ox: i32 = 0;
    var oz: i32 = 0;
    if spec.spread_type == SPREAD_TRIANGULAR {
        ox = (legacy_next_int_bound(r, bound) + legacy_next_int_bound(r, bound)) / 2;
        oz = (legacy_next_int_bound(r, bound) + legacy_next_int_bound(r, bound)) / 2;
    } else {
        ox = legacy_next_int_bound(r, bound);
        oz = legacy_next_int_bound(r, bound);
    }
    return ChunkCoord { cx: rx * spec.spacing + ox, cz: rz * spec.spacing + oz };
}

// Exact Java default frequency check (StructurePlacement.probabilityReducer).
// Note: Vanilla calls setLargeFeatureWithSalt(seed, salt, chunkX, chunkZ).
fn frequency_passes_default(world_seed: i64, cx: i32, cz: i32, salt: i32, frequency: f32) -> bool {
    let zero: f32 = 0.0;
    let one:  f32 = 1.0;
    if !(frequency > zero) || (frequency - frequency) != zero {
        return false;
    }
    if frequency >= one {
        return true;
    }
    var r = legacy_from_seed(0);
    wg_set_large_feature_with_salt(r, world_seed, salt, cx, cz);
    return legacy_next_float(r) < frequency;
}

// Unified Java 26.3 StructurePlacement.FrequencyReductionMethod dispatcher.
fn frequency_passes(world_seed: i64, cx: i32, cz: i32, spec: RandomSpreadSpec) -> bool {
    if spec.freq_method == FREQ_LEGACY_TYPE_1 {
        return frequency_passes_legacy_type_1(world_seed, cx, cz, spec.frequency);
    }
    if spec.freq_method == FREQ_LEGACY_TYPE_2 {
        return frequency_passes_legacy_type_2(world_seed, cx, cz, spec.frequency);
    }
    if spec.freq_method == FREQ_LEGACY_TYPE_3 {
        return frequency_passes_legacy_type_3(world_seed, cx, cz, spec.frequency);
    }
    return frequency_passes_default(world_seed, cx, cz, spec.salt, spec.frequency);
}

// Exact Java legacy_type_1 frequency check (used by pillager_outposts, frequency=0.2)
fn frequency_passes_legacy_type_1(world_seed: i64, cx: i32, cz: i32, frequency: f32) -> bool {
    let zero:      f32 = 0.0;
    let one:       f32 = 1.0;
    let max_bound: f32 = 2147483520.0;
    // Reject NaN, non-positive, and non-finite (+Inf) frequencies.
    if !(frequency > zero) || (frequency - frequency) != zero {
        return false;
    }
    if frequency >= one {
        return true;
    }
    let inv: f32 = one / frequency;
    if !(inv > zero) || (inv - inv) != zero || inv >= max_bound {
        return false;
    }
    let bound = inv as i32;
    if bound <= 1 {
        return true;
    }
    let rx = cx >> 4;
    let rz = cz >> 4;
    // Match Java `(long)(i ^ j << 4) ^ seed` with explicit 32->64 sign extension.
    let raw_key: i64 = rx ^ (rz << 4);
    let s = (raw_key as! u64) ^ (world_seed as! u64);
    var r = legacy_from_seed(s as! i64);
    let _ = legacy_next_int(r);
    return legacy_next_int_bound(r, bound) == 0;
}

// Exact Java legacy_type_2 frequency check (used by buried_treasures, salt=10387320, frequency=0.01)
fn frequency_passes_legacy_type_2(world_seed: i64, cx: i32, cz: i32, frequency: f32) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_with_salt(r, world_seed, cx, cz, 10387320);
    return legacy_next_float(r) < frequency;
}

// Exact Java legacy_type_3 frequency check (used by mineshafts, frequency=0.004)
fn frequency_passes_legacy_type_3(world_seed: i64, cx: i32, cz: i32, frequency: f32) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_seed(r, world_seed, cx, cz);
    return legacy_next_double(r) < frequency;
}

// Exact Java ExclusionZone check (e.g., pillager_outpost excludes within 10 chunks of any village).
fn has_structure_in_chunk_radius(world_seed: i64, cx: i32, cz: i32, radius: i32, other: RandomSpreadSpec) -> bool {
    let one: f32 = 1.0;
    var dz = -radius;
    while dz <= radius {
        var dx = -radius;
        while dx <= radius {
            let tx = cx + dx;
            let tz = cz + dz;
            let cand = random_spread_potential_chunk(world_seed, tx, tz, other);
            if cand.cx == tx && cand.cz == tz && (other.frequency == one || frequency_passes(world_seed, tx, tz, other)) {
                return true;
            }
            dx++;
        }
        dz++;
    }
    return false;
}

// Exact Java nether_complexes split: fortress weight=2, bastion_remnant weight=3 (total 5).
// Returns 0 = nether_fortress, 1 = bastion_remnant.
fn select_nether_complex_kind(world_seed: i64, cx: i32, cz: i32) -> i32 {
    var r = legacy_from_seed(0);
    wg_set_large_feature_seed(r, world_seed, cx, cz);
    let pick = legacy_next_int_bound(r, 5);
    if pick < 2 { return 0; }
    return 1;
}

// End City outer-island ring check (> 1000 blocks from origin -> chunk radius >= 63).
fn is_valid_end_city_chunk(cx: i32, cz: i32) -> bool {
    let bx = (cx as i64) * 16 + 8;
    let bz = (cz as i64) * 16 + 8;
    return (bx * bx + bz * bz) > 1000000;
}

// WG7+WG8: Java 26.3 ConcentricRingsStructurePlacement for 128 Strongholds across 8 rings.
// distance=32, spread=3, count=128 (data/minecraft/worldgen/structure_set/strongholds.json).
const STRONGHOLD_COUNT:    i32 = 128;
const STRONGHOLD_DISTANCE: i32 = 32;
const STRONGHOLD_SPREAD:   i32 = 3;

fn compute_stronghold_rings(world_seed: i64) -> ChunkCoord[128] {
    var out: ChunkCoord[128] = [ChunkCoord {}; 128];
    var r = legacy_from_seed(world_seed);
    var angle = legacy_next_double(r) * 6.283185307179586;
    var ring:      i32 = 0;
    var ring_pos:  i32 = 0;
    var ring_size: i32 = STRONGHOLD_SPREAD;

    for i in STRONGHOLD_COUNT {
        // Exact Java ChunkGeneratorStructureState.generateRingPositions:
        // d = (4 * distance + distance * ring * 6) + (random.nextDouble() - 0.5) * distance * 2.5
        // cx = (int)Math.round(Math.cos(angle) * d), cz = (int)Math.round(Math.sin(angle) * d)
        let dist_chunks = (4.0 * STRONGHOLD_DISTANCE)
            + (6.0 * STRONGHOLD_DISTANCE * ring)
            + ((legacy_next_double(r) - 0.5) * STRONGHOLD_DISTANCE * 2.5);
        let cx = floor(cos(angle) * dist_chunks + 0.5) as i32;
        let cz = floor(sin(angle) * dist_chunks + 0.5) as i32;
        out[i] = ChunkCoord { cx: cx, cz: cz };

        angle = angle + (6.283185307179586 / ring_size);
        ring_pos++;
        if ring_pos == ring_size {
            ring++;
            ring_pos = 0;
            ring_size = ring_size + (2 * ring_size) / (ring + 1);
            let rem = STRONGHOLD_COUNT - i - 1;
            if ring_size > rem && rem > 0 {
                ring_size = rem;
            }
            angle = angle + legacy_next_double(r) * 6.283185307179586;
        }
    }
    return out;
}

// Exact Java 26.3 BoundingBox (inclusive min..max) & chunk-boundary clipping helpers for Jigsaw/Structures.
struct StructureBoundingBox {
    min_x: i32 = 0,
    min_y: i32 = 0,
    min_z: i32 = 0,
    max_x: i32 = 0,
    max_y: i32 = 0,
    max_z: i32 = 0,
}

fn bbox_intersects(a: StructureBoundingBox, b: StructureBoundingBox) -> bool {
    return a.max_x >= b.min_x && a.min_x <= b.max_x
        && a.max_y >= b.min_y && a.min_y <= b.max_y
        && a.max_z >= b.min_z && a.min_z <= b.max_z;
}

fn bbox_contains(bb: StructureBoundingBox, x: i32, y: i32, z: i32) -> bool {
    return x >= bb.min_x && x <= bb.max_x
        && y >= bb.min_y && y <= bb.max_y
        && z >= bb.min_z && z <= bb.max_z;
}

fn bbox_intersects_chunk(bb: StructureBoundingBox, cx: i32, cz: i32) -> bool {
    let min_x = (cx as i64) * 16;
    let min_z = (cz as i64) * 16;
    return bb.max_x >= min_x && bb.min_x <= min_x + 15
        && bb.max_z >= min_z && bb.min_z <= min_z + 15;
}
