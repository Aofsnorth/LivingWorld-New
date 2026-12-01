# MB4 — Hostile Overworld B (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-wave3-mobs-ai` (worktree `.cache/worktrees/s5_wave3`)
- **Owned Files Modified**: `src/entity/mob/hostile_b.goose`, `src/entity/mob.goose`, `tests/test_area08_mobs.goose`
- **Changes**:
  - Added `src/entity/mob/hostile_b.goose`: Enderman gaze check with carved pumpkin exemption (`dot > 1.0 - 0.025 / dist`), Witch self-drink & offensive potion priority, Phantom insomnia spawn threshold (`72000` ticks), Silverfish infested block call-for-help (`±10x/±5y/±10z`), Breeze projectile deflection (`30` HP, wind charge), Warden anger (`0..150`, `+35` vibration, `+100` hurt, agitated `>=80`, sonic boom `10.0` armor-bypassing at `15h/20v`), Guardian `80`-tick laser (`6+2` Normal, `9+2` Hard) & `2.0` thorns, Illagers & Ravager (`100` HP, `40t` shield stun + `20t` roar).
- **Verification**: 5-command Goose gate + `test_mb4_hostile_overworld_b` PASS (`=== ALL TESTS PASSED ===`).
- **Open Blockers**: Wire/protocol packet sync and live oracle difftests require `src/protocol/*` & `tools/difftest/` (outside owned paths).
