---
wp: W8-B2-FIX-BP6-01
branch: wp/w8-b2-f13-comments-01
base_commit: 3e901f6
status: completed
owned_paths:
  - src/world/world/blocks.goose
  - tests/test_bp6_randomticks.goose
  - docs/work/W8-B2-FIX-BP6-01.md
---

# WP W8-B2-FIX-BP6-01: Align `test_bp6_randomticks` Grass-Under-Snow Assertion with Vanilla 26.3 `SnowyDirtBlock.updateShape`

## 1. Root Cause

- `W8-ICR-BLOCKS-01` added Vanilla Java 26.3 `SnowyDirtBlock.updateShape` (`sync_snowy_dirt_below_dim`) to `src/world/world/blocks.goose:147-194`, so placing `minecraft:snow` (layers 1..8), `minecraft:snow_block`, or `minecraft:powder_snow` directly above `minecraft:grass_block` immediately transitions the grass block below to `minecraft:grass_block[snowy=true]` (`blocks::GRASS_BLOCK - 1`).
- In `tests/test_bp6_randomticks.goose:110-113` (`test_grass_mycelium_and_snow_ice`), the test placed `blocks::GRASS_BLOCK` (`snowy=false`) at `(4, -60, 4)`, placed 1-layer `blocks::SNOW` above it at `(4, -59, 4)`, ran `randomticks::tick_block(w, r, 4, -60, 4)`, and asserted the pre-`updateShape` state `blocks::GRASS_BLOCK` (`snowy=false`) instead of `minecraft:grass_block[snowy=true]`.
- `src/world/world/blocks.goose` already matches Vanilla Java 26.3 `SnowyDirtBlock.updateShape` and required no changes.

## 2. Fix Made

- **`tests/test_bp6_randomticks.goose:109-116`**:
  - Resolved `let snowy_grass = blocks::id_by_state_str("minecraft:grass_block[snowy=true]") as u16;`.
  - Asserted that placing 1-layer `blocks::SNOW` above `blocks::GRASS_BLOCK` immediately transitions `(4, -60, 4)` to `snowy_grass` (`SnowyDirtBlock.updateShape`), and that after `randomticks::tick_block(w, r, 4, -60, 4)` the grass block survives as `snowy_grass`.
  - Kept the 2-layer snow grass-to-dirt death assertion (`blocks::DIRT`) unchanged.

## 3. Verification Output

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Run Tests | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Standalone BP6 | `goose run tests/test_bp6_randomticks.goose` | **PASS** (`[PASS] test_bp6_randomticks`) |
| Standalone BP4+BP5 | `goose run tests/test_bp4_bp5_crops.goose` | **PASS** (`=== BP4+BP5 ALL TESTS PASSED ===`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2181` edges, `0` violations, `0` cycles) |
