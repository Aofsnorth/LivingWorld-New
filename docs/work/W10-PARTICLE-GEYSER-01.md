---
wp: W10-PARTICLE-GEYSER-01
wave: 10
branch: wp/w10-particle-geyser-01
worktree: D:\LivingWorld-New\.cache\wt_w10\W10-PARTICLE-GEYSER-01
ports: 29560-29579
owned_paths:
  - src/command/cmd_world_fx.goose
  - docs/work/W10-PARTICLE-GEYSER-01.md
status: completed_with_icrs
---

# W10-PARTICLE-GEYSER-01 — MC 26.3 Geyser Particle Registry Audit & Unowned ICRs

- **Work Package:** `W10-PARTICLE-GEYSER-01` | **Branch:** `wp/w10-particle-geyser-01`
- **Source Report:** `docs/work/W9-B2-COV-RECAP-01.md` (`particle`: `124/128` paired; 4 unobserved: `minecraft:geyser`, `minecraft:geyser_base`, `minecraft:geyser_plume`, `minecraft:geyser_poof`)
- **Registry Reference:** `D:\LivingWorld-New\.cache\mc-26.3\generated\reports\registries.json` (`minecraft:particle_type`, 128 entries, protocol IDs `0..127`)

## 1. Key Audit Findings

1. **Owned-Path Mismatch (`src/command/cmd_world_fx.goose` does not exist):**
   - `src/command/cmd_world_fx.goose` is not present in the repository. Creating a new `.goose` file would break `tools/codegen/generated_module_index.json` (`gen_indexes.py --check`) and duplicate existing command dispatch.
   - The `/particle` command handler and `particle_type_protocol_id(raw)` table live in unowned **`src/command/cmd_player_meta_store.goose`** (`L221–365`, `L544–580`).
2. **All 128 / 128 MC 26.3 `minecraft:particle_type` Protocol IDs Already Mapped 1:1:**
   - Verified every entry in `D:\LivingWorld-New\.cache\mc-26.3\generated\reports\registries.json` (`128` entries) against `cmd_player_meta_store.goose::particle_type_protocol_id`: **0 missing, 0 mismatched** (including `minecraft:happy_villager = 53` at `L288`).
   - All 4 geyser particles are already mapped with their exact MC `26.3` protocol IDs:
     - `minecraft:geyser` → `7` (`cmd_player_meta_store.goose:242`)
     - `minecraft:geyser_base` → `8` (`cmd_player_meta_store.goose:243`)
     - `minecraft:geyser_poof` → `9` (`cmd_player_meta_store.goose:244`)
     - `minecraft:geyser_plume` → `10` (`cmd_player_meta_store.goose:245`)
3. **True Root Cause of `124/128` Unobserved Geyser Particles (Unowned Files):**
   - `tools/difftest/scenarios/registry_cov_world_particles.json:282–295` invokes bare `/particle minecraft:geyser ~ ~2 ~ 0 0 0 0 1 force @s` (and `geyser_base`, `geyser_plume`, `geyser_poof`) without parameterized particle option syntax `{...}` (unlike `minecraft:flash{color:[1.0,1.0,1.0,1.0]}` on `L278`), causing Vanilla Java `26.3` oracle to reject the command or omit `CB_PLAY_LEVEL_PARTICLES`.
   - Meanwhile, LivingWorld's `sound::particle_payload_kind` (`src/entity/sound/particles.goose:54–67`) and `java_packets::encode_level_particles_with_override` (`src/protocol/java_packets/damage_feedback.goose:43–102`) currently classify IDs `7..10` as `ParticlePayloadKind.None` (0 option bytes).

## 2. Interface Change Requests (Unowned Paths)

- **`ICR-W10-PARTICLE-01` (`tools/difftest/scenarios/registry_cov_world_particles.json:282–295`):**
  Update the 4 geyser `/particle` scenario commands to supply the exact MC `26.3` `ParticleOptions` `{...}` arguments accepted by Vanilla Java `26.3` so the oracle emits `CB_PLAY_LEVEL_PARTICLES` for IDs `7..10`.
- **`ICR-W10-PARTICLE-02` (`src/entity/sound/particles.goose:41–67`, `src/protocol/java_packets/damage_feedback.goose:61–102`):**
  If Vanilla Java `26.3` serializes non-empty `ParticleOptions` wire fields for `geyser` / `geyser_base` / `geyser_poof` / `geyser_plume` (`7..10`), add the matching `ParticlePayloadKind` variant and wire encoder so `CB_PLAY_LEVEL_PARTICLES` matches Vanilla byte-for-byte.

## 3. Verification Gate Results

All 6 required verification gates passed with **0 errors and 0 warnings**:

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. Commands suite | `goose run tests/test_area11_commands.goose` (`[PASS] test_area11_commands`) | **PASS** |
| 6. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2189` edges, `0` violations/cycles) | **PASS** |
