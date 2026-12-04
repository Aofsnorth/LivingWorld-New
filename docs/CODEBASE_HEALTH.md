# LivingWorld-New Codebase Health & Hygiene Report (`D7` / `D8`)

- **Audit Date:** `2026-12-04`
- **Baseline Branch:** `refactor/modular-architecture` (ADR-0006 modular refactoring & architecture quality gates)
- **Automated Checks:**
  - `python -X utf8 tools/cli/check_deps.py` — **`PASS`** (exit `0`; `402` `.goose` files, `2,190` edges, **`0` violations**, **`0` cycles**, bijective `src/lw.build` C check, **`0` empty directories**)
  - `python -X utf8 tools/codegen/gen_indexes.py --check` — **`PASS`** (exit `0`; `466` `.goose` files, `sha256=4003829d6032`)
  - `python -X utf8 tools/cli/wp_status.py --check-ownership` — **`PASS`** (exit `0`; `415/415` mapped, **`0` orphans**, **`0` duplicates**, **`0` stale**)
  - `python -X utf8 tools/cli/run_ci.py` — **`PASS`** (`61/61` CI steps passing, including `test_registration_check` `64/64` and `generated_provenance_check` `3/3`)

## 1. Source File Size Governance (`src/**/*.goose`)

Total `.goose` source files audited: **`402`** (`118,248` total LOC across `src/`).

| Size Bucket (LOC) | File Count | Policy Status |
| :--- | ---: | :--- |
| `<= 300` LOC (Preferred) | `197` | **Healthy** (`49.0%` of codebase) |
| `301 – 500` LOC (Acceptable cohesive) | `167` | **Healthy** (`41.5%` of codebase) |
| `501 – 800` LOC (Review band) | `36` | **Monitored** (`max` logic file = `737` LOC in `src/world/chunk_access.goose`) |
| `801 – 1,000` LOC (Justification & refactor assessment required) | **`0`** | **100% Resolved** (all prior `801–1,000` LOC logic files split in ADR-0006) |
| `> 1,000` LOC (Pure data tables only; `<= 2,000` hard cap) | `2` | **Compliant** (`src/command/data/recipe_book_a.goose` `1,112` LOC, `recipe_book_b.goose` `1,106` LOC — pure recipe catalog tables) |
| `> 2,000` LOC (Prohibited) | **`0`** | **100% Compliant** (`line_cap_check` PASS) |

### Native C Sidecar (`src/native/**/*.c`), `tests/`, & `tools/` Summary

| Scope | Extension | Files | Total LOC | `> 500` LOC | `> 1,000` LOC | Notes |
| :--- | :--- | ---: | ---: | ---: | ---: | :--- |
| `src/` | `.goose` | `402` | `118,248` | `38` | `2` | **100% Compliant** (`max` logic = `737` LOC; `2` pure recipe data tables `<= 1,112` LOC) |
| `src/native/data/` | `.c` (auto-gen) | `3` | `52,570` | `3` | `3` | Exempt auto-generated lookup tables (`lw_block_table_26_3.c`, `lw_bedrock_26_66_data.c`, `lw_java_26_3_sync.c`); provenance verified by CI |
| `src/native/` | `.c` (manual) | `9` | `7,405` | `7` | `4` | Decomposed in ADR-0006 (`lw_png.c` `264`, `lw_net_console_http.c` `408`, `lw_dtls_x509.c` `632` extracted; max = `lw_steel_bridge.c` `1,380` LOC) |
| `tests/` | `.goose` | `65` | `35,343` | `26` | `11` | `64/64` `test_*.goose` suites verified registered in CI (`test_registration_check` PASS) |
| `tools/` | `.goose` | `6` | `266` | **`0`** | **`0`** | All CLI `.goose` tools `<= 500` LOC |
| `tools/` | `.py` | `88` | `39,572` | `30` | `9` | Harnesses/codegen/benchmarks (`36/36` `tools/cli` unit tests PASS) |

## 2. Files Requiring Explicit Assessment (`801–1,000` LOC in `src/**/*.goose`)

**None (`0` files).** Both previously flagged files were cleanly decomposed under ADR-0006:
- `src/world/chunk_sections.goose` (`902` -> `558` LOC) — serialization/compaction helpers extracted to `src/world/chunk_compact.goose` (`355` LOC).
- `src/command/cmd_parity_world.goose` (`848` LOC) — reorganized into `src/command/handlers/` alongside the full `data/parser/selector/state/handlers/engine` command package split.

## 3. Largest Monitored `.goose` Files (`501–800` LOC — Top 10)

| File | LOC | Responsibility |
| :--- | ---: | :--- |
| `src/world/chunk_access.goose` | `737` | Chunk lookup, block get/set, heightmap updates |
| `src/world/world/blocks.goose` | `722` | World-level block access (`get_block`, `get_block_or_air`, `set_block`, neighbor hooks) |
| `src/protocol/bedrock/nethernet/sctp.goose` | `702` | Bedrock `1.26.66` NetherNet SCTP framing & reliability |
| `src/command/cmd_parity_player.goose` | `675` | Player-targeted vanilla commands (`/effect`, `/xp`, `/gamemode`, `/attribute`, etc.) |
| `src/protocol/bedrock/raknet.goose` | `675` | Legacy/LAN RakNet framing adapter |
| `src/protocol/bedrock_packets/chunks.goose` | `666` | Bedrock subchunk v8/v9 & LevelChunk encoders |
| `src/protocol/bedrock/session.goose` | `665` | Bedrock session lifecycle & async chunk streaming |
| `src/world/world/support.goose` | `665` | Block placement support & attachment rules |
| `src/command/cmd_world_blocks.goose` | `651` | `/setblock`, `/fill`, `/clone` world block commands |
| `src/command/advancement_store.goose` | `642` | Advancement state tracking & criterion persistence |

## 4. Directory, Dependency, Ownership, Link & Worktree Hygiene

- **Empty Directories:** **`0`** across all `68` scanned repository directories (`src/`, `tests/`, `tools/`, `docs/`, etc.); `0` `.gitkeep`/placeholder-only directories.
- **`src/worldconvert` Verification:** Confirmed absent on disk and in git (`0` references to `src/worldconvert`; moved to `src/world/convert.goose` in `5153e40`). Both stale references to `tools/worldconvert.goose` (`.github/workflows/release.yml:134,149` and `docs/PARITY.md:154`) were fixed to `tools/cli/worldconvert.goose` in W18-T06.
- **Circular Dependencies:** **`0`** (`tools/cli/check_deps.py` enforces strict acyclic layered DAG across `395` files and `2,148` edges).
- **Generated Index Drift:** **`0`** (`tools/codegen/gen_indexes.py --check` passes across `459` `.goose` files).
- **Ownership Coverage:** **`100%`** (`405/405` tracked source files mapped in `docs/OWNERSHIP.md`, `0` orphans, `0` duplicates, `0` stale).
- **Internal `docs/` Links:** **`0` broken** (`39/39` internal relative links verified across `402` `.md` files).
- **Module & Script Hygiene:** **`0`** orphaned `.c` files (`9/9` wired in `src/lw.build`), **`0`** completely unreferenced `.goose` modules (`8` runtime-unwired test-only modules audited in Section 5 below), **`0`** undocumented non-test `tools/` scripts (`71/71` documented in `tools/README.md` after adding the `5` missing scripts in W18-T06), and **`0`** stray temp/backup/binary artifacts tracked in git (`1,047` tracked files).
- **Recent Hygiene Completed:**
  - **W18-T06 (`2026-12-03`):** Resolved all `W17-T12` follow-ups (`2` stale `tools/worldconvert.goose` paths fixed, `5` missing scripts added to `tools/README.md`, `8` test-only runtime-unwired `.goose` modules audited in Section 5); pruned `9` verified 100%-merged & clean `W17` worktrees (`W17-T02`..`T04`, `W17-T06`..`T08`, `W17-T10`..`T12`; registered worktrees reduced `22` -> `13`); preserved `W17-T01` (unmerged commit `15e7b32`), `W17-T05` (dirty `config/ops.txt`), `W17-T09` (dirty `src/protocol/java/play_world_interact.goose`), `main`, `INT-STAGE`, `W13-BS01`, `W13B-12`, and all `wt_w18/*`. Full report in [docs/work/W18-T06.md](work/W18-T06.md).
  - **W17-T12 (`2026-12-03`):** Pruned `8` verified-merged stale `W15` worktrees (`W15-P01`..`W15-P04`, `W15-PF01`..`W15-PF04`; registered worktrees reduced `24` → `16`); preserved `INT-STAGE`, all `wt_w17/*`, dirty `W13-BS01`, and locked `W13B-12`. Full audit recorded in [docs/work/W17-T12.md](work/W17-T12.md).
  - **W15-PF04 (`30d9805`):** Pruned `65` merged/obsolete worker worktrees.
  - **Dead-code fix (`c463b67`):** Removed dead namespaced `fn main()` from `tests/test_bedrock_chunk_queue.goose`.

## 5. Audit of Test-Only Runtime-Unwired `.goose` Modules (`8` Modules, `2,408` LOC)

All `8` `.goose` modules below are tracked in `docs/OWNERSHIP.md`, indexed in `tools/codegen/generated_module_index.json`, and actively verified by CI unit/parity tests, but are not yet transitively imported by `livingworld.goose`:

| Module | LOC | Purpose | Active Test / Tool Callers | Runtime Status & Disposition |
| :--- | ---: | :--- | :--- | :--- |
| `src/entity/piglin.goose` | `284` | Vanilla `26.3` Piglin bartering loot table (weight `469`, `19` entries incl. `dried_ghast`), gold-armor neutrality & aggro rules | `tests/test_area09_villagers_bosses.goose` | **Keep & wire** — Complete self-contained gameplay module; wire into mob interaction/tick loop when Piglin bartering runtime hook is scheduled. |
| `src/protocol/bedrock/chunk_queue.goose` | `638` | Bedrock `26.66` (Protocol `2225`) O(1) chunk streaming queue & tick-budgeted pacer | `tests/test_bedrock_chunk_queue.goose` | **Keep & wire** — Staged replacement for legacy Bedrock chunk queue (`session.goose`); wire once Bedrock streaming cutover WP runs. |
| `src/protocol/bedrock_packets/subchunk_enc.goose` | `471` | Zero-alloc Bedrock `2225` SubChunk serializer (generation-stamped palette interning, adaptive `0..16`-bpb PalettedStorage) | `tests/test_bedrock_subchunk_enc.goose`, `tools/bench/bench_bedrock_latency.py`, `tools/cli/run_ci.py` | **Keep & wire** — Benchmarked hot-path encoder ready to replace legacy encoder in `bedrock_packets/chunks.goose`. |
| `src/world/convert_bedrock.goose` | `99` | Bedrock `26.66` LevelDB chunk key encoding, `level.dat` header (`storage_version=10`), and cross-edition metadata bridge | `tests/test_area12_ws5_bedrock_save.goose` | **Keep (CLI/converter)** — Standalone Bedrock save/conversion bridge; wire into `tools/cli/worldconvert.goose` when LevelDB export lands. |
| `src/world/worldgen/density.goose` | `319` | Exact Java `26.3` `DensityFunction` graph & evaluator (`27` symbols; imports `noise` & `spline`) | `tests/test_area03_worldgen.goose` | **Keep (staged native-Goose WG)** — Part of pure-Goose Java `26.3` worldgen parity foundation alongside `steel_bridge` runtime; preserve for pure-Goose fallback/parity tests. |
| `src/world/worldgen/noise.goose` | `311` | Exact Java `26.3` `ImprovedNoise`, `PerlinNoise` stack & `NormalNoise` primitives | `src/world/worldgen/density.goose`, `tests/test_area03_worldgen.goose` | **Keep (staged native-Goose WG)** — Core noise substrate consumed by `worldgen/density.goose` and Area 03 parity tests. |
| `src/world/worldgen/spline.goose` | `110` | Exact Java `26.3` `CubicSpline` inline-arena evaluator (Hermite + linear extrapolation) | `src/world/worldgen/density.goose`, `tests/test_area03_worldgen.goose` | **Keep (staged native-Goose WG)** — Spline evaluator consumed by `worldgen/density.goose` and Area 03 parity tests. |
| `src/world/worldgen/pipeline.goose` | `176` | Java `26.3` `ChunkStatus` (`0..11`) pipeline, exact heightmaps, per-section counts & Bedrock statistical parity helpers | `tests/test_area03_worldgen.goose` | **Keep (staged native-Goose WG)** — Pipeline/heightmap parity foundation verified in Area 03 tests; retain for pure-Goose worldgen integration. |
