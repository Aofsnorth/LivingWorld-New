# VP-PF03: Memory Layout, Stack Frames, Allocations & Fixed-Size Table Audit

- **Work Package**: `VP-PF03` (Agent `PF03`)
- **Audit Mode**: Read-only static audit (zero source edits; no `goose build`, `goose run`, or `server.jar` executed)
- **Scope**: `src/world/` (91 files), `src/entity/` (70 files), `src/protocol/` (146 files) — **307 `.goose` files**, **301 structs** (18 `root struct`s)
- **Layout Model**: Goose structs are **packed with zero inter-field padding** (verified against `src/world/chunk_sections.goose:31-36`: `Chunk = 2,125 B`, `BlockSec4 = 2,081 B`, `BlockSec8 = 4,609 B`, `BlockSec16 = 8,192 B`, `LightNibbleSec = 2,048 B`). Accordingly, field reordering does not shrink struct size, but hot/cold field separation and inline array sizing directly govern L1/L2 cache density, call-stack pressure, and per-entity/per-connection RAM.

---

## 1. Executive Summary

| Severity | Area | Top Finding | Impact |
| :--- | :--- | :--- | :--- |
| **P0** | Stack Frame / Push | `src/protocol/bedrock/types.goose:214-219` (`PeerRetx {}` = **3.03 MiB**) & `src/protocol/bedrock/nethernet/dtls.goose:151-158` (`dtls_reset_slot` = **~534 KiB** stack temporaries) | Stack overflow risk on Windows default 1 MiB thread stack if literal temporaries are not elided; ~109.5 MiB data-stack footprint at 32 Bedrock peers |
| **P0** | Stack Frame | `src/world/terrain/async_gen.goose:416` (`195.6 KiB`) & `src/world/terrain/overworld.goose:459,503` (`193.5 KiB`) | `u16[98304]` + `u8[1536]` on the call stack during chunk generation / async polling |
| **P1** | Memory Layout | `src/entity/player/types.goose:220-237` (`Player` = **27.86 KiB**) retains legacy inline `skin_rgba`/`cape_rgba` (~26.7 KiB) alongside `skin_slot` + `PlayerSkinData` (**26.21 KiB**) | **2x skin memory** (~53 KiB/player) and **13.7x hot-struct bloat** (~8.36 MiB for 300 players instead of ~630 KiB), hurting tick-loop cache locality |
| **P1** | Memory Layout | `src/protocol/java/types.goose:32-83` (`JavaConn` = **176.47 KiB** inline) | At 300 Java players, `Server.conns` alone consumes **~51.7 MiB** (mostly `tx_buf: u8[..131072]` + `rx_buf: u8[..32768]`) |
| **P1** | Hot-Path Allocations | Local `u8[>..]` / `T[>..]` data-stack allocations inside per-block/per-tick helpers (`power_wire.goose:13-22`, `functional_doors.goose:21-51`, `propagate.goose:114,138`, `crossplay/entities.goose:536-553`) | Repeated data-stack churn during redstone, door interaction, support checks, and entity broadcasts (violates Standards §16.7) |
| **P2** | Table Capacities | Hard caps on relays (`[..16]`/`[..32]`), `BedrockPeer[..32]`, `NN_MAX_PEERS = 16`, `g_player_enchant_seeds[256]`, `g_breed_mate_idx[256]`, `ExplosionResult.blocks[..512]` | Silent drop/saturation or index truncation risk under 300-player load or large explosions/redstone bursts |

---

## 2. Memory Layout & Oversized Structs

### 2.1 Largest Structs Across Audited Subsystems (Exact Packed Sizes)

| Struct | Location | Packed Size | Dominant Inline Fields | Scaling / Notes |
| :--- | :--- | ---: | :--- | :--- |
| `PeerRetx` | `src/protocol/bedrock/types.goose:61` | **3,104,768 B (3.03 MiB)** | `entries: RetxEntry[2048]` (`1,516 B` each) | Stored in `g_retx: PeerRetx[>..]` (`types.goose:210`); up to 32 peers = **97.0 MiB** |
| `NetherNetState` | `src/protocol/bedrock/nethernet/types.goose:45` | **406,169 B (396.7 KiB)** | `conns: NetherNetHttpConn[16]` (`393.9 KiB`), `peers: NetherNetPeer[16]` | Static global `g_nn` (`types.goose:61`), always resident |
| `PeerReasm` | `src/protocol/bedrock/types.goose:75` | **384,574 B (375.6 KiB)** | `slots: SplitReassembly[2]` (`part_bufs: u8[192000]` each) | Stored in `g_reasm: PeerReasm[>..]` (`types.goose:209`); 32 peers = **11.7 MiB** |
| `DensityGraph` | `src/world/worldgen/density.goose:61` | **314,792 B (307.4 KiB)** | `noises: NormalNoise[..16]` (`292.3 KiB`), `splines: SplineArena` (`8.5 KiB`) | Worldgen density-function evaluation graph |
| `bedrock_proto::Server` | `src/protocol/bedrock/types.goose:177` | **296,005 B (289.1 KiB)** | `peers: BedrockPeer[..32]` (`290.7 KiB`) | Embeds all 32 `BedrockPeer` slots (`9,084 B` each) inline |
| `DtlsSession` | `src/protocol/bedrock/nethernet/dtls.goose:74` | **283,944 B (277.3 KiB)** | `sctp: SctpAssoc` (`256.6 KiB`), `handshake_transcript: u8[..12288]` | Stored in `g_dtls: DtlsSession[>..]` (`dtls.goose:121`); 16 peers = **4.33 MiB** |
| `SctpAssoc` | `src/protocol/bedrock/nethernet/sctp.goose:19` | **262,801 B (256.6 KiB)** | `frag_buf: u8[..262144]` (`256.0 KiB`) | Embedded inline in `DtlsSession` (`dtls.goose:117`) |
| `JavaConn` | `src/protocol/java/types.goose:32` | **180,709 B (176.5 KiB)** | `tx_buf: u8[..131072]`, `rx_buf: u8[..32768]`, `loaded_chunks`/`chunk_queue: i64[..1024]` | Stored in `Server.conns: JavaConn[>..]` (`types.goose:176`); 300 conns = **51.7 MiB** |
| `SctpRetxRing` | `src/protocol/bedrock/nethernet/sctp_chunks.goose:73` | **166,272 B (162.4 KiB)** | `entries: SctpRetxEntry[128]` (`data: u8[1280]` each) | Stored in `g_sctp_retx: SctpRetxRing[>..]` (`dtls.goose:122`); 16 peers = **2.54 MiB** |
| `ChunkStreamQueue` | `src/protocol/bedrock/chunk_queue.goose:33` | **32,836 B (32.1 KiB)** | `hash_cx`/`hash_cz`/`hash_gen: [2048]` (`24 KiB`), `cx`/`cz: i32[1024]` (`8 KiB`) | Open-addressed chunk queue structure |
| `Player` | `src/entity/player/types.goose:165` | **28,529 B (27.9 KiB)** | `skin_rgba: u8[..16384]`, `cape_rgba: u8[..8192]`, `skin_tex_val`/`sig: u8[..1024]` | Stored in `Manager.players: Player[>..]` (`types.goose:312`); 300 players = **8.16 MiB** |
| `PlayerSkinData` | `src/entity/player/types.goose:147` | **26,835 B (26.2 KiB)** | `skin_rgba: u8[..16384]`, `cape_rgba: u8[..8192]`, `skin_tex_val`/`sig: u8[..1024]` | Out-of-line pool `Manager.skins` (`W6-MEM-01`), currently duplicated by `Player` |
| `MapCanvas` | `src/entity/sound/effects_map.goose:239` | **17,158 B (16.8 KiB)** | `pixels: u8[16384]`, `markers: MapMarker[..16]` | Map item pixel buffer |
| `ExplosionResult` | `src/entity/combat_sim/types.goose:178` | **12,364 B (12.1 KiB)** | `blocks: BlockHit[..512]`, `mobs: [..64]`, `players: [..32]` | Stack-allocated per explosion in `explode_internal_dim` |
| `Chunk` | `src/world/chunk_sections.goose:88` | **2,125 B (2.1 KiB)** | `heightmap`/`motion_blocking`/`skylight_hm: i16[256]` (`1,536 B`), section tag arrays | Well-optimized; uniform sections use 0 backing bytes via negative tags |

### 2.2 Key Layout Findings
- **Unfinished Skin Deduplication in `Player` (`src/entity/player/types.goose:220-237`)**: `Player` already carries `skin_slot: i32` pointing into `Manager.skins` (`PlayerSkinData`), yet retains the legacy inline `skin_tex_val`, `skin_tex_sig`, `skin_rgba` (16 KiB), and `cape_rgba` (8 KiB) fields (`~26.7 KiB` total). Removing these once protocol callsites finish migrating to `skin_slot` will shrink `Player` from **28,529 B -> ~1,800 B** (15.8x smaller), keeping 300 players inside L2 cache (~540 KiB vs. ~8.16 MiB).
- **Per-Peer RakNet Retransmission Buffer (`src/protocol/bedrock/types.goose:52-63`)**: `RetxEntry` embeds a full `u8[1500]` MTU frame regardless of packet size, multiplied by `RETX_SLOTS = 2048` (`3.03 MiB/peer`). Even though `RAKNET_RETX_WINDOW_SOFT_CAP = 256` (`src/protocol/bedrock/raknet.goose:33`) and `CHUNK_PACE_MAX_INFLIGHT = 192` (`src/protocol/bedrock/chunk_queue.goose:24`), `PeerRetx` allocates 8x the soft cap per peer.
- **Chunk Architecture Strength (`src/world/chunk_sections.goose:38-115`)**: The 3-tier paletted section pools (`BlockSec4`/`8`/`16`, `LightNibbleSec`, `BiomeSec`) with LIFO freelists (`g_block4_free`, etc.) and negative uniform-section tags keep idle/air sections at 0 bytes and `Chunk` headers compact at `2,125 B`.

---

## 3. Large Stack Frames & Value-Copy Hazards

### 3.1 Largest Function Stack Frames

| Function | Location | Est. Stack Frame | Primary Stack Locals / Temporaries | Risk |
| :--- | :--- | ---: | :--- | :--- |
| `ensure_peer_buffers()` | `src/protocol/bedrock/types.goose:212-220` | **~3.40 MiB** (if unelided) | `g_retx.push(PeerRetx {})` (`3.03 MiB`) + `g_reasm.push(PeerReasm {})` (`375.6 KiB`) | **P0** — Exceeds Windows 1 MiB default stack if compiler materializes rvalue struct on stack before `push` |
| `dtls_reset_slot()` | `src/protocol/bedrock/nethernet/dtls.goose:151-158` | **~534.0 KiB** | `g_dtls[slot] = DtlsSession {}` (`277.3 KiB`) + `var dummy = SctpAssoc {}` (`256.6 KiB`, L156) | **P0** — `dummy` is wholly unnecessary (`g_dtls[slot].sctp` already exists); half a Windows stack in one leaf helper |
| `dtls_ensure_slot()` | `src/protocol/bedrock/nethernet/dtls.goose:140-149` | **~439.7 KiB** (if unelided) | `g_dtls.push(DtlsSession {})` (`277.3 KiB`) + `g_sctp_retx.push(SctpRetxRing {})` (`162.4 KiB`) | **P1** — Heavy stack temporary during NetherNet peer init |
| `async_gen_step_nonblocking()` | `src/world/terrain/async_gen.goose:387-435` | **195.6 KiB** | `tmp_blocks: u16[98304]` (`192 KiB`, L416), `entry: ChunkGenCompleted` (`2.1 KiB`, L428), `tmp_biomes: u8[1536]` (`1.5 KiB`, L417) | **P0** — Runs on the main tick thread; move `tmp_blocks`/`tmp_biomes` to module scratch |
| `generate_overworld()` | `src/world/terrain/overworld.goose:452-461` | **193.5 KiB** | `tmp_blocks: u16[98304]` (`192 KiB`, L459), `tmp_biomes: u8[1536]` (`1.5 KiB`, L460) | **P0** — Called synchronously on tick thread during chunk load/gen |
| `generate_overworld_with_ctx()` | `src/world/terrain/overworld.goose:498-505` | **193.5 KiB** | `tmp_blocks: u16[98304]` (`192 KiB`, L503), `tmp_biomes: u8[1536]` (`1.5 KiB`, L504) | **P1** — Called on worker threads (verify worker thread stack size >= 1 MiB) |
| `spawn_player()` | `src/entity/player/inventory.goose:28-44` | **27.9 KiB** | `var p = Player { ... }` (`28,529 B`, L44) | **P1** — Shrinks automatically to ~1.8 KiB once inline skin fields are removed |
| `explode_internal_dim()` | `src/entity/combat_sim/explosions_core.goose:318-365` | **15.7 KiB** | `res: ExplosionResult` (`12.1 KiB`, L343) + `seen: ExplSeen` (`3.6 KiB`, L363) | **P2** — Moderate; could use reusable module scratch during chained TNT explosions |
| `subchunk_enc_decode_v9_layer0()` | `src/protocol/bedrock_packets/subchunk_enc.goose:414-450` | **16.0 KiB** | `var pal: u32[4096]` (`16,384 B`, L450) | **P2** — Decoder path; module already owns `g_sc_palette: u32[4096]` at L21 |
| `ensure_peer()` | `src/protocol/bedrock/types.goose:276-287` | **8.9 KiB** | `var peer = BedrockPeer { ... }` (`9,084 B`, L287) | **P2** — Only on new peer creation |
| `chunk_q_prune_outside()` | `src/protocol/bedrock/chunk_queue.goose:242-246` | **8.0 KiB** | `kept_cx: i32[1024]` + `kept_cz: i32[1024]` | **P2** — Runs on chunk-radius boundary crossing |
| `encode_anvil_region_with_version()` / `encode_bedrock_subchunk()` | `src/world/convert.goose:88,296` | **8.0 KiB** | `header: u8[8192]` (L88) / `indices: u16[4096]` (L296) | **P2** — Cold conversion utility |
| `compact_block_sections()` / `load_from_flat_blocks()` / `encode_chunk_v6()` | `src/world/chunk_compact.goose:8-11,219-225`; `src/world/persistence/chunks.goose:209-217` | **5.5 KiB** | `idxs: u8[4096]` + `ht_idx: i16[512]` + `pal: u16[256]` | **P2** — Acceptable, though `load_from_flat_blocks` is called inside `generate_overworld` (`193.5 + 5.5 = 199 KiB` combined) |

### 3.2 Pass-by-Value, Return-by-Value & Value-Copy Loops
- **Return-by-value of large structs**:
  - `src/world/worldgen/noise.goose:230`: `normal_noise_create_parity(...) -> NormalNoise` (**18.3 KiB** returned by value)
  - `src/world/worldgen/noise.goose:176,202`: `perlin_noise_empty() -> PerlinNoise` & `build_parity_perlin(...) -> PerlinNoise` (**9.1 KiB** returned by value)
  - `src/protocol/bedrock_packets/entities_stack_req.goose:135`: `decode_single_item_stack_request(...) -> StackRequest, i64, bool` (**2.6 KiB** returned by value on every Bedrock inventory stack request)
- **Pass-by-value of large structs**:
  - `src/world/worldgen/density.goose:68`: `n: NormalNoise` (**18.3 KiB** copied by value)
  - `src/world/terrain/async_gen.goose:302`: `item: ChunkGenCompleted` (**2.1 KiB** copied by value)
- **Value-copy `for` loop**:
  - `src/entity/mob/lifecycle.goose:244`: `for m in s.mobs` copies each `MobEntity` (**439 B**) by value instead of iterating by index (`for i in s.mobs.len`) or reference (`for &m in s.mobs`). (Nearly all other hot loops across the 3 directories already use index iteration.)

---

## 4. Data-Stack / Heap Allocations & Native FFI Boundaries

Per `docs/standards/03-goose-memory-and-ffi.md` (§16.1–16.9), Goose core simulation uses zero-heap storage (call stack, static globals, and compiler-managed data-stack `[>..]` / `[>..<]` buffers). Across the 3 directories:
- **Static fixed-size global tables**: `335,222 B` (**~327 KiB** total across all 307 files, excluding `NetherNetState` `g_nn` initialized via `var g_nn = NetherNetState {}` = `396.7 KiB`). Largest static scratch/tables: `g_pack_http_clients` (`69.1 KiB`, `src/protocol/resourcepack_http.goose:34`), `g_sc_ht_keys`/`g_sc_ht_gen`/`g_sc_palette`/`g_sc_ht_vals` (`96 KiB` total, `src/protocol/bedrock_packets/subchunk_enc.goose:21-25`).
- **Module-level growable scratch/pool globals**: **485** declarations (e.g., `g_block_sec4/8/16`, `g_sky_secs`, `g_blk_secs`, `g_biome_secs`, `g_dtls_*`, `g_bhs_*`, `g_ms_*`). Properly reused via `.clear()`, though most lack an explicit high-water shrink cap if a transient spike grows them.
- **Local growable data-stack arrays (`var x: T[>..] = []`) inside functions**: **558** occurrences across the 3 directories. While many are in cold startup/conversion paths (`resourcepack/convert.goose`, `resourcepack/loader.goose`, `nethernet/signaling_http.goose`), **several sit directly on 20 Hz simulation / packet hot paths**:
  - `src/world/redstone/power_wire.goose:13-22`: `is_daylight_detector()` and `is_target_block()` allocate a fresh `var name: u8[>..] = []` + `blocks::append_name()` on every redstone power-source check (14 total local `[>..]` in file).
  - `src/world/redstone/propagate.goose:114,138`: `propagate_collect_dim()` allocates `var seeds: BlockPos[>..] = []` and inside its `while` loop allocates `var raw_wires: WirePos[>..] = []` per propagation wave (12 total in file).
  - `src/world/interact/functional_doors.goose:21-51`: `is_door_block()`, `is_iron_door()`, `is_trapdoor_block()`, `is_iron_trapdoor()`, `is_fence_gate_block()` each allocate `var bname: u8[>..] = []` on every block check (17 total in file).
  - `src/world/world/support_predicates.goose:169` (16 total) and `src/world/world/blocks.goose:165` (13 total) and `src/world/crack_support.goose:34` (15 total) and `src/world/redstone/pistons_resolve.goose:44` (12 total): repeated per-block `u8[>..]` string-lookup allocations instead of cached bitflags or module scratch.
  - `src/protocol/crossplay/entities.goose:536,541,553`: `broadcast_tnt_explosion_dim()` (and 17 total local `u8[>..]` buffers in the file) allocates fresh packet encode buffers per broadcast instead of reusing module scratch.
  - `src/protocol/bedrock/play.goose:278` (15 total): local `u8[>..]` packet/log scratch buffers in play-packet handlers.
- **Native FFI / Foreign Heap Boundary**:
  - Zero raw `malloc`/`calloc`/`free` calls exist in Goose code across `src/world/`, `src/entity/`, and `src/protocol/`.
  - The sole foreign-allocator boundary in these directories is `steel_bridge.dll` (`blocks::steel_generate_chunk`, `steel_ctx_generate_chunk`, `steel_async_poll`, `steel_shutdown`) in `src/world/terrain/overworld.goose:462-484,506` and `src/world/terrain/async_gen.goose:395,421`. It uses caller-provided Goose buffers (`tmp_blocks`, `tmp_biomes`) and enforces deterministic epoch recycling every `STEEL_EPOCH_RECYCLE_CHUNKS` (512 chunks) + idle shutdown (`overworld.goose:476-483`), complying with Standards §16.9.

---

## 5. Fixed-Size Table Capacities & Saturation Risks

| Subsystem | Table / Constant | Location | Capacity | Saturation / Scaling Assessment |
| :--- | :--- | :--- | ---: | :--- |
| **Protocol (Bedrock)** | `Server.peers` / `RAKNET_MAX_PEERS` | `src/protocol/bedrock/types.goose:188`, `raknet.goose:32` | **32** | Hard cap of 32 concurrent Bedrock peers (enforced at `ensure_peer_buffers` L213); blocks 300-player Bedrock scaling |
| **Protocol (NetherNet)** | `NN_MAX_PEERS` / `NN_MAX_HTTP_CONNS` | `src/protocol/bedrock/nethernet/types.goose:8,11` | **16** | Half of RakNet's 32-peer limit; rejects >16 concurrent WebRTC/NetherNet peers |
| **Protocol (Java)** | `JavaConn.loaded_chunks` & `chunk_queue` | `src/protocol/java/types.goose:76-77` | **1,024** | Sufficient up to view distance ~15 (`(2*15+1)^2 = 961`); **overflows at view distance >= 16** (`(2*16+1)^2 = 1,089 > 1,024`) |
| **Protocol (Java/Bedrock)** | `pending_blocks` / `pending_effects` / `pending_container_slots` / `pending_chats` | `src/protocol/java/types.goose:101,177-179`; `src/protocol/bedrock/types.goose:192-195` | **32** (chats: **16**) | Per-tick crossplay relay queues; bursts >32 block edits or >16 chat messages in a single tick (e.g., 300 players or `/fill`) can saturate/drop |
| **Protocol (Java)** | `g_player_enchant_seeds` | `src/protocol/java/play_actions_enchant.goose:35` | **256** | **Below 300-player target** (`bots300`); players with index >= 256 cannot store per-player enchant seeds |
| **Protocol (Bedrock)** | `CHUNK_Q_CAP` / `CHUNK_Q_HASH_CAP` | `src/protocol/bedrock/chunk_queue.goose:11-12` | **1,024 / 2,048** | Matches `CHUNK_Q_MAX_RADIUS = 10` (`441` chunks) safely; legacy `chunk_q_cx/cz` (`types.goose:134-135`) capped at **512** |
| **Protocol (Bedrock)** | `MAX_SPLIT_PARTS` / `REASM_SLOTS` | `src/protocol/bedrock/types.goose:46,50` | **128 / 2** | Max single split packet ~187.5 KiB; only 2 concurrent split streams per peer before eviction |
| **Entity** | `g_breed_mate_idx` | `src/entity/mob/brain_goals.goose:29` | **256** | Fixed `i64[256]` scratch for mob breeding search; truncates if >256 mobs are active |
| **Entity** | `g_boats` / `g_sync_events` | `src/entity/boat.goose:59-60` | **128 / 64** | Global server-wide cap of 128 boats across all dimensions |
| **Entity** | `ExplosionResult.blocks` / `mobs` / `players` / `tnt_ignitions` | `src/entity/combat_sim/types.goose:185-188` | **512 / 64 / 32 / 64** | Large explosions (e.g., charged creeper / end crystal / wither) can exceed 512 affected blocks or 32 nearby players |
| **Entity** | `RaidManager.raids` (`MAX_RAIDS`) | `src/entity/raid_core.goose:16,96` | **8** | Server-wide cap of 8 simultaneous raids (`32` raiders/wave, `16` hero players) |
| **Entity** | `PROJ_MAX_ACTIVE` / `PROJ_MAX_HITS` / `TNT_DIM_CACHE_MAX` | `src/entity/combat_sim/types.goose:34-35`; `explosions.goose:29` | **512** | Bounded active projectiles and TNT dimension cache; safe for normal play, watch under heavy PvP/dispensers |
| **Entity** | `Store.pending_*` (`MAX_QUEUE_LEN`) | `src/entity/mob/types.goose:118` | **1,024** | Bounded per-tick mob event queues; adequate |
| **Entity** | `SpatialGrid` (`GRID_BUCKETS`) | `src/entity/spatial_push.goose:14,92-94` | **256** | Fixed hash-bucket count (dynamic `entries: GridEntry[>..<]` avoids overflow; collision chains grow linearly with entity count) |
| **World** | `g_moving_pistons` (`MAX_MOVING_PISTONS`) | `src/world/redstone/pistons_resolve.goose:18,36` | **256** | Server-wide cap on simultaneously moving piston blocks; large flying machines/redstone contraptions can hit 256 |
| **World** | `g_torch_burnout` / `g_comparators` / `g_dripleafs` | `src/world/redstone/types.goose:82-83`; `src/world/interact/dripleaf.goose:51` | **128** | Server-wide caps on tracked comparators (128), torch burnouts (128), and tilting dripleafs (128); risks silent eviction in redstone-heavy worlds |
| **World** | `MAX_PENDING_DISPENSE` / `MAX_PENDING_TNT_HITS` / `MAX_RELEASED_PLATES` | `src/world/redstone/ticks.goose:27-29` | **128 / 128 / 64** | Per-tick redstone action buffers |
| **World** | `ASYNC_GEN_HARD_MAX_PENDING` / `COMPLETED` | `src/world/terrain/async_gen.goose:27,29` | **512 / 256** | Explicit backpressure (`ASYNC_ENQUEUE_FULL = 3`); well-bounded |
| **World** | `MAX_PENDING_LEAVES` / `MAX_LEAF_RELAX_OPS` | `src/world/randomticks/tick_helpers.goose:20-21` | **2,048 / 4,096** | Properly bounded leaf-decay relaxation budget per tick |

---

## 6. Prioritized Remediation Recommendations

1. **[P0] Eliminate >192 KiB call-stack frames & 3 MiB push temporaries**:
   - In `src/protocol/bedrock/nethernet/dtls.goose:151-158`, delete `var dummy = SctpAssoc {}` (pass `g_dtls[slot].sctp` or reset `g_sctp_retx[slot]` directly) and zero `g_dtls[slot]` fields in place instead of assigning `DtlsSession {}`.
   - In `src/world/terrain/overworld.goose:459-460` and `src/world/terrain/async_gen.goose:416-417`, move `tmp_blocks: u16[98304]` and `tmp_biomes: u8[1536]` on the tick-thread path to module-level reusable scratch buffers (keeping per-worker scratch for `generate_overworld_with_ctx`).
   - In `src/protocol/bedrock/types.goose:61-63,214-219`, shrink `PeerRetx` (e.g., match `RETX_SLOTS` to `512` or store payload bytes in a shared slab/pool) and initialize new `g_retx`/`g_reasm` slots in place rather than constructing a `3.03 MiB` `PeerRetx {}` literal on the stack.
2. **[P1] Complete `Player` skin-slot migration (`W6-MEM-01`)**:
   - Remove the legacy inline `skin_tex_val`, `skin_tex_sig`, `skin_rgba`, and `cape_rgba` fields from `src/entity/player/types.goose:223-233`, cutting `Player` from `28.5 KiB` to `~1.8 KiB` and cutting `spawn_player()` stack usage by 94%.
3. **[P1] Eliminate per-block/per-tick local `u8[>..]` allocations**:
   - Replace `blocks::append_name()` + local `u8[>..]` in `src/world/redstone/power_wire.goose:13-22`, `src/world/interact/functional_doors.goose:21-51`, `src/world/world/support_predicates.goose`, and `src/world/world/blocks.goose` with cached block-state bitflags (following the existing `RS_CACHED` pattern in `src/world/redstone/types.goose:346`).
   - Hoist `seeds` / `raw_wires` in `src/world/redstone/propagate.goose:114,138` and packet encode buffers in `src/protocol/crossplay/entities.goose:536-553` to module-level reusable scratch buffers.
4. **[P2] Fix scaling caps & minor copy hazards**:
   - Raise `g_player_enchant_seeds` (`src/protocol/java/play_actions_enchant.goose:35`) and `g_breed_mate_idx` (`src/entity/mob/brain_goals.goose:29`) or convert to dynamic `[>..]` keyed by player/mob count so 300+ player sessions never hit the 256 cap.
   - Guard or increase `JavaConn.loaded_chunks`/`chunk_queue` (`[..1024]`) if view distance > 15 is ever enabled, and raise `pending_blocks`/`pending_chats` relay queues (`[..32]`/`[..16]`) to avoid drops under bursty 300-player ticks.
   - Change `for m in s.mobs` at `src/entity/mob/lifecycle.goose:244` to index or reference iteration, and switch `decode_single_item_stack_request` (`src/protocol/bedrock_packets/entities_stack_req.goose:135`) to an out-parameter `StackRequest&`.
