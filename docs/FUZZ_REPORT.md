# LivingWorld-New Differential Fuzzing Report

- **Generated (UTC):** `2026-12-01T01:58:00Z`
- **Candidate Binary:** `livingworld.exe` (`ae2416e`, `5,400,576` B, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`)
- **Official Java Oracle:** `.cache/mc-26.3/server.jar` (Java `26.3` / Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Fleet Ports Used:** `28300–28799` (isolated per shard)

## 1. Fleet Summary (`1,020` Scenarios, `5,100,000` Ticks, `30,320` Actions)

| Track | Mode | Shards | Seeds | Scenarios | Passed | Divergent / Failed | Ticks | Actions | Action Categories | Elapsed |
| --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet** | `livingworld-only` (`--shrink --reuse-session`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `30,000` | `9 / 9` | `7.18s` wall (`26.83s` CPU) |
| **Live Oracle Diff Fleet** | `oracle-diff` (`--use-oracle --shrink`) | 4 | `91501, 92501, 93501, 94501` | `20` | `0` | `20` *(all minimized)* | `100,000` | `320` | `9 / 9` | `198.22s` wall (`392.89s` CPU) |
| **High-Rate Burst Stress** | `livingworld-only` (`200` act/sc, `1ms` delay) | 1 | `1025837456` | `10` | **`10`** | **`0`** | `50,000` | `2,000` | `9 / 9` | `33.32s` |
| **TOTAL** | **Mixed** | **9** | — | **`1,030`** | **`1,010`** | **`20` *(2 root classes)*** | **`5,150,000`** | **`32,320`** | **`9 / 9`** | — |

## 2. Prior Fuzz Regressions — Live Oracle Re-Verification

| Regression Scenario | Prior Status (`c520eb68...`) | Current Status (`159a5d3f...`) | Evidence |
| --- | --- | --- | --- |
| `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` | FAIL (rapid reconnect login timeout) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `50/50` rapid-reconnect stress PASS |
| `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` | FAIL (TCP socket close under burst) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `10/10` 200-action burst PASS |

## 3. Newly Minimized Live Oracle Divergences & Filed WPs/ICRs

All 20 live `--use-oracle --shrink` divergences minimized cleanly from `16 -> 1` or `16 -> 2` steps (4–11 evals) and collapsed into **2 reproducible root causes**:

1. **`ICR-S9-01` — Missing Reach-Distance Check on `UseItemOn` (`0x42`) & Remote Container Open**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json` (`16 -> 1` step, `6` shrink evals; deterministic `2/2` diffs on live oracle).
   - **Root Cause:** From superflat spawn `(0.5, -60.0, 0.5)`, sending SB `UseItemOn` targeting `(1, 64, 1)` or `(3, 64, 3)` (~124 blocks away) is silently ignored by Vanilla Java `26.3`, whereas LivingWorld emits `BlockUpdate(0)` (air) and opens chests/furnaces (`open_windows` type `2`/`14`).
   - **Target Owner:** Squad 6 / Squad 8 (`src/protocol/java/play_actions.goose` / `play_world.goose` interaction reach check `<= 6.0` blocks).
2. **`ICR-S9-02` — Remote `/setblock` Out-of-View `BlockUpdate` Broadcast**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json` (`16 -> 1` step, `4` shrink evals).
   - **Root Cause:** Executing `/setblock 3 64 3 minecraft:furnace` from `y=-60` causes LivingWorld to emit `BlockUpdate` (`6884`) where Vanilla Java `26.3` suppresses/batches the update differently in the initial snapshot window.
   - **Target Owner:** Squad 6 / Squad 8 (`src/command/` & `src/protocol/java/play_world.goose`).

## 4. Stability Fleet Action Coverage (`1,000` Scenarios, `30,000` Actions)

| Category | Shard 1 (`91001`) | Shard 2 (`92001`) | Shard 3 (`93001`) | Shard 4 (`94001`) | Total |
| --- | ---: | ---: | ---: | ---: | ---: |
| `chat_commands` | 1,384 | 1,418 | 1,409 | 1,406 | **5,617** |
| `container` | 1,376 | 1,358 | 1,359 | 1,368 | **5,461** |
| `sprint_sneak` | 952 | 929 | 907 | 894 | **3,682** |
| `block_break_place` | 926 | 887 | 938 | 899 | **3,650** |
| `movement` | 844 | 849 | 839 | 869 | **3,401** |
| `entity_interaction` | 681 | 686 | 661 | 654 | **2,682** |
| `hotbar_switch` | 469 | 453 | 464 | 478 | **1,864** |
| `jump` | 442 | 459 | 469 | 474 | **1,844** |
| `item_use` | 426 | 461 | 454 | 458 | **1,799** |
| **TOTAL** | **7,500** | **7,500** | **7,500** | **7,500** | **30,000** |
