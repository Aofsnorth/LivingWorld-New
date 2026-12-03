# LivingWorld-New Codebase Health & Hygiene Report (`D7` / `D8`)

- **Audit Date:** `2026-12-03`
- **Baseline Commit:** `b3aa143` (`feat/w17-t12-hygiene-prune`; worktree merge checks against `staging/w8-batch1` at `3941060`)
- **Automated Checks:**
  - `python -X utf8 tools/cli/check_deps.py` — **`PASS`** (exit `0`; `395` `.goose` files, `2,146` edges, **`0` violations**, **`0` cycles**)
  - `python -X utf8 tools/codegen/gen_indexes.py --check` — **`PASS`** (exit `0`; `459` `.goose` files, `sha256=9b28e126d6ae`)
  - `python -X utf8 tools/cli/wp_status.py --check-ownership` — **`PASS`** (exit `0`; `405/405` mapped, **`0` orphans**, **`0` duplicates**, **`0` stale**)
  - Internal `docs/` Markdown Link Audit — **`PASS`** (`395` `.md` files scanned, `36/36` internal links valid, **`0` broken links**)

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
- **`src/worldconvert` Verification:** Confirmed absent on disk and in git (`0` references to `src/worldconvert`; moved to `src/world/convert.goose` in `5153e40`). Two stale doc/workflow references to `tools/worldconvert.goose` (now `tools/cli/worldconvert.goose`) were logged in `docs/work/W17-T12.md` for follow-up.
- **Circular Dependencies:** **`0`** (`tools/cli/check_deps.py` enforces strict acyclic layered DAG across `395` files and `2,146` edges).
- **Generated Index Drift:** **`0`** (`tools/codegen/gen_indexes.py --check` passes across `459` `.goose` files).
- **Ownership Coverage:** **`100%`** (`405/405` tracked source files mapped in `docs/OWNERSHIP.md`, `0` orphans, `0` duplicates, `0` stale).
- **Internal `docs/` Links:** **`0` broken** (`36/36` internal relative links verified across `395` `.md` files).
- **Module & Script Hygiene:** **`0`** orphaned `.c` files (`9/9` wired in `src/lw.build`), **`0`** completely unreferenced `.goose` modules (`8` runtime-unwired test-only modules documented in `docs/work/W17-T12.md`), **`0`** completely unreferenced `tools/` scripts (`100` audited), and **`0`** stray temp/backup/binary artifacts tracked in git (`1,047` tracked files).
- **Recent Hygiene Completed:**
  - **W17-T12 (`2026-12-03`):** Pruned `8` verified-merged stale `W15` worktrees (`W15-P01`..`W15-P04`, `W15-PF01`..`W15-PF04`; registered worktrees reduced `24` → `16`); preserved `INT-STAGE`, all `wt_w17/*`, dirty `W13-BS01`, and locked `W13B-12`. Full audit recorded in [docs/work/W17-T12.md](work/W17-T12.md).
  - **W15-PF04 (`30d9805`):** Pruned `65` merged/obsolete worker worktrees.
  - **Dead-code fix (`c463b67`):** Removed dead namespaced `fn main()` from `tests/test_bedrock_chunk_queue.goose`.
