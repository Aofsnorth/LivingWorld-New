// Java Edition Play-state container slot helpers, drag-painting, close, and creative slots.
namespace java_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_enchant;

// Hoisted non-aliasing module-level scratch buffers for Java container slot/drag/close packet assembly.
var g_jslots_eq_pkt:    u8[>..] = [];
var g_jslots_drag_pkt:  u8[>..] = [];
var g_jslots_close_pkt: u8[>..] = [];

// Reports whether two non-empty ItemStacks can merge (matching item_id, durability, and potion_id).
fn jslots_can_stack(a: item::ItemStack, b: item::ItemStack) -> bool {
    return a.item_id == b.item_id && a.durability == b.durability && a.potion_id == b.potion_id;
}

// Clones an ItemStack with a new count, preserving durability and potion_id metadata.
fn jslots_with_count(src: item::ItemStack, count: u8) -> item::ItemStack {
    return item::ItemStack {
        item_id:    src.item_id,
        count:      count,
        durability: src.durability,
        potion_id:  src.potion_id,
    };
}

// Broadcast mainhand, offhand, and armor equipment updates immediately to other Java players in the same dimension.
fn broadcast_player_equipment(s: Server&, pmgr: player::Manager&, c: JavaConn&) {
    let p .= pmgr.players[c.player_idx];
    let pdim = p.dim;
    let slot = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot as i64 } else { 0 };
    g_jslots_eq_pkt.clear();
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 0, p.inventory[slot]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 1, p.inventory[player::SLOT_OFFHAND_LEGACY]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 2, p.inventory[player::SLOT_BOOTS]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 3, p.inventory[player::SLOT_LEGGINGS]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 4, p.inventory[player::SLOT_CHESTPLATE]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 5, p.inventory[player::SLOT_HELMET]);
    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jslots_eq_pkt);
}

// Apply vanilla left-click (merge/swap) and right-click (split-half / place-1) container slot click.
fn apply_slot_click(slot_st: item::ItemStack&, cursor: item::ItemStack&, button: i8) {
    if button == 1 {
        // Right-click: split stack if cursor empty, or place 1 item from cursor
        if item::is_empty(cursor) {
            if !item::is_empty(slot_st) {
                let take = (slot_st.count + 1) / 2;
                let rem = slot_st.count - take;
                cursor = jslots_with_count(slot_st, take);
                if rem <= 0 {
                    slot_st = item::empty_stack();
                } else {
                    slot_st.count = rem;
                }
            }
        } else if item::is_empty(slot_st) {
            slot_st = jslots_with_count(cursor, 1);
            if cursor.count <= 1 {
                cursor = item::empty_stack();
            } else {
                cursor.count--;
            }
        } else if jslots_can_stack(slot_st, cursor) {
            let max_st = item::props(slot_st.item_id).max_stack;
            if slot_st.count < max_st {
                slot_st.count++;
                if cursor.count <= 1 {
                    cursor = item::empty_stack();
                } else {
                    cursor.count--;
                }
            }
        } else {
            let tmp = slot_st;
            slot_st = cursor;
            cursor = tmp;
        }
        return;
    }
    // Left-click: merge same item stack (matching durability and potion_id) up to max_stack, otherwise swap
    if !item::is_empty(cursor) && !item::is_empty(slot_st) && jslots_can_stack(slot_st, cursor) {
        let max_st = item::props(slot_st.item_id).max_stack as i32;
        let space = max_st - slot_st.count;
        if space > 0 {
            let move_cnt = if cursor.count < space { cursor.count as i32 } else { space };
            slot_st.count = (slot_st.count + (move_cnt as u8));
            if cursor.count <= move_cnt {
                cursor = item::empty_stack();
            } else {
                cursor.count = (cursor.count - (move_cnt as u8));
            }
            return;
        }
    }
    let tmp = slot_st;
    slot_st = cursor;
    cursor = tmp;
}

// Helper: add `add_cnt` of `cursor` into `dst` (respecting max_stack) for QUICK_CRAFT drag distribution.
fn apply_drag_add(dst: item::ItemStack&, cursor: item::ItemStack&, add_cnt: i32) -> bool {
    if add_cnt <= 0 || item::is_empty(cursor) { return false; }
    let max_st: i32 = item::props(cursor.item_id).max_stack;
    if item::is_empty(dst) {
        let take = min(add_cnt, min(cursor.count as i32, max_st));
        if take <= 0 { return false; }
        dst = jslots_with_count(cursor, take as u8);
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    if jslots_can_stack(dst, cursor) {
        let space = max_st - dst.count;
        let take = min(add_cnt, min(cursor.count as i32, space));
        if take <= 0 { return false; }
        dst.count += take as u8;
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    return false;
}

// Helper: handle Java ContainerClick mode 5 (QUICK_CRAFT drag-painting: left/right/middle drag).
fn handle_quick_craft_drag(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    pmgr:       player::Manager&,
    containers: container::Store&,
) {
    let stage = button % 4;
    let dmode = button / 4; // 0=left (even split), 1=right (1 each), 2=middle (creative full)
    if stage == 0 {
        c.drag_active = true;
        c.drag_mode = dmode;
        c.drag_win_id = win_id;
        c.drag_slots.clear();
        return;
    }
    if stage == 1 {
        if !c.drag_active || c.drag_win_id != win_id || slot < 0 { return; }
        for existing in c.drag_slots {
            if existing == slot { return; }
        }
        if c.drag_slots.len < 64 {
            c.drag_slots.push(slot);
        }
        return;
    }
    if stage != 2 {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if !c.drag_active || c.drag_win_id != win_id || c.drag_slots.len == 0 || item::is_empty(c.cursor) {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    let has_open_win = c.open_window_id > 0 && win_id == c.open_window_id && pmgr.players[c.player_idx].dim == c.open_dim;
    let is_table = has_open_win && c.open_window_type == MENU_TYPE_CRAFTING;
    let is_chest = has_open_win && (c.open_window_type == MENU_TYPE_GENERIC_9X3 || c.open_window_type == MENU_TYPE_SHULKER_BOX);
    let is_furnace = has_open_win && (c.open_window_type == MENU_TYPE_FURNACE || c.open_window_type == MENU_TYPE_BLAST_FURNACE || c.open_window_type == MENU_TYPE_SMOKER);
    let is_brewing = has_open_win && c.open_window_type == MENU_TYPE_BREWING_STAND;
    let is_player_win = win_id == 0;
    let nslots = c.drag_slots.len as i32;
    let per_slot: i32 = if c.drag_mode == 1 {
        1
    } else if c.drag_mode == 2 && pmgr.players[c.player_idx].gamemode == GM_CREATIVE {
        item::props(c.cursor.item_id).max_stack
    } else {
        c.cursor.count / nslots
    };
    g_jslots_drag_pkt.clear();
    if per_slot > 0 {
        for s_raw in c.drag_slots {
            if item::is_empty(c.cursor) { break; }
            let sl = s_raw;
            if is_chest {
                if sl >= 0 && sl < CHEST_SLOT_COUNT {
                    if c.open_is_ender_chest {
                        if apply_drag_add(pmgr.players[c.player_idx].ender_chest[sl], c.cursor, per_slot) {
                            let st = pmgr.players[c.player_idx].ender_chest[sl];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    } else {
                        let cidx = container::ensure_chest_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                        if apply_drag_add(containers.chests[cidx].slots[sl], c.cursor, per_slot) {
                            containers.dirty = true;
                            let st = containers.chests[cidx].slots[sl];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 54 && sl <= 62 { inv_idx = sl - 54; }
                    else if sl >= 27 && sl <= 53 { inv_idx = sl - 18; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
                        let armor_ok = inv_idx < player::SLOT_BOOTS || inv_idx > player::SLOT_HELMET || can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    }
                }
            } else if is_furnace {
                let fidx = container::ensure_furnace_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if sl == 0 {
                    if apply_drag_add(containers.furnaces[fidx].input, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].input;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 0, st);
                    }
                } else if sl == 1 {
                    if apply_drag_add(containers.furnaces[fidx].fuel, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].fuel;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 1, st);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 30 && sl <= 38 { inv_idx = sl - 30; }
                    else if sl >= 3 && sl <= 29 { inv_idx = sl + 6; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                }
            } else if is_brewing {
                let bidx = ensure_java_brewing_stand_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if sl == BREWING_SLOT_INGREDIENT {
                    if is_brewing_ingredient_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.ingredient, c.cursor, per_slot) {
                        let st = g_java_brewing_stands[bidx].data.ingredient;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else if sl == BREWING_SLOT_FUEL {
                    if is_brewing_fuel_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.fuel, c.cursor, per_slot) {
                        let st = g_java_brewing_stands[bidx].data.fuel;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else if sl >= 5 && sl <= 40 {
                    let inv_idx: i64 = if sl >= 32 { sl - 32 } else { sl + 4 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                }
            } else if is_player_win || is_table {
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if sl >= 1 && sl <= grid_cnt {
                    let gidx = (sl - 1) as i64;
                    if apply_drag_add(c.craft_grid[gidx], c.cursor, per_slot) {
                        let st = c.craft_grid[gidx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if is_player_win {
                        if sl >= 36 && sl <= 44 { inv_idx = sl - 36; }
                        else if sl >= 9 && sl <= 35 { inv_idx = sl; }
                        else if sl >= 5 && sl <= 8 { inv_idx = 39 - (sl - 5); }
                        else if sl == 45 { inv_idx = player::SLOT_OFFHAND_LEGACY; }
                    } else {
                        if sl >= 37 && sl <= 45 { inv_idx = sl - 37; }
                        else if sl >= 10 && sl <= 36 { inv_idx = sl - 1; }
                    }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
                        let is_armor = inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET;
                        let armor_ok = !is_armor || (can_place_in_armor_slot(inv_idx, c.cursor.item_id) && item::is_empty(pmgr.players[c.player_idx].inventory[inv_idx]));
                        let slot_add = if is_armor { 1 } else { per_slot };
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, slot_add) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    }
                }
            }
        }
    }
    if is_player_win || is_table {
        let grid_w:   i32 = if is_table { 3 } else { 2 };
        let grid_h:   i32 = if is_table { 3 } else { 2 };
        let grid_cnt: i64 = if is_table { 9 } else { 4 };
        let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt], grid_w, grid_h);
        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 0, preview);
    }
    java_packets::encode_set_cursor_item(g_jslots_drag_pkt, c.cursor);
    send_conn(c, g_jslots_drag_pkt);
    c.drag_active = false;
    c.drag_slots.clear();
}

fn handle_container_close(
    c:          JavaConn&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    // Return any held cursor, crafting grid, or enchanting table items back to player inventory,
    // dropping exact leftovers into the world when full, and explicitly clear client cursor/crafting slots.
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        c.drag_active = false;
        c.drag_slots.clear();
        c.open_window_id = 0;
        c.open_window_type = 0;
        c.open_is_ender_chest = false;
        return;
    }
    let p_cl .= pmgr.players[c.player_idx];
    if !item::is_empty(c.cursor) {
        let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.cursor);
        if rem > 0 {
            let dstack = jslots_with_count(c.cursor, rem);
            let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
        }
        c.cursor = item::empty_stack();
    }
    for i in 9 {
        if !item::is_empty(c.craft_grid[i]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.craft_grid[i]);
            if rem > 0 {
                let dstack = jslots_with_count(c.craft_grid[i], rem);
                let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.craft_grid[i] = item::empty_stack();
        }
    }
    for ei in 2 {
        if !item::is_empty(c.enchant_slots[ei]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.enchant_slots[ei]);
            if rem > 0 {
                let dstack = jslots_with_count(c.enchant_slots[ei], rem);
                let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.enchant_slots[ei] = item::empty_stack();
        }
    }
    c.drag_active = false;
    c.drag_slots.clear();
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.state_id++;
    g_jslots_close_pkt.clear();
    // Always send SetCursorItem(empty) (Protocol 777 ID 98) and clear crafting slots 0..4 on
    // container close so the client never retains a ghost carried or crafting item.
    java_packets::encode_set_cursor_item(g_jslots_close_pkt, item::empty_stack());
    for gi in 5 {
        java_packets::encode_set_container_slot(g_jslots_close_pkt, 0, c.state_id, gi as i16, item::ITEM_AIR, 0);
    }
    send_conn(c, g_jslots_close_pkt);
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn handle_set_creative_slot(
    c:          JavaConn&,
    payload:    const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    if pmgr.players[c.player_idx].gamemode != GM_CREATIVE { return; }
    let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
    if !ok { return; }
    var stack = item::empty_stack();
    if iid > 0 && iid <= 65535 && cnt > 0 {
        let max_s = item::props(iid as u16).max_stack;
        let cap:         i32 = if max_s > 0 && max_s <= 99 { max_s } else { 64 };
        let clamped_cnt: i32 = if cnt > cap { cap } else { cnt };
        stack = item::ItemStack { item_id: iid as u16, count: clamped_cnt as u8 };
    }
    if wslot == -1 {
        if !item::is_empty(stack) {
            let p .= pmgr.players[c.player_idx];
            let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, stack);
        }
    } else {
        var idx: i64 = -1;
        if wslot >= 36 && wslot <= 44 {
            idx = wslot - 36;
        } else if wslot >= 9 && wslot <= 35 {
            idx = wslot;
        } else if wslot >= 5 && wslot <= 8 {
            idx = 39 - (wslot - 5);
        } else if wslot == 45 {
            idx = player::SLOT_OFFHAND_LEGACY;
        }
        if idx >= 0 && idx < player::INVENTORY_SIZE {
            pmgr.players[c.player_idx].inventory[idx] = stack;
        }
    }
}
