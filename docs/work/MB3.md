# MB3 — Hostile Overworld A (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-mobs-ai-vehicles` (worktree `.cache/worktrees/s5_mobs_v2`, base `main` @ `b72317f`)
- **Owned Files Modified**: `src/entity/mob/registry.goose`, `src/entity/mob/lifecycle.goose`, `src/entity/mob/hostile_a.goose`, `src/entity/mob.goose`, `tests/test_area08_mobs.goose`
- **Changes**:
  - Fixed `MOB_SLIME` / `MOB_MAGMA_CUBE` HP scaling in `lifecycle.goose` from buggy `size*size*4` to exact vanilla `size*size` (`1/4/16` HP) and `slime_attack_damage` (`0/2/4` for Slime, `size+2` for Magma Cube).
  - Fixed `MOB_HUSK.attack_dmg` to `3.0`, `MOB_BOGGED.attack_cooldown` to `70` (exact Java 26.3 Normal bow interval), `MOB_MAGMA_CUBE.attack_dmg` to `4.0` (matches `default_size=2`), and `MOB_GHAST.xp_drop` to `5` (exact Java 26.3 Ghast XP).
  - Added `src/entity/mob/hostile_a.goose`: Zombie→Drowned & Husk→Zombie underwater conversion (`600` submerged + `300` shaking ticks), Skeleton/Stray/Bogged bow intervals (`40/20t`, Bogged `70/50t`), Creeper swell/cancel (`3b` ignite, `7b` cancel, `30t` fuse, `3.0`/`6.0` charged power), Spider daytime neutrality (`light >= 12`), Cave Spider poison duration by difficulty (`0/140/300t`).
- **Verification**: 5-command Goose gate + `test_mb3_hostile_overworld_a` PASS + live paired Java 26.3 oracle (`s5_mobs_ai_vehicles_oracle.py`) PASS.
- **ICRs**: Wire-level mob variant metadata & live pathing/combat scenarios require `src/protocol/*` & `tools/difftest/` (outside Squad 5 owned paths).
