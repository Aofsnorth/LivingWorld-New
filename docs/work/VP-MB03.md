# VP-MB03: Hostile Overworld A & B AI Parity Audit (Java 26.3)

**Agent:** MB03 (`sub_3`)  
**Owned paths:** `src/entity/mob/hostile_a.goose`, `src/entity/mob/hostile_b.goose`, `docs/work/VP-MB03.md`  
**Read-only references:** `src/entity/mob/brain.goose`, `src/entity/mob/brain_goals.goose`, `src/entity/mob/targeting.goose`, `src/entity/mob/physics.goose`, `src/entity/mob/lifecycle.goose`, `src/entity/mob/registry_defs.goose`, `src/entity/villager/lifecycle.goose`, `tests/test_area08_mobs.goose`  
**Oracle basis:** Static `javap` bytecode/data inspection of `.cache/mc-26.3/versions/26.3/server-26.3.jar` (no `goose build`, `goose run`, or `server.jar` executed per mission rules).

---

## 1. Audit Findings (`file:line`)

### 1.1 `src/entity/mob/hostile_a.goose` (113 lines post-edit)

- **Zombie / Husk underwater conversion (`hostile_a.goose:9-10, 26-56`) — FIXED**
  - Constants `ZOMBIE_DROWN_SUBMERGE_TICKS = 600` and `ZOMBIE_DROWN_CONVERT_TICKS = 300` match Java 26.3 `Zombie.<init>` (`ConversionTracker` args `600`, `300`). Species gate (`MOB_ZOMBIE` -> `MOB_DROWNED`, `MOB_HUSK` -> `MOB_ZOMBIE`; `Drowned`/`ZombieVillager` `convertsInWater() == false`) matches.
  - **Discrepancy (Wave 104G regression in `ebf56a8f`):** Prior lines `30-42` kept ticking `converting_ticks` after leaving water, citing pre-26.x `Zombie.tick()`. In Java 26.3, `Zombie.tick()` delegates to `ConversionTracker.tick()` with `isAfflicted = () -> this.isEyeInFluid(FluidTags.WATER)` (`Zombie.lambda$new$0`). Bytecode offsets `40..126` branch to `afflictionTime = -1; setConverting(false);` whenever `!isAfflicted`, canceling active conversion on water exit. **Fixed** (`:30-37`).
- **Skeleton / Stray / Bogged bow cadence (`hostile_a.goose:61-66`) — PASS**
  - `AbstractSkeleton`: `40t` Easy/Normal (`getAttackInterval`), `20t` Hard (`getHardAttackInterval`).
  - `Bogged`: `70t` Easy/Normal, `50t` Hard.
- **Creeper fuse & blast radius (`hostile_a.goose:11-15, 70-83`) — FIXED**
  - `CREEPER_FUSE_TICKS = 30` (`DEFAULT_MAX_SWELL = 30`), `CREEPER_POWER_NORMAL = 3.0` (`DEFAULT_EXPLOSION_RADIUS = 3`), `CREEPER_POWER_CHARGED = 6.0` (`* 2.0f`), `CREEPER_IGNITE_RANGE_SQ = 9.0`, `CREEPER_CANCEL_RANGE_SQ = 49.0` all match `Creeper.class`.
  - **Discrepancy:** Prior line `68` used `dist_sq <= CREEPER_IGNITE_RANGE_SQ`. Java 26.3 `SwellGoal.canUse()` uses strict `distanceToSqr(target) < 9.0d` (`dcmpg; ifge`), while `SwellGoal.tick()` cancels at `> 49.0d` (`<= 49.0` keeps swelling). **Fixed** (`:72`), aligning with both `SwellGoal` and `brain.goose:301`.
- **Spider daytime neutrality (`hostile_a.goose:86-89`) — PASS**
  - `Spider$SpiderTargetGoal.canUse()` blocks targeting when `getLightLevelDependentMagicValue() >= 0.5f`. With `LevelReader`'s Overworld ramp `f / (4 - 3f)` (`f = L / 15`, `ambientLight = 0.0`), `L = 11 -> 11/27 ≈ 0.407 < 0.5` (hostile) and `L = 12 -> 0.5 >= 0.5` (neutral).
- **Cave Spider poison duration (`hostile_a.goose:92-96`) — PASS**
  - `CaveSpider.doHurtTarget`: Easy/Peaceful `0`, Normal `7 * 20 = 140t`, Hard `15 * 20 = 300t`.
- **Slime & Magma Cube size scaling (`hostile_a.goose:101-113`) — FIXED**
  - HP `size * size` (`AbstractCubeMob.setCubeMobHealth`), Slime damage `0` for tiny (`size <= 1`, `canDealDamage() == !isTiny()`) else `size`, Magma Cube damage `size + 2` including tiny (`MagmaCube.canDealDamage() == isEffectiveAi()`) all match.
  - **Discrepancy:** `u8` input `size` was only floored at `1` (`size == 0 -> 1`) without capping at `127`. Java 26.3 `AbstractCubeMob.setSize()` executes `Mth.clamp(size, 1, 127)`. **Fixed** (`:102, :107`).

### 1.2 `src/entity/mob/hostile_b.goose` (208 lines post-edit)

- **Enderman stare & teleport (`hostile_b.goose:9-20`) — FIXED**
  - `ENDERMAN_TELEPORT_ATTEMPTS = 64` (`Enderman.repeatedlyTryToTeleport()`), `ENDERMAN_TELEPORT_HORIZ = 32` (`(nextDouble() - 0.5) * 64.0`), and `enderman_is_stared_at` (`dot > 1.0 - 0.025 / dist`, pumpkin exemption via `PLAYER_NOT_WEARING_DISGUISE_ITEM`, `dist <= 64.0`) match `Enderman.class` & `LivingEntity.isLookingAtMe`.
  - **Discrepancy:** `ENDERMAN_TELEPORT_VERT` was `16`. Java 26.3 `Enderman.teleport()` computes `getY() + (random.nextInt(64) - 32)` (`[-32, +31]`, half-range `32`). (`teleportTowards` uses `nextInt(16) - 8`.) **Fixed** (`:11`).
- **Witch self-drink & attack potions (`hostile_b.goose:36-65`) — PASS (signature note below)**
  - Self-drink priority & probabilities match `Witch.aiStep()`: Water Breathing `0.15`, Fire Resistance `0.15`, Healing `0.05` (`health < maxHealth`), Swiftness `0.50` (`dist_sq > 121.0 && !has_speed`).
  - Offensive splash selection matches `Witch.performRangedAttack()`: Slowness (`dist >= 8.0`), Poison (`hp >= 8.0`), Weakness (`dist <= 3.0`, `0.25` chance), else Harming.
- **Phantom insomnia (`hostile_b.goose:68-77`) — PASS (locked-test note below)**
  - `PHANTOM_INSOMNIA_TICKS = 72000` matches `PhantomSpawner.class`.
- **Silverfish call range (`hostile_b.goose:80-88`) — PASS**
  - `±10` XZ, `±5` Y matches `Silverfish$SilverfishWakeUpFriendsGoal.tick()`.
- **Breeze (`hostile_b.goose:91-98`) — FIXED**
  - `BREEZE_MAX_HP = 30.0` (`Breeze.createAttributes()`), `BREEZE_WIND_CHARGE_DMG = 1.0` (`AbstractWindCharge.onHitEntity()`), projectile deflection matches (note: vanilla excludes `WIND_CHARGE` and `BREEZE_WIND_CHARGE`).
  - **Discrepancy:** `BREEZE_LEAP_COOLDOWN` and `BREEZE_SHOOT_COOLDOWN` were both `40`. Java 26.3 `LongJump.JUMP_COOLDOWN_TICKS = 10` (`2` when hurt) and `Shoot.SHOOT_COOLDOWN_TICKS = 10` (separate from `SHOOT_INITIAL_DELAY_TICKS = 15`, `SHOOT_RECOVER_DELAY_TICKS = 4`). **Fixed** (`:93-94`).
- **Warden (`hostile_b.goose:101-153`) — FIXED**
  - `MAX_HP = 500`, `ANGER_MAX = 150`, `VIBRATION = 35`, `HURT = 100` (`ANGRY(80) + ON_HURT_ANGER_BOOST(20)`), `SONIC_RANGE_H = 15`, `SONIC_RANGE_V = 20`, `SONIC_CHARGE = 34`, `SONIC_COOLDOWN = 40`, `SONIC_DAMAGE = 10.0` (Normal; `sonic_boom.json` `scaling: "always"`), `DECAY_TICKS = 20`, `DARKNESS_INTERVAL = 120`, `DARKNESS_DURATION = 260`, `DARKNESS_RANGE_SQ = 400.0` all match.
  - Comment clarified on `WARDEN_ANGER_AGITATED = 80` (`:103`): value `80` corresponds to `AngerLevel.ANGRY` (required for sonic boom & targeting), whereas `AngerLevel.AGITATED` is `40`.
  - **Discrepancy:** `warden_can_sonic_boom` used `<=` on XZ and Y. Java 26.3 `SonicBoom` calls `Entity.closerThan(target, 15.0, 20.0)`, which checks strict `lengthSquared(dx, dz) < square(xz) && square(dy) < square(y)` (`dcmpg; ifge`). **Fixed** (`:152`).
- **Guardian (`hostile_b.goose:156-166`) — PASS (locked-test note below)**
  - `MAX_HP = 30.0`, `LASER_TICKS = 80`, `SPIKES_THORNS = 2.0` match `Guardian.class`.
- **Illagers & Ravager (`hostile_b.goose:169-208`) — FIXED**
  - `RAVAGER_MAX_HP = 100.0`, `MELEE_DAMAGE = 12.0`, `STUN_TICKS = 40`, `ROAR_DELAY = 20`, `ROAR_DAMAGE = 6.0`, `VINDICATOR_AXE_DAMAGE = 13.0` (`5.0` base + `6.0` axe + `2.0` iron), `PILLAGER_CROSSBOW_TICKS = 25` (`1.25f * 20`), and `tick_ravager_stun` (`roar_ticks == 10` fire tick after 40 stun ticks) match bytecode.
  - **Discrepancy:** `ravager_on_shield_block` lacked `Ravager.blockedByItem`'s `if (this.roarTick == 0)` guard and eagerly set `roar_ticks = 20` instead of letting `tick_ravager_stun` arm `roar_ticks = 20` when `stun_ticks` hits `0` (matching `Ravager.aiStep()`). **Fixed** (`:183-189`).

---

## 2. Fixes Made

| File & Lines | Symbol | Before | After | Java 26.3 Evidence |
|---|---|---|---|---|
| `src/entity/mob/hostile_a.goose:30-37` | `tick_underwater_conversion` | Kept converting when `!in_water` | Cancels `is_converting` and resets counters when `!in_water` | `ConversionTracker.tick()` + `Zombie.lambda$new$0` (`isEyeInFluid(WATER)`) |
| `src/entity/mob/hostile_a.goose:72` | `tick_creeper_fuse` | `dist_sq <= CREEPER_IGNITE_RANGE_SQ` | `dist_sq < CREEPER_IGNITE_RANGE_SQ` | `SwellGoal.canUse()` (`dcmpg 9.0d; ifge`) |
| `src/entity/mob/hostile_a.goose:102,107` | `slime_max_health`, `slime_attack_damage` | Unbounded upper `u8` size | Clamped to `[1, 127]` | `AbstractCubeMob.setSize()` (`Mth.clamp(size, 1, 127)`) |
| `src/entity/mob/hostile_b.goose:11` | `ENDERMAN_TELEPORT_VERT` | `16` | `32` | `Enderman.teleport()` (`nextInt(64) - 32`) |
| `src/entity/mob/hostile_b.goose:93-94` | `BREEZE_LEAP_COOLDOWN`, `BREEZE_SHOOT_COOLDOWN` | `40`, `40` | `10`, `10` | `LongJump.JUMP_COOLDOWN_TICKS = 10`, `Shoot.SHOOT_COOLDOWN_TICKS = 10` |
| `src/entity/mob/hostile_b.goose:103` | `WARDEN_ANGER_AGITATED` | Commentless `80` | Clarified `AngerLevel.ANGRY = 80` (`AGITATED = 40`) | `AngerLevel.<clinit>` |
| `src/entity/mob/hostile_b.goose:152` | `warden_can_sonic_boom` | `<=` on XZ and Y | Strict `<` on XZ and Y | `Entity.closerThan(Entity, double, double)` |
| `src/entity/mob/hostile_b.goose:183-189` | `ravager_on_shield_block` | No `roar_ticks` guard; eager `roar_ticks = 20` | Rejects when `roar_ticks != 0`; leaves `roar_ticks` to `tick_ravager_stun` | `Ravager.blockedByItem()` + `Ravager.aiStep()` |

---

## 3. Deferred Locked-Test Nuances & Out-of-Scope Cross-File Findings

### Locked by `tests/test_area08_mobs.goose` (not owned by MB03)
- `hostile_a.goose:47`: `ConversionTracker.tick()` sets `afflictionTime = -1` on exit and triggers on `--conversionTime < 0` (301 ticks); kept `>= 300` (`600 + 300 = 900`) to preserve `tests/test_area08_mobs.goose:1097-1106`.
- `hostile_b.goose:76`: `PhantomSpawner` rolls `random.nextInt(timeSinceRest) >= 72000` (first possible at `72001`); kept `>= 72000` to preserve `tests/test_area08_mobs.goose:1170`.
- `hostile_b.goose:160-166`: `guardian_laser_damage` returns `(6.0, 2.0)` on Normal and `(9.0, 3.0)` on Hard. In Java 26.3 `Guardian$GuardianAttackGoal.tick()`, raw `indirectMagic` is `1.0f` (Easy/Normal) and `3.0f` (Hard), and `data/minecraft/damage_type/indirect_magic.json` uses `"scaling": "when_caused_by_living_non_player"` (giving `1.0` Easy, `1.0` Normal, `4.5` Hard vs. players). Left unchanged because `tests/test_area08_mobs.goose:1187` explicitly asserts `(6.0, 2.0)`.

### Non-owned hostile mob AI files (for sibling agents)
- **Slime split count (MB01 — `src/entity/mob/lifecycle.goose:586-594`):** Spawns a hardcoded `2` children (`for k in 2`) instead of Java 26.3 `AbstractCubeMob.getSplitCount()` (`2 + random.nextInt(3)` = `2..4`). Child size `m.size / 2` matches.
- **Zombie sunlight burn (`src/entity/mob/physics.goose:40-62`):** `burns_in_daylight` flags in `registry_defs.goose` match (Zombie/ZombieVillager/Drowned `true`, Husk `false`), wet/rain/helmet exemptions match; sets `fire_ticks = 60` (`3s`) rather than vanilla's `8s` (`160t`) burn refresh.
- **Zombie villager conversion (MB05 — `src/entity/villager/lifecycle.goose:84-89`):** `0%/50%/100%` matches `Zombie.killedEntity` bytecode.
- **Creeper live swell (MB09 — `src/entity/mob/brain.goose:287-339`):** Uses exact `< 9.0` / `<= 49.0` and `30t` fuse, but emits primed sound at pitch `1.0` (vanilla `Creeper.tick()` uses `0.5f`) and does not scale `def.explosion_power` for charged creepers or delegate to `tick_creeper_fuse`.
- **Spider leap & Cave Spider neutrality (MB09 — `src/entity/mob/brain_goals.goose:300-309`; `registry_defs.goose:123`):** Leap range `4.0..16.0` matches `LeapAtTargetGoal`, `vy = 0.42` vs. vanilla `0.4f`; `MOB_CAVE_SPIDER` omits `aggressive_at_night: true` (vanilla `CaveSpider extends Spider` inherits `SpiderTargetGoal`).
- **Enderman water damage & teleport (`src/entity/mob/physics.goose:111-224`):** Water/rain damage (`1.0` HP / `10t` + teleport) matches `LivingEntity.aiStep()` + invulnerability cadence; `teleport_enderman_random` caps at `32` attempts instead of `ENDERMAN_TELEPORT_ATTEMPTS` (`64`).
- **Witch self-potion caller (MB09 — `src/entity/mob/brain_goals.goose:279`):** `witch_choose_self_potion` signature kept unchanged; lacks `has_water_breathing` / `has_fire_res` flags and recent-fire-damage trigger.
- **Java 26.3 `Parched` skeleton variant:** Present in `server-26.3.jar` (`70t` Normal / `50t` Hard, matching `Bogged`), not yet in `MOB_*` (`types.goose`).

---

## 4. Verification Needs

Build/test commands were intentionally skipped per mission rules (`no goose build / goose run / server.jar`). In the integration verification phase:
1. Run `goose build` and the CI test suite, specifically `tests/test_area08_mobs.goose` (`test_mb3_hostile_overworld_a`, `test_mb4_hostile_overworld_b`, `test_wired_hostile_b_witch_and_enderman_parity`) and `tests/test_entity.goose`.
2. Add targeted unit assertions for the new edge cases:
   - `tick_underwater_conversion` cancels `is_converting` and resets counters when `in_water == false` mid-shake.
   - `tick_creeper_fuse` does not ignite at exact `dist_sq == 9.0` when `fuse == 0`, while continuing at `dist_sq == 49.0` when `fuse > 0`.
   - `slime_max_health(200) == 127 * 127` and `slime_attack_damage(MOB_SLIME, 200) == 127.0`.
   - `warden_can_sonic_boom` returns `false` at exact `dx = 15.0` or `dy = 20.0`.
   - `ravager_on_shield_block` returns `false` when `roar_ticks > 0` and leaves `roar_ticks == 0` when freshly stunned (roaring on tick 50 via `tick_ravager_stun`).
3. Coordinate with test ownership if updating `guardian_laser_damage(2)` (`2.0` -> `1.0`) and `phantom_can_spawn_for_player(72000)` (`>=` -> `>`).
