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

All 5 mandatory Goose pre-commit gates + standalone Area 11 tests passed with **zero errors and zero warnings** on branch `wp/s6-w8` (worktree `.cache/worktrees/s6-w8`, `GOOSE_HOME=.cache/tmp/S6_w8_goose`):

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (`built livingworld.exe`, 5,790,720 bytes; removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`, incl. all 4 PL8 suites) |

### Official Java 26.3 `server-26.3.jar` Registry & Tag Audit (`S6-W8`)
Directly extracted from `.cache/mc-26.3/versions/26.3/server-26.3.jar`:
- `data/minecraft/damage_type/*.json`: **51/51** canonical damage types match `cmd_damage.goose::is_valid_damage_type` 1:1 (`arrow`, `bad_respawn_point`, `cactus`, `campfire`, `cramming`, `dragon_breath`, `drown`, `dry_out`, `ender_pearl`, `explosion`, `fall`, `falling_anvil`, `falling_block`, `falling_stalactite`, `fireball`, `fireworks`, `fly_into_wall`, `freeze`, `generic`, `generic_kill`, `hot_floor`, `in_fire`, `in_wall`, `indirect_magic`, `lava`, `lightning_bolt`, `mace_smash`, `magic`, `mob_attack`, `mob_attack_no_aggro`, `mob_projectile`, `on_fire`, `out_of_world`, `outside_border`, `player_attack`, `player_explosion`, `sonic_boom`, `spear`, `spit`, `stalagmite`, `starve`, `sting`, `sulfur_cube_hot`, `sweet_berry_bush`, `thorns`, `thrown`, `trident`, `unattributed_fireball`, `wind_charge`, `wither`, `wither_skull`).
- `data/minecraft/tags/damage_type/*.json` (36 tag files):
  - `#minecraft:bypasses_armor`: **19/19** exact match (`on_fire`, `in_wall`, `cramming`, `drown`, `fly_into_wall`, `generic`, `wither`, `dragon_breath`, `starve`, `fall`, `ender_pearl`, `freeze`, `stalagmite`, `magic`, `indirect_magic`, `out_of_world`, `generic_kill`, `sonic_boom`, `outside_border`).
  - `#minecraft:bypasses_invulnerability` & `#minecraft:bypasses_resistance`: **2/2** exact match (`out_of_world`, `generic_kill`).
  - `#minecraft:is_fire`: **8/8** exact match (`in_fire`, `campfire`, `on_fire`, `lava`, `hot_floor`, `sulfur_cube_hot`, `unattributed_fireball`, `fireball`).
  - `#minecraft:bypasses_cooldown`: `[]` (0 entries).

### Live Paired Java 26.3 Oracle vs LivingWorld Probe (`S6-W8`, ports `25711–25714`, scratch `.cache/tmp/S6_w8`)
Executed headless official Java `26.3` `server.jar` (port `25711`) vs LivingWorld-New (Java `25712`, Bedrock `25713`, HTTP `25714`) across `/damage` and `/execute` scenarios:
- **Owned-Path Divergences Found & Fixed**:
  1. `/damage @s 0 minecraft:generic`: Java 26.3 rejects zero damage (`commands.damage.invulnerable`); LivingWorld previously returned `"Applied 0.0 damage"`. Fixed in `cmd_damage.goose` (`parsed.amount <= 0.0` -> `"Unable to apply damage"` for both players and mobs) and re-verified on live oracle.
  2. `/damage @s 1 minecraft:out_of_world` in Spectator mode (`gamemode == 3`): Java 26.3 applies `#minecraft:bypasses_invulnerability` damage to spectators (`commands.damage.success`); LivingWorld previously rejected `gamemode == 3` unconditionally. Fixed in `cmd_damage.goose` and re-verified on live oracle (`"Applied 1.0 damage to W8OracleBot"`).
  3. `/damage` command return value: Changed `res.arg_i32` in `cmd_damage.goose` to `1` on success (matching Java 26.3 `DamageCommand.damage()` return value for `/execute store result`).
  4. `/execute store` -> `/scoreboard` sync & mob entity check: Updated `dispatch.goose::set_score` to insert new `ScoreValue` entries into `g_pl9_store.scores` when absent, and wired `resolve_mob_targets_at` into `/execute if|unless entity` when `has_mobs` is true.
  5. `/execute as <target> run ...` permission inheritance: Added `has_perm_sender` / `perm_sender` / `perm_is_console` to `ExecOverride` in `parser.goose` and `dispatch.goose` so `/execute as <non-op>` retains the original caller's OP level (matching Java 26.3 `CommandSourceStack.withEntity`).
- **Live Packet Counts (Post-Fix Re-Probe)**:
  - `minecraft:system_chat`: oracle `20`, lw `20` (exact count match; all `/damage` pass/fail outcomes, `/execute positioned/rotated ^ ^ ^3 setblock`, `/execute if block`, `/execute if entity @n`, `/execute in minecraft:the_nether if dimension` match).
  - `minecraft:block_update`: oracle `1`, lw `1` (exact match).
  - `minecraft:damage_event`: oracle `5`, lw `0`; `minecraft:set_health`: oracle `17`, lw `9` (confirms ICR #1 below: `play_actions.goose` does not yet emit `DamageEvent` on `CommandActionKind.DamageTarget`).

---

## 3. Interface Change Requests (ICRs)

1. **`src/protocol/java/play_actions.goose` & `src/server/server.goose`**: Route chat/command dispatch through `command::dispatch_with_mobs` (passing `mob::Store`) and handle `CommandActionKind.DamageTarget` to emit Java 26.3 `DamageEvent` / `HurtAnimation` / `SetHealth` packets on `/damage` (confirmed by live oracle: `minecraft:damage_event` 5 vs 0).
2. **`src/protocol/java_packets/play_state.goose`**: Encode Brigadier typed argument parsers (`entity`, `vec3`, `block_predicate`, `item_predicate`, `resource_location`, `nbt_compound_tag`, `damage_type`) in the `Commands` (declare commands) packet for `/damage` and `/execute` tab completion.
3. **`src/entity/player/types.goose`**: Persist entity `tags`, `team`, and `dimension` directly on `player::Player` (and `mob::MobEntity`) so `selector.goose` can read them natively instead of the command-layer `SelectorMetaStore`.
4. **`tests/run_tests.goose`**: Import and run `test_area11_commands::run_all()` in the master test runner so command regressions are caught on every CI run.
5. **`src/command/cmd_player_meta.goose`**: Resolve target selectors (`@s`, `@p`, etc.) via `command::resolve_targets` in `/scoreboard players <get|set|add|remove|reset>` (live oracle showed `/scoreboard players get @s w8res` failed to resolve `@s` to `W8OracleBot`, returning `"Can't get value of score; none is set"` even after `/execute store` populated `g_pl9_store.scores`).
6. **`src/entity/player/vitals_damage.goose`**: Allow `apply_env_damage(..., allow_creative=true)` to damage spectators (`p.gamemode == 3`) when `bypasses_invulnerability` is true so `cmd_damage.goose` does not need a temporary gamemode swap.

---

## 4. Open Blockers / Live Oracle Parity Notes

- Live Java `26.3` `server.jar` wire-level difftest traces for `/execute` nested chains, `/damage` packet ordering (`DamageEvent` + `SetHealth` + death broadcast), and `Commands` Brigadier tree wire encoding remain open until ICR #1 and ICR #2 are wired into `src/protocol/java/*`.
- `/execute store <result|success> block|bossbar|entity|storage` (non-score store targets) and `/execute if|unless biome|loaded|predicate|data|items` are deferred to follow-up WPs once those subsystems expose query APIs.
