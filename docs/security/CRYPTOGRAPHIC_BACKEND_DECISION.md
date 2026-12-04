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
| **Current In-Tree C99 (`src/native/lw_crypto*.c`)** | Project-native | Complete (100% protocol-tailored) | Native (`src/lw.build`, zero external deps) | Zero heap on hot path; ~3,683 LOC total | **Interim baseline only.** Hardened with `lw_crypto_ct.h` (`lw_secure_zero`, `lw_ct_*`, `lw_call_once`, `lw_os_csprng_fill`), but lacks independent cryptographic review, uses table-based GHASH, and duplicates SHA-256/SHA-384/AES-128/P-384 across files. |

## 4. Current Decision & Next Migration Gate

- **Active Backend (Current Snapshot `af2406a`):** Hardened in-tree C99 implementation (`src/native/lw_crypto_ct.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`).
- **Recommended Target Backend (Next Migration Phase):** **mbed TLS (Apache-2.0)** behind a minimal native adapter (`lw_crypto_backend.c`), phased incrementally per `plan/Crypto-Changer.md` §8 (Phase 3–5):
  1. Deduplicate in-tree primitives and replace table-based GHASH (`CRYPTO-02`, `CRYPTO-03`).
  2. Vendor/link mbed TLS via `src/lw.build` with custom bounded allocator hooks and verify Windows + Linux builds.
  3. Migrate CSPRNG, hashing/HMAC/PRF, AES-CFB8/CTR/GCM, P-384 ECDH/ECDSA, RSA-1024, and X.509 DER incrementally against independent NIST/RFC KATs and live Java 26.3 / NetherNet DTLS 1.2 tests.
- **Explicitly Unverified Claims:** No mbed TLS proof-of-concept benchmark or binary-size measurement has been executed in this repository yet; those measurements are mandatory before switching production builds.
