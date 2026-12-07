# VP-NET01: Java Handshake, Status, Login & Configuration State Machine

- **Work Package**: `VP-NET01`
- **Status**: `audited` (critical online-mode gap & keep-alive mismatch behavior documented; no source edits)
- **Target**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`)
- **Owned Files Audited**:
  - `src/protocol/java/handshake.goose` (661 lines)
  - `src/protocol/java/handlers.goose` (64 lines)

## Verified Parity & Strengths

- **Handshake (`src/protocol/java/handshake.goose:379-404`)**:
  - Enforces strict `SB_HS_INTENTION`.
  - Routes `STATUS`, `LOGIN` (validates `version::resolve(Edition.Java, proto)`; disconnects non-`777` clients with `multiplayer.disconnect.incompatible`), and `TRANSFER` (disconnects cleanly with `multiplayer.disconnect.transfers_disabled`).
- **Status (`handshake.goose:405-432`)**:
  - Standard Server List Ping JSON + exact 8-byte ping/pong echo.
- **Login Validation & Compression (`handshake.goose:433-558`)**:
  - `SB_LOGIN_HELLO` validates username length `<= 16` via `is_valid_java_username`, accepts optional 16-byte UUID tail (`n1` or `n1 + 16`), enforces protocol `777`, whitelist, `max_p` (ops bypass), and rapid-reconnect duplicate username eviction.
  - Negotiates zlib compression (`threshold = 256`, lines `504-510`) before `CB_LOGIN_FINISHED` (`0x02`, UUID + username + optional signed `textures` + 16-byte `sessionId` UUID).
- **Configuration Intro Order (`handshake.goose:559-661`)**:
  - Sends exact Vanilla `26.3` intro sequence (`brand`, `feature_flags`, `known_packs`).
  - Blocks `SB_CFG_FINISH` until `cfg_registries_sent` and no mandatory resource packs remain pending.
  - Rejects declined/failed mandatory resource packs cleanly (`606-619`).
- **Top-Level State Router (`src/protocol/java/handlers.goose:1-64`)**:
  - Strict state dispatch; `Play` bounds-checks `player_idx`, handles `SB_PLAY_CLIENT_TICK_END`, `SB_PLAY_PLAYER_LOADED` (`0x2C`, empty payload), `SB_PLAY_SEEN_ADVANCEMENTS`; `Closed` is a no-op.

## Verified Parity & Security Gaps

1. **Missing Java Online-Mode Encryption / Mojang Auth Handshake (`src/protocol/java/handshake.goose:433-558`)** — *Critical*
   - In `Login` state, `SB_LOGIN_HELLO` jumps directly to player spawn, compression (`504-510`), and `CB_LOGIN_FINISHED` (`512+`).
   - `s.online_mode` is referenced **only** to decide `skip_external_skin` (`line 496`); there is **no** `CB_LOGIN_HELLO` (Encryption Request), **no** `SB_LOGIN_KEY` (Encryption Response / RSA-1024 + AES-128-CFB8), and **no** call to `auth::verify_mojang_has_joined` (even though `src/core/auth/crypto.goose:218` implements it — see `VP-NET10`).
   - Any Login packet other than `SB_LOGIN_HELLO` or `SB_LOGIN_ACK` immediately closes the connection (`555-557`).
   - `SB_LOGIN_CUSTOM_QUERY_ANSWER` and `SB_LOGIN_COOKIE_RESPONSE` are also unhandled (close connection).
2. **Deterministic `sessionId` UUID in `CB_LOGIN_FINISHED` (`src/protocol/java/handshake.goose:532`)** — *Medium*
   - Computed as `uuid[i] ^ 0xA5` instead of a CSPRNG UUID (`auth::random_bytes`).
3. **Configuration `SB_CFG_KEEP_ALIVE` Echoes Unknown ID (`src/protocol/java/handshake.goose:594-604`)** — *Medium*
   - When `ka_id != c.last_keep_alive_id`, the handler updates `c.last_keep_alive_id = ka_id` and sends a new `encode_config_keep_alive(ka_id)` back to the client instead of disconnecting. Vanilla Java disconnects on a mismatched keep-alive response (`disconnect.timeout` / invalid keep-alive).
   - Preserved without edit in case test clients send synthetic keep-alive probes during Configuration; verify `tests/test_area01_java_protocol.goose` before tightening.
4. **Hardcoded Test Ports in Skin Prefetch Gate (`src/protocol/java/handshake.goose:497`)** — *Low*
   - Checks `s.port != 39255 && s.port != 39355` inline rather than using a server config flag.

## Verification Notes
- No `.goose` files modified (online-mode encryption spans connection crypto state + RSA keypair init outside owned files; keep-alive echo left intact pending protocol test check).
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
