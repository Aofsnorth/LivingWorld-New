# Squad 4 — Containers, Items & XP Wiring (`wp/s4-containers-items-wiring`)

- **Base Commit**: `main` @ `ae2416e`
- **Branch**: `wp/s4-containers-items-wiring`
- **Targets**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Subagent Integration**: Merged `wp/s4-w1-enchant` (`231f65d`) and `wp/s4-w8-it123-enchants` (`5dd5dfb`); remaining workstreams completed directly on `wp/s4-containers-items-wiring` (8 initial subagents hit platform concurrency cap `Task Limit Exceeded`).

## 1. Squad 4 ICRs Wired (Owned Paths Only)
1. **Enchanting Table Java 26.3 Costs & Seed (`src/protocol/java/play_actions_slots.goose`, `src/gameplay/enchant/rules.goose`)**:
   - Wired `enchant::enchant_table_costs_java` + per-player `g_player_enchant_seeds` persistence/reroll, all 10 `ContainerSetData` properties (`0..9`), named constants (`MENU_TYPE_*`, `ENCHANT_PROP_*`, `ENCHANT_CLUE_NONE`), and `minecraft:lapis_lazuli` validation in `handle_container_btn_click`.
   - Fixed negative `i32` seed narrowing in `java_random_from_seed` (`seed as! u64`).
2. **Bedrock Durability-Safe Stack Merge & Armor Validation (`src/protocol/bedrock/play_inventory.goose`, `src/protocol/java/play_actions_quickmove.goose`)**:
   - Added `bedrock_armor_slot_for_item` & `bedrock_can_place_in_armor_slot` (using `player::SLOT_*` and `item::props().name`, zero hardcoded IDs).
   - Guarded `move_bedrock_stacks_ext` with `dst.durability == src.durability` and armor-slot validation; guarded `STACK_ACT_SWAP` for armor slots.
   - Added `cur.durability == stack.durability` to `java_proto::can_fit_all_in_player_inv`.
3. **Persistent `HopperData`/`DispenserData`/Misc Block Entities in `container::Store` (`src/gameplay/container/{types,hopper,block_entities,codec}.goose`)**:
   - Added `hoppers`, `dispensers`, `campfires`, `jukeboxes`, `lecterns`, `bookshelves`, `pots`, and `shulker_boxes` to `container::Store` with `find_*`/`ensure_*`/`remove_*` CRUD helpers.
   - Implemented `LWC3` CRC32 binary codec (`encode_lwc3`/`decode_lwc3`) with durability-preserving 5-byte stacks (`write_stack_v3`/`read_stack_v3`) and full backward compatibility for `LWC1`/`LWC2`; updated `save_file` to emit `LWC3`.
4. **Reconnect XP Persistence (`src/gameplay/experience.goose`)**:
   - Added `experience::restore_state(total_xp, level, progress)` preserving exact Java 26.3 IEEE-754 `f32` `(level, progress, total_xp)` pairs across reconnects (e.g. `total_xp=550 -> level=19, progress=0.99999988f`).
5. **IT1–IT3 Official Java 26.3 Data Parity (`src/gameplay/enchant/rules.goose`, `src/gameplay/item.goose`)**:
   - Fixed copper armor enchantability (`13 -> 8`), non-gear prefix leaks, spear Sharpness/Smite/BoA & `lunge_impulse`/`lunge_exhaustion`, `wolf_armor` durability enchant exclusion, `#minecraft:skulls` curse applicability, `netherite_upgrade_smithing_template` fire resistance, `copper_axe` attack speed (`0.9 -> 0.8`), 7 spear attack speeds, and Netherite/animal armor stats.

## 2. Live Java 26.3 Paired Oracle Difftest Results
- **Oracle**: Official Java `26.3` `server.jar` (`SHA-1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`), candidate `livingworld.exe` (`SHA-256: 15bd23f79406ee03fc728578b7e336f103b2e683a3a9fd967a4954e626281d9f`).
- **S4-W1 CG2 Suite** (`.cache/tmp/s4_w1/cg2_enchant_live.json`, ports `23000–23002`): **2/2 PASS, 0 diffs**.
- **S4-W8 IT1–IT3 Suite** (`.cache/tmp/s4_w8/it123_live.json`, ports `23710–23712`): **3/3 PASS, 0 diffs**.
- **Integrated CG1–CG10 & IT1–IT8 Suite** (`.cache/tmp/s4_int/s4_all_cg_it_live.json`, ports `23510–23512`): **8/10 PASS (0 diffs)**; 2 remaining diffs are strictly in external non-owned files (logged below):
  - `s4_cg1_furnace_blast_smoker`: **0 diffs**
  - `s4_cg2_enchant_table_15_shelves`: **0 diffs**
  - `s4_cg3_anvil_grindstone_smithing`: **0 diffs**
  - `s4_cg4_brewing_stand`: **0 diffs**
  - `s4_cg5_crafting_and_crafter`: **0 diffs**
  - `s4_cg678_storage_and_misc_be`: **1 external diff** (`block[2,64,0]` barrel `open=true` `24099` vs `24100`; all 10 other BEs & window/slots 0 diffs)
  - `s4_cg910_inventory_clicks`: **0 diffs**
  - `s4_it123_enchants_durability_armor`: **0 diffs**
  - `s4_it456_xp_and_consumables`: **0 diffs** (`xp add 550` -> `xp_level=19`)
  - `s4_it78_projectiles_and_misc_items`: **1 external diff** (`xp_level: 19 vs 20` on reconnect; requires 1-line external ICR below)

## 3. Open External Interface Change Requests (Outside Squad 4 Owned Paths)
1. **`src/entity/player/persistence.goose:260-269` (Closes `s4_it78` reconnect XP diff)**: Replace `p.xp_state = experience::state_from_total_xp(total_xp);` with `p.xp_state = experience::restore_state(clamp_i32(total_xp_raw, 0, 2147483647), xp_level, xp_prog);` whenever `total_xp_raw >= 0 || xp_level > 0 || xp_prog > 0.0`.
2. **`src/protocol/java/play_world.goose` (Closes `s4_cg678` barrel diff & CG2 initial sync)**: Toggle `barrel[open=true]` on open (`open=false` on close), send `ContainerSetContent` (38 slots) + `refresh_enchant_offers` on enchanting table open, and add bookshelf air-obstruction checks.
3. **`src/entity/player/types.goose` + `persistence.goose`**: Add persistent `enchantment_seed: i32` (`XpSeed`) to `player::Player`.
4. **`src/command/cmd_player.goose`**: Add `"lunge"` (max 3) to `enchant_max_level()` and delegate to `enchant::max_level`/`is_applicable_to_item`.
5. **`tools/codegen/gen_registries.py`**: Populate `attack_dmg` for spears and `armor` for body-slot animal armor in `k_item_meta`.
6. **`tests/run_tests.goose`**: Register standalone `test_area06_cg*` and `test_area07_it*` suites if desired in master runner.

## 4. Verification Gate
- `goose format --check src tests tools livingworld.goose`: **PASS**
- `goose check livingworld.goose`: **PASS**
- `goose check tests/run_tests.goose`: **PASS**
- `goose run tests/run_tests.goose`: **PASS** (`=== ALL TESTS PASSED ===`, plus all 10 standalone `test_area06_*`/`test_area07_*` suites PASS)
- `goose build -o livingworld.exe livingworld.goose`: **PASS**
- `python tools/cli/check_deps.py`: **PASS** (`256` files, `1368` edges, `0` violations, `0` cycles)
