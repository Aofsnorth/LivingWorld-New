# W6-FUZZ-01 — Superflat Y-Level Alignment Fix & Live Oracle Fuzzing Shard 1 (`--seed 11000`)

- **Branch / Baseline:** `wp/w6-fuzz-01` (branched from `main @ c0cff80`)
- **Worktree / Scratch:** `.cache/wt_active/W6-FUZZ-01` / `.cache/tmp/lw/W6-FUZZ-01`
- **Exclusive Port Range:** `25000-25099` (LW Java `25000`, Bedrock `25001`, Vanilla Oracle `25010`)
- **Date (UTC):** `2026-12-01`
- **Candidate Binary:** `.cache/tmp/lw/W6-FUZZ-01/livingworld.exe` (`5,924,864` B, SHA-256 `c0aa55bb39f6da76c040b82be1d7e595657015f032f66dff14efde9d9195bbf8`)
- **Oracle Reference:** `.cache/mc-26.3/server.jar` (Vanilla Java `26.3` / Protocol `777`, `--oracle-memory 512M`)
- **Master Seed:** `11000` (`15` scenarios x `5,000` ticks = `75,000` ticks, `3,000` total actions)
- **Raw Report SHA-256 (scratch, not committed):** `9713b2571c4bd4c3a233eb673077bf06d0e8100edc3a9e983efba0f8d2d239c9`

## 1. Superflat Y-Level Alignment Fix (`tools/difftest/fuzzer.py`)

Previously, `tools/difftest/fuzzer.py` hardcoded `y=64.0` for `move`/`jump`, `y=63..65` for `dig`/`place`, and `y=64` for `container_open`, `setblock`, and `summon` commands. In Vanilla Java `26.3` (`level-type=minecraft:flat`) and LivingWorld superflat (`world.type: superflat`), players spawn at `y=-60` (standing on `y=-61` grass). Because targets at `y=63..65` were >120 blocks away, Vanilla silently dropped reach-checked actions.

### Changes Implemented
- Parameterized `generate_fuzz_scenario(..., base_y=DEFAULT_BASE_Y)` and recorded `base_y` in scenario metadata, replacing hardcoded `63`/`64`/`65` with offsets relative to `base_y` (`[-1, 0, 1]` for `dig`, `[-1, 0]` for `place`, `0` for `move`/`jump`/`container_open`/`setblock`/`summon`).
- Captured post-spawn `spawn_y` on `FuzzJava263Bot` from the first `CB PlayerPosition` (`0x49`) packet during `initial_pump`.
- Added `_rebase_command_y`, `_rebase_step_y`, and `_rebase_steps_y` to rebase all step coordinates and `setblock`/`summon` commands from `base_y` to the post-spawn `spawn_y` before execution and when exporting minimized regressions via `save_regression_scenario`.
- Verified `python -X utf8 -m py_compile tools/difftest/fuzzer.py` and `--dry-run --shrink` (determinism + shrinker verified, rebased superflat Ys `[-61, -60.0]`).

## 2. Exact Commands Executed

### A. Build Candidate Binary (Isolated `GOOSE_HOME`, Scratch Output)

```bash
set GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\goose_home
goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\livingworld.exe livingworld.goose
```

### B. Syntax & Dry-Run Verification

```bash
python -X utf8 -m py_compile tools/difftest/fuzzer.py
python -X utf8 tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 11000 --dry-run --shrink --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\dry_run_report.md
```

### C. Live Vanilla Java 26.3 Oracle Differential Fuzzing Shard 1 (`--use-oracle --shrink --oracle-memory 512M`)

```bash
python -X utf8 tools/difftest/fuzzer.py \
  --scenarios 15 --ticks 5000 --seed 11000 \
  --use-oracle --shrink --oracle-memory 512M \
  --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar \
  --lw-port 25000 --bedrock-port 25001 --vanilla-port 25010 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\oracle_regressions \
  --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\fuzz_w6_shard1_report.md
```

## 3. Quantitative Results

| Metric | Value |
| --- | ---: |
| Mode | `oracle-diff` (`--use-oracle --shrink --oracle-memory 512M`) |
| Scenarios Run | `15` / `15` |
| Ticks per Scenario / Total Ticks | `5,000` / `75,000` |
| Total Actions Executed | `3,000` (`9 / 9` categories covered) |
| Passed | `0` |
| Failed / Divergent | `15` (all `15` minimized; zero crashes, zero disconnects, zero JVM OOMs) |
| Elapsed | `642.44s` |

### Action Category Coverage (`3,000` actions)
`container`: 553, `movement`: 497, `chat_commands`: 435, `block_break_place`: 342, `sprint_sneak`: 332, `entity_interaction`: 329, `jump`: 176, `hotbar_switch`: 170, `item_use`: 166.

## 4. Divergence Classifications & Trace Hashes

With superflat Y-level alignment active (`base_y = -60`), both Vanilla Java `26.3` and LivingWorld executed reachable actions at `y = -61..-59` and opened live chest (`type=2`) and furnace (`type=14`) windows. All `15` scenarios were minimized via prefix binary search + `ddmin`:

| Scenario | Seed | Steps (`Orig -> Min`) | Evals | Trace / Min-JSON SHA-256 (16-hex) | Minimized Trigger | Classification |
| --- | ---: | ---: | ---: | --- | --- | --- |
| `fuzz_sc0000` | `2342964378` | `200 -> 1` | `14` | `4eb576eae89873cf` | `place (2,-60,2) face=2 slot=5` | **Class A: `UseItemOn` BlockUpdate resync missing** (saved) |
| `fuzz_sc0001` | `1247735332` | `200 -> 1` | `13` | `57b0eb880ea058a8` | `place (-1,-61,1) face=2 slot=7` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0002` | `2039138825` | `200 -> 2` | `15` | `fec4a65d6d6a7a0c` | `slot 2`, `sneak true` | Class D (ambient random-tick grass spread at `y=-62`) |
| `fuzz_sc0003` | `1529412287` | `200 -> 1` | `16` | `879ffed92e690bee` | `container_open (4,-60,3) face=1` | **Class C: `container_open` window & block-state divergence** (saved) |
| `fuzz_sc0004` | `2967325102` | `200 -> 1` | `10` | `520dd36efc7a712d` | `place (1,-61,-1) face=4 slot=7` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0005` | `4121998632` | `200 -> 1` | `14` | `fae268b827ac9165` | `place (-2,-61,-2) face=1 slot=4` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0006` | `2151729165` | `200 -> 1` | `12` | `56f88357428b62b9` | `place (2,-61,-1) face=5 slot=6` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0007` | `1367368562` | `200 -> 1` | `14` | `2d5efa2e9614cc24` | `place (-1,-61,1) face=3 slot=7` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0008` | `3582053607` | `200 -> 1` | `12` | `5f519963d2a366a0` | `place (0,-61,0) face=4 slot=7` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0009` | `3282316181` | `200 -> 1` | `10` | `d0fa596155d7f3fe` | `container_open (3,-60,3) face=1` | Class C (`container_open` block-state divergence) |
| `fuzz_sc0010` | `2846989834` | `200 -> 1` | `8` | `4fa20bfbb4fdd297` | `place (1,-60,0) face=4 slot=7` | Class A (`UseItemOn` BlockUpdate resync missing) |
| `fuzz_sc0011` | `3836627329` | `200 -> 1` | `8` | `1021ef09d74832cb` | `place (2,-61,2) face=1 slot=5` | **Class B: `xp_level` divergence (`ref=0, cand=1`)** (saved) |
| `fuzz_sc0012` | `1369874125` | `200 -> 1` | `12` | `e4f403ee61d57b52` | `container_open (3,-60,3) face=1` | Class C (`container_open` window & block-state divergence) |
| `fuzz_sc0013` | `3351874153` | `200 -> 1` | `10` | `8e18a9eca7175ad2` | `sneak true` | **Class D: ambient random-tick grass spread at `y=-62`** (saved) |
| `fuzz_sc0014` | `320797680` | `200 -> 1` | `12` | `28428611296490e8` | `place (1,-60,-1) face=2 slot=2` | Class A (`UseItemOn` BlockUpdate resync missing) |

### Root-Cause Summary
1. **Class A — Missing `CB BlockUpdate` Resync on `SB UseItemOn` (9/15 scenarios):** When a client interacts/places against a reachable block at `y=-61..-60` with an empty or non-placeable hand, Vanilla `26.3` emits `BlockUpdate` packets for both the targeted block and the adjacent face block; LivingWorld emits none.
2. **Class B — `xp_level` Divergence (1/15 scenarios, `sc0011`):** After `/xp add @s 5` executions in the same session/username (`Fuzz111`), LivingWorld reported `xp_level=1` while Vanilla reported `xp_level=0`, indicating a divergence in `/xp add` level threshold or player XP persistence across reconnect.
3. **Class C — `container_open` Window & Block-State Divergence (3/15 scenarios, `sc0003`, `sc0009`, `sc0012`):** Opening `(3..4, -60, 3)` diverged on `open_windows` (`type=14` furnace / `type=2` chest) and surrounding block-state updates due to world-state/block-placement drift across consecutive scenarios sharing a persistent world.
4. **Class D — Ambient Superflat Random-Tick Grass Spread at `y=-62` (2/15 scenarios, `sc0002`, `sc0013`):** Both Vanilla and LivingWorld emit live `BlockUpdate` (`state=9`, grass) on exposed `y=-62` dirt during free-running ticks, but on different RNG schedules without `--oracle-step`.

## 5. Minimized Regression Scenarios Saved (CI Schema Verified)

| File | Full SHA-256 | Divergence Class |
| --- | --- | --- |
| `tools/difftest/scenarios/regression_fuzz_w6_shard1_place_resync_sc0000_min.json` | `4eb576eae89873cfbb0061e76f39f4733e4827dbd7736e8950ea883f92c2c89d` | Class A (`UseItemOn` resync) |
| `tools/difftest/scenarios/regression_fuzz_w6_shard1_container_open_sc0003_min.json` | `879ffed92e690beea10e65456256f1a09c0a7292d7fc6027a238b4a05f496799` | Class C (`container_open`) |
| `tools/difftest/scenarios/regression_fuzz_w6_shard1_xp_level_sc0011_min.json` | `1021ef09d74832cb5f983bde03dad313c488f5a6498cd1844cc1c09f909dafd7` | Class B (`xp_level`) |
| `tools/difftest/scenarios/regression_fuzz_w6_shard1_randomtick_y62_sc0013_min.json` | `8e18a9eca7175ad282498f23065d711ca5455952debdfc85fd036be93099050c` | Class D (random-tick `y=-62`) |

## 6. Verification Gate

All mandatory checks executed in isolated worktree `.cache/wt_active/W6-FUZZ-01` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\goose_home`:
- `python -X utf8 -m py_compile tools/difftest/fuzzer.py` — PASS
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS
- `goose check tests/run_tests.goose` — PASS
- `goose run tests/run_tests.goose` — PASS
- `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-01\livingworld.exe livingworld.goose` — PASS
- `python -X utf8 tools/cli/run_ci.py` — PASS
