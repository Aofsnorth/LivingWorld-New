# Bedrock 26.66 (Protocol 2225) Statistical Equivalence Benchmark Report

- **Generated (UTC):** `2026-12-01T08:54:35Z`
- **Baseline Commit:** `5cfecc3` (`5cfecc37ae9772e79d2affe782a7b65e03e1c25a`)
- **Binary Tested:** `livingworld.exe` (`5,816,320` bytes, mtime `2026-12-01 15:52:48`, SHA-256 `b7180bdb54a08ed8117cf6e456d76b4694063dd86efa6754f4d50ff9bf2ebcea`)
- **Target Protocol:** Minecraft: Bedrock Edition `1.26.66` / `26.66` (Protocol `2225`)
- **Ephemeral Server Ports:** Bedrock UDP/TCP `127.0.0.1:22400`, Java TCP `127.0.0.1:22401`
- **Total Trials Recorded:** **`1,100`** (`>= 1,000` requirement satisfied)
- **Overall Pass Rate:** **`1,100 / 1,100` (`100.000%`)**
- **Wilson 95% Confidence Interval:** `[99.652%, 100.000%]`
- **Total Benchmark Wall Time:** `34.41s`
- **Verdict:** **PASS — Statistically Equivalent**

## Per-Suite Results & Latency Percentiles

| Suite | Trials | Passed | Failed | Pass Rate | 95% Wilson CI | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| RakNet v11 UnconnectedPing MOTD (13-Field) | 250 | 250 | 0 | 100.00% | [98.49%, 100.00%] | 0.070 | 11.265 | 34.992 | 81.852 |
| RakNet v11 Handshake + Play Join / Move / Block / Container | 120 | 120 | 0 | 100.00% | [96.90%, 100.00%] | 0.451 | 48.662 | 83.673 | 116.645 |
| NetherNet HTTP /v1/join + TLS Fast-Reject + SDP ES384 Identity | 150 | 150 | 0 | 100.00% | [97.50%, 100.00%] | 4.556 | 537.135 | 890.952 | 1005.657 |
| NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | 180 | 180 | 0 | 100.00% | [97.91%, 100.00%] | 6.385 | 171.352 | 393.759 | 488.715 |
| Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | 400 | 400 | 0 | 100.00% | [99.05%, 100.00%] | 0.001 | 2.756 | 6.653 | 60.843 |
| **TOTAL / OVERALL** | **1100** | **1100** | **0** | **100.00%** | **[99.65%, 100.00%]** | **0.451** | **537.135** | **890.952** | **1005.657** |

## Coverage & Methodology

1. **RakNet v11 UnconnectedPing MOTD (250 trials):** Validates RakNet magic bytes, server GUID, and all 13 semicolon-delimited Bedrock MOTD fields (`MCPE`, server name, protocol `2225`, version `1.26.66`, online/max players, server GUID, world name, gamemode, gamemode ID, IPv4/IPv6 ports, editor flag).
2. **RakNet v11 Handshake + Play Join / Move / Block / Container (120 trials):** Executes 15 independent full RakNet v11 + Bedrock 26.66 login/spawn sessions (`OpenConnection1/2`, `ConnectionRequest`, `NewIncomingConnection`, `RequestNetworkSettings`, `Login`, `ResourcePackClientResponse`, `StartGame`, `RequestChunkRadius`, `LevelChunk`, `PlayStatus`), 45 `PlayerAuthInput (0x90)` movement updates, 30 block set/break/place (`InventoryTransaction 0x1E` -> `UpdateBlock 0x15`) checks, and 30 chest (`type=0`) & furnace (`type=2`) `ContainerOpen (0x2E)` checks.
3. **NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP RFC 8827 ES384 (150 trials):** 50 `GET /v1/join` JSON protocol/version checks, 50 TCP TLS `ClientHello` `< 100 ms` fast-reject checks, and 50 `POST /v1/join/{networkId}` SDP answer + pure-Python P-384 ES384 JWT & detached JWS fingerprint verification checks.
4. **NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP (180 trials):** 100 UDP STUN Binding (`0x0001` -> `0x0101`) checks with `XOR-MAPPED-ADDRESS`, `MESSAGE-INTEGRITY`, and `FINGERPRINT` validation; 50 live DTLS 1.2 handshake flight checks (`HelloVerifyRequest`, cipher `0xC02B`, `secp384r1`, X.509 cert SHA-256 matching SDP `a=fingerprint:sha-256`); and 30 full encrypted DTLS 1.2 (`AES-128-GCM` + `Finished`) + RFC 4960 SCTP (`INIT`/`INIT_ACK`/`COOKIE_ECHO`/`COOKIE_ACK`) + RFC 8832 DCEP (`OPEN ReliableDataChannel` -> `ACK`) trials.
5. **Official Bedrock 1.26.66 (Protocol 2225) Schema & Registry Parity (400 trials):** Cross-checks LivingWorld's `src/protocol/bedrock_packets/constants.goose` packet IDs against `.cache/bedrock-protocol-docs-1.26.66/json/MinecraftPacketIds.json`, validates 130 official `1.26.66` JSON packet schemas, and verifies `src/native/data/lw_bedrock_26_66_data.c` runtime ID counts (`23,960` block states, `1,658` vanilla items) and sampled entries against `.cache/bedrock-2225-data/block_states.nbt` and `vanilla_items.nbt`.

## Statistical Equivalence Summary

All `1,100` trials passed (`0` failures). By the Wilson score interval at 95% confidence, the true Bedrock 26.66 (Protocol 2225) protocol & state equivalence rate is bounded within `[99.652%, 100.000%]`, satisfying the `>= 1,000` trials statistical equivalence criterion.
