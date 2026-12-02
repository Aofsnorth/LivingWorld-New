# LivingWorld-New Differential Fuzzing Report

- **Generated (UTC):** `2026-12-02T21:36:23Z` (`2026-12-03T04:36:23+07:00` WIB)
- **Candidate Binary (`6620bbf` — `staging/w8-batch1`):** `D:\LivingWorld-New\.cache\wt_w13\INT-STAGE\livingworld.exe` (`6620bbf19d90b4e769fb0fcfa1d6c10670e819d2`, `6,963,712` B, SHA-256 `7ea59c1988ae0cbc16f22ad08bb834459212a2f9d3a88468c2ebe87a8684364e`)
- **Stability Fleet Ports Used (`W14-V04`):** `29400–29431` (strictly isolated per shard within `29400–29460`)
- **Historical Oracle Reference (`ae2416e`):** `.cache/mc-26.3/server.jar` (Java `26.3` / Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`; not re-launched in `W14-V04` LivingWorld-only stability sweep)

## 1. Latest Stability Fleet Summary (`W14-V04` / `6620bbf` — `1,000` Scenarios, `5,000,000` Ticks, `200,000` Actions)

| Track | Commit | Mode | Shards | Seeds | Scenarios | Passed | Crashes / Hangs / Mismatches | Ticks | Actions | Action Categories | Elapsed |
| --- | :---: | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet (`W14-V04`)** | `6620bbf` | `livingworld-only` (`--shrink --reuse-session --step-delay 0`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `200,000` | `9 / 9` | `7.953s` wall (`30.171s` CPU) |

### Per-Shard Breakdown & SHA-256 Provenance (`6620bbf`)

All raw shard summaries and Markdown reports were written to the isolated scratch directory (`.cache/tmp/lw/W14-V04/`, uncommitted) and hashed for provenance:

| Shard | Seed | Ports (Java/Bedrock) | Scenarios | Passed | Failed | Ticks | Actions | Elapsed | Summary JSON SHA-256 | Shard Report MD SHA-256 |
| ---: | ---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 1 | `91001` | `29400 / 29401` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `7.515s` | `d423b91af7c3c21492b5e773ee2eddd92625cb88426269647d17dc679cd79a38` | `3dae0bd565bd1b7e34e7f162fbed86193d793548062efa22ef93215de46a7774` |
| 2 | `92001` | `29410 / 29411` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `7.562s` | `7dedec96799de9450231de10fe744a6228e9790251d5499bc600f5eb64af645b` | `ffadd9a6761ca634d44170d827cb1bb43fbccf545dabd07247ab903d80e2f8e2` |
| 3 | `93001` | `29420 / 29421` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `7.438s` | `0d31e7bac9b1039baa80ab6841e4c4eec3ff6f6e712d51893496a6cb3f29da39` | `e3f51b54cbec0c4c78299a36f657226a0504f7ac9fbd3b486717ec75ee3e4b8a` |
| 4 | `94001` | `29430 / 29431` | `250` | **`250`** | `0` | `1,250,000` | `50,000` | `7.656s` | `91d96ba0b2e62704000b6167d718c44830ce482751d7f8f9a84d94b260b9e302` | `3dc558d3894e6595b33c30151c55ddf2cf8c559808672ad5c37d3f241c20ceb2` |
| **TOTAL** | — | **`29400–29431`** | **`1,000`** | **`1,000`** | **`0`** | **`5,000,000`** | **`200,000`** | **`7.953s` wall** | **Aggregated `fleet_summary_6620bbf.json`:** `58310547c7e2a9bb52616e97227586e54c5571bec7da17c489d77856276e1c43` | — |

## 2. Stability Fleet Action Coverage (`6620bbf` — `1,000` Scenarios, `200,000` Actions)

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

## 3. Historical Stability Fleet (`W6-FUZZ-03` / `c0cff80` — `2026-12-01T17:29:44Z`)

Preserved for continuity (Candidate `c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`, `5,924,864` B, SHA-256 `9e33f0df8f564aa63b04477585f392e8de4abbd0534687f735750110a701f5fa`, ports `25200–25231`):

| Track | Commit | Mode | Shards | Seeds | Scenarios | Passed | Crashes / Failed | Ticks | Actions | Action Categories | Elapsed |
| --- | :---: | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet (`W6-FUZZ-03`)** | `c0cff80` | `livingworld-only` (`--shrink --reuse-session --step-delay 0`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `200,000` | `9 / 9` | `6.813s` wall (`26.342s` CPU) |

## 4. Historical Baseline Runs (`ae2416e` — `2026-12-01T01:58:00Z`)

Preserved for continuity (Candidate `ae2416e`, `5,400,576` B, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`, ports `28300–28799`):

| Track | Mode | Shards | Seeds | Scenarios | Passed | Divergent / Failed | Ticks | Actions | Action Categories | Elapsed |
| --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet** | `livingworld-only` (`--shrink --reuse-session`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `30,000` | `9 / 9` | `7.18s` wall (`26.83s` CPU) |
| **Live Oracle Diff Fleet** | `oracle-diff` (`--use-oracle --shrink`) | 4 | `91501, 92501, 93501, 94501` | `20` | `0` | `20` *(all minimized)* | `100,000` | `320` | `9 / 9` | `198.22s` wall (`392.89s` CPU) |
| **High-Rate Burst Stress** | `livingworld-only` (`200` act/sc, `1ms` delay) | 1 | `1025837456` | `10` | **`10`** | **`0`** | `50,000` | `2,000` | `9 / 9` | `33.32s` |

## 5. Prior Fuzz Regressions — Live Oracle Re-Verification (`ae2416e`)

| Regression Scenario | Prior Status (`c520eb68...`) | Status (`159a5d3f...`) | Evidence |
| --- | --- | --- | --- |
| `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` | FAIL (rapid reconnect login timeout) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `50/50` rapid-reconnect stress PASS |
| `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` | FAIL (TCP socket close under burst) | **FIXED (`0` diffs)** | `difftest.py --mode both --use-oracle` + `10/10` 200-action burst PASS |

## 6. Historical Live Oracle Divergences & Filed WPs/ICRs (`ae2416e`)

All 20 historical `--use-oracle --shrink` divergences minimized cleanly from `16 -> 1` or `16 -> 2` steps (4–11 evals) and collapsed into **2 reproducible root causes**:

1. **`ICR-S9-01` — Missing Reach-Distance Check on `UseItemOn` (`0x42`) & Remote Container Open**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json` (`16 -> 1` step, `6` shrink evals; deterministic `2/2` diffs on live oracle).
   - **Root Cause:** From superflat spawn `(0.5, -60.0, 0.5)`, sending SB `UseItemOn` targeting `(1, 64, 1)` or `(3, 64, 3)` (~124 blocks away) is silently ignored by Vanilla Java `26.3`, whereas LivingWorld emits `BlockUpdate(0)` (air) and opens chests/furnaces (`open_windows` type `2`/`14`).
   - **Target Owner:** Squad 6 / Squad 8 (`src/protocol/java/play_actions.goose` / `play_world.goose` interaction reach check `<= 6.0` blocks).
2. **`ICR-S9-02` — Remote `/setblock` Out-of-View `BlockUpdate` Broadcast**
   - **Minimized Regression:** `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json` (`16 -> 1` step, `4` shrink evals).
   - **Root Cause:** Executing `/setblock 3 64 3 minecraft:furnace` from `y=-60` causes LivingWorld to emit `BlockUpdate` (`6884`) where Vanilla Java `26.3` suppresses/batches the update differently in the initial snapshot window.
   - **Target Owner:** Squad 6 / Squad 8 (`src/command/` & `src/protocol/java/play_world.goose`).
