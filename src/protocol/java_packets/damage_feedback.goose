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

// Java 26.3 (Protocol 777) ClientboundLevelParticlesPacket$RandomizationType IDs
const PARTICLE_RANDOM_DEFAULT:                i32 = 0;
const PARTICLE_RANDOM_ALTERNATIVE:            i32 = 1;
const PARTICLE_RANDOM_ALTERNATIVE_WITH_SPEED: i32 = 2;

// Contact damage has neither an attacker nor a separate source position.
fn encode_contact_damage_event(out: u8[>..]&, entity_id: i32, damage_type: i32) {
    encode_damage_event_with_pos(out, entity_id, damage_type, 0, 0, false, 0.0, 0.0, 0.0);
}

// Java 26.3 (Protocol 777) ClientboundDamageEventPacket (CB 25 / 0x19):
// entityId(VarInt), sourceType(VarInt 0-based DamageType registry ID),
// sourceCauseId(VarInt id+1, 0=absent), sourceDirectId(VarInt id+1, 0=absent),
// sourcePosition(Optional<Vec3>: bool + 3x f64be).
fn encode_damage_event_with_pos(
    out:              u8[>..]&,
    entity_id:        i32,
    damage_type:      i32,
    source_cause_id:  i32,
    source_direct_id: i32,
    has_pos:          bool,
    sx:               f64,
    sy:               f64,
    sz:               f64,
) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, entity_id);
    codec::write_i32(g_jp_dmg_body, damage_type);
    codec::write_i32(g_jp_dmg_body, if source_cause_id > 0 && source_cause_id < DMG_I32_MAX { source_cause_id + 1 } else { 0 });
    codec::write_i32(g_jp_dmg_body, if source_direct_id > 0 && source_direct_id < DMG_I32_MAX { source_direct_id + 1 } else { 0 });
    if has_pos {
        g_jp_dmg_body.push(1);
        binary::write_f64be(g_jp_dmg_body, sx);
        binary::write_f64be(g_jp_dmg_body, sy);
        binary::write_f64be(g_jp_dmg_body, sz);
    } else {
        g_jp_dmg_body.push(0);
    }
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
    encode_damage_event_with_pos(out, entity_id, damage_type, source_cause_id, source_direct_id, false, 0.0, 0.0, 0.0);
}

// Shared tail writer for Java 26.3 ClientboundLevelParticlesPacket (CB 48 / 0x30)
// after the ParticleOptions payload has been written into g_jp_dmg_body.
fn finish_level_particles(
    out:                u8[>..]&,
    override_limiter:   bool,
    always_show:        bool,
    x:                  f64,
    y:                  f64,
    z:                  f64,
    ox:                 f32,
    oy:                 f32,
    oz:                 f32,
    sx:                 f32,
    sy:                 f32,
    sz:                 f32,
    count:              i32,
    randomization_type: i32,
) {
    let rand_id = if randomization_type >= PARTICLE_RANDOM_DEFAULT && randomization_type <= PARTICLE_RANDOM_ALTERNATIVE_WITH_SPEED {
        randomization_type
    } else {
        PARTICLE_RANDOM_DEFAULT
    };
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
    codec::write_i32(g_jp_dmg_body, rand_id);
    codec::frame_java_packet(out, CB_PLAY_LEVEL_PARTICLES, g_jp_dmg_body);
}

// Vanilla Java 26.3 ScalableParticleOptionsBase scale bounds (Dust, DustColorTransition).
const PARTICLE_SCALE_MIN: f32 = 0.01;
const PARTICLE_SCALE_MAX: f32 = 4.0;
// Java 26.3 minecraft:position_source_type registry IDs (registries.json).
const PARTICLE_POS_SOURCE_BLOCK:  i32 = 0;
const PARTICLE_POS_SOURCE_ENTITY: i32 = 1;

// Custom payload options for all 22 parameterized Java 26.3 (Protocol 777) ParticleType codecs.
// Defaults preserve encode_level_particles_full wire output byte-for-byte, except
// PARTICLE_DRAGON_BREATH (PowerParticleOption) which defaults to power=1.0 per Vanilla 26.3.
// For Vibration (block source) and Trail, when has_target is false and target_x/y/z are all 0.0,
// the target position defaults to the packet's (x, y, z); set has_target = true to target (0, 0, 0).
struct ParticleOptions {
    block_state_id:       i32  = 1,
    color_rgb:            i32  = 16711680,
    to_color_rgb:         i32  = 255,
    color_argb:           u32  = 0xFFFFFFFF,
    trail_color_rgb:      i32  = 16777215,
    scale:                f32  = 1.0,
    item_id:              i32  = 1,
    item_count:           i32  = 1,
    roll:                 f32  = 0.0,
    power:                f32  = 1.0,
    delay_ticks:          i32  = 0,
    position_source_type: i32  = PARTICLE_POS_SOURCE_BLOCK,
    has_target:           bool = false,
    target_x:             f64  = 0.0,
    target_y:             f64  = 0.0,
    target_z:             f64  = 0.0,
    entity_id:            i32  = 0,
    entity_eye_height:    f32  = 0.0,
    arrival_ticks:        i32  = 1,
    duration_ticks:       i32  = 1,
    water_blocks:         i32  = 1,
    burst_impulse_base:   f32  = 1.0,
}

fn default_particle_options() -> ParticleOptions {
    return ParticleOptions {};
}

fn sanitize_particle_f64(v: f64, fallback: f64) -> f64 {
    if is_finite(v) { return v; }
    if is_finite(fallback) { return fallback; }
    return 0.0;
}

// Clamps Dust / DustColorTransition scale to Vanilla [0.01f, 4.0f]; non-finite falls back to 1.0f.
fn clamp_particle_scale(scale: f32) -> f32 {
    let s = sanitize_finite_f32(scale, 1.0);
    if s < PARTICLE_SCALE_MIN { return PARTICLE_SCALE_MIN; }
    if s > PARTICLE_SCALE_MAX { return PARTICLE_SCALE_MAX; }
    return s;
}

fn resolve_particle_target(opts: ParticleOptions, x: f64, y: f64, z: f64) -> f64, f64, f64 {
    let use_target = opts.has_target || opts.target_x != 0.0 || opts.target_y != 0.0 || opts.target_z != 0.0;
    if use_target {
        let tx = sanitize_particle_f64(opts.target_x, x);
        let ty = sanitize_particle_f64(opts.target_y, y);
        let tz = sanitize_particle_f64(opts.target_z, z);
        return tx, ty, tz;
    }
    return sanitize_particle_f64(x, 0.0), sanitize_particle_f64(y, 0.0), sanitize_particle_f64(z, 0.0);
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48 / 0x30) with full custom ParticleOptions
// payloads, override_limiter, always_show, and randomization_type (0=DEFAULT, 1=ALTERNATIVE,
// 2=ALTERNATIVE_WITH_SPEED). Sanitizes non-finite floats, clamps dust scale to [0.01, 4.0],
// and enforces Vanilla non-empty / non-negative / positive codec invariants.
fn encode_level_particles_with_options(
    out:                u8[>..]&,
    particle_type:      i32,
    override_limiter:   bool,
    always_show:        bool,
    x:                  f64,
    y:                  f64,
    z:                  f64,
    ox:                 f32,
    oy:                 f32,
    oz:                 f32,
    sx:                 f32,
    sy:                 f32,
    sz:                 f32,
    count:              i32,
    randomization_type: i32,
    opts:               ParticleOptions,
) {
    g_jp_dmg_body.clear();
    codec::write_i32(g_jp_dmg_body, particle_type);
    match sound::particle_payload_kind(particle_type) {
        BlockState => {
            let state_id = if opts.block_state_id < 0 { 0 } else { opts.block_state_id };
            codec::write_i32(g_jp_dmg_body, state_id);
        },
        Dust => {
            binary::write_i32be(g_jp_dmg_body, opts.color_rgb);
            if particle_type == sound::PARTICLE_EFFECT || particle_type == sound::PARTICLE_INSTANT_EFFECT {
                // SpellParticleOption: (color:i32be, power:f32be) — power is not clamped to dust scale.
                binary::write_f32be(g_jp_dmg_body, sanitize_finite_f32(opts.power, 1.0));
            } else {
                binary::write_f32be(g_jp_dmg_body, clamp_particle_scale(opts.scale));
            }
        },
        DustColorTransition => {
            binary::write_i32be(g_jp_dmg_body, opts.color_rgb);
            binary::write_i32be(g_jp_dmg_body, opts.to_color_rgb);
            binary::write_f32be(g_jp_dmg_body, clamp_particle_scale(opts.scale));
        },
        EntityEffect => {
            binary::write_u32be(g_jp_dmg_body, opts.color_argb);
        },
        ItemStack => {
            // ItemStackTemplate.STREAM_CODEC: item_id (VarInt, non-air >= 1), count (VarInt >= 1),
            // DataComponentPatch (VarInt added=0, VarInt removed=0).
            let item_id = if opts.item_id <= 0 { 1 } else { opts.item_id };
            let item_count = if opts.item_count <= 0 { 1 } else { opts.item_count };
            codec::write_i32(g_jp_dmg_body, item_id);
            codec::write_i32(g_jp_dmg_body, item_count);
            codec::write_i32(g_jp_dmg_body, 0);
            codec::write_i32(g_jp_dmg_body, 0);
        },
        SculkCharge => {
            if particle_type == sound::PARTICLE_DRAGON_BREATH {
                // PowerParticleOption: (power:f32be), default 1.0f in Vanilla 26.3.
                binary::write_f32be(g_jp_dmg_body, sanitize_finite_f32(opts.power, 1.0));
            } else {
                // SculkChargeParticleOptions: (roll:f32be).
                binary::write_f32be(g_jp_dmg_body, sanitize_finite_f32(opts.roll, 0.0));
            }
        },
        Shriek => {
            let delay = if opts.delay_ticks < 0 { 0 } else { opts.delay_ticks };
            codec::write_i32(g_jp_dmg_body, delay);
        },
        Vibration => {
            let arrival = if opts.arrival_ticks < 0 { 0 } else { opts.arrival_ticks };
            if opts.position_source_type == PARTICLE_POS_SOURCE_ENTITY {
                let eid = if opts.entity_id < 0 { 0 } else { opts.entity_id };
                codec::write_i32(g_jp_dmg_body, PARTICLE_POS_SOURCE_ENTITY);
                codec::write_i32(g_jp_dmg_body, eid);
                binary::write_f32be(g_jp_dmg_body, sanitize_finite_f32(opts.entity_eye_height, 0.0));
            } else {
                let tx, ty, tz = resolve_particle_target(opts, x, y, z);
                codec::write_i32(g_jp_dmg_body, PARTICLE_POS_SOURCE_BLOCK);
                binary::write_u64be(g_jp_dmg_body, codec::pack_pos(clamp_f64_to_i32(tx), clamp_f64_to_i32(ty), clamp_f64_to_i32(tz)));
            }
            codec::write_i32(g_jp_dmg_body, arrival);
        },
        Trail => {
            let tx, ty, tz = resolve_particle_target(opts, x, y, z);
            let dur = if opts.duration_ticks < 1 { 1 } else { opts.duration_ticks };
            binary::write_f64be(g_jp_dmg_body, tx);
            binary::write_f64be(g_jp_dmg_body, ty);
            binary::write_f64be(g_jp_dmg_body, tz);
            binary::write_i32be(g_jp_dmg_body, opts.trail_color_rgb);
            codec::write_i32(g_jp_dmg_body, dur);
        },
        Geyser => {
            let wb = if opts.water_blocks < 1 { 1 } else { opts.water_blocks };
            binary::write_i32be(g_jp_dmg_body, wb);
        },
        GeyserBase => {
            let wb = if opts.water_blocks < 1 { 1 } else { opts.water_blocks };
            binary::write_i32be(g_jp_dmg_body, wb);
            binary::write_f32be(g_jp_dmg_body, sanitize_finite_f32(opts.burst_impulse_base, 1.0));
        },
        None => {},
    }
    finish_level_particles(out, override_limiter, always_show, x, y, z, ox, oy, oz, sx, sy, sz, count, randomization_type);
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) with override_limiter, always_show,
// randomization_type (0=DEFAULT, 1=ALTERNATIVE, 2=ALTERNATIVE_WITH_SPEED),
// and default option payloads for parameterized particle types.
fn encode_level_particles_full(
    out:                u8[>..]&,
    particle_type:      i32,
    override_limiter:   bool,
    always_show:        bool,
    x:                  f64,
    y:                  f64,
    z:                  f64,
    ox:                 f32,
    oy:                 f32,
    oz:                 f32,
    sx:                 f32,
    sy:                 f32,
    sz:                 f32,
    count:              i32,
    randomization_type: i32,
) {
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, sx, sy, sz, count, randomization_type,
        default_particle_options(),
    );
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
    encode_level_particles_full(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, sx, sy, sz, count, PARTICLE_RANDOM_DEFAULT,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for BlockParticleOption types
// (block, block_marker, falling_dust, dust_pillar, block_crumble).
fn encode_level_particles_block(
    out:              u8[>..]&,
    particle_type:    i32,
    block_state_id:   i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.block_state_id = block_state_id;
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for DustParticleOptions (minecraft:dust)
// and SpellParticleOption (minecraft:effect, minecraft:instant_effect).
fn encode_level_particles_dust(
    out:              u8[>..]&,
    particle_type:    i32,
    rgb_color:        i32,
    scale_or_power:   f32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.color_rgb = rgb_color;
    opts.scale = scale_or_power;
    opts.power = scale_or_power;
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for ColorParticleOption types
// (minecraft:entity_effect, minecraft:tinted_leaves, minecraft:flash).
fn encode_level_particles_color(
    out:              u8[>..]&,
    particle_type:    i32,
    argb_color:       u32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.color_argb = argb_color;
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for DustColorTransitionOptions
// (minecraft:dust_color_transition).
fn encode_level_particles_dust_transition(
    out:              u8[>..]&,
    from_rgb_color:   i32,
    to_rgb_color:     i32,
    scale:            f32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.color_rgb = from_rgb_color;
    opts.to_color_rgb = to_rgb_color;
    opts.scale = scale;
    encode_level_particles_with_options(
        out, sound::PARTICLE_DUST_COLOR_TRANSITION, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for ItemParticleOption (minecraft:item).
fn encode_level_particles_item(
    out:              u8[>..]&,
    item_id:          i32,
    item_count:       i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.item_id = item_id;
    opts.item_count = item_count;
    encode_level_particles_with_options(
        out, sound::PARTICLE_ITEM, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for SculkChargeParticleOptions
// (minecraft:sculk_charge).
fn encode_level_particles_sculk_charge(
    out:              u8[>..]&,
    roll:             f32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.roll = roll;
    encode_level_particles_with_options(
        out, sound::PARTICLE_SCULK_CHARGE, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for PowerParticleOption
// (minecraft:dragon_breath).
fn encode_level_particles_dragon_breath(
    out:              u8[>..]&,
    power:            f32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.power = power;
    encode_level_particles_with_options(
        out, sound::PARTICLE_DRAGON_BREATH, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for ShriekParticleOption
// (minecraft:shriek).
fn encode_level_particles_shriek(
    out:              u8[>..]&,
    delay_ticks:      i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.delay_ticks = delay_ticks;
    encode_level_particles_with_options(
        out, sound::PARTICLE_SHRIEK, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for VibrationParticleOption
// (minecraft:vibration) targeting a block position source.
fn encode_level_particles_vibration_block(
    out:              u8[>..]&,
    target_x:         i32,
    target_y:         i32,
    target_z:         i32,
    arrival_ticks:    i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.position_source_type = PARTICLE_POS_SOURCE_BLOCK;
    opts.has_target = true;
    opts.target_x = target_x as f64;
    opts.target_y = target_y as f64;
    opts.target_z = target_z as f64;
    opts.arrival_ticks = arrival_ticks;
    encode_level_particles_with_options(
        out, sound::PARTICLE_VIBRATION, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for VibrationParticleOption
// (minecraft:vibration) targeting an entity position source.
fn encode_level_particles_vibration_entity(
    out:               u8[>..]&,
    entity_id:         i32,
    entity_eye_height: f32,
    arrival_ticks:     i32,
    override_limiter:  bool,
    always_show:       bool,
    x:                 f64,
    y:                 f64,
    z:                 f64,
    ox:                f32,
    oy:                f32,
    oz:                f32,
    speed:             f32,
    count:             i32,
) {
    var opts = default_particle_options();
    opts.position_source_type = PARTICLE_POS_SOURCE_ENTITY;
    opts.entity_id = entity_id;
    opts.entity_eye_height = entity_eye_height;
    opts.arrival_ticks = arrival_ticks;
    encode_level_particles_with_options(
        out, sound::PARTICLE_VIBRATION, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for TrailParticleOption
// (minecraft:trail).
fn encode_level_particles_trail(
    out:              u8[>..]&,
    target_x:         f64,
    target_y:         f64,
    target_z:         f64,
    trail_color_rgb:  i32,
    duration_ticks:   i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.has_target = true;
    opts.target_x = target_x;
    opts.target_y = target_y;
    opts.target_z = target_z;
    opts.trail_color_rgb = trail_color_rgb;
    opts.duration_ticks = duration_ticks;
    encode_level_particles_with_options(
        out, sound::PARTICLE_TRAIL, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for GeyserParticleOption types
// (minecraft:geyser, minecraft:geyser_plume).
fn encode_level_particles_geyser(
    out:              u8[>..]&,
    particle_type:    i32,
    water_blocks:     i32,
    override_limiter: bool,
    always_show:      bool,
    x:                f64,
    y:                f64,
    z:                f64,
    ox:               f32,
    oy:               f32,
    oz:               f32,
    speed:            f32,
    count:            i32,
) {
    var opts = default_particle_options();
    opts.water_blocks = water_blocks;
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
}

// Java 26.3 ClientboundLevelParticlesPacket (CB 48) for GeyserBaseParticleOption types
// (minecraft:geyser_base, minecraft:geyser_poof).
fn encode_level_particles_geyser_base(
    out:                u8[>..]&,
    particle_type:      i32,
    water_blocks:       i32,
    burst_impulse_base: f32,
    override_limiter:   bool,
    always_show:        bool,
    x:                  f64,
    y:                  f64,
    z:                  f64,
    ox:                 f32,
    oy:                 f32,
    oz:                 f32,
    speed:              f32,
    count:              i32,
) {
    var opts = default_particle_options();
    opts.water_blocks = water_blocks;
    opts.burst_impulse_base = burst_impulse_base;
    encode_level_particles_with_options(
        out, particle_type, override_limiter, always_show,
        x, y, z, ox, oy, oz, speed, speed, speed, count, PARTICLE_RANDOM_DEFAULT, opts,
    );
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
