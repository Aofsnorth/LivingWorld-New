// Edition-agnostic persistent Chest (single + double-chest helpers) &
// Furnace / Blast Furnace / Smoker smelting engine with LWC1/LWC2 binary persistence.
//
// Public invariants:
// - Fixed inline slot capacities (`CHEST=27`, `HOPPER=5`, `DISPENSER=9`, `CAMPFIRE=4`, `BOOKSHELF=6`, `SHULKER=27`).
// - `furnace_kind_from_u8` maps unknown discriminator bytes safely to `FurnaceKind.Regular`.
namespace container;

import std;
import gameplay.blocks;
import gameplay.item;

const FURNACE_COOK_TIME: i32 = 200; // 10 seconds at 20 Hz
const BLAST_COOK_TIME:   i32 = 100; // 5 seconds (2x speed for ores/metals)
const SMOKER_COOK_TIME:  i32 = 100; // 5 seconds (2x speed for foods)

const CHEST_SLOTS:     i64 = 27;
const HOPPER_SLOTS:    i64 = 5;
const DISPENSER_SLOTS: i64 = 9;
const CAMPFIRE_SLOTS:  i64 = 4;
const BOOKSHELF_SLOTS: i64 = 6;
const SHULKER_SLOTS:   i64 = 27;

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
    dim:    i32                 = 0,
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
    dim:         i32             = 0,
}

struct HopperData {
    x:              i32                = 0,
    y:              i32                = 0,
    z:              i32                = 0,
    active:         bool               = true,
    locked:         bool               = false, // true when redstone-powered
    cooldown_ticks: i32                = 0,
    slots:          item::ItemStack[5] = [item::ItemStack {}; 5],
    dim:            i32                = 0,
}

struct DispenserData {
    x:          i32                = 0,
    y:          i32                = 0,
    z:          i32                = 0,
    active:     bool               = true,
    is_dropper: bool               = false,
    slots:      item::ItemStack[9] = [item::ItemStack {}; 9],
    dim:        i32                = 0,
}

struct CampfireData {
    x:          i32                = 0,
    y:          i32                = 0,
    z:          i32                = 0,
    active:     bool               = true,
    items:      item::ItemStack[4] = [item::ItemStack {}; 4],
    cook_ticks: i32[4]             = [0; 4],
    lit:        bool               = true,
    signal:     bool               = false, // true when hay_block underneath
    dim:        i32                = 0,
}

struct JukeboxData {
    x:            i32  = 0,
    y:            i32  = 0,
    z:            i32  = 0,
    active:       bool = true,
    disc_item_id: u16  = 0,
    dim:          i32  = 0,
}

struct LecternData {
    x:           i32  = 0,
    y:           i32  = 0,
    z:           i32  = 0,
    active:      bool = true,
    has_book:    bool = false,
    page:        i32  = 0,
    total_pages: i32  = 0,
    dim:         i32  = 0,
}

struct ChiseledBookshelfData {
    x:                    i32                = 0,
    y:                    i32                = 0,
    z:                    i32                = 0,
    active:               bool               = true,
    slots:                item::ItemStack[6] = [item::ItemStack {}; 6],
    last_interacted_slot: i32                = -1,
    dim:                  i32                = 0,
}

struct DecoratedPotData {
    x:      i32             = 0,
    y:      i32             = 0,
    z:      i32             = 0,
    active: bool            = true,
    item:   item::ItemStack = item::ItemStack {},
    dim:    i32             = 0,
}

struct ShulkerBoxData {
    x:      i32                 = 0,
    y:      i32                 = 0,
    z:      i32                 = 0,
    active: bool                = true,
    color:  u8                  = 0,
    slots:  item::ItemStack[27] = [item::ItemStack {}; 27],
    dim:    i32                 = 0,
}

root struct Store {
    chests:        ChestData[>..]             = [],
    furnaces:      FurnaceData[>..]           = [],
    hoppers:       HopperData[>..]            = [],
    dispensers:    DispenserData[>..]         = [],
    campfires:     CampfireData[>..]          = [],
    jukeboxes:     JukeboxData[>..]           = [],
    lecterns:      LecternData[>..]           = [],
    bookshelves:   ChiseledBookshelfData[>..] = [],
    pots:          DecoratedPotData[>..]      = [],
    shulker_boxes: ShulkerBoxData[>..]        = [],
    dirty:         bool                       = false,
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

fn find_chest_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.chests.len {
        if s.chests[i].active && s.chests[i].dim == dim && s.chests[i].x == x && s.chests[i].y == y && s.chests[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_chest_dim(s, 0, x, y, z);
}

fn ensure_chest_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_chest_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.chests.len {
        if !s.chests[i].active {
            s.chests[i] = ChestData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.chests.len;
    s.chests.push(ChestData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_chest_dim(s, 0, x, y, z);
}

fn remove_chest_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_chest_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.chests[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_chest(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_chest_dim(s, 0, x, y, z);
}

// Find horizontally adjacent chest in the same dimension for double-chest pairing, or -1 if single chest.
fn find_adjacent_chest_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let e = find_chest_dim(s, dim, x + 1, y, z);
    if e >= 0 { return e; }
    let w = find_chest_dim(s, dim, x - 1, y, z);
    if w >= 0 { return w; }
    let so = find_chest_dim(s, dim, x, y, z + 1);
    if so >= 0 { return so; }
    return find_chest_dim(s, dim, x, y, z - 1);
}

fn find_adjacent_chest(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_adjacent_chest_dim(s, 0, x, y, z);
}

fn is_double_chest_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return find_chest_dim(s, dim, x, y, z) >= 0 && find_adjacent_chest_dim(s, dim, x, y, z) >= 0;
}

fn is_double_chest(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return is_double_chest_dim(s, 0, x, y, z);
}

// Read slot 0..53 across a paired double chest (0..26 primary, 27..53 partner).
fn double_chest_get_slot(s: Store&, primary_idx: i64, partner_idx: i64, slot: i32) -> item::ItemStack {
    if slot < 0 || slot >= 54 { return item::empty_stack(); }
    if slot < 27 {
        if primary_idx < 0 || primary_idx >= s.chests.len || !s.chests[primary_idx].active {
            return item::empty_stack();
        }
        return s.chests[primary_idx].slots[slot];
    }
    if primary_idx < 0 || primary_idx >= s.chests.len || !s.chests[primary_idx].active {
        return item::empty_stack();
    }
    if partner_idx < 0 || partner_idx >= s.chests.len || !s.chests[partner_idx].active {
        return item::empty_stack();
    }
    if primary_idx == partner_idx {
        return item::empty_stack();
    }
    if s.chests[primary_idx].dim != s.chests[partner_idx].dim {
        return item::empty_stack();
    }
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
        if primary_idx < 0 || primary_idx >= s.chests.len || !s.chests[primary_idx].active {
            return false;
        }
        s.chests[primary_idx].slots[slot] = stack;
        s.dirty = true;
        return true;
    }
    if primary_idx < 0 || primary_idx >= s.chests.len || !s.chests[primary_idx].active {
        return false;
    }
    if partner_idx < 0 || partner_idx >= s.chests.len || !s.chests[partner_idx].active {
        return false;
    }
    if primary_idx == partner_idx {
        return false;
    }
    if s.chests[primary_idx].dim != s.chests[partner_idx].dim {
        return false;
    }
    s.chests[partner_idx].slots[slot - 27] = stack;
    s.dirty = true;
    return true;
}

// Insert an ItemStack into a chest, merging existing stacks first. Returns leftover count.
fn chest_insert_stack(s: Store&, chest_idx: i64, stack: item::ItemStack) -> u8 {
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active || item::is_empty(stack) { return stack.count; }
    let max_st = item::props(stack.item_id).max_stack as i32;
    if max_st <= 0 { return stack.count; }
    var rem = stack.count as i32;
    for i in 27 {
        if !item::is_empty(s.chests[chest_idx].slots[i])
            && s.chests[chest_idx].slots[i].item_id == stack.item_id
            && s.chests[chest_idx].slots[i].durability == stack.durability
            && s.chests[chest_idx].slots[i].potion_id == stack.potion_id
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
                potion_id:  stack.potion_id,
            };
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    return rem as u8;
}

fn chest_occupied_slots(s: Store&, chest_idx: i64) -> i32 {
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active { return 0; }
    var c: i32 = 0;
    for i in 27 {
        if !item::is_empty(s.chests[chest_idx].slots[i]) { c++; }
    }
    return c;
}

// --- Persistent Hopper & Dispenser slot helpers (ICR-BP11-04) ----------------------

fn hopper_occupied_slots(s: Store&, hopper_idx: i64) -> i32 {
    if hopper_idx < 0 || hopper_idx >= s.hoppers.len || !s.hoppers[hopper_idx].active { return 0; }
    var c: i32 = 0;
    for i in HOPPER_SLOTS {
        if !item::is_empty(s.hoppers[hopper_idx].slots[i]) { c++; }
    }
    return c;
}

fn hopper_get_slot(s: Store&, hopper_idx: i64, slot: i32) -> item::ItemStack {
    if hopper_idx < 0 || hopper_idx >= s.hoppers.len || !s.hoppers[hopper_idx].active {
        return item::empty_stack();
    }
    if slot < 0 || slot >= HOPPER_SLOTS { return item::empty_stack(); }
    return s.hoppers[hopper_idx].slots[slot];
}

fn hopper_set_slot(s: Store&, hopper_idx: i64, slot: i32, stack: item::ItemStack) -> bool {
    if hopper_idx < 0 || hopper_idx >= s.hoppers.len || !s.hoppers[hopper_idx].active { return false; }
    if slot < 0 || slot >= HOPPER_SLOTS { return false; }
    s.hoppers[hopper_idx].slots[slot] = stack;
    s.dirty = true;
    return true;
}

// Insert an ItemStack into a persistent hopper, merging existing stacks first.
// Returns leftover count (0 if fully inserted).
fn hopper_insert_stack(s: Store&, hopper_idx: i64, stack: item::ItemStack) -> u8 {
    if hopper_idx < 0 || hopper_idx >= s.hoppers.len
        || !s.hoppers[hopper_idx].active || item::is_empty(stack) {
        return stack.count;
    }
    let max_st = item::props(stack.item_id).max_stack as i32;
    if max_st <= 0 { return stack.count; }
    var rem = stack.count as i32;
    for i in HOPPER_SLOTS {
        if !item::is_empty(s.hoppers[hopper_idx].slots[i])
            && s.hoppers[hopper_idx].slots[i].item_id == stack.item_id
            && s.hoppers[hopper_idx].slots[i].durability == stack.durability
            && s.hoppers[hopper_idx].slots[i].potion_id == stack.potion_id
            && s.hoppers[hopper_idx].slots[i].count < max_st {
            let space = max_st - s.hoppers[hopper_idx].slots[i].count;
            let add = if rem < space { rem } else { space };
            s.hoppers[hopper_idx].slots[i].count = (s.hoppers[hopper_idx].slots[i].count + add) as u8;
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    for i in HOPPER_SLOTS {
        if item::is_empty(s.hoppers[hopper_idx].slots[i]) {
            let add = if rem < max_st { rem } else { max_st };
            s.hoppers[hopper_idx].slots[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      add as u8,
                durability: stack.durability,
                potion_id:  stack.potion_id,
            };
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    return rem as u8;
}

fn dispenser_occupied_slots(s: Store&, dispenser_idx: i64) -> i32 {
    if dispenser_idx < 0 || dispenser_idx >= s.dispensers.len || !s.dispensers[dispenser_idx].active { return 0; }
    var c: i32 = 0;
    for i in DISPENSER_SLOTS {
        if !item::is_empty(s.dispensers[dispenser_idx].slots[i]) { c++; }
    }
    return c;
}

fn dispenser_get_slot(s: Store&, dispenser_idx: i64, slot: i32) -> item::ItemStack {
    if dispenser_idx < 0 || dispenser_idx >= s.dispensers.len || !s.dispensers[dispenser_idx].active {
        return item::empty_stack();
    }
    if slot < 0 || slot >= DISPENSER_SLOTS { return item::empty_stack(); }
    return s.dispensers[dispenser_idx].slots[slot];
}

fn dispenser_set_slot(s: Store&, dispenser_idx: i64, slot: i32, stack: item::ItemStack) -> bool {
    if dispenser_idx < 0 || dispenser_idx >= s.dispensers.len || !s.dispensers[dispenser_idx].active { return false; }
    if slot < 0 || slot >= DISPENSER_SLOTS { return false; }
    s.dispensers[dispenser_idx].slots[slot] = stack;
    s.dirty = true;
    return true;
}

// Insert an ItemStack into a persistent dispenser/dropper, merging existing stacks first.
// Returns leftover count (0 if fully inserted).
fn dispenser_insert_stack(s: Store&, dispenser_idx: i64, stack: item::ItemStack) -> u8 {
    if dispenser_idx < 0 || dispenser_idx >= s.dispensers.len
        || !s.dispensers[dispenser_idx].active || item::is_empty(stack) {
        return stack.count;
    }
    let max_st = item::props(stack.item_id).max_stack as i32;
    if max_st <= 0 { return stack.count; }
    var rem = stack.count as i32;
    for i in DISPENSER_SLOTS {
        if !item::is_empty(s.dispensers[dispenser_idx].slots[i])
            && s.dispensers[dispenser_idx].slots[i].item_id == stack.item_id
            && s.dispensers[dispenser_idx].slots[i].durability == stack.durability
            && s.dispensers[dispenser_idx].slots[i].potion_id == stack.potion_id
            && s.dispensers[dispenser_idx].slots[i].count < max_st {
            let space = max_st - s.dispensers[dispenser_idx].slots[i].count;
            let add = if rem < space { rem } else { space };
            s.dispensers[dispenser_idx].slots[i].count = (s.dispensers[dispenser_idx].slots[i].count + add) as u8;
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    for i in DISPENSER_SLOTS {
        if item::is_empty(s.dispensers[dispenser_idx].slots[i]) {
            let add = if rem < max_st { rem } else { max_st };
            s.dispensers[dispenser_idx].slots[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      add as u8,
                durability: stack.durability,
                potion_id:  stack.potion_id,
            };
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    return rem as u8;
}
