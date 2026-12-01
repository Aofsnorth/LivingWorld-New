# Worker Tab #2 — Protocol, Crossplay, Tests, Tools & CI Refactor Report (`RF-11..RF-20`)

> **Date:** 2026-12-01  
> **Baseline:** `main` (`5770351` / `49d7972`)  
> **Scope:** 10 isolated git worktrees (`.cache/worktrees/rf_11`..`rf_20`) on branches `wp/rf-11`..`wp/rf-20`  
> **Status:** **10 / 10 COMPLETED** — All 5 Goose gates, `tools/cli/check_deps.py` (0 cycles, 0 violations), and `tools/codegen/gen_indexes.py --check` PASS on every branch.

---

## Executive Summary

| WP | Branch | Commit SHA | Owned Scope | Max LOC (Before → After) | Gates / DAG / Index |
| :--- | :--- | :--- | :--- | ---: | :--- |
| **RF-11** | `wp/rf-11` | `0a1add9` | `src/protocol/nbt.goose`, `src/protocol/resourcepack.goose` | 1,610 → **386** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-12** | `wp/rf-12` | `f1ad885` | `src/protocol/java/transport.goose` | 1,325 → **410** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-13** | `wp/rf-13` | `4ee5b9f` | `src/protocol/java/{play_world*,play_actions*}` | 968 → **462** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-14** | `wp/rf-14` | `e161990` | `src/protocol/java_packets/*` | 960 → **418** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-15** | `wp/rf-15` | `131bde9` | `src/protocol/bedrock/{play*,session,handshake}.goose` | 1,241 → **457** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-16** | `wp/rf-16` | `a1a6dee` | `src/protocol/bedrock/nethernet*`, `src/protocol/bedrock_packets/*` | 1,006 → **442** *(498 untouched)* | 5/5 Goose, 0 cycles, Index PASS |
| **RF-17** | `wp/rf-17` | `73fd901` | `src/protocol/crossplay/*`, `src/protocol/skinbridge.goose` | 1,261 → **472** | 5/5 Goose, 0 cycles, Index PASS |
| **RF-18** | `wp/rf-18` | `1d89988` | `tests/*` | 9 → **49** wired suites | 5/5 Goose, 0 cycles |
| **RF-19** | `wp/rf-19` | `7b6b049` | `tools/{cli,codegen,bench,oracle,difftest}/*` | 25/76 `.py` cleaned | 93/93 Py tests, 5/5 Goose, 0 cycles |
| **RF-20** | `wp/rf-20` | `4208b63` | `.github/workflows/ci.yml` + whole-repo audit | CI hardened | YAML PASS, 5/5 Goose, 0 cycles |

**Merge Note for Orchestrator:** Branches `wp/rf-11` through `wp/rf-17` each regenerated `tools/codegen/generated_module_index.json` (and `wp/rf-15` updated `src/protocol/bedrock.goose` facade). When merging branches into `main`, resolve `tools/codegen/generated_module_index.json` by re-running `python tools/codegen/gen_indexes.py --write` after merge.

---

## Detailed Subagent Reports

### RF-11 — NBT & Resource Pack (`wp/rf-11` @ `0a1add9525845e1edd90b7af71dc1513eecc5642`)
- **Files Split (Before → After LOC; max 386 LOC):**
  - `src/protocol/nbt.goose`: 1,610 → **10** (facade) + `src/protocol/nbt/{dom.goose (362), encode.goose (232), decode.goose (301), snbt_encode.goose (135), snbt_parse.goose (386), schema.goose (240)}`.
  - `src/protocol/resourcepack.goose`: 1,047 → **9** (facade) + `src/protocol/resourcepack/{registry.goose (384), convert.goose (278), zip.goose (223), loader.goose (179)}`.
  - `src/protocol/resourcepack_http.goose`: 153 → 159 (named HTTP header/UUID/ext/accept-burst constants).
- **Dead Code & Magic Numbers Removed:** Deleted unused `zip_crc32` (superseded by `net::crc32`); extracted 40+ named NBT/SNBT/ZIP/pack constants (`NBT_MIN_*`, `SNBT_I8..I64_*`, `ZIP_*`, `PACK_*`); added `at < 0` guard in `read_string_payload`.
- **Verification:** `gen_indexes.py` PASS (318 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-12 — Java Transport (`wp/rf-12` @ `f1ad88570892050bd89e005604b2902dfe0a08dd`)
- **Files Split (Before → After LOC; max 410 LOC):**
  - `src/protocol/java/transport.goose`: 1,325 → **8** (facade) + `transport_io.goose` (410), `transport_queue.goose` (159), `transport_vitals.goose` (314), `transport_damage.goose` (309), `transport_melee.goose` (203).
- **Dead Code & Magic Numbers Removed:** Removed 3 unused imports (`binary`, `os`, `gameplay.item`); deduplicated 5 copies of `SOUND_RADIUS_SQ`, random-unit float normalization (`random_unit_f32()`), and post-damage vitals sync (`sync_post_damage_vitals()`); extracted TX/relay/bell/window/slot/audio constants.
- **Verification:** `gen_indexes.py` PASS (313 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-13 — Java Play World & Actions (`wp/rf-13` @ `4ee5b9fe4db865bbb9cbb3ea44ecf2873ca5aeaa`)
- **Files Split (Before → After LOC; max 462 LOC across 14 files):**
  - `play_world.goose` (968 → 244) + `play_world_move.goose` (305) + `play_world_interact.goose` (462).
  - `play_world_place.goose` (739 → 376) + `play_world_items.goose` (355).
  - `play_actions.goose` (912 → 183) + `play_actions_chat.goose` (243) + `play_actions_combat.goose` (328) + `play_actions_vehicles.goose` (281).
  - `play_actions_containers.goose` (604 → 264) + `play_actions_container_workstations.goose` (409).
  - `play_actions_slots.goose` (532 → 344) + `play_actions_enchant.goose` (190); `play_actions_quickmove.goose` (212 → 265, shared constants).
- **Hardcoded IDs & Magic Numbers Removed:** Replaced raw packet IDs (`pid == 11`, `13`, `44`) with `SB_PLAY_CHUNK_BATCH_RECEIVED`, `SB_PLAY_CLIENT_TICK_END`, `SB_PLAY_PLAYER_LOADED`; replaced raw menu IDs (`2, 10, 12, 13, 14, 20, 22`) with `MENU_TYPE_*`; replaced raw `0` item IDs with `item::ITEM_AIR`, `-64/319` with `chunk::MIN_Y/MAX_Y`, raw slot bounds with `player::*`, and click/gamemode/animation/flag literals with named constants. Deduplicated `replace_canonical_prop`, `send_use_item_on_resync`, and `finish_java_dismount`.
- **Verification:** `gen_indexes.py` PASS (316 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-14 — Java Packets (`wp/rf-14` @ `e161990b84e6581d7d42c491b6a17d36a103a9be`)
- **Files Split (Before → After LOC; max 418 LOC across 13 files):**
  - `play_state.goose` (960 → 396) + `commands.goose` (418) + `commands_builders.goose` (133).
  - `entities.goose` (874 → 359) + `entity_spawn.goose` (324) + `entity_meta.goose` (181).
  - `constants.goose` (204 → 293, pure leaf module); `containers.goose` (424 → 403); `damage_feedback.goose` (261 → 248); `advancements.goose` (154 → 150).
- **Constants Consolidated & Dead Code Removed:** Consolidated stray packet/protocol/registry constants (`CB_PLAY_RECIPE_BOOK_*`, `WORLD_CLOCK_*`, `BORDER_*`, `JCMD_PARSER_*`, `ATTRIBUTE_*`, `META_*`, `ADV_FLAG_*`, `ENTITY_EVENT_*`) into `constants.goose`; replaced raw `0x03`/`0x08`/`0xFF`/`29`/entity-type/weather literals; deduplicated 6 pseudo-UUID loops into `write_pseudo_uuid`; removed unused duplicate constants (`CB_PLAY_BUNDLE_DELIMITER_ID`, `CB_PLAY_ENTITY_ANIM`), 10 unused imports from `constants.goose`, and stale `26.1+` comments.
- **Verification:** `gen_indexes.py` PASS (312 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-15 — Bedrock Play, Session & Handshake (`wp/rf-15` @ `131bde93ee1de3065da37fe7951b39a803b569d5`)
- **Files Split (Before → After LOC; max 457 LOC across 17 files):**
  - `play.goose` (527 → 302) + `play_commands.goose` (260).
  - `play_blocks.goose` (1,241 → 272) + `play_blocks_rules.goose` (370) + `play_blocks_items.goose` (352) + `play_blocks_interact.goose` (334).
  - `play_combat.goose` (758 → 397) + `play_combat_melee.goose` (408).
  - `play_inventory.goose` (820 → 457) + `play_inventory_requests.goose` (386).
  - `play_movement.goose` (839 → 386) + `play_movement_world.goose` (297) + `play_movement_riding.goose` (216).
  - `session.goose` (640 → 340) + `session_spawn.goose` (335).
  - `handshake.goose` (502 → 317) + `handshake_packs.goose` (207).
- **Magic IDs & Dead Code Removed:** Replaced raw `0` block/item checks with `blocks::AIR`/`item::ITEM_AIR`; replaced actor event, text type, weather scale, armor slot, container window/type/virtual-slot, pack-status, sub-chunk, and transaction magic IDs with canonical constants; removed 4 unused imports and redundant casts.
- **Verification:** `gen_indexes.py` PASS (318 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-16 — Bedrock NetherNet & Packets (`wp/rf-16` @ `a1a6deef76d1b379e78e4a1957ec0365d11bc359`)
- **Files Split (Before → After LOC; max 442 split / 498 untouched across 30 files):**
  - `nethernet.goose` (511 → 275) + `nethernet/change_dimension.goose` (245).
  - `nethernet/dtls_handshake.goose` (605 → 333) + `nethernet/dtls_dispatch.goose` (279); `nethernet/dtls.goose` (336 → 359).
  - `bedrock_packets/handshake.goose` (1,006 → 358) + `handshake_cmd_specs.goose` (442) + `handshake_commands.goose` (219).
  - `bedrock_packets/entities.goose` (655 → 431) + `entities_attributes.goose` (171).
  - `bedrock_packets/entities_items.goose` (624 → 250) + `entities_stack_req.goose` (381).
  - `bedrock_packets/entities_world.goose` (617 → 407) + `entities_transactions.goose` (219).
  - `bedrock_packets/chunks.goose` (564 → 434) + `chunks_block_actors.goose` (139).
  - `bedrock_packets/entities_spawn.goose` (528 → 175) + `entities_skins.goose` (329).
  - `bedrock_packets/constants.goose` (240 → 289).
- **Magic Numbers & Dead Code Removed:** Centralized DTLS/TLS wire constants (`TLS_CS_*`, `TLS_EXT_*`, `DTLS_*`) and Bedrock packet/metadata/NBT/ability/transaction constants; removed 10 unused imports and stale `26.60+`/`gophertunnel v1.62.0` comments; deduplicated `write_serialized_skin` and `write_attr_entry`.
- **Verification:** `gen_indexes.py` PASS (317 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates PASS.

### RF-17 — Crossplay & SkinBridge (`wp/rf-17` @ `73fd901f95d75737f8a6e20f3fffffe010ed89aa`)
- **Files Split (Before → After LOC; max 472 LOC):**
  - `crossplay/sync.goose` (1,261 → 331) + `sync_world.goose` (175) + `sync_containers.goose` (472) + `sync_player_state.goose` (330) + `common.goose` (27).
  - `crossplay/chat_commands.goose` (1,035 → 262) + `chat_ui.goose` (366) + `chat_bossbar.goose` (185) + `chat_pl9.goose` (287).
  - `crossplay/entities.goose` (852 → 426) + `entities_effects.goose` (156) + `entities_drops.goose` (291).
  - `crossplay/players.goose` (546 → 380) + `players_combat.goose` (195); `crossplay/blocks.goose` (174 → 177).
  - `skinbridge.goose` (566 → 7) + `skinbridge/{cache.goose (70), rgba.goose (353), mineskin.goose (165)}`.
- **Duplication & Magic Numbers Removed:** Consolidated 3 duplicate Java-viewer predicates into `crossplay/common.goose`; extracted `encode_java_player_equipment` and `force_base_layer_opaque`; replaced duplicated packet/enum constants with canonical `bedrock_packets::*`/`java_packets::*` constants; named all magic ports, heights, retry/tick thresholds, and NBT/slot/sound constants.
- **Verification:** `gen_indexes.py` PASS (321 files), `check_deps.py` PASS (0 violations/cycles), all 5 Goose gates + `test_area14_crossplay.goose` PASS.

### RF-18 — Test Suite Audit & Wiring (`wp/rf-18` @ `1d89988df7aa90a8d3c103bfbdce6e464394f918`)
- **Suite Wiring:** Wired **40** standalone `tests/test_*.goose` suites into `tests/run_tests.goose` (total wired suites increased from **9 → 49**, zero assertions weakened/deleted).
- **Port Collision Fixed:** `test_crossplay.goose` and `test_area01_java_protocol.goose` collided on TCP loopback port `39255`; reassigned `test_area01_java_protocol.goose` to unique port `39257`. Verified all socket-binding ports across all 51 suites are unique.
- **Cross-Suite State Ordering:** Placed `test_door_parity` and `test_fluid_parity` before `test_crossplay`/`test_server` so global redstone state from `test_server` does not leak into `test_stone_button_door_pulse`.
- **Standalone-Only (2 suites — pre-existing `src/` drift, left untouched per ownership rules):**
  1. `tests/test_area02_bedrock_protocol.goose` — fails standalone at line 1103 (`StartGame` `PlayerPermissions`/`BaseGameVersion` wire marker).
  2. `tests/test_area06_containers.goose` — fails standalone at line 293 (`test_anvil_process`: `too_exp.level_cost == 64`).
- **Verification:** `check_deps.py` PASS (0 cycles), all 5 Goose gates PASS (all 49 wired suites executed cleanly).

### RF-19 — Tools Cleanup (`wp/rf-19` @ `7b6b049`)
- **Scope Audited:** 76 Python scripts + 6 Goose CLI tools across `tools/{cli,codegen,bench,oracle,difftest}`. All 6 `.goose` tools were already clean; cleaned 25 Python files (`+82 / -84` lines).
- **Cleanups Applied:**
  - Parameterized hardcoded paths/ports via env vars & repo-relative paths (`verify_worldgen_parity.py` `LW_STEEL_BRIDGE_DLL`, `bench_soak.py` `LW_BENCH_PORT`, `s5_*_oracle.py` & `s7_*_oracle.py` `LW_{ORACLE,JAVA,BEDROCK,HTTP}_PORT`, `bds_pool.py` `LW_BDS_PORT_RANGE`).
  - Removed 17 dead module constants (`merge_queue.py`, `bds_pool.py`, `s7_world_systems_fx_oracle.py`), wired `BIOME_COUNT` (`bench_chunk_mem.py`), removed 20 unused imports across 13 files, fixed misplaced `parse_port_range` in `record.py`.
  - Converted manual `sys.argv` entrypoints in `bds_pool.py` and `build_tick_agent.py` to `argparse` with `--help`; added explicit `encoding="utf-8"` to 16 `read_text()`/`write_text()` calls.
- **Verification:** `py_compile` PASS (76/76), Python unit tests **93/93 PASS**, `gen_indexes.py --check` PASS, `check_deps.py` PASS, all 5 Goose gates PASS.

### RF-20 — CI Hardening & Whole-Repo Guardrail Audit (`wp/rf-20` @ `4208b63`)
- **`.github/workflows/ci.yml` Hardening:**
  - Fixed misleading log line (`<= 500 lines` → `<= 2000 lines`, plus advisory `> 500` LOC count).
  - Added deterministic module index drift gate (`python3 tools/codegen/gen_indexes.py --check` + `unittest tools/codegen/test_gen_indexes.py`).
  - Added old-version & stale protocol guardrail scanning `src/` and `livingworld.goose` for legacy versions (`2193`, `26.50`–`26.52`, `1.26.40/50`, `26.2`, `1.26.20`, `775`, `776`, `944`, `924`).
- **Whole-Repo Guardrail Scan (`main` @ `5770351`, pre-refactor):**
  - **DAG (`check_deps.py`):** PASS — 257 `.goose` files, 1,394 edges, **0 violations, 0 cycles**.
  - **Module Index (`gen_indexes.py --check`):** PASS — 308 `.goose` files, 0 drift.
  - **Old-Version Grep:** 0 legacy hits in `src/` & `livingworld.goose` (4 historical `1.21` comments, 2 `26.1+` comments cleaned in RF-14); 16 intentional legacy rejection tests in `tests/`.
  - **Hardcoded IDs/Ports (`src/`):** 2 non-config `25565` skin-fetch guards (`crossplay/players.goose` named in RF-17, `java/handshake.goose:308`); 42 canonical block-state range checks in `src/protocol/blockconv.goose`; 2 raw packet IDs in `java/play_world.goose` (fixed in RF-13).
  - **`> 500` LOC Inventory on `main` (pre-refactor):** 70 / 257 `src/` files (`core`: 1, `plugin`: 0, `gameplay`: 4, `world`: 14, `entity`: 10, `command`: 10, `protocol`: 30, `server`: 1). RF-11..RF-17 resolved all 29 targeted protocol/crossplay monoliths (leaving only untouched `entities_motion.goose` at 498 LOC, `<= 500`).
- **Verification:** `yaml.safe_load` PASS, 0 unpinned actions, all 5 Goose gates PASS.
