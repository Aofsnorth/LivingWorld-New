# VP-MB02: Passive Mobs, Breeding, Taming, Sitting & Healing Parity Audit

**Owned paths:** `src/entity/mob/passive_taming.goose`, `docs/work/VP-MB02.md`  
**Read-only references:** `src/entity/mob/types.goose`, `src/entity/mob/lifecycle.goose`, `src/entity/mob/registry_defs.goose`, `src/entity/mob/brain.goose`, `src/entity/mob/brain_goals.goose`, `src/protocol/java/play_actions_vehicles.goose`, `src/protocol/bedrock/play_combat.goose`, `tests/test_area08_mobs.goose`  
**Vanilla Oracle (static inspection only; `server.jar` not executed):** `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`javap -c -p -constants`) and `.cache/mc-26.3/generated/data/minecraft/` item/biome tags and shearing loot tables.

---

## 1. Audit Findings (`file:line`)

### 1.1 Owned File (`src/entity/mob/passive_taming.goose`)

| Area | Original Location | Finding | Vanilla Java 26.3 Evidence | Status |
|---|---|---|---|---|
| Sheep shearing & wool regrow | `passive_taming.goose:10-20` | `1 + rand_int(3)` (`1..3` wool), clears `sheared` flag on regrow | `loot_table/shearing/sheep/white.json` uniform `min: 1, max: 3` | **PASS** |
| Milking species | `passive_taming.goose:22-25` | `can_milk_species` gates `!is_baby && species_id == MOB_COW` (legacy 30-species table lacks Mooshroom/Goat IDs) | `AbstractCow.mobInteract` (`cow`, `mooshroom`) & `Goat.mobInteract` (`!isBaby()`) | **EXTENDED** (`can_milk_mob_name`) |
| Wolf HP & tame chance | `passive_taming.goose:28-55` | Wild `8.0`, tamed `40.0`, `1/3` chance (`rand_int(3) == 0`), orders sit on tame | `Wolf.START_HEALTH = 8.0f`, `TAME_HEALTH = 40.0f`, `Wolf.tryToTame` (`nextInt(3) == 0`, `setOrderedToSit(true)`) | **PASS** |
| Wolf armor durability & repair unit | `passive_taming.goose:30-31` | Max `64`, repair `+8` (`armadillo_scute`) | `ArmorMaterials.ARMADILLO_SCUTE` (`4`) × `ArmorType.BODY` (`16`) = `64`; `Wolf.ARMOR_REPAIR_UNIT = 0.125f` (`(int)(64 * 0.125f) = 8`) | **PASS** |
| **Wolf armor damage rounding** | `passive_taming.goose:66-67` | Truncated `amount as i32` (e.g., `1.5 -> 1`, `63.1 -> 63`) instead of ceiling | `Wolf.actuallyHurt` offset 39: `Mth.ceil(damage)` passed to `hurtAndBreak` (100% absorbed, no overflow on break) | **FIXED** |
| **Wolf armor repair sit gate** | `passive_taming.goose:82-94` | Allowed repair while standing; no owner-gated helper | `Wolf.mobInteract` offsets 165 & 180 require `isInSittingPose()` and `isOwnedBy(player)` | **FIXED** |
| **Wolf food, healing & sit toggle** | Missing in `passive_taming.goose` | No wolf food table, healing (`2.0 * nutrition`), or owner-only sit toggle | `tags/item/wolf_food.json` (18 items: 11 `#minecraft:meat` + 7 fish/rabbit_stew), `Foods.java`, `Wolf.mobInteract` offsets 15–42 (`feed(..., 2.0f, 2.0f)`, **no** `isOwnedBy` check on healing) & 279–298 (owner-only sit) | **FIXED** (added) |
| **Cat taming, healing & sitting** | Missing (claimed in header `:2`) | No Cat struct, food check, `1/3` tame chance, healing, or sit toggle | `Cat.createAttributes` (`10.0` HP unchanged on tame), `Cat.tryToTame` (`nextInt(3) == 0`, orders sit), `tags/item/cat_food.json` (`cod`, `salmon`), `Cat.mobInteract` offsets 15–164 (**owner-gated** `feed(..., 1.0f, 1.0f)` = `2.0` HP, owner-only sit), 11 `cat_variant/*.json` | **FIXED** (added) |
| **Parrot taming, poison & sitting** | Missing (claimed in header `:2`) | No Parrot struct, `1/10` tame chance, seed/cookie tags, or non-flying sit toggle | `Parrot.createAttributes` (`6.0` HP), `Parrot.mobInteract` offsets 104 (`nextInt(10) == 0`, does **not** sit on tame), 171–207 (`cookie`: 900t Poison + `Float.MAX_VALUE` lethal damage), 215–259 (owner-only sit only while `!isFlying()`), `parrot_food.json` (6 seeds) | **FIXED** (added) |
| Horse / Donkey / Mule temper | `passive_taming.goose:97-115` | `rand_int(100) < temper`, else `temper = min(100, temper + 5)` | `AbstractHorse.getMaxTemper() = 100`; `RunAroundLikeCrazyGoal.tick()` (`nextInt(maxTemper) < temper`, else `modifyTemper(5)`) | **PASS** (+ Llama `maxTemper = 30` & `horse_food_stats` added) |
| Breeding foods & baby 10% reduction | Missing in `passive_taming.goose` | No canonical 26.3 breed food lookup or `AgeableMob` speedup helper; `Sniffer` 48000t baby growth missing | `tags/item/*_food.json`; `AgeableMob.BABY_START_AGE = -24000`, `Sniffer.SNIFFER_BABY_START_AGE = -48000`, `AgeableMob.getSpeedUpSecondsWhenFeeding(rem) = (int)((rem / 20) * 0.1f)` × `20` | **FIXED** (added) |
| **Allay delivery cooldown** | `passive_taming.goose:119` | `ALLAY_DELIVERY_COOLDOWN = 48` (confused with `FOLLOW_RANGE = 48.0f`) | `AllayAi.ITEM_PICKUP_COOLDOWN_DURATION = 60` (`AllayAi.initIdleActivity` offset 38 passed to `GoAndGiveItemsToTarget`) | **FIXED** (`60`) |
| Allay duplication cooldown | `passive_taming.goose:120` | `ALLAY_DUPLICATE_COOLDOWN = 6000` | `Allay.DUPLICATION_COOLDOWN_TICKS = 6000` (`duplicates_allays.json`: `amethyst_shard`) | **PASS** |
| **Armadillo scute max timer** | `passive_taming.goose:121-122` | `ARMADILLO_SCUTE_MAX = 10800` (9 min) instead of 10 min | `Armadillo.pickNextScuteDropTime()`: `nextInt(20 * 60 * 5) + 20 * 60 * 5` = `6000 + nextInt(6000)` -> `[6000, 11999]` | **FIXED** (`11999`) |
| **Armadillo brush & shed gates** | `passive_taming.goose:140-158` | `brush_armadillo` lacked baby rejection; `tick_armadillo_scute` paused while `rolled_up` and lacked baby rejection | `Armadillo.brushOffScute()` offset 1 returns `false` if `isBaby()`; `Armadillo.customServerAiStep()` offsets 45–138 decrement `scuteTime` even while rolled up (`isScared()`) and gate drop on `LivingEntity.shouldDropLoot()` (`!isBaby() && MOB_DROPS`) | **FIXED** |
| Axolotl / Sniffer / Camel constants | `passive_taming.goose:118,123-126` | `AXOLOTL_PLAY_DEAD_TICKS = 200`, `SNIFFER_DIG_COOLDOWN = 9600`, `CAMEL_MAX_HP = 32.0`, `CAMEL_DASH_COOLDOWN = 55`, `CAMEL_MAX_RIDERS = 2` | `Axolotl.TOTAL_PLAYDEAD_TIME = 200`, `SnifferAi.SNIFFING_COOLDOWN_TICKS = 9600`, `Camel.createAttributes` (`32.0d`), `Camel.DASH_COOLDOWN_TICKS = 55` | **PASS** |
| Frog biome variants | `passive_taming.goose:134-138` | Uses temperature cutoffs (`>= 0.85` Warm, `<= 0.15` Cold) | Java 26.3 `frog_variant/*.json` uses biome tags (`#minecraft:spawns_warm_variant_frogs`, `#minecraft:spawns_cold_variant_frogs`). Kept `frog_variant_for_temp` intact to preserve `tests/test_area08_mobs.goose:1219-1221`. | **NOTE** |

### 1.2 Shared Breeding Constants & Out-of-Scope Cross-File Gaps (NOT Edited)

Reused constants already matching Vanilla Java 26.3:
- `src/entity/mob/types.goose:108-110`: `LOVE_DURATION_TICKS = 600` (`Animal.setInLove` offset 1), `BABY_GROWTH_TICKS = 24000` (`AgeableMob.BABY_START_AGE = -24000`), `BREEDING_COOLDOWN_TICKS = 6000` (`Animal.PARENT_AGE_AFTER_BREEDING = 6000`) — **PASS**.

Discrepancies observed in **unowned** files (logged for sibling WPs; untouched per ownership rules):
1. **`VP-MB01` (`src/entity/mob/lifecycle.goose:261-265`)**: `is_breed_food` for `MOB_CHICKEN` is missing `minecraft:torchflower_seeds` and `minecraft:pitcher_pod` (present in `chicken_food.json`).
2. **`VP-MB01` (`src/entity/mob/lifecycle.goose:275-277`)**: `feed_mob` baby acceleration uses `rem / 10` (min `1`) instead of whole-second truncation `((rem / 20) / 10) * 20` (`baby_feed_speedup_ticks` now available in `passive_taming.goose:45`).
3. **`VP-MB01` (`src/entity/mob/lifecycle.goose:289-365`)**:
   - `is_horse_food` / `feed_horse` is missing `minecraft:carrot` (`heal = 3.0`, `ageUp = 60s / 1200t`, `temper = +3`).
   - `hay_block` grants `temper_add = 5` at `:346`, whereas Vanilla `AbstractHorse.handleEating` (offsets 58–77) grants `temper_add = 0`.
   - `feed_horse` baby acceleration uses `rem / 10` instead of fixed per-food `ageUp(seconds)` (`wheat` 400t, `sugar` 600t, `apple`/`carrot`/`golden_carrot` 1200t, `hay_block` 3600t, `golden_apple`/`enchanted_golden_apple` 4800t; `horse_food_stats` now available in `passive_taming.goose:294`).
4. **`VP-MB01` / registry (`src/entity/mob/registry_defs.goose:211-235`)**: `MOB_WOLF` and `MOB_BEE` leave `food_item` empty, so `feed_mob` cannot feed/breed them yet.
5. **`VP-MB09` (`src/entity/mob/brain.goose:70-79`)**: Un-tamed horse riding runs the temper check every 20 ticks (`ai_tick % 20 == 0`) without ejecting the rider on failure, whereas Vanilla `RunAroundLikeCrazyGoal.tick()` runs `nextInt(adjustedTickDelay(50)) == 0` and ejects/bucks on failure.
6. **`VP-NET04` / Bedrock (`src/protocol/java/play_actions_vehicles.goose:144,167`, `src/protocol/bedrock/play_combat.goose:551`)**: Immediately sets `m.tamed = true` on horse saddle/mount instead of gating via temper roll.

---

## 2. Fixes Made (`src/entity/mob/passive_taming.goose`)

All changes preserve existing exported symbols, signatures, and struct defaults (`459` lines total, well under the 2,000-line cap; reuses existing `import std; import math;` and `mob` namespace constants):

- **`strip_mc_namespace` (`:9-12`) & `can_milk_mob_name` (`:33-37`)**: Normalizes optional `minecraft:` prefix; adds vanilla name check for `cow`, `mooshroom`, and `goat`.
- **Breeding / baby growth (`:41-50`)**: Added `SNIFFER_BABY_GROWTH_TICKS = 48000` and `baby_feed_speedup_ticks(remaining_ticks)` implementing `((remaining_ticks / 20) / 10) * 20`.
- **Wolf fixes & parity helpers (`:53-167`)**:
  - `damage_tamed_wolf` (`:133`): Fixed durability loss from `amount as i32` to `ceil(amount as f64) as i32` (`Mth.ceil`).
  - `repair_wolf_armor` (`:149-161`): Added `!w.sitting` guard matching `Wolf.mobInteract` `isInSittingPose()` (compatible with `tests/test_area08_mobs.goose:1214` where `w.sitting == true`).
  - Added `WOLF_TAME_CHANCE_DENOM = 3`, `wolf_food_heal_amount` (all 18 `#minecraft:wolf_food` items at `2.0 * nutrition`), `is_wolf_food`, `heal_tamed_wolf` (any player), `toggle_wolf_sitting` (owner-only), and `repair_wolf_armor_by_owner` (owner-only + sitting).
- **Cat parity (`:170-221`)**: Added `CAT_MAX_HP = 10.0`, `CAT_TAME_CHANCE_DENOM = 3`, `CAT_VARIANT_COUNT = 11`, `TamedCat`, `cat_food_heal_amount` (`cod`/`salmon` = `2.0` HP), `is_cat_food`, `try_tame_cat` (`1/3` chance, orders sit), `heal_tamed_cat` (owner-only), and `toggle_cat_sitting` (owner-only).
- **Parrot parity (`:224-270`)**: Added `PARROT_MAX_HP = 6.0`, `PARROT_TAME_CHANCE_DENOM = 10`, `PARROT_COOKIE_POISON_TICKS = 900`, `TamedParrot`, `is_parrot_food` (6 seeds), `is_parrot_poisonous_food` (`cookie`), `try_tame_parrot` (`1/10` chance, does **not** sit on tame), and `toggle_parrot_sitting` (owner-only, rejected when `flying`).
- **Horse / Llama & Breeding Food Lookup (`:273-412`)**: Added `HORSE_MAX_TEMPER = 100`, `HORSE_MOUNT_TEMPER_STEP = 5`, `LLAMA_MAX_TEMPER = 30`, `HorseFoodStats`, `horse_food_stats` (exact `AbstractHorse.handleEating` heal/ageUp/temper/breed flags including `carrot` and `hay_block` `temper_add = 0`), `try_tame_llama_mount`, and tag-backed `is_vanilla_breed_food` (covering 20 breedable species including all 29 `#minecraft:bee_food` flowers).
- **Specialty passive mob fixes (`:416-459`)**:
  - `ALLAY_DELIVERY_COOLDOWN`: `48 -> 60` (`:416`).
  - `ARMADILLO_SCUTE_MAX`: `10800 -> 11999` (`:419`, yielding `6000 + rand_int(6000)` = `[6000, 11999]`).
  - `ArmadilloState` (`:437-441`): Added defaulted `is_baby: bool = false`.
  - `brush_armadillo` (`:444-448`): Returns `false` when `a.is_baby`.
  - `tick_armadillo_scute` (`:452-459`): Removed erroneous `if a.rolled_up { return false; }` early return; gates scute drop/reset on `!a.is_baby`.

---

## 3. Verification Needs

Per worker rules, `goose build`, `goose run`, and `server.jar` were **not** executed in this lane. Static checks completed:
- Brace/paren/bracket/string balance on `src/entity/mob/passive_taming.goose`: **PASS** (`FINAL b=0 p=0 k=0`, 459 lines).
- Cross-namespace symbol collision check (`rg` across `src/` and `tests/`): **PASS** (0 collisions).
- Bytecode & item-tag verification against `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`javap`) and `.cache/mc-26.3/generated/data/minecraft/`.

Orchestrator verification queue:
1. Run `goose build` and the Goose test suite, specifically `tests/test_area08_mobs.goose` (`test_mb5_mb6_passive_shearing_milking_taming` and `try_tame_wolf_in_store`).
2. Add unit assertions (in a follow-up test edit outside `VP-MB02` ownership) covering:
   - `damage_tamed_wolf` fractional ceiling (`1.5 -> 2`, `63.1 -> 64` break).
   - `repair_wolf_armor` rejected when `!w.sitting`; `repair_wolf_armor_by_owner` rejected for non-owner.
   - `wolf_food_heal_amount` (18 items, `2 * nutrition`), `heal_tamed_wolf` (any player), `try_tame_cat` (`1/3`, sits, owner-only `2.0` HP heal), `try_tame_parrot` (`1/10`, does not sit, `toggle_parrot_sitting` rejected while `flying`, `cookie` poisonous).
   - `baby_feed_speedup_ticks` (`24000 -> 2400`, `250 -> 20`, `199 -> 0`).
   - `horse_food_stats` (`carrot` valid, `hay_block` `temper_add == 0`, fixed `age_up_ticks`) and `try_tame_llama_mount` (cap `30`).
   - `ALLAY_DELIVERY_COOLDOWN == 60`, `ARMADILLO_SCUTE_MAX == 11999`, `brush_armadillo` & `tick_armadillo_scute` baby rejection + rolled-up shedding.
3. Coordinate with `VP-MB01`, `VP-MB09`, and `VP-NET04` to wire `lifecycle.goose`, `brain.goose`, and mount packet handlers to these helpers.
