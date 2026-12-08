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

const MAX_POPPED_REDSTONE_DROPS: i64 = 256;

struct PoppedRedstoneDrop {
    dim:       i32,
    x:         i32,
    y:         i32,
    z:         i32,
    old_state: u16,
}

var g_rs_popped_drops: PoppedRedstoneDrop[>..] = [];

fn queue_popped_drop_dim(dim: i32, x: i32, y: i32, z: i32, old_state: u16) {
    if blocks::is_air_like(old_state) { return; }
    if g_rs_popped_drops.len < MAX_POPPED_REDSTONE_DROPS {
        g_rs_popped_drops.push(PoppedRedstoneDrop { dim: dim, x: x, y: y, z: z, old_state: old_state });
    }
}

fn has_pending_popped_drops() -> bool {
    return g_rs_popped_drops.len > 0;
}

fn drain_pending_popped_drops(out: PoppedRedstoneDrop[>..]&) -> i64 {
    let n = g_rs_popped_drops.len;
    for d in g_rs_popped_drops {
        out.push(d);
    }
    g_rs_popped_drops.clear();
    return n;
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

// Module-level non-aliasing scratch buffers for blockstate helpers and cache population.
var _rstypes_needle_buf:    u8[>..] = [];
var _rstypes_st_buf:        u8[>..] = [];
var _rstypes_val_buf:       u8[>..] = [];
var _rstypes_swap_st_buf:   u8[>..] = [];
var _rstypes_swap_next_buf: u8[>..] = [];
var _rstypes_old_prop_buf:  u8[>..] = [];
var _rstypes_new_prop_buf:  u8[>..] = [];
var _rstypes_int_val_buf:   u8[>..] = [];
var _rstypes_name_buf:      u8[>..] = [];

checkfree fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    let nlen = needle.len;
    if nlen == 0 || hay.len < nlen { return false; }
    let limit = hay.len - nlen + 1;
    for i in limit {
        let end = i + nlen;
        if i <= end && end <= hay.len && hay[i..end] == needle { return true; }
    }
    return false;
}

fn is_replaceable(id: u16) -> bool {
    return blocks::is_replaceable(id) || blocks::is_air_like(id);
}

fn get_prop_value(st: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if key.len == 0 { return false; }
    _rstypes_needle_buf.clear();
    _rstypes_needle_buf.append(key);
    _rstypes_needle_buf.push('=');
    let nlen = _rstypes_needle_buf.len;
    if st.len < nlen { return false; }
    let limit = st.len - nlen + 1;
    for i in limit {
        let end0 = i + nlen;
        if i <= end0 && end0 <= st.len && st[i..end0] == _rstypes_needle_buf {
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
    _rstypes_st_buf.clear();
    _rstypes_val_buf.clear();
    blocks::append_canonical_state(id, _rstypes_st_buf);
    if !get_prop_value(_rstypes_st_buf, key, _rstypes_val_buf) { return false; }
    return _rstypes_val_buf == "true";
}

fn get_prop_int(id: u16, key: const u8[:], default_val: i32) -> i32 {
    _rstypes_st_buf.clear();
    _rstypes_val_buf.clear();
    blocks::append_canonical_state(id, _rstypes_st_buf);
    if !get_prop_value(_rstypes_st_buf, key, _rstypes_val_buf) || _rstypes_val_buf.len == 0 { return default_val; }
    var acc: i32 = 0;
    for ch in _rstypes_val_buf {
        if ch < '0' || ch > '9' { return default_val; }
        let digit = ch - '0';
        if acc > 214748364 || (acc == 214748364 && digit > 7) { return default_val; }
        acc = acc * 10 + digit;
    }
    return acc;
}

fn get_facing(id: u16) -> u8 {
    _rstypes_st_buf.clear();
    _rstypes_val_buf.clear();
    blocks::append_canonical_state(id, _rstypes_st_buf);
    if !get_prop_value(_rstypes_st_buf, "facing", _rstypes_val_buf) { return DIR_NONE; }
    if _rstypes_val_buf == "north" { return DIR_NORTH; }
    if _rstypes_val_buf == "south" { return DIR_SOUTH; }
    if _rstypes_val_buf == "east" { return DIR_EAST; }
    if _rstypes_val_buf == "west" { return DIR_WEST; }
    if _rstypes_val_buf == "up" { return DIR_UP; }
    if _rstypes_val_buf == "down" { return DIR_DOWN; }
    return DIR_NONE;
}

// Replace a single `key=old_val` substring inside a canonical blockstate string and resolve its ID.
fn swap_state_prop(id: u16, old_prop: const u8[:], new_prop: const u8[:]) -> u16, bool {
    if old_prop.len == 0 || old_prop == new_prop { return id, false; }
    _rstypes_swap_st_buf.clear();
    _rstypes_swap_next_buf.clear();
    blocks::append_canonical_state(id, _rstypes_swap_st_buf);
    let olen = old_prop.len;
    if _rstypes_swap_st_buf.len < olen { return id, false; }
    var pos: i64 = -1;
    let limit = _rstypes_swap_st_buf.len - olen + 1;
    for i in limit {
        let end = i + olen;
        if i <= end && end <= _rstypes_swap_st_buf.len && _rstypes_swap_st_buf[i..end] == old_prop {
            let left_ok = if i == 0 {
                true
            } else if i - 1 < _rstypes_swap_st_buf.len {
                let prev = _rstypes_swap_st_buf[i - 1];
                prev == '[' || prev == ','
            } else {
                false
            };
            if left_ok {
                let right_ok = if end == _rstypes_swap_st_buf.len {
                    true
                } else {
                    let nxt = _rstypes_swap_st_buf[end];
                    nxt == ',' || nxt == ']'
                };
                if right_ok {
                    pos = i;
                    break;
                }
            }
        }
    }
    if pos < 0 { return id, false; }
    let end_pos = pos + olen;
    if pos > _rstypes_swap_st_buf.len || end_pos < pos || end_pos > _rstypes_swap_st_buf.len { return id, false; }
    _rstypes_swap_next_buf.append(_rstypes_swap_st_buf[..pos]);
    _rstypes_swap_next_buf.append(new_prop);
    _rstypes_swap_next_buf.append(_rstypes_swap_st_buf[end_pos..]);
    let nid = blocks::id_by_state_str(_rstypes_swap_next_buf);
    if nid >= 0 && nid <= 65535 { return nid as u16, true; }
    return id, false;
}

fn set_prop_str(id: u16, key: const u8[:], new_val: const u8[:]) -> u16, bool {
    if key.len == 0 || new_val.len == 0 { return id, false; }
    _rstypes_st_buf.clear();
    _rstypes_val_buf.clear();
    _rstypes_old_prop_buf.clear();
    _rstypes_new_prop_buf.clear();
    blocks::append_canonical_state(id, _rstypes_st_buf);
    if !get_prop_value(_rstypes_st_buf, key, _rstypes_val_buf) { return id, false; }
    if _rstypes_val_buf == new_val { return id, false; }
    format(_rstypes_old_prop_buf, key, "=", _rstypes_val_buf);
    format(_rstypes_new_prop_buf, key, "=", new_val);
    return swap_state_prop(id, _rstypes_old_prop_buf, _rstypes_new_prop_buf);
}

fn set_prop_int(id: u16, key: const u8[:], new_val: i32) -> u16, bool {
    _rstypes_int_val_buf.clear();
    format(_rstypes_int_val_buf, new_val);
    return set_prop_str(id, key, _rstypes_int_val_buf);
}

fn set_bool_prop(id: u16, key: const u8[:], val: bool) -> u16, bool {
    return set_prop_str(id, key, if val { "true" } else { "false" });
}

fn toggle_bool_prop(id: u16, prop_key: const u8[:]) -> u16, bool {
    if prop_key.len == 0 { return id, false; }
    _rstypes_new_prop_buf.clear();
    _rstypes_old_prop_buf.clear();
    format(_rstypes_new_prop_buf, prop_key, "=true");
    format(_rstypes_old_prop_buf, prop_key, "=false");
    let s1, ok1 = swap_state_prop(id, _rstypes_old_prop_buf, _rstypes_new_prop_buf);
    if ok1 { return s1, true; }
    return swap_state_prop(id, _rstypes_new_prop_buf, _rstypes_old_prop_buf);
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

fn is_double_slab(id: u16) -> bool {
    _rstypes_st_buf.clear();
    _rstypes_val_buf.clear();
    blocks::append_canonical_state(id, _rstypes_st_buf);
    if !get_prop_value(_rstypes_st_buf, "type", _rstypes_val_buf) { return false; }
    return _rstypes_val_buf == "double";
}

fn rs_ensure_cached(id: u16) -> u16 {
    let idx = id as i64;
    if idx < g_rs_cache.len {
        let cached = g_rs_cache[idx];
        if (((cached >> 8) as u8) & RS_CACHED) != 0 {
            return cached;
        }
    }
    var flags: u8 = RS_CACHED;
    var kind:  u8 = RSK_NONE;
    _rstypes_name_buf.clear();
    blocks::append_name(id, _rstypes_name_buf);

    if id == blocks::REDSTONE_WIRE || _rstypes_name_buf == "minecraft:redstone_wire" { kind = RSK_WIRE; }
    else if id == blocks::REDSTONE_TORCH || _rstypes_name_buf == "minecraft:redstone_torch" { kind = RSK_FLOOR_TORCH; }
    else if _rstypes_name_buf == "minecraft:redstone_wall_torch" { kind = RSK_WALL_TORCH; }
    else if _rstypes_name_buf == "minecraft:redstone_block" { kind = RSK_REDSTONE_BLK; }
    else if _rstypes_name_buf == "minecraft:repeater" { kind = RSK_REPEATER; }
    else if _rstypes_name_buf == "minecraft:comparator" { kind = RSK_COMPARATOR; }
    else if _rstypes_name_buf == "minecraft:observer" { kind = RSK_OBSERVER; }
    else if _rstypes_name_buf == "minecraft:piston" { kind = RSK_PISTON; }
    else if _rstypes_name_buf == "minecraft:sticky_piston" { kind = RSK_STICKY_PISTON; }
    else if _rstypes_name_buf == "minecraft:piston_head" { kind = RSK_PISTON_HEAD; }
    else if _rstypes_name_buf == "minecraft:bell" { kind = RSK_BELL; }

    if has_sub(_rstypes_name_buf, "_door") && !has_sub(_rstypes_name_buf, "trapdoor") { flags |= RS_DOOR; }
    if has_sub(_rstypes_name_buf, "trapdoor") { flags |= RS_TRAPDOOR; }
    if has_sub(_rstypes_name_buf, "fence_gate") { flags |= RS_FENCE_GATE; }
    if _rstypes_name_buf == "minecraft:lever" { flags |= RS_LEVER; }
    if has_sub(_rstypes_name_buf, "_button") { flags |= RS_BUTTON; }
    if has_sub(_rstypes_name_buf, "pressure_plate") { flags |= RS_PRESSURE_PLATE; }

    if (flags & 0x3F) != 0 || kind != RSK_NONE ||
       id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT ||
       _rstypes_name_buf == "minecraft:daylight_detector" || _rstypes_name_buf == "minecraft:note_block" ||
       _rstypes_name_buf == "minecraft:target" || _rstypes_name_buf == "minecraft:redstone_lamp" {
        flags |= RS_REDSTONE_ANY;
    }

    let is_half_slab = has_sub(_rstypes_name_buf, "slab") && !is_double_slab(id);
    if !blocks::is_air_like(id) && !blocks::is_fluid(id) && blocks::is_redstone_solid(id) &&
       id != blocks::GLASS && id != blocks::GLOWSTONE && id != blocks::ICE && id != blocks::TNT &&
       !has_sub(_rstypes_name_buf, "glass") && !has_sub(_rstypes_name_buf, "leaves") && !is_half_slab &&
       !has_sub(_rstypes_name_buf, "stairs") && !has_sub(_rstypes_name_buf, "fence") && !has_sub(_rstypes_name_buf, "wall") &&
       !has_sub(_rstypes_name_buf, "piston") && kind != RSK_OBSERVER && kind != RSK_REDSTONE_BLK && kind != RSK_BELL {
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
