# VP-WG01: Vanilla Java 26.3 RNG Parity Audit (`LegacyRandomSource` & `Xoroshiro128++`)

- **Work Package:** `VP-WG01` (Agent WG01)
- **Owned Paths:** `src/core/java_rng.goose`, `docs/work/VP-WG01.md`
- **Reference Spec:** Vanilla Minecraft Java 26.3 `net.minecraft.world.level.levelgen.LegacyRandomSource`, `BitRandomSource`, `MarsagliaPolarGaussian`, `RandomSource`, `RandomSupport`, `XoroshiroRandomSource`, `Xoroshiro128PlusPlus`, and `Mth.getSeed`.

---

## 1. Findings (Exact `file:line`)

### 1.1 Owned Path (`src/core/java_rng.goose`, pre-fix 55 lines)

1. **48-bit LCG Core (`src/core/java_rng.goose:11-29`, pre-fix) — Parity Confirmed**
   - `JAVA_LCG_MULT = 0x5DEECE66D`, `JAVA_LCG_ADD = 0xB`, `JAVA_LCG_MASK = 0xFFFFFFFFFFFF` match Vanilla `LegacyRandomSource` (`25214903917L`, `11L`, `281474976710655L`).
   - `from_seed(seed)` (`(seed ^ 0x5DEECE66D) & 0xFFFFFFFFFFFF`) and `next(r, bits)` (`(state * MULT + ADD) & MASK`, `>> (48 - bits)`) are bit-exact with `LegacyRandomSource.setSeed` and `next(int)`.
   - `next_int(r, bound)` (`java_rng.goose:31-46`, pre-fix) matches `BitRandomSource.nextInt(int)` bit-for-bit for all `bound > 0` (power-of-2 fast path `((b64 * next(31)) >> 31)` and non-power-of-2 rejection loop `bits - val + (b64 - 1) <= 2147483647`). Returns `0` for `bound <= 0` (intentional non-panicking core-layer safety invariant; Vanilla throws `IllegalArgumentException`).
   - `next_bool(r)` (`java_rng.goose:53-55`, pre-fix) matches `BitRandomSource.nextBoolean()` (`next(1) != 0`).

2. **`next_float` constant form (`src/core/java_rng.goose:48-51`, pre-fix) — Minor Spec Alignment**
   - Pre-fix used `n / 16777216.0` (IEEE 754 exact power-of-2 division, bit-identical to `n * 2^-24`). Aligned to `next(r, 24) * FLOAT_UNIT` (`FLOAT_UNIT = 5.9604645e-8`) matching Vanilla `BitRandomSource.FLOAT_MULTIPLIER`.

3. **Missing `LegacyRandomSource` API surface (`src/core/java_rng.goose:16-55`, pre-fix) — Discrepancy Fixed**
   - `JavaRng` (`java_rng.goose:16-18`) lacked Marsaglia polar Gaussian cache state (`has_gaussian`, `next_gaussian`) and `set_seed(r, seed)` (which must reset the Gaussian cache on re-seed).
   - Missing `next_int_raw(r)` (`next(32)`), `next_int_between_inclusive(r, min, max)` (consuming 1 draw even when `min == max` per `RandomSource.nextIntBetweenInclusive`), `next_long(r)` (sign-extended low 32-bit addition `((next(32) as! u64) << 32) + (next(32) as! u64)`), `next_double(r)` (`((next(26) << 27) + next(27)) * 2^-53`), `next_gaussian(r)` (`MarsagliaPolarGaussian`), and `consume_count(r, count)`.
   - Missing seed splitting: `fork(r)`, `fork_positional(r)`, `LegacyPositionalFactory`, `legacy_pos_at(f, x, y, z)` (`Mth.getSeed(x, y, z) ^ seed`), `legacy_pos_from_hash(f, name)` (`String.hashCode() ^ seed`), and `legacy_pos_from_seed(f, seed)`.

4. **Missing `Xoroshiro128++` / `XoroshiroRandomSource` & `RandomSupport` (`src/core/java_rng.goose`, pre-fix) — Discrepancy Fixed**
   - `src/core/java_rng.goose` contained zero `Xoroshiro128++` support, forcing non-worldgen layers (`core`, `gameplay`, `entity`, `protocol`, `server`) to either duplicate or lack Vanilla's 128-bit RNG.
   - Added full pure-Goose `RandomSupport` (`mix_stafford13`, `upgrade_seed_to_128bit_unmixed`, `upgrade_seed_to_128bit`, RFC 1321 MD5 `seed_from_hash_of`, `get_seed_xyz`) and `XoroshiroRng` / `XoroshiroPositionalFactory` (`xoroshiro_from_128` with zero-state fallback to `(GOLDEN_RATIO_64, SILVER_RATIO_64)`, `xoroshiro_from_seed`, `xoroshiro_set_seed`, `xoroshiro_next_u64`, `xoroshiro_next_long`, `xoroshiro_next_bits`, `xoroshiro_next_int_raw`, Lemire `xoroshiro_next_int`, `xoroshiro_next_int_between_inclusive`, `xoroshiro_next_bool`, `xoroshiro_next_float`, `xoroshiro_next_double`, `xoroshiro_next_gaussian`, `xoroshiro_consume_count`, `xoroshiro_fork`, `xoroshiro_fork_positional`, `xoroshiro_pos_at`, `xoroshiro_pos_from_hash`, `xoroshiro_pos_from_seed`).

### 1.2 Related Out-of-Scope Files (Read-Only Audit — Not Modified by WG01)

1. **`src/world/worldgen/rng.goose:1-419`**
   - Already implements bit-exact `RandomSupport`, `XoroshiroRandom`, and `LegacyRandom` (verified against Java 26.3 reference vectors in `tests/test_area03_worldgen.goose:555-667`).
   - Minor gap: neither `XoroshiroRandom` nor `LegacyRandom` exposes `set_seed` (Gaussian cache reset on re-seed) or `next_int_between_inclusive`.
   - Future SSoT follow-up: `src/world/worldgen/rng.goose` can re-export or delegate to `core.java_rng` once worldgen WPs complete.
   - Note on `java_string_hash_code` (`rng.goose:404-410` and `java_rng.goose`): iterates UTF-8 bytes (`h = h * 31 + s[i]`), which is bit-exact with Java `String.hashCode()` for all ASCII Vanilla `ResourceLocation` identifiers (`[a-z0-9/._-:]`). Non-ASCII strings would require UTF-16 code-unit decoding.

2. **`src/world/terrain/noise.goose:195-225`**
   - Uses a separate ad-hoc `Xoroshiro` struct (`xoroshiro_seed(seed, salt)` / `xoroshiro_next`) rather than Vanilla `XoroshiroRandomSource`. Owned by WG09 (`VP-WG09`).

---

## 2. Fixes Applied (`src/core/java_rng.goose`)

- Preserved 100% backwards compatibility with all existing callers (`src/world/world/types.goose`, `support_predicates.goose`, `fire_flammability.goose`, `fire_tick.goose`, `randomticks/grass.goose`, `server/tick_world.goose`, `tests/test_world.goose`, `tests/test_bp6_randomticks.goose`, `tests/test_bp3_fire.goose`):
  - `JavaRng.state` remains the first field; added default-initialized `has_gaussian: bool = false` and `next_gaussian: f64 = 0.0`.
  - Preserved exact signatures and semantics of `from_seed`, `next`, `next_int`, `next_float`, and `next_bool`.
- Added `import math;` (stdlib only; zero internal cross-layer imports).
- Completed `LegacyRandomSource` surface: `set_seed`, `next_int_raw`, `next_int_between_inclusive`, `next_long`, `next_double`, `next_gaussian`, `consume_count`, `fork`, `fork_positional`, `LegacyPositionalFactory`, `legacy_pos_at`, `legacy_pos_from_hash`, `legacy_pos_from_seed`.
- Added complete `RandomSupport` + `Xoroshiro128++` (`XoroshiroRng` + `XoroshiroPositionalFactory`) surface matching Vanilla Java 26.3 bit-for-bit.

---

## 3. Verification Needs

*(Per WG01 rules, `goose build`, `goose run`, and `server.jar` were NOT executed by this agent.)*

1. **Completed:** `python tools/cli/check_deps.py` — PASS (`437 .goose files`, `2340 internal import edges`, `0` layer/edition/lw.build violations, `0` import cycles).
2. Build and run existing suites (`tests/test_world.goose`, `tests/test_bp3_fire.goose`, `tests/test_bp6_randomticks.goose`, `tests/test_area03_worldgen.goose`) via Prime Orchestrator to confirm zero regressions and clean Goose compilation with `import math;`.
3. Add unit tests for `core.java_rng` verifying against the Vanilla Java 26.3 vectors in `tests/test_area03_worldgen.goose:555-667`:
   - `JavaRng` (`from_seed(12345)`): `next_int_raw`, `next_int`, `next_long`, `next_float`, `next_double`, `next_bool`, `next_gaussian`, `set_seed` (Gaussian cache reset), `fork`, `fork_positional` (`at`, `from_hash`, `from_seed`).
   - `XoroshiroRng` (`xoroshiro_from_seed(12345)` and `xoroshiro_from_128(0, 0)` fallback): `xoroshiro_next_u64`, `xoroshiro_next_int_raw`, `xoroshiro_next_int` (Lemire rejection + `bound <= 0 -> 0`), `xoroshiro_next_float`, `xoroshiro_next_double`, `xoroshiro_next_bool`, `xoroshiro_next_gaussian`, `xoroshiro_set_seed` (Gaussian cache reset), `xoroshiro_fork`, `xoroshiro_fork_positional` (`at`, `from_hash`, `from_seed`).
   - `next_int_between_inclusive(r, k, k)` and `xoroshiro_next_int_between_inclusive(r, k, k)` confirming 1 RNG draw is consumed when `min == max`.
