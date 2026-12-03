---
wp: W8-ICR-DISCONNECT-01
branch: wp/w8-icr-disconnect-01
base_commit: be2cd46
status: completed
owned_paths:
  - src/protocol/java/poll.goose
  - src/protocol/java/transport_vitals.goose
  - src/protocol/java_packets/entity_spawn.goose
  - docs/work/W8-ICR-DISCONNECT-01.md
---

# WP W8-ICR-DISCONNECT-01: Java Disconnect Cleanup & Pooled `PlayerInfoUpdate` Skin Migration

## 1. Changes Made

1. **`src/protocol/java/poll.goose` (`ICR-W7-02-A` & `ICR-W7-07-02`)**:
   - Imported `protocol.java.play_actions_containers`.
   - In `disconnect_java_conn(...)`, called `close_open_barrel_for_conn(s, c, w);` followed by `c.open_window_id = 0;` right after closing the socket/state so disconnecting while viewing a `minecraft:barrel` toggles `open=false` when no other Java player is viewing it.
   - In `disconnect_java_conn(...)`, called `player::release_skin_slot(pmgr, pidx);` after persisting playerdata and marking `pmgr.players[c.player_idx].online = false` to recycle the player's `PlayerSkinData` slot into `Manager.skin_free`.

2. **`src/protocol/java/transport_vitals.goose` (`ICR-W7-07-02`)**:
   - In `kick_player(...)`, called `player::release_skin_slot(pmgr, c.player_idx);` right after marking `pmgr.players[c.player_idx].online = false` so kicked Java players also recycle their pooled `PlayerSkinData` slot.

3. **`src/protocol/java_packets/entity_spawn.goose` (`ICR-W7-07-01`)**:
   - Removed direct reads of legacy inline `p.skin_tex_val` and `p.skin_tex_sig` (lines 32-38).
   - Added `encode_player_info_add_with_skin(out, p, tex_val, tex_sig)` and `encode_player_info_add_pooled(out, pmgr, pidx)` reading from pooled `pmgr.skins[skin_slot]` guarded by `player::has_skin_slot(pmgr, pidx)`.
   - Kept `encode_player_info_add(out, p)` as a zero-legacy-field compatibility shim delegating to `encode_player_info_add_with_skin(out, p, "", "")` so unowned callers continue compiling cleanly (0 remaining accesses to `p.skin_tex_val`/`p.skin_tex_sig` across `src/protocol/`).

## 2. Verification Results

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2182` edges, `0` violations, `0` cycles) |
| Check Server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Run Tests | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Build Binary | `goose build -o livingworld.exe livingworld.goose` | **PASS** (`livingworld.exe`, `6420992` bytes; not committed) |

## 3. Remaining Interface Change Requests (Unowned Paths)

1. **ICR-W8-DISC-01 (Bedrock Disconnect Skin Slot Recycling — remainder of `ICR-W7-07-02`)**:
   - Unowned files: `src/protocol/bedrock/poll.goose`, `src/protocol/bedrock/session.goose`.
   - Call `player::release_skin_slot(pmgr, pidx)` on Bedrock player disconnect/kick to complete `Manager.skin_free` recycling for Bedrock sessions.
2. **ICR-W8-DISC-02 (Switch `encode_player_info_add` Callers to Pooled Encoder)**:
   - Unowned files: `src/protocol/java/handshake.goose` (lines 94, 104, 112), `src/protocol/crossplay/players.goose` (lines 73, 95), and optionally `tests/test_area12_ws7_hud_border.goose` (line 542).
   - Switch call sites to `java_packets::encode_player_info_add_pooled(out, pmgr, pidx)` (or `encode_player_info_add_with_skin`) so pooled `Manager.skins[skin_slot]` textures are serialized into `ClientboundPlayerInfoUpdatePacket`.
