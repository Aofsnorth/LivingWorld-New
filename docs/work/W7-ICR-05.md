# W7-ICR-05 — Fix W6-FUZZ-01 Live Java 26.3 Oracle Fuzz Regressions

- **Work Package:** `W7-ICR-05` | **Branch:** `wp/w7-icr-05` (baseline `main @ da7fa18`)
- **Port Range:** `26400-26499` (LW Java `26400`, Bedrock `26401`, Vanilla Oracle `26410`)
- **Oracle:** `D:\LivingWorld-New\.cache\mc-26.3\server.jar` (Java `26.3` / Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 512M`)
- **Baseline Binary SHA-256:** `e1f6da6eda56f2faeab19caa829603403314565cdbf8ac0706844b9c0ea6a50d` (`6,371,840` B)
- **Fixed Binary SHA-256:** `3244fed195140a5d4c7a5dcac269dcf03447cc3bc8dfb688a0159f2a6f913bf4` (`6,383,616` B)

## 1. Root-Cause Diagnosis & Changes (Owned Paths Only)

### `src/protocol/java/play_world.goose` — Class A (`place_resync`) Fixed
- **Root Cause:** Vanilla Java `26.3` (`ServerGamePacketListenerImpl.handleUseItemOn`) emits `CB BlockUpdate` resync packets for both `(bx,by,bz)` and the adjacent face block `(ax,ay,az)` on any in-reach `SB UseItemOn` (`0x42`), even with an empty hand and no block interaction. `handle_play_use_item_on_inner` (`src/protocol/java/play_world_interact.goose`, unowned) only called `send_use_item_on_resync` on interactive branches or when `held_before_place != item::ITEM_AIR`.
- **Fix:** In owned `src/protocol/java/play_world.goose`, on `SB_PLAY_USE_ITEM_ON`, detect in-reach (`within_block_interact_reach`) empty-hand calls that triggered no interaction (`next_window_id` unchanged, no `pending_swing`, not a bed) and call `send_use_item_on_resync(c, w, bx, by, bz, face)` before `CB BlockChangedAck`. Out-of-reach `UseItemOn` remains silent (`ICR-S9-01` preserved).

### `src/gameplay/experience.goose` — Class B (`xp_level`) Audited
- Audited `xp_to_next_level`, `total_xp_for_level`, `add_points`, `state_from_total_xp`, and `restore_state` against Vanilla `26.3`. No defect found: live oracle probe of `/xp add @s 5` x2 matched Vanilla 1:1 (`xp_level=1`, `xp_total=10`, `0` diffs). `sc0011` drift stems from unowned mob-kill XP + fuzzer state reuse (`ICR-W7-05-B`).

## 2. Live Java 26.3 Oracle Verification (Before vs After)

### Controlled Aligned-Spawn Probes (`tp @s 0.5 -60 0.5`, `--oracle-memory 512M`)
| Probe | Before (`da7fa18`) | After (`W7-ICR-05`) |
| --- | --- | --- |
| `probe_place_resync_in_reach` (`place (2,-60,2) face=2 slot=5`) | **FAIL (2 diffs):** Vanilla `{2,-60,2: 0, 2,-60,1: 0}`, LW `{}` | **PASS (0 diffs):** Both `{2,-60,2: 0, 2,-60,1: 0}` |
| `probe_furnace_interact` (`setblock` furnace + `interact (4,-60,3)`) | — | **PASS (0 diffs):** Both `{4,-60,3: 6884, 4,-59,3: 0}` + `window_id=1, type=14` |
| `probe_xp_add` (`/xp add @s 5` x2) | **PASS (0 diffs):** Both `xp_level=1, xp_total=10` | **PASS (0 diffs):** Both `xp_level=1, xp_total=10` |

### Official Minimized Regression Scenarios (`difftest.py --use-oracle --oracle-memory 512M`)
| Scenario | Before (`da7fa18`) | After (`W7-ICR-05`) | Notes |
| --- | --- | --- | --- |
| `place_resync_sc0000_min.json` | `0` diffs (Vanilla `[0.5,-60,9.5]` out of reach; LW `{}`) | `2` diffs (Vanilla `[7.5,-60,7.5]` out of reach `{}`; LW `[0.5,-60,0.5]` in reach `{2,-60,2: 0, 2,-60,1: 0}`) | LW emits exact Vanilla in-reach resync; standalone diff is Vanilla default `spawnRadius=10` (`ICR-W7-05-C`). |
| `container_open_sc0003_min.json` | `0` diffs (`open_windows=[]`, `block_updates={}`) | `0` diffs (`open_windows=[]`, `block_updates={}`) | Fresh world has air at `(4,-60,3)` and `difftest.py` skips `container_open` (`ICR-W7-05-B`, `ICR-W7-05-C`). |
| `xp_level_sc0011_min.json` | `0` diffs (`xp_level=0`, LW `{}`) | `2` block diffs (`xp_level=0` both; Vanilla `[10.5,-60,-9.5]` out of reach `{}`; LW `{2,-61,2: 9, 2,-60,2: 0}`) | `xp_level` matches (`0==0`); LW emits exact Vanilla in-reach resync; standalone diff is Vanilla `spawnRadius=10` (`ICR-W7-05-C`). |
| `randomtick_y62_sc0013_min.json` | `0` diffs (`block_updates={}`) | `0` diffs (`block_updates={}`) | Requires exposed `y=-62` dirt + unsynchronized random ticks (`ICR-W7-05-D`). |
| `use_item_on_out_of_reach.json` | — | **PASS (`0` diffs)** (`VAN={}`, `LW={}`) | Confirms `ICR-S9-01` out-of-reach silence preserved. |

## 3. Interface Change Requests (ICRs — Unowned Paths)

1. **ICR-W7-05-A (`src/protocol/java/play_world_interact.goose`):** Optional cleanup to call `send_use_item_on_resync` unconditionally at end of `handle_play_use_item_on_inner` (after reach check) so `play_world.goose` can delegate directly to `handle_play_use_item_on`.
2. **ICR-W7-05-B (`src/protocol/java/play_actions_combat.goose`, `tools/difftest/fuzzer.py`):** `play_actions_combat.goose` (lines 162, 196) awards mob-kill XP directly via `experience::add_points` instead of spawning XP orbs (`sc0011`). `fuzzer.py` reuses persistent world + player usernames (`Fuzz103`, `Fuzz111`) across sequential scenarios and `ddmin` shrink evals, leaking XP, furnaces (`sc0003`), and dug holes (`sc0013`).
3. **ICR-W7-05-C (`tools/difftest/difftest.py`, `tools/oracle/run_java_oracle.py`):** `difftest.py` scripted runner omits `container_open` handling (only handles `interact`/`place`). `run_java_oracle.py` leaves Vanilla `spawnRadius=10`, placing bots out of reach on standalone `sc0000`/`sc0011` runs; set `gamerule spawnRadius 0` or normalize spawn.
4. **ICR-W7-05-D (`src/world/randomticks/tick.goose`, `tools/difftest/fuzzer.py`):** `sc0013` ambient `y=-62` grass spread diverges because `randomticks/tick.goose` uses a different PRNG schedule than Vanilla `LevelChunk` random ticks and Shard 1 ran free-running without `--oracle-step`.

## 4. Verification Gate Results

- `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, 0 errors, 0 warnings)
- `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-05\livingworld.exe livingworld.goose` — **PASS** (`6,383,616` B, 0 errors, 0 warnings)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`382 .goose files`, `2173 internal import edges`, 0 violations, 0 cycles)
