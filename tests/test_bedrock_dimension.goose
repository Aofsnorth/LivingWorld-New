// W13-BS08: Bedrock 26.66 (Protocol 2225) ChangeDimension (0x3D) & Nether/End Portal Transition Tests.
namespace test_bedrock_dimension;

import std;
import binary;
import lw from "../src";
import lw.core.config;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.permission;
import lw.world.world;
import lw.world.dimension;
import lw.entity.player;
import lw.protocol.bedrock_packets;
import lw.protocol.bedrock;

fn unwrap_game_packet(batch: const u8[:], expected_pk: i32, out_body: u8[>..]&) {
    out_body.clear();
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(batch, inner));
    let pk_id, boff, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok && pk_id == expected_pk);
    for i in blen {
        out_body.push(inner[boff + i]);
    }
}

fn make_test_peer(
    s:    bedrock_proto::Server&,
    pmgr: player::Manager&,
    name: const u8[:],
    gm:   i32,
    x:    f64,
    y:    f64,
    z:    f64,
) -> i64, i64 {
    let pidx = player::spawn_player(pmgr, name, version::Edition.Bedrock, x, y, z, gm);
    pmgr.players[pidx].alive = true;
    pmgr.players[pidx].online = true;

    let peer_idx = bedrock_proto::ensure_peer(s, "127.0.0.1", 23301 + (pidx as i32));
    assert(peer_idx >= 0);
    s.peers[peer_idx].connected = true;
    s.peers[peer_idx].logged_in = true;
    s.peers[peer_idx].spawned = true;
    s.peers[peer_idx].player_idx = pidx;
    s.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;
    s.peers[peer_idx].view_dist = 2;
    s.peers[peer_idx].current_dim = world::DIM_OVERWORLD;
    return peer_idx, pidx;
}

fn test_dimension_id_mapping_and_validation() {
    let b_ow, ok_ow = bedrock_proto::world_dim_to_bedrock_dim(world::DIM_OVERWORLD);
    assert(ok_ow && b_ow == bedrock_packets::BEDROCK_DIM_OVERWORLD && b_ow == 0);

    let b_ne, ok_ne = bedrock_proto::world_dim_to_bedrock_dim(world::DIM_NETHER);
    assert(ok_ne && b_ne == bedrock_packets::BEDROCK_DIM_NETHER && b_ne == 1);

    let b_en, ok_en = bedrock_proto::world_dim_to_bedrock_dim(world::DIM_END);
    assert(ok_en && b_en == bedrock_packets::BEDROCK_DIM_END && b_en == 2);

    let _, bad_w1 = bedrock_proto::world_dim_to_bedrock_dim(-2);
    let _, bad_w2 = bedrock_proto::world_dim_to_bedrock_dim(2);
    let _, bad_w3 = bedrock_proto::world_dim_to_bedrock_dim(99);
    assert(!bad_w1 && !bad_w2 && !bad_w3);

    let w_ow, ok_bw0 = bedrock_proto::bedrock_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_OVERWORLD);
    assert(ok_bw0 && w_ow == world::DIM_OVERWORLD);

    let w_ne, ok_bw1 = bedrock_proto::bedrock_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_NETHER);
    assert(ok_bw1 && w_ne == world::DIM_NETHER);

    let w_en, ok_bw2 = bedrock_proto::bedrock_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_END);
    assert(ok_bw2 && w_en == world::DIM_END);

    let _, bad_b1 = bedrock_proto::bedrock_dim_to_world_dim(-1);
    let _, bad_b2 = bedrock_proto::bedrock_dim_to_world_dim(3);
    let _, bad_b3 = bedrock_proto::bedrock_dim_to_world_dim(42);
    assert(!bad_b1 && !bad_b2 && !bad_b3);

    assert(bedrock_proto::is_valid_world_dim(world::DIM_OVERWORLD));
    assert(bedrock_proto::is_valid_world_dim(world::DIM_NETHER));
    assert(bedrock_proto::is_valid_world_dim(world::DIM_END));
    assert(!bedrock_proto::is_valid_world_dim(-999));

    assert(bedrock_proto::is_valid_bedrock_dim(bedrock_packets::BEDROCK_DIM_OVERWORLD));
    assert(bedrock_proto::is_valid_bedrock_dim(bedrock_packets::BEDROCK_DIM_NETHER));
    assert(bedrock_proto::is_valid_bedrock_dim(bedrock_packets::BEDROCK_DIM_END));
    assert(!bedrock_proto::is_valid_bedrock_dim(3));
}

fn test_change_dimension_wire_codec_and_malformed_safety() {
    // 1. Overworld -> Nether alive transition (19 bytes: ZigZag32 + Vec3f + bool + opt u32le)
    var batch: u8[>..] = [];
    bedrock_proto::encode_change_dimension(
        batch,
        bedrock_packets::BEDROCK_DIM_NETHER,
        12.5,
        70.0,
        -34.25,
        false,
        true,
        42,
    );
    var body: u8[>..] = [];
    unwrap_game_packet(batch, bedrock_packets::PK_CHANGE_DIMENSION, body);
    assert(body.len == 19);
    assert(body[0] == 0x02); // ZigZag32(1) == 2
    assert(body[13] == 0x00); // respawn = false
    assert(body[14] == 0x01); // has_loading_screen_id = true
    let dec, ok_dec = bedrock_proto::decode_change_dimension(body);
    assert(ok_dec);
    assert(dec.dimension_id == bedrock_packets::BEDROCK_DIM_NETHER);
    assert(dec.x == 12.5 && dec.y == 70.0 && dec.z == -34.25);
    assert(!dec.respawn && dec.has_loading_screen_id && dec.loading_screen_id == 42);

    // 2. End transition with respawn=true omits loadingScreenId (15 bytes)
    batch.clear();
    bedrock_proto::encode_change_dimension(
        batch,
        bedrock_packets::BEDROCK_DIM_END,
        100.5,
        49.0,
        0.5,
        true,
        false,
        0,
    );
    unwrap_game_packet(batch, bedrock_packets::PK_CHANGE_DIMENSION, body);
    assert(body.len == 15);
    assert(body[0] == 0x04); // ZigZag32(2) == 4
    assert(body[13] == 0x01); // respawn = true
    assert(body[14] == 0x00); // has_loading_screen_id = false
    let dec_end, ok_end = bedrock_proto::decode_change_dimension(body);
    assert(ok_end && dec_end.dimension_id == bedrock_packets::BEDROCK_DIM_END);
    assert(dec_end.x == 100.5 && dec_end.y == 49.0 && dec_end.z == 0.5);
    assert(dec_end.respawn && !dec_end.has_loading_screen_id);

    // 3. Malformed / truncated / trailing-byte payloads must fail cleanly without panicking
    var empty_buf: u8[>..] = [];
    let _, ok_empty = bedrock_proto::decode_change_dimension(empty_buf);
    assert(!ok_empty);

    let _, ok_trunc = bedrock_proto::decode_change_dimension(body[0..10]);
    assert(!ok_trunc);

    // Claim has_loading_screen_id=1 without the 4-byte u32le tail
    var bad_lsid: u8[>..] = [];
    for b in body { bad_lsid.push(b); }
    bad_lsid[14] = 1;
    let _, ok_bad_ls = bedrock_proto::decode_change_dimension(bad_lsid);
    assert(!ok_bad_ls);

    // Extra trailing garbage byte must be rejected
    var trailing: u8[>..] = [];
    for b in body { trailing.push(b); }
    trailing.push(0xFF);
    let _, ok_trail = bedrock_proto::decode_change_dimension(trailing);
    assert(!ok_trail);
}

fn test_loading_screen_and_ack_protocol_safety() {
    var st = bedrock_proto::ChangeDimensionState {};
    var pkt: u8[>..] = [];

    // Invalid Bedrock dimension IDs must fail cleanly
    assert(!bedrock_proto::begin_bedrock_change_dimension(st, -1, 0.0, 64.0, 0.0, false, pkt));
    assert(!bedrock_proto::begin_bedrock_change_dimension(st, 3, 0.0, 64.0, 0.0, false, pkt));
    assert(!st.in_progress && pkt.len == 0);

    // Unsolicited ack when no transition is in progress must fail
    var ps_out:  u8[>..] = [];
    var ack_out: u8[>..] = [];
    assert(!bedrock_proto::handle_bedrock_change_dimension_ack(st, 100, ps_out, ack_out));

    // Begin valid Overworld -> Nether transition
    assert(bedrock_proto::begin_bedrock_change_dimension(st, bedrock_packets::BEDROCK_DIM_NETHER, 16.5, 64.0, -8.5, false, pkt));
    assert(st.in_progress && st.has_expected_lsid && st.expected_lsid == 1);

    // ServerboundLoadingScreen: reject UNKNOWN type (0), truncated body, and wrong loadingScreenId
    var ls_batch: u8[>..] = [];
    var ls_body:  u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_UNKNOWN, true, 1);
    unwrap_game_packet(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body);
    assert(!bedrock_proto::handle_bedrock_loading_screen(st, ls_body));

    ls_batch.clear();
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_START, true, 777);
    unwrap_game_packet(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body);
    assert(!bedrock_proto::handle_bedrock_loading_screen(st, ls_body));

    var bad_short: u8[>..] = [0x02, 0x01, 0x00]; // missing 3 bytes of u32le
    assert(!bedrock_proto::handle_bedrock_loading_screen(st, bad_short));

    // Accept valid StartLoadingScreen (1) and EndLoadingScreen (2)
    ls_batch.clear();
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_START, true, 1);
    unwrap_game_packet(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body);
    assert(bedrock_proto::handle_bedrock_loading_screen(st, ls_body));
    assert(st.loading_started && !st.loading_ended);

    ls_batch.clear();
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_END, true, 1);
    unwrap_game_packet(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body);
    assert(bedrock_proto::handle_bedrock_loading_screen(st, ls_body));
    assert(st.loading_ended);

    // PlayerAction(ChangeDimensionAck = 14) completes transition once and rejects duplicate ack
    assert(bedrock_proto::handle_bedrock_change_dimension_ack(st, 100, ps_out, ack_out));
    assert(!st.in_progress && st.ack_received);
    var ps_body: u8[>..] = [];
    unwrap_game_packet(ps_out, bedrock_packets::PK_PLAY_STATUS, ps_body);
    let ps_code, ok_ps = binary::read_i32be(ps_body, 0);
    assert(ok_ps && ps_code == bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);

    var ack_body: u8[>..] = [];
    unwrap_game_packet(ack_out, bedrock_packets::PK_PLAYER_ACTION, ack_body);
    let act, _, _, _, ok_pa = bedrock_packets::decode_player_action(ack_body);
    assert(ok_pa && act == bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK);

    // Duplicate ack after completion must be rejected cleanly
    assert(!bedrock_proto::handle_bedrock_change_dimension_ack(st, 100, ps_out, ack_out));
}

fn test_nether_and_end_portal_scaling_and_arrival() {
    // 1:8 Overworld -> Nether scaling + Y clamping
    let nx, ny, nz, ok_on = bedrock_proto::compute_portal_destination(world::DIM_OVERWORLD, world::DIM_NETHER, 800.0, 20.0, -400.0);
    assert(ok_on && nx == 100.0 && ny == 34.0 && nz == -50.0);

    // 8:1 Nether -> Overworld scaling + Y clamping
    let ox, oy, oz, ok_no = bedrock_proto::compute_portal_destination(world::DIM_NETHER, world::DIM_OVERWORLD, 100.0, 40.0, -50.0);
    assert(ok_no && ox == 800.0 && oy == 64.0 && oz == -400.0);

    // World-border clamping for extreme Nether coordinates
    let bx, _, bz, ok_cl = bedrock_proto::compute_portal_destination(world::DIM_NETHER, world::DIM_OVERWORLD, 5000000.0, 70.0, -5000000.0);
    assert(ok_cl && bx == bedrock_proto::WORLD_BORDER_PORTAL_CLAMP && bz == -bedrock_proto::WORLD_BORDER_PORTAL_CLAMP);

    // Overworld -> End arrival platform coordinates
    let ex, ey, ez, ok_oe = bedrock_proto::compute_portal_destination(world::DIM_OVERWORLD, world::DIM_END, 500.0, 64.0, -250.0);
    assert(ok_oe && ex == 100.5 && ey == 49.0 && ez == 0.5);

    // Same-dimension or invalid-dimension destination requests must fail
    let _, _, _, ok_same = bedrock_proto::compute_portal_destination(world::DIM_OVERWORLD, world::DIM_OVERWORLD, 0.0, 64.0, 0.0);
    let _, _, _, ok_bad = bedrock_proto::compute_portal_destination(world::DIM_OVERWORLD, 99, 0.0, 64.0, 0.0);
    assert(!ok_same && !ok_bad);

    // Arrival Nether portal construction + search in Nether dimension
    var w = world::World {};
    world::init(w, config::WorldConfig {}, 1337);
    bedrock_proto::ensure_arrival_nether_portal(w, world::DIM_NETHER, 16, 64, 16);
    assert(world::get_block_dim(w, world::DIM_NETHER, 16, 63, 16) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_NETHER, 15, 64, 16) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_NETHER, 18, 64, 16) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_NETHER, 16, 67, 16) == blocks::OBSIDIAN);

    let fx, fy, fz, found = bedrock_proto::find_existing_nether_portal(w, world::DIM_NETHER, 18, 18, bedrock_proto::NETHER_PORTAL_SEARCH_RADIUS_NETHER);
    assert(found && (fx == 16 || fx == 17) && fy >= 64 && fy <= 66 && fz == 16);

    // End 5x5 obsidian spawn platform construction
    bedrock_proto::ensure_end_spawn_platform(w);
    assert(world::get_block_dim(w, world::DIM_END, 98, 48, -2) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_END, 100, 48, 0) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_END, 102, 48, 2) == blocks::OBSIDIAN);
    assert(world::get_block_dim(w, world::DIM_END, 100, 49, 0) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_END, 100, 51, 0) == blocks::AIR);
}

fn test_peer_portal_tick_and_dimension_handlers() {
    var s = bedrock_proto::Server {};
    var w = world::World {};
    world::init(w, config::WorldConfig {}, 2026);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};

    // Place a Nether portal block in Overworld at (80, 70, -40)
    let np_state = blocks::id_by_name("minecraft:nether_portal");
    assert(np_state != blocks::AIR);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 80, 70, -40, np_state);

    // 1. Survival player must wait 80 ticks before transitioning Overworld -> Nether
    let p_surv, pidx_surv = make_test_peer(s, pmgr, "PortalSurv", 0, 80.5, 70.0, -39.5);
    for _ in 79 {
        assert(!bedrock_proto::tick_bedrock_portal_transition(s, p_surv, w, pmgr));
    }
    assert(s.peers[p_surv].portal_ticks == 79 && s.peers[p_surv].current_dim == world::DIM_OVERWORLD);
    assert(bedrock_proto::tick_bedrock_portal_transition(s, p_surv, w, pmgr));
    assert(s.peers[p_surv].current_dim == world::DIM_NETHER);
    assert(s.peers[p_surv].dim_change.in_progress);
    assert(s.peers[p_surv].portal_cooldown == bedrock_proto::NETHER_PORTAL_COOLDOWN_TICKS);
    assert(pmgr.players[pidx_surv].x == 10.5 && pmgr.players[pidx_surv].z == -4.5);

    // Loading screen Start + End + ChangeDimensionAck via peer handlers
    var ls_batch: u8[>..] = [];
    var ls_body:  u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_START, true, s.peers[p_surv].dim_change.expected_lsid);
    unwrap_game_packet(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body);
    assert(bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_surv, ls_body));
    assert(bedrock_proto::handle_bedrock_dimension_change_ack(s, p_surv, pidx_surv, w, pmgr, perms));
    assert(!s.peers[p_surv].dim_change.in_progress && s.peers[p_surv].dim_change.ack_received);

    // Cooldown prevents immediate bounce-back even while standing in arrival Nether portal
    assert(!bedrock_proto::tick_bedrock_portal_transition(s, p_surv, w, pmgr));
    assert(s.peers[p_surv].current_dim == world::DIM_NETHER);

    // 2. Creative player transitions through Nether portal immediately (0-tick delay)
    let p_cre, pidx_cre = make_test_peer(s, pmgr, "PortalCre", 1, 80.5, 70.0, -39.5);
    assert(bedrock_proto::tick_bedrock_portal_transition(s, p_cre, w, pmgr));
    assert(s.peers[p_cre].current_dim == world::DIM_NETHER);
    assert(bedrock_proto::handle_bedrock_dimension_change_ack(s, p_cre, pidx_cre, w, pmgr, perms));

    // 3. End portal transitions immediately Overworld -> End (100.5, 49.0, 0.5) and End -> Overworld
    let ep_state = blocks::id_by_name("minecraft:end_portal");
    assert(ep_state != blocks::AIR);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 12, 70, 12, ep_state);
    let p_end, pidx_end = make_test_peer(s, pmgr, "PortalEnd", 0, 12.5, 70.0, 12.5);
    assert(bedrock_proto::tick_bedrock_portal_transition(s, p_end, w, pmgr));
    assert(s.peers[p_end].current_dim == world::DIM_END);
    assert(pmgr.players[pidx_end].x == 100.5 && pmgr.players[pidx_end].y == 49.0 && pmgr.players[pidx_end].z == 0.5);
    assert(bedrock_proto::handle_bedrock_dimension_change_ack(s, p_end, pidx_end, w, pmgr, perms));

    // Return End -> Overworld via trigger_bedrock_end_portal
    assert(bedrock_proto::trigger_bedrock_end_portal(s, p_end, w, pmgr));
    assert(s.peers[p_end].current_dim == world::DIM_OVERWORLD);

    // 4. Invalid target world dimension rejected cleanly
    assert(!bedrock_proto::initiate_bedrock_dimension_change(s, p_end, w, pmgr, 77, 0.0, 64.0, 0.0, false));

    // 5. Initial-join loading screen (START/END) accepted before local player init;
    //    empty/UNKNOWN rejected; unsolicited loading screen rejected once initialized.
    let p_init, _ = make_test_peer(s, pmgr, "InitScreen", 0, 0.5, 70.0, 0.5);
    bedrock_proto::reset_local_player_init_token(p_init);
    assert(!s.peers[p_init].dim_change.in_progress);
    var init_batch: u8[>..] = [];
    var init_body:  u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(init_batch, bedrock_packets::LOADING_SCREEN_TYPE_START, true, 1);
    unwrap_game_packet(init_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, init_body);
    assert(bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_init, init_body));
    init_batch.clear();
    init_body.clear();
    bedrock_proto::encode_serverbound_loading_screen(init_batch, bedrock_packets::LOADING_SCREEN_TYPE_END, true, 1);
    unwrap_game_packet(init_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, init_body);
    assert(bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_init, init_body));
    var empty_body: u8[>..] = [];
    var unk_body:   u8[>..] = [0, 0];
    assert(!bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_init, empty_body));
    assert(!bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_init, unk_body));
    assert(bedrock_proto::claim_local_player_init_once(s, p_init));
    assert(!bedrock_proto::handle_bedrock_serverbound_loading_screen(s, p_init, init_body));
}

fn run_all() {
    test_dimension_id_mapping_and_validation();
    test_change_dimension_wire_codec_and_malformed_safety();
    test_loading_screen_and_ack_protocol_safety();
    test_nether_and_end_portal_scaling_and_arrival();
    test_peer_portal_tick_and_dimension_handlers();
    print("[PASS] test_bedrock_dimension (5 suites)\n");
}
