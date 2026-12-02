# W7-ICR-06 — Close ICR-W6-HYGIENE-01-1 (0 Domain `Edition.Java` Branches)

- **Branch**: `wp/w7-icr-06` (from `main` @ `da7fa18`)
- **Worktree**: `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-06`
- **Owned Paths**:
  - `src/entity/player/types.goose`
  - `src/entity/player/vitals_env.goose`
  - `src/entity/player/vitals_spawn.goose`
  - `docs/work/W7-ICR-06.md`

---

## 1. Objective & Closure of `ICR-W6-HYGIENE-01-1`

Closed `ICR-W6-HYGIENE-01-1` (from `docs/work/W6-HYGIENE-01.md`) by migrating the final 8 indirect domain `Edition.Java` branches across `src/entity/player/` to `combat::is_bedrock_mechanics()` (`mechanics.mode`), eliminating all domain `Edition.Java` branches across `src/{core,gameplay,world,entity,command,plugin}/`.

---

## 2. Changes Applied (Owned Paths Only)

| File | Change |
| :--- | :--- |
| `src/entity/player/types.goose` | Updated `uses_java_player_mechanics()`, `cleared_fire_ticks_for()`, and `initial_fire_ticks_for_edition()` (lines 412-426) to use `!combat::is_bedrock_mechanics()` instead of `p.edition == version::Edition.Java` / `ed == version::Edition.Java`, removing the unused player/edition parameters. |
| `src/entity/player/vitals_env.goose` | Removed unused `import core.version;` and updated all 6 call sites (`uses_java_player_mechanics()` at lines 18, 95, 226, 228; `cleared_fire_ticks_for()` at lines 76, 188) to the parameterless `mechanics.mode` helpers. |
| `src/entity/player/vitals_spawn.goose` | Removed unused `import core.version;` and updated both call sites (`cleared_fire_ticks_for()` at line 142; `uses_java_player_mechanics()` at line 145) to the parameterless `mechanics.mode` helpers. |

### Domain `Edition.Java` Branch Audit (`src/{core,gameplay,world,entity,command,plugin}/`)
- **Before**: 8 domain `Edition.Java` branches (6 in `vitals_env.goose` + 2 in `vitals_spawn.goose`, backed by 2 `== version::Edition.Java` comparisons in `types.goose:417,425`).
- **After**: **0 domain `Edition.Java` branches** (the sole remaining literal `Edition.Java` occurrence across all 6 domain directories is the `Player` struct field default `edition: version::Edition = version::Edition.Java` at `src/entity/player/types.goose:155`, which is not a branch).

---

## 3. Verification Results

1. `goose format --check src tests tools livingworld.goose`: **PASS** (0 errors, 0 warnings)
2. `goose check livingworld.goose`: **PASS** (0 errors, 0 warnings)
3. `goose check tests/run_tests.goose`: **PASS** (0 errors, 0 warnings)
4. `goose run tests/run_tests.goose`: **PASS** (`=== ALL TESTS PASSED ===`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-06\livingworld.exe livingworld.goose`: **PASS**
6. `python -X utf8 tools/cli/check_deps.py`: **PASS** (`382 .goose files`, `2169 internal import edges`, `0` violations, `0` cycles)

---

## 4. Open Items / ICRs

- None.
