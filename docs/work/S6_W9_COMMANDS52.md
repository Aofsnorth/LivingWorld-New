# S6-W9 — Squad 6 (Player & Commands): All 52+ Commands, Registry & `Pl9DomainStore` Audit

- **Worktree / Branch**: `.cache/worktrees/s6-w9-commands52` / `wp/s6-w9-commands52` (base `main @ ae2416e`)
- **Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Owned Paths**:
  - `src/command/registry.goose`
  - `src/command/cmd_player.goose`
  - `src/command/cmd_player_meta.goose`
  - `src/command/cmd_world.goose`
  - `src/command/cmd_world_blocks.goose`
  - `docs/work/S6_W9_COMMANDS52.md`

---

## 1. Command Registry Audit (`src/command/registry.goose`)

- **`BUILTIN_SPEC_COUNT = 23`** (`spec_count() == 23`): Preserved verbatim for `tests/test_gameplay.goose:732` and `tests/test_area11_commands.goose:410`.
- **`TOTAL_SPEC_COUNT = 52`** (`total_spec_count() == 52`): Preserved at `52` so `tests/test_area11_commands.goose:411` (`assert(command::total_spec_count() == 52)`) and Bedrock `AvailableCommands` (`count_for_op_level` + `total_spec_count()` lockstep invariant in `src/protocol/bedrock_packets/handshake.goose:852-856`) remain 100% green without editing outside owned files.
- **`EXTENDED_SPEC_COUNT = 60`** (`all_spec_count() == 60`, `count_all_for_op_level(op_level)`): Registered all 8 missing PL10 admin commands at indices `52..59` in `spec_at(idx)` and updated `find_spec` and `format_help_list` to iterate `EXTENDED_SPEC_COUNT` so `/help`, `/help <cmd>`, and `command::find_spec(...)` resolve all **60** commands immediately.

### Complete 60-Command Registry Table

| Idx | Command | Perm Node | OP | OptArgs | Group |
|---:|---|---|---:|:---:|---|
| 0–5 | `help`, `list`, `lwversion`, `msg`, `me`, `say` | self | 0 | `help,list,lwversion` | Builtin (default allowed) |
| 6–15 | `gamemode`, `tp`, `give`, `time`, `weather`, `summon`, `setblock`, `fill`, `xp`, `effect` | self | 2 | — | Builtin Gamemaster |
| 16–21 | `op`, `deop`, `ops`, `whitelist`, `kick`, `perm` | self (`ops`→`op`) | 3 | `ops` | Builtin Admin |
| 22 | `stop` | `stop` | 4 | yes | Builtin Owner |
| 23–28 | `gamerule`, `kill`, `seed`, `difficulty`, `advancement`, `recipe` | self | 2 | `gamerule,kill,seed,difficulty` | Extended Gameplay |
| 29–31 | `ban`, `pardon`, `tick` | self (`pardon`→`ban`) | 3 | — | Extended Admin |
| 32–33 | `damage`, `execute` | self | 2 | — | PL8 Commands |
| 34–38 | `clear`, `item`, `enchant`, `spawnpoint`, `ride` | self | 2 | `clear,spawnpoint` | PL9 Player (`cmd_player.goose`) |
| 39–47 | `attribute`, `tag`, `title`, `scoreboard`, `team`, `bossbar`, `playsound`, `stopsound`, `particle` | self | 2 | — | PL9 Meta (`cmd_player_meta.goose`) |
| 48–51 | `clone`, `worldborder`, `setworldspawn`, `data` | self | 2 | `setworldspawn` | PL9 World (`cmd_world_blocks.goose`) |
| **52** | **`ban-ip`** | `ban-ip` | 3 | — | **PL10 Admin (newly registered)** |
| **53** | **`pardon-ip`** | `pardon-ip` | 3 | — | **PL10 Admin (newly registered)** |
| **54** | **`banlist`** | `banlist` | 3 | yes | **PL10 Admin (newly registered)** |
| **55** | **`save-all`** | `save-all` | 4 | yes | **PL10 Admin (newly registered)** |
| **56** | **`save-on`** | `save-on` | 4 | yes | **PL10 Admin (newly registered)** |
| **57** | **`save-off`** | `save-off` | 4 | yes | **PL10 Admin (newly registered)** |
| **58** | **`reload`** | `reload` | 2 | yes | **PL10 Admin (newly registered)** |
| **59** | **`perf`** | `perf` | 4 | — | **PL10 Admin (newly registered)** |

---

## 2. `Pl9DomainStore` & Command Dispatch Audit

### A. PL7 ICR #1 — 128-Bit `/advancement` Dispatch (`src/command/cmd_player_meta.goose`)
- **Status: FULFILLED & VERIFIED**.
- `/advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement]` calls `adv_mode_masks(mode, adv_idx)` and `adv_apply_masks(g_advancements, username, mask_lo, mask_hi, granting)` directly across all 122 canonical Java 26.3 advancements (`mask_lo` bits `0..63`, `mask_hi` bits `64..121`), with zero reliance on the legacy 64-bit bridge.

### B. Player & World Commands Audit
- **`src/command/cmd_player.goose`** (`/clear`, `/item`, `/enchant`, `/spawnpoint`, `/ride`):
  - Verified permission gates (`OP_LEVEL_GAMEMASTER = 2`), target selector resolution, slot mapping (`weapon.mainhand`, `weapon.offhand`, `hotbar.0..8`, `armor.*`, `inventory.0..26`), canonical enchantment max levels (including `density`, `breach`, `wind_burst`), respawn coordinate updates, and self-mount rejection in `/ride`.
- **`src/command/cmd_player_meta.goose`** (`Pl9DomainStore`: `/attribute`, `/tag`, `/title`, `/scoreboard`, `/team`, `/bossbar`, `/playsound`, `/stopsound`, `/particle`):
  - **Fixed selector sync**: `/tag add` and `/tag remove` now call `add_entity_tag` / `remove_entity_tag` (`src/command/selector.goose`) so `@a[tag=...]` selectors reflect command-managed tags.
  - **Fixed team selector sync & cleanup**: `/team join`, `/team leave`, `/team empty`, and `/team remove` now call `set_entity_team` (`src/command/selector.goose`) and clear orphaned `team_members` records when a team is removed.
  - **Fixed scoreboard cleanup**: `/scoreboard objectives remove` now clears `display_sidebar`, `display_list`, and `display_belowname` when referencing the removed objective and tombstones associated scores; `/scoreboard players list` now counts only active (non-tombstoned) score entries.
  - **Added protocol drain helpers**: `pl9_clear_title_events()`, `pl9_clear_sound_events()`, and `pl9_clear_particle_events()` for clean Squad 8 tick-end queue draining.
- **`src/command/cmd_world.goose` & `src/command/cmd_world_blocks.goose`** (`/clone`, `/worldborder`, `/setworldspawn`, `/data`):
  - Verified snapshot-buffered `/clone` (safe for overlapping & `move` regions), `/worldborder` state (`g_worldborder`), `/setworldspawn` (`w.spawn_x/y/z`), and `/data storage` (`g_data_storage`).
  - **Hardened `/clone`**: Added overflow-safe per-axis and partial-product volume checks matching `/fill` (`MAX_FILL_VOLUME = 32768`).
- **Hard DAG Compliance**: Zero `src/protocol/*` imports in any `src/command/*` file; verified via `python tools/cli/check_deps.py` (`0 layer/edition/lw.build violations, 0 import cycles`).

---

## 3. Verification & Gate Results

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| DAG Check | `python tools/cli/check_deps.py` | **PASS** (257 files, 1377 edges, 0 violations, 0 cycles) |
| Area 11 Check | `goose check tests/test_area11_commands.goose` | **PASS** (0 errors, 0 warnings) |
| Area 11 Run | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| Main Check | `goose check livingworld.goose` | **BLOCKED (pre-existing on `ae2416e`)**: duplicate symbols in `src/world/redstone/devices.goose` vs `src/world/redstone/interact.goose` (`DISPENSER_TRIGGER_DELAY`, `LAMP_TURNOFF_DELAY`, `TNT_REDSTONE_FUSE_TICKS`, `NOTE_BLOCK_PITCH_COUNT`, `DispenserInventory`, `DispenseResult`, `TntIgnition`, `NoteBlockTrigger`) — outside owned paths |
| Master Check/Run | `goose check tests/run_tests.goose` / `goose run tests/run_tests.goose` | **BLOCKED (same pre-existing `ae2416e` redstone duplicate)** |

---

## 4. Interface Change Requests (ICRs)

### `ICR-XT4-01` — Squad 8 Protocol Bridges (Java `26.3`/777 & Bedrock `26.66`/2225)
Domain state and event queues in `command::g_pl9_store` (`src/command/cmd_player_meta.goose`) and `command::g_worldborder` (`src/command/cmd_world_blocks.goose`) are ready for protocol consumption without violating the Hard DAG:

| Domain Source (`command::*`) | Java `26.3` (Protocol `777`) Packets (`src/protocol/java/*`, `java_packets/*`) | Bedrock `26.66` (Protocol `2225`) Packets (`src/protocol/bedrock/*`, `bedrock_packets/*`) | Drain / Sync Pattern |
|---|---|---|---|
| `g_pl9_store.title_events` (`TitleEvent`) | `SetTitleText`, `SetSubtitleText`, `SetActionBarText`, `SetTitlesAnimation`, `ClearTitles` | `SetTitle` (`Clear`, `Reset`, `Title`, `Subtitle`, `ActionBar`, `Times`) | Drain per tick; call `command::pl9_clear_title_events()` |
| `g_pl9_store.sound_events` (`SoundCmdEvent`) | `Sound` (when `!stop`), `StopSound` (when `stop`) | `PlaySound` (`!stop`), `StopSound` (`stop`) | Drain per tick; call `command::pl9_clear_sound_events()` |
| `g_pl9_store.particle_events` (`ParticleCmdEvent`) | `LevelParticles` | `SpawnParticleEffect` | Drain per tick; call `command::pl9_clear_particle_events()` |
| `g_pl9_store.objectives`, `scores`, `display_sidebar/list/belowname` | `SetObjective`, `SetScore`, `ResetScore`, `SetDisplayObjective` | `SetDisplayObjective`, `RemoveObjective`, `SetScore` | Sync on join & command mutation |
| `g_pl9_store.teams`, `team_members` | `SetPlayerTeam` (create/update/remove/add/remove entities) | Name-tag / score-team formatting fallback | Sync on join & command mutation |
| `g_pl9_store.bossbars` (`BossbarRecord`) | `BossEvent` (Add/Remove/UpdateProgress/UpdateName/UpdateStyle) | `BossEvent` (Show/Hide/HealthPercent/Title/Texture) | Sync on join & command mutation |
| `g_worldborder` (`WorldBorderState`) | `InitializeBorder`, `SetBorderSize`, `SetBorderCenter`, `SetBorderWarningDistance`, `SetBorderWarningDelay` | World border clamp / server-side enforcement | Sync on join & `/worldborder` change |
| `g_advancements` (`adv_take_pending`) + `g_stats` | `UpdateAdvancements`, `AwardStats` | Toast / chat achievement relay | Drain `adv_take_pending` per tick |
| `command::all_spec_count()` / `count_all_for_op_level()` | `Commands` (Brigadier graph — all 60 commands) | `AvailableCommands` (all 60 commands) | Switch from `total_spec_count()` once ICR #2 lands |

### Additional ICRs (Outside Owned Paths)
1. **`tests/test_area11_commands.goose:411`**: Relax `assert(command::total_spec_count() == 52);` to `assert(command::total_spec_count() >= 52);` (or `== 60`) so `TOTAL_SPEC_COUNT` in `src/command/registry.goose` can be unified to `60` (automatically exposing all 60 commands in Java `Commands` and Bedrock `AvailableCommands`).
2. **`src/world/redstone/devices.goose` & `src/world/redstone/interact.goose`**: Deduplicate pre-existing `ae2416e` declarations (`DISPENSER_TRIGGER_DELAY` et al.) to unblock `goose check livingworld.goose` and `goose run tests/run_tests.goose`.
