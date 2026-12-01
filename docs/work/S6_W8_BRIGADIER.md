# S6-W8 — Squad 6 (Player & Commands): Brigadier Parser, Target Selectors, `/execute` & `/damage` Audit & Hardening

- **Worktree / Branch**: `.cache/worktrees/s6-w8-brigadier` / `wp/s6-w8-brigadier` (base `main @ ae2416e`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Owned Paths Touched**:
  - `src/command/parser.goose`
  - `src/command/selector.goose`
  - `src/command/dispatch.goose`
  - `src/command/cmd_damage.goose`
  - `docs/work/S6_W8_BRIGADIER.md`
  - (`src/command/command.goose` audited; no changes required)

---

## 1. Audit Summary (Java 26.3 Brigadier Spec & Command Routing)

### A. Brigadier Tokenizer & Typed Parsers (`src/command/parser.goose`)
- Verified `"..."` / `'...'` quoted tokenization with `\"`, `\'`, `\\` escapes and `[...]` / `{...}` bracket/brace grouping.
- Verified `parse_bool` (strict lowercase `"true"` / `"false"`), inclusive bounded numeric parsers (`parse_i32_bounded`, `parse_i64_bounded`, `parse_f32_bounded`, `parse_f64_bounded`), `ResourceLocation` (`[namespace:]path`, default `minecraft`, rejects uppercase / double colons / empty path), local `^left ^up ^forwards` coordinates (`LocalCoordinates.getPosition` basis math + mixed `^`/`~`/absolute rejection), `BlockPredicate`, `ItemPredicate`, and `SnbtKind` (`depth <= 32`).
- **Gaps Found & Fixed**:
  1. `tokenize_args` silently dropped explicit empty quoted arguments (`""` / `''`), e.g. `/title Steve title ""`. Added `has_token` tracking so empty quoted tokens are preserved.
  2. `classify_snbt_scalar` did not enforce Java SNBT integer widths (`Byte` `[-128, 127]`, `Short` `[-32768, 32767]`, `Int` `[-2147483648, 2147483647]`) before falling back to `SnbtKind.String`. Added exact range checks.
  3. `parse_snbt_value` did not validate element types inside typed arrays (`[B;...]`, `[I;...]`, `[L;...]`), allowing e.g. `[I;"bad"]`. Added `snbt_array_element_valid` enforcing `Byte`/`Bool` for `[B;]`, `Int` for `[I;]`, and `Long` for `[L;]`.
  4. `parse_item_predicate` only checked `tok[tok.len - 1] == ']'` for component lists `[...]`. Added quote/bracket/brace balance scanning to reject malformed predicates such as `minecraft:diamond_sword[a=[1,2]`.

### B. Target Selectors (`src/command/selector.goose`)
- Verified `@p`, `@a`, `@r`, `@s`, `@e`, and Java 26.3 `@n` (nearest single entity) across `x`, `y`, `z`, `dx`, `dy`, `dz`, `distance`, `limit`/`c`, `sort` (`nearest`, `furthest`, `random`, `arbitrary`), `type`, `gamemode`/`m`, `name`, `level`, `tag`, `team`, `x_rotation`, and `y_rotation` (including `±180°` yaw wrap-around).
- **Gaps Found & Fixed**:
  1. Multiple `tag=` clauses in one selector (e.g. `@a[tag=vip,tag=!banned]`) overwrote the single `SelectorFilter.tag` field. Preserved existing `has_tag`/`tag_neg`/`tag_empty`/`tag` fields and added up to 4 additional ANDed tag clauses (`extra_tag_*`) + shared `entity_matches_tags_and_team` helper.
  2. `limit` rejected valid vanilla values `> 64` instead of clamping output to `TargetList` capacity (`64`). Now accepts `limit >= 1` and clamps at `64`.
  3. `level` accepted negative bounds (e.g. `@a[level=-5]`). Now rejects negative `level` bounds per Java 26.3 `EntitySelectorOptions` (`ERROR_LEVEL_NEGATIVE`).

### C. `/execute` Iterative Engine & Command Routing (`src/command/dispatch.goose`, `src/command/command.goose`)
- Verified all PL8/PL9/PL10 commands are properly routed through `dispatch.goose` -> `dispatch_execute` + `dispatch_inner`:
  - `dispatch_admin` (`cmd_admin.goose`): `/help`, `/lwversion`, `/list [uuids]`, `/stop`, `/op`, `/deop`, `/ops`, `/kick`, `/ban`, `/pardon`, `/ban-ip`, `/pardon-ip`, `/banlist`, `/save-all`, `/save-on`, `/save-off`, `/reload`, `/perf`, `/msg`/`/tell`/`/w`, `/me`, `/perm`/`/perms`/`/permission`, `/whitelist`, `/say`.
  - `dispatch_world` (`cmd_world.goose` -> `cmd_world_blocks.goose`): `/time`, `/weather`, `/gamerule`, `/seed`, `/difficulty`, `/summon`, `/setblock`, `/fill`, `/tick`, `/clone`, `/worldborder`, `/setworldspawn`, `/data`.
  - `dispatch_player` (`cmd_player.goose` -> `cmd_player_meta.goose`): `/gamemode`/`/gm`, `/tp`/`/teleport`, `/give`, `/xp`/`/experience`, `/clear`, `/item`, `/enchant`, `/spawnpoint`, `/ride`, `/effect`, `/kill`, `/advancement`, `/recipe`, `/attribute`, `/tag`, `/title`, `/scoreboard`, `/team`, `/bossbar`, `/playsound`, `/stopsound`, `/particle`.
  - `dispatch_damage` / `dispatch_damage_with_mobs` (`cmd_damage.goose`): `/damage`.
- Verified `src/command/command.goose` re-exports all 14 command submodules with zero layer or cycle violations.
- **Gaps Found & Fixed**:
  1. Chained `/execute ... run execute ...` failed with `Unknown command: /execute`. Handled iteratively (zero recursion) in `dispatch_execute_impl` by advancing past the nested `execute` token.
  2. `/execute if|unless block` and `if|unless blocks` did not support local `^ ^ ^` coordinates. Added `parse_block_pos_ctx` with `anchor_eyes` (`+1.62`) support.
  3. `build_run_args` only formatted `^ ^ ^` as floored integers for `setblock`/`fill`; added `clone`, `spawnpoint`, and `setworldspawn`.
  4. `get_score` / `set_score` did not interoperate with PL9's `/scoreboard` store (`g_pl9_store.scores`). Imported `command.cmd_player_meta` (DAG-clean) and bridged reads/writes so `/scoreboard players set` is visible to `/execute if|store score`.
  5. Forking modifiers (`as`, `at`, `positioned as`, `rotated as`, `facing entity`) with 0 matched targets did not reset an active `store` score to `0`, and `store result` ignored `arg_i64` when `arg_i32 == 0` (e.g. `/time query gametime`). Both fixed.
  6. `dispatch_with_mobs` fell back to player-only `dispatch` for `/execute`, so `/execute ... run damage <mob>` could not target mobs. Routed `/execute` in `dispatch_with_mobs` through `dispatch_execute_impl(..., has_mobs=true, mobs, ...)`.

### D. `/damage` Command (`src/command/cmd_damage.goose`)
- Verified all 51 canonical Java 26.3 damage types, `#minecraft:bypasses_armor` (19 types), `#minecraft:bypasses_invulnerability` (`out_of_world`, `generic_kill`), and `#minecraft:is_fire` (8 types), plus `at <location>` and `by <entity> [from <cause>]`.
- **Gaps Found & Fixed**:
  1. `mob_matches_filter` ignored `tag` and `team` filters, causing `@e[tag=vip]` / `@e[team=red]` to match untagged/teamless mobs. Wired `entity_matches_tags_and_team` into `mob_matches_filter`.
  2. `resolve_single_entity_with_mobs` compared `@n` distances against `sender_pos` even when `x/y/z` were overridden in the selector, and rejected `@e[limit=1,sort=...]` when both a player and a mob matched. Now resolves the unified single winner across players and mobs using effective selector `(ox, oy, oz)` and `sort_mode`.
  3. `parse_damage_args` now applies `g_exec_override.anchor_eyes` (`+1.62`) when resolving `at ^ ^ ^` local coordinates under `/execute anchored eyes`.

---

## 2. Verification & Gate Results

All required checks ran in `.cache/worktrees/s6-w8-brigadier` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\s6-w8\goose_home`:

| Check | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (exit 0, 0 diffs) |
| Server check | `goose check livingworld.goose` | **PASS** (exit 0, 0 errors/warnings) |
| Test check | `goose check tests/run_tests.goose` | **PASS** (exit 0, 0 errors/warnings) |
| Master suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Area 11 commands | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| DAG / deps | `python tools/cli/check_deps.py` | **PASS** (256 files, 1369 edges, 0 violations/cycles) |
| S6-W8 edge-case harness | Ephemeral scratch test covering all 11 fixes (removed after run) | **PASS** (`[PASS] verify_s6_w8`) |

---

## 3. Squad 8 Protocol & Shared Interface Change Requests (ICRs)

1. **ICR-S8-COMMANDS (`src/protocol/java_packets/play_state.goose` — `encode_commands_for_level`)**:
   - Currently `encode_commands_for_level` emits `CB_PLAY_COMMANDS` using generic greedy `args` fallback for `/execute`, `/damage`, and PL9/PL10 commands.
   - Extend `jcmd_attach_spec_tree` to emit Java 26.3 Protocol `777` Brigadier argument parser nodes for:
     - `/damage`: `minecraft:entity` (`0x01` single) -> `brigadier:float` (min `0.0`) -> `minecraft:resource` (`minecraft:damage_type`) -> literal `at` (`minecraft:vec3`) | literal `by` (`minecraft:entity` `0x01`) [-> literal `from` (`minecraft:entity` `0x01`)].
     - `/execute`: modifier literals (`as`, `at`, `positioned`, `rotated`, `facing`, `align`, `anchored`, `in`, `if`, `unless`, `store`, `run`) with redirect (`0x08` flag) back to the `execute` literal node and `run` redirect to root node `0`.
     - Typed argument properties for `minecraft:block_predicate`, `minecraft:item_predicate`, `minecraft:resource_location`, `minecraft:nbt_compound_tag`, and `minecraft:swizzle` (`align`).
2. **ICR-S8-DAMAGE-WIRE (`src/protocol/crossplay/chat_commands.goose`, `src/protocol/java/play_actions.goose`, `src/server/server.goose`)**:
   - Route live command dispatch through `command::dispatch_with_mobs` (passing `mob::Store&`) so `/damage` and `/execute ... run damage` work on both players and mobs in live sessions.
   - On `CommandActionKind.DamageTarget`, emit Java 26.3 `CB_PLAY_DAMAGE_EVENT` (entity ID, canonical `damage_type` registry ID resolved from `res.extra_text`, source/direct entity IDs, optional source position `(res.fx, res.fy, res.fz)`), `CB_PLAY_HURT_ANIMATION`, and `CB_PLAY_SET_HEALTH` (or death broadcast on lethal damage), plus Bedrock 26.66 `EntityEvent` (`HURT_ANIMATION`) and `UpdateAttributes` health sync.
3. **ICR-S6-META (`src/command/cmd_player_meta.goose` & `src/entity/player/types.goose`)**:
   - Mirror `/tag` and `/team` mutations in `cmd_player_meta.goose` into `selector::add_entity_tag` / `remove_entity_tag` / `set_entity_team` (or move tags/team/dimension onto `player::Player` and `mob::MobEntity`) so `/tag` and `/team` immediately feed `@a[tag=...]` / `@a[team=...]` selectors.
4. **ICR-S6-TESTS (`tests/test_area11_commands.goose` & `tests/run_tests.goose`)**:
   - Add regression assertions for the S6-W8 edge cases (empty quoted token, SNBT typed-array element types & integer width bounds, unbalanced `ItemPredicate`, multi-tag selector, `limit > 64`, negative `level` rejection, nested `/execute ... run execute`, local `^` in `if block`, `/scoreboard` <-> `/execute` score interop, zero-target `store` reset, and mob-aware `/execute ... run damage`) and register `test_area11_commands::run_all()` in `tests/run_tests.goose`.
