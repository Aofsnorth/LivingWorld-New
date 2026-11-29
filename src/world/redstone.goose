// Vanilla 26.3 Redstone engine: wire signal propagation (0..15) & directional connections,
// strong vs weak power through opaque blocks, dust redirection, redstone torch inversion &
// burnout (8 toggles / 60 ticks), repeaters (2/4/6/8 tick delays & locking), comparators
// (compare/subtract & container fullness 0..15), observers (2-tick pulse), pistons & sticky
// pistons (12-block push limit & immovable blocks), pressure plates, buttons, levers, doors,
// trapdoors, fence gates, redstone lamps, and TNT ignition.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;

// Cardinal & vertical direction constants
const DIR_NORTH: u8 = 0; // ( 0,  0, -1)
const DIR_SOUTH: u8 = 1; // ( 0,  0,  1)
const DIR_EAST:  u8 = 2; // ( 1,  0,  0)
const DIR_WEST:  u8 = 3; // (-1,  0,  0)
const DIR_UP:    u8 = 4; // ( 0,  1,  0)
const DIR_DOWN:  u8 = 5; // ( 0, -1,  0)
const DIR_NONE:  u8 = 255;

// Wire side connection kinds
const WIRE_NONE: u8 = 0;
const WIRE_SIDE: u8 = 1;
const WIRE_UP:   u8 = 2;

// Torch burnout constants (vanilla Java 26.3: 8 toggles within 60 game ticks -> 160t cooldown)
const TORCH_BURNOUT_LIMIT:    u8  = 8;
const TORCH_BURNOUT_WINDOW:   i64 = 60;
const TORCH_BURNOUT_COOLDOWN: i64 = 160;

// Piston push limit (vanilla Java 26.3)
const PISTON_PUSH_LIMIT: i32 = 12;

struct SignalNode {
    x:     i32,
    y:     i32,
    z:     i32,
    power: u8,
}

struct ChangedBlock {
    x:     i32,
    y:     i32,
    z:     i32,
    state: u16,
}

struct WirePos {
    x:     i32,
    y:     i32,
    z:     i32,
    power: u8,
    n:     u8,
    e:     u8,
    s:     u8,
    w:     u8,
}

struct BlockPos {
    x: i32,
    y: i32,
    z: i32,
}

struct TorchBurnoutEntry {
    dim:          i32    = 0,
    x:            i32    = 0,
    y:            i32    = 0,
    z:            i32    = 0,
    count:        u8     = 0,
    burned_until: i64    = 0,
    ticks:        i64[8] = [0; 8],
}

struct ComparatorEntry {
    dim:   i32 = 0,
    x:     i32 = 0,
    y:     i32 = 0,
    z:     i32 = 0,
    power: u8  = 0,
}

var g_torch_burnout: TorchBurnoutEntry[..128] = [];
var g_comparators:   ComparatorEntry[..128]   = [];

// Clears module-level burnout and comparator analog state (useful between tests/world reloads).
fn reset_runtime_state() {
    g_torch_burnout.clear();
    g_comparators.clear();
}

// --- Direction helpers -------------------------------------------------------------

fn dir_dx(d: u8) -> i32 {
    if d == DIR_EAST { return 1; }
    if d == DIR_WEST { return -1; }
    return 0;
}

fn dir_dy(d: u8) -> i32 {
    if d == DIR_UP { return 1; }
    if d == DIR_DOWN { return -1; }
    return 0;
}

fn dir_dz(d: u8) -> i32 {
    if d == DIR_SOUTH { return 1; }
    if d == DIR_NORTH { return -1; }
    return 0;
}

fn dir_opposite(d: u8) -> u8 {
    return match d {
        0 => DIR_SOUTH,
        1 => DIR_NORTH,
        2 => DIR_WEST,
        3 => DIR_EAST,
        4 => DIR_DOWN,
        5 => DIR_UP,
        _ => DIR_NONE,
    };
}

fn dir_left(d: u8) -> u8 {
    return match d {
        0 => DIR_WEST,
        1 => DIR_EAST,
        2 => DIR_NORTH,
        3 => DIR_SOUTH,
        _ => DIR_NONE,
    };
}

fn dir_right(d: u8) -> u8 {
    return match d {
        0 => DIR_EAST,
        1 => DIR_WEST,
        2 => DIR_SOUTH,
        3 => DIR_NORTH,
        _ => DIR_NONE,
    };
}

fn dir_name(d: u8) -> const u8[:] {
    return match d {
        0 => "north",
        1 => "south",
        2 => "east",
        3 => "west",
        4 => "up",
        5 => "down",
        _ => "north",
    };
}

fn wire_conn_name(c: u8) -> const u8[:] {
    return match c {
        1 => "side",
        2 => "up",
        _ => "none",
    };
}

// --- String & blockstate helpers ---------------------------------------------------

fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn is_replaceable(id: u16) -> bool {
    return blocks::is_replaceable(id) || blocks::is_air_like(id);
}

fn get_prop_value(st: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var needle: u8[>..] = [];
    needle.append(key);
    needle.push('=');
    if st.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= st.len {
        if st[i..i + needle.len] == needle {
            if i == 0 || st[i - 1] == '[' || st[i - 1] == ',' {
                var end = i + needle.len;
                while end < st.len && st[end] != ',' && st[end] != ']' {
                    out.push(st[end]);
                    end++;
                }
                return true;
            }
        }
        i++;
    }
    return false;
}

fn get_prop_bool(id: u16, key: const u8[:]) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var val: u8[>..] = [];
    if !get_prop_value(st, key, val) { return false; }
    return val == "true";
}

fn get_prop_int(id: u16, key: const u8[:], default_val: i32) -> i32 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var val: u8[>..] = [];
    if !get_prop_value(st, key, val) || val.len == 0 { return default_val; }
    var acc: i32 = 0;
    for ch in val {
        if ch < '0' || ch > '9' { return default_val; }
        acc = acc * 10 + (ch - '0');
    }
    return acc;
}

fn get_facing(id: u16) -> u8 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var val: u8[>..] = [];
    if !get_prop_value(st, "facing", val) { return DIR_NONE; }
    if val == "north" { return DIR_NORTH; }
    if val == "south" { return DIR_SOUTH; }
    if val == "east" { return DIR_EAST; }
    if val == "west" { return DIR_WEST; }
    if val == "up" { return DIR_UP; }
    if val == "down" { return DIR_DOWN; }
    return DIR_NONE;
}

// Replace a single `key=old_val` substring inside a canonical blockstate string and resolve its ID.
fn swap_state_prop(id: u16, old_prop: const u8[:], new_prop: const u8[:]) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if st.len < old_prop.len { return id, false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + old_prop.len <= st.len {
        if st[i..i + old_prop.len] == old_prop {
            if i == 0 || st[i - 1] == '[' || st[i - 1] == ',' {
                let end = i + old_prop.len;
                if end == st.len || st[end] == ',' || st[end] == ']' {
                    pos = i;
                    break;
                }
            }
        }
        i++;
    }
    if pos < 0 { return id, false; }
    var next: u8[>..] = [];
    next.append(st[..pos]);
    next.append(new_prop);
    next.append(st[pos + old_prop.len..]);
    let nid = blocks::id_by_state_str(next);
    if nid >= 0 { return nid as u16, true; }
    return id, false;
}

fn set_prop_str(id: u16, key: const u8[:], new_val: const u8[:]) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var cur_val: u8[>..] = [];
    if !get_prop_value(st, key, cur_val) { return id, false; }
    if cur_val == new_val { return id, false; }
    var old_p: u8[>..] = [];
    format(old_p, key, "=", cur_val);
    var new_p: u8[>..] = [];
    format(new_p, key, "=", new_val);
    return swap_state_prop(id, old_p, new_p);
}

fn set_prop_int(id: u16, key: const u8[:], new_val: i32) -> u16, bool {
    var nv: u8[>..] = [];
    format(nv, new_val);
    return set_prop_str(id, key, nv);
}

fn set_bool_prop(id: u16, key: const u8[:], val: bool) -> u16, bool {
    return set_prop_str(id, key, if val { "true" } else { "false" });
}

fn toggle_bool_prop(id: u16, prop_key: const u8[:]) -> u16, bool {
    var t_str: u8[>..] = [];
    format(t_str, prop_key, "=true");
    var f_str: u8[>..] = [];
    format(f_str, prop_key, "=false");
    let s1, ok1 = swap_state_prop(id, f_str, t_str);
    if ok1 { return s1, true; }
    return swap_state_prop(id, t_str, f_str);
}

// --- Block classification helpers --------------------------------------------------

fn is_redstone_wire(id: u16) -> bool {
    if id == blocks::REDSTONE_WIRE { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:redstone_wire";
}

fn is_redstone_floor_torch(id: u16) -> bool {
    if id == blocks::REDSTONE_TORCH { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:redstone_torch";
}

fn is_redstone_wall_torch(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:redstone_wall_torch";
}

fn is_redstone_torch(id: u16) -> bool {
    return is_redstone_floor_torch(id) || is_redstone_wall_torch(id);
}

fn is_redstone_block_solid(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:redstone_block";
}

fn is_repeater(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:repeater";
}

fn is_comparator(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:comparator";
}

fn is_observer(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:observer";
}

fn is_piston_normal(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:piston";
}

fn is_sticky_piston(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:sticky_piston";
}

fn is_any_piston(id: u16) -> bool {
    return is_piston_normal(id) || is_sticky_piston(id);
}

fn is_piston_head(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:piston_head";
}

fn is_pressure_plate(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "pressure_plate");
}

fn is_button(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "_button");
}

fn is_lever(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:lever";
}

fn is_door(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "_door");
}

fn is_trapdoor(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "trapdoor");
}

fn is_fence_gate(id: u16) -> bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "fence_gate");
}

fn is_opaque_conductor(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) { return false; }
    if !blocks::is_redstone_solid(id) { return false; }
    if id == blocks::GLASS || id == blocks::GLOWSTONE || id == blocks::ICE || id == blocks::TNT {
        return false;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if has_sub(name, "glass") || has_sub(name, "leaves") || has_sub(name, "slab") ||
       has_sub(name, "stairs") || has_sub(name, "fence") || has_sub(name, "wall") ||
       has_sub(name, "piston") || name == "minecraft:observer" || name == "minecraft:redstone_block" {
        return false;
    }
    return true;
}

// Vanilla Java 26.3 immovable blocks for pistons & sticky pistons.
fn is_immovable_by_piston(id: u16) -> bool {
    if id == blocks::BEDROCK || id == blocks::OBSIDIAN || id == blocks::CHEST ||
       id == blocks::FURNACE || id == blocks::FURNACE_LIT {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:crying_obsidian" || name == "minecraft:respawn_anchor" ||
       name == "minecraft:reinforced_deepslate" || name == "minecraft:barrier" ||
       name == "minecraft:end_portal_frame" || name == "minecraft:end_portal" ||
       name == "minecraft:nether_portal" || name == "minecraft:end_gateway" ||
       name == "minecraft:command_block" || name == "minecraft:chain_command_block" ||
       name == "minecraft:repeating_command_block" || name == "minecraft:structure_block" ||
       name == "minecraft:jigsaw" || name == "minecraft:spawner" ||
       name == "minecraft:trial_spawner" || name == "minecraft:vault" ||
       name == "minecraft:beacon" || name == "minecraft:enchanting_table" ||
       name == "minecraft:ender_chest" || name == "minecraft:lodestone" ||
       name == "minecraft:piston_head" || name == "minecraft:moving_piston" ||
       name == "minecraft:trapped_chest" || name == "minecraft:barrel" ||
       name == "minecraft:blast_furnace" || name == "minecraft:smoker" ||
       name == "minecraft:hopper" || name == "minecraft:dispenser" ||
       name == "minecraft:dropper" || name == "minecraft:brewing_stand" ||
       name == "minecraft:jukebox" || name == "minecraft:lectern" {
        return true;
    }
    // Extended pistons cannot be pushed or pulled
    if (name == "minecraft:piston" || name == "minecraft:sticky_piston") && get_prop_bool(id, "extended") {
        return true;
    }
    return false;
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
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:daylight_detector" {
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

// Returns true if the block at (x, y - 1, z) provides a solid supporting surface.
fn has_solid_support_below_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let below = world::get_block_dim(w, dim, x, y - 1, z);
    if blocks::is_air_like(below) || blocks::is_fluid(below) { return false; }
    return blocks::is_solid(below);
}

fn has_solid_support_below(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return has_solid_support_below_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla Java 26.3 canSurvive() support check for redstone wire and repeaters.
fn can_survive_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    if is_redstone_wire(id) || is_repeater(id) {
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

        if !above_opaque && is_redstone_wire(nb_up) && blocks::is_solid(nb) {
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

    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:daylight_detector" {
        if strong_only { return 0; }
        let pv = get_prop_int(id, "power", 0);
        if pv <= 0 { return 0; }
        return if pv > 15 { 15 } else { pv as u8 };
    }
    return 0;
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

// --- Redstone Torch Inversion & Burnout (8 toggles in 60 ticks) --------------------

fn find_or_add_burnout(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_torch_burnout.len {
        if g_torch_burnout[i].dim == dim && g_torch_burnout[i].x == x &&
           g_torch_burnout[i].y == y && g_torch_burnout[i].z == z {
            return i;
        }
    }
    if g_torch_burnout.len < 128 {
        let idx = g_torch_burnout.len;
        g_torch_burnout.push(TorchBurnoutEntry { dim: dim, x: x, y: y, z: z });
        return idx;
    }
    g_torch_burnout[0] = TorchBurnoutEntry { dim: dim, x: x, y: y, z: z };
    return 0;
}

fn torch_burnout_remaining(w: world::World&, x: i32, y: i32, z: i32) -> i64 {
    for e in g_torch_burnout {
        if e.dim == world::DIM_OVERWORLD && e.x == x && e.y == y && e.z == z {
            if w.age < e.burned_until { return e.burned_until - w.age; }
            return 0;
        }
    }
    return 0;
}

fn is_torch_burned_out(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return torch_burnout_remaining(w, x, y, z) > 0;
}

// Records a torch toggle at `now_tick` and returns true if the torch just burned out (>= 8 toggles in 60 ticks).
fn record_torch_toggle(dim: i32, x: i32, y: i32, z: i32, now_tick: i64) -> bool {
    let idx = find_or_add_burnout(dim, x, y, z);
    // Prune timestamps older than 60 ticks
    var kept: i64[8] = [0; 8];
    var kc:   u8     = 0;
    for i in g_torch_burnout[idx].count as i64 {
        let t = g_torch_burnout[idx].ticks[i];
        if now_tick - t <= TORCH_BURNOUT_WINDOW {
            if kc < 8 {
                kept[kc] = t;
                kc++;
            }
        }
    }
    if kc < 8 {
        kept[kc] = now_tick;
        kc++;
    } else {
        // Shift left and append newest
        for i in 7 { kept[i] = kept[i + 1]; }
        kept[7] = now_tick;
    }
    g_torch_burnout[idx].ticks = kept;
    g_torch_burnout[idx].count = kc;
    if kc >= TORCH_BURNOUT_LIMIT {
        g_torch_burnout[idx].burned_until = now_tick + TORCH_BURNOUT_COOLDOWN;
        return true;
    }
    return false;
}

fn torch_should_be_unlit(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let att = mounted_attach_dir(id);
    if att == DIR_NONE { return false; }
    let ax = x + dir_dx(att);
    let ay = y + dir_dy(att);
    let az = z + dir_dz(att);
    let exclude = dir_opposite(att);
    // Attached block is powered iff any direct neighbor (other than the torch itself)
    // emits power into it (never conducts through a second opaque block).
    for d in 6 {
        let dir = d as u8;
        if dir == exclude { continue; }
        let nx = ax + dir_dx(dir);
        let ny = ay + dir_dy(dir);
        let nz = az + dir_dz(dir);
        if emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), false, true) > 0 {
            return true;
        }
    }
    return false;
}

fn schedule_torch_check(w: world::World&, x: i32, y: i32, z: i32) {
    let id = world::get_block(w, x, y, z);
    if !is_redstone_torch(id) { return; }
    let cur_lit = get_prop_bool(id, "lit");
    let want_unlit = torch_should_be_unlit(w, x, y, z, id);
    if cur_lit == want_unlit {
        let rem = torch_burnout_remaining(w, x, y, z);
        if !cur_lit && rem > 0 {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, rem, world::TICK_KIND_REDSTONE, 0);
        } else {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
        }
    }
}

fn tick_torch(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_redstone_torch(cur) { return false; }
    let cur_lit = get_prop_bool(cur, "lit");
    let want_unlit = torch_should_be_unlit(w, x, y, z, cur);

    if cur_lit && want_unlit {
        let next, ok = set_bool_prop(cur, "lit", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let burned = record_torch_toggle(dim, x, y, z, w.age);
            if burned {
                world::schedule_tick(w, dim, x, y, z, TORCH_BURNOUT_COOLDOWN, world::TICK_KIND_REDSTONE, 0);
            }
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
            }
            return true;
        }
    } else if !cur_lit && !want_unlit {
        let rem = torch_burnout_remaining(w, x, y, z);
        if rem > 0 {
            world::schedule_tick(w, dim, x, y, z, rem, world::TICK_KIND_REDSTONE, 0);
            return false;
        }
        let next, ok = set_bool_prop(cur, "lit", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
            }
            return true;
        }
    }
    return false;
}

// --- Repeater Delays (2/4/6/8 ticks) & Locking -------------------------------------

// Returns true if a powered repeater or comparator points into the side of this repeater.
fn repeater_is_locked(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block(w, sx, y, sz);
        if is_repeater(sb) || is_comparator(sb) {
            // Side diode outputs into (x,y,z) iff its output dir == dir_opposite(s), i.e., its facing == s
            if get_facing(sb) == s && get_prop_bool(sb, "powered") {
                return true;
            }
        }
    }
    return false;
}

// Reads back-input signal (0..15) for a repeater or comparator facing `f` (back is in direction `f`).
fn diode_back_input_power(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    let back = world::get_block(w, bx, y, bz);
    let direct = emitted_power_in_dir(w, bx, y, bz, dir_opposite(f), false, true);
    if direct > 0 { return direct; }
    if is_opaque_conductor(back) {
        return get_opaque_received_power(w, bx, y, bz);
    }
    return 0;
}

fn update_repeater_state(w: world::World&, x: i32, y: i32, z: i32, changed: ChangedBlock[>..]&) -> bool {
    var cur = world::get_block(w, x, y, z);
    if !is_repeater(cur) { return false; }

    if !can_survive(w, x, y, z, cur) {
        world::set_block(w, x, y, z, blocks::AIR);
        changed.push(ChangedBlock { x: x, y: y, z: z, state: blocks::AIR });
        return true;
    }

    let now_locked = repeater_is_locked(w, x, y, z, cur);
    let was_locked = get_prop_bool(cur, "locked");
    if now_locked != was_locked {
        let lnext, lok = set_bool_prop(cur, "locked", now_locked);
        if lok {
            world::set_block(w, x, y, z, lnext);
            changed.push(ChangedBlock { x: x, y: y, z: z, state: lnext });
            cur = lnext;
        }
    }
    if now_locked { return false; }

    let cur_powered = get_prop_bool(cur, "powered");
    let want_powered = diode_back_input_power(w, x, y, z, get_facing(cur)) > 0;
    if cur_powered != want_powered {
        let delay_setting = get_prop_int(cur, "delay", 1);
        let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
        let delay_ticks: i64 = (delay_clamped as i64) * 2;
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, 0);
    }
    return false;
}

fn tick_repeater(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_repeater(cur) { return false; }
    if !can_survive_dim(w, dim, x, y, z, cur) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        if dim == world::DIM_OVERWORLD {
            let out_dir = dir_opposite(get_facing(cur));
            let _ = propagate_from(w, x, y, z);
            let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
        }
        return true;
    }
    if repeater_is_locked(w, x, y, z, cur) { return false; }

    let cur_powered = get_prop_bool(cur, "powered");
    let f = get_facing(cur);
    let want_powered = diode_back_input_power(w, x, y, z, f) > 0;
    let delay_setting = get_prop_int(cur, "delay", 1);
    let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
    let delay_ticks: i64 = (delay_clamped as i64) * 2;

    if cur_powered && !want_powered {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let out_dir = dir_opposite(f);
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
            }
            return true;
        }
    } else if !cur_powered {
        // Vanilla repeater pulses ON even if a short input pulse already ended, then schedules OFF
        let next, ok = set_bool_prop(cur, "powered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if !want_powered {
                world::schedule_tick(w, dim, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, 0);
            }
            if dim == world::DIM_OVERWORLD {
                let out_dir = dir_opposite(f);
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
            }
            return true;
        }
    }
    return false;
}

// --- Comparator: Compare/Subtract Modes & Container Fullness (0..15) ---------------

// Reads comparator analog signal (0..15) from blockstate-only containers (composter, cauldron,
// cake, beehive, respawn anchor, end portal frame, jukebox).
fn comparator_blockstate_signal(id: u16) -> u8 {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:composter" {
        let lvl = get_prop_int(id, "level", 0);
        return if lvl < 0 { 0 } else if lvl > 8 { 8 } else { lvl as u8 };
    }
    if name == "minecraft:water_cauldron" || name == "minecraft:powder_snow_cauldron" {
        let lvl = get_prop_int(id, "level", 0);
        return if lvl < 0 { 0 } else if lvl > 3 { 3 } else { lvl as u8 };
    }
    if name == "minecraft:lava_cauldron" { return 3; }
    if name == "minecraft:cake" {
        let bites = get_prop_int(id, "bites", 0);
        let rem = 7 - bites;
        return if rem <= 0 { 0 } else { (rem * 2) as u8 };
    }
    if name == "minecraft:beehive" || name == "minecraft:bee_nest" {
        let honey = get_prop_int(id, "honey_level", 0);
        return if honey < 0 { 0 } else if honey > 5 { 5 } else { honey as u8 };
    }
    if name == "minecraft:respawn_anchor" {
        let ch = get_prop_int(id, "charges", 0);
        return match ch {
            1 => 3,
            2 => 7,
            3 => 11,
            4 => 15,
            _ => 0,
        };
    }
    if name == "minecraft:end_portal_frame" {
        return if get_prop_bool(id, "eye") { 15 } else { 0 };
    }
    if name == "minecraft:jukebox" {
        return if get_prop_bool(id, "has_record") { 15 } else { 0 };
    }
    return 0;
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor((sum(count / max_stack) / total_slots) * 14) + 1  (1..15).
fn comparator_container_signal(cstore: container::Store&, w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    let cid = container::find_chest(cstore, x, y, z);
    if cid >= 0 {
        let partner = container::find_adjacent_chest(cstore, x, y, z);
        var sum: f64 = 0.0;
        var has_any = false;
        let total_slots: f64 = if partner >= 0 { 54.0 } else { 27.0 };
        for s in 27 {
            let st = cstore.chests[cid].slots[s];
            if !item::is_empty(st) {
                has_any = true;
                let max_s = item::props(st.item_id).max_stack;
                let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                sum += st.count / denom;
            }
        }
        if partner >= 0 {
            for s in 27 {
                let st = cstore.chests[partner].slots[s];
                if !item::is_empty(st) {
                    has_any = true;
                    let max_s = item::props(st.item_id).max_stack;
                    let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                    sum += st.count / denom;
                }
            }
        }
        if !has_any { return 0; }
        let sig = ((sum / total_slots) * 14.0) as i32 + 1;
        return if sig > 15 { 15 } else { sig as u8 };
    }

    let fid = container::find_furnace(cstore, x, y, z);
    if fid >= 0 {
        var sum: f64 = 0.0;
        var has_any = false;
        let slots: item::ItemStack[3] = [
            cstore.furnaces[fid].input,
            cstore.furnaces[fid].fuel,
            cstore.furnaces[fid].output,
        ];
        for st in slots {
            if !item::is_empty(st) {
                has_any = true;
                let max_s = item::props(st.item_id).max_stack;
                let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                sum += st.count / denom;
            }
        }
        if !has_any { return 0; }
        let sig = ((sum / 3.0) * 14.0) as i32 + 1;
        return if sig > 15 { 15 } else { sig as u8 };
    }

    let blk = world::get_block(w, x, y, z);
    return comparator_blockstate_signal(blk);
}

fn comparator_side_input(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    var best: u8 = 0;
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block(w, sx, y, sz);
        var p: u8 = 0;
        if is_redstone_wire(sb) {
            p = wire_power_of(sb);
        } else if is_redstone_block_solid(sb) {
            p = 15;
        } else if is_repeater(sb) && get_facing(sb) == s && get_prop_bool(sb, "powered") {
            p = 15;
        } else if is_comparator(sb) && get_facing(sb) == s {
            p = get_comparator_output(world::DIM_OVERWORLD, sx, y, sz);
            if p == 0 && get_prop_bool(sb, "powered") { p = 15; }
        }
        if p > best { best = p; }
    }
    return best;
}

fn compute_comparator_output(w: world::World&, x: i32, y: i32, z: i32, id: u16, container_rear: i32) -> u8 {
    let f = get_facing(id);
    var rear = diode_back_input_power(w, x, y, z, f);
    if container_rear >= 0 {
        let cr: u8 = if container_rear > 15 { 15 } else { container_rear as u8 };
        if cr > rear { rear = cr; }
    } else {
        let bx = x + dir_dx(f);
        let bz = z + dir_dz(f);
        let back = world::get_block(w, bx, y, bz);
        let bs = comparator_blockstate_signal(back);
        if bs > rear { rear = bs; }
        // Vanilla: comparator also reads a container through 1 opaque block behind it
        if is_opaque_conductor(back) && rear < 15 {
            let b2 = world::get_block(w, bx + dir_dx(f), y, bz + dir_dz(f));
            let bs2 = comparator_blockstate_signal(b2);
            if bs2 > rear { rear = bs2; }
        }
    }

    let side = comparator_side_input(w, x, y, z, f);
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var mode_val: u8[>..] = [];
    let is_sub = get_prop_value(st, "mode", mode_val) && mode_val == "subtract";

    if is_sub {
        return if rear > side { rear - side } else { 0 };
    }
    if rear == 0 { return 0; }
    return if rear >= side { rear } else { 0 };
}

fn schedule_comparator_check(w: world::World&, x: i32, y: i32, z: i32) {
    let cur = world::get_block(w, x, y, z);
    if !is_comparator(cur) { return; }
    let want_out = compute_comparator_output(w, x, y, z, cur, -1);
    let cur_out = get_comparator_output(world::DIM_OVERWORLD, x, y, z);
    let cur_powered = get_prop_bool(cur, "powered");
    if want_out != cur_out || (want_out > 0) != cur_powered {
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
    }
}

fn tick_comparator(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_comparator(cur) { return false; }
    let want_out = compute_comparator_output(w, x, y, z, cur, -1);
    let cur_out = get_comparator_output(dim, x, y, z);
    let want_powered = want_out > 0;
    let cur_powered = get_prop_bool(cur, "powered");

    if want_out == cur_out && want_powered == cur_powered { return false; }

    set_comparator_output(dim, x, y, z, want_out);
    if want_powered != cur_powered {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
        }
    }
    if dim == world::DIM_OVERWORLD {
        let out_dir = dir_opposite(get_facing(cur));
        let _ = propagate_from(w, x, y, z);
        let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    }
    return true;
}

// Evaluates comparator at (x, y, z) using `container::Store` (supports chests, double chests,
// furnaces, and reading through 1 opaque block), updating its analog output and propagating.
fn update_comparator_with_containers(
    w:      world::World&,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
) -> u8 {
    let cur = world::get_block(w, x, y, z);
    if !is_comparator(cur) { return 0; }
    let f = get_facing(cur);
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    var csig = comparator_container_signal(cstore, w, bx, y, bz);
    let back = world::get_block(w, bx, y, bz);
    if csig == 0 && is_opaque_conductor(back) {
        csig = comparator_container_signal(cstore, w, bx + dir_dx(f), y, bz + dir_dz(f));
    }
    let out_p = compute_comparator_output(w, x, y, z, cur, csig);
    set_comparator_output(world::DIM_OVERWORLD, x, y, z, out_p);
    let want_powered = out_p > 0;
    if want_powered != get_prop_bool(cur, "powered") {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok { world::set_block(w, x, y, z, next); }
    }
    let out_dir = dir_opposite(f);
    let _ = propagate_from(w, x, y, z);
    let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    return out_p;
}

// --- Observer: 2-Tick 15-Power Pulse on Facing Block State Change ------------------

// Notifies any adjacent observer whose face looks at (bx, by, bz) to emit a 2-tick pulse.
fn notify_observers(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    var triggered: i32 = 0;
    for d in 6 {
        let dir = d as u8;
        let ox = bx + dir_dx(dir);
        let oy = by + dir_dy(dir);
        let oz = bz + dir_dz(dir);
        let ob = world::get_block(w, ox, oy, oz);
        if is_observer(ob) {
            // Observer at (ox,oy,oz) watches (bx,by,bz) iff observer's facing == dir_opposite(dir)
            if get_facing(ob) == dir_opposite(dir) && !get_prop_bool(ob, "powered") {
                world::schedule_tick(w, world::DIM_OVERWORLD, ox, oy, oz, 2, world::TICK_KIND_REDSTONE, 0);
                triggered++;
            }
        }
    }
    return triggered;
}

// Entry point when a block at (bx, by, bz) changes state: alerts facing observers and updates redstone.
fn on_block_changed(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    let obs = notify_observers(w, bx, by, bz);
    let _ = propagate_from(w, bx, by, bz);
    return obs;
}

fn tick_observer(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_observer(cur) { return false; }
    let cur_powered = get_prop_bool(cur, "powered");
    let out_dir = dir_opposite(get_facing(cur));
    if !cur_powered {
        let next, ok = set_bool_prop(cur, "powered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            world::schedule_tick(w, dim, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y + dir_dy(out_dir), z + dir_dz(out_dir));
            }
            return true;
        }
    } else {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y + dir_dy(out_dir), z + dir_dz(out_dir));
            }
            return true;
        }
    }
    return false;
}

// --- Pistons & Sticky Pistons (12-block push limit & immovable blocks) -------------

fn build_piston_head_state(f: u8, sticky: bool) -> u16, bool {
    var st: u8[>..] = [];
    format(
        st,
        "minecraft:piston_head[facing=",
        dir_name(f),
        ",short=false,type=",
        if sticky { "sticky" } else { "normal" },
        "]",
    );
    let nid = blocks::id_by_state_str(st);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
}

// Attempts to extend piston/sticky_piston at (px, py, pz). Enforces 12-block push limit
// and immovable blocks (bedrock, obsidian, crying obsidian, extended pistons, etc.).
fn try_extend_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) || get_prop_bool(cur, "extended") { return false; }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    // Scan push chain up to PISTON_PUSH_LIMIT (12) blocks
    var chain: u16[12] = [blocks::AIR; 12];
    var count: i32     = 0;
    while true {
        let tx = px + dx * (count + 1);
        let ty = py + dy * (count + 1);
        let tz = pz + dz * (count + 1);
        let blk = world::get_block(w, tx, ty, tz);
        if is_replaceable(blk) { break; }
        if is_immovable_by_piston(blk) { return false; }
        if count >= PISTON_PUSH_LIMIT { return false; }
        chain[count] = blk;
        count++;
    }

    // Shift blocks from farthest to nearest
    var i = count - 1;
    while i >= 0 {
        let dest_x = px + dx * (i + 2);
        let dest_y = py + dy * (i + 2);
        let dest_z = pz + dz * (i + 2);
        world::set_block(w, dest_x, dest_y, dest_z, chain[i]);
        changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: chain[i] });
        i--;
    }

    // Place piston head at (px + dx, py + dy, pz + dz)
    let head_id, hok = build_piston_head_state(f, sticky);
    if hok {
        world::set_block(w, px + dx, py + dy, pz + dz, head_id);
        changed.push(ChangedBlock { x: px + dx, y: py + dy, z: pz + dz, state: head_id });
    }

    // Mark piston base extended=true
    let ext_id, eok = set_bool_prop(cur, "extended", true);
    if eok {
        world::set_block(w, px, py, pz, ext_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ext_id });
    }
    let _ = notify_observers(w, px + dx, py + dy, pz + dz);
    return true;
}

// Retracts an extended piston/sticky_piston at (px, py, pz). Sticky piston pulls 1 movable block.
fn try_retract_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) || !get_prop_bool(cur, "extended") { return false; }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    let hx = px + dx;
    let hy = py + dy;
    let hz = pz + dz;
    if is_piston_head(world::get_block(w, hx, hy, hz)) {
        world::set_block(w, hx, hy, hz, blocks::AIR);
        changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
    }

    if sticky {
        let pull_x = px + dx * 2;
        let pull_y = py + dy * 2;
        let pull_z = pz + dz * 2;
        let pull_blk = world::get_block(w, pull_x, pull_y, pull_z);
        if !is_replaceable(pull_blk) && !is_immovable_by_piston(pull_blk) {
            world::set_block(w, hx, hy, hz, pull_blk);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: pull_blk });
            world::set_block(w, pull_x, pull_y, pull_z, blocks::AIR);
            changed.push(ChangedBlock { x: pull_x, y: pull_y, z: pull_z, state: blocks::AIR });
            let _ = notify_observers(w, pull_x, pull_y, pull_z);
        }
    }

    let ret_id, rok = set_bool_prop(cur, "extended", false);
    if rok {
        world::set_block(w, px, py, pz, ret_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
    }
    let _ = notify_observers(w, hx, hy, hz);
    return true;
}

fn update_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) { return; }
    let f = get_facing(cur);
    let powered = get_power_into_component(w, px, py, pz, f) > 0;
    let extended = get_prop_bool(cur, "extended");
    if powered && !extended {
        let _ = try_extend_piston(w, px, py, pz, changed);
    } else if !powered && extended {
        let _ = try_retract_piston(w, px, py, pz, changed);
    }
}

// --- Pressure Plates ---------------------------------------------------------------

// Activates or updates a pressure plate at (x, y, z) given overlapping entity count.
// - Stone / polished blackstone plates react only to players/mobs (`is_mob_or_player`).
// - Wooden plates react to all entities (including dropped items).
// - Light weighted (gold) plate emits power = clamp(entity_count, 0, 15).
// - Heavy weighted (iron) plate emits power = ceil(entity_count / 10) clamped to 0..15.
fn step_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_pressure_plate(cur) { return false; }

    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if name == "minecraft:light_weighted_pressure_plate" {
        let target_p = if entity_count <= 0 { 0 } else if entity_count > 15 { 15 } else { entity_count };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }

    if name == "minecraft:heavy_weighted_pressure_plate" {
        var target_p: i32 = 0;
        if entity_count > 0 {
            target_p = (entity_count + 9) / 10;
            if target_p > 15 { target_p = 15; }
        }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }

    let stone_only = name == "minecraft:stone_pressure_plate" || name == "minecraft:polished_blackstone_pressure_plate";
    let active = entity_count > 0 && (!stone_only || is_mob_or_player);
    let next, ok = set_bool_prop(cur, "powered", active);
    if ok {
        world::set_block(w, x, y, z, next);
        if active {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 20, world::TICK_KIND_REDSTONE, 0);
        }
        let _ = propagate_from(w, x, y, z);
        return true;
    }
    return false;
}

// --- Player Right-Click Interaction ------------------------------------------------

// Player right-click interaction on redstone/interactive blocks (levers, buttons, doors,
// trapdoors, fence gates, repeaters, comparators, daylight detectors, note blocks).
// Returns true if the block state changed.
fn interact_block(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if blocks::is_air_like(cur) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if has_sub(name, "lever") {
        let next, ok = toggle_bool_prop(cur, "powered");
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_button") {
        let next, ok = swap_state_prop(cur, "powered=false", "powered=true");
        if ok {
            let is_stone = has_sub(name, "stone_button") || has_sub(name, "blackstone_button");
            let pulse_ticks: i64 = if is_stone { 20 } else { 30 };
            world::set_block(w, x, y, z, next);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, pulse_ticks, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_door") && !has_sub(name, "iron_door") {
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            // Sync the other half of a 2-block door
            var st: u8[>..] = [];
            blocks::append_canonical_state(cur, st);
            let other_y = if has_sub(st, "half=lower") { y + 1 } else { y - 1 };
            let other = world::get_block(w, x, other_y, z);
            let onext, ook = toggle_bool_prop(other, "open");
            if ook { world::set_block(w, x, other_y, z, onext); }
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "trapdoor") || has_sub(name, "fence_gate") {
        if has_sub(name, "iron_trapdoor") { return false; }
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "repeater") {
        if !can_survive(w, x, y, z, cur) {
            world::set_block(w, x, y, z, blocks::AIR);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        let s1, ok1 = swap_state_prop(cur, "delay=1", "delay=2");
        if ok1 { world::set_block(w, x, y, z, s1); let _ = notify_observers(w, x, y, z); return true; }
        let s2, ok2 = swap_state_prop(cur, "delay=2", "delay=3");
        if ok2 { world::set_block(w, x, y, z, s2); let _ = notify_observers(w, x, y, z); return true; }
        let s3, ok3 = swap_state_prop(cur, "delay=3", "delay=4");
        if ok3 { world::set_block(w, x, y, z, s3); let _ = notify_observers(w, x, y, z); return true; }
        let s4, ok4 = swap_state_prop(cur, "delay=4", "delay=1");
        if ok4 { world::set_block(w, x, y, z, s4); let _ = notify_observers(w, x, y, z); return true; }
        return false;
    }
    if has_sub(name, "comparator") {
        let s1, ok1 = swap_state_prop(cur, "mode=compare", "mode=subtract");
        if ok1 {
            world::set_block(w, x, y, z, s1);
            schedule_comparator_check(w, x, y, z);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        let s2, ok2 = swap_state_prop(cur, "mode=subtract", "mode=compare");
        if ok2 {
            world::set_block(w, x, y, z, s2);
            schedule_comparator_check(w, x, y, z);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "daylight_detector") {
        let next, ok = toggle_bool_prop(cur, "inverted");
        if ok { world::set_block(w, x, y, z, next); return true; }
        return false;
    }
    if has_sub(name, "note_block") {
        for n in 25 {
            var cur_p: u8[>..] = [];
            format(cur_p, "note=", n);
            var nxt_p: u8[>..] = [];
            format(nxt_p, "note=", (n + 1) % 25);
            let next, ok = swap_state_prop(cur, cur_p, nxt_p);
            if ok { world::set_block(w, x, y, z, next); return true; }
        }
        return false;
    }
    return false;
}

// --- Multi-Source Propagation Engine -----------------------------------------------

fn push_unique_pos(list: BlockPos[>..]&, x: i32, y: i32, z: i32) {
    for p in list {
        if p.x == x && p.y == y && p.z == z { return; }
    }
    list.push(BlockPos { x: x, y: y, z: z });
}

fn find_wire_idx(wires: WirePos[>..]&, x: i32, y: i32, z: i32) -> i64 {
    for i in wires.len {
        if wires[i].x == x && wires[i].y == y && wires[i].z == z { return i; }
    }
    return -1;
}

// Discovers all redstone wires connected to (wx, wy, wz) including step-up and step-down 1 block.
fn collect_wire_component(w: world::World&, seed_x: i32, seed_y: i32, seed_z: i32, wires: WirePos[>..]&) {
    if find_wire_idx(wires, seed_x, seed_y, seed_z) >= 0 { return; }
    if !is_redstone_wire(world::get_block(w, seed_x, seed_y, seed_z)) { return; }

    var head = wires.len;
    let cn0, ce0, cs0, cw0 = compute_wire_connections(w, seed_x, seed_y, seed_z);
    wires.push(WirePos { x: seed_x, y: seed_y, z: seed_z, power: 0, n: cn0, e: ce0, s: cs0, w: cw0 });

    let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    while head < wires.len && wires.len < 256 {
        let cur = wires[head];
        head++;
        let above_opaque = is_opaque_conductor(world::get_block(w, cur.x, cur.y + 1, cur.z));
        for d in hdirs {
            let nx = cur.x + dir_dx(d);
            let nz = cur.z + dir_dz(d);
            let nb = world::get_block(w, nx, cur.y, nz);

            // Same-level wire
            if is_redstone_wire(nb) && find_wire_idx(wires, nx, cur.y, nz) < 0 {
                let cn, ce, cs, cw = compute_wire_connections(w, nx, cur.y, nz);
                wires.push(WirePos { x: nx, y: cur.y, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
            }
            // Step-up wire (blocked if block above cur is opaque)
            if !above_opaque {
                let nb_up = world::get_block(w, nx, cur.y + 1, nz);
                if is_redstone_wire(nb_up) && find_wire_idx(wires, nx, cur.y + 1, nz) < 0 {
                    let cn, ce, cs, cw = compute_wire_connections(w, nx, cur.y + 1, nz);
                    wires.push(WirePos { x: nx, y: cur.y + 1, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
                }
            }
            // Step-down wire (blocked if block at (nx, cur.y, nz) is opaque)
            if !is_opaque_conductor(nb) {
                let nb_dn = world::get_block(w, nx, cur.y - 1, nz);
                if is_redstone_wire(nb_dn) && find_wire_idx(wires, nx, cur.y - 1, nz) < 0 {
                    let cn, ce, cs, cw = compute_wire_connections(w, nx, cur.y - 1, nz);
                    wires.push(WirePos { x: nx, y: cur.y - 1, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
                }
            }
        }
    }
}

fn collect_affected_around(w: world::World&, cx: i32, cy: i32, cz: i32, targets: BlockPos[>..]&) {
    push_unique_pos(targets, cx, cy, cz);
    for d in 6 {
        let dir = d as u8;
        let nx = cx + dir_dx(dir);
        let ny = cy + dir_dy(dir);
        let nz = cz + dir_dz(dir);
        push_unique_pos(targets, nx, ny, nz);
        let nb = world::get_block(w, nx, ny, nz);
        // Also check mechanisms touching an adjacent opaque conductor block
        if is_opaque_conductor(nb) {
            for d2 in 6 {
                let dir2 = d2 as u8;
                push_unique_pos(targets, nx + dir_dx(dir2), ny + dir_dy(dir2), nz + dir_dz(dir2));
            }
        }
    }
}

// Propagates redstone power (0..15) from (sx, sy, sz), updating wire power & directional
// connections, lamps, doors/trapdoors/fence gates, TNT hits, torches, repeaters, comparators,
// and pistons/sticky pistons.
fn propagate_collect(
    w:        world::World&,
    sx:       i32,
    sy:       i32,
    sz:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    var seeds: BlockPos[>..] = [];
    seeds.push(BlockPos { x: sx, y: sy, z: sz });
    var seed_idx:      i64 = 0;
    var lamps_updated: i32 = 0;

    while seed_idx < seeds.len && seed_idx < 64 {
        let cur_sx = seeds[seed_idx].x;
        let cur_sy = seeds[seed_idx].y;
        let cur_sz = seeds[seed_idx].z;
        seed_idx++;

        // Phase 1: Discover all connected wire components touching (cur_sx, cur_sy, cur_sz) or its conducted blocks
        var raw_wires: WirePos[>..] = [];
        collect_wire_component(w, cur_sx, cur_sy, cur_sz, raw_wires);
        for d in 6 {
            let dir = d as u8;
            let nx = cur_sx + dir_dx(dir);
            let ny = cur_sy + dir_dy(dir);
            let nz = cur_sz + dir_dz(dir);
            collect_wire_component(w, nx, ny, nz, raw_wires);
            for d2 in 6 {
                let dir2 = d2 as u8;
                collect_wire_component(w, nx + dir_dx(dir2), ny + dir_dy(dir2), nz + dir_dz(dir2), raw_wires);
            }
        }

        // Phase 1b: Enforce canSurvive() on discovered wires — break unsupported wires to air
        // before computing connections and propagating signal.
        var broken_wires: BlockPos[>..] = [];
        var wires:        WirePos[>..]  = [];
        for wp in raw_wires {
            let cur = world::get_block(w, wp.x, wp.y, wp.z);
            if !can_survive(w, wp.x, wp.y, wp.z, cur) {
                world::set_block(w, wp.x, wp.y, wp.z, blocks::AIR);
                changed.push(ChangedBlock { x: wp.x, y: wp.y, z: wp.z, state: blocks::AIR });
                push_unique_pos(broken_wires, wp.x, wp.y, wp.z);
            } else {
                wires.push(wp);
            }
        }
        if broken_wires.len > 0 {
            for i in wires.len {
                let cn, ce, cs, cw = compute_wire_connections(w, wires[i].x, wires[i].y, wires[i].z);
                wires[i].n = cn;
                wires[i].e = ce;
                wires[i].s = cs;
                wires[i].w = cw;
            }
        }

        // Phase 2: Multi-source relaxation across wire component (0..15)
        for i in wires.len {
            wires[i].power = get_wire_external_power(w, wires[i].x, wires[i].y, wires[i].z);
        }

        let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
        var relaxed = true;
        var iter: i32 = 0;
        while relaxed && iter < 32 {
            relaxed = false;
            iter++;
            for i in wires.len {
                let p = wires[i].power;
                if p <= 1 { continue; }
                let next_p: u8 = p - 1;
                let cx = wires[i].x;
                let cy = wires[i].y;
                let cz = wires[i].z;
                let above_opaque = is_opaque_conductor(world::get_block(w, cx, cy + 1, cz));

                for d in hdirs {
                    let nx = cx + dir_dx(d);
                    let nz = cz + dir_dz(d);

                    let idx0 = find_wire_idx(wires, nx, cy, nz);
                    if idx0 >= 0 && wires[idx0].power < next_p {
                        wires[idx0].power = next_p;
                        relaxed = true;
                    }
                    if !above_opaque {
                        let idx_u = find_wire_idx(wires, nx, cy + 1, nz);
                        if idx_u >= 0 && wires[idx_u].power < next_p {
                            wires[idx_u].power = next_p;
                            relaxed = true;
                        }
                    }
                    if !is_opaque_conductor(world::get_block(w, nx, cy, nz)) {
                        let idx_d = find_wire_idx(wires, nx, cy - 1, nz);
                        if idx_d >= 0 && wires[idx_d].power < next_p {
                            wires[idx_d].power = next_p;
                            relaxed = true;
                        }
                    }
                }
            }
        }

        // Phase 3: Commit updated wire states (connections + power) once per wire
        for wp in wires {
            let cur = world::get_block(w, wp.x, wp.y, wp.z);
            let next, ok = build_wire_state(wp.n, wp.e, wp.s, wp.w, wp.power);
            if ok && next != cur {
                world::set_block(w, wp.x, wp.y, wp.z, next);
                changed.push(ChangedBlock { x: wp.x, y: wp.y, z: wp.z, state: next });
            }
        }

        // Phase 4: Gather affected non-wire mechanisms & update them
        var targets: BlockPos[>..] = [];
        collect_affected_around(w, cur_sx, cur_sy, cur_sz, targets);
        for wp in wires {
            collect_affected_around(w, wp.x, wp.y, wp.z, targets);
        }
        for bw in broken_wires {
            collect_affected_around(w, bw.x, bw.y, bw.z, targets);
        }

        for tp in targets {
            let tx = tp.x;
            let ty = tp.y;
            let tz = tp.z;
            let blk = world::get_block(w, tx, ty, tz);
            if blocks::is_air_like(blk) || is_redstone_wire(blk) { continue; }

            if blk == blocks::REDSTONE_LAMP {
                if get_power_into_component(w, tx, ty, tz, DIR_NONE) > 0 {
                    world::set_block(w, tx, ty, tz, blocks::REDSTONE_LAMP_LIT);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: blocks::REDSTONE_LAMP_LIT });
                    lamps_updated++;
                }
            } else if blk == blocks::REDSTONE_LAMP_LIT {
                if get_power_into_component(w, tx, ty, tz, DIR_NONE) == 0 {
                    world::set_block(w, tx, ty, tz, blocks::REDSTONE_LAMP);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: blocks::REDSTONE_LAMP });
                    lamps_updated++;
                }
            } else if blk == blocks::TNT {
                var ignited = get_power_into_component(w, tx, ty, tz, DIR_NONE) > 0;
                if !ignited {
                    // Also allow adjacent powered wire to ignite TNT
                    for d in 6 {
                        let dir = d as u8;
                        let nb = world::get_block(w, tx + dir_dx(dir), ty + dir_dy(dir), tz + dir_dz(dir));
                        if is_redstone_wire(nb) && wire_power_of(nb) > 0 {
                            ignited = true;
                            break;
                        }
                    }
                }
                if ignited {
                    var already = false;
                    for t in tnt_hits {
                        if t.x == tx && t.y == ty && t.z == tz {
                            already = true;
                            break;
                        }
                    }
                    if !already {
                        tnt_hits.push(ChangedBlock { x: tx, y: ty, z: tz, state: blocks::TNT });
                    }
                }
            } else if is_door(blk) {
                let powered = get_power_into_component(w, tx, ty, tz, DIR_NONE) > 0;
                var st: u8[>..] = [];
                blocks::append_canonical_state(blk, st);
                let other_y = if has_sub(st, "half=lower") { ty + 1 } else { ty - 1 };
                let other = world::get_block(w, tx, other_y, tz);
                let other_powered = is_door(other) && get_power_into_component(w, tx, other_y, tz, DIR_NONE) > 0;
                let want_open = powered || other_powered;
                var cur_b = blk;
                let p1, ok1 = set_bool_prop(cur_b, "powered", want_open);
                if ok1 { cur_b = p1; }
                let p2, ok2 = set_bool_prop(cur_b, "open", want_open);
                if ok2 { cur_b = p2; }
                if cur_b != blk {
                    world::set_block(w, tx, ty, tz, cur_b);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: cur_b });
                }
                if is_door(other) {
                    var cur_o = other;
                    let o1, ook1 = set_bool_prop(cur_o, "powered", want_open);
                    if ook1 { cur_o = o1; }
                    let o2, ook2 = set_bool_prop(cur_o, "open", want_open);
                    if ook2 { cur_o = o2; }
                    if cur_o != other {
                        world::set_block(w, tx, other_y, tz, cur_o);
                        changed.push(ChangedBlock { x: tx, y: other_y, z: tz, state: cur_o });
                    }
                }
            } else if is_trapdoor(blk) || is_fence_gate(blk) {
                let want_open = get_power_into_component(w, tx, ty, tz, DIR_NONE) > 0;
                var cur_b = blk;
                let p1, ok1 = set_bool_prop(cur_b, "powered", want_open);
                if ok1 { cur_b = p1; }
                let p2, ok2 = set_bool_prop(cur_b, "open", want_open);
                if ok2 { cur_b = p2; }
                if cur_b != blk {
                    world::set_block(w, tx, ty, tz, cur_b);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: cur_b });
                }
            } else if is_redstone_torch(blk) {
                schedule_torch_check(w, tx, ty, tz);
            } else if is_repeater(blk) {
                if update_repeater_state(w, tx, ty, tz, changed) {
                    push_unique_pos(seeds, tx, ty, tz);
                }
            } else if is_comparator(blk) {
                schedule_comparator_check(w, tx, ty, tz);
            } else if is_any_piston(blk) {
                update_piston(w, tx, ty, tz, changed);
            }
        }
    }

    return lamps_updated;
}

fn propagate_from(w: world::World&, sx: i32, sy: i32, sz: i32) -> i32 {
    var changed:  ChangedBlock[>..] = [];
    var tnt_hits: ChangedBlock[>..] = [];
    return propagate_collect(w, sx, sy, sz, changed, tnt_hits);
}

// Processes due TICK_KIND_REDSTONE events popped by world::tick (buttons, pressure plates,
// torches, repeaters, comparators, observers).
fn tick_scheduled(w: world::World&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    var processed: i32 = 0;
    for st in due {
        let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
        if blocks::is_air_like(cur) { continue; }
        var name: u8[>..] = [];
        blocks::append_name(cur, name);

        if has_sub(name, "_button") {
            let next, ok = swap_state_prop(cur, "powered=true", "powered=false");
            if ok {
                world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                if st.dim == world::DIM_OVERWORLD {
                    let _ = notify_observers(w, st.x, st.y, st.z);
                    let _ = propagate_from(w, st.x, st.y, st.z);
                }
                processed++;
            }
        } else if has_sub(name, "pressure_plate") {
            var updated = false;
            if has_sub(name, "weighted_pressure_plate") {
                let next, ok = set_prop_int(cur, "power", 0);
                if ok {
                    world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                    updated = true;
                }
            } else {
                let next, ok = set_bool_prop(cur, "powered", false);
                if ok {
                    world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                    updated = true;
                }
            }
            if updated {
                if st.dim == world::DIM_OVERWORLD {
                    let _ = notify_observers(w, st.x, st.y, st.z);
                    let _ = propagate_from(w, st.x, st.y, st.z);
                }
                processed++;
            }
        } else if is_redstone_torch(cur) {
            if tick_torch(w, st.dim, st.x, st.y, st.z) {
                processed++;
            }
        } else if is_repeater(cur) {
            if tick_repeater(w, st.dim, st.x, st.y, st.z) {
                processed++;
            }
        } else if is_comparator(cur) {
            if tick_comparator(w, st.dim, st.x, st.y, st.z) {
                processed++;
            }
        } else if is_observer(cur) {
            if tick_observer(w, st.dim, st.x, st.y, st.z) {
                processed++;
            }
        }
    }
    return processed;
}
