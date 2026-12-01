# Bedrock 26.66 (Protocol 2225) Statistical Verification Report

- **Generated (UTC):** `2026-11-30T23:32:57Z` (VER-BDS audit run)
- **Git Commit (`main`):** `836d04f94da4b785a81af734bdfdb09df9ecf485`
- **Candidate Binary Tested:** `livingworld.exe` (`4,896,768` bytes, mtime `2026-11-30T22:23:34Z`, SHA-256 `C520EB68C6F728CDC91B15E4C49C2294F0DD00B25496FCE54C087ABAB80D6807`)
- **Official BDS Reference Binary (Oracle Blocked — See Scope Disclosure):** `.cache/bds-1.26.66.1/bedrock_server.exe` (`232,650,096` bytes, mtime `2026-11-17T14:30:20Z`, SHA-256 `3CED9E27C540849661FD7D56F4169A493E91A01096FB5B1E3CB9BB7DA2277C16`)
- **Target Protocol:** Minecraft: Bedrock Edition `1.26.66` / `26.66` (Protocol `2225`)
- **Ephemeral Server Ports:** Bedrock UDP/TCP `127.0.0.1:28800`, Java TCP `127.0.0.1:28801` (all fixture runs confined to `28800-28899`)
- **Total Trials Recorded (`tools/difftest/bedrock_stats.py`):** **`1,100`** (`>= 1,000` total trials; `700` live network trials + `400` static schema/registry checks)
- **Overall Pass Rate:** **`1,085 / 1,100` (`98.636%`)** (Live Suites 1–4 only: `685 / 700` = `97.857%`)
- **Wilson 95% Confidence Interval:** `[97.762%, 99.172%]` (Live Suites 1–4 only: `[96.495%, 98.697%]`; see methodology caveats below)
- **Total Benchmark Wall Time:** `42.20s`
- **Verdict:** **FAIL — 15 Deterministic Regression Failures in Suite 4 (`NetherNet DTLS+SCTP` Same-Endpoint Reconnect); BDS 1.26.66.1 Gameplay Oracle Parity UNVERIFIED / BLOCKED**

> **Critical Scope Disclosure (LivingWorld Local Suite vs. Official BDS 1.26.66.1 Oracle):**
> 1. **What this report measures:** LivingWorld-only Protocol `2225` local behavior (RakNet v11 MOTD/handshake/play, NetherNet HTTP `/v1/join` + TLS fast-reject + RFC 8827 SDP ES384 + UDP STUN/DTLS 1.2/SCTP/DCEP, and static v1.26.66 Mojang JSON/NBT schema & registry ID checks) plus 5 live Bedrock protocol verification fixtures.
> 2. **What this report does NOT establish:** Gameplay parity with Official Bedrock Dedicated Server `1.26.66.1` (build `53696234`, branch `r/26_u6`). Per `docs/BLOCKERS.md` and `docs/BEDROCK_LOGIN_EVIDENCE.md`, BDS `1.26.66.1` logs `NetherNet is the only supported transport type` (RakNet v11 is not BDS parity), and all 6 prior synthetic/offline NetherNet `Login (1)` attempts against BDS failed with `PacketViolationWarning (156): "Connection Request invalid.\nreadNoHeader failed! packetId: 1"`. No `PlayStatus`, `StartGame`, chunks, spawn, or non-deterministic gameplay RNG trials have been captured against official BDS `1.26.66.1` yet; an authenticated licensed test account / known-good protocol-2225 client Login trace is required to unblock the BDS gameplay oracle.

## 1. Per-Suite Results & Latency Percentiles (`tools/difftest/bedrock_stats.py`)

| Suite | Mode | Trials | Passed | Failed | Pass Rate | 95% Wilson CI | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| RakNet v11 UnconnectedPing MOTD (13-Field) | Live (LW-only) | 250 | 250 | 0 | 100.00% | [98.49%, 100.00%] | 10.556 | 11.203 | 11.556 | 11.602 |
| RakNet v11 Handshake + Play Join / Move / Block / Container | Live (LW-only) | 120 | 120 | 0 | 100.00% | [96.90%, 100.00%] | 0.335 | 30.037 | 30.870 | 55.798 |
| NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP ES384 Identity | Live (LW-only) | 150 | 150 | 0 | 100.00% | [97.50%, 100.00%] | 15.157 | 221.130 | 236.580 | 242.221 |
| NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | Live (LW-only) | 180 | 165 | 15 | 91.67% | [86.71%, 94.89%] | 3.050 | 1624.033 | 1641.608 | 1652.220 |
| Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | Static (Offline) | 400 | 400 | 0 | 100.00% | [99.05%, 100.00%] | 0.001 | 1.387 | 2.008 | 3.931 |
| **POOLED TOTAL (Suites 1–5)** | **Mixed** | **1100** | **1085** | **15** | **98.64%** | **[97.76%, 99.17%]** | **3.050*** | **1624.033*** | **1641.608*** | **1652.220** |

*\*Note: `bedrock_stats.py` computes overall `p50` as the median of the 5 per-suite p50s and overall `p95`/`p99`/`max` as the `max()` across suites, rather than true pooled percentiles over all 1,100 latency observations.*

### Suite 4 Regression Root Cause (15 / 30 Alternating `DTLS+SCTP` Failures)

- **Observed failures:** Every odd `DTLS+SCTP` trial (`#1, #3, #5, #7, #9, ..., #29`; 15 of 30) timed out after `1.5s` with `SCTP COOKIE_ACK not received`, while every even trial (`#0, #2, ..., #28`; 15 of 30) passed. Reproduced deterministically in a 4-trial probe (`True, False, True, False`) on ports `28824/28825`.
- **Root cause (`src/protocol/bedrock/nethernet.goose:182-196`):** `bedrock_stats.py` reuses a single bound UDP socket (`127.0.0.1:<ephemeral>`) across all 180 Suite 4 trials to stay within `NN_MAX_PEERS` (16), without sending SCTP `SHUTDOWN` or DTLS `CloseNotify` between trials. On an odd trial, the peer re-handshakes DTLS on the same `nn_slot` while `g_nn.peers[nn_slot].sctp_ready` is still `true` from the prior even trial. When `SCTP INIT` arrives, `sctp_handle_packet` sets `assoc.established = false` and replies `INIT_ACK`, which triggers `if was_ready && !g_dtls[nn_slot].sctp.established { s.peers[spidx].pending_disconnect = true; }`. On the next server tick, the peer is disconnected and `dtls_reset_slot(nn_slot)` wipes the DTLS session right as `COOKIE_ECHO` arrives, dropping `COOKIE_ECHO` (`sess.state < DTLS_STATE_CCS_RX`). The wiped slot then allows the next even trial to pass cleanly.

## 2. Fresh Bedrock Protocol Verification Fixtures (Ports `28810–28821`)

All 5 verification fixture scripts (6 runs) passed (`rc=0`) against the same `livingworld.exe` (`SHA-256 C520EB68...`):

| Fixture | Ports (BR/JE) | Result | Wall Time | Key Evidence |
| --- | --- | --- | ---: | --- |
| `bedrock_version_fixture.py` | `28810 / 28811` | **PASS** | `5.54s` | 5/5 cases (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin` + duplicate Login ignored + spawn) |
| `bedrock_hud_quarantine.py` (auto) | `28812 / 28813` | **PASS** | `4.01s` | `pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true` |
| `bedrock_hud_quarantine.py --explicit` | `28818 / 28819` | **PASS** | `4.03s` | Same fail-closed quarantine with explicit `resourcePackPath` |
| `bedrock_pack_lifecycle.py` | `28814 / 28815` | **PASS** | `4.46s` | `180,551` B synthetic pack; `cancelled`, `reconnect_isolated`, `out_of_order`, `duplicate_did_not_finish`, `spawned` all `true` |
| `bedrock_cooldown_fixture.py --boss` | `28816 / 28817` | **PASS** | `5.47s` | `84,785` B pack (`13f1cbff...`), `java_pack_offers=0`, `refusal=true`, fresh & cached BossEvent markers `0:LWCD:00..5:LWCD:13->2:` |
| `nethernet_smoke.py --no-boot` | `28820 / 28821` | **PASS** | `0.54s` | `GET /v1/join` (`2225`/`1.26.66`), TLS reject `9.98 ms` (`<100 ms`), ES384 JWT + detached JWS SDP match, UDP STUN `0x0101` + MI + FP |

## 3. Statistical Methodology Audit

1. **Wilson 95% CI formula:** Mathematically accurate (`z = 1.959963984540054`, standard Wilson score bounds).
2. **Heterogeneous pooling & non-i.i.d. caveat:** `400 / 1,100` (`36.4%`) of trials are static offline file checks (Suite 5, 0 server interaction). Excluding Suite 5 leaves `700` live trials (`< 1,000` live network trials). Moreover, Suite 4's 15 failures are deterministic alternating state-machine failures (not i.i.d. Bernoulli trials), so the pooled Wilson CI must be read as a descriptive interval rather than a true i.i.d. statistical equivalence bound.
3. **Non-deterministic gameplay mechanics gap:** `bedrock_stats.py` does not evaluate any non-deterministic Bedrock gameplay mechanics (loot drops, combat/damage RNG, mob AI, random ticks, weather) against official BDS `1.26.66.1`. Full statistical equivalence per `docs/SUBAGENT_RULES.md` §2.5 requires unblocking the authenticated NetherNet Login oracle against BDS `1.26.66.1`.
