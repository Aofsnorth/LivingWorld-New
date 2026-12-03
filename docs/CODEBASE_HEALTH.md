# LivingWorld-New Codebase Health & Hygiene Report (`D7` / `D8`)

- **Audit Date:** `2026-12-03`
- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Automated Checks:** `tools/cli/check_deps.py --json` (`395` files, `2,146` edges, **`0` violations**, **`0` cycles**); `tools/codegen/gen_indexes.py --check` (`459` files, deterministic PASS)

## 1. Source File Size Governance (`src/**/*.goose`)

Total source files audited: **`395`** (`114,018` total lines across `src/`).

| Size Bucket (LOC) | File Count | Policy Status |
| --- | ---: | --- |
| `<= 300` LOC (Preferred) | `195` | **Healthy** (`49.4%` of codebase) |
| `301 – 500` LOC (Acceptable cohesive) | `166` | **Healthy** (`42.0%` of codebase) |
| `501 – 800` LOC (Review band) | `32` | **Monitored** (includes `async_gen.goose` `522` LOC) |
| `801 – 1,000` LOC (Justification & refactor assessment required) | `2` | **Assessed below** |
| `> 1,000` LOC (Decompose) | **`0`** | **100% Compliant** (hard `2,000` LOC cap & `1,000` LOC target both satisfied) |
| `> 10,000` LOC (Prohibited) | **`0`** | **100% Compliant** |

## 2. Files Requiring Explicit Assessment (`801–1,000` LOC)

| File | LOC | Responsibility | Assessment & Refactoring Plan |
| --- | ---: | --- | --- |
| `src/world/chunk_sections.goose` | `902` | Paletted chunk section storage (`0..23`), bit-packing, indirect/direct palette promotion, block/sky light nibbles | **Cohesive hot kernel** — Tightly coupled data-oriented bit-packed layout; keep unified until `bots20`/soak benchmarks finalize, then evaluate splitting lighting nibble helpers (`~250` LOC) into `chunk_sections_light.goose` with zero parity/perf regression. |
| `src/command/cmd_parity_world.goose` | `848` | Vanilla `26.3` world/gamerule/weather/time/difficulty/tick command handlers | **Refactor candidate** — Cohesive command dispatch module, but can be cleanly decomposed into `cmd_parity_world_time.goose` and `cmd_parity_world_rules.goose` in a dedicated behavior-preserving refactor WP. |

## 3. Largest Monitored Files (`501–800` LOC — Top 10)

| File | LOC | Responsibility |
| --- | ---: | --- |
| `src/world/chunk_access.goose` | `737` | Chunk lookup, block get/set, heightmap updates |
| `src/world/world/blocks.goose` | `722` | World-level block access (`get_block`, `get_block_or_air`, `set_block`, neighbor hooks) |
| `src/protocol/bedrock/nethernet/sctp.goose` | `702` | Bedrock `1.26.66` NetherNet SCTP framing & reliability |
| `src/protocol/bedrock/raknet.goose` | `675` | Legacy/LAN RakNet framing adapter |
| `src/command/cmd_parity_player.goose` | `675` | Player-targeted vanilla commands (`/effect`, `/xp`, `/gamemode`, `/attribute`, etc.) |
| `src/protocol/bedrock_packets/chunks.goose` | `666` | Bedrock subchunk v8/v9 & LevelChunk encoders |
| `src/world/world/support.goose` | `665` | Block placement support & attachment rules |
| `src/protocol/bedrock/session.goose` | `665` | Bedrock session lifecycle & async chunk streaming |
| `src/command/cmd_world_blocks.goose` | `651` | `/setblock`, `/fill`, `/clone` world block commands |
| `src/command/advancement_store.goose` | `642` | Advancement state tracking & criterion persistence |

## 4. Directory, Dependency & Dead-Code Hygiene

- **Empty Directories**: **`0`** across the entire worktree (`src/`, `tests/`, `tools/`, `docs/`, `bench/`).
- **Circular Dependencies**: **`0`** (`tools/cli/check_deps.py --json` enforces strict acyclic layered DAG).
- **Generated Index Drift**: **`0`** (`tools/codegen/gen_indexes.py --check` passes across all `459` files).
- **Recent Hygiene Completed**:
  - Pruned `65` merged/obsolete worker worktrees (`W15-PF04`, `30d9805`).
  - Removed dead namespaced `fn main()` from `tests/test_bedrock_chunk_queue.goose` (`c463b67`).
  - Verified zero `.exe`, `.dll`, Mojang binaries, or raw oracle traces tracked in git.
