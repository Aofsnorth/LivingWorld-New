# Squad 6 — Player, Combat & Commands Oracle Summary (`docs/work/S6_ORACLE_SUMMARY.md`)

- **Branch**: `wp/s6-player-commands-oracle` (base `main` @ `ae2416e`)
- **Targets**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Subagent Reports**: `docs/work/S6_W8_BRIGADIER.md`, `docs/work/S6_W9_COMMANDS52.md`, `docs/work/S6_W10_TEST_MATRIX.md` (W1–W7 subagents hit global concurrent task limit and were integrated directly by Squad 6 Lead in the isolated worktree).

---

## 1. Closed Diffs & Verification Summary

1. **Player Motion & Physics (`src/entity/player/vitals.goose`)**:
   - Resolved duplicate `player::tick_player_motion(p, w)` overload collision (`vitals.goose:264` vs `vitals.goose:696`), retaining the single canonical Java 26.3 implementation (grounded `-0.0784000015258789`, lava `-0.02`, water `-0.005`, block slipperiness, climbing/sneak-hold, elytra, `motion_dirty` T+1 sync).
   - Updated `apply_player_motion_from_column` to set `p.motion_dirty = true` on `motion_y` delta for T+1 observer-then-owner sync.
2. **Combat, Env Damage, Effects & Death/Respawn (`src/gameplay/combat.goose`, `src/entity/player/{vitals_damage,effects}.goose`, `src/protocol/java/{respawn,waypoints}.goose`)**:
   - Verified melee crit/sweep (65536-pt `f32` sin/cos grid), knockback, axe shield-disable (`100` ticks), cooldown, fire/lava/cactus/magma/drowning/fall/absorption/`instant_health` T+1/T+2 lifecycle, 69-byte `RespawnInfo`, bundled observer re-pairing, and waypoint death teardown/respawn restore.
   - Updated `sync_player_respawn` (`respawn.goose:144`) to zero-copy `for &d in drop_store.items`.
3. **42 Gamerules, 122 Advancements, Brigadier `/execute`/`/damage` & 60 Commands (`src/command/*`)**:
   - Verified all 42 Java 26.3 gamerules (`gamerule.goose`) and wired `fall_damage` (idx 8) + `random_tick_speed` (idx 11) in `sync_gamerule_to_world` (closing PL6 ICR-PL6-02 and Squad 3 ICR).
   - Hardened Brigadier tokenizer, SNBT integer/typed-array validation, `parse_item_predicate`, multi-tag AND selectors, iterative nested `/execute`, `/scoreboard` <-> `/execute` interop, and mob-aware `/damage` across all 51 damage types (`S6_W8_BRIGADIER.md`).
   - Registered all 8 PL10 admin commands under `EXTENDED_SPEC_COUNT = 60` (preserving `BUILTIN_SPEC_COUNT = 23` and `TOTAL_SPEC_COUNT = 52`), verified 128-bit `/advancement` (122 advancements across 5 tabs) & 43 recipes, synced `/tag` & `/team` with `selector.goose`, hardened `/scoreboard` & `/clone`, and added `Pl9DomainStore` drain helpers (`S6_W9_COMMANDS52.md`).
4. **Area 10 & Area 11 Test Suites (`tests/test_area10_player.goose`, `tests/test_area11_commands.goose`)**:
   - Fixed `java_proto::DAMAGE_TYPE_{OUT_OF_WORLD,STARVE,GENERIC}` -> `java_packets::*` in `test_area10_player.goose:567-569`.
   - Added runtime env-damage/absorption/respawn tests and full-loop assertions across all 42 gamerules, 122 advancements (`idx >= 64`), 43 recipes, and 52 commands (`S6_W10_TEST_MATRIX.md`). Both `test_area10_player.goose` and `test_area11_commands.goose` pass 100%.

---

## 2. Protocol Bridge ICRs for Squad 8 (and Server/Core)

- **ICR-S6-01 (T+1 Motion Sync)**: `src/server/server_loop.goose` & `src/protocol/java/transport.goose` — invoke `player::tick_player_motion(p, w)` and flush `SetEntityMotion` at T+1 when `p.motion_dirty` is set (observer then owner).
- **ICR-S6-02 (Melee Combat Wire)**: `src/protocol/java/play_actions.goose` — wire `combat::pvp_knockback` for sprint/airborne melee hits and `player::reset_attack_cooldown` for empty-payload Java `punch` packets (leaving missing-target attacks unconsumed).
- **ICR-S6-03 (Env Damage & Absorption Wire)**: `src/protocol/java/transport.goose` & `src/server/server_loop.goose` — forward `fire_damage`/`drowning_damage`/`fall_damage`/`freeze_damage` gamerules; emit `UpdateAttributes` (`max_absorption`) + metadata index 17 on shield changes and suppress `SetHealth` when `p.last_damage_absorbed_only`.
- **ICR-S6-04 (Advancements, Stats & Recipes Wire)**: `src/protocol/java/{play_actions,play_state}.goose` — drain `adv_take_pending` -> `UpdateAdvancements`, wire `command::g_stats` -> `AwardStats`, and sync `RecipeBookAdd`.
- **ICR-S6-05 (Brigadier & `/damage` Wire)**: `src/protocol/java/{chat_commands,play_actions,play_state}.goose` — dispatch via `command::dispatch_with_mobs`, handle `CommandActionKind.DamageTarget` -> `DamageEvent`/`SetHealth`, and encode typed Brigadier nodes in `CB_PLAY_COMMANDS` using `all_spec_count()` (`60`).
- **ICR-S6-06 / ICR-XT4-01 (`Pl9DomainStore` Java & Bedrock Bridges)**: Drain `g_pl9_store.{title_events,sound_events,particle_events}` (using `pl9_clear_*_events()`) and observe `objectives`/`scores`/`display_*`, `teams`, `bossbars`, and `g_worldborder` for Java `26.3` (`SetTitleText`, `SetObjective`, `SetScore`, `SetPlayerTeam`, `BossEvent`, `Sound`, `LevelParticles`, `InitializeBorder`) and Bedrock `26.66` (`SetTitle`, `BossEvent`, `SetDisplayObjective`, `SetScore`, `PlaySound`, `SpawnParticleEffect`).
- **ICR-S6-07 (Respawn & Waypoints Cross-Edition)**: Align moving waypoint cadence and mirror Java `26.3` respawn/locator bar rules to Bedrock `26.66`.
