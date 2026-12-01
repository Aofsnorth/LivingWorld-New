# W6-ICR-02 — Crafter Redstone Neighbor Update & `crafting::crafter_pulse` Wiring

- **Branch / Worktree**: `wp/w6-icr-02` (`.cache/wt_active/W6-ICR-02`) from `main @ c0cff80`
- **Owned Paths**: `src/world/redstone/devices.goose`, `docs/work/W6-ICR-02.md`
- **Oracle**: Official Java `26.3` `server.jar` (`SHA-1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 512M`)
- **Port Range**: `24100–24199`

## 1. Changes Implemented (`src/world/redstone/devices.goose`)

Added vanilla Java `26.3` `minecraft:crafter` redstone device helpers in `src/world/redstone/devices.goose` (importing `gameplay.crafting`, acyclic `world -> gameplay` DAG):
- `CRAFTER_TRIGGER_DELAY = 4` (4 game ticks / 2 redstone ticks craft delay) and `CRAFTER_CRAFTING_RESET_DELAY = 6` (6 game ticks to clear `crafting=true`).
- `is_crafter(id: u16) -> bool`: classifier for `minecraft:crafter` without hardcoded block state IDs.
- `update_crafter_redstone(w, x, y, z) -> bool`: evaluates direct/conducted neighbor redstone power (`get_power_into_component(..., DIR_NONE) > 0`; no quasi-connectivity, matching vanilla `CrafterBlock.neighborChanged`), updates `triggered=true/false`, notifies adjacent observers, and schedules a 4-tick `TICK_KIND_REDSTONE` craft tick on the rising edge.
- `pulse_crafter_redstone(w, x, y, z, c: crafting::CrafterData&) -> item::ItemStack, bool`: updates `triggered`/`crafting` properties, invokes `crafting::crafter_pulse(c, powered)`, schedules the 6-tick `crafting=false` reset when crafting succeeds, and notifies observers.
- `tick_crafter_reset_crafting(w, dim, x, y, z) -> bool`: clears `crafting=true` back to `crafting=false` when the 6-tick scheduled redstone tick expires.

## 2. Live Java 26.3 Oracle Difftest (`cg5_crafting_table_and_crafter`)

| Run | Scenario | Total Diffs | Diff Details | `livingworld.exe` SHA-256 | Trace JSON SHA-256 |
| :--- | :--- | :---: | :--- | :--- | :--- |
| **Baseline (before)** | `cg5_crafting_table_and_crafter` | 1 | `block[2,64,2]`: vanilla `35499` (`triggered=true`) vs candidate `35500` (`triggered=false`) | `8158e654e19ec7569495b1f0824b7fb0f309c2440863c312a86b908de6c1bbe3` | `64dfd031d6a99f1476a71a83622b15bece767e06387f9ec10379902f75458baa` |
| **After (`devices.goose`)** | `cg5_crafting_table_and_crafter` | 1 | `block[2,64,2]`: vanilla `35499` (`triggered=true`) vs candidate `35500` (`triggered=false`) — blocked on unowned `propagate.goose` dispatch (see ICR-1 below) | `486dea70320dd20bee18ac5c6e7c780110596659809d0480449803465b8798b4` | `f0fdafce67f14d2fe7d92366777b0f7c74bdd401984c21d94bc0bc9cc748c28e` |

## 3. Verification Gates (All 5 Goose Gates + DAG Check)

All gates passed with 0 errors and 0 warnings (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-02\goose_home`):
- `goose format --check src tests tools livingworld.goose` — **PASS** (`RC=0`)
- `goose check livingworld.goose` — **PASS** (`RC=0`)
- `goose check tests/run_tests.goose` — **PASS** (`RC=0`)
- `goose run tests/run_tests.goose` — **PASS** (`RC=0`, `=== ALL TESTS PASSED ===`)
- `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-02\livingworld.exe livingworld.goose` — **PASS** (`RC=0`)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`RC=0`, 382 `.goose` files, 2165 edges, 0 violations, 0 cycles)

## 4. Interface Change Requests (Outside Owned Paths)

`cg5_crafting_table_and_crafter` remains at 1 diff (`block[2,64,2]` `35499` vs `35500`) solely because Phase 4 mechanism dispatch in `src/world/redstone/propagate.goose` is outside `W6-ICR-02` owned paths and was not modified:

1. **ICR-W6-02A — Dispatch `minecraft:crafter` in `src/world/redstone/propagate.goose` (Required for 0-diff `cg5_crafting_table_and_crafter`)**:
   - **File**: `src/world/redstone/propagate.goose` (Phase 4 mechanism `else if` chain in `propagate_collect`, around line 372, right after `is_hopper(blk)` or `is_dispenser_or_dropper(blk)`).
   - **Requested Change**: Add the 5-line branch calling the new `update_crafter_redstone` helper from `devices.goose`:
     ```goose
     } else if is_crafter(blk) {
         if update_crafter_redstone(w, tx, ty, tz) {
             let after = world::get_block(w, tx, ty, tz);
             changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
         }
     ```
   - **Expected Effect**: When `/setblock 3 64 2 minecraft:redstone_block` calls `trigger_redstone_and_tnt` -> `redstone::propagate_collect`, `block[2,64,2]` transitions `35500` (`triggered=false`) -> `35499` (`triggered=true`) and is broadcast via `changed`, closing `cg5_crafting_table_and_crafter` to **0 diffs**.

2. **ICR-W6-02B — Scheduled Tick Handler in `src/world/redstone/ticks.goose` (Optional Follow-up for 4t craft / 6t `crafting=false` reset)**:
   - **File**: `src/world/redstone/ticks.goose` (`tick_scheduled`, around line 310 next to `is_dispenser_or_dropper(cur)`).
   - **Requested Change**: Handle `else if is_crafter(cur)` to call `tick_crafter_reset_crafting(w, st.dim, st.x, st.y, st.z)` (and wire per-block `crafting::CrafterData` storage into `pulse_crafter_redstone` once crafter block entities are persisted in `container::Store`).
