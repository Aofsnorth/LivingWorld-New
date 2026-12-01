# MB5+MB6 — Passive Mobs, Breeding, Shearing, Milking & Taming (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-mobs-ai-vehicles` (worktree `.cache/worktrees/s5_mobs_v2`, base `main` @ `b72317f`)
- **Owned Files Modified**: `src/entity/mob/passive_taming.goose`, `src/entity/mob.goose`, `tests/test_area08_mobs.goose`
- **Changes**:
  - Added `src/entity/mob/passive_taming.goose`: Sheep shearing (`1..3` wool) & grass regrow, cow milking, Wolf `1/3` bone taming with Java 26.3 `40.0` HP max, `64`-durability Wolf Armor absorbing non-bypassing damage, and `repair_wolf_armor` (`armadillo_scute` restores `+8` durability up to `64`), Horse/Donkey/Mule temper (`0..100`) taming, Frog 3-biome temperature variants, Armadillo roll & scute brushing/shedding (`6000..10800t`), plus constants for Axolotl (`200t` play dead), Allay (`48t` delivery, `6000t` duplication), Sniffer (`9600t` dig), and Camel (`32` HP, `2` riders, `55t` dash).
- **Verification**: 5-command Goose gate + `test_mb5_mb6_passive_shearing_milking_taming` PASS + live paired Java 26.3 oracle PASS.
- **ICRs**: Wire metadata sync & extended live oracle difftest scenarios require `src/protocol/*` & `tools/difftest/`.
