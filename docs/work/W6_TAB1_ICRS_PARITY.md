# Wave 6 — Worker Tab #1 (`W6-Tab1-ICRs-Parity`) Consolidated Report

- **Baseline**: `main @ c0cff80`
- **Execution**: 10 disjoint WPs delegated across 2 throttled batches of 5 (<= 2 concurrent Java 26.3 `--oracle-memory 512M` JVMs and <= 2 concurrent Goose builds on 16 GB RAM host).
- **Status**: **10/10 WPs completed**, all **5/5 Goose gates PASS** (0 errors, 0 warnings), strictly owned paths only, all **10/10 queued** in `tools/cli/merge_queue.py`.

## Summary Table

| WP | Branch | Commit SHA | Oracle / Verification Results (Before -> After) | 5 Goose Gates | Open ICRs / Follow-Ups |
| --- | --- | --- | --- | --- | --- |
| **W6-ICR-01** | `wp/w6-icr-01` | `6cf7dbf` | `cg4_brewing_stand_in_reach`: 0/1 (1 diff) -> 0/1 (1 diff) | 5/5 PASS | **ICR-W6-01A** (blocker): 3-line `MENU_TYPE_BREWING_STAND` dispatch in unowned `play_actions_containers.goose`; **ICR-W6-01B**: persist brewing stands in `container::Store` |
| **W6-ICR-02** | `wp/w6-icr-02` | `ad4b723` | `cg5_crafting_table_and_crafter`: 0/1 (1 diff) -> 0/1 (1 diff) | 5/5 PASS | **ICR-W6-02A** (blocker): 5-line `is_crafter(blk)` dispatch in unowned `src/world/redstone/propagate.goose` Phase 4; **ICR-W6-02B**: `ticks.goose` crafting reset |
| **W6-ICR-03** | `wp/w6-icr-03` | `be1556c` | `cg6_storage_containers_and_hopper`: 0/1 (1 diff) -> **1/1 (0 diffs)** | 5/5 PASS | **ICR-W6-03-A**: 1-line `close_open_barrel_for_conn` call in unowned `play_actions.goose` (`SB_PLAY_CONTAINER_CLOSE`) & disconnect cleanup |
| **W6-ICR-04** | `wp/w6-icr-04` | `132dd8b` | `bp8_pistons`: **7/7 (0 diffs)** -> **7/7 (0 diffs)**; `bp11_devices`: 5/8 (10 diffs) -> **6/8 (9 diffs)**; `gen_registries` + `lw_block_table_26_3.c` regenerated (`6/6` tests PASS) | 5/5 PASS | **ICR-BP11-04** (`container/types.goose`, `server_loop.goose` persistent Hopper/Dispenser); **ICR-W6-BP11-WARMUP** (8 `op DiffBot` warmup diffs); **ICR-W6-BP11-IRONDOOR** (1 air-resync diff in `play_world.goose`) |
| **W6-PHYS-01** | `wp/w6-phys-01` | `7195dc8` | `bp2_fluids`: 1/6 (2,438 diffs) -> **4/6 (234 diffs, -90.4%)**; `bp3_fire`: **4/4 (0 diffs)**; `core_scenarios` lava `(10,64,4)`: obsidian matches, 5 waterfall tick-jitter diffs | 5/5 PASS | **ICR-1** (blocker for 6/6 `bp2_fluids`): unowned `src/world/fluid_flow.goose::slope_distance_bfs` off-by-one (`qdist[0]=1->0`, `bool[81]->bool[121]`) |
| **W6-PHYS-02** | `wp/w6-phys-02` | `76d0f52` | `bp4_bp5_crops`: 509 -> **52 diffs (-89.8%)**, 0 expect fails; `bp6_env_randomticks`: 327 -> **37 diffs (-88.7%)**, 0 expect fails | 5/5 PASS | **ICR-W6-PHYS-02-01** (pre-op `DiffBot` in `ops.json`); **ICR-02** (`grass_block[snowy]` sync); **ICR-03** (`environment.goose` absent on main, RNG stream parity); **ICR-04** (`falling.goose` pop cane/cactus) |
| **W6-HYGIENE-01** | `wp/w6-hygiene-01` | `4d7948a` | Replaced **5** owned `Edition.Java` branches with `combat::is_bedrock_mechanics()`; `test_area02_bedrock_protocol.goose`: FAIL -> **PASS**; `check_deps.py`: 0 violations | 5/5 PASS | **ICR-W6-HYGIENE-01-1**: 8 remaining branches in unowned `vitals_env.goose`/`vitals_spawn.goose` via `types.goose:290-300`; **ICR-W6-HYGIENE-01-2**: restore `PLAYER_PERM_OPERATOR` `0x04` in `bedrock_packets/handshake.goose:138` |
| **W6-TESTS-01** | `wp/w6-tests-01` | `041dd2d` | Audited 42 unwired standalone suites; wired **40/42** into `run_ci.py`; `run_ci.py`: **52/52 PASS (0 FAIL)** | 5/5 PASS | 2 failing suites on `c0cff80` left unwired: `test_area02_bedrock_protocol.goose:1102` (fixed in `W6-HYGIENE-01`) and `test_area06_containers.goose:292` (anvil pure-rename `too_expensive`) |
| **W6-MEM-01** | `wp/w6-mem-01` | `3776ef4` | `PlayerSkinData` pool (`skin_slot`, target `1,301 B` vs `28,021 B`, **-95.4%**); `lw_net.c` thread-local deflate scratch: **3 mallocs (393,216 B) -> 0 mallocs (0 B)** | 5/5 PASS | Protocol callsite ICR (5 unowned files in `src/protocol/`) to switch to `Manager.skins[skin_slot]` and remove 13 legacy inline skin/cape fields |
| **W6-COV-01** | `wp/w6-cov-01` | `4e2f36b` | `difftest.py` burst pacing: 52-cmd burst **4/4 (0 diffs, 0 resets)**; `runtime_coverage.py`: **10/10** remaining registries decoded (`42/42` unit tests, 0 rejections, 7/7 fail-closed) | 5/5 PASS | **ICR-W6-COV-01-01**: update `tools/difftest/test_runtime_coverage.py:239` `level_particles` test vector to MC 26.3 layout + add permanent unit tests |

## Recommended Merge & Follow-Up Order for Orchestrator

1. Merge all 10 queued branches cleanly (all file ownership sets are strictly disjoint).
2. Wire the 3 tiny cross-WP follow-up ICRs on `main` post-merge:
   - `play_actions_containers.goose`: 3-line `MENU_TYPE_BREWING_STAND` dispatch (`W6-ICR-01` -> closes `cg4` to 0 diffs).
   - `src/world/redstone/propagate.goose`: 5-line `is_crafter(blk)` dispatch (`W6-ICR-02` -> closes `cg5` to 0 diffs).
   - `src/world/fluid_flow.goose::slope_distance_bfs`: `qdist[0]=0` & `bool[121]` (`W6-PHYS-01` -> closes `bp2_fluids` from 4/6 to 6/6, 0 diffs).
   - Re-wire `test_area02_bedrock_protocol.goose` into `run_ci.py` once `W6-HYGIENE-01` and `W6-TESTS-01` are both merged.
