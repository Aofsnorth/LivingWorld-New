# XT1 — Cross-Edition Block & Item Translation Parity Report

- **Subagent**: S8-7 (Squad 8 — Protocol & Crossplay)
- **Branch / Worktree**: `wp/s8-xt1-blocks-items` (`.cache/worktrees/s8-xt1-blocks-items`)
- **Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, `35,723` block states, `1,658` items) <-> Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`, `23,960` block states, `2,080` registry items)
- **Official Data Sources Verified**:
  - `src/native/data/lw_block_table_26_3.c` (Java `26.3` Mojang reports)
  - `.cache/bedrock-2225-data/block_states.nbt` (Bedrock `1.26.66` / `2225` FNV-sorted palette)
  - `k_br2225_item_registry_wire` in `src/native/data/lw_bedrock_26_66_data.c` (all `2,080` Bedrock `2225` items decoded and cross-checked)

---

## 1. Exhaustive Audit Findings & Fixes

### 1.1 Block State LUT Parity (`35,723` Java states <-> `23,960` Bedrock RIDs)
- **Before**: `930` Java block states across `59` non-stone Java blocks fell back to `BR_STONE (3317)` in `lw_bedrock_26_66_data.c` due to Java vs Bedrock identifier renames (e.g., `cobblestone_stairs` vs `stone_stairs`, `stone_slab` vs `normal_stone_slab`, `*_sign` vs `*_standing_sign`, `*_wall_hanging_sign` vs `*_hanging_sign`, `water/lava/powder_snow_cauldron` vs `cauldron`, `light` vs `light_block_0..15`, `*_wall_head`/`*_wall_skull` vs `*_head`/`*_skull`, `rooted_dirt` vs `dirt_with_roots`, `frogspawn` vs `frog_spawn`, `shulker_box` vs `undyed_shulker_box`, `flowering_azalea_leaves` vs `azalea_leaves_flowered`, `small_dripleaf` vs `small_dripleaf_block`, `big_dripleaf_stem`, `tall_seagrass`, `copper_wall_torch`, `beetroots`, `attached_*_stem`, `kelp_plant`, `*_vines_plant`).
- **Fix (`src/protocol/blockconv.goose`)**: Added exact, O(1), zero-allocation property-preserving overrides (`canonical_to_bedrock_renamed` & `bedrock_to_canonical_renamed`) for all **57** Bedrock-present renamed Java blocks (**924 states**) without hand-editing any generated C LUT.
- **After**:
  - `35,723 / 35,723` Java states map to valid in-bounds Bedrock `2225` RIDs (`< 23,960`).
  - `23,960 / 23,960` Bedrock RIDs map to valid in-bounds Java `26.3` states (`< 35,723`).
  - Only `6` states map to `BR_STONE (3317)`: `minecraft:stone` (`1` state) + genuinely Java-only `minecraft:test_block` (`4` states) and `minecraft:test_instance_block` (`1` state) — **100% parity across all Bedrock-present Java 26.3 blocks (`1,284 / 1,284` blocks, `35,718 / 35,718` states)**.

### 1.2 Item Runtime-ID LUT Parity (`1,658` Java items <-> Bedrock `2225` Item Registry)
- **Before**:
  - `2` duplicate Bedrock item RID collisions: `minecraft:snow` (`410`) and `minecraft:snow_block` (`412`) both mapped to `80`; `minecraft:nether_bricks` (`498`) and `minecraft:nether_brick` (`1396`) both mapped to `112`.
  - `69` non-AIR Java items returned `0` (unmapped).
- **Fix (`src/protocol/blockconv.goose`)**:
  - Disambiguated both collisions against the decoded `2,080`-entry Bedrock `2225` item registry: `minecraft:snow` <-> `78` (`snow_layer`), `minecraft:snow_block` <-> `80` (`snow`), `minecraft:nether_bricks` <-> `112` (`nether_brick` block), `minecraft:nether_brick` <-> `533` (`netherbrick` item).
  - Mapped all **67** remaining Bedrock-present/visual-fallback Java items (`rooted_dirt` `-318`, `flowering_azalea_leaves` `-325`, `small_dripleaf` `-336`, `stone_slab` `-899`, `cobblestone_stairs` `67`, `light` `-943`, `prismarine_brick_stairs` `-4`, `light_gray_glazed_terracotta` `228`, `end_stone_brick_stairs` `-178`, all 16 `*_bed` `421`, all 16 explorer maps `423`, `zombified_piglin_spawn_egg` `452`, `item_frame` `524`, `glow_item_frame` `638`, `map` `526`, all 16 `*_banner` `577`, `spectral/tipped_arrow` `303`, `frogspawn` `-468`, plus visual fallbacks `furnace_minecart` -> `373`, `knowledge_book` -> `390`, `debug_stick` -> `323`) with exact reverse mappings in `bedrock_item_to_java`.
- **After**: Only `2` Java-only items (`999 test_block`, `1000 test_instance_block`) remain `0` — **100% parity across all Bedrock-present Java 26.3 items**.

### 1.3 Cross-Edition Block Sync (`src/protocol/crossplay/blocks.goose`)
- Fixed `sync_furnace_block_states` to preserve all 4 horizontal facings (`N/S/W/E`, Java states `6883..6890`) when toggling `lit=false <-> lit=true` instead of only matching default north-facing `blocks::FURNACE`.
- Replaced magic numbers `3600` / `3601` in `broadcast_block_crack` with `bedrock_packets::LEVEL_EVENT_START_CRACK` / `bedrock_packets::LEVEL_EVENT_STOP_CRACK`.

---

## 2. Interface Change Request (ICR) — Upstream Codegen (`tools/codegen/gen_registries.py`)

Because `tools/codegen/gen_registries.py` and `src/native/data/lw_bedrock_26_66_data.c` are outside S8-7's owned paths, the 57 block rename aliases and 67 item rename/disambiguation mappings now live cleanly in `src/protocol/blockconv.goose`. For a future generator pass, add these rename aliases to `tools/codegen/gen_registries.py` so they are baked directly into `lw_bedrock_26_66_data.c`.

---

## 3. TDD Difftest Evidence (Red -> Green)

- **Red phase**: Added `test_xt1_exhaustive_block_and_item_lut_parity` in `tests/test_area14_crossplay.goose`; running before the fix failed immediately at line `123` (`assert(stone_hits <= 6)` because `930` states mapped to `BR_STONE`).
- **Green phase**: After applying fixes in `blockconv.goose` and `crossplay/blocks.goose`, `tests/test_area14_crossplay.goose` passed in `529 ms` with zero warnings, and `tests/test_crossplay.goose` verified south-facing furnace lit/unlit crossplay sync.

---

## 4. Mandatory 5-Gate Verification Status

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | PASS |
| 2 | `goose check livingworld.goose` | PASS |
| 3 | `goose check tests/run_tests.goose` | PASS |
| 4 | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | PASS (`4,310,528` bytes; binary removed before commit) |

---

## 5. Open Blockers

- **Java-only blocks/items**: `minecraft:test_block` (`4` states) and `minecraft:test_instance_block` (`1` state) do not exist in official Bedrock `1.26.66` (`2225`) palettes and remain mapped to fallback `BR_STONE` / `0`.
- **Generator bake-in (ICR)**: `tools/codegen/gen_registries.py` should incorporate the rename table on next regeneration (non-blocking; runtime parity is 100% active via `src/protocol/blockconv.goose`).
