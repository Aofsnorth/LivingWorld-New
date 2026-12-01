// Bedrock Edition Protocol 2225 in-game play packet and batch dispatcher.
namespace bedrock_proto;

import std;
import core.net;
import core.logging;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import plugin.plugin;
import command.command;
import world.world;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.codec;
import protocol.skinbridge;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.handshake;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_break;
import protocol.bedrock.play_movement;
import protocol.bedrock.play_combat;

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
    containers: container::Store&,
) {
    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        handle_request_network_settings(s, peer_idx, body);
    } else if pk_id == bedrock_packets::PK_LOGIN {
        handle_login(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_CLIENT_TO_SERVER_HANDSHAKE || pk_id == bedrock_packets::PK_CLIENT_CACHE_STATUS {
        // Accepted cleanly
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        handle_resource_pack_client_resp(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CHUNK_REQUEST {
        handle_resource_pack_chunk_request(s, peer_idx, body);
    } else if pk_id == bedrock_packets::PK_SUB_CHUNK_REQUEST {
        handle_sub_chunk_request(s, peer_idx, body, w);
    } else if pk_id == bedrock_packets::PK_REQUEST_CHUNK_RADIUS {
        handle_request_chunk_radius(s, peer_idx, body, w, pmgr, perms, drop_store, mobs);
    } else if pk_id == bedrock_packets::PK_SET_LOCAL_PLAYER_INIT {
        logging::info("bedrock", "Bedrock client finished spawn initialization");
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        handle_player_auth_input(s, peer_idx, body, w, pmgr, perms, drop_store, mobs, containers);
    } else if pk_id == bedrock_packets::PK_TEXT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
        let msg, ok_m = bedrock_packets::decode_text(body);
        if ok_m && msg.len > 0 {
            if !plugin::emit_message(plugin::EventKind.Chat, pmgr.players[pidx].username, msg) { return; }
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
        let cmd_str, ok_c = bedrock_packets::decode_command_request(body);
        if ok_c && cmd_str.len > 0 {
            if !plugin::emit_message(plugin::EventKind.PlayerCommand, pmgr.players[pidx].username, cmd_str) { return; }
            let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var txt: u8[>..] = [];
                bedrock_packets::encode_text(txt, 5, "", res.output);
                send_reliable(s, peer_idx, txt);
            }
            if res.ok {
                match res.action {
                    SetGamemode => {
                        let gm = pmgr.players[pidx].gamemode;
                        var gt: u8[>..] = [];
                        bedrock_packets::encode_set_player_game_type(gt, gm);
                        send_reliable(s, peer_idx, gt);
                        var ab: u8[>..] = [];
                        bedrock_packets::encode_update_abilities(ab, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
                        send_reliable(s, peer_idx, ab);
                    },
                    Teleport => {
                        player::mark_server_teleport(pmgr.players[pidx], res.fx, res.fy, res.fz, 1000000000);
                        var tp: u8[>..] = [];
                        bedrock_packets::encode_move_player_teleport(
                            tp,
                            pmgr.players[pidx].entity_id as! u64,
                            res.fx as f32,
                            (res.fy + 1.62) as f32,
                            res.fz as f32,
                            pmgr.players[pidx].pitch,
                            pmgr.players[pidx].yaw,
                        );
                        send_reliable(s, peer_idx, tp);
                    },
                    SetTime => {
                        var tm: u8[>..] = [];
                        bedrock_packets::encode_set_time(tm, w.daytime as i32);
                        broadcast_game_packet(s, tm);
                    },
                    SetWeather => {
                        w.weather_changed = true;
                    },
                    SetBlock => {
                        emit_block_change(s, res.x1, res.y1, res.z1, res.block_id);
                    },
                    FillRegion => {
                        var bz = res.z1;
                        while bz <= res.z2 {
                            var by = res.y1;
                            while by <= res.y2 {
                                var bx = res.x1;
                                while bx <= res.x2 {
                                    emit_block_change(s, bx, by, bz, res.block_id);
                                    bx++;
                                }
                                by++;
                            }
                            bz++;
                        }
                    },
                    GiveItem => {
                        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                    },
                    SummonMob => {
                        let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                    },
                    BroadcastChat => {
                        var bc: u8[>..] = [];
                        bedrock_packets::encode_text(bc, 0, "", res.extra_text);
                        broadcast_game_packet(s, bc);
                        if s.pending_chats.len < 16 {
                            var relay = BedrockChatRelay {};
                            let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                            for i in n { relay.text.push(res.extra_text[i]); }
                            s.pending_chats.push(relay);
                        }
                    },
                    PrivateMessage => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            match tp.edition {
                                Bedrock => {
                                    var pm_pkt: u8[>..] = [];
                                    bedrock_packets::encode_text(pm_pkt, 0, "", res.extra_text);
                                    for i in s.peers.len {
                                        if s.peers[i].active && s.peers[i].player_idx == tidx {
                                            send_reliable(s, i, pm_pkt);
                                            break;
                                        }
                                    }
                                },
                                Java => {
                                    if s.pending_chats.len < 16 {
                                        var relay = BedrockChatRelay { target_entity_id: tp.entity_id };
                                        let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                                        for i in n { relay.text.push(res.extra_text[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
                    },
                    KickPlayer => {
                        let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
                    },
                    OpChange => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            let op_lvl: u8 = if res.arg_i32 < 0 { 0 } else if res.arg_i32 > 4 { 4 } else { res.arg_i32 as u8 };
                            let is_op = op_lvl > 0;
                            let notify: const u8[:] = if res.extra_text.len > 0 {
                                res.extra_text
                            } else if is_op {
                                "You are now a server operator"
                            } else {
                                "You are no longer a server operator"
                            };
                            match tp.edition {
                                Bedrock => {
                                    var ce: u8[>..] = [];
                                    bedrock_packets::encode_set_commands_enabled(ce, true);
                                    var ab: u8[>..] = [];
                                    bedrock_packets::encode_update_abilities(ab, tp.entity_id, tp.gamemode, is_op);
                                    var cmds: u8[>..] = [];
                                    bedrock_packets::encode_available_commands_for_level(cmds, op_lvl);
                                    var ntf: u8[>..] = [];
                                    bedrock_packets::encode_text(ntf, 5, "", notify);
                                    for i in s.peers.len {
                                        if s.peers[i].active && s.peers[i].player_idx == tidx {
                                            send_reliable(s, i, ce);
                                            send_reliable(s, i, ab);
                                            send_reliable(s, i, cmds);
                                            send_reliable(s, i, ntf);
                                            break;
                                        }
                                    }
                                },
                                Java => {
                                    if s.pending_chats.len < 16 {
                                        var relay = BedrockChatRelay { target_entity_id: tp.entity_id };
                                        let n = if notify.len < 160 { notify.len } else { 160 };
                                        for i in n { relay.text.push(notify[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
                    },
                    _ => {},
                }
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pk_id == bedrock_packets::PK_INVENTORY_TRANSACTION {
        handle_inventory_transaction(s, peer_idx, body, w, pmgr, drop_store, mobs, containers);
    } else if pk_id == bedrock_packets::PK_INTERACT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_i = bedrock_packets::decode_interact_action(body);
        if ok_i && act == bedrock_packets::INTERACT_LEAVE_VEHICLE && pmgr.players[pidx].riding_entity_id > 0 {
            let dismounted_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
            if dismounted_boat > 0 {
                pmgr.players[pidx].riding_entity_id = -1;
                var lnk: u8[>..] = [];
                bedrock_packets::encode_set_actor_link(lnk, dismounted_boat, pmgr.players[pidx].entity_id, 0);
                broadcast_game_packet(s, lnk);
            } else {
                let dismounted_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
                if dismounted_mc > 0 {
                    var lnk: u8[>..] = [];
                    bedrock_packets::encode_set_actor_link(lnk, dismounted_mc, pmgr.players[pidx].entity_id, 0);
                    broadcast_game_packet(s, lnk);
                } else {
                    let vid = pmgr.players[pidx].riding_entity_id;
                    pmgr.players[pidx].riding_entity_id = -1;
                    let midx = mob::find_by_entity_id(mobs, vid);
                    if midx >= 0 {
                        mobs.mobs[midx].rider_entity_id = -1;
                    }
                    var lnk: u8[>..] = [];
                    bedrock_packets::encode_set_actor_link(lnk, vid, pmgr.players[pidx].entity_id, 0);
                    broadcast_game_packet(s, lnk);
                }
            }
        } else if ok_i && act == bedrock_packets::INTERACT_OPEN_INVENTORY && !s.peers[peer_idx].inv_opened {
            s.peers[peer_idx].inv_opened = true;
            let p = pmgr.players[pidx];
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 0, 0xFF, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, -1);
            send_reliable(s, peer_idx, cop);
        }
    } else if pk_id == bedrock_packets::PK_CONTAINER_CLOSE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let wid, ctype, ok_cc = bedrock_packets::decode_container_close(body);
        if ok_cc {
            s.peers[peer_idx].inv_opened = false;
            if wid == s.peers[peer_idx].open_window_id {
                s.peers[peer_idx].open_window_id = 0;
                s.peers[peer_idx].open_container_type = 0;
            }
            var returned_items = false;
            if !item::is_empty(s.peers[peer_idx].cursor_item) {
                let cur = s.peers[peer_idx].cursor_item;
                s.peers[peer_idx].cursor_item = item::empty_stack();
                let rem = player::give_item_remainder(pmgr.players[pidx], cur);
                if rem > 0 {
                    let p = pmgr.players[pidx];
                    let dstack = item::ItemStack { item_id: cur.item_id, count: rem, durability: cur.durability };
                    let _ = drops::spawn(drop_store, p.x, p.y + 1.3, p.z, dstack);
                }
                returned_items = true;
            }
            for gi in 9 {
                if !item::is_empty(s.peers[peer_idx].craft_grid[gi]) {
                    let gst = s.peers[peer_idx].craft_grid[gi];
                    s.peers[peer_idx].craft_grid[gi] = item::empty_stack();
                    let rem = player::give_item_remainder(pmgr.players[pidx], gst);
                    if rem > 0 {
                        let p = pmgr.players[pidx];
                        let dstack = item::ItemStack { item_id: gst.item_id, count: rem, durability: gst.durability };
                        let _ = drops::spawn(drop_store, p.x, p.y + 1.3, p.z, dstack);
                    }
                    returned_items = true;
                }
            }
            s.peers[peer_idx].created_output = item::empty_stack();
            var ccl: u8[>..] = [];
            bedrock_packets::encode_container_close(ccl, wid, ctype, false);
            send_reliable(s, peer_idx, ccl);
            if returned_items {
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
        }
    } else if pk_id == bedrock_packets::PK_ITEM_STACK_REQUEST {
        handle_item_stack_request(s, peer_idx, body, w, pmgr, drop_store, containers);
    } else if pk_id == bedrock_packets::PK_MOB_EQUIPMENT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let hslot, wid, ok_me = bedrock_packets::decode_mob_equipment_slot(body);
        if ok_me && wid == 0 && hslot < 9 {
            if pmgr.players[pidx].selected_slot != hslot {
                pmgr.players[pidx].attack_ticks = 0;
            }
            pmgr.players[pidx].selected_slot = hslot;
            let st = pmgr.players[pidx].inventory[hslot];
            var eq_pkt: u8[>..] = [];
            bedrock_packets::encode_mob_equipment(eq_pkt, pmgr.players[pidx].entity_id as! u64, st.item_id, st.count, hslot, hslot, 0);
            broadcast_game_packet_except(s, peer_idx, eq_pkt);
        }
    } else if pk_id == bedrock_packets::PK_ANIMATE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_an = bedrock_packets::decode_animate_action(body);
        if ok_an && act == bedrock_packets::ANIMATE_SWING_ARM {
            if pmgr.players[pidx].alive && pmgr.players[pidx].gamemode != 3 {
                pmgr.players[pidx].attack_ticks = 0;
            }
            pmgr.players[pidx].pending_swing = true;
            var an_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
            broadcast_game_packet_except(s, peer_idx, an_pkt);
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_ACTION {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, bx, by, bz, ok_pa = bedrock_packets::decode_player_action(body);
        if !ok_pa { return; }
        if act == bedrock_packets::PLAYER_ACTION_RESPAWN {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        } else if act == bedrock_packets::PLAYER_ACTION_START_SNEAK || act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK
            || act == bedrock_packets::PLAYER_ACTION_START_SPRINT || act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT
            || act == bedrock_packets::PLAYER_ACTION_START_SWIM || act == bedrock_packets::PLAYER_ACTION_STOP_SWIM {
            if act == bedrock_packets::PLAYER_ACTION_START_SNEAK { pmgr.players[pidx].sneaking = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK { pmgr.players[pidx].sneaking = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SPRINT { pmgr.players[pidx].sprinting = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT { pmgr.players[pidx].sprinting = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SWIM { pmgr.players[pidx].swimming = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SWIM { pmgr.players[pidx].swimming = false; }
            pmgr.players[pidx].meta_dirty = true;
            let p = pmgr.players[pidx];
            var ad: u8[>..] = [];
            bedrock_packets::encode_set_actor_data_player(ad, p.entity_id as! u64, p.air_supply, p.breathing, p.sneaking, p.sprinting, p.swimming, p.on_fire, w.age as! u64);
            broadcast_game_packet_except(s, peer_idx, ad);
        } else {
            handle_bedrock_break_action(s, peer_idx, pidx, act, bx, by, bz, 1, w, pmgr, perms, drop_store, containers);
        }
    } else if pk_id == bedrock_packets::PK_REQUEST_ABILITY || pk_id == bedrock_packets::PK_SET_PLAYER_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    } else if pk_id == bedrock_packets::PK_SET_DEFAULT_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    } else if pk_id == bedrock_packets::PK_PLAYER_SKIN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        var rgba:      u8[>..] = [];
        var cape_rgba: u8[>..] = [];
        let sw, sh, slim, cw, ch, ok_sk = bedrock_packets::decode_player_skin_with_cape(body, rgba, cape_rgba);
        if ok_sk && sw > 0 && sh > 0 && rgba.len > 0 {
            pmgr.players[pidx].skin_rgba.clear();
            var final_w = sw;
            var final_h = sh;
            if rgba.len <= 16384 {
                for b in rgba { pmgr.players[pidx].skin_rgba.push(b); }
            } else {
                var norm64: u8[>..] = [];
                if skinbridge::compress_bedrock_skin_rgba(rgba, sw as i32, sh as i32, norm64) && norm64.len == 16384 {
                    for b in norm64 { pmgr.players[pidx].skin_rgba.push(b); }
                    final_w = 64;
                    final_h = 64;
                }
            }
            if cw > 0 && ch > 0 && cape_rgba.len > 0 && cape_rgba.len <= 8192 {
                pmgr.players[pidx].cape_rgba.clear();
                for b in cape_rgba { pmgr.players[pidx].cape_rgba.push(b); }
                pmgr.players[pidx].cape_width = cw;
                pmgr.players[pidx].cape_height = ch;
            }
            if pmgr.players[pidx].skin_rgba.len > 0 {
                pmgr.players[pidx].skin_width = final_w;
                pmgr.players[pidx].skin_height = final_h;
                pmgr.players[pidx].skin_slim = slim;
                pmgr.players[pidx].skin_java_pending = true;
                pmgr.players[pidx].skin_java_retries = 0;
                pmgr.players[pidx].skin_java_next_tick = 0;
                let sk_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { pmgr.players[pidx].uuid };
                var spkt: u8[>..] = [];
                bedrock_packets::encode_player_skin_full(
                    spkt,
                    sk_uuid,
                    pmgr.players[pidx].entity_id,
                    pmgr.players[pidx].skin_rgba,
                    final_w,
                    final_h,
                    slim,
                    pmgr.players[pidx].cape_rgba,
                    pmgr.players[pidx].cape_width,
                    pmgr.players[pidx].cape_height,
                    pmgr.players[pidx].cape_id,
                );
                broadcast_game_packet_except(s, peer_idx, spkt);
            }
        }
    } else if pk_id == bedrock_packets::PK_BLOCK_PICK_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        handle_bedrock_block_pick_request(s, peer_idx, pidx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_SEARCHING {
            let p_r = pmgr.players[pidx];
            var rx: f64 = 0.0;
            var ry: f64 = 64.0;
            var rz: f64 = 0.0;
            if p_r.has_respawn_point {
                rx = p_r.respawn_x;
                ry = p_r.respawn_y;
                rz = p_r.respawn_z;
            } else {
                let sx, sy, sz = world::find_safe_spawn(w);
                rx = sx + 0.5;
                ry = sy;
                rz = sz + 0.5;
            }
            let ncx = world::floor_div16(floor(rx) as i32);
            let ncz = world::floor_div16(floor(rz) as i32);
            enqueue_peer_chunk(s, peer_idx, ncx, ncz);
            pump_peer_chunks(s, peer_idx, w, 4);
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
        } else if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_CLIENT_READY {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        }
    } else if pk_id == bedrock_packets::PK_PACKET_VIOLATION_WARNING {
        let vtype, n1, ok1 = codec::read_zigzag32(body, 0);
        let sev, n2, ok2 = codec::read_zigzag32(body, n1);
        let bad_id, n3, ok3 = codec::read_zigzag32(body, n1 + n2);
        let vmsg, _, ok4 = codec::read_string(body, n1 + n2 + n3, 256);
        var vlog: u8[>..] = [];
        if ok1 && ok2 && ok3 && ok4 {
            format(vlog, "Packet violation: type=", vtype, " severity=", sev, " packet_id=", bad_id, " msg=", vmsg);
        } else {
            format(vlog, "Packet violation warning received (len=", body.len, ")");
        }
        logging::warn("bedrock", vlog);
    } else if pk_id >= bedrock_packets::PK_MATCHMAKING_STATE && pk_id <= bedrock_packets::PK_SB_REGISTER_AUDIO_CONTENT {
        // Optional Bedrock 26.66 (Protocol 2225) packets (353..360): ignore gracefully without disconnect.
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
    containers: container::Store&,
) {
    var inner: u8[>..] = [];
    let ok_batch = if s.peers[peer_idx].is_nethernet {
        bedrock_packets::decompress_nethernet_batch(batch, s.peers[peer_idx].compression_enabled, inner)
    } else {
        bedrock_packets::decompress_game_batch(batch, inner)
    };
    if !ok_batch {
        var elog: u8[>..] = [];
        format(
            elog,
            "Failed to decompress batch (nn=", if s.peers[peer_idx].is_nethernet { "true" } else { "false" },
            ", len=", batch.len,
            ", b0=", if batch.len > 0 { batch[0] as i32 } else { -1 },
            ", b1=", if batch.len > 1 { batch[1] as i32 } else { -1 },
            ")",
        );
        logging::warn("bedrock", elog);
        return;
    }
    var off: i64 = 0;
    var n_pkts = 0;
    while off < inner.len && n_pkts < 64 {
        let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        if !ok { break; }
        handle_single_game_packet(s, peer_idx, pk_id, inner[boff..boff + blen], w, pmgr, perms, drop_store, mobs, containers);
        if next_off <= off { break; }
        off = next_off;
        n_pkts++;
    }
}
