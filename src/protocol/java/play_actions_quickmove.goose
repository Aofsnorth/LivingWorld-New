// Java Edition vanilla shift-click (QUICK_MOVE) and double-click (PICKUP_ALL) inventory helpers.
namespace java_proto;

import gameplay.item;
import gameplay.crafting;
import gameplay.container;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

fn qm_ends_with(hay: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || hay.len < suffix.len { return false; }
    let base = hay.len - suffix.len;
    for i in suffix.len {
        if hay[base + i] != suffix[i] { return false; }
    }
    return true;
}

// Returns internal player.inventory armor slot (36..39) for an armor item, or -1 if not equippable armor.
fn armor_slot_for_item(item_id: u16) -> i64 {
    if item_id == 0 { return -1; }
    let nm = item::props(item_id).name;
    if qm_ends_with(nm, "_helmet") || nm == "minecraft:turtle_helmet" || nm == "minecraft:carved_pumpkin" {
        return player::SLOT_HELMET;
    }
    if qm_ends_with(nm, "_chestplate") || nm == "minecraft:elytra" {
        return player::SLOT_CHESTPLATE;
    }
    if qm_ends_with(nm, "_leggings") {
        return player::SLOT_LEGGINGS;
    }
    if qm_ends_with(nm, "_boots") {
        return player::SLOT_BOOTS;
    }
    return -1;
}

fn can_place_in_armor_slot(inv_idx: i64, item_id: u16) -> bool {
    if item_id == 0 { return true; }
    return armor_slot_for_item(item_id) == inv_idx;
}

fn merge_into_slot(dst: item::ItemStack&, src: item::ItemStack&) -> bool {
    if item::is_empty(src) || item::is_empty(dst) || dst.item_id != src.item_id
        || dst.durability != src.durability { return false; }
    let max_st = item::props(src.item_id).max_stack as i32;
    let space = max_st - dst.count;
    if space <= 0 { return false; }
    let mv = if src.count < space { src.count as i32 } else { space };
    dst.count += mv as u8;
    if mv >= src.count {
        src = item::empty_stack();
    } else {
        src.count -= mv as u8;
    }
    return true;
}

fn place_into_empty_slot(dst: item::ItemStack&, src: item::ItemStack&) -> bool {
    if item::is_empty(src) || !item::is_empty(dst) { return false; }
    let max_st = item::props(src.item_id).max_stack as i32;
    let mv = if src.count < max_st { src.count as i32 } else { max_st };
    if mv <= 0 { return false; }
    dst = item::ItemStack { item_id: src.item_id, count: mv as u8, durability: src.durability };
    if mv >= src.count {
        src = item::empty_stack();
    } else {
        src.count -= mv as u8;
    }
    return true;
}

fn quick_move_stack_pass(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    var moved = false;
    if reverse {
        var di = hi_excl - 1;
        while di >= lo && !item::is_empty(src) {
            if merge_into_slot(p.inventory[di], src) { moved = true; }
            di--;
        }
    } else {
        var di = lo;
        while di < hi_excl && !item::is_empty(src) {
            if merge_into_slot(p.inventory[di], src) { moved = true; }
            di++;
        }
    }
    return moved;
}

fn quick_move_empty_pass(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    var moved = false;
    if reverse {
        var di = hi_excl - 1;
        while di >= lo && !item::is_empty(src) {
            if place_into_empty_slot(p.inventory[di], src) { moved = true; }
            di--;
        }
    } else {
        var di = lo;
        while di < hi_excl && !item::is_empty(src) {
            if place_into_empty_slot(p.inventory[di], src) { moved = true; }
            di++;
        }
    }
    return moved;
}

fn quick_move_into_inv_range(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    let m1 = quick_move_stack_pass(p, src, lo, hi_excl, reverse);
    let m2 = quick_move_empty_pass(p, src, lo, hi_excl, reverse);
    return m1 || m2;
}

// Vanilla order for armor, offhand, crafting grid, furnace input/fuel, and enchanting slots:
// main inventory (inv[9..35]) forward, then hotbar (inv[0..8]) forward (stacking first, then empty).
fn quick_move_to_player_inv_main_first(p: player::Player&, src: item::ItemStack&) -> bool {
    let m1 = quick_move_stack_pass(p, src, 9, 36, false);
    let m2 = quick_move_stack_pass(p, src, 0, 9, false);
    let m3 = quick_move_empty_pass(p, src, 9, 36, false);
    let m4 = quick_move_empty_pass(p, src, 0, 9, false);
    return m1 || m2 || m3 || m4;
}

// Vanilla order for crafting output, chest, and furnace output:
// hotbar reversed (inv[8..0]), then main inventory reversed (inv[35..9]) (stacking first, then empty).
fn quick_move_to_player_inv_hotbar_rev(p: player::Player&, src: item::ItemStack&) -> bool {
    let m1 = quick_move_stack_pass(p, src, 0, 9, true);
    let m2 = quick_move_stack_pass(p, src, 9, 36, true);
    let m3 = quick_move_empty_pass(p, src, 0, 9, true);
    let m4 = quick_move_empty_pass(p, src, 9, 36, true);
    return m1 || m2 || m3 || m4;
}

fn can_fit_all_in_player_inv(p: player::Player&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return true; }
    let max_st = item::props(stack.item_id).max_stack as i32;
    var need: i32 = stack.count;
    for i in player::MAIN_INVENTORY_SIZE {
        let cur = p.inventory[i];
        if item::is_empty(cur) {
            need -= max_st;
        } else if cur.item_id == stack.item_id && cur.durability == stack.durability && cur.count < max_st {
            need -= max_st - cur.count;
        }
        if need <= 0 { return true; }
    }
    return false;
}

fn quick_move_to_chest(chest: container::ChestData&, src: item::ItemStack&) -> bool {
    var moved = false;
    for ci in 27 {
        if item::is_empty(src) { break; }
        if merge_into_slot(chest.slots[ci], src) { moved = true; }
    }
    for ci in 27 {
        if item::is_empty(src) { break; }
        if place_into_empty_slot(chest.slots[ci], src) { moved = true; }
    }
    return moved;
}

fn sync_player_inv_and_cursor(c: JavaConn&, p: player::Player&) {
    sync_hotbar(c, p);
    var cpkt: u8[>..] = [];
    let preview = crafting::preview_stacks(c.craft_grid[..4], 2, 2);
    java_packets::encode_set_container_slot_stack(cpkt, 0, c.state_id, 0, preview);
    for gi in 4 {
        java_packets::encode_set_container_slot_stack(cpkt, 0, c.state_id, (gi + 1) as i16, c.craft_grid[gi]);
    }
    java_packets::encode_set_cursor_item(cpkt, c.cursor);
    send_conn(c, cpkt);
}

fn sync_open_window_player_inv(
    c:            JavaConn&,
    win_id:       i32,
    main_start:   i16,
    hotbar_start: i16,
    p:            player::Player&,
) {
    var wpkt: u8[>..] = [];
    for i in 27 {
        java_packets::encode_set_container_slot_stack(wpkt, win_id, c.state_id, main_start + (i as i16), p.inventory[9 + i]);
    }
    for i in 9 {
        java_packets::encode_set_container_slot_stack(wpkt, win_id, c.state_id, hotbar_start + (i as i16), p.inventory[i]);
    }
    java_packets::encode_set_cursor_item(wpkt, c.cursor);
    send_conn(c, wpkt);
    sync_hotbar(c, p);
}

// Mode 6 (PICKUP_ALL / double-click): gather matching stacks from player inventory onto cursor up to max_stack.
fn apply_double_click_player_inv(c: JavaConn&, p: player::Player&) {
    if item::is_empty(c.cursor) { return; }
    let max_st = item::props(c.cursor.item_id).max_stack as i32;
    if c.cursor.count >= max_st { return; }
    // Pass 1: partial stacks first (matching vanilla AbstractContainerMenu.doClick PICKUP_ALL)
    for pass in 2 {
        for i in player::MAIN_INVENTORY_SIZE {
            if c.cursor.count >= max_st { return; }
            let st = p.inventory[i];
            if item::is_empty(st) || st.item_id != c.cursor.item_id { continue; }
            if pass == 0 && st.count >= max_st { continue; }
            let _ = merge_into_slot(c.cursor, p.inventory[i]);
        }
    }
}
