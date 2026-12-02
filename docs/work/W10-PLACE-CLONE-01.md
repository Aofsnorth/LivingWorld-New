---
wp: W10-PLACE-CLONE-01
wave: 10
branch: wp/w10-place-clone-01
worktree: D:\LivingWorld-New\.cache\wt_w10\W10-PLACE-CLONE-01
ports: 29540-29559
owned_paths:
  - src/command/registry.goose
  - src/command/cmd_world_blocks.goose
  - src/command/cmd_world_border.goose
  - docs/work/W10-PLACE-CLONE-01.md
target: Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
status: completed
---

# WP W10-PLACE-CLONE-01 — `/clone` Block-Update Broadcasts & `/place` Feature Command

Implements ICR-1 and ICR-2 from `docs/work/W8-B2-POTION-01.md` (addressing 64 / 66 diffs in `potions_biomes_commands.json`).

## 1. Summary of Changes
1. **`src/command/cmd_world_border.goose` (`/clone` broadcast parity — ICR-2)**:
   - Updated `/clone` to set `res.action = CommandActionKind.FillRegion` with the destination bounding box `(dx, dy, dz)..(dx + (x2 - x1), dy + (y2 - y1), dz + (z2 - z1))` so `play_actions_chat.goose` and `tick_players.goose` broadcast all `w.block_changes` to connected clients.
   - When cloning a block onto a destination cell that already holds the same state (e.g., `/clone 0 64 0 0 64 0 2 64 2` copying `air` onto `air`), explicitly push a `world::BlockChange` into `w.block_changes` to match Vanilla `CloneCommands`'s two-pass barrier+state client block update broadcast.
2. **`src/command/registry.goose` & `src/command/cmd_world_blocks.goose` (`/place` command — ICR-1)**:
   - Registered `place` (`op_level: 2`, usage `"/place <feature|structure|jigsaw|template> <id> [x y z]"`) at index `60` in `src/command/registry.goose` (`EXTENDED_SPEC_COUNT: 60 -> 61`, preserving `TOTAL_SPEC_COUNT == 52`).
   - Implemented `/place <feature|structure|jigsaw|template> <id> [x y z]` in `src/command/cmd_world_blocks.goose` with resource-location normalization (`place_normalize_resloc`), canonical chat feedback (`"Placed <canon_id> at <x>, <y>, <z>"`), and Vanilla 26.3 oak tree placement (`place_oak_feature`) for `minecraft:oak` / `minecraft:fancy_oak` (dirt base at `y - 1`, 6-tall `oak_log` trunk at `y..y+5`, distance-accurate `oak_leaves[distance=1..4,persistent=false,waterlogged=false]` canopy at `y+3..y+6`, and `CommandActionKind.FillRegion` broadcast).

## 2. Verification Results
| Check | Command | Result |
|---|---|---|
| Format check | `goose format --check src tests tools livingworld.goose` | PASS (0 warnings) |
| Static check (main) | `goose check livingworld.goose` | PASS (0 warnings) |
| Static check (tests) | `goose check tests/run_tests.goose` | PASS (0 warnings) |
| Area 11 commands | `goose run tests/test_area11_commands.goose` | PASS (`[PASS] test_area11_commands`) |
| Master test suite | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`) |
| DAG / boundary check | `python -X utf8 tools/cli/check_deps.py` | PASS (383 files, 2189 edges, 0 violations, 0 cycles) |

## 3. ICRs
None.
