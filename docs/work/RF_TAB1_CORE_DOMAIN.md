# Worker Tab #1 — Core & Domain Layers Refactoring Report (`RF-01..RF-10`)

- **Date**: 2026-12-01
- **Baseline**: `main @ 5770351` (2 docs commits ahead of `49d7972`)
- **Scope**: Behavior-preserving modular refactoring of `src/core/*`, `src/gameplay/*`, `src/world/{interact,world,chunk,terrain,fire,fluid,crack,randomticks,redstone}*`, `src/entity/{player,mob,raid,spatial,vehicle,combat_sim}*`, `src/command/*`, and `src/server/*` across 10 isolated git worktrees (`.cache/worktrees/rf_01`..`rf_10`, branches `wp/rf-01`..`wp/rf-10`).
- **Result**: **10/10 branches PASS** all 5 Goose gates (`format --check`, `check livingworld.goose`, `check tests/run_tests.goose`, `run tests/run_tests.goose`, `build`), `tools/cli/check_deps.py` (0 violations, 0 cycles), and `tools/codegen/gen_indexes.py --check`. Zero files `> 500` LOC remain across all owned paths (39 oversized monoliths split into cohesive submodules; max LOC reduced from **1,648 -> 496**).

---

## Summary Matrix

| ID | Branch | Commit(s) | Owned Scope | Files (Before -> After) | Max LOC (Before -> After) | Over-500 Remaining | All 5 Goose Gates + DAG + Index |
|---|---|---|---|---:|---:|---:|---|
| **RF-01** | `wp/rf-01` | `7246496`, `49e0f44` | `src/core/*` | 13 -> 14 | 605 -> 406 (`auth/skin_fetch.goose`) | 0 | PASS |
| **RF-02** | `wp/rf-02` | `2b3776d`, `d8324eb` | `src/gameplay/*` | 30 -> 39 | 542 -> 493 (`container/furnace.goose`) | 0 | PASS |
| **RF-03** | `wp/rf-03` | `a36e63c` | `src/world/interact/*` | 2 -> 7 | 1,648 -> 400 (`functional_blocks.goose`) | 0 | PASS |
| **RF-04** | `wp/rf-04` | `25c3b96` | `src/world/{world,chunk,terrain}*` | 12 -> 18 | 1,280 -> 496 (`world/support_predicates.goose`) | 0 | PASS |
| **RF-05** | `wp/rf-05` | `49c2fe2` | `src/world/{fire,fluid,crack,randomticks}*` | 6 -> 14 | 736 -> 468 (`randomticks/helpers.goose`) | 0 | PASS |
| **RF-06** | `wp/rf-06` | `c4ca66f` | `src/world/redstone/*` | 8 -> 12 | 837 -> 457 (`pistons_resolve.goose`) | 0 | PASS |
| **RF-07** | `wp/rf-07` | `11ef353`, `bdd37d8` | `src/entity/player/*` | 7 -> 11 | 889 -> 421 (`persistence.goose`) | 0 | PASS |
| **RF-08** | `wp/rf-08` | `74459f0` | `src/entity/{mob,raid,spatial,vehicle,combat_sim}*` | 19 -> 28 | 841 -> 455 (`spatial_push.goose`) | 0 | PASS |
| **RF-09** | `wp/rf-09` | `1a9b94e` | `src/command/*` | 15 -> 32 | 1,439 -> 471 (`advancement_data_story_nether.goose`) | 0 | PASS |
| **RF-10** | `wp/rf-10` | `6157fcc` | `src/server/*` | 3 -> 6 | 758 -> 379 (`tui.goose`) | 0 | PASS |

> **Merge Queue Note**: Each branch updated `tools/codegen/generated_module_index.json` via `python tools/codegen/gen_indexes.py --write` so its own CI gate passes cleanly. When integrating `wp/rf-01`..`wp/rf-10` into `main`, regenerate `tools/codegen/generated_module_index.json` once after merging all branches (`python tools/codegen/gen_indexes.py --write`). All owned `src/*` paths are 100% disjoint across all 10 branches.

---

## Per-Work-Package Audit & Refactor Details

### RF-01 (`wp/rf-01`) — `src/core/*`
- **Commits**:
  - `7246496`: `refactor(core): split skin_fetch out of auth/crypto below 500 LOC`
  - `49e0f44`: `refactor(core): replace magic constants and document auth/crypto invariants`
- **Splits**:
  - `src/core/auth/crypto.goose` (605 LOC) -> `src/core/auth/crypto.goose` (242 LOC) + `src/core/auth/skin_fetch.goose` (406 LOC), wired in `src/core/auth.goose` facade.
- **Cleanup & Invariants**:
  - Replaced magic numbers with named constants (`UUID_BYTE_LEN`, `UUID_V3_VERSION_MASK/BITS`, `UUID_RFC4122_VAR_MASK/BITS`, `MOJANG_HTTP_TIMEOUT_MS`, `HTTP_STATUS_OK`, `BEDROCK_AES256_KEY_LEN`, `BEDROCK_IV_PREFIX_LEN`, `BEDROCK_IV_COUNTER_LO`, `P384_PRIV_KEY_LEN`, `P384_PUB_KEY_LEN`, `MAX_SKIN_SOURCE_LEN`, `MAX_MC_USERNAME_LEN`, `MAX_TEX_PROP_LEN`, `MAX_SKIN_RGBA_LEN`, `MAX_CAPE_RGBA_LEN`, `SKIN_HTTP_TIMEOUT_MS`, `MIN_PNG_HEADER_BYTES`, `MOJANG_UUID_HEX_LEN`, `ASCII_CASE_DELTA`).
  - Removed dangling section header comment at EOF of `crypto.goose`.
  - Documented public invariants for RFC 4122 v3 UUID bit masks, Bedrock AES-256-CTR IV layout, P-384 handshake JWT key lengths, and FIFO skin fetch cache bounds.

### RF-02 (`wp/rf-02`) — `src/gameplay/*`
- **Commits**:
  - `2b3776d`: `refactor(gameplay): split oversized gameplay modules below 500 LOC`
  - `d8324eb`: `refactor(gameplay): replace magic numbers and deduplicate helpers`
- **Splits**:
  - `combat.goose` (542) -> `combat.goose` (7), `combat/types.goose` (117), `combat/weapons.goose` (247), `combat/damage.goose` (198)
  - `container/codec.goose` (531) -> `container/codec.goose` (200), `container/codec_v3.goose` (346)
  - `enchant/rules.goose` (527) -> `enchant/rules.goose` (192), `enchant/formulas.goose` (196), `enchant/table.goose` (164)
  - `item.goose` (505) -> `item.goose` (6), `item/registry.goose` (156), `item/durability.goose` (168), `item/properties.goose` (203)
- **Cleanup**:
  - Audited all 39 gameplay files: zero stray hardcoded block/item IDs outside canonical constant definitions.
  - Replaced magic numbers across combat, containers, enchanting, items, and loot with named constants.
  - Removed duplicate `loot_str_ends_with` (delegated to `item::has_suffix`), deduplicated EPF reduction in `fall_damage`, and removed 4 unused imports (`core.net`, `json`, `gameplay.blocks` x2).

### RF-03 (`wp/rf-03`) — `src/world/interact/*`
- **Commit**: `a36e63c` — `refactor(world): split interact/functional (1648 LOC) into 6 cohesive submodules <= 500 LOC`
- **Splits**:
  - `src/world/interact/functional.goose` (1,648 LOC) -> `functional.goose` (58, dispatcher), `functional_types.goose` (267, types/storage/comparators/helpers), `functional_doors.goose` (380, doors/trapdoors/gates/beds), `functional_blocks.goose` (400, note block/cake/composter), `functional_world.goose` (328, cauldrons/campfire/candles/anchor/bell/jukebox/dragon egg), `functional_tools.goose` (359, harvest/beehive/end portal/flower pot/lectern/bookshelf/redstone ore/tool-on-block).
- **Audit**: Zero raw hardcoded block/item IDs (all references use `blocks::*`, `item::*`, or canonical `minecraft:*` block/item names).

### RF-04 (`wp/rf-04`) — `src/world/{world,chunk,terrain}*`
- **Commit**: `25c3b96` — `refactor(world): split support, terrain/dimensions, and chunk below 500 LOC`
- **Splits**:
  - `src/world/world/support.goose` (1,280) -> `support_predicates.goose` (496), `support_place.goose` (332), `support.goose` (488)
  - `src/world/terrain/dimensions.goose` (951) -> `dimensions_nether.goose` (381), `dimensions_end.goose` (366), `dimensions.goose` (237)
  - `src/world/chunk.goose` (609) -> `chunk.goose` (5, facade), `chunk_sections.goose` (254), `chunk_access.goose` (362)
- **Audit**: Verified zero duplicated version literals inside owned `src/world/{world,chunk,terrain}*` paths (version literals exist only in out-of-scope `src/world/convert*.goose` and `src/world/persistence*.goose`).

### RF-05 (`wp/rf-05`) — `src/world/{fire,fluid,crack,randomticks}*`
- **Commit**: `49c2fe2` — `refactor(world): split fire, fluid, crack, and randomticks below 500 LOC`
- **Splits**:
  - `src/world/fire.goose` (736) -> `fire.goose` (5, facade), `fire_flammability.goose` (325), `fire_tick.goose` (425)
  - `src/world/randomticks/growth.goose` (706) -> `growth_crops.goose` (385), `growth.goose` (333)
  - `src/world/fluid.goose` (688) -> `fluid.goose` (5, facade), `fluid_state.goose` (318), `fluid_flow.goose` (386)
  - `src/world/randomticks/tick.goose` (656) -> `tick_helpers.goose` (379), `tick.goose` (294)
  - `src/world/crack.goose` (642) -> `crack.goose` (5, facade), `crack_mining.goose` (318), `crack_support.goose` (336)

### RF-06 (`wp/rf-06`) — `src/world/redstone/*`
- **Commit**: `c4ca66f` — `refactor(redstone): split pistons, devices, components, and power below 500 LOC`
- **Splits**:
  - `pistons.goose` (837) -> `pistons_resolve.goose` (457), `pistons.goose` (393)
  - `devices.goose` (637) -> `devices_io.goose` (412), `devices.goose` (240)
  - `components.goose` (600) -> `components_diodes.goose` (241), `components.goose` (375)
  - `power.goose` (545) -> `power_wire.goose` (294), `power.goose` (261)
- **Audit**: Zero raw magic block/item IDs; all redstone timing/priority constants remain named.

### RF-07 (`wp/rf-07`) — `src/entity/player/*`
- **Commits**:
  - `11ef353`: `refactor(entity): split player vitals, damage, and effects below 500 LOC`
  - `bdd37d8`: `refactor(entity): centralize player Edition.Java checks into mechanics helpers`
- **Splits**:
  - `vitals.goose` (889) -> `vitals_spawn.goose` (263), `vitals_env.goose` (332), `vitals.goose` (329)
  - `vitals_damage.goose` (695) -> `vitals_combat.goose` (354), `vitals_damage.goose` (359)
  - `effects.goose` (510) -> `effects_registry.goose` (190), `effects.goose` (332)
- **Edition Isolation**:
  - Replaced all 11 scattered `p.edition == version::Edition.Java` / `ed == version::Edition.Java` domain branches across `vitals_spawn.goose`, `vitals_env.goose`, `effects.goose`, `persistence.goose`, and `inventory.goose` with centralized `uses_java_player_mechanics(p)`, `cleared_fire_ticks_for(p)`, and `initial_fire_ticks_for_edition(ed)` helpers + named `CLEARED_FIRE_TICKS_JAVA` (`-20`) / `CLEARED_FIRE_TICKS_BEDROCK` (`0`) constants in `src/entity/player/types.goose`.

### RF-08 (`wp/rf-08`) — `src/entity/{mob,raid,spatial,vehicle,combat_sim}*`
- **Commit**: `74459f0` — `refactor(entity): split mob, raid, spatial, minecart, and explosions below 500 LOC`
- **Splits**:
  - `mob/brain.goose` (841) -> `mob/brain_goals.goose` (446), `mob/brain.goose` (433)
  - `vehicle/minecart.goose` (681) -> `vehicle/minecart_rails.goose` (368), `vehicle/minecart.goose` (328)
  - `mob/physics.goose` (641) -> `mob/physics_motion.goose` (408), `mob/physics.goose` (254)
  - `raid.goose` (617) -> `raid.goose` (5, facade), `raid_core.goose` (370), `raid_rewards.goose` (259)
  - `spatial.goose` (608) -> `spatial.goose` (5, facade), `spatial_push.goose` (455), `spatial_grid.goose` (162)
  - `mob/registry.goose` (548) -> `mob/registry_defs.goose` (250), `mob/registry.goose` (308)
  - `combat_sim/explosions.goose` (542) -> `combat_sim/explosions_core.goose` (351), `combat_sim/explosions.goose` (206)

### RF-09 (`wp/rf-09`) — `src/command/*`
- **Commit**: `1a9b94e` — `refactor(command): split all 10 oversized command modules <= 500 LOC and remove Edition.Java branch`
- **Splits (all 10 oversized files)**:
  - `advancement_data.goose` (1,439) -> `advancement_data.goose` (21), `_story_nether.goose` (471), `_end_adv_a.goose` (376), `_adv_b.goose` (265), `_husbandry.goose` (345)
  - `parser.goose` (1,134) -> `parser_types.goose` (345), `parser_coords.goose` (398), `parser.goose` (428)
  - `cmd_player_meta.goose` (1,058) -> `cmd_player_meta_store.goose` (379), `cmd_player_meta_score.goose` (429), `cmd_player_meta.goose` (317)
  - `dispatch.goose` (941) -> `dispatch_exec_cond.goose` (469), `dispatch_execute.goose` (441), `dispatch.goose` (100)
  - `cmd_admin.goose` (826) -> `cmd_admin_bans.goose` (435), `cmd_admin.goose` (421)
  - `selector.goose` (804) -> `selector_meta.goose` (321), `selector_parse.goose` (292), `selector.goose` (218)
  - `cmd_damage.goose` (654) -> `cmd_damage_types.goose` (344), `cmd_damage.goose` (326)
  - `cmd_world_blocks.goose` (651) -> `cmd_world_border.goose` (360), `cmd_world_blocks.goose` (319)
  - `advancement.goose` (651) -> `advancement_store.goose` (291), `advancement.goose` (371)
  - `cmd_player.goose` (645) -> `cmd_player_inv.goose` (459), `cmd_player.goose` (216)
- **Edition Isolation**:
  - Removed the `p.edition == version::Edition.Java` domain branch and `import core.version` from `cmd_player_meta.goose` (`/effect give instant_health`), replacing it with `!combat::is_bedrock_mechanics()`.

### RF-10 (`wp/rf-10`) — `src/server/*`
- **Commit**: `6157fcc` — `refactor(server): split server_loop into phase modules and named constants`
- **Splits**:
  - `src/server/server_loop.goose` (758) -> `tick_state.goose` (115, `Runtime` + named tick constants + reusable scratch buffers), `tick_world.goose` (218, world/randomticks/falling/entities phases), `tick_players.goose` (347, command instant health + player vitals/env + maintenance/autosave phases), `server_loop.goose` (161, clean 6-phase 20 Hz orchestrator).
- **Cleanup**:
  - Eliminated all magic tick/budget/period numbers (`WORLD_LIGHT_PRESSURE_NS`, `MSPT_SAMPLE_WINDOW`, `TENTHS_MS_NS`, `TICKS_PER_SECOND`, `DEFAULT_LIGHT_BUDGET`, `PRESSURE_LIGHT_BUDGET`, `OVERLOAD_LIGHT_BUDGET`, `DEFAULT_SCHED_BUDGET`, `OVERLOAD_SCHED_BUDGET`, `DEATH_POOF_TICKS`, `MOB_SYNC_PERIOD_TICKS`, `MOB_SPAWN_PERIOD_TICKS`, `MOB_SPAWN_PHASE`, `FURNACE_SYNC_PERIOD`, `FURNACE_SYNC_PHASE`, `TIME_SYNC_PERIOD_TICKS`, `IDLE_WORLDGEN_PHASE`, `IDLE_WORLDGEN_RELEASE_NS`, `CHUNK_EVICT_PERIOD_TICKS`, `CHUNK_EVICT_PHASE`, `CHUNK_EVICT_KEEP_MARGIN`, `FIRE_RNG_SEED`).
  - Extracted `is_contact_damage_cause()` helper to deduplicate repeated contact-cause comparisons.

---

## Out-of-Scope Observation (No Action Taken)
- `src/world/persistence/chunks.goose` (620 LOC) and version literals in `src/world/convert*.goose` / `src/world/persistence*.goose` were outside RF-01..10 owned paths and intentionally left untouched.
