---
wp: W8-B2-POTION-01
title: Potions/Biomes/Commands Diff Audit, Item Potion Property Helpers, and Line-Level ICRs
branch: wp/w8-b2-potion-01
wave: 8
batch: 2B
ports: 29950-29999
status: complete
owned_paths:
  - src/gameplay/item/properties.goose
  - src/gameplay/item/registry.goose
  - docs/work/W8-B2-POTION-01.md
---

# W8-B2-POTION-01 — Potions, Biomes & Commands Diff Classification and Fixes

## 1. Diff Classification (`D:\LivingWorld-New\.cache\w7_cov_b\potions_biomes_commands.json`)

The artifact contains **7 scenarios**, **66 field diffs**, and **1 `expect_failure`** (`total_diffs: 67` in top-level summary):

| # | Scenario | Area | Diffs | Expect Failures | Root Cause Classification |
| :-: | :--- | :--- | :-: | :-: | :--- |
| 0 | `registry_potions_all_46` | `7_items_enchants_xp` | `0` | `0` | **PASS** — all 46 `minecraft:potion[potion_contents={...}]` `/give` commands matched Vanilla (`strip_item_components` in `src/command/cmd_player_inv.goose:14` strips `[...]`). |
| 1 | `registry_biomes_part_1` | `3_worldgen` | `0` | `0` | **PASS** — 0 diffs. |
| 2 | `registry_biomes_part_2` | `3_worldgen` | `1` | `0` | **Ambient Vanilla mob griefing** — `block[46,-61,-3]: ref=10 (minecraft:dirt), cand=null`. A naturally spawned Vanilla sheep (`entity 388`, `type=114` at `[46.75, -60.0, -2.25]`) ate grass at `(46,-61,-3)`. |
| 3 | `registry_commands_world_and_blocks` | `11_commands` | `64` | `0` | **63 diffs**: `/place feature minecraft:oak 8 64 8` (missing `/place` command in `src/command/`; Vanilla generated 1 `dirt` at `(8,63,8)`, 6 `oak_log` (`140`) at `(8,64..69,8)`, and 56 `oak_leaves` (`270/274/278/282`) at `y=67..70`). **1 diff**: `block[2,64,2]: ref=0 (air), cand=null` from `/clone 0 64 0 0 64 0 2 64 2` because `/clone` writes via `world::set_block` without queuing client block-update broadcasts. |
| 4 | `registry_commands_player_and_gameplay` | `11_commands` | `1` | `0` | **Health diff (`ref=19.0, cand=20.0`)** — scenario switches to `gamemode survival @s`, runs `spreadplayers`, then `tp @s 0 64 0` on the pooled Vanilla world where scenario 3 left `minecraft:stone` at `(0,64,0)` (plus roaming slimes `type=120` at `y=-60`); Vanilla took 1.0 HP damage at `[0.5, 64.0, 0.5]`, whereas LivingWorld stayed at `20.0` HP at `[0.0, 64.0, 0.0]`. |
| 5 | `registry_commands_chat_and_scripting` | `11_commands` | `0` | `0` | **PASS** — 0 diffs. |
| 6 | `registry_commands_server_and_admin` | `11_commands` | `0` | `1` | **Test expectation mismatch** — scenario invokes `/stop`, disconnecting both Vanilla (`multiplayer.disconnect.server_shutdown`) and LivingWorld (`WinError 10054`), while `expect.logged_in` is `true` (`actual: false`). |

**Totals**: 0 diffs in potions (`registry_potions_all_46` is clean), 63 diffs from unimplemented `/place`, 1 diff from `/clone` missing block-update broadcast, 1 diff from Vanilla ambient sheep grass-eating, 1 diff from pooled-world survival damage at `(0,64,0)`, and 1 `expect_failure` from `/stop` + `expect.logged_in=true`.

## 2. Owned-File Changes (`src/gameplay/item/properties.goose`)

Added canonical Java 26.3 potion item category predicates and full 46-variant potion registry validation in `src/gameplay/item/properties.goose`:
- `const POTION_TYPE_COUNT: i32 = 46;`
- `is_potion_item(id: u16) -> bool` (`minecraft:potion`, `minecraft:splash_potion`, `minecraft:lingering_potion`)
- `is_drinkable_potion(id: u16) -> bool` (`minecraft:potion`, `minecraft:ominous_bottle`)
- `is_throwable_potion(id: u16) -> bool` (`minecraft:splash_potion`, `minecraft:lingering_potion`)
- `is_tipped_arrow(id: u16) -> bool` (`minecraft:tipped_arrow`)
- `returns_glass_bottle_on_consume(id: u16) -> bool` (`minecraft:potion`, `minecraft:honey_bottle`, `minecraft:dragon_breath`)
- `is_valid_potion_type(name: const u8[:]) -> bool` covering all 46 Java 26.3 `minecraft:potion` variants (accepting both `minecraft:<id>` and bare `<id>`).

`src/gameplay/item/registry.goose` required no modifications (all 1,658 Java 26.3 items are already backed by the native table).

## 3. Line-Level ICRs (Unowned Files)

1. **ICR-1 (`/place` command — 63 diffs in `registry_commands_world_and_blocks`)**
   - **Files**: `src/command/registry.goose` (add `place` `CommandSpec`, op level 2) and `src/command/cmd_world_blocks.goose` (or new `cmd_world_place.goose` wired into dispatcher).
   - **Fix**: Implement `/place feature <id> <x> <y> <z>` (starting with `minecraft:oak` placing dirt base, oak_log trunk, and oak_leaves canopy + queuing client `BlockUpdate` packets).
2. **ICR-2 (`/clone` missing client block-update broadcast — 1 diff in `registry_commands_world_and_blocks`)**
   - **File**: `src/command/cmd_world_border.goose:148-151`.
   - **Fix**: After `world::set_block(w, dx + (x - x1), dy + (y - y1), dz + (z - z1), bid)`, enqueue a client block-update notification (matching `/setblock` and `/fill` in `src/command/cmd_world_blocks.goose`) so cloned blocks—including air (`0`) at `(2,64,2)`—are broadcast to nearby clients.
3. **ICR-3 (Difftest harness / scenario hygiene — 2 diffs + 1 expect_failure)**
   - **File**: `tools/difftest/scenarios/registry_potions_biomes_commands.json`
   - **Lines 358-503 (`registry_biomes_part_2`)**: Set `gamerule doMobSpawning false` / `mobGriefing false` (or harness-level default) to eliminate Vanilla sheep grass-eating noise (`block[46,-61,-3]`).
   - **Lines 603-727 (`registry_commands_player_and_gameplay`)**: Isolate or clear `(0,64,0)` before `tp @s 0 64 0` in survival mode (and disable mob spawning) so pooled-world stone/slimes do not deal 1.0 HP damage in Vanilla.
   - **Lines 835-938 (`registry_commands_server_and_admin`)**: Either remove `/stop` from the `expect.logged_in=true` scenario or set `expect.logged_in: false` so server shutdown does not register as an `expect_failure`.

## 4. Verification Results

| Check | Command | Exit Code | Output |
| :--- | :--- | :---: | :--- |
| Format | `goose format --check src tests tools livingworld.goose` | `0` | Clean |
| Server typecheck | `goose check livingworld.goose` | `0` | Clean |
| Test suite typecheck | `goose check tests/run_tests.goose` | `0` | Clean |
| Full test suite | `goose run tests/run_tests.goose` | `0` | `=== ALL TESTS PASSED ===` (9/9 suites) |
| Area 07 items tests | `goose run tests/test_area07_items.goose` | `0` | `=== AREA 07 TESTS PASSED ===` |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | `0` | `PASS: 0 layer/edition/lw.build violations, 0 import cycles.` (383 `.goose` files, 2181 edges) |
