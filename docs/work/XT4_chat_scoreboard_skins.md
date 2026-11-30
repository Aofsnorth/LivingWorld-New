# Work Package XT4 — Cross-Edition Commands, Chat, Scoreboard, Bossbar & SkinBridge (`S8-10`)

- **Branch**: `wp/s8-xt4-chat-skins` (worktree `.cache/worktrees/s8-xt4-chat-skins`)
- **Targets**: Minecraft: Java Edition `26.3` (Protocol `777`) <-> Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Schema Sources**: Official `.cache/mc-26.3/generated/reports/packets.json` (Java 777) & `.cache/bedrock-protocol-docs-1.26.66/json/*` (`BossEventPacketPayload.json`, `BossBarColor.json`, `BossBarOverlay.json`, `BossEventUpdateType.json`, `SetDisplayObjectivePacketPayload.json`, `RemoveObjectivePacketPayload.json`, `SetScorePacketPayload.json`, `ChangeFakePlayerScore.json`, `RemoveScore.json`, `ScorePacketEntryAction.json`)

---

## 1. Wire-Level Crossplay Difftest Evidence (Red -> Green)

| Subsystem | Schema / Wire Verification | Before (Red) | After (Green) |
|---|---|---|---|
| **Chat & Formatting** | Java named colors (`black`..`white`) <-> Bedrock UTF-8 `§0`..`§f` (`\xC2\xA7...`), `strip_section_codes`, `broadcast_colored_system_message`, `broadcast_actionbar` (Java ID `89` / Bedrock `SetTitle` `4`), `broadcast_title` (Java IDs `117`/`116`/`114` / Bedrock `SetTitle` `5`/`2`/`3`), case-insensitive `send_private_message` (`TextType=6` System on Bedrock) | Missing helpers & broadcasters; `send_private_message` case-sensitive & `TextType=0` | **PASS** (`test_area14_crossplay` + live TCP wire assertions in `test_crossplay` on port `27905`) |
| **Scoreboard** | Slot mapping (`0<->"list"`, `1<->"sidebar"`, `2<->"belowname"`), Java `set_objective` (`108`), `set_display_objective` (`100`), `set_score` (`112`), `reset_score` (`80`) <-> Bedrock 2225 `SetDisplayObjective` (`0x6B`), `RemoveObjective` (`0x6A`), `SetScore` (`0x6C`, `ChangeFakePlayer=3` & `Remove=0`) | Completely missing | **PASS** (wire-level encoders + live cross-edition broadcast verified) |
| **Bossbar** | Java `boss_event` (`9`) <-> Bedrock 2225 `BossEventPacket` (`0x4A`/74) exact 7-field Cereal ordinal layout; critical color shift **Java `White(6)` -> Bedrock `WHITE(7)`** (skipping Bedrock `REBECCA_PURPLE(6)`) and reverse `7->6`, `6->5`; health clamped `[0.0, 1.0]` | Completely missing | **PASS** (color shift + Java/Bedrock wire framing + live 3-event sequence verified) |
| **SkinBridge** | Official legacy `64x32 -> 64x64` UV upgrade (Right Leg `4,20` -> Left Leg `20,52`, Right Arm `44,20` -> Left Arm `36,52`, bottom overlay alpha `0`), max dim guard (`<= 1024`), bounded FIFO `SkinCache` (`MAX_CACHE_ENTRIES = 256`), MineSkin v1 (`data.texture`) + v2 (`skin.texture.data`) JSON fallback, `bedrock_skin_arm_size` (`slim`/`wide`), `normalize_java_skin_for_bedrock` | Legacy `64x32` smeared `y - 32` into overlays; unbounded cache; no `>1024` dim guard; v1-only JSON | **PASS** (`test_area14_crossplay` + `test_crossplay`) |

---

## 2. Summary of Code Changes (Owned Paths Only)

1. **`src/protocol/crossplay/chat_commands.goose`**:
   - Added named Protocol 777 & Protocol 2225 constants (zero magic numbers).
   - Added bidirectional Java color <-> Bedrock `§`-code formatting translators (`java_color_to_bedrock_code`, `bedrock_code_to_java_color`, `strip_section_codes`).
   - Added `broadcast_colored_system_message`, `broadcast_actionbar`, `broadcast_title`; upgraded `broadcast_system_message` and `send_private_message` to Bedrock `BEDROCK_TEXT_SYSTEM (6)` and case-insensitive `find_online_player_ci`.
   - Added complete Scoreboard wire codecs & cross-edition broadcasters (`java_slot_to_bedrock_slot`, `bedrock_slot_to_java_slot`, `encode_java_set_objective`, `encode_java_set_display_objective`, `encode_java_set_score`, `encode_java_reset_score`, `encode_bedrock_set_display_objective`, `encode_bedrock_remove_objective`, `encode_bedrock_set_score_fake_player`, `encode_bedrock_remove_score`, `broadcast_scoreboard_objective`, `broadcast_scoreboard_remove`, `broadcast_scoreboard_score`, `broadcast_scoreboard_reset_score`).
   - Added complete Bossbar wire codecs & cross-edition broadcasters (`java_boss_color_to_bedrock`, `bedrock_boss_color_to_java`, `encode_java_boss_add`, `encode_java_boss_remove`, `encode_java_boss_update_health`, `encode_java_boss_update_title`, `encode_java_boss_update_style`, `encode_bedrock_boss_event`, `broadcast_bossbar_add`, `broadcast_bossbar_update_health`, `broadcast_bossbar_remove`).
2. **`src/protocol/skinbridge.goose`**:
   - Fixed legacy `64x32 -> 64x64` UV upgrade so Left Leg / Left Arm copy from Right Leg / Right Arm and bottom-half overlays stay transparent.
   - Added `MAX_SKIN_DIM = 1024` validation and bounded FIFO eviction (`MAX_CACHE_ENTRIES = 256`) on `SkinCache`.
   - Added MineSkin v2 (`skin.texture.data.{value,signature}`) JSON fallback in `parse_mineskin_texture_json`, plus `bedrock_skin_arm_size` and `normalize_java_skin_for_bedrock`.
3. **`tests/test_area14_crossplay.goose`**:
   - Added wire-level unit & difftest coverage for legacy `64x32` SkinBridge UV upgrade, `>1024` dim guard, MineSkin v2 JSON, color/section-code translation, Scoreboard Java 777 & Bedrock 2225 codecs, and Bossbar color mapping + codecs.
4. **`tests/test_crossplay.goose`**:
   - Added live TCP cross-edition `test_xt4_crossplay_chat_scoreboard_bossbar_wire` (port `27905`) verifying framed delivery of colored system chat, case-insensitive whisper, actionbar, title/subtitle, scoreboard create/display/score/reset/remove, and bossbar add/update/remove.

---

## 3. Mandatory 5-Gate Verification Results

All 5 gates executed in `.cache/worktrees/s8-xt4-chat-skins` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_XT4\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS (exit 0)**
2. `goose check livingworld.goose` — **PASS (exit 0)**
3. `goose check tests/run_tests.goose` — **PASS (exit 0)**
4. `goose run tests/run_tests.goose` (+ standalone `tests/test_area14_crossplay.goose`) — **PASS (exit 0, ALL TESTS PASSED)**
5. `goose build -o livingworld.exe livingworld.goose` — **PASS (exit 0, binary removed before commit)**

---

## 4. Interface Change Requests & Open Blockers

- **ICR-XT4-01 (Squad 6 / `src/command/*` & `src/server/server_loop.goose`)**: Wire `/scoreboard`, `/bossbar`, `/title`, and Raid bossbar ticks (`src/entity/raid.goose::boss_bar_progress`) to call `crossplay::broadcast_scoreboard_*`, `crossplay::broadcast_bossbar_*`, `crossplay::broadcast_title`, and `crossplay::broadcast_actionbar` so runtime command/raid state automatically broadcasts to both Java 26.3 and Bedrock 26.66 clients.
- **ICR-XT4-02 (Squad 8 S8-5 / `src/protocol/bedrock_packets/entities.goose`)**: Expose a Bedrock XP attribute helper (`minecraft:player.level`, `minecraft:player.experience`) so `crossplay::sync_player_xp` can sync XP changes to Bedrock peers as well as Java.
- **Open Blockers**: None within owned paths.
