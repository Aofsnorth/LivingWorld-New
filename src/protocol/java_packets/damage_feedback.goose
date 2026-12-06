// Java damage feedback codecs. A damage event has optional direct/causing entities and source position.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.entity_meta;
import protocol.java_packets.generated_damage_feedback;
import entity.sound;
import entity.player;

// Module-level reusable scratch buffer for Java damage/feedback packet body encoding.
var g_jp_dmg_body: u8[>..] = [];

const DMG_I32_MIN:     i32 = -2147483647 - 1;
const DMG_I32_MAX:     i32 = 2147483647;
const DMG_I32_MIN_F64: f64 = -2147483648.0;
const DMG_I32_MAX_F64: f64 = 2147483647.0;

// Saturating Java-parity f64 -> i32 conversion (guards NaN, +/-Inf, and out-of-range casts).
fn clamp_f64_to_i32(v: f64) -> i32 {
    if !is_finite(v) {
        if v > 0.0 { return DMG_I32_MAX; }
        if v < 0.0 { return DMG_I32_MIN; }
        return 0;
    }
    if v >= DMG_I32_MAX_F64 { return DMG_I32_MAX; }
    if v <= DMG_I32_MIN_F64 { return DMG_I32_MIN; }
    return v as i32;
}

// Contact damage has neither an attacker nor a separate source position.
fn encode_contact_damage_event(out: u8[>..]&, entity_id: i32, damage_type: i32) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    codec::write_i32(g_jp_dmg_body, damage_type);
    codec::write_i32(g_jp_dmg_body, 0);
    codec::write_i32(g_jp_dmg_body, 0);
    g_jp_dmg_body.push(0);
    codec::frame_java_packet(out, CB_PLAY_DAMAGE_EVENT, g_jp_dmg_body);
}

// Entity-sourced damage event (e.g. PvP melee player_attack) with cause/direct entity IDs (+1 on wire).
fn encode_damage_event(
    out:              u8[>..]&,
    entity_id:        i32,
    damage_type:      i32,
    source_cause_id:  i32,
    source_direct_id: i32,
) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    codec::write_i32(g_jp_dmg_body, damage_type);
    codec::write_i32(g_jp_dmg_body, if source_cause_id > 0 && source_cause_id < DMG_I32_MAX { source_cause_id + 1 } else { 0 });
    codec::write_i32(g_jp_dmg_body, if source_direct_id > 0 && source_direct_id < DMG_I32_MAX { source_direct_id + 1 } else { 0 });
    g_jp_dmg_body.push(0);
    codec::frame_java_packet(out, CB_PLAY_DAMAGE_EVENT, g_jp_dmg_body);
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) with override_limiter / always_show
// and default option payloads for parameterized particle types.
fn encode_level_particles_with_override(
    out:              u8[>..]&,
    particle_type:    i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    sx:               f32,
    sy:               f32,
    sz:               f32,
    count:            i32,
) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, particle_type);
    match sound::particle_payload_kind(particle_type) {
        BlockState => {
            codec::write_i32(g_jp_dmg_body, 1);
        },
        Dust => {
            binary::write_i32be(g_jp_dmg_body, 16711680);
            binary::write_f32be(g_jp_dmg_body, 1.0);
        },
        DustColorTransition => {
            binary::write_i32be(g_jp_dmg_body, 16711680);
            binary::write_i32be(g_jp_dmg_body, 255);
            binary::write_f32be(g_jp_dmg_body, 1.0);
        },
        EntityEffect => {
            binary::write_u32be(g_jp_dmg_body, 0xFFFFFFFF);
        },
        ItemStack => {
            codec::write_i32(g_jp_dmg_body, 1);
            codec::write_i32(g_jp_dmg_body, 1);
            codec::write_i32(g_jp_dmg_body, 0);
            codec::write_i32(g_jp_dmg_body, 0);
        },
        SculkCharge => {
            binary::write_f32be(g_jp_dmg_body, 0.0);
        },
        Shriek => {
            codec::write_i32(g_jp_dmg_body, 0);
        },
        Vibration => {
            codec::write_i32(g_jp_dmg_body, 0);
            binary::write_u64be(g_jp_dmg_body, codec::pack_pos(clamp_f64_to_i32(x), clamp_f64_to_i32(y), clamp_f64_to_i32(z)));
            codec::write_i32(g_jp_dmg_body, 1);
        },
        Trail => {
            binary::write_f64be(g_jp_dmg_body, x);
            binary::write_f64be(g_jp_dmg_body, y);
            binary::write_f64be(g_jp_dmg_body, z);
            binary::write_i32be(g_jp_dmg_body, 16777215);
            codec::write_i32(g_jp_dmg_body, 1);
        },
        Geyser => {
            binary::write_i32be(g_jp_dmg_body, 1);
        },
        GeyserBase => {
            binary::write_i32be(g_jp_dmg_body, 1);
            binary::write_f32be(g_jp_dmg_body, 1.0);
        },
        None => {},
    }
    g_jp_dmg_body.push(if override_limiter { 1 } else { 0 });
    g_jp_dmg_body.push(if always_show { 1 } else { 0 });
    binary::write_f64be(g_jp_dmg_body, x);
    binary::write_f64be(g_jp_dmg_body, y);
    binary::write_f64be(g_jp_dmg_body, z);
    binary::write_f32be(g_jp_dmg_body, ox);
    binary::write_f32be(g_jp_dmg_body, oy);
    binary::write_f32be(g_jp_dmg_body, oz);
    binary::write_f32be(g_jp_dmg_body, sx);
    binary::write_f32be(g_jp_dmg_body, sy);
    binary::write_f32be(g_jp_dmg_body, sz);
    codec::write_i32(g_jp_dmg_body, count);
    g_jp_dmg_body.push(0); // randomization_type = 0
    codec::frame_java_packet(out, CB_PLAY_LEVEL_PARTICLES, g_jp_dmg_body);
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
    encode_level_particles_with_override(out, particle_type, false, false, x, y, z, ox, oy, oz, sx, sy, sz, count);
}

// Java 26.3 ClientboundSoundPacket with a direct SoundEvent holder (holder == 0),
// matching Vanilla /playsound wire layout.
fn encode_direct_sound(
    out:        u8[>..]&,
    sound_name: const u8[:],
    category:   i32,
    x:          f64,
    y:          f64,
    z:          f64,
    volume:     f32,
    pitch:      f32,
    seed:       i64,
) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, 0); // direct holder
    codec::write_string(g_jp_dmg_body, sound_name);
    g_jp_dmg_body.push(0); // has_fixed_range = false
    codec::write_i32(g_jp_dmg_body, category);
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(x * 8.0));
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(y * 8.0));
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(z * 8.0));
    binary::write_f32be(g_jp_dmg_body, volume);
    binary::write_f32be(g_jp_dmg_body, pitch);
    binary::write_i64be(g_jp_dmg_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, g_jp_dmg_body);
}

// A positional hurt sound is sent to observers; the damaged Java client
// plays its own sound when handling the damage event.
fn encode_registered_player_sound(out: u8[>..]&, sound_id: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64) {
    if sound_id < 0 || sound_id >= DMG_I32_MAX { return; }
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, sound_id + 1);
    codec::write_i32(g_jp_dmg_body, sound::SOUND_CAT_PLAYER);
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(x * 8.0));
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(y * 8.0));
    binary::write_i32be(g_jp_dmg_body, clamp_f64_to_i32(z * 8.0));
    binary::write_f32be(g_jp_dmg_body, volume);
    binary::write_f32be(g_jp_dmg_body, pitch);
    binary::write_i64be(g_jp_dmg_body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, g_jp_dmg_body);
}

fn encode_living_health_metadata(out: u8[>..]&, entity_id: i32, health: f32) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    g_jp_dmg_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_dmg_body, health);
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}

fn encode_living_contact_metadata(out: u8[>..]&, entity_id: i32, flags: u8, health: f32,
    include_flags: bool, include_health: bool) {
    if !include_flags && !include_health { return; }
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    if include_flags {
        g_jp_dmg_body.push(META_INDEX_FLAGS);
        codec::write_i32(g_jp_dmg_body, META_TYPE_BYTE);
        g_jp_dmg_body.push(flags);
    }
    if include_health {
        g_jp_dmg_body.push(META_INDEX_HEALTH);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, health);
    }
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}

fn encode_living_air_metadata(out: u8[>..]&, entity_id: i32, air: i16, health: f32, include_health: bool) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    g_jp_dmg_body.push(META_INDEX_AIR_SUPPLY);
    codec::write_i32(g_jp_dmg_body, META_TYPE_VARINT);
    codec::write_i32(g_jp_dmg_body, air);
    if include_health {
        g_jp_dmg_body.push(META_INDEX_HEALTH);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, health);
    }
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}

fn encode_absorption_metadata(out: u8[>..]&, entity_id: i32, absorption: f32) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    g_jp_dmg_body.push(META_INDEX_ABSORPTION);
    codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_dmg_body, absorption);
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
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
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    if include_health {
        g_jp_dmg_body.push(META_INDEX_HEALTH);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, health);
    }
    if include_absorption {
        g_jp_dmg_body.push(META_INDEX_ABSORPTION);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, absorption);
    }
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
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
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    if include_particles {
        g_jp_dmg_body.push(META_INDEX_EFFECT_PARTICLES);
        codec::write_i32(g_jp_dmg_body, META_TYPE_PARTICLE_LIST);
        codec::write_i32(g_jp_dmg_body, if show_particles { 1 } else { 0 });
        if show_particles {
            codec::write_i32(g_jp_dmg_body, PARTICLE_TYPE_ENTITY_EFFECT);
            binary::write_u32be(g_jp_dmg_body, ABSORPTION_PARTICLE_COLOR);
        }
    }
    if include_absorption {
        g_jp_dmg_body.push(META_INDEX_ABSORPTION);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, absorption);
    }
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}

// Java 26.3 ClientboundUpdateAttributes (packet 134):
// entityId(VarInt), count(VarInt=1), attributeId(VarInt=22 max_absorption),
// baseValue(f64=0.0), modifierCount(VarInt=0 or 1),
// [id(String="minecraft:effect.absorption"), amount(f64), operation(u8=0 ADD_VALUE)].
fn encode_update_max_absorption_attribute(out: u8[>..]&, entity_id: i32, modifier_amount: f64, has_modifier: bool) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    codec::write_i32(g_jp_dmg_body, 1);
    codec::write_i32(g_jp_dmg_body, ATTRIBUTE_MAX_ABSORPTION);
    binary::write_f64be(g_jp_dmg_body, 0.0);
    if has_modifier {
        codec::write_i32(g_jp_dmg_body, 1);
        codec::write_string(g_jp_dmg_body, "minecraft:effect.absorption");
        binary::write_f64be(g_jp_dmg_body, modifier_amount);
        g_jp_dmg_body.push(ATTRIBUTE_MOD_OP_ADD_VALUE);
    } else {
        codec::write_i32(g_jp_dmg_body, 0);
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, g_jp_dmg_body);
}

fn encode_command_health_metadata(out: u8[>..]&, entity_id: i32, health: f32, include_health: bool, particles: bool, include_particles: bool) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    if include_health {
        g_jp_dmg_body.push(META_INDEX_HEALTH);
        codec::write_i32(g_jp_dmg_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_dmg_body, health);
    }
    if include_particles {
        g_jp_dmg_body.push(META_INDEX_EFFECT_PARTICLES);
        codec::write_i32(g_jp_dmg_body, META_TYPE_PARTICLE_LIST);
        codec::write_i32(g_jp_dmg_body, if particles { 1 } else { 0 });
        if particles {
            codec::write_i32(g_jp_dmg_body, PARTICLE_TYPE_ENTITY_EFFECT);
            binary::write_u32be(g_jp_dmg_body, INSTANT_HEALTH_PARTICLE_COLOR);
        }
    }
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}

fn encode_player_flags_metadata(out: u8[>..]&, p: player::Player&) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, p.entity_id);
    g_jp_dmg_body.push(META_INDEX_FLAGS);
    codec::write_i32(g_jp_dmg_body, META_TYPE_BYTE);
    g_jp_dmg_body.push(player_metadata_flags(p));
    g_jp_dmg_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_dmg_body);
}
