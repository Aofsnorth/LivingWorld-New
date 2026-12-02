# W7-ICR-07 - Complete W6-MEM-01 Protocol Skin Pool Migration

- **Branch**: `wp/w7-icr-07` (base `main @ da7fa18`)
- **Slot / Ports**: slot 66 (`26600-26699`)
- **Owned Paths Modified**:
  - `src/protocol/java/handshake.goose`
  - `src/protocol/bedrock/handshake.goose`
  - `src/protocol/bedrock/play_commands.goose`
  - `src/protocol/bedrock/session_spawn.goose`
  - `src/protocol/crossplay/players.goose`
  - `docs/work/W7-ICR-07.md`
- **Untouched (per Orchestrator boundary)**: `src/entity/player/types.goose` (Orchestrator drops the 13 legacy inline skin/cape fields post-merge once ICR-01 below is resolved).

## 1. Migration Summary (All 5 Protocol Files)

All 5 protocol files have **0 remaining direct accesses** to legacy inline skin/cape fields on `Player` (verified by regex scan across all 13 legacy fields):

1. **`src/protocol/java/handshake.goose`**: Replaced inline writes of `skin_tex_val`, `skin_tex_sig`, `skin_rgba`, `skin_width`, `skin_height`, `cape_rgba`, `cape_width`, `cape_height`, and `skin_slim` with `player::set_skin_textures`, `player::set_skin_rgba`, `player::set_cape_rgba`, and `player::ensure_skin_slot`; updated `LoginSuccess` texture property reads to check `player::has_skin_slot(pmgr, pidx)` and read from `pmgr.skins[sslot]`.
2. **`src/protocol/bedrock/handshake.goose`**: Replaced inline writes of Bedrock login skin/cape RGBA, dimensions, `skin_slim`, `skin_java_pending`, and `cape_id` with `player::set_skin_rgba`, `player::set_cape_rgba`, `player::ensure_skin_slot`, and `pmgr.skins[sslot]`; updated join log skin dimensions to read from `pmgr.skins[sslot]` when `player::has_skin_slot(pmgr, pidx)` (else `0x0`).
3. **`src/protocol/bedrock/play_commands.goose`**: Migrated `handle_bedrock_player_skin` to use `player::ensure_skin_slot`, `player::set_skin_rgba`, and `pmgr.skins[sslot]` for skin/cape writes and `encode_player_skin_full`.
4. **`src/protocol/bedrock/session_spawn.goose`**: Migrated local and remote `encode_player_list_add_skin` calls and remote `encode_player_skin` broadcast to check `player::has_skin_slot` and read from `pmgr.skins[slot]` (falling back to empty slice / `0, 0, false` when unallocated).
5. **`src/protocol/crossplay/players.goose`**: Migrated Bedrock->Java MineSkin upload pipeline to guard on `p.skin_slot >= 0 && p.skin_slot < pmgr.skins.len` (O(1) skip when unallocated) and read/update `pmgr.skins[sslot]`; migrated Java->Bedrock `encode_player_list_add_full` and `encode_player_skin_full` to read from `pmgr.skins[sslot]` (with empty fallback when `p.skin_slot < 0`).

## 2. Verification Gates

| Gate | Command | Result |
|---|---|---|
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 2. Check server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4. Run test suite | `goose run tests/run_tests.goose` | **PASS** (`ALL TESTS PASSED`, 0 warnings) |
| 5. Build binary | `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-07\livingworld.exe livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| DAG / Edition Check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`382` files, `0` violations, `0` cycles) |
| Legacy Inline Field Scan | Regex scan of 5 owned protocol files | **PASS** (`0` remaining accesses) |

## 3. Open Interface Change Requests (ICRs)

These unowned files must be updated before dropping the 13 legacy inline skin/cape fields from `src/entity/player/types.goose`:

1. **ICR-01 (`src/protocol/java_packets/entity_spawn.goose`, lines 32-38)**: `encode_player_info_add(out: u8[>..]&, p: player::Player&)` still reads `p.skin_tex_val` and `p.skin_tex_sig` directly from `Player`. Update it to accept `tex_val: const u8[:], tex_sig: const u8[:]` (or `pmgr: player::Manager&`) and update its callers in `src/protocol/java/*` and `src/protocol/crossplay/players.goose`.
2. **ICR-02 (Disconnect Skin Slot Recycling)**: Call `player::release_skin_slot(pmgr, pidx)` on player disconnect in `src/protocol/java/poll.goose`, `src/protocol/java/transport_vitals.goose`, `src/protocol/bedrock/poll.goose`, and `src/protocol/bedrock/session.goose` to recycle `PlayerSkinData` slots via `Manager.skin_free`.
