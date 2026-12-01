// WS4: Java 26.3 Chunk Ticket Levels & Anvil/LWR2 Persistence Tests (DataVersion 5023)
namespace test_area12_ws4_java_save;

import std;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.persistence;
import lw.world.convert;

fn test_ticket_levels_and_propagation() {
    var tm = persistence::TicketManager {};
    // Forced ticket at (0, 0) level 31 -> EntityTicking at 0, BlockTicking at dist 1, Border at dist 2, Inaccessible at dist 3
    persistence::ticket_add(tm, persistence::TicketKind.Forced, 0, 0, persistence::TICKET_LEVEL_ENTITY_TICKING, 100);
    assert(persistence::chunk_ticket_level(tm, 0, 0) == 31);
    assert(persistence::chunk_load_status(tm, 0, 0) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::chunk_ticket_level(tm, 1, 0) == 32);
    assert(persistence::chunk_load_status(tm, 1, 1) == persistence::ChunkLoadStatus.BlockTicking);
    assert(persistence::chunk_ticket_level(tm, 2, -2) == 33);
    assert(persistence::chunk_load_status(tm, 2, -2) == persistence::ChunkLoadStatus.Border);
    assert(persistence::chunk_ticket_level(tm, 3, 0) == 34);
    assert(persistence::chunk_load_status(tm, 3, 0) == persistence::ChunkLoadStatus.Inaccessible);

    // Portal ticket expires after 300 ticks
    persistence::ticket_add(tm, persistence::TicketKind.Portal, 10, 10, 30, 100);
    assert(persistence::chunk_load_status(tm, 10, 10) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::ticket_purge_expired(tm, 399) == 0);
    assert(persistence::ticket_purge_expired(tm, 400) == 1);
    assert(persistence::chunk_load_status(tm, 10, 10) == persistence::ChunkLoadStatus.Inaccessible);

    // Player ticket level formula (sim_distance=10 -> level 23)
    assert(persistence::player_ticket_level(10) == 23);
    assert(persistence::ticket_remove(tm, persistence::TicketKind.Forced, 0, 0));
    assert(persistence::chunk_load_status(tm, 0, 0) == persistence::ChunkLoadStatus.Inaccessible);
}

fn test_anvil_5023_and_lwr2_v6_roundtrip() {
    var c = chunk::Chunk { cx: -3, cz: 7 };
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, chunk::BIOME_PLAINS);
    chunk::set_block(c, 5, 65, 9, blocks::OBSIDIAN);
    chunk::set_block(c, 6, 65, 9, blocks::TORCH);

    // LWR2 v6 paletted round-trip
    var lwr: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, lwr);
    var c_lwr = chunk::Chunk {};
    var err: u8[>..] = [];
    assert(persistence::decode_chunk_lwr2_checked(lwr, -3, 7, c_lwr, err));
    assert(chunk::get_block(c_lwr, 5, 65, 9) == blocks::OBSIDIAN);
    assert(chunk::get_block(c_lwr, 6, 65, 9) == blocks::TORCH);

    // Anvil .mca DataVersion 5023 round-trip
    var mca: u8[>..] = [];
    worldconvert::encode_anvil_region_single(c, 1733000000, mca);
    let dv, ok_dv = worldconvert::read_anvil_data_version(mca, -3, 7);
    assert(ok_dv && dv == 5023);

    var c_anvil = chunk::Chunk {};
    err.clear();
    assert(worldconvert::decode_anvil_chunk_checked(mca, -3, 7, c_anvil, err));
    assert(chunk::get_block(c_anvil, 5, 65, 9) == blocks::OBSIDIAN);

    // Future DataVersion 5024 must be rejected fail-closed
    var mca_future: u8[>..] = [];
    worldconvert::encode_anvil_region_with_version(c, 1733000000, 5024, mca_future);
    var c_bad = chunk::Chunk {};
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(mca_future, -3, 7, c_bad, err));
    assert(err.len > 0);
}

fn run_all() {
    test_ticket_levels_and_propagation();
    test_anvil_5023_and_lwr2_v6_roundtrip();
    print("[PASS] test_area12_ws4_java_save (2 suites)\n");
}
