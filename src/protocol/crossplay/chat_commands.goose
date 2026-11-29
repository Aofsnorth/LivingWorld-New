// Cross-edition chat, system/private messaging, and player admin command synchronization.
namespace crossplay;

import std;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import entity.player;

fn broadcast_chat(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    sender:  const u8[:],
    message: const u8[:],
) {
    var line: u8[>..] = [];
    format(line, "<", sender, "> ", message);
    java_proto::broadcast_system_chat(jsrv, line);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, 0, "", line);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_system_message(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    java_proto::broadcast_system_chat(jsrv, message);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, 0, "", message);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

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
            var pkt: u8[>..] = [];
            java_packets::encode_game_event(pkt, 3, p.gamemode);
            java_packets::encode_player_abilities(pkt, p.gamemode);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var gt: u8[>..] = [];
            bedrock_packets::encode_set_player_game_type(gt, p.gamemode);
            var ab: u8[>..] = [];
            bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, is_op);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, gt);
                    bedrock_proto::send_reliable(bsrv, i, ab);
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
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    match p.edition {
        Java => {
            var tp: u8[>..] = [];
            java_packets::encode_sync_player_pos(tp, p.x, p.y, p.z, p.yaw, p.pitch, 998);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, tp);
                    break;
                }
            }
        },
        Bedrock => {
            var tp: u8[>..] = [];
            bedrock_packets::encode_move_player_teleport(
                tp,
                p.entity_id as! u64,
                p.x as f32,
                (p.y + 1.62) as f32,
                p.z as f32,
                p.pitch,
                p.yaw,
            );
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, tp);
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
            var xp: u8[>..] = [];
            java_packets::encode_set_experience(xp, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, xp);
                    break;
                }
            }
        },
        Bedrock => {},
    }
}

fn send_private_message(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    message:  const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_system_chat(pkt, message, false);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var pkt: u8[>..] = [];
            bedrock_packets::encode_text(pkt, 0, "", message);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, pkt);
                    break;
                }
            }
        },
    }
}
