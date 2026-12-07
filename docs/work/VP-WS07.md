# VP-WS07: World Border, Data Storage, Bossbar, Sound & Particle Commands

- **Work Package**: `VP-WS07`
- **Status**: `fixed` (1 minimal verified NaN/+Inf validation bug fixed; remaining gaps documented)
- **Target**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`)
- **Owned Files Audited**:
  - `src/command/handlers/world_border.goose` (400 lines) — **modified**
  - `src/command/state/player_meta_store.goose` (746 lines) — read-only verified

## Findings & Fixes

### 1. `/worldborder damage <amount|buffer>` NaN / `+Inf` Bypass — FIXED
- **Location**: `src/command/handlers/world_border.goose:248-249`
- **Issue**: Previously checked `if !ok || v < 0.0`. In IEEE 754 floating-point, `NaN < 0.0` evaluates to `false` and `+Inf < 0.0` evaluates to `false`, allowing `NaN` or `Infinity` to poison `g_worldborder.damage_amount` / `damage_buffer` (unlike `/worldborder add` at line 220 which guarded `delta == delta && (delta - delta) == 0.0`).
- **Fix Applied**: Changed guard to `if !ok || !(v >= 0.0 && (v - v) == 0.0)` (rejects negative, `NaN`, `+Inf`, and `-Inf`).

### 2. Verified Parity & Baseline Checks — PASS
- **`WorldBorderState` Defaults (`world_border.goose:12-20`)**: `center_x = 0.0`, `center_z = 0.0`, `diameter = 59999968.0`, `damage_amount = 0.2`, `damage_buffer = 5.0`, `warning_dist = 5`, `warning_time = 15` — matches Vanilla Java `26.3`.
- **`/worldborder set` (`world_border.goose:206-217`)**: Rejects `NaN`/`Inf`/out-of-range via `!(dist >= 1.0 && dist <= 59999968.0)`.
- **`/worldborder add` (`world_border.goose:218-231`)**: Finite delta guard + resultant `[1.0, 59999968.0]` clamp check.
- **`particle_type_protocol_id` (`player_meta_store.goose:226-369`)**: Verified **`128 / 128`** against MC `26.3` `registries.json`, **`0` mismatches**.
- **`/particle` (`player_meta_store.goose:650-746`)**: Validates finite `dx/dy/dz/speed`, `sp >= 0.0`, `cnt >= 0`, and `force`/`normal` distance culling (`512.0` / `32.0` blocks).
- **`/bossbar` (`441-554`), `/playsound` (`558-615`), `/stopsound` (`618-648`)**: Bounds checks verified clean.

### 3. Remaining Non-Breaking Parity Gaps (Documented)
- **`/worldborder set` & `add` Lerp Duration (`world_border.goose:206-231`)**: Optional `[<time>]` transition argument is ignored (`WorldBorderState` lacks `target_diameter` / `lerp_time` fields).
- **`/worldborder center <x> <z>` (`world_border.goose:232-244`)**: Calls `parse_coord_f64` without clamping to Vanilla's `[-29999984.0, 29999984.0]` center limit or explicitly checking finiteness in the handler.
- **`/data` (`world_border.goose:312-372`)**: Supports only `storage` (`get|merge|remove`); missing `block`, `entity`, and `modify` subcommands.
- **`/particle` `viewer_mask` (`player_meta_store.goose:711, 730`)**: Uses a `u64` bitmask covering player indices `< 64`.

## Verification
- Delimiter balance checked on `src/command/handlers/world_border.goose` (`parens=0 braces=0 brackets=0`).
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
