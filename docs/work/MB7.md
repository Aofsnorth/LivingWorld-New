# MB7 — Nether Mobs (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-mobs-ai-vehicles` (worktree `.cache/worktrees/s5_mobs_v2`, base `main` @ `b72317f`)
- **Owned Files Modified**: `src/entity/piglin.goose`, `tests/test_area09_villagers_bosses.goose`
- **Changes**:
  - Audited all 19 entries & exact counts/modifiers of `data/minecraft/loot_table/gameplay/piglin_bartering.json` inside `server-26.3.jar` (`469` total weight, `19` entries including `dried_ghast` w=10) — 100% parity with `src/entity/piglin.goose`.
  - Verified `PiglinBruteState` (`50` HP, always hostile ignoring gold armor), `tick_nether_zombification` (`300` ticks in Overworld/End unless immune), `is_soul_fire_repellent` (soul fire/torch/lantern/campfire), `is_hoglin_repellent` (warped fungus/nether portal/respawn anchor), and Ghast/Blaze volley & snowball damage constants.
- **Verification**: 5-command Goose gate + `test_mb7_nether_mobs_brute_zombify_and_repellents` PASS + `server-26.3.jar` 19/19 barter audit PASS + live paired Java 26.3 oracle PASS.
- **ICRs**: Extended live Nether oracle difftest scenarios require `tools/difftest/`.
