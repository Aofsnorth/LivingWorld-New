# Squad 1: Bedrock Retail & NetherNet (`wp/s1-bedrock-retail`)

- **Base Commit**: `main @ ae2416e`
- **Targets**: Java `26.3` (`777`) & Bedrock `26.66` (`1.26.66`, protocol `2225`, `Mojang/bedrock-protocol-docs v1.26.66`).
- **Port Slice**: `20000–20999`.

## 1. Retail Bedrock `Rabbit` (`InitialConnection-58`) Triage & Fixes

1. **HTTP Signaling & SDP ES384 JWT (`S1_01_signaling_sdp.md`)**:
   - Added `x5u` (`base64_std(120B P-384 SPKI DER)`) to the ES384 `a=identity` JWT header via `auth::p384_pub_to_spki` + `auth::base64_std_encode` while preserving `typ: "JWT"` and `cpk` JWK.
   - Moved `a=fingerprint:sha-256` to media-level under `m=application <port>` with `c=IN IP4 <primary_ip>` (matching live BDS `1.26.66.1`).
   - Added `Expect: 100-continue` immediate reply, `Transfer-Encoding: chunked` request body decoding, `body_off + clen > NN_HTTP_RX_CAP` / `Content-Length` overflow guards, trailing `/` strip on `/v1/join/{id}/`, multi-read `tcp_recv` drain loop, and LRU eviction of unlinked (`peer_idx < 0`) `NetherNetPeer` slots.
   - Guarded `g_nn.cert_der.len == 0` in `nn_store_identity_keys`.

2. **STUN & ICE (`S1_02_stun_ice.md`)**:
   - Fixed P0 multi-interface Windows GDK slot-clobbering: added `nominated` + 4-slot `seen_hosts`/`seen_ports` tracking in `NetherNetPeer`, so non-nominated STUN probes cannot overwrite a nominated candidate and DTLS `ClientHello` resolves via `nn_find_peer_by_seen_addr` instead of allocating an orphan slot.
   - Added IPv6 `XOR-MAPPED-ADDRESS` (`family=0x02`) support in `build_stun_binding_response`, `0x0101` Binding Success Response handling (`ice_srv_check_acked` + `last_recv_ns`), `ICE-CONTROLLING`/`ICE-CONTROLLED` + `msg_len % 4 == 0` parsing, and IPv4 octet overflow guard.

3. **DTLS 1.2 Handshake, Flights & Retransmit (`S1_03_dtls12.md`)**:
   - Added inbound DTLS handshake fragmentation reassembly (`reasm_*`, 4096B cap) in `DtlsSession` / `dtls_handle_datagram`.
   - Added `flight4_hs` caching + `dtls_same_client_random` guard so retransmitted `ClientHello(cookie)` re-emits Flight 4 with fresh `tx_seq` instead of regenerating `server_random`/`ecdhe_priv`, while fresh `client_random` still starts a new handshake (preserving reused-socket tests).
   - Added `CertificateRequest` (type 13) in Flight 4 for WebRTC mutual DTLS, `rx_msg_seq_mask` deduplication for Flight 5 (`Certificate`/`ClientKeyExchange`/`CertificateVerify`), fresh-`tx_seq` Flight 6 re-emission (`server_fin_vd`/`epoch0_tx_seq`), `signature_algorithms` (`0x000D`) parsing, and raised `DTLS_TRANSCRIPT_CAP` to `12288`.

4. **SCTP/DCEP & Handshake/StartGame Audit**:
   - Audited `sctp.goose`, `sctp_chunks.goose`, `handshake.goose`, `poll.goose`, and `session.goose`: RFC 4960 CRC-32C, `INIT`/`INIT-ACK` (`Forward-TSN-Supported 0xC000`), `COOKIE-ECHO`/`COOKIE-ACK`, DCEP `ReliableDataChannel`/`UnreliableDataChannel`, Mojang §6.1 1-byte countdown fragmentation, NetherNet `0xFE` stripping (`dtls_send_nethernet_reliable`), strict protocol `2225` admission, Cereal `ResourcePackClientResponse`, and `StartGame` `0x0B` all verified.

## 2. Official BDS `1.26.66.1` NetherNet Login Audit

- Audited `docs/BEDROCK_LOGIN_EVIDENCE.md`, `tools/difftest/bedrock_nethernet_probe.py`, `tools/difftest/bedrock_nethernet_game.py`, and `docs/BLOCKERS.md`.
- Documented exact BDS `1.26.66.1` `Login` (`packetId: 1`) schema constraints (`BEInt32(2225)` + `VarUInt32` `ConnectionRequest` + inner `LE u32` `auth_json` + `LE u32` `client_data_jwt`, service-issued `GameServerToken` requirement, 6 saved `readNoHeader failed! packetId: 1` rejections) strictly in `docs/BLOCKERS.md`, with explicit confirmation that RakNet v11 is not BDS parity.
