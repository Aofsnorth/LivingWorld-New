# MB3 — Hostile Overworld A (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-wave3-mobs-ai` (worktree `.cache/worktrees/s5_wave3`)
- **Owned Files Modified**: `src/entity/mob/registry.goose`, `src/entity/mob/lifecycle.goose`, `src/entity/mob/hostile_a.goose`, `src/entity/mob.goose`, `tests/test_area08_mobs.goose`
- **Changes**:
  - Fixed `MOB_SLIME` / `MOB_MAGMA_CUBE` HP scaling in `lifecycle.goose` from buggy `size*size*4` to exact vanilla `size*size` (`1/4/16` HP) and `slime_attack_damage` (`0/2/4` for Slime, `size+2` for Magma Cube).
  - Fixed `MOB_HUSK.attack_dmg` to `3.0` (Java 26.3 Normal difficulty).
  - Added `src/entity/mob/hostile_a.goose`: Zombie→Drowned & Husk→Zombie underwater conversion (`600` submerged + `300` shaking ticks), Skeleton/Stray/Bogged bow intervals (`40/20t`, Bogged `70/50t`), Creeper swell/cancel (`3b` ignite, `7b` cancel, `30t` fuse, `3.0`/`6.0` charged power), Spider daytime neutrality (`light >= 12`), Cave Spider poison duration by difficulty (`0/140/300t`).
- **Verification**: 5-command Goose gate + `test_mb3_hostile_overworld_a` PASS (`=== ALL TESTS PASSED ===`).
- **Open Blockers**: Live Java 26.3 wire-level mob difftest scenarios require `tools/difftest/` (outside Squad 5 owned paths).
