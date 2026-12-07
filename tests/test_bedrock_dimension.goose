// W13-BS08: Bedrock 26.66 (Protocol 2225) ChangeDimension (0x3D) & Nether/End Portal Transition Tests.
namespace test_bedrock_dimension;

import std;
import os;
import binary;
import lw from "../src";
import lw.core.config;
import lw.core.version;
import lw.plugin.types;
import lw.plugin.registry;
import lw.plugin.datapack_loader;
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

    // 8:1 Nether -> Overworld scaling + Y clamping (Overworld [-63..318] preserves Y=40.0)
    let ox, oy, oz, ok_no = bedrock_proto::compute_portal_destination(world::DIM_NETHER, world::DIM_OVERWORLD, 100.0, 40.0, -50.0);
    assert(ok_no && ox == 800.0 && oy == 40.0 && oz == -400.0);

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

fn i32_abs(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
}

fn test_bedrock_28_sector_mapping_and_roundtrip() {
    // 1. Vanilla 3 dimensions stay completely unchanged at offset (0, 0).
    let vd0, vx0, vz0 = bedrock_proto::bedrock_sector_for_dim(world::DIM_OVERWORLD, 0, 5);
    let vd1, vx1, vz1 = bedrock_proto::bedrock_sector_for_dim(world::DIM_NETHER, -1, 3);
    let vd2, vx2, vz2 = bedrock_proto::bedrock_sector_for_dim(world::DIM_END, 1, 7);
    assert(vd0 == 0 && vx0 == 0 && vz0 == 0);
    assert(vd1 == 1 && vx1 == 0 && vz1 == 0);
    assert(vd2 == 2 && vx2 == 0 && vz2 == 0);

    // 2. Register all 28 oldalpha custom dimensions: 12 OW + 9 Nether + 7 End.
    var tbl = bedrock_proto::BedrockSectorTable {};
    bedrock_proto::reset_bedrock_sector_table(tbl);

    var next_dim: i32 = 100;
    for i in 12 {
        let amb = bedrock_proto::default_ambience_for_proxy(world::DIM_OVERWORLD, "oldalpha:fog_ow", true, 6000, 0.1);
        let slot, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_OVERWORLD, amb);
        assert(ok && slot == (i as i32));
        let bd, ox, oz = bedrock_proto::bedrock_sector_for_dim(next_dim, world::DIM_OVERWORLD, slot);
        assert(bd == 0 && oz == 10000 && ox == slot * 4096);
        next_dim += 1;
    }
    for i in 9 {
        let amb = bedrock_proto::default_ambience_for_proxy(world::DIM_NETHER, "oldalpha:fog_nether", true, 18000, 0.08);
        let slot, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_NETHER, amb);
        assert(ok && slot == (i as i32));
        let bd, ox, oz = bedrock_proto::bedrock_sector_for_dim(next_dim, world::DIM_NETHER, slot);
        assert(bd == 1 && oz == 14096 && ox == slot * 4096);
        next_dim += 1;
    }
    for i in 7 {
        let amb = bedrock_proto::default_ambience_for_proxy(world::DIM_END, "oldalpha:fog_end", true, 18000, 0.0);
        let slot, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_END, amb);
        assert(ok && slot == (i as i32));
        let bd, ox, oz = bedrock_proto::bedrock_sector_for_dim(next_dim, world::DIM_END, slot);
        assert(bd == 2 && oz == 18192 && ox == slot * 4096);
        next_dim += 1;
    }
    assert(tbl.entries.len == 28 && tbl.ow_count == 12 && tbl.nether_count == 9 && tbl.end_count == 7);

    // 3. Pairwise Chebyshev distance >= 4096 blocks across all 28 sectors & >= 10000 from vanilla origin.
    for i in tbl.entries.len {
        let a = tbl.entries[i];
        let d_orig = if i32_abs(a.offset_x) > i32_abs(a.offset_z) { i32_abs(a.offset_x) } else { i32_abs(a.offset_z) };
        assert(d_orig >= 10000);
        var j = i + 1;
        while j < tbl.entries.len {
            let b = tbl.entries[j];
            let dx = i32_abs(a.offset_x - b.offset_x);
            let dz = i32_abs(a.offset_z - b.offset_z);
            let cheb = if dx > dz { dx } else { dz };
            assert(cheb >= 4096);
            j += 1;
        }
    }

    // 4. Exact lossless bidirectional coordinate round-trip across all 28 sectors + reverse lookup.
    let xs: f64[4] = [0.0, -512.25, 640.5, 0.125];
    let ys: f64[4] = [64.0, 12.5, 191.0, -60.0];
    let zs: f64[4] = [0.0, 767.75, -640.5, -0.875];
    for i in tbl.entries.len {
        let e = tbl.entries[i];
        assert(bedrock_proto::find_bedrock_sector_by_dim(tbl, e.dim_id) == i);
        for k in 4 {
            let bd, bx, by, bz = bedrock_proto::logical_to_bedrock_sector_pos(e.dim_id, e.proxy_dim, e.slot_idx, xs[k], ys[k], zs[k]);
            assert(bd == e.bedrock_dim && by == ys[k]);
            assert(bedrock_proto::detect_bedrock_sector_at(tbl, bd, bx, bz) == i);
            let rx, ry, rz = bedrock_proto::bedrock_sector_to_logical_pos(e.dim_id, e.proxy_dim, e.slot_idx, bx, by, bz);
            assert(rx == xs[k] && ry == ys[k] && rz == zs[k]);
        }
        // Midpoint void buffer between adjacent sectors must not match any sector.
        assert(bedrock_proto::detect_bedrock_sector_at(tbl, e.bedrock_dim, e.offset_x + 2048.0, e.offset_z) == -1);
    }

    // 5. Reject duplicates, vanilla dims, invalid proxy dims, and verify capacity ceilings (16/12/12).
    let def_amb = bedrock_proto::BedrockDimensionAmbience {};
    let _, dup_ok = bedrock_proto::register_bedrock_sector(tbl, 100, world::DIM_OVERWORLD, def_amb);
    let _, van_ok = bedrock_proto::register_bedrock_sector(tbl, world::DIM_OVERWORLD, world::DIM_OVERWORLD, def_amb);
    let _, bad_p = bedrock_proto::register_bedrock_sector(tbl, 200, 99, def_amb);
    assert(!dup_ok && !van_ok && !bad_p);

    for _ in 4 {
        let _, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_OVERWORLD, def_amb);
        assert(ok);
        next_dim += 1;
    }
    let _, ow_over = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_OVERWORLD, def_amb);
    assert(!ow_over && tbl.ow_count == 16);

    for _ in 3 {
        let _, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_NETHER, def_amb);
        assert(ok);
        next_dim += 1;
    }
    let _, ne_over = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_NETHER, def_amb);
    assert(!ne_over && tbl.nether_count == 12);

    for _ in 5 {
        let _, ok = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_END, def_amb);
        assert(ok);
        next_dim += 1;
    }
    let _, en_over = bedrock_proto::register_bedrock_sector(tbl, next_dim, world::DIM_END, def_amb);
    assert(!en_over && tbl.end_count == 12);

    // 6. Per-player ambience metadata lifecycle & packet sync.
    var s = bedrock_proto::Server {};
    var w = world::World {};
    world::init(w, config::WorldConfig {}, 4242);
    var pmgr = player::Manager {};
    let p_idx, _ = make_test_peer(s, pmgr, "SectorPeer", 0, 0.5, 64.0, 0.5);
    bedrock_proto::reset_peer_dim_ambience(p_idx);
    let _, had_before = bedrock_proto::get_peer_dim_ambience(p_idx);
    assert(!had_before);
    assert(!bedrock_proto::set_peer_dim_ambience(-1, tbl.entries[12]));
    assert(!bedrock_proto::set_peer_dim_ambience(32, tbl.entries[12]));
    assert(bedrock_proto::set_peer_dim_ambience(p_idx, tbl.entries[12]));
    let st_set, has_set = bedrock_proto::get_peer_dim_ambience(p_idx);
    assert(has_set && st_set.dirty && st_set.logical_dim == 112 && st_set.bedrock_dim == 1 && st_set.offset_z == 14096);
    assert(plugin::bytes_eq(st_set.ambience.fog_id, "oldalpha:fog_nether"));
    assert(st_set.ambience.has_fixed_time && st_set.ambience.fixed_time == 18000);
    assert(bedrock_proto::sync_peer_dim_ambience(s, p_idx, w));
    let st_synced, _ = bedrock_proto::get_peer_dim_ambience(p_idx);
    assert(!st_synced.dirty);
    bedrock_proto::reset_peer_dim_ambience(p_idx);
}

fn test_custom_dimension_registry_json_parsing() {
    var reg = plugin::CustomDimensionRegistry {};
    plugin::reset_custom_dimension_registry(reg);

    // 1. Java 26.3 dimension_type with has_fixed_time=true and NO `timelines` (skybox="none") -> #minecraft:in_nether fallback.
    let archive_json = "{\"ambient_light\":0.08,\"attributes\":{\"minecraft:gameplay/bed_rule\":{\"can_sleep\":\"never\"}},\"coordinate_scale\":1.0,\"default_clock\":\"minecraft:overworld\",\"has_ceiling\":true,\"has_fixed_time\":true,\"has_skylight\":false,\"height\":128,\"logical_height\":128,\"min_y\":0,\"skybox\":\"none\"}";
    var dt_arch = plugin::CustomDimensionType {};
    assert(plugin::parse_dimension_type_json("oldalpha:archive", archive_json, dt_arch));
    assert(plugin::bytes_eq(dt_arch.id, "oldalpha:archive"));
    assert(dt_arch.min_y == 0 && dt_arch.height == 128 && dt_arch.logical_height == 128);
    assert(!dt_arch.has_skylight && dt_arch.has_ceiling && dt_arch.has_fixed_time);
    assert(dt_arch.coordinate_scale == 1.0);
    assert(dt_arch.ambient_light > 0.079 && dt_arch.ambient_light < 0.081);
    assert(plugin::bytes_eq(dt_arch.effects, "minecraft:the_nether"));
    assert(plugin::bytes_eq(dt_arch.timelines_default, "#minecraft:in_nether"));
    assert(dt_arch.timelines_fallback_applied);
    assert(plugin::infer_vanilla_proxy_dim(dt_arch) == plugin::PROXY_DIM_NETHER);

    // 2. Overworld skybox without `timelines` -> #minecraft:in_overworld fallback.
    let lvl10_json = "{\"ambient_light\":0.6,\"coordinate_scale\":1.0,\"has_ceiling\":false,\"has_fixed_time\":true,\"has_skylight\":true,\"height\":128,\"logical_height\":128,\"min_y\":0,\"skybox\":\"overworld\"}";
    var dt_l10 = plugin::CustomDimensionType {};
    assert(plugin::parse_dimension_type_json("oldalpha:level_10", lvl10_json, dt_l10));
    assert(plugin::bytes_eq(dt_l10.effects, "minecraft:overworld"));
    assert(plugin::bytes_eq(dt_l10.timelines_default, "#minecraft:in_overworld"));
    assert(dt_l10.timelines_fallback_applied);
    assert(plugin::infer_vanilla_proxy_dim(dt_l10) == plugin::PROXY_DIM_OVERWORLD);

    // 3. End skybox without `timelines` -> #minecraft:in_end fallback.
    let end_json = "{\"ambient_light\":0.0,\"has_ceiling\":false,\"has_fixed_time\":true,\"has_skylight\":false,\"height\":256,\"min_y\":0,\"skybox\":\"end\"}";
    var dt_end = plugin::CustomDimensionType {};
    assert(plugin::parse_dimension_type_json("oldalpha:void_end", end_json, dt_end));
    assert(dt_end.logical_height == 256);
    assert(plugin::bytes_eq(dt_end.effects, "minecraft:the_end"));
    assert(plugin::bytes_eq(dt_end.timelines_default, "#minecraft:in_end"));
    assert(dt_end.timelines_fallback_applied);
    assert(plugin::infer_vanilla_proxy_dim(dt_end) == plugin::PROXY_DIM_END);

    // 4. Explicit `timelines`, `fixed_time`, `ultrawarm`, `natural`, `coordinate_scale`, `effects`.
    let custom_json = "{\"min_y\":-64,\"height\":384,\"logical_height\":384,\"has_skylight\":false,\"has_ceiling\":true,\"ultrawarm\":true,\"natural\":false,\"coordinate_scale\":8.0,\"ambient_light\":0.25,\"fixed_time\":18000,\"effects\":\"minecraft:the_nether\",\"timelines\":\"#custom:abyss\"}";
    var dt_cust = plugin::CustomDimensionType {};
    assert(plugin::parse_dimension_type_json("custom:abyss", custom_json, dt_cust));
    assert(dt_cust.min_y == -64 && dt_cust.height == 384 && dt_cust.logical_height == 384);
    assert(dt_cust.ultrawarm && !dt_cust.natural && dt_cust.coordinate_scale == 8.0);
    assert(dt_cust.has_fixed_time && dt_cust.fixed_time == 18000);
    assert(plugin::bytes_eq(dt_cust.timelines_default, "#custom:abyss"));
    assert(!dt_cust.timelines_fallback_applied);

    // 5. Reject malformed dimension_type payloads cleanly.
    var bad_dt = plugin::CustomDimensionType {};
    assert(!plugin::parse_dimension_type_json("", archive_json, bad_dt));
    assert(!plugin::parse_dimension_type_json("a:b", "{\"height\":128,}", bad_dt));
    assert(!plugin::parse_dimension_type_json("a:b", "{\"height\":128} junk", bad_dt));
    assert(!plugin::parse_dimension_type_json("a:b", "{\"height\":0}", bad_dt));
    assert(!plugin::parse_dimension_type_json("a:b", "{\"height\":128,\"logical_height\":256}", bad_dt));
    assert(!plugin::parse_dimension_type_json("a:b", "{\"coordinate_scale\":-1.0}", bad_dt));

    // 6. Parse & register dimension entries and portal edges.
    let dim_json = "{\"type\":\"oldalpha:archive\",\"generator\":{\"type\":\"minecraft:flat\",\"settings\":{\"biome\":\"oldalpha:archive\",\"layers\":[{\"block\":\"minecraft:bedrock\",\"height\":1}]}}}";
    var dim_entry = plugin::CustomDimensionEntry {};
    assert(plugin::parse_dimension_json("oldalpha:archive", dim_json, dim_entry));
    assert(plugin::bytes_eq(dim_entry.id, "oldalpha:archive"));
    assert(plugin::bytes_eq(dim_entry.dim_type_id, "oldalpha:archive"));
    assert(!plugin::parse_dimension_json("oldalpha:bad", "{\"generator\":{}}", dim_entry));
    assert(!plugin::parse_dimension_json("oldalpha:bad", "{\"type\":\"oldalpha:archive\",}", dim_entry));

    assert(plugin::register_custom_dim_type(reg, dt_arch) == 0);
    assert(plugin::register_custom_dim_type(reg, dt_arch) == plugin::REG_ERR_DUPLICATE);
    assert(plugin::register_custom_dim_type(reg, dt_l10) == 1);

    let nid0 = plugin::register_custom_dimension(reg, "oldalpha:archive", "oldalpha:archive", plugin::PROXY_DIM_NETHER);
    let nid1 = plugin::register_custom_dimension(reg, "oldalpha:level_10", "oldalpha:level_10", plugin::PROXY_DIM_OVERWORLD);
    assert(nid0 == 100 && nid1 == 101);
    assert(plugin::register_custom_dimension(reg, "oldalpha:archive", "oldalpha:archive", 0) == plugin::REG_ERR_DUPLICATE);
    assert(plugin::register_custom_dimension(reg, "oldalpha:bad", "oldalpha:archive", 42) == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::find_custom_dimension_by_numeric_id(reg, 101) == 1);

    var edge = plugin::CustomPortalEdge {};
    plugin::copy_ext_128(edge.src_dim, "minecraft:overworld");
    plugin::copy_ext_128(edge.dst_dim, "oldalpha:archive");
    plugin::copy_ext_64(edge.frame_block, "minecraft:deepslate_bricks");
    plugin::copy_ext_64(edge.igniter_item, "minecraft:flint_and_steel");
    edge.spawn_x = 0.5;
    edge.spawn_y = 64.0;
    edge.spawn_z = 0.5;
    assert(plugin::register_custom_portal_edge(reg, edge) == 0);
    assert(plugin::find_custom_portal_edge(reg, "minecraft:overworld", "minecraft:deepslate_bricks", "minecraft:flint_and_steel") == 0);
    assert(plugin::find_custom_portal_edge(reg, "minecraft:overworld", "minecraft:obsidian", "minecraft:flint_and_steel") == -1);

    // 7. Invalid / missing pack root returns REG_ERR_INVALID_ARG.
    var disk_reg = plugin::CustomDimensionRegistry {};
    assert(plugin::scan_datapack_dimensions_dir("", disk_reg) == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::scan_datapack_dimensions_dir("nonexistent_pack_root_w13_05", disk_reg) == plugin::REG_ERR_INVALID_ARG);

    // 8. When external oldalpha datapack is present locally, verify all 29 dimension_types + 28 dimensions load cleanly.
    let oa_root = "D:/Lost-In-Craft-Experimental/extensions/oldalpha_java_datapack";
    if is_dir(oa_root) {
        let total_loaded = plugin::scan_datapack_dimensions_dir(oa_root, disk_reg);
        assert(disk_reg.dim_types.len == 29);
        assert(disk_reg.dimensions.len == 28);
        assert(total_loaded == 57);
        assert(plugin::find_custom_dim_type(disk_reg, "oldalpha:alpha_overworld") >= 0);
        let retro_idx = plugin::find_custom_dim_type(disk_reg, "oldalpha:retro");
        assert(retro_idx >= 0 && disk_reg.dim_types[retro_idx].min_y == -64 && disk_reg.dim_types[retro_idx].height == 384);
        let l2_idx = plugin::find_custom_dim_type(disk_reg, "oldalpha:level_2");
        assert(l2_idx >= 0 && disk_reg.dim_types[l2_idx].height == 512 && disk_reg.dim_types[l2_idx].ambient_light == 1.0);
        let arch_idx = plugin::find_custom_dim_type(disk_reg, "oldalpha:archive");
        assert(arch_idx >= 0 && disk_reg.dim_types[arch_idx].has_fixed_time && disk_reg.dim_types[arch_idx].timelines_fallback_applied);
    }
}

fn run_all() {
    test_dimension_id_mapping_and_validation();
    test_change_dimension_wire_codec_and_malformed_safety();
    test_loading_screen_and_ack_protocol_safety();
    test_nether_and_end_portal_scaling_and_arrival();
    test_peer_portal_tick_and_dimension_handlers();
    test_bedrock_28_sector_mapping_and_roundtrip();
    test_custom_dimension_registry_json_parsing();
    print("[PASS] test_bedrock_dimension (7 suites)\n");
}
