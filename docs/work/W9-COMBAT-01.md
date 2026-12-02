---
wp: W9-COMBAT-01
title: Melee Damage Metadata/Exhaustion Parity & Tick-0 Respawn Health Sync
branch: wp/w9-combat-01
wave: 9
ports: 26550-26599
status: complete
owned_paths:
  - src/entity/player/vitals_combat.goose
  - src/protocol/java/respawn.goose
  - docs/work/W9-COMBAT-01.md
---

# W9-COMBAT-01 — Melee Damage & Respawn Health Sync Alignment (Java 26.3)

## 1. Context (`docs/work/W8-B2-GAMEPLAY-DIFFS-01.md`, Rank 10 / `BUG-2`)

Addressed the `BUG-2` melee/damage vitals sync and respawn health sync gaps identified in `W8-B2-GAMEPLAY-DIFFS-01.md`:
- `zombie_vs_player_melee` (`health: 15.33` vs `20.0`, `food: 17` vs `20`)
- `player_spawnpoint_and_worldspawn` (`health: 4.22` vs `20.0`, `food: 17` vs `20`)

## 2. Changes Made

### `src/entity/player/vitals_combat.goose`
1. **Immediate metadata dirty flag on damage (`apply_damage_with_epf_cause`, `apply_env_damage`)**: Set `p.meta_dirty = true` right after `apply_absorbed_health_loss(p, ...)` so entity health/absorption metadata broadcasts immediately on melee, combat, and environmental damage.
2. **Adventure mode damage exhaustion parity (`apply_damage_with_epf_cause`, `apply_env_damage`)**: Aligned `hunger::add_exhaustion(p.hunger_state, 0.1)` to trigger for both Survival (`gamemode == 0`) and Adventure (`gamemode == 2`), matching Vanilla 26.3 (`!abilities.invulnerable`).
3. **Zero-damage melee guard (`apply_melee_damage`)**: Short-circuit `raw_damage <= 0.0` before shield-disable/blocking logic so zero-damage melee calls cannot trigger shield cooldowns or spurious block states.

### `src/protocol/java/respawn.goose`
1. **Tick-0 respawn health/food sync (`begin_player_respawn`)**: Added `java_packets::encode_set_health(owner, p.health, p.hunger_state.food, p.hunger_state.saturation)` immediately after `encode_change_difficulty` (alongside `encode_set_experience`), matching Vanilla Java 26.3 `PlayerList.respawn` so clients receive refreshed respawn vitals on tick 0 instead of waiting for tick 1 in `sync_player_respawn`.

## 3. Verification Results

| Check | Command | Exit Code | Output |
| :--- | :--- | :---: | :--- |
| Format | `goose format --check src tests tools livingworld.goose` | `0` | Clean |
| Server typecheck | `goose check livingworld.goose` | `0` | Clean |
| Test suite typecheck | `goose check tests/run_tests.goose` | `0` | Clean |
| Full test suite | `goose run tests/run_tests.goose` | `0` | `=== ALL TESTS PASSED ===` (9/9 suites) |
| Area 10 player tests | `goose run tests/test_area10_player.goose` | `0` | `[PASS] test_area10_player` |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | `0` | `PASS: 0 layer/edition/lw.build violations, 0 import cycles.` (383 `.goose` files, 2186 edges) |
