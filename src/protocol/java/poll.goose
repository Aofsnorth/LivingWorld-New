// Java Edition TCP poll loop and open-furnace UI synchronization.
namespace java_proto;

import std;
import os;
import core.net;
import gameplay.permission;
import gameplay.anticheat;
import gameplay.item;
import plugin.plugin;
import entity.drops;
import gameplay.container;
import world.world;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.boat;
import command.command;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.handshake;
import protocol.java.handlers;
import protocol.java.play_actions_containers;
import protocol.java.respawn;

// Cap packets drained per connection per 50ms tick so a client burst cannot stall the server loop.
// `RX_BUF_CAP` (32773 = 32 KiB payload + 5-byte VarInt length prefix) is declared alongside `JavaConn.rx_buf` in `types.goose`.
const MAX_PACKETS_PER_TICK:          i32 = 256;
const MAX_RX_PACKET_LEN:             i32 = 32768;
const MAX_FRAME_LEN_VARINT_BYTES:    i64 = 3;
const MAXIMUM_UNCOMPRESSED_LENGTH:   i32 = 8388608;
const MAX_PRE_AUTH_CONNS:            i32 = 64;
const PRE_AUTH_CONNS_MARGIN:         i32 = 32;
const MAX_PRE_AUTH_CONNS_HARD:       i32 = 512;
const MAX_PRE_AUTH_CONNS_PER_IP:     i32 = 16;
const MAX_TOTAL_CONNS_HARD:          i32 = 1024;
const CONN_REUSE_THRESHOLD:          i64 = 32;
const PRE_AUTH_IDLE_TIMEOUT_TICKS:   i64 = 200; // 10s at 20 Hz for Handshake/Status/Login
const MAX_DISCONNECT_SAVES_PER_TICK: i64 = 2;
const DISCONNECT_SAVE_BUDGET_NS:     i64 = 4000000; // 4 ms per tick for queued disconnect saves

struct PendingDisconnectSave {
    username:    u8[..32] = "",
    dir_offset:  i64      = 0,
    dir_len:     i64      = 0,
    path_offset: i64      = 0,
    path_len:    i64      = 0,
    data_offset: i64      = 0,
    data_len:    i64      = 0,
    done:        bool     = false,
}

// Module-level static zero template so `poll()` never materializes >176 KiB `JavaConn`
// struct literals on the call stack when growing `s.conns` (BH-R1-229 / VP-PF03).
var g_zero_java_conn: JavaConn = JavaConn {};

// Module-level scratch buffers reused across ticks/connections to avoid per-tick allocations.
var g_poll_pkt:               u8[>..]                    = [];
var g_ka_pkt:                 u8[>..]                    = [];
var g_rx_tmp:                 u8[>..]                    = [];
var g_rx_tail_dec:            u8[>..]                    = [];
var g_rx_decomp:              u8[>..]                    = [];
var g_dc_save_queue:          PendingDisconnectSave[>..] = [];
var g_dc_save_head:           i64                        = 0;
var g_dc_save_blob:           u8[>..]                    = [];
var g_dc_save_dir:            u8[>..]                    = [];
var g_dc_save_fname:          u8[>..]                    = [];
var g_dc_save_path:           u8[>..]                    = [];
var g_dc_save_json:           u8[>..]                    = [];
var g_immediate_respawn_init: bool                       = false;
var g_last_immediate_respawn: bool                       = false;

fn reset_immediate_respawn_sync() {
    g_immediate_respawn_init = false;
    g_last_immediate_respawn = false;
}

// Detect per-tick flips of `command::g_gamerules.immediate_respawn` (initialized silently on first tick)
// and broadcast Java 26.3 GameEvent(11, 1.0/0.0) to all online Play clients (ICR-VP-PL06-02).
fn sync_immediate_respawn_gamerule(s: Server&) -> bool {
    let cur = command::g_gamerules.immediate_respawn;
    if !g_immediate_respawn_init {
        g_immediate_respawn_init = true;
        g_last_immediate_respawn = cur;
        return false;
    }
    if cur == g_last_immediate_respawn {
        return false;
    }
    g_last_immediate_respawn = cur;
    g_poll_pkt.clear();
    java_packets::encode_immediate_respawn_event(g_poll_pkt, cur);
    broadcast_play(s, g_poll_pkt);
    return true;
}

fn sync_open_furnaces(s: Server&, containers: container::Store&) {
    for &c in s.conns {
        let is_furn_win = c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22;
        if c.fd < 0 || c.open_window_id <= 0 || !is_furn_win { continue; }
        match c.state {
            Play => {
                let fidx = container::find_furnace_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if fidx >= 0 {
                    let wid = c.open_window_id;
                    g_poll_pkt.clear();
                    java_packets::encode_set_container_data(g_poll_pkt, wid, 0, containers.furnaces[fidx].burn_ticks as i16);
                    java_packets::encode_set_container_data(g_poll_pkt, wid, 1, containers.furnaces[fidx].burn_max as i16);
                    java_packets::encode_set_container_data(g_poll_pkt, wid, 2, containers.furnaces[fidx].cook_ticks as i16);
                    java_packets::encode_set_container_data(g_poll_pkt, wid, 3, container::cook_time_for(containers.furnaces[fidx].kind) as i16);
                    java_packets::encode_set_container_slot(g_poll_pkt, wid, c.state_id, 0, containers.furnaces[fidx].input.item_id, containers.furnaces[fidx].input.count);
                    java_packets::encode_set_container_slot(g_poll_pkt, wid, c.state_id, 1, containers.furnaces[fidx].fuel.item_id, containers.furnaces[fidx].fuel.count);
                    java_packets::encode_set_container_slot(g_poll_pkt, wid, c.state_id, 2, containers.furnaces[fidx].output.item_id, containers.furnaces[fidx].output.count);
                    send_conn(c, g_poll_pkt);
                }
            },
            _ => {},
        }
    }
}

fn clear_conn_fd_state(fd: i64) {
    if fd < 0 { return; }
    jhs_clear_pending_mandatory_packs(fd);
    jhs_clear_online_auth(fd);
    var i: i64 = 0;
    while i < g_chunk_paces.len {
        if g_chunk_paces[i].fd == fd {
            let last = g_chunk_paces.len - 1;
            if i != last {
                g_chunk_paces[i] = g_chunk_paces[last];
            }
            g_chunk_paces.pop();
        } else {
            i++;
        }
    }
}

fn bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn compact_disconnect_save_queue() {
    while g_dc_save_head < g_dc_save_queue.len && g_dc_save_queue[g_dc_save_head].done {
        g_dc_save_head++;
    }
    if g_dc_save_head >= g_dc_save_queue.len {
        g_dc_save_queue.clear();
        g_dc_save_head = 0;
        g_dc_save_blob.clear();
    }
}

fn write_pending_disconnect_save(entry: PendingDisconnectSave&) {
    if entry.done { return; }
    entry.done = true;
    let d0 = entry.dir_offset;
    let d1 = d0 + entry.dir_len;
    let p0 = entry.path_offset;
    let p1 = p0 + entry.path_len;
    let b0 = entry.data_offset;
    let b1 = b0 + entry.data_len;
    if d0 < 0 || d1 < d0 || d1 > g_dc_save_blob.len { return; }
    if p0 < 0 || p1 < p0 || p1 > g_dc_save_blob.len { return; }
    if b0 < 0 || b1 < b0 || b1 > g_dc_save_blob.len { return; }
    let _ = make_dir(g_dc_save_blob[d0..d1]);
    let _ = write_file_atomic(g_dc_save_blob[p0..p1], g_dc_save_blob[b0..b1]);
}

// Snapshot disconnecting player JSON in memory so burst disconnects cannot stall the 20 Hz tick thread (BH-R1-234).
fn enqueue_disconnect_save(save_dir: const u8[:], p: player::Player&) {
    g_dc_save_dir.clear();
    format(g_dc_save_dir, save_dir, "/playerdata");
    g_dc_save_fname.clear();
    player::format_uuid(p.uuid, g_dc_save_fname);
    g_dc_save_fname.append(".json");
    g_dc_save_path.clear();
    format(g_dc_save_path, g_dc_save_dir, "/", g_dc_save_fname);
    g_dc_save_json.clear();
    player_persistence::write_player_json(p, g_dc_save_json);

    var i = g_dc_save_head;
    while i < g_dc_save_queue.len {
        if !g_dc_save_queue[i].done {
            let p0 = g_dc_save_queue[i].path_offset;
            let p1 = p0 + g_dc_save_queue[i].path_len;
            if p0 >= 0 && p1 >= p0 && p1 <= g_dc_save_blob.len && bytes_eq(g_dc_save_blob[p0..p1], g_dc_save_path) {
                g_dc_save_queue[i].done = true;
            }
        }
        i++;
    }

    let dir_off = g_dc_save_blob.len;
    g_dc_save_blob.append(g_dc_save_dir);
    let path_off = g_dc_save_blob.len;
    g_dc_save_blob.append(g_dc_save_path);
    let data_off = g_dc_save_blob.len;
    g_dc_save_blob.append(g_dc_save_json);

    var entry = PendingDisconnectSave {
        dir_offset:  dir_off,
        dir_len:     g_dc_save_dir.len,
        path_offset: path_off,
        path_len:    g_dc_save_path.len,
        data_offset: data_off,
        data_len:    g_dc_save_json.len,
        done:        false,
    };
    for ui in p.username.len {
        if ui < 32 { entry.username.push(p.username[ui]); }
    }
    g_dc_save_queue.push(entry);
}

fn flush_disconnect_save_for_username(name: const u8[:]) {
    if name.len == 0 || g_dc_save_head >= g_dc_save_queue.len { return; }
    var i = g_dc_save_head;
    while i < g_dc_save_queue.len {
        if !g_dc_save_queue[i].done && command::eq_ci(g_dc_save_queue[i].username, name) {
            write_pending_disconnect_save(g_dc_save_queue[i]);
        }
        i++;
    }
    compact_disconnect_save_queue();
}

fn flush_disconnect_saves_budgeted(max_saves: i64, budget_ns: i64) {
    if g_dc_save_head >= g_dc_save_queue.len {
        compact_disconnect_save_queue();
        return;
    }
    let start_ns = clock_ns();
    var written: i64 = 0;
    while g_dc_save_head < g_dc_save_queue.len {
        if g_dc_save_queue[g_dc_save_head].done {
            g_dc_save_head++;
            continue;
        }
        if written >= max_saves || (written > 0 && (clock_ns() - start_ns) >= budget_ns) {
            break;
        }
        write_pending_disconnect_save(g_dc_save_queue[g_dc_save_head]);
        g_dc_save_head++;
        written++;
    }
    compact_disconnect_save_queue();
}

fn flush_all_disconnect_saves() {
    while g_dc_save_head < g_dc_save_queue.len {
        write_pending_disconnect_save(g_dc_save_queue[g_dc_save_head]);
        g_dc_save_head++;
    }
    compact_disconnect_save_queue();
}

fn stop(s: Server&) {
    flush_all_disconnect_saves();
    for &c in s.conns {
        if c.fd >= 0 {
            clear_conn_fd_state(c.fd);
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
        }
        c.compression_threshold = -1;
        c.login_finished_sent = false;
        c.player_idx = -1;
        c.entity_id = 0;
        c.tx_error = false;
        c.tx_buf.clear();
        c.tx_head = 0;
        c.rx_buf.clear();
        c.rx_head = 0;
        c.loaded_chunks.clear();
        c.chunk_queue.clear();
        c.chunk_q_head = 0;
    }
    g_any_tx_pending = false;
    if s.listen_fd >= 0 {
        net::close(s.listen_fd);
        s.listen_fd = -1;
    }
}

fn is_conn_rx_encrypted(fd: i64) -> bool {
    if g_jhs_online_auth.len == 0 || fd < 0 { return false; }
    let idx = jhs_find_online_auth(fd);
    return idx >= 0 && g_jhs_online_auth[idx].rx_encrypted;
}

// Decrypt unconsumed pipelined bytes in place right after a packet handler enables RX encryption (e.g. SB_LOGIN_KEY).
fn decrypt_rx_tail(fd: i64, use_tmp: bool, c: JavaConn&, start: i64) -> bool {
    g_rx_tail_dec.clear();
    if use_tmp {
        if start < 0 || start >= g_rx_tmp.len { return true; }
        g_rx_tail_dec.append(g_rx_tmp[start..]);
        if !jhs_decrypt_rx_in_place(fd, g_rx_tail_dec) {
            g_rx_tail_dec.clear();
            return false;
        }
        for i in g_rx_tail_dec.len {
            if start + i < g_rx_tmp.len {
                g_rx_tmp[start + i] = g_rx_tail_dec[i];
            }
        }
    } else {
        if start < 0 || start >= c.rx_buf.len { return true; }
        g_rx_tail_dec.append(c.rx_buf[start..]);
        if !jhs_decrypt_rx_in_place(fd, g_rx_tail_dec) {
            g_rx_tail_dec.clear();
            return false;
        }
        for i in g_rx_tail_dec.len {
            if start + i < c.rx_buf.len {
                c.rx_buf[start + i] = g_rx_tail_dec[i];
            }
        }
    }
    g_rx_tail_dec.clear();
    return true;
}

fn is_pre_auth_state(st: ConnState) -> bool {
    return st == ConnState.Handshake || st == ConnState.Status || st == ConnState.Login;
}

fn pre_auth_conn_limit(s: Server&) -> i32 {
    if s.max_p >= MAX_PRE_AUTH_CONNS_HARD - PRE_AUTH_CONNS_MARGIN {
        return MAX_PRE_AUTH_CONNS_HARD;
    }
    if s.max_p > MAX_PRE_AUTH_CONNS - PRE_AUTH_CONNS_MARGIN {
        return s.max_p + PRE_AUTH_CONNS_MARGIN;
    }
    return MAX_PRE_AUTH_CONNS;
}

fn count_pre_auth_conns(s: Server&) -> i32 {
    var cnt: i32 = 0;
    for &c in s.conns {
        if c.fd >= 0 && is_pre_auth_state(c.state) {
            cnt++;
        }
    }
    return cnt;
}

fn total_conn_limit(s: Server&, pre_auth_limit: i32) -> i32 {
    let mp = if s.max_p > 0 { s.max_p } else { 0 };
    if mp >= MAX_TOTAL_CONNS_HARD - pre_auth_limit {
        return MAX_TOTAL_CONNS_HARD;
    }
    return mp + pre_auth_limit;
}

fn count_active_conns(s: Server&) -> i32 {
    var cnt: i32 = 0;
    for &c in s.conns {
        if c.fd >= 0 && c.state != ConnState.Closed {
            cnt++;
        }
    }
    return cnt;
}

fn peer_ip_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn count_pre_auth_conns_for_ip(s: Server&, ip: const u8[:]) -> i32 {
    if ip.len == 0 { return 0; }
    var cnt: i32 = 0;
    for &c in s.conns {
        if c.fd >= 0 && is_pre_auth_state(c.state) && peer_ip_eq(c.peer_ip, ip) {
            cnt++;
        }
    }
    return cnt;
}

// Reset a closed `JavaConn` slot in place without constructing a >176 KiB stack literal
// or zero-filling unused tails of `rx_buf`/`tx_buf`/`loaded_chunks`/`chunk_queue` (BH-R1-229).
fn reset_java_conn_in_place(c: JavaConn&, cfd: i64, tick: i64, peer_ip: const u8[:]) {
    c.fd = cfd;
    c.peer_ip.clear();
    for pi in peer_ip.len {
        if pi < 46 { c.peer_ip.push(peer_ip[pi]); }
    }
    c.state = ConnState.Handshake;
    c.protocol_version = 0;
    c.username.clear();
    c.player_idx = -1;
    c.entity_id = 0;
    c.last_cx = 0;
    c.last_cz = 0;
    c.client_view_dist = 0;
    c.pending_teleport_id = 0;
    c.compression_threshold = -1;
    c.keep_alive_tick = tick;
    c.last_keep_alive_id = -1;
    c.tx_error = false;
    c.death_sent = false;
    c.pending_death_health = false;
    c.respawn_tick = -1;
    c.receives_waypoints = false;
    for i in 3 { c.tracked_motion[i] = 0.0; }
    c.login_finished_sent = false;
    c.cfg_known_packs_ack = false;
    c.cfg_registries_sent = false;
    c.cfg_wait_polls = 0;
    c.open_window_id = 0;
    c.next_window_id = 1;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.open_bx = 0;
    c.open_by = 0;
    c.open_bz = 0;
    c.open_dim = 0;
    c.state_id = 1;
    c.cursor = item::empty_stack();
    c.drag_active = false;
    c.drag_mode = 0;
    c.drag_win_id = 0;
    c.drag_slots.clear();
    for i in 9 { c.craft_grid[i] = item::empty_stack(); }
    for i in 2 { c.enchant_slots[i] = item::empty_stack(); }
    for i in 3 {
        c.enchant_costs[i] = 0;
        c.enchant_ids[i] = 0;
        c.enchant_lvls[i] = 0;
    }
    c.enchant_bookshelves = 0;
    c.loaded_chunks.clear();
    c.chunk_queue.clear();
    c.chunk_q_head = 0;
    c.initial_chunk_sent = false;
    c.rx_buf.clear();
    c.rx_head = 0;
    c.tx_buf.clear();
    c.tx_head = 0;
}

// Trim trailing closed slots above CONN_REUSE_THRESHOLD so burst allocations do not stay pinned,
// while preserving index stability below 32 slots expected by protocol tests.
fn trim_trailing_closed_conns(s: Server&) {
    while s.conns.len > CONN_REUSE_THRESHOLD {
        let last = s.conns.len - 1;
        if s.conns[last].fd < 0 && s.conns[last].state == ConnState.Closed {
            s.conns.pop();
        } else {
            break;
        }
    }
}

fn disconnect_java_conn(
    s:          Server&,
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    reason:     const u8[:],
) {
    let was_play = c.state == ConnState.Play || (c.state == ConnState.Closed && c.tx_error);
    if c.fd >= 0 {
        clear_conn_fd_state(c.fd);
        net::close(c.fd);
    }
    c.fd = -1;
    c.state = ConnState.Closed;
    c.compression_threshold = -1;
    c.login_finished_sent = false;
    close_open_barrel_for_conn(s, c, w, pmgr);
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.drag_active = false;
    c.drag_slots.clear();
    c.tx_error = false;
    c.tx_buf.clear();
    c.tx_head = 0;
    c.rx_buf.clear();
    c.rx_head = 0;
    c.loaded_chunks.clear();
    c.chunk_queue.clear();
    c.chunk_q_head = 0;
    if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
        // Return any held cursor/crafting/enchanting items before persisting playerdata.
        let pidx = c.player_idx;
        let dc_dim = pmgr.players[pidx].dim;
        let dc_x = pmgr.players[pidx].x;
        let dc_y = pmgr.players[pidx].y + 1.32;
        let dc_z = pmgr.players[pidx].z;
        let dc_pitch = pmgr.players[pidx].pitch;
        let dc_yaw = pmgr.players[pidx].yaw;
        if !item::is_empty(c.cursor) {
            let rem = player::give_item_remainder(pmgr.players[pidx], c.cursor);
            if rem > 0 {
                let dstack = item::ItemStack { item_id: c.cursor.item_id, count: rem, durability: c.cursor.durability, potion_id: c.cursor.potion_id };
                let _ = drops::spawn_from_player_dim(drop_store, dc_dim, dc_x, dc_y, dc_z, dc_pitch, dc_yaw, dstack);
            }
            c.cursor = item::empty_stack();
        }
        for gi in 9 {
            if !item::is_empty(c.craft_grid[gi]) {
                let rem = player::give_item_remainder(pmgr.players[pidx], c.craft_grid[gi]);
                if rem > 0 {
                    let dstack = item::ItemStack { item_id: c.craft_grid[gi].item_id, count: rem, durability: c.craft_grid[gi].durability, potion_id: c.craft_grid[gi].potion_id };
                    let _ = drops::spawn_from_player_dim(drop_store, dc_dim, dc_x, dc_y, dc_z, dc_pitch, dc_yaw, dstack);
                }
                c.craft_grid[gi] = item::empty_stack();
            }
        }
        for ei in 2 {
            if !item::is_empty(c.enchant_slots[ei]) {
                let rem = player::give_item_remainder(pmgr.players[pidx], c.enchant_slots[ei]);
                if rem > 0 {
                    let dstack = item::ItemStack { item_id: c.enchant_slots[ei].item_id, count: rem, durability: c.enchant_slots[ei].durability, potion_id: c.enchant_slots[ei].potion_id };
                    let _ = drops::spawn_from_player_dim(drop_store, dc_dim, dc_x, dc_y, dc_z, dc_pitch, dc_yaw, dstack);
                }
                c.enchant_slots[ei] = item::empty_stack();
            }
        }
        if w.persistence_on && was_play {
            enqueue_disconnect_save(w.save_dir, pmgr.players[pidx]);
        }
        pmgr.players[pidx].online = false;
        player::release_skin_slot(pmgr, pidx);
        if pmgr.players[pidx].username.len > 0 {
            command::clear_online_peer_ip(pmgr.players[pidx].username);
        }
        let dc_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_JAVA);
        if dc_boat > 0 {
            pmgr.players[pidx].riding_entity_id = -1;
            g_poll_pkt.clear();
            java_packets::encode_set_passengers(g_poll_pkt, dc_boat, 0);
            broadcast_play_dim(s, pmgr, dc_dim, g_poll_pkt);
        }
        if was_play {
            g_poll_pkt.clear();
            if reason.len > 0 {
                format(g_poll_pkt, "Player ", c.username, " disconnected (Java: ", reason, ")");
            } else {
                format(g_poll_pkt, "Player ", c.username, " disconnected (Java)");
            }
            logging::info("java", g_poll_pkt);
            // Tab list removal is global; entity removal is scoped to the disconnecting player's dimension.
            g_poll_pkt.clear();
            java_packets::encode_player_info_remove(g_poll_pkt, pmgr.players[pidx].uuid);
            broadcast_play(s, g_poll_pkt);
            g_poll_pkt.clear();
            java_packets::encode_remove_entity(g_poll_pkt, pmgr.players[pidx].entity_id);
            broadcast_play_dim(s, pmgr, dc_dim, g_poll_pkt);
            g_poll_pkt.clear();
            format(g_poll_pkt, c.username, " left the game");
            broadcast_system_chat_colored(s, g_poll_pkt, "yellow");
            let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, c.username);
        }
        anticheat::forget(anticheat::g_engine, c.username);
        c.player_idx = -1;
        c.entity_id = 0;
    }
}

fn compact_rx_buf(c: JavaConn&) {
    if c.rx_head <= 0 { return; }
    if c.rx_head >= c.rx_buf.len {
        c.rx_buf.clear();
        c.rx_head = 0;
        return;
    }
    let keep = c.rx_buf.len - c.rx_head;
    let head = c.rx_head;
    for i in keep {
        let src = head + i;
        if src < c.rx_buf.len {
            c.rx_buf[i] = c.rx_buf[src];
        }
    }
    c.rx_buf.resize(keep);
    c.rx_head = 0;
}

fn flush_all_tx(s: Server&) {
    if !g_any_tx_pending { return; }
    var still_pending = false;
    for &c in s.conns {
        if c.fd >= 0 && tx_pending_len(c) > 0 {
            flush_tx(c);
            if c.fd >= 0 && tx_pending_len(c) > 0 {
                still_pending = true;
            }
        }
    }
    g_any_tx_pending = still_pending;
}

fn dispatch_java_packet(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if c.state == ConnState.Login && g_dc_save_head < g_dc_save_queue.len {
        if c.username.len > 0 {
            flush_disconnect_save_for_username(c.username);
        } else if pid == 0 {
            let lname, _, lok = codec::read_string(payload, 0, 16);
            if lok && lname.len > 0 {
                flush_disconnect_save_for_username(lname);
            }
        }
    }
    handle_packet(s, c, pid, payload, w, pmgr, perms, drop_store, mobs, containers);
}

fn poll(
    s:          Server&,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if s.listen_fd < 0 { return; }
    s.tick_count++;
    begin_chunk_tick();

    let pre_auth_limit = pre_auth_conn_limit(s);
    let total_limit = total_conn_limit(s, pre_auth_limit);
    var pre_auth_cnt = count_pre_auth_conns(s);
    var active_cnt = count_active_conns(s);
    var accepted = 0;
    while accepted < 16 {
        let cfd = net::tcp_accept(s.listen_fd);
        if cfd < 0 { break; }
        if pre_auth_cnt >= pre_auth_limit || active_cnt >= total_limit {
            net::close(cfd);
            accepted++;
            continue;
        }
        g_poll_pkt.clear();
        var pip_len: i64 = 0;
        if net::tcp_peer_ip(cfd, g_poll_pkt) {
            pip_len = if g_poll_pkt.len < 46 { g_poll_pkt.len } else { 46 };
        }
        if pip_len > 0 && count_pre_auth_conns_for_ip(s, g_poll_pkt[..pip_len]) >= MAX_PRE_AUTH_CONNS_PER_IP {
            g_poll_pkt.clear();
            net::close(cfd);
            accepted++;
            continue;
        }
        clear_conn_fd_state(cfd);
        var reused = false;
        if s.conns.len >= CONN_REUSE_THRESHOLD {
            for &slot in s.conns {
                if slot.fd < 0 && slot.state == ConnState.Closed {
                    reset_java_conn_in_place(slot, cfd, s.tick_count, g_poll_pkt[..pip_len]);
                    reused = true;
                    break;
                }
            }
        }
        if !reused {
            s.conns.push(g_zero_java_conn);
            let nidx = s.conns.len - 1;
            s.conns[nidx].fd = cfd;
            s.conns[nidx].keep_alive_tick = s.tick_count;
            for pi in pip_len { s.conns[nidx].peer_ip.push(g_poll_pkt[pi]); }
        }
        g_poll_pkt.clear();
        pre_auth_cnt++;
        active_cnt++;
        accepted++;
    }

    let send_ka = (s.tick_count % 200) == 0;
    var ka_preframed = false;
    var ka_raw_direct = false;
    if send_ka {
        var ka_shared_thresh: i32 = -1;
        var ka_has_play = false;
        var ka_all_same = true;
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play {
                if !ka_has_play {
                    ka_shared_thresh = c.compression_threshold;
                    ka_has_play = true;
                } else if c.compression_threshold != ka_shared_thresh {
                    ka_all_same = false;
                    break;
                }
            }
        }
        if ka_has_play && ka_all_same && ka_shared_thresh >= 0 {
            g_poll_pkt.clear();
            java_packets::encode_keep_alive(g_poll_pkt, s.tick_count);
            frame_compressed_into(g_ka_pkt, g_poll_pkt, ka_shared_thresh);
            ka_preframed = true;
        } else {
            g_ka_pkt.clear();
            java_packets::encode_keep_alive(g_ka_pkt, s.tick_count);
            if ka_has_play && ka_all_same && ka_shared_thresh < 0 {
                ka_raw_direct = true;
            }
        }
    }

    let _ = sync_immediate_respawn_gamerule(s);
    begin_move_batch(s);
    for &c in s.conns {
        if c.fd < 0 { continue; }
        if tx_pending_len(c) > 0 { flush_tx(c); }
        let ka_timed_out = match c.state {
            Play => (s.tick_count - c.keep_alive_tick) > 400,
            Configuration => (s.tick_count - c.keep_alive_tick) > 600,
            _ => (s.tick_count - c.keep_alive_tick) > PRE_AUTH_IDLE_TIMEOUT_TICKS,
        };
        if c.tx_error || ka_timed_out {
            disconnect_java_conn(s, c, w, pmgr, drop_store, if c.tx_error { "connection reset" } else { "timed out" });
            continue;
        }
        match c.state {
            Configuration => {
                if !c.cfg_registries_sent {
                    c.cfg_wait_polls++;
                    if c.cfg_wait_polls >= 40 {
                        send_configuration_registries(c);
                    }
                }
                if send_ka {
                    c.last_keep_alive_id = s.tick_count;
                    g_poll_pkt.clear();
                    java_packets::encode_config_keep_alive(g_poll_pkt, s.tick_count);
                    send_conn(c, g_poll_pkt);
                }
            },
            Play => {
                let pidx = c.player_idx;
                if pidx >= 0 && pidx < pmgr.players.len {
                    if c.respawn_tick >= 0 {
                        sync_player_respawn(s, c, pmgr, mobs, drop_store);
                    }
                    let p .= pmgr.players[pidx];
                    let is_dead = !p.alive || p.health <= 0.0;
                    if !is_dead {
                        // Clear stale death flags if the player revived outside begin_player_respawn.
                        c.pending_death_health = false;
                        c.death_sent = false;
                    } else {
                        if c.pending_death_health {
                            c.pending_death_health = false;
                            g_poll_pkt.clear();
                            java_packets::encode_set_health(g_poll_pkt, 0.0, p.hunger_state.food, p.hunger_state.saturation);
                            send_conn(c, g_poll_pkt);
                        }
                        if !c.death_sent {
                            c.death_sent = true;
                            apply_player_death_drops(p);
                            if !command::g_gamerules.keep_inventory {
                                drop_conn_transient_items(c, p);
                            }
                            g_poll_pkt.clear();
                            if command::g_gamerules.immediate_respawn {
                                java_packets::encode_immediate_respawn_event(g_poll_pkt, true);
                            }
                            java_packets::encode_set_health(g_poll_pkt, 0.0, p.hunger_state.food, p.hunger_state.saturation);
                            let kill_msg: const u8[:] = if p.pending_death_msg.len > 0 { p.pending_death_msg } else { "You died!" };
                            java_packets::encode_player_combat_kill(g_poll_pkt, p.entity_id, kill_msg);
                            send_conn(c, g_poll_pkt);
                            g_poll_pkt.clear();
                            java_packets::encode_entity_event(g_poll_pkt, p.entity_id, java_packets::ENTITY_EVENT_DEATH);
                            let death_dim = p.dim;
                            let death_eid = p.entity_id;
                            send_observers_then_owner_dim(s, pmgr, death_dim, death_eid, g_poll_pkt);
                        }
                    }
                }
                if send_ka {
                    c.last_keep_alive_id = s.tick_count;
                    if ka_preframed || ka_raw_direct {
                        tx_append(c, g_ka_pkt);
                    } else {
                        send_conn(c, g_ka_pkt);
                    }
                }
            },
            _ => {},
        }
        if c.tx_error {
            disconnect_java_conn(s, c, w, pmgr, drop_store, "connection reset");
            continue;
        }
        if c.rx_head > 0 && (RX_BUF_CAP - c.rx_buf.len) < 16384 {
            compact_rx_buf(c);
        }
        let avail = if c.rx_buf.len < RX_BUF_CAP { RX_BUF_CAP - c.rx_buf.len } else { 0 };
        var use_tmp = false;
        if avail > 0 {
            g_rx_tmp.clear();
            let req = if avail < 16384 { avail } else { 16384 };
            let n = net::tcp_recv(c.fd, g_rx_tmp, req);
            if n < 0 {
                disconnect_java_conn(s, c, w, pmgr, drop_store, "");
                continue;
            }
            if n > 0 {
                if !jhs_decrypt_rx_in_place(c.fd, g_rx_tmp) {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "decryption failed");
                    continue;
                }
                if g_rx_tmp.len > avail {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "rx buffer overflow");
                    continue;
                }
                if c.rx_buf.len == 0 {
                    use_tmp = true;
                } else {
                    c.rx_buf.append(g_rx_tmp);
                }
            }
        }
        let rx_len: i64 = if use_tmp { g_rx_tmp.len } else { c.rx_buf.len };
        var consumed:     i64 = if use_tmp || c.rx_head < 0 { 0 } else { c.rx_head };
        var pkts_handled: i32 = 0;
        while consumed < rx_len && pkts_handled < MAX_PACKETS_PER_TICK {
            let rx_src: const u8[:] = if use_tmp { g_rx_tmp } else { c.rx_buf };
            var plen: i32  = 0;
            var vn:   i64  = 0;
            var ok:   bool = false;
            let b0 = rx_src[consumed];
            if b0 < 0x80 {
                plen = b0;
                vn = 1;
                ok = true;
            } else {
                plen, vn, ok = codec::read_i32(rx_src, consumed);
            }
            if !ok {
                if rx_len - consumed >= MAX_FRAME_LEN_VARINT_BYTES {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed packet length");
                    consumed = rx_len;
                }
                break;
            }
            if plen <= 0 || plen > MAX_RX_PACKET_LEN || vn <= 0 || vn > MAX_FRAME_LEN_VARINT_BYTES || (vn + plen) > RX_BUF_CAP {
                disconnect_java_conn(s, c, w, pmgr, drop_store, "invalid packet length");
                consumed = rx_len;
                break;
            }
            let frame_start = consumed + vn;
            let frame_end = frame_start + plen;
            if frame_start < 0 || frame_end < frame_start || frame_end > rx_len { break; }
            let raw_frame = rx_src[frame_start..frame_end];
            let was_rx_encrypted = is_conn_rx_encrypted(c.fd);
            if c.compression_threshold >= 0 {
                if raw_frame.len >= 2 && raw_frame[0] == 0 && raw_frame[1] < 0x80 {
                    dispatch_java_packet(s, c, raw_frame[1], raw_frame[2..], w, pmgr, perms, drop_store, mobs, containers);
                } else {
                    let data_len, dvn, dok = codec::read_i32(raw_frame, 0);
                    if !dok || dvn <= 0 || dvn > raw_frame.len {
                        disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed compressed frame");
                        consumed = rx_len;
                        break;
                    }
                    if data_len < 0 || data_len > MAXIMUM_UNCOMPRESSED_LENGTH {
                        disconnect_java_conn(s, c, w, pmgr, drop_store, "oversized compressed frame");
                        consumed = rx_len;
                        break;
                    }
                    if data_len == 0 {
                        let inner = raw_frame[dvn..];
                        let pid, idn, idok = codec::read_i32(inner, 0);
                        if !idok || idn <= 0 || idn > inner.len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed packet id");
                            consumed = rx_len;
                            break;
                        }
                        dispatch_java_packet(s, c, pid, inner[idn..], w, pmgr, perms, drop_store, mobs, containers);
                    } else {
                        if data_len < c.compression_threshold {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "compressed frame below threshold");
                            consumed = rx_len;
                            break;
                        }
                        g_rx_decomp.clear();
                        if !net::zlib_decompress_limit(raw_frame[dvn..], data_len, g_rx_decomp) || g_rx_decomp.len != data_len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "invalid compressed frame");
                            consumed = rx_len;
                            break;
                        }
                        let pid, idn, idok = codec::read_i32(g_rx_decomp, 0);
                        if !idok || idn <= 0 || idn > g_rx_decomp.len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed compressed packet id");
                            consumed = rx_len;
                            break;
                        }
                        dispatch_java_packet(s, c, pid, g_rx_decomp[idn..], w, pmgr, perms, drop_store, mobs, containers);
                    }
                }
            } else if raw_frame.len >= 1 && raw_frame[0] < 0x80 {
                dispatch_java_packet(s, c, raw_frame[0], raw_frame[1..], w, pmgr, perms, drop_store, mobs, containers);
            } else {
                let pid, idn, idok = codec::read_i32(raw_frame, 0);
                if !idok || idn <= 0 || idn > raw_frame.len {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed packet id");
                    consumed = rx_len;
                    break;
                }
                dispatch_java_packet(s, c, pid, raw_frame[idn..], w, pmgr, perms, drop_store, mobs, containers);
            }
            if c.fd < 0 || c.state == ConnState.Closed {
                consumed = rx_len;
                break;
            }
            consumed = frame_end;
            if !was_rx_encrypted && is_conn_rx_encrypted(c.fd) && consumed < rx_len {
                if !decrypt_rx_tail(c.fd, use_tmp, c, consumed) {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "decryption failed");
                    consumed = rx_len;
                    break;
                }
            }
            pkts_handled++;
        }
        if use_tmp {
            if c.fd >= 0 && c.state != ConnState.Closed && consumed < g_rx_tmp.len {
                let tail_len = g_rx_tmp.len - consumed;
                if c.rx_buf.len > RX_BUF_CAP || tail_len > (RX_BUF_CAP - c.rx_buf.len) {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "rx buffer overflow");
                } else {
                    c.rx_buf.append(g_rx_tmp[consumed..]);
                }
            }
            c.rx_head = 0;
        } else {
            c.rx_head = consumed;
            if c.rx_head >= c.rx_buf.len {
                c.rx_buf.clear();
                c.rx_head = 0;
            } else if c.rx_head >= 16384 {
                compact_rx_buf(c);
            }
        }
        if c.fd >= 0 && !c.tx_error && (c.state != ConnState.Play || tx_pending_len(c) >= 65536) {
            flush_tx(c);
        }
        if c.fd >= 0 && !c.tx_error && c.state == ConnState.Play && c.chunk_q_head < c.chunk_queue.len && tx_pending_len(c) < 65536 {
            let pump_dim = if c.player_idx >= 0 && c.player_idx < pmgr.players.len { pmgr.players[c.player_idx].dim } else { world::DIM_OVERWORLD };
            pump_chunk_queue_dim(c, w, pump_dim, 4);
        }
    }
    end_move_batch(s);
    let _ = sync_immediate_respawn_gamerule(s);
    flush_all_tx(s);
    flush_disconnect_saves_budgeted(MAX_DISCONNECT_SAVES_PER_TICK, DISCONNECT_SAVE_BUDGET_NS);
    trim_trailing_closed_conns(s);
}
