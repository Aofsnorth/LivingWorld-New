---
wp: W8-B2-CONSOLE-SYNC-01
branch: wp/w8-b2-console-sync-01
status: complete
owned_paths:
  - src/server/tick_players.goose
  - src/server/tick_world.goose
  - docs/work/W8-B2-CONSOLE-SYNC-01.md
implements:
  - W8-PARITY-BLOCKS-01:ICR-4
  - W8-PARITY-ADV-01:ICR-W8-ADV-03
---

# W8-B2-CONSOLE-SYNC-01 — Console `SetBlock` Flush & Snow Golem Trail Wiring

## 1. Changes Made

- **`src/server/tick_players.goose:65-72` (ICR-4 from `W8-PARITY-BLOCKS-01.md`)**:
  - Updated console `CommandActionKind.SetBlock` in `apply_console_command_result` to flush `w.block_changes` via `crossplay::broadcast_block_changes(java_srv, rt.bedrock_srv, w.block_changes)` and `w.block_changes.clear()` whenever `w.block_changes.len > 0`, falling back to `crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, res.x1, res.y1, res.z1, res.block_id)` otherwise (mirroring `src/protocol/java/play_actions_chat.goose:127-137`).
  - Ensures secondary immediate block mutations (lava reactions, bubble columns, neighbor updates) triggered by console `/setblock` are broadcast cleanly to Java and Bedrock clients.
- **`src/server/tick_world.goose:9,20,187-196` (ICR-W8-ADV-03 from `W8-PARITY-ADV-01.md`)**:
  - Imported `command.command` and `entity.mob.golem`.
  - Wired `mob::tick_snow_golem_trail` inside `tick_entities_phase` immediately after `mob::tick_all(...)` and before the `w.block_changes` broadcast flush at `tick_world.goose:228-231`.
  - Respects `command::g_gamerules.mob_griefing` and ticks any living mob whose `mob::canonical_short_name(m.species) == "snow_golem"`.

## 2. Follow-Up ICRs for Unowned Files (Complete End-to-End `snow_golem`)

`src/server/tick_world.goose` now invokes `mob::tick_snow_golem_trail` automatically for any `snow_golem` entity in `mob::Store`, but the following unowned files still need updates before `/summon minecraft:snow_golem` spawns into `mob::Store` and matches vanilla snowy grass:

1. **`src/entity/mob/types.goose:139,161` + `src/entity/mob/registry.goose:22,56,113-175` + `src/entity/mob/registry_defs.goose`**:
   - Add `MOB_SNOW_GOLEM`, `MobSpecies.SnowGolem`, and `MobKind.SnowGolem`, register `"snow_golem"` / `"snowgolem"` in `resolve_species_from_name`, return `"snow_golem"` from `canonical_short_name`, and add its `species_def` entry (4.0 max HP, Java entity type `minecraft:snow_golem`).
2. **`src/entity/mob/golem.goose:184-188`**:
   - When `tick_snow_golem_trail` places `blocks::SNOW` (`8589`) at `(bx, by, bz)` on top of `blocks::GRASS_BLOCK`, also update `(bx, by - 1, bz)` to snowy grass (`8`, `GRASS_BLOCK[snowy=true]`) so `w.block_changes` broadcasts both block updates.

## 3. Verification

- `goose format --check src tests tools livingworld.goose`: PASS (0 diffs)
- `goose check livingworld.goose`: PASS (0 warnings, 0 errors)
- `goose check tests/run_tests.goose`: PASS (0 warnings, 0 errors)
- `goose run tests/run_tests.goose`: PASS (all 9 suites passed)
- `goose build -o livingworld.exe livingworld.goose`: PASS (`livingworld.exe` built, excluded from commit)
- `python -X utf8 tools/cli/check_deps.py`: PASS (383 `.goose` files, 2183 edges, 0 violations, 0 cycles)
