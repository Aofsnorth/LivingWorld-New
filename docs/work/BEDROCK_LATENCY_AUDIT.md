# Bedrock 26.66 (Protocol 2225) NetherNet & Chunk-Streaming Latency Audit

- **Scope**: Read-only code audit of Bedrock Edition (Protocol 2225 / v1.26.66) NetherNet transport, RakNet fallback, UDP polling cadence, chunk/subchunk streaming, and synchronous SteelMC terrain generation on `LivingWorld-New` (baseline `main @ 49d7972`).
- **Objective**: Identify exact code-level root causes of join, movement, and chunk-streaming latency and define a prioritized, verifiable 3-phase optimization plan without modifying runtime code.

---

## 1. Executive Summary & Top Bottlenecks

| Rank | Severity | Bottleneck | Primary Code Location | User-Visible Symptom |
| :--- | :--- | :--- | :--- | :--- |
| **1** | **P0 (Critical)** | **Fire-and-forget NetherNet SCTP**: zero retransmission queue, ignored SACKs, zero cwnd/pacing, and silent drop >281 KB | `src/protocol/bedrock/nethernet/sctp.goose:228-230`, `src/protocol/bedrock/nethernet/dtls.goose:292-336`, `src/protocol/bedrock/raknet.goose:85-106` | Permanent chunk-streaming stalls / void holes under any UDP packet loss or burst overflow |
| **2** | **P0 (Critical)** | **Synchronous SteelMC chunkgen + 3x3 relighting on the 20 Hz tick thread**, aggravated by a 3-second idle teardown and unbudgeted `ensure_chunk` in `handle_sub_chunk_request` | `src/world/world/chunks.goose:54-83`, `src/world/terrain/overworld.goose:24-66,272-298`, `src/server/server_loop.goose:661-663`, `src/protocol/bedrock/handshake.goose:413-450` | 50–500+ ms tick freezes on join, movement, and after every 3s pause |
| **3** | **P0 (Critical)** | **Redundant 256-column skylight heightmap recomputation per SubChunkEntry (up to 24x per chunk)** + fixed 8-bit SubChunk v9 palettes (up to 8x payload bloat) + unsplit `PK_SUB_CHUNK` responses | `src/protocol/bedrock_packets/chunks.goose:212-352,399-511`, `src/protocol/bedrock/handshake.goose:427-449` | Extreme CPU spikes and oversized UDP bursts during initial join and flying |
| **4** | **P1 (High)** | **Sub-tick 2ms poll loop fires `pump_peer_chunks(..., 16)` up to ~20x/tick** with zero transport backpressure, plus broken queue compaction and silent drops at 512 entries | `src/server/server.goose:325-341`, `src/protocol/bedrock/poll.goose:222-240,406-408`, `src/protocol/bedrock/session.goose:348-385` | UDP socket buffer bursts, RakNet 512-slot retx ring wrap-around, dropped border chunks at `viewDistance >= 8` |
| **5** | **P1 (High)** | **Zero outbound GamePacket batch coalescing** + pure-Goose bit-by-bit SCTP CRC-32C + per-send `getsockname()` syscall | `src/protocol/bedrock_packets/raknet.goose:220-243`, `src/protocol/bedrock/nethernet/sctp_chunks.goose:74-113`, `src/native/lw_net.c:446-490` | High per-packet CPU/syscall overhead during join bootstrap and entity/chunk streaming |

---

## 2. Detailed Root-Cause Audit

### 2.1 NetherNet SCTP & DTLS Transport Layer

1. **No SCTP Retransmission, No Congestion Control (`cwnd`), and Ignored SACKs**
   - **`src/protocol/bedrock/nethernet/sctp.goose:228-230`** (`sctp_handle_packet`):
     ```goose
     } else if chunk_type == SCTP_CHUNK_SACK {
         // Accepted without reply
     ```
     Incoming `SACK` chunks (cumulative TSN ACK, advertised receiver window `a_rwnd`, gap ACK blocks) are completely discarded. `SctpAssoc` (`src/protocol/bedrock/nethernet/sctp_chunks.goose:55-71`) stores no un-ACKed TSN ring, no `cwnd`, no `ssthresh`, no `flightsize`, and no SRTT/RTO timer.
   - **`src/protocol/bedrock/raknet.goose:85-90`** (`tick_retx`):
     Explicitly skips NetherNet peers (`if !s.peers[pi].active || s.peers[pi].is_nethernet || ... { continue; }`).
   - **`src/protocol/bedrock/nethernet/dtls.goose:292-336`** (`dtls_send_nethernet_reliable`):
     Slices every outbound batch into `DTLS_SCTP_SEG_MAX = 1100` byte segments (`dtls.goose:41`), encrypts each segment into its own DTLS 1.2 AES-128-GCM record, and blasts every segment synchronously via `net::udp_sendto` in a tight loop (`while seg_idx < total_segs`) with zero pacing or window gating.
   - **Impact**: If even a single UDP datagram is dropped by the OS kernel (`SO_RCVBUF`/`SO_SNDBUF` = 512 KB in `src/native/lw_net.c:328-330,360-362`) or network path, Bedrock's `ReliableDataChannel` (ordered stream 0) stalls permanently on head-of-line blocking because the missing TSN is never retransmitted.
   - **Silent Oversize Drop (`dtls.goose:315-316`)**:
     `let total_segs = (wire.len + DTLS_SCTP_SEG_MAX - 1) / DTLS_SCTP_SEG_MAX; if total_segs > 256 { return; }`. Any compressed packet batch exceeding `256 * 1100 = 281,600` bytes (achievable on a large `PK_SUB_CHUNK` response) is **silently dropped** without logging or splitting.

2. **Inbound SCTP Out-of-Order TSN Drop & Unbatched Immediate SACKs**
   - **`src/protocol/bedrock/nethernet/sctp.goose:248-256`** (`sctp_handle_packet`):
     `let is_dup = assoc.has_remote_tsn && !sctp_tsn_after(tsn, assoc.remote_tsn);` immediately advances `assoc.remote_tsn = tsn` on any higher TSN. If client UDP datagrams arrive out of order (TSN `N+1` before TSN `N`), TSN `N` is falsely classified as a duplicate and permanently dropped, while the server ACKs `N+1` cumulatively.
   - **`src/protocol/bedrock/nethernet/sctp.goose:58-129`** (`sctp_handle_binary_payload`):
     Uses a single `assoc.frag_buf` (`u8[..262144]`) and resets the entire reassembly state if Mojang's descending segment counter `hdr != assoc.sctp_seg_rem - 1` (`sctp.goose:98-104`).
   - **`src/protocol/bedrock/nethernet/sctp.goose:255,272-275`** + **`src/protocol/bedrock/nethernet.goose:228-235`**:
     Sets `need_sack = true` on every single inbound `DATA` chunk and immediately encrypts + sends a standalone SACK UDP datagram (1 SACK per DATA packet instead of RFC 4960 delayed SACK every 2nd packet or 200ms), doubling DTLS AES-GCM and UDP syscall load on inbound traffic.

3. **Bit-by-Bit Pure-Goose CRC-32C & Per-Send `getsockname()` Syscall**
   - **`src/protocol/bedrock/nethernet/sctp_chunks.goose:74-113`** (`sctp_crc32c_step`, `sctp_crc32c`, `sctp_crc32c_packet`, `sctp_finalize_packet`):
     Computes Castagnoli CRC-32C 1 bit at a time (8 branchy iterations per byte, no 256-entry lookup table and no native C / hardware `crc32` intrinsic). For 1 MB of chunk traffic, this executes ~8.4M loop iterations in Goose on TX alone.
   - **`src/native/lw_net.c:446-490`** (`lw_udp_sendto`):
     Calls `getsockname()` on **every single UDP datagram** (`lw_net.c:448-451`) to detect IPv6 vs IPv4 socket family, and re-parses the ASCII IP string (`lw_parse_ipv4` / `inet_pton`) on every send instead of caching socket family and resolved `sockaddr_storage` per peer.
   - **`src/protocol/bedrock/nethernet/dtls.goose:173-204,326-333`** (`dtls_encrypt_record`, `dtls_send_nethernet_reliable`):
     Allocates 6 fresh dynamic builders (`sctp_pkt`, `dtls_pkt`, `explicit_nonce`, `nonce`, `aad`, `cipher_and_tag`) per 1,100-byte segment instead of reusing module-level scratch buffers.

4. **Zero Outbound GamePacket Batch Coalescing**
   - **`src/protocol/bedrock_packets/raknet.goose:220-243`** (`wrap_game_batch_framed`, `wrap_game_batch`):
     Although `wrap_game_batch_framed` exists, every caller in `src/protocol/bedrock/session.goose` (`send_start_game_sequence:36-57`, `send_spawn_bootstrap:68-346`, `pump_peer_chunks:361-385`) and `src/protocol/bedrock/raknet.goose` (`broadcast_game_packet:165-171`) wraps **one packet per `0xFE` batch** and invokes `send_reliable` immediately.
   - **Impact**: During `send_spawn_bootstrap`, 20+ control packets (including a duplicate `encode_update_abilities` at `session.goose:105` and `session.goose:130`) plus up to 25 `LevelChunk` skeletons and all AOI mobs/drops/players each trigger separate Flate compression (`>= 256` bytes), separate SCTP CRC-32C, separate DTLS AES-GCM encryption, and separate `udp_sendto` syscalls.

---

### 2.2 Synchronous SteelMC Chunk Generation & 20 Hz Tick-Thread Stalls

1. **Blocking Main-Thread SteelMC Generation + 3x3 Relighting + Spring Scan**
   - **`src/world/world/chunks.goose:54-83`** (`ensure_chunk_dim`):
     When a chunk is not in `w.chunk_index` or disk persistence, `ensure_chunk_dim` synchronously executes on the 20 Hz server thread:
     1. `terrain::generate_overworld` (`src/world/terrain/overworld.goose:272-298`) -> `blocks::steel_generate_chunk` -> `lw_steel_generate_chunk` (`src/native/lw_steel_bridge.c:329-342`), which blocks inside Rust `g_fn_gen_chunk` and decodes the SWG1 payload (`lw_steel_decode_swg1`, `lw_steel_bridge.c:239-327`).
     2. Zero-initializes a 192 KB local array `var tmp_blocks: u16[98304] = [0; 98304]` (`overworld.goose:278`) and copies into sparse sections via `chunk::load_from_flat_blocks` + `chunk::recompute_heightmap`.
     3. Runs synchronous 3x3 cross-chunk skylight/blocklight recomputation (`relight_chunk_3x3` at `chunks.goose:74` -> `src/world/world/lighting.goose:11-24`).
     4. Scans all non-uniform sections (up to `24 * 4096 = 98,304` blocks) in `schedule_initial_chunk_springs` (`chunks.goose:15-52,76`).

2. **Single-Worker SteelMC Default + 3-Second Idle Teardown Thrashing**
   - **`src/world/terrain/overworld.goose:55-64`** (`ensure_steel_ready`):
     Hardcodes `workers: u32 = 1` and passes `cache_chunks = 4` (clamped to `64` in `src/native/lw_steel_bridge.c:201-202`) unless `LW_WORLDGEN_WORKERS` is set.
   - **`src/server/server_loop.goose:661-663`** (`tick_once`) + **`src/world/terrain/overworld.goose:24-32`** (`release_steel_if_idle`):
     Every 20 ticks (`(rt.ticks_executed % 20) == 10`), `release_steel_if_idle(3000000000)` shuts down SteelMC (`blocks::steel_shutdown()`) after just **3 seconds** of chunkgen inactivity.
   - **Impact**: Any time a player pauses movement for 3 seconds (mining, crafting, inventory, chat) and walks into an ungenerated chunk, the 20 Hz tick thread pays a full cold `steel_context_new` + Rayon thread-pool spawn + halo cache rebuild synchronously. In addition, `overworld.goose:288-292` forces a full `steel_shutdown()` every 512 generated chunks.

3. **Unbudgeted `world::ensure_chunk` Inside `handle_sub_chunk_request`**
   - **`src/protocol/bedrock/handshake.goose:413-450`** (`handle_sub_chunk_request`):
     Decodes up to 256 requested subchunk offsets (`decode_subchunk_request_header` allows `cnt <= 256` at `src/protocol/bedrock_packets/chunks.goose:523`) and calls `world::ensure_chunk(w, abs_x, abs_z)` at `handshake.goose:436` **with zero time budget and zero new-chunk cap**.
   - Because `handle_sub_chunk_request` runs inside `bedrock_proto::poll()` (called both in `tick_once` at `server_loop.goose:198` and in every 2ms sub-tick slice at `server.goose:336`), a single client `SubChunkRequest` referencing ungenerated chunks bypasses `BEDROCK_CHUNK_PUMP_BUDGET_NS` (8ms) and `BEDROCK_MAX_NEW_CHUNKS_PER_BATCH` (2), stalling the entire server for all Java and Bedrock players.

4. **Synchronous `find_safe_spawn` Spiral During `PK_LOGIN`**
   - **`src/protocol/bedrock/handshake.goose:146`** (`handle_login`) calls `world::find_safe_spawn(w)` (`src/world/world/blocks.goose:231-269`).
   - On a fresh world (`!w.spawn_computed`), if `(0, 0)` is ocean/water/ice, `find_safe_spawn` synchronously generates chunks outward in an 8-block spiral up to `r <= 256` inside the `PK_LOGIN` handler before `PLAY_STATUS_LOGIN_SUCCESS` is even sent, risking client login/DTLS timeout.

---

### 2.3 SubChunk Encoding, Heightmap Redundancy & Payload Bloat

1. **Redundant Full-Chunk Heightmap Recomputation on Every SubChunkEntry (Up to 24x Wasted Work)**
   - **`src/protocol/bedrock/handshake.goose:437-445`** (`handle_sub_chunk_request`) calls `bedrock_packets::encode_subchunk_entry_with_heightmap` (`src/protocol/bedrock_packets/chunks.goose:453-511`) for **every** requested subchunk (both air `result=6` and non-air `result=1`).
   - Inside `encode_subchunk_entry_with_heightmap`, line **474** calls `compute_bedrock_heightmap(c, g_bc_hm)` (`chunks.goose:399-437`), which scans **all 256 columns × up to 24 sections top-down**, calling `canonical_to_bedrock` and `bedrock_blocks_light` on each block.
   - **Impact**: A single chunk column with 16–24 requested subchunks recomputes the exact same 256-column skylight heightmap **16–24 times** (despite `Chunk` already storing `heightmap[256]` and `motion_blocking[256]` in `src/world/chunk.goose:49-50`).

2. **Fixed 8-Bit SubChunk v9 Palette & Multi-Pass Block Scanning**
   - **`src/protocol/bedrock_packets/chunks.goose:212-352`** (`encode_subchunk_v9`):
     - Always uses 8-bit palette encoding (`out.push((8 << 1) | 1)` at line **289**) whenever `g_bc_palette.len > 1`, emitting **4,096 bytes** of block indices per subchunk even when a subchunk has only 2–16 unique block states (which Bedrock supports at 1, 2, 3, or 4 bits/block: 512–2,048 bytes — **2x–8x smaller** before Flate).
     - Performs an **O(P) linear scan** over `g_bc_palette` (`chunks.goose:263-269`) for every block transition across 4,096 blocks.
     - Performs a 2nd full 4,096-block pass when `has_waterlogged` is true (`chunks.goose:306-322`) and a 3rd full 4,096-block pass when `has_block_actors` is true (`chunks.goose:336-349`).

3. **Unsplit `PK_SUB_CHUNK (0xAE)` Responses**
   - **`src/protocol/bedrock/handshake.goose:413-450`**: Packs all requested entries (up to 256) into a single `PK_SUB_CHUNK` packet. At 4,096B (8-bit indices) + 544B (dual `Optional[HeightMap]` via `write_optional_heightmap` at `chunks.goose:440-449,500-508`), 64–128 non-empty subchunks produce 300–600 KB uncompressed, which after Flate causes 40–100+ unpaced 1,100-byte DTLS/SCTP UDP datagrams (or silent drop >281,600B at `dtls.goose:316`).

---

### 2.4 Polling Cadence, Queueing, Backpressure & `viewDistance` Scaling

1. **Sub-Tick 2ms Poll Loop Amplifies `pump_peer_chunks` Rate**
   - **`src/server/server.goose:325-341`** (`run_loop`): When any player/peer is active, sleeps in **2ms slices** (`slice_ms = 2`) and calls `bedrock_proto::poll(...)` on every slice (~20–24 calls per 50ms tick).
   - **`src/protocol/bedrock/poll.goose:406-408`** (`poll`):
     Calls `pump_peer_chunks(s, pi, w, 16)` at the end of **every `poll()` invocation**, not once per 20 Hz tick.
   - **Impact**: With `BEDROCK_CHUNK_PUMP_BUDGET_NS = 8ms` and `BEDROCK_MAX_NEW_CHUNKS_PER_BATCH = 2` (`session.goose:24-25`), repeated 2ms slice calls can burn the entire 50ms inter-tick idle budget generating chunks and flooding `LevelChunk` packets without checking transport congestion or in-flight un-ACKed counts.
   - **RakNet Retx Ring Overflow (`src/protocol/bedrock/types.goose:40`, `src/protocol/bedrock/raknet.goose:31-38`)**:
     `RETX_SLOTS = 512` (`RETX_MASK = 511`). Unpaced chunk + subchunk bursts exceeding 512 frames in flight silently overwrite un-ACKed entries in `g_retx[peer_idx].entries[seq & 511]`, breaking RakNet reliability.
   - **Inbound UDP Drain Cap (`src/protocol/bedrock/poll.goose:26,234`)**:
     `MAX_UDP_DATAGRAMS_PER_TICK = 128` caps recv per `poll()` call; if tick work overruns 50ms (skipping sub-tick 2ms slices), multi-player UDP bursts queue in the kernel socket.

2. **Broken Queue Compaction, Silent Drops at 512, and Non-Prioritized Movement Enqueue**
   - **`src/protocol/bedrock/session.goose:348-360`** (`enqueue_peer_chunk`):
     Comment states *"Compact queue if head has advanced past half"*, but the actual condition at line **351** is `chunk_q_head >= chunk_q_cx.len` (only compacts when **completely empty**!). Once `chunk_q_cx.len >= 512` (line **356**), new chunks are **silently dropped** even if `chunk_q_head == 500` (only 12 items left!).
   - **No deduplication & no stale-chunk pruning**: Crossing back and forth across a chunk border re-enqueues identical `(cx, cz)` coordinates; chunks that fell behind `view_dist` remain in the queue and consume SteelMC generation budget.
   - **Quadratic `viewDistance` Scaling**:
     - Config mismatch: `src/core/config/types.goose:58` defaults `bedrock.view_distance = 8`, whereas `src/core/config/env.goose:224` writes `viewDistance: 10`.
     - At `viewDistance = 10` (`handshake.goose:467-492`), join queues `(2*10 + 1)^2 = 441` chunks (86% of the 512-entry cap). Moving just 4 chunks during join (`441 + 4*21 = 525 > 512`) immediately triggers silent chunk drops!
     - At `viewDistance = 10`, ~441 chunks × ~10–12 non-empty subchunks ≈ **4,400–5,300 subchunks** requested at join.
   - **Row-Major Movement Enqueue & Synchronous Pump in `PlayerAuthInput`**:
     - **`src/protocol/bedrock/play_movement.goose:715-731`** (`handle_player_auth_input`): Enqueues newly entered border chunks in row-major (`dz = -r..r`, `dx = -r..r`) order rather than distance/direction-first, and synchronously calls `pump_peer_chunks(s, peer_idx, w, 2)` directly inside the movement handler. Also sets `NetworkChunkPublisherUpdate` radius to `(r + 2) * 16` on movement (`play_movement.goose:716`) vs `(send_r + 4) * 16` on join (`handshake.goose:470`).

---

## 3. Quantified & Prioritized Optimization Plan

### Phase 1 — Quick Wins (Zero Architectural Risk, Immediate CPU & Bandwidth Relief)

| # | Optimization | Exact Target Files | Expected Impact |
| :--- | :--- | :--- | :--- |
| **1.1** | **Cache Bedrock skylight heightmap per chunk** (compute once on chunk load/gen/block-edit instead of per `SubChunkEntry` in `encode_subchunk_entry_with_heightmap`) | `src/world/chunk.goose`, `src/protocol/bedrock_packets/chunks.goose` (`compute_bedrock_heightmap:399`, `encode_subchunk_entry_with_heightmap:453`) | **16x–24x reduction** in heightmap scan CPU during `SubChunkRequest` handling |
| **1.2** | **Adaptive bit-packing (1/2/3/4/5/6/8 bpb) in `encode_subchunk_v9`** + single-pass waterlog/block-actor collection + small hash/direct lookup for palette | `src/protocol/bedrock_packets/chunks.goose` (`encode_subchunk_v9:212-352`) | **2x–6x smaller** uncompressed SubChunk payloads; ~40–60% smaller Flate output & fewer DTLS/SCTP UDP datagrams |
| **1.3** | **Split oversized `PK_SUB_CHUNK` responses into <=16–32 subchunks per packet** (never exceed ~64 KB compressed) | `src/protocol/bedrock/handshake.goose` (`handle_sub_chunk_request:413-450`) | Eliminates silent drops >281,600B in `dtls_send_nethernet_reliable:316` and reduces UDP burst loss |
| **1.4** | **Fix `enqueue_peer_chunk` compaction (ring buffer or compact when `head >= len/2`), add `(cx, cz)` dedup, and prune out-of-range queued chunks on movement** | `src/protocol/bedrock/session.goose` (`enqueue_peer_chunk:348-360`), `src/protocol/bedrock/play_movement.goose:710-732`, `src/protocol/bedrock/types.goose:117-119` | Eliminates silent chunk drops at `viewDistance=8..10` and wasted generation behind moving players |
| **1.5** | **Increase SteelMC idle release timeout from 3s to 60s** (and default `workers = 2` on >=4-core hosts) + align `config/env.goose:224` default `bedrock.viewDistance` with `types.goose:58` (`8`) | `src/server/server_loop.goose:661-663`, `src/world/terrain/overworld.goose:55-64`, `src/core/config/env.goose:224` | Eliminates repeated cold SteelMC restarts after brief 3s pauses |
| **1.6** | **Table-driven (or native C hardware) SCTP CRC-32C** + cache socket family & `sockaddr` in `lw_udp_sendto` + reuse DTLS scratch buffers | `src/protocol/bedrock/nethernet/sctp_chunks.goose:74-113`, `src/native/lw_net.c:446-490`, `src/protocol/bedrock/nethernet/dtls.goose:173-204,292-336` | **8x–20x faster** SCTP CRC-32C; eliminates 1 `getsockname()` + IP parse syscall per UDP datagram |

**Phase 1 Verification Criteria**:
- Unit tests verify 1/2/3/4/5/6/8-bpb `encode_subchunk_v9` wire compatibility against Bedrock 26.66 (Protocol 2225) decoder and cached heightmap parity with `compute_bedrock_heightmap`.
- Unit test verifies `enqueue_peer_chunk` handles >1,000 enqueues with `head` advancing without dropping active chunks.
- Benchmark shows `handle_sub_chunk_request` CPU time for 24 subchunks drops by >=70% and `PK_SUB_CHUNK` never triggers `total_segs > 256`.

---

### Phase 2 — Async Chunk Generation, Budgeted SubChunk Serving & Outbound Coalescing

| # | Optimization | Exact Target Files | Expected Impact |
| :--- | :--- | :--- | :--- |
| **2.1** | **Async background SteelMC chunkgen worker queue (C/Rust thread pool -> lock-free/mutex ready ring polled in `tick_once`)** | `src/native/lw_steel_bridge.c`, `src/world/terrain/overworld.goose`, `src/world/world/chunks.goose`, `src/server/server_loop.goose` | Removes 100% of blocking SteelMC generation (~5–40 ms/chunk) from the 20 Hz tick thread |
| **2.2** | **Queue & budget `SubChunkRequest` responses** instead of calling synchronous `world::ensure_chunk` inline inside `poll()` | `src/protocol/bedrock/handshake.goose` (`handle_sub_chunk_request:413-450`), `src/protocol/bedrock/poll.goose`, `src/protocol/bedrock/types.goose` | Guarantees `bedrock_proto::poll()` stays within a strict per-call budget (<=4ms) even under adversarial/flying `SubChunkRequest` bursts |
| **2.3** | **Decouple `pump_peer_chunks` cadence from 2ms sub-tick `poll()` slices** (gate chunk pumping to once per 20 Hz tick or a token-bucket byte rate limiter) and remove inline `pump_peer_chunks(..., 2)` from `handle_player_auth_input` | `src/server/server.goose:325-341`, `src/protocol/bedrock/poll.goose:406-408`, `src/protocol/bedrock/play_movement.goose:731`, `src/protocol/bedrock/session.goose:361-385` | Eliminates 20x/tick chunk burst amplification and stabilizes MSPT <=10ms during join & sprinting |
| **2.4** | **Per-peer outbound GamePacket batch coalescer** (accumulate `LevelChunk`, entity updates, and bootstrap packets into multi-packet `wrap_game_batch_framed` flushes once per tick/slice, capped at <=16–32 KB) | `src/protocol/bedrock/session.goose`, `src/protocol/bedrock/raknet.goose`, `src/protocol/bedrock_packets/raknet.goose:220-231` | Cuts Flate invocations, DTLS records, and UDP syscalls by **5x–15x** during join and multi-entity ticks; improves Flate compression ratio across similar `LevelChunk` packets |
| **2.5** | **Non-blocking / pre-warmed `find_safe_spawn`** (warm spawn chunk asynchronously or cap per-tick search steps) | `src/world/world/blocks.goose:231-269`, `src/protocol/bedrock/handshake.goose:146` | Prevents multi-second `PK_LOGIN` freezes on ocean seeds |

**Phase 2 Verification Criteria**:
- Soak test (10-minute movement + teleport + join/leave with `viewDistance=8` and `10`): p99 `LW_BENCH work_ns` stays `< 25ms` (zero tick overruns >50ms), zero dropped chunks.
- Packet capture / metrics confirm >=4x fewer outbound UDP datagrams during `send_spawn_bootstrap` and chunk streaming.

---

### Phase 3 — RFC 4960 SCTP Reliability, Congestion Control & NetherNet Transport Tuning

| # | Optimization | Exact Target Files | Expected Impact |
| :--- | :--- | :--- | :--- |
| **3.1** | **Implement SCTP outbound retransmission ring + SACK processing (cumulative TSN ACK + gap ACK blocks + fast retransmit on 3 dup-SACKs + T3-rtx timer)** | `src/protocol/bedrock/nethernet/sctp_chunks.goose`, `src/protocol/bedrock/nethernet/sctp.goose`, `src/protocol/bedrock/nethernet/dtls.goose`, `src/protocol/bedrock/poll.goose` | Eliminates permanent head-of-line stalls and chunk void holes on any UDP packet loss over Wi-Fi/WAN |
| **3.2** | **Implement SCTP congestion control (`cwnd`, `ssthresh`, `a_rwnd`, `flightsize`) & byte-paced TX queue** (initial `cwnd = 4 * MTU` ~4,800B, AIMD growth, slow-start, and backpressure signal to `pump_peer_chunks` / `SubChunk` queue) | `src/protocol/bedrock/nethernet/sctp.goose`, `src/protocol/bedrock/nethernet/dtls.goose`, `src/protocol/bedrock/session.goose` | Prevents UDP buffer self-congestion during join/SubChunk bursts; smooths tail latency under lossy links |
| **3.3** | **Fix inbound SCTP out-of-order TSN tracking (bitmap + gap ACK blocks in SACK) and RFC 4960 delayed SACK (every 2nd DATA packet or <=50ms)** | `src/protocol/bedrock/nethernet/sctp.goose:243-275`, `src/protocol/bedrock/nethernet/sctp_chunks.goose:197-205` | Stops silent drops of reordered client packets and halves SACK crypto/UDP overhead |
| **3.4** | **Tune DTLS/SCTP path MTU (`DTLS_SCTP_SEG_MAX` 1100 -> 1180–1200B IPv4/IPv6 safe) and increase UDP socket buffers (`SO_SNDBUF`/`SO_RCVBUF` 512 KB -> 2–4 MB) + RakNet in-flight window cap (< `RETX_SLOTS / 2`)** | `src/protocol/bedrock/nethernet/dtls.goose:41`, `src/native/lw_net.c:328-330,360-362`, `src/protocol/bedrock/raknet.goose:108-151` | Reduces fragmentation count ~8% and prevents OS UDP drops & RakNet retx ring wrap-around |

**Phase 3 Verification Criteria**:
- Simulated 2%–5% packet loss and 10–30ms packet reordering test (netem / synthetic UDP harness): Bedrock 26.66 NetherNet client completes join, receives 100% of `LevelChunk` + `SubChunk` packets with zero stalls, and maintains smooth 20 Hz movement.
- Zero `RETX_SLOTS` overwrites under burst load on RakNet fallback; zero un-ACKed TSN leaks on NetherNet disconnect.
