# VP-NET10: Auth, Crypto, DTLS & Skin Fetch Security Audit

- **Work Package**: `VP-NET10`
- **Status**: `audited` (no source edits — preserving fixture compatibility; security findings documented)
- **Targets**: Java Edition `26.3` (Mojang sessionserver) & Bedrock Edition `26.66` (`1.26.66`, ES384 P-384 chain, AES-256-CTR, DTLS 1.2)
- **Owned Files Audited**:
  - `src/core/auth/bedrock.goose` (664 lines)
  - `src/core/auth/crypto.goose` (297 lines)
  - `src/core/auth/dtls_crypto.goose` (20 lines)
  - `src/core/auth/skin_fetch.goose` (596 lines)
  - `src/core/auth/types.goose` (89 lines)

## Verified Security & Parity Strengths

- **Bedrock JWT & Chain Caps (`src/core/auth/bedrock.goose`)**:
  - Strict input limits: `MAX_JWT_PART_LEN = 2 MiB`, `MAX_JWT_HDR_LEN = 16 KiB`, `MAX_CERT_CHAIN_LEN = 8`, `MAX_LOGIN_CHAIN_BYTES = 256 KiB`, `MAX_LOGIN_RAW_TOKEN_BYTES = 4 MiB`, `JWT_TIME_SKEW_SEC = 300`, `ES384_SIG_LEN = 96`, `P384_SPKI_DER_LEN = 120`.
  - `verify_cert_chain_link` (`180-227`): enforces `require_es384 = true`, chains `x5u == prev_ipk`, verifies ES384 signatures, requires `certificateAuthority == true` for intermediate links, and tracks `matched_root`.
- **Crypto Primitives (`src/core/auth/crypto.goose`, `dtls_crypto.goose`)**:
  - Thin FFI wrappers for MD5, Minecraft SHA-1 hex, SHA-256/384, AES-128-CFB8, AES-256-CTR, Bedrock MAC, P-384, RSA-1024, DTLS 1.2 (`TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`), CRC32C, HMAC-SHA256, TLS 1.2 PRF.
  - `mojang_has_joined_url` (`crypto.goose:159-164`) URL-escapes query parameters and enforces HTTPS `sessionserver.mojang.com`.
  - `bedrock_derive_key` (`241-248`) computes `SHA256(salt || shared_secret)` and wipes `g_crypto_hash_in` via `crypto_wipe_and_clear` (`72`).
  - `bedrock_make_iv` (`251-259`) produces `key[:12] || 0x00 0x00 0x00 0x02` matching Bedrock AES-256-CTR / gophertunnel spec.
  - `build_bedrock_handshake_jwt` (`262+`) constructs `ServerToClientHandshake (0x03)` ES384 JWT with padded `x5u` SPKI and unpadded `salt` (`base64.RawStdEncoding`).
- **Skin Fetch SSRF Allowlist (`src/core/auth/skin_fetch.goose:155-195`)**:
  - `is_allowed_skin_url` restricts strictly to `https://textures.minecraft.net/`, `https://skinsystem.ely.by/`, `https://ely.by/`, max length `256`.
  - Rejects control chars/whitespace (`<= 0x20`), non-ASCII (`>= 0x7F`), `"`, `\`, `@`, `#`, and `..` path traversal.
  - `normalize_allowed_skin_url` (`175-195`) safely upgrades `http://` -> `https://` only for those 3 hosts and re-validates through `is_allowed_skin_url` (rolling back `out` on failure).
- **Fixed-Capacity Structs (`src/core/auth/types.goose:1-89`)**:
  - All identity/client fields use bounded inline `u8[..N]` buffers (`16..192` bytes) with silent truncation, zero heap growth.

## Verified Findings & Docstring/Behavior Mismatches

1. **`validate_jwt_header` Allows `alg: "none"` When `require_es384 == false` (`src/core/auth/bedrock.goose:106-117`)** — *Medium*
   - Docstring states `(rejects empty/"none")`, but line 117 guards `if require_es384 && (is_alg_none(alg) || alg != "ES384") { return false; }`.
   - Online/verified `verify_cert_chain_link` passes `require_es384 = true` (safe), but structural offline parse paths pass `false` and accept `alg: "none"`.
2. **`validate_jwt_sig_encoding` Accepts Empty Signature (`src/core/auth/bedrock.goose:124-129`)** — *Low/Docstring*
   - Docstring specifies `non-empty Base64URL`, yet line 125 `if sig_part.len == 0 { return true; }` permits empty signatures in unverified parse mode.
3. **Optional `nbf`/`exp` Claims Pass When Omitted (`src/core/auth/bedrock.goose:155-177`)** — *Medium (Documented Deferral)*
   - `check_jwt_time_claims` validates `nbf`/`exp` with 300s skew when present, but omits rejection when absent (kept for compatibility with `tests/test_area02_bedrock_protocol.goose:2859,2872`). Also skips check when `now_sec <= 0`.
4. **Java Online-Mode Auth Unused in Handshake (`crypto.goose:218-236`)** — *Info (Cross-ref `VP-NET01`)*
   - `verify_mojang_has_joined` is implemented and clean, but `src/protocol/java/handshake.goose` does not yet invoke RSA/AES-CFB8 `SB_LOGIN_KEY` or `verify_mojang_has_joined`.

## Verification Notes
- Preserved offline-mode JWT parser behavior to avoid breaking existing `tests/test_area02_bedrock_protocol.goose` fixtures.
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
