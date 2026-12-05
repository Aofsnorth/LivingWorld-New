// Bedrock Edition Protocol 2225 ItemStackRequest and BlockPickRequest handlers.
namespace bedrock_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import gameplay.crafting;
import gameplay.container;
import entity.drops;
import world.world;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

// Reusable non-aliasing per-request scratch buffers (cleared before reuse).
var g_br_inv_req_pkt:    u8[>..]                             = [];
var g_br_inv_req_rslots: bedrock_packets::StackRespSlot[>..] = [];
var g_br_inv_reqs:       bedrock_packets::StackRequest[>..]  = [];
var g_br_pick_bname:     u8[>..]                             = [];
var g_br_pick_pkt:       u8[>..]                             = [];

fn apply_item_stack_request_in_world(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
    r:          rng&,
    tick:       u64,
) {
    var touched_cid:  u8[..32] = [];
    var touched_slot: u8[..32] = [];
    var took_furnace_output = false;
    var req_failed = false;
    for act in req.actions {
        let src_i = bedrock_internal_slot(act.src.container_id, act.src.slot);
        let dst_i = bedrock_internal_slot(act.dst.container_id, act.dst.slot);
        if act.kind == bedrock_packets::STACK_ACT_CRAFT_CREATIVE {
            if pmgr.players[pidx].gamemode == 1 {
                let cid_item = bedrock_packets::creative_item_id_by_net_id(act.recipe_net_id);
                if cid_item != item::ITEM_AIR {
                    let max_st = item::max_stack(cid_item);
                    let cnt: u8 = if max_st > 0 { max_st } else { 1 };
                    s.peers[peer_idx].created_output = item::ItemStack { item_id: cid_item, count: cnt };
                }
            }
        } else if act.kind == bedrock_packets::STACK_ACT_CREATE {
            // Materializes results_slot into CONTAINER_CREATED_OUTPUT (already populated by CraftRecipe / CraftCreative).
        } else if act.kind == bedrock_packets::STACK_ACT_CRAFT_RECIPE
            || act.kind == bedrock_packets::STACK_ACT_CRAFT_RECIPE_AUTO {
            let times: u8 = if act.times_crafted > 0 { act.times_crafted } else { 1 };
            let out_id, out_cnt, ok_rec = bedrock_packets::lookup_bedrock_recipe(act.recipe_net_id);
            if ok_rec && out_id != item::ITEM_AIR && out_cnt > 0 {
                let total_i = (out_cnt as i32) * times;
                let total: u8 = if total_i > 64 { 64 } else { total_i as u8 };
                s.peers[peer_idx].created_output = item::ItemStack { item_id: out_id, count: total };
            } else {
                // Fallback: match the current 3x3 (or 2x2) crafting grid directly
                var g3: u16[9] = [0; 9];
                for gi in 9 { g3[gi] = s.peers[peer_idx].craft_grid[gi].item_id; }
                var matched = crafting::match_grid(g3, 3, 3);
                if item::is_empty(matched) {
                    var g2: u16[4] = [0; 4];
                    for gi in 4 { g2[gi] = s.peers[peer_idx].craft_grid[gi].item_id; }
                    matched = crafting::match_grid(g2, 2, 2);
                }
                if !item::is_empty(matched) {
                    let total_i = (matched.count as i32) * times;
                    matched.count = if total_i > 64 { 64 } else { total_i as u8 };
                    s.peers[peer_idx].created_output = matched;
                }
            }
        } else if act.kind == bedrock_packets::STACK_ACT_TAKE || act.kind == bedrock_packets::STACK_ACT_PLACE {
            let moved = move_bedrock_stacks_ext(s, peer_idx, pmgr, pidx, src_i, dst_i, act.count, containers);
            if !moved {
                req_failed = true;
                break;
            }
            if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                took_furnace_output = true;
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
            record_touched_slot(touched_cid, touched_slot, act.dst.container_id, act.dst.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_SWAP {
            if src_i < 0 || dst_i < 0 || src_i == dst_i {
                req_failed = true;
                break;
            }
            let s_st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
            let d_st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, containers);
            if src_i == BEDROCK_SLOT_CREATED_OUTPUT {
                if !item::is_empty(s_st) && dst_i != BEDROCK_SLOT_FURNACE_OUTPUT {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == BEDROCK_SLOT_CREATED_OUTPUT {
                if !item::is_empty(d_st) && src_i != BEDROCK_SLOT_FURNACE_OUTPUT {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                if !item::is_empty(s_st) && item::is_empty(d_st) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                    took_furnace_output = true;
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                if !item::is_empty(d_st) && item::is_empty(s_st) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                    took_furnace_output = true;
                } else {
                    req_failed = true;
                    break;
                }
            } else {
                if !bedrock_can_place_in_armor_slot(dst_i, s_st.item_id)
                    || !bedrock_can_place_in_armor_slot(src_i, d_st.item_id) {
                    req_failed = true;
                    break;
                }
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
            record_touched_slot(touched_cid, touched_slot, act.dst.container_id, act.dst.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_DROP {
            if src_i < 0 || act.count == 0 {
                req_failed = true;
                break;
            }
            var st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
            if item::is_empty(st) {
                req_failed = true;
                break;
            }
            let dcnt = if act.count > st.count { st.count } else { act.count };
            var drop_st = st;
            drop_st.count = dcnt;
            let p = pmgr.players[pidx];
            let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
            if dcnt >= st.count {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
            } else {
                st.count -= dcnt;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, st, containers);
            }
            if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                took_furnace_output = true;
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_MINE_BLOCK {
            if act.hotbar_slot < 0 || act.hotbar_slot >= 9 {
                req_failed = true;
                break;
            }
            record_touched_slot(touched_cid, touched_slot, bedrock_packets::CONTAINER_HOTBAR, act.hotbar_slot as u8);
        } else if act.kind == bedrock_packets::STACK_ACT_DESTROY || act.kind == bedrock_packets::STACK_ACT_CONSUME {
            if src_i < 0 || act.count == 0 {
                req_failed = true;
                break;
            }
            var st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
            if item::is_empty(st) {
                req_failed = true;
                break;
            }
            if act.count >= st.count {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
            } else {
                st.count -= act.count;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, st, containers);
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
        }
    }
    s.peers[peer_idx].created_output = item::empty_stack();
    if req_failed {
        g_br_inv_req_pkt.clear();
        bedrock_packets::encode_item_stack_response_err(g_br_inv_req_pkt, req.request_id);
        send_reliable(s, peer_idx, g_br_inv_req_pkt);
        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        return;
    }
    if took_furnace_output {
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx >= 0 {
            award_bedrock_furnace_xp(s, peer_idx, pmgr.players[pidx], containers, fidx, r, tick);
        }
    }
    g_br_inv_req_rslots.clear();
    for ti in touched_cid.len {
        let cid = touched_cid[ti];
        let sl = touched_slot[ti];
        let islot = bedrock_internal_slot(cid, sl);
        let st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, islot, containers);
        let nid:      i32 = if !item::is_empty(st) && islot >= 0 { (islot as i32) + 1 } else { 0 };
        let dur_corr: i32 = if !item::is_empty(st) && st.durability > 0 { st.durability } else { 0 };
        g_br_inv_req_rslots.push(bedrock_packets::StackRespSlot {
            container_id:          cid,
            slot:                  sl,
            count:                 st.count,
            stack_net_id:          nid,
            durability_correction: dur_corr,
        });
    }
    g_br_inv_req_pkt.clear();
    bedrock_packets::encode_item_stack_response_ok(g_br_inv_req_pkt, req.request_id, g_br_inv_req_rslots);
    send_reliable(s, peer_idx, g_br_inv_req_pkt);
}

fn apply_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    var empty_c = container::Store {};
    var r = rng { 1 };
    apply_item_stack_request_in_world(s, peer_idx, pidx, req, pmgr, drop_store, empty_c, r, 0);
}

fn handle_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    g_br_inv_reqs.clear();
    if !bedrock_packets::decode_item_stack_requests(body, g_br_inv_reqs) { return; }
    for req in g_br_inv_reqs {
        apply_item_stack_request_in_world(s, peer_idx, pidx, req, pmgr, drop_store, containers, w.rng_state, w.age as! u64);
    }
    // Sync held/offhand/armor items visually without sending full InventoryContent (which resets crafting/cursor state).
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
}

// Convert a canonical block state ID into the canonical item ID yielded by vanilla Middle-Click Pick Block.
fn bedrock_pick_block_item(block_state: u16) -> u16 {
    if blocks::is_air_like(block_state) || blocks::is_liquid(block_state) {
        return item::ITEM_AIR;
    }
    let self_item = loot::c_block_self_item(block_state);
    if self_item != item::ITEM_AIR {
        return self_item;
    }
    g_br_pick_bname.clear();
    blocks::append_name(block_state, g_br_pick_bname);
    let direct = item::id_by_name(g_br_pick_bname);
    if direct != item::ITEM_AIR {
        return direct;
    }
    // Common vanilla wall/crop/redstone block -> item mappings where block name differs from item name.
    if g_br_pick_bname == "minecraft:wall_torch" { return item::id_by_name("minecraft:torch"); }
    if g_br_pick_bname == "minecraft:soul_wall_torch" { return item::id_by_name("minecraft:soul_torch"); }
    if g_br_pick_bname == "minecraft:redstone_wall_torch" { return item::id_by_name("minecraft:redstone_torch"); }
    if g_br_pick_bname == "minecraft:redstone_wire" { return item::id_by_name("minecraft:redstone"); }
    if g_br_pick_bname == "minecraft:tripwire" { return item::id_by_name("minecraft:string"); }
    if g_br_pick_bname == "minecraft:wheat" { return item::id_by_name("minecraft:wheat_seeds"); }
    if g_br_pick_bname == "minecraft:carrots" { return item::id_by_name("minecraft:carrot"); }
    if g_br_pick_bname == "minecraft:potatoes" { return item::id_by_name("minecraft:potato"); }
    if g_br_pick_bname == "minecraft:beetroots" { return item::id_by_name("minecraft:beetroot_seeds"); }
    if g_br_pick_bname == "minecraft:sweet_berry_bush" { return item::id_by_name("minecraft:sweet_berries"); }
    if g_br_pick_bname == "minecraft:cocoa" { return item::id_by_name("minecraft:cocoa_beans"); }
    if g_br_pick_bname == "minecraft:bamboo_sapling" { return item::id_by_name("minecraft:bamboo"); }
    if g_br_pick_bname == "minecraft:kelp_plant" { return item::id_by_name("minecraft:kelp"); }
    if g_br_pick_bname == "minecraft:powder_snow" { return item::id_by_name("minecraft:powder_snow_bucket"); }
    return item::ITEM_AIR;
}

// Handle Bedrock Protocol 2225 BlockPickRequest (0x22) for both Creative and Survival modes.
fn handle_bedrock_block_pick_request(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    body:     const u8[:],
    w:        world::World&,
    pmgr:     player::Manager&,
) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let bx, by, bz, _add_user_data, req_hotbar_slot, ok = bedrock_packets::decode_block_pick_request(body);
    if !ok { return; }

    let block_state = world::get_block(w, bx, by, bz);
    let picked_id = bedrock_pick_block_item(block_state);
    if picked_id == item::ITEM_AIR { return; }

    // 1. If the item is already in the hotbar (0..9), switch to that hotbar slot.
    for hi in 9 {
        let st = pmgr.players[pidx].inventory[hi];
        if !item::is_empty(st) && st.item_id == picked_id {
            if pmgr.players[pidx].selected_slot != (hi as u8) {
                pmgr.players[pidx].attack_ticks = 0;
            }
            pmgr.players[pidx].selected_slot = hi as u8;
            g_br_pick_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(
                g_br_pick_pkt,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                hi as u8,
                hi as u8,
                WINDOW_ID_INVENTORY,
            );
            send_reliable(s, peer_idx, g_br_pick_pkt);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            return;
        }
    }

    // Choose target hotbar slot: prefer requested hotbar_slot if valid (0..8), else player's selected_slot.
    let cur_sel: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
    var target_slot: i64 = if req_hotbar_slot < 9 { req_hotbar_slot } else { cur_sel };

    // 2. If the item is in the main inventory (9..36), swap it into the target hotbar slot (both Survival & Creative).
    var inv_i: i64 = 9;
    while inv_i < 36 {
        let st = pmgr.players[pidx].inventory[inv_i];
        if !item::is_empty(st) && st.item_id == picked_id {
            // Prefer an empty hotbar slot if the requested/selected slot is occupied.
            if !item::is_empty(pmgr.players[pidx].inventory[target_slot]) {
                for eh in 9 {
                    if item::is_empty(pmgr.players[pidx].inventory[eh]) {
                        target_slot = eh;
                        break;
                    }
                }
            }
            let prev_hotbar = pmgr.players[pidx].inventory[target_slot];
            pmgr.players[pidx].inventory[target_slot] = st;
            pmgr.players[pidx].inventory[inv_i] = prev_hotbar;
            pmgr.players[pidx].selected_slot = target_slot as u8;
            pmgr.players[pidx].attack_ticks = 0;
            sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, target_slot);
            sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, inv_i);
            g_br_pick_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(
                g_br_pick_pkt,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                target_slot as u8,
                target_slot as u8,
                WINDOW_ID_INVENTORY,
            );
            send_reliable(s, peer_idx, g_br_pick_pkt);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            return;
        }
        inv_i++;
    }

    // 3. In Survival/Adventure/Spectator, cannot create new items not in inventory.
    if pmgr.players[pidx].gamemode != 1 { return; }

    // 4. Creative mode: place 1 of the picked item into an empty hotbar slot (or requested/selected slot).
    if !item::is_empty(pmgr.players[pidx].inventory[target_slot]) {
        for eh in 9 {
            if item::is_empty(pmgr.players[pidx].inventory[eh]) {
                target_slot = eh;
                break;
            }
        }
    }
    pmgr.players[pidx].inventory[target_slot] = item::ItemStack { item_id: picked_id, count: 1 };
    pmgr.players[pidx].selected_slot = target_slot as u8;
    pmgr.players[pidx].attack_ticks = 0;
    sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, target_slot);
    g_br_pick_pkt.clear();
    bedrock_packets::encode_mob_equipment(
        g_br_pick_pkt,
        pmgr.players[pidx].entity_id as! u64,
        picked_id,
        1,
        target_slot as u8,
        target_slot as u8,
        WINDOW_ID_INVENTORY,
    );
    send_reliable(s, peer_idx, g_br_pick_pkt);
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
}
