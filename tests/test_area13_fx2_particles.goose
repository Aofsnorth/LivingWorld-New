// FX2: Java 26.3 Particle Registry IDs, Payloads & Range Culling Tests
namespace test_area13_fx2_particles;

import std;
import lw.entity.sound;

fn test_particle_26_3_ids() {
    assert(sound::PARTICLE_REGISTRY_COUNT == 128);
    assert(sound::PARTICLE_BLOCK == 1);
    assert(sound::PARTICLE_BLOCK_MARKER == 2);
    assert(sound::PARTICLE_BUBBLE == 3);
    assert(sound::PARTICLE_CRIT == 13);
    assert(sound::PARTICLE_DUST == 21);
    assert(sound::PARTICLE_DUST_COLOR_TRANSITION == 22);
    assert(sound::PARTICLE_ENCHANTED_HIT == 25);
    assert(sound::PARTICLE_ENTITY_EFFECT == 28);
    assert(sound::PARTICLE_EXPLOSION_EMITTER == 29);
    assert(sound::PARTICLE_EXPLOSION == 30);
    assert(sound::PARTICLE_FALLING_DUST == 36);
    assert(sound::PARTICLE_FLAME == 39);
    assert(sound::PARTICLE_SCULK_CHARGE == 48);
    assert(sound::PARTICLE_VILLAGER_HAPPY == 53);
    assert(sound::PARTICLE_HEART == 55);
    assert(sound::PARTICLE_ITEM == 57);
    assert(sound::PARTICLE_VIBRATION == 58);
    assert(sound::PARTICLE_TRAIL == 59);
    assert(sound::PARTICLE_PORTAL == 70);
    assert(sound::PARTICLE_SMOKE == 72);
    assert(sound::PARTICLE_SWEEP_ATTACK == 77);
    assert(sound::PARTICLE_CAMPFIRE_COSY_SMOKE == 87);
    assert(sound::PARTICLE_CAMPFIRE_SIGNAL_SMOKE == 88);
    assert(sound::PARTICLE_SHRIEK == 115);
    assert(sound::PARTICLE_DUST_PILLAR == 121);
    assert(sound::PARTICLE_BLOCK_CRUMBLE == 125);
}

fn test_particle_payload_descriptors() {
    assert(sound::particle_payload_kind(sound::PARTICLE_BLOCK) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_BLOCK_CRUMBLE) == sound::ParticlePayloadKind.BlockState);
    assert(sound::particle_payload_kind(sound::PARTICLE_DUST) == sound::ParticlePayloadKind.Dust);
    assert(sound::particle_payload_kind(sound::PARTICLE_DUST_COLOR_TRANSITION) == sound::ParticlePayloadKind.DustColorTransition);
    assert(sound::particle_payload_kind(sound::PARTICLE_ENTITY_EFFECT) == sound::ParticlePayloadKind.EntityEffect);
    assert(sound::particle_payload_kind(sound::PARTICLE_ITEM) == sound::ParticlePayloadKind.ItemStack);
    assert(sound::particle_payload_kind(sound::PARTICLE_SCULK_CHARGE) == sound::ParticlePayloadKind.SculkCharge);
    assert(sound::particle_payload_kind(sound::PARTICLE_SHRIEK) == sound::ParticlePayloadKind.Shriek);
    assert(sound::particle_payload_kind(sound::PARTICLE_VIBRATION) == sound::ParticlePayloadKind.Vibration);
    assert(sound::particle_payload_kind(sound::PARTICLE_TRAIL) == sound::ParticlePayloadKind.Trail);
    assert(sound::particle_payload_kind(sound::PARTICLE_SWEEP_ATTACK) == sound::ParticlePayloadKind.None);
    assert(sound::particle_payload_kind(sound::PARTICLE_CRIT) == sound::ParticlePayloadKind.None);
}

fn test_particle_range_culling() {
    assert(sound::particle_in_range(0.0, 64.0, 0.0, 32.0, 64.0, 0.0, false));
    assert(!sound::particle_in_range(0.0, 64.0, 0.0, 32.1, 64.0, 0.0, false));
    assert(sound::particle_in_range(0.0, 64.0, 0.0, 512.0, 64.0, 0.0, true));
    assert(!sound::particle_in_range(0.0, 64.0, 0.0, 512.1, 64.0, 0.0, true));
}

fn run_all() {
    test_particle_26_3_ids();
    test_particle_payload_descriptors();
    test_particle_range_culling();
    print("[PASS] test_area13_fx2_particles (3 suites)\n");
}
