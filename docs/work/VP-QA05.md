# VP-QA05: Deterministic Fuzzer Plan & Coverage Audit

- **Agent**: QA05 (`sub_32`)
- **Date**: 2026-12-06
- **Scope**: Read-only audit of `tools/difftest/fuzzer.py`, `docs/FUZZ_REPORT.md`, `docs/work/VP-F08.md`, and `tools/difftest/test_fuzzer.py`
- **Status**: Audit complete (no source files modified per read-only scope; live fuzzing / build execution not run)

## 1. Executive Summary

`tools/difftest/fuzzer.py` (1,280 lines) provides a clean seed-isolated (`random.Random(seed)`) Java 26.3 action generator, differential runner hooks, and a memoized delta-debugging shrinker. However, **zero live LivingWorld or Vanilla oracle fuzz runs are recorded in `docs/FUZZ_REPORT.md`**, the report itself is stale relative to `docs/work/VP-F08.md`, the action space covers only 9 basic categories (missing redstone, pistons, fluids, explosions, crafting/full container modes, vehicles, portals, combat/effects, multi-client, and Bedrock crossplay), and several runtime/diagnostic gaps reduce crash debuggability and cross-scenario isolation.

## 2. Verified Discrepancies & Gaps

### 2.1 Stale Fuzz Evidence (`docs/FUZZ_REPORT.md` vs `docs/work/VP-F08.md`)
- `docs/FUZZ_REPORT.md` (dated `2026-12-03T06:53:25Z`, Mode: `dry-run`) records only `5/5` dry-run scenarios (`50` ticks, `80` actions, `0.00s`).
- `docs/FUZZ_REPORT.md:38` still reports the pre-VP-F08 shrinker evaluation count (`53` evaluations), whereas `docs/work/VP-F08.md` reports `26` evaluations after memoization in `tools/difftest/fuzzer.py:773-838`.
- **Impact**: No live divergence, crash, or latency regression evidence exists for either `livingworld-only` or differential oracle mode.

### 2.2 Action Space & Parameter Coverage (`tools/difftest/fuzzer.py:86-129, 363-449`)
- **Action cap**: `num_actions` is capped at `200` (`fuzzer.py:324`) even for long runs (e.g. `--ticks 5000`), starving long-horizon state drift tests.
- **Movement (`move`)**: Walks only on flat `y` with `on_ground=True` inside `[-10.5, 10.5]`. Never rotates yaw/pitch during movement (`SB_PLAY_MOVE_POS_ROT` / `ROT` absent) and never exercises swimming, flying, climbing, gliding, or sneaking on block edges.
- **Jumping (`jump`, `fuzzer.py:263-268`)**: Teleports instantaneously `y -> y + 1.25 -> y` in a single action step instead of sending a parabolic per-tick velocity arc (`vy0 = 0.42`, gravity `-0.08`, drag `0.98`), masking vertical physics/anticheat/fall-damage bugs.
- **Block digging (`dig`, `fuzzer.py:572-578`)**: Sends `status=0` (start) and `status=2` (finish) back-to-back with no survival break-time wait; misses abort (`status=1`), drop stack/item (`status=3`/`4`), and offhand swap (`status=6`).
- **Containers (`container_click`, `container_cycle`)**:
  - `container_click` only emits `mode in [0, 1]` and `button in [0, 1]`. Missing `mode=2` (hotbar swap), `mode=3` (creative clone), `mode=4` (throw), `mode=5` (quick-craft drag), `mode=6` (double-click collect), and outside slot `-999`.
  - Only chest and furnace are modeled; missing crafting table, anvil, enchanting table, brewing stand, villager trade, hopper, shulker box, smoker, blast furnace, stonecutter, loom, and grindstone.
  - `container_cycle` hardcodes `(3, base_y, 3)`; standalone `container_click` / `container_close` can fire when no container is open.

### 2.3 Missing Major Vanilla Mutation Categories
| Category | Missing Interactions / Mutations | Risk |
|---|---|---|
| Redstone & signals | Dust, repeaters, comparators, torches, levers, buttons, observers, pressure plates, tripwire, signal decay/loops | High |
| Pistons & push chains | Normal/sticky pistons, slime/honey blocks, 12-block push limit, immovable blocks, quasi-connectivity / zero-tick | High |
| Fluids | Water/lava buckets, waterlogging, flow ticks, cobblestone/stone/obsidian generation, bubble columns | High |
| Falling blocks & explosions | Sand/gravel/anvil gravity, primed TNT ignition & blast rays, chain explosions, block drops | High |
| Inventory & crafting | 2x2/3x3 shaped & shapeless crafting, furnace/smoker/blast smelting, drag-split, offhand swap | High |
| Vehicles & mounts | Boats, minecarts, rails, saddles, mount/dismount transitions | Medium |
| Portals & dimensions | Nether/End portals, cross-dimension teleports, entity/chunk ticket handoff | High |
| Combat, projectiles & effects | Melee crits/knockback/sweeps, bows/tridents/ender pearls, shields, potions & status effect expiry | High |
| Beds & respawn | Sleep/wake cycle, respawn anchor, death/respawn state reset | Medium |
| Multi-client concurrency | Two or more simultaneous bots editing the same container/block/entity | High |
| Bedrock crossplay (Protocol 2225) | `FuzzJava263Bot` is Java-only; `--bedrock-port` is only forwarded to `_prepare_lw_workdir` with zero Bedrock client fuzzing | High |
| Malformed wire fuzzing | Truncated VarInts, invalid packet IDs, oversized strings/NBT, NaN/Inf floats, negative lengths | High |

### 2.4 RNG Reproducibility & Runtime Non-Determinism
- **Good**: Scenario generation uses an isolated `random.Random(seed)` instance (`fuzzer.py:319, 982`).
- **Chat timestamps (`fuzzer.py:283`)**: `send_chat` uses wall-clock `int(time.time() * 1000)` (necessary for Vanilla chat timestamp freshness checks, but prevents byte-identical replay dumps unless recorded).
- **Tick synchronization (`fuzzer.py:504-512`)**: `run_fuzz_scenario_on_bot` relies on wall-clock `step_delay` (`0.02s`) socket pumps against un-frozen LivingWorld ticks. Only the Vanilla oracle supports `--oracle-step` (`oracle.tick_freeze()` / `oracle.tick_step()`), creating timing drift in differential runs.
- **Step override (`fuzzer.py:505-506`)**: `oracle_step_ticks` overrides per-step `step["ticks"]` unless `force_step=True`.
- **Cross-scenario contamination (`fuzzer.py:1113`)**: `isolate_state` defaults to `False` for standalone `livingworld-only` non-reuse runs even though scenarios share the same server process and world state.

### 2.5 Crash / Divergence Detection & Shrinker Gaps
- **Discarded server logs (`fuzzer.py:1079-1080`)**: `lw_proc` launches with `stdout=DEVNULL, stderr=DEVNULL`, dropping server panic output, assertion messages, and stack traces when a crash occurs.
- **No crash restart (`fuzzer.py:1185-1230`)**: When `lw_proc` dies mid-batch, `main()` does not restart the server; every remaining scenario in a batch (e.g. 1,000 scenarios) cascade-fails on connection refused / `server_alive`.
- **Disconnect packet ID (`fuzzer.py:210`)**: `FuzzJava263Bot._handle_play_packet` checks `pid == 0x20` for Clientbound Play Disconnect — should be checked against Protocol 777's authoritative Play Disconnect ID on every protocol bump.
- **Coarse shrinker signature (`fuzzer.py:720-722, 1203`)**: `_issue_signature` hashes only `field` names and accepts any non-empty intersection (`target_sig & _issue_signature(cand_issues)`). Shrinking can silently slip from one failing block coordinate/value to an unrelated divergence sharing the same generic field name.
- **Invariant blind spots (`fuzzer.py:725-756`)**: `check_livingworld_invariants` validates `health`, `pos`, `food`, `xp_level`, `chunks_received_gt0`, and `server_alive`, but does not check air supply, item stack count bounds (`0..64`), duplicate entity IDs, tick latency/TPS/RSS growth, or server stderr errors.
- **Shrinker eval budget (`fuzzer.py:759-839`)**: `minimize_steps` defaults to `max_evals=64`, which is tight for 200-step scenarios despite memoization and the 2-chunk complement-skip fix.
- **Thin unit-test coverage (`tools/difftest/test_fuzzer.py`, 36 lines)**: Only 2 tests exist, both for `_build_isolation_reset_commands`. There are no unit tests for seed determinism, `minimize_steps`, `check_livingworld_invariants`, `_rebase_steps_y`, `_resolve_active_window_id`, `_pick_target_entity_id`, or `_issue_signature`.

## 3. Prioritized Remediation Plan

1. **P0 — Capture crash diagnostics & recover mid-batch**: Pipe `lw_proc` `stdout`/`stderr` to per-run/per-scenario ring buffers or log files instead of `DEVNULL`, scan logs for panics/errors, and auto-restart `lw_proc` on crash so batches do not cascade-fail.
2. **P0 — Fix default state isolation & shrinker signature**: Enable `isolate_state=True` by default when reusing a single `lw_proc` across scenarios, and tighten `_issue_signature` to include `(field, kind, target_pos_or_slot)` or exact subset matching.
3. **P1 — Execute live fuzz runs & refresh `docs/FUZZ_REPORT.md`**: Run bounded live `livingworld-only` and differential oracle fuzz passes and replace the stale `2026-12-03` dry-run report (updating the shrinker count from `53` to verified output).
4. **P1 — Expand high-risk mutation generators**: Add generator families for (a) redstone & observer/repeater circuits, (b) piston/slime push-pull chains, (c) full container click modes (`0..6`, slot `-999`, crafting/anvil/hopper), (d) parabolic jump + `MOVE_POS_ROT` + survival dig timings, (e) fluids/falling blocks/TNT, and (f) malformed packet wire fuzzing.
5. **P1 — Add unit tests in `tools/difftest/test_fuzzer.py`**: Cover seed determinism, `minimize_steps` memoization & signature stability, `check_livingworld_invariants`, `_rebase_steps_y`, `_resolve_active_window_id`, and `_pick_target_entity_id`.
6. **P2 — Crossplay & deterministic tick stepping**: Add a Bedrock Protocol 2225 bot client for simultaneous Java+Bedrock differential fuzzing, and add a tick-step/freeze command hook on LivingWorld to eliminate wall-clock `step_delay` drift against the Vanilla oracle.

## 4. Verification Status & Suggested Commands

- **Not executed in this turn**: Read-only audit; no source edits, no `goose build`/`goose run`, no `server.jar`.
- Recommended follow-up verification commands (for integration owner):
  - `python -m unittest tools/difftest/test_fuzzer.py`
  - `python tools/difftest/fuzzer.py --mode dry-run --scenarios 5 --seed 1 --report docs/FUZZ_REPORT.md`
  - `python tools/difftest/fuzzer.py --mode livingworld-only --scenarios 50 --ticks 200 --isolate-state`
