# Wave 5 Documentation Synchronization Summary (`W5_DOCS_SYNC`)

- **Baseline:** `main @ 49d7972` (GitHub Actions `7/7` GREEN)
- **Targets (exclusive, zero legacy compat):** Java `26.3` (protocol `777`, data version `5023`, data pack `121.0`) & Bedrock `26.66` (`1.26.66`, protocol `2225`)
- **Execution Date:** `2026-12-01`
- **Isolation:** 10 isolated git worktrees (`.cache/worktrees/docs_01`..`docs_10`), 10 non-overlapping branches (`wp/docs-01`..`wp/docs-10`), `0` file overlaps, `0` dirty files, `0` committed binaries/cache/assets.
- **Verification Gates:** All 10 branches pass `goose format --check src tests tools livingworld.goose`, `0` old-version string leaks across all 10 diffs (`1.26.40` / `2193` / `26.50`), `AGENTS.md` on `wp/docs-02` = **`11,793` bytes** (`< 13.5 KB` / `13,500` B cap), and full `tools/cli/run_ci.py` gate **`12/12` PASS** (`93/93` Python unit tests OK).

---

## 1. Branch & Commit Matrix (`wp/docs-01`..`wp/docs-10`)

| # | Subagent | Branch | Commit SHA | Owned File(s) Modified / Added | Summary |
| ---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `DOCS-01` | `wp/docs-01` | `dced99c` | `README.md` | Synced Java 26.3 / Bedrock 26.66 (NetherNet + RakNet) status, architecture DAG, Wave 0–5 verified highlights (`1,008/46,955` paired coverage, `367->0` BCE, `MobEntity` `941->336` B, SkinBridge stall fix, `huge_mushroom_bits`, BossEvent HUD v2.3.0), CI (`run_ci.py` + 7-job Actions), and honest limitations. |
| 2 | `DOCS-02` | `wp/docs-02` | `c7cd3e3` | `AGENTS.md` | Updated module layout, Bedrock NetherNet / `ResourcePackStack` `*` / `huge_mushroom_bits` / HUD v2.3.0 rules, CI guardrails (`run_ci.py`, 7-job Actions, 2000-line cap, driver-scenario schema, `old_version_grep`), and pre-commit gate. Verified **`11,793` bytes** (`1,707` B under `13.5 KB` cap). |
| 3 | `DOCS-03` | `wp/docs-03` | `616ab2d` | `docs/PROGRESS.md` | Added `49d7972` integration checkpoint covering all 25 Wave 5 subagents merged, Rabbit `InitialConnection-58` fixed & verified in retail Bedrock `1.26.65`, `huge_mushroom_bits` fix, BossEvent HUD v2.3.0, and GitHub Actions `7/7` GREEN. |
| 4 | `DOCS-04` | `wp/docs-04` | `7fc3e1a` | `docs/PARITY.md` | Updated summary header with Tab #1 verified live paired Java 26.3 runtime coverage (`152 -> 1,008 / 46,955`, `6.63x`, strict parity certified kept honestly at `0`), `5/5` combat/fall/respawn PASS, and honest status of remaining diffs while preserving the full `46,955`-row matrix. |
| 5 | `DOCS-05` | `wp/docs-05` | `50f5812` | `docs/BLOCKERS.md` | Marked Rabbit `InitialConnection-58` (retail Bedrock `1.26.65` connects & spawns in-game) and `ICR-CROSSPLAY-SKINBRIDGE-01` resolved; retained honest upstream blockers (`steel_bridge.dll` Overworld-only `0.28%` delta, BDS `1.26.66.1` Xbox Live/PlayFab Login auth, 1h exclusive soak, remaining fuzzer/random-tick RNG diffs). |
| 6 | `DOCS-06` | `wp/docs-06` | `f43cdd1` | `docs/DECISIONS.md` | Recorded recent engineering decisions: BDS `1.26.66.1` `a=identity idp.domain=self` (`fca6cb4`), `ResourcePackStack` wildcard `"*"` & synthetic `d34cfa4b` removal (`69be6f9`), `huge_mushroom_bits` (`49d7972`), BossEvent v2.3.0 Java-blended alpha palette (`49d7972`/`3ff7356`), CI 2000-line cap & driver-scenario schema (`d7cde8f`), and SkinBridge/`UseItemOn`/`/setblock` fixes (`996c66f`). |
| 7 | `DOCS-07` | `wp/docs-07` | `c6fbe96` | `docs/PERF_LOG.md`, `bench/RESULTS.md` | Appended Tab #3 verified deterministic perf wins (`367->0` BCE, `13->0` local scratch allocs, `MobEntity` `941->336` B, `Villager` `818->578` B, SkinBridge `4.5s` stall eliminated, `bench_mspt` `bots100` lag `41.7->10.92` ms, 60s 4-bot soak flat RSS) clearly separated from pending exclusive-slot baselines. |
| 8 | `DOCS-08` | `wp/docs-08` | `f18f04e` | `docs/work/REL-GATE.md`, `docs/MANUAL_SMOKE_TEST.md` | Updated 10-point Done-When scorecard to `49d7972` (honest verdict: **HOLD** pending 1h soak, exclusive MSPT slot, BDS Xbox Live auth, `steel_bridge.dll` delta, RNG diffs); added mushroom cap visual check, BossEvent v2.3.0 crosshair check, and Bedrock `viewDistance` latency note to smoke test guide. |
| 9 | `DOCS-09` | `wp/docs-09` | `6dcc46e` | `docs/work/BEDROCK_LATENCY_AUDIT.md` | Read-only code audit of Bedrock NetherNet (`sctp.goose`, `dtls.goose`, `poll.goose`, `session.goose`, `chunks.goose`) and synchronous SteelMC chunkgen with line-numbered root causes and a 3-phase optimization plan. |
| 10 | `DOCS-10` | `wp/docs-10` | `ccb5236` | `docs/work/DOCS_LINK_AUDIT.md` | Automated link, old-version, `AGENTS.md` size, `goose format --check`, and full `tools/cli/run_ci.py` audit report (`0` broken links across 191 Markdown files, `0` old-version leaks, `12/12` CI steps PASS). |

---

## 2. Key Audit Highlights

### Bedrock NetherNet & Chunk-Streaming Latency Audit (`DOCS-09` -> `docs/work/BEDROCK_LATENCY_AUDIT.md`)
- **P0 #1 — Fire-and-Forget NetherNet SCTP (`src/protocol/bedrock/nethernet/{sctp,dtls}.goose`):** Incoming `SACK` chunks are ignored (`sctp.goose:228-230`), there is no outbound TSN retransmission ring or `cwnd`/pacing, `tick_retx` skips NetherNet peers (`raknet.goose:85-90`), and compressed batches `> 281,600` B (`total_segs > 256`) are silently dropped (`dtls.goose:315-316`).
- **P0 #2 — Synchronous SteelMC Chunkgen + 3x3 Relighting on 20 Hz Tick Thread (`src/world/world/chunks.goose:54-83`, `src/world/terrain/overworld.goose:24-66`, `src/protocol/bedrock/handshake.goose:413-450`):** Aggravated by a 3-second idle SteelMC teardown (`server_loop.goose:661-663`) and unbudgeted `world::ensure_chunk` calls inside `handle_sub_chunk_request`.
- **P0 #3 — Redundant 24x Heightmap Scans & 8-Bit SubChunk Payload Bloat (`src/protocol/bedrock_packets/chunks.goose:212-352,399-511`):** `compute_bedrock_heightmap` rescans 256 columns × 24 sections for every `SubChunkEntry`, `encode_subchunk_v9` hardcodes 8-bit palettes (`4,096` B/subchunk), and `PK_SUB_CHUNK` responses are not split.
- **P1s:** 2ms sub-tick poll loop fires `pump_peer_chunks(..., 16)` up to ~20x/tick without transport backpressure; `enqueue_peer_chunk` only compacts when completely empty (`head >= len`) and silently drops chunks at 512 entries (`viewDistance=10` starts at 441 chunks); zero GamePacket batch coalescing; bit-by-bit SCTP CRC-32C; per-send `getsockname()` in `lw_net.c:448-451`.

### Docs Link, Old-Version & CI Audit (`DOCS-10` -> `docs/work/DOCS_LINK_AUDIT.md`)
- **Internal Markdown Links:** `0` broken links across `191` Markdown files (`8/8` internal file links + `12/12` intra-file GFM anchors verified).
- **Old-Version Hygiene:** `old_version_grep` (`0` hits in `src/` and `livingworld.goose`), `0` unintended leaks across `191` Markdown files, and `0` hits across all newly added lines in `wp/docs-01`..`wp/docs-10`.
- **`AGENTS.md` Budget:** `9,491` B on baseline `49d7972` → **`11,793` B** on `wp/docs-02` (strictly `< 13,500` B cap).
- **Unified CI Gate (`tools/cli/run_ci.py`):** **`12/12` PASS** (`224.30s`), including `goose_format`, `goose_check_main`, `goose_check_tests`, `dag_check` (`257` files / `1,394` edges / `0` cycles), `goose_test_suite`, `goose_build`, `gen_indexes_check`, `93/93` Python unit tests (`tools/cli` 21, `tools/codegen` 7, `tools/difftest` 42, `tools/oracle` 23), and `old_version_grep`.

---

## 3. Merge Readiness
All 10 branches (`wp/docs-01`..`wp/docs-10`) touch strictly disjoint file sets from `main @ 49d7972` and are ready for zero-conflict integration by the Orchestrator.
