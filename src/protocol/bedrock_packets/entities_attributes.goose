// Bedrock Edition Protocol 2225 actor attributes, events, mob effects, and animation codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

const ATTR_MAX_MOVEMENT: f32 = 3.4028235e38;
const ATTR_MAX_XP_LEVEL: f32 = 24791.0;

fn write_attr_entry(
    body:        u8[>..]&,
    min_val:     f32,
    max_val:     f32,
    cur_val:     f32,
    default_min: f32,
    default_max: f32,
    default_val: f32,
    name:        const u8[:],
) {
    binary::write_f32le(body, min_val);
    binary::write_f32le(body, max_val);
    binary::write_f32le(body, cur_val);
    binary::write_f32le(body, default_min);
    binary::write_f32le(body, default_max);
    binary::write_f32le(body, default_val);
    codec::write_string(body, name);
    codec::write_u32(body, 0);
}

fn encode_update_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    health:     f32,
    max_health: f32,
    food:       i32,
    saturation: f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 4); // 4 attributes: health, movement, hunger, saturation
    write_attr_entry(body, 0.0, max_health, health, 0.0, max_health, max_health, "minecraft:health");
    write_attr_entry(body, 0.0, ATTR_MAX_MOVEMENT, 0.1, 0.0, ATTR_MAX_MOVEMENT, 0.1, "minecraft:movement");
    write_attr_entry(body, 0.0, 20.0, food, 0.0, 20.0, 20.0, "minecraft:player.hunger");
    write_attr_entry(body, 0.0, 20.0, saturation, 0.0, 20.0, 5.0, "minecraft:player.saturation");
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Encode Bedrock UpdateAttributes (0x1D) for routine vitals changes (health, hunger, saturation)
// without resetting minecraft:movement (which strips client-side sprint speed/FOV/view-bobbing).
fn encode_update_vitals_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    health:     f32,
    max_health: f32,
    food:       i32,
    saturation: f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 3); // 3 attributes: health, hunger, saturation
    write_attr_entry(body, 0.0, max_health, health, 0.0, max_health, max_health, "minecraft:health");
    write_attr_entry(body, 0.0, 20.0, food, 0.0, 20.0, 20.0, "minecraft:player.hunger");
    write_attr_entry(body, 0.0, 20.0, saturation, 0.0, 20.0, 5.0, "minecraft:player.saturation");
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Encode Bedrock UpdateAttributes (0x1D) for player XP level and experience bar progress.
fn encode_update_xp_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    level:      i32,
    progress:   f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 2); // 2 attributes: player.level, player.experience

    let lvl_f: f32 = if level > 0 { level } else { 0.0 };
    var prog_f = progress;
    if prog_f < 0.0 { prog_f = 0.0; }
    else if prog_f > 1.0 { prog_f = 1.0; }

    write_attr_entry(body, 0.0, ATTR_MAX_XP_LEVEL, lvl_f, 0.0, ATTR_MAX_XP_LEVEL, 0.0, "minecraft:player.level");
    write_attr_entry(body, 0.0, 1.0, prog_f, 0.0, 1.0, 0.0, "minecraft:player.experience");
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Encode Bedrock ActorEvent (0x1B) — event_type 2 = HURT (v1.26.66 ActorEventPacketPayload).
fn encode_actor_event(out: u8[>..]&, runtime_id: u64, event_type: u8, event_data: i32) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(event_type);
    codec::write_zigzag32(body, event_data);
    body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_ACTOR_EVENT, body);
}

// Protocol 2225 MobEffect (0x1C):
//   EntityRuntimeID(VarUInt64), Operation(u8: 1=Add, 2=Modify, 3=Remove),
//   EffectType(VarInt32), Amplifier(VarInt32), Particles(bool), Duration(VarInt32),
//   Tick(VarUInt64), Ambient(bool).
fn encode_mob_effect(
    out:          u8[>..]&,
    runtime_id:   u64,
    operation:    u8,
    effect_type:  i32,
    amplifier:    i32,
    particles:    bool,
    duration_sec: i32,
    tick:         u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(operation);
    codec::write_zigzag32(body, effect_type);
    codec::write_zigzag32(body, amplifier);
    body.push(if particles { 1 } else { 0 });
    codec::write_zigzag32(body, duration_sec);
    codec::write_i64(body, tick as! i64);
    body.push(0); // Ambient = false
    wrap_game_batch(out, PK_MOB_EFFECT, body);
}

// Map swing source name to Protocol 2225 ActorSwingSource enum uint8 (ActorSwingSource.json).
fn swing_source_to_enum(swing_source: const u8[:]) -> u8, bool {
    if swing_source.len == 0 { return 0, false; }
    if swing_source == "build" { return 1, true; }
    if swing_source == "mine" { return 2, true; }
    if swing_source == "interact" { return 3, true; }
    if swing_source == "attack" { return 4, true; }
    if swing_source == "use_item" { return 5, true; }
    if swing_source == "throw_item" { return 6, true; }
    if swing_source == "drop_item" { return 7, true; }
    if swing_source == "event" { return 8, true; }
    return 0, true;
}

// Protocol 2225 Animate (0x2C, AnimatePacketPayload.json):
//   ActionType(u8), EntityRuntimeID(VarUInt64), Data(f32le),
//   Optional[SwingSource(ActorSwingSource u8)], Optional[Hand(HandSlot u8)].
fn encode_animate(out: u8[>..]&, action_type: u8, runtime_id: u64, swing_source: const u8[:]) {
    var body: u8[>..] = [];
    body.push(action_type);
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, 0.0);
    let src_enum, has_src = swing_source_to_enum(swing_source);
    if has_src {
        body.push(1);
        body.push(src_enum);
    } else {
        body.push(0);
    }
    body.push(1); // Optional[Hand] = present
    body.push(0); // Hand = 0 (Mainhand, Protocol 2225)
    wrap_game_batch(out, PK_ANIMATE, body);
}

// Decode Bedrock Animate (0x2C): returns (action_type, ok).
fn decode_animate_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 2 { return 0, false; }
    return payload[0], true;
}
