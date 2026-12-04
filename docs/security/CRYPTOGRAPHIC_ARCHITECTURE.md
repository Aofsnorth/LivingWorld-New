# LivingWorld-New Cryptographic Architecture

- **Repository Snapshot:** `af2406a` (`LivingWorld-New`)
- **Last Verified:** `2026-12-05`
- **Build Manifest:** `src/lw.build`

## 1. Layered Architecture & Ownership Boundaries

LivingWorld-New separates protocol state machines (Goose) from native cryptographic primitives (C99) through a strict unidirectional FFI boundary:

```text
Protocol Layer (Goose)
  ├─ src/protocol/java/{handshake,respawn}.goose
  ├─ src/protocol/bedrock/handshake.goose
  ├─ src/protocol/bedrock/nethernet/{signaling,dtls,dtls_handshake,dtls_dispatch,sctp}.goose
  └─ src/protocol/resourcepack_{archive,auto}.goose
          │  (calls Goose auth wrappers only; never calls C symbols directly)
          ▼
Core Auth & Crypto Facade (Goose)
  ├─ src/core/auth/crypto.goose        (MD5, SHA-1/256/384, AES-CFB8/CTR, Bedrock MAC, P-384, RSA-1024, Base64)
  ├─ src/core/auth/dtls_crypto.goose   (CSPRNG, CRC-32C, HMAC-SHA256, TLS 1.2 PRF, AES-128-GCM, DTLS 1.2, X.509)
  └─ src/core/auth/bedrock.goose       (Bedrock Login JWT parser + ES384 chain/ClientData verifiers)
          │  (C99 extern FFI: lw_csl_u8 read-only slices + gs_rref output builders)
          ▼
Native C99 Cryptographic Sidecar (src/native/)
  ├─ lw_crypto_ct.h       (shared header: lw_secure_zero, lw_ct_*, lw_call_once, lw_os_csprng_fill)
  ├─ lw_crypto.c          (hashing, AES-128-CFB8, AES-256-CTR, Bedrock MAC, Base64/Base64URL)
  ├─ lw_crypto_asym.c     (BigInt/Montgomery, NIST P-384 ECDH/ECDSA/SPKI, RSA-1024 keygen/PKCS#1 v1.5)
  ├─ lw_dtls_crypto.c     (lw_random_bytes, CRC-32C, SHA-256, HMAC-SHA256, TLS 1.2 PRF, AES-128-GCM, DTLS records)
  └─ lw_dtls_x509.c       (ASN.1 DER ECDSA P-384 signatures, X.509 v3 self-signed P-384 DER certificates)
```

## 2. FFI Contract & Memory Ownership

- **Input Buffers (`lw_csl_u8`):** Read-only `(data, len)` byte slices passed by value from Goose. Native functions validate exact required lengths (e.g., 16-byte AES-128 keys, 32-byte AES-256 keys, 12-byte GCM nonces, 48-byte P-384 scalars, 96-byte uncompressed P-384 public keys, 120-byte P-384 SPKI DER, 128-byte RSA-1024 ciphertexts, 448-byte RSA-1024 private keys) and return `false` without mutating outputs on invalid sizes.
- **Output Buffers (`gs_rref` / `gs_bld_append`):** Caller-owned Goose byte builders; native C code appends validated output bytes only after authentication or decryption succeeds (e.g., `lw_aes128_gcm_decrypt` checks the 16-byte tag with `lw_ct_memeq` before appending plaintext).
- **Zero-Heap Hot Path:** Symmetric operations, hashing, HMAC/PRF, and GCM record processing operate on fixed-size stack buffers inside C functions and clear temporary buffers with `lw_secure_zero` before returning.
- **No Secret Logging:** Native crypto modules do not log keys, nonces, shared secrets, or decrypted plaintext.

## 3. Shared Security Primitives (`src/native/lw_crypto_ct.h`)

All four native crypto C files include `lw_crypto_ct.h`, which provides:
1. **Secure Zeroization (`lw_secure_zero`):** `SecureZeroMemory` on Windows; volatile function-pointer `memset` + compiler memory barrier (`__asm__ __volatile__("" : : "r"(ptr) : "memory")`) on POSIX GCC/Clang.
2. **Constant-Time Primitives:** Branchless masks (`lw_ct_mask_from_bit`, `lw_ct_is_zero_u32`, `lw_ct_is_nonzero_u32`, `lw_ct_eq_u32`), constant-time selection (`lw_ct_select_u32`, `lw_ct_select_u8`), conditional word copy/swap (`lw_ct_cond_copy_u32`, `lw_ct_cond_swap_u32`), and constant-time byte-slice equality (`lw_ct_memeq`).
3. **Thread-Safe Initialization (`lw_call_once`):** `InitOnceExecuteOnce` on Windows and `pthread_once` on POSIX, preventing data races during lazy CSPRNG DLL loading, curve/Montgomery setup, and CRC-32C table initialization.
4. **Fail-Closed OS CSPRNG (`lw_os_csprng_fill`):** Uses `BCryptGenRandom` (`bcrypt.dll`) with `SystemFunction036` (`advapi32.dll`) fallback on Windows, and `getrandom()` with `/dev/urandom` fallback on Linux/POSIX. On any entropy failure, it zeroizes the destination buffer and returns `false`.

## 4. Key & Session Lifecycle

| Domain | Key Material | Generation & Scope | Storage & Zeroization |
| :--- | :--- | :--- | :--- |
| **Java 26.3 Online Login** | RSA-1024 server keypair (`priv448`, 162-byte SPKI) | Server keypair via `lw_rsa1024_keygen` using `lw_os_csprng_fill` | Private exponents/CRT intermediates zeroized on stack after each `lw_rsa1024_pkcs1_decrypt` call |
| **Java 26.3 Encrypted Stream** | 16-byte AES-128-CFB8 shared secret | Client-generated, decrypted via RSA-1024 PKCS#1 v1.5; bound to server hash via `lw_mc_sha1_hex` | Per-connection key & IV; expanded AES round keys zeroized on stack per call (`lw_crypto.c`) |
| **Bedrock 26.66 Identity & Transport** | P-384 ECDH ephemeral keypair, AES-256-CTR key + IV + packet counter | Ephemeral P-384 via `lw_p384_keygen`; shared secret via `lw_p384_shared_secret`; ES384 verification via `bedrock.goose` | Ephemeral scalars, Jacobian coordinates, and AES-256 round keys zeroized via `lw_secure_zero` |
| **NetherNet Signaling & DTLS 1.2** | P-384 identity keypair, self-signed X.509 v3 DER cert, DTLS master secret & AES-128-GCM key block | Generated per server/session (`signaling.goose`, `dtls_handshake.goose`); SDP detached JWS signed with ES384; DTLS keys derived via `lw_tls12_prf_sha256` | Ephemeral ECDHE scalars, PRF intermediates, HMAC pads, and GCM key schedules zeroized via `lw_secure_zero`; DTLS epoch & 48-bit sequence numbers enforce per-record explicit nonce uniqueness |

## 5. Planned Consolidation (Target State)

To resolve findings `CRYPTO-01`, `CRYPTO-02`, and `CRYPTO-03`, the planned next iteration will:
- Eliminate duplicate SHA-256, SHA-384, AES-128, and P-384 implementations across `lw_crypto*.c` and `lw_dtls_*.c`.
- Replace table-based GHASH (`lw_dtls_crypto.c`) with constant-time GHASH or a vetted backend adapter (see `CRYPTOGRAPHIC_BACKEND_DECISION.md`) while keeping the Goose FFI layer (`src/core/auth/`) unchanged.
