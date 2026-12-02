// Edition-agnostic persistent Chest (single + double-chest helpers) &
// Furnace / Blast Furnace / Smoker smelting engine with LWC1/LWC2 binary persistence.
//
// Public invariants:
// - Fixed inline slot capacities (`CHEST=27`, `HOPPER=5`, `DISPENSER=9`, `CAMPFIRE=4`, `BOOKSHELF=6`, `SHULKER=27`).
// - `furnace_kind_from_u8` maps unknown discriminator bytes safely to `FurnaceKind.Regular`.
namespace container;

import std;
import os;
import binary;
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

struct HopperData {
    x:              i32                = 0,
    y:              i32                = 0,
    z:              i32                = 0,
    active:         bool               = true,
    locked:         bool               = false, // true when redstone-powered
    cooldown_ticks: i32                = 0,
    slots:          item::ItemStack[5] = [item::ItemStack {}; 5],
}

struct DispenserData {
    x:          i32                = 0,
    y:          i32                = 0,
    z:          i32                = 0,
    active:     bool               = true,
    is_dropper: bool               = false,
    slots:      item::ItemStack[9] = [item::ItemStack {}; 9],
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
}

struct JukeboxData {
    x:            i32  = 0,
    y:            i32  = 0,
    z:            i32  = 0,
    active:       bool = true,
    disc_item_id: u16  = 0,
}

struct LecternData {
    x:           i32  = 0,
    y:           i32  = 0,
    z:           i32  = 0,
    active:      bool = true,
    has_book:    bool = false,
    page:        i32  = 0,
    total_pages: i32  = 0,
}

struct ChiseledBookshelfData {
    x:                    i32                = 0,
    y:                    i32                = 0,
    z:                    i32                = 0,
    active:               bool               = true,
    slots:                item::ItemStack[6] = [item::ItemStack {}; 6],
    last_interacted_slot: i32                = -1,
}

struct DecoratedPotData {
    x:      i32             = 0,
    y:      i32             = 0,
    z:      i32             = 0,
    active: bool            = true,
    item:   item::ItemStack = item::ItemStack {},
}

struct ShulkerBoxData {
    x:      i32                 = 0,
    y:      i32                 = 0,
    z:      i32                 = 0,
    active: bool                = true,
    color:  u8                  = 0,
    slots:  item::ItemStack[27] = [item::ItemStack {}; 27],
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
    var rem = stack.count as i32;
    for i in HOPPER_SLOTS {
        if s.hoppers[hopper_idx].slots[i].item_id == stack.item_id
            && s.hoppers[hopper_idx].slots[i].durability == stack.durability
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
    var rem = stack.count as i32;
    for i in DISPENSER_SLOTS {
        if s.dispensers[dispenser_idx].slots[i].item_id == stack.item_id
            && s.dispensers[dispenser_idx].slots[i].durability == stack.durability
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
            };
            rem -= add;
            s.dirty = true;
            if rem <= 0 { return 0; }
        }
    }
    return rem as u8;
}

// --- Vanilla structure chest loot populator ----------------------------------------

const STRUCT_CHEST_DESERT_PYRAMID: i32 = 1;
const STRUCT_CHEST_JUNGLE_TEMPLE:  i32 = 2;
const STRUCT_CHEST_DUNGEON:        i32 = 3;
const STRUCT_CHEST_VILLAGE:        i32 = 4;

// Classify a world-generated structure chest from surrounding block state IDs and Y coordinate.
fn classify_structure_chest_kind(nearby_blocks: const u16[:], y: i32) -> i32 {
    var has_pyramid_marker = false;
    var has_sandstone = false;
    var has_spawner = false;
    var has_mossy = false;
    var has_jungle_marker = false;
    var has_village_marker = false;
    var bname: u8[>..] = [];

    for i in nearby_blocks.len {
        let blk = nearby_blocks[i];
        if blk == blocks::AIR { continue; }
        bname.clear();
        blocks::append_name(blk, bname);
        if bname == "minecraft:tnt"
            || bname == "minecraft:orange_terracotta"
            || bname == "minecraft:blue_terracotta"
            || bname == "minecraft:stone_pressure_plate" {
            has_pyramid_marker = true;
        } else if bname == "minecraft:sandstone"
            || bname == "minecraft:cut_sandstone"
            || bname == "minecraft:chiseled_sandstone"
            || bname == "minecraft:smooth_sandstone" {
            has_sandstone = true;
        } else if bname == "minecraft:spawner" {
            has_spawner = true;
        } else if bname == "minecraft:mossy_cobblestone" {
            has_mossy = true;
        } else if bname == "minecraft:chiseled_stone_bricks"
            || bname == "minecraft:dispenser"
            || bname == "minecraft:tripwire_hook"
            || bname == "minecraft:tripwire"
            || bname == "minecraft:sticky_piston"
            || bname == "minecraft:lever"
            || bname == "minecraft:vine"
            || bname == "minecraft:jungle_log"
            || bname == "minecraft:bamboo" {
            has_jungle_marker = true;
        } else if bname == "minecraft:oak_planks"
            || bname == "minecraft:spruce_planks"
            || bname == "minecraft:birch_planks"
            || bname == "minecraft:acacia_planks"
            || bname == "minecraft:oak_log"
            || bname == "minecraft:spruce_log"
            || bname == "minecraft:hay_block"
            || bname == "minecraft:bookshelf"
            || bname == "minecraft:crafting_table"
            || bname == "minecraft:furnace"
            || bname == "minecraft:dirt_path"
            || item::has_suffix(bname, "_bed")
            || item::has_suffix(bname, "_door") {
            has_village_marker = true;
        }
    }

    if has_pyramid_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_spawner { return STRUCT_CHEST_DUNGEON; }
    if has_mossy && has_jungle_marker { return STRUCT_CHEST_JUNGLE_TEMPLE; }
    if has_sandstone && !has_village_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_village_marker && y >= 55 { return STRUCT_CHEST_VILLAGE; }
    if has_mossy {
        return if y >= 58 { STRUCT_CHEST_JUNGLE_TEMPLE } else { STRUCT_CHEST_DUNGEON };
    }
    return STRUCT_CHEST_DUNGEON;
}

fn loot_rng_seed(seed: u64, x: i32, y: i32, z: i32) -> u64 {
    let ux = x as! u64;
    let uy = y as! u64;
    let uz = z as! u64;
    var h: u64 = seed ^ 0x9E3779B97F4A7C15;
    h = (h ^ (ux * 0xBF58476D1CE4E5B9)) * 0x94D049BB133111EB;
    h = (h ^ (uy * 0x94D049BB133111EB)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (uz * 0xD6E8FEB86659FD93)) * 0x9E3779B97F4A7C15;
    h ^= h >> 31;
    return if h == 0 { 0xCAFEBABE12345678 } else { h };
}

fn loot_rng_next(state: u64&) -> u64 {
    state += 0x9E3779B97F4A7C15;
    var z: u64 = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn loot_rng_range(state: u64&, lo: i32, hi: i32) -> i32 {
    if hi <= lo { return lo; }
    let span = (hi - lo + 1) as u64;
    return lo + ((loot_rng_next(state) % span) as i32);
}

fn loot_make_stack(name: const u8[:], fallback: u16, count: i32) -> item::ItemStack {
    let id = named_or(name, fallback);
    if id == item::ITEM_AIR { return item::empty_stack(); }
    let max_st = item::max_stack(id) as i32;
    var cnt = count;
    if cnt < 1 { cnt = 1; }
    if max_st > 0 && cnt > max_st { cnt = max_st; }
    return item::ItemStack { item_id: id, count: cnt as u8, durability: 0 };
}

fn roll_structure_loot_item(kind: i32, state: u64&) -> item::ItemStack {
    if kind == STRUCT_CHEST_DESERT_PYRAMID {
        let r = loot_rng_range(state, 0, 207);
        if r < 5 { return loot_make_stack("minecraft:diamond", item::ITEM_DIAMOND, loot_rng_range(state, 1, 3)); }
        if r < 10 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 3)); }
        if r < 25 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 2, 7)); }
        if r < 40 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        if r < 50 { return loot_make_stack("minecraft:golden_apple", item::ITEM_APPLE, 1); }
        if r < 52 { return loot_make_stack("minecraft:enchanted_golden_apple", item::ITEM_APPLE, 1); }
        if r < 62 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
        if r < 70 { return loot_make_stack("minecraft:iron_horse_armor", item::ITEM_IRON_INGOT, 1); }
        if r < 75 { return loot_make_stack("minecraft:golden_horse_armor", item::ITEM_GOLD_INGOT, 1); }
        if r < 78 { return loot_make_stack("minecraft:diamond_horse_armor", item::ITEM_DIAMOND, 1); }
        if r < 103 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 4, 6)); }
        if r < 128 { return loot_make_stack("minecraft:rotten_flesh", item::ITEM_BREAD, loot_rng_range(state, 3, 7)); }
        if r < 148 { return loot_make_stack("minecraft:gunpowder", item::ITEM_COAL, loot_rng_range(state, 1, 8)); }
        if r < 168 { return loot_make_stack("minecraft:sand", item::ITEM_SAND, loot_rng_range(state, 1, 8)); }
        if r < 188 { return loot_make_stack("minecraft:string", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
        return loot_make_stack("minecraft:spider_eye", item::ITEM_APPLE, loot_rng_range(state, 1, 3));
    }
    if kind == STRUCT_CHEST_JUNGLE_TEMPLE {
        let r = loot_rng_range(state, 0, 141);
        if r < 6 { return loot_make_stack("minecraft:diamond", item::ITEM_DIAMOND, loot_rng_range(state, 1, 3)); }
        if r < 12 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 3)); }
        if r < 30 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 2, 7)); }
        if r < 48 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        if r < 73 { return loot_make_stack("minecraft:bamboo", item::ITEM_STICK, loot_rng_range(state, 1, 3)); }
        if r < 98 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 4, 6)); }
        if r < 123 { return loot_make_stack("minecraft:rotten_flesh", item::ITEM_BREAD, loot_rng_range(state, 3, 7)); }
        if r < 131 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
        if r < 136 { return loot_make_stack("minecraft:iron_horse_armor", item::ITEM_IRON_INGOT, 1); }
        if r < 140 { return loot_make_stack("minecraft:golden_horse_armor", item::ITEM_GOLD_INGOT, 1); }
        return loot_make_stack("minecraft:diamond_horse_armor", item::ITEM_DIAMOND, 1);
    }
    if kind == STRUCT_CHEST_VILLAGE {
        let r = loot_rng_range(state, 0, 129);
        if r < 25 { return loot_make_stack("minecraft:bread", item::ITEM_BREAD, loot_rng_range(state, 1, 4)); }
        if r < 45 { return loot_make_stack("minecraft:apple", item::ITEM_APPLE, loot_rng_range(state, 1, 5)); }
        if r < 53 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 4)); }
        if r < 73 { return loot_make_stack("minecraft:wheat", item::ITEM_WHEAT, loot_rng_range(state, 1, 7)); }
        if r < 93 { return loot_make_stack("minecraft:potato", item::ITEM_APPLE, loot_rng_range(state, 1, 7)); }
        if r < 105 { return loot_make_stack("minecraft:oak_sapling", item::ITEM_OAK_LOG, loot_rng_range(state, 1, 3)); }
        if r < 115 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        return loot_make_stack("minecraft:oak_log", item::ITEM_OAK_LOG, loot_rng_range(state, 1, 5));
    }
    // STRUCT_CHEST_DUNGEON (3) / generic structure fallback
    let r = loot_rng_range(state, 0, 185);
    if r < 15 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 4)); }
    if r < 25 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 4)); }
    if r < 40 { return loot_make_stack("minecraft:redstone", item::ITEM_REDSTONE, loot_rng_range(state, 1, 4)); }
    if r < 58 { return loot_make_stack("minecraft:coal", item::ITEM_COAL, loot_rng_range(state, 1, 4)); }
    if r < 76 { return loot_make_stack("minecraft:bread", item::ITEM_BREAD, loot_rng_range(state, 1, 2)); }
    if r < 82 { return loot_make_stack("minecraft:golden_apple", item::ITEM_APPLE, 1); }
    if r < 102 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
    if r < 122 { return loot_make_stack("minecraft:string", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
    if r < 142 { return loot_make_stack("minecraft:gunpowder", item::ITEM_COAL, loot_rng_range(state, 1, 8)); }
    if r < 160 { return loot_make_stack("minecraft:wheat", item::ITEM_WHEAT, loot_rng_range(state, 1, 4)); }
    if r < 170 { return loot_make_stack("minecraft:bucket", item::ITEM_IRON_INGOT, 1); }
    if r < 178 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
    return loot_make_stack("minecraft:name_tag", item::ITEM_IRON_INGOT, 1);
}

// Deterministically populate 4-9 vanilla loot stacks into random distinct slots of a structure chest.
fn populate_structure_chest_loot(c: ChestData&, kind: i32, seed: u64) {
    var rng_state = loot_rng_seed(seed, c.x, c.y, c.z);
    let num_stacks = loot_rng_range(rng_state, 4, 9);
    var slot_order: i32[27] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8,
        9, 10, 11, 12, 13, 14, 15, 16, 17,
        18, 19, 20, 21, 22, 23, 24, 25, 26,
    ];
    for i in num_stacks {
        let j = loot_rng_range(rng_state, i, 26);
        let tmp = slot_order[i];
        slot_order[i] = slot_order[j];
        slot_order[j] = tmp;
        let st = roll_structure_loot_item(kind, rng_state);
        if !item::is_empty(st) {
            c.slots[slot_order[i]] = st;
        }
    }
}

// --- Furnace / Blast Furnace / Smoker helpers --------------------------------------
