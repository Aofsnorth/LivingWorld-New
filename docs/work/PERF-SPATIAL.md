# PERF-SPATIAL: Spatial Hash Grid, Collision & Interest Management Optimization

- **Subagent**: S10-PERF-SPATIAL (Subagent #4, Squad 10)
- **Branch / Commit**: `wp/s10-perf-spatial` @ `bba6d32`
- **Worktree**: `.cache/worktrees/s10_perf_spatial`
- **Owned Paths**: `src/entity/spatial.goose` (worktree), `docs/work/PERF-SPATIAL.md`

## 1. Caller & Bottleneck Audit

Callers identified via `find_references`:
- `src/entity/mob/brain.goose`: builds `s.push_bodies` (`spatial::Body[>..<]`) per tick for alive mobs within simulation distance, calls `spatial::resolve_pushes_with_scratch(s.push_bodies, s.push_next)`.
- `src/entity/mob/types.goose`: owns `push_bodies: spatial::Body[>..<]` and `push_next: i32[>..<]`.
- `tests/test_area08_mobs.goose`: asserts `resolve_pushes_with_scratch` reuse and `scratch_next.len == 2`.
- `tests/test_entity.goose`: tests `cell_hash` bounds on negative coords, `resolve_pushes`, and `resolve_player_pushes`.

Key bottlenecks found in baseline `src/entity/spatial.goose`:
1. **By-value `Player` struct copies in `resolve_player_pushes`**: `let p = pmgr.players[i]`, `let a = pmgr.players[i]`, and `let pb = pmgr.players[j]` copied multi-KB `Player` structs on every neighbor check in the inner loop.
2. **XOR hash 3x3 self-collisions**: `(ux * 73856093) ^ (uz * 19349663) & 127` caused **2,048** 3x3 neighborhood self-collisions across a 64x64 cell grid (50% of cells), double-visiting colliding buckets and over-pushing bodies by ~20% vs the O(N²) oracle.
3. **Linked-list pointer chasing + surviving BCE checks**: `head[b]` / `next[j]` prevented bounds-check elimination on `bodies[j]`, `pmgr.players[j]`, and `next[j]` (**2 kept** in `livingworld.goose`, **6 kept** in `tests/run_tests.goose`).
4. **Redundant work per body**: 18 hash multiplications per 3x3 query, `floor(x / 2.0)` division instead of `* 0.5`, no empty-cell occupancy bitmask, and asymmetric pair checks in `resolve_pushes_with_scratch` (evaluating every colliding pair and `sqrt(d2)` twice).
5. **No reusable spatial query primitive**: No zero-allocation `SpatialGrid` for collision AABB or interest-management radius queries, and no scratch-reusing variant of `resolve_player_pushes`.

## 2. Optimizations Implemented (`src/entity/spatial.goose`)

- **Contiguous CSR Spatial Layout (`GRID_BUCKETS = 256`, `OCC_WORDS = 4`)**: Replaced linked-list `head`/`next` chasing with counting-sort CSR (`counts`, `starts`, `cursor`, contiguous `sorted` / `GridEntry` slices) plus a 256-bit register-resident occupancy bitmask (`occ: u64[4]`) for O(1) empty-cell early-outs.
- **Collision-Free Additive Prime Hash & Incremental 3x3 Stepping**: Switched `cell_hash` to `((ux * HASH_P1 + uz * HASH_P2) & GRID_MASK) as i64`, eliminating 100% of 3x3 self-collisions (`ddx*93 + ddz*95 != 0 mod 256` for all `ddx, ddz in [-2..2]`) and reducing 3x3 neighborhood hashing from 18 multiplies to 2 multiplies + 9 adds. Replaced `/ 2.0` with exact `* 0.5` (`INV_CELL_SIZE`).
- **Symmetric Pair Resolution (`j > i`) & Register Hoisting**: `resolve_pushes_csr` hoists `bodies[i]` into locals and resolves each colliding pair `(i, j)` once, cutting pair checks and `sqrt()` calls in half while matching the O(N²) brute-force oracle to `0.0` max error.
- **Compact Player Snapshots & Zero-Alloc Scratch (`PlayerPushScratch`)**: `resolve_player_pushes_with_scratch` binds `pmgr.players[i]` by reference (`.=`), packs only active players into contiguous 40-byte `PushPlayerCompact` entries, early-outs when `< 2` active players, and reuses caller buffers with zero per-tick allocations. `resolve_player_pushes` retains its exact public signature.
- **Zero-Alloc `SpatialGrid` for Interest Management & Broadphase**: Added `SpatialGrid` (`GridEntry` inline coords + CSR + `occ` bitmask), `grid_clear`, `grid_build_bodies`, `grid_query_radius_xz`, and `grid_query_aabb_xz` with 256-bit `visited` bucket deduplication and automatic contiguous linear-scan fallback when query cell span `>= GRID_BUCKETS`.
- **`checkfree fn` & 100% BCE Cleanliness**: Annotated `cell_hash`, `cell_coord`, `cell_coord_scaled`, `clamp_f64`, `occ_set`, `occ_has`, `resolve_pushes_csr`, `resolve_player_pushes_csr`, and `grid_build_bodies_csr` as `checkfree fn`.

## 3. Before / After Deterministic Proxy Metrics & BCE Counts

Measured via isolated Goose benchmark (`.cache/tmp/PERF-SPATIAL/bench_spatial.goose` & `verify_oracle.goose`, 200 ticks, MSVC release build) and `goose check --bce-lines`:

| Metric | Before | After | Delta / Improvement |
|---|---|---|---|
| BCE kept in `livingworld.goose` (`spatial.goose`) | 19 elided, **2 kept** | 31 elided, **0 kept** | **-100% kept checks (0 kept)** |
| BCE kept in `tests/run_tests.goose` (`spatial.goose`) | 47 elided, **6 kept** | 95 elided, **0 kept** | **-100% kept checks (0 kept)** |
| BCE kept across all `SpatialGrid` APIs (`verify_oracle`) | N/A | 145 elided, **0 kept** | **0 kept checks** |
| 3x3 hash self-collisions (64x64 cell grid) | **2,048** | **0** | **-100% (fixes double-push bug)** |
| Hash multiplies per 3x3 neighborhood query | 18 | 2 | **9x fewer multiplies** |
| Mob push pair evaluations / `sqrt` calls | 2x per pair | 1x per pair (`j > i`) | **2x fewer pair checks & sqrts** |
| Mob push proxy (200 bodies x 200 ticks) | 6.473 ms | 4.451 ms | **1.45x faster (-31.2%)** |
| Mob push max error vs O(N²) oracle | ~20% (XOR double-push) | **0.0** | **Bit-exact physics parity** |
| Player push proxy (100 players x 200 ticks, alloc API) | 164.291 ms | 2.715 ms | **60.5x faster (-98.3%)** |
| Player push proxy (100 players x 200 ticks, scratch API) | N/A | 2.362 ms | **69.5x faster vs baseline** |
| Interest-mgmt radius query (2,000 queries, 200 entities) | N/A | 0.426 ms (0.21 µs/q) | **Zero-alloc, 101,700 hits verified** |

## 4. Mandatory 5-Command Gate Verification

All 5 commands passed in `.cache/worktrees/s10_perf_spatial` with **0 errors, 0 warnings**:
1. `goose format --check src tests tools livingworld.goose` — PASS
2. `goose check livingworld.goose` — PASS
3. `goose check tests/run_tests.goose` — PASS
4. `goose run tests/run_tests.goose` — PASS (`ALL TESTS PASSED`)
5. `goose build -o .cache/tmp/PERF-SPATIAL/livingworld.exe livingworld.goose` — PASS

## 5. Interface Change Requests (for Orchestrator / Follow-up WPs)

- None required for backwards compatibility (all existing callers compile and pass unchanged).
- Optional follow-up: `src/server/server_loop.goose` and `src/entity/mob/brain.goose` can adopt `spatial::PlayerPushScratch` + `spatial::resolve_player_pushes_with_scratch` and `spatial::SpatialGrid` (`grid_build_bodies` / `grid_query_radius_xz`) for zero-allocation interest management in their respective WPs.
