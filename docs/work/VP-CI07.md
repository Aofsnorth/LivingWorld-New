# VP-CI07: Brewing Stand & Block Entities Vanilla Java 26.3 Audit

## Scope & Ownership
- **Owned paths:** `src/gameplay/container/workstation_brewing.goose`, `src/gameplay/container/block_entities.goose`, `docs/work/VP-CI07.md`.
- **Fixes applied:** None in code (core timing, fuel, 46-potion registry, and shulker/comparator rules match Vanilla Java 26.3; edge-case recipe differences below are flagged for test-verified review since `goose build` / tests could not be run).

---

## 1. Brewing Stand (`src/gameplay/container/workstation_brewing.goose`)
- **Timing & Fuel (Parity OK):**
  - `BREW_TIME_TICKS = 400` (`:14`) and `BLAZE_POWDER_FUEL_USES = 20` (`:15`) match Vanilla Java 26.3.
  - `tick_brewing_stand` (`:405-445`) refuels 20 uses from `minecraft:blaze_powder` when `fuel_uses <= 0`, resets `brew_ticks = 0` when unpowered/unbrewable, and consumes 1 ingredient + 1 fuel use at 400 ticks.
  - `brewing_comparator_signal` (`:378-396`) uses the exact 5-slot `floor(1 + (total_fill / 5.0) * 14.0)` formula.
- **Potion Registry & Effects (Parity OK):**
  - `POTION_REGISTRY_COUNT = 46` (`0..45`, `:16`, `:44-199`) covers all 46 Vanilla 26.3 `minecraft:potion` entries including `wind_charged`, `weaving`, `oozing`, and `infested`.
  - `potion_effect_spec` (`:226-272`) and `potion_duration_scaled` (`:211-223`) match Vanilla base durations/amplifiers, `1/4` lingering scaling, and `1/8` tipped arrow scaling.
- **Discrepancies / Edge Cases Found:**
  1. **`fermented_spider_eye` on amplified/extended variants (`workstation_brewing.goose:356-367`):**
     - Lines `:358-362` allow `strong_swiftness` / `strong_leaping` (`amplified = true`) to brew into base `slowness` (`out.amplified = false`, noted by an inline comment), whereas Vanilla Java `PotionBrewing` only registers `swiftness`/`long_swiftness` and `leaping`/`long_leaping`.
     - Lines `:363-367` allow `long_poison` (`extended = true`) to brew into base `harming` (`out.extended = false`), whereas Vanilla Java only registers `poison` and `strong_poison` with `fermented_spider_eye`.
  2. **`dragon_breath` remainder when stacked (`workstation_brewing.goose:429-442`):**
     - When `b.ingredient.count <= 1`, `minecraft:dragon_breath` leaves a `minecraft:glass_bottle` in the ingredient slot (`:430-436`). When `b.ingredient.count > 1`, `b.ingredient.count--` (`:441`) does not emit a `glass_bottle` drop because `tick_brewing_stand` has no world-drop return channel.

## 2. Block Entities (`src/gameplay/container/block_entities.goose`)
- **Shulker Box & Comparator Output (Parity OK):**
  - `is_shulker_box_item` (`:17-22`) and `shulker_can_insert` (`:25-28`) reject `ITEM_AIR` and all `shulker_box` / `*_shulker_box` items from nesting.
  - `container_comparator_signal` (`:31-48`), `lectern_comparator_signal` (`:80-89`), `chiseled_bookshelf_comparator` (`:348-351`), `cauldron_comparator_signal` (`:354-358`), and `decorated_pot_comparator_signal` (`:361-364`) match Vanilla Java 26.3 formulas.
  - `CAMPFIRE_COOK_TICKS = 600` (`:124`) and `CAMPFIRE_COOLDOWN_STEP = 2` (`:171`) match Vanilla 30s cook / 2t cooldown.
- **Discrepancy / Coverage Note:**
  - `jukebox_disc_comparator_signal` (`:52-77`) maps discs `13`..`creator` (`1..15`) and defaults any other `minecraft:music_disc_*` (`:73`) to `15` (newer discs like `tears` or `lava_chicken` would return `15` instead of their specific Vanilla comparator levels if added to item registry).
- **Out-of-Ownership Locations (Audited by Reference Only):**
  - **Hoppers (8t transfer):** Implemented in `src/gameplay/container/hopper.goose:18` (`HOPPER_TRANSFER_COOLDOWN = 8`), outside CI07's owned paths.
  - **Dispensers/Droppers & Chests/Double Chests:** Data structs live in `src/gameplay/container/types.goose`, chest persistence in `workstations.goose` / `codec_v3.goose`, and dispenser 4t firing in `src/world/redstone/devices_io.goose` (all outside CI07's owned paths).

---

## Verification Needs (Not Run per Rules)
- `goose build`, `goose run`, and `server.jar` were **not** run per task rules.
- Verify with the container test suite whether existing tests expect `strong_swiftness`/`strong_leaping` -> `slowness` (`workstation_brewing.goose:360`) before restricting `fermented_spider_eye` strictly to Vanilla Java `PotionBrewing` pairs.
