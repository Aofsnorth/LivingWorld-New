// Java Edition Play-state container click handler (chest, furnace, enchanting, crafting, player inventory).
namespace java_proto;

import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_slots;

fn handle_container_click(
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let win_id, _, slot, button, mode, ok = java_packets::decode_container_click(payload);
    if !ok { return; }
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
