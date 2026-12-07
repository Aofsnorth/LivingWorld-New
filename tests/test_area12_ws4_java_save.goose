// WS4: Java 26.3 Chunk Ticket Levels & Anvil/LWR2 Persistence Tests (DataVersion 5023)
import std;
import os;
import binary;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.persistence;
import lw.world.convert;

fn make_sentinel_chunk(c: chunk::Chunk&) {
    c.cx = 42;
    c.cz = -19;
    c.generated = true;
    c.dirty = true;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, 9);
    chunk::set_block(c, 3, 64, 5, blocks::OBSIDIAN);
    chunk::set_block(c, 7, 65, 11, blocks::TORCH);
}

fn assert_sentinel_intact(c: chunk::Chunk&) {
    assert(c.cx == 42 && c.cz == -19);
    assert(c.generated && c.dirty);
    assert(chunk::get_block(c, 3, 64, 5) == blocks::OBSIDIAN);
    assert(chunk::get_block(c, 7, 65, 11) == blocks::TORCH);
    assert(chunk::get_biome_sec_cell(c, 4, 0) == 9);
}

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

fn test_ticket_edge_cases_and_multidim() {
    var tm = persistence::TicketManager {};

    // Default TTL constants and level_to_status / player_ticket_level boundary clamps
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Portal) == persistence::PORTAL_TICKET_TTL_TICKS);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Unknown) == persistence::UNKNOWN_TICKET_TTL_TICKS);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Forced) == 0);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Player) == 0);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Start) == 0);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Dragon) == 0);
    assert(persistence::ticket_default_ttl(persistence::TicketKind.Light) == 0);

    assert(persistence::player_ticket_level(-5) == 31);
    assert(persistence::player_ticket_level(0) == 31);
    assert(persistence::player_ticket_level(2) == 31);
    assert(persistence::player_ticket_level(32) == 1);
    assert(persistence::player_ticket_level(64) == 1);

    assert(persistence::level_to_status(0) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::level_to_status(31) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::level_to_status(32) == persistence::ChunkLoadStatus.BlockTicking);
    assert(persistence::level_to_status(33) == persistence::ChunkLoadStatus.Border);
    assert(persistence::level_to_status(34) == persistence::ChunkLoadStatus.Inaccessible);
    assert(persistence::level_to_status(100) == persistence::ChunkLoadStatus.Inaccessible);
    assert(persistence::chebyshev_dist(-10, 20, -13, 15) == 5);

    // Multi-dimension isolation at identical chunk coords (0, 0)
    persistence::ticket_add_dim(tm, 0, persistence::TicketKind.Forced, 0, 0, 31, 100);
    persistence::ticket_add_dim(tm, -1, persistence::TicketKind.Portal, 0, 0, 30, 100);
    persistence::ticket_add_dim(tm, 1, persistence::TicketKind.Portal, 0, 0, 32, 100);

    assert(persistence::chunk_ticket_level_dim(tm, 0, 0, 0) == 31);
    assert(persistence::chunk_ticket_level_dim(tm, -1, 0, 0) == 30);
    assert(persistence::chunk_ticket_level_dim(tm, 1, 0, 0) == 32);
    assert(persistence::chunk_ticket_level_dim(tm, 2, 0, 0) == persistence::TICKET_LEVEL_UNLOADED);

    // Removing in dim 0 must not affect dim -1 or dim 1
    assert(persistence::ticket_remove_dim(tm, 0, persistence::TicketKind.Forced, 0, 0));
    assert(!persistence::ticket_remove_dim(tm, 0, persistence::TicketKind.Forced, 0, 0));
    assert(persistence::chunk_load_status_dim(tm, 0, 0, 0) == persistence::ChunkLoadStatus.Inaccessible);
    assert(persistence::chunk_ticket_level_dim(tm, -1, 0, 0) == 30);
    assert(persistence::chunk_ticket_level_dim(tm, 1, 0, 0) == 32);

    // Per-dimension expiration purge only purges target dimension (Portal TTL = 300)
    assert(persistence::ticket_purge_expired_dim(tm, -1, 399) == 0);
    assert(persistence::ticket_purge_expired_dim(tm, -1, 400) == 1);
    assert(persistence::chunk_load_status_dim(tm, -1, 0, 0) == persistence::ChunkLoadStatus.Inaccessible);
    // Dim 1 Portal ticket is still present until dim 1 or global purge runs
    assert(persistence::chunk_ticket_level_dim(tm, 1, 0, 0) == 32);
    assert(persistence::ticket_purge_expired_dim(tm, 1, 400) == 1);
    assert(persistence::chunk_load_status_dim(tm, 1, 0, 0) == persistence::ChunkLoadStatus.Inaccessible);

    // Unknown ticket TTL boundary (TTL = 1 tick)
    persistence::ticket_add(tm, persistence::TicketKind.Unknown, 4, -4, 31, 500);
    assert(persistence::chunk_load_status(tm, 4, -4) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::ticket_purge_expired(tm, 500) == 0);
    assert(persistence::chunk_load_status(tm, 4, -4) == persistence::ChunkLoadStatus.EntityTicking);
    assert(persistence::ticket_purge_expired(tm, 501) == 1);
    assert(persistence::chunk_load_status(tm, 4, -4) == persistence::ChunkLoadStatus.Inaccessible);

    // Portal ticket refresh extends expiration window from the refreshed created_tick
    persistence::ticket_add(tm, persistence::TicketKind.Portal, -2, 6, 32, 1000);
    assert(persistence::ticket_purge_expired(tm, 1299) == 0);
    persistence::ticket_add(tm, persistence::TicketKind.Portal, -2, 6, 31, 1250);
    assert(persistence::chunk_ticket_level(tm, -2, 6) == 31);
    assert(persistence::ticket_purge_expired(tm, 1300) == 0);
    assert(persistence::ticket_purge_expired(tm, 1549) == 0);
    assert(persistence::ticket_purge_expired(tm, 1550) == 1);
    assert(persistence::chunk_load_status(tm, -2, 6) == persistence::ChunkLoadStatus.Inaccessible);

    // Duplicate ticket level raise (stronger = lower numeric level) vs attempted lower (weaker = higher numeric level)
    persistence::ticket_add(tm, persistence::TicketKind.Forced, 5, 5, 33, 2000);
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 33);
    assert(persistence::chunk_load_status(tm, 5, 5) == persistence::ChunkLoadStatus.Border);

    // Raise strength from 33 -> 31
    persistence::ticket_add(tm, persistence::TicketKind.Forced, 5, 5, 31, 2005);
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 31);
    assert(persistence::chunk_load_status(tm, 5, 5) == persistence::ChunkLoadStatus.EntityTicking);

    // Attempted downgrade 31 -> 33 must keep stronger level 31
    persistence::ticket_add(tm, persistence::TicketKind.Forced, 5, 5, 33, 2010);
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 31);

    // Permanent tickets never expire even at very large ticks
    assert(persistence::ticket_purge_expired(tm, 999999999) == 0);
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 31);

    // Distinct ticket kinds on same chunk combine via minimum level and fall back on removal
    persistence::ticket_add(tm, persistence::TicketKind.Player, 5, 5, 29, 2015);
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 29);
    assert(persistence::ticket_remove(tm, persistence::TicketKind.Player, 5, 5));
    assert(persistence::chunk_ticket_level(tm, 5, 5) == 31);

    // Inactive slot reuse prevents unbounded ticket array growth
    let cap_before = tm.tickets.len;
    assert(persistence::ticket_remove(tm, persistence::TicketKind.Forced, 5, 5));
    persistence::ticket_add(tm, persistence::TicketKind.Light, 9, 9, 32, 2020);
    assert(tm.tickets.len == cap_before);
    assert(persistence::chunk_ticket_level(tm, 9, 9) == 32);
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

fn test_lwr2_v5_and_v6_modes_roundtrip() {
    // Build a chunk exercising all 3 v6 block modes (uniform, paletted, direct >256 states)
    // and both v6 biome modes (uniform + mixed), plus v5 round-trip parity.
    var c = chunk::Chunk { cx: -1, cz: 4 };
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, chunk::BIOME_PLAINS);

    // Section 0: uniform block + uniform biome
    chunk::set_section_uniform_block(c, 0, blocks::OBSIDIAN);
    chunk::set_section_uniform_biome(c, 0, 2);

    // Section 4: paletted block + mixed biome
    chunk::set_block(c, 2, 0, 3, blocks::OBSIDIAN);
    chunk::set_block(c, 4, 1, 5, blocks::TORCH);
    chunk::set_biome_sec_cell(c, 4, 0, 3);
    chunk::set_biome_sec_cell(c, 4, 1, 7);

    // Section 5: direct mode (>256 distinct block states in one section)
    for j in 300 {
        chunk::set_block_idx(c, 5 * 4096 + j, (j + 1) as u16);
    }

    // 1. Legacy v5 round-trip (direct and via version-dispatching decode_chunk_checked)
    var raw_v5: u8[>..] = [];
    persistence::encode_chunk_v5(c, raw_v5);
    assert(raw_v5.len >= 5 && raw_v5[0] == persistence::CHUNK_FORMAT_VER_V5);

    var dec_v5 = chunk::Chunk {};
    var err: u8[>..] = [];
    assert(persistence::decode_chunk_v5_checked(raw_v5, -1, 4, dec_v5, err));
    assert(dec_v5.cx == -1 && dec_v5.cz == 4 && dec_v5.generated && !dec_v5.dirty && dec_v5.light_dirty);
    assert(chunk::get_block_idx(dec_v5, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(dec_v5, 2, 0, 3) == blocks::OBSIDIAN);
    assert(chunk::get_block(dec_v5, 4, 1, 5) == blocks::TORCH);
    assert(chunk::get_block_idx(dec_v5, 5 * 4096 + 299) == 300);
    assert(chunk::get_biome_sec_cell(dec_v5, 0, 0) == 2);
    assert(chunk::get_biome_sec_cell(dec_v5, 4, 0) == 3);
    assert(chunk::get_biome_sec_cell(dec_v5, 4, 1) == 7);

    var dec_v5_auto = chunk::Chunk {};
    err.clear();
    assert(persistence::decode_chunk_checked(raw_v5, -1, 4, dec_v5_auto, err));
    assert(chunk::get_block_idx(dec_v5_auto, 5 * 4096 + 260) == 261);

    // 2. v6 round-trip (uncompressed & zlib-compressed LWR2)
    var raw_v6: u8[>..] = [];
    persistence::encode_chunk_v6(c, raw_v6);
    assert(raw_v6.len >= 5 && raw_v6[0] == persistence::CHUNK_FORMAT_VER_V6);

    var dec_v6 = chunk::Chunk {};
    err.clear();
    assert(persistence::decode_chunk_v6_checked(raw_v6, -1, 4, dec_v6, err));
    assert(dec_v6.cx == -1 && dec_v6.cz == 4 && dec_v6.generated && !dec_v6.dirty);
    assert(chunk::get_block_idx(dec_v6, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(dec_v6, 2, 0, 3) == blocks::OBSIDIAN);
    assert(chunk::get_block(dec_v6, 4, 1, 5) == blocks::TORCH);
    assert(chunk::get_block_idx(dec_v6, 5 * 4096 + 299) == 300);
    assert(chunk::get_biome_sec_cell(dec_v6, 0, 0) == 2);
    assert(chunk::get_biome_sec_cell(dec_v6, 4, 0) == 3);
    assert(chunk::get_biome_sec_cell(dec_v6, 4, 1) == 7);

    var blob_lwr2: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, blob_lwr2);
    var dec_lwr2 = chunk::Chunk {};
    err.clear();
    assert(persistence::decode_chunk_lwr2_checked(blob_lwr2, -1, 4, dec_lwr2, err));
    assert(chunk::get_block_idx(dec_lwr2, 5 * 4096 + 299) == 300);
    assert(chunk::get_biome_sec_cell(dec_lwr2, 4, 1) == 7);
}

fn test_chunk_v5_v6_fault_injection_non_mutating() {
    var sentinel = chunk::Chunk {};
    make_sentinel_chunk(sentinel);
    var err: u8[>..] = [];

    // Prepare valid v5 and v6 payloads for truncation fault injection
    var src = chunk::Chunk { cx: 1, cz: 2 };
    chunk::clear_blocks(src);
    chunk::fill_biomes(src, chunk::BIOME_PLAINS);
    chunk::set_block(src, 1, 0, 1, blocks::OBSIDIAN);

    var raw_v5: u8[>..] = [];
    persistence::encode_chunk_v5(src, raw_v5);
    var raw_v6: u8[>..] = [];
    persistence::encode_chunk_v6(src, raw_v6);

    // 1. Empty, < 5 bytes, and unknown format version
    var empty_buf: u8[>..] = [];
    err.clear();
    assert(!persistence::decode_chunk_checked(empty_buf, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var short_buf: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 0, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(short_buf, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var bad_ver: u8[>..] = [99, 0, 0, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_checked(bad_ver, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 2. Truncated v5 block section and truncated v5 biome section
    err.clear();
    assert(!persistence::decode_chunk_v5_checked(raw_v5[0..100], 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    err.clear();
    assert(!persistence::decode_chunk_v5_checked(raw_v5[0..raw_v5.len - 10], 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 3. Reserved sec_mask and biome_mask bits ((mask >> 24) != 0) on v5 and v6
    var v5_bad_sec: u8[>..] = [persistence::CHUNK_FORMAT_VER_V5, 0, 0, 0, 0x01];
    err.clear();
    assert(!persistence::decode_chunk_v5_checked(v5_bad_sec, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v5_bad_biome: u8[>..] = [persistence::CHUNK_FORMAT_VER_V5, 0, 0, 0, 0, 0, 0, 0, 0x80];
    err.clear();
    assert(!persistence::decode_chunk_v5_checked(v5_bad_biome, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_bad_sec: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 0, 0, 0, 0x01];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_bad_sec, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_bad_biome: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 0, 0, 0, 0, 0, 0, 0, 0x01];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_bad_biome, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 4. Truncated v6 payloads (missing mode, uniform, paletted, direct, biome)
    var v6_no_mode: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 1, 0, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_no_mode, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_trunc_uni: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 1, 0, 0, 0, persistence::CHUNK_SEC_MODE_UNIFORM, 0x01];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_trunc_uni, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_trunc_pal: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 1, 0, 0, 0, persistence::CHUNK_SEC_MODE_PALETTED, 1, 0, 0, 1, 0, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_trunc_pal, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_trunc_dir: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 1, 0, 0, 0, persistence::CHUNK_SEC_MODE_DIRECT, 0, 0, 1, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_trunc_dir, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    err.clear();
    assert(!persistence::decode_chunk_v6_checked(raw_v6[0..raw_v6.len - 5], 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 5. Invalid v6 block section mode and invalid v6 biome mode
    var v6_bad_mode: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 1, 0, 0, 0, 3, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_bad_mode, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var v6_bad_bmode: u8[>..] = [persistence::CHUNK_FORMAT_VER_V6, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0];
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_bad_bmode, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 6. Out-of-bounds v6 palette index (pal_len = 2, valid indices 0..1, inject index 2)
    var v6_oob_pal: u8[>..] = [];
    v6_oob_pal.push(persistence::CHUNK_FORMAT_VER_V6);
    binary::write_u32le(v6_oob_pal, 1);
    v6_oob_pal.push(persistence::CHUNK_SEC_MODE_PALETTED);
    v6_oob_pal.push(1); // pal_len - 1 => pal_len = 2
    binary::write_u16le(v6_oob_pal, 0);
    binary::write_u16le(v6_oob_pal, blocks::OBSIDIAN);
    for j in 4096 {
        if j == 123 {
            v6_oob_pal.push(2);
        } else {
            v6_oob_pal.push(0);
        }
    }
    err.clear();
    assert(!persistence::decode_chunk_v6_checked(v6_oob_pal, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 7. Corrupt zlib frame in decode_chunk_lwr2_checked
    var bad_zlib: u8[>..] = [0x78, 0x9C, 0xFF, 0xFE, 0xFD, 0xFC];
    err.clear();
    assert(!persistence::decode_chunk_lwr2_checked(bad_zlib, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);
}

fn test_region_quarantine_and_lwr2_index_faults() {
    // Euclidean region coordinate mapping on negative boundaries
    assert(persistence::floor_div32(-1) == -1 && persistence::floor_mod32(-1) == 31);
    assert(persistence::floor_div32(-32) == -1 && persistence::floor_mod32(-32) == 0);
    assert(persistence::floor_div32(-33) == -2 && persistence::floor_mod32(-33) == 31);
    assert(persistence::region_slot(-1, -1) == 1023);

    // 1. In-memory parse_lwr2_index fault injection
    var entries: persistence::RegionEntry[>..] = [];
    assert(!persistence::parse_lwr2_index("LWR", entries) && entries.len == 0);
    var bad_magic: u8[>..] = [];
    bad_magic.append("LWR1");
    binary::write_u32le(bad_magic, 0);
    assert(!persistence::parse_lwr2_index(bad_magic, entries) && entries.len == 0);

    // count > REGION_SLOTS (1025)
    var bad_cnt: u8[>..] = [];
    bad_cnt.append("LWR2");
    binary::write_u32le(bad_cnt, 1025);
    assert(!persistence::parse_lwr2_index(bad_cnt, entries) && entries.len == 0);

    // Out-of-range local slot index li == 1024
    var bad_li: u8[>..] = [];
    bad_li.append("LWR2");
    binary::write_u32le(bad_li, 1);
    binary::write_u16le(bad_li, 1024);
    binary::write_u32le(bad_li, 0);
    assert(!persistence::parse_lwr2_index(bad_li, entries) && entries.len == 0);

    // Non-monotonic / duplicate slot indices
    var dup_li: u8[>..] = [];
    dup_li.append("LWR2");
    binary::write_u32le(dup_li, 2);
    binary::write_u16le(dup_li, 5);
    binary::write_u32le(dup_li, 0);
    binary::write_u16le(dup_li, 5);
    binary::write_u32le(dup_li, 0);
    assert(!persistence::parse_lwr2_index(dup_li, entries) && entries.len == 0);

    // Truncated chunk blob length exceeds remaining file bytes
    var trunc_blob: u8[>..] = [];
    trunc_blob.append("LWR2");
    binary::write_u32le(trunc_blob, 1);
    binary::write_u16le(trunc_blob, 0);
    binary::write_u32le(trunc_blob, 64);
    trunc_blob.push(1);
    trunc_blob.push(2);
    assert(!persistence::parse_lwr2_index(trunc_blob, entries) && entries.len == 0);

    // 2. On-disk region quarantine fault injection + stray .tmp sibling coexistence
    let tmp_dir = "_tmp_qa08_java_save";
    let _ = make_dir(tmp_dir);
    var rdir: u8[>..] = [];
    persistence::region_dir_path(tmp_dir, rdir);
    let _ = make_dir(rdir);

    var rpath: u8[>..] = [];
    persistence::region_file_path(tmp_dir, 0, 0, rpath);
    assert(write_file_atomic(rpath, "CORRUPT_LWR2_REGION_HEADER"));
    assert(file_exists(rpath));

    // Corrupt region on load must fail closed, quarantine the bad file, and preserve sentinel chunk
    var sentinel = chunk::Chunk {};
    make_sentinel_chunk(sentinel);
    var err: u8[>..] = [];
    assert(!persistence::load_region_chunk_checked(tmp_dir, 1, 2, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);
    assert(!file_exists(rpath));

    // Stray .tmp sibling file in region dir must not break fresh atomic region save/load
    var stray_tmp: u8[>..] = [];
    format(stray_tmp, rpath, ".tmp");
    assert(write_file_atomic(stray_tmp, "STRAY_TMP_PAYLOAD"));

    var valid_c = chunk::Chunk { cx: 1, cz: 2 };
    chunk::clear_blocks(valid_c);
    chunk::fill_biomes(valid_c, chunk::BIOME_PLAINS);
    chunk::set_block(valid_c, 2, 64, 2, blocks::OBSIDIAN);
    assert(persistence::save_region_chunk(tmp_dir, valid_c));
    assert(file_exists(rpath));

    var loaded = chunk::Chunk {};
    err.clear();
    assert(persistence::load_region_chunk_checked(tmp_dir, 1, 2, loaded, err));
    assert(chunk::get_block(loaded, 2, 64, 2) == blocks::OBSIDIAN);

    // Corrupt region on save must quarantine old bad file and write a clean new region
    assert(write_file_atomic(rpath, "BAD_ON_SAVE"));
    chunk::set_block(valid_c, 3, 64, 3, blocks::TORCH);
    assert(persistence::save_region_chunk(tmp_dir, valid_c));
    var reloaded = chunk::Chunk {};
    err.clear();
    assert(persistence::load_region_chunk_checked(tmp_dir, 1, 2, reloaded, err));
    assert(chunk::get_block(reloaded, 3, 64, 3) == blocks::TORCH);
}

fn test_anvil_fault_injection_and_batch_region_preservation() {
    var src = chunk::Chunk { cx: -3, cz: 7 };
    chunk::clear_blocks(src);
    chunk::fill_biomes(src, chunk::BIOME_PLAINS);
    chunk::set_block(src, 4, 64, 4, blocks::OBSIDIAN);

    var mca: u8[>..] = [];
    worldconvert::encode_anvil_region_single(src, 1733000000, mca);
    assert(mca.len > 8204);

    var sentinel = chunk::Chunk {};
    var err: u8[>..] = [];

    // 1. Truncated Anvil header (< 8192 bytes) must fail closed without mutating sentinel
    make_sentinel_chunk(sentinel);
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked("", -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    var short_hdr: u8[>..] = [];
    for _ in 4096 { short_hdr.push(0); }
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(short_hdr, -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);
    let _, ok_dv_short = worldconvert::read_anvil_data_version(short_hdr, -3, 7);
    assert(!ok_dv_short);

    // 2. Truncated Anvil chunk payload (mid-zlib) must fail closed without mutating sentinel
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(mca[..8198], -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 3. Invalid compression scheme byte (99) must fail closed without mutating sentinel
    var bad_comp: u8[>..] = [];
    bad_comp.append(mca);
    bad_comp[8196] = 99;
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(bad_comp, -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 4. Corrupt zlib stream inside Anvil chunk must fail closed without mutating sentinel
    var bad_zlib: u8[>..] = [];
    bad_zlib.append(mca);
    bad_zlib[8202] = bad_zlib[8202] ^ 0xFF;
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(bad_zlib, -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 5. Future DataVersion 5024 & mismatched chunk slot (0, 0) & empty LWR2 must fail closed without mutating sentinel
    var mca_5024: u8[>..] = [];
    worldconvert::encode_anvil_region_with_version(src, 1733000000, 5024, mca_5024);
    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(mca_5024, -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    err.clear();
    assert(!worldconvert::decode_anvil_chunk_checked(mca, 0, 0, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    err.clear();
    assert(!persistence::decode_chunk_lwr2_checked("", -3, 7, sentinel, err));
    assert(err.len > 0);
    assert_sentinel_intact(sentinel);

    // 6. Multi-chunk save_region_chunks_batch preserves sibling slot when one chunk is updated
    let batch_dir = "_tmp_qa08_batch_region";
    let _ = make_dir(batch_dir);
    var brdir: u8[>..] = [];
    persistence::region_dir_path(batch_dir, brdir);
    let _ = make_dir(brdir);

    var chunks: chunk::Chunk[>..] = [];
    var c0 = chunk::Chunk { cx: 0, cz: 0 };
    chunk::clear_blocks(c0);
    chunk::fill_biomes(c0, chunk::BIOME_PLAINS);
    chunk::set_block(c0, 1, 64, 1, blocks::OBSIDIAN);
    chunks.push(c0);

    var c1 = chunk::Chunk { cx: 1, cz: 0 };
    chunk::clear_blocks(c1);
    chunk::fill_biomes(c1, chunk::BIOME_PLAINS);
    chunk::set_block(c1, 2, 65, 2, blocks::TORCH);
    chunks.push(c1);

    let idxs: i64[2] = [0, 1];
    assert(persistence::save_region_chunks_batch(batch_dir, chunks, idxs) == 2);

    // Overwrite only chunk (0, 0); sibling chunk (1, 0) in the same region must remain intact
    chunk::set_block(c0, 3, 64, 3, blocks::TORCH);
    assert(persistence::save_region_chunk(batch_dir, c0));

    var dec0 = chunk::Chunk {};
    var dec1 = chunk::Chunk {};
    err.clear();
    assert(persistence::load_region_chunk_checked(batch_dir, 0, 0, dec0, err));
    assert(chunk::get_block(dec0, 1, 64, 1) == blocks::OBSIDIAN);
    assert(chunk::get_block(dec0, 3, 64, 3) == blocks::TORCH);
    err.clear();
    assert(persistence::load_region_chunk_checked(batch_dir, 1, 0, dec1, err));
    assert(chunk::get_block(dec1, 2, 65, 2) == blocks::TORCH);
}

fn run_all() {
    test_ticket_levels_and_propagation();
    test_ticket_edge_cases_and_multidim();
    test_anvil_5023_and_lwr2_v6_roundtrip();
    test_lwr2_v5_and_v6_modes_roundtrip();
    test_chunk_v5_v6_fault_injection_non_mutating();
    test_region_quarantine_and_lwr2_index_faults();
    test_anvil_fault_injection_and_batch_region_preservation();
    print("[PASS] test_area12_ws4_java_save (7 suites)\n");
}

fn main() {
    run_all();
}
