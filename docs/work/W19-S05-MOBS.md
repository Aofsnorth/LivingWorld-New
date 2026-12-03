# W19-S05 Mobs, AI, Vehicles & Bosses Parity Audit (Java 26.3)

- **Worktree**: `D:/LivingWorld-New/.cache/wt_w19/W19-S05` (`wp/w19-s05-mobs-ai` from `be4614c`)
- **Oracle Target**: Java Edition `26.3` (`161` `minecraft:entity_type`, `109` entity loot tables, `68` villager trade sets, `15` Hero of the Village gift tables)

## Squad Tracks (A01-A10) Audit Summary
- **A01 Hostile Mob AI** (`mob/hostile_a.goose`, `hostile_b.goose`): Verified Husk (`3.0` dmg), Bogged (`70t`), Magma Cube (`4.0` dmg), Ghast (`5` XP), Slime (`size^2` HP), underwater conversion (`600+300t`), Creeper fuse (`30t`, charged `6.0`), Enderman pumpkin/gaze, Witch potion selection, Warden anger/sonic boom, Guardian laser, Ravager stun/roar.
- **A02 Passive & Taming** (`mob/passive_taming.goose`, `golem.goose`): Verified shearing/regrowth, milking, Frog biome variants, Armadillo brushing, and wired `mob::try_tame_wolf_in_store` into `mob::Store` (`40.0` HP, sitting, owner assignment, `persistence_required=true`).
- **A03 Aquatic, Nether, End & Piglin Wiring** (`piglin.goose`, `mob/types.goose`, `mob/lifecycle.goose`, `mob/brain.goose`, `mob/targeting.goose`): Wired `entity.piglin` (`BARTER_TOTAL_WEIGHT=469`, `19` entries incl. `dried_ghast`) into runtime `mob::Store`: `give_piglin_gold`, `120t` bartering -> `Store.pending_barters` (`QueuedBarter`), `notify_piglin_block_break`, `notify_piglin_container_open`, `300t` Overworld/End zombification -> `MOB_ZOMBIFIED_PIGLIN`, and `player_wearing_gold_for_piglin` + baby/admire neutrality in `run_target_selector`.
- **A04 Villagers** (`villager/**`): Verified 13 professions x 5 tiers + 3 Wandering Trader tables, schedules, gossip/reputation, and Hero of the Village gifts.
- **A05 Bosses & Raids** (`boss/**`, `raid*.goose`, `tick_boss_raid.goose`): Verified Ender Dragon phase/crystal mechanics, Wither spawn/skull/armor, and Raid wave/omen/bar progression.
- **A06 Mob Spawning** (`mobspawn.goose`): Verified Java category caps (`70`/`10`/`15`/`5`/`20`), despawn (`128b` immediate, `32b` idle), Slime chunk LCG, MonsterSpawner (`16b`/max 6), and TrialSpawner scaling.
- **A07 Pathfinding** (`pathfind/**`): Verified 3D A* node costs, doors, fences, climbing, malus, and allocation-free `AStarScratch` reuse.
- **A08 Brain & Targeting** (`mob/brain*.goose`, `targeting.goose`): Verified `GoalSelector` priority/mutex flags, `MEM_HURT_BY` (`100t`), `MEM_LAST_SEEN_POS` (`60t`), `MEM_ANGRY_AT` (`600t`), and `SIM_DIST_SQ` throttling.
- **A09 Boats & Vehicles** (`boat.goose`, `vehicle/**`): Fixed `boat::mount_passenger` so 2nd passenger boarding emits `EV_MOUNT` crossplay sync event; verified 2-passenger limits, ice friction, 60t bubble column sink, horse jump, pig/strider boost, and camel dash.
- **A10 Physics, Registry & Loot** (`mob/{physics*,movement,lifecycle,registry*,types}.goose`, `gameplay/loot.goose`): Verified `161` Java `26.3` entity mappings (`0..160`), gravity/water/lava/step-height physics, `doMobLoot`, fire-aspect smelting, and equipment drops.

## Verification
- Added `test_wired_piglin_wolf_boat_parity()` in `tests/test_area08_mobs.goose` covering Piglin bartering, guard aggro, Overworld zombification, Wolf store taming, and Boat 2nd-passenger `EV_MOUNT`.
- Passed `test_area08_mobs`, `test_area09_villagers_bosses`, `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose build`, `check_deps.py`, `gen_indexes.py --check`, and `wp_status.py --check-ownership`.
