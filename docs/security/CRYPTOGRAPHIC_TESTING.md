# LivingWorld-New Cryptographic Testing & Verification

- **Repository Snapshot:** `af2406a` (`LivingWorld-New`)
- **Last Verified:** `2026-12-05`

## 1. Existing Automated Cryptographic & Protocol Tests

| Suite / Tool | Covered Functions / Scenarios | Verification Scope | Status |
| :--- | :--- | :--- | :--- |
| `tests/test_core.goose` (via `tests/run_tests.goose`) | `test_md5_and_offline_uuid`, `test_online_crypto_and_auth`, `test_aes256_ctr_and_bedrock_mac`, `test_p384_ecdh_es384_and_rsa1024`, `test_crypto_and_crc`, `test_crc32c_and_dtls_gcm` | Unit tests and known-answer vectors for MD5, SHA-1 (`mc_sha1_hex`), SHA-256, SHA-384, AES-128-CFB8, AES-256-CTR + Bedrock 8-byte MAC, P-384 ECDH/ES384/SPKI, RSA-1024 PKCS#1 v1.5, Base64/Base64URL, CRC-32C, HMAC-SHA256, TLS 1.2 PRF, and AES-128-GCM. | **VERIFIED** (integrated in `goose run tests/run_tests.goose`) |
| `tests/test_area02_bedrock_protocol.goose` | `test_nethernet_dtls12_handshake_and_sctp_roundtrip`, `test_nethernet_stun_rebind_and_dtls_epoch_guard`, `test_nethernet_sctp_vtag_and_dtls_stun_hardening`, fail-closed Bedrock ES384 chain + Mojang root SPKI pinning + ClientData verification (`CRYPTO-04`) | In-process DTLS 1.2 handshake, P-384 ECDHE + ES384 ServerKeyExchange, X.509 DER generation, AES-128-GCM record roundtrip, epoch guard, STUN `MESSAGE-INTEGRITY` HMAC-SHA256, and fail-closed Bedrock login ES384 chain / root-SPKI / ClientData verification. | **VERIFIED** (standalone Goose suite) |
| `tests/c/test_rsa_blinding.c` | Multiplicative RSA-1024 blinding + CT PKCS#1 v1.5 unpadding (`src/native/lw_crypto_asym.c`, `CRYPTO-06`) | Standalone C99 verification of RSA-1024 multiplicative blinding, constant-time PKCS#1 v1.5 unpadding, and malformed-ciphertext rejection. | **VERIFIED** (`51/51` PASS) |
| `tests/c/bench_crypto_timing.c` | `dudect`-style Welch's t-test CT timing harness (`CRYPTO-05`) | Deterministic Welch's t-test constant-time verification for bit-serial GHASH (`|t|=0.387`), P-384 scalar multiplication (`|t|=1.580`), and RSA-1024 blinding (`|t|=0.438`). | **VERIFIED** (all `|t| < 4.5` PASS) |
| `tools/cli/test_crypto_native.py` | CI native C99 crypto runner (`unittest`) | Compiles & executes `test_lw_crypto_kat.c`, `test_rsa_blinding.c`, `fuzz_crypto_parsers.c`, and `bench_crypto_timing.c` under `py_tests:tools/cli`. | **VERIFIED** (integrated in `run_ci.py`) |
| `tests/test_security_fault_injection.goose` | `test_sha256_validation`, `test_path_traversal_rejection` | SHA-256 validation & negative fault-injection checks. | **VERIFIED** (standalone Goose suite) |
| `tools/difftest/nethernet_smoke.py` | Live `./livingworld.exe` NetherNet signaling + STUN smoke | Verifies `GET /v1/join`, TLS ClientHello fast-reject (`< 100 ms`), `POST /v1/join` SDP with P-384 ES384 detached JWS signature validation (checked independently in Python) matching SDP `sha-256` fingerprint, and UDP STUN Binding `0x0101` with `MESSAGE-INTEGRITY` + `FINGERPRINT`. | **VERIFIED** (live binary smoke) |
| `tools/difftest/bedrock_pack_lifecycle.py` | Live `./livingworld.exe` protocol-2225 resource-pack SHA-256 & transfer lifecycle | Verifies pack SHA-256 integrity, cancel/reconnect isolation, out-of-order chunk handling, and spawn completion. | **VERIFIED** (live binary smoke) |

## 2. Independent Known-Answer & Differential Testing Status

| Category | Required Standard / Reference | Current Status | Notes |
| :--- | :--- | :--- | :--- |
| **SHA-1 / SHA-256 / SHA-384** | FIPS 180-4 | **PARTIALLY VERIFIED** | Core test vectors exist in `tests/test_core.goose`; full multi-length boundary differential suite against independent OpenSSL/Python `hashlib` not yet automated as a standalone crypto gate. |
| **AES-128-CFB8 / AES-256-CTR / AES-128-GCM** | FIPS 197, NIST SP 800-38A, NIST SP 800-38D | **PARTIALLY VERIFIED** | Roundtrip, tampered-tag rejection, and core vectors in `tests/test_core.goose`; full NIST Wycheproof / CAVP vector suite (including empty AAD/plaintext, non-96-bit IV rejection, counter wrap boundaries) not yet integrated. |
| **P-384 ECDH & ECDSA (ES384)** | SEC 1, RFC 7515 / RFC 7518 | **VERIFIED (Handshake Chain & JWS) / PARTIAL (Wycheproof)** | End-to-end keygen/ECDH/ES384 roundtrips in `tests/test_core.goose`, fail-closed Bedrock ES384 certificate chain + Mojang root SPKI pinning + ClientData verification in `src/protocol/bedrock/handshake.goose` (`tests/test_area02_bedrock_protocol.goose`, `CRYPTO-04` **RESOLVED**), and independent Python ES384 verification of NetherNet SDP JWS in `tools/difftest/nethernet_smoke.py`; full Wycheproof invalid-curve/malformed-DER suite not yet automated. |
| **RSA-1024 PKCS#1 v1.5** | RFC 8017 | **VERIFIED (Blinding + CT Unpadding)** | Keygen and encrypt/decrypt roundtrip in `tests/test_core.goose`, plus multiplicative RSA-1024 blinding and constant-time PKCS#1 v1.5 unpadding in `src/native/lw_crypto_asym.c` verified by `tests/c/test_rsa_blinding.c` (**51/51 PASS**, `CRYPTO-06` **RESOLVED**). |
| **DTLS 1.2 & X.509 v3 DER** | RFC 5246, RFC 5288, RFC 6347, RFC 5280 | **PARTIALLY VERIFIED** | Local in-process DTLS 1.2 + live signaling/STUN smoke pass; live BDS `1.26.66.1` full gameplay oracle remains blocked by Xbox Live authentication (`docs/BLOCKERS.md`). |

## 3. Fuzzing, Sanitizers & Side-Channel Assessment

| Verification Area | Status | Honest Gap Summary |
| :--- | :--- | :--- |
| **AddressSanitizer / UBSan / TSan** | **NOT IMPLEMENTED** | No C sanitizer build target or CI job has been executed against `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, or `lw_dtls_x509.c` yet. |
| **Dedicated Cryptographic Fuzzing** | **NOT IMPLEMENTED** | `tests/test_parser_fuzz.goose` covers protocol/persistence parsers, not dedicated libFuzzer/AFL harnesses for DER, X.509, AES-GCM, RSA ciphertext, P-384 public keys, or JWT signatures. |
| **Side-Channel Assessment (`dudect` / ASM)** | **PARTIALLY VERIFIED (`CRYPTO-05` Timing Harness)** | Deterministic `dudect`-style Welch's t-test harness (`tests/c/bench_crypto_timing.c`, integrated via `tools/cli/test_crypto_native.py`) verifies constant-time behavior across bit-serial GHASH (`|t|=0.387`, `CRYPTO-02` resolved), P-384 (`|t|=1.580`), and RSA-1024 blinding (`|t|=0.438`). Compiler-generated assembly inspection remains a follow-up item. |
| **Controlled A/B/B/A Crypto Benchmarks** | **NOT IMPLEMENTED** | Required before and after any future backend migration (e.g., mbed TLS) per `plan/Crypto-Changer.md` §10. |

## 4. Required Next Verification Milestones

1. Add a standalone C test/sanitizer runner compiling `lw_crypto*.c` and `lw_dtls_*.c` under `-fsanitize=address,undefined` (and TSan for `lw_call_once` / `lw_os_csprng_fill`).
2. Add independent Wycheproof/NIST KAT and Python `cryptography`-backed differential tests covering valid, empty, boundary, and malformed inputs (tampered GCM tag/AAD, off-curve P-384 points, invalid DER/PKCS#1 v1.5 padding, invalid ES384 JWTs).
3. Run assembly inspection and `dudect` timing checks on secret-bearing paths after resolving `CRYPTO-02` (table-based GHASH).
