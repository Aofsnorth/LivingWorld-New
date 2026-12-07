# VP-BP08: Piston & Sticky Piston Parity Audit (`src/world/redstone/pistons*.goose`)

- **Work Package**: VP-BP08 (Agent BP08)
- **Target**: Vanilla Java 26.3 piston parity (12-block push limit, slime/honey stickiness, immovable blocks, quasi-connectivity, 0-tick/2gt extend/retract)
- **Path Resolution Note**: `src/world/redstone_piston*` and `src/world/piston*` were previously refactored into `src/world/redstone/pistons.goose` and `src/world/redstone/pistons_resolve.goose`.
- **Build/Run Policy**: Static audit and targeted fixes only (`goose build`, `goose run`, and `server.jar` were not executed).

---

## 1. Audit Findings (`file:line`)

### 1.1 12-Block Push Limit & Structure Resolver (`pistons_resolve.goose`, `pistons.goose`)
- **`src/world/redstone/pistons_resolve.goose:327, 369`** & **`src/world/redstone/pistons.goose:298, 412`**:
  - Enforces `PISTON_PUSH_LIMIT` (12 blocks) across backward sticky pull chains, forward push chains, lateral BFS branches, and retraction pulls.
  - `reorder_push_at_collision()` (`pistons_resolve.goose:276-298`) and `expanded` coordinate tracking (`pistons_resolve.goose:414-441`) match Vanilla `PistonStructureResolver.reorderListAtCollision` and lateral branching.
  - `piston_y_in_bounds()` (`pistons_resolve.goose:255-261`) enforces Overworld (`-64..319`), Nether (`0..127`), and End (`0..255`) build-height bounds.

### 1.2 Slime/Honey Stickiness & `PUSH_ONLY` (`pistons_resolve.goose`)
- **`src/world/redstone/pistons_resolve.goose:66-85`**:
  - `is_push_only_by_piston()` identifies `*_glazed_terracotta` (`PushReaction.PUSH_ONLY`).
  - `can_stick_to_each_other()` enforces: slime sticks to regular blocks, honey sticks to regular blocks, slime and honey do **not** stick to each other, and `PUSH_ONLY` blocks never stick.
  - `can_push_block_at_dim()` (`pistons_resolve.goose:263-270`) allows `PUSH_ONLY` when `extending == true` and rejects pulling it when `extending == false`.

### 1.3 Immovable vs. Destroyable Blocks (`pistons_resolve.goose`)
- **Discrepancy found (`src/world/redstone/pistons_resolve.goose:146, 162-204`)**:
  - `minecraft:conduit` was listed in `is_destroyable_by_piston()` (`PushReaction.DESTROY`). In Vanilla Java, `ConduitBlock` is a block entity (`BaseEntityBlock`) with `PushReaction.NORMAL`, so `PistonBaseBlock.isPushable()` returns `!state.hasBlockEntity()` -> `false` (immovable, not destroyed).
  - `minecraft:grindstone` (`PushReaction.BLOCK` in Vanilla Java) and Java 26.3 block entities (`minecraft:copper_chest`, `*_copper_chest`, `*_shelf`) were missing from `is_immovable_by_piston()`.

### 1.4 Quasi-Connectivity (QC) (`pistons.goose`, `power.goose`)
- **`src/world/redstone/pistons.goose:267-275` (`is_piston_powered_dim`)**:
  - Checks `get_power_into_component_dim(w, dim, px, py, pz, facing) > 0` (5 faces excluding `facing`) OR `get_power_into_component_dim(w, dim, px, py + 1, pz, DIR_DOWN) > 0` (5 faces of block above excluding `DIR_DOWN`), matching Vanilla `PistonBaseBlock.getNeighborSignal` 1:1.

### 1.5 0-Tick / 2gt Extend/Retract & B36 Lifecycle (`pistons.goose`)
- **`src/world/redstone/pistons.goose:16-18, 286-382, 389-470`**:
  - `PISTON_B36_TICKS = 2` (`pistons_resolve.goose:17`).
  - `try_extend_piston_dim()` finalizes any in-flight retraction B36 before extending (`pistons.goose:276-278`), snapshots states, clears source cells, places `moving_piston` B36 entries (`MAX_MOVING_PISTONS = 256` with oldest-entry eviction via `ensure_moving_piston_slot`), and marks `extended=true`.
  - `try_retract_piston_dim()` detects in-flight extension B36 (`has_active_b36_for_piston(..., true)` at `pistons.goose:398`) for 0-tick / 2gt block spitting: `finalize_piston_b36(..., discard_head=true)` lands pushed blocks at their destination while discarding the head B36 to `AIR` and retracting the base (`extended=false`).
  - `tick_moving_piston()` (`pistons.goose:212-259`) and `update_piston_dim()` (`pistons.goose:497-522`) break orphaned extended bases if the head/B36 is externally overwritten (e.g., `/fill`).

---

## 2. Fixes Applied

1. **`src/world/redstone/pistons_resolve.goose`**:
   - Moved `minecraft:conduit` out of `is_destroyable_by_piston()` into `is_immovable_by_piston()`.
   - Added `minecraft:grindstone`, `minecraft:copper_chest`, `*_copper_chest`, and `*_shelf` to `is_immovable_by_piston()`.

---

## 3. Verification Needs

Run the following after all parallel workers finish (not run in this WP per rules):
1. `goose build` (compile check across `src/world/redstone/**`).
2. Existing piston & redstone parity suites:
   - `tests/test_area05_redstone.goose` (`test_pistons_push_limit_immovable_and_sticky`, `test_bp8_pistons_slime_honey_destroy_qc_spit_b36`)
   - `tests/test_vanilla_parity.goose` (`try_extend_piston_dim`)
3. Recommended new unit assertions:
   - `minecraft:conduit` and `minecraft:grindstone` block piston extension (immovable, not destroyed).
   - `minecraft:copper_chest` / `*_copper_chest` and `*_shelf` block piston extension/pull.
