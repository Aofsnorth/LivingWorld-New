---
id: W9-B2-FIX-CHUNK-BCE-01
owner: worker
branch: wp/w9-b2-fix-chunk-bce-01
status: done
deps: []
---

# W9-B2-FIX-CHUNK-BCE-01 — Fix `checkfree` Bounds-Check Elimination in `chunk_access.goose`

## Brief
Fixes the sole CI failure (`53/54` -> `54/54`) on `goose_standalone:test_area02_bedrock_protocol`:
`src/world/chunk_access.goose:314,318,324: error: checkfree fn chunk::get_biome_3d / set_biome_3d / get_biome keeps a bounds check`.

## Changes (Owned Paths Only)
- `src/world/chunk_access.goose`:
  - `get_biome_3d`: Bind `let idx = biome_index(lx, y, lz);` and guard `if idx < 0 || idx >= c.biomes.len { return BIOME_PLAINS; }` before indexing `c.biomes[idx]`.
  - `set_biome_3d`: Bind `let idx = biome_index(lx, y, lz);` and guard `if idx < 0 || idx >= c.biomes.len { return; }` before writing `c.biomes[idx]`.
  - `get_biome`: Bind `let hi = (lz * 16 + lx) as i64;` and guard `if hi < 0 || hi >= c.heightmap.len { return BIOME_PLAINS; }` before indexing `c.heightmap[hi]`.
- `docs/work/W9-B2-FIX-CHUNK-BCE-01.md`: Added this work-package report.

## Verification Results
All checks ran inside `D:\LivingWorld-New\.cache\wt_w9\W9-B2-FIX-CHUNK-BCE-01`:
- `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/test_area02_bedrock_protocol.goose` — **PASS** (`[PASS] test_area02_bedrock_protocol`)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2186 internal import edges`, 0 violations, 0 cycles)

## ICRs
None.
