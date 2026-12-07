// W13B-03: End-to-end Bedrock Portal Transition Server Loop Integration Tests.
// Verifies tick_bedrock_portal_transition wired into server::tick_once across
// Survival 80-tick dwell, /tick freeze pause semantics, cooldown decay, Creative
// instant Nether portal, End portal platform arrival, and live UDP wire handshake.
namespace test_bedrock_portal_loop;

import std;
import lw from "../src";
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.permission;
import lw.gameplay.container;
import lw.world.world;
import lw.entity.drops;
import lw.entity.player;
import lw.entity.mob;
import lw.protocol.java;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.server.server;
import lw.server.server_loop;

fn setup_loop_peer(s: bedrock_proto::Server&, pmgr: player::Manager&, name: const u8[:], port: i32, gm: i32, x: f64, y: f64, z: f64) -> i64, i64 {
    let pidx = player::spawn_player(pmgr, name, version::Edition.Bedrock, x, y, z, gm);
    pmgr.players[pidx].alive = true;
    pmgr.players[pidx].online = true;
    pmgr.players[pidx].ac_profile.exempt = true;
    let peer_idx = bedrock_proto::ensure_peer(s, "127.0.0.1", port);
    assert(peer_idx >= 0);
    s.peers[peer_idx].connected = true;
    s.peers[peer_idx].compression_enabled = true;
    s.peers[peer_idx].logged_in = true;
    s.peers[peer_idx].spawned = true;
    s.peers[peer_idx].player_idx = pidx;
    s.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;
    s.peers[peer_idx].view_dist = 2;
    s.peers[peer_idx].current_dim = world::DIM_OVERWORLD;
    return peer_idx, pidx;
}

fn unwrap_packet_body(batch: const u8[:], expected_pk: i32, out_body: u8[>..]&) -> bool {
    out_body.clear();
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) { return false; }
    let pk_id, boff, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    if !ok || pk_id != expected_pk { return false; }
    for i in blen { out_body.push(inner[boff + i]); }
    return true;
}

fn test_server_loop_survival_nether_portal_and_cooldown() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 26301;
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 26302;
    var rt = server::Runtime {};
    var w = world::World {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var perms = permission::Engine {};
    var java_srv = java_proto::Server {};
    server::init_server(rt, cfg, w, perms);
    let np_state = blocks::id_by_name("minecraft:nether_portal");
    assert(np_state != blocks::AIR);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 80, 70, -40, np_state);
    let peer_idx, pidx = setup_loop_peer(rt.bedrock_srv, players, "LoopSurv", 26303, 0, 80.5, 70.0, -39.5);
    w.tick_frozen = true;
    for _ in 5 { server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv); }
    assert(rt.bedrock_srv.peers[peer_idx].portal_ticks == 0 && rt.bedrock_srv.peers[peer_idx].current_dim == world::DIM_OVERWORLD && !rt.bedrock_srv.peers[peer_idx].dim_change.in_progress);
    w.tick_frozen = false;
    for _ in 79 { server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv); }
    assert(rt.bedrock_srv.peers[peer_idx].portal_ticks == 79 && rt.bedrock_srv.peers[peer_idx].current_dim == world::DIM_OVERWORLD && !rt.bedrock_srv.peers[peer_idx].dim_change.in_progress);
    server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
    assert(rt.bedrock_srv.peers[peer_idx].current_dim == world::DIM_NETHER && rt.bedrock_srv.peers[peer_idx].dim_change.in_progress);
    assert(rt.bedrock_srv.peers[peer_idx].portal_ticks == 0 && rt.bedrock_srv.peers[peer_idx].portal_cooldown == bedrock_proto::NETHER_PORTAL_COOLDOWN_TICKS);
    assert(players.players[pidx].x == 10.5 && players.players[pidx].z == -4.5);
    let lsid = rt.bedrock_srv.peers[peer_idx].dim_change.expected_lsid;
    var ls_batch: u8[>..] = [];
    var ls_body:  u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_START, true, lsid);
    assert(unwrap_packet_body(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body));
    assert(bedrock_proto::handle_bedrock_serverbound_loading_screen(rt.bedrock_srv, peer_idx, ls_body));
    ls_batch.clear();
    bedrock_proto::encode_serverbound_loading_screen(ls_batch, bedrock_packets::LOADING_SCREEN_TYPE_END, true, lsid);
    assert(unwrap_packet_body(ls_batch, bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN, ls_body));
    assert(bedrock_proto::handle_bedrock_serverbound_loading_screen(rt.bedrock_srv, peer_idx, ls_body));
    assert(bedrock_proto::handle_bedrock_dimension_change_ack(rt.bedrock_srv, peer_idx, pidx, w, players, perms));
    assert(!rt.bedrock_srv.peers[peer_idx].dim_change.in_progress && rt.bedrock_srv.peers[peer_idx].dim_change.ack_received);
    for _ in 5 { server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv); }
    assert(rt.bedrock_srv.peers[peer_idx].current_dim == world::DIM_NETHER && rt.bedrock_srv.peers[peer_idx].portal_ticks == 0 && rt.bedrock_srv.peers[peer_idx].portal_cooldown == bedrock_proto::NETHER_PORTAL_COOLDOWN_TICKS);
    players.players[pidx].x = 14.5;
    players.players[pidx].z = -4.5;
    for _ in 10 { server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv); }
    assert(rt.bedrock_srv.peers[peer_idx].portal_cooldown == bedrock_proto::NETHER_PORTAL_COOLDOWN_TICKS - 10);
}

fn test_server_loop_creative_nether_and_end_portals() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 26304;
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 26305;
    var rt = server::Runtime {};
    var w = world::World {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var perms = permission::Engine {};
    var java_srv = java_proto::Server {};
    server::init_server(rt, cfg, w, perms);
    let np_state = blocks::id_by_name("minecraft:nether_portal");
    let ep_state = blocks::id_by_name("minecraft:end_portal");
    assert(np_state != blocks::AIR && ep_state != blocks::AIR);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 160, 70, 80, np_state);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 24, 70, 24, ep_state);
    let p_cre, pidx_cre = setup_loop_peer(rt.bedrock_srv, players, "LoopCre", 26306, 1, 160.5, 70.0, 80.5);
    let p_end, pidx_end = setup_loop_peer(rt.bedrock_srv, players, "LoopEnd", 26307, 0, 24.5, 70.0, 24.5);
    server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
    assert(rt.bedrock_srv.peers[p_cre].current_dim == world::DIM_NETHER && rt.bedrock_srv.peers[p_cre].dim_change.in_progress);
    assert(players.players[pidx_cre].x == 20.5 && players.players[pidx_cre].z == 10.5);
    assert(rt.bedrock_srv.peers[p_end].current_dim == world::DIM_END && rt.bedrock_srv.peers[p_end].dim_change.in_progress);
    assert(players.players[pidx_end].x == 100.5 && players.players[pidx_end].y == 49.0 && players.players[pidx_end].z == 0.5);
    assert(world::get_block_dim(w, world::DIM_END, 100, 48, 0) == blocks::OBSIDIAN);
}

fn test_server_loop_udp_end_to_end_portal_handshake() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 26310;
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 26311;
    var rt = server::Runtime {};
    var w = world::World {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var perms = permission::Engine {};
    var java_srv = java_proto::Server {};
    server::init_server(rt, cfg, w, perms);
    assert(bedrock_proto::start(rt.bedrock_srv, cfg));
    let cli_fd = net::udp_bind("127.0.0.1", 26312);
    assert(cli_fd >= 0);
    let np_state = blocks::id_by_name("minecraft:nether_portal");
    assert(np_state != blocks::AIR);
    let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, 80, 70, -40, np_state);
    let peer_idx, pidx = setup_loop_peer(rt.bedrock_srv, players, "LoopUdp", 26312, 1, 80.5, 70.0, -39.5);
    server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
    assert(rt.bedrock_srv.peers[peer_idx].current_dim == world::DIM_NETHER && rt.bedrock_srv.peers[peer_idx].dim_change.in_progress);
    let expected_lsid = rt.bedrock_srv.peers[peer_idx].dim_change.expected_lsid;
    assert(expected_lsid > 0);
    var rx_buf:     u8[>..] = [];
    var rx_ip:      u8[>..] = [];
    var rx_packets: i32     = 0;
    for _ in 64 { rx_buf.clear(); rx_ip.clear(); let n = net::udp_recvfrom(cli_fd, rx_ip, rx_buf); if n <= 0 { break; } rx_packets++; }
    assert(rx_packets > 0);
    var ls_start: u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_start, bedrock_packets::LOADING_SCREEN_TYPE_START, true, expected_lsid);
    var fs1: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(fs1, 1, 1, 1, ls_start);
    assert(net::udp_sendto(cli_fd, "127.0.0.1", 26311, fs1) == fs1.len);
    var ls_end: u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_end, bedrock_packets::LOADING_SCREEN_TYPE_END, true, expected_lsid);
    var fs2: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(fs2, 2, 2, 2, ls_end);
    assert(net::udp_sendto(cli_fd, "127.0.0.1", 26311, fs2) == fs2.len);
    var ack_batch: u8[>..] = [];
    bedrock_proto::encode_change_dimension_ack(ack_batch, players.players[pidx].entity_id as! u64);
    var fs3: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(fs3, 3, 3, 3, ack_batch);
    assert(net::udp_sendto(cli_fd, "127.0.0.1", 26311, fs3) == fs3.len);
    var tries = 0;
    while rt.bedrock_srv.peers[peer_idx].dim_change.in_progress && tries < 40 { server::tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv); if (tries % 5) == 4 { sleep_ms(1); } tries++; }
    assert(!rt.bedrock_srv.peers[peer_idx].dim_change.in_progress && rt.bedrock_srv.peers[peer_idx].dim_change.loading_started && rt.bedrock_srv.peers[peer_idx].dim_change.loading_ended && rt.bedrock_srv.peers[peer_idx].dim_change.ack_received);
    net::close(cli_fd);
    bedrock_proto::stop(rt.bedrock_srv);
}

fn run_all() {
    test_server_loop_survival_nether_portal_and_cooldown();
    test_server_loop_creative_nether_and_end_portals();
    test_server_loop_udp_end_to_end_portal_handshake();
    print("[PASS] test_bedrock_portal_loop (3 suites)\n");
}
