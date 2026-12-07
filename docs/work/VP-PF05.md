# VP-PF05: Network Throughput, Compression, TX/RX Buffering & Packet Batching Audit

- **Owner:** Agent PF05 (`sub_14`)
- **Scope:** Read-only audit across `src/protocol/java/` and `src/protocol/bedrock/` (plus shared compression wrappers in `src/protocol/bedrock_packets/raknet.goose` and `src/core/net.goose`).
- **Source Changes:** None (read-only audit per WP contract; no `goose build`/`goose run`/`server.jar` executed).

---

## 1. Java Edition (`src/protocol/java/`)

### 1.1 TX/RX Buffering & Framing
- **Buffer geometry (`src/protocol/java/types.goose:77-80`):** Each `JavaConn` embeds inline `rx_buf: u8[..32768]` (32 KiB) and `tx_buf: u8[..131072]` (128 KiB) with monotonic read cursors (`rx_head`, `tx_head`), making each `JavaConn` slot ~176 KiB.
- **[Medium] Silent TX truncation on full-buffer `EAGAIN` (`src/protocol/java/transport_io.goose:203-249`):** When `c.tx_buf` reaches `TX_BUF_MAX_BYTES` (128 KiB), `tx_append` compacts, calls `flush_tx(c)`, and attempts one direct `net::tcp_send`. If the kernel send buffer is still full (`n <= 0`), `:236` executes `return;` **without** setting `c.tx_error = true`. Dropping the tail of a framed TCP packet permanently desynchronizes VarInt packet boundaries for the connection.
- **[Low] `RX_BUF_CAP` exceeds inline `rx_buf` capacity by 5 bytes (`src/protocol/java/poll.goose:29` vs `types.goose:77`):** `RX_BUF_CAP` is `32768 + 5` (`32773`), while `JavaConn.rx_buf` is `u8[..32768]`. A max-size 32 KiB packet split across multiple `tcp_recv` calls (`poll.goose:349`) can exceed `rx_buf`'s 32,768-byte inline cap when appending `g_rx_tmp`.
- **[Low/Perf] Byte-by-byte linear compaction (`transport_io.goose:112-128`, `poll.goose:166-182`):** `compact_tx_buf` (at 64 KiB `TX_COMPACT_THRESHOLD`) and `compact_rx_buf` (at 16 KiB) shift tail bytes in a Goose scalar loop rather than using a ring buffer or native `memmove`.
- **[Good] Bounded per-tick RX drain (`poll.goose:27-30, 355-434`):** Caps inbound processing at `MAX_PACKETS_PER_TICK = 256`, `MAX_RX_PACKET_LEN = 32768`, and `MAXIMUM_UNCOMPRESSED_LENGTH = 8388608` (8 MiB), with zero-copy fast path (`use_tmp`) when `c.rx_buf` is empty (`:345-351`).

### 1.2 Zlib Compression Path
- **Negotiation & level (`handshake.goose:506-510`, `transport_io.goose:158, 271`, `src/core/net.goose:14, 130-131`):** Negotiates Java 26.3 `SetCompression` at threshold `256` bytes and compresses via `net::zlib_compress` at `DEFAULT_COMPRESS_LEVEL = 6`.
- **[Perf] Level 6 on hot 20 Hz TX path:** Compressing chunks and large broadcasts at zlib level 6 trades substantial CPU time for marginal byte savings compared to level 1–4.
- **[Good] Single-compression fan-out:** `broadcast_play*` (`transport_io.goose:307-311, 350-354, 389-393`), `send_observers_then_owner` (`:435`), `broadcast_chunk_update_dim` (`chunks.goose:364-395`), and KeepAlive (`poll.goose:244-247`) compress/frame **once** per shared `compression_threshold` into reusable scratch buffers (`g_bcast_framed`, `g_ka_pkt`) before appending to all matching connections.
- **[Good] Strict RX decompression validation (`poll.goose:377-416`):** Rejects `data_len < c.compression_threshold`, caps uncompressed output at 8 MiB via `net::zlib_decompress_limit`, and verifies `g_rx_decomp.len == data_len`.

### 1.3 Packet & Chunk Batching
- **[Perf] Synchronous `flush_tx` on `send_conn` and single-recipient broadcasts (`transport_io.goose:250-291, 327-329, 369-371, 408-410`):** Calls `flush_tx(c)` immediately on every `send_conn` (and 1-recipient broadcast), issuing per-packet `send()` syscalls even though `poll.goose:442` already runs `flush_all_tx(s)` at tick end.
- **[Good] Shared-wire movement batching (`transport_io.goose:35-106`, `poll.goose:259, 441`):** `begin_move_batch` / `flush_move_batch` / `end_move_batch` encodes all player movement updates once into `g_move_batch_wire` and slices around each recipient's own `[s0..e0]` range.
- **[Good] Paced chunk batching & T+1 tracker queues (`chunks.goose:19-22, 229-350`, `transport_queue.goose:1-250`):** Uses Java 26.3 `ChunkBatchStart`/`ChunkBatchFinished` with client-paced `record_chunk_batch_received` clamped to `[1, 64]`, `CHUNK_PUMP_BUDGET_NS` time cap, `MAX_NEW_CHUNKS_PER_TICK = 1` (`2` initial), `tx_pending_len(c) >= 65536` backpressure gating (`chunks.goose:232`, `poll.goose:437`), and per-entity T+1 deduplication for motion/vitals/metadata.

---

## 2. Bedrock Edition (`src/protocol/bedrock/`)

### 2.1 DEFLATE / Flate Compression Path
- **[Medium/Perf] Compress -> decompress -> re-compress round-trip in `sess_batch_push_*` (`session.goose:201-249`, `bedrock_packets/raknet.goose:233-257`):** Callers build individual packets using `wrap_game_batch` (which Flate-compresses payloads `>= 256` bytes into `0xFE 0x00` at level 6). When pushed into `sess_batch_push_peer` (`:213-222`) or `sess_batch_push_broadcast` (`:239-248`), any compressed `0xFE 0x00` packet is **decompressed** back into `g_sess_batch_framed` and then **re-compressed** again inside `sess_batch_flush_*` (`:146, 162, 184`).
- **[Low/Security] Inbound Flate decompression cap is 16 MiB (`bedrock_packets/raknet.goose:264, 286`, `src/core/net.goose:13, 117`):** `decompress_game_batch` and `decompress_nethernet_batch` call `net::flate_decompress` (default `MAX_DECOMPRESS_BYTES = 16 MiB`), double Java's 8 MiB `MAXIMUM_UNCOMPRESSED_LENGTH`.
- **[Perf] Level 6 Flate default (`bedrock_packets/raknet.goose:237`, `src/core/net.goose:14, 108`):** Same level-6 CPU cost as Java on 20 Hz chunk streaming.
- **[Good] Pre-auth decompression bomb defense (`play.goose:109-122`):** Rejects inbound RakNet `0x00` (Flate) batches until `compression_enabled == true` (post-`NetworkSettings`), while preserving `0xFF` for offline tests.

### 2.2 TX/RX Ring & Queue Buffering
- **RakNet retx ring & receive window (`types.goose:48-61`, `raknet.goose:27-39, 397-527`):** Lazily grown 2048-slot per-peer retx ring (`RETX_SLOTS = 2048`, `1500 B/slot`), soft cap `256`, 250 ms timeout, `RAKNET_RETX_BURST_CAP = 16`, `RAKNET_MAX_ACK_OPS_PER_PKT = 512`, `RAKNET_MAX_NACK_RESENDS_PER_PKT = 32`, and 512-bit sliding receive bitmap (`RakRecvWindow`).
- **[Medium] NetherNet SCTP retx ring smaller than max single-message fragment count (`nethernet/sctp_chunks.goose:16` vs `nethernet/dtls.goose:412`):** `SCTP_RETX_SLOTS = 128` (`SCTP_RETX_MASK = 127`), but `dtls_send_nethernet_reliable` permits up to `total_segs <= 256` segments in one call. Any single payload `> 128` segments (~140 KiB) wraps and overwrites its own un-ACKed TSNs in `g_sctp_retx` before SACK arrival.
- **[Low/Perf] Per-datagram immediate ACK & unused range-merger (`poll.goose:557-559`, `raknet.goose:255`):** `poll.goose` emits one `encode_ack_single` UDP datagram for every incoming FrameSet packet (1 TX syscall per RX datagram), even though `encode_ack_nack_merged` (`raknet.goose:255`) already exists for zero-alloc MTU-bounded ACK range merging.
- **[Low/Perf] `tick_retx` linear slot scan & single-datagram `udp_recvfrom` (`raknet.goose:497-522`, `poll.goose:460`):** `tick_retx` skips in O(1) when `in_flight <= 0`, but a single un-ACKed frame at a high slot scans up to 2048 entries (~3 MiB stride); `poll.goose:460` reads one datagram per syscall via `net::udp_recvfrom` rather than `net::udp_recv_batch` (`core/net.goose:18-29`).
- **[Low] Split reassembler slot count & scalar copy (`types.goose:49, 63-76`, `poll.goose:1, 422-436`):** `REASM_SLOTS = 2` (comment at `poll.goose:1` says "4-slot"), `192 KiB` per slot, reassembled with scalar byte loops.
- **[Good] Bounded UDP poll & circular chunk pacer (`poll.goose:27, 456-457`, `chunk_queue.goose:10-70`, `session.goose:19-31`):** Caps UDP drain at `MAX_UDP_DATAGRAMS_PER_TICK = 128` and `15 ms` wall budget; `ChunkStreamQueue` (1024-entry circular queue + 2048-slot generational dedup) and `ChunkPacer` enforce 8 ms budget, 192 KiB/tick byte cap, `CHUNK_PACE_MAX_INFLIGHT = 192` backpressure gate, and 40 ms poll cooldown.

### 2.3 Packet Batching
- **[Good] Coalesced `0xFE` session TX batching (`session.goose:22-23, 134-250`):** Coalesces up to `BEDROCK_TX_COALESCE_MAX_PKTS = 16` or `BEDROCK_TX_COALESCE_MAX_BYTES = 16384` per flush with zero-alloc telemetry counters.
- **[Low/Perf] Unbatched direct `send_reliable` bursts (`raknet.goose:575-586`, `poll.goose:605-611`):** Multi-packet emissions such as `broadcast_weather_dim` (2 separate batches for rain + thunder) and death `Respawn` (`RESPAWN_SEARCHING` + `RESPAWN_READY`) bypass `sess_batch_*`, emitting separate UDP datagrams and RakNet/DTLS/SCTP headers.

---

## 3. Prioritized Follow-Up Recommendations (For Implementation WPs)
1. **Fix silent Java TX truncation (`transport_io.goose:236`):** Set `c.tx_error = true` (or grow/close cleanly) when `tx_append` cannot drain a full 128 KiB `tx_buf`, preventing silent TCP stream corruption.
2. **Eliminate Bedrock `sess_batch_push_*` double-compression (`session.goose:201-249`):** Accept pre-framed raw sub-packets (`[VarInt len][VarInt id][body]`) directly into `g_sess_batch_framed` so compression runs once at `sess_batch_flush_*`.
3. **Align NetherNet SCTP retx ring with max segment burst (`nethernet/sctp_chunks.goose:16` / `dtls.goose:412`):** Either raise `SCTP_RETX_SLOTS` to `256` or cap single-call `total_segs` to `<= 128` (or pace against in-flight TSNs).
4. **Coalesce Bedrock ACKs per poll tick (`poll.goose:557-559`) & tune real-time compression level (`core/net.goose:14`):** Wire `encode_ack_nack_merged` per peer at end of `poll()` and evaluate zlib/Flate level 1–4 for 20 Hz chunk/entity traffic.
5. **Align `RX_BUF_CAP` with `JavaConn.rx_buf` (`poll.goose:29` / `types.goose:77`)** and tighten Bedrock inbound `flate_decompress_limit` to match protocol bounds.
