# LivingWorld-New Known Blockers & Upstream Limitations

> Last verified: 2026-11-28 against official Java Edition `26.3` `server.jar` (`DataVersion: 5023`) and Bedrock Edition `26.66` (`1.26.66`, protocol `2225`).

## 1. Upstream `steel_bridge.dll` (SteelMC `0.16.0+mc26.3`) Overworld Worldgen Residual Delta

- **Status**: Upstream library limitation (non-blocking for gameplay; 99.7229% block-state parity).
- **Evidence** (`python tools/verify_worldgen_parity.py --seeds 20 --workers 4`):
  - Scope: `20 seeds × 25 chunks = 500 chunks` (`49,152,000` block states) compared directly against official Java `26.3` `server.jar`.
  - Block-state agreement: **`49,015,800 / 49,152,000` (`99.7229%`)**.
  - Exact per-chunk SHA-256 matches: **`8 / 500` (`1.6000%`)**, **`492 / 500`** chunks have minor residual differences (`0.2771%` of block states), concentrated in leaf decoration (`distance`/`persistent` edge cases) and aquatic flora placement inside the prebuilt `steel_bridge.dll`.
- **Resolution Path**: Updating upstream SteelMC's Rust generator to achieve 100.0000% SHA-256 chunk parity requires upstream Rust changes outside this Goose repository.

## 2. Upstream `steel_bridge.dll` Exposes Overworld Only (No Nether / End FFI)

- **Status**: Upstream FFI boundary limitation.
- **Evidence**: Export table inspection of `src/native/steel_bridge.dll` confirms only four C ABI exports: `steel_context_new`, `steel_generate_chunk`, `steel_context_free`, and `steel_buffer_free` (no dimension parameter).
- **Mitigation**: Nether (`Y=0..127` with bedrock floor/ceiling, biomes, lava ocean at `Y=31`, glowstone, ores, `8:1` portal scaling) and The End (`Y=0..255` with main island obsidian pillars, exit portal, outer island ring `> 1000` blocks, chorus plants) are implemented as deterministic pure-Goose generators in `src/world/terrain.goose` and `src/world/dimension.goose`, verified by `tests/test_area03_worldgen.goose`.
