// Java Edition 26.3 (Protocol 777) entity motion, movement, combat/respawn, effects, sound, and world-event encoders.
namespace java_packets;

import std;
import binary;
import math;
import entity.player;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;
import protocol.java_packets.entity_meta;
import protocol.java_packets.entity_spawn;
import protocol.java_packets.play_state;

var g_jp_ent_body: u8[>..] = [];

fn jpen_finite_f32(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) { return fallback; }
    return v;
}

fn jpen_nonneg_f32(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) || v < 0.0 { return fallback; }
    return v;
}

fn jpen_pos_f32(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) || v <= 0.0 { return fallback; }
    return v;
}

fn jpen_finite_f64(v: f64, fallback: f64) -> f64 {
    if !is_finite(v) { return fallback; }
    return v;
}

fn jpen_clamp_gamemode(gm: i32) -> i32 {
    if gm < 0 || gm > 3 { return 0; }
    return gm;
}

fn jpen_encode_prev_gamemode(prev: i32) -> i32 {
    if prev < 0 || prev > 3 { return 0; }
    return prev + 1;
}

fn jpen_clamp_sound_source(source: i32) -> i32 {
    if source < 0 || source > 10 { return 0; }
    return source;
}

fn encode_hurt_animation(out: u8[>..]&, entity_id: i32, yaw: f32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(yaw, 0.0));
    codec::frame_java_packet(out, CB_PLAY_HURT_ANIM, g_jp_ent_body);
}

fn encode_rotate_head(out: u8[>..]&, entity_id: i32, head_yaw: f32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    g_jp_ent_body.push(deg_to_angle(head_yaw));
    codec::frame_java_packet(out, CB_PLAY_ROTATE_HEAD, g_jp_ent_body);
}

fn encode_take_item_entity(out: u8[>..]&, item_entity_id: i32, collector_entity_id: i32, count: i32) {
    let safe_count = if count < 0 { 0 } else { count };
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, item_entity_id);
    codec::write_i32(g_jp_ent_body, collector_entity_id);
    codec::write_i32(g_jp_ent_body, safe_count);
    codec::frame_java_packet(out, CB_PLAY_TAKE_ITEM_ENTITY, g_jp_ent_body);
}

// Exact Protocol 777 (26.3) ClientboundPlayerCombatKillPacket (ID 69 / 0x45).
fn encode_player_combat_kill(out: u8[>..]&, player_id: i32, message: const u8[:]) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, player_id);
    let mlen = if message.len > 65535 { 65535 } else { message.len };
    g_jp_ent_body.push(nbt::TAG_STRING);
    binary::write_u16be(g_jp_ent_body, mlen as u16);
    g_jp_ent_body.append(message[0..mlen]);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, g_jp_ent_body);
}

fn encode_player_combat_kill_translate(out: u8[>..]&, player_id: i32, key: const u8[:], arg_text: const u8[:]) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, player_id);
    nbt::write_translate_component(g_jp_ent_body, key, arg_text);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, g_jp_ent_body);
}

struct RespawnInfo {
    hashed_seed:       i64,
    gamemode:          i32,
    previous_gamemode: i32    = -1,
    is_flat:           bool   = false,
    has_death_pos:     bool   = false,
    death_pos:         i32[3] = [0; 3],
    death_dim:         i32    = 0,
    sea_level:         i32    = 63,
    data_kept:         u8     = 0,
}

// Protocol 777 (26.3) respawn in the target dimension (`0`=Overworld, `-1`=Nether, `1`=End).
fn encode_respawn_dim(out: u8[>..]&, info: RespawnInfo, dim: i32) {
    let dim_type_id = java_dimension_type_id(dim);
    let dim_name = java_dimension_name(dim);
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, dim_type_id); // dimension_type registry ID (0=overworld, 2=the_end, 3=the_nether)
    codec::write_string(g_jp_ent_body, dim_name);
    binary::write_i64be(g_jp_ent_body, info.hashed_seed);
    codec::write_i32(g_jp_ent_body, jpen_clamp_gamemode(info.gamemode));
    codec::write_i32(g_jp_ent_body, jpen_encode_prev_gamemode(info.previous_gamemode)); // 0 = absent
    g_jp_ent_body.push(0); // is_debug
    g_jp_ent_body.push(if info.is_flat { 1 } else { 0 });
    g_jp_ent_body.push(if info.has_death_pos { 1 } else { 0 });
    if info.has_death_pos {
        codec::write_string(g_jp_ent_body, java_dimension_name(info.death_dim));
        binary::write_u64be(g_jp_ent_body, codec::pack_pos(info.death_pos[0], info.death_pos[1], info.death_pos[2]));
    }
    codec::write_i32(g_jp_ent_body, 0); // portal cooldown
    codec::write_i32(g_jp_ent_body, info.sea_level);
    g_jp_ent_body.push(info.data_kept);
    codec::frame_java_packet(out, CB_PLAY_RESPAWN, g_jp_ent_body);
}

// Legacy Overworld wrapper for Protocol 777 (26.3) respawn.
fn encode_respawn(out: u8[>..]&, info: RespawnInfo) {
    encode_respawn_dim(out, info, 0);
}

// Smooth interpolated position+rotation sync (Java 26.3 ClientboundEntityPositionSyncPacket, ID 35).
// Uses PositionPath.Linear (type 0) so the client runs smooth 3-tick interpolation and walking animations.
fn encode_entity_position_sync(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, 0); // PositionPath.Type.LINEAR
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(x, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(y, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(z, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(yaw, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(pitch, 0.0));
    g_jp_ent_body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, g_jp_ent_body);
}

// The respawn tracker uses the sampled path variant with one point over two ticks.
fn encode_respawn_position_sync(out: u8[>..]&, p: player::Player&) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, p.entity_id);
    codec::write_i32(g_jp_ent_body, 1); // sampled position path
    codec::write_i32(g_jp_ent_body, 1); // one position
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(p.x, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(p.y, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(p.z, 0.0));
    codec::write_i32(g_jp_ent_body, 2); // interpolation ticks
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(p.yaw, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(p.pitch, 0.0));
    g_jp_ent_body.push(if p.on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, g_jp_ent_body);
}

// The first post-respawn position delta establishes the tracked ground state
// (Java 26.3 ClientboundMoveEntityPacket.Pos, ID 54: entityId, packedProperties, VecDelta).
fn encode_spawn_position_delta(out: u8[>..]&, entity_id: i32, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, if on_ground { 1 } else { 0 }); // packProperties(onGround, stepCount=0)
    for _ in 3 { binary::write_i16be(g_jp_ent_body, 0); }
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_POS, g_jp_ent_body);
}

// Delta position update (Java 26.3 ClientboundMoveEntityPacket.Pos, ID 54):
// entityId (VarInt), packedProperties = (onGround ? 1 : 0) | (stepCount << 1) (VarInt),
// VecDelta.Linear(dx, dy, dz) as 3x i16be scaled by 4096 (valid when |delta| < 8 blocks).
fn encode_move_entity_pos(out: u8[>..]&, entity_id: i32, dx: i16, dy: i16, dz: i16, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, if on_ground { 1 } else { 0 }); // packProperties(onGround, stepCount=0)
    binary::write_i16be(g_jp_ent_body, dx);
    binary::write_i16be(g_jp_ent_body, dy);
    binary::write_i16be(g_jp_ent_body, dz);
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_POS, g_jp_ent_body);
}

// Delta position + rotation update (Java 26.3 ClientboundMoveEntityPacket.PosRot, ID 55):
// entityId (VarInt), packedProperties (VarInt), VecDelta.Linear(dx, dy, dz), yRot (i8), xRot (i8).
fn encode_move_entity_pos_rot(
    out:       u8[>..]&,
    entity_id: i32,
    dx:        i16,
    dy:        i16,
    dz:        i16,
    yaw:       f32,
    pitch:     f32,
    on_ground: bool,
) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, if on_ground { 1 } else { 0 }); // packProperties(onGround, stepCount=0)
    binary::write_i16be(g_jp_ent_body, dx);
    binary::write_i16be(g_jp_ent_body, dy);
    binary::write_i16be(g_jp_ent_body, dz);
    g_jp_ent_body.push(deg_to_angle(yaw));
    g_jp_ent_body.push(deg_to_angle(pitch));
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_POS_ROT, g_jp_ent_body);
}

// Smooth body yaw + pitch rotation without position change (Java 26.3 ClientboundMoveEntityPacket.Rot, ID 57).
fn encode_move_entity_rot(out: u8[>..]&, entity_id: i32, yaw: f32, pitch: f32, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    g_jp_ent_body.push(if on_ground { 1 } else { 0 });
    g_jp_ent_body.push(deg_to_angle(yaw));
    g_jp_ent_body.push(deg_to_angle(pitch));
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_ROT, g_jp_ent_body);
}

fn encode_entity_teleport(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(x, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(y, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(z, 0.0));
    binary::write_f64be(g_jp_ent_body, 0.0);
    binary::write_f64be(g_jp_ent_body, 0.0);
    binary::write_f64be(g_jp_ent_body, 0.0);
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(yaw, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_finite_f32(pitch, 0.0));
    binary::write_i32be(g_jp_ent_body, 0); // relative flags
    g_jp_ent_body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_TELEPORT, g_jp_ent_body);
}

fn encode_remove_entity(out: u8[>..]&, entity_id: i32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 1);
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_ENTITIES, g_jp_ent_body);
}

// Java 26.3 (Protocol 777) ClientboundAnimatePacket action IDs (CB 2 / 0x02).
// Note: Hand swings moved to ClientboundSwingAnimationPacket (CB 123 / 0x7B),
// renumbering WAKE_UP=0, CRITICAL_HIT=1, MAGIC_CRITICAL_HIT=2.
const ANIMATE_ACTION_WAKE_UP:            u8 = 0;
const ANIMATE_ACTION_CRITICAL_HIT:       u8 = 1;
const ANIMATE_ACTION_MAGIC_CRITICAL_HIT: u8 = 2;

// Java 26.3 (Protocol 777) SwingAnimationType enum IDs (WHACK=1 is in constants.goose).
const SWING_TYPE_NONE: i32 = 0;
const SWING_TYPE_STAB: i32 = 2;

// Java 26.3 (Protocol 777) ClientboundAnimatePacket (CB 2 / 0x02):
//   entityId(VarInt), action(UnsignedByte: 0=WAKE_UP, 1=CRITICAL_HIT, 2=MAGIC_CRITICAL_HIT).
fn encode_animate_effect(out: u8[>..]&, entity_id: i32, action: u8) {
    if action > ANIMATE_ACTION_MAGIC_CRITICAL_HIT { return; }
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    g_jp_ent_body.push(action);
    codec::frame_java_packet(out, CB_PLAY_ANIMATE, g_jp_ent_body);
}

// Java 26.3 (Protocol 777) ClientboundSwingAnimationPacket (CB 123 / 0x7B):
//   entityId(VarInt), hand(VarInt: 0=MAIN_HAND, 1=OFF_HAND),
//   SwingAnimation{type(VarInt: 0=NONE, 1=WHACK, 2=STAB), duration(VarInt: >=0, default 6)}.
fn encode_swing_animation(out: u8[>..]&, entity_id: i32, hand: i32, swing_type: i32, duration: i32) {
    let safe_hand: i32 = if hand == 1 { 1 } else { 0 };
    let safe_type: i32 = if swing_type < SWING_TYPE_NONE || swing_type > SWING_TYPE_STAB { SWING_TYPE_WHACK } else { swing_type };
    let safe_dur:  i32 = if duration < 0 { 0 } else { duration };
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, safe_hand);
    codec::write_i32(g_jp_ent_body, safe_type);
    codec::write_i32(g_jp_ent_body, safe_dur);
    codec::frame_java_packet(out, CB_PLAY_SWING_ANIMATION, g_jp_ent_body);
}

// Default WHACK/6 hand swing encoder for ClientboundSwingAnimationPacket (CB 123 / 0x7B).
// Translates legacy pre-26.3 action IDs (2=WAKE_UP, 3=OFF_HAND, 4=CRIT, 5=MAGIC_CRIT) to Protocol 777 packets.
fn encode_entity_animation(out: u8[>..]&, entity_id: i32, hand: u8) {
    if hand == 0 {
        encode_swing_animation(out, entity_id, 0, SWING_TYPE_WHACK, SWING_DEFAULT_DURATION);
        return;
    }
    if hand == 1 || hand == 3 {
        encode_swing_animation(out, entity_id, 1, SWING_TYPE_WHACK, SWING_DEFAULT_DURATION);
        return;
    }
    if hand == 2 {
        encode_animate_effect(out, entity_id, ANIMATE_ACTION_WAKE_UP);
        return;
    }
    if hand == 4 {
        encode_animate_effect(out, entity_id, ANIMATE_ACTION_CRITICAL_HIT);
        return;
    }
    if hand == 5 {
        encode_animate_effect(out, entity_id, ANIMATE_ACTION_MAGIC_CRITICAL_HIT);
    }
}

fn encode_block_destruction(out: u8[>..]&, breaker_id: i32, x: i32, y: i32, z: i32, stage: u8) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, breaker_id);
    binary::write_u64be(g_jp_ent_body, codec::pack_pos(x, y, z));
    g_jp_ent_body.push(stage);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_DESTRUCTION, g_jp_ent_body);
}

fn encode_block_event(out: u8[>..]&, x: i32, y: i32, z: i32, action_id: u8, action_param: u8, block_type_id: i32) {
    g_jp_ent_body.clear();
    binary::write_u64be(g_jp_ent_body, codec::pack_pos(x, y, z));
    g_jp_ent_body.push(action_id);
    g_jp_ent_body.push(action_param);
    codec::write_i32(g_jp_ent_body, block_type_id);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_EVENT, g_jp_ent_body);
}

fn encode_level_event(out: u8[>..]&, event: i32, x: i32, y: i32, z: i32, data: i32, global: bool) {
    g_jp_ent_body.clear();
    binary::write_i32be(g_jp_ent_body, event);
    binary::write_u64be(g_jp_ent_body, codec::pack_pos(x, y, z));
    binary::write_i32be(g_jp_ent_body, data);
    g_jp_ent_body.push(if global { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_LEVEL_EVENT, g_jp_ent_body);
}

fn sound_coord_to_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    let s = v * 8.0;
    if s >= 2147483647.0 { return 2147483647; }
    if s <= -2147483648.0 { return -2147483647 - 1; }
    return s as i32;
}

fn encode_sound(out: u8[>..]&, sound_name: const u8[:], source: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 0); // direct SoundEvent (not registry ID)
    codec::write_string(g_jp_ent_body, sound_name);
    g_jp_ent_body.push(0); // fixedRange = false
    codec::write_i32(g_jp_ent_body, jpen_clamp_sound_source(source));
    binary::write_i32be(g_jp_ent_body, sound_coord_to_i32(x));
    binary::write_i32be(g_jp_ent_body, sound_coord_to_i32(y));
    binary::write_i32be(g_jp_ent_body, sound_coord_to_i32(z));
    binary::write_f32be(g_jp_ent_body, jpen_nonneg_f32(volume, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_pos_f32(pitch, 1.0));
    binary::write_i64be(g_jp_ent_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, g_jp_ent_body);
}

fn encode_sound_entity(out: u8[>..]&, sound_name: const u8[:], source: i32, entity_id: i32, volume: f32, pitch: f32, seed: i64) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 0); // direct SoundEvent
    codec::write_string(g_jp_ent_body, sound_name);
    g_jp_ent_body.push(0); // fixedRange = false
    codec::write_i32(g_jp_ent_body, jpen_clamp_sound_source(source));
    codec::write_i32(g_jp_ent_body, entity_id);
    binary::write_f32be(g_jp_ent_body, jpen_nonneg_f32(volume, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_pos_f32(pitch, 1.0));
    binary::write_i64be(g_jp_ent_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND_ENTITY, g_jp_ent_body);
}

fn encode_update_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32, amplifier: i32, duration: i32, flags: u8) {
    if effect_id < 0 { return; }
    let safe_amp = if amplifier < 0 { 0 } else { amplifier };
    let safe_dur = if duration < -1 { 0 } else { duration };
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, effect_id);
    codec::write_i32(g_jp_ent_body, safe_amp);
    codec::write_i32(g_jp_ent_body, safe_dur);
    g_jp_ent_body.push(flags);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_MOB_EFFECT, g_jp_ent_body);
}

fn encode_remove_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32) {
    if effect_id < 0 { return; }
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, effect_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_MOB_EFFECT, g_jp_ent_body);
}

fn encode_entity_event(out: u8[>..]&, entity_id: i32, status: u8) {
    g_jp_ent_body.clear();
    binary::write_i32be(g_jp_ent_body, entity_id);
    g_jp_ent_body.push(status);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_EVENT, g_jp_ent_body);
}

fn lp_vec3_sanitize(v: f64) -> f64 {
    if v != v { return 0.0; }
    return max(-LP_VEC3_MAX, min(LP_VEC3_MAX, v));
}

fn lp_vec3_quantize(v: f64, scale: f64) -> u64 {
    if !is_finite(v) || !is_finite(scale) || scale <= 0.0 { return 16383; }
    let q = floor((v / scale * 0.5 + 0.5) * 32766.0 + 0.5);
    if !is_finite(q) || q <= 0.0 { return 0; }
    if q >= 32766.0 { return 32766; }
    return q as u64;
}

fn encode_set_entity_motion(out: u8[>..]&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    let x = lp_vec3_sanitize(vx);
    let y = lp_vec3_sanitize(vy);
    let z = lp_vec3_sanitize(vz);
    let ax = if x < 0.0 { -x } else { x };
    let ay = if y < 0.0 { -y } else { y };
    let az = if z < 0.0 { -z } else { z };
    var mx = ax;
    if ay > mx { mx = ay; }
    if az > mx { mx = az; }
    if mx < LP_VEC3_MIN {
        g_jp_ent_body.push(0);
    } else {
        let scale = ceil(mx) as i64;
        let sf = scale as f64;
        let qx = lp_vec3_quantize(x, sf);
        let qy = lp_vec3_quantize(y, sf);
        let qz = lp_vec3_quantize(z, sf);
        let low_scale: u64 = if scale <= 3 { scale as u64 } else { 0x04 | ((scale as u64) & 0x03) };
        let packed:    u64 = low_scale | (qx << 3) | (qy << 18) | (qz << 33);
        g_jp_ent_body.push((packed & 0xFF) as u8);
        g_jp_ent_body.push(((packed >> 8) & 0xFF) as u8);
        binary::write_u32be(g_jp_ent_body, ((packed >> 16) & 0xFFFFFFFF) as u32);
        if scale > 3 {
            codec::write_i32(g_jp_ent_body, (scale >> 2) as! i32);
        }
    }
    codec::frame_java_packet(out, CB_PLAY_SET_ENTITY_MOTION, g_jp_ent_body);
}

fn encode_waypoint_track(out: u8[>..]&, uuid: const u8[16], x: i32, y: i32, z: i32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 0); // TRACK
    g_jp_ent_body.push(1); // isUUID = true
    g_jp_ent_body.append(uuid);
    codec::write_string(g_jp_ent_body, "minecraft:default");
    g_jp_ent_body.push(0); // hasColor = false
    codec::write_i32(g_jp_ent_body, 1); // Type.VEC3I
    codec::write_i32(g_jp_ent_body, x);
    codec::write_i32(g_jp_ent_body, y);
    codec::write_i32(g_jp_ent_body, z);
    codec::frame_java_packet(out, CB_PLAY_WAYPOINT, g_jp_ent_body);
}

fn encode_waypoint_untrack(out: u8[>..]&, uuid: const u8[16]) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 1); // UNTRACK
    g_jp_ent_body.push(1); // isUUID = true
    g_jp_ent_body.append(uuid);
    codec::write_string(g_jp_ent_body, "minecraft:default");
    g_jp_ent_body.push(0); // hasColor = false
    codec::write_i32(g_jp_ent_body, 0); // Type.EMPTY
    codec::frame_java_packet(out, CB_PLAY_WAYPOINT, g_jp_ent_body);
}

// Clientbound Explode (Java 26.3 Protocol 777 ID 36):
// center (Vec3: 3x f64be), radius (f32be), blockCount (i32be / ByteBufCodecs.INT),
// playerKnockback (Optional<Vec3>), explosionParticle (ParticleOptions),
// explosionSound (Holder<SoundEvent>), blockParticles (WeightedList), playSound (bool).
fn encode_explode(out: u8[>..]&, x: f64, y: f64, z: f64, radius: f32) {
    g_jp_ent_body.clear();
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(x, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(y, 0.0));
    binary::write_f64be(g_jp_ent_body, jpen_finite_f64(z, 0.0));
    binary::write_f32be(g_jp_ent_body, jpen_nonneg_f32(radius, 0.0));
    binary::write_i32be(g_jp_ent_body, 0); // blockCount (ByteBufCodecs.INT: 4-byte big-endian int)
    g_jp_ent_body.push(0); // optional playerKnockback = false
    codec::write_i32(g_jp_ent_body, PARTICLE_TYPE_EXPLOSION_EMITTER);
    codec::write_i32(g_jp_ent_body, 0); // direct SoundEvent
    codec::write_string(g_jp_ent_body, "minecraft:entity.generic.explode");
    g_jp_ent_body.push(0); // fixedRange = false
    codec::write_i32(g_jp_ent_body, 0); // blockParticles count = 0
    g_jp_ent_body.push(1); // playSound = true (ByteBufCodecs.BOOL, Java 26.3)
    codec::frame_java_packet(out, CB_PLAY_EXPLODE, g_jp_ent_body);
}

// Clientbound SetPassengers (Java 26.3 Protocol 777 ID 109): passenger_id > 0 mounts, <= 0 dismounts.
fn encode_set_passengers(out: u8[>..]&, vehicle_id: i32, passenger_id: i32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, vehicle_id);
    if passenger_id > 0 {
        codec::write_i32(g_jp_ent_body, 1);
        codec::write_i32(g_jp_ent_body, passenger_id);
    } else {
        codec::write_i32(g_jp_ent_body, 0);
    }
    codec::frame_java_packet(out, CB_PLAY_SET_PASSENGERS, g_jp_ent_body);
}
