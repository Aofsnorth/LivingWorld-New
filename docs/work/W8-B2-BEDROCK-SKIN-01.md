---
wp: W8-B2-BEDROCK-SKIN-01
branch: wp/w8-b2-bedrock-skin-01
base_commit: 3e901f6
status: completed
owned_paths:
  - src/protocol/bedrock/poll.goose
  - src/protocol/bedrock/session.goose
  - docs/work/W8-B2-BEDROCK-SKIN-01.md
---

# WP W8-B2-BEDROCK-SKIN-01: Bedrock Disconnect & Kick Skin-Pool Slot Recycling

Resolves `ICR-W8-DISC-01` (from `docs/work/W8-ICR-DISCONNECT-01.md`) and completes the remaining Bedrock portion of `ICR-02` (from `docs/work/W7-ICR-07.md`).

## 1. Changes Made

1. **`src/protocol/bedrock/poll.goose`**:
   - In `disconnect_bedrock_peer(...)`, added `player::release_skin_slot(pmgr, pidx);` immediately after marking `pmgr.players[pidx].online = false;` so Bedrock disconnects (`RAK_DISCONNECT`, `pending_disconnect` transport close, and 20s idle timeout) recycle the player's `PlayerSkinData` slot into `Manager.skin_free`.

2. **`src/protocol/bedrock/session.goose`**:
   - In `kick_player(...)`, added `player::release_skin_slot(pmgr, pidx);` immediately after marking `pmgr.players[pidx].online = false;` so kicked Bedrock players also recycle their pooled `PlayerSkinData` slot (matching `src/protocol/java/transport_vitals.goose`).

## 2. Verification Results

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2181` edges, `0` violations, `0` cycles) |
| Check Server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Run Full Suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`, includes `[PASS] test_crossplay`) |
| Run Area02 Bedrock | `goose run tests/test_area02_bedrock_protocol.goose` | **PASS** (`[PASS] test_area02_bedrock_protocol`) |
| Run Crossplay Standalone | `goose run tests/test_crossplay.goose` | N/A standalone (imports `lw.*` mapped by `tests/run_tests.goose`; passed inside `run_tests.goose`) |
| Build Binary | `goose build -o livingworld.exe livingworld.goose` | **PASS** (`livingworld.exe`, `6433280` bytes; not committed) |

## 3. Open Interface Change Requests

None. All four files listed in `W7-ICR-07` `ICR-02` (`src/protocol/java/poll.goose`, `src/protocol/java/transport_vitals.goose`, `src/protocol/bedrock/poll.goose`, `src/protocol/bedrock/session.goose`) now call `player::release_skin_slot`.
