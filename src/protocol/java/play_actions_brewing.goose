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

const JVAB_CLICK_MODE_CLONE:  i32 = 3;
const JVAB_SLOT_INV_START:    i16 = 5;
const JVAB_SLOT_HOTBAR_START: i16 = 32;
const JVAB_SLOT_MAX:          i16 = 40;

var g_java_brewing_stands: JavaBrewingStandState[>..] = [];

fn ensure_java_brewing_stand_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_java_brewing_stands.len {
        let d = g_java_brewing_stands[i].data;
        if d.active && g_java_brewing_stands[i].dim == dim && d.x == x && d.y == y && d.z == z {
            return i;
        }
    }
    for i in g_java_brewing_stands.len {
        if !g_java_brewing_stands[i].data.active {
            g_java_brewing_stands[i] = JavaBrewingStandState {
                dim:  dim,
                data: container::BrewingStandData { x: x, y: y, z: z, active: true, dim: dim },
            };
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

fn jvab_stack_eq(a: item::ItemStack, b: item::ItemStack) -> bool {
    return a.item_id == b.item_id && a.count == b.count && a.durability == b.durability && a.potion_id == b.potion_id;
}

fn jvab_is_swap_button(button: i8) -> bool {
    return (button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND;
}

fn jvab_try_clone_to_cursor(gamemode: i32, cursor: item::ItemStack&, slot_st: item::ItemStack) -> bool {
    if gamemode != GM_CREATIVE || !item::is_empty(cursor) || item::is_empty(slot_st) {
        return false;
    }
    let max_st = item::props(slot_st.item_id).max_stack;
    if max_st == 0 { return false; }
    cursor = jslots_with_count(slot_st, max_st);
    return true;
}

fn jvab_throw_slot(
    slot_st:    item::ItemStack&,
    drop_store: drops::Store&,
    dim:        i32,
    x:          f64,
    y:          f64,
    z:          f64,
    pitch:      f64,
    yaw:        f64,
    button:     i8,
) -> bool {
    if (button != 0 && button != 1) || item::is_empty(slot_st) { return false; }
    let dcnt: u8 = if button == 1 || slot_st.count <= 1 { slot_st.count } else { 1 };
    let dstack = jslots_with_count(slot_st, dcnt);
    let _ = drops::spawn_from_player_dim(drop_store, dim, x, y + 1.32, z, pitch, yaw, dstack);
    if dcnt >= slot_st.count {
        slot_st = item::empty_stack();
    } else {
        slot_st.count -= dcnt;
    }
    return true;
}

fn jvab_double_click_brewing_slots(c: JavaConn&, bs: JavaBrewingStandState&) -> bool {
    if item::is_empty(c.cursor) { return false; }
    let max_st = item::props(c.cursor.item_id).max_stack as i32;
    if c.cursor.count >= max_st { return false; }
    var bottle_changed = false;
    for pass in 2 {
        for bi in BREWING_BOTTLE_COUNT {
            if c.cursor.count >= max_st { return bottle_changed; }
            let st = bs.bottle_items[bi];
            if item::is_empty(st) || !jslots_can_stack(st, c.cursor) { continue; }
            if pass == 0 && st.count >= max_st { continue; }
            if merge_into_slot(c.cursor, bs.bottle_items[bi]) {
                bottle_changed = true;
            }
        }
        if c.cursor.count < max_st {
            let ing = bs.data.ingredient;
            if !item::is_empty(ing) && jslots_can_stack(ing, c.cursor) && (pass != 0 || ing.count < max_st) {
                let _ = merge_into_slot(c.cursor, bs.data.ingredient);
            }
        }
        if c.cursor.count < max_st {
            let fuel = bs.data.fuel;
            if !item::is_empty(fuel) && jslots_can_stack(fuel, c.cursor) && (pass != 0 || fuel.count < max_st) {
                let _ = merge_into_slot(c.cursor, bs.data.fuel);
            }
        }
    }
    return bottle_changed;
}

fn jvab_sync_brewing_top_slots(c: JavaConn&, win_id: i32, bs: JavaBrewingStandState&) {
    var spkt: u8[>..] = [];
    for bi in BREWING_BOTTLE_COUNT {
        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, bi as i16, bs.bottle_items[bi]);
    }
    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, BREWING_SLOT_INGREDIENT, bs.data.ingredient);
    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, BREWING_SLOT_FUEL, bs.data.fuel);
    send_conn(c, spkt);
}

fn jvab_sync_slot_and_cursor(c: JavaConn&, win_id: i32, slot: i16, st: item::ItemStack) {
    var spkt: u8[>..] = [];
    java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, st);
    java_packets::encode_set_cursor_item(spkt, c.cursor);
    send_conn(c, spkt);
}

fn jvab_handle_input_slot_click(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    slot_st:    item::ItemStack&,
    is_fuel:    bool,
) {
    if mode == CLICK_MODE_QUICK_MOVE {
        if button == 0 || button == 1 {
            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], slot_st);
        }
        var spkt: u8[>..] = [];
        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, slot_st);
        send_conn(c, spkt);
        sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
    } else if mode == CLICK_MODE_THROW {
        if item::is_empty(c.cursor) {
            let p .= pmgr.players[c.player_idx];
            let _ = jvab_throw_slot(slot_st, drop_store, p.dim, p.x, p.y, p.z, p.pitch, p.yaw, button);
        }
        jvab_sync_slot_and_cursor(c, win_id, slot, slot_st);
    } else if mode == CLICK_MODE_SWAP && jvab_is_swap_button(button) {
        let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
        let incoming = pmgr.players[c.player_idx].inventory[hidx];
        let allowed = item::is_empty(incoming) || (if is_fuel { is_brewing_fuel_item(incoming.item_id) } else { is_brewing_ingredient_item(incoming.item_id) });
        if allowed {
            let tmp = slot_st;
            slot_st = incoming;
            pmgr.players[c.player_idx].inventory[hidx] = tmp;
        }
        var spkt: u8[>..] = [];
        java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, slot_st);
        send_conn(c, spkt);
        sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
    } else if mode == JVAB_CLICK_MODE_CLONE {
        if button == 2 {
            let _ = jvab_try_clone_to_cursor(pmgr.players[c.player_idx].gamemode, c.cursor, slot_st);
        }
        jvab_sync_slot_and_cursor(c, win_id, slot, slot_st);
    } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
        let allowed = item::is_empty(c.cursor) || (if is_fuel { is_brewing_fuel_item(c.cursor.item_id) } else { is_brewing_ingredient_item(c.cursor.item_id) });
        if allowed {
            apply_slot_click(slot_st, c.cursor, button);
        }
        jvab_sync_slot_and_cursor(c, win_id, slot, slot_st);
    } else {
        jvab_sync_slot_and_cursor(c, win_id, slot, slot_st);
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
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 || slot > JVAB_SLOT_MAX { return; }
    let sel_slot = pmgr.players[c.player_idx].selected_slot;
    let sel_valid = sel_slot < player::HOTBAR_SIZE;
    let sel_before = if sel_valid { pmgr.players[c.player_idx].inventory[sel_slot] } else { item::empty_stack() };
    let offhand_before = pmgr.players[c.player_idx].inventory[player::SLOT_OFFHAND_LEGACY];
    let bidx = ensure_java_brewing_stand_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if mode == CLICK_MODE_PICKUP_ALL {
        if button == 0 && !item::is_empty(c.cursor) {
            let bottle_changed = jvab_double_click_brewing_slots(c, g_java_brewing_stands[bidx]);
            apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
            if bottle_changed {
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
            }
        }
        if (sel_valid && !jvab_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]))
            || !jvab_stack_eq(offhand_before, pmgr.players[c.player_idx].inventory[player::SLOT_OFFHAND_LEGACY])
        {
            broadcast_player_equipment(s, pmgr, c);
        }
        jvab_sync_brewing_top_slots(c, win_id, g_java_brewing_stands[bidx]);
        sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
        return;
    }
    if slot >= 0 && slot < BREWING_BOTTLE_COUNT {
        let bi: i64 = slot;
        if mode == CLICK_MODE_QUICK_MOVE {
            if button == 0 || button == 1 {
                let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], g_java_brewing_stands[bidx].bottle_items[bi]);
                sync_brewing_stand_block_state(s, w, pmgr, bidx);
            }
            var spkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(spkt, win_id, c.state_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
            send_conn(c, spkt);
            sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            if item::is_empty(c.cursor) {
                let p .= pmgr.players[c.player_idx];
                if jvab_throw_slot(g_java_brewing_stands[bidx].bottle_items[bi], drop_store, p.dim, p.x, p.y, p.z, p.pitch, p.yaw, button) {
                    sync_brewing_stand_block_state(s, w, pmgr, bidx);
                }
            }
            jvab_sync_slot_and_cursor(c, win_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
        } else if mode == CLICK_MODE_SWAP && jvab_is_swap_button(button) {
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
            sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
        } else if mode == JVAB_CLICK_MODE_CLONE {
            if button == 2 {
                let _ = jvab_try_clone_to_cursor(pmgr.players[c.player_idx].gamemode, c.cursor, g_java_brewing_stands[bidx].bottle_items[bi]);
            }
            jvab_sync_slot_and_cursor(c, win_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
        } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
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
            jvab_sync_slot_and_cursor(c, win_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
        } else {
            jvab_sync_slot_and_cursor(c, win_id, slot, g_java_brewing_stands[bidx].bottle_items[bi]);
        }
    } else if slot == BREWING_SLOT_INGREDIENT {
        jvab_handle_input_slot_click(c, win_id, slot, button, mode, pmgr, drop_store, g_java_brewing_stands[bidx].data.ingredient, false);
    } else if slot == BREWING_SLOT_FUEL {
        jvab_handle_input_slot_click(c, win_id, slot, button, mode, pmgr, drop_store, g_java_brewing_stands[bidx].data.fuel, true);
    } else if slot >= JVAB_SLOT_INV_START && slot <= JVAB_SLOT_MAX {
        let inv_idx: i64 = if slot >= JVAB_SLOT_HOTBAR_START { slot - JVAB_SLOT_HOTBAR_START } else { slot + 4 };
        if mode == CLICK_MODE_QUICK_MOVE {
            if button == 0 || button == 1 {
                let st = pmgr.players[c.player_idx].inventory[inv_idx];
                if !item::is_empty(st) {
                    var moved = false;
                    var bottle_changed = false;
                    if is_brewing_fuel_item(st.item_id) {
                        if merge_into_slot(g_java_brewing_stands[bidx].data.fuel, pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(g_java_brewing_stands[bidx].data.fuel, pmgr.players[c.player_idx].inventory[inv_idx])
                        {
                            moved = true;
                        }
                    }
                    if !moved && is_brewing_ingredient_item(st.item_id) {
                        if merge_into_slot(g_java_brewing_stands[bidx].data.ingredient, pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(g_java_brewing_stands[bidx].data.ingredient, pmgr.players[c.player_idx].inventory[inv_idx])
                        {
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
                }
            }
            jvab_sync_brewing_top_slots(c, win_id, g_java_brewing_stands[bidx]);
            sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            if item::is_empty(c.cursor) {
                let pdim = pmgr.players[c.player_idx].dim;
                let px = pmgr.players[c.player_idx].x;
                let py = pmgr.players[c.player_idx].y;
                let pz = pmgr.players[c.player_idx].z;
                let ppitch = pmgr.players[c.player_idx].pitch;
                let pyaw = pmgr.players[c.player_idx].yaw;
                let _ = jvab_throw_slot(pmgr.players[c.player_idx].inventory[inv_idx], drop_store, pdim, px, py, pz, ppitch, pyaw, button);
            }
            jvab_sync_slot_and_cursor(c, win_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
        } else if mode == CLICK_MODE_SWAP && jvab_is_swap_button(button) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            if inv_idx != hidx {
                let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[hidx];
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
            }
            sync_open_window_player_inv(c, win_id, JVAB_SLOT_INV_START, JVAB_SLOT_HOTBAR_START, pmgr.players[c.player_idx]);
        } else if mode == JVAB_CLICK_MODE_CLONE {
            if button == 2 {
                let _ = jvab_try_clone_to_cursor(pmgr.players[c.player_idx].gamemode, c.cursor, pmgr.players[c.player_idx].inventory[inv_idx]);
            }
            jvab_sync_slot_and_cursor(c, win_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
        } else if mode == CLICK_MODE_PICKUP && (button == 0 || button == 1) {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            jvab_sync_slot_and_cursor(c, win_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
        } else {
            jvab_sync_slot_and_cursor(c, win_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
        }
    }
    if (sel_valid && !jvab_stack_eq(sel_before, pmgr.players[c.player_idx].inventory[sel_slot]))
        || !jvab_stack_eq(offhand_before, pmgr.players[c.player_idx].inventory[player::SLOT_OFFHAND_LEGACY])
    {
        broadcast_player_equipment(s, pmgr, c);
    }
}
