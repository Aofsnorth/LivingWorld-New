# VP-PL02: Server Movement Validation, Player Hitboxes, Entity Pushing & Cramming Parity Audit

**Owned paths:** `src/gameplay/anticheat/checks.goose`, `src/gameplay/anticheat/engine.goose`, `src/gameplay/anticheat/types.goose`, `src/entity/spatial_push.goose`, `docs/work/VP-PL02.md`  
**Read-only references:** `src/gameplay/anticheat.goose`, `src/entity/spatial.goose`, `src/entity/spatial_grid.goose`, `src/protocol/java/play_world_move.goose`, `src/protocol/bedrock/play_movement.goose`, `src/protocol/crossplay/sync_player_state.goose`, `src/entity/player/{types,vitals,vitals_combat,vitals_damage,vitals_env,vitals_spawn}.goose`, `src/entity/mob/{brain,physics}.goose`, `src/command/state/gamerule.goose`, `src/server/server_loop.goose`  
**Target:** Vanilla Java 26.3 (`ServerGamePacketListenerImpl`, `Player.POSES` / `EntityDimensions`, `LivingEntity.pushEntities`, `Entity.push`, `GameRules.RULE_MAX_ENTITY_CRAMMING`).

---

## 1. Audit Findings (`file:line`)

### 1.1 Server Movement Validation (`src/gameplay/anticheat/**`)
- **"Moved too quickly!" (`100.0` / `300.0` blocks²/packet):**
  - `src/gameplay/anticheat/checks.goose:20-55` (pre-edit): `inspect_speed_scaled` computed only horizontal speed `sqrt(dx*dx + dz*dz) / ev.dt`, allowing pure vertical teleports (`dx == 0, dz == 0`, arbitrary `dy`) to pass with zero violation.
  - `src/gameplay/anticheat/engine.goose:350-357` (pre-edit): `check_player_move_dt` fast path checked only `dx*dx + dz*dz < max_dist*max_dist`, likewise bypassing vertical displacement checks.
  - `src/gameplay/anticheat/types.goose:21-37` (pre-edit): lacked constants for Vanilla's `100.0` (standard), `300.0` (elytra `isFallFlying()`), `100.0` (vehicle), and `deltaPackets` clamp (`[1, 5]`); `WALK_SPEED = 4.3` / `SPRINT_SPEED = 5.6` were rounded vs Vanilla `4.317` / `5.612` b/s.
  - **Unowned caller note:** `src/protocol/java/play_world_move.goose:325-341` checks single-packet 3D `dist_sq <= 100.0` (`300.0` elytra), but does not subtract expected `deltaMovement` squared or scale by clamped `deltaPackets` (`1..5`); `src/protocol/bedrock/play_movement.goose:183` has no pre-check and relied solely on `check_player_move_dt_dim`.
- **"Moved wrongly!" (`0.0625` = `0.25²` blocks²):**
  - No `0.0625` threshold constant or post-collision residual inspector existed anywhere in `src/gameplay/anticheat/**` or protocol movement handlers.
  - Note: in Vanilla `ServerGamePacketListenerImpl.handleMovePlayer`, `residual_dy` is zeroed before `dx*dx + dy*dy + dz*dz > 0.0625` (whereas `handleMoveVehicle` checks full 3D residual).
- **Floating kick (`80` ticks = `4.0`s):**
  - `src/gameplay/anticheat/types.goose:36`: `MAX_AIR_TICKS = 80` matches Vanilla `aboveGroundTickCount > 80` (kicks on the 81st floating tick).
  - `src/gameplay/anticheat/engine.goose:247` (pre-edit): `check_movement` reset `air_ticks` only when `on_ground || dy < -0.05` instead of Vanilla's `dy < -0.03125` (`-1/32` b/t, `clientIsFloating = dy >= -0.03125D`), falsely counting legitimate slow descents in `[-0.05, -0.03125)` as floating.
  - **Unowned caller note:** neither `check_movement` nor any `air_ticks` kick loop is wired in `play_world_move.goose`, `play_movement.goose`, or `server_loop.goose`, so floating kicks do not currently fire at runtime.
- **Duplicate guard & hardcoded eye height (`engine.goose`):**
  - `src/gameplay/anticheat/engine.goose:447-448` (pre-edit): exact duplicate line `if p_dim != t_dim && (!g_engine.cfg.enabled || exempt) { return false; }` in `check_player_attack_dim`.
  - `src/gameplay/anticheat/engine.goose:489,508` (pre-edit): `check_player_block_reach` and `check_player_block_reach_dim` hardcoded `py + 1.62` (standing eye height) instead of accepting pose-specific eye height.
- **Reach AABB vs point-to-center (`checks.goose:61-91`, read-only note):**
  - `REACH_MAX = 3.0`, `REACH_TOL = 1.0` (`limit = 4.0`) matches Vanilla `entity_interaction_range (3.0) + 1.0` server padding, but `inspect_reach` checks eye-to-point distance rather than eye-to-nearest-AABB-point (retained to preserve existing API/tests; wide/tall mobs may need AABB queries via an ICR).

### 1.2 Player Hitbox Dimensions (Standing `0.6x1.8`, Sneak `0.6x1.5`, Swim/Crawl `0.6x0.6`)
- `src/entity/spatial_push.goose:25` (pre-edit): `PUSH_VERTICAL = 1.0` did not match standing player height (`1.8`), causing missed pushes when vertical separation was in `[1.0, 1.8)` and false pushes for swimming/crawling players (`0.6`) separated by `[0.6, 1.0)`.
- `src/entity/spatial_push.goose:29-38,194` (pre-edit): `Body` had no `height` field and hardcoded `abs(by - bodies[j].y) < 1.8` regardless of entity height.
- `src/entity/spatial_push.goose:57-65,315,379-387` (pre-edit): `PushPlayerCompact` omitted pose height (`1.8` standing, `1.5` sneaking, `0.6` swimming/crawling/elytra, `0.2` sleeping).
- **Unowned codebase references:**
  - Consistent pose heights (`0.2` sleep / `0.6` swim+elytra / `1.5` sneak / `1.8` stand) and eye heights (`0.2` / `0.4` / `1.27` / `1.62`) exist in `vitals_env.goose:196,246` and `vitals_damage.goose:393`.
  - Discrepancies outside owned paths: `vitals_env.goose:25` and `vitals_damage.goose:162,333` omit `p.elytra_flying` (`0.6`) and `p.sleeping` (`0.2`); `src/entity/combat_sim/explosions_core.goose:366` and `projectiles.goose:104,175,399` omit `p.swimming`/`p.elytra_flying` (`0.6`); `vitals_env.goose:36,244`, `vitals.goose:135`, and `vitals_combat.goose:403,424` hardcode `1.62`; `player::Player` (`src/entity/player/types.goose`) has no separate `crawling` or `spin_attack` flag (crawling must set `p.swimming` as in Vanilla `Pose.SWIMMING`).

### 1.3 Entity Pushing & Cramming (`maxEntityCramming = 24`)
- **Gamerule & damage type (unowned — PASS):** `src/command/state/gamerule.goose:36,89,137,259,321` defaults `max_entity_cramming = 24`; `cramming` damage type (ID `4`, `"death.attack.cramming"`, armor-bypassing) is registered in `damage_types.goose:31,89`, `vitals_combat.goose:175`, `gameplay/combat/types.goose:127`, and `transport_damage.goose:101,153`.
- **Entity cramming logic (MISSING in `spatial_push.goose`):** No `DEFAULT_MAX_ENTITY_CRAMMING` (`24`), `CRAMMING_DAMAGE` (`6.0` HP), `CRAMMING_CHANCE_DENOM` (`4`), AABB overlap counting, or cramming damage predicate existed.
- **Climbing exclusion missing (`spatial_push.goose:375-376`, pre-edit):** `resolve_player_pushes_with_scratch` did not skip `p.climbing` (`LivingEntity.isPushable()` returns `false` on ladders/vines in Vanilla).
- **Same-ID exact-overlap & tiny-body bugs (`spatial_push.goose:200-208`, pre-edit):** When `bid == bjd`, both `ox_i` and `ox_j` evaluated to `+0.01`, pushing both bodies in the same direction instead of apart; when `min_d <= 0.01`, `(min_d - 0.01)` turned negative (attraction).
- **Single-body stale buffer (`spatial_push.goose:237`, pre-edit):** `resolve_pushes_with_scratch` returned early for `n == 1` without zeroing `bodies[0].push_x`/`push_z`.
- **Non-blocking architectural notes:**
  - `resolve_pushes_csr` retains the linear spring position nudge `(min_d - d) * 0.25 / d` inside `d2 < min_d * min_d` because `mob/brain.goose:519` calls `try_nudge_xz` directly on position rather than adding `Entity.push` velocity (`0.05` impulse, already implemented in `vitals_damage.goose:513-526`).
  - `CELL_SIZE = 2.0` with a 3×3 neighborhood covers all pairs with `r_a + r_b <= 2.0`; entities wider than `2.0` (e.g. Ghast `4.0`, Ender Dragon `16.0`, Giant `3.6`, size-4 Slime `2.08`) can span beyond adjacent cells.
  - `PUSH_TICK_HZ = 10` (`spatial_push.goose:24`) is retained as an unused legacy constant; Vanilla pushes at `20` Hz inside `LivingEntity.aiStep()`.

---

## 2. Fixes Made (Owned Paths Only)

1. **`src/gameplay/anticheat/types.goose`**
   - Lines `21-22`: Updated `WALK_SPEED = 4.317` and `SPRINT_SPEED = 5.612` to Vanilla Java 26.3 exact ground speeds.
   - Lines `40-59`: Added Vanilla movement validation constants (`MOVED_TOO_QUICKLY_MAX_SQ = 100.0`, `MOVED_TOO_QUICKLY_ELYTRA_SQ = 300.0`, `MOVED_TOO_QUICKLY_VEHICLE_SQ = 100.0`, `MOVED_TOO_QUICKLY_MAX_PACKETS = 5`, `MOVED_WRONGLY_THRESHOLD_SQ = 0.0625`, `FLOATING_DY_THRESHOLD = -0.03125`, `MAX_VEHICLE_AIR_TICKS = 80`) and player pose hitbox/eye constants (`PLAYER_WIDTH = 0.6`, `PLAYER_WIDTH_SLEEPING = 0.2`, `PLAYER_HEIGHT_STANDING = 1.8`, `PLAYER_HEIGHT_SNEAKING = 1.5`, `PLAYER_HEIGHT_SWIMMING = 0.6`, `PLAYER_HEIGHT_SLEEPING = 0.2`, `PLAYER_EYE_STANDING = 1.62`, `PLAYER_EYE_SNEAKING = 1.27`, `PLAYER_EYE_SWIMMING = 0.4`, `PLAYER_EYE_SLEEPING = 0.2`).
   - Line `136`: Added `elytra_flying: bool = false` (defaulted) to `PlayerCtx`.
   - Lines `269-282`: Added pure `player_hitbox_dims` and `player_eye_height` pose helpers.

2. **`src/gameplay/anticheat/checks.goose`**
   - Lines `48-73`: Preserved exact horizontal `speed > limit` check/scoring in `inspect_speed_scaled`, and added per-tick 3D `"moved too quickly"` enforcement (`pt_dist_sq > 100.0`, or `300.0` when `ctx.elytra_flying`) so pure vertical teleports cannot pass with zero violation (terminal fall velocity `-3.92` b/t gives `pt_dist_sq = 15.37 << 100.0`, no false positives even across 1.0s lag spikes).
   - Lines `80-139`: Added pure Vanilla inspectors `inspect_moved_too_quickly` (with expected delta subtraction and `[1, 5]` packet clamp) and `inspect_moved_wrongly` (`0.0625` blocks² threshold).

3. **`src/gameplay/anticheat/engine.goose`**
   - Line `247`: Fixed `check_movement` floating descent threshold from `dy < -0.05` to `dy < FLOATING_DY_THRESHOLD` (`-0.03125`).
   - Lines `261-279`: Added `check_floating_tick(prof, dy, exempt, allow_flight, has_support_around)` matching Vanilla's 80-tick kick (`air_ticks > 80` -> `false` on tick 81).
   - Lines `374-383`: Updated `check_player_move_dt` fast path to also require `h_dist_sq + dy * dy < MOVED_TOO_QUICKLY_MAX_SQ * ticks * ticks`, preventing pure vertical teleports from skipping `inspect_speed_scaled`.
   - Line `472`: Removed exact duplicate cross-dimension guard line in `check_player_attack_dim`.
   - Lines `515-552`: Replaced hardcoded `1.62` with `PLAYER_EYE_STANDING` and added pose-aware `check_player_block_reach_dim_eye` (delegated to by `check_player_block_reach_dim`).

4. **`src/entity/spatial_push.goose`**
   - Lines `23-36`: Fixed `PUSH_VERTICAL` from `1.0` to `1.8`; added Vanilla player hitbox constants (`0.6`, `1.8`, `1.5`, `0.6`, `0.2`) and entity cramming constants (`DEFAULT_MAX_ENTITY_CRAMMING = 24`, `CRAMMING_DAMAGE = 6.0`, `CRAMMING_CHANCE_DENOM = 4`).
   - Lines `38-49, 66-76`: Added defaulted `height: f64 = 1.8` and `overlaps: i32 = 0` to `Body`, and defaulted `height: f64 = 1.8` to `PushPlayerCompact`.
   - Lines `151-155, 185-257`: In `resolve_pushes_csr`, reset `overlaps = 0` in Pass 1; replaced hardcoded `abs(by - bj.y) < 1.8` with per-body vertical AABB overlap (`by < bj.y + bj.height && bj.y < by + bh`); counted symmetric horizontal+vertical AABB `overlaps` (saturating at `i32::MAX`) for entity cramming; fixed `bid == bjd` same-direction push bug (`bid <= bjd`) and guarded `min_d > 0.01` against attraction on tiny bodies.
   - Lines `265-270`: In `resolve_pushes_with_scratch`, zeroed `bodies[0].{push_x, push_z, overlaps}` when `n == 1`.
   - Lines `274-293`: Added `player_pose_height`, `should_apply_cramming`, and `cramming_damage` pure helpers (`overlap_count >= max_cramming && max_cramming > 0 && rand_mod4 == 0` -> `6.0` HP).
   - Lines `344, 369-378`: In `resolve_player_pushes_csr`, switched to per-player vertical AABB overlap using `compact[i].height` and consistent `a_eid <= compact[j].entity_id` tie-break.
   - Lines `433-444`: In `resolve_player_pushes_with_scratch`, excluded `p.climbing` (ladders/vines) and populated `height` via `player_pose_height`.

---

## 3. Follow-Up ICRs (Unowned Files)

- **ICR-PL02-01 (`src/protocol/java/play_world_move.goose`, `src/protocol/bedrock/play_movement.goose`, `src/server/server_loop.goose`):** Wire `anticheat::inspect_moved_too_quickly` (with clamped `deltaPackets` & expected `deltaMovement`), post-collision `anticheat::inspect_moved_wrongly`, and `anticheat::check_floating_tick` (disconnecting with `multiplayer.disconnect.flying` when `> 80` ticks, exempting creative/spectator/flying/elytra/levitation/sleeping/riding/climbing/blocks-around).
- **ICR-PL02-02 (`src/protocol/{java,bedrock}/play_*` combat & block handlers):** Pass `anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping)` into `check_player_block_reach_dim_eye` and attack reach checks.
- **ICR-PL02-03 (`src/entity/mob/brain.goose:515`, `src/server/server_loop.goose`):** Pass `height: bh` when constructing `spatial::Body` and apply `spatial::cramming_damage(body.overlaps, command::g_gamerules.max_entity_cramming, rng_mod4)` as `"cramming"` damage (6.0 HP, armor-bypassing) to non-passenger pushable mobs and survival/adventure players.
- **ICR-PL02-04 (`src/entity/player/vitals_{env,damage}.goose`, `src/entity/combat_sim/{explosions_core,projectiles}.goose`, `src/protocol/crossplay/sync_player_state.goose`):** Reuse unified pose hitbox height (`0.6x1.8` / `0.6x1.5` / `0.6x0.6` / `0.2x0.2`) and eye height (`1.62` / `1.27` / `0.4` / `0.2`) everywhere.

---

## 4. Verification Needs

- **Not executed (per mission rules):** `goose build`, `goose run`, and `server.jar` were **not** run.
- **Static check completed:** Verified balanced delimiters (`unclosed=[]`), file line counts (`284`, `264`, `553`, `546`), and strict owned-path diff via Python script and `git diff`.
- **Integration/unit tests to run in the verification phase:**
  1. Existing suites: `tests/test_gameplay.goose` (`test_anticheat`), `tests/test_entity.goose`, `tests/test_crossplay.goose`, `tests/test_mirror_coverage.goose`, `tests/test_vanilla_parity.goose`, `tests/test_area08_mobs.goose`, `tests/test_area10_player.goose`.
  2. New targeted assertions to add during test phase:
     - Pure vertical teleport (`dx=0, dz=0, dy=15.0, dt=0.05`) rejected by both `inspect_speed_scaled` and `check_player_move_dt`, while terminal fall (`dy=-78.4, dt=1.0`) passes.
     - `inspect_moved_too_quickly` (`100.0` normal / `300.0` elytra, expected velocity subtraction, packet clamp `1..5`) and `inspect_moved_wrongly` (`0.0625` boundary).
     - `check_movement` & `check_floating_tick` (`dy = -0.04` resets `air_ticks`; `dy = -0.03` increments and returns `false` on tick 81).
     - `resolve_pushes` vertical AABB overlap, `overlaps` counting at `23` vs `24` (25 total) with `cramming_damage(..., 24, 0) == 6.0` and `cramming_damage(..., 0, 0) == 0.0`, `bid == bjd` separation, `min_d <= 0.01` no-attraction, and `n == 1` reset.
     - `resolve_player_pushes` pose heights (`1.8` stand, `1.5` sneak, `0.6` swim/elytra) and `p.climbing` exclusion.
