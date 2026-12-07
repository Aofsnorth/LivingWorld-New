# VP-MB04: Piglin & End Mobs Vanilla Java 26.3 Parity Audit

- **Agent:** MB04 (`sub_1`)
- **Targets:** Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66` (Protocol `2225`)
- **Owned Paths:** `src/entity/piglin.goose`, `src/entity/boss/end_mobs.goose`, `docs/work/VP-MB04.md`
- **Oracle Basis:** Static `unzip -p` data-pack and `javap -p -c` bytecode inspection of `.cache/mc-26.3/versions/26.3/server-26.3.jar` (no `goose build`, `goose run`, `goose test`, or `server.jar` executed per mission rules).
- **Date:** 2026-12-06

---

## 1. 5-Tier Parity Rubric (T0–T4)

| Subsystem | Scope / File | Tier | Rationale |
|---|---|---:|---|
| Piglin Bartering Table | `src/entity/piglin.goose:177-200` | **T4** | Exact 19-entry, 469-weight match to Java 26.3 `piglin_bartering.json` (incl. `dried_ghast` w=10) and wired via `mob/lifecycle.goose` + `mob/brain.goose`. |
| Piglin Gold Armor & Guard Aggro | `src/entity/piglin.goose:76-159` | **T3** | Gold armor (`#piglin_safe_armor`), gold blocks/ores, shulker boxes, and `#copper_chests` (fixed) match 26.3 tags; Euclidean 16-block sphere vs Vanilla `AABB.inflate(16)` + LOS on container open. |
| Piglin / Brute / Hoglin Zombification & Repellents | `src/entity/piglin.goose:235-289` | **T2–T3** | `tick_nether_zombification` wired for `MOB_PIGLIN` only (test-locked 300t vs Vanilla `> 300`); `#piglin_repellents` (5/5) & `#hoglin_repellents` (4/4 incl. `potted_warped_fungus`, fixed) accurate, but Brute/Hoglin runtime species & repellent flee AI not wired. |
| Shulker Armor, Bullet & Duplication | `src/entity/boss/end_mobs.goose:74-142` | **T2** | Closed 20-armor formula, arrow deflection, bullet 4.0 HP / 200t Levitation, half-HP teleport gate (fixed), and `(1 - nearby*0.2)` duplication match `Shulker.hurtServer` / `hitByShulkerBullet`, but not yet wired as a live `MobSpecies` in `mob/brain.goose`. |
| Endermite Lifetime | `src/entity/boss/end_mobs.goose:144-166` | **T2** | `8.0` HP and `2400`-tick non-persistent despawn match `Endermite.aiStep`, but not yet wired as a live `MobSpecies` in `mob/brain.goose`. |
| Elder Guardian Curse & Bedrock Wither | `src/entity/boss/end_mobs.goose:11-72` | **T2** | Constants (`80` HP, `1200t` interval, `50` blk range, `6000t` Mining Fatigue III; Bedrock Wither `600` HP; skull Wither II `0/200/800t`) match bytecode; standalone helpers only. |
| Enderman (Cross-Owner Note) | `src/entity/mob/hostile_b.goose`, `targeting.goose`, `physics.goose`, `brain_goals.goose` | **N/A (MB03/MB09)** | Enderman does not reside in `end_mobs.goose`; already audited/fixed by MB03 (`VP-MB03.md`). |

---

## 2. Targeted Fixes Applied

1. **Java 26.3 `#minecraft:copper_chests` guarded by Piglins (`src/entity/piglin.goose:108-110`)**
   - **Evidence:** `data/minecraft/tags/block/guarded_by_piglins.json` in `server-26.3.jar` includes `#minecraft:copper_chests` (`copper_chest`, `exposed_copper_chest`, `weathered_copper_chest`, `oxidized_copper_chest`, and all 4 `waxed_*` variants).
   - **Fix:** Added `copper_chest` / `minecraft:copper_chest` and `ends_with(block_name, "_copper_chest")` to `is_guarded_container`, covering both `on_player_break_block` and `on_player_open_container`.
2. **Java 26.3 `potted_warped_fungus` Hoglin repellent (`src/entity/piglin.goose:271`)**
   - **Evidence:** `data/minecraft/tags/block/hoglin_repellents.json` lists `warped_fungus`, `potted_warped_fungus`, `nether_portal`, and `respawn_anchor`.
   - **Fix:** Added `potted_warped_fungus` / `minecraft:potted_warped_fungus` to `is_hoglin_repellent`.
3. **Defensive negative-tick clamp in `tick_nether_zombification` (`src/entity/piglin.goose:283`)**
   - **Fix:** Added `if zombify_ticks < 0 { zombify_ticks = 0; }` before incrementing so corrupted/negative inputs cannot stall conversion.
4. **Shulker low-HP teleport preemption over bullet duplication (`src/entity/boss/end_mobs.goose:128-140`)**
   - **Evidence:** `Shulker.hurtServer` bytecode executes `if (getHealth() < getMaxHealth() * 0.5 && random.nextInt(4) == 0) teleportSomewhere(); else if (isShulkerBullet) hitByShulkerBullet();`.
   - **Fix:** When `is_shulker_bullet` is true and post-hit `s.health < SHULKER_MAX_HP * 0.5`, a 25% `r.rand_int(4) == 0` roll returns `(applied, false)` instead of duplicating. Existing tests (`health = 30 -> 26`) remain unaffected.

---

## 3. Verified Vanilla Parity (No Changes Needed)

- **Piglin bartering (`piglin.goose:177-200`)**: All 19 entries, weights (`5,8,8,8,10,10,10,10,20,20,40×9 = 469`), and uniform count ranges match `data/minecraft/loot_table/gameplay/piglin_bartering.json` verbatim.
- **Piglin armor & repellents (`piglin.goose:76-89, 261-267`)**: `is_gold_armor_item` matches `#minecraft:piglin_safe_armor` (4/4); `is_soul_fire_repellent` matches `#minecraft:piglin_repellents` (5/5).
- **Piglin Brute / Ghast / Blaze constants (`piglin.goose:237-259`)**: `PIGLIN_BRUTE_MAX_HP = 50.0`, `is_brute_hostile_to_player` always true, `GHAST_SIGHT_RANGE = 100.0`, `GHAST_CHARGE_TICKS = 20`, `BLAZE_VOLLEY_SHOTS = 3`, `BLAZE_VOLLEY_INTERVAL = 6`, `BLAZE_CHARGE_TICKS = 60`, `BLAZE_COOLDOWN_TICKS = 100`, `BLAZE_SNOWBALL_DAMAGE = 3.0` all match `server-26.3.jar`.
- **Wither Skull / Elder Guardian / Endermite (`end_mobs.goose:27-72, 144-166`)**: Wither effect durations (`0 / 200 / 800`), Elder Guardian curse (`80 HP`, `1200t`, `50` blocks, `6000t` Mining Fatigue III), and Endermite (`8 HP`, `2400t`) match `WitherSkull.onHitEntity`, `ElderGuardian.customServerAiStep`, and `Endermite.aiStep`.

---

## 4. Remaining Gaps & Test-Locked Discrepancies

1. **Zombification 1-tick off-by-one (test-locked, `piglin.goose:285`)**: `AbstractPiglin.customServerAiStep` converts when `timeInOverworld > 300` (tick 301). `tick_nether_zombification` uses `>= 300` (tick 300), which is asserted by `tests/test_area09_villagers_bosses.goose:733-736` (`for _ in 300`). Preserved to avoid breaking out-of-scope tests.
2. **Piglin guard range geometry & LOS (`piglin.goose:126-153`)**: Vanilla `PiglinAi.angerNearbyPiglins` uses `player.getBoundingBox().inflate(16.0)` (Chebyshev AABB) and requires line-of-sight when opening containers (`requireLineOfSight = true`), whereas `within_guard_range` uses Euclidean `<= 256.0` without LOS.
3. **Piglin post-hurt admire disable (`piglin.goose:155-159`)**: Vanilla `PiglinAi.wasHurtBy` sets `ADMIRING_DISABLED` for `200` ticks after being hurt; `PiglinState` currently clears `admiring_gold` without a 200-tick cooldown.
4. **Elder Guardian re-curse suppression & strict radius (`end_mobs.goose:51-68`)**: Vanilla `MobEffectUtil.addEffectToPlayersAround` skips players who already have Mining Fatigue amp `>= 2` with duration `>= 1200` (`EFFECT_DISPLAY_LIMIT`) and uses strict `< 2500.0`.
5. **Shulker peek/shoot/teleport state machine (`end_mobs.goose:80-142`)**: `Shulker` struct tracks `peek` and `shoot_cooldown`, but has no `tick_shulker` peek cycle (`0/30/100`), bullet-firing goal, or world-space `teleportSomewhere` attachment search.

---

## 5. Cross-File ICRs (Outside Owned Paths)

- **ICR-MB04-01 (`src/entity/mob/brain.goose`, Owner MB09)**: Wire `piglin::tick_nether_zombification` for `PiglinBrute` (-> `ZombifiedPiglin`) and `Hoglin` (-> `Zoglin`), and add `MOB_PIGLIN_BRUTE`, `MOB_HOGLIN`, `MOB_SHULKER`, `MOB_ENDERMITE`, `MOB_ELDER_GUARDIAN` to the live `MobSpecies` tick loop (`src/entity/mob/types.goose`, `registry_defs.goose`, `brain.goose`).
- **ICR-MB04-02 (`src/entity/mob/brain.goose`, Owner MB09)**: Wire `piglin::is_soul_fire_repellent` and `piglin::is_hoglin_repellent` into Piglin/Hoglin flee goals (`REPELLENT_DETECTION_RANGE_HORIZONTAL = 8`, `VERTICAL = 4`).
- **ICR-MB04-03 (`tests/test_area09_villagers_bosses.goose`, QA/Test Owner)**: Add assertions for `#minecraft:copper_chests` (e.g. `copper_chest`, `waxed_oxidized_copper_chest`), `potted_warped_fungus`, and Shulker half-HP teleport preemption; optionally align `tick_nether_zombification` and line `733` together to Vanilla `> 300` (301 ticks).

---

## 6. Verification Needed (Deferred to Prime Orchestrator)

- Build and run `tests/test_area09_villagers_bosses.goose` and `tests/test_vanilla_parity.goose` to confirm zero compiler warnings and all tests green.
