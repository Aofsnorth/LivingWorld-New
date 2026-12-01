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
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_enchant;

// Broadcast mainhand, offhand, and armor equipment updates immediately to all other Java players.
fn broadcast_player_equipment(s: Server&, c: JavaConn&, p: player::Player&) {
    let slot = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot as i64 } else { 0 };
    var eq: u8[>..] = [];
    java_packets::encode_set_equipment(eq, p.entity_id, 0, p.inventory[slot]);
    java_packets::encode_set_equipment(eq, p.entity_id, 1, p.inventory[player::SLOT_OFFHAND_LEGACY]);
    java_packets::encode_set_equipment(eq, p.entity_id, 2, p.inventory[player::SLOT_BOOTS]);
    java_packets::encode_set_equipment(eq, p.entity_id, 3, p.inventory[player::SLOT_LEGGINGS]);
    java_packets::encode_set_equipment(eq, p.entity_id, 4, p.inventory[player::SLOT_CHESTPLATE]);
    java_packets::encode_set_equipment(eq, p.entity_id, 5, p.inventory[player::SLOT_HELMET]);
    broadcast_play_except(s, c.fd, eq);
}

// Apply vanilla left-click (merge/swap) and right-click (split-half / place-1) container slot click.
fn apply_slot_click(slot_st: item::ItemStack&, cursor: item::ItemStack&, button: i8) {
    if button == 1 {
        // Right-click: split stack if cursor empty, or place 1 item from cursor
        if item::is_empty(cursor) {
            if !item::is_empty(slot_st) {
                let take = (slot_st.count + 1) / 2;
                let rem = slot_st.count - take;
                cursor = item::ItemStack { item_id: slot_st.item_id, count: take, durability: slot_st.durability };
                if rem <= 0 {
                    slot_st = item::empty_stack();
                } else {
                    slot_st.count = rem;
                }
            }
        } else if item::is_empty(slot_st) {
            slot_st = item::ItemStack { item_id: cursor.item_id, count: 1, durability: cursor.durability };
            if cursor.count <= 1 {
                cursor = item::empty_stack();
            } else {
                cursor.count--;
            }
        } else if slot_st.item_id == cursor.item_id && slot_st.durability == cursor.durability {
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
    // Left-click: merge same item stack (matching durability) up to max_stack, otherwise swap
    if !item::is_empty(cursor) && !item::is_empty(slot_st)
        && slot_st.item_id == cursor.item_id && slot_st.durability == cursor.durability {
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
        dst = item::ItemStack { item_id: cursor.item_id, count: take as u8, durability: cursor.durability };
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    if dst.item_id == cursor.item_id && dst.durability == cursor.durability {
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
    let has_open_win = c.open_window_id > 0 && win_id == c.open_window_id;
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
    var spkt: u8[>..] = [];
    if per_slot > 0 {
        for s_raw in c.drag_slots {
            if item::is_empty(c.cursor) { break; }
            let sl = s_raw;
            if is_chest {
                let cidx = container::ensure_chest(containers, c.open_bx, c.open_by, c.open_bz);
                if sl >= 0 && sl < CHEST_SLOT_COUNT {
                    if apply_drag_add(containers.chests[cidx].slots[sl], c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.chests[cidx].slots[sl];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 54 && sl <= 62 { inv_idx = sl - 54; }
                    else if sl >= 27 && sl <= 53 { inv_idx = sl - 18; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
                        let armor_ok = inv_idx < player::SLOT_BOOTS || inv_idx > player::SLOT_HELMET || can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                        }
                    }
                }
            } else if is_furnace {
                let fidx = container::ensure_furnace(containers, c.open_bx, c.open_by, c.open_bz);
                if sl == 0 {
                    if apply_drag_add(containers.furnaces[fidx].input, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].input;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, st.item_id, st.count);
                    }
                } else if sl == 1 {
                    if apply_drag_add(containers.furnaces[fidx].fuel, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].fuel;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 30 && sl <= 38 { inv_idx = sl - 30; }
                    else if sl >= 3 && sl <= 29 { inv_idx = sl + 6; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                }
            } else if is_brewing {
                let bidx = ensure_java_brewing_stand(c.open_bx, c.open_by, c.open_bz);
                if sl == BREWING_SLOT_INGREDIENT {
                    if is_brewing_ingredient_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.ingredient, c.cursor, per_slot) {
                        let st = g_java_brewing_stands[bidx].data.ingredient;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else if sl == BREWING_SLOT_FUEL {
                    if is_brewing_fuel_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.fuel, c.cursor, per_slot) {
                        let st = g_java_brewing_stands[bidx].data.fuel;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else if sl >= 5 && sl <= 40 {
                    let inv_idx: i64 = if sl >= 32 { sl - 32 } else { sl + 4 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                }
            } else if is_player_win || is_table {
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if sl >= 1 && sl <= grid_cnt {
                    let gidx = (sl - 1) as i64;
                    if apply_drag_add(c.craft_grid[gidx], c.cursor, per_slot) {
                        let st = c.craft_grid[gidx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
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
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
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
        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, preview.item_id, preview.count);
    }
    java_packets::encode_set_cursor_item(spkt, c.cursor);
    send_conn(c, spkt);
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
    let p_cl = pmgr.players[c.player_idx];
    if !item::is_empty(c.cursor) {
        let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.cursor);
        if rem > 0 {
            let dstack = item::ItemStack { item_id: c.cursor.item_id, count: rem, durability: c.cursor.durability };
            let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
        }
        c.cursor = item::empty_stack();
    }
    for i in 9 {
        if !item::is_empty(c.craft_grid[i]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.craft_grid[i]);
            if rem > 0 {
                let dstack = item::ItemStack { item_id: c.craft_grid[i].item_id, count: rem, durability: c.craft_grid[i].durability };
                let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.craft_grid[i] = item::empty_stack();
        }
    }
    for ei in 2 {
        if !item::is_empty(c.enchant_slots[ei]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.enchant_slots[ei]);
            if rem > 0 {
                let dstack = item::ItemStack { item_id: c.enchant_slots[ei].item_id, count: rem, durability: c.enchant_slots[ei].durability };
                let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.enchant_slots[ei] = item::empty_stack();
        }
    }
    c.drag_active = false;
    c.drag_slots.clear();
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.state_id++;
    var clpkt: u8[>..] = [];
    // Always send SetCursorItem(empty) (Protocol 777 ID 98) and clear crafting slots 0..4 on
    // container close so the client never retains a ghost carried or crafting item.
    java_packets::encode_set_cursor_item(clpkt, item::empty_stack());
    for gi in 5 {
        java_packets::encode_set_container_slot(clpkt, 0, c.state_id, gi as i16, item::ITEM_AIR, 0);
    }
    send_conn(c, clpkt);
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn handle_set_creative_slot(
    c:          JavaConn&,
    payload:    const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if pmgr.players[c.player_idx].gamemode != GM_CREATIVE { return; }
    let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
    if !ok { return; }
    let stack = if iid > 0 && cnt > 0 {
        item::ItemStack { item_id: iid as u16, count: cnt as u8 }
    } else {
        item::empty_stack()
    };
    if wslot == -1 {
        if !item::is_empty(stack) {
            let p = pmgr.players[c.player_idx];
            let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, stack);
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

// Per-block Brewing Stand slot state backing Java 26.3 ContainerClick mutations
// and has_bottle_0/1/2 block-state synchronization via container::brewing_bottle_mask.
struct JavaBrewingStandState {
    data:         container::BrewingStandData = container::BrewingStandData {},
    bottle_items: item::ItemStack[3]          = [item::ItemStack {}; 3],
}

var g_java_brewing_stands: JavaBrewingStandState[>..] = [];

fn ensure_java_brewing_stand(x: i32, y: i32, z: i32) -> i64 {
    for i in g_java_brewing_stands.len {
        let d = g_java_brewing_stands[i].data;
        if d.active && d.x == x && d.y == y && d.z == z {
            return i;
        }
    }
    let idx = g_java_brewing_stands.len;
    g_java_brewing_stands.push(JavaBrewingStandState {
        data: container::BrewingStandData { x: x, y: y, z: z, active: true },
    });
    return idx;
}

// Recompute brewing stand has_bottle_0/1/2 block state from container::brewing_bottle_mask
// and broadcast BlockUpdate if the block state changed.
fn sync_brewing_stand_block_state(s: Server&, w: world::World&, bidx: i64) {
    if bidx < 0 || bidx >= g_java_brewing_stands.len { return; }
    for bi in BREWING_BOTTLE_COUNT {
        g_java_brewing_stands[bidx].data.bottles[bi] = potion_slot_from_item(g_java_brewing_stands[bidx].bottle_items[bi]);
    }
    let mask = container::brewing_bottle_mask(g_java_brewing_stands[bidx].data);
    let target = brewing_stand_state_for_mask(mask);
    if target < 0 { return; }
    let bx = g_java_brewing_stands[bidx].data.x;
    let by = g_java_brewing_stands[bidx].data.y;
    let bz = g_java_brewing_stands[bidx].data.z;
    let cur = world::get_block(w, bx, by, bz);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:brewing_stand" { return; }
    let next_st = target as u16;
    if cur != next_st {
        world::set_block(w, bx, by, bz, next_st);
        broadcast_block_update(s, bx, by, bz, next_st);
    }
}

// Encode full 41-slot SetContainerContent for an open Brewing Stand window (3 bottles,
// ingredient, fuel, 27 main inventory, 9 hotbar) plus carried cursor item.
fn encode_brewing_stand_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    bidx:     i64,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, win_id);
    codec::write_i32(body, state_id);
    codec::write_i32(body, BREWING_CONTENT_SLOT_COUNT);
    if bidx >= 0 && bidx < g_java_brewing_stands.len {
        for bi in BREWING_BOTTLE_COUNT {
            java_packets::write_slot_stack(body, g_java_brewing_stands[bidx].bottle_items[bi]);
        }
        java_packets::write_slot_stack(body, g_java_brewing_stands[bidx].data.ingredient);
        java_packets::write_slot_stack(body, g_java_brewing_stands[bidx].data.fuel);
    } else {
        for _ in 5 { java_packets::write_slot_stack(body, item::empty_stack()); }
    }
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(body, p.inventory[i]); }
    java_packets::write_slot_stack(body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, body);
}

// Encode SetContainerData properties (0 = brew time remaining, 1 = fuel uses) for an open Brewing Stand.
fn encode_brewing_stand_data(out: u8[>..]&, win_id: i32, bidx: i64) {
    if bidx < 0 || bidx >= g_java_brewing_stands.len { return; }
    let d = g_java_brewing_stands[bidx].data;
    let brew_rem: i16 = if d.brew_ticks > 0 && d.brew_ticks < container::BREW_TIME_TICKS {
        (container::BREW_TIME_TICKS - d.brew_ticks) as i16
    } else {
        0
    };
    java_packets::encode_set_container_data(out, win_id, BREWING_PROP_BREW_TIME, brew_rem);
    java_packets::encode_set_container_data(out, win_id, BREWING_PROP_FUEL, d.fuel_uses as i16);
}

// Handle Java 26.3 ContainerClick for an open Brewing Stand window (MENU_TYPE_BREWING_STAND = 11):
// slots 0..2 = bottles, slot 3 = ingredient, slot 4 = fuel (blaze powder),
// slots 5..31 = player main inventory (inv[9..35]), slots 32..40 = player hotbar (inv[0..8]).
fn handle_brewing_stand_container_click(
    s:          Server&,
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let bidx = ensure_java_brewing_stand(c.open_bx, c.open_by, c.open_bz);
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        return;
    }
    if slot >= 0 && slot < BREWING_BOTTLE_COUNT {
        let bi = slot as i64;
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], g_java_brewing_stands[bidx].bottle_items[bi]);
            sync_brewing_stand_block_state(s, w, bidx);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = g_java_brewing_stands[bidx].bottle_items[bi];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 || st.count <= 1 { st.count } else { 1 };
                let dstack = item::ItemStack { item_id: st.item_id, count: dcnt, durability: st.durability };
                let p = pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if dcnt >= st.count {
                    g_java_brewing_stands[bidx].bottle_items[bi] = item::empty_stack();
                } else {
                    g_java_brewing_stands[bidx].bottle_items[bi].count -= dcnt;
                }
                sync_brewing_stand_block_state(s, w, bidx);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
                send_conn(c, spkt);
            }
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let incoming = pmgr.players[c.player_idx].inventory[hidx];
            if item::is_empty(incoming) || (incoming.count == 1 && is_brewing_bottle_item(incoming.item_id)) {
                let tmp = g_java_brewing_stands[bidx].bottle_items[bi];
                g_java_brewing_stands[bidx].bottle_items[bi] = incoming;
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
                sync_brewing_stand_block_state(s, w, bidx);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else {
            if item::is_empty(c.cursor) {
                apply_slot_click(g_java_brewing_stands[bidx].bottle_items[bi], c.cursor, button);
                sync_brewing_stand_block_state(s, w, bidx);
            } else if is_brewing_bottle_item(c.cursor.item_id) && item::is_empty(g_java_brewing_stands[bidx].bottle_items[bi]) {
                g_java_brewing_stands[bidx].bottle_items[bi] = item::ItemStack {
                    item_id:    c.cursor.item_id,
                    count:      1,
                    durability: c.cursor.durability,
                };
                if c.cursor.count <= 1 {
                    c.cursor = item::empty_stack();
                } else {
                    c.cursor.count--;
                }
                sync_brewing_stand_block_state(s, w, bidx);
            } else if is_brewing_bottle_item(c.cursor.item_id) && c.cursor.count == 1 && !item::is_empty(g_java_brewing_stands[bidx].bottle_items[bi]) {
                let tmp = g_java_brewing_stands[bidx].bottle_items[bi];
                g_java_brewing_stands[bidx].bottle_items[bi] = c.cursor;
                c.cursor = tmp;
                sync_brewing_stand_block_state(s, w, bidx);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        }
    } else if slot == BREWING_SLOT_INGREDIENT {
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], g_java_brewing_stands[bidx].data.ingredient);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].data.ingredient);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else {
            if item::is_empty(c.cursor) || is_brewing_ingredient_item(c.cursor.item_id) {
                apply_slot_click(g_java_brewing_stands[bidx].data.ingredient, c.cursor, button);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].data.ingredient);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        }
    } else if slot == BREWING_SLOT_FUEL {
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], g_java_brewing_stands[bidx].data.fuel);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].data.fuel);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else {
            if item::is_empty(c.cursor) || is_brewing_fuel_item(c.cursor.item_id) {
                apply_slot_click(g_java_brewing_stands[bidx].data.fuel, c.cursor, button);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].data.fuel);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        }
    } else if slot >= 5 && slot <= 40 {
        let inv_idx: i64 = if slot >= 32 { slot - 32 } else { slot + 4 };
        if mode == CLICK_MODE_QUICK_MOVE {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                var moved = false;
                var bottle_changed = false;
                if is_brewing_fuel_item(st.item_id) {
                    if merge_into_slot(g_java_brewing_stands[bidx].data.fuel, pmgr.players[c.player_idx].inventory[inv_idx])
                        || place_into_empty_slot(g_java_brewing_stands[bidx].data.fuel, pmgr.players[c.player_idx].inventory[inv_idx]) {
                        moved = true;
                    }
                }
                if !moved && is_brewing_ingredient_item(st.item_id) {
                    if merge_into_slot(g_java_brewing_stands[bidx].data.ingredient, pmgr.players[c.player_idx].inventory[inv_idx])
                        || place_into_empty_slot(g_java_brewing_stands[bidx].data.ingredient, pmgr.players[c.player_idx].inventory[inv_idx]) {
                        moved = true;
                    }
                }
                if !moved && is_brewing_bottle_item(st.item_id) {
                    for bi in BREWING_BOTTLE_COUNT {
                        if item::is_empty(pmgr.players[c.player_idx].inventory[inv_idx]) { break; }
                        if item::is_empty(g_java_brewing_stands[bidx].bottle_items[bi]) {
                            let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                            g_java_brewing_stands[bidx].bottle_items[bi] = item::ItemStack {
                                item_id:    cur_st.item_id,
                                count:      1,
                                durability: cur_st.durability,
                            };
                            if cur_st.count <= 1 {
                                pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                            } else {
                                pmgr.players[c.player_idx].inventory[inv_idx].count--;
                            }
                            moved = true;
                            bottle_changed = true;
                        }
                    }
                }
                if !moved {
                    if inv_idx < player::HOTBAR_SIZE {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                    } else {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                    }
                }
                if bottle_changed {
                    sync_brewing_stand_block_state(s, w, bidx);
                }
                var spkt: u8[>..] = [];
                for bi in BREWING_BOTTLE_COUNT {
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, bi as i16, g_java_brewing_stands[bidx].bottle_items[bi]);
                }
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, BREWING_SLOT_INGREDIENT, g_java_brewing_stands[bidx].data.ingredient);
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, BREWING_SLOT_FUEL, g_java_brewing_stands[bidx].data.fuel);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
            }
        } else {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        }
    }
}
