---
wp: W9-B2-FALLING-CMD-01
wave: 9
batch: 2
branch: wp/w9-b2-falling-cmd-01
worktree: D:\LivingWorld-New\.cache\wt_w9\W9-B2-FALLING-CMD-01
ports: 26700-26749
owned_paths:
  - src/protocol/java/play_actions_chat.goose
  - src/server/tick_players.goose
  - docs/work/W9-B2-FALLING-CMD-01.md
status: completed
---

# W9-B2-FALLING-CMD-01 — Wire `/summon minecraft:falling_block` Spawn into `g_falling` (`ICR-W8-ADV-02`)

- **Work Package:** `W9-B2-FALLING-CMD-01` | **Branch:** `wp/w9-b2-falling-cmd-01`
- **Source ICRs:** `docs/work/W8-PARITY-ADV-01.md` (`ICR-W8-ADV-02`) and `docs/work/W8-B2-COV-DEC-02.md` (`ICR-W8-B2-COV-DEC-02-02`)

## 1. Changes Made (Owned Paths Only)

### `src/protocol/java/play_actions_chat.goose`
- Added `PendingFallingSummon`, bounded `g_pending_falling_summons`, `has_pending_falling_summons()`, and `drain_pending_falling_summons(...)` in `namespace java_proto` (respecting the layered DAG so `protocol` does not import `server`).
- In `handle_java_chat_cmd` (`CommandActionKind.SummonMob`), when `res.target_name == "falling_block"`, enqueued `(floor(res.fx), floor(res.fy), floor(res.fz), bstate)` with default `blocks::SAND` (`121`) instead of routing to `mob::spawn_by_name`.

### `src/server/tick_players.goose`
- In `apply_console_command_result` (`CommandActionKind.SummonMob`), when `res.target_name == "falling_block"`, spawned directly into `g_falling` via `falling::spawn(g_falling, floor(res.fx) as i32, floor(res.fy) as i32, floor(res.fz) as i32, bstate)` (default `blocks::SAND` = `121`) and synced immediately via `crossplay::sync_new_falling_blocks`.
- In `tick_command_instant_health` (which executes every tick immediately after `java_proto::poll` and before `tick_falling_blocks_phase`), added an O(1)-guarded drain of `java_proto::drain_pending_falling_summons` spawning each queued falling block into `g_falling` so `tick_falling_blocks_phase` spawns, simulates gravity, lands `SAND` (`121`), and broadcasts block updates on the same tick.

## 2. Verification Gate Results

All 6 required verification gates passed with **0 errors and 0 warnings**:

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. Commands suite | `goose run tests/test_area11_commands.goose` (`[PASS] test_area11_commands`) | **PASS** |
| 6. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2189` edges, `0` violations/cycles) | **PASS** |
