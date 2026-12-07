# VP-BP04 — Fire Simulation Audit & Vanilla Java 26.3 Parity Report

**Agent:** BP04 (`VP-BP04`)  
**Owned Scope:** `src/world/fire.goose`, `src/world/fire_flammability.goose`, `src/world/fire_tick.goose`, `docs/work/VP-BP04.md`  
**Audit Date:** 2026-12-06

---

## 1. Audit Summary

Audited all three owned files against Vanilla Java 26.3 (`FireBlock` / `SoulFireBlock`). **No discrepancies found; zero code changes required.**

---

## 2. File-by-File Findings (`file:line`)

### `src/world/fire.goose`
- **`1-8`**: Clean world-layer facade re-exporting `world.fire_flammability` and `world.fire_tick` with zero protocol imports.

### `src/world/fire_flammability.goose`
- **Constants & Tick Delay (`15-46`)**: `FIRE_MAX_AGE = 15`, `FIRE_TICK_BASE_DELAY = 30`, `FIRE_TICK_JITTER = 10` (`30 + nextInt(10)` via 48-bit `core.java_rng`), `DEFAULT_FIRE_SPREAD_RADIUS = 128`.
- **Encouragement & Flammability Table (`125-270`)**:
  - Excludes Nether wood (`crimson_*`, `warped_*`) via `is_nether_wood_name` (`105-107`, `126`).
  - Overworld wood planks/bamboo_mosaic/slabs/stairs/fences/fence_gates: `(5, 20)` (`131-141`); shelves: `(30, 20)` (`142-144`); logs/wood/bamboo_block: `(5, 5)` (`148-153`).
  - Leaves & wool (including 26.3 wool slabs/stairs/cushions): `(30, 60)` (`156-165`).
  - Moss carpet & pale moss: `(60, 100)`, wool carpets: `(60, 20)` (`168-176`).
  - TNT/vine/glow_lichen `(15, 100)`, bookshelf/lectern/bee_nest `(30, 20)`, beehive/composter/mangrove_roots `(5, 20)`, hay_block/straw_bed `(60, 20)`, coal_block `(5, 5)`, dried_kelp_block `(30, 60)`, target `(15, 20)`, scaffolding/bamboo/bamboo_sapling `(60, 60)`, flammable flora/grasses/flowers/dripleaves/leaf_litter `(60, 100)` (`179-258`).
  - `flammability_of` (`263-270`) returns `(0, 0)` for air-like or waterlogged blocks.

### `src/world/fire_tick.goose`
- **Infiniburn (`20-32`)**: `is_infiniburn_block` returns `true` for `minecraft:netherrack` and `minecraft:magma_block` in all dimensions, and `minecraft:bedrock` in `world::DIM_END`.
- **Soul Fire (`35-40`, `162-167`, `199-202`, `337-344`)**: `is_soul_fire_base` matches `soul_sand` and `soul_soil`; `tick_fire_block` extinguishes soul fire if `can_survive_soul_fire` is false, and never spreads, ages, or extinguishes from rain.
- **Gamerule Gates (`282-302`, `351-354`)**: Enforces `do_fire_tick` and `fire_spread_radius_around_player` (`0` disables, `< 0` global, `> 0` spherical radius check in same dimension).
- **Rain Extinguishing (`214-279`, `361-367`)**: `is_raining_at` checks Overworld, non-Clear weather, `y > motion_blocking_y` (where `motion_blocking` stores highest solid Y), and excludes dry/snowy biomes. `is_near_rain` checks center + 4 horizontal neighbors. Extinguish probability is `0.2 + age * 0.03` (`0.20` at age 0 to `0.65` at age 15) for non-infiniburn fire.
- **Age Progression & Burnout (`370-389`)**: Clamps `age + nextInt(3) / 2` to `15` (silent `set_block_dim_raw`). Non-infiniburn fire extinguishes without flammable neighbors if `!is_sturdy_top_support(below) || age > 3`, and at `age == 15` with `1/4` chance if `!is_flammable(below)`.
- **Burn & Spread Odds (`304-322`, `391-429`)**: `try_burn_neighbor` uses `300 + k` (sides) and `250 + k` (up/down) with `k = -50` in humid biomes (`#increased_fire_burnout`: jungle, swamp, mushroom_fields, snowy_slopes, frozen_peaks, jagged_peaks), ignites TNT into `out_tnt`, and replaces burned blocks with fire when `nextInt(age + 10) < 5 && !is_raining_at(...)`. Volume spread across `dx, dz in -1..1`, `dy in -1..4` uses `threshold = 100 + max(0, dy - 1) * 100` and `spread_chance = (enc + 40 + difficulty * 7) / (age + 30)` (halved in humid biomes), blocked when `is_near_rain` is true.

---

## 3. Fixes Made

None required — all audited fire mechanics in `src/world/fire.goose`, `src/world/fire_flammability.goose`, and `src/world/fire_tick.goose` already match Vanilla Java 26.3.

---

## 4. Verification Needs

Per task rules (`goose build`, `goose run`, and `server.jar` not executed here):
1. Run `tests/test_bp3_fire.goose` and `tests/test_area04_block_physics.goose` (via `goose test` / CI) to confirm existing fire spread, burnout, rain, soul fire, and infiniburn assertions remain green.
