// Java Edition TCP poll loop and open-furnace UI synchronization.
namespace java_proto;

import std;
import core.net;
import gameplay.permission;
import gameplay.anticheat;
import plugin.plugin;
import entity.drops;
import gameplay.container;
import world.world;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.handshake;
import protocol.java.handlers;

fn sync_open_furnaces(s: Server&, containers: container::Store&) {
    for &c in s.conns {
        let is_furn_win = c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22;
        if c.fd < 0 || c.open_window_id != 1 || !is_furn_win { continue; }
        match c.state {
            Play => {
                let fidx = container::find_furnace(containers, c.open_bx, c.open_by, c.open_bz);
                if fidx >= 0 {
                    let f = containers.furnaces[fidx];
                    var pkt: u8[>..] = [];
                    java_packets::encode_set_container_data(pkt, 1, 0, f.burn_ticks as i16);
                    java_packets::encode_set_container_data(pkt, 1, 1, f.burn_max as i16);
                    java_packets::encode_set_container_data(pkt, 1, 2, f.cook_ticks as i16);
                    java_packets::encode_set_container_data(pkt, 1, 3, container::cook_time_for(f.kind) as i16);
                    java_packets::encode_set_container_slot(pkt, 1, c.state_id, 0, f.input.item_id, f.input.count);
                    java_packets::encode_set_container_slot(pkt, 1, c.state_id, 1, f.fuel.item_id, f.fuel.count);
                    java_packets::encode_set_container_slot(pkt, 1, c.state_id, 2, f.output.item_id, f.output.count);
                    send_conn(c, pkt);
                }
            },
            _ => {},
        }
    }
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

    var accepted = 0;
    while accepted < 16 {
        let cfd = net::tcp_accept(s.listen_fd);
        if cfd < 0 { break; }
        s.conns.push(JavaConn { fd: cfd, keep_alive_tick: s.tick_count });
        accepted++;
    }

    let send_ka = (s.tick_count % 200) == 0;
    var ka_pkt: u8[>..] = [];
    if send_ka {
        java_packets::encode_keep_alive(ka_pkt, s.tick_count);
    }

    for &c in s.conns {
        if c.fd < 0 { continue; }
        flush_tx(c);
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
                    var cfg_ka: u8[>..] = [];
                    java_packets::encode_config_keep_alive(cfg_ka, s.tick_count);
                    send_conn(c, cfg_ka);
                }
            },
            Play => {
                if send_ka { send_conn(c, ka_pkt); }
                if c.chunk_queue.len > 0 && c.tx_buf.len < 65536 {
                    pump_chunk_queue(c, w, 4);
                }
            },
            _ => {},
        }
        var tmp: u8[>..] = [];
        let n = net::tcp_recv(c.fd, tmp, 16384);
        if n < 0 {
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
            c.tx_buf.clear();
            c.rx_buf.clear();
            if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                pmgr.players[c.player_idx].online = false;
                var dmsg: u8[>..] = [];
                format(dmsg, "Player ", c.username, " disconnected (Java)");
                logging::info("java", dmsg);
                var rem: u8[>..] = [];
                java_packets::encode_player_info_remove(rem, pmgr.players[c.player_idx].uuid);
                java_packets::encode_remove_entity(rem, pmgr.players[c.player_idx].entity_id);
                broadcast_play(s, rem);
                var leave_msg: u8[>..] = [];
                format(leave_msg, c.username, " left the game");
                broadcast_system_chat_colored(s, leave_msg, "yellow");
                let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, c.username);
                anticheat::forget(anticheat::g_engine, c.username);
            }
            continue;
        }
        if n > 0 {
            for i in tmp.len {
                if c.rx_buf.len < 32768 { c.rx_buf.push(tmp[i]); }
            }
        }
        var consumed: i64 = 0;
        while consumed < c.rx_buf.len {
            let plen, vn, ok = codec::read_i32(c.rx_buf, consumed);
            if !ok || plen <= 0 { break; }
            if consumed + vn + plen > c.rx_buf.len { break; }
            let raw_frame = c.rx_buf[consumed + vn..consumed + vn + plen];
            if c.compression_threshold >= 0 {
                let data_len, dvn, dok = codec::read_i32(raw_frame, 0);
                if dok {
                    if data_len == 0 {
                        let inner = raw_frame[dvn..];
                        let pid, idn, idok = codec::read_i32(inner, 0);
                        if idok {
                            handle_packet(s, c, pid, inner[idn..], w, pmgr, perms, drop_store, mobs, containers);
                        }
                    } else if data_len > 0 {
                        var decomp: u8[>..] = [];
                        if net::zlib_decompress(raw_frame[dvn..], decomp) && decomp.len > 0 {
                            let pid, idn, idok = codec::read_i32(decomp, 0);
                            if idok {
                                handle_packet(s, c, pid, decomp[idn..], w, pmgr, perms, drop_store, mobs, containers);
                            }
                        }
                    }
                }
            } else {
                let pid, idn, idok = codec::read_i32(raw_frame, 0);
                if idok {
                    handle_packet(s, c, pid, raw_frame[idn..], w, pmgr, perms, drop_store, mobs, containers);
                }
            }
            consumed += vn + plen;
        }
        if consumed > 0 {
            if consumed >= c.rx_buf.len {
                c.rx_buf.clear();
            } else {
                let keep = c.rx_buf.len - consumed;
                for i in keep {
                    c.rx_buf[i] = c.rx_buf[consumed + i];
                }
                while c.rx_buf.len > keep {
                    let _ = c.rx_buf.pop();
                }
            }
        }
        flush_tx(c);
    }
}
