# S9-REGRESSION-MIN — Fuzz Regression Verification, Minimization & Harness Hardening

- **Subagent:** `S9-REGRESSION-MIN` (Squad 9 Subagent #8, `regression-minimizer`)
- **Commit / Binary:** `main @ ae2416e`, `livingworld.exe` SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`
- **Oracle:** Official Vanilla Java `26.3` (Protocol `777`, JAR SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Ports Used:** Exclusively `28700` (LW Java), `28701` (LW Bedrock), `28702` (Oracle Java)
- **Scratch Dir:** `.cache/tmp/S9_REGRESSION_MIN`

---

## 1. Existing Regression Verification (Live vs. LW + Java 26.3 Oracle)

Both previously captured fuzz regressions now **PASS** with zero oracle diffs and zero runtime/socket errors on `livingworld.exe` (`159a5d3f...`):

| Scenario / Stress Test | Mode | Ports | Result | Notes |
| --- | --- | --- | --- | --- |
| `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` | `difftest.py --mode both --use-oracle` | `28700-28702` | **PASS (0 diffs)** | Both Vanilla & LW logged in cleanly, `chunks_received_gt0=true`, `open_windows=[]`, `block_updates={}`. Prior timeout/login failure does **not** reproduce. |
| `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` | `difftest.py --mode both --use-oracle` | `28700-28702` | **PASS (0 diffs)** | Prior `Server closed socket unexpectedly` on `sprint` does **not** reproduce. |
| High-rate burst (`seed=1025837456`, 10 scenarios × 5,000 ticks, `--actions-per-scenario 200 --step-delay 0.001`) | `fuzzer.py --shrink` (LW-only) | `28700-28701` | **PASS (10/10, 0 failures)** | 2,000 actions across all 9 categories, 50,000 total ticks in `33.32s`; zero socket closes or server crashes. |
| Rapid-reconnect stress test (20 same-user + 20 rotating-user + 10 abrupt-close cycles, 0ms delay) | Custom probe on LW | `28700-28701` | **PASS (50/50, 0 failures)** | `server_alive_after=true`; no stale-session kicks or unexpected socket closes. |

**Conclusion on prior regressions:** Both `regression_fuzz_sc0000_seed832703729_min.json` and `regression_fuzz_burst_socket_close.json` are **FIXED** in `ae2416e` (`159a5d3f...`).

---

## 2. `tools/difftest/fuzzer.py` Hardening & Verification

Testing `fuzzer.py --use-oracle --shrink` on ports `28700-28702` surfaced four harness bugs, all fixed in `tools/difftest/fuzzer.py`:

1. **Unintended `/tick step` freeze on `--use-oracle` when `--oracle-step 0`:**
   - `generate_fuzz_scenario` attaches `"ticks": <N>` to every step. Previously, `run_fuzz_scenario_on_bot._advance()` called `oracle.tick_step(ticks)` whenever `step["ticks"] > 0`, freezing the Vanilla oracle and blocking for seconds per step even when `--oracle-step` was `0`, causing `--use-oracle --shrink` to hang/time out.
   - **Fix:** Only call `oracle.tick_step(...)` when `oracle_step_ticks > 0` or on explicit `tick_step` actions (`force_step=True`).
2. **Port & workdir isolation (`--lw-port` / `--bedrock-port`):**
   - Previously `fuzzer.py` lacked `--bedrock-port`, ran `livingworld.exe` in the repository root `cwd` (without opping fuzz usernames `Fuzz100`..`FuzzNNN`), and leaked `lw_fuzz_<port>.yml` in `%TEMP%`.
   - **Fix:** Added `--bedrock-port` (defaulting to `lw_port + 1` when `--lw-port != 25565`, else `19132`), switched launch to `difftest._prepare_lw_workdir(...)` with `extra_ops` from scenario usernames and `cwd=lw_work_dir`, and guaranteed `shutil.rmtree(lw_work_dir, ignore_errors=True)` in `finally:`.
3. **Graceful session teardown during rapid `--shrink` reconnects:**
   - **Fix:** Overrode `FuzzJava263Bot.close()` to call `sock.shutdown(socket.SHUT_RDWR)` before `close()` and added a brief post-close settle (`0.05s` oracle / `0.02s` LW) in `run_fuzz_scenario_on_port` to prevent duplicate-login/RST races across consecutive shrink evaluations.
4. **Accurate minimized divergence recording:**
   - **Fix:** Captured the exact `cand_issues` produced by `min_steps` during `--shrink` so `save_regression_scenario` writes the minimized reproduction's divergence rather than the unshrunk scenario's full issue list.

### Harness Verification Results
- `python tools/difftest/fuzzer.py --scenarios 5 --ticks 50 --seed 42 --dry-run --shrink ...`: **PASS** (`16 -> 2` steps in `53` evals, `verified: true`).
- `python -m unittest discover -s tools/difftest -p "test_*.py"`: **PASS** (`Ran 40 tests in 0.874s — OK`).
- `python tools/difftest/fuzzer.py --scenarios 2 --ticks 30 --seed 832703729 --lw-bin livingworld.exe --lw-port 28700 --bedrock-port 28701 --vanilla-port 28702 --use-oracle --shrink --max-shrink-steps 16`: **Completed cleanly in `49.33s`**, shrinking both oracle divergences from `16 -> 1` step in `6` and `8` evaluations with zero hangs or leftover processes.

---

## 3. New Minimized Oracle Divergence — WP / ICR

### ICR-S9-01: Out-of-Reach `UseItemOn` (`0x42`) Emits Resync `BlockUpdate` Packets and Opens Distant Containers

- **Minimized Regression Artifact:** `tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json`
- **Reduction:** `16 steps -> 1 step` (`6` delta-debugging evaluations)
- **Live Oracle Verification (`difftest.py --mode both --use-oracle` on ports `28700-28702`):** **Reproduces deterministically (2/2 diffs)**

#### Minimal 1-Step Reproducer
```json
{
  "action": "place",
  "x": 1,
  "y": 64,
  "z": 1,
  "face": 2,
  "slot": 2,
  "ticks": 2
}
```
Player spawns on superflat at `(0.5, -60.0, 0.5)` and sends SB `UseItemOn` (`0x42`) targeting `(1, 64, 1)` face `2` (distance `~124` blocks, far beyond vanilla block-interaction reach `~4.5–6.0` blocks).

#### Observed Divergence
| Field | Vanilla Java 26.3 (`oracle`) | LivingWorld (`159a5d3f...`) |
| --- | --- | --- |
| `block[1,64,1]` | `null` (no `BlockUpdate` packet) | `0` (`minecraft:air` `BlockUpdate` sent) |
| `block[1,64,0]` | `null` (no `BlockUpdate` packet) | `0` (`minecraft:air` `BlockUpdate` sent) |
| `open_windows` *(observed in full 16-step `seed=832703729` sc0000/sc0001 with `setblock 3 64 3 chest/furnace` + `container_open`)* | `[]` (rejected as out of reach from `y=-60`) | `[{"window_id": 1, "type": 14}]` (furnace) / `[{"window_id": 1, "type": 2}]` (chest) opened from `~124` blocks away |

#### Root Cause Hypothesis & Recommended Work Package (WP)
- **Root Cause:** LivingWorld's serverbound Play `UseItemOn` (`0x42`) handler does not enforce vanilla's player-to-block interaction reach check (creative/survival `block_interaction_range` + tolerance) before (a) opening block entities/containers and (b) emitting target + face-adjacent `BlockUpdate` resync packets.
- **Recommended WP:**
  1. Enforce vanilla `UseItemOn` reach validation (comparing player eye position against the target block AABB using `block_interaction_range` + server tolerance, matching `ServerGamePacketListenerImpl.handleUseItemOn`).
  2. Silently ignore out-of-reach `UseItemOn` packets (no container open, no block mutation, and no spurious `BlockUpdate` packets).
  3. Re-run `python tools/difftest/difftest.py --scenario tools/difftest/scenarios/regression_fuzz_use_item_on_out_of_reach.json --mode both --use-oracle --lw-bin livingworld.exe` to confirm `total_diffs == 0`.
