# MB7 — Nether Mobs (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-wave3-mobs-ai` (worktree `.cache/worktrees/s5_wave3`)
- **Owned Files Modified**: `src/entity/piglin.goose`, `tests/test_area09_villagers_bosses.goose`
- **Changes**:
  - Extended `src/entity/piglin.goose` alongside existing 459-weight bartering table: added `PiglinBruteState` (`50` HP, always hostile ignoring gold armor), `tick_nether_zombification` (`300` ticks in Overworld/End unless immune), `is_soul_fire_repellent` (soul fire/torch/lantern/campfire), `is_hoglin_repellent` (warped fungus/nether portal/respawn anchor), and Ghast/Blaze volley & snowball damage constants.
- **Verification**: 5-command Goose gate + `test_mb7_nether_mobs_brute_zombify_and_repellents` PASS (`=== ALL TESTS PASSED ===`).
- **Open Blockers**: Live Nether oracle difftest scenarios require `tools/difftest/`.
