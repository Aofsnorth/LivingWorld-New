// Java Edition TCP poll loop and open-furnace UI synchronization.
namespace java_proto;

import std;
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
const MAX_PACKETS_PER_TICK:        i32 = 256;
const MAX_RX_PACKET_LEN:           i32 = 32768;
const RX_BUF_CAP:                  i64 = 32768 + 5; // 32 KiB payload + up to 5-byte VarInt length prefix
const MAXIMUM_UNCOMPRESSED_LENGTH: i32 = 8388608;

// Module-level scratch buffers reused across ticks/connections to avoid per-tick allocations.
var g_poll_pkt:  u8[>..] = [];
var g_ka_pkt:    u8[>..] = [];
var g_rx_tmp:    u8[>..] = [];
var g_rx_decomp: u8[>..] = [];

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

fn disconnect_java_conn(
    s:          Server&,
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    reason:     const u8[:],
) {
    if c.fd >= 0 {
        net::close(c.fd);
    }
    c.fd = -1;
    c.state = ConnState.Closed;
    close_open_barrel_for_conn(s, c, w, pmgr);
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.tx_error = false;
    c.tx_buf.clear();
    c.tx_head = 0;
    c.rx_buf.clear();
    c.rx_head = 0;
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
        if w.persistence_on {
            g_poll_pkt.clear();
            format(g_poll_pkt, w.save_dir, "/playerdata");
            let _ = player_persistence::save_player_by_uuid(g_poll_pkt, pmgr.players[c.player_idx]);
        }
        pmgr.players[c.player_idx].online = false;
        player::release_skin_slot(pmgr, pidx);
        let dc_boat = boat::dismount_player(pmgr.players[c.player_idx].entity_id, boat::ORIGIN_JAVA);
        if dc_boat > 0 {
            pmgr.players[c.player_idx].riding_entity_id = -1;
            g_poll_pkt.clear();
            java_packets::encode_set_passengers(g_poll_pkt, dc_boat, 0);
            broadcast_play_dim(s, pmgr, dc_dim, g_poll_pkt);
        }
        g_poll_pkt.clear();
        if reason.len > 0 {
            format(g_poll_pkt, "Player ", c.username, " disconnected (Java: ", reason, ")");
        } else {
            format(g_poll_pkt, "Player ", c.username, " disconnected (Java)");
        }
        logging::info("java", g_poll_pkt);
        // Tab list removal is global; entity removal is scoped to the disconnecting player's dimension.
        g_poll_pkt.clear();
        java_packets::encode_player_info_remove(g_poll_pkt, pmgr.players[c.player_idx].uuid);
        broadcast_play(s, g_poll_pkt);
        g_poll_pkt.clear();
        java_packets::encode_remove_entity(g_poll_pkt, pmgr.players[c.player_idx].entity_id);
        broadcast_play_dim(s, pmgr, dc_dim, g_poll_pkt);
        g_poll_pkt.clear();
        format(g_poll_pkt, c.username, " left the game");
        broadcast_system_chat_colored(s, g_poll_pkt, "yellow");
        let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, c.username);
        anticheat::forget(anticheat::g_engine, c.username);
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

    var accepted = 0;
    while accepted < 16 {
        let cfd = net::tcp_accept(s.listen_fd);
        if cfd < 0 { break; }
        var reused = false;
        if s.conns.len >= 32 {
            for &slot in s.conns {
                if slot.fd < 0 && slot.state == ConnState.Closed {
                    slot = JavaConn { fd: cfd, keep_alive_tick: s.tick_count };
                    reused = true;
                    break;
                }
            }
        }
        if !reused {
            s.conns.push(JavaConn { fd: cfd, keep_alive_tick: s.tick_count });
        }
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

    begin_move_batch(s);
    for &c in s.conns {
        if c.fd < 0 { continue; }
        if tx_pending_len(c) > 0 { flush_tx(c); }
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
                    if c.pending_death_health {
                        c.pending_death_health = false;
                        g_poll_pkt.clear();
                        java_packets::encode_set_health(g_poll_pkt, 0.0, p.hunger_state.food, p.hunger_state.saturation);
                        send_conn(c, g_poll_pkt);
                    }
                    if (!p.alive || p.health <= 0.0) && !c.death_sent {
                        c.death_sent = true;
                        g_poll_pkt.clear();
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
        let ka_timed_out = match c.state {
            Play => (s.tick_count - c.keep_alive_tick) > 400,
            Configuration => (s.tick_count - c.keep_alive_tick) > 600,
            _ => (s.tick_count - c.keep_alive_tick) > 600,
        };
        if c.tx_error || ka_timed_out {
            disconnect_java_conn(s, c, w, pmgr, drop_store, if c.tx_error { "connection reset" } else { "timed out" });
            continue;
        }
        if c.rx_head > 0 && c.rx_buf.len >= RX_BUF_CAP {
            compact_rx_buf(c);
        }
        let avail = RX_BUF_CAP - c.rx_buf.len;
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
                if c.rx_buf.len == 0 {
                    use_tmp = true;
                } else {
                    c.rx_buf.append(g_rx_tmp);
                }
            }
        }
        let rx_src: const u8[:] = if use_tmp { g_rx_tmp } else { c.rx_buf };
        var consumed:     i64 = if use_tmp || c.rx_head < 0 { 0 } else { c.rx_head };
        var pkts_handled: i32 = 0;
        while consumed < rx_src.len && pkts_handled < MAX_PACKETS_PER_TICK {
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
                if rx_src.len - consumed >= 5 {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed packet length");
                    consumed = rx_src.len;
                }
                break;
            }
            if plen <= 0 || plen > MAX_RX_PACKET_LEN || vn <= 0 || (vn + (plen as i64)) > RX_BUF_CAP {
                disconnect_java_conn(s, c, w, pmgr, drop_store, "invalid packet length");
                consumed = rx_src.len;
                break;
            }
            let frame_start = consumed + vn;
            let frame_end = frame_start + plen;
            if frame_start < 0 || frame_end < frame_start || frame_end > rx_src.len { break; }
            let raw_frame = rx_src[frame_start..frame_end];
            if c.compression_threshold >= 0 {
                if raw_frame.len >= 2 && raw_frame[0] == 0 && raw_frame[1] < 0x80 {
                    handle_packet(s, c, raw_frame[1], raw_frame[2..], w, pmgr, perms, drop_store, mobs, containers);
                } else {
                    let data_len, dvn, dok = codec::read_i32(raw_frame, 0);
                    if !dok || dvn <= 0 || dvn > raw_frame.len {
                        disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed compressed frame");
                        consumed = rx_src.len;
                        break;
                    }
                    if data_len < 0 || data_len > MAXIMUM_UNCOMPRESSED_LENGTH {
                        disconnect_java_conn(s, c, w, pmgr, drop_store, "oversized compressed frame");
                        consumed = rx_src.len;
                        break;
                    }
                    if data_len == 0 {
                        let inner = raw_frame[dvn..];
                        let pid, idn, idok = codec::read_i32(inner, 0);
                        if !idok || idn <= 0 || idn > inner.len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed packet id");
                            consumed = rx_src.len;
                            break;
                        }
                        handle_packet(s, c, pid, inner[idn..], w, pmgr, perms, drop_store, mobs, containers);
                    } else {
                        if data_len < c.compression_threshold {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "compressed frame below threshold");
                            consumed = rx_src.len;
                            break;
                        }
                        g_rx_decomp.clear();
                        if !net::zlib_decompress_limit(raw_frame[dvn..], data_len, g_rx_decomp) || g_rx_decomp.len != data_len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "invalid compressed frame");
                            consumed = rx_src.len;
                            break;
                        }
                        let pid, idn, idok = codec::read_i32(g_rx_decomp, 0);
                        if !idok || idn <= 0 || idn > g_rx_decomp.len {
                            disconnect_java_conn(s, c, w, pmgr, drop_store, "malformed compressed packet id");
                            consumed = rx_src.len;
                            break;
                        }
                        handle_packet(s, c, pid, g_rx_decomp[idn..], w, pmgr, perms, drop_store, mobs, containers);
                    }
                }
            } else if raw_frame.len >= 1 && raw_frame[0] < 0x80 {
                handle_packet(s, c, raw_frame[0], raw_frame[1..], w, pmgr, perms, drop_store, mobs, containers);
            } else {
                let pid, idn, idok = codec::read_i32(raw_frame, 0);
                if idok && idn >= 0 && idn <= raw_frame.len {
                    handle_packet(s, c, pid, raw_frame[idn..], w, pmgr, perms, drop_store, mobs, containers);
                }
            }
            if c.fd < 0 || c.state == ConnState.Closed {
                consumed = rx_src.len;
                break;
            }
            consumed = frame_end;
            pkts_handled++;
        }
        if use_tmp {
            if c.fd >= 0 && c.state != ConnState.Closed && consumed < g_rx_tmp.len {
                c.rx_buf.append(g_rx_tmp[consumed..]);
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
        if c.state != ConnState.Play || tx_pending_len(c) >= 65536 {
            flush_tx(c);
        }
        if c.fd >= 0 && c.state == ConnState.Play && c.chunk_q_head < c.chunk_queue.len && tx_pending_len(c) < 65536 {
            let pump_dim = if c.player_idx >= 0 && c.player_idx < pmgr.players.len { pmgr.players[c.player_idx].dim } else { world::DIM_OVERWORLD };
            pump_chunk_queue_dim(c, w, pump_dim, 4);
        }
    }
    end_move_batch(s);
    flush_all_tx(s);
}
