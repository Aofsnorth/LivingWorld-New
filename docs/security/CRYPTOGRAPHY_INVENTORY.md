# LivingWorld-New Cryptography Inventory

- **Repository Snapshot:** `af2406a` (`LivingWorld-New`)
- **Last Verified:** `2026-12-05`
- **Build Configuration:** `src/lw.build` — portable C99 native sidecar (`c_libs_windows = ["ws2_32"]`, `c_libs_linux = ["m", "pthread", "dl"]`; zero external cryptographic libraries linked).
- **Note on Paths:** There is no `src/crypto/` directory in this repository. All native cryptographic primitives reside in `src/native/`, and all Goose FFI wrappers reside in `src/core/auth/`.

## 1. Source File Inventory

| File | LOC | Role | Shared CT Header | `lw_secure_zero` Calls |
| :--- | ---: | :--- | :---: | ---: |
| `src/native/lw_crypto_ct.h` | 220 | Secure zeroization, constant-time bit/select/copy/memeq helpers, `lw_call_once`, fail-closed OS CSPRNG (`lw_os_csprng_fill`) | Self | 4 |
| `src/native/lw_crypto.c` | 691 | MD5, SHA-1 (incl. Minecraft signed-hex), streaming SHA-256 + Bedrock 8-byte MAC, SHA-384, AES-128-CFB8, AES-256-CTR, Base64/Base64URL | Yes | 35 |
| `src/native/lw_crypto_asym.c` | 1,155 | Portable 32-bit limb BigInt/Montgomery engine, NIST P-384 ECDH & ECDSA ES384, SPKI DER, RSA-1024 keygen & PKCS#1 v1.5 | Yes | 82 |
| `src/native/lw_dtls_crypto.c` | 834 | `lw_random_bytes`, Castagnoli CRC-32C (SCTP), streaming SHA-256, HMAC-SHA256, TLS 1.2 PRF (`P_SHA256`), AES-128-GCM, DTLS 1.2 record encrypt/decrypt | Yes | 38 |
| `src/native/lw_dtls_x509.c` | 783 | ASN.1 DER ECDSA P-384 signature encoding, self-contained SHA-384 & P-384 ECDSA sign, X.509 v3 self-signed P-384 DER certificate | Yes | 68 |
| `src/core/auth/crypto.goose` | 239 | Goose FFI bindings & wrappers for `lw_crypto.c` and `lw_crypto_asym.c` | N/A | 0 |
| `src/core/auth/dtls_crypto.goose` | 19 | Goose FFI bindings for `lw_dtls_crypto.c` and `lw_dtls_x509.c` | N/A | 0 |
| `src/core/auth/bedrock.goose` | 490 | Bedrock Login JWT structural parser (`parse_bedrock_login_payload_with_cape`) and ES384 signature/chain verifiers (`verify_bedrock_jwt_es384`, `verify_bedrock_certificate_chain_es384`, `verify_bedrock_client_data_es384`) | N/A | 0 |

## 2. Primitive-by-Primitive Inventory

| Component | Native Implementation | Goose Wrapper (`src/core/auth/`) | Production Callers (`src/`) | Existing Tests | Protocol / Use Case |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **OS CSPRNG** | `lw_os_csprng_fill` (`lw_crypto_ct.h`), `lw_random_bytes` (`lw_dtls_crypto.c`), `lw_csprng_fill` (`lw_crypto_asym.c`) | `dtls_crypto.goose` (`random_bytes`) | `protocol/bedrock/nethernet.goose`, `nethernet/dtls_handshake.goose`, `nethernet/signaling.goose`, internal keygen/nonces in `lw_crypto_asym.c` & `lw_dtls_x509.c` | `tests/test_core.goose`, `tests/test_area02_bedrock_protocol.goose` | DTLS randoms, ephemeral keys, ECDSA nonces, RSA primes/padding, NetherNet ICE/SCTP nonces |
| **Secure Zeroization & CT Primitives** | `lw_secure_zero`, `lw_ct_memeq`, `lw_ct_select_u32/u8`, `lw_ct_cond_copy_u32`, `lw_ct_cond_swap_u32`, `lw_call_once` (`lw_crypto_ct.h`) | Internal to native C layer | Used across `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c` | Indirect via `tests/test_core.goose` | Secret clearing, CT scalar mul/padding/tag checks, thread-safe init |
| **MD5** | `lw_md5` (`lw_crypto.c`) | `crypto.goose` | Offline player UUIDv3 derivation (`OfflinePlayer:<name>`) | `tests/test_core.goose` (`test_md5_and_offline_uuid`), `tests/test_entity.goose` | Minecraft Java offline UUID compatibility (non-cryptographic) |
| **SHA-1** | `lw_sha1_digest`, `lw_sha1_hex`, `lw_mc_sha1_hex` (`lw_crypto.c`) | `crypto.goose` (`sha1_hex`, `mc_sha1_hex`) | `protocol/resourcepack_auto.goose` (`sha1_hex`); Java online-mode server hash helper | `tests/test_core.goose` (`test_online_crypto_and_auth`) | Java 26.3 Protocol 777 Mojang `hasJoined` server hash & resource-pack hash (protocol-mandated) |
| **SHA-256** | `lw_sha256_raw` / `lw_bedrock_mac` (`lw_crypto.c`); duplicated `dtls_sha256_*` (`lw_dtls_crypto.c`) | `crypto.goose` (`sha256_raw`, `bedrock_mac`) | `protocol/java/respawn.goose`, `protocol/resourcepack_archive.goose`, `nethernet/dtls.goose`, `nethernet/dtls_dispatch.goose`, `nethernet/signaling.goose` | `tests/test_core.goose` (`test_crypto_and_crc`, `test_aes256_ctr_and_bedrock_mac`), `tests/test_security_fault_injection.goose` | Java seed hash, resource-pack integrity, Bedrock packet MAC, DTLS transcript & X.509 fingerprint |
| **SHA-384** | `lw_sha384_bytes` / `lw_sha384_raw` (`lw_crypto.c`); duplicated in `lw_dtls_x509.c` | `crypto.goose` | `lw_crypto_asym.c` (ES384 sign/verify), `lw_dtls_x509.c` (X.509 TBS hash) | `tests/test_core.goose` (`test_p384_ecdh_es384_and_rsa1024`) | Bedrock 26.66 ES384 JWTs & DTLS P-384 X.509 certificates |
| **AES-128-CFB8** | `lw_aes128_cfb8_crypt` with `lw_aes_sbox_ct` (`lw_crypto.c`) | `crypto.goose` | Java online-mode TCP stream encryption wrapper | `tests/test_core.goose` (`test_online_crypto_and_auth`) | Java 26.3 Protocol 777 stream encryption (protocol-mandated) |
| **AES-256-CTR & Bedrock MAC** | `lw_aes256_ctr_xor`, `lw_aes256_ctr_xor_at`, `lw_bedrock_mac` (`lw_crypto.c`) | `crypto.goose` | Bedrock encrypted batch transport wrapper | `tests/test_core.goose` (`test_aes256_ctr_and_bedrock_mac`) | Bedrock 26.66 Protocol 2225 transport encryption + 8-byte SHA-256 trailer MAC |
| **AES-128-GCM & DTLS 1.2 Records** | `lw_aes128_gcm_encrypt/decrypt`, `lw_dtls12_record_encrypt/decrypt` with `dtls_aes_sbox_ct` & `dtls_ghash_*` (`lw_dtls_crypto.c`) | `dtls_crypto.goose` (`aes128_gcm_encrypt`, `aes128_gcm_decrypt`) | `protocol/bedrock/nethernet/dtls.goose` | `tests/test_core.goose` (`test_crc32c_and_dtls_gcm`), `tests/test_area02_bedrock_protocol.goose` | NetherNet DTLS 1.2 AEAD record protection (`TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`) |
| **HMAC-SHA256 & TLS 1.2 PRF** | `lw_hmac_sha256`, `lw_tls12_prf_sha256` (`lw_dtls_crypto.c`) | `dtls_crypto.goose` (`hmac_sha256`, `tls12_prf_sha256`) | `nethernet/dtls.goose`, `nethernet/dtls_dispatch.goose`, `nethernet/dtls_handshake.goose` | `tests/test_core.goose`, `tests/test_area02_bedrock_protocol.goose` | DTLS 1.2 master secret, key block, `verify_data`, and STUN `MESSAGE-INTEGRITY` |
| **NIST P-384 ECDH & ECDSA (ES384)** | `lw_p384_keygen`, `lw_p384_shared_secret`, `lw_p384_sign_es384`, `lw_p384_verify_es384`, `lw_p384_pub_to_spki`, `lw_p384_spki_to_pub` (`lw_crypto_asym.c`); duplicated sign path in `lw_dtls_x509.c` | `crypto.goose`, `bedrock.goose` (`verify_bedrock_*_es384`) | `nethernet/dtls_handshake.goose`, `nethernet/signaling.goose`, `core/auth/bedrock.goose` | `tests/test_core.goose` (`test_p384_ecdh_es384_and_rsa1024`), `tools/difftest/nethernet_smoke.py` | Bedrock 26.66 ES384 JWTs, NetherNet SDP detached JWS, DTLS 1.2 ECDHE key exchange & ServerKeyExchange |
| **RSA-1024 (PKCS#1 v1.5 & SPKI DER)** | `lw_rsa1024_keygen`, `lw_rsa1024_pkcs1_encrypt`, `lw_rsa1024_pkcs1_decrypt` (`lw_crypto_asym.c`) | `crypto.goose` | Java online-mode handshake keypair & shared-secret decryption wrapper | `tests/test_core.goose` (`test_p384_ecdh_es384_and_rsa1024`) | Java 26.3 Protocol 777 legacy login handshake (protocol-mandated) |
| **X.509 v3 DER & ECDSA DER Sig** | `lw_p384_raw_to_der_sig`, `lw_p384_self_signed_cert_der` (`lw_dtls_x509.c`) | `dtls_crypto.goose` | `nethernet/signaling.goose`, `nethernet/dtls_handshake.goose` | `tests/test_area02_bedrock_protocol.goose`, `tools/difftest/nethernet_smoke.py` | NetherNet DTLS 1.2 self-signed P-384 certificate & ASN.1 DER signatures |
| **Base64 / Base64URL** | `lw_base64url_decode`, `lw_base64url_encode`, `lw_base64_std_encode` (`lw_crypto.c`) | `crypto.goose` | `nethernet/signaling.goose`, `core/auth/bedrock.goose` | `tests/test_core.goose` | Bedrock JWTs, SPKI keys, NetherNet detached JWS |
| **CRC-32C (Non-Cryptographic)** | `lw_crc32c`, `lw_crc32c_sctp_packet` (`lw_dtls_crypto.c`) | `dtls_crypto.goose` | `protocol/bedrock/nethernet/sctp.goose` | `tests/test_core.goose` (`test_crc32c_and_dtls_gcm`) | RFC 4960 SCTP packet checksum (integrity only, not cryptographic) |

## 3. External Dependencies

- **Cryptographic Libraries Linked:** None (`src/lw.build` links only `ws2_32` on Windows and `m`, `pthread`, `dl` on Linux; Windows CSPRNG dynamically resolves `BCryptGenRandom` from `bcrypt.dll` with `SystemFunction036` fallback from `advapi32.dll` inside `lw_crypto_ct.h`).
- **Prebuilt Non-Crypto Native Artifact:** `src/native/steel_bridge.dll` (worldgen FFI, tracked separately in `docs/security/DEPENDENCY_AUDIT.md`).
