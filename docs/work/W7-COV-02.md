# W7-COV-02 — Paired Java 26.3 Runtime Registry Coverage Capture (Shard 2)

- **Work Package**: `W7-COV-02` (slot 71, ports `27100-27199`)
- **Branch**: `wp/w7-cov-02` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Candidate Binary**: `D:\LivingWorld-New\livingworld.exe` (SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)
- **Harness**: `tools/difftest/difftest.py --edition java --use-oracle --oracle-memory 512M --capture-raw` (W6-COV-01 burst pacing defaults)
- **Raw Reports Directory**: `D:\LivingWorld-New\.cache\w7_runtime_cov\shard2\` (untracked; aggregated by `W7-COV-06`)

---

## 1. Per-Suite Capture Results & SHA-256 Provenance

| Scenario Suite | Ports (LW/Oracle/BR) | Scenarios | Strict 0-Diff Pass | Diffs / Errors | Total Diffs | Elapsed (s) | Raw Report SHA-256 |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | :--- |
| `registry_cov_world_advancements.json` | `27110/27111/27112` | 33 | 33 | 0 | 0 | 1305.14 | `abd74f0b69ac9b34a92284905ed4d6547cc4e0dc44f2a778e2a4217a3f0c4e10` |
| `registry_cov_world_damage_types.json` | `27120/27121/27122` | 4 | 1 | 3 | 3 | 93.38 | `497302a363a658972ad54e4fa14e2dcf7cabcb975edca3042da1be0d7ade9a0e` |
| `registry_cov_world_particles.json` | `27130/27131/27132` | 4 | 4 | 0 | 0 | 104.36 | `7c9e1102be43ac65b1e8305abe3e84ba96fed4a610703b808983fd37cc23f5e0` |
| `registry_cov_world_sounds.json` | `27140/27141/27142` | 40 | 6 | 34 | 136 | 2273.08 | `60a6d6d65c017e860b9f40da5e84c9036da2edf5944d7a059b1fa810e72e43cb` |
| `registry_cov_world_structures.json` | `27150/27151/27152` | 4 | 4 | 0 | 0 | 59.92 | `6f50703a37732c672ba1707db003d4bb586f6a2368fd9c62e08d9b08b01fe1ab` |
| `biomes_weather_world.json` | `27160/27161/27162` | 3 | 2 | 1 | 1 | 56.59 | `7bc16908ffd4a948cc2b08d55866690a33d0f7475a2ae620966153fac0d797e1` |
| `registry_potions_biomes_commands.json` | `27170/27171/27172` | 7 | 3 | 4 | 68 | 167.91 | `fd5a10b6db136c9316d2b0d7b2a6b929d935d4984cb73055a58a7d7bcb767f18` |
| **Total (Shard 2)** | — | **95** | **53** | **42** | **208** | **4060.38** | — |

---

## 2. Notes & Observations

- `registry_cov_world_advancements.json` (`33/33`), `registry_cov_world_particles.json` (`4/4`), and `registry_cov_world_structures.json` (`4/4`) all passed with **0 diffs** against live Vanilla Java 26.3 (`--oracle-memory 512M`).
- During `registry_cov_world_sounds.json`, `livingworld.exe` exited mid-suite after the first scenarios on port `27140`, causing later scenarios to hit connect retries (`2273.08s`); `35.42 MB` of paired raw data was captured.
- Full decoded per-registry paired observation counts across Shards 1–5 are aggregated in `docs/work/W7-COV-06.md`.
