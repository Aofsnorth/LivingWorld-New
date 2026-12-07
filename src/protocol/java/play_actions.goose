// Java Edition Play-state action dispatcher, held-slot, respawn, keep-alive, and pick-block handlers.
namespace java_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.permission;
import gameplay.container;
import gameplay.anticheat;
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

var g_pa_pkt: u8[>..] = [];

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
    if pid == java_packets::SB_PLAY_KEEP_ALIVE {
        c.keep_alive_tick = s.tick_count;
    } else if pid == java_packets::SB_PLAY_SET_HELD {
        let pidx = c.player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let slot, ok = binary::read_i16be(payload, 0);
        if ok && slot >= 0 && slot < player::HOTBAR_SIZE {
            let p .= pmgr.players[pidx];
            if p.selected_slot != slot as u8 {
                p.attack_ticks = -1;
            }
            p.selected_slot = slot as u8;
            g_pa_pkt.clear();
            java_packets::encode_set_equipment(g_pa_pkt, p.entity_id, 0, p.inventory[slot as i64]);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pa_pkt);
        }
    } else if pid == java_packets::SB_PLAY_CONTAINER_CLOSE {
        close_open_barrel_for_conn(s, c, w, pmgr);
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
        let pidx = c.player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let action, _, ok = codec::read_i32(payload, 0);
        if ok && action == CLIENT_CMD_PERFORM_RESPAWN && (!pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0) {
            begin_player_respawn(s, c, w, pmgr, perms);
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

fn pick_block_in_reach(p: player::Player&, bx: i32, by: i32, bz: i32) -> bool {
    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let ex = p.x;
    let ey = p.y + eye_off;
    let ez = p.z;
    let min_x = bx + 0.0;
    let max_x = bx + 1.0;
    let min_y = by + 0.0;
    let max_y = by + 1.0;
    let min_z = bz + 0.0;
    let max_z = bz + 1.0;
    let cx = if ex < min_x { min_x } else if ex > max_x { max_x } else { ex };
    let cy = if ey < min_y { min_y } else if ey > max_y { max_y } else { ey };
    let cz = if ez < min_z { min_z } else if ez > max_z { max_z } else { ez };
    let dx = cx - ex;
    let dy = cy - ey;
    let dz = cz - ez;
    // Vanilla Java 26.3 ServerPlayer.canInteractWithBlock(pos, 1.0):
    // Creative BLOCK_INTERACTION_RANGE (5.0) + 1.0 = 6.0; Survival/Adventure (4.5) + 1.0 = 5.5.
    // Strict `<` also rejects NaN and +/-Inf player coordinates.
    let max_range = if p.gamemode == GM_CREATIVE { 6.0 } else { 5.5 };
    return dx * dx + dy * dy + dz * dz < max_range * max_range;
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
    let bx, by, bz = codec::unpack_pos(packed);
    let min_y = if p.dim == world::DIM_NETHER || p.dim == world::DIM_END { 0 } else { -64 };
    let max_y = if p.dim == world::DIM_NETHER { 127 } else if p.dim == world::DIM_END { 255 } else { 319 };
    if by < min_y || by > max_y { return; }
    if !pick_block_in_reach(p, bx, by, bz) { return; }
    let blk, loaded = world::get_block_if_loaded_dim(w, p.dim, bx, by, bz);
    if !loaded || blocks::is_air(blk) { return; }
    let item_id = block_name_to_pick_item_id(blocks::props(blk).name);
    if item_id == item::ITEM_AIR { return; }
    // 1. If already in hotbar (0..8), select that slot and notify client + equipment observers.
    for i in player::HOTBAR_SIZE {
        if !item::is_empty(p.inventory[i]) && p.inventory[i].item_id == item_id {
            if p.selected_slot != (i as u8) {
                p.attack_ticks = 0;
            }
            p.selected_slot = i as u8;
            g_pa_pkt.clear();
            java_packets::encode_set_held_slot(g_pa_pkt, i as i32);
            send_conn(c, g_pa_pkt);
            g_pa_pkt.clear();
            java_packets::encode_set_equipment(g_pa_pkt, p.entity_id, 0, p.inventory[i]);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pa_pkt);
            return;
        }
    }

    // 2. Creative mode: place 1 of that item in an empty hotbar slot or current selected_slot.
    if p.gamemode == GM_CREATIVE {
        var hslot: i64 = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot } else { 0 };
        for i in player::HOTBAR_SIZE {
            if item::is_empty(p.inventory[i]) {
                hslot = i;
                break;
            }
        }
        p.inventory[hslot] = item::ItemStack { item_id: item_id, count: 1 };
        p.selected_slot = hslot as u8;
        p.attack_ticks = 0;
        g_pa_pkt.clear();
        java_packets::encode_set_container_slot_stack(g_pa_pkt, 0, 1, (36 + hslot) as i16, p.inventory[hslot]);
        java_packets::encode_set_held_slot(g_pa_pkt, hslot as i32);
        send_conn(c, g_pa_pkt);
        g_pa_pkt.clear();
        java_packets::encode_set_equipment(g_pa_pkt, p.entity_id, 0, p.inventory[hslot]);
        broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pa_pkt);
        return;
    }

    // 3. Survival/Adventure mode: if item is in main inventory (9..35), swap with selected hotbar slot.
    let hslot: i64 = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot } else { 0 };
    for i in player::HOTBAR_SIZE..player::MAIN_INVENTORY_SIZE {
        if !item::is_empty(p.inventory[i]) && p.inventory[i].item_id == item_id {
            let tmp = p.inventory[hslot];
            p.inventory[hslot] = p.inventory[i];
            p.inventory[i] = tmp;
            p.attack_ticks = 0;
            g_pa_pkt.clear();
            java_packets::encode_set_container_slot_stack(g_pa_pkt, 0, 1, (36 + hslot) as i16, p.inventory[hslot]);
            java_packets::encode_set_container_slot_stack(g_pa_pkt, 0, 1, i as i16, p.inventory[i]);
            send_conn(c, g_pa_pkt);
            g_pa_pkt.clear();
            java_packets::encode_set_equipment(g_pa_pkt, p.entity_id, 0, p.inventory[hslot]);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pa_pkt);
            return;
        }
    }
}
