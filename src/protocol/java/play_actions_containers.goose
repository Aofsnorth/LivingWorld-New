// Java Edition Play-state container click handler (chest, furnace, enchanting, crafting, player inventory).
namespace java_proto;

import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import gameplay.experience;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_quickmove;

// Extract accumulated smelting XP from a furnace, award it to the Java player,
// sync SetExperience, and play the vanilla XP orb pickup or level-up sound.
fn award_java_furnace_xp(
    c:          JavaConn&,
    p:          player::Player&,
    containers: container::Store&,
    fidx:       i64,
    w:          world::World&,
) {
    let gained = container::extract_furnace_xp(containers, fidx, w.rng_state);
    if gained <= 0 { return; }
    let prev_level = p.xp_state.level;
    p.xp_state = experience::add_points(p.xp_state, gained);
    let xs = p.xp_state;
    var xpkt: u8[>..] = [];
    java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
    if xs.level > prev_level {
        java_packets::encode_sound(xpkt, "minecraft:entity.player.levelup", 7, p.x, p.y, p.z, 0.75, 1.0, 0);
    } else {
        java_packets::encode_sound(xpkt, "minecraft:entity.experience_orb.pickup", 7, p.x, p.y, p.z, 0.2, 1.0, 0);
    }
    send_conn(c, xpkt);
}

fn handle_container_click(
    s:          Server&,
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
        if mode == 6 {
            // Double-click PICKUP_ALL: gather from chest slots then player inventory
            if !item::is_empty(c.cursor) {
                let max_st = item::props(c.cursor.item_id).max_stack as i32;
                for pass in 2 {
                    for ci in 27 {
                        if c.cursor.count >= max_st { break; }
                        let st = containers.chests[cidx].slots[ci];
                        if item::is_empty(st) || st.item_id != c.cursor.item_id { continue; }
                        if pass == 0 && st.count >= max_st { continue; }
                        if merge_into_slot(c.cursor, containers.chests[cidx].slots[ci]) {
                            containers.dirty = true;
                        }
                    }
                }
                apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
                var spkt: u8[>..] = [];
                for ci in 27 {
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, ci as i16, containers.chests[cidx].slots[ci]);
                }
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            }
            return;
        }
        if slot < 27 {
            if mode == 1 {
                // Shift-click: move chest slot -> player hotbar reversed (62..54) then main reversed (53..27)
                if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.chests[cidx].slots[slot]) {
                    containers.dirty = true;
                }
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            } else if mode == 2 && ((button >= 0 && button < 9) || button == 40) {
                let hidx: i64 = if button == 40 { 40 } else { button };
                let tmp = containers.chests[cidx].slots[slot];
                containers.chests[cidx].slots[slot] = pmgr.players[c.player_idx].inventory[hidx];
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
                containers.dirty = true;
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            } else if mode == 4 {
                let st = containers.chests[cidx].slots[slot];
                if !item::is_empty(st) {
                    let dcnt: u8 = if button == 1 { st.count } else { 1 };
                    let dstack = item::ItemStack { item_id: st.item_id, count: dcnt, durability: st.durability };
                    let p = pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                    if dcnt >= st.count {
                        containers.chests[cidx].slots[slot] = item::empty_stack();
                    } else {
                        containers.chests[cidx].slots[slot].count -= dcnt;
                    }
                    containers.dirty = true;
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                    send_conn(c, spkt);
                }
            } else {
                apply_slot_click(containers.chests[cidx].slots[slot], c.cursor, button);
                containers.dirty = true;
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
                if g_java_pending_chest_slots.len < 32 {
                    g_java_pending_chest_slots.push(JavaContainerSlotRelay {
                        bx:    c.open_bx,
                        by:    c.open_by,
                        bz:    c.open_bz,
                        slot:  slot,
                        stack: containers.chests[cidx].slots[slot],
                    });
                }
            }
        } else if slot >= 27 && slot <= 62 {
            let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
            if mode == 1 {
                // Shift-click: move player inventory -> chest (stack matching first, then empty 0..26)
                if quick_move_to_chest(containers.chests[cidx], pmgr.players[c.player_idx].inventory[inv_idx]) {
                    containers.dirty = true;
                }
                var spkt: u8[>..] = [];
                for ci in 27 {
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, ci as i16, containers.chests[cidx].slots[ci]);
                }
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
                sync_hotbar(c, pmgr.players[c.player_idx]);
            } else if mode == 2 && ((button >= 0 && button < 9) || button == 40) {
                let hidx: i64 = if button == 40 { 40 } else { button };
                let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[hidx];
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            } else if mode == 4 {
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
                    sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
                }
            } else {
                apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        }
    } else if is_furnace {
        let fidx = container::ensure_furnace(containers, c.open_bx, c.open_by, c.open_bz);
        if mode == 6 {
            apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
            sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
            return;
        }
        if slot == 0 {
            if mode == 1 {
                if quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], containers.furnaces[fidx].input) {
                    containers.dirty = true;
                }
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
            } else {
                apply_slot_click(containers.furnaces[fidx].input, c.cursor, button);
                containers.dirty = true;
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        } else if slot == 1 {
            if mode == 1 {
                if quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], containers.furnaces[fidx].fuel) {
                    containers.dirty = true;
                }
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
            } else {
                apply_slot_click(containers.furnaces[fidx].fuel, c.cursor, button);
                containers.dirty = true;
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        } else if slot == 2 {
            // Furnace output is take-only (supports shift-click, hotbar swap, drop key, and cursor take/merge)
            let out_st = containers.furnaces[fidx].output;
            if !item::is_empty(out_st) {
                if mode == 1 {
                    if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.furnaces[fidx].output) {
                        containers.dirty = true;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 2, containers.furnaces[fidx].output);
                        send_conn(c, spkt);
                        sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
                        award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                    }
                } else if mode == 4 {
                    let drop_cnt: u8 = if button == 1 || out_st.count <= 1 { out_st.count } else { 1 };
                    let dstack = item::ItemStack { item_id: out_st.item_id, count: drop_cnt, durability: out_st.durability };
                    let p = pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                    if drop_cnt >= out_st.count {
                        containers.furnaces[fidx].output = item::empty_stack();
                    } else {
                        containers.furnaces[fidx].output.count -= drop_cnt;
                    }
                    containers.dirty = true;
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 2, containers.furnaces[fidx].output);
                    send_conn(c, spkt);
                    award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                } else if mode == 2 && button >= 0 && button < 9 {
                    let hidx = button as i64;
                    if item::is_empty(pmgr.players[c.player_idx].inventory[hidx]) {
                        pmgr.players[c.player_idx].inventory[hidx] = out_st;
                        containers.furnaces[fidx].output = item::empty_stack();
                        containers.dirty = true;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                        send_conn(c, spkt);
                        sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
                        award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                    }
                } else if item::is_empty(c.cursor) {
                    c.cursor = out_st;
                    containers.furnaces[fidx].output = item::empty_stack();
                    containers.dirty = true;
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                    java_packets::encode_set_cursor_item(spkt, c.cursor);
                    send_conn(c, spkt);
                    award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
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
                        award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                    }
                }
            }
        } else if slot >= 3 && slot <= 38 {
            let inv_idx: i64 = if slot >= 30 { slot - 30 } else { slot + 6 };
            if mode == 1 {
                // Vanilla furnace quick-move: smeltable -> input (0), else fuel -> fuel (1), else main <-> hotbar
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    var moved = false;
                    if container::smelt_result_for_kind(st.item_id, containers.furnaces[fidx].kind) != 0 {
                        if merge_into_slot(containers.furnaces[fidx].input, pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(containers.furnaces[fidx].input, pmgr.players[c.player_idx].inventory[inv_idx]) {
                            containers.dirty = true;
                            moved = true;
                        }
                    } else if container::fuel_burn_ticks(st.item_id) > 0 {
                        if merge_into_slot(containers.furnaces[fidx].fuel, pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(containers.furnaces[fidx].fuel, pmgr.players[c.player_idx].inventory[inv_idx]) {
                            containers.dirty = true;
                            moved = true;
                        }
                    }
                    if !moved {
                        if inv_idx < 9 {
                            let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 9, 36, false);
                        } else {
                            let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, 9, false);
                        }
                    }
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
                    send_conn(c, spkt);
                    sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
                }
            } else {
                apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        }
    } else if is_enchant {
        if mode == 6 {
            apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
            sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
            return;
        }
        if slot == 0 || slot == 1 {
            let eidx = slot as i64;
            if mode == 1 {
                let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], c.enchant_slots[eidx]);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.enchant_slots[eidx]);
                send_conn(c, spkt);
                sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
            } else {
                apply_slot_click(c.enchant_slots[eidx], c.cursor, button);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.enchant_slots[eidx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
            if slot == 0 {
                refresh_enchant_offers(c, w);
            }
        } else if slot >= 2 && slot <= 37 {
            let inv_idx: i64 = if slot >= 29 { slot - 29 } else { slot + 7 };
            if mode == 1 {
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    var moved = false;
                    var touched_slot0 = false;
                    if st.item_id == item::id_by_name("minecraft:lapis_lazuli") {
                        moved = merge_into_slot(c.enchant_slots[1], pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(c.enchant_slots[1], pmgr.players[c.player_idx].inventory[inv_idx]);
                    } else if item::is_empty(c.enchant_slots[0]) {
                        c.enchant_slots[0] = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability };
                        if st.count <= 1 {
                            pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                        } else {
                            pmgr.players[c.player_idx].inventory[inv_idx].count--;
                        }
                        moved = true;
                        touched_slot0 = true;
                    }
                    if !moved {
                        if inv_idx < 9 {
                            let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 9, 36, false);
                        } else {
                            let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, 9, false);
                        }
                    }
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, c.enchant_slots[0]);
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 1, c.enchant_slots[1]);
                    send_conn(c, spkt);
                    sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
                    if touched_slot0 {
                        refresh_enchant_offers(c, w);
                    }
                }
            } else {
                apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        }
    } else if is_player_win || is_table {
        let grid_w:   i32 = if is_table { 3 } else { 2 };
        let grid_h:   i32 = if is_table { 3 } else { 2 };
        let grid_cnt: i16 = if is_table { 9 } else { 4 };
        if mode == 6 {
            apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
            if is_table {
                sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
            } else {
                sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
            }
            return;
        }
        if slot == 0 {
            // Crafting output slot: shift-click crafts batch into hotbar reversed (44..36) then main reversed (35..9)
            if mode == 1 {
                var crafted_any = false;
                for _ in 64 {
                    let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    if item::is_empty(prev) || !can_fit_all_in_player_inv(pmgr.players[c.player_idx], prev) {
                        break;
                    }
                    var crafted, crafted_ok = crafting::craft_once(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    if !crafted_ok { break; }
                    let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], crafted);
                    crafted_any = true;
                }
                if crafted_any {
                    let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, next_out);
                    for gi in grid_cnt {
                        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, gi + 1, c.craft_grid[gi as i64]);
                    }
                    send_conn(c, spkt);
                    if is_table {
                        sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                    } else {
                        sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                    }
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
                        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, next_out);
                        java_packets::encode_set_cursor_item(spkt, c.cursor);
                        for gi in grid_cnt {
                            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, gi + 1, c.craft_grid[gi as i64]);
                        }
                        send_conn(c, spkt);
                    }
                }
            }
        } else if slot >= 1 && slot <= grid_cnt {
            let gidx = (slot - 1) as i64;
            if mode == 1 {
                // Shift-click from crafting grid -> main (9..35) then hotbar (0..8)
                let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], c.craft_grid[gidx]);
                let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.craft_grid[gidx]);
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
                send_conn(c, spkt);
                if is_table {
                    sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                } else {
                    sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                }
            } else {
                apply_slot_click(c.craft_grid[gidx], c.cursor, button);
                let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.craft_grid[gidx]);
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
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
                        if inv_idx >= 36 || inv_idx == pmgr.players[c.player_idx].selected_slot {
                            broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                        }
                    }
                } else if mode == 1 {
                    let st = pmgr.players[c.player_idx].inventory[inv_idx];
                    if !item::is_empty(st) {
                        if is_player_win {
                            if inv_idx >= 36 {
                                // Armor (5..8 -> inv[39..36]) or offhand (45 -> inv[40]) -> main (9..35) then hotbar (0..8)
                                let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx]);
                                broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                            } else {
                                // Main (9..35) or hotbar (0..8): equip armor into matching empty armor slot first
                                let arm = armor_slot_for_item(st.item_id);
                                if arm >= 0 && item::is_empty(pmgr.players[c.player_idx].inventory[arm]) {
                                    pmgr.players[c.player_idx].inventory[arm] = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability };
                                    if st.count <= 1 {
                                        pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                    } else {
                                        pmgr.players[c.player_idx].inventory[inv_idx].count--;
                                    }
                                    broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                                } else if inv_idx < 9 {
                                    // Hotbar (36..44 -> inv[0..8]) -> main (9..35 -> inv[9..35])
                                    let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 9, 36, false);
                                } else {
                                    // Main (9..35 -> inv[9..35]) -> hotbar (36..44 -> inv[0..8])
                                    let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, 9, false);
                                }
                            }
                            sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                        } else {
                            // Crafting table player inventory: main <-> hotbar
                            if inv_idx < 9 {
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 9, 36, false);
                            } else {
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, 9, false);
                            }
                            sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                        }
                        return;
                    }
                } else if mode == 2 && ((button >= 0 && button < 9) || button == 40) {
                    let hidx: i64 = if button == 40 { 40 } else { button };
                    let can_swap = !(is_player_win && inv_idx >= 36 && inv_idx <= 39 && !can_place_in_armor_slot(inv_idx, pmgr.players[c.player_idx].inventory[hidx].item_id));
                    if can_swap {
                        let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                        pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[hidx];
                        pmgr.players[c.player_idx].inventory[hidx] = tmp;
                        broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                    }
                    if is_table {
                        sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                    } else {
                        sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                    }
                    return;
                } else {
                    let armor_reject = is_player_win && inv_idx >= 36 && inv_idx <= 39 && !item::is_empty(c.cursor) && !can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                    if !armor_reject {
                        apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                        if inv_idx >= 36 || inv_idx == pmgr.players[c.player_idx].selected_slot {
                            broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                        }
                    }
                }
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        }
    }
}
