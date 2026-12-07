# WP VP-F05 — Difftest Runner & Damage Feedback Audit (`tools/difftest/difftest.py`, `tools/difftest/damage_feedback.py`)

- **Agent**: F05 (`VP-F05`)
- **Owned Paths**: `tools/difftest/difftest.py`, `tools/difftest/damage_feedback.py`, `docs/work/VP-F05.md`
- **Scope**: Static audit, verified harness bug fixes (without weakening parity checks), and pure-Python unit/smoke verification. No `goose build`, `goose run`, or `server.jar` invocations were executed in this worker lane.

## 1. Evidence-Backed Findings

### A. `tools/difftest/difftest.py`
1. **Weak `open_windows` comparison (`tools/difftest/difftest.py:996-997`)**:
   `diff_snapshots()` only compared `len(vs.get("open_windows", [])) != len(ls.get("open_windows", []))`. In same-edition Java vs. Java comparisons, opening the wrong menu type (e.g., furnace `type: 14` vs. chest `type: 2`) produced zero diffs as long as counts matched.
2. **4-token `tp` / `teleport` dropped in bounds derivation (`tools/difftest/difftest.py:949-950`)**:
   `compute_scenario_bounds()` required `len(parts) >= 5` for `("summon", "tp", "teleport")` and read `parts[2..4]`, silently ignoring valid 4-token self-teleport commands (`tp <x> <y> <z>`).
3. **World/isolation config divergence between Vanilla oracle and LivingWorld (`tools/difftest/difftest.py:1030-1102`, `1555-1575`)**:
   - `_prepare_lw_workdir()` correctly maps `level_type` containing `"flat"` to `world.type: superflat` (verified against `src/world/world/types.goose:115` and `src/server/server.goose:129-131`, which sets `rt.cfg.world.spawn_y = terrain::SUPERFLAT_SPAWN_Y`).
   - However, `_prepare_lw_workdir()` hardcoded `spawnMobs: false` and `weatherCycle: false` even when scenarios opted in via `_scenario_uses_mob_spawning()` / `_scenario_uses_weather_cycle()`, diverging from `_configure_oracle_isolation()` (`difftest.py:1175-1196`).
   - Launching `--lw-bin` in `main()` (`difftest.py:1564`) only passed `--no-tui` when `--damage-trace-dir` was set, unlike `damage_feedback.py:332` which passes `--no-tui` unconditionally for headless runs.

### B. `tools/difftest/damage_feedback.py`
1. **CWD-dependent `registries.json` lookup in `check_contact_feedback()` (`tools/difftest/damage_feedback.py:176`)**:
   `check_contact_feedback()` read `Path(".cache/mc-26.3/generated/reports/registries.json")` relative to CWD for `hazard == "lava"`, crashing with `FileNotFoundError` when invoked outside the repo root (unlike `load_feedback_registry()`, which resolved relative to `Path(__file__).resolve().parents[2]`).
2. **Silent `"cactus"` / `entity.player.hurt` fallback for `fire` and `water` hazards (`tools/difftest/damage_feedback.py:173`, `293-296`)**:
   CLI `--hazard` accepts `["cactus", "magma", "lava", "water", "fire"]`, but `load_feedback_registry()` silently mapped `"fire"` and `"water"` (and any unknown hazard) to damage type `"cactus"` and sound `"minecraft:entity.player.hurt"` instead of `"in_fire"` / `"minecraft:entity.player.hurt_on_fire"` and `"drown"` / `"minecraft:entity.player.hurt_drown"`. Likewise, `check_contact_feedback()` used `damage_per_hit = 1.0` for `"water"` instead of Vanilla's `2.0`.

### C. Cross-Reference on `.cache/vp_w1_core.json` (Non-Owned Root Causes)
Inspecting `.cache/vp_w1_core.json` (`total_diffs: 54` across 10 scenarios in `tools/difftest/scenarios/core_scenarios.json`):
- **Y=-60 vs. Y=64 divergence** (`furnace_open_and_smelt`, `chest_open_and_sync`: 4 diffs): Both Vanilla (`minecraft:flat`) and LivingWorld (`superflat`, `src/server/server.goose:129-131`) spawn at Y=-60, but scenario 1 (`login_move_and_chunk_load`) sends `move` to `(1.5, 64.0, 1.5)` (a 124-block jump). Vanilla rejects the move and snaps the bot back to `[6.5, -60.0, 5.5]`, causing later Y=64 `interact` steps to fail reach checks on Vanilla while succeeding on LivingWorld. (Owned by scenario/anticheat WPs, not F05.)
- **50 block diffs in `anvil_combine`, `zombie_vs_player`, `crop_growth_ticks`**: All are residual water/lava flow at `x=7..8, y=56..61, z=3..4` from scenario 3 (`lava_and_water_cobblestone`) falling through open air in a Y=-60 superflat world when `--scope-scenario-bounds` is not enabled.

## 2. Fixes Applied

- **`tools/difftest/difftest.py`**:
  - `compute_scenario_bounds`: Split `summon` vs. `tp`/`teleport` parsing so 4-token `tp <x> <y> <z>` and 5-token `tp <target> <x> <y> <z>` are both captured.
  - `diff_snapshots`: Tightened same-edition `open_windows` comparison to check ordered window `type` lists (`v_types != l_types`), preserving length-only comparison for `cross_edition=True`.
  - `_prepare_lw_workdir` & `main`: Added backward-compatible `spawn_mobs: bool = False` and `weather_cycle: bool = False` parameters, wired them in `main()` to match `_configure_oracle_isolation()`, and passed `--no-tui` unconditionally when spawning `--lw-bin`.
- **`tools/difftest/damage_feedback.py`**:
  - Added `_HAZARD_DAMAGE_TYPES`, `_HAZARD_HURT_SOUNDS`, and `_resolve_reports_dir()`.
  - Fixed `check_contact_feedback()` to resolve `registries.json` via `_resolve_reports_dir(reports_dir)` (CWD-independent) and set `damage_per_hit = 2.0` for `"water"`.
  - Fixed `load_feedback_registry()` to map `fire -> in_fire / entity.player.hurt_on_fire` and `water -> drown / entity.player.hurt_drown`, raising `ValueError` on unsupported hazards.

## 3. Verification

- **Executed (PASS)**:
  - `python -m unittest tools/difftest/test_difftest_isolation.py tools/difftest/test_difftest_core.py tools/difftest/test_damage_metadata.py tools/difftest/test_tick_lockstep.py` → `Ran 20 tests in 0.337s — OK`.
  - Python smoke assertions verified: same-edition `open_windows` type mismatch detection vs. `cross_edition=True`, 4-token and 5-token `tp` bounds parsing, distinct `fire`/`water`/`cactus` damage & sound IDs, and CWD-independent `check_contact_feedback()` for `lava` from `tempfile.gettempdir()`.
- **Deferred to Prime Orchestrator (requires exclusive build/oracle lock)**:
  - Live `difftest.py --use-oracle --lw-bin ...` run against Java 26.3 `server.jar` and rebuilt `livingworld.exe` (including `player_damage_feedback.json` with `--damage-trace-dir`).
