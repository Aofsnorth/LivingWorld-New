# LivingWorld-New Cryptographic Backend Decision

- **Repository Snapshot:** `af2406a` (`LivingWorld-New`)
- **Last Verified:** `2026-12-05`
- **Current Production Status:** **In-tree hardened C99 implementation** (`src/native/lw_crypto_ct.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`) remains active in `src/lw.build`. No external cryptographic library has been integrated yet.

## 1. Requirements & Architectural Constraints

Any candidate cryptographic backend for LivingWorld-New must satisfy:
1. **Exact Protocol Coverage:** SHA-1 (Minecraft signed-hex), SHA-256, SHA-384, HMAC-SHA256, TLS 1.2 PRF (`P_SHA256`), AES-128-CFB8, AES-256-CTR, AES-128-GCM, NIST P-384 (`secp384r1`) ECDH & ECDSA (raw `R || S` and ASN.1 DER), RSA-1024 keygen & PKCS#1 v1.5 encrypt/decrypt, X.509 v3 self-signed P-384 DER generation, and fail-closed OS CSPRNG.
2. **Toolchain & Build Constraints:** Compiles cleanly via `src/lw.build` on Windows (MinGW/MSVC) and Linux/macOS (GCC/Clang) with predictable C99 FFI boundaries to Goose (`src/core/auth/*.goose`).
3. **Memory & Runtime Constraints:** Bounded memory usage with zero unbounded per-packet heap churn on the 20 Hz simulation/network hot path.
4. **License Compatibility:** Permissive or compatible open-source license without GPL copyleft conflicts.

## 2. Evaluation of Sorin

Per `plan/Crypto-Changer.md` §5, **Sorin** was designated as the first candidate to investigate.
- **Finding (Unresolved Identity):** The LivingWorld-New repository contains **no references, source URL, version pin, API specification, or vendored code** identifying which software project or library "Sorin" refers to.
- **Decision:** **NOT SELECTED (Blocked on unverified identity).** Per project evidence rules (`AGENTS.md`, `plan/Crypto-Changer.md` §5 & §17), Sorin's identity, API, security history, and license cannot be fabricated. Sorin cannot be adopted unless an exact upstream repository, maintained release, and independent security record are explicitly supplied and verified.

## 3. Alternative Library Comparison

| Candidate | License | Required Primitive Coverage | C99 / Goose FFI Fit | Memory & Footprint | Key Trade-offs |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **mbed TLS (3.x / TF-PSA-Crypto)** | Apache-2.0 or GPL-2.0+ (dual) | Complete: SHA-1/256/384, HMAC, AES-CFB8/CTR/GCM, P-384 ECDH/ECDSA, RSA-1024 PKCS#1 v1.5, X.509 v3 DER, CTR_DRBG/OS entropy | High — clean C99 API, single static library or source-vendored build | Small footprint; supports custom allocators (`mbedtls_platform_set_calloc_free`) and stack-allocated symmetric contexts | **Recommended migration target** for `src/lw.build`; preserves permissive Apache-2.0 licensing and cross-platform Windows/Linux builds without CMake/Perl assembly build chains. |
| **OpenSSL (3.x)** | Apache-2.0 | Complete (RSA-1024 requires non-FIPS / default provider with lowered `SECLEVEL` where applicable) | Medium — large C API (`EVP_*`), heavier build system (Perl + platform asm) | Larger binary footprint and internal heap allocations per `EVP_*_CTX` | Strongest hardware acceleration (`AES-NI`, `PCLMULQDQ`), but heavier Windows/MinGW static-linking and build-system complexity. |
| **BoringSSL** | ISC / OpenSSL-style | Complete (except legacy RSA-1024 keygen/restrictions require careful verification) | Low-Medium — C++ / CMake / Ninja build; no stable versioned release cadence | Medium-large; designed for vendoring at HEAD | Excellent constant-time & assembly quality, but lack of stable release tags increases maintenance burden for `lw.build`. |
| **wolfSSL** | GPLv2 (or commercial) | Complete | High — C99 API, small footprint | Small footprint | **Rejected for default OSS builds** due to GPLv2 copyleft licensing (commercial license required for non-GPL use). |
| **Current In-Tree C99 (`src/native/lw_crypto*.c`)** | Project-native | Complete (100% protocol-tailored) | Native (`src/lw.build`, zero external deps) | Zero heap on hot path; ~3,683 LOC total | **Interim baseline only.** Hardened with `lw_crypto_ct.h`, tableless constant-time GHASH (`CRYPTO-02`), deduplicated P-384/SHA-384 (`CRYPTO-03`), fail-closed Bedrock ES384 chain pinning (`CRYPTO-04`), and RSA-1024 blinding (`CRYPTO-06`), but lacks independent third-party audit (`CRYPTO-01`) and sanitizer/dudect validation (`CRYPTO-05`). |

## 4. `src/native/lw_crypto_backend.h` Contract

`src/native/lw_crypto_backend.h` defines the compile-time backend selection boundary and canonical C99 FFI prototypes so a future vendored `third_party/mbedtls` backend can drop in behind `-DLW_CRYPTO_BACKEND_MBEDTLS=1` without changing any Goose FFI signatures in `src/core/auth/*.goose`:

- **Selection Macros:** `LW_CRYPTO_BACKEND_IN_TREE` (default `1`) and `LW_CRYPTO_BACKEND_MBEDTLS` (default `0`), with compile-time mutual-exclusion `#error` guards and `LW_CRYPTO_BACKEND_NAME`.
- **Capability Macros:** `LW_CRYPTO_CAP_SHA1`, `LW_CRYPTO_CAP_SHA256`, `LW_CRYPTO_CAP_SHA384`, `LW_CRYPTO_CAP_HMAC_SHA256`, `LW_CRYPTO_CAP_TLS12_PRF`, `LW_CRYPTO_CAP_AES128_CFB8`, `LW_CRYPTO_CAP_AES256_CTR`, `LW_CRYPTO_CAP_AES128_GCM`, `LW_CRYPTO_CAP_P384_ECDH`, `LW_CRYPTO_CAP_P384_ES384`, `LW_CRYPTO_CAP_RSA1024_PKCS1`, `LW_CRYPTO_CAP_X509_P384_DER`, `LW_CRYPTO_CAP_OS_CSPRNG`, and `LW_CRYPTO_CAP_ALL_REQUIRED`.
- **Canonical FFI Surface:** Declares all 26 exported C99 symbols across `lw_crypto.c`, `lw_dtls_crypto.c`, `lw_crypto_asym.c`, and `lw_dtls_x509.c` (`lw_sha1_hex` through `lw_p384_self_signed_cert_der`).

## 5. `CRYPTO-01`..`CRYPTO-06` Status Summary

| ID | Status | Summary |
| :--- | :--- | :--- |
| **CRYPTO-01** | **OPEN (Adapter Header Ready)** | Production still uses in-tree C99; `src/native/lw_crypto_backend.h` establishes the `-DLW_CRYPTO_BACKEND_MBEDTLS=1` swap boundary awaiting vendored `third_party/mbedtls`. |
| **CRYPTO-02** | **RESOLVED** | Replaced 4-bit Shoup GHASH table in `src/native/lw_dtls_crypto.c` with branchless, tableless 128-step bit-serial NIST SP 800-38D §6.3 GF(2^128) multiply (`157/157` KATs PASS). |
| **CRYPTO-03** | **RESOLVED (P-384 & SHA-384)** | Deduplicated `src/native/lw_dtls_x509.c` to call canonical `lw_sha384_bytes` and `lw_p384_sign_es384_raw` (`157/157` KATs PASS). |
| **CRYPTO-04** | **RESOLVED** | Enforced fail-closed Bedrock ES384 certificate chain + Mojang root SPKI pinning + ClientData verification in `src/protocol/bedrock/handshake.goose` (`tests/test_area02_bedrock_protocol.goose`). |
| **CRYPTO-05** | **OPEN** | C sanitizer (ASan/UBSan/TSan), dedicated libFuzzer/AFL crypto harnesses, and `dudect`/assembly timing audits remain pending. |
| **CRYPTO-06** | **RESOLVED (Hardened)** | Added multiplicative RSA-1024 blinding and CT PKCS#1 v1.5 unpadding in `src/native/lw_crypto_asym.c` (`tests/c/test_rsa_blinding.c` `51/51` PASS). |

## 6. Vendoring Checklist (`third_party/mbedtls`, Apache-2.0)

Before flipping `-DLW_CRYPTO_BACKEND_MBEDTLS=1` in production builds:
1. **Pin & Vendor Release:** Vendor an official tagged Apache-2.0 `mbedtls` release under `third_party/mbedtls/` with recorded upstream tag, commit SHA, SHA-256 tarball checksum, and `LICENSE` file.
2. **Minimal Config Header:** Add `third_party/mbedtls/lw_mbedtls_config.h` enabling only required modules (SHA-1/256/384, HMAC, AES-CFB8/CTR/GCM, ECP P-384, ECDSA, ECDH, RSA-1024 PKCS#1 v1.5, X.509 CRT write, OS entropy / CTR_DRBG) and disabling unused TLS/network stacks.
3. **Adapter & `src/lw.build` Integration:** Implement `src/native/lw_crypto_mbedtls.c` conforming to `src/native/lw_crypto_backend.h` with bounded allocator hooks (`mbedtls_platform_set_calloc_free`) and wire conditional compilation in `src/lw.build`.
4. **Verification Gates:** Pass `tests/c/test_lw_crypto_kat.c`, `tests/c/test_rsa_blinding.c`, `goose run tests/run_tests.goose`, `tests/test_area02_bedrock_protocol.goose`, `tools/difftest/nethernet_smoke.py`, and controlled A/B/B/A MSPT + binary-size benchmarks on both Windows and Linux.

## 7. Current Decision & Next Migration Gate

- **Active Backend (Current Snapshot `af2406a`):** Hardened in-tree C99 implementation (`src/native/lw_crypto_ct.h`, `lw_crypto_backend.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`).
- **Recommended Target Backend (Next Migration Phase):** **mbed TLS (Apache-2.0)** behind `src/native/lw_crypto_backend.h` (`-DLW_CRYPTO_BACKEND_MBEDTLS=1`), phased per `plan/Crypto-Changer.md` §8 (Phase 3–5).
- **Explicitly Unverified Claims:** No mbed TLS proof-of-concept benchmark or binary-size measurement has been executed in this repository yet; those measurements are mandatory before switching production builds.
