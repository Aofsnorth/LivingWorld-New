# WP W7-ICR-02: Anvil Pure-Rename Test Alignment, 54/54 CI Wiring & Barrel Close

- **Branch**: `wp/w7-icr-02` (from `main` @ `da7fa18`)
- **Owned Paths**:
  - `src/gameplay/container/anvil.goose` (not present; anvil logic lives in `src/gameplay/container/workstation_anvil.goose` and already matches vanilla Java 26.3 — untouched)
  - `src/protocol/java/play_actions.goose`
  - `tests/test_area06_containers.goose`
  - `tools/cli/run_ci.py`
  - `docs/work/W7-ICR-02.md`

## 1. Root Cause & Changes Made

1. **`tests/test_area06_containers.goose` (Anvil pure-rename `too_expensive` fix)**:
   - Verified `src/gameplay/container/workstation_anvil.goose:226-247` and `tests/test_area06_cg3_anvil_smithing.goose:12-16`: in vanilla Minecraft Java Edition 26.3 (`AnvilMenu.createResult()`), a pure rename with no right input caps `level_cost` at `39` (`ANVIL_TOO_EXPENSIVE - 1`) and succeeds in Survival even when `prior_work = 6` (`penalty = 63 >= 40`), without bumping `result_prior_work`.
   - `tests/test_area06_containers.goose:292` had an outdated assertion expecting pure rename with `prior_work = 6` to fail with `too_expensive` and `level_cost == 64`.
   - Updated `test_anvil_mechanics()` to assert BOTH:
     - Pure rename at `prior_work = 6` succeeds with `ok && !too_expensive && level_cost == 39 && result_prior_work == 6`.
     - Non-pure-rename enchantment combine (`sword` + `book` with `right_e` at `prior_work = 6`, `level_cost == 71`) triggers `too_expensive` in Survival (`!too_exp.ok && too_exp.too_expensive && too_exp.level_cost == 71`) and succeeds in Creative (`creative_ok.ok && !creative_ok.too_expensive && creative_ok.level_cost == 71`).
   - No changes were needed in `src/gameplay/container/workstation_anvil.goose`.

2. **`tools/cli/run_ci.py` (54/54 CI wiring)**:
   - Added `tests/test_area06_containers.goose` to `STANDALONE_GOOSE_TESTS` (all 42 standalone `tests/test_*.goose` suites are now wired into CI) and removed the obsolete exclusion comment.

3. **`src/protocol/java/play_actions.goose` (`ICR-W6-03-A` barrel close on `SB_PLAY_CONTAINER_CLOSE`)**:
   - Wired `close_open_barrel_for_conn(s, c, w);` immediately before `handle_container_close(c, pmgr, drop_store);` on `java_packets::SB_PLAY_CONTAINER_CLOSE` (using the existing `protocol.java.play_actions_containers` import) so explicit client `ContainerClose` packets toggle `minecraft:barrel[open=false]` when no other Java player has that barrel open.

## 2. Verification Evidence

### Unified CI Gate (`tools/cli/run_ci.py`)
- **Result**: **54 / 54 PASS (`OVERALL: PASS`)**
  - **5 Mandatory Goose Gates** (0 errors, 0 warnings):
    1. `goose format --check src tests tools livingworld.goose` — **PASS** (2.344s)
    2. `goose check livingworld.goose` — **PASS** (11.408s)
    3. `goose check tests/run_tests.goose` — **PASS** (11.919s)
    4. `goose run tests/run_tests.goose` — **PASS** (43.323s)
    5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-02\livingworld.exe livingworld.goose` — **PASS** (83.521s)
  - **DAG & Hygiene Gates**:
    - `dag_check` (`tools/cli/check_deps.py`) — **PASS** (1.188s)
    - `gen_indexes_check` — **PASS** (0.201s)
    - `old_version_grep` — **PASS** (0.192s)
  - **Standalone Goose Suites**: **42 / 42 PASS**, including `goose_standalone:test_area06_containers` (**PASS**, 0.807s) and `goose_standalone:test_area06_cg3_anvil_smithing` (**PASS**, 0.615s).
  - **Python Unit Tests**: **4 / 4 PASS** (`tools/cli` 8.662s, `tools/codegen` 5.347s, `tools/difftest` 0.717s, `tools/oracle` 18.499s).

## 3. Interface Change Requests (Unowned Paths)

### ICR-W7-02-A: Wire `close_open_barrel_for_conn` on Java player disconnect (`src/protocol/java/poll.goose`)
- **Unowned file**: `src/protocol/java/poll.goose` (`disconnect_java_conn` at line 61).
- **Reason**: `ICR-W6-03-A` requested calling `close_open_barrel_for_conn(s, c, w)` on both `SB_PLAY_CONTAINER_CLOSE` and player disconnect. `SB_PLAY_CONTAINER_CLOSE` is in owned `src/protocol/java/play_actions.goose` and is now wired; `disconnect_java_conn` lives in unowned `src/protocol/java/poll.goose`.
- **Requested change**: In `src/protocol/java/poll.goose`, import `protocol.java.play_actions_containers` (if not already imported) and in `disconnect_java_conn(...)` call `close_open_barrel_for_conn(s, c, w);` followed by `c.open_window_id = 0;` so disconnecting while viewing a `minecraft:barrel` toggles `open=false` when no other player is viewing it.
