# ADR-0006: Modular Subsystem Decomposition & Automated Architecture Quality Gates

- **Status:** Accepted & Active (`refactor/modular-architecture`)
- **Date:** `2026-12-04`
- **Research Grounding:** `docs/research/r6-systems-code-quality.md`, `docs/research/r7-modular-refactoring-and-quality-standards.md`

## Context & Problem
Following rapid feature parity delivery for Java `26.3` (protocol `777`) and Bedrock `26.66` (protocol `2225`), several structural hotspots accumulated across the `398` `.goose` files and `9` native `.c`/`.h` files:
1. **`src/command/` is a flat 38-file directory** mixing parser, entity selector, static advancement/recipe data, persistent stores, domain handlers, and execution dispatch without subdirectory boundaries.
2. **Oversized `.goose` and native `.c` modules**: 5 handwritten C files in `src/native/` exceed 1,000 LOC (`1,038–1,479` LOC), and several `.goose` modules in `src/world/`, `src/entity/`, `src/gameplay/`, and `src/protocol/` exceed the preferred `<= 500` LOC cohesive band (`501–902` LOC) by mixing data tables, wire encoding, or misplaced FFI bindings.
3. **Hygiene & drift**: An empty untracked `src/worldconvert/` directory remains on disk; duplicate string/item/packet helpers exist across subsystems; `docs/ARCHITECTURE.md` and `README.md` lag behind actual file counts; and CI lacks mechanical checks for manifest bijectivity, empty directories, unreachable modules, and generated-file provenance.

## Options Considered
1. **Leave flat structure and only enforce the 2,000-LOC cap**: Zero churn, but hurts analyzability, onboarding, and ownership clarity (`ISO/IEC 25010`).
2. **Break up namespaces per subdirectory (`namespace command_parser;`, etc.)**: High churn across `src/protocol/`, `src/server/`, and `tests/`, risking import breakage with minimal benefit.
3. **Facade + nested-directory decomposition preserving parent layer namespaces, paired with deterministic CI architecture gates (Selected)**: Matches the proven Goose convention already used in `src/world/world/*` and `src/entity/mob/*`.

## Decision & Migration Map
1. **`src/command/` Modular Layout (`namespace command;` preserved in all files)**:
   - Root public facade: `src/command/command.goose`
   - `src/command/data/`: `advancement_data.goose`, `advancement_story_nether.goose`, `advancement_end_adv_a.goose`, `advancement_adv_b.goose`, `advancement_husbandry.goose`, `recipe_book_a.goose`, `recipe_book_b.goose`
   - `src/command/parser/`: `types.goose`, `coords.goose`, `parser.goose`
   - `src/command/selector/`: `meta.goose`, `parse.goose`, `selector.goose`
   - `src/command/state/`: `gamerule.goose`, `advancement_store.goose`, `advancement.goose`, `recipe_book.goose`, `parity_store.goose`, `player_meta_store.goose`, `registry.goose` *(placing `registry.goose` in `state/` guarantees strict directory-level acyclicity as well as file-level acyclicity: `data -> parser -> selector -> state -> handlers -> engine -> command.goose`)*
   - `src/command/handlers/`: `admin.goose`, `admin_bans.goose`, `damage.goose`, `damage_types.goose`, `player.goose`, `player_inv.goose`, `player_meta.goose`, `player_meta_score.goose`, `world.goose`, `world_blocks.goose`, `world_border.goose`, `parity_ops.goose`, `parity_player.goose`, `parity_world.goose`
   - `src/command/engine/`: `dispatch_exec_cond.goose`, `dispatch_execute.goose`, `dispatch.goose`
   - External direct callers in `src/protocol/` and `tests/` are updated to the new paths, alongside `docs/OWNERSHIP.md` and `tools/codegen/generated_module_index.json`.

2. **Repository-Wide Cohesive Splits (`.goose` & `src/native/*.c`)**:
   - `src/entity/mob/registry.goose` (827 LOC) -> extract 161-entry Vanilla Java 26.3 table into `src/entity/mob/vanilla_registry.goose`.
   - `src/world/chunk_sections.goose` (902 LOC) -> extract cold compaction/loader helpers into `src/world/chunk_compact.goose`.
   - `src/world/world/blocks.goose` (730 LOC) -> extract connectable-block helpers into `src/world/world/connectables.goose`.
   - `src/gameplay/container/types.goose` (622 LOC) -> extract structure-chest loot populator into `src/gameplay/container/structure_loot.goose` and deduplicate slot insertion helpers (fixing `chest_insert_stack` durability check).
   - `src/protocol/java/play_actions_slots.goose` (599 LOC) -> extract brewing stand state/handler into `src/protocol/java/play_actions_brewing.goose`.
   - `src/protocol/java/play_actions_chat.goose` (561 LOC) -> extract biome packet helper / deduplicate Bedrock chat relay helper.
   - `src/native/*.c` (>1,000 LOC): split along protocol/crypto/compression boundaries and register every C translation unit in `src/lw.build` while keeping identical exported `lw_*` C ABI symbols.

3. **Automated Architecture Quality Gates (`tools/cli/check_deps.py`, `tools/cli/run_ci.py`)**:
   - Bijective `src/lw.build` `c_sources` check against `src/native/**/*.c`.
   - Test registration check ensuring every `tests/test_*.goose` is imported by `tests/run_tests.goose` or listed in `STANDALONE_GOOSE_TESTS`.
   - Empty directory check under `src/`.
   - Generated-file provenance header check on `src/native/data/*.c`.
   - Unified `OLD_VERSION_PATTERN` between `tools/cli/run_ci.py` and `.github/workflows/ci.yml`.

## Consequences & Verification
- **Zero behavioral regression**: All existing unit, integration, and crossplay tests (`tests/run_tests.goose` + all 45 standalone Goose tests + `tools/cli/run_ci.py`) must remain 100% green after every atomic phase.
- **Zero hot-path overhead**: Facade imports and static C translation-unit splits incur zero runtime allocations or indirection penalties.
- **Governance sync**: Every file move/addition updates `docs/OWNERSHIP.md` and `tools/codegen/generated_module_index.json` atomically so `wp_status.py --check-ownership` and `gen_indexes.py --check` always pass.
