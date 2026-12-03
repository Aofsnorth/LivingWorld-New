// Deterministic unit tests & proxy-metric verification for Bedrock session poll & TX coalescing (W13-BL05).
namespace test_bedrock_session_coalesce;

import std;
import lw.core.config;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.world.world;
import lw.entity.player;
import lw.protocol.codec;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;

fn unwrap_single_body(batch: const u8[:], expected_pk: i32, out_body: u8[>..]&) {
    out_body.clear();
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(batch, inner));
    let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok && pk_id == expected_pk && blen > 0 && next_off == inner.len);
    out_body.append(inner[boff..boff + blen]);
}

fn decode_batch_nethernet_and_raknet(wire: const u8[:], out_inner: u8[>..]&) {
    assert(wire.len >= 2 && wire[0] == bedrock_packets::RAK_GAME_BATCH);
    out_inner.clear();
    assert(bedrock_packets::decompress_game_batch(wire, out_inner));
    // Verify NetherNet prefix-stripped wire format decodes identically (Bedrock 26.66 / Protocol 2225 invariant).
    var nn_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_nethernet_batch(wire[1..], true, nn_inner));
    assert(nn_inner == out_inner);
}

fn run_all() {
    test_vitals_coalesce_exact_order();
    test_furnace_coalesce_exact_order();
    test_inventory_coalesce_exact_order();
    test_chunk_pump_coalesce_and_subtick_cooldown();
    test_broadcast_cap_split_exact_order();
    test_chunk_enqueue_dedup_and_compaction();
    print("[PASS] test_bedrock_session_coalesce");
}

fn test_vitals_coalesce_exact_order() {
    bedrock_proto::reset_session_tx_state();
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1",
        port:      22501,
        spawned:   true,
        entity_id: 42,
        active:    true,
    });
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BedrockVitals", version::Edition.Bedrock, 0.0, 64.0, 0.0, 0);
    pmgr.players[pidx].entity_id = 42;
    pmgr.players[pidx].health = 15.5;
    pmgr.players[pidx].max_health = 20.0;
    pmgr.players[pidx].hunger_state.food = 17;
    pmgr.players[pidx].hunger_state.saturation = 4.5;
    pmgr.players[pidx].sneaking = true;

    bedrock_proto::sync_player_vitals(srv, pmgr.players[pidx], 100, true, true);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 2);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 1);
    assert(bedrock_proto::g_sess_batch_framed.len == 0);

    var inner: u8[>..] = [];
    decode_batch_nethernet_and_raknet(bedrock_proto::g_sess_batch_wire, inner);

    // Expected standalone bodies for byte-for-byte equality check.
    var exp_meta_batch: u8[>..] = [];
    var exp_meta_body:  u8[>..] = [];
    bedrock_packets::encode_set_actor_data_player(exp_meta_batch, 42, pmgr.players[pidx].air_supply, pmgr.players[pidx].breathing, true, false, false, false, 100);
    unwrap_single_body(exp_meta_batch, bedrock_packets::PK_SET_ACTOR_DATA, exp_meta_body);

    var exp_attr_batch: u8[>..] = [];
    var exp_attr_body:  u8[>..] = [];
    bedrock_packets::encode_update_vitals_attributes(exp_attr_batch, 42, 15.5, 20.0, 17, 4.5, 100);
    unwrap_single_body(exp_attr_batch, bedrock_packets::PK_UPDATE_ATTRIBUTES, exp_attr_body);

    let pk1, off1, len1, next1, ok1 = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok1 && pk1 == bedrock_packets::PK_SET_ACTOR_DATA);
    assert(inner[off1..off1 + len1] == exp_meta_body);

    let pk2, off2, len2, next2, ok2 = bedrock_packets::unwrap_game_batch_at(inner, next1);
    assert(ok2 && pk2 == bedrock_packets::PK_UPDATE_ATTRIBUTES && next2 == inner.len);
    assert(inner[off2..off2 + len2] == exp_attr_body);
}

fn test_furnace_coalesce_exact_order() {
    bedrock_proto::reset_session_tx_state();
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:           "127.0.0.1",
        port:           22502,
        spawned:        true,
        open_window_id: bedrock_proto::WINDOW_ID_FURNACE,
        open_bx:        10,
        open_by:        64,
        open_bz:        12,
        entity_id:      7,
        active:         true,
    });
    var containers = container::Store {};
    let fidx = container::ensure_furnace(containers, 10, 64, 12);
    containers.furnaces[fidx].cook_ticks = 45;
    containers.furnaces[fidx].burn_ticks = 120;
    containers.furnaces[fidx].burn_max = 200;

    bedrock_proto::sync_open_furnaces(srv, containers);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 4);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 3);

    var inner: u8[>..] = [];
    decode_batch_nethernet_and_raknet(bedrock_proto::g_sess_batch_wire, inner);

    var off:   i64 = 0;
    var count: i32 = 0;
    let exp_pks: i32[4] = [
        bedrock_packets::PK_INVENTORY_CONTENT,
        bedrock_packets::PK_CONTAINER_SET_DATA,
        bedrock_packets::PK_CONTAINER_SET_DATA,
        bedrock_packets::PK_CONTAINER_SET_DATA,
    ];
    while off < inner.len {
        let pk, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        assert(ok && count < 4 && pk == exp_pks[count] && blen > 0);
        if count >= 1 {
            // Verify ContainerSetData property ID order: 0 (cook_ticks), 1 (burn_ticks), 2 (burn_max).
            assert(inner[boff] == bedrock_proto::WINDOW_ID_FURNACE);
            let prop_id, _, ok_p = codec::read_zigzag32(inner, boff + 1);
            assert(ok_p && prop_id == count - 1);
        }
        off = next_off;
        count++;
    }
    assert(count == 4);
}

fn test_inventory_coalesce_exact_order() {
    bedrock_proto::reset_session_tx_state();
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1",
        port:      22503,
        spawned:   true,
        entity_id: 99,
        active:    true,
    });
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BedrockInv", version::Edition.Bedrock, 0.0, 64.0, 0.0, 0);
    pmgr.players[pidx].entity_id = 99;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 16, durability: 0 };

    bedrock_proto::sync_player_inventory(srv, 99, pmgr.players[pidx]);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 3);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 2);

    var inner: u8[>..] = [];
    decode_batch_nethernet_and_raknet(bedrock_proto::g_sess_batch_wire, inner);

    var off:   i64 = 0;
    var count: i32 = 0;
    let exp_win: i32[3] = [
        bedrock_proto::WINDOW_ID_INVENTORY,
        bedrock_proto::WINDOW_ID_ARMOR,
        bedrock_proto::WINDOW_ID_OFFHAND,
    ];
    while off < inner.len {
        let pk, boff, _, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        assert(ok && count < 3 && pk == bedrock_packets::PK_INVENTORY_CONTENT);
        let wid, _, ok_w = codec::read_i32(inner, boff);
        assert(ok_w && wid == exp_win[count]);
        off = next_off;
        count++;
    }
    assert(count == 3);
}

fn test_chunk_pump_coalesce_and_subtick_cooldown() {
    bedrock_proto::reset_session_tx_state();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 123);
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1",
        port:      22504,
        spawned:   true,
        entity_id: 55,
        active:    true,
    });

    // Pre-generate 16 chunks so pump_peer_chunks exercises the steady-state loaded streaming path.
    var exp_cx: i32[16] = [0; 16];
    var exp_cz: i32[16] = [0; 16];
    var idx:    i64     = 0;
    for dz in 4 {
        for dx in 4 {
            let cx = dx as i32;
            let cz = dz as i32;
            let _ = world::ensure_chunk(w, cx, cz);
            bedrock_proto::enqueue_peer_chunk(srv, 0, cx, cz);
            exp_cx[idx] = cx;
            exp_cz[idx] = cz;
            idx++;
        }
    }

    bedrock_proto::pump_peer_chunks(srv, 0, w, 16);
    assert(bedrock_proto::g_sess_stat_pump_calls == 1);
    assert(bedrock_proto::g_sess_stat_pump_coalesced == 0);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 16);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 15);
    assert(bedrock_proto::g_sess_stat_tx_bytes_wire < bedrock_proto::g_sess_stat_tx_bytes_raw);

    // Verify all 16 LevelChunk packets decoded in exact FIFO (cx, cz) order.
    var inner: u8[>..] = [];
    decode_batch_nethernet_and_raknet(bedrock_proto::g_sess_batch_wire, inner);
    var off:   i64 = 0;
    var count: i64 = 0;
    while off < inner.len {
        let pk, boff, _, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        assert(ok && count < 16 && pk == bedrock_packets::PK_LEVEL_CHUNK);
        let cx, n1, ok1 = codec::read_zigzag32(inner, boff);
        let cz, _, ok2 = codec::read_zigzag32(inner, boff + n1);
        assert(ok1 && ok2 && cx == exp_cx[count] && cz == exp_cz[count]);
        off = next_off;
        count++;
    }
    assert(count == 16);

    // Enqueue 4 more chunks and simulate 19 rapid sub-tick 2ms poll calls within the 40ms cooldown window.
    for dx in 4 {
        let cx = (dx + 4) as i32;
        let _ = world::ensure_chunk(w, cx, 0);
        bedrock_proto::enqueue_peer_chunk(srv, 0, cx, 0);
    }
    for _ in 19 {
        bedrock_proto::pump_peer_chunks(srv, 0, w, 16);
    }
    assert(bedrock_proto::g_sess_stat_pump_calls == 20);
    assert(bedrock_proto::g_sess_stat_pump_coalesced == 19);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1);

    // Initial spawn burst (max_send >= 25) must bypass the cooldown and flush immediately.
    bedrock_proto::pump_peer_chunks(srv, 0, w, 25);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 2);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 20);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 18);
}

fn test_broadcast_cap_split_exact_order() {
    bedrock_proto::reset_session_tx_state();
    var srv = bedrock_proto::Server {};
    var pkt: u8[>..] = [];
    bedrock_proto::sess_batch_begin();
    for i in 20 {
        pkt.clear();
        bedrock_packets::encode_update_block(pkt, i as i32, 64, 0, blocks::STONE);
        bedrock_proto::sess_batch_push_broadcast(srv, pkt);
    }
    bedrock_proto::sess_batch_flush_broadcast(srv);

    // 20 packets with BEDROCK_TX_COALESCE_MAX_PKTS=16 -> exactly 2 flushes (16 + 4).
    assert(bedrock_proto::g_sess_stat_tx_flushes == 2);
    assert(bedrock_proto::g_sess_stat_tx_pkts_in == 20);
    assert(bedrock_proto::g_sess_stat_tx_pkts_coalesced == 18);

    // Final flushed wire buffer must contain packets 16..19 in exact order.
    var inner: u8[>..] = [];
    decode_batch_nethernet_and_raknet(bedrock_proto::g_sess_batch_wire, inner);
    var off:   i64 = 0;
    var count: i32 = 0;
    while off < inner.len {
        let pk, boff, _, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        assert(ok && pk == bedrock_packets::PK_UPDATE_BLOCK);
        let bx, _, ok_x = codec::read_zigzag32(inner, boff);
        assert(ok_x && bx == 16 + count);
        off = next_off;
        count++;
    }
    assert(count == 4);
}

fn test_chunk_enqueue_dedup_and_compaction() {
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1",
        port:      27701,
        spawned:   true,
        entity_id: 77,
        active:    true,
    });
    // Duplicate (cx, cz) enqueues must be deduplicated in-place.
    bedrock_proto::enqueue_peer_chunk(srv, 0, 3, -4);
    bedrock_proto::enqueue_peer_chunk(srv, 0, 3, -4);
    bedrock_proto::enqueue_peer_chunk(srv, 0, 4, -4);
    assert(srv.peers[0].chunk_q_cx.len == 2);
    assert(srv.peers[0].chunk_q_cz.len == 2);

    // Advance head past half-capacity and verify compaction reclaims dead prefix.
    srv.peers[0].chunk_q_head = 1;
    bedrock_proto::enqueue_peer_chunk(srv, 0, 5, -4);
    assert(srv.peers[0].chunk_q_head == 0);
    assert(srv.peers[0].chunk_q_cx.len == 2);
    assert(srv.peers[0].chunk_q_cx[0] == 4 && srv.peers[0].chunk_q_cx[1] == 5);
}
