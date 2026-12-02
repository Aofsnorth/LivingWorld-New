---
wp: W11-PARTICLE-SCEN-01
wave: 11
branch: wp/w11-particle-scen-01
worktree: D:\LivingWorld-New\.cache\wt_w11\W11-PARTICLE-SCEN-01
ports: 29760-29779
owned_paths:
  - tools/difftest/scenarios/registry_cov_world_particles.json
  - src/entity/sound/particles.goose
  - src/protocol/java_packets/damage_feedback.goose
  - docs/work/W11-PARTICLE-SCEN-01.md
status: completed
---

# W11-PARTICLE-SCEN-01 — Close MC 26.3 Geyser Particle ICRs (124/128 → 128/128)

- **Work Package:** `W11-PARTICLE-SCEN-01` | **Branch:** `wp/w11-particle-scen-01`
- **Closes:** `ICR-W10-PARTICLE-01`, `ICR-W10-PARTICLE-02` (from `docs/work/W10-PARTICLE-GEYSER-01.md`)
- **Oracle Reference:** `D:\LivingWorld-New\.cache\mc-26.3\versions\26.3\server-26.3.jar` (`net.minecraft.core.particles.{ParticleTypes, GeyserParticleOptions, GeyserBaseParticleOptions}`)

## 1. MC 26.3 Geyser ParticleOptions & Wire Serialization

Bytecode inspection of Vanilla Java `26.3` (`server-26.3.jar`) confirmed all 4 geyser particles are parameterized (`overrideLimiter = true`) and serialize non-empty option fields in `CB_PLAY_LEVEL_PARTICLES`:

| Particle | Protocol ID | Options Class | SNBT Command Syntax | Wire Payload (`StreamCodec`) | Packet Length |
| :--- | :---: | :--- | :--- | :--- | :---: |
| `minecraft:geyser` | `7` | `GeyserParticleOptions` | `minecraft:geyser{water_blocks:1}` | `i32be(water_blocks)` (`00000001`) | 57 B |
| `minecraft:geyser_base` | `8` | `GeyserBaseParticleOptions` | `minecraft:geyser_base{water_blocks:1,burst_impulse_base:1.0}` | `i32be(water_blocks)` + `f32be(burst_impulse_base)` (`00000001 3f800000`) | 61 B |
| `minecraft:geyser_poof` | `9` | `GeyserBaseParticleOptions` | `minecraft:geyser_poof{water_blocks:1,burst_impulse_base:1.0}` | `i32be(water_blocks)` + `f32be(burst_impulse_base)` (`00000001 3f800000`) | 61 B |
| `minecraft:geyser_plume` | `10` | `GeyserParticleOptions` | `minecraft:geyser_plume{water_blocks:1}` | `i32be(water_blocks)` (`00000001`) | 57 B |

## 2. Changes Made

1. **`tools/difftest/scenarios/registry_cov_world_particles.json` (`ICR-W10-PARTICLE-01`):**
   - Updated lines `282–295` to supply the required MC `26.3` `{water_blocks:1}` / `{water_blocks:1,burst_impulse_base:1.0}` SNBT options for `minecraft:geyser`, `minecraft:geyser_base`, `minecraft:geyser_plume`, and `minecraft:geyser_poof`.
2. **`src/entity/sound/particles.goose` (`ICR-W10-PARTICLE-02`):**
   - Added protocol ID constants `PARTICLE_GEYSER = 7`, `PARTICLE_GEYSER_BASE = 8`, `PARTICLE_GEYSER_POOF = 9`, `PARTICLE_GEYSER_PLUME = 10`.
   - Added `ParticlePayloadKind.Geyser` and `ParticlePayloadKind.GeyserBase` and mapped IDs `7, 10` → `Geyser` and `8, 9` → `GeyserBase` in `particle_payload_kind`.
3. **`src/protocol/java_packets/damage_feedback.goose` (`ICR-W10-PARTICLE-02`):**
   - Updated `encode_level_particles_with_override` to serialize `Geyser` (`i32be(1)`) and `GeyserBase` (`i32be(1)` + `f32be(1.0)`), matching Vanilla Java `26.3` wire layout byte-for-byte.

## 3. Verification Results

- **Live Java 26.3 Difftest (`registry_cov_world_particles.json`, ports `29760–29762`):**
  - `4/4` scenario batches passed with **`0` diffs**.
  - Observed `minecraft:level_particles` registry coverage: **Vanilla `128/128`**, **LivingWorld `128/128`**, **Paired `128/128`** (up from `124/128`).
  - Wire option bytes and packet lengths matched Vanilla Java `26.3` 1:1 for all 4 geyser particles (`id=7`: `57B` `0700000001`, `id=8`: `61B` `08000000013f800000`, `id=9`: `61B` `09000000013f800000`, `id=10`: `57B` `0a00000001`).
- **Static & Unit Gates:**

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2191` edges, `0` violations/cycles) | **PASS** |
