# W6-ICR-04 — Moving Piston Block-Table Parity (`ICR-S3-BP8-01`) & TNT Redstone Ignition (`ICR-BP11-05`)

## Brief
- **Work Package**: `W6-ICR-04` (slot 43, ports `24300-24399`)
- **Branch**: `wp/w6-icr-04` (base `main @ c0cff80`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, DataVersion `5023`)
- **Owned Paths**:
  - `tools/codegen/gen_registries.py`
  - `src/native/data/lw_block_table_26_3.c` (regenerated via `tools/codegen/gen_registries.py --java-only`)
  - `src/world/redstone/propagate.goose`
  - `docs/work/W6-ICR-04.md`

## Summary of Changes

### 1. `ICR-S3-BP8-01` — `minecraft:moving_piston` Opacity & `FLAG_REDSTONE_SOLID`
- **`tools/codegen/gen_registries.py` (`patch_java_block_table`)**:
  - Added deterministic verification and patching for all 12 `minecraft:moving_piston` states (Java `26.3` state IDs `3801..3812`) against `blocks.json`:
    - Clears low-nibble light opacity in `k_bstate_light[35723]` (`15 -> 0`, preserving emission nibble), preventing `grass_block` decay beneath extending/retracting B36 moving pistons under random ticks.
    - Clears `FLAG_REDSTONE_SOLID` (`1 << 11 = 0x0800`, `2049 -> 1`) in `k_bstate_flags[35723]`, matching `minecraft:piston_head` and Vanilla `MovingPistonBlock` non-conducting behavior.
  - Enforced in both patch mode and `--check` mode.
- **`src/native/data/lw_block_table_26_3.c`**:
  - Regenerated via `python -X utf8 tools/codegen/gen_registries.py --java-only --java-reports D:\LivingWorld-New\.cache\mc-26.3\generated\reports`.
  - Diff is strictly limited to 3 lines (12 `k_bstate_light` entries `15 -> 0`, 12 `k_bstate_flags` entries `2049 -> 1`). Zero unowned generated files were modified.

### 2. `ICR-BP11-05` — `is_tnt(blk)` in Redstone Propagation
- **`src/world/redstone/propagate.goose` (`propagate_collect`)**:
  - Replaced `else if blk == blocks::TNT` with `else if is_tnt(blk)` (defined in `src/world/redstone/devices_io.goose` in `namespace redstone`) so both `minecraft:tnt[unstable=false]` and `minecraft:tnt[unstable=true]` ignite via redstone propagation.
  - Pushed `state: blk` (preserving the actual TNT block state) to `tnt_hits`.

## Live Java 26.3 Oracle Difftest Results (Before vs. After)

All runs used official Vanilla Java `26.3` `server.jar` (`java_oracle_sha1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`), `--use-oracle --oracle-step 5 --oracle-memory 512M`, and isolated ports within `24300-24399`.

| Suite | Run | Ports (LW / Oracle / RCON) | Scenarios (0-diff / Total) | Total Diffs | Trace SHA-256 (16-hex) |
| :--- | :--- | :--- | :---: | :---: | :--- |
| `bp8_pistons.json` | Baseline | `24301 / 24302 / 24303` | **7 / 7** | **0** | `fb317f87f7ea255e` |
| `bp8_pistons.json` | Post-fix | `24321 / 24322 / 24323` | **7 / 7** | **0** | `73305d6e4a63a2d4` |
| `bp11_devices.json` | Baseline | `24311 / 24312 / 24313` | **5 / 8** | **10** | `aeb8c456a9ac4d2d` |
| `bp11_devices.json` | Post-fix | `24331 / 24332 / 24333` | **6 / 8** | **9** | `83aeac0099783813` |

### `bp11_devices.json` Residual Diffs Breakdown (Unowned Paths)
- `bp11_dispenser_dropper_qc_trigger`: **8 diffs** (both baseline and post-fix) — all 8 have `reference: None` on the very first scenario because `bp11_devices.json` has no warmup scenario before `/setblock` commands run under `--oracle-step 5` (oracle `op DiffBot` is not yet active).
- `bp11_doors_trapdoors_gates_bell`: **1 diff** (both baseline and post-fix) — `block[12,64,35] ref=0, cand=None` (Vanilla emits an air block-update resync when hand-interacting with the non-openable `iron_door` at `(12,64,36)` face 2).
- `bp11_copper_bulb_toggle_and_comparator`: **1 diff** in baseline (`block[6,-61,-38] ref=10, cand=None`, ambient superflat sheep eating grass) -> **0 diffs** post-fix.
- All other 5 scenarios (`bp11_hopper_redstone_lock`, `bp11_redstone_lamp_turnoff_delay`, `bp11_tnt_redstone_ignition`, `bp11_note_block_instrument_and_pitch`, `bp11_target_block_redirection`): **0 diffs** in both baseline and post-fix.

## Verification Gates

All 5 mandatory Goose gates and Python/CI checks passed with **0 errors and 0 warnings** (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-04\goose_home`):
1. `goose format --check src tests tools livingworld.goose` — **PASS** (exit 0)
2. `goose check livingworld.goose` — **PASS** (exit 0)
3. `goose check tests/run_tests.goose` — **PASS** (exit 0)
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, exit 0)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-04\livingworld.exe livingworld.goose` — **PASS** (exit 0)
6. `goose run tests/test_area05_redstone.goose` — **PASS** (`=== AREA 05 TESTS PASSED ===`, exit 0)
7. `python -X utf8 -m py_compile tools/codegen/gen_registries.py` — **PASS** (exit 0)
8. `python -X utf8 tools/codegen/test_gen_registries.py` — **PASS** (`6/6 OK`, exit 0)
9. `python -X utf8 tools/cli/check_deps.py` — **PASS** (`0 violations, 0 cycles`, exit 0)
10. `python -X utf8 tools/codegen/gen_indexes.py --check` — **PASS** (exit 0)

## Open Interface Change Requests (Unowned Paths)
- **`ICR-BP11-04` (`src/gameplay/container/types.goose`, `src/server/server_loop.goose`) [OPEN — UNOWNED]**:
  - Persistent `HopperData[>..]` and `DispenserData[>..]` arrays in `container::Store` remain outside `W6-ICR-04` owned paths and were not edited.
- **`ICR-W6-BP11-WARMUP` (`tools/difftest/scenarios/bp11_devices.json`) [OPEN — UNOWNED]**:
  - Add a leading warmup scenario (analogous to `bp8_oracle_warmup`) so `op DiffBot` is active before `bp11_dispenser_dropper_qc_trigger` under `--oracle-step 5` (resolves the 8 `reference: None` diffs).
- **`ICR-W6-BP11-IRONDOOR` (`src/protocol/java/play_world.goose`) [OPEN — UNOWNED]**:
  - Emit a client block-state resync packet on rejected hand-interaction with `iron_door` (`block[12,64,35] ref=0, cand=None`).
