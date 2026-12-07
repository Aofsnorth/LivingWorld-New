# VP-PF06: Spatial Indexing, Entity Push/Cramming, AABB Collision & Raycast/Chunk Lookup Audit

- **Work Package**: `VP-PF06` (Agent `PF06`)
- **Status**: `audited` (read-only audit; no source or test files modified; no build/run/test invoked)
- **Scope Audited** (10,793 lines across 23 files):
  - Spatial indexing & push: `src/entity/spatial.goose` (5), `src/entity/spatial_grid.goose` (168), `src/entity/spatial_push.goose` (546)
  - Player collision / AABB / cramming: `src/entity/player/vitals_env.goose` (564), `src/entity/player/vitals_damage.goose` (574), `src/entity/player/vitals_combat.goose` (650), `src/server/server_loop.goose` (309) *(note: no `src/entity/player/collision*.goose` files exist; player collision/step-up/suffocation/AABB guards live in `vitals_*.goose`)*
  - Mob physics, AI push & navigation: `src/entity/mob/physics.goose` (406), `src/entity/mob/physics_motion.goose` (527), `src/entity/mob/brain.goose` (538), `src/entity/mob/brain_goals.goose` (670), `src/entity/mob/movement.goose` (454), `src/entity/mob/targeting.goose` (454)
  - Pathfinding & LOS smoothing: `src/entity/pathfind/types.goose` (271), `src/entity/pathfind/grid.goose` (521), `src/entity/pathfind/astar.goose` (367)
  - Combat / drops / fluid raycasts & swept AABB: `src/entity/combat_sim/explosions_core.goose` (749), `src/entity/combat_sim/projectiles.goose` (738), `src/entity/drops/physics.goose` (559), `src/world/fluid_flow.goose` (443)
  - Chunk lookup hot path: `src/world/world/support_predicates.goose` (553), `src/world/world/types.goose` (226), `src/world/world/chunks.goose` (501)

---

## 1. Verified Strengths

- **Check-free CSR push solver (`src/entity/spatial_push.goose:141-257, 302-417`)**: `resolve_pushes_csr` and `resolve_player_pushes_csr` use a flat CSR layout, a 256-bit occupancy bitmask (`occ[4]`) for O(1) empty-bucket skipping, incremental prime-hash 3x3 stepping (`HASH_P1`/`HASH_P2`), symmetric `j > i` pair resolution (halving distance/sqrt work), and caller-owned scratch buffers (`PlayerPushScratch`, `mob::Store.push_bodies`/`push_next`).
- **Chunk-cached fused player environment AABB scan (`src/entity/player/vitals_env.goose:30-108, 224-305`)**: `tick_player_motion_and_environment` resolves the player's chunk once (`find_chunk_dim`) and feeds `env_get_block_fast` into a single fused AABB pass for water, lava, fire, and cactus, reusing already-fetched feet/body/eye column blocks.
- **Reusable A* scratch & binary min-heap (`src/entity/pathfind/types.goose:107-115`, `astar.goose:19-40`, `grid.goose:260-329`)**: `AStarScratch` (`g_tick_astar_sc` in `brain.goose:412`) avoids per-search heap allocations, maintains `heap_idx` for O(log N) decrease-key (`heap_sift_up`), and caps expansions (`max_nodes = 256` in `movement.goose:204`).
- **Single-entry chunk cache & EAR throttling (`world/types.goose:157-179`, `mob/brain.goose:129-134, 225-234`)**: `find_chunk_dim` caches the most recent `(dim, cx, cz) -> idx` before probing `w.chunk_index`; mobs >96b XZ skip AI/physics and mobs 32–64b / >64b throttle AI goals to 1/4 and 1/20 ticks.
- **3D DDA in explosion exposure (`explosions_core.goose:140-208`) & fast-path grounded player movement (`vitals_combat.goose:627-633`)**: `ray_unobstructed_dim` uses Amanatides-Woo DDA rather than fixed-step marching, and steady grounded player movement bypasses `touches_fall_reset_along_dim`.

---

## 2. Spatial Indexing & Entity-Entity Push / Cramming Findings

### 2.1 Unindexed O(P * (M + P)) Player Cramming Scan Every Tick — *Critical*
- **Citation**: `src/server/server_loop.goose:26-109` (`tick_player_entity_cramming`, invoked every tick at line `235`).
- **Mechanism**: Whenever `p_len + m_len - 1 >= max_cramming` (default 24, so almost always true on any populated server), the function loops over every survival/adventure player (`pi in p_len`, line `39`) and performs:
  1. A full linear scan over **all** mobs (`for mi in m_len`, lines `52-66`), calling `mob::def_by_id(m.species)` and `mob::mob_hitbox_size(m, def)` on every living same-dimension mob.
  2. A full linear scan over **all** other players (`for pj in p_len`, lines `68-85`), computing `player_pose_height` per pair.
- **Impact**: O(P * M + P^2) every tick with zero spatial pruning, even though `spatial::Body.overlaps` (`spatial_push.goose:46, 206-207`) was explicitly designed to compute overlap counts in O(N) during CSR push resolution.

### 2.2 `SpatialGrid` & `resolve_player_pushes*` Are Completely Unwired; Player->Mob Push Is O(M * P) — *High*
- **Citations**:
  - `src/entity/spatial_grid.goose:30-168` (`grid_build_bodies`, `grid_query_radius_xz`, `grid_query_aabb_xz`): **zero** production callers anywhere under `src/`.
  - `src/entity/spatial_push.goose:302-494` (`resolve_player_pushes_csr`, `resolve_player_pushes_with_scratch`, `resolve_player_pushes`): **zero** production callers outside `spatial_push.goose`.
  - `src/entity/mob/brain.goose:463-498`: Player -> Mob soft collision pushing scans all mobs (`for &m in s.mobs`) and for each mob with `nearest_player_id >= 0` scans **all** players (`for pi in pmgr.players.len`).
- **Impact**: The repo already maintains a zero-allocation CSR `SpatialGrid`, but every neighbor query (player cramming, player->mob push, projectile swept AABB, drop/orb merging, breed/follow-parent) still uses unindexed O(N^2) or O(N * P) loops.

### 2.3 Mob<->Mob Push Runs 6 Full Mob Passes + 6*M*P Distance Checks & Ignores Mob Height — *High*
- **Citation**: `src/entity/mob/brain.goose:501-536` (`tick_all` step 2).
- **Mechanism**:
  - Outer loop iterates all 3 dimensions (`for di in 3`, line `504`), even when a dimension has 0 mobs or 0 players.
  - Inside each dimension pass, it scans `s.mobs` **twice** (lines `514-520` to build `s.push_bodies`, and lines `524-534` to scatter `push_x`/`push_z` back via `try_nudge_xz`).
  - Both passes call `is_within_sim_dist_dim(pdim, m.x, m.z, pmgr)` (`brain_goals.goose:239-247`), which loops over all `pmgr.players.len`. Total cost: `6 * M * P` player distance checks per tick just to rebuild and apply the same filter twice, rather than storing the mob index (`idx`) inside `Body` (or a parallel `i32` index array) and bucketing by `m.dim` in a single pass.
  - **Correctness/Parity note**: Line `518` constructs `spatial::Body { ..., radius: bw * 0.5, dim: pdim }` without passing `height: bh`, silently defaulting every mob's vertical hitbox to `1.8` (wrong for Ghasts `4.0`, Iron Golems `2.7`, Endermen `2.9`, Spiders `0.9`, Chickens `0.7`, babies).

### 2.4 Spatial Hash Grid: Fixed 256 Buckets, Double Hashing, 3 KiB Stack Frame & Large-Mob Radius Under-Coverage — *Medium*
- **Citations**: `src/entity/spatial_push.goose:14-18, 146-175, 312-336, 513-539`; `src/entity/mob/registry_defs.goose:186`.
- **Issues**:
  1. **Severe hash aliasing at scale (`GRID_BUCKETS = 256`, line `14`)**: With 2-block cells (`CELL_SIZE = 2.0`), a 192x192 active area around a single player spans `96 * 96 = 9,216` cells mapped into only 256 buckets. At 500–2,000 mobs across multiple players, average bucket occupancy grows linearly with N and 3x3 queries inspect unrelated distant cells, degrading O(N) toward O(N^2).
  2. **Double hashing per build**: `resolve_pushes_csr` (lines `155, 169`), `resolve_player_pushes_csr` (`319, 331`), and `grid_build_bodies_csr` (`519, 531`) compute `cell_hash(cell_coord(...))` (two `floor`s + prime mul + mask) twice per entity instead of caching bucket IDs in a scratch `u16`/`u8` array (or storing `(b)` in Pass 1).
  3. **Per-call stack zero-init**: `resolve_pushes_csr` (`146-149`) and `resolve_player_pushes_csr` (`312-315`) zero-initialize `counts[256]`, `starts[256]`, `cursor[256]` (3,072 bytes + 32 bytes `occ`) on the stack every call.
  4. **3x3 neighborhood misses wide mobs**: `CELL_SIZE = 2.0` guarantees catching pairs only when `r_i + r_j <= 2.0`. A Ghast (`width = 4.0`, `radius = 2.0` at `registry_defs.goose:186`) paired with any other mob (`r_j >= 0.3`) has `min_d >= 2.3 > 2.0`, so overlapping pairs across a 2-cell boundary are missed.

### 2.5 Other Unindexed O(N^2) / O(K * (P + M)) Entity Collision & Neighbor Scans — *High*
- **Dropped Item & XP Orb Merging (`src/entity/drops/physics.goose:67-110, 419-445`)**:
  - `merge_nearby_drops` (`67-110`) runs every tick (`361`) as an O(D^2) double loop (`for i in n { while j < n { ... } }`), calling `item::props(iid)` per outer item. During mob-farm or TNT/quarry bursts (500–2,000 drops), this performs up to 2,000,000 pair checks per tick.
  - `merge_nearby_orbs` (`419-445`) is an identical O(O^2) double loop.
- **Projectile 4-Substep Swept AABB (`src/entity/combat_sim/projectiles.goose:349-620`)**:
  - Outer loop over all active projectiles (`for &pr in s.items`, line `316`), inner loop over `4` substeps (`349`), and inside **every substep**:
    - Scans **all** players (`for &p in pmgr.players`, line `401`) running `segment_hits_aabb`.
    - Scans **all** mobs (`for mi in mstore.mobs.len`, line `530`) calling `mob::def_by_id` + `mob::mob_hitbox_size` + `segment_hits_aabb` without even a coarse XZ bounding-box reject before `def_by_id`.
  - Complexity: O(Proj * 4 * (P + M)) per tick.
- **Mob Goal Partner Scans (`src/entity/mob/brain_goals.goose:72-91, 123-140`; `golem.goose:97-108`)**:
  - `find_breed_mate_idx` and `find_follow_parent_idx` mitigate steady-state cost with a 128-slot hash cache (`GOAL_CACHE_MASK`), but on cache miss, hash collision (multiple mobs sharing `entity_id & 127`), or every 16 ticks for `FollowParent`, they fall back to full O(M) scans over `s.mobs`.
  - `has_nearby_iron_golem_dim` (`golem.goose:97-108`) linearly scans all `s.mobs`.

---

## 3. Pathfinding & LOS Smoothing Findings (`src/entity/pathfind/**`)

### 3.1 `adjacent_danger_malus_dim` Performs 16 Chunk Lookups on Every Candidate Cell — *Critical*
- **Citation**: `src/entity/pathfind/grid.goose:166-187`, called unconditionally from `cell_cost_and_walkable_dim` (`194-233`, line `226`) for every non-goal cell.
- **Mechanism**: For every neighbor tested during A* expansion (up to 4 horizontal directions x up to 5 vertical step-up/step-down attempts in `astar.goose:93-155`), `cell_cost_and_walkable_dim` calls `world::get_block_dim` 3 times (`feet`, `head`, `below`) plus **16 more times** inside `adjacent_danger_malus_dim` (3x3 XZ minus center, x 2 Y levels `y` and `y-1`). Climbing mobs add up to 4 more calls in `has_adjacent_solid_wall_dim` (`158-163`).
- **Impact**: A single A* node evaluation executes **19–23 `world::get_block_dim` calls** (most of them re-reading the same neighbor blocks across adjacent expansions). A full 256-node expansion can easily issue **20,000+ `world::get_block_dim` calls** for one mob replan.

### 3.2 O(L^3) Worst-Case Block Lookups in LOS Path Smoothing (`smooth_path_los_into_dim`) — *Critical*
- **Citations**: `src/entity/pathfind/grid.goose:382-415` (`has_walkable_los_dim`), `421-449` (`smooth_path_los_into_dim`).
- **Mechanism**:
  - `smooth_path_los_into_dim` runs a greedy backward probe: for each `anchor` from `0` to `L-2`, it probes `probe = L-1` down to `anchor+2` -> O(L^2) calls to `has_walkable_los_dim` when LOS is obstructed (e.g., corridors, forests, caves, uneven terrain where `a.y != b.y` only short-circuits different-Y pairs).
  - Inside `has_walkable_los_dim`, it marches at `ceil(dist * 3.0) + 1` steps (**3 samples per block**) with **no `(bx, bz)` deduplication** across steps, and at each step calls `cell_cost_and_walkable_dim` up to **5 times** (center + `bx_lo`, `bx_hi`, `bz_lo`, `bz_hi`), each doing 19 `world::get_block_dim` calls!
- **Impact**: A single 12-block horizontal probe evaluates ~37 steps x ~2.5 cells/step x 19 lookups ≈ **1,750 block lookups**. In a winding 30-waypoint path at the same Y, O(L^2) probes x O(L) steps triggers tens of thousands of redundant chunk/block lookups per replan.

### 3.3 Repeated C-Registry Stringification on Non-Plain Blocks in Pathfinding — *High*
- **Citation**: `src/entity/pathfind/grid.goose:28-157`.
- **Mechanism**: `is_plain_terrain_block` (`28-39`) only fast-paths **9** block IDs (`AIR`, `STONE`, `GRASS_BLOCK`, `DIRT`, `COBBLESTONE`, `BEDROCK`, `DEEPSLATE`, `SAND`, `GRAVEL`). Every other common block (short grass, tall grass, flowers, snow, leaves, logs, planks, sandstone, terracotta, netherrack, end stone, carpets, torches, water, etc.) falls through to `blocks::append_name(id, g_pf_name_buf)` and `blocks::append_canonical_state(id, g_pf_state_buf)` with linear substring/suffix scans (`str_has_sub`, `ends_with`).
- **Amplification**: In a single `cell_cost_and_walkable_dim` call (`194-233`), the **same** block ID (`feet`, `head`, or `below`) is passed sequentially to `is_passable_for_profile` (calls `is_any_door_block` -> `is_iron_door_block` -> `is_fence_gate_block`), `is_fence_or_wall_block`, and `block_malus` (calls `is_fire_hazard_block` -> `is_damage_other_block` -> `is_any_door_block` -> `is_iron_door_block`) — up to **6–8 redundant FFI/table stringifications per block ID per cell**.

### 3.4 Pathfinding Calls Chunk-Generating `world::get_block_dim` Instead of Loaded-Only Reads — *Medium*
- **Citations**: `src/entity/pathfind/astar.goose:110, 128, 129, 138, 196-197`; `src/entity/pathfind/grid.goose:159-162, 178, 195-197`.
- **Impact**: Every A* block read routes through `world::get_block_dim` -> `ensure_chunk_dim` (`world/chunks.goose:228`). If a mob near the edge of loaded chunks (96b simulation radius) replans toward a target across an unloaded chunk boundary, A* synchronously triggers full chunk generation/disk load on the 20 Hz tick thread.

---

## 4. Mob Physics, AABB Collision & Redundant Chunk Lookups

### 4.1 20–30 Redundant Uncached `world::get_block_dim` Calls Per Mob Per Tick Before EAR Throttling — *Critical*
- **Citations**: `src/entity/mob/brain.goose:216-222`; `src/entity/mob/physics_motion.goose:276-282, 470-499`; `src/entity/mob/physics.goose:39-71, 180-195, 224-262`.
- **Mechanism**: Every tick, for every living mob within 96b XZ (prior to EAR throttling at `brain.goose:225`), five separate systems independently re-query the world via `world::get_block_dim` with zero chunk caching or shared block-column reads:
  1. `apply_gravity` (`physics_motion.goose:276-282, 470-499`): reads `(fx, fy, fz)`, `(fx, floor(m.y+0.4), fz)`, plus `solid_at_footprint_dim` (1–4 block reads) every tick even for stationary grounded mobs.
  2. `sunburn_system` (`physics.goose:44-46`): reads `(fx, fy, fz)` and `(fx, fy+1, fz)` (and `surface_y_dim` during rain) **before** checking `def.burns_in_daylight || m.fire_ticks > 0` (line `54`). Passive/non-burning dry mobs still pay 2–3 chunk lookups every tick.
  3. `lava_and_fire_damage_system` (`physics.goose:69-70`): re-reads the **exact same** `(fx, fy, fz)` and `(fx, floor(m.y+0.4), fz)` blocks that `apply_gravity` read 10 lines earlier.
  4. `water_damage_system` (`physics.goose:186-190`): re-reads `(fx, fy, fz)`, `(fx, fy+1, fz)`, `(fx, fy+2, fz)` for water-sensitive mobs.
  5. `cactus_damage_system` (`physics.goose:238-259`): loops over the full 3D AABB (`min_x..max_x` x `min_y..max_y` x `min_z..max_z`, typically **12–18 `world::get_block_dim` calls**) **every tick** for every mob with `invuln_ticks <= 0`!
- **Impact**: At 500 active mobs, this passive stack alone issues **10,000–15,000 `world::get_block_dim` calls/tick** (200k–300k/sec) before any mob moves or runs AI, and risks generating chunks via `ensure_chunk_dim`.

### 4.2 `step_horizontal` & `try_nudge_xz` Redundant Footprint Scans Without Chunk Caching — *High*
- **Citations**: `src/entity/mob/movement.goose:48-154`; `src/entity/mob/physics.goose:396-406`; `src/entity/mob/physics_motion.goose:110-128`.
- **Mechanism**:
  - `step_horizontal` re-reads `feet_blk` and `mid_blk` (`movement.goose:48-49`), then calls `solid_at_footprint_dim` up to **11 times** when colliding with a wall/ledge (lines `74`, `88-89`, `127`, `131`, `138-140`), each scanning up to 4 blocks -> up to **44 `world::get_block_dim` calls** per moving mob per tick.
  - `try_nudge_xz` (`physics.goose:396-406`), called for every pushed mob in `brain.goose:496, 530`, calls `solid_at_footprint_dim` 4 times (up to 16 `world::get_block_dim` calls per pushed mob).
  - Neither function uses a single-chunk fast path like `player/vitals_env.goose:env_get_block_fast`.

### 4.3 Player Collision Stringification & Per-Loop Inventory Lookups — *Medium*
- **Citations**: `src/entity/player/vitals_damage.goose:253-260, 288-395`; `src/entity/player/vitals_combat.goose:594-615`.
- **Mechanism**:
  - `block_collision_height` (`288-341`), `is_suffocating_block` (`373-415`), and `is_ice_block` (`253-260`) fall back to `blocks::append_name` / `append_canonical_state` + repeated string comparisons for any block outside an 11-block fast-path list.
  - `resolve_step_up` (`345-370`) invokes `wearing_leather_boots(p)` (inventory + `item::props` name compare) both at line `351` and again inside the headroom `while cy <= head_by` loop at line `363`.
  - `touches_fall_reset_along_dim` (`vitals_combat.goose:594-615`) calls `world::get_block_or_air_dim` in a 3D loop (up to `2 * 2 * 9 = 36` calls per airborne movement packet) without caching the player's chunk index.

### 4.4 Dropped Item Cactus & Ground Checks Every Tick Using Chunk-Generating Reads — *Medium*
- **Citations**: `src/entity/drops/physics.goose:16-36, 308-347, 370-405`.
- **Mechanism**: Every tick, even for **settled stationary items** (`d.on_ground && vx == vy == vz == 0`), `tick_world` executes `world::get_block_dim` (line `308`), `is_drop_touching_cactus_dim` (`315`, up to **8–12 `world::get_block_dim` calls** across a 2x2x2/3 box), and `below_blk` (`319`) before hitting the stationary early-exit at line `321`. All calls use chunk-generating `get_block_dim` instead of `get_block_or_air_dim`.

---

## 5. Raycast & Chunk Lookup Hot Path Findings

### 5.1 Fixed-Step Ray Marching Without Voxel Deduplication — *Medium*
- **Citations**:
  - `src/entity/mob/physics_motion.goose:134-158` (`has_line_of_sight_dim`): marches at `0.5`-block steps (`ceil(dist * 2.0)`, up to 200 steps) without checking if `(bx, by, bz) == (prev_bx, prev_by, prev_bz)`, causing ~2x redundant `world::get_block_dim` calls per traversed voxel AND risking chunk generation via `ensure_chunk_dim`. Called on every ranged/target/stare check (`targeting.goose:77`, `brain.goose:355`).
  - `src/world/fluid_flow.goose:383-429` (`raycast_source_dim`): marches at `0.25`-block steps (`t += 0.25`, up to `128 / 0.25 = 512` iterations) without voxel deduplication (~4x redundant `get_block_if_loaded_dim` calls per voxel).

### 5.2 Explosion Raycasts: 1,352 Uncached Block Rays + Multi-Ray AABB Exposure + Stack Overhead — *High*
- **Citations**: `src/entity/combat_sim/explosions_core.goose:140-208, 216-273, 357-420, 452, 560`.
- **Mechanism**:
  - Phase 1 (`366-419`) casts 1,352 rays on a 16x16x16 surface stepping by `0.3` blocks (`~3.3` samples per block, no voxel dedup before `world::get_block_dim`). Every step calls `world::get_block_dim` (chunk-generating) and `blocks::props(bid)` — ~15,000–25,000 `get_block_dim` calls per TNT explosion (and far worse during chained TNT blasts).
  - Phase 2 (`427-570`) linearly scans all players and all mobs (`for pi in pmgr.players.len`, `for mi in mstore.mobs.len`) and for each entity inside `radius` runs `calc_aabb_exposure_dim` (`216-273`), firing up to `EXPLOSION_MAX_EXPOSURE_SAMPLES` DDA rays (`ray_unobstructed_dim`), each calling `world::get_block_dim`.
  - `var seen = ExplSeen { .. }` (`364`) zero-initializes a **3,724-byte** stack struct per explosion.

### 5.3 Chunk Lookup Single-Entry Cache Thrashing & Redundant Validation — *High*
- **Citations**: `src/world/world/support_predicates.goose:118-143`; `src/world/world/types.goose:157-179`; `src/world/world/chunks.goose:228-231`.
- **Mechanism**:
  - `find_chunk_dim` (`types.goose:157-179`) has only a **1-entry** cache (`w.last_chunk_idx`), and validates 8 fields on every hit (`cached >= 0`, `< len`, 3 `last_chunk_*` checks, plus 3 redundant `w.chunks[cached].*` checks).
  - Any 3D scan or raycast that straddles a chunk boundary (`x % 16 == 0` or `15`, or `z % 16 == 0` or `15`) — such as `adjacent_danger_malus_dim`, `cactus_damage_system`, `solid_at_footprint_dim`, or explosion/LOS rays — alternates between 2–4 chunks on consecutive calls, achieving **0% cache hit rate** and forcing a full `dict_probe(w.chunk_index, pack_chunk_key(...))` on every block read.
  - Because `get_block_dim` always routes through `ensure_chunk_dim`, hot simulation loops pay both the `ensure_chunk_dim` call frame and the latent hazard of synchronous chunk generation on unloaded boundary cells.

---

## 6. Prioritized Remediation Roadmap

| Priority | Target | Remediation | Expected Impact |
|---|---|---|---|
| **P0** | `src/entity/mob/brain.goose:216-222`, `physics.goose:39-262`, `physics_motion.goose:276-282` | **Fuse per-mob environmental block reads with a single chunk lookup (`find_chunk_dim` + `env_get_block_fast` pattern)**: fetch `feet`/`mid`/`head` once per mob, guard `sunburn_system` on `def.burns_in_daylight \|\| m.fire_ticks > 0` *before* world reads, and skip `cactus_damage_system` full-AABB scan when `invuln_ticks > 0` or throttle/cache chunk bounds. Switch non-spawning mob physics reads to non-loading `get_block_or_air_dim`. | Cuts passive mob block lookups by **~70–85%** (eliminates ~15–25 redundant `get_block_dim` calls/mob/tick) and removes unloaded-border chunk-gen stalls. |
| **P0** | `src/entity/pathfind/grid.goose:28-233, 382-449`, `astar.goose:110-197` | **Eliminate pathfinding stringification, O(L^3) smoothing, and 16-block danger rescanning**: (1) Replace `blocks::append_name`/`append_canonical_state` in `grid.goose` with a precomputed `u8` path-flag LUT indexed by `state_id` (or bitflags in `blocks::props`); (2) replace `smooth_path_los_into_dim` O(L^2) backward scan with forward binary-search or single-pass DDA (`has_walkable_los_dim` stepping 1 voxel at a time with `(bx, bz)` dedup); (3) cache per-A*-search chunk pointer(s) (2x2 or 4-entry LRU) and use non-loading reads; (4) fast-path `adjacent_danger_malus_dim` via a local visited/memo bitset or only scan when a non-plain/hazard block is present in the chunk section. | **10x–30x faster** A* replanning and LOS smoothing; eliminates FFI string lookups on non-plain terrain. |
| **P0** | `src/server/server_loop.goose:26-109`, `src/entity/mob/brain.goose:463-536` | **Unify entity push & cramming onto a single per-dimension CSR spatial grid**: populate `s.push_bodies` (including players and accurate `height: bh` for mobs) in **one** pass over `s.mobs` + `pmgr.players`, store `entity_slot`/`is_player` to avoid the second `s.mobs` scan and duplicate `is_within_sim_dist_dim`, and read `Body.overlaps` directly for `tick_player_entity_cramming` instead of the O(P*(M+P)) loop. Wire `resolve_player_pushes_with_scratch` if player-player push is enabled. | Drops player cramming and player->mob push from **O(P*(M+P))** to **O(M + P)**; removes `6*M*P` sim-dist scans and fixes `Body.height` parity. |
| **P1** | `src/entity/spatial_push.goose:14-18, 141-257`, `spatial_grid.goose` | **Scale CSR spatial hash & fix wide-mob coverage**: increase `GRID_BUCKETS` from `256` to `1024` or `2048` (or power-of-two dynamic sizing in `SpatialGrid`), cache bucket IDs from Pass 1 to avoid double hashing in Pass 2, move `counts`/`starts`/`cursor` into scratch structs (avoiding 3 KiB stack zero-init per call), and handle mobs with `radius > CELL_SIZE * 0.5` (e.g., Ghast `width = 4.0`) via a separate wide-body list or larger `CELL_SIZE = 4.0`. | Prevents hash-bucket degradation above ~300 entities and fixes wide-mob push misses. |
| **P1** | `src/entity/drops/physics.goose:67-110, 308-347, 419-445`, `combat_sim/projectiles.goose:399-620` | **Index drop/orb merging and projectile swept AABB**: reuse `SpatialGrid` (or cell-hash bucketed pass) for `merge_nearby_drops` (O(D^2) -> O(D)) and `merge_nearby_orbs` (O(O^2) -> O(O)); short-circuit settled drops before `is_drop_touching_cactus_dim` (or check cactus every 4 ticks using `get_block_or_air_dim`); query `SpatialGrid` (`grid_query_aabb_xz`) per projectile segment instead of scanning all `P + M` on all 4 substeps. | Eliminates O(D^2), O(O^2), and O(Proj * 4 * (P + M)) tick spikes during farms, TNT, and bow volleys. |
| **P2** | `src/world/world/types.goose:157-179`, `explosions_core.goose:366-419`, `physics_motion.goose:134-158`, `fluid_flow.goose:383-429` | **Upgrade chunk cache & convert fixed-step rays to voxel-deduped DDA**: expand `World` chunk cache from 1-entry to a 4-entry direct-mapped cache `(cx & 1) | ((cz & 1) << 1)` (zero thrashing across 2x2 chunk corners); deduplicate `(tx, ty, tz)` in explosion Phase 1 rays before `get_block_dim`; switch `has_line_of_sight_dim` and `raycast_source_dim` to Amanatides-Woo 3D DDA with non-loading reads. | Eliminates chunk-border cache thrashing across all 3D scans and cuts raycast block reads by **2x–4x**. |
| **P3** | `src/entity/player/vitals_damage.goose:288-415`, `vitals_combat.goose:594-615`, `mob/brain_goals.goose:72-140` | **LUT-ify player collision predicates & cache chunk in fall-reset scan**: replace `blocks::append_name`/`append_canonical_state` in `block_collision_height` and `is_suffocating_block` with precomputed block-property flags, hoist `wearing_leather_boots(p)` out of `resolve_step_up`'s headroom loop, and apply `env_get_block_fast` to `touches_fall_reset_along_dim`. | Eliminates string lookups on non-terrain blocks during player movement/step-up and reduces fall-reset chunk lookups. |
