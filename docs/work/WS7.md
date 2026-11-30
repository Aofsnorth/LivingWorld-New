# Squad 7 — WS7 Audit & Parity Report: World Border, Scoreboard, Bossbar, Titles, Tab List & HUD Sync

- **Branch**: `wp/ws7-hud-score`
- **Oracle Targets**:
  - **Java Edition `26.3`** (Protocol `777`, Data Version `5023`) — verified directly against `.cache/mc-26.3/generated/reports/packets.json` and `javap -c` on `.cache/mc-26.3/versions/26.3/server-26.3.jar`.
  - **Bedrock Edition `26.66`** (`1.26.66`, Protocol `2225`) — verified directly against `.cache/bedrock-protocol-docs-1.26.66/json/*.json`.
- **Owned Deliverables Created**:
  - `tests/test_area12_ws7_hud_border.goose` — deterministic parity & oracle wire-codec test suite covering all 5 WS7 subsystems.
  - `docs/work/WS7.md` — this audit, oracle diff inventory, and line-level Interface Change Requests (ICRs) for non-owned paths.
- **Boundary Compliance**: Zero edits outside Squad 7 owned paths (`tests/test_area12_ws7_hud_border.goose` and `docs/work/WS7.md` only).

---

## 1. Executive Parity Matrix & Oracle Diff Summary

| Subsystem | Java `26.3` (`777`) Current Status | Bedrock `26.66` (`2225`) Current Status | Verified Passing Cases | Open Oracle Diffs |
| :--- | :--- | :--- | :--- | :--- |
| **World Border** | Missing (0/6 packets, no domain state, no `/worldborder`, no join sync) | No native wire packet (requires server-side clamp/damage + actionbar warning) | Oracle reference math & `InitializeBorder` (`44`) / `SetBorderLerpSize` (`91`) wire round-trips in `test_area12_ws7_hud_border.goose` | **9** (6 Java packets, `WorldBorder` state/tick/damage, `/worldborder` command, join sync) |
| **Scoreboard** | Missing (0/5 packets, no domain state, no `/scoreboard` or `/team`) | Missing (0/4 packets: `0x6A`, `0x6B`, `0x6C`, `0x70`) | Oracle reference Java (`80, 100, 108, 111, 112`) & Bedrock (`106, 107, 108, 112`) wire round-trips in `test_area12_ws7_hud_border.goose` | **11** (5 Java packets, 4 Bedrock packets, `Scoreboard`/Team domain state, `/scoreboard` & `/team` commands) |
| **Bossbar** | Missing `CB_PLAY_BOSS_EVENT` (`9`) & `/bossbar`; `raid::boss_bar_progress` + Dragon/Wither HP exist | Missing `PK_BOSS_EVENT` (`0x4A` / `74`) | Raid `boss_bar_progress` (`0.0..1.0`), Dragon/Wither HP ratios, Java `0x09` & Bedrock `0x4A` oracle wire round-trips, `WHITE` (`6 -> 7`) remap | **4** (Java `0x09`, Bedrock `0x4A` with `WHITE` color remap, BossBar manager/lifecycle, `/bossbar` command) |
| **Titles** | Missing all 5 title packets (`14, 89, 114, 116, 117`) & `/title` command | **Implemented**: `PK_SET_TITLE` (`0x58` / `88`) `encode_set_title` wired for cooldown HUD | Bedrock `encode_set_title` across all 6 action types (`0..5`), cooldown PUA actionbar (`test_area13_sounds_hud.goose`), Java `14, 89, 114, 116, 117` oracle wire round-trips | **7** (5 Java title packets, `/title` command, Bedrock JSON `TitleTextObject` `6..8` constants) |
| **Tab List & HUD Sync** | **Partial**: `PlayerInfoUpdate` (`71`) & `PlayerInfoRemove` (`70`) implemented; missing `TabList` (`125`), partial update encoders, live gamemode broadcast, real RTT | **Partial**: `PlayerList` (`0x3F` / `63`) Add/Remove implemented; missing `SetHud` (`308` / `0x134`) | Java `encode_player_info_add` (`0x9D` mask) & `remove` (`70`), Bedrock `encode_player_list_add`/`remove` (`0x3F`), Java `TabList` (`125`) & Bedrock `SetHud` (`308`) oracle round-trips | **5** (Java `TabList` `125`, partial `PlayerInfoUpdate` encoders, `/gamemode` tab-list broadcast, real ping latency, Bedrock `SetHud` `308`) |

---

## 2. Detailed Audit Findings & Critical Protocol Gotchas

### 2.1 World Border (Java `26.3` / Protocol `777`)
- **Verified against**: `net.minecraft.world.level.border.WorldBorder$Settings` and `Clientbound*Border*Packet` in `server-26.3.jar`.
- **Exact Defaults (`WorldBorder$Settings.DEFAULT`)**:
  - `centerX = 0.0`, `centerZ = 0.0` (clamped to `[-29_999_984.0, 29_999_984.0]`)
  - `size = 59_999_968.0`, `absoluteMaxSize = 29_999_984`, `minSize = 1.0`
  - `damagePerBlock = 0.2`, `safeZone = 5.0` (damage buffer)
  - `warningBlocks = 5`, **`warningTime = 300` ticks** (15 s * 20 tps in `26.3`; note this is ticks, not seconds)
  - `lerpTime = 0` (VarLong ms), `lerpTarget = 0.0`
- **Packet IDs & Wire Layouts**:
  - `CB_PLAY_INITIALIZE_BORDER = 44 (0x2C)`: `centerX(f64be) + centerZ(f64be) + oldSize(f64be) + newSize(f64be) + lerpTime(VarLong) + absMaxSize(VarInt) + warningBlocks(VarInt) + warningTime(VarInt)`.
  - `CB_PLAY_SET_BORDER_CENTER = 90 (0x5A)`: `centerX(f64be) + centerZ(f64be)`.
  - `CB_PLAY_SET_BORDER_LERP_SIZE = 91 (0x5B)`: `oldSize(f64be) + newSize(f64be) + lerpTime(VarLong)`.
  - `CB_PLAY_SET_BORDER_SIZE = 92 (0x5C)`: `size(f64be)`.
  - `CB_PLAY_SET_BORDER_WARNING_DELAY = 93 (0x5D)`: `warningDelay(VarInt)`.
  - `CB_PLAY_SET_BORDER_WARNING_DISTANCE = 94 (0x5E)`: `warningBlocks(VarInt)`.
- **Current Gap**: Zero border structs, tick lerp/damage logic, packets, or `/worldborder` command exist in `src/`.

### 2.2 Scoreboard (Java `26.3` & Bedrock `26.66`)
- **Java `26.3` Packet IDs & Critical `26.3` Layout Changes**:
  - `CB_PLAY_RESET_SCORE = 80 (0x50)`: `owner(String) + nullable objectiveName(bool + String)`.
  - `CB_PLAY_SET_DISPLAY_OBJECTIVE = 100 (0x64)`: `slot(VarInt 0..18) + objectiveName(String; "" clears)`. Slots: `0=list`, `1=sidebar`, `2=below_name`, `3..18=team_black..team_white`.
  - `CB_PLAY_SET_OBJECTIVE = 108 (0x6C)`: `objectiveName(String) + method(i8: 0=ADD, 1=REMOVE, 2=CHANGE)` + (for `0|2`): `displayName(NBT Component) + renderType(VarInt: 0=INTEGER, 1=HEARTS) + optional NumberFormat` (`NumberFormatTypes`: `0=blank`, `1=styled`, `2=fixed`).
  - `CB_PLAY_SET_SCORE = 112 (0x70)`: `owner(String) + objectiveName(String) + score(VarInt) + optional display(NBT) + optional NumberFormat`.
  - `CB_PLAY_SET_PLAYER_TEAM = 111 (0x6F)`: `name(String) + method(i8: 0=ADD, 1=REMOVE, 2=CHANGE, 3=JOIN, 4=LEAVE)`.
    - **CRITICAL `26.3` WIRE ORDER (`ClientboundSetPlayerTeamPacket$Parameters.STREAM_CODEC`)**: `displayName(NBT) -> playerPrefix(NBT) -> playerSuffix(NBT) -> nameTagVisibility(VarInt) -> collisionRule(VarInt) -> optional TeamColor(bool + VarInt) -> options(u8: 0x01=friendlyFire, 0x02=seeFriendlyInvisibles)`. (`options` is now **last**, and `color` is `Optional<TeamColor>`!)
- **Bedrock `26.66` (`2225`) Packet IDs & Cereal Variants**:
  - `PK_REMOVE_OBJECTIVE = 0x6A (106)`: `objectiveName(String)`.
  - `PK_SET_DISPLAY_OBJECTIVE = 0x6B (107)`: `displaySlotName("list"|"sidebar"|"belowname") + objectiveName + objectiveDisplayName + criteriaName("dummy") + sortOrder(ZigZag32: 0=Ascending, 1=Descending)`.
  - `PK_SET_SCORE = 0x6C (108)`: `Score Info` array of Protocol `2225` Cereal discriminated variants (`VarUInt32` control: `0=RemoveScore`, `1=ChangePlayerScore`, `2=ChangeEntityScore`, `3=ChangeFakePlayerScore`).
  - `PK_SET_SCOREBOARD_IDENTITY = 0x70 (112)`: `type(u8: 0=Update, 1=Remove) + entries(ScoreboardId ZigZag64 + optional PlayerUniqueId ZigZag64)`.

### 2.3 Bossbar (Java `0x09` & Bedrock `0x4A` Parity)
- **Existing Code**: `src/entity/raid.goose:206` (`boss_bar_progress`), `src/entity/boss/dragon.goose`, `src/entity/boss/wither.goose` compute health/progress, but no wire sync or `/bossbar` command exists.
- **Java `26.3` `CB_PLAY_BOSS_EVENT = 9 (0x09)`**: `uuid(16B) + operation(VarInt: 0=ADD, 1=REMOVE, 2=UPDATE_PROGRESS, 3=UPDATE_NAME, 4=UPDATE_STYLE, 5=UPDATE_PROPERTIES)`. Flags byte: `0x01=darkenScreen | 0x02=playMusic | 0x04=createWorldFog`.
- **Bedrock `26.66` `PK_BOSS_EVENT = 0x4A (74)`**: `TargetActorID(ZigZag64) + EventType(VarUInt32: 0=Add..8=Query) + Name + FilteredName + HealthPercent(f32le) + Color(VarUInt32) + Overlay(VarUInt32)`.
- **CRITICAL CROSSPLAY COLOR GOTCHA**:
  - Java `BossBarColor`: `0=PINK, 1=BLUE, 2=RED, 3=GREEN, 4=YELLOW, 5=PURPLE, 6=WHITE`.
  - Bedrock `26.66` `BossBarColor.json`: `0=PINK, 1=BLUE, 2=RED, 3=GREEN, 4=YELLOW, 5=PURPLE, 6=REBECCA_PURPLE, 7=WHITE`.
  - **Fix required**: Crossplay encoder MUST map Java `6 (WHITE)` -> Bedrock `7 (WHITE)` (never pass `6` raw or Bedrock renders Rebecca Purple).

### 2.4 Titles (Java `26.3` & Bedrock `0x58`)
- **Existing Bedrock**: `src/protocol/bedrock_packets/entities_world.goose:60-78` (`encode_set_title`) matches `SetTitlePacketPayload.json` 100% (`TITLE_CLEAR=0..TITLE_SET_DURATIONS=5`). Missing `TITLE_TITLE_TEXT_OBJECT=6`, `TITLE_SUBTITLE_TEXT_OBJECT=7`, `TITLE_ACTIONBAR_TEXT_OBJECT=8` constants in `src/protocol/bedrock_packets/constants.goose:136-141`.
- **Missing Java `26.3` Packets**:
  - `CB_PLAY_CLEAR_TITLES = 14 (0x0E)`: `resetTimes(bool)`.
  - `CB_PLAY_SET_ACTION_BAR_TEXT = 89 (0x59)`: `text(NBT Component)`.
  - `CB_PLAY_SET_SUBTITLE_TEXT = 114 (0x72)`: `text(NBT Component)`.
  - `CB_PLAY_SET_TITLE_TEXT = 116 (0x74)`: `text(NBT Component)`.
  - `CB_PLAY_SET_TITLES_ANIMATION = 117 (0x75)`: **`fadeIn(i32be) + stay(i32be) + fadeOut(i32be)`** (3x 4-byte big-endian `i32`, NOT VarInt; verified via `javap -c`).

### 2.5 Tab List & HUD State Sync
- **Verified Passing**:
  - `src/protocol/java_packets/entities.goose:13-43`: `encode_player_info_add` (`CB_PLAY_PLAYER_INFO_ADD=71`, mask `0x9D`) & `encode_player_info_remove` (`CB_PLAY_PLAYER_INFO_REM=70`) match `ClientboundPlayerInfoUpdatePacket$Action` and `ClientboundPlayerInfoRemovePacket`.
  - `src/protocol/bedrock_packets/entities_spawn.goose:117-217`: `encode_player_list_add_skin` / `encode_player_list_remove` (`PK_PLAYER_LIST=0x3F`) match `PlayerListPacketPayload.json`.
- **Oracle Diffs Found**:
  1. `src/protocol/java_packets/entities.goose:34`: hardcodes latency `20` ms instead of player RTT (`p.ping_ms`).
  2. `src/protocol/java/play_actions.goose:97-103`: `/gamemode` sends `GameEvent(3, ngm)` + `PlayerAbilities` to the target, but never broadcasts `PlayerInfoUpdate` (`0x04 UPDATE_GAME_MODE`) to online Java clients.
  3. `src/protocol/java_packets/constants.goose`: missing `CB_PLAY_TAB_LIST = 125 (0x7D)` (`header(NBT) + footer(NBT)`).
  4. `src/protocol/bedrock_packets/constants.goose`: missing `PK_SET_HUD = 308 (0x134)` (`HudElement[0..12] + HudVisibility[0=Hide, 1=Reset]`).

---

## 3. Line-Level Interface Change Requests (ICRs — Outside Squad 7 Owned Paths)

| ICR ID | Target File & Line | Owner Squad | Exact Change Requested |
| :--- | :--- | :--- | :--- |
| **ICR-WS7-01** | `src/world/world/types.goose:47-88` & `tick.goose:85-145` | World / Core | Add `WorldBorderState` (center, size, lerp_target, lerp_time_ms, abs_max_size=29999984, warning_blocks=5, warning_time=300, damage_per_block=0.2, safe_zone=5.0) to `World` and advance lerp by `50 ms` per tick in `tick_budgeted`. |
| **ICR-WS7-02** | `src/world/scoreboard.goose` (new) & `src/world/bossbar.goose` (new) | World / Entity | Add edition-agnostic `Scoreboard` (objectives, 19 display slots, scores, teams with 26.3 parameters) and `BossBarStore` (UUID, title, progress `0.0..1.0`, color `0..6`, overlay `0..4`, flags `0x01|0x02|0x04`, viewer set). |
| **ICR-WS7-03** | `src/protocol/java_packets/constants.goose:75-136` | Squad 8 (Java Protocol) | Add all 17 missing Protocol `777` packet IDs: `CB_PLAY_BOSS_EVENT=9`, `CB_PLAY_CLEAR_TITLES=14`, `CB_PLAY_INITIALIZE_BORDER=44`, `CB_PLAY_RESET_SCORE=80`, `CB_PLAY_SET_ACTION_BAR_TEXT=89`, `CB_PLAY_SET_BORDER_CENTER=90`, `CB_PLAY_SET_BORDER_LERP_SIZE=91`, `CB_PLAY_SET_BORDER_SIZE=92`, `CB_PLAY_SET_BORDER_WARNING_DELAY=93`, `CB_PLAY_SET_BORDER_WARNING_DISTANCE=94`, `CB_PLAY_SET_DISPLAY_OBJECTIVE=100`, `CB_PLAY_SET_OBJECTIVE=108`, `CB_PLAY_SET_PLAYER_TEAM=111`, `CB_PLAY_SET_SCORE=112`, `CB_PLAY_SET_SUBTITLE_TEXT=114`, `CB_PLAY_SET_TITLE_TEXT=116`, `CB_PLAY_SET_TITLES_ANIMATION=117`, `CB_PLAY_TAB_LIST=125`. |
| **ICR-WS7-04** | `src/protocol/java_packets/hud_border.goose` (new) | Squad 8 (Java Protocol) | Implement wire encoders for all 17 packets above using exact `26.3` layouts verified in `tests/test_area12_ws7_hud_border.goose` (`SetTitlesAnimation` = 3x `i32be`; `SetPlayerTeam$Parameters` with `options` last and `Optional<TeamColor>`). |
| **ICR-WS7-05** | `src/protocol/java_packets/entities.goose:13-37` | Squad 8 (Java Protocol) | Replace hardcoded `20` ms latency at line 34 with `p.latency_ms`; add `encode_player_info_update_gamemode` (`0x04`), `encode_player_info_update_latency` (`0x10`), and `encode_player_info_update_listed` (`0x08`). |
| **ICR-WS7-06** | `src/protocol/java/handshake.goose:55-90` & `play_actions.goose:97-103` | Squad 8 (Java Protocol) | Send `InitializeBorder` (`44`), active scoreboard objectives/teams/scores, active bossbars, and `TabList` (`125`) in `send_initial_play`; broadcast `PlayerInfoUpdate(0x04)` on `/gamemode` change at `play_actions.goose:102`. |
| **ICR-WS7-07** | `src/protocol/bedrock_packets/constants.goose:80-142` & `hud_scoreboard.goose` (new) | Squad 8 (Bedrock Protocol) | Add `PK_BOSS_EVENT=0x4A`, `PK_REMOVE_OBJECTIVE=0x6A`, `PK_SET_DISPLAY_OBJECTIVE=0x6B`, `PK_SET_SCORE=0x6C`, `PK_SET_SCOREBOARD_IDENTITY=0x70`, `PK_SET_HUD=308`, and `TITLE_*_TEXT_OBJECT=6..8`; implement Protocol `2225` Cereal encoders with `WHITE` (`6->7`) bossbar color remap. |
| **ICR-WS7-08** | `src/command/registry.goose:17-155` & `dispatch.goose:30-36` | Commands | Register and dispatch `/worldborder`, `/scoreboard`, `/team`, `/bossbar`, and `/title` (`op_level=2`), plus Brigadier nodes in `src/protocol/java_packets/play_state.goose:304-615`. |

---

## 4. Verification Gate Results

All 7 Goose gate commands were executed in `D:\LivingWorld-New\.cache\worktrees\WS7` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\WS7\goose_home`:
- `goose format --check src tests tools livingworld.goose` — **PASS** (0 diffs)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/test_area12_ws7_hud_border.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area12_ws7_hud_border.goose` — **PASS** (`[PASS] test_area12_ws7_hud_border`)
- `goose build -o .cache/tmp/WS7/livingworld.exe livingworld.goose` — **PASS** (verified binary produced in scratch dir)
