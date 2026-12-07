# VP-QA09: Difftest Negative Controls, Comparator Integrity & False-Green Safeguards Audit

- **Agent**: QA09 (`sub_8`)
- **Date**: 2026-12-06
- **Scope**: Read-only code audit of `tools/difftest/difftest.py` (1,978 lines), `tools/difftest/difftest_core.py` (347 lines), `tools/difftest/damage_feedback.py` (549 lines), `tools/difftest/fuzzer.py` (1,446 lines), `tools/difftest/worldgen_diff.py` (1,048 lines), and `tools/difftest/coverage_report.py` (732 lines), plus their companion unit test suites (`test_difftest_core.py`, `test_difftest_isolation.py`, `test_damage_metadata.py`, `test_fuzzer.py`).
- **Status**: Audit complete (read-only; no source/test files modified; no builds/servers/CI executed per strict rules).

---

## 1. Executive Summary

The `tools/difftest/` harness has strong foundational pieces—especially the whitelist-only normalizer in `difftest_core.py`, the SHA-1 oracle verification in `difftest.py`, the structured packet decoders in `damage_feedback.py`, and the provenance-aware runtime coverage delegation in `coverage_report.py` / `runtime_coverage.py`.

However, **six P0/Critical false-green and comparator-integrity flaws** currently allow broken or divergent candidate behavior to exit `0` silently:

1. **`worldgen_diff.py` exits `0` at 0% worldgen parity** (`worldgen_diff.py:1044`) — exit status checks only chunk capture count and decode errors, never block/biome/heightmap agreement.
2. **`difftest.py:diff_snapshots()` is blind to most captured state** (`difftest.py:963-1000`) — ignores `pos`, `saturation`, `xp_total`, `entities`, `containers`, `chat_messages`, and `disconnected_reason`; `diff_raw_packets_normalized()` (`L1003-1013`) is dead code never called by `main()`.
3. **`difftest.py` produces false greens on mutual login failure, empty scenario lists, `vanilla-only` failures, and non-Java driver skips** (`difftest.py:1615, 1691-1769, 1810-1851, 1974`).
4. **`fuzzer.py` silently attaches to any pre-existing port listener** (`fuzzer.py:1230-1231`), bypassing `--lw-bin`, crash checks (`lw_proc.poll()`), and server panic log scanning; its `--use-oracle` mode also skips oracle isolation and SHA-1 checks (`L1153-1160`).
5. **`damage_feedback.py --check-feedback` never compares oracle vs. candidate** (`damage_feedback.py:492-498`) — runs only per-trace contract checks independently; `check_contact_feedback()` also silently ignores spurious extra `set_health`/`set_entity_data` packets with wrong HP (`L364-377`) and allows `±4–5` block sound-position error (`L336, L351`).
6. **`worldgen_diff.py` silently coerces out-of-bounds palette indices to air (`0`)** (`worldgen_diff.py:139`), swallows biome-registry parse exceptions (`L309-310`), and omits block entities, lighting, and missing-heightmap errors.

In addition, **`worldgen_diff.py` and `coverage_report.py` have zero unit tests or negative controls**, and `test_difftest_core.py` (4 tests) leaves raw-packet normalization, aliasing, signed-zero, and structural diff kinds untested.

---

## 2. Severity Matrix by File

| File | Lines | Existing Unit Tests | P0 (Critical) | P1 (High) | P2 (Medium) |
|---|---:|---|---:|---:|---:|
| `tools/difftest/difftest.py` | 1,978 | `test_difftest_isolation.py` (5 tests) | 3 | 4 | 3 |
| `tools/difftest/difftest_core.py` | 347 | `test_difftest_core.py` (4 tests) | 0 | 3 | 3 |
| `tools/difftest/damage_feedback.py` | 549 | `test_damage_metadata.py` (8 tests) | 1 | 3 | 2 |
| `tools/difftest/fuzzer.py` | 1,446 | `test_fuzzer.py` (9 tests) | 2 | 3 | 2 |
| `tools/difftest/worldgen_diff.py` | 1,048 | **None (0 tests)** | 2 | 4 | 2 |
| `tools/difftest/coverage_report.py` | 732 | **None (0 tests)** | 0 | 3 | 3 |

---

## 3. Detailed Findings

### 3.1 `tools/difftest/difftest.py`

#### P0-1: `diff_snapshots()` Comparator Blind Spots & Dead Raw-Packet Differ
- **Citations**: `difftest.py:642-662` (`Java263Bot.snapshot`), `difftest.py:963-1000` (`diff_snapshots`), `difftest.py:1003-1013` (`diff_raw_packets_normalized`).
- **Issue**: `Java263Bot` captures `pos`, `xp_total`, `entities`, `containers`, `disconnected_reason`, `raw_packets`, `saturation` (`L213, L533`, not even included in `snapshot()`), `packet_counts`, `chunks_received` (collapsed to bool `chunks_received_gt0`), and `tick_rate`/`tick_frozen`/`tick_step_events`. Yet `diff_snapshots()` compares ONLY `logged_in`, `health`, `food`, `xp_level` (skipped in `cross_edition`), `chunks_received_gt0`, `block_updates`, and `open_windows`.
  - **Completely uncompared**: player position (`pos`), `saturation`, `xp_total`/`xp_progress`, spawned `entities` (types/counts/positions), `containers` (slot counts/contents), `chat_messages` (`L221`, never populated in `_handle_play_packet`), and `disconnected_reason`.
  - **Dead code**: `diff_raw_packets_normalized()` (`L1003-1013`) is never invoked anywhere in the repository; passing `--capture-raw` only serializes raw packets to JSON without diffing them or affecting `total_diffs`.

#### P0-2: False-Green Paths on Mutual Failure, Empty Suites, and `vanilla-only` Mode
- **Citations**: `difftest.py:1075-1091`, `difftest.py:1615`, `difftest.py:1810-1858`, `difftest.py:1974`.
- **Issue**:
  - **Mutual disconnect/login failure**: `run_scenario_on_port()` returns `{"ok": False, ...}`, but `main()` never checks `entry["vanilla"]["ok"]` or `entry["livingworld"]["ok"]`. If both servers fail login (or both disconnect mid-scenario) and the scenario omits `"expect": {"logged_in": true}`, `diff_snapshots()` sees `False == False`, `check_expectations()` returns `[]`, and `difftest.py` exits `0`.
  - **`--mode vanilla-only`**: For scripted scenarios (`L1810-1824`, `L1850-1851`), neither `check_expectations()` nor `diff_snapshots()` runs. Even if Vanilla fails login or crashes, `total_diffs == 0` -> exit `0`.
  - **Empty scenario list**: If `--scenarios-dir` matches 0 files or a suite JSON is `[]`, `results` is empty and `total_diffs == 0` -> exit `0`.

#### P0-3: Silent Skips for Two-Client Drivers on Non-Java Editions
- **Citations**: `difftest.py:1691-1695`, `difftest.py:1732-1736`, `difftest.py:1765-1769`.
- **Issue**: When `--edition bedrock` or `--edition crossplay` runs a suite containing `java_drowning_feedback`, `java_effect_feedback`, or `java_damage_feedback`, `main()` sets `entry["skipped"] = "requires Java two-client driver"` and `continue`s without incrementing `total_diffs` or tracking `skipped_count`. A run where 100% of scenarios are skipped exits `0`.

#### P1-1: Silent Exception Swallowing in Packet Handlers
- **Citations**: `difftest.py:489` (`PlayerPosition`), `L510` (`SectionBlocksUpdate`), `L524` (`AddEntity`), `L549` (`OpenScreen`), `L558` (`ContainerSetContent`), `L563` (`TickingState`), `L570` (`TickingStep`).
- **Issue**: All seven decoders wrap parsing in `except Exception: pass` with no decode-error list or failure counter. Truncated or malformed server packets are silently dropped instead of failing the test.

#### P1-2: Silent Exception Swallowing in Inter-Scenario Cleanup
- **Citations**: `difftest.py:1429-1430`, `L1443-1444`, `L1458-1459`.
- **Issue**: `_cleanup_between_scripted_scenarios()` silently ignores all cleanup exceptions (`except Exception: pass`) and discards the `bool` return value of `_cleanup_lw_non_player_entities()` (`L1448`). Failed block/entity/vitals resets silently leak state into the next scenario.

#### P1-3: Cross-Edition Comparison & `--scope-scenario-bounds` Blind Spots
- **Citations**: `difftest.py:982-994`, `difftest.py:1791-1795`.
- **Issue**:
  - In `cross_edition` mode, `block_updates` (`L985-987`) checks only coordinate presence `(pos_k in vb) != (pos_k in lb)` (never mapping/comparing block identity), and `open_windows` (`L992-994`) checks only list length (never window type).
  - With `--scope-scenario-bounds`, `block_updates` outside the padded bounding box (`pad=8`) are silently dropped (`L982-983`), masking runaway fluid flow, fire spread, explosions, or redstone side effects outside the box.

#### P1-4: Partial Tick-Trace Gate for `java_damage_feedback`
- **Citations**: `difftest.py:1922`.
- **Issue**: When `--damage-trace-dir` is enabled, `metadata_timing` and `motion_timing` are ONLY evaluated if `sc.get("hazard") == "lava" and sc.get("stop_health") == 4.0`. Other hazards (`cactus`, `magma`, `fire`, `water`) or other `stop_health` endpoints silently `continue` with zero timing verification.

#### P2-1..3: Float Precision Loss, Non-Deterministic Attack Target, and Missing Negative Controls
- **Citations**: `difftest.py:480, 522, 531, 533, 539` (hardcoded `round(..., 2)` / `round(..., 3)` hides `<0.005` float drift before comparison); `difftest.py:817-821` (`act == "attack"` with `entity_id == 0` picks `next(iter(bot.entities.keys()))`, which can include self if `player_eid` is present or vary by insertion order, unlike `fuzzer.py:_pick_target_entity_id`); `test_difftest_isolation.py` has no unit tests for `diff_snapshots()`, `check_expectations()`, `compute_scenario_bounds()`, or `main()` exit codes.

---

### 3.2 `tools/difftest/difftest_core.py`

#### P1-1: `normalize_raw_packet()` Masks Arbitrary `minecraft:keep_alive` Payloads Without Length Validation
- **Citations**: `difftest_core.py:134-135`.
- **Issue**: Any non-empty `payload_hex` for `minecraft:keep_alive` is unconditionally replaced with `"<NORM:keep_alive_id>"` without checking that the payload is valid hex or exactly 8 bytes (`i64`). A truncated 2-byte or corrupted 100-byte keep-alive packet normalizes identically to a valid 8-byte Vanilla keep-alive and passes.

#### P1-2: Silent Fallback on Malformed Raw Packets & Unmapped `add_entity` EIDs
- **Citations**: `difftest_core.py:137-140`, `L155-156`, `L159-171`, `L197-206`.
- **Issue**:
  - Invalid hex (`L138-140`) or truncated VarInt (`L155-156`, `L169-170`) silently returns the unnormalized dict with no error flag.
  - `canonicalize_snapshot()` (`L204-205`) calls `normalize_raw_packets()` without `entity_id_map` and without propagating `preserve_aliasing`, so `minecraft:add_entity` zeroes the 16-byte UUID but leaves raw session entity IDs unnormalized.

#### P1-3: `minimize_steps_ddmin()` Silently Returns Unminimized Steps When Failure Does Not Reproduce
- **Citations**: `difftest_core.py:312-313`.
- **Issue**: `if not _check(current): return list(steps)` returns the original step list identically to a genuinely irreducible failure, with no flag or exception indicating the predicate returned `False` on the full input.

#### P2-1..3: `NaN == NaN`, Signed Zero Default, and Thin Negative-Control Suite
- **Citations**: `difftest_core.py:269-270` (`NaN == NaN` treated as equal—two broken `NaN` traces report 0 diffs); `difftest_core.py:233, 271-274` (`strict_signed_zero=False` by default masks `-0.0` vs `+0.0`); `test_difftest_core.py` (only 4 tests—zero tests for `normalize_raw_packet`, `canonicalize_snapshot`, `preserve_aliasing=True`, `strict_signed_zero=True`, `type_mismatch`, `missing_key`/`extra_key`, `length_mismatch`, or non-reproducing `ddmin`).

---

### 3.3 `tools/difftest/damage_feedback.py`

#### P0-1: `--check-feedback ORACLE CANDIDATE` CLI Never Runs `compare_contact_traces()`
- **Citations**: `damage_feedback.py:492-498`.
- **Issue**: Despite taking two positional files (`ORACLE`, `CANDIDATE`), `--check-feedback` only runs `check_contact_feedback()` independently on each file and never invokes `compare_contact_traces(oracle, candidate)`. Two traces with different hit counts, different window counts, or diverging packet streams both print `PASS` and exit `0`.

#### P1-1: Spurious Extra `set_entity_data` / `set_health` Packets With Wrong HP Are Silently Ignored
- **Citations**: `damage_feedback.py:364-377`.
- **Issue**: Between hits `[first+1, end)`, `check_contact_feedback()` only appends to `matching_meta` / `matching_set_health` when `abs(hp_val - expected_hp) <= 1e-6`. Any additional `set_entity_data` (with a wrong health float) or extra `set_health` (with a wrong health float, e.g., `12.0` when `19.0` is expected) is silently ignored as long as one matching packet exists.

#### P1-2: Overly Loose Sound Position & Pitch Tolerances
- **Citations**: `damage_feedback.py:334-337`, `L349-352`.
- **Issue**:
  - `sx, sy, sz` are encoded in `1/8`-block fixed-point units (`player` at `(0.5, 100, 0.5)` -> `(4, 800, 4)`). The bounds `abs(sx - 4) <= 32`, `abs(sy - 800) <= 40`, `abs(sz - 4) <= 32` permit **`±4.0` full blocks in X/Z and `±5.0` full blocks in Y**.
  - Hurt sound pitch (`L334`) allows `0.75 <= pitch <= 1.25`, wider than Vanilla `LivingEntity.getVoicePitch()`'s exact `[0.8, 1.2]` envelope.

#### P1-3: Missing Hit-Count Floor & Unvalidated `--damage-types` Mode
- **Citations**: `damage_feedback.py:106-123`, `L301-302`.
- **Issue**: `check_contact_feedback()` checks only `if not events:` (≥1 hit), so a 21-sample run that drops subsequent hits still passes. Meanwhile, `--damage-types` (`L106-123`) has no validator/comparator at all and is incompatible with `check_contact_feedback()`.

#### P2-1..2: Missing Negative-Control Tests & Sound Seed Check
- **Citations**: `test_damage_metadata.py:84-175`, `damage_feedback.py:333, 348`.
- **Issue**: `test_damage_metadata.py` has no negative controls for `lava` burn-order failures (`L383-390`), `hurt_animation` rejection (`L306-309`), victim receiving explicit hurt sounds (`L354-356`), spurious extra wrong-HP `set_health` packets, or `--check-feedback` CLI exit codes.

---

### 3.4 `tools/difftest/fuzzer.py`

#### P0-1: Silent Fallback to Pre-Existing Server on `--lw-port`
- **Citations**: `fuzzer.py:1230-1231`.
- **Issue**: `if args.connect_existing or _port_is_open(args.host, args.lw_port): reused_existing_lw = True`. Even when the caller explicitly passes `--lw-bin ./livingworld.exe` without `--connect-existing`, if any process already holds port `25565`, `fuzzer.py` silently skips spawning `--lw-bin`, sets `lw_proc = None` and `lw_log_path = None` (disabling crash detection and panic-log scanning), and fuzzes the stale process instead.

#### P0-2: `--use-oracle` Mode Lacks Isolation, SHA-1 Verification, and Full Snapshot Diffing
- **Citations**: `fuzzer.py:1153-1160`, `fuzzer.py:1336-1337`.
- **Issue**:
  - `JavaOracleServer` is launched without `JAVA_ORACLE_SHA1` verification and without `_configure_oracle_isolation()` (`spawn_mobs`, `random_tick_speed`, `advance_weather`), risking non-deterministic drift.
  - Differential comparison calls `diff_snapshots(van_res, lw_res, scenario_bounds=bounds)` (`L1337`), inheriting all `diff_snapshots()` blind spots (`pos`, `entities`, `containers`, `saturation`, `xp_total`, `chat_messages`) AND unconditionally filtering out-of-bounds block updates.

#### P1-1: Overly Loose Invariants in `check_livingworld_invariants()`
- **Citations**: `fuzzer.py:827-865`.
- **Issue**:
  - `hp` accepts `0.0..1024.0` (`L845`) rather than scenario-appropriate bounds (`0..20` without max-health attributes).
  - `pos` (`L848-854`) checks only `math.isfinite(v)` — values like `1e30` or `y = -1e10` pass.
  - `xp_level` (`L859`) checks only `>= 0` with no upper bound.

#### P1-2: Silent Shrinker Budget Exhaustion & Unasserted `--dry-run --shrink` Check
- **Citations**: `fuzzer.py:891-892`, `L1142-1151`, `L1361`, `L1442`.
- **Issue**:
  - When `evals >= max_evals` in `minimize_steps()`, `_test()` returns `False` (indistinguishable from "does not reproduce") and silently returns a non-1-minimal sequence with no `budget_exhausted` indicator.
  - In `--dry-run --shrink`, `dry_run_shrink_check["verified"]` (`L1150`) is recorded in JSON/Markdown but never checked against exit code (`L1442`: `sys.exit(0 if len(failures) == 0 else 1)`), so a broken shrinker exits `0`.

#### P1-3: `--malformed-wire` Invariant Mismatch
- **Citations**: `fuzzer.py:349-358`, `L524-528`, `L827-843`.
- **Issue**: `--malformed-wire` injects `truncated_varint`, `invalid_pid`, `nan_move`, and `bad_click`, but `check_livingworld_invariants()` still requires `logged_in == True` and `disconnected_reason is None`. A compliant server that cleanly disconnects a client sending `NaN` coordinates is flagged as a failure, whereas a server that silently ignores malformed packets passes.

#### P2-1..2: `--dry-run --malformed-wire` Bug & Unreported `server_restarts`
- **Citations**: `fuzzer.py:1127` (omits `malformed_wire=args.malformed_wire` in determinism self-check); `fuzzer.py:1271, 1309, 1410-1436` (`server_restarts` counter is incremented on crash recovery but never emitted in `summary` or Markdown report).

---

### 3.5 `tools/difftest/worldgen_diff.py`

#### P0-1: Exit Code `0` Even at 0.00% Worldgen Parity
- **Citations**: `worldgen_diff.py:1044`.
- **Issue**: `return 0 if total_common == total_target and v_decode_errs == 0 and lw_decode_errs == 0 else 1`. As long as chunks arrive and don't throw during decode, `worldgen_diff.py` returns `0` even if 0% of blocks, 0% of biomes, and 0% of heightmaps match Vanilla. There are no CLI parity threshold flags (`--min-block-match`, `--min-biome-match`, `--require-exact-hash`).

#### P0-2: Silent Coercion of Out-of-Bounds Palette Indices to Air (`0`)
- **Citations**: `worldgen_diff.py:139`.
- **Issue**: `out[idx] = palette[pi] if pi < pal_len else 0`. Corrupt paletted containers with `pi >= pal_len` silently decode to `minecraft:air` with `lw_decode_errors == 0` instead of raising `ValueError`.

#### P1-1: Silent Swallowing of Biome Registry Parse Errors
- **Citations**: `worldgen_diff.py:292-310`.
- **Issue**: `_maybe_capture_biome_registry()` catches `except Exception: pass` (`L309-310`). On failure, `self.biome_registry` remains `[]` and `biome_name()` (`L613-616`) silently falls back to `biome#{bid}` raw IDs without flagging a decode error.

#### P1-2: Uncompared Block Entities, Lighting, and Trailing Section Bytes
- **Citations**: `worldgen_diff.py:165-218`, `L571-740`.
- **Issue**:
  - `decode_level_chunk_with_light()` stops at the end of `sec_buf`, completely ignoring block entities (spawners, loot chests, signs) and sky/block light arrays.
  - `sec_bytes_used != sec_bytes_total` (`L216-217`) is recorded but never asserted or counted as an error.

#### P1-3: Missing Heightmaps Silently Skipped Without Error
- **Citations**: `worldgen_diff.py:671-689`.
- **Issue**: `if v_ws and l_ws:` and `if v_mb and l_mb:` silently skip comparison when either side omits `WORLD_SURFACE` (1) or `MOTION_BLOCKING` (4), reporting `0.0` MAE and exiting `0`. Other heightmap types (`OCEAN_FLOOR`, `MOTION_BLOCKING_NO_LEAVES`) are never compared.

#### P1-4: Missing Oracle JAR SHA-1 Check & Zero Unit Tests / Negative Controls
- **Citations**: `worldgen_diff.py:872-875`.
- **Issue**: Does not verify `JAVA_ORACLE_SHA1` on `server.jar`, and no `test_worldgen_diff.py` exists to verify that bad palette indices, mismatched blocks/biomes, missing heightmaps, or truncated sections fail.

#### P2-1..2: Aggregate Metric Distortion
- **Citations**: `worldgen_diff.py:938-941` (cross-seed `agg_block_diffs`/`agg_biome_diffs` aggregate from per-seed top-10 slices instead of full counters, undercounting #11+ diffs); `worldgen_diff.py:964-969` (unweighted mean of per-seed percentages/MAEs instead of chunk-weighted totals).

---

### 3.6 `tools/difftest/coverage_report.py`

#### P1-1: Static Cross-Registry Inflation & Comment/Dead-Code Harvesting
- **Citations**: `coverage_report.py:340-344`, `L389-393`, `L395-467`.
- **Issue**:
  - `scan_scenarios()` (`L340-344`) and `scan_goose_tests()` (`L389-393`) match any `minecraft:<id>` and credit **all 7 registries** (`block`, `item`, `entity_type`, `enchantment`, `mob_effect`, `potion`, `biome`) containing that ID. Thus `setblock 0 64 0 minecraft:stone` inflates `item` coverage without ever testing an item.
  - `scan_goose_tests()` (`L376-467`) scans raw `.goose` text without stripping comments (`//`, `/* */`), so TODO comments or commented-out tests are counted as covered.

#### P1-2: Unverified Blanket Credit for Login/Action Packets & `coverage_references`
- **Citations**: `coverage_report.py:47-96`, `L274-296`.
- **Issue**:
  - Every scenario JSON automatically credits all 20 `SCENARIO_LOGIN_PACKETS` (`L282-284`) and all clientbound `SCENARIO_ACTION_PACKETS` (`L290-293`) regardless of whether steps exist or packets were actually received.
  - `coverage_references` (`L274-280`) allows any scenario to self-declare arbitrary registry coverage and pass `--require-scenarios` with zero steps.

#### P1-3: Zero Unit Tests & Silent Offline CI Skip
- **Citations**: `.github/workflows/ci.yml:334-340`, `tools/difftest/` (no `test_coverage_report.py`).
- **Issue**: No unit tests verify `scan_scenarios()`, `scan_goose_tests()`, `--require-scenarios`, or `--require-runtime` exit codes. In CI, missing `.cache/mc-26.3` reports silently skips `coverage_report.py`, and when present CI runs only `--summary` (always exits `0`).

#### P2-1..3: Silent Typo Ignore on `packets`, Brittle Loop Regexes, Unused Lookup
- **Citations**: `coverage_report.py:285-287, 294-296` (unknown packet names in `sc["packets"]` / `step["packet"]` silently ignored instead of raising `ValueError` like `coverage_references`); `L379-386` (hardcoded magic counts `35723`, `1..44`, `67`, `1658`); `L363-366` (`pkt_by_short` computed and never used).

---

## 4. Concrete Remediation Plan

### P0 — Close False-Green Gates Immediately
1. **`worldgen_diff.py`**:
   - Add CLI parity gates (`--min-block-match`, `--min-biome-match`, `--min-ws-match`, `--require-exact-hash`, defaulting to strict non-zero failure if any decode error, missing heightmap, or `sec_bytes_used != sec_bytes_total` occurs).
   - Raise `ValueError(f"Palette index {pi} >= {pal_len}")` at `worldgen_diff.py:139` instead of coercing to `0`.
   - Verify `JAVA_ORACLE_SHA1` on `args.jar` (matching `difftest.py:1633-1636`).
2. **`difftest.py`**:
   - Fail `total_diffs` whenever `entry[side]["ok"]` is `False` (in `both`, `livingworld-only`, and `vanilla-only`), whenever `scenarios` is empty, or whenever all scenarios are skipped (add `--allow-skipped` opt-in if needed).
   - Expand `diff_snapshots()` to compare `pos` (with explicit documented tolerance or exact match), `saturation`, `xp_total`, `entities` (count + type + normalized positions), `containers`, `disconnected_reason`, and decoded `system_chat` messages.
   - Wire `diff_raw_packets_normalized()` into `main()` behind `--compare-raw` (or automatically when `--capture-raw` + `--mode both` is set).
3. **`fuzzer.py`**:
   - Never silently fall back to an existing listener on `--lw-port` when `--lw-bin` is given without `--connect-existing`; fail fast with `RuntimeError("Port already in use; pass --connect-existing or choose another --lw-port")`.
   - In `--use-oracle` mode, verify `JAVA_ORACLE_SHA1` and call `_configure_oracle_isolation()` before running scenarios.
4. **`damage_feedback.py`**:
   - In `--check-feedback ORACLE CANDIDATE` (`L492-498`), call `compare_contact_traces(oracle_trace, candidate_trace, normalize_session=True)` in addition to `check_contact_feedback()` and fail exit code on any diff.

### P1 — Tighten Assertions, Decode Integrity & Negative Controls
5. **`difftest.py`**:
   - Replace `except Exception: pass` in `_handle_play_packet()` (`L489-570`) with `self.decode_errors.append(...)`, expose `decode_errors` in `snapshot()`, and fail `check_expectations()` / `diff_snapshots()` when non-empty.
   - Surface cleanup errors in `_cleanup_between_scripted_scenarios()` instead of swallowing them.
   - Extend `--damage-trace-dir` timing checks beyond `lava` + `stop_health=4.0` (or explicitly fail if an unsupported hazard requests `--damage-trace-dir`).
6. **`damage_feedback.py`**:
   - Reject any unexpected `set_health` or victim `set_entity_data` health change between hits (`L364-377`) instead of silently ignoring non-matching HP values.
   - Tighten sound position tolerance from `±32/±40` (`±4–5` blocks) to `±8` (`±1.0` block) and hurt pitch to `[0.8, 1.2]` (exact Vanilla `getVoicePitch()` bounds).
   - Enforce expected hit count (or `stop_health` match) rather than merely `len(events) >= 1`.
7. **`difftest_core.py`**:
   - Validate `minecraft:keep_alive` payload is valid 8-byte hex before masking (`L134-135`), and raise/flag malformed hex or VarInt in `normalize_raw_packet()`.
   - Return `(minimized, reproduced)` or raise when `minimize_steps_ddmin()` fails to reproduce on the full input (`L312-313`).
8. **`fuzzer.py`**:
   - Tighten `check_livingworld_invariants()` (`health` `0..20` unless max-health modifier present, `pos` within world border `±30_000_000` and Y `[-128, 512]`, `xp_level` bounded).
   - Fail `--dry-run --shrink` if `not dry_run_shrink_check["verified"]`; pass `malformed_wire=args.malformed_wire` at `L1127`; report `server_restarts` and shrinker `budget_exhausted` in `summary`.
9. **`worldgen_diff.py`**:
   - Record biome-registry parse failures into `chunk_decode_errors` instead of `except Exception: pass`; assert `sec_bytes_used == sec_bytes_total`; treat missing `WORLD_SURFACE`/`MOTION_BLOCKING` heightmaps as explicit failures; aggregate full `Counter`s across seeds with chunk-weighted averages; add block-entity count/type comparison.
10. **`coverage_report.py`**:
    - Strip `//` and `/* */` comments in `scan_goose_tests()`, stop cross-crediting `block` IDs into `item`/`biome`/etc. on generic regex matches, raise `ValueError` on unknown `packets` in scenario JSON, and clearly separate `declared_references` from `command_exercised` in the report.

### P2 — Negative-Control Test Suites to Add
- **`tools/difftest/test_worldgen_diff.py` (new)**: Negative controls for OOB palette index (must raise), truncated section/trailing bytes, corrupt biome registry, missing heightmap, 0%-match exit code (must be `1`), and chunk-weighted multi-seed aggregation.
- **`tools/difftest/test_coverage_report.py` (new)**: Negative controls ensuring commented-out IDs are ignored, `setblock minecraft:stone` does not credit `item`, unknown `packets` fail, and `--require-scenarios` / `--require-runtime` return `1` on gaps.
- **Extend `test_difftest_core.py`**: Add negative controls for malformed `keep_alive` length, `normalize_raw_packet` on `custom_payload`/`add_entity`, `preserve_aliasing=True`, `strict_signed_zero=True`, `type_mismatch` (`1` vs `1.0`, `True` vs `1`), `missing_key`/`extra_key`, `length_mismatch`, and non-reproducing `ddmin`.
- **Extend `test_damage_metadata.py`**: Add negative controls for lava burn ordering, `hurt_animation` presence, victim explicit hurt sound, extra wrong-HP `set_health`, loose sound coordinates, and `--check-feedback` CLI divergence exit code.
- **Extend `test_difftest_isolation.py` & `test_fuzzer.py`**: Add negative controls for `diff_snapshots()` blind-spot fields (`pos`, `entities`, `containers`, `disconnected_reason`), mutual-login-failure exit code, `fuzzer.py` occupied-port refusal, and shrinker budget exhaustion.
