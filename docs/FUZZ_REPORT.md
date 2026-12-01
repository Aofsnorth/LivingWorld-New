# LivingWorld-New Differential Fuzzing Report

- **Generated (UTC):** `2026-12-01T17:29:44Z`
- **Candidate Binary (`c0cff80`):** `livingworld.exe` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`, `5,924,864` B, SHA-256 `9e33f0df8f564aa63b04477585f392e8de4abbd0534687f735750110a701f5fa`)
- **Stability Fleet Ports Used (`W6-FUZZ-03`):** `25200–25231` (isolated per shard within `25200–25239`)
- **Historical Oracle Reference (`ae2416e`):** `.cache/mc-26.3/server.jar` (Java `26.3` / Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`; not re-launched in `W6-FUZZ-03` LivingWorld-only sweep)

## 1. Latest Stability Fleet Summary (`c0cff80` — `1,000` Scenarios, `5,000,000` Ticks, `200,000` Actions)

| Track | Commit | Mode | Shards | Seeds | Scenarios | Passed | Crashes / Failed | Ticks | Actions | Action Categories | Elapsed |
| --- | :---: | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet (`W6-FUZZ-03`)** | `c0cff80` | `livingworld-only` (`--shrink --reuse-session --step-delay 0`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `200,000` | `9 / 9` | `6.813s` wall (`26.342s` CPU) |

### Per-Shard Breakdown & SHA-256 Provenance (`c0cff80`)

All raw shard summaries and Markdown reports were written to the isolated scratch directory (`.cache/tmp/lw/W6-FUZZ-03/`, uncommitted) and hashed for provenance:

| Shard | Seed | Ports (Java/Bedrock) | Scenarios | Passed | Failed | Ticks | Actions | Elapsed | Summary JSON SHA-256 | Shard Report MD SHA-256 |
| ---: | ---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | `91001` | `25200 / 25201` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `6.593s` | `d564c082b5157c2fa3cf5e63e300b7c177919a75731577018117ec4543038b69` | `8c83329e37c36a698840d1d81aae5074442418016983e0a42c63e33627bff323` |
| 2 | `92001` | `25210 / 25211` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `6.562s` | `28689d3d2e9f935acae7ebc11e106d58fb7dc5d6f1613307578fd57d55f1f726` | `5d9cea72911e18aa0be08fa6c59c8b5288ce256707f7e1fac7aaa5ce20dbfc71` |
| 3 | `93001` | `25220 / 25221` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `6.609s` | `a7b4ee42b4ccfa31210cfc2e8b4ba2461efa158efe7b2cee237d500c5711673d` | `cd251439ca4687200be38ab3538fecaf631f3ec264a8426496aa7213deca64b6` |
| 4 | `94001` | `25230 / 25231` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `6.578s` | `5c9a8e7a1699a811ecee95a3cc497ae4751189be5846824c5bc7d4736cf37d3f` | `4bea97271e93e71166dacdb2e56f90eedd9aae15de14b24ba4bae34e2caa8e2d` |
| **TOTAL** | — | **`25200–25231`** | **`1,000`** | **`1,000`** | **`0`** | **`5,000,000`** | **`200,000`** | **`6.813s` wall** | **Aggregated `fleet_summary_c0cff80.json`:** `00d08d60b074057f843790ef927b061fe8bcb550f25090aeec2ca2e25f152bcb` | — |

## 2. Stability Fleet Action Coverage (`c0cff80` — `1,000` Scenarios, `200,000` Actions)

| Category | Shard 1 (`91001`) | Shard 2 (`92001`) | Shard 3 (`93001`) | Shard 4 (`94001`) | Total |
| --- | ---: | ---: | ---: | ---: | ---: |
| `container` | 8,838 | 8,958 | 9,024 | 8,707 | **35,527** |
| `movement` | 8,284 | 8,320 | 8,245 | 8,293 | **33,142** |
| `chat_commands` | 6,310 | 6,443 | 6,324 | 6,484 | **25,561** |
| `sprint_sneak` | 5,983 | 5,885 | 5,850 | 5,917 | **23,635** |
| `block_break_place` | 5,910 | 5,827 | 5,905 | 5,900 | **23,542** |
| `entity_interaction` | 5,692 | 5,734 | 5,761 | 5,852 | **23,039** |
| `jump` | 3,072 | 2,946 | 2,958 | 2,953 | **11,929** |
| `hotbar_switch` | 2,951 | 2,940 | 2,972 | 2,983 | **11,846** |
| `item_use` | 2,960 | 2,947 | 2,961 | 2,911 | **11,779** |
| **TOTAL** | **50,000** | **50,000** | **50,000** | **50,000** | **200,000** |

## 3. Historical Baseline Runs (`ae2416e` — `2026-12-01T01:58:00Z`)

Preserved for continuity (Candidate `ae2416e`, `5,400,576` B, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`, ports `28300–28799`):

| Track | Mode | Shards | Seeds | Scenarios | Passed | Divergent / Failed | Ticks | Actions | Action Categories | Elapsed |
| --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet** | `livingworld-only` (`--shrink --reuse-session`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `30,000` | `9 / 9` | `7.18s` wall (`26.83s` CPU) |
| **Live Oracle Diff Fleet** | `oracle-diff` (`--use-oracle --shrink`) | 4 | `91501, 92501, 93501, 94501` | `20` | `0` | `20` *(all minimized)* | `100,000` | `320` | `9 / 9` | `198.22s` wall (`392.89s` CPU) |
| **High-Rate Burst Stress** | `livingworld-only` (`200` act/sc, `1ms` delay) | 1 | `1025837456` | `10` | **`10`** | **`0`** | `50,000` | `2,000` | `9 / 9` | `33.32s` |

## 4. Prior Fuzz Regressions — Live Oracle Re-Verification (`ae2416e`)

| Regression Scenario | Prior Status (`c520eb68...`) | Status (`159a5d3f...`) | Evidence |
| --- | --- | --- | --- |
| `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` | FAIL (rapid reconnect login timeout) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `50/50` rapid-reconnect stress PASS |
| `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` | FAIL (TCP socket close under burst) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `10/10` 200-action burst PASS |

## 5. Historical Live Oracle Divergences & Filed WPs/ICRs (`ae2416e`)

All 20 historical `--use-oracle --shrink` divergences minimized cleanly from `16 -> 1` or `16 -> 2` steps (4–11 evals) and collapsed into **2 reproducible root causes**:

1. **`ICR-S9-01` — Missing Reach-Distance Check on `UseItemOn` (`0x42`) & Remote Container Open**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json` (`16 -> 1` step, `6` shrink evals; deterministic `2/2` diffs on live oracle).
   - **Root Cause:** From superflat spawn `(0.5, -60.0, 0.5)`, sending SB `UseItemOn` targeting `(1, 64, 1)` or `(3, 64, 3)` (~124 blocks away) is silently ignored by Vanilla Java `26.3`, whereas LivingWorld emits `BlockUpdate(0)` (air) and opens chests/furnaces (`open_windows` type `2`/`14`).
   - **Target Owner:** Squad 6 / Squad 8 (`src/protocol/java/play_actions.goose` / `play_world.goose` interaction reach check `<= 6.0` blocks).
2. **`ICR-S9-02` — Remote `/setblock` Out-of-View `BlockUpdate` Broadcast**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json` (`16 -> 1` step, `4` shrink evals).
   - **Root Cause:** Executing `/setblock 3 64 3 minecraft:furnace` from `y=-60` causes LivingWorld to emit `BlockUpdate` (`6884`) where Vanilla Java `26.3` suppresses/batches the update differently in the initial snapshot window.
   - **Target Owner:** Squad 6 / Squad 8 (`src/command/` & `src/protocol/java/play_world.goose`).
