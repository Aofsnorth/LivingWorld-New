# VP-BP07: Redstone Components & Sensors Vanilla Java 26.3 Parity Audit

**Owned paths audited:** `src/world/redstone/components.goose`, `src/world/redstone/components_diodes.goose` (Note: `src/world/redstone_components*` and `src/world/redstone_sensor*` do not exist in the repository; redstone component logic lives under `src/world/redstone/`).
**Cross-referenced (read-only):** `src/world/redstone/types.goose`, `src/world/redstone/power.goose`, `src/world/redstone/ticks.goose`.

---

## 1. Audit Findings (File:Line Citations)

### Repeaters (`src/world/redstone/components_diodes.goose`)
- **Delays (1-4 redstone ticks / 2-8 game ticks):** `update_repeater_state_dim` (`components_diodes.goose:238-242`) clamps `delay` to `[1, 4]` and schedules `delay_clamped * 2` game ticks (`2, 4, 6, 8`). Matches Vanilla Java 26.3.
- **Locking:** `repeater_is_locked_dim` (`components_diodes.goose:177-196`) checks `dir_left(f)` and `dir_right(f)` for powered repeaters or comparators facing into the repeater; `update_repeater_state_dim` (`components_diodes.goose:225-236`) updates `locked` immediately and skips scheduling while locked. Matches Vanilla `RepeaterBlock.isLocked`.
- **Diode Priority:** `diode_should_prioritize_dim` (`components_diodes.goose:145-155`) and `diode_tick_priority_dim` (`components_diodes.goose:165-173`) assign `EXTREMELY_HIGH (-3)` when facing into another diode, `VERY_HIGH (-2)` when turning OFF, and `HIGH (-1)` when turning ON. Matches Vanilla `DiodeBlock.checkTickOnNeighbor`.

### Comparators (`src/world/redstone/components.goose`)
- **Compare & Subtract Modes:** `compute_comparator_output_dim` (`components.goose:195-227`) implements `rear > side ? rear - side : 0` in `subtract` mode and `rear >= side ? rear : 0` in `compare` mode, scheduled with a 2-tick delay (`schedule_comparator_check_dim`, `components.goose:233-243`).
- **Side Input:** `comparator_side_input_dim` (`components.goose:171-193`) reads redstone wire, redstone blocks (`15`), side-facing powered repeaters (`15`), and side-facing comparators (analog output). Matches Vanilla `DiodeBlock.getAlternateSignalAt`.
- **Container & Blockstate Signals:**
  - `comparator_fullness_signal` (`components.goose:66-70`) implements `0` when empty, else `floor((fill_sum / total_slots) * 14.0) + 1` clamped `[1..15]`.
  - `comparator_container_signal_dim` (`components.goose:74-169`) covers chests/double-chests, furnaces, hoppers, dispensers, shulker boxes, jukeboxes, lecterns, chiseled bookshelves, and decorated pots.
  - `comparator_blockstate_signal` (`components.goose:20-62`) covers composter (`0..8`), water/powder_snow cauldron (`0..3`), lava cauldron (`3`), cake (`(7 - bites) * 2`), beehive/bee_nest (`0..5`), respawn_anchor (`1->3, 2->7, 3->11, 4->15`), end_portal_frame (`15`), jukebox (`15`), and copper_bulb (`15`).
  - **Gap:** `minecraft:crafter` is not handled in `comparator_blockstate_signal` (Vanilla Java `CrafterBlock` outputs `0..9` based on non-empty + disabled slots). `schedule_comparator_check_dim` (`components.goose:236`) also passes `container_rear = -1`, relying on `tick_comparator_with_containers` (`ticks.goose:272-290`) when block-entity containers change.

### Observers (`src/world/redstone/components.goose`)
- **Pulse & Delay:** `notify_observers_dim` (`components.goose:247-262`) schedules a `2`-game-tick (`1` redstone tick) `TICK_KIND_REDSTONE` tick when `!powered` and the observer faces the changed block (`dir_opposite(dir)`). `ticks.goose:292-312` (`tick_observer`) sets `powered=true` and schedules another `2`-game-tick tick to turn `powered=false`.
- **Vanilla Java 26.3 Note:** In Vanilla Java `ObserverBlock`, the delay before turning ON and the active pulse duration are both **2 game ticks (1 redstone tick)** (`scheduleTick(pos, this, 2)`), not 1 game tick. The existing `2`-game-tick implementation matches Vanilla Java 26.3.

### Redstone Torches (`src/world/redstone/components_diodes.goose`)
- **Inversion & Burnout:** `record_torch_toggle` (`components_diodes.goose:65-96`) prunes toggle timestamps older than `60` ticks (`TORCH_BURNOUT_WINDOW`, `types.goose:26`), triggers burnout at `>= 8` turn-offs (`TORCH_BURNOUT_LIMIT`, `types.goose:25`), and sets `burned_until = now_tick + 160` (`TORCH_BURNOUT_COOLDOWN`, `types.goose:27`). `schedule_torch_check_dim` (`components_diodes.goose:129-140`) schedules `2` ticks normally or `rem` ticks while burned out. `torch_should_be_unlit_dim` (`components_diodes.goose:98-123`) checks direct attached-block emission and strong/wire power into opaque attached conductors. Matches Vanilla `RedstoneTorchBlock`.

### Daylight & Sculk Sensors (`src/world/redstone/components.goose`)
- **Daylight Detector:** `compute_daylight_detector_power` (`components.goose:306-330`) matches Vanilla `DaylightDetectorBlock.updateSignalStrength` (`sky_light - sky_darken`, inverted `15 - sig`, normal `round(sig * cos(adj_angle))` clamped `[0..15]`).
  - **Discrepancy (Fixed):** `DAYLIGHT_DETECTOR_TICK_INTERVAL` (`components.goose:300`) was `10` ticks instead of Vanilla Java's `20`-tick periodic update (`level.getGameTime() % 20L == 0L`).
- **Sculk Sensors (Missing):** Neither `minecraft:sculk_sensor` nor `minecraft:calibrated_sculk_sensor` is implemented in `src/world/redstone/components.goose` or anywhere in `src/world/redstone/` (verified via `rg` across `src/world/`). Vanilla Java requires vibration game-event listening, `sculk_sensor_phase` (`inactive` / `active` / `cooldown`), `30`t active (`10`t for calibrated) + `10`t cooldown timers, distance-based signal strength (`1..15`), and `calibrated_sculk_sensor` side-input frequency filtering (`1..15`).

---

## 2. Fixes Made

- `src/world/redstone/components.goose:300`: Updated `DAYLIGHT_DETECTOR_TICK_INTERVAL` from `10` to `20` to match Vanilla Java 26.3 `DaylightDetectorBlock.tickEntity` (20-tick update interval).

---

## 3. Verification Needs

1. Run `goose build` and redstone unit/differential tests (excluded per task rules) to verify `DAYLIGHT_DETECTOR_TICK_INTERVAL = 20` compiles and passes daylight detector timing checks.
2. Implement `minecraft:sculk_sensor` and `minecraft:calibrated_sculk_sensor` across `redstone/types.goose`, `redstone/power.goose`, `redstone/components.goose`, and `redstone/ticks.goose` (requires vibration event hooks).
3. Add `minecraft:crafter` analog output (`0..9`) to `comparator_blockstate_signal` / container store integration.
