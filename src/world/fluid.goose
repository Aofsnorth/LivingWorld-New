// Vanilla Java 26.3 Water and Lava fluid flow simulation (scheduled ticks):
// level propagation (water 0..7, lava Overworld 0/2/4/6, lava Nether 0..7),
// falling columns (level=8), shortest-path slope-finding BFS, infinite 2-source water,
// step-by-step draining when sources are removed, waterlogging rules, bubble columns
// (soul sand upward / magma downward), and water+lava/basalt mixing.
// Strict loaded-chunk-only guard: never triggers new chunk generation.
namespace fluid;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.world;

const FLUID_LEVEL_SOURCE:   i32 = 0;
const FLUID_LEVEL_MAX_FLOW: i32 = 7;
const FLUID_LEVEL_FALLING:  i32 = 8;
const FLUID_LEVEL_MAX:      u16 = 15;

const WATER_TICK_DELAY:   i64 = 5;
const LAVA_OW_TICK_DELAY: i64 = 30;
const LAVA_NETHER_DELAY:  i64 = 10;

const SLOPE_MAX_WATER:      i32 = 4;
const SLOPE_MAX_LAVA_OW:    i32 = 2;
const SLOPE_MAX_LAVA_NETHR: i32 = 4;
const SLOPE_NONE:           i32 = 1000;

const BUBBLE_UP_ACCEL:      f64 = 0.06;
const BUBBLE_UP_MAX_VY:     f64 = 0.7;
const BUBBLE_SURF_ACCEL:    f64 = 0.1;
const BUBBLE_SURF_MAX_VY:   f64 = 1.8;
const BUBBLE_DRAG_ACCEL:    f64 = 0.03;
const BUBBLE_DRAG_MIN_VY:   f64 = -0.3;
const BUBBLE_SURF_DRAG_MIN: f64 = -0.9;

fn is_pure_water(id: u16) -> bool {
    return id >= blocks::WATER && id <= blocks::WATER + FLUID_LEVEL_MAX;
}

fn is_water_liquid(id: u16) -> bool {
    return is_pure_water(id) || blocks::is_bubble_column(id);
}

fn is_lava_liquid(id: u16) -> bool {
    return id >= blocks::LAVA && id <= blocks::LAVA + FLUID_LEVEL_MAX;
}

fn is_same_fluid(id: u16, is_lava: bool) -> bool {
    if is_lava { return is_lava_liquid(id); }
    return is_water_liquid(id) || blocks::is_waterlogged(id);
}

fn is_opposite_fluid(id: u16, is_lava: bool) -> bool {
    if is_lava { return is_water_liquid(id) || blocks::is_waterlogged(id); }
    return is_lava_liquid(id);
}

fn fluid_level(id: u16, is_lava: bool) -> i32 {
    if is_lava {
        return if is_lava_liquid(id) { id - blocks::LAVA } else { -1 };
    }
    if blocks::is_bubble_column(id) { return FLUID_LEVEL_SOURCE; }
    if is_pure_water(id) { return id - blocks::WATER; }
    if blocks::is_waterlogged(id) { return FLUID_LEVEL_SOURCE; }
    return -1;
}

fn fluid_state(is_lava: bool, level: i32) -> u16 {
    var clamped = level;
    if clamped < 0 { clamped = 0; }
    if clamped > FLUID_LEVEL_MAX { clamped = FLUID_LEVEL_MAX; }
    return if is_lava { blocks::LAVA + (clamped as u16) } else { blocks::WATER + (clamped as u16) };
}

fn tick_delay_for(dim: i32, state: u16) -> i64 {
    if is_water_liquid(state) || blocks::is_waterlogged(state) {
        return WATER_TICK_DELAY;
    }
    if is_lava_liquid(state) {
        return if dim == world::DIM_NETHER { LAVA_NETHER_DELAY } else { LAVA_OW_TICK_DELAY };
    }
    return 0;
}

fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn str_ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    return hay[hay.len - suf.len..hay.len] == suf;
}

fn str_find_sub(hay: const u8[:], needle: const u8[:]) -> i64 {
    if needle.len == 0 || hay.len < needle.len { return -1; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return i; }
        i++;
    }
    return -1;
}

// ============================================================================
// Vanilla Java 26.3 Waterlogging Rules (SimpleWaterloggedBlock)
// ============================================================================

fn is_waterloggable(id: u16) -> bool {
    if blocks::is_air_like(id) || is_water_liquid(id) || is_lava_liquid(id) {
        return false;
    }
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if str_has_sub(st, "type=double") { return false; }
    return str_has_sub(st, "waterlogged=false") || str_has_sub(st, "waterlogged=true");
}

fn set_waterlogged(id: u16, waterlogged: bool) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if str_has_sub(st, "type=double") { return id, false; }

    let from_pat: const u8[:] = if waterlogged { "waterlogged=false" } else { "waterlogged=true" };
    let to_pat:   const u8[:] = if waterlogged { "waterlogged=true" } else { "waterlogged=false" };

    if str_has_sub(st, to_pat) {
        return id, true;
    }
    let pos = str_find_sub(st, from_pat);
    if pos < 0 { return id, false; }

    var out: u8[>..] = [];
    for i in pos { out.push(st[i]); }
    for ch in to_pat { out.push(ch); }
    var k = pos + from_pat.len;
    while k < st.len {
        out.push(st[k]);
        k++;
    }
    let nid = blocks::id_by_state_str(out);
    if nid < 0 { return id, false; }
    return nid as u16, true;
}

// Waterlog a waterloggable block in-place (e.g. water bucket used on slab/stair/fence).
fn try_waterlog_block(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || blocks::is_waterlogged(cur) || !is_waterloggable(cur) { return false; }
    let wl_id, wok = set_waterlogged(cur, true);
    if !wok || wl_id == cur { return false; }
    world::set_block_dim(w, dim, x, y, z, wl_id);
    return true;
}

// Drain a waterlogged block back to waterlogged=false (e.g. empty bucket scooping water).
fn try_drain_waterlogged(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !blocks::is_waterlogged(cur) || !is_waterloggable(cur) { return false; }
    let dry_id, dok = set_waterlogged(cur, false);
    if !dok || dry_id == cur { return false; }
    world::set_block_dim(w, dim, x, y, z, dry_id);
    return true;
}

// Vanilla placement waterlogging: placing a waterloggable block into a water source (or bubble column)
// sets waterlogged=true; placing into flowing water (level 1..8) leaves waterlogged=false.
fn waterlog_on_place(placed_state: u16, existing_state: u16) -> u16 {
    if existing_state != blocks::WATER && !blocks::is_bubble_column(existing_state) {
        return placed_state;
    }
    if !is_waterloggable(placed_state) { return placed_state; }
    let wl_id, wok = set_waterlogged(placed_state, true);
    return if wok { wl_id } else { placed_state };
}

// ============================================================================
// Vanilla Java 26.3 Bubble Columns (Soul Sand Upward / Magma Block Downward)
// ============================================================================

fn bubble_column_type(below: u16) -> u16 {
    if below == blocks::SOUL_SAND || below == blocks::BUBBLE_COLUMN_UP {
        return blocks::BUBBLE_COLUMN_UP;
    }
    if below == blocks::MAGMA_BLOCK || below == blocks::BUBBLE_COLUMN_DRAG {
        return blocks::BUBBLE_COLUMN_DRAG;
    }
    return blocks::WATER;
}

// Synchronize a water source / bubble column cell against its supporting block below.
fn sync_bubble_column(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return false; }
    if cur != blocks::WATER && !blocks::is_bubble_column(cur) { return false; }
    var below = blocks::AIR;
    if y > chunk::MIN_Y {
        let b, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if !bok { return false; }
        below = b;
    }
    let desired = bubble_column_type(below);
    if cur == desired { return false; }
    world::set_block_dim(w, dim, x, y, z, desired);
    return true;
}

// Vanilla BubbleColumnBlock.entityInside vertical velocity update for entities inside bubble columns.
fn bubble_column_push_vy(block_id: u16, current_vy: f64, at_surface: bool) -> f64 {
    if block_id == blocks::BUBBLE_COLUMN_UP {
        if at_surface {
            return min(BUBBLE_SURF_MAX_VY, current_vy + BUBBLE_SURF_ACCEL);
        }
        return min(BUBBLE_UP_MAX_VY, current_vy + BUBBLE_UP_ACCEL);
    }
    if block_id == blocks::BUBBLE_COLUMN_DRAG {
        if at_surface {
            return max(BUBBLE_SURF_DRAG_MIN, current_vy - BUBBLE_DRAG_ACCEL);
        }
        return max(BUBBLE_DRAG_MIN_VY, current_vy - BUBBLE_DRAG_ACCEL);
    }
    return current_vy;
}

// Non-solid fragile blocks washed away by flowing water/lava (torches, crops, redstone, rails, plants, carpets).
fn is_washable(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_solid(id) { return false; }
    if id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::WHEAT || id == blocks::SHORT_GRASS || id == blocks::SUGAR_CANE ||
       id == blocks::SNOW || id == blocks::RED_SHRUB {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return str_has_sub(name, "torch") ||
           name == "minecraft:redstone_wire" ||
           name == "minecraft:repeater" ||
           name == "minecraft:comparator" ||
           name == "minecraft:lever" ||
           str_ends_with(name, "_button") ||
           str_has_sub(name, "tripwire") ||
           str_has_sub(name, "rail") ||
           name == "minecraft:wheat" ||
           name == "minecraft:carrots" ||
           name == "minecraft:potatoes" ||
           name == "minecraft:beetroots" ||
           name == "minecraft:nether_wart" ||
           str_has_sub(name, "_stem") ||
           str_has_sub(name, "_crop") ||
           str_ends_with(name, "_sapling") ||
           str_ends_with(name, "_propagule") ||
           str_ends_with(name, "_carpet") ||
           str_has_sub(name, "flower") ||
           str_has_sub(name, "tulip") ||
           name == "minecraft:poppy" ||
           name == "minecraft:dandelion" ||
           name == "minecraft:blue_orchid" ||
           name == "minecraft:allium" ||
           name == "minecraft:azure_bluet" ||
           name == "minecraft:oxeye_daisy" ||
           name == "minecraft:lily_of_the_valley" ||
           name == "minecraft:wither_rose" ||
           str_has_sub(name, "fern") ||
           str_has_sub(name, "mushroom") ||
           str_has_sub(name, "bush") ||
           name == "minecraft:red_shrub" ||
           name == "minecraft:cobweb" ||
           name == "minecraft:vine" ||
           name == "minecraft:fire" ||
           name == "minecraft:soul_fire" ||
           name == "minecraft:pink_petals" ||
           name == "minecraft:leaf_litter" ||
           name == "minecraft:flower_pot" ||
           str_has_sub(name, "potted_");
}

fn can_flow_into(id: u16, is_lava: bool) -> bool {
    if blocks::is_air_like(id) { return true; }
    if is_lava && is_lava_liquid(id) { return true; }
    if !is_lava && is_water_liquid(id) { return true; }
    if blocks::is_replaceable(id) && !blocks::is_fluid(id) && !blocks::is_solid(id) {
        return true;
    }
    if is_washable(id) { return true; }
    return false;
}

fn is_water_hole(below: u16, is_lava: bool) -> bool {
    if is_lava {
        return is_lava_liquid(below) || can_flow_into(below, true);
    }
    return is_water_liquid(below) || can_flow_into(below, false);
}

fn is_source_of_same(id: u16, is_lava: bool) -> bool {
    return is_same_fluid(id, is_lava) && fluid_level(id, is_lava) == FLUID_LEVEL_SOURCE;
}

fn dropoff_for(dim: i32, is_lava: bool) -> i32 {
    if is_lava && dim != world::DIM_NETHER { return 2; }
    return 1;
}

fn slope_depth_for(dim: i32, is_lava: bool) -> i32 {
    if is_lava && dim != world::DIM_NETHER { return SLOPE_MAX_LAVA_OW; }
    if is_lava { return SLOPE_MAX_LAVA_NETHR; }
    return SLOPE_MAX_WATER;
}

// Vanilla LiquidBlock.shouldSpreadLiquid checks for a lava block:
// - Adjacent/above water (including bubble columns & waterlogged): source -> obsidian, flowing -> cobblestone
// - Over soul_soil + adjacent/above blue_ice -> basalt
fn try_react_lava(w: world::World&, dim: i32, x: i32, y: i32, z: i32, cur: u16) -> bool {
    if !is_lava_liquid(cur) { return false; }
    let dx5: i32[5] = [0, 1, -1, 0, 0];
    let dy5: i32[5] = [1, 0, 0, 0, 0];
    let dz5: i32[5] = [0, 0, 0, 1, -1];
    for d in 5 {
        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
        if nok && is_opposite_fluid(nb, true) {
            let result = if cur == blocks::LAVA { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
            world::set_block_dim(w, dim, x, y, z, result);
            return true;
        }
    }
    if y > chunk::MIN_Y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && below != blocks::AIR {
            let soul_soil = blocks::id_by_name("minecraft:soul_soil");
            if soul_soil != blocks::AIR && below == soul_soil {
                let blue_ice = blocks::id_by_name("minecraft:blue_ice");
                if blue_ice != blocks::AIR {
                    for d in 5 {
                        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
                        if nok && nb == blue_ice {
                            let basalt = blocks::id_by_name("minecraft:basalt");
                            if basalt != blocks::AIR {
                                world::set_block_dim(w, dim, x, y, z, basalt);
                                return true;
                            }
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
    var qx:      i32[64]  = [0; 64];
    var qz:      i32[64]  = [0; 64];
    var qdist:   i32[64]  = [0; 64];
    var visited: bool[81] = [false; 81];

    // Mark origin (ox, oz) visited so BFS never backtracks through the source cell.
    visited[4 * 9 + 4] = true;
    let srx = start_x - ox + 4;
    let srz = start_z - oz + 4;
    if srx < 0 || srx > 8 || srz < 0 || srz > 8 { return SLOPE_NONE; }
    visited[srx * 9 + srz] = true;

    qx[0] = start_x;
    qz[0] = start_z;
    qdist[0] = 1;
    var head: i32 = 0;
    var tail: i32 = 1;

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];

    while head < tail {
        let cx = qx[head];
        let cz = qz[head];
        let dist = qdist[head];
        head++;

        if y > chunk::MIN_Y {
            let below, bok = world::get_block_if_loaded_dim(w, dim, cx, y - 1, cz);
            if bok && is_water_hole(below, is_lava) {
                return dist;
            }
        }
        if dist >= max_depth { continue; }

        for d in 4 {
            let nx = cx + dx4[d];
            let nz = cz + dz4[d];
            let rx = nx - ox + 4;
            let rz = nz - oz + 4;
            if rx < 0 || rx > 8 || rz < 0 || rz > 8 { continue; }
            let vidx = rx * 9 + rz;
            if visited[vidx] { continue; }
            let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, y, nz);
            if !nok || !can_flow_into(nb, is_lava) || is_source_of_same(nb, is_lava) { continue; }
            visited[vidx] = true;
            if tail < 64 {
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
fn compute_target_level(w: world::World&, dim: i32, x: i32, y: i32, z: i32, is_lava: bool, dropoff: i32) -> i32 {
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    var best_nb:     i32 = FLUID_LEVEL_FALLING;
    var adj_sources: i32 = 0;
    for d in 4 {
        let nb, nok = world::get_block_if_loaded_dim(w, dim, x + dx4[d], y, z + dz4[d]);
        if !nok || !is_same_fluid(nb, is_lava) { continue; }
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
    // Infinite water source formation (Vanilla FlowingFluid.getNewLiquid):
    // >=2 adjacent horizontal water sources over solid ground or water source converts to source
    // even when water is also falling from above.
    if !is_lava && adj_sources >= 2 && y > chunk::MIN_Y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && (blocks::is_solid(below) || is_source_of_same(below, false)) {
            return FLUID_LEVEL_SOURCE;
        }
    }
    if y + 1 <= chunk::MAX_Y {
        let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
        if aok && is_same_fluid(above, is_lava) {
            return FLUID_LEVEL_FALLING;
        }
    }
    if best_nb >= FLUID_LEVEL_FALLING { return -1; }
    let cand = best_nb + dropoff;
    return if cand <= FLUID_LEVEL_MAX_FLOW { cand } else { -1 };
}

fn spread_horizontally(w: world::World&, dim: i32, x: i32, y: i32, z: i32, is_lava: bool, cur_lvl: i32, dropoff: i32) -> bool {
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
        if !nok { continue; }
        if is_opposite_fluid(nb, is_lava) || can_flow_into(nb, is_lava) {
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
        if !nok { continue; }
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

// Execute one fluid simulation step at (dim, x, y, z). Returns true if any block changed.
fn tick_fluid_at(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return false; }
    let is_w = is_water_liquid(cur);
    let is_wl = !is_w && blocks::is_waterlogged(cur);
    let is_l = is_lava_liquid(cur);
    if !is_w && !is_wl && !is_l { return false; }

    let is_lava = is_l;
    if is_lava && try_react_lava(w, dim, x, y, z, cur) {
        return true;
    }
    if is_w && (cur == blocks::WATER || blocks::is_bubble_column(cur)) {
        let _ = sync_bubble_column(w, dim, x, y, z);
    }

    let dropoff = dropoff_for(dim, is_lava);
    var cur_lvl = fluid_level(cur, is_lava);
    var changed = false;

    // 1. Update non-source level (strengthen, convert to infinite source, or drain).
    if !is_wl && cur_lvl != FLUID_LEVEL_SOURCE {
        let target_lvl = compute_target_level(w, dim, x, y, z, is_lava, dropoff);
        if target_lvl < 0 {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            return true;
        }
        if target_lvl != cur_lvl {
            let was_stronger = (cur_lvl >= FLUID_LEVEL_FALLING && target_lvl < FLUID_LEVEL_FALLING)
                || (cur_lvl < FLUID_LEVEL_FALLING && target_lvl > cur_lvl);
            world::set_block_dim(w, dim, x, y, z, fluid_state(is_lava, target_lvl));
            cur_lvl = target_lvl;
            changed = true;
            if was_stronger {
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
    if y > chunk::MIN_Y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok {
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
                if sok && is_source_of_same(snb, is_lava) { adj_src++; }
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
    if spread_horizontally(w, dim, x, y, z, is_lava, cur_lvl, dropoff) {
        changed = true;
    }
    return changed;
}

// Process all due TICK_KIND_FLUID ticks popped by world::tick.
fn tick_scheduled(w: world::World&) -> i32 {
    if w.due_fluids.len == 0 { return 0; }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_fluids(w, due);
    var processed: i32 = 0;
    for st in due {
        if tick_fluid_at(w, st.dim, st.x, st.y, st.z) {
            processed++;
        }
    }
    return processed;
}

// Raycast from player eyes along look direction to locate a scoopable water/lava source block.
// Stops on solid blocks and never loads unloaded chunks.
fn raycast_source(
    w:         world::World&,
    eye_x:     f64,
    eye_y:     f64,
    eye_z:     f64,
    yaw_deg:   f32,
    pitch_deg: f32,
    max_dist:  f64,
) -> i32, i32, i32, u16, bool {
    let deg2rad = 3.141592653589793 / 180.0;
    let yr = (yaw_deg as f64) * deg2rad;
    let pr = (pitch_deg as f64) * deg2rad;
    let dx = -cos(pr) * sin(yr);
    let dy = -sin(pr);
    let dz = cos(pr) * cos(yr);
    var t: f64 = 0.25;
    while t <= max_dist {
        let bx = floor(eye_x + dx * t) as i32;
        let by = floor(eye_y + dy * t) as i32;
        let bz = floor(eye_z + dz * t) as i32;
        let blk, ok = world::get_block_if_loaded(w, bx, by, bz);
        if ok {
            if blk == blocks::WATER || blk == blocks::LAVA {
                return bx, by, bz, blk, true;
            }
            if blocks::is_solid(blk) {
                return 0, 0, 0, blocks::AIR, false;
            }
        }
        t += 0.25;
    }
    return 0, 0, 0, blocks::AIR, false;
}
