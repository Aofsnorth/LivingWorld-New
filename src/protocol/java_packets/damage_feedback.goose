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

// Java 26.3 oracle: field 10 is a list of particle options (serializer 17).
// Instant health uses entity_effect with the observed opaque ARGB color.
const META_INDEX_EFFECT_PARTICLES:   u8  = 10;
const META_TYPE_PARTICLE_LIST:       i32 = 17;
const INSTANT_HEALTH_PARTICLE_COLOR: u32 = 0xFFF82423;
const COMMAND_EFFECT_FLAGS:          u8  = 0x0E;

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
