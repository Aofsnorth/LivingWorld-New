# W5-FUZZ-03 — Differential Fuzzing Shard 3 (`--seed 3000`)

- **Branch:** `wp/W5-FUZZ-03`
- **Baseline:** `main @ 5cfecc37ae9772e79d2affe782a7b65e03e1c25a`
- **Worktree:** `.cache/worktrees/W5-FUZZ-03`
- **Exclusive Port Range:** `22200-22299`
- **Binary:** `.cache/tmp/W5-FUZZ-03/livingworld.exe` (built via `goose build -o D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\livingworld.exe livingworld.goose`, 5,815,808 bytes)
- **Date (UTC):** `2026-12-01`

---

## Executive Summary

Shard 3 (`--seed 3000`, 5,000 ticks/scenario) was executed in two complementary runs:

1. **Oracle-Diff Run (`--use-oracle --shrink`, Vanilla Java 26.3):** Executed **5 scenarios x 5,000 ticks = 25,000 ticks** (1,000 actions across all 9/9 action categories) in **233.016s** (~27s startup + ~41.2s/scenario with delta-debugging shrinking). Result: **0 passed / 5 failed**. Every scenario triggered deterministic divergences against Vanilla Java 26.3 and was minimized from **200 steps -> 1 step** in 10–14 shrink evaluations. At ~41.2s/scenario, running all 250 scenarios with `--use-oracle --shrink` would require ~10,330s (~2.9 hours) while repeatedly reproducing the same two 1-step root causes on every scenario.
2. **Full Shard 3 Stability Sweep (`livingworld-only`, `--reuse-session --shrink`):** Executed all **250 scenarios x 5,000 ticks = 1,250,000 ticks** (50,000 actions across all 9/9 action categories) in **602.36s**. Result: **250 passed / 0 failed** (zero server crashes, zero unexpected disconnects, zero protocol/invariant violations).

---

## Run 1: Vanilla Java 26.3 Oracle-Diff (`--use-oracle --shrink`)

### Exact Command

```powershell
python tools/difftest/fuzzer.py `
  --scenarios 5 --ticks 5000 --seed 3000 `
  --use-oracle --shrink --oracle-memory 768M `
  --lw-port 22200 --bedrock-port 22201 --vanilla-port 22210 `
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\livingworld.exe `
  --out-dir tools/difftest/scenarios `
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\fuzz_shard3_oracle_report.md
```

### Metrics

| Metric | Value |
| --- | ---: |
| Master Seed | `3000` (scenarios `0..4`) |
| Scenarios Completed | `5 / 5` |
| Ticks Completed | `25,000` (`5 x 5,000`) |
| Total Actions Executed | `1,000` (`200 / scenario`) |
| Action Categories Covered | `9 / 9` (`movement: 156`, `container: 175`, `chat_commands: 134`, `sprint_sneak: 127`, `entity_interaction: 112`, `block_break_place: 111`, `item_use: 65`, `hotbar_switch: 61`, `jump: 59`) |
| Passed | `0` |
| Failed / Divergent | `5` |
| Elapsed Time | `233.016s` (~41.2s/scenario after ~27s startup) |
| Projected 250-Scenario Time | `~10,330s` (~2.9 hours) due to 100% shrink-trigger rate |

### Minimized Regression Scenarios Saved (`tools/difftest/scenarios/`)

| Regression File | Derived Seed | Steps (Orig -> Min) | Shrink Evals | Minimized Step | Divergence |
| --- | ---: | --- | ---: | --- | --- |
| `tools/difftest/scenarios/fuzz_sc0000_seed2743953517_min.json` | `2743953517` | `200 -> 1` | `14` | `command: "setblock 3 64 3 minecraft:chest"` | `block[3,64,3]`: ref=`null`, cand=`5544` |
| `tools/difftest/scenarios/fuzz_sc0001_seed1341218127_min.json` | `1341218127` | `200 -> 1` | `12` | `command: "setblock 3 64 3 minecraft:chest"` | `block[3,64,3]`: ref=`null`, cand=`5544` |
| `tools/difftest/scenarios/fuzz_sc0002_seed2780399115_min.json` | `2780399115` | `200 -> 1` | `14` | `place (1, 64, 3) face=3 slot=4` | `block[1,64,3]`: ref=`null`, cand=`0`; `block[1,64,4]`: ref=`null`, cand=`0` |
| `tools/difftest/scenarios/fuzz_sc0003_seed1901292595_min.json` | `1901292595` | `200 -> 1` | `12` | `command: "setblock 3 64 3 minecraft:chest"` | `block[3,64,3]`: ref=`null`, cand=`5544` |
| `tools/difftest/scenarios/fuzz_sc0004_seed947258724_min.json` | `947258724` | `200 -> 1` | `10` | `place (4, 63, 2) face=1 slot=8` | `block[4,63,2]`: ref=`null`, cand=`0`; `block[4,64,2]`: ref=`null`, cand=`0` |

### Root Cause Analysis of Oracle Divergences

1. **Class A — `/setblock` Broadcast / Persistent World State (`sc0000`, `sc0001`, `sc0003`):**
   - `setblock 3 64 3 minecraft:chest` produces `block[3,64,3] = 5544` on LivingWorld while Vanilla Java 26.3 returns `null` (no `CB_PLAY_BLOCK_UPDATE` packet).
   - Matches existing `tools/difftest/scenarios/regression_fuzz_setblock_broadcast.json`: Vanilla suppresses duplicate `CB_PLAY_BLOCK_UPDATE` broadcasts when a block is already at the target state (across reused oracle world state) and/or when `op <username>` has not yet settled before the first packet.
2. **Class B — `SB_PLAY_USE_ITEM_ON` (`place`) Air Block-Update Echo (`sc0002`, `sc0004`):**
   - Sending `place` (`SB_PLAY_USE_ITEM_ON`) with an empty hotbar slot (`slot=4` or `slot=8`) at `(1, 64, 3)` or `(4, 63, 2)` causes LivingWorld to emit `CB_PLAY_BLOCK_UPDATE` (`state_id = 0`, air) for both the clicked block and the adjacent face-offset block, whereas Vanilla Java 26.3 emits no block update (and rejects out-of-reach interactions).
3. **Class C — Flat-World Spawn Height / Reach Discrepancy (all 5 unshrunk 200-step runs):**
   - Vanilla Java 26.3 `minecraft:flat` spawns the player at `Y=-60` (surface `Y=-61`), whereas LivingWorld's superflat world spawns at `Y=64` (surface `Y=63`). Because `fuzzer.py` hardcodes `Y=63..64` coordinates for `dig`, `place`, and `container_open` at `(3, 64, 3)` in `mandatory_ops`, every generated scenario diverges on `block[x,63..64,z]` and `open_windows` (`reference=[]` vs `candidate=[...]`) against Vanilla.

---

## Run 2: Full 250-Scenario LivingWorld Stability Sweep (`livingworld-only`)

### Exact Command

```powershell
python tools/difftest/fuzzer.py `
  --scenarios 250 --ticks 5000 --seed 3000 `
  --reuse-session --shrink --step-delay 0.002 `
  --lw-port 22220 --bedrock-port 22221 `
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\livingworld.exe `
  --out-dir tools/difftest/scenarios `
  --report D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\fuzz_shard3_report.md
```

### Metrics

| Metric | Value |
| --- | ---: |
| Master Seed | `3000` (scenarios `0..249`) |
| Scenarios Completed | `250 / 250` |
| Ticks Completed | `1,250,000` (`250 x 5,000`) |
| Total Actions Executed | `50,000` (`200 / scenario`) |
| Action Categories Covered | `9 / 9` (`container: 8,837`, `movement: 8,453`, `chat_commands: 6,459`, `block_break_place: 5,854`, `sprint_sneak: 5,804`, `entity_interaction: 5,702`, `hotbar_switch: 2,991`, `item_use: 2,963`, `jump: 2,937`) |
| Passed | `250` |
| Failed / Crashes / Disconnects | `0` |
| Elapsed Time | `602.36s` (~2.41s/scenario) |

---

## Verification Gates

All 5 Goose verification gates passed on branch `wp/W5-FUZZ-03` with isolated `GOOSE_HOME`:

1. `goose format --check` — PASS
2. `goose check livingworld.goose` — PASS
3. `goose check tests/run_tests.goose` — PASS
4. `goose run tests/run_tests.goose` — PASS (`=== ALL TESTS PASSED ===`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\W5-FUZZ-03\livingworld.exe livingworld.goose` — PASS
