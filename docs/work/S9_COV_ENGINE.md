# S9-COV-ENGINE — Runtime Oracle Coverage Expansion & `docs/PARITY.md` Provenance

- **Squad / Port Range:** Squad 9 (`28000-28199`)
- **Date (UTC):** `2026-12-01T01:55:00Z`
- **Candidate Binary:** `livingworld.exe` (`ae2416e`, `5,400,576` B, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`)
- **Official Java Oracle:** `.cache/mc-26.3/server.jar` (Java `26.3` / Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)

## 1. Engine & Pipeline Upgrades (`tools/difftest/`)
- **`tools/difftest/difftest.py`**: Added `--capture-raw` to `Java263Bot` / `run_scenario_on_port` so paired `scripted` runs record protocol-777 clientbound play packet frames (`packet` + hex `payload`, omitting bulk chunk hex payloads) alongside `player_eid` and `complete: true`.
- **`tools/difftest/runtime_coverage.py`**: Added strict, bounds-checked wire decoders for `minecraft:add_entity` (`entity_type`), `minecraft:block_update` & `minecraft:section_blocks_update` (`block` + `block_state` using canonical `block#id` keys from `blocks.json`), and `minecraft:level_particles` (`particle`), plus `scripted_observations()` supporting `--capture-raw` paired reports while skipping legacy coarse snapshots without `raw_packets`.
- **`tools/difftest/gen_parity_doc.py`**: Added `--runtime-report` (repeatable) and `--runtime-binary` so `docs/PARITY.md` embeds build-scoped paired runtime oracle provenance (`Oracle-Observed (paired)` ONLY for entries decoded on both oracle and candidate; unverified entries remain `Referenced (unverified)` / `Unverified` and are NEVER marked `Verified`).
- **`tools/difftest/test_runtime_coverage.py`**: Added `test_scripted_raw_capture_decoders_and_rejection` (`41/41` `tools/difftest` unit tests PASS in `0.240s`).

## 2. Live Paired Runtime Oracle Results (`10` Suites, `38` Paired Executions)

Aggregated via `coverage_report.py --require-scenarios --runtime-binary livingworld.exe` across `runtime_effect`, `runtime_damage`, `runtime_drowning`, `raw_core`, `raw_combat`, `raw_redstone`, `raw_bp1`, `raw_bp8`, `raw_particles`, and `raw_damage_types`:

- **Static Scenario Reference Coverage (`--require-scenarios`):** `46,955 / 46,955` (`100.00%`, exit `0` — prerequisite mapping only).
- **Validated Paired Runtime Observations (`runtime_coverage.py`):** **`152 / 46,955`** across **`38`** paired executions (**`0`** rejected reports, **`0`** strict-parity certified entries; up **11.7x** from `13 / 46,955` on prior build `c520eb68...`):
  - `block_state`: `57 / 35,723`
  - `block`: `44 / 1,286`
  - `packet`: `39 / 260`
  - `damage_type`: `4 / 51`
  - `sound`: `4 / 1,991`
  - `entity_type`: `3 / 161`
  - `mob_effect`: `1 / 40`
