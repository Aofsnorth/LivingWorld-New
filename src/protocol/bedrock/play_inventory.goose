// Bedrock Edition Protocol 2225 inventory, stack requests, food consumption, and shared play helpers.
namespace bedrock_proto;

import gameplay.item;
import gameplay.permission;
import entity.drops;
import world.world;
import world.hunger;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

fn broadcast_player_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    pmgr.players[pidx].pending_swing = true;
    var an_pkt: u8[>..] = [];
    bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
    broadcast_game_packet_except(s, peer_idx, an_pkt);
}

fn resync_block_to_peer(s: Server&, peer_idx: i64, w: world::World&, bx: i32, by: i32, bz: i32) {
    let cur = world::get_block(w, bx, by, bz);
    var ub: u8[>..] = [];
    bedrock_packets::encode_update_block(ub, bx, by, bz, cur);
    send_reliable(s, peer_idx, ub);
}

fn resync_hotbar_slot_to_peer(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, hslot: i64) {
    if hslot < 0 || hslot >= 9 { return; }
    let st = pmgr.players[pidx].inventory[hslot];
    var spkt: u8[>..] = [];
    bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, st.item_id, st.count);
    send_reliable(s, peer_idx, spkt);
}

fn send_authoritative_gamemode(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, perms: permission::Engine&) {
    let gm = pmgr.players[pidx].gamemode;
    var gt: u8[>..] = [];
    bedrock_packets::encode_set_player_game_type(gt, gm);
    send_reliable(s, peer_idx, gt);
    var ab: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ab, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
    send_reliable(s, peer_idx, ab);
}

fn name_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn name_ends_with(hay: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || hay.len < suffix.len { return false; }
    let base = hay.len - suffix.len;
    for i in suffix.len {
        if hay[base + i] != suffix[i] { return false; }
    }
    return true;
}

fn drop_held_bedrock_item(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let hslot = pmgr.players[pidx].selected_slot;
    if hslot >= 9 { return; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return; }
    var drop_st = held;
    drop_st.count = 1;
    let p = pmgr.players[pidx];
    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        var spkt: u8[>..] = [];
        let rem = pmgr.players[pidx].inventory[hslot];
        bedrock_packets::encode_inventory_slot(spkt, 0, hslot, rem.item_id, rem.count);
        send_reliable(s, peer_idx, spkt);
    }
}

fn bedrock_internal_slot(cid: u8, slot: u8) -> i64 {
    if cid == bedrock_packets::CONTAINER_HOTBAR
        || cid == bedrock_packets::CONTAINER_INVENTORY
        || cid == bedrock_packets::CONTAINER_COMBINED {
        if slot < 36 { return slot; }
    } else if cid == bedrock_packets::CONTAINER_ARMOR {
        if slot < 4 { return 39 - slot; }
    } else if cid == bedrock_packets::CONTAINER_OFFHAND {
        return player::SLOT_OFFHAND_LEGACY;
    } else if cid == bedrock_packets::CONTAINER_CURSOR {
        return 50;
    }
    return -1;
}

fn get_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64) -> item::ItemStack {
    if islot == 50 { return s.peers[peer_idx].cursor_item; }
    if islot >= 0 && islot < player::INVENTORY_SIZE { return pmgr.players[pidx].inventory[islot]; }
    return item::empty_stack();
}

fn set_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64, st: item::ItemStack) {
    let clean = if st.item_id == 0 || st.count == 0 { item::empty_stack() } else { st };
    if islot == 50 {
        s.peers[peer_idx].cursor_item = clean;
    } else if islot >= 0 && islot < player::INVENTORY_SIZE {
        pmgr.players[pidx].inventory[islot] = clean;
    }
}

fn move_bedrock_stacks(
    s:        Server&,
    peer_idx: i64,
    pmgr:     player::Manager&,
    pidx:     i64,
    src_slot: i64,
    dst_slot: i64,
    req_cnt:  u8,
) {
    if src_slot < 0 || dst_slot < 0 || src_slot == dst_slot || req_cnt == 0 { return; }
    var src = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot);
    if item::is_empty(src) { return; }
    let cnt = if req_cnt > src.count { src.count } else { req_cnt };
    var dst = get_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot);
    if item::is_empty(dst) {
        var moved = src;
        moved.count = cnt;
        set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, moved);
        if cnt == src.count {
            set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack());
        } else {
            src.count -= cnt;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, src);
        }
        return;
    }
    if dst.item_id == src.item_id {
        let max_st = item::props(src.item_id).max_stack;
        if dst.count < max_st {
            let space = max_st - dst.count;
            let mv = if cnt > space { space } else { cnt };
            dst.count += mv;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, dst);
            if mv == src.count {
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack());
            } else {
                src.count -= mv;
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, src);
            }
        }
        return;
    }
    if cnt == src.count {
        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, dst);
        set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, src);
    }
}

fn apply_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    var touched_cid:  u8[..16] = [];
    var touched_slot: u8[..16] = [];
    for act in req.actions {
        let src_i = bedrock_internal_slot(act.src.container_id, act.src.slot);
        let dst_i = bedrock_internal_slot(act.dst.container_id, act.dst.slot);
        if act.kind == bedrock_packets::STACK_ACT_TAKE || act.kind == bedrock_packets::STACK_ACT_PLACE {
            move_bedrock_stacks(s, peer_idx, pmgr, pidx, src_i, dst_i, act.count);
            if touched_cid.len < 16 {
                touched_cid.push(act.src.container_id);
                touched_slot.push(act.src.slot);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.dst.container_id);
                touched_slot.push(act.dst.slot);
            }
        } else if act.kind == bedrock_packets::STACK_ACT_SWAP {
            if src_i >= 0 && dst_i >= 0 && src_i != dst_i {
                let s_st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                let d_st = get_bedrock_slot(s, peer_idx, pmgr, pidx, dst_i);
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, d_st);
                set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_i, s_st);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.src.container_id);
                touched_slot.push(act.src.slot);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.dst.container_id);
                touched_slot.push(act.dst.slot);
            }
        } else if act.kind == bedrock_packets::STACK_ACT_DROP {
            if src_i >= 0 && act.count > 0 {
                var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                if !item::is_empty(st) {
                    let dcnt = if act.count > st.count { st.count } else { act.count };
                    var drop_st = st;
                    drop_st.count = dcnt;
                    let p = pmgr.players[pidx];
                    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
                    if dcnt >= st.count {
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, item::empty_stack());
                    } else {
                        st.count -= dcnt;
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, st);
                    }
                }
                if touched_cid.len < 16 {
                    touched_cid.push(act.src.container_id);
                    touched_slot.push(act.src.slot);
                }
            }
        } else if act.kind == bedrock_packets::STACK_ACT_DESTROY || act.kind == bedrock_packets::STACK_ACT_CONSUME {
            if src_i >= 0 && act.count > 0 {
                var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                if !item::is_empty(st) {
                    if act.count >= st.count {
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, item::empty_stack());
                    } else {
                        st.count -= act.count;
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, st);
                    }
                }
                if touched_cid.len < 16 {
                    touched_cid.push(act.src.container_id);
                    touched_slot.push(act.src.slot);
                }
            }
        }
    }
    var rslots: bedrock_packets::StackRespSlot[>..] = [];
    for ti in touched_cid.len {
        let cid = touched_cid[ti];
        let sl = touched_slot[ti];
        let islot = bedrock_internal_slot(cid, sl);
        let st = get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
        let nid: i32 = if !item::is_empty(st) && islot >= 0 { (islot as i32) + 1 } else { 0 };
        rslots.push(bedrock_packets::StackRespSlot { container_id: cid, slot: sl, count: st.count, stack_net_id: nid });
    }
    var resp: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(resp, req.request_id, rslots);
    send_reliable(s, peer_idx, resp);
}

fn handle_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    var reqs: bedrock_packets::StackRequest[>..] = [];
    if !bedrock_packets::decode_item_stack_requests(body, reqs) { return; }
    for req in reqs {
        apply_item_stack_request(s, peer_idx, pidx, req, pmgr, drop_store);
    }
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
}

fn try_eat_bedrock_food(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    let pr = item::props(held.item_id);
    if pr.food_points <= 0 { return false; }
    let always = item::always_edible(held.item_id);
    if pmgr.players[pidx].gamemode != 1 && !always && pmgr.players[pidx].hunger_state.food >= 20 { return false; }
    hunger::eat(pmgr.players[pidx].hunger_state, pr.food_points, pr.food_saturation);
    if held.item_id == item::id_by_name("golden_apple") || held.item_id == item::id_by_name("enchanted_golden_apple") {
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_REGENERATION, 1, 100);
    }
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        var spkt: u8[>..] = [];
        let rem = pmgr.players[pidx].inventory[hslot];
        bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, rem.item_id, rem.count);
        send_reliable(s, peer_idx, spkt);
    }
    var attrs: u8[>..] = [];
    let ep = pmgr.players[pidx];
    bedrock_packets::encode_update_attributes(
        attrs,
        ep.entity_id as! u64,
        ep.health,
        ep.max_health,
        ep.hunger_state.food,
        ep.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, attrs);
    return true;
}
