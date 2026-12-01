# W6-FUZZ-03 — LivingWorld-Only Stability Fuzz Sweep (`c0cff80`)

- **Branch:** `wp/w6-fuzz-03`
- **Baseline:** `main @ c0cff80` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`)
- **Worktree:** `D:\LivingWorld-New\.cache\wt_active\W6-FUZZ-03`
- **Isolated `GOOSE_HOME`:** `D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\goose_home`
- **Scratch Dir:** `D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03`
- **Exclusive Port Range:** `25200-25299` (used `25200-25231` across 4 parallel shards)
- **Candidate Binary:** `D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe` (`5,924,864` bytes, SHA-256 `9e33f0df8f564aa63b04477585f392e8de4abbd0534687f735750110a701f5fa`)
- **Date (UTC):** `2026-12-01T17:29:44Z`

## Executive Summary

Executed a fresh 4-shard LivingWorld-only stability fuzz sweep on `c0cff80` (**1,000 scenarios × 5,000 ticks = 5,000,000 ticks**, **200,000 actions** across all **9/9 action categories**) with `--reuse-session --shrink --step-delay 0` and zero Java oracle JVMs launched:

- **Result:** **`1,000 / 1,000` PASS (`0` crashes, `0` disconnects, `0` unexpected socket closes, `0` invariant violations)** in **`6.813s` wall** (`26.342s` aggregate shard CPU).
- **Updated Owned Docs:** `docs/FUZZ_REPORT.md` and `docs/work/W6-FUZZ-03.md`.
- **No regressions or blockers observed.**

## Exact Commands Executed

### Build (Isolated `GOOSE_HOME`)

```bash
GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\goose_home \
  goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe livingworld.goose
```

### 4-Shard Parallel Fuzz Sweep (250 Scenarios × 5,000 Ticks per Shard)

```bash
# Shard 1 (seed 91001, ports 25200/25201)
python -X utf8 tools/difftest/fuzzer.py --scenarios 250 --ticks 5000 --seed 91001 \
  --reuse-session --shrink --step-delay 0 --lw-port 25200 --bedrock-port 25201 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\regressions\shard_1 \
  --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_1_report.md \
  > D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_1_summary.json

# Shard 2 (seed 92001, ports 25210/25211)
python -X utf8 tools/difftest/fuzzer.py --scenarios 250 --ticks 5000 --seed 92001 \
  --reuse-session --shrink --step-delay 0 --lw-port 25210 --bedrock-port 25211 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\regressions\shard_2 \
  --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_2_report.md \
  > D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_2_summary.json

# Shard 3 (seed 93001, ports 25220/25221)
python -X utf8 tools/difftest/fuzzer.py --scenarios 250 --ticks 5000 --seed 93001 \
  --reuse-session --shrink --step-delay 0 --lw-port 25220 --bedrock-port 25221 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\regressions\shard_3 \
  --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_3_report.md \
  > D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_3_summary.json

# Shard 4 (seed 94001, ports 25230/25231)
python -X utf8 tools/difftest/fuzzer.py --scenarios 250 --ticks 5000 --seed 94001 \
  --reuse-session --shrink --step-delay 0 --lw-port 25230 --bedrock-port 25231 \
  --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe \
  --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\regressions\shard_4 \
  --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_4_report.md \
  > D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\shard_4_summary.json
```

## Results & SHA-256 Provenance

| Artifact (Scratch Dir) | Scenarios | Passed | Failed | Ticks | Actions | Elapsed | SHA-256 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `livingworld.exe` (`5,924,864` B) | — | — | — | — | — | — | `9e33f0df8f564aa63b04477585f392e8de4abbd0534687f735750110a701f5fa` |
| `shard_1_summary.json` (seed `91001`) | `250` | `250` | `0` | `1,250,000` | `50,000` | `6.593s` | `d564c082b5157c2fa3cf5e63e300b7c177919a75731577018117ec4543038b69` |
| `shard_1_report.md` | — | — | — | — | — | — | `8c83329e37c36a698840d1d81aae5074442418016983e0a42c63e33627bff323` |
| `shard_2_summary.json` (seed `92001`) | `250` | `250` | `0` | `1,250,000` | `50,000` | `6.562s` | `28689d3d2e9f935acae7ebc11e106d58fb7dc5d6f1613307578fd57d55f1f726` |
| `shard_2_report.md` | — | — | — | — | — | — | `5d9cea72911e18aa0be08fa6c59c8b5288ce256707f7e1fac7aaa5ce20dbfc71` |
| `shard_3_summary.json` (seed `93001`) | `250` | `250` | `0` | `1,250,000` | `50,000` | `6.609s` | `a7b4ee42b4ccfa31210cfc2e8b4ba2461efa158efe7b2cee237d500c5711673d` |
| `shard_3_report.md` | — | — | — | — | — | — | `cd251439ca4687200be38ab3538fecaf631f3ec264a8426496aa7213deca64b6` |
| `shard_4_summary.json` (seed `94001`) | `250` | `250` | `0` | `1,250,000` | `50,000` | `6.578s` | `5c9a8e7a1699a811ecee95a3cc497ae4751189be5846824c5bc7d4736cf37d3f` |
| `shard_4_report.md` | — | — | — | — | — | — | `4bea97271e93e71166dacdb2e56f90eedd9aae15de14b24ba4bae34e2caa8e2d` |
| `fleet_summary_c0cff80.json` (aggregate) | **`1,000`** | **`1,000`** | **`0`** | **`5,000,000`** | **`200,000`** | **`6.813s` wall** | `00d08d60b074057f843790ef927b061fe8bcb550f25090aeec2ca2e25f152bcb` |

### Action Category Totals (`9 / 9` Categories)

- `container`: `35,527`
- `movement`: `33,142`
- `chat_commands`: `25,561`
- `sprint_sneak`: `23,635`
- `block_break_place`: `23,542`
- `entity_interaction`: `23,039`
- `jump`: `11,929`
- `hotbar_switch`: `11,846`
- `item_use`: `11,779`

## Constraints & Hygiene Verification

- Edited ONLY owned paths (`docs/FUZZ_REPORT.md`, `docs/work/W6-FUZZ-03.md`).
- Zero Java 26.3 oracle JVMs launched; `bench_mspt.py`, `bench_soak.py`, and `config/ops.txt` untouched.
- Zero binaries, `.cache/` files, Mojang assets, or raw traces staged or committed.

## Verification Gates (Isolated `GOOSE_HOME`)

1. `goose format --check src tests tools livingworld.goose` — PASS (`RC=0`)
2. `goose check livingworld.goose` — PASS (`RC=0`)
3. `goose check tests/run_tests.goose` — PASS (`RC=0`)
4. `goose run tests/run_tests.goose` — PASS (`RC=0`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-03\livingworld.exe livingworld.goose` — PASS (`RC=0`)

