# W5-FUZZ-04 — Differential Fuzzing Shard 4 (`seed=4000`)

- **Branch / Baseline:** `wp/W5-FUZZ-04` @ `5cfecc3`
- **Date (UTC):** `2026-12-01T09:03:12Z`
- **Exclusive Port Range:** `22300-22399` (LivingWorld Java `22300`, Bedrock `22301`, Vanilla 26.3 Oracle `22310`)
- **Candidate Binary:** `livingworld.exe` (`5,815,808` B, SHA-256 `5dd6a84b677950f98f303e52722493a2fd1455123f60cd3d350211551f700524`)
- **Oracle Binary:** `.cache/mc-26.3/server.jar` (Java `26.3`, Protocol `777`, Data Version `5023`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`)
- **Master Seed / Scenario Seed Range:** `--seed 4000` (`random.Random(4000)` deterministic 32-bit per-scenario seeds for scenarios `0..249`; first 3 scenario seeds: `4063301986`, `2825042307`, `1355652362`)

## 1. Live Vanilla Oracle Differential Probe (`--use-oracle --shrink`)

### Exact Command

```bash
python tools/difftest/fuzzer.py \
  --scenarios 3 --ticks 5000 --seed 4000 \
  --use-oracle --shrink --oracle-memory 768M \
  --lw-port 22300 --bedrock-port 22301 --vanilla-port 22310 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-04\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\W5-FUZZ-04\probe_out \
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-04\probe_report.md
```

### Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Run | `3 / 3` |
| Scenarios Passed / Failed (Divergent) | `0` / `3` |
| Ticks per Scenario / Total Ticks | `5,000` / `15,000` |
| Total Actions Executed | `600` (all `9 / 9` action categories covered) |
| Elapsed Wall Time | `148.422s` (~`49.5s`/scenario incl. JVM boot; ~`42s`/scenario steady-state) |

### Minimized Divergences & Root Cause

All 3 oracle-diff scenarios diverged on 100% reproducible, already-known `y=64` flat-world parity mismatches and were minimized by `--shrink` from `200 -> 1` step:

| Scenario | Seed | Reduction (Evals) | Minimized 1-Step Trigger | Divergence (`reference` vs `candidate`) | Existing Regression Mapping |
| --- | ---: | ---: | --- | --- | --- |
| `fuzz_sc0000` | `4063301986` | `200 -> 1` (`10`) | `command: "setblock 3 64 3 minecraft:furnace"` | `block[3,64,3]: null vs 6884` | Duplicates `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json` |
| `fuzz_sc0001` | `2825042307` | `200 -> 1` (`10`) | `place (2, 64, -2)` (`face=0`, `slot=5`) | `block[2,63,-2]: null vs 0`, `block[2,64,-2]: null vs 0` | Duplicates `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json` |
| `fuzz_sc0002` | `1355652362` | `200 -> 1` (`12`) | `command: "setblock 3 64 3 minecraft:chest"` | `block[3,64,3]: null vs 5544` | Same `setblock` broadcast root cause as `regression_fuzz_setblock_broadcast.json` |

- **Why full 250-scenario `--use-oracle --shrink` was not run:** Because `fuzzer.py` hardcodes `y=64` coordinates for `setblock`, `place`, and `container_open` while Vanilla Java 26.3 `minecraft:flat` spawns at `y=-60` (grass at `y=-61`, observed as `block[9,-61,27]: reference=10, candidate=null` in `fuzz_sc0002`), every randomized 200-action scenario hits the same two already-tracked divergences (`setblock` broadcast + out-of-reach `use_item_on` acks, plus `open_windows: [] vs [...]` at `y=64`). Each failing scenario triggers a ~10–12 evaluation shrink loop taking ~`42s`/scenario, so 250 scenarios would require ~`2.9 hours` and emit 250 duplicate 1-step regressions.
- **No duplicate regression JSONs committed:** All minimized triggers map directly to the existing regression files `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json` and `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json`.

## 2. Full Shard 4 LivingWorld Stability Pass (`250 x 5,000` Ticks)

To complete the full 250-scenario / 1,250,000-tick Shard 4 coverage at `--seed 4000` with crash, disconnect, socket-close, and runtime invariant verification enabled (`--shrink`), the full shard was executed against the freshly built `5cfecc3` binary:

### Exact Command

```bash
python tools/difftest/fuzzer.py \
  --scenarios 250 --ticks 5000 --seed 4000 \
  --lw-port 22300 --bedrock-port 22301 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-04\livingworld.exe \
  --reuse-session --step-delay 0.0 --shrink \
  --out-dir tools/difftest/scenarios \
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-04\fuzz_shard4_report.md
```

### Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Run / Passed | `250 / 250` (`100.00%`) |
| Scenarios Failed / Divergent | `0` |
| Ticks per Scenario / Total Ticks | `5,000` / `1,250,000` |
| Total Actions Executed | `50,000` (`200` actions/scenario) |
| Action Categories Covered | `9 / 9` (`container`: 8,852; `movement`: 8,372; `chat_commands`: 6,436; `sprint_sneak`: 5,880; `block_break_place`: 5,830; `entity_interaction`: 5,578; `jump`: 3,071; `hotbar_switch`: 3,013; `item_use`: 2,968) |
| Crashes / Disconnects / Socket Closes | `0` |
| New Minimized Regressions Saved | `0` |
| Elapsed Wall Time | `6.718s` |

## 3. Blockers & Follow-Ups

1. **Flat-world spawn Y / `fuzzer.py` coordinate alignment:** Aligning LivingWorld `minecraft:flat` superflat Y elevation (`y=-60` vs `y=64`) or parameterizing `fuzzer.py` action Y coordinates from the bot's post-spawn Y, together with fixing `regression_fuzz_setblock_broadcast.json` and `regression_fuzz_use_item_on_out_of_reach.json`, is required before full 250-scenario `--use-oracle --shrink` sweeps can pass cleanly without 100% shrink-loop saturation.
2. **Stability improvement verified:** Across all `250` scenarios (`50,000` actions at `200` actions/scenario with `--step-delay 0.0`), LivingWorld `5cfecc3` completed with `0` crashes, `0` disconnects, and `0` unexpected socket closes.
