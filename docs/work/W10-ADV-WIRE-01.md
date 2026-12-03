---
id: W10-ADV-WIRE-01
owner: worker
branch: wp/w10-adv-wire-01
status: done
deps:
  - W8-B2-COV-DEC-02
---

# W10-ADV-WIRE-01 — Wire Pending Recipe Advancements to Java `CB_PLAY_UPDATE_ADVANCEMENTS`

## Brief
Implements `ICR-W8-B2-COV-DEC-02-01` (from `docs/work/W8-B2-COV-DEC-02.md`) so pending recipe advancement grants/revocations (`minecraft:recipes/*`, all 1,740 entries) queued by `/advancement` are drained and emitted to matching Java Edition 26.3 player connections on `CB_PLAY_UPDATE_ADVANCEMENTS`.

## Changes (Owned Paths Only)
- `src/protocol/crossplay/sync_player_state.goose`:
  - Imported `command.cmd_player_meta` and added reusable module-level buffer `var g_sync_recipe_advs: command::RecipeAdvEvent[>..] = [];` (zero stack bloat / zero per-tick allocation).
  - Updated `flush_advancement_notifications` to check both `command::has_pending_notifications(command::g_advancements)` and `command::has_pending_recipe_advancements()`.
  - When `has_recipe` is true, drains per-player events via `command::take_pending_recipe_advancements(p.username, g_sync_recipe_advs)`, encodes each event into the reusable `g_sync_jpkt` buffer using `java_packets::encode_update_advancements_recipe(g_sync_jpkt, ev.adv_id, ev.granted, now_ms)`, sends once to the matching Play-state Java connection (`java_proto::send_conn`), and clears `g_sync_recipe_advs`.
- `docs/work/W10-ADV-WIRE-01.md`: Added this work-package report.

## Verification Results
All checks ran inside `D:\LivingWorld-New\.cache\wt_w10\W10-ADV-WIRE-01`:
- `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2190 internal import edges`, 0 violations, 0 cycles)

## ICRs
None.
