// Java Edition Play-state chest, furnace, and enchanting table container click handlers.
namespace java_proto;

import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.experience;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_enchant;
import protocol.java.play_actions_slots;

// Reusable non-aliasing per-packet scratch buffers (cleared before each reuse).
var g_jws_xp_pkt:        u8[>..] = [];
var g_jws_slot_pkt:      u8[>..] = [];
var g_jws_lapis_cached:  bool    = false;
var g_jws_lapis_item_id: u16     = 0;

fn jws_lapis_lazuli_id() -> u16 {
    if !g_jws_lapis_cached {
        g_jws_lapis_item_id = item::id_by_name("minecraft:lapis_lazuli");
        g_jws_lapis_cached = true;
    }
    return g_jws_lapis_item_id;
}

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
    g_jws_xp_pkt.clear();
    java_packets::encode_set_experience(g_jws_xp_pkt, xs.progress, xs.level, xs.total_xp);
    if xs.level > prev_level {
        java_packets::encode_sound(g_jws_xp_pkt, "minecraft:entity.player.levelup", SOUND_CAT_PLAYERS, p.x, p.y, p.z, 0.75, 1.0, 0);
    } else {
        java_packets::encode_sound(g_jws_xp_pkt, "minecraft:entity.experience_orb.pickup", SOUND_CAT_PLAYERS, p.x, p.y, p.z, 0.2, 1.0, 0);
    }
    send_conn(c, g_jws_xp_pkt);
}

fn handle_chest_container_click(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 { return; }
    if c.open_is_ender_chest {
        if mode == CLICK_MODE_PICKUP_ALL {
            if !item::is_empty(c.cursor) {
                let max_st = item::props(c.cursor.item_id).max_stack as i32;
                for pass in 2 {
                    for ci in CHEST_SLOT_COUNT {
                        if c.cursor.count >= max_st { break; }
                        let st = pmgr.players[c.player_idx].ender_chest[ci];
                        if item::is_empty(st) || st.item_id != c.cursor.item_id { continue; }
                        if pass == 0 && st.count >= max_st { continue; }
                        let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].ender_chest[ci]);
                    }
                }
                apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
                g_jws_slot_pkt.clear();
                for ci in CHEST_SLOT_COUNT {
                    java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, ci as i16, pmgr.players[c.player_idx].ender_chest[ci]);
                }
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            }
            return;
        }
        if slot < CHEST_SLOT_COUNT {
            if mode == CLICK_MODE_QUICK_MOVE {
                var esrc = pmgr.players[c.player_idx].ender_chest[slot];
                let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], esrc);
                pmgr.players[c.player_idx].ender_chest[slot] = esrc;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].ender_chest[slot]);
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
                let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
                let tmp = pmgr.players[c.player_idx].ender_chest[slot];
                pmgr.players[c.player_idx].ender_chest[slot] = pmgr.players[c.player_idx].inventory[hidx];
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].ender_chest[slot]);
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            } else if mode == CLICK_MODE_THROW {
                let st = pmgr.players[c.player_idx].ender_chest[slot];
                if !item::is_empty(st) {
                    let dcnt: u8 = if button == 1 { st.count } else { 1 };
                    let dstack = jslots_with_count(st, dcnt);
                    let p .= pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                    if dcnt >= st.count {
                        pmgr.players[c.player_idx].ender_chest[slot] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].ender_chest[slot].count -= dcnt;
                    }
                    g_jws_slot_pkt.clear();
                    java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].ender_chest[slot]);
                    send_conn(c, g_jws_slot_pkt);
                }
            } else {
                apply_slot_click(pmgr.players[c.player_idx].ender_chest[slot], c.cursor, button);
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].ender_chest[slot]);
                java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
                send_conn(c, g_jws_slot_pkt);
            }
            return;
        } else if slot >= 27 && slot <= 62 && mode == CLICK_MODE_QUICK_MOVE {
            let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
            var psrc = pmgr.players[c.player_idx].inventory[inv_idx];
            for ci in CHEST_SLOT_COUNT {
                if item::is_empty(psrc) { break; }
                let _ = merge_into_slot(pmgr.players[c.player_idx].ender_chest[ci], psrc);
            }
            for ci in CHEST_SLOT_COUNT {
                if item::is_empty(psrc) { break; }
                let _ = place_into_empty_slot(pmgr.players[c.player_idx].ender_chest[ci], psrc);
            }
            pmgr.players[c.player_idx].inventory[inv_idx] = psrc;
            g_jws_slot_pkt.clear();
            for ci in CHEST_SLOT_COUNT {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, ci as i16, pmgr.players[c.player_idx].ender_chest[ci]);
            }
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
            sync_hotbar(c, pmgr.players[c.player_idx]);
            return;
        }
    }
    let cidx: i64 = if c.open_is_ender_chest { -1 } else { container::ensure_chest_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz) };
    if !c.open_is_ender_chest && (cidx < 0 || cidx >= containers.chests.len) { return; }
    if mode == CLICK_MODE_PICKUP_ALL {
        if cidx < 0 || cidx >= containers.chests.len { return; }
        // Double-click PICKUP_ALL: gather from chest slots then player inventory
        if !item::is_empty(c.cursor) {
            let max_st = item::props(c.cursor.item_id).max_stack as i32;
            for pass in 2 {
                for ci in CHEST_SLOT_COUNT {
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
            g_jws_slot_pkt.clear();
            for ci in CHEST_SLOT_COUNT {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, ci as i16, containers.chests[cidx].slots[ci]);
            }
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
        }
        return;
    }
    if slot < CHEST_SLOT_COUNT {
        if cidx < 0 || cidx >= containers.chests.len { return; }
        if mode == CLICK_MODE_QUICK_MOVE {
            // Shift-click: move chest slot -> player hotbar reversed (62..54) then main reversed (53..27)
            if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.chests[cidx].slots[slot]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = containers.chests[cidx].slots[slot];
            containers.chests[cidx].slots[slot] = pmgr.players[c.player_idx].inventory[hidx];
            pmgr.players[c.player_idx].inventory[hidx] = tmp;
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = containers.chests[cidx].slots[slot];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let dstack = jslots_with_count(st, dcnt);
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if dcnt >= st.count {
                    containers.chests[cidx].slots[slot] = item::empty_stack();
                } else {
                    containers.chests[cidx].slots[slot].count -= dcnt;
                }
                containers.dirty = true;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                send_conn(c, g_jws_slot_pkt);
            }
        } else {
            apply_slot_click(containers.chests[cidx].slots[slot], c.cursor, button);
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
            if g_java_pending_chest_slots.len < 32 {
                g_java_pending_chest_slots.push(JavaContainerSlotRelay {
                    bx:    c.open_bx,
                    by:    c.open_by,
                    bz:    c.open_bz,
                    slot:  slot,
                    stack: containers.chests[cidx].slots[slot],
                    dim:   c.open_dim,
                });
            }
        }
    } else if slot >= 27 && slot <= 62 {
        let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
        if mode == CLICK_MODE_QUICK_MOVE {
            if cidx < 0 || cidx >= containers.chests.len { return; }
            // Shift-click: move player inventory -> chest (stack matching first, then empty 0..26)
            if quick_move_to_chest(containers.chests[cidx], pmgr.players[c.player_idx].inventory[inv_idx]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            for ci in CHEST_SLOT_COUNT {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, ci as i16, containers.chests[cidx].slots[ci]);
            }
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
            sync_hotbar(c, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[hidx];
            pmgr.players[c.player_idx].inventory[hidx] = tmp;
            sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let dstack = jslots_with_count(st, dcnt);
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if dcnt >= st.count {
                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                } else {
                    pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                }
                sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
            }
        } else {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    }
}

fn handle_furnace_container_click(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 { return; }
    let fidx = container::ensure_furnace_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if fidx < 0 || fidx >= containers.furnaces.len { return; }
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
        return;
    }
    if slot == 0 {
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], containers.furnaces[fidx].input) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
        } else {
            apply_slot_click(containers.furnaces[fidx].input, c.cursor, button);
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot == 1 {
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], containers.furnaces[fidx].fuel) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
        } else {
            var changed = false;
            if item::is_empty(c.cursor) {
                apply_slot_click(containers.furnaces[fidx].fuel, c.cursor, button);
                changed = true;
            } else if item::props(c.cursor.item_id).name == "minecraft:bucket" {
                // Vanilla FurnaceFuelSlot allows a single empty bucket (for wet sponge drying).
                if item::is_empty(containers.furnaces[fidx].fuel) {
                    containers.furnaces[fidx].fuel = jslots_with_count(c.cursor, 1);
                    if c.cursor.count <= 1 {
                        c.cursor = item::empty_stack();
                    } else {
                        c.cursor.count--;
                    }
                    changed = true;
                } else if c.cursor.count == 1 && containers.furnaces[fidx].fuel.item_id != c.cursor.item_id {
                    let tmp = containers.furnaces[fidx].fuel;
                    containers.furnaces[fidx].fuel = c.cursor;
                    c.cursor = tmp;
                    changed = true;
                }
            } else if container::fuel_burn_ticks(c.cursor.item_id) > 0 {
                apply_slot_click(containers.furnaces[fidx].fuel, c.cursor, button);
                changed = true;
            }
            if changed {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot == 2 {
        // Furnace output is take-only (supports shift-click, hotbar swap, drop key, and cursor take/merge)
        let out_st = containers.furnaces[fidx].output;
        if !item::is_empty(out_st) {
            if mode == CLICK_MODE_QUICK_MOVE {
                if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.furnaces[fidx].output) {
                    containers.dirty = true;
                    g_jws_slot_pkt.clear();
                    java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 2, containers.furnaces[fidx].output);
                    send_conn(c, g_jws_slot_pkt);
                    sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
                    award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                }
            } else if mode == CLICK_MODE_THROW {
                let drop_cnt: u8 = if button == 1 || out_st.count <= 1 { out_st.count } else { 1 };
                let dstack = jslots_with_count(out_st, drop_cnt);
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
                if drop_cnt >= out_st.count {
                    containers.furnaces[fidx].output = item::empty_stack();
                } else {
                    containers.furnaces[fidx].output.count -= drop_cnt;
                }
                containers.dirty = true;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 2, containers.furnaces[fidx].output);
                send_conn(c, g_jws_slot_pkt);
                award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
            } else if mode == CLICK_MODE_SWAP && button >= 0 && button < player::HOTBAR_SIZE {
                let hidx = button as i64;
                if item::is_empty(pmgr.players[c.player_idx].inventory[hidx]) {
                    pmgr.players[c.player_idx].inventory[hidx] = out_st;
                    containers.furnaces[fidx].output = item::empty_stack();
                    containers.dirty = true;
                    g_jws_slot_pkt.clear();
                    java_packets::encode_set_container_slot(g_jws_slot_pkt, win_id, c.state_id, 2, item::ITEM_AIR, 0);
                    send_conn(c, g_jws_slot_pkt);
                    sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
                    award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                }
            } else if item::is_empty(c.cursor) {
                c.cursor = out_st;
                containers.furnaces[fidx].output = item::empty_stack();
                containers.dirty = true;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot(g_jws_slot_pkt, win_id, c.state_id, 2, item::ITEM_AIR, 0);
                java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
                send_conn(c, g_jws_slot_pkt);
                award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
            } else if c.cursor.item_id == out_st.item_id {
                let max_st = item::props(out_st.item_id).max_stack;
                if c.cursor.count + out_st.count <= max_st {
                    c.cursor.count += out_st.count;
                    containers.furnaces[fidx].output = item::empty_stack();
                    containers.dirty = true;
                    g_jws_slot_pkt.clear();
                    java_packets::encode_set_container_slot(g_jws_slot_pkt, win_id, c.state_id, 2, item::ITEM_AIR, 0);
                    java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
                    send_conn(c, g_jws_slot_pkt);
                    award_java_furnace_xp(c, pmgr.players[c.player_idx], containers, fidx, w);
                }
            }
        }
    } else if slot >= 3 && slot <= 38 {
        let inv_idx: i64 = if slot >= 30 { slot - 30 } else { slot + 6 };
        if mode == CLICK_MODE_QUICK_MOVE {
            // Vanilla furnace quick-move: smeltable -> input (0), else fuel -> fuel (1), else main <-> hotbar
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                var moved = false;
                if container::smelt_result_for_kind(st.item_id, containers.furnaces[fidx].kind) != item::ITEM_AIR {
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
                    if inv_idx < player::HOTBAR_SIZE {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                    } else {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                    }
                }
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 0, containers.furnaces[fidx].input);
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 1, containers.furnaces[fidx].fuel);
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, 3, 30, pmgr.players[c.player_idx]);
            }
        } else {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    }
}

fn handle_enchant_container_click(
    c:      JavaConn&,
    win_id: i32,
    slot:   i16,
    button: i8,
    mode:   i32,
    w:      world::World&,
    pmgr:   player::Manager&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 { return; }
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
        return;
    }
    if slot == 0 || slot == 1 {
        let eidx: i64 = slot;
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], c.enchant_slots[eidx]);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, c.enchant_slots[eidx]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
        } else {
            if slot == 0 {
                // Vanilla EnchantmentMenu item slot enforces max stack size 1.
                if item::is_empty(c.cursor) {
                    apply_slot_click(c.enchant_slots[0], c.cursor, button);
                } else if item::is_empty(c.enchant_slots[0]) {
                    c.enchant_slots[0] = jslots_with_count(c.cursor, 1);
                    if c.cursor.count <= 1 {
                        c.cursor = item::empty_stack();
                    } else {
                        c.cursor.count--;
                    }
                } else if c.cursor.count == 1 {
                    let tmp = c.enchant_slots[0];
                    c.enchant_slots[0] = c.cursor;
                    c.cursor = tmp;
                }
            } else {
                // Vanilla EnchantmentMenu lapis slot accepts only minecraft:lapis_lazuli.
                let lapis_id = jws_lapis_lazuli_id();
                if item::is_empty(c.cursor) || (lapis_id != item::ITEM_AIR && c.cursor.item_id == lapis_id) {
                    apply_slot_click(c.enchant_slots[1], c.cursor, button);
                }
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, c.enchant_slots[eidx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
        if slot == 0 {
            refresh_enchant_offers(c, w);
        }
    } else if slot >= 2 && slot <= 37 {
        let inv_idx: i64 = if slot >= 29 { slot - 29 } else { slot + 7 };
        if mode == CLICK_MODE_QUICK_MOVE {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                var moved = false;
                var touched_slot0 = false;
                if st.item_id == jws_lapis_lazuli_id() {
                    moved = merge_into_slot(c.enchant_slots[1], pmgr.players[c.player_idx].inventory[inv_idx])
                        || place_into_empty_slot(c.enchant_slots[1], pmgr.players[c.player_idx].inventory[inv_idx]);
                } else if item::is_empty(c.enchant_slots[0]) {
                    c.enchant_slots[0] = jslots_with_count(st, 1);
                    if st.count <= 1 {
                        pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[inv_idx].count--;
                    }
                    moved = true;
                    touched_slot0 = true;
                }
                if !moved {
                    if inv_idx < player::HOTBAR_SIZE {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                    } else {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                    }
                }
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 0, c.enchant_slots[0]);
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 1, c.enchant_slots[1]);
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, 2, 29, pmgr.players[c.player_idx]);
                if touched_slot0 {
                    refresh_enchant_offers(c, w);
                }
            }
        } else {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    }
}
