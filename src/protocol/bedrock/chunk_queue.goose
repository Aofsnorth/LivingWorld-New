// Bedrock Edition Protocol 2225 (26.66) chunk streaming queue & tick-budgeted pacer.
// Eliminates O(N^2) queue shifts, broken half-compaction silent drops at 512 entries,
// duplicate border enqueues, stale out-of-range chunk generation, and 20x/tick sub-tick
// poll burst amplification while preserving join-chunk priority and protocol invariants.
namespace bedrock_proto;

import std;
import protocol.bedrock.types;

// Fixed-capacity circular queue & generational open-addressed dedup table sizes (powers of 2).
const CHUNK_Q_CAP:        i64 = 1024;
const CHUNK_Q_HASH_CAP:   i64 = 2048;
const CHUNK_Q_HASH_MASK:  u64 = 2047;
const CHUNK_Q_MAX_RADIUS: i32 = 10;
const CHUNK_Q_LEGACY_CAP: i64 = 512;

// Bounded per-tick chunk streaming pacing constants (Bedrock 26.66 / Protocol 2225).
const CHUNK_PACE_JOIN_QUOTA:          i32 = 25;      // 5x5 immediate spawn area
const CHUNK_PACE_MIN_JOIN_PAD:        i32 = 9;       // 3x3 anti-starvation spawn pad
const CHUNK_PACE_JOIN_BURST_PER_TICK: i32 = 12;      // fast join burst without UDP/retx overflow
const CHUNK_PACE_STEADY_PER_TICK:     i32 = 8;       // steady-state chunks/tick after join quota
const CHUNK_PACE_MAX_NEW_GEN_TICK:    i32 = 2;       // matches BEDROCK_MAX_NEW_CHUNKS_PER_BATCH
const CHUNK_PACE_BUDGET_NS:           i64 = 8000000; // 8ms max per 20 Hz tick
const CHUNK_PACE_MAX_INFLIGHT:        i32 = 192;     // < RETX_SLOTS / 2 (256) backpressure gate
const CHUNK_PACE_MAX_BYTES_PER_TICK:  i32 = 196608;  // 192 KiB/tick (< 281.6 KB SCTP cap)

struct ChunkCoord {
    cx: i32 = 0,
    cz: i32 = 0,
}

// Zero-allocation fixed-capacity circular chunk queue with O(1) generational dedup.
struct ChunkStreamQueue {
    cx:             i32[1024] = [0; 1024],
    cz:             i32[1024] = [0; 1024],
    head:           i64       = 0,
    tail:           i64       = 0,
    count:          i64       = 0,
    hash_cx:        i32[2048] = [0; 2048],
    hash_cz:        i32[2048] = [0; 2048],
    hash_gen:       u32[2048] = [0; 2048],
    gen:            u32       = 1,
    enqueued_total: i64       = 0,
    dedup_skipped:  i64       = 0,
    dropped_full:   i64       = 0,
    pruned_stale:   i64       = 0,
    popped_total:   i64       = 0,
}

// Tick-gated chunk pacer: decouples chunk streaming from 2ms sub-tick poll() slices
// and enforces join-priority burst, steady-state cap, new-gen cap, byte cap, and backpressure.
struct ChunkPacer {
    last_tick:            u64  = 0,
    has_tick:             bool = false,
    sent_this_tick:       i32  = 0,
    new_gen_this_tick:    i32  = 0,
    bytes_this_tick:      i32  = 0,
    join_chunks_sent:     i32  = 0,
    join_priority_quota:  i32  = CHUNK_PACE_JOIN_QUOTA,
    join_burst_per_tick:  i32  = CHUNK_PACE_JOIN_BURST_PER_TICK,
    steady_per_tick:      i32  = CHUNK_PACE_STEADY_PER_TICK,
    max_new_gen_per_tick: i32  = CHUNK_PACE_MAX_NEW_GEN_TICK,
    max_bytes_per_tick:   i32  = CHUNK_PACE_MAX_BYTES_PER_TICK,
    max_inflight:         i32  = CHUNK_PACE_MAX_INFLIGHT,
    budget_ns:            i64  = CHUNK_PACE_BUDGET_NS,
    ticks_active:         i64  = 0,
    poll_calls_throttled: i64  = 0,
    backpressure_pauses:  i64  = 0,
    total_chunks_sent:    i64  = 0,
}

fn chunk_abs_i32(v: i32) -> i32 {
    if v < 0 { return -v; }
    return v;
}

fn chunk_dist_i64(a: i32, b: i32) -> i64 {
    let ai: i64 = a;
    let bi: i64 = b;
    let d = ai - bi;
    if d < 0 { return -d; }
    return d;
}

fn chunk_clamp_radius(radius: i32) -> i32 {
    if radius < 0 { return 0; }
    if radius > CHUNK_Q_MAX_RADIUS { return CHUNK_Q_MAX_RADIUS; }
    return radius;
}

fn chunk_coord_hash_slot(cx: i32, cz: i32) -> i64 {
    let ux = cx as! u32 as u64;
    let uz = cz as! u32 as u64;
    var h = (ux * 0x9E3779B1) ^ (uz * 0x85EBCA77);
    h = h ^ (h >> 16);
    h = h * 0xC2B2AE3D;
    h = h ^ (h >> 15);
    return (h & CHUNK_Q_HASH_MASK) as i64;
}

fn chunk_q_hash_next(slot: i64) -> i64 {
    let next = slot + 1;
    if next >= CHUNK_Q_HASH_CAP { return 0; }
    return next;
}

fn chunk_q_hash_dist(from_slot: i64, to_slot: i64) -> i64 {
    var d = to_slot - from_slot;
    if d < 0 { d += CHUNK_Q_HASH_CAP; }
    return d;
}

fn chunk_q_bump_gen(q: ChunkStreamQueue&) {
    q.gen += 1;
    if q.gen == 0 {
        for i in CHUNK_Q_HASH_CAP {
            q.hash_gen[i] = 0;
        }
        q.gen = 1;
    }
}

fn chunk_q_clear(q: ChunkStreamQueue&) {
    q.head = 0;
    q.tail = 0;
    q.count = 0;
    chunk_q_bump_gen(q);
}

fn chunk_q_len(q: ChunkStreamQueue&) -> i64 {
    return q.count;
}

fn chunk_q_is_empty(q: ChunkStreamQueue&) -> bool {
    return q.count == 0;
}

fn chunk_q_contains(q: ChunkStreamQueue&, cx: i32, cz: i32) -> bool {
    if q.count == 0 { return false; }
    var slot = chunk_coord_hash_slot(cx, cz);
    var probes: i64 = 0;
    while probes < CHUNK_Q_HASH_CAP {
        if q.hash_gen[slot] != q.gen { return false; }
        if q.hash_cx[slot] == cx && q.hash_cz[slot] == cz { return true; }
        slot = chunk_q_hash_next(slot);
        probes++;
    }
    return false;
}

fn chunk_q_hash_insert(q: ChunkStreamQueue&, cx: i32, cz: i32) -> bool {
    var slot = chunk_coord_hash_slot(cx, cz);
    var probes: i64 = 0;
    while probes < CHUNK_Q_HASH_CAP {
        if q.hash_gen[slot] != q.gen {
            q.hash_cx[slot] = cx;
            q.hash_cz[slot] = cz;
            q.hash_gen[slot] = q.gen;
            return true;
        }
        if q.hash_cx[slot] == cx && q.hash_cz[slot] == cz {
            return false;
        }
        slot = chunk_q_hash_next(slot);
        probes++;
    }
    return false;
}

// Knuth Algorithm R backward-shift deletion keeps probe chains valid with zero tombstones.
fn chunk_q_hash_remove(q: ChunkStreamQueue&, cx: i32, cz: i32) {
    var slot = chunk_coord_hash_slot(cx, cz);
    var probes: i64 = 0;
    while probes < CHUNK_Q_HASH_CAP {
        if q.hash_gen[slot] != q.gen { return; }
        if q.hash_cx[slot] == cx && q.hash_cz[slot] == cz {
            break;
        }
        slot = chunk_q_hash_next(slot);
        probes++;
    }
    if probes >= CHUNK_Q_HASH_CAP { return; }
    var hole = slot;
    q.hash_gen[hole] = 0;
    var curr = chunk_q_hash_next(hole);
    while q.hash_gen[curr] == q.gen {
        let nat = chunk_coord_hash_slot(q.hash_cx[curr], q.hash_cz[curr]);
        if chunk_q_hash_dist(nat, hole) < chunk_q_hash_dist(nat, curr) {
            q.hash_cx[hole] = q.hash_cx[curr];
            q.hash_cz[hole] = q.hash_cz[curr];
            q.hash_gen[hole] = q.gen;
            q.hash_gen[curr] = 0;
            hole = curr;
        }
        curr = chunk_q_hash_next(curr);
    }
}

// O(1) deduplicated enqueue into circular ring buffer.
fn chunk_q_enqueue(q: ChunkStreamQueue&, cx: i32, cz: i32) -> bool {
    if chunk_q_contains(q, cx, cz) {
        q.dedup_skipped++;
        return false;
    }
    if q.count >= CHUNK_Q_CAP {
        q.dropped_full++;
        return false;
    }
    let _ = chunk_q_hash_insert(q, cx, cz);
    q.cx[q.tail] = cx;
    q.cz[q.tail] = cz;
    q.tail += 1;
    if q.tail >= CHUNK_Q_CAP { q.tail = 0; }
    q.count += 1;
    q.enqueued_total += 1;
    return true;
}

// O(1) pop from circular ring buffer (zero element shifts, zero allocations).
fn chunk_q_pop(q: ChunkStreamQueue&) -> ChunkCoord, bool {
    if q.count <= 0 {
        return ChunkCoord {}, false;
    }
    let coord = ChunkCoord { cx: q.cx[q.head], cz: q.cz[q.head] };
    q.head += 1;
    if q.head >= CHUNK_Q_CAP { q.head = 0; }
    q.count -= 1;
    q.popped_total += 1;
    chunk_q_hash_remove(q, coord.cx, coord.cz);
    return coord, true;
}

// Peek front element without removing it.
fn chunk_q_peek(q: ChunkStreamQueue&) -> ChunkCoord, bool {
    if q.count <= 0 {
        return ChunkCoord {}, false;
    }
    return ChunkCoord { cx: q.cx[q.head], cz: q.cz[q.head] }, true;
}

// Linear O(N) in-place pruning of queued chunks outside [center_cx - r, center_cx + r] x [center_cz - r, center_cz + r].
fn chunk_q_prune_outside(q: ChunkStreamQueue&, center_cx: i32, center_cz: i32, radius: i32) -> i64 {
    if q.count <= 0 { return 0; }
    let r = chunk_clamp_radius(radius);
    var kept_cx: i32[1024] = [0; 1024];
    var kept_cz: i32[1024] = [0; 1024];
    var kept:    i64       = 0;
    var pruned:  i64       = 0;
    var idx = q.head;
    var i: i64 = 0;
    while i < q.count {
        let cx = q.cx[idx];
        let cz = q.cz[idx];
        if chunk_dist_i64(cx, center_cx) <= r && chunk_dist_i64(cz, center_cz) <= r {
            kept_cx[kept] = cx;
            kept_cz[kept] = cz;
            kept++;
        } else {
            pruned++;
        }
        idx += 1;
        if idx >= CHUNK_Q_CAP { idx = 0; }
        i++;
    }
    if pruned == 0 { return 0; }
    q.head = 0;
    q.tail = kept;
    if q.tail >= CHUNK_Q_CAP { q.tail = 0; }
    q.count = kept;
    q.pruned_stale += pruned;
    chunk_q_bump_gen(q);
    for k in kept {
        q.cx[k] = kept_cx[k];
        q.cz[k] = kept_cz[k];
        let _ = chunk_q_hash_insert(q, kept_cx[k], kept_cz[k]);
    }
    return pruned;
}

fn chunk_q_enqueue_if_delta(
    q:      ChunkStreamQueue&,
    cx:     i32,
    cz:     i32,
    old_cx: i32,
    old_cz: i32,
    r:      i32,
) -> i64 {
    if chunk_dist_i64(cx, old_cx) > r || chunk_dist_i64(cz, old_cz) > r {
        if chunk_q_enqueue(q, cx, cz) { return 1; }
    }
    return 0;
}

// Enqueues concentric Chebyshev rings 0..=r around (center_cx, center_cz).
// Within each ring, visits perimeter offsets in increasing Euclidean distance
// (cardinals k=0, then symmetric pairs k=1..ring-1, then corners k=ring).
fn chunk_q_enqueue_rings(q: ChunkStreamQueue&, center_cx: i32, center_cz: i32, radius: i32) -> i64 {
    let r = chunk_clamp_radius(radius);
    chunk_q_clear(q);
    var added: i64 = 0;
    if chunk_q_enqueue(q, center_cx, center_cz) { added++; }
    var ring: i32 = 1;
    while ring <= r {
        // k = 0: 4 cardinal points (distance^2 = ring^2)
        if chunk_q_enqueue(q, center_cx, center_cz - ring) { added++; }
        if chunk_q_enqueue(q, center_cx, center_cz + ring) { added++; }
        if chunk_q_enqueue(q, center_cx - ring, center_cz) { added++; }
        if chunk_q_enqueue(q, center_cx + ring, center_cz) { added++; }
        // k = 1..ring-1: 8 symmetric perimeter points (distance^2 = ring^2 + k^2)
        var k: i32 = 1;
        while k < ring {
            if chunk_q_enqueue(q, center_cx - k, center_cz - ring) { added++; }
            if chunk_q_enqueue(q, center_cx + k, center_cz - ring) { added++; }
            if chunk_q_enqueue(q, center_cx - k, center_cz + ring) { added++; }
            if chunk_q_enqueue(q, center_cx + k, center_cz + ring) { added++; }
            if chunk_q_enqueue(q, center_cx - ring, center_cz - k) { added++; }
            if chunk_q_enqueue(q, center_cx - ring, center_cz + k) { added++; }
            if chunk_q_enqueue(q, center_cx + ring, center_cz - k) { added++; }
            if chunk_q_enqueue(q, center_cx + ring, center_cz + k) { added++; }
            k++;
        }
        // k = ring: 4 corner points (distance^2 = 2 * ring^2)
        if chunk_q_enqueue(q, center_cx - ring, center_cz - ring) { added++; }
        if chunk_q_enqueue(q, center_cx + ring, center_cz - ring) { added++; }
        if chunk_q_enqueue(q, center_cx - ring, center_cz + ring) { added++; }
        if chunk_q_enqueue(q, center_cx + ring, center_cz + ring) { added++; }
        ring++;
    }
    return added;
}

// Prunes stale out-of-range chunks and enqueues newly entered border chunks
// in closest-first Euclidean-within-ring order instead of row-major corner-first.
fn chunk_q_enqueue_movement_delta(
    q:      ChunkStreamQueue&,
    old_cx: i32,
    old_cz: i32,
    new_cx: i32,
    new_cz: i32,
    radius: i32,
) -> i64, i64 {
    let r = chunk_clamp_radius(radius);
    let pruned = chunk_q_prune_outside(q, new_cx, new_cz, r);
    var added: i64 = 0;
    added += chunk_q_enqueue_if_delta(q, new_cx, new_cz, old_cx, old_cz, r);
    var ring: i32 = 1;
    while ring <= r {
        added += chunk_q_enqueue_if_delta(q, new_cx, new_cz - ring, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx, new_cz + ring, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx - ring, new_cz, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx + ring, new_cz, old_cx, old_cz, r);
        var k: i32 = 1;
        while k < ring {
            added += chunk_q_enqueue_if_delta(q, new_cx - k, new_cz - ring, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx + k, new_cz - ring, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx - k, new_cz + ring, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx + k, new_cz + ring, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx - ring, new_cz - k, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx - ring, new_cz + k, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx + ring, new_cz - k, old_cx, old_cz, r);
            added += chunk_q_enqueue_if_delta(q, new_cx + ring, new_cz + k, old_cx, old_cz, r);
            k++;
        }
        added += chunk_q_enqueue_if_delta(q, new_cx - ring, new_cz - ring, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx + ring, new_cz - ring, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx - ring, new_cz + ring, old_cx, old_cz, r);
        added += chunk_q_enqueue_if_delta(q, new_cx + ring, new_cz + ring, old_cx, old_cz, r);
        ring++;
    }
    return added, pruned;
}

// ---------------------------------------------------------------------------
// Bounded Per-Tick Burst Pacer (decoupled from 2ms sub-tick poll() slices)
// ---------------------------------------------------------------------------

fn chunk_pacer_reset(p: ChunkPacer&) {
    p.last_tick = 0;
    p.has_tick = false;
    p.sent_this_tick = 0;
    p.new_gen_this_tick = 0;
    p.bytes_this_tick = 0;
    p.join_chunks_sent = 0;
    p.ticks_active = 0;
    p.poll_calls_throttled = 0;
    p.backpressure_pauses = 0;
    p.total_chunks_sent = 0;
}

fn chunk_pacer_begin_tick(p: ChunkPacer&, tick: u64) {
    if !p.has_tick || tick != p.last_tick {
        p.last_tick = tick;
        p.has_tick = true;
        p.sent_this_tick = 0;
        p.new_gen_this_tick = 0;
        p.bytes_this_tick = 0;
        p.ticks_active += 1;
    }
}

fn chunk_pacer_tick_limit(p: ChunkPacer&) -> i32 {
    if p.join_chunks_sent < p.join_priority_quota {
        return p.join_burst_per_tick;
    }
    return p.steady_per_tick;
}

// Returns the maximum number of chunks allowed to be pumped on this poll/tick call.
// Guarantees join 3x3 spawn pad never starves under backpressure, and sub-tick 2ms
// poll() calls within the same tick cannot amplify burst rate beyond the tick cap.
fn chunk_pacer_compute_budget(p: ChunkPacer&, tick: u64, requested_max: i32, inflight_frames: i32) -> i32 {
    chunk_pacer_begin_tick(p, tick);
    let limit = chunk_pacer_tick_limit(p);
    var rem = limit - p.sent_this_tick;
    if rem <= 0 || p.bytes_this_tick >= p.max_bytes_per_tick {
        p.poll_calls_throttled += 1;
        return 0;
    }
    if inflight_frames >= p.max_inflight {
        if p.join_chunks_sent < CHUNK_PACE_MIN_JOIN_PAD && p.sent_this_tick == 0 {
            return 1;
        }
        p.backpressure_pauses += 1;
        return 0;
    }
    if requested_max > 0 && requested_max < rem {
        rem = requested_max;
    }
    return rem;
}

fn chunk_pacer_can_send_next(p: ChunkPacer&, already_loaded: bool, elapsed_ns: i64, inflight_frames: i32) -> bool {
    let limit = chunk_pacer_tick_limit(p);
    if p.sent_this_tick >= limit { return false; }
    if p.sent_this_tick > 0 && p.bytes_this_tick >= p.max_bytes_per_tick { return false; }
    if p.sent_this_tick > 0 && elapsed_ns >= p.budget_ns { return false; }
    if !already_loaded && p.new_gen_this_tick >= p.max_new_gen_per_tick && p.sent_this_tick > 0 {
        return false;
    }
    if inflight_frames >= p.max_inflight {
        if p.join_chunks_sent < CHUNK_PACE_MIN_JOIN_PAD && p.sent_this_tick == 0 {
            return true;
        }
        p.backpressure_pauses += 1;
        return false;
    }
    return true;
}

fn chunk_pacer_record_send(p: ChunkPacer&, already_loaded: bool, wire_bytes: i32) {
    p.sent_this_tick += 1;
    p.total_chunks_sent += 1;
    if wire_bytes > 0 {
        p.bytes_this_tick += wire_bytes;
    }
    if !already_loaded {
        p.new_gen_this_tick += 1;
    }
    if p.join_chunks_sent < p.join_priority_quota {
        p.join_chunks_sent += 1;
    }
}

// ---------------------------------------------------------------------------
// Drop-In Adapters for BedrockPeer.chunk_q_cx / chunk_q_cz / chunk_q_head
// (Zero struct changes in types.goose; fixes half-compaction bug & adds dedup/pruning)
// ---------------------------------------------------------------------------

fn peer_chunk_q_pending(peer: BedrockPeer&) -> i64 {
    if peer.chunk_q_head >= peer.chunk_q_cx.len { return 0; }
    return peer.chunk_q_cx.len - peer.chunk_q_head;
}

// Compacts BedrockPeer.chunk_q_* in place when empty, past half capacity, or full with dead prefix.
// Returns the number of elements shifted.
fn peer_chunk_q_compact(peer: BedrockPeer&) -> i64 {
    let total = peer.chunk_q_cx.len;
    let head = peer.chunk_q_head;
    if head <= 0 { return 0; }
    if head >= total {
        peer.chunk_q_cx.clear();
        peer.chunk_q_cz.clear();
        peer.chunk_q_head = 0;
        return 0;
    }
    if (head * 2) < total && total < CHUNK_Q_LEGACY_CAP {
        return 0;
    }
    let rem = total - head;
    for i in rem {
        peer.chunk_q_cx[i] = peer.chunk_q_cx[head + i];
        peer.chunk_q_cz[i] = peer.chunk_q_cz[head + i];
    }
    for _ in head {
        let _ = peer.chunk_q_cx.pop();
        let _ = peer.chunk_q_cz.pop();
    }
    peer.chunk_q_head = 0;
    return rem;
}

fn peer_chunk_q_contains(peer: BedrockPeer&, cx: i32, cz: i32) -> bool {
    var i = peer.chunk_q_head;
    while i < peer.chunk_q_cx.len {
        if peer.chunk_q_cx[i] == cx && peer.chunk_q_cz[i] == cz { return true; }
        i++;
    }
    return false;
}

fn peer_chunk_q_enqueue(peer: BedrockPeer&, cx: i32, cz: i32) -> bool {
    let _ = peer_chunk_q_compact(peer);
    if peer_chunk_q_contains(peer, cx, cz) { return false; }
    if peer.chunk_q_cx.len >= CHUNK_Q_LEGACY_CAP { return false; }
    peer.chunk_q_cx.push(cx);
    peer.chunk_q_cz.push(cz);
    return true;
}

fn peer_chunk_q_prune_outside(peer: BedrockPeer&, center_cx: i32, center_cz: i32, radius: i32) -> i64 {
    let total = peer.chunk_q_cx.len;
    let head = peer.chunk_q_head;
    if head >= total {
        if total > 0 {
            peer.chunk_q_cx.clear();
            peer.chunk_q_cz.clear();
            peer.chunk_q_head = 0;
        }
        return 0;
    }
    let r = chunk_clamp_radius(radius);
    var write_idx: i64 = 0;
    var pruned:    i64 = 0;
    var i = head;
    while i < total {
        let cx = peer.chunk_q_cx[i];
        let cz = peer.chunk_q_cz[i];
        if chunk_dist_i64(cx, center_cx) <= r && chunk_dist_i64(cz, center_cz) <= r {
            peer.chunk_q_cx[write_idx] = cx;
            peer.chunk_q_cz[write_idx] = cz;
            write_idx++;
        } else {
            pruned++;
        }
        i++;
    }
    let drop_n = total - write_idx;
    for _ in drop_n {
        let _ = peer.chunk_q_cx.pop();
        let _ = peer.chunk_q_cz.pop();
    }
    peer.chunk_q_head = 0;
    return pruned;
}

fn peer_chunk_q_enqueue_rings(peer: BedrockPeer&, center_cx: i32, center_cz: i32, radius: i32) -> i64 {
    let r = chunk_clamp_radius(radius);
    peer.chunk_q_cx.clear();
    peer.chunk_q_cz.clear();
    peer.chunk_q_head = 0;
    var added: i64 = 0;
    if peer_chunk_q_enqueue(peer, center_cx, center_cz) { added++; }
    var ring: i32 = 1;
    while ring <= r {
        if peer_chunk_q_enqueue(peer, center_cx, center_cz - ring) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx, center_cz + ring) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx - ring, center_cz) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx + ring, center_cz) { added++; }
        var k: i32 = 1;
        while k < ring {
            if peer_chunk_q_enqueue(peer, center_cx - k, center_cz - ring) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx + k, center_cz - ring) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx - k, center_cz + ring) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx + k, center_cz + ring) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx - ring, center_cz - k) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx - ring, center_cz + k) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx + ring, center_cz - k) { added++; }
            if peer_chunk_q_enqueue(peer, center_cx + ring, center_cz + k) { added++; }
            k++;
        }
        if peer_chunk_q_enqueue(peer, center_cx - ring, center_cz - ring) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx + ring, center_cz - ring) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx - ring, center_cz + ring) { added++; }
        if peer_chunk_q_enqueue(peer, center_cx + ring, center_cz + ring) { added++; }
        ring++;
    }
    return added;
}

fn peer_chunk_q_enqueue_move(
    peer:   BedrockPeer&,
    old_cx: i32,
    old_cz: i32,
    new_cx: i32,
    new_cz: i32,
    radius: i32,
) -> i64, i64 {
    let r = chunk_clamp_radius(radius);
    let pruned = peer_chunk_q_prune_outside(peer, new_cx, new_cz, r);
    var added: i64 = 0;
    var ring:  i32 = 0;
    while ring <= r {
        if ring == 0 {
            if chunk_dist_i64(new_cx, old_cx) > r || chunk_dist_i64(new_cz, old_cz) > r {
                if peer_chunk_q_enqueue(peer, new_cx, new_cz) { added++; }
            }
        } else {
            if chunk_dist_i64(new_cx, old_cx) > r || chunk_dist_i64(new_cz - ring, old_cz) > r {
                if peer_chunk_q_enqueue(peer, new_cx, new_cz - ring) { added++; }
            }
            if chunk_dist_i64(new_cx, old_cx) > r || chunk_dist_i64(new_cz + ring, old_cz) > r {
                if peer_chunk_q_enqueue(peer, new_cx, new_cz + ring) { added++; }
            }
            if chunk_dist_i64(new_cx - ring, old_cx) > r || chunk_dist_i64(new_cz, old_cz) > r {
                if peer_chunk_q_enqueue(peer, new_cx - ring, new_cz) { added++; }
            }
            if chunk_dist_i64(new_cx + ring, old_cx) > r || chunk_dist_i64(new_cz, old_cz) > r {
                if peer_chunk_q_enqueue(peer, new_cx + ring, new_cz) { added++; }
            }
            var k: i32 = 1;
            while k < ring {
                let dxs: i32[8] = [-k, k, -k, k, -ring, -ring, ring, ring];
                let dzs: i32[8] = [-ring, -ring, ring, ring, -k, k, -k, k];
                for j in 8 {
                    let cx = new_cx + dxs[j];
                    let cz = new_cz + dzs[j];
                    if chunk_dist_i64(cx, old_cx) > r || chunk_dist_i64(cz, old_cz) > r {
                        if peer_chunk_q_enqueue(peer, cx, cz) { added++; }
                    }
                }
                k++;
            }
            let cxs: i32[4] = [-ring, ring, -ring, ring];
            let czs: i32[4] = [-ring, -ring, ring, ring];
            for j in 4 {
                let cx = new_cx + cxs[j];
                let cz = new_cz + czs[j];
                if chunk_dist_i64(cx, old_cx) > r || chunk_dist_i64(cz, old_cz) > r {
                    if peer_chunk_q_enqueue(peer, cx, cz) { added++; }
                }
            }
        }
        ring++;
    }
    return added, pruned;
}
