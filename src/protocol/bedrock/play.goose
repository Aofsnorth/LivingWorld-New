// Bedrock Edition Protocol 2193 in-game play handlers and batch dispatcher.
namespace bedrock_proto;

import std;
import core.net;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import world.world;
import world.redstone;
import world.crack;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.handshake;

fn handle_player_auth_input(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
    if !ok_ai { return; }
    // Bedrock PlayerAuthInput.Position.Y is eye height (+1.62); convert to canonical feet Y.
    let feet_y = (ai.y as f64) - 1.62;
    pmgr.players[pidx].yaw = ai.yaw;
    pmgr.players[pidx].pitch = ai.pitch;
    let _ = player::update_movement(pmgr.players[pidx], ai.x, feet_y, ai.z, true);
    let ncx = world::floor_div16(floor(ai.x as f64) as i32);
    let ncz = world::floor_div16(floor(ai.z as f64) as i32);
    if ncx != s.peers[peer_idx].last_cx || ncz != s.peers[peer_idx].last_cz {
        let old_cx = s.peers[peer_idx].last_cx;
        let old_cz = s.peers[peer_idx].last_cz;
        s.peers[peer_idx].last_cx = ncx;
        s.peers[peer_idx].last_cz = ncz;
        let r = if s.peers[peer_idx].view_dist > 4 { 4 } else { s.peers[peer_idx].view_dist };
        var pub: u8[>..] = [];
        bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(feet_y) as i32, ncz * 16 + 8, ((r + 4) * 16) as u32);
        send_reliable(s, peer_idx, pub);
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                let cx = ncx + dx;
                let cz = ncz + dz;
                if cx < old_cx - r || cx > old_cx + r || cz < old_cz - r || cz > old_cz + r {
                    let cidx = world::ensure_chunk(w, cx, cz);
                    var lc: u8[>..] = [];
                    bedrock_packets::encode_level_chunk_subchunk_mode(lc, w.chunks[cidx]);
                    send_reliable(s, peer_idx, lc);
                }
                dx++;
            }
            dz++;
        }
    }
    var mv: u8[>..] = [];
    bedrock_packets::encode_move_player(mv, pmgr.players[pidx].entity_id as! u64, ai.x, ai.y, ai.z, ai.pitch, ai.yaw, true);
    broadcast_game_packet_except(s, peer_idx, mv);
}

fn handle_inventory_transaction(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let tx, ok_tx = bedrock_packets::decode_inventory_transaction(body);
    if !ok_tx { return; }
    if tx.tx_type == 2 {
        if tx.action_type == 2 {
            // Break block
            let cur_blk = world::get_block(w, tx.bx, tx.by, tx.bz);
            if cur_blk != blocks::AIR && (pmgr.players[pidx].gamemode == 1 || cur_blk != blocks::BEDROCK) {
                world::set_block(w, tx.bx, tx.by, tx.bz, blocks::AIR);
                emit_block_change(s, tx.bx, tx.by, tx.bz, blocks::AIR);
                let popped = crack::cascade_support_break(w, tx.bx, tx.by, tx.bz);
                for pi in popped {
                    emit_block_change(s, tx.bx, tx.by + 1 + pi, tx.bz, blocks::AIR);
                }
                if redstone::is_redstone_block(cur_blk) {
                    trigger_redstone_and_tnt(s, w, pmgr, tx.bx, tx.by, tx.bz);
                }
                if pmgr.players[pidx].gamemode != 1 {
                    let ld = loot::eval_block_loot(cur_blk, false, 0, w.rng_state);
                    if !item::is_empty(ld.stack) {
                        let _ = drops::spawn(drop_store, tx.bx + 0.5, tx.by + 0.5, tx.bz + 0.5, ld.stack);
                    }
                }
            }
        } else if tx.action_type == 0 {
            // Place block on adjacent face
            var px = tx.bx;
            var py = tx.by;
            var pz = tx.bz;
            if tx.face == 0 { py--; }
            else if tx.face == 1 { py++; }
            else if tx.face == 2 { pz--; }
            else if tx.face == 3 { pz++; }
            else if tx.face == 4 { px--; }
            else if tx.face == 5 { px++; }
            let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
            let held = pmgr.players[pidx].inventory[hslot];
            let place_id = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
            if place_id != blocks::AIR && world::get_block(w, px, py, pz) == blocks::AIR {
                world::set_block(w, px, py, pz, place_id);
                emit_block_change(s, px, py, pz, place_id);
                if redstone::is_redstone_block(place_id) {
                    trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
                }
                if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                    pmgr.players[pidx].inventory[hslot].count--;
                    if pmgr.players[pidx].inventory[hslot].count == 0 {
                        pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                    }
                }
            }
        }
    } else if tx.tx_type == 3 && tx.action_type == 1 {
        // Attack mob or player
        let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
        let held = pmgr.players[pidx].inventory[hslot];
        let base_dmg = if !item::is_empty(held) { item::props(held.item_id).attack_damage } else { 1.0 };
        let kb = combat::knockback_vector(pmgr.players[pidx].yaw, pmgr.players[pidx].sprinting, 0);
        let target_id = tx.target_runtime as i32;
        let midx = mob::find_by_entity_id(mobs, target_id);
        if midx >= 0 {
            let _, dealt, killed = mob::damage_mob_with_kb(mobs, midx, base_dmg as f32, kb.x, kb.z);
            if dealt {
                var hurt: u8[>..] = [];
                bedrock_packets::encode_actor_event(hurt, target_id as! u64, 2, 0);
                broadcast_game_packet(s, hurt);
            }
            if dealt && killed {
                let ld = loot::eval_mob_loot(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state);
                if !item::is_empty(ld.stack) {
                    let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ld.stack);
                }
            }
        } else {
            for ti in pmgr.players.len {
                if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                    let dealt = player::apply_damage(pmgr.players[ti], base_dmg, false, false);
                    if dealt > 0.0 {
                        pmgr.players[ti].pending_kb = true;
                        pmgr.players[ti].pending_kb_x = kb.x;
                        pmgr.players[ti].pending_kb_y = kb.y;
                        pmgr.players[ti].pending_kb_z = kb.z;
                        pmgr.players[ti].pending_hurt = true;
                        pmgr.players[ti].pending_hurt_yaw = pmgr.players[pidx].yaw;
                    }
                    break;
                }
            }
        }
    }
}

fn handle_single_game_packet(
    s:          Server&,
    peer_idx:   i64,
    pk_id:      i32,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        handle_request_network_settings(s, peer_idx, body);
    } else if pk_id == bedrock_packets::PK_LOGIN {
        handle_login(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_CLIENT_TO_SERVER_HANDSHAKE || pk_id == bedrock_packets::PK_CLIENT_CACHE_STATUS {
        // Accepted cleanly
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        handle_resource_pack_client_resp(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_SUB_CHUNK_REQUEST {
        handle_sub_chunk_request(s, peer_idx, body, w);
    } else if pk_id == bedrock_packets::PK_REQUEST_CHUNK_RADIUS {
        handle_request_chunk_radius(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_SET_LOCAL_PLAYER_INIT {
        logging::info("bedrock", "Bedrock client finished spawn initialization");
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        handle_player_auth_input(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_TEXT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
        let msg, ok_m = bedrock_packets::decode_text(body);
        if ok_m && msg.len > 0 {
            var line: u8[>..] = [];
            format(line, "<", pmgr.players[pidx].username, "> ", msg);
            logging::info("chat", line);
            var txt: u8[>..] = [];
            bedrock_packets::encode_text(txt, 0, "", line);
            broadcast_game_packet(s, txt);
            if s.pending_chats.len < 16 {
                var relay = BedrockChatRelay {};
                let n = if line.len < 160 { line.len } else { 160 };
                for i in n { relay.text.push(line[i]); }
                s.pending_chats.push(relay);
            }
        }
    } else if pk_id == bedrock_packets::PK_COMMAND_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let cmd_str, _, ok_c = codec::read_string(body, 0, 256);
        if ok_c && cmd_str.len > 0 {
            let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var txt: u8[>..] = [];
                bedrock_packets::encode_text(txt, 5, "", res.output);
                send_reliable(s, peer_idx, txt);
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pk_id == bedrock_packets::PK_INVENTORY_TRANSACTION {
        handle_inventory_transaction(s, peer_idx, body, w, pmgr, drop_store, mobs);
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_CLIENT_READY {
            let sy = world::surface_y(w, 0, 0) + 1.0;
            player::respawn(pmgr.players[pidx], 0.5, sy, 0.5);
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, 0.5, sy as f32, 0.5, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
            var attrs: u8[>..] = [];
            let rp = pmgr.players[pidx];
            bedrock_packets::encode_update_attributes(attrs, rp.entity_id as! u64, rp.health, rp.max_health, rp.hunger_state.food, rp.hunger_state.saturation, w.age as! u64);
            send_reliable(s, peer_idx, attrs);
        }
    } else if !s.peers[peer_idx].spawned {
        var ulog: u8[>..] = [];
        format(ulog, "Unhandled pre-spawn Bedrock packet id=", pk_id, " len=", body.len);
        logging::debug("bedrock", ulog);
    }
}

fn handle_game_packet(
    s:          Server&,
    peer_idx:   i64,
    batch:      const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) {
        var elog: u8[>..] = [];
        format(elog, "Failed to decompress 0xFE batch (len=", batch.len, ", alg=", if batch.len > 1 { batch[1] as i32 } else { -1 }, ")");
        logging::warn("bedrock", elog);
        return;
    }
    var off: i64 = 0;
    var n_pkts = 0;
    while off < inner.len && n_pkts < 64 {
        let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        if !ok { break; }
        handle_single_game_packet(s, peer_idx, pk_id, inner[boff..boff + blen], w, pmgr, perms, drop_store, mobs);
        if next_off <= off { break; }
        off = next_off;
        n_pkts++;
    }
}
