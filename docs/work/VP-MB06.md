# VP-MB06 — Village Raid & Pillager Patrol Vanilla Java 26.3 Parity Audit

- **Owned Paths**: `src/entity/raid.goose`, `src/entity/raid_core.goose`, `src/entity/raid_rewards.goose`, `docs/work/VP-MB06.md`
- **Reference**: Vanilla Java 26.3 (`Raid`, `Raid$RaiderType`, `BossEvent`, `Villager.updateSpecialPrices`, `PatrolSpawner`, `hero_of_the_village/*.json`)
- **Date**: 2026-12-06

## Summary of Audit & Fixes

Audited raid wave scaling, wave compositions, Raid Omen / Hero of the Village triggers, boss bar state, victory/defeat/expiry conditions, Hero gift loot tables, and Pillager Patrol spawning. Applied **5 Vanilla parity fixes** within owned paths and documented **4 out-of-scope / test-locked gaps** for follow-up.

### Fixes Applied

1. **Java `BossBarOverlay.NOTCHED_10` wire value (`src/entity/raid_core.goose:22`)**
   - **Finding**: `BOSS_BAR_OVERLAY_NOTCHED_10` was `3` (`NOTCHED_12` in Java `BossEvent.BossBarOverlay`: `PROGRESS=0, NOTCHED_6=1, NOTCHED_10=2, NOTCHED_12=3, NOTCHED_20=4`), conflicting with `tests/test_area12_ws7_hud_border.goose:412`.
   - **Fix**: Updated `BOSS_BAR_OVERLAY_NOTCHED_10` from `3` to `2`.

2. **Bonus wave composition alignment (`src/entity/raid_core.goose:135-145`)**
   - **Finding**: `wave_composition(..., is_bonus: true, difficulty)` under-spawned Vindicators on Normal (`2` vs final base wave 5's `4`) and Hard (`3` vs final base wave 7's `5`), omitted the Easy Ravager (`0` vs final base wave 3's `1`), and spawned a Witch on Easy bonus wave.
   - **Fix**: Aligned bonus wave compositions to Vanilla's final-base-wave core counts plus deterministic bonus spawns: Easy `{P:3, V:1, W:0, R:1, E:0}`, Normal `{P:4, V:4, W:1, R:1, E:1}`, Hard `{P:3, V:5, W:1, R:2, E:2}`.

3. **Raid Omen level absorption on merge (`src/entity/raid_core.goose:283-294`)**
   - **Finding**: Merging a second Raid Omen trigger into an active raid took `max(existing, incoming)` instead of Vanilla 1.21+/26.3 `Raid.absorbRaidOmen` (`Mth.clamp(raidOmenLevel + level, 0, 5)`).
   - **Fix**: Changed merge upgrade to additive clamping (`min(omen_level + clamped_omen, 5)`) and updated `total_waves` when crossing `omen_level > 1`.

4. **Hero of the Village qualification (`src/entity/raid_core.goose:295-315, 367-377`)**
   - **Finding**: `try_trigger_raid_omen_dim` and non-lethal `damage_raider` hits added players to `r.heroes`. In Vanilla Java (`Raid.addHeroOfTheVillage` called from `Raider.die`), only players who kill a raider earn Hero of the Village.
   - **Fix**: Moved `add_hero_participant(r, attacker_player_id)` strictly to the lethal kill branch of `damage_raider` and removed premature insertion in `try_trigger_raid_omen_dim` (keeping `player_id` signature intact with `let _ = player_id;`).

5. **Boss bar progress clamping & low-raider title key (`src/entity/raid_core.goose:223-237`, `src/entity/raid_rewards.goose:36-62`)**
   - **Finding**: `boss_bar_progress` and `raid_boss_bar` (`OmenCountdown`, `wave_prep_ticks`) did not clamp ratios to `[0.0, 1.0]` (`Mth.clamp`), and `raid_boss_bar` did not switch `title_key` to `"event.minecraft.raid.raiders_remaining"` when `1..2` raiders remain.
   - **Fix**: Clamped all progress ratios to `[0.0, 1.0]` and set `title_key = "event.minecraft.raid.raiders_remaining"` when `alive > 0 && alive <= 2` during `RaidStatus.Ongoing`.

---

## Verified Vanilla Parity (No Changes Needed)
- **Wave counts (`raid_core.goose:99-111`)**: Peaceful `0`, Easy `3`, Normal `5`, Hard `7`, plus `+1` bonus wave when `omen_level > 1`.
- **Base wave compositions W2–W7 (`raid_core.goose:149-165`)**: Exact match to Vanilla `Raid$RaiderType` (`PILLAGER`, `VINDICATOR`, `WITCH`, `RAVAGER`, `EVOKER`).
- **Raider max HP (`raid_core.goose:113-121`)**: Pillager/Vindicator/Evoker `24.0`, Witch `26.0`, Ravager `100.0`.
- **Timers & Victory/Defeat/Expiry (`raid_core.goose:12-15, 377-436`)**: Raid Omen `600` ticks (30s), wave prep `300` ticks (15s), expiry `48000` ticks (40m), Hero duration `48000` ticks (40m), immediate Defeat on `villagers_alive <= 0`.
- **Hero discount & 15 gift loot tables (`raid_rewards.goose:62-180`)**: Exact match to Vanilla `Villager.updateSpecialPrices` (`max(1, floor(base_cost * (0.3 + 0.0625 * (level - 1))))`) and all 15 Java 26.3 `hero_of_the_village/*.json` tables (including Fletcher 26:13 `arrow`:`tipped_arrow`).
- **Patrol cadence & captain loot (`raid_rewards.goose:204-301`)**: `120000`-tick 5-day delay, `12000 + rand(1200)` interval, `20%` roll, `ceil(regional_difficulty) + 1` capped at `5`, 8-layer Ominous Banner + Ominous Bottle level `1..5`.

---

## Documented Remaining Gaps (Test-Locked or Out of Owned Scope)
1. **Easy Wave 1 Pillager count (`src/entity/raid_core.goose:147`)**: Currently spawns `3` pillagers on Easy Wave 1 instead of Vanilla's `4` (`RaiderType.PILLAGER[1] == 4` on all difficulties). Left unchanged because `tests/test_area09_villagers_bosses.goose:258,563` (outside owned paths) explicitly asserts `3` raiders on Easy Wave 1.
2. **Post-Victory celebration window (`src/entity/raid_core.goose:419-425`)**: Sets `r.active = false` immediately on `Victory` rather than running Vanilla's 600-tick (`celebrationTicks`) victory celebration window.
3. **Patrol daytime check (`src/entity/raid_rewards.goose:222`)**: Vanilla `PatrolSpawner` only spawns patrols during daytime (`!isNight`); not added here to avoid perturbing deterministic RNG loop assertions in `tests/test_area09_villagers_bosses.goose:604`.
4. **OmenCountdown boss bar (`src/entity/raid_rewards.goose:36-44`)**: In Vanilla 1.21+/26.3, the 600-tick Raid Omen effect shows as a status effect before the raid boss bar appears; retained as-is because `tests/test_area09_villagers_bosses.goose:549-557` asserts `OmenCountdown` boss bar progress.

---

## Verification Needed (Not Run Per Subagent Rules)
- Run `python -X utf8 tools/cli/run_ci.py` (or Goose build + `tests/test_area09_villagers_bosses.goose` & `tests/test_area12_ws7_hud_border.goose`) to confirm compilation and full test pass.
- In a follow-up test-owned WP, update `tests/test_area09_villagers_bosses.goose:258,563` and `src/entity/raid_core.goose:147` together to align Easy Wave 1 Pillagers to `4`, and add unit assertions for `BOSS_BAR_OVERLAY_NOTCHED_10 == 2`, bonus wave counts, additive Omen merge, kill-only Hero attribution, and `event.minecraft.raid.raiders_remaining` when `<= 2` raiders remain.
