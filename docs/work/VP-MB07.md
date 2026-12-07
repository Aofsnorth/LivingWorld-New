# VP-MB07: Ender Dragon & Wither Vanilla Java 26.3 Parity Audit

- **Agent**: MB07 (`WP: VP-MB07`)
- **Owned Paths**: `src/entity/boss/dragon.goose`, `src/entity/boss/wither.goose`, `docs/work/VP-MB07.md`
- **Oracle Reference**: Read-only bytecode & data-pack inspection of `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`EnderDragon`, `EnderDragonFight`, `EndCrystal`, `EndSpikeFeature$SpikeCacheLoader`, `EnderDragonPhase`, `AbstractDragonSittingPhase`, `DragonSittingFlamingPhase`, `DragonSittingScanningPhase`, `DragonSittingAttackingPhase`, `WitherBoss`, `WitherSkull`, `AbstractHurtingProjectile`, plus `data/minecraft/tags/` and `loot_table/entities/`).
- **Read-Only Related Context**: `src/entity/boss/end_mobs.goose`, `src/entity/boss.goose`, `src/server/tick_boss_raid.goose`, `src/world/worldgen/nether_end.goose`, `src/world/worldgen/end.goose`, `tests/test_area09_villagers_bosses.goose`, `tests/test_vanilla_parity.goose`, `docs/work/VP-WG07.md`.

---

## 1. Audit Findings (`file:line` vs. Vanilla Java 26.3)

### 1.1 Ender Dragon (`src/entity/boss/dragon.goose`)

- **Max HP & Crystal Constants (`dragon.goose:12-27`) — PASS**:
  - `DRAGON_MAX_HP = 200.0` matches `EnderDragon.createAttributes()` (`MAX_HEALTH = 200.0d`).
  - `DRAGON_CRYSTAL_COUNT = 10`, `DRAGON_CRYSTAL_RING_RADIUS = 42.0` match `EndSpikeFeature$SpikeCacheLoader.load`.
  - `DRAGON_CRYSTAL_HEAL_RANGE_SQ = 1024.0` (32 blocks), `DRAGON_CRYSTAL_HEAL_INTERVAL = 10`, `DRAGON_CRYSTAL_HEAL_AMOUNT = 1.0` match `EnderDragon.checkCrystals()` (`tickCount % 10 == 0 -> +1.0f`, 32-block search).
  - `DRAGON_CRYSTAL_DESTROY_DAMAGE = 10.0` matches `EnderDragon.onCrystalDestroyed` (`10.0f` explosion damage to `head`).
  - `DRAGON_CRYSTAL_EXPLOSION = 6.0` matches `EndCrystal.hurtServer` (`6.0f`, `ExplosionInteraction.BLOCK`).
  - `DRAGON_DEATH_TICKS = 200`, `DRAGON_XP_FIRST_KILL = 12000`, `DRAGON_XP_SUBSEQUENT_KILL = 500`, `DRAGON_RESPAWN_CRYSTALS = 4` match `EnderDragon.tickDeath()` (10 waves of `floor(xp * 0.08f)` at ticks `155..200` + `floor(xp * 0.2f)` at tick `200`) and `EnderDragonFight`.
  - `EXIT_PORTAL_X/Y/Z = (0, 64, 0)` and `DRAGON_EGG_Y = 68` (`EXIT_PORTAL_Y + 4`, top of `dy = 0..3` bedrock podium pillar per `EndPodiumFeature` / `EnderDragonFight.setDragonKilled` `MOTION_BLOCKING` heightmap).
- **End Crystal Ring Angle (`dragon.goose:149-151` pre-edit -> `154-156` fixed) — FIXED**:
  - Previous `angle = i * TWO_PI / 10` produced `sin(+PI) = +1.2246e-16`, flooring pillar `i = 5` to `(-42, 0)` (`z = 0.5`).
  - Vanilla `EndSpikeFeature$SpikeCacheLoader.load` computes `2.0 * (-Math.PI + (Math.PI / 10.0) * i)`, producing `sin(-PI) = -1.2246e-16`, flooring pillar `i = 5` to `(-42, -1)` (`z = -0.5`), matching `worldgen::end_spikes_for_seed` (`src/world/worldgen/nether_end.goose:44-46`).
  - Note: `cy = 77.0 + (i * 3)` already matches unshuffled `height + 1.0` (`(76 + i * 3) + 1.0`). Seed-shuffled pillar heights remain a follow-up wiring task (see § 3).
- **Perch Damage Cap Scaling (`dragon.goose:254` pre-edit -> `259-260` fixed) — FIXED (partial; strict `>` deferred)**:
  - Scaled cap dynamically to `d.max_health * 0.25` (falling back to `DRAGON_PERCH_DAMAGE_CAP = 50.0` if non-finite/non-positive), matching `EnderDragon.hurt` (`0.25f * getMaxHealth()`).
  - **Deferred comparison edge case**: Vanilla `EnderDragon.hurt` uses strict `>` (`fcmpl; ifle`), so exactly `50.0` damage does not yet trigger takeoff. Preserved `>=` because `tests/test_area09_villagers_bosses.goose:398-399` (outside ownership) explicitly asserts `damage_dragon(d, 50.0, false) == 50.0` transitions to `DragonPhase.Takeoff`.
- **Crystal Destruction Heal Timer (`dragon.goose:276-279` pre-edit -> `282-286` fixed) — FIXED**:
  - Reset `d.heal_timer = 0` when the active healing crystal is destroyed.
- **Death Sequence XP, `previously_killed` Latch, and Drift (`dragon.goose:329-339` pre-edit -> `336-352` fixed) — FIXED**:
  - Non-End dragons (`d.dim != 1`, no `EnderDragonFight`) previously dropped `12000` XP when `!previously_killed`; Vanilla `EnderDragon.tickDeath()` defaults to `500` XP unless `dragonFight != null && !dragonFight.hasPreviouslyKilledDragon()`.
  - Latched `d.previously_killed = true` on End death (`d.dim == 1`) immediately after computing `xp_dropped` and `dragon_egg_spawned`, matching `EnderDragonFight.setDragonKilled()`.
  - Added negative guard on `d.death_ticks` and `+0.1` Y drift per death tick matching `EnderDragon.tickDeath()` (`new Vec3(0.0, 0.1f, 0.0)`).
- **Perching -> BreathAttack Timer (`dragon.goose:412-414` pre-edit -> `425-427` fixed) — FIXED**:
  - Transition from `Perching` to `BreathAttack` at tick `60` previously did not reset `d.phase_ticks`, truncating `BreathAttack` from `200` ticks (`DragonSittingFlamingPhase.FLAME_DURATION = 200`) to `140` ticks.
- **Stale Section Banner (`dragon.goose:452-455` pre-edit) — FIXED**:
  - Removed leftover trailing `// Wither` header comment after the file split.
- **Known Architectural Simplifications (documented, not altered to preserve API/test compatibility)**:
  - `DragonPhase` (`dragon.goose:48-57`) models 8 states (`Circling`, `Strafing`, `LandingApproach`, `Perching`, `BreathAttack`, `Takeoff`, `Dying`, `Dead`); Vanilla `EnderDragonPhase` defines 11 runtime phases (`HOLDING_PATTERN`, `STRAFE_PLAYER`, `LANDING_APPROACH`, `LANDING`, `TAKEOFF`, `SITTING_FLAMING`, `SITTING_SCANNING`, `SITTING_ATTACKING`, `CHARGING_PLAYER`, `DYING`, `HOVERING`).
  - `damage_dragon` (`dragon.goose:243`) does not differentiate hit sub-entities; Vanilla `EnderDragon.hurt` applies full damage to `head`/`neck` and `amount / 4.0f + min(amount, 1.0f)` to `body`/`tail1..3`/`wing1..2` (rejecting `< 0.01f`).
  - `AbstractDragonSittingPhase.onHurt` blocks specifically `AbstractArrow` and `WindCharge` (igniting them for 1s), represented here by the `is_projectile` flag.
  - `EndCrystal.hurtServer` suppresses re-explosion when destroyed by `#minecraft:is_explosion` to prevent infinite chain explosions.
  - `EnderDragon.checkCrystals` re-scans AABB-inflated 32 blocks with `1/10` per-tick probability; immediate Euclidean check is preserved because `tests/test_area09_villagers_bosses.goose:377-385` expects linking & `+1.0` HP within exactly 10 ticks.

### 1.2 Wither (`src/entity/boss/wither.goose` & `dragon.goose:36-46, 95-130`)

- **Core Java 26.3 Stats (`dragon.goose:36-46`, `wither.goose:12-60`) — PASS**:
  - `WITHER_MAX_HP = 300.0` (`WitherBoss.createAttributes()`), `WITHER_SPAWN_HP = 100.0` (`getMaxHealth() / 3.0f` in `makeInvulnerable()`), `WITHER_ARMOR_HP = 150.0` (`max_health * 0.5` in `isPowered()`).
  - `WITHER_INVULN_TICKS = 220`, `WITHER_SPAWN_EXPLOSION_POWER = 7.0` (`explode(..., 7.0f, false, MOB)`), charging `+10.0` HP every 10 ticks (Java 300 HP; `+20.0` for Bedrock 600 HP via `end_mobs.goose:13`).
  - `spawn_wither_summoned_dim` (`wither.goose:33-46`) spawns at full `300.0` HP with `invuln_ticks = 0` matching `/summon minecraft:wither` (no `makeInvulnerable()`).
  - `WITHER_SKULL_COOLDOWN = 40` (`RangedAttackGoal(this, 1.0, 40, 20.0f)`), `WITHER_REGEN_INTERVAL = 20` (`+1.0f` HP every 20 ticks), `WITHER_XP = 50` (`xpReward = 50`).
  - `WITHER_SKULL_DAMAGE = 8.0` (`WitherSkull.onHitEntity` when owned by `LivingEntity`), `blast_power = 1.0` (`WitherSkull.onHit`), blue skull breaks non-`#minecraft:wither_immune` blocks including obsidian (`getBlockExplosionResistance` caps resistance to `min(0.8f, base)`).
  - Blue skull `1/1000` random chance (`wither.goose:173`) matches `random.nextFloat() < 0.001f` for central head (`head == 0`).
  - Nether Star drop on death (`wither.goose:62-68`) matches `WitherBoss.dropCustomDeathLoot` (`Items.NETHER_STAR`, extended lifetime; `loot_table/entities/wither.json` is empty).
  - `is_wither_armored` (`wither.goose:58-60`) checks `w.health <= w.max_health * 0.5` after `invuln_ticks <= 0` (supporting both Java 150 HP and Bedrock 300 HP thresholds; note Vanilla `isPowered()` does not gate on `invuln_ticks <= 0`, though `hurtServer` already blocks non-bypassing damage during invulnerability).
- **Central Head Skull Origin Y (`wither.goose:92, 103` pre-edit -> `dragon.goose:46`, `wither.goose:90, 103` fixed) — FIXED**:
  - Previously fired from `w.y + 2.0`. Vanilla `WitherBoss.getHeadY(0)` returns `this.getY() + 3.0 * this.getScale()` (side heads `1..2` use `2.2`). Updated to `w.y + WITHER_MAIN_HEAD_Y_OFFSET` (`3.0`).
- **0-HP / NaN Guard in `tick_wither` & Death Helper (`wither.goose:62-87, 150-153` fixed) — FIXED**:
  - Extracted `finalize_wither_death(w)` to deduplicate the two identical death blocks in `damage_wither`.
  - Added `!is_finite(w.health) || !(w.health > 0.0)` check in `tick_wither` after `invuln_ticks <= 0` so a mutated 0-HP alive Wither finalizes death instead of firing skulls indefinitely.
- **Target Coordinate Finiteness Guard (`wither.goose:170-171` fixed) — FIXED**:
  - Aligned `tick_wither` with `tick_dragon` (`dragon.goose:377`) by requiring finite `(target_x, target_y, target_z)` before firing a skull.
- **Stale Comment (`wither.goose:10` pre-edit) — FIXED**:
  - Removed erroneous `// --- Ender Dragon Constants ---` above `import entity.boss.dragon;`.
- **Known Architectural Simplifications (documented)**:
  - `WitherBoss.createAttributes()` sets natural `ARMOR = 4.0` (`FOLLOW_RANGE = 40.0`, `MOVEMENT_SPEED = FLYING_SPEED = 0.6f`). `damage_wither` takes post-armor damage (tested directly by `tests/test_area09_villagers_bosses.goose:471, 476`).
  - `WitherBoss.hurtServer` blocks specifically `AbstractArrow` and `WindCharge` when powered, ignores `#minecraft:wither_immune_to` (`minecraft:drown`) and `WitherBoss`-sourced damage, and allows `#minecraft:bypasses_invulnerability` during `invuln_ticks > 0`.
  - `WitherSkull` omits per-kind inertia (`0.73f` blue vs `0.95f` black), ownerless magic damage (`5.0f`), Wither `+5.0f` heal on skull kill, and side-head `10..19`t attack timers (`idleHeadUpdates > 15` blue skull on Normal/Hard only). Wither II effect duration (`0/200/800`t) is in `src/entity/boss/end_mobs.goose:27`.

---

## 2. Summary of Fixes Made

- `src/entity/boss/dragon.goose`:
  - Added `DRAGON_SPIKE_PI` / `DRAGON_SPIKE_ANGLE_STEP` (`:32-33`) and switched `init_end_crystals` (`:150-157`) to Vanilla `2.0 * (-PI + (PI/10) * i)` so pillar `i = 5` floors to `(-42, -1)` (`z = -0.5`).
  - Added `WITHER_MAIN_HEAD_Y_OFFSET = 3.0` (`:46`).
  - Scaled `damage_dragon` perch takeoff cap to `d.max_health * 0.25` with fallback to `DRAGON_PERCH_DAMAGE_CAP` (`:259-260`).
  - Reset `d.heal_timer = 0` on active healing crystal destruction (`:284`).
  - Fixed `tick_dragon` `Dying` state (`:336-352`): guarded negative `death_ticks`, added `+0.1` Y drift per tick, restricted `12000` XP to first End fight kill (`500` XP outside End), and latched `d.previously_killed = true` on End kill.
  - Reset `d.phase_ticks = 0` on `Perching -> BreathAttack` (`:425-427`) for full 200-tick breath duration.
  - Removed trailing stale `// Wither` section banner.
- `src/entity/boss/wither.goose`:
  - Removed stale `// --- Ender Dragon Constants ---` comment (`:10` pre-edit).
  - Extracted `finalize_wither_death` (`:62-68`) and guarded 0-HP / NaN alive Withers in `tick_wither` (`:150-153`).
  - Fixed central head firing origin in `fire_wither_skull` from `w.y + 2.0` to `w.y + WITHER_MAIN_HEAD_Y_OFFSET` (`3.0`) (`:90, 103`).
  - Added finite target coordinate guard in `tick_wither` (`:170-171`).

---

## 3. Verification & Cross-WP Handoff Needs

- **Checks run in this lane**:
  - `python tools/cli/check_deps.py` — **PASS** (`439 .goose files`, `2346` internal import edges, `0` violations, `0` cycles).
  - Balanced delimiter check (`{}`, `()`, `[]`) on both modified files — **PASS**.
  - `goose build`, `goose run`, and `server.jar` were **not** executed per task rules.
- **Required verification by Prime Orchestrator**:
  - Run `goose build` and tests covering `boss::` (`tests/test_area09_villagers_bosses.goose`, `tests/test_area12_ws7_hud_border.goose`, `tests/test_vanilla_parity.goose`, `tests/test_boss_summon_event.goose`, `tests/test_server.goose`).
  - Add unit assertions for pillar `i = 5` crystal coords `(-41.5, 92.0, -0.5)`, non-End dragon kill yielding `500` XP, `BreathAttack` 200-tick duration, `previously_killed` latch on death, and Wither central head `sk.y == w.y + 3.0`.
- **Cross-WP handoffs (outside MB07 ownership)**:
  1. **Server (`src/server/tick_boss_raid.goose`)**:
     - Line `197`: Ender Dragon boss bar uses `BOSS_COLOR_PURPLE` (`5`) + `BOSS_FLAG_PLAY_MUSIC` (`0x02`); Vanilla Java 26.3 `EnderDragonFight` uses `BossBarColor.PINK` (`0`) + `PLAY_MUSIC | CREATE_WORLD_FOG` (`0x06`).
     - Line `233`: Wither boss bar during spawn invulnerability uses `health / max_health` (`0.333 -> 1.0`, saturating 20 ticks early) instead of Vanilla `1.0 - invuln_ticks / 220.0` (`0.0 -> 1.0`).
     - Lines `417, 421`: Wire returned dragon fireballs, exit portal / dragon egg / XP orb spawning, End gateway placement (`worldgen::end_gateway_ring_order` + `end_gateway_ring_pos` + `end_gateway_block_at` from `VP-WG07.md:63`), and Wither skull projectiles (`target_obstructed`).
  2. **Seeded End Crystals (`VP-WG07.md:63`)**: Once `src/world/worldgen/end.goose` is compiled and integrated in CI, wire `worldgen::end_spikes_for_seed(world_seed)` + `worldgen::end_spike_crystal_pos(sp)` so dragon crystal heights/cages match the world seed's shuffled pillars.
  3. **Strict Perch Cap Test (`tests/test_area09_villagers_bosses.goose:398-399`)**: If tightening `damage_dragon` (`dragon.goose:260`) from `>=` to Vanilla strict `>`, update the test from `50.0` to `50.1` (or `51.0`).
