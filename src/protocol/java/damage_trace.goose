// Opt-in packet enqueue trace for differential tests. Disabled on normal runs.
namespace java_proto;

import std;
import math;
import entity.player;
import protocol.codec;
import protocol.java.types;
import protocol.java_packets.constants;

var g_damage_trace_enabled = false;
var g_damage_trace_tick: i64 = 0;

fn jvdt_tick() -> i64 {
    return if g_damage_trace_tick > 0 { g_damage_trace_tick } else { 0 };
}

fn jvdt_finite_f32(v: f32) -> f32 {
    if !is_finite(v) { return 0.0; }
    return v;
}

fn jvdt_finite_f64(v: f64) -> f64 {
    if !is_finite(v) { return 0.0; }
    return v;
}

fn jvdt_is_traced_packet(pid: i32) -> bool {
    return pid == java_packets::CB_PLAY_DAMAGE_EVENT || pid == java_packets::CB_PLAY_HURT_ANIM
        || pid == java_packets::CB_PLAY_SOUND || pid == java_packets::CB_PLAY_SOUND_ENTITY
        || pid == java_packets::CB_PLAY_SET_HEALTH || pid == java_packets::CB_PLAY_ENTITY_META
        || pid == java_packets::CB_PLAY_ENTITY_EVENT || pid == java_packets::CB_PLAY_SET_ENTITY_MOTION
        || pid == java_packets::CB_PLAY_PLAYER_COMBAT_KILL || pid == java_packets::CB_PLAY_SYNC_POS
        || pid == java_packets::CB_PLAY_UPDATE_TIME
        || pid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT || pid == java_packets::CB_PLAY_REMOVE_MOB_EFFECT;
}

// Explicitly distinguish authoritative environment state from packet enqueue.
fn damage_trace_player(p: player::Player&, phase: const u8[:]) {
    if !g_damage_trace_enabled { return; }
    print("LW_DAMAGE_STATE tick=", jvdt_tick(), " player=", p.username,
        " phase=", phase, " entity=", p.entity_id, " health=", jvdt_finite_f32(p.health),
        " air=", p.air_supply, " fireTicks=", p.fire_ticks, " onFire=", p.on_fire,
        " pos=", jvdt_finite_f64(p.x), ",", jvdt_finite_f64(p.y), ",", jvdt_finite_f64(p.z),
        " onGround=", p.on_ground,
        " motion=", jvdt_finite_f64(p.motion_x), ",", jvdt_finite_f64(p.motion_y), ",", jvdt_finite_f64(p.motion_z),
        " inputFlags=", p.input_flags,
        " push=", jvdt_finite_f64(p.push_vx), ",", jvdt_finite_f64(p.push_vy), ",", jvdt_finite_f64(p.push_vz));
}

fn damage_trace_command(username: const u8[:], cmd: const u8[:], before: bool, pmgr: player::Manager&) {
    if !g_damage_trace_enabled { return; }
    let phase = if before { "before" } else { "after" };
    let state_phase = if before { "command:before" } else { "command:after" };
    print("LW_DAMAGE_COMMAND tick=", jvdt_tick(), " player=", username,
        " phase=", phase, " command=", cmd);
    for &p in pmgr.players {
        if p.online { damage_trace_player(p, state_phase); }
    }
}

fn damage_trace_frames(c: JavaConn&, raw: const u8[:]) {
    if !g_damage_trace_enabled || c.state != ConnState.Play || c.fd < 0 || c.tx_error || raw.len <= 0 { return; }
    var pos: i64 = 0;
    while pos < raw.len {
        let size, vn, ok = codec::read_i32(raw, pos);
        let rem = raw.len - pos;
        if !ok || size <= 0 || vn <= 0 || vn > rem || size > rem - vn { break; }
        let start = pos + vn;
        let end = start + size;
        let pid, pn, pok = codec::read_i32(raw, start);
        if pok && pn > 0 && pn <= end - start && jvdt_is_traced_packet(pid) {
            var hex: u8[>..] = [];
            let digits = "0123456789abcdef";
            for b in raw[start + pn..end] {
                hex.push(digits[b >> 4]);
                hex.push(digits[b & 15]);
            }
            print("LW_DAMAGE_PACKET tick=", jvdt_tick(), " player=", c.username, " packet=", pid, " payload=", hex);
        }
        pos = end;
    }
}
