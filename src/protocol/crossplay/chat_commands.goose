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
const XPCC_MAX_TEXT_BYTES:             i64 = 4096;
const XPCC_MAX_WORLD_COORD:            f64 = 30000000.0;
const XPCC_MAX_ANGLE:                  f32 = 360000.0;

// Reusable module-level scratch buffers (distinct to prevent aliasing across concurrent packet builds).
var g_cc_jpkt:  u8[>..] = [];
var g_cc_bpkt:  u8[>..] = [];
var g_cc_bpkt2: u8[>..] = [];
var g_cc_bpkt3: u8[>..] = [];
var g_cc_bpkt4: u8[>..] = [];

fn xpcc_utf8_prefix_len(s: const u8[:], max_bytes: i64) -> i64 {
    if max_bytes <= 0 { return 0; }
    if s.len <= max_bytes { return s.len; }
    var n = max_bytes;
    while n > 0 && (s[n] & 0xC0) == 0x80 {
        n--;
    }
    return n;
}

fn xpcc_valid_coord(v: f64) -> bool {
    return v == v && v >= -XPCC_MAX_WORLD_COORD && v <= XPCC_MAX_WORLD_COORD;
}

fn xpcc_sanitize_angle(v: f32) -> f32 {
    if v != v || v < -XPCC_MAX_ANGLE || v > XPCC_MAX_ANGLE { return 0.0; }
    return v;
}

fn xpcc_clamp_xp_progress(v: f32) -> f32 {
    if v != v || v < 0.0 { return 0.0; }
    if v > 1.0 { return 1.0; }
    return v;
}

fn xpcc_find_java_play_conn(jsrv: java_proto::Server&, eid: i32) -> i64 {
    if eid < 0 { return -1; }
    for i in jsrv.conns.len {
        if jsrv.conns[i].fd >= 0
            && !jsrv.conns[i].tx_error
            && jsrv.conns[i].state == java_proto::ConnState.Play
            && jsrv.conns[i].entity_id == eid
        {
            return i;
        }
    }
    return -1;
}

fn xpcc_find_bedrock_spawned_peer(bsrv: bedrock_proto::Server&, pidx: i64) -> i64 {
    if pidx < 0 { return -1; }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active
            && !bsrv.peers[i].pending_disconnect
            && bsrv.peers[i].spawned
            && bsrv.peers[i].player_idx == pidx
        {
            return i;
        }
    }
    return -1;
}

fn kick_player(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    reason:   const u8[:],
) -> bool {
    if username.len == 0 { return false; }
    let rlen = xpcc_utf8_prefix_len(reason, XPCC_MAX_TEXT_BYTES);
    if java_proto::kick_player(jsrv, pmgr, username, reason[..rlen]) { return true; }
    return bedrock_proto::kick_player(bsrv, pmgr, username, reason[..rlen]);
}

fn sync_player_gamemode(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    is_op:    bool,
) {
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    let gm = if p.gamemode < 0 || p.gamemode > 3 { 0 } else { p.gamemode };
    match p.edition {
        Java => {
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                g_cc_jpkt.clear();
                java_packets::encode_game_event(g_cc_jpkt, JAVA_GAME_EVENT_CHANGE_GAMEMODE, gm);
                java_packets::encode_player_abilities(g_cc_jpkt, gm);
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
            }
        },
        Bedrock => {
            let peer_idx = xpcc_find_bedrock_spawned_peer(bsrv, pidx);
            if peer_idx >= 0 {
                g_cc_bpkt.clear();
                bedrock_packets::encode_set_player_game_type(g_cc_bpkt, gm);
                g_cc_bpkt2.clear();
                bedrock_packets::encode_update_abilities(g_cc_bpkt2, p.entity_id, gm, is_op);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt2);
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
    if eid < 0 || !xpcc_valid_coord(px) || !xpcc_valid_coord(py) || !xpcc_valid_coord(pz) { return; }
    let safe_pitch = xpcc_sanitize_angle(ppitch);
    let safe_yaw = xpcc_sanitize_angle(pyaw);
    g_cc_bpkt.clear();
    bedrock_packets::encode_move_player_teleport(
        g_cc_bpkt,
        eid as! u64,
        px as f32,
        (py + CMD_BEDROCK_EYE_HEIGHT) as f32,
        pz as f32,
        safe_pitch,
        safe_yaw,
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
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    if p.entity_id < 0 || !xpcc_valid_coord(p.x) || !xpcc_valid_coord(p.y) || !xpcc_valid_coord(p.z) { return; }
    let pyaw = xpcc_sanitize_angle(p.yaw);
    let ppitch = xpcc_sanitize_angle(p.pitch);
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, TELEPORT_GRACE_NS);
    match p.edition {
        Java => {
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                g_cc_jpkt.clear();
                java_packets::encode_sync_player_pos(g_cc_jpkt, p.x, p.y, p.z, pyaw, ppitch, JAVA_TELEPORT_SYNC_ID);
                jsrv.conns[ci].pending_teleport_id = JAVA_TELEPORT_SYNC_ID;
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
            }
        },
        Bedrock => {
            let peer_idx = xpcc_find_bedrock_spawned_peer(bsrv, pidx);
            if peer_idx >= 0 {
                send_bedrock_teleport_pkt(bsrv, peer_idx, p.entity_id, p.x, p.y, p.z, ppitch, pyaw);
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
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    if !pmgr.players[pidx].online { return; }
    let edition = pmgr.players[pidx].edition;
    let eid = pmgr.players[pidx].entity_id;
    let new_dim = pmgr.players[pidx].dim;
    let px = pmgr.players[pidx].x;
    let py = pmgr.players[pidx].y;
    let pz = pmgr.players[pidx].z;
    if eid < 0 || !xpcc_valid_coord(px) || !xpcc_valid_coord(py) || !xpcc_valid_coord(pz) { return; }
    let pyaw = xpcc_sanitize_angle(pmgr.players[pidx].yaw);
    let ppitch = xpcc_sanitize_angle(pmgr.players[pidx].pitch);
    let dim_changed = old_dim != new_dim;
    player::mark_server_teleport(pmgr.players[pidx], px, py, pz, TELEPORT_GRACE_NS);
    match edition {
        Java => {
            var conn_fd: i64 = -1;
            let ci = xpcc_find_java_play_conn(jsrv, eid);
            if ci >= 0 {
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
            let peer_idx = xpcc_find_bedrock_spawned_peer(bsrv, pidx);
            if peer_idx >= 0 {
                let prev_peer_dim = bsrv.peers[peer_idx].current_dim;
                if prev_peer_dim != new_dim {
                    remove_dim = prev_peer_dim;
                    if bedrock_proto::initiate_bedrock_dimension_change(bsrv, peer_idx, w, pmgr, new_dim, px, py, pz, false) {
                        peer_dim_changed = true;
                    }
                }
                if !peer_dim_changed {
                    send_bedrock_teleport_pkt(bsrv, peer_idx, eid, px, py, pz, ppitch, pyaw);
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
    let pidx = find_online_player_ci(pmgr, username);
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
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online || p.entity_id < 0 { return; }
    let progress = xpcc_clamp_xp_progress(p.xp_state.progress);
    let level = if p.xp_state.level < 0 { 0 } else { p.xp_state.level };
    let total_xp = if p.xp_state.total_xp < 0 { 0 } else { p.xp_state.total_xp };
    match p.edition {
        Java => {
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                g_cc_jpkt.clear();
                java_packets::encode_set_experience(g_cc_jpkt, progress, level, total_xp);
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
            }
        },
        Bedrock => {
            g_cc_bpkt.clear();
            bedrock_packets::encode_update_xp_attributes(
                g_cc_bpkt,
                p.entity_id as! u64,
                level,
                progress,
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
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online || p.entity_id < 0 { return; }
    let progress = xpcc_clamp_xp_progress(p.xp_state.progress);
    let level = if p.xp_state.level < 0 { 0 } else { p.xp_state.level };
    let total_xp = if p.xp_state.total_xp < 0 { 0 } else { p.xp_state.total_xp };
    match p.edition {
        Java => {
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                g_cc_jpkt.clear();
                java_packets::encode_set_experience(g_cc_jpkt, progress, level, total_xp);
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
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
    if username.len == 0 { return -1; }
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
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                let msg_len = xpcc_utf8_prefix_len(msg, XPCC_MAX_TEXT_BYTES);
                g_cc_jpkt.clear();
                java_packets::encode_system_chat_colored(g_cc_jpkt, msg[..msg_len], if is_op { "yellow" } else { "gray" }, false);
                // Vanilla Java EntityEvent op permission levels: 24 = OP 0 (/deop), 25..28 = OP 1..4 (/op)
                java_packets::encode_entity_event(g_cc_jpkt, p.entity_id, JAVA_ENTITY_EVENT_OP_BASE + clamped);
                java_packets::encode_commands_for_level(g_cc_jpkt, clamped);
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
            }
        },
        Bedrock => {
            let peer_idx = xpcc_find_bedrock_spawned_peer(bsrv, pidx);
            if peer_idx >= 0 {
                g_cc_bpkt.clear();
                bedrock_packets::encode_set_commands_enabled(g_cc_bpkt, true);
                g_cc_bpkt2.clear();
                bedrock_packets::encode_update_abilities(g_cc_bpkt2, p.entity_id, p.gamemode, is_op);
                g_cc_bpkt3.clear();
                bedrock_packets::encode_available_commands_for_level(g_cc_bpkt3, clamped);
                g_cc_bpkt4.clear();
                let op_i18n: const u8[:] = if is_op { "commands.op.message" } else { "commands.deop.message" };
                bedrock_packets::encode_text_translation_key(g_cc_bpkt4, op_i18n);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt2);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt3);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt4);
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
    if message.len == 0 { return; }
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    let msg_len = xpcc_utf8_prefix_len(message, XPCC_MAX_TEXT_BYTES);
    if msg_len == 0 { return; }
    match p.edition {
        Java => {
            let ci = xpcc_find_java_play_conn(jsrv, p.entity_id);
            if ci >= 0 {
                g_cc_jpkt.clear();
                java_packets::encode_system_chat(g_cc_jpkt, message[..msg_len], false);
                java_proto::send_conn(jsrv.conns[ci], g_cc_jpkt);
            }
        },
        Bedrock => {
            let peer_idx = xpcc_find_bedrock_spawned_peer(bsrv, pidx);
            if peer_idx >= 0 {
                g_cc_bpkt.clear();
                bedrock_packets::encode_text(g_cc_bpkt, BEDROCK_TEXT_SYSTEM, "", message[..msg_len]);
                bedrock_proto::send_reliable(bsrv, peer_idx, g_cc_bpkt);
            }
        },
    }
}
