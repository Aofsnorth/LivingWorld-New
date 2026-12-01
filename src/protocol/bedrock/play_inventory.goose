// Bedrock Edition Protocol 2225 inventory, stack requests, food consumption, and shared play helpers.
namespace bedrock_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import gameplay.crafting;
import gameplay.container;
import gameplay.experience;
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

fn broadcast_player_build_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    pmgr.players[pidx].pending_swing = true;
    var an_pkt: u8[>..] = [];
    bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
    broadcast_game_packet_except(s, peer_idx, an_pkt);
}

fn broadcast_bedrock_equipment(s: Server&, peer_idx: i64, p: player::Player&) {
    let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
    let hst = p.inventory[hs];
    var eq_pkt: u8[>..] = [];
    bedrock_packets::encode_mob_equipment(eq_pkt, p.entity_id as! u64, hst.item_id, hst.count, hs, hs, 0);
    broadcast_game_packet_except(s, peer_idx, eq_pkt);
    let off = player::offhand_item(p);
    var off_pkt: u8[>..] = [];
    bedrock_packets::encode_mob_equipment(off_pkt, p.entity_id as! u64, off.item_id, off.count, 0, 0, 119);
    broadcast_game_packet_except(s, peer_idx, off_pkt);
    var arm_pkt: u8[>..] = [];
    bedrock_packets::encode_mob_armour_equipment(
        arm_pkt,
        p.entity_id as! u64,
        p.inventory[39].item_id,
        p.inventory[38].item_id,
        p.inventory[37].item_id,
        p.inventory[36].item_id,
    );
    broadcast_game_packet_except(s, peer_idx, arm_pkt);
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
    let net_id: i32 = if !item::is_empty(st) { (hslot as! i32) + 1 } else { 0 };
    let dmg:    i32 = if st.durability > 0 { st.durability } else { 0 };
    var spkt: u8[>..] = [];
    bedrock_packets::encode_inventory_slot_damaged(spkt, 0, hslot as! u32, st.item_id, st.count, net_id, dmg);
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
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        pmgr.players[pidx].attack_ticks = 0;
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
}

fn bedrock_internal_slot(cid: u8, slot: u8) -> i64 {
    if cid == bedrock_packets::CONTAINER_HOTBAR
        || cid == bedrock_packets::CONTAINER_INVENTORY
        || cid == bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY
        || cid == bedrock_packets::CONTAINER_COMBINED {
        if slot < 36 { return slot; }
    } else if cid == bedrock_packets::CONTAINER_ARMOR {
        if slot < 4 { return 39 - slot; }
    } else if cid == bedrock_packets::CONTAINER_OFFHAND {
        return player::SLOT_OFFHAND_LEGACY;
    } else if cid == bedrock_packets::CONTAINER_CURSOR {
        return 50;
    } else if cid == bedrock_packets::CONTAINER_CRAFTING_INPUT {
        // 2x2 inventory grid: slots 28..31 -> 60..63; 3x3 crafting table grid: slots 32..40 -> 60..68.
        if slot >= 28 && slot <= 31 { return 60 + ((slot - 28) as i64); }
        if slot >= 32 && slot <= 40 { return 60 + ((slot - 32) as i64); }
        if slot < 9 { return 60 + (slot as i64); }
    } else if cid == bedrock_packets::CONTAINER_CREATED_OUTPUT {
        return 70;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_INGREDIENT
        || cid == bedrock_packets::CONTAINER_BLAST_FURNACE_INGREDIENT
        || cid == bedrock_packets::CONTAINER_SMOKER_INGREDIENT {
        return 80;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_FUEL {
        return 81;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_RESULT {
        return 82;
    } else if cid == bedrock_packets::CONTAINER_LEVEL_ENTITY
        || cid == bedrock_packets::CONTAINER_BARREL
        || cid == bedrock_packets::CONTAINER_SHULKER_BOX {
        if slot < 27 { return 100 + (slot as i64); }
    }
    return -1;
}

fn award_bedrock_furnace_xp(
    s:          Server&,
    peer_idx:   i64,
    p:          player::Player&,
    containers: container::Store&,
    fidx:       i64,
    r:          rng&,
    tick:       u64,
) {
    let gained = container::extract_furnace_xp(containers, fidx, r);
    if gained <= 0 { return; }
    let prev_lvl = p.xp_state.level;
    p.xp_state = experience::add_points(p.xp_state, gained);
    let xs = p.xp_state;
    var xpkt: u8[>..] = [];
    bedrock_packets::encode_update_xp_attributes(xpkt, p.entity_id as! u64, xs.level, xs.progress, tick);
    send_reliable(s, peer_idx, xpkt);
    let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
    let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
    var xsnd: u8[>..] = [];
    bedrock_packets::encode_play_sound(xsnd, sname, p.x as f32, p.y as f32, p.z as f32, svol, 1.0);
    send_reliable(s, peer_idx, xsnd);
}

fn open_bedrock_chest_idx(s: Server&, peer_idx: i64, containers: container::Store&) -> i64 {
    if s.peers[peer_idx].open_window_id != 1 { return -1; }
    return container::find_chest(
        containers,
        s.peers[peer_idx].open_bx,
        s.peers[peer_idx].open_by,
        s.peers[peer_idx].open_bz,
    );
}

fn open_bedrock_furnace_idx(s: Server&, peer_idx: i64, containers: container::Store&) -> i64 {
    if s.peers[peer_idx].open_window_id != 2 { return -1; }
    return container::find_furnace(
        containers,
        s.peers[peer_idx].open_bx,
        s.peers[peer_idx].open_by,
        s.peers[peer_idx].open_bz,
    );
}

fn get_bedrock_slot_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    islot:      i64,
    containers: container::Store&,
) -> item::ItemStack {
    if islot >= 100 && islot < 127 {
        let cidx = open_bedrock_chest_idx(s, peer_idx, containers);
        if cidx < 0 { return item::empty_stack(); }
        return containers.chests[cidx].slots[islot - 100];
    }
    if islot >= 80 && islot <= 82 {
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx < 0 { return item::empty_stack(); }
        if islot == 80 { return containers.furnaces[fidx].input; }
        if islot == 81 { return containers.furnaces[fidx].fuel; }
        return containers.furnaces[fidx].output;
    }
    return get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
}

fn set_bedrock_slot_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    islot:      i64,
    st:         item::ItemStack,
    containers: container::Store&,
) {
    if islot >= 100 && islot < 127 {
        let cidx = open_bedrock_chest_idx(s, peer_idx, containers);
        if cidx < 0 { return; }
        let clean = if st.item_id == 0 || st.count == 0 { item::empty_stack() } else { st };
        containers.chests[cidx].slots[islot - 100] = clean;
        containers.dirty = true;
        if s.pending_container_slots.len < 32 {
            s.pending_container_slots.push(BedrockContainerSlotRelay {
                bx:    s.peers[peer_idx].open_bx,
                by:    s.peers[peer_idx].open_by,
                bz:    s.peers[peer_idx].open_bz,
                slot:  (islot - 100) as i32,
                stack: clean,
            });
        }
        return;
    }
    if islot >= 80 && islot <= 82 {
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx < 0 { return; }
        let clean = if st.item_id == 0 || st.count == 0 { item::empty_stack() } else { st };
        if islot == 80 {
            containers.furnaces[fidx].input = clean;
        } else if islot == 81 {
            containers.furnaces[fidx].fuel = clean;
        } else {
            containers.furnaces[fidx].output = clean;
        }
        containers.dirty = true;
        return;
    }
    set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, st);
}

fn get_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64) -> item::ItemStack {
    if islot == 50 { return s.peers[peer_idx].cursor_item; }
    if islot >= 60 && islot < 69 { return s.peers[peer_idx].craft_grid[islot - 60]; }
    if islot == 70 { return s.peers[peer_idx].created_output; }
    if islot >= 0 && islot < player::INVENTORY_SIZE { return pmgr.players[pidx].inventory[islot]; }
    return item::empty_stack();
}

fn set_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64, st: item::ItemStack) {
    let clean = if st.item_id == 0 || st.count == 0 { item::empty_stack() } else { st };
    if islot == 50 {
        s.peers[peer_idx].cursor_item = clean;
    } else if islot >= 60 && islot < 69 {
        s.peers[peer_idx].craft_grid[islot - 60] = clean;
    } else if islot == 70 {
        s.peers[peer_idx].created_output = clean;
    } else if islot >= 0 && islot < player::INVENTORY_SIZE {
        let hs: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
        let prev = pmgr.players[pidx].inventory[islot];
        pmgr.players[pidx].inventory[islot] = clean;
        if islot == hs && (prev.item_id != clean.item_id || prev.count != clean.count) {
            pmgr.players[pidx].attack_ticks = 0;
        }
    }
}

fn record_touched_slot(touched_cid: u8[..32]&, touched_slot: u8[..32]&, cid: u8, slot: u8) {
    if cid == bedrock_packets::CONTAINER_CREATED_OUTPUT { return; }
    for i in touched_cid.len {
        if touched_cid[i] == cid && touched_slot[i] == slot { return; }
    }
    if touched_cid.len < 32 {
        touched_cid.push(cid);
        touched_slot.push(slot);
    }
}

fn bedrock_armor_slot_for_item(item_id: u16) -> i64 {
    if item_id == item::ITEM_AIR { return -1; }
    let nm = item::props(item_id).name;
    if name_ends_with(nm, "_helmet") || nm == "minecraft:turtle_helmet" || nm == "minecraft:carved_pumpkin" {
        return player::SLOT_HELMET;
    }
    if name_ends_with(nm, "_chestplate") || nm == "minecraft:elytra" {
        return player::SLOT_CHESTPLATE;
    }
    if name_ends_with(nm, "_leggings") {
        return player::SLOT_LEGGINGS;
    }
    if name_ends_with(nm, "_boots") {
        return player::SLOT_BOOTS;
    }
    return -1;
}

fn bedrock_can_place_in_armor_slot(inv_idx: i64, item_id: u16) -> bool {
    if inv_idx < player::SLOT_BOOTS || inv_idx > player::SLOT_HELMET { return true; }
    if item_id == item::ITEM_AIR { return true; }
    return bedrock_armor_slot_for_item(item_id) == inv_idx;
}

fn move_bedrock_stacks_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    src_slot:   i64,
    dst_slot:   i64,
    req_cnt:    u8,
    containers: container::Store&,
) -> bool {
    if src_slot < 0 || dst_slot < 0 || src_slot == dst_slot || req_cnt == 0 { return false; }
    // Furnace output slot (82) and created/creative output slot (70) are take-only
    if dst_slot == 82 || dst_slot == 70 { return false; }
    var src = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, containers);
    if item::is_empty(src) { return false; }
    if !bedrock_can_place_in_armor_slot(dst_slot, src.item_id) { return false; }
    let cnt = if req_cnt > src.count { src.count } else { req_cnt };
    var dst = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, containers);
    if item::is_empty(dst) {
        var moved = src;
        moved.count = cnt;
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, moved, containers);
        if cnt == src.count {
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack(), containers);
        } else {
            src.count -= cnt;
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, src, containers);
        }
        return true;
    }
    if dst.item_id == src.item_id && dst.durability == src.durability {
        let max_st = item::props(src.item_id).max_stack;
        if dst.count < max_st {
            let space = max_st - dst.count;
            let mv = if cnt > space { space } else { cnt };
            dst.count += mv;
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, dst, containers);
            if mv == src.count {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack(), containers);
            } else {
                src.count -= mv;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, src, containers);
            }
            return true;
        }
        return false;
    }
    if cnt == src.count && src_slot != 82 && src_slot != 70 {
        if !bedrock_can_place_in_armor_slot(src_slot, dst.item_id) { return false; }
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, dst, containers);
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, src, containers);
        return true;
    }
    return false;
}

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
            if ok_rec && out_id != 0 && out_cnt > 0 {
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
            if src_i == 82 {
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
            if src_i == 70 {
                if !item::is_empty(s_st) && dst_i != 82 {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == 70 {
                if !item::is_empty(d_st) && src_i != 82 {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if src_i == 82 {
                if !item::is_empty(s_st) && item::is_empty(d_st) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                    took_furnace_output = true;
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == 82 {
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
            if src_i == 82 {
                took_furnace_output = true;
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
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
        var err_resp: u8[>..] = [];
        bedrock_packets::encode_item_stack_response_err(err_resp, req.request_id);
        send_reliable(s, peer_idx, err_resp);
        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        return;
    }
    if took_furnace_output {
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx >= 0 {
            award_bedrock_furnace_xp(s, peer_idx, pmgr.players[pidx], containers, fidx, r, tick);
        }
    }
    var rslots: bedrock_packets::StackRespSlot[>..] = [];
    for ti in touched_cid.len {
        let cid = touched_cid[ti];
        let sl = touched_slot[ti];
        let islot = bedrock_internal_slot(cid, sl);
        let st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, islot, containers);
        let nid: i32 = if !item::is_empty(st) && islot >= 0 { (islot as i32) + 1 } else { 0 };
        rslots.push(bedrock_packets::StackRespSlot { container_id: cid, slot: sl, count: st.count, stack_net_id: nid });
    }
    var resp: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(resp, req.request_id, rslots);
    send_reliable(s, peer_idx, resp);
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
    var reqs: bedrock_packets::StackRequest[>..] = [];
    if !bedrock_packets::decode_item_stack_requests(body, reqs) { return; }
    for req in reqs {
        apply_item_stack_request_in_world(s, peer_idx, pidx, req, pmgr, drop_store, containers, w.rng_state, w.age as! u64);
    }
    // Sync held/offhand/armor items visually without sending full InventoryContent (which resets crafting/cursor state).
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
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
            if hslot == pmgr.players[pidx].selected_slot {
                pmgr.players[pidx].attack_ticks = 0;
            }
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    var attrs: u8[>..] = [];
    let ep = pmgr.players[pidx];
    bedrock_packets::encode_update_vitals_attributes(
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

// Convert a canonical block state ID into the canonical item ID yielded by vanilla Middle-Click Pick Block.
fn bedrock_pick_block_item(block_state: u16) -> u16 {
    if blocks::is_air_like(block_state) || blocks::is_liquid(block_state) {
        return item::ITEM_AIR;
    }
    let self_item = loot::c_block_self_item(block_state);
    if self_item != item::ITEM_AIR {
        return self_item;
    }
    var bname: u8[>..] = [];
    blocks::append_name(block_state, bname);
    let direct = item::id_by_name(bname);
    if direct != item::ITEM_AIR {
        return direct;
    }
    // Common vanilla wall/crop/redstone block -> item mappings where block name differs from item name.
    if bname == "minecraft:wall_torch" { return item::id_by_name("minecraft:torch"); }
    if bname == "minecraft:soul_wall_torch" { return item::id_by_name("minecraft:soul_torch"); }
    if bname == "minecraft:redstone_wall_torch" { return item::id_by_name("minecraft:redstone_torch"); }
    if bname == "minecraft:redstone_wire" { return item::id_by_name("minecraft:redstone"); }
    if bname == "minecraft:tripwire" { return item::id_by_name("minecraft:string"); }
    if bname == "minecraft:wheat" { return item::id_by_name("minecraft:wheat_seeds"); }
    if bname == "minecraft:carrots" { return item::id_by_name("minecraft:carrot"); }
    if bname == "minecraft:potatoes" { return item::id_by_name("minecraft:potato"); }
    if bname == "minecraft:beetroots" { return item::id_by_name("minecraft:beetroot_seeds"); }
    if bname == "minecraft:sweet_berry_bush" { return item::id_by_name("minecraft:sweet_berries"); }
    if bname == "minecraft:cocoa" { return item::id_by_name("minecraft:cocoa_beans"); }
    if bname == "minecraft:bamboo_sapling" { return item::id_by_name("minecraft:bamboo"); }
    if bname == "minecraft:kelp_plant" { return item::id_by_name("minecraft:kelp"); }
    if bname == "minecraft:powder_snow" { return item::id_by_name("minecraft:powder_snow_bucket"); }
    return item::ITEM_AIR;
}

fn sync_inv_slot_to_peer(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, slot: i64) {
    if slot < 0 || slot >= 36 { return; }
    let st = pmgr.players[pidx].inventory[slot];
    let net_id: i32 = if !item::is_empty(st) { (slot as i32) + 1 } else { 0 };
    let dmg:    i32 = if st.durability > 0 { st.durability } else { 0 };
    var spkt: u8[>..] = [];
    bedrock_packets::encode_inventory_slot_damaged(spkt, 0, slot as! u32, st.item_id, st.count, net_id, dmg);
    send_reliable(s, peer_idx, spkt);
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
            var eq_self: u8[>..] = [];
            bedrock_packets::encode_mob_equipment_damaged(
                eq_self,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                hi as u8,
                hi as u8,
                0,
            );
            send_reliable(s, peer_idx, eq_self);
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
            var eq_self: u8[>..] = [];
            bedrock_packets::encode_mob_equipment_damaged(
                eq_self,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                target_slot as u8,
                target_slot as u8,
                0,
            );
            send_reliable(s, peer_idx, eq_self);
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
    var eq_self: u8[>..] = [];
    bedrock_packets::encode_mob_equipment(
        eq_self,
        pmgr.players[pidx].entity_id as! u64,
        picked_id,
        1,
        target_slot as u8,
        target_slot as u8,
        0,
    );
    send_reliable(s, peer_idx, eq_self);
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
}
