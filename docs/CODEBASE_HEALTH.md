# LivingWorld-New Codebase Health & Hygiene Report (`D7` / `D8`)

- **Audit Date:** `2026-12-03`
- **Baseline Commit:** `32e043f` (`wp/w18-t06-hygiene-prune-w17`; worktree merge checks against `staging/w8-batch1` at `bea8dad`)
- **Automated Checks:**
  - `python -X utf8 tools/cli/check_deps.py` — **`PASS`** (exit `0`; `395` `.goose` files, `2,148` edges, **`0` violations**, **`0` cycles**)
  - `python -X utf8 tools/codegen/gen_indexes.py --check` — **`PASS`** (exit `0`; `459` `.goose` files, `sha256=9b28e126d6ae`)
  - `python -X utf8 tools/cli/wp_status.py --check-ownership` — **`PASS`** (exit `0`; `405/405` mapped, **`0` orphans**, **`0` duplicates**, **`0` stale**)
  - Internal `docs/` Markdown Link Audit — **`PASS`** (`402` `.md` files scanned, `39/39` internal links valid, **`0` broken links**)

## 1. Source File Size Governance (`src/**/*.goose`)

Total `.goose` source files audited: **`395`** (`114,119` total LOC across `src/`).

| Size Bucket (LOC) | File Count | Policy Status |
| :--- | ---: | :--- |
| `<= 300` LOC (Preferred) | `196` | **Healthy** (`49.6%` of codebase) |
| `301 – 500` LOC (Acceptable cohesive) | `166` | **Healthy** (`42.0%` of codebase) |
| `501 – 800` LOC (Review band) | `31` | **Monitored** (includes `async_gen.goose` `522` LOC) |
| `801 – 1,000` LOC (Justification & refactor assessment required) | `2` | **Assessed below** |
| `> 1,000` LOC (Decompose) | **`0`** | **100% Compliant** (hard `2,000` LOC cap & `1,000` LOC target both satisfied) |
| `> 10,000` LOC (Prohibited) | **`0`** | **100% Compliant** |

### Native C Sidecar (`src/native/**/*.c`), `tests/`, & `tools/` Summary

| Scope | Extension | Files | Total LOC | `> 500` LOC | `> 1,000` LOC | Notes |
| :--- | :--- | ---: | ---: | ---: | ---: | :--- |
| `src/` | `.goose` | `395` | `114,119` | `33` | **`0`** | **100% Compliant** (`max = 902` LOC) |
| `src/native/data/` | `.c` (auto-gen) | `3` | `52,569` | `3` | `3` | Exempt auto-generated lookup tables (`lw_block_table_26_3.c`, `lw_bedrock_26_66_data.c`, `lw_java_26_3_sync.c`) |
| `src/native/` | `.c` (manual) | `6` | `7,311` | `6` | `5` | Monitored refactor candidates (`lw_net_transport.c` `1,474`, `lw_dtls_crypto.c` `1,454`, `lw_steel_bridge.c` `1,380`, `lw_net.c` `1,339`, `lw_crypto_asym.c` `1,038`; `lw_crypto.c` `626`) |
| `tests/` | `.goose` | `65` | `35,343` | `26` | `11` | Integration/parity test suites (`max = 2,746` LOC in `tests/test_crossplay.goose`) |
| `tools/` | `.goose` | `6` | `266` | **`0`** | **`0`** | All CLI `.goose` tools `<= 500` LOC |
| `tools/` | `.py` | `88` | `39,389` | `30` | `9` | Harnesses/codegen/benchmarks (`max = 2,996` LOC in `tools/bench/bench_mspt.py`) |

## 2. Files Requiring Explicit Assessment (`801–1,000` LOC in `src/**/*.goose`)

| File | LOC | Responsibility | Assessment & Refactoring Plan |
| :--- | ---: | :--- | :--- |
| `src/world/chunk_sections.goose` | `902` | Paletted chunk section storage (`0..23`), bit-packing, indirect/direct palette promotion, block/sky light nibbles | **Cohesive hot kernel** — Tightly coupled data-oriented bit-packed layout; keep unified until `bots20`/soak benchmarks finalize, then evaluate splitting lighting nibble helpers (`~250` LOC) into `chunk_sections_light.goose` with zero parity/perf regression. |
| `src/command/cmd_parity_world.goose` | `848` | Vanilla `26.3` world/gamerule/weather/time/difficulty/tick command handlers | **Refactor candidate** — Cohesive command dispatch module, but can be cleanly decomposed into `cmd_parity_world_time.goose` and `cmd_parity_world_rules.goose` in a dedicated behavior-preserving refactor WP. |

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
