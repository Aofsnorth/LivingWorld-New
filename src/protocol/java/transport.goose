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
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.damage_trace;

// Module-level reusable scratch buffers to keep Java packet framing/broadcasting allocation-free.
var g_tx_inner:      u8[>..]                     = [];
var g_tx_zbuf:       u8[>..]                     = [];
var g_tx_hdr:        u8[>..]                     = [];
var g_bcast_framed:  u8[>..]                     = [];
var g_transport_pkt: u8[>..]                     = [];
var g_contact_near:  u8[>..]                     = [];
var g_contact_far:   u8[>..]                     = [];
var g_contact_burn:  u8[>..]                     = [];
var g_rs_changed:    redstone::ChangedBlock[>..] = [];
var g_rs_tnt:        redstone::ChangedBlock[>..] = [];

fn frame_compressed_into(out: u8[>..]&, raw_frames: const u8[:], threshold: i32) {
    out.clear();
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || pos + vn + plen > raw_frames.len { break; }
        let body = raw_frames[pos + vn..pos + vn + plen];
        g_tx_inner.clear();
        if plen >= threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress(body, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                codec::write_i32(g_tx_inner, plen);
                g_tx_inner.append(g_tx_zbuf);
            } else {
                codec::write_i32(g_tx_inner, 0);
                g_tx_inner.append(body);
            }
        } else {
            codec::write_i32(g_tx_inner, 0);
            g_tx_inner.append(body);
        }
        g_tx_hdr.clear();
        codec::write_i32(g_tx_hdr, g_tx_inner.len as i32);
        out.append(g_tx_hdr);
        out.append(g_tx_inner);
        pos += vn + plen;
    }
}

fn flush_tx(c: JavaConn&) {
    if c.fd < 0 || c.tx_buf.len == 0 { return; }
    var off: i64 = 0;
    var tries = 0;
    while off < c.tx_buf.len && tries < 16 {
        let n = net::tcp_send(c.fd, c.tx_buf[off..]);
        if n < 0 {
            c.tx_error = true;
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
    if g_damage_trace_enabled { damage_trace_frames(c, raw_frames); }
    if c.compression_threshold < 0 {
        tx_append(c, raw_frames);
        flush_tx(c);
        return;
    }
    // Re-frame each uncompressed [VarInt(len)][body] packet into compressed format using scratch buffers:
    // [VarInt(pkt_len)][VarInt(data_len)][payload]
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || pos + vn + plen > raw_frames.len { break; }
        let body = raw_frames[pos + vn..pos + vn + plen];
        g_tx_inner.clear();
        if plen >= c.compression_threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress(body, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                codec::write_i32(g_tx_inner, plen);
                g_tx_inner.append(g_tx_zbuf);
            } else {
                codec::write_i32(g_tx_inner, 0);
                g_tx_inner.append(body);
            }
        } else {
            codec::write_i32(g_tx_inner, 0);
            g_tx_inner.append(body);
        }
        g_tx_hdr.clear();
        codec::write_i32(g_tx_hdr, g_tx_inner.len as i32);
        tx_append(c, g_tx_hdr);
        tx_append(c, g_tx_inner);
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
    // Compress/frame once when broadcasting to multiple compressed Play connections.
    if play_cnt >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
        for &c in s.conns {
            if c.fd >= 0 && c.fd != exclude_fd && c.state == ConnState.Play {
                if c.compression_threshold == shared_thresh {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, g_bcast_framed);
                    flush_tx(c);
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

// Current Java player tracker broadcasts to all play connections. Publish to
// observers first, then owner, as in the isolated command-effect oracle.
fn send_command_health_metadata(s: Server&, p: player::Player&, health: bool, particles: bool, include_particles: bool) {
    g_transport_pkt.clear();
    java_packets::encode_command_health_metadata(g_transport_pkt, p.entity_id, p.health, health, particles, include_particles);
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == p.entity_id {
            owner_fd = c.fd;
            break;
        }
    }
    broadcast_play_except(s, owner_fd, g_transport_pkt);
    for &c in s.conns {
        if c.fd >= 0 && c.fd == owner_fd && c.state == ConnState.Play {
            send_conn(c, g_transport_pkt);
            break;
        }
    }
}

fn send_command_instant_health_effect(s: Server&, entity_id: i32, amplifier: u8, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(s, entity_id, java_packets::MOB_EFFECT_INSTANT_HEALTH, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

// Nonlethal contact feedback: the victim plays its sound from DamageEvent.
// Nearby observers receive the positional sound as well as the damage event.
fn sync_player_contact_damage(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if s.conns.len == 0 { return; }
    let p .= pmgr.players[idx];
    g_transport_pkt.clear();
    g_contact_near.clear();
    g_contact_far.clear();
    let lava = cause == "lava";
    let damage_id = if lava { java_packets::DAMAGE_TYPE_LAVA } else if cause == "hotFloor" { java_packets::DAMAGE_TYPE_HOT_FLOOR } else { java_packets::DAMAGE_TYPE_CACTUS };
    let sound_id = if lava || cause == "hotFloor" { java_packets::SOUND_EVENT_HURT_ON_FIRE } else { java_packets::SOUND_EVENT_PLAYER_HURT };
    java_packets::encode_contact_damage_event(g_transport_pkt, p.entity_id, damage_id);
    g_contact_near.append(g_transport_pkt);
    g_contact_far.append(g_transport_pkt);
    // Sound variation is independent of the authoritative simulation RNG.
    java_packets::encode_registered_player_sound(g_contact_near, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
    if lava {
        // Entity.lavaHurt emits generic burn after accepted damage, to owner and nearby viewers.
        g_contact_burn.clear();
        let pitch: f32 = 2.0 + ((random_seed() & 0xFFFFFF) / 16777216.0) * 0.4;
        java_packets::encode_registered_player_sound(g_contact_burn, java_packets::SOUND_EVENT_GENERIC_BURN, p.x, p.y, p.z, 0.4, pitch, random_seed() as! i64);
        g_transport_pkt.append(g_contact_burn);
        g_contact_near.append(g_contact_burn);
    }
    java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
    // Vanilla entity tracking publishes dirty health on the next tick.
    java_packets::encode_living_health_metadata(s.pending_contact_metadata, p.entity_id, p.health);
    const SOUND_RADIUS_SQ: f64 = 16.0 * 16.0;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
            continue;
        }
        if c.entity_id == p.entity_id {
            send_conn(c, g_transport_pkt);
        } else {
            let viewer .= pmgr.players[c.player_idx];
            let dx = viewer.x - p.x;
            let dy = viewer.y - p.y;
            let dz = viewer.z - p.z;
            if dx * dx + dy * dy + dz * dz < SOUND_RADIUS_SQ {
                send_conn(c, g_contact_near);
            } else {
                send_conn(c, g_contact_far);
            }
        }
    }
}

// Environmental fire visual flags become dirty one tick after the burn
// transition in the lava oracle, then are published by the next tracker tick.
fn queue_player_fire_flags(s: Server&, p: player::Player&) {
    java_packets::encode_player_flags_metadata(s.pending_fire_flags, p);
}

fn flush_contact_metadata(s: Server&) {
    if s.pending_contact_metadata.len > 0 {
        broadcast_play(s, s.pending_contact_metadata);
        s.pending_contact_metadata.clear();
    }
    if s.pending_fire_flags.len > 0 {
        s.pending_contact_metadata.append(s.pending_fire_flags);
        s.pending_fire_flags.clear();
    }
}

fn sync_player_vitals(s: Server&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    g_transport_pkt.clear();
    if send_meta {
        java_packets::encode_player_metadata(g_transport_pkt, p);
    }
    if send_health {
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
