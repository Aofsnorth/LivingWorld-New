# W6-ICR-01 — Brewing Stand `has_bottle_0/1/2` Block-State Sync Wiring

- **Branch / Worktree**: `wp/w6-icr-01` (`.cache/wt_active/W6-ICR-01`) from `main @ c0cff80`
- **Slot / Ports**: Slot 40, ports `24000–24099` (`--lw-port 24001`, `--vanilla-port 24002`, `--bedrock-port 24003`)
- **Owned Paths**:
  - `src/protocol/java/play_actions_slots.goose`
  - `src/protocol/java/play_actions_quickmove.goose`
  - `docs/work/W6-ICR-01.md`
- **Oracle**: Official Minecraft Java `26.3` `server.jar` (`SHA-1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 512M`)

## 1. Owned-Path Changes

- **`src/protocol/java/play_actions_quickmove.goose`**:
  - Added `MENU_TYPE_BREWING_STAND: i32 = 11` and slot constants (`BREWING_BOTTLE_COUNT`, `BREWING_SLOT_INGREDIENT`, `BREWING_SLOT_FUEL`).
  - Added vanilla Java 26.3 slot predicates (`is_brewing_bottle_item`, `is_brewing_fuel_item`, `is_brewing_ingredient_item`), `potion_slot_from_item`, and `brewing_stand_state_for_mask(mask: u8)` resolving canonical `minecraft:brewing_stand[has_bottle_0=...,has_bottle_1=...,has_bottle_2=...]` via `blocks::id_by_state_str` (zero hardcoded state IDs).
- **`src/protocol/java/play_actions_slots.goose`**:
  - Added per-coordinate `JavaBrewingStandState` storage (`g_java_brewing_stands`, `ensure_java_brewing_stand`).
  - Added `sync_brewing_stand_block_state(s, w, bidx)` calling `container::brewing_bottle_mask` and broadcasting `BlockUpdate` whenever `has_bottle_0/1/2` changes.
  - Added full `handle_brewing_stand_container_click(...)` handling slots `0..2` (bottles, max stack 1), `3` (ingredient), `4` (blaze powder fuel), and `5..40` (player main/hotbar) across pickup, quick-move (shift-click), swap, throw, and pickup-all modes, invoking `sync_brewing_stand_block_state` on every bottle slot mutation.

## 2. Live Java 26.3 Oracle Difftest Results (`cg4_brewing_stand_in_reach`)

| Run | LivingWorld Binary SHA-256 | Diff Count | Diff Detail | Trace Report SHA-256 |
| :--- | :--- | :---: | :--- | :--- |
| Baseline (before) | `be6e2df2f34ad6513c3bcd0d555be1ec7b2f42ed7b21723fe1e59ad2a1db608a` | 1 | `block[2,64,0]` ref `11189` (`has_bottle_0=true`) vs cand `11193` (`has_bottle_0=false`) | `63410c2758d3b9c6acf5db92ef5d65b5507e3cd43f79eb6c349ac970ce5ec3a7` |
| After owned-path wiring | `49c1cdedef6b1a0c60976e92a094ef9c810cf3f4987746426f45f2b5531ad370` | 1 | Same (`block[2,64,0]` `11189` vs `11193`) — blocked on unowned dispatcher ICR below | `aa1b1152ea68dd546d6eb51f5a9b10e64bf50ddde4a75c5952280aa047a2a0c5` |

## 3. Five-Command Goose Gate & DAG Check

All 5 Goose gates and the layered DAG check passed cleanly with **0 errors and 0 warnings**:
- `goose format --check src tests tools livingworld.goose` — **PASS**
- `goose check livingworld.goose` — **PASS**
- `goose check tests/run_tests.goose` — **PASS**
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-01\livingworld.exe livingworld.goose` — **PASS**
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`0 layer/edition/lw.build violations, 0 import cycles`)

## 4. Open Interface Change Requests (Outside Owned Paths)

### ICR-W6-01A (REQUIRED BLOCKER) — Dispatch `MENU_TYPE_BREWING_STAND` in `src/protocol/java/play_actions_containers.goose`
- **Root Cause**: Commit `4ee5b9f` (`refactor(java): split play_world and play_actions into <=500 LOC submodules`) moved `handle_container_click` out of `src/protocol/java/play_actions_slots.goose` into `src/protocol/java/play_actions_containers.goose` (not owned by `W6-ICR-01`). Because `handle_container_click` currently checks only `is_chest`, `is_furnace`, `is_enchant`, and `is_player_win || is_table`, clicks on an open Brewing Stand (`c.open_window_type == 11`) return immediately before reaching `play_actions_slots.goose`.
- **Exact Required Patch (`src/protocol/java/play_actions_containers.goose`, lines 253–264)**:
  ```goose
      let is_enchant = has_open_win && c.open_window_type == MENU_TYPE_ENCHANTMENT;
      let is_brewing = has_open_win && c.open_window_type == MENU_TYPE_BREWING_STAND;
      let is_player_win = win_id == 0;
      if is_chest {
          handle_chest_container_click(c, win_id, slot, button, mode, pmgr, drop_store, containers);
      } else if is_furnace {
          handle_furnace_container_click(c, win_id, slot, button, mode, w, pmgr, drop_store, containers);
      } else if is_enchant {
          handle_enchant_container_click(c, win_id, slot, button, mode, w, pmgr);
      } else if is_brewing {
          handle_brewing_stand_container_click(s, c, win_id, slot, button, mode, w, pmgr, drop_store);
      } else if is_player_win || is_table {
  ```
- **Expected Effect**: Once this 3-line dispatch is wired, `cg4_brewing_stand_in_reach` shift-clicks (`slot 32/33/34`) will insert the water potion into bottle slot 0, compute `brewing_bottle_mask == 1`, update `block[2,64,0]` to `11189` (`has_bottle_0=true`), and close the final diff (`0 diffs`).

### ICR-W6-01B (Optional Follow-Up) — Persistent Store & Open-Screen Slot Sync
- `src/gameplay/container/types.goose`: Add `brewing_stands: BrewingStandData[>..]` to `container::Store` for LWC persistence across restarts.
- `src/protocol/java/play_world_interact.goose`: Send initial 41-slot `SetContainerContent` + `SetContainerData` (brew time, fuel) when opening `minecraft:brewing_stand`.
