// Bedrock Edition Protocol 2225 InventoryTransaction dispatch, slot drops, and entity interact handlers.
namespace bedrock_proto;

import gameplay.item;
import entity.drops;
import gameplay.container;
import world.world;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.blockconv;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_break;
import protocol.bedrock.play_blocks_items;
import protocol.bedrock.play_blocks;
import protocol.bedrock.play_movement;
import protocol.bedrock.play_combat_melee;

// InventoryTransaction (0x1E) transaction types.
const INV_TX_NORMAL:             i32 = 0;
const INV_TX_MISMATCH:           i32 = 1;
const INV_TX_USE_ITEM:           i32 = 2;
const INV_TX_USE_ITEM_ON_ENTITY: i32 = 3;
const INV_TX_RELEASE_ITEM:       i32 = 4;

// UseItemOnEntity action types.
const USE_ENTITY_ACTION_INTERACT: i32 = 0;
const USE_ENTITY_ACTION_ATTACK:   i32 = 1;

// ActorEvent love hearts when feeding horses.
const ACTOR_EVENT_LOVE_PARTICLES: u8 = 18;

fn drop_bedrock_slot(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    islot:      i64,
    req_cnt:    i32,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if islot < 0 || req_cnt <= 0 { return; }
    var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
    if item::is_empty(st) { return; }
    let dcnt: u8 = if req_cnt >= st.count { st.count } else { req_cnt as u8 };
    if dcnt == 0 { return; }
    var drop_st = st;
    drop_st.count = dcnt;
    let p = pmgr.players[pidx];
    let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
    if pmgr.players[pidx].gamemode != 1 {
        if dcnt >= st.count {
            set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, item::empty_stack());
        } else {
            st.count -= dcnt;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, st);
        }
        if islot >= 0 && islot < 36 {
            sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, islot);
        } else {
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
}

fn resolve_bedrock_tx_slot(
    s:          Server&,
    peer_idx:   i64,
    act:        bedrock_packets::InvAction,
    containers: container::Store&,
) -> i64 {
    if act.window_id == WINDOW_ID_INVENTORY {
        if act.slot >= 0 && act.slot < 36 { return act.slot; }
    } else if act.window_id == WINDOW_ID_FURNACE
        && s.peers[peer_idx].open_window_id == WINDOW_ID_FURNACE
        && open_bedrock_furnace_idx(s, peer_idx, containers) >= 0 {
        if act.slot >= 0 && act.slot < 3 { return BEDROCK_SLOT_FURNACE_INPUT + act.slot; }
    } else if act.window_id == WINDOW_ID_OFFHAND {
        return player::SLOT_OFFHAND_LEGACY;
    } else if act.window_id == WINDOW_ID_ARMOR {
        if act.slot >= 0 && act.slot < 4 { return player::SLOT_HELMET - act.slot; }
    } else if act.window_id == WINDOW_ID_UI {
        if act.slot == 0 { return BEDROCK_SLOT_CURSOR; }
    }
    return -1;
}

fn dismount_bedrock_prior_vehicle(
    s:         Server&,
    pidx:      i64,
    target_id: i32,
    pmgr:      player::Manager&,
    mobs:      mob::Store&,
) {
    let p_int = pmgr.players[pidx];
    if p_int.riding_entity_id <= 0 || p_int.riding_entity_id == target_id { return; }
    let old_vid = boat::dismount_player(p_int.entity_id, boat::ORIGIN_BEDROCK);
    if old_vid > 0 {
        var ulnk: u8[>..] = [];
        bedrock_packets::encode_set_actor_link(ulnk, old_vid, p_int.entity_id, 0);
        broadcast_game_packet_dim(s, p_int.dim, ulnk);
    } else {
        let old_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
        if old_mc > 0 {
            var ulnk: u8[>..] = [];
            bedrock_packets::encode_set_actor_link(ulnk, old_mc, p_int.entity_id, 0);
            broadcast_game_packet_dim(s, p_int.dim, ulnk);
        } else {
            let old_midx = mob::find_by_entity_id(mobs, p_int.riding_entity_id);
            if old_midx >= 0 && mobs.mobs[old_midx].rider_entity_id == p_int.entity_id {
                mobs.mobs[old_midx].rider_entity_id = -1;
            }
            var ulnk: u8[>..] = [];
            bedrock_packets::encode_set_actor_link(ulnk, p_int.riding_entity_id, p_int.entity_id, 0);
            broadcast_game_packet_dim(s, p_int.dim, ulnk);
        }
    }
    pmgr.players[pidx].riding_entity_id = -1;
}

fn handle_bedrock_tx_actions(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    tx:         bedrock_packets::InvTx,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    var has_world_throw = false;
    var world_drop_total: i32 = 0;
    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_WORLD {
            has_world_throw = true;
            let diff = (act.new_count as i32) - act.old_count;
            if diff > 0 { world_drop_total += diff; }
        }
    }
    if !has_world_throw {
        // Non-drop container transfers (offhand, armor, inventory, cursor, open furnace via InventoryTransaction)
        let is_creative = pmgr.players[pidx].gamemode == 1;
        var changed = false;
        var took_furnace_output = false;
        if is_creative {
            for act in tx.actions {
                if act.source_type != bedrock_packets::INV_ACT_SRC_CONTAINER || !act.has_window {
                    continue;
                }
                let target_slot = resolve_bedrock_tx_slot(s, peer_idx, act, containers);
                if target_slot < 0 { continue; }
                var new_stack = item::empty_stack();
                if act.new_count > 0 && act.new_net_id != 0 {
                    let jid = blockconv::bedrock_item_to_java(act.new_net_id);
                    if jid != item::ITEM_AIR {
                        let max_st = item::max_stack(jid);
                        let cap:  u8 = if max_st == 0 { 64 } else { max_st };
                        let cnt8: u8 = if act.new_count > cap { cap } else { act.new_count as u8 };
                        new_stack = item::ItemStack { item_id: jid, count: cnt8 };
                    }
                }
                if target_slot == BEDROCK_SLOT_FURNACE_OUTPUT {
                    let prev_out = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, BEDROCK_SLOT_FURNACE_OUTPUT, containers);
                    if !item::is_empty(prev_out) && new_stack.count < prev_out.count
                        && (item::is_empty(new_stack) || new_stack.item_id == prev_out.item_id) {
                        var keep_out = item::empty_stack();
                        if !item::is_empty(new_stack) {
                            keep_out = prev_out;
                            keep_out.count = new_stack.count;
                        }
                        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, BEDROCK_SLOT_FURNACE_OUTPUT, keep_out, containers);
                        took_furnace_output = true;
                    }
                } else {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, target_slot, new_stack, containers);
                    if target_slot != BEDROCK_SLOT_CURSOR && target_slot < BEDROCK_SLOT_FURNACE_INPUT { changed = true; }
                }
            }
        } else {
            // Survival/Adventure: stage actions and enforce strict server-authoritative item conservation.
            var seen_slots:   i64[16]             = [-1; 16];
            var orig_stacks:  item::ItemStack[16] = [item::ItemStack {}; 16];
            var final_stacks: item::ItemStack[16] = [item::ItemStack {}; 16];
            var seen_len:     i64                 = 0;
            var valid = true;
            for act in tx.actions {
                if act.source_type != bedrock_packets::INV_ACT_SRC_CONTAINER {
                    valid = false;
                    break;
                }
                if !act.has_window {
                    if act.new_count > 0 || act.old_count > 0 {
                        valid = false;
                        break;
                    }
                    continue;
                }
                let target_slot = resolve_bedrock_tx_slot(s, peer_idx, act, containers);
                if target_slot < 0 {
                    valid = false;
                    break;
                }
                var new_stack = item::empty_stack();
                if act.new_count > 0 {
                    if act.new_net_id == 0 {
                        valid = false;
                        break;
                    }
                    let jid = blockconv::bedrock_item_to_java(act.new_net_id);
                    if jid == item::ITEM_AIR {
                        valid = false;
                        break;
                    }
                    let max_st = item::max_stack(jid);
                    let cap: u8 = if max_st == 0 { 64 } else { max_st };
                    if act.new_count > cap || !bedrock_can_place_in_armor_slot(target_slot, jid) {
                        valid = false;
                        break;
                    }
                    new_stack = item::ItemStack { item_id: jid, count: act.new_count as u8 };
                }
                var si: i64 = -1;
                for k in seen_len {
                    if seen_slots[k] == target_slot {
                        si = k;
                        break;
                    }
                }
                if si < 0 {
                    if seen_len >= 16 {
                        valid = false;
                        break;
                    }
                    let orig = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, target_slot, containers);
                    si = seen_len;
                    seen_slots[si] = target_slot;
                    orig_stacks[si] = orig;
                    final_stacks[si] = orig;
                    seen_len++;
                }
                let prev = final_stacks[si];
                if target_slot == BEDROCK_SLOT_FURNACE_OUTPUT {
                    if !item::is_empty(new_stack) && (item::is_empty(prev) || new_stack.item_id != prev.item_id) {
                        valid = false;
                        break;
                    }
                    if new_stack.count > prev.count {
                        valid = false;
                        break;
                    }
                }
                final_stacks[si] = new_stack;
            }
            if valid && seen_len > 0 {
                for i in seen_len {
                    if !item::is_empty(orig_stacks[i]) {
                        let id = orig_stacks[i].item_id;
                        var sb: i32 = 0;
                        var sa: i32 = 0;
                        for j in seen_len {
                            if !item::is_empty(orig_stacks[j]) && orig_stacks[j].item_id == id { sb = sb + orig_stacks[j].count; }
                            if !item::is_empty(final_stacks[j]) && final_stacks[j].item_id == id { sa = sa + final_stacks[j].count; }
                        }
                        if sa != sb {
                            valid = false;
                            break;
                        }
                    }
                }
            }
            if valid && seen_len > 0 {
                for i in seen_len {
                    if !item::is_empty(final_stacks[i]) {
                        let id = final_stacks[i].item_id;
                        var sb: i32 = 0;
                        var sa: i32 = 0;
                        for j in seen_len {
                            if !item::is_empty(orig_stacks[j]) && orig_stacks[j].item_id == id { sb = sb + orig_stacks[j].count; }
                            if !item::is_empty(final_stacks[j]) && final_stacks[j].item_id == id { sa = sa + final_stacks[j].count; }
                        }
                        if sa != sb {
                            valid = false;
                            break;
                        }
                    }
                }
            }
            var out_stacks: item::ItemStack[16] = [item::ItemStack {}; 16];
            var orig_rem:   i32[16]             = [0; 16];
            if valid && seen_len > 0 {
                for i in seen_len {
                    if !item::is_empty(orig_stacks[i]) {
                        orig_rem[i] = orig_stacks[i].count;
                    }
                }
                // Pass 1: preserve in-place metadata first so unchanged/shrunk slots keep their exact stack.
                for i in seen_len {
                    let req_st = final_stacks[i];
                    if !item::is_empty(req_st) && !item::is_empty(orig_stacks[i]) && orig_stacks[i].item_id == req_st.item_id {
                        let req_cnt = req_st.count as i32;
                        if req_cnt <= orig_rem[i] {
                            out_stacks[i] = orig_stacks[i];
                            out_stacks[i].count = req_st.count;
                            orig_rem[i] = orig_rem[i] - req_cnt;
                        }
                    }
                }
                // Pass 2: assign remaining grown/moved slots strictly conserving (item_id, durability, potion_id).
                for i in seen_len {
                    let req_st = final_stacks[i];
                    if item::is_empty(req_st) || !item::is_empty(out_stacks[i]) { continue; }
                    var need: i32 = req_st.count;
                    var tmpl = item::empty_stack();
                    if !item::is_empty(orig_stacks[i]) && orig_stacks[i].item_id == req_st.item_id && orig_rem[i] > 0 {
                        tmpl = orig_stacks[i];
                        let take = if orig_rem[i] < need { orig_rem[i] } else { need };
                        orig_rem[i] = orig_rem[i] - take;
                        need = need - take;
                    } else {
                        var picked:     i64 = -1;
                        var best_avail: i32 = 0;
                        for j in seen_len {
                            if orig_rem[j] <= 0 || orig_stacks[j].item_id != req_st.item_id { continue; }
                            let cand = orig_stacks[j];
                            var avail: i32 = 0;
                            for m in seen_len {
                                if orig_rem[m] > 0 && orig_stacks[m].item_id == cand.item_id
                                    && orig_stacks[m].durability == cand.durability
                                    && orig_stacks[m].potion_id == cand.potion_id {
                                    avail = avail + orig_rem[m];
                                }
                            }
                            if avail >= need && (picked < 0 || avail < best_avail) {
                                picked = j;
                                best_avail = avail;
                            }
                        }
                        if picked < 0 {
                            valid = false;
                            break;
                        }
                        tmpl = orig_stacks[picked];
                    }
                    if need > 0 {
                        for j in seen_len {
                            if need <= 0 { break; }
                            if orig_rem[j] > 0 && orig_stacks[j].item_id == tmpl.item_id
                                && orig_stacks[j].durability == tmpl.durability
                                && orig_stacks[j].potion_id == tmpl.potion_id {
                                let take = if orig_rem[j] < need { orig_rem[j] } else { need };
                                orig_rem[j] = orig_rem[j] - take;
                                need = need - take;
                            }
                        }
                    }
                    if need > 0 {
                        valid = false;
                        break;
                    }
                    out_stacks[i] = tmpl;
                    out_stacks[i].count = req_st.count;
                }
                if valid {
                    for i in seen_len {
                        if orig_rem[i] != 0 {
                            valid = false;
                            break;
                        }
                    }
                }
            }
            if !valid {
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
                return;
            }
            for i in seen_len {
                let tslot = seen_slots[i];
                let out_st = out_stacks[i];
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, tslot, out_st, containers);
                if tslot == BEDROCK_SLOT_FURNACE_OUTPUT && !item::is_empty(orig_stacks[i]) && out_st.count < orig_stacks[i].count {
                    took_furnace_output = true;
                }
                if tslot != BEDROCK_SLOT_CURSOR && tslot < BEDROCK_SLOT_FURNACE_INPUT { changed = true; }
            }
        }
        if took_furnace_output {
            let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
            if fidx >= 0 {
                award_bedrock_furnace_xp(s, peer_idx, pmgr.players[pidx], containers, fidx, w.rng_state, w.age as! u64);
            }
        }
        if changed {
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
        }
        return;
    }

    var handled_from_container = false;
    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_CONTAINER
            && (!act.has_window || act.window_id == WINDOW_ID_INVENTORY || act.window_id == WINDOW_ID_FURNACE || act.window_id == WINDOW_ID_OFFHAND || act.window_id == WINDOW_ID_UI) {
            let drop_cnt = (act.old_count as i32) - act.new_count;
            if drop_cnt > 0 {
                if act.has_window && act.window_id == WINDOW_ID_FURNACE && s.peers[peer_idx].open_window_id == WINDOW_ID_FURNACE && act.slot >= 0 && act.slot < 3 {
                    let fslot = BEDROCK_SLOT_FURNACE_INPUT + act.slot;
                    var fst = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, fslot, containers);
                    if !item::is_empty(fst) {
                        let dcnt: u8 = if drop_cnt >= fst.count { fst.count } else { drop_cnt as u8 };
                        var drop_st = fst;
                        drop_st.count = dcnt;
                        let p = pmgr.players[pidx];
                        let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
                        if dcnt >= fst.count {
                            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, fslot, item::empty_stack(), containers);
                        } else {
                            fst.count -= dcnt;
                            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, fslot, fst, containers);
                        }
                        if fslot == BEDROCK_SLOT_FURNACE_OUTPUT {
                            let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
                            if fidx >= 0 {
                                award_bedrock_furnace_xp(s, peer_idx, pmgr.players[pidx], containers, fidx, w.rng_state, w.age as! u64);
                            }
                        }
                    }
                    handled_from_container = true;
                } else {
                    var drop_slot: i64 = act.slot;
                    if act.has_window && act.window_id == WINDOW_ID_OFFHAND {
                        drop_slot = player::SLOT_OFFHAND_LEGACY;
                    } else if act.has_window && act.window_id == WINDOW_ID_UI {
                        drop_slot = BEDROCK_SLOT_CURSOR;
                    }
                    drop_bedrock_slot(s, peer_idx, pidx, drop_slot, drop_cnt, pmgr, drop_store);
                    handled_from_container = true;
                }
            }
        }
    }
    if handled_from_container { return; }

    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_WORLD {
            let drop_cnt = (act.old_count as i32) - act.new_count;
            if drop_cnt > 0 {
                drop_bedrock_slot(s, peer_idx, pidx, act.slot, drop_cnt, pmgr, drop_store);
                return;
            }
        }
    }
    if world_drop_total > 0 {
        let hs: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
        drop_bedrock_slot(s, peer_idx, pidx, hs, world_drop_total, pmgr, drop_store);
    }
}

fn handle_inventory_transaction(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !pmgr.players[pidx].alive || !(pmgr.players[pidx].health > 0.0) || pmgr.players[pidx].gamemode == 3 { return; }
    let tx, ok_tx = bedrock_packets::decode_inventory_transaction(body);
    if !ok_tx { return; }
    if tx.tx_type == INV_TX_NORMAL || tx.tx_type == INV_TX_MISMATCH {
        handle_bedrock_tx_actions(s, peer_idx, pidx, tx, w, pmgr, drop_store, containers);
        return;
    }
    let cur_slot: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
    if tx.tx_type == INV_TX_RELEASE_ITEM {
        let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { cur_slot };
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
        return;
    }
    if tx.tx_type == INV_TX_USE_ITEM {
        if tx.action_type == USE_ITEM_ACTION_BREAK_BLOCK {
            // Break block (legacy InventoryTransaction path)
            if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 && tx.hotbar_slot != cur_slot {
                pmgr.players[pidx].selected_slot = tx.hotbar_slot as u8;
                pmgr.players[pidx].attack_ticks = 0;
                pmgr.players[pidx].swing_saved_tick = -1;
                pmgr.players[pidx].swing_saved_attack_ticks = 0;
                refresh_peer_crack_on_tool_change(s, peer_idx, pidx, w, pmgr);
            }
            broadcast_player_swing(s, peer_idx, pmgr, pidx);
            let pdim = pmgr.players[pidx].dim;
            let gm = pmgr.players[pidx].gamemode;
            let cur_blk = world::get_block_dim(w, pdim, tx.bx, tx.by, tx.bz);
            if cur_blk == 0 { return; }
            if gm == 2 {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, tx.bx, tx.by, tx.bz);
                return;
            }
            let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
            let is_instant = bt >= 0 && bt <= 1;
            let crack_done = s.peers[peer_idx].breaking
                && peer_break_dim(s, peer_idx, pdim) == pdim
                && s.peers[peer_idx].break_x == tx.bx
                && s.peers[peer_idx].break_y == tx.by
                && s.peers[peer_idx].break_z == tx.bz
                && s.peers[peer_idx].break_ticks > 0
                && ((s.peers[peer_idx].break_elapsed as i64) + 1) >= s.peers[peer_idx].break_ticks;
            if gm == 1 || pmgr.players[pidx].ac_profile.exempt || is_instant || crack_done {
                clear_peer_crack(s, peer_idx, pmgr, pidx);
                break_block_bedrock(s, pidx, tx.bx, tx.by, tx.bz, w, pmgr, drop_store, containers);
            } else {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, tx.bx, tx.by, tx.bz);
            }
        } else if tx.action_type == USE_ITEM_ACTION_CLICK_BLOCK {
            broadcast_player_swing(s, peer_idx, pmgr, pidx);
            handle_bedrock_click_block(s, peer_idx, pidx, tx.bx, tx.by, tx.bz, tx.face, tx.hotbar_slot, w, pmgr, drop_store, mobs, containers);
        } else if tx.action_type == USE_ITEM_ACTION_CLICK_AIR {
            // UseItemActionClickAir: bucket scoop or consume held food item
            let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { cur_slot };
            if !try_use_bedrock_bucket(s, peer_idx, pidx, hslot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
                let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
            }
        }
    } else if tx.tx_type == INV_TX_USE_ITEM_ON_ENTITY && tx.action_type == USE_ENTITY_ACTION_INTERACT {
        // Right-click interact with entity (mount minecart, boat, or horse; feed/saddle/armor horse)
        if tx.target_runtime == 0 || tx.target_runtime > MAX_RUNTIME_ENTITY_ID { return; }
        let target_id = tx.target_runtime as i32;
        let bidx = boat::find_by_entity_id(target_id);
        if bidx >= 0 {
            let p_int = pmgr.players[pidx];
            if p_int.alive && p_int.health > 0.0 && p_int.gamemode != 3 {
                let bt = boat::g_boats[bidx];
                if bt.dim != p_int.dim { return; }
                let bdx = bt.x - p_int.x;
                let bdy = bt.y - p_int.y;
                let bdz = bt.z - p_int.z;
                if (bdx * bdx + bdy * bdy + bdz * bdz) <= 42.25 && bt.passenger_id <= 0 {
                    dismount_bedrock_prior_vehicle(s, pidx, target_id, pmgr, mobs);
                    if boat::mount(bidx, p_int.entity_id, boat::ORIGIN_BEDROCK) {
                        pmgr.players[pidx].riding_entity_id = target_id;
                        pmgr.players[pidx].x = bt.x;
                        pmgr.players[pidx].y = bt.y;
                        pmgr.players[pidx].z = bt.z;
                        var lnk: u8[>..] = [];
                        bedrock_packets::encode_set_actor_link(lnk, target_id, p_int.entity_id, 1);
                        broadcast_game_packet_dim(s, p_int.dim, lnk);
                    }
                }
            }
        } else {
            let p_int = pmgr.players[pidx];
            let mc_idx = minecart::find_by_id_dim(minecart::g_minecarts, p_int.dim, target_id);
            if mc_idx >= 0 {
                if !p_int.alive || !(p_int.health > 0.0) || p_int.gamemode == 3 { return; }
                let mc = minecart::g_minecarts.items[mc_idx];
                let mdx = mc.x - p_int.x;
                let mdy = mc.y - p_int.y;
                let mdz = mc.z - p_int.z;
                let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
                if !(dist_sq <= 42.25) || mc.rider_entity_id > 0 { return; }
                let is_regular = match mc.kind {
                    Regular => true,
                    _ => false,
                };
                if !is_regular { return; }
                dismount_bedrock_prior_vehicle(s, pidx, target_id, pmgr, mobs);
                if minecart::mount_player(minecart::g_minecarts, target_id, pmgr.players[pidx]) {
                    var lnk: u8[>..] = [];
                    bedrock_packets::encode_set_actor_link(lnk, target_id, pmgr.players[pidx].entity_id, 1);
                    broadcast_game_packet_dim(s, pmgr.players[pidx].dim, lnk);
                }
                return;
            }
            let midx = mob::find_by_entity_id(mobs, target_id);
            if midx >= 0 && mobs.mobs[midx].alive && mobs.mobs[midx].dim == p_int.dim
                && mobs.mobs[midx].species == mob::MOB_HORSE
                && p_int.alive && p_int.health > 0.0 && p_int.gamemode != 3 {
                let hdx = mobs.mobs[midx].x - p_int.x;
                let hdy = mobs.mobs[midx].y - p_int.y;
                let hdz = mobs.mobs[midx].z - p_int.z;
                if (hdx * hdx + hdy * hdy + hdz * hdz) <= 42.25 {
                    let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { cur_slot };
                    var held = p_int.inventory[hslot];
                    var iname: u8[>..] = [];
                    if !item::is_empty(held) {
                        item::append_name(held.item_id, iname);
                    }
                    if iname.len > 0 && mob::is_horse_food(iname) {
                        if mob::feed_horse(mobs, midx, iname) {
                            if pmgr.players[pidx].gamemode != 1 {
                                if held.count <= 1 {
                                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                                } else {
                                    held.count--;
                                    pmgr.players[pidx].inventory[hslot] = held;
                                }
                                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                            }
                            var hev: u8[>..] = [];
                            bedrock_packets::encode_actor_event(hev, target_id as! u64, ACTOR_EVENT_LOVE_PARTICLES, 0);
                            broadcast_game_packet_dim(s, mobs.mobs[midx].dim, hev);
                            var hsnd: u8[>..] = [];
                            bedrock_packets::encode_play_sound(hsnd, "mob.horse.eat", mobs.mobs[midx].x as f32, mobs.mobs[midx].y as f32, mobs.mobs[midx].z as f32, 0.8, 1.0);
                            broadcast_game_packet_dim(s, mobs.mobs[midx].dim, hsnd);
                        }
                    } else if iname.len > 0 && mob::is_horse_saddle(iname) && !mobs.mobs[midx].baby && !mobs.mobs[midx].saddled {
                        mobs.mobs[midx].saddled = true;
                        mobs.mobs[midx].tamed = true;
                        mobs.mobs[midx].temper = 100;
                        if pmgr.players[pidx].gamemode != 1 {
                            if held.count <= 1 {
                                pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                            } else {
                                held.count--;
                                pmgr.players[pidx].inventory[hslot] = held;
                            }
                            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                        }
                        var ssnd: u8[>..] = [];
                        bedrock_packets::encode_play_sound(ssnd, "mob.horse.leather", mobs.mobs[midx].x as f32, mobs.mobs[midx].y as f32, mobs.mobs[midx].z as f32, 0.8, 1.0);
                        broadcast_game_packet_dim(s, mobs.mobs[midx].dim, ssnd);
                    } else if iname.len > 0 && mob::is_horse_armor(iname) && !mobs.mobs[midx].baby {
                        let prev_armor = mobs.mobs[midx].horse_armor_item_id;
                        if prev_armor == held.item_id { return; }
                        mobs.mobs[midx].horse_armor_item_id = held.item_id;
                        if pmgr.players[pidx].gamemode != 1 {
                            if held.count <= 1 {
                                pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                            } else {
                                held.count--;
                                pmgr.players[pidx].inventory[hslot] = held;
                            }
                            if prev_armor != item::ITEM_AIR {
                                let rem = player::give_item_remainder(pmgr.players[pidx], item::ItemStack { item_id: prev_armor, count: 1 });
                                if rem > 0 {
                                    let _ = drops::spawn_dim(
                                        drop_store,
                                        mobs.mobs[midx].dim,
                                        mobs.mobs[midx].x,
                                        mobs.mobs[midx].y + 0.5,
                                        mobs.mobs[midx].z,
                                        item::ItemStack { item_id: prev_armor, count: rem },
                                    );
                                }
                            }
                            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                        }
                        var asnd: u8[>..] = [];
                        bedrock_packets::encode_play_sound(asnd, "mob.horse.armor", mobs.mobs[midx].x as f32, mobs.mobs[midx].y as f32, mobs.mobs[midx].z as f32, 0.8, 1.0);
                        broadcast_game_packet_dim(s, mobs.mobs[midx].dim, asnd);
                    } else if !mobs.mobs[midx].baby && mobs.mobs[midx].rider_entity_id <= 0 {
                        dismount_bedrock_prior_vehicle(s, pidx, target_id, pmgr, mobs);
                        pmgr.players[pidx].riding_entity_id = target_id;
                        pmgr.players[pidx].x = mobs.mobs[midx].x;
                        pmgr.players[pidx].y = mobs.mobs[midx].y + 0.85;
                        pmgr.players[pidx].z = mobs.mobs[midx].z;
                        pmgr.players[pidx].fall_distance = 0.0;
                        mobs.mobs[midx].rider_entity_id = pmgr.players[pidx].entity_id;
                        var lnk: u8[>..] = [];
                        bedrock_packets::encode_set_actor_link(lnk, target_id, pmgr.players[pidx].entity_id, 1);
                        broadcast_game_packet_dim(s, mobs.mobs[midx].dim, lnk);
                    }
                }
            }
        }
    } else if tx.tx_type == INV_TX_USE_ITEM_ON_ENTITY && tx.action_type == USE_ENTITY_ACTION_ATTACK {
        handle_bedrock_attack_entity(s, peer_idx, pidx, tx, w, pmgr, drop_store, mobs);
    }
}
