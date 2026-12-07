# VP-FX09: Java 26.3 Particle, Animation, Hurt, Damage & Entity Event Packet Encoders

- **Work Package**: `VP-FX09` (Agent FX09)
- **Target**: Vanilla Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock `26.66` (Protocol `2225`)
- **Oracle Source**: Static inspection of `.cache/mc-26.3/generated/reports/packets.json` and `javap` bytecode disassembly of `.cache/mc-26.3/versions/26.3/server-26.3.jar`
- **Owned Paths Verified**:
  - `src/protocol/java_packets/damage_feedback.goose` (audited & edited)
  - `src/protocol/java_packets/entities.goose` (audited & edited)
  - `src/protocol/java_packets/particles*.goose` (none exist; particle encoders live in `damage_feedback.goose`)
  - `src/protocol/java_packets/animations*.goose` (none exist; animation encoders live in `entities.goose`)
  - `docs/work/VP-FX09.md` (this report)

## 5-Tier Parity Rubric (T0–T4)

| Subsystem / Packet | Protocol 777 ID | Tier | Summary |
|---|---:|---|---|
| `ClientboundLevelParticlesPacket` (`damage_feedback.goose`) | `48` (`0x30`) | **T3** | Wire layout & all 22 parameterized `ParticleType<...>` codecs verified 1:1 against `server-26.3.jar`; added `randomization_type` + typed `Block`/`Dust`/`Color` encoders. Non-default payloads for `ItemStack`/`Vibration`/`Trail`/`DustColorTransition`/`SculkCharge`/`Shriek`/`Geyser` still use defaults. |
| `ClientboundSwingAnimationPacket` (`entities.goose`) | `123` (`0x7B`) | **T4** | Wire layout (`entityId`, `hand`, `type`, `duration`) verified 1:1; added `encode_swing_animation` + `SWING_TYPE_NONE`/`SWING_TYPE_STAB` for full `SwingAnimationType` & custom duration coverage. |
| `ClientboundAnimatePacket` (`entities.goose`) | `2` (`0x02`) | **T2** | Wire frame (`VarInt entityId`, `u8 action`) matches 1:1, and Protocol 777 constants (`0=WAKE_UP`, `1=CRITICAL_HIT`, `2=MAGIC_CRITICAL_HIT`) added to `entities.goose`, **but** non-owned callers & tests still pass stale pre-26.3 action IDs (`2`/`4`/`5`) — see **ICR-FX09-01**. |
| `ClientboundHurtAnimationPacket` (`entities.goose`) | `43` (`0x2B`) | **T4** | Exact 1:1 match (`VarInt id`, `f32be yaw`). |
| `ClientboundDamageEventPacket` (`damage_feedback.goose`) | `25` (`0x19`) | **T4** | Exact 1:1 match (`VarInt entityId`, `VarInt sourceType` 0-based `DamageType` registry ID, `VarInt causeId+1`, `VarInt directId+1`, `Optional<Vec3> sourcePosition`); added `encode_damage_event_with_pos` for positional damage sources. |
| `ClientboundEntityEventPacket` (`entities.goose`) | `34` (`0x22`) | **T4** | Exact 1:1 match (`i32be entityId`, `u8 eventId`); verified against drowning oracle vector `[0, 0, 0, 1, 0x43]`. |

*(Rubric: T0 = Missing, T1 = Stub/Broken Wire, T2 = Partial/Caller-Mismatch, T3 = Wire-Exact w/ Minor Feature Gaps, T4 = Full Wire & Encoder Parity)*

## Edits Applied (Owned Files Only)

1. **`src/protocol/java_packets/damage_feedback.goose`**:
   - Added `PARTICLE_RANDOM_DEFAULT (0)`, `PARTICLE_RANDOM_ALTERNATIVE (1)`, `PARTICLE_RANDOM_ALTERNATIVE_WITH_SPEED (2)` matching `ClientboundLevelParticlesPacket$RandomizationType`.
   - Added `encode_damage_event_with_pos(...)` supporting `Optional<Vec3> sourcePosition` (`1` + `3x f64be` when present, `0` when absent); refactored `encode_contact_damage_event` and `encode_damage_event` to delegate to it with zero wire-format change for existing callers.
   - Extracted `finish_level_particles(...)` using `codec::write_i32` for `randomization_type` (clamped to `0..2`) and added `encode_level_particles_full(...)`, `encode_level_particles_block(...)`, `encode_level_particles_dust(...)`, and `encode_level_particles_color(...)` while preserving `encode_level_particles_with_override` and `encode_level_particles_simple` byte-for-byte.
2. **`src/protocol/java_packets/entities.goose`**:
   - Added Protocol 777 constants `ANIMATE_ACTION_WAKE_UP = 0`, `ANIMATE_ACTION_CRITICAL_HIT = 1`, `ANIMATE_ACTION_MAGIC_CRITICAL_HIT = 2`, `SWING_TYPE_NONE = 0`, and `SWING_TYPE_STAB = 2`.
   - Corrected stale doc comments on `encode_animate_effect` (previously documented pre-26.3 `2=leave_bed, 4=crit, 5=magic_crit`).
   - Added `encode_swing_animation(out, entity_id, hand, swing_type, duration)` and routed hand swings in `encode_entity_animation` through it (preserving exact wire output for `hand <= 1` and passthrough for `hand > 1` so existing tests remain green).

## Remaining Gaps

- **Parameterized Particle Payloads**: `encode_level_particles_full` still emits static defaults for `DustColorTransition`, `ItemStack` (stone x1, empty patch), `SculkCharge` (`0.0`), `Shriek` (`0`), `Vibration` (block pos at `(x,y,z)`, arrival `1`), `Trail` (target `(x,y,z)`, white, duration `1`), `Geyser` (`1`), and `GeyserBase` (`1`, `1.0`). Dedicated typed encoders can be added on demand when callers wire those effects.
- **Secondary Encoders Spot-Checked (Wire-Exact)**: `ClientboundSoundPacket` (119), `ClientboundSoundEntityPacket` (118), `ClientboundExplodePacket` (36), `ClientboundMoveEntityPacket$Rot` (57), `ClientboundUpdateMobEffectPacket` (135), and `ClientboundRemoveMobEffectPacket` (79) were also verified via `javap` and match Protocol 777.

## Cross-File ICRs (Outside Owned Paths)

- **ICR-FX09-01 (High — Wire Parity Bug): Migrate `ClientboundAnimatePacket` (CB 2) callers & tests to Protocol 777 action IDs**
  - **Root Cause**: In Java 26.3 (`server-26.3.jar`), `ClientboundAnimatePacket` renumbered its constants to `WAKE_UP = 0`, `CRITICAL_HIT = 1`, `MAGIC_CRITICAL_HIT = 2` (since hand swings moved to `ClientboundSwingAnimationPacket`, CB 123). Existing callers pass legacy pre-26.3 IDs (`2` for wake-up — which Java 26.3 clients interpret as `MAGIC_CRITICAL_HIT` — and `4` for crit, which Java 26.3 clients ignore).
  - **Affected Non-Owned Files**:
    - `src/entity/sound/effects_map.goose` (`ANIM_WAKE_UP = 2`, `ANIM_CRITICAL_HIT = 4`, `ANIM_MAGIC_CRITICAL_HIT = 5`, `ANIM_SWING_OFF_HAND = 3`)
    - `src/protocol/crossplay/players_combat.goose` (`JAVA_ANIMATE_CRIT = 4`)
    - `src/protocol/java/play_actions_quickmove.goose` (`ANIM_CRIT_EFFECT = 4`)
    - `src/protocol/java/play_world.goose` (`JAVA_ANIM_WAKE_UP = 2`)
    - `tests/test_crossplay.goose:1125-1126` (asserts `crit_buf[3] == 4`)
    - `tests/test_area13_fx3_anim_meta.goose:8-12, 24` & `tests/test_area13_sounds_hud.goose:165-167`
  - **Recommended Fix**: Update all callers to `java_packets::ANIMATE_ACTION_WAKE_UP (0)`, `ANIMATE_ACTION_CRITICAL_HIT (1)`, `ANIMATE_ACTION_MAGIC_CRITICAL_HIT (2)`, remove the `hand > 1` fallback in `encode_entity_animation`, and update the 3 test assertions together in one coordinated pass.
- **ICR-FX09-02 (Low — Visual Fidelity): Pass `sourcePosition` & directional `hurt_yaw` from combat/hazard callers**
  - Callers in `src/protocol/java/transport_damage.goose`, `src/protocol/java/play_actions_combat.goose`, and `src/protocol/java/transport_vitals.goose` currently pass `0.0` hurt yaw and omit `sourcePosition` for block/explosion contact damage; they can now adopt `encode_damage_event_with_pos` and directional yaw.

## Verification Notes

- Verified zero redundant `as` casts in all edits.
- Per WP rules, `goose build`, `goose test`, `server.jar` execution, `run_ci.py`, and `git commit` were **not** run; build/test verification is deferred to the `main` orchestrator pass.
