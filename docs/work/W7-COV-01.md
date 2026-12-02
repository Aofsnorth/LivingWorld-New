# W7-COV-01 — Paired Java 26.3 Runtime Registry Coverage Capture (Shard 1)

- **Work Package**: `W7-COV-01` (slot 70, ports `27000-27099`)
- **Branch**: `wp/w7-cov-01` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Candidate Binary**: `D:\LivingWorld-New\livingworld.exe` (SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)
- **Harness**: `tools/difftest/difftest.py --edition java --use-oracle --oracle-memory 512M --capture-raw` (W6-COV-01 burst pacing defaults: `--command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --scenario-delay 0.10 --connect-retries 5`)
- **Raw Reports Directory**: `D:\LivingWorld-New\.cache\w7_runtime_cov\shard1\` (untracked; aggregated by `W7-COV-06`)

---

## 1. Per-Suite Capture Results & SHA-256 Provenance

| Scenario Suite | Ports (LW/Oracle/BR) | Scenarios | Strict 0-Diff Pass | Diffs / Errors | Total Diffs | Elapsed (s) | Raw Report SHA-256 |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | :--- |
| `core_scenarios.json` | `27010/27011/27012` | 10 | 2 | 8 | 842 | 75.38 | `49daed1ecc1b4f7482febda0a75efd90431bd8d02e80484080b55d70cc38328a` |
| `registry_blocks_items.json` | `27020/27021/27022` | 53 | 2 | 51 | 24,474 | 2023.50 | `932fdeaa6f32a42c78cfc4eac85bc29e2f72fe6f08d5252db4f1581386033d85` |
| `registry_cov_blocks_shard_0.json` | `27030/27031/27032` | 18 | 1 | 17 | 7,270 | 172.72 | `920a355e9c2a5008127bce4648a19152fbb5b80eb8613b832d7aec14306f017a` |
| `registry_cov_blocks_shard_1.json` | `27040/27041/27042` | 18 | 0 | 18 | 6,682 | 173.09 | `710f99070b327d4a7d331d8eea03f61cba3f2e5a2035724e7d9305dc9a09af18` |
| `registry_cov_blocks_shard_2.json` | `27050/27051/27052` | 18 | 0 | 18 | 7,087 | 175.67 | `7238cf833424605e82116dcc6e8a6d1658656aaa1cd739e011370c3381583d8a` |
| `registry_cov_blocks_shard_3.json` | `27060/27061/27062` | 18 | 0 | 18 | 6,728 | 1032.17 | `db3c251de1cf575631268d6af667f57ae6a68b141f28d7edf2763c5f23fc7137` |
| **Total (Shard 1)** | — | **135** | **5** | **130** | **53,083** | **3652.53** | — |

---

## 2. Notes & Observations

- All 6 shard-1 suites captured paired Java 26.3 oracle + LivingWorld `da7fa18` raw play packets (`--capture-raw`) with zero orphaned JVM or LivingWorld processes remaining.
- During `registry_cov_blocks_shard_3.json`, `livingworld.exe` exited mid-suite on port `27060`, causing subsequent scenarios in that file to hit connect retries (`1032.17s` total); earlier scenarios in `shard_3` captured `7.53 MB` of paired raw data.
- Full decoded per-registry paired observation counts across Shards 1–5 are aggregated in `docs/work/W7-COV-06.md`.
