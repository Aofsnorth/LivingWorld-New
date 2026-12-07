# VP-NET06: Bedrock 26.66 Handshake, Login Auth & NetherNet Transport Audit

- **Agent**: NET06 (`sub_37`)
- **Date**: 2026-12-06
- **Scope**: `src/protocol/bedrock/handshake.goose`, `src/protocol/bedrock/nethernet.goose`, `src/protocol/bedrock/nethernet/**` (`dtls.goose`, `dtls_handshake.goose`, `dtls_dispatch.goose`, `sctp.goose`, `signaling.goose`, `signaling_http.goose`, `change_dimension.goose`)
- **Target parity**: Bedrock 26.66 / Protocol 2225 (`BDS 1.26.66.1`)
- **Code changes**: None applied in this pass (audit report only)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Executive Summary

The Bedrock handshake and NetherNet transport stack implements rigorous protocol-version gating (`2225`), fail-closed ES384 certificate chain verification against Mojang's P-384 root SPKI, RFC 7983 UDP demultiplexing (STUN / DTLS 1.2 / RakNet), constant-time STUN `MESSAGE-INTEGRITY` HMAC-SHA1 verification, DTLS 1.2 `ECDHE_ECDSA_AES128_GCM_SHA256` with HMAC-SHA256 `HelloVerifyRequest` cookies, 48-bit sequence-number overflow guards, and a post-AEAD RFC 6347 64-bit sliding anti-replay window. A few minor hardening and disconnect-delivery gaps are noted below.

## 2. Verified Controls & Findings

### 2.1 Handshake & Login Auth (`src/protocol/bedrock/handshake.goose`)
- **Strict Protocol Version Gating (`L127-148`)**: `handle_request_network_settings` enforces `body.len == 4 && cli_proto == BEDROCK_PROTOCOL_VERSION (2225)`, rejects duplicate calls once `compression_enabled` or `logged_in` is true, sends uncompressed `encode_disconnect_raw` on mismatch, and sends `NetworkSettings` (Flate `0x0000`, threshold `256`) before flipping `compression_enabled = true`.
- **Fail-Closed ES384 Chain Verification (`L81-125`)**: `verify_bedrock_login_auth_es384_with_root` checks non-empty root SPKI (`MOJANG_ROOT_SPKI_B64`), bounds-checks `chain_len` and `raw_token_len`, explicitly rejects `AuthenticationType == 1` (Guest auth, `L99`), supports both string-encoded and object-encoded `Certificate` payloads, verifies the chain via `auth::verify_bedrock_certificate_chain_es384`, and validates the `ClientData` JWT against the verified leaf `identityPublicKey`.
- **Disconnect flush gap (`L67-76, L138`)**: Both `disconnect_bedrock_login` and `handle_request_network_settings` immediately set `s.peers[peer_idx].active = false` right after `send_reliable(s, peer_idx, g_bhs_pkt)` without holding the slot in `pending_disconnect` for retransmission/ACK. Under UDP packet loss, rejected clients may hang until timeout rather than receiving the disconnect reason string.

### 2.2 NetherNet UDP Demux & STUN (`src/protocol/bedrock/nethernet.goose`)
- **RFC 7983 Demux**: Cleanly demuxes STUN (`0x00..0x03` with magic cookie `0x2112A442`), DTLS 1.2 (`20..63`), falling through to RakNet otherwise.
- **STUN `MESSAGE-INTEGRITY` (`L35-69`)**: Verifies 4-byte message-length alignment (`msg_len_u16 % 4 == 0`), bounds-checks every attribute + 4-byte padding, recomputes RFC 5389 HMAC-SHA1 with adjusted header length (`off - 20 + 24`), and compares in constant time (`diff = diff | (expected[i] ^ data[val_off + i])`).
- **Slot Release & Isolation (`L27-32, L75-86`)**: `nethernet_release_slot` resets both DTLS state (`dtls_reset_slot`) and `g_nn.peers[nn_slot]`. `nn_find_or_alloc_unsignaled_slot` never steals signaled slots awaiting their authenticated STUN check (`active && port == 0`).
  - *Hardening note*: Unsignaled UDP packets can still fill available inactive slots up to `NN_MAX_PEERS`; verify idle timeout eviction sweeps stale unsignaled slots promptly.

### 2.3 DTLS 1.2 (`dtls.goose`, `dtls_handshake.goose`, `dtls_dispatch.goose`)
- **Cipher & Key Derivation (`dtls.goose`)**: `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256` (`0xC02B`), P-384 (`secp384r1`), Extended Master Secret (`0x0017`, RFC 7627), TLS 1.2 PRF-SHA256, `DTLS_MAX_SEQ = 0xFFFFFFFFFFFF` overflow protection on both plain and encrypted records (`L227, L269, L414`). Lazy slot allocation (`dtls_ensure_slot`) keeps idle server memory at zero.
- **DoS Cookie Exchange (`dtls_handshake.goose:25-54, 234-246`)**: Per-process 32-byte random HMAC-SHA256 key (`g_dtls_cookie_key`) binds `client_random` + `peer_addr_tag` into a 16-byte `HelloVerifyRequest` cookie verified with constant-time `dtls_ct_eq`. Unissued or mismatched cookies are rejected.
- **Anti-Replay Window (`dtls_dispatch.goose:13-43, 330-346`)**: RFC 6347 s4.1.2.6 64-bit sliding window (`rx_replay_top`, `rx_replay_mask`). Importantly, `dtls_replay_commit` executes *only after* AEAD decryption succeeds (`L346`), preventing forged packets from advancing `rx_replay_top`.
- **Mutual DTLS Client Certificate (`dtls_handshake.goose:368`)**: Server sends `CertificateRequest` for WebRTC mutual DTLS; ensure end-to-end verification tests check strict rejection when a peer presents a client certificate whose SHA-256 fingerprint does not match its SDP `a=fingerprint`.

### 2.4 SCTP DataChannel (`sctp.goose`, 751 lines)
- **Predictable SCTP `COOKIE-ECHO` token (`sctp.goose:300-302`)**: `expected_cookie = assoc.local_tag ^ assoc.remote_tag ^ 0x4C574E4E` is a trivial 32-bit XOR rather than an HMAC-authenticated cookie. While risk is substantially mitigated because SCTP operates strictly inside an authenticated DTLS 1.2 session, replacing this with a random per-association nonce or keyed MAC is recommended defense-in-depth.
- **Bounded reassembly & congestion control**: `SCTP_A_RWND = 262144`, `SCTP_FRAG_BUF_CAP = 262144` (matching SDP `a=max-message-size:262144`).

### 2.5 ChangeDimension (`change_dimension.goose`, 259 lines)
- Reuses canonical `bedrock_packets` wire constants (`PK_CHANGE_DIMENSION`, `PK_SERVERBOUND_LOADING_SCREEN`, `PLAYER_ACTION_CHANGE_DIMENSION_ACK`), validates coordinate finiteness (`cd_f32_is_finite`), and models the Bedrock loading-screen state machine cleanly.

## 3. Prioritized Follow-Up Recommendations

1. **P1 — Retain rejected Bedrock peers briefly (`pending_disconnect`)**: In `handshake.goose:75, 138`, queue a short disconnect flush window instead of setting `active = false` immediately so reliable disconnect reason strings survive UDP loss.
2. **P2 — Strengthen SCTP state cookie (`sctp.goose:300-302`)**: Replace `local_tag ^ remote_tag ^ 0x4C574E4E` with a random 32/64-bit token generated on `INIT-ACK`.
3. **P2 — Verify SDP `a=fingerprint` enforcement & unsignaled STUN eviction tests**: Add negative tests confirming mismatched DTLS client certificates are rejected and unsignaled peer slots expire under flood.

## 4. Verification Status

- `goose build` / `goose run` skipped per rules. Recommended suites: `tests/test_area02_bedrock_protocol.goose`, `tests/test_bedrock_dimension.goose`, and `nethernet_smoke` / `bedrock_version` E2E checks.
