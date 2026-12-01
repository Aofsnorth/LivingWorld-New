# W5-VER-CLEAN-01 — Independent Clean-Checkout Audit (`src/{core,gameplay,world}`)

- **Subagent**: `W5-VER-CLEAN-01` (`clean-audit-core-world`)
- **Baseline**: `main @ 5cfecc3` (`5cfecc37ae9772e79d2affe782a7b65e03e1c25a`)
- **Branch**: `wp/W5-VER-CLEAN-01`
- **Worktree**: `.cache/worktrees/W5-VER-CLEAN-01` (clean checkout, zero modifications to `src/`)
- **Scope**: 104 `.goose` files, 31,408 LOC
  - `src/core/`: 13 files (2,516 LOC)
  - `src/gameplay/`: 30 files (8,415 LOC)
  - `src/world/`: 61 files (20,477 LOC)
- **Date**: 2026-12-01

---

## Executive Summary

| Audit Dimension | Status | Exact Count / Result |
|---|---|---|
| `run_ci.py` `old_version_grep` (entire repo) | **PASS** | `0` hits (`0.536s`) |
| Broad old-version / legacy protocol strings in executable code (`src/{core,gameplay,world}`) | **PASS** | `0` executable hits (`5` comment-only historical mentions) |
| `TODO` / `FIXME` / `HACK` / `XXX` / `STUB` / `WIP` / `DEPRECATED` markers | **PASS** | `0` hits |
| Commented-out code blocks (`/*...*/` or `>=2` code-like `//` lines) | **PASS** | `0` hits |
| Unreferenced top-level functions (repo-wide count `<= 1` across 316 `.goose` files) | **INFO** | `98` / 1,552 `fn`s (12 `core`, 24 `gameplay`, 62 `world`) |
| Unreferenced non-generated top-level constants (repo-wide count `<= 1`) | **INFO** | `73` `const`s (mostly full registry/enum tables) |
| Raw non-zero block / item / protocol / packet IDs in logic | **PASS** | `0` hits |
| Minor raw-zero IDs in logic (`0` instead of `blocks::AIR` / overworld const) | **WARN** | `2` hits (`chunks.goose:37`, `convert_bedrock.goose:35`) |
| Duplicated current version literals (`5023`, `"26.3"`, `"1.26.66"`) outside `version.goose` | **WARN** | `4` files (`29` lines) in `src/world/` |
| `python tools/cli/check_deps.py` | **PASS** | 257 files, 1,394 edges, `0` violations, `0` cycles |
| `python tools/codegen/gen_indexes.py --check` | **PASS** | 308 files, `sha256=95989e27ca15` up-to-date |
| 5 Goose Verification Gates | **PASS (5/5)** | `format --check`, `check` (main + tests), `run` (9/9 suites), `build` |

---

## 1. Old-Version Strings & Compat Branches Check

### 1A. `tools/cli/run_ci.py` (`check_old_versions`)
Executed `run_ci.check_old_versions(Path('.'))` against `src/` and `livingworld.goose` using `OLD_VERSION_PATTERN` (`(?:2193|26\.50|26\.51|26\.52|26_50|1\.26\.40|1\.26\.50|lw_br2193|v26-B)`):
- **Result**: `ok=True`, `returncode=0`, **0 hits** (`0.536s`).

### 1B. Broad Old-Version & Legacy Protocol Sweep (`src/{core,gameplay,world}`)
Searched for `1.12`–`1.21`, `26.1`, `26.2`, `26.4`, `26.50`, `26.51`, `26.52`, `26.70`, `1.26.00`–`1.26.59`, `1.26.70+`, Java protocols `760`–`776`, Bedrock protocols `748/766/786/800/818/819/827/844/859/898/924/944/2193`, and `legacy`/`compat`/`backcompat`/`old_version`/`old_proto`:
- **Executable old-version strings or protocol compat branches**: **0**
  - *(Verified false positives excluded: `src/gameplay/container/furnace.goose:285` returns `800` ticks furnace burn time for `_hanging_sign`; `src/world/terrain/dimensions.goose:443` uses `seed + 827` as a noise salt; `src/world/terrain/overworld.goose:180` uses `seed + 777` as a noise salt.)*
- **Comment-only historical version references**: **5** (all benign documentation/comments):
  1. `src/gameplay/experience.goose:1` — `// Vanilla 1.20+ edition-agnostic Experience (XP) progression and orb splitting.` *(cosmetic: can be updated to `26.3`)*
  2. `src/world/terrain/overworld.goose:71` — `// Vanilla 1.18+/26.3 Superflat (Classic Flat): Bedrock at Y=-64, Dirt at Y=-63..-62,`
  3. `src/world/persistence_upgrade.goose:11` — `const DATA_VERSION_MIN_UPGRADEABLE: i32 = 1451; // Java 1.13 "The Flattening"` *(intentional one-way save-upgrade lower bound)*
  4. `src/world/persistence_upgrade.goose:70` — `// Convert 16-byte RFC 4122 big-endian UUID to Minecraft 1.16+/26.3 [I; a, b, c, d] int-array.`
  5. `src/world/persistence_upgrade.goose:93` — `// One-way upgrade from pre-1.16 UUIDMost/UUIDLeast longs to canonical [I; a, b, c, d].`
- **Internal `legacy`/`compat` references (non-protocol)**: **12** (internal API/save-format compatibility, not old Minecraft protocol versions):
  - `src/core/access.goose:46` (void add helper comment)
  - `src/core/auth/bedrock.goose:52` (JSON substring scan fallback comment)
  - `src/gameplay/anticheat/engine.goose:1`, `src/gameplay/anticheat/types.goose:29` (quick-check adapter/threshold comments)
  - `src/gameplay/enchant/rules.goose:475` (legacy `rng&` overload comment)
  - `src/world/convert.goose:262`, `src/world/convert_bedrock.goose:18`, `src/world/persistence/chunks.goose:397`, `src/world/persistence/meta.goose:177`, `src/world/persistence_upgrade.goose:129,332,354` (one-way Chunk v5 / pre-5023 save upgrade handling)

---

## 2. Dead / Commented-Out Code & Markers Audit

### 2A. Marker Scan (`TODO`, `FIXME`, `HACK`, `XXX`, `STUB`, `WIP`, `DEPRECATED`, `OBSOLETE`)
- **Exact count**: **0** hits across all 104 files in `src/{core,gameplay,world}`.

### 2B. Commented-Out Code Blocks
- Block comments (`/* ... */`): **0**
- Single-line commented-out code statements: **0**
- Multi-line commented-out code blocks (`>= 2` consecutive code-like `//` lines): **0**
  - *(Inspected 2 regex candidates: `src/gameplay/loot.goose:75-80` documents fortune multiplier mode enum `0..3`, and `src/world/randomticks/helpers.goose:234-235` documents Java's LCG formula `randValue = randValue * 3 + 1013904223`; neither is commented-out code.)*

### 2C. Unreferenced Top-Level Functions (`<= 1` identifier occurrence across all 316 `.goose` files)
Out of **1,552** top-level `fn` definitions in `src/{core,gameplay,world}`, **98** have zero call sites anywhere in the repository (`src/`, `tests/`, `tools/`, `livingworld.goose`):

- **`src/core/` (12 functions)**:
  - `src/core/access.goose:173` `save_whitelist_file`
  - `src/core/auth/crypto.goose:87` `mc_server_hash`, `:147` `verify_mojang_has_joined`, `:359` `fetch_mojang_skin_by_username`, `:449` `fetch_elyby_skin_by_username`
  - `src/core/config/types.goose:122` `java_address`, `:126` `bedrock_address`
  - `src/core/logging.goose:49` `set_level`
  - `src/core/version.goose:12` `edition_name`, `:98` `supported_count`, `:103` `supported_at`, `:109` `supported_list`
- **`src/gameplay/` (24 functions)**:
  - `src/gameplay/anticheat/checks.goose:28` `inspect_speed`
  - `src/gameplay/anticheat/engine.goose:44` `is_exempt`, `:228` `check_packet_rate`
  - `src/gameplay/anticheat/types.goose:50` `action_name`, `:60` `check_name`
  - `src/gameplay/combat.goose:426` `resolve_damage`
  - `src/gameplay/container/block_entities.goose:148` `remove_campfire`, `:181` `remove_jukebox`, `:214` `remove_lectern`, `:247` `remove_bookshelf`, `:280` `remove_decorated_pot`, `:314` `remove_shulker_box`
  - `src/gameplay/container/hopper.goose:71` `remove_dispenser`, `:100` `hopper_first_non_empty`
  - `src/gameplay/container/workstations.goose:25` `enchant_table_lapis_cost`
  - `src/gameplay/enchant/rules.goose:27` `clear_enchants`, `:49` `remove_enchant`, `:365` `unbreaking_prevents_damage`, `:410` `java_random_next_float`
  - `src/gameplay/item.goose:352` `is_spawn_egg`
  - `src/gameplay/loot.goose:239` `eval_block_loot_harvested`, `:339` `eval_mob_loot`
  - `src/gameplay/permission/engine.goose:149` `meets_op_level`, `:161` `is_protected_spawn_block`
- **`src/world/` (62 functions)**:
  - `src/world/chunk.goose:284` `set_light_idx`, `:548` `get_biome_2d`
  - `src/world/crack.goose:197` `break_seconds_exact`, `:225` `update_stage`, `:301` `clear_breaker`, `:456` `requires_solid_below`, `:457` `is_wall_attached`, `:458` `requires_support_above`, `:639` `cascade_support_break`
  - `src/world/fire.goose:62` `java_rng_next_bool`, `:318` `is_any_fire`
  - `src/world/interact/functional.goose:299` `composter_try_fill_rng`
  - `src/world/persistence/chunks.goose:129` `decode_chunk_v5`, `:387` `decode_chunk_v6`, `:447` `decode_chunk_lwr2` *(thin unchecked wrappers around `*_checked`)*
  - `src/world/randomticks/growth.goose:134` `turn_farmland_to_dirt`
  - `src/world/randomticks/helpers.goose:52` `leaf_sapling_item_id`, `:200` `has_nearby_log`
  - `src/world/randomticks/tick.goose:29` `seed_section_lcg`, `:33` `clear_pending_leaves`, `:115` `tick_pending_leaves`
  - `src/world/redstone/devices.goose:61` `is_dispenser`
  - `src/world/redstone/power.goose:151` `has_solid_support_below`, `:284` `set_wire_power`, `:543` `neighbor_source_power`
  - `src/world/redstone/ticks.goose:58` `drain_released_plates`
  - `src/world/redstone/types.goose:397` `is_piston_normal`, `:411` `is_redstone_any`
  - `src/world/terrain/noise.goose:131` `fbm_height`
  - `src/world/weather.goose:310` `vanilla_set_rain`, `:337` `vanilla_get_thunder_level`
  - `src/world/world/scheduler.goose:44` `tick_priority_from_i8`, `:55` `queue_dirty_light`, `:278` `pq_clear`
  - `src/world/world/tick.goose:70` `consume_lightning`
  - `src/world/world/types.goose:171` `is_chunk_loaded`
  - `src/world/worldgen/carver.goose:69` `aquifer_status_at`, `:80` `aquifer_default_fluid`
  - `src/world/worldgen/climate.goose:41` `climate_unquantize`, `:50` `climate_param_span`, `:157` `select_biome_nearest`
  - `src/world/worldgen/density.goose:79` `df_sub`, `:87` `df_div`, `:107` `df_square`, `:111` `df_cube`, `:115` `df_half_negative`, `:119` `df_quarter_negative`
  - `src/world/worldgen/features.goose:100` `leaf_is_persistent`
  - `src/world/worldgen/mc263_content.goose:60` `mc263_dappled_forest_ground_block`, `:64` `mc263_sulfur_caves_base_block`
  - `src/world/worldgen/nether_end.goose:148` `nether_default_block_for_y`
  - `src/world/worldgen/pipeline.goose:72` `heightmap_motion_blocking`, `:84` `heightmap_motion_blocking_no_leaves`, `:96` `heightmap_ocean_floor`
  - `src/world/worldgen/rng.goose:275` `xoroshiro_consume`, `:413` `legacy_pos_from_seed`
  - `src/world/worldgen/structures.goose:55` `spec_igloos`, `:59` `spec_jungle_temples`, `:63` `spec_swamp_huts`, `:163` `frequency_passes_legacy_type_1`, `:188` `has_structure_in_chunk_radius`, `:208` `select_nether_complex_kind`

*(Assessment: Most of these 98 functions are intentional public module API / parity surface rather than broken dead code, though some—such as `remove_campfire`/`remove_jukebox`/`remove_lectern`/`remove_bookshelf`/`remove_decorated_pot`/`remove_shulker_box`/`remove_dispenser`—indicate block-break cleanup hooks that may not yet be wired, and `decode_chunk_v5`/`decode_chunk_v6`/`decode_chunk_lwr2` are redundant unchecked wrappers.)*

### 2D. Unreferenced Top-Level Constants
- **73** non-generated `const` definitions have `<= 1` occurrence repo-wide:
  - 29 canonical biome IDs in `src/world/terrain/biomes.goose` (`BIOME_*`, complete 67-biome registry)
  - 9 generation step constants in `src/world/worldgen/features.goose:10-20` (`STEP_*`)
  - 8 chunk status constants in `src/world/worldgen/pipeline.goose:13-20` (`STATUS_*`)
  - 7 Bedrock LevelDB format constants in `src/world/convert_bedrock.goose:9-19`
  - 20 miscellaneous constants across `anticheat/types.goose` (`WALK_SPEED`, `SPRINT_SPEED`, `SPEED_TOL`), `blocks.goose` (`STRAW_BED`, `POPLAR_SHELF`, `ANVIL`, `DECORATED_POT`), `combat.goose` (`SWEEP_RADIUS`), `block_entities.goose` (`CAMPFIRE_COOK_TICKS`), `item.goose` (`ITEM_GRAVEL`), `chunk.goose` (`SECTION_VOLUME`), `meta.goose` (`REGION_SLOTS`), `randomticks/tick.goose` (`MAX_PENDING_LEAVES`), `terrain/biomes.goose` (`LAVA_LEVEL`), `terrain/dimensions.goose` (`NETHER_FORTRESS_SEPARATION`, `END_CITY_SEPARATION`, `END_CITY_SALT`), `worldgen/carver.goose` (`CARVER_NEIGHBOR_RADIUS`), `worldgen/mc263_content.goose` (`MC263_NEW_WORLDGEN_JSON_COUNT`, `POPLAR_VARIANT_RED`), `worldgen/noise.goose` (`MAX_NOISE_OCTAVES`).

---

## 3. Hardcoded IDs & Magic Numbers Audit

### 3A. Raw Block State, Item, Protocol, & Packet IDs in Logic
- **Raw non-zero block state IDs in logic**: **0** (all 60 canonical block constants are encapsulated in `src/gameplay/blocks.goose`; gameplay & world logic consistently uses `blocks::*` and `blocks::id_by_name(...)`).
- **Raw non-zero item IDs in logic**: **0** (all 49 canonical item constants are encapsulated in `src/gameplay/item.goose`; logic consistently uses `item::*` and `item::id_by_name(...)`).
- **Raw protocol / packet IDs in logic**: **0** (Java protocol `777` and Bedrock protocol `2225` are defined exclusively in `src/core/version.goose:60,62,137`).

### 3B. Minor Raw-Zero IDs in Logic (`2` findings)
1. `src/world/persistence/chunks.goose:37` — `if chunk::get_block_idx(c, base + j) != 0 {`
   - Uses raw literal `0` instead of `blocks::AIR`.
2. `src/world/convert_bedrock.goose:35` — `if dim_id != 0 {`
   - Uses raw literal `0` for Overworld dimension ID instead of a named constant (e.g., `dimension::OVERWORLD`).

### 3C. Duplicated Current Version Literals Outside `src/core/version.goose` (`4` files, `29` lines)
While these are all **current** target versions (`5023`, `"26.3"`, `"1.26.66"`), they are duplicated across 4 `src/world/` files instead of referencing `version::current()` or a single canonical DataVersion constant:
1. `src/world/convert.goose`:
   - `:15` `const ANVIL_DATA_VERSION: i32 = 5023;`
   - `:211` `"(Minecraft 26.3)"`
2. `src/world/convert_bedrock.goose`:
   - `:9` `const BEDROCK_INVENTORY_VERSION: const u8[:] = "1.26.66";`
   - `:71` `java_data_ver: i64 = 5023,`
   - `:92` `m.minecraft_version = "26.3";`
3. `src/world/persistence/meta.goose`:
   - `:21-22` `JAVA_26_3_DATA_VERSION = 5023`, `JAVA_26_3_MC_VERSION = "26.3"`
   - `:29-30` struct field defaults `5023`, `"26.3"`
   - `:59, :61, :161, :172, :181, :183, :190` inline `"26.3"` / `"pre-5023"` strings
4. `src/world/persistence_upgrade.goose`:
   - `:10, :12` `DATA_VERSION_26_3 = 5023`, `MC_VERSION_26_3 = "26.3"`
   - `:23-24, :42, :55` struct field defaults `5023`
   - `:382, :385, :388, :392, :394, :397` inline `"26.3"` / `"pre-5023"` strings

---

## 4. Dependency DAG & Codegen Index Checks

| Command | Result | Details |
|---|---|---|
| `python tools/cli/check_deps.py` | **PASS** | `scanned 257 .goose files (1394 internal import edges)` — `0 layer/edition/lw.build violations, 0 import cycles` |
| `python tools/codegen/gen_indexes.py --check` | **PASS** | `generated index up-to-date (308 .goose files, sha256=95989e27ca15)` |

---

## 5. Five Goose Verification Gates

All 5 gates executed on clean worktree `.cache/worktrees/W5-VER-CLEAN-01` with isolated `GOOSE_HOME=.cache/tmp/W5-VER-CLEAN-01/goose_home`:

| # | Gate Command | Exit Code | Duration | Result |
|---|---|---:|---:|---|
| 1 | `goose format --check src tests tools livingworld.goose` | `0` | `10.5s` | **PASS** |
| 2 | `goose check livingworld.goose` | `0` | `28.7s` | **PASS** |
| 3 | `goose check tests/run_tests.goose` | `0` | `37.7s` | **PASS** |
| 4 | `goose run tests/run_tests.goose` | `0` | `207.0s` | **PASS** (9/9 suites: `test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`) |
| 5 | `goose build -o .cache/tmp/W5-VER-CLEAN-01/livingworld.exe livingworld.goose` | `0` | `377.4s` | **PASS** (binary built cleanly) |
