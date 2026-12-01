# WP BP3 — Fire Spread, Burnout & RNG (Java 26.3)

## Scope & Owned Files
- `src/world/fire.goose`: Cohesive Java 26.3 fire mechanics module (no hardcoded raw block IDs; uses `blocks::*` and `blocks::id_by_name` / `blocks::id_by_state_str`).
- `tests/test_bp3_fire.goose`: Standalone deterministic verification suite for LCG RNG, flammability/encouragement tables, age 0..15 progression, burnout, infiniburn, rain extinguish, soul fire, TNT ignition, and gamerule radius gating.
- `tools/difftest/scenarios/bp3_fire.json`: Difftest scenarios for fire spread, burnout/infiniburn, rain extinguish, and soul fire.
- `docs/work/BP3.md`: Design notes, gate results, and Interface Change Requests (ICRs) for shared-file wiring.

## Implemented Mechanics (`src/world/fire.goose`)
1. **Deterministic Java LCG RNG (`JavaRng`)**: Bit-exact 48-bit `java.util.Random` / `LegacyRandomSource` (`0x5DEECE66D`, `0xB`, `0xFFFFFFFFFFFF`), `next_int`, `next_float`, `next_bool`, and `next_fire_tick_delay` (`30 + nextInt(10)`).
2. **Exact Vanilla Encouragement & Flammability Table**: `flammability_by_name` / `flammability_of` covering planks/slabs/stairs/fences/fence gates `(5, 20)`, logs/wood/coal_block/bamboo_block `(5, 5)`, leaves/wool/dried_kelp_block `(30, 60)`, hay_block/wool carpets `(60, 20)`, moss/flora/grasses/flowers `(60, 100)`, TNT/vine/glow_lichen `(15, 100)`, bookshelf/lectern/bee_nest `(30, 20)`, scaffolding/bamboo `(60, 60)`, and non-flammable Nether wood (`crimson_*`, `warped_*` -> `(0, 0)`).
3. **Fire Age (0..15) & Burnout**: `fire_age`, `fire_state_id`, `fire_state_for_pos`, `min(15, age + nextInt(3) / 2)`, unsupported/no-neighbor burnout (`age > 3`), and max-age burnout (`age == 15 && nextInt(4) == 0`).
4. **Infiniburn & Soul Fire**: `netherrack` and `magma_block` everywhere plus `bedrock` in `DIM_END`; `soul_fire` over `soul_sand`/`soul_soil` (no spread, no burnout, immune to rain, breaks when base is removed).
5. **Rain Extinguish**: `is_near_rain` (center + 4 horizontal neighbors, sky-exposed, non-dry biome) with vanilla probability `0.2 + age * 0.03`.
6. **Gamerule Controls**: `FireRules` supporting both `do_fire_tick` and Java 26.3 `fire_spread_radius_around_player` (`0` = disabled, `< 0` = global, `> 0` = 3D radius around players in the same dimension).

## Interface Change Requests (ICRs) — Shared Files (Not Edited by BP3)

### ICR-1: `src/world/world/types.goose` & `src/world/world/tick.goose`
- Add `const TICK_KIND_FIRE: u8 = 4;` in `src/world/world/types.goose` and `due_fire: ScheduledTick[>..<] = []` on `world::World` (plus `drain_due_fire` in `src/world/world/scheduler.goose`).
- In `src/world/world/tick.goose` (`tick_budgeted`), route `st.kind == TICK_KIND_FIRE` to `w.due_fire.push(st);`.
- In `src/world/world/blocks.goose` (`set_block_dim`), when placing `fire::is_normal_fire(new_state)`, schedule `TICK_KIND_FIRE` with `delay = fire::next_fire_tick_delay(r)`.

### ICR-2: `src/world/randomticks/tick.goose`
- Replace the legacy ad-hoc `minecraft:fire` / `minecraft:soul_fire` branch in `tick_block_collect_drops` (lines 257–288) with a call into `fire::tick_fire_block(w, world::DIM_OVERWORLD, x, y, z, java_rng, rules, players, ignited_tnt)` (or remove random-tick fire spreading once `TICK_KIND_FIRE` scheduled ticks are drained in `src/server/server.goose`, since vanilla fire ticks exclusively via scheduled ticks at `30 + nextInt(10)`).

### ICR-3: `src/command/gamerule.goose` & `src/server/server.goose`
- Add `fire_spread_radius_around_player: i32 = 128` to `command::GameRules` (with `-1` allowed as global sentinel).
- In `src/server/server.goose`, drain `w.due_fire`, pass online player positions (`fire::PlayerPos`) and `fire::FireRules` to `fire::tick_fire_block`, re-schedule `TICK_KIND_FIRE` using `res.next_delay_ticks` when `!res.extinguished`, and spawn primed TNT entities for any entries in `out_tnt`.
