// Vanilla Java 26.3 Water and Lava fluid flow simulation (scheduled ticks):
// level propagation (water 0..7, lava Overworld 0/2/4/6, lava Nether 0..7),
// falling columns (level=8), shortest-path slope-finding BFS, infinite 2-source water,
// step-by-step draining when sources are removed, waterlogging rules, bubble columns
// (soul sand upward / magma downward), and water+lava/basalt mixing.
// Strict loaded-chunk-only guard: never triggers new chunk generation.
//
// Public invariants:
// - All neighbor reads use `get_block_if_loaded_dim` so fluid ticks never load or generate unloaded chunks.
// - Fluid mixing is deterministic: water onto lava yields obsidian (source) or cobblestone (flowing);
//   falling lava onto pure water yields stone; lava over soul_soil adjacent to blue_ice yields basalt.
namespace fluid;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.world;

import world.fluid_state;

struct FluidRules {
    water_source_conversion: bool = true,
    lava_source_conversion:  bool = false,
}

fn can_convert_to_source(is_lava: bool, rules: FluidRules) -> bool {
    return if is_lava { rules.lava_source_conversion } else { rules.water_source_conversion };
}

var g_fluid_due_scratch:  world::ScheduledTick[>..] = [];
var g_face_name_scratch:  u8[>..]                   = [];
var g_face_state_scratch: u8[>..]                   = [];
var g_lava_react_inited:  bool                      = false;
var g_soul_soil_id:       u16                       = blocks::AIR;
var g_blue_ice_id:        u16                       = blocks::AIR;
var g_basalt_id:          u16                       = blocks::AIR;

// Vanilla Java 26.3 FlowingFluid.canPassThroughWall face occlusion for partial blocks
// (slabs, stairs, trapdoors) in outward face direction (dx, dy, dz).
fn face_occludes_fluid(blk: u16, dx: i32, dy: i32, dz: i32) -> bool {
    if blocks::is_air_like(blk) || blocks::is_fluid(blk) || !blocks::is_solid(blk) {
        return false;
    }
    g_face_name_scratch.clear();
    blocks::append_name(blk, g_face_name_scratch);
    let is_slab = str_ends_with(g_face_name_scratch, "_slab");
    let is_stair = !is_slab && str_ends_with(g_face_name_scratch, "_stairs");
    let is_trapdoor = !is_slab && !is_stair && str_ends_with(g_face_name_scratch, "_trapdoor");
    if !is_slab && !is_stair && !is_trapdoor {
        return false;
    }

    g_face_state_scratch.clear();
    blocks::append_canonical_state(blk, g_face_state_scratch);

    if is_slab {
        if str_has_sub(g_face_state_scratch, "type=double") { return true; }
        if dy == -1 { return str_has_sub(g_face_state_scratch, "type=bottom"); }
        if dy == 1 { return str_has_sub(g_face_state_scratch, "type=top"); }
        return false;
    }

    if is_trapdoor {
        if str_has_sub(g_face_state_scratch, "open=true") {
            if dy != 0 { return false; }
            if str_has_sub(g_face_state_scratch, "facing=north") { return dz == 1; }
            if str_has_sub(g_face_state_scratch, "facing=south") { return dz == -1; }
            if str_has_sub(g_face_state_scratch, "facing=west") { return dx == 1; }
            if str_has_sub(g_face_state_scratch, "facing=east") { return dx == -1; }
            return false;
        }
        if dy == -1 { return str_has_sub(g_face_state_scratch, "half=bottom"); }
        if dy == 1 { return str_has_sub(g_face_state_scratch, "half=top"); }
        return false;
    }

    // Stairs: full vertical face on half=bottom (DOWN) or half=top (UP), plus full horizontal
    // side faces determined by facing + shape (identical for bottom and top halves).
    if dy == -1 { return str_has_sub(g_face_state_scratch, "half=bottom"); }
    if dy == 1 { return str_has_sub(g_face_state_scratch, "half=top"); }
    if dy != 0 { return false; }

    var fx: i32 = 0;
    var fz: i32 = 0;
    if str_has_sub(g_face_state_scratch, "facing=north") {
        fz = -1;
    } else if str_has_sub(g_face_state_scratch, "facing=south") {
        fz = 1;
    } else if str_has_sub(g_face_state_scratch, "facing=east") {
        fx = 1;
    } else if str_has_sub(g_face_state_scratch, "facing=west") {
        fx = -1;
    } else {
        return false;
    }
    if str_has_sub(g_face_state_scratch, "shape=straight") {
        return dx == fx && dz == fz;
    }
    if str_has_sub(g_face_state_scratch, "shape=inner_right") {
        return (dx == fx && dz == fz) || (dx == -fz && dz == fx);
    }
    if str_has_sub(g_face_state_scratch, "shape=inner_left") {
        return (dx == fx && dz == fz) || (dx == fz && dz == -fx);
    }
    return false;
}

// Vanilla FlowingFluid.canPassThroughWall: checks exit face of `from_blk` in direction `(dx, dy, dz)`
// and entry face of `to_blk` in opposite direction `(-dx, -dy, -dz)`.
fn can_pass_through_wall(from_blk: u16, to_blk: u16, dx: i32, dy: i32, dz: i32) -> bool {
    if face_occludes_fluid(from_blk, dx, dy, dz) { return false; }
    if face_occludes_fluid(to_blk, -dx, -dy, -dz) { return false; }
    return true;
}

fn ensure_lava_react_ids() {
    if g_lava_react_inited { return; }
    g_soul_soil_id = blocks::id_by_name("minecraft:soul_soil");
    g_blue_ice_id = blocks::id_by_name("minecraft:blue_ice");
    g_basalt_id = blocks::id_by_name("minecraft:basalt");
    g_lava_react_inited = true;
}

fn try_react_lava(w: world::World&, dim: i32, x: i32, y: i32, z: i32, cur: u16) -> bool {
    if !is_lava_liquid(cur) { return false; }
    let max_y = chunk::dim_max_y(dim);
    let dx5: i32[5] = [0, 1, -1, 0, 0];
    let dy5: i32[5] = [1, 0, 0, 0, 0];
    let dz5: i32[5] = [0, 0, 0, 1, -1];
    for d in 5 {
        if dy5[d] > 0 && y >= max_y { continue; }
        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
        if nok && is_opposite_fluid(nb, true) {
            let result = if cur == blocks::LAVA { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
            world::set_block_dim(w, dim, x, y, z, result);
            return true;
        }
    }
    if y > dim_min_y(dim) {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && below != blocks::AIR {
            ensure_lava_react_ids();
            if g_soul_soil_id != blocks::AIR && below == g_soul_soil_id {
                if g_blue_ice_id != blocks::AIR && g_basalt_id != blocks::AIR {
                    for d in 5 {
                        if dy5[d] > 0 && y >= max_y { continue; }
                        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
                        if nok && nb == g_blue_ice_id {
                            world::set_block_dim(w, dim, x, y, z, g_basalt_id);
                            return true;
                        }
                    }
                }
            }
        }
    }
    return false;
}

// Applies vanilla water + lava reactions when incoming fluid hits opposite fluid at (tx, ty, tz).
fn try_mix_fluids(
    w:            world::World&,
    dim:          i32,
    tx:           i32,
    ty:           i32,
    tz:           i32,
    incoming_lav: bool,
    falling_down: bool,
    target_blk:   u16,
) -> bool {
    if !is_opposite_fluid(target_blk, incoming_lav) { return false; }
    if !incoming_lav {
        // Water flowing onto lava: lava source -> obsidian, flowing lava -> cobblestone
        let target_lvl = fluid_level(target_blk, true);
        let result = if target_lvl == FLUID_LEVEL_SOURCE { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
        world::set_block_dim(w, dim, tx, ty, tz, result);
        return true;
    }
    // Lava falling onto pure water -> stone (Vanilla LavaFluid.spreadTo(DOWN));
    // horizontal lava never overwrites water, and falling lava does not overwrite waterlogged blocks or bubble columns.
    if !falling_down || !is_pure_water(target_blk) { return false; }
    world::set_block_dim(w, dim, tx, ty, tz, blocks::STONE);
    return true;
}

// Vanilla FlowingFluid.isWaterHole: same fluid OR any block that can hold the fluid
// (including opposite pure liquid: lava can fall into pure water -> stone,
// water can fall onto lava -> obsidian/cobblestone; excludes waterlogged blocks for lava).
fn is_slope_drop_hole(below: u16, is_lava: bool) -> bool {
    if is_water_hole(below, is_lava) { return true; }
    if is_lava { return is_pure_water(below); }
    return is_lava_liquid(below);
}

// Allocation-free iterative BFS (depth <= 4) finding the shortest distance to the nearest downward drop-off.
fn slope_distance_bfs(
    w:         world::World&,
    dim:       i32,
    ox:        i32,
    y:         i32,
    oz:        i32,
    start_x:   i32,
    start_z:   i32,
    is_lava:   bool,
    max_depth: i32,
) -> i32 {
    if max_depth <= 0 { return SLOPE_NONE; }
    var qx:      i32[128]  = [0; 128];
    var qz:      i32[128]  = [0; 128];
    var qdist:   i32[128]  = [0; 128];
    var visited: bool[121] = [false; 121];

    // Mark origin (ox, oz) visited so BFS never backtracks through the source cell.
    visited[5 * 11 + 5] = true;
    let srx = start_x - ox + 5;
    let srz = start_z - oz + 5;
    if srx < 0 || srx > 10 || srz < 0 || srz > 10 { return SLOPE_NONE; }
    visited[srx * 11 + srz] = true;

    qx[0] = start_x;
    qz[0] = start_z;
    qdist[0] = 0;
    var head: i32 = 0;
    var tail: i32 = 1;

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];

    while head < tail {
        let cx = qx[head];
        let cz = qz[head];
        let dist = qdist[head];
        head++;

        if y > dim_min_y(dim) {
            let below, bok = world::get_block_if_loaded_dim(w, dim, cx, y - 1, cz);
            if bok && is_slope_drop_hole(below, is_lava) && !face_occludes_fluid(below, 0, 1, 0) {
                return dist;
            }
        }
        if dist >= max_depth { continue; }

        for d in 4 {
            let nx = cx + dx4[d];
            let nz = cz + dz4[d];
            let rx = nx - ox + 5;
            let rz = nz - oz + 5;
            if rx < 0 || rx > 10 || rz < 0 || rz > 10 { continue; }
            let vidx = rx * 11 + rz;
            if visited[vidx] { continue; }
            let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, y, nz);
            if !nok || !can_flow_into(nb, is_lava) || is_source_of_same(nb, is_lava) { continue; }
            visited[vidx] = true;
            if tail < 128 {
                qx[tail] = nx;
                qz[tail] = nz;
                qdist[tail] = dist + 1;
                tail++;
            }
        }
    }
    return SLOPE_NONE;
}

// Recompute desired fluid level for a non-source fluid block. Returns -1 when it should drain to AIR.
fn compute_target_level(
    w:       world::World&,
    dim:     i32,
    x:       i32,
    y:       i32,
    z:       i32,
    cur:     u16,
    is_lava: bool,
    dropoff: i32,
    rules:   FluidRules,
) -> i32 {
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    var best_nb:     i32 = FLUID_LEVEL_FALLING;
    var adj_sources: i32 = 0;
    for d in 4 {
        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx4[d], y, z + dz4[d]);
        if !nok || !is_same_fluid(nb, is_lava) { continue; }
        if !can_pass_through_wall(nb, cur, -dx4[d], 0, -dz4[d]) { continue; }
        let nl = fluid_level(nb, is_lava);
        if nl == FLUID_LEVEL_SOURCE {
            adj_sources++;
            best_nb = FLUID_LEVEL_SOURCE;
        } else if nl >= FLUID_LEVEL_FALLING {
            best_nb = FLUID_LEVEL_SOURCE;
        } else if nl > FLUID_LEVEL_SOURCE && nl < best_nb {
            best_nb = nl;
        }
    }
    // Infinite source formation (Vanilla FlowingFluid.getNewLiquid):
    // >=2 adjacent horizontal sources over solid ground or same-fluid source converts to source
    // when permitted by waterSourceConversion / lavaSourceConversion gamerule.
    if can_convert_to_source(is_lava, rules) && adj_sources >= 2 && y > dim_min_y(dim) {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && (blocks::is_solid(below) || is_source_of_same(below, is_lava)) {
            return FLUID_LEVEL_SOURCE;
        }
    }
    if y < chunk::dim_max_y(dim) {
        let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
        if aok && is_same_fluid(above, is_lava) && can_pass_through_wall(above, cur, 0, -1, 0) {
            return FLUID_LEVEL_FALLING;
        }
    }
    if best_nb >= FLUID_LEVEL_FALLING { return -1; }
    let cand = best_nb + dropoff;
    return if cand <= FLUID_LEVEL_MAX_FLOW { cand } else { -1 };
}

fn spread_horizontally(
    w:       world::World&,
    dim:     i32,
    x:       i32,
    y:       i32,
    z:       i32,
    cur:     u16,
    is_lava: bool,
    cur_lvl: i32,
    dropoff: i32,
) -> bool {
    let eff_lvl = if cur_lvl == FLUID_LEVEL_SOURCE || cur_lvl >= FLUID_LEVEL_FALLING { FLUID_LEVEL_SOURCE } else { cur_lvl };
    let next_lvl = eff_lvl + dropoff;
    if next_lvl > FLUID_LEVEL_MAX_FLOW { return false; }

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    let max_depth = slope_depth_for(dim, is_lava);

    var dists:    i32[4]  = [SLOPE_NONE; 4];
    var open:     bool[4] = [false; 4];
    var min_dist: i32     = SLOPE_NONE;
    for d in 4 {
        let nx = x + dx4[d];
        let nz = z + dz4[d];
        let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, y, nz);
        if !nok || !can_pass_through_wall(cur, nb, dx4[d], 0, dz4[d]) { continue; }
        if (!is_lava && is_opposite_fluid(nb, false)) || can_flow_into(nb, is_lava) {
            open[d] = true;
            if !is_source_of_same(nb, is_lava) {
                let dist = slope_distance_bfs(w, dim, x, y, z, nx, nz, is_lava, max_depth);
                dists[d] = dist;
                if dist < min_dist { min_dist = dist; }
            }
        }
    }

    var changed = false;
    let target_state = fluid_state(is_lava, next_lvl);
    for d in 4 {
        if !open[d] { continue; }
        if min_dist < SLOPE_NONE && dists[d] > min_dist { continue; }
        let nx = x + dx4[d];
        let nz = z + dz4[d];
        let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, y, nz);
        if !nok || !can_pass_through_wall(cur, nb, dx4[d], 0, dz4[d]) { continue; }
        if try_mix_fluids(w, dim, nx, y, nz, is_lava, false, nb) {
            changed = true;
            continue;
        }
        if !can_flow_into(nb, is_lava) { continue; }
        if is_same_fluid(nb, is_lava) {
            let nl = fluid_level(nb, is_lava);
            if nl == FLUID_LEVEL_SOURCE || nl >= FLUID_LEVEL_FALLING || nl <= next_lvl { continue; }
        }
        world::set_block_dim(w, dim, nx, y, nz, target_state);
        changed = true;
    }
    return changed;
}

// Execute one fluid simulation step at (dim, x, y, z) using explicit gamerules. Returns true if any block changed.
fn tick_fluid_at_with_rules(w: world::World&, dim: i32, x: i32, y: i32, z: i32, rules: FluidRules) -> bool {
    var cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return false; }
    let is_w = is_water_liquid(cur);
    let is_wl = !is_w && blocks::is_waterlogged(cur);
    let is_l = is_lava_liquid(cur);
    if !is_w && !is_wl && !is_l { return false; }

    let is_lava = is_l;
    if is_lava && try_react_lava(w, dim, x, y, z, cur) {
        return true;
    }
    var changed = false;
    if is_w && (cur == blocks::WATER || blocks::is_bubble_column(cur)) {
        if sync_bubble_column(w, dim, x, y, z) {
            let refreshed, rok = world::get_block_if_loaded_dim(w, dim, x, y, z);
            if rok { cur = refreshed; }
            changed = true;
        }
    }

    let dropoff = dropoff_for(dim, is_lava);
    var cur_lvl = fluid_level(cur, is_lava);

    // 1. Update non-source level (strengthen, convert to infinite source, or drain).
    if !is_wl && cur_lvl != FLUID_LEVEL_SOURCE {
        let target_lvl = compute_target_level(w, dim, x, y, z, cur, is_lava, dropoff, rules);
        if target_lvl < 0 {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            return true;
        }
        if target_lvl != cur_lvl {
            // Only treat actual weakening (falling -> horizontal 1..7, or horizontal -> higher level 2..7)
            // as a draining step; strengthening (1..7 -> 8 falling, or 8 -> 0 infinite source) must spread.
            let is_weakening = (cur_lvl >= FLUID_LEVEL_FALLING && target_lvl > FLUID_LEVEL_SOURCE && target_lvl < FLUID_LEVEL_FALLING)
                || (cur_lvl > FLUID_LEVEL_SOURCE && cur_lvl < FLUID_LEVEL_FALLING && target_lvl > cur_lvl && target_lvl < FLUID_LEVEL_FALLING);
            let next_state = fluid_state(is_lava, target_lvl);
            world::set_block_dim(w, dim, x, y, z, next_state);
            cur = next_state;
            cur_lvl = target_lvl;
            changed = true;
            if is_weakening {
                // Draining step: let neighbors decay progressively on subsequent fluid ticks.
                return true;
            }
        }
    }

    // 2. Gravity priority: flow straight down into air/replaceable space below.
    // Matches Vanilla FlowingFluid.spread():
    // - Empty/replaceable/opposite-fluid below: canBeReplacedWith(DOWN)=true -> spreadTo(DOWN)
    //   and only spread horizontally if sourceNeighborCount >= 3.
    // - Same-fluid already below (e.g. water[level=8]): canBeReplacedWith(DOWN)=false ->
    //   falls through to `if (fluidState.isSource() || !isWaterHole(below)) spreadToSides()`.
    //   Since isWaterHole(below) is true for same-fluid, non-source falling columns do NOT fan
    //   out mid-air, while source blocks (cur_lvl == 0) DO spread horizontally once below is wet.
    var flowed_down_freely = false;
    var below_is_water_hole = false;
    if y > dim_min_y(dim) {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && can_pass_through_wall(cur, below, 0, -1, 0) {
            if try_mix_fluids(w, dim, x, y - 1, z, is_lava, true, below) {
                changed = true;
                flowed_down_freely = true;
            } else if can_flow_into(below, is_lava) && !is_same_fluid(below, is_lava) {
                let fall_state = fluid_state(is_lava, FLUID_LEVEL_FALLING);
                if below != fall_state {
                    world::set_block_dim(w, dim, x, y - 1, z, fall_state);
                    changed = true;
                }
                flowed_down_freely = true;
            } else if is_same_fluid(below, is_lava) {
                below_is_water_hole = true;
            }
        }
    }

    // Fluid dropping through open space falls straight down without fanning out mid-air,
    // matching vanilla FlowingFluid (except source blocks surrounded by >=3 horizontal sources).
    if flowed_down_freely {
        var adj_src: i32 = 0;
        if cur_lvl == FLUID_LEVEL_SOURCE {
            let sdx: i32[4] = [1, -1, 0, 0];
            let sdz: i32[4] = [0, 0, 1, -1];
            for d in 4 {
                let snb, sok = world::get_block_if_loaded_dim(w, dim, x + sdx[d], y, z + sdz[d]);
                if sok && is_source_of_same(snb, is_lava) && can_pass_through_wall(snb, cur, -sdx[d], 0, -sdz[d]) {
                    adj_src++;
                }
            }
        }
        if adj_src < 3 {
            return changed;
        }
    } else if cur_lvl != FLUID_LEVEL_SOURCE && below_is_water_hole {
        // Non-source (flowing/falling) fluid directly above same fluid: isWaterHole() is true,
        // so do not fan out mid-air.
        return changed;
    }

    // 3. Spread horizontally (preferring shortest path to any drop-off within slope range).
    if spread_horizontally(w, dim, x, y, z, cur, is_lava, cur_lvl, dropoff) {
        changed = true;
    }
    return changed;
}

// Execute one fluid simulation step at (dim, x, y, z) using default Vanilla gamerules.
fn tick_fluid_at(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return tick_fluid_at_with_rules(w, dim, x, y, z, FluidRules {});
}

// Process all due TICK_KIND_FLUID ticks popped by world::tick using explicit gamerules.
fn tick_scheduled_with_rules(w: world::World&, rules: FluidRules) -> i32 {
    if w.due_fluids.len == 0 { return 0; }
    g_fluid_due_scratch.clear();
    world::drain_due_fluids(w, g_fluid_due_scratch);
    var processed: i32 = 0;
    for st in g_fluid_due_scratch {
        if tick_fluid_at_with_rules(w, st.dim, st.x, st.y, st.z, rules) {
            processed++;
        }
    }
    g_fluid_due_scratch.clear();
    return processed;
}

// Process all due TICK_KIND_FLUID ticks popped by world::tick using default Vanilla gamerules.
fn tick_scheduled(w: world::World&) -> i32 {
    return tick_scheduled_with_rules(w, FluidRules {});
}

const RAYCAST_SOURCE_MAX_DIST: f64 = 128.0;

// Returns true if `blk` is a bucket-scoopable fluid source: water source, lava source,
// bubble column (drains to air), or waterlogged block (drains to waterlogged=false).
fn is_scoopable_source(blk: u16) -> bool {
    return blk == blocks::WATER
        || blk == blocks::LAVA
        || blocks::is_bubble_column(blk)
        || (blocks::is_waterlogged(blk) && is_waterloggable(blk));
}

// Vanilla Java 26.3 BucketPickup.pickupBlock: drains a scoopable fluid source at (dim, x, y, z).
// Returns `(picked_fluid, new_block_state, ok)` where `picked_fluid` is `blocks::WATER` or `blocks::LAVA`,
// and `new_block_state` is `blocks::AIR` (for water/lava/bubble_column) or the drained `waterlogged=false` state.
fn try_pickup_fluid_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u16, u16, bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return blocks::AIR, blocks::AIR, false; }
    if cur == blocks::LAVA {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        return blocks::LAVA, blocks::AIR, true;
    }
    if cur == blocks::WATER || blocks::is_bubble_column(cur) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        return blocks::WATER, blocks::AIR, true;
    }
    if blocks::is_waterlogged(cur) && is_waterloggable(cur) {
        let dry_id, dok = set_waterlogged(cur, false);
        if !dok || dry_id == cur { return blocks::AIR, blocks::AIR, false; }
        world::set_block_dim(w, dim, x, y, z, dry_id);
        return blocks::WATER, dry_id, true;
    }
    return blocks::AIR, blocks::AIR, false;
}

// Overworld wrapper for try_pickup_fluid_dim.
fn try_pickup_fluid(w: world::World&, x: i32, y: i32, z: i32) -> u16, u16, bool {
    return try_pickup_fluid_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Raycast from player eyes along look direction in `dim` to locate a scoopable water/lava source block
// (including bubble columns and waterlogged blocks). Stops on solid non-waterlogged blocks and never loads unloaded chunks.
fn raycast_source_dim(
    w:         world::World&,
    dim:       i32,
    eye_x:     f64,
    eye_y:     f64,
    eye_z:     f64,
    yaw_deg:   f32,
    pitch_deg: f32,
    max_dist:  f64,
) -> i32, i32, i32, u16, bool {
    if !is_finite(eye_x) || !is_finite(eye_y) || !is_finite(eye_z) ||
       !is_finite(yaw_deg) || !is_finite(pitch_deg) || !is_finite(max_dist) || max_dist <= 0.0 {
        return 0, 0, 0, blocks::AIR, false;
    }
    let capped_dist = if max_dist > RAYCAST_SOURCE_MAX_DIST { RAYCAST_SOURCE_MAX_DIST } else { max_dist };
    let deg2rad = 3.141592653589793 / 180.0;
    let yr = (yaw_deg as f64) * deg2rad;
    let pr = (pitch_deg as f64) * deg2rad;
    let dx = -cos(pr) * sin(yr);
    let dy = -sin(pr);
    let dz = cos(pr) * cos(yr);
    var has_prev = false;
    var prev_bx: i32 = 0;
    var prev_by: i32 = 0;
    var prev_bz: i32 = 0;
    var t:       f64 = 0.25;
    while t <= capped_dist {
        let fx = floor(eye_x + dx * t);
        let fy = floor(eye_y + dy * t);
        let fz = floor(eye_z + dz * t);
        if !is_finite(fx) || !is_finite(fy) || !is_finite(fz) ||
           fx < -2147483648.0 || fx > 2147483647.0 ||
           fy < -2147483648.0 || fy > 2147483647.0 ||
           fz < -2147483648.0 || fz > 2147483647.0 {
            return 0, 0, 0, blocks::AIR, false;
        }
        let bx = fx as i32;
        let by = fy as i32;
        let bz = fz as i32;
        if !has_prev || bx != prev_bx || by != prev_by || bz != prev_bz {
            has_prev = true;
            prev_bx = bx;
            prev_by = by;
            prev_bz = bz;
            let blk, ok = world::get_block_if_loaded_dim(w, dim, bx, by, bz);
            if ok {
                if is_scoopable_source(blk) {
                    return bx, by, bz, blk, true;
                }
                if blocks::is_solid(blk) {
                    return 0, 0, 0, blocks::AIR, false;
                }
            }
        }
        t += 0.25;
    }
    return 0, 0, 0, blocks::AIR, false;
}

// Overworld wrapper for raycast_source_dim.
fn raycast_source(
    w:         world::World&,
    eye_x:     f64,
    eye_y:     f64,
    eye_z:     f64,
    yaw_deg:   f32,
    pitch_deg: f32,
    max_dist:  f64,
) -> i32, i32, i32, u16, bool {
    return raycast_source_dim(w, world::DIM_OVERWORLD, eye_x, eye_y, eye_z, yaw_deg, pitch_deg, max_dist);
}
