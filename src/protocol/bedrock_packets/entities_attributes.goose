// Bedrock Edition Protocol 2225 actor attributes, events, mob effects, and animation codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

const ATTR_MAX_MOVEMENT:       f32 = 3.4028235e38;
const ATTR_MAX_XP_LEVEL:       f32 = 24791.0;
const ATTR_DEFAULT_MAX_HEALTH: f32 = 20.0;

// Hoisted non-aliasing module-level scratch buffer for leaf actor attribute/event/effect/animate encoders.
var g_battr_body: u8[>..] = [];

fn sanitize_attr_f32(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) { return fallback; }
    return v;
}

fn clamp_attr_f32(v: f32, min_val: f32, max_val: f32, fallback: f32) -> f32 {
    var clamped: f32 = if is_finite(v) { v } else { fallback };
    if clamped < min_val { clamped = min_val; }
    else if clamped > max_val { clamped = max_val; }
    return clamped;
}

fn sanitize_max_health(max_health: f32) -> f32 {
    if !is_finite(max_health) || max_health <= 0.0 { return ATTR_DEFAULT_MAX_HEALTH; }
    return max_health;
}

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
    let safe_min = sanitize_attr_f32(min_val, 0.0);
    var safe_max = sanitize_attr_f32(max_val, safe_min);
    if safe_max < safe_min { safe_max = safe_min; }
    let safe_cur = clamp_attr_f32(cur_val, safe_min, safe_max, safe_min);

    let safe_def_min = sanitize_attr_f32(default_min, safe_min);
    var safe_def_max = sanitize_attr_f32(default_max, safe_max);
    if safe_def_max < safe_def_min { safe_def_max = safe_def_min; }
    let safe_def = clamp_attr_f32(default_val, safe_def_min, safe_def_max, safe_def_min);

    binary::write_f32le(body, safe_min);
    binary::write_f32le(body, safe_max);
    binary::write_f32le(body, safe_cur);
    binary::write_f32le(body, safe_def_min);
    binary::write_f32le(body, safe_def_max);
    binary::write_f32le(body, safe_def);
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
    let safe_max_health = sanitize_max_health(max_health);
    let safe_health = clamp_attr_f32(health, 0.0, safe_max_health, 0.0);
    let safe_saturation = clamp_attr_f32(saturation, 0.0, 20.0, 0.0);
    g_battr_body.clear();
    codec::write_i64(g_battr_body, runtime_id as! i64);
    codec::write_u32(g_battr_body, 4); // 4 attributes: health, movement, hunger, saturation
    write_attr_entry(g_battr_body, 0.0, safe_max_health, safe_health, 0.0, safe_max_health, safe_max_health, "minecraft:health");
    write_attr_entry(g_battr_body, 0.0, ATTR_MAX_MOVEMENT, 0.1, 0.0, ATTR_MAX_MOVEMENT, 0.1, "minecraft:movement");
    write_attr_entry(g_battr_body, 0.0, 20.0, food, 0.0, 20.0, 20.0, "minecraft:player.hunger");
    write_attr_entry(g_battr_body, 0.0, 20.0, safe_saturation, 0.0, 20.0, 5.0, "minecraft:player.saturation");
    codec::write_i64(g_battr_body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, g_battr_body);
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
    let safe_max_health = sanitize_max_health(max_health);
    let safe_health = clamp_attr_f32(health, 0.0, safe_max_health, 0.0);
    let safe_saturation = clamp_attr_f32(saturation, 0.0, 20.0, 0.0);
    g_battr_body.clear();
    codec::write_i64(g_battr_body, runtime_id as! i64);
    codec::write_u32(g_battr_body, 3); // 3 attributes: health, hunger, saturation
    write_attr_entry(g_battr_body, 0.0, safe_max_health, safe_health, 0.0, safe_max_health, safe_max_health, "minecraft:health");
    write_attr_entry(g_battr_body, 0.0, 20.0, food, 0.0, 20.0, 20.0, "minecraft:player.hunger");
    write_attr_entry(g_battr_body, 0.0, 20.0, safe_saturation, 0.0, 20.0, 5.0, "minecraft:player.saturation");
    codec::write_i64(g_battr_body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, g_battr_body);
}

// Encode Bedrock UpdateAttributes (0x1D) for player XP level and experience bar progress.
fn encode_update_xp_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    level:      i32,
    progress:   f32,
    tick:       u64,
) {
    g_battr_body.clear();
    codec::write_i64(g_battr_body, runtime_id as! i64);
    codec::write_u32(g_battr_body, 2); // 2 attributes: player.level, player.experience

    var lvl_f: f32 = if level > 0 { level } else { 0.0 };
    if lvl_f > ATTR_MAX_XP_LEVEL { lvl_f = ATTR_MAX_XP_LEVEL; }
    let prog_f = clamp_attr_f32(progress, 0.0, 1.0, 0.0);

    write_attr_entry(g_battr_body, 0.0, ATTR_MAX_XP_LEVEL, lvl_f, 0.0, ATTR_MAX_XP_LEVEL, 0.0, "minecraft:player.level");
    write_attr_entry(g_battr_body, 0.0, 1.0, prog_f, 0.0, 1.0, 0.0, "minecraft:player.experience");
    codec::write_i64(g_battr_body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, g_battr_body);
}

// Encode Bedrock ActorEvent (0x1B) — event_type 2 = HURT (v1.26.66 ActorEventPacketPayload).
fn encode_actor_event(out: u8[>..]&, runtime_id: u64, event_type: u8, event_data: i32) {
    g_battr_body.clear();
    codec::write_i64(g_battr_body, runtime_id as! i64);
    g_battr_body.push(event_type);
    codec::write_zigzag32(g_battr_body, event_data);
    g_battr_body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_ACTOR_EVENT, g_battr_body);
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
    g_battr_body.clear();
    codec::write_i64(g_battr_body, runtime_id as! i64);
    g_battr_body.push(operation);
    codec::write_zigzag32(g_battr_body, effect_type);
    codec::write_zigzag32(g_battr_body, amplifier);
    g_battr_body.push(if particles { 1 } else { 0 });
    codec::write_zigzag32(g_battr_body, duration_sec);
    codec::write_i64(g_battr_body, tick as! i64);
    g_battr_body.push(0); // Ambient = false
    wrap_game_batch(out, PK_MOB_EFFECT, g_battr_body);
}

// Validate Protocol 2225 ActorSwingSource string (AnimatePacketPayload.json — Cereal string enum).
fn normalize_swing_source(swing_source: const u8[:]) -> const u8[:] {
    if swing_source == "build" || swing_source == "mine" || swing_source == "interact"
        || swing_source == "attack" || swing_source == "useitem"
        || swing_source == "throwitem" || swing_source == "dropitem"
        || swing_source == "event" || swing_source == "none" {
        return swing_source;
    }
    if swing_source == "use_item" { return "useitem"; }
    if swing_source == "throw_item" { return "throwitem"; }
    if swing_source == "drop_item" { return "dropitem"; }
    return "none";
}

// Protocol 2225 Animate (0x2C, AnimatePacketPayload.json / gophertunnel packet/animate.go):
//   ActionType(u8), EntityRuntimeID(VarUInt64), Data(f32le),
//   Optional[SwingSource(ActorSwingSource string)], Hand(non-optional HandSlot u8: 0=Mainhand, 1=Offhand).
fn encode_animate(out: u8[>..]&, action_type: u8, runtime_id: u64, swing_source: const u8[:]) {
    g_battr_body.clear();
    g_battr_body.push(action_type);
    codec::write_i64(g_battr_body, runtime_id as! i64);
    let anim_data: f32 = if action_type == 4 || action_type == 5 { 55.0 } else { 0.0 };
    binary::write_f32le(g_battr_body, anim_data);
    if swing_source.len > 0 {
        g_battr_body.push(1);
        codec::write_string(g_battr_body, normalize_swing_source(swing_source));
    } else {
        g_battr_body.push(0);
    }
    g_battr_body.push(0); // Hand = 0 (Mainhand, non-optional HandSlot u8 in Protocol 2225)
    wrap_game_batch(out, PK_ANIMATE, g_battr_body);
}

const ANIMATE_MAX_SWING_SOURCE_LEN: i32 = 64;

fn is_valid_animate_action(action: u8) -> bool {
    return action == 1 || action == 3 || action == 4 || action == 5 || action == 128 || action == 129;
}

// Decode Bedrock Animate (0x2C): validates ActionType, EntityRuntimeID(VarUInt64), and—when
// full Protocol 2225 fields follow—Data(f32le), Optional[SwingSource] (bounded <= 64B),
// non-optional HandSlot (0=Mainhand, 1=Offhand), and exact EOF. Returns (action_type, ok).
fn decode_animate_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 2 { return 0, false; }
    let action = payload[0];
    if !is_valid_animate_action(action) { return 0, false; }
    let _, n_rid, ok_rid = codec::read_i64(payload, 1);
    if !ok_rid { return 0, false; }
    var off: i64 = 1 + n_rid;
    if off == payload.len { return action, true; }

    // Full Protocol 2225 AnimatePacketPayload: Data(f32le), Optional[SwingSource], Hand(u8)
    let _, ok_data = binary::read_f32le(payload, off);
    if !ok_data { return 0, false; }
    off += 4;
    if off >= payload.len { return 0, false; }
    let has_swing = payload[off];
    if has_swing > 1 { return 0, false; }
    off++;
    if has_swing == 1 {
        let slen, n_sl, ok_sl = codec::read_i32(payload, off);
        if !ok_sl || slen < 0 || slen > ANIMATE_MAX_SWING_SOURCE_LEN { return 0, false; }
        let next_off = off + n_sl + slen;
        if next_off > payload.len { return 0, false; }
        off = next_off;
    }
    if off + 1 != payload.len { return 0, false; }
    if payload[off] > 1 { return 0, false; }
    return action, true;
}
