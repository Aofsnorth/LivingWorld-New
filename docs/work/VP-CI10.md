# VP-CI10: Block, Mob, and Structure Chest Loot Vanilla Java 26.3 Parity Audit

**Owned paths:** `src/gameplay/loot.goose`, `src/gameplay/container/structure_loot.goose`, `docs/work/VP-CI10.md`  
**Scope:** Block/mob/chest loot tables, Fortune/Silk Touch/Looting modifiers, and deterministic rolls.

---

## 1. Audit Findings (`file:line`)

### 1.1 Block Loot, Silk Touch & Fortune (`src/gameplay/loot.goose`) — **PASS**
- **Native 26.3 tables (`loot.goose:19-30`)**: Backed by `lw_block_table_26_3.c` (1,124 block entries + shears; 28 mob species), with basis-point probabilities (`LOOT_BPS_SCALE = 10000`) and exclusive-pool support (`LOOT_FLAG_EXCLUSIVE`).
- **Silk Touch (`loot.goose:231-283`)**:
  - Double slabs (`loot.goose:232-238`) always drop `2` single slabs regardless of Silk Touch.
  - Snow layers (`loot.goose:241-256`) drop `layers` snowballs without Silk Touch, or `1` `snow_block` (`layers >= 8`) / `layers` `snow` with Silk Touch.
  - Bee Nest (`loot.goose:258-265`) drops nothing without Silk Touch and `1` `bee_nest` with Silk Touch.
  - Monster Spawner (`loot.goose:267-270`) drops `15 + rand(15) + rand(15)` (`15..43` XP) and no item even with Silk Touch.
  - General Silk Touch (`loot.goose:276-282`) takes precedence over Fortune, returning `c_block_self_item(block_id)` and `0` XP.
- **Fortune (`loot.goose:155-219,285-335,361-376`, `src/gameplay/enchant/formulas.goose:126-140`)**:
  - Standard ore drops (`fortune_ore_multiplier`): uniform roll in `[-1, L]`, multiplier `max(0, roll) + 1` in `[1, L+1]`.
  - Special modes (`block_fortune_mode`): `1` redstone (`+[0..L]`), `2` glowstone (`+[0..L]`, cap `4`), `3` sea_lantern (`+[0..L]`, cap `5`), `4` melon (`+[0..L]`, cap `9`), `5` grass/fern (`+[0..2*L]`).
  - Leaf table scaling (`leaf_fortune_chance_bps`), gravel/gilded blackstone flint/gold (`gravel_flint_chance_bps`: `10% -> 14.29% -> 25% -> 100%`), and twisting/weeping vines (`vine_fortune_chance_bps`: `33% -> 55% -> 77% -> 100%`) match Vanilla Java.
  - Amethyst cluster (`loot.goose:361-376`): Pickaxe drops `4 * fortune_ore_multiplier` shards; non-pickaxe drops `2` without Fortune; Silk Touch yields the cluster.

### 1.2 Mob Loot, Looting & Kill Predicates (`src/gameplay/loot.goose`) — **PASS**
- **Looting (`loot.goose:406-449`, `src/gameplay/enchant/formulas.goose:142-155`)**:
  - Common-drop quantity bonus `uniform [0, L]` (`looting_bonus_count`) applied when `chance_bps >= 3300`, excluding Iron Golem (`kind_id == 9`) and Sheep `white_wool` (`kind_id == 2`) (`is_looting_exempt_mob_drop`).
  - Rare-drop chance bonus `+100 bps` (`+1%`) per level (`looting_rare_chance_bps`), capped at `10000`.
- **Vanilla 26.3 Predicates (`loot.goose:501-599`)**:
  - `eval_mob_loot_full` enforces `doMobLoot`, `killed_by_player` (zeroing Looting, XP, and player-kill-only drops like `blaze_rod`, `rabbit_foot`, `wither_skeleton_skull`, `phantom_membrane`, and Zombie/Husk/Drowned rare metal/crop drops while preserving Witch `spider_eye` and Iron Golem `iron_ingot`), `on_fire` food smelting (`smelt_food_item`), `should_drop_equipment` (`8.5% + 1%/level`, or `100%` if picked up), and `+1..3` XP per naturally spawned equipment piece.

### 1.3 Structure Chest Loot & Deterministic Rolls (`src/gameplay/container/structure_loot.goose`) — **PASS**
- **Deterministic PRNG (`structure_loot.goose:267-305`)**: `loot_rng_seed_dim(seed, dim, x, y, z)` derives a dimension-aware SplitMix64 seed (preserving Overworld `dim == 0` compatibility with `loot_rng_seed`).
- **Structure classification & weighted pools (`structure_loot.goose:178-265,455-659`)**: Covers all 12 structure chest kinds (`DESERT_PYRAMID` through `SHIPWRECK` + `DUNGEON` fallback); every `loot_rng_range(state, 0, N)` upper bound matches the exact sum of branch weights, and `loot_make_stack_id` clamps counts to `[1, max_stack]`.
- **Slot placement (`structure_loot.goose:661-678`)**: `populate_structure_chest_loot` rolls `4..9` stacks and Fisher-Yates shuffles `slot_order[0..26]` to place stacks into distinct slots deterministically.

---

## 2. Fixes Made

- None required — all audited mechanics in `src/gameplay/loot.goose` and `src/gameplay/container/structure_loot.goose` match Vanilla Java 26.3 parity.

---

## 3. Verification Needs

- Existing deterministic tests (`tests/test_area07_items.goose`, `tests/test_area08_mobs.goose`, `tests/test_gameplay.goose`, `tests/test_registries.goose`) cover block/mob loot, Silk Touch, Fortune, and Looting; run the full `goose` test suite in the build/verification phase.
