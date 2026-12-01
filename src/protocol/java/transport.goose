// Java Edition TCP framing, zlib compression, non-blocking tx/rx, and world broadcasts.
namespace java_proto;

import std;
import binary;
import os;
import core.net;
import core.config;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;
import entity.player;
import entity.sound;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.damage_trace;

// Module-level reusable scratch buffers to keep Java packet framing/broadcasting allocation-free.
var g_tx_zbuf:       u8[>..]                     = [];
var g_tx_hdr:        u8[>..]                     = [];
var g_bcast_framed:  u8[>..]                     = [];
var g_transport_pkt: u8[>..]                     = [];
var g_transport_str: u8[>..]                     = [];
var g_contact_near:  u8[>..]                     = [];
var g_contact_burn:  u8[>..]                     = [];
var g_rs_changed:    redstone::ChangedBlock[>..] = [];
var g_rs_tnt:        redstone::ChangedBlock[>..] = [];

fn tx_pending_len(c: const JavaConn&) -> i64 {
    return if c.tx_buf.len > c.tx_head { c.tx_buf.len - c.tx_head } else { 0 };
}

fn compact_tx_buf(c: JavaConn&) {
    if c.tx_head <= 0 { return; }
    if c.tx_head >= c.tx_buf.len {
        c.tx_buf.clear();
        c.tx_head = 0;
        return;
    }
    let keep = c.tx_buf.len - c.tx_head;
    let head = c.tx_head;
    for i in keep {
        c.tx_buf[i] = c.tx_buf[head + i];
    }
    c.tx_buf.resize(keep);
    c.tx_head = 0;
}

fn frame_compressed_into(out: u8[>..]&, raw_frames: const u8[:], threshold: i32) {
    out.clear();
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || pos + vn + plen > raw_frames.len { break; }
        let body = raw_frames[pos + vn..pos + vn + plen];
        if plen >= threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress(body, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                let dlen = codec::varint_len_u32(plen as! u32);
                codec::write_i32(out, (dlen + g_tx_zbuf.len) as i32);
                codec::write_i32(out, plen);
                out.append(g_tx_zbuf);
            } else {
                codec::write_i32(out, (1 + body.len) as i32);
                out.push(0);
                out.append(body);
            }
        } else {
            codec::write_i32(out, (1 + body.len) as i32);
            out.push(0);
            out.append(body);
        }
        pos += vn + plen;
    }
}

fn flush_tx(c: JavaConn&) {
    if c.fd < 0 { return; }
    if c.tx_head >= c.tx_buf.len {
        if c.tx_buf.len > 0 { c.tx_buf.clear(); }
        c.tx_head = 0;
        return;
    }
    var tries = 0;
    while c.tx_head < c.tx_buf.len && tries < 16 {
        let n = net::tcp_send(c.fd, c.tx_buf[c.tx_head..]);
        if n < 0 {
            c.tx_error = true;
            c.tx_buf.clear();
            c.tx_head = 0;
            return;
        }
        if n == 0 {
            tries++;
            continue;
        }
        c.tx_head += n;
    }
    if c.tx_head >= c.tx_buf.len {
        c.tx_buf.clear();
        c.tx_head = 0;
    } else if c.tx_head >= 65536 {
        compact_tx_buf(c);
    }
}

fn tx_append(c: JavaConn&, data: const u8[:]) {
    var pos: i64 = 0;
    while pos < data.len {
        if c.tx_buf.len >= 131072 {
            if c.tx_head > 0 {
                compact_tx_buf(c);
            }
            if c.tx_buf.len >= 131072 {
                flush_tx(c);
                if c.tx_head > 0 && c.tx_buf.len >= 131072 {
                    compact_tx_buf(c);
                }
                if c.tx_buf.len >= 131072 {
                    let n = net::tcp_send(c.fd, c.tx_buf[c.tx_head..]);
                    if n > 0 {
                        c.tx_head += n;
                        compact_tx_buf(c);
                    } else {
                        return;
                    }
                }
            }
        }
        let avail = 131072 - c.tx_buf.len;
        let rem_len = data.len - pos;
        let take = if rem_len < avail { rem_len } else { avail };
        c.tx_buf.append(data[pos..pos + take]);
        pos += take;
    }
}

fn send_conn(c: JavaConn&, raw_frames: const u8[:]) {
    if c.fd < 0 || raw_frames.len == 0 { return; }
    if g_damage_trace_enabled { damage_trace_frames(c, raw_frames); }
    if c.compression_threshold < 0 {
        tx_append(c, raw_frames);
        flush_tx(c);
        return;
    }
    // Re-frame each uncompressed [VarInt(len)][body] packet directly into tx_buf without g_tx_inner double-copy:
    // [VarInt(pkt_len)][VarInt(data_len)][payload]
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || pos + vn + plen > raw_frames.len { break; }
        let body = raw_frames[pos + vn..pos + vn + plen];
        g_tx_hdr.clear();
        if plen >= c.compression_threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress(body, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                let dlen = codec::varint_len_u32(plen as! u32);
                codec::write_i32(g_tx_hdr, (dlen + g_tx_zbuf.len) as i32);
                codec::write_i32(g_tx_hdr, plen);
                tx_append(c, g_tx_hdr);
                tx_append(c, g_tx_zbuf);
            } else {
                codec::write_i32(g_tx_hdr, (1 + body.len) as i32);
                g_tx_hdr.push(0);
                tx_append(c, g_tx_hdr);
                tx_append(c, body);
            }
        } else {
            codec::write_i32(g_tx_hdr, (1 + body.len) as i32);
            g_tx_hdr.push(0);
            tx_append(c, g_tx_hdr);
            tx_append(c, body);
        }
        pos += vn + plen;
    }
    flush_tx(c);
}

fn broadcast_play_except(s: Server&, exclude_fd: i64, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    var play_cnt:      i32 = 0;
    var shared_thresh: i32 = -1;
    for i in s.conns.len {
        if s.conns[i].fd >= 0 && s.conns[i].fd != exclude_fd && s.conns[i].state == ConnState.Play {
            if play_cnt == 0 {
                shared_thresh = s.conns[i].compression_threshold;
            }
            play_cnt++;
        }
    }
    if play_cnt == 0 { return; }
    // Coalesce multi-recipient broadcasts in each connection's tx_buf; poll() and tick_once()
    // call flush_all_tx() at the end of the tick, avoiding O(N^2) Winsock send() syscalls.
    if play_cnt >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
        for &c in s.conns {
            if c.fd >= 0 && c.fd != exclude_fd && c.state == ConnState.Play {
                if c.compression_threshold == shared_thresh {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        return;
    }
    if play_cnt >= 2 && shared_thresh < 0 {
        for &c in s.conns {
            if c.fd >= 0 && c.fd != exclude_fd && c.state == ConnState.Play {
                if c.compression_threshold < 0 {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, pkt);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        return;
    }
    for &c in s.conns {
        if c.fd >= 0 && c.fd != exclude_fd && c.state == ConnState.Play {
            send_conn(c, pkt);
        }
    }
}

fn broadcast_play(s: Server&, pkt: const u8[:]) {
    broadcast_play_except(s, -1, pkt);
}

fn broadcast_weather(s: Server&, raining: bool, rain_level: f32, thunder_level: f32) {
    g_transport_pkt.clear();
    java_packets::encode_weather(g_transport_pkt, raining, rain_level, thunder_level);
    broadcast_play(s, g_transport_pkt);
}

fn broadcast_weather_levels(s: Server&, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if !rain_changed && !thunder_changed { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather_levels(g_transport_pkt, rain_changed, rain_level, thunder_changed, thunder_level);
    broadcast_play(s, g_transport_pkt);
}

fn broadcast_block_update(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    g_transport_pkt.clear();
    java_packets::encode_block_update(g_transport_pkt, x, y, z, state);
    broadcast_play(s, g_transport_pkt);
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(JavaBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    g_rs_changed.clear();
    g_rs_tnt.clear();
    let _ = redstone::propagate_collect(w, x, y, z, g_rs_changed, g_rs_tnt);
    for ch in g_rs_changed {
        broadcast_block_update(s, ch.x, ch.y, ch.z, ch.state);
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            g_transport_pkt.clear();
            java_packets::encode_block_event(g_transport_pkt, ch.x, ch.y, ch.z, 1, 2, java_packets::JAVA_BLOCK_ID_BELL);
            java_packets::encode_sound(g_transport_pkt, "minecraft:block.bell.use", 4, ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0, 0);
            broadcast_play(s, g_transport_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay { kind: 4, entity_id: 0, x: ch.x, y: ch.y, z: ch.z, data: 2 });
            }
        }
    }
    for tnt in g_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, tnt.x, tnt.y, tnt.z);
        broadcast_block_update(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
    }
}

fn sync_hotbar(c: JavaConn&, p: player::Player&) {
    g_transport_pkt.clear();
    for i in 9 {
        let st = p.inventory[i];
        java_packets::encode_set_container_slot_stack(g_transport_pkt, 0, c.state_id, (36 + i) as i16, st);
    }
    var m: i64 = 9;
    while m < 36 {
        let st = p.inventory[m];
        java_packets::encode_set_container_slot_stack(g_transport_pkt, 0, c.state_id, m as i16, st);
        m++;
    }
    for a in 4 {
        let st = p.inventory[39 - a];
        java_packets::encode_set_container_slot_stack(g_transport_pkt, 0, c.state_id, (5 + a) as i16, st);
    }
    let off = p.inventory[40];
    java_packets::encode_set_container_slot_stack(g_transport_pkt, 0, c.state_id, 45, off);
    send_conn(c, g_transport_pkt);
}

fn broadcast_system_chat_colored(s: Server&, message: const u8[:], color: const u8[:]) {
    g_transport_pkt.clear();
    java_packets::encode_system_chat_colored(g_transport_pkt, message, color, false);
    broadcast_play(s, g_transport_pkt);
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
    if p.last_damage_absorbed_only {
        if p.absorption != p.synced_absorption {
            send_absorption_metadata(s, p);
        }
        return;
    }
    if p.absorption != p.synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, p.entity_id, p.health, true, p.absorption, true);
        send_observers_then_owner(s, p.entity_id, g_transport_pkt);
        p.synced_absorption = p.absorption;
    }
    g_transport_pkt.clear();
    java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn send_absorption_metadata(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_absorption_metadata(g_transport_pkt, p.entity_id, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
}

fn send_absorption_mob_effect(s: Server&, entity_id: i32, amplifier: i32, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(s, entity_id, java_packets::MOB_EFFECT_ABSORPTION, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

fn send_absorption_grant_sync(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, p.entity_id, true, true, true, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, p.max_absorption, true);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
    p.synced_max_absorption = p.max_absorption;
}

fn send_absorption_clear_sync(s: Server&, p: player::Player&) {
    let include_abs = p.absorption != p.synced_absorption;
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, p.entity_id, true, false, include_abs, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, 0.0, false);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
    p.synced_max_absorption = p.max_absorption;
}

fn send_absorption_attribute_update(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, p.max_absorption, p.max_absorption > 0.0);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_max_absorption = p.max_absorption;
}

// Current Java player tracker broadcasts to all play connections. Publish to
// observers first, then owner, as in the isolated command-effect oracle.
fn send_command_health_metadata(s: Server&, p: player::Player&, health: bool, particles: bool, include_particles: bool) {
    g_transport_pkt.clear();
    java_packets::encode_command_health_metadata(g_transport_pkt, p.entity_id, p.health, health, particles, include_particles);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
}

// Use the existing global Java player tracking model, with recipient order
// preserved for each individual packet rather than batching per recipient.
fn send_observers_then_owner(s: Server&, entity_id: i32, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    var owner_idx:     i64 = -1;
    var obs_cnt:       i32 = 0;
    var shared_thresh: i32 = -1;
    for i in s.conns.len {
        if s.conns[i].fd >= 0 && s.conns[i].state == ConnState.Play {
            if s.conns[i].entity_id == entity_id {
                owner_idx = i;
            } else {
                if obs_cnt == 0 {
                    shared_thresh = s.conns[i].compression_threshold;
                }
                obs_cnt++;
            }
        }
    }
    if obs_cnt >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                if c.compression_threshold == shared_thresh {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        if owner_idx >= 0 && owner_idx < s.conns.len {
            let oc .= s.conns[owner_idx];
            if oc.compression_threshold == shared_thresh {
                if g_damage_trace_enabled { damage_trace_frames(oc, pkt); }
                tx_append(oc, g_bcast_framed);
            } else {
                send_conn(oc, pkt);
            }
        }
        return;
    }
    if obs_cnt >= 2 && shared_thresh < 0 {
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                if c.compression_threshold < 0 {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, pkt);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        if owner_idx >= 0 && owner_idx < s.conns.len {
            let oc .= s.conns[owner_idx];
            if oc.compression_threshold < 0 {
                if g_damage_trace_enabled { damage_trace_frames(oc, pkt); }
                tx_append(oc, pkt);
            } else {
                send_conn(oc, pkt);
            }
        }
        return;
    }
    if obs_cnt > 0 {
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                send_conn(c, pkt);
            }
        }
    }
    if owner_idx >= 0 && owner_idx < s.conns.len {
        send_conn(s.conns[owner_idx], pkt);
    }
}

// Broadcast a pre-encoded packet to all Play players within radius_sq of (x, y, z),
// optionally excluding exclude_entity_id (< 0 to include all). Pre-frames once when
// >= 2 nearby recipients share a compression threshold to avoid O(N) re-encoding.
fn broadcast_play_nearby(
    s:                 Server&,
    pmgr:              player::Manager&,
    exclude_entity_id: i32,
    x:                 f64,
    y:                 f64,
    z:                 f64,
    radius_sq:         f64,
    pkt:               const u8[:],
) {
    if pkt.len == 0 { return; }
    var near_cnt:      i32 = 0;
    var shared_thresh: i32 = -1;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play
            || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
        let viewer .= pmgr.players[c.player_idx];
        let dx = viewer.x - x;
        let dy = viewer.y - y;
        let dz = viewer.z - z;
        if dx * dx + dy * dy + dz * dz < radius_sq {
            if near_cnt == 0 { shared_thresh = c.compression_threshold; }
            near_cnt++;
        }
    }
    if near_cnt == 0 { return; }
    if near_cnt >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
        for &c in s.conns {
            if c.fd < 0 || c.state != ConnState.Play
                || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
                || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
            let viewer .= pmgr.players[c.player_idx];
            let dx = viewer.x - x;
            let dy = viewer.y - y;
            let dz = viewer.z - z;
            if dx * dx + dy * dy + dz * dz < radius_sq {
                if c.compression_threshold == shared_thresh {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        return;
    }
    if near_cnt >= 2 && shared_thresh < 0 {
        for &c in s.conns {
            if c.fd < 0 || c.state != ConnState.Play
                || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
                || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
            let viewer .= pmgr.players[c.player_idx];
            let dx = viewer.x - x;
            let dy = viewer.y - y;
            let dz = viewer.z - z;
            if dx * dx + dy * dy + dz * dz < radius_sq {
                if c.compression_threshold < 0 {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, pkt);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        return;
    }
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play
            || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
        let viewer .= pmgr.players[c.player_idx];
        let dx = viewer.x - x;
        let dy = viewer.y - y;
        let dz = viewer.z - z;
        if dx * dx + dy * dy + dz * dz < radius_sq { send_conn(c, pkt); }
    }
}

fn send_owner(s: Server&, entity_id: i32, pkt: const u8[:]) {
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            send_conn(c, pkt);
            return;
        }
    }
}

fn send_observers_only(s: Server&, entity_id: i32, pkt: const u8[:]) {
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            owner_fd = c.fd;
            break;
        }
    }
    if owner_fd >= 0 { broadcast_play_except(s, owner_fd, pkt); }
    else { broadcast_play(s, pkt); }
}

// Snapshot velocity at the authoritative event tick; tracker delivery is T+1.
fn queue_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64, include_owner: bool) {
    for i in s.pending_motion.len {
        if s.pending_motion[i].entity_id == entity_id {
            s.pending_motion[i].motion_x = vx;
            s.pending_motion[i].motion_y = vy;
            s.pending_motion[i].motion_z = vz;
            s.pending_motion[i].include_owner = s.pending_motion[i].include_owner || include_owner;
            return;
        }
    }
    s.pending_motion.push(JavaMotionUpdate {
        entity_id:     entity_id,
        motion_x:      vx,
        motion_y:      vy,
        motion_z:      vz,
        include_owner: include_owner,
    });
}

fn flush_player_motion(s: Server&) {
    for &motion in s.pending_motion {
        g_transport_pkt.clear();
        java_packets::encode_set_entity_motion(g_transport_pkt, motion.entity_id,
            motion.motion_x, motion.motion_y, motion.motion_z);
        if motion.include_owner { send_observers_then_owner(s, motion.entity_id, g_transport_pkt); }
        else { send_observers_only(s, motion.entity_id, g_transport_pkt); }
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == motion.entity_id {
                c.tracked_motion = [motion.motion_x, motion.motion_y, motion.motion_z];
                break;
            }
        }
    }
    s.pending_motion.clear();
}

// The owner gets transient knockback at the hit. The tracker compares the
// victim's retained velocity for the observer update on the following tick.
fn queue_melee_observer_motion(s: Server&, p: player::Player&) {
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.entity_id != p.entity_id { continue; }
        let velocity: f64[3] = [p.motion_x, p.motion_y, p.motion_z];
        if velocity != c.tracked_motion {
            queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, false);
        }
        return;
    }
}

fn flush_player_melee_vitals(s: Server&) {
    for &entry in s.pending_melee_vitals {
        g_transport_pkt.clear();
        java_packets::encode_living_health_metadata(g_transport_pkt, entry.entity_id, entry.health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, entry.health, entry.food, entry.saturation);
        send_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_melee_vitals.clear();
}

fn queue_player_air_metadata(s: Server&, p: player::Player&, include_health: bool) {
    // Do not retain tracker work when there is no Java play recipient.
    var has_recipient = false;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play {
            has_recipient = true;
            break;
        }
    }
    if !has_recipient { return; }
    s.pending_air_metadata.push(JavaAirMetadata {
        entity_id:      p.entity_id,
        air:            p.air_supply,
        health:         p.health,
        include_health: include_health,
    });
}

fn flush_player_air_metadata(s: Server&) {
    for &entry in s.pending_air_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_air_metadata(g_transport_pkt, entry.entity_id, entry.air, entry.health, entry.include_health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_air_metadata.clear();
}

fn death_translate_key_for_cause(cause: const u8[:]) -> const u8[:] {
    if cause == "fall" { return "death.fell.accident.generic"; }
    if cause == "cactus" { return "death.attack.cactus"; }
    if cause == "hotFloor" { return "death.attack.hotFloor"; }
    if cause == "lava" { return "death.attack.lava"; }
    if cause == "in_fire" { return "death.attack.inFire"; }
    if cause == "on_fire" || cause == "fire" { return "death.attack.onFire"; }
    if cause == "drown" { return "death.attack.drown"; }
    if cause == "void" { return "death.attack.outOfWorld"; }
    if cause == "starve" { return "death.attack.starve"; }
    return "death.attack.generic";
}

fn damage_type_for_cause(cause: const u8[:]) -> i32 {
    if cause == "fall" { return java_packets::DAMAGE_TYPE_FALL; }
    if cause == "cactus" { return java_packets::DAMAGE_TYPE_CACTUS; }
    if cause == "hotFloor" { return java_packets::DAMAGE_TYPE_HOT_FLOOR; }
    if cause == "lava" { return java_packets::DAMAGE_TYPE_LAVA; }
    if cause == "in_fire" { return java_packets::DAMAGE_TYPE_IN_FIRE; }
    if cause == "on_fire" || cause == "fire" { return java_packets::DAMAGE_TYPE_ON_FIRE; }
    if cause == "drown" { return java_packets::DAMAGE_TYPE_DROWN; }
    if cause == "void" { return java_packets::DAMAGE_TYPE_OUT_OF_WORLD; }
    if cause == "starve" { return java_packets::DAMAGE_TYPE_STARVE; }
    return java_packets::DAMAGE_TYPE_GENERIC;
}

// Verified Java 26.3 fatal death tail sequence:
// owner player_combat_kill (translate NBT) -> observer+owner system_chat (translate NBT) ->
// observer+owner entity_event(3) -> mark death_sent & pending_death_health (single T+1 SetHealth(0.0)) ->
// queue T+1 health metadata (0.0) and T+1 set_entity_motion.
fn emit_fatal_player_death(s: Server&, p: player::Player&, cause: const u8[:]) {
    let key = death_translate_key_for_cause(cause);
    g_transport_pkt.clear();
    java_packets::encode_player_combat_kill_translate(
        g_transport_pkt, p.entity_id, key, p.username);
    send_owner(s, p.entity_id, g_transport_pkt);

    g_transport_pkt.clear();
    java_packets::encode_system_chat_translate(
        g_transport_pkt, key, p.username, false);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.pending_death_msg.clear();

    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, p.entity_id, java_packets::ENTITY_EVENT_DEATH);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);

    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == p.entity_id {
            c.death_sent = true;
            c.pending_death_health = true;
            break;
        }
    }
    queue_player_health_metadata(s, p);
    queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, true);
}

// Physical drowning feedback (both nonlethal and fatal). The victim derives its
// hurt/death sound from DamageEvent; nearby observers need the positional sound.
fn sync_player_drowning(s: Server&, pmgr: player::Manager&, idx: i64) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, p.entity_id, java_packets::ENTITY_EVENT_DROWNING_BUBBLES);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, p.entity_id, java_packets::DAMAGE_TYPE_DROWN);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    let sound_id = if !p.alive {
        java_packets::SOUND_EVENT_PLAYER_DEATH
    } else {
        java_packets::SOUND_EVENT_PLAYER_DROWN
    };
    g_transport_pkt.clear();
    java_packets::encode_registered_player_sound(g_transport_pkt, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_transport_pkt);
    if !p.alive {
        emit_fatal_player_death(s, p, "drown");
        return;
    }
    sync_player_health(s, p.entity_id, p);
}

fn send_command_instant_health_effect(s: Server&, entity_id: i32, amplifier: u8, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(s, entity_id, java_packets::MOB_EFFECT_INSTANT_HEALTH, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

// Contact damage feedback (both nonlethal and fatal): the victim plays its sound
// from DamageEvent. Nearby observers receive the positional sound as well.
fn sync_player_contact_damage(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let lava = cause == "lava";
    let damage_id = damage_type_for_cause(cause);
    let sound_id = if !p.alive {
        java_packets::SOUND_EVENT_PLAYER_DEATH
    } else if cause == "in_fire" || cause == "on_fire" || cause == "fire" || lava || cause == "hotFloor" {
        java_packets::SOUND_EVENT_HURT_ON_FIRE
    } else {
        java_packets::SOUND_EVENT_PLAYER_HURT
    };
    // Actual oracle cross-recipient enqueue order: observer damage, owner
    // damage, observer hurt/death sound (plus lava burn sound), then death/health.
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, p.entity_id, damage_id);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);

    g_contact_near.clear();
    // Sound variation is independent of the authoritative simulation RNG.
    java_packets::encode_registered_player_sound(g_contact_near, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
    if lava {
        // Entity.lavaHurt emits generic burn after accepted damage, to nearby viewers and owner.
        g_contact_burn.clear();
        let pitch: f32 = 2.0 + ((random_seed() & 0xFFFFFF) / 16777216.0) * 0.4;
        java_packets::encode_registered_player_sound(g_contact_burn, java_packets::SOUND_EVENT_GENERIC_BURN, p.x, p.y, p.z, 0.4, pitch, random_seed() as! i64);
        broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_burn);
        send_owner(s, p.entity_id, g_contact_burn);
    }
    if !p.alive {
        emit_fatal_player_death(s, p, cause);
        return;
    }
    if p.last_damage_absorbed_only {
        // Fully absorbed hit: send absorption metadata (index 17) only; MUST NOT send SetHealth or health metadata (index 9).
        if p.absorption != p.synced_absorption {
            send_absorption_metadata(s, p);
        }
    } else if p.absorption != p.synced_absorption {
        // Depleting hit: absorption decreased and normal HP also changed.
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, p.entity_id, p.health, true, p.absorption, true);
        send_observers_then_owner(s, p.entity_id, g_transport_pkt);
        p.synced_absorption = p.absorption;
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        send_owner(s, p.entity_id, g_transport_pkt);
    } else {
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        send_owner(s, p.entity_id, g_transport_pkt);
        // Vanilla entity tracking publishes dirty health on the next tick.
        queue_player_health_metadata(s, p);
    }
}

// Unified Java 26.3 fatal environmental death feedback (void, starve, or fallback causes).
fn sync_player_env_fatal_damage(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let damage_id = damage_type_for_cause(cause);
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, p.entity_id, damage_id);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);

    g_contact_near.clear();
    java_packets::encode_registered_player_sound(
        g_contact_near, java_packets::SOUND_EVENT_PLAYER_DEATH, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
    if cause == "lava" {
        g_contact_burn.clear();
        let pitch: f32 = 2.0 + ((random_seed() & 0xFFFFFF) / 16777216.0) * 0.4;
        java_packets::encode_registered_player_sound(
            g_contact_burn, java_packets::SOUND_EVENT_GENERIC_BURN, p.x, p.y, p.z, 0.4, pitch, random_seed() as! i64);
        broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_burn);
        send_owner(s, p.entity_id, g_contact_burn);
    }
    emit_fatal_player_death(s, p, cause);
}

fn registered_block_fall_sound(block_state: u16) -> i32 {
    if block_state == blocks::AIR {
        return java_packets::SOUND_EVENT_BLOCK_STONE_FALL;
    }
    g_transport_str.clear();
    blocks::append_name(block_state, g_transport_str);
    if g_transport_str == "minecraft:dirt"
        || g_transport_str == "minecraft:coarse_dirt"
        || g_transport_str == "minecraft:rooted_dirt"
        || g_transport_str == "minecraft:podzol"
        || g_transport_str == "minecraft:mycelium"
        || g_transport_str == "minecraft:dirt_path"
        || g_transport_str == "minecraft:farmland" {
        return java_packets::SOUND_EVENT_BLOCK_GRASS_FALL;
    }
    return match sound::block_sound_group(g_transport_str) {
        Grass => java_packets::SOUND_EVENT_BLOCK_GRASS_FALL,
        Straw => java_packets::SOUND_EVENT_BLOCK_GRASS_FALL,
        Wood => java_packets::SOUND_EVENT_BLOCK_WOOD_FALL,
        Sand => java_packets::SOUND_EVENT_BLOCK_SAND_FALL,
        Gravel => java_packets::SOUND_EVENT_BLOCK_GRAVEL_FALL,
        _ => java_packets::SOUND_EVENT_BLOCK_STONE_FALL,
    };
}

// Observed Java 26.3 physical fall damage feedback order:
// observer small_fall/big_fall sound -> observer block fall sound ->
// observer+owner damage_event (minecraft:fall) -> observer player.hurt sound ->
// owner SetHealth -> T+1 health metadata and entity motion (observer then owner).
// Owner receives zero fall/hurt sound packets and zero hurt_animation packets.
fn sync_player_fall_damage(s: Server&, pmgr: player::Manager&, idx: i64, fdmg: f64, block_state: u16) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    let fall_snd = if fdmg > 4.0 {
        java_packets::SOUND_EVENT_PLAYER_BIG_FALL
    } else {
        java_packets::SOUND_EVENT_PLAYER_SMALL_FALL
    };
    let block_fall_snd = registered_block_fall_sound(block_state);
    g_contact_near.clear();
    java_packets::encode_registered_player_sound(g_contact_near, fall_snd, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    java_packets::encode_registered_player_sound(
        g_contact_near, block_fall_snd, p.x, p.y, p.z, 0.5, 0.75, random_seed() as! i64);
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);

    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, p.entity_id, java_packets::DAMAGE_TYPE_FALL);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);

    let hurt_snd = if !p.alive {
        java_packets::SOUND_EVENT_PLAYER_DEATH
    } else {
        java_packets::SOUND_EVENT_PLAYER_HURT
    };
    g_contact_near.clear();
    java_packets::encode_registered_player_sound(
        g_contact_near, hurt_snd, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);

    if !p.alive {
        // Observed Java 26.3 fatal fall death tick order:
        // owner player_combat_kill -> observer+owner system_chat (death.fell.accident.generic) ->
        // observer+owner entity_event(3) -> T+1 health metadata + motion -> T+1 owner SetHealth(0.0).
        emit_fatal_player_death(s, p, "fall");
        return;
    }

    if p.last_damage_absorbed_only {
        if p.absorption != p.synced_absorption {
            send_absorption_metadata(s, p);
        }
    } else if p.absorption != p.synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, p.entity_id, p.health, true, p.absorption, true);
        send_observers_then_owner(s, p.entity_id, g_transport_pkt);
        p.synced_absorption = p.absorption;
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        send_owner(s, p.entity_id, g_transport_pkt);
    } else {
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        send_owner(s, p.entity_id, g_transport_pkt);
        queue_player_health_metadata(s, p);
    }
    queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, true);
}

// Observed Java 26.3 LivingEntity.tickDeath() at tick 20:
// entity_event(60) death smoke particles to observers+owner, then remove_entities to observers only.
fn sync_player_death_poof(s: Server&, entity_id: i32) {
    if s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, entity_id, java_packets::ENTITY_EVENT_DEATH_POOF);
    send_observers_then_owner(s, entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_remove_entity(g_transport_pkt, entity_id);
    send_observers_only(s, entity_id, g_transport_pkt);
}

// Sweep particles sample a 65536-point sine grid. Compute the sampled value
// on demand because this path only runs on an accepted sweep.
fn sweep_particle_direction(yaw: f32) -> f32, f32 {
    const SAMPLES:            i32 = 65536;
    const QUARTER_CYCLE:      f32 = 16384.0;
    const SAMPLES_PER_RADIAN: f32 = 10430.378;
    const RADIANS_PER_SAMPLE: f64 = (2.0 * 3.141592653589793) / SAMPLES;
    let safe_yaw = if is_finite(yaw) { yaw } else { 0.0 };
    let phase:     f32 = radians(safe_yaw) * SAMPLES_PER_RADIAN;
    let cos_phase: f32 = phase + QUARTER_CYCLE;
    // The float-to-int cast saturates in Java.
    let s = clamp(phase as f64, -2147483648.0, 2147483647.0) as i32;
    let c = clamp(cos_phase as f64, -2147483648.0, 2147483647.0) as i32;
    let sin_sample = (s & (SAMPLES - 1)) * RADIANS_PER_SAMPLE;
    let cos_sample = (c & (SAMPLES - 1)) * RADIANS_PER_SAMPLE;
    return -(sin(sin_sample) as f32), sin(cos_sample) as f32;
}

fn voice_pitch_random(base: f32) -> f32 {
    let r1: f32 = (random_seed() & 0xFFFFFF) / 16777216.0;
    let r2: f32 = (random_seed() & 0xFFFFFF) / 16777216.0;
    return (r1 - r2) * 0.2 + base;
}

fn select_player_attack_sound(dealt: bool, is_crit: bool, is_knockback: bool, is_sweep: bool, cd_strength: f64) -> i32 {
    if !dealt {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_NODAMAGE;
    }
    if is_crit {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_CRIT;
    }
    if is_knockback {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_KNOCKBACK;
    }
    if is_sweep {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_SWEEP;
    }
    if cd_strength > 0.9 {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_STRONG;
    }
    return java_packets::SOUND_EVENT_PLAYER_ATTACK_WEAK;
}

fn broadcast_player_attack_sound(
    s:            Server&,
    pmgr:         player::Manager&,
    attacker_idx: i64,
    dealt:        bool,
    is_crit:      bool,
    is_knockback: bool,
    is_sweep:     bool,
    cd_strength:  f64,
) {
    if s.conns.len == 0 || attacker_idx < 0 || attacker_idx >= pmgr.players.len { return; }
    let atk .= pmgr.players[attacker_idx];
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    let atk_snd = select_player_attack_sound(dealt, is_crit, is_knockback, is_sweep, cd_strength);
    g_contact_near.clear();
    java_packets::encode_registered_player_sound(
        g_contact_near, atk_snd, atk.x, atk.y, atk.z, 1.0, 1.0, random_seed() as! i64);
    broadcast_play_nearby(s, pmgr, -1, atk.x, atk.y, atk.z, SOUND_RADIUS_SQ, g_contact_near);
}

// Observed Java 26.3 PvP melee hit feedback order:
// observer+victim damage_event(player_attack, cause=attacker, direct=attacker) ->
// victim-only hurt_animation(yaw toward attacker) + victim-only set_entity_motion(kb) ->
// observer-only player.hurt/death sound at victim ->
// observer+victim attack sound (crit/knockback/sweep/strong/weak/nodamage) at attacker ->
// observer+victim level_particles (sweep_attack, damage_indicator) ->
// T+1: changed observer motion, observer+victim health metadata, then victim-only health HUD.
fn sync_player_melee_hit(
    s:            Server&,
    pmgr:         player::Manager&,
    attacker_idx: i64,
    victim_idx:   i64,
    dealt:        f64,
    cd_strength:  f64,
    is_crit:      bool,
    is_knockback: bool,
    is_sweep:     bool,
    kb_x:         f64,
    kb_y:         f64,
    kb_z:         f64,
) {
    if s.conns.len == 0 || attacker_idx < 0 || attacker_idx >= pmgr.players.len
        || victim_idx < 0 || victim_idx >= pmgr.players.len { return; }
    let atk .= pmgr.players[attacker_idx];
    let vt .= pmgr.players[victim_idx];
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;

    // 1. damage_event (player_attack) to observers then victim
    g_transport_pkt.clear();
    java_packets::encode_damage_event(
        g_transport_pkt,
        vt.entity_id,
        java_packets::DAMAGE_TYPE_PLAYER_ATTACK,
        atk.entity_id,
        atk.entity_id,
    );
    send_observers_then_owner(s, vt.entity_id, g_transport_pkt);

    // 2. victim-only hurt_animation (direction from victim toward attacker) + knockback motion
    let hdx = atk.x - vt.x;
    let hdz = atk.z - vt.z;
    let hurt_yaw = (atan2(hdz, hdx) * 180.0 / 3.141592653589793) as f32 - vt.yaw;
    g_transport_pkt.clear();
    java_packets::encode_hurt_animation(g_transport_pkt, vt.entity_id, hurt_yaw);
    java_packets::encode_set_entity_motion(g_transport_pkt, vt.entity_id, kb_x, kb_y, kb_z);
    send_owner(s, vt.entity_id, g_transport_pkt);

    // 3. observer-only hurt/death sound at victim position
    let hurt_snd = if !vt.alive {
        java_packets::SOUND_EVENT_PLAYER_DEATH
    } else {
        java_packets::SOUND_EVENT_PLAYER_HURT
    };
    g_contact_near.clear();
    java_packets::encode_registered_player_sound(
        g_contact_near, hurt_snd, vt.x, vt.y, vt.z, 1.0, voice_pitch_random(1.0), random_seed() as! i64);
    broadcast_play_nearby(s, pmgr, vt.entity_id, vt.x, vt.y, vt.z, SOUND_RADIUS_SQ, g_contact_near);

    // 4. attack sound at attacker position to all nearby players (including victim & attacker)
    broadcast_player_attack_sound(s, pmgr, attacker_idx, dealt > 0.0, is_crit, is_knockback, is_sweep, cd_strength);

    // 5. level_particles: sweep_attack + damage_indicator to all players
    let dmg_hearts = floor(dealt / 2.0) as i32;
    if is_sweep || dmg_hearts >= 1 {
        g_transport_pkt.clear();
        let standing_particle_height: f32 = 0.9;
        if is_sweep {
            let sx, sz = sweep_particle_direction(atk.yaw);
            java_packets::encode_level_particles_simple(
                g_transport_pkt,
                java_packets::PARTICLE_TYPE_SWEEP_ATTACK,
                atk.x + sx,
                atk.y + standing_particle_height,
                atk.z + sz,
                sx,
                0.0,
                sz,
                0.0,
                0.0,
                0.0,
                0,
            );
        }
        if dmg_hearts >= 1 {
            java_packets::encode_level_particles_simple(
                g_transport_pkt,
                java_packets::PARTICLE_TYPE_DAMAGE_INDICATOR,
                vt.x,
                vt.y + standing_particle_height,
                vt.z,
                0.1,
                0.0,
                0.1,
                0.2,
                0.2,
                0.2,
                dmg_hearts,
            );
        }
        send_observers_then_owner(s, vt.entity_id, g_transport_pkt);
    }

    if !vt.alive {
        emit_fatal_player_death(s, vt, "player");
        return;
    }

    queue_melee_observer_motion(s, vt);

    if vt.last_damage_absorbed_only {
        if vt.absorption != vt.synced_absorption {
            send_absorption_metadata(s, vt);
        }
    } else if vt.absorption != vt.synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, vt.entity_id, vt.health, true, vt.absorption, true);
        send_observers_then_owner(s, vt.entity_id, g_transport_pkt);
        vt.synced_absorption = vt.absorption;
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, vt.health, vt.hunger_state.food, vt.hunger_state.saturation);
        send_owner(s, vt.entity_id, g_transport_pkt);
    } else {
        s.pending_melee_vitals.push(JavaMeleeVitals {
            entity_id:  vt.entity_id,
            health:     vt.health,
            food:       vt.hunger_state.food,
            saturation: vt.hunger_state.saturation,
        });
    }
}

// Water extinguish sends a generic extinguish sound to the owner and nearby
// players. The owner creates its own splash; only observers get player.splash.
fn sync_player_fire_extinguished(s: Server&, pmgr: player::Manager&, idx: i64) {
    if s.conns.len == 0 { return; }
    let p .= pmgr.players[idx];
    // Oracle enqueue order for observers is player splash, then generic
    // extinguish. The owner generates its own splash locally.
    let splash_roll = (random_seed() & 0xFFFFFF) / 16777216.0;
    let splash_pitch: f32 = 0.6 + splash_roll * 0.4;
    g_transport_pkt.clear();
    java_packets::encode_registered_player_sound(g_transport_pkt, java_packets::SOUND_EVENT_PLAYER_SPLASH,
        p.x, p.y, p.z, 0.01568, splash_pitch, random_seed() as! i64);
    const SPLASH_RADIUS_SQ: f64 = 16.0 * 16.0;
    broadcast_play_nearby(s, pmgr, p.entity_id, p.x, p.y, p.z, SPLASH_RADIUS_SQ, g_transport_pkt);

    let extinguish_roll = (random_seed() & 0xFFFFFF) / 16777216.0;
    let extinguish_pitch: f32 = 1.5 + extinguish_roll * 0.5;
    g_transport_pkt.clear();
    java_packets::encode_registered_player_sound(g_transport_pkt, java_packets::SOUND_EVENT_GENERIC_EXTINGUISH_FIRE,
        p.x, p.y, p.z, 0.7, extinguish_pitch, random_seed() as! i64);
    broadcast_play(s, g_transport_pkt);
}

// Environmental fire visual flags become dirty one tick after the burn
// transition in the lava oracle, then are published by the next tracker tick.
fn queue_player_fire_flags(s: Server&, p: player::Player&) {
    var flags = java_packets::player_metadata_flags(p);
    var idx: i64 = -1;
    for i in s.pending_fire_flags.len {
        if s.pending_fire_flags[i].entity_id == p.entity_id { idx = i; break; }
    }
    if idx < 0 {
        s.pending_fire_flags.push(JavaContactMetadata {
            entity_id:     p.entity_id,
            flags:         flags,
            include_flags: true,
        });
    } else {
        s.pending_fire_flags[idx].flags = flags;
        s.pending_fire_flags[idx].include_flags = true;
    }
}

fn queue_player_health_metadata(s: Server&, p: player::Player&) {
    var idx: i64 = -1;
    for i in s.pending_contact_metadata.len {
        if s.pending_contact_metadata[i].entity_id == p.entity_id { idx = i; break; }
    }
    if idx < 0 {
        s.pending_contact_metadata.push(JavaContactMetadata {
            entity_id:      p.entity_id,
            health:         p.health,
            include_health: true,
        });
    } else {
        s.pending_contact_metadata[idx].health = p.health;
        s.pending_contact_metadata[idx].include_health = true;
    }
}

fn flush_contact_metadata(s: Server&) {
    // Flush already-due metadata first. Fire flag transitions are delayed one
    // tracker tick, then merged with health dirtiness accumulated this tick.
    for &entry in s.pending_contact_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_contact_metadata(g_transport_pkt, entry.entity_id, entry.flags,
            entry.health, entry.include_flags, entry.include_health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_contact_metadata.clear();
    for &flags in s.pending_fire_flags {
        var idx: i64 = -1;
        for i in s.pending_contact_metadata.len {
            if s.pending_contact_metadata[i].entity_id == flags.entity_id { idx = i; break; }
        }
        if idx < 0 {
            s.pending_contact_metadata.push(flags);
        } else {
            s.pending_contact_metadata[idx].flags = flags.flags;
            s.pending_contact_metadata[idx].include_flags = flags.include_flags;
        }
    }
    s.pending_fire_flags.clear();
}

fn sync_player_vitals(s: Server&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    if p.last_damage_absorbed_only && p.absorption != p.synced_absorption {
        send_absorption_metadata(s, p);
    }
    let emit_health = send_health && !p.last_damage_absorbed_only;
    g_transport_pkt.clear();
    if send_meta {
        java_packets::encode_player_metadata(g_transport_pkt, p);
    }
    if emit_health {
        java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
    }
    if send_hurt {
        java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
    }
    if g_transport_pkt.len == 0 { return; }
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == p.entity_id {
            match c.state {
                Play => {
                    owner_fd = c.fd;
                    send_conn(c, g_transport_pkt);
                    break;
                },
                _ => {},
            }
        }
    }
    if send_hurt {
        g_transport_pkt.clear();
        java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        broadcast_play_except(s, owner_fd, g_transport_pkt);
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    g_transport_pkt.clear();
    java_packets::encode_set_entity_motion(g_transport_pkt, entity_id, vx, vy, vz);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn send_mob_effect(s: Server&, entity_id: i32, effect_id: i32, amplifier: i32, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(s, entity_id, effect_id, amplifier, duration_ticks, remove, 0x06);
}

fn send_mob_effect_flags(s: Server&, entity_id: i32, effect_id: i32, amplifier: i32, duration_ticks: i32, remove: bool, flags: u8) {
    g_transport_pkt.clear();
    if remove {
        java_packets::encode_remove_mob_effect(g_transport_pkt, entity_id, effect_id);
    } else {
        java_packets::encode_update_mob_effect(g_transport_pkt, entity_id, effect_id, amplifier, duration_ticks, flags);
    }
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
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
            g_transport_str.clear();
            format(g_transport_str, "Kicked: ", reason);
            g_transport_pkt.clear();
            java_packets::encode_system_chat_colored(g_transport_pkt, g_transport_str, "red", false);
            send_conn(c, g_transport_pkt);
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
