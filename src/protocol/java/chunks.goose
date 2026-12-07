// Java Edition progressive nearest-first chunk streaming, batch pacing, and unload.
//
// Invariants:
// - Per-tick chunk streaming is time-capped at `CHUNK_PUMP_BUDGET_NS` (6 ms) and new terrain
//   generation at `MAX_NEW_CHUNKS_PER_TICK` (1, or 2 during initial spawn) to protect 20 Hz MSPT.
// - `record_chunk_batch_received` rejects NaN and clamps client pacing to [1, 64]; `effective_view_dist`
//   clamps radius to [1, 12] and `update_chunk_window` unloads chunks beyond `r + 1`.
namespace java_proto;

import std;
import os;
import world.world;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

const CHUNK_PUMP_BUDGET_NS:    i64 = 6000000; // 6ms max per tick across all Java chunk streaming so 20 Hz tick never stalls
const MAX_NEW_CHUNKS_PER_TICK: i32 = 1;       // cap brand-new terrain generation to 1 chunk/tick during exploration
const MAX_NEW_CHUNKS_INITIAL:  i32 = 2;       // allow 2 new chunks on initial spawn batch (loaded_chunks == 0)
const ASYNC_PREFETCH_PER_PUMP: i32 = 16;      // bounded nearest-first async SteelMC prefetch requests per pump call
const MAX_SCAN_PER_PUMP:       i32 = 64;      // cap per-pump queue scans so deferred chunks never stall Phase 0
const ASYNC_QUEUE_FULL:        u8  = 3;       // matches terrain::ASYNC_ENQUEUE_FULL without extra layer import

struct ChunkBatchPace {
    fd:                i64 = -1,
    desired_per_batch: i32 = 9,
}

var g_chunk_tick_ns:  i64                  = 0;
var g_chunk_tick_gen: i32                  = 0;
var g_chunk_hdr:      u8[>..]              = [];
var g_chunk_batch:    u8[>..]              = [];
var g_chunk_pkt:      u8[>..]              = [];
var g_chunk_defer:    i64[..1024]          = [];
var g_chunk_paces:    ChunkBatchPace[..64] = [];

fn record_chunk_batch_received(fd: i64, chunks_per_tick: f32) {
    if fd < 0 { return; }
    // Reject NaN/±Inf; clamp in f32 before casting to i32 to match vanilla Java 26.3 range [1..64].
    if chunks_per_tick != chunks_per_tick || (chunks_per_tick - chunks_per_tick) != 0.0 { return; }
    var desired: i32 = 1;
    if chunks_per_tick >= 64.0 {
        desired = 64;
    } else if chunks_per_tick > 1.0 {
        desired = chunks_per_tick as i32;
        if desired < 1 { desired = 1; }
        if desired > 64 { desired = 64; }
    }
    for &p in g_chunk_paces {
        if p.fd == fd {
            p.desired_per_batch = desired;
            return;
        }
    }
    if g_chunk_paces.len < 64 {
        g_chunk_paces.push(ChunkBatchPace { fd: fd, desired_per_batch: desired });
    } else {
        g_chunk_paces[0] = ChunkBatchPace { fd: fd, desired_per_batch: desired };
    }
}

fn desired_chunks_for_fd(fd: i64, fallback: i32) -> i32 {
    if fd < 0 { return fallback; }
    for &p in g_chunk_paces {
        if p.fd == fd { return p.desired_per_batch; }
    }
    return fallback;
}

fn begin_chunk_tick() {
    g_chunk_tick_ns = 0;
    g_chunk_tick_gen = 0;
}

fn pack_chunk_key(cx: i32, cz: i32) -> i64 {
    return ((cx as i64) << 32) | ((cz as i64) & 0xFFFFFFFF);
}

fn has_loaded_chunk(c: JavaConn&, key: i64) -> bool {
    for k in c.loaded_chunks {
        if k == key { return true; }
    }
    return false;
}

fn effective_view_dist(s: Server&, c: JavaConn&) -> i32 {
    var r = s.view_dist;
    if c.client_view_dist > 0 && c.client_view_dist < r {
        r = c.client_view_dist;
    }
    if r < 1 { r = 1; }
    if r > 12 { r = 12; }
    return r;
}

// Cancel pending async worldgen requests from `c.chunk_queue` for `dim` that are now outside
// `(center_cx, center_cz)` view distance + 1 and not needed by any other Play client in `dim`.
fn jvch_abs_diff_i64(a: i32, b: i32) -> i64 {
    let ai: i64 = a;
    let bi: i64 = b;
    return if ai > bi { ai - bi } else { bi - ai };
}

fn prune_stale_async_chunks_dim(
    s:         Server&,
    pmgr:      player::Manager&,
    c:         JavaConn&,
    w:         world::World&,
    dim:       i32,
    center_cx: i32,
    center_cz: i32,
) {
    if w.is_superflat || c.chunk_q_head < 0 || c.chunk_q_head >= c.chunk_queue.len { return; }
    let r: i64 = effective_view_dist(s, c);
    var i: i64 = c.chunk_q_head;
    while i < c.chunk_queue.len {
        let key = c.chunk_queue[i];
        let kcx = (key >> 32) as i32;
        let kcz = (key & 0xFFFFFFFF) as i32;
        let dx = jvch_abs_diff_i64(kcx, center_cx);
        let dz = jvch_abs_diff_i64(kcz, center_cz);
        if dx > r + 1 || dz > r + 1 {
            var needed_elsewhere = false;
            for &o in s.conns {
                if o.fd < 0 || o.fd == c.fd || o.state != ConnState.Play { continue; }
                if o.player_idx < 0 || o.player_idx >= pmgr.players.len || pmgr.players[o.player_idx].dim != dim { continue; }
                let orad: i64 = (effective_view_dist(s, o) as i64) + 1;
                let odx = jvch_abs_diff_i64(kcx, o.last_cx);
                let odz = jvch_abs_diff_i64(kcz, o.last_cz);
                if odx <= orad && odz <= orad {
                    needed_elsewhere = true;
                    break;
                }
            }
            if !needed_elsewhere {
                let _ = world::cancel_chunk_dim_async(w, dim, kcx, kcz);
            }
        }
        i++;
    }
}

// Cancel pending async Overworld worldgen requests from `c.chunk_queue` that are now outside
// `(center_cx, center_cz)` view distance + 1 and not needed by any other Play client (legacy wrapper).
fn prune_stale_async_chunks(s: Server&, c: JavaConn&, w: world::World&, center_cx: i32, center_cz: i32) {
    if w.is_superflat || c.chunk_q_head < 0 || c.chunk_q_head >= c.chunk_queue.len { return; }
    let r: i64 = effective_view_dist(s, c);
    var i: i64 = c.chunk_q_head;
    while i < c.chunk_queue.len {
        let key = c.chunk_queue[i];
        let kcx = (key >> 32) as i32;
        let kcz = (key & 0xFFFFFFFF) as i32;
        let dx = jvch_abs_diff_i64(kcx, center_cx);
        let dz = jvch_abs_diff_i64(kcz, center_cz);
        if dx > r + 1 || dz > r + 1 {
            var needed_elsewhere = false;
            for &o in s.conns {
                if o.fd < 0 || o.fd == c.fd || o.state != ConnState.Play { continue; }
                let orad: i64 = (effective_view_dist(s, o) as i64) + 1;
                let odx = jvch_abs_diff_i64(kcx, o.last_cx);
                let odz = jvch_abs_diff_i64(kcz, o.last_cz);
                if odx <= orad && odz <= orad {
                    needed_elsewhere = true;
                    break;
                }
            }
            if !needed_elsewhere {
                let _ = world::cancel_chunk_dim_async(w, world::DIM_OVERWORLD, kcx, kcz);
            }
        }
        i++;
    }
}

// Re-queue chunks in radius sorted nearest-first and unload chunks outside radius.
fn update_chunk_window(s: Server&, c: JavaConn&, center_cx: i32, center_cz: i32) {
    let r = effective_view_dist(s, c);
    g_chunk_hdr.clear();
    java_packets::encode_set_chunk_cache_center(g_chunk_hdr, center_cx, center_cz);
    // Unload out-of-range chunks via ForgetLevelChunk
    var i: i64 = 0;
    while i < c.loaded_chunks.len {
        let key = c.loaded_chunks[i];
        let kcx = (key >> 32) as i32;
        let kcz = (key & 0xFFFFFFFF) as i32;
        let dx = if kcx > center_cx { kcx - center_cx } else { center_cx - kcx };
        let dz = if kcz > center_cz { kcz - center_cz } else { center_cz - kcz };
        if dx > r + 1 || dz > r + 1 {
            java_packets::encode_forget_chunk(g_chunk_hdr, kcx, kcz);
            let last = c.loaded_chunks.len - 1;
            c.loaded_chunks[i] = c.loaded_chunks[last];
            c.loaded_chunks.pop();
            continue;
        }
        i++;
    }
    if g_chunk_hdr.len > 0 {
        send_conn(c, g_chunk_hdr);
    }

    // Queue missing chunks in rings (Chebyshev distance 0..r) for nearest-first streaming
    c.chunk_queue.clear();
    c.chunk_q_head = 0;
    var ring: i32 = 0;
    while ring <= r {
        var dz = -ring;
        while dz <= ring {
            var dx = -ring;
            while dx <= ring {
                let adx = if dx < 0 { -dx } else { dx };
                let adz = if dz < 0 { -dz } else { dz };
                if adx == ring || adz == ring {
                    let cx = center_cx + dx;
                    let cz = center_cz + dz;
                    let key = pack_chunk_key(cx, cz);
                    if !has_loaded_chunk(c, key) && c.chunk_queue.len < 1024 {
                        c.chunk_queue.push(key);
                    }
                }
                dx++;
            }
            dz++;
        }
        ring++;
    }
}

fn chunk_ring_dist(cx: i32, cz: i32, center_cx: i32, center_cz: i32) -> i32 {
    let dx = jvch_abs_diff_i64(cx, center_cx);
    let dz = jvch_abs_diff_i64(cz, center_cz);
    let m = if dx > dz { dx } else { dz };
    return if m > 2147483647 { 2147483647 } else { m as i32 };
}

fn pump_chunk_queue_dim(c: JavaConn&, w: world::World&, dim: i32, max_per_batch: i32) {
    if c.chunk_q_head < 0 || c.chunk_q_head >= c.chunk_queue.len || c.fd < 0 || c.tx_error || max_per_batch <= 0 { return; }
    let is_initial = !c.initial_chunk_sent && c.loaded_chunks.len == 0;
    if !is_initial && tx_pending_len(c) >= 65536 { return; }
    if !is_initial && g_chunk_tick_ns >= CHUNK_PUMP_BUDGET_NS { return; }
    let max_new: i32 = if is_initial { MAX_NEW_CHUNKS_INITIAL } else { MAX_NEW_CHUNKS_PER_TICK };
    let paced_max = desired_chunks_for_fd(c.fd, max_per_batch);
    let eff_batch_limit: i32 = if is_initial {
        max_per_batch
    } else if paced_max > max_per_batch {
        if paced_max > 16 { 16 } else { paced_max }
    } else {
        paced_max
    };
    let t_start = clock_ns();
    var count:      i32  = 0;
    var scanned:    i32  = 0;
    var prefetched: i32  = 0;
    var queue_full: bool = false;
    g_chunk_batch.clear();
    g_chunk_defer.clear();
    java_packets::encode_chunk_batch_start(g_chunk_batch);
    var idx: i64 = c.chunk_q_head;
    while idx < c.chunk_queue.len && count < eff_batch_limit && scanned < MAX_SCAN_PER_PUMP {
        let elapsed = clock_ns() - t_start;
        if (count > 0 || !is_initial) && (g_chunk_tick_ns + elapsed) >= CHUNK_PUMP_BUDGET_NS { break; }
        let key = c.chunk_queue[idx];
        idx++;
        scanned++;
        if has_loaded_chunk(c, key) { continue; }
        let cx = (key >> 32) as i32;
        let cz = (key & 0xFFFFFFFF) as i32;
        let existing_idx = world::find_chunk_dim(w, dim, cx, cz);
        if existing_idx >= 0 {
            java_packets::encode_chunk_data_with_light(g_chunk_batch, w.chunks[existing_idx]);
            if c.loaded_chunks.len < 1024 { c.loaded_chunks.push(key); }
            count++;
            continue;
        }
        var req_res: u8 = ASYNC_QUEUE_FULL;
        if !queue_full && prefetched < ASYNC_PREFETCH_PER_PUMP {
            let ring = chunk_ring_dist(cx, cz, c.last_cx, c.last_cz);
            req_res = world::request_chunk_dim_async(w, dim, cx, cz, ring);
            if req_res == ASYNC_QUEUE_FULL {
                queue_full = true;
            } else if req_res != world::CHUNK_ASYNC_SYNC_FALLBACK && req_res != world::CHUNK_ASYNC_ALREADY_LOADED {
                prefetched++;
            }
        }
        if req_res == world::CHUNK_ASYNC_ALREADY_LOADED {
            let ready_idx = world::find_chunk_dim(w, dim, cx, cz);
            if ready_idx >= 0 {
                java_packets::encode_chunk_data_with_light(g_chunk_batch, w.chunks[ready_idx]);
                if c.loaded_chunks.len < 1024 { c.loaded_chunks.push(key); }
                count++;
                continue;
            }
        }
        let allow_sync = (req_res == world::CHUNK_ASYNC_SYNC_FALLBACK && (g_chunk_tick_gen < max_new || (is_initial && count == 0))) || (is_initial && count == 0);
        if allow_sync {
            let cidx = world::ensure_chunk_dim(w, dim, cx, cz);
            g_chunk_tick_gen++;
            java_packets::encode_chunk_data_with_light(g_chunk_batch, w.chunks[cidx]);
            if c.loaded_chunks.len < 1024 { c.loaded_chunks.push(key); }
            count++;
        } else if g_chunk_defer.len < 1024 {
            g_chunk_defer.push(key);
        }
    }
    if !queue_full && prefetched < ASYNC_PREFETCH_PER_PUMP && idx < c.chunk_queue.len {
        var pidx = idx;
        var pscan: i32 = 0;
        while pidx < c.chunk_queue.len && prefetched < ASYNC_PREFETCH_PER_PUMP && pscan < MAX_SCAN_PER_PUMP {
            let elapsed = clock_ns() - t_start;
            if (g_chunk_tick_ns + elapsed) >= CHUNK_PUMP_BUDGET_NS { break; }
            let pkey = c.chunk_queue[pidx];
            pidx++;
            pscan++;
            if has_loaded_chunk(c, pkey) { continue; }
            let pcx = (pkey >> 32) as i32;
            let pcz = (pkey & 0xFFFFFFFF) as i32;
            if world::find_chunk_dim(w, dim, pcx, pcz) >= 0 { continue; }
            let pring = chunk_ring_dist(pcx, pcz, c.last_cx, c.last_cz);
            let pres = world::request_chunk_dim_async(w, dim, pcx, pcz, pring);
            if pres == world::CHUNK_ASYNC_SYNC_FALLBACK || pres == ASYNC_QUEUE_FULL { break; }
            if pres != world::CHUNK_ASYNC_ALREADY_LOADED { prefetched++; }
        }
    }
    if count > 0 {
        java_packets::encode_chunk_batch_finished(g_chunk_batch, count);
        send_conn(c, g_chunk_batch);
    }
    if g_chunk_defer.len > 0 {
        var tail = idx;
        while tail < c.chunk_queue.len && g_chunk_defer.len < 1024 {
            g_chunk_defer.push(c.chunk_queue[tail]);
            tail++;
        }
        c.chunk_queue.clear();
        for j in g_chunk_defer.len {
            c.chunk_queue.push(g_chunk_defer[j]);
        }
        c.chunk_q_head = 0;
    } else {
        c.chunk_q_head = idx;
        if c.chunk_q_head >= c.chunk_queue.len {
            c.chunk_queue.clear();
            c.chunk_q_head = 0;
        } else if c.chunk_q_head >= 512 {
            let keep = c.chunk_queue.len - c.chunk_q_head;
            let head = c.chunk_q_head;
            for j in keep {
                c.chunk_queue[j] = c.chunk_queue[head + j];
            }
            c.chunk_queue.resize(keep);
            c.chunk_q_head = 0;
        }
    }
    if count > 0 {
        c.initial_chunk_sent = true;
    }
    g_chunk_tick_ns += (clock_ns() - t_start);
}

fn pump_chunk_queue(c: JavaConn&, w: world::World&, max_per_batch: i32) {
    pump_chunk_queue_dim(c, w, world::DIM_OVERWORLD, max_per_batch);
}

fn broadcast_chunk_update_dim(s: Server&, w: world::World&, dim: i32, cx: i32, cz: i32) {
    let key = pack_chunk_key(cx, cz);
    var viewers:       i32 = 0;
    var shared_thresh: i32 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && has_loaded_chunk(c, key) {
            if viewers == 0 {
                shared_thresh = c.compression_threshold;
            }
            viewers++;
        }
    }
    if viewers == 0 { return; }
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 { return; }
    g_chunk_pkt.clear();
    java_packets::encode_chunk_batch_start(g_chunk_pkt);
    java_packets::encode_chunk_data_with_light(g_chunk_pkt, w.chunks[cidx]);
    java_packets::encode_chunk_batch_finished(g_chunk_pkt, 1);
    if viewers >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, g_chunk_pkt, shared_thresh);
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play && has_loaded_chunk(c, key) {
                if c.compression_threshold == shared_thresh {
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, g_chunk_pkt);
                }
            }
        }
        return;
    }
    if viewers >= 2 && shared_thresh < 0 {
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play && has_loaded_chunk(c, key) {
                if c.compression_threshold < 0 {
                    tx_append(c, g_chunk_pkt);
                } else {
                    send_conn(c, g_chunk_pkt);
                }
            }
        }
        return;
    }
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && has_loaded_chunk(c, key) {
            send_conn(c, g_chunk_pkt);
        }
    }
}

// Dimension-checked sibling of `broadcast_chunk_update_dim`: only sends the
// chunk update to Play connections whose player is currently in `dim`.
fn broadcast_chunk_update_for_dim(s: Server&, pmgr: player::Manager&, w: world::World&, dim: i32, cx: i32, cz: i32) {
    let key = pack_chunk_key(cx, cz);
    var viewers:       i32 = 0;
    var shared_thresh: i32 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play
            && c.player_idx >= 0 && c.player_idx < pmgr.players.len
            && pmgr.players[c.player_idx].dim == dim
            && has_loaded_chunk(c, key) {
            if viewers == 0 {
                shared_thresh = c.compression_threshold;
            }
            viewers++;
        }
    }
    if viewers == 0 { return; }
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 { return; }
    g_chunk_pkt.clear();
    java_packets::encode_chunk_batch_start(g_chunk_pkt);
    java_packets::encode_chunk_data_with_light(g_chunk_pkt, w.chunks[cidx]);
    java_packets::encode_chunk_batch_finished(g_chunk_pkt, 1);
    if viewers >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, g_chunk_pkt, shared_thresh);
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play
                && c.player_idx >= 0 && c.player_idx < pmgr.players.len
                && pmgr.players[c.player_idx].dim == dim
                && has_loaded_chunk(c, key) {
                if c.compression_threshold == shared_thresh {
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, g_chunk_pkt);
                }
            }
        }
        return;
    }
    if viewers >= 2 && shared_thresh < 0 {
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play
                && c.player_idx >= 0 && c.player_idx < pmgr.players.len
                && pmgr.players[c.player_idx].dim == dim
                && has_loaded_chunk(c, key) {
                if c.compression_threshold < 0 {
                    tx_append(c, g_chunk_pkt);
                } else {
                    send_conn(c, g_chunk_pkt);
                }
            }
        }
        return;
    }
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play
            && c.player_idx >= 0 && c.player_idx < pmgr.players.len
            && pmgr.players[c.player_idx].dim == dim
            && has_loaded_chunk(c, key) {
            send_conn(c, g_chunk_pkt);
        }
    }
}

fn broadcast_chunk_update(s: Server&, w: world::World&, cx: i32, cz: i32) {
    broadcast_chunk_update_dim(s, w, world::DIM_OVERWORLD, cx, cz);
}
