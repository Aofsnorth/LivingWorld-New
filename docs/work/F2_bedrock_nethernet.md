# F2 — Bedrock 26.66 (Protocol 2225) NetherNet Transport & `ChangeDimension` Audit Report

- **Subagent**: S8-4 (Squad 8 — Protocol & Crossplay)
- **Branch / Worktree**: `wp/s8-f2-bedrock-nethernet` (`.cache/worktrees/s8-f2-bedrock-nethernet`)
- **Target**: Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Reference Sources**:
  - `.cache/bedrock-protocol-docs-1.26.66/additional_docs/NetherNetOnboardingGuide.md`
  - `.cache/bedrock-protocol-docs-1.26.66/json/ChangeDimensionPacket.json` & `ChangeDimensionPacketPayload.json`
  - `.cache/bedrock-protocol-docs-1.26.66/json/ServerboundLoadingScreenPacket.json` & `ServerboundLoadingScreenPacketPayload.json`
  - `.cache/bedrock-protocol-docs-1.26.66/json/PlayerActionType.json`
  - `docs/BEDROCK_LOGIN_EVIDENCE.md`, `docs/BLOCKERS.md`

---

## 1. Wire-Level Audit Findings & Fixes

### 1.1 Mojang §6.1 1-Byte Countdown Fragmentation & Dual-Channel Isolation (`sctp.goose`, `sctp_chunks.goose`)
- **Finding 1 (Critical)**: `sctp_handle_binary_payload` did not take `stream_id` and routed both `ReliableDataChannel` and `UnreliableDataChannel` through the shared `assoc.frag_buf` and `assoc.sctp_seg_rem`. An interleaved `UnreliableDataChannel` message (`[0x00, payload]`) arriving mid-reassembly of a multi-fragment `ReliableDataChannel` message (`0x02`, `0x01`, `0x00`) concatenated into `frag_buf` and prematurely emitted corrupted bytes.
- **Finding 2**: `UnreliableDataChannel` did not enforce Mojang §6.1's no-fragmentation rule: inbound non-zero countdown headers were accepted into `frag_buf`, and outbound `sctp_build_app_packet(..., reliable=false, ...)` fragmented oversized payloads instead of dropping them.
- **Finding 3**: `ReliableDataChannel` countdown headers were not validated for strict descending monotonicity (`hdr == prev - 1`), and orphan SCTP continuation chunks (`B=0`) with no active reassembly were appended into `frag_buf`.
- **Fix**: Added `unreliable_open` and `frag_active` to `SctpAssoc`, isolated `UnreliableDataChannel` direct delivery (strict `B|E`, `hdr == 0`, zero touch to `frag_buf`), enforced descending countdown validation (`hdr == sctp_seg_rem - 1`), dropped orphan continuations, and enforced outbound drop (`return false`) when `!reliable && total_segs > 1`.

### 1.2 RFC 4960 SCTP Verification Tag & RFC 8832 DCEP Bounds (`sctp.goose`)
- **Finding 4**: `sctp_handle_packet` verified CRC-32C but did not validate the 32-bit SCTP Verification Tag (`pkt[4..8]`) per RFC 4960 §8.5 (`0` for `INIT`; `assoc.local_tag` for post-`INIT` non-`ABORT` chunks).
- **Finding 5**: `sctp_handle_dcep` checked `12 + label_len <= payload.len` without validating `protocol_length` (`12 + label_len + proto_len <= payload.len` per RFC 8832 §5.1).
- **Fix**: Added Verification Tag validation in `sctp_handle_packet` and full `label_len + proto_len` bounds checking + `unreliable_open` tracking in `sctp_handle_dcep`.

### 1.3 DTLS 1.2 State Machine & Retransmission Hardening (`dtls.goose`, `dtls_handshake.goose`)
- **Finding 6**: `ChangeCipherSpec` transitioned `DTLS_STATE_HELLO_SENT -> DTLS_STATE_CCS_RX` without confirming `ClientKeyExchange` had derived keys, and encrypted records did not verify `rec_epoch == 1 && keys_derived`.
- **Finding 7**: If the server's `ChangeCipherSpec + ServerFinished` UDP datagram was lost and the client retransmitted `ClientFinished` while `sess.state == DTLS_STATE_ESTABLISHED`, the server rejected it instead of re-emitting the flight (RFC 6347 §4.2.4).
- **Fix**: Added `keys_derived` and `server_fin_flight` (`u8[..128]`) to `DtlsSession`, gated `CCS` and epoch-1 decryption on `keys_derived` / `rec_epoch == 1`, and cached + re-emitted `server_fin_flight` on retransmitted `ClientFinished`.

### 1.4 STUN / ICE Buffer Safety (`stun.goose`)
- **Finding 8**: `build_stun_binding_response` and `build_stun_binding_request` did not call `out.clear()`, corrupting header length, `MESSAGE-INTEGRITY`, and `FINGERPRINT` if reused with a non-empty buffer.
- **Fix**: Added `out.clear()` at entry of both encoders.

### 1.5 Bedrock `ChangeDimension` (`0x3D`), `ServerboundLoadingScreen` (`312`) & `ChangeDimensionAck` (`14`) (`nethernet.goose`)
- Implemented schema-verified Bedrock 26.66 (Protocol 2225) wire codecs and transition state machine in `src/protocol/bedrock/nethernet.goose` (`namespace bedrock_proto`):
  - `encode_change_dimension` / `decode_change_dimension`: Packet ID `0x3D` (`61`), `Dimension ID` (`ZigZag32`), `Position` (`3x f32le`), `Respawn` (`u8` bool), optional `Loading Screen Id` (`u8` presence + `u32le`).
  - `encode_serverbound_loading_screen` / `decode_serverbound_loading_screen`: Packet ID `312`, `Loading Screen Packet Type` (`ZigZag32`: `1=StartLoadingScreen`, `2=EndLoadingScreen`), optional `Loading Screen Id` (`u8` + `u32le`).
  - `encode_change_dimension_ack`: S->C `PlayerAction` (`0x24`) with `ChangeDimensionAck = 14`.
  - `ChangeDimensionState`, `begin_bedrock_change_dimension`, `handle_bedrock_loading_screen` (validates expected loading screen ID), and `handle_bedrock_change_dimension_ack` (emits `PlayStatus(PLAYER_SPAWN)` + S->C `PlayerAction(ChangeDimensionAck)`).

---

## 2. Interface Change Request (ICR) — Shared Bedrock Play / Packet Wiring (Target: S8-5)

Because `src/protocol/bedrock_packets/constants.goose` and `src/protocol/bedrock/play.goose` are outside S8-4's owned paths (owned by S8-5 `wp/s8-f2-bedrock-play`), S8-4 requests the following minimal wiring hook:

1. **`src/protocol/bedrock_packets/constants.goose`**:
   - Add `const PK_CHANGE_DIMENSION: i32 = 0x3D;` (`61`)
   - Add `const PK_SERVERBOUND_LOADING_SCREEN: i32 = 312;`
   - Add `const PLAYER_ACTION_CHANGE_DIMENSION_ACK: i32 = 14;`
2. **`src/protocol/bedrock/types.goose`**:
   - Add `change_dim: ChangeDimensionState = ChangeDimensionState {}` to `BedrockPeer` (or store per-peer slot alongside `g_nn`).
3. **`src/protocol/bedrock/play.goose`**:
   - In `PK_PLAYER_ACTION`: when `act == bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK`, call `bedrock_proto::handle_bedrock_change_dimension_ack(...)`, send `play_st_out` + `ack_pkt_out` via `send_reliable`, update `pmgr.players[pidx].dim`, and reset chunk queue for the target dimension.
   - In `handle_single_game_packet`: handle `PK_SERVERBOUND_LOADING_SCREEN` (`312`) via `bedrock_proto::handle_bedrock_loading_screen(...)` (disconnect on unexpected loading screen ID per Mojang schema).

---

## 3. TDD Difftest Evidence (Red -> Green)

- **Red phase (before fixes)**: Added `test_nethernet_countdown_and_dual_channel_isolation` and `test_nethernet_sctp_vtag_and_dtls_stun_hardening` in `tests/test_area02_bedrock_protocol.goose`. Running `goose run tests/test_area02_bedrock_protocol.goose` failed immediately at line `765` (`assert(msg.len == 2 && msg[0] == 0xDE && msg[1] == 0xAD)`), confirming interleaved `UnreliableDataChannel` corrupted `ReliableDataChannel` reassembly.
- **Green phase (after fixes)**: All tests in `tests/test_area02_bedrock_protocol.goose` (including new `test_bedrock_change_dimension_2666_wire_and_handler`) passed with exit code `0`.

---

## 4. Mandatory 5-Gate Verification Status

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | PASS |
| 2 | `goose check livingworld.goose` | PASS |
| 3 | `goose check tests/run_tests.goose` | PASS |
| 4 | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | PASS (`4,309,504` bytes; binary removed before commit) |

### Live NetherNet Smoke Evidence (`python tools/difftest/nethernet_smoke.py --bin ./livingworld.exe --port 27300`)
- `get_v1_join`: **PASS** (HTTP `200`, `protocol: 2225`, `version: "1.26.66"`, `dataVersion: 7`, `connection: 4`).
- `tls_clienthello_fast_reject`: **PASS** (`2.52 ms` `< 100 ms`, `eof`).
- `post_v1_join_sdp_identity`: **PASS** (HTTP `200 application/sdp`, `ES384` `P-384` JWT signature valid, detached JWS cryptographically matches `a=fingerprint:sha-256`).
- `udp_stun_binding`: **PASS** (`0x0101`, `XOR-MAPPED-ADDRESS`, `MESSAGE-INTEGRITY`, and `FINGERPRINT` verified).

---

## 5. Open Blockers

1. **BDS 1.26.66.1 Authenticated Login Oracle (unchanged, per `docs/BEDROCK_LOGIN_EVIDENCE.md`)**: Live BDS 1.26.66.1 rejects synthetic/unauthenticated `Login` (`0x01`) packets with `Connection Request invalid. readNoHeader failed! packetId: 1`; full live retail Bedrock 26.66 end-to-end admission still requires a licensed authenticated test account.
2. **S8-5 ICR Wiring**: `ChangeDimension` (`0x3D`) and `ServerboundLoadingScreen` (`312`) codecs and state machine are complete and tested in `bedrock_proto`, awaiting S8-5 wiring into `src/protocol/bedrock/play.goose` and `src/protocol/bedrock_packets/constants.goose`.
