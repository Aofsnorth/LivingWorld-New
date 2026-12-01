# Bedrock 26.66 (Protocol 2225) Statistical Equivalence Benchmark Report

- **Generated (UTC):** `2026-12-01T01:49:10Z`
- **Binary Tested:** `livingworld.exe` (`ae2416e`, `5,400,576` bytes, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`)
- **Target Protocol:** Minecraft: Bedrock Edition `1.26.66` / `26.66` (Protocol `2225`)
- **Ephemeral Server Ports:** Bedrock UDP/TCP `127.0.0.1:28800`, Java TCP `127.0.0.1:28801`
- **Total Trials Recorded:** **`1,100`** (`>= 1,000` requirement satisfied: `700` live + `400` static schema/registry)
- **Overall Pass Rate:** **`1,100 / 1,100` (`100.000%`)**
- **Wilson 95% Confidence Interval:** `[99.652%, 100.000%]`
- **Total Benchmark Wall Time:** `20.53s`
- **Verdict:** **PASS — LivingWorld Local Protocol 2225 & Schema Equivalence (Official BDS 1.26.66.1 Gameplay Oracle Blocked)**

> **Scope Separation Notice (`docs/SUBAGENT_RULES.md`):** Official BDS `1.26.66.1` (`bedrock_server.exe` SHA-256 `3ced9e27c540849661fd7d56f4169a93e91a01096fb5b1e3cb9bb7da2277c16`) reports `NetherNet is the only supported transport type` and rejects unauthenticated/offline `Login (1)` packets with `PacketViolationWarning (156)` (`docs/BLOCKERS.md`, `docs/BEDROCK_LOGIN_EVIDENCE.md`). Therefore, the `1,100 / 1,100` pass rate below measures **LivingWorld-local RakNet v11, pure-Goose NetherNet transport, and official `v1.26.66` JSON schema / NBT registry parity** — NOT official BDS gameplay RNG equivalence.

## Per-Suite Results & Latency Percentiles

| Suite | Mode | Trials | Passed | Failed | Pass Rate | 95% Wilson CI | p50 (ms) |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: |
| 1. RakNet v11 UnconnectedPing MOTD (13-Field) | Live | 250 | 250 | 0 | 100.00% | [98.49%, 100.00%] | 0.184 |
| 2. RakNet v11 Handshake + Play Join / Move / Block / Container | Live | 120 | 120 | 0 | 100.00% | [96.90%, 100.00%] | 0.904 |
| 3. NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP ES384 Identity | Live | 150 | 150 | 0 | 100.00% | [97.50%, 100.00%] | 5.509 |
| 4. NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | Live | 180 | 180 | 0 | 100.00% | [97.91%, 100.00%] | 3.448 |
| 5. Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | Static | 400 | 400 | 0 | 100.00% | [99.05%, 100.00%] | 0.001 |
| **TOTAL / OVERALL** | **Mixed** | **1,100** | **1,100** | **0** | **100.00%** | **[99.65%, 100.00%]** | — |

## Notes

- Suite 4 (`STUN/DTLS/SCTP`) previously regressed to `165/180` on `c520eb68...`; commit `f2d2bf3` (`nethernet.goose:190` SCTP `INIT` re-init guard) resolved it completely (`180/180` PASS).
- Companion Python oracle & CLI test suites verified alongside this run: `tools/oracle` `22/22` PASS (`22.96s`), `tools/cli` `6/6` PASS (`0.10s`), `tools/cli/check_deps.py` PASS (`256` `.goose` files, `1,368` edges, `0` cycles).
