# W7-COV-03 — Paired Java 26.3 Runtime Registry Coverage Capture (Shard 3)

- **Work Package**: `W7-COV-03` (slot 72, ports `27200-27299`)
- **Branch**: `wp/w7-cov-03` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Candidate Binary**: `D:\LivingWorld-New\livingworld.exe` (SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)
- **Harness**: `tools/difftest/difftest.py --edition java --use-oracle --oracle-memory 512M --capture-raw` (W6-COV-01 burst pacing defaults)
- **Raw Reports Directory**: `D:\LivingWorld-New\.cache\w7_runtime_cov\shard3\` (untracked; aggregated by `W7-COV-06`)

---

## 1. Per-Suite Capture Results & SHA-256 Provenance

| Scenario Suite | Ports (LW/Oracle/BR) | Scenarios | Strict 0-Diff Pass | Diffs / Errors | Total Diffs | Elapsed (s) | Raw Report SHA-256 |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | :--- |
| `registry_entities_packets.json` | `27210/27211/27212` | 13 | 5 | 8 | 621 | 158.92 | `0b477ee5be6956c0bd001c44eeeec158550c4b2dc3157b1b19766e4387c63780` |
| `s5_mobs_ai_vehicles.json` | `27220/27221/27222` | 1 | 0 | 1 | 2 | 43.69 | `905d40148d01b1ef000b81f6b081932aac7fd0827e283a8762627d2b0e6527be` |
| `combat_mobs.json` | `27230/27231/27232` | 1 | 1 | 0 | 0 | 25.53 | `7e0f8167c787271929d30cafad1ebd646a3f1b46ce5ecfc65303a5899f0f4370` |
| `crossplay_smoke.json` | `27240/27241/27242` | 1 | 0 | 1 | 5 | 25.27 | `7fa5700b5d8ae4a7b91397be1d8b9d901eb798827228448cfc4df11a090dbb97` |
| **Total (Shard 3)** | — | **16** | **6** | **10** | **628** | **253.41** | — |

---

## 2. Notes

- All 4 shard-3 suites completed cleanly with paired Java 26.3 oracle + LivingWorld `da7fa18` raw play packets (`--capture-raw`) and zero lingering processes.
- Full decoded per-registry paired observation counts across Shards 1–5 are aggregated in `docs/work/W7-COV-06.md`.
