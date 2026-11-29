# LivingWorld-New Known Blockers & Upstream Limitations

## Current open P0 — player damage feedback (2026-11-29)

- NetherNet probe advanced beyond transport: three attempts reached connected ICE, both DataChannels and NetworkSettings (143), but Login (1) was rejected with `Connection Request invalid. readNoHeader failed! packetId: 1`. No StartGame, chunks or spawn; peer close timed out on each. Raw `.cache/bds-nethernet-placeholder.json` and `.log`. Independent follow-up with schema-confirmed length framing and JSPrismarine offline JWT claim shape produced three more identical failures (`.cache/bds-nethernet-offline-claims.json`, BDS build 53696234). The exact failed validation constraint is unknown. Stop retries until a known-good protocol-2225 client Login trace or independently demonstrated compatible implementation is available.

- Nonlethal Java cactus feedback passes the focused packet contract. Strict per-tick equality still fails/is not measurable with the present harness: vanilla players continue ticking during world freeze; candidate capture uses wall clock; health regeneration and contact setup differ. Exact sound RNG and complete tracking/packet order are not established.
- Java nonlethal lava focused feedback and 10-tick intervals now match, but ignition/extinguish metadata timing and motion still differ. Other damage sources, absorption, fatal hits and mixed-source hits require separate oracle scenarios. Historical worldgen deltas below are blocking strict acceptance, regardless of the previous non-blocking label.
- BDS 1.26.66.1 boots successfully. Its actual startup log states `NetherNet is the only supported transport type`. RakNet diagnostic reached NetworkSettings (143), then PacketViolationWarning (156) and disconnect on all three attempts. Default NetherNet mode gave no RakNet UDP response. A real NetherNet oracle client is required; do not treat the LivingWorld RakNet fallback as BDS parity. Raw logs: `.cache/bds-oracle-probe.json`, `.cache/bds-oracle-raknet.json`, `.cache/bds-oracle-strict.json`.
- Integrated contact comparison: latest 68 cactus, 110 magma and 38 lava strict differences; all three focused nonlethal contracts pass. Passive enqueue tick tracing confirms 10-tick intervals and T+1 health metadata after correction, but candidate lacks vanilla T+1 player motion, exact tracking and sound seeds. The recorded receive window is still not an authoritative tick. Magma movement disconnect resolved by ClientTickEnd; instant-health command on reused account still needs health sync. The first combined lava run included a fatal oracle hit, which fails the nonlethal contract; a separate death regression is required.

> Last verified: 2026-11-28 against official Java Edition `26.3` `server.jar` (`DataVersion: 5023`) and Bedrock Edition `26.66` (`1.26.66`, protocol `2225`).

## 1. Upstream `steel_bridge.dll` (SteelMC `0.16.0+mc26.3`) Overworld Worldgen Residual Delta

- **Status**: Upstream library limitation (non-blocking for gameplay; 99.7229% block-state parity).
- **Evidence** (`python tools/verify_worldgen_parity.py --seeds 20 --workers 4`):
  - Scope: `20 seeds × 25 chunks = 500 chunks` (`49,152,000` block states) compared directly against official Java `26.3` `server.jar`.
  - Block-state agreement: **`49,015,800 / 49,152,000` (`99.7229%`)**.
  - Exact per-chunk SHA-256 matches: **`8 / 500` (`1.6000%`)**, **`492 / 500`** chunks have minor residual differences (`0.2771%` of block states), concentrated in leaf decoration (`distance`/`persistent` edge cases) and aquatic flora placement inside the prebuilt `steel_bridge.dll`.
- **Resolution Path**: Updating upstream SteelMC's Rust generator to achieve 100.0000% SHA-256 chunk parity requires upstream Rust changes outside this Goose repository.

## 2. Upstream `steel_bridge.dll` Exposes Overworld Only (No Nether / End FFI)

- **Status**: Upstream FFI boundary limitation.
- **Evidence**: Export table inspection of `src/native/steel_bridge.dll` confirms only four C ABI exports: `steel_context_new`, `steel_generate_chunk`, `steel_context_free`, and `steel_buffer_free` (no dimension parameter).
- **Mitigation**: Nether (`Y=0..127` with bedrock floor/ceiling, biomes, lava ocean at `Y=31`, glowstone, ores, `8:1` portal scaling) and The End (`Y=0..255` with main island obsidian pillars, exit portal, outer island ring `> 1000` blocks, chorus plants) are implemented as deterministic pure-Goose generators in `src/world/terrain.goose` and `src/world/dimension.goose`, verified by `tests/test_area03_worldgen.goose`.

## 3. Bedrock Edition `26.60+` (`26.65` / `26.66`) Retail Client NetherNet Transport

- **Status**: Implemented in pure Goose + C99 (zero external dependencies) and verified via unit/integration tests; awaiting live retail Bedrock `1.26.65`/`1.26.66` client smoke verification.
- **Evidence**:
  - **RakNet v11 UDP**: Implemented in `src/protocol/bedrock/{raknet,poll,handshake,session}.goose` (Protocol `2225`), verified by `tests/test_crossplay.goose`, `tests/test_server.goose`, and `tools/difftest/bedrock_bot.py`.
  - **Pure-Goose NetherNet (HTTP Signaling + STUN/ICE + DTLS 1.2 + SCTP/DCEP)**: Implemented in `src/native/lw_dtls_crypto.c`, `src/core/auth/dtls_crypto.goose`, and `src/protocol/bedrock/nethernet/{types,stun,signaling,dtls,sctp}.goose` + `src/protocol/bedrock/nethernet.goose` (RFC 8827 `a=identity` ES384 JWT, SHA-256 `cert_der` fingerprint, `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` on `secp384r1`, RFC 4960 SCTP + RFC 8832 DCEP + Mojang §6.1 1-byte countdown fragmentation) routed into existing Protocol `2225` `handle_game_packet` / `send_reliable`, verified by `test_nethernet_dtls12_handshake_and_sctp_roundtrip` in `tests/test_area02_bedrock_protocol.goose`.
  - **Windows Same-Host Note**: Localhost testing from Windows UWP/GDK retail Bedrock requires loopback exemption (`CheckNetIsolation LoopbackExempt -a -n="Microsoft.MinecraftUWP_8wekyb3d8bbwe"`).
