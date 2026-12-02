---
wp: W10-BEDROCK-FALLING-01
wave: 10
branch: wp/w10-bedrock-falling-01
ports: 29620-29639
icr: ICR-W8-B2-COV-DEC-02-02 (Bedrock arm)
status: completed
owned_paths:
  - src/protocol/bedrock/play_commands.goose
  - docs/work/W10-BEDROCK-FALLING-01.md
---

# W10-BEDROCK-FALLING-01 — Bedrock `/summon falling_block` Queueing (`ICR-W8-B2-COV-DEC-02-02`)

## Summary

Implemented the Bedrock protocol arm of `ICR-W8-B2-COV-DEC-02-02` in `src/protocol/bedrock/play_commands.goose`, mirroring the exact DAG-compliant design established for Java in `W9-B2-FALLING-CMD-01` (`src/protocol/java/play_actions_chat.goose`).

## Changes Made

- **`src/protocol/bedrock/play_commands.goose`**
  - Imported `math` and `gameplay.blocks`.
  - Added `PendingFallingSummon`, bounded `g_pending_falling_summons` (cap 64), `has_pending_falling_summons()`, and `drain_pending_falling_summons(out)` in `namespace bedrock_proto` (respecting the layered DAG so `protocol.bedrock` does not import `server`).
  - Updated `handle_bedrock_command_request` (`CommandActionKind.SummonMob`): when `res.target_name == "falling_block"`, enqueues `(floor(res.fx), floor(res.fy), floor(res.fz), bstate)` (defaulting to `blocks::SAND` when `res.block_id == blocks::AIR`) instead of routing to `mob::spawn_by_name`.

## Follow-Up ICR (Unowned Server Drain)

- **`src/server/tick_players.goose:103-112`**: Add an O(1)-guarded `if bedrock_proto::has_pending_falling_summons()` drain right beside `java_proto::has_pending_falling_summons()`, calling `falling::spawn(g_falling, pf.x, pf.y, pf.z, pf.block_state)` for each queued Bedrock falling-block summon so `tick_falling_blocks_phase` simulates and broadcasts it on the same tick.

## Verification

Run inside `D:\LivingWorld-New\.cache\wt_w10\W10-BEDROCK-FALLING-01` (`wp/w10-bedrock-falling-01`):
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS (0 warnings)
- `goose check tests/run_tests.goose` — PASS (0 warnings)
- `goose run tests/run_tests.goose` — PASS (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area02_bedrock_protocol.goose` — PASS (`[PASS] test_area02_bedrock_protocol`)
- `python -X utf8 tools/cli/check_deps.py` — PASS (`scanned 383 .goose files`, `2190 internal import edges`, `0 violations`, `0 cycles`)
