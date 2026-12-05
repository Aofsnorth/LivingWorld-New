// Cross-edition admin & player command synchronization (kick, gamemode, teleport, inventory, XP, op, whisper).
namespace crossplay;

import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.chat_ui;
import protocol.crossplay.chat_bossbar;
import protocol.crossplay.chat_pl9;
import entity.player;

const JAVA_GAME_EVENT_CHANGE_GAMEMODE: u8  = 3;
const JAVA_TELEPORT_SYNC_ID:           i32 = 998;
const TELEPORT_GRACE_NS:               i64 = 1000000000;
const CMD_BEDROCK_EYE_HEIGHT:          f64 = 1.62;
const JAVA_ENTITY_EVENT_OP_BASE:       u8  = 24;
const MAX_OP_LEVEL:                    u8  = 4;

// Reusable module-level scratch buffers (distinct to prevent aliasing across concurrent packet builds).
var g_cc_jpkt:  u8[>..] = [];
var g_cc_bpkt:  u8[>..] = [];
var g_cc_bpkt2: u8[>..] = [];
var g_cc_bpkt3: u8[>..] = [];
var g_cc_bpkt4: u8[>..] = [];

fn kick_player(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    reason:   const u8[:],
) -> bool {
    if java_proto::kick_player(jsrv, pmgr, username, reason) { return true; }
    return bedrock_proto::kick_player(bsrv, pmgr, username, reason);
}

fn sync_player_gamemode(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    is_op:    bool,
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            g_cc_jpkt.clear();
            java_packets::encode_game_event(g_cc_jpkt, JAVA_GAME_EVENT_CHANGE_GAMEMODE, p.gamemode);
            java_packets::encode_player_abilities(g_cc_jpkt, p.gamemode);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_set_player_game_type(g_cc_bpkt, p.gamemode);
            g_cc_bpkt2.clear();
            bedrock_packets::encode_update_abilities(g_cc_bpkt2, p.entity_id, p.gamemode, is_op);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt);
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt2);
                    break;
                }
            }
        },
    }
}

fn sync_player_teleport(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, TELEPORT_GRACE_NS);
    match p.edition {
        Java => {
            g_cc_jpkt.clear();
            java_packets::encode_sync_player_pos(g_cc_jpkt, p.x, p.y, p.z, p.yaw, p.pitch, JAVA_TELEPORT_SYNC_ID);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_move_player_teleport(
                g_cc_bpkt,
                p.entity_id as! u64,
                p.x as f32,
                (p.y + CMD_BEDROCK_EYE_HEIGHT) as f32,
                p.z as f32,
                p.pitch,
                p.yaw,
            );
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt);
                    break;
                }
            }
        },
    }
}

fn sync_player_inventory_by_name(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 || !pmgr.players[pidx].online { return; }
    match pmgr.players[pidx].edition {
        Java => { java_proto::sync_player_hotbar(jsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
        Bedrock => { bedrock_proto::sync_player_inventory(bsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
    }
}

fn sync_player_xp(
    jsrv:     java_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            g_cc_jpkt.clear();
            java_packets::encode_set_experience(g_cc_jpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {},
    }
}

fn eq_ci_name(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        let ca = if a[i] >= 'A' && a[i] <= 'Z' { a[i] + 32 } else { a[i] };
        let cb = if b[i] >= 'A' && b[i] <= 'Z' { b[i] + 32 } else { b[i] };
        if ca != cb { return false; }
    }
    return true;
}

fn find_online_player_ci(pmgr: player::Manager&, username: const u8[:]) -> i64 {
    let exact = player::find_by_name(pmgr, username);
    if exact >= 0 { return exact; }
    for i in pmgr.players.len {
        if pmgr.players[i].online && eq_ci_name(pmgr.players[i].username, username) {
            return i;
        }
    }
    return -1;
}

fn sync_player_op_change(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    op_level: u8,
    notify:   const u8[:],
) {
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    let clamped: u8 = if op_level > MAX_OP_LEVEL { MAX_OP_LEVEL } else { op_level };
    let is_op = clamped > 0;
    let msg: const u8[:] = if notify.len > 0 {
        notify
    } else if is_op {
        "You are now a server operator"
    } else {
        "You are no longer a server operator"
    };
    match p.edition {
        Java => {
            g_cc_jpkt.clear();
            java_packets::encode_system_chat_colored(g_cc_jpkt, msg, if is_op { "yellow" } else { "gray" }, false);
            // Vanilla Java EntityEvent op permission levels: 24 = OP 0 (/deop), 25..28 = OP 1..4 (/op)
            java_packets::encode_entity_event(g_cc_jpkt, p.entity_id, JAVA_ENTITY_EVENT_OP_BASE + clamped);
            java_packets::encode_commands_for_level(g_cc_jpkt, clamped);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_set_commands_enabled(g_cc_bpkt, true);
            g_cc_bpkt2.clear();
            bedrock_packets::encode_update_abilities(g_cc_bpkt2, p.entity_id, p.gamemode, is_op);
            g_cc_bpkt3.clear();
            bedrock_packets::encode_available_commands_for_level(g_cc_bpkt3, clamped);
            g_cc_bpkt4.clear();
            let op_i18n: const u8[:] = if is_op { "commands.op.message" } else { "commands.deop.message" };
            bedrock_packets::encode_text_translation_key(g_cc_bpkt4, op_i18n);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt);
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt2);
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt3);
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt4);
                    break;
                }
            }
        },
    }
}

fn send_private_message(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    message:  const u8[:],
) {
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            g_cc_jpkt.clear();
            java_packets::encode_system_chat(g_cc_jpkt, message, false);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_text(g_cc_bpkt, BEDROCK_TEXT_SYSTEM, "", message);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, g_cc_bpkt);
                    break;
                }
            }
        },
    }
}
