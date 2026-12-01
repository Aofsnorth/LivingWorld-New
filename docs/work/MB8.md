# MB8 — End Mobs & Bosses (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-mobs-ai-vehicles` (worktree `.cache/worktrees/s5_mobs_v2`, base `main` @ `b72317f`)
- **Owned Files Modified**: `src/entity/boss/wither.goose`, `src/entity/boss/end_mobs.goose`, `src/entity/boss.goose`, `tests/test_area09_villagers_bosses.goose`
- **Changes**:
  - Fixed `is_wither_armored` in `wither.goose` to use `w.health <= (w.max_health * 0.5)` (fixes Bedrock 600 HP Wither armor threshold at 300 HP instead of 150 HP) and scaled spawn invulnerability healing step (`20.0` for Bedrock 600 HP vs `10.0` for Java 300 HP).
  - Verified Ender Dragon (`200` HP, 10 End Crystals, perching damage cap `50` HP, `12000`/`500` XP), Elder Guardian (`80` HP, Mining Fatigue III `6000t` every `1200t` within `50` blocks), Shulker (`30` HP, `+20` closed armor, arrow deflection when closed, bullet `4.0` dmg + Levitation `200t`, bullet duplication), and Endermite (`8` HP, `2400`-tick lifetime despawn unless persistent).
- **Verification**: 5-command Goose gate + `test_mb8_end_mobs_elder_guardian_shulker_endermite` PASS + live paired Java 26.3 oracle PASS.
- **ICRs**: Extended live boss wire difftest scenarios require `src/protocol/*` & `tools/difftest/`.
