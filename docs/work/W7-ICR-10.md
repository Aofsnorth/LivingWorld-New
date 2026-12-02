# W7-ICR-10 — Close `ICR-W6-COV-01-01` (`test_runtime_coverage.py` MC 26.3 Particle Vector & 10-Registry Unit Tests)

- **Work Package**: `W7-ICR-10` (slot 69, ports `26900-26999`)
- **Branch**: `wp/w7-icr-10` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Closed ICR**: `ICR-W6-COV-01-01` (from `docs/work/W6-COV-01.md`)
- **Owned Paths Modified**:
  - `tools/difftest/test_runtime_coverage.py`
  - `docs/work/W7-ICR-10.md`

---

## 1. Summary of Changes

### `tools/difftest/test_runtime_coverage.py`
1. **Updated `level_particles` test vector (line 239) to MC 26.3 wire layout**:
   - Replaced the legacy 47-byte synthetic vector (`b'\x00' * 46 + bytes([3])`) with `_level_particles_26_3(3)` matching `ClientboundLevelParticlesPacket.STREAM_CODEC` (offset-0 `particle` VarInt followed by 52 trailing bytes: `override_limiter`, `always_show`, `x/y/z` doubles, `ox/oy/oz` + `sx/sy/sz` floats, `count` VarInt, `randomization_type` VarInt — 53 bytes total).
   - Added reusable wire-encoding helpers (`_vi`, `_vstr`, `_nbt_string`, `_nbt_compound`, `_slot_stack`, `_level_particles_26_3`).
2. **Added permanent unit tests for all 10 newly wired `runtime_coverage.py` registry decoders**:
   - `test_ten_registry_decoders_paired_coverage`: End-to-end paired `runtime_report()` test verifying `observed_on_both` with `0` rejections across all 10 registries (`item`, `recipe`, `loot_table`, `advancement`, `command`, `biome`, `potion`, `enchantment`, `particle`, `structure`), exercising `container_set_slot`, `set_player_inventory`, `set_cursor_item`, `container_set_content`, `set_equipment`, `recipe_book_add`, `update_recipes`, `update_advancements`, `select_advancements_tab`, `commands`, `chunks_biomes`, `level_chunk_with_light`, `block_entity_data`, `system_chat`, and `level_particles` (MC 26.3 layout).
   - `test_ten_registry_decoders_fail_closed`: Verifies 12 malformed/truncated payloads (including `<47B` `level_particles`, 2-byte VarInt `level_particles` truncated at 53B, truncated `container_set_slot`, invalid `recipe_book_add` trailer, negative `update_recipes` count, truncated `update_advancements`, trailing bytes in `select_advancements_tab`, out-of-range `commands` root index, truncated `chunks_biomes`, short `level_chunk_with_light`, trailing bytes in `block_entity_data`, and missing `system_chat` overlay byte) are rejected fail-closed (`12/12` rejected, `0` accepted executions).

---

## 2. Verification Results

1. **Python Syntax & Unit Suite**:
   - `python -X utf8 -m py_compile tools/difftest/test_runtime_coverage.py` — **PASS**
   - `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py" -v` — **PASS (`44/44` tests in `0.171s`)**
2. **5 Mandatory Goose Gates** (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-10\goose_home`):
   - `goose format --check src tests tools livingworld.goose` — **PASS (0 errors, 0 warnings)**
   - `goose check livingworld.goose` — **PASS (0 errors, 0 warnings)**
   - `goose check tests/run_tests.goose` — **PASS (0 errors, 0 warnings)**
   - `goose run tests/run_tests.goose` — **PASS (`=== ALL TESTS PASSED ===`)**
   - `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-10\livingworld.exe livingworld.goose` — **PASS**
3. **Architecture DAG Check**:
   - `python -X utf8 tools/cli/check_deps.py` — **PASS** (`scanned 382 .goose files (2171 internal import edges), 0 violations, 0 cycles`)

---

## 3. Open ICRs / Blockers

- None. `ICR-W6-COV-01-01` is closed.
