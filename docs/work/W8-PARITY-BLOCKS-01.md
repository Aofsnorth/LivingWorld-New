# W8-PARITY-BLOCKS-01: Blocks & Items Runtime Parity Analysis, Fixes, and ICRs

## 1. Quantitative Diff Classification (`blocks_items.json`)

Source inspected: `D:\LivingWorld-New\.cache\w7_cov_b\blocks_items.json`
- **Total scenarios:** 53 (`48` with diffs, `5` item scenarios with `0` diffs)
- **Total diffs:** `24,248` (`23,655` in `15_registries_blocks`, `593` in `15_registries_items`)
- **Field type:** `100%` (`24,248 / 24,248`) are `block[x,y,z]` diffs. Zero inventory/slot/item diffs occurred across all `1,658` `/give` commands; all `593` diffs in `15_registries_items` are residual world-block updates (draining water / grass-to-dirt floor changes) carried over from earlier block scenarios in the shared world.

### Breakdown by Y-Band and Root Cause

| Y-Band | Diffs | Share | Dominant Pattern | Root Cause |
| --- | ---: | ---: | --- | --- |
| Mid-air (`y = -54..63`) | 20,479 | 84.5% | `ref=water/lava/air/cobble, cand=None` (15,658) + `ref=None, cand=water/lava/air` (4,634) | Waterlogged-by-default blocks (corals, coral fans, kelp, seagrass) and fluids placed at `y=64..67` pour 124 blocks down; fluid timing, lava/water cobblestone mixing (`state 14`), and draining diverge and cascade across subsequent scenarios. |
| Superflat floor (`y <= -55`) | 3,433 | 14.2% | Floor water/lava spread + `grass_block(9) <-> dirt(10)` (629) + `cobble(14)` (53) | Divergent fluid landing/spread timing on `y=-60` and grass-to-dirt conversion on `y=-61` (also accounts for all 593 diffs in `15_registries_items`). |
| Placed grid (`y = 64..72`) | 336 | 1.4% | 88 state mismatches, 71 `ref!=0/cand=0`, 85 `ref=0/cand!=0|None`, 74 fluid wash-away, 18 misc | Neighbor `updateShape` connections (panes `+17/+1`, walls `-108/-216`, fences `+16/+24`), non-directional support-break cascade popping banners/torches/buttons/ladders/pressure plates, missing survival breaks for carpets/fire/rails/wire, and lateral fluid wash-away of non-solid blocks. |

Top 3 scenarios alone (`registry_blocks_woods_foliage_and_plants_02`: 3,734; `stones_ores_and_minerals_04`: 3,501; `woods_foliage_and_plants_03`: 3,161) account for `10,396` diffs (`42.9%`), all driven by waterlogged coral/aquatic fluid cascades.

## 2. Fixes Applied in Owned Paths

1. **`src/command/cmd_world_blocks.goose`**
   - Added `resolve_block_state(raw)` to parse Vanilla block state properties `[k=v,...]` (full canonical, partial, or out-of-order property overrides merged against `blocks::append_canonical_state` + `blocks::id_by_state_str`) and strip optional `{...}` block-entity NBT suffixes for both `/setblock` and `/fill`.
   - Added Vanilla `strict` mode to `/setblock <x> <y> <z> <block> [replace|keep|destroy|strict]` using `world::set_block_dim_raw` (no neighbor support/shape cascade).
   - Added `/fill ... replace <filter>` filter-block support (exact state match when `<filter>` specifies `[...]`, otherwise block-type match via `blocks::default_state_id`).
2. **`src/command/cmd_player_inv.goose`**
   - Enabled multi-stack `/give` counts (`> 64`, up to `2304` in 64-item stacks) instead of clamping at 64.
   - Applied `strip_item_components(...)` to `/clear` and `/item replace` item arguments (matching `/give`).
   - Set `res.action = CommandActionKind.GiveItem` and `set_target(...)` after mutating `/clear` (`max_cnt != 0 && total_removed > 0`) and `/item replace` so client inventory slots sync immediately.
   - Added `container.<0..35>` slot resolution in `resolve_item_slot_name`.

## 3. Line-Level ICRs for Unowned Files

### ICR-1 (P0 — ~23,800 diffs / 98.3%): Fluid Flow, Waterlogged Scheduling & Non-Solid Wash-Away
- **Files:** `src/world/fluid_flow.goose:250-340`, `src/world/fluid_state.goose:50-84`, `src/world/world/support_predicates.goose:182-201`
- **Issue:** Waterlogged-by-default blocks (corals, coral fans, kelp, seagrass) and liquid placements at `y=64..67` diverge in flow/drain tick timing, cobblestone reaction count (`state 14`), and lateral wash-away of non-solid blocks (`end_rod`, `piglin_head`, `sea_pickle`, `wither_skeleton_skull`, `sulfur_spike` — `36` grid diffs where Vanilla has water `89..97` and LivingWorld kept the block).
- **Proposed Fix:** Align `can_flow_into` in `fluid_state.goose` with Vanilla `FlowingFluid.canHoldFluid` (allowing water to wash away non-solid breakable blocks), verify `blocks::is_waterlogged` default flags for all coral/aquatic blocks, and audit falling-column drain timing in `fluid_flow.goose:271-315`.

### ICR-2 (P1 — ~156 grid diffs): Directional `updateShape` Support Checks
- **Files:** `src/world/world/blocks.goose:184-195`, `src/world/world/support.goose:440-488`
- **Issue:** `set_block_dim` queues `queue_support_check_dim(dim, x, y, z, false)` whenever any solid block is replaced, and `break_unsupported_neighbors_dim` checks `can_survive_dim` on all 6 neighbors regardless of changed direction. This pops off `71` grid blocks (wall/floor banners, torches, ladders, lanterns, buttons, pressure plates) when a non-supporting neighbor changes. Conversely, `25` placed grid blocks (`carpet`, `fire`, `nether_portal`, `frogspawn`, `glow_lichen`, `rail`, `redstone_wire`, `sculk_vein`, `small_amethyst_bud`) are not broken when their supporting face changes.
- **Proposed Fix:** Pass the changed direction into neighbor support evaluation so `updateShape` only checks `can_survive_dim` when the block's actual attachment face changes, and add survival predicates for the missing non-solid blocks above.

### ICR-3 (P1 — 88 grid diffs): Neighbor Connection `updateShape` on Block Mutation
- **Files:** `src/world/world/blocks.goose:137-196`
- **Issue:** Glass panes (`delta=+17` on all 16 stained glass panes, `+1` on `glass_pane`/`red_stained_glass_pane`), walls (`delta=-108/-216` on `polished_cinnabar_wall`, `polished_sulfur_wall`, `sulfur_wall`, `polished_tuff_wall`), fences (`delta=+16/+24`), and scaffolding (`delta=+14`) retain isolated default states after `/setblock` places adjacent blocks.
- **Proposed Fix:** Invoke Vanilla neighbor `updateShape` recalculation for cardinal/vertical connection properties (`north/south/east/west/up/distance`) on `set_block_dim` (bypassed by `set_block_dim_raw` / `strict` mode).

### ICR-4 (P2 — Console `/setblock` Broadcast Parity): Flush `w.block_changes` on Console `SetBlock`
- **Files:** `src/server/tick_players.goose:65-67`
- **Issue:** Console `CommandActionKind.SetBlock` broadcasts only `(res.x1, res.y1, res.z1, res.block_id)` instead of flushing `w.block_changes` (unlike `FillRegion` at `68-70` and Java chat `SetBlock` at `src/protocol/java/play_actions_chat.goose:127-137`), dropping secondary immediate mutations (lava reactions, bubble columns).
- **Proposed Fix:** Mirror `play_actions_chat.goose:127-137` by flushing `w.block_changes` via `crossplay::broadcast_block_changes` when non-empty.

### ICR-5 (P2 — Test Harness Isolation): Reset Grid/Fluid Column Between Sequential Registry Scenarios
- **Files:** `tools/difftest/scenarios/registry_blocks_items.json` (and difftest runner)
- **Issue:** All 53 scenarios execute sequentially in one persistent world without clearing `y=-60..72`, so fluid/falling-block drift from early scenarios cascades into later block and item scenarios (causing 100% of the 593 diffs in `15_registries_items`).
- **Proposed Fix:** Clear the test column or reset world state between scenarios in `registry_blocks_items.json` to isolate per-block parity diffs from cross-scenario fluid bleed.
