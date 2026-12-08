// Determinism & Non-Blocking Queue Tests for Async SteelMC Chunk Generation (W13-BS06 / W13B-13).
namespace test_async_terrain;

import std;
import os;
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.world;

fn run_all() {
    test_queue_bounds_dedup_and_cancel();
    test_deterministic_priority_order();
    test_zero_diff_determinism_multi_seed();
    test_section_pool_zero_leak();
    test_steel_ctx_worker_handles_zero_diff();
    test_sync_context_release_preserves_async_request();
    test_world_async_wiring_bounded_drain();
    test_world_async_vs_sync_zero_diff_determinism();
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

fn release_world_chunks(w: world::World&) {
    for i in w.chunks.len {
        chunk::release_sections(w.chunks[i]);
    }
    w.chunks.clear();
}

fn chunks_light_exact_equal(a: chunk::Chunk&, b: chunk::Chunk&) -> bool {
    for idx in chunk::CHUNK_VOLUME {
        if chunk::get_sky_light_idx(a, idx) != chunk::get_sky_light_idx(b, idx) {
            return false;
        }
        if chunk::get_block_light_idx(a, idx) != chunk::get_block_light_idx(b, idx) {
            return false;
        }
    }
    return true;
}

fn test_steel_ctx_worker_handles_zero_diff() {
    let before_blocks = chunk::pool_active_block_sections();
    let before_lights = chunk::pool_active_light_sections();

    // Null handle destroy is a safe no-op; handle == 0 falls back cleanly to pure-Goose.
    blocks::steel_ctx_destroy(0);
    var c_fb = chunk::Chunk {};
    var c_ref = chunk::Chunk {};
    assert(!terrain::generate_overworld_with_ctx(c_fb, 0, 424242, 0, 0));
    terrain::generate_overworld_fallback(c_ref, 424242, 0, 0);
    assert(terrain::chunks_exact_equal(c_fb, c_ref));
    chunk::release_sections(c_fb);
    chunk::release_sections(c_ref);

    if blocks::steel_available() {
        // Release any active global SteelMC context before opening worker handles with
        // explicit deterministic=true settings (SteelMC rejects conflicting settings on the same seed).
        terrain::release_steel_if_idle(0);
        let worker_seed: i64 = 777777;
        let h1 = blocks::steel_ctx_create(worker_seed, 1, 64, true);
        let h2 = blocks::steel_ctx_create(worker_seed, 1, 64, true);
        assert(h1 != 0 && h2 != 0 && h1 != h2);

        var a0 = chunk::Chunk {};
        var a1 = chunk::Chunk {};
        var b1 = chunk::Chunk {};
        var b0 = chunk::Chunk {};
        assert(terrain::generate_overworld_with_ctx(a0, h1, worker_seed, 0, 0));
        assert(terrain::generate_overworld_with_ctx(a1, h1, worker_seed, 1, -1));
        assert(terrain::generate_overworld_with_ctx(b1, h2, worker_seed, 1, -1));
        assert(terrain::generate_overworld_with_ctx(b0, h2, worker_seed, 0, 0));

        assert(terrain::chunks_exact_equal(a0, b0));
        assert(terrain::chunks_exact_equal(a1, b1));
        assert(terrain::chunk_content_hash(a0) == terrain::chunk_content_hash(b0));
        assert(terrain::chunk_content_hash(a1) == terrain::chunk_content_hash(b1));

        chunk::release_sections(a0);
        chunk::release_sections(a1);
        chunk::release_sections(b0);
        chunk::release_sections(b1);
        blocks::steel_ctx_destroy(h1);
        blocks::steel_ctx_destroy(h2);
    }

    assert(chunk::pool_active_block_sections() == before_blocks);
    assert(chunk::pool_active_light_sections() == before_lights);
}

fn test_sync_context_release_preserves_async_request() {
    if terrain::worldgen_backend_name() != "steelmc-native" { return; }
    let seed: i64 = 424242;
    var q = terrain::AsyncChunkGenQueue {};
    terrain::async_gen_init(q, 1, 1);
    assert(terrain::ensure_steel_ready(777777));
    assert(terrain::async_gen_enqueue(q, seed, 0, 0, 0) == terrain::ASYNC_ENQUEUE_OK);
    assert(terrain::async_gen_step_nonblocking(q, 1, 3000000) == 0);
    assert(terrain::async_gen_find_inflight(q, seed, 0, 0) >= 0);
    terrain::release_steel_if_idle(0);

    let start_ns = clock_ns();
    while terrain::async_gen_completed_count(q) == 0 && clock_ns() - start_ns < terrain::STEEL_DEFAULT_TIMEOUT_NS {
        if terrain::async_gen_step_nonblocking(q, 1, 3000000) == 0 { sleep_ms(5); }
    }

    var c = chunk::Chunk {};
    var meta = terrain::AsyncGenMeta {};
    let completed = terrain::async_gen_poll(q, c, meta);
    chunk::release_sections(c);
    terrain::async_gen_reset(q);
    assert(completed);
    assert(meta.seed == seed && meta.cx == 0 && meta.cz == 0);
}

fn test_world_async_wiring_bounded_drain() {
    world::shutdown_async_chunk_gen();
    let before_blocks = chunk::pool_active_block_sections();
    let before_lights = chunk::pool_active_light_sections();

    var w = world::World {};
    var cfg = config::WorldConfig {};
    cfg.persistence = false;
    world::init(w, cfg, 424242);
    world::init_async_chunk_gen(4, 2);

    // Non-Overworld dimensions return sync fallback status cleanly.
    assert(world::request_chunk_dim_async(w, world::DIM_NETHER, 0, 0, 0) == world::CHUNK_ASYNC_SYNC_FALLBACK);
    assert(world::request_chunk_dim_async(w, world::DIM_END, 0, 0, 0) == world::CHUNK_ASYNC_SYNC_FALLBACK);

    // Enqueue 3 Overworld chunks with distinct priorities, dedup, and cancel one.
    assert(world::request_chunk_async(w, 0, 0, 10) == terrain::ASYNC_ENQUEUE_OK);
    assert(world::request_chunk_async(w, 1, 0, 5) == terrain::ASYNC_ENQUEUE_OK);
    assert(world::request_chunk_async(w, 2, 0, 8) == terrain::ASYNC_ENQUEUE_OK);
    assert(world::request_chunk_async(w, 1, 0, 2) == terrain::ASYNC_ENQUEUE_DUPLICATE);
    assert(world::is_chunk_pending_async(w, 1, 0));
    assert(world::cancel_chunk_async(w, 2, 0));
    assert(!world::is_chunk_pending_async(w, 2, 0));

    // Bounded tick 1: max_step=1, max_drain=1 installs highest-priority chunk (1, 0).
    let d1 = world::tick_async_chunk_gen(w, 1, 60000000000, 1, 60000000000);
    assert(d1 == 1);
    assert(world::is_chunk_loaded(w, 1, 0));
    assert(!world::is_chunk_loaded(w, 0, 0));
    assert(world::request_chunk_async(w, 1, 0, 0) == world::CHUNK_ASYNC_ALREADY_LOADED);

    // Bounded tick 2: installs remaining chunk (0, 0).
    let d2 = world::tick_async_chunk_gen(w, 1, 60000000000, 1, 60000000000);
    assert(d2 == 1);
    assert(world::is_chunk_loaded(w, 0, 0));
    assert(!world::async_chunk_gen_has_work());

    // Sync ensure_chunk reuses an already-completed async chunk without duplicating work.
    assert(world::request_chunk_async(w, 3, 0, 0) == terrain::ASYNC_ENQUEUE_OK);
    let d_step_only = world::tick_async_chunk_gen(w, 1, 60000000000, 0, 60000000000);
    assert(d_step_only == 0);
    assert(world::async_chunk_gen_stats().completed == 1);
    let prev_drained = world::async_chunk_gen_stats().total_drained;
    let cidx = world::ensure_chunk(w, 3, 0);
    assert(cidx >= 0 && w.chunks[cidx].generated);
    assert(world::async_chunk_gen_stats().completed == 0);
    assert(world::async_chunk_gen_stats().total_drained == prev_drained + 1);

    // Leave one chunk pending and verify graceful shutdown releases all resources cleanly.
    assert(world::request_chunk_async(w, 4, 0, 0) == terrain::ASYNC_ENQUEUE_OK);
    world::shutdown_async_chunk_gen();
    assert(!world::async_chunk_gen_has_work());

    release_world_chunks(w);
    assert(chunk::pool_active_block_sections() == before_blocks);
    assert(chunk::pool_active_light_sections() == before_lights);
}

fn verify_world_wiring_zero_diff(seed: i64) {
    world::shutdown_async_chunk_gen();
    let before_blocks = chunk::pool_active_block_sections();
    let before_lights = chunk::pool_active_light_sections();

    let coords_x: i32[4] = [0, 1, 0, 1];
    let coords_z: i32[4] = [0, 0, 1, 1];

    var cfg = config::WorldConfig {};
    cfg.persistence = false;

    // 1. Synchronous baseline world via world::ensure_chunk.
    var w_sync = world::World {};
    world::init(w_sync, cfg, seed);
    for i in 4 {
        let _ = world::ensure_chunk(w_sync, coords_x[i], coords_z[i]);
    }

    // 2. Async wired world enqueued in reverse order with priorities restoring canonical order.
    var w_async = world::World {};
    world::init(w_async, cfg, seed);
    world::init_async_chunk_gen(16, 16);
    var ri: i64 = 3;
    while ri >= 0 {
        let st = world::request_chunk_async(w_async, coords_x[ri], coords_z[ri], ri as i32);
        assert(st == terrain::ASYNC_ENQUEUE_OK);
        ri--;
    }

    var ticks: i32 = 0;
    while world::async_chunk_gen_has_work() {
        let installed = world::tick_async_chunk_gen(w_async, 1, 60000000000, 1, 60000000000);
        assert(installed == 1);
        ticks++;
    }
    assert(ticks == 4);
    assert(w_sync.chunks.len == 4 && w_async.chunks.len == 4);
    assert(w_sync.scheduled.len == w_async.scheduled.len);

    // 3. Assert 0-diff parity on blocks, biomes, heightmaps, sky/block light, and content hash.
    for i in 4 {
        let si = world::find_chunk(w_sync, coords_x[i], coords_z[i]);
        let ai = world::find_chunk(w_async, coords_x[i], coords_z[i]);
        assert(si >= 0 && ai >= 0);
        assert(terrain::chunks_exact_equal(w_sync.chunks[si], w_async.chunks[ai]));
        assert(terrain::chunk_content_hash(w_sync.chunks[si]) == terrain::chunk_content_hash(w_async.chunks[ai]));
        assert(chunks_light_exact_equal(w_sync.chunks[si], w_async.chunks[ai]));
    }

    world::shutdown_async_chunk_gen();
    release_world_chunks(w_sync);
    release_world_chunks(w_async);
    assert(chunk::pool_active_block_sections() == before_blocks);
    assert(chunk::pool_active_light_sections() == before_lights);
}

fn test_world_async_vs_sync_zero_diff_determinism() {
    verify_world_wiring_zero_diff(424242);
    verify_world_wiring_zero_diff(987654321);
}
