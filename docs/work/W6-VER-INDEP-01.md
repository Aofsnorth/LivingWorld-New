# W6-VER-INDEP-01 — Independent Clean-Checkout Audit (`c0cff80`)

- **Work Package**: `W6-VER-INDEP-01`
- **Audit Target**: `main` @ `c0cff8088a8de8d2cf29adeeb64f754bc8a4d894` (`c0cff80`)
- **Branch**: `wp/w6-ver-indep-01`
- **Date**: 2026-12-02
- **Scope**: Read-only clean-checkout verification of repository invariants, dependency DAG, generated indexes, legacy version bans, module line caps, `AGENTS.md` size, tracked binary/trace hygiene, and `docs/ARCHITECTURE.md` path accuracy.

---

## 1. Executive Summary

| # | Audit Check | Status | Exact Counts / Measurement |
| :-: | :--- | :---: | :--- |
| 1 | `tools/cli/check_deps.py --json` | **PASS** | `382` files scanned, `2,164` internal edges, `0` violations, `0` cycles |
| 2 | `tools/codegen/gen_indexes.py --check` | **PASS** | `433` `.goose` files indexed, `sha256=a99d6519c3a5` (up to date) |
| 3 | `old_version_grep` (`tools/cli/run_ci.py`) | **PASS** | `0` hits across `src/**/*.goose` and `livingworld.goose` |
| 4 | 2000-line module cap (`src/**/*.goose`) | **PASS** | `382` files scanned, `0` violations (`> 2000`), max = `620` lines |
| 5 | `AGENTS.md` byte size (`< 13,500` bytes) | **PASS** | `11,793` bytes (`1,707` bytes headroom; `111` lines) |
| 6 | Zero committed binaries / traces (`git ls-files`) | **PASS** | `793` tracked files, `0` binaries/NUL-byte files, `0` `.cache/`/`worlds/`, `0` Mojang assets/raw traces |
| 7 | `docs/ARCHITECTURE.md` path verification | **FAIL (2 discrepancies)** | `83 / 85` distinct path references verified; `2` missing (`tools/gen_registries.py` ×5, `src/native/steel_bridge.dll` ×2) |

Overall: **6 / 7 checks PASS cleanly; 1 check (`docs/ARCHITECTURE.md` path audit) flagged 2 concrete path discrepancies** (1 stale script path + 1 optional runtime DLL listed inside the `src/native/` diagram box). No code, build, or security blockers exist at `c0cff80`.

---

## 2. Detailed Audit Evidence

### 2.1 Layered DAG & Edition Isolation (`check_deps.py`)
Command:
```bash
python -X utf8 tools/cli/check_deps.py --json
```
Result (exit code `0`):
```json
{
  "ok": true,
  "root": "D:\\LivingWorld-New\\.cache\\wt_active\\W6-VER-INDEP-01",
  "files_scanned": 382,
  "internal_edges": 2164,
  "violations": [],
  "cycles": []
}
```
- **Verdict**: **PASS** (`0` layer violations, `0` import cycles).

---

### 2.2 Generated Module Index (`gen_indexes.py`)
Command:
```bash
python -X utf8 tools/codegen/gen_indexes.py --check
```
Result (exit code `0`):
```text
PASS: generated index up-to-date (433 .goose files, sha256=a99d6519c3a5)
```
- **Verdict**: **PASS** (`tools/codegen/generated_module_index.json` matches the `433` indexed `.goose` files).

---

### 2.3 Legacy Version Ban (`old_version_grep`)
Invoked `run_ci.check_old_versions(root)` directly from `tools/cli/run_ci.py` (regex: `(?:2193|26\.50|26\.51|26\.52|26_50|1\.26\.40|1\.26\.50|lw_br2193|v26-B)` across `src/**/*.goose` and `livingworld.goose`).

Result (exit code `0`):
```json
{
  "name": "old_version_grep",
  "ok": true,
  "returncode": 0,
  "duration_s": 0.21,
  "hits": []
}
```
- **Verdict**: **PASS** (`0` hits).

---

### 2.4 2000-Line Module Cap (`src/**/*.goose`)
Scanned all `382` `.goose` files under `src/`:
- **Files over 2,000 lines**: `0`
- **Maximum line count**: `620` lines (`src/world/persistence/chunks.goose`) — `31.0%` of the 2,000-line cap.

**Top 5 Largest `.goose` Files under `src/`**:

| Rank | Lines | Path |
| :-: | --: | :--- |
| 1 | 620 | `src/world/persistence/chunks.goose` |
| 2 | 498 | `src/protocol/bedrock_packets/entities_motion.goose` |
| 3 | 496 | `src/world/world/support_predicates.goose` |
| 4 | 494 | `src/entity/sound/blocks.goose` |
| 5 | 493 | `src/gameplay/container/furnace.goose` |

*(Ranks 6–10 for completeness: `src/protocol/bedrock/play_break.goose` [492], `src/gameplay/container/types.goose` [492], `src/gameplay/blocks.goose` [490], `src/world/world/support.goose` [488], `src/protocol/java/handshake.goose` [478].)*

- **Verdict**: **PASS** (`0` violations; max `620 <= 2000`).

---

### 2.5 `AGENTS.md` Byte Size
- **On-disk size**: `11,793` bytes (`LF`-normalized: `11,793` bytes; `111` lines).
- **Threshold**: `< 13,500` bytes.
- **Headroom**: `1,707` bytes remaining.
- **Verdict**: **PASS**.

---

### 2.6 Zero Committed Binaries, Caches, Assets, or Raw Traces (`git ls-files`)
Audited all `793` git-tracked files at `c0cff80`:
- **Forbidden binary / archive / key extensions** (`.exe`, `.o`, `.obj`, `.dll`, `.bin`, `.pem`, `.key`, `.jar`, `.so`, `.dylib`, `.a`, `.lib`, `.pdb`, `.mca`, `.nbt`, `.pcap`, `.trace`, `.zip`, `.mcpack`, `.tar`, `.gz`): **`0` hits**.
- **NUL-byte binary scan** (`\x00` in first 8,192 bytes of every tracked file): **`0` hits** (100% plain-text repository).
- **Forbidden directories** (`.cache/`, `worlds/`, `packs/`): **`0` hits**.
- **Extension breakdown across `793` tracked files**:
  - `.goose`: `441`
  - `.md`: `197`
  - `.py`: `76`
  - `.json`: `57`
  - `.c`: `7` (`4` hand-written C shims in `src/native/` + `3` generated static LUTs in `src/native/data/`)
  - `<none>`: `5` (`.gitignore`, `LICENSE`, etc.)
  - `.yml`: `4`
  - `.java`: `3` (clean-room oracle harness helpers under `tools/oracle/java/`)
  - `.build`: `2`
  - `.txt`: `1`
- **Keyword review (`mojang`, `trace`, `asset`)**: `4` source-code files contain `trace` in their filename and `1` JSON metadata file contains `asset` — all verified to be source/config code rather than raw traces or Mojang binaries/assets:
  - `src/protocol/java/damage_trace.goose` (Goose source)
  - `tools/oracle/java/LivingWorldTraceAgent.java` (oracle instrumentation source)
  - `tools/oracle/java/LivingWorldTraceSink.java` (oracle instrumentation source)
  - `tools/oracle/trace_cache.py` (Python cache helper)
  - `tools/codegen/bedrock_skin_assets.json` (Bedrock skin codegen metadata)
- **Clean `tools/` root check**: `tools/` root contains only `README.md` (`0` loose `.py` or `.goose` scripts).
- **Verdict**: **PASS**.

---

### 2.7 `docs/ARCHITECTURE.md` Path Verification
Extracted all inline backticked file/directory references (`369` inline backtick tokens) and ASCII diagram path entries from `docs/ARCHITECTURE.md`, resolving layer-relative paths in §2, §2.1, §2.2, §3, §5, §6, and §7 against the actual repository tree at `c0cff80`:

- **Total distinct repository path references audited**: `85`
- **Verified existing & matching repo layout**: `83`
- **Missing / mismatched**: `2`

#### Discrepancies Found

1. **Stale script path: `tools/gen_registries.py` (5 occurrences — FAIL)**
   - **Locations in `docs/ARCHITECTURE.md`**:
     - Line 76 (Section 2 ASCII diagram: `GENERATED ONLY via tools/gen_registries.py`)
     - Line 97 (Section 2.2: `generated exclusively by tools/gen_registries.py`)
     - Line 179 (Section 5.3: `tools/gen_registries.py -> src/native/data/*.c`)
     - Line 195 (Section 6, Source #4: `tools/gen_registries.py`)
     - Line 208 (Section 6, Source #17: `tools/gen_registries.py`)
   - **Actual repo path**: `tools/codegen/gen_registries.py` (matches `AGENTS.md` §2 & §4; `tools/gen_registries.py` does not exist).

2. **Untracked optional runtime DLL listed in `src/native/` diagram: `steel_bridge.dll` (2 occurrences — DISCREPANCY)**
   - **Locations in `docs/ARCHITECTURE.md`**:
     - Line 75 (Section 2 ASCII diagram inside `src/native/` box: `lw_dtls_crypto.c, lw_steel_bridge.c, steel_bridge.dll`)
     - Line 96 (Section 2.2: `lw_steel_bridge.c (steel_bridge.dll SteelMC Overworld generator bridge)`)
   - **Actual repo state**: `src/native/steel_bridge.dll` does not exist in git (and committing `*.dll` binaries is prohibited by `AGENTS.md` §5). Per `src/native/lw_steel_bridge.c`, `steel_bridge.dll` is an optional runtime-loaded dynamic library (`LoadLibraryA`/`dlopen`) with graceful fallback when absent. Line 96 accurately describes it as a bridge, but line 75 lists it inside the `src/native/` source directory box without marking it as an optional external/runtime binary.

#### Informational Notes (Non-Failing)
- **Line 3 (`docs/research/r1..r6*.md`)**: Shorthand prose range notation (not a literal POSIX glob). All 6 files exist under `docs/research/`: `r1-java-server-architectures.md`, `r2-bedrock-server-architectures.md`, `r3-worldgen-and-chunk-storage.md`, `r4-difftest-and-determinism.md`, `r5-voxel-scaling-papers.md`, `r6-systems-code-quality.md`.
- **Line 245 (Section 7 Priority 5 "large files")**: All 4 referenced files exist (`src/protocol/bedrock/play_blocks.goose`: 272 lines, `src/protocol/java/play_actions.goose`: 183 lines, `src/world/interact/functional.goose`: 58 lines, `src/protocol/java/transport.goose`: 8 lines) and have already been split well below the 2,000-line cap.
- **Line 97 generated LUT sizes**: All 3 files exist in `src/native/data/` and match documented approximate sizes (`lw_block_table_26_3.c`: `3,416,285` B ≈ 3.4 MB; `lw_bedrock_26_66_data.c`: `1,126,708` B ≈ 1.1 MB; `lw_java_26_3_sync.c`: `243,658` B ≈ 244 KB).

---

## 3. Recommended Follow-Up (Outside `W6-VER-INDEP-01` Owned Paths)

Because `W6-VER-INDEP-01` owns only `docs/work/W6-VER-INDEP-01.md`, `docs/ARCHITECTURE.md` was not modified. A small docs follow-up WP should:
1. Replace all 5 occurrences of `tools/gen_registries.py` in `docs/ARCHITECTURE.md` (lines 76, 97, 179, 195, 208) with `tools/codegen/gen_registries.py`.
2. Annotate `steel_bridge.dll` on line 75 of `docs/ARCHITECTURE.md` as `(optional runtime DLL, untracked)` so it is not mistaken for a committed file in `src/native/`.
