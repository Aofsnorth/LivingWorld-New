// WG4+WG5: Exact Java 26.3 GenerationStep.Decoration Order, Ores, Leaf Distance BFS,
// and Aquatic Flora Placement Rules.
//
// Public invariants:
// - Decoration steps are strictly ordered `0..10` (`DECORATION_STEP_COUNT = 11`); height samplers clamp `min_y >= max_y` to `min_y`.
// - `leaf_neighbor_distance` maps logs to `0`, leaves to `[1..7]`, and all other blocks to `7`.
namespace worldgen;

import std;
import gameplay.blocks;
import world.chunk;

// Exact Java 26.3 GenerationStep.Decoration order (11 steps, 0..10).
const STEP_RAW_GENERATION:         i32 = 0;
const STEP_LAKES:                  i32 = 1;
const STEP_LOCAL_MODIFICATIONS:    i32 = 2;
const STEP_UNDERGROUND_STRUCTURES: i32 = 3;
const STEP_SURFACE_STRUCTURES:     i32 = 4;
const STEP_STRONGHOLDS:            i32 = 5;
const STEP_UNDERGROUND_ORES:       i32 = 6;
const STEP_UNDERGROUND_DECORATION: i32 = 7;
const STEP_FLUID_SPRINGS:          i32 = 8;
const STEP_VEGETAL_DECORATION:     i32 = 9;
const STEP_TOP_LAYER_MODIFICATION: i32 = 10;
const DECORATION_STEP_COUNT:       i32 = 11;

// Exact Java 26.3 UniformHeight & TrapezoidHeight (triangular) ore Y sampling.
fn sample_uniform_height(r: LegacyRandom&, min_y: i32, max_y: i32) -> i32 {
    if min_y >= max_y { return min_y; }
    let span:  i64 = (max_y as i64) - (min_y as i64) + 1;
    let bound: i32 = if span > 2147483647 { 2147483647 } else { span as i32 };
    return ((min_y as i64) + (legacy_next_int_bound(r, bound) as i64)) as i32;
}

fn sample_trapezoid_height(r: LegacyRandom&, min_y: i32, max_y: i32, plateau: i32) -> i32 {
    if min_y >= max_y { return min_y; }
    let range: i64 = (max_y as i64) - (min_y as i64);
    let plat:  i64 = if plateau < 0 { 0 } else { plateau as i64 };
    if range <= plat {
        let bound: i64 = range + 1;
        let b32:   i32 = if bound > 2147483647 { 2147483647 } else { bound as i32 };
        return ((min_y as i64) + (legacy_next_int_bound(r, b32) as i64)) as i32;
    }
    let slope:   i64 = (range - plat) / 2;
    let span:    i64 = range - slope;
    let b_span:  i32 = if span + 1 > 2147483647 { 2147483647 } else { (span + 1) as i32 };
    let b_slope: i32 = if slope + 1 > 2147483647 { 2147483647 } else { (slope + 1) as i32 };
    let res:     i64 = (min_y as i64)
        + (legacy_next_int_bound(r, b_span) as i64)
        + (legacy_next_int_bound(r, b_slope) as i64);
    if res > (max_y as i64) { return max_y; }
    return res as i32;
}

fn sample_triangle_height(r: LegacyRandom&, min_y: i32, max_y: i32) -> i32 {
    return sample_trapezoid_height(r, min_y, max_y, 0);
}

// Exact Java 26.3 OreFeature.shouldSkipAirCheck(random, discardChanceOnAirExposure).
fn ore_should_discard_on_air(r: LegacyRandom&, discard_chance: f32, adjacent_to_air: bool) -> bool {
    if !adjacent_to_air { return false; }
    if discard_chance <= 0.0 { return false; }
    if discard_chance >= 1.0 { return true; }
    return legacy_next_float(r) < discard_chance;
}

const FEAT_LOG_UNSET: u16 = 0xFFFF;

// Lazily cached log default state IDs for the leaf-distance chunk-generation hotpath.
var g_feat_logs_init:    bool = false;
var g_feat_spruce_log:   u16  = 0xFFFF;
var g_feat_birch_log:    u16  = 0xFFFF;
var g_feat_jungle_log:   u16  = 0xFFFF;
var g_feat_acacia_log:   u16  = 0xFFFF;
var g_feat_dark_oak_log: u16  = 0xFFFF;
var g_feat_mangrove_log: u16  = 0xFFFF;
var g_feat_cherry_log:   u16  = 0xFFFF;
var g_feat_pale_oak_log: u16  = 0xFFFF;
var g_feat_poplar_log:   u16  = 0xFFFF;

fn resolve_feat_log_id(name: const u8[:]) -> u16 {
    let id = blocks::id_by_name(name);
    if id == blocks::AIR { return FEAT_LOG_UNSET; }
    return id;
}

fn init_feat_log_ids() {
    if g_feat_logs_init { return; }
    g_feat_spruce_log = resolve_feat_log_id("minecraft:spruce_log");
    g_feat_birch_log = resolve_feat_log_id("minecraft:birch_log");
    g_feat_jungle_log = resolve_feat_log_id("minecraft:jungle_log");
    g_feat_acacia_log = resolve_feat_log_id("minecraft:acacia_log");
    g_feat_dark_oak_log = resolve_feat_log_id("minecraft:dark_oak_log");
    g_feat_mangrove_log = resolve_feat_log_id("minecraft:mangrove_log");
    g_feat_cherry_log = resolve_feat_log_id("minecraft:cherry_log");
    g_feat_pale_oak_log = resolve_feat_log_id("minecraft:pale_oak_log");
    g_feat_poplar_log = resolve_feat_log_id("minecraft:poplar_log");
    g_feat_logs_init = true;
}

fn is_log_state(state: u16) -> bool {
    if !g_feat_logs_init { init_feat_log_ids(); }
    let d = blocks::default_state_id(state);
    if d == FEAT_LOG_UNSET || d == blocks::AIR { return false; }
    return d == blocks::OAK_LOG
        || d == g_feat_spruce_log
        || d == g_feat_birch_log
        || d == g_feat_jungle_log
        || d == g_feat_acacia_log
        || d == g_feat_dark_oak_log
        || d == g_feat_mangrove_log
        || d == g_feat_cherry_log
        || d == g_feat_pale_oak_log
        || d == g_feat_poplar_log;
}

// Java 26.3 leaves state layout: 28 states = 7 distances (1..7) * 2 persistent * 2 waterlogged.
// Default state is distance=7, persistent=false, waterlogged=false (index 27).
fn leaf_base_state(state: u16) -> i32 {
    let d: i32 = blocks::default_state_id(state);
    if d >= 27 {
        return d - 27;
    }
    return d;
}

// Exact Java 26.3 LeavesBlock.getDistanceAt(neighbor):
// - Any log block -> distance 0 (so adjacent leaf gets distance 1)
// - Any leaves block -> its current distance (1..7)
// - Anything else -> 7 (clamped)
fn leaf_neighbor_distance(state: u16) -> i32 {
    if is_log_state(state) {
        return 0;
    }
    if blocks::is_leaves(state) {
        let base = leaf_base_state(state);
        let rel = state - base;
        if rel >= 0 && rel < 28 {
            return (rel / 4) + 1;
        }
        return 7;
    }
    return 7;
}

fn leaf_with_distance(state: u16, dist: i32) -> u16 {
    if !blocks::is_leaves(state) { return state; }
    var d = dist;
    if d < 1 { d = 1; }
    if d > 7 { d = 7; }
    let base = leaf_base_state(state);
    let rel = state - base;
    if rel < 0 || rel >= 28 { return state; }
    let tail = rel % 4;
    return (base + (d - 1) * 4 + tail) as u16;
}

fn leaf_is_persistent(state: u16) -> bool {
    if !blocks::is_leaves(state) { return false; }
    let base = leaf_base_state(state);
    let rel = state - base;
    if rel < 0 || rel >= 28 { return false; }
    // persistent=true occupies tail 0,1; persistent=false occupies tail 2,3
    return (rel % 4) < 2;
}

// Recomputes exact Java 26.3 Manhattan leaf distances (1..7) inside a chunk's foliage band
// (fixes residual distance=2/3 leaf mismatches vs vanilla oracle).
fn recompute_chunk_leaf_distances(c: chunk::Chunk&, min_y: i32, max_y: i32) -> i32 {
    var updated: i32 = 0;
    var lo_y = min_y;
    var hi_y = max_y;
    if lo_y < chunk::MIN_Y { lo_y = chunk::MIN_Y; }
    if hi_y > chunk::MAX_Y { hi_y = chunk::MAX_Y; }

    // 7 relaxation passes guarantee exact Manhattan distance 1..7 convergence.
    for _pass in 7 {
        var changed = false;
        var y = lo_y;
        while y <= hi_y {
            for z in 16 {
                for x in 16 {
                    let st = chunk::get_block(c, x as i32, y, z as i32);
                    if !blocks::is_leaves(st) { continue; }
                    var best: i32 = 7;
                    let ix = x as i32;
                    let iz = z as i32;
                    if ix > 0 {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix - 1, y, iz)) + 1;
                        if d < best { best = d; }
                    }
                    if ix < 15 {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix + 1, y, iz)) + 1;
                        if d < best { best = d; }
                    }
                    if iz > 0 {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix, y, iz - 1)) + 1;
                        if d < best { best = d; }
                    }
                    if iz < 15 {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix, y, iz + 1)) + 1;
                        if d < best { best = d; }
                    }
                    if y > chunk::MIN_Y {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix, y - 1, iz)) + 1;
                        if d < best { best = d; }
                    }
                    if y < chunk::MAX_Y {
                        let d = leaf_neighbor_distance(chunk::get_block(c, ix, y + 1, iz)) + 1;
                        if d < best { best = d; }
                    }
                    let next_st = leaf_with_distance(st, best);
                    if next_st != st {
                        chunk::set_block(c, ix, y, iz, next_st);
                        updated++;
                        changed = true;
                    }
                }
            }
            y++;
        }
        if !changed { break; }
    }
    return updated;
}

// Aquatic flora placement predicate (kelp / seagrass require water at target & solid floor below).
fn is_valid_aquatic_flora_spot(c: chunk::Chunk&, x: i32, y: i32, z: i32) -> bool {
    if x < 0 || x >= 16 || z < 0 || z >= 16 { return false; }
    if y <= chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    let here = chunk::get_block(c, x, y, z);
    let below = chunk::get_block(c, x, y - 1, z);
    return blocks::is_water(here) && blocks::is_solid(below);
}
