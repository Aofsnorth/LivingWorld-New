# W7-ICR-01 — Brewing Stand Open-Screen Content/Data Sync (`ICR-W6-01B`) & `cg4_brewing_stand_in_reach` Root Cause

- **Branch / Worktree**: `wp/w7-icr-01` (`.cache/wt_w7/W7-ICR-01`) from `main @ da7fa18`
- **Slot / Ports**: Slot 60, ports `26000-26099` (`--lw-port 26001`, `--vanilla-port 26002`, `--bedrock-port 26003`)
- **Owned Paths**:
  - `src/protocol/java/play_actions_containers.goose`
  - `src/protocol/java/play_world_interact.goose`
  - `docs/work/W7-ICR-01.md`
- **Oracle**: Official Minecraft Java `26.3` `server.jar` (`SHA-1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 512M`)

## 1. Root Cause Analysis

1. **Missing Initial `SetContainerContent` + `SetContainerData` on Brewing Stand Open (`ICR-W6-01B`)**:
   - `src/protocol/java/play_world_interact.goose` previously fell through to `interact::workstation_menu_info(tname)` for `minecraft:brewing_stand`, sending only `OpenScreen(wid, 11, "Brewing Stand")` without the initial 41-slot `SetContainerContent` (3 bottles + ingredient + fuel + 27 main + 9 hotbar) or `SetContainerData` (property `0` = `brew_ticks`, property `1` = `fuel_uses`).
   - Baseline snapshot confirmed `containers` was `{"0": 46}` on LivingWorld vs `{"0": 46, "1": 41}` on Vanilla Java `26.3`.

2. **Remaining `cg4_brewing_stand_in_reach` `block[2,64,0]` Diff (`11189` vs `11193`) — Unowned `/give` Item-Component Suffix Blocker**:
   - `MENU_TYPE_BREWING_STAND` click dispatch in `src/protocol/java/play_actions_containers.goose` was already wired in `e008fcc`, and shift-clicks for `minecraft:blaze_powder` (slot 32 -> fuel slot 4) and `minecraft:nether_wart` (slot 33 -> ingredient slot 3) succeed.
   - Raw packet capture of `cg4_brewing_stand_in_reach` revealed that step 7 (`give @s minecraft:potion[potion_contents={potion:"minecraft:water"}] 1`) fails on LivingWorld with system chat `"Unknown item name"` because `src/command/cmd_player_inv.goose` (lines 47 and 61, outside W7-ICR-01 owned paths) passes `item_tok` verbatim to `item::id_by_name(...)` without stripping Java 26.3 `[...]` item-component syntax.
   - Because hotbar slot 2 stays empty, shift-click slot 34 has no potion to move into bottle slot 0, so `has_bottle_0` remains `false` (`11193` instead of `11189`).
   - Verified empirically with a scratch-only diagnostic scenario replacing `minecraft:potion[potion_contents={potion:"minecraft:water"}]` with `minecraft:potion`: LivingWorld matches live Java `26.3` oracle with **0 diffs** (`block[2,64,0] == 11189`, `containers == {"0": 46, "1": 41}`).

## 2. Owned-Path Changes

- **`src/protocol/java/play_actions_containers.goose`**:
  - Imported `protocol.codec`.
  - Added `BREWING_CONTENT_SLOT_COUNT: i32 = 41` and `encode_brewing_stand_content(...)` encoding `CB_PLAY_SET_CONTENT` with the 5 brewing stand slots (`bottle_items[0..2]`, `ingredient`, `fuel`), 27 player main inventory slots, 9 hotbar slots, and carried cursor stack.
- **`src/protocol/java/play_world_interact.goose`**:
  - Added a dedicated `if tname == "minecraft:brewing_stand"` open handler before `workstation_menu_info` that ensures `JavaBrewingStandState` via `ensure_java_brewing_stand(bx, by, bz)`, increments `c.state_id`, and sends `OpenScreen(wid, MENU_TYPE_BREWING_STAND, "Brewing Stand")`, 41-slot `SetContainerContent`, and `SetContainerData` for property `0` (`brew_ticks`) and property `1` (`fuel_uses`).

## 3. Live Java 26.3 Oracle Difftest Results

| Run | LivingWorld Binary SHA-256 | Diff Count | Containers | Diff Detail | Trace Report SHA-256 |
| :--- | :--- | :---: | :--- | :--- | :--- |
| Baseline (`cg4_brewing_stand_in_reach`) | `5b32f0ec2cdfa2bf55c45faa360b1aee725f992b424355a477060e8ecc984827` | 1 | `{"0": 46}` (missing `1: 41`) | `block[2,64,0]` ref `11189` vs cand `11193` | `06406ee0db1a3ffa4d76989979485c499256abf64661c9c0b4f7d35096b79623` |
| After owned-path fix (`cg4_brewing_stand_in_reach`, unmodified) | `0a9a2aeaf37d5162f719de7107b91932f4060313126a407402df19f0394f88c4` | 1 | `{"0": 46, "1": 41}` (**MATCH**) | `block[2,64,0]` ref `11189` vs cand `11193` (blocked on `ICR-W7-01A`) | `dc4660c8f5753eb74ed4dad6c93d152dcff7f7389705e71fb5b45e477b5db2ad` |
| Diagnostic proof (`give @s minecraft:potion 1`, scratch-only) | `0a9a2aeaf37d5162f719de7107b91932f4060313126a407402df19f0394f88c4` | **0** | `{"0": 46, "1": 41}` (**MATCH**) | None (`block[2,64,0] == 11189` **MATCH**) | `bce3ddcb7f20d2697ba4b5b9f91cea45d534d0f67d737932122d6722c4a600cb` |

## 4. Five-Command Goose Gate & DAG Check

All 5 Goose gates and the layered DAG check passed cleanly with **0 errors and 0 warnings**:
- `goose format --check src tests tools livingworld.goose` — **PASS**
- `goose check livingworld.goose` — **PASS**
- `goose check tests/run_tests.goose` — **PASS**
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-01\livingworld.exe livingworld.goose` — **PASS**
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`0 layer/edition/lw.build violations, 0 import cycles`)

## 5. Open Interface Change Requests (Outside Owned Paths)

### ICR-W7-01A (REQUIRED BLOCKER FOR `cg4_brewing_stand_in_reach` 1->0) — Strip Java 26.3 `[...]` Item-Component Suffix in `/give` (`src/command/cmd_player_inv.goose`)
- **Root Cause**: `src/command/cmd_player_inv.goose` (lines 47 and 61) calls `item::id_by_name(lower_copy96(item_tok))` without stripping `[...]` data component brackets (e.g., `minecraft:potion[potion_contents={potion:"minecraft:water"}]`). This also affects `enchant_anvil_brewing.json` (`brewing_stand_potions_and_cauldron`).
- **Exact Required Patch (`src/command/cmd_player_inv.goose`)**:
  Strip everything from the first `[` onward before calling `item::id_by_name(...)`:
  ```goose
  fn strip_item_components(tok: const u8[:]) -> const u8[:] {
      for i in tok.len {
          if tok[i] == '[' { return tok[..i]; }
      }
      return tok;
  }
  ```
  Then replace `item::id_by_name(lower_copy96(args.tokens[1]))` (line 47) and `item::id_by_name(lower_copy96(item_tok))` (line 61) with `item::id_by_name(lower_copy96(strip_item_components(...)))`.
- **Expected Effect**: `/give @s minecraft:potion[potion_contents={potion:"minecraft:water"}] 1` succeeds, placing the potion in hotbar slot 2; shift-click slot 34 inserts it into bottle slot 0 and updates `block[2,64,0]` to `11189` (`has_bottle_0=true`), closing `cg4_brewing_stand_in_reach` from **1 -> 0 diffs**.
