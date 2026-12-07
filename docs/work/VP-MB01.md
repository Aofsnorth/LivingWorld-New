# VP-MB01: Mob Lifecycle, Despawn & Vanilla 26.3 Entity Registry Parity Audit

- **Owner:** Agent MB01 (`sub_9`)
- **Target:** Vanilla Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66` (Protocol `2225`)
- **Owned Paths:** `src/entity/mob/lifecycle.goose`, `src/entity/mob/vanilla_registry.goose`, `docs/work/VP-MB01.md`
- **Oracle Sources (Static Inspection Only — `server.jar` NOT Executed):**
  - `.cache/mc-26.3/generated/reports/registries.json` (`minecraft:entity_type`, 161 entries)
  - `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`javap -p -c` on `EntityTypes`, `DefaultAttributes`, and entity `createAttributes()`)

---

## 1. 5-Tier Parity Rubric (T0–T4)

| Subsystem / Area | File(s) | Tier | Status & Rationale |
|---|---|---|---|
| 161-entry `minecraft:entity_type` protocol IDs & name resolution | `vanilla_registry.goose:10-420` | **T3** | 161/161 exact match against `registries.json` (`0..160`), 0 missing/mismatched IDs or short names. Pending Prime Orchestrator `goose build`/test run for T4. |
| Peaceful difficulty allow/despawn set (`.notInPeaceful()`) | `vanilla_registry.goose:426-475`, `lifecycle.goose:182-218` | **T3** | Exact 38/38 match with `EntityTypes.<clinit>` `.notInPeaceful()`. Piglin (`102`) and Shulker (`115`) properly allowed in Peaceful. |
| Living entity classification & hitboxes (width, height, eye_height) | `vanilla_registry.goose:477-550,701-815` | **T3** | 93/93 living entities mapped 1:1 in `is_vanilla_entity_living` and `vanilla_entity_dimensions` (including 26.3 additions: `camel_husk`, `copper_golem`, `happy_ghast`, `mannequin`, `nautilus`, `parched`, `sulfur_cube`, `zombie_nautilus`). |
| Default `MAX_HEALTH` & `MOVEMENT_SPEED` attributes | `vanilla_registry.goose:552-715` | **T3** | Verified against `DefaultAttributes` / `createAttributes()`; added 15 missing explicit `vanilla_entity_move_speed` entries for 30-species mobs & `player` so they no longer fall through to `0.25`. |
| Mob spawning, slot recycling & Slime/MagmaCube sizing | `lifecycle.goose:46-180` | **T3** | Strictly increasing IDs from `10000`, settled-slot reuse (`dead_ticks >= 2`), Slime/MagmaCube `hp = size * size`, non-summonable `player`/`fishing_bobber` rejected. |
| Feeding, breeding, baby speedup & Horse/Wolf/Bee feeding | `lifecycle.goose:256-369` | **T3** | Chicken 6-seed parity (`torchflower_seeds`, `pitcher_pod`), `AgeableMob` whole-second 10% speedup (`baby_feed_speedup_ticks`), `horse_food_stats` (`carrot`, `hay_block` 0 temper, fixed `age_up_ticks`), `copper`/`netherite` horse armor, plus Bee (29 flowers) & tamed Wolf (18 foods, heal-before-breed) wired in `is_breed_food`/`feed_mob`. |
| Damage I-frames, knockback, pack anger, Slime split & XP drops | `lifecycle.goose:371-620` | **T2** | Vanilla I-frame stronger-hit delta override, own-tamed-wolf / baby / stung-bee self-anger guards, Slime/MagmaCube `xp = size`, baby zombie `2.5x` XP (`12`), generic `vanilla_entity_xp_drop`. Slime split keeps deterministic 2-child count to preserve existing unit-test contracts (see §3). |
| Compiler warning hygiene (`lifecycle.goose`, `vanilla_registry.goose`) | Both owned files | **T3** | 0 widening `as` casts remain (only narrowing `i64 -> i32` and `f64 -> i32` casts left in `lifecycle.goose`; 0 casts in `vanilla_registry.goose`). |

---

## 2. Edits Applied

### `src/entity/mob/lifecycle.goose`
1. **Redundant widening cast cleanup (6 sites):**
   - `spawn_with_options_dim`: replaced `(eff_size as f32) * eff_size` with `let fsz: f32 = eff_size; hp = fsz * fsz;` (prevents `u8` overflow while eliminating the cast).
   - `flush_pending_bee_anger`: replaced `(ev.x as f64) + 0.5`, `(ev.y as f64) + 0.5`, `(ev.z as f64) + 0.5`, and `((si as f64) - 1.0) * 0.35` with implicit widening (`ev.x + 0.5`, `si - 1.0`).
   - `damage_mob`: replaced `(0.52 * (m_size as f64)) * 0.5` with `(0.52 * m_size) * 0.5`.
2. **Bee & Wolf breeding/healing wiring (`is_breed_food`, `feed_mob`):**
   - Wired `MOB_BEE` to `is_vanilla_breed_food("bee", item_name)` (all 29 `#minecraft:bee_food` flowers) and `MOB_WOLF` to `is_wolf_food(item_name)` (all 18 `#minecraft:wolf_food` items) before the `def.food_item.len == 0` guard.
   - In `feed_mob`, gated `MOB_WOLF` on `tamed` and added Vanilla heal-before-breed behavior (`wolf_food_heal_amount(item_name)` when `health < max_health`).
3. **Prior Wave 1 working-tree parity changes preserved & verified:**
   - `spawn_with_difficulty_dim` / `despawn_mob_if_peaceful` switched to `is_vanilla_entity_hostile(vid)` (allowing Piglin & Shulker in Peaceful).
   - `is_breed_food` Chicken `torchflower_seeds`/`pitcher_pod`, `feed_mob` `baby_feed_speedup_ticks`, `is_horse_food`/`feed_horse` delegated to `horse_food_stats`, `is_horse_armor` added `copper_horse_armor` & `netherite_horse_armor`.
   - `slime_split_count`, Vanilla `AbstractCubeMob.remove()` split offsets, generic entity XP drops, Slime/MagmaCube size XP, baby zombie `2.5x` XP.

### `src/entity/mob/vanilla_registry.goose`
1. **`vanilla_entity_move_speed` completeness (+15 explicit entries):**
   - Added exact Vanilla `Attributes.MOVEMENT_SPEED` values for `blaze` (`0.23`), `cave_spider` (`0.3`), `cow` (`0.2`), `enderman` (`0.3`), `husk` (`0.23`), `magma_cube` (`0.2`), `sheep` (`0.23`), `snow_golem` (`0.2`), `spider` (`0.3`), `villager` (`0.5`), `wolf` (`0.3`), `zombie` (`0.23`), `zombie_villager` (`0.23`), `zombified_piglin` (`0.23`), and `player` (`0.1`).
2. **Prior Wave 1 working-tree parity changes preserved & verified:**
   - Exact 38-entry `.notInPeaceful()` set (`is_vanilla_entity_hostile` + `is_vanilla_entity_allowed_in_peaceful`), full 93-entity `vanilla_entity_dimensions`, updated 26.3 `vanilla_entity_max_health` & `vanilla_entity_xp_drop`.

---

## 3. Remaining Gaps & Honest Limitations

1. **Deterministic Slime/MagmaCube split count (`lifecycle.goose:580`):** `damage_mob` spawns a fixed `2` children instead of `slime_split_count(r)` (`2..4`) because existing unit tests (`tests/test_entity.goose:898`, `tests/test_vanilla_parity.goose:3064,3073`) assert exact 2-child counts and `damage_mob` does not take an `rng&` parameter.
2. **Knockback vertical impulse (`lifecycle.goose:506`):** `m.kb_vy = 0.36` vs Vanilla `LivingEntity.knockback` (`min(0.4, vy/2 + 0.4)`). Left unchanged to avoid breaking knockback physics assertions outside owned scope.
3. **Unverified runtime / CI (T4 pending):** Per worker rules, `goose build`, `goose test`, `run_ci.py`, and live `server.jar` differential scenarios were NOT executed in this lane. Static brace/paren/bracket balance and cast scans passed on both files.

---

## 4. Cross-File ICRs (Unowned Files — Not Edited)

- **ICR-VP-MB01-01 (`src/entity/mob/registry_defs.goose`):** Populate `food_item` for `MOB_WOLF` / `MOB_BEE` (and align `MOB_HORSE` base `max_health` roll `[15..30]` vs static `22.0`) if direct `MobDef.food_item` inspection is used by other callers outside `is_breed_food`.
- **ICR-VP-MB01-02 (`tests/test_vanilla_parity.goose`, `tests/test_area08_mobs.goose`):** Add unit assertions for `feed_mob` on `MOB_BEE` (flowers) and tamed `MOB_WOLF` (heal-before-breed), and verify `vanilla_entity_move_speed` for newly added entries (`zombie=0.23`, `villager=0.5`, `cow=0.2`, `player=0.1`).
- **ICR-VP-MB01-03 (`src/entity/mob/physics.goose` / `brain.goose`):** Natural distance despawn (`32`..`128` blocks, `64` for `WATER_AMBIENT`, `noActionTime >= 600` + `1/800` random roll) lives outside `lifecycle.goose`; verify persistence/passenger/name-tag exemptions there.
