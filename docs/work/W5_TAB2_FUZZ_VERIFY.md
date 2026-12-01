# Wave 5 — Worker Tab #2 Consolidated Report (`W5_TAB2_FUZZ_VERIFY`)

- **Baseline:** `main @ 5cfecc3` (`5cfecc37ae9772e79d2affe782a7b65e03e1c25a`)
- **Targets (exclusive, zero legacy compat):** Java `26.3` (protocol `777`, data version `5023`, data pack `121.0`) & Bedrock `26.66` (`1.26.66`, protocol `2225`)
- **Execution Date:** `2026-12-01`
- **Isolation:** 10 isolated git worktrees (`.cache/worktrees/<wp_id>`), 10 branches (`wp/<wp_id>`), 10 isolated `GOOSE_HOME`/scratch dirs (`.cache/tmp/<wp_id>`), exclusive port ranges `22000–22999`.
- **Goose 5-Command Gate:** **10 / 10 branches PASS** (`goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build`). Zero binaries, `.cache/`, Mojang assets, or raw traces committed.

---

## 1. Branch & Commit Matrix

| # | Subagent WP | Port Range | Branch | Commit SHA | WP Note | Status |
| ---: | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `W5-FUZZ-01` | `22000-22099` | `wp/W5-FUZZ-01` | `03df155` | `docs/work/W5-FUZZ-01.md` | **DONE** (250/250 LW-only; 10 oracle-diff, 2 new regressions) |
| 2 | `W5-FUZZ-02` | `22100-22199` | `wp/W5-FUZZ-02` | `07813bb` | `docs/work/W5-FUZZ-02.md` | **DONE** (250/250 LW-only; 5 oracle-diff, 5 regressions) |
| 3 | `W5-FUZZ-03` | `22200-22299` | `wp/W5-FUZZ-03` | `3c07634` | `docs/work/W5-FUZZ-03.md` | **DONE** (250/250 LW-only; 5 oracle-diff, 5 regressions) |
| 4 | `W5-FUZZ-04` | `22300-22399` | `wp/W5-FUZZ-04` | `f48f0f5` | `docs/work/W5-FUZZ-04.md` | **DONE** (250/250 LW-only; 3 oracle-diff, 0 duplicate JSONs) |
| 5 | `W5-BEDROCK-01` | `22400-22499` | `wp/W5-BEDROCK-01` | `1df0900` | `docs/work/W5-BEDROCK-01.md` | **PASS** (6/6 Bedrock scripts, 1,100/1,100 trials) |
| 6 | `W5-BEDROCK-02` | `22500-22599` | `wp/W5-BEDROCK-02` | `c4d6f05` | `docs/work/W5-BEDROCK-02.md` | **PASS** (5/5 E2E steps; 1 High ICR found) |
| 7 | `W5-WG-VERIFY` | `22600-22699` | `wp/W5-WG-VERIFY` | `603a71f` | `docs/work/W5-WG-VERIFY.md` | **VERIFIED** (30k chunks, 100% biomes, 99.6833% blocks) |
| 8 | `W5-VER-CLEAN-01` | `22700-22799` | `wp/W5-VER-CLEAN-01` | `ae15eff` | `docs/work/W5-VER-CLEAN-01.md` | **PASS** (`src/{core,gameplay,world}` clean, 0 cycles) |
| 9 | `W5-VER-CLEAN-02` | `22800-22899` | `wp/W5-VER-CLEAN-02` | `1de1be7` | `docs/work/W5-VER-CLEAN-02.md` | **PARTIAL** (0 protocol imports; 13 edition branches, 42 unwired tests) |
| 10 | `W5-VER-DOCS` | `22900-22999` | `wp/W5-VER-DOCS` | `23e0301` | `docs/work/W5-VER-DOCS.md` | **RECONCILED** (5 docs updated; `REL-GATE` verdict: **HOLD**) |

---

## 2. Differential Fuzzing (`W5-FUZZ-01..04`)

### Aggregate Counts
- **LivingWorld Stability Sweep (`livingworld-only`, 4 shards × 250 scenarios × 5,000 ticks):**
  - **`1,000 / 1,000` PASS** (`5,000,000` total ticks, `200,000` actions across all `9/9` action categories).
  - **0 crashes, 0 disconnects, 0 unexpected socket closes, 0 invariant violations.**
- **Live Vanilla Java 26.3 Oracle Differential Runs (`--use-oracle --shrink --oracle-memory 768M`):**
  - **`23` scenarios completed** (`115,000` ticks, `4,600` actions): `10` (Shard 1, seed 1000) + `5` (Shard 2, seed 2000) + `5` (Shard 3, seed 3000) + `3` (Shard 4, seed 4000).
  - **`0 / 23` PASS (`23 / 23` diverged)** — steady-state cost `~41.2–45.5s`/scenario with shrinking (projecting `~2.9–3.1 hours` per 250-scenario shard) because 100% of scenarios hit systemic flat-world & packet parity divergences and trigger delta-debugging shrink loops. Zero JVM OOMs or hangs under `768M`.

### Systemic Oracle Divergences Identified (4 Root Causes)
1. **Superflat spawn Y-level & reach mismatch:** Official Vanilla 26.3 (`level-type=minecraft:flat`) spawns at `y=-60` (surface `y=-61`), whereas LivingWorld flat worlds spawn at `y=64` (surface `y=63`). Hardcoded `y=63..65` `dig`/`place`/`container_open` actions succeed in LivingWorld (`open_windows` non-empty) while Vanilla rejects them as out of reach (`open_windows: []`, `reference=null`).
2. **`/setblock` broadcast / idempotency parity:** LivingWorld emits `CB_PLAY_BLOCK_UPDATE` (`5544` chest / `6884` furnace / `1` stone) on `/setblock` where Vanilla returns `reference=null` (matches `regression_fuzz_setblock_broadcast.json`).
3. **Out-of-reach / empty-hand `SB_PLAY_USE_ITEM_ON` (`place`) air echo:** LivingWorld broadcasts `CB_PLAY_BLOCK_UPDATE(..., 0)` for clicked and face-adjacent coordinates on rejected/empty-hand placements where Vanilla emits none (matches `regression_fuzz_use_item_on_out_of_reach.json`).
4. **Ambient Vanilla `y=-61` grass/dirt ticks (without `--oracle-step`):** Vanilla emits live `BlockUpdate` (`state=9`/`10`) at `y=-61` that do not exist in LivingWorld.

### Minimized Regression Scenarios Committed (`12` JSON files)
- **`wp/W5-FUZZ-01` (2 new distinct classes):**
  - `tools/difftest/scenarios/regression_fuzz_w5_shard1_flat_y61_sc0006_min.json` (`200 -> 3` steps, `19` evals; ambient `y=-61` grass/dirt)
  - `tools/difftest/scenarios/regression_fuzz_w5_shard1_dig_sc0007_min.json` (`200 -> 6` steps, `30` evals; `dig (1,65,3)` reach/Y-level)
- **`wp/W5-FUZZ-02` (5 minimized 1-step files):** `fuzz_sc0000_seed1926108246_min.json`, `fuzz_sc0001_seed3418454008_min.json`, `fuzz_sc0002_seed3244223930_min.json`, `fuzz_sc0003_seed3064785443_min.json`, `fuzz_sc0004_seed4146511656_min.json`.
- **`wp/W5-FUZZ-03` (5 minimized 1-step files):** `fuzz_sc0000_seed2743953517_min.json`, `fuzz_sc0001_seed1341218127_min.json`, `fuzz_sc0002_seed2780399115_min.json`, `fuzz_sc0003_seed1901292595_min.json`, `fuzz_sc0004_seed947258724_min.json`.
- **`wp/W5-FUZZ-04` (0 committed):** All 3 minimized divergences (`200 -> 1` step) duplicated existing `regression_fuzz_setblock_broadcast.json` and `regression_fuzz_use_item_on_out_of_reach.json`.

---

## 3. Bedrock Equivalence & Cross-Edition Live E2E (`W5-BEDROCK-01..02`)

### `W5-BEDROCK-01` (`wp/W5-BEDROCK-01` @ `1df0900`) — 6 / 6 PASS
- `tools/difftest/bedrock_stats.py`: **`1,100 / 1,100` (`100.000%`)**, Wilson 95% CI `[99.652%, 100.000%]`, `34.41s` (MOTD `250/250`, RakNet Play `120/120`, NetherNet HTTP/SDP `150/150`, STUN/DTLS/SCTP `180/180`, Schema/Registry `400/400`).
- `tools/difftest/bedrock_version_fixture.py`: **`5 / 5` PASS** (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin`).
- `tools/difftest/bedrock_pack_lifecycle.py`: **`5 / 5` PASS** (`bytes=180551`, cancel, reconnect isolation, out-of-order, duplicate refusal, spawn).
- `tools/difftest/bedrock_hud_quarantine.py`: **`2 / 2` modes PASS** (auto + `--explicit`; `0` pack/HUD offers, stale request rejected).
- `tools/difftest/bedrock_cooldown_fixture.py --boss`: **PASS** (`pack_bytes=84785`, `java_pack_offers=0`, 6 fresh + 6 cached boss markers).
- `tools/difftest/nethernet_smoke.py`: **`4 / 4` PASS** (`GET /v1/join`, TLS fast-reject `9.54ms`, ES384 JWT + detached JWS, UDP STUN).
- Updated `docs/BEDROCK_STATS_REPORT.md` with fresh `5cfecc3` measurements. Authenticated official BDS `1.26.66.1` NetherNet gameplay remains blocked by external Xbox Live auth (`docs/BLOCKERS.md`).

### `W5-BEDROCK-02` (`wp/W5-BEDROCK-02` @ `c4d6f05`) — 5 / 5 E2E PASS + High ICR
- Added reusable `tools/difftest/crossplay_e2e_fixture.py` (simultaneous Java `26.3`/777 + Bedrock `1.26.66`/2225 bots on ports `22500`/`22501`):
  1. Simultaneous login: **PASS** (`JavaE2E` `eid=100` + `BedrockE2E` `rid=101`, zero disconnects).
  2. Movement + mutual visibility: **PASS** (Java `AddEntity`+3 `EntityPositionSync`; Bedrock `AddPlayer`+3 `MovePlayer`).
  3. Bidirectional block break & place: **PASS** (Java↔Bedrock cobblestone `14`/`6797` and air `0`/`18894`).
  4. Chest & furnace open/close & state sync: **PASS** (`OpenScreen`/`ContainerOpen`, `ContainerSetContent`/`InventoryContent`, furnace `ContainerSetData` keys `0/1/2`).
  5. Graceful `/stop` persistence reload: **PASS** (`r.0.0.lwr`, `containers.lwc1`, `level.json`, `playerdata/*.json` persisted and verified on Run 2 reconnect).
- **Findings / ICRs:**
  - **`ICR-CROSSPLAY-SKINBRIDGE-01` (High):** `src/protocol/crossplay/players.goose:100` invokes `skinbridge::upload_mineskin_png(...)` synchronously on the main tick thread when a Bedrock player joins while a Java viewer is online, stalling the server for **`4.36s–4.53s`** even when `java.skinSource: none` is configured (hardcoded port bypass only checks `39255`/`39355`).
  - **`GAP-BEDROCK-MOTD-GAMEMODE-01` (Low):** Bedrock Unconnected Pong hardcodes `"Survival"` label alongside numeric gamemode `1` (`defaultGamemode: 1`).
  - **`GAP-HARNESS-DIFFTEST-CROSSPLAY-01` (Harness):** `difftest.py --edition crossplay` runs editions sequentially and omits `BedrockDiffBot` from `ops.txt`.

---

## 4. Independent Clean-Checkout Worldgen Verification (`W5-WG-VERIFY` @ `603a71f`)

- **Multi-Dimension Sweep (`30,000` full chunks = `100` seeds × `100` chunks × 3 dims):**
  - Overworld (`10,000/10,000` non-empty), Nether (`10,000/10,000` non-empty), End (`6,200/10,000` non-empty + expected void ring): **`0` crashes**, **`30,000/30,000` valid bedrock/biome invariants (`< 67`)**, **`600/600` (`100%`) FNV-1a determinism**.
- **Oracle Parity on `5cfecc3`:**
  - Pure-Goose `100×100` worldgen primitives: **`0` diffs** across all 8 domains vs Java `26.3`.
  - Live wire-protocol Overworld diff (`worldgen_diff.py`, 5 seeds × 25 chunks = `125` chunks): **`100.0000%` 3D biomes** (`192,000/192,000`), **`99.6833%` exact block states** (`99.7266%` `cave_air`/`void_air`-normalized, `15/125` exact SHA-256 chunks); residual deltas remain upstream `steel_bridge.dll` (`40,600,064` B, Overworld-only, `13` exports).
- **Chunk-Order Invariance (Forward vs Reversed vs Shuffled):**
  - Pure-Goose Overworld/Nether/End: **`240 / 240` (`100%`) PASS**.
  - SteelMC FFI `LW_WORLDGEN_DETERMINISTIC=1`: **`4 / 4` (`100%`) PASS**.
  - SteelMC FFI default streaming (`det=0`): **NOT INVARIANT** (`0/18` rev, `1/18` shuf due to streaming halo decoration order).
- **Java 26.3 Wilderness Bound Features:**
  - `dappled_forest` (biome `8`): **VERIFIED** (`341/10,000` pure-Goose chunks, `488,736` biome cells; 100% biome match in SteelMC).
  - Poplars: **VERIFIED** (`13,419` `poplar_log`, `38,424` red / `35,413` orange / `38,421` yellow `poplar_leaves` with recomputed leaf distances `1..6`, `5,004` `red_shrub`).
  - `abandoned_camp`: **LOCATOR VERIFIED (`100/100` seeds, 18-biome predicate) / NO PHYSICAL JIGSAW PLACEMENT** in `generate_overworld_fallback`.
- **`docs/WORLDGEN_PARITY_REPORT.md`:** Audited as accurate with minor nuances; updated with `5cfecc3` addendum.

---

## 5. Independent Clean-Checkout Code & Docs Audits (`W5-VER-CLEAN-01..02`, `W5-VER-DOCS`)

### `W5-VER-CLEAN-01` (`src/{core,gameplay,world}`, `ae15eff`)
- **Old-version strings:** **`0`** hits (`old_version_grep` & broad executable scan; 5 comment-only historical notes).
- **Dead / commented code:** **`0`** `TODO`/`FIXME`/`HACK`/`STUB` markers, **`0`** commented-out code blocks; `98` unreferenced top-level functions (mostly library/parity API surface; cleanup candidates in `block_entities.goose`, `hopper.goose`, `persistence/chunks.goose`).
- **Hardcoded IDs:** **`0`** raw non-zero block/item/protocol IDs; 2 minor raw-zero IDs (`persistence/chunks.goose:37`, `convert_bedrock.goose:35`); 4 persistence/convert files duplicate current version literals (`5023`/`"26.3"`/`"1.26.66"`).
- **DAG & Codegen:** `check_deps.py` **PASS** (`257` `.goose` files, `1,394` edges, `0` cycles/violations); `gen_indexes.py --check` **PASS** (`308` files, `sha256=95989e27ca15`).

### `W5-VER-CLEAN-02` (`src/{entity,command,protocol,server}`, `1de1be7`)
- **Edition isolation:** **PARTIAL PASS** — **`0`** `src/protocol/*` imports or wire logic in domain layers, but **`13` domain sites** branch directly on `version::Edition.Java` (`src/entity/player/{effects,inventory,persistence,vitals}.goose`, `src/command/cmd_player_meta.goose:321`), violating `docs/ARCHITECTURE.md` §3 Rule 3.
- **Tests mirror `src/`:** **`0`** test entrypoints in `src/`. Flat `tests/` layout (`52` files), but **`42 / 51` standalone `tests/test_*.goose` files are NOT wired into `tests/run_tests.goose`**, leaving `11` `src/entity/` files (`boss/*`, `piglin`, `raid`, `villager/*`) outside `run_tests` closure.
- **AGENTS/ARCHITECTURE compliance:** `0` old-version hits, `0` raw pointers, `src/lw.build` clean, `packs/` empty, `0` committed binaries/traces; **`1` hardcoded packet ID** (`src/protocol/java/play_world.goose:766` `if pid == 0x00`); `10` target files exceed `1,000` LOC.
- **CI (`run_ci.py`):** `10/12` passed on cold `GOOSE_HOME` (all Python suites PASS: `tools/cli` `21/21`, `tools/codegen` `7/7`, `tools/difftest` `42/42`, `tools/oracle` `23/23`); direct warm re-run passed all 5 Goose gates (cold `test_core.goose:539` transient failure noted).

### `W5-VER-DOCS` (`23e0301`)
- Reconciled `docs/PROGRESS.md` (added `5cfecc3` checkpoint + updated Master WP Table with merge SHAs), `docs/PARITY.md` (downgraded 2 overclaimed `Verified` rows, regenerated `46,955/46,955` static matrix across 42 scenario files, reset `5cfecc3` paired runtime obs honestly to `0`), `docs/BLOCKERS.md` (separated resolved vs 6 active blockers), `docs/DECISIONS.md` (post-integration reconciliation), and `docs/work/REL-GATE.md` (verdict: **HOLD**).

---

## 6. Open Items & Recommended Next Actions
1. **Fix Fuzzer Oracle Parity Blockers:** Align LivingWorld superflat spawn height (`y=-60` vs `y=64`) or parameterize `fuzzer.py` from post-spawn Y, fix `/setblock` broadcast idempotency, and suppress `UseItemOn` air `BlockUpdate` echo on empty-hand/out-of-reach clicks to unblock 1,000-scenario `--use-oracle` sweeps.
2. **Fix `ICR-CROSSPLAY-SKINBRIDGE-01` (High):** Honor `java.skinSource: none` and remove hardcoded port bypasses (`39255`/`39355`) in `src/protocol/crossplay/players.goose:100` (offload MineSkin uploads off the main tick thread to eliminate the `4.4s` join stall).
3. **Architecture & Test Hygiene:** Wire the 42 standalone `tests/test_*.goose` suites into `tests/run_tests.goose` (or CI), replace hardcoded `0x00` at `src/protocol/java/play_world.goose:766`, and route the 13 domain `Edition.Java` branches through `mechanics.mode`.
4. **Release-Gate HOLD Items (`docs/work/REL-GATE.md`):** Official BDS `1.26.66.1` auth/NetherNet blocker, manual retail GUI smoke test (`docs/MANUAL_SMOKE_TEST.md`), `5cfecc3` `runtime_coverage.py` paired capture, 1-hour `bench_soak.py --duration-sec 3600`, and upstream `steel_bridge.dll` Overworld-only FFI (`0.2771%` residual).
