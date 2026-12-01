# S1-02 Audit Report: NetherNet STUN / ICE Layer & UDP Demux (`Rabbit / InitialConnection-58`)

- **Subagent**: S1-02 (`STUN & ICE`, Squad 1: Bedrock Retail & NetherNet)
- **Base Commit**: `ae2416e` (`main`)
- **Audited Files**:
  - `src/protocol/bedrock/nethernet/stun.goose` (lines 1–355)
  - `src/protocol/bedrock/nethernet.goose` (lines 1–225: STUN/ICE & UDP demux)
  - `src/protocol/bedrock/nethernet/types.goose` (lines 1–151)
  - Cross-referenced: `src/protocol/bedrock/nethernet/signaling.goose`, `src/protocol/bedrock/nethernet/signaling_http.goose`, `src/protocol/bedrock/poll.goose`, `src/native/lw_net.c`
- **Target**: Retail Bedrock `1.26.65` / `1.26.66` Windows GDK (`Protocol 2225`) connecting over NetherNet.

---

## Executive Summary

The core RFC 5389 wire math for **outgoing IPv4 STUN** (`0x0101` Binding Success Response and `0x0001` Binding Request — magic cookie `0x2112A442`, transaction ID echo, 4-byte attribute padding, `XOR-MAPPED-ADDRESS` IPv4 XOR, `MESSAGE-INTEGRITY` HMAC-SHA1 length adjustment, and `FINGERPRINT` IEEE CRC-32 XOR `0x5354554E`) is **correct for single-interface IPv4**.

However, **two P0/P1 bugs and five P2 protocol gaps** in the STUN/ICE state machine and UDP demux directly explain real-world **Windows GDK `Rabbit` (`InitialConnection-58`)** connection failures:

| ID | Severity | File:Line | Summary |
|---|---|---|---|
| **F1** | **P0 (Root Cause)** | `nethernet.goose:50-68, 118-125`; `types.goose:20-35, 129-149` | **Multi-interface / multi-candidate peer slot split & DTLS hijack**: Non-nominated STUN checks clobber `host:port` while `dtls_in_init` is true; DTLS `ClientHello` from the nominated candidate allocates an orphan slot; subsequent STUN consent check from the same candidate rebinds Slot 0 to the same `host:port`, causing `nn_find_peer_by_addr` to route mid-handshake DTLS records to the dead Slot 0 (`DTLS_STATE_INIT`). |
| **F2** | **P1** | `stun.goose:247-269`; `lw_net.c:300-445` | **IPv6 `XOR-MAPPED-ADDRESS` silent corruption**: Dual-stack UDP socket accepts IPv6 peers (`::1`, `fe80::...`), but `build_stun_binding_response` discards `nn_parse_ipv4_octets == false` and encodes IPv4 `0.0.0.0:<port>` (`family=0x01`) instead of IPv6 (`family=0x02`, 16-byte XOR with `magic_cookie \|\| tx_id`). |
| **F3** | **P1** | `stun.goose:127-169, 331-334`; `nethernet.goose:39, 76-95` | **Missing `ICE-CONTROLLING`/`ICE-CONTROLLED` parsing, static tie-breaker, no `0x0111` Error Response (`487 Role Conflict`), and dropped `0x0101`/`0x0111` responses**: Server hardcodes `ICE-CONTROLLED` (`0x8029`) with static tie-breaker `0x4C574E4E26660001` and ignores client `0x0101` / `0x0111` / `0x0011` packets. |
| **F4** | **P2** | `stun.goose:135-169`; `nethernet.goose:42-44, 72, 87` | **Incoming `USERNAME` `<local_ufrag>`, `MESSAGE-INTEGRITY`, and `FINGERPRINT` not verified; `peer.local_ufrag`/`local_pwd` ignored**: Server never validates `<local_ufrag>` or incoming HMAC-SHA1/CRC-32, and ignores per-peer `local_ufrag`/`local_pwd` in favor of static globals `g_nn.ice_ufrag`/`g_nn.ice_pwd`. |
| **F5** | **P2** | `nethernet.goose:76-102` | **Unbounded server-initiated STUN checks on every consent keepalive & missing `last_recv_ns` refresh on `0x0101`/`0x0011`**: Every 5s RFC 7675 consent request fires a brand-new server `0x0001` Binding Request forever; incoming `0x0101`/`0x0011` never refresh `last_recv_ns`. |
| **F6** | **P2** | `stun.goose:138-141, 174-177, 224-226, 263` | **Defensive bounds/framing guards**: `nn_parse_stun_binding_request` does not reject non-4-byte-aligned or truncated `msg_len`; `nn_parse_ipv4_octets` can overflow signed `i32` on long digit runs in `--debug`; `port as u16` lacks `1..65535` guard. |
| **F7** | **P2** | `types.goose:129-149`; `signaling_http.goose:196-209` | **Unauthenticated slot hijacking & orphan slot leak**: `nn_find_or_alloc_peer_by_addr` steals any `active && port == 0` slot awaiting its first STUN check, and orphan slots never expire (`NN_MAX_PEERS = 16`). |

---

## Detailed Checklist Audit

### 1. RFC 5389 / 8445 STUN Packet Framing, Magic Cookie, TxID, Message Types, 4-Byte Padding

- **Demux & Magic Cookie (`stun.goose:113-120`)**:
  - Checks `data.len >= 20`, `(data[0] & 0xC0) == 0` (RFC 7983 STUN range `0..3`), and bytes `4..7 == 0x21 0x12 0xA4 0x42`. **PASS**.
- **Message Length Framing (`stun.goose:138-141, 174-177`)**:
  - **Gap (F6)**: RFC 5389 §6 requires `msg_len % 4 == 0` and `20 + msg_len <= data.len`. Currently `lim = if end <= data.len { end } else { data.len }` silently accepts truncated or misaligned STUN packets.
- **Transaction ID Echo (`nethernet.goose:72`, `stun.goose:256`)**:
  - `build_stun_binding_response` echoes `data[8..20]` verbatim (12 bytes). **PASS**.
- **Message Types (`stun.goose:122-125`, `nethernet.goose:38-114`)**:
  - `0x0001` Binding Request → `0x0101` Binding Success Response: **PASS** (IPv4).
  - `0x0111` Binding Error Response: **MISSING (F3)** — no `build_stun_error_response` for `400`, `401`, or `487 Role Conflict`.
  - Incoming `0x0101` Binding Success Response (reply to server-initiated check), `0x0111` Error Response, and `0x0011` Binding Indication: **IGNORED (F3/F5)** — `nethernet.goose:39` drops all non-`0x0001` STUN packets without updating `last_recv_ns`, marking `ice_srv_check_acked`, or handling `487`.
- **4-Byte Attribute Padding (`stun.goose:165-166, 196-197, 308, 323`)**:
  - Parse advances by `((alen + 3) / 4) * 4`; encode pads `USERNAME` with `0x00` to 4-byte boundary. **PASS**.

### 2. `USERNAME`, `MESSAGE-INTEGRITY`, and `FINGERPRINT`

- **`USERNAME` (`0x0006`)**:
  - Outgoing `build_stun_binding_request` (`stun.goose:304-308`): `<remote_ufrag>:<local_ufrag>`. Matches RFC 8445 §7.1.2.3. **PASS**.
  - Incoming `nn_parse_stun_binding_request` (`stun.goose:151-162`): Extracts only `<remote_ufrag>` after `:`. **Gap (F4)**: Does not extract or verify `<local_ufrag>` before `:`.
  - `nethernet.goose:72, 87` use static `g_nn.ice_pwd` / `g_nn.ice_ufrag` instead of `g_nn.peers[nn_slot].local_pwd` / `local_ufrag` populated by `signaling_http.goose:207-208` (**F4**).
- **`MESSAGE-INTEGRITY` (`0x0008`, HMAC-SHA1)**:
  - `nn_sha1` & `nn_hmac_sha1` (`stun.goose:15-111`): Pure-Goose RFC 3174 SHA-1 and RFC 2104 HMAC-SHA1. Unsigned `u32` wrapping is valid in Goose; padding boundary (`rem < 56 ? 56 - rem : 120 - rem`) and 64-bit big-endian bit-length are exact. **PASS**.
  - Outgoing `build_stun_binding_response` (`stun.goose:250-276`): Header length = `36` (`12B XOR-MAPPED-ADDRESS + 24B MI`, excluding `8B FINGERPRINT`), HMAC-SHA1 keyed with server `ice_pwd` over bytes `0..32`. Exact RFC 5389 §15.4. **PASS**.
  - Outgoing `build_stun_binding_request` (`stun.goose:310-342`): Header length = `4 + uname_pad + 8 + 12 + 24` (including `MI`, excluding `FINGERPRINT`), HMAC-SHA1 keyed with client `remote_pwd`. Exact RFC 8445 §7.1.2.3. **PASS**.
  - Incoming `MESSAGE-INTEGRITY`: **NOT VERIFIED (F4)**.
- **`FINGERPRINT` (`0x8028`, IEEE CRC-32 XOR `0x5354554E`)**:
  - `lw_crc32` (`src/native/lw_net.c:519-528`): Standard IEEE 802.3 CRC-32 (`0xEDB88320`, init `0xFFFFFFFF`, final `~crc`). **PASS**.
  - Outgoing `build_stun_binding_response` (`stun.goose:278-286`): Updates header length to `44` (`36 + 8`) before computing `crc32(out) ^ 0x5354554E`. Exact RFC 5389 §15.5. **PASS**.
  - Outgoing `build_stun_binding_request` (`stun.goose:344-352`): Updates header length to `len_for_mi + 8` before computing `crc32(out) ^ 0x5354554E`. Exact RFC 5389 §15.5. **PASS**.
  - Incoming `FINGERPRINT`: **NOT VERIFIED (F4)**.

### 3. `XOR-MAPPED-ADDRESS`, ICE Attributes, Consent Freshness, and Windows GDK Multi-Interface / Ephemeral-Port Rebinding

#### Root Cause Trace — F1 (P0): Multi-Interface Peer Slot Split & Mid-Handshake DTLS Hijack (`Rabbit / InitialConnection-58`)

LivingWorld's SDP answer (`signaling.goose:359-366`) advertises **two** host candidates (`<lan_ip>:<port>` and `127.0.0.1:<port>`), and Windows 10/11 GDK hosts typically have multiple active interfaces (LAN/Wi-Fi, loopback, WSL/Hyper-V/Docker). Windows GDK WebRTC sends STUN Binding Requests from multiple `(ip, ephemeral_port)` sockets concurrently:

1. **`POST /v1/join/{networkId}`** (`signaling_http.goose:196-209`): Allocates **`Slot 0`** with `remote_ufrag = C`, `remote_pwd = P`, `port = 0`, `dtls_state = DTLS_STATE_INIT`.
2. **STUN #1 from Candidate A (`192.168.1.50:55001`, `USERNAME=lwgo:C`, `USE-CANDIDATE=true`)**:
   - `nn_find_peer_by_ufrag(C)` → `Slot 0`.
   - `g_nn.peers[0]` bound to `192.168.1.50:55001`. Server replies `0x0101` + triggered `0x0001`.
3. **STUN #2 from Candidate B (`127.0.0.1:55002`, `USERNAME=lwgo:C`, `USE-CANDIDATE=false`)**:
   - `nn_find_peer_by_ufrag(C)` → `Slot 0`.
   - Because `dtls_in_init` is still `true` and `nominated` is **not tracked**, `nethernet.goose:53` (`port == 0 || dtls_in_init || stun.use_candidate`) **overwrites** `g_nn.peers[0]` to `127.0.0.1:55002`!
4. **DTLS `ClientHello` (epoch 0) from nominated Candidate A (`192.168.1.50:55001`)**:
   - `nethernet.goose:119`: `nn_find_peer_by_addr("192.168.1.50", 55001)` returns `-1` (Slot 0 holds `127.0.0.1:55002`).
   - `nethernet.goose:125`: `nn_find_or_alloc_peer_by_addr("192.168.1.50", 55001)` sees Slot 0 has `port != 0`, so it **allocates an orphan `Slot 1`** with `host="192.168.1.50", port=55001` and **empty `remote_ufrag`/`remote_pwd`/`network_id`**.
   - DTLS handshake progresses on **`Slot 1`** (`HelloVerifyRequest` → `ServerHello` flight).
5. **STUN retransmit / consent check from Candidate A (`192.168.1.50:55001`, `USERNAME=lwgo:C`)**:
   - `nethernet.goose:43`: `nn_find_peer_by_ufrag(C)` returns **`Slot 0`** (NOT Slot 1!).
   - `Slot 0` is still in `DTLS_STATE_INIT`, so `nethernet.goose:53-55` sets **`Slot 0`**'s `host:port` to `192.168.1.50:55001` — **colliding with `Slot 1`!**
6. **DTLS `ClientKeyExchange` + `ChangeCipherSpec` + `Finished` from `192.168.1.50:55001`**:
   - `nethernet.goose:119`: `nn_find_peer_by_addr` loops `0..15` and **matches `Slot 0` FIRST** (which has `g_dtls[0].state == DTLS_STATE_INIT`, zero handshake state, zero keys) instead of `Slot 1`!
   - The DTLS handshake immediately stalls/restarts → Windows GDK times out with **`Rabbit` (`InitialConnection-58`)**!

**Fix for F1**:
1. Add `nominated: bool = false` and a small fixed candidate-address history (`seen_hosts: u8[..64][4]`, `seen_ports: i32[4]`, `seen_count: i64`) on `NetherNetPeer` (zero heap allocations, Goose-idiomatic).
2. In STUN Binding Request handling (`nethernet.goose:50-61`):
   - Always record `(host, rport)` in `peer`'s `seen_hosts`/`seen_ports` ring buffer.
   - Only overwrite primary `peer.host`/`peer.port` when:
     - `peer.port == 0`, OR
     - `stun.use_candidate` (nomination / migration — and set `peer.nominated = true`), OR
     - `dtls_in_init && !peer.nominated` (never let a non-nominated probe clobber a nominated candidate!).
3. In DTLS epoch-0 demux (`nethernet.goose:118-125`):
   - Before calling `nn_find_or_alloc_peer_by_addr`, search active peers whose `seen_hosts`/`seen_ports` contains `(host, rport)` (via `nn_find_peer_by_seen_addr(host, rport)`). If found, bind that existing peer's primary `host:port` to `(host, rport)` instead of allocating an orphan slot!
4. Never allow `nn_find_or_alloc_peer_by_addr` to steal an `active && port == 0` slot that already has a `network_id`/`remote_ufrag` unless it has no credentials.

#### Root Cause Trace — F2 (P1): IPv6 `XOR-MAPPED-ADDRESS` Corruption

`lw_udp_bind` (`src/native/lw_net.c:300-310`) creates a dual-stack IPv6 socket when bound to `0.0.0.0`, `*`, `::`, or `""`. If Windows GDK probes via IPv6 (`::1` or link-local/global IPv6), `lw_udp_recvfrom` returns `[::1]:<port>` → `split_peer` yields `host = "::1"`. `build_stun_binding_response` (`stun.goose:247-269`) ignores `nn_parse_ipv4_octets("::1", oct) == false` and writes IPv4 `0.0.0.0:<port>`.

**Fix for F2**: Implement `nn_parse_ipv6_bytes(host, addr16)` (handling `::` compression and stripping `%scope_id`) and encode RFC 5389 §15.2 IPv6 `XOR-MAPPED-ADDRESS` (`family = 0x02`, `alen = 20`, XOR bytes `0..4` with `0x2112A442` and bytes `4..16` with `tx_id[0..12]`, `len_for_mi = 48`, `len_with_fp = 56`).

### 4. Server-Initiated STUN Binding Requests (Full-ICE vs Passive Response)

- **Verdict**: **Keep server-initiated triggered STUN Binding Requests — passive-only response is NOT sufficient for Full-ICE.**
  - `signaling.goose:338-368` does **not** advertise `a=ice-lite`, matching official BDS 1.26.66 NetherNet (Full-ICE).
  - Windows GDK's WebRTC ICE agent expects bidirectional connectivity checks in Full-ICE mode, and **strictly requires** a server-initiated Binding Request with `ICE-CONTROLLING` + `USE-CANDIDATE` if the client is ever `ICE-CONTROLLED`.
- **Required Refinements**:
  1. Parse `ICE-CONTROLLING` (`0x802A`) and `ICE-CONTROLLED` (`0x8029`) + 8-byte tie-breaker from incoming Binding Requests.
  2. Mirror the complementary role in `build_stun_binding_request`: send `ICE-CONTROLLED` (`0x8029`) when client is `ICE-CONTROLLING`, or `ICE-CONTROLLING` (`0x802A`) + `USE-CANDIDATE` (`0x0025`) when client is `ICE-CONTROLLED`, using a per-session random 64-bit `ice_tiebreaker`.
  3. Handle incoming `0x0101` Binding Success Response (set `ice_srv_check_acked = true`, update `last_recv_ns`), `0x0111` Error Response (`487` → flip `ice_controlling` and retry), and `0x0011` Binding Indication (update `last_recv_ns`).
  4. Once `ice_srv_check_acked == true` for the current `(host, rport)`, stop firing redundant server `0x0001` checks on every 5-second consent keepalive (reset `ice_srv_check_acked = false` if `(host, rport)` migrates).

---

## Proposed Goose Code Diffs

> **Note**: Per instructions, `src/` on `main` was NOT modified. All diffs below follow `AGENTS.md` Goose idioms (no integer suffixes, fixed inline arrays, `as`/`as!`, zero heap allocation).

### 1. `src/protocol/bedrock/nethernet/types.goose`

```diff
 struct NetherNetPeer {
     active:             bool     = false,
     host:               u8[..64] = "",
     port:               i32      = 0,
     network_id:         u8[..64] = "",
     remote_ufrag:       u8[..32] = "",
     remote_pwd:         u8[..64] = "",
     local_ufrag:        u8[..16] = "",
     local_pwd:          u8[..32] = "",
     dtls_state:         u8       = 0,
     sctp_ready:         bool     = false,
     peer_idx:           i64      = -1,
     dtls_reset_pending: bool     = false,
     stun_logged:        bool     = false,
+    nominated:          bool     = false,
+    ice_controlling:    bool     = false,
+    ice_tiebreaker:     u64      = 0,
+    ice_srv_check_acked: bool    = false,
+    ice_srv_tx_id:      u8[12]   = [0; 12],
+    seen_hosts:         u8[..64][4] = ["", "", "", ""],
+    seen_ports:         i32[4]   = [0, 0, 0, 0],
+    seen_count:         i64      = 0,
 }
```

Add candidate-history helpers (and prevent `nn_find_or_alloc_peer_by_addr` from hijacking credentialed slots):

```diff
+fn nn_peer_record_seen_addr(slot: i64, host: const u8[:], port: i32) {
+    if slot < 0 || slot >= NN_MAX_PEERS || port <= 0 { return; }
+    let lim = if g_nn.peers[slot].seen_count < 4 { g_nn.peers[slot].seen_count } else { 4 };
+    for i in lim {
+        if g_nn.peers[slot].seen_ports[i] == port && g_nn.peers[slot].seen_hosts[i] == host {
+            return;
+        }
+    }
+    let idx = g_nn.peers[slot].seen_count % 4;
+    nn_copy_u8_64(g_nn.peers[slot].seen_hosts[idx], host);
+    g_nn.peers[slot].seen_ports[idx] = port;
+    g_nn.peers[slot].seen_count++;
+}
+
+fn nn_find_peer_by_seen_addr(host: const u8[:], port: i32) -> i64 {
+    if port <= 0 { return -1; }
+    for i in NN_MAX_PEERS {
+        if !g_nn.peers[i].active { continue; }
+        let lim = if g_nn.peers[i].seen_count < 4 { g_nn.peers[i].seen_count } else { 4 };
+        for j in lim {
+            if g_nn.peers[i].seen_ports[j] == port && g_nn.peers[i].seen_hosts[j] == host {
+                return i;
+            }
+        }
+    }
+    return -1;
+}
+
 fn nn_find_or_alloc_peer_by_addr(host: const u8[:], port: i32) -> i64 {
     let existing = nn_find_peer_by_addr(host, port);
     if existing >= 0 { return existing; }
     for i in NN_MAX_PEERS {
-        if g_nn.peers[i].active && g_nn.peers[i].port == 0 {
+        if g_nn.peers[i].active && g_nn.peers[i].port == 0 && g_nn.peers[i].remote_ufrag.len == 0 {
             nn_copy_u8_64(g_nn.peers[i].host, host);
             g_nn.peers[i].port = port;
             return i;
         }
     }
```

### 2. `src/protocol/bedrock/nethernet/stun.goose`

```diff
 fn nn_is_stun_binding_request(data: const u8[:]) -> bool {
     if !nn_is_stun_packet(data) { return false; }
     return data[0] == 0x00 && data[1] == 0x01;
 }
 
+fn nn_is_stun_binding_response(data: const u8[:]) -> bool {
+    if !nn_is_stun_packet(data) { return false; }
+    return data[0] == 0x01 && data[1] == 0x01;
+}
+
+fn nn_is_stun_binding_error(data: const u8[:]) -> bool {
+    if !nn_is_stun_packet(data) { return false; }
+    return data[0] == 0x01 && data[1] == 0x11;
+}
+
+fn nn_is_stun_binding_indication(data: const u8[:]) -> bool {
+    if !nn_is_stun_packet(data) { return false; }
+    return data[0] == 0x00 && data[1] == 0x11;
+}
+
 struct StunBindingRequest {
-    has_username:  bool     = false,
-    remote_ufrag:  u8[..32] = "",
-    use_candidate: bool     = false,
+    has_username:       bool     = false,
+    local_ufrag:        u8[..32] = "",
+    remote_ufrag:       u8[..32] = "",
+    use_candidate:      bool     = false,
+    has_ice_controlling: bool    = false,
+    has_ice_controlled: bool     = false,
+    tie_breaker:        u64      = 0,
+    has_mi:             bool     = false,
+    mi_attr_off:        i64      = 0,
+    has_fp:             bool     = false,
+    fp_ok:              bool     = false,
 }
```

In `nn_parse_stun_binding_request`:
- Enforce `(msg_len_u16 & 3) == 0` and `20 + (msg_len_u16 as i64) <= data.len`.
- Parse both `local_ufrag` (`val[..i]`) and `remote_ufrag` (`val[i + 1..]`) from `0x0006`.
- Parse `0x802A` (`ICE-CONTROLLING`, 8B `u64be`), `0x8029` (`ICE-CONTROLLED`, 8B `u64be`), `0x0008` (`MESSAGE-INTEGRITY`, record `mi_attr_off`), and `0x8028` (`FINGERPRINT`, verify `net::crc32(data[..off - 4]) ^ STUN_FINGERPRINT_XOR == fp_val`).
- Add `nn_verify_stun_message_integrity(data, mi_attr_off, pwd)` (adjusts header length bytes `2..3` to `(mi_attr_off - 20) + 24`, computes `nn_hmac_sha1(pwd, prefix, mac)`, constant-time compares 20 bytes).
- Add `nn_parse_stun_error_code(data) -> i32, bool` (parses attribute `0x0009`: `class * 100 + number`, e.g. `487`).
- Add `build_stun_error_response(tx_id, code, reason, ice_pwd, include_mi, out)` (`0x0111` with `0x0009 ERROR-CODE`, optional `0x0008 MESSAGE-INTEGRITY`, and `0x8028 FINGERPRINT`).
- In `nn_parse_ipv4_octets`: guard `if val > 255 { return false; }` inside the digit loop.
- Add `nn_parse_ipv6_bytes(host, addr16)` and extend `build_stun_binding_response` to guard `port <= 0 || port > 65535` and emit IPv6 `XOR-MAPPED-ADDRESS` (`family = 0x02`, `alen = 20`, `len_for_mi = 48`, `len_with_fp = 56`) when `host` is IPv6.
- Extend `build_stun_binding_request` with `as_controlling: bool`, `use_candidate: bool`, and `tie_breaker: u64` (emitting `0x802A` + optional `0x0025` when `as_controlling`, else `0x8029`).

### 3. `src/protocol/bedrock/nethernet.goose`

```diff
     if nn_is_stun_packet(data) {
+        if nn_is_stun_binding_response(data) {
+            let rslot = nn_find_peer_by_addr(host, rport);
+            if rslot >= 0 {
+                if data[8..20] == g_nn.peers[rslot].ice_srv_tx_id {
+                    g_nn.peers[rslot].ice_srv_check_acked = true;
+                }
+                let rpidx = g_nn.peers[rslot].peer_idx;
+                if rpidx >= 0 && rpidx < s.peers.len && s.peers[rpidx].active {
+                    s.peers[rpidx].last_recv_ns = time_ns();
+                }
+            }
+            return true, -1;
+        }
+        if nn_is_stun_binding_error(data) {
+            let eslot = nn_find_peer_by_addr(host, rport);
+            let ecode, ok_ec = nn_parse_stun_error_code(data);
+            if eslot >= 0 && ok_ec && ecode == 487 {
+                g_nn.peers[eslot].ice_controlling = !g_nn.peers[eslot].ice_controlling;
+                g_nn.peers[eslot].ice_srv_check_acked = false;
+            }
+            return true, -1;
+        }
+        if nn_is_stun_binding_indication(data) {
+            let islot = nn_find_peer_by_addr(host, rport);
+            if islot >= 0 {
+                let ipidx = g_nn.peers[islot].peer_idx;
+                if ipidx >= 0 && ipidx < s.peers.len && s.peers[ipidx].active {
+                    s.peers[ipidx].last_recv_ns = time_ns();
+                }
+            }
+            return true, -1;
+        }
         if nn_is_stun_binding_request(data) {
             let stun, ok_stun = nn_parse_stun_binding_request(data);
+            if !ok_stun || (stun.has_fp && !stun.fp_ok) {
+                return true, -1;
+            }
             var nn_slot: i64 = -1;
             if ok_stun && stun.has_username {
                 nn_slot = nn_find_peer_by_ufrag(stun.remote_ufrag);
             }
+            let eff_lufrag: const u8[:] = if nn_slot >= 0 && g_nn.peers[nn_slot].local_ufrag.len > 0 {
+                g_nn.peers[nn_slot].local_ufrag
+            } else {
+                g_nn.ice_ufrag
+            };
+            let eff_lpwd: const u8[:] = if nn_slot >= 0 && g_nn.peers[nn_slot].local_pwd.len > 0 {
+                g_nn.peers[nn_slot].local_pwd
+            } else {
+                g_nn.ice_pwd
+            };
+            if stun.has_username && stun.local_ufrag != eff_lufrag {
+                var eresp: u8[>..] = [];
+                if build_stun_error_response(data[8..20], 401, "Unauthorized", eff_lpwd, false, eresp) {
+                    let _ = net::udp_sendto(s.udp_fd, host, rport, eresp);
+                }
+                return true, -1;
+            }
+            if stun.has_mi && !nn_verify_stun_message_integrity(data, stun.mi_attr_off, eff_lpwd) {
+                var eresp: u8[>..] = [];
+                if build_stun_error_response(data[8..20], 401, "Unauthorized", eff_lpwd, false, eresp) {
+                    let _ = net::udp_sendto(s.udp_fd, host, rport, eresp);
+                }
+                return true, -1;
+            }
             ...
             if nn_slot >= 0 {
+                nn_peer_record_seen_addr(nn_slot, host, rport);
                 let dtls_in_init = g_nn.peers[nn_slot].dtls_state == DTLS_STATE_INIT
                     && (nn_slot >= g_dtls.len || g_dtls[nn_slot].state == DTLS_STATE_INIT);
-                if g_nn.peers[nn_slot].port == 0 || dtls_in_init || stun.use_candidate {
+                let addr_changed = g_nn.peers[nn_slot].port != rport || g_nn.peers[nn_slot].host != host;
+                if g_nn.peers[nn_slot].port == 0 || stun.use_candidate || (dtls_in_init && !g_nn.peers[nn_slot].nominated) {
+                    if stun.use_candidate { g_nn.peers[nn_slot].nominated = true; }
+                    if addr_changed { g_nn.peers[nn_slot].ice_srv_check_acked = false; }
                     nn_copy_u8_64(g_nn.peers[nn_slot].host, host);
                     g_nn.peers[nn_slot].port = rport;
                     ...
                 }
+                // Mirror complementary ICE role for server-initiated triggered checks.
+                if stun.has_ice_controlled && !stun.has_ice_controlling {
+                    g_nn.peers[nn_slot].ice_controlling = true;
+                } else if stun.has_ice_controlling {
+                    g_nn.peers[nn_slot].ice_controlling = false;
+                }
             }
             ...
-            if build_stun_binding_response(data[8..20], host, rport, g_nn.ice_pwd, resp) {
+            if build_stun_binding_response(data[8..20], host, rport, eff_lpwd, resp) {
                 let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
             }
-            if nn_slot >= 0 && g_nn.peers[nn_slot].remote_ufrag.len > 0 && g_nn.peers[nn_slot].remote_pwd.len > 0 {
+            if nn_slot >= 0 && !g_nn.peers[nn_slot].ice_srv_check_acked
+                && g_nn.peers[nn_slot].remote_ufrag.len > 0 && g_nn.peers[nn_slot].remote_pwd.len > 0 {
                 // Generate random tiebreaker once per peer, save tx_id into ice_srv_tx_id,
                 // and call build_stun_binding_request(..., eff_lufrag, ..., peer.ice_controlling, peer.ice_controlling, peer.ice_tiebreaker, req)
             }
```

And in DTLS epoch-0 demux (`nethernet.goose:118-126`):

```diff
         var nn_slot = nn_find_peer_by_addr(host, rport);
         if nn_slot < 0 {
             let rec_epoch, ok_ep = binary::read_u16be(data, 3);
             if !ok_ep || rec_epoch > 0 {
                 return true, -1;
             }
-            nn_slot = nn_find_or_alloc_peer_by_addr(host, rport);
+            nn_slot = nn_find_peer_by_seen_addr(host, rport);
+            if nn_slot >= 0 {
+                nn_copy_u8_64(g_nn.peers[nn_slot].host, host);
+                g_nn.peers[nn_slot].port = rport;
+            } else {
+                nn_slot = nn_find_or_alloc_peer_by_addr(host, rport);
+            }
         }
```

---

## Verification Plan (for Implementation Subagent)

1. **Multi-interface race regression test** (`tests/test_area02_bedrock_protocol.goose`):
   - `POST /v1/join/net1` → STUN with `USE-CANDIDATE` from `192.168.1.50:55001` → non-nominated STUN from `127.0.0.1:55002` → assert Slot 0 stays bound to `192.168.1.50:55001`.
   - Also test: non-nominated STUN from A, then non-nominated STUN from B, then DTLS `ClientHello` from A → assert `nn_find_peer_by_seen_addr` reuses Slot 0 (no orphan Slot 1 allocated) and subsequent STUN consent check from A does not hijack DTLS.
2. **IPv6 `XOR-MAPPED-ADDRESS` unit test**: `build_stun_binding_response(tx_id, "::1", 54321, pwd, out)` → verify `family == 0x02`, `alen == 20`, XOR decoding yields `::1:54321`, and `MESSAGE-INTEGRITY` + `FINGERPRINT` pass.
3. **Incoming `MESSAGE-INTEGRITY` / `local_ufrag` / `487` Error Response unit test**: Verify bad `local_ufrag` or bad HMAC returns `0x0111` `401 Unauthorized`, and incoming `0x0101` sets `ice_srv_check_acked = true` and updates `last_recv_ns`.
4. **Full 5-command Goose gate** per `AGENTS.md`.
