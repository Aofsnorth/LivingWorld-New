# VP-WS02: `src/world/weather_sleep.goose` Vanilla Java 26.3 Parity Audit

## Scope & Ownership
- **Agent / WP:** WS02 (`VP-WS02`).
- **Owned paths:** `src/world/weather_sleep.goose`, `docs/work/VP-WS02.md`.
- **Build/run rule:** `goose build`, `goose run`, and `server.jar` were **not** executed per task rules.
- **Code changes made:** **None** in `src/world/weather_sleep.goose` — every invariant in `weather_sleep.goose` matches Vanilla Java `26.3` (`SleepStatus.java`, `Player.java`, `ServerLevel.java`). Four real sleep/wake/weather/bed discrepancies were identified in **out-of-ownership** sibling files and are documented below for their respective owners.

---

## 1. Verified Parity in `src/world/weather_sleep.goose` (No Change Needed)

| Vanilla Java 26.3 Requirement | `src/world/weather_sleep.goose` Citation | Status |
| :--- | :--- | :--- |
| Clear-sky sleep window `[12542..23459]` inclusive | `:13-14`, `:35` (`SLEEP_CLEAR_MIN_TOD`, `SLEEP_CLEAR_MAX_TOD`, `can_sleep_at`) | **Exact Match** (normalizes negative/multi-day `day_time` via `weather_time.goose:23-26`) |
| Rain sleep window `[12010..23991]` inclusive | `:15-16`, `:32-34` (`SLEEP_RAIN_MIN_TOD`, `SLEEP_RAIN_MAX_TOD`, `can_sleep_at`) | **Exact Match** |
| Thunderstorm always sleepable | `:30` (`if thundering { return true; }`) | **Exact Match** |
| `playersSleepingPercentage` cap (`<= 100`, `101+` disables skip) | `:17`, `:39-41` (`SLEEP_MAX_PERCENTAGE = 100`, `can_sleep_through_nights`) | **Exact Match** (`ServerLevel.canSleepThroughNights()`) |
| `sleepersNeeded(pct) = max(1, ceil(active * pct / 100))` | `:44-51` (`sleepers_needed`) | **Exact Match** (`0` / negative `pct` and `active <= 0` return `1`; integer ceil `(scaled + 99) / 100`) |
| 100-tick deep sleep timer (`sleeping && sleepCounter >= 100`) | `:12`, `:54-56` (`SLEEP_DURATION_TICKS = 100`, `is_deep_sleeping`) | **Exact Match** (`Player.isSleepingLongEnough()`) |
| Spectator exclusion & `SleepStatus` aggregation | `:64-73`, `:80-96` (`sleep_status_add_player`, `are_enough_sleeping`, `are_enough_deep_sleeping`, `should_skip_night`) | **Exact Match** (`SleepStatus.update()` + `ServerLevel` dual check) |

---

## 2. Out-of-Ownership Discrepancies Found in the Sleep/Wake Pipeline

1. **HIGH — `w.daytime` wrap-around destroys post-wake monotonic day count & moon phase (`src/world/world/tick.goose:115-120`):**
   - `weather::next_morning_time(day_time)` (`src/world/weather_time.goose:58-62`) and `world::skip_night_sleep` (`src/world/world/tick.goose:75`) correctly advance `w.daytime` monotonically to the next `dayTime % 24000 == 0` boundary (`24000`, `48000`, ...).
   - However, `tick_budgeted` (`src/world/world/tick.goose:115-120`) executes `w.daytime++; if w.daytime >= DAY_LENGTH_TICKS { w.daytime = 0; }`, so on the **very next tick after waking at `24000`**, `w.daytime` resets to `0`, erasing day count and moon phase (`(dayTime / 24000) % 8`).
   - **Recommended fix (owner: `src/world/world/tick.goose`):** Remove the `if w.daytime >= DAY_LENGTH_TICKS { w.daytime = 0; }` clamp so `w.daytime` advances monotonically like `weather::advance_day_time` (`src/world/weather_time.goose:65-69`).
2. **MEDIUM — Weather reset & sleep-eligibility predicate drift (`src/world/weather.goose:159-189`, `src/world/world/tick.goose:60-67`, `src/world/interact/functional_doors.goose:329-336`):**
   - Vanilla `ServerLevel.tick()` calls `resetWeatherCycle()` on wake only when `isRaining()` (`rainLevel > 0.2`) and `doWeatherCycle == true`.
   - `weather::reset_on_sleep` (`src/world/weather.goose:159-174`) resets whenever `rain_level > 0.0 || thunder_level > 0.0` (including fading Clear-phase drizzle `<= 0.2`), and `world::can_sleep` (`src/world/world/tick.goose:60-67`) / `interact::can_sleep_in_overworld` (`src/world/interact/functional_doors.goose:329-336`) check only `weather_state.phase` instead of `weather::is_raining` / `weather::is_thundering` (whereas `weather::perform_sleep_skip` at `src/world/weather.goose:181-182` ORs both).
3. **LOW — Uncapped `p.sleep_ticks` (`src/entity/player/vitals.goose:263`):**
   - `p.sleep_ticks++` increments unbounded while sleeping; Vanilla `Player.tick()` caps `sleepCounter` at `100` (`SLEEP_DURATION_TICKS`). Harmless for `>= 100` checks, but diverges if `sleep_ticks` is inspected directly.
4. **LOW — Nether/End bed explosion fire flag (`src/world/interact/functional_doors.goose:368-386`):**
   - `interact_bed` correctly destroys both halves of the bed for `dim != world::DIM_OVERWORLD` and sets `res.trigger_explosion = true; res.explosion_power = 5.0;` with `minecraft:entity.generic.explode` (`4.0`, `1.0`), matching Vanilla `BedBlock.useWithoutItem` power `5.0F`. `InteractResult` does not explicitly expose `create_fire = true` (relies on caller explosion dispatch to spawn fire).

---

## 3. Verification Needs (Pending Prime Orchestrator Build/Test Gate)
- No files in `src/` were modified; existing coverage in `tests/test_area12_ws1_time_weather.goose:211-304` (`test_sleep_eligibility_timer_and_percentage`), `tests/test_area12_world_systems.goose:271-297`, `tests/test_area04_block_physics.goose:822-853`, and `tests/test_bp12_14_interact.goose:131-185` remains valid.
- When the out-of-ownership `src/world/world/tick.goose:117-119` wrap-around fix lands, add a regression test asserting that ticking `tick_budgeted` once after `skip_night_sleep` at `w.daytime == 24000` produces `w.daytime == 24001` (preserving day `1` and `moon_phase == 1`), not `0`.
