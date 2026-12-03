# LivingWorld-New Test Strategy (`D14` §22)

- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Last Verified:** `2026-12-03`

## 1. Layered Verification Pyramid

Unit tests alone never establish vanilla parity. LivingWorld-New enforces six complementary verification layers:

| Layer | Runner / Tool | Purpose & Acceptance Gate |
| --- | --- | --- |
| 1. Static & Architectural Fitness | `goose format --check`, `goose check`, `tools/cli/check_deps.py`, `tools/codegen/gen_indexes.py --check` | Zero formatting drift, zero compiler/type warnings, zero dependency cycles (`395` files / `2,146` edges / `0` violations), deterministic generated indexes (`459` files) |
| 2. Unit & Module Tests | `goose run tests/run_tests.goose` (`19` integrated suites) + `45` standalone `tests/test_*.goose` suites + `python -m unittest discover -s tools/cli` (`32` tests) | Behavioral contracts, NBT bounds, persistence round-trips, Bedrock subchunk v8/v9 encoding, chunk queue, lighting, redstone, crafting, containers, anticheat |
| 3. Live Java `26.3` Oracle Differential Tests | `tools/difftest/difftest.py` against official Java `26.3` `server.jar` (Protocol `777`, Data `5023`, SHA-256 `d052f14d...`) | Wire-level and state-level exact parity across `60` gameplay scenarios (`docs/work/W15-P01.md`) and live registry sweeps (`docs/work/W15-P02.md`) |
| 4. Seeded Differential Fuzzing & Shrinking | `tools/difftest/fuzzer.py --use-oracle --shrink` | Randomized multi-category action sequences (`9/9` categories) with automatic delta-debugging minimization into permanent regression fixtures (`docs/work/W15-P03.md`) |
| 5. Bedrock & Crossplay E2E Verification | `tools/difftest/` Bedrock & crossplay suites (`7/7` fixtures: `bedrock_stats`, `bedrock_cooldown`, `nethernet_smoke`, `bedrock_version`, `bedrock_pack_lifecycle`, `bedrock_hud_quarantine`, `crossplay_e2e`) | NetherNet transport smoke, Bedrock `1.26.66` (Protocol `2225`) packet/palette parity, statistical equivalence (`1,100/1,100`), and Java↔Bedrock crossplay (`docs/work/W15-P04.md`) |
| 6. Exclusive-Slot Performance & 1-Hour Soak | `tools/bench/bench_mspt.py` (`idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, `world_io`) & `tools/bench/bench_soak.py` (`3600s`, 4 bots) | `<5%` regression gate, `0` ticks `>50 ms`, flat RSS over 1 hour (`bench/RESULTS.md`) |

## 2. Mandatory Regression & Anti-Weakening Rules

- Every confirmed parity diff must be captured as a minimal reproducible scenario before implementing the fix.
- Normalization whitelist is strictly restricted to session-specific fields (UUIDs, timestamps, keep-alive IDs, player names, server brand); never expand normalization or weaken assertions to hide a mismatch.
- Malformed-input / security negative tests are isolated from valid vanilla conformance scenarios.
