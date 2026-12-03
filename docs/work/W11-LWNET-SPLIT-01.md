# W11-LWNET-SPLIT-01 — Split `src/native/lw_net.c` Below 2,000 LOC Ceiling (Close ICR-HYG-1)

- **Status:** DONE
- **Branch:** `wp/w11-lwnet-split-01`
- **Closes:** `ICR-HYG-1` (P1) from `docs/work/W10-HYGIENE-AUDIT-01.md`
- **Owned Paths:** `src/native/lw_net.c`, `src/native/lw_net_transport.c`, `src/lw.build`, `docs/OWNERSHIP.md`, `docs/work/W11-LWNET-SPLIT-01.md`

## 1. Summary of Changes

Split hand-written `src/native/lw_net.c` (`2,296` LOC) into two cohesive, self-contained C99 native shim translation units with zero FFI signature changes, zero shared internal headers, and zero behavior regressions:

- **`src/native/lw_net.c` (`1,339` LOC)**: Portable compression and image codec primitives — Adler-32 (`lw_adler32`), RFC 1951 raw DEFLATE & RFC 1950 zlib (`lw_flate_compress`, `lw_flate_decompress`, `lw_zlib_compress`, `lw_zlib_decompress`, `lw_zlib_wrap` with thread-local reusable deflate scratch preserved for `tools/bench/bench_net_codec.py`), and RGBA8888 PNG encode/decode (`lw_png_encode_rgba`, `lw_png_decode_rgba`).
- **`src/native/lw_net_transport.c` (`979` LOC)**: Transport, OS, hashing, and console primitives — signal/init/time (`lw_net_init`, `lw_stop_requested`, `lw_request_stop`, `lw_local_time_hms`), non-blocking TCP/UDP sockets & local IPv4 discovery (`lw_tcp_*`, `lw_sock_close`, `lw_udp_*`, `lw_local_ipv4`), IEEE CRC-32 & FIPS 180-4 SHA-256 (`lw_crc32`, `lw_sha256_hex`), dynamic WinHTTP HTTP/HTTPS client (`lw_http_request`), and non-blocking stdin / alt-screen TUI shim (`lw_stdin_readline`, `lw_tui_*`).
- **`src/lw.build`**: Registered `"native/lw_net_transport.c"` in `c_sources` alongside `"native/lw_net.c"`.
- **`docs/OWNERSHIP.md`**: Mapped `src/native/lw_net_transport.c` to `Squad 1: Foundation & Core (Area 00)` / `F2 / Native`.

## 2. Before / After LOC Audit (`src/native/*.c`, Hand-Written)

| File | Before LOC | After LOC | Delta | Status (`<= 2,000` ceiling / `< 1,400` target) |
| :--- | ---: | ---: | ---: | :--- |
| `src/native/lw_net.c` | `2,296` | `1,339` | `-957` | **PASS** (`< 1,400` target) |
| `src/native/lw_net_transport.c` | — | `979` | `+979` | **PASS** (`< 1,400` target) |
| `src/native/lw_crypto.c` | `1,640` | `1,640` | `0` | Unchanged (`<= 2,000`, P2) |
| `src/native/lw_dtls_crypto.c` | `1,158` | `1,158` | `0` | Unchanged (`< 1,400`) |
| `src/native/lw_steel_bridge.c` | `342` | `342` | `0` | Unchanged (`< 1,400`) |

All `5` hand-written `.c` files under `src/native/` are now strictly below the `2,000` LOC ceiling (`0` violations).

## 3. Validation Gate Results

| Gate | Command | Result | Observed Output |
| :--- | :--- | :---: | :--- |
| Ownership | `python -X utf8 tools/cli/wp_status.py --check-ownership` | **PASS** | `392` / `392` mapped — `0` orphans, `0` duplicates, `0` stale, `0` missing |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `383` `.goose` files (`2,191` edges) — `0` layer/edition/lw.build violations, `0` cycles |
| Codec Proxy | `python -X utf8 tools/bench/bench_net_codec.py` | **PASS** | `src/native/lw_net.c`: `per_call_fixed_malloc=393216 B (0 mallocs/call, reentrant=True)` |
| Type Check | `goose check livingworld.goose` | **PASS** | Exit `0` |
| Native Build | `goose build livingworld.goose` | **PASS** | Built `livingworld.exe` (`6,562,816` bytes, MSVC 19.44.35229); deleted before commit |
| Test Suite | `goose run tests/run_tests.goose` | **PASS** | `9/9` suites passed (`test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`) — `=== ALL TESTS PASSED ===` |
