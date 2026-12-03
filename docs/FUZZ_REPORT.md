# LivingWorld-New Differential Fuzzing Report

- **Updated (UTC):** `2026-12-03T05:31:52Z` (`W17-T01`, base `HEAD` `a09de7f`)
- **Mode:** `oracle-diff` (`--use-oracle --shrink` with `ee8fce8` FLK-02 per-scenario state isolation reset)
- **Protocol:** Java `26.3` (Protocol `777`, Data Version `5023`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`)
- **Candidate Binary (`a09de7f`):** `livingworld.exe` (`7,099,904` B, SHA-256 `b542d5970c12d71a5891533c863f9ab8b58d4e2a7bfa496bbc0aecd7d6c9fda0`; rebuilt SHA-256 `c3c95ebea000cb252e61a764a1867fb5f4126f4a1de224b0850601dfed90c77e`)

## 1. Live Oracle Differential Fuzzing Runs (`ee8fce8` FLK-02 Verified — `a09de7f`)

| Run | Timestamp (UTC) | Seed | Ports | Scenarios | Passed | Failed / Divergent | Crashes | Ticks | Actions | Categories | Elapsed |
| :--- | :--- | ---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **W17-T01 20-Scenario Oracle Sweep** | `2026-12-03T05:31:52Z` | `1701` | `27110–27112` | `20` | **`15`** (`75.0%`) | `5` *(shrunk)* | **`0`** | `2,000` | `660` | `9 / 9` | `784.89s` |
| **Prior Recovered Run (Worktree)** | `2026-12-03T05:04:33Z` | `42` | default | `10` | **`10`** (`100.0%`) | **`0`** | **`0`** | `1,000` | `330` | `9 / 9` | `53.72s` |

- **FLK-02 State Isolation Assessment**: Across `seed=1701` (`20` scenarios), every divergent scenario (`sc0000`, `sc0004`, `sc0005`, `sc0013`, `sc0018`) was immediately followed by `0`-diff passing scenarios (`sc0001..0003`, `sc0006..0012`, `sc0014..0017`, `sc0019`), confirming `ee8fce8` prevents cross-scenario state contamination.

### Action Coverage (`W17-T01` `seed=1701`, `660` Actions + Recovered `seed=42`, `330` Actions)

| Category | `seed=1701` (`20` sc) | `seed=42` (`10` sc) |
| --- | ---: | ---: |
| `container` | 108 | 58 |
| `movement` | 105 | 44 |
| `chat_commands` | 102 | 56 |
| `block_break_place` | 87 | 45 |
| `sprint_sneak` | 74 | 36 |
| `entity_interaction` | 60 | 32 |
| `jump` | 50 | 19 |
| `item_use` | 37 | 23 |
| `hotbar_switch` | 37 | 17 |
| **TOTAL** | **660** | **330** |

### W17-T01 Shrunk Oracle Divergences (`seed=1701`, saved in `.cache/w17_t01_fuzz_reg/`, uncommitted)

1. **`fuzz_sc0000_seed2112855203`** (`33 -> 33` steps, `64` evals): `block[3,-61,-2]` (`reference=null` vs `candidate=0`).
2. **`fuzz_sc0004_seed249499458`** (`33 -> 1` step, `48` evals): `block[3,-61,3]` (`reference=null` vs `candidate=10`); shrunk 1-step `place` at `(1,-61,6)` diverges on `block[1,-61,6]` (`9` vs `null`) and `block[1,-62,6]` (`10` vs `null`).
3. **`fuzz_sc0005_seed3684198304`** (`33 -> 2` steps, `40` evals): `block[1,-62,0]` (`null` vs `9`), `block[4,-59,3]` and `block[4,-60,3]` (`0` vs `null`).
4. **`fuzz_sc0013_seed2038474197`** (`33 -> 2` steps, `36` evals): `open_windows` (`reference=[{1,2},{2,2}]` vs `candidate=[{1,2}]` on second chest open).
5. **`fuzz_sc0018_seed2789390206`** (`33 -> 33` steps, `64` evals): `block[3,-61,3]` (`reference=null` vs `candidate=10`).

---

## 2. Historical Stability Fleet Summary (`W14-V04` / `6620bbf` — `1,000` Scenarios, `5,000,000` Ticks, `200,000` Actions)

Preserved for continuity (Candidate `6620bbf19d90b4e769fb0fcfa1d6c10670e819d2`, `6,963,712` B, SHA-256 `7ea59c1988ae0cbc16f22ad08bb834459212a2f9d3a88468c2ebe87a8684364e`, ports `29400–29431`):

| Track | Commit | Mode | Shards | Seeds | Scenarios | Passed | Crashes / Hangs / Mismatches | Ticks | Actions | Action Categories | Elapsed |
| --- | :---: | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| **Stability Fleet (`W14-V04`)** | `6620bbf` | `livingworld-only` (`--shrink --reuse-session --step-delay 0`) | 4 | `91001, 92001, 93001, 94001` | `1,000` | **`1,000`** | **`0`** | `5,000,000` | `200,000` | `9 / 9` | `7.953s` wall (`30.171s` CPU) |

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
