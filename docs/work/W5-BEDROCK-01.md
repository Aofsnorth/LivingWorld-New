# W5-BEDROCK-01 — Bedrock 26.66 (Protocol 2225) Stats & Fixtures Re-Verification

- **Worktree / Branch:** `.cache/worktrees/W5-BEDROCK-01` / `wp/W5-BEDROCK-01`
- **Baseline Commit:** `5cfecc3` (`5cfecc37ae9772e79d2affe782a7b65e03e1c25a`)
- **Port Range (Exclusive):** `22400-22499`
- **Date (UTC):** `2026-12-01T08:54:35Z`
- **Built Binary:** `.cache/tmp/W5-BEDROCK-01/livingworld.exe` (`5,816,320` bytes, SHA-256 `b7180bdb54a08ed8117cf6e456d76b4694063dd86efa6754f4d50ff9bf2ebcea`)

## Verification Suite Breakdown (6 / 6 PASS)

| # | Script | Ports | Result | Exit Code | Key Counts / Checks |
| --- | --- | --- | --- | ---: | --- |
| 1 | `tools/difftest/bedrock_stats.py` | `22400` (Bedrock), `22401` (Java) | **PASS** | `0` | **`1,100 / 1,100` (`100.000%`)**, Wilson 95% CI `[99.652%, 100.000%]`, wall time `34.41s` (Suite 1 MOTD `250/250`, Suite 2 RakNet Play `120/120`, Suite 3 NetherNet HTTP/SDP `150/150`, Suite 4 STUN/DTLS/SCTP `180/180`, Suite 5 Schema/Registry `400/400`) |
| 2 | `tools/difftest/bedrock_version_fixture.py` | `22410` (Bedrock), `22411` (Java) | **PASS** | `0` | **`5 / 5` cases** (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin` with `spawned=true`, `offers_after_duplicate=1`) |
| 3 | `tools/difftest/bedrock_pack_lifecycle.py` | `22420` (Bedrock), `22421` (Java) | **PASS** | `0` | **`5 / 5` assertions** (`bytes=180551`, `cancelled=true`, `reconnect_isolated=true`, `out_of_order=true`, `duplicate_did_not_finish=true`, `spawned=true`) |
| 4 | `tools/difftest/bedrock_hud_quarantine.py` | `22430`/`22431` (default), `22435`/`22436` (`--explicit`) | **PASS** | `0` | **`2 / 2` modes** (`pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true`, normal chat before/after attack preserved) |
| 5 | `tools/difftest/bedrock_cooldown_fixture.py --boss` | `22440` (Bedrock), `22441` (Java) | **PASS** | `0` | **PASS** (`pack_bytes=84785`, `java_pack_offers=0`, `refusal=true`, 6 fresh markers + 6 cached markers `["0:LWCD:00","5:LWCD:03","5:LWCD:06","5:LWCD:10","5:LWCD:13","2:"]`) |
| 6 | `tools/difftest/nethernet_smoke.py` | `22450` (Bedrock TCP/UDP) | **PASS** | `0` | **`4 / 4` checks** (`get_v1_join` 200 OK proto `2225`, `tls_clienthello_fast_reject` `9.54ms < 100ms`, `post_v1_join_sdp_identity` ES384 JWT + detached JWS valid, `udp_stun_binding` `0x0101` MI + FP valid) |

## Notes & Environment Observations

- **Latency Under Parallel Wave 5 Load:** `bedrock_stats.py` ran concurrently with other Wave 5 subagents on the host, so tail latencies (p95/p99/max, e.g., NetherNet HTTP/SDP p95 `537.135ms`, max `1005.657ms`) reflect host CPU contention rather than protocol errors; all `1,100` trials passed with `0` failures.
- **Archive Inputs Used:** `bedrock_hud_quarantine.py` exercised `.cache/bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack` in both auto-discovery and `--explicit` config modes; `bedrock_cooldown_fixture.py --boss` exercised `packs/livingworld_bedrock_boss_cooldown.mcpack` (`84,785` bytes, SHA-256 `13f1cbffd2a39eb5ddb3be172edf30bac807d3fa40a30f0c713448f1235f873b`).
- **BDS Oracle Scope:** As documented in `docs/BLOCKERS.md`, these suites verify LivingWorld's protocol `2225` / RakNet / NetherNet / schema & registry parity locally; authenticated official BDS `1.26.66.1` NetherNet gameplay remains blocked by external Xbox Live auth requirements.

## Goose Verification Gates

- `goose format --check src tests tools livingworld.goose`: **PASS** (exit `0`)
- `goose check livingworld.goose`: **PASS** (exit `0`)
- `goose check tests/run_tests.goose`: **PASS** (exit `0`)
- `goose run tests/run_tests.goose`: **PASS** (exit `0`, `=== ALL TESTS PASSED ===`, 9/9 suites)
- `goose build -o .cache/tmp/W5-BEDROCK-01/livingworld.exe livingworld.goose`: **PASS** (exit `0`)
