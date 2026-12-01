# MB4 — Hostile Overworld B (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-mobs-ai-vehicles` (worktree `.cache/worktrees/s5_mobs_v2`, base `main` @ `b72317f`)
- **Owned Files Modified**: `src/entity/mob/hostile_b.goose`, `src/entity/mob.goose`, `tests/test_area08_mobs.goose`
- **Changes**:
  - Added `src/entity/mob/hostile_b.goose`: Enderman gaze check with carved pumpkin exemption (`dot > 1.0 - 0.025 / dist`), Witch self-drink & offensive potion priority, Phantom insomnia spawn threshold (`72000` ticks), Silverfish infested block call-for-help (`±10x/±5y/±10z`), Breeze projectile deflection (`30` HP, wind charge), Warden anger (`0..150`, `+35` vibration, `+100` hurt, agitated `>=80`, `tick_warden_anger` `-1`/20t decay & `sonic_cooldown` tick, Darkness `120t`/`260t`/`20b` constants, sonic boom `10.0` armor-bypassing at `15h/20v`), Guardian `80`-tick laser (`6+2` Normal, `9+2` Hard) & `2.0` thorns, Illagers & Ravager (`100` HP, `40t` shield stun + `20t` roar).
- **Verification**: 5-command Goose gate + `test_mb4_hostile_overworld_b` PASS + live paired Java 26.3 oracle PASS.
- **ICRs**: Wire/protocol packet sync and extended live oracle difftests require `src/protocol/*` & `tools/difftest/`.
