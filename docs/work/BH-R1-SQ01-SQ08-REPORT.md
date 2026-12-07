# Bug-Hunter Round 1 Adversarial Audit Report — Squads SQ01 & SQ08 (W15-09)

- **Task**: W15-09 — Read-Only Static & Adversarial Audit (Build-Free)
- **Squads**: SQ01 (Java 26.3 / Protocol 777 Framing, Codecs, State Machine & Login/Crypto) & SQ08 (Native C99 Memory, FD, Integer Bounds, IPC & Security)
- **Baseline Commit**: `3fee7e9` (dirty working tree containing un-committed W14/W15 edits; audited against current working-tree state)
- **Mode**: Strictly read-only (`src/`, `tests/`, `docs/work/bugs.json` untouched; no build, server execution, or git mutation)
- **Candidate Database Export**: `.cache/tmp/bh_r1_sq01_sq08_candidates.json` (19 records compliant with `tools/cli/bug_db.py`)
- **Deduplication Baseline**: `docs/work/bugs.json` (`BH-R1-001`..`BH-R1-016`: 15 confirmed, 1 suspected)

## Executive Summary

| Squad | Total | Confirmed (`root_cause_identified`) | Suspected (`triaged`) | P0 (Critical) | P1 (High) | P2 (Medium) | P3 (Low) |
|---|---:|---:|---:|---:|---:|---:|---:|
| SQ01 — Java 26.3 Protocol | 12 | 12 | 0 | 1 | 5 | 4 | 2 |
| SQ08 — Native C99 Bounds & IPC | 7 | 5 | 2 | 0 | 2 | 2 | 3 |
| **Total** | **19** | **17** | **2** | **1** | **7** | **6** | **5** |

### Priority Highlights (P0 / P1)
- **P0 (`BH-R1-CAND-SQ01-01`)**: Pre-auth `SB_LOGIN_HELLO` evicts active authenticated players without authentication and bypasses `disconnect_java_conn()` teardown (`src/protocol/java/handshake.goose:723-737`).
- **P1 (`BH-R1-CAND-SQ01-02`)**: `JavaConn.rx_buf` inline capacity (`32768`) is 5 bytes smaller than `RX_BUF_CAP` (`32773`), causing overflow/truncation mismatch and a dead compaction guard (`types.goose:81`, `poll.goose:30-31,377-399`).
- **P1 (`BH-R1-CAND-SQ01-03`)**: `close_pre_play_conn()` after `spawn_player()` leaks ghost `online = true` player entries and skin slots (`handshake.goose:214,558-566,682,778,884,893,900,932,949`).
- **P1 (`BH-R1-CAND-SQ01-04`)**: Online-mode AES-128-CFB8 RX stream desync on pipelined encrypted bytes arriving in the same `recv` as plaintext `SB_LOGIN_KEY` (`poll.goose:391-405,495`, `handshake.goose:835`).
- **P1 (`BH-R1-CAND-SQ01-05`)**: Synchronous blocking HTTPS `verify_mojang_has_joined` (`10000` ms timeout) inside the 20 Hz single-threaded tick loop (`handshake.goose:822`, `core/auth/crypto.goose:46,227`).
- **P1 (`BH-R1-CAND-SQ01-06`)**: Unbounded pre-auth `JavaConn` allocation (`>= 180,224` B / `176 KiB` inline per idle socket) with 30s timeout and no cap or shrink (`poll.goose:236-262,371`, `types.goose:77-83`).
- **P1 (`BH-R1-CAND-SQ08-01`)**: Windows `lw_ext_os_raw_write` blocks indefinitely on synchronous anonymous pipe `WriteFile` while holding global `g_ext_lock` (`lw_ext_bridge.c:84,248-253,301-306,791-805`).
- **P1 (`BH-R1-CAND-SQ08-02`)**: Unhandled `SIGPIPE` on Linux terminates the server process on write to an exited stdio sidecar (`lw_ext_bridge.c:461-463,503-507`, `lw_net_transport.c:69-74`).

## Scope & Path Mapping

| Prompt Reference | Actual Repository Files | Total Lines |
|---|---|---:|
| `src/native/lw_ext_host.c` | `src/native/lw_ext_bridge.c`, `src/native/lw_ext_bridge.h` | 892 + 229 |
| `src/protocol/codec/` | `src/protocol/codec.goose`, `src/protocol/nbt/{decode,encode,dom,snbt_parse}.goose` | 246 + 363 + 260 (+ partial) |
| `src/protocol/java/login*` | `src/protocol/java/{handshake,poll,types,transport_io,transport_queue,handlers}.goose`, `src/protocol/java_packets/decoders.goose` | 989 + 518 + 275 + 819 + 253 + 64 + 231 |

**Working-Tree Note on `BH-R1-004`**: Existing baseline record `BH-R1-004` (`java:login:ban_ip_bypass_no_peer_ip`) tracked missing `JavaConn.peer_ip` and missing `is_ip_banned` calls at commit `3fee7e9`. Uncommitted working-tree edits have since added `JavaConn.peer_ip: u8[..46]` (`types.goose:34`), `lw_tcp_peer_ip` (`lw_net_transport.c:482`), capture at `poll.goose:241`, and checks at `handshake.goose:699,857`. `BH-R1-004` is **not** duplicated here; `BH-R1-CAND-SQ01-10` covers the distinct defect in non-canonical IPv6 matching and empty-`peer_ip` fail-open handling.

## Deduplication Proof vs. `BH-R1-001..016`

| Existing ID(s) | Squad | Overlap Verification |
|---|---|---|
| `BH-R1-001`, `002`, `009` | SQ07 | Disjoint (containers / `/data` modify) |
| `BH-R1-003`, `011` | SQ04 | Disjoint (grass decay / weather cycle) |
| `BH-R1-004` | SQ01 | Disjoint (`SQ01-10` covers IPv6 canonicalization in `admin_bans.goose` & `tcp_peer_ip` fail-open, not missing `peer_ip` field/hook) |
| `BH-R1-005` | SQ06 | Disjoint (standing eye height reach) |
| `BH-R1-006` | SQ08 | Disjoint (spawn protection authz) |
| `BH-R1-007`, `008` | SQ05 | Disjoint (projectiles / Ender Dragon) |
| `BH-R1-010` | SQ01 | Disjoint (particle encoder vs. framing/login/crypto) |
| `BH-R1-012`, `015` | SQ03 | Disjoint (Anvil gzip/lz4 / Steel worldgen) |
| `BH-R1-013` | SQ08 | Disjoint (`SQ08-01..07` are defects inside `lw_ext_bridge.c`, not `extension_host.goose` auto-spawn wiring) |
| `BH-R1-014` | SQ02 | Disjoint (Bedrock BDS NetherNet auth) |
| `BH-R1-016` | SQ09 | Disjoint (`bots20` MSPT benchmark) |

---

## Squad SQ01 Findings — Java 26.3 Protocol Framing, State Machine & Login/Crypto

### `BH-R1-CAND-SQ01-01` — Pre-auth `SB_LOGIN_HELLO` evicts active authenticated players without full teardown
- **Severity**: `critical` (`P0`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `auth-bypass / DoS / state-corruption`
- **Locations**: `src/protocol/java/handshake.goose:723-737`, `src/protocol/java/poll.goose:91-188`, `src/entity/player/types.goose:218`
- **Signatures**: `java:login:preauth_hello_evicts_active_player_ghost_leak` | `protocol.java.handshake:sb_login_hello_eviction_before_auth_and_missing_disconnect`

```goose
                // Evict any stale connection holding the same username (rapid-reconnect safety)
                for &other in s.conns {
                    if other.fd >= 0 && other.fd != cur_fd && config::eq_ignore_case(other.username, uname) {
                        jhs_clear_pending_mandatory_packs(other.fd);
                        jhs_clear_online_auth(other.fd);
                        net::close(other.fd);
                        other.fd = -1;
                        other.state = ConnState.Closed;
```
*(Online-mode RSA challenge starts later at `handshake.goose:743`: `if s.online_mode {`.)*

- **Analytical Trigger & Failure Mode**: While authenticated Player `A` is in `Play` (or `Configuration`), an unauthenticated TCP peer sends Java 26.3 `Handshake` (`protocol_version = 777`, `intent = 2`) followed by `SB_LOGIN_HELLO(username = "A")` (any ASCII case), never completing `SB_LOGIN_KEY`. Player `A`'s socket is immediately closed before auth runs. Because lines 725–736 bypass `disconnect_java_conn()` (`poll.goose:91-188`), held `cursor` / `craft_grid[0..8]` / `enchant_slots[0..1]` items are lost, `save_player_by_uuid` is skipped, `pmgr.players[idx].online` stays `true` (default at `player/types.goose:218`), `skin_slot` leaks, boats/barrels remain bound, and tab-list/entity removal broadcasts and `PlayerLeave` / `anticheat::forget` never execute.
- **Wave 16 Minimal Fix**: Move duplicate-username eviction into `jhs_complete_login_spawn_and_finish()` (after Mojang verification and ban checks) and delegate cleanup to `disconnect_java_conn()`. **Owned files**: `src/protocol/java/handshake.goose`, `src/protocol/java/poll.goose`.

### `BH-R1-CAND-SQ01-02` — `JavaConn.rx_buf` capacity (`32768`) is 5 bytes smaller than `RX_BUF_CAP` (`32773`)
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `memory-bounds / framing-mismatch`
- **Locations**: `src/protocol/java/types.goose:81`, `src/protocol/java/poll.goose:30-31`, `src/protocol/java/poll.goose:377-399`
- **Signatures**: `java:framing:rx_buf_32768_vs_rx_buf_cap_32773_mismatch` | `protocol.java:javaconn_rx_buf_cap_smaller_than_rx_buf_cap_const`

```goose
    rx_buf:                u8[..32768]        = [],
```
```goose
const MAX_RX_PACKET_LEN:           i32 = 32768;
const RX_BUF_CAP:                  i64 = 32768 + 5; // 32 KiB payload + up to 5-byte VarInt length prefix
```
```goose
        if c.rx_head > 0 && c.rx_buf.len >= RX_BUF_CAP {
            compact_rx_buf(c);
        }
        let avail = RX_BUF_CAP - c.rx_buf.len;
```

- **Analytical Trigger & Failure Mode**: Send a valid frame with declared VarInt `plen = 32768` and a 3–5 byte length prefix (`32771..32773` bytes total) across multiple reads (e.g., `16384 + 16384 + 3` B across 3 ticks, matching `req <= 16384` at `poll.goose:384`). On read 3, `avail = 32773 - 32768 = 5`, and `c.rx_buf.append(g_rx_tmp)` (`poll.goose:398`) pushes past `u8[..32768]`. Depending on Goose's fixed-cap `append` runtime contract (unexecuted in this build-free audit), this either panics/aborts the process or truncates trailing bytes (permanently stalling the connection with `frame_end > rx_src.len`). Moreover, `c.rx_buf.len >= RX_BUF_CAP` (`poll.goose:377`) is provably dead code.
- **Wave 16 Minimal Fix**: Resize `JavaConn.rx_buf` to `u8[..32773]` (or align `RX_BUF_CAP = 32768` with `MAX_RX_PACKET_LEN = 32765` for 3-byte `Varint21`), and compact whenever `c.rx_head > 0 && avail < 16384`. **Owned files**: `src/protocol/java/types.goose`, `src/protocol/java/poll.goose`.

### `BH-R1-CAND-SQ01-03` — `close_pre_play_conn()` after `spawn_player()` leaks ghost `online = true` players and skin slots
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `resource-leak / state-machine`
- **Locations**: `src/protocol/java/handshake.goose:214`, `src/protocol/java/handshake.goose:558-566`, `src/protocol/java/handshake.goose:682,778,884,893,900,932,949`, `src/entity/player/types.goose:218`
- **Signatures**: `java:config:close_pre_play_conn_leaks_online_player_and_skin` | `protocol.java.handshake:close_pre_play_conn_missing_player_offline_and_skin_release`

```goose
fn close_pre_play_conn(c: JavaConn&) {
    if c.fd >= 0 {
        jhs_clear_pending_mandatory_packs(c.fd);
        jhs_clear_online_auth(c.fd);
        net::close(c.fd);
    }
    c.fd = -1;
    c.state = ConnState.Closed;
}
```

- **Analytical Trigger & Failure Mode**: Complete `SB_LOGIN_HELLO` (offline) or `SB_LOGIN_KEY` (online) so `jhs_complete_login_spawn_and_finish` calls `player::spawn_player()` (`L214`, setting `online = true` and `c.player_idx >= 0`). Before entering `Play`, trigger any post-spawn `close_pre_play_conn(c)`: duplicate `SB_LOGIN_HELLO` (`L682`), duplicate `SB_LOGIN_KEY` (`L778`), unexpected `Login` packet (`L884`), premature `SB_CFG_FINISH` (`L893`), `SB_CFG_FINISH` with pending mandatory pack (`L900`), invalid `SB_CFG_KEEP_ALIVE` (`L932`), or declined mandatory pack (`L949`). `pmgr.players[c.player_idx].online` stays `true` forever, inflating `online_count` toward `max_players`, preventing slot reuse (`~27.86 KiB`/join per `inventory.goose:64`), and leaking any allocated `skin_slot`.
- **Wave 16 Minimal Fix**: Pass `pmgr: player::Manager&` into `close_pre_play_conn` and clear `online = false`, call `player::release_skin_slot(pmgr, c.player_idx)`, and reset `c.player_idx = -1` when `c.player_idx >= 0`. **Owned files**: `src/protocol/java/handshake.goose`.

### `BH-R1-CAND-SQ01-04` — Online-mode AES-128-CFB8 RX stream desync on pipelined bytes after `SB_LOGIN_KEY`
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `crypto / protocol-desync`
- **Locations**: `src/protocol/java/poll.goose:391-405`, `src/protocol/java/poll.goose:495`, `src/protocol/java/handshake.goose:834-839`
- **Signatures**: `java:login:online_mode_pipelined_rx_after_login_key_not_decrypted` | `protocol.java.poll:rx_decrypt_runs_once_per_recv_before_frame_loop`

```goose
            if n > 0 {
                if !jhs_decrypt_rx_in_place(c.fd, g_rx_tmp) {
                    disconnect_java_conn(s, c, w, pmgr, drop_store, "decryption failed");
                    continue;
                }
                if c.rx_buf.len == 0 {
                    use_tmp = true;
                } else {
                    c.rx_buf.append(g_rx_tmp);
                }
            }
```

- **Analytical Trigger & Failure Mode**: In `online_mode = true`, deliver plaintext `SB_LOGIN_KEY` coalesced in the same TCP `recv` as subsequent AES-128-CFB8-encrypted bytes. `jhs_decrypt_rx_in_place` runs once at `L391` while `rx_encrypted == false`. `SB_LOGIN_KEY` flips `rx_encrypted = true` mid-loop (`handshake.goose:835`). Remaining bytes `rx_src[frame_end..]` are parsed un-decrypted or appended raw into `c.rx_buf` (`L495`), permanently desynchronizing framing and the CFB8 IV.
- **Wave 16 Minimal Fix**: Detect `rx_encrypted` false->true transition after `handle_packet` inside `poll.goose:405` and immediately decrypt remaining bytes `[frame_end..]` in-place before continuing or buffering. **Owned files**: `src/protocol/java/poll.goose`, `src/protocol/java/handshake.goose`.

### `BH-R1-CAND-SQ01-05` — Synchronous blocking HTTPS `verify_mojang_has_joined` stalls 20 Hz tick loop up to 10s
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `availability / blocking-io`
- **Locations**: `src/protocol/java/handshake.goose:822`, `src/core/auth/crypto.goose:46`, `src/core/auth/crypto.goose:226-229`
- **Signatures**: `java:login:mojang_has_joined_blocks_tick_loop_10s` | `protocol.java.handshake:synchronous_http_get_in_20hz_tick_thread`

```goose
const MOJANG_HTTP_TIMEOUT_MS: i32 = 10000;
```
```goose
    mojang_has_joined_url(username, server_hash, g_crypto_http_url);
    let status = net::http_get(g_crypto_http_url, "", MOJANG_HTTP_TIMEOUT_MS, g_crypto_http_resp);
    g_crypto_http_url.clear();
    if status != HTTP_STATUS_OK {
```

- **Analytical Trigger & Failure Mode**: In `online_mode = true`, any client sending a syntactically valid RSA-encrypted `SB_LOGIN_KEY` triggers a blocking outbound HTTPS `GET` on the main 20 Hz tick thread (`50` ms budget) with a `10,000` ms timeout (`200` ticks). Slow/blackholed Mojang responses or repeated unverified logins stall every connected Java and Bedrock player and can trigger global 30s keep-alive timeouts.
- **Wave 16 Minimal Fix**: Offload `/hasJoined` verification to a bounded async worker queue (mirroring `prefetch_skin_async_start` at `handshake.goose:234`), holding the connection in an `awaiting_mojang` login sub-state with per-IP concurrency limits. **Owned files**: `src/core/auth/crypto.goose`, `src/protocol/java/handshake.goose`, `src/protocol/java/poll.goose`.

### `BH-R1-CAND-SQ01-06` — Unbounded pre-auth `JavaConn` allocation (`>= 176 KiB` inline per idle socket)
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `resource-exhaustion / DoS`
- **Locations**: `src/protocol/java/poll.goose:236-262`, `src/protocol/java/poll.goose:370-372`, `src/protocol/java/types.goose:77-83`
- **Signatures**: `java:accept:unbounded_preauth_javaconn_memory_growth` | `protocol.java.poll:accept_loop_no_max_conns_cap_or_shrink`

```goose
    var accepted = 0;
    while accepted < 16 {
        let cfd = net::tcp_accept(s.listen_fd);
        if cfd < 0 { break; }
```
```goose
        if !reused {
            s.conns.push(JavaConn { fd: cfd, keep_alive_tick: s.tick_count });
            let nidx = s.conns.len - 1;
            for pi in pip_len { s.conns[nidx].peer_ip.push(g_poll_pkt[pi]); }
        }
```

- **Analytical Trigger & Failure Mode**: Four inline buffers in `JavaConn` (`loaded_chunks` 8,192 B + `chunk_queue` 8,192 B + `rx_buf` 32,768 B + `tx_buf` 131,072 B) total **180,224 B (`176 KiB`)** minimum before scalars and 12 `ItemStack`s. Accepting up to 16 sockets/tick (`320`/s) with a `600`-tick (`30`s) pre-play timeout (`poll.goose:371`) and zero global/per-IP cap lets `9,600` idle sockets consume `>= 1,730,150,400` B (`~1.61 GiB`) before timeout recycling begins, and `s.conns` never shrinks after spikes.
- **Wave 16 Minimal Fix**: Enforce global `max_connections` and per-IP pre-auth caps immediately after `tcp_accept` (closing excess fds before allocating `JavaConn`), shorten pre-play idle timeout (e.g., 100–200 ticks), and trim trailing closed slots. **Owned files**: `src/protocol/java/poll.goose`, `src/protocol/java/types.goose`.

### `BH-R1-CAND-SQ01-07` — Online-mode `SB_LOGIN_KEY` sends `unverified_username` disconnect in plaintext
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `crypto / protocol-spec`
- **Locations**: `src/protocol/java/handshake.goose:822-846`
- **Signatures**: `java:login:online_mode_unverified_disconnect_sent_plaintext` | `protocol.java.handshake:send_login_disconnect_before_tx_enable_encryption`

```goose
                if !uuid_ok || !java_packets::is_valid_java_username(g_jhs_mj_name) {
                    auth::crypto_wipe_and_clear(g_jhs_sec_dec);
                    jhs_clear_mj_scratch();
                    send_login_disconnect_and_close(c, "{\"translate\":\"multiplayer.disconnect.unverified_username\"}");
                    return;
                }
                ...
                if !tx_enable_encryption(c.fd, g_jhs_sec_dec) {
```

- **Analytical Trigger & Failure Mode**: A Vanilla Java 26.3 client enables AES-128-CFB8 immediately upon sending `SB_LOGIN_KEY`. When `verify_mojang_has_joined` fails, `handshake.goose:829` sends `CB_LOGIN_DISCONNECT` in plaintext *before* `tx_enable_encryption` (`L840`). The client decrypts plaintext bytes as corrupted ciphertext and displays a generic decoder/network exception instead of the auth message.
- **Wave 16 Minimal Fix**: Call `tx_enable_encryption` (and set `rx_encrypted`) immediately after verifying the decrypted 16-byte shared secret and 4-byte `verify_token`, prior to `verify_mojang_has_joined`. **Owned files**: `src/protocol/java/handshake.goose`.

### `BH-R1-CAND-SQ01-08` — Online-mode `SB_LOGIN_HELLO` permits repeated re-entry while `awaiting_key == true`
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `state-machine / auth`
- **Locations**: `src/protocol/java/handshake.goose:680-684`, `src/protocol/java/handshake.goose:755-758`
- **Signatures**: `java:login:online_mode_duplicate_sb_login_hello_accepted` | `protocol.java.handshake:sb_login_hello_missing_awaiting_key_guard`

```goose
            if pid == java_packets::SB_LOGIN_HELLO {
                if c.login_finished_sent {
                    close_pre_play_conn(c);
                    return;
                }
```

- **Analytical Trigger & Failure Mode**: In `online_mode = true`, send `SB_LOGIN_HELLO` repeatedly (up to `MAX_PACKETS_PER_TICK = 256`/tick) on one TCP socket without sending `SB_LOGIN_KEY`. Because only `c.login_finished_sent` is checked, `OnlineLoginAuth` is reset and overwritten (`L755-758`), re-issuing `CB_LOGIN_HELLO` each time and re-running the eviction loop (`L723-737`) for arbitrary usernames.
- **Wave 16 Minimal Fix**: Disconnect if `c.login_finished_sent || jhs_find_online_auth(c.fd) >= 0`. **Owned files**: `src/protocol/java/handshake.goose`.

### `BH-R1-CAND-SQ01-09` — `Server::stop()` closes sockets without clearing fd-keyed global encryption/pack tables
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `state-cleanup / crypto`
- **Locations**: `src/protocol/java/types.goose:228-235`, `src/protocol/java/handshake.goose:108-125`
- **Signatures**: `java:server_stop:stale_fd_keyed_cipher_and_pack_state` | `protocol.java.types:stop_missing_jhs_clear_online_auth_and_packs`

```goose
fn stop(s: Server&) {
    for &c in s.conns {
        if c.fd >= 0 {
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
        }
    }
```

- **Analytical Trigger & Failure Mode**: Call `java_proto::stop(s)` while an online-mode encrypted socket or mandatory-pack `Configuration` socket is open, then start another `Server` in-process (reload or multi-test run). Global `g_jhs_online_auth`, `g_tx_ciphers`, and pending mandatory-pack entries remain keyed by the closed fd integer (with un-zeroed AES key bytes), corrupting the next plaintext connection assigned that recycled OS fd.
- **Wave 16 Minimal Fix**: Clear `jhs_clear_online_auth(c.fd)` and `jhs_clear_pending_mandatory_packs(c.fd)` before `net::close(c.fd)` during server shutdown (preserving acyclic module imports). **Owned files**: `src/protocol/java/types.goose`, `src/protocol/java/handshake.goose`.

### `BH-R1-CAND-SQ01-10` — IP-ban check bypassable via non-canonical IPv6 and fails open on empty `peer_ip`
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `security / access-control`
- **Locations**: `src/command/handlers/admin_bans.goose:96-123`, `src/protocol/java/poll.goose:240-243`, `src/native/lw_net_transport.c:482-513`
- **Signatures**: `java:ban_ip:noncanonical_ipv6_and_empty_peer_ip_bypass` | `command.handlers.admin_bans:raw_eq_ci_without_ip_canonicalization`
- **Dedup Note**: Distinct from `BH-R1-004` (which tracked missing `JavaConn.peer_ip` / `is_ip_banned` calls now added in the working tree).

```goose
fn find_ip_ban_index(bans: IpBanList&, ip: const u8[:]) -> i64 {
    if ip.len == 0 { return -1; }
    let key: const u8[:] = if ip.len < 64 { ip } else { ip[..64] };
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].ip, key) { return i; }
    }
    return -1;
}
```

- **Analytical Trigger & Failure Mode**: Ban any valid non-RFC-5952 IPv6 or v4-mapped form (e.g., `2001:0db8::1`, `0:0:0:0:0:0:0:1`, `[::1]`, `::ffff:192.0.2.1`). `ban_ip()` stores verbatim text (`L114`), whereas `lw_tcp_peer_ip()` (`lw_net_transport.c:499-510`) outputs canonical `inet_ntop` text (`2001:db8::1`, `::1`, `192.0.2.1`); `eq_ci` returns `false`. Also, if `tcp_peer_ip` fails (`poll.goose:241`), `c.peer_ip` stays `""`, which `find_ip_ban_index` skips (`return -1`, fail-open).
- **Wave 16 Minimal Fix**: Add native `lw_canonicalize_ip` (`inet_pton` + strip `[]` + unwrap `::ffff:` + `inet_ntop`), normalize in `ban_ip`/`pardon_ip`/`find_ip_ban_index`, and fail closed on `tcp_peer_ip` error when IP bans exist. **Owned files**: `src/command/handlers/admin_bans.goose`, `src/native/lw_net_transport.c`, `src/core/net.goose`, `src/protocol/java/poll.goose`.

### `BH-R1-CAND-SQ01-11` — Overlong 4–5 byte length VarInts accepted; bad uncompressed packet IDs silently dropped
- **Severity**: `low` (`P3`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `protocol-spec / framing`
- **Locations**: `src/protocol/java/poll.goose:415-424`, `src/protocol/java/poll.goose:480-485`
- **Signatures**: `java:framing:overlong_varint_len_and_silent_bad_packet_id` | `protocol.java.poll:read_i32_allows_5b_frame_len_and_uncomp_ignores_bad_id`

```goose
            } else {
                let pid, idn, idok = codec::read_i32(raw_frame, 0);
                if idok && idn >= 0 && idn <= raw_frame.len {
                    handle_packet(s, c, pid, raw_frame[idn..], w, pmgr, perms, drop_store, mobs, containers);
                }
            }
```

- **Analytical Trigger & Failure Mode**: (1) A 4- or 5-byte padded length VarInt (e.g., `81 80 80 80 00` for `plen = 1`) is accepted, whereas Vanilla `Varint21FrameDecoder` limits length VarInts to 3 bytes (`<= 21` bits). (2) In uncompressed mode (`compression_threshold < 0`), a frame with truncated/overflowing multi-byte packet ID (e.g., `plen = 1`, `raw_frame = [0x80]`) returns `idok = false` and is silently ignored instead of disconnecting like compressed frames (`poll.goose:451-455,470-474`).
- **Wave 16 Minimal Fix**: Cap packet-length VarInt at `vn <= 3` (disconnect on `!ok && remaining >= 3`), and add `else { disconnect_java_conn(..., "malformed packet id"); ... break; }` at `poll.goose:484`. **Owned files**: `src/protocol/java/poll.goose`.

### `BH-R1-CAND-SQ01-12` — `Configuration` state ignores unknown packet IDs and empty pre-play packets ignore trailing bytes
- **Severity**: `low` (`P3`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `protocol-spec / state-machine`
- **Locations**: `src/protocol/java/handshake.goose:652-658`, `src/protocol/java/handshake.goose:864-882`, `src/protocol/java/handshake.goose:887-986`
- **Signatures**: `java:preplay:config_unknown_pid_and_trailing_bytes_accepted` | `protocol.java.handshake:config_missing_else_close_and_empty_payload_check`

```goose
                            if ok_mh {
                                pmgr.players[c.player_idx].main_hand = if mh == 0 { 0 } else { 1 };
                            }
                        }
                    }
                }
            }
        },
        _ => {},
    }
```

- **Analytical Trigger & Failure Mode**: Sending an unknown packet ID (e.g., `0x7F`) during `Configuration` keeps the connection open (unlike `Handshake` `L647`, `Status` `L675`, and `Login` `L883`, which close it). Also `SB_STATUS_REQUEST` (`L652`), `SB_LOGIN_ACK` (`L864`), and `SB_CFG_FINISH` (`L888`) never verify `payload.len == 0`, accepting unexpected trailing bytes.
- **Wave 16 Minimal Fix**: Add `else { close_pre_play_conn(c, pmgr); }` at `L985` and reject `payload.len != 0` on empty-body packets. **Owned files**: `src/protocol/java/handshake.goose`.

---

## Squad SQ08 Findings — Native C99 Memory, FD, Integer Bounds, IPC & Security

### `BH-R1-CAND-SQ08-01` — Windows `lw_ext_os_raw_write` blocks on synchronous pipe `WriteFile` under `g_ext_lock`
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `availability / deadlock`
- **Locations**: `src/native/lw_ext_bridge.c:84`, `src/native/lw_ext_bridge.c:248-253`, `src/native/lw_ext_bridge.c:301-306`, `src/native/lw_ext_bridge.c:791-805`
- **Signatures**: `native:ext_bridge:win32_stdio_writefile_blocks_under_lock` | `native.lw_ext_bridge:synchronous_createpipe_writefile_in_poll_io`

```c
    if (!CreatePipe(&in_r, &in_w, &sa, (DWORD)LW_EXT_PIPE_BUF_BYTES) ||
        !CreatePipe(&out_r, &out_w, &sa, (DWORD)LW_EXT_PIPE_BUF_BYTES) ||
        !SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0u) ||
        !SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0u)) {
        goto fail;
    }
```
```c
static int32_t lw_ext_os_raw_write(lw_ext_proc_t *p, const uint8_t *buf, uint32_t len) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO && p->stdin_wr != NULL) {
        DWORD w = 0u;
        if (!WriteFile(p->stdin_wr, buf, (DWORD)len, &w, NULL)) return LW_EXT_RAW_ERR;
        return (w > 0u) ? (int32_t)w : LW_EXT_RAW_WOULDBLOCK;
    }
```

- **Analytical Trigger & Failure Mode**: On Windows, spawn a stdio sidecar that stops reading `stdin`, push 4 max-size `16384`-byte frames (`4 * 16388 = 65552` B `> 65536` B `LW_EXT_PIPE_BUF_BYTES` at `L84`), and call `lw_ext_host_poll_io(h, 4)`. `WriteFile` on synchronous anonymous `CreatePipe` blocks indefinitely inside `g_ext_lock` (`L791`), hanging the server tick thread and deadlocking every `lw_ext_host_*` call across all 16 host slots.
- **Wave 16 Minimal Fix**: Replace anonymous `CreatePipe` for `stdin` with a unique local `CreateNamedPipeA` (`PIPE_NOWAIT` or `FILE_FLAG_OVERLAPPED`, `PIPE_REJECT_REMOTE_CLIENTS`), returning `LW_EXT_RAW_WOULDBLOCK` when full. **Owned files**: `src/native/lw_ext_bridge.c`.

### `BH-R1-CAND-SQ08-02` — Unhandled `SIGPIPE` on Linux terminates server on exited stdio sidecar write
- **Severity**: `high` (`P1`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `crash / signal-safety`
- **Locations**: `src/native/lw_ext_bridge.c:461-463`, `src/native/lw_ext_bridge.c:503-507`, `src/native/lw_net_transport.c:69-74`
- **Signatures**: `native:ext_bridge:linux_sigpipe_kills_server_on_stdio_write` | `native.lw_ext_bridge:posix_pipe_write_without_sigpipe_ignore`

```c
#ifdef F_SETNOSIGPIPE
    (void)fcntl(in_p[1], F_SETNOSIGPIPE, 1);
#endif
```
```c
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO && p->stdin_fd >= 0) {
        do { n = write(p->stdin_fd, buf, (size_t)len); } while (n < 0 && errno == EINTR);
    } else if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_fd >= 0) {
```

- **Analytical Trigger & Failure Mode**: On Linux (`F_SETNOSIGPIPE` is macOS/BSD-only), terminate a stdio sidecar (or close its `stdin`), push an outbound frame, and call `lw_ext_host_poll_io`. `lw_net_init` (`lw_net_transport.c:69-74`) registers only `SIGINT`/`SIGTERM`, and zero files in `src/native/` ignore `SIGPIPE`. `write()` triggers `SIGPIPE` (`SIG_DFL`), killing the entire server process immediately.
- **Wave 16 Minimal Fix**: Install `signal(SIGPIPE, SIG_IGN)` (via one-time guard) in `lw_ext_bridge.c` and `lw_net_init()` on non-Windows platforms so `write()` returns `-1` (`EPIPE`) and cleanly detaches with `LW_EXT_ERR_IO`. **Owned files**: `src/native/lw_ext_bridge.c`, `src/native/lw_net_transport.c`.

### `BH-R1-CAND-SQ08-03` — Oversized host strings (`len >= 64`) silently resolve to wildcard `INADDR_ANY` (`0.0.0.0` / `::`)
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `bounds / security-fail-open`
- **Locations**: `src/native/lw_net_transport.c:125`, `src/native/lw_net_transport.c:281-288`, `src/native/lw_net_transport.c:311-339`, `src/native/lw_net_transport.c:406-416`, `src/native/lw_net_transport.c:526`, `src/native/lw_net_transport.c:735-745`
- **Signatures**: `native:net_transport:host_len_ge_64_resolves_to_wildcard` | `native.lw_net_transport:lw_parse_ipv4_and_bind_accept_oversized_host_as_any`

```c
static int lw_parse_ipv4(lw_sl_u8 host, struct in_addr *out) {
    if (out == NULL) return 0;
    if (host.len < 0 || (host.len > 0 && !host.data)) return 0;
    char buf[64];
    if (host.len == 0 || host.len >= (int64_t)sizeof(buf)) {
        out->s_addr = htonl(INADDR_ANY);
        return 1;
    }
```

- **Analytical Trigger & Failure Mode**: (1) In `lw_resolve_udp_peer` (`L311,335`), because `LW_MAX_HOST_LEN` is `80` (`L125`), any 64–79 byte host string passes validation, enters `lw_parse_ipv4`, succeeds as `0.0.0.0`, and is cached as `::ffff:0.0.0.0` (IPv6 dual-stack) or `0.0.0.0` (IPv4). (2) In `lw_tcp_listen` (`L408`) and `lw_udp_bind` (`L737`), `host.len >= 64` sets `want_dual = true` and fails open by binding wildcard `::`/`0.0.0.0`. (3) `lw_tcp_connect` (`L526`) calls `connect()` against `0.0.0.0`. *(Related gap: explicit non-wildcard IPv6 literals like `::1` in `lw_tcp_listen`/`lw_udp_bind` fall through to `AF_INET` `lw_parse_ipv4` and fail.)*
- **Wave 16 Minimal Fix**: Reject `host.len >= (int64_t)sizeof(buf)` with `0` / `-1` in `lw_parse_ipv4`, `lw_tcp_listen`, and `lw_udp_bind` (only `host.len == 0` selects wildcard). **Owned files**: `src/native/lw_net_transport.c`.

### `BH-R1-CAND-SQ08-04` — POSIX `dup2` sequence in `lw_ext_os_spawn_stdio` lacks collision relocation for `out_p[1]` / `err_p[1]`
- **Severity**: `low` (`P3`) | **Status**: `suspected` (`triaged`) | **Category**: `fd-safety / ipc`
- **Locations**: `src/native/lw_ext_bridge.c:430-445`
- **Signatures**: `native:ext_bridge:posix_dup2_clobbers_pipe_fd_when_stdio_closed` | `native.lw_ext_bridge:child_dup2_without_collision_relocation`

```c
    if (pid == 0) {
        close(in_p[1]); close(out_p[0]); close(err_p[0]);
        if (dup2(in_p[0], STDIN_FILENO) < 0 || dup2(out_p[1], STDOUT_FILENO) < 0) lw_ext_child_fail(err_p[1]);
        if (in_p[0] != STDIN_FILENO && in_p[0] != STDOUT_FILENO) close(in_p[0]);
        if (out_p[1] != STDIN_FILENO && out_p[1] != STDOUT_FILENO) close(out_p[1]);
        if (wd_or_null != NULL && chdir(wd_or_null) != 0) lw_ext_child_fail(err_p[1]);
```

- **Analytical Trigger & Failure Mode**: Because `lw_ext_os_spawn_stdio` runs unlocked (`g_ext_lock` dropped before spawn), if another thread closes fd `0` and `1` between `pipe(in_p)` and `pipe(err_p)` (yielding `err_p = {0, 1}`), `dup2(out_p[1], STDOUT_FILENO)` overwrites `err_p[1]` so `lw_ext_child_fail` writes its exec-error sentinel to `stdout` instead of `err_p`, causing the parent to read EOF on `err_p[0]` and falsely report `LW_EXT_OK`. Similarly, if `out_p[1] == 0` on a non-monotonic `pipe()` implementation, `dup2(in_p[0], 0)` clobbers `out_p[1]`.
- **Why `suspected`**: Single-threaded Linux allocates `fds[0] < fds[1]` sequentially across the three `pipe()` calls (`in_p` gets `0`/`1` first), so triggering requires concurrent fd `0`/`1` closure or non-monotonic `pipe()` fd ordering.
- **Wave 16 Minimal Fix**: In the forked child, relocate any descriptor among `{in_p[0], out_p[1], err_p[1]}` with value `<= 1` via `fcntl(fd, F_DUPFD_CLOEXEC, 3)` before `dup2` onto `0`/`1`. **Owned files**: `src/native/lw_ext_bridge.c`.

### `BH-R1-CAND-SQ08-05` — `lw_ext_host_set_state(CIRCUIT_OPEN)` sets relative `cooldown_until_ms = 30000`
- **Severity**: `medium` (`P2`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `logic-bug / resilience`
- **Locations**: `src/native/lw_ext_bridge.c:655-656`, `src/native/lw_ext_bridge.c:667-670`, `src/native/lw_ext_bridge.c:684-689`
- **Signatures**: `native:ext_bridge:set_state_circuit_open_relative_cooldown_bypass` | `native.lw_ext_bridge:set_state_writes_constant_30000_as_absolute_deadline`

```c
    if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) {
        if (now_ms >= s->cooldown_until_ms) {
            s->state = (uint8_t)LW_EXT_STATE_READY; s->failure_count = 0u; s->cooldown_until_ms = 0u;
        } else {
```
```c
    } else if (state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN && s->cooldown_until_ms == 0u) {
        s->cooldown_until_ms = (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS;
    }
```

- **Analytical Trigger & Failure Mode**: Call `lw_ext_host_set_state(h, LW_EXT_STATE_CIRCUIT_OPEN)` (when `cooldown_until_ms == 0`), then call `lw_ext_host_is_healthy(h, now_ms)` with any real monotonic or epoch `now_ms >= 30000`. Unlike `lw_ext_host_record_failure` (`now_ms + 30000` at `L655-656`), `set_state` stores bare duration `30000`, so `now_ms >= 30000` immediately resets the host back to `READY` with zero cooldown.
- **Wave 16 Minimal Fix**: Set `cooldown_until_ms = UINT64_MAX` on manual sticky `set_state(CIRCUIT_OPEN)` and add `lw_ext_host_open_circuit(handle, now_ms)` (or sample the matching clock inside `set_state`). **Owned files**: `src/native/lw_ext_bridge.c`, `src/native/lw_ext_bridge.h`.

### `BH-R1-CAND-SQ08-06` — `lw_ext_host_poll_io` leaves transport open on invalid outbound frames
- **Severity**: `low` (`P3`) | **Status**: `confirmed` (`root_cause_identified`) | **Category**: `contract-violation / ipc`
- **Locations**: `src/native/lw_ext_bridge.c:158-168`, `src/native/lw_ext_bridge.c:642`, `src/native/lw_ext_bridge.c:816-823`, `src/native/lw_ext_bridge.h:187-189`
- **Signatures**: `native:ext_bridge:poll_io_invalid_outbound_skips_detach` | `native.lw_ext_bridge:poll_io_outbound_validation_missing_detach_and_push_unchecked`

```c
 * - Rejects len == 0, len > 16384, or trailing '\n' inside frame with
 *   LW_EXT_ERR_INVALID_ARG / LW_EXT_ERR_FRAME_TOO_LARGE, closing the transport
 *   and recording the error cleanly.
```
```c
        out_r->head = (out_r->head + 1u) % LW_EXT_RING_CAP; out_r->count--;
        if (vrc != LW_EXT_OK) { result = s->last_error = vrc; fatal = true; break; }
```

- **Analytical Trigger & Failure Mode**: Push an empty (`len == 0`) or trailing-`'\n'` frame via `lw_ext_host_push_outbound` (returns `LW_EXT_OK` because `lw_ext_ring_push` only checks `len <= 16384`), then call `lw_ext_host_poll_io`. Line 823 sets `fatal = true` (skipping inbound draining at `L828`) and returns `LW_EXT_ERR_INVALID_ARG` **without** calling `lw_ext_detach_proc_locked(s)`, violating the header contract at `lw_ext_bridge.h:187-189` (and diverging from inbound error paths at `L835,843`).
- **Wave 16 Minimal Fix**: Call `detached = lw_ext_detach_proc_locked(s);` at `L823` (or validate `len >= 1` and trailing `'\n'` eagerly inside `lw_ext_host_push_outbound` and update the header doc). **Owned files**: `src/native/lw_ext_bridge.c`, `src/native/lw_ext_bridge.h`.

### `BH-R1-CAND-SQ08-07` — `lw_ext_finish_attach` attaches spawned transport after concurrent `STOPPED` / `CIRCUIT_OPEN`
- **Severity**: `low` (`P3`) | **Status**: `suspected` (`triaged`) | **Category**: `concurrency / lifecycle-race`
- **Locations**: `src/native/lw_ext_bridge.c:714-738`
- **Signatures**: `native:ext_bridge:finish_attach_ignores_concurrent_stop_or_circuit_open` | `native.lw_ext_bridge:finish_attach_missing_state_recheck_after_unlock`

```c
    s->spawning = false; s->last_error = rc;
    if (rc == LW_EXT_OK) { s->proc = *spawned; lw_ext_io_reset(&s->rings->io); }
    lw_ext_unlock();
    return rc;
```

- **Analytical Trigger & Failure Mode**: While Thread 1 executes `lw_ext_os_spawn_stdio` or `lw_ext_os_connect_tcp` outside `g_ext_lock`, Thread 2 sets `STOPPED` or trips `CIRCUIT_OPEN`. `lw_ext_finish_attach` checks `s == NULL` but omits re-checking `s->state`, attaching a live process/socket to a stopped/tripped slot.
- **Why `suspected`**: Current in-repo Goose callers are single-threaded (and auto-spawn wiring is open under `BH-R1-013`).
- **Wave 16 Minimal Fix**: Re-check `s->state == STOPPED || s->state == CIRCUIT_OPEN` under `g_ext_lock` in `lw_ext_finish_attach`, detach/close `spawned`, and return `LW_EXT_ERR_CIRCUIT_OPEN`. **Owned files**: `src/native/lw_ext_bridge.c`.

---

## Clean Audited Modules (0 Defects Found in Audited Scope)

Per `plan/Bug-Hunter.md` §7, this table records **only** scope inspected and evidence obtained; it does not claim universal absence of bugs under untested runtime conditions or uninspected files.

| Module | Total Lines | Lines Reviewed | Key Invariants Verified |
|---|---:|---:|---|
| `src/native/lw_net.c` | 1,118 | 1–1,118 (100%) | DEFLATE/zlib bounds (`LW_FLATE_MAX_OUT` 16 MiB, Huffman `max_bits <= 15`, Kraft check, `dist <= ob->len`, error-path `free(ob.data)` including `lw_png.c:262`). |
| `src/native/lw_crypto.c` | 728 | 1–365, 371–728 (99.3%) | Constant-time GF($2^8$) AES S-box, `lw_secure_zero` wipes, strict RFC 4648 Base64URL decode, SHA-1 signed-hex `buf[42]`. |
| `src/protocol/codec.goose` | 246 | 1–246 (100%) | `read_i32` 5-byte + `0xF0` cap, `read_i64` 10-byte + `0xFE` cap, strict RFC 3629 UTF-8, overflow-safe `max_chars * 3` `i64`. |
| `src/protocol/nbt/decode.goose` | 363 | 1–363 (100%) | `MAX_NESTING_DEPTH = 512`, `MAX_DECODED_BYTES = 2097152`, `MAX_STRING_LEN = 65535`, `MAX_ARRAY_LEN = 4194304`, `MAX_NODES = 1048576`. |
| `src/protocol/nbt/encode.goose` | 260 | 1–260 (100%) | Bounded depth/string/array limits & arena slice checks. *(Info: low-level `write_*_array` at L93–111 cast `vals.len as i32` directly.)* |
| `src/protocol/java/transport_io.goose` | 819 | 1–815 (99.5%) | `tx_append` encrypts all outbound frames via `g_tx_ciphers`; bounds-checked `tx_buf` flush. |
| `src/protocol/java/transport_queue.goose` | 253 | 1–253 (100%) | T+1 tracker queues cleared after flush; coalesced motion/fire/contact entries. |
| `src/protocol/java/handlers.goose` | 64 | 1–64 (100%) | Thin packet dispatch wrapper. |
| `src/protocol/java_packets/decoders.goose` | 231 | 1–231 (100%) | Finite float validation, exact lengths, `is_valid_java_username` matches Vanilla (`0x21..0x7E`). |
| `src/core/net.goose` | 360 | 1–350 (97.2%) | Thin FFI wrappers over `lw_net.c` / `lw_net_transport.c`. |

**Partially Inspected Context Files**: `src/protocol/nbt/dom.goose` (120/446), `src/protocol/nbt/snbt_parse.goose` (314/533), `src/core/auth/crypto.goose` (180/297), `src/command/handlers/admin_bans.goose` (125/546), `src/core/access.goose` (150 lines), `src/native/lw_png.c` (L248–287), `src/entity/player/inventory.goose` (L1–100), `src/entity/player/types.goose` (targeted lines).

## Discarded / Non-Defect Hypotheses

1. **`tx_append(c, g_ka_pkt)` bypassing TX encryption**: False — `tx_append` (`transport_io.goose:367-397`) encrypts via `g_tx_ciphers`.
2. **`mojang_has_joined_url` query injection via username**: False — `append_url_query_escaped` (`core/auth/crypto.goose:146-164`) strictly percent-encodes non-unreserved bytes.
3. **`lw_png.c` leaking `raw.data` on `lw_inflate_raw_buf` failure**: False — `free(raw.data)` runs at `src/native/lw_png.c:262`.
4. **`is_valid_java_username` allowing ASCII punctuation (`0x21..0x7E`)**: Matches Vanilla Java 26.3 `StringUtil.isValidPlayerName` (`c > 32 && c < 127`).
5. **`lw_md5` / `lw_sha1_digest` `pos + 64 <= len` overflow near `INT64_MAX`**: Unreachable in 64-bit address space.
6. **`lw_udp_recvfrom` `snprintf` peer formatting truncation**: False — worst-case `[45-char-ipv6%10-digit-scope]:65535` is 63 B (`< 128` B).
