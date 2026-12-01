# S4-W8 — IT1–IT3 Enchantments, Durability & Armor/Attributes Oracle

- **Subagent**: S4-W8 (`wp/s4-w8-it123-enchants`, worktree `.cache/worktrees/s4_w8_it123_enchants`, base `main @ ae2416e`)
- **Owned Paths Modified**:
  - `src/gameplay/enchant/rules.goose`
  - `src/gameplay/item.goose`
  - `tests/test_area07_it123_enchants_items.goose`
  - `docs/work/S4_W8_it123_enchants.md`
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)

## 1. Oracle Audit & Closed Diffs

Audited all 43 enchantment JSONs (`.cache/mc-26.3/generated/data/minecraft/enchantment/*.json`), `#minecraft:enchantable/*` & `#minecraft:exclusive_set/*` tags, and all 1,658 item component reports (`.cache/mc-26.3/generated/reports/minecraft/components/item/*.json`) against `src/gameplay/enchant/**` and `src/gameplay/item.goose`:

### IT1 — Enchantment Effects, Applicability & Enchantability (`src/gameplay/enchant/rules.goose`)
- **Copper armor enchantability**: Fixed `item_enchantability()` for `copper_helmet/chestplate/leggings/boots` from `13` → `8` (matching Java 26.3 `minecraft:enchantable`; copper tools/spears remain `13`).
- **Non-gear prefix leak in `item_enchantability()`**: Restricted material-prefix matching to tiered tools/weapons (`_sword`, `_pickaxe`, `_axe`, `_shovel`, `_hoe`, `_spear`) so non-enchantable items (`copper_ingot`, `stone_bricks`, `golden_apple`, `iron_ingot`, `netherite_ingot`, etc.) return `0` instead of non-zero.
- **Enchantment applicability (`is_applicable_to_item`)**:
  - Added `*_spear` to `ENCH_SHARPNESS` (`#minecraft:enchantable/sharp_weapon`) and `ENCH_SMITE` / `ENCH_BANE_OF_ARTHROPODS` (`#minecraft:enchantable/weapon`).
  - Excluded `minecraft:wolf_armor` from `ENCH_UNBREAKING`, `ENCH_MENDING`, and `ENCH_VANISHING_CURSE` (`wolf_armor` has `max_damage=64` but is not in `#minecraft:enchantable/durability`).
  - Added `#minecraft:skulls` (`player_head`, `creeper_head`, `zombie_head`, `skeleton_skull`, `wither_skeleton_skull`, `dragon_head`, `piglin_head`) to `ENCH_BINDING_CURSE` (`#minecraft:enchantable/equippable`) and `ENCH_VANISHING_CURSE` (`#minecraft:enchantable/vanishing`).
  - Anchored `is_armor` on `item::armor_slot(item_id) > 0` (exact 29 player armor pieces including `turtle_helmet`).
- **Spear Lunge formulas**: Added `lunge_impulse(lvl)` (`0.458 * lvl`) and `lunge_exhaustion(lvl)` (`4.0 * lvl`) from Java 26.3 `lunge.json`.
- **Verified formulas (0 diffs)**: `density_bonus`, `breach_armor_reduction`, `sweeping_edge_ratio`, `fire_aspect_burn_ticks`, `power_arrow_bonus`, `quick_charge_ticks`, `swift_sneak_factor`, `thorns_proc_chance`, `impaling_bonus`, `unbreaking_prevents_damage`, and all 43 `max_level` + 7 `exclusive_set` rules in `types.goose`.

### IT2 — Durability & Tool Mechanics (`src/gameplay/item.goose`)
- **Verified all 84 `minecraft:max_damage` items (0 diffs)**: Includes copper tier (`190` tools/weapons/spear; `121/176/165/143` armor), `mace` (`500`), `wolf_armor` (`64`), `brush` (`64`), `turtle_helmet` (`275`), `elytra` (`432`), `shield` (`336`), `trident` (`250`), and all `*_spear` tiers.
- **Fire resistance (`is_fire_resistant`)**: Excluded `minecraft:netherite_upgrade_smithing_template`, which is not in Java 26.3 `damage_resistant` (`#minecraft:is_fire`).
- **Unbreaking & Mending**: Verified `unbreaking_damage_chance` (`1/(L+1)` tools, `0.6 + 0.4/(L+1)` armor) and `repair_with_mending` (2 durability per 1 XP).

### IT3 — Armor, Weapon Attack Speeds & Attributes (`src/gameplay/item.goose`)
- **Copper axe attack speed**: Fixed `weapon_attack_speed("minecraft:copper_axe")` from `0.9` → `0.8` (Java 26.3 modifier `-3.2`, matching wooden/stone axes; only `iron_axe` is `0.9`).
- **Spear attack speeds**: Added exact Java 26.3 `4.0 + modifier` values for all 7 spears (`wooden_spear` `1.5385`, `stone_spear` `1.3333`, `copper_spear` `1.1765`, `iron_spear`/`golden_spear` `1.0526`, `diamond_spear` `0.9524`, `netherite_spear` `0.8696`).
- **Netherite knockback resistance**: Extended `armor_knockback_resistance` (`0.1`) to include `minecraft:netherite_horse_armor` and `minecraft:netherite_nautilus_armor` in addition to Netherite player armor.
- **Body-slot animal armor attributes**: Added `animal_armor_defense()` (`wolf_armor` `11.0`, horse/nautilus armor `3.0..19.0`) and `animal_armor_toughness()` (`diamond_*` `2.0`, `netherite_*` `3.0`).
- **Attribute stacking**: Verified `compute_attribute_value(base, add, mult_base, prod_mult_total)`.

## 2. Live Java 26.3 Paired Oracle Difftest

- **Scenario file**: `.cache/tmp/s4_w8/it123_live.json` (3 scenarios: `it1_enchantment_effects_live`, `it2_durability_tools_copper_mace_wolf_armor`, `it3_armor_attributes_weapons`)
- **Command**: `python tools/difftest/difftest.py --scenario .cache/tmp/s4_w8/it123_live.json --mode both --use-oracle --oracle-jar .cache/mc-26.3/server.jar --lw-bin livingworld.exe --lw-port 23710 --vanilla-port 23711 --bedrock-port 23712`
- **Oracle JAR SHA-1**: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`
- **LivingWorld Binary SHA-256**: `c84c9f396c00508932b31c2e4dd04d51b4cebcd220afa5d3b4f405be2a3c7cce`
- **Result**: **`3/3` scenarios passed, `0` diffs** (`exitCode=0`).

## 3. Verification Gate Results

All 5 mandatory Goose commands + `check_deps.py` + `tests/test_area07_it123_enchants_items.goose` passed with zero errors and zero warnings in `.cache/worktrees/s4_w8_it123_enchants` (`GOOSE_HOME=D:\LivingWorld-New\.cache\goose_home\s4_w8`):
1. `goose format --check src tests tools livingworld.goose` — PASS
2. `goose check livingworld.goose` — PASS
3. `goose check tests/run_tests.goose` — PASS
4. `goose run tests/run_tests.goose` — PASS (`=== ALL TESTS PASSED ===`) + `goose run tests/test_area07_it123_enchants_items.goose` — PASS
5. `goose build -o livingworld.exe livingworld.goose` — PASS
6. `python tools/cli/check_deps.py` — PASS (256 files, 1368 edges, 0 violations, 0 cycles)

## 4. Open Interface Change Requests (ICRs — Outside Owned Paths)

1. **ICR-S4W8-01 (`src/command/cmd_player.goose`)**: `enchant_max_level()` is missing `"lunge"` (max level `3` in Java 26.3) and duplicates `enchant::max_level()`. Recommend delegating `/enchant` validation directly to `enchant::id_by_name()`, `enchant::max_level()`, and `enchant::is_applicable_to_item()`.
2. **ICR-S4W8-02 (`tools/codegen/gen_registries.py` / `src/native/data/lw_block_table_26_3.c`)**: `k_item_meta` currently stores `attack_dmg_x10 = 10` (`1.0`) for `stone/copper/iron/diamond/netherite_spear` (Java 26.3: `2.0/2.0/3.0/4.0/5.0`) and `armor_points = 0` for body-slot animal armor (`wolf_armor`, `*_horse_armor`, `*_nautilus_armor`). Worked around in `item::animal_armor_defense/toughness` without altering player-armor slot semantics.
3. **ICR-S4W8-03 (`src/command/advancement.goose` / `src/command/cmd_player.goose`)**: Live Java 26.3 oracle awards the "Cover Me in Debris" advancement (+100 XP) when `/give` grants a full set of Netherite armor; LivingWorld does not yet trigger inventory-changed advancement XP rewards on `/give`.
