# VP-PL07 — Command Dispatch, `/execute`, `/return`, and `/damage` Vanilla Java 26.3 Parity Audit

- **Work Package**: `VP-PL07` (Agent PL07)
- **Authoritative Oracle Sources**:
  - `.cache/mc-26.3/generated/reports/commands.json` (`execute`, `return`, `damage` Brigadier trees & permission levels)
  - `.cache/mc-26.3/generated/data/minecraft/damage_type/*.json` (51 canonical damage types, IDs `0..50`, `scaling`, `exhaustion`)
  - `.cache/mc-26.3/generated/data/minecraft/tags/damage_type/{bypasses_armor,bypasses_invulnerability,bypasses_resistance,is_fire,no_knockback}.json`

---

## 1. Verified Parity Baseline (Confirmed Matching Vanilla Java 26.3)

- **Permission levels**: `/execute`, `/return`, and `/damage` all enforce `OP_LEVEL_GAMEMASTER` (level 2), matching `commands.json` (`"level": "gamemasters"`).
- **Damage type protocol IDs (`src/command/handlers/damage_types.goose:26-80`)**: All 51 damage types (`0: arrow` .. `42: sulfur_cube_hot` .. `50: wither_skull`) match alphabetical `data/minecraft/damage_type/*.json` order 1:1.
- **Damage type tags (`src/command/handlers/damage_types.goose:86-123`)**: `#minecraft:bypasses_armor` (19 types), `#minecraft:bypasses_invulnerability` / `#minecraft:bypasses_resistance` (2 types: `out_of_world`, `generic_kill`), and `#minecraft:is_fire` (8 types, including `sulfur_cube_hot`) match Vanilla 26.3 1:1.
- **`/damage` return value**: Returns `arg_i32 = 1` on applied damage and `ok = false` (`"Unable to apply damage"`) on failure/invulnerability/amount `<= 0` for players.

---

## 2. Discrepancies Found & Fixes Applied

### A. `/damage` Difficulty Scaling & `#minecraft:no_knockback`
1. **Missing difficulty scaling (`src/command/handlers/damage_types.goose:126-149`, `src/command/handlers/damage.goose:102-119, 265-356`)**:
   - *Finding*: `dispatch_damage` and `dispatch_damage_with_mobs` ignored `w.difficulty` and never scaled damage for Vanilla `scaling: "always"` (`bad_respawn_point`, `explosion`, `player_explosion`, `sonic_boom`) or `scaling: "when_caused_by_living_non_player"` (all other 47 types when caused by a non-player mob via `by`/`from`).
   - *Fix*: Added `damage_type_scales_always`, `damage_type_scales_with_difficulty`, and `scale_damage_for_difficulty` (Peaceful `0.0`, Easy `min(amt*0.5+1, amt)`, Normal `amt`, Hard `amt*1.5`) in `damage_types.goose`, and wired `w.difficulty` + `caused_by_living_non_player` (resolved from `from` if present, else `by`) into `apply_damage_to_player` in `damage.goose`.
2. **Unconditional mob knockback (`src/command/handlers/damage_types.goose:152-184`, `src/command/handlers/damage.goose:204-213`)**:
   - *Finding*: `apply_damage_to_mob` applied `0.4` horizontal knockback for every damage type whenever a source position existed, ignoring `#minecraft:no_knockback`.
   - *Fix*: Added `damage_type_no_knockback` (all 30 Vanilla 26.3 types) and gated mob knockback on `has_src_pos && !damage_type_no_knockback(parsed.dtype)`.

### B. `/execute` & `/return` Brigadier Semantics
3. **Trailing arguments accepted by `/return` (`src/command/engine/dispatch_execute.goose:55-88`)**:
   - *Finding*: `/return fail <extra>` and `/return <value> <extra>` ignored trailing tokens instead of failing per Brigadier (`commands.json` has no child nodes under `return fail` or `return <value>`).
   - *Fix*: Enforced `cur_nargs == 1` for both `return fail` and `return <value>`.
4. **Non-executable `/execute` chains succeeded without `run` (`src/command/engine/dispatch_execute.goose:127-130, 505-529`)**:
   - *Finding*: Chains ending in non-conditional modifiers (e.g., `/execute as @s`, `/execute positioned 0 64 0`) returned `ok = true, "Test passed, count: 1"` instead of failing as incomplete; in Vanilla 26.3 `commands.json`, only `if`/`unless` nodes are `"executable": true`.
   - *Fix*: Tracked `last_was_cond` and rejected `!has_run && !last_was_cond` as an incomplete `/execute` command.
5. **Terminal `if entity` count (`src/command/engine/dispatch_exec_cond.goose:612-637`, `src/command/engine/dispatch_execute.goose:517`)**:
   - *Finding*: Terminal `/execute if entity <targets>` returned context count (`1`) rather than the number of matched entities (players + mobs).
   - *Fix*: Summed matched player + mob counts into `terminal_count` for non-negated `if entity` and propagated it to `passed_count` (`res.arg_i32` and `store result`).
6. **`if|unless items` missing & `if|unless slots` 5-token Vanilla syntax (`src/command/engine/dispatch_exec_cond.goose:154-170, 742-802`)**:
   - *Finding*: `commands.json` defines `if|unless items entity <targets> <slots> <item_predicate>` (6 tokens) and `if|unless slots entity <targets> <slots>` (5 tokens, no item predicate). Only a 6-token `slots` form existed.
   - *Fix*: Added `if|unless items entity <targets> <slots> <item_predicate>` and updated `if|unless slots` to accept Vanilla 5-token syntax (defaulting to `"*"` when followed by end-of-command or another `/execute` keyword) while keeping backward compatibility for optional `<item_predicate>` used by existing unit tests.
7. **Missing `/execute positioned over <heightmap>` (`src/command/engine/dispatch_exec_cond.goose:172-194`, `src/command/engine/dispatch_execute.goose:267-278`)**:
   - *Finding*: `commands.json` includes `positioned over <heightmap>`, which previously failed.
   - *Fix*: Implemented `eval_heightmap_y` (`world_surface`, `motion_blocking`, `motion_blocking_no_leaves`, `ocean_floor`) and wired `positioned over <heightmap>`.
8. **Missing `/execute store <result|success> bossbar <id> <value|max>` (`src/command/engine/dispatch_exec_cond.goose:120-152`, `src/command/engine/dispatch_execute.goose:449-497`)**:
   - *Finding*: `execute store` only supported `score`, omitting `bossbar <id> <value|max>`.
   - *Fix*: Extended `ExecuteContext` and added `apply_execute_store` to update either scoreboard entries or `g_pl9_store.bossbars` (`value`/`max_val` + `boss_rev++`) across all store sites.
9. **Mob selector support in `/execute at`, `positioned as`, `rotated as`, `facing entity` (`src/command/engine/dispatch_execute.goose:186-399`)**:
   - *Finding*: When `has_mobs == true`, only `if entity` resolved mobs; `at`, `positioned as`, `rotated as`, and `facing entity` only queried `pmgr`.
   - *Fix*: Added `resolve_mob_targets_at_dim` resolution alongside player targets in those four subcommands.
10. **Redundant re-parse in `dispatch_with_mobs` (`src/command/engine/dispatch.goose:89-125`)**:
    - *Finding*: Fallback called `dispatch(...)`, re-trimming, re-tokenizing, and re-checking `return`/`execute`.
    - *Fix*: Routed directly to `dispatch_inner(...)` and formatted the unknown-command error on miss.

---

## 3. Remaining Out-of-Scope Gaps (Documented for Follow-Up)

- `/execute on <relation>` (`attacker`, `controller`, `leasher`, `origin`, `owner`, `passengers`, `target`, `vehicle`), `/execute summon <entity>`, `/execute if|unless {data, function, predicate, stopwatch}`, and `/execute store ... {block, entity, storage}` require broader entity-relation/NBT/function/storage infrastructure outside VP-PL07's 5 owned files.
- `src/protocol/java_packets/commands*.goose` wire Brigadier graph sync (outside owned paths) should be checked to ensure `positioned over`, `if items`, and `store bossbar` are advertised on the wire.

---

## 4. Verification Status & Needs

- **Ran**:
  - `python tools/cli/check_deps.py` — **PASS** (`439 .goose files`, `0 violations`, `0 cycles`).
  - `goose format --check` on all 5 owned `.goose` files — **PASS**.
  - `goose check livingworld.goose` — blocked by an unrelated duplicate symbol in a non-owned file (`src/entity/player/types.goose:96: global name already declared: player::MAX_FROZEN_TICKS`).
- **Deferred (per mission rules — no `goose build`, `goose run`, or `server.jar`)**:
  - Once `src/entity/player/types.goose:96` is resolved, run `goose check livingworld.goose`, `goose run tests/test_area11_commands.goose`, and `goose run tests/test_vanilla_parity.goose`.
  - Add unit tests in `tests/test_area11_commands.goose` covering: `/damage` difficulty scaling (`explosion` on Peaceful/Easy/Normal/Hard, `mob_attack by <mob>`), `#minecraft:no_knockback` on mobs, `/return 42 extra` rejection, incomplete `/execute as @s` rejection, `/execute if items`, 5-token `/execute if slots`, `/execute positioned over world_surface`, and `/execute store result bossbar`.
