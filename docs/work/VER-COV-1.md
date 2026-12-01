# VER-COV-1 — Registry Coverage Closure: Blocks & Block States

- **Squad / Port Range:** Squad 9 (`28500-28599`)
- **Date (UTC):** `2026-11-30T23:46:30Z`
- **Oracle Source:** `.cache/mc-26.3/generated/reports/blocks.json` & `registries.json` (Java 26.3 / Protocol 777)
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)

## 1. Static Scenario Reference Coverage (`coverage_report.py --require-scenarios`)

| Registry | Total Entries | Before | After | Coverage % | Scenarios Added |
| --- | ---: | ---: | ---: | ---: | --- |
| `block` | 1,286 | 1,286 | **1,286** | **100.00%** | Existing `registry_blocks_items.json` |
| `block_state` | 35,723 | 0 | **35,723** | **100.00%** | `registry_cov_blocks_shard_{0..3}.json` (72 batched scenarios with valid `setblock` state commands + explicit `coverage_references`) |
| **VER-COV-1 Subtotal** | **37,009** | **1,286** | **37,009** | **100.00%** | **4 shard files** |

## 2. Runtime Paired Oracle Observations (`runtime_coverage.py` — Strictly Separate!)

- **Important:** Static scenario reference coverage (`37,009 / 37,009`) is a prerequisite mapping only and is **NOT** oracle-verified parity.
- Fresh live paired run (`difftest.py --mode both --use-oracle`, `player_effect_feedback.json`, ports `28500-28502`, candidate SHA-256 `c520eb68...`):
  - `coverage_report.py --runtime-binary livingworld.exe --runtime-report .cache/tmp/squad9/cov_runtime_effect.json`: **`13 / 46,955` paired runtime observations** across all registries (`0` strict-parity certified).
  - Legacy `.cache/contact-integrated-drowning.json` (older binary `ba16566a...`) was properly rejected by per-build SHA-256 provenance enforcement (`0 / 46,955`).
- **Parity Verdict:** **0** block states marked `verified` without live oracle equality traces.
