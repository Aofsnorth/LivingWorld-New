# LivingWorld-New Differential Fuzzing Report

- **Generated (UTC):** `2026-11-30T23:48:30Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Oracle Reference:** `.cache/mc-26.3/server.jar` (Java 26.3 / Protocol 777, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Fleet Architecture:** 4 Parallel Shards (`VER-FUZZ-1..4`, ports `28000-28301`, seeds `10001`, `20001`, `30001`, `40001`) + `VER-MIN` Oracle Minimizer (`28400-28402`, seed `50001`)
- **Protocol:** Java 26.3 (Protocol 777)

## 1. 4-Shard Fleet Summary (`livingworld-only` Stability Run)

| Shard | Seed | Port | Scenarios | Ticks/Scen | Total Ticks | Actions | Passed | Failed | Elapsed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `VER-FUZZ-1` (Movement/Physics) | `10001` | `28000` | 250 | 5,000 | 1,250,000 | 7,500 | 250 | 0 | `10.01s` |
| `VER-FUZZ-2` (Containers/Items) | `20001` | `28100` | 250 | 5,000 | 1,250,000 | 7,500 | 250 | 0 | `9.84s` |
| `VER-FUZZ-3` (Combat/Mobs/Effects) | `30001` | `28200` | 250 | 5,000 | 1,250,000 | 7,500 | 250 | 0 | `9.88s` |
| `VER-FUZZ-4` (Redstone/Commands) | `40001` | `28300` | 250 | 5,000 | 1,250,000 | 7,500 | 250 | 0 | `9.99s` |
| **TOTAL FLEET** | **4 seeds** | **`28000-28301`** | **1,000** | **5,000** | **5,000,000** | **30,000** | **1,000** | **0** | **`11.41s` wall** |

## 2. Aggregate Action Coverage (All 9 / 9 Categories)

| Category | Shard A | Shard B | Shard C | Shard D | Total |
| --- | ---: | ---: | ---: | ---: | ---: |
| `movement` | 869 | 889 | 870 | 856 | **3,484** |
| `sprint_sneak` | 901 | 906 | 921 | 923 | **3,651** |
| `jump` | 451 | 464 | 456 | 447 | **1,818** |
| `block_break_place` | 924 | 910 | 910 | 907 | **3,651** |
| `item_use` | 468 | 488 | 472 | 440 | **1,868** |
| `hotbar_switch` | 459 | 437 | 447 | 450 | **1,793** |
| `container` | 1,357 | 1,325 | 1,358 | 1,394 | **5,434** |
| `chat_commands` | 1,429 | 1,405 | 1,390 | 1,420 | **5,644** |
| `entity_interaction` | 642 | 676 | 676 | 663 | **2,657** |

## 3. Divergences, Minimized Regressions & Scope Disclosure (`VER-MIN`)

- **Important Scope Disclosure:** The `1,000 / 1,000` fleet run above executed in `livingworld-only` stability mode (`30` actions/scenario). It proves zero crashes/disconnects under that profile, **not** byte-exact Java 26.3 oracle parity.
- **Minimized Regression 1 (Live Oracle Diff, `VER-MIN`):** `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` — minimized `16 -> 1` step (`8` evals): LivingWorld timed out during rapid-reconnect login while Java 26.3 oracle succeeded (`logged_in: true vs false`).
- **Minimized Regression 2 (200-Action High-Rate Burst):** `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` — minimized `200 -> 1` step (`8` evals): `Server closed socket unexpectedly` under 200-action/scenario high-rate burst (`--step-delay 0.001`).
- **Dry-Run Shrinker Check:** `200 -> 2` steps in `41` evaluations (`verified: true`).
