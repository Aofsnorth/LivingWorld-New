# W6-BEDROCK-01 — Bedrock 26.66 (Protocol 2225) & Cross-Edition Re-Verification on `c0cff80`

- **Worktree / Branch:** `.cache/wt_active/W6-BEDROCK-01` / `wp/w6-bedrock-01`
- **Baseline Commit:** `c0cff80` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`)
- **Isolated `GOOSE_HOME` / Scratch Dir:** `.cache/tmp/lw/W6-BEDROCK-01/goose_home` / `.cache/tmp/lw/W6-BEDROCK-01`
- **Exclusive Port Range:** `25300-25399`
- **Date (UTC):** `2026-12-01T17:04:49Z`
- **Built Binary:** `.cache/tmp/lw/W6-BEDROCK-01/livingworld.exe` (`5,925,888` bytes, SHA-256 `fbc1ef6de5c23206a59a3551e3ddfce15d4e7c9833985aa1bf7329ac31615e20`)
- **Owned Paths Modified:** `docs/BEDROCK_STATS_REPORT.md`, `docs/BEDROCK_E2E_REPORT.md`, `docs/work/W6-BEDROCK-01.md`

## Verification Suite Results (4 / 7 PASS, 3 / 7 FAIL due to 2 Stale Harness Assertions)

| # | Script | Ports | Result | Exit Code | Key Evidence |
| --- | --- | --- | --- | ---: | --- |
| 1 | `tools/difftest/bedrock_stats.py` | `25300` (Bedrock), `25301` (Java) | **FAIL** *(harness drift)* | `1` | **`1,050 / 1,100` (`95.455%`)**, Wilson 95% CI `[94.057%, 96.535%]`, `16.78s`. Suites 1 (`250/250`), 2 (`120/120`), 4 (`180/180`), 5 (`400/400`) all `100.00%`; Suite 3 `100/150` (`GET /v1/join` `50/50`, TLS fast-reject `50/50`, `POST /v1/join` `0/50` due to `nethernet_smoke.py:286` `typ == "JWT"` check). |
| 2 | `tools/difftest/bedrock_version_fixture.py` | `25315` (Bedrock) | **PASS** | `0` | **`5 / 5` cases** (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin` with `spawned=true`, `offers_after_duplicate=1`) in `5.26s`. *(Initial concurrent run on `25310` hit a transient timeout on `shortSettings`; standalone rerun on `25315` passed `5/5`.)* |
| 3 | `tools/difftest/bedrock_pack_lifecycle.py` | `25320` (Bedrock) | **PASS** | `0` | **`5 / 5` assertions** (`bytes=180551`, `cancelled=true`, `reconnect_isolated=true`, `out_of_order=true`, `duplicate_did_not_finish=true`, `spawned=true`) in `6.99s`. |
| 4 | `tools/difftest/bedrock_hud_quarantine.py` | `25330` (default), `25335` (`--explicit`) | **PASS** | `0` | **`2 / 2` modes** (`pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true`, chat before/after attack preserved) in `10.34s`. |
| 5 | `tools/difftest/bedrock_cooldown_fixture.py --boss` | `25340` (Bedrock), `25341` (Java) | **FAIL** *(harness drift)* | `1` | `AssertionError` at `bedrock_cooldown_fixture.py:86` (`offer()`): fixture hardcodes `BOSS_PACK_VERSION = '2.2.0'` while active `livingworld_bedrock_boss_cooldown.mcpack` is `2.3.0`. |
| 6 | `tools/difftest/nethernet_smoke.py` | `25350` (Bedrock TCP/UDP) | **FAIL** *(harness drift)* | `1` | **`3 / 4` checks** (`get_v1_join` PASS, `tls_clienthello_fast_reject` `9.94ms < 100ms` PASS, `udp_stun_binding` PASS; `post_v1_join_sdp_identity` failed solely on `t_hdr.get("typ") == "JWT"` while `jwt_es384_signature_valid=true` and `detached_jws_matches_sdp_fingerprint=true`). |
| 7 | `tools/difftest/crossplay_e2e_fixture.py` | `25360` (Java), `25361` (Bedrock) | **PASS** | `0` | **`5 / 5` steps (`all_passed=true`)** in `24.01s`. `sync_probe_latency_sec` improved to `0.156s` (Run 1) / `0.140s` (Run 2) vs `4.531s` / `4.359s` on `5cfecc3` (confirming `ICR-CROSSPLAY-SKINBRIDGE-01` fix). |

## Interface Change Requests (ICRs — Outside `W6-BEDROCK-01` Owned Paths)

1. **`ICR-W6-BEDROCK-01-NETHERNET-SMOKE`** (`tools/difftest/nethernet_smoke.py:286`):
   - **Issue:** `src/protocol/bedrock/nethernet/signaling.goose` on `c0cff80` matches BDS `1.26.66.1` `a=identity idp.domain=self` format, emitting JWS header `{"alg": "ES384", "x5u": "..."}` without `"typ": "JWT"`. `nethernet_smoke.py:286` still asserts `t_hdr.get("typ") == "JWT"`, failing both `nethernet_smoke.py` (`3/4`) and `bedrock_stats.py` Suite 3 (`100/150`).
   - **Requested Change:** Update `nethernet_smoke.py:286` to accept `t_hdr.get("x5u")` (BDS `1.26.66.1` `idp.domain=self` format) without requiring `typ == "JWT"`, while continuing to enforce `alg == "ES384"`, `crv == "P-384"`, `jwt_es384_signature_valid`, and `detached_jws_matches_sdp_fingerprint`.
2. **`ICR-W6-BEDROCK-01-COOLDOWN-VER`** (`tools/difftest/bedrock_cooldown_fixture.py:27`):
   - **Issue:** `BOSS_PACK_VERSION = '2.2.0'` is stale after the active BossEvent cooldown pack (`livingworld_bedrock_boss_cooldown.mcpack`) was bumped to `2.3.0` (`[2, 3, 0]`).
   - **Requested Change:** Update `BOSS_PACK_VERSION = '2.3.0'` (or read the expected version from `manifest.json` inside `--pack`).

## CI & Pre-Commit Verification Gate

Command: `python -X utf8 tools/cli/run_ci.py --goose-home D:\LivingWorld-New\.cache\tmp\lw\W6-BEDROCK-01\goose_home` — **`OVERALL: PASS`** (12/12 checks, exit `0`, `187.93s`):

- `goose_format` (`2.259s`): **PASS**
- `goose_check_main` (`9.194s`): **PASS**
- `goose_check_tests` (`15.64s`): **PASS**
- `dag_check` (`1.248s`): **PASS**
- `goose_test_suite` (`46.566s`): **PASS**
- `goose_build` (`64.357s`): **PASS**
- `gen_indexes_check` (`0.328s`): **PASS**
- `py_tests:tools/cli` (`10.137s`): **PASS**
- `py_tests:tools/codegen` (`5.074s`): **PASS**
- `py_tests:tools/difftest` (`0.527s`): **PASS**
- `py_tests:tools/oracle` (`20.39s`): **PASS**
- `old_version_grep` (`0.251s`): **PASS**
