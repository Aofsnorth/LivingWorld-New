# WS2 — Dimensions, Nether/End Portals & End Gateways (`wp/ws2-portals`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`, Data Version `5023`)** and **Bedrock `26.66` (Protocol `2225`)**.
- Audited `src/world/dimension.goose`, `src/world/terrain/dimensions.goose`, and `tests/test_area12_world_systems.goose`.

## Verified Passing Behavior
- `dimension::spec`: Overworld (`min_y=-64`, `height=384`, `sea_level=63`, `coordinate_scale=1.0`), Nether (`min_y=0`, `height=128`, `sea_level=31`, `coordinate_scale=8.0`), End (`min_y=0`, `height=256`, `sea_level=0`, `coordinate_scale=1.0`).
- `dimension::scale_coords`: Exact `8:1` Overworld<->Nether scaling.
- `dimension::end_spawn_platform`: `(100.5, 49.0, 0.5)`.
- `dimension::is_valid_nether_portal`: Validates `2x3` obsidian frames on X/Z axes.

## Deliverables (Owned Paths)
- `tests/test_area12_ws2_portals.goose`: Dimension specs, `8:1` scaling, world-border clamping contract, End spawn platform, frame validation, and Java 26.3 portal constants.

## Interface Change Requests (Non-Owned Paths)
1. **`src/world/dimension.goose`** (Squad 2 / Worldgen):
   - Add world-border clamping (`clamp(coord, border_min + 16, border_max - 16)`) to `portal_transition`.
   - Generalize `is_valid_nether_portal` from fixed `2x3` to vanilla `2..21` width × `3..21` height.
   - Add portal search (`128`-block radius in Overworld, `16`-block radius in Nether) + fallback frame/platform builder.
   - Add End obsidian platform builder (`5x5` obsidian at `y=48` centered `(100, 48, 0)` + `5x3x5` air clear at `y=49..51`), End exit portal (return to spawn/bed), and End gateway (`40`-tick cooldown + outer-island search).
2. **`src/entity/player/types.goose` & `src/protocol/{java,bedrock}/*`**:
   - Track Nether portal cooldown (`300` ticks post-teleport; `80`-tick survival transition vs `0`-tick creative) and wire Bedrock `ChangeDimension` (`0x3D`) + `ServerboundLoadingScreen` (`312`) per Squad 8 `S8-4` ICR.
3. **`tests/run_tests.goose`**: Register `tests/test_area12_ws2_portals.goose` in master runner.
