# VP-CI08: Vanilla Java 26.3 Item Drops & XP Orb Parity Audit

**Scope**: `src/entity/drops/store.goose`, `src/entity/drops/physics.goose`  
**Status**: Audited; report written. (`goose build` / `goose run` / `server.jar` not executed per rules.)

---

## 1. Audit Findings

### A. Item Entity & XP Orb Physics — **PARITY MATCH (WITH MINOR SIMPLIFICATIONS)**
- **Gravity, Drag, Friction, Hitbox**:
  - `DROP_GRAVITY = 0.04` (`src/entity/drops/store.goose:34`), `ORB_GRAVITY = 0.03` (`store.goose:35`), `AIR_DRAG = 0.98` (`store.goose:36`), `GROUND_FRICTION = 0.6` (`store.goose:37`), `DROP_HEIGHT = 0.25` (`store.goose:31`), `ORB_HEIGHT = 0.5` (`store.goose:32`) all match Vanilla Java 26.3 `ItemEntity` / `ExperienceOrb`.
  - `tick_physics` (`src/entity/drops/physics.goose:107-176`) and `tick_world` (`physics.goose:297-359`) apply gravity before Y integration, then `AIR_DRAG` (`0.98`) and `GROUND_FRICTION` (`0.6`, yielding `0.588` on ground), matching Vanilla tick order.
  - Player throw arc in `spawn_from_player_dim` (`store.goose:260-280`) uses `0.3` look-vector speed + `0.1` upward `vy`, matching Vanilla `Player.drop()`.
- **Minor simplifications noted**:
  - `GROUND_FRICTION` is a constant `0.6` rather than per-block slipperiness (e.g. ice/slime).
  - `tick_world` (`physics.goose:363-413`) does not apply fire/lava/cactus damage to `XPOrb`s.

### B. Pickup Delay (10t / 40t) — **PARITY MATCH**
- `DEFAULT_PICKUP_DELAY = 10` (`src/entity/drops/store.goose:24`) is applied on block/loot drops (`spawn_dim` at `store.goose:225`) and XP orbs (`spawn_xp_dim` at `store.goose:329`, `spawn_xp_split_dim` at `store.goose:368`).
- `PLAYER_THROW_DELAY = 40` (`store.goose:25`) is applied on player-thrown items (`spawn_from_player_dim` at `store.goose:277`).
- Both `tick_physics` (`physics.goose:117, 184`) and `tick_world` (`physics.goose:302, 366`) decrement `pickup_delay` by 1 per tick; `find_pickup_index_dim` (`physics.goose:462`) and `tick_orbs_for_player_dim` (`physics.goose:506`) block pickup while `pickup_delay > 0`.

### C. Merging — **ITEM MERGING MATCH / ORB MERGING PARTIAL**
- **Item drops**:
  - `MERGE_RADIUS_SQ = 0.25` (0.5 blocks squared, `store.goose:27`).
  - `spawn_dim` (`store.goose:196-213`) and `merge_nearby_drops` (`physics.goose:70-103`) merge compatible stacks (`item_id`, `durability`, `potion_id`, same `dim`) up to `max_stack`, taking `min(age_ticks)` and `max(pickup_delay)`, and marking emptied stacks `alive = false, despawn_notified = false`.
- **XP orbs**:
  - `spawn_xp_dim` (`store.goose:311-320`) merges into nearby orbs within `0.5` blocks up to `MAX_XP_ORB_VALUE = 32767` (`store.goose:22`), whereas `spawn_xp_split_dim` (`store.goose:350-374`) spawns Vanilla-split orbs without pre-merging.
  - `merge_nearby_orbs` (`physics.goose:418-443`) is defined but not invoked by `tick_physics` or `tick_world` (calling it unconditionally would collapse `spawn_xp_split_dim` orbs since it sums any nearby orbs without Vanilla's same-value / count-40 check).

### D. Despawn (6000t) — **PARITY MATCH**
- `DESPAWN_TICKS = 6000` (`src/entity/drops/store.goose:23`).
- Both items and XP orbs despawn at `age_ticks >= DESPAWN_TICKS` or `y < VOID_Y (-64.0)` in `tick_physics` (`physics.goose:118, 185`) and `tick_world` (`physics.goose:303, 367`).

### E. Fire / Lava Immunity (Netherite) — **PARITY MATCH (INSTANT DESTROY FOR NON-IMMUNE)**
- `apply_fire_damage` (`physics.goose:57-65`) and `tick_world` (`physics.goose:308-312`) check `item::is_fire_resistant(item_id)` so Netherite items and Ancient Debris survive fire/lava while `netherite_upgrade_smithing_template` and non-netherite items are destroyed.
- Minor difference: `tick_world` destroys non-fire-resistant items immediately on the first tick in fire/lava rather than tracking Vanilla's 5-HP `ItemEntity` health (`1` damage/tick).

---

## 2. Fixes Made
- No code edits were required in `src/entity/drops/store.goose` or `src/entity/drops/physics.goose`; core constants and mechanics match Vanilla Java 26.3, and changing `merge_nearby_orbs` or adding `ItemEntity` HP fields was avoided to preserve `spawn_xp_split_dim` and existing `DropEntity` struct layout.

## 3. Verification Needs
- Run `tests/test_area07_items.goose` and `tests/test_area07_it456_drops_food.goose` when `goose` build/test execution is permitted.
