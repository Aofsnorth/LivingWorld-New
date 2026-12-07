# WP VP-WG02 — Worldgen Noise & Density Function Parity (`src/world/worldgen/noise.goose`, `src/world/worldgen/density.goose`)

- **Agent**: WG02 (`VP-WG02`)
- **Owned Paths**: `src/world/worldgen/noise.goose`, `src/world/worldgen/density.goose`, `docs/work/VP-WG02.md`
- **Scope**: Parity audit against Java Edition 26.3 (`ImprovedNoise`, `PerlinNoise`, `NormalNoise`, `DensityFunctions`), verified bug fix in `noise.goose`, and honest gap reporting. No `goose build`, `goose run`, or `server.jar` invocations were executed in this worker lane.

## 1. Evidence-Backed Audit Findings

### A. `src/world/worldgen/noise.goose`
1. **Verified Bug Fixed — `NORM_LEGACY` octave span in `normal_noise_create_263()` (`noise.goose:276-306`)**:
   - Previously, `NORM_LEGACY` passed `octave_count - 1` directly into `expected_deviation_legacy(...)`, even when leading or trailing `amp_modifiers` entries were `0.0`.
   - Vanilla `NormalNoise.create()` computes `span = max_nonzero_octave - min_nonzero_octave` (matching `normal_noise_create_parity()` at `noise.goose:253-264`).
   - **Fix applied**: Track `min_nz` / `max_nz` over non-zero `mod_val` entries while building `amps`, and pass `span = if max_nz >= min_nz { max_nz - min_nz } else { 0 }` to `expected_deviation_legacy(span)`.
2. **Verified Parity**:
   - `WRAP_PERIOD = 33554432.0` (`2^25`) and `noise_wrap()` (`noise.goose:23, 42-44`) match Vanilla `PerlinNoise.wrap(double)`.
   - `grad_dot()` (`noise.goose:54-71`) matches all 16 entries of Vanilla `SimplexNoise.GRADIENT`.
   - `improved_noise_from_xoroshiro()` / `improved_noise_from_legacy()` (`noise.goose:73-105`) match Vanilla Fisher-Yates permutation and `[0, 256)` origin offset consumption order.
   - `build_parity_perlin()` (`noise.goose:225-251`) and `normal_noise_create_263()` (`noise.goose:308-334`) seed octaves via `xoroshiro_pos_from_hash(pos, "octave_" + octave)` and apply `INPUT_FACTOR = 1.0181268882175227` (`noise.goose:20, 337-342`).
3. **Documented Precision Gap (Non-Breaking / Requires Coordinated Test Update)**:
   - `fade_f32`, `lerp_f32`, `grad_dot`, `NoiseLayer.amp`, `perlin_noise_sample`, and `normal_noise_sample` (`noise.goose:46-52, 113-163, 204-213, 337-342`) evaluate in `f32`, whereas Vanilla evaluates in `f64`. Preserved `f32` public signatures here to avoid breaking callers and `tests/test_area03_worldgen.goose`; full ULP-exact pure-Goose fallback parity would require widening these to `f64` in a coordinated follow-up.

### B. `src/world/worldgen/density.goose`
1. **Verified Parity across all 25 implemented nodes (`density.goose:17-41, 246-440`)**:
   - Arithmetic/clamping/shaping (`DF_CONSTANT`, `DF_ADD`, `DF_SUB`, `DF_MUL`, `DF_DIV`, `DF_MIN`, `DF_MAX`, `DF_CLAMP`, `DF_ABS`, `DF_SQUARE`, `DF_CUBE`, `DF_HALF_NEGATIVE`, `DF_QUARTER_NEGATIVE`, `DF_SQUEEZE`, `DF_NEGATE`, `DF_INVERT`) match Vanilla `DensityFunctions`.
   - `DF_Y_CLAMPED_GRADIENT` (`density.goose:348-361`) handles both ascending and descending `[from_y, to_y]` bounds.
   - `DF_NOISE`, `DF_SHIFT_A`, `DF_SHIFT_B`, `DF_SHIFT`, `DF_SHIFTED_NOISE` (`density.goose:362-395, 418-426`) match Vanilla coordinate scaling (`0.25` input, `* 4.0` output; `(x,0,z)` for `shift_a`, `(z,x,0)` for `shift_b`, `(x,y,z)` for `shift`).
   - `DF_WEIRD_SCALED_SAMPLER` & `rarity_mapper()` (`density.goose:246-259, 404-411`) match Vanilla `RarityValueMapper.TYPE1` and `TYPE2` thresholds and `r * abs(noise(x/r, y/r, z/r))`.
   - `DF_RANGE_CHOICE` (`density.goose:412-417`) uses `[min_inclusive, max_exclusive)`.
   - `df_sample_ref()` (`density.goose:263-283`) uses a pass-by-value 128-bit call-stack bitmask (`vis_lo`/`vis_hi`), permitting shared diamond DAG children while safely breaking cycles.
2. **Documented Pure-Goose Density Graph Gaps**:
   - Missing Vanilla 26.3 density node types in the pure-Goose `DensityGraph`: `old_blended_noise`, `end_islands`, `find_top_surface`, `blend_alpha`/`blend_offset`/`blend_density`, and cell/2D caching wrappers (`interpolated`, `flat_cache`, `cache_2d`, `cache_once`, `cache_all_in_cell`). (Overworld chunkgen delegates to the SteelMC native bridge when active.)
   - Node arena is fixed-capacity (`nodes[..128]`, `noises[..16]`) and evaluates in `f32` rather than `f64`.

## 2. Verification Needs (Deferred to Prime Orchestrator)
- Run `goose build` and `tests/test_area03_worldgen.goose` (specifically `test_java263_worldgen_noise_oracle`) under the Prime Orchestrator's exclusive build/test lock to verify the `NORM_LEGACY` span fix compiles and passes all existing oracle assertions.
- Add a unit test in `tests/test_area03_worldgen.goose` exercising `normal_noise_create_263(..., NORM_LEGACY)` with leading/trailing `0.0` `amp_modifiers` to confirm exact equivalence with `normal_noise_create_parity()`.
