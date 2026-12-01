# WS3 — Light Engine Parity (`wp/ws3-light`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`, Data Version `5023`)** and **Bedrock `26.66` (Protocol `2225`)**.
- Audited `src/world/light/{core,single,incremental,recompute_3x3}.goose`.

## Fixes Applied (Owned Paths)
- **`src/world/light/core.goose`**: Added named 6-direction constants (`DIR_EAST..DIR_NORTH`) and `verify_border_integrity(chunks, grid)` to verify cross-chunk border light bounds and detect ghost light after chunk unload/reload.
- **`src/world/light/single.goose`**: Removed redundant per-call `dx6/dy6/dz6` stack array initializations in `compute_skylight` and `compute_blocklight`; now reuses shared `DX6/DY6/DZ6` from `core.goose`.
- **`src/world/light/incremental.goose`**: Fixed skylight column restoration when breaking an opaque roof directly above a semi-transparent block (e.g. water/leaves, `0 < col_op < 15`): previously broke out of the loop without seeding filtered skylight (`15 - step_loss(col_op)`) into that block.
- **`tests/test_area12_ws3_light.goose`**: Added cross-chunk block-light propagation & darkness-BFS ghost-light removal tests, skylight roof break + semi-transparent water restoration tests, and single-chunk zero-alloc recompute tests.

## Interface Change Requests (Non-Owned Paths)
1. **`src/gameplay/blocks.goose`**: Expose directional face-occlusion bitmask (`light_face_occludes(state, dir)`) for slabs, stairs, trapdoors, and tinted glass so `light/` can perform exact Java 26.3 directional shape occlusion without hardcoding block state IDs.
2. **`src/world/world/chunks.goose`**: Invoke `light::verify_border_integrity` / border re-seed hook on chunk unload/reload.
3. **`tests/run_tests.goose`**: Register `tests/test_area12_ws3_light.goose`.
