# FX2 — Java 26.3 Particle Registry, Payloads & Range Culling (`wp/fx2-particles`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`, `128` entries in `minecraft:particle_type` verified via `.cache/mc-26.3/generated/reports/registries.json`)**.

## Implementation (Owned Paths)
- **`src/entity/sound/particles.goose`** (re-exported via `src/entity/sound.goose`):
  - Added exact Java `26.3` particle protocol IDs (`PARTICLE_REGISTRY_COUNT = 128`, `PARTICLE_BLOCK = 1`, `PARTICLE_BLOCK_MARKER = 2`, `PARTICLE_BUBBLE = 3`, `PARTICLE_SULFUR_BUBBLES = 4`, `PARTICLE_COPPER_FIRE_FLAME = 12`, `PARTICLE_DUST = 21`, `PARTICLE_DUST_COLOR_TRANSITION = 22`, `PARTICLE_ENTITY_EFFECT = 28`, `PARTICLE_FALLING_DUST = 36`, `PARTICLE_SCULK_CHARGE = 48`, `PARTICLE_ITEM = 57`, `PARTICLE_VIBRATION = 58`, `PARTICLE_TRAIL = 59`, `PARTICLE_SWEEP_ATTACK = 77`, `PARTICLE_SHRIEK = 115`, `PARTICLE_DUST_PILLAR = 121`, `PARTICLE_BLOCK_CRUMBLE = 125`, etc.).
  - Added `ParticlePayloadKind` classifier covering all parameterized particle payloads (`BlockState`, `Dust`, `DustColorTransition`, `EntityEffect`, `ItemStack`, `SculkCharge`, `Shriek`, `Vibration`, `Trail`).
  - Added `particle_in_range` matching vanilla `ServerLevel.sendParticles` (`32m` normal / `512m` long-distance).
- **`tests/test_area13_fx2_particles.goose`**: Verified 26.3 IDs, payload descriptors, and normal/long-distance range culling.

## Interface Change Requests (Non-Owned Paths)
1. **`src/protocol/java_packets/`**: Add typed `ClientboundLevelParticlesPacket` payload writers dispatching on `sound::particle_payload_kind(id)` (BlockState VarInt, Dust RGB+scale, DustColorTransition, EntityEffect ARGB, ItemStack, SculkCharge roll, Shriek delay, Vibration, Trail).
2. **`tests/run_tests.goose`**: Register `tests/test_area13_fx2_particles.goose`.
