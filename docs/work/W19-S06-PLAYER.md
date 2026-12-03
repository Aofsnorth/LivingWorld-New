# Wave 19 Squad 6 — Player, Combat & Commands Java 26.3 Parity (W19-S06-PLAYER.md)

- **Branch**: wp/w19-s06-player-cmds (worktree D:\LivingWorld-New\.cache\wt_w19\W19-S06, baseline be4614cdf96b1e31347939e75b7985023fffec0f)
- **Target**: Minecraft Java Edition 26.3 (Wilderness Bound, Protocol 777, Data Version 5023, Data Pack 121.0)
- **Oracle Evidence**: docs/ORACLE_DIFFS_PLAYER.md, docs/ORACLE_DIFFS_COMBAT.md, docs/changes/java-26.3.md, docs/work/S6_ORACLE_SUMMARY.md
- **Coordination**: Parallel 10-subagent dispatch hit the global 15-task account limit; all 10 slices (A01..A10) were audited and integrated directly by Squad 6 Coordinator in the isolated worktree without touching root D:\LivingWorld-New.

## 1. Ten-Slice Parity Audit Summary (A01..A10)

- **A01 (Movement/Motion/Anticheat)**: Audited src/gameplay/anticheat/** and src/entity/player/types.goose — verified clean.
- **A02 (Collision/Modes/Waypoints)**: Audited src/protocol/java/waypoints.goose and movement mode/step-up logic — verified clean.
- **A03 (Damage/Health/Absorption/Env)**: Audited src/entity/player/{vitals_damage,vitals_env}.goose — verified clean (0 diffs in ORACLE_DIFFS_PLAYER.md).
- **A04 (Combat/Cooldowns/Knockback/Iframes)**: Audited src/entity/player/vitals_combat.goose and src/gameplay/combat/** — verified clean (0 diffs in ORACLE_DIFFS_COMBAT.md).
- **A05 (Hunger/Regen/Status Effects)**: Audited src/world/hunger.goose and src/entity/player/{vitals,effects,effects_registry}.goose — verified clean.
- **A06 (Death/Respawn/Persistence)**: Fixed Java 26.3 Straw Bed spawn-point bug in src/entity/player/vitals_spawn.goose (straw_bed now sleeps and increments times_slept_in_straw_bed without setting has_respawn_point; regular beds still set respawn point).
- **A07 (Inventory/UUID/Item-Use)**: Audited src/entity/player/{inventory,uuid}.goose — verified clean.
- **A08 (Parser/Selectors/Coordinates)**: Audited src/command/{parser*,selector*,command}.goose — verified clean.
- **A09 (Command Exec/Gamerules/Scoreboards/Parity Split)**: Fixed 4 gaps + decomposed 848-LOC cmd_parity_world.goose:
  1. Added Java 26.3 /item fill (empty-slot only) and /item override in src/command/cmd_player_inv.goose.
  2. Added Java 26.3 /execute if/unless slots (exact slots + hotbar.*/inventory.*/armor.*/weapon.*/container.*/* wildcards) in src/command/dispatch_exec_cond.goose.
  3. Fixed missing return false on short /execute if/unless score arguments in src/command/dispatch_exec_cond.goose (prevents OOB token index panic).
  4. Extended /swing in src/command/cmd_parity_player.goose and cmd_parity_store.goose with optional duration (1..1000) and animation without resetting player.attack_ticks.
  5. Decomposed 848-LOC src/command/cmd_parity_world.goose into cmd_parity_world.goose (483 LOC) and cmd_parity_ops.goose (397 LOC), wired into command.goose, dispatch_exec_cond.goose, and generated_module_index.json.
- **A10 (Advancements/Recipe Book/Permissions/Admin)**: Audited src/command/{advancement*,recipe_book*,cmd_admin*,registry}.goose and src/gameplay/permission/** — verified clean; updated /item and /swing usage strings in registry.goose.

## 2. Verification

- tests/test_area10_player.goose: PASS (updated Straw Bed vs Red Bed respawn-point test).
- tests/test_area11_commands.goose: PASS (added test_w19_s06_java_26_3_commands_parity).
- Full 5 Goose gates + check_deps.py + gen_indexes.py --check + wp_status.py --check-ownership: PASS.
