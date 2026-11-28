// Vanilla Crafter automated 3x3 workstation (disabled slot bitmask, comparator signal, redstone pulse).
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

// Trigger automated crafting on rising-edge redstone pulse.
fn crafter_pulse(c: CrafterData&, redstone_powered: bool) -> item::ItemStack, bool {
    let rising = redstone_powered && !c.powered;
    c.powered = redstone_powered;
    if !rising { return item::empty_stack(), false; }
    return craft_once(c.slots, 3, 3);
}
