# Bedrock 26.66 (Protocol 2225) Statistical Equivalence Benchmark Report

- **Generated (UTC):** `2026-12-01T17:04:49Z`
- **Baseline Commit:** `c0cff80` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`)
- **Work Package:** `W6-BEDROCK-01` (branch `wp/w6-bedrock-01`)
- **Binary Tested:** `livingworld.exe` (`5,925,888` bytes, mtime `2026-12-02 00:03:43`, SHA-256 `fbc1ef6de5c23206a59a3551e3ddfce15d4e7c9833985aa1bf7329ac31615e20`)
- **Target Protocol:** Minecraft: Bedrock Edition `1.26.66` / `26.66` (Protocol `2225`)
- **Ephemeral Server Ports:** Bedrock UDP/TCP `127.0.0.1:25300`, Java TCP `127.0.0.1:25301`
- **Total Trials Recorded:** **`1,100`** (`>= 1,000` requirement satisfied)
- **Overall Pass Rate:** **`1,050 / 1,100` (`95.455%`)**
- **Wilson 95% Confidence Interval:** `[94.057%, 96.535%]`
- **Total Benchmark Wall Time:** `16.78s`
- **Verdict:** **FAIL — Test-Harness Assertion Drift in Suite 3 (`POST /v1/join/{networkId}`)** (4 of 5 suites `100.00%`; all 50 Suite 3 failures are caused by a stale `t_hdr.get("typ") == "JWT"` check in `tools/difftest/nethernet_smoke.py:286` after BDS `1.26.66.1` signaling alignment, while cryptographic ES384 JWT + detached JWS verification passed `50/50`)

## Per-Suite Results & Latency Percentiles

| Suite | Trials | Passed | Failed | Pass Rate | 95% Wilson CI | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| RakNet v11 UnconnectedPing MOTD (13-Field) | 250 | 250 | 0 | 100.00% | [98.49%, 100.00%] | 10.391 | 11.286 | 12.012 | 13.669 |
| RakNet v11 Handshake + Play Join / Move / Block / Container | 120 | 120 | 0 | 100.00% | [96.90%, 100.00%] | 0.381 | 32.526 | 63.199 | 73.804 |
| NetherNet HTTP /v1/join + TLS Fast-Reject + SDP ES384 Identity | 150 | 100 | 50 | 66.67% | [58.79%, 73.71%] | 3.556 | 170.817 | 183.194 | 189.221 |
| NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | 180 | 180 | 0 | 100.00% | [97.91%, 100.00%] | 3.087 | 104.004 | 108.883 | 110.612 |
| Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | 400 | 400 | 0 | 100.00% | [99.05%, 100.00%] | 0.001 | 1.541 | 1.925 | 2.759 |
| **TOTAL / OVERALL** | **1100** | **1050** | **50** | **95.45%** | **[94.06%, 96.53%]** | **3.087** | **170.817** | **183.194** | **189.221** |

## Coverage & Methodology

1. **RakNet v11 UnconnectedPing MOTD (250 trials):** Validates RakNet magic bytes, server GUID, and all 13 semicolon-delimited Bedrock MOTD fields (`MCPE`, server name, protocol `2225`, version `1.26.66`, online/max players, server GUID, world name, gamemode, gamemode ID, IPv4/IPv6 ports, editor flag).
2. **RakNet v11 Handshake + Play Join / Move / Block / Container (120 trials):** Executes 15 independent full RakNet v11 + Bedrock 26.66 login/spawn sessions (`OpenConnection1/2`, `ConnectionRequest`, `NewIncomingConnection`, `RequestNetworkSettings`, `Login`, `ResourcePackClientResponse`, `StartGame`, `RequestChunkRadius`, `LevelChunk`, `PlayStatus`), 45 `PlayerAuthInput (0x90)` movement updates, 30 block set/break/place (`InventoryTransaction 0x1E` -> `UpdateBlock 0x15`) checks, and 30 chest (`type=0`) & furnace (`type=2`) `ContainerOpen (0x2E)` checks.
3. **NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP RFC 8827 ES384 (150 trials):** 50 `GET /v1/join` JSON protocol/version checks (`50/50` PASS), 50 TCP TLS `ClientHello` `< 100 ms` fast-reject checks (`50/50` PASS), and 50 `POST /v1/join/{networkId}` SDP answer + pure-Python P-384 ES384 JWT & detached JWS fingerprint verification checks (`0/50` due to stale `typ == "JWT"` assertion; see Divergence Diagnosis below).
4. **NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP (180 trials):** 100 UDP STUN Binding (`0x0001` -> `0x0101`) checks with `XOR-MAPPED-ADDRESS`, `MESSAGE-INTEGRITY`, and `FINGERPRINT` validation; 50 live DTLS 1.2 handshake flight checks (`HelloVerifyRequest`, cipher `0xC02B`, `secp384r1`, X.509 cert SHA-256 matching SDP `a=fingerprint:sha-256`); and 30 full encrypted DTLS 1.2 (`AES-128-GCM` + `Finished`) + RFC 4960 SCTP (`INIT`/`INIT_ACK`/`COOKIE_ECHO`/`COOKIE_ACK`) + RFC 8832 DCEP (`OPEN ReliableDataChannel` -> `ACK`) trials.
5. **Official Bedrock 1.26.66 (Protocol 2225) Schema & Registry Parity (400 trials):** Cross-checks LivingWorld's `src/protocol/bedrock_packets/constants.goose` packet IDs against `.cache/bedrock-protocol-docs-1.26.66/json/MinecraftPacketIds.json`, validates 130 official `1.26.66` JSON packet schemas, and verifies `src/native/data/lw_bedrock_26_66_data.c` runtime ID counts (`23,960` block states, `1,658` vanilla items) and sampled entries against `.cache/bedrock-2225-data/block_states.nbt` and `vanilla_items.nbt`.

## Divergence Diagnosis & Statistical Summary

All `50` failures across `1,100` trials occurred exclusively in Suite 3 (`POST /v1/join/{networkId}`):

- **Observed server output on `c0cff80` (all 50/50 trials):**
  - HTTP `200`, `Content-Type: application/sdp`, valid `a=fingerprint:sha-256`
  - `jwt_header`: `{"alg": "ES384", "x5u": "<P-384 SPKI base64>"}` (no `"typ"` field; `jwt_iss: null`)
  - `jwt_crv`: `"P-384"`
  - `jwt_es384_signature_valid`: **`true`** (`50/50`)
  - `detached_jws_matches_sdp_fingerprint`: **`true`** (`50/50`)
- **Root Cause (`ICR-W6-BEDROCK-01-NETHERNET-SMOKE`):** `c0cff80` aligned `src/protocol/bedrock/nethernet/signaling.goose` to BDS `1.26.66.1` `a=identity idp.domain=self` format (JWS header `{"alg":"ES384","x5u":"..."}`), while `tools/difftest/nethernet_smoke.py:286` (invoked by `bedrock_stats.py` Suite 3) still asserts `t_hdr.get("typ") == "JWT"`.
- **Non-affected suites:** Suites 1, 2, 4, and 5 passed **`950 / 950` (`100.000%`)** with `0` failures and substantially lower tail latency (`16.78s` total wall time vs `34.41s` on `5cfecc3`).
