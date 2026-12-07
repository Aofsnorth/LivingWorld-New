# VP-PL03: Combat Damage Pipeline, I-Frames & Explosion Parity Audit

**Owned paths:** `src/gameplay/combat/damage.goose`, `src/entity/combat_sim/explosions.goose`, `src/entity/combat_sim/explosions_core.goose`, `docs/work/VP-PL03.md`  
**Read-only references:** `src/gameplay/combat/types.goose`, `src/entity/combat_sim/types.goose`, `src/entity/combat_sim/projectiles.goose`, `src/entity/player/{types,inventory,vitals,vitals_combat,vitals_damage,vitals_env,vitals_spawn}.goose`, `src/entity/mob/{types,registry,lifecycle,brain,physics_motion}.goose`, `src/gameplay/{blocks.goose,enchant/formulas.goose}`, `src/world/world/types.goose`, `src/native/data/lw_block_table_26_3.c`, `src/protocol/{java/play_world_interact,bedrock/play_blocks_interact}.goose`, `tests/{test_area09_combat,test_area10_player,test_entity,test_gameplay,test_vanilla_parity}.goose`  
**Target:** Vanilla Java 26.3 (`CombatRules`, `LivingEntity.hurtServer`/`getDamageAfterMagicAbsorb`/`knockback`, `Player.attack`/`hurtServer`/`POSES`, `ServerExplosion`, `ExplosionDamageCalculator`, `BlockGetter.traverseBlocks`, `PrimedTnt`).

---

## 1. Audit Findings (`file:line`)

### 1.1 Armor, Toughness, Protection EPF, Resistance & Damage Pipeline (`src/gameplay/combat/damage.goose`)
- **Armor + Toughness (`damage.goose:15-25`) — PASS:** Matches `CombatRules.getDamageAfterAbsorb`:
  `damage * (1.0 - min(20.0, max(def / 5.0, def - 4.0 * damage / (tough + 8.0))) / 25.0)` (algebraically equal to `damage / (2.0 + tough / 4.0)`), with negative/non-finite guards and `80%` max reduction (`20 / 25`). Verified against `test_area09_combat.goose:27-49`.
  - *Note:* Mace **Breach** (`enchant::breach_armor_reduction`, `src/gameplay/enchant/formulas.goose:57`, Java 1.21+/26.3 subtractive `-0.15 * level` on armor effectiveness `g / 25.0`) is not wired into `after_armor` or melee callers (unowned wiring).
- **Protection EPF cap (`damage.goose:28-33`) — PASS:** Caps EPF at `PROTECTION_EPF_CAP = 20` (`80%` max reduction via `1.0 - capped / 25.0`), matching `CombatRules.getDamageAfterMagicAbsorb`.
- **Resistance (`damage.goose:36-42`, pre-edit) — FIXED (minor IEEE-754 drift + explicit cap):** `1.0 - 0.2 * level` produced `0.3999999999999999` at level 3 and `0.19999999999999996` at level 4 (1 ULP below Vanilla's integer-numerator `(25 - (amp + 1) * 5) / 25` = `0.4` / `0.2`). Level `>= 5` correctly yields `0.0` (immunity).
- **Pipeline order (`damage.goose:118-132`) — PASS:** `resolve_damage_with_epf` applies `critical (1.5x) -> after_armor -> after_resistance -> after_protection (cap 20)`, matching Vanilla `Player.attack` + `LivingEntity.actuallyHurt`.
- **`pvp_knockback` (`damage.goose:226`, pre-edit) — FIXED (overflow guard) + unowned test-locked discrepancy:**
  - Pre-edit `extra` was summed as `i32` (`(if sprinting { 1 } else { 0 }) + knockback_level`), risking signed overflow if `knockback_level == INT32_MAX` while sprinting.
  - **Test-locked parity gap (not altered):** Vanilla `Player.attack` invokes `LivingEntity.knockback` a *second* time for sprint + Knockback bonus (`0.4 / 2 + 0.5 = 0.7` total Z on stationary grounded target) and uses `(attacker - victim)` position delta for the base `0.4` hit. `pvp_knockback` adds `0.5` directly (`0.4 + 0.5 = 0.9`) and uses `attacker_yaw_deg` for both; `tests/test_area10_player.goose:1005` asserts `kb_sprint.z > kb_ground.z + 0.45` (`> 0.85`).
- **Other test-locked legacy helpers (retained intact):**
  - `sweep_damage` / `sweep_damage_enchanted(base, 0)` (`damage.goose:55-66`) return `base * 0.5` (`test_gameplay.goose:186-187`); `vanilla_sweep_damage` (`damage.goose:69-74`) matches Vanilla 1.9–26.3 (`1.0` at level 0, `1 + base * lvl / (lvl + 1)` at `lvl >= 1`).
  - `fall_damage` (`damage.goose:94-101`) uses `FALL_SAFE_BLOCKS = 3.35` (`test_vanilla_parity.goose:4879`, called by `mob/physics_motion.goose:244`); `vanilla_fall_damage` (`damage.goose:104-110`) matches Vanilla `ceil(dist - 3.0)` + Feather Falling `min(20, 3 * lvl)`.
  - `swing_final_damage` (`damage.goose:77-90`) skips armor when `!is_player` and omits Protection EPF (`test_area09_combat.goose:100-101`, `test_gameplay.goose:193-194`).
  - `is_critical_hit` (`damage.goose:50-52`) is a 4-arg pure predicate; full climbable/blindness/riding checks live in unowned `player::can_crit_at_ns` (`vitals_combat.goose:468`).

### 1.2 Invulnerability Frames & Higher-Damage Override (Read-Only Unowned Paths + Owned Hooks)
- **Inverted constant names (`src/gameplay/combat/types.goose:9-11`, unowned):** `INVULN_TICKS = 10` (active rejection/override ticks) functionally matches Vanilla's `invulnerableTime > 10` (10 ticks of immunity out of `invulnerableDuration = 20`), whereas `HURT_TIME_TICKS = 20` is swapped vs Vanilla's `hurtTime = 10` / `invulnerableTime = 20`. Both constants are asserted by `tests/test_area10_player.goose:96-97,259-260,264-265`.
- **Player higher-damage override (`src/entity/player/vitals_combat.goose:189-245`, unowned — owner PL05):**
  - Correctly rejects `incoming_raw <= prev_raw` during `p.invuln_ticks > 0 && p.hurt_time > 0`, blocks all hits on spawn invuln (`hurt_time <= 0`), computes delta `incoming_raw - prev_raw`, and avoids resetting `invuln_ticks`/`hurt_time` on override.
  - **Gaps for PL05 follow-up:**
    1. `apply_damage_with_epf_cause` does not consult `combat::damage_type_flags(cause)` for `bypasses_invulnerability`, `bypasses_resistance`, or `bypasses_enchantments` (e.g. `void`/`out_of_world`/`generic_kill` would be gated by i-frames if routed through it).
    2. `src/entity/player/vitals.goose:366` applies `combat::after_resistance` to starvation damage, contradicting Vanilla `#minecraft:bypasses_resistance` (and `combat::damage_type_flags("starve")`).
    3. `vitals.goose:301,322,376` set `p.invuln_ticks = 10; p.hurt_time = 20` without calling `last_hurt_set`, leaving a potentially larger stale `g_last_hurt_dmg` entry that could suppress a valid higher-damage override.
    4. When `bypass_armor == true`, `apply_damage_with_epf_cause` (`vitals_combat.goose:216-220`) ignores `p.protection_epf` unless the caller passes it in `extra_epf` (e.g. `projectiles.goose:75,130` pass `0` for `magic` splash potions).
    5. Explosion shield blocking (`bypasses_shield == false` in `combat/types.goose:137`) is not handled inside `apply_damage_with_epf_cause` / explosion player hit path.
- **Owned explosion i-frame bugs (`explosions_core.goose:407,499`, pre-edit) — FIXED:**
  - Player i-frame delta override unconditionally set `p.pending_hurt = true`, replaying hurt animation/sound despite Vanilla `LivingEntity.hurtServer` setting `flag1 = false` on override.
  - Mob i-frame delta override recorded full `raw_dmg` in `MobExplosionHit.damage` instead of the applied delta `raw_dmg - prev_last_hurt`.
- **Mob higher-damage override (`src/entity/mob/lifecycle.goose:489-551`, unowned) — PASS:** Uses `invuln_ticks = 10`, `hurt_ticks = 10`, delta `dmg - m.last_hurt_dmg`, preserves `prev_hurt_ticks` and skips duplicate melee knockback on override; clears `m.last_hurt_dmg = 0.0` when `invuln_ticks` reaches `0` (`mob/brain.goose:65,144`).

### 1.3 Explosion Raycast, Exposure, Blast Resistance, Knockback & TNT (`explosions_core.goose`, `explosions.goose`)
- **Explosion damage formula (`explosions_core.goose:50-65`) — PASS:** `radius = power * 2.0`, `impact = (1.0 - dist / radius) * exposure`, `floor((impact^2 + impact) * 0.5 * 7.0 * radius + 1.0)` matches Vanilla `ExplosionDamageCalculator.getEntityDamageAmount` (`57.0` for TNT at `dist=0, exp=1`; `22.0` at `exp=0.5`).
  - *Test-locked edge case:* Returns `0.0` at `distance >= radius` and `exposure <= 0.0` (required by `tests/test_entity.goose:1174,1423,1447`), whereas Vanilla checks `d <= 1.0 && l != 0.0`.
- **Difficulty scaling unwired (`explosions_core.goose:73,371,389`, pre-edit) — FIXED:** `scale_explosion_damage_for_difficulty` existed and matched Vanilla (`Peaceful=0`, `Easy=min(dmg*0.5+1, dmg)`, `Normal=dmg`, `Hard=dmg*1.5`), but `explode_internal_dim` passed unscaled `raw_dmg` to `player::apply_damage_with_epf_cause`, ignoring `w.difficulty` (`damage_type/explosion.json` has `"scaling": "always"`). `w.difficulty` defaults to `2` (Normal), so all Normal-mode tests are unaffected.
- **Waterlogged / water-bearing blast resistance (`explosions_core.goose:327-335`, pre-edit) — FIXED:** Phase 1 used only `bpr.resistance` instead of Vanilla `max(block.getExplosionResistance(), fluid.getExplosionResistance())` (`100.0` for Water/Lava). Verified against `src/native/data/lw_block_table_26_3.c`: **13,336 / 13,357** waterlogged/water-bearing block states (including chests, stairs, slabs, fences, trapdoors, bubble columns `18651`/`18652` with `res=1.0`, kelp, seagrass) had `resistance < 100.0` and could be destroyed/penetrated by TNT.
  - Note: Phase 1 block ray grid (`16×16×16` surface = `1,352` rays), step `0.3`, intensity `power * (0.7 + rand * 0.6)`, attenuation `(resist + 0.3) * 0.3` + `0.225`/step, `FLAG_AIR_LIKE` (strictly 3 states: `air`, `void_air`, `cave_air`), and 3-phase ordering (ray-collect -> hurt/exposure on immutable world -> break blocks) all match Vanilla `ServerExplosion`.
- **Exposure raycast corner tunneling (`explosions_core.goose:98-140`, pre-edit) — FIXED:** Coarse fixed-step sampling (`ceil(dist * 4.0) + 1`, `<= 0.25` block step) tunneled through diagonal 1-block solid corners in **251 / 5,000 (5.02%)** randomized 3D ray trials. Replaced with exact 3D Amanatides-Woo voxel DDA (`0 / 5,000` mismatch against 4,000-step dense oracle), preserving the `(ox, oy, oz)` origin skip so `fireball_explode_dim` (`projectiles.goose:381`, `test_entity.goose:1185-1192`) does not self-occlude inside the struck block, and open positive-axis integer endpoints so flush floor/wall contacts do not self-occlude.
- **Exposure loop bound (`explosions_core.goose:184-188`, pre-edit) — FIXED:** `while rx <= 1.0001` added a spurious 10th sample on `4.0`-wide entities (e.g. Ghast: `9 * (1/9) = 1.0000000000000002`), differing from Vanilla `for (double k = 0.0; k <= 1.0; k += d)`. Note `off_x`/`off_z` world-space addition matches Vanilla `Explosion.getSeenPercent` verbatim.
- **Player pose hitbox & eye height (`explosions_core.goose:366,372`, pre-edit) — FIXED:** Only handled standing (`1.8` / `1.62`) and sneaking (`1.5` / `1.27`), omitting swimming/crawling/elytra (`0.6` / `0.4`) and sleeping (`0.2×0.2` / `0.2`).
- **Negative `blast_protection_epf` guard (`explosions_core.goose:382`, pre-edit) — FIXED:** Clamped negative `p.blast_protection_epf` to `0` before passing as `extra_epf` so it cannot subtract from `p.protection_epf`.
- **Blast Protection knockback (`explosions_core.goose:87-94`) — PASS:** `1.0 - 0.15 * (bp_epf / 2)` clamped to `[0.0, 1.0]` (0.0 at total level `>= 7`) matches Java 1.21+/26.3 summed `minecraft:explosion_knockback_resistance` attribute (and correctly does *not* apply Netherite melee `knockback_resistance`).
- **Mob explosion eye height (`explosions_core.goose:470`, pre-edit) — FIXED:** Hardcoded `mh * 0.85` replaced with existing `mob::mob_eye_height(m, def)` (exact species eye heights, Slime/MagmaCube `0.325 * size`, baby `0.5x`).
- **Primed TNT physics & detonation (`explosions.goose:146-147,204-217,255-410`) — FIXED (minor ceiling `on_ground` bug + stale comments):**
  - Default fuse `80`, chain fuse `10..29` (`nextInt(20) + 10`), pop vel `(-sin*0.02, 0.2, -cos*0.02)`, AABB `0.98×0.98`, gravity `0.04`, drag `0.98`, ground friction `0.7` / `vy * -0.5`, detonation Y `y + 0.98 * 0.0625`, and feet-Y TNT cannon knockback all match Vanilla `PrimedTnt`.
  - Fixed ceiling collision (`t.vy >= 0.0`) leaving stale `t.on_ground = true` (`explosions.goose:356-358`), and updated stale `10..30` comments to `10..29`.
- **Unowned explosion caller notes (not altered):**
  - `src/protocol/java/play_world_interact.goose:523` and `src/protocol/bedrock/play_blocks_interact.goose:552` (bed / respawn anchor explosions) call `explode_detailed_dim` without first calling `apply_explosion_tnt_knockback_dim`.
  - `combat_dim_max_y` (`explosions_core.goose:32-35`) caps Nether at `127`, matching repo-wide convention (vs Vanilla Java `255` Nether roof build height).
  - At exact zero eye-to-center distance (`dlen <= 0.0001`), LivingWorld applies an upward `(0, 1, 0)` fallback instead of Vanilla's `if (l != 0.0)` skip.

---

## 2. Fixes Made (Owned Paths Only)

1. **`src/gameplay/combat/damage.goose`** (`239` lines)
   - `36-45`: `after_resistance` now guards `level >= 5 -> 0.0` explicitly and evaluates `(25.0 - level * 5.0) / 25.0` using existing `RESISTANCE_REDUCTION_PER_LEVEL` and `PROTECTION_EPF_DIVISOR` (eliminating 1-ULP IEEE-754 drift at levels 3 and 4).
   - `228-237`: `pvp_knockback` computes `extra` in `f64` instead of `i32` (preventing signed overflow on `INT32_MAX` + sprint) and checks `is_finite(push)`.

2. **`src/entity/combat_sim/explosions_core.goose`** (`749` lines)
   - `27-34`: Added `FLUID_BLAST_RESISTANCE = 100.0`, `DDA_NO_STEP = 2.0`, and Vanilla player pose hitbox/eye constants (`PLAYER_HALF_W_STAND/SLEEP`, `PLAYER_SWIM_HEIGHT/EYE_Y`, `PLAYER_SLEEP_HEIGHT/EYE_Y`).
   - `105-205`: Replaced coarse `0.25`-block sampling in `ray_unobstructed_dim` with exact 3D Amanatides-Woo voxel DDA with monotonic `[bx, ex]` bounds, open positive-axis integer endpoints, `(ox, oy, oz)` origin skip, and finite sentinel (`DDA_NO_STEP = 2.0`).
   - `254-258`: Tightened `calc_aabb_exposure_dim` loop bounds from `<= 1.0001` to `<= 1.0` to match Vanilla `Explosion.getSeenPercent`.
   - `398-408`: Applied `max(block.resistance, 100.0)` for `blocks::is_water(bid) || blocks::is_lava(bid) || blocks::is_waterlogged(bid)` in Phase 1.
   - `443-468`: Added full Vanilla `Player.POSES` hitbox & eye height (`sleeping`, `swimming || elytra_flying`, `sneaking`, standing) and wired `scale_explosion_damage_for_difficulty(raw_dmg, w.difficulty)` for players in Phase 2.
   - `477-508`: Clamped negative `p.blast_protection_epf` to `0` and gated `p.pending_hurt = true` on `!was_in_iframe` so i-frame delta overrides do not replay hurt animation/sound.
   - `567-611`: Used `mob::mob_eye_height(m, def)` for mob knockback direction and reported actual applied delta (`raw_dmg - prev_last_hurt`) in `MobExplosionHit.damage` during mob i-frame overrides.

3. **`src/entity/combat_sim/explosions.goose`** (`448` lines)
   - `198,213,314`: Corrected chain-ignition fuse doc comments from `10..30` to `10..29` ticks (`nextInt(20) + 10`).
   - `357-359`: Cleared `t.on_ground = false` when rising TNT collides with a ceiling (`t.vy >= 0.0`).

---

## 3. Verification Needs (Goose Build/Run Deferred per Mission Rules)

Per mission rules, `goose build`, `goose run`, and `server.jar` were **not** invoked. Offline static validation performed via Node:
- Verified delimiter balance (`{`, `(`, `[`, `"`) across all 3 edited `.goose` files (`0` mismatches).
- Verified `ray_unobstructed_dim` DDA logic across edge cases (floor grazing, exact integer walls, fireball inside struck stone block, negative coordinates, diagonal corners) and 5,000 randomized sparse-grid rays against a 4,000-step dense oracle (`0` false positives, `0` false negatives vs `251` tunnels in prior implementation).
- Verified `after_resistance` exact IEEE-754 factors (`0.8`, `0.6`, `0.4`, `0.2`) and `k_bname_resistance_x10` / `k_bstate_flags` counts in `lw_block_table_26_3.c`.

**Recommended coordinator verification commands:**
1. Run existing suites: `test_area09_combat`, `test_area10_player`, `test_entity`, `test_gameplay`, `test_vanilla_parity`, `test_vitals_combat`.
2. Add targeted regression tests (outside PL03 owned paths):
   - Explosion damage under `w.difficulty = 0` (0 dmg, KB retained), `1` (`min(d/2+1, d)`), `2` (`d`), `3` (`1.5*d`).
   - Waterlogged stairs/slab/chest + `bubble_column` surviving adjacent `power = 4.0` TNT and shielding blocks behind them.
   - Diagonal 1-block solid corner blocking `ray_unobstructed_dim`.
   - Swimming/elytra (`0.6` height) player shielded behind a 1-block wall from `y+0.5` explosion.
   - Player i-frame explosion override dealing delta without setting `pending_hurt = true`; mob i-frame explosion override reporting delta in `MobExplosionHit.damage`.
3. Coordinate unowned follow-ups with **PL05** (`vitals_combat.goose` damage-type bypass flags, `vitals.goose:366` starvation bypassing Resistance, `last_hurt_set` on periodic tick damage, explosion shield blocking).
