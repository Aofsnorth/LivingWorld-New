# Work Package BP9+BP10 — Java 26.3 Redstone Component Parity

- **Branch**: `wp/s3-bp8` (base `836d04f`)
- **Owned paths**:
  - `src/world/redstone/power.goose`
  - `src/world/redstone/components.goose`
  - `tests/test_bp9_bp10_redstone.goose`
  - `tools/difftest/scenarios/bp9_bp10_redstone.json`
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

## Interface Change Requests (ICRs) for Unowned Shared Hooks

1. **`src/world/redstone/propagate.goose` (owned by BP7/BP8)**:
   - In `propagate_collect` Phase 2 downward relaxation (around line 193), gate step-down propagation with `wire_can_propagate_down(w, cx, cy, cz, d)` instead of only `!is_opaque_conductor(world::get_block(w, nx, cy, nz))` so live `propagate_from` enforces transparent-block upward-only diode behavior.
   - In `propagate_collect` Phase 4, break unsupported comparators via `can_survive(w, tx, ty, tz, blk)` mirroring `update_repeater_state`.
2. **`src/world/redstone/ticks.goose` (owned by BP7/BP8)**:
   - In `tick_scheduled`, handle `is_target_block(cur)` by calling `reset_target_block(w, st.dim, st.x, st.y, st.z)` followed by `notify_observers_dim` and `propagate_from`.
   - In `tick_repeater`, pass `diode_tick_priority(w, x, y, z, cur)` when rescheduling OFF after a short pulse.
   - In `tick_torch`, call `torch_burnout_remaining_dim(w, dim, x, y, z)` for multi-dimension parity.
3. **`src/world/redstone/interact.goose` (unowned)**:
   - On `daylight_detector` right-click inversion toggle, call `update_daylight_detector(w, world::DIM_OVERWORLD, x, y, z)` and `propagate_from(w, x, y, z)`.
4. **World tick / projectile hit hooks (unowned)**:
   - Call `update_daylight_detector` every 20 ticks for loaded daylight detectors (matching vanilla `DaylightDetectorBlockEntity` tick cadence).
   - On projectile impact with `minecraft:target`, call `trigger_target_block(w, dim, x, y, z, target_hit_power(u, v), is_arrow)` + `propagate_from`.
