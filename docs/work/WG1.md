# WG1 — Terrain Noise & Density Functions (Java 26.3 Parity)

- **Subagent:** S2-WG1 (`worldgen_subagent`)
- **Branch:** `wp/s2-wg1-noise`
- **Worktree:** `.cache/worktrees/s2-wg1-noise`
- **Target Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Protocol `777`, Data Version `5023`)

## 1. Implemented Pure-Goose Modules (`namespace worldgen`)

1. **`src/world/worldgen/rng.goose`**
   - `RandomSupport`: `mix_stafford13`, `upgrade_seed_to_128bit_unmixed`, `upgrade_seed_to_128bit`, `seed_from_hash_of` (pure-Goose RFC 1321 MD5, big-endian 64-bit lo/hi), `get_seed_xyz` (exact `Mth.getSeed` including 32-bit wrapping `x * 3129871`).
   - `XoroshiroRandom` (`Xoroshiro128++`): `xoroshiro_from_seed`, `xoroshiro_from_128` (zero-seed guard -> Golden/Silver ratio), `xoroshiro_next_u64`, `xoroshiro_next_long`, `xoroshiro_next_bits`, `xoroshiro_next_int`, `xoroshiro_next_int_bound` (Lemire's method), `xoroshiro_next_boolean`, `xoroshiro_next_float`, `xoroshiro_next_double`, `xoroshiro_next_gaussian` (Marsaglia polar), `xoroshiro_consume`, `xoroshiro_fork`, `xoroshiro_fork_positional` (`at`, `fromHashOf`, `fromSeed`).
   - `LegacyRandom` (48-bit Java LCG): `legacy_from_seed`, `legacy_next`, `legacy_next_int`, `legacy_next_int_bound`, `legacy_next_long`, `legacy_next_boolean`, `legacy_next_float`, `legacy_next_double`, `legacy_next_gaussian`, `legacy_consume`, `legacy_fork`, `legacy_fork_positional` (`at`, `fromHashOf` with Java `String.hashCode()`, `fromSeed`).

2. **`src/world/worldgen/noise.goose`**
   - `ImprovedNoise` (Java 26.3 `PerlinNoise` / `GradientNoise`): `improved_noise_from_xoroshiro`, `improved_noise_from_legacy`, 16-gradient `grad_dot`, quintic fade, `2^25` (`33554432.0`) coordinate wrap, `improved_noise_sample` (3D `f32`), `improved_noise_sample_2d` (2D `f32`).
   - `PerlinNoise` (multi-octave `NoiseStack`): inline fixed-capacity `NoiseLayer[..32]` stack (zero heap allocation), `perlin_noise_empty`, `perlin_noise_add_layer`, `perlin_noise_sample`.
   - `NormalNoise` (double-Perlin): `normal_noise_create_parity` (exact `octave_<k>` MD5 positional seeding, zero-amplitude skip, legacy `expectedDeviation`), `normal_noise_create_263` (exact Java 26.3 `NormalNoise.builder()` normalization using `PerlinNoise.STANDARD_DEVIATION = 0.2702247831245211`, `TARGET_DEVIATION = 1/3`, supporting `NORM_ENABLED`, `NORM_DISABLED`, and `NORM_LEGACY`), `normal_noise_sample` (`INPUT_FACTOR = 1.0181268882175227`).

3. **`src/world/worldgen/spline.goose`**
   - Flat, arena-indexed `SplineArena` (`SplineNode[..128]`, `SplinePoint[..512]`, zero heap allocation).
   - `spline_add_constant`, `spline_add_multipoint`, `spline_eval` (cubic Hermite interpolation, out-of-range linear extrapolation, arbitrary multi-dimensional nesting).

4. **`src/world/worldgen/density.goose`**
   - Flat, arena-indexed `DensityGraph` (`DensityNode[..128]`, `NormalNoise[..16]`, `SplineArena`, `spline_coord_nodes[..32]`).
   - Core Java 26.3 nodes: `constant`, `add`, `sub`, `mul`, `div`, `min`, `max`, `clamp`, `abs`, `square`, `cube`, `half_negative`, `quarter_negative`, `squeeze`, `y_clamped_gradient`, `noise`, `shift_a`, `shift_b`, `shifted_noise`, `spline`, and `weird_scaled_sampler` (`RARITY_TYPE1`, `RARITY_TYPE2`).

## 2. Oracle Difftest Evidence (Red -> Green)

- **Oracle Extraction:** Compiled and executed a black-box Java harness (`.cache/tmp/WG1/OracleVectors.java`, uncommitted scratch) directly against `.cache/mc-26.3/versions/26.3/server-26.3.jar` + 39 official libraries.
- **Red Phase:** Stubbed `src/world/worldgen/{rng,noise,spline,density}.goose`, added 4 oracle test suites (`test_java263_worldgen_rng_oracle`, `test_java263_worldgen_noise_oracle`, `test_java263_worldgen_spline_oracle`, `test_java263_worldgen_density_oracle`) to `tests/test_area03_worldgen.goose`, and observed assertion failure at `tests/test_area03_worldgen.goose:438`.
- **Parity Fixes Caught by Oracle:**
  1. `Mth.getSeed(x, y, z)`: `x * 3129871` wraps in 32-bit signed `int` before sign-extension to 64-bit `long` (caught by `at(-1000, 319, 2000)`).
  2. `XoroshiroPositionalRandomFactory.fromSeed(seed)`: XORs `seed` into both `seed_lo` and `seed_hi`.
  3. Java 26.3 `NormalNoise.builder()` normalization: uses `PerlinNoise.STANDARD_DEVIATION = 0.2702247831245211` and `(sum_w / (2^n - 1))` scaling for `NORM_ENABLED` (verified against `data/minecraft/worldgen/noise/continentalness.json` parameters).
- **Green Phase:** `goose run tests/test_area03_worldgen.goose` passed with **0 diffs, 0 errors, 0 warnings** across all RNG, Noise, Spline, DensityFunction, and existing Area 03 worldgen/biome/dimension tests.

## 3. Verification Gates

| Gate | Command | Result |
| :--- | :--- | :--- |
| Format | `goose format --check src tests tools livingworld.goose` | PASS (0 warnings) |
| Check Server | `goose check livingworld.goose` | PASS (0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | PASS (0 warnings) |
| Run Master Suite | `goose run tests/run_tests.goose` | PASS (`ALL TESTS PASSED`) |
| Build Binary | `goose build -o livingworld.exe livingworld.goose` | PASS (binary removed pre-commit) |
| Area 03 Oracle Suite | `goose run tests/test_area03_worldgen.goose` | PASS (0 diffs, 0 warnings) |

## 4. Interface Change Requests (ICRs) & Blockers

- **ICRs:** None. Existing `src/world/terrain/noise.goose` APIs remain untouched and backward-compatible; downstream Squad 2 WPs (`WG2`, `WG3`, `WG4`) can import `lw.world.worldgen.{rng,noise,spline,density}` directly.
- **Blockers:** None.
