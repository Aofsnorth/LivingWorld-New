# F1 Java 26.3 (Protocol 777) Play Packets Audit & Completion

- **Subagent**: S8-2 (`Squad 8: Protocol & Crossplay`)
- **Branch / Worktree**: `wp/s8-f1-java-play` (`.cache/worktrees/s8-f1-java-play` from `main` @ `836d04f`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Scratch / Ports**: `.cache/tmp/S8_F1_JAVA_PLAY`, ports `27100-27199` (LW `27101`, Vanilla oracle `27102`, RCON `27196`, unit loopback `27150-27151`)

---

## 1. Wire-Level Oracle Difftest Evidence (Before -> After)

Differential harness: `.cache/tmp/S8_F1_JAVA_PLAY/wire_play_difftest.py` comparing real Vanilla `26.3` (`.cache/mc-26.3/server.jar`, `level-type=minecraft:flat`, `seed=12345`) against LivingWorld Java `777` with whitelist restricted strictly to UUIDs, timestamps/game_time, keep-alive IDs, player names, and server brand.

- **Baseline trace SHA-256** (`difftest_baseline.json`): `78D2B4EA0B9273CA0645DC327A32A932684728C65042429CF90553A4086D6551`
- **Post-fix trace SHA-256** (`difftest_after.json`): `BAD5FA9399C9D88098573B9AEF3D3670393C4A5A3D3CC5CDD1799EF20113D6F5`

| Check / Play Protocol Area | Vanilla `26.3` Oracle | LW Baseline | LW After S8-2 | Status |
| :--- | :--- | :--- | :--- | :--- |
| `minecraft:player_info_update` (CB `71`) join bitmask | `0xFF` (all 8 actions) | `0x9D` (missing `InitChat`, `DisplayName`, `ListOrder`) | `0xFF` (0 trailing bytes) | **Closed (0 diffs)** |
| `minecraft:set_time` (CB `115`) World Clocks | `2` clocks (`0=overworld`, `1=the_end`) | `1` clock (`0=overworld` only) | `2` clocks (`0=overworld`, `1=the_end`) | **Closed (0 diffs)** |
| `minecraft:bundle_delimiter` (CB `0`) on respawn re-tracking | `1` bundle (`add_entity` + `set_entity_data` + attrs) | `0` bundles | `1` bundle (`add_entity` + `set_entity_data` + `set_equipment`) | **Closed (0 diffs)** |
| `minecraft:bundle_delimiter` (CB `0`) on initial player join | `1+` bundles (`add_entity` + `set_entity_data`) | `0` bundles | `0` bundles (in non-owned `handshake.goose`) | **ICR-1 (S8-1)** |
| Chunk batching (`CB 12` / `CB 46` / `CB 11` + `SB 11`) | `0` unbatched, `0` mismatched fin, paces via `SB 11` | `broadcast_chunk_update` unbatched; `SB 11` dropped | `broadcast_chunk_update` batched (`12->46->11`); `SB 11` decoded & clamped `[1..64]` | **Closed (0 diffs)** |
| `/gamemode` `player_info_update` (`0x04`) broadcast | Broadcasts `UpdateGameMode` (`0x04`) to viewers | Missing (only sent `game_event` + `abilities` to self) | Broadcasts `0x04` to all Play clients + syncs target player | **Closed (unit verified)** |
| `/time set` while `/tick freeze` active | Emits `rate = 0.0` | Emitted `rate = 1.0` (forgot `!w.tick_frozen`) | Emits `rate = 0.0` when `w.tick_frozen` | **Closed** |

---

## 2. Owned Files Modified

1. **`src/protocol/java_packets/entities.goose`**:
   - Added `CB_PLAY_BUNDLE_DELIMITER_ID = 0` and `encode_bundle_delimiter(out)`.
   - Added `encode_spawn_player_bundle(out, p)` and `encode_spawn_player_equip_bundle(out, p, main_hand)`.
   - Wrapped `encode_spawn_item_entity` and `encode_spawn_tnt` (`add_entity` + `set_entity_data`) in `bundle_delimiter` pairs.
   - Upgraded `encode_player_info_add` from `0x9D` to Vanilla `26.3` `0xFF` bitmask (`AddPlayer | InitChat | UpdateGameMode | UpdateListed | UpdateLatency | UpdateDisplayName | UpdateListOrder | UpdateHat`).
   - Added single-action encoders: `encode_player_info_gamemode` (`0x04`), `encode_player_info_listed` (`0x08`), `encode_player_info_latency` (`0x10`).
2. **`src/protocol/java_packets/play_state.goose`**:
   - Added `WORLD_CLOCK_OVERWORLD = 0`, `WORLD_CLOCK_THE_END = 1`, `encode_update_time_clocks`, and `encode_update_time_game_only` (`clock_count = 0`).
   - Updated `encode_update_time` to emit both Vanilla `26.3` world clocks (`clock_count = 2`).
3. **`src/protocol/java/chunks.goose`**:
   - Fixed `broadcast_chunk_update` to enclose `level_chunk_with_light` in `chunk_batch_start` (12) and `chunk_batch_finished(1)` (11).
   - Added bounded per-fd chunk batch pacing (`record_chunk_batch_received`, `desired_chunks_for_fd`, clamped `[1..64]`) integrated into `pump_chunk_queue`.
4. **`src/protocol/java/play_world.goose`**:
   - Added `SB 11` (`minecraft:chunk_batch_received`) decoder with NaN/range bounds validation driving `record_chunk_batch_received`.
   - Recognized `SB 13` (`minecraft:client_tick_end`) and `SB 44` (`minecraft:player_loaded`) in Play dispatch.
5. **`src/protocol/java/play_actions.goose`**:
   - Fixed `/gamemode` sync to track all online players (not just command sender), send `game_event(3)` + `player_abilities` to affected targets, and broadcast `player_info_update` (`0x04`) to all Play clients.
   - Fixed `/time` command `encode_update_time` to respect `!w.tick_frozen`.
   - Wrapped respawn remote-player re-tracking (`world_ents` and `rebcast`) in `encode_spawn_player_bundle` / `encode_spawn_player_equip_bundle`.
6. **`tests/test_area01_java_protocol.goose`**:
   - Added 5 deterministic wire-level tests: `test_java_26_3_bundle_delimiters_and_entity_spawns`, `test_java_26_3_player_info_update_masks`, `test_java_26_3_world_clocks_set_time`, `test_java_26_3_chunk_batching_and_received_ack`, and `test_java_26_3_gamemode_player_info_and_respawn_bundles`.

---

## 3. Interface Change Requests (Non-Owned Paths)

1. **ICR-1 (`src/protocol/java/handshake.goose` — owned by S8-1)**:
   - Replace raw `encode_spawn_player_entity` + `encode_player_metadata` pairs in `send_initial_play` (`join_bcast` and `existing_wire`) with `java_packets::encode_spawn_player_bundle(out, p)` to close the remaining join-time bundle delimiter diff (`vanilla=5, lw=0`).
   - Align `send_initial_play` wire order with Vanilla `26.3` (`login` -> `change_difficulty` -> `player_abilities` -> `set_held_slot` -> `update_recipes` -> `entity_event` -> `commands` -> `recipe_book_settings` -> `recipe_book_add` -> `player_position` -> `player_info_update` -> `set_time` -> `set_default_spawn_position` -> `game_event(13)` -> chunks).
2. **ICR-2 (`src/protocol/java_packets/constants.goose` — owned by S8-1)**:
   - Export protocol `777` constants: `CB_PLAY_BUNDLE_DELIMITER = 0`, `CB_PLAY_SET_HELD_SLOT = 107`, `SB_PLAY_CHUNK_BATCH_RECEIVED = 11`, `SB_PLAY_CLIENT_TICK_END = 13`, `SB_PLAY_PLAYER_LOADED = 44`.
3. **ICR-3 (`src/protocol/java/types.goose` & `src/protocol/java/poll.goose` — owned by S8-1)**:
   - Move `desired_chunks_per_batch: i32 = 9` from `chunks.goose`'s module-local `g_chunk_paces` table onto `JavaConn` and reset on disconnect.

---

## 4. Mandatory 5-Gate Verification

All 5 gates executed in `.cache/worktrees/s8-f1-java-play` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_F1_JAVA_PLAY\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS (exit 0)**
2. `goose check livingworld.goose` — **PASS (exit 0)**
3. `goose check tests/run_tests.goose` — **PASS (exit 0)**
4. `goose run tests/run_tests.goose` — **PASS (exit 0, all suites including `test_area01_java_protocol`)**
5. `goose build -o livingworld.exe livingworld.goose` — **PASS (exit 0; binary removed before commit)**
