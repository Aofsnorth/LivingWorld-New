// Edition-agnostic persistent Chest (single + double-chest helpers) &
// Furnace / Blast Furnace / Smoker smelting engine with LWC1/LWC2 binary persistence.
namespace container;

import std;
import os;
import binary;
import core.net;
import gameplay.item;

const FURNACE_COOK_TIME: i32 = 200; // 10 seconds at 20 Hz
const BLAST_COOK_TIME:   i32 = 100; // 5 seconds (2x speed for ores/metals)
const SMOKER_COOK_TIME:  i32 = 100; // 5 seconds (2x speed for foods)

enum FurnaceKind {
    Regular,
    BlastFurnace,
    Smoker,
}

fn furnace_kind_to_u8(k: FurnaceKind) -> u8 {
    return match k {
        Regular => 0,
        BlastFurnace => 1,
        Smoker => 2,
    };
}

fn furnace_kind_from_u8(v: u8) -> FurnaceKind {
    return match v {
        1 => FurnaceKind.BlastFurnace,
        2 => FurnaceKind.Smoker,
        _ => FurnaceKind.Regular,
    };
}

fn cook_time_for(kind: FurnaceKind) -> i32 {
    return match kind {
        Regular => FURNACE_COOK_TIME,
        BlastFurnace => BLAST_COOK_TIME,
        Smoker => SMOKER_COOK_TIME,
    };
}

struct ChestData {
    x:      i32                 = 0,
    y:      i32                 = 0,
    z:      i32                 = 0,
    active: bool                = true,
    slots:  item::ItemStack[27] = [item::ItemStack {}; 27],
}

struct FurnaceData {
    x:           i32             = 0,
    y:           i32             = 0,
    z:           i32             = 0,
    active:      bool            = true,
    kind:        FurnaceKind     = FurnaceKind.Regular,
    input:       item::ItemStack = item::ItemStack {},
    fuel:        item::ItemStack = item::ItemStack {},
    output:      item::ItemStack = item::ItemStack {},
    burn_ticks:  i32             = 0,
    burn_max:    i32             = 0,
    cook_ticks:  i32             = 0,
    stored_xp:   f32             = 0.0,
    was_lit:     bool            = false,
    lit_changed: bool            = false,
}

root struct Store {
    chests:   ChestData[>..]   = [],
    furnaces: FurnaceData[>..] = [],
    dirty:    bool             = false,
}

fn is_named(id: u16, name: const u8[:]) -> bool {
    if id == item::ITEM_AIR { return false; }
    let t = item::id_by_name(name);
    return t != item::ITEM_AIR && id == t;
}

fn named_or(name: const u8[:], fallback: u16) -> u16 {
    let t = item::id_by_name(name);
    return if t != item::ITEM_AIR { t } else { fallback };
}

// --- Chest & double-chest helpers --------------------------------------------------

fn find_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.chests.len {
        if s.chests[i].active && s.chests[i].x == x && s.chests[i].y == y && s.chests[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_chest(s, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.chests.len {
        if !s.chests[i].active {
            s.chests[i] = ChestData { x: x, y: y, z: z };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.chests.len;
    s.chests.push(ChestData { x: x, y: y, z: z });
    s.dirty = true;
    return nidx;
}

fn remove_chest(s: Store&, x: i32, y: i32, z: i32) -> bool {
    let idx = find_chest(s, x, y, z);
    if idx < 0 { return false; }
    s.chests[idx].active = false;
    s.dirty = true;
    return true;
}

// Find horizontally adjacent chest for double-chest pairing, or -1 if single chest.
fn find_adjacent_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    let e = find_chest(s, x + 1, y, z);
    if e >= 0 { return e; }
    let w = find_chest(s, x - 1, y, z);
    if w >= 0 { return w; }
    let so = find_chest(s, x, y, z + 1);
    if so >= 0 { return so; }
    return find_chest(s, x, y, z - 1);
}

fn is_double_chest(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return find_chest(s, x, y, z) >= 0 && find_adjacent_chest(s, x, y, z) >= 0;
}

// Read slot 0..53 across a paired double chest (0..26 primary, 27..53 partner).
fn double_chest_get_slot(s: Store&, primary_idx: i64, partner_idx: i64, slot: i32) -> item::ItemStack {
    if slot < 0 || slot >= 54 { return item::empty_stack(); }
    if slot < 27 {
        if primary_idx < 0 || primary_idx >= s.chests.len { return item::empty_stack(); }
        return s.chests[primary_idx].slots[slot];
    }
    if partner_idx < 0 || partner_idx >= s.chests.len { return item::empty_stack(); }
    return s.chests[partner_idx].slots[slot - 27];
}

// Write slot 0..53 across a paired double chest.
fn double_chest_set_slot(
    s:           Store&,
    primary_idx: i64,
    partner_idx: i64,
    slot:        i32,
    stack:       item::ItemStack,
) -> bool {
    if slot < 0 || slot >= 54 { return false; }
    if slot < 27 {
        if primary_idx < 0 || primary_idx >= s.chests.len { return false; }
        s.chests[primary_idx].slots[slot] = stack;
        s.dirty = true;
        return true;
    }
    if partner_idx < 0 || partner_idx >= s.chests.len { return false; }
    s.chests[partner_idx].slots[slot - 27] = stack;
    s.dirty = true;
    return true;
}

// Insert an ItemStack into a chest, merging existing stacks first. Returns leftover count.
fn chest_insert_stack(s: Store&, chest_idx: i64, stack: item::ItemStack) -> u8 {
    if chest_idx < 0 || chest_idx >= s.chests.len || item::is_empty(stack) { return stack.count; }
    let max_st = item::props(stack.item_id).max_stack as i32;
    var rem = stack.count as i32;
    for i in 27 {
        if s.chests[chest_idx].slots[i].item_id == stack.item_id
            && s.chests[chest_idx].slots[i].count < max_st {
            let space = max_st - s.chests[chest_idx].slots[i].count;
            let add = if rem < space { rem } else { space };
            s.chests[chest_idx].slots[i].count = (s.chests[chest_idx].slots[i].count + add) as u8;
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    for i in 27 {
        if item::is_empty(s.chests[chest_idx].slots[i]) {
            let add = if rem < max_st { rem } else { max_st };
            s.chests[chest_idx].slots[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      add as u8,
                durability: stack.durability,
            };
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    return rem as u8;
}

fn chest_occupied_slots(s: Store&, chest_idx: i64) -> i32 {
    if chest_idx < 0 || chest_idx >= s.chests.len { return 0; }
    var c: i32 = 0;
    for i in 27 {
        if !item::is_empty(s.chests[chest_idx].slots[i]) { c++; }
    }
    return c;
}

// --- Furnace / Blast Furnace / Smoker helpers --------------------------------------
