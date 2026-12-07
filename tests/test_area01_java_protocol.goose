// Area 01: Java Edition 26.3 (Protocol 777) protocol unit tests.
// Covers explosion_emitter particle ID (29), KnownPacks decode/handshake gating,
// Configuration KeepAlive reply (CB_CFG_KEEP_ALIVE), resource pack format 97.1,
// and Protocol 777 packet ID verification.
namespace test_area01_java_protocol;

import std;
import binary;
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.gameplay.permission;
import lw.gameplay.blocks;
import lw.gameplay.container;
import lw.gameplay.item;
import lw.gameplay.crafting;
import lw.entity.drops;
import lw.entity.player;
import lw.entity.mob;
import lw.world.world;
import lw.command.command;
import lw.command.state.gamerule;
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.java_packets;
import lw.protocol.java_packets.damage_feedback;
import lw.protocol.java_registries;
import lw.protocol.resourcepack;

fn run_all() {
    test_java_26_3_packet_ids();
    test_motion_codec_oracle_vectors();
    test_contact_delta_movement_and_t1_motion_sync();
    test_command_instant_health_metadata();
    test_drowning_feedback_vectors();
    test_explode_particle_id_29();
    test_decode_known_packs_and_bounds();
    test_config_known_packs_handshake_and_keep_alive();
    test_strict_protocol_admission_and_handshake_gates();
    test_resourcepack_format_97_1();
    test_inventory_drag_and_close_cursor_clear();
    test_java_shift_click_quick_move_and_double_click();
    test_use_item_on_resync_and_window_id_increment();
    test_java_26_3_bundle_delimiters_and_entity_spawns();
    test_java_26_3_player_info_update_masks();
    test_java_26_3_world_clocks_set_time();
    test_java_26_3_chunk_batching_and_received_ack();
    test_java_26_3_gamemode_player_info_and_respawn_bundles();
    test_java_26_3_commands_damage_and_execute_redirects();
    test_java_26_3_locator_bar_waypoints();
    test_java_compression_decoder_security_limits();
    test_java_tx_buffer_overflow_and_tx_error();
    test_codec_varint_varlong_and_string_bounds();
    test_java_chunk_skylight_mask_encoding();
    test_java_online_aes_cfb8_rx_tx_roundtrip_and_cleanup();
    test_java_login_ban_and_config_keep_alive_mismatch();
    test_java_tcp_peer_ip_and_login_ip_ban();
    print("[PASS] test_area01_java_protocol");
}

fn assert_motion_vector(x: f64, y: f64, z: f64, expected: const u8[:]) {
    var pkt: u8[>..] = [];
    java_packets::encode_set_entity_motion(pkt, 100, x, y, z);
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && n0 + plen == pkt.len);
    let pid, n1, ok1 = codec::read_i32(pkt, n0);
    assert(ok1 && pid == java_packets::CB_PLAY_SET_ENTITY_MOTION);
    let eid, n2, ok2 = codec::read_i32(pkt, n0 + n1);
    assert(ok2 && eid == 100);
    assert(pkt[n0 + n1 + n2..] == expected);
}

fn test_motion_codec_oracle_vectors() {
    // Captured from actual 26.3 LpVec3.write via tools/oracle/java/MotionCodecOracle.java.
    assert_motion_vector(0.0, 0.0, 0.0, [0x00]);
    assert_motion_vector(0.00005, 0.0, 0.0, [0x01, 0x00, 0x7f, 0xfe, 0xff, 0xfe]);
    assert_motion_vector(1.0, 0.0, -1.0, [0xf1, 0xff, 0x00, 0x00, 0xff, 0xff]);
    assert_motion_vector(0.3, 0.4, -0.7, [0x91, 0x99, 0x26, 0x67, 0x66, 0x62]);
    assert_motion_vector(4.0, 0.5, -2.0, [0xf4, 0xff, 0x40, 0x01, 0x1f, 0xff, 0x01]);
    assert_motion_vector(0.00001, 0.0, 0.0, [0x00]);
    assert_motion_vector(2.0, -3.0, 0.0, [0x4b, 0x55, 0x7f, 0xfe, 0x00, 0x03]);
}

fn assert_command_health_metadata(health: f32, include_health: bool, particles: bool, expected: const u8[:]) {
    var pkt: u8[>..] = [];
    java_packets::encode_command_health_metadata(pkt, 1, health, include_health, particles, true);
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    let pid, n1, ok1 = codec::read_i32(pkt, n0);
    assert(ok0 && ok1 && plen + n0 == pkt.len && pid == java_packets::CB_PLAY_ENTITY_META);
    assert(pkt[n0 + n1..] == expected);
}

fn test_command_instant_health_metadata() {
    // Exact bodies from .cache/effects-oracle-cactus-ticks-r2.json (entity 1).
    assert_command_health_metadata(14.0, false, true, [0x01, 0x0a, 0x11, 0x01, 0x1c, 0xff, 0xf8, 0x24, 0x23, 0xff]);
    assert_command_health_metadata(18.0, true, false, [0x01, 0x09, 0x03, 0x41, 0x90, 0, 0, 0x0a, 0x11, 0, 0xff]);
}

fn assert_drowning_packet(pkt: const u8[:], packet_id: i32, expected: const u8[:]) {
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    let pid, n1, ok1 = codec::read_i32(pkt, n0);
    assert(ok0 && ok1 && plen + n0 == pkt.len && pid == packet_id);
    assert(pkt[n0 + n1..] == expected);
}

fn test_drowning_feedback_vectors() {
    // Exact packet bodies from .cache/drowning-oracle-r2.json, entity 1.
    var pkt: u8[>..] = [];
    java_packets::encode_living_air_metadata(pkt, 1, 299, 20.0, false);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_ENTITY_META, [0x01, 0x01, 0x01, 0xab, 0x02, 0xff]);
    pkt.clear();
    java_packets::encode_living_air_metadata(pkt, 1, -19, 20.0, false);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_ENTITY_META, [0x01, 0x01, 0x01, 0xed, 0xff, 0xff, 0xff, 0x0f, 0xff]);
    pkt.clear();
    java_packets::encode_entity_event(pkt, 1, java_packets::ENTITY_EVENT_DROWNING_BUBBLES);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_ENTITY_EVENT, [0, 0, 0, 1, 0x43]);
    pkt.clear();
    java_packets::encode_contact_damage_event(pkt, 1, java_packets::DAMAGE_TYPE_DROWN);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_DAMAGE_EVENT, [1, 6, 0, 0, 0]);
    pkt.clear();
    java_packets::encode_living_air_metadata(pkt, 1, 0, 18.0, true);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_ENTITY_META, [1, 1, 1, 0, 9, 3, 0x41, 0x90, 0, 0, 0xff]);
    pkt.clear();
    java_packets::encode_living_air_metadata(pkt, 1, 5, 14.0, false);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_ENTITY_META, [1, 1, 1, 5, 0xff]);
    pkt.clear();
    java_packets::encode_set_health(pkt, 18.0, 20, 5.0);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_SET_HEALTH, [0x41, 0x90, 0, 0, 0x14, 0x40, 0xa0, 0, 0]);
    pkt.clear();
    java_packets::encode_registered_player_sound(pkt, java_packets::SOUND_EVENT_PLAYER_DROWN, 0.5, 100.0, 0.5, 1.0, 1.0, 0x32efd83578a95a4d);
    assert_drowning_packet(pkt, java_packets::CB_PLAY_SOUND, [0xa6, 0x0a, 7, 0, 0, 0, 4, 0, 0, 3, 0x20, 0, 0, 0, 4,
        0x3f, 0x80, 0, 0, 0x3f, 0x80, 0, 0, 0x32, 0xef, 0xd8, 0x35, 0x78, 0xa9, 0x5a, 0x4d]);
}

fn contains_bytes(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    let limit = haystack.len - needle.len + 1;
    for i in limit {
        if haystack[i..(i + needle.len)] == needle { return true; }
    }
    return false;
}

fn test_java_26_3_packet_ids() {
    // Handshake, Status & Login (Protocol 777)
    assert(java_packets::SB_HS_INTENTION == 0);
    assert(java_packets::HS_INTENT_STATUS == 1);
    assert(java_packets::HS_INTENT_LOGIN == 2);
    assert(java_packets::HS_INTENT_TRANSFER == 3);
    assert(java_packets::SB_STATUS_REQUEST == 0);
    assert(java_packets::SB_STATUS_PING == 1);
    assert(java_packets::CB_STATUS_RESPONSE == 0);
    assert(java_packets::CB_STATUS_PONG == 1);
    assert(java_packets::CB_LOGIN_DISCONNECT == 0);
    assert(java_packets::CB_LOGIN_HELLO == 1);
    assert(java_packets::CB_LOGIN_FINISHED == 2);
    assert(java_packets::CB_LOGIN_COMPRESSION == 3);
    assert(java_packets::SB_LOGIN_HELLO == 0);
    assert(java_packets::SB_LOGIN_ACK == 3);

    // Clientbound Configuration (Protocol 777)
    assert(java_packets::CB_CFG_COOKIE_REQUEST == 0);
    assert(java_packets::CB_CFG_CUSTOM_PAYLOAD == 1);
    assert(java_packets::CB_CFG_DISCONNECT == 2);
    assert(java_packets::CB_CFG_FINISH == 3);
    assert(java_packets::CB_CFG_KEEP_ALIVE == 4);
    assert(java_packets::CB_CFG_PING == 5);
    assert(java_packets::CB_CFG_REGISTRY_DATA == 7);
    assert(java_packets::CB_CFG_RESOURCE_PACK_POP == 8);
    assert(java_packets::CB_CFG_RESOURCE_PACK_PUSH == 9);
    assert(java_packets::CB_CFG_UPDATE_ENABLED_FEATURES == 13);
    assert(java_packets::CB_CFG_UPDATE_TAGS == 14);
    assert(java_packets::CB_CFG_KNOWN_PACKS == 15);

    // Serverbound Configuration (Protocol 777)
    assert(java_packets::SB_CFG_CLIENT_INFO == 0);
    assert(java_packets::SB_CFG_CUSTOM_PAYLOAD == 2);
    assert(java_packets::SB_CFG_FINISH == 3);
    assert(java_packets::SB_CFG_KEEP_ALIVE == 4);
    assert(java_packets::SB_CFG_PONG == 5);
    assert(java_packets::SB_CFG_RESOURCE_PACK == 6);
    assert(java_packets::SB_CFG_KNOWN_PACKS == 7);

    // Key Clientbound/Serverbound Play IDs (Protocol 777)
    assert(java_packets::CB_PLAY_EXPLODE == 36);
    assert(java_packets::CB_PLAY_KEEP_ALIVE == 45);
    assert(java_packets::CB_PLAY_CHUNK_DATA == 46);
    assert(java_packets::CB_PLAY_LOGIN == 50);
    assert(java_packets::SB_PLAY_KEEP_ALIVE == 28);
}

fn test_explode_particle_id_29() {
    var pkt: u8[>..] = [];
    java_packets::encode_explode(pkt, 10.5, 64.0, -3.25, 4.0);

    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && plen > 0 && n0 + plen == pkt.len);

    let body = pkt[n0..(n0 + plen)];
    let pid, n1, ok1 = codec::read_i32(body, 0);
    assert(ok1 && pid == java_packets::CB_PLAY_EXPLODE);

    var off: i64 = n1;
    let x, ok_x = binary::read_f64be(body, off);
    let y, ok_y = binary::read_f64be(body, off + 8);
    let z, ok_z = binary::read_f64be(body, off + 16);
    let r, ok_r = binary::read_f32be(body, off + 24);
    assert(ok_x && ok_y && ok_z && ok_r);
    assert(x == 10.5 && y == 64.0 && z == -3.25 && r == 4.0);
    off += 28;

    // Java 26.3 ClientboundExplodePacket: blockCount is ByteBufCodecs.INT (4-byte i32be)
    let block_cnt, ok_bc = binary::read_i32be(body, off);
    assert(ok_bc && block_cnt == 0);
    off += 4;

    assert(off < body.len && body[off] == 0); // optional playerKnockback = false
    off += 1;

    // Java 26.3: minecraft:explosion_emitter particle_type protocol_id == 29 (not 22)
    let particle_id, n_p, ok_p = codec::read_i32(body, off);
    assert(ok_p && particle_id == 29);
    off += n_p;

    let sound_id, n_s, ok_s = codec::read_i32(body, off);
    assert(ok_s && sound_id == 0);
    off += n_s;

    let sound_name, n_sn, ok_sn = codec::read_string(body, off, 128);
    assert(ok_sn && sound_name == "minecraft:entity.generic.explode");
    off += n_sn;

    assert(off < body.len && body[off] == 0); // fixedRange = false
    off += 1;

    let bp_cnt, n_bp, ok_bp = codec::read_i32(body, off);
    assert(ok_bp && bp_cnt == 0);
    off += n_bp;

    // Java 26.3 ClientboundExplodePacket: trailing playSound boolean (ByteBufCodecs.BOOL)
    assert(off < body.len && body[off] == 1 && off + 1 == body.len);
}

fn test_decode_known_packs_and_bounds() {
    // 1. Valid 1-pack payload matching encode_known_packs
    var valid1: u8[>..] = [];
    codec::write_i32(valid1, 1);
    codec::write_string(valid1, "minecraft");
    codec::write_string(valid1, "core");
    codec::write_string(valid1, "26.3");
    let c1, ok1 = java_packets::decode_known_packs(valid1);
    assert(ok1 && c1 == 1);

    // 2. Valid 0-pack payload
    var valid0: u8[>..] = [];
    codec::write_i32(valid0, 0);
    let c0, ok0 = java_packets::decode_known_packs(valid0);
    assert(ok0 && c0 == 0);

    // 3. Empty payload -> rejected
    let _, ok_empty = java_packets::decode_known_packs("");
    assert(!ok_empty);

    // 4. Negative count -> rejected
    var neg: u8[>..] = [];
    codec::write_i32(neg, -1);
    let _, ok_neg = java_packets::decode_known_packs(neg);
    assert(!ok_neg);

    // 5. Excessive count (> 64) -> rejected
    var too_many: u8[>..] = [];
    codec::write_i32(too_many, 65);
    let _, ok_many = java_packets::decode_known_packs(too_many);
    assert(!ok_many);

    // 6. Truncated entry -> rejected
    var trunc: u8[>..] = [];
    codec::write_i32(trunc, 1);
    codec::write_string(trunc, "minecraft");
    let _, ok_trunc = java_packets::decode_known_packs(trunc);
    assert(!ok_trunc);

    // 7. encode_config_keep_alive writes CB_CFG_KEEP_ALIVE (4) + big-endian i64
    var ka_pkt: u8[>..] = [];
    java_packets::encode_config_keep_alive(ka_pkt, 1234567890123);
    let klen, kn0, kok0 = codec::read_i32(ka_pkt, 0);
    assert(kok0 && kn0 + klen == ka_pkt.len);
    let kbody = ka_pkt[kn0..(kn0 + klen)];
    let kpid, kn1, kok1 = codec::read_i32(kbody, 0);
    assert(kok1 && kpid == java_packets::CB_CFG_KEEP_ALIVE);
    let kval, kok2 = binary::read_i64be(kbody, kn1);
    assert(kok2 && kval == 1234567890123);
}

fn test_config_known_packs_handshake_and_keep_alive() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 39257;

    var w = world::World {};
    world::init(w, cfg.world, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
    jsrv.enable_compression = false;

    let cli = net::tcp_connect("127.0.0.1", 39257);
    assert(cli >= 0);

    // Handshake (proto 777, next_state = 2 Login) + Login Start ("Aofsnorth")
    var hs: u8[>..] = [];
    codec::write_i32(hs, 777);
    codec::write_string(hs, "127.0.0.1");
    binary::write_u16be(hs, 39257);
    codec::write_i32(hs, 2);
    var ls: u8[>..] = [];
    codec::write_string(ls, "Aofsnorth");
    var wire: u8[>..] = [];
    codec::frame_java_packet(wire, 0x00, hs);
    codec::frame_java_packet(wire, 0x00, ls);
    assert(net::tcp_send(cli, wire) == wire.len);

    var lresp: u8[>..] = [];
    var tries = 0;
    while lresp.len <= 16 && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(cli, lresp, 1024);
        if got <= 0 && lresp.len <= 16 { sleep_ms(1); }
        tries++;
    }
    assert(lresp.len > 16 && jsrv.conns.len == 1);

    // Login Acknowledged (0x03) -> server enters Configuration and sends Vanilla 26.3 exact 3-packet intro:
    // 1) CB_CFG_CUSTOM_PAYLOAD (minecraft:brand), 2) CB_CFG_UPDATE_ENABLED_FEATURES (minecraft:vanilla), 3) CB_CFG_KNOWN_PACKS
    var empty: u8[>..] = [];
    var ack:   u8[>..] = [];
    codec::frame_java_packet(ack, 0x03, empty);
    assert(net::tcp_send(cli, ack) == ack.len);

    var kp_resp: u8[>..] = [];
    var kp_tries = 0;
    var kp_complete = false;
    while !kp_complete && kp_tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(cli, kp_resp, 4096);
        var kchk: i64 = 0;
        var kcnt: i32 = 0;
        while kcnt < 3 && kchk < kp_resp.len {
            let flen_k, fn0_k, fok_k = codec::read_i32(kp_resp, kchk);
            if !fok_k || flen_k <= 0 || kchk + fn0_k + flen_k > kp_resp.len { break; }
            kchk += fn0_k + flen_k;
            kcnt++;
        }
        if kcnt >= 3 {
            kp_complete = true;
        } else if got <= 0 {
            sleep_ms(1);
        }
        kp_tries++;
    }
    assert(kp_complete);
    assert(!jsrv.conns[0].cfg_known_packs_ack);
    assert(!jsrv.conns[0].cfg_registries_sent);

    // Packet 1: CB_CFG_CUSTOM_PAYLOAD (ID 1) minecraft:brand
    var off_intro: i64 = 0;
    let p1len, p1n0, p1ok0 = codec::read_i32(kp_resp, off_intro);
    assert(p1ok0 && off_intro + p1n0 + p1len <= kp_resp.len);
    let p1body = kp_resp[(off_intro + p1n0)..(off_intro + p1n0 + p1len)];
    off_intro += p1n0 + p1len;
    let p1pid, p1n1, p1ok1 = codec::read_i32(p1body, 0);
    assert(p1ok1 && p1pid == java_packets::CB_CFG_CUSTOM_PAYLOAD);
    let ch_name, p1n2, p1ok2 = codec::read_string(p1body, p1n1, 64);
    assert(p1ok2 && ch_name == "minecraft:brand");
    let brand_s, _, p1ok3 = codec::read_string(p1body, p1n1 + p1n2, 64);
    assert(p1ok3 && brand_s.len > 0);

    // Packet 2: CB_CFG_UPDATE_ENABLED_FEATURES (ID 13) ["minecraft:vanilla"]
    let p2len, p2n0, p2ok0 = codec::read_i32(kp_resp, off_intro);
    assert(p2ok0 && off_intro + p2n0 + p2len <= kp_resp.len);
    let p2body = kp_resp[(off_intro + p2n0)..(off_intro + p2n0 + p2len)];
    off_intro += p2n0 + p2len;
    let p2pid, p2n1, p2ok1 = codec::read_i32(p2body, 0);
    assert(p2ok1 && p2pid == java_packets::CB_CFG_UPDATE_ENABLED_FEATURES);
    let fcnt, p2n2, p2ok2 = codec::read_i32(p2body, p2n1);
    assert(p2ok2 && fcnt == 1);
    let fname, p2n3, p2ok3 = codec::read_string(p2body, p2n1 + p2n2, 64);
    assert(p2ok3 && fname == "minecraft:vanilla" && p2n1 + p2n2 + p2n3 == p2body.len);

    // Packet 3: CB_CFG_KNOWN_PACKS (ID 15) [("minecraft", "core", "26.3")]
    let kplen, kpn0, kpok0 = codec::read_i32(kp_resp, off_intro);
    assert(kpok0 && off_intro + kpn0 + kplen == kp_resp.len);
    let kpbody = kp_resp[(off_intro + kpn0)..(off_intro + kpn0 + kplen)];
    let kppid, kpn1, kpok1 = codec::read_i32(kpbody, 0);
    assert(kpok1 && kppid == java_packets::CB_CFG_KNOWN_PACKS);
    let kpcnt, kpok2 = java_packets::decode_known_packs(kpbody[kpn1..]);
    assert(kpok2 && kpcnt == 1);

    // Trigger server-initiated CB_CFG_KEEP_ALIVE (4) on tick 200, NOT CB_CFG_PING (5), then ack matching ID
    jsrv.conns[0].cfg_wait_polls = 0;
    jsrv.conns[0].keep_alive_tick = 199;
    jsrv.tick_count = 199;
    java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
    assert(jsrv.conns[0].last_keep_alive_id == 200);

    var ka_resp: u8[>..] = [];
    var ka_tries = 0;
    var ka_complete = false;
    while !ka_complete && ka_tries < 500 {
        if jsrv.conns[0].tx_buf.len > jsrv.conns[0].tx_head {
            java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        }
        let got = net::tcp_recv(cli, ka_resp, 1024);
        if ka_resp.len > 0 {
            let flen_ka, fn0_ka, fok_ka = codec::read_i32(ka_resp, 0);
            if fok_ka && flen_ka > 0 && fn0_ka + flen_ka <= ka_resp.len {
                ka_complete = true;
            }
        }
        if !ka_complete && got <= 0 {
            sleep_ms(1);
        }
        ka_tries++;
    }
    assert(ka_complete);
    let rlen, rn0, rok0 = codec::read_i32(ka_resp, 0);
    assert(rok0 && rn0 + rlen == ka_resp.len);
    let rbody = ka_resp[rn0..(rn0 + rlen)];
    let rpid, rn1, rok1 = codec::read_i32(rbody, 0);
    assert(rok1 && rpid == java_packets::CB_CFG_KEEP_ALIVE);
    let rval, rok2 = binary::read_i64be(rbody, rn1);
    assert(rok2 && rval == 200);

    var ka_body: u8[>..] = [];
    binary::write_i64be(ka_body, 200);
    var ka_wire: u8[>..] = [];
    codec::frame_java_packet(ka_wire, java_packets::SB_CFG_KEEP_ALIVE, ka_body);
    assert(net::tcp_send(cli, ka_wire) == ka_wire.len);
    ka_tries = 0;
    while jsrv.conns[0].last_keep_alive_id == 200 && ka_tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if jsrv.conns[0].last_keep_alive_id == 200 { sleep_ms(1); }
        ka_tries++;
    }
    assert(jsrv.conns[0].state == java_proto::ConnState.Configuration);
    assert(jsrv.conns[0].last_keep_alive_id == -1 && jsrv.conns[0].keep_alive_tick >= 201);

    // Now send SB_CFG_KNOWN_PACKS (7) -> server immediately dumps 32 registries + tags + FinishConfig
    var skp_body: u8[>..] = [];
    codec::write_i32(skp_body, 1);
    codec::write_string(skp_body, "minecraft");
    codec::write_string(skp_body, "core");
    codec::write_string(skp_body, "26.3");
    var skp_wire: u8[>..] = [];
    codec::frame_java_packet(skp_wire, java_packets::SB_CFG_KNOWN_PACKS, skp_body);
    assert(net::tcp_send(cli, skp_wire) == skp_wire.len);

    var reg_resp: u8[>..] = [];
    tries = 0;
    var idle_polls = 0;
    while tries < 300 && idle_polls < 20 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(cli, reg_resp, 8192);
        if got > 0 {
            idle_polls = 0;
        } else {
            if reg_resp.len > 3000 { idle_polls++; }
            sleep_ms(1);
        }
        tries++;
    }
    assert(jsrv.conns[0].cfg_known_packs_ack && jsrv.conns[0].cfg_registries_sent);
    assert(reg_resp.len > 3000 && java_registries::REGISTRY_COUNT == 32);

    // Verify exact post-KnownPacks sequence: 32 RegistryData (7) + 1 UpdateTags (14, 15 sections) + 1 FinishConfiguration (3)
    var rpos:     i64 = 0;
    var reg_pkts: i32 = 0;
    var tag_pkts: i32 = 0;
    var fin_pkts: i32 = 0;
    var last_pid: i32 = -1;
    while rpos < reg_resp.len {
        let flen, fn0, fok0 = codec::read_i32(reg_resp, rpos);
        assert(fok0 && flen > 0 && rpos + fn0 + flen <= reg_resp.len);
        let fbody = reg_resp[(rpos + fn0)..(rpos + fn0 + flen)];
        rpos += fn0 + flen;
        let fpid, fn1, fok1 = codec::read_i32(fbody, 0);
        assert(fok1);
        last_pid = fpid;
        if fpid == java_packets::CB_CFG_REGISTRY_DATA {
            reg_pkts++;
        } else if fpid == java_packets::CB_CFG_UPDATE_TAGS {
            let sec_cnt, _, sok = codec::read_i32(fbody, fn1);
            assert(sok && sec_cnt == java_registries::TAG_SECTION_COUNT);
            tag_pkts++;
        } else if fpid == java_packets::CB_CFG_FINISH {
            assert(fn1 == fbody.len);
            fin_pkts++;
        }
    }
    assert(reg_pkts == 32 && tag_pkts == 1 && fin_pkts == 1 && last_pid == java_packets::CB_CFG_FINISH);

    net::close(cli);
    java_proto::stop(jsrv);
}

fn send_handshake_packet(fd: i64, proto: i32, port: u16, intent: i32) {
    var hs: u8[>..] = [];
    codec::write_i32(hs, proto);
    codec::write_string(hs, "127.0.0.1");
    binary::write_u16be(hs, port);
    codec::write_i32(hs, intent);
    var wire: u8[>..] = [];
    codec::frame_java_packet(wire, java_packets::SB_HS_INTENTION, hs);
    assert(net::tcp_send(fd, wire) == wire.len);
}

fn test_strict_protocol_admission_and_handshake_gates() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 27005;
    cfg.java.skin_source = "none";

    var w = world::World {};
    world::init(w, cfg.world, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
    jsrv.enable_compression = false;

    // 1. Status SLP + Ping/Pong (mismatched protocol 769 still returns 777 SLP + exact Pong)
    let c_slp = net::tcp_connect("127.0.0.1", 27005);
    assert(c_slp >= 0);
    send_handshake_packet(c_slp, 769, 27005, java_packets::HS_INTENT_STATUS);
    var empty: u8[>..] = [];
    var req:   u8[>..] = [];
    codec::frame_java_packet(req, java_packets::SB_STATUS_REQUEST, empty);
    assert(net::tcp_send(c_slp, req) == req.len);
    var slp_rx: u8[>..] = [];
    var tries = 0;
    var slp_done = false;
    while !slp_done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_slp, slp_rx, 2048);
        if slp_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(slp_rx, 0);
            if fok && fn0 + flen <= slp_rx.len { slp_done = true; }
        }
        if !slp_done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(slp_rx.len > 16);
    let slen, sn0, sok0 = codec::read_i32(slp_rx, 0);
    assert(sok0 && sn0 + slen == slp_rx.len);
    let sbody = slp_rx[sn0..(sn0 + slen)];
    let spid, sn1, sok1 = codec::read_i32(sbody, 0);
    assert(sok1 && spid == java_packets::CB_STATUS_RESPONSE);
    let sjson, _, sok2 = codec::read_string(sbody, sn1, 2048);
    assert(sok2 && contains_bytes(sjson, "\"protocol\":777"));

    var ping_body: u8[>..] = [];
    binary::write_i64be(ping_body, 72623859790382856);
    var ping_wire: u8[>..] = [];
    codec::frame_java_packet(ping_wire, java_packets::SB_STATUS_PING, ping_body);
    assert(net::tcp_send(c_slp, ping_wire) == ping_wire.len);
    var pong_rx: u8[>..] = [];
    tries = 0;
    var pong_done = false;
    while !pong_done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_slp, pong_rx, 256);
        if pong_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(pong_rx, 0);
            if fok && fn0 + flen <= pong_rx.len { pong_done = true; }
        }
        if !pong_done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    let plen_p, pn0, pok0 = codec::read_i32(pong_rx, 0);
    assert(pok0 && pn0 + plen_p == pong_rx.len);
    let pbody = pong_rx[pn0..(pn0 + plen_p)];
    let ppid, pn1, pok1 = codec::read_i32(pbody, 0);
    let pts, pok2 = binary::read_i64be(pbody, pn1);
    assert(pok1 && pok2 && ppid == java_packets::CB_STATUS_PONG && pts == 72623859790382856);
    net::close(c_slp);

    // 2. Wrong protocol version (776) -> immediate LoginDisconnect on Handshake without Login Start
    let c_old = net::tcp_connect("127.0.0.1", 27005);
    assert(c_old >= 0);
    send_handshake_packet(c_old, 776, 27005, java_packets::HS_INTENT_LOGIN);
    var old_rx: u8[>..] = [];
    tries = 0;
    var old_done = false;
    while !old_done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_old, old_rx, 1024);
        if old_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(old_rx, 0);
            if fok && fn0 + flen <= old_rx.len { old_done = true; }
        }
        if !old_done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(old_rx.len > 0);
    let olen, on0, ook0 = codec::read_i32(old_rx, 0);
    assert(ook0 && on0 + olen == old_rx.len);
    let obody = old_rx[on0..(on0 + olen)];
    let opid, on1, ook1 = codec::read_i32(obody, 0);
    let omsg, _, ook2 = codec::read_string(obody, on1, 512);
    assert(ook1 && ook2 && opid == java_packets::CB_LOGIN_DISCONNECT);
    assert(omsg == "{\"translate\":\"multiplayer.disconnect.incompatible\",\"with\":[\"26.3\"]}");
    assert(jsrv.conns[jsrv.conns.len - 1].state == java_proto::ConnState.Closed);
    net::close(c_old);

    // 3. Transfer intent (3) -> immediate LoginDisconnect transfers_disabled & closed
    let c_tr = net::tcp_connect("127.0.0.1", 27005);
    assert(c_tr >= 0);
    send_handshake_packet(c_tr, 777, 27005, java_packets::HS_INTENT_TRANSFER);
    var tr_rx: u8[>..] = [];
    tries = 0;
    var tr_done = false;
    while !tr_done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_tr, tr_rx, 1024);
        if tr_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(tr_rx, 0);
            if fok && fn0 + flen <= tr_rx.len { tr_done = true; }
        }
        if !tr_done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(tr_rx.len > 0);
    let tlen, tn0, tok0 = codec::read_i32(tr_rx, 0);
    assert(tok0 && tn0 + tlen == tr_rx.len);
    let tbody = tr_rx[tn0..(tn0 + tlen)];
    let tpid, tn1, tok1 = codec::read_i32(tbody, 0);
    let tmsg, _, tok2 = codec::read_string(tbody, tn1, 512);
    assert(tok1 && tok2 && tpid == java_packets::CB_LOGIN_DISCONNECT);
    assert(tmsg == "{\"translate\":\"multiplayer.disconnect.transfers_disabled\"}");
    assert(jsrv.conns[jsrv.conns.len - 1].state == java_proto::ConnState.Closed);
    net::close(c_tr);

    // 4. Invalid Handshake intent (99) -> immediately closed
    let c_inv = net::tcp_connect("127.0.0.1", 27005);
    assert(c_inv >= 0);
    send_handshake_packet(c_inv, 777, 27005, 99);
    tries = 0;
    while tries < 500 && (jsrv.conns.len < 4 || jsrv.conns[jsrv.conns.len - 1].state != java_proto::ConnState.Closed) {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if jsrv.conns.len < 4 || jsrv.conns[jsrv.conns.len - 1].state != java_proto::ConnState.Closed { sleep_ms(1); }
        tries++;
    }
    assert(jsrv.conns[jsrv.conns.len - 1].state == java_proto::ConnState.Closed);
    net::close(c_inv);

    // 5. Premature SB_CFG_FINISH before SB_CFG_KNOWN_PACKS -> CB_CFG_DISCONNECT & Closed (never Play)
    let c_pre = net::tcp_connect("127.0.0.1", 27005);
    assert(c_pre >= 0);
    send_handshake_packet(c_pre, 777, 27005, java_packets::HS_INTENT_LOGIN);
    var ls_pre: u8[>..] = [];
    codec::write_string(ls_pre, "PreFinBot");
    var ls_wire: u8[>..] = [];
    codec::frame_java_packet(ls_wire, java_packets::SB_LOGIN_HELLO, ls_pre);
    assert(net::tcp_send(c_pre, ls_wire) == ls_wire.len);
    var l_rx: u8[>..] = [];
    tries = 0;
    while l_rx.len <= 16 && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_pre, l_rx, 1024);
        if got <= 0 && l_rx.len <= 16 { sleep_ms(1); }
        tries++;
    }
    var ack_w: u8[>..] = [];
    codec::frame_java_packet(ack_w, java_packets::SB_LOGIN_ACK, empty);
    codec::frame_java_packet(ack_w, java_packets::SB_CFG_FINISH, empty);
    assert(net::tcp_send(c_pre, ack_w) == ack_w.len);
    tries = 0;
    while jsrv.conns[jsrv.conns.len - 1].state != java_proto::ConnState.Closed && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if jsrv.conns[jsrv.conns.len - 1].state != java_proto::ConnState.Closed { sleep_ms(1); }
        tries++;
    }
    assert(jsrv.conns[jsrv.conns.len - 1].state == java_proto::ConnState.Closed);
    net::close(c_pre);

    // 6. Decoder bounds: invalid username & handshake intention trailing bytes
    assert(!java_packets::is_valid_java_username(""));
    assert(!java_packets::is_valid_java_username("bad name"));
    assert(!java_packets::is_valid_java_username("this_username_is_too_long"));
    assert(java_packets::is_valid_java_username("Steve_26"));

    java_proto::stop(jsrv);
}

fn test_resourcepack_format_97_1() {
    var mcmeta: u8[>..] = [];
    resourcepack::build_java_pack_mcmeta("Wilderness Bound", 0, mcmeta);
    assert(contains_bytes(mcmeta, "\"pack_format\": 97"));
    assert(contains_bytes(mcmeta, "\"min_format\": [97, 1]"));
    assert(contains_bytes(mcmeta, "\"max_format\": [97, 1]"));
    assert(!contains_bytes(mcmeta, "\"pack_format\": 55"));
}

fn encode_click_payload(out: u8[>..]&, win_id: i32, state_id: i32, slot: i16, button: i8, mode: i32) {
    codec::write_i32(out, win_id);
    codec::write_i32(out, state_id);
    binary::write_i16be(out, slot);
    out.push(button as! u8);
    codec::write_i32(out, mode);
}

fn test_inventory_drag_and_close_cursor_clear() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    let pidx = player::spawn_player(pmgr, "DragTester", version::Edition.Java, 0.0, 4.0, 0.0, 0);
    assert(pidx >= 0);

    var c = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
    };

    // 1. Right-click drag-paint (mode 5, button 4 -> 5x4 -> 6) 4 oak planks across 2x2 crafting grid -> crafting_table
    let planks = item::id_by_name("minecraft:oak_planks");
    let ctable = item::id_by_name("minecraft:crafting_table");
    assert(planks != item::ITEM_AIR && ctable != item::ITEM_AIR);
    c.cursor = item::ItemStack { item_id: planks, count: 4 };

    var p_start: u8[>..] = [];
    encode_click_payload(p_start, 0, c.state_id, -999, 4, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p_start, w, pmgr, perms, drop_store, mobs, containers);
    for sl in 1..5 {
        var p_add: u8[>..] = [];
        encode_click_payload(p_add, 0, c.state_id, sl as i16, 5, 5);
        java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p_add, w, pmgr, perms, drop_store, mobs, containers);
    }
    var p_end: u8[>..] = [];
    encode_click_payload(p_end, 0, c.state_id, -999, 6, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p_end, w, pmgr, perms, drop_store, mobs, containers);

    assert(item::is_empty(c.cursor));
    for gi in 4 {
        assert(c.craft_grid[gi].item_id == planks && c.craft_grid[gi].count == 1);
    }
    let out_prev = crafting::preview_stacks(c.craft_grid[..4], 2, 2);
    assert(out_prev.item_id == ctable && out_prev.count == 1);

    // 2. Left-click drag-paint (mode 5, button 0 -> 1x2 -> 2) 5 planks across inventory slots 36, 37 -> 2 each, 1 left on cursor
    c.cursor = item::ItemStack { item_id: planks, count: 5 };
    var l_start: u8[>..] = [];
    encode_click_payload(l_start, 0, c.state_id, -999, 0, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, l_start, w, pmgr, perms, drop_store, mobs, containers);
    var l_add1: u8[>..] = [];
    encode_click_payload(l_add1, 0, c.state_id, 36, 1, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, l_add1, w, pmgr, perms, drop_store, mobs, containers);
    var l_add2: u8[>..] = [];
    encode_click_payload(l_add2, 0, c.state_id, 37, 1, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, l_add2, w, pmgr, perms, drop_store, mobs, containers);
    var l_end: u8[>..] = [];
    encode_click_payload(l_end, 0, c.state_id, -999, 2, 5);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, l_end, w, pmgr, perms, drop_store, mobs, containers);

    assert(pmgr.players[pidx].inventory[0].item_id == planks && pmgr.players[pidx].inventory[0].count == 2);
    assert(pmgr.players[pidx].inventory[1].item_id == planks && pmgr.players[pidx].inventory[1].count == 2);
    assert(c.cursor.item_id == planks && c.cursor.count == 1);

    // 3. Closing inventory while holding cursor item returns it cleanly and advances state_id for cursor-clear sync
    let prev_sid = c.state_id;
    var cl_body: u8[>..] = [];
    codec::write_i32(cl_body, 0);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLOSE, cl_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(c.cursor));
    assert(!c.drag_active && c.drag_slots.len == 0);
    assert(c.state_id == prev_sid + 1);
    // Total planks returned: 4 (from crafting grid) + 2 + 2 (slots 0,1) + 1 (cursor) = 9
    var total_planks: i32 = 0;
    for si in 36 {
        if pmgr.players[pidx].inventory[si].item_id == planks {
            total_planks += pmgr.players[pidx].inventory[si].count;
        }
    }
    assert(total_planks == 9);

    // 4. Verify Protocol 777 SetCursorItem (ID 98) wire encoding for both empty and non-empty cursor
    var cur_empty: u8[>..] = [];
    java_packets::encode_set_cursor_item(cur_empty, item::empty_stack());
    let l1, n1, ok1 = codec::read_i32(cur_empty, 0);
    let pid1, n2, ok2 = codec::read_i32(cur_empty, n1);
    let cnt1, _, ok3 = codec::read_i32(cur_empty, n1 + n2);
    assert(ok1 && ok2 && ok3 && l1 == 2 && pid1 == java_packets::CB_PLAY_SET_CURSOR_ITEM && cnt1 == 0);

    var cur_full: u8[>..] = [];
    java_packets::encode_set_cursor_item(cur_full, item::ItemStack { item_id: planks, count: 7 });
    let _, fn1, fok1 = codec::read_i32(cur_full, 0);
    let fpid, fn2, fok2 = codec::read_i32(cur_full, fn1);
    let fcnt, fn3, fok3 = codec::read_i32(cur_full, fn1 + fn2);
    let fiid, _, fok4 = codec::read_i32(cur_full, fn1 + fn2 + fn3);
    assert(fok1 && fok2 && fok3 && fok4 && fpid == java_packets::CB_PLAY_SET_CURSOR_ITEM && fcnt == 7 && fiid == planks);
}

fn encode_use_item_on_payload(out: u8[>..]&, x: i32, y: i32, z: i32, face: i32, seq: i32) {
    codec::write_i32(out, 0); // hand = main hand
    binary::write_u64be(out, codec::pack_pos(x, y, z));
    codec::write_i32(out, face);
    binary::write_f32be(out, 0.5);
    binary::write_f32be(out, 0.5);
    binary::write_f32be(out, 0.5);
    out.push(0); // inside = false
    out.push(0); // worldBorderHit = false
    codec::write_i32(out, seq);
}

fn test_use_item_on_resync_and_window_id_increment() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};

    let pidx = player::spawn_player(pmgr, "WinTester", version::Edition.Java, 4.5, 64.0, 2.5, 0);
    assert(pidx >= 0);

    // Place ender_chest, barrel, and shulker_box within reach at y=64 with air at y=65
    let ec_id = blocks::id_by_name("minecraft:ender_chest");
    let br_id = blocks::id_by_name("minecraft:barrel");
    let sb_id = blocks::id_by_name("minecraft:shulker_box");
    assert(ec_id != blocks::AIR && br_id != blocks::AIR && sb_id != blocks::AIR);
    world::set_block(w, 3, 64, 4, ec_id);
    world::set_block(w, 3, 65, 4, blocks::AIR);
    world::set_block(w, 5, 64, 4, br_id);
    world::set_block(w, 5, 65, 4, blocks::AIR);
    world::set_block(w, 7, 64, 4, sb_id);
    world::set_block(w, 7, 65, 4, blocks::AIR);

    // Loopback TCP pair so send_conn writes real wire frames we can decode
    let lfd = net::tcp_listen("127.0.0.1", 39256);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 39256);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 500 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);

    var c = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        player_idx:            pidx,
        entity_id:             pmgr.players[pidx].entity_id,
        compression_threshold: -1,
    };

    // Interact 1: ender_chest (3,64,4) face=1 -> window_id=1 + resync BlockUpdate at (3,64,4) and (3,65,4)
    var p1: u8[>..] = [];
    encode_use_item_on_payload(p1, 3, 64, 4, 1, 1);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p1, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 1 && c.open_window_type == 2 && c.open_is_ender_chest);
    assert(container::find_chest(containers, 3, 64, 4) < 0);

    // Wave 76: clicking into ender chest slot 0 writes to player's personal ender_chest, never world containers.
    let planks = item::id_by_name("minecraft:oak_planks");
    assert(planks != item::ITEM_AIR);
    c.cursor = item::ItemStack { item_id: planks, count: 2 };
    var ck1: u8[>..] = [];
    encode_click_payload(ck1, 1, c.state_id, 0, 0, 0);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, ck1, w, pmgr, perms, drop_store, mobs, containers);
    assert(container::find_chest(containers, 3, 64, 4) < 0);
    assert(pmgr.players[pidx].ender_chest[0].item_id == planks && pmgr.players[pidx].ender_chest[0].count == 2);
    assert(item::is_empty(c.cursor));

    // Interact 2: barrel (5,64,4) face=1 -> window_id=2 + resync BlockUpdate at (5,64,4) and (5,65,4)
    var p2: u8[>..] = [];
    encode_use_item_on_payload(p2, 5, 64, 4, 1, 2);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p2, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 2 && c.open_window_type == 2 && !c.open_is_ender_chest);

    // Verify container_click works with incremented window_id=2
    c.cursor = item::ItemStack { item_id: planks, count: 3 };
    var ck2: u8[>..] = [];
    encode_click_payload(ck2, 2, c.state_id, 0, 0, 0);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, ck2, w, pmgr, perms, drop_store, mobs, containers);
    let bidx = container::find_chest(containers, 5, 64, 4);
    assert(bidx >= 0 && containers.chests[bidx].slots[0].item_id == planks && containers.chests[bidx].slots[0].count == 3);
    assert(item::is_empty(c.cursor));

    // Interact 3: shulker_box (7,64,4) face=1 -> window_id=3 + resync BlockUpdate at (7,64,4) and (7,65,4)
    var p3: u8[>..] = [];
    encode_use_item_on_payload(p3, 7, 64, 4, 1, 3);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p3, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 3 && c.open_window_type == 20);

    // Verify wrap-around at 100 -> 1
    c.next_window_id = 100;
    var p4: u8[>..] = [];
    encode_use_item_on_payload(p4, 3, 64, 4, 1, 4);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p4, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 100 && c.next_window_id == 1);
    var p5: u8[>..] = [];
    encode_use_item_on_payload(p5, 5, 64, 4, 1, 5);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p5, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 1 && c.next_window_id == 2);

    // Drain wire frames and verify OpenScreen window_ids (1, 2, 3, 100, 1) and adjacent BlockUpdate at (3,65,4), (5,65,4), (7,65,4)
    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 500 && rx_idle < 30 {
        let got = net::tcp_recv(cli, rx, 8192);
        if got > 0 {
            rx_idle = 0;
        } else {
            if rx.len > 0 { rx_idle++; }
            sleep_ms(1);
        }
        rx_tries++;
    }
    assert(rx.len > 0);

    var open_wids: i32[>..] = [];
    var saw_adj_3 = false;
    var saw_adj_5 = false;
    var saw_adj_7 = false;
    var pos: i64 = 0;
    while pos < rx.len {
        let plen, vn, ok_len = codec::read_i32(rx, pos);
        assert(ok_len && plen > 0 && pos + vn + plen <= rx.len);
        let body = rx[(pos + vn)..(pos + vn + plen)];
        pos += vn + plen;
        let pid, pn, ok_pid = codec::read_i32(body, 0);
        assert(ok_pid);
        if pid == java_packets::CB_PLAY_OPEN_SCREEN {
            let wid, _, ok_w = codec::read_i32(body, pn);
            assert(ok_w);
            open_wids.push(wid);
        } else if pid == java_packets::CB_PLAY_BLOCK_UPDATE {
            let packed, ok_p = binary::read_u64be(body, pn);
            let st, _, ok_s = codec::read_i32(body, pn + 8);
            assert(ok_p && ok_s);
            let ux, uy, uz = codec::unpack_pos(packed);
            if ux == 3 && uy == 65 && uz == 4 && st == 0 { saw_adj_3 = true; }
            if ux == 5 && uy == 65 && uz == 4 && st == 0 { saw_adj_5 = true; }
            if ux == 7 && uy == 65 && uz == 4 && st == 0 { saw_adj_7 = true; }
        }
    }
    assert(open_wids.len == 5);
    assert(open_wids[0] == 1 && open_wids[1] == 2 && open_wids[2] == 3 && open_wids[3] == 100 && open_wids[4] == 1);
    assert(saw_adj_3 && saw_adj_5 && saw_adj_7);

    net::close(cli);
    net::close(srv_fd);
    net::close(lfd);
}

fn send_compressed_frame_and_expect_disconnect(port: i32, data_len: i32, payload: const u8[:]) {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};

    let p1 = player::spawn_player(pmgr, "ZlibPeer", version::Edition.Java, 0.5, 4.0, 0.5, 1);
    assert(p1 >= 0);

    let lfd = net::tcp_listen("127.0.0.1", port);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", port);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 500 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);
    jsrv.listen_fd = lfd;

    var c = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        username:              "ZlibPeer",
        player_idx:            p1,
        entity_id:             pmgr.players[p1].entity_id,
        compression_threshold: 256,
    };
    jsrv.conns.push(c);

    var frame: u8[>..] = [];
    codec::write_i32(frame, data_len);
    frame.append(payload);

    var wire: u8[>..] = [];
    codec::write_i32(wire, frame.len as i32);
    wire.append(frame);

    let sent = net::tcp_send(cli, wire);
    assert(sent == wire.len);

    var poll_tries = 0;
    while poll_tries < 50 && jsrv.conns[0].fd >= 0 {
        sleep_ms(2);
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        poll_tries++;
    }
    assert(jsrv.conns[0].fd < 0);
    assert(jsrv.conns[0].state == java_proto::ConnState.Closed);

    net::close(cli);
    net::close(lfd);
}

fn test_java_compression_decoder_security_limits() {
    // 1. Oversized data_len > MAXIMUM_UNCOMPRESSED_LENGTH (8388608) must disconnect immediately.
    var dummy_zlib: u8[>..] = [];
    assert(net::zlib_compress([0x00, 0x01, 0x02, 0x03], dummy_zlib));
    send_compressed_frame_and_expect_disconnect(27152, 8388609, dummy_zlib);

    // 2. Below-threshold 0 < data_len < compression_threshold (256) must disconnect immediately.
    var small_plain: u8[>..] = [0x00, 1, 2, 3, 4, 5, 6, 7, 8, 9];
    var small_zlib:  u8[>..] = [];
    assert(net::zlib_compress(small_plain, small_zlib));
    send_compressed_frame_and_expect_disconnect(27153, 10, small_zlib);

    // 3. Decompressed length mismatch (data_len = 300 >= 256, actual decompressed len = 4) must disconnect.
    send_compressed_frame_and_expect_disconnect(27154, 300, dummy_zlib);

    // 4. Malformed zlib stream (data_len = 300 >= 256, corrupt bytes) must disconnect.
    send_compressed_frame_and_expect_disconnect(27155, 300, [0xFF, 0xFE, 0xFD, 0xFC, 0xFB, 0xFA, 0x01, 0x02]);
}

fn test_java_shift_click_quick_move_and_double_click() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 77);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    let pidx = player::spawn_player(pmgr, "QuickMoveTester", version::Edition.Java, 0.0, 4.0, 0.0, 0);
    assert(pidx >= 0);

    var c = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
    };

    let dirt = item::id_by_name("minecraft:dirt");
    let planks = item::id_by_name("minecraft:oak_planks");
    let stick = item::id_by_name("minecraft:stick");
    let helmet = item::id_by_name("minecraft:iron_helmet");
    let raw_iron = item::ITEM_RAW_IRON;
    let coal = item::ITEM_COAL;

    // 1. Player inventory: Main (Java 9 = inv[9]) -> Hotbar (Java 36 = inv[0]), stacking first
    pmgr.players[pidx].inventory[2] = item::ItemStack { item_id: dirt, count: 10 };
    pmgr.players[pidx].inventory[9] = item::ItemStack { item_id: dirt, count: 5 };
    var p1: u8[>..] = [];
    encode_click_payload(p1, 0, c.state_id, 9, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p1, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[9]));
    assert(pmgr.players[pidx].inventory[2].item_id == dirt && pmgr.players[pidx].inventory[2].count == 15);

    // 2. Player inventory: Hotbar (Java 38 = inv[2]) -> Main (Java 9 = inv[9])
    var p2: u8[>..] = [];
    encode_click_payload(p2, 0, c.state_id, 38, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p2, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[2]));
    assert(pmgr.players[pidx].inventory[9].item_id == dirt && pmgr.players[pidx].inventory[9].count == 15);

    // 3. Armor equip from Main (Java 10 = inv[10]) -> Helmet slot (Java 5 = inv[39])
    pmgr.players[pidx].inventory[10] = item::ItemStack { item_id: helmet, count: 1 };
    var p3: u8[>..] = [];
    encode_click_payload(p3, 0, c.state_id, 10, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p3, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[10]));
    assert(pmgr.players[pidx].inventory[player::SLOT_HELMET].item_id == helmet);

    // 4. Armor unequip (Java 5 = inv[39]) -> Main (first empty inv[10]), NOT hotbar
    var p4: u8[>..] = [];
    encode_click_payload(p4, 0, c.state_id, 5, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p4, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[player::SLOT_HELMET]));
    assert(pmgr.players[pidx].inventory[10].item_id == helmet);

    // 5. Reject placing dirt into helmet slot (Java 5)
    c.cursor = item::ItemStack { item_id: dirt, count: 1 };
    var p5: u8[>..] = [];
    encode_click_payload(p5, 0, c.state_id, 5, 0, 0);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p5, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[player::SLOT_HELMET]));
    assert(c.cursor.item_id == dirt && c.cursor.count == 1);
    c.cursor = item::empty_stack();

    // 6. Crafting output (Java 0) -> Hotbar reversed (Java 44 = inv[8])
    c.craft_grid[0] = item::ItemStack { item_id: planks, count: 1 };
    c.craft_grid[2] = item::ItemStack { item_id: planks, count: 1 };
    var p6: u8[>..] = [];
    encode_click_payload(p6, 0, c.state_id, 0, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p6, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[pidx].inventory[8].item_id == stick && pmgr.players[pidx].inventory[8].count == 4);

    // 7. Double-click PICKUP_ALL (mode 6) gathers matching dirt stacks onto cursor
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: dirt, count: 10 };
    c.cursor = item::ItemStack { item_id: dirt, count: 5 };
    var p7: u8[>..] = [];
    encode_click_payload(p7, 0, c.state_id, 36, 0, 6);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p7, w, pmgr, perms, drop_store, mobs, containers);
    assert(c.cursor.item_id == dirt && c.cursor.count == 30);
    assert(item::is_empty(pmgr.players[pidx].inventory[0]) && item::is_empty(pmgr.players[pidx].inventory[9]));
    c.cursor = item::empty_stack();

    // 8. Chest (win_id=1, type=2): chest slot 0 -> player hotbar reversed (inv[7], since inv[8] has sticks)
    world::set_block(w, 1, 4, 1, blocks::CHEST);
    c.open_window_id = 1;
    c.open_window_type = 2;
    c.open_bx = 1;
    c.open_by = 4;
    c.open_bz = 1;
    let cidx = container::ensure_chest(containers, 1, 4, 1);
    containers.chests[cidx].slots[0] = item::ItemStack { item_id: dirt, count: 12 };
    var p8: u8[>..] = [];
    encode_click_payload(p8, 1, c.state_id, 0, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p8, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(containers.chests[cidx].slots[0]));
    assert(pmgr.players[pidx].inventory[7].item_id == dirt && pmgr.players[pidx].inventory[7].count == 12);

    // 9. Chest: player slot (Java 61 = inv[7]) -> chest stacks into existing dirt slot 3 first
    containers.chests[cidx].slots[3] = item::ItemStack { item_id: dirt, count: 10 };
    var p9: u8[>..] = [];
    encode_click_payload(p9, 1, c.state_id, 61, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p9, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[7]));
    assert(containers.chests[cidx].slots[3].item_id == dirt && containers.chests[cidx].slots[3].count == 22);

    // 10. Crafting Table (win_id=2, type=12): Vanilla 26.3 CraftingMenu.quickMoveStack moves
    //     player inv/hotbar (10..45) into 3x3 crafting grid (1..9) first; falls back to hotbar <-> main when grid is full.
    world::set_block(w, 1, 4, 1, blocks::CRAFTING_TABLE);
    c.open_window_id = 2;
    c.open_window_type = 12;
    for gi in 9 { c.craft_grid[gi] = item::empty_stack(); }
    var p10: u8[>..] = [];
    encode_click_payload(p10, 2, c.state_id, 45, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p10, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(c.cursor));
    assert(item::is_empty(pmgr.players[pidx].inventory[8]));
    assert(c.craft_grid[0].item_id == stick && c.craft_grid[0].count == 4);
    // Shift-click back out of crafting grid slot 1 -> main (inv[9]), clearing craft_grid[0] (no duplication)
    var p10b: u8[>..] = [];
    encode_click_payload(p10b, 2, c.state_id, 1, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p10b, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(c.craft_grid[0]));
    assert(pmgr.players[pidx].inventory[9].item_id == stick && pmgr.players[pidx].inventory[9].count == 4);

    // 11. Furnace (win_id=3, type=14): smeltable -> input (0), fuel -> fuel (1)
    world::set_block(w, 2, 4, 2, blocks::FURNACE);
    c.open_window_id = 3;
    c.open_window_type = 14;
    c.open_bx = 2;
    c.open_by = 4;
    c.open_bz = 2;
    let fidx = container::ensure_furnace(containers, 2, 4, 2);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: raw_iron, count: 4 };
    pmgr.players[pidx].inventory[1] = item::ItemStack { item_id: coal, count: 2 };
    var p11a: u8[>..] = [];
    encode_click_payload(p11a, 3, c.state_id, 30, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p11a, w, pmgr, perms, drop_store, mobs, containers);
    var p11b: u8[>..] = [];
    encode_click_payload(p11b, 3, c.state_id, 31, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p11b, w, pmgr, perms, drop_store, mobs, containers);
    assert(containers.furnaces[fidx].input.item_id == raw_iron && containers.furnaces[fidx].input.count == 4);
    assert(containers.furnaces[fidx].fuel.item_id == coal && containers.furnaces[fidx].fuel.count == 2);
}

fn test_contact_delta_movement_and_t1_motion_sync() {
    let ground_vy = player::java_ground_motion_y();
    assert(abs(ground_vy - (-0.0784000015258789)) < 1e-15);
    var w = world::World { seed: 77 };
    world::set_block(w, 0, 99, 0, blocks::STONE);
    world::set_block(w, 0, 100, 0, blocks::AIR);
    world::set_block(w, 2, 99, 0, blocks::STONE);
    world::set_block(w, 2, 100, 0, blocks::AIR);
    var pmgr = player::Manager {};
    let vidx = player::spawn_player(pmgr, "DiffBot", version::Edition.Java, 0.5, 100.0, 0.5, 0);
    let oidx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 2.5, 100.0, 0.5, 0);
    assert(pmgr.players[vidx].motion_y == ground_vy);
    assert(pmgr.players[oidx].motion_y == ground_vy);
    let dry_env = player::tick_player_motion_and_environment(pmgr.players[vidx], w);
    assert(dry_env.damage == 0.0 && pmgr.players[vidx].motion_y == ground_vy);
    world::set_block(w, 0, 99, 0, blocks::MAGMA_BLOCK);
    pmgr.players[vidx].invuln_ticks = 0;
    let magma_env = player::tick_player_motion_and_environment(pmgr.players[vidx], w);
    assert(magma_env.damage == 1.0 && magma_env.damage_cause == "hotFloor");
    assert(pmgr.players[vidx].motion_y == ground_vy);
    world::set_block(w, 0, 99, 0, blocks::STONE);
    world::set_block(w, 0, 100, 0, blocks::LAVA);
    pmgr.players[vidx].invuln_ticks = 0;
    pmgr.players[vidx].lava_tick_cooldown = 0;
    let lava_env = player::tick_player_motion_and_environment(pmgr.players[vidx], w);
    assert(lava_env.damage == 4.0 && lava_env.damage_cause == "lava");
    assert(pmgr.players[vidx].motion_y == -0.02);
    let lfd = net::tcp_listen("127.0.0.1", 39271);
    assert(lfd >= 0);
    let owner_cli = net::tcp_connect("127.0.0.1", 39271);
    assert(owner_cli >= 0);
    var owner_srv: i64 = -1;
    var tries:     i32 = 0;
    while owner_srv < 0 && tries < 500 { owner_srv = net::tcp_accept(lfd); if owner_srv < 0 { sleep_ms(1); } tries++; }
    assert(owner_srv >= 0);
    let obs_cli = net::tcp_connect("127.0.0.1", 39271);
    assert(obs_cli >= 0);
    var obs_srv: i64 = -1;
    tries = 0;
    while obs_srv < 0 && tries < 500 { obs_srv = net::tcp_accept(lfd); if obs_srv < 0 { sleep_ms(1); } tries++; }
    assert(obs_srv >= 0);
    var jsrv = java_proto::Server {};
    let veid = pmgr.players[vidx].entity_id;
    jsrv.conns.push(java_proto::JavaConn { fd: owner_srv, state: java_proto::ConnState.Play, player_idx: vidx, entity_id: veid, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: obs_srv, state: java_proto::ConnState.Play, player_idx: oidx, entity_id: pmgr.players[oidx].entity_id, compression_threshold: -1 });
    java_proto::queue_player_motion(jsrv, veid, 0.0, ground_vy, 0.0, true);
    assert(jsrv.pending_motion.len == 1);
    java_proto::flush_player_motion(jsrv);
    assert(jsrv.pending_motion.len == 0 && jsrv.conns[0].tracked_motion[1] == ground_vy);
    var owner_rx: u8[>..] = [];
    var obs_rx:   u8[>..] = [];
    var idle:     i32     = 0;
    tries = 0;
    while tries < 500 && idle < 30 {
        let g1 = net::tcp_recv(owner_cli, owner_rx, 1024);
        let g2 = net::tcp_recv(obs_cli, obs_rx, 1024);
        if g1 > 0 || g2 > 0 {
            idle = 0;
        } else {
            if owner_rx.len > 0 && obs_rx.len > 0 { idle++; }
            sleep_ms(1);
        }
        tries++;
    }
    let want_magma_body: u8[6] = [0xf9, 0xff, 0x7f, 0xfe, 0xeb, 0xed];
    assert(owner_rx.len == obs_rx.len && owner_rx.len >= 9);
    let mlen, mvn, mok = codec::read_i32(obs_rx, 0);
    assert(mok && mvn + mlen == obs_rx.len);
    let mpid, mpn, mpok = codec::read_i32(obs_rx, mvn);
    assert(mpok && mpid == java_packets::CB_PLAY_SET_ENTITY_MOTION);
    let meid, men, meok = codec::read_i32(obs_rx, mvn + mpn);
    assert(meok && meid == veid);
    let mbody = obs_rx[mvn + mpn + men..];
    assert(mbody.len == 6);
    for i in 6 { assert(mbody[i] == want_magma_body[i] && owner_rx[mvn + mpn + men + i] == want_magma_body[i]); }
    owner_rx.clear();
    obs_rx.clear();
    java_proto::queue_player_motion(jsrv, veid, 0.0, -0.02, 0.0, true);
    java_proto::flush_player_motion(jsrv);
    assert(jsrv.conns[0].tracked_motion[1] == -0.02);
    idle = 0;
    tries = 0;
    while tries < 500 && idle < 30 {
        let g1 = net::tcp_recv(owner_cli, owner_rx, 1024);
        let g2 = net::tcp_recv(obs_cli, obs_rx, 1024);
        if g1 > 0 || g2 > 0 {
            idle = 0;
        } else {
            if owner_rx.len > 0 && obs_rx.len > 0 { idle++; }
            sleep_ms(1);
        }
        tries++;
    }
    let want_lava_body: u8[6] = [0xf9, 0xff, 0x7f, 0xfe, 0xfa, 0xdd];
    let llen, lvn, lok = codec::read_i32(obs_rx, 0);
    assert(lok && lvn + llen == obs_rx.len);
    let lpid, lpn, lpok = codec::read_i32(obs_rx, lvn);
    assert(lpok && lpid == java_packets::CB_PLAY_SET_ENTITY_MOTION);
    let leid, len, leok = codec::read_i32(obs_rx, lvn + lpn);
    assert(leok && leid == veid);
    let lbody = obs_rx[lvn + lpn + len..];
    assert(lbody.len == 6);
    for i in 6 { assert(lbody[i] == want_lava_body[i] && owner_rx[lvn + lpn + len + i] == want_lava_body[i]); }
    net::close(owner_cli); net::close(obs_cli); net::close(owner_srv); net::close(obs_srv); net::close(lfd);
}

fn collect_packet_ids(wire: const u8[:], ids: i32[>..]&) {
    var pos: i64 = 0;
    while pos < wire.len {
        let plen, vn, ok_len = codec::read_i32(wire, pos);
        assert(ok_len && plen > 0 && pos + vn + plen <= wire.len);
        let body = wire[(pos + vn)..(pos + vn + plen)];
        let pid, _, ok_pid = codec::read_i32(body, 0);
        assert(ok_pid);
        ids.push(pid);
        pos += vn + plen;
    }
}

fn test_java_26_3_bundle_delimiters_and_entity_spawns() {
    // 1. Standalone bundle_delimiter is ID 0 with empty body (length=1, pid=0)
    var bd: u8[>..] = [];
    java_packets::encode_bundle_delimiter(bd);
    assert(bd.len == 2 && bd[0] == 1 && bd[1] == 0);

    // 2. Dropped item spawn is wrapped in bundle_delimiter + add_entity + set_entity_data + bundle_delimiter
    var item_wire: u8[>..] = [];
    java_packets::encode_spawn_item_entity(item_wire, 501, 1.5, 64.0, 2.5, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 3 });
    var item_ids: i32[>..] = [];
    collect_packet_ids(item_wire, item_ids);
    assert(item_ids.len == 4);
    assert(item_ids[0] == 0 && item_ids[1] == java_packets::CB_PLAY_SPAWN_ENTITY && item_ids[2] == java_packets::CB_PLAY_ENTITY_META && item_ids[3] == 0);

    // 3. Primed TNT spawn is wrapped in bundle_delimiter + add_entity + set_entity_data + bundle_delimiter
    var tnt_wire: u8[>..] = [];
    java_packets::encode_spawn_tnt(tnt_wire, 502, 4.5, 64.0, 4.5, 80);
    var tnt_ids: i32[>..] = [];
    collect_packet_ids(tnt_wire, tnt_ids);
    assert(tnt_ids.len == 4);
    assert(tnt_ids[0] == 0 && tnt_ids[1] == java_packets::CB_PLAY_SPAWN_ENTITY && tnt_ids[2] == java_packets::CB_PLAY_ENTITY_META && tnt_ids[3] == 0);

    // 4. Remote player spawn bundle + equip bundle
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BundleBot", version::Edition.Java, 1.5, 64.0, 1.5, 1);
    assert(pidx >= 0);
    var p_wire: u8[>..] = [];
    java_packets::encode_spawn_player_bundle(p_wire, pmgr.players[pidx]);
    var p_ids: i32[>..] = [];
    collect_packet_ids(p_wire, p_ids);
    assert(p_ids.len == 4);
    assert(p_ids[0] == 0 && p_ids[1] == java_packets::CB_PLAY_SPAWN_ENTITY && p_ids[2] == java_packets::CB_PLAY_ENTITY_META && p_ids[3] == 0);

    var pe_wire: u8[>..] = [];
    java_packets::encode_spawn_player_equip_bundle(pe_wire, pmgr.players[pidx], item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    var pe_ids: i32[>..] = [];
    collect_packet_ids(pe_wire, pe_ids);
    assert(pe_ids.len == 5);
    assert(pe_ids[0] == 0 && pe_ids[1] == java_packets::CB_PLAY_SPAWN_ENTITY && pe_ids[2] == java_packets::CB_PLAY_ENTITY_META && pe_ids[3] == java_packets::CB_PLAY_SET_EQUIPMENT && pe_ids[4] == 0);
}

fn test_java_26_3_player_info_update_masks() {
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "InfoBot", version::Edition.Java, 0.0, 64.0, 0.0, 1);
    assert(pidx >= 0);

    // 1. encode_player_info_add emits Vanilla 26.3 full 0xFF bitmask with exact field layout and 0 trailing bytes
    var pkt: u8[>..] = [];
    java_packets::encode_player_info_add(pkt, pmgr.players[pidx]);
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && n0 + plen == pkt.len);
    let body = pkt[n0..(n0 + plen)];
    let pid, n1, ok1 = codec::read_i32(body, 0);
    assert(ok1 && pid == java_packets::CB_PLAY_PLAYER_INFO_ADD);
    var off: i64 = n1;
    assert(body[off] == 0xFF);
    off += 1;
    let cnt, nc, okc = codec::read_i32(body, off);
    assert(okc && cnt == 1);
    off += nc + 16; // skip UUID
    let uname, nu, oku = codec::read_string(body, off, 16);
    assert(oku && uname == "InfoBot");
    off += nu;
    let props, np, okp = codec::read_i32(body, off);
    assert(okp && props == 0);
    off += np;
    assert(body[off] == 0); // 0x02 InitChat = false
    off += 1;
    let gm, ngm, okgm = codec::read_i32(body, off);
    assert(okgm && gm == 1); // 0x04 UpdateGameMode = 1
    off += ngm;
    assert(body[off] == 1); // 0x08 UpdateListed = true
    off += 1;
    let lat, nlat, oklat = codec::read_i32(body, off);
    assert(oklat && lat == 20); // 0x10 UpdateLatency = 20
    off += nlat;
    assert(body[off] == 0); // 0x20 UpdateDisplayName = false
    off += 1;
    let ord, nord, okord = codec::read_i32(body, off);
    assert(okord && ord == 0); // 0x40 UpdateListOrder = 0
    off += nord;
    assert(body[off] == 1 && off + 1 == body.len); // 0x80 UpdateHat = true, 0 trailing bytes

    // 2. Single-action UpdateGameMode (0x04), UpdateListed (0x08), UpdateLatency (0x10)
    var gmp: u8[>..] = [];
    java_packets::encode_player_info_gamemode(gmp, pmgr.players[pidx].uuid, 0);
    let gl, gn0, gok0 = codec::read_i32(gmp, 0);
    assert(gok0 && gn0 + gl == gmp.len);
    let gb = gmp[gn0..(gn0 + gl)];
    let gpid, gn1, gok1 = codec::read_i32(gb, 0);
    assert(gok1 && gpid == java_packets::CB_PLAY_PLAYER_INFO_ADD && gb[gn1] == 0x04);

    var lp: u8[>..] = [];
    java_packets::encode_player_info_listed(lp, pmgr.players[pidx].uuid, false);
    let ll, ln0, lok0 = codec::read_i32(lp, 0);
    assert(lok0 && ln0 + ll == lp.len);
    let lb = lp[ln0..(ln0 + ll)];
    let lpid, ln1, lok1 = codec::read_i32(lb, 0);
    assert(lok1 && lpid == java_packets::CB_PLAY_PLAYER_INFO_ADD && lb[ln1] == 0x08);

    var latp: u8[>..] = [];
    java_packets::encode_player_info_latency(latp, pmgr.players[pidx].uuid, 42);
    let pl2, pn0, pok0 = codec::read_i32(latp, 0);
    assert(pok0 && pn0 + pl2 == latp.len);
    let pb2 = latp[pn0..(pn0 + pl2)];
    let ppid, pn1, pok1 = codec::read_i32(pb2, 0);
    assert(pok1 && ppid == java_packets::CB_PLAY_PLAYER_INFO_ADD && pb2[pn1] == 0x10);
}

fn test_java_26_3_world_clocks_set_time() {
    // 1. Exact wire match against Vanilla 26.3 login SetTime capture:
    // gameTime=3, 2 clocks: (0=overworld, totalTicks=3, partial=0.0, rate=1.0), (1=the_end, totalTicks=3, partial=0.0, rate=1.0)
    var pkt: u8[>..] = [];
    java_packets::encode_update_time(pkt, 3, 3, true);
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && n0 + plen == pkt.len);
    let body = pkt[n0..(n0 + plen)];
    let pid, n1, ok1 = codec::read_i32(body, 0);
    assert(ok1 && pid == java_packets::CB_PLAY_UPDATE_TIME);
    let expected: u8[29] = [
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, // gameTime = 3
        0x02,                                           // clock_count = 2
        0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x3F, 0x80, 0x00, 0x00, // overworld (0)
        0x01, 0x03, 0x00, 0x00, 0x00, 0x00, 0x3F, 0x80, 0x00, 0x00, // the_end (1)
    ];
    assert(body[n1..] == expected);

    // 2. Frozen clock emits rate = 0.0 for both clocks
    var fpkt: u8[>..] = [];
    java_packets::encode_update_time(fpkt, 10, 6000, false);
    let flen, fn0, fok0 = codec::read_i32(fpkt, 0);
    assert(fok0 && fn0 + flen == fpkt.len);
    let fbody = fpkt[fn0..(fn0 + flen)];
    let fpid, fn1, fok1 = codec::read_i32(fbody, 0);
    assert(fok1 && fpid == java_packets::CB_PLAY_UPDATE_TIME);
    let fcnt, fn2, fok2 = codec::read_i32(fbody, fn1 + 8);
    assert(fok2 && fcnt == 2);
    let _ = fn2;

    // 3. Game-time-only update emits clock_count = 0 (exact Vanilla 26.3 periodic tick format)
    var gpkt: u8[>..] = [];
    java_packets::encode_update_time_game_only(gpkt, 9);
    let glen, gn0, gok0 = codec::read_i32(gpkt, 0);
    assert(gok0 && gn0 + glen == gpkt.len);
    let gbody = gpkt[gn0..(gn0 + glen)];
    let gpid, gn1, gok1 = codec::read_i32(gbody, 0);
    assert(gok1 && gpid == java_packets::CB_PLAY_UPDATE_TIME);
    let gexp: u8[9] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x09, 0x00];
    assert(gbody[gn1..] == gexp);
}

fn test_java_26_3_chunk_batching_and_received_ack() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    let _ = world::ensure_chunk(w, 0, 0);
    var pmgr = player::Manager {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    let pidx = player::spawn_player(pmgr, "ChunkBot", version::Edition.Java, 0.5, 4.0, 0.5, 1);
    assert(pidx >= 0);

    // Loopback TCP pair on S8-2 port range (27150)
    let lfd = net::tcp_listen("127.0.0.1", 27150);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27150);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 500 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);

    var c = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        player_idx:            pidx,
        entity_id:             pmgr.players[pidx].entity_id,
        compression_threshold: -1,
    };
    c.loaded_chunks.push(java_proto::pack_chunk_key(0, 0));

    // 1. SB_PLAY_CHUNK_BATCH_RECEIVED (ID 11) with 25.0f -> recorded & clamped
    var ack_payload: u8[>..] = [];
    binary::write_f32be(ack_payload, 25.0);
    assert(java_proto::handle_play_world(jsrv, c, 11, ack_payload, w, pmgr, drop_store, containers));
    assert(java_proto::desired_chunks_for_fd(srv_fd, 4) == 25);

    // 2. Out-of-range / excessive value clamped to 64
    var big_payload: u8[>..] = [];
    binary::write_f32be(big_payload, 500.0);
    assert(java_proto::handle_play_world(jsrv, c, 11, big_payload, w, pmgr, drop_store, containers));
    assert(java_proto::desired_chunks_for_fd(srv_fd, 4) == 64);

    // 3. broadcast_chunk_update MUST wrap level_chunk_with_light in chunk_batch_start (12) .. chunk_batch_finished (11)
    jsrv.conns.push(c);
    java_proto::broadcast_chunk_update(jsrv, w, 0, 0);

    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 500 && rx_idle < 30 {
        let got = net::tcp_recv(cli, rx, 16384);
        if got > 0 {
            rx_idle = 0;
        } else {
            if rx.len > 0 { rx_idle++; }
            sleep_ms(1);
        }
        rx_tries++;
    }
    var ids: i32[>..] = [];
    collect_packet_ids(rx, ids);
    assert(ids.len == 3);
    assert(ids[0] == java_packets::CB_PLAY_CHUNK_BATCH_START);
    assert(ids[1] == java_packets::CB_PLAY_CHUNK_DATA);
    assert(ids[2] == java_packets::CB_PLAY_CHUNK_BATCH_FIN);

    net::close(cli);
    net::close(srv_fd);
    net::close(lfd);
}

fn test_java_26_3_gamemode_player_info_and_respawn_bundles() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};

    let p1 = player::spawn_player(pmgr, "OpPlayer", version::Edition.Java, 0.5, 4.0, 0.5, 1);
    let p2 = player::spawn_player(pmgr, "TargetBot", version::Edition.Java, 2.5, 4.0, 2.5, 1);
    assert(p1 >= 0 && p2 >= 0);
    permission::set_op_level(perms, "OpPlayer", 4);

    // Loopback TCP pair on port 27151 for TargetBot observer
    let lfd = net::tcp_listen("127.0.0.1", 27151);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27151);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 500 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);

    var c1 = java_proto::JavaConn {
        fd:                    -1,
        state:                 java_proto::ConnState.Play,
        username:              "OpPlayer",
        player_idx:            p1,
        entity_id:             pmgr.players[p1].entity_id,
        compression_threshold: -1,
    };
    var c2 = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        username:              "TargetBot",
        player_idx:            p2,
        entity_id:             pmgr.players[p2].entity_id,
        compression_threshold: -1,
    };
    jsrv.conns.push(c2);

    // 1. /gamemode survival TargetBot -> TargetBot receives game_event(3), player_abilities, AND player_info_update(0x04)
    var cmd_body: u8[>..] = [];
    codec::write_string(cmd_body, "gamemode survival TargetBot");
    java_proto::handle_play_actions(jsrv, c1, java_packets::SB_PLAY_CHAT_CMD, cmd_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[p2].gamemode == 0);

    // 2. Kill OpPlayer & trigger respawn -> TargetBot receives remove_entities + bundled spawn (0, 1, 101, 104, 0)
    pmgr.players[p1].alive = false;
    pmgr.players[p1].health = 0.0;
    var resp_body: u8[>..] = [];
    codec::write_i32(resp_body, 0);
    java_proto::handle_play_actions(jsrv, c1, java_packets::SB_PLAY_CLIENT_CMD, resp_body, w, pmgr, perms, drop_store, mobs, containers);
    for _ in 2 {
        jsrv.tick_count++;
        if c1.respawn_tick >= 0 {
            java_proto::sync_player_respawn(jsrv, c1, pmgr, mobs, drop_store);
        }
    }

    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 500 && rx_idle < 30 {
        let got = net::tcp_recv(cli, rx, 16384);
        if got > 0 {
            rx_idle = 0;
        } else {
            if rx.len > 0 { rx_idle++; }
            sleep_ms(1);
        }
        rx_tries++;
    }
    var ids: i32[>..] = [];
    collect_packet_ids(rx, ids);
    var saw_pinfo = false;
    var bundle_count: i32 = 0;
    for id in ids {
        if id == java_packets::CB_PLAY_PLAYER_INFO_ADD { saw_pinfo = true; }
        if id == 0 { bundle_count++; }
    }
    assert(saw_pinfo);
    assert(bundle_count == 2); // opening + closing bundle_delimiter around respawn re-tracking

    net::close(cli);
    net::close(srv_fd);
    net::close(lfd);
}

fn test_java_26_3_commands_damage_and_execute_redirects() {
    var pkt: u8[>..] = [];
    java_packets::encode_commands_for_level(pkt, 4);
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && n0 + plen == pkt.len);
    let pid, n1, ok1 = codec::read_i32(pkt, n0);
    assert(ok1 && pid == java_packets::CB_PLAY_COMMANDS);

    var pos = n0 + n1;
    let node_count, nc_n, ok_nc = codec::read_i32(pkt, pos);
    assert(ok_nc && node_count > 100);
    pos += nc_n;

    var node_flags:            u8[>..]  = [];
    var node_redir:            i32[>..] = [];
    var node_parser:           i32[>..] = [];
    var node_str_type:         i32[>..] = [];
    var node_child_off:        i32[>..] = [];
    var node_child_cnt:        i32[>..] = [];
    var all_children:          i32[>..] = [];
    var batch1_roots:          i32[>..] = [];
    var title_root_idx:        i32      = -1;
    var version_root_idx:      i32      = -1;
    var unpublish_root_idx:    i32      = -1;
    var spread_root_idx:       i32      = -1;
    var loot_root_idx:         i32      = -1;
    var transfer_root_idx:     i32      = -1;
    var debug_root_idx:        i32      = -1;
    var jfr_root_idx:          i32      = -1;
    var publish_root_idx:      i32      = -1;
    var stopwatch_root_idx:    i32      = -1;
    var root_children:         i32[>..] = [];
    var exec_children:         i32[>..] = [];
    var ret_children:          i32[>..] = [];
    var playsound_children:    i32[>..] = [];
    var summon_children:       i32[>..] = [];
    var time_sub_children:     i32[>..] = [];
    var time_arg_children:     i32[>..] = [];
    var weather_sub_kids:      i32[>..] = [];
    var weather_arg_kids:      i32[>..] = [];
    var wb_sub_children:       i32[>..] = [];
    var wb_dist_children:      i32[>..] = [];
    var fl_sub_children:       i32[>..] = [];
    var fl_col_children:       i32[>..] = [];
    var damage_idx:            i32      = -1;
    var execute_idx:           i32      = -1;
    var ret_idx:               i32      = -1;
    var exec_run_idx:          i32      = -1;
    var damage_amt_ok:         bool     = false;
    var damage_res_ok:         bool     = false;
    var return_run_ok:         bool     = false;
    var playsound_sugg_ok:     bool     = false;
    var summon_sugg_ok:        bool     = false;
    var time_parser_ok:        i32      = 0;
    var weather_parser_ok:     bool     = false;
    var wb_double_ok:          i32      = 0;
    var fl_col_pos_ok:         i32      = 0;
    var exec_mod_redirs:       i32      = 0;
    var batch2_roots:          i32[>..] = [];
    var fetchprofile_root_idx: i32      = -1;

    for i in node_count {
        assert(pos < pkt.len);
        let fl = pkt[pos];
        pos++;
        node_flags.push(fl);

        let cc, cc_n, ok_cc = codec::read_i32(pkt, pos);
        assert(ok_cc && cc >= 0 && cc <= 128);
        pos += cc_n;
        var this_children: i32[>..] = [];
        node_child_off.push(all_children.len as i32);
        node_child_cnt.push(cc);
        for _ in cc {
            let ch, ch_n, ok_ch = codec::read_i32(pkt, pos);
            assert(ok_ch && ch >= 0 && ch < node_count);
            pos += ch_n;
            this_children.push(ch);
            all_children.push(ch);
            if i == 0 { root_children.push(ch); }
        }

        var redir: i32 = -1;
        if (fl & 0x08) != 0 {
            let rd, rd_n, ok_rd = codec::read_i32(pkt, pos);
            assert(ok_rd && rd >= 0 && rd < node_count);
            pos += rd_n;
            redir = rd;
        }
        node_redir.push(redir);
        var this_parser:   i32 = -1;
        var this_str_type: i32 = -1;

        let ntype = fl & 0x03;
        if ntype == 1 {
            let nm, nm_n, ok_nm = codec::read_string(pkt, pos, 256);
            assert(ok_nm);
            pos += nm_n;
            for rc in root_children {
                if rc == i && nm == "damage" { damage_idx = i; }
                if rc == i && nm == "execute" {
                    execute_idx = i;
                    for tc in this_children { exec_children.push(tc); }
                }
                if rc == i && nm == "return" {
                    ret_idx = i;
                    for tc in this_children { ret_children.push(tc); }
                }
                if rc == i && nm == "playsound" {
                    for tc in this_children { playsound_children.push(tc); }
                }
                if rc == i && nm == "summon" {
                    for tc in this_children { summon_children.push(tc); }
                }
                if rc == i && nm == "time" {
                    for tc in this_children { time_sub_children.push(tc); }
                }
                if rc == i && nm == "weather" {
                    for tc in this_children { weather_sub_kids.push(tc); }
                }
                if rc == i && nm == "worldborder" {
                    for tc in this_children { wb_sub_children.push(tc); }
                }
                if rc == i && nm == "forceload" {
                    for tc in this_children { fl_sub_children.push(tc); }
                }
                if rc == i && nm == "spreadplayers" { spread_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "loot" { loot_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "transfer" { transfer_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "debug" { debug_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "jfr" { jfr_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "version" { version_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "publish" { publish_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "unpublish" { unpublish_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "stopwatch" { stopwatch_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "title" { title_root_idx = i; batch1_roots.push(i); }
                if rc == i && nm == "fetchprofile" { fetchprofile_root_idx = i; batch2_roots.push(i); }
                if rc == i && (nm == "waypoint" || nm == "dialog" || nm == "posteffect" || nm == "swing" || nm == "compute" || nm == "test" || nm == "team") {
                    batch2_roots.push(i);
                }
            }
            for ec in exec_children {
                if ec == i && nm == "run" { exec_run_idx = i; }
            }
            for rtc in ret_children {
                if rtc == i && nm == "run" && redir == 0 { return_run_ok = true; }
            }
            for tsc in time_sub_children {
                if tsc == i && (nm == "set" || nm == "add") {
                    for tc in this_children { time_arg_children.push(tc); }
                }
            }
            for wsc in weather_sub_kids {
                if wsc == i && (nm == "clear" || nm == "rain" || nm == "thunder") {
                    for tc in this_children { weather_arg_kids.push(tc); }
                }
            }
            for wbc in wb_sub_children {
                if wbc == i && (nm == "set" || nm == "add") {
                    for tc in this_children { wb_dist_children.push(tc); }
                }
            }
            for flc in fl_sub_children {
                if flc == i && (nm == "add" || nm == "remove" || nm == "query") {
                    for tc in this_children { fl_col_children.push(tc); }
                }
            }
        } else if ntype == 2 {
            let nm, nm_n, ok_nm = codec::read_string(pkt, pos, 256);
            assert(ok_nm);
            pos += nm_n;
            let pid_arg, pa_n, ok_pa = codec::read_i32(pkt, pos);
            assert(ok_pa && pid_arg >= 0 && pid_arg <= 61);
            pos += pa_n;
            this_parser = pid_arg;

            if pid_arg == java_packets::JCMD_PARSER_FLOAT {
                assert(pos < pkt.len);
                let bflags = pkt[pos];
                pos++;
                var min_f: f32 = -1.0;
                if (bflags & 0x01) != 0 {
                    assert(pos + 4 <= pkt.len);
                    min_f = binary::read_f32be(pkt, pos);
                    pos += 4;
                }
                if (bflags & 0x02) != 0 {
                    assert(pos + 4 <= pkt.len);
                    pos += 4;
                }
                if nm == "amount" && (fl & 0x04) != 0 && bflags == 0x01 && min_f == 0.0 {
                    damage_amt_ok = true;
                }
            } else if pid_arg == java_packets::JCMD_PARSER_INT {
                assert(pos < pkt.len);
                let bflags = pkt[pos];
                pos++;
                if (bflags & 0x01) != 0 { assert(pos + 4 <= pkt.len); pos += 4; }
                if (bflags & 0x02) != 0 { assert(pos + 4 <= pkt.len); pos += 4; }
            } else if pid_arg == java_packets::JCMD_PARSER_DOUBLE {
                assert(pos < pkt.len);
                let bflags = pkt[pos];
                pos++;
                var min_d: f64 = 0.0;
                var max_d: f64 = 0.0;
                if (bflags & 0x01) != 0 {
                    assert(pos + 8 <= pkt.len);
                    min_d = binary::read_f64be(pkt, pos);
                    pos += 8;
                }
                if (bflags & 0x02) != 0 {
                    assert(pos + 8 <= pkt.len);
                    max_d = binary::read_f64be(pkt, pos);
                    pos += 8;
                }
                for wbd in wb_dist_children {
                    if wbd == i && nm == "distance" && bflags == 0x03
                        && min_d == -59999968.0 && max_d == 59999968.0 {
                        wb_double_ok++;
                    }
                }
            } else if pid_arg == java_packets::JCMD_PARSER_TIME {
                assert(pos + 4 <= pkt.len);
                let min_ticks = binary::read_i32be(pkt, pos);
                pos += 4;
                for tac in time_arg_children {
                    if tac == i && nm == "time" && min_ticks == 0 {
                        time_parser_ok++;
                    }
                }
                for wac in weather_arg_kids {
                    if wac == i && nm == "duration" && min_ticks == 0 {
                        weather_parser_ok = true;
                    }
                }
            } else if pid_arg == java_packets::JCMD_PARSER_COLUMN_POS {
                for flcol in fl_col_children {
                    if flcol == i {
                        fl_col_pos_ok++;
                        for tc in this_children { fl_col_children.push(tc); }
                        break;
                    }
                }
            } else if pid_arg == java_packets::JCMD_PARSER_STRING {
                let st, st_n, ok_st = codec::read_i32(pkt, pos);
                assert(ok_st && st >= 0 && st <= 2);
                pos += st_n;
                this_str_type = st;
            } else if pid_arg == java_packets::JCMD_PARSER_ENTITY || pid_arg == java_packets::JCMD_PARSER_SCORE_HOLDER {
                assert(pos < pkt.len);
                pos++;
            } else if pid_arg == java_packets::JCMD_PARSER_RESOURCE
                || pid_arg == java_packets::JCMD_PARSER_RESOURCE_KEY
                || pid_arg == java_packets::JCMD_PARSER_RESOURCE_OR_TAG
                || pid_arg == java_packets::JCMD_PARSER_RESOURCE_OR_TAG_KEY
                || pid_arg == java_packets::JCMD_PARSER_RESOURCE_SELECTOR {
                let reg, reg_n, ok_reg = codec::read_string(pkt, pos, 256);
                assert(ok_reg);
                pos += reg_n;
                if nm == "damageType" && reg == "minecraft:damage_type" && (fl & 0x04) != 0 {
                    damage_res_ok = true;
                }
            }

            if (fl & java_packets::JCMD_FLAG_SUGGESTIONS) != 0 {
                let sugg, sugg_n, ok_sugg = codec::read_string(pkt, pos, 256);
                assert(ok_sugg);
                pos += sugg_n;
                for psc in playsound_children {
                    if psc == i && nm == "sound" && sugg == "minecraft:available_sounds" {
                        playsound_sugg_ok = true;
                    }
                }
                for smc in summon_children {
                    if smc == i && nm == "entity" && sugg == "minecraft:summonable_entities" {
                        summon_sugg_ok = true;
                    }
                }
            }
        }
        node_parser.push(this_parser);
        node_str_type.push(this_str_type);
        if execute_idx >= 0 && redir == execute_idx {
            exec_mod_redirs++;
        }
    }

    let root_idx, r_n, ok_r = codec::read_i32(pkt, pos);
    assert(ok_r && root_idx == 0);
    pos += r_n;
    assert(pos == pkt.len);

    assert(damage_idx > 0);
    assert(damage_amt_ok);
    assert(damage_res_ok);
    assert(execute_idx > 0);
    assert(exec_run_idx > 0 && (node_flags[exec_run_idx] & 0x08) != 0 && node_redir[exec_run_idx] == 0);
    assert(exec_mod_redirs >= 20);
    assert(return_run_ok);
    assert(playsound_sugg_ok);
    assert(summon_sugg_ok);
    assert(time_parser_ok == 2);
    assert(weather_parser_ok);
    assert(wb_double_ok == 2);
    assert(fl_col_pos_ok == 5);

    // Batch 1: verify all 10 upgraded commands emit typed nodes with zero greedy fallback.
    assert(batch1_roots.len == 10);
    assert(version_root_idx > 0 && (node_flags[version_root_idx] & 0x04) != 0 && node_child_cnt[version_root_idx] == 0);
    assert(unpublish_root_idx > 0 && (node_flags[unpublish_root_idx] & 0x04) != 0 && node_child_cnt[unpublish_root_idx] == 0);
    assert(spread_root_idx > 0 && node_child_cnt[spread_root_idx] == 1);
    assert(node_parser[all_children[node_child_off[spread_root_idx]]] == java_packets::JCMD_PARSER_VEC2);
    assert(loot_root_idx > 0 && node_child_cnt[loot_root_idx] == 4);
    assert(transfer_root_idx > 0 && node_child_cnt[transfer_root_idx] == 1);
    let tr_host = all_children[node_child_off[transfer_root_idx]];
    assert(node_parser[tr_host] == java_packets::JCMD_PARSER_STRING && node_str_type[tr_host] == 1);
    assert(debug_root_idx > 0 && node_child_cnt[debug_root_idx] == 3);
    assert(jfr_root_idx > 0 && node_child_cnt[jfr_root_idx] == 2);
    assert(publish_root_idx > 0 && (node_flags[publish_root_idx] & 0x04) != 0 && node_child_cnt[publish_root_idx] == 1);
    assert(node_parser[all_children[node_child_off[publish_root_idx]]] == java_packets::JCMD_PARSER_BOOL);
    assert(stopwatch_root_idx > 0 && node_child_cnt[stopwatch_root_idx] == 4);
    assert(title_root_idx > 0 && node_child_cnt[title_root_idx] == 1);

    // Walk every reachable node under all 10 Batch-1 roots: zero GREEDY_PHRASE (st == 2),
    // and confirm title's component leaf uses JCMD_PARSER_COMPONENT (ID 18).
    var title_has_component: bool = false;
    for r in batch1_roots {
        var stack:   i32[>..]  = [r];
        var visited: bool[>..] = [];
        for _ in node_count { visited.push(false); }
        while stack.len > 0 {
            let cur = stack[stack.len - 1];
            stack.pop();
            if visited[cur] { continue; }
            visited[cur] = true;
            assert(!(node_parser[cur] == java_packets::JCMD_PARSER_STRING && node_str_type[cur] == 2));
            if r == title_root_idx && node_parser[cur] == java_packets::JCMD_PARSER_COMPONENT {
                title_has_component = true;
            }
            let off = node_child_off[cur];
            let cnt = node_child_cnt[cur];
            for ci in cnt {
                stack.push(all_children[off + ci]);
            }
        }
    }
    assert(title_has_component);

    // Batch 2 (Wave 41): verify all 8 remaining commands (waypoint, fetchprofile, dialog,
    // posteffect, swing, compute, test, team) emit typed Protocol 777 nodes & all 7 new parser IDs.
    assert(batch2_roots.len == 8);
    assert(fetchprofile_root_idx > 0 && node_child_cnt[fetchprofile_root_idx] == 3);
    var seen_team_color: bool = false;
    var seen_hex_color:  bool = false;
    var seen_cfp:        bool = false;
    var seen_cip:        bool = false;
    var seen_dialog:     bool = false;
    var seen_swing_anim: bool = false;
    var seen_uuid:       bool = false;
    for r in batch2_roots {
        var stack:   i32[>..]  = [r];
        var visited: bool[>..] = [];
        for _ in node_count { visited.push(false); }
        while stack.len > 0 {
            let cur = stack[stack.len - 1];
            stack.pop();
            if visited[cur] { continue; }
            visited[cur] = true;
            if r != fetchprofile_root_idx {
                assert(!(node_parser[cur] == java_packets::JCMD_PARSER_STRING && node_str_type[cur] == 2));
            }
            if node_parser[cur] == java_packets::JCMD_PARSER_TEAM_COLOR { seen_team_color = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_HEX_COLOR { seen_hex_color = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_CONTEXT_FLOAT_PROVIDER { seen_cfp = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_CONTEXT_INT_PROVIDER { seen_cip = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_DIALOG { seen_dialog = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_SWING_ANIMATION { seen_swing_anim = true; }
            if node_parser[cur] == java_packets::JCMD_PARSER_UUID { seen_uuid = true; }
            let off = node_child_off[cur];
            let cnt = node_child_cnt[cur];
            for ci in cnt {
                stack.push(all_children[off + ci]);
            }
        }
    }
    assert(seen_team_color && seen_hex_color && seen_cfp && seen_cip && seen_dialog && seen_swing_anim && seen_uuid);
}

fn read_last_waypoint_op_type(buf: const u8[:]) -> i32, i32 {
    var pos: i64 = 0; var op: i32 = -1; var typ: i32 = -1;
    while pos < buf.len {
        let plen, n0, ok0 = codec::read_i32(buf, pos);
        assert(ok0 && plen > 0 && pos + n0 + plen <= buf.len);
        let b = buf[(pos + n0)..(pos + n0 + plen)];
        let pid, n1, ok1 = codec::read_i32(b, 0); assert(ok1);
        if pid == java_packets::CB_PLAY_WAYPOINT {
            let o, n2, _ = codec::read_i32(b, n1);
            let slen, n3, _ = codec::read_i32(b, n1 + n2 + 17);
            let t, _, _ = codec::read_i32(b, n1 + n2 + 17 + n3 + slen + 1);
            op = o; typ = t;
        }
        pos += n0 + plen;
    }
    return op, typ;
}

fn test_java_26_3_locator_bar_waypoints() {
    var s = java_proto::Server {}; s.locator_bar = true; command::g_gamerules.locator_bar = true;
    var pmgr = player::Manager {};
    let a = player::spawn_player(pmgr, "WpA", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let b = player::spawn_player(pmgr, "WpB", version::Edition.Java, 20.0, 64.0, 0.0, 0);
    let c = player::spawn_player(pmgr, "WpC", version::Edition.Java, 10.0, 64.0, 0.0, 0); pmgr.players[c].dim = -1;
    s.conns.push(java_proto::JavaConn { fd: 10, state: java_proto::ConnState.Play, player_idx: a, compression_threshold: -1 });
    s.conns.push(java_proto::JavaConn { fd: 11, state: java_proto::ConnState.Play, player_idx: c, compression_threshold: -1 });
    assert(java_proto::sync_player_waypoints(s, pmgr) == 1 && s.conns[1].tx_buf.len == 0);
    let op0, typ0 = read_last_waypoint_op_type(s.conns[0].tx_buf); assert(op0 == 0 && typ0 == 1);
    s.conns[0].tx_buf.clear(); assert(java_proto::sync_player_waypoints(s, pmgr) == 0);
    pmgr.players[b].x = 21.0; assert(java_proto::sync_player_waypoints(s, pmgr) == 1);
    let op1, typ1 = read_last_waypoint_op_type(s.conns[0].tx_buf); assert(op1 == 2 && typ1 == 1);
    s.conns[0].tx_buf.clear(); pmgr.players[b].dim = -1; assert(java_proto::sync_player_waypoints(s, pmgr) == 2);
    let op_ow, _ = read_last_waypoint_op_type(s.conns[0].tx_buf);
    let op_ne, _ = read_last_waypoint_op_type(s.conns[1].tx_buf); assert(op_ow == 1 && op_ne == 0);
    pmgr.players[b].dim = 0; let _ = java_proto::sync_player_waypoints(s, pmgr);
    pmgr.players[b].gamemode = 3; let _ = java_proto::sync_player_waypoints(s, pmgr); assert(!s.waypoints[b].tracked);
    pmgr.players[b].gamemode = 0; let _ = java_proto::sync_player_waypoints(s, pmgr); assert(s.waypoints[b].tracked);
    pmgr.players[b].effects.push(player::StatusEffect { effect_id: player::EFFECT_INVISIBILITY, duration_ticks: 100 });
    let _ = java_proto::sync_player_waypoints(s, pmgr); assert(!s.waypoints[b].tracked); pmgr.players[b].effects.clear();
    pmgr.players[b].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: item::id_by_name("minecraft:carved_pumpkin"), count: 1 };
    let _ = java_proto::sync_player_waypoints(s, pmgr); assert(!s.waypoints[b].tracked);
    pmgr.players[b].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: item::id_by_name("minecraft:creeper_head"), count: 1 };
    let _ = java_proto::sync_player_waypoints(s, pmgr); assert(!s.waypoints[b].tracked);
    pmgr.players[b].inventory[player::SLOT_HELMET] = item::ItemStack {}; let _ = java_proto::sync_player_waypoints(s, pmgr); assert(s.waypoints[b].tracked);
    pmgr.players[b].x = 400.0; let _ = java_proto::sync_player_waypoints(s, pmgr);
    let _, tc = read_last_waypoint_op_type(s.conns[0].tx_buf); assert(tc == 2);
    pmgr.players[b].x = 405.0; assert(java_proto::sync_player_waypoints(s, pmgr) == 0);
    pmgr.players[b].x = 417.0; assert(java_proto::sync_player_waypoints(s, pmgr) == 1);
    pmgr.players[b].x = 6000.0; pmgr.players[b].z = 0.0; let _ = java_proto::sync_player_waypoints(s, pmgr);
    let _, ta = read_last_waypoint_op_type(s.conns[0].tx_buf); assert(ta == 3);
    pmgr.players[b].z = 10.0; assert(java_proto::sync_player_waypoints(s, pmgr) == 0);
    pmgr.players[b].z = 200.0; assert(java_proto::sync_player_waypoints(s, pmgr) == 1);
    command::g_gamerules.locator_bar = false; assert(java_proto::sync_player_waypoints(s, pmgr) >= 1 && !s.waypoints[b].tracked);
    command::g_gamerules.locator_bar = true; let _ = java_proto::sync_player_waypoints(s, pmgr); assert(s.waypoints[b].tracked);
    pmgr.players[b].online = false; let _ = java_proto::sync_player_waypoints(s, pmgr); assert(!s.waypoints[b].tracked);
}

fn test_java_tx_buffer_overflow_and_tx_error() {
    // 1. TX buffer capacity bound (TX_BUF_MAX_BYTES = 131072), compaction, and overflow safety.
    var c = java_proto::JavaConn {
        fd:                    -1,
        state:                 java_proto::ConnState.Play,
        compression_threshold: -1,
    };
    assert(!c.tx_error && java_proto::tx_pending_len(c) == 0);

    var chunk16k: u8[>..] = [];
    chunk16k.resize(16384, 0);
    for _ in 8 {
        java_proto::tx_append(c, chunk16k);
    }
    assert(c.tx_buf.len == java_proto::TX_BUF_MAX_BYTES);
    assert(java_proto::tx_pending_len(c) == java_proto::TX_BUF_MAX_BYTES);

    // Advancing tx_head and appending past TX_BUF_MAX_BYTES triggers compaction instead of overflow.
    c.tx_head = 65536;
    java_proto::tx_append(c, chunk16k);
    assert(c.tx_head == 0);
    assert(c.tx_buf.len == 81920);
    assert(java_proto::tx_pending_len(c) == 81920);

    // Refill to full capacity and append extra bytes with fd = -1 (unflushable overflow):
    // must remain cleanly bounded by TX_BUF_MAX_BYTES without panic or OOB.
    for _ in 3 {
        java_proto::tx_append(c, chunk16k);
    }
    assert(c.tx_buf.len == java_proto::TX_BUF_MAX_BYTES);
    var extra: u8[>..] = [0xAA, 0xBB, 0xCC, 0xDD];
    java_proto::tx_append(c, extra);
    assert(c.tx_buf.len <= java_proto::TX_BUF_MAX_BYTES);
    assert(c.tx_head >= 0 && c.tx_head <= c.tx_buf.len);

    // 2. Socket write failure in flush_tx marks tx_error = true and drains/clears tx_buf cleanly.
    let lfd = net::tcp_listen("127.0.0.1", 39289);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 39289);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 500 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);

    // Close srv_fd so tcp_send returns < 0 on flush_tx.
    net::close(srv_fd);
    var c_err = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        compression_threshold: -1,
    };
    java_proto::tx_append(c_err, [0x01, 0x02, 0x03, 0x04]);
    assert(!c_err.tx_error && c_err.tx_buf.len == 4);
    java_proto::flush_tx(c_err);
    assert(c_err.tx_error);
    assert(c_err.tx_buf.len == 0 && c_err.tx_head == 0 && java_proto::tx_pending_len(c_err) == 0);

    net::close(cli);
    net::close(lfd);
}

fn test_codec_varint_varlong_and_string_bounds() {
    // 1. VarInt (i32) boundary round-trips
    let max_i32:   i32    = 2147483647;
    let min_i32:   i32    = -2147483647 - 1;
    let i32_cases: i32[8] = [0, 127, 128, 16383, 16384, max_i32, -1, min_i32];
    let i32_lens:  i64[8] = [1, 1, 2, 2, 3, 5, 5, 5];
    var buf: u8[>..] = [];
    for idx in 8 {
        buf.clear();
        codec::write_i32(buf, i32_cases[idx]);
        assert(buf.len == i32_lens[idx]);
        let v, n, ok = codec::read_i32(buf, 0);
        assert(ok && v == i32_cases[idx] && n == i32_lens[idx]);
    }

    // 2. VarInt > 5 bytes, truncated, and OOB offsets must be rejected
    let vi_overlong: u8[6] = [0x80, 0x80, 0x80, 0x80, 0x80, 0x01];
    let v_ov, n_ov, ok_ov = codec::read_i32(vi_overlong, 0);
    assert(!ok_ov && v_ov == 0 && n_ov == 0);

    let vi_5cont: u8[5] = [0xFF, 0xFF, 0xFF, 0xFF, 0x80];
    let _, _, ok_5c = codec::read_i32(vi_5cont, 0);
    assert(!ok_5c);

    let vi_trunc1: u8[1] = [0x80];
    let _, _, ok_t1 = codec::read_i32(vi_trunc1, 0);
    assert(!ok_t1);

    let vi_trunc4: u8[4] = [0x80, 0x80, 0x80, 0x80];
    let _, _, ok_t4 = codec::read_i32(vi_trunc4, 0);
    assert(!ok_t4);

    let vi_one: u8[1] = [0x01];
    let _, _, ok_neg_off = codec::read_i32(vi_one, -1);
    let _, _, ok_oob_off = codec::read_i32(vi_one, 1);
    assert(!ok_neg_off && !ok_oob_off);

    // 3. VarLong (i64) boundary round-trips
    let max_i64:   i64    = 9223372036854775807;
    let min_i64:   i64    = -9223372036854775807 - 1;
    let i64_cases: i64[5] = [0, 127, -1, max_i64, min_i64];
    let i64_lens:  i64[5] = [1, 1, 10, 9, 10];
    for idx in 5 {
        buf.clear();
        codec::write_i64(buf, i64_cases[idx]);
        assert(buf.len == i64_lens[idx]);
        let v, n, ok = codec::read_i64(buf, 0);
        assert(ok && v == i64_cases[idx] && n == i64_lens[idx]);
    }

    // 4. VarLong > 10 bytes (11 bytes) and truncated 9-byte continuation must be rejected
    let vl_overlong: u8[11] = [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01];
    let vl_v, vl_n, ok_vl_ov = codec::read_i64(vl_overlong, 0);
    assert(!ok_vl_ov && vl_v == 0 && vl_n == 0);

    let vl_trunc: u8[9] = [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80];
    let _, _, ok_vl_tr = codec::read_i64(vl_trunc, 0);
    assert(!ok_vl_tr);

    let _, _, ok_vl_neg = codec::read_i64(vi_one, -1);
    let _, _, ok_vl_oob = codec::read_i64(vi_one, 1);
    assert(!ok_vl_neg && !ok_vl_oob);

    // 5. UTF-8 string length bounds, negative length, and truncated payload checks
    buf.clear();
    codec::write_string(buf, "hello");
    let s_ok, sn_ok, ok_s1 = codec::read_string(buf, 0, 5);
    assert(ok_s1 && s_ok == "hello" && sn_ok == 6);

    // Exceeds max_len -> rejected
    let _, sn_ex, ok_ex = codec::read_string(buf, 0, 4);
    assert(!ok_ex && sn_ex == 0);

    // Empty string with max_len = 0 -> accepted
    buf.clear();
    codec::write_string(buf, "");
    let s_emp, sn_emp, ok_emp = codec::read_string(buf, 0, 0);
    assert(ok_emp && s_emp.len == 0 && sn_emp == 1);

    // Negative string length prefix (-1) -> rejected
    buf.clear();
    codec::write_i32(buf, -1);
    let _, _, ok_sneg = codec::read_string(buf, 0, 64);
    assert(!ok_sneg);

    // Truncated string payload (declares 10 bytes, only 4 present) -> rejected
    buf.clear();
    codec::write_i32(buf, 10);
    buf.append([0x61, 0x62, 0x63, 0x64]);
    let _, _, ok_strunc = codec::read_string(buf, 0, 64);
    assert(!ok_strunc);

    // Truncated length VarInt -> rejected
    let _, _, ok_svtrunc = codec::read_string(vi_trunc1, 0, 64);
    assert(!ok_svtrunc);

    // Multi-byte valid UTF-8 ("héllo" = 6 UTF-8 bytes): exact byte bound passes, max_len=5 fails
    buf.clear();
    codec::write_string(buf, "héllo");
    let s_u8, sn_u8, ok_u8_6 = codec::read_string(buf, 0, 6);
    assert(ok_u8_6 && s_u8 == "héllo" && sn_u8 == 7);
    let _, _, ok_u8_5 = codec::read_string(buf, 0, 5);
    assert(!ok_u8_5);

    // 6. Strict RFC 3629 UTF-8 validation (valid 3/4-byte sequences pass; overlong/surrogate/truncated/>U+10FFFF rejected)
    let utf8_valid_34: u8[7] = [0xE2, 0x98, 0x83, 0xF0, 0x9F, 0x98, 0x80]; // U+2603 + U+1F600
    assert(codec::is_valid_utf8(utf8_valid_34));
    buf.clear();
    codec::write_i32(buf, 7);
    buf.append(utf8_valid_34);
    let s_v34, sn_v34, ok_v34 = codec::read_string(buf, 0, 16);
    assert(ok_v34 && s_v34.len == 7 && sn_v34 == 8);

    let utf8_overlong2: u8[2] = [0xC0, 0xAF];
    assert(!codec::is_valid_utf8(utf8_overlong2));
    buf.clear();
    codec::write_i32(buf, 2);
    buf.append(utf8_overlong2);
    let _, _, ok_ol2 = codec::read_string(buf, 0, 16);
    assert(!ok_ol2);

    let utf8_overlong3: u8[3] = [0xE0, 0x80, 0xAF];
    assert(!codec::is_valid_utf8(utf8_overlong3));
    buf.clear();
    codec::write_i32(buf, 3);
    buf.append(utf8_overlong3);
    let _, _, ok_ol3 = codec::read_string(buf, 0, 16);
    assert(!ok_ol3);

    let utf8_surrogate: u8[3] = [0xED, 0xA0, 0x80]; // U+D800
    assert(!codec::is_valid_utf8(utf8_surrogate));
    buf.clear();
    codec::write_i32(buf, 3);
    buf.append(utf8_surrogate);
    let _, _, ok_sur = codec::read_string(buf, 0, 16);
    assert(!ok_sur);

    let utf8_oob_cp: u8[4] = [0xF4, 0x90, 0x80, 0x80]; // U+110000 (> U+10FFFF)
    assert(!codec::is_valid_utf8(utf8_oob_cp));
    buf.clear();
    codec::write_i32(buf, 4);
    buf.append(utf8_oob_cp);
    let _, _, ok_cp = codec::read_string(buf, 0, 16);
    assert(!ok_cp);

    let utf8_lone_cont: u8[1] = [0x80];
    let utf8_trunc3:    u8[2] = [0xE2, 0x82];
    assert(!codec::is_valid_utf8(utf8_lone_cont));
    assert(!codec::is_valid_utf8(utf8_trunc3));
    buf.clear();
    codec::write_i32(buf, 2);
    buf.append(utf8_trunc3);
    let _, _, ok_tr3 = codec::read_string(buf, 0, 16);
    assert(!ok_tr3);
}

fn read_codec_bitset_u32(buf: const u8[:], at: i64) -> u32, i64, bool {
    let nbytes, vn, ok = codec::read_i32(buf, at);
    if !ok || nbytes < 0 || nbytes > 4 { return 0, 0, false; }
    let start = at + vn;
    let end = start + nbytes;
    if end > buf.len { return 0, 0, false; }
    var bits: u32 = 0;
    var bi:   i32 = 0;
    while bi < nbytes {
        let b: u32 = buf[start + bi];
        bits = bits | (b << ((bi * 8) as u32));
        bi++;
    }
    return bits, vn + nbytes, true;
}

fn test_java_chunk_skylight_mask_encoding() {
    // 1. codecBitSet 26-bit mask encoding boundaries
    var bs: u8[>..] = [];
    java_packets::write_codec_bitset_u32(bs, 0x00000000);
    assert(bs.len == 1 && bs[0] == 0x00);
    let b0, n0_bs, ok0_bs = read_codec_bitset_u32(bs, 0);
    assert(ok0_bs && b0 == 0 && n0_bs == 1);

    bs.clear();
    java_packets::write_codec_bitset_u32(bs, 0x00000001);
    assert(bs.len == 2 && bs[0] == 0x01 && bs[1] == 0x01);
    let b1, n1_bs, ok1_bs = read_codec_bitset_u32(bs, 0);
    assert(ok1_bs && b1 == 0x00000001 && n1_bs == 2);

    bs.clear();
    java_packets::write_codec_bitset_u32(bs, 0x03FFFFFE);
    assert(bs.len == 5 && bs[0] == 0x04 && bs[1] == 0xFE && bs[2] == 0xFF && bs[3] == 0xFF && bs[4] == 0x03);
    let b_sky, n_sky_bs, ok_sky_bs = read_codec_bitset_u32(bs, 0);
    assert(ok_sky_bs && b_sky == 0x03FFFFFE && n_sky_bs == 5);

    bs.clear();
    java_packets::write_codec_bitset_u32(bs, 0x03FFFFFF);
    assert(bs.len == 5 && bs[0] == 0x04 && bs[1] == 0xFF && bs[2] == 0xFF && bs[3] == 0xFF && bs[4] == 0x03);

    bs.clear();
    java_packets::write_codec_bitset_u32(bs, 0x00010000);
    assert(bs.len == 4 && bs[0] == 0x03 && bs[1] == 0x00 && bs[2] == 0x00 && bs[3] == 0x01);

    // 2. Full CB_PLAY_CHUNK_DATA wire verification of 26-bit sky/block light masks & 25 sky sections
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 91);
    let cidx = world::ensure_chunk(w, 0, 0);
    assert(cidx >= 0);

    var pkt: u8[>..] = [];
    java_packets::encode_chunk_data_with_light(pkt, w.chunks[cidx]);

    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && plen > 0 && n0 + plen == pkt.len);
    let body = pkt[n0..(n0 + plen)];
    let pid, n1, ok1 = codec::read_i32(body, 0);
    assert(ok1 && pid == java_packets::CB_PLAY_CHUNK_DATA);

    var off: i64 = n1;
    let cx, ok_cx = binary::read_i32be(body, off);
    let cz, ok_cz = binary::read_i32be(body, off + 4);
    assert(ok_cx && ok_cz && cx == 0 && cz == 0);
    off += 8;

    // Heightmaps: 2 entries (WORLD_SURFACE=1, MOTION_BLOCKING=4), 37 u64be longs each
    let hm_cnt, n_hm, ok_hm = codec::read_i32(body, off);
    assert(ok_hm && hm_cnt == 2);
    off += n_hm;
    for _ in 2 {
        let _, n_ht, ok_ht = codec::read_i32(body, off);
        assert(ok_ht);
        off += n_ht;
        let hm_longs, n_hl, ok_hl = codec::read_i32(body, off);
        assert(ok_hl && hm_longs == 37);
        off += n_hl + 37 * 8;
    }

    // Section byte array
    let sec_len, n_sl, ok_sl = codec::read_i32(body, off);
    assert(ok_sl && sec_len > 0 && off + n_sl + sec_len <= body.len);
    off += n_sl + sec_len;

    // Block entities
    let be_cnt, n_be, ok_be = codec::read_i32(body, off);
    assert(ok_be && be_cnt >= 0);
    off += n_be;
    for _ in be_cnt {
        off += 3; // packed_xz (1) + y (2)
        let _, n_bet, ok_bet = codec::read_i32(body, off);
        assert(ok_bet);
        off += n_bet + 2; // empty TAG_Compound (0x0A, 0x00)
    }

    // 26-bit light masks: bits 0..25 (all_bits = 0x03FFFFFF)
    let all_bits: u32 = 0x03FFFFFF;
    let sky_mask, n_sm, ok_sm = read_codec_bitset_u32(body, off);
    assert(ok_sm && sky_mask == 0x03FFFFFE);
    off += n_sm;

    let blk_mask, n_bm, ok_bm = read_codec_bitset_u32(body, off);
    assert(ok_bm && (blk_mask & (~all_bits)) == 0);
    off += n_bm;

    let empty_sky_mask, n_esm, ok_esm = read_codec_bitset_u32(body, off);
    assert(ok_esm && empty_sky_mask == 0x00000001);
    assert((sky_mask ^ empty_sky_mask) == all_bits);
    assert((sky_mask & empty_sky_mask) == 0);
    off += n_esm;

    let empty_blk_mask, n_ebm, ok_ebm = read_codec_bitset_u32(body, off);
    assert(ok_ebm && (blk_mask ^ empty_blk_mask) == all_bits);
    assert((blk_mask & empty_blk_mask) == 0);
    off += n_ebm;

    // 25 sky light arrays (24 world sections + 1 above-world full-sky section)
    let sky_cnt, n_sc, ok_sc = codec::read_i32(body, off);
    assert(ok_sc && sky_cnt == 25);
    off += n_sc;
    for si in 25 {
        let alen, n_al, ok_al = codec::read_i32(body, off);
        assert(ok_al && alen == 2048 && off + n_al + alen <= body.len);
        off += n_al;
        if si == 24 {
            // Above-world virtual section must be full sky light (15/15 = 0xFF)
            assert(body[off] == 0xFF && body[off + 2047] == 0xFF);
        }
        off += alen;
    }

    // Block light arrays count must match popcount(blk_mask)
    var expected_blk_cnt: i32 = 0;
    var bit_i:            u32 = 0;
    while bit_i < 26 {
        if (blk_mask & ((1 as u32) << bit_i)) != 0 { expected_blk_cnt++; }
        bit_i++;
    }
    let blk_cnt, n_bc, ok_bc = codec::read_i32(body, off);
    assert(ok_bc && blk_cnt == expected_blk_cnt);
    off += n_bc;
    for _ in blk_cnt {
        let blen, n_bl, ok_bl = codec::read_i32(body, off);
        assert(ok_bl && blen == 2048 && off + n_bl + blen <= body.len);
        off += n_bl + blen;
    }
    assert(off == body.len);
}

fn test_java_online_aes_cfb8_rx_tx_roundtrip_and_cleanup() {
    let fd: i64 = 987654;
    java_proto::jhs_clear_online_auth(fd);

    // 1. Plaintext Login/Status packets before encryption is enabled must NOT be modified.
    var c = java_proto::JavaConn { fd: fd, state: java_proto::ConnState.Login };
    let pre_plain: const u8[:] = "hello-plain";
    java_proto::tx_append(c, pre_plain);
    assert(!c.tx_error && c.tx_buf == pre_plain);
    c.tx_buf.clear();

    var passthrough: u8[>..] = [];
    passthrough.append(pre_plain);
    assert(java_proto::jhs_encrypt_tx_in_place(fd, passthrough));
    assert(passthrough == pre_plain);
    assert(java_proto::jhs_decrypt_rx_in_place(fd, passthrough));
    assert(passthrough == pre_plain);

    // 2. Enable bidirectional AES-128-CFB8 RX + TX with identical 16-byte shared secret.
    let key: u8[16] = [
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
    ];
    assert(java_proto::tx_enable_encryption(fd, key));
    var rx_st = java_proto::OnlineLoginAuth { fd: fd, rx_encrypted: true };
    for i in 16 {
        rx_st.rx_key[i] = key[i];
        rx_st.rx_iv[i] = key[i];
    }
    java_proto::g_jhs_online_auth.push(rx_st);

    // 3. Chunk 1 (<16 bytes, exercises partial-shift CFB8 IV roll) via tx_append -> jhs_decrypt_rx_in_place.
    let msg1: const u8[:] = "alpha";
    java_proto::tx_append(c, msg1);
    assert(!c.tx_error && c.tx_buf.len == msg1.len && c.tx_buf != msg1);
    var rx1: u8[>..] = [];
    rx1.append(c.tx_buf);
    c.tx_buf.clear();
    assert(java_proto::jhs_decrypt_rx_in_place(fd, rx1));
    assert(rx1 == msg1);

    // 4. Chunk 2 (>=16 bytes, exercises full-tail CFB8 IV roll) via jhs_encrypt_tx_in_place -> jhs_decrypt_rx_in_place.
    let msg2: const u8[:] = "0123456789abcdef-stream!";
    var wire2: u8[>..] = [];
    wire2.append(msg2);
    assert(java_proto::jhs_encrypt_tx_in_place(fd, wire2));
    assert(wire2.len == msg2.len && wire2 != msg2);
    assert(java_proto::jhs_decrypt_rx_in_place(fd, wire2));
    assert(wire2 == msg2);

    // 5. Cleanup wipes BOTH RX and TX cipher entries and restores plaintext passthrough.
    java_proto::jhs_clear_online_auth(fd);
    assert(java_proto::jhs_find_online_auth(fd) == -1);
    assert(java_proto::tx_find_cipher(fd) == -1);
    java_proto::tx_append(c, pre_plain);
    assert(!c.tx_error && c.tx_buf == pre_plain);
}

fn send_login_hello_packet(fd: i64, uname: const u8[:]) {
    var ls: u8[>..] = [];
    codec::write_string(ls, uname);
    var wire: u8[>..] = [];
    codec::frame_java_packet(wire, java_packets::SB_LOGIN_HELLO, ls);
    assert(net::tcp_send(fd, wire) == wire.len);
}

fn assert_cfg_disconnect_timeout(raw: const u8[:]) {
    let flen, n0, ok0 = codec::read_i32(raw, 0);
    assert(ok0 && flen > 0 && n0 + flen == raw.len);
    let body = raw[n0..(n0 + flen)];
    let pid, n1, ok1 = codec::read_i32(body, 0);
    assert(ok1 && pid == java_packets::CB_CFG_DISCONNECT);
    assert(n1 + 3 <= body.len && body[n1] == 8);
    let slen, ok_s = binary::read_u16be(body, n1 + 1);
    assert(ok_s && slen == 18 && n1 + 21 == body.len);
    assert(body[(n1 + 3)..body.len] == "disconnect.timeout");
}

fn test_java_login_ban_and_config_keep_alive_mismatch() {
    command::reset_bans();

    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 27006;
    cfg.java.skin_source = "none";

    var w = world::World {};
    world::init(w, cfg.world, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
    jsrv.enable_compression = false;

    // 1. Banned offline login with custom reason (JSON-escaped) + case-insensitive username match -> CB_LOGIN_DISCONNECT & Closed
    assert(command::ban_player(command::g_bans, "BannedBob", "grief \"spawn\""));
    let c_ban = net::tcp_connect("127.0.0.1", 27006);
    assert(c_ban >= 0);
    send_handshake_packet(c_ban, 777, 27006, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ban, "bannedbob");
    var ban_rx: u8[>..] = [];
    var tries = 0;
    var done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ban, ban_rx, 1024);
        if ban_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(ban_rx, 0);
            if fok && flen > 0 && fn0 + flen <= ban_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 1);
    let blen, bn0, bok0 = codec::read_i32(ban_rx, 0);
    assert(bok0 && bn0 + blen == ban_rx.len);
    let bbody = ban_rx[bn0..(bn0 + blen)];
    let bpid, bn1, bok1 = codec::read_i32(bbody, 0);
    let bmsg, _, bok2 = codec::read_string(bbody, bn1, 512);
    assert(bok1 && bok2 && bpid == java_packets::CB_LOGIN_DISCONNECT);
    assert(bmsg == "{\"translate\":\"multiplayer.disconnect.banned.reason\",\"with\":[\"grief \\\"spawn\\\"\"]}");
    assert(jsrv.conns[0].state == java_proto::ConnState.Closed && jsrv.conns[0].fd == -1);
    assert(pmgr.players.len == 0);
    net::close(c_ban);

    // 2. Banned offline login with empty reason -> bare multiplayer.disconnect.banned & Closed
    assert(command::ban_player(command::g_bans, "NoReason", ""));
    let c_ban2 = net::tcp_connect("127.0.0.1", 27006);
    assert(c_ban2 >= 0);
    send_handshake_packet(c_ban2, 777, 27006, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ban2, "NoReason");
    var ban_rx2: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ban2, ban_rx2, 1024);
        if ban_rx2.len > 0 {
            let flen, fn0, fok = codec::read_i32(ban_rx2, 0);
            if fok && flen > 0 && fn0 + flen <= ban_rx2.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 2);
    let b2len, b2n0, b2ok0 = codec::read_i32(ban_rx2, 0);
    assert(b2ok0 && b2n0 + b2len == ban_rx2.len);
    let b2body = ban_rx2[b2n0..(b2n0 + b2len)];
    let b2pid, b2n1, b2ok1 = codec::read_i32(b2body, 0);
    let b2msg, _, b2ok2 = codec::read_string(b2body, b2n1, 512);
    assert(b2ok1 && b2ok2 && b2pid == java_packets::CB_LOGIN_DISCONNECT);
    assert(b2msg == "{\"translate\":\"multiplayer.disconnect.banned\"}");
    assert(jsrv.conns[1].state == java_proto::ConnState.Closed && pmgr.players.len == 0);
    net::close(c_ban2);

    // 3. Unbanned offline login pass-through -> CB_LOGIN_FINISHED
    let c_ok = net::tcp_connect("127.0.0.1", 27006);
    assert(c_ok >= 0);
    send_handshake_packet(c_ok, 777, 27006, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ok, "AllowedAlice");
    var ok_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ok, ok_rx, 1024);
        if ok_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(ok_rx, 0);
            if fok && flen > 0 && fn0 + flen <= ok_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 3);
    let olen, on0, ook0 = codec::read_i32(ok_rx, 0);
    assert(ook0 && on0 + olen == ok_rx.len);
    let opid, _, ook1 = codec::read_i32(ok_rx, on0);
    assert(ook1 && opid == java_packets::CB_LOGIN_FINISHED);
    assert(jsrv.conns[2].login_finished_sent && pmgr.players.len == 1);

    // 4. Mismatched SB_CFG_KEEP_ALIVE -> CB_CFG_DISCONNECT("disconnect.timeout"), no echo, no keep_alive_tick refresh
    var empty: u8[>..] = [];
    var ack_w: u8[>..] = [];
    codec::frame_java_packet(ack_w, java_packets::SB_LOGIN_ACK, empty);
    assert(net::tcp_send(c_ok, ack_w) == ack_w.len);
    var intro_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ok, intro_rx, 4096);
        var pos: i64 = 0;
        var cnt: i32 = 0;
        while cnt < 3 && pos < intro_rx.len {
            let flen, fn0, fok = codec::read_i32(intro_rx, pos);
            if !fok || flen <= 0 || pos + fn0 + flen > intro_rx.len { break; }
            pos += fn0 + flen;
            cnt++;
        }
        if cnt >= 3 { done = true; }
        else if got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns[2].state == java_proto::ConnState.Configuration);
    jsrv.conns[2].cfg_wait_polls = 0;
    jsrv.conns[2].last_keep_alive_id = 7777;
    jsrv.conns[2].keep_alive_tick = 10;
    jsrv.tick_count = 50;

    var bad_ka: u8[>..] = [];
    binary::write_i64be(bad_ka, 9999);
    var bad_wire: u8[>..] = [];
    codec::frame_java_packet(bad_wire, java_packets::SB_CFG_KEEP_ALIVE, bad_ka);
    assert(net::tcp_send(c_ok, bad_wire) == bad_wire.len);
    var bad_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ok, bad_rx, 1024);
        if bad_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(bad_rx, 0);
            if fok && flen > 0 && fn0 + flen <= bad_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done);
    assert_cfg_disconnect_timeout(bad_rx);
    assert(jsrv.conns[2].state == java_proto::ConnState.Closed);
    assert(jsrv.conns[2].keep_alive_tick == 10 && jsrv.conns[2].last_keep_alive_id == 7777);
    net::close(c_ok);

    // 5. Unsolicited SB_CFG_KEEP_ALIVE when no keep-alive is pending (even ka_id == -1) -> CB_CFG_DISCONNECT & Closed
    let c_unsol = net::tcp_connect("127.0.0.1", 27006);
    assert(c_unsol >= 0);
    send_handshake_packet(c_unsol, 777, 27006, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_unsol, "UnsolBot");
    var ul_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_unsol, ul_rx, 1024);
        if ul_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(ul_rx, 0);
            if fok && flen > 0 && fn0 + flen <= ul_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 4);
    assert(net::tcp_send(c_unsol, ack_w) == ack_w.len);
    var ui_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_unsol, ui_rx, 4096);
        var pos: i64 = 0;
        var cnt: i32 = 0;
        while cnt < 3 && pos < ui_rx.len {
            let flen, fn0, fok = codec::read_i32(ui_rx, pos);
            if !fok || flen <= 0 || pos + fn0 + flen > ui_rx.len { break; }
            pos += fn0 + flen;
            cnt++;
        }
        if cnt >= 3 { done = true; }
        else if got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns[3].last_keep_alive_id == -1);
    jsrv.conns[3].cfg_wait_polls = 0;
    jsrv.conns[3].keep_alive_tick = 12;
    jsrv.tick_count = 60;

    var unsol_ka: u8[>..] = [];
    binary::write_i64be(unsol_ka, -1);
    var unsol_wire: u8[>..] = [];
    codec::frame_java_packet(unsol_wire, java_packets::SB_CFG_KEEP_ALIVE, unsol_ka);
    assert(net::tcp_send(c_unsol, unsol_wire) == unsol_wire.len);
    var unsol_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_unsol, unsol_rx, 1024);
        if unsol_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(unsol_rx, 0);
            if fok && flen > 0 && fn0 + flen <= unsol_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done);
    assert_cfg_disconnect_timeout(unsol_rx);
    assert(jsrv.conns[3].state == java_proto::ConnState.Closed);
    assert(jsrv.conns[3].keep_alive_tick == 12 && jsrv.conns[3].last_keep_alive_id == -1);
    net::close(c_unsol);

    command::reset_bans();
    java_proto::stop(jsrv);
}

fn test_java_tcp_peer_ip_and_login_ip_ban() {
    command::reset_bans();
    command::reset_ip_bans();

    // 1. JavaConn.peer_ip defaults to empty string and accepts IPv4/IPv6 text up to 46 bytes.
    let c_def = java_proto::JavaConn {};
    assert(c_def.peer_ip == "");
    let c_v6 = java_proto::JavaConn { fd: -1, peer_ip: "2001:db8::1", state: java_proto::ConnState.Login };
    assert(c_v6.peer_ip == "2001:db8::1");

    // 2. net::tcp_peer_ip rejects invalid fds and clears any stale output bytes.
    var ip_buf: u8[>..] = [];
    ip_buf.append("stale");
    assert(!net::tcp_peer_ip(-1, ip_buf));
    assert(ip_buf.len == 0);
    assert(!net::tcp_peer_ip(-99, ip_buf));
    assert(ip_buf.len == 0);

    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 27007;
    cfg.java.skin_source = "none";

    var w = world::World {};
    world::init(w, cfg.world, 43);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
    jsrv.enable_compression = false;

    // 3. Banned peer IP with custom reason (JSON-escaped) -> CB_LOGIN_DISCONNECT(banned_ip.reason) & Closed.
    assert(command::ban_ip(command::g_ip_bans, "127.0.0.1", "bot \"raid\""));
    let c_ban = net::tcp_connect("127.0.0.1", 27007);
    assert(c_ban >= 0);
    send_handshake_packet(c_ban, 777, 27007, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ban, "CleanUser");
    var ban_rx: u8[>..] = [];
    var tries = 0;
    var done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ban, ban_rx, 1024);
        if ban_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(ban_rx, 0);
            if fok && flen > 0 && fn0 + flen <= ban_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 1);
    assert(jsrv.conns[0].peer_ip == "127.0.0.1");
    let blen, bn0, bok0 = codec::read_i32(ban_rx, 0);
    assert(bok0 && bn0 + blen == ban_rx.len);
    let bbody = ban_rx[bn0..(bn0 + blen)];
    let bpid, bn1, bok1 = codec::read_i32(bbody, 0);
    let bmsg, _, bok2 = codec::read_string(bbody, bn1, 512);
    assert(bok1 && bok2 && bpid == java_packets::CB_LOGIN_DISCONNECT);
    assert(bmsg == "{\"translate\":\"multiplayer.disconnect.banned_ip.reason\",\"with\":[\"bot \\\"raid\\\"\"]}");
    assert(jsrv.conns[0].state == java_proto::ConnState.Closed && jsrv.conns[0].fd == -1);
    assert(pmgr.players.len == 0);
    net::close(c_ban);

    // 4. Banned peer IP with empty reason -> bare multiplayer.disconnect.banned_ip & Closed.
    assert(!command::ban_ip(command::g_ip_bans, "127.0.0.1", ""));
    let c_ban2 = net::tcp_connect("127.0.0.1", 27007);
    assert(c_ban2 >= 0);
    send_handshake_packet(c_ban2, 777, 27007, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ban2, "CleanUser2");
    var ban_rx2: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ban2, ban_rx2, 1024);
        if ban_rx2.len > 0 {
            let flen, fn0, fok = codec::read_i32(ban_rx2, 0);
            if fok && flen > 0 && fn0 + flen <= ban_rx2.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 2);
    assert(jsrv.conns[1].peer_ip == "127.0.0.1");
    let b2len, b2n0, b2ok0 = codec::read_i32(ban_rx2, 0);
    assert(b2ok0 && b2n0 + b2len == ban_rx2.len);
    let b2body = ban_rx2[b2n0..(b2n0 + b2len)];
    let b2pid, b2n1, b2ok1 = codec::read_i32(b2body, 0);
    let b2msg, _, b2ok2 = codec::read_string(b2body, b2n1, 512);
    assert(b2ok1 && b2ok2 && b2pid == java_packets::CB_LOGIN_DISCONNECT);
    assert(b2msg == "{\"translate\":\"multiplayer.disconnect.banned_ip\"}");
    assert(jsrv.conns[1].state == java_proto::ConnState.Closed && pmgr.players.len == 0);
    net::close(c_ban2);

    // 5. Pardoned peer IP -> live tcp_peer_ip resolves 127.0.0.1 and login succeeds with CB_LOGIN_FINISHED.
    assert(command::pardon_ip(command::g_ip_bans, "127.0.0.1"));
    let c_ok = net::tcp_connect("127.0.0.1", 27007);
    assert(c_ok >= 0);
    assert(net::tcp_peer_ip(c_ok, ip_buf));
    assert(ip_buf == "127.0.0.1");
    send_handshake_packet(c_ok, 777, 27007, java_packets::HS_INTENT_LOGIN);
    send_login_hello_packet(c_ok, "AllowedIpUser");
    var ok_rx: u8[>..] = [];
    tries = 0;
    done = false;
    while !done && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(c_ok, ok_rx, 1024);
        if ok_rx.len > 0 {
            let flen, fn0, fok = codec::read_i32(ok_rx, 0);
            if fok && flen > 0 && fn0 + flen <= ok_rx.len { done = true; }
        }
        if !done && got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(done && jsrv.conns.len == 3);
    assert(jsrv.conns[2].peer_ip == "127.0.0.1");
    let olen, on0, ook0 = codec::read_i32(ok_rx, 0);
    assert(ook0 && on0 + olen == ok_rx.len);
    let opid, _, ook1 = codec::read_i32(ok_rx, on0);
    assert(ook1 && opid == java_packets::CB_LOGIN_FINISHED);
    assert(jsrv.conns[2].login_finished_sent && pmgr.players.len == 1);
    net::close(c_ok);

    command::reset_ip_bans();
    command::reset_bans();
    java_proto::stop(jsrv);
}
