# VP-PL04: Weapons, Mace Smash, Sweep & Projectile Parity Audit

**Owned paths:** `src/gameplay/combat/weapons.goose`, `src/entity/combat_sim/projectiles.goose`, `src/entity/combat_sim/projectiles_spawn.goose`, `docs/work/VP-PL04.md`  
**Read-only references:** `src/gameplay/combat/types.goose`, `src/gameplay/combat/damage.goose`, `src/entity/combat_sim/types.goose`, `src/entity/combat_sim/explosions_core.goose`, `src/gameplay/item/properties.goose`, `src/gameplay/blocks.goose`, `src/entity/player/types.goose`, `src/native/data/lw_block_table_26_3.c`, `tests/{test_gameplay,test_entity,test_area07_it78_projectiles_misc,test_area07_it123_enchants_items,test_area10_player,test_vanilla_parity}.goose`  
**Target:** Vanilla Java 26.3 (`Item.Properties`, `Player.attack`/`POSES`, `MaceItem`, `BowItem`, `CrossbowItem`, `TridentItem`, `ThrownTrident`, `AbstractArrow`, `ThrowableProjectile`, `AbstractThrownPotion`, `ThrowablePotionItem`, `ThrownEnderpearl`, `AbstractWindCharge`, `Projectile.shootFromRotation`).

---

## 1. Audit Findings (`file:line`)

### 1.1 Weapon Attack Damage, Speed, Cooldown, Sweep & Mace Smash (`src/gameplay/combat/weapons.goose`)
- **Attack damage (`weapons.goose:102-137`, verified against `src/native/data/lw_block_table_26_3.c` `k_item_meta`) — PASS:**
  - Java 26.3 total melee damage (including `1.0` fist): Swords (`4/5/5/6/4/7/8` wood/stone/copper/iron/gold/diamond/netherite), Axes (`7/9/9/9/7/9/10`), Pickaxes (`2/3/3/4/2/5/6`), Shovels (`2.5/3.5/3.5/4.5/2.5/5.5/6.5`), Hoes (`1.0` all tiers), Spears (`1/2/2/3/1/4/5`), Trident (`9.0`), Mace (`6.0`). All verified exact against `k_item_meta` LUT and `tests/test_gameplay.goose:140-175`.
  - Bedrock weapon table (`weapons.goose:50-98`) matches existing tests (`tests/test_gameplay.goose:233-275`).
- **Attack speed & cooldown (`weapons.goose:166-259`) — PASS:**
  - Fist `4.0`, Swords `1.6`, Axes `0.8/0.8/0.8/0.9/1.0/1.0/1.0` (wood/stone/copper/iron/gold/diamond/netherite), Pickaxes `1.2`, Shovels `1.0`, Hoes `1.0/2.0/2.0/3.0/1.0/4.0/4.0`, Spears `20/13, 4/3, 20/17, 20/19, 20/19, 20/21, 20/23`, Trident `1.1`, Mace `0.6`. Matches `item::weapon_attack_speed` (`src/gameplay/item/properties.goose:121-154`) and Vanilla Java 26.3.
  - Cooldown period `20.0 / speed`, strength `clamp((t + 0.5) / T, 0.0, 1.0)`, multiplier `0.2 + s*s * 0.8` match Vanilla `Player.getAttackStrengthScale(0.5F)` and `Player.attack`.
- **Shield disable (`weapons.goose:146-152`) — PASS:** `disables_shield` returns `true` strictly for `Axe`, matching Vanilla 5.0s (`SHIELD_DISABLE_TICKS = 100`) axe disable.
- **Sweep attack (`weapons.goose:262-270, 304-319`) — PASS (with signature note):**
  - `is_sweep_attack` checks sword held, `cooldown_strength > 0.9`, `on_ground`, `!is_crit`, `!sprinting`, and `!g_bedrock_mechanics`.
  - *Unowned/test-locked note:* Signature omits Vanilla's `walkDist - walkDistO < getSpeed()` horizontal movement-speed gate (locked by `tests/test_gameplay.goose:84-89`, `tests/test_area10_player.goose:67-71`), and `build_swing` omits `on_ground` (`tests/test_gameplay.goose:191-196`).
- **Mace smash (`weapons.goose:272-300`) — PASS (formula), UNWIRED (unowned callers):**
  - `can_mace_smash` (`is_mace_item && !is_fall_flying && fall_distance > 1.5`) and `mace_smash_bonus_damage` (`4*d` for `d<=3`, `12 + 2*(d-3)` for `3<d<=8`, `22 + (d-8)` for `d>8`, plus `0.5 * density_level * d`) match Vanilla `MaceItem.canSmashAttack` and `MaceItem.getAttackDamageBonus`.
  - *Unowned wiring gap:* Neither `can_mace_smash` nor `mace_smash_bonus_damage` is called yet from `src/protocol/java/play_actions_combat.goose` or `src/protocol/bedrock/play_combat_melee.goose`.

### 1.2 Bow, Crossbow, Trident, Wind Charge, Ender Pearl & Potion Projectiles (`projectiles.goose`, `projectiles_spawn.goose`)
- **Bow & Arrow (`projectiles.goose:655-720`, `projectiles_spawn.goose:33-95`) — PASS (helpers) + test-locked flat-damage note:**
  - Bow power curve `(f*f + f*2)/3` capped at `1.0`, `BOW_MIN_POWER = 0.1`, `BOW_MAX_SPEED = 3.0`, `ARROW_BASE_DAMAGE = 2.0`, Power enchant `2.0 + 0.5*lvl + 0.5`, `arrow_base_int_damage = ceil(speed * base_damage)`, crit roll `nextInt(dmg/2 + 2)` (`[0, dmg/2 + 1]`), gravity `0.05`, air drag `0.99`, water drag `0.6`, and Vanilla drag-before-gravity tick order all match Java 26.3.
  - *Test-locked design:* `tick_projectiles_internal` (`projectiles.goose:412-415, 558-561`) applies `pr.damage + pr.crit_bonus` directly rather than multiplying `pr.damage * speed` at impact, required by `tests/test_entity.goose:1391-1416` (`vx=1.5, damage=5.0 -> 5.0 HP`; `vx=2.0, damage=4.0 -> 4.0 HP`). Callers must pre-compute velocity-scaled damage via `arrow_impact_damage` / `arrow_impact_damage_rng`.
- **Crossbow (`types.goose:55`, `projectiles.goose:231-244, 429-431`) — PASS (core) + unowned gaps:**
  - `CROSSBOW_ARROW_SPEED = 3.15`, Piercing shield bypass (`pr.pierce_level == 0` guard on `blockable`), and `pierce_level + 1` unique entity penetration (`pr.pierced_count <= max_pierce`) match Vanilla Java 26.3.
  - *Not yet modeled:* Multishot `±10°` spread, firework rocket crossbow speed (`1.6`), Quick Charge reload ticks (`25 - 5*lvl`).
- **Trident (`types.goose:56, 58`, `projectiles_spawn.goose:37, 61, 75, 89`) — PASS (physics & base damage):**
  - Player throw speed `2.5`, Drowned speed `1.6`, base thrown damage `8.0`, gravity `0.05`, air drag `0.99`, water drag `0.99` (`ThrownTrident.getWaterInertia()`), and shield-blockability all match Java 26.3. Impaling (`+2.5 * level` vs aquatic/wet mobs) and Loyalty return are not yet wired.
- **Thrown Splash / Lingering Potion (`projectiles_spawn.goose:101-102, 353-403`, `projectiles.goose:93-228`) — FIXED (pitch offset) + unowned notes:**
  - Gravity `0.05`, air drag `0.99`, water drag `0.8`, player speed `0.5`, Witch speed `0.75` match Java 26.3.
  - **Fixed (`projectiles_spawn.goose:102, 372-380`):** `spawn_thrown_potion_dim` previously ignored Vanilla's `-20.0°` pitch offset (`ThrowablePotionItem.use()` -> `Projectile.shootFromRotation(..., -20.0F, 0.5F, 1.0F)`), throwing horizontal potions flat (`vy = 0.0`) instead of lobbing them upward with a normalized direction vector scaled by `0.5`.
  - *Unowned/scope notes:* No persistent `AreaEffectCloud` entity exists yet for lingering potions (`apply_splash_potion_by_id_dim` applies an immediate `0.5x` instant / `0.25x` duration splash); player-thrown potions (`damage = 0.0`) hitting mobs do not yet apply `potion_id` instant damage/effects to `mob::Store` because mobs lack a potion-effect hook.
- **Ender Pearl & Wind Charge (`projectiles.goose:730-735`, `types.goose:22-28` unowned) — PARTIAL / MISSING `PROJ_*` KINDS:**
  - `ENDER_PEARL_TELEPORT_DAMAGE = 5.0` and `ender_pearl_spawns_endermite` (5% roll: `r.rand_int(100) < 5`) match Vanilla Java 26.3.
  - Because `entity/combat_sim/types.goose` (unowned) defines `PROJ_KIND_COUNT = 7` (arrow, spectral_arrow, snowball, egg, trident, fireball, splash_potion), neither `PROJ_ENDER_PEARL` (speed `1.5`, gravity `0.03`, air drag `0.99`, water drag `0.8`) nor `PROJ_WIND_CHARGE` (player speed `1.5` / Breeze `0.7`, gravity `0.0`, air/water inertia `1.0`, direct hit `1.0`, wind burst knockback) is currently simulated in `ProjectileStore`.
- **Hitbox Collision, Water Drag & I-Frame Guard (`projectiles.goose:58-63, 111, 182, 406-412, 446-453, 628-634`) — FIXED (3 bugs):**
  1. **Player pose hitbox (`projectiles.goose:406-412, 111, 182`, pre-edit):** Only checked `p.sneaking` (`1.5`) vs standing (`1.8`), ignoring Vanilla `Player.POSES` swimming/crawling/elytra (`0.6` height, `0.6` width) and sleeping (`0.2` height, `0.2` width -> `0.4` inflated half-width).
  2. **Water drag detection (`projectiles.goose:628-634`, pre-edit):** Checked `== blocks::WATER` (still water level 0 only), missing flowing water and all waterlogged/water-bearing blocks (kelp, seagrass, bubble column, waterlogged slabs/stairs/fences).
  3. **Negative `projectile_protection_epf` & i-frame hurt replay (`projectiles.goose:446-453`, pre-edit):** Passed raw `p.projectile_protection_epf` without clamping `< 0` to `0`, and set `p.pending_hurt = true` unconditionally even during i-frame delta overrides (`p.invuln_ticks > 0 && p.hurt_time > 0`), contradicting Vanilla `LivingEntity.hurtServer` (`flag1 = false` on override).
  - *Scope notes:* Swept collision uses 4 substeps (`PROJ_SUBSTEPS = 4`) against `blocks::is_solid(blk)` (fast `3.15` crossbow arrows step `0.7875` blocks/substep, which can clip diagonal corners vs full DDA); shield blocking uses `p.sneaking` without a 180° front-arc yaw check (locked by `tests/test_entity.goose:1379-1384`); `PROJ_MAX_AGE = 200` (10s, unowned `types.goose:31`) is shorter than Vanilla's 1200-tick stuck-arrow despawn.

---

## 2. Fixes Made (Owned Paths Only)

1. **`src/entity/combat_sim/projectiles_spawn.goose`** (`499` lines)
   - `102, 372-380`: Added `THROWN_POTION_PITCH_OFFSET = -20.0` and updated `spawn_thrown_potion_dim` to compute the Vanilla `Projectile.shootFromRotation(..., -20.0F, 0.5F, ...)` direction vector (`dy = -sin((pitch - 20°) * DEG_TO_RAD)`) normalized and scaled by `THROWN_POTION_PLAYER_SPEED = 0.5`, with a finite non-zero length guard.

2. **`src/entity/combat_sim/projectiles.goose`** (`738` lines)
   - `58-63`: Added `player_pose_height(p)` reusing existing `PLAYER_SLEEP_HEIGHT`, `PLAYER_SWIM_HEIGHT`, `PLAYER_SNEAK_HEIGHT`, and `PLAYER_HEIGHT` from `namespace combat_sim`.
   - `111, 182, 406-412`: Wired full Vanilla `Player.POSES` hitbox height/width (`sleeping`, `swimming || elytra_flying`, `sneaking`, standing) into `tick_projectiles_internal`, `apply_splash_potion_dim`, and `apply_splash_potion_by_id_dim`.
   - `446-453`: Clamped negative `p.projectile_protection_epf` to `0` before calling `player::apply_damage_with_epf_cause` and gated `p.pending_hurt = true` on `!was_in_iframe` (`!(p.invuln_ticks > 0 && p.hurt_time > 0)`).
   - `628-634`: Replaced `== blocks::WATER` with `blocks::is_water(wblk) || blocks::is_waterlogged(wblk)` so flowing water and waterlogged blocks apply underwater projectile drag.

3. **`src/gameplay/combat/weapons.goose`** (`319` lines)
   - No code edits required; all Java 26.3 weapon damages, attack speeds, cooldown curves, shield-disable predicate, sweep predicate, and mace smash formulas verified exact against Vanilla Java 26.3 and `lw_block_table_26_3.c`.

---

## 3. Verification Needs

Per task rules (`goose build` / `goose run` / `server.jar` not executed by this agent), the build/test runner should verify:
1. **Compile & existing test suites:** `test_gameplay`, `test_entity`, `test_area07_it78_projectiles_misc`, `test_area07_it123_enchants_items`, `test_area10_player`, and `test_vanilla_parity`.
2. **New targeted regression checks recommended for QA:**
   - `spawn_thrown_potion_dim` at `yaw=0, pitch=0` yields `vy > 0` (`~0.16181`) and `sqrt(vx^2 + vy^2 + vz^2) == 0.5`.
   - Swimming/elytra (`0.6` tall) and sleeping (`0.2×0.2`) players are not hit by arrows passing through their former standing head height (`y + 1.5`).
   - Flowing water and waterlogged blocks apply `water_drag_for_kind` (`0.6` arrow, `0.99` trident, `0.8` throwables).
   - Projectile i-frame delta override does not re-trigger `p.pending_hurt = true`, and negative `projectile_protection_epf` is clamped to `0`.
3. **Cross-WP follow-up (unowned files):**
   - Wire `combat::can_mace_smash` / `combat::mace_smash_bonus_damage` in `src/protocol/java/play_actions_combat.goose` and `src/protocol/bedrock/play_combat_melee.goose`.
   - Add `PROJ_ENDER_PEARL` and `PROJ_WIND_CHARGE` kinds in `src/entity/combat_sim/types.goose` and wire teleport/wind-burst handlers.
