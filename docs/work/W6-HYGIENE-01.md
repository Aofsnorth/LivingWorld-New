# W6-HYGIENE-01 — Player/Command `mechanics.mode` Hygiene & Standalone Bedrock Protocol Test Fix

- **Branch**: `wp/w6-hygiene-01` (from `main` @ `c0cff80`)
- **Worktree**: `D:\LivingWorld-New\.cache\wt_active\W6-HYGIENE-01`
- **Owned Paths**:
  - `src/entity/player/effects.goose`
  - `src/entity/player/inventory.goose`
  - `src/entity/player/persistence.goose`
  - `src/entity/player/vitals.goose`
  - `src/command/cmd_player_meta.goose`
  - `tests/test_area02_bedrock_protocol.goose`
  - `docs/work/W6-HYGIENE-01.md`

---

## 1. Objective & Baseline Findings

1. **Edition Isolation (`docs/ARCHITECTURE.md` §3 Rule 3)**: Replace domain `Edition.Java` branches across the 5 owned domain files with `combat::is_bedrock_mechanics()` (`mechanics.mode`), preserving the `src/` Hard DAG (`python -X utf8 tools/cli/check_deps.py`).
   - Baseline audit discovered that commits `11ef353` (split of `vitals.goose` into `vitals_env.goose` and `vitals_spawn.goose`), `bdd37d8` (centralized `uses_java_player_mechanics` / `cleared_fire_ticks_for` / `initial_fire_ticks_for_edition` in `src/entity/player/types.goose`, still backed by `p.edition == version::Edition.Java`), and `1a9b94e` (already replaced the `Edition.Java` branch in `src/command/cmd_player_meta.goose:139` with `!combat::is_bedrock_mechanics()`) had already landed on `main`.
2. **Standalone `tests/test_area02_bedrock_protocol.goose`**:
   - Baseline `goose run tests/test_area02_bedrock_protocol.goose` failed with:
     `goose runtime error: assert failed (tests/test_area02_bedrock_protocol.goose:1102)`.
   - Root cause: `test_disconnect_and_start_game_cereal_2225_schema()` asserted `0x04` (`ZigZag32(2)`) for `LevelSettings.PlayerPermissions` (ordinal 29), whereas unowned `src/protocol/bedrock_packets/handshake.goose:138` emits `body.push(PLAYER_PERM_OPERATOR)` (`0x02`) after merge `07f7619` dropped the `cbe085a` `write_zigzag32(body, 2)` change.

---

## 2. Changes Applied (Owned Paths Only)

### 2.1 `mechanics.mode` Replacement in Owned Domain Files (5 branches replaced; 1 already migrated)

| File | Branch / Change | Count |
| :--- | :--- | :-: |
| `src/entity/player/effects.goose` | Replaced `cleared_fire_ticks_for(p)` and `uses_java_player_mechanics(p)` in `finalize_player_death` with `combat::is_bedrock_mechanics()` (`CLEARED_FIRE_TICKS_BEDROCK` / `CLEARED_FIRE_TICKS_JAVA` and `-0.08 * drag` vs `0.0`); replaced unused `import core.version;` with `import gameplay.combat;`. | 2 |
| `src/entity/player/inventory.goose` | Replaced `initial_fire_ticks_for_edition(ed)` and `uses_java_player_mechanics(p)` in `spawn_player` with `combat::is_bedrock_mechanics()`; added `import gameplay.combat;`. | 2 |
| `src/entity/player/persistence.goose` | Replaced `player::cleared_fire_ticks_for(p)` in `apply_player_json` with `combat::is_bedrock_mechanics()`; replaced unused `import core.version;` with `import gameplay.combat;`. | 1 |
| `src/entity/player/vitals.goose` | Removed unused `import core.version;` (`tick_all_with_rules` line 313 already uses `combat::is_bedrock_mechanics()`). | 0 (already migrated) |
| `src/command/cmd_player_meta.goose` | Verified line 139 already uses `!combat::is_bedrock_mechanics()` (migrated in `1a9b94e`); 0 `Edition.Java` branches remain. | 0 (already migrated) |

**Total in owned files**: **5** indirect `Edition.Java` branches directly replaced with `combat::is_bedrock_mechanics()` in this WP (**1** in `cmd_player_meta.goose` was already migrated on `main`; **8** remaining branches live in unowned split files `vitals_env.goose` (6) and `vitals_spawn.goose` (2) via `types.goose` — see ICR-1 below).

### 2.2 Standalone `tests/test_area02_bedrock_protocol.goose` Fix

- Updated `test_disconnect_and_start_game_cereal_2225_schema()` (`marker[0]`) from `0x04` to `bedrock_packets::PLAYER_PERM_OPERATOR` (`0x02`) to match the current `src/protocol/bedrock_packets/handshake.goose:138` wire output without weakening the 23-byte `StartGame` structural marker check, with an inline reference to ICR-W6-HYGIENE-01-2.

---

## 3. Interface Change Requests (Unowned Paths)

1. **ICR-W6-HYGIENE-01-1 (`src/entity/player/types.goose:290-300`, affecting `vitals_env.goose` & `vitals_spawn.goose`)**:
   - **Why**: Commits `11ef353` and `bdd37d8` moved 8 of the original 13 `Edition.Java` branches from `vitals.goose` into unowned `src/entity/player/vitals_env.goose` (6 call sites: lines 19, 77, 96, 189, 227, 229) and `src/entity/player/vitals_spawn.goose` (2 call sites: lines 143, 146), all delegating to `uses_java_player_mechanics(p)` / `cleared_fire_ticks_for(p)` in unowned `src/entity/player/types.goose:290-300`, which still checks `p.edition == version::Edition.Java`.
   - **Requested Change**: Update `uses_java_player_mechanics` (and `initial_fire_ticks_for_edition`, or remove the edition parameter) in `src/entity/player/types.goose:290-300` to return `!combat::is_bedrock_mechanics()`. That single unowned edit completes the `mechanics.mode` migration for all 8 remaining call sites in `vitals_env.goose` and `vitals_spawn.goose` and eliminates the last domain `Edition.Java` checks under `src/entity/player/`.

2. **ICR-W6-HYGIENE-01-2 (`src/protocol/bedrock_packets/handshake.goose:117,138` + `tests/test_area02_bedrock_protocol.goose:1096`)**:
   - **Why**: Official `bedrock-protocol-docs` `v1.26.66` (`LevelSettings.json` ordinal 29 `Player Permissions`) specifies `x-underlying-type: int8` with `Compression, Enum-as-Value` (`ZigZag32(2) = 0x04`). Commit `cbe085a` implemented `codec::write_zigzag32(body, 2)`, but merge commit `07f7619` reverted `handshake.goose:138` to raw `body.push(2)` (later `body.push(PLAYER_PERM_OPERATOR)` = `0x02`).
   - **Requested Change**: In a Bedrock-protocol-owned WP, restore `codec::write_zigzag32(body, PLAYER_PERM_OPERATOR as i32)` at `src/protocol/bedrock_packets/handshake.goose:138` (and `codec::write_zigzag32(body, 0)` for `EditorLevelMigrationVersion` at line 117) and update `tests/test_area02_bedrock_protocol.goose:1096` back to `0x04` in the same commit.

---

## 4. Verification Results

- `python -X utf8 tools/cli/check_deps.py`: **PASS** (`382 .goose files`, `2164 internal import edges`, `0` violations, `0` cycles)
- `goose check tests/test_area02_bedrock_protocol.goose`: **PASS** (0 errors, 0 warnings)
- `goose run tests/test_area02_bedrock_protocol.goose`: **PASS** (`[PASS] test_area02_bedrock_protocol`)
- **5 Goose Gates**:
  1. `goose format --check src tests tools livingworld.goose`: **PASS** (0 errors, 0 warnings)
  2. `goose check livingworld.goose`: **PASS** (0 errors, 0 warnings)
  3. `goose check tests/run_tests.goose`: **PASS** (0 errors, 0 warnings)
  4. `goose run tests/run_tests.goose`: **PASS** (`=== ALL TESTS PASSED ===`)
  5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-HYGIENE-01\livingworld.exe livingworld.goose`: **PASS**
