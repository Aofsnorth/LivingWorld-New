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
import protocol.bedrock.play_dimension;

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
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return; }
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

fn resolve_cmd_target_peer(
    s:           Server&,
    sender_peer: i64,
    sender_pidx: i64,
    pmgr:        player::Manager&,
    target_name: const u8[:],
) -> i64, i64 {
    if target_name.len == 0 {
        return sender_pidx, sender_peer;
    }
    let tidx = player::find_by_name(pmgr, target_name);
    if tidx < 0 || tidx >= pmgr.players.len {
        return -1, -1;
    }
    if tidx == sender_pidx {
        return tidx, sender_peer;
    }
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].player_idx == tidx {
            return tidx, i;
        }
    }
    return tidx, -1;
}

fn is_ban_host_match(peer_host: const u8[:], target: const u8[:]) -> bool {
    if peer_host.len == 0 || target.len == 0 { return false; }
    if command::is_valid_ipv4_or_v6(target) && command::eq_ci(peer_host, target) {
        return true;
    }
    // CommandResult.target_name caps at 32 bytes, truncating uncompressed IPv6 addresses (>32 chars).
    if target.len == 32 && peer_host.len > 32 && command::is_ip_banned(peer_host) {
        return command::eq_ci(peer_host[..32], target);
    }
    return false;
}

fn kick_peers_by_host(s: Server&, pmgr: player::Manager&, host: const u8[:], reason: const u8[:]) -> i32 {
    if host.len == 0 { return 0; }
    var kicked: i32 = 0;
    for i in s.peers.len {
        if !s.peers[i].active || s.peers[i].pending_disconnect { continue; }
        if !is_ban_host_match(s.peers[i].host, host) { continue; }
        let pidx = s.peers[i].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len && pmgr.players[pidx].username.len > 0 {
            var uname: u8[..32] = "";
            for ui in pmgr.players[pidx].username.len {
                if ui < 32 { uname.push(pmgr.players[pidx].username[ui]); }
            }
            if kick_player(s, pmgr, uname, reason) {
                kicked++;
            }
        } else {
            _bcmd_pkt_buf.clear();
            if s.peers[i].compression_enabled {
                bedrock_packets::encode_disconnect(_bcmd_pkt_buf, reason);
            } else {
                bedrock_packets::encode_disconnect_raw(_bcmd_pkt_buf, reason);
            }
            send_reliable(s, i, _bcmd_pkt_buf);
            if s.peers[i].is_nethernet || (s.udp_fd >= 0 && s.peers[i].port > 0) {
                s.peers[i].pending_disconnect = true;
            } else {
                s.peers[i].active = false;
                s.peers[i].connected = false;
                s.peers[i].logged_in = false;
                s.peers[i].spawned = false;
            }
            kicked++;
        }
    }
    return kicked;
}

fn kick_banned_players(
    s:           Server&,
    pmgr:        player::Manager&,
    target_name: const u8[:],
    reason:      const u8[:],
    ban_count:   i32,
) -> i32 {
    var kicked: i32 = 0;
    if target_name.len > 0 && kick_player(s, pmgr, target_name, reason) {
        kicked++;
    }
    if ban_count > 1 {
        for i in s.peers.len {
            if !s.peers[i].active || s.peers[i].pending_disconnect { continue; }
            let pidx = s.peers[i].player_idx;
            if pidx >= 0 && pidx < pmgr.players.len && command::is_banned(pmgr.players[pidx].username) {
                var uname: u8[..32] = "";
                for ui in pmgr.players[pidx].username.len {
                    if ui < 32 { uname.push(pmgr.players[pidx].username[ui]); }
                }
                if kick_player(s, pmgr, uname, reason) {
                    kicked++;
                }
            }
        }
    }
    kicked += kick_peers_by_host(s, pmgr, target_name, reason);
    return kicked;
}

fn send_bedrock_cmd_teleport(s: Server&, target_peer: i64, p: player::Player&, tx: f64, ty: f64, tz: f64) {
    player::mark_server_teleport(p, tx, ty, tz, 1000000000);
    _bcmd_pkt_buf.clear();
    bedrock_packets::encode_move_player_teleport(
        _bcmd_pkt_buf,
        p.entity_id as! u64,
        tx as f32,
        (ty + 1.62) as f32,
        tz as f32,
        p.pitch,
        p.yaw,
    );
    send_reliable(s, target_peer, _bcmd_pkt_buf);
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
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let cmd_str, ok_c = bedrock_packets::decode_command_request(body);
    if !ok_c || cmd_str.len == 0 { return; }
    if !plugin::emit_message(plugin::EventKind.PlayerCommand, pmgr.players[pidx].username, cmd_str) { return; }
    let prev_x = pmgr.players[pidx].x;
    let prev_y = pmgr.players[pidx].y;
    let prev_z = pmgr.players[pidx].z;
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
                let tp_idx, target_peer = resolve_cmd_target_peer(s, peer_idx, pidx, pmgr, res.target_name);
                if tp_idx >= 0 && target_peer >= 0 {
                    let gm = pmgr.players[tp_idx].gamemode;
                    _bcmd_pkt_buf.clear();
                    bedrock_packets::encode_set_player_game_type(_bcmd_pkt_buf, cmd_wire_gamemode(gm));
                    send_reliable(s, target_peer, _bcmd_pkt_buf);
                    _bcmd_pkt_buf.clear();
                    // UpdateAbilities takes internal gamemode (1=Creative, 3=Spectator).
                    bedrock_packets::encode_update_abilities(_bcmd_pkt_buf, pmgr.players[tp_idx].entity_id, gm, permission::is_op(perms, pmgr.players[tp_idx].username));
                    send_reliable(s, target_peer, _bcmd_pkt_buf);
                }
            },
            Teleport => {
                var target_peer: i64 = peer_idx;
                if res.target_name.len > 0 {
                    let tidx = player::find_by_name(pmgr, res.target_name);
                    if tidx >= 0 && tidx != pidx {
                        target_peer = -1;
                        for i in s.peers.len {
                            if s.peers[i].active && s.peers[i].player_idx == tidx {
                                target_peer = i;
                                break;
                            }
                        }
                    }
                }
                var target_dim_changed = false;
                var sender_dim_changed = false;
                for i in s.peers.len {
                    if !s.peers[i].active { continue; }
                    let tp_idx = s.peers[i].player_idx;
                    if tp_idx < 0 || tp_idx >= pmgr.players.len { continue; }
                    let new_dim = pmgr.players[tp_idx].dim;
                    if new_dim != s.peers[i].current_dim {
                        let dst_x = pmgr.players[tp_idx].x;
                        let dst_y = pmgr.players[tp_idx].y;
                        let dst_z = pmgr.players[tp_idx].z;
                        if initiate_bedrock_dimension_change(s, i, w, pmgr, new_dim, dst_x, dst_y, dst_z, false) {
                            if i == target_peer { target_dim_changed = true; }
                            if i == peer_idx { sender_dim_changed = true; }
                        }
                    }
                }
                if target_peer >= 0 && !target_dim_changed {
                    let sp_idx = s.peers[target_peer].player_idx;
                    if sp_idx >= 0 && sp_idx < pmgr.players.len {
                        let tx = if res.target_name.len > 0 { res.fx } else { pmgr.players[sp_idx].x };
                        let ty = if res.target_name.len > 0 { res.fy } else { pmgr.players[sp_idx].y };
                        let tz = if res.target_name.len > 0 { res.fz } else { pmgr.players[sp_idx].z };
                        send_bedrock_cmd_teleport(s, target_peer, pmgr.players[sp_idx], tx, ty, tz);
                    }
                }
                if target_peer != peer_idx && !sender_dim_changed
                    && (pmgr.players[pidx].x != prev_x || pmgr.players[pidx].y != prev_y || pmgr.players[pidx].z != prev_z) {
                    let sx = pmgr.players[pidx].x;
                    let sy = pmgr.players[pidx].y;
                    let sz = pmgr.players[pidx].z;
                    send_bedrock_cmd_teleport(s, peer_idx, pmgr.players[pidx], sx, sy, sz);
                }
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
                if w.block_changes.len > 0 {
                    for bc in w.block_changes {
                        emit_block_change_dim(s, bc.dim, bc.x, bc.y, bc.z, bc.new_state);
                    }
                    // Keep w.block_changes queued so server_loop broadcasts to Java clients.
                } else {
                    emit_block_change_dim(s, res.dim, res.x1, res.y1, res.z1, res.block_id);
                }
                if res.arg_i32 == 0 {
                    trigger_redstone_and_tnt_dim(s, w, pmgr, res.dim, res.x1, res.y1, res.z1);
                }
            },
            FillRegion => {
                for bc in w.block_changes {
                    emit_block_change_dim(s, bc.dim, bc.x, bc.y, bc.z, bc.new_state);
                }
                // Keep w.block_changes queued so server_loop broadcasts to Java clients.
            },
            GiveItem => {
                let tp_idx, target_peer = resolve_cmd_target_peer(s, peer_idx, pidx, pmgr, res.target_name);
                if tp_idx >= 0 && target_peer >= 0 {
                    sync_player_inventory(s, pmgr.players[tp_idx].entity_id, pmgr.players[tp_idx]);
                }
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
            BanPlayer => {
                let _ = kick_banned_players(s, pmgr, res.target_name, res.extra_text, res.arg_i32);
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
            DamageTarget => {
                let tidx = player::find_by_name(pmgr, res.target_name);
                if tidx >= 0 && tidx < pmgr.players.len && pmgr.players[tidx].online {
                    pmgr.players[tidx].pending_hurt = true;
                    pmgr.players[tidx].pending_hurt_yaw = 0.0;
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
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    _bcmd_skin_rgba_buf.clear();
    _bcmd_cape_rgba_buf.clear();
    let sw, sh, slim, cw, ch, ok_sk = bedrock_packets::decode_player_skin_with_cape(body, _bcmd_skin_rgba_buf, _bcmd_cape_rgba_buf);
    let sw64: i64 = sw;
    let sh64: i64 = sh;
    if ok_sk && sw > 0 && sw <= 256 && sh > 0 && sh <= 256 && _bcmd_skin_rgba_buf.len == sw64 * sh64 * 4 {
        let sslot = player::ensure_skin_slot(pmgr, pidx);
        if sslot < 0 { return; }
        var final_w = sw;
        var final_h = sh;
        var skin_updated = false;
        if _bcmd_skin_rgba_buf.len <= 16384 {
            let _ = player::set_skin_rgba(pmgr, pidx, _bcmd_skin_rgba_buf, sw, sh, slim);
            skin_updated = true;
        } else {
            _bcmd_skin_norm64_buf.clear();
            if skinbridge::compress_bedrock_skin_rgba(_bcmd_skin_rgba_buf, sw as i32, sh as i32, _bcmd_skin_norm64_buf) && _bcmd_skin_norm64_buf.len == 16384 {
                let _ = player::set_skin_rgba(pmgr, pidx, _bcmd_skin_norm64_buf, 64, 64, slim);
                final_w = 64;
                final_h = 64;
                skin_updated = true;
            }
        }
        if !skin_updated { return; }
        let cw64: i64 = cw;
        let ch64: i64 = ch;
        if cw > 0 && cw <= 64 && ch > 0 && ch <= 32 && _bcmd_cape_rgba_buf.len == cw64 * ch64 * 4 && _bcmd_cape_rgba_buf.len <= 8192 {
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
