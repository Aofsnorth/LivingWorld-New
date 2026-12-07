# VP-PF08 — Native C, FFI & Crypto Security Boundary Audit

- **Scope**: `src/native/*.c`, `src/native/*.h`, `src/core/auth/*.goose` (18 files, 10,054 LOC)
- **Mode**: Read-only static security audit (buffer bounds, integer overflows, pointer ownership, constant-time ops, untrusted inputs)
- **Date**: 2026-12-06

## Executive Summary

The codebase exhibits strong foundational hardening in its symmetric crypto (`lw_crypto_ct.h`, tableless GF(2^8) AES S-box, branchless GHASH, `lw_ct_memeq`, `lw_secure_zero`, fail-closed OS CSPRNG), P-384 constant-time scalar multiplication, and `lw_ext_bridge.c` opaque handles. However, the audit identified **1 Critical**, **3 High**, **4 Medium**, and **4 Low** security defects across FFI struct ABI, heap/stack memory safety, RSA constant-time compliance, and HTTP/auth trust boundaries.

| ID | Severity | Area | Location | Summary |
|---|---|---|---|---|
| PF08-01 | **Critical** | Buffer Bounds / FFI ABI | `src/native/lw_png.c:16-20,195-197` vs `src/native/lw_net.c:253-258,286` | `lw_outbuf` struct mismatch causes guaranteed 8-byte stack OOB write on every PNG decode |
| PF08-02 | **High** | Pointer Ownership | `src/native/lw_net.c:279-284,837-843,994-1021` | Uninitialized `lw_outbuf ob` passed to `free(ob.data)` on invalid-input early return |
| PF08-03 | **High** | Constant-Time Crypto | `src/native/lw_crypto_asym.c:176-212,879-894,1072,1200-1248` | Secret-dependent branches/loops in RSA-1024 `bn_mod_exp` and `bn_mod_2n` violate `src/native/AGENTS.md` §1.3 |
| PF08-04 | **High** | Buffer Bounds / Untrusted FFI | `src/native/lw_net_transport.c:285-290,408,697,1013,1063-1083` | Negative `data.len` causes stack underflow write in `lw_sha256_hex`; missing NULL checks in transport shims |
| PF08-05 | **Medium** | Untrusted HTTP / Pointer Safety | `src/native/lw_net_console_http.c:105-235,310-377` | Missing NULL checks, OOM returns HTTP 200 with truncated body, automatic WinHTTP redirects allow SSRF/downgrade, async `job_id` race |
| PF08-06 | **Medium** | Pointer Ownership / Supply Chain | `src/native/lw_steel_bridge.c:605-645,760-820,1020` | Raw `SteelContext *` exposed as `uint64_t` across FFI (UAF/double-free risk); relative/env DLL search-order hijacking |
| PF08-07 | **Medium** | Auth Trust Boundary | `src/core/auth/bedrock.goose:130-136,174-194,252-275,482-527,646` | Optional `nbf`/`exp` allows non-expiring JWTs; empty `trusted_root_spki_b64` bypasses pinning; OIDC `Token` has no sig verification |
| PF08-08 | **Medium** | CSPRNG / AEAD Bounds | `src/native/lw_dtls_crypto.c:30-40,723-741` | `lw_random_bytes` returns `void` (silent 0-byte append on CSPRNG failure / silent >4096 clamp); missing `aad.len` 2^61-1 cap |
| PF08-09 | **Low** | Untrusted PNG Input | `src/native/lw_png.c:48-50,135-136,150-197` | Missing NULL checks on `rgba.data`/`png.data`; skips PNG CRCs, zlib CMF/FLG/FDICT validation, and Adler-32 |
| PF08-10 | **Low** | Untrusted JWT Input | `src/native/lw_crypto.c:646-662` | Permissive `lw_base64url_decode` mixes std/URL alphabets, strips mid-stream `=`/whitespace, ignores trailing bits |
| PF08-11 | **Low** | Integer Overflow / NULL | `src/native/lw_net.c:42,839,1076` | Potential signed overflow in `lw_deflate_raw_buf` `max_out`; missing NULL/negative guards in `lw_adler32` & `lw_zlib_wrap` |
| PF08-12 | **Low** | X.509 Hygiene | `src/native/lw_dtls_x509.c:75-100` | Static 2025–2035 cert validity window; `pub96` not checked on-curve inside `lw_p384_self_signed_cert_der` |

---

## Detailed Findings

### [PF08-01] Critical — Guaranteed 8-Byte Stack Buffer Overflow in `lw_png_decode_rgba` (`lw_outbuf` ABI Mismatch)
- **Locations**:
  - `src/native/lw_png.c:16-20` (3-field `lw_outbuf`, 24 bytes: `data`, `len`, `cap`)
  - `src/native/lw_png.c:195-197` (`lw_outbuf raw = { NULL, 0, 0 }; lw_inflate_raw_buf(..., &raw, &consumed);`)
  - `src/native/lw_net.c:253-258` (4-field `lw_outbuf`, 32 bytes: `data`, `len`, `cap`, `max_out`)
  - `src/native/lw_net.c:286` (`ob->max_out = max_out;`)
- **Impact**: Every call to `lw_png_decode_rgba` (including untrusted remote skin/cape PNGs via `src/core/auth/skin_fetch.goose:131`) writes 8 bytes past the end of `raw` on the stack, corrupting adjacent stack variables or control data.
- **Fix**: Define `lw_outbuf` in a single shared internal header included by both `lw_net.c` and `lw_png.c`.

### [PF08-02] High — Uninitialized Pointer `free()` in Deflate/Inflate Wrappers
- **Locations**:
  - `src/native/lw_net.c:279-286` (`lw_inflate_raw_buf` returns `false` on line 280 before initializing `ob->data = NULL` on line 283)
  - `src/native/lw_net.c:837-844` (`lw_deflate_raw_buf` returns `false` on line 838 before initializing `ob->data = NULL` on line 841)
  - `src/native/lw_net.c:994-1001` (`lw_flate_compress`), `1004-1011` (`lw_flate_decompress`), `1015-1021` (`lw_zlib_compress`)
- **Impact**: Callers declare `lw_outbuf ob;` uninitialized and unconditionally call `free(ob.data)`. Passing `src.len < 0` or `src.data == NULL` with `src.len > 0` triggers an arbitrary/uninitialized `free()` (heap corruption / crash).
- **Fix**: Zero-initialize `lw_outbuf ob = {0};` in all wrappers and initialize `ob->data = NULL; ob->len = 0; ob->cap = 0;` before input validation in both core functions.

### [PF08-03] High — Secret-Dependent Branches in RSA-1024 CRT Exponentiation and Reduction
- **Locations**:
  - `src/native/lw_crypto_asym.c:176-212` (`bn_mod_exp`: leading-zero `top_limb`/`top_bit` scan at lines 190-193 and secret-bit branch `if ((exp[i] >> b) & 1u)` at line 199)
  - `src/native/lw_crypto_asym.c:879-894` (`bn_mod_2n`: secret-dependent branch `if (top || bn_cmp(r, m, n) >= 0)` at line 889)
  - `src/native/lw_crypto_asym.c:1072,1200-1201,1219-1222,1226,1230,1241-1242,1245,1248` (called with secret CRT exponents `dp`, `dq`, `p-2`, `q-2` and secret CRT intermediates during `lw_rsa1024_keygen` and `lw_rsa1024_pkcs1_decrypt`)
- **Impact**: Directly violates `src/native/AGENTS.md` §1.3 ("Zero secret-dependent branches"). Multiplicative blinding protects the ciphertext `c`, but variable-time exponentiation/reduction still leaks `dp`, `dq`, `p`, and `q` via timing/branch side-channels.
- **Fix**: Add a fixed-bit-width constant-time `bn_mod_exp_ct` (always multiply + `lw_ct_cond_copy_u32`) for secret exponents, and make `bn_mod_2n` and modular reductions branchless using `lw_ct_select_u32`.

### [PF08-04] High — Stack Underflow Write in `lw_sha256_hex` & Missing NULL Guards in `lw_net_transport.c`
- **Locations**:
  - `src/native/lw_net_transport.c:1063-1083` (`lw_sha256_hex` lacks `data.len < 0 || (data.len > 0 && !data.data)` check; negative `data.len` yields negative `rem`, making `tail[rem] = 0x80u;` at line 1077 a stack underflow write)
  - `src/native/lw_net_transport.c:285-290` (`lw_parse_ipv4`), `408` (`lw_tcp_listen`), `697` (`lw_udp_bind`), `1013-1020` (`lw_crc32`) lack `NULL` checks when `len > 0`.
- **Impact**: Negative slice length or NULL slice pointer across FFI causes stack memory corruption or NULL dereference.
- **Fix**: Add `if (data.len < 0 || (data.len > 0 && !data.data))` validation on all FFI entry points (matching `lw_crypto.c`).

### [PF08-05] Medium — WinHTTP Client NULL Derefs, Truncation-as-200, Redirect SSRF, and Async Race
- **Locations**:
  - `src/native/lw_net_console_http.c:105-235` (`lw_http_request_buf`): no NULL checks on `method_data`/`url_data`/`headers_data`/`body_data` when `*_len > 0`; no `headers_len < 0` check; `realloc` failure at lines 216-217 breaks and returns HTTP `200` with truncated body instead of `-1`.
  - `src/native/lw_net_console_http.c:172`: `WinHttpOpenRequest` leaves automatic redirects enabled; a redirect from an allowlisted skin host (`src/core/auth/skin_fetch.goose:155-185`) can pivot to arbitrary internal/loopback endpoints or downgrade HTTPS to HTTP.
  - `src/native/lw_net_console_http.c:319-345,364-365`: `g_lw_async_http_next_id++` is non-atomic and `j->job_id` is written after `state` is published as `1`.
- **Fix**: Add NULL/negative guards; return `-1` on `realloc` failure; disable redirects via `WinHttpSetOption(WINHTTP_OPTION_REDIRECT_POLICY, WINHTTP_OPTION_REDIRECT_POLICY_NEVER)` (or disallow HTTPS→HTTP + re-validate target); assign `j->job_id` before publishing `state` and use `InterlockedIncrement64`.

### [PF08-06] Medium — Raw Pointer Handle & DLL Search-Order Surface in `lw_steel_bridge.c`
- **Locations**:
  - `src/native/lw_steel_bridge.c:804,814,1020` (`lw_steel_ctx_create` returns `(uint64_t)(uintptr_t)ctx`; `destroy`/`generate_chunk` cast back to `SteelContext *`).
  - `src/native/lw_steel_bridge.c:605-645` (`lw_steel_ensure_loaded_locked` loads relative `./steel_bridge.dll`, bare `steel_bridge.dll`, and unvalidated `LW_STEEL_BRIDGE_PATH`/`LIVINGWORLD_STEEL_BRIDGE_PATH`).
- **Impact**: Stale or double-destroyed handles cause UAF/double-free in `steel_bridge.dll`; relative/bare library names permit DLL/SO hijacking in untrusted working directories.
- **Fix**: Wrap `SteelContext *` in a generation-tagged opaque handle table (matching `lw_ext_bridge.c`); restrict library loading to canonicalized absolute paths or executable-relative paths with `LOAD_LIBRARY_SEARCH_APPLICATION_DIR`.

### [PF08-07] Medium — Bedrock JWT/OIDC Verification Boundary Gaps
- **Locations**:
  - `src/core/auth/bedrock.goose:174-194`: `check_jwt_time_claims` passes when `nbf` and `exp` are omitted (noted as deferred for test fixtures, but permits non-expiring tokens).
  - `src/core/auth/bedrock.goose:267`: `matched_root = (trusted_root_spki_b64.len == 0)` disables root pinning if caller passes an empty root.
  - `src/core/auth/bedrock.goose:130-136,482-527,608-612,646`: `parse_oidc_token_jwt` is structural-only (accepts empty signatures via `validate_jwt_sig_encoding` line 131), and `parse_bedrock_login_payload_with_cape` discards the return value of `parse_bedrock_client_data_jwt` (line 646).
- **Impact**: Online-mode callers must ensure non-empty `trusted_root_spki_b64` and OIDC JWKS verification; otherwise forged OIDC tokens or expired/unpinned chains could be accepted.
- **Fix**: Require `nbf`/`exp` in strict online mode, reject empty `trusted_root_spki_b64` in `verify_bedrock_certificate_chain_es384` (or split into explicit `verify_self_signed` vs `verify_pinned`), and add cryptographic signature verification for OIDC `Token` JWTs.

### [PF08-08] Medium — Silent CSPRNG Failure in `lw_random_bytes` & Missing GCM AAD Length Cap
- **Locations**:
  - `src/native/lw_dtls_crypto.c:30-40`: `lw_random_bytes` returns `void`, silently clamps `n > 4096`, and silently appends 0 bytes if `dtls_csprng_fill` fails.
  - `src/native/lw_dtls_crypto.c:723-741` (`lw_aes128_gcm_encrypt` / `decrypt`): `aad.len` is not bounded to `(1LL << 61) - 1` before `(uint64_t)aad_len * 8ULL` (lines 609, 657).
- **Fix**: Change `lw_random_bytes` to return `bool` (failing closed on `n > 4096` or CSPRNG failure) and enforce `aad.len <= ((1LL << 61) - 1)` in AES-GCM entry points.

### [PF08-09..12] Low / Informational Findings
- **PF08-09 (`src/native/lw_png.c:48-50,135-136,150-197`)**: Add `!rgba.data` / `!png.data` checks; validate PNG chunk CRCs, zlib header (`CMF`/`FLG`/`FDICT`), Adler-32 trailer, and reject unknown filter types (`ftype > 4`).
- **PF08-10 (`src/native/lw_crypto.c:646-662`)**: `lw_base64url_decode` accepts mixed `+`/`/` and `-`/`_`, ignores `=`/whitespace mid-stream, and does not check non-zero trailing pad bits. Tighten for strict RFC 4648 §5 JWT decoding.
- **PF08-11 (`src/native/lw_net.c:42,839,1076`)**: Guard `src_len > LW_FLATE_MAX_OUT` before computing `src_len + (src_len / 16) + 1024` to prevent signed overflow; add `data.len < 0 || (data.len > 0 && !data.data)` checks in `lw_adler32` and `lw_zlib_wrap`.
- **PF08-12 (`src/native/lw_dtls_x509.c:75-100`)**: Self-signed DTLS cert uses static `2025-01-01`..`2035-01-01` validity and does not re-verify `pub96` on-curve (caller currently sources from `lw_p384_keygen`).

---

## Verified Positive Controls
- **Constant-Time Primitives (`src/native/lw_crypto_ct.h`)**: Fail-closed OS CSPRNG (`BCryptGenRandom`/`RtlGenRandom`, `getrandom`/`/dev/urandom`) with zeroing on failure; `lw_secure_zero` with compiler barrier; branchless CT masks, selects, swaps, and `lw_ct_memeq`.
- **Symmetric & AEAD Crypto (`src/native/lw_crypto.c`, `src/native/lw_dtls_crypto.c`)**: Tableless constant-time GF(2^8) AES S-box, branchless 128-step GHASH, CT tag verification before plaintext emission, and full key/scratch zeroization.
- **P-384 & PKCS#1 Unpadding (`src/native/lw_crypto_asym.c`)**: Fixed-iteration CT P-384 scalar multiplication, on-curve point validation, multiplicative RSA blinding, and branchless Bleichenbacher padding check (`lines 1258-1276`).
- **IPC Bridge & Transport Batching (`src/native/lw_ext_bridge.c`, `src/native/lw_net_transport.c`)**: Generation-tagged opaque handles with locking and bounded rings in `lw_ext_bridge.c`; upfront two-pass batch bounds validation in `lw_tcp_send_batch` and `lw_udp_send_batch`.
- **Auth Input Hygiene (`src/core/auth/crypto.goose`, `skin_fetch.goose`)**: URL query escaping, JSON escaping, strict `[A-Za-z0-9_]{1,16}` username and 32-hex Mojang UUID validation, and `crypto_wipe_and_clear` on shared-secret hash buffers.
