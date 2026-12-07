# LivingWorld-New Source File Ownership Registry

- **Canonical Reference**: Derived from `docs/ORCHESTRATOR_SQUADS.md` and `docs/work/W7-CLEANUP-01.md`.
- **Scope**: Every `.goose` and `.c` file under `src/` plus root `livingworld.goose` (`453` source files total: `439` `.goose` under `src/` [`436` git-tracked + `3` pending `git add`], `13` `.c` under `src/native/`, `1` root `livingworld.goose`), plus `1` explicitly registered C header (`src/native/lw_outbuf.h`, `454` table rows total; `.h` headers are ignored by `wp_status.py`).
- **Invariant**: Every source file maps to **exactly one** Area/Squad and WP owner — **0 orphans**, **0 double ownership**.
- **Validation Command**: `python -X utf8 tools/cli/wp_status.py --check-ownership`

## Area / Squad Summary

| Area / Squad | WP Owner | Port Range | Source Files |
| :--- | :--- | :--- | ---: |
| Squad 1: Foundation & Core (Area 00) | `F1-F3 / Core, Native, Plugin` | `20000-20999` | 31 |
| Squad 2: Worldgen Parity (Area 03) | `WG*` | `21000-21999` | 28 |
| Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` | `22000-22999` | 39 |
| Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` | `23000-23999` | 37 |
| Squad 5: Mobs & AI (Area 08-09) | `MB*` | `24000-24999` | 41 |
| Squad 6: Player & Commands (Area 10-11) | `PL*` | `25000-25999` | 66 |
| Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` | `26000-26999` | 38 |
| Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` | `27000-27999` | 164 |
| Squad 9: Fuzzing & Coverage Closure (Area 16) | `VER* (tools/docs only)` | `28000-28999` | 0 |
| Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` | `29000-29999` | 9 |
| **Total** | — | — | **453** |

*(Note: Squad 9 owns `tools/difftest/scenarios/**` and verification reports under `docs/`, so it holds `0` source files under `src/`. Squad 1 additionally registers `1` C header row (`src/native/lw_outbuf.h`, bringing total table rows to `454`; `wp_status.py --check-ownership` checks `.goose`/`.c` only). Squad 2 includes `3` Wave-1/2 files pending `git add` (`src/world/worldgen/{biome,end,surface}.goose`: `25` tracked + `3` untracked = `28`). Squad 8 totals `135` `Wire & Crossplay (Area 01-02, 14)` rows + `29` `Networking & Crossplay (Area 01-02/14)` (`M0-M10`) rows = `164`.)*

## Canonical File Ownership Map

| File | Area / Squad | WP Owner |
| :--- | :--- | :--- |
| `livingworld.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/command/state/advancement.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/advancement_data.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/advancement_adv_b.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/advancement_end_adv_a.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/advancement_husbandry.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/advancement_story_nether.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/state/advancement_store.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/admin.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/admin_bans.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/damage.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/damage_types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/player.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/player_inv.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/player_meta.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/player_meta_score.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/state/player_meta_store.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/world.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/parity_player.goose` | Squad 6: Player & Commands (Area 10-11) | `W13B-14` |
| `src/command/state/parity_store.goose` | Squad 6: Player & Commands (Area 10-11) | `W13B-14` |
| `src/command/handlers/parity_ops.goose` | Squad 6: Player & Commands (Area 10-11) | `W13B-14` |
| `src/command/handlers/parity_world.goose` | Squad 6: Player & Commands (Area 10-11) | `W13B-14` |
| `src/command/handlers/world_blocks.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/handlers/world_border.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/command.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/engine/dispatch.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/engine/dispatch_exec_cond.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/engine/dispatch_execute.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/state/gamerule.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/parser/parser.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/parser/coords.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/parser/types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/state/recipe_book.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/recipe_book_a.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/data/recipe_book_b.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/state/registry.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/selector/selector.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/selector/meta.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/command/selector/parse.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/core/access.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth/bedrock.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth/crypto.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth/dtls_crypto.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth/skin_fetch.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/auth/types.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/config.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/config/env.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/config/parser.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/config/types.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/java_rng.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/logging.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/net.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/core/version.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/entity/boat.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/boss.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/boss/dragon.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/boss/end_mobs.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/boss/pending_summon.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/boss/wither.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/combat_sim.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/combat_sim/explosions.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/combat_sim/explosions_core.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/combat_sim/projectiles.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/server/tick_boss_raid.goose` | Squad 5: Mobs & AI (Area 08-09) | `W13B-09` |
| `src/entity/combat_sim/projectiles_spawn.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/combat_sim/types.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/drops.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/drops/physics.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/drops/store.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/entity/falling.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/entity/mob.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/brain.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/brain_goals.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/golem.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/hostile_a.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/hostile_b.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/lifecycle.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/movement.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/passive_taming.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/physics.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/physics_motion.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/registry.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/vanilla_registry.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/registry_defs.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/targeting.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mob/types.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/mobspawn.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/pathfind.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/pathfind/astar.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/pathfind/grid.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/pathfind/types.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/piglin.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/player.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/effects.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/effects_registry.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/inventory.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/persistence.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/uuid.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/vitals.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/vitals_combat.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/vitals_damage.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/vitals_env.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/player/vitals_spawn.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/entity/raid.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/raid_core.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/raid_rewards.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/sound.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/sound/blocks.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/sound/effects_map.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/sound/mob.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/sound/particles.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/sound/poses.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/entity/spatial.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/entity/spatial_grid.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/entity/spatial_push.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/entity/vehicle/minecart.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/vehicle/minecart_rails.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/vehicle/mount.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/villager.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/villager/lifecycle.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/villager/offers.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/villager/trading.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/entity/villager/types.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/gameplay/anticheat.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/anticheat/checks.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/anticheat/engine.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/anticheat/types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/blocks.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/gameplay/combat.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/combat/damage.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/combat/types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/combat/weapons.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/container.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/block_entities.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/codec.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/codec_v3.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/furnace.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/hopper.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/types.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/structure_loot.goose` | Squad 4: Containers & Items (Area 06-07) | `IT*` |
| `src/gameplay/container/workstation_anvil.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/workstation_brewing.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/container/workstations.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/crafting.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/crafting/crafter.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/crafting/helpers.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/crafting/matcher.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/crafting/matcher_shapeless.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/enchant.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/enchant/formulas.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/enchant/rules.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/enchant/table.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/enchant/types.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/experience.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/item.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/item/durability.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/item/properties.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/item/registry.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/gameplay/loot.goose` | Squad 5: Mobs & AI (Area 08-09) | `MB*` |
| `src/gameplay/permission.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/permission/engine.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/permission/storage.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/gameplay/permission/types.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/lw.goose` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/native/data/lw_bedrock_26_66_data.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/data/lw_block_table_26_3.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/data/lw_java_26_3_sync.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_crypto.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_crypto_asym.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_dtls_crypto.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_dtls_x509.c` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/native/lw_net.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_png.c` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/native/lw_net_transport.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_net_console_http.c` | Squad 1: Foundation & Core (Area 00) | `F1 / Core` |
| `src/native/lw_outbuf.h` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/native/lw_steel_bridge.c` | Squad 1: Foundation & Core (Area 00) | `F2 / Native` |
| `src/plugin/plugin.goose` | Squad 1: Foundation & Core (Area 00) | `F3 / Plugin` |
| `src/protocol/bedrock.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/cooldown_hud.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/handshake.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/handshake_packs.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/change_dimension.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/dtls.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/dtls_dispatch.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/dtls_handshake.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/sctp.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/sctp_cc.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `W13-BS02` |
| `src/protocol/bedrock/nethernet/sctp_sack.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `W13-BS03` |
| `src/protocol/bedrock/nethernet/sctp_chunks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/signaling.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/signaling_http.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/stun.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/nethernet/types.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/chunk_queue.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `W13-BL04` |
| `src/protocol/bedrock_packets/subchunk_enc.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `W13-BL03` |
| `src/protocol/bedrock/play_dimension.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `W13-BS08` |
| `src/protocol/bedrock/play_blocks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_blocks_interact.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_blocks_items.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_blocks_rules.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_break.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_combat.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_combat_melee.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_commands.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_inventory.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_inventory_requests.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_movement.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_movement_riding.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/play_movement_world.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/poll.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/raknet.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/session.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/session_spawn.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock/types.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/chunks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/chunks_block_actors.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/constants.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/crafting.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/creative.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_attributes.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_items.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_motion.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_skins.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_spawn.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_stack_req.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_transactions.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/entities_world.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/handshake.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/handshake_cmd_specs.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/handshake_commands.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/handshake_login.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/player_state.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/raknet.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/bedrock_packets/scoreboard.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/blockconv.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/codec.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/blocks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/chat_bossbar.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/chat_commands.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/chat_pl9.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/chat_ui.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/common.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/entities.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/entities_drops.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/entities_effects.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/players.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/players_combat.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/sync.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/sync_containers.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/sync_player_state.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/crossplay/sync_world.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/chunks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/damage_trace.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/handlers.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/handshake.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_chat.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_combat.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_container_workstations.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_containers.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_enchant.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_actions_quickmove.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/protocol/java/play_actions_slots.goose` | Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` |
| `src/protocol/java/play_actions_brewing.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `F1 / BP*` |
| `src/protocol/java/play_actions_vehicles.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world_break.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world_interact.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world_items.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world_move.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/play_world_place.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/poll.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/respawn.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/protocol/java/transport.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/transport_damage.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/transport_io.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/transport_melee.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/transport_queue.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/transport_vitals.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/types.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java/waypoints.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/protocol/java_packets.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/advancements.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/chunks.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/commands.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/commands_builders.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/commands_ext.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/constants.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/containers.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/damage_feedback.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/decoders.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/entities.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/entity_meta.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/entity_spawn.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/generated_damage_feedback.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_packets/play_state.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/java_registries.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/nbt.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/decode.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/dom.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/encode.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/schema.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/snbt_encode.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/nbt/snbt_parse.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/protocol/resourcepack.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack/convert.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack/loader.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack/registry.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack/zip.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack_archive.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack_auto.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack_cooldown.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/resourcepack_http.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/skinbridge.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/skinbridge/cache.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/skinbridge/mineskin.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/protocol/skinbridge/rgba.goose` | Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` |
| `src/server/server.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/server/server_loop.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/server/tick_players.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/server/tick_state.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/server/tick_world.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/server/tui.goose` | Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` |
| `src/world/chunk.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/chunk_access.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/chunk_sections.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/chunk_compact.goose` | Squad 2: Worldgen Parity (Area 03) | `CG*` |
| `src/world/convert.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/convert_bedrock.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/crack.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/crack_mining.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/crack_support.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/dimension.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/fire.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/fire_flammability.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/fire_tick.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/fluid.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/fluid_flow.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/fluid_state.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/hunger.goose` | Squad 6: Player & Commands (Area 10-11) | `PL*` |
| `src/world/interact.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/dripleaf.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional_blocks.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional_doors.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional_tools.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional_types.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/interact/functional_world.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/light.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/light/core.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/light/incremental.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/light/recompute_3x3.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/light/single.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/persistence.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/persistence/chunks.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/persistence/meta.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/persistence/tickets.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/persistence_upgrade.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/randomticks.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/grass.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/growth.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/growth_crops.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/helpers.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/tick.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/randomticks/tick_helpers.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/components.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/components_diodes.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/devices.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/devices_io.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/interact.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/pistons.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/pistons_resolve.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/power.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/power_wire.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/propagate.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/ticks.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/redstone/types.goose` | Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` |
| `src/world/terrain.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/biomes.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/dimensions.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/dimensions_end.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/dimensions_nether.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/noise.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/overworld.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/terrain/async_gen.goose` | Squad 2: Worldgen Parity (Area 03) | `W13-BS06` |
| `src/world/terrain/structures_overworld.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/weather.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/weather_sleep.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/weather_time.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/blocks.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/chunks.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/lighting.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/scheduler.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/support.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/support_place.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/support_predicates.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/tick.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/world/types.goose` | Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` |
| `src/world/worldgen/biome.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/carver.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/climate.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/density.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/end.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/features.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/mc263_content.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/nether_end.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/noise.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/pipeline.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/rng.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/spline.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/structures.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/world/worldgen/surface.goose` | Squad 2: Worldgen Parity (Area 03) | `WG*` |
| `src/command/ext_commands.goose` | Squad 6: Player & Commands (Area 10-11) | `M0-M10` |
| `src/plugin/bedrock_addon.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/bedrock_hosts_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/bedrock_script_runtime.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/bridge.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/bukkit_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/coexistence.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/cross_edition.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/datapack_loader.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/datapack_runtime.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/discovery.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/event_bus.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/fabric_quilt_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/forge_neoforge_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/lifecycle.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/manifest.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/nukkit_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/pack_translator.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/persistence.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/pmmp_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/registry.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/reload_manager.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/resolver.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/resource_pack_host.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/scheduler.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/security.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/sponge_folia_compat.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/telemetry.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/plugin/types.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
| `src/native/lw_ext_bridge.c` | Squad 1: Foundation & Core (Area 00) | `F1 / Native` |
| `src/server/extension_host.goose` | Squad 8: Networking & Crossplay (Area 01-02/14) | `M0-M10` |
