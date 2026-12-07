---
wp: VP-PL05
agent: PL05
role: Player Hunger, Vitals, Environmental Damage & I-Frame Parity Audit (Java 26.3)
date: 2026-12-06
status: done
owned_paths:
  - src/world/hunger.goose
  - src/entity/player/vitals.goose
  - src/entity/player/vitals_combat.goose
  - src/entity/player/vitals_damage.goose
  - src/entity/player/vitals_env.goose
  - src/entity/player/vitals_spawn.goose
  - docs/work/VP-PL05.md
---

# VP-PL05 — Player Hunger, Vitals, Environmental Damage & I-Frame Parity Audit (Java 26.3)

Static audit and targeted parity fixes across `src/world/hunger.goose` and `src/entity/player/vitals*.goose` against Vanilla Java `26.3` (`FoodData.tick`, `LivingEntity.hurtServer`, `LivingEntity.baseTick`, `LivingEntity.aiStep`, `Entity.checkBelowWorld`). Per mission rules, no `goose build`, `goose run`, or `server.jar` invocations were executed.

---

## 1. Audited Parity Summary

### A. Hunger, Saturation, Exhaustion, Regen & Starvation (`src/world/hunger.goose`, `src/entity/player/vitals.goose`)
- **Exhaustion threshold & clamp (`hunger.goose:28-33, 101-110`)**: Verified 1:1 — Java drains strictly `> 4.0` (Bedrock `>= 4.0`), clamped to `[0.0, 40.0]`, draining `1.0` saturation first then `1` food.
- **Exhaustion rates (`hunger.goose:36-55`, `vitals.goose:318-329`)**: Verified 1:1 — swimming `0.01/m`, sprinting `0.1/m`, jump `0.05` / sprint-jump `0.2`, attack `0.1`, block break `0.005`, Hunger effect `0.005 * (amp + 1)/t`, Saturation effect `+lvl` food & `+2*lvl` saturation/t, sprint gate `food > 6`.
- **Natural regeneration (`hunger.goose:118-134`)**: Verified 1:1 — fast regen at `food >= 20 && saturation > 0.0` every `10` ticks (`f = min(sat, 6.0)`, heal `f / 6.0`, `+f` exhaustion); slow regen at `food >= 18` every `80` ticks (`+1.0` HP, `+6.0` exhaustion in Java / `3.0` in Bedrock); gated by `natural_regeneration`.
- **Starvation cadence & difficulty floors (`hunger.goose:135-145`)**: Verified 1:1 — `80`-tick interval across difficulties with floors Easy `10.0` HP, Normal `1.0` HP, Hard `0.0` HP (lethal), and Peaceful `+1` food/10t + `+1.0` HP/20t (`hunger.goose:77-98`).

### B. Drowning, Fire, Lava, Cactus, Magma, Fall, Freezing & Void (`vitals_env.goose`, `vitals_damage.goose`, `vitals_combat.goose`)
- **Drowning / air supply (`vitals_env.goose:336-378`)**: Verified air range `MAX_AIR_SUPPLY = 300`, `-1/t` underwater down to `-20` -> reset to `0` & `2.0` HP `drown` (gated by `w.drowning_damage`), `+4/t` recovery out of water/bubble column/Water Breathing/Conduit Power/Breath of the Nautilus.
- **Fire (`vitals_env.goose:412-468`)**: Verified Java `-20..-1` contact timer, `160`-tick ignition at `0`, `1.0` HP `in_fire` (armor + Protection + Resistance + I-frames), `1.0` HP `on_fire` every `20` ticks (bypasses armor, respects Protection + Resistance + I-frames), immediate extinguish to `-20` in water or sky-exposed Overworld rain.
- **Fall damage (`vitals_combat.goose:560-578`)**: Verified `ceil(fall_distance - jump_boost - 3.0)`, Slow Falling immunity, Feather Falling `3 * level` EPF + Protection EPF (capped at `20`), water/fall-reset cushioning along fall segment.
- **Freezing (`vitals_damage.goose:431-512`)**: Verified `MAX_FROZEN_TICKS = 140` (`+1/t`), `1.0` HP `freeze` every `40` ticks (`FREEZE_DAMAGE_TICK = 40`), `-2/t` thaw outside powder snow, leather armor immunity, fire extinguish on contact.
- **Suffocation (`vitals_damage.goose:397-423`)**: Verified `1.0` HP `inWall` at eye height respecting I-frames, Protection, and Resistance.

---

## 2. Verified Discrepancies Fixed in Owned Paths

1. **P1 — Missing `last_hurt_set` on Poison, Wither, and Starvation I-frames (`src/entity/player/vitals.goose:301, 323, 378, 384`)**:
   - **Finding**: Poison (`vitals.goose:299-303`), Wither (`vitals.goose:320-325`), and Starvation (`vitals.goose:375-386`) set `p.invuln_ticks = combat::INVULN_TICKS` and `p.hurt_time = combat::HURT_TIME_TICKS` without recording pre-mitigation raw damage via `last_hurt_set(p.entity_id, ...)`. Because `apply_damage_with_epf_cause` (`vitals_combat.goose:204-208`) rejects I-frame overrides when `!has_prev`, any stronger hit arriving during the 10-tick window was silently dropped instead of dealing the Vanilla `incoming_raw - prev_raw` delta.
   - **Fix**: Recorded `last_hurt_set(p.entity_id, 1.0)` on Poison/Wither hits and `last_hurt_set(p.entity_id, (-hres.health_delta) as f64)` on surviving Starvation hits.

2. **P1 — Void damage repeat cadence off-by-one (`11` ticks vs Vanilla `10` ticks) (`src/entity/player/vitals_env.goose:143-155`)**:
   - **Finding**: `tick_player_environment_cached_chunk` used `if p.void_tick_cooldown <= 0 { ... p.void_tick_cooldown = 10; } else { p.void_tick_cooldown--; }`, causing void damage to fire on ticks `0, 11, 22` instead of `0, 10, 20`.
   - **Fix**: Switched to Lava's decrement-then-check pattern (`if p.void_tick_cooldown > 0 { p.void_tick_cooldown--; } if p.void_tick_cooldown <= 0 { ... p.void_tick_cooldown = 10; }`), achieving exact `10`-tick cadence while preserving `p.void_tick_cooldown == 10` on hit.

3. **P1 — Lava, Cactus, Magma (`hotFloor`) bypassed Armor & Protection EPF; Drowning bypassed Protection EPF (`src/entity/player/vitals_env.goose:536-545`)**:
   - **Finding**: The aggregated environmental damage tail only applied `combat::after_resistance(dmg, resistance_level(p))`, skipping armor and Protection for `lava`, `cactus`, and `hotFloor` (none of which are in `#minecraft:bypasses_armor` or `#minecraft:bypasses_enchantments`) and skipping Protection for `drown` (bypasses armor only).
   - **Fix**: Applied `combat::after_protection(combat::after_resistance(dmg, res_lvl), p.protection_epf)` for `drown` and `combat::resolve_damage_with_epf(dmg, false, pts, tough, p.protection_epf, res_lvl)` for `lava`/`cactus`/`hotFloor`. Unarmored/unenchanted behavior remains bit-identical.

4. **P1 — Cactus, Magma (`hotFloor`), and Bedrock `in_fire` omitted `p.hurt_time` and `last_hurt_set` (`src/entity/player/vitals_env.goose:477-482, 498-503, 527-532`)**:
   - **Finding**: All three set `p.invuln_ticks = 10` while leaving `p.hurt_time = 0` and `last_hurt` unset. Consequently, `apply_damage_with_epf_cause` treated the window as spawn invulnerability (`p.hurt_time <= 0`) and dropped all stronger incoming hits for 10 ticks.
   - **Fix**: Set `p.invuln_ticks = combat::INVULN_TICKS`, `p.hurt_time = combat::HURT_TIME_TICKS`, and `last_hurt_set(p.entity_id, 1.0)`.

5. **P2 — `apply_damage_with_epf_cause` ignored `combat::damage_type_flags(cause)` bypass flags (`src/entity/player/vitals_combat.goose:197-222`)**:
   - **Finding**: `bypasses_invulnerability` (`void`/`out_of_world`/`generic_kill`), `bypasses_armor`, `bypasses_resistance`, and `bypasses_enchantments` from `combat::damage_type_flags(cause)` were not consulted inside `apply_damage_with_epf_cause`, blocking Creative void/kill damage and applying Resistance/I-frames to bypassing damage types.
   - **Fix**: Wired `let flags = combat::damage_type_flags(cause);` to honor `bypasses_invulnerability`, `bypasses_armor`, `bypasses_resistance`, and `bypasses_enchantments`.

6. **P2 — Powder snow freeze scan missed upper body AABB (`src/entity/player/vitals_damage.goose:445-456`)**:
   - **Finding**: `tick_player_powder_snow_freeze` only sampled `floor(p.y)` and `floor(p.y + 0.9)`, missing powder snow overlapping the top of a standing (`1.8m`) or sneaking (`1.5m`) player hitbox.
   - **Fix**: Added `by2 = floor(p.y + body_h - 0.001) as i32` (matching `vitals_env.goose` fire AABB height).

---

## 3. Documented Cross-File / Test-Pinned Divergences (Not Modified)

The following verified Vanilla Java `26.3` gaps either live in unowned files or are explicitly pinned by existing unit tests and require coordinated follow-up:

1. **I-frame / `hurtTime` constant inversion (`src/gameplay/combat/types.goose:9-10`, unowned; pinned by `tests/test_area10_player.goose:96-97, 1288`)**:
   Vanilla Java `26.3` sets `invulnerableTime = 20` (immune while `> 10`, i.e., 10 ticks) and `hurtTime = 10`. LivingWorld-New defines `combat::INVULN_TICKS = 10` (10->0 immunity countdown) and `combat::HURT_TIME_TICKS = 20` (2x Vanilla hurt animation).
2. **Respawn invulnerability duration (`src/entity/player/vitals_spawn.goose:201`, pinned by `tests/test_area10_player.goose:1236`)**:
   `respawn()` sets `p.invuln_ticks = 20` (1s) vs Vanilla `ServerPlayer.spawnInvulnerableTime = 60` ticks (3s).
3. **Void damage Y threshold (`src/entity/player/types.goose:85-86`, unowned; `vitals_env.goose:84-89`, pinned by `tests/test_area10_player.goose:1109-1122`, `tests/test_entity.goose:602`, `tests/test_vanilla_parity.goose:3600-3602`)**:
   Vanilla `Entity.checkBelowWorld()` triggers below `minY - 64` (`-128.0` Overworld, `-64.0` Nether/End), whereas LivingWorld-New triggers below `minY` (`-64.0` Overworld, `0.0` Nether/End).
4. **Starvation vs. Resistance (`src/entity/player/vitals.goose:351`, pinned by `tests/test_area10_player.goose:1292-1305` and `tests/test_entity.goose:106-114`)**:
   `vitals.goose:351` applies `combat::after_resistance` to starvation, whereas Vanilla `#minecraft:bypasses_resistance` (and `combat/types.goose:91`) exempts `starve` from Resistance.
5. **Lava + Fire Resistance visual ignition (`src/entity/player/vitals_env.goose:398`, pinned by `tests/test_entity.goose:565`)**:
   Vanilla lava still sets `on_fire = true` / `fire_ticks = 300` under Fire Resistance while negating damage; `vitals_env.goose` suppresses ignition when `has_fire_res` is true.
6. **Unowned schema/gamerule gaps**:
   - `world::World` (`src/world/world/types.goose:58-59`) lacks `fire_damage` and `freeze_damage` gamerule fields.
   - `Player` (`src/entity/player/types.goose:255-260`) lacks `respiration_level`, `fire_protection_epf`, and `frost_walker_level`.
   - `is_fire_state` (`vitals_spawn.goose:447-453`) intentionally defers soul fire / campfire until dedicated oracle fixtures exist.

---

## 4. Verification Needs

When build/test execution is enabled in the QA lane:
1. Run `goose test tests/test_entity.goose tests/test_area10_player.goose tests/test_world.goose tests/test_vanilla_parity.goose` to confirm zero regressions and valid Goose compilation across `vitals*.goose`.
2. Add targeted unit tests covering:
   - I-frame override (`incoming_raw - 1.0`) arriving within 10 ticks of Poison, Wither, Starvation, Cactus, and Magma (`hotFloor`) hits.
   - Void damage firing on ticks `0, 10, 20` (not `0, 11, 22`).
   - Armor + Protection EPF mitigation on `lava`, `cactus`, `hotFloor`, and Protection EPF mitigation on `drown`.
   - Powder snow freeze detection when only the player's upper body (`p.y + 1.5..1.79`) intersects powder snow.
   - `apply_damage_with_epf_cause` honoring `bypasses_invulnerability` / `bypasses_resistance` for `void` / `generic_kill`.
