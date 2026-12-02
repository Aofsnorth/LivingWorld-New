---
id: W8-ICR-INTERACT-01
owner: worker
branch: wp/w8-icr-interact-01
status: done
deps:
  - W7-ICR-05
  - W7-BP11-01
---

# W8-ICR-INTERACT-01 — Unconditional In-Reach `UseItemOn` Resync in `play_world_interact.goose`

## Brief
Resolves `ICR-W7-05-A` (recorded in `docs/work/W7-ICR-05.md`) and `ICR-W7-BP11-01-B` (recorded in `docs/work/W7-BP11-01.md`; note `docs/work/W7-ICR-04.md` is not present in this worktree).

Vanilla Java `26.3` (`ServerGamePacketListenerImpl.handleUseItemOn`) always sends `CB BlockUpdate` resync packets for both `(bx, by, bz)` and the face-adjacent block `(ax, ay, az)` on every in-reach `SB UseItemOn` (`0x42`), even when the player has an empty hand and hits a non-interactive block (such as `minecraft:iron_door`). Previously, `handle_play_use_item_on_inner` only called `send_use_item_on_resync` on early-returning interactive branches or inside `if held_before_place != item::ITEM_AIR`.

## Changes (Owned Paths Only)
- `src/protocol/java/play_world_interact.goose`:
  - Moved `send_use_item_on_resync(c, w, bx, by, bz, face)` out of the `if held_before_place != item::ITEM_AIR` block to the end of `handle_play_use_item_on_inner` so every in-reach fallthrough path unconditionally emits the Vanilla-matching target + face-adjacent `CB BlockUpdate` resync.
  - Preserved the early return at `if !within_block_interact_reach(...)` so out-of-reach `UseItemOn` remains silent (`ICR-S9-01`).
  - Preserved offhand (`hand != 0`) resync + early return.
- `docs/work/W8-ICR-INTERACT-01.md`: Added this work-package report.

## Verification Results
All checks ran inside `D:\LivingWorld-New\.cache\wt_w8\W8-ICR-INTERACT-01`:
- `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_bp11_devices.goose` — **PASS** (`=== BP11 TESTS PASSED ===`)
- `goose run tests/test_bp12_14_interact.goose` — **PASS** (`[PASS] test_bp12_14_interact`)
- `goose build -o livingworld.exe livingworld.goose` — **PASS** (`built livingworld.exe`, `6,416,896` bytes; binary removed/excluded from commit)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2181 internal import edges`, 0 violations, 0 cycles)

## Interface Change Requests (ICRs — Unowned Paths)
1. **`ICR-W8-ICR-INTERACT-01-A` (`src/protocol/java/play_world.goose:240-265`)**: Now that `handle_play_use_item_on_inner` unconditionally calls `send_use_item_on_resync` for all in-reach `UseItemOn` calls, the `W7-ICR-05` empty-hand fallback resync wrapper in `src/protocol/java/play_world.goose` is redundant (and emits a second idempotent resync on empty-hand non-interactive hits). Simplify the `SB_PLAY_USE_ITEM_ON` branch in `play_world.goose` to delegate directly to `handle_play_use_item_on(s, c, payload, w, pmgr, drop_store, mobs, containers)`.
