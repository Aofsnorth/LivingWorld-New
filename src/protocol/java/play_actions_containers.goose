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
    pmgr: player::Manager&,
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
    broadcast_block_update_dim(s, pmgr, dim, bx, by, bz, next_sid);
    var snd_pkt: u8[>..] = [];
    let snd_name: const u8[:] = if open { "minecraft:block.barrel.open" } else { "minecraft:block.barrel.close" };
    java_packets::encode_sound(snd_pkt, snd_name, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 0.5, 0.95, 0);
    broadcast_play_dim(s, pmgr, dim, snd_pkt);
    return true;
}

// Close a previously opened minecraft:barrel for `c` (setting open=false) if no other
// active Java connection currently has that same barrel open.
fn close_open_barrel_for_conn(
    s:    Server&,
    c:    JavaConn&,
    w:    world::World&,
    pmgr: player::Manager&,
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
            && !s.conns[i].open_is_ender_chest
            && s.conns[i].open_dim == bdim && s.conns[i].open_bx == bx && s.conns[i].open_by == by && s.conns[i].open_bz == bz
        {
            return;
        }
    }
    let _ = set_barrel_open_state_dim(s, w, pmgr, bdim, bx, by, bz, false);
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
        if ri >= rems.len { break; }
        let r = rems[ri];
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

// Vanilla ClickType.CLONE (middle-click in Creative mode).
const CLICK_MODE_CLONE: i32 = 3;

fn jvak_stack_eq(a: item::ItemStack, b: item::ItemStack) -> bool {
    return a.item_id == b.item_id && a.count == b.count && a.durability == b.durability && a.potion_id == b.potion_id;
}

fn jvak_next_state_id(cur: i32) -> i32 {
    return (cur + 1) & 32767;
}

// Vanilla ClickType.CLONE: in Creative with an empty cursor, clone a full stack of `slot_st` onto `cursor`.
fn try_clone_slot_to_cursor(p: player::Player&, cursor: item::ItemStack&, slot_st: item::ItemStack) -> bool {
    if p.gamemode != GM_CREATIVE || !item::is_empty(cursor) || item::is_empty(slot_st) {
        return false;
    }
    cursor = jslots_with_count(slot_st, item::props(slot_st.item_id).max_stack);
    return true;
}

// Vanilla ArmorSlot (max stack size 1) PICKUP click handler (BH-R1-191).
// Returns true if the armor slot changed so callers can broadcast equipment.
fn apply_armor_slot_pickup_click(slot_st: item::ItemStack&, cursor: item::ItemStack&, button: i8, inv_idx: i64) -> bool {
    if item::is_empty(cursor) {
        if item::is_empty(slot_st) { return false; }
        apply_slot_click(slot_st, cursor, button);
        return true;
    }
    if !can_place_in_armor_slot(inv_idx, cursor.item_id) {
        return false;
    }
    if item::is_empty(slot_st) {
        slot_st = jslots_with_count(cursor, 1);
        if cursor.count <= 1 {
            cursor = item::empty_stack();
        } else {
            cursor.count--;
        }
        return true;
    }
    if cursor.count == 1 {
        let tmp = slot_st;
        slot_st = cursor;
        cursor = tmp;
        return true;
    }
    return false;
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
    let sel_slot = pmgr.players[c.player_idx].selected_slot;
    let sel_valid = sel_slot < player::HOTBAR_SIZE;
    let sel_before = if sel_valid { pmgr.players[c.player_idx].inventory[sel_slot] } else { item::empty_stack() };
    if mode == CLICK_MODE_PICKUP_ALL {
        if slot <= 45 {
            apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
            if sel_valid && !jvak_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]) {
                broadcast_player_equipment(s, pmgr, c);
            }
        }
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
                if sel_valid && !jvak_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]) {
                    broadcast_player_equipment(s, pmgr, c);
                }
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
            } else {
                let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                var spkt: u8[>..] = [];
                java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
                java_packets::encode_set_cursor_item(spkt, c.cursor);
                send_conn(c, spkt);
            }
        } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
            let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            let can_take = !item::is_empty(prev) && (item::is_empty(c.cursor) || (jslots_can_stack(c.cursor, prev) && c.cursor.count + prev.count <= item::props(prev.item_id).max_stack));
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
                    return;
                }
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            var spkt: u8[>..] = [];
            if !item::is_empty(prev) && item::is_empty(pmgr.players[c.player_idx].inventory[hidx]) {
                var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
                let crafted, crafted_ok, rem_cnt = crafting::craft_once_with_remainders(c.craft_grid[..grid_cnt as i64], grid_w, grid_h, rems[..]);
                if crafted_ok {
                    pmgr.players[c.player_idx].inventory[hidx] = crafted;
                    if rem_cnt > 0 {
                        let _ = give_or_drop_craft_remainders(pmgr.players[c.player_idx], drop_store, rems[..], rem_cnt);
                    }
                    if hidx == pmgr.players[c.player_idx].selected_slot || hidx == player::SLOT_OFFHAND_LEGACY {
                        broadcast_player_equipment(s, pmgr, c);
                    }
                    let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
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
                    return;
                }
            }
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
            send_conn(c, spkt);
            if is_table {
                sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
            } else {
                sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
            }
        } else if mode == CLICK_MODE_THROW {
            let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            if item::is_empty(c.cursor) && !item::is_empty(prev) {
                var rems: item::ItemStack[9] = [item::ItemStack {}; 9];
                let crafted, crafted_ok, rem_cnt = crafting::craft_once_with_remainders(c.craft_grid[..grid_cnt as i64], grid_w, grid_h, rems[..]);
                if crafted_ok {
                    let p .= pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, crafted);
                    var rem_inv_dirty = false;
                    if rem_cnt > 0 {
                        rem_inv_dirty = give_or_drop_craft_remainders(pmgr.players[c.player_idx], drop_store, rems[..], rem_cnt);
                    }
                    let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, next_out);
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
                    return;
                }
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else if mode == CLICK_MODE_CLONE {
            let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            let _ = try_clone_slot_to_cursor(pmgr.players[c.player_idx], c.cursor, prev);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else {
            let prev = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, prev);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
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
        } else if mode == CLICK_MODE_THROW {
            if item::is_empty(c.cursor) && !item::is_empty(c.craft_grid[gidx]) {
                let st = c.craft_grid[gidx];
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let dstack = jslots_with_count(st, dcnt);
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if dcnt >= st.count {
                    c.craft_grid[gidx] = item::empty_stack();
                } else {
                    c.craft_grid[gidx].count -= dcnt;
                }
            }
            let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.craft_grid[gidx]);
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = c.craft_grid[gidx];
            c.craft_grid[gidx] = pmgr.players[c.player_idx].inventory[hidx];
            pmgr.players[c.player_idx].inventory[hidx] = tmp;
            if hidx == pmgr.players[c.player_idx].selected_slot || hidx == player::SLOT_OFFHAND_LEGACY {
                broadcast_player_equipment(s, pmgr, c);
            }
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
        } else if mode == CLICK_MODE_CLONE {
            let _ = try_clone_slot_to_cursor(pmgr.players[c.player_idx], c.cursor, c.craft_grid[gidx]);
            let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.craft_grid[gidx]);
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
            apply_slot_click(c.craft_grid[gidx], c.cursor, button);
            let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, c.craft_grid[gidx]);
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, 0, preview);
            java_packets::encode_set_cursor_item(spkt, c.cursor);
            send_conn(c, spkt);
        } else {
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
                if item::is_empty(c.cursor) {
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
                            broadcast_player_equipment(s, pmgr, c);
                        }
                    }
                }
            } else if mode == CLICK_MODE_QUICK_MOVE {
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    if is_player_win {
                        if inv_idx >= player::SLOT_BOOTS {
                            // Armor (5..8 -> inv[39..36]) or offhand (45 -> inv[40]) -> main (9..35) then hotbar (0..8)
                            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx]);
                            broadcast_player_equipment(s, pmgr, c);
                        } else {
                            // Main (9..35) or hotbar (0..8): equip armor into matching empty armor slot first,
                            // or equip minecraft:shield into empty offhand slot (45 -> inv[40]) per Java 26.3.
                            let arm = armor_slot_for_item(st.item_id);
                            if arm >= 0 && item::is_empty(pmgr.players[c.player_idx].inventory[arm]) {
                                pmgr.players[c.player_idx].inventory[arm] = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability, potion_id: st.potion_id };
                                if st.count <= 1 {
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                } else {
                                    pmgr.players[c.player_idx].inventory[inv_idx].count--;
                                }
                                broadcast_player_equipment(s, pmgr, c);
                            } else if item::props(st.item_id).name == "minecraft:shield"
                                && item::is_empty(pmgr.players[c.player_idx].inventory[player::SLOT_OFFHAND_LEGACY])
                            {
                                pmgr.players[c.player_idx].inventory[player::SLOT_OFFHAND_LEGACY] = item::ItemStack { item_id: st.item_id, count: 1, durability: st.durability, potion_id: st.potion_id };
                                if st.count <= 1 {
                                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                                } else {
                                    pmgr.players[c.player_idx].inventory[inv_idx].count--;
                                }
                                broadcast_player_equipment(s, pmgr, c);
                            } else if inv_idx < player::HOTBAR_SIZE {
                                // Hotbar (36..44 -> inv[0..8]) -> main (9..35 -> inv[9..35])
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                                if sel_valid && !jvak_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]) {
                                    broadcast_player_equipment(s, pmgr, c);
                                }
                            } else {
                                // Main (9..35 -> inv[9..35]) -> hotbar (36..44 -> inv[0..8])
                                let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                                if sel_valid && !jvak_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]) {
                                    broadcast_player_equipment(s, pmgr, c);
                                }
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
                        if sel_valid && !jvak_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]) {
                            broadcast_player_equipment(s, pmgr, c);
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
                let incoming = pmgr.players[c.player_idx].inventory[hidx];
                let is_armor_slot = is_player_win && inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET;
                let can_swap = !is_armor_slot || item::is_empty(incoming) || (can_place_in_armor_slot(inv_idx, incoming.item_id) && incoming.count <= 1);
                if can_swap {
                    let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                    pmgr.players[c.player_idx].inventory[inv_idx] = incoming;
                    pmgr.players[c.player_idx].inventory[hidx] = tmp;
                    broadcast_player_equipment(s, pmgr, c);
                }
                if is_table {
                    sync_open_window_player_inv(c, win_id, 10, 37, pmgr.players[c.player_idx]);
                } else {
                    sync_player_inv_and_cursor(c, pmgr.players[c.player_idx]);
                }
                return;
            } else if mode == CLICK_MODE_CLONE {
                let _ = try_clone_slot_to_cursor(pmgr.players[c.player_idx], c.cursor, pmgr.players[c.player_idx].inventory[inv_idx]);
            } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
                let is_armor_slot = is_player_win && inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET;
                if is_armor_slot {
                    if apply_armor_slot_pickup_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button, inv_idx) {
                        broadcast_player_equipment(s, pmgr, c);
                    }
                } else {
                    apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
                    if inv_idx >= player::SLOT_BOOTS || inv_idx == pmgr.players[c.player_idx].selected_slot {
                        broadcast_player_equipment(s, pmgr, c);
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

const PLAYER_INV_CONTAINER_SLOTS: i32 = 36; // 27 main + 9 hotbar
const CRAFTING_TOP_SLOT_COUNT:    i32 = 10; // 1 result + 9 grid (total 46)
const ENCHANT_TOP_SLOT_COUNT:     i32 = 2;  // 0=item, 1=lapis (total 38)
const ENCHANT_CONTENT_SLOT_COUNT: i32 = ENCHANT_TOP_SLOT_COUNT + PLAYER_INV_CONTAINER_SLOTS;
const CRAFTER_GRID_SLOT_COUNT:    i32 = 9;  // 0..8 input grid
// Live Java 26.3 CrafterMenu layout: 9 grid (0..8) + 27 main (9..35) + 9 hotbar (36..44) + 1 trailing result (45).
const CRAFTER_CONTENT_SLOT_COUNT: i32 = CRAFTER_GRID_SLOT_COUNT + PLAYER_INV_CONTAINER_SLOTS + 1;
const BREWING_CONTENT_SLOT_COUNT: i32 = 41; // 5 brewing (3 bottles + ingredient + fuel) + 27 main + 9 hotbar

// Reusable non-reentrant scratch buffer for container-open CB_PLAY_SET_CONTENT framing.
var g_jcont_open_body: u8[>..] = [];

// Emit CB_PLAY_SET_CONTENT for containers with `top_slots` empty top slots followed by
// 27 main inventory slots (inventory[9..35]), 9 hotbar slots (inventory[0..8]), and `carried`.
fn encode_empty_top_container_content(
    out:       u8[>..]&,
    win_id:    i32,
    state_id:  i32,
    top_slots: i32,
    p:         player::Player&,
    carried:   item::ItemStack,
) {
    let safe_top = if top_slots > 0 { top_slots } else { 0 };
    g_jcont_open_body.clear();
    codec::write_i32(g_jcont_open_body, win_id);
    codec::write_i32(g_jcont_open_body, state_id);
    codec::write_i32(g_jcont_open_body, safe_top + PLAYER_INV_CONTAINER_SLOTS);
    for _ in safe_top { java_packets::write_slot_stack(g_jcont_open_body, item::empty_stack()); }
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[i]); }
    java_packets::write_slot_stack(g_jcont_open_body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jcont_open_body);
}

// Emit CB_PLAY_SET_CONTENT (38 slots + carried) for EnchantmentMenu:
// c.enchant_slots[0..1] + 27 main inventory + 9 hotbar + carried.
fn encode_enchant_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    c:        JavaConn&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    g_jcont_open_body.clear();
    codec::write_i32(g_jcont_open_body, win_id);
    codec::write_i32(g_jcont_open_body, state_id);
    codec::write_i32(g_jcont_open_body, ENCHANT_CONTENT_SLOT_COUNT);
    java_packets::write_slot_stack(g_jcont_open_body, c.enchant_slots[0]);
    java_packets::write_slot_stack(g_jcont_open_body, c.enchant_slots[1]);
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[i]); }
    java_packets::write_slot_stack(g_jcont_open_body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jcont_open_body);
}

// Return the Java 26.3 (Protocol 777) leading container slot count before the 36 player inventory slots.
// Note: MENU_TYPE_CRAFTER_3X3 has 1 additional trailing result slot at index 45 (total 46), and
// MENU_TYPE_LECTERN has 0 player inventory slots (total 1). Returns -1 for unknown menu IDs.
fn workstation_top_slot_count(menu_type: i32) -> i32 {
    if menu_type == MENU_TYPE_GENERIC_9X1 || menu_type == MENU_TYPE_GENERIC_3X3 || menu_type == MENU_TYPE_CRAFTER_3X3 {
        return 9;
    }
    if menu_type == MENU_TYPE_GENERIC_9X2 { return 18; }
    if menu_type == MENU_TYPE_GENERIC_9X3 || menu_type == MENU_TYPE_SHULKER_BOX { return 27; }
    if menu_type == MENU_TYPE_GENERIC_9X4 { return 36; }
    if menu_type == MENU_TYPE_GENERIC_9X5 { return 45; }
    if menu_type == MENU_TYPE_GENERIC_9X6 { return 54; }
    if menu_type == MENU_TYPE_ANVIL
        || menu_type == MENU_TYPE_BLAST_FURNACE
        || menu_type == MENU_TYPE_FURNACE
        || menu_type == MENU_TYPE_GRINDSTONE
        || menu_type == MENU_TYPE_MERCHANT
        || menu_type == MENU_TYPE_SMOKER
        || menu_type == MENU_TYPE_CARTOGRAPHY_TABLE
    {
        return 3;
    }
    if menu_type == MENU_TYPE_BEACON || menu_type == MENU_TYPE_LECTERN { return 1; }
    if menu_type == MENU_TYPE_BREWING_STAND || menu_type == MENU_TYPE_HOPPER { return 5; }
    if menu_type == MENU_TYPE_CRAFTING { return CRAFTING_TOP_SLOT_COUNT; }
    if menu_type == MENU_TYPE_ENCHANTMENT || menu_type == MENU_TYPE_STONECUTTER { return 2; }
    if menu_type == MENU_TYPE_LOOM || menu_type == MENU_TYPE_SMITHING { return 4; }
    return -1;
}

// Emit CB_PLAY_SET_CONTENT matching Java 26.3 exact slot count and layout for any workstation menu ID.
fn encode_workstation_container_content(
    out:       u8[>..]&,
    win_id:    i32,
    state_id:  i32,
    menu_type: i32,
    p:         player::Player&,
    carried:   item::ItemStack,
) {
    if menu_type == MENU_TYPE_CRAFTER_3X3 {
        g_jcont_open_body.clear();
        codec::write_i32(g_jcont_open_body, win_id);
        codec::write_i32(g_jcont_open_body, state_id);
        codec::write_i32(g_jcont_open_body, CRAFTER_CONTENT_SLOT_COUNT);
        for _ in CRAFTER_GRID_SLOT_COUNT { java_packets::write_slot_stack(g_jcont_open_body, item::empty_stack()); }
        for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[player::HOTBAR_SIZE + i]); }
        for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jcont_open_body, p.inventory[i]); }
        java_packets::write_slot_stack(g_jcont_open_body, item::empty_stack()); // slot 45: non-interactive result preview
        java_packets::write_slot_stack(g_jcont_open_body, carried);
        codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jcont_open_body);
        return;
    }
    if menu_type == MENU_TYPE_LECTERN {
        g_jcont_open_body.clear();
        codec::write_i32(g_jcont_open_body, win_id);
        codec::write_i32(g_jcont_open_body, state_id);
        codec::write_i32(g_jcont_open_body, 1);
        java_packets::write_slot_stack(g_jcont_open_body, item::empty_stack());
        java_packets::write_slot_stack(g_jcont_open_body, carried);
        codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jcont_open_body);
        return;
    }
    let top_slots = workstation_top_slot_count(menu_type);
    if top_slots < 0 { return; }
    encode_empty_top_container_content(out, win_id, state_id, top_slots, p, carried);
}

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
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    if !pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].gamemode == GM_SPECTATOR { return; }
    let win_id, _, slot, button, mode, ok = java_packets::decode_container_click(payload);
    if !ok { return; }
    // BH-R1-182 & BH-R1-190: Reject mismatched window IDs (including win_id == 0 while a
    // container window is open) and enforce reach/block-existence validation (Vanilla
    // AbstractContainerMenu.stillValid) for non-player windows before mutating state_id, drags, drops, or clicks.
    if win_id == 0 {
        if c.open_window_id != 0 { return; }
    } else {
        if c.open_window_id <= 0 || win_id != c.open_window_id { return; }
        if !java_open_container_still_valid(c, w, pmgr.players[c.player_idx]) {
            close_open_barrel_for_conn(s, c, w, pmgr);
            force_close_invalid_container(c, pmgr, drop_store);
            return;
        }
    }
    // Mode 5: QUICK_CRAFT drag-painting (left-drag even split, right-drag 1 per slot, middle-drag creative)
    if mode == CLICK_MODE_QUICK_CRAFT {
        c.state_id = jvak_next_state_id(c.state_id);
        handle_quick_craft_drag(c, win_id, slot, button, w, pmgr, drop_store, containers);
        return;
    }
    if c.drag_active {
        c.drag_active = false;
        c.drag_slots.clear();
    }
    // Drop cursor outside window (slot == -999)
    if slot == CONTAINER_SLOT_OUTSIDE && mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) && !item::is_empty(c.cursor) {
        c.state_id = jvak_next_state_id(c.state_id);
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
    c.state_id = jvak_next_state_id(c.state_id);
    let has_open_win = win_id != 0 && c.open_window_id > 0 && win_id == c.open_window_id && c.open_dim == pmgr.players[c.player_idx].dim;
    let is_table = has_open_win && c.open_window_type == MENU_TYPE_CRAFTING;
    let is_chest = has_open_win && (c.open_window_type == MENU_TYPE_GENERIC_9X3 || c.open_window_type == MENU_TYPE_SHULKER_BOX);
    let is_furnace = has_open_win && (c.open_window_type == MENU_TYPE_FURNACE || c.open_window_type == MENU_TYPE_BLAST_FURNACE || c.open_window_type == MENU_TYPE_SMOKER);
    let is_enchant = has_open_win && c.open_window_type == MENU_TYPE_ENCHANTMENT;
    let is_brewing = has_open_win && c.open_window_type == MENU_TYPE_BREWING_STAND;
    let is_hopper = has_open_win && c.open_window_type == MENU_TYPE_HOPPER;
    let is_dispenser = has_open_win && c.open_window_type == MENU_TYPE_GENERIC_3X3;
    let is_crafter = has_open_win && c.open_window_type == MENU_TYPE_CRAFTER_3X3;
    let is_ws_temp = has_open_win && (c.open_window_type == MENU_TYPE_ANVIL
        || c.open_window_type == MENU_TYPE_GRINDSTONE
        || c.open_window_type == MENU_TYPE_SMITHING
        || c.open_window_type == MENU_TYPE_STONECUTTER
        || c.open_window_type == MENU_TYPE_LOOM
        || c.open_window_type == MENU_TYPE_CARTOGRAPHY_TABLE
        || c.open_window_type == MENU_TYPE_BEACON);
    let is_player_win = win_id == 0 && c.open_window_id == 0;
    if is_chest {
        handle_chest_container_click(c, win_id, slot, button, mode, pmgr, drop_store, containers);
    } else if is_furnace {
        handle_furnace_container_click(c, win_id, slot, button, mode, w, pmgr, drop_store, containers);
    } else if is_enchant {
        handle_enchant_container_click(c, win_id, slot, button, mode, w, pmgr);
    } else if is_brewing {
        handle_brewing_stand_container_click(s, c, win_id, slot, button, mode, w, pmgr, drop_store);
    } else if is_hopper {
        handle_hopper_container_click(c, win_id, slot, button, mode, pmgr, drop_store, containers);
    } else if is_dispenser {
        handle_dispenser_container_click(c, win_id, slot, button, mode, w, pmgr, drop_store, containers);
    } else if is_crafter {
        handle_crafter_container_click(c, win_id, slot, button, mode, pmgr, drop_store);
    } else if is_ws_temp {
        handle_workstation_menu_click(c, win_id, slot, button, mode, w, pmgr, drop_store);
    } else if is_player_win || is_table {
        handle_player_or_crafting_click(s, c, win_id, slot, button, mode, is_player_win, is_table, pmgr, drop_store);
    } else if has_open_win {
        // Fallback resync on any remaining menu type so client slots/cursor never desync.
        var rpkt: u8[>..] = [];
        encode_workstation_container_content(rpkt, win_id, c.state_id, c.open_window_type, pmgr.players[c.player_idx], c.cursor);
        java_packets::encode_set_cursor_item(rpkt, c.cursor);
        send_conn(c, rpkt);
    }
}
