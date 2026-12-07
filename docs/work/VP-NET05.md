# VP-NET05 — NetherNet SCTP & DTLS 1.2 Vanilla Parity Audit

- **Work Package:** `VP-NET05` (Agent `NET05`, lane `sub_42`)
- **Date:** 2026-12-06
- **Target:** Minecraft Bedrock 26.66 (Protocol 2225) BDS NetherNet (WebRTC DataChannel over DTLS 1.2 + SCTP)
- **Owned Paths:**
  - `src/protocol/bedrock/nethernet/sctp.goose` *(modified, 797 lines)*
  - `src/protocol/bedrock/nethernet/sctp_cc.goose` *(modified, 331 lines)*
  - `src/protocol/bedrock/nethernet/sctp_chunks.goose` *(audited clean, 233 lines)*
  - `src/protocol/bedrock/nethernet/sctp_sack.goose` *(modified, 376 lines)*
  - `src/protocol/bedrock/nethernet/dtls.goose` *(audited clean, 499 lines)*
  - `src/protocol/bedrock/nethernet/dtls_dispatch.goose` *(modified, 428 lines)*
  - `src/protocol/bedrock/nethernet/dtls_handshake.goose` *(modified, 476 lines)*
  - `docs/work/VP-NET05.md` *(created)*
- **Diff Summary:** 5 `.goose` files changed (`+249 / -103`), balanced delimiters verified via `awk` (`{}:0 ():0 []:0` on all 7 files).
- **Build / Test Status:** **Pending verification wave** (`goose build`, `goose run`, and `server.jar` intentionally not run per mission rules).

---

## 1. Fixes Applied

### 1.1 `src/protocol/bedrock/nethernet/sctp.goose` (RFC 4960 / 9260, RFC 3758)
1. **Multi-chunk SCTP user-message framing (`sctp.goose:40, 174-224, 304, 342, 356, 375, 393`):** Added `sctp_in_msg: bool = false` to `SctpAssoc` to track open fragmented messages (`B=1, E=0`). Rejects orphan `B=0` continuations after `E=1`, resets stale reassembly if a new `B=1` arrives while `sctp_in_msg` is set, and resets `sctp_in_msg = false` across `INIT`, `SHUTDOWN`, `SHUTDOWN_ACK`, `ABORT`, `FORWARD_TSN`, error, and completion paths.
2. **Dual-channel stream 0 disambiguation (`sctp.goose:152-154`):** Fixed `sctp_handle_binary_payload` when `UnreliableDataChannel` opens on stream `0` before `ReliableDataChannel` opens (`stream_id == unreliable_stream && (stream_id != reliable_stream || (unreliable_open && !reliable_open))`).
3. **`SHUTDOWN_COMPLETE` T-bit vtag rule (`sctp.goose:257`):** Applied RFC 4960 §8.5.1 C T-bit (`flags & 0x01`) verification tag handling to `SCTP_CHUNK_SHUTDOWN_COMPLETE` (type 14) alongside `SCTP_CHUNK_ABORT`.
4. **`INIT` stream count & SACK anchor reset (`sctp.goose:284-304`):** Validated `OS != 0 && MIS != 0` (RFC 4960/9260 §3.3.2) and reset `has_cum_acked = false; cum_tsn_acked = 0` on fresh `INIT`.
5. **CLOSED-state reply guard (`sctp.goose:332, 337, 351`):** Guarded `HEARTBEAT`, `SHUTDOWN`, and `SHUTDOWN_ACK` with `local_tag == 0 || remote_tag == 0` so replies are never emitted with `vtag == 0`.
6. **`FORWARD_TSN` validation (`sctp.goose:383-398`):** Per RFC 3758 §3.2, required `assoc.established`, `chunk_len >= 8`, and `(chunk_len - 8) % 4 == 0`; resets reliable reassembly state if any skipped `(stream, ssn)` entry matches `assoc.reliable_stream` while `frag_active`.
7. **Unknown chunk upper-2-bit rule (`sctp.goose:430-440`):** Per RFC 4960/9260 §3.2, explicitly recognizes known no-op control chunks (`INIT_ACK`, `HEARTBEAT_ACK`, `ERROR`, `COOKIE_ACK`, `SHUTDOWN_COMPLETE`, ECNE `12`, CWR `13`), stops processing (`break`) on unknown chunks with `(chunk_type & 0x80) == 0` (bits `00`/`01`), and skips `10`/`11` (e.g., `RECONFIG=130`, `PAD=132`).
8. **Unbounded SACK gap-block scan (`sctp.goose:559-580`):** Replaced the `steps < 128` TSN loop with an `O(SCTP_RETX_SLOTS)` ring scan using `sctp_tsn_in_range(ring.entries[i].tsn, gap_start, gap_end)` so gap blocks spanning `>128` TSNs never truncate.
9. **Gap-ACK RTT → RTO sync (`sctp.goose:588`):** Synced `assoc.rto_ns = assoc.cc.rto_ms * SCTP_NS_PER_MS` on `cum_advanced || has_rtt` so unambiguous gap-ACK RTT samples immediately update `assoc.rto_ns`.
10. **Unordered DATA SSN (`sctp.goose:715-723, 771-779`):** Per RFC 4960/9260 §6.6, unordered (`U=1`, `reliable == false`) DATA chunks in both `sctp_build_data_packet` and `sctp_build_app_packet` now carry `ssn = 0` without incrementing `assoc.unreliable_ssn`.

### 1.2 `src/protocol/bedrock/nethernet/sctp_sack.goose` (RFC 4960 / 9260 §3.3.4)
1. **Minimum gap start distance (`sctp_sack.goose:274`):** Tightened `sctp_sack_get_gap_block` from `start_dist == 0` to `start_dist < 2` (offset `1` would be contiguous with `cum_tsn_ack`).
2. **Strict SACK gap decoder (`sctp_sack.goose:346-354`):** Enforced `s_off >= 2`, `e_off >= s_off`, and strictly ascending non-overlapping blocks (`i > 0 && s_off <= prev_end` rejected).

### 1.3 `src/protocol/bedrock/nethernet/sctp_cc.goose` (RFC 4960 / 9260 §7)
1. **Preserve peer `a_rwnd` (`sctp_cc.goose:91-97`):** `sctp_cc_init` now stores the actual positive `peer_rwnd` (without inflating small `1500..4799` values up to `4 * MTU`), while retaining `cc.ssthresh = max(actual_rwnd, 4 * m)` per RFC 4960 §7.2.1.
2. **Fast Recovery exit `cwnd` guard (`sctp_cc.goose:258-263`):** Captured `was_in_fast_recovery` before clearing `cc.in_fast_recovery` so the recovery-exiting SACK does not also grow `cwnd` (RFC 4960/9260 §7.2.4).
3. **Overflow-safe RTO doubling (`sctp_cc.goose:324`):** Replaced `cc.rto_ms >= cc.rto_max_ms / 2` with `cc.rto_ms >= cc.rto_max_ms - cc.rto_ms` (exact for odd `rto_max_ms`).

### 1.4 `src/protocol/bedrock/nethernet/dtls_dispatch.goose` (RFC 6347 / RFC 5246)
1. **CCS sequence guard & encrypt rollback (`dtls_dispatch.goose:134-140, 166-169`):** Checked `sess.tx_seq >= DTLS_MAX_SEQ` before emitting CCS in `dtls_handle_client_finished`, and rolled back `epoch`, `tx_seq`, `msg_seq_tx`, and `server_fin_vd_set` if `dtls_encrypt_record` fails.
2. **Flight 5 ordering & exact TLV bounds (`dtls_dispatch.goose:200-225`):** Rejected `Certificate` after `sess.keys_derived` and `CertificateVerify` before `sess.keys_derived`. Verified `Certificate` `3 + list_len == hbody.len` with every `ASN.1Cert` length `>= 1` fitting cleanly inside `list_len` (empty `list_len == 0` still accepted per RFC 5246 §7.4.6), and `CertificateVerify` `sig_len > 0 && 4 + sig_len == hbody.len`.
3. **Epoch-0 plaintext record cap (`dtls_dispatch.goose:268`):** Rejected epoch-0 `DTLSPlaintext` records with `rec_len > 16384` (RFC 6347 §4.1).
4. **Exact Alert length & datagram stop (`dtls_dispatch.goose:281-289, 398-406`):** Enforced `len == 2` on epoch-0 and epoch-1 `DTLS_CT_ALERT` (RFC 5246 §7.2) and added `break` after `sess.close_requested = true` so trailing coalesced `APP_DATA` records in the same datagram are ignored after `close_notify`/fatal alert.
5. **Fragmented handshake reassembly hardening (`dtls_dispatch.goose:318-329, 345-350`):** Restricted non-`ClientHello` reassembly to `CERTIFICATE`, `CLIENT_KEY_EXCHANGE`, and `CERTIFICATE_VERIFY` (blocks unknown `msg_type` resets), skipped already-seen Flight 5 `msg_seq` via `rx_msg_seq_mask`, and accepted partially overlapping forward-progress fragments (`frag_off <= reasm_got && frag_off + frag_len > reasm_got`) per RFC 6347 §4.2.3.
6. **Epoch-1 version & content-type filtering (`dtls_dispatch.goose:368-373`):** Rejected `ver_min != DTLS_VER_MINOR` on epoch-1 records (no DTLS 1.0 record version after DTLS 1.2 negotiation) and skipped unsupported content types before calling `dtls_decrypt_record`.

### 1.5 `src/protocol/bedrock/nethernet/dtls_handshake.goose` (RFC 6347 / 5246 / 7627 / 5746 / 4492)
1. **Stateless cookie verification (`dtls_handshake.goose:57-73, 278-286`):** Added `dtls_verify_cookie` computing HMAC-SHA256 over `crand [|| 0xFF || peer_addr_tag]` with constant-time `dtls_ct_eq`. On mismatch (e.g., restarted client with a new `client_random`), recomputes a fresh cookie for `crand` and re-emits `HelloVerifyRequest`.
2. **`msg_seq_tx` preservation across delayed `ClientHello #1` (`dtls_handshake.goose:90-93`):** Preserved `sess.msg_seq_tx` when `> 1` in `dtls_send_hello_verify_request` so a delayed duplicate `ClientHello #1` arriving during `HELLO_SENT` cannot clobber `msg_seq_tx` back to `1` and corrupt Server `Finished` `message_seq`.
3. **`session_id` upper bound (`dtls_handshake.goose:132`):** Enforced `sid_len <= 32` per RFC 5246 §7.4.1.2.
4. **Strict `ClientHello` extension bounds (`dtls_handshake.goose:171-235, 288`):** Required `exts_end == body.len` (no trailing/truncated bytes), exact extension TLV framing, empty `extended_master_secret` (`elen == 0`, RFC 7627 §5.1), `renegotiation_info == [0x00]` (RFC 5746 §3.6), exact-length `ec_point_formats` containing uncompressed format `0` (RFC 4492 §5.1.2), and even/exact `supported_groups` and `signature_algorithms` lists. Rejects clients advertising `ec_point_formats` without `0` via fatal `handshake_failure` alert.
5. **Partial Flight 4 cleanup on failure (`dtls_handshake.goose:397-404, 430-431`):** Cleared `reply_out` and `sess.flight4_hs` on P-384 signing failure or `transcript_overflow` after `ServerHelloDone`.
6. **`ClientKeyExchange` transcript-poisoning fix & key zeroization (`dtls_handshake.goose:437-474`):** Rejected duplicate CKE once `sess.keys_derived` is true, executed `auth::p384_shared_secret` *before* `dtls_append_transcript` so invalid/off-curve points cannot corrupt the handshake transcript hash, zeroed `_dtlshs_pms_buf` on transcript overflow, and zeroed `sess.ecdhe_priv` immediately after deriving session keys.

---

## 2. Audited Clean (No Edits Required)

- **`src/protocol/bedrock/nethernet/sctp_chunks.goose` (233 lines):** CRC-32C polynomial `0x82F63B78`, LE placement at bytes `8..11` with zeroed checksum field, RFC 1982 exact half-space `sctp_tsn_after`, chunk type/flag constants, WebRTC PPIDs (`50/51/53/56/57`), DCEP `ACK=0x02`/`OPEN=0x03`, and `> 65535` length guards across all encoders.
- **`src/protocol/bedrock/nethernet/dtls.goose` (499 lines):** RFC 5288 AES-128-GCM 4-byte implicit IV + 8-byte explicit nonce (`frag[0..8]` read directly on decrypt), 13-byte AAD (`epoch||seq||ct||ver||plain_len`), `DTLS_MAX_SEQ = 0xFFFFFFFFFFFF` guard, 64-bit sliding anti-replay window, RFC 5246 §6.3 + RFC 7627 EMS PRF key derivation (`48B` MS, `40B` key block), `DTLS_SCTP_SEG_MAX = 1100` (padded SCTP packet `1132 <= SCTP_RETX_PKT_CAP 1280`), 256-segment cap, and `0xFE` RakNet prefix strip.

---

## 3. Documented Test-Pinned Deviations & Non-Owned Gaps

The following behaviors were intentionally kept to avoid breaking pinned unit tests or crossing module ownership:

1. **Legacy 4-byte `COOKIE_ECHO` (`sctp.goose`):** Accepted without cookie parameter; pinned by `tests/test_sctp_retx.goose:327-329`.
2. **Legacy 4-byte `SHUTDOWN` (`sctp.goose`):** Accepted without 4-byte Cumulative TSN Ack field (RFC 4960 §3.3.8); pinned by `tests/test_sctp_retx.goose:367`.
3. **Fast-retransmit missing reports (`sctp.goose`):** Increments missing counts on every gap-bearing SACK below `highest_gap_tsn` rather than strictly HTNA newly-acked TSN (RFC 4960 §7.2.4); pinned by `tests/test_sctp_retx.goose:135-139, 255-257, 428-431` (identical SACK replayed 3× expects `fast_ready == 1`).
4. **RTO tuning split (`sctp_chunks.goose:20-22` vs `sctp_cc.goose:16-22`):** Low-latency game defaults (`250ms` init, `3000ms` max, `SCTP_MAX_RETRIES=12`) vs RFC defaults (`1000ms`/`60000ms`, `SCTP_CC_MAX_RETRANS=10`); both pinned by `test_sctp_retx.goose` and `test_sctp_cc.goose`.
5. **Single-step `sctp_cc_on_idle` (`sctp_cc.goose:181-194`):** One halving per call rather than multi-RTO loop; pinned by `tests/test_sctp_cc.goose:255-263`.
6. **Synthetic cached `server_fin_flight` fallback (`dtls_dispatch.goose`):** Pinned by `tests/test_area02_bedrock_protocol.goose:1254-1262`.
7. **`HelloVerifyRequest` version (`dtls_handshake.goose`):** Emits `{0xFE, 0xFD}` (DTLS 1.2) rather than RFC 6347 §4.2.1 SHOULD `{0xFE, 0xFF}` (DTLS 1.0); accepted by modern DTLS 1.2 clients. Also accepts `ClientHello.client_version == {0xFE, 0xFF}` and negotiates DTLS 1.2.
8. **Mutual DTLS certificate/signature check (`dtls_dispatch.goose`):** Peer `Certificate` SHA-256 fingerprint vs remote SDP `a=fingerprint` and `CertificateVerify` signature verification are not wired (`signaling.goose`/`nethernet.goose` outside `VP-NET05` ownership; `tests/test_area02_bedrock_protocol.goose:423` omits client `Certificate`).
9. **Outbound pacing & retx capacity (`dtls.goose:366-429`):** `dtls_send_nethernet_reliable` lacks an outbound queue so cannot gate on `sctp_can_send_data` without dropping batches; `SCTP_RETX_SLOTS=128` wraps on single messages exceeding `128 × 1100B` (~140.8 KB) though `total_segs <= 256` is permitted.
10. **Unrecorded DCEP `ACK` (`sctp.goose`):** `sctp_handle_dcep` appends `DATA_CHANNEL_ACK` without recording in `SctpRetxRing` (signature does not take ring; callers outside ownership).
11. **Inbound OOO & coalesced record buffering (`sctp.goose`, `dtls_dispatch.goose`):** Out-of-order reliable `DATA` delivers directly without a TSN reorder buffer; trailing coalesced `BINARY` chunks and epoch-1 `APP_DATA` records defer un-ACKed for sender retransmission.
12. **SACK reneging (`sctp.goose`):** `sctp_process_sack` does not un-ack previously gap-ACKed TSNs on peer reneging (RFC 4960 §6.2.1 D).

---

## 4. Verification Needs

Run the following existing suites in the verification wave (plus new regression vectors):

- **Existing suites:**
  - `tests/test_sctp_cc.goose` (confirm `peer_rwnd` preservation, Fast Recovery exit `cwnd`, RTO doubling)
  - `tests/test_sctp_sack.goose` (confirm `s_off >= 2`, strictly ascending non-overlapping gap blocks)
  - `tests/test_sctp_retx.goose` (confirm TSN wraparound, gap spans `>128`, pinned legacy `COOKIE_ECHO`/`SHUTDOWN`/3× SACK rules)
  - `tests/test_area02_bedrock_protocol.goose` (confirm DTLS 1.2 handshake, extensions, cookie flow, cached `server_fin_flight`)
  - `tests/test_vanilla_parity.goose` (wave 104g DTLS `Finished` & SCTP parity tests)
- **Suggested regression cases:**
  - Delayed duplicate `ClientHello #1` arriving during `HELLO_SENT` preserves `msg_seq_tx` for Server `Finished`.
  - `ClientHello` with mismatched cookie / fresh `crand` receives a freshly computed cookie for the new `crand`; `ec_point_formats` lacking `0` triggers fatal `handshake_failure`.
  - Invalid/off-curve P-384 `ClientKeyExchange` leaves `handshake_transcript` unpoisoned so a valid retry succeeds.
  - Partially overlapping epoch-0 DTLS handshake fragments reassemble cleanly; coalesced `APP_DATA` trailing a `close_notify` alert is ignored.
  - SCTP `B=0` orphan continuation after `E=1` rejected; unordered `DATA` emits `ssn == 0`; `FORWARD_TSN` resets active reliable reassembly on skipped reliable stream; unknown chunk with bit `0x80 == 0` halts packet chunk parsing.
