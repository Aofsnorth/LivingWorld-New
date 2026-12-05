# LivingWorld-New Subagent Rules (`docs/SUBAGENT_RULES.md`)

All subagents across all worker tabs (up to 100 subagents max; throttled to protect 16 GB RAM/CPU) MUST read **LivingWorld-New Engineering Constitution V2** ([`AGENTS.md`](../AGENTS.md)), the applicable on-demand standards under [`docs/standards/`](standards/) (especially [`docs/standards/07-tooling-ci-and-git-workflow.md`](standards/07-tooling-ci-and-git-workflow.md) for multi-agent workflow, ownership, and pre-commit gates, plus any scoped `src/*/AGENTS.md` files for touched subsystems), and the local Goose docs before writing any code or tests:
- `<goose-sdk-docs>/tutorial.md` (§18 Limitations)
- `<goose-sdk-docs>/reference.md`
- `<goose-sdk-docs>/stdlib.md`

## 1. Premise & Exclusive Targets
- **Treat every existing claim of "1:1 with vanilla" as UNVERIFIED.** The only source of truth is the output of the real vanilla servers. "Done" is defined by oracle diffs and measurements, never by tests an agent wrote from its own understanding of vanilla.
- **Java Target**: Minecraft Java Edition `26.3` (protocol `777`, data version `5023`, data pack `121.0`).
- **Bedrock Target**: Minecraft Bedrock Edition `26.66` (`1.26.66`, protocol `2225`, schemas: `github.com/Mojang/bedrock-protocol-docs` tag `v1.26.66`).
- **REPLACE, don't add**: Delete all old-version constants, tables, tests, and compat branches. One target per edition, no multi-version support.
- **Not targets**: Java 26.4 (pre-release), Bedrock 26.70 Preview, Bedrock experimental Ice Caves.

## 2. Exactness Rules
1. All values come from official data (loot tables, recipes, tags, enchantments, attributes, worldgen JSON, packet layouts). Nothing "close enough", nothing guessed.
2. **Same RNG**: Reproduce vanilla's random sources, seed derivation, and the exact order and count of RNG calls per feature (worldgen, random ticks, spawning, loot, growth, enchanting, etc.). Same seed must give the same outcome on Java.
3. **Same update order inside a tick**: Phases, chunk/entity/block-entity order, scheduled-tick priority, and numeric behavior (float vs double, collision shapes, physics constants, movement order).
4. **Wire level**: Same packets, fields, order, and sending tick, after normalizing ONLY session-specific fields (UUIDs, timestamps, keep-alive IDs, player names, server brand). This whitelist is the only accepted diff.
5. **Bedrock**: Compare exact state wherever BDS is reproducible from a fixed seed; otherwise require statistical equivalence over >= 1000 trials, with the data recorded in `docs/BEDROCK_STATS_REPORT.md`.
6. **Closure**: A diff is closed ONLY when the oracle trace shows equality. Never commit Mojang binaries, assets, code, or raw traces (commit scenario scripts and trace hashes only); never copy decompiled code.

## 3. Performance Rules
- **Metrics** (`bench/`, same hardware, same seed, same scripted bots): MSPT p50/p95/p99/max at idle and with 20, 100, and 300 bot players (moving, building, fighting); chunk-generation throughput; join time; world load/save time; RSS and bytes per loaded chunk and per entity; network bytes and packets per player per second; startup time.
- **Target**: Every metric at least as good as the vanilla oracle on the same scenario (BDS for Bedrock where measurable), and as far beyond it as possible. No regression > 5% vs previous commit on `main`.
- **Per-WP Perf Gates**: While multiple agents run, use deterministic proxies (operation counts, allocations, bytes, ticks of work). Real MSPT/RSS/throughput numbers come ONLY from the exclusive bench slot scheduled on `main`.
- **Design**: Data-oriented (contiguous inline data, narrow relative links, paletted/bit-packed chunk sections); skip empty work (per-section counters, dirty flags, active-chunk and sleeping-entity lists); bounded work per tick; spatial indexing for collision, AI, and interest management; batched packets built in place; async IO.
- **Concurrency**: Goose threads share nothing, typed queues only. Keep vanilla's tick order for the authoritative simulation. Offload only work whose result cannot change observable behavior (chunk generation, packet encoding/compression, disk IO, serialization). Any parallelization must pass difftest with 0 diffs.

## 4. Code & Isolation Rules
- **Governance & Standards Reference**: Follow [`AGENTS.md`](../AGENTS.md) (Engineering Constitution V2) and [`docs/standards/07-tooling-ci-and-git-workflow.md`](standards/07-tooling-ci-and-git-workflow.md) (including `tools/cli/run_ci.py` and `tools/cli/check_governance.py` where applicable).
- **Isolation**: Own git worktree + branch from `main`, own `GOOSE_HOME`/build dir, own port range (`base = 20000 + 100*N`), own scratch dir (`/tmp/lw/<WP>` or `.cache/tmp/<WP>`). No destructive commands outside your worktree and scratch dir.
- **Ownership**: Never edit outside your WP's owned paths. If you need a shared change, write an "interface change request" in `docs/work/<WP>.md` and report to the Orchestrator.
- **No Hotspot Files**: Use generated registration/dispatch tables; never hand-edit generated code (`src/native/data/*`, `generated_*.goose`).
- **Mandatory 5-Command Gate before submitting**:
  1. `goose format --check src tests tools livingworld.goose`
  2. `goose check livingworld.goose`
  3. `goose check tests/run_tests.goose`
  4. `goose run tests/run_tests.goose`
  5. `goose build -o livingworld.exe livingworld.goose`
- **Workflow per WP**: Write difftest scenarios FIRST -> watch them fail -> fix -> watch them pass -> update `docs/work/<WP>.md` -> submit to merge queue. Never weaken or delete tests. Move/rename commits are separate from logic commits.
- **Failure & Ambiguity Handling**: Same failure 3 times -> log in `docs/BLOCKERS.md` and move on. Ambiguous choice -> pick safest default, log in `docs/DECISIONS.md`, don't stop to ask.
- **Report Format**: Keep reports to the Orchestrator `<= 15 lines` (what changed, evidence, open items). Full details go in `docs/work/<WP>.md`.
