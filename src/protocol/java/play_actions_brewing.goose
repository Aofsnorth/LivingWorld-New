// Java Edition Play-state Brewing Stand slot state, block-state sync, and click handler.
namespace java_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_slots;

// Per-block Brewing Stand slot state backing Java 26.3 ContainerClick mutations
// and has_bottle_0/1/2 block-state synchronization via container::brewing_bottle_mask.
struct JavaBrewingStandState {
    dim:          i32                         = 0,
    data:         container::BrewingStandData = container::BrewingStandData {},
    bottle_items: item::ItemStack[3]          = [item::ItemStack {}; 3],
}

var g_java_brewing_stands: JavaBrewingStandState[>..] = [];

fn ensure_java_brewing_stand_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_java_brewing_stands.len {
        let d = g_java_brewing_stands[i].data;
        if d.active && g_java_brewing_stands[i].dim == dim && d.x == x && d.y == y && d.z == z {
            return i;
        }
    }
    let idx = g_java_brewing_stands.len;
    g_java_brewing_stands.push(JavaBrewingStandState {
        dim:  dim,
        data: container::BrewingStandData { x: x, y: y, z: z, active: true, dim: dim },
    });
    return idx;
}

fn ensure_java_brewing_stand(x: i32, y: i32, z: i32) -> i64 {
    return ensure_java_brewing_stand_dim(world::DIM_OVERWORLD, x, y, z);
}

// Recompute brewing stand has_bottle_0/1/2 block state from container::brewing_bottle_mask
// and broadcast BlockUpdate if the block state changed.
fn sync_brewing_stand_block_state(s: Server&, w: world::World&, pmgr: player::Manager&, bidx: i64) {
    if bidx < 0 || bidx >= g_java_brewing_stands.len { return; }
    for bi in BREWING_BOTTLE_COUNT {
        g_java_brewing_stands[bidx].data.bottles[bi] = potion_slot_from_item(g_java_brewing_stands[bidx].bottle_items[bi]);
    }
    let mask = container::brewing_bottle_mask(g_java_brewing_stands[bidx].data);
    let target = brewing_stand_state_for_mask(mask);
    if target < 0 { return; }
    let bdim = g_java_brewing_stands[bidx].dim;
    let bx = g_java_brewing_stands[bidx].data.x;
    let by = g_java_brewing_stands[bidx].data.y;
    let bz = g_java_brewing_stands[bidx].data.z;
    let cur = world::get_block_dim(w, bdim, bx, by, bz);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:brewing_stand" { return; }
    let next_st = target as u16;
    if cur != next_st {
        world::set_block_dim(w, bdim, bx, by, bz, next_st);
        broadcast_block_update_dim(s, pmgr, bdim, bx, by, bz, next_st);
    }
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
    let bidx = ensure_java_brewing_stand_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        return;
    }
    if slot >= 0 && slot < BREWING_BOTTLE_COUNT {
        let bi = slot as i64;
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], g_java_brewing_stands[bidx].bottle_items[bi]);
            sync_brewing_stand_block_state(s, w, pmgr, bidx);
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = g_java_brewing_stands[bidx].bottle_items[bi];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 || st.count <= 1 { st.count } else { 1 };
                let dstack = jslots_with_count(st, dcnt);
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if dcnt >= st.count {
                    g_java_brewing_stands[bidx].bottle_items[bi] = item::empty_stack();
                } else {
                    g_java_brewing_stands[bidx].bottle_items[bi].count -= dcnt;
                }
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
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
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else {
            if item::is_empty(c.cursor) {
                apply_slot_click(g_java_brewing_stands[bidx].bottle_items[bi], c.cursor, button);
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
            } else if is_brewing_bottle_item(c.cursor.item_id) && item::is_empty(g_java_brewing_stands[bidx].bottle_items[bi]) {
                g_java_brewing_stands[bidx].bottle_items[bi] = jslots_with_count(c.cursor, 1);
                if c.cursor.count <= 1 {
                    c.cursor = item::empty_stack();
                } else {
                    c.cursor.count--;
                }
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
            } else if is_brewing_bottle_item(c.cursor.item_id) && c.cursor.count == 1 && !item::is_empty(g_java_brewing_stands[bidx].bottle_items[bi]) {
                let tmp = g_java_brewing_stands[bidx].bottle_items[bi];
                g_java_brewing_stands[bidx].bottle_items[bi] = c.cursor;
                c.cursor = tmp;
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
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
                            g_java_brewing_stands[bidx].bottle_items[bi] = jslots_with_count(cur_st, 1);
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
                    sync_brewing_stand_block_state(s, w, pmgr, bidx);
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
