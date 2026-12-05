// Java Edition Play-state container click dispatcher and player/crafting-table click handler.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import world.world;
import world.redstone;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_brewing;
import protocol.java.play_actions_container_workstations;

// Toggle a minecraft:barrel block's `open` blockstate property (preserving facing) in `dim` and
// broadcast the block update + barrel open/close sound when the state transitions.
fn set_barrel_open_state_dim(
    s:    Server&,
    w:    world::World&,
    dim:  i32,
    bx:   i32,
    by:   i32,
    bz:   i32,
    open: bool,
) -> bool {
    let cur = world::get_block_dim(w, dim, bx, by, bz);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:barrel" { return false; }
    let target_val: const u8[:] = if open { "true" } else { "false" };
    let next_sid, changed = redstone::set_prop_str(cur, "open", target_val);
    if !changed { return false; }
    world::set_block_dim(w, dim, bx, by, bz, next_sid);
    broadcast_block_update(s, bx, by, bz, next_sid);
    var snd_pkt: u8[>..] = [];
    let snd_name: const u8[:] = if open { "minecraft:block.barrel.open" } else { "minecraft:block.barrel.close" };
    java_packets::encode_sound(snd_pkt, snd_name, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 0.5, 0.95, 0);
    broadcast_play(s, snd_pkt);
    return true;
}

fn set_barrel_open_state(
    s:    Server&,
    w:    world::World&,
    bx:   i32,
    by:   i32,
    bz:   i32,
    open: bool,
) -> bool {
    return set_barrel_open_state_dim(s, w, world::DIM_OVERWORLD, bx, by, bz, open);
}

// Close a previously opened minecraft:barrel for `c` (setting open=false) if no other
// active Java connection currently has that same barrel open.
fn close_open_barrel_for_conn(
    s: Server&,
    c: JavaConn&,
    w: world::World&,
) {
    if c.open_window_id <= 0 { return; }
    if c.open_window_type != MENU_TYPE_GENERIC_9X3 || c.open_is_ender_chest { return; }
    let bdim = c.open_dim;
    let bx = c.open_bx;
    let by = c.open_by;
    let bz = c.open_bz;
    for i in s.conns.len {
        if s.conns[i].fd >= 0 && s.conns[i].fd != c.fd && s.conns[i].state == ConnState.Play
            && s.conns[i].open_window_id > 0 && s.conns[i].open_window_type == MENU_TYPE_GENERIC_9X3
            && s.conns[i].open_dim == bdim && s.conns[i].open_bx == bx && s.conns[i].open_by == by && s.conns[i].open_bz == bz
        {
            return;
        }
    }
    let _ = set_barrel_open_state_dim(s, w, bdim, bx, by, bz, false);
}

// Deliver crafting container remainders (e.g. empty buckets, glass bottles) to player inventory,
// dropping exact leftovers into the world when full (matching handle_container_close).
// Returns true if any remainder entered the player's inventory.
fn give_or_drop_craft_remainders(
    p:          player::Player&,
    drop_store: drops::Store&,
    rems:       const item::ItemStack[:],
    rem_count:  i32,
) -> bool {
    var added_to_inv = false;
    for ri in rem_count {
        let r = rems[ri as i64];
        if item::is_empty(r) { continue; }
        let leftover = player::give_item_remainder(p, r);
        if leftover < r.count {
            added_to_inv = true;
        }
        if leftover > 0 {
            let dstack = item::ItemStack { item_id: r.item_id, count: leftover, durability: r.durability, potion_id: r.potion_id };
            let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
        }
    }
    return added_to_inv;
}

fn handle_player_or_crafting_click(
    s:             Server&,
    c:             JavaConn&,
    win_id:        i32,
    slot:          i16,
    button:        i8,
    mode:          i32,
    is_player_win: bool,
    is_table:      bool,
    pmgr:          player::Manager&,
    drop_store:    drops::Store&,
) {
    let grid_w:   i32 = if is_table { 3 } else { 2 };
    let grid_h:   i32 = if is_table { 3 } else { 2 };
    let grid_cnt: i16 = if is_table { 9 } else { 4 };
    if mode == CLICK_MODE_PICKUP_ALL {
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
        if mode == CLICK_MODE_QUICK_MOVE {
            var crafted_any = false;
            var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
            for _ in 64 {
                let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                if item::is_empty(prev) || !can_fit_all_in_player_inv(pmgr.players[c.player_idx], prev) {
                    break;
                }
                var crafted, crafted_ok, rem_cnt = crafting::craft_once_with_remainders(c.craft_grid[..grid_cnt as i64], grid_w, grid_h, rems[..]);
                if !crafted_ok { break; }
                let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], crafted);
                if rem_cnt > 0 {
                    let _ = give_or_drop_craft_remainders(pmgr.players[c.player_idx], drop_store, rems[..], rem_cnt);
                }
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
                var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
                let crafted, crafted_ok, rem_cnt = crafting::craft_once_with_remainders(c.craft_grid[..grid_cnt as i64], grid_w, grid_h, rems[..]);
                if crafted_ok {
                    if item::is_empty(c.cursor) {
                        c.cursor = crafted;
                    } else {
                        c.cursor.count += crafted.count;
                    }
                    var rem_inv_dirty = false;
                    if rem_cnt > 0 {
                        rem_inv_dirty = give_or_drop_craft_remainders(pmgr.players[c.player_idx], drop_store, rems[..], rem_cnt);
                    }
                    let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, next_out);
                    java_packets::encode_set_cursor_item(spkt, c.cursor);
                    for gi in grid_cnt {
                        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, gi + 1, c.craft_grid[gi as i64]);
                    }
                    send_conn(c, spkt);
                    if rem_inv_dirty {
                        if is_table {
                            sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                        } else {
                            sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                        }
                    }
                }
            }
        }
    } else if slot >= 1 && slot <= grid_cnt {
        let gidx = (slot - 1) as i64;
        if mode == CLICK_MODE_QUICK_MOVE {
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
            else if slot == 45 { inv_idx = player::SLOT_OFFHAND_LEGACY; }
        } else {
            if slot >= 37 && slot <= 45 { inv_idx = slot - 37; }
            else if slot >= 10 && slot <= 36 { inv_idx = slot - 1; }
        }
        if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
            if mode == CLICK_MODE_THROW {
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    let dcnt: u8 = if button == 1 { st.count } else { 1 };
                    let dstack = item::ItemStack { item_id: st.item_id, count: dcnt, durability: st.durability, potion_id: st.potion_id };
                    let p .= pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                    if dcnt >= st.count {
                        pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                    }
                    if inv_idx >= player::SLOT_BOOTS || inv_idx == pmgr.players[c.player_idx].selected_slot {
                        broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                    }
                }
            } else if mode == CLICK_MODE_QUICK_MOVE {
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    if is_player_win {
                        if inv_idx >= player::SLOT_BOOTS {
                            // Armor (5..8 -> inv[39..36]) or offhand (45 -> inv[40]) -> main (9..35) then hotbar (0..8)
                            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx]);
                            broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                        } else {
                            // Main (9..35) or hotbar (0..8): equip armor into matching empty armor slot first
                            let arm = armor_slot_for_item(st.item_id);
                            if arm >= 0 && item::is_empty(pmgr.players[c.player_idx].inventory[arm]) {
                                pmgr.players[c.player_idx].inventory[arm] = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability, potion_id: st.potion_id };
                                if st.count <= 1 {
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                } else {
                                    pmgr.players[c.player_idx].inventory[inv_idx].count--;
                                }
                                broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                            } else if inv_idx < player::HOTBAR_SIZE {
                                // Hotbar (36..44 -> inv[0..8]) -> main (9..35 -> inv[9..35])
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                            } else {
                                // Main (9..35 -> inv[9..35]) -> hotbar (36..44 -> inv[0..8])
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                            }
                        }
                        sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                    } else {
                        // Crafting table player inventory (Vanilla CraftingMenu.quickMoveStack):
                        // Move into 3x3 crafting grid (1..9) first; if grid is full, fall back to hotbar <-> main.
                        if !quick_move_to_craft_grid(c, 9, pmgr.players[c.player_idx].inventory[inv_idx]) {
                            if inv_idx < player::HOTBAR_SIZE {
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                            } else {
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                            }
                        }
                        if inv_idx == pmgr.players[c.player_idx].selected_slot {
                            broadcast_player_equipment(s, c, pmgr.players[c.player_idx]);
                        }
                        let preview = crafting::preview_stacks(c.craft_grid[..9], 3, 3);
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
                        for gi in 9 {
                            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, (gi + 1) as i16, c.craft_grid[gi]);
                        }
                        send_conn(c, spkt);
                        sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                    }
                    return;
                }
            } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
                let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
                let can_swap = !(is_player_win && inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET && !can_place_in_armor_slot(inv_idx, pmgr.players[c.player_idx].inventory[hidx].item_id));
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
                let armor_reject = is_player_win && inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET && !item::is_empty(c.cursor) && !can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                if !armor_reject {
                    apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                    if inv_idx >= player::SLOT_BOOTS || inv_idx == pmgr.players[c.player_idx].selected_slot {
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

const BREWING_CONTENT_SLOT_COUNT: i32 = 41; // 5 brewing (3 bottles + ingredient + fuel) + 27 main + 9 hotbar

fn encode_brewing_stand_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    bs:       JavaBrewingStandState&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, win_id);
    codec::write_i32(body, state_id);
    codec::write_i32(body, BREWING_CONTENT_SLOT_COUNT);
    for i in BREWING_BOTTLE_COUNT { java_packets::write_slot_stack(body, bs.bottle_items[i]); }
    java_packets::write_slot_stack(body, bs.data.ingredient);
    java_packets::write_slot_stack(body, bs.data.fuel);
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(body, p.inventory[i]); }
    java_packets::write_slot_stack(body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, body);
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
    if mode == CLICK_MODE_QUICK_CRAFT {
        handle_quick_craft_drag(c, win_id, slot, button, pmgr, containers);
        return;
    }
    // Drop cursor outside window (slot == -999)
    if slot == CONTAINER_SLOT_OUTSIDE && mode == CLICK_MODE_PICKUP && !item::is_empty(c.cursor) {
        let drop_cnt: u8 = if button == 1 { 1 } else { c.cursor.count };
        let dstack = item::ItemStack { item_id: c.cursor.item_id, count: drop_cnt, durability: c.cursor.durability, potion_id: c.cursor.potion_id };
        let p .= pmgr.players[c.player_idx];
        let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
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
    let is_table = has_open_win && c.open_window_type == MENU_TYPE_CRAFTING;
    let is_chest = has_open_win && (c.open_window_type == MENU_TYPE_GENERIC_9X3 || c.open_window_type == MENU_TYPE_SHULKER_BOX);
    let is_furnace = has_open_win && (c.open_window_type == MENU_TYPE_FURNACE || c.open_window_type == MENU_TYPE_BLAST_FURNACE || c.open_window_type == MENU_TYPE_SMOKER);
    let is_enchant = has_open_win && c.open_window_type == MENU_TYPE_ENCHANTMENT;
    let is_brewing = has_open_win && c.open_window_type == MENU_TYPE_BREWING_STAND;
    let is_player_win = win_id == 0;
    if is_chest {
        handle_chest_container_click(c, win_id, slot, button, mode, pmgr, drop_store, containers);
    } else if is_furnace {
        handle_furnace_container_click(c, win_id, slot, button, mode, w, pmgr, drop_store, containers);
    } else if is_enchant {
        handle_enchant_container_click(c, win_id, slot, button, mode, w, pmgr);
    } else if is_brewing {
        handle_brewing_stand_container_click(s, c, win_id, slot, button, mode, w, pmgr, drop_store);
    } else if is_player_win || is_table {
        handle_player_or_crafting_click(s, c, win_id, slot, button, mode, is_player_win, is_table, pmgr, drop_store);
    }
}
