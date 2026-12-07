# VP-MB10: Boat, Minecart Rail Physics & Mount Parity Audit

**Owned paths:** `src/entity/boat.goose`, `src/entity/vehicle/minecart.goose`, `src/entity/vehicle/minecart_rails.goose`, `src/entity/vehicle/mount.goose`, `docs/work/VP-MB10.md`  
**Read-only references:** `src/protocol/java/play_actions_vehicles.goose`, `src/protocol/bedrock/play_movement_riding.goose`, `src/protocol/bedrock/play_combat.goose`, `src/protocol/crossplay/entities.goose`, `src/protocol/crossplay/sync.goose`, `src/server/tick_world.goose`, `src/world/redstone/`, `tests/test_entity.goose`, `tests/test_area08_mobs.goose`, `tests/test_crossplay.goose`, `tests/test_vanilla_parity.goose`  
**Status:** Audited and patched in owned paths (`goose build` / `goose run` / `server.jar` not executed per rules).

---

## 1. Audit Findings (`file:line`)

### 1.1 Boat Friction, Buoyancy & 2-Passenger Lifecycle (`src/entity/boat.goose`)
- **Land vs. underwater friction mismatch (`boat.goose:347-362` pre-edit -> `359-407` post-edit) — FIXED:** `BOAT_FRICTION_LAND` was `0.45`, which is Vanilla `AbstractBoat.Status.UNDER_WATER` (`invFriction = 0.45F`), not default land `BlockBehaviour.Properties.friction` (`0.6F`). `minecraft:slime_block` (`0.8F`) and `air`/`cave_air`/`void_air` (`0.9F` in `Status.IN_AIR`) were also missing. Water (`0.90`), ice/packed_ice/frosted_ice (`0.98`), and blue ice (`0.989`) matched Vanilla.
- **Missing buoyancy/hitbox helpers (`boat.goose:350-431` post-edit) — FIXED:** No Vanilla `AbstractBoat.floatBoat()` constants or vertical buoyancy step existed (`bbWidth = 1.375`, `bbHeight = 0.5625`, `gravity = 0.04`, `UNDER_FLOWING_WATER = -7.0E-4`, `UNDER_WATER` buoyancy `0.01`, `IN_WATER` buoyancy `(waterLevel - y) / bbHeight` with `(vy + buoyancy * (gravity / 0.65)) * 0.75`).
- **Seat-0 dismount left seat-1 orphaned (`boat.goose:230-235` post-edit) — FIXED:** In Vanilla `Entity.removePassenger()`, removing passenger index 0 compacts the list so the second passenger becomes the driver (seat 0). Previously `dismount()` cleared `passenger_id = -1` while leaving `second_passenger_id` populated.
- **Non-finite coordinate guard (`boat.goose:257-259` post-edit) — FIXED:** `move_to()` lacked `NaN`/`Inf` rejection at the entity-store boundary.
- **Boat damage decay (`boat.goose:433-442` post-edit) — FIXED (helper added):** `Boat` had no `-1.0/tick` damage decay helper matching `AbstractBoat.tick()`.
- **2-passenger capacity & bubble column (`boat.goose:375-377, 444-512` post-edit) — PASS:** Regular boats cap at 2 passengers; chest boats cap at 1; bubble column ejects both passengers after `BOAT_BUBBLE_SINK_TICKS = 60` and emits both `ORIGIN_JAVA` and `ORIGIN_BEDROCK` `EV_DISMOUNT` events.
- **Test-constrained / unowned follow-ups (NOT modified):**
  - `boat.goose:295`: Break check uses `damage < 40.0` (breaks at `>= 40.0`) vs. Vanilla `VehicleEntity.hurtServer()` strict `> 40.0F`; preserved because `tests/test_crossplay.goose:2365-2373` explicitly asserts 4 bare-hand hits (`4 * 10.0 = 40.0`) break the boat.
  - `src/protocol/java/play_actions_vehicles.goose:110,119` and `src/protocol/bedrock/play_combat.goose:479,482` guard `bt.passenger_id <= 0` and call `boat::mount_dim` / `boat::mount` instead of `mount_passenger_dim` / `mount_passenger`, blocking 2nd-passenger boarding over the wire.
  - `src/protocol/bedrock/play_movement_riding.goose:84-90` uses fixed step speeds (`0.35` water / `0.12` land) rather than `boat_surface_friction` / `boat_step_vy`.
  - `src/server/tick_world.goose` does not invoke `boat::tick_bubble_column` or `boat::tick_damage` in the 20 Hz loop.

### 1.2 Minecart Rail Physics (`src/entity/vehicle/minecart.goose`, `src/entity/vehicle/minecart_rails.goose`)
- **Dry default rail constants (`minecart_rails.goose:14-28`) — PASS:** `MINECART_MAX_SPEED = 0.4` (`8.0 m/s` at 20 Hz), `MINECART_GRAVITY = 0.04`, `MINECART_SLOPE_ACCEL = 0.0078125` (`1/128`), `MINECART_POWERED_ACCEL = 0.06`, `MINECART_BRAKE_FACTOR = 0.5` (snap to `0` under `0.03`), `MINECART_RAIL_DRAG_EMPTY = 0.96`, `MINECART_RAIL_DRAG_RIDER = 0.997`, `MINECART_GROUND_DRAG = 0.5`, `MINECART_AIR_DRAG = 0.95`, spawn offsets `0.0625` (flat) / `0.5` (ascending).
- **Underwater / waterlogged minecart physics missing (`minecart_rails.goose:15-19`, `minecart.goose:59-62, 129-130, 234-240`) — FIXED:** Vanilla `OldMinecartBehavior` halves max speed to `4.0 m/s` (`0.2` blocks/tick), reduces slope accel to `0.005`, and reduces gravity to `0.005` in water / waterlogged rails. Previously all rails/off-rail ticks used dry constants.
- **Powered rail launch-pad kick (`minecart.goose:97-118`) — FIXED:** Previously applied the `0.02` stationary launch kick on ascending rails using `blocks::is_solid()`. Vanilla `OldMinecartBehavior.moveAlongTrack()` applies the stationary kick only on flat `EAST_WEST` and `NORTH_SOUTH` powered rails against redstone conductors (`blocks::is_redstone_solid()`).
- **Curved rail lateral drift (`minecart.goose:43-54, 194-209`) — FIXED:** Previously curved rails (`SouthEast`, `SouthWest`, `NorthWest`, `NorthEast`) only set `m.y` without projecting `(m.x, m.z)` onto the exit-vector chord.
- **Detector rail completely unimplemented (`minecart_rails.goose:206-251`, `minecart.goose:284-309, 412-455`) — FIXED:** `minecraft:detector_rail` was recognized in `is_rail_block()` only and never toggled `powered=true/false`.
- **Activator rail completely unimplemented (`minecart_rails.goose:29, 74-76, 213-224`, `minecart.goose:311-348, 403-405`) — FIXED:** `minecraft:activator_rail` was recognized in `is_rail_block()` only and never ejected riders from `Regular` carts, toggled `hopper_enabled` on `Hopper` carts, or primed the 80-tick fuse on `Tnt` carts.
- **Overworld void discard Y (`minecart_rails.goose:31-37`, `minecart.goose:409`) — FIXED:** Hardcoded `VOID_Y = -64.0` discarded Overworld carts prematurely; Vanilla `Entity.checkBelowWorld()` discards at `minY - 64` (`-128.0` Overworld, `-64.0` Nether/End).
- **Unowned / integration follow-ups (NOT modified):**
  - `src/world/redstone/` has no rail signal propagation or scheduled 20-tick `DetectorRailBlock.PRESSED_CHECK_PERIOD` (`DETECTOR_RAIL_RELEASE_TICKS = 20`) pulse hold; `tick_all` toggles `detector_rail` state immediately on entry/departure (checked against all active carts so overlapping carts hold power).
  - Primed `Tnt` minecarts now count down `tnt_fuse_ticks` from `80` to `0`, but actual explosion detonation wiring lives in `src/server/tick_world.goose` / `combat_sim`.
  - `minecart_rails.goose:580`: `MINECART_BREAK_DAMAGE` uses `>= 40.0` vs. Vanilla `> 40.0F` (consistent with `boat.goose` repo convention).
  - `src/entity/vehicle/minecart_rails.goose:536`: `nudge_from_rider` applies a flat `0.015` impulse per directional input tick instead of Vanilla's near-stationary push check (`horizontalDistanceSqr < 0.01`).

### 1.3 Mounting & Dismounting Safety Checks (`src/entity/vehicle/minecart_rails.goose`, `src/entity/vehicle/mount.goose`)
- **Missing `mount_player` guards (`minecart_rails.goose:461-488`) — FIXED:** Previously `mount_player()` did not reject `p.entity_id <= 0` or `p.sneaking` (Vanilla `isSecondaryUseActive()`), and did not release or reject an existing `p.riding_entity_id > 0` (allowing ghost double-mounts when switching vehicles on Java).
  - *Note:* Distance reach checks (`<= 42.25`) cannot be enforced inside `mount_player()` because `tests/test_entity.goose:1468-1500` (`dist^2 = 51.13`) and `tests/test_vanilla_parity.goose:3485-3554` (`dist^2 = 221`) mount from outside interaction reach; `src/protocol/java/play_actions_vehicles.goose:130` lacks the reach check that Bedrock (`src/protocol/bedrock/play_combat.goose:502`) performs (unowned file).
- **No hazard/headroom dismount check (`minecart_rails.goose:381-458, 510-533`) — FIXED:** Added `DismountHelper`-style `find_safe_dismount_pos()` and `dismount_player_safe()` (keeping existing `dismount_player(store, p)` signature intact for unowned callers) checking solid non-hazardous floor + 2-block non-solid headroom across adjacent cardinal/diagonal columns (`dy = 0, +1, -1`) then vehicle column (`dy = 0, +1, +2`), avoiding lava, fire, soul fire, campfires, magma, cactus, sweet berry bush, wither rose, and powder snow. Wired into activator-rail rider ejection (`minecart.goose:320-324`).
- **Break-eject missing `fall_distance` reset (`minecart_rails.goose:584-589`) — FIXED:** `attack_minecart()` now sets `p.fall_distance = 0.0` on rider ejection, matching `dismount_player()`.
- **Mob mount helpers (`src/entity/vehicle/mount.goose`) — PARTIAL FIX / VERIFIED:**
  - `horse_jump_scale()` (`mount.goose:24-28`): Matches Vanilla `AbstractHorse.onPlayerJump` (`>= 90 -> 1.0`, else `0.4 + 0.4 * charge / 90.0`). Note unowned `src/protocol/java/play_actions_vehicles.goose:271` uses a linear `0.4 + 0.6 * (boost / 100.0)` formula instead of calling `horse_jump_scale()`.
  - `trigger_stick_boost()` (`mount.goose:31-37`): Exact `140..980` tick range (`random.nextInt(841) + 140`).
  - `tick_stick_boost()` (`mount.goose:42-49`): Preserved flat `1.15` return value because `tests/test_area08_mobs.goose:1299` asserts `tick_stick_boost(mt) == 1.15` (Vanilla `ItemBasedSteering.boostFactor()` is `1.0 + 1.15 * sin(elapsed / total * PI)`). Added `boost_total = 0` cleanup on expiry.
  - `STRIDER_WARM_SPEED = 0.175` matches `vanilla_registry.goose:633`; `STRIDER_COLD_SPEED = 0.096` (~`0.175 * 0.55`) was kept unchanged pending oracle check against Vanilla `Strider.getRiddenSpeed()` (`0.66F` suffocating modifier).
  - Added missing `tick_camel_dash()`, lava guard in `trigger_camel_dash()`, and rider-capacity guards `can_mount_rider()`, `mount_rider()`, `dismount_rider()` (`mount.goose:58-86`).

---

## 2. Fixes Made

| File | Change |
|---|---|
| `src/entity/boat.goose` | Promoted `second_passenger_id` to `passenger_id` on seat-0 dismount (`230-235`); added non-finite guard to `move_to` (`258`); fixed `BOAT_FRICTION_LAND` `0.45 -> 0.60`, added `BOAT_FRICTION_UNDERWATER = 0.45`, `BOAT_FRICTION_SLIME = 0.80`, `BOAT_FRICTION_AIR = 0.90`, `BoatStatus`, `max_passengers`, `boat_status_friction`, `boat_step_vy`, and `tick_damage` (`350-442`). |
| `src/entity/vehicle/minecart_rails.goose` | Added water constants (`0.2`, `0.005`), `MINECART_TNT_FUSE_TICKS = 80`, `DETECTOR_RAIL_RELEASE_TICKS = 20`, `void_y_for_dim()` (`14-37`); added `Minecart` fields for hopper/TNT/detector tracking (`74-81`); added `str_find_sub`, `is_detector_rail_state`, `is_activator_rail_state`, `is_rail_powered`, `set_rail_powered_state` (`189-251`); added `is_hazard_dismount_block`, `is_safe_dismount_column`, `find_safe_dismount_pos`, `dismount_player_safe` (`381-458, 510-533`); hardened `mount_player` (`entity_id <= 0`, `sneaking`, prior vehicle release/rejection, `461-488`); reset `fall_distance` in `attack_minecart` (`588`). |
| `src/entity/vehicle/minecart.goose` | Added `snap_to_curve_chord` and applied it to all 4 curve shapes (`43-54, 194-209`); applied waterlogged/underwater max speed, slope accel, and gravity (`59-62, 129-130, 234-240`); restricted stationary powered-rail launch kick to flat `EastWest`/`NorthSouth` with `blocks::is_redstone_solid` (`97-118`); implemented `detector_rail` occupancy toggling & multi-cart-safe release via `pending_release` (`284-309, 353-367, 412-455`); implemented `activator_rail` actions for `Regular`, `Hopper`, and `Tnt` carts (`311-348, 403-405`) plus TNT fuse countdown (`374-376`); switched void check to `void_y_for_dim(m.dim)` (`409`). |
| `src/entity/vehicle/mount.goose` | Cleared `boost_total` when boost expires (`45-47`); blocked `trigger_camel_dash` while `in_lava` (`59`); added `tick_camel_dash`, `can_mount_rider`, `mount_rider`, `dismount_rider` (`65-86`). |

---

## 3. Verification Needs

- **Build & existing tests** (not run per rules):
  - `tests/test_entity.goose` (`test_minecart_rail_placement_physics_mount_and_break`)
  - `tests/test_area08_mobs.goose` (`test_mb12_mb13_loot_predicates_boats_and_mounts`, `test_wired_piglin_wolf_boat_parity`)
  - `tests/test_crossplay.goose` (`test_boats_board_steer_dismount_break_crossplay`)
  - `tests/test_vanilla_parity.goose` (multi-dim minecart & boat isolation assertions)
  - `tools/cli/check_deps.py` (`python3` was unavailable on PATH during this turn; no new module imports were added in any edited file).
- **Recommended new unit tests (for test owner):**
  - Boat: `boat_surface_friction` for land (`0.60`), `slime_block` (`0.80`), `air` (`0.90`); `boat_step_vy` across `InWater`/`UnderWater`/`UnderFlowingWater`/`OnLand`; seat-0 dismount promoting `second_passenger_id` to `passenger_id`.
  - Minecart: waterlogged rail capping speed at `0.2` (4 m/s); flat vs. ascending powered-rail launch against opaque vs. glass blocks; curved-rail chord centering; `detector_rail` toggling `powered=true` on entry, holding when 2 carts overlap, and clearing on exit/break; `activator_rail` ejecting rider to safe column (`Regular`), toggling `hopper_enabled` (`Hopper`), priming 80-tick fuse (`Tnt`); Overworld cart surviving `y = -100` and despawning below `-128`.
  - Mount/Dismount: `mount_player` rejecting `sneaking = true` and switching carts cleanly without ghost occupancy; `find_safe_dismount_pos` skipping lava/fire/suffocating columns; `tick_camel_dash` and rider capacity guards.
- **Static checks performed:** Verified balanced `{}`, `()`, `[]` (`0` delta) and line counts well under the 2,000-line cap (`boat.goose`: 512, `minecart.goose`: 523, `minecart_rails.goose`: 621, `mount.goose`: 86) via `awk`.
