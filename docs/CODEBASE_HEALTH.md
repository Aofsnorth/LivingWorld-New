# LivingWorld-New Codebase Health & Hygiene Report (`D7` / `D8`)

- **Audit Date:** `2026-12-07`
- **Baseline Branch:** `main @ 3fee7e9` (+ VP Waves 1–8 working tree; `80` coding-agent subagents completed across Waves 1–8: `VP-PF07`/`PF08`/`PF09`, `VP-QA09`, `PLAN-AUDIT-ADD-AGENTS` Hard Veto blockers, and Wave 6–8 protocol/perf/parity fixes)
- **Automated Checks:**
  - `goose build -o livingworld.exe` — **`PASS`** (**`0` compiler warnings**)
  - `python -X utf8 tools/cli/check_deps.py` — **`PASS`** (exit `0`; `439` `.goose` files, **`0` violations**, **`0` cycles**, bijective `src/lw.build` C check, **`0` empty directories**)
  - `python -X utf8 tools/cli/check_governance.py` — **`PASS`** (exit `0`; **`0` violations**)
  - `python -X utf8 tools/cli/wp_status.py --check-ownership` — **`PASS`** (exit `0`; **`453/453`** source files mapped, **`0` orphans**, **`0` duplicates**, **`0` stale**)
  - `python -X utf8 tools/cli/run_ci.py --only-static-checks` — **`PASS`**; `python -X utf8 tools/cli/run_ci.py --only-py-tests` — **`PASS`**; full post-Wave-8 Goose test suite execution (`run_ci.py`) pending Prime Orchestrator integration run.

## 1. Source File Size Governance (`src/**/*.goose`)

Total `.goose` source files audited: **`439`** (`161,958` total LOC across `src/`).

| Size Bucket (LOC) | File Count | Policy Status |
| :--- | ---: | :--- |
| `<= 300` LOC (Preferred) | `170` | **Healthy** (`38.7%` of codebase) |
| `301 – 500` LOC (Acceptable cohesive) | `159` | **Healthy** (`36.2%` of codebase) |
| `501 – 800` LOC (Review band) | `96` | **Monitored** (`21.9%` of codebase) |
| `801 – 1,000` LOC (Justification & refactor assessment required) | **`9`** | **Tracked for decomposition** (see Section 2) |
| `> 1,000` LOC (`<= 2,000` hard cap) | **`5`** | **`2` pure recipe data tables** (`recipe_book_a.goose` `1,112`, `recipe_book_b.goose` `1,106`) + **`3` logic files tracked for split** (`player_meta_score.goose` `1,243`, `mobspawn.goose` `1,220`, `session.goose` `1,004`) |
| `> 2,000` LOC (Prohibited) | **`0`** | **100% Compliant** (`line_cap_check` PASS) |

### Native C Sidecar (`src/native/**/*.c`), `tests/`, & `tools/` Summary

| Scope | Extension | Files | Total LOC | Notes |
| :--- | :--- | ---: | ---: | :--- |
| `src/` | `.goose` | `439` | `161,958` | **`0` files `> 2,000` LOC** (`max` logic = `1,243` LOC; `3` logic files `> 1,000` and `9` in `801–1,000` tracked in Section 2) |
| `src/native/data/` | `.c` (auto-gen) | `3` | `52,570` | Exempt auto-generated lookup tables (`lw_block_table_26_3.c`, `lw_bedrock_26_66_data.c`, `lw_java_26_3_sync.c`); provenance verified by CI |
| `src/native/` | `.c` (manual) | `10` | `8,123` | `max` = `lw_steel_bridge.c` (`1,405` LOC); shared `lw_outbuf.h` added and `PF08-01..12` security fixes landed |
| `tests/` | `.goose` | `81` | `51,277` | `79` `test_*.goose` suites partitioned cleanly across `run_tests.goose` (`20`) and `STANDALONE_GOOSE_TESTS` (`59`) |
| `tools/` | `.py` | `101` | `46,013` | Harnesses, codegen, benchmarks, and CI/governance tooling |

## 2. Files Requiring Explicit Assessment (`> 800` LOC in `src/**/*.goose`)

- **`> 1,000` LOC non-data logic files (`3` files — scheduled for modular split; all `< 2,000` hard cap):**
  - `src/command/handlers/player_meta_score.goose` (`1,243` LOC)
  - `src/entity/mobspawn.goose` (`1,220` LOC)
  - `src/protocol/bedrock/session.goose` (`1,004` LOC)
- **`801 – 1,000` LOC files (`9` files — monitored for decomposition):**
  - `src/world/persistence/chunks.goose` (`963`), `src/protocol/bedrock_packets/handshake_cmd_specs.goose` (`930`), `src/command/handlers/parity_player.goose` (`907`), `src/protocol/bedrock/play_break.goose` (`893`), `src/command/engine/dispatch_exec_cond.goose` (`848`), `src/protocol/crossplay/chat_pl9.goose` (`841`), `src/entity/mob/vanilla_registry.goose` (`840`), `src/protocol/bedrock/nethernet/sctp.goose` (`831`), `src/protocol/java_packets/commands_ext.goose` (`822`).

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
- **Circular Dependencies:** **`0`** (`tools/cli/check_deps.py` enforces strict acyclic layered DAG across `439` `.goose` files and `2,349` edges).
- **Generated Index Drift:** Refresh via `tools/codegen/gen_indexes.py --write` & `--check` before commit after Wave 1–4 edits land.
- **Ownership Coverage:** **`100%`** (`453/453` source files mapped in `docs/OWNERSHIP.md`, `0` orphans, `0` duplicates, `0` stale).
- **Internal `docs/` Links:** **`0` broken** (`tools/cli/check_governance.py` verified `250` relative links; broken `../bench/RESULTS.md` link in `docs/RISK_REGISTER.md` replaced with `PERF_LOG.md`).
- **Module & Script Hygiene:** **`0`** orphaned `.c` files (`10/10` manual `.c` + `3/3` data LUTs wired in `src/lw.build`), **`0`** completely unreferenced `.goose` modules (`8` runtime-unwired test-only modules audited in Section 5 below), and **`0`** stray temp/backup/binary artifacts tracked in git.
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
