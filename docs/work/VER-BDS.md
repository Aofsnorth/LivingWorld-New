# VER-BDS — Bedrock 26.66 Statistical Equivalence & Protocol Verification Audit

- **Work Package:** `VER-BDS` (Squad 9, Subagent #9 — `S9-VER-BDS`)
- **Date (UTC):** `2026-11-30T23:32:57Z` (Local: `2026-12-01 06:32:57+07:00`)
- **Branch / Worktree:** `wp/s9-ver-bds` at `.cache/worktrees/s9_ver_bds` (branched from `main` @ `836d04f94da4b785a81af734bdfdb09df9ecf485`)
- **Scratch Directory:** `.cache/tmp/VER-BDS` (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\VER-BDS\goose_home`)
- **Port Allocation:** `28800–28899` (strictly enforced across every server instance: `28800–28825` used)

---

## 1. Binary Provenance

| Binary | Path | Size (bytes) | LastWriteTime (UTC) | SHA-256 |
| --- | --- | ---: | --- | --- |
| LivingWorld Candidate | `D:\LivingWorld-New\livingworld.exe` | `4,896,768` | `2026-11-30T22:23:34Z` | `C520EB68C6F728CDC91B15E4C49C2294F0DD00B25496FCE54C087ABAB80D6807` |
| Official BDS `1.26.66.1` | `D:\LivingWorld-New\.cache\bds-1.26.66.1\bedrock_server.exe` | `232,650,096` | `2026-11-17T14:30:20Z` | `3CED9E27C540849661FD7D56F4169A493E91A01096FB5B1E3CB9BB7DA2277C16` |

---

## 2. Explicit Scope Separation (LivingWorld Local Suite vs. Official BDS Oracle)

1. **LivingWorld Protocol `2225` Local Statistical & Fixture Suite (Measured Here):**
   - Exercises `livingworld.exe` directly over local RakNet v11 (MOTD, handshake, login, movement, block set/break/place, chest/furnace open, version admission, pack quarantine, pack lifecycle, BossEvent cooldown overlay), local pure-Goose NetherNet (HTTP `/v1/join`, TLS ClientHello fast-reject, RFC 8827 SDP ES384 JWT + detached JWS, UDP STUN, DTLS 1.2 `0xC02B`/P-384, RFC 4960 SCTP + RFC 8832 DCEP), and static offline checks against cached Mojang `v1.26.66` protocol JSON schemas and `block_states.nbt` / `vanilla_items.nbt`.
2. **Official BDS `1.26.66.1` Gameplay Oracle Blocker (NOT Measured — Blocked):**
   - Per `docs/BLOCKERS.md` and `docs/BEDROCK_LOGIN_EVIDENCE.md`, Official BDS `1.26.66.1` (build `53696234`, branch `r/26_u6`) explicitly logs `NetherNet is the only supported transport type`. RakNet v11 is unsupported by BDS `1.26.66.1`; **LivingWorld's RakNet v11 passes MUST NEVER be represented as BDS gameplay parity.**
   - Over NetherNet, prior oracle probes (`.cache/bds-nethernet-placeholder.json`, `.cache/bds-nethernet-offline-claims.json`) achieved ICE connected, both DataChannels open, and `NetworkSettings (143)`, but BDS rejected all 6 synthetic/offline `Login (1)` packets with `PacketViolationWarning (156): "Connection Request invalid.\nreadNoHeader failed! packetId: 1"`.
   - Zero `PlayStatus`, `StartGame`, chunk, spawn, or gameplay RNG traces exist from official BDS `1.26.66.1`. Unblocking true BDS statistical equivalence requires a legitimate authenticated licensed test account (retail `26.66` control + pinned protocol-2225 client capture).

---

## 3. `tools/difftest/bedrock_stats.py` Execution Results (`>= 1,000` Trials)

Command executed:
```bash
python tools/difftest/bedrock_stats.py \
  --bin D:\LivingWorld-New\livingworld.exe \
  --host 127.0.0.1 --port 28800 --java-port 28801 \
  --report .cache/tmp/VER-BDS/bedrock_stats_raw.md \
  --json-out .cache/tmp/VER-BDS/bedrock_stats.json
```

- **Exit Code:** `1` (`15` failures in Suite 4)
- **Wall Time:** `42.20s`
- **Pooled Result:** `1,085 / 1,100` (`98.636%`), Wilson 95% CI `[97.762%, 99.172%]`
- **Live-Only Result (Suites 1–4):** `685 / 700` (`97.857%`), Wilson 95% CI `[96.495%, 98.697%]`

| Suite | Mode | Trials | Passed | Failed | Pass Rate | 95% Wilson CI | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| 1. RakNet v11 UnconnectedPing MOTD (13-Field) | Live | 250 | 250 | 0 | 100.00% | [98.49%, 100.00%] | 10.556 | 11.203 | 11.556 | 11.602 |
| 2. RakNet v11 Handshake + Play Join / Move / Block / Container | Live | 120 | 120 | 0 | 100.00% | [96.90%, 100.00%] | 0.335 | 30.037 | 30.870 | 55.798 |
| 3. NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP ES384 | Live | 150 | 150 | 0 | 100.00% | [97.50%, 100.00%] | 15.157 | 221.130 | 236.580 | 242.221 |
| 4. NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | Live | 180 | 165 | 15 | 91.67% | [86.71%, 94.89%] | 3.050 | 1624.033 | 1641.608 | 1652.220 |
| 5. Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | Static | 400 | 400 | 0 | 100.00% | [99.05%, 100.00%] | 0.001 | 1.387 | 2.008 | 3.931 |
| **TOTAL / POOLED** | **Mixed** | **1100** | **1085** | **15** | **98.64%** | **[97.76%, 99.17%]** | **3.050** | **1624.033** | **1641.608** | **1652.220** |

### Root-Cause Diagnosis of Suite 4 Regression (`15 / 30` Alternating `DTLS+SCTP` Failures)

- **Symptom:** Sample failures in `.cache/tmp/VER-BDS/bedrock_stats.json` are `DTLS+SCTP #1, #3, #5, #7, #9` (all 15 odd trials out of 30) timing out after `1.5s` with `SCTP COOKIE_ACK not received`.
- **Deterministic Reproduction:** A standalone 4-trial probe of `DtlsSctpClient.complete_handshake_and_sctp_dcep()` on a single reused UDP socket against `livingworld.exe` (ports `28824/28825`) reproduced the exact alternating sequence: `trial 0: (True, 'ok')`, `trial 1: (False, 'SCTP COOKIE_ACK not received')`, `trial 2: (True, 'ok')`, `trial 3: (False, 'SCTP COOKIE_ACK not received')`.
- **Exact Server Code Path (`src/protocol/bedrock/nethernet.goose:182-196`):**
  1. On an even trial (e.g., #0), `g_nn.peers[nn_slot].sctp_ready` starts `false`, SCTP reaches `established = true`, `sctp_ready = true`, and a Bedrock peer slot (`peer_idx`) is attached.
  2. On the next odd trial (#1), `bedrock_stats.py` reuses the same UDP socket (`127.0.0.1:<local_port>`) without closing the prior SCTP association. DTLS re-handshakes on the same `nn_slot` (`sctp_ready` remains `true`).
  3. When `SCTP INIT` arrives, `sctp_handle_packet` (`src/protocol/bedrock/nethernet/sctp.goose:110-120`) resets `assoc.established = false` and sends `INIT_ACK`.
  4. Immediately afterward, `nethernet.goose:190-196` evaluates `if was_ready && !g_dtls[nn_slot].sctp.established` as `true` and sets `s.peers[spidx].pending_disconnect = true`.
  5. On the next server tick, disconnect cleanup runs `dtls_reset_slot(nn_slot)`, wiping the freshly established DTLS session right before/as `COOKIE_ECHO` arrives, causing `COOKIE_ECHO` to be silently dropped (`sess.state < DTLS_STATE_CCS_RX`).
  6. Because `nn_slot` is now wiped clean, the next even trial (#2) succeeds from a fresh state.
- **Interface / Bug Fix Recommendation (for NetherNet owner WP):** Distinguish `SCTP_CHUNK_INIT` (association restart/re-init) from `SCTP_CHUNK_SHUTDOWN`/`SCTP_CHUNK_ABORT` when setting `pending_disconnect = true` in `src/protocol/bedrock/nethernet.goose:190-196`, or reset `sctp_ready = false` cleanly when a new DTLS handshake starts on an existing `nn_slot`.

---

## 4. Fresh Bedrock Protocol Verification Fixtures (All `PASS`, Ports `28810–28821`)

All 5 existing Bedrock protocol verification fixture scripts (6 executions total) were run via `.cache/tmp/VER-BDS/run_fixtures.py` with every server port strictly inside `28800–28899`:

| Fixture | Command / Mode | Ports (BR/JE) | Exit | Wall (s) | Verified Assertions |
| --- | --- | --- | ---: | ---: | --- |
| `bedrock_version_fixture.py` | Protocol 2225 admission | `28810 / 28811` | `0` | `5.537` | `newerLogin`, `olderLogin`, `shortSettings`, `longSettings` rejected with Disconnect; `validLogin` spawns and ignores duplicate `Login` (`offers_after_duplicate=1`) |
| `bedrock_hud_quarantine.py` | Auto-discovery (`livingworld_bedrock_cooldown.mcpack`) | `28812 / 28813` | `0` | `4.014` | `pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true`, clean `<HUDProbe> before/after attack` chat |
| `bedrock_hud_quarantine.py` | `--explicit` (`resourcePackPath`) | `28818 / 28819` | `0` | `4.032` | Same fail-closed quarantine even when explicitly configured in `config.yml` |
| `bedrock_pack_lifecycle.py` | Synthetic 2-chunk `180,551` B `.mcpack` | `28814 / 28815` | `0` | `4.458` | `cancelled=true`, `reconnect_isolated=true`, `out_of_order=true`, `duplicate_did_not_finish=true`, `spawned=true` |
| `bedrock_cooldown_fixture.py` | `--boss` (`84,785` B BossEvent pack) | `28816 / 28817` | `0` | `5.467` | `java_pack_offers=0`, `refusal=true`, SHA-256 `13f1cbffd2a39eb5ddb3be172edf30bac807d3fa40a30f0c713448f1235f873b`, fresh & cached markers `0:LWCD:00 -> 5:LWCD:03 -> 5:LWCD:06 -> 5:LWCD:10 -> 5:LWCD:13 -> 2:` |
| `nethernet_smoke.py` | `--no-boot` (external server on `28820/28821`) | `28820 / 28821` | `0` | `0.537` | `GET /v1/join` HTTP 200 (`2225`/`1.26.66`), TLS ClientHello reject `9.98 ms` (`eof`), `POST /v1/join/{id}` ES384 JWT + detached JWS matches SDP SHA-256 fingerprint, UDP STUN `0x0101` + `XOR-MAPPED-ADDRESS` + `MESSAGE-INTEGRITY` + `FINGERPRINT` |

*(Note: `nethernet_smoke.py` was invoked with `--no-boot` against an explicitly configured `livingworld.exe` on `28820/28821` because its default boot path allocates an OS-ephemeral Java port outside `28800–28899`.)*

---

## 5. Audit of `tools/difftest/bedrock_stats.py` Methodology

1. **Trial Counts & Static Inflation:**
   - Total trials = `1,100` (`>= 1,000`), but `400` (`36.4%`) are deterministic offline file checks in Suite 5 (`constants.goose`, cached Mojang JSON schemas, `lw_bedrock_26_66_data.c`, and `.cache/bedrock-2225-data/*.nbt`). Only `700` trials hit the live server.
   - In Suite 2, if a session's join fails (`continue`), the remaining 7 sub-trials in that session are skipped, which can silently shrink the denominator below 120.
2. **Wilson 95% Confidence Interval:**
   - The `wilson_ci_95()` implementation uses `z = 1.959963984540054` and the exact Wilson score formula; calculations verified accurate.
   - However, pooling heterogeneous suites (static file checks + live RakNet + live NetherNet) violates the i.i.d. Bernoulli assumption, and Suite 4's 15 failures are deterministic alternating state-machine bugs rather than independent random trials.
3. **Overall Latency Percentiles:**
   - `bedrock_stats.py:725-728` computes `overall["p50_ms"]` as the median of the 5 per-suite medians and `overall["p95_ms"]`/`p99_ms`/`max_ms` as `max()` across suites rather than computing true pooled percentiles over all latency samples.
4. **Non-Deterministic Gameplay Mechanics:**
   - Zero non-deterministic Bedrock gameplay mechanics (combat RNG, loot tables, mob spawning/AI, random block ticks, weather) are tested against official BDS `1.26.66.1`. Until the authenticated NetherNet Login blocker is resolved, `bedrock_stats.py` measures LivingWorld-local transport/protocol/schema consistency only.

---

## 6. Files Updated & Artifacts

- `docs/BEDROCK_STATS_REPORT.md` — updated under advisory lock with fresh `2026-11-30T23:32:57Z` measurements, binary SHA-256s, Wilson 95% CIs, Suite 4 regression root cause, fixture results, and honest BDS oracle scope disclosures.
- `docs/work/VER-BDS.md` — committed on `wp/s9-ver-bds` and copied to `D:\LivingWorld-New\docs\work\VER-BDS.md`.
- Scratch evidence retained in `.cache/tmp/VER-BDS/` (`bedrock_stats.json`, `fixtures_summary.json`, `nethernet_smoke.json`, and per-fixture `summary.json` / `server.log`).
