# W7-MEM-SKIN-01 — `PlayerSkinData` Callsite Migration (`crossplay/*` & `bedrock/session.goose`) + Post-Merge ICRs

- **Branch**: `wp/w7-mem-skin-01` (base `main @ da7fa18`)
- **Worktree**: `.cache/wt_w7/W7-MEM-SKIN-01`
- **Ports**: `27800–27899`
- **Owned Paths Modified**:
  - `src/protocol/crossplay/players.goose`
  - `src/protocol/bedrock/session.goose`
  - `docs/work/W7-MEM-SKIN-01.md`
- **Exclusive Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`).

## 1. Migrated Callsites (Owned Files)

1. **`src/protocol/crossplay/players.goose`** (`0` remaining legacy `p.skin_*` / `p.cape_*` inline field references):
   - Extracted `sync_bedrock_skin_upload(jsrv, pmgr, pidx, tick, java_present)` to migrate the Bedrock-to-Java MineSkin upload and retry path off `Player` inline fields onto `pmgr.skins[pmgr.players[pidx].skin_slot]` via `player::has_skin_slot(pmgr, pidx)` and `player::set_skin_textures(pmgr, pidx, tval, tsig)`. Players without an allocated skin slot (`skin_slot < 0`) skip the upload check in O(1).
   - Extracted `broadcast_java_player_join_to_bedrock(bsrv, pmgr, pidx)` to migrate Java-to-Bedrock `encode_player_list_add_full` and `encode_player_skin_full` calls onto `pmgr.skins[slot]`. When `skin_slot < 0`, passes an empty buffer + zero dimensions to `encode_player_list_add_full` and skips `encode_player_skin_full` in O(1).
   - Refactored `sync_player_positions` to index-based iteration (`for pidx in pmgr.players.len`) with cohesive helpers `sync_bedrock_player_to_java` and `sync_java_player_to_bedrock` to avoid Goose reference-aliasing conflicts between `pmgr` and `pmgr.players[pidx]`.
2. **`src/protocol/bedrock/session.goose`**:
   - Line `297` (`kick_player`): Added `player::release_skin_slot(pmgr, pidx)` when disconnecting/kicking a Bedrock player so pooled `PlayerSkinData` slots are recycled into `Manager.skin_free`.
3. **Path Ownership Note (`src/protocol/bedrock/login.goose`)**:
   - `src/protocol/bedrock/login.goose` does not exist in this repository; Bedrock login/handshake skin capture resides in `src/protocol/bedrock/handshake.goose` (outside W7-MEM-SKIN-01 ownership) and is filed as `ICR-SKIN-01` below.

## 2. Interface Change Requests (ICRs) for Unowned Files

Per WP ownership rules, no unowned files were edited. Complete the following ICRs before removing the 13 legacy inline skin/cape fields from `src/entity/player/types.goose`:

| ICR ID | Target File (Unowned) | Exact Callsites & Required Migration |
|---|---|---|
| **ICR-SKIN-01** | `src/protocol/bedrock/handshake.goose` | Lines `175–198`: Replace writes to `pmgr.players[pidx].{skin_rgba, skin_width, skin_height, skin_slim, skin_java_pending, cape_rgba, cape_width, cape_height, cape_id}` with `player::set_skin_rgba`, `player::set_cape_rgba`, and `pmgr.skins[slot].skin_java_pending = true`. Line `215`: Log skin dimensions from `pmgr.skins[slot]` when `player::has_skin_slot(pmgr, pidx)` (else `0x0`). |
| **ICR-SKIN-02** | `src/protocol/bedrock/play_commands.goose` | Lines `227–266`: Replace writes/reads of `pmgr.players[pidx].{skin_rgba, cape_rgba, skin_width, skin_height, skin_slim, skin_java_pending, skin_java_retries, skin_java_next_tick, cape_width, cape_height, cape_id}` with `player::ensure_skin_slot`, `player::set_skin_rgba`, `player::set_cape_rgba`, and `pmgr.skins[slot]` reads. |
| **ICR-SKIN-03** | `src/protocol/bedrock/session_spawn.goose` | Lines `187–190`, `215–218`, `246–248`: Read `p`/`op` skin RGBA & dimensions from `pmgr.skins[slot]` when `slot >= 0` (passing empty slice / `0, 0, false` when `slot < 0`). |
| **ICR-SKIN-04** | `src/protocol/java/handshake.goose` | Lines `319–341`: Replace writes to `pmgr.players[pidx].{skin_tex_val, skin_tex_sig, skin_rgba, skin_width, skin_height, cape_rgba, cape_width, cape_height, skin_slim}` with `player::set_skin_textures`, `player::set_skin_rgba`, and `player::set_cape_rgba`. Lines `365–371`: Read `skin_tex_val`/`skin_tex_sig` via `player::has_skin_slot(pmgr, pidx)` and `pmgr.skins[slot]`. |
| **ICR-SKIN-05** | `src/protocol/java_packets/entity_spawn.goose` | Lines `25–44` (newly discovered gap not listed in `W6-MEM-01.md`): `encode_player_info_add(out, p)` directly reads `p.skin_tex_val` and `p.skin_tex_sig`. Update signature to accept `tex_val: const u8[:], tex_sig: const u8[:]` (or `pmgr: player::Manager&, pidx: i64`) and update callers in `src/protocol/crossplay/players.goose` and `src/protocol/java/*`. |
| **ICR-SKIN-06** | `src/entity/player/types.goose` *(owned by W7-HYGIENE-01)* | **Post-Merge Final Step** (blocked on ICR-SKIN-01..05): Delete the 13 legacy inline skin/cape compatibility fields (`lines 208–220`) from `struct Player` to realize the full `28,025 B → 1,301 B` (`-26,720 B` / `-95.4%`, `21.54×`) per-player footprint reduction (`-7.64 MiB` for 300 default-skin bots). Also add `player::release_skin_slot(pmgr, pidx)` on Java and Bedrock disconnect/timeout cleanup paths. |

## 3. Verification Gates & Unit Tests

| Gate / Check | Command | Result |
|---|---|---|
| 1. Format check | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 2. Check server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4. Run full test suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`, incl. `test_crossplay`, `test_server`, `test_vanilla_parity`) |
| 5. Build binary | `goose build -o .cache/tmp/lw/W7-MEM-SKIN-01/livingworld.exe livingworld.goose` | **PASS** (`--version` verified: Java `26.3`/777, Bedrock `26.66`/2225) |
| Crossplay unit test | `goose run tests/test_area14_crossplay.goose` | **PASS** (`[PASS] test_area14_crossplay`) |
| DAG / edition isolation | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`382` files, `2171` edges, `0` violations, `0` cycles) |
| Generated index check | `python -X utf8 tools/codegen/gen_indexes.py --check` | **PASS** (`433` files, `sha256=a99d6519c3a5`, `0` drift) |
