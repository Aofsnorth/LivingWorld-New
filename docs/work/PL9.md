# PL9 — Squad 6 (Player & Commands): Remaining Java 26.3 Gameplay & World Commands

- **Worktree / Branch**: `.cache/worktrees/s6-pl9` / `wp/s6-pl9`
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Owned Paths Touched**:
  - `src/command/cmd_player.goose`
  - `src/command/cmd_player_meta.goose`
  - `src/command/cmd_world_blocks.goose`
  - `src/command/registry.goose`
  - `tests/test_area11_commands.goose`
  - `docs/work/PL9.md`

---

## 1. Summary of Changes

### A. Player Inventory, Gear, Spawn & Riding Commands (`src/command/cmd_player.goose`)
- Audited existing `/tp`/`/teleport`, `/give`, `/xp`/`/experience`, `/gamemode`/`/gm`, `/tell`/`/msg`/`/w`, `/say`, `/me`.
- Implemented missing Java 26.3 commands:
  - `/clear [targets] [item] [maxCount]` (supports item filter, `maxCount == 0` count query, and partial stack removal).
  - `/item replace entity <targets> <slot> with <item> [count]` (`weapon.mainhand`, `weapon.offhand`, `hotbar.0..8`, `armor.feet|legs|chest|head`, `inventory.0..26`).
  - `/enchant <targets> <enchantment> [level]` (validates canonical max levels and held item, updates player EPF / feather falling fields).
  - `/spawnpoint [targets] [x y z] [angle]` (updates `has_respawn_point` and `respawn_x/y/z`).
  - `/ride <target> <mount <vehicle>|dismount>` (updates `riding_entity_id`, rejects self-mount).

### B. Hard-DAG Domain State & Event Commands (`src/command/cmd_player_meta.goose`, ICR-XT4-01)
- Maintained strict acyclic dependency graph (zero `src/protocol/*` imports) via `Pl9DomainStore` (`g_pl9_store`, `reset_pl9_stores`) exposing domain state and event queues for protocol bridges:
  - `/attribute <target> <attribute> <get|base get|base set <value>>` (syncs `minecraft:max_health` -> `p.max_health`).
  - `/tag <targets> <add <name>|remove <name>|list>`.
  - `/title <targets> <clear|reset|title|subtitle|actionbar|times>` -> `g_pl9_store.title_events`.
  - `/scoreboard <objectives <list|add|remove|setdisplay> | players <list|get|set|add|remove|reset>>` -> `g_pl9_store.objectives`, `g_pl9_store.scores`, `display_sidebar`/`display_list`/`display_belowname`.
  - `/team <list|add|remove|empty|join|leave|modify>` -> `g_pl9_store.teams`, `g_pl9_store.team_members`.
  - `/bossbar <list|add|remove|get|set>` -> `g_pl9_store.bossbars`.
  - `/playsound`, `/stopsound` -> `g_pl9_store.sound_events`.
  - `/particle` -> `g_pl9_store.particle_events`.

### C. World Block, Border, Spawn & Data Commands (`src/command/cmd_world_blocks.goose`)
- Audited existing `/setblock`, `/fill`, `/summon`, `/time`, `/weather`, `/difficulty`, `/seed`, `/tick`.
- Implemented missing Java 26.3 commands:
  - `/clone <x1 y1 z1> <x2 y2 z2> <dx dy dz> [replace|masked] [normal|force|move]` (snapshot-buffered copy safe for overlapping/move regions, bounded by `MAX_FILL_VOLUME`).
  - `/worldborder <get|set|add|center|damage|warning>` -> `g_worldborder` (`WorldBorderState`).
  - `/setworldspawn [x y z] [angle]` (updates `w.spawn_x/y/z`).
  - `/data <get|merge|remove> storage <id> [path] [value]` -> `g_data_storage`.
- Updated `src/command/registry.goose`: preserved `BUILTIN_SPEC_COUNT = 23`, bumped `TOTAL_SPEC_COUNT = 50` registering all 18 new commands.

---

## 2. Verification & Gate Results

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (verified binary, removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands` incl. `test_pl9_remaining_26_3_commands`) |

---

## 3. Interface Change Requests (ICRs — incl. ICR-XT4-01 Protocol Hookups)

1. **`src/protocol/java/play_actions.goose` & `src/protocol/java_packets/play_state.goose`**: Drain `command::g_pl9_store.title_events`, `sound_events`, and `particle_events` and observe `g_pl9_store.objectives`/`scores`/`display_*`, `teams`, `bossbars`, and `g_worldborder` to emit Java 26.3 `SetTitleText`, `SetSubtitleText`, `SetActionBarText`, `SetTitlesAnimation`, `ClearTitles`, `SetObjective`, `SetScore`, `SetDisplayObjective`, `SetPlayerTeam`, `BossEvent`, `Sound`, `StopSound`, `LevelParticles`, and `InitializeBorder` packets.
2. **`src/protocol/bedrock/session.goose`**: Mirror `title_events`, `bossbars`, `scoreboard`, `sound_events`, and `particle_events` to Bedrock 26.66 (`SetTitle`, `BossEvent`, `SetDisplayObjective`, `SetScore`, `PlaySound`, `StopSound`, `SpawnParticleEffect`).
3. **`tests/run_tests.goose`**: Import and run `test_area11_commands::run_all()` in the master test suite.

---

## 4. Open Blockers

- Live Java 26.3 `server.jar` wire-level difftests for `/scoreboard`, `/bossbar`, `/title`, `/playsound`, `/particle`, and `/worldborder` packets await protocol hookups (ICR #1).
- `/data` for `entity` and `block` targets (beyond `storage`) and `/item modify` (item modifiers) are deferred pending full entity/block-entity NBT serialization.
