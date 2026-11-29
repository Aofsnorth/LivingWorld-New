// Redstone core types, constants, runtime state, direction/blockstate helpers, and block classifiers.
namespace redstone;

import std;
import gameplay.blocks;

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
