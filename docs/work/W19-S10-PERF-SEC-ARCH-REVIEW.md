# Work Package W19-S10: Performance, Security, Architecture & Independent Review

- **Work-Package ID:** `W19-S10` (`W19-S10-A01` .. `W19-S10-A10`)
- **Owner:** Squad 10 — Performance, Security, Architecture & Independent Review
- **Baseline Revision:** `be4614c` (`main`)
- **Branch / Worktree:** `wp/w19-s10-perf-sec-arch` (`.cache/wt_w19/W19-S10`)
- **Owned Files (Area 15 — 9 files, ports `29000-29999`):** `src/entity/spatial.goose` (5 LOC), `src/entity/spatial_grid.goose` (168 LOC), `src/entity/spatial_push.goose` (461 LOC), `src/server/server.goose` (386 LOC), `src/server/server_loop.goose` (205 LOC), `src/server/tick_players.goose` (391 LOC), `src/server/tick_state.goose` (146 LOC), `src/server/tick_world.goose` (309 LOC), `src/server/tui.goose` (441 LOC). All 9 owned files are `<= 500` LOC.
- **Non-Owned Files:** All Squad 1–9 implementation files (`src/native/*`, `src/protocol/*`, `src/world/*`, `src/command/*`, `src/entity/mob/*`, etc.) — audited read-only; findings issued as ICRs/recommendations without cross-owner edits.

## 1. Performance Baseline & Gate Audit (A01–A05)

- **Exclusive-Slot Baseline (`bench/RESULTS.md`, `docs/PERF_LOG.md`):**
  - `idle` (`21cac60`): mean `0.0700 ms`, p95 `0.1078 ms`, p99 `0.1406 ms`, max `0.1940 ms`, `20.0004` TPS, `0` ticks `>50 ms`, Peak RSS `9.62 MiB`.
  - `bots20` (`21cac60` vs `30d9805`): mean `0.7591 ms` (up from `0.6649 ms` on `30d9805`, `+14.2%`), p95 `1.0532 ms`, p99 `1.2454 ms`, max `3.8283 ms`, `19.9994` TPS, `0` ticks `>50 ms`, Peak RSS `16.62 MiB`.
  - `bots100` (`30d9805`): mean `11.4151 ms`, p95 `13.0732 ms`, p99 `14.0327 ms`, max `19.8874 ms`, `20.0103` TPS, `0` ticks `>50 ms`, Peak RSS `33.29 MiB`.
  - `bots300` (`30d9805`): mean `21.4675 ms`, p95 `26.7066 ms`, p99 `30.7881 ms`, max `33.9557 ms`, `20.0002` TPS, `0` ticks `>50 ms`, Peak RSS `73.40 MiB`.
  - `chunkgen` (`ca6951b`): mean `1.4278 ms`, p95 `4.5344 ms`, max `5.9320 ms`, `19.9983` TPS, `0` ticks `>50 ms`, Peak RSS `186.82 MiB`.
  - 1-Hour Soak (`e0b2bc8`, `bench_soak.py`, 4 bots, `3600.219s`): **PASS** (`72,002` ticks, mean `0.3742 ms`, p95 `0.5943 ms`, max `13.9741 ms`, `0` ticks `>50 ms`, flat RSS `12.793 -> 9.879 MiB`).
- **Open Performance Items on `be4614c`:**
  1. No fresh exclusive-slot `bench_mspt.py` run has been executed on `be4614c` yet (deferred during concurrent Wave 19 swarm to respect the exclusive-slot host policy).
  2. `bots20` mean (`0.7591 ms` on `21cac60`) regressed `+14.2%` vs `30d9805` (`0.6649 ms`) and remains above the `0.50 ms` Vanilla Java `26.3` target; requires exclusive A/B/B/A attribution after Wave 19 integration.

## 2. Native C99 FFI & Memory Safety Audit (A06)

- **Scope:** 6 manual C99 files (`7,316` LOC: `lw_crypto.c` 626, `lw_crypto_asym.c` 1,038, `lw_dtls_crypto.c` 1,454, `lw_net.c` 1,339, `lw_net_transport.c` 1,479, `lw_steel_bridge.c` 1,380) + 3 generated data tables wired in `src/lw.build`.
- **Findings:**
  - **PASS — Zero unsafe libc calls:** `0` occurrences of `strcpy`, `strcat`, `sprintf`, `vsprintf`, `gets`, `scanf`, `sscanf`, `atoi`, `atol`, `system`, `popen`, or `alloca` across all 6 manual C99 files.
  - **PASS — Bounded heap allocations (6 total):**
    - `lw_net.c:258` (`lw_ob_reserve`): checks `extra < 0 || ob->len > ob->max_out - extra`, caps `ncap <= ob->max_out`, checks `if (!p) return false`.
    - `lw_net.c:1252,1288,1289,1291` (PNG/IDAT): caps `idat_len + clen <= 524288` and `width/height <= 256`, checks all `realloc`/`calloc` return pointers and frees on error paths.
    - `lw_net_transport.c:1232`: caps `headers.len <= 8192`, checks `if (whdrs)`, frees unconditionally.
  - **Low-severity hygiene note:** 5 of 6 manual C99 files exceed `1,000` LOC (up to `1,479` LOC in `lw_net_transport.c`) and remain tracked refactor candidates for Squad 1.

## 3. Protocol Parser Security Audit (A07)

- **Verified Controls:**
  - `src/protocol/codec.goose`: `read_i32` caps VarInt at 5 bytes, `read_i64` caps VarLong at 10 bytes, `read_string` validates `0 <= slen <= max_len` and `at + vn + slen <= data.len` without panicking or allocating.
  - `src/protocol/nbt/dom.goose` & `decode.goose`: enforces `MAX_NESTING_DEPTH = 512` and `MAX_STRING_LEN = 65535`.
  - `src/protocol/java/poll.goose`: enforces `MAX_PACKETS_PER_TICK = 256`, `RX_BUF_CAP = 32768`, and `plen > 0 && plen <= 32768`, disconnecting on malformed VarInt length (`>= 5` bytes) or invalid `plen`.
- **Actionable Security / Parity Findings (ICR for Squad 8 — `src/protocol/java/poll.goose:350-368`):**
  1. Compressed frame `data_len` is checked only for `data_len > 0` without enforcing a maximum uncompressed length cap (Vanilla Java 26.3 `MAXIMUM_UNCOMPRESSED_LENGTH = 8,388,608` bytes) or verifying `data_len >= c.compression_threshold` when compressed.
  2. After `net::zlib_decompress(raw_frame[dvn..], g_rx_decomp)`, `g_rx_decomp.len` is not validated against declared `data_len`, and malformed compressed frames (`!dok`, `data_len < 0`, or failed inflate) are silently ignored rather than disconnecting the peer.

## 4. Architecture DAG, Ownership & Codebase Health Audit (A08–A09)

- **Automated Checks on `be4614c`:**
  - `python -X utf8 tools/cli/check_deps.py`: **PASS** (`397` `.goose` files, `2,150` internal import edges, `0` layer/edition/lw.build violations, `0` import cycles).
  - `python -X utf8 tools/codegen/gen_indexes.py --check`: **PASS** (`461` `.goose` files, `sha256=8d60db324a66`).
  - `python -X utf8 tools/cli/wp_status.py --check-ownership`: **PASS** (`407/407` tracked source files mapped, `0` orphans, `0` duplicates, `0` stale).
- **File Geometry Drift vs Stale `docs/CODEBASE_HEALTH.md` (at `32e043f`):**
  - Hard `2,000` LOC cap: **100% Compliant (`0` files `> 2,000` LOC)**.
  - Files `801–2,000` LOC: increased from `2` to **`5`**:
    - `src/command/recipe_book_data_a.goose` (`1,112` LOC — official Vanilla 26.3 Recipe Registry table part A)
    - `src/command/recipe_book_data_b.goose` (`1,106` LOC — official Vanilla 26.3 Recipe Registry table part B)
    - `src/world/chunk_sections.goose` (`902` LOC)
    - `src/entity/mob/registry.goose` (`856` LOC — newly crossed `800` LOC)
    - `src/command/cmd_parity_world.goose` (`848` LOC)
  - Files `501–800` LOC: increased from `31` to **`34`**.
  - Stale header count in `docs/OWNERSHIP.md` prose (`391 files total` vs actual `407` mapped).
  - Recommended Squad 1/A10 doc sync: refresh `docs/CODEBASE_HEALTH.md` and `docs/OWNERSHIP.md` header to `be4614c`.

## 5. Independent Verification Gate & Release Readiness (A10)

- `goose format --check src tests tools livingworld.goose`: **PASS** (exit `0`).
- `goose check livingworld.goose`: **PASS** (exit `0`).
- `goose check tests/run_tests.goose`: **PASS** (exit `0`).
- `goose run tests/run_tests.goose` & `goose build`: timed out under synchronous RPC limit during heavy concurrent host contention; schedule in the Prime Orchestrator's exclusive integration slot after Wave 19 branches merge.
- **Dirty Root Repo Note:** `D:\LivingWorld-New` has uncommitted local edits (`config/ops.txt`, `src/entity/*`, `src/protocol/*`, `src/server/*`, `tests/test_area08_mobs.goose`, `tests/test_area10_player.goose`); preserved untouched per isolation rules.
