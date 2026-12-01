// Opt-in packet enqueue trace for differential tests. Disabled on normal runs.
namespace java_proto;

import std;
import entity.player;
import protocol.codec;
import protocol.java.types;
import protocol.java_packets.constants;

var g_damage_trace_enabled = false;
var g_damage_trace_tick: i64 = 0;

// Explicitly distinguish authoritative environment state from packet enqueue.
fn damage_trace_player(p: player::Player&, phase: const u8[:]) {
    print("LW_DAMAGE_STATE tick=", g_damage_trace_tick, " player=", p.username,
        " phase=", phase, " entity=", p.entity_id, " health=", p.health,
        " air=", p.air_supply, " fireTicks=", p.fire_ticks, " onFire=", p.on_fire,
        " pos=", p.x, ",", p.y, ",", p.z, " onGround=", p.on_ground,
        " motion=", p.motion_x, ",", p.motion_y, ",", p.motion_z, " inputFlags=", p.input_flags,
        " push=", p.push_vx, ",", p.push_vy, ",", p.push_vz);
}

fn damage_trace_command(username: const u8[:], cmd: const u8[:], before: bool, pmgr: player::Manager&) {
    let phase = if before { "before" } else { "after" };
    let state_phase = if before { "command:before" } else { "command:after" };
    print("LW_DAMAGE_COMMAND tick=", g_damage_trace_tick, " player=", username,
        " phase=", phase, " command=", cmd);
    for &p in pmgr.players {
        if p.online { damage_trace_player(p, state_phase); }
    }
}

fn damage_trace_frames(c: JavaConn&, raw: const u8[:]) {
    if c.state != ConnState.Play { return; }
    var pos: i64 = 0;
    while pos < raw.len {
        let size, vn, ok = codec::read_i32(raw, pos);
        if !ok || size <= 0 || pos + vn + size > raw.len { break; }
        let start = pos + vn;
        let end = start + size;
        let pid, pn, pok = codec::read_i32(raw, start);
        if pok && start + pn <= end {
            if pid == java_packets::CB_PLAY_DAMAGE_EVENT || pid == java_packets::CB_PLAY_HURT_ANIM
                || pid == java_packets::CB_PLAY_SOUND || pid == java_packets::CB_PLAY_SOUND_ENTITY
                || pid == java_packets::CB_PLAY_SET_HEALTH || pid == java_packets::CB_PLAY_ENTITY_META
                || pid == java_packets::CB_PLAY_ENTITY_EVENT || pid == java_packets::CB_PLAY_SET_ENTITY_MOTION
                || pid == java_packets::CB_PLAY_PLAYER_COMBAT_KILL || pid == java_packets::CB_PLAY_SYNC_POS
                || pid == java_packets::CB_PLAY_UPDATE_TIME
                || pid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT || pid == java_packets::CB_PLAY_REMOVE_MOB_EFFECT {
                var hex: u8[>..] = [];
                let digits = "0123456789abcdef";
                for b in raw[start + pn..end] {
                    hex.push(digits[b >> 4]);
                    hex.push(digits[b & 15]);
                }
                print("LW_DAMAGE_PACKET tick=", g_damage_trace_tick, " player=", c.username, " packet=", pid, " payload=", hex);
            }
        }
        pos = end;
    }
}
