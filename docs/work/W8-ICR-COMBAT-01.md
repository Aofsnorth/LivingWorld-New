---
wp: W8-ICR-COMBAT-01
branch: wp/w8-icr-combat-01
worktree: D:\LivingWorld-New\.cache\wt_w8\W8-ICR-COMBAT-01
ports: 28600-28699
owned_paths:
  - src/protocol/java/play_actions_combat.goose
  - src/protocol/java/play_actions_slots.goose
  - docs/work/W8-ICR-COMBAT-01.md
status: completed
---

# W8-ICR-COMBAT-01 — Mob-Kill XP Orb Spawning (`ICR-W7-05-B`) & Brewing Stand Slot Parity (`W7-CG4-01`)

- **Work Package:** `W8-ICR-COMBAT-01` | **Branch:** `wp/w8-icr-combat-01`
- **Built Binary:** `livingworld.exe` (`6,421,504` B, SHA-256 `bf61cbb49bdfac2b73dde45b16b3021d5d7523327d5ec9fdbd2b38c190cc9e37`, not committed)

## 1. Changes Made (Owned Paths Only)

### `src/protocol/java/play_actions_combat.goose` — `ICR-W7-05-B` (Mob-Kill XP Orbs)
- Replaced immediate `experience::add_points` + `CB SetExperience` awards on primary mob kills and sweeping-edge mob kills in `handle_java_attack` with vanilla-split XP orb spawning via `drops::spawn_xp_split(drop_store, xp, x, y + 0.5, z)`.
- Removed now-unused `import gameplay.experience;` from `play_actions_combat.goose`.
- Orbs are now magnetically pulled and awarded via `crossplay::sync_drops` (`drops::tick_orbs_for_player`), matching Vanilla Java `26.3` `LivingEntity.dropExperience` semantics instead of mutating `xp_state` synchronously on the attack packet.

### `src/protocol/java/play_actions_slots.goose` — `W7-CG4-01` (Brewing Stand Slot Parity)
- Added `is_brewing` (`MENU_TYPE_BREWING_STAND`) support to `handle_quick_craft_drag` (Mode 5 drag-painting) across ingredient slot `3`, fuel slot `4`, and player inventory slots `5..40`.
- Fixed bottle-slot left-click swap in `handle_brewing_stand_container_click` when both the cursor (`count == 1`, valid bottle item) and target bottle slot are occupied, calling `sync_brewing_stand_block_state(s, w, bidx)` to keep `has_bottle_0/1/2` block state synced.
- Note: `encode_brewing_stand_content` (41-slot `SetContainerContent`) and initial `SetContainerData` open-screen wiring from `W7-ICR-01` are already merged in `src/protocol/java/play_actions_containers.goose` and `src/protocol/java/play_world_interact.goose`; no duplicate helpers were added.

## 2. Verification Gate Results

All 8 required verification gates passed with **0 errors and 0 warnings**:

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. Brewing tests | `goose run tests/test_area06_cg4_brewing.goose` (`[PASS] test_area06_cg4_brewing`) | **PASS** |
| 6. Player/combat tests | `goose run tests/test_area10_player.goose` (`[PASS] test_area10_player`) | **PASS** |
| 7. Build binary | `goose build -o livingworld.exe livingworld.goose` (`6,421,504` B) | **PASS** |
| 8. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2180` edges, `0` violations/cycles) | **PASS** |

## 3. Open / Related Interface Change Requests (Unowned Paths)

- **ICR-W7-05-B (fuzzer half, `tools/difftest/fuzzer.py`):** Persistent world/player state reuse across scenarios and `ddmin` shrink evaluations remains outside this WP's owned paths.
- **ICR-W7-01A / ICR-W7-CG4-01A (`src/command/cmd_player_inv.goose`):** Stripping Java `26.3` `[...]` item-component brackets in `/give` remains outside this WP's owned paths.
- **ICR-W7-CG4-01B (`src/gameplay/container/types.goose`, `codec_v3.goose`):** Persisting brewing stand state in `container::Store` (replacing module-global `g_java_brewing_stands`) remains outside this WP's owned paths.
