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
    dim:           i32                = 0,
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
// non-full matching enabled stack (matching item_id, durability, and potion_id).
fn crafter_insert_one_stack(c: CrafterData&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    let max_st = item::max_stack(stack.item_id) as i32;
    var best_slot: i32 = -1;
    var best_cnt:  i32 = 999;

    for i in 9 {
        if crafter_is_slot_disabled(c, i as i32) { continue; }
        let st = c.slots[i];
        if item::is_empty(st) {
            c.slots[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      1,
                durability: stack.durability,
                potion_id:  stack.potion_id,
            };
            return true;
        }
        if st.item_id == stack.item_id && st.durability == stack.durability
            && st.potion_id == stack.potion_id && st.count < max_st && st.count < best_cnt {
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

// Convenience wrapper for inserting a single default-metadata item by ID.
fn crafter_insert_one(c: CrafterData&, item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    return crafter_insert_one_stack(c, item::ItemStack { item_id: item_id, count: 1 });
}

// Lazily cached item IDs for vanilla crafting container remainders (zero per-call string/heap work).
var g_crafter_rem_inited:         bool = false;
var g_crafter_id_milk_bucket:     u16  = 0;
var g_crafter_id_water_bucket:    u16  = 0;
var g_crafter_id_lava_bucket:     u16  = 0;
var g_crafter_id_powder_snow_bkt: u16  = 0;
var g_crafter_id_bucket:          u16  = 0;
var g_crafter_id_honey_bottle:    u16  = 0;
var g_crafter_id_dragon_breath:   u16  = 0;
var g_crafter_id_glass_bottle:    u16  = 0;
var g_crafter_id_mushroom_stew:   u16  = 0;
var g_crafter_id_rabbit_stew:     u16  = 0;
var g_crafter_id_beetroot_soup:   u16  = 0;
var g_crafter_id_suspicious_stew: u16  = 0;
var g_crafter_id_bowl:            u16  = 0;

fn crafter_init_remainder_ids() {
    if g_crafter_rem_inited { return; }
    g_crafter_id_milk_bucket = item::id_by_name("minecraft:milk_bucket");
    g_crafter_id_water_bucket = item::id_by_name("minecraft:water_bucket");
    g_crafter_id_lava_bucket = item::id_by_name("minecraft:lava_bucket");
    g_crafter_id_powder_snow_bkt = item::id_by_name("minecraft:powder_snow_bucket");
    g_crafter_id_bucket = item::id_by_name("minecraft:bucket");
    g_crafter_id_honey_bottle = item::id_by_name("minecraft:honey_bottle");
    g_crafter_id_dragon_breath = item::id_by_name("minecraft:dragon_breath");
    g_crafter_id_glass_bottle = item::id_by_name("minecraft:glass_bottle");
    g_crafter_id_mushroom_stew = item::id_by_name("minecraft:mushroom_stew");
    g_crafter_id_rabbit_stew = item::id_by_name("minecraft:rabbit_stew");
    g_crafter_id_beetroot_soup = item::id_by_name("minecraft:beetroot_soup");
    g_crafter_id_suspicious_stew = item::id_by_name("minecraft:suspicious_stew");
    g_crafter_id_bowl = item::id_by_name("minecraft:bowl");
    g_crafter_rem_inited = true;
}

// Vanilla container remainder item left behind in a crafting slot (e.g., milk_bucket -> bucket,
// honey_bottle -> glass_bottle, stew/soup -> bowl).
fn crafter_remaining_item(item_id: u16) -> u16 {
    if item_id == item::ITEM_AIR { return item::ITEM_AIR; }
    if !g_crafter_rem_inited { crafter_init_remainder_ids(); }
    if item_id == g_crafter_id_milk_bucket || item_id == g_crafter_id_water_bucket
        || item_id == g_crafter_id_lava_bucket || item_id == g_crafter_id_powder_snow_bkt {
        return g_crafter_id_bucket;
    }
    if item_id == g_crafter_id_honey_bottle || item_id == g_crafter_id_dragon_breath {
        return g_crafter_id_glass_bottle;
    }
    if item_id == g_crafter_id_mushroom_stew || item_id == g_crafter_id_rabbit_stew
        || item_id == g_crafter_id_beetroot_soup || item_id == g_crafter_id_suspicious_stew {
        return g_crafter_id_bowl;
    }
    return item::ITEM_AIR;
}

// Facing direction offset matching vanilla Direction (0=Down, 1=Up, 2=North, 3=South, 4=West, 5=East).
fn crafter_facing_offset(facing: i32) -> i32, i32, i32 {
    if facing == 0 { return 0, -1, 0; }
    if facing == 1 { return 0, 1, 0; }
    if facing == 2 { return 0, 0, -1; }
    if facing == 3 { return 0, 0, 1; }
    if facing == 4 { return -1, 0, 0; }
    if facing == 5 { return 1, 0, 0; }
    return 0, 0, 0;
}

struct CrafterEjectResult {
    crafted:          bool               = false,
    output:           item::ItemStack    = item::ItemStack {},
    inserted_count:   u8                 = 0,
    drop:             item::ItemStack    = item::ItemStack {},
    remainder_drops:  item::ItemStack[9] = [item::ItemStack {}; 9],
    remainder_drop_n: i32                = 0,
    ejected_x:        i32                = 0,
    ejected_y:        i32                = 0,
    ejected_z:        i32                = 0,
    dim:              i32                = 0,
}

// Insert stack into a facing container's slots (merging existing stacks first, then empty slots).
// Returns the number of items inserted into `dst`.
fn crafter_insert_into_slots(dst: item::ItemStack[:], stack: item::ItemStack) -> u8 {
    if item::is_empty(stack) { return 0; }
    let max_st = item::max_stack(stack.item_id);
    var rem = stack.count;
    // Pass 1: merge into existing matching stacks with same durability and potion_id.
    for i in dst.len {
        if rem == 0 { break; }
        if !item::is_empty(dst[i]) && dst[i].item_id == stack.item_id
            && dst[i].durability == stack.durability
            && dst[i].potion_id == stack.potion_id && dst[i].count < max_st {
            let space = max_st - dst[i].count;
            let add = if rem < space { rem } else { space };
            dst[i].count += add;
            rem -= add;
        }
    }
    // Pass 2: fill empty slots.
    for i in dst.len {
        if rem == 0 { break; }
        if item::is_empty(dst[i]) {
            let add = if rem < max_st { rem } else { max_st };
            dst[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      add,
                durability: stack.durability,
                potion_id:  stack.potion_id,
            };
            rem -= add;
        }
    }
    return stack.count - rem;
}

// Eject a stack into a facing container (if present) and return (inserted_count, leftover_world_drop).
fn crafter_eject_stack(has_container: bool, dst: item::ItemStack[:], stack: item::ItemStack) -> u8, item::ItemStack {
    if item::is_empty(stack) { return 0, item::empty_stack(); }
    if !has_container { return 0, stack; }
    let ins = crafter_insert_into_slots(dst, stack);
    if ins >= stack.count { return stack.count, item::empty_stack(); }
    return ins, item::ItemStack {
        item_id:    stack.item_id,
        count:      stack.count - ins,
        durability: stack.durability,
        potion_id:  stack.potion_id,
    };
}

// Trigger automated crafting on rising-edge redstone pulse, preserving vanilla remaining items.
// Stacked-ingredient remainders are placed back into an enabled empty/matching grid slot when space allows;
// any overflow when all enabled slots are full cannot be returned via `(ItemStack, bool)` — callers needing
// overflow ejection (e.g. `world::redstone::devices`) should call `crafter_pulse_eject`.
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
    var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
    let out, ok, rem_cnt = craft_once_with_remainders(c.slots, 3, 3, rems[..]);
    if ok {
        if rem_cnt > 0 && !g_crafter_rem_inited { crafter_init_remainder_ids(); }
        var total_rems: i32 = if rem_cnt > 9 { 9 } else if rem_cnt < 0 { 0 } else { rem_cnt };
        var bowls_seen: i32 = 0;
        var bi:         i32 = 0;
        while bi < total_rems {
            if g_crafter_id_bowl != item::ITEM_AIR && rems[bi].item_id == g_crafter_id_bowl {
                bowls_seen++;
            }
            bi++;
        }
        // Fallback for crafter-only stew/soup bowl remainders not yet emitted by `crafting_remaining_item`.
        for i in 9 {
            let rem = crafter_remaining_item(prev_ids[i]);
            if rem == item::ITEM_AIR { continue; }
            if prev_cnt[i] == 1 && item::is_empty(c.slots[i]) {
                c.slots[i] = item::ItemStack { item_id: rem, count: 1 };
            } else if prev_cnt[i] > 1 && c.slots[i].count == prev_cnt[i] - 1 && rem == g_crafter_id_bowl {
                if bowls_seen > 0 {
                    bowls_seen--;
                } else if total_rems < 9 {
                    rems[total_rems] = item::ItemStack { item_id: rem, count: 1 };
                    total_rems++;
                }
            }
        }
        var ri: i32 = 0;
        while ri < total_rems {
            if !item::is_empty(rems[ri]) {
                let _ = crafter_insert_one_stack(c, rems[ri]);
            }
            ri++;
        }
    }
    return out, ok;
}

// Vanilla Crafter rising-edge pulse with facing container ejection and stacked-ingredient remainder ejection.
// - Single-item remainders (e.g. milk_bucket -> bucket in cake) stay in the emptied grid slot.
// - Stacked-item remainders (e.g. stacked honey_bottle -> glass_bottle) eject into `dst` or `remainder_drops`.
fn crafter_pulse_eject(
    c:                CrafterData&,
    redstone_powered: bool,
    cx:               i32,
    cy:               i32,
    cz:               i32,
    facing:           i32,
    has_container:    bool,
    dst:              item::ItemStack[:],
) -> CrafterEjectResult {
    var res = CrafterEjectResult { dim: c.dim };
    let rising = redstone_powered && !c.powered;
    c.powered = redstone_powered;
    if !rising { return res; }

    var prev_ids: u16[9] = [0; 9];
    var prev_cnt: u8[9]  = [0; 9];
    for i in 9 {
        prev_ids[i] = c.slots[i].item_id;
        prev_cnt[i] = c.slots[i].count;
    }

    var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
    let out, ok, rem_cnt = craft_once_with_remainders(c.slots, 3, 3, rems[..]);
    if !ok { return res; }

    let dx, dy, dz = crafter_facing_offset(facing);
    res.crafted = true;
    res.output = out;
    res.ejected_x = cx + dx;
    res.ejected_y = cy + dy;
    res.ejected_z = cz + dz;
    res.dim = c.dim;

    let ins, drop = crafter_eject_stack(has_container, dst, out);
    res.inserted_count = ins;
    res.drop = drop;

    if rem_cnt > 0 && !g_crafter_rem_inited { crafter_init_remainder_ids(); }
    var total_rems: i32 = if rem_cnt > 9 { 9 } else if rem_cnt < 0 { 0 } else { rem_cnt };
    var bowls_seen: i32 = 0;
    var bi:         i32 = 0;
    while bi < total_rems {
        if g_crafter_id_bowl != item::ITEM_AIR && rems[bi].item_id == g_crafter_id_bowl {
            bowls_seen++;
        }
        bi++;
    }
    // Fallback for crafter-only stew/soup bowl remainders not yet emitted by `crafting_remaining_item`.
    for i in 9 {
        let rem = crafter_remaining_item(prev_ids[i]);
        if rem == item::ITEM_AIR { continue; }
        if prev_cnt[i] == 1 && item::is_empty(c.slots[i]) {
            c.slots[i] = item::ItemStack { item_id: rem, count: 1 };
        } else if prev_cnt[i] > 1 && c.slots[i].count == prev_cnt[i] - 1 && rem == g_crafter_id_bowl {
            if bowls_seen > 0 {
                bowls_seen--;
            } else if total_rems < 9 {
                rems[total_rems] = item::ItemStack { item_id: rem, count: 1 };
                total_rems++;
            }
        }
    }
    var ri: i32 = 0;
    while ri < total_rems {
        let _, rem_drop = crafter_eject_stack(has_container, dst, rems[ri]);
        if !item::is_empty(rem_drop) && res.remainder_drop_n < 9 {
            res.remainder_drops[res.remainder_drop_n] = rem_drop;
            res.remainder_drop_n++;
        }
        ri++;
    }
    return res;
}

// Dimension-guarded sibling of `crafter_pulse_eject`. Rejects cross-dimension pulses (`c.dim != dim`).
fn crafter_pulse_eject_dim(
    c:                CrafterData&,
    redstone_powered: bool,
    dim:              i32,
    cx:               i32,
    cy:               i32,
    cz:               i32,
    facing:           i32,
    has_container:    bool,
    dst:              item::ItemStack[:],
) -> CrafterEjectResult {
    if c.dim != dim { return CrafterEjectResult { dim: dim }; }
    return crafter_pulse_eject(c, redstone_powered, cx, cy, cz, facing, has_container, dst);
}
