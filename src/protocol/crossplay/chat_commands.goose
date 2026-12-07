// Cross-edition admin & player command synchronization (kick, gamemode, teleport, inventory, XP, op, whisper).
namespace crossplay;

import math;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.chat_ui;
import protocol.crossplay.chat_bossbar;
import protocol.crossplay.chat_pl9;
import entity.player;
import world.world;

const JAVA_GAME_EVENT_CHANGE_GAMEMODE: u8  = 3;
const JAVA_GAME_EVENT_WAIT_CHUNKS:     u8  = 13;
const JAVA_RESPAWN_KEEP_ALL_DATA:      u8  = 3;
const JAVA_SUPERFLAT_SEA_LEVEL:        i32 = -63;
const JAVA_DIM_TP_CHUNK_BATCH:         i32 = 9;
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

fn send_bedrock_teleport_pkt(
    bsrv:     bedrock_proto::Server&,
    peer_idx: i64,
    eid:      i32,
    px:       f64,
    py:       f64,
    pz:       f64,
    ppitch:   f32,
    pyaw:     f32,
) {
    g_cc_bpkt.clear();
    bedrock_packets::encode_move_player_teleport(
        g_cc_bpkt,
        eid as! u64,
        px as f32,
        (py + CMD_BEDROCK_EYE_HEIGHT) as f32,
        pz as f32,
        ppitch,
        pyaw,
    );
    bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt);
}

// Legacy same-dimension teleport sync (prefer `sync_player_teleport_dim` when `w` and `old_dim` are available).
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
                    c.pending_teleport_id = JAVA_TELEPORT_SYNC_ID;
                    java_proto::send_conn(c, g_cc_jpkt);
                    break;
                }
            }
        },
        Bedrock => {
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    send_bedrock_teleport_pkt(bsrv, i, p.entity_id, p.x, p.y, p.z, p.pitch, p.yaw);
                    break;
                }
            }
        },
    }
}

// Dimension-aware teleport sync for console / plugin / remote teleports.
// Transitions Java peers via `encode_respawn_dim` + chunk queue reset when `old_dim != p.dim`,
// transitions Bedrock peers via `initiate_bedrock_dimension_change(..., false)` when `current_dim != p.dim`,
// and updates same-edition & cross-edition observer visibility across `old_dim` -> `new_dim`.
fn sync_player_teleport_dim(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    w:        world::World&,
    pmgr:     player::Manager&,
    username: const u8[:],
    old_dim:  i32,
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    if !pmgr.players[pidx].online { return; }
    let edition = pmgr.players[pidx].edition;
    let eid = pmgr.players[pidx].entity_id;
    let new_dim = pmgr.players[pidx].dim;
    let px = pmgr.players[pidx].x;
    let py = pmgr.players[pidx].y;
    let pz = pmgr.players[pidx].z;
    let pyaw = pmgr.players[pidx].yaw;
    let ppitch = pmgr.players[pidx].pitch;
    let dim_changed = old_dim != new_dim;
    player::mark_server_teleport(pmgr.players[pidx], px, py, pz, TELEPORT_GRACE_NS);
    match edition {
        Java => {
            var conn_fd: i64 = -1;
            for ci in jsrv.conns.len {
                if jsrv.conns[ci].fd >= 0 && jsrv.conns[ci].entity_id == eid {
                    conn_fd = jsrv.conns[ci].fd;
                    let ncx = world::floor_div16(floor(px) as i32);
                    let ncz = world::floor_div16(floor(pz) as i32);
                    if dim_changed {
                        jsrv.conns[ci].last_cx = ncx;
                        jsrv.conns[ci].last_cz = ncz;
                        jsrv.conns[ci].loaded_chunks.clear();
                        jsrv.conns[ci].chunk_queue.clear();
                        jsrv.conns[ci].chunk_q_head = 0;
                        jsrv.conns[ci].open_window_id = 0;
                        jsrv.conns[ci].open_window_type = 0;
                        pmgr.players[pidx].meta_dirty = true;
                        let sea_level = if new_dim == world::DIM_OVERWORLD && w.is_superflat {
                            JAVA_SUPERFLAT_SEA_LEVEL
                        } else {
                            java_packets::java_dimension_sea_level(new_dim)
                        };
                        g_cc_jpkt.clear();
                        java_packets::encode_respawn_dim(g_cc_jpkt, java_packets::RespawnInfo {
                            hashed_seed:       java_proto::respawn_seed_hash(w.seed),
                            gamemode:          pmgr.players[pidx].gamemode,
                            previous_gamemode: pmgr.players[pidx].previous_gamemode,
                            is_flat:           new_dim == world::DIM_OVERWORLD && w.is_superflat,
                            has_death_pos:     pmgr.players[pidx].has_last_death,
                            death_pos:         pmgr.players[pidx].last_death_pos,
                            death_dim:         pmgr.players[pidx].last_death_dim,
                            sea_level:         sea_level,
                            data_kept:         JAVA_RESPAWN_KEEP_ALL_DATA,
                        }, new_dim);
                        java_packets::encode_player_abilities(g_cc_jpkt, pmgr.players[pidx].gamemode);
                        java_packets::encode_change_difficulty(g_cc_jpkt, jsrv.difficulty, false);
                        java_packets::encode_sync_player_pos(g_cc_jpkt, px, py, pz, pyaw, ppitch, JAVA_TELEPORT_SYNC_ID);
                        jsrv.conns[ci].pending_teleport_id = JAVA_TELEPORT_SYNC_ID;
                        java_packets::encode_respawn_world_clocks(
                            g_cc_jpkt,
                            w.age,
                            w.daytime,
                            w.day_night_cycle && !w.always_day && !w.tick_frozen,
                        );
                        java_packets::encode_game_event(g_cc_jpkt, JAVA_GAME_EVENT_WAIT_CHUNKS, 0.0);
                        java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
                        java_proto::update_chunk_window(jsrv, jsrv.conns[ci], ncx, ncz);
                        java_proto::pump_chunk_queue_dim(jsrv.conns[ci], w, new_dim, JAVA_DIM_TP_CHUNK_BATCH);
                    } else {
                        g_cc_jpkt.clear();
                        java_packets::encode_sync_player_pos(g_cc_jpkt, px, py, pz, pyaw, ppitch, JAVA_TELEPORT_SYNC_ID);
                        jsrv.conns[ci].pending_teleport_id = JAVA_TELEPORT_SYNC_ID;
                        java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
                        if ncx != jsrv.conns[ci].last_cx || ncz != jsrv.conns[ci].last_cz {
                            jsrv.conns[ci].last_cx = ncx;
                            jsrv.conns[ci].last_cz = ncz;
                            java_proto::update_chunk_window(jsrv, jsrv.conns[ci], ncx, ncz);
                            java_proto::pump_chunk_queue_dim(jsrv.conns[ci], w, new_dim, JAVA_DIM_TP_CHUNK_BATCH);
                        }
                    }
                    break;
                }
            }
            if dim_changed {
                if conn_fd >= 0 {
                    g_cc_jpkt.clear();
                    java_packets::encode_remove_entity(g_cc_jpkt, eid);
                    java_proto::broadcast_play_except_dim(jsrv, pmgr, old_dim, conn_fd, g_cc_jpkt);
                    g_cc_jpkt.clear();
                    java_proto::encode_respawn_pairing(g_cc_jpkt, pmgr.players[pidx]);
                    java_proto::broadcast_play_except_dim(jsrv, pmgr, new_dim, conn_fd, g_cc_jpkt);
                }
                if pmgr.players[pidx].bedrock_spawned && has_active_bedrock(bsrv) {
                    g_cc_bpkt.clear();
                    bedrock_packets::encode_remove_actor(g_cc_bpkt, eid);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, old_dim, g_cc_bpkt);
                    g_cc_bpkt.clear();
                    bedrock_packets::encode_add_player(
                        g_cc_bpkt,
                        pmgr.players[pidx].uuid,
                        pmgr.players[pidx].username,
                        eid,
                        px as f32,
                        py as f32,
                        pz as f32,
                        ppitch,
                        pyaw,
                        pmgr.players[pidx].gamemode,
                    );
                    bedrock_proto::broadcast_game_packet_dim(bsrv, new_dim, g_cc_bpkt);
                }
            }
        },
        Bedrock => {
            var remove_dim = old_dim;
            var peer_dim_changed = false;
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    let prev_peer_dim = bsrv.peers[i].current_dim;
                    if prev_peer_dim != new_dim {
                        remove_dim = prev_peer_dim;
                        if bedrock_proto::initiate_bedrock_dimension_change(bsrv, i, w, pmgr, new_dim, px, py, pz, false) {
                            peer_dim_changed = true;
                        }
                    }
                    if !peer_dim_changed {
                        send_bedrock_teleport_pkt(bsrv, i, eid, px, py, pz, ppitch, pyaw);
                    }
                    break;
                }
            }
            if remove_dim != new_dim {
                pmgr.players[pidx].meta_dirty = true;
                if pmgr.players[pidx].java_spawned && has_active_java(jsrv) {
                    g_cc_jpkt.clear();
                    java_packets::encode_remove_entity(g_cc_jpkt, eid);
                    java_proto::broadcast_play_dim(jsrv, pmgr, remove_dim, g_cc_jpkt);
                    g_cc_jpkt.clear();
                    java_proto::encode_respawn_pairing(g_cc_jpkt, pmgr.players[pidx]);
                    java_proto::broadcast_play_dim(jsrv, pmgr, new_dim, g_cc_jpkt);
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

// Cross-edition XP synchronization (Java SetExperience + Bedrock UpdateAttributes XP).
fn sync_player_xp_crossplay(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    pmgr:       player::Manager&,
    username:   const u8[:],
    world_tick: u64,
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
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_update_xp_attributes(
                g_cc_bpkt,
                p.entity_id as! u64,
                p.xp_state.level,
                p.xp_state.progress,
                world_tick,
            );
            bedrock_proto::sync_player_xp_packet(bsrv, p.entity_id, g_cc_bpkt);
        },
    }
}

// Legacy 3-arg Java-only wrapper preserved for tick_players.goose until migrated to `sync_player_xp_crossplay`.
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
