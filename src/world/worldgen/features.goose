// WG4+WG5: Exact Java 26.3 GenerationStep.Decoration Order, Ores, Leaf Distance BFS,
// and Aquatic Flora Placement Rules.
//
// Public invariants:
// - Decoration steps are strictly ordered `0..10` (`DECORATION_STEP_COUNT = 11`); height samplers clamp `min_y >= max_y` to `min_y`.
// - `leaf_neighbor_distance` maps `#minecraft:logs` (all logs, wood, stripped variants, and nether stems/hyphae) to `0`, leaves to `[1..7]`, and all other blocks to `7`.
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
    let span:  i64 = (max_y as i64) - min_y + 1;
    let bound: i32 = if span > 2147483647 { 2147483647 } else { span as i32 };
    return ((min_y as i64) + legacy_next_int_bound(r, bound)) as i32;
}

fn sample_trapezoid_height(r: LegacyRandom&, min_y: i32, max_y: i32, plateau: i32) -> i32 {
    if min_y >= max_y { return min_y; }
    let range: i64 = (max_y as i64) - min_y;
    let plat:  i64 = if plateau < 0 { 0 } else { plateau };
    if range <= plat {
        let bound: i64 = range + 1;
        let b32:   i32 = if bound > 2147483647 { 2147483647 } else { bound as i32 };
        return ((min_y as i64) + legacy_next_int_bound(r, b32)) as i32;
    }
    let slope:   i64 = (range - plat) / 2;
    let span:    i64 = range - slope;
    let b_span:  i32 = if span + 1 > 2147483647 { 2147483647 } else { (span + 1) as i32 };
    let b_slope: i32 = if slope + 1 > 2147483647 { 2147483647 } else { (slope + 1) as i32 };
    let res:     i64 = (min_y as i64)
        + legacy_next_int_bound(r, b_span)
        + legacy_next_int_bound(r, b_slope);
    if res > max_y { return max_y; }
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
const FEAT_LOG_MAX:   i64 = 48;

// Lazily cached `#minecraft:logs` default state IDs for the leaf-distance chunk-generation hotpath.
var g_feat_logs_init:    bool              = false;
var g_feat_log_ids:      u16[48]           = [0xFFFF; 48];
var g_feat_log_count:    i64               = 0;
var g_feat_empty_chunks: chunk::Chunk[>..] = [];

fn register_feat_log_id(name: const u8[:]) {
    let id = blocks::id_by_name(name);
    if id == blocks::AIR { return; }
    let def = blocks::default_state_id(id);
    if def == blocks::AIR || def == FEAT_LOG_UNSET { return; }
    for i in g_feat_log_count {
        if g_feat_log_ids[i] == def { return; }
    }
    if g_feat_log_count < FEAT_LOG_MAX {
        g_feat_log_ids[g_feat_log_count] = def;
        g_feat_log_count++;
    }
}

fn init_feat_log_ids() {
    if g_feat_logs_init { return; }
    g_feat_log_count = 0;
    // Exact Java 26.3 `#minecraft:logs` = `#minecraft:logs_that_burn` + `#minecraft:crimson_stems` + `#minecraft:warped_stems`.
    register_feat_log_id("minecraft:oak_log");
    register_feat_log_id("minecraft:oak_wood");
    register_feat_log_id("minecraft:stripped_oak_log");
    register_feat_log_id("minecraft:stripped_oak_wood");
    register_feat_log_id("minecraft:spruce_log");
    register_feat_log_id("minecraft:spruce_wood");
    register_feat_log_id("minecraft:stripped_spruce_log");
    register_feat_log_id("minecraft:stripped_spruce_wood");
    register_feat_log_id("minecraft:birch_log");
    register_feat_log_id("minecraft:birch_wood");
    register_feat_log_id("minecraft:stripped_birch_log");
    register_feat_log_id("minecraft:stripped_birch_wood");
    register_feat_log_id("minecraft:jungle_log");
    register_feat_log_id("minecraft:jungle_wood");
    register_feat_log_id("minecraft:stripped_jungle_log");
    register_feat_log_id("minecraft:stripped_jungle_wood");
    register_feat_log_id("minecraft:acacia_log");
    register_feat_log_id("minecraft:acacia_wood");
    register_feat_log_id("minecraft:stripped_acacia_log");
    register_feat_log_id("minecraft:stripped_acacia_wood");
    register_feat_log_id("minecraft:dark_oak_log");
    register_feat_log_id("minecraft:dark_oak_wood");
    register_feat_log_id("minecraft:stripped_dark_oak_log");
    register_feat_log_id("minecraft:stripped_dark_oak_wood");
    register_feat_log_id("minecraft:mangrove_log");
    register_feat_log_id("minecraft:mangrove_wood");
    register_feat_log_id("minecraft:stripped_mangrove_log");
    register_feat_log_id("minecraft:stripped_mangrove_wood");
    register_feat_log_id("minecraft:cherry_log");
    register_feat_log_id("minecraft:cherry_wood");
    register_feat_log_id("minecraft:stripped_cherry_log");
    register_feat_log_id("minecraft:stripped_cherry_wood");
    register_feat_log_id("minecraft:pale_oak_log");
    register_feat_log_id("minecraft:pale_oak_wood");
    register_feat_log_id("minecraft:stripped_pale_oak_log");
    register_feat_log_id("minecraft:stripped_pale_oak_wood");
    register_feat_log_id("minecraft:poplar_log");
    register_feat_log_id("minecraft:poplar_wood");
    register_feat_log_id("minecraft:stripped_poplar_log");
    register_feat_log_id("minecraft:stripped_poplar_wood");
    register_feat_log_id("minecraft:crimson_stem");
    register_feat_log_id("minecraft:stripped_crimson_stem");
    register_feat_log_id("minecraft:crimson_hyphae");
    register_feat_log_id("minecraft:stripped_crimson_hyphae");
    register_feat_log_id("minecraft:warped_stem");
    register_feat_log_id("minecraft:stripped_warped_stem");
    register_feat_log_id("minecraft:warped_hyphae");
    register_feat_log_id("minecraft:stripped_warped_hyphae");
    g_feat_logs_init = true;
}

fn is_log_state(state: u16) -> bool {
    if state == blocks::AIR || blocks::is_air_like(state) { return false; }
    if !g_feat_logs_init { init_feat_log_ids(); }
    let d = blocks::default_state_id(state);
    if d == FEAT_LOG_UNSET || d == blocks::AIR { return false; }
    if d == blocks::OAK_LOG { return true; }
    for i in g_feat_log_count {
        if g_feat_log_ids[i] == d { return true; }
    }
    return false;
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

fn leaf_min_neighbor_dist(
    west_st:  u16,
    east_st:  u16,
    north_st: u16,
    south_st: u16,
    down_st:  u16,
    up_st:    u16,
) -> i32 {
    var best: i32 = 7;
    let dw = leaf_neighbor_distance(west_st) + 1;
    if dw < best { best = dw; }
    let de = leaf_neighbor_distance(east_st) + 1;
    if de < best { best = de; }
    let dn = leaf_neighbor_distance(north_st) + 1;
    if dn < best { best = dn; }
    let ds = leaf_neighbor_distance(south_st) + 1;
    if ds < best { best = ds; }
    let dd = leaf_neighbor_distance(down_st) + 1;
    if dd < best { best = dd; }
    let du = leaf_neighbor_distance(up_st) + 1;
    if du < best { best = du; }
    return best;
}

// Recomputes exact Java 26.3 Manhattan leaf distances (1..7) inside a chunk's foliage band
// using optional 4-cardinal neighbor chunk slices (empty slice means neighbor is absent).
fn recompute_chunk_leaf_distances_with_neighbors(
    c:     chunk::Chunk&,
    west:  chunk::Chunk[:],
    east:  chunk::Chunk[:],
    north: chunk::Chunk[:],
    south: chunk::Chunk[:],
    min_y: i32,
    max_y: i32,
) -> i32 {
    var updated: i32 = 0;
    var lo_y = min_y;
    var hi_y = max_y;
    if lo_y < chunk::MIN_Y { lo_y = chunk::MIN_Y; }
    if hi_y > chunk::MAX_Y { hi_y = chunk::MAX_Y; }
    let has_west = west.len > 0;
    let has_east = east.len > 0;
    let has_north = north.len > 0;
    let has_south = south.len > 0;

    // 7 relaxation passes guarantee exact Manhattan distance 1..7 convergence.
    for _pass in 7 {
        var changed = false;
        var y = lo_y;
        while y <= hi_y {
            for z in 16 {
                for x in 16 {
                    let ix = x as i32;
                    let iz = z as i32;
                    let st = chunk::get_block(c, ix, y, iz);
                    if !blocks::is_leaves(st) { continue; }
                    let west_st = if ix > 0 {
                        chunk::get_block(c, ix - 1, y, iz)
                    } else if has_west {
                        chunk::get_block(west[0], 15, y, iz)
                    } else {
                        blocks::AIR
                    };
                    let east_st = if ix < 15 {
                        chunk::get_block(c, ix + 1, y, iz)
                    } else if has_east {
                        chunk::get_block(east[0], 0, y, iz)
                    } else {
                        blocks::AIR
                    };
                    let north_st = if iz > 0 {
                        chunk::get_block(c, ix, y, iz - 1)
                    } else if has_north {
                        chunk::get_block(north[0], ix, y, 15)
                    } else {
                        blocks::AIR
                    };
                    let south_st = if iz < 15 {
                        chunk::get_block(c, ix, y, iz + 1)
                    } else if has_south {
                        chunk::get_block(south[0], ix, y, 0)
                    } else {
                        blocks::AIR
                    };
                    let down_st = if y > chunk::MIN_Y {
                        chunk::get_block(c, ix, y - 1, iz)
                    } else {
                        blocks::AIR
                    };
                    let up_st = if y < chunk::MAX_Y {
                        chunk::get_block(c, ix, y + 1, iz)
                    } else {
                        blocks::AIR
                    };
                    let best = leaf_min_neighbor_dist(west_st, east_st, north_st, south_st, down_st, up_st);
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

// Recomputes exact Java 26.3 Manhattan leaf distances (1..7) for `chunks[center_idx]` using
// optional 4-cardinal neighbor indices (`< 0` or out-of-bounds means neighbor chunk is absent).
fn recompute_chunk_leaf_distances_in_world(
    chunks:     chunk::Chunk[>..]&,
    center_idx: i64,
    west_idx:   i64,
    east_idx:   i64,
    north_idx:  i64,
    south_idx:  i64,
    min_y:      i32,
    max_y:      i32,
) -> i32 {
    let n = chunks.len;
    if center_idx < 0 || center_idx >= n { return 0; }
    let cs: chunk::Chunk[:] = chunks;
    let has_west = west_idx >= 0 && west_idx < n;
    let has_east = east_idx >= 0 && east_idx < n;
    let has_north = north_idx >= 0 && north_idx < n;
    let has_south = south_idx >= 0 && south_idx < n;
    var updated: i32 = 0;
    var lo_y = min_y;
    var hi_y = max_y;
    if lo_y < chunk::MIN_Y { lo_y = chunk::MIN_Y; }
    if hi_y > chunk::MAX_Y { hi_y = chunk::MAX_Y; }

    for _pass in 7 {
        var changed = false;
        var y = lo_y;
        while y <= hi_y {
            for z in 16 {
                for x in 16 {
                    let ix = x as i32;
                    let iz = z as i32;
                    let st = chunk::get_block(cs[center_idx], ix, y, iz);
                    if !blocks::is_leaves(st) { continue; }
                    let west_st = if ix > 0 {
                        chunk::get_block(cs[center_idx], ix - 1, y, iz)
                    } else if has_west {
                        chunk::get_block(cs[west_idx], 15, y, iz)
                    } else {
                        blocks::AIR
                    };
                    let east_st = if ix < 15 {
                        chunk::get_block(cs[center_idx], ix + 1, y, iz)
                    } else if has_east {
                        chunk::get_block(cs[east_idx], 0, y, iz)
                    } else {
                        blocks::AIR
                    };
                    let north_st = if iz > 0 {
                        chunk::get_block(cs[center_idx], ix, y, iz - 1)
                    } else if has_north {
                        chunk::get_block(cs[north_idx], ix, y, 15)
                    } else {
                        blocks::AIR
                    };
                    let south_st = if iz < 15 {
                        chunk::get_block(cs[center_idx], ix, y, iz + 1)
                    } else if has_south {
                        chunk::get_block(cs[south_idx], ix, y, 0)
                    } else {
                        blocks::AIR
                    };
                    let down_st = if y > chunk::MIN_Y {
                        chunk::get_block(cs[center_idx], ix, y - 1, iz)
                    } else {
                        blocks::AIR
                    };
                    let up_st = if y < chunk::MAX_Y {
                        chunk::get_block(cs[center_idx], ix, y + 1, iz)
                    } else {
                        blocks::AIR
                    };
                    let best = leaf_min_neighbor_dist(west_st, east_st, north_st, south_st, down_st, up_st);
                    let next_st = leaf_with_distance(st, best);
                    if next_st != st {
                        chunk::set_block(cs[center_idx], ix, y, iz, next_st);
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

// Recomputes exact Java 26.3 Manhattan leaf distances (1..7) inside a standalone chunk's foliage band.
fn recompute_chunk_leaf_distances(c: chunk::Chunk&, min_y: i32, max_y: i32) -> i32 {
    let empty: chunk::Chunk[:] = g_feat_empty_chunks;
    return recompute_chunk_leaf_distances_with_neighbors(c, empty, empty, empty, empty, min_y, max_y);
}

// Aquatic flora placement predicate (kelp / seagrass require water at target & solid floor below).
fn is_valid_aquatic_flora_spot(c: chunk::Chunk&, x: i32, y: i32, z: i32) -> bool {
    if x < 0 || x >= 16 || z < 0 || z >= 16 { return false; }
    if y <= chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    let here = chunk::get_block(c, x, y, z);
    let below = chunk::get_block(c, x, y - 1, z);
    return blocks::is_water(here) && blocks::is_solid(below);
}
