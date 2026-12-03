// Java player locator bar delta publication and respawn lifecycle.
namespace java_proto;

import std;
import math;
import core.version;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

var g_waypoint_pkt:    u8[>..] = [];
var g_waypoint_framed: u8[>..] = [];

// The player manager keeps append-only slots, so each entry keeps the same target.
fn ensure_waypoint_slots(s: Server&, pmgr: player::Manager&) {
    while s.waypoints.len < pmgr.players.len {
        s.waypoints.push(PlayerWaypoint {});
    }
}

fn send_waypoint_delta(s: Server&, target_idx: i64) -> i32 {
    var sent:          i32  = 0;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || !c.receives_waypoints || c.player_idx == target_idx {
            continue;
        }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_waypoint_framed, g_waypoint_pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if shared_thresh >= 0 {
                tx_append(c, g_waypoint_framed);
            } else {
                tx_append(c, g_waypoint_pkt);
            }
        } else {
            send_conn(c, g_waypoint_pkt);
        }
        sent++;
    }
    return sent;
}

fn untrack_player_waypoint(s: Server&, pmgr: player::Manager&, idx: i64) {
    if idx >= s.waypoints.len || !s.waypoints[idx].tracked { return; }
    s.waypoints[idx].tracked = false;
    g_waypoint_pkt.clear();
    java_packets::encode_waypoint_untrack(g_waypoint_pkt, pmgr.players[idx].uuid);
    let _ = send_waypoint_delta(s, idx);
}

fn publish_player_waypoint(s: Server&, pmgr: player::Manager&, idx: i64) -> i32 {
    if !s.locator_bar { return 0; }
    ensure_waypoint_slots(s, pmgr);
    let p .= pmgr.players[idx];
    let state .= s.waypoints[idx];
    let visible = p.online && !p.sneaking && p.gamemode != 3
        && (p.alive || (p.edition == version::Edition.Java && p.death_ticks < 20));
    if !visible {
        untrack_player_waypoint(s, pmgr, idx);
        return 0;
    }
    if state.available_tick > s.tick_count { return 0; }
    let x = floor(p.x) as i32;
    let y = floor(p.y) as i32;
    let z = floor(p.z) as i32;
    if state.tracked && x == state.x && y == state.y && z == state.z { return 0; }
    state.tracked = true;
    state.x = x;
    state.y = y;
    state.z = z;
    g_waypoint_pkt.clear();
    java_packets::encode_waypoint_track(g_waypoint_pkt, p.uuid, x, y, z);
    return send_waypoint_delta(s, idx);
}

fn enable_waypoint_receiver(s: Server&, pmgr: player::Manager&, c: JavaConn&) -> i32 {
    if !s.locator_bar || c.receives_waypoints { return 0; }
    c.receives_waypoints = true;
    g_waypoint_pkt.clear();
    var sent: i32 = 0;
    for i in s.waypoints.len {
        let state .= s.waypoints[i];
        if i == c.player_idx || !state.tracked { continue; }
        java_packets::encode_waypoint_track(g_waypoint_pkt, pmgr.players[i].uuid, state.x, state.y, state.z);
        sent++;
    }
    if g_waypoint_pkt.len > 0 { send_conn(c, g_waypoint_pkt); }
    return sent;
}

// Untrack everyone for the dying receiver, then untrack the victim for the other receivers.
fn remove_player_waypoints(s: Server&, pmgr: player::Manager&, victim_idx: i64) {
    if !s.locator_bar { return; }
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.player_idx != victim_idx || !c.receives_waypoints {
            continue;
        }
        c.receives_waypoints = false;
        g_waypoint_pkt.clear();
        for i in s.waypoints.len {
            if i != victim_idx && s.waypoints[i].tracked {
                java_packets::encode_waypoint_untrack(g_waypoint_pkt, pmgr.players[i].uuid);
            }
        }
        if g_waypoint_pkt.len > 0 { send_conn(c, g_waypoint_pkt); }
    }
    untrack_player_waypoint(s, pmgr, victim_idx);
}

// A quick respawn can precede the death poof. Publish the returned target after T+1 attributes.
fn prepare_respawn_waypoints(s: Server&, pmgr: player::Manager&, idx: i64) {
    if !s.locator_bar { return; }
    remove_player_waypoints(s, pmgr, idx);
    ensure_waypoint_slots(s, pmgr);
    s.waypoints[idx].available_tick = s.tick_count + 1;
}

fn sync_player_waypoints(s: Server&, pmgr: player::Manager&) -> i32 {
    if !s.locator_bar || pmgr.players.len < 2 { return 0; }
    var sent: i32 = 0;
    for i in pmgr.players.len {
        sent += publish_player_waypoint(s, pmgr, i);
    }
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
            continue;
        }
        let p .= pmgr.players[c.player_idx];
        if p.online && p.alive { sent += enable_waypoint_receiver(s, pmgr, c); }
    }
    return sent;
}
