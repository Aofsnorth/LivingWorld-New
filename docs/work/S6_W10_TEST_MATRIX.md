# S6-W10 — Area 10 & Area 11 Test Suites & Oracle Verification Matrix

- **Squad / Worker**: Squad 6 (Player & Commands) — Subagent W10
- **Branch / Worktree**: `wp/s6-w10-tests` (`.cache/worktrees/s6-w10-tests`, base `main @ ae2416e`)
- **Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` (Protocol `2225`)
- **Owned Files**:
  - `tests/test_area10_player.goose`
  - `tests/test_area11_commands.goose`
  - `docs/work/S6_W10_TEST_MATRIX.md`

---

## 1. Critical Fixes & Test Additions

1. **Namespace Fix in `tests/test_area10_player.goose` (lines 567–569)**:
   - Replaced `java_proto::DAMAGE_TYPE_OUT_OF_WORLD`, `java_proto::DAMAGE_TYPE_STARVE`, and `java_proto::DAMAGE_TYPE_GENERIC` with their canonical generated registry constants `java_packets::DAMAGE_TYPE_OUT_OF_WORLD` (`32`), `java_packets::DAMAGE_TYPE_STARVE` (`40`), and `java_packets::DAMAGE_TYPE_GENERIC` (`18`) from `src/protocol/java_packets/generated_damage_feedback.goose`.
   - Verified `goose check tests/test_area10_player.goose` cleanly removes all `unknown identifier` errors; only the pre-existing duplicate `player::tick_player_motion` overload in `src/entity/player/vitals.goose:264/696` (separately owned by Squad 6 W1) remains on this isolated branch until merge.
2. **Area 10 Runtime Coverage Additions (`tests/test_area10_player.goose`)**:
   - Restored & expanded `test_pl4_env_damage_fire_lava_cactus_magma_void_absorption`: exercises runtime fire contact (`-20..-1` timer, dry reset, 160-tick ignition, `in_fire` vs `on_fire`, water extinguish, Fire Resistance visual burn), lava (`4.0` HP / 10 ticks + 300-tick burn), cactus (`1.0` HP / `invuln_ticks=10`), magma (`hotFloor`, sneak + Fire Resistance immunity), void (`y < -64`, Survival & Creative hit, Spectator exempt), and runtime absorption shield (`apply_absorbed_health_loss`, `last_damage_absorbed_only` flag, auto-removal of `EFFECT_ABSORPTION` on depletion).
   - Expanded `test_pl6_gamemodes_and_respawn_lifecycle` to verify `finalize_player_death` (`has_last_death`, `last_death_pos`, `java_ground_motion_y`, effect clearing, death message formatting) and `respawn` state reset (`alive`, `health`, `air_supply`, `fire_ticks=-20`, `invuln_ticks=20`, `tp_pending`).
3. **Area 11 Coverage Additions (`tests/test_area11_commands.goose`)**:
   - **All 42 Gamerules**: Iterates `0..41` verifying every legacy camelCase alias, canonical Java 26.3 `snake_case` name, and `minecraft:`-prefixed lookup resolves to its exact index, plus default assertions for new Java 26.3 integer rules (`command_modification_block_limit`, `players_nether_portal_default_delay`, `snow_accumulation_height`, `minecart_max_speed`).
   - **All 122 Advancements (including index >= 64)**: Iterates `0..121` verifying `id`, `title`, `parent_id`, and `find_advancement_index`; explicitly verifies `mask_hi` (index >= 64) grant/revoke (`minecraft:husbandry/brush_armadillo` idx 121), `adv_get_masks` (`lo == 0 && hi != 0`), `adv_take_pending` (`pending_hi != 0`), and hi-word triggers (`trigger_totem_used` idx 70, `trigger_tame_animal` idx 97, `armadillo_scute` idx 121).
   - **All 43 Recipes**: Iterates `0..42` verifying `recipe_id_at` / `find_recipe_index` round-trip and Java 26.3 copper recipe unlock (`minecraft:copper_pickaxe`).
   - **All 52 Registered Commands**: Iterates `0..51` verifying non-empty `name`, `usage`, `description`, `op_level <= 4`, and `find_spec` round-trip.

---

## 2. Area 10 Unit Test Matrix (`tests/test_area10_player.goose`)

| # | Test Function | Squad 6 WP | Verified Mechanics |
|---|---|---|---|
| 1 | `test_attack_cooldown_and_combat_formulas` | PL3 | 1.9+ attack cooldown curve, 1.5x crit conditions, Sweeping Edge 0/1/3, armor + toughness, Protection EPF cap 20, fall + Feather Falling, `INVULN_TICKS`/`HURT_TIME_TICKS` |
| 2 | `test_hunger_and_starvation_parity` | PL5 | Exhaustion 4.0 drain, 10-tick fast regen vs 80-tick normal regen, Bedrock 80-tick mode, Easy/Normal/Hard starvation caps |
| 3 | `test_status_effects_26_3_registry` | PL5 | All 40 Java 26.3 `minecraft:mob_effect` IDs (`1..40 <-> 0..39`), `breath_of_the_nautilus` (39), Saturation tick |
| 4 | `test_vitals_drowning_fall_straw_bed_and_iframes` | PL4, PL6 | HurtTime/InvulnTicks, Slow Falling, 300-tick drowning + `-20 -> 0` hit + `+4/tick` air recovery, Breath of the Nautilus, `straw_bed` sleep/respawn & stat |
| 5 | `test_projectiles_and_explosions` | PL3 | Shield arrow block, spectral arrow Glowing, explosion Blast Protection EPF damage + knockback reduction |
| 6 | `test_java_accept_teleportation_and_move_no_snapback` | PL1 | `send_initial_play`, `SB 0x00 accept_teleportation`, `MovePlayerPos` anti-cheat non-snapback |
| 7 | `test_absorption_java_26_3_wire_parity` | PL4 | Wire byte-exact checks for `CB_PLAY_UPDATE_ATTRIBUTES` (134), `META_INDEX_ABSORPTION` (17), `MOB_EFFECT_ABSORPTION` (21), grant/absorb/deplete/clear |
| 8 | `test_fall_damage_gamerule_and_block_sounds` | PL4, PL6 | `/gamerule fallDamage` / `minecraft:fall_damage` sync, registered block fall sounds (grass/wood/sand/gravel/stone) |
| 9 | `test_java_26_3_fatal_env_death_parity` | PL4, PL6 | All 11 death translation keys, all 10 `java_packets::DAMAGE_TYPE_*` mappings, live loopback victim+observer wire order for cactus, lava, drown, void, starve |
| 10 | `test_pl1_movement_physics_and_motion_sync` | PL1 | Resting `motion_y = -0.0784000015258789`, stone/ice/blue_ice/slime friction, airborne gravity, lava/water motion, ladder climb + sneak-hold, sneak/sprint factors, elytra flight |
| 11 | `test_pl2_collision_stepup_suffocation_and_push` | PL2 | Full/fence/soul_sand/slab collision heights, 0.5m step-up vs 1.0m block, scaffolding & powder snow collision + 140-tick freeze, suffocation (stone vs glass), entity push vector |
| 12 | `test_pl3_combat_armor_shield_crit_sweep_kb_cooldown` | PL3 | Damage type bypass flags, shield block + 100-tick axe disable, Haste attack speed & cooldown reset, riding disables crit, PvP knockback (ground/air/sprint/resistance) |
| 13 | `test_pl4_env_damage_fire_lava_cactus_magma_void_absorption` | PL4 | Runtime fire (`-20..-1`, dry reset, 160t ignite, `in_fire`/`on_fire`, water extinguish, Fire Res), lava, cactus, magma (sneak/Fire Res), void (Survival/Creative/Spectator), runtime absorption depletion |
| 14 | `test_pl5_hunger_regen_and_status_effects` | PL5 | Adventure mode exhaustion/regen/effects, Health Boost `+4/lvl` & restore, Poison 1 HP floor, deferred `instant_health` T/T+1/T+2 lifecycle, natural regen gamerule, lethal Wither |
| 15 | `test_pl6_gamemodes_and_respawn_lifecycle` | PL6 | Gamemodes 0..3 `PlayerAbilities` flags (`0x00`/`0x0F`/`0x00`/`0x07`), `previous_gamemode` transitions, `finalize_player_death` (`last_death_pos`, death msg), `respawn` reset |

---

## 3. Area 11 Unit Test Matrix (`tests/test_area11_commands.goose`)

| # | Test Function | Squad 6 WP | Verified Mechanics |
|---|---|---|---|
| 1 | `test_parser_coords_and_target_selectors` | PL8 | Relative `~` coords + OOB guard, `@s/@p/@a/@r/@e`, gamemode/name negation/distance/sort/limit/level filters, malformed selector rejection |
| 2 | `test_gamerules_vanilla_26_3` | PL6 | All 42 gamerules (camelCase, Java 26.3 `snake_case`, `minecraft:` prefix), defaults, `/gamerule` list/query/set, world sync, invalid value rejection |
| 3 | `test_advancements_and_recipe_book` | PL7 | All 122 advancements (`ADV_COUNT=122`), explicit hi-word (`idx >= 64`) grant/revoke/masks/pending/triggers, DAG modes (`only`/`until`/`from`/`through`/`everything`), `StatStore`, all 43 recipes incl. copper |
| 4 | `test_rbac_op_levels_0_to_4` | PL10 | OP levels 0..4 gating (`/list`, `/gamemode`, `/op`, `/ban`, `/whitelist`, `/stop`), `/perm grant`/`unset`, JSON persistence round-trip |
| 5 | `test_core_vanilla_commands_dispatch` | PL8, PL9 | `/seed`, `/difficulty`, `/time`, `/weather`, `/setblock`, `/fill`, `/gamemode @a`, `/give @a`, `/tp @a`, `/effect`, `/kill`, `/ban`/`/pardon`, all 52 registered command specs |
| 6 | `test_summon_zombie_id_and_centering` | PL9 | `/summon` block-center `+0.5` (pos/neg), decimal/relative non-centering, Java 26.3 mob type IDs (`zombie=154`, `creeper=32`, `skeleton=118`, `pig=101`) |
| 7 | `test_tick_freeze_step_rate_and_packets` | PL9 | `/tick query|freeze|unfreeze|step|rate|sprint` (OP level 3 gate), `TickingState` (130) & `TickingStep` (131) wire encoding |
| 8 | `test_pl8_brigadier_parser` | PL8 | Strict `parse_bool`, bounded int/float/double, `ResourceLocation`, local `^` coords + mixed-coord rejection, quoted escapes, block/item predicates, SNBT, bracket-preserving tokenizer |
| 9 | `test_pl8_selectors_26_3` | PL8 | Java 26.3 `@n`, volume box `dx/dy/dz` (incl. negative), `tag`/`!tag`/`tag=`/`tag=!`, `team`/`!team`/`team=`/`team=!`, `x_rotation`/`y_rotation` wrap-around, negated gamemode/type |
| 10 | `test_pl8_execute_subcommands` | PL8 | `/execute as|at|positioned|rotated|facing|align|anchored|in|if|unless|store result|store success|run` |
| 11 | `test_pl8_damage_command` | PL8 | `/damage` OP level 2 gate, default `generic`, invuln block, Creative vs `out_of_world`, Fire Resistance, `at <pos>`, `by <entity> from <cause>`, mob & `@n` targeting |
| 12 | `test_pl9_remaining_26_3_commands` | PL9 | `Pl9DomainStore` & world commands: `/item replace`, `/enchant`, `/clear`, `/spawnpoint`, `/ride`, `/attribute`, `/tag`, `/title`, `/scoreboard`, `/team`, `/bossbar`, `/playsound`, `/stopsound`, `/particle`, `/clone`, `/worldborder`, `/setworldspawn`, `/data storage` |
| 13 | `test_pl10_admin_and_permissions` | PL10 | Spawn protection bypass, `bypasses_player_limit` + JSON round-trip, `/list uuids`, `/ban-ip`, `/pardon-ip`, `/banlist`, `/whitelist reload`, `/reload`, `/save-all`/`/save-off`/`/save-on`, `/perf start|stop` |

---

## 4. Java 26.3 & Bedrock 26.66 Oracle Verification Matrix (`tools/difftest/`)

### A. Dedicated Python Oracle Fixtures

| Fixture Script | Edition / Proto | Squad 6 Scope | What It Verifies Against Real Vanilla Server | Companion Unit Test |
|---|---|---|---|---|
| `tools/difftest/motion_transition_fixture.py` | Java 26.3 (777) | PL1 | Oracle-only `PlayerInput` + position schedule probing authoritative `ServerPlayer.deltaMovement`, ground/fluid/abilities, `syncVelocity` | — |
| `tools/difftest/contact_motion_fixture.py` | Java 26.3 (777) | PL1, PL4 | 36-step physical dry/magma/lava contact motion capture at tick completion boundaries (victim + observer) | — |
| `tools/difftest/contact_motion.py` | Java 26.3 (777) | PL1, PL4 | Focused 4-hit lava contact motion gate (motion vector body, enqueue offset, recipients, byte-exact payloads) | — |
| `tools/difftest/contact_motion_matched.py` | Java 26.3 (777) | PL1, PL4 | Offline strict + body-only comparator for 36-step dry/magma/lava contact fixtures | `test_contact_motion_matched.py` |
| `tools/difftest/melee_combat_fixture.py` | Java 26.3 (777) | PL3 | 2-player physical melee combat & knockback (`unarmed_full`, `iron_sword_full`, `iron_sword_weak` partial cooldown) | `test_melee_combat_fixture.py` |
| `tools/difftest/damage_feedback.py` | Java 26.3 (777) | PL4 | Ordered victim + observer raw packet capture for cactus, magma, and lava contact damage | — |
| `tools/difftest/damage_metadata.py` | Java 26.3 (777) | PL4 | Field-aware lava metadata timing regression against actual enqueue traces | `test_damage_metadata.py` |
| `tools/difftest/damage_timing.py` | Java 26.3 (777) | PL4 | Focused tick-offset enqueue gate (`damage_event`, `set_health`, `sound`) from server enqueue traces | — |
| `tools/difftest/fire_contact_fixture.py` | Java 26.3 (777) | PL4 | Physical fire block → dry residual burn → water extinguish (continuous & interrupted exposure windows) | `test_fire_contact_fixture.py` |
| `tools/difftest/drowning_feedback.py` | Java 26.3 (777) | PL4 | Physical drowning nonlethal prefix (`20 -> 18 -> 16 -> 14` HP), air index 1, health index 9, bubble event 67 | — |
| `tools/difftest/fall_damage_fixture.py` | Java 26.3 (777) | PL4 | Physical fall damage trajectories (`safe_3 = 3.0m`, `small_5 = 5.0m`, `big_9 = 9.0m`) with victim + observer | — |
| `tools/difftest/fatal_fall_fixture.py` | Java 26.3 (777) | PL4, PL6 | Lethal `25.0m` physical fall (`22.0` damage) death wire sequence for victim + observer | — |
| `tools/difftest/absorption_physical_fixture.py` | Java 26.3 (777) | PL4 | 4-phase physical absorption + fall (`grant -> hit_absorbed -> hit_deplete -> clear_after`), metadata 9/17, effect 21, `max_absorption`, SetHealth suppression | — |
| `tools/difftest/effect_feedback.py` | Java 26.3 (777) | PL5 | Isolated command/effect regression (`instant_health` after physical cactus or `/damage`) | — |
| `tools/difftest/respawn_lifecycle_fixture.py` | Java 26.3 (777) | PL6 | 2-player fatal fall → `ENTITY_EVENT 60` poof → observer `remove_entities` → `SB_PLAY_CLIENT_COMMAND` Perform Respawn → 20 post-respawn ticks | `test_respawn_lifecycle_fixture.py` |
| `tools/difftest/random_tick_rule_fixture.py` | Java 26.3 (777) | PL6 | `randomTickSpeed` gamerule (`0` deterministic equality vs enabled grass decay) | — |
| `tools/difftest/bedrock_cooldown_fixture.py` | Bedrock 26.66 (2225) | PL3 | Live protocol-2225 cooldown pack transfer and boss/title lifecycle check | — |

### B. JSON Difftest Scenarios (`tools/difftest/scenarios/`)

| Scenario File | Area | Squad 6 Coverage |
|---|---|---|
| `player_damage_feedback.json` | `P0_player_damage` | Cactus, magma (`hot_floor`), and lava contact victim + observer traces |
| `player_drowning_feedback.json` | `P0_player_damage` | Physical drowning (`drown`, `hurt_drown`, `entity_event`, `set_entity_data`, `set_health`) |
| `player_effect_feedback.json` | `P0_player_damage` | `instant_health` after physical cactus (`update_mob_effect`, `remove_mob_effect`, `entity_effect`) |
| `player_spawn_inventory.json` | `10_player` | `/setworldspawn`, `/spawnpoint`, `/gamemode`, `/damage`, `/effect`, `/give`, `/item replace`, `/clear` |
| `combat_mobs.json` | `10_combat_mobs` | Survival sword melee vs summoned zombie |
| `registry_cov_world_damage_types.json` | Registry | All Java 26.3 damage type registry entries |
| `registry_cov_world_advancements.json` | Registry | Java 26.3 advancement registry coverage |
| `registry_cov_items_recipes.json` | Registry | Java 26.3 recipe registry coverage |
| `registry_cov_items_enchants_effects.json` | Registry | Java 26.3 enchantments & mob effects registry coverage |
| `registry_potions_biomes_commands.json` | Registry | Java 26.3 command/potion/biome registry coverage |

---

## 5. Open Oracle Gaps & Follow-Up ICRs

1. **Master Test Runner Integration (`tests/run_tests.goose`)**: Once Squad 6 W1 removes the duplicate `player::tick_player_motion` overload in `src/entity/player/vitals.goose`, import and run both `test_area10_player::run_all()` and `test_area11_commands::run_all()` in `tests/run_tests.goose` so CI executes them on every commit.
2. **Protocol-Gated Live Oracle Fixtures (Pending Protocol Wiring ICRs from PL6–PL10)**:
   - `/execute` & `/damage` live wire difftest (awaits `play_actions.goose` `dispatch_with_mobs` + `DamageTarget` hookup).
   - `UpdateAdvancements`, `AwardStats`, and `RecipeBookAdd` live wire difftest (awaits `adv_take_pending` & `g_stats` protocol hookup).
   - `Pl9DomainStore` live wire difftest (`/scoreboard`, `/team`, `/bossbar`, `/title`, `/playsound`, `/particle`, `/worldborder`).
   - Admin persistence & admission difftest (`ops.json`, `banned-ips.json`, `bypassesPlayerLimit` full-server admission).

---

## 6. Verification Gate Results

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| Area 10 Check | `goose check tests/test_area10_player.goose` | **EXPECTED** (`DAMAGE_TYPE_*` errors cleanly resolved; only W1's known duplicate `player::tick_player_motion` in `vitals.goose:264/696` remains until merge) |
| Area 11 Check | `goose check tests/test_area11_commands.goose` | **PASS** (0 errors, 0 warnings) |
| Area 11 Run | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| Server Check | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Master Check | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Master Run | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| DAG Check | `python tools/cli/check_deps.py` | **PASS** (256 `.goose` files, 1368 edges, 0 violations, 0 cycles) |
