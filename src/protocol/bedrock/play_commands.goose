// Bedrock Edition Protocol 2225 chat, command dispatch, and player skin update handlers.
namespace bedrock_proto;

import std;
import math;
import core.net;
import core.logging;
import gameplay.blocks;
import gameplay.permission;
import plugin.plugin;
import command.command;
import world.world;
import entity.player;
import entity.mob;
import entity.boss;
import protocol.skinbridge;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

struct PendingFallingSummon {
    x:           i32,
    y:           i32,
    z:           i32,
    block_state: u16,
}

var g_pending_falling_summons: PendingFallingSummon[>..] = [];

fn has_pending_falling_summons() -> bool {
    return g_pending_falling_summons.len > 0;
}

fn drain_pending_falling_summons(out: PendingFallingSummon[>..]&) {
    for item in g_pending_falling_summons {
        out.push(item);
    }
    g_pending_falling_summons.clear();
}

fn handle_bedrock_text_packet(s: Server&, peer_idx: i64, body: const u8[:], pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
    let msg, ok_m = bedrock_packets::decode_text(body);
    if ok_m && msg.len > 0 {
        if !plugin::emit_message(plugin::EventKind.Chat, pmgr.players[pidx].username, msg) { return; }
        var line: u8[>..] = [];
        format(line, "<", pmgr.players[pidx].username, "> ", msg);
        logging::info("chat", line);
        var txt: u8[>..] = [];
        bedrock_packets::encode_text(txt, bedrock_packets::TEXT_MESSAGE_ONLY, "", line);
        broadcast_game_packet(s, txt);
        if s.pending_chats.len < 16 {
            var relay = BedrockChatRelay {};
            let n = if line.len < 160 { line.len } else { 160 };
            for i in n { relay.text.push(line[i]); }
            s.pending_chats.push(relay);
        }
    }
}

fn handle_bedrock_command_request(
    s:        Server&,
    peer_idx: i64,
    body:     const u8[:],
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
    mobs:     mob::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let cmd_str, ok_c = bedrock_packets::decode_command_request(body);
    if !ok_c || cmd_str.len == 0 { return; }
    if !plugin::emit_message(plugin::EventKind.PlayerCommand, pmgr.players[pidx].username, cmd_str) { return; }
    let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
    if res.i18n_key.len > 0 {
        var txt: u8[>..] = [];
        bedrock_packets::encode_text_translation(txt, res.i18n_key, res.i18n_params);
        send_reliable(s, peer_idx, txt);
    } else if res.output.len > 0 {
        var txt: u8[>..] = [];
        bedrock_packets::encode_text(txt, bedrock_packets::TEXT_TIP, "", res.output);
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
                if res.target_name == "falling_block" {
                    let bstate = if res.block_id != blocks::AIR { res.block_id } else { blocks::SAND };
                    if g_pending_falling_summons.len < 64 {
                        g_pending_falling_summons.push(PendingFallingSummon {
                            x:           floor(res.fx) as i32,
                            y:           floor(res.fy) as i32,
                            z:           floor(res.fz) as i32,
                            block_state: bstate,
                        });
                    }
                } else if res.target_name == "wither" || res.target_name == "minecraft:wither" {
                    let _ = boss::enqueue_boss_summon(boss::BOSS_SUMMON_WITHER, res.fx, res.fy, res.fz);
                    let _ = mob::spawn_by_name(mobs, "wither", res.fx, res.fy, res.fz);
                } else if res.target_name == "ender_dragon" || res.target_name == "minecraft:ender_dragon" {
                    let _ = boss::enqueue_boss_summon(boss::BOSS_SUMMON_ENDER_DRAGON, res.fx, res.fy, res.fz);
                    let _ = mob::spawn_by_name(mobs, "ender_dragon", res.fx, res.fy, res.fz);
                } else {
                    let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                }
            },
            BroadcastChat => {
                var bc: u8[>..] = [];
                bedrock_packets::encode_text(bc, bedrock_packets::TEXT_MESSAGE_ONLY, "", res.extra_text);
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
                            bedrock_packets::encode_text(pm_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", res.extra_text);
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
                            let ntf_key: const u8[:] = if res.extra_i18n_key.len > 0 {
                                res.extra_i18n_key
                            } else if is_op {
                                "commands.op.message"
                            } else {
                                "commands.deop.message"
                            };
                            bedrock_packets::encode_text_translation_key(ntf, ntf_key);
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

fn handle_bedrock_player_skin(s: Server&, peer_idx: i64, body: const u8[:], pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    var rgba:      u8[>..] = [];
    var cape_rgba: u8[>..] = [];
    let sw, sh, slim, cw, ch, ok_sk = bedrock_packets::decode_player_skin_with_cape(body, rgba, cape_rgba);
    if ok_sk && sw > 0 && sh > 0 && rgba.len > 0 {
        let sslot = player::ensure_skin_slot(pmgr, pidx);
        if sslot < 0 { return; }
        pmgr.skins[sslot].skin_rgba.clear();
        var final_w = sw;
        var final_h = sh;
        if rgba.len <= 16384 {
            let _ = player::set_skin_rgba(pmgr, pidx, rgba, sw, sh, slim);
        } else {
            var norm64: u8[>..] = [];
            if skinbridge::compress_bedrock_skin_rgba(rgba, sw as i32, sh as i32, norm64) && norm64.len == 16384 {
                let _ = player::set_skin_rgba(pmgr, pidx, norm64, 64, 64, slim);
                final_w = 64;
                final_h = 64;
            }
        }
        if cw > 0 && ch > 0 && cape_rgba.len > 0 && cape_rgba.len <= 8192 {
            pmgr.skins[sslot].cape_rgba.clear();
            for b in cape_rgba { pmgr.skins[sslot].cape_rgba.push(b); }
            pmgr.skins[sslot].cape_width = cw;
            pmgr.skins[sslot].cape_height = ch;
        }
        if pmgr.skins[sslot].skin_rgba.len > 0 {
            pmgr.skins[sslot].skin_width = final_w;
            pmgr.skins[sslot].skin_height = final_h;
            pmgr.skins[sslot].skin_slim = slim;
            pmgr.skins[sslot].skin_java_pending = true;
            pmgr.skins[sslot].skin_java_retries = 0;
            pmgr.skins[sslot].skin_java_next_tick = 0;
            let sk_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { pmgr.players[pidx].uuid };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_player_skin_full(
                spkt,
                sk_uuid,
                pmgr.players[pidx].entity_id,
                pmgr.skins[sslot].skin_rgba,
                final_w,
                final_h,
                slim,
                pmgr.skins[sslot].cape_rgba,
                pmgr.skins[sslot].cape_width,
                pmgr.skins[sslot].cape_height,
                pmgr.skins[sslot].cape_id,
            );
            broadcast_game_packet_except(s, peer_idx, spkt);
        }
    }
}
