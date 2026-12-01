# BP8 — Pistons, Sticky Pistons, Slime/Honey Push Limits & B36 Moving Blocks

## Mission & Target
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, DataVersion `5023`)
- **Worktree / Branch**: `D:\LivingWorld-New\.cache\worktrees\s3_bp7` (`wp/s3-bp7`)
- **Agent**: Squad 3 Subagent #7 (`S3-BP8-Pistons`)

---

## Summary of Changes

### 1. `src/world/redstone/pistons.goose`
Implemented exact Vanilla Java `26.3` piston mechanics:
- **Push Reaction Classification**:
  - `is_immovable_by_piston`: bedrock, obsidian, crying obsidian, respawn anchor, reinforced deepslate, portals/gateways, command/structure/jigsaw/test blocks, extended pistons, `piston_head`, `moving_piston`, and Java block entities (chests, furnaces, barrels, hoppers, dispensers, droppers, brewing stands, jukeboxes, lecterns, crafters, beehives, sculk blocks, etc.).
  - `is_push_only_by_piston`: all 16 `*_glazed_terracotta` blocks (`PushReaction.PUSH_ONLY` — pushable forward, never pulled by sticky pistons, never adhere to slime/honey sides).
  - `is_destroyable_by_piston`: `PushReaction.DESTROY` blocks (torches, redstone wire/torches/repeaters/comparators/levers/buttons/pressure plates, flowers, crops, plants, doors, beds, carpets, snow, ladders, lanterns, bells, shulker boxes, fluids, etc.) broken to `minecraft:air` when pushed without counting toward the 12-block limit.
  - `is_slime_block`, `is_honey_block`, `is_sticky_block`, `can_stick_to_each_other`: slime sticks to movable blocks, honey sticks to movable blocks, slime does **not** stick to honey, glazed terracotta never sticks.
- **Vanilla `PistonStructureResolver`**:
  - `resolve_piston_structure`, `add_block_line`, `reorder_push_at_collision`: traces backward sticky pull chains, forward push lines, and perpendicular sticky side branches via BFS while enforcing the 12-block push limit (`PISTON_PUSH_LIMIT = 12`) and world height bounds (`-64..319`).
- **Quasi-Connectivity (QC)**:
  - `is_piston_powered`: checks direct power on all 5 faces excluding `facing`, plus quasi-connectivity power entering `(px, py + 1, pz)` from any face except `DIR_DOWN`.
- **Moving Piston Block (B36 / `minecraft:moving_piston`) 2-Tick Lifecycle**:
  - Pool `g_moving_pistons` (`MovingPistonEntry[..256]`) stores moved state, facing, extending flag, head flag, and `finish_tick = w.age + 2`.
  - Extension and retraction place `minecraft:moving_piston[facing=...,type=normal|sticky]` for 2 ticks and schedule `TICK_KIND_REDSTONE` with `priority = 1` (ensuring scheduled redstone component ticks at `priority = 0` run before B36 completion, matching Vanilla Java's tick phase order).
  - `tick_moving_piston` finalizes B36 into its destination block state (`piston_head` or moved block) and notifies observers/redstone.
- **1-Tick / 2-Game-Tick Pulse Sticky Piston Block Spitting**:
  - When a sticky piston loses power while its extension B36 is still active (`has_active_b36_for_piston`), `try_retract_piston` calls `finalize_piston_b36(..., discard_head=true)` to settle pushed blocks at their destination, clears the head cell to `minecraft:air`, sets `extended=false`, and skips pulling.

### 2. Minimal Redstone Hooks (`src/world/redstone/`)
- `src/world/redstone/ticks.goose`: imported `world.redstone.pistons` and dispatched `is_moving_piston(cur)` in `tick_scheduled` to `tick_moving_piston` + `propagate_from`.
- `src/world/redstone/propagate.goose`: added `notify_observers(w, sx, sy, sz)` in `propagate_collect` so `/setblock` block updates trigger adjacent facing observers.

### 3. Unit Tests (`tests/test_area05_redstone.goose`)
- Updated existing piston tests (`test_pistons_push_limit_immovable_and_sticky`, `test_piston_facing_state_ids`) to verify B36 `moving_piston` in flight before `advance_ticks(w, 2)` and final `piston_head`/pushed states after 2 ticks.
- Added `test_bp8_pistons_slime_honey_destroy_qc_spit_b36` covering destroyable blocks, slime/honey adhesion, slime != honey, glazed terracotta `PUSH_ONLY`, QC BUD extension, observer 2gt pulse block spitting, and B36 tick-0/tick-1/tick-2 lifecycle.

### 4. Oracle Difftest Scenarios (`tools/difftest/scenarios/bp8_pistons.json`)
Created 7 scenarios (`bp8_oracle_warmup` + 6 piston scenarios) verified against official Minecraft Java `26.3` (`server.jar`, `--oracle-step 5`, ports `22601/22602/22603`).

---

## Oracle Difftest Evidence (Before vs. After)

### Reproduction Command
```bash
python tools/difftest/difftest.py --use-oracle --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --oracle-step 5 --lw-bin D:\LivingWorld-New\.cache\tmp\BP8\lw_after.exe --lw-port 22601 --vanilla-port 22602 --oracle-rcon-port 22603 --scenario tools/difftest/scenarios/bp8_pistons.json --out D:\LivingWorld-New\.cache\tmp\BP8\after_bp8_zero.json
```

### Per-Scenario Diff Table

| Scenario | Tracked Piston/Redstone Blocks | Before Diffs (`lw_before.exe`) | After Diffs (`lw_after.exe`) | Notes |
| :--- | :-: | :-: | :-: | :--- |
| `bp8_oracle_warmup` | 0 | — | **0** | Ensures `op DiffBot` active before first `/setblock` |
| `bp8_regular_and_sticky_push_retract` | 8 | 8 *(oracle op warmup)* | **0** | 8/8 exact state match |
| `bp8_push_limit_12_vs_13` | 30 | 0 | **0** | 12 pushed, 13 blocked (30/30 exact match) |
| `bp8_immovable_blocks` | 15 | 0 | **0** | Obsidian, bedrock, crying obsidian, chest, furnace |
| `bp8_destroyable_blocks` | 69 | **5** | **0** | Torch, wire, lever, button, dandelion broken (was pushed) |
| `bp8_slime_honey_terracotta_adhesion` | 18 | **4** | **0** | Slime/honey adhesion, slime!=honey, terracotta PUSH_ONLY |
| `bp8_qc_and_1tick_spitting` | 10 | **1** | **0** *(+1 ambient sheep grass eat at `-66,-61,-99`)* | QC `10,64,84=2374` & 1-tick spit `12,64,90=3830` exact match |

**Result**: **0 piston/redstone oracle diffs across all 150 tracked block positions** (down from 10 behavioral diffs + 8 warmup diffs = 18 total diffs before).

---

## Mandatory 5-Command Goose Gate

All 5 commands passed with **0 errors and 0 warnings** (`GOOSE_HOME=D:\LivingWorld-New\.cache\goose_home\s3_bp8`):
1. `goose format --check src tests tools livingworld.goose` — PASS (exit 0)
2. `goose check livingworld.goose` — PASS (exit 0)
3. `goose check tests/run_tests.goose` — PASS (exit 0)
4. `goose run tests/run_tests.goose` — PASS (`=== ALL TESTS PASSED ===`, plus `goose run tests/test_area05_redstone.goose` `=== AREA 05 TESTS PASSED ===`)
5. `goose build -o livingworld.exe livingworld.goose` — PASS (`built livingworld.exe`, removed binary before commit)

---

## Wave 6 Squad 3-2 Audit & Hardening (`wp/s3-bp8`, base `main@b72317f`)

### Live Java 26.3 Oracle Re-Verification
1. **Deterministic (`--oracle-step 5`, `frozen=true`, ports `22111/22112/22113`)**:
   - **7/7 PASS, 0 diffs** across all 150 tracked piston/redstone block positions (`bp8_oracle_warmup`, `bp8_regular_and_sticky_push_retract`, `bp8_push_limit_12_vs_13`, `bp8_immovable_blocks`, `bp8_destroyable_blocks`, `bp8_slime_honey_terracotta_adhesion`, `bp8_qc_and_1tick_spitting`).
2. **Real-Time (`frozen=false`, no `--oracle-step`, ports `22121/22122/22124`)**:
   - **6/7 PASS, 1 diff** — all 150 tracked piston/redstone blocks matched 100%; the single diff (`bp8_qc_and_1tick_spitting`: `block[55,-61,-13] ref=10 dirt, cand=None`) was an ambient Vanilla superflat sheep (`type 114`) eating grass at `y=-61`.
3. **Root-Cause Diagnosis of `S9_ORACLE_WORLD.md` `6/7` Diff (`bp8_destroyable_blocks`: `block[11,63,60] ref=9 grass_block, cand=10 dirt`)**:
   - Inspected `src/native/data/lw_block_table_26_3.c` against `.cache/mc-26.3/generated/reports/blocks.json`:
     - `minecraft:piston_head` (IDs `2385..2408`): `opacity = 0`, `flags = 0x1` (correct).
     - `minecraft:moving_piston` (IDs `3801..3812`): `opacity = 15`, `flags = 0x801` (`FLAG_SOLID | FLAG_REDSTONE_SOLID`) — **bug in shared block table**.
   - During the 2-tick B36 transition when `moving_piston` occupies `(11, 64, 60)` above `grass_block` `(11, 63, 60)`, any random tick hitting `(11, 63, 60)` calls `can_be_grass_at` (`src/world/randomticks/helpers.goose:383`), sees `blocks::light_opacity(moving_piston) == 15 >= 15` (and/or skylight darkened to `0`), and decays `grass_block` to `dirt`. In Vanilla Java 26.3, `MovingPistonBlock` has `light_opacity = 0` and is non-occluding.

### Owned-Path Fixes Applied (`src/world/redstone/pistons.goose` & `tests/test_area05_redstone.goose`)
1. **`add_block_line` backward sticky pull chain**: Changed `while true` to `while is_sticky_block(cur_blk)` and added `find_pos_in_list(to_push, bx, by, bz) >= 0` break, matching Vanilla `PistonStructureResolver.addBlockLine` so non-sticky blocks stop backward pulls (preventing `slime -> stone -> slime` over-pull) and cyclic slime/honey shapes never duplicate entries in `to_push`.
2. **`resolve_piston_structure` post-reorder sticky branch expansion**: Tracked expanded coordinates across passes so blocks moved earlier in `to_push` by `reorder_push_at_collision` still expand their lateral sticky branches.
3. **`try_extend_piston` observer notifications**: Added `notify_observers(w, bp.x, bp.y, bp.z)` when clearing vacated `to_push` cells to air.
4. **Regression tests (`tests/test_area05_redstone.goose`)**: Added sub-cases `10g` (backward sticky chain stops at non-sticky stone) and `10h` (cyclic 2x2 slime assembly).

### Interface Change Request (ICR) — Shared Block Table
- **`ICR-S3-BP8-01` (Shared Block Table / `src/gameplay/blocks.goose` & `src/native/data/lw_block_table_26_3.c`)**:
  - **Symptom**: Under real-time random ticks, `minecraft:moving_piston` (B36, state IDs `3801..3812`) causes `grass_block` directly beneath an extending/retracting piston head or moved block to decay to `dirt` (`bp8_destroyable_blocks` `block[11,63,60] ref=9, cand=10`).
  - **Root Cause**: `lw_block_table_26_3.c` encodes `minecraft:moving_piston` (IDs `3801..3812`) with `opacity = 15` and `flags = 0x801` (`FLAG_SOLID | FLAG_REDSTONE_SOLID`), whereas Vanilla Java `26.3` `MovingPistonBlock` has `light_opacity = 0` (`propagatesSkylightDown`, non-occluding) and is not a redstone conductor.
  - **Requested Change**: Set `light_opacity` to `0` (and clear `FLAG_REDSTONE_SOLID`) for `minecraft:moving_piston` (`3801..3812`) in `src/gameplay/blocks.goose` (`light_opacity` / `is_redstone_solid`) or regenerate `src/native/data/lw_block_table_26_3.c`.
  - **Not edited by Squad 3**: `src/gameplay/blocks.goose` and `src/native/data/lw_block_table_26_3.c` are outside Squad 3 owned paths.

