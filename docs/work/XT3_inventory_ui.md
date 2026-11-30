# XT3 Cross-Edition Inventory & UI Translation (Java 26.3/777 <-> Bedrock 26.66/2225)

- **Subagent**: S8-9 (`Squad 8: Protocol & Crossplay`, Wave 3 XT3)
- **Branch / Worktree**: `wp/s8-xt3-inventory-ui` (`.cache/worktrees/s8-xt3-inventory-ui` from `main` @ `836d04f`)
- **Targets**: Java Edition `26.3` (Protocol `777`, `minecraft:menu` registry) <-> Bedrock Edition `26.66` (Protocol `2225`, `ContainerType.json`, `ContainerEnumName.json`, `PlayerUIContainer.md`)
- **Scratch / Ports**: `.cache/tmp/S8_XT3`, ports `27800-27899` (wire loopback `27810`)

---

## 1. Schema Verification & Red -> Green Difftest Evidence

All translation tables were derived directly from:
- Official Java `26.3` `minecraft:menu` protocol IDs (`.cache/mc-26.3/generated/reports/registries.json`, IDs `0..24`).
- Official Bedrock `26.66` Protocol `2225` schemas (`.cache/bedrock-protocol-docs-1.26.66/json/ContainerType.json`, `ContainerEnumName.json`, and `additional_docs/ServerAuthInventory/PlayerUIContainer.md`).

### Red -> Green Workflow
- **Red Phase**: Added `test_xt3_inventory_ui_translation()` to `tests/test_area14_crossplay.goose` first -> `goose check tests/test_area14_crossplay.goose` failed (`RED_EXIT=1`: `unknown function: crossplay::java_menu_to_bedrock_container_type`).
- **Green Phase**: Implemented the full XT3 translation & live shared-container wire broadcast layer in `src/protocol/crossplay/sync.goose` and added `test_xt3_crossplay_inventory_and_ui_wire()` to `tests/test_crossplay.goose` -> both `tests/run_tests.goose` and `tests/test_area14_crossplay.goose` passed (`G4=0, A14=0`).

### Verified Cross-Edition Mappings

| UI / Menu | Java `26.3` (`minecraft:menu`) | Bedrock `26.66` (`ContainerType`) | Key Slot & Property Mapping |
| :--- | :-: | :-: | :--- |
| Player Inventory | `-1` | `-1` (`INVENTORY`) | `0`->`CreatedOutput(60)/50`, `1..4`->`CraftingInput(13)/28..31`, `5..8`->`Armor(6)/0..3`, `9..35`->`Inventory(29)/9..35`, `36..44`->`Hotbar(28)/0..8`, `45`->`Offhand(34)/0` |
| Chest / Barrel | `2` (`generic_9x3`) | `0` (`CONTAINER`) | `0..26` <-> `LevelEntity(7)`/`Barrel(58)` `0..26`; tail `27..62` <-> `Inventory`/`Hotbar` |
| Shulker Box | `20` (`shulker_box`) | `0` (`CONTAINER`) | `0..26` <-> `ShulkerBox(30)` `0..26` (official `ContainerEnumName.json`) |
| Crafting Table 3x3 | `12` (`crafting`) | `1` (`WORKBENCH`) | `0` <-> `CreatedOutput(60)/50`, `1..9` <-> `CraftingInput(13)/32..40`, tail `10..45` |
| Furnace / Blast / Smoker | `14` / `10` / `22` | `2` / `27` / `28` | `0` <-> `Ingredient(25/45/46)/0`, `1` <-> `Fuel(24)/1`, `2` <-> `Result(26)/2`; `ContainerSetData` props swapped (`Java 0/1/2` <-> `Bedrock 1/2/0`) |
| Enchanting Table | `13` (`enchantment`) | `3` (`ENCHANTMENT`) | `0` <-> `EnchantingInput(21)/14`, `1` <-> `EnchantingMaterial(22)/15`, tail `2..37` |
| Anvil | `8` (`anvil`) | `5` (`ANVIL`) | `0` <-> `AnvilInput(0)/1`, `1` <-> `AnvilMaterial(1)/2`, `2` <-> `CreatedOutput(60)/50`, tail `3..38` |
| Grindstone / Smithing / Stonecutter / Loom / Cartography / Brewing / Beacon / Hopper / Dispenser / Crafter | `15/21/24/18/23/11/9/16/6/7` | `26/33/29/24/30/4/13/8/6/36` | Full bidirectional slot + `PlayerUIContainer` index translation; Cartography fixed to `30` (`CARTOGRAPHY`, not `25` `LECTERN`) |

---

## 2. Owned Files Modified

1. **`src/protocol/crossplay/sync.goose`**:
   - Added official Bedrock `26.66` `BR_ENUM_*` container enum constants (`ContainerEnumName.json`).
   - Added `java_menu_to_bedrock_container_type` and `bedrock_container_type_to_java_menu`.
   - Added `java_furnace_prop_to_bedrock` and `bedrock_furnace_prop_to_java`.
   - Added `java_slot_to_bedrock` and `bedrock_slot_to_java` across all 19 container/workstation UIs with full `PlayerUIContainer` slot fidelity.
   - Added live shared-container wire broadcast helpers: `broadcast_shared_chest_slot`, `broadcast_shared_furnace_state`, and `broadcast_shared_container_close`.
2. **`tests/test_area14_crossplay.goose`**:
   - Added `test_xt3_inventory_ui_translation()` verifying all window types, furnace property swaps, and slot roundtrips across Player, Chest/Shulker, Crafting 3x3, Furnace/Blast/Smoker, Enchanting, and Anvil UIs.
3. **`tests/test_crossplay.goose`**:
   - Added `test_xt3_crossplay_inventory_and_ui_wire()` verifying exhaustive slot roundtrips (46 player, 46 crafting 3x3, 38 enchanting, 39 anvil, 39 furnace) plus live loopback TCP/Bedrock wire broadcasts for shared chest slot updates (`CB_PLAY_SET_SLOT`), shared furnace state (`CB_PLAY_SET_DATA` x4 + `CB_PLAY_SET_SLOT` x3), and shared container force-close (`CB 17` + `PK_CONTAINER_CLOSE`).

---

## 3. Interface Change Requests (Non-Owned Paths)

1. **ICR-1 (`src/world/interact/functional.goose` — Squad 3/4)**:
   - Line 93 maps `"minecraft:cartography_table"` to Bedrock `ContainerType` `25` (`LECTERN`) instead of `30` (`CARTOGRAPHY` per `ContainerType.json`). Update return value from `23, 25` to `23, 30`.
2. **ICR-2 (`src/protocol/bedrock_packets/constants.goose` — S8-5)**:
   - Align `CONTAINER_SHULKER_BOX` (`54` -> `30`) and `CONTAINER_BARREL` (`53` -> `58`) with official Bedrock `26.66` `ContainerEnumName.json` (matches S8-5's ICR).
3. **ICR-3 (`src/protocol/java/play_actions_containers.goose`, `src/protocol/bedrock/play_inventory.goose`, `src/server/server_loop.goose`)**:
   - Invoke `crossplay::broadcast_shared_chest_slot`, `crossplay::broadcast_shared_furnace_state`, and `crossplay::broadcast_shared_container_close` on live container mutations, furnace tick updates, and container block breaks so concurrent Java and Bedrock viewers stay synchronized in real time.

---

## 4. Mandatory 5-Gate Verification

All 5 gates executed in `.cache/worktrees/s8-xt3-inventory-ui` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_XT3\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS (exit 0)**
2. `goose check livingworld.goose` — **PASS (exit 0, 0 warnings)**
3. `goose check tests/run_tests.goose` — **PASS (exit 0, 0 warnings)**
4. `goose run tests/run_tests.goose` — **PASS (exit 0)** + standalone `goose run tests/test_area14_crossplay.goose` — **PASS (exit 0)**
5. `goose build -o livingworld.exe livingworld.goose` — **PASS (exit 0; binary removed before commit)**
