// Java player locator bar delta publication, visibility/dimension filtering, and respawn lifecycle.
// Implements Java 26.3 (Protocol 777) CB_PLAY_WAYPOINT (ID 141) parity:
// - Same-dimension filtering with automatic UNTRACK on dimension change or disconnect
// - Visibility suppression (spectator, sneaking, invisibility, carved pumpkin & mob heads, locator_bar gamerule)
// - Distance-tiered VEC3I (<=332m), CHUNK (<=5312m), and AZIMUTH (>5312m, >=0.5 deg delta) updates
namespace java_proto;

import std;
import math;
import binary;
import core.version;
import gameplay.item;
import entity.player;
import command.state.gamerule;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

const WAYPOINT_VEC3I_MAX_DIST_SQ:     f64 = 332.0 * 332.0;
const WAYPOINT_CHUNK_MAX_DIST_SQ:     f64 = 5312.0 * 5312.0;
const WAYPOINT_AZIMUTH_MIN_DELTA_RAD: f32 = 0.008726646; // 0.5 degrees (PI / 360)

const WAYPOINT_OP_TRACK:   i32 = 0;
const WAYPOINT_OP_UNTRACK: i32 = 1;
const WAYPOINT_OP_UPDATE:  i32 = 2;

const WAYPOINT_TYPE_VEC3I:   i32 = 1;
const WAYPOINT_TYPE_CHUNK:   i32 = 2;
const WAYPOINT_TYPE_AZIMUTH: i32 = 3;

struct WaypointLink {
    recv_idx: i64 = -1,
    tgt_idx:  i64 = -1,
    dim:      i32 = 0,
    mode:     i32 = 0,
    x:        i32 = 0,
    y:        i32 = 0,
    z:        i32 = 0,
    cx:       i32 = 0,
    cz:       i32 = 0,
    azimuth:  f32 = 0.0,
}

struct WaypointSlotMeta {
    eid:  i32    = -1,
    uuid: u8[16] = [0; 16],
}

var g_waypoint_pkt:       u8[>..]               = [];
var g_waypoint_body:      u8[>..]               = [];
var g_waypoint_framed:    u8[>..]               = [];
var g_waypoint_item_name: u8[>..]               = [];
var g_waypoint_dims:      i32[>..]              = [];
var g_waypoint_slots:     WaypointSlotMeta[>..] = [];
var g_waypoint_links:     WaypointLink[>..]     = [];

fn reset_waypoint_state() {
    g_waypoint_dims.clear();
    g_waypoint_slots.clear();
    g_waypoint_links.clear();
}

fn jvwp_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn jvwp_pos_finite(x: f64, y: f64, z: f64) -> bool {
    return jvwp_is_finite(x) && jvwp_is_finite(y) && jvwp_is_finite(z);
}

fn jvwp_floor_i32(v: f64) -> i32 {
    if !jvwp_is_finite(v) { return 0; }
    let f = floor(v);
    if f <= -2147483648.0 { return -2147483648; }
    if f >= 2147483647.0 { return 2147483647; }
    return f as i32;
}

fn chunk_coord(v: i32) -> i32 {
    return if v >= 0 { v / 16 } else { (v - 15) / 16 };
}

fn angle_diff_abs(a: f32, b: f32) -> f32 {
    if a != a || (a - a) != 0.0 || b != b || (b - b) != 0.0 { return 0.0; }
    var d = (a as f64) - b;
    let two_pi: f64 = 6.283185307179586;
    let pi_d:   f64 = 3.141592653589793;
    if d != d || (d - d) != 0.0 { return 0.0; }
    if d > 1.0e12 || d < -1.0e12 { return 0.0; }
    if d > pi_d || d < -pi_d {
        let k = (d / two_pi) as i64;
        d -= k * two_pi;
        while d > pi_d { d -= two_pi; }
        while d < -pi_d { d += two_pi; }
    }
    return (if d < 0.0 { -d } else { d }) as f32;
}

fn waypoint_mode_for_dist_sq(dist_sq: f64) -> i32 {
    if dist_sq <= WAYPOINT_VEC3I_MAX_DIST_SQ { return WAYPOINT_TYPE_VEC3I; }
    if dist_sq <= WAYPOINT_CHUNK_MAX_DIST_SQ { return WAYPOINT_TYPE_CHUNK; }
    return WAYPOINT_TYPE_AZIMUTH;
}

fn is_locator_bar_enabled(s: Server&) -> bool {
    return s.locator_bar && command::g_gamerules.locator_bar;
}

fn is_waypoint_mask_helmet(p: player::Player&) -> bool {
    let st = p.inventory[player::SLOT_HELMET];
    if item::is_empty(st) { return false; }
    g_waypoint_item_name.clear();
    item::append_name(st.item_id, g_waypoint_item_name);
    return g_waypoint_item_name == "minecraft:carved_pumpkin"
        || g_waypoint_item_name == "minecraft:player_head"
        || g_waypoint_item_name == "minecraft:creeper_head"
        || g_waypoint_item_name == "minecraft:zombie_head"
        || g_waypoint_item_name == "minecraft:skeleton_skull"
        || g_waypoint_item_name == "minecraft:wither_skeleton_skull"
        || g_waypoint_item_name == "minecraft:dragon_head"
        || g_waypoint_item_name == "minecraft:piglin_head";
}

fn is_waypoint_visible(p: player::Player&) -> bool {
    if !p.online || p.sneaking || p.gamemode == 3 { return false; }
    if !(p.alive || (p.edition == version::Edition.Java && p.death_ticks < 20)) { return false; }
    if player::has_effect(p, player::EFFECT_INVISIBILITY) { return false; }
    if is_waypoint_mask_helmet(p) { return false; }
    return true;
}

fn encode_waypoint_payload(
    out:     u8[>..]&,
    op:      i32,
    uuid:    const u8[16],
    mode:    i32,
    x:       i32,
    y:       i32,
    z:       i32,
    cx:      i32,
    cz:      i32,
    azimuth: f32,
) {
    g_waypoint_body.clear();
    codec::write_i32(g_waypoint_body, op);
    g_waypoint_body.push(1); // isUUID = true
    g_waypoint_body.append(uuid);
    codec::write_string(g_waypoint_body, "minecraft:default");
    g_waypoint_body.push(0); // hasColor = false
    codec::write_i32(g_waypoint_body, mode);
    if mode == WAYPOINT_TYPE_VEC3I {
        codec::write_i32(g_waypoint_body, x);
        codec::write_i32(g_waypoint_body, y);
        codec::write_i32(g_waypoint_body, z);
    } else if mode == WAYPOINT_TYPE_CHUNK {
        codec::write_i32(g_waypoint_body, cx);
        codec::write_i32(g_waypoint_body, cz);
    } else if mode == WAYPOINT_TYPE_AZIMUTH {
        binary::write_f32be(g_waypoint_body, azimuth);
    }
    codec::frame_java_packet(out, java_packets::CB_PLAY_WAYPOINT, g_waypoint_body);
}

fn send_waypoint_frame(c: JavaConn&, raw_pkt: const u8[:]) {
    if c.fd < 0 || raw_pkt.len == 0 { return; }
    if c.compression_threshold >= 0 {
        frame_compressed_into(g_waypoint_framed, raw_pkt, c.compression_threshold);
        tx_append(c, g_waypoint_framed);
    } else {
        tx_append(c, raw_pkt);
    }
}

fn find_waypoint_link(recv_idx: i64, tgt_idx: i64) -> i64 {
    for i in g_waypoint_links.len {
        if g_waypoint_links[i].recv_idx == recv_idx && g_waypoint_links[i].tgt_idx == tgt_idx {
            return i;
        }
    }
    return -1;
}

fn remove_waypoint_link_at(idx: i64) {
    let last = g_waypoint_links.len - 1;
    if idx != last { g_waypoint_links[idx] = g_waypoint_links[last]; }
    g_waypoint_links.pop();
}

// Keeps `s.waypoints`, `g_waypoint_dims`, and `g_waypoint_slots` bounded to `pmgr.players.len`
// and detects recycled player slots (VP-PF07 P0-1) via `entity_id` mismatch, untracking the
// prior occupant's UUID and pruning any stale receiver/target links before reuse.
fn ensure_waypoint_slots(s: Server&, pmgr: player::Manager&) {
    if s.waypoints.len == 0 {
        reset_waypoint_state();
    }
    while s.waypoints.len < pmgr.players.len {
        s.waypoints.push(PlayerWaypoint {});
    }
    while s.waypoints.len > pmgr.players.len {
        s.waypoints.pop();
    }
    while g_waypoint_dims.len < s.waypoints.len {
        g_waypoint_dims.push(0);
    }
    while g_waypoint_dims.len > s.waypoints.len {
        g_waypoint_dims.pop();
    }
    while g_waypoint_slots.len < s.waypoints.len {
        g_waypoint_slots.push(WaypointSlotMeta {});
    }
    while g_waypoint_slots.len > s.waypoints.len {
        g_waypoint_slots.pop();
    }
    for i in s.waypoints.len {
        let cur_eid = pmgr.players[i].entity_id;
        let prev_eid = g_waypoint_slots[i].eid;
        if prev_eid >= 0 && prev_eid != cur_eid {
            // Slot `i` was recycled for a new player: untrack the previous occupant's UUID
            // from active receivers and clear all stale waypoint state/links for this index.
            g_waypoint_pkt.clear();
            java_packets::encode_waypoint_untrack(g_waypoint_pkt, g_waypoint_slots[i].uuid);
            for &c in s.conns {
                if c.fd < 0 || c.state != ConnState.Play || !c.receives_waypoints || c.player_idx == i {
                    continue;
                }
                let li = find_waypoint_link(c.player_idx, i);
                if li >= 0 {
                    send_waypoint_frame(c, g_waypoint_pkt);
                    remove_waypoint_link_at(li);
                }
            }
            var li: i64 = 0;
            while li < g_waypoint_links.len {
                if g_waypoint_links[li].recv_idx == i || g_waypoint_links[li].tgt_idx == i {
                    remove_waypoint_link_at(li);
                    continue;
                }
                li++;
            }
            s.waypoints[i] = PlayerWaypoint {};
            g_waypoint_dims[i] = pmgr.players[i].dim;
            g_waypoint_slots[i] = WaypointSlotMeta { eid: cur_eid, uuid: pmgr.players[i].uuid };
        } else if prev_eid < 0 {
            g_waypoint_slots[i] = WaypointSlotMeta { eid: cur_eid, uuid: pmgr.players[i].uuid };
        }
    }
}

fn sync_receiver_target_link(
    c:       JavaConn&,
    rp:      player::Player&,
    tgt_idx: i64,
    tp:      player::Player&,
    tx:      i32,
    ty:      i32,
    tz:      i32,
) -> i32 {
    let li = find_waypoint_link(c.player_idx, tgt_idx);
    if rp.dim != tp.dim {
        if li >= 0 {
            g_waypoint_pkt.clear();
            java_packets::encode_waypoint_untrack(g_waypoint_pkt, tp.uuid);
            send_waypoint_frame(c, g_waypoint_pkt);
            remove_waypoint_link_at(li);
            return 1;
        }
        return 0;
    }
    if !jvwp_pos_finite(rp.x, rp.y, rp.z) || !jvwp_pos_finite(tp.x, tp.y, tp.z) {
        return 0;
    }
    let dx = tp.x - rp.x;
    let dz = tp.z - rp.z;
    let dist_sq = dx * dx + dz * dz;
    let mode = waypoint_mode_for_dist_sq(dist_sq);
    let cx = chunk_coord(tx);
    let cz = chunk_coord(tz);
    let az = atan2(dz, dx) as f32;
    if li < 0 {
        g_waypoint_pkt.clear();
        encode_waypoint_payload(g_waypoint_pkt, WAYPOINT_OP_TRACK, tp.uuid, mode, tx, ty, tz, cx, cz, az);
        send_waypoint_frame(c, g_waypoint_pkt);
        g_waypoint_links.push(WaypointLink {
            recv_idx: c.player_idx,
            tgt_idx:  tgt_idx,
            dim:      tp.dim,
            mode:     mode,
            x:        tx,
            y:        ty,
            z:        tz,
            cx:       cx,
            cz:       cz,
            azimuth:  az,
        });
        return 1;
    }
    let link .= g_waypoint_links[li];
    var changed: bool = link.mode != mode || link.dim != tp.dim;
    if !changed {
        if mode == WAYPOINT_TYPE_VEC3I {
            changed = tx != link.x || ty != link.y || tz != link.z;
        } else if mode == WAYPOINT_TYPE_CHUNK {
            changed = cx != link.cx || cz != link.cz;
        } else {
            changed = angle_diff_abs(az, link.azimuth) >= WAYPOINT_AZIMUTH_MIN_DELTA_RAD;
        }
    }
    if !changed { return 0; }
    g_waypoint_pkt.clear();
    encode_waypoint_payload(g_waypoint_pkt, WAYPOINT_OP_UPDATE, tp.uuid, mode, tx, ty, tz, cx, cz, az);
    send_waypoint_frame(c, g_waypoint_pkt);
    link.dim = tp.dim;
    link.mode = mode;
    link.x = tx;
    link.y = ty;
    link.z = tz;
    link.cx = cx;
    link.cz = cz;
    link.azimuth = az;
    return 1;
}

fn untrack_player_waypoint(s: Server&, pmgr: player::Manager&, idx: i64) {
    if idx < 0 || idx >= s.waypoints.len || idx >= pmgr.players.len || !s.waypoints[idx].tracked { return; }
    s.waypoints[idx].tracked = false;
    g_waypoint_pkt.clear();
    java_packets::encode_waypoint_untrack(g_waypoint_pkt, pmgr.players[idx].uuid);
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || !c.receives_waypoints || c.player_idx == idx {
            continue;
        }
        let li = find_waypoint_link(c.player_idx, idx);
        if li >= 0 {
            send_waypoint_frame(c, g_waypoint_pkt);
            remove_waypoint_link_at(li);
        }
    }
    var i: i64 = 0;
    while i < g_waypoint_links.len {
        if g_waypoint_links[i].tgt_idx == idx {
            remove_waypoint_link_at(i);
            continue;
        }
        i++;
    }
}

fn publish_player_waypoint(s: Server&, pmgr: player::Manager&, idx: i64) -> i32 {
    ensure_waypoint_slots(s, pmgr);
    if idx < 0 || idx >= pmgr.players.len || idx >= s.waypoints.len { return 0; }
    if !is_locator_bar_enabled(s) {
        if s.waypoints[idx].tracked {
            untrack_player_waypoint(s, pmgr, idx);
        }
        return 0;
    }
    let p .= pmgr.players[idx];
    let state .= s.waypoints[idx];
    if !is_waypoint_visible(p) || !jvwp_pos_finite(p.x, p.y, p.z) {
        untrack_player_waypoint(s, pmgr, idx);
        return 0;
    }
    if state.available_tick > s.tick_count { return 0; }
    let x = jvwp_floor_i32(p.x);
    let y = jvwp_floor_i32(p.y);
    let z = jvwp_floor_i32(p.z);
    state.tracked = true;
    state.x = x;
    state.y = y;
    state.z = z;
    g_waypoint_dims[idx] = p.dim;
    var sent: i32 = 0;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || !c.receives_waypoints
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len || c.player_idx == idx {
            continue;
        }
        sent += sync_receiver_target_link(c, pmgr.players[c.player_idx], idx, p, x, y, z);
    }
    return sent;
}

fn enable_waypoint_receiver(s: Server&, pmgr: player::Manager&, c: JavaConn&) -> i32 {
    if !is_locator_bar_enabled(s) || c.receives_waypoints
        || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        return 0;
    }
    ensure_waypoint_slots(s, pmgr);
    c.receives_waypoints = true;
    let rp .= pmgr.players[c.player_idx];
    var sent: i32 = 0;
    for i in s.waypoints.len {
        let state .= s.waypoints[i];
        if i == c.player_idx || !state.tracked { continue; }
        sent += sync_receiver_target_link(c, rp, i, pmgr.players[i], state.x, state.y, state.z);
    }
    return sent;
}

// Untrack everyone for the dying/leaving receiver, then untrack the victim for other receivers.
fn remove_player_waypoints(s: Server&, pmgr: player::Manager&, victim_idx: i64) {
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.player_idx != victim_idx || !c.receives_waypoints {
            continue;
        }
        c.receives_waypoints = false;
        g_waypoint_pkt.clear();
        var i: i64 = 0;
        while i < g_waypoint_links.len {
            if g_waypoint_links[i].recv_idx == victim_idx {
                let tidx = g_waypoint_links[i].tgt_idx;
                if tidx >= 0 && tidx < pmgr.players.len {
                    java_packets::encode_waypoint_untrack(g_waypoint_pkt, pmgr.players[tidx].uuid);
                }
                remove_waypoint_link_at(i);
                continue;
            }
            i++;
        }
        if g_waypoint_pkt.len > 0 { send_waypoint_frame(c, g_waypoint_pkt); }
    }
    // Prune any orphaned receiver links if the connection was already closed before cleanup.
    var ri: i64 = 0;
    while ri < g_waypoint_links.len {
        if g_waypoint_links[ri].recv_idx == victim_idx {
            remove_waypoint_link_at(ri);
            continue;
        }
        ri++;
    }
    untrack_player_waypoint(s, pmgr, victim_idx);
}

// A quick respawn can precede the death poof. Publish the returned target after T+1 attributes.
fn prepare_respawn_waypoints(s: Server&, pmgr: player::Manager&, idx: i64) {
    if !is_locator_bar_enabled(s) { return; }
    remove_player_waypoints(s, pmgr, idx);
    ensure_waypoint_slots(s, pmgr);
    if idx < 0 || idx >= s.waypoints.len { return; }
    s.waypoints[idx].available_tick = s.tick_count + 1;
}

fn disable_all_waypoints(s: Server&, pmgr: player::Manager&) -> i32 {
    var sent: i32 = 0;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || !c.receives_waypoints { continue; }
        c.receives_waypoints = false;
        g_waypoint_pkt.clear();
        var i: i64 = 0;
        while i < g_waypoint_links.len {
            if g_waypoint_links[i].recv_idx == c.player_idx {
                let tidx = g_waypoint_links[i].tgt_idx;
                if tidx >= 0 && tidx < pmgr.players.len {
                    java_packets::encode_waypoint_untrack(g_waypoint_pkt, pmgr.players[tidx].uuid);
                    sent++;
                }
                remove_waypoint_link_at(i);
                continue;
            }
            i++;
        }
        if g_waypoint_pkt.len > 0 { send_waypoint_frame(c, g_waypoint_pkt); }
    }
    for i in s.waypoints.len {
        s.waypoints[i].tracked = false;
    }
    g_waypoint_links.clear();
    return sent;
}

fn sync_player_waypoints(s: Server&, pmgr: player::Manager&) -> i32 {
    if !is_locator_bar_enabled(s) { return disable_all_waypoints(s, pmgr); }
    if pmgr.players.len < 2 { return 0; }
    var sent: i32 = 0;
    for i in pmgr.players.len {
        sent += publish_player_waypoint(s, pmgr, i);
    }
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
            continue;
        }
        let p .= pmgr.players[c.player_idx];
        if p.online && p.alive {
            sent += enable_waypoint_receiver(s, pmgr, c);
        } else if !p.online && c.receives_waypoints {
            remove_player_waypoints(s, pmgr, c.player_idx);
        }
    }
    return sent;
}
