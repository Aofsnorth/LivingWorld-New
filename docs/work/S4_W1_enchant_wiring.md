# S4-W1 — Enchanting ICR Wiring & CG2 Oracle Verification

- **Subagent**: S4-W1 (Enchanting ICR & CG2 Oracle)
- **Branch / Worktree**: `wp/s4-w1-enchant` (`.cache/worktrees/s4_w1_enchant`, branched from `main` @ `ae2416e`)
- **Owned Paths Modified / Created**:
  - `src/protocol/java/play_actions_slots.goose`
  - `tests/test_area06_cg2_enchant.goose`
  - `docs/work/S4_W1_enchant_wiring.md`
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)

---

## 1. Implementation Summary (`src/protocol/java/play_actions_slots.goose`)

1. **Zero Hardcoded IDs (Named Constants)**:
   - Declared Java 26.3 `minecraft:menu` registry ID constants (`MENU_TYPE_GENERIC_9X3`, `MENU_TYPE_BLAST_FURNACE`, `MENU_TYPE_CRAFTING`, `MENU_TYPE_ENCHANTMENT`, `MENU_TYPE_FURNACE`, `MENU_TYPE_SHULKER_BOX`, `MENU_TYPE_SMOKER`) and replaced raw numeric literals in `handle_quick_craft_drag` and `handle_container_btn_click`.
   - Declared `ContainerSetData` (Protocol `777` CB ID `19`) property constants for `EnchantmentMenu`:
     - `ENCHANT_PROP_COST_BASE = 0` (`0..2`: top/mid/bottom XP level costs)
     - `ENCHANT_PROP_SEED = 3` (player enchantment seed low 16 bits)
     - `ENCHANT_PROP_CLUE_ID_BASE = 4` (`4..6`: enchantment clue IDs)
     - `ENCHANT_PROP_CLUE_LVL_BASE = 7` (`7..9`: enchantment clue levels)
     - `ENCHANT_CLUE_NONE = -1`
   - Validated lapis lazuli via `item::id_by_name("minecraft:lapis_lazuli")` (zero raw item IDs).

2. **Per-Player `enchantment_seed` Tracking**:
   - Added a fixed-capacity (`MAX_ENCHANT_SEEDS = 256`) table `g_player_enchant_seeds` keyed by player `entity_id` with helpers `get_or_init_enchantment_seed`, `set_player_enchantment_seed`, `reroll_player_enchantment_seed`, and `clear_player_enchantment_seeds`.
   - Seeds are normalized to positive 31-bit `i32` values (`[1, 0x7FFFFFFF]`) so `enchant::java_random_from_seed` never traps on checked `as u64` casts.
   - Placing/removing items without enchanting preserves the player's `enchantment_seed` identically to vanilla; completing an enchant in `handle_container_btn_click` calls `reroll_player_enchantment_seed` (matching vanilla `Player.onEnchantmentPerformed`).

3. **Exact Java 26.3 Cost Calculation & Window Property Sync**:
   - Factored `encode_refresh_enchant_offers(c, w, pkt)` called by `refresh_enchant_offers(c, w)` (preserving the exact signature called by `play_actions_containers.goose`).
   - Replaced legacy `enchant::enchant_table_costs` with `enchant::enchant_table_costs_java(seed, c.enchant_bookshelves, c.enchant_slots[0].item_id)`.
   - Emits all 10 `ContainerSetData` properties (`0..2` costs, `3` seed, `4..6` clue IDs, `7..9` clue levels), clearing clues to `ENCHANT_CLUE_NONE` (`-1`) whenever slot 0 is empty or non-enchantable (`costs[t] <= 0`).
   - Hardened `handle_container_btn_click` to verify `c.enchant_slots[1].item_id == item::id_by_name("minecraft:lapis_lazuli")` in Survival before deducting XP levels/lapis and re-rolling the seed.

---

## 2. Unit Tests (`tests/test_area06_cg2_enchant.goose`)

Added full unit test coverage (passing with zero warnings):
- **LCG & Enchantability (`test_lcg_and_enchantability`)**: Java 48-bit LCG determinism, power-of-2 and non-power-of-2 bounds, Java 26.3 `item_enchantability` values across tool/weapon/armor/mace/book/non-enchantable items, bookshelf clamping (`< 0 -> 0`, `> 15 -> 15`), and zero costs for non-enchantable items.
- **Wire Protocol & Seed Persistence (`test_protocol_enchant_offers_and_seed`)**: Decodes raw `CB_PLAY_SET_DATA` (`19`) frames emitted by `encode_refresh_enchant_offers` and verifies all 10 properties (`0..9`) for empty slot 0, diamond pickaxe at 15 bookshelves, repeated placement stability, 0 bookshelves, per-player seed isolation (`entity_id` 101 vs 102), and non-enchantable stone.
- **Button Click, Lapis/XP, Creative & Re-roll (`test_enchant_button_click_lapis_xp_and_reroll`)**: Verifies Survival rejection for non-lapis slot 1 items and insufficient XP, exact 3-level XP + 3-lapis deduction on tier 2, `enchantment_seed` re-roll and post-enchant cost refresh, and Creative mode zero-cost enchanting with seed re-roll.

---

## 3. Live Java 26.3 Paired Oracle Difftest

- **Scenario File**: `.cache/tmp/s4_w1/cg2_enchant_live.json`
- **Command**:
  ```bash
  python tools/difftest/difftest.py --scenario D:\LivingWorld-New\.cache\tmp\s4_w1\cg2_enchant_live.json --mode both --use-oracle --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --lw-bin D:\LivingWorld-New\.cache\tmp\s4_w1\livingworld.exe --lw-port 23000 --vanilla-port 23001 --bedrock-port 23002 --out D:\LivingWorld-New\.cache\tmp\s4_w1\cg2_enchant_live_result.json
  ```
- **Provenance**:
  - `java_oracle_sha1`: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`
  - `livingworld_sha256`: `ad5bd1bfe96c08c3929a5906ac2fe5a2598f3364544441e22b9ff94756bc994c`
- **Results**:
  - `cg2_enchant_table_0_bookshelves`: **0 diffs**, **0 expect failures** (both servers opened `window_id: 1, type: 13`, `xp_level: 30`, `xp_total: 1395`, matching block updates).
  - `cg2_enchant_table_15_bookshelves`: **0 diffs**, **0 expect failures** (both servers placed 15 bookshelves around `(10, 64, 10)`, opened `window_id: 1, type: 13`, matched `xp_level: 39`, `xp_total: 2790`, and shift-clicked pickaxe/lapis slots).

---

## 4. External Interface Change Requests (ICRs — Outside Owned Paths)

1. **ICR-1 (`src/entity/player/types.goose`, `src/entity/player/persistence.goose`)**:
   - Add `enchantment_seed: i32 = 0` directly onto `player::Player` and persist/load it (`XpSeed`) in player persistence so `play_actions_slots.goose` can drop its module-local `g_player_enchant_seeds` table in favor of persistent per-player state.
2. **ICR-2 (`src/protocol/java/play_world.goose`)**:
   - In the `minecraft:enchanting_table` interact handler (~line 427):
     - Send `ContainerSetContent` for the newly opened enchanting window (38 slots: 2 table slots + 36 player inventory slots). Live Java 26.3 oracle snapshots showed `"containers": {"0": 46, "1": 38}` while LivingWorld only emitted `"containers": {"0": 46}`.
     - Call `refresh_enchant_offers(c, w)` immediately after `OpenScreen` so the client receives initial `ContainerSetData` properties `0..9` (including `ENCHANT_PROP_SEED`) upon window open.
     - Add vanilla bookshelf line-of-sight obstruction check (the intermediate block between table and bookshelf at `(bx + dx/2, by + dy, bz + dz/2)` must be air/replaceable).
3. **ICR-3 (`src/gameplay/enchant/rules.goose`)**:
   - In `java_random_from_seed` (line 367), change `seed as u64` to `seed as! u64` (matching `src/world/fire.goose:29`) so negative signed 32-bit Java `enchantmentSeed` values do not trap in `--debug` builds.
4. **ICR-4 (`tests/run_tests.goose`)**:
   - Wire `test_area06_cg2_enchant` into `tests/run_tests.goose` (or convert its `main()` to `run_all()`) so CG2 enchanting tests run automatically inside the master test suite.
5. **ICR-5 (`tools/difftest/difftest.py`)**:
   - Decode `CB_PLAY_SET_DATA` (ID `19`) into the bot snapshot and add a `container_button_click` (SB `0x11`) step action so paired oracle difftests can compare live enchanting table properties (`0..9`) and button-click XP/lapis consumption directly on the wire.
