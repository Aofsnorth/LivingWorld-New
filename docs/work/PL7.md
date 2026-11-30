# PL7 — Squad 6 (Player & Commands): Advancements, Statistics & Recipe Book

- **Worktree / Branch**: `.cache/worktrees/s6-pl7` / `wp/s6-pl7`
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Owned Paths Touched**:
  - `src/command/advancement_data.goose`
  - `src/command/advancement.goose`
  - `tests/test_area11_commands.goose`
  - `docs/work/PL7.md`

---

## 1. Summary of Changes

- **Full Java 26.3 5-Tab Advancement Registry (`src/command/advancement_data.goose`)**: Added all 122 canonical advancements across `story` (0..15), `nether` (16..39), `end` (40..48), `adventure` (49..91), and `husbandry` (92..121) with parent DAG links, titles, descriptions, canonical item icons, frame types, layout coordinates, and XP rewards.
- **128-Bit Advancement Store & Triggers (`src/command/advancement.goose`)**:
  - Upgraded to 128-bit (`mask_lo`/`mask_hi`) bitmask tracking + pending toast queue (`pending_lo`/`pending_hi`, `adv_take_pending`, `has_pending_notifications`).
  - Added full DAG traversal for `only`, `everything`, `from`, `through`, and `until` (`adv_mode_masks`, `adv_apply_masks`), plus a backward-compatible `adv_mode_mask`/`adv_apply_mask` bridge carrying the full 128-bit mask so `cmd_player_meta.goose` works across all 122 advancements without editing outside PL7's owned paths.
  - Resolved the Area 11 legacy descendant count mismatch (`end/kill_dragon` has 8 descendants in the official Java 26.3 tree: `kill_dragon`, `dragon_egg`, `enter_end_gateway`, `respawn_dragon`, `dragon_breath`, `find_end_city`, `elytra`, `levitate`, replacing the legacy 5-node stub).
  - Added comprehensive gameplay triggers (`trigger_inventory_changed`, `trigger_dimension_changed`, `trigger_entity_killed`, `trigger_enchant_item`, `trigger_deflect_arrow`, `trigger_brew_potion`, `trigger_summon_wither`, `trigger_create_beacon`, `trigger_sleep_in_bed`, `trigger_villager_trade`, `trigger_shoot_projectile`, `trigger_totem_used`, `trigger_tame_animal`, `trigger_breed_animal`, `trigger_plant_seed`, `trigger_fish_caught`, `trigger_consume_food`, `trigger_structure_entered`).
- **Per-Player Statistics Tracking (`src/command/advancement.goose`)**: Added zero-heap-alloc `StatStore` (`g_stats`, `reset_stats`, `stat_get`, `stat_set`, `stat_add`) normalizing `minecraft:` prefixes across vanilla stat categories (`mined`, `crafted`, `used`, `broken`, `picked_up`, `dropped`, `killed`, `killed_by`, `custom`).
- **Recipe Book (`src/command/recipe_book.goose` & `tests/test_area11_commands.goose`)**: Verified `/recipe give`, `/recipe take`, and wildcard `*` across all 43 canonical recipes (`RECIPE_BOOK_COUNT = 43`, including Java 26.3 copper recipes) and updated the stale `32` assertion in `test_area11_commands.goose`.

---

## 2. Verification & Gate Results

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (verified binary, removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |

---

## 3. Interface Change Requests (ICRs)

1. **`src/command/cmd_player_meta.goose`**: Upgrade `/advancement` dispatch to call `adv_mode_masks` / `adv_apply_masks` directly (removing reliance on the 64-bit compatibility bridge).
2. **`src/protocol/java/play_actions.goose` & `src/protocol/java_packets/play_state.goose`**: Drain `adv_take_pending` to send Java 26.3 `UpdateAdvancements` packets and wire `AwardStats` packets from `command::g_stats`.
3. **`tests/run_tests.goose`**: Include `test_area11_commands::run_all()` in the master suite.

---

## 4. Open Blockers

- Live Java 26.3 `server.jar` wire-level difftest for `UpdateAdvancements`, `AwardStats`, and `RecipeBookAdd` packets awaits protocol wiring (ICR #2).
