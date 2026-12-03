# W19-S04: Containers, Crafting & Items Vanilla Java 26.3 Parity Report

- **Squad**: Squad 4 (W19-S04-A01..A10, Area 06-07)
- **Branch**: `wp/w19-s04-containers-items` (worktree `.cache/wt_w19/W19-S04` from `be4614c`)
- **Scope**: 36 owned source files + 12 Area 06/07 unit test suites

## Audit & Fixes (Test-First)

1. **A01 — Inventory Slots & Quick-Move (`src/protocol/java/play_actions_quickmove.goose`)**
   - Fixed `armor_slot_for_item` to recognize vanilla equippable mob skulls and heads (`*_skull`, `*_head`) in `player::SLOT_HELMET`, matching Java 26.3 `EquipmentSlot.HEAD`.
   - Verified in `tests/test_area06_cg910_inv_clicks.goose`.
2. **A02 — Containers & Hoppers (`src/gameplay/container/hopper.goose`)**
   - Fixed `hopper_push_to_furnace(from_side=true)` to accept an empty `minecraft:bucket` into an empty furnace fuel slot (matching `AbstractFurnaceBlockEntity.canPlaceItemThroughFace`).
   - Fixed `hopper_pull_from_furnace` to extract `minecraft:water_bucket` from the furnace fuel slot (in addition to `minecraft:bucket`).
   - Verified in `tests/test_area06_cg1_furnace.goose`.
3. **A03 — Furnaces & Fuel (`src/gameplay/container/furnace.goose`)**
   - Fixed `tick_furnaces` so smelting `minecraft:wet_sponge` fills a single empty `minecraft:bucket` in the fuel slot with `minecraft:water_bucket`.
   - Verified in `tests/test_area06_cg1_furnace.goose`.
4. **A04 — Crafting & Crafter (`src/gameplay/crafting/helpers.goose`, `src/gameplay/crafting/matcher.goose`)**
   - Added `crafting_remaining_item` and wired container remainder preservation into `craft_once` (`milk_bucket`/`water_bucket`/`lava_bucket`/`powder_snow_bucket` -> `bucket`; `honey_bottle`/`dragon_breath` -> `glass_bottle`).
   - Added missing vanilla recipes `1x honey_bottle -> 3x sugar` and `4x honey_bottle (2x2) -> 1x honey_block`.
   - Verified in `tests/test_area06_cg5_crafting.goose`.
5. **A05 — Enchanting (`src/gameplay/container/workstations.goose`, `src/gameplay/enchant/**`)**
   - Fixed `enchant_table_prepare` to return zero slot levels for non-enchantable items (`enchant::item_enchantability(item_id) <= 0`), matching `enchant_table_costs_java` and Java 26.3 `EnchantmentMenu`.
   - Verified in `tests/test_area06_cg2_enchant.goose`.
6. **A06 — Anvil, Grindstone & Smithing (`src/gameplay/container/workstations.goose`, `workstation_anvil.goose`)**
   - Fixed `grindstone_process` so disenchanting an `enchanted_book` only converts to `minecraft:book` when `enchant_count(out_ench) == 0` (preserving `enchanted_book` when curses remain).
   - Added `minecraft:diamond_spear -> minecraft:netherite_spear` to `netherite_upgrade_target` for Java 26.3 spear tier parity.
   - Verified in `tests/test_area06_cg3_anvil_smithing.goose`.
7. **A07 — Brewing Stand (`src/gameplay/container/workstation_brewing.goose`)**
   - Fixed `tick_brewing_stand` so brewing with `minecraft:dragon_breath` (count 1) leaves a `minecraft:glass_bottle` remainder in the ingredient slot.
   - Verified in `tests/test_area06_cg4_brewing.goose`.
8. **A08–A10 — Items, Drops/XP, Combat Sim (`src/gameplay/item/**`, `src/gameplay/experience.goose`, `src/entity/drops/**`, `src/entity/combat_sim/**`)**
   - Audited durability/Unbreaking/Mending/fire-resistance, drop pickup/merge/despawn, XP piecewise curves/orb splitting, projectile gravity/water-drag/crit damage, and explosion ray-exposure/difficulty scaling; all Java 26.3 invariants verified green across `tests/test_area07_*.goose`.
