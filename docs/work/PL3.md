# PL3 — Combat, Damage Types, Armor/Enchants, Shields, Crits, Sweep, Knockback & Cooldown

- **Branch / Worktree**: `wp/s6-pl3` (`.cache/worktrees/s6-pl3`)
- **Port Range**: `25200-25299`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Combat Formulas & Damage Types (`src/gameplay/combat.goose`)**:
   - Added `SHIELD_DISABLE_TICKS = 100` (5-second Java 26.3 axe disable cooldown).
   - Added `DamageTypeFlags` and `damage_type_flags(cause)` covering armor/shield/invulnerability/enchantment/resistance bypass tags for Java 26.3 damage types.
   - Added `java_sin_f32` / `java_cos_f32` (65536-point sine grid quantization) and `pvp_knockback` (standing `0.4` base, airborne `vel.y` retention, sprint + Knockback enchant `+0.5` horizontal push, knockback resistance scaling).
2. **Player Combat & Cooldowns (`src/entity/player/{types,effects,vitals_damage,vitals}.goose`)**:
   - Added `shield_disable_ticks` on `player::Player` (decremented per tick in `tick_all_with_rules`), enforced in `apply_melee_damage` when axes strike a blocking shield.
   - Added `attack_speed_multiplier(p)` (Haste +10%/lvl, Mining Fatigue -10%/lvl), `attack_cooldown_period_for_item`, `attack_cooldown_strength_for_item`, `attack_cooldown_multiplier_for_item`, and explicit `reset_attack_cooldown(p)` for empty-payload punch resets.
   - Updated `can_crit_at_ns` to reject mounted players (`p.riding_entity_id >= 0`).
3. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl3_combat_armor_shield_crit_sweep_kb_cooldown`.

## Interface Change Requests (ICRs)
- **ICR-PL3-01 (`src/protocol/java/play_actions.goose`)**: Wire `combat::pvp_knockback` for sprint/airborne melee hits and `player::reset_attack_cooldown` for empty-payload Java `punch` packets (leaving missing-target attacks unconsumed).

## 2026-12-01 Live Java 26.3 Oracle Verification (`wp/s6-player-combat-commands`)
- `python -m unittest discover -s tools/difftest -p "test_melee_combat_fixture.py"`: **1/1 PASS**.
- `tools/difftest/difftest.py --scenario tools/difftest/scenarios/combat_mobs.json --use-oracle --mode both`: **1/1 PASS (0 diffs)** (`zombie_vs_player_melee`).
- `tools/difftest/melee_combat_fixture.py` (rebuilt `livingworld.exe` vs `.cache/melee-oracle-recheck`): **3/3 PASS (0 diffs)** (`unarmed_full` `20.0->19.0`, `iron_sword_full` `20.0->14.0`, `iron_sword_weak` `20.0->18.61`; exact knockback `[0.399988, 0.360801, 0.0]`, observer T+1 gravity `[0.0, -0.078374, 0.0]`, sweep + damage_indicator particles, and attack/hurt sounds).
- `tools/difftest/melee_combat_fixture.py --missing-target-before-attack` (vs `.cache/melee-missing-oracle`): **3/3 PASS (0 diffs)**.

