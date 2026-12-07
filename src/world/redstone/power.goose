// Redstone power queries, strong vs weak power conduction, wire connections, and support checks.
//
// Public invariants:
// - All power queries return bounded `[0..15]`; air-like blocks emit `0`.
// - `strong_only` enforces vanilla conduction rules (e.g., redstone blocks never emit strong power; torches emit
//   strong power only `DIR_UP`; levers/buttons only into their attached block; plates only `DIR_DOWN`).
namespace redstone;

import std;
import gameplay.blocks;
import world.chunk;
import world.world;
import world.redstone.types;

import world.redstone.power_wire;

fn in_dim_y_bounds(dim: i32, y: i32) -> bool {
    return y >= chunk::dim_min_y(dim) && y <= chunk::dim_max_y(dim);
}

fn clamp_power_u8(p: u8) -> u8 {
    return if p > 15 { 15 } else { p };
}

fn clamp_power_i32(p: i32) -> u8 {
    if p <= 0 { return 0; }
    if p >= 15 { return 15; }
    return p as u8;
}

fn emitted_power_in_dir_dim(
    w:            world::World&,
    dim:          i32,
    sx:           i32,
    sy:           i32,
    sz:           i32,
    to_dir:       u8,
    strong_only:  bool,
    include_wire: bool,
) -> u8 {
    if to_dir > DIR_DOWN || !in_dim_y_bounds(dim, sy) { return 0; }
    let id = world::get_block_dim(w, dim, sx, sy, sz);
    if blocks::is_air_like(id) { return 0; }

    if is_redstone_wire(id) {
        if !include_wire { return 0; }
        if wire_points_to(id, to_dir) {
            return clamp_power_u8(wire_power_of(id));
        }
        return 0;
    }

    if is_redstone_block_solid(id) {
        // Vanilla Java: Redstone Block provides weak power 15 in all 6 directions, never strong power.
        if strong_only { return 0; }
        return 15;
    }

    if is_redstone_torch(id) {
        if !get_prop_bool(id, "lit") { return 0; }
        let att = mounted_attach_dir(id);
        if to_dir == att { return 0; }
        if strong_only {
            return if to_dir == DIR_UP { 15 } else { 0 };
        }
        return 15;
    }

    if is_lever(id) || is_button(id) {
        if !get_prop_bool(id, "powered") { return 0; }
        if strong_only {
            return if to_dir == mounted_attach_dir(id) { 15 } else { 0 };
        }
        return 15;
    }

    if is_pressure_plate(id) {
        var p: u8 = 0;
        if get_prop_bool(id, "powered") {
            p = 15;
        } else {
            p = clamp_power_i32(get_prop_int(id, "power", 0));
        }
        if p == 0 { return 0; }
        if strong_only {
            return if to_dir == DIR_DOWN { p } else { 0 };
        }
        return p;
    }

    if is_repeater(id) {
        if !get_prop_bool(id, "powered") { return 0; }
        let out_dir = dir_opposite(get_facing(id));
        return if to_dir == out_dir { 15 } else { 0 };
    }

    if is_comparator(id) {
        let out_dir = dir_opposite(get_facing(id));
        if to_dir != out_dir { return 0; }
        let stored = get_comparator_output(dim, sx, sy, sz);
        if stored > 0 { return clamp_power_u8(stored); }
        return if get_prop_bool(id, "powered") { 15 } else { 0 };
    }

    if is_observer(id) {
        if !get_prop_bool(id, "powered") { return 0; }
        let out_dir = dir_opposite(get_facing(id));
        return if to_dir == out_dir { 15 } else { 0 };
    }

    if is_daylight_detector(id) || is_target_block(id) || is_sculk_sensor_wire_block(id) {
        if strong_only { return 0; }
        return clamp_power_i32(get_prop_int(id, "power", 0));
    }
    return 0;
}

fn emitted_power_in_dir(
    w:            world::World&,
    sx:           i32,
    sy:           i32,
    sz:           i32,
    to_dir:       u8,
    strong_only:  bool,
    include_wire: bool,
) -> u8 {
    return emitted_power_in_dir_dim(w, world::DIM_OVERWORLD, sx, sy, sz, to_dir, strong_only, include_wire);
}

// --- Transparent-Block Diode Helpers & Wire Target Strength (Vanilla Java 26.3) ----

// Returns true if redstone wire at (cx, cy, cz) can transmit signal UP in horizontal direction `dir`
// to a wire at (cx + dx, cy + 1, cz + dz). Transparent diode blocks (glass, top slab, glowstone)
// under the upper wire ALLOW upward transmission as long as (cx, cy + 1, cz) is not an opaque conductor.
fn wire_can_propagate_up_dim(w: world::World&, dim: i32, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    if dir > DIR_WEST || cy < chunk::dim_min_y(dim) || cy >= chunk::dim_max_y(dim) { return false; }
    let above = world::get_block_dim(w, dim, cx, cy + 1, cz);
    if is_opaque_conductor(above) { return false; }
    let nx = cx + dir_dx(dir);
    let nz = cz + dir_dz(dir);
    let nb = world::get_block_dim(w, dim, nx, cy, nz);
    if !has_sturdy_top_face(nb) { return false; }
    return is_redstone_wire(world::get_block_dim(w, dim, nx, cy + 1, nz));
}

fn wire_can_propagate_up(w: world::World&, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    return wire_can_propagate_up_dim(w, world::DIM_OVERWORLD, cx, cy, cz, dir);
}

// Returns true if redstone wire at (cx, cy, cz) can transmit signal DOWN in horizontal direction `dir`
// to a wire at (cx + dx, cy - 1, cz + dz). Vanilla Java 26.3 diode rule: downward transmission is
// BLOCKED when the block directly under (cx, cy, cz) is transparent (glass, top slab, glowstone).
fn wire_can_propagate_down_dim(w: world::World&, dim: i32, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    if dir > DIR_WEST || cy <= chunk::dim_min_y(dim) || cy > chunk::dim_max_y(dim) { return false; }
    let below_self = world::get_block_dim(w, dim, cx, cy - 1, cz);
    if !is_opaque_conductor(below_self) { return false; }
    let nx = cx + dir_dx(dir);
    let nz = cz + dir_dz(dir);
    if is_opaque_conductor(world::get_block_dim(w, dim, nx, cy, nz)) { return false; }
    return is_redstone_wire(world::get_block_dim(w, dim, nx, cy - 1, nz));
}

fn wire_can_propagate_down(w: world::World&, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    return wire_can_propagate_down_dim(w, world::DIM_OVERWORLD, cx, cy, cz, dir);
}

// Vanilla Java 26.3 RedStoneWireBlock.calculateTargetStrength(level, pos):
// Computes target dust power (0..15) at (x, y, z) from external non-wire sources and adjacent wires,
// enforcing 15->0 attenuation and transparent-block upward-only diode behavior (glass/top slab/glowstone).
fn calculate_wire_target_strength_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y > max_y { return 0; }

    var best = get_wire_external_power_dim(w, dim, x, y, z);
    if best >= 15 { return 15; }

    let above_opaque = y < max_y && is_opaque_conductor(world::get_block_dim(w, dim, x, y + 1, z));
    let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    var max_wire: u8 = 0;

    for d in hdirs {
        let nx = x + dir_dx(d);
        let nz = z + dir_dz(d);
        let nb = world::get_block_dim(w, dim, nx, y, nz);

        if is_redstone_wire(nb) {
            let p = clamp_power_u8(wire_power_of(nb));
            if p > max_wire { max_wire = p; }
        }

        if is_opaque_conductor(nb) {
            // Pull DOWN from upper wire sitting on an opaque conductor (if nothing opaque is above us).
            if !above_opaque && y < max_y {
                let nb_up = world::get_block_dim(w, dim, nx, y + 1, nz);
                if is_redstone_wire(nb_up) {
                    let p = clamp_power_u8(wire_power_of(nb_up));
                    if p > max_wire { max_wire = p; }
                }
            }
        } else if y > min_y {
            // Non-opaque neighbor (air, glass, top slab, glowstone):
            // NEVER pull down from (nx, y + 1, nz), only pull UP from (nx, y - 1, nz).
            let nb_dn = world::get_block_dim(w, dim, nx, y - 1, nz);
            if is_redstone_wire(nb_dn) {
                let p = clamp_power_u8(wire_power_of(nb_dn));
                if p > max_wire { max_wire = p; }
            }
        }
    }

    if max_wire > 0 {
        let attenuated: u8 = max_wire - 1;
        if attenuated > best { best = attenuated; }
    }
    return clamp_power_u8(best);
}

fn calculate_wire_target_strength(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return calculate_wire_target_strength_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Strong power entering block (x, y, z) from its 6 neighbors (excludes redstone wire).
fn get_strong_power_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y - 1 || y > max_y + 1 { return 0; }
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let ny = y + dir_dy(dir);
        if ny < min_y || ny > max_y { continue; }
        let nx = x + dir_dx(dir);
        let nz = z + dir_dz(dir);
        let p = emitted_power_in_dir_dim(w, dim, nx, ny, nz, dir_opposite(dir), true, false);
        if p >= 15 { return 15; }
        if p > best { best = p; }
    }
    return best;
}

fn get_strong_power_at(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return get_strong_power_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Direct power entering opaque block (x, y, z), including wire pointing into / sitting on it.
fn get_opaque_received_power_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y - 1 || y > max_y + 1 { return 0; }
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let ny = y + dir_dy(dir);
        if ny < min_y || ny > max_y { continue; }
        let nx = x + dir_dx(dir);
        let nz = z + dir_dz(dir);
        let p = emitted_power_in_dir_dim(w, dim, nx, ny, nz, dir_opposite(dir), true, true);
        if p >= 15 { return 15; }
        if p > best { best = p; }
    }
    return best;
}

fn get_opaque_received_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return get_opaque_received_power_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_strongly_powered_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return get_strong_power_at_dim(w, dim, x, y, z) > 0;
}

fn is_strongly_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_strongly_powered_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_weakly_powered_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return get_opaque_received_power_dim(w, dim, x, y, z) > 0;
}

fn is_weakly_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_weakly_powered_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Total power received by a redstone consumer/mechanism at (x, y, z) from its 6 neighbors.
// `exclude_dir` optionally skips one neighbor direction (e.g. DIR_NONE to check all 6, or
// piston facing direction so a piston is not powered through its front face).
// Note: allows `y == dim_max_y(dim) + 1` so quasi-connectivity queries at build height stay safe.
fn get_power_into_component_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, exclude_dir: u8) -> u8 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y - 1 || y > max_y + 1 { return 0; }
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        if dir == exclude_dir { continue; }
        let ny = y + dir_dy(dir);
        if ny < min_y || ny > max_y { continue; }
        let nx = x + dir_dx(dir);
        let nz = z + dir_dz(dir);
        let nb = world::get_block_dim(w, dim, nx, ny, nz);

        // Direct weak/strong emission from neighbor into (x, y, z)
        let direct = emitted_power_in_dir_dim(w, dim, nx, ny, nz, dir_opposite(dir), false, true);
        if direct >= 15 { return 15; }
        if direct > best { best = direct; }

        // Conducted power through an adjacent opaque conductor block (both strong & weak!)
        if is_opaque_conductor(nb) {
            let cond = get_opaque_received_power_dim(w, dim, nx, ny, nz);
            if cond >= 15 { return 15; }
            if cond > best { best = cond; }
        }
    }
    return best;
}

fn get_power_into_component(w: world::World&, x: i32, y: i32, z: i32, exclude_dir: u8) -> u8 {
    return get_power_into_component_dim(w, world::DIM_OVERWORLD, x, y, z, exclude_dir);
}

// External (non-wire) power received by a redstone wire at (x, y, z).
// Reads direct non-wire sources AND strongly-powered opaque neighbors (NEVER weakly-powered opaque blocks!).
fn get_wire_external_power_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y - 1 || y > max_y + 1 { return 0; }
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let ny = y + dir_dy(dir);
        if ny < min_y || ny > max_y { continue; }
        let nx = x + dir_dx(dir);
        let nz = z + dir_dz(dir);
        let nb = world::get_block_dim(w, dim, nx, ny, nz);

        let direct = emitted_power_in_dir_dim(w, dim, nx, ny, nz, dir_opposite(dir), false, false);
        if direct >= 15 { return 15; }
        if direct > best { best = direct; }

        if is_opaque_conductor(nb) {
            let strong = get_strong_power_at_dim(w, dim, nx, ny, nz);
            if strong >= 15 { return 15; }
            if strong > best { best = strong; }
        }
    }
    return best;
}

fn get_wire_external_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return get_wire_external_power_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Multi-source check: returns max power (0..15) received by (x, y, z) from any adjacent power source.
fn neighbor_source_power_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    return get_wire_external_power_dim(w, dim, x, y, z);
}

fn neighbor_source_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return neighbor_source_power_dim(w, world::DIM_OVERWORLD, x, y, z);
}
