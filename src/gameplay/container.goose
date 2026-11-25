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
    x:          i32             = 0,
    y:          i32             = 0,
    z:          i32             = 0,
    active:     bool            = true,
    kind:       FurnaceKind     = FurnaceKind.Regular,
    input:      item::ItemStack = item::ItemStack {},
    fuel:       item::ItemStack = item::ItemStack {},
    output:     item::ItemStack = item::ItemStack {},
    burn_ticks: i32             = 0,
    burn_max:   i32             = 0,
    cook_ticks: i32             = 0,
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

fn find_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.furnaces.len {
        if s.furnaces[i].active && s.furnaces[i].x == x && s.furnaces[i].y == y && s.furnaces[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_furnace_kind(s, x, y, z, FurnaceKind.Regular);
}

fn ensure_furnace_kind(s: Store&, x: i32, y: i32, z: i32, kind: FurnaceKind) -> i64 {
    let idx = find_furnace(s, x, y, z);
    if idx >= 0 {
        s.furnaces[idx].kind = kind;
        return idx;
    }
    for i in s.furnaces.len {
        if !s.furnaces[i].active {
            s.furnaces[i] = FurnaceData { x: x, y: y, z: z, kind: kind };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.furnaces.len;
    s.furnaces.push(FurnaceData { x: x, y: y, z: z, kind: kind });
    s.dirty = true;
    return nidx;
}

fn remove_furnace(s: Store&, x: i32, y: i32, z: i32) -> bool {
    let idx = find_furnace(s, x, y, z);
    if idx < 0 { return false; }
    s.furnaces[idx].active = false;
    s.dirty = true;
    return true;
}

// Blast-furnace-eligible ore/metal smelting recipes.
fn smelt_ore_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_RAW_IRON || is_named(input_id, "minecraft:iron_ore") || is_named(input_id, "minecraft:deepslate_iron_ore") {
        return item::ITEM_IRON_INGOT;
    }
    if input_id == item::ITEM_RAW_GOLD || is_named(input_id, "minecraft:gold_ore") || is_named(input_id, "minecraft:deepslate_gold_ore") {
        return item::ITEM_GOLD_INGOT;
    }
    if is_named(input_id, "minecraft:raw_copper") || is_named(input_id, "minecraft:copper_ore") || is_named(input_id, "minecraft:deepslate_copper_ore") {
        return item::id_by_name("minecraft:copper_ingot");
    }
    if is_named(input_id, "minecraft:ancient_debris") {
        return item::id_by_name("minecraft:netherite_scrap");
    }
    return item::ITEM_AIR;
}

// Smoker-eligible food cooking recipes.
fn smelt_food_result(input_id: u16) -> u16 {
    if is_named(input_id, "minecraft:beef") { return item::ITEM_COOKED_BEEF; }
    if is_named(input_id, "minecraft:porkchop") { return item::id_by_name("minecraft:cooked_porkchop"); }
    if is_named(input_id, "minecraft:chicken") { return item::id_by_name("minecraft:cooked_chicken"); }
    if is_named(input_id, "minecraft:mutton") { return item::id_by_name("minecraft:cooked_mutton"); }
    if is_named(input_id, "minecraft:rabbit") { return item::id_by_name("minecraft:cooked_rabbit"); }
    if is_named(input_id, "minecraft:cod") { return item::id_by_name("minecraft:cooked_cod"); }
    if is_named(input_id, "minecraft:salmon") { return item::id_by_name("minecraft:cooked_salmon"); }
    if is_named(input_id, "minecraft:potato") { return item::id_by_name("minecraft:baked_potato"); }
    if is_named(input_id, "minecraft:kelp") { return item::id_by_name("minecraft:dried_kelp"); }
    return item::ITEM_AIR;
}

// General block/misc smelting recipes (Regular furnace only).
fn smelt_misc_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_SAND { return item::ITEM_GLASS; }
    if input_id == item::ITEM_COBBLESTONE { return item::ITEM_STONE; }
    if input_id == item::ITEM_STONE { return item::id_by_name("minecraft:smooth_stone"); }
    if input_id == item::ITEM_OAK_LOG
        || is_named(input_id, "minecraft:spruce_log")
        || is_named(input_id, "minecraft:birch_log")
        || is_named(input_id, "minecraft:jungle_log")
        || is_named(input_id, "minecraft:acacia_log")
        || is_named(input_id, "minecraft:dark_oak_log") {
        return named_or("minecraft:charcoal", item::ITEM_COAL);
    }
    if is_named(input_id, "minecraft:clay_ball") { return item::id_by_name("minecraft:brick"); }
    if is_named(input_id, "minecraft:netherrack") { return item::id_by_name("minecraft:nether_brick"); }
    if is_named(input_id, "minecraft:cactus") { return item::id_by_name("minecraft:green_dye"); }
    if is_named(input_id, "minecraft:wet_sponge") { return item::id_by_name("minecraft:sponge"); }
    return item::ITEM_AIR;
}

fn smelt_result(input_id: u16) -> u16 {
    let ore = smelt_ore_result(input_id);
    if ore != item::ITEM_AIR { return ore; }
    let food = smelt_food_result(input_id);
    if food != item::ITEM_AIR { return food; }
    return smelt_misc_result(input_id);
}

fn smelt_result_for_kind(input_id: u16, kind: FurnaceKind) -> u16 {
    return match kind {
        Regular => smelt_result(input_id),
        BlastFurnace => smelt_ore_result(input_id),
        Smoker => smelt_food_result(input_id),
    };
}

// Vanilla fuel burn durations in ticks (20 ticks/sec).
fn fuel_burn_ticks(fuel_id: u16) -> i32 {
    if fuel_id == item::ITEM_AIR { return 0; }
    if is_named(fuel_id, "minecraft:lava_bucket") { return 20000; }
    if is_named(fuel_id, "minecraft:coal_block") { return 16000; }
    if is_named(fuel_id, "minecraft:dried_kelp_block") { return 4000; }
    if is_named(fuel_id, "minecraft:blaze_rod") { return 2400; }
    if fuel_id == item::ITEM_COAL || is_named(fuel_id, "minecraft:charcoal") { return 1600; }
    if fuel_id == item::ITEM_OAK_LOG
        || fuel_id == item::ITEM_OAK_PLANKS
        || fuel_id == item::ITEM_CRAFTING_TABLE
        || fuel_id == item::ITEM_CHEST
        || is_named(fuel_id, "minecraft:spruce_log")
        || is_named(fuel_id, "minecraft:birch_log")
        || is_named(fuel_id, "minecraft:spruce_planks")
        || is_named(fuel_id, "minecraft:birch_planks")
        || is_named(fuel_id, "minecraft:oak_fence")
        || is_named(fuel_id, "minecraft:oak_stairs")
        || is_named(fuel_id, "minecraft:bookshelf") {
        return 300;
    }
    if fuel_id == item::ITEM_WOODEN_SWORD
        || fuel_id == item::ITEM_WOODEN_PICKAXE
        || fuel_id == item::ITEM_WOODEN_AXE
        || fuel_id == item::ITEM_WOODEN_SHOVEL
        || is_named(fuel_id, "minecraft:wooden_hoe")
        || is_named(fuel_id, "minecraft:bow") {
        return 200;
    }
    if is_named(fuel_id, "minecraft:oak_slab") { return 150; }
    if fuel_id == item::ITEM_STICK
        || is_named(fuel_id, "minecraft:oak_sapling")
        || is_named(fuel_id, "minecraft:white_wool")
        || is_named(fuel_id, "minecraft:bowl")
        || is_named(fuel_id, "minecraft:bamboo") {
        return 100;
    }
    return 0;
}

fn can_accept_output(out_stack: item::ItemStack, result_id: u16) -> bool {
    if result_id == item::ITEM_AIR { return false; }
    if item::is_empty(out_stack) { return true; }
    let max_st = item::props(result_id).max_stack;
    return out_stack.item_id == result_id && out_stack.count < max_st;
}

// Advance all active furnaces (regular, blast furnace, smoker) by 1 tick.
// Returns total number of items smelted this tick.
fn tick_furnaces(s: Store&) -> i32 {
    var smelted: i32 = 0;
    for &f in s.furnaces {
        if !f.active { continue; }
        let res_id = if !item::is_empty(f.input) { smelt_result_for_kind(f.input.item_id, f.kind) } else { item::ITEM_AIR };
        let can_smelt = can_accept_output(f.output, res_id);

        if f.burn_ticks > 0 {
            f.burn_ticks--;
        }
        if f.burn_ticks == 0 && can_smelt && !item::is_empty(f.fuel) {
            let bt = fuel_burn_ticks(f.fuel.item_id);
            if bt > 0 {
                f.burn_ticks = bt;
                f.burn_max = bt;
                if f.fuel.count <= 1 {
                    f.fuel = item::empty_stack();
                } else {
                    f.fuel.count--;
                }
                s.dirty = true;
            }
        }

        let target_ticks = cook_time_for(f.kind);
        if f.burn_ticks > 0 && can_smelt {
            f.cook_ticks++;
            if f.cook_ticks >= target_ticks {
                f.cook_ticks = 0;
                if f.input.count <= 1 {
                    f.input = item::empty_stack();
                } else {
                    f.input.count--;
                }
                if item::is_empty(f.output) {
                    f.output = item::ItemStack { item_id: res_id, count: 1 };
                } else {
                    f.output.count++;
                }
                smelted++;
                s.dirty = true;
            }
        } else {
            f.cook_ticks = 0;
        }
    }
    return smelted;
}

// --- LWC1 / LWC2 Binary Persistence ------------------------------------------------

fn write_stack(out: u8[>..]&, st: item::ItemStack) {
    binary::write_u16le(out, st.item_id);
    out.push(st.count);
}

fn read_stack(data: const u8[:], at: i64) -> item::ItemStack, bool {
    if at + 3 > data.len { return item::empty_stack(), false; }
    let iid, ok = binary::read_u16le(data, at);
    if !ok { return item::empty_stack(), false; }
    return item::ItemStack { item_id: iid, count: data[at + 2] }, true;
}

// LWC1 binary format: "LWC1"(4) | chest_count(u32le) | furnace_count(u32le) | payload_crc32(u32le) | payload
fn encode_lwc1(s: Store&, out: u8[>..]&) {
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in 27 { write_stack(payload, c.slots[i]); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        write_stack(payload, f.input);
        write_stack(payload, f.fuel);
        write_stack(payload, f.output);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
    }
    let crc = net::crc32(payload);
    out.append("LWC1");
    binary::write_u32le(out, c_cnt);
    binary::write_u32le(out, f_cnt);
    binary::write_u32le(out, crc);
    out.append(payload);
}

// LWC2 binary format extends LWC1 by storing the FurnaceKind byte for each furnace.
fn encode_lwc2(s: Store&, out: u8[>..]&) {
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in 27 { write_stack(payload, c.slots[i]); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        payload.push(furnace_kind_to_u8(f.kind));
        write_stack(payload, f.input);
        write_stack(payload, f.fuel);
        write_stack(payload, f.output);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
    }
    let crc = net::crc32(payload);
    out.append("LWC2");
    binary::write_u32le(out, c_cnt);
    binary::write_u32le(out, f_cnt);
    binary::write_u32le(out, crc);
    out.append(payload);
}

fn decode_lwc(data: const u8[:], s: Store&) -> bool {
    if data.len < 16 { return false; }
    let is_v1 = data[0..4] == "LWC1";
    let is_v2 = data[0..4] == "LWC2";
    if !is_v1 && !is_v2 { return false; }

    let c_cnt, ok1 = binary::read_u32le(data, 4);
    let f_cnt, ok2 = binary::read_u32le(data, 8);
    let expected_crc, ok3 = binary::read_u32le(data, 12);
    if !ok1 || !ok2 || !ok3 { return false; }
    let payload = data[16..];
    if net::crc32(payload) != expected_crc { return false; }

    var parsed = Store {};
    var off: i64 = 0;
    for _ in c_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        var ch = ChestData { x: x, y: y, z: z };
        for i in 27 {
            let st, ok = read_stack(payload, off);
            if !ok { return false; }
            ch.slots[i] = st;
            off += 3;
        }
        parsed.chests.push(ch);
    }
    for _ in f_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        var kind = FurnaceKind.Regular;
        if is_v2 {
            if off >= payload.len { return false; }
            kind = furnace_kind_from_u8(payload[off]);
            off++;
        }
        let inp, o1 = read_stack(payload, off);
        let fl, o2 = read_stack(payload, off + 3);
        let outp, o3 = read_stack(payload, off + 6);
        let bt, o4 = binary::read_i32le(payload, off + 9);
        let bm, o5 = binary::read_i32le(payload, off + 13);
        let ct, o6 = binary::read_i32le(payload, off + 17);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 { return false; }
        off += 21;
        parsed.furnaces.push(FurnaceData {
            x:          x,
            y:          y,
            z:          z,
            kind:       kind,
            input:      inp,
            fuel:       fl,
            output:     outp,
            burn_ticks: bt,
            burn_max:   bm,
            cook_ticks: ct,
        });
    }
    if off != payload.len { return false; }
    s.chests.clear();
    for c in parsed.chests { s.chests.push(c); }
    s.furnaces.clear();
    for f in parsed.furnaces { s.furnaces.push(f); }
    s.dirty = false;
    return true;
}

fn decode_lwc1(data: const u8[:], s: Store&) -> bool {
    return decode_lwc(data, s);
}

fn save_file(dir: const u8[:], s: Store&) -> bool {
    make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var buf: u8[>..] = [];
    encode_lwc2(s, buf);
    let ok = write_file_atomic(path, buf);
    if ok { s.dirty = false; }
    return ok;
}

fn load_file(dir: const u8[:], s: Store&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    return decode_lwc(raw, s);
}
