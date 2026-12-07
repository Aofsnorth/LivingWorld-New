// Player spawning, lookups, inventory management, and armor calculations.
//
// Invariants:
// - `spawn_player` assigns monotonically increasing `entity_id` values and perturbs offline UUID
//   bytes if an online player already holds the same UUID (preventing cross-edition collisions).
// - `find_by_name` and `find_by_entity_id` only match players with `online == true` and return -1
//   when absent; `held_item` returns an empty stack when `selected_slot` is outside [0, HOTBAR_SIZE).
namespace player;

import std;
import core.version;
import gameplay.item;
import gameplay.combat;
import entity.player.types;
import entity.player.uuid;

// --- Player Lifecycle & Queries ---

fn uuid_in_use_online(mgr: Manager&, uid: u8[16]) -> bool {
    for &existing in mgr.players {
        if existing.online && existing.uuid == uid {
            return true;
        }
    }
    return false;
}

fn spawn_player(mgr: Manager&, username: const u8[:], ed: version::Edition, x: f64, y: f64, z: f64, gamemode: i32) -> i64 {
    let eid = mgr.next_entity_id;
    mgr.next_entity_id++;
    let base_uid = offline_uuid(username);
    var uid = base_uid;
    // Avoid UUID collision when multiple online sessions share a username or perturbed bytes collide.
    var salt: u64 = 0;
    while uuid_in_use_online(mgr, uid) && salt < 65536 {
        let mix = (eid as! u32) + salt * 0x9E3779B1;
        uid = base_uid;
        uid[12] = base_uid[12] ^ (((mix >> 24) & 0xFF) as u8);
        uid[13] = base_uid[13] ^ (((mix >> 16) & 0xFF) as u8);
        uid[14] = base_uid[14] ^ ((((mix >> 8) & 0xFF) as u8) ^ 0xED);
        uid[15] = base_uid[15] ^ (((mix & 0xFF) as u8) ^ 0xBE);
        salt++;
    }
    var p = Player {
        entity_id: eid,
        uuid:      uid,
        edition:   ed,
        x:         x,
        y:         y,
        z:         z,
        gamemode:  gamemode,
    };
    // Under Java mechanics.mode (default), players begin with the 20-tick post-extinguish
    // fire immunity timer and grounded resting motion_y; Bedrock mode retains 0 until BDS oracle.
    p.fire_ticks = if combat::is_bedrock_mechanics() { CLEARED_FIRE_TICKS_BEDROCK } else { CLEARED_FIRE_TICKS_JAVA };
    if !combat::is_bedrock_mechanics() {
        p.motion_y = java_ground_motion_y();
    }
    copy_name(p.username, username);
    // VP-PF07 P0-1: Recycle the first offline slot in `mgr.players` instead of growing
    // unboundedly (~27.86 KiB/join) under connect/reconnect churn, while preserving
    // monotonic unique `entity_id` and releasing any stale `skin_slot`.
    for i in mgr.players.len {
        if !mgr.players[i].online {
            release_skin_slot(mgr, i);
            mgr.players[i] = p;
            return i;
        }
    }
    let idx = mgr.players.len;
    mgr.players.push(p);
    return idx;
}

fn find_by_name(mgr: Manager&, username: const u8[:]) -> i64 {
    for i in mgr.players.len {
        if mgr.players[i].online && mgr.players[i].username == username {
            return i;
        }
    }
    return -1;
}

fn find_by_entity_id(mgr: Manager&, entity_id: i32) -> i64 {
    for i in mgr.players.len {
        if mgr.players[i].online && mgr.players[i].entity_id == entity_id {
            return i;
        }
    }
    return -1;
}

fn online_count(mgr: Manager&) -> i32 {
    var c: i32 = 0;
    for &p in mgr.players {
        if p.online { c++; }
    }
    return c;
}

// --- Inventory & Armor Helpers ---

fn is_valid_slot(slot: i64) -> bool {
    return slot >= 0 && slot < INVENTORY_SIZE;
}

fn is_hotbar_slot(slot: i64) -> bool {
    return slot >= 0 && slot < HOTBAR_SIZE;
}

fn is_armor_slot(slot: i64) -> bool {
    return slot >= SLOT_BOOTS && slot <= SLOT_HELMET;
}

fn is_offhand_slot(slot: i64) -> bool {
    return slot == SLOT_OFFHAND || slot == SLOT_OFFHAND_LEGACY;
}

fn stacks_can_merge(a: item::ItemStack, b: item::ItemStack) -> bool {
    return !item::is_empty(a)
        && !item::is_empty(b)
        && a.item_id == b.item_id
        && a.durability == b.durability
        && a.potion_id == b.potion_id;
}

fn held_item(p: Player&) -> item::ItemStack {
    if p.selected_slot < HOTBAR_SIZE {
        let st = p.inventory[p.selected_slot];
        if !item::is_empty(st) {
            return st;
        }
    }
    return item::empty_stack();
}

fn offhand_item(p: Player&) -> item::ItemStack {
    if !item::is_empty(p.inventory[SLOT_OFFHAND]) {
        return p.inventory[SLOT_OFFHAND];
    }
    if !item::is_empty(p.inventory[SLOT_OFFHAND_LEGACY]) {
        return p.inventory[SLOT_OFFHAND_LEGACY];
    }
    return item::empty_stack();
}

fn is_gold_armor_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let pr = item::props(item_id);
    if pr.name != "minecraft:air" {
        return starts_with(pr.name, "minecraft:golden_")
            && (ends_with(pr.name, "_helmet") || ends_with(pr.name, "_chestplate")
                || ends_with(pr.name, "_leggings") || ends_with(pr.name, "_boots"));
    }
    // Fallback to canonical Java 26.3 golden armor IDs only when item.goose has not registered the ID.
    return item_id == ITEM_GOLD_HELMET || item_id == ITEM_GOLD_CHESTPLATE
        || item_id == ITEM_GOLD_LEGGINGS || item_id == ITEM_GOLD_BOOTS;
}

// Verifies an armor item belongs to the given equipment slot so e.g. boots placed
// in a helmet slot do not grant defense, toughness, or Piglin gold neutrality.
fn armor_item_matches_slot(item_id: u16, slot: i64) -> bool {
    if !is_armor_slot(slot) || item_id == item::ITEM_AIR { return false; }
    let pr = item::props(item_id);
    if pr.name != "minecraft:air" {
        if ends_with(pr.name, "_helmet") || pr.name == "minecraft:carved_pumpkin"
            || ends_with(pr.name, "_skull") || ends_with(pr.name, "_head") {
            return slot == SLOT_HELMET;
        }
        if ends_with(pr.name, "_chestplate") || pr.name == "minecraft:elytra" { return slot == SLOT_CHESTPLATE; }
        if ends_with(pr.name, "_leggings") { return slot == SLOT_LEGGINGS; }
        if ends_with(pr.name, "_boots") { return slot == SLOT_BOOTS; }
        return false;
    }
    if item_id == ITEM_GOLD_HELMET { return slot == SLOT_HELMET; }
    if item_id == ITEM_GOLD_CHESTPLATE { return slot == SLOT_CHESTPLATE; }
    if item_id == ITEM_GOLD_LEGGINGS { return slot == SLOT_LEGGINGS; }
    if item_id == ITEM_GOLD_BOOTS { return slot == SLOT_BOOTS; }
    return false;
}

// Validates that `stack` may legally occupy player inventory `slot` (0..45).
fn can_place_in_slot(slot: i64, stack: item::ItemStack) -> bool {
    if !is_valid_slot(slot) { return false; }
    if item::is_empty(stack) { return true; }
    if is_armor_slot(slot) {
        return armor_item_matches_slot(stack.item_id, slot) && stack.count <= 1;
    }
    return item::props(stack.item_id).id != item::ITEM_AIR;
}

// Returns true if the player has at least one piece of gold armor equipped (Piglin neutrality).
fn wearing_gold(p: Player&) -> bool {
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) && armor_item_matches_slot(st.item_id, slot) && is_gold_armor_item(st.item_id) {
            return true;
        }
    }
    return false;
}

// Returns (armor_points, armor_toughness) for an armor item.
// Decides strictly from item::props when the ID is registered, falling back to canonical 26.3
// golden armor IDs only when item.goose reports "minecraft:air".
fn armor_piece_stats(item_id: u16) -> f64, f64 {
    if item_id == item::ITEM_AIR { return 0.0, 0.0; }
    let pr = item::props(item_id);
    if pr.name != "minecraft:air" {
        return pr.armor_points, pr.armor_toughness;
    }
    if item_id == ITEM_GOLD_HELMET { return 2.0, 0.0; }
    if item_id == ITEM_GOLD_CHESTPLATE { return 5.0, 0.0; }
    if item_id == ITEM_GOLD_LEGGINGS { return 3.0, 0.0; }
    if item_id == ITEM_GOLD_BOOTS { return 1.0, 0.0; }
    return 0.0, 0.0;
}

fn armor_totals(p: Player&) -> f64, f64 {
    var pts:   f64 = 0.0;
    var tough: f64 = 0.0;
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) && armor_item_matches_slot(st.item_id, slot) {
            let ap, at = armor_piece_stats(st.item_id);
            pts += ap;
            tough += at;
        }
    }
    return pts, tough;
}

fn armor_defense(p: Player&) -> f64 {
    let pts, _ = armor_totals(p);
    return pts;
}

fn armor_toughness(p: Player&) -> f64 {
    let _, tough = armor_totals(p);
    return tough;
}

// --- Inventory Operations ---

// Swaps two player inventory slots (0..45) after enforcing armor/slot placement rules.
fn swap_slots(p: Player&, slot_a: i64, slot_b: i64) -> bool {
    if !is_valid_slot(slot_a) || !is_valid_slot(slot_b) { return false; }
    if slot_a == slot_b { return true; }
    let a = if item::is_empty(p.inventory[slot_a]) { item::empty_stack() } else { p.inventory[slot_a] };
    let b = if item::is_empty(p.inventory[slot_b]) { item::empty_stack() } else { p.inventory[slot_b] };
    if !can_place_in_slot(slot_a, b) || !can_place_in_slot(slot_b, a) { return false; }
    p.inventory[slot_a] = b;
    p.inventory[slot_b] = a;
    return true;
}

// Swaps a hotbar slot (0..8) with the canonical offhand slot (45), migrating legacy slot 40 if active.
fn swap_hotbar_offhand(p: Player&, hotbar_slot: i64) -> bool {
    if !is_hotbar_slot(hotbar_slot) { return false; }
    if item::is_empty(p.inventory[SLOT_OFFHAND]) && !item::is_empty(p.inventory[SLOT_OFFHAND_LEGACY]) {
        p.inventory[SLOT_OFFHAND] = p.inventory[SLOT_OFFHAND_LEGACY];
        p.inventory[SLOT_OFFHAND_LEGACY] = item::empty_stack();
    }
    return swap_slots(p, hotbar_slot, SLOT_OFFHAND);
}

// Inserts `stack` into the player's main inventory (hotbar + main 0..35) and returns
// the leftover count that did not fit (0 when the entire stack was inserted).
fn give_item_remainder(p: Player&, stack: item::ItemStack) -> u8 {
    if item::is_empty(stack) { return 0; }
    let pr = item::props(stack.item_id);
    if pr.id == item::ITEM_AIR || pr.max_stack == 0 { return stack.count; }
    let max_st = pr.max_stack;
    var rem: u8 = stack.count;
    // Pass 1: merge into existing compatible stacks (item_id, durability, and potion_id must match).
    if max_st > 1 {
        for i in MAIN_INVENTORY_SIZE {
            if stacks_can_merge(p.inventory[i], stack) && p.inventory[i].count < max_st {
                let space: u8 = max_st - p.inventory[i].count;
                let add:   u8 = if rem < space { rem } else { space };
                p.inventory[i].count += add;
                rem -= add;
                if rem == 0 { return 0; }
            }
        }
    }
    // Pass 2: empty slots
    for i in MAIN_INVENTORY_SIZE {
        if item::is_empty(p.inventory[i]) {
            let add: u8 = if rem < max_st { rem } else { max_st };
            p.inventory[i] = item::ItemStack {
                item_id:    stack.item_id,
                count:      add,
                durability: stack.durability,
                potion_id:  stack.potion_id,
            };
            rem -= add;
            if rem == 0 { return 0; }
        }
    }
    return rem;
}

fn give_item(p: Player&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    return give_item_remainder(p, stack) < stack.count;
}
