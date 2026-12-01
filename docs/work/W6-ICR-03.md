# WP W6-ICR-03: Toggle `minecraft:barrel[open=true/false]` on Container Open/Close

- **Branch**: `wp/w6-icr-03` (from `main` @ `c0cff80`)
- **Owned Paths**:
  - `src/protocol/java/play_actions_containers.goose`
  - `src/protocol/java/play_world_interact.goose`
  - `docs/work/W6-ICR-03.md`
- **Target Scenario**: `cg6_storage_containers_and_hopper` (`tools/difftest/scenarios/cg1_cg10_containers_workstations.json`)

## Summary of Changes

1. **`src/protocol/java/play_actions_containers.goose`**:
   - Added `set_barrel_open_state(s, w, bx, by, bz, open)` using `redstone::set_prop_str(cur, "open", "true"|"false")` to preserve barrel `facing` while updating the world blockstate, broadcasting `BlockUpdate`, and emitting `minecraft:block.barrel.open` / `minecraft:block.barrel.close` on transitions.
   - Added `close_open_barrel_for_conn(s, c, w)` to toggle a connection's previously open `minecraft:barrel` back to `open=false` only when no other active `ConnState.Play` Java connection has the same barrel open.
2. **`src/protocol/java/play_world_interact.goose`**:
   - Imported `protocol.java.play_actions_containers`.
   - On `minecraft:barrel` interaction in `handle_play_use_item_on_inner`, called `set_barrel_open_state(s, w, bx, by, bz, true)` before `send_use_item_on_resync` so both the broadcast `BlockUpdate` and resync emit `open=true`.
   - Called `close_open_barrel_for_conn(s, c, w)` when a connection opens a different container window (crafting table, chest/trapped_chest/barrel/ender_chest/shulker_box, furnace/blast_furnace/smoker, enchanting table, or workstation) so switching away from a barrel closes it cleanly without flickering when re-opening the same barrel.

## Live Java 26.3 Oracle Difftest (`cg6_storage_containers_and_hopper`)

- **Oracle JAR**: `server.jar` (Java `26.3`, Protocol `777`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 512M`, ports `24210-24212`)

| Run | Scenarios | Total Diffs | `block[0,64,2]` (Reference vs Candidate) | Candidate Binary SHA-256 | Trace JSON SHA-256 |
| --- | --- | --- | --- | --- | --- |
| Baseline (Before) | 1 | **1** | `24099` (`open=true`) vs `24100` (`open=false`) | `5fc1d2f7838463908d15280d64e946c4a7eddda823b5c5e502eccc5d6f5c931f` | `D59C8B90B0A318859D889F70065430538B35DB9378292978ABEE9F7869C134FE` |
| After Fix | 1 | **0** | `24099` vs `24099` (exact match) | `33a393e9698017d156b6e8b6a3e151a4fdca062b9e48a87de9e9c54ceab96fea` | `292BAAFDC682957F123C945F8E43590193840996A071722DCFC1D0AC09E30DCC` |

## 5-Command Goose Verification Gate + DAG Check

All 5 Goose gates and the layered DAG check passed with 0 errors and 0 warnings:
1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (`ALL TESTS PASSED`: `test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-ICR-03\livingworld.exe livingworld.goose` — **PASS**
6. `python -X utf8 tools/cli/check_deps.py` — **PASS** (382 `.goose` files, 2167 edges, 0 violations, 0 cycles)

## Interface Change Requests (Unowned Paths)

### ICR-W6-03-A: Wire `close_open_barrel_for_conn` on `SB_PLAY_CONTAINER_CLOSE` and disconnect
- **Unowned files**: `src/protocol/java/play_actions.goose` (and disconnect handler where `c.open_window_id` is cleared on socket close).
- **Reason**: `SB_PLAY_CONTAINER_CLOSE` is dispatched in `src/protocol/java/play_actions.goose:40-41` to `handle_container_close(c, pmgr, drop_store)` in `src/protocol/java/play_actions_slots.goose:258`, neither of which is owned by `W6-ICR-03`.
- **Requested change**: In `src/protocol/java/play_actions.goose` (which already imports `protocol.java.play_actions_containers`), add a 1-line call `close_open_barrel_for_conn(s, c, w);` immediately before `handle_container_close(c, pmgr, drop_store);` (and invoke `close_open_barrel_for_conn(s, c, w);` on player disconnect before clearing `c.open_window_id`) so explicit client `ContainerClose` packets and disconnects also toggle `minecraft:barrel[open=false]`.
