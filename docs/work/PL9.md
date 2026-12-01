# PL9 — Squad 6 (Player & Commands): Remaining Java 26.3 Gameplay & World Commands

- **Worktree / Branch**: `.cache/worktrees/s6-w9` / `wp/s6-w9` (base `main @ b72317f`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Owned Paths Audited / Touched**:
  - `src/command/cmd_player.goose`
  - `src/command/cmd_player_meta.goose`
  - `src/command/cmd_world.goose`
  - `src/command/cmd_world_blocks.goose`
  - `src/command/registry.goose`
  - `docs/work/PL9.md`

---

## 1. Summary of Changes & Official Java 26.3 Audit (`server-26.3.jar` + `commands.json`)

### A. Official Java 26.3 Command Coverage & Op-Level Audit
Audited `src/command/registry.goose`, `src/command/cmd_player.goose`, `src/command/cmd_player_meta.goose`, `src/command/cmd_world.goose`, and `src/command/cmd_world_blocks.goose` directly against `.cache/mc-26.3/generated/reports/commands.json` and `javap -c` bytecode inspection of `net.minecraft.server.commands.*` in `.cache/mc-26.3/versions/26.3/server-26.3.jar`:

- **Registry Coverage**:
  - Official Java `26.3` `commands.json` exposes **94** root command nodes (**89** canonical commands + **5** redirect aliases: `tell`→`msg`, `w`→`msg`, `tp`→`teleport`, `xp`→`experience`, `tm`→`teammsg`).
  - `src/command/registry.goose` registers **60** `CommandSpec` entries (`BUILTIN_SPEC_COUNT = 23`, `TOTAL_SPEC_COUNT = 52`, `EXTENDED_SPEC_COUNT = 60`): **57** canonical Java `26.3` commands (plus parser aliases `gm`, `teleport`, `experience`, `tell`, `w`, `perms`, `permission`) and **3** LivingWorld custom commands (`lwversion`, `ops`, `perm`).
  - **32** canonical Java `26.3` commands remain unimplemented (tracked as future scope): `compute`, `datapack`, `debug`, `defaultgamemode`, `dialog`, `fetchprofile`, `fillbiome`, `forceload`, `function`, `jfr`, `locate`, `loot`, `place`, `posteffect`, `publish`, `random`, `return`, `rotate`, `schedule`, `setidletimeout`, `spectate`, `spreadplayers`, `stopwatch`, `swing`, `teammsg` (`tm`), `tellraw`, `test`, `transfer`, `trigger`, `unpublish`, `version`, `waypoint`.
- **Op-Level Parity (`net.minecraft.commands.Commands.LEVEL_*` / `Permissions.COMMANDS_*`)**:
  - **56 / 57** covered Java `26.3` commands match official `server-26.3.jar` op levels identically across both `src/command/registry.goose` and their dispatch handlers:
    - OP `0` (`LEVEL_ALL` / no requirement): `help`, `list`, `msg`, `me`.
    - OP `2` (`LEVEL_GAMEMASTERS`): `gamemode` (`Permissions.COMMANDS_GAMEMASTER`), `tp`/`teleport`, `give`, `time`, `weather`, `summon`, `setblock`, `fill`, `xp`/`experience`, `effect`, `gamerule`, `kill`, `seed` (dedicated server), `difficulty`, `advancement`, `recipe`, `damage`, `execute`, `clear`, `item`, `enchant`, `spawnpoint`, `ride`, `attribute`, `tag`, `title`, `scoreboard`, `team`, `bossbar`, `playsound`, `stopsound`, `particle`, `clone`, `worldborder`, `setworldspawn`, `data`, `reload`.
    - OP `3` (`LEVEL_ADMINS`): `op`, `deop`, `whitelist`, `kick`, `ban`, `pardon`, `tick`, `ban-ip`, `pardon-ip`, `banlist`.
    - OP `4` (`LEVEL_OWNERS`): `stop`, `save-all`, `save-on`, `save-off`, `perf`.
  - **1 Op-Level Discrepancy Found**: Official Java `26.3` `SayCommand.class` requires `Commands.LEVEL_GAMEMASTERS` (OP `2`), whereas LivingWorld currently sets `/say` to `op_level: 0, default_allowed: true` in `src/command/registry.goose:64`, `src/command/cmd_admin.goose:761`, and `tests/test_area11_commands.goose:353`. Logged below as ICR #5 so all three files can be updated atomically.
- **Enchantment Parity (`data/minecraft/enchantment/*.json` in `server-26.3.jar`)**:
  - Verified all **43** canonical Java `26.3` enchantments (including `lunge`, `density`, `breach`, `wind_burst`) are present in `src/command/cmd_player.goose:enchant_max_level`.
- **Java `26.3` Syntax Notes**:
  - `TimeCommand` in Java `26.3` adds clock subcommands (`of`, `pause`, `resume`, `rate`) alongside `add`, `query`, `set`; `cmd_world.goose` currently implements `query`, `add`, `set` (logged as future parity gap).

### B. Closed Internal Squad 6 ICRs
- **PL7 ICR #1 — CLOSED & VERIFIED (`src/command/cmd_player_meta.goose`)**:
  - `/advancement` dispatch (`cmd_player_meta.goose:406,415`) calls `adv_mode_masks(mode, adv_idx)` and `adv_apply_masks(g_advancements, pmgr.players[pidx].username, mask_lo, mask_hi, granting)` directly for full 128-bit mask support across all 122 advancements (`mask_lo` bits `0..63`, `mask_hi` bits `64..121`), with zero calls to the legacy 64-bit `adv_mode_mask`/`adv_apply_mask` bridge.
- **PL10 ICR #2 — CLOSED & VERIFIED (`src/command/registry.goose`)**:
  - Verified all 8 PL10 admin commands are registered in `spec_at` at indices `52..59` with exact Java `26.3` op levels: `ban-ip` (3), `pardon-ip` (3), `banlist` (3, `optional_args: true`), `save-all` (4, `optional_args: true`), `save-on` (4, `optional_args: true`), `save-off` (4, `optional_args: true`), `reload` (2, `optional_args: true`), and `perf` (4).
  - Preserved `BUILTIN_SPEC_COUNT = 23` (`spec_count() == 23` for `tests/test_gameplay.goose:732` and `tests/test_area11_commands.goose:468`) and `TOTAL_SPEC_COUNT = 52` (`tests/test_area11_commands.goose:469` & Bedrock `AvailableCommands` lockstep), while exposing all 60 commands via `EXTENDED_SPEC_COUNT = 60`, `all_spec_count()`, `count_all_for_op_level()`, `find_spec()`, and `format_help_list()`.

### C. Command Implementation Summary (Exclusive Files)
- **`src/command/cmd_player.goose`**: `/gamemode`, `/tp`/`/teleport`, `/give`, `/xp`/`/experience`, `/clear`, `/item replace entity`, `/enchant` (all 43 Java 26.3 enchantments), `/spawnpoint`, `/ride`.
- **`src/command/cmd_player_meta.goose`**: `/effect`, `/kill`, `/advancement` (128-bit direct), `/recipe`, plus Hard-DAG `Pl9DomainStore` (`g_pl9_store`, `reset_pl9_stores`, `pl9_clear_{title,sound,particle}_events`) for `/attribute`, `/tag` (synced with `selector.goose`), `/title`, `/scoreboard`, `/team` (synced with `selector.goose`), `/bossbar`, `/playsound`, `/stopsound`, `/particle`.
- **`src/command/cmd_world.goose` & `src/command/cmd_world_blocks.goose`**: `/time`, `/weather`, `/gamerule`, `/seed`, `/difficulty`, `/summon`, `/setblock`, `/fill`, `/tick`, `/clone` (overflow-safe volume check + snapshot buffer), `/worldborder` (`g_worldborder`), `/setworldspawn`, `/data storage` (`g_data_storage`).

---

## 2. Verification & Gate Results (`b72317f`, `GOOSE_HOME=.cache/tmp/S6_w9_goose`)

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (`built livingworld.exe`, removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| DAG | `python tools/cli/check_deps.py` | **PASS** (257 files, 1394 edges, 0 violations, 0 cycles) |

---

## 3. Remaining Interface Change Requests (ICRs — Outside W9 Exclusive Files)

1. **`src/protocol/java/play_actions.goose` & `src/protocol/java_packets/play_state.goose` (ICR-XT4-01)**: Drain `command::g_pl9_store.title_events`, `sound_events`, and `particle_events` (via `pl9_clear_*_events`) and observe `objectives`/`scores`/`display_*`, `teams`, `bossbars`, and `g_worldborder` to emit Java `26.3` packets (`SetTitleText`, `SetSubtitleText`, `SetActionBarText`, `SetTitlesAnimation`, `ClearTitles`, `SetObjective`, `SetScore`, `SetDisplayObjective`, `SetPlayerTeam`, `BossEvent`, `Sound`, `StopSound`, `LevelParticles`, `InitializeBorder`), and switch `CB_PLAY_COMMANDS` from `total_spec_count()` (`52`) to `all_spec_count()` (`60`).
2. **`src/protocol/bedrock/session.goose` & `src/protocol/bedrock_packets/handshake.goose` (ICR-XT4-01)**: Mirror `title_events`, `bossbars`, `scoreboard`, `sound_events`, and `particle_events` to Bedrock `26.66`, and switch `AvailableCommands` to `all_spec_count()` / `count_all_for_op_level()`.
3. **`tests/test_area11_commands.goose:469`**: Relax `assert(command::total_spec_count() == 52);` to `>= 52` (or `== 60`) so `TOTAL_SPEC_COUNT` can be unified to `60`.
4. **`tests/run_tests.goose`**: Import and run `test_area11_commands::run_all()` in the master test suite.
5. **`src/command/cmd_admin.goose:761` + `tests/test_area11_commands.goose:353` + `src/command/registry.goose:64`**: Align `/say` op level from `0` (`default_allowed: true`) to official Java `26.3` `LEVEL_GAMEMASTERS` (`2`, `default_allowed: false`).

---

## 4. Open Blockers

- Live Java `26.3` `server.jar` wire-level difftests for `/scoreboard`, `/bossbar`, `/title`, `/playsound`, `/particle`, and `/worldborder` packets await protocol hookups (ICR #1).
- `/data` for `entity` and `block` targets (beyond `storage`), `/item modify`, Java `26.3` `/time <of|pause|resume|rate>` clock subcommands, and the 32 unimplemented Java `26.3` commands listed in Section 1A remain deferred.
