// Java damage feedback codecs. A damage event has optional direct/causing entities and source position.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.generated_damage_feedback;
import entity.sound;
import entity.player;

// Contact damage has neither an attacker nor a separate source position.
fn encode_contact_damage_event(out: u8[>..]&, entity_id: i32, damage_type: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, damage_type);
    codec::write_i32(body, 0);
    codec::write_i32(body, 0);
    body.push(0);
    codec::frame_java_packet(out, CB_PLAY_DAMAGE_EVENT, body);
}

// Entity-sourced damage event (e.g. PvP melee player_attack) with cause/direct entity IDs (+1 on wire).
fn encode_damage_event(
    out:              u8[>..]&,
    entity_id:        i32,
    damage_type:      i32,
    source_cause_id:  i32,
    source_direct_id: i32,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, damage_type);
    codec::write_i32(body, if source_cause_id > 0 { source_cause_id + 1 } else { 0 });
    codec::write_i32(body, if source_direct_id > 0 { source_direct_id + 1 } else { 0 });
    body.push(0);
    codec::frame_java_packet(out, CB_PLAY_DAMAGE_EVENT, body);
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for parameterless particle types
// (e.g. minecraft:sweep_attack, minecraft:damage_indicator).
fn encode_level_particles_simple(
    out:           u8[>..]&,
    particle_type: i32,
    x:             f64,
    y:             f64,
    z:             f64,
    ox:            f32,
    oy:            f32,
    oz:            f32,
    sx:            f32,
    sy:            f32,
    sz:            f32,
    count:         i32,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, particle_type);
    body.push(0); // override_limiter = false
    body.push(0); // always_show = false
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f32be(body, ox);
    binary::write_f32be(body, oy);
    binary::write_f32be(body, oz);
    binary::write_f32be(body, sx);
    binary::write_f32be(body, sy);
    binary::write_f32be(body, sz);
    codec::write_i32(body, count);
    body.push(0); // randomization_type = 0
    codec::frame_java_packet(out, CB_PLAY_LEVEL_PARTICLES, body);
}

// A positional hurt sound is sent to observers; the damaged Java client
// plays its own sound when handling the damage event.
fn encode_registered_player_sound(out: u8[>..]&, sound_id: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64) {
    var body: u8[>..] = [];
    codec::write_i32(body, sound_id + 1);
    codec::write_i32(body, sound::SOUND_CAT_PLAYER);
    binary::write_i32be(body, (x * 8.0) as i32);
    binary::write_i32be(body, (y * 8.0) as i32);
    binary::write_i32be(body, (z * 8.0) as i32);
    binary::write_f32be(body, volume);
    binary::write_f32be(body, pitch);
    binary::write_i64be(body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, body);
}

fn encode_living_health_metadata(out: u8[>..]&, entity_id: i32, health: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, health);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn encode_living_contact_metadata(out: u8[>..]&, entity_id: i32, flags: u8, health: f32,
    include_flags: bool, include_health: bool) {
    if !include_flags && !include_health { return; }
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    if include_flags {
        body.push(META_INDEX_FLAGS);
        codec::write_i32(body, META_TYPE_BYTE);
        body.push(flags);
    }
    if include_health {
        body.push(META_INDEX_HEALTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, health);
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Observed Java 26.3 entity event statuses for death and drowning feedback.
const ENTITY_EVENT_DEATH:            u8 = 3;
const ENTITY_EVENT_DEATH_POOF:       u8 = 60;
const ENTITY_EVENT_DROWNING_BUBBLES: u8 = 67;

fn encode_living_air_metadata(out: u8[>..]&, entity_id: i32, air: i16, health: f32, include_health: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_AIR_SUPPLY);
    codec::write_i32(body, META_TYPE_VARINT);
    codec::write_i32(body, air);
    if include_health {
        body.push(META_INDEX_HEALTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, health);
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Java 26.3 oracle: field 10 is a list of particle options (serializer 17).
// Instant health uses entity_effect with the observed opaque ARGB color.
const META_INDEX_EFFECT_PARTICLES:   u8  = 10;
const META_TYPE_PARTICLE_LIST:       i32 = 17;
const INSTANT_HEALTH_PARTICLE_COLOR: u32 = 0xFFF82423;
const ABSORPTION_PARTICLE_COLOR:     u32 = 0xFF2552A5;
const COMMAND_EFFECT_FLAGS:          u8  = 0x0E;
const ATTRIBUTE_MOD_OP_ADD_VALUE:    u8  = 0;

fn encode_absorption_metadata(out: u8[>..]&, entity_id: i32, absorption: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_ABSORPTION);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, absorption);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn encode_health_and_absorption_metadata(
    out:                u8[>..]&,
    entity_id:          i32,
    health:             f32,
    include_health:     bool,
    absorption:         f32,
    include_absorption: bool,
) {
    if !include_health && !include_absorption { return; }
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    if include_health {
        body.push(META_INDEX_HEALTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, health);
    }
    if include_absorption {
        body.push(META_INDEX_ABSORPTION);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, absorption);
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn encode_absorption_effect_metadata(
    out:                u8[>..]&,
    entity_id:          i32,
    include_particles:  bool,
    show_particles:     bool,
    include_absorption: bool,
    absorption:         f32,
) {
    if !include_particles && !include_absorption { return; }
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    if include_particles {
        body.push(META_INDEX_EFFECT_PARTICLES);
        codec::write_i32(body, META_TYPE_PARTICLE_LIST);
        codec::write_i32(body, if show_particles { 1 } else { 0 });
        if show_particles {
            codec::write_i32(body, PARTICLE_TYPE_ENTITY_EFFECT);
            binary::write_u32be(body, ABSORPTION_PARTICLE_COLOR);
        }
    }
    if include_absorption {
        body.push(META_INDEX_ABSORPTION);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, absorption);
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Java 26.3 ClientboundUpdateAttributes (packet 134):
// entityId(VarInt), count(VarInt=1), attributeId(VarInt=22 max_absorption),
// baseValue(f64=0.0), modifierCount(VarInt=0 or 1),
// [id(String="minecraft:effect.absorption"), amount(f64), operation(u8=0 ADD_VALUE)].
fn encode_update_max_absorption_attribute(out: u8[>..]&, entity_id: i32, modifier_amount: f64, has_modifier: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, 1);
    codec::write_i32(body, ATTRIBUTE_MAX_ABSORPTION);
    binary::write_f64be(body, 0.0);
    if has_modifier {
        codec::write_i32(body, 1);
        codec::write_string(body, "minecraft:effect.absorption");
        binary::write_f64be(body, modifier_amount);
        body.push(ATTRIBUTE_MOD_OP_ADD_VALUE);
    } else {
        codec::write_i32(body, 0);
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, body);
}

fn encode_command_health_metadata(out: u8[>..]&, entity_id: i32, health: f32, include_health: bool, particles: bool, include_particles: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    if include_health {
        body.push(META_INDEX_HEALTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, health);
    }
    if include_particles {
        body.push(META_INDEX_EFFECT_PARTICLES);
        codec::write_i32(body, META_TYPE_PARTICLE_LIST);
        codec::write_i32(body, if particles { 1 } else { 0 });
        if particles {
            codec::write_i32(body, PARTICLE_TYPE_ENTITY_EFFECT);
            binary::write_u32be(body, INSTANT_HEALTH_PARTICLE_COLOR);
        }
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn encode_player_flags_metadata(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(player_metadata_flags(p));
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}
