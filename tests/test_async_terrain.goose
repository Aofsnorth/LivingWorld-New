// Determinism & Non-Blocking Queue Tests for Async SteelMC Chunk Generation (W13-BS06).
namespace test_async_terrain;

import std;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;

fn run_all() {
    test_queue_bounds_dedup_and_cancel();
    test_deterministic_priority_order();
    test_zero_diff_determinism_multi_seed();
    test_section_pool_zero_leak();
    print("[PASS] test_async_terrain (backend=", terrain::worldgen_backend_name(), ")");
}

fn test_queue_bounds_dedup_and_cancel() {
    var q = terrain::AsyncChunkGenQueue {};
    terrain::async_gen_init(q, 3, 2);

    // Non-blocking poll on empty queue returns false immediately.
    var empty_c = chunk::Chunk {};
    var empty_m = terrain::AsyncGenMeta {};
    assert(!terrain::async_gen_poll(q, empty_c, empty_m));

    // Enqueue up to bounded capacity (3).
    assert(terrain::async_gen_enqueue(q, 424242, 0, 0, 10) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 424242, 1, 0, 5) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 424242, 2, 0, 8) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_pending_count(q) == 3);
    assert(terrain::async_gen_has_inflight(q, 424242, 1, 0));

    // Duplicate enqueue deduplicates and upgrades priority if lower.
    assert(terrain::async_gen_enqueue(q, 424242, 0, 0, 1) == terrain::ASYNC_ENQUEUE_DUPLICATE);
    assert(terrain::async_gen_pending_count(q) == 3);

    // 4th distinct request rejected with non-blocking backpressure.
    assert(terrain::async_gen_enqueue(q, 424242, 3, 0, 0) == terrain::ASYNC_ENQUEUE_FULL);

    // Cancel removes pending request and frees slot.
    assert(terrain::async_gen_cancel(q, 424242, 2, 0));
    assert(!terrain::async_gen_cancel(q, 424242, 99, 99));
    assert(terrain::async_gen_pending_count(q) == 2);
    assert(terrain::async_gen_enqueue(q, 424242, 3, 0, 2) == terrain::ASYNC_ENQUEUE_OK);

    // Zero max_chunks performs 0 work.
    assert(terrain::async_gen_step_budgeted(q, 0, 10000000) == 0);

    // Step 2 chunks (fills max_completed=2), then verify completed-buffer backpressure.
    let gen1 = terrain::async_gen_step_budgeted(q, 4, 60000000000);
    assert(gen1 == 2);
    assert(terrain::async_gen_completed_count(q) == 2);
    assert(terrain::async_gen_pending_count(q) == 1);

    // Duplicate enqueue for already-completed chunk is deduplicated.
    assert(terrain::async_gen_enqueue(q, 424242, 0, 0, 0) == terrain::ASYNC_ENQUEUE_DUPLICATE);

    // Completed buffer is full (2/2), so another step does 0 work until drained.
    assert(terrain::async_gen_step_budgeted(q, 2, 60000000000) == 0);

    let st = terrain::async_gen_stats(q);
    assert(st.total_enqueued == 4);
    assert(st.total_deduped == 2);
    assert(st.total_rejected_full == 1);
    assert(st.total_cancelled == 1);
    assert(st.total_generated == 2);

    terrain::async_gen_reset(q);
    assert(terrain::async_gen_pending_count(q) == 0);
    assert(terrain::async_gen_completed_count(q) == 0);
}

fn test_deterministic_priority_order() {
    var q = terrain::AsyncChunkGenQueue {};
    terrain::async_gen_init(q, 16, 16);

    // Enqueue with mixed priorities and tie-breaking submission sequence numbers.
    // Expected deterministic order:
    //   1) (0, 2)  priority=1, seq=2
    //   2) (0, 3)  priority=1, seq=4
    //   3) (0, 0)  priority=5, seq=1
    //   4) (0, 1)  priority=9, seq=3
    assert(terrain::async_gen_enqueue(q, 1337, 0, 0, 5) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 1337, 0, 2, 1) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 1337, 0, 1, 9) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 1337, 0, 3, 1) == terrain::ASYNC_ENQUEUE_OK);

    // Step 1 chunk per simulated tick until all 4 are ready.
    var ticks: i32 = 0;
    while terrain::async_gen_pending_count(q) > 0 {
        let did = terrain::async_gen_step_budgeted(q, 1, 60000000000);
        assert(did == 1);
        ticks++;
    }
    assert(ticks == 4);

    var out_chunks: chunk::Chunk[>..]          = [];
    var out_metas:  terrain::AsyncGenMeta[>..] = [];
    let drained = terrain::async_gen_drain_into(q, 4, out_chunks, out_metas);
    assert(drained == 4);
    assert(out_metas[0].cz == 2 && out_metas[0].priority == 1);
    assert(out_metas[1].cz == 3 && out_metas[1].priority == 1);
    assert(out_metas[2].cz == 0 && out_metas[2].priority == 5);
    assert(out_metas[3].cz == 1 && out_metas[3].priority == 9);

    for i in out_chunks.len {
        chunk::release_sections(out_chunks[i]);
    }
}

fn verify_seed_zero_diff(seed: i64) {
    let coords_x: i32[4] = [0, 1, -1, 2];
    let coords_z: i32[4] = [0, -1, 1, 3];

    // 1. Synchronous reference generation (SteelMC native when available, fallback otherwise).
    var sync_chunks: chunk::Chunk[4] = [chunk::Chunk {}; 4];
    var sync_hashes: u64[4]          = [0; 4];
    for i in 4 {
        terrain::generate_overworld(sync_chunks[i], seed, coords_x[i], coords_z[i]);
        assert(sync_chunks[i].generated);
        assert(chunk::non_air_count(sync_chunks[i]) > 10000);
        sync_hashes[i] = terrain::chunk_content_hash(sync_chunks[i]);
    }

    // 2. Async queue generation enqueued in reverse order with priorities restoring canonical order.
    var q = terrain::AsyncChunkGenQueue {};
    terrain::async_gen_init(q, 16, 16);
    var ri: i64 = 3;
    while ri >= 0 {
        let st = terrain::async_gen_enqueue(q, seed, coords_x[ri], coords_z[ri], ri as i32);
        assert(st == terrain::ASYNC_ENQUEUE_OK);
        ri--;
    }

    // Step across simulated 20 Hz ticks (max 2 chunks per tick).
    while terrain::async_gen_pending_count(q) > 0 {
        let stepped = terrain::async_gen_step_budgeted(q, 2, 60000000000);
        assert(stepped >= 1 && stepped <= 2);
    }

    // 3. Poll in deterministic priority order and assert 0-diff equality block-for-block.
    var async_c = chunk::Chunk {};
    var meta = terrain::AsyncGenMeta {};
    for i in 4 {
        assert(terrain::async_gen_poll(q, async_c, meta));
        assert(meta.seed == seed);
        assert(meta.cx == coords_x[i] && meta.cz == coords_z[i]);
        assert(terrain::chunks_exact_equal(sync_chunks[i], async_c));
        assert(terrain::chunk_content_hash(async_c) == sync_hashes[i]);
    }
    assert(!terrain::async_gen_poll(q, async_c, meta));

    // Clean up pooled sections.
    chunk::release_sections(async_c);
    for i in 4 {
        chunk::release_sections(sync_chunks[i]);
    }
    terrain::async_gen_reset(q);
}

fn test_zero_diff_determinism_multi_seed() {
    verify_seed_zero_diff(424242);
    verify_seed_zero_diff(987654321);
    verify_seed_zero_diff(-1234567890123);
}

fn test_section_pool_zero_leak() {
    let before_blocks = chunk::pool_active_block_sections();
    let before_lights = chunk::pool_active_light_sections();

    var q = terrain::AsyncChunkGenQueue {};
    terrain::async_gen_init(q, 8, 8);
    assert(terrain::async_gen_enqueue(q, 424242, 4, 4, 0) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_enqueue(q, 424242, 5, 4, 1) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_step_budgeted(q, 2, 60000000000) == 2);

    // Poll one chunk and release it; leave the second undrained and let async_gen_reset release it.
    var c = chunk::Chunk {};
    var m = terrain::AsyncGenMeta {};
    assert(terrain::async_gen_poll(q, c, m));
    chunk::release_sections(c);
    terrain::async_gen_reset(q);

    assert(chunk::pool_active_block_sections() == before_blocks);
    assert(chunk::pool_active_light_sections() == before_lights);
}
