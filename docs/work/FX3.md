# FX3 — Animations, Entity Metadata Indices & Poses (`wp/fx3-anim-meta`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`)** verified via `javap` on `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`net.minecraft.world.entity.Pose`, 18 values) and `src/protocol/java_packets/{constants,entities}.goose`.

## Implementation (Owned Paths)
- **`src/entity/sound/poses.goose`** (re-exported via `src/entity/sound.goose`):
  - Full 18-value Java `26.3` `Pose` enum (`STANDING=0`, `FALL_FLYING=1`, `SLEEPING=2`, `SWIMMING=3`, `SPIN_ATTACK=4`, `CROUCHING=5`, `LONG_JUMPING=6`, `DYING=7` .. `INHALING=17`).
  - Exact player pose-to-hitbox & eye-height table (`player_pose_dimensions`: standing `0.6x1.8/1.62`, crouching `0.6x1.5/1.27`, swimming/fall_flying/spin_attack `0.6x0.6/0.4`, sleeping/dying `0.2x0.2/0.2`).
  - Complete shared entity flag bitmask constants (`0x01`..`0x80`, adding `INVISIBLE=0x20`, `GLOWING=0x40`, `FALL_FLYING=0x80`).
- **`tests/test_area13_fx3_anim_meta.goose`**:
  - Verified Java<->Bedrock animation mapping (`ClientboundGameSwingAnimation` 123 vs `Animate` 2), all 18 pose IDs, player pose hitboxes/eye heights, and Java `26.3` synched entity data indices (`0, 1, 6, 9, 15, 16`) & serializer IDs (`0, 1, 3, 20, 42`).

## Interface Change Requests (Non-Owned Paths)
1. **`src/protocol/java_packets/constants.goose`**: Add `POSE_FALL_FLYING=1`, `POSE_SLEEPING=2`, `POSE_SPIN_ATTACK=4`, `POSE_LONG_JUMPING=6`, `POSE_DYING=7`, `ENTITY_FLAG_INVISIBLE=0x20`, `ENTITY_FLAG_GLOWING=0x40`, `ENTITY_FLAG_FALL_FLYING=0x80`, and LivingEntity/Player indices (`META_INDEX_CUSTOM_NAME=2`, `CUSTOM_NAME_VISIBLE=3`, `SILENT=4`, `NO_GRAVITY=5`, `TICKS_FROZEN=7`, `HAND_STATES=8`, `EFFECT_PARTICLES=10`, `EFFECT_AMBIENCE=11`, `ARROW_COUNT=12`, `STINGER_COUNT=13`, `SLEEPING_POS=14`, `ABSORPTION=17`, `SCORE=18`).
2. **`src/protocol/java_packets/entities.goose`**: Emit `FALL_FLYING`, `SLEEPING`, `SPIN_ATTACK`, `DYING` poses and `INVISIBLE`/`GLOWING`/`FALL_FLYING` flags in `encode_player_metadata`.
3. **`tests/run_tests.goose`**: Register `tests/test_area13_fx3_anim_meta.goose`.
