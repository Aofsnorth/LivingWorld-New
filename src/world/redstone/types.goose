// Redstone core types, constants, runtime state, direction/blockstate helpers, and block classifiers.
//
// Public invariants:
// - Direction constants span `0..5` (`DIR_NORTH`..`DIR_DOWN`) with `DIR_NONE = 255`; wire connections are `0..2`.
// - Vanilla Java 26.3 limits: `TORCH_BURNOUT_LIMIT = 8` toggles in `60`t (`160`t cooldown), `PISTON_PUSH_LIMIT = 12`.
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

checkfree fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    let nlen = needle.len;
    if nlen == 0 || hay.len < nlen { return false; }
    let limit = hay.len - nlen + 1;
    for i in limit {
        let end = i + nlen;
        if end <= hay.len && hay[i..end] == needle { return true; }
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
    let nlen = needle.len;
    if nlen == 0 || st.len < nlen { return false; }
    let limit = st.len - nlen + 1;
    for i in limit {
        let end0 = i + nlen;
        if i <= end0 && end0 <= st.len && st[i..end0] == needle {
            let boundary_ok = if i == 0 {
                true
            } else if i - 1 < st.len {
                let prev = st[i - 1];
                prev == '[' || prev == ','
            } else {
                false
            };
            if boundary_ok {
                var end = end0;
                while end < st.len {
                    let ch = st[end];
                    if ch == ',' || ch == ']' { break; }
                    out.push(ch);
                    end++;
                }
                return true;
            }
        }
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
    let olen = old_prop.len;
    if olen == 0 || st.len < olen { return id, false; }
    var pos: i64 = -1;
    let limit = st.len - olen + 1;
    for i in limit {
        let end = i + olen;
        if i <= end && end <= st.len && st[i..end] == old_prop {
            let left_ok = if i == 0 {
                true
            } else if i - 1 < st.len {
                let prev = st[i - 1];
                prev == '[' || prev == ','
            } else {
                false
            };
            if left_ok {
                let right_ok = if end == st.len {
                    true
                } else {
                    let nxt = st[end];
                    nxt == ',' || nxt == ']'
                };
                if right_ok {
                    pos = i;
                    break;
                }
            }
        }
    }
    let end_pos = pos + olen;
    if pos < 0 || pos > st.len || end_pos < pos || end_pos > st.len { return id, false; }
    var next: u8[>..] = [];
    next.append(st[..pos]);
    next.append(new_prop);
    next.append(st[end_pos..]);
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

// --- Lazy O(1) block classification cache ------------------------------------------

const RS_DOOR:           u8 = 0x01; // bit 0
const RS_TRAPDOOR:       u8 = 0x02; // bit 1
const RS_FENCE_GATE:     u8 = 0x04; // bit 2
const RS_LEVER:          u8 = 0x08; // bit 3
const RS_BUTTON:         u8 = 0x10; // bit 4
const RS_PRESSURE_PLATE: u8 = 0x20; // bit 5
const RS_REDSTONE_ANY:   u8 = 0x40; // bit 6
const RS_CACHED:         u8 = 0x80; // bit 7

const RSK_NONE:          u8 = 0;
const RSK_WIRE:          u8 = 1;
const RSK_FLOOR_TORCH:   u8 = 2;
const RSK_WALL_TORCH:    u8 = 3;
const RSK_REDSTONE_BLK:  u8 = 4;
const RSK_REPEATER:      u8 = 5;
const RSK_COMPARATOR:    u8 = 6;
const RSK_OBSERVER:      u8 = 7;
const RSK_PISTON:        u8 = 8;
const RSK_STICKY_PISTON: u8 = 9;
const RSK_PISTON_HEAD:   u8 = 10;
const RSK_BELL:          u8 = 11;
const RSK_OPAQUE_COND:   u8 = 0x10;

var g_rs_cache: u16[>..] = []; // high byte = flags, low byte = kind

fn rs_ensure_cached(id: u16) -> u16 {
    let idx = id as i64;
    if idx < g_rs_cache.len {
        let cached = g_rs_cache[idx];
        if (((cached >> 8) as u8) & RS_CACHED) != 0 {
            return cached;
        }
    }
    var flags: u8      = RS_CACHED;
    var kind:  u8      = RSK_NONE;
    var name:  u8[>..] = [];
    blocks::append_name(id, name);

    if id == blocks::REDSTONE_WIRE || name == "minecraft:redstone_wire" { kind = RSK_WIRE; }
    else if id == blocks::REDSTONE_TORCH || name == "minecraft:redstone_torch" { kind = RSK_FLOOR_TORCH; }
    else if name == "minecraft:redstone_wall_torch" { kind = RSK_WALL_TORCH; }
    else if name == "minecraft:redstone_block" { kind = RSK_REDSTONE_BLK; }
    else if name == "minecraft:repeater" { kind = RSK_REPEATER; }
    else if name == "minecraft:comparator" { kind = RSK_COMPARATOR; }
    else if name == "minecraft:observer" { kind = RSK_OBSERVER; }
    else if name == "minecraft:piston" { kind = RSK_PISTON; }
    else if name == "minecraft:sticky_piston" { kind = RSK_STICKY_PISTON; }
    else if name == "minecraft:piston_head" { kind = RSK_PISTON_HEAD; }
    else if name == "minecraft:bell" { kind = RSK_BELL; }

    if has_sub(name, "_door") && !has_sub(name, "_trapdoor") && !has_sub(name, "trapdoor") { flags |= RS_DOOR; }
    if has_sub(name, "trapdoor") { flags |= RS_TRAPDOOR; }
    if has_sub(name, "fence_gate") { flags |= RS_FENCE_GATE; }
    if name == "minecraft:lever" { flags |= RS_LEVER; }
    if has_sub(name, "_button") { flags |= RS_BUTTON; }
    if has_sub(name, "pressure_plate") { flags |= RS_PRESSURE_PLATE; }

    if (flags & 0x3F) != 0 || kind != RSK_NONE ||
       id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT ||
       name == "minecraft:daylight_detector" || name == "minecraft:note_block" ||
       name == "minecraft:target" || name == "minecraft:redstone_lamp" {
        flags |= RS_REDSTONE_ANY;
    }

    if !blocks::is_air_like(id) && !blocks::is_fluid(id) && blocks::is_redstone_solid(id) &&
       id != blocks::GLASS && id != blocks::GLOWSTONE && id != blocks::ICE && id != blocks::TNT &&
       !has_sub(name, "glass") && !has_sub(name, "leaves") && !has_sub(name, "slab") &&
       !has_sub(name, "stairs") && !has_sub(name, "fence") && !has_sub(name, "wall") &&
       !has_sub(name, "piston") && kind != RSK_OBSERVER && kind != RSK_REDSTONE_BLK && kind != RSK_BELL {
        kind |= RSK_OPAQUE_COND;
    }

    let packed: u16 = ((flags as u16) << 8) | kind;
    while g_rs_cache.len <= idx {
        g_rs_cache.push(0);
    }
    if idx < g_rs_cache.len {
        g_rs_cache[idx] = packed;
    }
    return packed;
}

fn rs_flags(id: u16) -> u8 {
    return (rs_ensure_cached(id) >> 8) as u8;
}

fn rs_kind(id: u16) -> u8 {
    return (rs_ensure_cached(id) & 0xFF) as u8;
}

fn is_redstone_wire(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_WIRE; }
fn is_redstone_floor_torch(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_FLOOR_TORCH; }
fn is_redstone_wall_torch(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_WALL_TORCH; }
fn is_redstone_torch(id: u16) -> bool {
    let k = rs_kind(id) & 0x0F;
    return k == RSK_FLOOR_TORCH || k == RSK_WALL_TORCH;
}
fn is_redstone_block_solid(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_REDSTONE_BLK; }
fn is_repeater(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_REPEATER; }
fn is_comparator(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_COMPARATOR; }
fn is_observer(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_OBSERVER; }
fn is_piston_normal(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_PISTON; }
fn is_sticky_piston(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_STICKY_PISTON; }
fn is_any_piston(id: u16) -> bool {
    let k = rs_kind(id) & 0x0F;
    return k == RSK_PISTON || k == RSK_STICKY_PISTON;
}
fn is_piston_head(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_PISTON_HEAD; }
fn is_pressure_plate(id: u16) -> bool { return (rs_flags(id) & RS_PRESSURE_PLATE) != 0; }
fn is_button(id: u16) -> bool { return (rs_flags(id) & RS_BUTTON) != 0; }
fn is_lever(id: u16) -> bool { return (rs_flags(id) & RS_LEVER) != 0; }
fn is_door(id: u16) -> bool { return (rs_flags(id) & RS_DOOR) != 0; }
fn is_trapdoor(id: u16) -> bool { return (rs_flags(id) & RS_TRAPDOOR) != 0; }
fn is_fence_gate(id: u16) -> bool { return (rs_flags(id) & RS_FENCE_GATE) != 0; }
fn is_bell(id: u16) -> bool { return (rs_kind(id) & 0x0F) == RSK_BELL; }
fn is_redstone_any(id: u16) -> bool { return (rs_flags(id) & RS_REDSTONE_ANY) != 0; }
fn is_opaque_conductor(id: u16) -> bool { return (rs_kind(id) & RSK_OPAQUE_COND) != 0; }
