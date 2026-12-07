# VP-CI03: Crafting Parity Audit & Fixes (`src/gameplay/crafting/**`)

- **Work Package**: VP-CI03 (Agent CI03)
- **Target**: Vanilla Java 26.3 crafting parity (shaped/shapeless recipes, 2x2 vs 3x3 grid normalization, recipe book/tags, remainder items)
- **Owned Paths**: `src/gameplay/crafting/**`, `docs/work/VP-CI03.md`
- **Build/Run Policy**: Static audit and targeted fixes only (`goose build`, `goose run`, and `server.jar` were not executed).

---

## 1. Audit Findings (`file:line`)

### 1.1 Remainder Items (`helpers.goose`, `crafter.goose`, `matcher.goose`)
- **`src/gameplay/crafting/helpers.goose:298-308` vs `src/gameplay/crafting/crafter.goose:106-123, 221, 298`**:
  - `crafting_remaining_item()` emitted `minecraft:bucket` (for `milk_bucket`, `water_bucket`, `lava_bucket`, `powder_snow_bucket`) and `minecraft:glass_bottle` (for `honey_bottle`, `dragon_breath`), but omitted `minecraft:bowl` for `mushroom_stew`, `rabbit_stew`, `beetroot_soup`, and `suspicious_stew`.
  - `crafter.goose` had to maintain a separate `crafter_remaining_item()` fallback for stews/soups while player 2x2/3x3 crafting via `craft_once_with_remainders()` (`matcher.goose:472-502`) received `ITEM_AIR` for stews/soups.
- **Verified parity**: `craft_once_with_remainders()` (`matcher.goose:472-502`) and `crafter_pulse_eject()` (`crafter.goose:250-322`) correctly keep `count == 1` remainders in the emptied grid slot and emit/eject `count > 1` remainders via `out_remainders` / facing container / world drop.

### 1.2 2x2 vs 3x3 Grid & Shaped Recipes (`helpers.goose`, `matcher.goose`)
- **`src/gameplay/crafting/helpers.goose:157-182` (`normalize`)**:
  - Correctly trims outer empty rows/columns into a tight `NormGrid` (`w`, `h` in `1..3`), ensuring 3x1, 1x3, 2x3, 3x2, and 3x3 recipes are unreachable in a 2x2 player inventory grid while 1x1, 2x1, 1x2, and 2x2 recipes match anywhere in 2x2 or 3x3.
- **`src/gameplay/crafting/matcher.goose:22-25` & `helpers.goose:65-97` (`bamboo_block` -> `bamboo_planks`)**:
  - `planks_for_log()` only matched `_log`, `_wood`, `_stem`, and `_hyphae`, returning `ITEM_AIR` for `minecraft:bamboo_block` and `minecraft:stripped_bamboo_block` (which yield **2** `minecraft:bamboo_planks` in Vanilla Java 26.3, not 4).
- **Missing common Vanilla shaped & storage recipes (`matcher.goose`, `helpers.goose`)**:
  - `1x1`: `polished_blackstone` -> `polished_blackstone_button`; `melon_slice` -> `melon_seeds` (1); `pumpkin` -> `pumpkin_seeds` (4); `slime_block` -> 9 `slime_ball`; `dried_kelp_block` -> 9 `dried_kelp`.
  - `2x1`: `polished_blackstone` -> `polished_blackstone_pressure_plate`; `iron_ingot` -> `heavy_weighted_pressure_plate`; `gold_ingot` -> `light_weighted_pressure_plate`.
  - `1x2`: `slime_ball` + `piston` -> `sticky_piston`.
  - `2x2`: `red_sand` x4 -> `red_sandstone`; `nether_brick` x4 -> `nether_bricks`; `quartz` x4 -> `quartz_block`; `amethyst_shard` x4 -> `amethyst_block`; `pointed_dripstone` x4 -> `dripstone_block`.
  - `1x3`: `copper_ingot` x3 -> `lightning_rod`.
  - `3x2`: 6 `glass` -> 16 `glass_pane`; 6 `iron_ingot` -> 16 `iron_bars`.
  - `3x3`: `slime_ball` x9 -> `slime_block`; `dried_kelp` x9 -> `dried_kelp_block`; `melon_slice` x9 -> `melon` (pack-only, no 1x1 unpack).

### 1.3 Shapeless Recipes & Gear Repair (`matcher_shapeless.goose`, `matcher.goose`)
- **`src/gameplay/crafting/matcher_shapeless.goose:19-62` (`compute_repair_damage`, `match_shapeless_repair_stacks`)**:
  - Matches Vanilla `RepairItemRecipe`: `max_d - min(max_d, rem1 + rem2 + floor(max_d * 5 / 100))`, non-stackable (`max_stack == 1`) gear only, strips enchantments on the newly constructed `ItemStack`.
- **`src/gameplay/crafting/matcher_shapeless.goose:77-120` (`match_shapeless`)**:
  - Previously only covered `flint_and_steel`, Wilderness Bound `*_cushion + *_dye` recoloring, ID-only repair fallback, and `book` (3 `paper` + 1 `leather`).
  - Missing Vanilla 2- and 3-ingredient shapeless recipes: `ender_eye`, `magma_cream`, `mossy_cobblestone`, `mossy_stone_bricks`, `mushroom_stew`, `pumpkin_pie`, `fermented_spider_eye`, `fire_charge` (x3), `writable_book`.

### 1.4 Recipe Book & Tags (`helpers.goose`, cross-module scope)
- **Tags in `src/gameplay/crafting/helpers.goose:39-63, 135-154`**:
  - `is_any_plank()` (`#minecraft:planks`), `is_any_log()` (`#minecraft:logs`, excluding `mushroom_stem`), `is_stone_tool_mat()` (`#minecraft:stone_tool_materials` / `#minecraft:stone_crafting_materials`: `cobblestone`, `cobbled_deepslate`, `blackstone`), and `is_coal_or_charcoal()` match Vanilla tag equivalence rules.
  - `wood_variant_stack()` (`helpers.goose:101-116`) enforces identical planks for wood-specific outputs (slabs, stairs, doors, fences, fence gates, trapdoors, buttons, pressure plates, signs, boats), maps `bamboo_planks` + `_boat` -> `bamboo_raft`, and rejects Nether boats (`crimson_planks`, `warped_planks`).
- **Recipe Book**:
  - Recipe book bitsets (`RECIPE_BOOK_COUNT == 2042`) and Java `RecipeBookAdd` / `RecipeBookSettings` wire encoding live outside `src/gameplay/crafting/**` in `src/command/state/recipe_book.goose` and `src/protocol/java_packets/containers.goose` (untouched per owned-paths scope).

---

## 2. Fixes Applied

1. **`src/gameplay/crafting/helpers.goose`**:
   - Added `slime_ball -> slime_block`, `dried_kelp -> dried_kelp_block`, `melon_slice -> melon` to `storage_block_for_9()`.
   - Added `mushroom_stew`, `rabbit_stew`, `beetroot_soup`, `suspicious_stew -> minecraft:bowl` to `crafting_remaining_item()`.
   - Added `slime_block -> slime_ball`, `dried_kelp_block -> dried_kelp` to `unpack_storage_block()`.
2. **`src/gameplay/crafting/matcher.goose`**:
   - Added `bamboo_block` / `stripped_bamboo_block` -> 2 `bamboo_planks` in 1x1 matching.
   - Added missing Vanilla 1x1, 2x1, 1x2, 2x2, 1x3, and 3x2 shaped recipes listed in §1.2.
3. **`src/gameplay/crafting/matcher_shapeless.goose`**:
   - Added missing Vanilla 2-ingredient (`ender_eye`, `magma_cream`, `mossy_cobblestone`, `mossy_stone_bricks`) and 3-ingredient (`mushroom_stew`, `pumpkin_pie`, `fermented_spider_eye`, `fire_charge`, `writable_book`) shapeless recipes.

---

## 3. Verification Needs

Run the following after all parallel workers finish (not run in this WP per rules):
1. `goose build` (compile check across `src/gameplay/crafting/**` and callers).
2. Existing crafting & container tests:
   - `tests/test_area06_cg5_crafting.goose`
   - `tests/test_area06_containers.goose`
   - `tests/test_gameplay.goose`
   - `tests/test_area01_java_protocol.goose`
   - `tests/test_crossplay.goose`
3. Recommended new unit assertions (if adding tests in a test WP):
   - `bamboo_block` & `stripped_bamboo_block` 1x1 -> 2 `bamboo_planks`.
   - `crafting_remaining_item` returning `minecraft:bowl` for all 4 stew/soup items in `craft_once` / `craft_once_with_remainders`.
   - New shapeless (`ender_eye`, `mushroom_stew`, `fire_charge` x3) and shaped (`sticky_piston`, `red_sandstone`, `glass_pane` x16, `iron_bars` x16) recipes.
