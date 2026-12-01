# XT2: Cross-Edition Entity Translation (`S8-8`)

- **Branch**: `wp/s8-xt2-entities` (from `main` @ `836d04f`)
- **Worktree**: `.cache/worktrees/s8-xt2-entities`
- **Scope**: Java `26.3` (Protocol `777`) <-> Bedrock `26.66` (Protocol `2225`) cross-edition entity metadata, poses, equipment, attributes, motion, combat, and vehicle synchronization.

## 1. Cross-Edition Entity Audit & Fixes

| Domain | Java `26.3` (`777`) | Bedrock `26.66` (`2225`) | Changes Made |
| :--- | :--- | :--- | :--- |
| **Metadata & Poses** | `CB_PLAY_ENTITY_META` (`flags`, `POSE_STANDING=0` / `POSE_SWIMMING=3` / `POSE_CROUCHING=5`, `health`, `main_hand`, `skin_parts`) | `PK_SET_ACTOR_DATA` (`0x27`: `flags` bitmask `OnFire=0`, `Sneaking=1`, `Sprinting=3`, `Breathing=35`, `HasCollision=48`, `HasGravity=49`, `Swimming=57`; `Height=1.8/1.5/0.6`) | Added `translate_player_pose_java`, `translate_player_height_bedrock`, and symmetric `encode_player_metadata_crossplay` in `src/protocol/crossplay/players.goose`. |
| **Equipment & Durability** | `CB_PLAY_SET_EQUIPMENT` (slots `0..5`: mainhand, offhand, boots, leggings, chestplate, helmet) | `PK_MOB_EQUIPMENT` (`0x1F`, window `0` mainhand / `119` offhand) + `PK_MOB_ARMOUR_EQUIPMENT` (`0x20`, 5 slots) | Upgraded Java -> Bedrock spawn & live held/offhand equipment relays in `src/protocol/crossplay/players.goose` to use `bedrock_packets::encode_mob_equipment_damaged` so durability Damage NBT syncs across editions. |
| **Attributes & Mob Effects** | `CB_PLAY_SET_EXPERIENCE`, `CB_PLAY_UPDATE_MOB_EFFECT` (0-based registry IDs), `CB_PLAY_REMOVE_MOB_EFFECT` | `PK_UPDATE_ATTRIBUTES` (`0x1D`, XP level/progress), `PK_MOB_EFFECT` (`0x1C`, 1-based IDs, `1=Add`/`3=Remove`) | Added `java_effect_to_bedrock` (mapping `0..22 -> 1..23`, `24->24`, `27->27`, `28->26`, `30->28`, `31->29`, `32->30`, skipping Java-only `glowing=23`, `luck=25`, `unluck=26`, `dolphins_grace=29`), `encode_mob_effect_crossplay`, `encode_remove_mob_effect_crossplay`, `broadcast_mob_effect_crossplay`, `broadcast_remove_mob_effect_crossplay`, and immediate XP attribute sync on orb pickup in `sync_drops` (`src/protocol/crossplay/entities.goose`). |
| **Motion** | `CB_PLAY_SET_ENTITY_MOTION` (`lpVec3`) | `PK_SET_ACTOR_MOTION` (`0x28`, `3x f32le` + `Tick`) | Added symmetric `encode_entity_motion_crossplay` in `src/protocol/crossplay/entities.goose`. |
| **Combat Feedback** | `CB_PLAY_HURT_ANIM`, `CB_PLAY_ENTITY_EVENT` (`3=Death`, `29=ShieldBlock`), `CB_PLAY_ANIMATE` (`4=Crit`) | `PK_ACTOR_EVENT` (`2=HURT`, `3=DEATH`), `PK_ANIMATE` (`4=CriticalHit`), `PK_PLAY_SOUND` (`item.shield.block`) | Verified Bedrock `AnimatePacketPayload_Action.json` (`CriticalHit=4`) and `ActorEvent.json` (`HURT=2`, `DEATH=3`); added symmetric `encode_combat_feedback_crossplay` in `src/protocol/crossplay/players.goose`. |
| **Vehicle Sync** | `CB_PLAY_SET_PASSENGERS` (`vehicle_id`, `rider_id` / `0`) | `PK_SET_ACTOR_LINK` (`0x29`, `1=Rider` / `0=Remove`) | Added symmetric `encode_vehicle_link_crossplay` in `src/protocol/crossplay/entities.goose` and wired `sync_minecarts` to use it. |

## 2. Difftest-First Evidence

1. Added wire-level crossplay entity difftests to `tests/test_area14_crossplay.goose` first:
   - `test_xt2_player_metadata_and_poses`
   - `test_xt2_mob_effects_and_attributes`
   - `test_xt2_motion_combat_and_vehicles`
2. Ran `goose check tests/test_area14_crossplay.goose` -> failed as expected on missing `translate_player_pose_java`, `java_effect_to_bedrock`, and `encode_entity_motion_crossplay`.
3. Implemented all XT2 translations in `src/protocol/crossplay/{entities,players}.goose` and verified `[PASS] test_area14_crossplay`.

## 3. Mandatory 5-Gate Verification Status

All 5 gates executed in `.cache/worktrees/s8-xt2-entities` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_XT2\goose_home`:
1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, plus standalone `goose run tests/test_area14_crossplay.goose` — **PASS**)
5. `goose build -o livingworld.exe livingworld.goose` — **PASS** (binary deleted after verification; not committed)

## 4. Interface Change Requests (Outside Owned Paths)

1. **`src/protocol/java_packets/entities.goose` (Medium Priority)**: Add a `encode_mob_metadata(out, m)` helper so `crossplay::sync_mobs` can emit Java `SetEntityData` when a mob's `on_fire` or Creeper `ignited` flag transitions (currently Bedrock receives `encode_set_actor_data_mob` while Java lacks a mob metadata updater).
2. **`src/protocol/crossplay/sync.goose` (Low Priority)**: Reuse `crossplay::encode_vehicle_link_crossplay` for boat mount/dismount relay in `flush_cross_edition_events`.

## 5. Open Blockers

- Live cross-edition Java 26.3 <-> BDS 1.26.66.1 retail client parity capture remains blocked on an authenticated Bedrock test account per `docs/BEDROCK_LOGIN_EVIDENCE.md`.
