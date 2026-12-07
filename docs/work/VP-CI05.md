# VP-CI05: Enchanting Vanilla Parity Audit & Fixes (`src/gameplay/enchant*`)

## Scope
Audited `src/gameplay/enchant.goose`, `src/gameplay/enchant/types.goose`, `src/gameplay/enchant/rules.goose`, `src/gameplay/enchant/formulas.goose`, and `src/gameplay/enchant/table.goose` against Vanilla Java 26.3 enchanting mechanics.

## Findings

### 1. Enchanting Table Bookshelf Power & Cost Calculation
- **Bookshelf cap & LCG (`src/gameplay/enchant/table.goose:16-56, 316-335`)**: `MAX_ENCHANT_BOOKSHELVES = 15`, `JavaRandom` (48-bit LCG `0x5DEECE66DL`, add `11`, rejection sampling in `java_random_next_int`), and `enchant_table_costs_java` match Vanilla Java 26.3 (`EnchantmentHelper.getEnchantmentCost`).
- **`item_enchantability` (`src/gameplay/enchant/table.goose:91-126`)**: Matches Vanilla Java 26.3 values across all materials including `copper` armor (`8`), `copper` tools/spear (`13`), `mace` (`15`), `turtle_helmet` (`9`), and `book`/`bow`/`crossbow`/`fishing_rod`/`trident` (`1`).
- **Discrepancy (Fixed)**: `enchant_table_costs` (`src/gameplay/enchant/table.goose:338`, legacy `rng&` helper) previously rolled `base` once and reused it across all 3 slots instead of rolling `base` independently per slot.
- **Note (Outside owned paths)**: Spatial 5x5x2 bookshelf block scanning is handled in `src/gameplay/container/` and `src/protocol/java/play_actions_enchant.goose`, not in `src/gameplay/enchant*`.

### 2. Enchantment Weights, Cost Ranges, Rolling & Conflicts
- **Conflicts (`src/gameplay/enchant/types.goose:216-263`)**: `are_compatible` matches Vanilla Java 26.3 exclusive sets (`mining`, `damage` including `IMPALING`/`DENSITY`/`BREACH`, `armor`, `bow`, `boots`, `crossbow`, and `riptide` allowing `LOYALTY` + `CHANNELING`).
- **Eligibility (`src/gameplay/enchant/table.goose:149-313`, `src/gameplay/enchant/rules.goose:84-169`)**: Treasure enchantments (`MENDING`, `FROST_WALKER`, `SOUL_SPEED`, `SWIFT_SNEAK`, `WIND_BURST`, `BINDING_CURSE`, `VANISHING_CURSE`) are excluded from table rolling (`!via_anvil`); anvil-only items (`shears`, `elytra`, `shield`, `compass`, skulls, etc.) and Spear (`LUNGE`) / Mace (`DENSITY`, `BREACH`, `WIND_BURST`) tags match Java 26.3.
- **Discrepancy (Fixed)**: `src/gameplay/enchant/table.goose` lacked enchantment weights, min/max modified-level cost ranges, and multi-enchantment table rolling. `roll_enchant` previously selected uniformly (`r.rand_int(pool_len)`) among all eligible enchantments.

### 3. Mending, Unbreaking & Protection Math
- **Protection & EPF (`src/gameplay/enchant/formulas.goose:158-199`)**: `protection_epf` (`1`/lvl, cap `4`), `feather_falling_epf` (`3`/lvl, cap `12`), specialized protection (`2`/lvl), `EPF_CAP = 20`, and `apply_epf_reduction` (`1.0 - epf / 25.0`, max 80%) match Vanilla Java 26.3.
- **Unbreaking (`src/gameplay/enchant/formulas.goose:202-210`)**: `unbreaking_prevents_damage` matches Vanilla `DigDurabilityEnchantment`: 60% base damage chance on armor (`0.4 * lvl / (lvl + 1)` prevention) and `lvl / (lvl + 1)` prevention on tools/weapons.
- **Mending (Read-only note, outside owned paths)**: Mending repair math resides in `src/gameplay/item/durability.goose:191-208` (`repair_with_mending`: 2 durability per 1 XP point). Note that `xp_used = repaired / 2` truncates when `cur_dmg` is odd (1 damage repaired consumes 0 XP).

## Fixes Made (`src/gameplay/enchant/table.goose`)
1. Updated `enchant_table_costs` to roll `base` independently for each of the 3 enchanting table slots.
2. Added `enchant_weight(ench_id)` with Vanilla Java 26.3 weights (`10`/`5`/`2`/`1`) for all 43 enchantments.
3. Added `enchant_min_cost(ench_id, lvl)` and `enchant_max_cost(ench_id, lvl)` for all 43 enchantments.
4. Added `select_enchantments_java(enchantment_seed, slot, cost, item_id)` implementing Vanilla Java 26.3 modified-level calculation, triangular factor, cost-range level selection, weighted picking, `(modifiedLevel + 1) / 50` bonus loop, and `minecraft:book` multi-enchantment trim.
5. Updated `roll_enchant(item_id, tier, r)` (preserving its existing signature) to use `enchant_weight` instead of uniform selection.

## Verification Needs
- `goose build` and `goose test` were **not** run per task rules (`Do NOT run goose build, goose run, or server.jar`).
- Run `goose test` on `tests/test_area06_cg2_enchant.goose`, `tests/test_area07_items.goose`, `tests/test_area07_it123_enchants_items.goose`, and `tests/test_gameplay.goose` to verify compilation and existing assertions, plus add unit tests covering `enchant_weight`, `enchant_min_cost`/`enchant_max_cost`, and `select_enchantments_java`.
