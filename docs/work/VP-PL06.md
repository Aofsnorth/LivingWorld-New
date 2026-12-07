# VP-PL06: Death/Respawn Flow, Bed/Anchor Resolution, and Spawn State Parity Audit

**Owned paths:** `src/protocol/java/respawn.goose`, `src/entity/player/vitals_spawn.goose`, `docs/work/VP-PL06.md`  
**Target parity:** Vanilla Java `26.3` (Protocol `777`, DataVersion `5023`)  
**Scope:** Death-to-respawn transition, `keepInventory`, `immediate_respawn`, bed and respawn anchor validation/fallback, state reset (`HP=20`, `food=20`, `sat=5.0`, `air=300`, `fire=-20/0`, effects cleared), spawn invulnerability, and spawn protection.

---

## 1. Audit Findings (`file:line`)

### 1.1 State Reset on Respawn, Sleep, and Gamemode Transitions (`src/entity/player/vitals_spawn.goose`) — **FIXED**
- **Baseline resets verified (`vitals_spawn.goose:151-214`)**: `clear_effects(p)`, `health = p.max_health` (`20.0`), `hunger_state = hunger::HungerState {}` (`food = 20`, `saturation = 5.0`), `air_supply = MAX_AIR_SUPPLY` (`300`), `fire_ticks = cleared_fire_ticks_for()` (`-20` Java / `0` Bedrock per `types.goose:452-453`), `frozen_ticks = 0`, `suffocation_ticks = 0`, `fall_distance = 0.0`, `death_ticks = 0`, `invuln_ticks = 20` (pinned by `tests/test_area10_player.goose:1238`).
- **Stale fields leaking across death/respawn (fixed)**: `respawn()` previously omitted `p.flying = p.gamemode == 3` (leaving Creative players stuck `flying = true` server-side while `encode_player_abilities` sends non-flying `0x0D`), `p.riding_entity_id = -1`, queued combat/knockback/push fields (`pending_kb*`, `kb_grace_ticks`, `pending_crit`, `pending_shield_block`, `pending_swing`, `push_v*`, `swing_saved_attack_ticks`, `swing_saved_tick`), and per-entity damage tables (`freeze_cd_clear`, `last_hurt_clear`).
- **Sleep re-entry & posture cleanup (fixed, `vitals_spawn.goose:28-61`)**: `start_sleep()` lacked an `if p.sleeping` guard (allowing repeated `times_slept_in_straw_bed` increments while already sleeping) and did not clear `sprinting`, `sneaking`, or `riding_entity_id` when entering sleep.
- **Spectator transition posture cleanup (fixed, `vitals_spawn.goose:111-149`)**: `set_player_gamemode(p, 3)` did not clear `sprinting`, `sneaking`, `swimming`, `climbing`, or `riding_entity_id`. Retained `p.fire_ticks = 0` per `tests/test_area10_player.goose:1214`.

### 1.2 Bed & Respawn Anchor Resolution and Fallback (`src/entity/player/vitals_spawn.goose`, `src/protocol/java/respawn.goose`) — **FIXED**
- **Coordinate/dimension validation (fixed, `vitals_spawn.goose:216-245`)**: `respawn_target_dim()` and `respawn_at_spawn_or_bed()` previously trusted arbitrary `respawn_dim` and non-finite/out-of-range `respawn_x/y/z` values.
- **Live block resolution & charge consumption (fixed, `vitals_spawn.goose:247-417`, `respawn.goose:41-44,140-154`)**: Previously `begin_player_respawn()` never inspected the stored bed/anchor block, never decremented Nether respawn anchor charges, never scanned for safe stand-up offsets, never sent `GAME_EVENT_NO_RESPAWN_BLOCK_AVAILABLE (0)`, and skipped `world::safe_respawn_y` whenever `p.has_respawn_point` was `true`.
- **Non-bed/non-anchor compatibility**: Because `Player` lacks `respawn_forced: bool` in unowned `src/entity/player/types.goose`, blocks that are neither a bed nor a respawn anchor preserve the stored respawn coords so `/spawnpoint` and cross-dim tests (`tests/test_crossplay.goose:4532-4541`) remain intact (tracked in `ICR-VP-PL06-03`).

### 1.3 Java Protocol Respawn Sequence (`src/protocol/java/respawn.goose`) — **FIXED**
- **Oracle-pinned invariants preserved (`tools/difftest/respawn_lifecycle_fixture.py`, `docs/work/PL6.md`)**:
  - Kept `data_kept = 0` (`KEEP_NOTHING`) on death respawn, `p.motion_y = 0.0` (matching `c.tracked_motion = [0.0; 3]`), and the double `encode_set_default_spawn_dim` emission (Vanilla `PlayerList.respawn` + `sendLevelInfo`).
  - Zero extra packets are emitted on the default clear-weather, default-border, no-respawn-point path (`o_own_seq == c_own_seq` preserved).
- **Missing bounds guards (fixed, `respawn.goose:36,199-202`)**: Added `c.player_idx` bounds validation at entry to both `begin_player_respawn()` and `sync_player_respawn()`.
- **Same-dimension window/drag leak (fixed, `respawn.goose:59-61`)**: `c.open_window_id = 0` previously ran only when `old_dim != target_dim`; now resets `open_window_id`, `drag_active`, and `drag_slots` on every respawn.
- **Stale effect/absorption sync cache (fixed, `respawn.goose:46-48`)**: Cleared `p.synced_effect_mask`, `p.synced_absorption`, and `p.synced_max_absorption` after `data_kept = 0` respawn so `sync_player_state.goose` does not emit redundant `RemoveMobEffect` packets.
- **World border & Overworld weather resync (fixed, `respawn.goose:91-121`)**: Uses `command::g_worldborder` when non-default (applying `0.125` Nether center scale and `warning_time * 20` ticks, clamped against `i32` overflow) while staying byte-identical to `encode_default_border()` at defaults; re-sends `encode_weather()` in Overworld only when `w.weather_state.phase != weather::Phase.Clear`.
- **Observer pairing equipment (fixed, `respawn.goose:175-194`)**: `encode_respawn_pairing()` previously sent only mainhand (slot `0`), omitting non-empty offhand (`slot 1` via `player::offhand_item`) and armor (`slots 2..5`). Empty slots emit zero packets.

### 1.4 Cross-File Gaps Outside Owned Paths — **OPEN (ICRs below)**
- `keep_inventory` (`src/command/state/gamerule.goose:21`), `immediate_respawn` (`gamerule.goose:38`), `respawn_radius` (`gamerule.goose:135`), and `is_protected_spawn_block()` (`src/gameplay/permission/engine.goose:166`) are all defined outside owned paths and currently have **0 callers** across `src/protocol/java/` (and `src/` for the gamerules).

---

## 2. Fixes Made

1. **`src/entity/player/vitals_spawn.goose`**
   - Added explicit `import entity.player.vitals_combat;` (same DAG pattern as `src/entity/player/vitals.goose:19`; zero new cross-layer imports).
   - `start_sleep()` (`:28-61`): reject when `p.sleeping` is already `true`; clear `sprinting`, `sneaking`, `riding_entity_id = -1` when entering sleep.
   - `set_player_gamemode()` (`:111-149`): clear `sprinting`, `sneaking`, `swimming`, `climbing`, `riding_entity_id = -1` on Spectator (`new_gm == 3`).
   - `respawn()` (`:151-214`): reset `flying = p.gamemode == 3`, `riding_entity_id = -1`, `pending_kb*`, `kb_grace_ticks`, `pending_crit`, `pending_shield_block`, `pending_swing`, `push_v*`, `swing_saved_attack_ticks`, `swing_saved_tick`, and invoke `freeze_cd_clear(p.entity_id)` + `last_hurt_clear(p.entity_id)`.
   - `is_valid_respawn_dim()` / `has_valid_respawn_coords()` (`:216-229`): validate dimension in `{Overworld, Nether, End}`, finiteness (`is_finite`), and Vanilla coordinate bounds (`|x|,|z| <= 3e7`, `|y| <= 2e7`). Wired into `respawn_target_dim()` and `respawn_at_spawn_or_bed()` (`:231-245`, clearing invalid `has_respawn_point`).
   - Added cached respawn anchor state lookup via `blocks::id_by_state_str("minecraft:respawn_anchor[charges=0..4]")` (`:247-277`), Vanilla 24-offset + top stand-up scanner `find_respawn_stand_up_dim()` (`:281-321`), `RespawnResolution` (`:323-334`), and `resolve_respawn_point()` (`:342-417`):
     - Nether anchor with `charges` in `1..4` and safe stand-up spot: decrements `charges` via `world::set_block_dim`, flags `anchor_depleted = true`, keeps `has_respawn_point = true` when dropping `1 -> 0` until the next death (Vanilla behavior).
     - Non-Nether anchor, `charges == 0`, or obstructed anchor: clears `has_respawn_point`, sets `missing_block = true`, falls back to Overworld `safe_respawn_y`.
     - Overworld non-`straw_bed` bed with safe stand-up spot: respawns at resolved spot; wrong-dim, `straw_bed`, or obstructed bed clears `has_respawn_point`, sets `missing_block = true`, and falls back to Overworld world spawn.
2. **`src/protocol/java/respawn.goose`**
   - Added `import world.weather;` and `import command.command;` (matching `src/protocol/java/handshake.goose:22`; 0 DAG cycles).
   - Added `c.player_idx` bounds guards in `begin_player_respawn()` (`:36`) and `sync_player_respawn()` (`:199-202`).
   - Replaced inline spawn lookup with `player::resolve_respawn_point(p, w, sx, sy, sz)` + `player::respawn(p, rinfo.x, rinfo.y, rinfo.z)` (`:41-44`).
   - Cleared `p.synced_effect_mask`, `p.synced_absorption`, `p.synced_max_absorption` (`:46-48`) and unconditionally cleared `c.open_window_id`, `c.drag_active`, `c.drag_slots` (`:59-61`).
   - Emitted custom `command::g_worldborder` when non-default (`0.125` Nether scale, `warning_time * 20` ticks, clamped) and `encode_default_border()` at defaults (`:91-114`).
   - Re-sent `encode_weather()` on Overworld respawn during active rain/thunder (`:119-121`) and `encode_game_event(owner, 0, 0.0)` when `rinfo.missing_block` is `true` (`:122-124`).
   - Broadcast `encode_block_update` + `minecraft:block.respawn_anchor.deplete` (`SoundSource.BLOCKS = 4`) via `broadcast_play_dim()` when `rinfo.anchor_depleted` (`:140-154`).
   - Extended `encode_respawn_pairing()` (`:175-194`) to include non-empty offhand (`slot 1`) and armor (`slots 2..5`).

---

## 3. Inter-Component Requests (ICRs — Outside Owned Paths)

- **`ICR-VP-PL06-01` (CRITICAL — `keepInventory` & Death Drops/XP):** `command::g_gamerules.keep_inventory` (`src/command/state/gamerule.goose:21`, default `false`) has zero readers in `src/`. On death (`src/entity/player/effects.goose:152`, `src/server/tick_players.goose:266-286`, `src/protocol/java/transport_damage.goose:258`), when `keep_inventory == false`, drop non-`vanishing_curse` inventory items, spawn death XP orbs (`min(level * 7, 100)`), and clear inventory + XP. Do not wipe items inside `begin_player_respawn()` because Vanilla drops at death time and `begin_player_respawn` has no `drop_store`.
- **`ICR-VP-PL06-02` (HIGH — `immediate_respawn` gamerule):** `command::g_gamerules.immediate_respawn` (`src/command/state/gamerule.goose:38`) has zero readers. Wire `enableRespawnScreen` in `encode_login_play_dim()` (`src/protocol/java_packets/play_state.goose:127`, currently hardcoded `1`) and broadcast `GAME_EVENT_IMMEDIATE_RESPAWN (11)` on `/gamerule` updates (`src/command/handlers/world.goose`).
- **`ICR-VP-PL06-03` (HIGH — `Player.respawn_forced`, `respawn_angle`, `respawn_radius`):** Add `respawn_forced: bool` and `respawn_angle: f32` to `Player` (`src/entity/player/types.goose:294-306`), persistence, bed/anchor handlers (`play_world_interact.goose:450`), and `/spawnpoint` (`src/command/handlers/player_inv.goose:550`) so `resolve_respawn_point()` can distinguish a **broken** bed/anchor (should clear + send `game_event(0)` + fall back) from forced `/spawnpoint`. Also apply `respawn_radius` (`gamerule.goose:135`) during Overworld world-spawn selection.
- **`ICR-VP-PL06-04` (MEDIUM — Spawn Invulnerability `60t` vs `20t` & Spawn Protection):** `vitals_spawn.goose:201` sets `p.invuln_ticks = 20`, pinned by `tests/test_area10_player.goose:1238`. Vanilla Java `26.3` uses `ServerPlayer.spawnInvulnerableTime = 60` ticks (3.0s, separate from hurt i-frames and bypassed by `BYPASSES_INVULNERABILITY` sources such as void/`/kill`). Separately, `permission::is_protected_spawn_block()` (`src/gameplay/permission/engine.goose:166`) has zero callers in `src/protocol/java/` (wire into Java block break/place/interact handlers).
- **`ICR-VP-PL06-05` (LOW — Adjacent minor bugs):**
  - `src/protocol/java/play_world_interact.goose:302-308`: sends `"Respawn point set"` chat even when interacting with `minecraft:straw_bed`.
  - `src/protocol/java/handshake.goose:216`: passes `wb.warning_time` in seconds (`15`) instead of ticks (`* 20 = 300`) to `encode_initialize_border`.
  - `src/protocol/bedrock/play_movement.goose:421-423`: still calls non-world-aware `player::respawn_at_spawn_or_bed()`; can migrate to `player::resolve_respawn_point()`.
  - `src/protocol/java/respawn.goose:243-245`: `sync_player_respawn` re-spawns players, mobs, and item drops at `ticks_seen >= 4`, but `java_packets` has no `encode_spawn_xp_orb` helper for `drop_store.orbs`.

---

## 4. Verification

### Executed (Static Only)
- `python tools/cli/check_deps.py`: **PASS** — scanned `439` `.goose` files (`2349` internal import edges), `0` layer/edition/`lw.build` violations, `0` import cycles.
- `git diff --stat -- src/entity/player/vitals_spawn.goose src/protocol/java/respawn.goose`: verified edits touch only owned paths (`vitals_spawn.goose` +216/-4, `respawn.goose` +81/-4, plus new `docs/work/VP-PL06.md`).

### Verification Needs (Not Run in Worker Lane)
Per worker-lane policy, `goose build`, `goose run`, `goose test`, and `server.jar` were **not** executed. Run during integration verification:
1. Build & unit test suite: `tests/test_area10_player.goose` (respawn fields, `straw_bed`, gamemode transitions), `tests/test_area01_java_protocol.goose` (`SB_PLAY_CLIENT_CMD` respawn bundle), `tests/test_crossplay.goose` (multi-dimension `sync_player_respawn`).
2. Java `26.3` live oracle fixture: `tools/difftest/respawn_lifecycle_fixture.py` / `tools/difftest/test_respawn_lifecycle_fixture.py` (confirm 0-divergence default respawn sequence).
3. New targeted cases for `resolve_respawn_point()`: Nether anchor charge decrement `4->3` and `1->0` (retains `has_respawn_point` on `1->0`, falls back + emits `game_event(0)` on subsequent `0`-charge death), non-Nether anchor fallback, obstructed bed/anchor fallback, `/spawnpoint` preservation, custom `/worldborder` Nether `1/8` scaling, and active Overworld rain resync on respawn.
