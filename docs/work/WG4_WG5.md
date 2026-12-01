# WG4+WG5 — Ores, Features & Surface Decoration (Java 26.3 Parity)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/worldgen/features.goose`**:
  - Defined all 11 official Java 26.3 `GenerationStep.Decoration` stages (`STEP_RAW_GENERATION=0 .. STEP_TOP_LAYER_MODIFICATION=10`).
  - Implemented `sample_uniform_height`, `sample_triangle_height` (trapezoid), and `ore_should_discard_on_air`.
  - Implemented exact Java 26.3 `LeavesBlock` Manhattan distance BFS (`is_log_state` via `blocks::id_by_name` covering all vanilla + 26.3 `poplar_log` / `pale_oak_log`, `leaf_neighbor_distance`, `leaf_with_distance`, `leaf_is_persistent`, and 7-pass `recompute_chunk_leaf_distances`) to fix residual `distance=2/3` leaf state deltas.
  - Implemented `is_valid_aquatic_flora_spot` for kelp/seagrass placement.
- **`tests/test_area03_worldgen.goose`**: Added `test_wg4_wg5_features_leaves_oracle()`.

## 2. Oracle Evidence
- Verified 11-step decoration order, triangular/uniform ore height sampling, air-exposure discard, exact Manhattan leaf distance convergence (`log -> dist 1 -> dist 2 -> dist 3`), and aquatic flora water+solid-floor invariants (0 warnings, 0 diffs).

## 3. Open Blockers / ICRs
- Prebuilt `steel_bridge.dll` (`99.7229%` Overworld block match in `docs/BLOCKERS.md`) still exhibits residual dark_oak_leaves, moss/clay/deepslate, and aquatic flora deltas inside the upstream Rust binary; full 100% live Overworld chunk SHA-256 parity remains blocked on upstream `steel_bridge.dll` or full pure-Goose Overworld cutover.
