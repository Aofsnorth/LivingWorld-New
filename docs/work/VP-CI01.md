# VP-CI01: Container Types & Java Quick-Move Vanilla 26.3 Parity Audit

## Scope & Ownership
- **Owned paths:** `src/gameplay/container/types.goose`, `src/protocol/java/play_actions_quickmove.goose`, `docs/work/VP-CI01.md`.
- **Oracle evidence used:** `.cache/mc-26.3/generated/reports/registries.json`, `packets.json`, `blocks.json`, `minecraft/components/item/*.json`, `data/minecraft/tags/item/*.json`, and `data/minecraft/recipe/brewing/*.json` (279 recipes).
- **Build/run rule:** `goose build`, `goose run`, and `server.jar` were **not** executed per task rules.

---

## Fixes Applied (Owned Paths Only)

### 1. `src/gameplay/container/types.goose`
1. **Reject self-paired double chests (`:270-272`, `:300-302`):**
   - `double_chest_get_slot` (`:259-278`) and `double_chest_set_slot` (`:281-310`) validated `partner_idx` bounds, `active`, and `dim` match, but allowed `primary_idx == partner_idx`, which would alias slots `27..53` onto `0..26`.
   - Added `if primary_idx == partner_idx` guard returning `item::empty_stack()` / `false` (leaving single-chest `primary_idx == -1` unaffected).
2. **Skip zero-count empty slots during stack-merge Pass 1 & guard `max_st <= 0` (`:316-319`, `:393-396`, `:459-462`):**
   - `chest_insert_stack`, `hopper_insert_stack`, and `dispenser_insert_stack` compared `slots[i].item_id == stack.item_id` in Pass 1 without `!item::is_empty(slots[i])`. Since `item::is_empty` (`src/gameplay/item/registry.goose:101`) treats `count == 0` with a stale `item_id` as empty, Pass 1 could populate a zero-count slot ahead of an existing partial stack in a later slot.
   - Added `if max_st <= 0 { return stack.count; }` and `!item::is_empty(...)` in Pass 1 of all three helpers, matching `merge_into_slot` (`play_actions_quickmove.goose:108`).

### 2. `src/protocol/java/play_actions_quickmove.goose`
1. **Fix `PICKUP_ALL` (double-click) player-inventory scan order (`:276-291`):**
   - **Vanilla divergence:** `apply_double_click_player_inv` previously iterated `for i in player::MAIN_INVENTORY_SIZE` (`0..35`), draining **hotbar (`inv[0..8]`, Java slots `36..44`) before main inventory (`inv[9..35]`, Java slots `9..35`)**.
   - Vanilla Java 26.3 `AbstractContainerMenu.doClick(PICKUP_ALL, button=0)` scans container slots in ascending index order: **main inventory (`inv[9..35]`) first, then hotbar (`inv[0..8]`)**, across partial stacks (pass 0) then full stacks (pass 1).
   - Remapped `off in 0..35` to `inv[9..35]` then `inv[0..8]` while preserving the existing 2-argument function signature and all existing assertions in `tests/test_area01_java_protocol.goose:1116-1124`.
2. **Reject sentinel `-1 == -1` in `can_place_in_armor_slot` (`:102-106`):**
   - Previously returned `armor_slot_for_item(item_id) == inv_idx`, which returned `true` if `inv_idx == -1` and `item_id` was non-armor (`armor_slot_for_item` returns `-1`).
   - Updated to `let slot = armor_slot_for_item(item_id); return slot >= 0 && slot == inv_idx;`.

---

## Verified Vanilla Java 26.3 Parity (No Change Needed)

### `src/gameplay/container/types.goose`
- **Container capacities (`:17-22`):** `CHEST_SLOTS = 27`, `HOPPER_SLOTS = 5`, `DISPENSER_SLOTS = 9`, `CAMPFIRE_SLOTS = 4`, `BOOKSHELF_SLOTS = 6`, `SHULKER_SLOTS = 27` match Vanilla Java 26.3.
- **Furnace cook timings (`:13-15`, `:46-52`):** `FURNACE_COOK_TIME = 200` (10 s), `BLAST_COOK_TIME = 100` (5 s, 2× speed), `SMOKER_COOK_TIME = 100` (5 s, 2× speed). Note: Java 26.3 `recipe/*.json` stores `"cookingtime": 200` for blasting (25) and smoking (9) recipes while runtime furnace speed is 2× (100 ticks, asserted by `tests/test_gameplay.goose:856-864`).
- **Multi-dimension isolation (`:54-175`, `:190-310`):** All 10 block-entity structs carry `dim: i32 = 0`; chest lookup, ensure, remove, adjacency, and double-chest slot helpers check `dim`.
- **Stack metadata preservation:** `ItemStack` (`src/gameplay/item/registry.goose:77-82`) has fields `(item_id, count, durability, potion_id)`; all 3 insert helpers compare and preserve `durability` and `potion_id` (covered by `tests/test_vanilla_parity.goose:785-808`).

### `src/protocol/java/play_actions_quickmove.goose`
- **Menu registry IDs (`:30-37`):** Verified against `registries.json` `minecraft:menu`: `generic_9x3=2`, `blast_furnace=10`, `brewing_stand=11`, `crafting=12`, `enchantment=13`, `furnace=14`, `shulker_box=20`, `smoker=22`.
- **Serverbound Play packet IDs (`:54-56`):** Verified against `packets.json` `play.serverbound`: `minecraft:chunk_batch_received=11`, `minecraft:client_tick_end=13`, `minecraft:player_loaded=44`.
- **Player action & command ordinals (`:59-68`):** `PLAYER_CMD_START_SPRINTING=1`, `STOP_SPRINTING=2`, `START_RIDING_JUMP=3` (post-1.21.6 shift removal), `INPUT_FLAG_*` (`0x01/0x02/0x20/0x40`), `PLAYER_ACTION_START_DESTROY=0`, `PLAYER_ACTION_STOP_DESTROY=3` (Java 26.3 inserted `1=CHANGE_DESTROY_DIR`, shifting `ABORT=2`, `STOP=3`).
- **Armor slot classification (`:84-100`):** Verified bijective against all 84 `minecraft:equippable` entries in `components/item/*.json` and all 1,658 `minecraft:item` entries: exact match for all 38 player-equippable armor/head/elytra items (7 tiers × 4 slots including `copper_*`, `turtle_helmet`, `carved_pumpkin`, `elytra`, and all 7 mob heads/skulls); longest name is `minecraft:wither_skeleton_skull` (31 chars, within `ItemProps.name: u8[..32]`), zero false positives across truncated names.
- **Quick-move ordering (`:138-198`):**
  - `quick_move_to_player_inv_main_first`: stacking pass `inv[9..35]` fwd → `inv[0..8]` fwd, then empty pass `inv[9..35]` fwd → `inv[0..8]` fwd (exact `moveItemStackTo(..., false)`).
  - `quick_move_to_player_inv_hotbar_rev`: stacking pass `inv[8..0]` rev → `inv[35..9]` rev, then empty pass `inv[8..0]` rev → `inv[35..9]` rev (exact `moveItemStackTo(..., true)`).
- **Brewing predicates & block states (`:294-334`, `:366-384`):**
  - `is_brewing_bottle_item` matches `tags/item/brewing_potion_inputs.json` (4 items).
  - `is_brewing_fuel_item` matches `minecraft:blaze_powder`.
  - `is_brewing_ingredient_item` matches all 21 unique reagents across all 279 Java 26.3 `recipe/brewing/*.json` files (longest is `minecraft:glistering_melon_slice`, 32 chars — exact fit in `u8[..32]`).
  - `brewing_stand_state_for_mask` matches all 8 `minecraft:brewing_stand[has_bottle_0,has_bottle_1,has_bottle_2]` states in `blocks.json` (`11186..11193`).
  - `minecraft:potion` registry has 46 entries (`0..45`), matching `container::POTION_REGISTRY_COUNT`.

---

## Remaining Out-of-Ownership / Structural Parity Gaps (Documented Only)
1. **Double-chest pairing semantics (`src/gameplay/container/types.goose:54-61, 236-244` + codecs):** `find_adjacent_chest_dim` pairs horizontally adjacent `ChestData` entries in `+X, -X, +Z, -Z` order without distinguishing block variant (`chest`, `trapped_chest`, 8 `copper_chest` states) or `facing`/`type=left|right` blockstates (which control top `0..26` vs bottom `27..53` ordering and sneak-placed single chests). Left unchanged to avoid breaking LWC persistence codecs (`codec_v3.goose`, outside VP-CI01 ownership).
2. **Empty `glass_bottle` representation (`play_actions_quickmove.goose:355-362` + `workstation_brewing.goose`):** `potion_slot_from_item` maps `minecraft:glass_bottle` (and `potion_id < 0` potions) to `PotionKind.Water` so `brewing_bottle_mask` sets occupied bits; `PotionKind` (outside ownership) has no `GlassBottle` variant, and `tests/test_vanilla_parity.goose:4334` asserts `bottle_ps.kind == container::PotionKind.Water`.
3. **Shield shift-click to offhand (`src/protocol/java/play_actions_containers.goose:246-263`, out of ownership):** `minecraft:shield` has `equippable.slot = "offhand"` in Java 26.3, but player inventory shift-click currently checks only `armor_slot_for_item` (`36..39`), not offhand slot `45`.
4. **Chest/Ender Chest `PICKUP_ALL` cross-inventory pass ordering & reverse mode (`src/protocol/java/play_actions_container_workstations.goose:67-84, 152-167`, out of ownership):** Runs both pass 0 and pass 1 on chest slots before calling `apply_double_click_player_inv` (Vanilla runs pass 0 across all menu slots before pass 1), and omits `button == 1` reverse `PICKUP_ALL`.
5. **Shulker Box nesting guard & 9×6 Java double-chest UI (`src/protocol/java/play_actions_container_workstations.goose:218-253`, `play_actions_slots.goose:204-216`, out of ownership):** `MENU_TYPE_SHULKER_BOX` reuses `handle_chest_container_click` without calling `container::shulker_can_insert`, and Java chest click handling only opens `MENU_TYPE_GENERIC_9X3` (27 slots) rather than `generic_9x6` (ID `5`, 54 slots).

---

## Verification Performed & Pending
- **Static checks run:**
  - `python tools/cli/check_deps.py`: `PASS: 0 layer/edition/lw.build violations, 0 import cycles` (`439 .goose files`, `2346` internal import edges).
  - Verified delimiter/string balance across edited files (`types.goose`: 490 lines, `play_actions_quickmove.goose`: 384 lines).
  - Verified all registry IDs, packet IDs, item names/lengths (`<= 32`), equippable components, potion entries, and 279 brewing recipes against `.cache/mc-26.3/generated/`.
  - `git diff` inspected on owned paths only.
- **Pending Prime Orchestrator build/test run (not run per rules):**
  - `tests/test_area01_java_protocol.goose` (`test_java_shift_click_quick_move_and_double_click`), `tests/test_area06_cg910_inv_clicks.goose`, `tests/test_gameplay.goose`, `tests/test_crossplay.goose`, `tests/test_vanilla_parity.goose`, `tests/test_bp11_devices.goose`, `tests/test_area05_redstone.goose`.
  - Recommended follow-up unit assertions: `PICKUP_ALL` with partial overflow (`inv[9]` main drained before `inv[0]` hotbar), `double_chest_get_slot`/`set_slot` with `primary_idx == partner_idx`, `can_place_in_armor_slot(-1, ITEM_COBBLESTONE) == false`, and `*_insert_stack` skipping a stale `count == 0` slot before merging a later partial stack.
