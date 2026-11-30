# MB8 — End Mobs & Bosses (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-wave3-mobs-ai` (worktree `.cache/worktrees/s5_wave3`)
- **Owned Files Modified**: `src/entity/boss/end_mobs.goose`, `src/entity/boss.goose`, `tests/test_area09_villagers_bosses.goose`
- **Changes**:
  - Added `src/entity/boss/end_mobs.goose` alongside Ender Dragon & Wither: Bedrock Wither `600.0` HP edition spawner & difficulty-scaled Wither skull effect duration (`0/200/800t`), Elder Guardian (`80` HP, Mining Fatigue III `6000t` every `1200t` within `50` blocks), Shulker (`30` HP, `+20` closed armor, arrow deflection when closed, bullet `4.0` dmg + Levitation `200t`, bullet duplication), Endermite (`8` HP, `2400`-tick lifetime despawn unless persistent).
- **Verification**: 5-command Goose gate + `test_mb8_end_mobs_elder_guardian_shulker_endermite` PASS (`=== ALL TESTS PASSED ===`).
- **Open Blockers**: Live boss wire difftest scenarios require `src/protocol/*` & `tools/difftest/`.
