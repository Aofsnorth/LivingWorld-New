# VP-PL10: Player Types & Java Entity Metadata Wire Parity Audit

**Owned paths:** `src/entity/player/types.goose`, `src/protocol/java_packets/entity_meta.goose`, `docs/work/VP-PL10.md`  
**Target parity:** Vanilla Java `26.3` (Protocol `777`, static `javap` audit of `.cache/mc-26.3/versions/26.3/server-26.3.jar` and `.cache/mc-26.3/generated/reports/{registries,packets}.json`)  
**Scope:** EntityData indices, serializer IDs, player skin/pose/absorption/air/frozen/flags bitmasks, mob metadata indices, and wire encoding bounds.

---

## 1. Audit Findings (`file:line`)

### 1.1 Verified Exact Matches Against Vanilla Java 26.3
- **Status effect registry (`src/entity/player/types.goose:25-68`):** All 40 effects (`EFFECT_SPEED = 1` through `EFFECT_BREATH_OF_THE_NAUTILUS = 40`, `protocol_id = id - 1`) match `registries.json` `minecraft:mob_effect` (`40` entries, `0..39`).
- **Golden armor item IDs (`types.goose:84-87`):** `1088..1091` match `registries.json` `minecraft:golden_{helmet,chestplate,leggings,boots}`.
- **EntityDataSerializer IDs (read-only `constants.goose:33-41`):** Verified against `EntityDataSerializers.<clinit>` `registerSerializer` order: `BYTE=0`, `INT=1`, `LONG=2`, `FLOAT=3`, `ITEM_STACK=7`, `BOOLEAN=8`, `PARTICLES=17`, `POSE=20`, `HUMANOID_ARM=42`.
- **Player EntityData hierarchy (`Entity` -> `LivingEntity` -> `Avatar` -> `Player`):**
  - `Entity`: `0=DATA_SHARED_FLAGS_ID (BYTE)`, `1=DATA_AIR_SUPPLY_ID (INT)`, `6=DATA_POSE (POSE)`, `7=DATA_TICKS_FROZEN (INT)`.
  - `LivingEntity`: `9=DATA_HEALTH_ID (FLOAT)`, `10=DATA_EFFECT_PARTICLES (PARTICLES)`.
  - `Avatar`: `15=DATA_PLAYER_MAIN_HAND (HUMANOID_ARM=42, 0=LEFT, 1=RIGHT)`, `16=DATA_PLAYER_MODE_CUSTOMISATION (BYTE, PlayerModelPart bits 0..6 = 0x7F)`.
  - `Player`: `17=DATA_PLAYER_ABSORPTION_ID (FLOAT)`.
- **Packets & attributes (`packets.json`, `registries.json`):** `set_entity_data=101`, `set_equipment=104`, `set_held_slot=107`, `update_attributes=134`; attribute IDs (`1, 3, 8, 13, 15, 16, 20, 23, 26, 30`) and `EquipmentSlot` ordinals (`0..7`) match 1:1.
- **Non-AgeableMob species indices (`entity_meta.goose:233-284`):** `AgeableMob.DATA_BABY_ID=16`, `Zombie.DATA_BABY_ID=16` (`ZombifiedPiglin extends Zombie`), `AbstractCubeMob/Slime.ID_SIZE=16`, `Creeper.DATA_SWELL_DIR=16` & `DATA_IS_IGNITED=18`, `Piglin.DATA_BABY_ID=17` (after `AbstractPiglin.DATA_IMMUNE_TO_ZOMBIFICATION=16`), `Wolf.DATA_ANGER_END_TIME=22` all match Java `26.3`.

### 1.2 Verified Discrepancies — **FIXED** in Owned Paths
1. **Missing Entity shared flags (`entity_meta.goose:16-23`):** `player_metadata_flags()` previously emitted only bits `0x01` (on fire), `0x02` (sneaking), `0x08` (sprinting), and `0x10` (swimming), omitting Vanilla `Entity` bits `0x20` (`FLAG_INVISIBLE = 5`), `0x40` (`FLAG_GLOWING = 6`), and `0x80` (`FLAG_FALL_FLYING = 7` / `p.elytra_flying`).
2. **Incomplete Player `Pose` resolution (`entity_meta.goose:29-30,60-64`):** Previously mapped only `SWIMMING (3)` and `CROUCHING (5)`. Missing `DYING (7)` when `!p.alive`, `SLEEPING (2)` when `p.sleeping`, `FALL_FLYING (1)` when `p.elytra_flying`, and the Vanilla `Player.getDesiredPose()` `!abilities.flying` guard (`p.sneaking && !p.flying`) so flying players descending with Shift stay `STANDING (0)`.
3. **Missing non-default `air_supply`, `frozen_ticks`, and `absorption` in `encode_player_metadata()` (`entity_meta.goose:26-48,51-77`):** Newly tracked/synced players who were underwater (`air_supply != 300`), freezing (`frozen_ticks > 0`), or had golden hearts (`absorption > 0.0`) omitted indices `1`, `7`, and `17`.
4. **`skin_parts` bitmask & float/slot/size wire encoding bounds (`entity_meta.goose:39,45,67,75,180-184,199-206,240-255,305-311`):**
   - `p.skin_parts` was written unmasked (bit `0x80` is unused in `PlayerModelPart`).
   - `p.health`, `p.absorption`, and `m.health` lacked non-finite/negative guards (`!is_finite(v) || v < 0.0`).
   - `encode_set_held_slot()` did not clamp `slot` to Vanilla hotbar bounds `[0, 8]`.
   - `encode_mob_metadata()` did not clamp Slime/MagmaCube `m.size` to Vanilla `[1, 127]`.
   - `encode_set_equipment()` masked `equip_slot & 0x7F` without rejecting `equip_slot > 7` (`EquipmentSlot.VALUES` has 8 entries `0..7`; `> 7` throws `IndexOutOfBoundsException` on Java 26.3 clients).
5. **`AbstractHorse` index & removed saddle flag (`entity_meta.goose:286-303`):**
   - In Java `26.3`, `AgeableMob` defines **two** accessors (`16=DATA_BABY_ID`, `17=AGE_LOCKED`), shifting `AbstractHorse.DATA_ID_FLAGS` from `17` to **`18`**.
   - `AbstractHorse` removed `FLAG_SADDLE (0x04)` in favor of `EquipmentSlot.SADDLE (slot 7)` (verified via `javap -constants`: only `FLAG_TAME=2`, `FLAG_BRED=8`, `FLAG_EATING=16`, `FLAG_STANDING=32`, `FLAG_OPEN_MOUTH=64`).

### 1.3 Verified Discrepancies Outside Owned Paths (Pinned by Unowned Files/Tests)
- **`AgeableMob.AGE_LOCKED` (+1 shift) affects `Sheep` and `TamableAnimal` (`constants.goose:26-28`, `tests/test_area08_mobs.goose:1487-1503`):**
  - Because `AgeableMob` defines `16=DATA_BABY_ID` and `17=AGE_LOCKED`, `Sheep.DATA_WOOL_ID` is index **`18`** (not `17`) and `TamableAnimal.DATA_FLAGS_ID` is index **`18`** (not `17`, with `DATA_OWNERUUID_ID = 19` and `Wolf` at `20, 21, 22`).
  - Left `encode_mob_metadata()` using `META_INDEX_SHEEP_WOOL` and `META_INDEX_TAMEABLE_FLAGS` so unowned `tests/test_area08_mobs.goose:1488,1495,1501` continue to pass until updated together (see `ICR-VP-PL10-01`).

---

## 2. Fixes Made

1. **`src/entity/player/types.goose`**
   - Added canonical Vanilla Java 26.3 constants (`types.goose:93-111`): `MIN_AIR_SUPPLY = -20`, `MAX_FROZEN_TICKS = 140`, `SKIN_PART_*` (`0x01..0x40`), `SKIN_PARTS_MASK = 0x7F`, `MAIN_HAND_LEFT = 0`, `MAIN_HAND_RIGHT = 1`.
   - Updated `Player` defaults (`types.goose:250-251`) to reference `SKIN_PARTS_MASK` and `MAIN_HAND_RIGHT` (same default values `0x7F` and `1`).
2. **`src/protocol/java_packets/entity_meta.goose`**
   - Added local Java 26.3 constants (`entity_meta.goose:17-25,332`): `ENTITY_FLAG_INVISIBLE (0x20)`, `ENTITY_FLAG_GLOWING (0x40)`, `ENTITY_FLAG_FALL_FLYING (0x80)`, `POSE_FALL_FLYING (1)`, `POSE_SLEEPING (2)`, `POSE_DYING (7)`, `META_INDEX_TICKS_FROZEN (7)`, `META_INDEX_HORSE_FLAGS_26_3 (18)`.
   - Added `sanitize_nonneg_f32()` (`:27-30`) and `player_metadata_pose()` (`:44-51`) matching `Player.getDesiredPose()` priority order.
   - Extended `player_metadata_flags()` (`:32-41`) with `EFFECT_INVISIBILITY`, `EFFECT_GLOWING`, and `elytra_flying`.
   - Updated `encode_player_metadata()` (`:55-97`) and `encode_respawn_player_metadata()` (`:100-134`) to emit clamped non-default `air_supply` (`[-20, 300]`), `frozen_ticks` (`[0, 140]`), sanitized `health`/`absorption`, `player_metadata_pose(p)`, and masked `skin_parts & SKIN_PARTS_MASK` while remaining byte-identical for default/respawned players.
   - Clamped `encode_set_held_slot()` (`:228-235`) to `[0, 8]`, Slime/MagmaCube size (`:299-304`) to `[1, 127]`, sanitized `encode_mob_health_metadata()`/`:252` and `encode_mob_metadata()`/`:290`, fixed `encode_horse_metadata()` (`:334-350`) to index `18` without deprecated `0x04` saddle flag, and guarded `encode_set_equipment()` (`:352-358`) against `equip_slot > EQUIP_SLOT_SADDLE (7)`.

---

## 3. Inter-Component Requests (ICRs — Outside Owned Paths)

- **`ICR-VP-PL10-01` (HIGH — `AgeableMob.AGE_LOCKED` +1 index shift in `constants.goose` & `test_area08_mobs.goose`):**
  - Update `src/protocol/java_packets/constants.goose:26-28` from `17` to `18` for `META_INDEX_HORSE_FLAGS`, `META_INDEX_SHEEP_WOOL`, and `META_INDEX_TAMEABLE_FLAGS`, remove deprecated `HORSE_FLAG_SADDLED` (`constants.goose:49`), and update `tests/test_area08_mobs.goose:1488,1495,1501` expected index byte from `17` to `18`. Once updated, `entity_meta.goose` can replace local `META_INDEX_HORSE_FLAGS_26_3` with `META_INDEX_HORSE_FLAGS`.
- **`ICR-VP-PL10-02` (LOW — Promote shared flag/pose/frozen constants into `constants.goose`):**
  - Move `ENTITY_FLAG_INVISIBLE`, `ENTITY_FLAG_GLOWING`, `ENTITY_FLAG_FALL_FLYING`, `POSE_FALL_FLYING`, `POSE_SLEEPING`, `POSE_DYING`, and `META_INDEX_TICKS_FROZEN` from `entity_meta.goose:17-25` into `src/protocol/java_packets/constants.goose` so `damage_feedback.goose` and other encoders share one SSoT.

---

## 4. Verification

### Executed (Static Only — `goose build`/`goose run`/`server.jar` prohibited in subagent)
- `javap` static bytecode audit against `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`Entity`, `LivingEntity`, `Avatar`, `Player`, `Pose`, `HumanoidArm`, `PlayerModelPart`, `EquipmentSlot`, `EntityDataSerializers`, `AgeableMob`, `Sheep`, `TamableAnimal`, `Wolf`, `AbstractHorse`, `AbstractCubeMob`, `Creeper`, `AbstractPiglin`, `Piglin`, `Zombie`, `ZombifiedPiglin`, `ClientboundSetEntityDataPacket`, `ClientboundSetEquipmentPacket`, `ClientboundUpdateAttributesPacket`, `ClientboundSetHeldSlotPacket`).
- `python tools/cli/check_deps.py`: **PASS** — scanned `439` `.goose` files (`2348` internal import edges), `0` layer/edition/`lw.build` violations, `0` import cycles.
- `git diff --stat`: verified edits touch only owned paths (`src/entity/player/types.goose`, `src/protocol/java_packets/entity_meta.goose`, `docs/work/VP-PL10.md`).

### Verification Needed (Integration / Build Gate)
1. Run `goose build` and full test suite (`tests/test_crossplay.goose`, `tests/test_area14_crossplay.goose`, `tests/test_area08_mobs.goose`, `tests/test_area10_player.goose`, `tests/test_vanilla_parity.goose`).
2. Add unit coverage for `player_metadata_flags` (`INVISIBLE=0x20`, `GLOWING=0x40`, `FALL_FLYING=0x80`), `player_metadata_pose` (`SLEEPING=2`, `FALL_FLYING=1`, `DYING=7`, `sneaking && flying -> STANDING=0`), `encode_player_metadata` non-default `air_supply`/`frozen_ticks`/`absorption`/`skin_parts & 0x7F`, `encode_horse_metadata` index `18`, and `encode_set_held_slot`/`encode_set_equipment` bounds clamping.
