# WP BP4+BP5 — Random Ticks: Crops, Plants, Farmland, Saplings & Copper Oxidation

- **Branch**: `wp/s3-bp4` (base `836d04f`)
- **Owned Paths**:
  - `src/world/randomticks/growth.goose`
  - `tests/test_bp4_bp5_crops.goose`
  - `tools/difftest/scenarios/bp4_bp5_crops.json`
  - `docs/work/BP4_BP5.md`
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, zero hardcoded raw block IDs).

## 1. Parity Audit (Before vs After)

| Mechanic | Previous State (`tick.goose` / `growth.goose`) | Java 26.3 Parity Implemented (`growth.goose`) |
|---|---|---|
| `CropBlock.getGrowthSpeed` | Flat `1/2` (wet) or `1/6` (dry) chance; ignored 3x3 farmland & row penalties | Exact `crop_growth_speed`: base `1.0`, 3x3 farmland below (`1.0` dry / `3.0` wet, non-center `/4.0`), N/S+E/W or diagonal same-crop `/2.0`, `crop_growth_bound = floor(25.0 / f) + 1`, `nextInt(bound) == 0` |
| Beetroots | Same roll rate as wheat | `2/3` pre-roll (`rand_int(3) == 0` skips), `max_age = 3` |
| Melon & Pumpkin Stems | Not implemented | `age=0..7` using `crop_growth_speed`; at `age=7` spawns `minecraft:melon` / `minecraft:pumpkin` onto valid fruit soil and converts to `attached_*_stem[facing=...]` |
| Crop Light Gate | Checked `max(light(pos), light(pos+1))` | `effective_light(w, x, y, z) >= 9` for crops/stems; `effective_light(w, x, y + 1, z) >= 9` for saplings, bamboo, sweet berries |
| Farmland | Hydration/drying only in `tick.goose`; no stem protection, solid-above check, or trampling | `tick_farmland` (4-block water radius + rain sky check, 7->0->dirt, protects crops & stems, solid-above -> dirt) + `trample_farmland` (`fall_distance > 0.5`, `mob_griefing`) |
| Sugar Cane & Cactus | `rand_int(4) == 0` instant growth (ignored `age=0..15`) | Exact 16-tick `age=0..15` counter; grows `y+1` on `age=15` and resets `y` to `age=0`; max height `3`; cactus crowding guard |
| Bamboo | Not implemented | `tick_bamboo_sapling` (`1/3`, light `>= 9`) and `tick_bamboo` (`stage=0`, `1/3`, light `>= 9`, height `12..16`, `leaves` none/small/large + stalk thickness `age=0->1`) |
| Nether Wart | Not implemented | `tick_nether_wart`: `age=0..3`, `1/10` chance, no light requirement |
| Cocoa | Not implemented | `tick_cocoa`: `age=0..2`, `1/5` chance, preserves `facing` property |
| Sweet Berry Bush | Not implemented | `tick_sweet_berry_bush`: `age=0..3`, `1/5` chance, `light(y+1) >= 9` |
| Saplings | Inlined in `tick.goose` | `tick_sapling`: `light(y+1) >= 9`, `1/7` chance, `stage=0 -> stage=1 -> try_grow_sapling_tree` |
| Copper Oxidation | Not implemented | `copper_oxidation_stage`, `next_copper_oxidation_state` (preserves state props, excludes `waxed_*` / ore / torch), `copper_oxidation_chance` (4-block Manhattan scan, less-oxidized blocks oxidation, `f^2 * (stage==0 ? 0.75 : 1.0)`), `tick_copper_oxidation` (`64/1125` pre-roll) |

## 2. Interface Change Requests (ICRs)

Because `src/world/randomticks/tick.goose` and `src/world/randomticks/helpers.goose` are owned by `wp/s3-bp5`/BP6, the following wiring hooks are logged as ICRs:

1. **ICR-BP4-01 (`src/world/randomticks/tick.goose`)**: In `tick_block_collect_drops`, replace the legacy inline branches for farmland (`blocks::FARMLAND..+7`), sugar cane/cactus (`is_sugar_cane_state`/`is_cactus_state`), crops (`is_crop_name`), and saplings (`is_growable_sapling`) with a single delegation call:
   ```goose
   if tick_growth_block(w, r, x, y, z) { return; }
   ```
   (Placed after grass/mycelium, leaves, water/ice/snow checks and before fire/mushroom checks; note that existing `test_area04_block_physics.goose` sugar cane test ticks 40 times — 16 ticks per segment = 32 ticks for height 3, so it stays green.)
2. **ICR-BP4-02 (`src/entity/player/*` / `src/entity/mob/*` fall landing)**: Wire entity fall-landing on `blocks::FARMLAND..+7` to call `randomticks::trample_farmland(w, r, bx, by, bz, fall_distance, mob_griefing)` using the `mobGriefing` gamerule for non-player mobs (`true` for players).
3. **ICR-BP4-03 (`tests/run_tests.goose`)**: Register `test_bp4_bp5_crops` (or keep as standalone parity suite) once `wp/s3-bp4` merges to `main`.

## 3. Verification Gates

Run inside `.cache/wt_active/BP4_BP5` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\BP4_BP5\goose_home`:
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS
- `goose check tests/run_tests.goose` — PASS
- `goose run tests/run_tests.goose` — PASS
- `goose build -o livingworld.exe livingworld.goose` — PASS (`livingworld.exe` built cleanly, removed pre-commit)
- `goose check tests/test_bp4_bp5_crops.goose && goose run tests/test_bp4_bp5_crops.goose` — PASS
