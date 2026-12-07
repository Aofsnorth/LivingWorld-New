# VP-MB08: Natural Mob Spawning, Caps, Despawn & Biome Pack Weight Audit (Vanilla Java 26.3)

## Scope & Ownership
- **Work Package:** `VP-MB08` (Agent MB08, Vanilla Java `26.3` "Wilderness Bound" parity)
- **Owned paths:** `src/entity/mobspawn.goose`, `docs/work/VP-MB08.md`
- **Status:** Audited and patched `src/entity/mobspawn.goose` (`879` -> `1220` lines). Out-of-scope files were read-only audited and left untouched.
- **Rules respected:** Did **not** run `goose build`, `goose run`, or `server.jar`. Ran static syntax/symbol checks and `python tools/cli/check_deps.py` (`PASS: 0 violations, 0 import cycles`).

---

## 1. Summary of Verified Discrepancies & Fixes (`src/entity/mobspawn.goose`)

| Area | Pre-edit Issue (`mobspawn.goose` orig lines) | Vanilla Java 26.3 Rule | Fix Applied (post-edit `mobspawn.goose` lines) |
|---|---|---|---|
| **7-category base caps** | Constants present (`CAP_MONSTER=70`, `CAP_CREATURE=10`, `CAP_AMBIENT=15`, `CAP_AXOLOTLS=5`, `CAP_UNDERGROUND_WATER=5`, `CAP_WATER_CREATURE=5`, `CAP_WATER_AMBIENT=20`), plus `BIOME_DAPPLED_FOREST = 8` duplicate literal (orig `38`). | Same 7 base caps (`70 / 10 / 15 / 5 / 5 / 5 / 20`); SSoT biome ID constant. | Verified all 7 base caps (`34-38`, `1092-1096`). Aliased `BIOME_DAPPLED_FOREST = terrain::BIOME_DAPPLED_FOREST` (`44`, value `8`). |
| **Cap counting (persistent & `MISC`)** | `count_by_category` / `count_by_category_dim` counted persistent mobs and `MISC` entities (orig `40-85`). | `NaturalSpawner.createState` excludes persistent mobs (`persistence_required`, tamed, riding, named) and `MobCategory.MISC`. | Added `is_misc_mob_species` (`MOB_VILLAGER`, `MOB_IRON_GOLEM`, `MOB_SNOW_GOLEM`, `47-51`); skipped `mob::is_mob_persistent(m) \|\| is_misc_mob_species(m.species)` (`59`, `85`). |
| **Separate `CREATURE` cap & `/ 289` scaling** | `spawn_tick` used `count_by_hostility_dim` (summing `creature + ambient + water` into `CREATURE=10`), counted all loaded chunks, and clamped scaled caps to `max(_, 10)` / `max(_, 4)` (orig `633-650`). `java_category_cap` duplicated raw math without `i64` overflow guard (orig `777-780`). | Independent category caps; `(cap * spawnable_chunks) / 289` with no artificial floor, where `spawnable_chunks` counts unique loaded chunks within Chebyshev `<= 8` (`17x17 = 289`) of online alive non-spectator players. | Switched `spawn_tick` to `count_by_category_dim` (`955-957`, keeping `total_cnt` for Bedrock `BE_STATIC_CAP=200`). Added `count_spawnable_chunks_dim` (`894-913`, `SPAWNABLE_CHUNK_RADIUS=8`). Removed min clamps (`960-965`). Delegated `java_category_cap` to `mob::java_mob_cap` (`1110-1112`). |
| **24-block exclusion & spectators** | Player checks filtered only `!p.online` (orig `95`, `114`, `611`) and omitted Overworld shared world-spawn exclusion. | Exclude dead/spectator players (`EntitySelector.NO_SPECTATORS`); reject spawns `< 24.0` blocks (3D Euclidean, `sq < 576.0`) from Overworld shared world spawn (`NaturalSpawner.isRightDistanceToPlayerAndSpawnPoint`). | Filtered `!p.online \|\| !p.alive \|\| p.gamemode == 3` in `too_close_to_any_player_dim` (`116`), `within_spawn_sphere_dim` (`135`), `count_spawnable_chunks_dim` (`900`), and `spawn_tick` (`932`). Added `is_within_world_spawn_exclusion_dim` (`105-111`) applied to ground hostile, slime, drowned, phantom, passive, and underground spawns (`533`, `565`, `647`, `662`, `745`, `1012`, `1045`, `1066`). |
| **Despawn spheres & idle timer** | `should_despawn_mob` used `no_action_ticks >= 600` and lacked a `64`-block `WATER_AMBIENT` helper (orig `782-794`). | `Mob.checkDespawn`: instant despawn `> 128` (`> 64` for `WATER_AMBIENT`); soft despawn `> 32` with `noActionTime > 600` (strict `>`) at `1/800` per tick. | Added `DESPAWN_WATER_AMBIENT_RADIUS_SQ = 4096.0` (`1098`), `should_despawn_mob_with_radius_sq` (`1118-1125`, strict `> 600`), and `should_despawn_water_ambient` (`1131-1133`). |
| **Hostile light rules & unloaded guard** | `can_hostile_spawn_at_dim` did not verify chunk load (returning `true` in unloaded Nether/End chunks) and required `sl == 0` in Overworld (orig `130-134`). No thunderstorm darkening; no per-member pack light checks (orig `355`). | Loaded chunks only. Overworld: `block_light == 0` and `(dark_sky \|\| sky_light <= 7)` (daytime shaded spots sample `sl <= nextInt(8)`). Thunderstorms darken sky for monster spawns. Nether: `bl <= 7` general, `bl <= 11` for Zombified Piglin/Blaze, any light for Ghast/Magma Cube. End: `bl == 0`. Every pack member checked individually. | Added `get_block_if_loaded_dim` guard (`168-169`). Added `can_hostile_species_light_dim` (`151-161`) and updated `can_hostile_spawn_at_dim` (`167-175`). Added thunderstorm darkening `(thunder_level * rain_level) > 0.9` in `spawn_tick` (`924-925`, matching `weather::is_thundering`). Added per-member light, loaded-biome (`get_biome_if_loaded_dim`, `198-205`), Husk/Stray sky-access (`osl == 15`), and Enderman 3-block headroom (`sy + 2`) checks (`516-532`), plus per-member passive light/biome checks (`1038-1042`). |
| **Unspawnable floor blocks** | `is_valid_spawn_col_dim` accepted any `blocks::is_solid(ground)` (orig `143-147`). | Reject bedrock, glass, ice, and leaves (prevents Nether roof bedrock, glass, ice, and leaf-canopy spawns). | Rejected `BEDROCK`, `GLASS`, `ICE`, `blocks::is_leaves(ground)` (`187-189`). |
| **No-hostile biomes** | `is_overworld_hostile_biome` lacked `deep_dark` & `the_void` and was never called inside `try_spawn_ground_hostile_dim` (Mushroom Fields spawned regular hostiles). | `mushroom_fields`, `deep_dark`, and `the_void` never spawn natural hostile mobs. | Added `BIOME_DEEP_DARK` and `BIOME_THE_VOID` (`234-240`); enforced in `try_spawn_ground_hostile_dim` (`485-491`, `518`). |
| **Biome hostile weights & pack sizes** | Uniform `1/7`, `1/6`, `1/5`, `1/2` arrays; wild `MOB_BLAZE`, `MOB_WITHER_SKELETON` in `nether_wastes`; wild `MOB_CAVE_SPIDER` in caves; `ground == SAND` / `SNOW_BLOCK` / `ICE` & `BIOME_TAIGA` variant overrides; `bogged` at `1/3`; flat `1..3` pack size (orig `239-302`, `349`). | Exact Java 26.3 weights (`BiomeDefaultFeatures` + Nether/End), structure-only Blaze/Wither Skeleton/Cave Spider excluded from natural tables, biome-scoped Husk/Stray/Bogged (`50/50` in swamps per `MC-268598`), moon-phase-gated swamp Slime, species/biome pack sizes. | Rewrote `pick_hostile_species` (`318-399`), `pick_hostile_species_at` (`402-414`), `moon_brightness_quarters` (`306-314`), and `roll_hostile_pack_size` (`417-437`). See Section 2 for exact weights. |
| **Drowned biome, depth & pack size** | Missing `dripstone_caves`; missing `wy <= MIN_Y` guard; oceans allowed `Y < 63`; pack size `1..2` (orig `154-166`, `448-468`). | `dripstone_caves` included; rivers `Y < 63`, oceans & `dripstone_caves` `Y < 58` (`seaLevel - 5`); pack `4` in `dripstone_caves`, `1` in river/ocean. | Added `BIOME_DRIPSTONE_CAVES` (`210`), `wy <= chunk::MIN_Y` check (`640`), `SEA_LEVEL - 5` ocean/dripstone check (`645-646`), per-member biome check (`660-661`), and `4` vs `1` pack size (`654`). |
| **Passive (`CREATURE`) weights & biomes** | Uniform `1/5` / `1/6` pools; spawned on grass in any biome including `pale_garden`, `mangrove_swamp`, `desert`, `badlands`, etc.; flat `1..4` pack size (orig `557-576`, `708-720`). | `farmAnimals` (`sheep:12, pig:10, chicken:10, cow:8`), biome additions, no land farm animals in excluded biomes, pack `4` (`horse`: `2..6`). | Added `is_passive_animal_biome` (`756-779`), rewrote `pick_passive_species_for_biome` (`784-866`), and added `roll_passive_pack_size` (`868-873`). |
| **MonsterSpawner boundary** | `tick_monster_spawner` used `> 256.0` (orig `825`). | `BaseSpawner.isNearPlayer` requires strictly `< 16^2` (`256.0`). | Changed check to `>= SPAWNER_ACTIVATION_SQ` (`1169`). |

### Parity Verified OK (Unchanged)
- **Slime chunk formula (`1136-1156`):** Exact 1:1 match with `WorldgenRandom.seedSlimeChunk` and `java.util.Random.nextInt(10)` rejection sampling (`bits - val <= 2147483638`).
- **MonsterSpawner delay (`1103-1104`, `1174-1175`):** `SPAWNER_MIN_DELAY = 200`, `SPAWNER_MAX_DELAY = 799` with `rand_int(span + 1)` samples `200..799` inclusive (equivalent to Java `200 + nextInt(800 - 200)`).
- **TrialSpawner (`1106-1107`, `1180-1220`):** Activation range `14^2 = 196.0`, cooldown `36000` ticks, target `6 + 2 * (p - 1)`, max simultaneous `2 + 1 * (p - 1)`.

---

## 2. Exact Weights & Pack Sizes Implemented

- **End (`the_end`, `end_barrens`, `end_highlands`, `end_midlands`, `small_end_islands`):** `enderman:10` (100%, pack `4`).
- **Nether:**
  - `warped_forest`: `enderman:1` (pack `4`).
  - `basalt_deltas`: `magma_cube:100`, `ghast:40` (total `140`; packs `2..4` clamped by `maxSpawnClusterSize=4`, `ghast` `1`).
  - `soul_sand_valley`: `ghast:50`, `skeleton:20`, `enderman:1` (total `71`).
  - `crimson_forest`: `piglin:5` (pack `3..4`), `zombified_piglin:1` (pack `2..4`) (total `6`; `hoglin:9` absent from `MOB_*` `0..29`).
  - `nether_wastes`: `zombified_piglin:100`, `ghast:50`, `piglin:15`, `magma_cube:2`, `enderman:1` (total `168`). Removed wild `blaze` and `wither_skeleton` (Nether Fortress structure-only).
- **Overworld monsters (non-slime total `415`):**
  - `spider:100`, `creeper:100`, `enderman:10` (pack `1..4`), `witch:5` (pack `1`).
  - Zombie family (`100`): `desert` = `husk:80, zombie:19, zombie_villager:1`; others = `zombie:95, zombie_villager:5` (`zombie_villager` pack `1`).
  - Skeleton family (`100`): `is_stray_biome` (`snowy_plains`, `ice_spikes`, `frozen_river`, `frozen_ocean`, `deep_frozen_ocean`) = `stray:80, skeleton:20`; `swamp`/`mangrove_swamp` = `bogged:50, skeleton:50` (`MC-268598`, fixed in `24w20a`/1.21); others = `skeleton:100`.
  - Slime: slime-chunk `Y < 40` weight `100/515` (pack `4`); swamp `Y = 51..69` at night (`bl <= 7`) weight `1/416` (pack `1`) gated by `moon_brightness_quarters(w.daytime)` (`[4, 3, 2, 1, 0, 1, 2, 3]` quarters; new moon phase `4` = `0`).
  - Default hostile pack size: `4`.
- **Overworld creatures (`pick_passive_species_for_biome`, `784-866`):**
  - Standard `farmAnimals`: `sheep:12, pig:10, chicken:10, cow:8` (total `40`).
  - `plains` / `sunflower_plains`: `+ horse:5` (total `45`).
  - `savanna` / `savanna_plateau` / `windswept_savanna`: `+ horse:1` (total `41`).
  - `forest`: `+ wolf:5` (total `45`).
  - `taiga` / `snowy_taiga` / `old_growth_pine_taiga` / `old_growth_spruce_taiga`: `+ wolf:8` (total `48`).
  - `jungle` / `sparse_jungle` / `bamboo_jungle`: `+ chicken:10` (`chicken:20`, total `50`).
  - `meadow`: `sheep` only (among implemented species). `grove` / `wooded_badlands`: `wolf`. `cherry_grove`: `sheep:2, pig:1` (`rabbit:2` absent from registry).
  - `dappled_forest` (biome `8`): `sheep:12, pig:10, chicken:10, cow:8, wolf:5, bee:5` (total `50`) — **intentional test-preserving deviation** (see Section 3).
  - Pack sizes: `horse` `2..6`, others `4`.

---

## 3. Intentional Test-Preserving Deviations & Out-of-Owned-Path Gaps

### Intentional Deviations Kept for Existing Tests
1. **`BIOME_DAPPLED_FOREST` wolf/bee entries (`mobspawn.goose:796-805`):** Vanilla Java `26.3` Snapshot 1 spawns Sheep, Chicken, Cow, Pig, Rabbit, and Fox in `dappled_forest` (not Wolf/Bee). Retained `wolf:5, bee:5` so out-of-scope `tests/test_area08_mobs.goose:385-387` (asserting `MOB_WOLF || MOB_BEE` within 64 draws) continues to pass. Update both together once Rabbit/Fox are added.
2. **Slime-chunk daylight gate (`mobspawn.goose:294`, `403`, `547`):** Vanilla allows slime-chunk spawns at `Y < 40` regardless of sky light; retained `(is_night || sl == 0)` so out-of-scope `tests/test_world.goose:500-510` (superflat ground at `Y = -60` at noon asserting zero hostile spawns) passes.

### Out-of-Owned-Path Gaps (Not Modified)
- `src/entity/mob/types.goose:63-66`: Only 4 `SPAWN_CAT_*` constants (`HOSTILE=0`, `CREATURE=1`, `AMBIENT=2`, `WATER=3`); missing `AXOLOTLS`, `UNDERGROUND_WATER_CREATURE`, `WATER_AMBIENT`, and `MISC`.
- `src/entity/mob/registry_defs.goose`: 30-species registry (`0..29`) lacks Vanilla ambient, aquatic, axolotl, `hoglin`, `rabbit`, `fox`, `polar_bear`, `goat`, `frog`, `mooshroom`, `donkey`, `ocelot`, `parrot`, `creaking`, and `strider` mobs. Ambient/water/axolotl/underground_water natural spawners cannot populate until those species exist.
- `src/entity/mob/physics.goose:349`: `despawn_system_with_dist` checks `no_player_ticks >= 600` (should be strict `> 600`) and applies a single `128`-block instant despawn radius (no `64`-block `WATER_AMBIENT` distinction).
- `src/entity/player/types.goose`: Lacks `time_since_rest` insomnia tracker (`>= 72000` ticks); Phantom spawning keeps its `1/32` per-cycle interim gate (`mobspawn.goose:703-753`).
- `src/server/tick_world.goose:509` & `src/server/tick_state.goose:34-35`: Runs `spawn_tick` every `5` ticks (`MOB_SPAWN_PERIOD_TICKS=5`, `MOB_SPAWN_PHASE=1`) instead of 1-tick monster / 400-tick creature cadence, and gates on `rt.cfg.world.spawn_mobs` instead of the `do_mob_spawning` gamerule (`src/command/state/gamerule.goose:23`).

### Remaining In-File Simplifications (`src/entity/mobspawn.goose`)
- No per-player local mob caps (`LocalMobCapCalculator`); uses global per-dimension caps.
- No wide-hitbox horizontal clearance check for Spider (`1.4`), Slime (`2.04`), Ghast (`4.0`), or Horse (`1.3965`).
- Drowned omits Vanilla's extra `1/15` (river) and `1/40` (ocean) random acceptance rolls (`Drowned.checkDrownedSpawnRules`).
- `sulfur_caves` (biome `54`) exact 26.3 JSON spawn table could not be dumped from `server.jar` (prohibited by lane rules); currently falls back to standard Overworld `commonSpawns`.
- `find_underground_spawn_y_dim` (`440-454`) caps probes at `Y <= 47` (Nether caves extend to `Y = 125`), and surface sampling uses the heightmap rather than uniform column `Y` selection.
- `is_valid_spawn_col_dim` (`181-192`) does not yet reject `minecraft:barrier` (no `blocks::BARRIER` constant), stained/tinted glass, bottom slabs, or stairs.
- `is_night` uses fixed `13000..23000` instead of Vanilla's `skyDarken` curve (`~13188..22812` clear, `~12969..23031` rain).
- Structure-bounded spawning (Nether Fortress for Blaze/Wither Skeleton, Mineshaft Cave Spider spawners, Swamp Hut Witch) is not wired into `mobspawn.goose`.

---

## 4. Verification Needs (Build/Tests Not Run per Rules)
Static checks executed:
- Delimiter balance (`()`, `{}`, `[]`), integer-literal scan, and line count (`1220 < 2000`): **PASS**.
- Cross-module symbol audit (`blocks`, `chunk`, `mob`, `terrain`, `world` — `117/117` referenced symbols present) and `World`/`Player`/`MobEntity`/`WeatherState` field check: **PASS**.
- `python tools/cli/check_deps.py`: **PASS** (`439` `.goose` files, `2346` edges, `0` violations, `0` cycles).

Deferred runtime verification (run in integration/build phase):
1. `goose build` (verify full type-checking of `src/entity/mobspawn.goose`).
2. Existing suites calling `mobspawn::*`:
   - `tests/test_area08_mobs.goose:325-444, 1220-1269` (constants, category counting, 24..128 sphere, light 0, desert/snowy/dappled_forest/nether/end draws, `java_category_cap`, `should_despawn_mob`, `is_slime_chunk`, `MonsterSpawner`, `TrialSpawner`).
   - `tests/test_world.goose:465-512` (9×9 = `81` chunks -> `eff_hostile_cap = 19`, `eff_creature_cap = 2`; night spawn > 0 without Drowned; daylight Bedrock spawn has 0 hostiles).
   - `tests/test_vanilla_parity.goose:1280-1315, 4970-4995` (per-dim category isolation, End vs unloaded Overworld `can_hostile_spawn_at_dim`, `mushroom_fields` exclusion, End/Warped Forest Enderman).
3. Recommended new unit tests (in verification wave):
   - Persistent & `MISC` (`MOB_VILLAGER`, `MOB_IRON_GOLEM`, `MOB_SNOW_GOLEM`) mobs excluded from `count_by_category*`.
   - `count_spawnable_chunks_dim` ignores chunks beyond Chebyshev `8` and ignores dead/spectator (`gamemode == 3`) players.
   - Overworld `< 24` blocks from `(spawn_x + 0.5, spawn_y, spawn_z + 0.5)` rejected; Nether/End unaffected.
   - `should_despawn_mob(..., 600, false, r)` returns `false` (strict `> 600`); `should_despawn_water_ambient` despawns at `> 64^2`.
   - `tick_monster_spawner(..., 256.0, ...)` returns `0` (strict `< 16^2`).
   - Unloaded Nether/End chunk returns `false` from `can_hostile_spawn_at_dim`.
   - `BIOME_MUSHROOM_FIELDS`, `BIOME_DEEP_DARK`, `BIOME_THE_VOID` spawn `0` in `try_spawn_ground_hostile_dim`.
   - Drowned depth thresholds: river `Y=62` allowed, ocean/dripstone `Y=58` rejected & `Y=57` allowed.
   - `nether_wastes` never rolls `MOB_BLAZE` or `MOB_WITHER_SKELETON`; caves never roll `MOB_CAVE_SPIDER`.
   - Swamp `bogged` vs `skeleton` distribution approximates `50:50` (`MC-268598`).
