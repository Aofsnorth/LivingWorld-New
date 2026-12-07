# VP-QA08: Persistence, Save Round-Trip & Crash-Recovery Test Coverage Audit

- **Agent**: QA08 (`sub_35`)
- **Date**: 2026-12-06
- **Scope**: Read-only test coverage audit of world/player/plugin persistence, `DataVersion 5023`, atomic writes, and crash recovery (`src/world/persistence*`, `src/entity/player/persistence.goose`, `src/plugin/persistence.goose`, `tests/test_area12_ws*.goose`, `tests/test_persistence_telemetry.goose`, `tests/test_security_fault_injection.goose`, `tests/test_world.goose`, `tests/test_entity.goose`, `tools/cli/run_ci.py`)
- **Status**: Audit complete (no source files modified; `goose build` / `goose run` not executed per rules)

## 1. Executive Summary

LivingWorld's persistence modules have strong core schema, NBT fuzzing, and atomic write-rename primitives wired into CI (`tools/cli/run_ci.py:60-62, 87-90`). However, **standalone save-suite test density is thin** (`test_area12_ws4_java_save.goose` is only 75 lines / 2 tests; `test_area12_ws5_bedrock_save.goose` is 75 lines / 3 tests), and critical crash-recovery, non-mutating decode failure, end-to-end player `EnderItems`/UUID persistence, and chunk round-trip gaps remain untested.

## 2. Inventory of Existing Persistence Tests (CI-Registered in `tools/cli/run_ci.py`)

| Suite | Lines | Test Functions | Coverage Focus | CI Entry |
|---|---:|---:|---|---|
| `tests/test_area12_ws4_java_save.goose` | 75 | 2 | `test_ticket_levels_and_propagation`, `test_anvil_5023_and_lwr2_v6_roundtrip` | `run_ci.py:60` |
| `tests/test_area12_ws5_bedrock_save.goose` | 75 | 3 | `test_leveldb_key_encoding`, `test_leveldat_header_and_cross_edition_meta`, `test_subchunk_v9_roundtrip` | `run_ci.py:61` |
| `tests/test_area12_ws6_nbt_persistence.goose` | 518 | 7 | 13 NBT tags x 4 binary formats, depth-512 limit, truncated/malformed safety, SNBT heterogeneous lists, entity/block-entity schemas, `DataVersion 5023` upgrade & fail-closed refusal, deterministic malformed fuzz | `run_ci.py:62` |
| `tests/test_persistence_telemetry.goose` | 242 | 5 | Plugin KV key validation, CRUD/flush, binary round-trip & corrupt payload, telemetry ring & overruns | `run_ci.py:88` |
| `tests/test_security_fault_injection.goose` | 247 | 6 | Path traversal, SHA-256, dormant mode, tick budget overrun, circuit breaker, coexistence collisions | `run_ci.py:90` |
| `tests/test_world.goose` (subset) | 1369 | 2 of 16 | `test_lwr2_region_and_anvil_roundtrip` (`L512`), `test_failed_chunk_writes_stay_budgeted_and_loaded` (`L654`) | `run_tests.goose` |
| `tests/test_entity.goose` (subset) | — | 1 | `test_player_persistence_json_and_quarantine` (`L618`) | `run_tests.goose` |
| `tests/test_server.goose` (subset) | — | 1 | `test_player_persistence_access_and_packs` (`L85`) | `run_tests.goose` |
| `tests/test_vanilla_parity.goose` (subset) | — | inline | `player_persistence::write_player_json`/`apply_player_json`, `Dimension` validation (`L560-640`), `is_safe_player_filename` (`L4824-4828`) | `run_tests.goose` |
| `tests/test_crossplay.goose` (subset) | — | inline | Dead player JSON round-trip (`L4833-4835`) | `run_tests.goose` |

## 3. Verified Coverage Gaps & Risks

### 3.1 Chunk / Region Decode & Crash-Recovery Gaps (`src/world/persistence/chunks.goose`)
- **Non-mutating corrupt decode regression**: Prior to `VP-WS06`, `decode_chunk_v5_checked` and `decode_chunk_v6_checked` called `chunk::clear_blocks(c)` before validating section lengths/modes/palette indices and never checked `(biome_mask >> 24) != 0`. No test in `ws4` or `test_world.goose` pre-populates a non-empty `Chunk`, feeds a truncated v5/v6 payload (or out-of-bounds v6 palette index, unknown mode, or reserved `biome_mask` bit), and asserts the existing blocks/biomes survived intact.
- **v5 legacy format & trailing bytes**: No dedicated test verifies v5->v6 coexistence inside the same `LWR2` region file, or tests `1..3` stray trailing bytes before `biome_mask`.
- **Region quarantine & transient I/O fail-closed**: No fault-injection test exercises corrupt `LWR2` quarantine path creation (`<dim_dir>/region/quarantine/<ns>.r.<rx>.<rz>.lwr.bad`), orphaned `.tmp` leftover cleanup after simulated mid-write crash, or transient read failure during `save_region_chunks_batch` ensuring existing chunks in the other 1,023 slots are not clobbered.
- **Missing round-trip data (architectural parity)**: `LWR2` v5/v6 persists only 24 block sections + `u8` biomes; no end-to-end save/reload test exists for block entities (chests/furnaces/signs), entities/mobs, scheduled block/fluid ticks, or lighting across server restart.

### 3.2 Level Metadata & Upgrade Path Gaps (`src/world/persistence/meta.goose`, `persistence_upgrade.goose`)
- **Whitespace / embedded-key JSON edge cases**: No test validates `load_level_meta` / `upgrade_level_meta_json` when JSON has whitespace before `:` (`"dataVersion" : 5023`) or matching substrings inside string values.
- **Negative `dayTime` & `seed == 0`**: No test asserts round-trip behavior for Vanilla frozen daylight negative `dayTime` (`meta.goose:249` falls back to `6000`) or omitted `seed == 0`.
- **Failed legacy auto-upgrade write**: `meta.goose:266` discards the return value of `save_level_meta(path, m)` with no read-only-directory failure test or pre-upgrade backup check.
- **Direct validator lower-bound**: `test_area12_ws6_nbt_persistence.goose` tests `DataVersion 5023` upgrade refusal via upgrade entry points, but does not verify whether calling `validate_entity_persist` / `validate_block_entity_persist` directly rejects `data_version < 1451`.

### 3.3 Player Persistence Gaps (`src/entity/player/persistence.goose`, 652 lines)
- **No `DataVersion` tag**: `write_player_json` writes JSON without a `DataVersion` / `5023` field (0 hits across `player/persistence.goose`), so there is no forward-version refusal or migration test for player saves.
- **UUID file path helpers untested**: `save_player_by_uuid` (`L640`) and `load_player_by_uuid` (`L647`) have zero test references across `tests/*.goose` (all tests use `save_player`/`load_player` or `apply_player_json`).
- **Missing round-trip assertions for complex item state**: No test explicitly checks atomic save/reload preservation of `EnderItems` (27 slots), `Health Boost` + `Absorption` ordering on reload (damaged shield must not refill), infinite-duration effects, instant effect filtering (`EFFECT_INSTANT_HEALTH`/`DAMAGE` not re-triggered on load), enchantments, or 26.3 item components across disk restart.
- **Quarantine collision handling**: `quarantine_player_file` (`L241-250`) calls `let _ = rename_file(path, dst)` unconditionally; no test checks repeated corrupt loads colliding on the same quarantine filename or read-only directory failure.

### 3.4 Plugin KV Persistence (`src/plugin/persistence.goose`, 322 lines)
- In-memory binary encode/decode (`kv_encode_binary` / `kv_decode_binary`) is tested in `test_persistence_telemetry.goose`, but lacks tests for on-disk atomic write/rename, truncated mid-entry lengths, and schema-version upgrade/refusal paths.

### 3.5 Chunk Ticket Persistence (`src/world/persistence/tickets.goose`, 181 lines)
- `test_ticket_levels_and_propagation` covers level bands, but lacks multi-dimension isolation tests, TTL expiration boundary tests (`Portal = 300`, `Unknown = 1`), duplicate-ticket level-raising vs lowering tests, and forced-chunk persistence tests (currently unpersisted across restarts).

## 4. Prioritized Test Additions (Recommended)

1. **P0 — Non-mutating chunk decode & region fault tests** (extend `test_area12_ws4_java_save.goose`): pre-populate `Chunk`, test truncated v5/v6 sections, invalid v6 modes, OOB v6 palette index, `(biome_mask >> 24) != 0`, region quarantine creation, and `.tmp` survival/cleanup.
2. **P0 — Player persistence disk & edge-case tests** (extend `test_entity.goose` or add `test_player_persistence.goose`): cover `save_player_by_uuid`/`load_player_by_uuid`, `EnderItems` 27-slot round-trip, `Health Boost`/`Absorption` non-refill, instant-effect skip, and repeated quarantine collisions.
3. **P1 — Metadata JSON & direct validator tests** (extend `test_area12_ws6_nbt_persistence.goose`): whitespace before `:`, negative `dayTime`, corrupt fields in `upgrade_level_meta_json`, read-only legacy upgrade failure, and direct `validate_entity_persist` / `validate_block_entity_persist` `< 1451` checks.
4. **P1 — End-to-end restart round-trip test**: once block-entity/entity/tick persistence lands, add a cross-restart test verifying chest contents, smelting furnace state, mob HP/position, and forced chunk tickets survive save -> reload.

## 5. Verification Status

- Read-only audit; zero source or test files modified.
- `goose build` / `goose run` skipped per instructions. Pending integration command: `python tools/cli/run_ci.py` (executes `ws4`, `ws5`, `ws6`, `test_persistence_telemetry`, `test_security_fault_injection`, and `tests/run_tests.goose`).
