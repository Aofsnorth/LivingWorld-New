// Java Edition Play-state containers, chat, commands, combat, respawn, and keep-alive handlers.
namespace java_proto;

import std;
import math;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import core.auth;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import gameplay.crafting;
import gameplay.container;
import gameplay.enchant;
import gameplay.experience;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.crack;
import world.weather;
import world.redstone;
import entity.player;
import entity.mob;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java_registries;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_world;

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
        } else if slot_st.item_id == cursor.item_id {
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
    // Left-click: merge same item stack up to max_stack, otherwise swap
    if !item::is_empty(cursor) && !item::is_empty(slot_st) && slot_st.item_id == cursor.item_id {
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
    if dst.item_id == cursor.item_id {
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
    let is_table = has_open_win && c.open_window_type == 12;
    let is_chest = has_open_win && (c.open_window_type == 2 || c.open_window_type == 20);
    let is_furnace = has_open_win && (c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22);
    let is_player_win = win_id == 0;
    let nslots = c.drag_slots.len as i32;
    let per_slot: i32 = if c.drag_mode == 1 {
        1
    } else if c.drag_mode == 2 && pmgr.players[c.player_idx].gamemode == 1 {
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
                if sl >= 0 && sl < 27 {
                    if apply_drag_add(containers.chests[cidx].slots[sl], c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.chests[cidx].slots[sl];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 54 && sl <= 62 { inv_idx = sl - 54; }
                    else if sl >= 27 && sl <= 53 { inv_idx = sl - 18; }
                    if inv_idx >= 0 && inv_idx < 41 && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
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
                    if inv_idx >= 0 && inv_idx < 41 && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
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
                        else if sl == 45 { inv_idx = 40; }
                    } else {
                        if sl >= 37 && sl <= 45 { inv_idx = sl - 37; }
                        else if sl >= 10 && sl <= 36 { inv_idx = sl - 1; }
                    }
                    if inv_idx >= 0 && inv_idx < 41 && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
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

// Recompute and send Enchanting Table tier costs & previews when slot 0 changes.
fn refresh_enchant_offers(c: JavaConn&, w: world::World&) {
    let wid = c.open_window_id;
    if wid <= 0 { return; }
    var pkt: u8[>..] = [];
    if item::is_empty(c.enchant_slots[0]) {
        for t in 3 {
            c.enchant_costs[t] = 0;
            c.enchant_ids[t] = 0;
            c.enchant_lvls[t] = 0;
            java_packets::encode_set_container_data(pkt, wid, t as i16, 0);
            java_packets::encode_set_container_data(pkt, wid, (4 + t) as i16, -1);
            java_packets::encode_set_container_data(pkt, wid, (7 + t) as i16, -1);
        }
        send_conn(c, pkt);
        return;
    }
    let costs = enchant::enchant_table_costs(c.enchant_bookshelves, w.rng_state);
    for t in 3 {
        let eid, elvl = enchant::roll_enchant(c.enchant_slots[0].item_id, t as i32, w.rng_state);
        c.enchant_costs[t] = costs[t];
        c.enchant_ids[t] = eid;
        c.enchant_lvls[t] = elvl;
        java_packets::encode_set_container_data(pkt, wid, t as i16, costs[t] as i16);
        java_packets::encode_set_container_data(pkt, wid, (4 + t) as i16, if eid > 0 { eid as i16 } else { -1 });
        java_packets::encode_set_container_data(pkt, wid, (7 + t) as i16, if elvl > 0 { elvl as i16 } else { -1 });
    }
    send_conn(c, pkt);
}

fn handle_play_actions(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if pid == java_packets::SB_PLAY_CONTAINER_CLOSE {
        // Return any held cursor, crafting grid, or enchanting table items back to player inventory,
        // dropping exact leftovers into the world when full, and explicitly clear client cursor/crafting slots.
        let p_cl = pmgr.players[c.player_idx];
        var had_craft = false;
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
                had_craft = true;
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
        // Always send SetCursorItem(empty) (Protocol 777 ID 98) on container close so the
        // client never retains a ghost carried item when reopening inventory.
        java_packets::encode_set_cursor_item(clpkt, item::empty_stack());
        if had_craft {
            for gi in 5 {
                java_packets::encode_set_container_slot(clpkt, 0, c.state_id, gi as i16, 0, 0);
            }
        }
        send_conn(c, clpkt);
        sync_hotbar(c, pmgr.players[c.player_idx]);
    } else if pid == java_packets::SB_PLAY_CONTAINER_BTN_CLICK {
        let win_id, n1, ok1 = codec::read_i32(payload, 0);
        let btn_id, _, ok2 = codec::read_i32(payload, n1);
        if ok1 && ok2 && c.open_window_id > 0 && win_id == c.open_window_id && c.open_window_type == 13 && btn_id >= 0 && btn_id < 3 {
            let cost_lvl = c.enchant_costs[btn_id];
            let lapis_need = (btn_id + 1) as u8;
            let is_creative = pmgr.players[c.player_idx].gamemode == 1;
            let has_item = !item::is_empty(c.enchant_slots[0]);
            let has_xp = is_creative || pmgr.players[c.player_idx].xp_state.level >= cost_lvl;
            let has_lapis = is_creative || (!item::is_empty(c.enchant_slots[1]) && c.enchant_slots[1].count >= lapis_need);
            if has_item && cost_lvl > 0 && has_xp && has_lapis {
                if !is_creative {
                    pmgr.players[c.player_idx].xp_state = experience::add_levels(pmgr.players[c.player_idx].xp_state, -(btn_id + 1));
                    if c.enchant_slots[1].count <= lapis_need {
                        c.enchant_slots[1] = item::empty_stack();
                    } else {
                        c.enchant_slots[1].count -= lapis_need;
                    }
                }
                c.state_id++;
                var epkt: u8[>..] = [];
                let xs = pmgr.players[c.player_idx].xp_state;
                java_packets::encode_set_experience(epkt, xs.progress, xs.level, xs.total_xp);
                java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 0, c.enchant_slots[0].item_id, c.enchant_slots[0].count);
                java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 1, c.enchant_slots[1].item_id, c.enchant_slots[1].count);
                send_conn(c, epkt);
                refresh_enchant_offers(c, w);
            }
        }
    } else if pid == java_packets::SB_PLAY_CONTAINER_CLICK {
        let win_id, _, slot, button, mode, ok = java_packets::decode_container_click(payload);
        if ok {
            c.state_id++;
            // Mode 5: QUICK_CRAFT drag-painting (left-drag even split, right-drag 1 per slot, middle-drag creative)
            if mode == 5 {
                handle_quick_craft_drag(c, win_id, slot, button, pmgr, containers);
                return;
            }
            // Drop cursor outside window (slot == -999)
            if slot == -999 && mode == 0 && !item::is_empty(c.cursor) {
                let drop_cnt: u8 = if button == 1 { 1 } else { c.cursor.count };
                let dstack = item::ItemStack { item_id: c.cursor.item_id, count: drop_cnt, durability: c.cursor.durability };
                let p = pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if drop_cnt >= c.cursor.count {
                    c.cursor = item::empty_stack();
                } else {
                    c.cursor.count -= drop_cnt;
                }
                var spkt: u8[>..] = [];
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
                return;
            }
            if slot < 0 { return; }
            let has_open_win = c.open_window_id > 0 && win_id == c.open_window_id;
            let is_table = has_open_win && c.open_window_type == 12;
            let is_chest = has_open_win && (c.open_window_type == 2 || c.open_window_type == 20);
            let is_furnace = has_open_win && (c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22);
            let is_enchant = has_open_win && c.open_window_type == 13;
            let is_player_win = win_id == 0;
            if is_chest {
                let cidx = container::ensure_chest(containers, c.open_bx, c.open_by, c.open_bz);
                if slot < 27 {
                    if mode == 1 {
                        // Shift-click: move chest slot -> player inventory
                        let st = containers.chests[cidx].slots[slot];
                        if !item::is_empty(st) && player::give_item(pmgr.players[c.player_idx], st) {
                            containers.chests[cidx].slots[slot] = item::empty_stack();
                            containers.dirty = true;
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, 0, 0);
                            send_conn(c, spkt);
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        apply_slot_click(containers.chests[cidx].slots[slot], c.cursor, button);
                        containers.dirty = true;
                        let cur_st = containers.chests[cidx].slots[slot];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                } else if slot >= 27 && slot <= 62 {
                    let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
                    if mode == 1 {
                        // Shift-click: move player inventory -> first free chest slot
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        if !item::is_empty(st) {
                            for ci in 27 {
                                if item::is_empty(containers.chests[cidx].slots[ci]) {
                                    containers.chests[cidx].slots[ci] = st;
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                    containers.dirty = true;
                                    var spkt: u8[>..] = [];
                                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, ci as i16, st.item_id, st.count);
                                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, 0, 0);
                                    send_conn(c, spkt);
                                    break;
                                }
                            }
                        }
                    } else {
                        apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                        let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                }
            } else if is_furnace {
                let fidx = container::ensure_furnace(containers, c.open_bx, c.open_by, c.open_bz);
                if slot == 0 {
                    if mode == 1 {
                        let st = containers.furnaces[fidx].input;
                        if !item::is_empty(st) && player::give_item(pmgr.players[c.player_idx], st) {
                            containers.furnaces[fidx].input = item::empty_stack();
                            containers.dirty = true;
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, 0, 0);
                            send_conn(c, spkt);
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        apply_slot_click(containers.furnaces[fidx].input, c.cursor, button);
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].input;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, st.item_id, st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                } else if slot == 1 {
                    if mode == 1 {
                        let st = containers.furnaces[fidx].fuel;
                        if !item::is_empty(st) && player::give_item(pmgr.players[c.player_idx], st) {
                            containers.furnaces[fidx].fuel = item::empty_stack();
                            containers.dirty = true;
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, 0, 0);
                            send_conn(c, spkt);
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        apply_slot_click(containers.furnaces[fidx].fuel, c.cursor, button);
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].fuel;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, st.item_id, st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                } else if slot == 2 {
                    // Furnace output is take-only (supports shift-click & cursor stack merge)
                    let out_st = containers.furnaces[fidx].output;
                    if !item::is_empty(out_st) {
                        if mode == 1 {
                            if player::give_item(pmgr.players[c.player_idx], out_st) {
                                containers.furnaces[fidx].output = item::empty_stack();
                                containers.dirty = true;
                                var spkt: u8[>..] = [];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                                send_conn(c, spkt);
                                sync_hotbar(c, pmgr.players[c.player_idx]);
                            }
                        } else if item::is_empty(c.cursor) {
                            c.cursor = out_st;
                            containers.furnaces[fidx].output = item::empty_stack();
                            containers.dirty = true;
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                            java_packets::encode_set_cursor_item(spkt, c.cursor);
                            send_conn(c, spkt);
                        } else if c.cursor.item_id == out_st.item_id {
                            let max_st = item::props(out_st.item_id).max_stack;
                            if c.cursor.count + out_st.count <= max_st {
                                c.cursor.count += out_st.count;
                                containers.furnaces[fidx].output = item::empty_stack();
                                containers.dirty = true;
                                var spkt: u8[>..] = [];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                                java_packets::encode_set_cursor_item(spkt, c.cursor);
                                send_conn(c, spkt);
                            }
                        }
                    }
                } else if slot >= 3 && slot <= 38 {
                    let inv_idx: i64 = if slot >= 30 { slot - 30 } else { slot + 6 };
                    if mode == 1 {
                        // Shift-click: route fuel to slot 1, smeltable to slot 0
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        if !item::is_empty(st) {
                            if container::fuel_burn_ticks(st.item_id) > 0 && item::is_empty(containers.furnaces[fidx].fuel) {
                                containers.furnaces[fidx].fuel = st;
                                pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                containers.dirty = true;
                                var spkt: u8[>..] = [];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, st.item_id, st.count);
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, 0, 0);
                                send_conn(c, spkt);
                            } else if container::smelt_result(st.item_id) != 0 && item::is_empty(containers.furnaces[fidx].input) {
                                containers.furnaces[fidx].input = st;
                                pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                containers.dirty = true;
                                var spkt: u8[>..] = [];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, st.item_id, st.count);
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, 0, 0);
                                send_conn(c, spkt);
                            }
                        }
                    } else {
                        apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                        let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                }
            } else if is_enchant {
                if slot == 0 || slot == 1 {
                    let eidx = slot as i64;
                    if mode == 1 {
                        let st = c.enchant_slots[eidx];
                        if !item::is_empty(st) && player::give_item(pmgr.players[c.player_idx], st) {
                            c.enchant_slots[eidx] = item::empty_stack();
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, 0, 0);
                            send_conn(c, spkt);
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        apply_slot_click(c.enchant_slots[eidx], c.cursor, button);
                        let st = c.enchant_slots[eidx];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, st.item_id, st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                    if slot == 0 {
                        refresh_enchant_offers(c, w);
                    }
                } else if slot >= 2 && slot <= 37 {
                    let inv_idx: i64 = if slot >= 29 { slot - 29 } else { slot + 7 };
                    apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                    let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                    java_packets::encode_set_cursor_item(spkt, c.cursor);
                    send_conn(c, spkt);
                }
            } else if is_player_win || is_table {
                let grid_w:   i32 = if is_table { 3 } else { 2 };
                let grid_h:   i32 = if is_table { 3 } else { 2 };
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if slot == 0 {
                    // Crafting output slot: shift-click crafts batch directly to inventory; normal click stacks onto cursor
                    if mode == 1 {
                        var crafted_any = false;
                        for _ in 64 {
                            let crafted, crafted_ok = crafting::craft_once(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                            if !crafted_ok { break; }
                            if !player::give_item(pmgr.players[c.player_idx], crafted) {
                                let p = pmgr.players[c.player_idx];
                                let _ = drops::spawn(drop_store, p.x, p.y + 0.5, p.z, crafted);
                                break;
                            }
                            crafted_any = true;
                        }
                        if crafted_any {
                            let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                            var spkt: u8[>..] = [];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, next_out.item_id, next_out.count);
                            for gi in grid_cnt {
                                let st = c.craft_grid[gi as i64];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, gi + 1, st.item_id, st.count);
                            }
                            send_conn(c, spkt);
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                        let can_take = !item::is_empty(prev) && (item::is_empty(c.cursor) || (c.cursor.item_id == prev.item_id && c.cursor.count + prev.count <= item::props(prev.item_id).max_stack));
                        if can_take {
                            let crafted, crafted_ok = crafting::craft_once(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                            if crafted_ok {
                                if item::is_empty(c.cursor) {
                                    c.cursor = crafted;
                                } else {
                                    c.cursor.count += crafted.count;
                                }
                                let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                                var spkt: u8[>..] = [];
                                java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, next_out.item_id, next_out.count);
                                java_packets::encode_set_cursor_item(spkt, c.cursor);
                                for gi in grid_cnt {
                                    let st = c.craft_grid[gi as i64];
                                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, gi + 1, st.item_id, st.count);
                                }
                                send_conn(c, spkt);
                            }
                        }
                    }
                } else if slot >= 1 && slot <= grid_cnt {
                    let gidx = (slot - 1) as i64;
                    if mode == 1 {
                        let st = c.craft_grid[gidx];
                        if !item::is_empty(st) && player::give_item(pmgr.players[c.player_idx], st) {
                            c.craft_grid[gidx] = item::empty_stack();
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else {
                        apply_slot_click(c.craft_grid[gidx], c.cursor, button);
                    }
                    let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, c.craft_grid[gidx].item_id, c.craft_grid[gidx].count);
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, preview.item_id, preview.count);
                    java_packets::encode_set_cursor_item(spkt, c.cursor);
                    send_conn(c, spkt);
                } else {
                    // Map container slot index to player.inventory[0..40]
                    var inv_idx: i64 = -1;
                    if is_player_win {
                        if slot >= 36 && slot <= 44 { inv_idx = slot - 36; }
                        else if slot >= 9 && slot <= 35 { inv_idx = slot; }
                        else if slot >= 5 && slot <= 8 { inv_idx = 39 - (slot - 5); }
                        else if slot == 45 { inv_idx = 40; }
                    } else {
                        if slot >= 37 && slot <= 45 { inv_idx = slot - 37; }
                        else if slot >= 10 && slot <= 36 { inv_idx = slot - 1; }
                    }
                    if inv_idx >= 0 && inv_idx < 41 {
                        if mode == 4 {
                            // Drop key (Q / Ctrl+Q) on hovered inventory slot
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            if !item::is_empty(st) {
                                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                                let dstack = item::ItemStack { item_id: st.item_id, count: dcnt, durability: st.durability };
                                let p = pmgr.players[c.player_idx];
                                let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                                if dcnt >= st.count {
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                } else {
                                    pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                                }
                            }
                        } else if mode == 1 && is_player_win {
                            // Shift-click quick-move within player inventory: hotbar (0..8) <-> main (9..35)
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            if !item::is_empty(st) {
                                let dst_lo: i64 = if inv_idx < 9 { 9 } else { 0 };
                                let dst_hi: i64 = if inv_idx < 9 { 36 } else { 9 };
                                let max_st = item::props(st.item_id).max_stack;
                                var rem: i32 = st.count;
                                var di = dst_lo;
                                while di < dst_hi && rem > 0 {
                                    if pmgr.players[c.player_idx].inventory[di].item_id == st.item_id && pmgr.players[c.player_idx].inventory[di].count < max_st {
                                        let space = (max_st as i32) - pmgr.players[c.player_idx].inventory[di].count;
                                        let add = if rem < space { rem } else { space };
                                        pmgr.players[c.player_idx].inventory[di].count += add as u8;
                                        rem -= add;
                                    }
                                    di++;
                                }
                                di = dst_lo;
                                while di < dst_hi && rem > 0 {
                                    if item::is_empty(pmgr.players[c.player_idx].inventory[di]) {
                                        let add = if rem < max_st { rem } else { max_st as i32 };
                                        pmgr.players[c.player_idx].inventory[di] = item::ItemStack { item_id: st.item_id, count: add as u8, durability: st.durability };
                                        rem -= add;
                                    }
                                    di++;
                                }
                                if rem <= 0 {
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                } else {
                                    pmgr.players[c.player_idx].inventory[inv_idx].count = rem as u8;
                                }
                                sync_hotbar(c, pmgr.players[c.player_idx]);
                                return;
                            }
                        } else if mode == 2 && ((button >= 0 && button < 9) || button == 40) {
                            // Hotbar number key (0..8) or offhand (40 = F key) swap
                            let hidx: i64 = if button == 40 { 40 } else { button };
                            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[hidx];
                            pmgr.players[c.player_idx].inventory[hidx] = tmp;
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                            return;
                        } else {
                            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                        }
                        let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        send_conn(c, spkt);
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_SET_CREATIVE_SLOT {
        if pmgr.players[c.player_idx].gamemode == 1 {
            let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
            if ok {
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
        }
    } else if pid == java_packets::SB_PLAY_CHAT_MSG {
        let msg, _, ok = codec::read_string(payload, 0, 256);
        if ok && msg.len > 0 {
            if !plugin::emit_message(plugin::EventKind.Chat, c.username, msg) { return; }
            var line: u8[>..] = [];
            format(line, "<", c.username, "> ", msg);
            logging::info("chat", line);
            broadcast_system_chat(s, line);
            if s.pending_chats.len < 16 {
                var relay = JavaChatRelay {};
                let n = if line.len < 160 { line.len } else { 160 };
                for i in n { relay.text.push(line[i]); }
                s.pending_chats.push(relay);
            }
        }
    } else if pid == java_packets::SB_PLAY_CHAT_CMD || pid == java_packets::SB_PLAY_CHAT_CMD_SIGNED {
        let cmd_str, _, ok = codec::read_string(payload, 0, 256);
        if ok && cmd_str.len > 0 {
            if !plugin::emit_message(plugin::EventKind.PlayerCommand, c.username, cmd_str) { return; }
            var cl: u8[>..] = [];
            format(cl, c.username, " issued command: /", cmd_str);
            logging::info("java", cl);
            let prev_gm = pmgr.players[c.player_idx].gamemode;
            let prev_x = pmgr.players[c.player_idx].x;
            let prev_y = pmgr.players[c.player_idx].y;
            let prev_z = pmgr.players[c.player_idx].z;
            let prev_time = w.daytime;
            let prev_rain = w.weather_state.rain_level;
            let res = command::dispatch(c.username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var reply: u8[>..] = [];
                java_packets::encode_system_chat(reply, res.output, false);
                send_conn(c, reply);
            }
            if cmd_str.len >= 4 && cmd_str[..4] == "give" {
                sync_hotbar(c, pmgr.players[c.player_idx]);
            }
            // Sync live gamemode, teleport, time, and weather changes to clients
            if pmgr.players[c.player_idx].gamemode != prev_gm {
                let ngm = pmgr.players[c.player_idx].gamemode;
                var gm_pkt: u8[>..] = [];
                java_packets::encode_game_event(gm_pkt, 3, ngm);
                java_packets::encode_player_abilities(gm_pkt, ngm);
                send_conn(c, gm_pkt);
            }
            if pmgr.players[c.player_idx].x != prev_x || pmgr.players[c.player_idx].y != prev_y || pmgr.players[c.player_idx].z != prev_z {
                let p = pmgr.players[c.player_idx];
                player::mark_server_teleport(pmgr.players[c.player_idx], p.x, p.y, p.z, 1000000000);
                var tp_pkt: u8[>..] = [];
                java_packets::encode_sync_player_pos(tp_pkt, p.x, p.y, p.z, p.yaw, p.pitch, 2);
                send_conn(c, tp_pkt);
                let ncx = world::floor_div16(floor(p.x) as i32);
                let ncz = world::floor_div16(floor(p.z) as i32);
                c.last_cx = ncx;
                c.last_cz = ncz;
                update_chunk_window(s, c, ncx, ncz);
                pump_chunk_queue(c, w, 9);
            }
            if w.daytime != prev_time {
                var tpkt: u8[>..] = [];
                java_packets::encode_update_time(tpkt, w.age, w.daytime, w.day_night_cycle && !w.always_day);
                broadcast_play(s, tpkt);
            }
            if w.weather_state.rain_level != prev_rain || cmd_str.len >= 7 && cmd_str[..7] == "weather" {
                let raining = w.weather_state.phase != weather::Phase.Clear;
                let thund = w.weather_state.phase == weather::Phase.Thunder;
                broadcast_weather(s, raining, thund);
                w.weather_changed = true;
            }
            if res.ok {
                match res.action {
                    SummonMob => {
                        let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                    },
                    SetBlock => {
                        if w.block_changes.len > 0 {
                            for bc in w.block_changes {
                                if bc.dim == world::DIM_OVERWORLD {
                                    broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                                }
                            }
                            w.block_changes.clear();
                        } else {
                            broadcast_block_update(s, res.x1, res.y1, res.z1, res.block_id);
                        }
                        trigger_redstone_and_tnt(s, w, pmgr, res.x1, res.y1, res.z1);
                    },
                    FillRegion => {
                        for bc in w.block_changes {
                            if bc.dim == world::DIM_OVERWORLD {
                                broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                            }
                        }
                        w.block_changes.clear();
                    },
                    BroadcastChat => {
                        broadcast_system_chat(s, res.extra_text);
                        if s.pending_chats.len < 16 {
                            var relay = JavaChatRelay {};
                            let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                            for i in n { relay.text.push(res.extra_text[i]); }
                            s.pending_chats.push(relay);
                        }
                    },
                    PrivateMessage => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            match tp.edition {
                                Java => {
                                    var pm_pkt: u8[>..] = [];
                                    java_packets::encode_system_chat(pm_pkt, res.extra_text, false);
                                    for &tc in s.conns {
                                        if tc.fd >= 0 && tc.entity_id == tp.entity_id {
                                            send_conn(tc, pm_pkt);
                                            break;
                                        }
                                    }
                                },
                                Bedrock => {
                                    if s.pending_chats.len < 16 {
                                        var relay = JavaChatRelay { target_entity_id: tp.entity_id };
                                        let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                                        for i in n { relay.text.push(res.extra_text[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
                    },
                    XpChange => {
                        let xp_p = pmgr.players[c.player_idx];
                        var xp_pkt: u8[>..] = [];
                        java_packets::encode_set_experience(xp_pkt, xp_p.xp_state.progress, xp_p.xp_state.level, xp_p.xp_state.total_xp);
                        send_conn(c, xp_pkt);
                    },
                    KickPlayer => {
                        let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
                    },
                    TickChange => {
                        var tick_pkt: u8[>..] = [];
                        java_packets::encode_ticking_state(tick_pkt, w.tick_rate, w.tick_frozen);
                        java_packets::encode_ticking_step(tick_pkt, w.tick_step_remaining);
                        java_packets::encode_update_time(tick_pkt, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                        broadcast_play(s, tick_pkt);
                        w.tick_state_dirty = false;
                    },
                    _ => {},
                }
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pid == java_packets::SB_PLAY_ATTACK {
        let target_id, _, ok = codec::read_i32(payload, 0);
        if ok {
            let p_atk = pmgr.players[c.player_idx];
            if p_atk.health <= 0.0 || p_atk.gamemode == 3 { return; }
            let atk_slot = p_atk.selected_slot as i64;
            let held = p_atk.inventory[atk_slot];
            let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
            let base_dmg = combat::weapon_damage(held_id);
            let is_crit = combat::is_critical_hit(
                p_atk.fall_distance > 0.0,
                p_atk.on_ground,
                p_atk.sprinting,
                false,
            );
            let final_dmg = if is_crit { combat::critical(base_dmg) } else { base_dmg };
            let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
            let atk_exempt = p_atk.gamemode == 1 || p_atk.ac_profile.exempt;

            let midx = mob::find_by_entity_id(mobs, target_id);
            if midx >= 0 {
                let m = mobs.mobs[midx];
                if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, m.x, m.y + 0.9, m.z, atk_exempt) {
                    return;
                }
                if !plugin::emit_attack(p_atk.username, "mob", final_dmg as f32) {
                    return;
                }
                if pmgr.players[c.player_idx].gamemode != 1 {
                    hunger::exhaust_attack(pmgr.players[c.player_idx].hunger_state);
                }
                if pmgr.players[c.player_idx].sprinting {
                    pmgr.players[c.player_idx].sprinting = false;
                    pmgr.players[c.player_idx].meta_dirty = true;
                }
                let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, p_atk.entity_id, final_dmg as f32, kb.x, kb.z);
                if dealt {
                    var hurt: u8[>..] = [];
                    java_packets::encode_hurt_animation(hurt, target_id, 0.0);
                    if is_crit {
                        java_packets::encode_animate_effect(hurt, target_id, 4);
                    }
                    broadcast_play(s, hurt);
                    if killed {
                        var mdrops: item::ItemStack[>..] = [];
                        let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, mdrops);
                        for ds in mdrops {
                            if !item::is_empty(ds) {
                                let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                            }
                        }
                        if xp > 0 {
                            pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, xp);
                            let xs = pmgr.players[c.player_idx].xp_state;
                            var xpkt: u8[>..] = [];
                            java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                            send_conn(c, xpkt);
                        }
                    }
                    if combat::is_sword_item(held_id) {
                        let sw_dmg = combat::sweep_damage(base_dmg);
                        if sw_dmg > 0.0 {
                            let cx = m.x;
                            let cy = m.y;
                            let cz = m.z;
                            for si in mobs.mobs.len {
                                if si == midx || !mobs.mobs[si].alive { continue; }
                                let dy = mobs.mobs[si].y - cy;
                                if dy > 1.0 || dy < -1.0 { continue; }
                                let sdx = mobs.mobs[si].x - cx;
                                let sdz = mobs.mobs[si].z - cz;
                                if sdx * sdx + sdz * sdz > 1.0 { continue; }
                                let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, p_atk.entity_id, sw_dmg as f32, 0.0, 0.0);
                                if sdealt {
                                    var shurt: u8[>..] = [];
                                    java_packets::encode_hurt_animation(shurt, mobs.mobs[si].entity_id, 0.0);
                                    broadcast_play(s, shurt);
                                    if skilled {
                                        var sdrops: item::ItemStack[>..] = [];
                                        let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, sdrops);
                                        for ds in sdrops {
                                            if !item::is_empty(ds) {
                                                let _ = drops::spawn(drop_store, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z, ds);
                                            }
                                        }
                                        if sxp > 0 {
                                            pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, sxp);
                                            let xs = pmgr.players[c.player_idx].xp_state;
                                            var xpkt: u8[>..] = [];
                                            java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                                            send_conn(c, xpkt);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                // PvP against another online player (Java or Bedrock) with vanilla knockback
                for ti in pmgr.players.len {
                    if ti != c.player_idx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                        let vt = pmgr.players[ti];
                        if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, vt.x, vt.y + 1.0, vt.z, atk_exempt) {
                            break;
                        }
                        if !plugin::emit_attack(p_atk.username, vt.username, final_dmg as f32) {
                            break;
                        }
                        if pmgr.players[c.player_idx].gamemode != 1 {
                            hunger::exhaust_attack(pmgr.players[c.player_idx].hunger_state);
                        }
                        if pmgr.players[c.player_idx].sprinting {
                            pmgr.players[c.player_idx].sprinting = false;
                            pmgr.players[c.player_idx].meta_dirty = true;
                        }
                        player::record_damage_cause(pmgr.players[ti], "player", p_atk.username);
                        let dealt, _ = player::apply_melee_damage(pmgr.players[ti], base_dmg, is_crit, held_id);
                        if dealt > 0.0 {
                            pmgr.players[ti].pending_kb = true;
                            pmgr.players[ti].pending_kb_x = kb.x;
                            pmgr.players[ti].pending_kb_y = kb.y;
                            pmgr.players[ti].pending_kb_z = kb.z;
                            pmgr.players[ti].pending_hurt = true;
                            pmgr.players[ti].pending_hurt_yaw = pmgr.players[c.player_idx].yaw;
                            if is_crit { pmgr.players[ti].pending_crit = true; }
                            sync_player_health(s, target_id, pmgr.players[ti]);
                        }
                        break;
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM {
        let slot = pmgr.players[c.player_idx].selected_slot as i64;
        if try_use_java_bucket(s, c, slot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
            return;
        }
        let held = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held) {
            let pr = item::props(held.item_id);
            let always = item::always_edible(held.item_id);
            if pr.food_points > 0 && (pmgr.players[c.player_idx].hunger_state.food < 20 || always || pmgr.players[c.player_idx].gamemode == 1) {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, pr.food_points, pr.food_saturation);
                if held.item_id == item::id_by_name("golden_apple") || held.item_id == item::id_by_name("enchanted_golden_apple") {
                    let _ = player::apply_effect(pmgr.players[c.player_idx], player::EFFECT_REGENERATION, 1, 100);
                }
                if pmgr.players[c.player_idx].gamemode != 1 {
                    if pmgr.players[c.player_idx].inventory[slot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[slot].count--;
                    }
                    sync_hotbar(c, pmgr.players[c.player_idx]);
                }
                var hpkt: u8[>..] = [];
                let p = pmgr.players[c.player_idx];
                java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                send_conn(c, hpkt);
            }
        }
    } else if pid == java_packets::SB_PLAY_PUNCH {
        pmgr.players[c.player_idx].pending_swing = true;
        var anim: u8[>..] = [];
        java_packets::encode_entity_animation(anim, pmgr.players[c.player_idx].entity_id, 0);
        broadcast_play_except(s, c.fd, anim);
    } else if pid == java_packets::SB_PLAY_CLIENT_CMD {
        let action, _, ok = codec::read_i32(payload, 0);
        if ok && action == 0 && !pmgr.players[c.player_idx].alive {
            let sx, sy, sz = world::find_safe_spawn(w);
            player::respawn_at_spawn_or_bed(pmgr.players[c.player_idx], sx + 0.5, sy, sz + 0.5);
            let p = pmgr.players[c.player_idx];
            let scx = world::floor_div16(floor(p.x) as i32);
            let scz = world::floor_div16(floor(p.z) as i32);
            c.last_cx = scx;
            c.last_cz = scz;
            c.loaded_chunks.clear();
            var rpkt: u8[>..] = [];
            java_packets::encode_respawn(rpkt, w.seed, p.gamemode as u8, 0);
            java_packets::encode_player_abilities(rpkt, p.gamemode);
            java_packets::encode_sync_player_pos(rpkt, p.x, p.y, p.z, p.yaw, p.pitch, 3);
            java_packets::encode_set_health(rpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
            java_packets::encode_set_experience(rpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            send_conn(c, rpkt);
            update_chunk_window(s, c, scx, scz);
            pump_chunk_queue(c, w, 9);
        }
    } else if pid == java_packets::SB_PLAY_SET_HELD {
        let slot, ok = binary::read_i16be(payload, 0);
        if ok && slot >= 0 && slot < 9 {
            pmgr.players[c.player_idx].selected_slot = slot as u8;
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot as i64]);
            broadcast_play_except(s, c.fd, eq);
        }
    } else if pid == java_packets::SB_PLAY_KEEP_ALIVE {
        c.keep_alive_tick = s.tick_count;
    }
}
