# VP-CI04: Furnace, Blast Furnace & Smoker Vanilla Parity Audit & Fixes

## Scope
Audited `src/gameplay/container/furnace.goose` (with read-only reference to `src/gameplay/container/types.goose`, `tests/test_area06_containers.goose`, `tests/test_area06_cg1_furnace.goose`, and extracted Vanilla Java 26.3 oracle data under `.cache/mc-26.3/generated/`) against Vanilla Java 26.3 furnace, blast furnace, and smoker mechanics: cook times (`200t` vs `100t`), fuel burn times, XP accumulation/extraction, lava bucket & wet sponge bucket remainders, and ore/gear recycling.

Owned paths modified:
- `src/gameplay/container/furnace.goose`
- `docs/work/VP-CI04.md`

## Findings

### 1. Cook Times (`200t` vs `100t`) & Decay — PASS
- `src/gameplay/container/types.goose:13-15,46-52`: `FURNACE_COOK_TIME = 200` (`Regular`), `BLAST_COOK_TIME = 100` (`BlastFurnace`), `SMOKER_COOK_TIME = 100` (`Smoker`), exposed via `cook_time_for(kind)`. Matches existing parity assertions in `tests/test_area06_containers.goose:55-87`.
- `src/gameplay/container/furnace.goose:482-514` (`tick_furnaces`): Increments `cook_ticks` by 1 while `burn_ticks > 0 && can_smelt`, outputs result and resets `cook_ticks = 0` at `cook_time_for(f.kind)`, resets `cook_ticks = 0` immediately when `!can_smelt`, and decays `cook_ticks` by `2/tick` (floored at `0`) when fuel expires (`AbstractFurnaceBlockEntity` parity, also asserted in `tests/test_area06_cg1_furnace.goose:18-21`).
- `src/gameplay/container/furnace.goose:516-518`: Tracks `lit_changed = lit_after != lit_before` and `was_lit = lit_after`; `furnace_lit_block_state` (`furnace.goose:407-412`) delegates facing-preserving transitions to `blocks::with_lit`.

### 2. Fuel Burn Times — 1 GAP FIXED
- `src/gameplay/container/furnace.goose:265-381` (`fuel_burn_ticks`): Core Vanilla Java burn durations verified:
  - `lava_bucket` = `20000`, `coal_block` = `16000`, `dried_kelp_block` = `4000` (asserted in `tests/test_area06_containers.goose:20`), `blaze_rod` = `2400`, `coal`/`charcoal` = `1600`.
  - `*_boat`/`*_raft` = `1200`, `*_hanging_sign` = `800`, overworld wood blocks/planks/logs/fences/fence_gates/trapdoors/stairs/banners/`bamboo_mosaic`/`bamboo_mosaic_stairs`/`crossbow`/`fishing_rod`/`barrel`/`lectern`/`composter`/`jukebox`/`note_block`/`daylight_detector`/`loom`/`cartography_table`/`fletching_table`/`smithing_table`/`chiseled_bookshelf`/`mangrove_roots` = `300`.
  - Wooden tools/`bow`/`*_sign`/wooden `*_door` = `200`, wooden `*_slab`/`bamboo_mosaic_slab` = `150`.
  - `stick`/`bowl`/`bamboo`/`dead_bush`/`azalea`/`flowering_azalea`/`*_sapling`/`*_wool`/wooden `*_button` = `100`, `*_carpet` = `67`, `scaffolding` = `50`.
  - `crimson_*`/`warped_*` nether wood excluded (`0` ticks, lines `321-324`).
- `src/gameplay/container/furnace.goose:384-392` (`fuel_burn_ticks_for_kind`): Halves burn duration (`base / 2`, min `1`) for `BlastFurnace` and `Smoker`.
- **Discrepancy (Fixed)** (`src/gameplay/container/furnace.goose:287-297`, pre-edit `273-280`): Missing 100-tick dry-foliage fuels `minecraft:leaf_litter`, `minecraft:short_dry_grass`, and `minecraft:tall_dry_grass` (all registered in Vanilla Java 26.3 `.cache/mc-26.3/generated/reports/registries.json:9579,11223,11658` and referenced across `src/world/fire_flammability.goose:214-217`, `src/command/data/recipe_book_b.goose:96`).

### 3. Smelting / Blasting Gear Recycling — 1 GAP FIXED
- `src/gameplay/container/furnace.goose:108-140` (`smelt_ore_result`, pre-edit `108-127`):
  - **Discrepancy (Fixed)**: Previously recycled only `iron_`/`chainmail_` and `golden_` gear (missing `minecraft:copper_` -> `minecraft:copper_nugget`, and missing `_spear` and `*_nautilus_armor` items).
  - Verified against extracted Vanilla Java 26.3 oracle recipes:
    - `.cache/mc-26.3/generated/data/minecraft/recipe/copper_nugget_from_smelting.json` & `copper_nugget_from_blasting.json` (12 ingredients -> `minecraft:copper_nugget`, `experience: 0.1`).
    - `.cache/mc-26.3/generated/data/minecraft/recipe/iron_nugget_from_smelting.json` & `iron_nugget_from_blasting.json` (16 ingredients -> `minecraft:iron_nugget`, `experience: 0.1`).
    - `.cache/mc-26.3/generated/data/minecraft/recipe/gold_nugget_from_smelting.json` & `gold_nugget_from_blasting.json` (12 ingredients -> `minecraft:gold_nugget`, `experience: 0.1`).
  - Verified all 40 matched item IDs against `.cache/mc-26.3/generated/reports/registries.json` with zero false-positive suffix collisions.
  - Because `smelt_result` (`furnace.goose:197-203`) checks `smelt_ore_result` first, both `Regular` and `BlastFurnace` support all three nugget recycling sets, `Smoker` rejects them (`furnace.goose:205-211`), and `smelt_xp` awards `0.1` XP via its default `smelt_result(input_id) != item::ITEM_AIR` branch (`furnace.goose:258-260`).

### 4. XP Accumulation & Extraction — PASS
- `src/gameplay/container/furnace.goose:214-262` (`smelt_xp`): Exact Vanilla XP table (`2.0` `ancient_debris`; `1.0` gold/diamond/emerald ores & `raw_gold`/`cactus`; `0.7` iron/copper/redstone ores & `raw_iron`/`raw_copper`; `0.35` meats/fish/`potato`/`clay`; `0.3` `clay_ball`; `0.2` lapis/quartz ore; `0.15` logs/wood/`wet_sponge`; `0.1` all other smeltable recipes including nugget recycling).
- `src/gameplay/container/furnace.goose:420-432,505` (`extract_furnace_xp`, `tick_furnaces`): Accumulates `f.stored_xp += smelt_xp(smelted_input)` per completed smelt and rounds fractional remainder stochastically (`r.rand_int(10000) / 10000.0 < frac`) before clearing `stored_xp = 0.0`.

### 5. Lava Bucket & Wet Sponge Bucket Remainder — PASS
- `src/gameplay/container/furnace.goose:460-478`: Consuming `minecraft:lava_bucket` (`count <= 1`) replaces the fuel slot with `minecraft:bucket` (`count: 1`) instead of emptying it.
- `src/gameplay/container/furnace.goose:498-504`: Smelting `minecraft:wet_sponge` when the fuel slot holds a single empty `minecraft:bucket` replaces it with `minecraft:water_bucket` (`count: 1`).

## Fixes Made (`src/gameplay/container/furnace.goose`)
1. **`smelt_ore_result` (`src/gameplay/container/furnace.goose:108-140`)**: Added `minecraft:copper_` gear recycling -> `minecraft:copper_nugget` and added `_spear` plus `minecraft:{iron,golden,copper}_nautilus_armor` across the `iron_`, `golden_`, and `copper_` nugget recycling checks to match the 40 exact Vanilla Java 26.3 ingredients (`0.1` XP via `smelt_xp`).
2. **`fuel_burn_ticks` (`src/gameplay/container/furnace.goose:287-297`)**: Added `minecraft:leaf_litter`, `minecraft:short_dry_grass`, and `minecraft:tall_dry_grass` to the `100`-tick regular furnace fuel branch (`50` ticks in Blast Furnace / Smoker via `fuel_burn_ticks_for_kind`).

## Notes / Out-of-Scope Observations
- `fuel_burn_ticks` does not yet include secondary fuels such as `minecraft:wooden_spear` (200t check pending against `FuelValues.class`), `minecraft:trapped_chest` (300t), `minecraft:bamboo_block`/`minecraft:stripped_bamboo_block` (300t), wooden `*_pressure_plate` (300t), or `*_chest_boat`/`*_chest_raft` (1200t); `smelt_misc_result` also omits the 16 dyed `*_terracotta` -> `*_glazed_terracotta` recipes. Left untouched to keep this patch minimal and strictly scoped to the verified VP-CI04 fixes.
- In `.cache/mc-26.3/generated/data/minecraft/recipe/*_{blasting,smoking}.json`, Vanilla emits `"cookingtime": 200` on blasting/smoking recipe JSONs while runtime block entities halve cook duration (`100t`), matching `types.goose:14-15` and `tests/test_area06_containers.goose:77-87`.

## Verification Needs
- `goose build`, `goose run`, and `server.jar` were **not** executed per task rules.
- Static verification: `git diff` reviewed; all helpers (`item::has_prefix`, `item::has_suffix`, `item::id_by_name`, `is_named`, `g_furnace_ore_name == "..."`) match existing usage in `src/gameplay/container/furnace.goose` and `types.goose`.
- Recommended test run during integration:
  - `tests/test_area06_containers.goose`
  - `tests/test_area06_cg1_furnace.goose`
  - Add targeted assertions for:
    - `fuel_burn_ticks(id("minecraft:leaf_litter")) == 100`, `short_dry_grass == 100`, `tall_dry_grass == 100` (and `50` in BlastFurnace/Smoker).
    - `smelt_result_for_kind(id("minecraft:copper_sword" | "copper_spear" | "copper_horse_armor" | "copper_nautilus_armor"), Regular | BlastFurnace) == id("minecraft:copper_nugget")` and `smelt_xp(...) == 0.1`.
    - `iron_spear`/`iron_nautilus_armor` -> `iron_nugget` and `golden_spear`/`golden_nautilus_armor` -> `gold_nugget`.
