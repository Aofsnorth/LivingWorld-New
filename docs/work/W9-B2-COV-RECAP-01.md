---
wp: W9-B2-COV-RECAP-01
title: Post-Wave-8 Paired Runtime Coverage Verification (damage_type, particle, structure)
branch: wp/w9-b2-cov-recap-01
wave: 9
batch: 9B
ports: 26800-26899
status: complete
owned_paths:
  - docs/work/W9-B2-COV-RECAP-01.md
---

# W9-B2-COV-RECAP-01 — Post-Wave-8 Paired Runtime Coverage Verification

## 1. Build Provenance

- **Branch / Worktree**: `wp/w9-b2-cov-recap-01` (`D:\LivingWorld-New\.cache\wt_w9\W9-B2-COV-RECAP-01`, includes all 28 merged Wave 8 WPs)
- **Candidate Binary**: `livingworld.exe` built cleanly via `goose build` (`SHA-256: 41A132B2B8541853975EF3CE94C7B0F30502B2C4FEBF85A2AE284392FF18F488`, removed prior to commit)
- **Oracle**: Official Minecraft Java Edition `26.3` (Protocol `777`), 1 JVM at a time, `--oracle-memory 512M`, `--capture-raw`, burst pacing (`--command-delay 0.02 --burst-size 16 --burst-cooldown 0.15`), ports `26800` / `26802` / `26804`

## 2. Before vs. After Paired Runtime Observation Counts

Measured via `tools/difftest/coverage_report.py --runtime-binary livingworld.exe` across the 3 targeted live paired captures (`total paired observations = 382 / 46,955` across these 3 suites alone):

| Registry | Total (MC 26.3) | Before (Pre-W8) | After (Post-W8) | Paired % | Remaining Unobserved |
| :--- | ---: | ---: | ---: | ---: | :--- |
| **`damage_type`** | `51` | `0 / 51` (0.00%) | **`51 / 51`** | **100.00%** | None (`[]`) |
| **`structure`** | `52` | `0 / 52` (0.00%) | **`52 / 52`** | **100.00%** | None (`[]`) |
| **`particle`** | `128` | `0 / 128` (0.00%) | **`124 / 128`** | **96.88%** | 4: `minecraft:geyser`, `minecraft:geyser_base`, `minecraft:geyser_plume`, `minecraft:geyser_poof` |

Additional registries incidentally observed on both sides during these 3 runs: `item` (`75/1658`), `command` (`49/94`), `packet` (`28/260`), `recipe` (`2/2042`), `mob_effect` (`1/40`).

## 3. Diff Counts Across All 3 Live Paired Captures

| Capture Artifact | Size (bytes) | Scenarios | Total Diffs | Expect Failures | Notes |
| :--- | ---: | ---: | ---: | ---: | :--- |
| `.cache/w9_cov_verify/damage_types.json` | `1,101,585` | `4` | `3` | `0` | `batch_01`: `health` `20.0` vs `19.0`; `batch_02`: `health` `19.5` vs `19.0`; `batch_03`: `health` `19.33` vs `19.0`; `batch_04`: `0` diffs (all 3 are natural regen pacing diffs, tracked under `W9-VITALS-01`). |
| `.cache/w9_cov_verify/particles.json` | `1,036,761` | `4` | **`0`** | `0` | 4/4 batches clean PASS (`0` diffs); 124/128 particles observed on both sides. |
| `.cache/w9_cov_verify/structures.json` | `864,345` | `4` | **`0`** | `0` | 4/4 batches clean PASS (`0` diffs); 52/52 structures observed on both sides. |

## 4. Exact Commands Run

```powershell
# 1. Build candidate binary
goose build -o livingworld.exe livingworld.goose

# 2. Live paired Java 26.3 oracle captures (1 JVM at a time, ports 26800-26809)
python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/registry_cov_world_damage_types.json --mode both --use-oracle --oracle-memory 512M --lw-bin livingworld.exe --lw-port 26800 --vanilla-port 26802 --bedrock-port 26804 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out .cache/w9_cov_verify/damage_types.json
python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/registry_cov_world_particles.json    --mode both --use-oracle --oracle-memory 512M --lw-bin livingworld.exe --lw-port 26800 --vanilla-port 26802 --bedrock-port 26804 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out .cache/w9_cov_verify/particles.json
python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/registry_cov_world_structures.json   --mode both --use-oracle --oracle-memory 512M --lw-bin livingworld.exe --lw-port 26800 --vanilla-port 26802 --bedrock-port 26804 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out .cache/w9_cov_verify/structures.json

# 3. Runtime coverage measurement
python -X utf8 tools/difftest/coverage_report.py --summary --json .cache/w9_cov_verify/cov_summary.json --runtime-binary livingworld.exe --runtime-report .cache/w9_cov_verify/damage_types.json --runtime-report .cache/w9_cov_verify/particles.json --runtime-report .cache/w9_cov_verify/structures.json

# 4. Cleanup temporary binary before commit
rm -- livingworld.exe
```

## 5. Follow-up Note

- Only 4 particle IDs (`minecraft:geyser`, `minecraft:geyser_base`, `minecraft:geyser_plume`, `minecraft:geyser_poof`) remain unobserved in `particle` (`124/128`); adding their protocol IDs / wire mappings in the particle emitter will close `particle` to `128/128` (100%).
