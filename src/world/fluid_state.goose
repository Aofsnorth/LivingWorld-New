// Vanilla Java 26.3 Water and Lava fluid flow simulation (scheduled ticks):
// level propagation (water 0..7, lava Overworld 0/2/4/6, lava Nether 0..7),
// falling columns (level=8), shortest-path slope-finding BFS, infinite 2-source water,
// step-by-step draining when sources are removed, waterlogging rules, bubble columns
// (soul sand upward / magma downward), and water+lava/basalt mixing.
// Strict loaded-chunk-only guard: never triggers new chunk generation.
//
// Public invariants:
// - `fluid_state` clamps levels to `[0..FLUID_LEVEL_MAX (15)]`; `fluid_level` returns `-1` for non-matching blocks.
// - Tick delays are fixed by fluid/dimension: water = `5`t, Overworld lava = `30`t, Nether lava = `10`t.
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
    if blocks::is_air_like(id) || is_water_liquid(id) || is_lava_liquid(id) {
        return id, false;
    }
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
    if nid < 0 || nid > 65535 { return id, false; }
    return nid as u16, true;
}

// Waterlog a waterloggable block in-place (e.g. water bucket used on slab/stair/fence).
fn try_waterlog_block(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    // Vanilla ultrawarm dimension rule: water evaporates and cannot waterlog blocks in the Nether.
    if dim == world::DIM_NETHER { return false; }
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

// Vanilla placement waterlogging: placing a waterloggable block into a water source, bubble column,
// or waterlogged replaceable block (e.g. seagrass) sets waterlogged=true; placing into flowing water
// (level 1..8) leaves waterlogged=false.
fn waterlog_on_place(placed_state: u16, existing_state: u16) -> u16 {
    if existing_state != blocks::WATER && !blocks::is_bubble_column(existing_state) && !blocks::is_waterlogged(existing_state) {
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

fn dim_min_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER || dim == world::DIM_END { return 0; }
    return chunk::MIN_Y;
}

// Synchronize a water source / bubble column cell against its supporting block below.
fn sync_bubble_column(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return false; }
    if cur != blocks::WATER && !blocks::is_bubble_column(cur) { return false; }
    var below = blocks::AIR;
    if y > dim_min_y(dim) {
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
    if !is_finite(current_vy) { return 0.0; }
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

// Vanilla FlowingFluid.canHoldFluid / canHoldAnyFluid wash-away rules:
// - Non-solid blocks are washed away unless excluded by Vanilla (doors, signs, banners,
//   pressure plates, ladders, sugar cane, bubble columns, portals, structure void,
//   scaffolding, powder snow) or currently waterlogged.
// - Specific fragile blocks that carry FLAG_SOLID in the block table (end rods, mob heads/skulls
//   except piston_head, sulfur spikes, flower pots/potted plants, repeaters, comparators, snow
//   layers) are also washed away, matching Vanilla Java 26.3.
fn is_washable(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_waterlogged(id) {
        return false;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if !blocks::is_solid(id) {
        if str_ends_with(name, "_door") ||
           str_ends_with(name, "_sign") ||
           str_ends_with(name, "_banner") ||
           str_ends_with(name, "_pressure_plate") ||
           name == "minecraft:ladder" ||
           name == "minecraft:sugar_cane" ||
           name == "minecraft:bubble_column" ||
           name == "minecraft:nether_portal" ||
           name == "minecraft:end_portal" ||
           name == "minecraft:end_gateway" ||
           name == "minecraft:structure_void" ||
           name == "minecraft:scaffolding" ||
           name == "minecraft:powder_snow" ||
           name == "minecraft:light" ||
           name == "minecraft:glow_lichen" ||
           name == "minecraft:sculk_vein" {
            return false;
        }
        return true;
    }
    if name == "minecraft:snow" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return !str_has_sub(st, "layers=8");
    }
    return name == "minecraft:end_rod" ||
           name == "minecraft:sulfur_spike" ||
           name == "minecraft:flower_pot" ||
           str_has_sub(name, "potted_") ||
           ((str_ends_with(name, "_head") || str_ends_with(name, "_skull")) && name != "minecraft:piston_head") ||
           name == "minecraft:repeater" ||
           name == "minecraft:comparator";
}

fn can_flow_into(id: u16, is_lava: bool) -> bool {
    if blocks::is_air_like(id) { return true; }
    if is_lava && is_lava_liquid(id) { return true; }
    if !is_lava && is_water_liquid(id) { return true; }
    if blocks::is_fluid(id) || blocks::is_waterlogged(id) { return false; }
    return is_washable(id);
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
