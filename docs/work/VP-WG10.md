# VP-WG10 — Steel Bridge & Worldgen Diff Audit

- **Agent**: WG10 (`VP-WG10`)
- **Owned Paths**: `src/native/lw_steel_bridge.c`, `tools/difftest/worldgen_diff.py`, `docs/work/VP-WG10.md`
- **Build / Runtime Execution**: `goose build`, `goose run`, and `server.jar` were NOT executed per mission rules. `python -m py_compile tools/difftest/worldgen_diff.py` passed.

## 1. Audit Summary

| Component | Status | Key Evidence & Outcome |
|---|---|---|
| `src/native/lw_steel_bridge.c` — SWG1 `min_y` section mapping | Fixed | `src/native/lw_steel_bridge.c:854-952` — `min_y` was parsed and range-checked (`[-2048, 2048]`) then ignored, writing sections `0..sections-1` directly and assuming `min_y == -64`. Enforced 16-block alignment `((min_y + 64) & 15) == 0`, mapped each section to `dst_sec = ((min_y + 64) / 16) + sec`, and zero/Plains-filled uncovered sections both below `min_y` and above `end_sec`. |
| `src/native/lw_steel_bridge.c` — Async circuit breaker & FFI spinlock hazard | Fixed | `src/native/lw_steel_bridge.c:1357-1398` — `lw_steel_async_poll` now records success/failure with the circuit breaker (matching sync and per-worker ctx paths), and `lw_steel_async_reset` drains buffers into a stack array under `lw_a_lock()` and invokes foreign FFI `f_bfree()` only after unlocking the spinlock. |
| `tools/difftest/worldgen_diff.py` — Java 26.3 gamerules | Fixed | `tools/difftest/worldgen_diff.py:534-537` — `capture_vanilla_chunks` sent legacy camelCase gamerules (`doMobSpawning`, `doDaylightCycle`, `doWeatherCycle`, `randomTickSpeed`), which Vanilla Java 26.3 rejects, leaving ticks/weather/mobs active on the oracle. Updated to Vanilla 26.3 snake_case (`spawn_mobs`, `advance_time`, `advance_weather`, `random_tick_speed`). |
| `tools/difftest/worldgen_diff.py` — PalettedContainer & process cleanup | Fixed | `tools/difftest/worldgen_diff.py:114-117,480-517` — replaced dead `if bpe == 0:` fallback branch with `if bpe > 64: raise ValueError(...)` to prevent `ZeroDivisionError`; switched LivingWorld child process to `stdout=DEVNULL, stderr=DEVNULL` (preventing 64 KB pipe deadlock), waited after `kill()`, and added retry loop on `shutil.rmtree(workdir)` for Windows file-handle locks. |

## 2. Detailed Findings & Fixes

### 2.1 `src/native/lw_steel_bridge.c`
- **SWG1 `min_y` alignment & section offset (`lines 854-952`)**: `lw_steel_decode_swg1` previously decoded `min_y` from the SWG1 header and discarded it, mapping section `sec` unconditionally to `out_blocks + sec * 4096`. For Overworld (`min_y = -64`, `sections = 24`), `sec_base = 0` preserves identical zero-overhead behavior; for any non-`-64` aligned `min_y`, sections now land at their true Y-section slot and uncovered lower/upper sections are initialized to `AIR` (`0`) / `BIOME_PLAINS` (`41`). Misaligned `min_y` payloads are rejected.
- **Async circuit-breaker parity (`lines 1357-1369`)**: `lw_steel_async_poll` previously returned `-1` / `1` without calling `lw_steel_record_failure_locked` / `lw_steel_record_success_locked`, leaving the circuit breaker blind to repeated async decode/generation failures.
- **Spinlock-held FFI free (`lines 1371-1398`)**: `lw_steel_async_reset` previously called foreign `f_bfree(item.buf)` while holding `lw_a_lock()` (a Windows spinlock). Refactored to snapshot `SteelBuffer to_free[LW_STEEL_ASYNC_CAP]` under `lw_a_lock()` and call `f_bfree` after `lw_a_unlock()`.
- **Verified intact**: `LW_STEEL_BLOCK_COUNT = 98304`, `LW_STEEL_BIOME_COUNT = 1536`, `LW_STEEL_TARGET_SECTIONS = 24`, strict bounds checks in `swg1_u16le`/`swg1_u8`/`swg1_str`, 8 MiB worker thread stack, and `err_buf` + `ctx` leak protection in `lw_steel_ctx_create`.

### 2.2 `tools/difftest/worldgen_diff.py`
- **Vanilla 26.3 gamerule parity (`lines 534-537`)**: Updated `capture_vanilla_chunks()` from rejected camelCase gamerules to `spawn_mobs false`, `advance_time false`, `advance_weather false`, and `random_tick_speed 0` (matching `tools/difftest/difftest.py:1191-1195`).
- **PalettedContainer decoder guard (`lines 114-117`)**: Removed unreachable `if bpe == 0:` branch in the `else:` path of `_decode_paletted_container` and added `if bpe > 64: raise ValueError(...)` so malformed `bpe` cannot cause `ZeroDivisionError` in `64 // bpe`.
- **Child process & temp-dir cleanup (`lines 480-517`)**: Eliminated undrained `stdout=subprocess.PIPE` deadlock hazard in `capture_livingworld_chunks()`, added `proc.wait(timeout=3)` after `proc.kill()`, and added a 5-attempt retry loop around `shutil.rmtree(workdir)`.
- **Note**: `agg_block_diffs` (`lines 906-910`) aggregates only each seed's top-10 `top_block_diffs`, which is sufficient for top-diff reporting; aggregate heightmap/section percentages (`lines 926-931`) are unweighted per-seed averages (exact when all seeds capture equal chunk counts).

## 3. Verification Needs

When build/runtime verification is enabled at the integration gate:
1. Compile `src/native/lw_steel_bridge.c` via `goose build` and run existing native/worldgen unit tests (`tests/test_world.goose`, SteelMC bridge tests) to verify C compilation and SWG1 decode/async reset paths.
2. Run `python tools/difftest/worldgen_diff.py --seeds 12345 --radius 1` against `.cache/mc-26.3/server.jar` and `livingworld.exe` to confirm Vanilla 26.3 accepts all 4 snake_case gamerules and chunk diffing completes cleanly with zero decode errors and no leaked `lw_wgdiff_*` temp directories.
