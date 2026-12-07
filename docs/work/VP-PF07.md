# VP-PF07 — 1-Hour Soak Stability, Memory/Handle Leak & Unbounded Growth Audit

- **Work Package:** `VP-PF07` (Agent `PF07`, read-only static audit)
- **Audited HEAD:** `3fee7e941a60ae4be3fcb2c3d3bb164863729e3b` (`3fee7e9`, `2026-12-06 18:18:05 +0700`, `docs(readme): sync wave 104i status`)
- **Standards Reference:** `docs/standards/03-goose-memory-and-ffi.md` (§16), `docs/standards/06-testing-oracle-and-performance.md` (§§31–33)
- **Audited Targets:** `tools/bench/bench_soak.py`, `src/server/`, `src/protocol/java/poll.goose`, `src/protocol/java/transport_vitals.goose`, `src/protocol/java/chunks.goose`, `src/protocol/java/waypoints.goose`, `src/protocol/bedrock/session.goose`, `src/protocol/bedrock/poll.goose`, `src/protocol/bedrock/types.goose`, `src/protocol/bedrock/nethernet/`, `src/world/chunk_compact.goose`, `src/world/chunk_sections.goose`, `src/world/world/`, `src/world/terrain/async_gen.goose`, `src/entity/`, `src/command/state/`, `src/gameplay/anticheat/`, `src/native/`, `docs/PERF_LOG.md`, `docs/work/PERF-SOAK.md`, `docs/work/VP-PF01.md`, `docs/work/VP-PF03.md`
- **Overall Verdict:** **FAIL (Stale & Minimal Soak Evidence, P0 Unbounded `Manager.players` Growth Under Join/Leave Churn, P0 Bedrock Kick Slot/Buffer Leak, and Soak Harness Blind Spots)**

---

## 1. Executive Summary

While the core 20 Hz simulation containers (`drops`, `falling`, `mobs`, `projectiles`, `primed_tnt`, `minecarts`, `anticheat`, `chunk_sections`, `resourcepack_http`, `signaling_http`, and `src/native/` C bridges) are largely well-bounded and properly recycle slots/handles, **LivingWorld does not yet have credible 1-hour soak sign-off for production workloads on `HEAD` (`3fee7e9`)**:

| Severity | Finding | Primary `file:line` | Long-Run Impact |
| :--- | :--- | :--- | :--- |
| **P0** | **`player::Manager.players` grows unboundedly** on every connect/reconnect (`27.86 KiB`/join, never recycled or compacted) | `src/entity/player/inventory.goose:28-62`, `src/entity/player/types.goose:165,220-237` | `+27.9 MiB` per 1,000 joins + progressive `O(lifetime_joins)` 20 Hz tick degradation across all player loops; also drags `java_proto::Server.waypoints` (`src/protocol/java/waypoints.goose:172-177`) |
| **P0** | **`bedrock_proto::kick_player` bypasses full disconnect cleanup** | `src/protocol/bedrock/session.goose:916-935` vs `src/protocol/bedrock/poll.goose:234-320` | Permanently leaks 1 of 16 NetherNet DTLS/SCTP slots (`nethernet_release_slot` skipped), leaves `3.4 MiB` RakNet retx/reasm entries dirty, skips `anticheat::forget`, persistence save, vehicle dismount, and entity removal |
| **P0** | **Soak evidence is 160+ commits stale, deleted from `bench/`, and tested only 4 static superflat bots** | `docs/PERF_LOG.md:18,50`, `bench/` (deleted in `020e53b`), `docs/work/PERF-SOAK.md:39-51` | Zero soak evidence on Waves 20–104i; the 1h run (`e0b2bc8`, `2026-12-03`) exercised 0 join/leave churn, 0 kicks, 0 overworld chunkgen/eviction, 0 persistence/autosave, and 0 Bedrock peers |
| **P1** | **`java_proto::kick_player` bypasses `disconnect_java_conn`** | `src/protocol/java/transport_vitals.goose:579-597` vs `src/protocol/java/poll.goose:69-151` | Skips `tx_buf`/`rx_buf`/`chunk_queue` clear, cursor/craft/enchant item return, barrel close, boat dismount, `anticheat::forget`, persistence save, and tab/entity removal broadcasts |
| **P1** | **Unbounded `w.pending_light_edits` queue** (no cap or deduplication) | `src/world/world/types.goose:84`, `src/world/world/support_predicates.goose:194`, `src/world/world/lighting.goose:108-155` | Sustained block/fluid/redstone mutations exceeding `max_chunks * 32` edits/tick (or while `light_budget == 0` under load) grow `pending_light_edits` without bound |
| **P1** | **Unbounded per-username command/state tables** | `src/command/state/advancement_store.goose:33,85-91`, `src/command/state/recipe_book.goose:101`, `src/gameplay/permission/engine.goose:105` | Monotonic memory growth per unique player username across server lifetime |
| **P1** | **`tools/bench/bench_soak.py` blind spots & methodology defects** | `tools/bench/bench_soak.py:58-112,490-516,560,570-606` | No OS handle/FD count sampling; warmup ticks contaminate MSPT summary; missing git/SHA/slot provenance; hardcoded superflat + `persistence: false` + static bots only; `proc.terminate()` skips clean shutdown verification |
| **P2** | **High-water retention without shrinking in connection & chunk pools** + no live periodic `compact_block_sections` | `src/protocol/java/poll.goose:209-225`, `src/world/chunk_sections.goose:66-76`, `src/world/chunk_compact.goose:8-94` | `s.conns` holds 32 dead slots (`5.65 MiB`) before reuse and retains peak bursts (`51.7 MiB` @ 300 conns) permanently; chunk section pools & Bedrock `g_retx`/`g_reasm` never release peak capacity after traffic/exploration spikes |

---

## 2. Existing Soak Evidence Audit (`docs/PERF_LOG.md`, `bench/`, `VP-PF01`, `VP-PF03`)

1. **Missing Canonical `bench/` Directory:** As also noted in `docs/work/VP-PF01.md:11,22-30`, commit `020e53b` (`2026-12-05`) deleted `bench/RESULTS.md` and the entire `bench/` directory. No soak JSON artifacts or summary tables remain tracked in the repository.
2. **Stale Single 1-Hour Soak Record (`docs/PERF_LOG.md:18`):**
   - The only recorded 1-hour exclusive soak is `soak-1h-e0b2bc8.json` (Wave 15–16, `2026-12-03`, SHA-256 `a81283ba...`), **160+ commits behind `HEAD` (`3fee7e9`, Wave 104i)**.
   - Reported metrics: `3600.219s`, `ok: true`, `crashed: false`, `4/4` bots ready, `0` disconnects, `28,588` moves, `72,002` ticks (`mean 0.3742 ms`, `p50 0.3541 ms`, `p95 0.5943 ms`, `p99 0.6846 ms`, `max 13.9741 ms`, `0` ticks `>50 ms`), `709` post-warmup samples (`rss: 12.793 -> 9.879 MiB`, `peak 13.484 MiB`, `rss_drift -2.914 MiB`, `rss_slope -63.268 KiB/min`, `private_drift +0.387 MiB`, `private_slope +1.444 KiB/min`).
   - **Critical caveat:** Notice that even under a completely static 4-bot superflat workload with zero churn, **Private Bytes drifted slightly upward** (`+0.387 MiB`, `+1.444 KiB/min`) while Working Set RSS fell (`-2.914 MiB`) due to Windows working-set page trimming.
3. **Unfulfilled 20-Bot Soak Plan (`docs/work/PERF-SOAK.md:39-51`, `docs/PERF_LOG.md:50`):** The post-merge exclusive 1-hour `--bots 20` soak specified in `PERF-SOAK.md` was never recorded in `docs/PERF_LOG.md`.
4. **Cross-Reference to `VP-PF03.md`:** `VP-PF03.md:14-18,30-56` established the exact packed struct sizes that amplify the soak leaks below: `Player = 28,529 B (27.86 KiB)` (still carrying ~26.7 KiB legacy inline skin arrays alongside `Manager.skins`), `JavaConn = 180,709 B (176.5 KiB)`, `PeerRetx = 3,104,768 B (3.03 MiB)`, `PeerReasm = 384,574 B (375.6 KiB)`, `DtlsSession = 283,944 B (277.3 KiB)`, `SctpRetxRing = 166,272 B (162.4 KiB)`.

---

## 3. Unbounded Growth Tables & Arrays (`file:line`)

### U1. `player::Manager.players` Unbounded Monotonic Growth (`P0 — CRITICAL`)
- **Location:** `src/entity/player/inventory.goose:28-62` (`spawn_player`), `src/entity/player/types.goose:165,220-237,312`
- **Mechanism:** `spawn_player()` unconditionally appends a new `Player` (`28,529 B`) via `mgr.players.push(p)` (`inventory.goose:61`) on every login—even when the exact same username reconnects. On disconnect, `disconnect_java_conn` (`src/protocol/java/poll.goose:122`), `disconnect_bedrock_peer_with_world` (`src/protocol/bedrock/poll.goose:276`), `bedrock_proto::kick_player` (`src/protocol/bedrock/session.goose:924`), and `java_proto::kick_player` (`src/protocol/java/transport_vitals.goose:588`) only set `pmgr.players[pidx].online = false`. Offline slots are never recycled or compacted.
- **Cascading growth:**
  - `java_proto::Server.waypoints` and `g_waypoint_dims` (`src/protocol/java/waypoints.goose:172-177`) grow in lockstep with `pmgr.players.len` and never shrink.
  - Every 20 Hz tick loop scans the entire `players.players` array including offline tombstones: `scan_player_presence` (`src/server/tick_state.goose:113`), `tick_player_entity_cramming` (`src/server/server_loop.goose:34-80`, **O(P²)** over `p_len`!), `evict_far_chunks_multiplayer_budgeted` -> `chunk_near_any_online_player` (`src/server/tick_players.goose:501`), `find_by_name`/`find_by_entity_id`/`uuid_in_use_online` (`src/entity/player/inventory.goose:20-80`).
- **Drift math:** At 1 join/leave every 10 seconds (360 joins/hour), `mgr.players` leaks **`+10.03 MiB/hour`** of Private Bytes (`~171 KiB/min`, failing `bench_soak.py`'s `64 KiB/min` gate by `2.7×`) and causes progressive MSPT creep.

### U2. Unbounded `World.pending_light_edits` Queue (`P1 — HIGH`)
- **Location:** `src/world/world/types.goose:84`, `src/world/world/support_predicates.goose:191-195`, `src/world/world/lighting.goose:108-155`
- **Mechanism:** Unlike `w.scheduled` which enforces an explicit `4096`-entry cap and O(1) deduplication (`src/world/world/scheduler.goose:291-312`), `set_block_dim_raw()` pushes every opacity/emission change directly onto `w.pending_light_edits` (`support_predicates.goose:194`) with **no cap and no deduplication**.
- **Hazard:** `process_dirty_light_budgeted()` (`lighting.goose:114-155`) drains at most `max_chunks * 32` edits/tick (64 edits/tick at `DEFAULT_LIGHT_BUDGET = 2`, 32 at `PRESSURE_LIGHT_BUDGET = 1`, and **0** at `OVERLOAD_LIGHT_BUDGET = 0` when pre-world tick time exceeds `25 ms`, `src/server/tick_world.goose:204-213`). Sustained fluid cascades, redstone lamp clocks, piston machines, or `/fill` operations can outpace the drain rate and grow `pending_light_edits` unboundedly; half-compaction (`lighting.goose:143-150`) only runs when `g_light_edit_head * 2 >= len`.

### U3. Unbounded Per-Username Persistent State Tables (`P1 — HIGH`)
- **Locations:**
  - `src/command/state/advancement_store.goose:33,85-91`: `g_advancements.players: PlayerAdvancements[>..]` pushes a new record for every distinct username and never evicts offline players.
  - `src/command/state/recipe_book.goose:101`: `store.players.push(rec)` grows monotonically per distinct username with no eviction.
  - `src/gameplay/permission/engine.goose:105`: `eng.users.push(u)` grows per dynamically added user with no pruning.
  - `src/command/state/player_meta_store.goose:504`: `g_pl9_store.bossbar_players.push(bp)` appends per-player bossbar associations without disconnect cleanup.

### U4. High-Water Retention (Non-Shrinking Pools) & Deferred Block Compaction (`P2 — MEDIUM`)
- **`java_proto::Server.conns` (`src/protocol/java/poll.goose:209-225`):**
  - Closed `JavaConn` slots (`176.5 KiB` each) are only reused once `s.conns.len >= 32` (`line 210`). Up to 32 dead connections (`5.65 MiB`) accumulate before any reuse begins.
  - After a transient burst (e.g., 300 connections = `51.7 MiB`), `s.conns` never shrinks; every 20 Hz `poll()` (`line 256`) and `flush_all_tx()` (`line 175`) iterates the full high-water array.
- **Chunk Section Pools (`src/world/chunk_sections.goose:66-76`) & `chunk_compact.goose`:**
  - `remove_loaded_chunk()` (`src/world/world/chunks.goose:409-410`) properly calls `chunk::release_sections()` to return `BlockSec4/8/16`, `LightNibbleSec`, and `BiomeSec` slots to LIFO freelists (`g_block4_free`, etc.), bounding steady-state RSS when loaded chunk count is constant.
  - However, the global backing arrays (`g_block_sec4/8/16`, `g_sky_secs`, `g_blk_secs`, `g_biome_secs`) never shrink after a high-water exploration spike.
  - `chunk::compact_block_sections()` (`src/world/chunk_compact.goose:8-94`) is **never called during live gameplay** (only during terrain gen in `overworld.goose:451`, `dimensions.goose:237`, `dimensions_end.goose:367`, and persistence load/save in `persistence/chunks.goose:163,486`). Sections promoted from `BlockSec4` (`2,081 B`) -> `BlockSec8` (`4,609 B`) -> `BlockSec16` (`8,192 B`) by player edits remain at the higher tier until chunk save/unload.
- **Bedrock & NetherNet Per-Peer Arenas (`src/protocol/bedrock/types.goose:209-227`, `src/protocol/bedrock/nethernet/dtls.goose:121-122`):** Bounded at 32 RakNet peers (`g_retx` `97.0 MiB` + `g_reasm` `11.7 MiB`) and 16 NetherNet peers (`g_dtls` `4.33 MiB` + `g_sctp_retx` `2.54 MiB`), so not unbounded, but retain up to `~116 MiB` permanently after a full-capacity spike.
- **`World.chunk_index` Tombstone Pressure (`src/world/world/types.goose:71`, `src/world/world/chunks.goose:412`):** Repeated chunk load + eviction (`insert`/`remove` on `dictionary<i64, i64>`) across hours of exploration should be soak-tested to verify Goose's dictionary rehashes/clears tombstones rather than growing probe chains or table capacity monotonically.

---

## 4. Memory, Slot & Handle Leak Risks (`file:line`)

### L1. `bedrock_proto::kick_player` Leaks NetherNet Slots & Leaves Peer State Dirty (`P0 — CRITICAL`)
- **Location:** `src/protocol/bedrock/session.goose:916-935` (compare against `disconnect_bedrock_peer_with_world` in `src/protocol/bedrock/poll.goose:234-320`)
- **Missing cleanup on kick:**
  1. **NetherNet slot leak:** Never calls `nethernet_release_slot(nn_slot)` (`poll.goose:268`). Kicking 16 NetherNet players permanently exhausts all `NN_MAX_PEERS = 16` slots (`src/protocol/bedrock/nethernet/types.goose`), blocking all future Bedrock NetherNet logins until server restart.
  2. **Buffer/window retention:** Never calls `reset_peer_reasm(i)`, `reset_peer_retx(i)`, `reset_retx_window(i)`, `reset_peer_recv_win(i)`, `clear_peer_open_dim(i)`, or clears `chunk_q_cx`/`chunk_q_cz`.
  3. **Gameplay/security state leaks:** Never calls `anticheat::forget()`, `player_persistence::save_player_by_uuid()`, `boat::dismount_player()` / `minecart::dismount_player()`, `plugin::emit_actor(PlayerLeave)`, or broadcasts `RemoveActor` / `PlayerListRemove` to remaining peers.

### L2. `java_proto::kick_player` Bypasses `disconnect_java_conn` (`P1 — HIGH`)
- **Location:** `src/protocol/java/transport_vitals.goose:579-597` (compare against `disconnect_java_conn` in `src/protocol/java/poll.goose:69-151`)
- **Missing cleanup on kick:** Closes `c.fd` and calls `player::release_skin_slot`, but skips clearing `c.tx_buf`/`c.rx_buf`/`c.chunk_queue`, returning cursor/crafting/enchanting items, `close_open_barrel_for_conn`, `boat::dismount_player`, `anticheat::forget`, `player_persistence::save_player_by_uuid`, and `PlayerInfoRemove`/`RemoveEntity` broadcasts.

### L3. Native Async HTTP Job Slot & `resp_buf` Leak on Unpolled Jobs (`P2 — LOW / LATENT`)
- **Location:** `src/native/lw_net_console_http.c:308-387`
- **Mechanism:** `lw_http_async_start()` properly closes its Win32 thread handle (`CloseHandle(th)` at line `357`), and `lw_http_async_poll()` frees `j->resp_buf` (`line 381`). However, there is no TTL/reaper for completed jobs (`state == 2`) that are never polled: if a caller abandons a `job_id` (e.g., player disconnects mid-request), the job slot in `g_lw_async_http` is permanently occupied and `j->resp_buf` (up to `4 MiB`) leaks. (Currently latent because `lw_http_async_start` has no active runtime callers yet.)

### L4. Verified Clean Subsystems (Zero Leaks Observed in Static Audit)
- **Entity stores:** `drops::compact_dead` (`src/entity/drops/store.goose:154-175`, called in `physics.goose:260,414`), `falling::compact_dead` (`src/entity/falling.goose:329,578`), `combat_sim::store_projectile_slot` (`src/entity/combat_sim/projectiles_spawn.goose:156-169`, bounded by `PROJ_MAX_ACTIVE` with slot reuse; `push_projectile_hit` ring-capped at `PROJ_MAX_HITS`, `projectiles.goose:271-281`), `combat_sim::compact_primed_tnt` (`explosions.goose:432-446`, called in `tick_world.goose:483` & `crossplay/entities.goose:508,527`), `minecart::compact` (`src/entity/vehicle/minecart.goose:509-518`, called in `crossplay/entities.goose:759,776`), `mob::spawn_with_options_dim` (`src/entity/mob/lifecycle.goose:72-84,117-128`, recycles settled dead slots + `release_mob_path`).
- **Anti-cheat:** `anticheat::ensure_slot` / `forget` / `decay_all` (`src/gameplay/anticheat/engine.goose:29-42,67-82`) properly recycles `!active` slots.
- **Sockets & HTTP helpers:** `resourcepack_http.goose:34,44-53,121-190` (fixed 16-slot table, timeout + `net::close`), `nethernet/signaling_http.goose:462-559` (fixed 16-slot table, `NN_HTTP_IDLE_TIMEOUT_NS` + `net::close`), `bedrock/poll.goose:642-645` (20s idle timeout calling `disconnect_bedrock_peer_with_world`), `java/poll.goose:306-315` (KeepAlive timeout calling `disconnect_java_conn`), `java/types.goose:226-237` and `bedrock/types.goose:265-277` (`stop()` closes all sockets).
- **Native C bridges:** `lw_net.c` (thread-local deflate scratch, `free(ob.data)` on all exits), `lw_png.c` (all error paths free `idat_buf`/`raw.data`/`prev`/`curr`/`rgba`), `lw_steel_bridge.c` (`fn_cfree`/`fn_bfree` paired on all exits, `release_steel_if_idle` called in `src/server/tick_players.goose:527-529`), `lw_ext_bridge.c` (paired `calloc`/`free`).

---

## 5. Soak Tooling Audit (`tools/bench/bench_soak.py`)

| Area | Current Behavior (`tools/bench/bench_soak.py`) | Gap / Risk |
| :--- | :--- | :--- |
| **Handle / FD Leak Detection** | `sample_process_memory_bytes()` (`lines 58-112`) reads only `WorkingSetSize`, `PrivateUsage`, `PeakWorkingSetSize` (Windows) / `VmRSS`, `VmData` (Linux) | **Zero OS handle / FD sampling** (`GetProcessHandleCount` on Windows, `/proc/<pid>/fd` on Linux). Socket/thread/file handle leaks go undetected until OS limit crash. |
| **Tick Warmup Filtering** | `evaluate_flatness()` excludes `warmup_sec` (`line 149`), but tick parsing (`lines 570-575`) parses **all** `LW_BENCH` lines from `tick=1` | Cold-start & bot-join ticks contaminate `mean_ms`, `p95_ms`, `p99_ms`, `max_ms`, and `ticks_over_50ms`. |
| **Dispersion & Provenance** | `summarize_ticks()` (`lines 190-210`) lacks `stdev`/`IQR`; output JSON (`lines 592-606`) omits `git_commit`, `git_dirty`, `binary_sha256`, `execution_slot` | Violates `06-testing-oracle-and-performance.md` §32.1 & §32.8. |
| **Soak Workload Realism** | `run_soak()` hardcodes `world.type: superflat`, `persistence: false`, `weatherCycle: false`, `skinSource: none` (`lines 490-516`), and `SoakBotPool` keeps static bots oscillating `±0.15` blocks (`line 368`) | **Completely misses**: `Manager.players` join/leave churn leak (`U1`), kick cleanup leaks (`L1`/`L2`), overworld async chunkgen + eviction (`U4`), `pending_light_edits` (`U2`), autosave/persistence I/O, and Bedrock/NetherNet peers. |
| **Shutdown Verification** | `proc.terminate()` (`line 560`) forcefully terminates the process on Windows (`TerminateProcess`) | Never verifies clean `stop_server()` shutdown, dirty-chunk flush, or zero crash-on-exit. |
| **Memory Metric Bias** | Both `rss_slope` and `private_slope` use identical `64 KiB/min` threshold (`line 170`), and `private_bytes` is only reported as drift/slope (no start/end/peak MiB) | `64 KiB/min` = `3.75 MiB/hr` allows slow leaks to pass a 1-hour run if `max_drift_mib` is `16.0 MiB`. |

---

## 6. Concrete Gap Closure Plan

1. **P0 — Fix `player::Manager.players` Slot Recycling (`src/entity/player/inventory.goose`, `src/entity/player/types.goose`, `src/protocol/java/waypoints.goose`):**
   - Reuse offline slots (`!mgr.players[i].online`) in `spawn_player()` (resetting the `Player` struct and corresponding `s.waypoints[i]` slot), or swap-remove offline players when safe after disconnect.
   - Complete the `PlayerSkinData` callsite migration (`VP-PF03` P1) to delete the legacy `~26.7 KiB` inline skin/cape buffers from `Player`, shrinking `Player` from `28,529 B -> ~1.8 KiB`.
2. **P0 — Unify Kick & Disconnect Paths (`src/protocol/bedrock/session.goose:916`, `src/protocol/java/transport_vitals.goose:579`):**
   - Route `bedrock_proto::kick_player` through `disconnect_bedrock_peer_with_world()` (or call `nethernet_release_slot`, `reset_peer_*`, `clear_peer_open_dim`, `anticheat::forget`, vehicle dismount, persistence save, and actor/list removal).
   - Route `java_proto::kick_player` through `disconnect_java_conn()` after flushing the disconnect/kick packet.
3. **P1 — Bound `World.pending_light_edits` & Evict Offline Command State:**
   - Add a hard cap (e.g., `8192`) + fallback to `queue_dirty_light(w, dim, cx, cz)` on overflow in `src/world/world/support_predicates.goose:194` so `pending_light_edits` can never grow unboundedly.
   - Persist and evict offline entries (or apply an LRU cap) in `advancement_store.goose` and `recipe_book.goose`.
4. **P1 — Harden `tools/bench/bench_soak.py`:**
   - Add OS handle/FD count sampling (`GetProcessHandleCount` on Windows, `/proc/<pid>/fd` on Linux) with a strict flatness/leak gate (`handle_drift <= 8`).
   - Exclude ticks during `warmup_sec` (by `tick > warmup_sec * 20` or `end_ns` delta) from `summarize_ticks()`, add `stdev`/`iqr`, and record `git_commit`, `git_dirty`, `binary_sha256`, `execution_slot`, and `private_start_mib`/`private_end_mib`/`private_peak_mib`.
   - Add churn/realism flags: `--churn-interval-sec` (periodic bot disconnect + reconnect with rotating usernames), `--world-type overworld`, `--persistence`, and `--move-mode explore` (crossing chunk boundaries to exercise async worldgen + `evict_far_chunks_multiplayer_budgeted`).
   - Tighten default steady-state `private_slope` threshold (e.g., `<= 16 KiB/min`) and test clean shutdown via console `stop` before `terminate()`.
5. **P0 — Re-Run Exclusive-Slot 1-Hour Soak on Current `HEAD` (Post-Fixes):**
   - Execute exclusive-slot 1-hour soak (`--bots 20`, `--churn-interval-sec 15`, `--world-type overworld`, `--persistence`) on `main` after `U1`/`L1`/`L2` are fixed, restore canonical results tracking (fixing `bench/RESULTS.md` references), and record full provenance in `docs/PERF_LOG.md`.
6. **P2 — High-Water Pool Hygiene:**
   - Remove the `s.conns.len >= 32` reuse floor in `src/protocol/java/poll.goose:210` (always reuse closed slots immediately) and pop trailing closed slots during maintenance.
   - Add periodic budgeted `chunk::compact_block_sections()` for edited chunks before eviction, and add a TTL reaper for unpolled `state == 2` slots in `src/native/lw_net_console_http.c`.
