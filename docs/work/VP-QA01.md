# VP-QA01: Block & Block-State Coverage Audit (Read-Only)

- **Work Package**: `VP-QA01` (read-only QA audit)
- **Status**: `audited`
- **Target**: Java Edition `26.3` (`1,286` blocks, `35,723` block states)
- **Files Inspected**:
  - `docs/COVERAGE_REPORT.md` (47,178 lines, 6.66 MB)
  - `docs/PARITY.md` (line 17)
  - `tools/difftest/coverage_report.py` (lines 274–280)
  - `tools/difftest/runtime_coverage.py` (lines 915–939, 1009–1010)
  - `tools/difftest/scenarios/registry_cov_blocks_shard_{0..3}.json`
  - All 65 scenario files under `tools/difftest/scenarios/*.json`

## Critical Parity Finding: Static Reference Inflation vs. Executable Coverage

`docs/COVERAGE_REPORT.md` reports **`block: 1286/1286 (100.00%)`** and **`block_state: 35723/35723 (100.00%)`** (overall `46955/46955`), with a line-3 caveat stating `Static references only`. That 100% figure does **not** reflect executable scenarios or live paired oracle coverage:

| Metric | Reported Static (`COVERAGE_REPORT.md`) | Block Registry Shards (`shard_{0..3}`) | All 65 Scenario Files (Executable `setblock`/`fill`) | Paired Runtime (`docs/PARITY.md:17`) |
| --- | ---: | ---: | ---: | ---: |
| Unique `block` | 1,286 / 1,286 (100.00%) | 93 / 1,286 (7.23%) | 1,286 / 1,286 (100.00%) | 1,249 / 1,286 (97.12%) |
| Unique `block_state` | 35,723 / 35,723 (100.00%) | 720 / 35,723 (2.02%) | 2,090 / 35,723 (5.85%) | Not reported |
| Strict Parity Certified | N/A | N/A | N/A | 0 |

### Root Causes Verified in Source

1. **Declarative Metadata Trusted Verbatim (`tools/difftest/coverage_report.py:274-280`)**:
   - The 4 block shard files (`registry_cov_blocks_shard_{0..3}.json`) contain 4 shards × 18 scenarios × 10 steps = **72 scenarios and only 720 executable `setblock` steps** (covering 93 unique blocks and 720 unique state strings = `2.02%` of `35,723`).
   - All `35,723` `block_state` entries are credited from declarative `coverage_references.block_state` JSON arrays attached to scenario metadata without requiring an executable step or server packet observation.
2. **Stale Static Report Artifact (`docs/COVERAGE_REPORT.md`)**:
   - Generated from 40 scenario files / 51 tests, whereas the repository currently contains **65 scenario files / 79 tests**.
3. **Runtime Packet Decoding Gap (`tools/difftest/runtime_coverage.py`)**:
   - `_decode_packet_observations` records `block`/`block_state` observations from `minecraft:block_update` (`915-924`) and `minecraft:section_blocks_update` (`925-939`).
   - `minecraft:level_chunk_with_light` (`1009-1010`) only calls `_decode_level_chunk_biomes` and does **not** decode or record chunk-section block states.
4. **Missing Persisted Runtime Coverage Artifact**:
   - No machine-readable runtime coverage JSON report is persisted in `docs/`, `tools/difftest/`, or `.cache/`.
   - `docs/PARITY.md:17` cites Wave 18 paired runtime block coverage at `1,249 / 1,286` (`97.12%`, leaving **37 live blocks unverified**), omits a paired `block_state` metric, and notes `Strict parity certified count remains 0`.

## Recommended Follow-Ups (Outside Read-Only Scope)

1. Split `coverage_report.py` output into two distinct columns: **Executable Steps** vs. **Metadata `coverage_references`** (never merge them into a single headline `%`).
2. Decode chunk-section block palettes in `runtime_coverage.py` when inspecting `minecraft:level_chunk_with_light` (`1009-1010`).
3. Persist a machine-readable JSON artifact from paired live oracle runs (covering both `block` and `block_state`, including the 37 unverified live blocks).
4. Expand executable state-variant scenarios beyond `2,090 / 35,723` (`5.85%`), prioritizing high-value stateful blocks (stairs, slabs, redstone, doors, trapdoors, fences, walls, waterlogged, oxidizable copper, and 26.3 additions).

## Verification Notes

- Read-only audit: zero source/tool/scenario files modified; only `docs/work/VP-QA01.md` written.
