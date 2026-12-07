# VP-WS01: Weather Cycle, Sky Darkening, Day Time & Moon Phases

- **Owner:** Agent WS01 (`sub_58`)
- **Target:** Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66`
- **Owned Files Audited:**
  - `src/world/weather.goose` (410 lines)
  - `src/world/weather_time.goose` (69 lines)
- **Code Changes:** None required (verified parity across dual-timer weather cycle, rain/thunder levels, sky darkening, lightning scheduling, skeleton horse trap gating, and day-time/moon-phase helpers).

## Audit Findings

### 1. Day Time & Moon Phases (`src/world/weather_time.goose:1-69`)
- `24000`-tick day cycle, `8` moon phases, and `MOON_BRIGHTNESS_LUT = [1.0, 0.75, 0.5, 0.25, 0.0, 0.25, 0.5, 0.75]` match Vanilla `DimensionType.MOON_BRIGHTNESS_PER_PHASE`.
- `next_morning_time` advances monotonically without rewinding absolute `day_time` across sleep skips; `advance_day_time` preserves deterministic wrapping.

### 2. Weather State, Levels & Multiplicative Thunder (`src/world/weather.goose:1-246`)
- Level transition constants match Vanilla `Level`: `WEATHER_LEVEL_STEP = 0.01`, active thresholds `RAIN_ACTIVE_THRESHOLD = 0.2` (`is_raining` `:147-149`), `THUNDER_ACTIVE_THRESHOLD = 0.9` (`is_thundering` `:152-154`), `SKY_DARKENING_MAX = 11`, `LIGHTNING_CHANCE_DENOM = 100000`.
- `get_thunder_level` (`:141-144`) and `vanilla_get_thunder_level` (`:344-347`) correctly multiply raw thunder level by `get_rain_level(delta)`, matching Vanilla `Level.getThunderLevel(float)`.
- `sky_brightness_factor` (`:193-200`) and `sky_darkening` (`:201-206`) use effective thunder (`thunder_level * rain_level`).
- `reset_on_sleep` (`:157-174`) and `perform_sleep_skip` (`:175-190`) clear rain/thunder on valid sleep skip (`can_sleep_at`).
- `roll_skeleton_horse_trap` (`:233-246`) properly gates on `do_mob_spawning`, `effective_difficulty > 0.0`, and suppresses traps when `below_is_lightning_rod` is true.

### 3. Exact Vanilla Dual-Timer Weather Cycle (`src/world/weather.goose:309-410`)
- RNG duration/delay bounds match Vanilla `ServerLevel`:
  - `rain_delay`: `12000..180000`, `rain_dur`: `12000..24000`
  - `thunder_delay`: `12000..180000`, `thunder_dur`: `3600..15600`
- `vanilla_set_clear` (`:309-315`), `vanilla_set_rain` (`:317-323`), `vanilla_set_thunder` (`:325-331`), and `vanilla_reset_weather_cycle` (`:333-338`) match Vanilla `/weather` command semantics (`clear_weather_time` reset, zeroing/syncing timers).
- `vanilla_tick` (`:357-410`) mirrors `ServerLevel.advanceWeatherCycle()` 1:1: while `clear_weather_time > 0`, sets `thunder_t = is_th ? 0 : 1` and `rain_t = is_rn ? 0 : 1` and clears both flags; otherwise independently decrements/flips and rerolls `thunder_time` and `rain_time`, then steps `thunder_level` and `rain_level` by `0.01`.

### 4. Known Non-Blocking Legacy Surface
- `WeatherState` + `tick()` (`:247-305`) uses a simplified single-phase FSM (`Clear -> Rain -> (1/3 Thunder | Clear)`) alongside `VanillaWeatherCycle` (`vanilla_tick`). Preserved to keep existing callers/tests compiling; callers wanting exact Vanilla dual-timer cycling should route through `VanillaWeatherCycle` (unowned server loop wiring; deferred to integration).

## Verification
- Static audit completed against `src/world/weather.goose` (410L) and `src/world/weather_time.goose` (69L).
- No `.goose` files modified; `goose build`/`goose run` deferred to Prime Orchestrator exclusive pass.
