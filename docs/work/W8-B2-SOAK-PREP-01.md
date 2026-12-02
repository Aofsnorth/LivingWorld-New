---
wp: W8-B2-SOAK-PREP-01
branch: wp/w8-b2-soak-prep-01
worktree: D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-SOAK-PREP-01
base_commit: 3e901f6
ports: 27350-27399
owned_paths:
  - docs/work/W8-B2-SOAK-PREP-01.md
status: completed
---

# W8-B2-SOAK-PREP-01 — Wave 8 Deterministic Memory, Codec, and BCE Proxy Verification

- **Work Package:** `W8-B2-SOAK-PREP-01` | **Branch:** `wp/w8-b2-soak-prep-01` (branched from `staging/w8-batch1 @ 3e901f6`)
- **Measurement Scope:** Deterministic proxies and harness self-tests only (no live exclusive-slot MSPT or 1-hour soak run).
- **Baseline Reference:** `bench/RESULTS.md` (Wave 5 `7bab60f` / `7097439` / `b7432c5` / `050d460` and Wave 6 `3776ef4`).

## 1. Exact Commands Executed

```powershell
python -X utf8 tools/bench/bench_chunk_mem.py
python -X utf8 tools/bench/bench_net_codec.py
python -X utf8 tools/bench/bench_soak.py --self-test
python -X utf8 tools/bench/bench_mspt.py --self-test
python -X utf8 tools/bench/profile_bce.py --entry livingworld.goose
```

## 2. Before vs After Deterministic Proxy Comparison

| Tool / Proxy | Metric | Wave 5/6 Baseline (`bench/RESULTS.md`) | Wave 8 Batch 1 (`3e901f6`) | Delta | Status |
| :--- | :--- | ---: | ---: | ---: | :---: |
| `profile_bce.py` | Whole-program kept BCE (index / slice) | `4,383` (`4,093` / `290`) | `4,350` (`4,055` / `295`) | `-33` (`-0.75%`) | **PASS** |
| `profile_bce.py` | `src/world` subsystem kept BCE | `146` | `146` (`1,483` elided, 48 files) | `0` | **PASS** |
| `profile_bce.py` | Global data stacks (`main` + `global`) | `146` global | `159` global (`84` main, `243` total) | `+13` (info) | **INFO** |
| `bench_net_codec.py` | Hot-path local `u8[>..]` scratch allocs (8 files) | `0` (`reuse=1.0`) | `0` (`reuse=1.0`) | `0` | **PASS** |
| `bench_net_codec.py` | Hot-path `shift_pop` O(N) loops | `0` (`[]`) | `0` (`[]`) | `0` | **PASS** |
| `bench_net_codec.py` | `src/native/lw_net.c` per-call heap mallocs | `0` (`393,216 B` TLS, reentrant) | `0` (`393,216 B` TLS, `reentrant=True`) | `0` | **PASS** |
| `bench_chunk_mem.py` | Current Chunk header size | `2,767 B` | `2,767 B` | `0 B` | **PASS** |
| `bench_chunk_mem.py` | Overworld Typical per-chunk footprint | `102.73 KiB` (`105,199 B`) | `102.73 KiB` (`105,199 B`) | `0 B` | **PASS** |
| `bench_chunk_mem.py` | Projected idle RSS (`100` / `1k` / `10k` chunks) | `16.0` / `106.3` / `1,009.3 MiB` | `16.0` / `106.3` / `1,009.3 MiB` | `0 MiB` | **PASS** |
| `bench_soak.py --self-test` | Harness self-test (`flat` / `leak` slope, `work_ns`) | `PASS` (`0.176` / `2048.0 KiB/min`, `5`) | `PASS` (`0.176` / `2048.0 KiB/min`, `5`, `25.01 MiB`) | `0` | **PASS** |
| `bench_mspt.py --self-test` | Harness + selector dispatch + oracle self-test | `PASS` (`bots100: 0.961 ms`, `bots300: 1.806 ms`) | `PASS` (`bots100: 0.381 ms`, `bots300: 1.675 ms`, `oracle: pass`) | Improved | **PASS** |

## 3. Summary & Readiness Verdict

- **Overall Verdict:** **PASS — Zero deterministic regressions across memory footprint, network codec scratch allocations, BCE checks, and soak/MSPT harness self-tests.**
- **BCE Detail:** Whole-program kept BCE improved by `-33` checks (`4,383 → 4,350`, `6,925/10,980` index elided, `2,201/2,496` slice elided), with `src/world` holding steady at `146` kept checks. Global data stacks increased slightly (`146 → 159`) from new Wave 6–8 feature modules (`+13` informational, no hot-path scratch regression).
- **Network Codec Detail:** All 8 audited hot-path files (`codec`, `nbt`, `java/transport`, `java/poll`, `java/chunks`, `bedrock/session`, `bedrock/raknet`, `bedrock_packets/raknet`) report `local_u8=0`, `reuse=1.0`, `shift_pop=[]`, and `lw_net.c` remains at `0 mallocs/call` (`reentrant=True`).
- **Soak / Exclusive MSPT Readiness:** Both `bench_soak.py --self-test` and `bench_mspt.py --self-test` pass cleanly (including `run_oracle_self_test: pass_oracle_target`), confirming the tree is ready for the dedicated exclusive-slot MSPT and 1-hour soak gate.
