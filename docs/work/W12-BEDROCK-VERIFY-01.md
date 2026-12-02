---
wp: W12-BEDROCK-VERIFY-01
wave: 12
branch: wp/w12-bedrock-verify-01
worktree: D:\LivingWorld-New\.cache\wt_w12\W12-BEDROCK-VERIFY-01
ports: 29970-29979
owned_paths:
  - docs/work/W12-BEDROCK-VERIFY-01.md
status: completed
---

# W12-BEDROCK-VERIFY-01 — Post-Wave-11 Bedrock 26.66 (Protocol 2225) & Crossplay Verification

- **Work Package:** `W12-BEDROCK-VERIFY-01` | **Branch:** `wp/w12-bedrock-verify-01`
- **Baseline Commit (INT-STAGE):** `f8af5ec` (`docs(w11): record 46/60 live Java 26.3 PASS, exclusive oracle bench & Java 26.3 tick regex fix`)
- **Date (UTC):** `2026-12-02T10:09:14Z`
- **Exclusive Port Range:** `29970–29979`
- **Tested Binary:** `livingworld.exe` (`6,562,816` bytes, SHA-256 `c6de7848906ac9cb9163412d2488018cb2a879825684439231c570cdf4addd76`, deleted before commit)
- **Overall Result:** **ZERO server regressions across Waves 8–11 (including post-`lw_net.c` split).** `6 / 7` live verification scripts passed unmodified; `1 / 7` (`bedrock_cooldown_fixture.py --boss`) hit stale hardcoded `BOSS_PACK_VERSION = '2.3.0'` against the active `v2.4.4` pack on disk, and **passed 100%** when probed in-memory with `'2.4.4'`. Both Goose protocol/crossplay unit suites and the DAG dependency check passed.

## 1. Live Bedrock & Crossplay Verification Matrix (`f8af5ec`)

| # | Script | Ports | Result | Exit Code | Wall Time | Key Counts & Observed Metrics |
| :---: | :--- | :--- | :---: | :---: | ---: | :--- |
| 1 | `tools/difftest/bedrock_stats.py` | `29970` (Bedrock), `29971` (Java) | **PASS** | `0` | `56.69s` | **`1,100 / 1,100` (`100.000%`)**, Wilson 95% CI `[99.652%, 100.000%]` (overall p50 `7.957ms`, p95 `510.070ms`, p99 `796.496ms`, max `1456.665ms`) |
| 2 | `tools/difftest/nethernet_smoke.py` | `29972` (Bedrock TCP/UDP) | **PASS** | `0` | `1.25s` | **`4 / 4` checks** (`GET /v1/join` HTTP `200` proto `2225` / `1.26.66`, TLS fast-reject `14.65ms < 100ms` via `eof`, `POST /v1/join` ES384 JWT + detached JWS valid, UDP STUN `0x0101` valid) |
| 3 | `tools/difftest/bedrock_cooldown_fixture.py --boss` | `29973` (Bedrock), `29974` (Java) | **FAIL** *(harness drift)* / **PASS** *(v2.4.4 probe)* | `1` / `0` | `1.83s` | Unmodified script asserts `BOSS_PACK_VERSION = '2.3.0'` (`L28`) while active `D:\LivingWorld-New\packs\livingworld_bedrock_boss_cooldown.mcpack` is `version: [2, 4, 4]` (`89,633` B, SHA-256 `bc137893d85a12ba2d5526d1c1f631b3de0a84583fd09ee355f3939634b7aaf4`). In-memory `'2.4.4'` probe **PASSED** (`java_pack_offers=0`, `refusal=true`, fresh & cached markers `["0:LWCD:00","5:LWCD:03","5:LWCD:06","5:LWCD:10","5:LWCD:13","2:"]`). |
| 4 | `tools/difftest/crossplay_e2e_fixture.py` | `29974` (Java), `29975` (Bedrock) | **PASS** | `0` | `18.72s` | **`5 / 5` steps (`all_passed=true`)**: simultaneous login (`sync_probe_latency_sec=0.141s`), mutual visibility & movement, bidirectional block place/break, chest & furnace containers, graceful stop & persistence reload (`reconnect_sync_probe_latency_sec=0.156s`) |
| 5 | `tools/difftest/bedrock_version_fixture.py` | `29976` (Bedrock) | **PASS** | `0` | `5.41s` | **`5 / 5` cases** (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin` with `spawned=true`, `offers_after_duplicate=1`) |
| 6 | `tools/difftest/bedrock_pack_lifecycle.py` | `29977` (Bedrock) | **PASS** | `0` | `4.60s` | **`5 / 5` assertions** (`bytes=180551`, `cancelled=true`, `reconnect_isolated=true`, `out_of_order=true`, `duplicate_did_not_finish=true`, `spawned=true`) |
| 7 | `tools/difftest/bedrock_hud_quarantine.py` | `29978` (default & `--explicit`) | **PASS** | `0` | `4.00s` / `4.08s` | **`2 / 2` modes** (`pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true`, chat `<HUDProbe> before/after attack` preserved) |

## 2. `bedrock_stats.py` Suite Breakdown (`1,100 / 1,100` PASS)

| Suite | Trials | Passed | Pass Rate | Wilson 95% CI | p50 (ms) | p95 (ms) | p99 (ms) | max (ms) |
| :--- | ---: | ---: | ---: | :---: | ---: | ---: | ---: | ---: |
| 1. RakNet v11 UnconnectedPing MOTD (13-Field) | `250` | `250` | `100.0%` | `[98.487%, 100.0%]` | `7.957` | `15.958` | `19.893` | `21.780` |
| 2. RakNet v11 Handshake + Play Join/Move/Block/Container | `120` | `120` | `100.0%` | `[96.898%, 100.0%]` | `0.403` | `81.489` | `130.824` | `150.771` |
| 3. NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP ES384 Identity | `150` | `150` | `100.0%` | `[97.503%, 100.0%]` | `13.058` | `510.070` | `796.496` | `1046.902` |
| 4. NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | `180` | `180` | `100.0%` | `[97.910%, 100.0%]` | `9.193` | `452.482` | `678.335` | `1456.665` |
| 5. Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | `400` | `400` | `100.0%` | `[99.049%, 100.0%]` | `0.001` | `0.001` | — | — |
| **Total** | **`1,100`** | **`1,100`** | **`100.0%`** | **`[99.652%, 100.0%]`** | **`7.957`** | **`510.070`** | **`796.496`** | **`1456.665`** |

## 3. Goose Unit Suites & Static Checks

| Check | Command | Result |
| :--- | :--- | :---: |
| 1. Bedrock Protocol Suite | `goose run tests/test_area02_bedrock_protocol.goose` | **PASS** (`[PASS] test_area02_bedrock_protocol`) |
| 2. Crossplay Suite | `goose run tests/test_area14_crossplay.goose` | **PASS** (`[PASS] test_area14_crossplay`) |
| 3. DAG Dependency Check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2191` edges, `0` violations/cycles) |

## 4. Interface Change Request (Unowned Harness Path)

- **`ICR-W12-BEDROCK-COOLDOWN-VER` (`tools/difftest/bedrock_cooldown_fixture.py:28`):**
  Update `BOSS_PACK_VERSION` from `'2.3.0'` to read `manifest.json`'s `header.version` dynamically from the `--pack` archive (currently `[2, 4, 4]` → `'2.4.4'`), eliminating recurring version-bump harness drift.
