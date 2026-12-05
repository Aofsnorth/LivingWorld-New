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
    dim:         i32 = 0,
}

var g_pending_falling_summons: PendingFallingSummon[>..] = [];

// Reusable module-level scratch buffers (distinct to preserve Goose §5.1 alias safety).
var _bcmd_line_buf:        u8[>..] = [];
var _bcmd_pkt_buf:         u8[>..] = [];
var _bcmd_skin_rgba_buf:   u8[>..] = [];
var _bcmd_cape_rgba_buf:   u8[>..] = [];
var _bcmd_skin_norm64_buf: u8[>..] = [];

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
        _bcmd_line_buf.clear();
        format(_bcmd_line_buf, "<", pmgr.players[pidx].username, "> ", msg);
        logging::info("chat", _bcmd_line_buf);
        _bcmd_pkt_buf.clear();
        bedrock_packets::encode_text(_bcmd_pkt_buf, bedrock_packets::TEXT_MESSAGE_ONLY, "", _bcmd_line_buf);
        broadcast_game_packet(s, _bcmd_pkt_buf);
        if s.pending_chats.len < 16 {
            var relay = BedrockChatRelay {};
            let n = if _bcmd_line_buf.len < 160 { _bcmd_line_buf.len } else { 160 };
            for i in n { relay.text.push(_bcmd_line_buf[i]); }
            s.pending_chats.push(relay);
        }
    }
}

// Maps internal Player.gamemode (0=Survival, 1=Creative, 2=Adventure, 3=Spectator) to
// Bedrock Protocol 2225 wire GameType (3 -> 6). Mirrors `play.goose:bedrock_wire_gamemode`
// without creating a `play_commands -> play` import cycle.
fn cmd_wire_gamemode(internal_gm: i32) -> i32 {
    if internal_gm == 3 { return 6; }
    if internal_gm >= 0 && internal_gm <= 2 { return internal_gm; }
    return 0;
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
        _bcmd_pkt_buf.clear();
        bedrock_packets::encode_text_translation(_bcmd_pkt_buf, res.i18n_key, res.i18n_params);
        send_reliable(s, peer_idx, _bcmd_pkt_buf);
    } else if res.output.len > 0 {
        _bcmd_pkt_buf.clear();
        bedrock_packets::encode_text(_bcmd_pkt_buf, bedrock_packets::TEXT_TIP, "", res.output);
        send_reliable(s, peer_idx, _bcmd_pkt_buf);
    }
    if res.ok {
        match res.action {
            SetGamemode => {
                let gm = pmgr.players[pidx].gamemode;
                _bcmd_pkt_buf.clear();
                bedrock_packets::encode_set_player_game_type(_bcmd_pkt_buf, cmd_wire_gamemode(gm));
                send_reliable(s, peer_idx, _bcmd_pkt_buf);
                _bcmd_pkt_buf.clear();
                // UpdateAbilities takes internal gamemode (1=Creative, 3=Spectator).
                bedrock_packets::encode_update_abilities(_bcmd_pkt_buf, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
                send_reliable(s, peer_idx, _bcmd_pkt_buf);
            },
            Teleport => {
                player::mark_server_teleport(pmgr.players[pidx], res.fx, res.fy, res.fz, 1000000000);
                _bcmd_pkt_buf.clear();
                bedrock_packets::encode_move_player_teleport(
                    _bcmd_pkt_buf,
                    pmgr.players[pidx].entity_id as! u64,
                    res.fx as f32,
                    (res.fy + 1.62) as f32,
                    res.fz as f32,
                    pmgr.players[pidx].pitch,
                    pmgr.players[pidx].yaw,
                );
                send_reliable(s, peer_idx, _bcmd_pkt_buf);
            },
            SetTime => {
                _bcmd_pkt_buf.clear();
                bedrock_packets::encode_set_time(_bcmd_pkt_buf, w.daytime as i32);
                broadcast_game_packet(s, _bcmd_pkt_buf);
            },
            SetWeather => {
                w.weather_changed = true;
            },
            SetBlock => {
                emit_block_change_dim(s, res.dim, res.x1, res.y1, res.z1, res.block_id);
            },
            FillRegion => {
                let pdim = res.dim;
                var bz = res.z1;
                while bz <= res.z2 {
                    var by = res.y1;
                    while by <= res.y2 {
                        var bx = res.x1;
                        while bx <= res.x2 {
                            emit_block_change_dim(s, pdim, bx, by, bz, res.block_id);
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
                            dim:         res.dim,
                        });
                    }
                } else if res.target_name == "wither" || res.target_name == "minecraft:wither" {
                    let pdim = res.dim;
                    let _ = boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_WITHER, res.fx, res.fy, res.fz, pdim);
                    let _ = mob::spawn_by_name_dim(mobs, "wither", res.fx, res.fy, res.fz, pdim);
                } else if res.target_name == "ender_dragon" || res.target_name == "minecraft:ender_dragon" {
                    let pdim = res.dim;
                    let _ = boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_ENDER_DRAGON, res.fx, res.fy, res.fz, pdim);
                    let _ = mob::spawn_by_name_dim(mobs, "ender_dragon", res.fx, res.fy, res.fz, pdim);
                } else {
                    let _ = mob::spawn_by_name_dim(mobs, res.target_name, res.fx, res.fy, res.fz, res.dim);
                }
            },
            BroadcastChat => {
                _bcmd_pkt_buf.clear();
                bedrock_packets::encode_text(_bcmd_pkt_buf, bedrock_packets::TEXT_MESSAGE_ONLY, "", res.extra_text);
                broadcast_game_packet(s, _bcmd_pkt_buf);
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
                            _bcmd_pkt_buf.clear();
                            bedrock_packets::encode_text(_bcmd_pkt_buf, bedrock_packets::TEXT_MESSAGE_ONLY, "", res.extra_text);
                            for i in s.peers.len {
                                if s.peers[i].active && s.peers[i].player_idx == tidx {
                                    send_reliable(s, i, _bcmd_pkt_buf);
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
                            let ntf_key: const u8[:] = if res.extra_i18n_key.len > 0 {
                                res.extra_i18n_key
                            } else if is_op {
                                "commands.op.message"
                            } else {
                                "commands.deop.message"
                            };
                            for i in s.peers.len {
                                if s.peers[i].active && s.peers[i].player_idx == tidx {
                                    _bcmd_pkt_buf.clear();
                                    bedrock_packets::encode_set_commands_enabled(_bcmd_pkt_buf, true);
                                    send_reliable(s, i, _bcmd_pkt_buf);
                                    _bcmd_pkt_buf.clear();
                                    bedrock_packets::encode_update_abilities(_bcmd_pkt_buf, tp.entity_id, tp.gamemode, is_op);
                                    send_reliable(s, i, _bcmd_pkt_buf);
                                    _bcmd_pkt_buf.clear();
                                    bedrock_packets::encode_available_commands_for_level(_bcmd_pkt_buf, op_lvl);
                                    send_reliable(s, i, _bcmd_pkt_buf);
                                    _bcmd_pkt_buf.clear();
                                    bedrock_packets::encode_text_translation_key(_bcmd_pkt_buf, ntf_key);
                                    send_reliable(s, i, _bcmd_pkt_buf);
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
    _bcmd_skin_rgba_buf.clear();
    _bcmd_cape_rgba_buf.clear();
    let sw, sh, slim, cw, ch, ok_sk = bedrock_packets::decode_player_skin_with_cape(body, _bcmd_skin_rgba_buf, _bcmd_cape_rgba_buf);
    if ok_sk && sw > 0 && sh > 0 && _bcmd_skin_rgba_buf.len > 0 {
        let sslot = player::ensure_skin_slot(pmgr, pidx);
        if sslot < 0 { return; }
        pmgr.skins[sslot].skin_rgba.clear();
        var final_w = sw;
        var final_h = sh;
        if _bcmd_skin_rgba_buf.len <= 16384 {
            let _ = player::set_skin_rgba(pmgr, pidx, _bcmd_skin_rgba_buf, sw, sh, slim);
        } else {
            _bcmd_skin_norm64_buf.clear();
            if skinbridge::compress_bedrock_skin_rgba(_bcmd_skin_rgba_buf, sw as i32, sh as i32, _bcmd_skin_norm64_buf) && _bcmd_skin_norm64_buf.len == 16384 {
                let _ = player::set_skin_rgba(pmgr, pidx, _bcmd_skin_norm64_buf, 64, 64, slim);
                final_w = 64;
                final_h = 64;
            }
        }
        if cw > 0 && ch > 0 && _bcmd_cape_rgba_buf.len > 0 && _bcmd_cape_rgba_buf.len <= 8192 {
            pmgr.skins[sslot].cape_rgba.clear();
            for b in _bcmd_cape_rgba_buf { pmgr.skins[sslot].cape_rgba.push(b); }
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
            _bcmd_pkt_buf.clear();
            bedrock_packets::encode_player_skin_full(
                _bcmd_pkt_buf,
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
            broadcast_game_packet_except(s, peer_idx, _bcmd_pkt_buf);
        }
    }
}
