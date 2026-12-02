# W7-HYGIENE-01 — Remaining Domain `Edition.Java` Removal, `PLAYER_PERM_OPERATOR 0x04` Restore & F13 Comment Hygiene

- **Wave**: 7 (Hygiene & ICR Closure)
- **Branch**: `wp/w7-hygiene-01` (worktree `D:\LivingWorld-New\.cache\wt_w7\W7-HYGIENE-01`, base `main @ 2585173`)
- **Port Range**: `27700-27799` (no oracle JVM required)
- **Exclusive Targets**: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Owned Paths**:
  - `src/entity/player/vitals_env.goose`
  - `src/entity/player/vitals_spawn.goose`
  - `src/entity/player/types.goose`
  - `src/protocol/bedrock_packets/handshake.goose`
  - `docs/work/W7-HYGIENE-01.md`

---

## 1. Summary of Changes

### A. Domain `Edition.Java` -> `combat::is_bedrock_mechanics()` (8 Remaining Branches Closed)
Closes `ICR-W6-HYGIENE-01-1` and eliminates all remaining `version::Edition.Java` simulation branches in domain layers (`src/entity/` and `src/command/`):

| Owned File | Change | Branches Replaced |
| :--- | :--- | :---: |
| `src/entity/player/vitals_env.goose` | Replaced all 6 `uses_java_player_mechanics(p)` / `cleared_fire_ticks_for(p)` calls (lines 19, 77, 96, 189, 227, 229) with `combat::is_bedrock_mechanics()` / `!combat::is_bedrock_mechanics()`; removed unused `import core.version;`. | 6 |
| `src/entity/player/vitals_spawn.goose` | Replaced both `cleared_fire_ticks_for(p)` and `uses_java_player_mechanics(p)` calls in `respawn()` (lines 143, 146) with `combat::is_bedrock_mechanics()` / `!combat::is_bedrock_mechanics()`; removed unused `import core.version;`. | 2 |
| `src/entity/player/types.goose` | Removed dead `Edition.Java`-backed helper wrappers (`uses_java_player_mechanics`, `cleared_fire_ticks_for`, `initial_fire_ticks_for_edition`), retaining named `CLEARED_FIRE_TICKS_JAVA` (`-20`) and `CLEARED_FIRE_TICKS_BEDROCK` (`0`) constants. | 0 (removed wrapper backing) |

- **Post-edit audit**: `0` `Edition.Java` domain branches remain across `src/entity/` and `src/command/` (only `Player.edition` default struct field `version::Edition.Java` remains in `types.goose:155`).

### B. Restore `PLAYER_PERM_OPERATOR` ZigZag32 (`0x04`) in `StartGame`
Closes the protocol side of `ICR-W6-HYGIENE-01-2` in `src/protocol/bedrock_packets/handshake.goose`:
- **Line 117**: `body.push(0)` -> `codec::write_zigzag32(body, 0)` for `EditorLevelMigrationVersion` (`int8` Compression, `0x00`, Protocol `2225`).
- **Line 138**: `body.push(PLAYER_PERM_OPERATOR)` (`0x02`) -> `codec::write_zigzag32(body, PLAYER_PERM_OPERATOR)` (`ZigZag32(2) = 0x04`, `int8` Compression per `Mojang/bedrock-protocol-docs v1.26.66` `LevelSettings.json` ordinal 29 `Player Permissions`).

### C. F13 Stale Version Comments Audit
- Audited all 4 owned source files (`vitals_env.goose`, `vitals_spawn.goose`, `types.goose`, `handshake.goose`) against the F13 old-version regex (`1.26.{40..65}`, `26.{50..65}`, `1.21`, `1.20`, `770..776`, `880+`, `2193`, `v1.62.0`, `lw_br2193`, `26_50`, `v26-B`, `26 (B)`): **`0` stale version comments found in owned files**.
- Remaining stale version comments in unowned `src/` files are documented below in `ICR-W7-HYGIENE-01-2` without touching unowned files.

---

## 2. Verification Gates & Standalone Test Evidence

| Gate / Check | Command | Result |
| :--- | :--- | :--- |
| 1. Format Check | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 2. Check CLI | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3. Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4. Run Test Suite | `goose run tests/run_tests.goose` | **PASS** (`ALL TESTS PASSED`: `test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`) |
| 5. Build Binary | `goose build -o D:\LivingWorld-New\.cache\tmp\W7-HYGIENE-01\livingworld.exe livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 6. Hard DAG Check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`382` `.goose` files, `2169` internal edges, `0` violations, `0` cycles) |
| 7. Standalone Player Suite | `goose run tests/test_area10_player.goose` | **PASS** (`[PASS] test_area10_player`) |
| 8. Standalone Bedrock Suite | `goose run tests/test_area02_bedrock_protocol.goose` | **EXPECTED FAIL @ line 1104** (`marker[0]` still asserts raw `0x02` instead of `ZigZag32(2) = 0x04`; tracked in `ICR-W7-HYGIENE-01-1`) |

---

## 3. Interface Change Requests (ICRs — Unowned Files)

1. **`ICR-W7-HYGIENE-01-1` (`tests/test_area02_bedrock_protocol.goose:1089-1104`)**:
   - **Why**: `src/protocol/bedrock_packets/handshake.goose:138` now emits `codec::write_zigzag32(body, PLAYER_PERM_OPERATOR)` (`0x04`) per `LevelSettings.json` (closing `ICR-W6-HYGIENE-01-2`), whereas unowned `tests/test_area02_bedrock_protocol.goose:1099` still asserts raw `bedrock_packets::PLAYER_PERM_OPERATOR` (`0x02`) and is wired into `tools/cli/run_ci.py:31`.
   - **Requested Change**: Update `tests/test_area02_bedrock_protocol.goose:1089-1104` (`marker[0]`) from `bedrock_packets::PLAYER_PERM_OPERATOR` (`0x02`) to `0x04` (`ZigZag32(PLAYER_PERM_OPERATOR)`) and update the inline comment so `test_area02_bedrock_protocol.goose` passes in `run_ci.py`.

2. **`ICR-W7-HYGIENE-01-2` (Remaining F13 Stale Version Comments in 9 Unowned `src/` Files — 11 Hits)**:
   - `src/entity/mob/brain_goals.goose:159` (`Vanilla 1.20.2+ (26.3)`)
   - `src/entity/mob/hostile_b.goose:90` (`Breeze (1.21+ / 26.3)`)
   - `src/entity/mob/passive_taming.goose:26` (`Wolf (Java 1.20.5+ / 26.3: ...)`)
   - `src/entity/player/vitals_combat.goose:198` (`Vanilla 1.20+ critical hit check`)
   - `src/entity/raid_rewards.goose:247` (`Vanilla 1.21+ / 26.3 raid/patrol captain death loot`)
   - `src/gameplay/experience.goose:1` (`Vanilla 1.20+ edition-agnostic Experience`)
   - `src/protocol/bedrock_packets/creative.goose:16` (`gophertunnel v1.62.0 protocol/creative.go`)
   - `src/protocol/bedrock_packets/handshake_login.goose:106` (`accepts 1.26.65/1.26.66 Protocol 2225`)
   - `src/protocol/nbt/dom.goose:21,184` & `src/protocol/nbt/encode.goose:18` (`Java 1.20.2+/26.3`, `Java 1.21.5+/26.3`, `1.20.2+/26.3`)
   - **Requested Change**: Clean these stale pre-`26.3` / pre-`26.66` comment references to exclusive targets (`Java 26.3 / Protocol 777` and `Bedrock 26.66 / Protocol 2225 / bedrock-protocol-docs v1.26.66`).
