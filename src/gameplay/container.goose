// Edition-agnostic persistent Chest (27-slot) & Furnace smelting engine with LWC1 binary persistence.
namespace container;

import std;
import os;
import binary;
import core.net;
import gameplay.item;

const FURNACE_COOK_TIME: i32 = 200; // 10 seconds at 20 Hz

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

fn find_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.furnaces.len {
        if s.furnaces[i].active && s.furnaces[i].x == x && s.furnaces[i].y == y && s.furnaces[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_furnace(s, x, y, z);
    if idx >= 0 { return idx; }
    let nidx = s.furnaces.len;
    s.furnaces.push(FurnaceData { x: x, y: y, z: z });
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

fn smelt_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_RAW_IRON { return item::ITEM_IRON_INGOT; }
    if input_id == item::ITEM_RAW_GOLD { return item::ITEM_GOLD_INGOT; }
    if input_id == item::ITEM_SAND { return item::ITEM_GLASS; }
    if input_id == item::ITEM_COBBLESTONE { return item::ITEM_STONE; }
    if input_id == item::ITEM_OAK_LOG { return item::ITEM_COAL; }
    return item::ITEM_AIR;
}

fn fuel_burn_ticks(fuel_id: u16) -> i32 {
    if fuel_id == item::ITEM_COAL { return 1600; }
    if fuel_id == item::ITEM_OAK_LOG || fuel_id == item::ITEM_OAK_PLANKS || fuel_id == item::ITEM_CRAFTING_TABLE || fuel_id == item::ITEM_CHEST {
        return 300;
    }
    if fuel_id == item::ITEM_STICK { return 100; }
    return 0;
}

fn can_accept_output(out_stack: item::ItemStack, result_id: u16) -> bool {
    if result_id == item::ITEM_AIR { return false; }
    if item::is_empty(out_stack) { return true; }
    let max_st = item::props(result_id).max_stack;
    return out_stack.item_id == result_id && out_stack.count < max_st;
}

// Advance all active furnaces by 1 tick. Returns number of items smelted this tick.
fn tick_furnaces(s: Store&) -> i32 {
    var smelted: i32 = 0;
    for &f in s.furnaces {
        if !f.active { continue; }
        let res_id = if !item::is_empty(f.input) { smelt_result(f.input.item_id) } else { item::ITEM_AIR };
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

        if f.burn_ticks > 0 && can_smelt {
            f.cook_ticks++;
            if f.cook_ticks >= FURNACE_COOK_TIME {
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

fn decode_lwc1(data: const u8[:], s: Store&) -> bool {
    if data.len < 16 || data[0..4] != "LWC1" { return false; }
    let c_cnt, ok1 = binary::read_u32le(data, 4);
    let f_cnt, ok2 = binary::read_u32le(data, 8);
    let expected_crc, ok3 = binary::read_u32le(data, 12);
    if !ok1 || !ok2 || !ok3 { return false; }
    let payload = data[16..];
    if net::crc32(payload) != expected_crc { return false; }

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
        s.chests.push(ch);
    }
    for _ in f_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        let inp, o1 = read_stack(payload, off);
        let fl, o2 = read_stack(payload, off + 3);
        let outp, o3 = read_stack(payload, off + 6);
        let bt, o4 = binary::read_i32le(payload, off + 9);
        let bm, o5 = binary::read_i32le(payload, off + 13);
        let ct, o6 = binary::read_i32le(payload, off + 17);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 { return false; }
        off += 21;
        s.furnaces.push(FurnaceData {
            x:          x,
            y:          y,
            z:          z,
            input:      inp,
            fuel:       fl,
            output:     outp,
            burn_ticks: bt,
            burn_max:   bm,
            cook_ticks: ct,
        });
    }
    s.dirty = false;
    return true;
}

fn save_file(dir: const u8[:], s: Store&) -> bool {
    make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var buf: u8[>..] = [];
    encode_lwc1(s, buf);
    let ok = write_file_atomic(path, buf);
    if ok { s.dirty = false; }
    return ok;
}

fn load_file(dir: const u8[:], s: Store&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    return decode_lwc1(raw, s);
}
