# PL4 — Environmental Damage & Vitals Exact Tick Order & Feedback

- **Branch / Worktree**: `wp/s6-pl4` (`.cache/worktrees/s6-pl4`)
- **Port Range**: `25300-25399`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Oracle-Verified Java 26.3 Fire, Lava, Cactus, Magma, Drowning, Fall & Absorption (`src/entity/player/{types,effects,vitals_damage,vitals}.goose`)**:
   - **Fire**: Exact `-20..-1` contact timer, dry reset to `-20`, 8s (`160` tick) ignition at `0`, `BaseFireBlock` RNG `+1..+2` contact refresh, `in_fire` (armor-checked) vs `on_fire` (armor-bypassing on 20-tick boundary), Fire Resistance still igniting/tracking `fire_ticks` while blocking damage, and water extinguishing to `-20` with `fire_extinguished = true`.
   - **Lava, Cactus & Magma**: 10-tick damage intervals, 4 HP lava + 300-tick burn, magma sneaking/Fire Resistance immunity, `fire_damage` gamerule support via `tick_player_environment_with_rules`.
   - **Drowning**: 300 max air, `-1/tick` underwater, `-20 -> 0` 2 HP damage (`drowning_only` flag), `+4/tick` recovery without erroneous Java `0 -> 300` reset, `drowning_damage` gamerule support.
   - **Fall Damage**: `VANILLA_FALL_SAFE_BLOCKS = 3.0`, Survival + Adventure (`0 || 2`), Creative/Spectator reset, Protection + Feather Falling EPF, `fall_damage` gamerule flag in `update_movement_at_ns_rules`.
   - **Absorption**: Shield-first `apply_absorbed_health_loss`, auto-removal of `EFFECT_ABSORPTION` on depletion, `last_damage_absorbed_only` flag, `has_last_death`/`last_death_pos` recording.
2. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl4_env_damage_fire_drowning_fall_absorption`.

## Interface Change Requests (ICRs)
- **ICR-PL4-01 (`src/protocol/java/transport.goose`, `src/server/server_loop.goose`)**: Pass `fire_damage`/`drowning_damage`/`fall_damage` gamerule flags and emit `UpdateAttributes` (`max_absorption`) + metadata index 17 for absorption shield changes, suppressing `SetHealth` when `p.last_damage_absorbed_only` is true.
- **ICR-PL4-02 (`src/entity/player/types.goose`, `src/entity/player/vitals.goose`, `src/entity/player/vitals_damage.goose`)**: Add `last_hurt: f64` to `Player` and unify environmental damage (`lava`, `cactus`, `hotFloor`, `drown`, `in_fire`, `on_fire`, `fall`, `inWall`, `freeze`) onto vanilla Java 26.3 mixed-source hurt immunity (`invuln_ticks > 0` applies positive differential `raw_damage - last_hurt` without resetting `invuln_ticks`, instead of independent per-hazard cooldowns `lava_tick_cooldown` / `void_tick_cooldown` and flat `invuln_ticks > 0` rejection).
- **ICR-PL4-03 (`src/server/server_loop.goose`, `src/entity/player/vitals.goose`, `src/protocol/java/transport.goose`)**: Wire `player::tick_player_suffocation(p, w)` and `player::tick_player_powder_snow_freeze(p, w, w.freeze_damage)` into the 20 Hz server environment tick loop, emit `damage_event` (`in_wall` / `freeze`) + `SetHealth` + hurt feedback on damage, and sync `p.frozen_ticks` (clamped `0..140`) via Java entity metadata index 7 (`DATA_TICKS_FROZEN`).
- **ICR-PL4-04 (`src/entity/player/vitals.goose`)**: Reconcile `tick_player_environment` gamerule wiring so `fire_damage` and `drowning_damage` gamerule flags are enforced directly in the main `tick_player_motion_and_environment` path called by `server_loop.goose`.

## Squad 6 W5 Live Java 26.3 Oracle Audit (`wp/s6-w5` from `main @ b72317f`)
- **Worktree / Scratch / Ports**: `.cache/worktrees/s6-w5`, `.cache/tmp/S6_w5`, `GOOSE_HOME=.cache/tmp/S6_w5_goose`, ports `25400-25499` (`drowning_feedback.py` & `fire_contact_fixture.py` enforce `>= 39800` and ran on isolated ports `45430-45452`).
- **Python Difftest Unit Tests**: `test_fire_contact_fixture.py` + `test_damage_metadata.py`: **10/10 PASS**.
- **Live Java 26.3 Oracle Difftest Matrix**:
  - `fall_damage_fixture.py` (`safe_3`, `small_5`, `big_9`): **3/3 PASS (0 diffs)** — exact match on final HP (`20.0`, `18.0`, `14.0`), `damage_event` (`fall`), observer sounds (`small_fall`/`big_fall`, `block.stone.fall`, `entity.player.hurt`), victim metadata (`090341900000ff`, `090341600000ff`), and motion count (`0`, `1`, `1`).
  - `fatal_fall_fixture.py` (`fatal_25`): **1/1 PASS (0 diffs)** — exact match on final HP (`0.0`), owner packet sequence (`8/8`), and observer packet sequence (`10/10` including `player_combat_kill`, `system_chat`, `entity_event`, `set_entity_data`, `set_entity_motion`, `set_health`, `remove_entities`).
  - `damage_feedback.py --hazard cactus --wall-clock --check-feedback`: **PASS (0 contract diffs)** — oracle `PASS`, candidate `PASS`, 4/4 damage events, final HP `16.0` vs `16.0`.
  - `damage_feedback.py --hazard lava --wall-clock`: **PASS (0 hit-count/HP diffs)** — 4/4 damage events, final HP `4.0` vs `4.0` (4.0 HP / 10 ticks).
  - `damage_feedback.py --hazard magma --wall-clock`: **1 wall-clock boundary diff** — oracle 4 hits (final HP `16.0`) vs candidate 3 hits (final HP `17.0`) in wall-clock window; per-hit damage `1.0` HP and `hotFloor` cause verified.
  - `drowning_feedback.py --compare`: **Focused PASS (0 focused diffs)** — `focused_ok: true`, `failures: [[], []]` (3 nonlethal hits `20 -> 18 -> 16 -> 14`, air `-1/tick`, `-20 -> 0` damage, `+4/tick` recovery); `strict_differences: 374` (wall-clock timing / entity ID / sound seed).
  - `fire_contact_fixture.py` (`continuous`, `interrupted`, `resistant` vs `java-tick-agent`):
    - `continuous`: `deterministic_ignition_prefix: ok=True` (ignition offset `26`), `extinguish_offsets: 61/61`, `victim/observer body_match: True` (`in_fire` @ 7, 17; `on_fire` @ 27, 53); `focused_ok: False` only due to `on_ground=None` in `tick-agent.jar` + 1-tick `BaseFireBlock` RNG `+1/+2` variance at offset 27 (`161` vs `160`).
    - `interrupted`: `deterministic_ignition_prefix: ok=True`, `extinguish_offsets: 75/75`, 5/5 hits (`in_fire` @ 7, 21, 31; `on_fire` @ 41; final `on_fire` @ 66 vs 65 from 1-tick `BaseFireBlock` RNG `+1/+2`).
    - `resistant`: `deterministic_ignition_prefix: ok=True`, `extinguish_offsets: 57/57`, `body_match: True` (`0/0` damage packets), **0** non-`on_ground` state diffs across all 162 tick samples.
- **Owned-Path Fixes in `src/entity/player/vitals_damage.goose`**:
  1. **Fall Damage EPF Stacking (`update_movement_at_ns_rules`)**: Combined `p.protection_epf + p.feather_falling_level * 3` additively under the single `PROTECTION_EPF_CAP` (20) instead of multiplying `vanilla_fall_damage(..., feather_falling_level)` by `after_protection(..., protection_epf)`.
  2. **Powder Snow Freeze Cadence & Fire-Thaw (`tick_player_powder_snow_freeze`)**: Fixed `frozen_ticks` stalling at `180` (which caused freeze damage every 10 ticks instead of every 40 ticks) by cycling `140 -> 180 -> 140` on each 40-tick damage boundary, guarded freezing when `p.on_fire`, and routed damage through `apply_damage_with_epf_cause(..., p.protection_epf, "freeze")` so Protection EPF applies and `record_damage_cause` only fires on positive damage.
  3. **Suffocation Protection EPF & Cause Guard (`tick_player_suffocation`)**: Routed suffocation damage through `apply_damage_with_epf_cause(p, 1.0, false, true, p.protection_epf, "inWall")` so Protection EPF applies and `record_damage_cause` is not recorded when Resistance negates damage.

