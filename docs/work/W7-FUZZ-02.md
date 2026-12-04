# W7-FUZZ-02 — 1,000-Scenario LivingWorld Stability Fuzz Sweep (`main @ da7fa18`)

- **Work Package**: `W7-FUZZ-02` (slot 77, ports `27700-27799`)
- **Branch**: `wp/w7-fuzz-02` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Candidate Binary**: `D:\LivingWorld-New\livingworld.exe` (SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)
- **Mode**: `livingworld-only` (`4 shards x 250` scenarios, `--ticks 5000 --actions-per-scenario 200 --reuse-session --shrink`; zero Java JVMs spawned)

---

## 1. Aggregate Results

| Metric | Value |
| :--- | ---: |
| Total Scenarios Executed | **1,000 / 1,000** |
| Scenarios Passed | **1,000** |
| Scenarios Failed / Crashed / Divergent | **0** |
| Regressions Saved | **0** |
| Total Simulated Ticks | **5,000,000** |
| Total Actions Executed | **200,000** |
| Action Categories Covered | **9 / 9** |
| Wall-Clock Elapsed (4 shards parallel) | **1,538.61 s** |

---

## 2. Per-Shard Breakdown & SHA-256 Provenance

| Shard | Seed | Ports (Java/Bedrock) | Scenarios | Ticks | Actions | Passed | Failed | Elapsed (s) | Report SHA-256 | Log SHA-256 |
| :---: | :---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- | :--- |
| 1 | `7001` | `27710 / 27711` | 250 | 1,250,000 | 50,000 | 250 | 0 | 1536.48 | `8c5e404f25c9f9af8dc0fffe9ab574619ebeb3e81b794ce99f3eb8edd4b0ae3d` | `17577f0924927c7f4a21967aa461e8931640d1a8c6499f3a5713f7d61295a54b` |
| 2 | `7002` | `27720 / 27721` | 250 | 1,250,000 | 50,000 | 250 | 0 | 1534.58 | `619d0c917a9b67c7d674c0f58a9b093b8799771ce4caff93b6bcf4f7d4f657fa` | `6ddd8280d5a3720861740798e2fdec00730031c213e9e5803b85523d5895c5fa` |
| 3 | `7003` | `27730 / 27731` | 250 | 1,250,000 | 50,000 | 250 | 0 | 1538.61 | `d21248e9361a310cb964404c6ed900418149bab6b84b1e921c7cce88002c0d5b` | `3afe1fa4b14e0bf92c5c082980ef80facec9744d2586a58fabca47c2d78f0d4d` |
| 4 | `7004` | `27740 / 27741` | 250 | 1,250,000 | 50,000 | 250 | 0 | 1533.44 | `6e84ac85ec5e4e6c94a9b22c96c236e64fc98df2c138779ff92df35b78f3b73b` | `e0c2846b40b13ff45fded061a4c0699c99d2f10369041ebb526954011f8a0b4c` |

---

## 3. Exact Reproduction Command (Per Shard)

```powershell
python -X utf8 tools/difftest/fuzzer.py `
  --scenarios 250 --ticks 5000 --actions-per-scenario 200 `
  --seed <7001..7004> --lw-bin D:\LivingWorld-New\livingworld.exe `
  --lw-port <27710|27720|27730|27740> --bedrock-port <27711|27721|27731|27741> `
  --reuse-session --shrink `
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W7-FUZZ-02\shard<N>_out `
  --report D:\LivingWorld-New\.cache\tmp\lw\W7-FUZZ-02\shard<N>_report.md
```

Raw logs and reports remain untracked under `.cache/tmp/lw/W7-FUZZ-02/`.
