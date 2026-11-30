# PL8 — Squad 6 (Player & Commands): Brigadier Parser, Target Selectors, `/execute` & `/damage`

- **Worktree / Branch**: `.cache/worktrees/s6-pl8` / `wp/s6-pl8`
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Owned Paths Touched**:
  - `src/command/parser.goose`
  - `src/command/registry.goose`
  - `src/command/selector.goose`
  - `src/command/dispatch.goose`
  - `src/command/command.goose`
  - `src/command/cmd_damage.goose`
  - `tests/test_area11_commands.goose`
  - `docs/work/PL8.md`

---

## 1. Summary of Changes

### A. Brigadier Command Parser (`src/command/parser.goose`, `src/command/registry.goose`)
- **Quoted & Structured Tokenizer (`tokenize_args`)**: Supports `"..."` and `'...'` quoted strings with backslash escapes (`\"`, `\'`, `\\`), and preserves bracketed `[...]` and braced `{...}` Brigadier arguments as single tokens even when they contain spaces.
- **Typed Argument Parsers**:
  - `parse_bool`: strict lowercase Brigadier `"true"` / `"false"`.
  - `parse_i32_bounded`, `parse_i64_bounded`, `parse_f32_bounded`, `parse_f64_bounded`: inclusive range-bounded numeric parsers.
  - `ResourceLocation` + `parse_resource_location`: canonical `[namespace:]path` validation (defaults to `minecraft`, rejects uppercase, double colons, empty paths, and illegal characters).
  - `parse_local_vec3` + `parse_vec3_coords`: exact Java 26.3 `LocalCoordinates.getPosition` (`^left ^up ^forwards`) using `(yaw, pitch)` basis vectors; rejects mixing local (`^`) with world (`~` or absolute) coordinates.
  - `parse_quoted_string`: Brigadier `StringArgumentType` (double-quoted, single-quoted with escapes, and unquoted words).
  - `BlockPredicate` + `parse_block_predicate`: `[#]namespace:block[prop=val,...]{snbt}`.
  - `ItemPredicate` + `parse_item_predicate`: `[#]namespace:item[component=val,...]` and `{snbt}`.
  - `SnbtKind` + `parse_snbt`: zero-alloc SNBT validator supporting compounds, lists, typed arrays (`[B;...]`, `[I;...]`, `[L;...]`), quoted/unquoted strings, booleans, and typed numeric suffixes (`b`/`s`/`l`/`f`/`d`) with bounded nesting depth (`<= 32`).
- **Execution Source Override (`ExecOverride` / `g_exec_override`)**: Allows `/execute` to override `sender_pos` and `sender_rot` during `run` without mutating player coordinates, safely restored via `defer`.
- **Registry (`src/command/registry.goose`)**: Kept `BUILTIN_SPEC_COUNT = 23` for backward compatibility (`tests/test_gameplay.goose`), bumped `TOTAL_SPEC_COUNT = 34`, and registered `/damage` (OP level 2) and `/execute` (OP level 2).

### B. Target Selectors (`src/command/selector.goose`)
- Added Java 26.3 **`@n`** (nearest single entity: default `sort=nearest`, `limit=1`) alongside `@p`, `@a`, `@r`, `@s`, `@e`.
- Implemented all required selector arguments:
  - `x`, `y`, `z` and volume box `dx`, `dy`, `dz` (including negative deltas).
  - `distance`, `limit` (`c`), `sort` (`nearest` / `furthest` / `random` / `arbitrary`).
  - `type` (including `!type` and `minecraft:` prefix stripping), `gamemode` (`m`, including `!gamemode`), `name` (including `!name` and quoted names), `level`.
  - `tag` (including `!tag`, `tag=` for no tags, `tag=!` for any tag) and `team` (including `!team`, `team=` for no team, `team=!` for any team), backed by a zero-heap-alloc command-layer `SelectorMetaStore`.
  - `x_rotation` (pitch) and `y_rotation` (yaw, including `±180°` wrap-around ranges such as `135..-135`).
- Added `resolve_targets_at(pmgr, sender, token, base_x, base_y, base_z)` for `/execute` origin-relative resolution.

### C. `/execute` Subcommand Engine (`src/command/dispatch.goose`)
- Iterative, zero-recursion, fixed-worklist (`ExecuteContext[..64]`) `/execute` dispatcher supporting:
  - Modifiers: `as <targets>`, `at <targets>`, `positioned <x y z | as <targets>>`, `rotated <yaw pitch | as <targets>>`, `facing <x y z | entity <targets> <feet|eyes>>`, `align <axes>`, `anchored <feet|eyes>`, `in <dimension>`.
  - Conditions (`if` / `unless`): `block`, `blocks <all|masked>`, `entity`, `score` (`<`, `<=`, `=`, `>=`, `>`, `matches <range>`), `dimension`.
  - Storage: `store <result|success> score <target> <objective>` backed by a lightweight `ScoreStore`.
  - Execution: `run <command...>` with automatic local `^` coordinate resolution for downstream block/entity commands (`setblock`, `fill`, `tp`, `summon`, `damage`).

### D. `/damage` Command (`src/command/cmd_damage.goose`, `src/command/dispatch.goose`, `src/command/command.goose`)
- Full Java 26.3 `/damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]` with all 51 canonical damage types, `#minecraft:bypasses_armor` (19 types), `#minecraft:bypasses_invulnerability` (`out_of_world`, `generic_kill`), and `#minecraft:is_fire` (8 types).
- Supports `dispatch_damage` (player-only) and `dispatch_damage_with_mobs` (players + living mobs in `mob::Store`), including unified `@n` nearest-entity selection across players and mobs, local `^` coordinates for `at <location>`, and `player::record_damage_cause` + `player::apply_damage_with_epf` without touching files outside owned paths.

---

## 2. Verification & Gate Results

All 5 mandatory Goose pre-commit gates + standalone Area 11 tests passed with **zero errors and zero warnings**:

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (`built livingworld.exe`, 4,488,704 bytes; removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`, incl. 4 new PL8 suites) |

### TDD / Unit Evidence (`tests/test_area11_commands.goose`)
- Red phase verified first (`goose check` failed on missing `parse_bool`, `reset_selector_meta`, `reset_scores`, `dispatch_with_mobs`).
- Green phase verified with `test_pl8_brigadier_parser`, `test_pl8_selectors_26_3`, `test_pl8_execute_subcommands`, and `test_pl8_damage_command`, plus updated `RECIPE_BOOK_COUNT` assertion (43) in `test_advancements_and_recipe_book`.

---

## 3. Interface Change Requests (ICRs)

1. **`src/protocol/java/play_actions.goose` & `src/server/server.goose`**: Route chat/command dispatch through `command::dispatch_with_mobs` (passing `mob::Store`) and handle `CommandActionKind.DamageTarget` to emit Java 26.3 `DamageEvent` / `HurtAnimation` / `SetHealth` packets on `/damage`.
2. **`src/protocol/java_packets/play_state.goose`**: Encode Brigadier typed argument parsers (`entity`, `vec3`, `block_predicate`, `item_predicate`, `resource_location`, `nbt_compound_tag`, `damage_type`) in the `Commands` (declare commands) packet for `/damage` and `/execute` tab completion.
3. **`src/entity/player/types.goose`**: Persist entity `tags`, `team`, and `dimension` directly on `player::Player` (and `mob::MobEntity`) so `selector.goose` can read them natively instead of the command-layer `SelectorMetaStore`.
4. **`tests/run_tests.goose`**: Import and run `test_area11_commands::run_all()` in the master test runner so command regressions are caught on every CI run.

---

## 4. Open Blockers / Live Oracle Parity Notes

- Live Java `26.3` `server.jar` wire-level difftest traces for `/execute` nested chains, `/damage` packet ordering (`DamageEvent` + `SetHealth` + death broadcast), and `Commands` Brigadier tree wire encoding remain open until ICR #1 and ICR #2 are wired into `src/protocol/java/*`.
- `/execute store <result|success> block|bossbar|entity|storage` (non-score store targets) and `/execute if|unless biome|loaded|predicate|data|items` are deferred to follow-up WPs once those subsystems expose query APIs.
