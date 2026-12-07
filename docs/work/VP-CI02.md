# VP-CI02: Item System Vanilla Parity Audit (`src/gameplay/item*`)

## Scope
Audited `src/gameplay/item.goose`, `src/gameplay/item/registry.goose`, `src/gameplay/item/durability.goose`, and `src/gameplay/item/properties.goose` against Vanilla Java 26.3 item stack sizes, durability, food/nutrition/saturation, armor values, and tool tiers.

## Findings

### 1. Item Stack Sizes
- **Registry FFI (`src/gameplay/item/registry.goose:64, 91`)**: `max_stack(id)` delegates to `c_item_max_stack(id)` (`lw_item_max_stack` in `src/native/data/lw_block_table_26_3.c:36899`), covering all 1,658 Java 26.3 items.
- **Bundle Weights (`src/gameplay/item/properties.goose:14-15, 198-205`)**: `BUNDLE_MAX_WEIGHT = 64`, `BUNDLE_NESTED_WEIGHT = 4`, and `bundle_item_weight(id) = 64 / max_stack` match Vanilla Java 26.3.

### 2. Durability, Unbreaking, Mending & Fire Resistance
- **Armor Durability (`src/gameplay/item/durability.goose:20-52`)**: Matches Vanilla Java 26.3 across all tiers:
  - Leather (`55/80/75/65`), Golden (`77/112/105/91`), Copper (`121/176/165/143`), Chainmail & Iron (`165/240/225/195`), Turtle Helmet (`275`), Diamond (`363/528/495/429`), Netherite (`407/592/555/481`).
- **Tool & Weapon Durability (`src/gameplay/item/durability.goose:55-64`)**: Matches Vanilla Java 26.3 for `_sword`, `_pickaxe`, `_axe`, `_shovel`, `_hoe`, and `_spear` (`wooden=59`, `stone=131`, `copper=190`, `iron=250`, `golden=32`, `diamond=1561`, `netherite=2031`).
- **Standalone Items (`src/gameplay/item/durability.goose:67-79`)**: `bow` (`384`), `crossbow` (`465`), `trident` (`250`), `mace` (`500`), `shield` (`336`), `elytra` (`432`, stops at `max_d - 1` = `431` in `damage_stack`/`damage_tool`), `flint_and_steel` (`64`), `shears` (`238`), `fishing_rod` (`64`), `carrot_on_a_stick` (`25`), `warped_fungus_on_a_stick` (`100`), `brush` (`64`), and `wolf_armor` (`64`) all match Vanilla Java 26.3.
- **Unbreaking & Mending (`src/gameplay/item/durability.goose:97-208`)**: `unbreaking_damage_chance` (`1/(L+1)` tools, `0.6 + 0.4/(L+1)` armor), `damage_stack`, and `repair_with_mending` (`MENDING_DURABILITY_PER_XP = 2`, integer `repaired / 2` XP consumed matching `ExperienceOrb.durabilityToXp`) match Vanilla Java 26.3.
- **Fire Resistance (`src/gameplay/item/durability.goose:86-93`)**: `is_fire_resistant` matches `minecraft:netherite_*` (excluding `netherite_upgrade_smithing_template`) and `minecraft:ancient_debris`.

### 3. Food, Nutrition, Saturation & Consumables
- **Nutrition & Saturation (`src/gameplay/item/registry.goose:74-78, 93-96`)**: `is_food`, `always_edible`, `food_points`, and `food_saturation` delegate to `lw_block_table_26_3.c`.
- **Eat/Drink Durations & Side Effects (`src/gameplay/item/properties.goose:11-13, 166-195, 241-269`)**: `FOOD_EAT_TICKS_FAST = 16` (`dried_kelp`), `FOOD_EAT_TICKS_HONEY = 40` (`honey_bottle`), `FOOD_EAT_TICKS_NORMAL = 32` (`milk_bucket`, `potion`, `ominous_bottle`, standard foods), `is_cure_all_consumable`, `is_cure_poison_consumable`, `returns_glass_bottle_on_consume`, and all 46 `is_valid_potion_type` IDs match Vanilla Java 26.3.

### 4. Armor Values
- **Player Armor (`src/gameplay/item/registry.goose:71-73, 105-107`)**: `armor_points`, `armor_toughness`, and `armor_slot` delegate to `lw_block_table_26_3.c`.
- **Knockback Resistance (`src/gameplay/item/properties.goose:77-88`)**: `armor_knockback_resistance` returns `0.1` per Netherite player/horse/nautilus armor piece.
- **Animal Armor (`src/gameplay/item/properties.goose:91-116`)**: `animal_armor_defense` (`3/4/5/7/11/19` for leather/copper/iron/gold/diamond+wolf/netherite) and `animal_armor_toughness` (`2.0` diamond, `3.0` netherite) match Vanilla Java 26.3.

### 5. Tool Tiers & Weapon Attack Speeds
- **Tool Kind, Tier, Mine Speed, Attack Damage (`src/gameplay/item/registry.goose:66-69, 101-104`)**: Delegate to `lw_block_table_26_3.c`.
- **Attack Speeds (`src/gameplay/item/properties.goose:119-157`)**: `weapon_attack_speed` matches Vanilla Java 26.3 for swords (`1.6`), pickaxes (`1.2`), shovels (`1.0`), axes (`0.8`/`0.9`/`1.0`), hoes (`1.0`/`2.0`/`3.0`/`4.0`), spears (`wooden`..`netherite`), trident (`1.1`), and mace (`0.6`).

## Fixes Made
- None required in `src/gameplay/item*`; all audited formulas, tables, and predicates in `registry.goose`, `durability.goose`, and `properties.goose` match Vanilla Java 26.3.

## Verification Needs
- `goose build` and `goose test` were **not** run per task rules (`Do NOT run goose build, goose run, or server.jar`).
- Existing item tests (`tests/test_area07_items.goose`, `tests/test_area07_it123_enchants_items.goose`) should be run in CI to confirm continued green status, and the underlying generated C table `src/native/data/lw_block_table_26_3.c` (outside VP-CI02 ownership) is relied upon for per-item `max_stack`, `food_points`, `food_saturation`, `armor_points`, `tool_tier`, `mine_speed`, and `attack_damage`.
