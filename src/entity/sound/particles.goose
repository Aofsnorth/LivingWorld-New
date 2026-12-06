// Java 26.3 Particle Registry IDs (verified vs .cache/mc-26.3/generated/reports/registries.json, 128 entries),
// payload descriptors, and range culling helpers.
namespace sound;

import std;

const PARTICLE_REGISTRY_COUNT: i32 = 128;

// Exact Java 26.3 (Protocol 777) minecraft:particle_type protocol IDs
const PARTICLE_BLOCK:                 i32 = 1;
const PARTICLE_BLOCK_MARKER:          i32 = 2;
const PARTICLE_BUBBLE:                i32 = 3;
const PARTICLE_SULFUR_BUBBLES:        i32 = 4;
const PARTICLE_GEYSER:                i32 = 7;
const PARTICLE_GEYSER_BASE:           i32 = 8;
const PARTICLE_GEYSER_POOF:           i32 = 9;
const PARTICLE_GEYSER_PLUME:          i32 = 10;
const PARTICLE_COPPER_FIRE_FLAME:     i32 = 12;
const PARTICLE_DRAGON_BREATH:         i32 = 15;
const PARTICLE_DUST:                  i32 = 21;
const PARTICLE_DUST_COLOR_TRANSITION: i32 = 22;
const PARTICLE_EFFECT:                i32 = 23;
const PARTICLE_ENTITY_EFFECT:         i32 = 28;
const PARTICLE_FALLING_DUST:          i32 = 36;
const PARTICLE_TINTED_LEAVES:         i32 = 46;
const PARTICLE_SCULK_CHARGE:          i32 = 48;
const PARTICLE_SCULK_CHARGE_POP:      i32 = 49;
const PARTICLE_SOUL_FIRE_FLAME:       i32 = 50;
const PARTICLE_FLASH:                 i32 = 52;
const PARTICLE_INSTANT_EFFECT:        i32 = 56;
const PARTICLE_ITEM:                  i32 = 57;
const PARTICLE_VIBRATION:             i32 = 58;
const PARTICLE_TRAIL:                 i32 = 59;
const PARTICLE_LARGE_SMOKE:           i32 = 65;
const PARTICLE_WHITE_SMOKE:           i32 = 73;
const PARTICLE_SWEEP_ATTACK:          i32 = 77;
const PARTICLE_BUBBLE_POP:            i32 = 82;
const PARTICLE_BUBBLE_COLUMN_UP:      i32 = 84;
const PARTICLE_REVERSE_PORTAL:        i32 = 101;
const PARTICLE_SMALL_FLAME:           i32 = 103;
const PARTICLE_SHRIEK:                i32 = 115;
const PARTICLE_DUST_PLUME:            i32 = 117;
const PARTICLE_DUST_PILLAR:           i32 = 121;
const PARTICLE_BLOCK_CRUMBLE:         i32 = 125;

// Vanilla ServerLevel.sendParticles culling radii (32m normal, 512m long-distance / overrideLimiter)
const PARTICLE_RANGE_NORMAL_SQ: f64 = 1024.0;   // 32.0 * 32.0
const PARTICLE_RANGE_LONG_SQ:   f64 = 262144.0; // 512.0 * 512.0

enum ParticlePayloadKind {
    None,
    BlockState,
    Dust,
    DustColorTransition,
    EntityEffect,
    ItemStack,
    SculkCharge,
    Shriek,
    Vibration,
    Trail,
    Geyser,
    GeyserBase,
}

fn particle_payload_kind(id: i32) -> ParticlePayloadKind {
    if id == PARTICLE_BLOCK || id == PARTICLE_BLOCK_MARKER || id == PARTICLE_FALLING_DUST
        || id == PARTICLE_DUST_PILLAR || id == PARTICLE_BLOCK_CRUMBLE {
        return ParticlePayloadKind.BlockState;
    }
    if id == PARTICLE_DUST || id == PARTICLE_EFFECT || id == PARTICLE_INSTANT_EFFECT {
        // Dust (color:i32be + scale:f32be) matches SpellParticleOption (color:i32be + power:f32be) wire layout.
        return ParticlePayloadKind.Dust;
    }
    if id == PARTICLE_DUST_COLOR_TRANSITION { return ParticlePayloadKind.DustColorTransition; }
    if id == PARTICLE_ENTITY_EFFECT || id == PARTICLE_TINTED_LEAVES || id == PARTICLE_FLASH {
        // All three use ColorParticleOption (argb:u32be) in Java 26.3.
        return ParticlePayloadKind.EntityEffect;
    }
    if id == PARTICLE_ITEM { return ParticlePayloadKind.ItemStack; }
    if id == PARTICLE_SCULK_CHARGE || id == PARTICLE_DRAGON_BREATH {
        // SculkCharge (roll:f32be) matches PowerParticleOption (power:f32be) wire layout.
        return ParticlePayloadKind.SculkCharge;
    }
    if id == PARTICLE_SHRIEK { return ParticlePayloadKind.Shriek; }
    if id == PARTICLE_VIBRATION { return ParticlePayloadKind.Vibration; }
    if id == PARTICLE_TRAIL { return ParticlePayloadKind.Trail; }
    if id == PARTICLE_GEYSER || id == PARTICLE_GEYSER_PLUME {
        return ParticlePayloadKind.Geyser;
    }
    if id == PARTICLE_GEYSER_BASE || id == PARTICLE_GEYSER_POOF {
        return ParticlePayloadKind.GeyserBase;
    }
    return ParticlePayloadKind.None;
}

fn particle_in_range(px: f64, py: f64, pz: f64, vx: f64, vy: f64, vz: f64, long_distance: bool) -> bool {
    let dx = px - vx;
    let dy = py - vy;
    let dz = pz - vz;
    let dist_sq = dx * dx + dy * dy + dz * dz;
    let limit = if long_distance { PARTICLE_RANGE_LONG_SQ } else { PARTICLE_RANGE_NORMAL_SQ };
    return dist_sq <= limit;
}
