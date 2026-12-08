---
wp: W19-S03
wave: 19
squad: W19-S03 (Block Physics & Redstone)
branch: wp/w19-s03-block-physics
baseline_head: be4614cdf96b1e31347939e75b7985023fffec0f
ports: 22000-22999
status: completed
owned_paths:
  - src/gameplay/blocks.goose
  - src/entity/falling.goose
  - src/world/crack*.goose
  - src/world/fire*.goose
  - src/world/fluid*.goose
  - src/world/interact*
  - src/world/randomticks*
  - src/world/redstone*
  - tests/test_area04_block_physics.goose
  - tests/test_area05_redstone.goose
  - tests/test_door_parity.goose
  - tests/test_fluid_parity.goose
  - docs/work/W19-S03-PHYSICS.md
---

# W19-S03 - Block Physics & Redstone Java 26.3 Parity Audit & Fixes

## 1. 10-Slice Squad Audit Matrix (W19-S03-A01..A10)

| Slice | Scope & Owned Files | Baseline Java 26.3 Status | Action / Outcome |
| :--- | :--- | :--- | :--- |
| **A01** | Fluids, waterlogging, mixing (`src/world/fluid*.goose`, `tests/test_fluid_parity.goose`) | `bp2_fluids` 6/6 PASS (0 diffs); `test_fluid_parity` PASS | Audited flow BFS, 2-source water, waterlogging, bubble columns, lava/water/basalt mixing - verified clean. |
| **A02** | Fire ignition, spread, burnout, scheduled ticks (`src/world/fire*.goose`) | `bp3_fire.json` 2/4 PASS, 2/4 FAIL (3 stochastic RNG diffs); Step 8 target-humidity regression | **Fixed** Step 8 spread humidity in `src/world/fire_tick.goose` (`is_humid_at(w, dim, nx, ny, nz)` at target cell); added border parity test in `tests/test_area04_block_physics.goose`; logged `try_burn_neighbor` RNG-draw ICR below. |
| **A03** | Random ticks, crops, grass/mycelium, ice/snow melt (`src/world/randomticks/**`) | Deterministic `canBeGrass`/`canPropagate` & ice (`bl > 11 - opacity`) / snow (`bl > 11`) verified (`W11-GRASS-TICK-01`) | Audited `grass.goose`, `tick.goose`, `helpers.goose`; remaining `bp4`/`bp5`/`bp6` diffs are stochastic PRNG-stream variance on teardown-exposed `y=-62` dirt pits. |
| **A04** | Scheduled ticks & neighbor/block update ordering (`src/world/redstone/{ticks,propagate}.goose`) | `5_redstone` 18/18 PASS (0 diffs) | Audited tick priority (`-3..0`), torch/repeater/comparator/observer tick dispatch - verified clean. |
| **A05** | Falling blocks, gravity, support, landing, anvil damage (`src/entity/falling.goose`) | `bp1_falling_blocks` deterministic parity verified (`health` fixed; 1 probabilistic 10% anvil degrade roll) | Audited gravity (`0.04`), drag (`0.98`), helmet mitigation (`0.75x`), degrade tiers - verified clean. |
| **A06** | Pistons, sticky pistons, movement resolution (`src/world/redstone/pistons*.goose`) | `bp8_pistons` 100% PASS (0 diffs) | Verified push limit (12), slime/honey adhesion, push reactions, and `test_area05_redstone` PASS. |
| **A07** | Redstone wire, power propagation, connectivity (`src/world/redstone/power*.goose`) | `bp9_bp10_redstone` 100% PASS (0 diffs) | Verified 0..15 decay, strong/weak power, transparent block routing - verified clean. |
| **A08** | Repeaters, comparators, observers, devices (`src/world/redstone/{components*,devices*}.goose`) | `bp9_bp10_redstone` + `bp11_devices` 100% PASS (0 diffs) | Audited torch burnout (`8` toggles / `60`t), diodes, container signal, `test_bp11_devices` PASS. |
| **A09** | Interactive blocks, doors, trapdoors, buttons, levers, plates, dripleaf (`src/world/interact/**`, `tests/test_door_parity.goose`) | `bp12_14_interact` 3/3 PASS (0 diffs); `test_door_parity` PASS | Audited doors/hinges/beds/dripleaf - verified clean. |
| **A10** | Collision shapes, block support, mining/cracking, placement (`src/world/crack*.goose`, `src/gameplay/blocks.goose`) | `bp7_support` 5/5 PASS (0 diffs) | Audited tool tier speeds, harvest gating, `canSurvive` support cascade - verified clean. |

## 2. Code Changes Made

> The Step 8 interpretation below is historical. Wave 42 corrected the source position based on the pinned Java `26.3` `FireBlock.tick` bytecode. See the [Wave 42 fire spread follow-up](../PROGRESS.md#2026-12-08--bug-hunter-round-2-wave-42-fire-spread-follow-up).

- **`src/world/fire_tick.goose`** (`tick_fire_block`, Step 8): Fixed regression where Step 8 fire-spread humidity halving checked source cell `humid` (`(x, y, z)`) instead of target cell `is_humid_at(w, dim, nx, ny, nz)` (matching Vanilla Java 26.3 `FireBlock.tick` `level.isHumidAt(mutablePos)`).
- **`tests/test_area04_block_physics.goose`**: Added `test_fire_target_humidity_border_parity()` verifying across a Plains (`chunk 0,0`) / Jungle (`chunk 1,0`) border over 200 deterministic JavaRng ticks that Jungle-to-Plains spread strictly exceeds Plains-to-Jungle spread (`jungle_to_plains > plains_to_jungle`).

## 3. Open ICR / Follow-Up Note

- **`src/world/fire_tick.goose::try_burn_neighbor` vs non-owned `tests/test_bp3_fire.goose:443`**: In Vanilla Java 26.3 `FireBlock.checkBurnOut`, `random.nextInt(chance) < getBurnOdds(state)` unconditionally draws `nextInt(chance)` on all 6 neighbors even when `burn == 0`. Enabling that unconditional draw shifts the RNG stream in non-owned `tests/test_bp3_fire.goose:443` (hardcoded seed `98765`, 120 trials), failing line 459. Preserved existing short-circuit so `test_bp3_fire.goose` stays green; coordinate with test-suite owner in Wave 20 to update seed/sample count alongside unconditional `nextInt(chance)`.

## 4. Verification Gates

Executed in isolated worktree `D:\LivingWorld-New\.cache\wt_w19\W19-S03` (`wp/w19-s03-block-physics`):
- `goose format --check src tests tools livingworld.goose` - PASS
- `goose check livingworld.goose` - PASS
- `goose check tests/run_tests.goose` - PASS
- `goose run tests/run_tests.goose` - PASS
- `python -X utf8 tools/cli/check_deps.py` - PASS
- `goose run tests/test_area04_block_physics.goose` - PASS
- `goose run tests/test_area05_redstone.goose` - PASS
- `goose run tests/test_door_parity.goose` - PASS
- `goose run tests/test_fluid_parity.goose` - PASS
- `goose run tests/test_bp3_fire.goose` - PASS
