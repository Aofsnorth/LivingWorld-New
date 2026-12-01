# W5-FUZZ-01 — Differential Fuzzing Shard 1 (`--seed 1000`)

- **Branch / Baseline:** `wp/W5-FUZZ-01` (branched from `main @ 5cfecc3`)
- **Worktree / Scratch:** `.cache/worktrees/W5-FUZZ-01` / `.cache/tmp/W5-FUZZ-01`
- **Exclusive Port Range:** `22000-22099` (Oracle-diff: LW Java `22000`, Bedrock `22001`, Vanilla Oracle `22010`; LW-only sweep: LW Java `22020`, Bedrock `22021`)
- **Date (UTC):** `2026-12-01`
- **Candidate Binary:** `.cache/tmp/W5-FUZZ-01/livingworld.exe` (`5,815,808` B, SHA-256 `A4E27B767AB683D97B624DF5F1A817D9569E20F30A19427A90AD77C612EEED3D`)
- **Oracle Reference:** `.cache/mc-26.3/server.jar` (`62,294,556` B, Java 26.3 / Protocol 777, `--oracle-memory 768M`)
- **Master Seed:** `1000` (deterministic per-scenario seeds derived from `random.Random(1000)`)

## 1. Exact Commands Executed

### A. Live Vanilla Java 26.3 Oracle Differential Fuzzing (`--use-oracle --shrink`)

```bash
python tools/difftest/fuzzer.py \
  --scenarios 10 --ticks 5000 --seed 1000 \
  --use-oracle --shrink --oracle-memory 768M \
  --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar \
  --lw-port 22000 --bedrock-port 22001 --vanilla-port 22010 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\oracle_regressions \
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\fuzz_shard1_oracle_report.md
```

### B. Full Shard 1 LivingWorld-Only Invariant / Crash / Disconnect Sweep (`250 x 5,000` ticks)

```bash
python tools/difftest/fuzzer.py \
  --scenarios 250 --ticks 5000 --seed 1000 \
  --shrink --reuse-session --step-delay 0.0 \
  --lw-port 22020 --bedrock-port 22021 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\lw_only_regressions \
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-01\fuzz_shard1_report.md
```

## 2. Quantitative Results & Timing Feasibility

| Run | Mode | Scenarios Run | Ticks / Scenario | Total Ticks | Total Actions | Passed | Failed / Divergent | Elapsed |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **Oracle-Diff Batch** | `oracle-diff` (`--use-oracle --shrink --oracle-memory 768M`) | `10` | `5,000` | `50,000` | `2,000` | `0` | `10` | `441.72s` |
| **Full Shard 1 Sweep** | `livingworld-only` (`--shrink --reuse-session --step-delay 0.0`) | `250` | `5,000` | `1,250,000` | `50,000` | `250` | `0` | `7.69s` |

### Action Category Coverage

- **Oracle-Diff Batch (`2,000` actions, 9/9 categories):** `container`: 325, `movement`: 320, `chat_commands`: 259, `entity_interaction`: 256, `sprint_sneak`: 245, `block_break_place`: 228, `item_use`: 131, `jump`: 121, `hotbar_switch`: 115.
- **Full Shard 1 Sweep (`50,000` actions, 9/9 categories):** `container`: 8,871, `movement`: 8,438, `chat_commands`: 6,434, `sprint_sneak`: 5,920, `block_break_place`: 5,776, `entity_interaction`: 5,726, `hotbar_switch`: 3,024, `jump`: 2,935, `item_use`: 2,876.

### Why `--use-oracle --shrink` Was Capped at 10 Scenarios (Measured Timing)

- Initial 2-scenario timing probe took `113.14s` (~20s JVM oracle boot + ~46.5s per diverging+shrinking scenario).
- The 10-scenario `--use-oracle --shrink` run completed cleanly in `441.72s` (~42.2s/scenario steady-state, zero JVM OOMs, zero timeouts, zero oracle crashes at `--oracle-memory 768M`).
- Because **100% of scenarios (10/10)** diverged against Vanilla Java 26.3 and invoked delta-debugging (`8` to `30` live dual-server shrink evaluations per scenario), running all `250` scenarios in `--use-oracle --shrink` mode would take approximately `~10,570s` (`~2.94 hours`), which is infeasible in a single worker turn without first fixing the systemic flat-world Y-level / `setblock` / reach divergences below.

## 3. Oracle Divergence Analysis & Minimized Regressions

All 10 oracle-diff scenarios (`sc0000`..`sc0009`) were minimized by `--shrink`:

| Scenario | Seed | Steps (`Orig -> Min`) | Shrink Evals | Minimized Trigger | Minimized Divergence | Classification |
| --- | ---: | ---: | ---: | --- | --- | --- |
| `fuzz_sc0000` | `3338721356` | `200 -> 1` | `8` | `command: setblock 5 64 3 minecraft:stone` | `block[5,64,3]: ref=null, cand=1` | Known (`regression_fuzz_setblock_broadcast.json`) |
| `fuzz_sc0001` | `425801368` | `200 -> 1` | `13` | `command: setblock 3 64 3 minecraft:furnace` | `block[3,64,3]: ref=null, cand=6884` | Known (`regression_fuzz_setblock_broadcast.json`) |
| `fuzz_sc0002` | `1515996809` | `200 -> 1` | `8` | `command: setblock 3 64 3 minecraft:chest` | `block[3,64,3]: ref=null, cand=5544` | Known (`regression_fuzz_setblock_broadcast.json`) |
| `fuzz_sc0003` | `2009648469` | `200 -> 1` | `12` | `place (-2, 63, 0) face=0 slot=1` | `block[-2,62..63,0]: ref=null, cand=15` | Known (`regression_fuzz_use_item_on_out_of_reach.json`) |
| `fuzz_sc0004` | `4201805421` | `200 -> 1` | `11` | `command: setblock 3 64 3 minecraft:chest` | `block[3,64,3]: ref=null, cand=5544` | Known (`regression_fuzz_setblock_broadcast.json`) |
| `fuzz_sc0005` | `559700186` | `200 -> 1` | `8` | `command: setblock 4 64 3 minecraft:furnace` | `block[4,64,3]: ref=null, cand=6884` | Known (`regression_fuzz_setblock_broadcast.json`) |
| `fuzz_sc0006` | `2882968761` | `200 -> 3` | `19` | `time set noon`, `jump`, `sneak` | `block[-62,-61,-22]: ref=9, cand=null` | **New — saved** (`regression_fuzz_w5_shard1_flat_y61_sc0006_min.json`) |
| `fuzz_sc0007` | `2861300225` | `200 -> 6` | `30` | `use_item`, `summon zombie`, `attack`, `move`, `sprint`, `dig (1,65,3)` | `block[1,65,3]: ref=null, cand=0` | **New — saved** (`regression_fuzz_w5_shard1_dig_sc0007_min.json`) |
| `fuzz_sc0008` | `1967370155` | `200 -> 1` | `8` | `place (-2, 63, 2) face=3 slot=8` | `block[-2,63,2..3]: ref=null, cand=0` | Known (`regression_fuzz_use_item_on_out_of_reach.json`) |
| `fuzz_sc0009` | `2093693810` | `200 -> 1` | `13` | `place (0, 64, 2) face=0 slot=3` | `block[0,63..64,2]: ref=null, cand=0` | Known (`regression_fuzz_use_item_on_out_of_reach.json`) |

### Root Causes Observed

1. **Superflat Y-Level & Reach Mismatch (`sc0003`, `sc0007`, `sc0008`, `sc0009`, plus `open_windows` in all 10 full scenarios):** LivingWorld's flat world places players at `y=64`, while official Vanilla Java 26.3 (`level-type=minecraft:flat`) spawns players at `y=-60`. Fuzzer `place`/`dig`/`container_open` actions target `y=63..65`, which LivingWorld executes (and opens chest/furnace windows `type=2`/`14`) while Vanilla silently rejects them as >120 blocks out of reach.
2. **Ambient Superflat Random-Tick / Grazing Updates at `y=-61` (`sc0006`, plus `sc0001`/`sc0003`/`sc0004`/`sc0007`/`sc0008`):** Vanilla Java 26.3 emits live `BlockUpdate` packets (`state=9`/`10`, grass/dirt) at `y=-61` during normal ticking without `--oracle-step`, whereas LivingWorld has no terrain/mob grazing at `y=-61`.
3. **`setblock` Broadcast / Op Parity (`sc0000`, `sc0001`, `sc0002`, `sc0004`, `sc0005`):** LivingWorld immediately broadcasts `BlockUpdate` for `/setblock` at `(3..5, 64, 3)`, whereas Vanilla returned `null` (no `BlockUpdate` observed by the bot within the pump window).

### New Minimized Regression Scenarios Committed

- `tools/difftest/scenarios/regression_fuzz_w5_shard1_flat_y61_sc0006_min.json`
- `tools/difftest/scenarios/regression_fuzz_w5_shard1_dig_sc0007_min.json`
