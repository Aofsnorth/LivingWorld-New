# Work Package BP9+BP10 — Java 26.3 Redstone Component Parity

- **Branch**: `wp/s3-bp9-bp10` (base `main@b72317f`; prior work `wp/s3-bp8`)
- **Owned paths**:
  - `src/world/redstone/{power,components,propagate,ticks,types}.goose`
  - `src/world/redstone.goose`
  - `tests/test_bp9_bp10_redstone.goose`
  - `tests/test_area05_redstone.goose`
  - `docs/work/BP9_BP10.md`

## Audit & Parity Changes

### `src/world/redstone/power.goose`
- **Target block & daylight detector power**: Added `is_target_block`, `is_daylight_detector`, included `minecraft:target` in `is_power_source` and `emitted_power_in_dir` (weak power `0..15`, strong power `0`, dust redirection already enabled via `wire_connects_to_neighbor`).
- **Sturdy top-face `canSurvive` parity**: Added `has_sturdy_top_face` rejecting bottom slabs (`type=bottom`) and bottom stairs (`half=bottom`) while allowing full blocks, glass, glowstone, top/double slabs, and top stairs; extended `can_survive_dim` to cover comparators as well as wire and repeaters.
- **Transparent-block diode behavior (glass / top slab / glowstone upward-only)**: Added `is_transparent_diode_block`, `wire_can_propagate_up`, `wire_can_propagate_down`, and exact vanilla Java 26.3 `calculate_wire_target_strength` (enforces 15->0 attenuation and blocks downward propagation off transparent blocks).

### `src/world/redstone/components.goose`
- **Diode tick priority**: Added `TICK_PRIORITY_EXTREMELY_HIGH (-3)`, `TICK_PRIORITY_VERY_HIGH (-2)`, `TICK_PRIORITY_HIGH (-1)`, `TICK_PRIORITY_NORMAL (0)`, `diode_should_prioritize`, and `diode_tick_priority`, wired into `update_repeater_state` and `schedule_comparator_check`.
- **Repeater side-locking**: Extended `repeater_is_locked` to also detect active side comparators via `get_comparator_output`.
- **Redstone torch inversion & burnout**: Added `torch_burnout_remaining_dim`; fixed `torch_should_be_unlit` to match vanilla `SignalGetter.getSignal` (turns off when mounted directly on a power source like `redstone_block`, and only conducts through an opaque attached block from strong/wire inputs, not adjacent weak-only sources).
- **Comparator container fullness**: Extracted `comparator_fullness_signal(fill_sum, total_slots, has_any)` (`empty -> 0`, else `floor(1 + 14 * fullness)` clamped `1..15`) and wired into `comparator_container_signal`.
- **Daylight detector (normal & inverted)**: Added `compute_daylight_detector_power` (exact vanilla `DimensionType.timeOfDay` + `cos` sun-angle formula for normal mode, `15 - (sky - darken)` for inverted mode) and `update_daylight_detector`.
- **Target block**: Added `target_hit_power` (bullseye 15 to edge 1), `target_pulse_duration` (20t arrow / 8t non-arrow), `trigger_target_block`, and `reset_target_block`.
- **Buttons, pressure plates, observers**: Added `button_pulse_ticks` (30t wood / 20t stone & blackstone), `pressure_plate_signal` (wood/stone/light/heavy weighted), `pressure_plate_release_delay` (10t weighted / 20t wood & stone), and `notify_observers_dim`.

## Live Java 26.3 Oracle Fix (`wp/s3-bp9-bp10`)

- **Reproduced baseline diff**: `bp9_bp10_redstone` `2/3 PASS` (`1` diff in `redstone_daylight_detector_target_and_observer`: `block[1,64,20]` vanilla `13057` `daylight_detector[inverted=true,power=11]` vs candidate `13046` `daylight_detector[inverted=true,power=0]`).
- **Root cause**: `update_daylight_detector` existed in `components.goose` and was called on right-click inversion (`interact.goose`), but newly placed/updated daylight detectors were neither evaluated in `propagate_collect` nor periodically polled via scheduled redstone ticks after `/time set`.
- **Changes (owned paths only)**:
  - `src/world/redstone/components.goose`: Added `DAYLIGHT_DETECTOR_TICK_INTERVAL` (`10` ticks) and `schedule_daylight_detector_tick` (Overworld-only, deduplicated via `world::schedule_tick`).
  - `src/world/redstone/propagate.goose`: Pre-update any seed `daylight_detector` before Phase 2 wire relaxation (so adjacent wires immediately observe its computed power on placement/update), and update + schedule periodic polling for `daylight_detector` targets in Phase 4.
  - `src/world/redstone/ticks.goose`: Added `tick_daylight_detector` and wired `is_daylight_detector(cur)` into `tick_scheduled` (re-schedules while present, emits `notify_observers_dim` + `propagate_from` on state change, stops automatically when broken).
  - `tests/test_bp9_bp10_redstone.goose`: Added live scheduled-tick regression coverage in `test_daylight_detector()` for placement propagation at noon (`6000`), automatic midnight update (`18000`) to `normal=0`/`wire=0`/`inverted=11`, and clean polling stop after removal.
- **Verified live Java 26.3 oracle result**: `bp9_bp10_redstone` **3/3 PASS, 0 diffs** (`block[1,64,20] = 13057` matching vanilla Java 26.3).

## Interface Change Requests (ICRs) for Unowned Shared Hooks

1. **Chunk-load / `/fill` daylight detector bootstrap (unowned)**:
   - Placed/updated daylight detectors now self-schedule via `propagate_collect` and `tick_scheduled`. If pre-existing daylight detectors are loaded from persisted chunks or created via `/fill` without calling `propagate_collect`, chunk-load or `/fill` should call `redstone::schedule_daylight_detector_tick(w, dim, x, y, z)`.
2. **Projectile impact hook for `minecraft:target` (unowned)**:
   - On projectile impact with `minecraft:target`, call `redstone::trigger_target_block(w, dim, x, y, z, redstone::target_hit_power(u, v), is_arrow)` followed by `redstone::propagate_from(w, x, y, z)`.
