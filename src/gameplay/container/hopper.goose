// Vanilla Hopper container & 8-tick transfer engine (chest & furnace routing + redstone lock).
//
// Public invariants:
// - Hoppers (`5` slots) and dispensers/droppers (`9` slots) are keyed by `(x, y, z)` with inactive-slot reuse and `s.dirty` tracking.
// - Transfer cadence is bounded by `HOPPER_TRANSFER_COOLDOWN = 8` ticks (2.5 items/sec); redstone-locked hoppers perform no transfers.
// - `hopper_insert_one` rejects `ITEM_AIR` and merges matching `(item_id, durability)` stacks before filling empty slots.
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;
import gameplay.container.furnace;

const HOPPER_TRANSFER_COOLDOWN: i32 = 8; // 8 game ticks = 2.5 items/sec

// HopperData is defined in gameplay.container.types so container::Store owns persistent hoppers.

fn find_hopper(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.hoppers.len {
        if s.hoppers[i].active && s.hoppers[i].x == x && s.hoppers[i].y == y && s.hoppers[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_hopper(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_hopper(s, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.hoppers.len {
        if !s.hoppers[i].active {
            s.hoppers[i] = HopperData { x: x, y: y, z: z };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.hoppers.len;
    s.hoppers.push(HopperData { x: x, y: y, z: z });
    s.dirty = true;
    return nidx;
}

fn remove_hopper(s: Store&, x: i32, y: i32, z: i32) -> bool {
    let idx = find_hopper(s, x, y, z);
    if idx < 0 { return false; }
    s.hoppers[idx].active = false;
    s.dirty = true;
    return true;
}

fn find_dispenser(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.dispensers.len {
        if s.dispensers[i].active && s.dispensers[i].x == x && s.dispensers[i].y == y && s.dispensers[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_dispenser(s: Store&, x: i32, y: i32, z: i32, is_dropper: bool) -> i64 {
    let idx = find_dispenser(s, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.dispensers.len {
        if !s.dispensers[i].active {
            s.dispensers[i] = DispenserData { x: x, y: y, z: z, is_dropper: is_dropper };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.dispensers.len;
    s.dispensers.push(DispenserData { x: x, y: y, z: z, is_dropper: is_dropper });
    s.dirty = true;
    return nidx;
}

fn remove_dispenser(s: Store&, x: i32, y: i32, z: i32) -> bool {
    let idx = find_dispenser(s, x, y, z);
    if idx < 0 { return false; }
    s.dispensers[idx].active = false;
    s.dirty = true;
    return true;
}

// Insert a single item into a hopper (merges existing stack first, then first empty slot).
fn hopper_insert_one(h: HopperData&, item_id: u16, durability: i16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let max_st = item::props(item_id).max_stack as i32;
    for i in 5 {
        if h.slots[i].item_id == item_id && h.slots[i].durability == durability
            && h.slots[i].count < max_st {
            h.slots[i].count++;
            return true;
        }
    }
    for i in 5 {
        if item::is_empty(h.slots[i]) {
            h.slots[i] = item::ItemStack { item_id: item_id, count: 1, durability: durability };
            return true;
        }
    }
    return false;
}

// Find index of first non-empty hopper slot, or -1.
fn hopper_first_non_empty(h: HopperData&) -> i32 {
    for i in 5 {
        if !item::is_empty(h.slots[i]) { return i as i32; }
    }
    return -1;
}

// Pull 1 item from a chest into this hopper (ignores cooldown; caller enforces cooldown).
fn hopper_pull_from_chest(s: Store&, h: HopperData&, chest_idx: i64) -> bool {
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active { return false; }
    for i in 27 {
        let st = s.chests[chest_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one(h, st.item_id, st.durability) {
            if st.count <= 1 {
                s.chests[chest_idx].slots[i] = item::empty_stack();
            } else {
                s.chests[chest_idx].slots[i].count--;
            }
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Push 1 item from this hopper into a chest.
fn hopper_push_to_chest(s: Store&, h: HopperData&, chest_idx: i64) -> bool {
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active { return false; }
    for i in 5 {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        let rem = chest_insert_stack(s, chest_idx, item::ItemStack {
            item_id:    st.item_id,
            count:      1,
            durability: st.durability,
        });
        if rem == 0 {
            if st.count <= 1 {
                h.slots[i] = item::empty_stack();
            } else {
                h.slots[i].count--;
            }
            return true;
        }
    }
    return false;
}

// Pull 1 item from a persistent dispenser/dropper into this hopper.
fn hopper_pull_from_dispenser(s: Store&, h: HopperData&, disp_idx: i64) -> bool {
    if disp_idx < 0 || disp_idx >= s.dispensers.len || !s.dispensers[disp_idx].active { return false; }
    for i in DISPENSER_SLOTS {
        let st = s.dispensers[disp_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one(h, st.item_id, st.durability) {
            if st.count <= 1 {
                s.dispensers[disp_idx].slots[i] = item::empty_stack();
            } else {
                s.dispensers[disp_idx].slots[i].count--;
            }
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Push 1 item from this hopper into a persistent dispenser/dropper.
fn hopper_push_to_dispenser(s: Store&, h: HopperData&, disp_idx: i64) -> bool {
    if disp_idx < 0 || disp_idx >= s.dispensers.len || !s.dispensers[disp_idx].active { return false; }
    for i in HOPPER_SLOTS {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        let rem = dispenser_insert_stack(s, disp_idx, item::ItemStack {
            item_id:    st.item_id,
            count:      1,
            durability: st.durability,
        });
        if rem == 0 {
            if st.count <= 1 {
                h.slots[i] = item::empty_stack();
            } else {
                h.slots[i].count--;
            }
            return true;
        }
    }
    return false;
}

// Push 1 item from hopper into a furnace (top -> input slot; side -> fuel slot).
fn hopper_push_to_furnace(s: Store&, h: HopperData&, furnace_idx: i64, from_side: bool) -> bool {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return false; }
    for i in 5 {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        if from_side {
            // Vanilla Java 26.3 AbstractFurnaceBlockEntity: side insertion accepts valid fuel or empty bucket into empty fuel slot
            let is_empty_bucket = is_named(st.item_id, "minecraft:bucket");
            let cur = s.furnaces[furnace_idx].fuel;
            if fuel_burn_ticks(st.item_id) <= 0 && !(is_empty_bucket && item::is_empty(cur)) { continue; }
            let max_st = item::props(st.item_id).max_stack;
            if item::is_empty(cur) {
                s.furnaces[furnace_idx].fuel = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability };
            } else if cur.item_id == st.item_id && cur.count < max_st {
                s.furnaces[furnace_idx].fuel.count++;
            } else {
                continue;
            }
        } else {
            let cur = s.furnaces[furnace_idx].input;
            let max_st = item::props(st.item_id).max_stack;
            if item::is_empty(cur) {
                s.furnaces[furnace_idx].input = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability };
            } else if cur.item_id == st.item_id && cur.count < max_st {
                s.furnaces[furnace_idx].input.count++;
            } else {
                continue;
            }
        }
        if st.count <= 1 {
            h.slots[i] = item::empty_stack();
        } else {
            h.slots[i].count--;
        }
        s.dirty = true;
        return true;
    }
    return false;
}

// Pull 1 item from a furnace output slot (or an empty bucket left in the fuel slot) into this hopper.
fn hopper_pull_from_furnace(s: Store&, h: HopperData&, furnace_idx: i64) -> bool {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return false; }
    let out = s.furnaces[furnace_idx].output;
    if !item::is_empty(out) && hopper_insert_one(h, out.item_id, out.durability) {
        if out.count <= 1 {
            s.furnaces[furnace_idx].output = item::empty_stack();
        } else {
            s.furnaces[furnace_idx].output.count--;
        }
        s.dirty = true;
        return true;
    }
    let fl = s.furnaces[furnace_idx].fuel;
    if !item::is_empty(fl) && (is_named(fl.item_id, "minecraft:bucket") || is_named(fl.item_id, "minecraft:water_bucket"))
        && hopper_insert_one(h, fl.item_id, fl.durability) {
        if fl.count <= 1 {
            s.furnaces[furnace_idx].fuel = item::empty_stack();
        } else {
            s.furnaces[furnace_idx].fuel.count--;
        }
        s.dirty = true;
        return true;
    }
    return false;
}

// Advance a hopper by 1 tick with vanilla's 8-tick transfer cooldown and redstone lock.
// Returns number of transfers performed this tick (0..2).
fn tick_hopper_chests(s: Store&, h: HopperData&, src_chest: i64, dst_chest: i64) -> i32 {
    if !h.active { return 0; }
    if h.cooldown_ticks > 0 {
        h.cooldown_ticks--;
    }
    if h.locked || h.cooldown_ticks > 0 { return 0; }

    var moved: i32 = 0;
    if dst_chest >= 0 && hopper_push_to_chest(s, h, dst_chest) {
        moved++;
    }
    if src_chest >= 0 && hopper_pull_from_chest(s, h, src_chest) {
        moved++;
    }
    if moved > 0 {
        h.cooldown_ticks = HOPPER_TRANSFER_COOLDOWN;
    }
    return moved;
}
