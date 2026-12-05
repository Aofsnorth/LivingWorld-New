// Bedrock Edition Protocol 2225 container opening, workstations, bells, functional blocks, and redstone interactions.
namespace bedrock_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import gameplay.container;
import world.world;
import world.weather;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.sound;
import command.state.advancement;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_blocks_rules;

// Module-level reusable non-aliasing scratch buffers for Bedrock block interaction hot paths.
var g_bint_pkt:       u8[>..]  = [];
var g_bint_name:      u8[>..]  = [];
var g_bint_state:     u8[>..]  = [];
var g_bint_near_blks: u16[>..] = [];

fn try_open_bedrock_container_or_bed(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
    containers: container::Store&,
) -> bool {
    if pmgr.players[pidx].sneaking { return false; }
    g_bint_name.clear();
    blocks::append_name(target_blk, g_bint_name);
    let is_shulker = g_bint_name.len >= 11 && g_bint_name[g_bint_name.len - 11..] == "shulker_box";
    if target_blk == blocks::CHEST
        || g_bint_name == "minecraft:chest"
        || g_bint_name == "minecraft:trapped_chest"
        || g_bint_name == "minecraft:barrel"
        || g_bint_name == "minecraft:ender_chest"
        || is_shulker {
        let existed = container::find_chest(containers, bx, by, bz) >= 0;
        let cidx = container::ensure_chest(containers, bx, by, bz);
        if !existed && g_bint_name != "minecraft:ender_chest" && !is_shulker {
            g_bint_near_blks.clear();
            var dy: i32 = -2;
            while dy <= 1 {
                var dz: i32 = -2;
                while dz <= 2 {
                    var dx: i32 = -2;
                    while dx <= 2 {
                        if dx != 0 || dy != 0 || dz != 0 {
                            g_bint_near_blks.push(world::get_block(w, bx + dx, by + dy, bz + dz));
                        }
                        dx++;
                    }
                    dz++;
                }
                dy++;
            }
            let skind = container::classify_structure_chest_kind(g_bint_near_blks, by);
            container::populate_structure_chest_loot(containers.chests[cidx], skind, w.seed as! u64);
            containers.dirty = true;
        }
        s.peers[peer_idx].open_window_id = WINDOW_ID_CHEST;
        s.peers[peer_idx].open_container_type = CONTAINER_TYPE_CHEST;
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        resync_block_to_peer(s, peer_idx, w, bx, by, bz);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_CHEST, CONTAINER_TYPE_CHEST, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        var c_ids: u16[27] = [0; 27];
        var c_cnt: u8[27]  = [0; 27];
        var c_dmg: i16[27] = [0; 27];
        for si in 27 {
            let st = containers.chests[cidx].slots[si];
            c_ids[si] = st.item_id;
            c_cnt[si] = st.count;
            c_dmg[si] = st.durability;
        }
        g_bint_pkt.clear();
        bedrock_packets::encode_inventory_content_damaged(g_bint_pkt, WINDOW_ID_CHEST, c_ids, c_cnt, c_dmg, BEDROCK_SLOT_CHEST_BASE as i32);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if target_blk == blocks::CRAFTING_TABLE || g_bint_name == "minecraft:crafting_table" {
        s.peers[peer_idx].inv_opened = true;
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_CRAFTING, CONTAINER_TYPE_WORKBENCH, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if target_blk == blocks::FURNACE
        || target_blk == blocks::FURNACE_LIT
        || g_bint_name == "minecraft:furnace"
        || g_bint_name == "minecraft:blast_furnace"
        || g_bint_name == "minecraft:smoker" {
        let fkind = if g_bint_name == "minecraft:blast_furnace" {
            container::FurnaceKind.BlastFurnace
        } else if g_bint_name == "minecraft:smoker" {
            container::FurnaceKind.Smoker
        } else {
            container::FurnaceKind.Regular
        };
        let ctype: u8 = if g_bint_name == "minecraft:blast_furnace" {
            CONTAINER_TYPE_BLAST_FURNACE
        } else if g_bint_name == "minecraft:smoker" {
            CONTAINER_TYPE_SMOKER
        } else {
            CONTAINER_TYPE_FURNACE
        };
        let fidx = container::ensure_furnace_kind(containers, bx, by, bz, fkind);
        s.peers[peer_idx].open_window_id = WINDOW_ID_FURNACE;
        s.peers[peer_idx].open_container_type = ctype;
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        resync_block_to_peer(s, peer_idx, w, bx, by, bz);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_FURNACE, ctype, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        let f = containers.furnaces[fidx];
        var f_ids: u16[3] = [f.input.item_id, f.fuel.item_id, f.output.item_id];
        var f_cnt: u8[3]  = [f.input.count, f.fuel.count, f.output.count];
        g_bint_pkt.clear();
        bedrock_packets::encode_inventory_content(g_bint_pkt, WINDOW_ID_FURNACE, f_ids, f_cnt, BEDROCK_SLOT_FURNACE_INPUT as i32);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 0, f.cook_ticks);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 1, f.burn_ticks);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 2, f.burn_max);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if player::is_bed_block(target_blk) {
        let tod = w.daytime % world::DAY_LENGTH_TICKS;
        let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
        let _ = player::start_sleep(pmgr.players[pidx], bx, by, bz, target_blk, is_night);
        g_bint_pkt.clear();
        bedrock_packets::encode_text(g_bint_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", "Respawn point set");
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    return false;
}

fn try_interact_bedrock_block(
    s:                    Server&,
    peer_idx:             i64,
    pidx:                 i64,
    bx:                   i32,
    by:                   i32,
    bz:                   i32,
    face:                 i32,
    hslot:                i64,
    has_held_item:        bool,
    allow_block_interact: bool,
    target_blk:           u16,
    w:                    world::World&,
    pmgr:                 player::Manager&,
    drop_store:           drops::Store&,
) -> bool {
    if !allow_block_interact { return false; }
    // Ring Bell (BlockEvent + Bell BlockActorData + sound + crossplay relay)
    if redstone::is_bell(target_blk) {
        var bell_dir: i32 = if face >= 2 && face <= 5 { face } else { 2 };
        if face < 2 || face > 5 {
            g_bint_state.clear();
            blocks::append_canonical_state(target_blk, g_bint_state);
            if name_contains(g_bint_state, "facing=south") { bell_dir = 3; }
            else if name_contains(g_bint_state, "facing=west") { bell_dir = 4; }
            else if name_contains(g_bint_state, "facing=east") { bell_dir = 5; }
        }
        g_bint_pkt.clear();
        bedrock_packets::encode_block_event(g_bint_pkt, bx, by, bz, bedrock_packets::BLOCK_EVENT_BELL_RING, bell_dir);
        broadcast_game_packet(s, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_bell_block_actor_data(g_bint_pkt, bx, by, bz, bell_dir);
        broadcast_game_packet(s, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_play_sound(g_bint_pkt, "block.bell.hit", bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0);
        broadcast_game_packet(s, g_bint_pkt);
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: bell_dir });
        }
        return true;
    }

    g_bint_name.clear();
    blocks::append_name(target_blk, g_bint_name);
    if g_bint_name == "minecraft:enchanting_table" {
        s.peers[peer_idx].inv_opened = true;
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_WORKSTATION, CONTAINER_TYPE_ENCHANTMENT, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    let _, ws_btype, _, is_ws = interact::workstation_menu_info(g_bint_name);
    if is_ws {
        s.peers[peer_idx].inv_opened = true;
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_WORKSTATION, ws_btype, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }

    let held_id: u16 = if has_held_item { pmgr.players[pidx].inventory[hslot].item_id } else { item::ITEM_AIR };
    let fres = interact::interact_functional_block(
        w,
        bx,
        by,
        bz,
        held_id,
        pmgr.players[pidx].hunger_state.food,
        pmgr.players[pidx].gamemode == 1,
        false,
    );
    if fres.handled {
        if fres.block_changed {
            emit_block_change(s, bx, by, bz, fres.new_state);
        }
        if fres.has_second_block {
            emit_block_change(s, fres.second_x, fres.second_y, fres.second_z, fres.second_state);
        }
        if fres.has_sound && fres.bedrock_sound.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_play_sound(g_bint_pkt, fres.bedrock_sound, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch);
            broadcast_game_packet(s, g_bint_pkt);
        }
        if fres.add_food > 0 {
            hunger::eat(pmgr.players[pidx].hunger_state, fres.add_food, fres.add_saturation);
            sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
        }
        if fres.set_respawn {
            pmgr.players[pidx].has_respawn_point = true;
            pmgr.players[pidx].respawn_x = bx + 0.5;
            pmgr.players[pidx].respawn_y = by + 1.0;
            pmgr.players[pidx].respawn_z = bz + 0.5;
        }
        if fres.chat_message.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_text(g_bint_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", fres.chat_message);
            send_reliable(s, peer_idx, g_bint_pkt);
        }
        if fres.anger_bees {
            mob::queue_bee_hive_anger(bx, by, bz, pmgr.players[pidx].entity_id, 2);
        }
        if fres.safely_harvested_honey {
            let hidx = command::find_advancement_index("minecraft:husbandry/safely_harvest_honey");
            if hidx >= 0 {
                let hlo, hhi = command::adv_bit_at(hidx);
                let _ = command::adv_apply_masks(command::g_advancements, pmgr.players[pidx].username, hlo, hhi, true);
            }
        }
        var inv_dirty = false;
        if pmgr.players[pidx].gamemode != 1 && hslot >= 0 && hslot < 9 {
            if fres.replace_held_id != item::ITEM_AIR {
                if pmgr.players[pidx].inventory[hslot].count <= 1 {
                    pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                } else {
                    pmgr.players[pidx].inventory[hslot].count--;
                    let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    if !player::give_item(pmgr.players[pidx], rep_st) {
                        let p_r = pmgr.players[pidx];
                        let _ = drops::spawn(drop_store, p_r.x, p_r.y + 0.5, p_r.z, rep_st);
                    }
                }
                inv_dirty = true;
            } else if fres.consume_held && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                inv_dirty = true;
            }
        }
        if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
            let gst = item::ItemStack { item_id: fres.give_item_id, count: fres.give_item_count };
            if !player::give_item(pmgr.players[pidx], gst) {
                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.8, bz + 0.5, gst);
            }
            inv_dirty = true;
        }
        if inv_dirty {
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
        if fres.trigger_redstone {
            trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
        }
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        return true;
    }

    // Interact with redstone/doors/trapdoors/fence gates/levers when not sneaking with an item
    if redstone::interact_block(w, bx, by, bz) {
        let new_st = world::get_block(w, bx, by, bz);
        emit_block_change(s, bx, by, bz, new_st);
        g_bint_name.clear();
        blocks::append_name(new_st, g_bint_name);
        g_bint_state.clear();
        blocks::append_canonical_state(new_st, g_bint_state);
        if is_door_name(g_bint_name) {
            let other_y = if name_contains(g_bint_state, "half=lower") { by + 1 } else { by - 1 };
            if other_y >= -64 && other_y <= 319 {
                emit_block_change(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
            }
        }
        let is_open_now = name_contains(g_bint_state, "open=true");
        let sname = sound::bedrock_door_toggle_sound(g_bint_name, is_open_now);
        if sname.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_play_sound(g_bint_pkt, sname, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0);
            broadcast_game_packet(s, g_bint_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 5, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: new_st });
            }
        }
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
        return true;
    }
    return false;
}
