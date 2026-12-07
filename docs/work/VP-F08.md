# VP-F08 — Differential Fuzzer Audit & Fixes (`tools/difftest/fuzzer.py`)

**Agent:** F08 (`VP-F08`)  
**Owned paths:** `tools/difftest/fuzzer.py`, `docs/work/VP-F08.md`  
**Protocol target:** Java 26.3 / Protocol 777 (reusing `tools/difftest/difftest.py` and `tools/oracle/run_java_oracle.py`)

---

## 1. Audit Findings

### 1.1 Determinism & Session Isolation
1. **Wall-clock loop timer in `FuzzJava263Bot.pump`** (`tools/difftest/fuzzer.py:229-231` prior -> `234-236` fixed): Used `time.time()` instead of `time.monotonic()`, inconsistent with `Java263Bot.pump` and `main()`.
2. **Stale hardcoded `window_id=1` on container clicks/closes** (`tools/difftest/fuzzer.py:570-580` prior -> `193, 208-209, 278-279, 595-606, 694-699` fixed): Vanilla Java 26.3 increments `window_id` on every `OpenScreen` (`0x3C`) packet. Multi-container scenarios and `--reuse-session` runs always sent `window_id=1`, causing subsequent clicks/closes to be silently ignored by the server.
3. **Non-deterministic & self-targeting entity selection** (`tools/difftest/fuzzer.py:587-600` prior -> `613-621, 702-717` fixed): `next(iter(bot.entities.keys()))` depended on insertion order and did not exclude `bot.player_eid`.
4. **Incomplete state reset & `--reuse-session` carryover** (`tools/difftest/fuzzer.py:516-525, 1038` prior -> `528-545, 1113` fixed):
   - `isolate_state` defaulted to `False` when `--reuse-session` was used without `--use-oracle`/`--shrink`, leaking world/inventory/position state across scenarios.
   - Even when `isolate_state=True`, the bot did not close an open container (`active_window_id`), reset `sprinting`/`sneaking` flags, or clear `bot.entities`.
5. **Known acceptable wall-clock use**: `FuzzJava263Bot.send_chat` (`tools/difftest/fuzzer.py:282`) intentionally keeps `int(time.time() * 1000)` because Vanilla 26.3 chat packet validation checks message timestamps against wall-clock time.

### 1.2 Scenario Diversity
- All 9 canonical categories (`ACTION_CATEGORIES`) were guaranteed via `mandatory_ops`, but action parameters were narrow:
  - `use_item` was fixed to `hand=0`, `yaw=0.0`, `pitch=0.0` (never exercised offhand or view angles).
  - `container_click` was fixed to `mode=0` (never exercised shift-click / quick-move `mode=1`).
  - `interact_entity` was fixed to `hand=0`.
- **Fixed** (`tools/difftest/fuzzer.py:390-445, 586-594`): Seeded deterministic selection of `hand in [0, 1]`, `yaw`/`pitch` for `use_item`, `mode in [0, 1]` for `container_click`, and `hand in [0, 1]` for `interact_entity`.

### 1.3 Failure Minimization (`minimize_steps` & `_shrink_reproduces`)
1. **Unmemoized `ddmin` + redundant 2-chunk complements** (`tools/difftest/fuzzer.py:692-764` prior -> `759-838` fixed): `minimize_steps` had no candidate cache and ran the complement loop even when `len(chunks) == 2` (re-testing the exact same two chunks already evaluated). On `--dry-run --shrink` (16 steps -> 2 steps), this burned **53 evaluations**.
2. **Failure-signature drift during shrinking** (`tools/difftest/fuzzer.py:1104-1113` prior -> `720-722, 1195-1206` fixed): `_shrink_reproduces` accepted *any* non-empty `cand_issues`, allowing a transient disconnect or unrelated invariant error to hijack a minimized regression away from the original divergence.

### 1.4 Parity Checking Rigor
1. **Missing `scenario_bounds` filtering in oracle diffs** (`tools/difftest/fuzzer.py:1085` prior -> `62, 1168-1176` fixed): `diff_snapshots(van_res, lw_res)` omitted `scenario_bounds=compute_scenario_bounds(...)`, allowing out-of-bounds ambient world updates (as previously seen in `docs/work/W6-FUZZ-02.md` at `block[-40,-61,39]`) to trigger false divergences.
2. **Unchecked Vanilla oracle failures** (`tools/difftest/fuzzer.py:1076-1085` prior -> `1159-1166` fixed): `_evaluate` did not check `van_res.get("ok")`, so oracle connection/disconnect failures were misreported purely as snapshot diffs without an explicit `oracle_ok` error.
3. **Incomplete LivingWorld runtime invariants** (`tools/difftest/fuzzer.py:672-689` prior -> `725-756` fixed): `check_livingworld_invariants` checked `health` (`0..1024`) but did not validate finite 3D `pos`, `food` (`0..20`), or `xp_level` (`>= 0`), and used `math.isnan` instead of `math.isfinite`.

---

## 2. Summary of Fixes Made (`tools/difftest/fuzzer.py`)

- Imported `compute_scenario_bounds` from `difftest` (`tools/difftest/fuzzer.py:62`) and passed rebased `scenario_bounds` to `diff_snapshots` (`tools/difftest/fuzzer.py:1168-1176`).
- Added explicit `oracle_ok` check when `van_res.get("ok")` is `False` (`tools/difftest/fuzzer.py:1159-1166`).
- Expanded `check_livingworld_invariants` to validate finite `health`, finite 3D `pos`, `food` (`0..20`), and `xp_level` (`>= 0`) (`tools/difftest/fuzzer.py:725-756`).
- Switched `FuzzJava263Bot.pump` to `time.monotonic()` (`tools/difftest/fuzzer.py:234-236`).
- Added `FuzzJava263Bot.active_window_id` tracking on `0x3C` OpenScreen / `close_container` (`tools/difftest/fuzzer.py:193, 208-209, 278-279`) and `_resolve_active_window_id` (`tools/difftest/fuzzer.py:694-699`).
- Added deterministic `_pick_target_entity_id` excluding `bot.player_eid` (`tools/difftest/fuzzer.py:702-717`).
- Strengthened `isolate_state` to close open containers, clear `sprinting`/`sneaking`/`entities`, and enable isolation by default for `--reuse-session` (`tools/difftest/fuzzer.py:528-545, 1113`).
- Diversified seeded `use_item` (`hand`, `yaw`, `pitch`), `container_click` (`mode in [0, 1]`), and `interact_entity` (`hand in [0, 1]`) (`tools/difftest/fuzzer.py:390-445, 586-594`).
- Memoized `minimize_steps` and skipped redundant 2-chunk complements (`tools/difftest/fuzzer.py:759-838`), cutting the 16->2 dry-run shrinker evaluations from **53 -> 26** (`-50.9%`).
- Added `_issue_signature` (`tools/difftest/fuzzer.py:720-722`) and enforced overlapping issue-field preservation in `_shrink_reproduces` (`tools/difftest/fuzzer.py:1197-1206`).

---

## 3. Verification

### Completed Offline Verification
- `python -m py_compile tools/difftest/fuzzer.py` — **PASS**
- `python -m unittest tools/difftest/test_fuzzer.py -v` — **PASS** (`2/2` tests OK)
- `python tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 42 --dry-run --shrink --report ""` — **PASS** (`3/3` passed, `9/9` categories covered, `dry_run_shrink_check`: `16 -> 2` steps in `26` evals, `verified: true`)
- Direct unit assertions (`ALL_CHECKS_PASSED`): scenario determinism, 9/9 category coverage, shrinker memoization (`26` evals), `check_livingworld_invariants` (`pos_valid`, `food_valid`, `xp_level_valid`), `_resolve_active_window_id`, `_pick_target_entity_id`, and `_issue_signature`.

### Pending Live Verification (Not Run per WP-F08 Rules)
Because `goose build`, `goose run`, and `server.jar` are prohibited in WP-F08, live execution should be run in the integration verification wave:
1. LivingWorld-only smoke & reuse-session isolation:  
   `python -X utf8 tools/difftest/fuzzer.py --scenarios 10 --ticks 100 --seed 42 --lw-bin ./livingworld.exe --reuse-session`
2. Differential oracle + shrinker verification against Vanilla Java 26.3:  
   `python -X utf8 tools/difftest/fuzzer.py --scenarios 10 --ticks 100 --seed 42 --lw-bin ./livingworld.exe --use-oracle --oracle-step 4 --shrink`
