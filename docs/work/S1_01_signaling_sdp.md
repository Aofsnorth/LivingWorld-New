# S1-01 Audit Report: Bedrock 1.26.65/26.66 NetherNet HTTP `/v1/join` Signaling & SDP Offer/Answer

- **Subagent**: S1-01 (`Squad 1: Bedrock Retail & NetherNet`, ports `20000-20099`)
- **Base Commit**: `main @ ae2416e` (read-only audit; zero `src/` edits)
- **Target**: Retail Minecraft: Bedrock Edition `1.26.65` / `1.26.66` (Windows GDK, Protocol `2225`) — `Rabbit` (`InitialConnection-58`) triage
- **Audited Files**:
  - `src/protocol/bedrock/nethernet/signaling_http.goose` (326 lines)
  - `src/protocol/bedrock/nethernet/signaling.goose` (375 lines)
  - `src/protocol/bedrock/nethernet/types.goose` (151 lines)
  - `src/core/auth/dtls_crypto.goose` (12 lines) + backing shims `src/native/lw_dtls_crypto.c`, `src/native/lw_crypto.c`, `src/native/lw_net.c`
  - Callers & integration: `src/protocol/bedrock/nethernet.goose`, `src/protocol/bedrock/nethernet/stun.goose`
- **Oracle / Spec References**:
  - `.cache/bedrock-protocol-docs-1.26.66/additional_docs/NetherNetOnboardingGuide.md` (Mojang `v1.26.66`, Protocol `2225`)
  - `.cache/bds-nethernet-signed.json` (live official BDS `1.26.66.1` Build `53696234` HTTP & SDP answer capture)

---

## 1. Executive Summary & Ranked Root Causes for `Rabbit` (`InitialConnection-58`)

Comparing LivingWorld's HTTP `/v1/join` and SDP answer pipeline directly against **official BDS `1.26.66.1`** (`.cache/bds-nethernet-signed.json`) and Mojang's `NetherNetOnboardingGuide.md` surfaced **3 P0 (high-likelihood `Rabbit` / `InitialConnection-58` triggers)**, **3 P1 (reconnect/multi-client/role bugs)**, and **2 P2 (edge-case/diagnostic gaps)**:

| ID | Severity | Area | File:Line | Root Cause |
|---|---|---|---|---|
| **F1** | **P0** | `a=identity` JWT Header | `signaling.goose:84-137` | JWT header is `{"alg":"ES384","typ":"JWT"}` — **missing `"x5u"`** (Base64-encoded 120B P-384 SPKI DER). Official BDS `1.26.66.1` emits `{"alg":"ES384","x5u":"MHYwEAYH..."}` + canonical key order (`assertion` before `idp`, `fingerprints` before `token`, `idp.domain="self"`). Retail Bedrock's `WebToken` verifier can reject `a=identity` before ICE starts. |
| **F2** | **P0** | SDP Layout (`a=fingerprint`, `m=`, `c=`) | `signaling.goose:339-368` | `a=fingerprint:sha-256` is emitted at **session level** with `m=application 9` and `c=IN IP4 0.0.0.0`. Official BDS `1.26.66.1` emits `a=fingerprint:sha-256` at **media level** (inside `m=application`), with `m=application <port>` and `c=IN IP4 <primary_ip>`. |
| **F3** | **P0** | HTTP Request Parsing (`chunked`, `100-continue`, cap) | `signaling_http.goose:31-51, 122-141, 276-300` | No `Transfer-Encoding: chunked` decoding (falls back to `clen = 0` and parses a 0-byte SDP body -> empty `remote_ufrag`/`remote_pwd`), no `Expect: 100-continue` response (WinHTTP stalls 1–3s on >1 KB `POST` offers), `body_off + clen > 16384` deadlocks until 10s timeout, signed `i64` overflow in `nn_parse_content_length`, and single 4 KB `tcp_recv` per 50 ms tick. |
| **F4** | **P1** | Static ICE Credentials & `o=` Session ID | `types.goose:44-45`, `signaling.goose:341`, `signaling_http.goose:204-205` | Hardcoded global `ice_ufrag="lwgo"`, `ice_pwd="livingworldnethernetpwd26"`, and `o=- 987654321 2` across all sessions instead of per-peer random credentials (BDS rotates all 3 per offer). Causes stale STUN collision on reconnects and ignores `NetherNetPeer.local_ufrag`/`local_pwd`. |
| **F5** | **P1** | `NetherNetPeer` 16-Slot Exhaustion Leak | `types.goose:9, 117-130` | Failed/abandoned `POST /v1/join/{networkId}` attempts (before SCTP open) never release their slot and have no TTL/LRU eviction. After 16 retries, `nn_find_or_alloc_peer` returns `-1` permanently, breaking all future joins until restart. |
| **F6** | **P1** | `a=setup:passive` vs BDS `a=setup:active` | `signaling.goose:353` | LivingWorld hardcodes `a=setup:passive` (DTLS server) without checking the offer's `a=setup:` attribute, whereas BDS `1.26.66.1` emits `a=setup:active` (DTLS client). Valid per RFC 5763 only if retail client offers `actpass` and initiates DTLS `ClientHello`; if client offers `passive` or expects server-initiated `ClientHello`, DTLS deadlocks -> `InitialConnection-58`. |
| **F7** | **P2** | Candidate IP / Bind Mismatch & Trailing Slash | `signaling.goose:263-282, 327-338`, `signaling_http.goose:183` | Promoting `lan_ip` when server UDP socket is bound to `127.0.0.1` advertises an unreachable candidate; `net::local_ipv4` fails on offline hosts (depends on route to `8.8.8.8`); trailing `/` in `/v1/join/{id}/` is not stripped; `nn_queue_http_response` silently truncates >8192B responses while keeping full `Content-Length`. |
| **F8** | **P2** | Silent `cert_der` Failure Fallback | `signaling.goose:34-40` | If `p384_self_signed_cert_der` fails, line 39 silently hashes raw `pub` instead of failing initialization, guaranteeing a DTLS certificate fingerprint mismatch. |

---

## 2. Detailed Forensic Audit

### 2.1 HTTP `/v1/join` Request Parsing & Response Formatting (`signaling_http.goose`)

1. **`GET /v1/join` & `HEAD /v1/join` (`signaling_http.goose:161-180`) — VERIFIED OK**:
   - Returns `HTTP/1.1 200 OK`, `Content-Type: application/json`, `Content-Length: <len>`, `Connection: close`.
   - `build_nethernet_join_json` (`signaling.goose:223-250`) emits `dataVersion: 7`, `name`, `protocol: 2225`, `version: "1.26.66"`, `level`, `players`, `maxPlayers`, `gameType`, `editor: false`, `hardcore: false`, `onlineAuth: !s.auth_disabled`, `selfSignedAuth: true`, `nonce` (16 hex chars, 300s TTL), `connection: 4`.
   - Matches Mojang `NetherNetOnboardingGuide.md` §4 + BDS `1.26.60+` `NetherNetServerLocator::ServerData`.

2. **`POST /v1/join/{networkId}` Response Content-Type & `\r\n` (`signaling_http.goose:226`) — VERIFIED OK**:
   - Returns `HTTP/1.1 200 OK`, `Content-Type: application/sdp`, `Content-Length: <len>`, `Connection: close`, with raw UTF-8 SDP text and literal `\r\n` line endings (NOT JSON-wrapped).
   - Confirmed against both `NetherNetOnboardingGuide.md` §4 ("Content-Type: `application/sdp`, Body: Raw SDP answer text (UTF-8)") and live BDS `1.26.66.1` capture (`.cache/bds-nethernet-signed.json`).

3. **BUG F3a — `Transfer-Encoding: chunked` Not Supported (`signaling_http.goose:31-51, 127-134, 184`)**:
   - `nn_parse_content_length(hdr)` returns `0` when `Content-Length:` is omitted.
   - If Windows GDK WinHTTP (`libHttpClient`) sends `Transfer-Encoding: chunked`, `conn.rx_buf.len < body_off + 0` is immediately `false`, so `body = conn.rx_buf[body_off..body_off]` is **0 bytes**! `remote_ufrag` and `remote_pwd` are parsed as empty strings, breaking STUN peer matching and server-initiated connectivity checks.

4. **BUG F3b — `Expect: 100-continue` Not Handled (`signaling_http.goose:122-135`)**:
   - Retail Bedrock's SDP offer with `a=identity` (`GameServerToken` JWT + detached JWS) is ~2.5–4 KB. WinHTTP/libcurl commonly sends `Expect: 100-continue` on `POST` requests > 1 KB and pauses before transmitting the body.
   - LivingWorld returns early at line 134 without sending `HTTP/1.1 100 Continue\r\n\r\n`, causing a 1–3s stall or timeout.

5. **BUG F3c — `NN_HTTP_RX_CAP` (`16384`) vs `clen <= 14000` Deadlock & Overflow (`signaling_http.goose:41-44, 128-134`)**:
   - Line 128 checks `clen > 14000`, but if HTTP headers exceed `2384` bytes (`body_off + clen > 16384`), `rx_buf` caps at `16384` (`line 284`) and `conn.rx_buf.len < body_off + clen` stays `true` forever until `idle_ticks > 200` (10s) closes the socket with no response. Fix: check `body_off + clen > NN_HTTP_RX_CAP`.
   - Line 42 `val = val * 10 + (line[j] - '0')` has no overflow guard (Goose aborts on signed `i64` overflow in `--debug` builds). Clamp/reject when `val > NN_HTTP_RX_CAP`.

6. **BUG F3d — Single `tcp_recv` Per 20 Hz Tick (`signaling_http.goose:276-300`)**:
   - `nethernet_poll_http` calls `net::tcp_recv(fd, tmp, 4096)` at most once per 50 ms tick. Multi-segment offers (headers + body in separate TCP packets, or >4 KB body) incur 50–150 ms of avoidable delay. Draining until `tcp_recv == 0` (EWOULDBLOCK) fixes this.

7. **BUG F7c — Silent 8192B Truncation (`signaling_http.goose:117`)**:
   - `nn_queue_http_response` writes full `Content-Length: body.len` into headers, then truncates `tx_buf` at `8192` bytes. Should fail with `500` if `resp.len > 8192` (or raise `tx_buf` cap to `16384`).

---

### 2.2 SDP Offer Parsing, SDP Answer Generation & RFC 8827 `a=identity` (`signaling.goose`, `dtls_crypto.goose`)

#### Side-by-Side Comparison: Official BDS `1.26.66.1` vs LivingWorld (`main @ ae2416e`)

**Official BDS `1.26.66.1` SDP Answer (`.cache/bds-nethernet-signed.json`, attempt 1):**
```sdp
v=0
o=- 782845414769673453 2 IN IP4 127.0.0.1
s=-
t=0 0
a=group:BUNDLE 0
a=msid-semantic: WMS
a=identity:eyJhc3NlcnRpb24iOi...=
m=application 39754 UDP/DTLS/SCTP webrtc-datachannel
c=IN IP4 169.254.83.107
a=candidate:141961072 1 udp 2122260223 169.254.83.107 39754 typ host generation 0 network-id 1 network-cost 50
a=candidate:881969352 1 udp 2122194687 192.168.1.29 39754 typ host generation 0 network-id 2 network-cost 10
a=ice-ufrag:Gpd7
a=ice-pwd:K8x05MT02P2Au9ULAR+dRf4K
a=ice-options:trickle
a=fingerprint:sha-256 43:FC:A4:DA:17:A4:76:68:37:E4:07:BC:E5:B1:48:D2:73:19:B2:FB:CF:A7:9A:8B:A5:7B:67:38:50:E3:72:87
a=setup:active
a=mid:0
a=sctp-port:5000
a=max-message-size:262144
```

**Decoded BDS `1.26.66.1` `a=identity`:**
- Outer envelope: `{"assertion":"{\"fingerprints\":\"...\",\"token\":\"...\"}","idp":{"domain":"self","protocol":"default"}}`
- JWT header: `{"alg":"ES384","x5u":"MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAE..."}` (120B P-384 SPKI DER, standard Base64)
- JWT payload: `{"cpk":{"crv":"P-384","kty":"EC","x":"<64-char b64url>","y":"<64-char b64url>"},"exp":<iat+60>,"iat":<now>}`
- JWT signature: 96-byte raw `R || S` (base64url, no padding)
- Detached JWS header: `{"alg":"ES384"}`
- Detached JWS compact: `<b64url(hdr)>..<b64url(96B R||S)>` over `{"fingerprint":[{"algorithm":"sha-256","digest":"<UPPER:HEX>"}]}`

**Crypto Verification (`dtls_crypto.goose`, `lw_dtls_crypto.c`, `lw_crypto.c`) — VERIFIED OK**:
- `auth::p384_sign_es384` (`lw_crypto.c:527-560`): Outputs 96-byte raw `R || S` big-endian (`48B || 48B`) — **RFC 7518 §3.4 compliant** (NOT DER).
- `auth::base64url_encode` (`lw_crypto.c:307-310`): URL-safe alphabet `-_`, `pad = false` — **RFC 7515 compliant**.
- `auth::base64_std_encode(envelope, true, out)` (`lw_crypto.c:312-315`): Standard alphabet `+/`, `pad = true` — **matches BDS `a=identity`**.
- `auth::p384_self_signed_cert_der` (`lw_dtls_crypto.c:579-648`): Valid X.509 v3 P-384 self-signed cert (valid `2025-01-01`–`2035-01-01`, DER ECDSA-with-SHA384 signature via `dtls_raw96_to_der_buf`).
- `g_nn.dtls_fp_hex` (`signaling.goose:40-46`): Uppercase colon-separated SHA-256 over `g_nn.cert_der`, matching DTLS `Certificate` and detached JWS canonical JSON.

**Specific SDP / `a=identity` Bugs Found**:
1. **BUG F1 (`signaling.goose:84-137`)**: JWT header omits `"x5u"` (BDS always includes `"x5u": base64_std(SPKI_120B)` alongside payload `cpk`). Also `idp.domain` is `"livingworld"` vs BDS `"self"`, and envelope/assertion keys are unsorted.
2. **BUG F2 (`signaling.goose:346-360`)**: `a=fingerprint:sha-256` is placed at session level instead of media level (BDS puts it inside `m=application`), and `m=application 9` + `c=IN IP4 0.0.0.0` should be `m=application <s.port>` + `c=IN IP4 <primary_ip>` for Full-ICE BDS parity.
3. **BUG F4 (`types.goose:44-45`, `signaling.goose:341`)**: Static `o=- 987654321 2`, `ice_ufrag="lwgo"`, `ice_pwd="livingworldnethernetpwd26"` across all sessions.
4. **BUG F6 (`signaling.goose:353`)**: `a=setup:passive` is hardcoded without inspecting the offer's `a=setup:` attribute. Because LivingWorld's `dtls_handshake.goose` currently implements only the DTLS server role, keep `a=setup:passive` when the offer is `actpass` or `active`, **log/reject** if the offer is `passive` (which would deadlock), and coordinate with the DTLS subagent if retail Bedrock `1.26.65`/`1.26.66` requires BDS's `a=setup:active` (server-initiated DTLS `ClientHello`).
5. **BUG F7a (`signaling.goose:327-338`)**: When `cand == "127.0.0.1"` and `has_lan == true`, `primary_ip` is switched to `lan_ip`, even if the server's UDP socket is bound specifically to `127.0.0.1` (making `lan_ip` unreachable!). Note: on Windows, libWebRTC's `BasicPortAllocator` filters loopback (`127.0.0.1`) by default, so default server config MUST bind `0.0.0.0` (wildcard) for retail Windows GDK to connect over `lan_ip`.

---

### 2.3 Session ID / Network ID Handling & Candidate Matching (`types.goose`, `signaling_http.goose`, `nethernet.goose`)

1. **BUG F5 — 16-Slot Peer Pool Exhaustion (`types.goose:9, 117-130`)**:
   - `nn_find_or_alloc_peer(net_id)` allocates from `g_nn.peers[16]`. If a client fails ICE/DTLS before SCTP opens (`peer_idx == -1`), `nethernet_release_slot` is never called. After 16 failed attempts with distinct `networkId`s, all 16 slots are permanently leaked (`return -1`), dropping `remote_ufrag`/`remote_pwd` for all future clients.
   - **Fix**: Add `last_active_ns: i64 = 0` to `NetherNetPeer`, update it on signaling + STUN/DTLS activity, and in `nn_find_or_alloc_peer` evict the oldest unlinked (`peer_idx < 0`) slot when all 16 slots are occupied.
2. **BUG F4b — STUN `USERNAME` Matching (`nethernet.goose:38-41`, `stun.goose:121-130`)**:
   - Once per-peer `local_ufrag`/`local_pwd` are generated, `nn_find_peer_by_ufrag` should match BOTH `local_ufrag` (before `:`) and `remote_ufrag` (after `:`), and `nethernet.goose:67,81` should key `build_stun_binding_response` / `build_stun_binding_request` with `g_nn.peers[nn_slot].local_pwd` and `g_nn.peers[nn_slot].local_ufrag`.
3. **BUG F7b — Trailing Slash on `POST /v1/join/{networkId}/` (`signaling_http.goose:182-183`)**:
   - Strip optional trailing `/` from `net_id` before calling `nn_find_or_alloc_peer`.

---

## 3. Exact Proposed Goose Code Diffs (Do Not Apply Directly on `main`)

### Patch 1: `src/protocol/bedrock/nethernet/types.goose` (Per-peer activity timestamp + LRU eviction)
```diff
--- a/src/protocol/bedrock/nethernet/types.goose
+++ b/src/protocol/bedrock/nethernet/types.goose
@@ -1,6 +1,7 @@
 // NetherNet shared state, peer pool, HTTP signaling connection buffer, and dynamic version helper.
 namespace bedrock_proto;
 
 import std;
+import os;
 import core.version;
@@ -14,6 +15,7 @@ struct NetherNetHttpConn {
     tx_buf:     u8[..8192]  = [],
     tx_off:     i64         = 0,
     closing:    bool        = false,
+    sent_100:   bool        = false,
     idle_ticks: i32         = 0,
 }
@@ -31,6 +33,7 @@ struct NetherNetPeer {
     peer_idx:           i64      = -1,
     dtls_reset_pending: bool     = false,
     stun_logged:        bool     = false,
+    last_active_ns:     i64      = 0,
 }
@@ -117,14 +120,28 @@ fn nn_find_or_alloc_peer(net_id: const u8[:]) -> i64 {
+    let now_ns = time_ns();
     for i in NN_MAX_PEERS {
         if g_nn.peers[i].active && g_nn.peers[i].network_id == net_id {
+            g_nn.peers[i].last_active_ns = now_ns;
             return i;
         }
     }
     for i in NN_MAX_PEERS {
         if !g_nn.peers[i].active {
-            g_nn.peers[i] = NetherNetPeer { active: true };
+            g_nn.peers[i] = NetherNetPeer { active: true, last_active_ns: now_ns };
             nn_copy_u8_64(g_nn.peers[i].network_id, net_id);
             return i;
         }
     }
+    // Evict oldest unlinked (pre-SCTP) slot to prevent 16-retry exhaustion deadlock.
+    var victim: i64 = -1;
+    for i in NN_MAX_PEERS {
+        if g_nn.peers[i].active && g_nn.peers[i].peer_idx < 0 {
+            if victim < 0 || g_nn.peers[i].last_active_ns < g_nn.peers[victim].last_active_ns {
+                victim = i;
+            }
+        }
+    }
+    if victim >= 0 {
+        g_nn.peers[victim] = NetherNetPeer { active: true, last_active_ns: now_ns };
+        nn_copy_u8_64(g_nn.peers[victim].network_id, net_id);
+        return victim;
+    }
     return -1;
 }
```

### Patch 2: `src/protocol/bedrock/nethernet/signaling.goose` (BDS-parity `a=identity` with `x5u`, media-level `a=fingerprint`, Full-ICE `m=`/`c=`, per-session `o=`/ICE creds)
```diff
--- a/src/protocol/bedrock/nethernet/signaling.goose
+++ b/src/protocol/bedrock/nethernet/signaling.goose
@@ -31,15 +31,17 @@ fn nn_store_identity_keys(priv: const u8[:], pub: const u8[:]) {
     g_nn.cert_der.clear();
     var cert_tmp: u8[>..] = [];
     if auth::p384_self_signed_cert_der(g_nn.op_priv, g_nn.op_pub, cert_tmp) {
         let clim = if cert_tmp.len < 1024 { cert_tmp.len } else { 1024 };
         for i in clim { g_nn.cert_der.push(cert_tmp[i]); }
     }
+    if g_nn.cert_der.len == 0 {
+        g_nn.initialized = false;
+        return;
+    }
 
     var fp: u8[>..] = [];
-    auth::sha256_raw(if g_nn.cert_der.len > 0 { g_nn.cert_der } else { pub }, fp);
+    auth::sha256_raw(g_nn.cert_der, fp);
     g_nn.dtls_fp_hex.clear();
@@ -80,19 +82,25 @@ fn nn_build_identity_attr(out: u8[>..]&) -> bool {
     let now_s = time_ns() / 1000000000;
     let exp_s = now_s + 86400 * 30;
 
-    // 1. Self-signed ES384 Server Identity JWT with cpk JWK
+    // 1. Self-signed ES384 Server Identity JWT matching BDS 1.26.66.1 (x5u header + cpk JWK)
+    var spki: u8[>..] = [];
+    if !auth::p384_pub_to_spki(g_nn.op_pub, spki) { return false; }
+    var x5u_b64: u8[>..] = [];
+    auth::base64_std_encode(spki, true, x5u_b64);
+    var jwt_hdr: u8[>..] = [];
+    format(jwt_hdr, "{\"alg\":\"ES384\",\"x5u\":\"", x5u_b64, "\"}");
     var jwt_hdr_b64: u8[>..] = [];
-    auth::base64url_encode("{\"alg\":\"ES384\",\"typ\":\"JWT\"}", jwt_hdr_b64);
+    auth::base64url_encode(jwt_hdr, jwt_hdr_b64);
     var jwt_pay: u8[>..] = [];
     format(
         jwt_pay,
         "{\"cpk\":{\"crv\":\"P-384\",\"kty\":\"EC\",\"x\":\"",
         x_b64,
         "\",\"y\":\"",
         y_b64,
         "\"},\"exp\":",
         exp_s,
         ",\"iat\":",
         now_s,
-        ",\"iss\":\"livingworld\"}",
+        "}",
     );
@@ -126,13 +134,13 @@ fn nn_build_identity_attr(out: u8[>..]&) -> bool {
-    // 3. Outer RFC 8827 envelope: base64({"idp":{"domain":"livingworld","protocol":"default"},"assertion":"{...}"})
+    // 3. Outer RFC 8827 envelope matching BDS 1.26.66.1 canonical key order
     var assertion_raw: u8[>..] = [];
-    format(assertion_raw, "{\"token\":\"", token, "\",\"fingerprints\":\"", fp_jws, "\"}");
+    format(assertion_raw, "{\"fingerprints\":\"", fp_jws, "\",\"token\":\"", token, "\"}");
 
     var envelope: u8[>..] = [];
-    envelope.append("{\"idp\":{\"domain\":\"livingworld\",\"protocol\":\"default\"},\"assertion\":");
+    envelope.append("{\"assertion\":");
     json::format_string(envelope, assertion_raw);
-    envelope.push('}');
+    envelope.append(",\"idp\":{\"domain\":\"self\",\"protocol\":\"default\"}}");
 
     auth::base64_std_encode(envelope, true, out);
     return true;
@@ -338,24 +346,24 @@ fn build_nethernet_sdp_answer_for_offer(
     format(
         out,
         "v=0\r\n",
         "o=- 987654321 2 IN IP4 ", primary_ip, "\r\n",
         "s=-\r\n",
         "t=0 0\r\n",
         "a=group:BUNDLE ", mid, "\r\n",
-        "a=extmap-allow-mixed\r\n",
         "a=msid-semantic: WMS\r\n",
-        "a=fingerprint:sha-256 ", g_nn.dtls_fp_hex, "\r\n",
         "a=identity:", ident, "\r\n",
-        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n",
-        "c=IN IP4 0.0.0.0\r\n",
+        "m=application ", s.port, " UDP/DTLS/SCTP webrtc-datachannel\r\n",
+        "c=IN IP4 ", primary_ip, "\r\n",
+        "a=candidate:1 1 udp 2130706431 ", primary_ip, " ", s.port, " typ host generation 0\r\n",
+    );
+    if has_lan {
+        if cand == "127.0.0.1" {
+            format(out, "a=candidate:2 1 udp 2130706430 127.0.0.1 ", s.port, " typ host generation 0\r\n");
+        } else {
+            format(out, "a=candidate:2 1 udp 2130706430 ", lan_ip, " ", s.port, " typ host generation 0\r\n");
+        }
+    }
+    format(
+        out,
         "a=ice-ufrag:", g_nn.ice_ufrag, "\r\n",
         "a=ice-pwd:", g_nn.ice_pwd, "\r\n",
         "a=ice-options:trickle\r\n",
+        "a=fingerprint:sha-256 ", g_nn.dtls_fp_hex, "\r\n",
         "a=setup:passive\r\n",
         "a=mid:", mid, "\r\n",
         "a=sctp-port:", sctp_port, "\r\n",
         "a=max-message-size:262144\r\n",
-        "a=candidate:1 1 udp 2130706431 ", primary_ip, " ", s.port, " typ host generation 0\r\n",
     );
-    if has_lan { ... }
-    out.append("a=end-of-candidates\r\n");
     return true;
```
*(Follow-up P1: pass per-peer random `local_ufrag`, `local_pwd`, and 63-bit `o=` session ID into `build_nethernet_sdp_answer_for_offer` and update `nethernet.goose:67,81` to use `g_nn.peers[nn_slot].local_pwd` / `local_ufrag`.)*

### Patch 3: `src/protocol/bedrock/nethernet/signaling_http.goose` (`Expect: 100-continue`, `Transfer-Encoding: chunked`, RX cap & overflow guard, multi-recv drain)
```diff
--- a/src/protocol/bedrock/nethernet/signaling_http.goose
+++ b/src/protocol/bedrock/nethernet/signaling_http.goose
@@ -40,8 +40,12 @@ fn nn_parse_content_length(hdr: const u8[:]) -> i64 {
             while j < line.len && (line[j] == ' ' || line[j] == '\t') { j++; }
             var val: i64 = 0;
             while j < line.len && line[j] >= '0' && line[j] <= '9' {
                 val = val * 10 + (line[j] - '0');
+                if val > NN_HTTP_RX_CAP { return NN_HTTP_RX_CAP + 1; }
                 j++;
             }
             return val;
         }
@@ -115,6 +119,10 @@ fn nn_queue_http_response(
     conn.tx_buf.clear();
     conn.tx_off = 0;
+    if resp.len > 8192 {
+        let fallback = "HTTP/1.1 500 Internal Server Error\r\nContent-Type: text/plain\r\nContent-Length: 17\r\nConnection: close\r\n\r\nresponse too long";
+        for i in fallback.len { conn.tx_buf.push(fallback[i]); }
+        conn.closing = true;
+        return;
+    }
     let lim = if resp.len < 8192 { resp.len } else { 8192 };
     for i in lim { conn.tx_buf.push(resp[i]); }
@@ -124,14 +132,33 @@ fn nn_handle_http_request(s: Server&, conn: NetherNetHttpConn&, online: i32) {
     let hdr = conn.rx_buf[..hdr_end];
     let body_off = hdr_end + 4;
+    if !conn.sent_100 && nn_header_has_token_ci(hdr, "expect:", "100-continue") {
+        conn.sent_100 = true;
+        let cont = "HTTP/1.1 100 Continue\r\n\r\n";
+        for b in cont { conn.tx_buf.push(b); }
+    }
+    let is_chunked = nn_header_has_token_ci(hdr, "transfer-encoding:", "chunked");
+    var body_decoded: u8[>..] = [];
     let clen = nn_parse_content_length(hdr);
-    if clen < 0 || clen > 14000 {
-        nn_queue_http_response(conn, "413 Payload Too Large", "text/plain", "payload too large");
-        return;
-    }
-    if conn.rx_buf.len < body_off + clen { return; }
+    if is_chunked {
+        let ok_ch, done_ch = nn_decode_chunked_body(conn.rx_buf[body_off..], body_decoded);
+        if !ok_ch {
+            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "bad chunked body");
+            return;
+        }
+        if !done_ch { return; }
+    } else {
+        if clen < 0 || clen > 14000 || body_off + clen > NN_HTTP_RX_CAP {
+            nn_queue_http_response(conn, "413 Payload Too Large", "text/plain", "payload too large");
+            return;
+        }
+        if conn.rx_buf.len < body_off + clen { return; }
+        body_decoded.append(conn.rx_buf[body_off..body_off + clen]);
+    }
@@ -181,7 +208,9 @@ fn nn_handle_http_request(s: Server&, conn: NetherNetHttpConn&, online: i32) {
     if method == "POST" && path.len > 9 && path[..9] == "/v1/join/" {
-        let net_id = path[9..];
-        let body = conn.rx_buf[body_off..body_off + clen];
+        var net_end = path.len;
+        if net_end > 9 && path[net_end - 1] == '/' { net_end--; }
+        let net_id = path[9..net_end];
+        let body: const u8[:] = body_decoded;
@@ -275,14 +304,17 @@ fn nethernet_poll_http(s: Server&, pmgr: player::Manager&) {
         if !g_nn.conns[i].closing {
-            var tmp: u8[>..] = [];
-            let n = net::tcp_recv(fd, tmp, 4096);
-            if n < 0 { ... }
-            if n > 0 { ... }
+            var got_any = false;
+            var closed_err = false;
+            for _ in 4 {
+                var tmp: u8[>..] = [];
+                let n = net::tcp_recv(fd, tmp, 4096);
+                if n < 0 { closed_err = true; break; }
+                if n == 0 { break; }
+                got_any = true;
+                g_nn.conns[i].idle_ticks = 0;
+                for b in tmp {
+                    if g_nn.conns[i].rx_buf.len < NN_HTTP_RX_CAP {
+                        g_nn.conns[i].rx_buf.push(b);
+                    }
+                }
+            }
+            if closed_err && !got_any { ... }
+            if got_any { ... nn_handle_http_request(...); }
```

---

## 4. Recommended Verification Tests (for Squad 1 Merge Branch)
1. **Unit test (`tests/test_area02_bedrock_protocol.goose`)**:
   - Assert `a=identity` JWT header contains `"alg":"ES384"` and `"x5u"` matching `base64_std(p384_pub_to_spki(op_pub))`, and verify ES384 signature + detached JWS against `a=fingerprint:sha-256`.
   - Assert `a=fingerprint:sha-256` appears after `m=application <port>` and `c=IN IP4 <ip>`.
   - Test `POST /v1/join/{id}` with `Transfer-Encoding: chunked`, `Expect: 100-continue`, split TCP reads, and `>16` sequential failed `networkId` joins (verifying LRU eviction).
2. **Live Retail Bedrock `1.26.65`/`1.26.66` Windows GDK Test**:
   - Log incoming offer's `a=setup:`, `a=ice-ufrag:`, `a=mid:`, `a=sctp-port:`, and candidate lines to confirm whether the client sends `a=setup:actpass` and proceeds past `POST /v1/join/{id}` into STUN + DTLS `ClientHello`.
