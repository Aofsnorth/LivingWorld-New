# W12-LWCRYPTO-SPLIT-01 — Split `src/native/lw_crypto.c` Below 1,200 LOC Target

- **Status:** DONE
- **Branch:** `wp/w12-lwcrypto-split-01`
- **Closes:** Optional P2 hygiene target from `docs/work/W10-HYGIENE-AUDIT-01.md` (`src/native/lw_crypto.c` `1,640` LOC)
- **Owned Paths:** `src/native/lw_crypto.c`, `src/native/lw_crypto_asym.c`, `src/lw.build`, `docs/OWNERSHIP.md`, `docs/work/W12-LWCRYPTO-SPLIT-01.md`

## 1. Summary of Changes

Split hand-written `src/native/lw_crypto.c` (`1,640` LOC) into two cohesive, self-contained C99 native shim translation units each strictly under `1,200` LOC (bringing every hand-written `.c` file under `src/native/` strictly below `1,400` LOC) with zero FFI signature changes and zero behavior regressions:

- **`src/native/lw_crypto.c` (`626` LOC)**: Hashing, symmetric encryption, and Base64 primitives — RFC 1321 MD5 (`lw_md5`), SHA-1 & Minecraft Signed-Hex (`lw_sha1_hex`, `lw_mc_sha1_hex`), FIPS 180-4 SHA-256 & Bedrock trailer MAC (`lw_sha256_raw`, `lw_bedrock_mac`), FIPS 180-4 SHA-384 (`lw_sha384_bytes`, `lw_sha384_raw`), FIPS-197 AES-128-CFB8 & AES-256-CTR (`lw_aes128_cfb8_crypt`, `lw_aes256_ctr_xor_at`, `lw_aes256_ctr_xor`), and RFC 4648 Base64/Base64URL (`lw_base64url_decode`, `lw_base64url_encode`, `lw_base64_std_encode`).
- **`src/native/lw_crypto_asym.c` (`1,038` LOC)**: Asymmetric public-key crypto primitives — OS CSPRNG (`lw_csprng_fill`), portable 32-bit limb BigInt & Montgomery modular arithmetic engine (`bn_*`), NIST P-384 (`secp384r1`) ECDH/ECDSA ES384/X.509 SPKI DER (`lw_p384_*`, referencing `extern void lw_sha384_bytes` from `lw_crypto.c`), and RSA-1024 keygen/SPKI DER/PKCS#1 v1.5 (`lw_rsa1024_*`).
- **`src/lw.build`**: Registered `"native/lw_crypto_asym.c"` in `c_sources` alongside `"native/lw_crypto.c"`.
- **`docs/OWNERSHIP.md`**: Mapped `src/native/lw_crypto_asym.c` to `Squad 1: Foundation & Core (Area 00)` / `F2 / Native`.

## 2. Before / After LOC Audit (`src/native/*.c`, Hand-Written)

| File | Before LOC | After LOC | Delta | Status (`< 1,400` target) |
| :--- | ---: | ---: | ---: | :--- |
| `src/native/lw_crypto.c` | `1,640` | `626` | `-1,014` | **PASS** (`< 1,200`) |
| `src/native/lw_crypto_asym.c` | — | `1,038` | `+1,038` | **PASS** (`< 1,200`) |
| `src/native/lw_net.c` | `1,339` | `1,339` | `0` | **PASS** (`< 1,400`) |
| `src/native/lw_net_transport.c` | `979` | `979` | `0` | **PASS** (`< 1,400`) |
| `src/native/lw_dtls_crypto.c` | `1,158` | `1,158` | `0` | **PASS** (`< 1,400`) |
| `src/native/lw_steel_bridge.c` | `342` | `342` | `0` | **PASS** (`< 1,400`) |

All `6` hand-written `.c` files under `src/native/` are now strictly under `1,400` LOC (max `1,339` LOC; `0` violations).

## 3. Validation Gate Results

| Gate | Command | Result | Observed Output |
| :--- | :--- | :---: | :--- |
| Ownership | `python -X utf8 tools/cli/wp_status.py --check-ownership` | **PASS** | `393` / `393` mapped — `0` orphans, `0` duplicates, `0` stale, `0` missing |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `383` `.goose` files (`2,191` edges) — `0` layer/edition/lw.build violations, `0` cycles |
| Type Check | `goose check livingworld.goose` | **PASS** | Exit `0` |
| Native Build | `goose build livingworld.goose` | **PASS** | Built `livingworld.exe` (`6,562,816` bytes, MSVC 19.44.35229); deleted before commit |
| Test Suite | `goose run tests/run_tests.goose` | **PASS** | `9/9` suites passed (`test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`) — `=== ALL TESTS PASSED ===` |
