// Java Edition 26.3 (Protocol 777) entity motion, movement, combat/respawn, effects, sound, and world-event encoders.
namespace java_packets;

import binary;
import math;
import entity.player;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;
import protocol.java_packets.entity_meta;
import protocol.java_packets.entity_spawn;

var g_jp_ent_body: u8[>..] = [];

fn encode_hurt_animation(out: u8[>..]&, entity_id: i32, yaw: f32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    binary::write_f32be(g_jp_ent_body, yaw);
    codec::frame_java_packet(out, CB_PLAY_HURT_ANIM, g_jp_ent_body);
}

fn encode_rotate_head(out: u8[>..]&, entity_id: i32, head_yaw: f32) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    g_jp_ent_body.push(deg_to_angle(head_yaw));
    codec::frame_java_packet(out, CB_PLAY_ROTATE_HEAD, g_jp_ent_body);
}

fn encode_take_item_entity(out: u8[>..]&, item_entity_id: i32, collector_entity_id: i32, count: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, item_entity_id);
    codec::write_i32(body, collector_entity_id);
    codec::write_i32(body, count);
    codec::frame_java_packet(out, CB_PLAY_TAKE_ITEM_ENTITY, body);
}

// Exact Protocol 777 (26.3) ClientboundPlayerCombatKillPacket (ID 69 / 0x45).
fn encode_player_combat_kill(out: u8[>..]&, player_id: i32, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, player_id);
    body.push(nbt::TAG_STRING);
    binary::write_u16be(body, message.len as u16);
    body.append(message);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, body);
}

fn encode_player_combat_kill_translate(out: u8[>..]&, player_id: i32, key: const u8[:], arg_text: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, player_id);
    nbt::write_translate_component(body, key, arg_text);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, body);
}

struct RespawnInfo {
    hashed_seed:       i64,
    gamemode:          i32,
    previous_gamemode: i32    = -1,
    is_flat:           bool   = false,
    has_death_pos:     bool   = false,
    death_pos:         i32[3] = [0; 3],
    sea_level:         i32    = 63,
    data_kept:         u8     = 0,
}

// Protocol 777 respawn in the Java adapter's Overworld.
fn encode_respawn(out: u8[>..]&, info: RespawnInfo) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // dimension type ID 0 (overworld)
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, info.hashed_seed);
    codec::write_i32(body, info.gamemode);
    codec::write_i32(body, info.previous_gamemode + 1); // 0 = absent
    body.push(0); // is_debug
    body.push(if info.is_flat { 1 } else { 0 });
    body.push(if info.has_death_pos { 1 } else { 0 });
    if info.has_death_pos {
        codec::write_string(body, "minecraft:overworld");
        binary::write_u64be(body, codec::pack_pos(info.death_pos[0], info.death_pos[1], info.death_pos[2]));
    }
    codec::write_i32(body, 0); // portal cooldown
    codec::write_i32(body, info.sea_level);
    body.push(info.data_kept);
    codec::frame_java_packet(out, CB_PLAY_RESPAWN, body);
}

// Smooth interpolated position+rotation sync (Java 26.3 ClientboundEntityPositionSyncPacket, ID 35).
// Uses PositionPath.Linear (type 0) so the client runs smooth 3-tick interpolation and walking animations.
fn encode_entity_position_sync(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, on_ground: bool) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, entity_id);
    codec::write_i32(g_jp_ent_body, 0); // PositionPath.Type.LINEAR
    binary::write_f64be(g_jp_ent_body, x);
    binary::write_f64be(g_jp_ent_body, y);
    binary::write_f64be(g_jp_ent_body, z);
    binary::write_f32be(g_jp_ent_body, yaw);
    binary::write_f32be(g_jp_ent_body, pitch);
    g_jp_ent_body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, g_jp_ent_body);
}

// The respawn tracker uses the sampled path variant with one point over two ticks.
fn encode_respawn_position_sync(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    codec::write_i32(body, 1); // sampled position path
    codec::write_i32(body, 1); // one position
    binary::write_f64be(body, p.x);
    binary::write_f64be(body, p.y);
    binary::write_f64be(body, p.z);
    codec::write_i32(body, 2); // interpolation ticks
    binary::write_f32be(body, p.yaw);
    binary::write_f32be(body, p.pitch);
    body.push(if p.on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, body);
}

// The first post-respawn position delta establishes the tracked ground state
// (Java 26.3 ClientboundMoveEntityPacket.Pos, ID 54: entityId, packedProperties, VecDelta).
fn encode_spawn_position_delta(out: u8[>..]&, entity_id: i32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, if on_ground { 1 } else { 0 }); // packProperties(onGround, stepCount=0)
    for _ in 3 { binary::write_i16be(body, 0); }
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_POS, body);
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
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    binary::write_i32be(body, 0); // relative flags
    body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_TELEPORT, body);
}

fn encode_remove_entity(out: u8[>..]&, entity_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_i32(body, entity_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_ENTITIES, body);
}

// Java 26.3 (Protocol 777) ClientboundGameAnimate (packet 2):
//   entityId(VarInt), action(UnsignedByte: 2=leave_bed, 4=crit, 5=magic_crit).
fn encode_animate_effect(out: u8[>..]&, entity_id: i32, action: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(action);
    codec::frame_java_packet(out, CB_PLAY_ANIMATE, body);
}

// Java 26.3 (Protocol 777) ClientboundGameSwingAnimation (packet 123):
//   entityId(VarInt), hand(VarInt: 0=MAIN_HAND, 1=OFF_HAND),
//   SwingAnimation{type(VarInt: 1=WHACK), duration(VarInt: 6=DEFAULT)}.
// Non-hand action IDs (e.g. 4=crit particles) route to ClientboundGameAnimate (packet 2).
fn encode_entity_animation(out: u8[>..]&, entity_id: i32, hand: u8) {
    if hand > 1 {
        encode_animate_effect(out, entity_id, hand);
        return;
    }
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, hand);
    codec::write_i32(body, SWING_TYPE_WHACK);
    codec::write_i32(body, SWING_DEFAULT_DURATION);
    codec::frame_java_packet(out, CB_PLAY_SWING_ANIMATION, body);
}

fn encode_block_destruction(out: u8[>..]&, breaker_id: i32, x: i32, y: i32, z: i32, stage: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, breaker_id);
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    body.push(stage);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_DESTRUCTION, body);
}

fn encode_block_event(out: u8[>..]&, x: i32, y: i32, z: i32, action_id: u8, action_param: u8, block_type_id: i32) {
    var body: u8[>..] = [];
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    body.push(action_id);
    body.push(action_param);
    codec::write_i32(body, block_type_id);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_EVENT, body);
}

fn encode_level_event(out: u8[>..]&, event: i32, x: i32, y: i32, z: i32, data: i32, global: bool) {
    var body: u8[>..] = [];
    binary::write_i32be(body, event);
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    binary::write_i32be(body, data);
    body.push(if global { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_LEVEL_EVENT, body);
}

fn encode_sound(out: u8[>..]&, sound_name: const u8[:], source: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 0); // direct SoundEvent (not registry ID)
    codec::write_string(g_jp_ent_body, sound_name);
    g_jp_ent_body.push(0); // fixedRange = false
    codec::write_i32(g_jp_ent_body, source);
    binary::write_i32be(g_jp_ent_body, (x * 8.0) as i32);
    binary::write_i32be(g_jp_ent_body, (y * 8.0) as i32);
    binary::write_i32be(g_jp_ent_body, (z * 8.0) as i32);
    binary::write_f32be(g_jp_ent_body, volume);
    binary::write_f32be(g_jp_ent_body, pitch);
    binary::write_i64be(g_jp_ent_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, g_jp_ent_body);
}

fn encode_sound_entity(out: u8[>..]&, sound_name: const u8[:], source: i32, entity_id: i32, volume: f32, pitch: f32, seed: i64) {
    g_jp_ent_body.clear();
    codec::write_i32(g_jp_ent_body, 0); // direct SoundEvent
    codec::write_string(g_jp_ent_body, sound_name);
    g_jp_ent_body.push(0); // fixedRange = false
    codec::write_i32(g_jp_ent_body, source);
    codec::write_i32(g_jp_ent_body, entity_id);
    binary::write_f32be(g_jp_ent_body, volume);
    binary::write_f32be(g_jp_ent_body, pitch);
    binary::write_i64be(g_jp_ent_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND_ENTITY, g_jp_ent_body);
}

fn encode_update_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32, amplifier: i32, duration: i32, flags: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, effect_id);
    codec::write_i32(body, amplifier);
    codec::write_i32(body, duration);
    body.push(flags);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_MOB_EFFECT, body);
}

fn encode_remove_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, effect_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_MOB_EFFECT, body);
}

fn encode_entity_event(out: u8[>..]&, entity_id: i32, status: u8) {
    var body: u8[>..] = [];
    binary::write_i32be(body, entity_id);
    body.push(status);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_EVENT, body);
}

fn lp_vec3_sanitize(v: f64) -> f64 {
    if v != v { return 0.0; }
    return max(-LP_VEC3_MAX, min(LP_VEC3_MAX, v));
}

fn lp_vec3_quantize(v: f64, scale: f64) -> u64 {
    return floor((v / scale * 0.5 + 0.5) * 32766.0 + 0.5) as u64;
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
    var body: u8[>..] = [];
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f32be(body, radius);
    binary::write_i32be(body, 0); // blockCount (ByteBufCodecs.INT: 4-byte big-endian int)
    body.push(0); // optional playerKnockback = false
    codec::write_i32(body, PARTICLE_TYPE_EXPLOSION_EMITTER);
    codec::write_i32(body, 0); // direct SoundEvent
    codec::write_string(body, "minecraft:entity.generic.explode");
    body.push(0); // fixedRange = false
    codec::write_i32(body, 0); // blockParticles count = 0
    body.push(1); // playSound = true (ByteBufCodecs.BOOL, Java 26.3)
    codec::frame_java_packet(out, CB_PLAY_EXPLODE, body);
}

// Clientbound SetPassengers (Java 26.3 Protocol 777 ID 109): passenger_id > 0 mounts, <= 0 dismounts.
fn encode_set_passengers(out: u8[>..]&, vehicle_id: i32, passenger_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, vehicle_id);
    if passenger_id > 0 {
        codec::write_i32(body, 1);
        codec::write_i32(body, passenger_id);
    } else {
        codec::write_i32(body, 0);
    }
    codec::frame_java_packet(out, CB_PLAY_SET_PASSENGERS, body);
}
