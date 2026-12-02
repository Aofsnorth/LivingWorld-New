// Bedrock Edition 26.66 (Protocol 2225) Chunk Streaming Queue & Pacing Tests (W13-BL04).
namespace test_bedrock_chunk_queue;

import std;
import lw.protocol.bedrock.types;
import lw.protocol.bedrock.chunk_queue;

fn chebyshev_dist(cx: i32, cz: i32, center_cx: i32, center_cz: i32) -> i32 {
    let dx = bedrock_proto::chunk_abs_i32(cx - center_cx);
    let dz = bedrock_proto::chunk_abs_i32(cz - center_cz);
    if dx > dz { return dx; }
    return dz;
}

fn sq_dist(cx: i32, cz: i32, center_cx: i32, center_cz: i32) -> i32 {
    let dx = cx - center_cx;
    let dz = cz - center_cz;
    return dx * dx + dz * dz;
}

fn test_ring_enqueue_distance_order() {
    var q = bedrock_proto::ChunkStreamQueue {};
    let added = bedrock_proto::chunk_q_enqueue_rings(q, 5, -3, 10);
    assert(added == 441);
    assert(bedrock_proto::chunk_q_len(q) == 441);
    assert(q.dropped_full == 0);
    assert(q.dedup_skipped == 0);

    // Center chunk must be first.
    let first, ok0 = bedrock_proto::chunk_q_pop(q);
    assert(ok0 && first.cx == 5 && first.cz == -3);

    // Verify monotonic Chebyshev ring order and non-decreasing Euclidean distance within each ring.
    var prev_ring: i32 = 0;
    var prev_sq:   i32 = 0;
    var popped:    i64 = 1;
    while !bedrock_proto::chunk_q_is_empty(q) {
        let c, ok = bedrock_proto::chunk_q_pop(q);
        assert(ok);
        let ring = chebyshev_dist(c.cx, c.cz, 5, -3);
        let d2 = sq_dist(c.cx, c.cz, 5, -3);
        assert(ring >= prev_ring);
        if ring == prev_ring {
            assert(d2 >= prev_sq);
        }
        prev_ring = ring;
        prev_sq = d2;
        popped++;
    }
    assert(popped == 441);
    assert(q.popped_total == 441);
    assert(bedrock_proto::chunk_q_is_empty(q));
}

fn test_ring_wraparound_no_drops_and_hash_delete() {
    var q = bedrock_proto::ChunkStreamQueue {};
    // Enqueue and pop 2,048 chunks across 2 full ring wrap-arounds with zero drops and zero shifts.
    var next_enq:     i32 = 0;
    var expected_pop: i32 = 0;
    while expected_pop < 2048 {
        var batch: i32 = 0;
        while batch < 16 && next_enq < 2048 {
            let ok = bedrock_proto::chunk_q_enqueue(q, next_enq, -next_enq);
            assert(ok);
            // Immediate duplicate must be skipped in O(1).
            let dup = bedrock_proto::chunk_q_enqueue(q, next_enq, -next_enq);
            assert(!dup);
            next_enq++;
            batch++;
        }
        var pop_n: i32 = 0;
        while pop_n < 16 && expected_pop < 2048 {
            let c, ok = bedrock_proto::chunk_q_pop(q);
            assert(ok && c.cx == expected_pop && c.cz == -expected_pop);
            // After pop, hash backward-shift removal must allow re-enqueuing later.
            assert(!bedrock_proto::chunk_q_contains(q, c.cx, c.cz));
            expected_pop++;
            pop_n++;
        }
    }
    assert(q.dropped_full == 0);
    assert(q.dedup_skipped == 2048);
    assert(q.popped_total == 2048);
    assert(bedrock_proto::chunk_q_is_empty(q));

    // Re-enqueue previously popped coordinates to verify zero tombstone corruption.
    for i in 128 {
        assert(bedrock_proto::chunk_q_enqueue(q, i as i32, -(i as i32)));
    }
    assert(bedrock_proto::chunk_q_len(q) == 128);
}

fn test_dedup_and_stale_pruning_on_movement() {
    var q = bedrock_proto::ChunkStreamQueue {};
    let init_added = bedrock_proto::chunk_q_enqueue_rings(q, 0, 0, 10);
    assert(init_added == 441);

    // Move +1 in X: 21 stale chunks at cx=-10 pruned, 21 new chunks at cx=+11 added.
    let added1, pruned1 = bedrock_proto::chunk_q_enqueue_movement_delta(q, 0, 0, 1, 0, 10);
    assert(pruned1 == 21);
    assert(added1 == 21);
    assert(bedrock_proto::chunk_q_len(q) == 441);
    assert(!bedrock_proto::chunk_q_contains(q, -10, 0));
    assert(bedrock_proto::chunk_q_contains(q, 11, 0));

    // Move 4 more chunks during join (441 + 4*21 = 525 total enqueues, > legacy 512 cap): zero drops.
    var cur_cx: i32 = 1;
    while cur_cx < 5 {
        let a, p = bedrock_proto::chunk_q_enqueue_movement_delta(q, cur_cx, 0, cur_cx + 1, 0, 10);
        assert(a == 21 && p == 21);
        cur_cx++;
    }
    assert(q.dropped_full == 0);
    assert(bedrock_proto::chunk_q_len(q) == 441);

    // Border oscillation: re-enqueuing existing active chunks must dedup cleanly.
    let prev_dedup = q.dedup_skipped;
    assert(!bedrock_proto::chunk_q_enqueue(q, 5, 0));
    assert(!bedrock_proto::chunk_q_enqueue(q, 15, 0));
    assert(q.dedup_skipped == prev_dedup + 2);

    // Long teleport: all 441 old chunks pruned, 441 new chunks enqueued closest-first.
    let added_tp, pruned_tp = bedrock_proto::chunk_q_enqueue_movement_delta(q, 5, 0, 50, 50, 10);
    assert(pruned_tp == 441);
    assert(added_tp == 441);
    let front, ok_f = bedrock_proto::chunk_q_peek(q);
    assert(ok_f && front.cx == 50 && front.cz == 50);
}

fn test_pacer_subtick_and_join_priority() {
    var p = bedrock_proto::ChunkPacer {};

    // Simulate 20 sub-tick 2ms poll() calls during tick 1, each asking for 16 chunks.
    // Pacer must cap tick 1 at join_burst_per_tick (12) instead of 20 * 16 = 320.
    var tick1_sent: i32 = 0;
    for _ in 20 {
        let budget = bedrock_proto::chunk_pacer_compute_budget(p, 1, 16, 0);
        var i: i32 = 0;
        while i < budget {
            if !bedrock_proto::chunk_pacer_can_send_next(p, true, 1000000, 0) { break; }
            bedrock_proto::chunk_pacer_record_send(p, true, 4096);
            tick1_sent++;
            i++;
        }
    }
    assert(tick1_sent == bedrock_proto::CHUNK_PACE_JOIN_BURST_PER_TICK);
    assert(p.poll_calls_throttled == 19);

    // Tick 2: another 12 join chunks (24/25 join quota).
    let b2 = bedrock_proto::chunk_pacer_compute_budget(p, 2, 16, 0);
    assert(b2 == 12);
    for _ in 12 {
        bedrock_proto::chunk_pacer_record_send(p, true, 4096);
    }
    assert(p.join_chunks_sent == 24);

    // Tick 3: 1 remaining join chunk transitions pacer to steady_per_tick (8).
    let b3 = bedrock_proto::chunk_pacer_compute_budget(p, 3, 16, 0);
    assert(b3 == 12);
    bedrock_proto::chunk_pacer_record_send(p, true, 4096);
    assert(p.join_chunks_sent == 25);
    assert(bedrock_proto::chunk_pacer_tick_limit(p) == bedrock_proto::CHUNK_PACE_STEADY_PER_TICK);

    // Tick 4: steady-state cap is 8 chunks/tick and new-gen cap is 2 chunks/tick.
    let b4 = bedrock_proto::chunk_pacer_compute_budget(p, 4, 16, 0);
    assert(b4 == 8);
    assert(bedrock_proto::chunk_pacer_can_send_next(p, false, 1000000, 0));
    bedrock_proto::chunk_pacer_record_send(p, false, 4096);
    assert(bedrock_proto::chunk_pacer_can_send_next(p, false, 2000000, 0));
    bedrock_proto::chunk_pacer_record_send(p, false, 4096);
    // 3rd ungenerated chunk in same tick must be blocked, while already-loaded chunk is allowed.
    assert(!bedrock_proto::chunk_pacer_can_send_next(p, false, 2000000, 0));
    assert(bedrock_proto::chunk_pacer_can_send_next(p, true, 2000000, 0));
    // Exceeding 8ms budget stops further sends in this tick.
    assert(!bedrock_proto::chunk_pacer_can_send_next(p, true, bedrock_proto::CHUNK_PACE_BUDGET_NS, 0));

    // Tick 5: high inflight (>= 192) pauses steady-state chunks.
    let b5 = bedrock_proto::chunk_pacer_compute_budget(p, 5, 16, bedrock_proto::CHUNK_PACE_MAX_INFLIGHT);
    assert(b5 == 0);
    assert(p.backpressure_pauses == 1);

    // Fresh peer under heavy backpressure still gets 1 chunk/tick for its 3x3 spawn pad (anti-starvation).
    var p_join = bedrock_proto::ChunkPacer {};
    let bj = bedrock_proto::chunk_pacer_compute_budget(p_join, 10, 16, 300);
    assert(bj == 1);
    assert(bedrock_proto::chunk_pacer_can_send_next(p_join, true, 0, 300));
    bedrock_proto::chunk_pacer_record_send(p_join, true, 4096);
    // Second chunk in same congested tick is paused.
    assert(!bedrock_proto::chunk_pacer_can_send_next(p_join, true, 0, 300));
}

fn test_peer_adapter_half_compaction_and_dedup() {
    var peer = bedrock_proto::BedrockPeer {};
    let added = bedrock_proto::peer_chunk_q_enqueue_rings(peer, 0, 0, 10);
    assert(added == 441);
    assert(bedrock_proto::peer_chunk_q_pending(peer) == 441);

    // Simulate pumping 400 chunks so head=400, len=441 (41 active).
    peer.chunk_q_head = 400;
    assert(bedrock_proto::peer_chunk_q_pending(peer) == 41);

    // Enqueue 100 brand-new chunks: total historical pushes = 541 > 512.
    // Half-compaction must reclaim the 400 dead prefix slots with zero drops.
    var newly_added: i64 = 0;
    for i in 100 {
        if bedrock_proto::peer_chunk_q_enqueue(peer, 100 + (i as i32), 0) {
            newly_added++;
        }
    }
    assert(newly_added == 100);
    assert(peer.chunk_q_head == 0);
    assert(bedrock_proto::peer_chunk_q_pending(peer) == 141);

    // Duplicate enqueue must be rejected.
    assert(!bedrock_proto::peer_chunk_q_enqueue(peer, 100, 0));

    // Movement pruning removes all 100 distant chunks at cx >= 100.
    let pruned = bedrock_proto::peer_chunk_q_prune_outside(peer, 0, 0, 10);
    assert(pruned == 100);
    assert(bedrock_proto::peer_chunk_q_pending(peer) == 41);

    // Movement delta helper prunes stale edge and enqueues newly entered edge.
    let added_m, pruned_m = bedrock_proto::peer_chunk_q_enqueue_move(peer, 0, 0, 1, 0, 10);
    assert(added_m == 21);
    assert(pruned_m >= 0);
}

fn run_all() {
    test_ring_enqueue_distance_order();
    test_ring_wraparound_no_drops_and_hash_delete();
    test_dedup_and_stale_pruning_on_movement();
    test_pacer_subtick_and_join_priority();
    test_peer_adapter_half_compaction_and_dedup();
    print("[PASS] test_bedrock_chunk_queue (W13-BL04)");
}

fn main() {
    run_all();
}
