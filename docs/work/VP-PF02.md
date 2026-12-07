# VP-PF02: 20 Hz Server Tick Hot-Path Performance Audit (`bots20 < 0.50 ms` MSPT)

**Work Package:** `VP-PF02` (Agent `PF02`)  
**Audit Type:** Read-Only Static Code Audit (no builds, tests, or benchmarks executed)  
**Target Budget:** `bots20 < 0.50 ms` work-only MSPT (reference baseline in `src/server/AGENTS.md:28` & `docs/PARITY.md:13`: `0.3805 ms` standard / `0.4177 ms` profiled: `input 0.2817 ms`, `random 0.0337 ms`, `tail 0.0563 ms`; `p95 0.5115 ms`).

---

## 1. Executive Summary

The 20 Hz tick orchestrator is already well-engineered for steady-state pure-Java `bots20` (reusable module-level scratch buffers, `g_any_tx_pending` TX flush gating, staggered periodic phases, and budgeted light/scheduled-tick caps). Based on the documented Wave 17 baseline (`0.3805 ms` mean, `0.5115 ms` p95), the mean clears `< 0.50 ms`, **but p95 (`0.5115 ms`) still crosses `0.50 ms`** and several latent algorithmic and I/O hazards will regress `bots20` above `0.50 ms`—and severely impact `bots100`/`bots300`, crossplay, and persistence-enabled runs:

1. **Unbudgeted $O(C \times P)$ chunk-eviction scan spike every 200 ticks** (`tick_players.goose:490-521`, `404-414`): When loaded chunks are near players, `attempted` never increments, so the loop scans **all** loaded chunks × all online players in a single tick without hitting `EVICT_MAX_CHUNKS_TICK` or `EVICT_BUDGET_NS`, directly driving p95/p99 spikes.
2. **$O(P \cdot M + P^2)$ per-tick entity cramming scan** (`server_loop.goose:26-111`): Triggers every tick whenever `p_len + m_len - 1 >= 24` (default `max_entity_cramming`), performing full AABB + hitbox-size checks across all `(player, mob)` and `(player, player)` pairs with zero spatial indexing.
3. **Unbudgeted synchronous disk I/O stall on autosave completion** (`tick_players.goose:611-621`): Chunk saving is budgeted (4 chunks / 4 ms), but on the final autosave tick `save_all_players` and `container::save_file` synchronously write every online player file and all containers in a single tick.
4. **Redundant full-array scans every tick** across `players.players` (8–11 passes/tick) and `mobs.mobs` (up to 4–5 passes/tick in `tick_world.goose` + `tick_boss_raid.goose`), plus unguarded per-tick PL9 scoreboard/worldborder diffing in `flush_cross_edition_events_dim` (`sync.goose:299` → `chat_pl9.goose:369-514`).
5. **Unbatched per-event Java and Bedrock packet fan-out** in `sync.goose:219-278`, `324-335`, and `406-448`: Calls `broadcast_play_dim` / `broadcast_game_packet_dim` inside per-block and per-effect loops instead of batching per dimension.

---

## 2. Audited Files & Directly Inspected Hot-Path Callees

| File | Lines | Role in 20 Hz Tick |
|---|---|---|
| `src/server/server_loop.goose` | 309 | Phase 0–5 tick orchestrator (`tick_once`), `tick_player_entity_cramming` |
| `src/server/tick_world.goose` | 520 | Scheduled world/redstone/fluid/fire ticks, random ticks, falling blocks, entity/mob ticks |
| `src/server/tick_players.goose` | 630 | Command effects, player vitals/env/push, sleep skip, chunk eviction, maintenance/autosave |
| `src/server/tick_boss_raid.goose` | 518 | Ender Dragon / Wither, Village Raids, BossBar sync, Patrol/Trader/Golem spawners |
| `src/protocol/crossplay/sync.goose` | 549 | Cross-edition Java ↔ Bedrock event flushing (`flush_cross_edition_events_dim` / `_core`) |

Directly inspected callees for verification: `src/server/tick_state.goose`, `src/server/server.goose`, `src/protocol/crossplay/common.goose`, `src/protocol/crossplay/chat_pl9.goose`, `src/protocol/crossplay/sync_player_state.goose`, `src/protocol/crossplay/sync_world.goose`, `src/protocol/crossplay/entities.goose`, `src/protocol/java/poll.goose`, `src/protocol/java/transport_io.goose`.

---

## 3. Detailed Findings

### A. $O(N^2)$, $O(P \times M)$, and Unbudgeted $O(C \times P)$ Loops

| ID | Severity | Location | Complexity | Mechanism & Impact |
|---|---|---|---|---|
| **PF-01** | **HIGH** | `src/server/server_loop.goose:26-111` (`tick_player_entity_cramming`, loops at `:39`, `:52`, `:68`) | $O(P \cdot M + P^2)$ / tick | Runs every non-paused tick whenever `p_len + m_len - 1 >= max_entity_cramming` (`24`). For `bots20`, as soon as 5 mobs exist (or `bots25+` with 0 mobs), every tick performs `P * M` mob hitbox lookups (`mob::def_by_id` + `mob::mob_hitbox_size` at `:55-56`) plus `P * (P - 1)` player pose-height checks (`:76`). At `bots20` + 50 mobs = 1,400 AABB checks/tick; at `bots300` + 200 mobs = 150,000 checks/tick. |
| **PF-02** | **HIGH** | `src/server/tick_players.goose:404-414`, `:490-521` (`evict_far_chunks_multiplayer_budgeted` → `chunk_near_any_online_player`) | $O(C \times P)$ unbudgeted spike every 200 ticks | Triggered every 200 ticks (`tick_players.goose:564`). `attempted` (`:509-512`) is only incremented when a chunk is **far** from all players. When all loaded chunks are near players (normal steady state in `bots20`/`bots300`), the `while` loop (`:500`) scans **every** loaded chunk in a single tick without ever checking `budget_ns`, calling `chunk_near_any_online_player` (`:405`) which recomputes `floor_div16(floor(p.x))` and `floor_div16(floor(p.z))` for every player on every chunk. Example: 1,500 chunks × 20 bots = 30,000 iterations + 60,000 `floor()`/`floor_div16()` calls in one tick—explaining periodic p95/p99 tail spikes. |
| **PF-03** | **MEDIUM** | `src/server/tick_world.goose:283-301` (`tick_random_ticks_phase`) | $O(P^2)$ / tick | Deduplicates unique player chunk coordinates `(pcx, pcz, dim)` by linearly scanning `g_rt_centers` (`:288-293`) inside the player loop (`:283`). In `bots20` with spread bots, up to 190 comparisons/tick; in `bots300`, up to 44,850 comparisons/tick. |
| **PF-04** | **MEDIUM** | `src/protocol/crossplay/sync.goose:299` → `src/protocol/crossplay/chat_pl9.goose:369-514` (`pl9_sync_global_state`) | $O(O^2 + S^2)$ / tick when scoreboards exist | `flush_cross_edition_events_dim` unconditionally calls `sync_pl9_domain_store_dim` → `pl9_sync_global_state` **every tick** when `crossplay_on`. Unlike bossbars (which gate on `boss_rev` at `chat_pl9.goose:517`), scoreboard objectives (`:381-456`) and scores (`:463-511`) have **no revision/dirty flag**, performing linear `pl9_find_store_*` / `pl9_find_synced_*` scans on every tick whenever any score or objective is registered. |
| **PF-05** | **LOW-MED** | `src/server/tick_players.goose:399-401` → `src/protocol/crossplay/sync_player_state.goose:131-225` (`tick_player_push`) | $O(P_{\text{bedrock}} \times P)$ at 10 Hz | Java players early-return at `sync_player_state.goose:136`, so pure-Java `bots20` pays only $O(P)$ at 10 Hz. Under Bedrock-heavy or mixed multiplayer, every grounded Bedrock player scans all `P` players with no spatial grid. |
| **PF-06** | **LOW** | `src/server/tick_world.goose:311-364` (`dispatch_anvil_impacts`) | $O(I \cdot (P + M))$ burst | For each anvil impact (`:318`), linearly scans all players (`:321`) and all mobs (`:347`). Rare in steady-state `bots20`, but unindexed under falling-anvil bursts. |
| **PF-07** | **LOW** | `src/protocol/crossplay/sync.goose:281-295`, `:359-365`, `:385-390` | $O(E \times P)$ / $O(C \times N_{\text{conn}})$ burst | Linear scans over `pmgr.players` for Bedrock hurt-vitals relay (`:283`) and over `bsrv.peers` / `jsrv.conns` for targeted cross-edition whispers (`:360`, `:385`). |

---

### B. Unnecessary Per-Tick Allocations & Struct Churn

| ID | Severity | Location | Issue |
|---|---|---|---|
| **PF-08** | **MEDIUM** | `src/server/tick_world.goose:435-456` (`tick_entities_phase` snow golem loop) | Scans all `mobs.mobs` every tick looking for `MOB_SNOW_GOLEM`. For each alive snow golem, calls `snow_golem_biome_temp` (`:440`, which performs `world::find_chunk_dim` + `chunk::get_biome_3d` at `:393-395`) and constructs a temporary `mob::SnowGolem` struct (`:441`) **every tick**, even when `mob_griefing` is false and `(w.age % SNOW_GOLEM_MELT_INTERVAL) != 0`. |
| **PF-09** | **LOW-MED** | `src/server/tick_players.goose:172-196` (`tick_command_instant_health`) | Allocates local dynamic arrays (`var pending: ...[>..] = []` at `:173`, `:180`, `:187`) whenever pending falling-block or boss summon queues are non-empty, instead of reusing module-level scratch buffers in `tick_state.goose`. |
| **PF-10** | **LOW** | `src/server/tick_boss_raid.goose:59-69`, `:190`, `:230`, `:270` (`boss_bar_uuid`) | Builds three `u8[16]` arrays on the stack every time `sync_boss_and_raid_bars` is called, even if only one boss/raid is active. Can be hoisted to module-level `const` UUIDs. |

---

### C. Redundant Per-Tick Scans

| ID | Severity | Location | Redundant Work |
|---|---|---|---|
| **PF-11** | **HIGH** | `src/server/tick_boss_raid.goose:395-409`, `:432-485`, `:508-514` (`tick_boss_raid_and_spawners`) | Whenever `has_online && rt.cfg.world.spawn_mobs` (always true in standard survival / `bots20` with mob spawning), executes on **every single tick**: (1) `players.players` scan for `has_target` (`:397`); (2) full `mobs.mobs` scan for `villager_cnt` (`:407`); (3) another `players.players` scan for `find_target_player_in_dim(DIM_OVERWORLD)` (`:475`); (4) if `villager_cnt > 0`, **another** full `mobs.mobs` scan in `count_villagers_in_dim(DIM_OVERWORLD)` (`:479`) just to pass `has_ow_villager` to `try_spawn_patrol_dim` (even when the patrol cooldown hasn't expired!); (5) per-player Raid Omen scan (`:432`) + per-raid villager rescan (`:461`). Every 200 ticks (`:508-514`), adds 3 more player scans + 3 more mob scans across Overworld/Nether/End. |
| **PF-12** | **MEDIUM** | `src/server/server_loop.goose:162-164`, `:168`, `:233-236` & `src/server/tick_players.goose:198`, `:253-259`, `:398`, `:438` & `src/server/tick_world.goose:283`, `:496` | **`players.players` is scanned 8–11 times per tick** in steady-state `bots20`: `tick_command_instant_health` (`tick_players.goose:198`, runs even when 0 players have command instant health), `scan_player_presence` (`server_loop.goose:168`), `tick_random_ticks_phase` (`tick_world.goose:283`), `tick_players_phase` snapshot (`tick_players.goose:253`) + `tick_all_with_rules` (`:257`) + env/vitals (`:259`) + `sync_player_effects` (`:398`) + `tick_player_push` (`:400`), `tick_overworld_sleep_skip` (`tick_players.goose:438`, runs even when 0 players are sleeping), `tick_entities_phase` combat/death-msg check (`tick_world.goose:496`), and `tick_boss_raid_and_spawners`. |
| **PF-13** | **MEDIUM** | `src/server/tick_world.goose:434-435` | Full scan of `mobs.mobs` (`:435`) for snow golems immediately after `mob::tick_all` (`:434`) already iterated every mob. |
| **PF-14** | **LOW-MED** | `src/protocol/crossplay/sync.goose:199-200`, `:220`, `:235`, `:280`, `:298`, `:308-321` | Calls `has_active_java(jsrv)` and `has_active_bedrock(bsrv)` (each a linear scan of `conns` / `peers` in `common.goose:7-18`) up to **6 times** in a single `flush_cross_edition_events_dim` invocation. Also re-checks `bsrv.pending_blocks`, `bsrv.pending_effects`, and `boat::g_sync_events` in `flush_cross_edition_events_core` (`:308-318`) after `flush_cross_edition_events_dim` already drained them. |
| **PF-15** | **LOW** | `src/server/tick_world.goose:259-263` | When `containers.hoppers.len > 0` (even 1 Overworld hopper), invokes `redstone::tick_all_hoppers_with_redstone_dim` for all 3 dimensions every tick. |
| **PF-16** | **LOW** | `src/server/tick_world.goose:84-119` (`drain_redstone_queues`) | Calls `has_online_player_in_dim(players, dim)` (`:39-44`, linear player scan) for every fired dispenser and released pressure plate instead of precomputing a 3-bit dimension presence mask once. |

---

### D. Packet Fan-Out, Lock/Flush Stalls, & Disk/Syscall Hazards

| ID | Severity | Location | Stall / Overhead Mechanism |
|---|---|---|---|
| **PF-17** | **HIGH** | `src/server/tick_players.goose:608-626` (`tick_maintenance_phase` autosave) | Chunk saving is incrementally budgeted (`AUTOSAVE_MAX_CHUNKS_TICK = 4`, `AUTOSAVE_BUDGET_NS = 4 ms`), but once `!more` (`:611`), `save_all_players(rt, players)` (`:613`, `tick_state.goose:118-128`) synchronously writes **every** online player's file to disk in one tick, followed by `container::save_file` (`:617`). With `persistence = true`, this causes an unbudgeted disk I/O stall (multi-ms spike for `bots20`, potentially >50 ms for `bots100`/`bots300`). |
| **PF-18** | **MEDIUM-HIGH** | `src/protocol/crossplay/sync.goose:219-278` (`flush_cross_edition_events_dim`) | **Unbatched per-event Java broadcasts:** `bsrv.pending_blocks` (`:221-226`) and `bsrv.pending_effects` (`:236-269`) clear `g_sync_jpkt` and call `java_proto::broadcast_play_dim` on **every individual block/effect** instead of batching per dimension like `sync_world.goose:76-86` or `sync.goose:340-346`. Each call triggers `flush_move_batch`, compression framing (`frame_compressed_into`), a full `jsrv.conns` loop (`transport_io.goose:341-375`), and an immediate `flush_tx` syscall when `sent_cnt == 1`. |
| **PF-19** | **MEDIUM** | `src/protocol/crossplay/sync.goose:324-335`, `:406-448` & `src/protocol/crossplay/sync_world.goose:89-93` | **Unbatched Bedrock broadcasts:** Each Java→Bedrock block update and effect sends a separate `broadcast_game_packet_dim` RakNet/NetherNet packet instead of packing multiple sub-packets into a single Bedrock game batch. |
| **PF-20** | **LOW-MED** | `src/server/server_loop.goose:151-166` | In Java-only `bots20` with default `crossplay_on = true` (`bedrock_on = true`, `peers.len == 0`): Phase 0 still invokes `bedrock_proto::begin_chunk_tick`, `poll_nethernet_http` (3/4 ticks), full `bedrock_proto::poll` (every 4th tick), and `crossplay::flush_cross_edition_events_dim` (every tick, including `pl9_sync_global_state`). |
| **PF-21** | **LOW-MED** | `src/server/server_loop.goose:195-198`, `:214-217`, `src/server/tick_world.goose:382-385`, `:490-493`, `src/server/tick_players.goose:551-554` | Up to 5 separate `broadcast_block_changes_dim` flushes per tick. Because `tick_world_phase` clears `w.block_changes` at `tick_world.goose:219`, Phase 0 must flush first, and each subsequent phase flushes separately. |
| **PF-22** | **LOW** | `src/server/tick_players.goose:593-602` | Calls `net::stdin_readline(g_cmd_line)` on every 20 Hz tick when `!logging::tui_active` (headless / benchmark mode), issuing 20 non-blocking stdin syscalls/sec even when stdin is idle or closed. |

*Note on TX Flush & Locking:* There are **no mutex/lock stalls** in the 5 audited files (single-threaded 20 Hz tick loop; async chunk gen is polled non-blockingly under `MAINTENANCE_BUDGET_NS` at `server_loop.goose:299-300`). `java_proto::flush_all_tx` (`server_loop.goose:304`) is cleanly gated by `g_any_tx_pending` (`poll.goose:181`), and `java_proto::poll` dominates Phase 0 (`0.2817 ms` = 67.4% of profiled `bots20` MSPT per `docs/PARITY.md:13`).

---

## 4. What Is Already Well-Optimized (Verified Strengths)

- **Zero-allocation steady-state scratch buffers:** `tick_state.goose:44-59`, `tick_world.goose:33-37`, `sync_world.goose:25-27`, and `players_combat.goose:42-45` reuse module-level buffers with `.clear()`, eliminating per-tick heap allocations on the normal `bots20` path.
- **Presence & empty-queue fast paths:** `scan_player_presence` (`tick_state.goose:101-116`) avoids `sync_player_combat` when no combat flags are set; `flush_advancement_notifications` (`sync_player_state.goose:426-429`) and `sync_player_effects` (`sync_player_state.goose:247-250`) have clean fast-path early-outs; `sync_player_positions` (`server_loop.goose:268`) is completely skipped when 0 Bedrock players/peers exist.
- **Staggered periodic maintenance & tick budgets:** Mob sync (10 Hz), mob spawn (4 Hz, phase 1), furnace sync (4 Hz, phase 3), time sync (1 Hz), chunk eviction (0.1 Hz, phase 107), and overload shedding (`WORLD_LIGHT_PRESSURE_NS`, `RANDOM_TICK_BUDGET_NS`, `MAINTENANCE_BUDGET_NS`) prevent phase collisions.

---

## 5. Prioritized Optimization Recommendations

### P0 — Highest Impact on `bots20` p95/p99 (`< 0.50 ms` Consistency) & Scaling

1. **Budget chunk-eviction scanning & hoist player chunk coords (`PF-02`)**  
   - *Files:* `src/server/tick_players.goose:404-414`, `:490-521`.  
   - *Change:* Precompute online player `(dim, pcx, pcz)` once into a reusable scratch buffer before the `while` loop (zero `floor()`/`floor_div16()` inside the chunk loop), and add a per-tick `scanned` chunk cap (e.g., `EVICT_MAX_SCAN_TICK = 64` or time check every 32 chunks) so steady-state ticks never scan all loaded chunks at once.  
   - *Expected impact:* Eliminates periodic 200-tick p95/p99 MSPT spikes (`bots20` p95 `0.5115 ms` → comfortably `< 0.45 ms`; major win for `bots100`/`bots300`).

2. **Spatial-filter `tick_player_entity_cramming` (`PF-01`)**  
   - *Files:* `src/server/server_loop.goose:26-111`.  
   - *Change:* Skip mobs/players outside the same chunk/cell (or maintain a lightweight per-tick chunk/block-cell count or coarse `|dx| > 2.0 || |dz| > 2.0` pre-check **before** calling `mob::def_by_id` + `mob::mob_hitbox_size` / `spatial::player_pose_height`), and early-out per player as soon as `overlap_count >= max_cramming` (wait: vanilla cramming damage only checks `overlap_count >= max_cramming`, so breaking once `overlap_count >= max_cramming` is 100% parity-identical!).  
   - *Expected impact:* Prevents $O(P \cdot M + P^2)$ regression whenever ≥5 mobs are present in `bots20` and cuts `bots100`/`bots300` Phase 3 cost dramatically.

3. **Make player autosave incremental (`PF-17`)**  
   - *Files:* `src/server/tick_players.goose:611-621`, `src/server/tick_state.goose:118-128`.  
   - *Change:* Save players incrementally (e.g., 2–4 players/tick under `AUTOSAVE_BUDGET_NS` using a `rt.autosave_player_cursor`), matching the existing chunk-save budgeting pattern.  
   - *Expected impact:* Eliminates multi-ms autosave p99/max stalls when `persistence = true`.

### P1 — High-Value Per-Tick Overhead & Crossplay Fan-Out Reductions

4. **Eliminate redundant per-tick scans in `tick_boss_raid_and_spawners` (`PF-11`)**  
   - *Files:* `src/server/tick_boss_raid.goose:395-516`.  
   - *Change:* Compute `has_ow_target` + `(ow_tx, ow_ty, ow_tz)` in a single player pass (removing the duplicate `has_target` + `find_target_player_in_dim` scan). Only scan `mobs.mobs` for villagers when a raid is active, a player has Raid Omen, the patrol spawner's timer is actually due, or `golem_check_ticks >= VILLAGE_GOLEM_CHECK_INTERVAL`—and count per-dimension villager counts `(ow, nether, end)` in **one** single pass instead of calling `count_villagers_in_dim` repeatedly.  
   - *Expected impact:* Saves 1–2 full `players.players` scans and 1–2 full `mobs.mobs` scans on **every** 20 Hz tick.

5. **Consolidate per-tick player flags into `scan_player_presence` (`PF-12`)**  
   - *Files:* `src/server/tick_state.goose:101-116`, `src/server/server_loop.goose:162-168`, `:236`, `src/server/tick_players.goose:198`, `:438`.  
   - *Change:* Track `any_sleeping`, `any_cmd_instant_health`, and `has_pending_death_msg` via cheap counters or inside `scan_player_presence` (or `player::Manager` dirty counters), allowing `tick_command_instant_health` and `tick_overworld_sleep_skip` to early-return in $O(1)$ without scanning `players.players`.  
   - *Expected impact:* Cuts 2–3 redundant `players.players` scans per tick on every `bots20` tick.

6. **Batch Bedrock→Java block and effect relays per dimension in `sync.goose` (`PF-18`, `PF-14`)**  
   - *Files:* `src/protocol/crossplay/sync.goose:192-300`.  
   - *Change:* Hoist `has_active_java` / `has_active_bedrock` once at the top of `flush_cross_edition_events_dim`; batch `bsrv.pending_blocks` and `bsrv.pending_effects` per dimension (over `[DIM_OVERWORLD, DIM_NETHER, DIM_END]` like `sync_world.goose:76-86`) so `broadcast_play_dim` is called at most once per active dimension per tick instead of once per block/effect. Skip calling `flush_cross_edition_events_core` when all remaining queues are empty.  
   - *Expected impact:* Major CPU/syscall reduction during crossplay block breaking/building bursts and cleaner Phase 0 tail.

7. **Add dirty/revision gate to PL9 scoreboard & worldborder sync (`PF-04`)**  
   - *Files:* `src/protocol/crossplay/chat_pl9.goose:369-514` (and `command::g_pl9_store`).  
   - *Change:* Gate `pl9_sync_global_state` on a `scoreboard_rev` + `worldborder_rev` counter (matching `boss_rev` at `chat_pl9.goose:517`), turning the per-tick idle check in `flush_cross_edition_events_dim` into a single integer comparison and eliminating $O(O^2 + S^2)$ per-tick scoreboard diffing.

### P2 — Polish & Scaling Hygiene

8. **Move Snow Golem trail/melt tick into `mob::tick_all` or track a `snow_golem_count` (`PF-08`, `PF-13`)**  
   - *Files:* `src/server/tick_world.goose:434-456`.  
   - *Change:* Avoid scanning all `mobs.mobs` every tick when `snow_golem_count == 0`, and skip `snow_golem_biome_temp` when neither `mob_griefing` nor the melt interval applies.
9. **Hoist `tick_command_instant_health` drain buffers to `tick_state.goose` (`PF-09`)** and make `boss_bar_uuid` constants (`PF-10`).
10. **Throttle `net::stdin_readline` in headless mode (`PF-22`)** (`tick_players.goose:593-602`) to 4–5 Hz (e.g., `(rt.ticks_executed % 4) == 0`) or skip after EOF.
11. **Replace $O(P^2)$ random-tick center dedup (`PF-03`)** (`tick_world.goose:283-301`) with a small fixed open-addressed hash table or sorted dedup when `players.players.len > 16` (important for `bots100`/`bots300`).
12. **Coalesce `w.block_changes` flushes (`PF-21`)** where phase ordering permits, and batch Bedrock `UpdateBlock` sub-packets (`PF-19`).
