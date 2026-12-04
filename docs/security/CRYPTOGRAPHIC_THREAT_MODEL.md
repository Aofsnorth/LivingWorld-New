# LivingWorld-New Cryptographic Threat Model

- **Repository Snapshot:** `af2406a` (`LivingWorld-New`)
- **Last Verified:** `2026-12-05`
- **Companion Document:** See `docs/security/THREAT_MODEL.md` for the system-wide threat model (world state, tick budget, anticheat, and host FFI).

## 1. Cryptographic Assets

1. **Java 26.3 Login & Session Secrets:** Server RSA-1024 private key (`priv448`), per-connection 16-byte AES-128-CFB8 shared secrets, and Mojang `hasJoined` SHA-1 session binding.
2. **Bedrock 26.66 Identity & Transport Secrets:** Server P-384 ECDH ephemeral private scalars, derived AES-256-CTR session keys/IVs, Bedrock 8-byte MAC keys/counters, and client identity JWTs (`xname`/`xid` claims).
3. **NetherNet & DTLS 1.2 Secrets:** Server P-384 identity private key (used to sign SDP detached JWS and DTLS `ServerKeyExchange`), X.509 v3 DER certificate fingerprint binding, DTLS 1.2 master secrets, AES-128-GCM key blocks, and STUN `MESSAGE-INTEGRITY` HMAC-SHA256 keys.
4. **Entropy Source Integrity:** OS CSPRNG output (`lw_os_csprng_fill` in `src/native/lw_crypto_ct.h`) backing all key generation, ECDSA nonces, DTLS randoms, and RSA padding.

## 2. Threat Actors

- **Unauthenticated Network Attacker (Active MITM / Flooder):** Can inject, replay, truncate, or tamper with Java TCP login/encrypted frames, Bedrock UDP/RakNet packets, NetherNet HTTP `/v1/join` requests, UDP STUN packets, and DTLS 1.2 handshake/application records.
- **Malicious Remote Client:** Can submit crafted RSA-1024 ciphertexts (padding oracle probing), off-curve/point-at-infinity P-384 public keys (invalid-curve attacks), forged or unsigned Bedrock Login JWT chains, tampered DTLS AES-128-GCM tags/AAD, or malformed ASN.1 DER / Base64URL payloads.
- **Co-Resident / Timing Observer:** Can measure response latency (or cache timing on shared hardware) across repeated handshake or decryption operations to infer secret keys or padding validity.

## 3. Cryptographic Trust Boundaries

| Boundary | Untrusted Input | Authoritative Guard | Source Module |
| :--- | :--- | :--- | :--- |
| **Java Login & Encryption (`25565`)** | RSA-1024 encrypted shared secret & verify token, AES-128-CFB8 ciphertext | Exact buffer length checks (`128 B` ciphertext, `448 B` private key), constant-time PKCS#1 v1.5 separator scan (`lw_ct_select_u32`), `lw_secure_zero` of intermediates | `src/native/lw_crypto_asym.c`, `src/native/lw_crypto.c`, `src/core/auth/crypto.goose` |
| **Bedrock Login JWT Chain (`19132`)** | Base64URL JWS segments, client P-384 SPKI keys, `ClientData` token | Bounded segment lengths (`MAX_JWT_HDR_LEN = 16384`), Guest rejection (`AuthenticationType == 1`), on-curve P-384 validation, ES384 signature verifiers (`verify_bedrock_*_es384`) | `src/core/auth/bedrock.goose`, `src/protocol/bedrock/handshake.goose` |
| **NetherNet HTTP Signaling & STUN** | `POST /v1/join` SDP offers, TLS ClientHello probes, UDP STUN Binding requests | Fast-reject of unexpected TLS ClientHello on HTTP endpoint, ES384 detached JWS bound to SDP SHA-256 cert fingerprint, STUN HMAC-SHA256 `MESSAGE-INTEGRITY` + CRC-32 `FINGERPRINT` | `src/protocol/bedrock/nethernet/signaling.goose`, `src/native/lw_dtls_crypto.c`, `src/native/lw_dtls_x509.c` |
| **NetherNet DTLS 1.2 Record & Handshake Layer** | ClientHello, ClientKeyExchange P-384 point, Finished `verify_data`, AES-128-GCM records | On-curve P-384 point validation (`lw_ct_memeq`), epoch/sequence replay & nonce separation, verify-before-release GCM tag check (`lw_ct_memeq`), `lw_secure_zero` of keys & buffers | `src/protocol/bedrock/nethernet/{dtls,dtls_handshake,dtls_dispatch}.goose`, `src/native/lw_dtls_crypto.c` |
| **Native FFI & Entropy Boundary** | Goose slices (`lw_csl_u8`), output builders (`gs_rref`), OS entropy APIs | Explicit input length validation, `lw_call_once` thread-safe init, fail-closed `lw_os_csprng_fill` (zeroizes output & returns `false` on entropy failure) | `src/native/lw_crypto_ct.h` |

## 4. Security Assumptions

1. **OS Entropy Trust:** Windows (`BCryptGenRandom` / `SystemFunction036`) and Linux/POSIX (`getrandom` / `/dev/urandom`) provide cryptographically secure randomness.
2. **Protocol-Mandated Legacy Primitives:** Java 26.3 Protocol 777 requires RSA-1024 PKCS#1 v1.5, SHA-1 server hash, and unauthenticated AES-128-CFB8; Bedrock 26.66 requires AES-256-CTR with an 8-byte truncated SHA-256 trailer MAC. LivingWorld cannot unilaterally replace these without breaking vanilla clients.
3. **Deployment Configuration:** Operators running public servers must enable online authentication (`java.onlineMode: true`, `bedrock.authDisabled: false`) rather than using the checked-in local-evaluation defaults (`config/config.yml`).

## 5. Mitigations Implemented & Residual Risks

### Mitigations Implemented (`af2406a`)
- Unified fail-closed OS CSPRNG (`lw_os_csprng_fill`) with zero weak-PRNG fallbacks.
- Compiler-resistant secret zeroization (`lw_secure_zero`, 227 calls across `lw_crypto_ct.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`).
- Thread-safe one-time initialization (`lw_call_once`).
- Constant-time AES S-box (`lw_aes_sbox_ct`, `dtls_aes_sbox_ct`), constant-time P-384 scalar accumulation (`lw_ct_cond_copy_u32`), constant-time tag/on-curve checks (`lw_ct_memeq`), and verify-before-release AES-128-GCM decryption.

### Residual Risks (Open)
1. **Custom In-Tree C99 Implementation (`CRYPTO-01`):** No independent third-party cryptographic audit or migration to a vetted external library (e.g., mbed TLS) has been completed yet.
2. **Table-Based GHASH (`CRYPTO-02`):** `lw_dtls_crypto.c` uses a 4-bit nibble lookup table (`k_dtls_ghash_rem[16]`), leaving a potential cache-timing side channel for DTLS 1.2 GCM keys on shared hosts.
3. **Duplicated Native Primitives (`CRYPTO-03`):** SHA-256, SHA-384, AES-128, and P-384 exist in duplicate forms across `lw_crypto*.c` and `lw_dtls_*.c`, increasing maintenance drift risk.
4. **Offline-Mode Defaults & Structural Login Parsing (`CRYPTO-04`):** Checked-in `config/config.yml` binds `0.0.0.0` with `java.onlineMode: false` and `bedrock.authDisabled: true`; Bedrock online root-key chain enforcement must be verified end-to-end when `authDisabled: false`.
5. **Unverified Compiler Side-Channels & Missing Sanitizer/Fuzz Gates (`CRYPTO-05`):** No ASan/UBSan/TSan, dedicated crypto fuzzing, assembly inspection, or `dudect` timing evidence has been executed yet.
6. **Legacy Protocol Strength Ceiling (`CRYPTO-06`):** RSA-1024, SHA-1, unauthenticated AES-128-CFB8 (Java), and 64-bit truncated SHA-256 MAC (Bedrock) are permanently constrained by upstream Minecraft protocol specifications.
