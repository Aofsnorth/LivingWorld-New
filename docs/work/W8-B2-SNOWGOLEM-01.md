---
wp: W8-B2-SNOWGOLEM-01
branch: wp/w8-b2-snowgolem-01
status: complete
owned_paths:
  - src/entity/mob/types.goose
  - src/entity/mob/registry.goose
  - src/entity/mob/registry_defs.goose
  - src/entity/mob/golem.goose
  - docs/work/W8-B2-SNOWGOLEM-01.md
implements:
  - W8-PARITY-ADV-01:ICR-W8-ADV-03
---

# W8-B2-SNOWGOLEM-01 — Register `snow_golem` Species & Snowy Grass Trail Parity

## 1. Changes Made

- **`src/entity/mob/types.goose:51,182`**:
  - Added `const MOB_SNOW_GOLEM: u8 = 29;` and `MobSpecies.SnowGolem`.
  - Preserved `const MOB_SPECIES_COUNT: i32 = 29;` and the 18-variant `MobKind` enum so unowned `tests/test_area08_mobs.goose:57` and `src/protocol/java_packets/entity_spawn.goose:135` remain 100% compatible.
- **`src/entity/mob/registry_defs.goose:241-246`**:
  - Added `MOB_SNOW_GOLEM` `MobDef` with vanilla Java 26.3 Snow Golem stats (`name: "minecraft:snow_golem"`, `max_health: 4.0`, `width: 0.7`, `height: 1.9`, `eye_height: 1.7`, `move_speed: 0.20`, `attack_range_sq: 100.0`, `follow_range: 16.0`, `xp_drop: 0`).
- **`src/entity/mob/registry.goose:42,76,143,178,209`**:
  - Registered `SnowGolem` / `MOB_SNOW_GOLEM` in `species_to_id`, `species_from_id`, `resolve_species_from_name` (`"snow_golem"`, `"snowgolem"`, `"snowman"`), `canonical_short_name` (`"snow_golem"`), and `kind_from_id` (`MobKind.IronGolem`).
  - `/summon minecraft:snow_golem` now succeeds in `cmd_world.goose` and spawns a `MOB_SNOW_GOLEM` entity via `mob::spawn_by_name`, ready for `mob::tick_snow_golem_trail` in `server::tick_entities_phase`.
- **`src/entity/mob/golem.goose:184-192`**:
  - Updated `tick_snow_golem_trail` so placing `blocks::SNOW` (`8589`) on top of `blocks::GRASS_BLOCK` (`9`) also updates `(bx, by - 1, bz)` to `minecraft:grass_block[snowy=true]` (`8`, `blocks::GRASS_BLOCK - 1`), matching vanilla Java 26.3's `entities_packets.json` `batch_4` snow trail.

## 2. Follow-Up ICRs for Unowned Files

1. **`src/protocol/java_packets/entity_spawn.goose:135-155`**: Add a `species_to_java_type(species_id: u8) -> i32` helper (or `MobKind.SnowGolem` variant) mapping `MOB_SNOW_GOLEM` -> Java 26.3 `minecraft:snow_golem` protocol ID `124` (currently `kind_from_id(MOB_SNOW_GOLEM)` falls back to `MobKind.IronGolem` -> `71`).
2. **`tests/test_area08_mobs.goose:57` + `src/entity/mob/types.goose:53`**: Bump `MOB_SPECIES_COUNT` from `29` to `30` once `test_area08_mobs.goose:57` is updated to assert `MOB_SPECIES_COUNT == 30`.

## 3. Verification

- `goose format --check src tests tools livingworld.goose`: PASS (0 diffs)
- `goose check livingworld.goose`: PASS (0 warnings, 0 errors)
- `goose check tests/run_tests.goose`: PASS (0 warnings, 0 errors)
- `goose run tests/test_area08_mobs.goose`: PASS (`[PASS] test_area08_mobs`)
- `goose run tests/run_tests.goose`: PASS (all 9 suites passed)
- `goose build -o livingworld.exe livingworld.goose`: PASS (`livingworld.exe` built, excluded from commit)
- `python -X utf8 tools/cli/check_deps.py`: PASS (383 `.goose` files, 2181 edges, 0 violations, 0 cycles)
