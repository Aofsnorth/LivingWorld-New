// Java Edition Play-state chest, furnace, and enchanting table container click handlers.
namespace java_proto;

import gameplay.blocks;
import gameplay.crafting;
import gameplay.enchant;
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

fn queue_java_chest_slot_relay(c: JavaConn&, slot: i16, st: item::ItemStack) {
    for i in g_java_pending_chest_slots.len {
        if g_java_pending_chest_slots[i].dim == c.open_dim
            && g_java_pending_chest_slots[i].bx == c.open_bx
            && g_java_pending_chest_slots[i].by == c.open_by
            && g_java_pending_chest_slots[i].bz == c.open_bz
            && g_java_pending_chest_slots[i].slot == slot {
            g_java_pending_chest_slots[i].stack = st;
            return;
        }
    }
    if g_java_pending_chest_slots.len < 32 {
        g_java_pending_chest_slots.push(JavaContainerSlotRelay {
            bx:    c.open_bx,
            by:    c.open_by,
            bz:    c.open_bz,
            slot:  slot,
            stack: st,
            dim:   c.open_dim,
        });
    }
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
                let rev = button == 1;
                let main_cnt: i64 = player::MAIN_INVENTORY_SIZE - player::HOTBAR_SIZE;
                for pass in 2 {
                    if !rev {
                        for ci in CHEST_SLOT_COUNT {
                            if c.cursor.count >= max_st { break; }
                            let st = pmgr.players[c.player_idx].ender_chest[ci];
                            if item::is_empty(st) || !jslots_can_stack(st, c.cursor) { continue; }
                            if pass == 0 && st.count >= max_st { continue; }
                            let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].ender_chest[ci]);
                        }
                        for off in player::MAIN_INVENTORY_SIZE {
                            if c.cursor.count >= max_st { break; }
                            let pi: i64 = if off < main_cnt { player::HOTBAR_SIZE + off } else { off - main_cnt };
                            let st = pmgr.players[c.player_idx].inventory[pi];
                            if item::is_empty(st) || !jslots_can_stack(st, c.cursor) { continue; }
                            if pass == 0 && st.count >= max_st { continue; }
                            let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].inventory[pi]);
                        }
                    } else {
                        var off: i64 = player::MAIN_INVENTORY_SIZE - 1;
                        while off >= 0 {
                            if c.cursor.count >= max_st { break; }
                            let pi: i64 = if off < main_cnt { player::HOTBAR_SIZE + off } else { off - main_cnt };
                            let st = pmgr.players[c.player_idx].inventory[pi];
                            if !item::is_empty(st) && jslots_can_stack(st, c.cursor) && !(pass == 0 && st.count >= max_st) {
                                let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].inventory[pi]);
                            }
                            off--;
                        }
                        var ci: i64 = CHEST_SLOT_COUNT - 1;
                        while ci >= 0 {
                            if c.cursor.count >= max_st { break; }
                            let st = pmgr.players[c.player_idx].ender_chest[ci];
                            if !item::is_empty(st) && jslots_can_stack(st, c.cursor) && !(pass == 0 && st.count >= max_st) {
                                let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].ender_chest[ci]);
                            }
                            ci--;
                        }
                    }
                }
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
    let cidx: i64 = if c.open_is_ender_chest { -1 } else { container::find_chest_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz) };
    if !c.open_is_ender_chest && (cidx < 0 || cidx >= containers.chests.len) { return; }
    let is_shulker = c.open_window_type == MENU_TYPE_SHULKER_BOX;
    if mode == CLICK_MODE_PICKUP_ALL {
        if cidx < 0 || cidx >= containers.chests.len { return; }
        // Double-click PICKUP_ALL: pass 0 (partial stacks) across full menu before pass 1 (full stacks);
        // button == 1 reverses scan order per Vanilla AbstractContainerMenu.doClick.
        if !item::is_empty(c.cursor) {
            let max_st = item::props(c.cursor.item_id).max_stack as i32;
            let rev = button == 1;
            let main_cnt: i64 = player::MAIN_INVENTORY_SIZE - player::HOTBAR_SIZE;
            for pass in 2 {
                if !rev {
                    for ci in CHEST_SLOT_COUNT {
                        if c.cursor.count >= max_st { break; }
                        let st = containers.chests[cidx].slots[ci];
                        if item::is_empty(st) || !jslots_can_stack(st, c.cursor) { continue; }
                        if pass == 0 && st.count >= max_st { continue; }
                        if merge_into_slot(c.cursor, containers.chests[cidx].slots[ci]) {
                            containers.dirty = true;
                            queue_java_chest_slot_relay(c, ci as i16, containers.chests[cidx].slots[ci]);
                        }
                    }
                    for off in player::MAIN_INVENTORY_SIZE {
                        if c.cursor.count >= max_st { break; }
                        let pi: i64 = if off < main_cnt { player::HOTBAR_SIZE + off } else { off - main_cnt };
                        let st = pmgr.players[c.player_idx].inventory[pi];
                        if item::is_empty(st) || !jslots_can_stack(st, c.cursor) { continue; }
                        if pass == 0 && st.count >= max_st { continue; }
                        let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].inventory[pi]);
                    }
                } else {
                    var off: i64 = player::MAIN_INVENTORY_SIZE - 1;
                    while off >= 0 {
                        if c.cursor.count >= max_st { break; }
                        let pi: i64 = if off < main_cnt { player::HOTBAR_SIZE + off } else { off - main_cnt };
                        let st = pmgr.players[c.player_idx].inventory[pi];
                        if !item::is_empty(st) && jslots_can_stack(st, c.cursor) && !(pass == 0 && st.count >= max_st) {
                            let _ = merge_into_slot(c.cursor, pmgr.players[c.player_idx].inventory[pi]);
                        }
                        off--;
                    }
                    var ci: i64 = CHEST_SLOT_COUNT - 1;
                    while ci >= 0 {
                        if c.cursor.count >= max_st { break; }
                        let st = containers.chests[cidx].slots[ci];
                        if !item::is_empty(st) && jslots_can_stack(st, c.cursor) && !(pass == 0 && st.count >= max_st) {
                            if merge_into_slot(c.cursor, containers.chests[cidx].slots[ci]) {
                                containers.dirty = true;
                                queue_java_chest_slot_relay(c, ci as i16, containers.chests[cidx].slots[ci]);
                            }
                        }
                        ci--;
                    }
                }
            }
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
                queue_java_chest_slot_relay(c, slot, containers.chests[cidx].slots[slot]);
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 27, 54, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let hidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let swap_src = pmgr.players[c.player_idx].inventory[hidx];
            if !(is_shulker && !item::is_empty(swap_src) && !container::shulker_can_insert(swap_src.item_id)) {
                let tmp = containers.chests[cidx].slots[slot];
                containers.chests[cidx].slots[slot] = swap_src;
                pmgr.players[c.player_idx].inventory[hidx] = tmp;
                containers.dirty = true;
                queue_java_chest_slot_relay(c, slot, containers.chests[cidx].slots[slot]);
            }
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
                queue_java_chest_slot_relay(c, slot, containers.chests[cidx].slots[slot]);
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
                send_conn(c, g_jws_slot_pkt);
            }
        } else {
            let shulker_reject = is_shulker && !item::is_empty(c.cursor) && !container::shulker_can_insert(c.cursor.item_id);
            if !shulker_reject {
                apply_slot_click(containers.chests[cidx].slots[slot], c.cursor, button);
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.chests[cidx].slots[slot]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
            if !shulker_reject {
                queue_java_chest_slot_relay(c, slot, containers.chests[cidx].slots[slot]);
            }
        }
    } else if slot >= 27 && slot <= 62 {
        let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
        if mode == CLICK_MODE_QUICK_MOVE {
            if cidx < 0 || cidx >= containers.chests.len { return; }
            let qsrc = pmgr.players[c.player_idx].inventory[inv_idx];
            let shulker_reject = is_shulker && !item::is_empty(qsrc) && !container::shulker_can_insert(qsrc.item_id);
            // Shift-click: move player inventory -> chest (stack matching first, then empty 0..26)
            var prev_counts: u8[27]  = [0; 27];
            var prev_ids:    u16[27] = [0; 27];
            for ci in CHEST_SLOT_COUNT {
                prev_counts[ci] = containers.chests[cidx].slots[ci].count;
                prev_ids[ci] = containers.chests[cidx].slots[ci].item_id;
            }
            if !shulker_reject && quick_move_to_chest(containers.chests[cidx], pmgr.players[c.player_idx].inventory[inv_idx]) {
                containers.dirty = true;
                for ci in CHEST_SLOT_COUNT {
                    let cur = containers.chests[cidx].slots[ci];
                    if cur.count != prev_counts[ci] || cur.item_id != prev_ids[ci] {
                        queue_java_chest_slot_relay(c, ci as i16, cur);
                    }
                }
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
    let fidx = container::find_furnace_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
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
                }
                if !moved {
                    let rem_st = pmgr.players[c.player_idx].inventory[inv_idx];
                    if !item::is_empty(rem_st) && container::fuel_burn_ticks(rem_st.item_id) > 0 {
                        if merge_into_slot(containers.furnaces[fidx].fuel, pmgr.players[c.player_idx].inventory[inv_idx])
                            || place_into_empty_slot(containers.furnaces[fidx].fuel, pmgr.players[c.player_idx].inventory[inv_idx]) {
                            containers.dirty = true;
                            moved = true;
                        }
                    } else if !item::is_empty(rem_st)
                        && item::props(rem_st.item_id).name == "minecraft:bucket"
                        && item::is_empty(containers.furnaces[fidx].fuel) {
                        containers.furnaces[fidx].fuel = jslots_with_count(rem_st, 1);
                        if rem_st.count <= 1 {
                            pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                        } else {
                            pmgr.players[c.player_idx].inventory[inv_idx].count--;
                        }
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

// Helper: merge then place `src` into a fixed-length container slot slice [0..slot_cnt).
fn quick_move_into_slice(dst: item::ItemStack[:], slot_cnt: i64, src: item::ItemStack&) -> bool {
    var moved = false;
    for i in slot_cnt {
        if item::is_empty(src) { break; }
        if merge_into_slot(dst[i], src) { moved = true; }
    }
    for i in slot_cnt {
        if item::is_empty(src) { break; }
        if place_into_empty_slot(dst[i], src) { moved = true; }
    }
    return moved;
}

// Handle Java 26.3 ContainerClick for Hopper (MENU_TYPE_HOPPER = 16: slots 0..4 + 5..31 main + 32..40 hotbar).
fn handle_hopper_container_click(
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
    let hidx = container::ensure_hopper_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if hidx < 0 || hidx >= containers.hoppers.len { return; }
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        return;
    }
    if slot < 5 {
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.hoppers[hidx].slots[slot]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.hoppers[hidx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = containers.hoppers[hidx].slots[slot];
            containers.hoppers[hidx].slots[slot] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.hoppers[hidx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = containers.hoppers[hidx].slots[slot];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    containers.hoppers[hidx].slots[slot] = item::empty_stack();
                } else {
                    containers.hoppers[hidx].slots[slot].count -= dcnt;
                }
                containers.dirty = true;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.hoppers[hidx].slots[slot]);
                send_conn(c, g_jws_slot_pkt);
            }
        } else {
            apply_slot_click(containers.hoppers[hidx].slots[slot], c.cursor, button);
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.hoppers[hidx].slots[slot]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot >= 5 && slot <= 40 {
        let inv_idx: i64 = if slot >= 32 { slot - 32 } else { slot + 4 };
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_into_slice(containers.hoppers[hidx].slots[..], 5, pmgr.players[c.player_idx].inventory[inv_idx]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            for hi in 5 {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, hi as i16, containers.hoppers[hidx].slots[hi]);
            }
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                } else {
                    pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                }
                sync_open_window_player_inv(c, win_id, 5, 32, pmgr.players[c.player_idx]);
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

// Handle Java 26.3 ContainerClick for Dispenser/Dropper (MENU_TYPE_GENERIC_3X3 = 6: slots 0..8 + 9..35 main + 36..44 hotbar).
fn handle_dispenser_container_click(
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
    let blk = world::get_block_dim(w, c.open_dim, c.open_bx, c.open_by, c.open_bz);
    var bname: u8[>..] = [];
    blocks::append_name(blk, bname);
    let is_dropper = bname == "minecraft:dropper";
    let didx = container::ensure_dispenser_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz, is_dropper);
    if didx < 0 || didx >= containers.dispensers.len { return; }
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        return;
    }
    if slot < 9 {
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], containers.dispensers[didx].slots[slot]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.dispensers[didx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = containers.dispensers[didx].slots[slot];
            containers.dispensers[didx].slots[slot] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.dispensers[didx].slots[slot]);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = containers.dispensers[didx].slots[slot];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    containers.dispensers[didx].slots[slot] = item::empty_stack();
                } else {
                    containers.dispensers[didx].slots[slot].count -= dcnt;
                }
                containers.dirty = true;
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.dispensers[didx].slots[slot]);
                send_conn(c, g_jws_slot_pkt);
            }
        } else {
            apply_slot_click(containers.dispensers[didx].slots[slot], c.cursor, button);
            containers.dirty = true;
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, containers.dispensers[didx].slots[slot]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot >= 9 && slot <= 44 {
        let inv_idx: i64 = if slot >= 36 { slot - 36 } else { slot };
        if mode == CLICK_MODE_QUICK_MOVE {
            if quick_move_into_slice(containers.dispensers[didx].slots[..], 9, pmgr.players[c.player_idx].inventory[inv_idx]) {
                containers.dirty = true;
            }
            g_jws_slot_pkt.clear();
            for di in 9 {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, di as i16, containers.dispensers[didx].slots[di]);
            }
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                } else {
                    pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                }
                sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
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

// Handle Java 26.3 ContainerClick for Crafter (MENU_TYPE_CRAFTER_3X3 = 7: slots 0..8 grid + 9..35 main + 36..44 hotbar + 45 non-interactive preview).
fn handle_crafter_container_click(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 { return; }
    let cridx = ensure_java_crafter_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        return;
    }
    if slot < 9 {
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], g_java_crafters[cridx].slots[slot]);
            let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, g_java_crafters[cridx].slots[slot]);
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = g_java_crafters[cridx].slots[slot];
            g_java_crafters[cridx].slots[slot] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, g_java_crafters[cridx].slots[slot]);
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = g_java_crafters[cridx].slots[slot];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    g_java_crafters[cridx].slots[slot] = item::empty_stack();
                } else {
                    g_java_crafters[cridx].slots[slot].count -= dcnt;
                }
                let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
                g_jws_slot_pkt.clear();
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, g_java_crafters[cridx].slots[slot]);
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
                send_conn(c, g_jws_slot_pkt);
            }
        } else {
            apply_slot_click(g_java_crafters[cridx].slots[slot], c.cursor, button);
            let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, g_java_crafters[cridx].slots[slot]);
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot >= 9 && slot <= 44 {
        let inv_idx: i64 = if slot >= 36 { slot - 36 } else { slot };
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_into_slice(g_java_crafters[cridx].slots[..], 9, pmgr.players[c.player_idx].inventory[inv_idx]);
            let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
            g_jws_slot_pkt.clear();
            for gi in 9 {
                java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, gi as i16, g_java_crafters[cridx].slots[gi]);
            }
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
            send_conn(c, g_jws_slot_pkt);
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                if dcnt >= st.count {
                    pmgr.players[c.player_idx].inventory[inv_idx] = item::empty_stack();
                } else {
                    pmgr.players[c.player_idx].inventory[inv_idx].count -= dcnt;
                }
                sync_open_window_player_inv(c, win_id, 9, 36, pmgr.players[c.player_idx]);
            }
        } else {
            apply_slot_click(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, button);
            g_jws_slot_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, pmgr.players[c.player_idx].inventory[inv_idx]);
            java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
            send_conn(c, g_jws_slot_pkt);
        }
    } else if slot == 45 {
        // Crafter slot 45 is non-interactive result preview; resync slot & cursor.
        let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
        g_jws_slot_pkt.clear();
        java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, 45, preview);
        java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
        send_conn(c, g_jws_slot_pkt);
    }
}

// Evaluate workstation engine output for Anvil, Grindstone, Smithing, and Stonecutter.
// Returns (output, level_cost, mat_consumed, xp_refund, ok).
fn eval_workstation_output(
    wt:          i32,
    ti:          i64,
    w:           world::World&,
    is_creative: bool,
) -> item::ItemStack, i32, i32, i32, bool {
    if wt == MENU_TYPE_ANVIL {
        let ares = container::anvil_process(
            g_jslots_ws_temp[ti].slots[0],
            enchant::EnchantSet {},
            0,
            g_jslots_ws_temp[ti].slots[1],
            enchant::EnchantSet {},
            0,
            false,
            is_creative,
        );
        if ares.ok && !ares.too_expensive {
            return ares.output, ares.level_cost, ares.material_consumed, 0, true;
        }
        return item::empty_stack(), ares.level_cost, 0, 0, false;
    }
    if wt == MENU_TYPE_GRINDSTONE {
        let gres = container::grindstone_process(
            g_jslots_ws_temp[ti].slots[0],
            enchant::EnchantSet {},
            g_jslots_ws_temp[ti].slots[1],
            enchant::EnchantSet {},
            w.rng_state,
        );
        if gres.ok {
            return gres.output, 0, 0, gres.xp_refund, true;
        }
        return item::empty_stack(), 0, 0, 0, false;
    }
    if wt == MENU_TYPE_SMITHING {
        let sres = container::smithing_process(
            g_jslots_ws_temp[ti].slots[0].item_id,
            g_jslots_ws_temp[ti].slots[1],
            g_jslots_ws_temp[ti].slots[2].item_id,
        );
        if sres.ok {
            return sres.output, 0, 1, 0, true;
        }
        return item::empty_stack(), 0, 0, 0, false;
    }
    if wt == MENU_TYPE_STONECUTTER {
        let scres = container::stonecutter_process(g_jslots_ws_temp[ti].slots[0], g_jslots_ws_temp[ti].selected_id);
        if scres.ok {
            return scres.output, 0, scres.input_consumed, 0, true;
        }
        return item::empty_stack(), 0, 0, 0, false;
    }
    return item::empty_stack(), 0, 0, 0, false;
}

fn consume_one_from_slot(st: item::ItemStack&, n: i32) {
    if item::is_empty(st) || n <= 0 { return; }
    if n >= st.count {
        st = item::empty_stack();
    } else {
        st.count -= n as u8;
    }
}

// Handle Java 26.3 ContainerClick for Anvil (8), Beacon (9), Grindstone (15), Loom (18),
// Smithing (21), Cartography Table (23), and Stonecutter (24).
fn handle_workstation_menu_click(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    mode:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len || slot < 0 { return; }
    let wt = c.open_window_type;
    let top_slots: i16 = if wt == MENU_TYPE_BEACON {
        1
    } else if wt == MENU_TYPE_STONECUTTER {
        2
    } else if wt == MENU_TYPE_SMITHING || wt == MENU_TYPE_LOOM {
        4
    } else {
        3
    };
    let has_result = wt != MENU_TYPE_BEACON;
    let input_cnt: i16 = if has_result { top_slots - 1 } else { 1 };
    let res_slot:  i16 = top_slots - 1;
    let ti = ensure_ws_temp_for_fd(c.fd);
    let is_creative = pmgr.players[c.player_idx].gamemode == GM_CREATIVE;

    if mode == CLICK_MODE_PICKUP_ALL {
        apply_double_click_player_inv(c, pmgr.players[c.player_idx]);
        sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
        return;
    }

    if has_result && slot == res_slot {
        let out_st, lvl_cost, mat_cnt, xp_ref, out_ok = eval_workstation_output(wt, ti, w, is_creative);
        let can_afford = is_creative || pmgr.players[c.player_idx].xp_state.level >= lvl_cost;
        if out_ok && can_afford && !item::is_empty(out_st) {
            var took = false;
            if mode == CLICK_MODE_QUICK_MOVE {
                if can_fit_all_in_player_inv(pmgr.players[c.player_idx], out_st) {
                    var rem_out = out_st;
                    let _ = quick_move_to_player_inv_hotbar_rev(pmgr.players[c.player_idx], rem_out);
                    took = true;
                }
            } else if item::is_empty(c.cursor) {
                c.cursor = out_st;
                took = true;
            } else if jslots_can_stack(c.cursor, out_st) {
                let max_st = item::props(out_st.item_id).max_stack as i32;
                if c.cursor.count + out_st.count <= max_st {
                    c.cursor.count += out_st.count;
                    took = true;
                }
            }
            if took {
                if wt == MENU_TYPE_ANVIL {
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[0], 1);
                    if !item::is_empty(g_jslots_ws_temp[ti].slots[1]) {
                        let r_use = if mat_cnt > 0 { mat_cnt } else { 1 };
                        consume_one_from_slot(g_jslots_ws_temp[ti].slots[1], r_use);
                    }
                    if !is_creative && lvl_cost > 0 {
                        pmgr.players[c.player_idx].xp_state = experience::add_levels(pmgr.players[c.player_idx].xp_state, -lvl_cost);
                        let xs = pmgr.players[c.player_idx].xp_state;
                        g_jws_xp_pkt.clear();
                        java_packets::encode_set_experience(g_jws_xp_pkt, xs.progress, xs.level, xs.total_xp);
                        send_conn(c, g_jws_xp_pkt);
                    }
                } else if wt == MENU_TYPE_GRINDSTONE {
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[0], 1);
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[1], 1);
                    if xp_ref > 0 {
                        pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, xp_ref);
                        let xs = pmgr.players[c.player_idx].xp_state;
                        g_jws_xp_pkt.clear();
                        java_packets::encode_set_experience(g_jws_xp_pkt, xs.progress, xs.level, xs.total_xp);
                        send_conn(c, g_jws_xp_pkt);
                    }
                } else if wt == MENU_TYPE_SMITHING {
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[0], 1);
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[1], 1);
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[2], 1);
                } else if wt == MENU_TYPE_STONECUTTER {
                    let s_use = if mat_cnt > 0 { mat_cnt } else { 1 };
                    consume_one_from_slot(g_jslots_ws_temp[ti].slots[0], s_use);
                }
            }
        }
        let next_out, next_cost, _, _, _ = eval_workstation_output(wt, ti, w, is_creative);
        g_jws_slot_pkt.clear();
        for si in input_cnt {
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, si, g_jslots_ws_temp[ti].slots[si]);
        }
        java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, res_slot, next_out);
        if wt == MENU_TYPE_ANVIL {
            java_packets::encode_set_container_data(g_jws_slot_pkt, win_id, 0, next_cost as i16);
        }
        java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
        send_conn(c, g_jws_slot_pkt);
        if mode == CLICK_MODE_QUICK_MOVE {
            sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
        }
        return;
    }

    if slot >= 0 && slot < input_cnt {
        if mode == CLICK_MODE_QUICK_MOVE {
            let _ = quick_move_to_player_inv_main_first(pmgr.players[c.player_idx], g_jslots_ws_temp[ti].slots[slot]);
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let src_st = pmgr.players[c.player_idx].inventory[pidx];
            if wt == MENU_TYPE_BEACON {
                if item::is_empty(src_st) || (src_st.count == 1 && container::is_beacon_payment_item(src_st.item_id)) {
                    let tmp = g_jslots_ws_temp[ti].slots[0];
                    g_jslots_ws_temp[ti].slots[0] = src_st;
                    pmgr.players[c.player_idx].inventory[pidx] = tmp;
                }
            } else {
                let tmp = g_jslots_ws_temp[ti].slots[slot];
                g_jslots_ws_temp[ti].slots[slot] = src_st;
                pmgr.players[c.player_idx].inventory[pidx] = tmp;
            }
        } else if mode == CLICK_MODE_THROW {
            let st = g_jslots_ws_temp[ti].slots[slot];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                consume_one_from_slot(g_jslots_ws_temp[ti].slots[slot], dcnt as i32);
            }
        } else if wt == MENU_TYPE_BEACON {
            // Beacon payment slot accepts at most 1 valid payment gem/ingot.
            if item::is_empty(c.cursor) {
                apply_slot_click(g_jslots_ws_temp[ti].slots[0], c.cursor, button);
            } else if container::is_beacon_payment_item(c.cursor.item_id) {
                if item::is_empty(g_jslots_ws_temp[ti].slots[0]) {
                    g_jslots_ws_temp[ti].slots[0] = jslots_with_count(c.cursor, 1);
                    consume_one_from_slot(c.cursor, 1);
                } else if c.cursor.count == 1 {
                    let tmp = g_jslots_ws_temp[ti].slots[0];
                    g_jslots_ws_temp[ti].slots[0] = c.cursor;
                    c.cursor = tmp;
                }
            }
        } else {
            apply_slot_click(g_jslots_ws_temp[ti].slots[slot], c.cursor, button);
        }
        g_jws_slot_pkt.clear();
        java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, slot, g_jslots_ws_temp[ti].slots[slot]);
        if has_result {
            let next_out, next_cost, _, _, _ = eval_workstation_output(wt, ti, w, is_creative);
            java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, res_slot, next_out);
            if wt == MENU_TYPE_ANVIL {
                java_packets::encode_set_container_data(g_jws_slot_pkt, win_id, 0, next_cost as i16);
            }
        }
        java_packets::encode_set_cursor_item(g_jws_slot_pkt, c.cursor);
        send_conn(c, g_jws_slot_pkt);
        if mode == CLICK_MODE_QUICK_MOVE || mode == CLICK_MODE_SWAP {
            sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
        }
    } else if slot >= top_slots && slot < top_slots + 36 {
        let rel = slot - top_slots;
        let inv_idx: i64 = if rel >= 27 { rel - 27 } else { rel + 9 };
        if mode == CLICK_MODE_QUICK_MOVE {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                var moved = false;
                if wt == MENU_TYPE_BEACON {
                    if item::is_empty(g_jslots_ws_temp[ti].slots[0]) && container::is_beacon_payment_item(st.item_id) {
                        g_jslots_ws_temp[ti].slots[0] = jslots_with_count(st, 1);
                        consume_one_from_slot(pmgr.players[c.player_idx].inventory[inv_idx], 1);
                        moved = true;
                    }
                } else {
                    moved = quick_move_into_slice(g_jslots_ws_temp[ti].slots[..], input_cnt as i64, pmgr.players[c.player_idx].inventory[inv_idx]);
                }
                if !moved {
                    if inv_idx < player::HOTBAR_SIZE {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
                    } else {
                        let _ = quick_move_into_inv_range(pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[inv_idx], 0, player::HOTBAR_SIZE, false);
                    }
                }
                g_jws_slot_pkt.clear();
                for si in input_cnt {
                    java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, si, g_jslots_ws_temp[ti].slots[si]);
                }
                if has_result {
                    let next_out, next_cost, _, _, _ = eval_workstation_output(wt, ti, w, is_creative);
                    java_packets::encode_set_container_slot_stack(g_jws_slot_pkt, win_id, c.state_id, res_slot, next_out);
                    if wt == MENU_TYPE_ANVIL {
                        java_packets::encode_set_container_data(g_jws_slot_pkt, win_id, 0, next_cost as i16);
                    }
                }
                send_conn(c, g_jws_slot_pkt);
                sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
            }
        } else if mode == CLICK_MODE_SWAP && ((button >= 0 && button < player::HOTBAR_SIZE) || button == SWAP_BUTTON_OFFHAND) {
            let pidx: i64 = if button == SWAP_BUTTON_OFFHAND { player::SLOT_OFFHAND_LEGACY } else { button };
            let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
            pmgr.players[c.player_idx].inventory[inv_idx] = pmgr.players[c.player_idx].inventory[pidx];
            pmgr.players[c.player_idx].inventory[pidx] = tmp;
            sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
        } else if mode == CLICK_MODE_THROW {
            let st = pmgr.players[c.player_idx].inventory[inv_idx];
            if !item::is_empty(st) {
                let dcnt: u8 = if button == 1 { st.count } else { 1 };
                let p .= pmgr.players[c.player_idx];
                let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, jslots_with_count(st, dcnt));
                consume_one_from_slot(pmgr.players[c.player_idx].inventory[inv_idx], dcnt as i32);
                sync_open_window_player_inv(c, win_id, top_slots, top_slots + 27, pmgr.players[c.player_idx]);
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
