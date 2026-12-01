// Java Edition Play-state chat message and slash-command handlers.
namespace java_proto;

import std;
import math;
import core.net;
import core.logging;
import gameplay.permission;
import command.command;
import plugin.plugin;
import world.world;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_actions_quickmove;

const TP_GRACE_NS_COMMAND: i64 = 1000000000;
const TP_ID_COMMAND:       i32 = 2;

fn handle_java_chat_msg(s: Server&, c: JavaConn&, payload: const u8[:]) {
    let msg, _, ok = codec::read_string(payload, 0, 256);
    if ok && msg.len > 0 {
        if !plugin::emit_message(plugin::EventKind.Chat, c.username, msg) { return; }
        var line: u8[>..] = [];
        format(line, "<", c.username, "> ", msg);
        logging::info("chat", line);
        broadcast_system_chat(s, line);
        if s.pending_chats.len < 16 {
            var relay = JavaChatRelay {};
            let n = if line.len < 160 { line.len } else { 160 };
            for i in n { relay.text.push(line[i]); }
            s.pending_chats.push(relay);
        }
    }
}

fn handle_java_chat_cmd(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
    perms:   permission::Engine&,
    mobs:    mob::Store&,
) {
    let cmd_str, _, ok = codec::read_string(payload, 0, 256);
    if !ok || cmd_str.len == 0 { return; }
    if !plugin::emit_message(plugin::EventKind.PlayerCommand, c.username, cmd_str) { return; }
    var cl: u8[>..] = [];
    format(cl, c.username, " issued command: /", cmd_str);
    logging::info("java", cl);
    var prev_gms: i32[..64] = [];
    let gm_snap_n = if pmgr.players.len < 64 { pmgr.players.len } else { 64 };
    for pi in gm_snap_n {
        prev_gms.push(pmgr.players[pi].gamemode);
    }
    let prev_x = pmgr.players[c.player_idx].x;
    let prev_y = pmgr.players[c.player_idx].y;
    let prev_z = pmgr.players[c.player_idx].z;
    let prev_time = w.daytime;
    let prev_rain = w.weather_state.rain_level;
    let trace_command = g_damage_trace_enabled && cmd_str.len >= 7
        && (cmd_str[..7] == "effect " || cmd_str[..7] == "damage ");
    if trace_command { damage_trace_command(c.username, cmd_str, true, pmgr); }
    let res = command::dispatch(c.username, false, cmd_str, w, pmgr, perms);
    if trace_command { damage_trace_command(c.username, cmd_str, false, pmgr); }
    if res.output.len > 0 {
        var reply: u8[>..] = [];
        java_packets::encode_system_chat(reply, res.output, false);
        send_conn(c, reply);
    }
    if cmd_str.len >= 4 && cmd_str[..4] == "give" {
        sync_hotbar(c, pmgr.players[c.player_idx]);
    }
    // Sync live gamemode changes (self and any target player) + broadcast PlayerInfoUpdate (0x04)
    for pi in prev_gms.len {
        if pi < pmgr.players.len && pmgr.players[pi].gamemode != prev_gms[pi] {
            let ngm = pmgr.players[pi].gamemode;
            var gm_pkt: u8[>..] = [];
            java_packets::encode_game_event(gm_pkt, GAME_EVENT_CHANGE_GAMEMODE, ngm);
            java_packets::encode_player_abilities(gm_pkt, ngm);
            if pi == c.player_idx {
                send_conn(c, gm_pkt);
            } else {
                for &tc in s.conns {
                    if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == pi {
                        send_conn(tc, gm_pkt);
                        break;
                    }
                }
            }
            var pi_gm: u8[>..] = [];
            java_packets::encode_player_info_gamemode(pi_gm, pmgr.players[pi].uuid, ngm);
            broadcast_play(s, pi_gm);
        }
    }
    if pmgr.players[c.player_idx].x != prev_x || pmgr.players[c.player_idx].y != prev_y || pmgr.players[c.player_idx].z != prev_z {
        let p = pmgr.players[c.player_idx];
        player::mark_server_teleport(pmgr.players[c.player_idx], p.x, p.y, p.z, TP_GRACE_NS_COMMAND);
        var tp_pkt: u8[>..] = [];
        java_packets::encode_sync_player_pos(tp_pkt, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_COMMAND);
        send_conn(c, tp_pkt);
        let ncx = world::floor_div16(floor(p.x) as i32);
        let ncz = world::floor_div16(floor(p.z) as i32);
        c.last_cx = ncx;
        c.last_cz = ncz;
        update_chunk_window(s, c, ncx, ncz);
        pump_chunk_queue(c, w, 9);
    }
    if w.daytime != prev_time {
        var tpkt: u8[>..] = [];
        java_packets::encode_update_time(tpkt, w.age, w.daytime, w.day_night_cycle && !w.always_day);
        broadcast_play(s, tpkt);
    }
    if (res.ok && res.action == command::CommandActionKind.SetWeather) || w.weather_state.rain_level != prev_rain {
        w.weather_changed = true;
    }
    if res.ok {
        match res.action {
            SummonMob => {
                let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
            },
            SetBlock => {
                if w.block_changes.len > 0 {
                    for bc in w.block_changes {
                        if bc.dim == world::DIM_OVERWORLD {
                            broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                        }
                    }
                    w.block_changes.clear();
                } else {
                    broadcast_block_update(s, res.x1, res.y1, res.z1, res.block_id);
                }
                trigger_redstone_and_tnt(s, w, pmgr, res.x1, res.y1, res.z1);
            },
            FillRegion => {
                for bc in w.block_changes {
                    if bc.dim == world::DIM_OVERWORLD {
                        broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                    }
                }
                w.block_changes.clear();
            },
            BroadcastChat => {
                broadcast_system_chat(s, res.extra_text);
                if s.pending_chats.len < 16 {
                    var relay = JavaChatRelay {};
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
                        Java => {
                            var pm_pkt: u8[>..] = [];
                            java_packets::encode_system_chat(pm_pkt, res.extra_text, false);
                            for &tc in s.conns {
                                if tc.fd >= 0 && tc.entity_id == tp.entity_id {
                                    send_conn(tc, pm_pkt);
                                    break;
                                }
                            }
                        },
                        Bedrock => {
                            if s.pending_chats.len < 16 {
                                var relay = JavaChatRelay { target_entity_id: tp.entity_id };
                                let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                                for i in n { relay.text.push(res.extra_text[i]); }
                                s.pending_chats.push(relay);
                            }
                        },
                    }
                }
            },
            XpChange => {
                let xp_p = pmgr.players[c.player_idx];
                var xp_pkt: u8[>..] = [];
                java_packets::encode_set_experience(xp_pkt, xp_p.xp_state.progress, xp_p.xp_state.level, xp_p.xp_state.total_xp);
                send_conn(c, xp_pkt);
            },
            KickPlayer => {
                let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
            },
            TickChange => {
                var tick_pkt: u8[>..] = [];
                java_packets::encode_ticking_state(tick_pkt, w.tick_rate, w.tick_frozen);
                java_packets::encode_ticking_step(tick_pkt, w.tick_step_remaining);
                java_packets::encode_update_time(tick_pkt, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                broadcast_play(s, tick_pkt);
                w.tick_state_dirty = false;
            },
            OpChange => {
                let tidx = player::find_by_name(pmgr, res.target_name);
                if tidx >= 0 && pmgr.players[tidx].online {
                    let tp = pmgr.players[tidx];
                    let lvl: u8 = if res.arg_i32 < 0 { 0 } else if res.arg_i32 > 4 { 4 } else { res.arg_i32 as u8 };
                    let is_op = lvl > 0;
                    let msg: const u8[:] = if res.extra_text.len > 0 {
                        res.extra_text
                    } else if is_op {
                        "You are now a server operator"
                    } else {
                        "You are no longer a server operator"
                    };
                    match tp.edition {
                        Java => {
                            var op_pkt: u8[>..] = [];
                            java_packets::encode_system_chat_colored(op_pkt, msg, if is_op { "yellow" } else { "gray" }, false);
                            java_packets::encode_entity_event(op_pkt, tp.entity_id, ENTITY_EVENT_OP_LEVEL_BASE + lvl);
                            java_packets::encode_commands_for_level(op_pkt, lvl);
                            for &tc in s.conns {
                                if tc.fd >= 0 && tc.entity_id == tp.entity_id {
                                    send_conn(tc, op_pkt);
                                    break;
                                }
                            }
                        },
                        Bedrock => {
                            if s.pending_chats.len < 16 {
                                var relay = JavaChatRelay { target_entity_id: tp.entity_id };
                                let n = if msg.len < 160 { msg.len } else { 160 };
                                for i in n { relay.text.push(msg[i]); }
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
