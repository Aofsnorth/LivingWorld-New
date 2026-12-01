// Java Edition Play-state action dispatcher, held-slot, respawn, keep-alive, and pick-block handlers.
namespace java_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.permission;
import gameplay.container;
import world.world;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.respawn;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_enchant;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_containers;
import protocol.java.play_actions_chat;
import protocol.java.play_actions_combat;
import protocol.java.play_actions_vehicles;

const CLIENT_CMD_PERFORM_RESPAWN: i32 = 0;

fn handle_play_actions(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if pid == java_packets::SB_PLAY_CONTAINER_CLOSE {
        close_open_barrel_for_conn(s, c, w);
        handle_container_close(c, pmgr, drop_store);
    } else if pid == java_packets::SB_PLAY_CONTAINER_BTN_CLICK {
        handle_container_btn_click(c, payload, w, pmgr);
    } else if pid == java_packets::SB_PLAY_CONTAINER_CLICK {
        handle_container_click(s, c, payload, w, pmgr, drop_store, containers);
    } else if pid == java_packets::SB_PLAY_SET_CREATIVE_SLOT {
        handle_set_creative_slot(c, payload, pmgr, drop_store);
    } else if pid == java_packets::SB_PLAY_CHAT_MSG {
        handle_java_chat_msg(s, c, payload);
    } else if pid == java_packets::SB_PLAY_CHAT_CMD || pid == java_packets::SB_PLAY_CHAT_CMD_SIGNED {
        handle_java_chat_cmd(s, c, payload, w, pmgr, perms, mobs);
    } else if pid == java_packets::SB_PLAY_ATTACK {
        handle_java_attack(s, c, payload, w, pmgr, drop_store, mobs);
    } else if pid == java_packets::SB_PLAY_USE_ITEM {
        handle_java_use_item(s, c, w, pmgr, drop_store);
    } else if pid == java_packets::SB_PLAY_PUNCH {
        handle_java_punch(s, c, payload, pmgr);
    } else if pid == java_packets::SB_PLAY_CLIENT_CMD {
        let action, _, ok = codec::read_i32(payload, 0);
        if ok && action == CLIENT_CMD_PERFORM_RESPAWN && (!pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].health <= 0.0) {
            begin_player_respawn(s, c, w, pmgr, perms);
        }
    } else if pid == java_packets::SB_PLAY_SET_HELD {
        let slot, ok = binary::read_i16be(payload, 0);
        if ok && slot >= 0 && slot < player::HOTBAR_SIZE {
            if pmgr.players[c.player_idx].selected_slot != slot as u8 {
                pmgr.players[c.player_idx].attack_ticks = -1;
            }
            pmgr.players[c.player_idx].selected_slot = slot as u8;
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot as i64]);
            broadcast_play_except(s, c.fd, eq);
        }
    } else if pid == java_packets::SB_PLAY_INTERACT {
        handle_java_entity_interact(s, c, payload, pmgr, mobs);
    } else if pid == java_packets::SB_PLAY_MOVE_VEHICLE {
        handle_java_move_vehicle(s, c, payload, pmgr, mobs);
    } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
        handle_java_vehicle_jump(s, c, payload, pmgr, mobs);
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        handle_java_vehicle_input(s, c, payload, w, pmgr, mobs);
    } else if pid == java_packets::SB_PLAY_PICK_ITEM_FROM_BLOCK {
        handle_java_pick_block(s, c, payload, w, pmgr);
    } else if pid == java_packets::SB_PLAY_KEEP_ALIVE {
        c.keep_alive_tick = s.tick_count;
    }
}

fn block_name_to_pick_item_id(bname: const u8[:]) -> u16 {
    let direct = item::id_by_name(bname);
    if direct != item::ITEM_AIR { return direct; }
    if bname == "minecraft:water" { return item::id_by_name("minecraft:water_bucket"); }
    if bname == "minecraft:lava" { return item::id_by_name("minecraft:lava_bucket"); }
    if bname == "minecraft:wheat" { return item::id_by_name("minecraft:wheat_seeds"); }
    if bname == "minecraft:carrots" { return item::id_by_name("minecraft:carrot"); }
    if bname == "minecraft:potatoes" { return item::id_by_name("minecraft:potato"); }
    if bname == "minecraft:beetroots" { return item::id_by_name("minecraft:beetroot_seeds"); }
    if bname == "minecraft:redstone_wire" { return item::id_by_name("minecraft:redstone"); }
    if bname == "minecraft:wall_torch" { return item::id_by_name("minecraft:torch"); }
    if bname == "minecraft:soul_wall_torch" { return item::id_by_name("minecraft:soul_torch"); }
    if bname == "minecraft:redstone_wall_torch" { return item::id_by_name("minecraft:redstone_torch"); }
    if bname == "minecraft:farmland" { return item::id_by_name("minecraft:dirt"); }
    return item::ITEM_AIR;
}

fn handle_java_pick_block(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
) {
    if payload.len < 8 { return; }
    let packed, ok = binary::read_u64be(payload, 0);
    if !ok { return; }
    let bx, by, bz = codec::unpack_pos(packed);
    let blk = world::get_block(w, bx, by, bz);
    if blocks::is_air(blk) { return; }
    var bname: u8[>..] = [];
    blocks::append_name(blk, bname);
    let item_id = block_name_to_pick_item_id(bname);
    if item_id == item::ITEM_AIR { return; }

    // 1. If already in hotbar (0..8), select that slot and notify client + equipment observers.
    for i in player::HOTBAR_SIZE {
        if !item::is_empty(pmgr.players[c.player_idx].inventory[i])
            && pmgr.players[c.player_idx].inventory[i].item_id == item_id {
            if pmgr.players[c.player_idx].selected_slot != (i as u8) {
                pmgr.players[c.player_idx].attack_ticks = 0;
            }
            pmgr.players[c.player_idx].selected_slot = i as u8;
            var hp: u8[>..] = [];
            java_packets::encode_set_held_slot(hp, i as i32);
            send_conn(c, hp);
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[i]);
            broadcast_play_except(s, c.fd, eq);
            return;
        }
    }

    // 2. Creative mode: place 1 of that item in an empty hotbar slot or current selected_slot.
    if pmgr.players[c.player_idx].gamemode == GM_CREATIVE {
        var hslot: i64 = if pmgr.players[c.player_idx].selected_slot < player::HOTBAR_SIZE { pmgr.players[c.player_idx].selected_slot } else { 0 };
        for i in player::HOTBAR_SIZE {
            if item::is_empty(pmgr.players[c.player_idx].inventory[i]) {
                hslot = i;
                break;
            }
        }
        pmgr.players[c.player_idx].inventory[hslot] = item::ItemStack { item_id: item_id, count: 1 };
        pmgr.players[c.player_idx].selected_slot = hslot as u8;
        pmgr.players[c.player_idx].attack_ticks = 0;
        var pkt: u8[>..] = [];
        java_packets::encode_set_container_slot_stack(pkt, 0, 1, (36 + hslot) as i16, pmgr.players[c.player_idx].inventory[hslot]);
        java_packets::encode_set_held_slot(pkt, hslot as i32);
        send_conn(c, pkt);
        var eq: u8[>..] = [];
        java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[hslot]);
        broadcast_play_except(s, c.fd, eq);
        return;
    }

    // 3. Survival/Adventure mode: if item is in main inventory (9..35), swap with selected hotbar slot.
    let hslot: i64 = if pmgr.players[c.player_idx].selected_slot < player::HOTBAR_SIZE { pmgr.players[c.player_idx].selected_slot } else { 0 };
    for i in player::HOTBAR_SIZE..player::MAIN_INVENTORY_SIZE {
        if !item::is_empty(pmgr.players[c.player_idx].inventory[i])
            && pmgr.players[c.player_idx].inventory[i].item_id == item_id {
            let tmp = pmgr.players[c.player_idx].inventory[hslot];
            pmgr.players[c.player_idx].inventory[hslot] = pmgr.players[c.player_idx].inventory[i];
            pmgr.players[c.player_idx].inventory[i] = tmp;
            pmgr.players[c.player_idx].attack_ticks = 0;
            var pkt: u8[>..] = [];
            java_packets::encode_set_container_slot_stack(pkt, 0, 1, (36 + hslot) as i16, pmgr.players[c.player_idx].inventory[hslot]);
            java_packets::encode_set_container_slot_stack(pkt, 0, 1, i as i16, pmgr.players[c.player_idx].inventory[i]);
            send_conn(c, pkt);
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[hslot]);
            broadcast_play_except(s, c.fd, eq);
            return;
        }
    }
}
