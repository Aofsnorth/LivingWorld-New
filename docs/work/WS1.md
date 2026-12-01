# Squad 7 — WS1 Report: Time, Weather & Sleep Parity

- **Branch / Worktree**: `wp/ws1-time-weather` (`D:\LivingWorld-New\.cache\worktrees\WS1`)
- **Targets**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, verified directly against `.cache/mc-26.3/versions/26.3/server-26.3.jar` via `javap -c -p`) and Minecraft Bedrock Edition `26.66` (Protocol `2225`).
- **Owned Paths Modified / Created**:
  - `src/world/weather_time.goose` (new)
  - `src/world/weather_sleep.goose` (new)
  - `src/world/weather.goose` (updated)
  - `tests/test_area12_ws1_time_weather.goose` (new)
  - `docs/work/WS1.md` (this report)

---

## 1. Oracle Audit & Diffs Found (vs. Java 26.3 `server-26.3.jar` & Bedrock 26.66)

### A. Inside Owned Paths (`src/world/weather*.goose`) — **FIXED**
1. **Lightning Threshold Mismatch (`src/world/weather.goose:roll_lightning_chunk`)**:
   - *Oracle (`ServerLevel.tickThunder` + `Level.isRaining` / `Level.isThundering`)*: Lightning requires `isRaining()` (`rainLevel > 0.2`) **and** `isThundering()` (`getThunderLevel(1.0) > 0.9`, where `getThunderLevel(delta) = lerp(delta, oThunderLevel, thunderLevel) * getRainLevel(delta)`).
   - *Before*: `roll_lightning_chunk` checked `w.rain_level < 0.2 || w.thunder_level < 0.2`, allowing strikes as early as tick 20 of a thunderstorm ramp instead of tick 91+.
   - *Fix*: Added `is_raining`, `is_thundering`, `get_rain_level`, `get_thunder_level`, `can_lightning_strike_at`, and `roll_skeleton_horse_trap`; updated `roll_lightning_chunk` to require `is_raining(w) && is_thundering(w)`.
2. **Multiplicative Thunder Level in Sky Brightness (`src/world/weather.goose:sky_brightness_factor`)**:
   - *Oracle (`Level.getThunderLevel`)*: Effective thunder level is `thunderLevel * rainLevel`.
   - *Before*: Used raw `w.thunder_level`, darkening the sky even if `rain_level == 0.0`.
   - *Fix*: Uses `w.thunder_level * w.rain_level` (matches `0 / 3 / 5` darkening at full Clear / Rain / Thunder and matches vanilla during transitions).
3. **Previous-Tick Level Tracking (`o_rain_level`, `o_thunder_level`)**:
   - *Oracle (`Level.java`)*: Tracks `oRainLevel` and `oThunderLevel` every tick for partial-tick interpolation (`getRainLevel(delta)`, `getThunderLevel(delta)`).
   - *Fix*: Added `o_rain_level` and `o_thunder_level` to `WeatherState` and updated `tick()` / `reset_on_sleep()`.
4. **Vanilla Dual-Timer Weather Cycle & RNG Bounds (`ServerLevel.advanceWeatherCycle`)**:
   - *Oracle (`ServerLevel.<clinit>` & `advanceWeatherCycle`)*: Independent `clearWeatherTime`, `rainTime`/`raining`, and `thunderTime`/`thundering` with inclusive `UniformInt` ranges:
     - `RAIN_DELAY`: `12000..180000` ticks
     - `RAIN_DURATION`: `12000..24000` ticks
     - `THUNDER_DELAY`: `12000..180000` ticks
     - `THUNDER_DURATION`: `3600..15600` ticks
   - *Fix*: Implemented `VanillaWeatherCycle` (`vanilla_set_clear`, `vanilla_set_rain`, `vanilla_set_thunder`, `vanilla_reset_weather_cycle`, `vanilla_tick`, `vanilla_get_rain_level`, `vanilla_get_thunder_level`, `vanilla_is_raining`, `vanilla_is_thundering`) while preserving full backwards compatibility with `WeatherState` and existing `tests/test_area12_world_systems.goose`.
5. **Time of Day, Moon Phases, & Wake-Up Time (`src/world/weather_time.goose`)**:
   - *Oracle (`ClockTimeMarker.resolveTimeToMoveTo` for `WAKE_UP_FROM_SLEEP`, `DAY_LENGTH_TICKS = 24000`)*:
     - `moon_phase(dayTime) = (dayTime / 24000) % 8` (`0..7`, brightness `[1.0, 0.75, 0.5, 0.25, 0.0, 0.25, 0.5, 0.75]`).
     - `next_morning_time(dayTime) = dayTime + (24000 - (dayTime % 24000))` (monotonically advances to the next day boundary so day count & moon phase advance on sleep).
     - `advance_day_time(dayTime, doDaylightCycle, alwaysDay)` increments monotonically without wrapping at `24000`.
6. **Sleep Eligibility, 100-Tick Deep Sleep Timer, & `playersSleepingPercentage` (`src/world/weather_sleep.goose`)**:
   - *Oracle (`SleepStatus.java`, `Player.isSleepingLongEnough`, `ServerLevel.canSleepThroughNights`)*:
     - Clear window: `12542..23459`; Rain window: `12010..23991`; Thunder: always sleepable.
     - `SLEEP_DURATION_TICKS = 100`.
     - `can_sleep_through_nights(pct) = pct <= 100`.
     - `sleepers_needed(active, pct) = max(1, ceil(active * pct / 100.0))` (spectators excluded).
     - Implemented `SleepStatus`, `can_sleep_at`, `sleepers_needed`, `is_deep_sleeping`, `are_enough_sleeping`, `are_enough_deep_sleeping`, `should_skip_night`, and `perform_sleep_skip`.

---

## 2. Interface Change Requests (Outside Owned Paths — NOT Edited by WS1)

The following files are outside WS1's owned paths and require small wiring updates by their respective owners to connect WS1's verified `weather::*` helpers into the live server loop and commands:

1. **`src/world/world/tick.goose`** (World tick & sleep):
   - `tick_budgeted`: Replace `w.daytime++; if w.daytime >= DAY_LENGTH_TICKS { w.daytime = 0; }` with `w.daytime = weather::advance_day_time(w.daytime, w.day_night_cycle, w.always_day);` so `dayTime` progresses monotonically and moon phases advance across days.
   - `set_daytime`: Preserve monotonic non-negative `t` instead of `t % DAY_LENGTH_TICKS`.
   - `can_sleep`: Delegate to `weather::can_sleep_at(w.daytime, weather::is_raining(w.weather_state) || w.weather_state.phase != weather::Phase.Clear, weather::is_thundering(w.weather_state) || w.weather_state.phase == weather::Phase.Thunder)`.
   - `skip_night_sleep`: Replace `w.daytime = 0;` with `w.daytime = weather::next_morning_time(w.daytime);` so sleeping advances the day counter & moon phase.
2. **`src/command/cmd_world.goose`** (`/time` command):
   - `/time query day`: Return `(w.daytime / weather::DAY_LENGTH_TICKS) % 2147483647` instead of `w.age / 24000`.
   - `/time query daytime`: Return `weather::time_of_day(w.daytime)` instead of raw `w.daytime`.
   - `/time add <delta>`: Add `delta` monotonically (`max(0, w.daytime + delta)`) instead of wrapping `% 24000`.
3. **`src/command/gamerule.goose` & `src/world/world/types.goose`** (`playersSleepingPercentage`):
   - Add `players_sleeping_percentage: i32 = 100` to `world::World` and sync `idx == 15` in `sync_gamerule_to_world` (and call `sync_gamerule_to_world` for int gamerules in `cmd_world.goose`).
4. **`src/server/server_loop.goose`** (100-tick sleep timer night-skip):
   - Each tick, build `weather::SleepStatus` across online non-spectator players using `weather::sleep_status_add_player(ss, p.gamemode == 3, p.sleeping, p.sleep_ticks)`.
   - When `weather::should_skip_night(ss, w.players_sleeping_percentage)`: call `world::skip_night_sleep(w)`, wake all sleeping players (`player::wake_up`), broadcast updated time (`crossplay::broadcast_time`) and weather (`crossplay::broadcast_weather`).
5. **`src/protocol/java/play_world.goose` (line 457) & `src/protocol/bedrock/play_blocks.goose` (line 916)**:
   - Replace hardcoded `(tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder` with `world::can_sleep(w)` so rain window (`12010..23991`) and exact clear bounds (`12542..23459`) match Java 26.3 & Bedrock 26.66.
6. **`tests/run_tests.goose`**:
   - Register `import test_area12_ws1_time_weather;` and call `test_area12_ws1_time_weather::run_all();`.
7. **`tests/test_area12_world_systems.goose`** (line 255):
   - Once `tick.goose` switches to monotonic `daytime`, update `assert(w.daytime == 2)` -> `assert(w.daytime == 24002 && weather::time_of_day(w.daytime) == 2)` and `skip_night_sleep` expectations from `0` to `24000`.

---

## 3. Verification Gate Results

| Gate Command | Result | Notes |
| :--- | :---: | :--- |
| `goose format --check src tests tools livingworld.goose` | **PASS** | 0 formatting diffs |
| `goose check livingworld.goose` | **PASS** | 0 errors, 0 warnings |
| `goose check tests/run_tests.goose` | **PASS** | 0 errors, 0 warnings |
| `goose check tests/test_area12_ws1_time_weather.goose` | **PASS** | 0 errors, 0 warnings |
| `goose run tests/run_tests.goose` | **PASS** | All suites passed |
| `goose run tests/test_area12_ws1_time_weather.goose` | **PASS** | `[PASS] test_area12_ws1_time_weather` |
| `goose run tests/test_area12_world_systems.goose` | **PASS** | `[PASS] test_area12_world_systems` (no regressions) |
| `goose build -o .cache/tmp/WS1/livingworld.exe livingworld.goose` | **PASS** | Built `D:\LivingWorld-New\.cache\tmp\WS1\livingworld.exe` (`BUILD_EXIT=0`, 0 warnings) |

---

## 4. Blockers / Notes
- Live runtime wiring of monotonic `dayTime`, `playersSleepingPercentage` night-skip loop, and bed-interact window unification requires the Interface Change Requests in Section 2 (outside WS1's owned paths).
- Acyclic DAG verified: `src/world/weather*.goose` imports only `std` and `core.config` (zero `src/protocol/*` imports).
