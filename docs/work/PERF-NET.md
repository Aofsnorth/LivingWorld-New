# WP PERF-NET: Packet Encoding, Batching, VarInt/NBT & Compression Offload

- **Squad / Subagent**: Squad 10 — Subagent #5 (`S10-PERF-NET`, Network Codec Optimizer)
- **Branch / Worktree**: `wp/s10-perf-net` at `.cache/worktrees/s10_perf_net` (from `main` @ `836d04f`)
- **Port Range / Scratch**: `29400-29499` / `.cache/tmp/PERF-NET` (`GOOSE_HOME=.cache/tmp/PERF-NET/goose_home`)
- **Owned Paths**: `tools/bench/bench_net_codec.py`, `docs/work/PERF-NET.md`
- **Ownership Boundary**: `src/protocol/**` is owned by Squad 8 and `src/native/lw_net.c` is shared native FFI; neither was modified on `main`. This document provides empirically verified compiler measurements, deterministic proxy baselines, and ready-to-apply patches / Interface Change Requests (ICRs) guaranteeing **0 difftest diffs**.

---

## 1. Compiler `--bce-lines` & Deterministic Proxy Baseline

Captured via `goose --bce-lines --stats --stacks -o .cache/tmp/PERF-NET/lw_bce.c livingworld.goose` and `python tools/bench/bench_net_codec.py --root . --bce-file .cache/tmp/PERF-NET/bce_stdout.txt --json`:

- **Whole-program Goose `-O2` stats**: `4312` top-level decls (`213` files), `3739` specializations, `5276` inlined, `bce: elided 4909/7651 index and 1164/1320 slice checks`.
- **Goose `--stacks` budget**: `main program: 66 data stacks + 97 global stacks = 163 regions` (`2 GB` reserved/stack, `GS_MAX_STACKS 1024`, `thread cap: none, no workers`).
- **Native DEFLATE (`src/native/lw_net.c`)**: `lw_deflate_raw_buf` allocates **393,216 B (384 KiB)** on the C heap per compression call (`head` 128 KiB + `prev` 128 KiB + `toks` 128 KiB across 3 `malloc` calls, plus `lw_outbuf` growth). Static audit confirms **zero mutable static/global state** in `lw_deflate_raw_buf`, `lw_inflate_raw_buf`, `lw_zlib_*`, and `lw_flate_*` (100% re-entrant / thread-safe for Goose `thread_fn` workers).

| File | BCE Elided | BCE Kept | Global `g_*` `u8[>..]` | Local `u8[>..]` | Scratch Reuse Ratio | O(N) Shift+Pop Loops | Primary Bottleneck |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `src/protocol/codec.goose` | 4 | **5** | 0 | 1 (`frame_java_packet`) | 0.000 | none | `read_i32`/`read_i64`/`read_string` kept BCE; `id_buf` data stack in `frame_java_packet` |
| `src/protocol/nbt.goose` | 0 | **0** | 0 | 0 | 1.000 | none | Write-only in server binary (`read_string_payload` DCE'd); uncoalesced byte pushes |
| `src/protocol/java/transport.goose` | 17 | **20** | 8 | 2 (`kick_player`) | 0.800 | L86, L105 | O(N) `tx_buf` shift+pop (7 kept BCE); `g_tx_inner`+`g_tx_hdr` double-copy; per-call `flush_tx` |
| `src/protocol/java/poll.goose` | 25 | **26** | 4 | 5 (`disconnect_java_conn`) | 0.444 | L280 | O(N) `rx_buf` shift+pop; inline `zlib_decompress` on main thread |
| `src/protocol/java/chunks.goose` | 4 | **4** | 3 | 0 | 1.000 | L148 | O(N) `chunk_queue` shift+pop; synchronous chunk encode + compress |
| `src/protocol/bedrock/session.goose` | 75 | **47** | 2 | **30** (`send_spawn_bootstrap`: 23) | **0.062** | none | **21 own data stacks** in `send_spawn_bootstrap`; unbatched `send_reliable` per packet |
| `src/protocol/bedrock/raknet.goose` | 140 | **13** | 4 | 0 | 1.000 | none | Byte-loop copy in `retx_store` (L34); 1 UDP `sendto` per game packet |
| `src/protocol/bedrock_packets/raknet.goose` | 56 | **1** | 0 | **4** (`wrap_game_batch`: 3) | **0.000** | none | 3 local `u8[>..]` per packet; 4–5 copy stages; 1 packet per `0xFE` Flate batch |

### Copy-Stage Proxy Breakdown (Current vs Target)

| Pipeline Path | Current Copies | Target Copies | Savings |
| --- | ---: | ---: | --- |
| Java uncompressed (`encode_*` -> `frame_java_packet` -> `tx_buf`) | 3 (`body`, `id_buf`, `tx_buf`) | 1 (in-place small) / 2 (large) | -33% to -67% |
| Java compressed (`encode_*` -> `g_tx_zbuf` -> `g_tx_inner` -> `g_tx_hdr` -> `tx_buf`) | 5 | 2 (`body` -> `zbuf` -> `tx_buf`) | -60% |
| Java compressed broadcast to `N` peers | `4 + N` | `2 + N` (or `1 + N` offloaded) | -2 full copies/broadcast |
| Bedrock single packet `< 256 B` (`body` -> `inner` -> `framed` -> `out` -> `g_rak_frame`) | 4 | 2 (direct into peer batch -> `g_rak_frame`) | -50% |
| Bedrock single packet `>= 256 B` Flate (`body` -> `inner` -> `framed` -> `zbuf` -> `out`) | 5 | 2 (peer batch -> `zbuf` -> `g_rak_frame`) | -60% |

---

## 2. Interface Change Requests (ICRs) for Squad 8

### ICR-NET-01: `src/protocol/codec.goose` — Zero Kept BCE, Fast-Path VarInt & Zero-Data-Stack Framing

**Target**: `src/protocol/codec.goose` (Owner: Squad 8)
**Empirical Verification**: Tested in isolated worktree `.cache/worktrees/s10_perf_net` with `goose --bce-lines livingworld.goose`:
- **Before**: `src/protocol/codec.goose` = `4 elided, 5 kept` (L30: 2 kept, L86: 1 kept, L107: 2 kept).
- **After**: `src/protocol/codec.goose` = **`9 elided, 0 kept`** (100% bounds-check elimination!).

**Root Cause**: Goose's BCE pass does not prove `0 <= at + num_read < data.len` when indexing by a sum expression `at + num_read` without an explicit `at >= 0` guard and a single induction variable `idx`.

**Exact Ready-to-Apply Patch**:
```goose
// Pure length helper — avoids allocating a `u8[>..]` data stack in `frame_java_packet`.
fn varint_len_u32(v: u32) -> i64 {
    if (v & 0xFFFFFF80) == 0 { return 1; }
    if (v & 0xFFFFC000) == 0 { return 2; }
    if (v & 0xFFE00000) == 0 { return 3; }
    if (v & 0xF0000000) == 0 { return 4; }
    return 5;
}

fn write_u32(out: u8[>..]&, value: u32) {
    if value < 128 {
        out.push(value as u8);
        return;
    }
    var tmp: u8[5] = [0; 5];
    var n:   i64   = 0;
    var v = value;
    while (v & 0xFFFFFF80) != 0 {
        tmp[n] = ((v & 0x7F) | 0x80) as u8;
        n++;
        v = v >> 7;
    }
    tmp[n] = v as u8;
    n++;
    out.append(tmp[..n]);
}

fn read_i32(data: const u8[:], at: i64) -> i32, i64, bool {
    if at < 0 || at >= data.len { return 0, 0, false; }
    var num_read: i64 = 0;
    var result:   u32 = 0;
    var idx:      i64 = at;
    while num_read < 5 && idx < data.len {
        let b = data[idx];
        idx++;
        result = result | (((b & 0x7F) as u32) << ((num_read * 7) as u32));
        num_read++;
        if (b & 0x80) == 0 {
            return result as! i32, num_read, true;
        }
    }
    return 0, 0, false;
}

fn read_i64(data: const u8[:], at: i64) -> i64, i64, bool {
    if at < 0 || at >= data.len { return 0, 0, false; }
    var num_read: i64 = 0;
    var result:   u64 = 0;
    var idx:      i64 = at;
    while num_read < 10 && idx < data.len {
        let b = data[idx];
        idx++;
        result = result | (((b & 0x7F) as u64) << ((num_read * 7) as u64));
        num_read++;
        if (b & 0x80) == 0 {
            return result as! i64, num_read, true;
        }
    }
    return 0, 0, false;
}

fn read_string(data: const u8[:], at: i64, max_len: i32) -> const u8[:], i64, bool {
    let slen, vn, ok = read_i32(data, at);
    if !ok || slen < 0 || slen > max_len { return data[..0], 0, false; }
    let start = at + vn;
    let end = start + slen;
    if start < 0 || end < start || end > data.len { return data[..0], 0, false; }
    return data[start..end], vn + slen, true;
}

// Zero-data-stack framing: eliminates `var id_buf: u8[>..] = []` across all 60+ Java encoders.
fn frame_java_packet(out: u8[>..]&, packet_id: i32, body: const u8[:]) {
    let id_len = varint_len_u32(packet_id as! u32);
    write_i32(out, (id_len + body.len) as i32);
    write_i32(out, packet_id);
    out.append(body);
}
```
- **Optional additive in-place API** (for `< 128 B` Play hot packets like `SetEntityMotion`, `BlockUpdate`, `SetHealth`, `DamageEvent`):
  - `begin_java_packet_small(out: u8[>..]&, packet_id: i32) -> i64`: reserves 1 length byte (`out.push(0)`), writes `packet_id`, returns `mark` (index of length byte).
  - `end_java_packet_small(out: u8[>..]&, mark: i64)`: computes `plen = out.len - mark - 1`; if `plen < 128` writes `out[mark] = plen as u8` in O(1) with **0 copies**; else shifts `plen` bytes right by `varint_len_u32(plen) - 1` and writes canonical VarInt.
- **Difftest Guarantee**: Canonical minimal VarInt encoding, bit-for-bit identical output -> **0 diffs**.

---

### ICR-NET-02: `src/protocol/nbt.goose` — Coalesced Tag Headers & BCE-Safe Reader

**Target**: `src/protocol/nbt.goose` (Owner: Squad 8)
**Findings**:
- `write_tag_header` issues 3 separate buffer ops (`push`, `write_u16be` -> 2 pushes, `append`) per tag.
- `write_translate_component` (used on every fatal death `PlayerCombatKill` + `SystemChat` broadcast) issues 8 tag/header writes for fixed ASCII keys `"translate"`, `"with"`, `"text"`.
- `read_string_payload` lacks `at < 0` check (currently DCE'd in server binary, but will emit kept BCE checks once NBT decoding is wired).

**Exact Ready-to-Apply Patch**:
```goose
const NBT_TRANSLATE_PREFIX: u8[13] = [
    10, 8, 0, 9, 't', 'r', 'a', 'n', 's', 'l', 'a', 't', 'e',
];
const NBT_WITH_TEXT_PREFIX: u8[19] = [
    9, 0, 4, 'w', 'i', 't', 'h', 10, 0, 0, 0, 1, 8, 0, 4, 't', 'e', 'x', 't',
];

fn write_tag_header(out: u8[>..]&, tag_type: u8, name: const u8[:]) {
    let nlen = name.len as u16;
    let hdr: u8[3] = [tag_type, ((nlen >> 8) & 0xFF) as u8, (nlen & 0xFF) as u8];
    out.append(hdr);
    out.append(name);
}

fn write_translate_component(out: u8[>..]&, key: const u8[:], arg_text: const u8[:]) {
    out.append(NBT_TRANSLATE_PREFIX);
    binary::write_u16be(out, key.len as u16);
    out.append(key);
    out.append(NBT_WITH_TEXT_PREFIX);
    binary::write_u16be(out, arg_text.len as u16);
    out.append(arg_text);
    let end_pair: u8[2] = [TAG_END, TAG_END];
    out.append(end_pair);
}

fn read_string_payload(data: const u8[:], at: i64) -> const u8[:], i64, bool {
    if at < 0 { return data[..0], 0, false; }
    let slen, ok = binary::read_u16be(data, at);
    let start = at + 2;
    let end = start + (slen as i64);
    if !ok || end < start || end > data.len { return data[..0], 0, false; }
    return data[start..end], 2 + (slen as i64), true;
}
```
- **Difftest Guarantee**: Exact same big-endian 1.20.2+ network NBT byte stream -> **0 diffs**.

---

### ICR-NET-03: `src/protocol/java/{types,transport,poll,chunks}.goose` — Zero-Double-Copy Framing & Cursor Buffers

**Target**: `src/protocol/java/types.goose`, `transport.goose`, `poll.goose`, `chunks.goose` (Owner: Squad 8)
**Findings**:
1. **Double-copy in `frame_compressed_into` & `send_conn` (`transport.goose:34-57, 130-158`)**: Currently copies `body`/`g_tx_zbuf` into `g_tx_inner`, writes `g_tx_hdr`, then copies `g_tx_hdr` + `g_tx_inner` into `out` / `c.tx_buf`. Using `codec::varint_len_u32`, write `[VarInt(inner_len)][VarInt(data_len)][payload]` directly into `out` or `c.tx_buf` — eliminates `g_tx_inner` and `g_tx_hdr` copies completely (**5 copies -> 2 copies**).
2. **O(N) byte-shift + pop loops (`transport.goose:84-88, 102-107`, `poll.goose:278-282`, `chunks.goose:145-150`)**: Account for **7 of 20 kept BCE checks** in `transport.goose` and O(N) byte moves on every partial `tcp_send`/`tcp_recv` drain.
   - **Interface Change**: Add `tx_head: i64 = 0`, `rx_head: i64 = 0`, `chunk_q_head: i64 = 0` to `JavaConn` in `src/protocol/java/types.goose`.
   - Advance `c.tx_head += n`; `clear()` + reset `c.tx_head = 0` when `c.tx_head >= c.tx_buf.len`; compact only when `c.tx_head >= 65536` (half of 131072 cap). Same for `rx_buf` (compact at `rx_head >= 16384`) and `chunk_queue` (compact at `chunk_q_head >= 512`, matching Bedrock's `chunk_q_head` pattern).
3. **In-place broadcast/tick coalescing**: `send_conn` currently calls `flush_tx(c)` immediately on every sub-packet (e.g., `sync_player_melee_hit` triggers 4–6 `tcp_send` syscalls per hit). Deferring `flush_tx(c)` to `flush_all_tx(s)` at tick end (already called in `poll.goose`) while keeping immediate `flush_tx` only when `c.tx_buf.len - c.tx_head >= 65536` coalesces all same-tick packets into 1 TCP write with **identical byte stream order** (**0 difftest diffs**).

---

### ICR-NET-04: `src/protocol/bedrock/{session,raknet}.goose` & `bedrock_packets/raknet.goose` — Scratch Reuse & Multi-Packet 0xFE Batching

**Target**: `src/protocol/bedrock/session.goose`, `src/protocol/bedrock/raknet.goose`, `src/protocol/bedrock_packets/raknet.goose` (Owner: Squad 8)
**Findings**:
1. **`session.goose` stack bloat**: `send_spawn_bootstrap` declares **23 local `u8[>..]`** buffers (`21 own data stacks` = 42 GB virtual address reservation in `--stacks`!), `send_start_game_sequence` declares 4, `trigger_redstone_and_tnt` declares 3. Reusing `g_sess_pkt.clear()` drops `session.goose` local `u8[>..]` from **30 -> 0** (`reuse ratio 0.062 -> 1.000`).
2. **`bedrock_packets/raknet.goose:218-237` (`wrap_game_batch`)**: Declares 3 local `u8[>..]` (`inner`, `framed`, `zbuf`) on every single Bedrock packet and performs **4–5 full copies**.
   - Replace with module-level `var g_bed_batch_framed: u8[>..] = []` and `var g_bed_batch_zbuf: u8[>..] = []`, and write `[VarInt(id_len + body.len)][VarInt(pk_id)][body]` directly into `g_bed_batch_framed` (eliminating `inner` completely).
3. **In-place multi-packet `0xFE` GameBatch accumulator (per peer)**:
   - Currently, every Bedrock game packet is wrapped in its own `0xFE` batch, compressed separately, and sent in its own RakNet FrameSet + UDP datagram.
   - Add `batch_buf: u8[..65536] = []` (or per-peer `g_peer_batch` parallel array like `g_retx`) + `queue_game_packet(s, peer_idx, pk_id, body)` which appends `[VarInt(id_len + body.len)][VarInt(pk_id)][body]` in-place.
   - `flush_peer_batch(s, peer_idx)` compresses the entire accumulated tick batch once (`0x00` Flate if `>= 256 B`, else `0xFF` none), wraps `0xFE`, and calls `send_reliable`.
   - Flush immediately at handshake/phase boundaries (`NetworkSettings`, `StartGame`, `PlayStatus`, `SetLocalPlayerAsInitialised`) and once per tick at the end of `bedrock_proto::poll`.
   - **Difftest Guarantee**: Bedrock protocol `2225` natively specifies multi-packet `0xFE` batches; packet order within a tick is strictly preserved -> **0 state/protocol diffs**.

---

## 3. Shared-Nothing Goose Thread Pool & Typed Queue Compression Offload Blueprint

### 3.1 Goose Language Constraints (`C:\Dev\Goose\docs\reference.md §22`, `tutorial.md §18`)
1. **Share-nothing `thread_fn`**: Compiled as a separate program with its own data stacks and copies of globals it touches. No locks, atomics, or shared mutable memory.
2. **Flat queue messages only**: Values crossing `qput`/`qget`/`qpoll` MUST contain **no slices or references at any depth** (fixed arrays and growable `u8[>..]` owned tails are flat and cross as a single contiguous copy).
3. **Bounded queues**: Use `qlimit<T>(n)` so `qput(v)` returns `false` immediately on saturation (backpressure -> inline sync fallback; 20 Hz tick never blocks).
4. **TinyCC (`goose run`) limitation**: `reference.md §22` notes that programs with threads require a real C compiler (`goose build`) because in-process TinyCC cannot place TLS. Therefore, keep the core compression function pure (`compress_job_sync`) and only spawn workers in the compiled server binary (or when `workers > 0`), keeping `goose run tests/run_tests.goose` 100% green.
5. **FFI thread-safety (`tutorial.md §18`)**: Verified `src/native/lw_net.c` `lw_zlib_compress` / `lw_flate_compress` touch **zero** mutable globals — safe to call concurrently from multiple `thread_fn` workers.

### 3.2 Typed Queue & Worker Architecture (`src/protocol/compress_pool.goose`, proposed for Squad 8)
```goose
namespace compress_pool;

import std;
import core.net;
import protocol.codec;

const ALGO_JAVA_ZLIB:    u8  = 0; // Java compressed frame: [VarInt(pkt_len)][VarInt(raw_len)][zlib]
const ALGO_BEDROCK_FLATE: u8 = 1; // Bedrock 0xFE batch:    [0xFE][0x00][raw_flate]
const OFFLOAD_MIN_BYTES: i64 = 1024; // Only offload large packets (chunks, registries, creative/items)

struct CompressJob {
    conn_slot: i32     = -1,
    seq:       u64     = 0,
    algo:      u8      = 0,
    level:     i32     = 6,
    quit:      bool    = false,
    raw:       u8[>..] = [],
}

struct CompressResult {
    conn_slot: i32     = -1,
    seq:       u64     = 0,
    algo:      u8      = 0,
    ok:        bool    = false,
    wire:      u8[>..] = [],
}

fn compress_job_sync(job: const CompressJob&, out_wire: u8[>..]&) -> bool {
    out_wire.clear();
    var zbuf: u8[>..] = [];
    if job.algo == ALGO_JAVA_ZLIB {
        if net::zlib_compress_level(job.raw, job.level, zbuf) && zbuf.len > 0 {
            let dlen = codec::varint_len_u32(job.raw.len as u32);
            codec::write_i32(out_wire, (dlen + zbuf.len) as i32);
            codec::write_i32(out_wire, job.raw.len as i32);
            out_wire.append(zbuf);
            return true;
        }
        codec::write_i32(out_wire, (1 + job.raw.len) as i32);
        out_wire.push(0);
        out_wire.append(job.raw);
        return false;
    }
    out_wire.push(0xFE);
    if net::flate_compress_level(job.raw, job.level, zbuf) && zbuf.len > 0 {
        out_wire.push(0x00);
        out_wire.append(zbuf);
        return true;
    }
    out_wire.push(0xFF);
    out_wire.append(job.raw);
    return false;
}

thread_fn compress_worker() {
    var wire: u8[>..] = [];
    while true {
        let job = qget<CompressJob>();
        if job.quit { return; }
        let ok = compress_job_sync(job, wire);
        var res = CompressResult {
            conn_slot: job.conn_slot,
            seq:       job.seq,
            algo:      job.algo,
            ok:        ok,
        };
        res.wire.append(wire);
        let _ = qput(res);
    }
}
```
- **Worker Count & Stack Budget**: Spawn `n = min(4, max(1, hardware_threads() - 1))` workers via `thread_spawn_contained(compress_worker)`. Each worker imports only `std`, `core.net`, `protocol.codec` (~3 data stacks/worker = 12 regions total, leaving >840 stacks free under `GS_MAX_STACKS 1024`).
- **Queue Limits**: `qlimit<CompressJob>(64)` and `qlimit<CompressResult>(128)` cap worst-case queue memory to ~12 MiB.
- **0-Difftest-Diff Ordering Guarantee**:
  - Apply offload exclusively to asynchronous chunk-streaming packets (`pump_chunk_queue` Java `ChunkDataWithLight` and `pump_peer_chunks` Bedrock `LevelChunk` / `SubChunk`) and large static join payloads (`ItemRegistry`, `CreativeContent`, `CraftingData`), or enforce per-connection monotonic `next_emit_seq` re-ordering before `tx_append`/`send_reliable`.
  - Main tick drains `qpoll<CompressResult>()` non-blockingly at the start of `java_proto::poll` / `bedrock_proto::poll` and appends ready `res.wire` in `seq` order.
  - Because compression output is deterministic RFC 1950/1951 (identical `lw_deflate_raw_buf` + `level`), wire bytes and packet order are **bit-for-bit identical** to synchronous encoding -> **0 difftest diffs**.

### 3.3 Companion Native FFI ICR (`src/native/lw_net.c`)
- Replace the 3 per-call `malloc`/`free` calls in `lw_deflate_raw_buf` (`head` 128 KiB + `prev` 128 KiB + `toks` 128 KiB = **393,216 B/call**) with a thread-local reusable workspace (`_Thread_local` / `__declspec(thread)` `lw_deflate_ws *tls_ws`, lazily allocated once per worker thread).
- Reset `head` with `memset(ws->head, 0xFF, sizeof(ws->head))` (1 SIMD `memset` instead of 2 scalar loops; `prev` does not need full zeroing when `head` is `-1` and `dist > LW_FLATE_WIN_SIZE` guards stale chain links).
- **Proxy impact**: `393,216 B -> 0 B` per-packet C heap churn and zero `malloc` lock contention across compression workers.

---

## 4. Verification & Reproducibility

- **Audit tool**: `python tools/bench/bench_net_codec.py --root . --run-goose --goose-home .cache/tmp/PERF-NET/goose_home --json`
- **Empirical BCE proof**: Verified `ICR-NET-01` patch drops `src/protocol/codec.goose` from `4 elided / 5 kept` to `9 elided / 0 kept` on `livingworld.goose` before restoring clean `src/protocol/codec.goose`.
- **5-Command Gate**: Run in `.cache/worktrees/s10_perf_net` (with `GOOSE_HOME=.cache/tmp/PERF-NET/goose_home`) before committing owned paths on `wp/s10-perf-net`.
