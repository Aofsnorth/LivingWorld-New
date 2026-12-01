// Redstone power queries, strong vs weak power conduction, wire connections, and support checks.
namespace redstone;

import std;
import gameplay.blocks;
import world.world;
import world.redstone.types;

fn is_daylight_detector(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:daylight_detector";
}

fn is_target_block(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:target";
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
    if is_daylight_detector(id) || is_target_block(id) {
        return get_prop_int(id, "power", 0) > 0;
    }
    return false;
}

fn is_redstone_block(id: u16) -> bool {
    if id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "lever") || has_sub(name, "_button") || has_sub(name, "_door") ||
           has_sub(name, "trapdoor") || has_sub(name, "fence_gate") || has_sub(name, "repeater") ||
           has_sub(name, "comparator") || has_sub(name, "daylight_detector") || has_sub(name, "note_block") ||
           has_sub(name, "redstone_block") || has_sub(name, "redstone_wall_torch") ||
           has_sub(name, "redstone_torch") || has_sub(name, "pressure_plate") ||
           has_sub(name, "copper_bulb") || name == "minecraft:dispenser" ||
           name == "minecraft:dropper" || name == "minecraft:hopper" ||
           name == "minecraft:observer" || name == "minecraft:piston" ||
           name == "minecraft:sticky_piston" || name == "minecraft:target";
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
    for i in g_comparators.len {
        if g_comparators[i].dim == dim && g_comparators[i].x == x &&
           g_comparators[i].y == y && g_comparators[i].z == z {
            g_comparators[i].power = clamped;
            return;
        }
    }
    if g_comparators.len < 128 {
        g_comparators.push(ComparatorEntry { dim: dim, x: x, y: y, z: z, power: clamped });
    } else {
        g_comparators[0] = ComparatorEntry { dim: dim, x: x, y: y, z: z, power: clamped };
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
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        var face_val: u8[>..] = [];
        if get_prop_value(st, "face", face_val) {
            if face_val == "floor" { return DIR_DOWN; }
            if face_val == "ceiling" { return DIR_UP; }
            return dir_opposite(get_facing(id));
        }
        return DIR_DOWN;
    }
    return DIR_NONE;
}

// --- Support-block (canSurvive) checks (Vanilla Java 26.3) -------------------------

// Returns true if block `id` exposes a full sturdy top surface capable of supporting
// redstone wire, repeaters, and comparators (full blocks, glass, glowstone, top/double
// slabs, upside-down stairs; rejects air, fluids, bottom slabs, and bottom stairs).
fn has_sturdy_top_face(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) { return false; }
    if !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if has_sub(name, "slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        var tval: u8[>..] = [];
        if get_prop_value(st, "type", tval) {
            return tval == "top" || tval == "double";
        }
        return false;
    }
    if has_sub(name, "stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        var hval: u8[>..] = [];
        if get_prop_value(st, "half", hval) {
            return hval == "top";
        }
        return false;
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
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var val: u8[>..] = [];
    if !get_prop_value(st, dir_name(d), val) { return WIRE_NONE; }
    if val == "side" { return WIRE_SIDE; }
    if val == "up" { return WIRE_UP; }
    return WIRE_NONE;
}

// Returns true if redstone wire `id` directs power horizontally in direction `d`.
// A dot (all 4 horizontal sides == none) powers all 4 horizontal directions.
fn wire_points_to(id: u16, d: u8) -> bool {
    if d == DIR_DOWN { return true; }
    if d == DIR_UP || d == DIR_NONE { return false; }
    let cn = wire_side_prop(id, DIR_NORTH);
    let ce = wire_side_prop(id, DIR_EAST);
    let cs = wire_side_prop(id, DIR_SOUTH);
    let cw = wire_side_prop(id, DIR_WEST);
    if cn == WIRE_NONE && ce == WIRE_NONE && cs == WIRE_NONE && cw == WIRE_NONE {
        return true;
    }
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
    var name: u8[>..] = [];
    blocks::append_name(nb, name);
    return name == "minecraft:daylight_detector" || name == "minecraft:target" ||
           name == "minecraft:tripwire_hook" || name == "minecraft:trapped_chest" ||
           name == "minecraft:lectern" || name == "minecraft:lightning_rod";
}

// Computes vanilla directional connections (north, east, south, west) for wire at (x, y, z).
fn compute_wire_connections(w: world::World&, x: i32, y: i32, z: i32) -> u8, u8, u8, u8 {
    let above = world::get_block(w, x, y + 1, z);
    let above_opaque = is_opaque_conductor(above);
    let dirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    var conns: u8[4] = [WIRE_NONE; 4];

    for i in 4 {
        let d = dirs[i];
        let nx = x + dir_dx(d);
        let nz = z + dir_dz(d);
        let nb = world::get_block(w, nx, y, nz);
        let nb_up = world::get_block(w, nx, y + 1, nz);
        let nb_down = world::get_block(w, nx, y - 1, nz);

        if !above_opaque && is_redstone_wire(nb_up) && has_sturdy_top_face(nb) {
            conns[i] = WIRE_UP;
        } else if wire_connects_to_neighbor(nb, d) {
            conns[i] = WIRE_SIDE;
        } else if !is_opaque_conductor(nb) && is_redstone_wire(nb_down) {
            conns[i] = WIRE_SIDE;
        }
    }

    // Vanilla straight-line extension: if exactly one side connects, extend the opposite side.
    var connected_count: i32 = 0;
    for i in 4 {
        if conns[i] != WIRE_NONE { connected_count++; }
    }
    if connected_count == 1 {
        if conns[0] != WIRE_NONE { conns[2] = WIRE_SIDE; }
        else if conns[2] != WIRE_NONE { conns[0] = WIRE_SIDE; }
        else if conns[1] != WIRE_NONE { conns[3] = WIRE_SIDE; }
        else if conns[3] != WIRE_NONE { conns[1] = WIRE_SIDE; }
    }
    return conns[0], conns[1], conns[2], conns[3];
}

fn build_wire_state(n: u8, e: u8, s: u8, w_conn: u8, power: u8) -> u16, bool {
    let clamped: u8 = if power > 15 { 15 } else { power };
    var st: u8[>..] = [];
    format(
        st,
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
    let nid = blocks::id_by_state_str(st);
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
fn emitted_power_in_dir(
    w:            world::World&,
    sx:           i32,
    sy:           i32,
    sz:           i32,
    to_dir:       u8,
    strong_only:  bool,
    include_wire: bool,
) -> u8 {
    let id = world::get_block(w, sx, sy, sz);
    if blocks::is_air_like(id) { return 0; }

    if is_redstone_wire(id) {
        if !include_wire { return 0; }
        if wire_points_to(id, to_dir) {
            return wire_power_of(id);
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
            let pv = get_prop_int(id, "power", 0);
            if pv > 0 { p = if pv > 15 { 15 } else { pv as u8 }; }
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
        let stored = get_comparator_output(world::DIM_OVERWORLD, sx, sy, sz);
        if stored > 0 { return stored; }
        return if get_prop_bool(id, "powered") { 15 } else { 0 };
    }

    if is_observer(id) {
        if !get_prop_bool(id, "powered") { return 0; }
        let out_dir = dir_opposite(get_facing(id));
        return if to_dir == out_dir { 15 } else { 0 };
    }

    if is_daylight_detector(id) || is_target_block(id) {
        if strong_only { return 0; }
        let pv = get_prop_int(id, "power", 0);
        if pv <= 0 { return 0; }
        return if pv > 15 { 15 } else { pv as u8 };
    }
    return 0;
}

// --- Transparent-Block Diode Helpers & Wire Target Strength (Vanilla Java 26.3) ----

// Returns true if redstone wire at (cx, cy, cz) can transmit signal UP in horizontal direction `dir`
// to a wire at (cx + dx, cy + 1, cz + dz). Transparent diode blocks (glass, top slab, glowstone)
// under the upper wire ALLOW upward transmission as long as (cx, cy + 1, cz) is not an opaque conductor.
fn wire_can_propagate_up(w: world::World&, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    let above = world::get_block(w, cx, cy + 1, cz);
    if is_opaque_conductor(above) { return false; }
    let nx = cx + dir_dx(dir);
    let nz = cz + dir_dz(dir);
    let nb = world::get_block(w, nx, cy, nz);
    if !has_sturdy_top_face(nb) { return false; }
    return is_redstone_wire(world::get_block(w, nx, cy + 1, nz));
}

// Returns true if redstone wire at (cx, cy, cz) can transmit signal DOWN in horizontal direction `dir`
// to a wire at (cx + dx, cy - 1, cz + dz). Vanilla Java 26.3 diode rule: downward transmission is
// BLOCKED when the block directly under (cx, cy, cz) is transparent (glass, top slab, glowstone).
fn wire_can_propagate_down(w: world::World&, cx: i32, cy: i32, cz: i32, dir: u8) -> bool {
    let below_self = world::get_block(w, cx, cy - 1, cz);
    if !is_opaque_conductor(below_self) { return false; }
    let nx = cx + dir_dx(dir);
    let nz = cz + dir_dz(dir);
    if is_opaque_conductor(world::get_block(w, nx, cy, nz)) { return false; }
    return is_redstone_wire(world::get_block(w, nx, cy - 1, nz));
}

// Vanilla Java 26.3 RedStoneWireBlock.calculateTargetStrength(level, pos):
// Computes target dust power (0..15) at (x, y, z) from external non-wire sources and adjacent wires,
// enforcing 15->0 attenuation and transparent-block upward-only diode behavior (glass/top slab/glowstone).
fn calculate_wire_target_strength(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    var best = get_wire_external_power(w, x, y, z);
    if best == 15 { return 15; }

    let above_opaque = is_opaque_conductor(world::get_block(w, x, y + 1, z));
    let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    var max_wire: u8 = 0;

    for d in hdirs {
        let nx = x + dir_dx(d);
        let nz = z + dir_dz(d);
        let nb = world::get_block(w, nx, y, nz);

        if is_redstone_wire(nb) {
            let p = wire_power_of(nb);
            if p > max_wire { max_wire = p; }
        }

        if is_opaque_conductor(nb) {
            // Pull DOWN from upper wire sitting on an opaque conductor (if nothing opaque is above us).
            if !above_opaque {
                let nb_up = world::get_block(w, nx, y + 1, nz);
                if is_redstone_wire(nb_up) {
                    let p = wire_power_of(nb_up);
                    if p > max_wire { max_wire = p; }
                }
            }
        } else {
            // Non-opaque neighbor (air, glass, top slab, glowstone):
            // NEVER pull down from (nx, y + 1, nz), only pull UP from (nx, y - 1, nz).
            let nb_dn = world::get_block(w, nx, y - 1, nz);
            if is_redstone_wire(nb_dn) {
                let p = wire_power_of(nb_dn);
                if p > max_wire { max_wire = p; }
            }
        }
    }

    if max_wire > 0 {
        let attenuated: u8 = max_wire - 1;
        if attenuated > best { best = attenuated; }
    }
    return best;
}

// Strong power entering block (x, y, z) from its 6 neighbors (excludes redstone wire).
fn get_strong_power_at(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let nx = x + dir_dx(dir);
        let ny = y + dir_dy(dir);
        let nz = z + dir_dz(dir);
        let p = emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), true, false);
        if p > best { best = p; }
    }
    return best;
}

// Direct power entering opaque block (x, y, z), including wire pointing into / sitting on it.
fn get_opaque_received_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let nx = x + dir_dx(dir);
        let ny = y + dir_dy(dir);
        let nz = z + dir_dz(dir);
        let p = emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), true, true);
        if p > best { best = p; }
    }
    return best;
}

fn is_strongly_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return get_strong_power_at(w, x, y, z) > 0;
}

fn is_weakly_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return get_opaque_received_power(w, x, y, z) > 0;
}

// Total power received by a redstone consumer/mechanism at (x, y, z) from its 6 neighbors.
// `exclude_dir` optionally skips one neighbor direction (e.g. DIR_NONE to check all 6, or
// piston facing direction so a piston is not powered through its front face).
fn get_power_into_component(w: world::World&, x: i32, y: i32, z: i32, exclude_dir: u8) -> u8 {
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        if dir == exclude_dir { continue; }
        let nx = x + dir_dx(dir);
        let ny = y + dir_dy(dir);
        let nz = z + dir_dz(dir);
        let nb = world::get_block(w, nx, ny, nz);

        // Direct weak/strong emission from neighbor into (x, y, z)
        let direct = emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), false, true);
        if direct > best { best = direct; }

        // Conducted power through an adjacent opaque conductor block (both strong & weak!)
        if is_opaque_conductor(nb) {
            let cond = get_opaque_received_power(w, nx, ny, nz);
            if cond > best { best = cond; }
        }
    }
    return best;
}

// External (non-wire) power received by a redstone wire at (x, y, z).
// Reads direct non-wire sources AND strongly-powered opaque neighbors (NEVER weakly-powered opaque blocks!).
fn get_wire_external_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    var best: u8 = 0;
    for d in 6 {
        let dir = d as u8;
        let nx = x + dir_dx(dir);
        let ny = y + dir_dy(dir);
        let nz = z + dir_dz(dir);
        let nb = world::get_block(w, nx, ny, nz);

        let direct = emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), false, false);
        if direct > best { best = direct; }

        if is_opaque_conductor(nb) {
            let strong = get_strong_power_at(w, nx, ny, nz);
            if strong > best { best = strong; }
        }
    }
    return best;
}

// Multi-source check: returns max power (0..15) received by (x, y, z) from any adjacent power source.
fn neighbor_source_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return get_wire_external_power(w, x, y, z);
}
