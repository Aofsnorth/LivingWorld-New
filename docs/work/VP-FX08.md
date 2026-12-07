# VP-FX08: Sound Events, Particles & Entity Poses

- **Work Package**: `VP-FX08`
- **Status**: `verified` (100% registry parity on checked symbols; no source edits required)
- **Target**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`, `registries.json`)
- **Owned Files Audited**:
  - `src/entity/sound.goose` (8 lines)
  - `src/entity/sound/blocks.goose` (578 lines)
  - `src/entity/sound/effects_map.goose` (311 lines)
  - `src/entity/sound/mob.goose` (605 lines)
  - `src/entity/sound/particles.goose` (103 lines)
  - `src/entity/sound/poses.goose` (80 lines)

## Verified Registry Parity Results

- **Sound Event Identifiers**:
  - Verified **`422 / 422`** `minecraft:*` sound event strings across all 6 files against MC `26.3` `.cache/mc-26.3/generated/reports/registries.json` (`minecraft:sound_event`, `1,991` total entries).
  - **Invalid sound identifiers: `0`.**
- **Particle Protocol IDs (`effects_map.goose`, `particles.goose`)**:
  - Verified **all** `PARTICLE_*` protocol ID constants against MC `26.3` `registries.json` (`minecraft:particle_type`, `128` total entries).
  - **Mismatches: `0`.**
  - Note on naming: `PARTICLE_VILLAGER_HAPPY = 53` corresponds to `minecraft:happy_villager`, which is protocol ID `53` in MC `26.3`; the constant name is a legacy alias, and `particle_id_by_name` accepts both `happy_villager` and `villager_happy`.
- **Entity Poses & Shared Flags (`src/entity/sound/poses.goose`, 80 lines)**:
  - All 18 pose enum constants (`0..17`) present.
  - Shared entity flag bitmask values: `0x01, 0x02, 0x08, 0x10, 0x20, 0x40, 0x80` (bit `0x04` is unused in Vanilla — matches).
  - `player_pose_dimensions` verified:
    - `STANDING`: `0.6 x 1.8`, eye height `1.62`
    - `CROUCHING`: `0.6 x 1.5`, eye height `1.27`
    - `SWIMMING` / `FALL_FLYING` / `SPIN_ATTACK`: `0.6 x 0.6`, eye height `0.4`
    - `SLEEPING`: `0.2 x 0.2`, eye height `0.2`
    - `DYING`: `0.2 x 0.2`, eye height `1.62`

## Observations & Non-Blocking Coverage Notes

- Sound event mapping covers 422 referenced events out of 1,991 total Vanilla `26.3` sound events (ambient/music/disc/specialized mob variant sounds are unmapped where the corresponding subsystems are not yet implemented).
- No broken registry IDs or stale pre-`26.3` sound identifiers were found in owned files.

## Verification Notes

- Static registry validation passed with 0 errors; no `.goose` files were modified.
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
