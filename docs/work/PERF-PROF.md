# S10-PERF-PROF — Sampling Profiler & Goose `--bce-lines` Audit

- **Agent**: `S10-PERF-PROF` (Squad 10, Subagent #2)
- **Baseline**: `main` @ `836d04f` (isolated worktree `.cache/worktrees/s10_perf_prof`, branch `wp/s10-perf-prof`)
- **Compiler**: `goose v2026.4 (runtime dce889723a23)`
- **Diagnostics Command**: `goose check --bce-lines --stacks --stats livingworld.goose`
- **Helper Tool**: `tools/bench/profile_bce.py` (in worktree `wp/s10-perf-prof`)
- **Raw / Parsed Scratch**: `.cache/tmp/PERF-PROF/bce_clean.txt`, `.cache/tmp/PERF-PROF/bce_summary.json`

---

## 1. Executive Summary & Compiler Telemetry

`goose check --bce-lines --stacks --stats livingworld.goose` parsed **4,312 top-level declarations across 213 files** (`3,739` specializations, `5,276` inlines at `-O2`):

| Metric | Elided | Kept | Total | Elision Rate |
|---|---:|---:|---:|---:|
| Index bounds checks | 4,909 | **2,742** | 7,651 | 64.16% |
| Slice bounds checks | 1,164 | **156** | 1,320 | 88.18% |
| **Total bounds checks** | **6,073** | **2,898** | **8,971** | **67.70%** |

- **Data-stack footprint (`--stacks`)**: `66` main data stacks + `97` global stacks = **`163` regions** (`2 GB` reserved per stack, `GS_MAX_STACKS 1024`, `thread cap: none, no workers`).
- **`checkfree fn` adoption**: **`0` files** in `src/` currently declare `checkfree fn` or Goose index types (`uN in a` / `uN upto a`).

---

## 2. Subsystem & Hot-Path BCE Breakdown

### 2.1 By Subsystem (ranked by remaining kept checks)

| Subsystem | Kept | Elided | Files | Share of Kept |
|---|---:|---:|---:|---:|
| `src/protocol` | **1,582** | 2,213 | 55 | 54.59% |
| `src/command` | **446** | 626 | 12 | 15.39% |
| `src/world` | **406** | 976 | 28 | 14.01% |
| `src/entity` | **273** | 1,093 | 27 | 9.42% |
| Goose stdlib (`C:/...`) | **85** | 103 | 4 | 2.93% |
| `src/gameplay` | **70** | 824 | 14 | 2.42% |
| `src/core` | **28** | 211 | 9 | 0.97% |
| `src/server` | **7** | 18 | 2 | 0.24% |
| `livingworld.goose` | **1** | 4 | 1 | 0.03% |
| `src/plugin` | **0** | 5 | 1 | 0.00% |

### 2.2 Target Hot Paths (`livingworld.goose`, `server_loop`, `spatial`, `world/**`, `protocol/**`)

| Rank | File | Kept | Elided | Primary Root Cause |
|---:|---|---:|---:|---|
| 1 | `src/protocol/java/play_actions_containers.goose` | **292** | 204 | Repeated `pmgr.players[c.player_idx].inventory[inv_idx]` without caching `let p .= pmgr.players[c.player_idx]` |
| 2 | `src/protocol/java/play_actions.goose` | **244** | 66 | Repeated `pmgr.players[c.player_idx]` & `mobs.mobs[midx]` across handler branches |
| 3 | `src/world/redstone/types.goose` | **166** | 31 | `rs_kind` (112 kept) & `rs_flags` (25 kept) index `g_rs_*_cache[idx]` with plain `i64` returned from `rs_ensure_cached` |
| 4 | `src/protocol/java/play_world.goose` | **128** | 34 | `pmgr.players[c.player_idx]` + unguarded `payload[n1]` slice indexing |
| 5 | `src/protocol/java/play_world_break.goose` | **108** | 30 | `pmgr.players[c.player_idx].inventory[slot]` repeated across drop/swap paths |
| 6 | `src/protocol/java/play_world_place.goose` | **98** | 48 | `pmgr.players[c.player_idx]` and block-placement table indexing |
| 7 | `src/world/chunk.goose` | **68** | 123 | `c.block_secs[sec]`, `c.light_secs[sec]`, `g_block_secs[tag].data[off]`, `g_light_secs[tag].data[off]` (plain `i32` pool tags & unasserted `idx`) |
| 8 | `src/protocol/bedrock/play_blocks.goose` | **57** | 170 | `s.peers[pi]` / `pmgr.players[pidx]` across block-click & break paths |
| 9 | `src/protocol/bedrock/play_inventory.goose` | **49** | 66 | Slot & peer array indexing without local ref binding |
| 10 | `src/protocol/bedrock/session.goose` | **47** | 75 | `s.peers[i]` & `pmgr.players[pidx]` re-indexed after calls |
| 11 | `src/world/light/recompute_3x3.goose` | **22** | 56 | `chunks[center_idx]` & `chunks[ni]` checked for `< 0` but not `< chunks.len` |
| 12 | `src/world/redstone/propagate.goose` | **20** | 28 | BFS queue/neighbor indexing |
| 13 | `src/server/server_loop.goose` | **7** | 14 | `players.players[pi]` (L310, 320, 322, 323, 332, 334) + `g_prev_hp[pi]`/`g_prev_food[pi]` (L322-323) |
| 14 | `src/protocol/crossplay/sync.goose` | **6** | 42 | `bsrv.peers[i]` (L248), `bsrv.pending_chats[bi]` (L268), `pmgr.players[i/j]` (L501, 505, 533, 616) |
| 15 | `src/protocol/codec.goose` | **5** | 4 | `read_i32` L30 (2), `read_i64` L86 (1), `read_string` L107 (2) — `at` is `i64` without `at >= 0` guard |
| 16 | `src/entity/spatial.goose` | **2** | 19 | `resolve_pushes_with_scratch` L76 (`bodies[j]`) & L96 (`next[j]`) — indirect index `j` from `head[b]`/`next[j]` |
| 17 | `livingworld.goose` | **1** | 4 | `L21: let argv = args();` |

---

## 3. Data-Stack Allocation Hotspots (`goose check --stacks`)

Total: **66 main data stacks + 97 global stacks = 163 regions**. Top hot-path 20 Hz and protocol stack consumers:

| Rank | Function | Own Stacks | With Callees | Notes / Remediation |
|---:|---|---:|---:|---|
| 1 | `main` | 34 | 66 | CLI/startup root; delegates to `server::run_loop` |
| 2 | `server::run_loop` | 3 | 32 | Outer server loop |
| 3 | `server::tick_once` | 4 | 31 | 20 Hz tick root; dominates live stack watermark via `bedrock_proto::poll` (31) and `java_proto::poll` (20) |
| 4 | `bedrock_proto::send_spawn_bootstrap` | 21 | 27 | 21 local `T[>..]` buffers; reuse a single scratch `u8[>..<]` cleared per packet |
| 5 | `bedrock_proto::nn_build_identity_attr` | 18 | 18 | 18 local growable buffers for SDP/NetherNet attribute formatting |
| 6 | `bedrock_proto::handle_inventory_transaction` | 8 | 20 | 8 local buffers in per-packet Bedrock handler |
| 7 | `bedrock_proto::handle_sub_chunk_request` | 8 | 13 | 8 local buffers during chunk streaming |
| 8 | `crossplay::sync_player_positions` | 7 | 17 | **Runs every 20 Hz tick** (`tail` phase); 7 own data stacks should be moved to reusable module scratch buffers |
| 9 | `bedrock_proto::break_block_bedrock` | 7 | 20 | 7 local buffers in block-break path |
| 10 | `java_proto::poll` | 6 | 20 | **Runs every 20 Hz tick** (`input` phase, 41.45% of tick work) |
| 11 | `crossplay::sync_player_combat` | 5 | 10 | **Runs twice per 20 Hz tick** (`input` + `entities` phases) |
| 12 | `randomticks::advance_crop_age` | 4 | 4 | Called from `randomticks::tick_block_collect_drops` (3 own, 12 with callees) in `random` phase (26.52% of tick work) |
| 13 | `codec::frame_java_packet` | 1 | 1 | `var id_buf: u8[>..] = [];` (L129) allocates a data stack for a 1–5 byte VarInt on every framed Java packet; replace with `u8[..5]` fixed inline buffer |

> Note: `spatial::resolve_player_pushes` (`src/entity/spatial.goose:112`) allocates 5 local growable arrays (`pushes`, `next`, `acc_x`, `acc_z`, `touched`) and copies `Player` structs by value (`let p = pmgr.players[i]`), but is currently unreferenced in `livingworld.goose` (`crossplay::tick_player_push` runs an O(N^2) loop instead).

---

## 4. Telemetry Hooks Audit (`--bench-profile` / `--profile-tick`)

### 4.1 Repository State Discrepancy
- On **`main` (`836d04f`)**, `--bench-profile`, `LW_PROFILE`, and `--profile-tick` are **not yet committed** (`src/server/server_loop.goose` only has `bench_metrics: bool`).
- In the **uncommitted working tree** (`D:\LivingWorld-New`), the hooks are implemented at:
  - `src/server/server_loop.goose:62` (`bench_profile: bool`), `L215, 242, 279, 302, 442, 505, 652` (6-phase `rt.profile_ns: i64[6]` capture)
  - `src/server/server.goose:299-302` (`LW_PROFILE tick=... input=... scheduled=... random=... players=... entities=... tail=...`)
  - `tools/bench/bench_mspt.py:58, 424, 450, 467, 490-497, 567-578, 883, 895, 903` (`--profile-tick` CLI flag + strict partition invariant check)

### 4.2 Measured Tick-Phase Share (2-bot creative movement, 200 measured ticks)
From `.cache/p0-next/profile-before.json` (`0.331788 ms` mean) and `.cache/p0-next/profile-after.json` (`0.312455 ms` mean, workload SHA256 `715313dc...`):

| Rank | Phase | Before Mean (ms) | After Mean (ms) | After p95 (ms) | Share of Mean Tick | Primary Subsystems Included |
|---:|---|---:|---:|---:|---:|---|
| 1 | `input` | 0.135249 | **0.129517** | 0.194380 | **41.45%** | `java_proto::poll`, `resourcepack::poll_pack_http`, `bedrock_proto::poll`, `tick_command_instant_health`, `flush_cross_edition_events`, `sync_player_combat`, `sync_cooldown_hud` |
| 2 | `random` | 0.098592 | **0.082879** | 0.103540 | **26.52%** | `randomticks::tick_world_near_players_collect_drops` (16x16x384 chunk sampling + block lookups) |
| 3 | `tail` | 0.048876 | **0.049765** | 0.084035 | **15.93%** | `sync_player_positions`, `sync_drops`, `sync_mobs`, `anticheat::decay_all`, `flush_all_tx`, eviction/autosave |
| 4 | `entities` | 0.041804 | **0.042891** | 0.080405 | **13.73%** | `mob::tick_all`, projectiles, explosions, TNT, minecarts, `mobspawn::spawn_tick`, `drops::tick_world` |
| 5 | `players` | 0.005270 | **0.005587** | 0.008005 | **1.79%** | `falling::tick_world` (!), `crack::tick` (!), `player::tick_all_with_rules`, `tick_player_environment`, `sync_player_effects`, `tick_player_push` |
| 6 | `scheduled` | 0.001998 | **0.001818** | 0.002800 | **0.58%** | `world::tick_budgeted`, `falling::spawn_due`, `redstone::tick_scheduled`, `fluid::tick_scheduled`, `dripleaf`, `sync_relit_chunks`, `tick_furnaces` |

### 4.3 Audit Findings & Concrete Fixes for Telemetry Hooks
1. **Verified strengths**: Exact partition invariant (`sum(profile_rows[t]) == work_ns` verified on every tick), zero overhead when `bench_profile == false` (no extra `clock_ns()` calls), cleanly separated from unprofiled A/B/B/A runs.
2. **Misattributed work in `players` phase**: `profile_ns[2]` (`random`) ends at `server_loop.goose:302`, so `broadcast_block_changes`, `falling::tick_world`, and `crack::tick` (L306-324) are billed to `players` (`profile_ns[3]`) rather than `entities` or `scheduled`.
3. **Coarse `input` (41.45%) and `tail` (15.93%) buckets**: Split `input` into `java_poll`, `bedrock_poll`, and `crossplay_pre`, and split `tail` into `sync_broadcasts` and `tx_flush` + `maintenance` so 57% of tick time isn't opaque.
4. **Summary stats gap in `bench_mspt.py`**: `phase_profile` currently emits only `mean_ms` and `p95_ms`; add `p50_ms`, `p99_ms`, `max_ms`, and `share_pct` so tail spikes (e.g., tick 210 `input=1.327 ms` in `profile-before.json`) are immediately visible.
5. **Host CPU profiler gap**: Per `bench/RESULTS.md`, Windows `WPR` + `tracerpt` captures raw CPU sample events (0 lost) but lacks WPA/xperf symbol attribution on this host; `goose build --debug` + `llvm-symbolizer` / `Superluminal` / `Tracy` / `ETW` symbol resolution or finer Goose-side phase counters are required for per-function attribution.

---

## 5. Ranked `checkfree fn` Candidates (with Safety Invariants)

Per Goose Reference §15 (`checkfree fn`), every call inside a `checkfree fn` must target another `checkfree fn`, builtin, or `extern fn`, and all bounds checks must be statically proved unnecessary (via `assert(...)`, `for i in xs.len`, fixed-array constants, Euclidean `%`, or index types `uN in a`).

### Tier 1 — Immediate `checkfree fn` (Already 0 Kept Checks or Leaf Pure Helpers)

| # | Location | Function | Current BCE (elided/kept) | Safety Invariant / Required Change |
|---:|---|---|---:|---|
| 1 | `src/entity/spatial.goose:39` | `cell_hash(cx, cz)` | 0 / 0 | Pure bitwise mask `(h & 127) as i64`; guaranteed in `[0, 127]` for all `i32`. Add `checkfree` directly. |
| 2 | `src/entity/spatial.goose:46` | `clamp_f64(v, lo, hi)` | 0 / 0 | Pure branchless scalar clamp. Add `checkfree` directly. |
| 3 | `src/protocol/codec.goose:112` | `pack_pos(x, y, z)` / `unpack_pos(v)` (`L119`) | 0 / 0 | Pure bit-packing/sign-extension. Add `checkfree` directly. |
| 4 | `src/world/chunk.goose:48` | `encode_uniform_block`, `decode_uniform_block`, `encode_uniform_light`, `decode_uniform_light` (`L48-63`) | 0 / 0 | Pure integer tag codecs called on every chunk read/write. Add `checkfree` directly so callers (`get_block_idx` etc.) can become `checkfree`. |
| 5 | `src/protocol/bedrock/nethernet/stun.goose:158` | `nn_parse_ipv4_octets` | **69 / 0** | Already 0 kept checks! Add `checkfree` to lock in zero-check regression guard. |
| 6 | `src/protocol/bedrock/raknet.goose:33` | `retx_store` | **42 / 0** | Already 0 kept checks; lock in with `checkfree`. |
| 7 | `src/world/redstone/propagate.goose:19` | `find_wire_idx` | **30 / 0** | Already 0 kept checks; lock in with `checkfree`. |
| 8 | `src/protocol/bedrock_packets/raknet.goose:241,257` | `decompress_game_batch`, `decompress_nethernet_batch` | **20 / 0**, **12 / 0** | Already 0 kept checks; lock in with `checkfree`. |

### Tier 2 — High-Impact Hot-Path `checkfree fn` Conversions (1–3 Line Invariant Guards)

| # | Location | Function | Kept Checks Eliminated | Exact Safety Invariant & Refactor |
|---:|---|---|---:|---|
| 9 | `src/world/redstone/types.goose:376,381` | `rs_flags(id)`, `rs_kind(id)` | **137** (25 + 112) | Convert `g_rs_flag_cache` / `g_rs_kind_cache` to fixed `u8[65536]` (or return `u32 in g_rs_kind_cache` from `rs_ensure_cached`). Since `id: u16` is always `< 65536`, indexing a `u8[65536]` array is provably check-free. |
| 10 | `src/world/chunk.goose:233,237,241,277,296,336` | `get_block_sec_at`, `get_light_sec_at`, `get_block_idx`, `get_light_idx`, `get_sky_light_idx`, `get_block_light_idx` | **~16–24** (called millions of times/s in `random` & `light`) | Assert `idx >= 0 && idx < CHUNK_VOLUME` (proves `sec = (idx >> 12)` in `0..23` and `idx & 4095` in `0..4095`) and `tag < g_block_secs.len` (or store `u32 in g_block_secs` / `u32 in g_light_secs` since section pools are grow-only `T[>..]`). |
| 11 | `src/world/chunk.goose:300,340,376` | `set_sky_light_idx`, `set_block_light_idx`, `set_section_sky_light` | **22** (9 + 10 + 3) | Same `idx` range assert + pool slot bound `tag < g_light_secs.len`; mark `alloc_light_sec` helper or hoist allocation out of inner checkfree write path. |
| 12 | `src/world/light/recompute_3x3.goose:11` | `recompute_3x3` | **22** | Change `if center_idx < 0` (L13) to `if center_idx < 0 || center_idx >= chunks.len` and each neighbor guard `if grid[k] >= 0` (L28, 35, 42, 49, 105, 122, 139, 156) to `if grid[k] >= 0 && grid[k] < chunks.len`. |
| 13 | `src/protocol/codec.goose:24,75,93` | `read_i32`, `read_i64`, `read_string` | **5** (every inbound Java/Bedrock packet field) | Add `if at < 0 { return 0, 0, false; }` at function entry. Combined with `if at + num_read >= data.len`, compiler proves `0 <= at + num_read < data.len` and `0 <= start <= end <= data.len` -> 0 kept checks, `checkfree fn` ready. |
| 14 | `src/entity/spatial.goose:53` | `resolve_pushes_with_scratch` | **2** | Add `assert(next.len == bodies.len)` after the init loop and guard the linked-list walk with `while j >= 0 && j < bodies.len` (L74). Eliminates L76 (`bodies[j]`) and L96 (`next[j]`) checks -> `checkfree fn` ready (calls only `cell_hash`, `floor`, `abs`, `sqrt`, all `checkfree`/`extern`). |
| 15 | `src/protocol/java/play_actions_containers.goose:41`, `play_actions.goose:35`, `play_world.goose:286,691`, `play_world_break.goose:22` | Java play packet handlers | **~772** (largest single BCE win in repo) | Not `checkfree fn` (call world/protocol mutators), but binding `let p .= pmgr.players[c.player_idx];` once after `if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }` removes ~700+ repeated bounds checks in `input` phase. |

---

## 6. Interface Change Requests (Out of Owned Paths)

Per `docs/SUBAGENT_RULES.md`, all code edits to `src/` and `tools/bench/bench_mspt.py` are outside `S10-PERF-PROF`'s owned paths. Recommended follow-up WPs:
1. **WP `PERF-BCE-CHUNK`**: Add `idx`/`tag` invariants and `checkfree fn` to `src/world/chunk.goose`, `src/world/light/recompute_3x3.goose`, and `src/world/redstone/types.goose` (`~225` kept checks removed on `random` + `light` + `redstone` hot paths).
2. **WP `PERF-BCE-JAVA`**: Bind `let p .= pmgr.players[c.player_idx];` in `src/protocol/java/play_*.goose` and replace `u8[>..]` with `u8[..5]` in `codec::frame_java_packet` + `at >= 0` guards in `src/protocol/codec.goose` (`~777` kept checks + 1 hot data stack removed in `input` phase).
3. **WP `PERF-PROF-HOOKS`**: Commit the `--bench-profile` / `--profile-tick` hooks to `main`, move `falling`/`crack` out of the `players` bucket, sub-split `input` (`java_poll`/`bedrock_poll`/`crossplay_pre`), and add `p50`/`p99`/`max`/`share_pct` to `tools/bench/bench_mspt.py`.
