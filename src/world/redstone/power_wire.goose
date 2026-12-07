// Redstone power queries, strong vs weak power conduction, wire connections, and support checks.
//
// Public invariants:
// - `set_comparator_output` clamps stored analog power to `[0..15]` keyed by `(dim, x, y, z)`; missing entries read as `0`.
// - Block classifiers use canonical `blocks::*` constants/names with zero hardcoded raw state IDs.
namespace redstone;

import std;
import gameplay.blocks;
import world.world;
import world.redstone.types;

// Module-level reusable scratch buffers for zero-allocation hot-path queries (VP-PF03).
var _rspw_name_buf: u8[>..] = [];
var _rspw_st_buf:   u8[>..] = [];
var _rspw_val_buf:  u8[>..] = [];

fn is_daylight_detector(id: u16) -> bool {
    _rspw_name_buf.clear();
    blocks::append_name(id, _rspw_name_buf);
    return _rspw_name_buf == "minecraft:daylight_detector";
}

fn is_target_block(id: u16) -> bool {
    _rspw_name_buf.clear();
    blocks::append_name(id, _rspw_name_buf);
    return _rspw_name_buf == "minecraft:target";
}

fn is_sculk_sensor_wire_block(id: u16) -> bool {
    _rspw_name_buf.clear();
    blocks::append_name(id, _rspw_name_buf);
    return _rspw_name_buf == "minecraft:sculk_sensor" || _rspw_name_buf == "minecraft:calibrated_sculk_sensor";
}

fn is_power_source(id: u16) -> bool {
    if is_redstone_torch(id) { return get_prop_bool(id, "lit"); }
    if is_redstone_block_solid(id) { return true; }
    if is_lever(id) || is_button(id) { return get_prop_bool(id, "powered"); }
    if is_pressure_plate(id) {
        if get_prop_bool(id, "powered") { return true; }
        return get_prop_int(id, "power", 0) > 0;
    }
    if is_repeater(id) || is_comparator(id) || is_observer(id) {
        return get_prop_bool(id, "powered");
    }
    if is_daylight_detector(id) || is_target_block(id) || is_sculk_sensor_wire_block(id) {
        return get_prop_int(id, "power", 0) > 0;
    }
    return false;
}

fn is_redstone_block(id: u16) -> bool {
    if id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT {
        return true;
    }
    _rspw_name_buf.clear();
    blocks::append_name(id, _rspw_name_buf);
    return has_sub(_rspw_name_buf, "lever") || has_sub(_rspw_name_buf, "_button") || has_sub(_rspw_name_buf, "_door") ||
           has_sub(_rspw_name_buf, "trapdoor") || has_sub(_rspw_name_buf, "fence_gate") || has_sub(_rspw_name_buf, "repeater") ||
           has_sub(_rspw_name_buf, "comparator") || has_sub(_rspw_name_buf, "daylight_detector") || has_sub(_rspw_name_buf, "note_block") ||
           has_sub(_rspw_name_buf, "redstone_block") || has_sub(_rspw_name_buf, "redstone_wall_torch") ||
           has_sub(_rspw_name_buf, "redstone_torch") || has_sub(_rspw_name_buf, "pressure_plate") ||
           has_sub(_rspw_name_buf, "copper_bulb") || has_sub(_rspw_name_buf, "sculk_sensor") ||
           _rspw_name_buf == "minecraft:dispenser" ||
           _rspw_name_buf == "minecraft:dropper" || _rspw_name_buf == "minecraft:hopper" ||
           _rspw_name_buf == "minecraft:observer" || _rspw_name_buf == "minecraft:piston" ||
           _rspw_name_buf == "minecraft:sticky_piston" || _rspw_name_buf == "minecraft:target" ||
           _rspw_name_buf == "minecraft:crafter";
}

// --- Comparator analog output storage ----------------------------------------------

fn get_comparator_output(dim: i32, x: i32, y: i32, z: i32) -> u8 {
    for e in g_comparators {
        if e.dim == dim && e.x == x && e.y == y && e.z == z {
            return e.power;
        }
    }
    return 0;
}

fn set_comparator_output(dim: i32, x: i32, y: i32, z: i32, power: u8) {
    let clamped: u8 = if power > 15 { 15 } else { power };
    var free_idx: i64 = -1;
    for i in g_comparators.len {
        if g_comparators[i].dim == dim && g_comparators[i].x == x &&
           g_comparators[i].y == y && g_comparators[i].z == z {
            g_comparators[i].power = clamped;
            return;
        }
        if free_idx < 0 && g_comparators[i].power == 0 {
            free_idx = i;
        }
    }
    if clamped == 0 {
        return;
    }
    if free_idx >= 0 {
        g_comparators[free_idx] = ComparatorEntry { dim: dim, x: x, y: y, z: z, power: clamped };
    } else if g_comparators.len < 128 {
        g_comparators.push(ComparatorEntry { dim: dim, x: x, y: y, z: z, power: clamped });
    }
}

// --- Attached block resolution for mounted components ------------------------------

// Returns the direction from (x,y,z) toward the block that a lever/button/torch/plate is attached to.
fn mounted_attach_dir(id: u16) -> u8 {
    if is_redstone_floor_torch(id) || is_pressure_plate(id) {
        return DIR_DOWN;
    }
    if is_redstone_wall_torch(id) {
        return dir_opposite(get_facing(id));
    }
    if is_lever(id) || is_button(id) {
        _rspw_st_buf.clear();
        blocks::append_canonical_state(id, _rspw_st_buf);
        _rspw_val_buf.clear();
        if get_prop_value(_rspw_st_buf, "face", _rspw_val_buf) {
            if _rspw_val_buf == "floor" { return DIR_DOWN; }
            if _rspw_val_buf == "ceiling" { return DIR_UP; }
            return dir_opposite(get_facing(id));
        }
        return DIR_DOWN;
    }
    return DIR_NONE;
}

// --- Support-block (canSurvive) checks (Vanilla Java 26.3) -------------------------

// Returns true if block `id` exposes a full sturdy top surface capable of supporting
// redstone wire, repeaters, and comparators (full blocks, glass, glowstone, top/double
// slabs, upside-down stairs, closed top trapdoors; rejects air, fluids, bottom slabs/stairs,
// and bottom or open trapdoors).
fn has_sturdy_top_face(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) { return false; }
    if !blocks::is_solid(id) { return false; }
    _rspw_name_buf.clear();
    blocks::append_name(id, _rspw_name_buf);
    if has_sub(_rspw_name_buf, "slab") {
        _rspw_st_buf.clear();
        blocks::append_canonical_state(id, _rspw_st_buf);
        _rspw_val_buf.clear();
        if get_prop_value(_rspw_st_buf, "type", _rspw_val_buf) {
            return _rspw_val_buf == "top" || _rspw_val_buf == "double";
        }
        return false;
    }
    if has_sub(_rspw_name_buf, "stairs") {
        _rspw_st_buf.clear();
        blocks::append_canonical_state(id, _rspw_st_buf);
        _rspw_val_buf.clear();
        if get_prop_value(_rspw_st_buf, "half", _rspw_val_buf) {
            return _rspw_val_buf == "top";
        }
        return false;
    }
    if has_sub(_rspw_name_buf, "trapdoor") {
        _rspw_st_buf.clear();
        blocks::append_canonical_state(id, _rspw_st_buf);
        _rspw_val_buf.clear();
        let is_top = get_prop_value(_rspw_st_buf, "half", _rspw_val_buf) && _rspw_val_buf == "top";
        _rspw_val_buf.clear();
        let is_open = get_prop_value(_rspw_st_buf, "open", _rspw_val_buf) && _rspw_val_buf == "true";
        return is_top && !is_open;
    }
    return true;
}

// Returns true if `id` is a transparent diode block (glass, glowstone, top slab,
// upside-down stairs, ice): supports redstone dust on top, allows signal UP onto it,
// but blocks signal DOWN off it (Vanilla Java 26.3 RedStoneWireBlock).
fn is_transparent_diode_block(id: u16) -> bool {
    return !is_opaque_conductor(id) && has_sturdy_top_face(id);
}

// Returns true if the block at (x, y - 1, z) provides a solid supporting surface.
fn has_solid_support_below_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let below = world::get_block_dim(w, dim, x, y - 1, z);
    return has_sturdy_top_face(below);
}

fn has_solid_support_below(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return has_solid_support_below_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla Java 26.3 canSurvive() support check for redstone wire, repeaters, and comparators.
fn can_survive_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    if is_redstone_wire(id) || is_repeater(id) || is_comparator(id) {
        return has_solid_support_below_dim(w, dim, x, y, z);
    }
    return true;
}

fn can_survive(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    return can_survive_dim(w, world::DIM_OVERWORLD, x, y, z, id);
}

// --- Wire connection & dust redirection helpers ------------------------------------

fn wire_power_of(id: u16) -> u8 {
    let p = get_prop_int(id, "power", 0);
    if p < 0 { return 0; }
    if p > 15 { return 15; }
    return p as u8;
}

fn wire_side_prop(id: u16, d: u8) -> u8 {
    _rspw_st_buf.clear();
    blocks::append_canonical_state(id, _rspw_st_buf);
    _rspw_val_buf.clear();
    if !get_prop_value(_rspw_st_buf, dir_name(d), _rspw_val_buf) { return WIRE_NONE; }
    if _rspw_val_buf == "side" { return WIRE_SIDE; }
    if _rspw_val_buf == "up" { return WIRE_UP; }
    return WIRE_NONE;
}

// Returns true if redstone wire `id` is currently a dot (all 4 horizontal sides == none).
fn is_wire_dot(id: u16) -> bool {
    return wire_side_prop(id, DIR_NORTH) == WIRE_NONE &&
           wire_side_prop(id, DIR_EAST) == WIRE_NONE &&
           wire_side_prop(id, DIR_SOUTH) == WIRE_NONE &&
           wire_side_prop(id, DIR_WEST) == WIRE_NONE;
}

// Returns true if redstone wire `id` directs power in direction `d`.
// Vanilla Java 1.16+ (26.3): an isolated dot (all 4 horizontal sides == none) only powers DIR_DOWN.
fn wire_points_to(id: u16, d: u8) -> bool {
    if d == DIR_DOWN { return true; }
    if d == DIR_UP || d == DIR_NONE { return false; }
    return wire_side_prop(id, d) != WIRE_NONE;
}

// Returns true if a wire at `pos` visually/logically connects to neighbor `nb` in direction `d`.
fn wire_connects_to_neighbor(nb: u16, d: u8) -> bool {
    if is_redstone_wire(nb) || is_redstone_torch(nb) || is_redstone_block_solid(nb) ||
       is_lever(nb) || is_button(nb) || is_pressure_plate(nb) || is_comparator(nb) {
        return true;
    }
    if is_repeater(nb) {
        let f = get_facing(nb);
        return d == f || d == dir_opposite(f);
    }
    if is_observer(nb) {
        // Observer facing points toward watched block; wire connects to observer's back (output).
        // From wire's perspective, direction `d` goes from wire to observer; observer output points
        // in dir_opposite(obs_facing) which must equal dir_opposite(d), i.e., obs_facing == d.
        return get_facing(nb) == d;
    }
    _rspw_name_buf.clear();
    blocks::append_name(nb, _rspw_name_buf);
    return _rspw_name_buf == "minecraft:daylight_detector" || _rspw_name_buf == "minecraft:target" ||
           _rspw_name_buf == "minecraft:tripwire_hook" || _rspw_name_buf == "minecraft:trapped_chest" ||
           _rspw_name_buf == "minecraft:lectern" || _rspw_name_buf == "minecraft:jukebox" ||
           has_sub(_rspw_name_buf, "lightning_rod") ||
           _rspw_name_buf == "minecraft:detector_rail" || _rspw_name_buf == "minecraft:sculk_sensor" ||
           _rspw_name_buf == "minecraft:calibrated_sculk_sensor";
}

// Computes vanilla directional connections (north, east, south, west) for wire at (x, y, z).
fn compute_wire_connections_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8, u8, u8, u8 {
    let above = world::get_block_dim(w, dim, x, y + 1, z);
    let above_opaque = is_opaque_conductor(above);
    let dirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    var conns: u8[4] = [WIRE_NONE; 4];

    for i in 4 {
        let d = dirs[i];
        let nx = x + dir_dx(d);
        let nz = z + dir_dz(d);
        let nb = world::get_block_dim(w, dim, nx, y, nz);
        let nb_up = world::get_block_dim(w, dim, nx, y + 1, nz);
        let nb_down = world::get_block_dim(w, dim, nx, y - 1, nz);

        if !above_opaque && is_redstone_wire(nb_up) && has_sturdy_top_face(nb) {
            conns[i] = WIRE_UP;
        } else if wire_connects_to_neighbor(nb, d) {
            conns[i] = WIRE_SIDE;
        } else if !is_opaque_conductor(nb) && is_redstone_wire(nb_down) {
            conns[i] = WIRE_SIDE;
        }
    }

    // Vanilla Java 26.3 RedStoneWireBlock.getConnectionState():
    // - Preserve an already-isolated dot (was_dot && 0 connections).
    // - Otherwise extend any axis with no connections on the perpendicular axis:
    //   1 connection -> straight line; 0 connections on a formerly connected wire -> 4-way cross.
    let cur_blk = world::get_block_dim(w, dim, x, y, z);
    let was_dot = is_redstone_wire(cur_blk) && is_wire_dot(cur_blk);
    let has_n = conns[0] != WIRE_NONE;
    let has_e = conns[1] != WIRE_NONE;
    let has_s = conns[2] != WIRE_NONE;
    let has_w = conns[3] != WIRE_NONE;
    if !(was_dot && !has_n && !has_e && !has_s && !has_w) {
        let not_ew = !has_e && !has_w;
        let not_ns = !has_n && !has_s;
        if !has_w && not_ns { conns[3] = WIRE_SIDE; }
        if !has_e && not_ns { conns[1] = WIRE_SIDE; }
        if !has_n && not_ew { conns[0] = WIRE_SIDE; }
        if !has_s && not_ew { conns[2] = WIRE_SIDE; }
    }
    return conns[0], conns[1], conns[2], conns[3];
}

fn compute_wire_connections(w: world::World&, x: i32, y: i32, z: i32) -> u8, u8, u8, u8 {
    return compute_wire_connections_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn build_wire_state(n: u8, e: u8, s: u8, w_conn: u8, power: u8) -> u16, bool {
    let clamped: u8 = if power > 15 { 15 } else { power };
    _rspw_st_buf.clear();
    format(
        _rspw_st_buf,
        "minecraft:redstone_wire[east=",
        wire_conn_name(e),
        ",north=",
        wire_conn_name(n),
        ",power=",
        clamped,
        ",south=",
        wire_conn_name(s),
        ",west=",
        wire_conn_name(w_conn),
        "]",
    );
    let nid = blocks::id_by_state_str(_rspw_st_buf);
    if nid >= 0 { return nid as u16, true; }
    return blocks::REDSTONE_WIRE, false;
}

fn set_wire_power(id: u16, power: u8) -> u16, bool {
    return set_prop_int(id, "power", power);
}

// --- Strong vs Weak Power Query Engine (Vanilla Java 26.3) -------------------------

// Power emitted directly by source block at (sx, sy, sz) in direction `to_dir`
// (i.e. into neighbor at (sx + dx(to_dir), sy + dy(to_dir), sz + dz(to_dir))).
// `strong_only`: if true, only returns power that STRONGLY powers an opaque block.
// `include_wire`: if true, redstone wire counts as a direct signal emitter (used for mechanisms
//                 and opaque blocks powering mechanisms, NOT for wire-through-opaque-block).
