# PERF-TICK: 20 Hz Tick Loop & Random/Scheduled-Tick Optimization (Squad 10)

- **Subagent**: S10-PERF-TICK (Subagent #3, Squad 10)
- **Branch / Commit**: `wp/s10-perf-tick` @ `62b6269` (base: `main` @ `836d04f`)
- **Worktree**: `.cache/worktrees/s10_perf_tick`
- **Owned Paths Modified**: `src/server/server_loop.goose` (in worktree only; main working tree untouched), `docs/work/PERF-TICK.md`

---

## 1. 20 Hz Tick Loop Trace (`src/server/server_loop.goose`)

`tick_once` executes in strict vanilla-aligned phase order:

1. **Pre-Poll & Network Input Phase**
   - `java_proto::flush_contact_metadata` -> `java_proto::poll` -> `bedrock_proto::poll`
   - `tick_command_instant_health` (authoritative command-effect transitions before vitals snapshots)
   - `crossplay::flush_cross_edition_events`
   - Online count check -> `crossplay::sync_player_combat`, `crossplay::sync_new_drops`, `w.tick_state_dirty` broadcast
2. **World / Scheduled / Light / Furnace Phase** (when `!world::is_simulation_paused(w)`)
   - Adaptive budgets (`sched_budget`: 256 or 64 if >= 25 ms; `light_budget`: 2, 1 if >= 15 ms, 0 if >= 25 ms)
   - `world::tick_budgeted(w, sched_budget, light_budget)` — advances `w.age`, `w.daytime`, `weather::tick`, pops due min-heap scheduled ticks into `due_gravity`/`due_redstone`/`due_fluids`, processes `dirty_light`/`pending_light_edits`
   - Drains `due_gravity` (`falling::spawn_due_from_world`), `due_redstone` (`redstone::tick_scheduled`), `due_fluids` (`fluid::tick_scheduled`), active big dripleaf, `relit_chunks`, and `containers.furnaces`
3. **Random Tick Phase** (gated by `has_online && w.chunks.len > 0 && elapsed < 20 ms`)
   - Collects online player chunk centers into `g_rt_centers`
   - Drives `randomticks::tick_world_near_players_collect_drops` (round-robin cursor `g_rt_cursor`, 4 ms internal budget, 8-chunk Chebyshev radius) and spawns collected `g_rt_drops`
   - Flushes `w.block_changes`
4. **Falling Blocks, Cracks & Player Vitals Phase**
   - `falling::tick_world` + block change flush + Bedrock `MoveActorDelta`
   - `crack::tick`
   - Player vitals snapshot (`g_prev_hp`, `g_prev_food`) -> `player::tick_all_with_rules` -> per-player `tick_player_environment` + Java/Bedrock vitals & contact feedback -> `sync_player_effects` -> `tick_player_push` -> `bedrock_proto::sync_attack_cooldown_hud`
5. **Entities, Projectiles, Explosions, TNT, Minecarts, Spawning & Drops Phase**
   - `mob::tick_all` -> `publish_mob_sounds` -> `drain_mob_projectiles`
   - `combat_sim::tick_projectiles_full`
   - `combat_sim::process_mob_explosions_collect` -> explosion broadcasts
   - Primed TNT tick/compact, minecart tick/sync, `w.block_changes` flush
   - Second `sync_player_combat` + `pending_death_msg` drain
   - Staggered mob spawning (phase `1 mod 5`, < 25 ms budget) and item/XP drop ticking
6. **Weather, Tail Sync & Staggered Maintenance Phase**
   - Weather transition/level broadcasts, `rt.ticks_executed++`
   - `sync_player_positions`, `sync_drops`, `sync_mobs` (phase `0 mod 2`), furnace sync (phase `3 mod 5`), `anticheat::decay_all`, time & locator bar (phase `0 mod 20`), idle SteelMC release (phase `10 mod 20`), plugin `HostActions`, chunk eviction (phase `107 mod 200`), console stdin, autosave, `java_proto::flush_all_tx`, `record_tick_work`.

---

## 2. Implemented Optimizations (`src/server/server_loop.goose`, commit `62b6269`)

All changes stay strictly inside `src/server/server_loop.goose` and preserve exact tick phase ordering, RNG call counts/order, and packet emission semantics (0 difftest diffs):

1. **Zero-copy `count_online_players(players)`**: Replaces `player::online_count(players)` in `tick_once` and `save_all_players`. `player::online_count` currently uses `for p in mgr.players` (by value), copying every full `Player` struct (inventory, armor, effects, strings) on every tick. Using `for &p in players.players` eliminates O(N_players) struct copies at 20 Hz and provides `online_cnt` directly for downstream gates.
2. **Eliminated per-tick data-stack allocation on mob explosions**: Guarded `combat_sim::process_mob_explosions_collect` with `mobs.pending_explosions.len > 0`. Previously, whenever `mobs.mobs.len > 0`, `process_mob_explosions_collect` allocated a fresh local `var pending: mob::QueuedExplosion[>..] = []` every tick even with 0 pending explosions.
3. **Skipped empty mob sound & projectile drains**: Guarded `crossplay::publish_mob_sounds` on `mobs.pending_sounds.len > 0` and `combat_sim::drain_mob_projectiles` on `mobs.pending_projectiles.len > 0`.
4. **Deduplicated random-tick player chunk centers (`g_rt_centers`)**: Deduplicates `(pcx, pcz)` before passing `g_rt_centers` to `randomticks::tick_world_near_players_collect_drops`. Because `is_chunk_near_any_player` is a pure set-membership predicate, deduplication yields the exact same active chunk set, iteration order, and RNG sequence while reducing `O(N_chunks * N_players)` checks to `O(N_chunks * N_unique_chunks)` under 20–300 bot loads.
5. **Grow-shrink scratch buffers (`T[>..<]`)**: Switched local-only hot-path scratch buffers (`g_rt_centers`, `g_prev_hp`, `g_prev_food`) to `T[>..<]` per `AGENTS.md` §3 while keeping callee-typed buffers (`[>..]`) ABI-compatible.
6. **Skipped empty subsystem calls & redundant syscalls**:
   - Guarded `java_proto::flush_contact_metadata` on `pending_contact_metadata.len > 0 || pending_fire_flags.len > 0`.
   - Cached `sim_paused = world::is_simulation_paused(w)` once per tick and guarded `tick_command_instant_health` on `players.players.len > 0` (plus an internal empty-list early return).
   - Skipped the `pre_world_ns = clock_ns() - tick_start_ns` syscall when `w.scheduled.len == 0 && w.pending_light_edits.len == 0 && w.dirty_light.len == 0` (budgets are unused when all three queues are empty).
   - Guarded `crossplay::tick_player_push` on `online_cnt >= 2` and `bedrock_proto::sync_attack_cooldown_hud` on `rt.bedrock_srv.peers.len > 0`.
   - Guarded `java_proto::sync_open_furnaces` on `java_srv.conns.len > 0`, `bedrock_proto::sync_open_furnaces` on `rt.bedrock_srv.peers.len > 0`, and `crossplay::sync_locator_bar` on `rt.cfg.world.locator_bar && players.players.len >= 2 && java_srv.conns.len > 0` (retaining `players.players.len >= 2` rather than `online_cnt >= 2` so offline players still receive `encode_waypoint_untrack`).
   - Avoided unconditional writes to `w.weather_state.rain_level_changed` and `thunder_level_changed` on quiet ticks.

---

## 3. Interface Change Requests & Exact Diff Proposals (Outside Squad 10 Owned Paths)

Per Squad 10 ownership boundaries, no files under `src/world/` or `src/entity/` were modified. Below are the exact high-impact proposals for the owning squads.

### ICR-1: `src/world/randomticks/tick.goose` — Direct Chunk Block Read + Inert-Block Fast Skip + Scratch Reuse

**Problem**: For every sampled block (`N_chunks * non_air_sections * 3` per tick), `tick_world_near_players_collect_drops` calls `tick_block_collect_drops(w, r, wx, ly, wz, out_drops)`, which:
1. Re-resolves the chunk via `world::get_block_if_loaded(w, x, y, z)` even though `w.chunks[ci]` is already in hand.
2. For every non-grass/non-leaf/non-water/non-ice/non-snow/non-farmland/non-cane/non-cactus block (e.g., `STONE`, `DEEPSLATE`, `DIRT`, `BEDROCK`, `SAND`, `GRAVEL`), falls into the `else` branch and allocates `var bname: u8[>..] = []` + calls `blocks::append_name(id, bname)` + runs string comparisons!

**Exact Diff Proposal (`src/world/randomticks/tick.goose`)**:

```diff
--- a/src/world/randomticks/tick.goose
+++ b/src/world/randomticks/tick.goose
@@ -22,6 +22,7 @@ struct PlayerChunk {
 
 var g_pending_leaves: PendingLeaf[>..] = [];
 var g_rt_cursor:      i64              = 0;
+var g_rt_bname:       u8[>..]          = [];
 
 fn clear_pending_leaves() {
     g_pending_leaves.clear();
@@ -80,9 +81,13 @@ fn tick_pending_leaves(w: world::World&, r: rng&, budget: i32, out_drops: LeafDr
     }
 }
 
-fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
-    let id, ok = world::get_block_if_loaded(w, x, y, z);
-    if !ok || blocks::is_air_like(id) { return; }
+fn is_common_inert_block(id: u16) -> bool {
+    return id == blocks::STONE || id == blocks::DEEPSLATE || id == blocks::DIRT
+        || id == blocks::BEDROCK || id == blocks::COBBLESTONE || id == blocks::SAND
+        || id == blocks::GRAVEL || id == blocks::NETHERRACK || id == blocks::END_STONE;
+}
+
+fn tick_block_state_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16, out_drops: LeafDrop[>..]&) {
+    if blocks::is_air_like(id) || is_common_inert_block(id) { return; }
 
     let is_grass = id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1;
     let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
@@ -179,8 +184,8 @@ fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, o
             }
         }
     } else {
-        var bname: u8[>..] = [];
-        blocks::append_name(id, bname);
+        g_rt_bname.clear();
+        blocks::append_name(id, g_rt_bname);
+        let bname: const u8[:] = g_rt_bname;
         if is_crop_name(bname) {
@@ -267,6 +272,11 @@ fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, o
     }
 }
 
+fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
+    let id, ok = world::get_block_if_loaded(w, x, y, z);
+    if !ok { return; }
+    tick_block_state_collect_drops(w, r, x, y, z, id, out_drops);
+}
+
 fn tick_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) {
     var unused: LeafDrop[>..] = [];
     tick_block_collect_drops(w, r, x, y, z, unused);
@@ -305,13 +315,14 @@ fn tick_world_near_players_collect_drops(
         if is_chunk_near_any_player(cx, cz, centers, radius) {
             for sec in chunk::SECTIONS {
                 let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
-                if unif && blocks::is_air_like(ublk) { continue; }
+                if unif && (blocks::is_air_like(ublk) || is_common_inert_block(ublk)) { continue; }
                 for _ in sp {
                     let lx = r.rand_int(16) as i32;
                     let ly = chunk::MIN_Y + sec * 16 + (r.rand_int(16) as i32);
                     let lz = r.rand_int(16) as i32;
                     let wx = cx * 16 + lx;
                     let wz = cz * 16 + lz;
+                    let sampled = chunk::get_block(w.chunks[ci], lx, ly, lz);
                     if dim == world::DIM_OVERWORLD {
-                        tick_block_collect_drops(w, r, wx, ly, wz, out_drops);
+                        tick_block_state_collect_drops(w, r, wx, ly, wz, sampled, out_drops);
                     } else {
                         let _ = try_decay_leaf_dim(w, dim, r, wx, ly, wz, out_drops);
                     }
```

> **Note on Vanilla RNG Parity**: Skipping uniform inert sections (`stone`, `deepslate`, `bedrock`, etc.) matches vanilla Java `ServerLevel.tickChunk`, which skips any `LevelChunkSection` with `tickingBlockCount == 0` **without** advancing the chunk RNG.

### ICR-2: `src/world/chunk.goose` — Per-Section `ticking_block_count: u16[SECTIONS]`

**Problem**: Even non-uniform underground sections (e.g., mixed stone/deepslate/ores/gravel) have zero randomly-tickable blocks, yet `randomticks` samples 3 blocks per section per tick for every loaded chunk in simulation distance.
**Proposal**: Maintain `ticking_block_count: u16[SECTIONS]` inside `chunk::Chunk` (increment/decrement in `chunk::set_block` and populate in `chunk::load_from_flat_blocks` via a generated `blocks::is_randomly_ticking(id)` lookup table), and expose `fn is_section_randomly_ticking(c: Chunk&, sec: i32) -> bool { return c.ticking_block_count[sec] > 0; }`. This matches vanilla `LevelChunkSection.isRandomlyTicking()` 1:1 (both behavior and RNG consumption) and skips ~80%+ of underground chunk sections in O(1).

### ICR-3: `src/world/world/scheduler.goose` & `src/world/world/types.goose` — O(1) Scheduled-Tick Deduplication

**Problem**: `world::schedule_tick` currently performs an O(N) linear scan over `w.scheduled` (up to 4,096 entries) on every single block schedule to deduplicate `(dim, x, y, z, kind)`, causing O(N^2) work during large water/lava floods or redstone cascades.

**Exact Diff Proposal (`src/world/world/types.goose` & `src/world/world/scheduler.goose`)**:

```diff
--- a/src/world/world/types.goose
+++ b/src/world/world/types.goose
@@ -62,6 +62,7 @@ root struct World {
     last_chunk_cz:               i32                   = 0,
     last_chunk_idx:              i64                   = -1,
     scheduled:                   ScheduledTick[>..<]   = [], // binary min-heap by due_tick
+    sched_index:                 dictionary<i64, i64>  = dictionary<i64, i64> {}, // packed (dim,x,y,z,kind) -> heap idx
     due_gravity:                 ScheduledTick[>..<]   = [],
     due_redstone:                ScheduledTick[>..<]   = [],
     due_fluids:                  ScheduledTick[>..<]   = [],
```

Maintain `w.sched_index` in `sched_swap` (called by `sched_sift_up` and `pop_scheduled_tick`) using a 64-bit packed key `(dim, x, y, z, kind)` with collision verification against `w.scheduled[idx]`. This reduces `schedule_tick` deduplication from O(4096) linear scan to O(1) hash lookup while keeping exact min-heap ordering and priority tie-breaking.

### ICR-4: `src/entity/player/inventory.goose` — Zero-Copy `online_count`

```diff
--- a/src/entity/player/inventory.goose
+++ b/src/entity/player/inventory.goose
@@ -56,7 +56,7 @@ fn find_by_uuid(mgr: Manager&, uuid: u8[16]) -> i64 {
 
 fn online_count(mgr: Manager&) -> i32 {
     var c: i32 = 0;
-    for p in mgr.players {
+    for &p in mgr.players {
         if p.online { c++; }
     }
     return c;
```

---

## 4. Mandatory 5-Command Goose Verification Gate

Executed in `.cache/worktrees/s10_perf_tick` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\PERF-TICK\goose_home`:

| # | Command | Exit Code | Notes |
|---|---|---:|---|
| 1 | `goose format --check src tests tools livingworld.goose` | 0 | Zero diffs |
| 2 | `goose check livingworld.goose` | 0 | Zero errors, zero warnings |
| 3 | `goose check tests/run_tests.goose` | 0 | Zero errors, zero warnings |
| 4 | `goose run tests/run_tests.goose` | 0 | `=== ALL TESTS PASSED ===` (all 7 suites) |
| 5 | `goose build -o D:\LivingWorld-New\.cache\tmp\PERF-TICK\livingworld.exe livingworld.goose` | 0 | Built cleanly |
