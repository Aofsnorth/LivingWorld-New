# CG2 — Enchanting Table

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg2` (`.cache/worktrees/s4_cg2`)
- **Modified / Added Files**: `src/gameplay/enchant/rules.goose, tests/test_area06_cg2_enchant.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Implemented exact Java 48-bit LCG (`JavaRandom`: mult 0x5DEECE66D, add 0xB, 48-bit mask) for deterministic enchantment seed rolls.
- Implemented official Java 26.3 `item_enchantability` table across all tool/weapon/armor/copper/mace/book materials.
- Implemented `enchant_table_costs_java` rolling base independently per slot (0..2) matching `EnchantmentMenu.slotsChanged`.

## Oracle & Gate Verification
- **Oracle Difftest**: `cg2_enchant_table_in_reach` matched Java 26.3 oracle with **0 diffs** (both opened window type 13, XP level 30/1395). Interface Change Request: wire `enchant_table_costs_java` & player `enchantment_seed` into `src/protocol/java/play_actions_slots.goose`.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg2`.
