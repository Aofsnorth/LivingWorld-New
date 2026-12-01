# W6-MEM-01 — Player Skin/Cape Pool & Thread-Local Native Deflate Scratch

- **Branch**: `wp/w6-mem-01` (base `main @ c0cff80`)
- **Slot / Ports**: slot 48 (`24800–24899`)
- **Owned Paths Modified**:
  - `src/entity/player/types.goose`
  - `src/native/lw_net.c`
  - `docs/work/W6-MEM-01.md`
- **Exclusive Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`).

---

## 1. Brief & Design Summary

1. **Player Skin/Cape Pool (`src/entity/player/types.goose`, W5-PERF-03 ICR-02)**:
   - Added `struct PlayerSkinData` (`26,724 B` packed) encapsulating all skin/cape buffers and metadata (`skin_tex_val`, `skin_tex_sig`, `skin_rgba`, `skin_width`, `skin_height`, `skin_slim`, `skin_java_pending`, `skin_java_retries`, `skin_java_next_tick`, `cape_rgba`, `cape_width`, `cape_height`, `cape_id`).
   - Added `skin_slot: i32 = -1` to `struct Player` and a LIFO slot pool (`skins: PlayerSkinData[>..]`, `skin_free: i32[>..<]`) to `root struct Manager` (matching `mob::Store.paths` / `path_free`).
   - Implemented zero-allocation pool lifecycle & setter helpers directly in `src/entity/player/types.goose` (keeping `tools/codegen/generated_module_index.json` unchanged and `gen_indexes.py --check` green):
     - `reset_skin_data(sd: PlayerSkinData&)`
     - `alloc_skin_slot(mgr: Manager&) -> i32`
     - `has_skin_slot(mgr: Manager&, pidx: i64) -> bool`
     - `ensure_skin_slot(mgr: Manager&, pidx: i64) -> i32`
     - `release_skin_slot(mgr: Manager&, pidx: i64)`
     - `set_skin_textures(mgr: Manager&, pidx: i64, tex_val: const u8[:], tex_sig: const u8[:]) -> i32`
     - `set_skin_rgba(mgr: Manager&, pidx: i64, rgba: const u8[:], width: u32, height: u32, slim: bool) -> i32`
     - `set_cape_rgba(mgr: Manager&, pidx: i64, rgba: const u8[:], width: u32, height: u32, cape_id: const u8[:]) -> i32`
   - **Backward-Compatibility Guard**: Because 5 unowned protocol files directly read/write `Player`'s inline skin/cape fields, those inline fields are temporarily retained so the build stays 100% green without editing unowned files. Once the follow-up protocol ICR below migrates those 5 files, dropping the inline fields yields the full `-26,720 B` (`21.54×`) reduction per `Player`.

2. **Thread-Local Reusable Deflate Scratch Buffer (`src/native/lw_net.c`)**:
   - Defined portable `LW_THREAD_LOCAL` (`__declspec(thread)` on MSVC, `_Thread_local` on C11+ GCC/Clang, `__thread` fallback on C99 GCC/Clang) for safe compilation across Windows, Linux, and macOS.
   - Replaced the 3 per-call `malloc`/`free` allocations in `lw_deflate_raw_buf` (`head[32768]`, `prev[32768]`, `toks[32768]` = `393,216 B` per call) with `static LW_THREAD_LOCAL lw_deflate_scratch g_lw_deflate_scratch` and `memset(..., 0xFF, ...)` resets.
   - Preserves thread-safety across Goose workers and automatic OS TLS reclamation on thread exit with zero heap churn on every compressed Java packet and Bedrock batch.

---

## 2. Deterministic Before / After Measurements

### A. `Player` Struct Footprint (Packed Goose Layout)

| Metric | Before (`c0cff80`) | After W6-MEM-01 (Interim Compat) | Post-ICR-02 Target (Inline Drop) |
|---|---|---|---|
| `Player` packed size | `28,021 B` | `28,025 B` (`+4 B` for `skin_slot`) | **`1,301 B`** (`-26,720 B` / `-95.4%`, **`21.54×`**) |
| `PlayerSkinData` pooled slot | n/a (inline) | `26,724 B` (allocated on demand) | `26,724 B` (allocated only for players with skins) |
| — 4 large buffers (`tex_val`/`tex_sig`/`skin_rgba`/`cape_rgba`) | `26,632 B` inline | `26,632 B` in pool + compat | `26,632 B` pooled only |
| — `cape_id` + skin/cape metadata | `92 B` inline | `92 B` in pool + compat | `92 B` pooled only |
| 300 default-skin bots footprint | `8.02 MiB` | `8.02 MiB` (`0` pool slots allocated) | **`0.37 MiB`** (**`-7.64 MiB`** saved) |

### B. Native `src/native/lw_net.c` Deflate Allocation Proxy (`tools/bench/bench_net_codec.py`)

| Metric | Before (`c0cff80`) | After (`wp/w6-mem-01`) | Delta |
|---|---|---|---|
| `lw_deflate_raw_buf` `malloc()` calls / invocation | `3` | **`0`** | **`-3` (`-100%`)** |
| `lw_deflate_raw_buf` `free()` calls / invocation | `3` | **`0`** | **`-3` (`-100%`)** |
| Per-call fixed heap allocation (`head`+`prev`+`toks`) | `393,216 B` (`384 KiB`) | **`0 B`** (reused TLS `384 KiB`) | **`-393,216 B/call`** |
| Thread-safe / reentrant | `True` | `True` (per-thread `LW_THREAD_LOCAL`) | Preserved |

---

## 3. Open Interface Change Requests (ICRs)

To complete the final step of W5-PERF-03 ICR-02 and remove the legacy inline skin/cape fields from `struct Player` (`28,025 B → 1,301 B`), a follow-up protocol WP owning `src/protocol/*` should migrate these **5 files** to `player::Manager.skins[p.skin_slot]` and `player::{ensure_skin_slot, has_skin_slot, release_skin_slot, set_skin_textures, set_skin_rgba, set_cape_rgba}`:

1. **`src/protocol/java/handshake.goose`**
   - Lines `319–341`: Replace writes to `pmgr.players[pidx].{skin_tex_val, skin_tex_sig, skin_rgba, skin_width, skin_height, cape_rgba, cape_width, cape_height, skin_slim}` with `player::set_skin_textures`, `player::set_skin_rgba`, and `player::set_cape_rgba`.
   - Lines `365–371`: Read `skin_tex_val` / `skin_tex_sig` via `if player::has_skin_slot(pmgr, pidx) { ... pmgr.skins[pmgr.players[pidx].skin_slot]... }`.
2. **`src/protocol/bedrock/handshake.goose`**
   - Lines `175–198`: Replace writes to `pmgr.players[pidx].{skin_rgba, skin_width, skin_height, skin_slim, skin_java_pending, cape_rgba, cape_width, cape_height, cape_id}` with `player::set_skin_rgba` + `player::set_cape_rgba` + `pmgr.skins[slot].skin_java_pending = true`.
   - Line `215`: Log skin dimensions from `pmgr.skins[slot]` when `player::has_skin_slot(pmgr, pidx)` (else `0x0`).
3. **`src/protocol/bedrock/play_commands.goose`**
   - Lines `227–266`: Replace writes/reads of `pmgr.players[pidx].{skin_rgba, cape_rgba, skin_width, skin_height, skin_slim, skin_java_pending, skin_java_retries, skin_java_next_tick, cape_width, cape_height, cape_id}` with pooled `pmgr.skins[slot]` access via `player::ensure_skin_slot` / `set_skin_rgba` / `set_cape_rgba`.
4. **`src/protocol/bedrock/session_spawn.goose`**
   - Lines `187–190`, `215–218`, `246–248`: Read `p`/`op` skin RGBA & dimensions from `pmgr.skins[slot]` when `slot >= 0` (passing empty slice / `0, 0, false` when `slot < 0`).
5. **`src/protocol/crossplay/players.goose`**
   - Lines `42–86`: Read/update `skin_java_pending`, `skin_java_next_tick`, `skin_java_retries`, `skin_rgba`, `skin_width`, `skin_height`, `skin_slim`, `skin_tex_val`, `skin_tex_sig` via `pmgr.skins[p.skin_slot]` (skip MineSkin check in O(1) when `p.skin_slot < 0`).
   - Lines `200–226`: Pass pooled `pmgr.skins[p.skin_slot]` slices/dimensions (or empty fallback when `p.skin_slot < 0`).
6. **Player Disconnect Cleanup (optional companion)**: Call `player::release_skin_slot(pmgr, pidx)` on player disconnect/removal to recycle `PlayerSkinData` slots via `Manager.skin_free`, then delete the 13 legacy inline skin/cape fields from `src/entity/player/types.goose`.

---

## 4. Verification Gates (All 5 Goose Gates + CI Guardrails)

| Gate | Command | Result |
|---|---|---|
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 2. Check server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4. Run test suite | `goose run tests/run_tests.goose` | **PASS** (`ALL TESTS PASSED`, 0 C warnings) |
| 5. Build binary | `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-MEM-01\livingworld.exe livingworld.goose` | **PASS** (built cleanly, `--version` verified) |
| DAG / Edition Check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`382` files, `0` violations) |
| Module Index Check | `python -X utf8 tools/codegen/gen_indexes.py --check` | **PASS** (`433` files, `0` drift) |
| Net Codec Proxy | `python -X utf8 tools/bench/bench_net_codec.py` | **PASS** (`0 mallocs/call` in `lw_deflate_raw_buf`) |
