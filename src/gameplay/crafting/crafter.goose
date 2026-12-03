// Vanilla Crafter automated 3x3 workstation (disabled slot bitmask, comparator signal, redstone pulse).
//
// Public invariants:
// - Fixed 9-slot grid with `disabled_mask` bits `0..8`; out-of-range slot indices (`< 0 || >= 9`) are treated as disabled.
// - Only empty slots may toggle disabled state; comparator output is always bounded in `[0..9]`.
// - `crafter_pulse` crafts strictly on rising redstone edges (`!was_powered && redstone_powered`).
namespace crafting;

import std;
import gameplay.item;
import gameplay.crafting.matcher;

struct CrafterData {
    slots:         item::ItemStack[9] = [item::ItemStack {}; 9],
    disabled_mask: u16                = 0, // bits 0..8
    powered:       bool               = false,
}

fn crafter_is_slot_disabled(c: CrafterData&, slot: i32) -> bool {
    if slot < 0 || slot >= 9 { return true; }
    return (c.disabled_mask & ((1 as u16) << slot)) != 0;
}

// Vanilla rule: only empty slots can be toggled disabled/enabled.
fn crafter_toggle_slot(c: CrafterData&, slot: i32) -> bool {
    if slot < 0 || slot >= 9 { return false; }
    if !item::is_empty(c.slots[slot]) { return false; }
    c.disabled_mask = c.disabled_mask ^ ((1 as u16) << slot);
    return true;
}

// Vanilla comparator output (0..9): number of slots that are either occupied or disabled.
fn crafter_comparator_signal(c: CrafterData&) -> i32 {
    var sig: i32 = 0;
    for i in 9 {
        if crafter_is_slot_disabled(c, i as i32) || !item::is_empty(c.slots[i]) {
            sig++;
        }
    }
    return sig;
}

// Vanilla Crafter hopper insertion: prefer first empty enabled slot, otherwise smallest
// non-full matching enabled stack.
fn crafter_insert_one(c: CrafterData&, item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let max_st = item::props(item_id).max_stack as i32;
    var best_slot: i32 = -1;
    var best_cnt:  i32 = 999;

    for i in 9 {
        if crafter_is_slot_disabled(c, i as i32) { continue; }
        let st = c.slots[i];
        if item::is_empty(st) {
            c.slots[i] = item::ItemStack { item_id: item_id, count: 1 };
            return true;
        }
        if st.item_id == item_id && st.count < max_st && st.count < best_cnt {
            best_cnt = st.count;
            best_slot = i as i32;
        }
    }
    if best_slot >= 0 {
        c.slots[best_slot].count++;
        return true;
    }
    return false;
}

// Vanilla container remainder item left behind in a crafting slot (e.g., milk_bucket -> bucket).
fn crafter_remaining_item(item_id: u16) -> u16 {
    if item_id == item::ITEM_AIR { return item::ITEM_AIR; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:milk_bucket" || name == "minecraft:water_bucket"
        || name == "minecraft:lava_bucket" || name == "minecraft:powder_snow_bucket" {
        return item::id_by_name("minecraft:bucket");
    }
    if name == "minecraft:honey_bottle" || name == "minecraft:dragon_breath" {
        return item::id_by_name("minecraft:glass_bottle");
    }
    return item::ITEM_AIR;
}

// Trigger automated crafting on rising-edge redstone pulse, preserving vanilla remaining items.
fn crafter_pulse(c: CrafterData&, redstone_powered: bool) -> item::ItemStack, bool {
    let rising = redstone_powered && !c.powered;
    c.powered = redstone_powered;
    if !rising { return item::empty_stack(), false; }
    var prev_ids: u16[9] = [0; 9];
    var prev_cnt: u8[9]  = [0; 9];
    for i in 9 {
        prev_ids[i] = c.slots[i].item_id;
        prev_cnt[i] = c.slots[i].count;
    }
    let out, ok = craft_once(c.slots, 3, 3);
    if ok {
        for i in 9 {
            if prev_cnt[i] == 1 && item::is_empty(c.slots[i]) {
                let rem = crafter_remaining_item(prev_ids[i]);
                if rem != item::ITEM_AIR {
                    c.slots[i] = item::ItemStack { item_id: rem, count: 1 };
                }
            }
        }
    }
    return out, ok;
}
