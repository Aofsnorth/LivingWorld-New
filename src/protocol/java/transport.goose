// Java Edition TCP framing, zlib compression, non-blocking tx/rx, and world broadcasts.
namespace java_proto;

import std;
import binary;
import core.net;
import core.config;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;
import entity.player;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;

fn flush_tx(c: JavaConn&) {
    if c.fd < 0 || c.tx_buf.len == 0 { return; }
    var off: i64 = 0;
    var tries = 0;
    while off < c.tx_buf.len && tries < 16 {
        let n = net::tcp_send(c.fd, c.tx_buf[off..]);
        if n < 0 {
            c.tx_buf.clear();
            return;
        }
        if n == 0 {
            tries++;
            continue;
        }
        off += n;
    }
    if off >= c.tx_buf.len {
        c.tx_buf.clear();
    } else if off > 0 {
        let keep = c.tx_buf.len - off;
        for i in keep {
            c.tx_buf[i] = c.tx_buf[off + i];
        }
        while c.tx_buf.len > keep {
            let _ = c.tx_buf.pop();
        }
    }
}

fn tx_append(c: JavaConn&, data: const u8[:]) {
    var pos: i64 = 0;
    while pos < data.len {
        if c.tx_buf.len >= 131072 {
            flush_tx(c);
            if c.tx_buf.len >= 131072 {
                // Force-drain if socket buffer is temporarily full
                let n = net::tcp_send(c.fd, c.tx_buf);
                if n > 0 {
                    let keep = c.tx_buf.len - n;
                    for i in keep {
                        c.tx_buf[i] = c.tx_buf[n + i];
                    }
                    while c.tx_buf.len > keep {
                        let _ = c.tx_buf.pop();
                    }
                } else {
                    return;
                }
            }
        }
        let avail = 131072 - c.tx_buf.len;
        let rem_len = data.len - pos;
        let take = if rem_len < avail { rem_len } else { avail };
        for i in take { c.tx_buf.push(data[pos + i]); }
        pos += take;
    }
}

fn send_conn(c: JavaConn&, raw_frames: const u8[:]) {
    if c.fd < 0 || raw_frames.len == 0 { return; }
    if c.compression_threshold < 0 {
        tx_append(c, raw_frames);
        flush_tx(c);
        return;
    }
    // Re-frame each uncompressed [VarInt(len)][body] packet into compressed format:
    // [VarInt(pkt_len)][VarInt(data_len)][payload]
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || pos + vn + plen > raw_frames.len { break; }
        let body = raw_frames[pos + vn..pos + vn + plen];
        var inner: u8[>..] = [];
        if plen >= c.compression_threshold {
            var zbuf: u8[>..] = [];
            if net::zlib_compress(body, zbuf) && zbuf.len > 0 {
                codec::write_i32(inner, plen);
                inner.append(zbuf);
            } else {
                codec::write_i32(inner, 0);
                inner.append(body);
            }
        } else {
            codec::write_i32(inner, 0);
            inner.append(body);
        }
        var pkt_hdr: u8[>..] = [];
        codec::write_i32(pkt_hdr, inner.len as i32);
        tx_append(c, pkt_hdr);
        tx_append(c, inner);
        pos += vn + plen;
    }
    flush_tx(c);
}

fn broadcast_play(s: Server&, pkt: const u8[:]) {
    for &c in s.conns {
        if c.fd >= 0 {
            match c.state {
                Play => { send_conn(c, pkt); },
                _ => {},
            }
        }
    }
}

fn broadcast_play_except(s: Server&, exclude_fd: i64, pkt: const u8[:]) {
    for &c in s.conns {
        if c.fd >= 0 && c.fd != exclude_fd {
            match c.state {
                Play => { send_conn(c, pkt); },
                _ => {},
            }
        }
    }
}

fn broadcast_weather(s: Server&, raining: bool, thundering: bool) {
    var wpkt: u8[>..] = [];
    java_packets::encode_weather(wpkt, raining, thundering);
    broadcast_play(s, wpkt);
}

fn broadcast_block_update(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    var pkt: u8[>..] = [];
    java_packets::encode_block_update(pkt, x, y, z, state);
    broadcast_play(s, pkt);
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(JavaBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    var changed:  redstone::ChangedBlock[>..] = [];
    var tnt_hits: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, x, y, z, changed, tnt_hits);
    for ch in changed {
        broadcast_block_update(s, ch.x, ch.y, ch.z, ch.state);
    }
    for tnt in tnt_hits {
        world::set_block(w, tnt.x, tnt.y, tnt.z, blocks::AIR);
        broadcast_block_update(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
        let _ = combat_sim::explode(w, pmgr, tnt.x + 0.5, tnt.y + 0.5, tnt.z + 0.5, 3.0);
        // Broadcast cleared crater blocks around TNT
        var dz: i32 = -3;
        while dz <= 3 {
            var dy: i32 = -3;
            while dy <= 3 {
                var dx: i32 = -3;
                while dx <= 3 {
                    let bx = tnt.x + dx;
                    let by = tnt.y + dy;
                    let bz = tnt.z + dz;
                    if world::get_block(w, bx, by, bz) == blocks::AIR {
                        broadcast_block_update(s, bx, by, bz, blocks::AIR);
                    }
                    dx++;
                }
                dy++;
            }
            dz++;
        }
    }
}

fn sync_hotbar(c: JavaConn&, p: player::Player&) {
    var pkt: u8[>..] = [];
    for i in 9 {
        let st = p.inventory[i];
        java_packets::encode_set_container_slot(pkt, 0, c.state_id, (36 + i) as i16, st.item_id, st.count);
    }
    var m: i64 = 9;
    while m < 36 {
        let st = p.inventory[m];
        java_packets::encode_set_container_slot(pkt, 0, c.state_id, m as i16, st.item_id, st.count);
        m++;
    }
    for a in 4 {
        let st = p.inventory[39 - a];
        java_packets::encode_set_container_slot(pkt, 0, c.state_id, (5 + a) as i16, st.item_id, st.count);
    }
    let off = p.inventory[40];
    java_packets::encode_set_container_slot(pkt, 0, c.state_id, 45, off.item_id, off.count);
    send_conn(c, pkt);
}

fn broadcast_system_chat_colored(s: Server&, message: const u8[:], color: const u8[:]) {
    var pkt: u8[>..] = [];
    java_packets::encode_system_chat_colored(pkt, message, color, false);
    broadcast_play(s, pkt);
}

fn broadcast_system_chat(s: Server&, message: const u8[:]) {
    broadcast_system_chat_colored(s, message, "");
}

fn sync_player_hotbar(s: Server&, entity_id: i32, p: player::Player&) {
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    sync_hotbar(c, p);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn sync_player_health(s: Server&, entity_id: i32, p: player::Player&) {
    var hpkt: u8[>..] = [];
    java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, hpkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn sync_player_vitals(s: Server&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    var wire: u8[>..] = [];
    if send_meta {
        java_packets::encode_player_metadata(wire, p);
    }
    if send_health {
        java_packets::encode_set_health(wire, p.health, p.hunger_state.food, p.hunger_state.saturation);
    }
    if send_hurt {
        java_packets::encode_hurt_animation(wire, p.entity_id, 0.0);
    }
    if wire.len == 0 { return; }
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == p.entity_id {
            match c.state {
                Play => {
                    send_conn(c, wire);
                    break;
                },
                _ => {},
            }
        }
    }
    if send_hurt {
        var hpkt: u8[>..] = [];
        java_packets::encode_hurt_animation(hpkt, p.entity_id, 0.0);
        broadcast_play(s, hpkt);
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    var mpkt: u8[>..] = [];
    java_packets::encode_set_entity_motion(mpkt, entity_id, vx, vy, vz);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, mpkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn send_mob_effect(s: Server&, entity_id: i32, effect_id: i32, amplifier: i32, duration_ticks: i32, remove: bool) {
    var pkt: u8[>..] = [];
    if remove {
        java_packets::encode_remove_mob_effect(pkt, entity_id, effect_id);
    } else {
        java_packets::encode_update_mob_effect(pkt, entity_id, effect_id, amplifier, duration_ticks, 0x06);
    }
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for &c in s.conns {
        if c.fd >= 0 && config::eq_ignore_case(c.username, username) {
            var notice: u8[>..] = [];
            format(notice, "Kicked: ", reason);
            var cpkt: u8[>..] = [];
            java_packets::encode_system_chat_colored(cpkt, notice, "red", false);
            send_conn(c, cpkt);
            if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                pmgr.players[c.player_idx].online = false;
            }
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
            return true;
        }
    }
    return false;
}
