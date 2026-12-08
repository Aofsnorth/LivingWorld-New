// Vanilla Hopper container & 8-tick transfer engine (chest, barrel, dispenser, hopper, furnace,
// crafter & brewing stand routing + redstone lock).
//
// Public invariants:
// - Hoppers (`5` slots) and dispensers/droppers (`9` slots) are keyed by `(dim, x, y, z)` with inactive-slot reuse and `s.dirty` tracking.
// - Transfer cadence is bounded by `HOPPER_TRANSFER_COOLDOWN = 8` ticks (2.5 items/sec); redstone-locked hoppers perform no transfers.
// - `hopper_insert_one` / `hopper_insert_one_ex` reject `ITEM_AIR` and merge matching `(item_id, durability, potion_id)` stacks before filling empty slots.
// - Pushing into an empty hopper propagates vanilla cooldown (`8` if destination has not ticked yet this tick, `7` if it has).
// - Crafter insertion respects `disabled_mask`; Brewing Stand routing enforces Java 26.3 sided slots (top=ingredient, side=fuel/bottles, bottom=bottles).
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;
import gameplay.container.furnace;
import gameplay.container.workstation_brewing;
import gameplay.crafting.crafter;

const HOPPER_TRANSFER_COOLDOWN: i32 = 8; // 8 game ticks = 2.5 items/sec

enum HopperFace {
    Top,
    Side,
    Bottom,
}

// HopperData is defined in gameplay.container.types so container::Store owns persistent hoppers.

fn find_hopper_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.hoppers.len {
        if s.hoppers[i].active && s.hoppers[i].dim == dim && s.hoppers[i].x == x && s.hoppers[i].y == y && s.hoppers[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_hopper(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_hopper_dim(s, 0, x, y, z);
}

fn ensure_hopper_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_hopper_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.hoppers.len {
        if !s.hoppers[i].active {
            s.hoppers[i] = HopperData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.hoppers.len;
    s.hoppers.push(HopperData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_hopper(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_hopper_dim(s, 0, x, y, z);
}

fn remove_hopper_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_hopper_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.hoppers[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_hopper(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_hopper_dim(s, 0, x, y, z);
}

fn find_dispenser_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.dispensers.len {
        if s.dispensers[i].active && s.dispensers[i].dim == dim && s.dispensers[i].x == x && s.dispensers[i].y == y && s.dispensers[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_dispenser(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_dispenser_dim(s, 0, x, y, z);
}

fn ensure_dispenser_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, is_dropper: bool) -> i64 {
    let idx = find_dispenser_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.dispensers.len {
        if !s.dispensers[i].active {
            s.dispensers[i] = DispenserData { x: x, y: y, z: z, is_dropper: is_dropper, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.dispensers.len;
    s.dispensers.push(DispenserData { x: x, y: y, z: z, is_dropper: is_dropper, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_dispenser(s: Store&, x: i32, y: i32, z: i32, is_dropper: bool) -> i64 {
    return ensure_dispenser_dim(s, 0, x, y, z, is_dropper);
}

fn remove_dispenser_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_dispenser_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.dispensers[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_dispenser(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_dispenser_dim(s, 0, x, y, z);
}

// Insert a single item into a hopper preserving `durability` and `potion_id`
// (merges matching existing stack first, then first empty slot).
fn hopper_insert_one_ex(h: HopperData&, item_id: u16, durability: i16, potion_id: i16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let max_st = item::props(item_id).max_stack as i32;
    if max_st <= 0 { return false; }
    for i in 5 {
        if !item::is_empty(h.slots[i])
            && h.slots[i].item_id == item_id && h.slots[i].durability == durability
            && h.slots[i].potion_id == potion_id
            && h.slots[i].count < max_st {
            h.slots[i].count++;
            return true;
        }
    }
    for i in 5 {
        if item::is_empty(h.slots[i]) {
            h.slots[i] = item::ItemStack {
                item_id:    item_id,
                count:      1,
                durability: durability,
                potion_id:  potion_id,
            };
            return true;
        }
    }
    return false;
}

// Insert a single item into a hopper (merges existing stack first, then first empty slot).
fn hopper_insert_one(h: HopperData&, item_id: u16, durability: i16) -> bool {
    return hopper_insert_one_ex(h, item_id, durability, -1);
}

// Find index of first non-empty hopper slot, or -1.
fn hopper_first_non_empty(h: HopperData&) -> i32 {
    for i in 5 {
        if !item::is_empty(h.slots[i]) { return i as i32; }
    }
    return -1;
}

// Returns true when all 5 slots of the hopper are empty.
fn hopper_is_empty(h: HopperData&) -> bool {
    return hopper_first_non_empty(h) < 0;
}

// Apply vanilla Java 26.3 HopperBlockEntity.tryMoveInItem cooldown propagation when pushing into
// an empty destination hopper that is not already on cooldown:
// - If destination has NOT ticked yet this game tick: cooldown = 8 (will decrement to 7 when it ticks later this tick).
// - If destination HAS already ticked this game tick: cooldown = 7 (will decrement to 6 next tick).
fn hopper_propagate_empty_cooldown(dst: HopperData&, dst_was_empty: bool, dst_already_ticked: bool) {
    if dst_was_empty && dst.cooldown_ticks <= 0 {
        dst.cooldown_ticks = if dst_already_ticked {
            HOPPER_TRANSFER_COOLDOWN - 1
        } else {
            HOPPER_TRANSFER_COOLDOWN
        };
    }
}

// Push 1 item from source hopper (`src_idx`) into destination hopper (`dst_idx`) in `Store`,
// applying vanilla cooldown propagation when pushing into an empty hopper.
fn hopper_push_to_hopper(s: Store&, src_idx: i64, dst_idx: i64, dst_already_ticked: bool) -> bool {
    if src_idx < 0 || src_idx >= s.hoppers.len || !s.hoppers[src_idx].active { return false; }
    if dst_idx < 0 || dst_idx >= s.hoppers.len || !s.hoppers[dst_idx].active { return false; }
    if src_idx == dst_idx || s.hoppers[src_idx].dim != s.hoppers[dst_idx].dim { return false; }

    let dst_was_empty = hopper_is_empty(s.hoppers[dst_idx]);
    for i in HOPPER_SLOTS {
        let st = s.hoppers[src_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(s.hoppers[dst_idx], st.item_id, st.durability, st.potion_id) {
            if st.count <= 1 {
                s.hoppers[src_idx].slots[i] = item::empty_stack();
            } else {
                s.hoppers[src_idx].slots[i].count--;
            }
            hopper_propagate_empty_cooldown(s.hoppers[dst_idx], dst_was_empty, dst_already_ticked);
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Push 1 item from a hopper reference into destination hopper (`dst_idx`) in `Store`.
fn hopper_push_to_hopper_ref(s: Store&, h: HopperData&, dst_idx: i64, dst_already_ticked: bool) -> bool {
    if !h.active { return false; }
    if dst_idx < 0 || dst_idx >= s.hoppers.len || !s.hoppers[dst_idx].active { return false; }
    if h.dim != s.hoppers[dst_idx].dim { return false; }
    if h.x == s.hoppers[dst_idx].x && h.y == s.hoppers[dst_idx].y && h.z == s.hoppers[dst_idx].z {
        return false;
    }

    let dst_was_empty = hopper_is_empty(s.hoppers[dst_idx]);
    for i in HOPPER_SLOTS {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(s.hoppers[dst_idx], st.item_id, st.durability, st.potion_id) {
            if st.count <= 1 {
                h.slots[i] = item::empty_stack();
            } else {
                h.slots[i].count--;
            }
            hopper_propagate_empty_cooldown(s.hoppers[dst_idx], dst_was_empty, dst_already_ticked);
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Pull 1 item from source hopper (`src_idx`) into destination hopper (`dst_idx`) in `Store`.
fn hopper_pull_from_hopper(s: Store&, dst_idx: i64, src_idx: i64) -> bool {
    if dst_idx < 0 || dst_idx >= s.hoppers.len || !s.hoppers[dst_idx].active { return false; }
    if src_idx < 0 || src_idx >= s.hoppers.len || !s.hoppers[src_idx].active { return false; }
    if src_idx == dst_idx || s.hoppers[dst_idx].dim != s.hoppers[src_idx].dim { return false; }

    for i in HOPPER_SLOTS {
        let st = s.hoppers[src_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(s.hoppers[dst_idx], st.item_id, st.durability, st.potion_id) {
            if st.count <= 1 {
                s.hoppers[src_idx].slots[i] = item::empty_stack();
            } else {
                s.hoppers[src_idx].slots[i].count--;
            }
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Pull 1 item from source hopper (`src_idx`) into a hopper reference.
fn hopper_pull_from_hopper_ref(s: Store&, h: HopperData&, src_idx: i64) -> bool {
    if !h.active { return false; }
    if src_idx < 0 || src_idx >= s.hoppers.len || !s.hoppers[src_idx].active { return false; }
    if h.dim != s.hoppers[src_idx].dim { return false; }
    if h.x == s.hoppers[src_idx].x && h.y == s.hoppers[src_idx].y && h.z == s.hoppers[src_idx].z {
        return false;
    }

    for i in HOPPER_SLOTS {
        let st = s.hoppers[src_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(h, st.item_id, st.durability, st.potion_id) {
            if st.count <= 1 {
                s.hoppers[src_idx].slots[i] = item::empty_stack();
            } else {
                s.hoppers[src_idx].slots[i].count--;
            }
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Pull 1 item from a chest into this hopper (ignores cooldown; caller enforces cooldown).
fn hopper_pull_from_chest(s: Store&, h: HopperData&, chest_idx: i64) -> bool {
    if !h.active { return false; }
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active { return false; }
    if s.chests[chest_idx].dim != h.dim { return false; }
    for i in 27 {
        let st = s.chests[chest_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(h, st.item_id, st.durability, st.potion_id) {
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
    if !h.active { return false; }
    if chest_idx < 0 || chest_idx >= s.chests.len || !s.chests[chest_idx].active { return false; }
    if s.chests[chest_idx].dim != h.dim { return false; }
    for i in 5 {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        let rem = chest_insert_stack(s, chest_idx, item::ItemStack {
            item_id:    st.item_id,
            count:      1,
            durability: st.durability,
            potion_id:  st.potion_id,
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

// Pull 1 item from a barrel (standard 27-slot container stored in `s.chests`) into this hopper.
fn hopper_pull_from_barrel(s: Store&, h: HopperData&, barrel_idx: i64) -> bool {
    return hopper_pull_from_chest(s, h, barrel_idx);
}

// Push 1 item from this hopper into a barrel (standard 27-slot container stored in `s.chests`).
fn hopper_push_to_barrel(s: Store&, h: HopperData&, barrel_idx: i64) -> bool {
    return hopper_push_to_chest(s, h, barrel_idx);
}

// Pull 1 item from a persistent dispenser/dropper into this hopper.
fn hopper_pull_from_dispenser(s: Store&, h: HopperData&, disp_idx: i64) -> bool {
    if !h.active { return false; }
    if disp_idx < 0 || disp_idx >= s.dispensers.len || !s.dispensers[disp_idx].active { return false; }
    if s.dispensers[disp_idx].dim != h.dim { return false; }
    for i in DISPENSER_SLOTS {
        let st = s.dispensers[disp_idx].slots[i];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(h, st.item_id, st.durability, st.potion_id) {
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
    if !h.active { return false; }
    if disp_idx < 0 || disp_idx >= s.dispensers.len || !s.dispensers[disp_idx].active { return false; }
    if s.dispensers[disp_idx].dim != h.dim { return false; }
    for i in HOPPER_SLOTS {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        let rem = dispenser_insert_stack(s, disp_idx, item::ItemStack {
            item_id:    st.item_id,
            count:      1,
            durability: st.durability,
            potion_id:  st.potion_id,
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
    if !h.active { return false; }
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return false; }
    if s.furnaces[furnace_idx].dim != h.dim { return false; }
    for i in 5 {
        let st = h.slots[i];
        if item::is_empty(st) { continue; }
        let max_st = item::props(st.item_id).max_stack;
        if max_st <= 0 { continue; }
        if from_side {
            // Vanilla Java 26.3 AbstractFurnaceBlockEntity: side insertion accepts valid fuel or empty bucket into empty fuel slot
            let is_empty_bucket = is_named(st.item_id, "minecraft:bucket");
            let cur = s.furnaces[furnace_idx].fuel;
            if fuel_burn_ticks(st.item_id) <= 0 && !(is_empty_bucket && item::is_empty(cur)) { continue; }
            if item::is_empty(cur) {
                s.furnaces[furnace_idx].fuel = item::ItemStack {
                    item_id:    st.item_id,
                    count:      1,
                    durability: st.durability,
                    potion_id:  st.potion_id,
                };
            } else if cur.item_id == st.item_id && cur.durability == st.durability
                && cur.potion_id == st.potion_id && cur.count < max_st {
                s.furnaces[furnace_idx].fuel.count++;
            } else {
                continue;
            }
        } else {
            let cur = s.furnaces[furnace_idx].input;
            if item::is_empty(cur) {
                s.furnaces[furnace_idx].input = item::ItemStack {
                    item_id:    st.item_id,
                    count:      1,
                    durability: st.durability,
                    potion_id:  st.potion_id,
                };
                s.furnaces[furnace_idx].cook_ticks = 0;
            } else if cur.item_id == st.item_id && cur.durability == st.durability
                && cur.potion_id == st.potion_id && cur.count < max_st {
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
    if !h.active { return false; }
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return false; }
    if s.furnaces[furnace_idx].dim != h.dim { return false; }
    let out = s.furnaces[furnace_idx].output;
    if !item::is_empty(out) && hopper_insert_one_ex(h, out.item_id, out.durability, out.potion_id) {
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
        && hopper_insert_one_ex(h, fl.item_id, fl.durability, fl.potion_id) {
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

// Vanilla Java 26.3 Crafter hopper push: respects `disabled_mask`, preferring the first empty
// enabled slot (0..8), otherwise the enabled slot with the smallest non-full matching stack.
fn hopper_push_to_crafter(h: HopperData&, c: crafting::CrafterData&) -> bool {
    if !h.active || c.dim != h.dim { return false; }
    for hi in HOPPER_SLOTS {
        let st = h.slots[hi];
        if item::is_empty(st) { continue; }

        let max_st = item::props(st.item_id).max_stack as i32;
        if max_st <= 0 { continue; }
        var target_slot: i32 = -1;
        var best_cnt:    i32 = 999;

        for ci in 9 {
            if crafting::crafter_is_slot_disabled(c, ci as i32) { continue; }
            let cst = c.slots[ci];
            if item::is_empty(cst) {
                target_slot = ci as i32;
                break;
            }
            if cst.item_id == st.item_id && cst.durability == st.durability
                && cst.potion_id == st.potion_id
                && cst.count < max_st && cst.count < best_cnt {
                best_cnt = cst.count;
                target_slot = ci as i32;
            }
        }

        if target_slot >= 0 {
            if item::is_empty(c.slots[target_slot]) {
                c.slots[target_slot] = item::ItemStack {
                    item_id:    st.item_id,
                    count:      1,
                    durability: st.durability,
                    potion_id:  st.potion_id,
                };
            } else {
                c.slots[target_slot].count++;
            }
            if st.count <= 1 {
                h.slots[hi] = item::empty_stack();
            } else {
                h.slots[hi].count--;
            }
            return true;
        }
    }
    return false;
}

// Vanilla Java 26.3 Crafter hopper pull: extracts 1 item from crafting slots `0..8` in order.
fn hopper_pull_from_crafter(h: HopperData&, c: crafting::CrafterData&) -> bool {
    if !h.active || c.dim != h.dim { return false; }
    for ci in 9 {
        let st = c.slots[ci];
        if item::is_empty(st) { continue; }
        if hopper_insert_one_ex(h, st.item_id, st.durability, st.potion_id) {
            if st.count <= 1 {
                c.slots[ci] = item::empty_stack();
            } else {
                c.slots[ci].count--;
            }
            return true;
        }
    }
    return false;
}

// Vanilla Java 26.3 brewing stand ingredient predicate (BrewingStandBlockEntity slot 3).
fn is_brewing_ingredient(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    return is_named(item_id, "minecraft:nether_wart")
        || is_named(item_id, "minecraft:redstone")
        || is_named(item_id, "minecraft:glowstone_dust")
        || is_named(item_id, "minecraft:gunpowder")
        || is_named(item_id, "minecraft:dragon_breath")
        || is_named(item_id, "minecraft:fermented_spider_eye")
        || is_named(item_id, "minecraft:sugar")
        || is_named(item_id, "minecraft:rabbit_foot")
        || is_named(item_id, "minecraft:glistering_melon_slice")
        || is_named(item_id, "minecraft:spider_eye")
        || is_named(item_id, "minecraft:pufferfish")
        || is_named(item_id, "minecraft:magma_cream")
        || is_named(item_id, "minecraft:golden_carrot")
        || is_named(item_id, "minecraft:blaze_powder")
        || is_named(item_id, "minecraft:ghast_tear")
        || is_named(item_id, "minecraft:turtle_helmet")
        || is_named(item_id, "minecraft:phantom_membrane")
        || is_named(item_id, "minecraft:breeze_rod")
        || is_named(item_id, "minecraft:cobweb")
        || is_named(item_id, "minecraft:slime_block")
        || is_named(item_id, "minecraft:stone");
}

// Convert a hopper potion ItemStack into a BrewingStand PotionSlot (returns `ok = false` if not a bottle item).
fn hopper_stack_to_potion_slot(st: item::ItemStack) -> PotionSlot, bool {
    if is_named(st.item_id, "minecraft:glass_bottle") {
        return PotionSlot { kind: PotionKind.GlassBottle }, true;
    }
    let is_reg = is_named(st.item_id, "minecraft:potion");
    let is_spl = is_named(st.item_id, "minecraft:splash_potion");
    let is_lng = is_named(st.item_id, "minecraft:lingering_potion");
    if !is_reg && !is_spl && !is_lng {
        return PotionSlot {}, false;
    }
    let pid = if st.potion_id >= 0 { st.potion_id as i32 } else { st.durability as i32 };
    var ps = if pid >= 0 && pid < POTION_REGISTRY_COUNT {
        potion_slot_from_protocol_id(pid)
    } else {
        PotionSlot { kind: PotionKind.Water }
    };
    if ps.kind == PotionKind.Empty {
        ps.kind = PotionKind.Water;
    }
    ps.is_splash = is_spl;
    ps.is_lingering = is_lng;
    return ps, true;
}

// Convert a non-empty BrewingStand PotionSlot back into `(item_id, potion_id)` for hopper insertion.
fn hopper_potion_slot_to_item(ps: PotionSlot) -> u16, i16 {
    if ps.kind == PotionKind.Empty { return item::ITEM_AIR, 0; }
    if ps.kind == PotionKind.GlassBottle { return item::id_by_name("minecraft:glass_bottle"), -1; }
    let item_id = if ps.is_lingering {
        item::id_by_name("minecraft:lingering_potion")
    } else if ps.is_splash {
        item::id_by_name("minecraft:splash_potion")
    } else {
        item::id_by_name("minecraft:potion")
    };
    let pid = potion_protocol_id(ps);
    return item_id, if pid >= 0 { pid as i16 } else { 0 };
}

// Vanilla Java 26.3 Brewing Stand sided push:
// - `HopperFace.Top`: inserts valid brewing ingredients into slot 3 (`b.ingredient`).
// - `HopperFace.Side`: inserts `minecraft:blaze_powder` into slot 4 (`b.fuel`) or potion bottles into empty slots 0..2 (`b.bottles`).
// - `HopperFace.Bottom`: no insertion (hoppers cannot push upward into brewing stands).
fn hopper_push_to_brewing_stand(h: HopperData&, b: BrewingStandData&, face: HopperFace) -> bool {
    if !h.active || !b.active || b.dim != h.dim { return false; }
    if face == HopperFace.Bottom { return false; }

    for hi in HOPPER_SLOTS {
        let st = h.slots[hi];
        if item::is_empty(st) { continue; }

        if face == HopperFace.Top {
            if !is_brewing_ingredient(st.item_id) { continue; }
            let max_st = item::props(st.item_id).max_stack;
            if max_st <= 0 { continue; }
            if item::is_empty(b.ingredient) {
                b.ingredient = item::ItemStack {
                    item_id:    st.item_id,
                    count:      1,
                    durability: st.durability,
                    potion_id:  st.potion_id,
                };
            } else if b.ingredient.item_id == st.item_id
                && b.ingredient.durability == st.durability
                && b.ingredient.potion_id == st.potion_id
                && b.ingredient.count < max_st {
                b.ingredient.count++;
            } else {
                continue;
            }
            if st.count <= 1 {
                h.slots[hi] = item::empty_stack();
            } else {
                h.slots[hi].count--;
            }
            return true;
        }

        // Side insertion: blaze powder -> fuel slot 4; potion/splash/lingering bottles -> empty bottle slots 0..2
        if is_named(st.item_id, "minecraft:blaze_powder") {
            let max_st = item::props(st.item_id).max_stack;
            if max_st <= 0 { continue; }
            if item::is_empty(b.fuel) {
                b.fuel = item::ItemStack {
                    item_id:    st.item_id,
                    count:      1,
                    durability: st.durability,
                    potion_id:  st.potion_id,
                };
            } else if b.fuel.item_id == st.item_id && b.fuel.durability == st.durability
                && b.fuel.potion_id == st.potion_id && b.fuel.count < max_st {
                b.fuel.count++;
            } else {
                continue;
            }
            if st.count <= 1 {
                h.slots[hi] = item::empty_stack();
            } else {
                h.slots[hi].count--;
            }
            return true;
        }

        let ps, is_bottle = hopper_stack_to_potion_slot(st);
        if is_bottle {
            var empty_slot: i32 = -1;
            for bi in 3 {
                if b.bottles[bi].kind == PotionKind.Empty {
                    empty_slot = bi as i32;
                    break;
                }
            }
            if empty_slot >= 0 {
                b.bottles[empty_slot] = ps;
                if st.count <= 1 {
                    h.slots[hi] = item::empty_stack();
                } else {
                    h.slots[hi].count--;
                }
                return true;
            }
        }
    }
    return false;
}

// Vanilla Java 26.3 Brewing Stand bottom pull: extracts bottles from slots 0..2 in order
// (and any empty `minecraft:glass_bottle` remainder left in ingredient slot 3).
fn hopper_pull_from_brewing_stand(h: HopperData&, b: BrewingStandData&) -> bool {
    if !h.active || !b.active || b.dim != h.dim { return false; }

    for bi in 3 {
        if b.bottles[bi].kind == PotionKind.Empty { continue; }
        let item_id, pid = hopper_potion_slot_to_item(b.bottles[bi]);
        if item_id != item::ITEM_AIR && hopper_insert_one_ex(h, item_id, 0, pid) {
            b.bottles[bi] = PotionSlot {};
            return true;
        }
    }

    if !item::is_empty(b.ingredient) && is_named(b.ingredient.item_id, "minecraft:glass_bottle")
        && hopper_insert_one_ex(h, b.ingredient.item_id, b.ingredient.durability, b.ingredient.potion_id) {
        if b.ingredient.count <= 1 {
            b.ingredient = item::empty_stack();
        } else {
            b.ingredient.count--;
        }
        return true;
    }

    return false;
}

// Advance a hopper by 1 tick with vanilla's 8-tick transfer cooldown and redstone lock.
// Returns number of transfers performed this tick (0..2).
fn tick_hopper_chests(s: Store&, h: HopperData&, src_chest: i64, dst_chest: i64) -> i32 {
    if !h.active { return 0; }
    if h.cooldown_ticks < 0 {
        h.cooldown_ticks = 0;
    } else if h.cooldown_ticks > 0 {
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
